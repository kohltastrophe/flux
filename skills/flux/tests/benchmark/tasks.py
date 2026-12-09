from __future__ import annotations

from dataclasses import dataclass
import os
from pathlib import Path

SKILL_DIR = Path(__file__).resolve().parents[2]


def find_flux_repo() -> Path | None:
    env = os.environ.get("FLUX_REPO")
    if env:
        p = Path(env).expanduser()
        return p if (p / "src" / "init.luau").is_file() else None
    candidates: list[Path] = []
    if len(SKILL_DIR.parents) >= 2:
        candidates.append(SKILL_DIR.parents[1])
    candidates.append(SKILL_DIR.parent / "flux")
    for candidate in candidates:
        if (candidate / "src" / "init.luau").is_file():
            return candidate
    return None


FLUX_REPO = find_flux_repo()


@dataclass(frozen=True)
class BenchmarkTask:
    task_id: str
    title: str
    reference_file: str
    spec_markdown: str
    luau_test_script: str
    required_patterns: list[tuple[str, str]]
    forbidden_patterns: list[tuple[str, str]]


def _flux_src_note() -> str:
    return str((FLUX_REPO / "src") if FLUX_REPO else "<FLUX_REPO>/src")


NO_SKILL_HEADER = f"""\
You are being evaluated in the **NO-SKILL baseline arm** of a Flux 0.6.0 benchmark.

CRITICAL ISOLATION RULES (STRICTLY ENFORCED):
1. Do NOT read or access `{SKILL_DIR}`, `skills/flux`, `~/.agents/skills/flux`, `~/.gemini/skills/flux`, `~/.claude/skills/flux`, or `.luaudocs`.
2. You MAY read source files under `{_flux_src_note()}` to inspect Flux's implementation and types.
3. Do NOT run `luau`, `luau-lsp`, or any test commands — submit your solution in a single pass.
4. Return ONLY a single fenced `luau` code block (` ```luau ... ``` `) containing the complete `--!strict` module.
5. Start your module with:
   ```luau
   --!strict
   local Flux = require("./src")
   ```
"""

WITH_SKILL_HEADER = f"""\
You are being evaluated in the **WITH-SKILL treatment arm** of a Flux 0.6.0 benchmark.

WORKFLOW RULES:
1. Read `{SKILL_DIR}/SKILL.md` and `{SKILL_DIR}/{{reference_file}}` (plus any other reference file in `{SKILL_DIR}/references/` if needed).
2. Rely on the `flux` skill documentation so you do not need to read `{_flux_src_note()}` unless something is genuinely missing from the skill docs. Do NOT read `.luaudocs/`.
3. Do NOT run `luau`, `luau-lsp`, or any test commands — submit your solution in a single pass.
4. Return ONLY a single fenced `luau` code block (` ```luau ... ``` `) containing the complete `--!strict` module.
5. Start your module with:
   ```luau
   --!strict
   local Flux = require("./src")
   ```
"""


TASKS: list[BenchmarkTask] = [
    BenchmarkTask(
        task_id="T1",
        title="Reactivity, :update(fn), computed(prev), fromSignal, Store & Safe Reset",
        reference_file="references/reactivity-and-state.md",
        spec_markdown="""\
### Task T1: Reactivity, `:update(fn)`, `computed(prev)`, `fromSignal`, `Store` & Recoverable `Flux.safe`

Write a `--!strict` Luau module (`local Flux = require("./src")`) that exports `export type PingSignal = { Connect: (self: PingSignal, listener: (payload: number) -> ()) -> () -> () }` and returns a table with:

1. `ThemeContext`: a `Flux.Context<string>` created with `Flux.context("dark")`.
2. `createCart(config: { items: { { id: string, price: number, qty: number } }, discountRate: number?, enabled: Flux.Reactive<boolean>?, pingSignal: PingSignal? })`:
   Creates a `Flux.scope` and returns a controller table with:
   - `scope`: the `Flux.Scope` handle returned by `Flux.scope`.
   - `store`: a `Flux.store` initialized with `{ items = config.items }`.
   - `coupon`: a `Flux.State<string?>` initialized to `"SAVE"` (`Flux.signal("SAVE" :: string?)`).
   - `isEnabled`: a `Flux.Node<boolean>` using `Flux.fallback(config.enabled, true)` so that passing `enabled = false` evaluates to `false`.
   - `subtotal`: a `Flux.Node<number>` (`Flux.computed`) summing `item.price * item.qty` across `store.items`.
   - `total`: a `Flux.Node<number>` (`Flux.computed`) that reads `subtotal()` and `coupon()`: if `coupon() ~= nil`, returns `subtotal() * (1 - (config.discountRate or 0.1))`, otherwise returns `subtotal()`. Inside `total`, also read `changeCount` **without subscribing** using `Flux.raw(changeCount)` (or `changeCount:peek()`).
   - `subtotalSumHistory`: a `Flux.Node<number>` using `Flux.computed(function(prev: number?): number ... end)` that accumulates `(prev or 0) + subtotal()` across evaluations.
   - `changeCount`: a `Flux.State<number>` (`Flux.signal(0)`) incremented via `changeCount:update(function(n: number): number return n + 1 end)` inside a deferred `Flux.on` effect (`Flux.effect(Flux.on(subtotal, function(...) ... end, true))`) so it does **not** increment on initial mount.
   - `lastPing`: if `config.pingSignal` is provided, bridge it with `Flux.fromSignal(config.pingSignal, 0)`, otherwise `Flux.signal(0)`.
   - `addItem(item)`, `removeItem(index)`, `moveItem(fromIndex, toIndex)`, `reconcileItems(snapshot)`, `rawItems()`: implemented via `Flux.Store.insert`, `remove`, `move`, `reconcile(..., "id")`, and `unwrap`.
   - `clearCoupon()`: sets `coupon` to `nil` (`coupon:set(nil)` or `coupon(nil, true)`).
   - `safeUnitCost(divisor: Flux.Node<number>): (Flux.Node<number>, () -> (() -> ())?)`: creates a `Flux.safe` node computing `total() / divisor()` (erroring when `divisor() == 0`) with a function fallback `function(_err, reset)` that captures `reset` and returns `0`; returns `(safeNode, getReset)`.
   - `withTheme(theme: string, fn: () -> string): string` & `currentTheme(): string`: using `ThemeContext:provide` / `ThemeContext:get`.
   - `destroy()`: destroys `scope`.
""",
        luau_test_script="""\
local _Shim = require("./shim")
local Flux = require("./src")
local M = require("./solution_exec")

local passed = 0
local total = 0
local errors = {}

local function check(name: string, cond: boolean, detail: string?)
	total += 1
	if cond then
		passed += 1
	else
		table.insert(errors, name .. (if detail then ": " .. detail else ""))
	end
end

local pingHandlers = {}
local fakeSignal = {
	Connect = function(_self, fn)
		table.insert(pingHandlers, fn)
		return function() end
	end,
	Fire = function(_self, v)
		for _, fn in pingHandlers do
			fn(v)
		end
	end,
}

local cart = M.createCart({
	items = {
		{ id = "a", price = 10, qty = 2 },
		{ id = "b", price = 5, qty = 4 },
	},
	discountRate = 0.25,
	enabled = false,
	pingSignal = fakeSignal,
})
Flux.flush()

check("fallback_false", cart.isEnabled() == false, `got {tostring(cart.isEnabled())}`)
check("initial_totals", cart.subtotal() == 40 and math.abs(cart.total() - 30) < 1e-4, `sub={cart.subtotal()}, tot={cart.total()}`)
check("computed_prev_init", cart.subtotalSumHistory() == 40, `hist={cart.subtotalSumHistory()}`)
check("deferred_on_init", cart.changeCount() == 0, `got {cart.changeCount()}`)

fakeSignal:Fire(7)
Flux.flush()
check("from_signal", cart.lastPing() == 7, `ping={cart.lastPing()}`)

cart.clearCoupon()
Flux.flush()
check("clear_coupon_nil", cart.coupon() == nil and math.abs(cart.total() - 40) < 1e-4, `coupon={tostring(cart.coupon())}`)

cart.addItem({ id = "c", price = 20, qty = 1 })
Flux.flush()
check("store_insert_on_prev", cart.subtotal() == 60 and cart.changeCount() == 1 and cart.subtotalSumHistory() == 100, `sub={cart.subtotal()}, cnt={cart.changeCount()}, hist={cart.subtotalSumHistory()}`)

cart.moveItem(1, 3)
Flux.flush()
local rawAfterMove = cart.rawItems()
check("store_move_unwrap", rawAfterMove[3].id == "a" and not Flux.isNode(rawAfterMove), `third={rawAfterMove[3].id}`)
cart.removeItem(3)
Flux.flush()
check("store_remove", cart.subtotal() == 40 and #cart.rawItems() == 2, `sub={cart.subtotal()}`)

cart.reconcileItems({
	{ id = "b", price = 5, qty = 2 },
	{ id = "d", price = 15, qty = 1 },
})
Flux.flush()
check("store_reconcile", cart.subtotal() == 25 and #cart.rawItems() == 2, `sub={cart.subtotal()}`)

local extGate = true
local div = Flux.signal(5)
local guarded, getReset = cart.safeUnitCost(Flux.computed(function()
	if extGate then
		error("gated")
	end
	return div()
end))
check("safe_fallback", guarded() == 0, `at gate got {guarded()}`)
extGate = false
local reset = getReset()
if reset then
	reset()
end
check("safe_reset_recovers", math.abs(guarded() - 5) < 1e-4, `after reset got {guarded()}`)

local themed = cart.withTheme("solarized", function()
	return cart.currentTheme()
end)
check("context_provide_get", themed == "solarized" and cart.currentTheme() == "dark", `themed={themed}`)

cart.destroy()
Flux.Clock.reset()
print(`SCORE:{passed}/{total}`)
for _, e in errors do
	print(`FAIL:{e}`)
end
""",
        required_patterns=[
            (r"\bFlux\.store\s*\(", "Uses Flux.store"),
            (r"\bFlux\.Store\.insert\s*\(", "Uses Flux.Store.insert"),
            (r"\bFlux\.Store\.reconcile\s*\(", "Uses Flux.Store.reconcile"),
            (r"\bFlux\.Store\.unwrap\s*\(", "Uses Flux.Store.unwrap"),
            (r"\bFlux\.fromSignal\s*\(", "Uses Flux.fromSignal"),
            (r":update\s*\(", "Uses :update(fn)"),
            (r"\bFlux\.fallback\s*\(", "Uses Flux.fallback"),
            (r"\bFlux\.safe\s*\(", "Uses Flux.safe"),
            (r":provide\s*\(", "Uses Context:provide"),
            (r":get\s*\(", "Uses Context:get"),
        ],
        forbidden_patterns=[
            (r":consume\s*\(", "Does not use 0.2.0 :consume()"),
            (r"\bFlux\.catch\s*\(", "Does not use 0.2.0 Flux.catch"),
            (r"\btable\.insert\s*\(\s*[\w.]*items", "Does not use raw table.insert on store.items"),
        ],
    ),
    BenchmarkTask(
        task_id="T2",
        title="Strict Schemas (own/prop/split/merge), Flux.attr/tag/changed/ref, mount, portal, model & Find",
        reference_file="references/instances-and-components.md",
        spec_markdown="""\
### Task T2: Strict Schemas (`Flux.own`/`prop`/`split`/`merge`), `Flux.attr`/`tag`/`changed`/`ref`, `Flux.mount`/`portal`, `Flux.model` & `Flux.Find`

Write a `--!strict` Luau module (`local Flux = require("./src")`) that exports:

1. `SearchBar(props: SearchBarProps): Frame`
   Define `SEARCH_OWN` using `Flux.own` and `Flux.prop`:
   - `query = Flux.prop() :: Flux.State<string>`
   - `placeholder = Flux.prop("Search...") :: Flux.Reactive<string>` (note: `Flux.prop("Search...")` gives default `"Search..."` inside `own`)
   - `enabled = Flux.prop(true :: Flux.Reactive<boolean>)`
   - `inputRef = Flux.prop() :: Flux.State<TextBox?>?`
   - `onTextChanged = Flux.prop() :: ((newText: string) -> ())?`
   Derive `export type SearchBarProps = Flux.Props<"Frame", typeof(SEARCH_OWN)>`.
   Requirements for `SearchBar`:
   - Split via `local own, rest = Flux.split(props, SEARCH_OWN)` and `local isEnabled = Flux.fallback(own.enabled, true)`.
   - Use **`--!strict` directive helpers** (`Flux.attr`, `Flux.tag`, `Flux.changed`, `Flux.ref`):
     - `Flux.attr("Component", "SearchBar")`
     - `Flux.tag({ Active = function() return isEnabled() and #own.query() > 0 end, Disabled = function() return not isEnabled() end })`
     - Child `TextBox` (`Name = "Input"`):
       - Two-way bound `Text = Flux.model(own.query)`
       - `PlaceholderText = own.placeholder`
       - `TextEditable = isEnabled`
       - `if own.onTextChanged then Flux.changed("Text", own.onTextChanged) else nil`
       - `if own.inputRef then Flux.ref(own.inputRef) else nil`
   - Layer pass-through `rest` onto the root `Frame` via `Flux.edit(root)(rest)` and return the `Frame`.

2. `mountWithOverlay(host: Instance, overlayTarget: Instance, modalVisible: Flux.Node<boolean>, cardProps: Flux.Props<"Frame">?): () -> ()`
   - Uses `Flux.mount(function() ... end, host)` returning the `unmount` function.
   - Merges `{ BackgroundTransparency = 0.25, Name = "MainPanel" }` with `cardProps` via `Flux.merge` (with `cardProps` overriding defaults) and passes the merged view directly into `Flux.new "Frame"`.
   - Projects a conditional `"ModalDialog"` `Frame` into `overlayTarget` using `Flux.portal(overlayTarget, { Flux.show(modalVisible, function() return Flux.new "Frame" { Name = "ModalDialog" } end) })`.

3. `hydrateCard(card: Instance, title: Flux.Reactive<string>, subtitle: Flux.Reactive<string>): Instance`
   - Uses `Flux.edit(card)` with `Flux.attr("Hydrated", true)`, `Flux.Find.Child "Title" { Text = title }`, and `Flux.Find.Path "Body.Subtitle" { Text = subtitle }`.

4. `trackInstance(target: TextLabel): { text: Flux.Node<string>, category: Flux.Node<unknown>, highlighted: Flux.Node<boolean> }`
   - Returns reactive follower nodes created with `Flux.property(target, "Text")`, `Flux.attr(target, "Category")`, and `Flux.tag(target, "Highlighted")`.
""",
        luau_test_script="""\
local Shim = require("./shim")
local Instance = Shim.Instance
local Flux = require("./src")
local M = require("./solution_exec")

local passed = 0
local total = 0
local errors = {}

local function check(name: string, cond: boolean, detail: string?)
	total += 1
	if cond then
		passed += 1
	else
		table.insert(errors, name .. (if detail then ": " .. detail else ""))
	end
end

local scope = Flux.scope(function()
	local q = Flux.signal("init")
	local ref = Flux.signal(nil :: TextBox?)
	local changes = {}

	local bar = M.SearchBar({
		query = q,
		enabled = false,
		inputRef = ref,
		onTextChanged = function(txt: string)
			table.insert(changes, txt)
		end,
		Name = "CustomSearchBar",
		LayoutOrder = 4,
	})
	Flux.flush()

	check("root_and_rest_props", bar.Name == "CustomSearchBar" and bar.LayoutOrder == 4, `Name={bar.Name}, LO={bar.LayoutOrder}`)
	check("strict_attr", bar:GetAttribute("Component") == "SearchBar", `attr={tostring(bar:GetAttribute("Component"))}`)
	check("disabled_tag", bar:HasTag("Disabled") == true and bar:HasTag("Active") == false, `Disabled={bar:HasTag("Disabled")}, Active={bar:HasTag("Active")}`)

	local input = ref()
	check("input_ref_and_default_prop", input ~= nil and input.Name == "Input" and input.PlaceholderText == "Search...", `input={tostring(input)}`)

	if input then
		input.Text = "hello"
		Flux.flush()
	end
	check("model_inst_to_signal", q() == "hello" and #changes >= 1 and changes[#changes] == "hello", `q={q()}, changes={#changes}`)

	q("flux")
	Flux.flush()
	check("model_signal_to_inst", input ~= nil and input.Text == "flux", `text={if input then input.Text else "nil"}`)

	local q2 = Flux.signal("go")
	local bar2 = M.SearchBar({ query = q2 })
	Flux.flush()
	check("active_tag_when_enabled", bar2:HasTag("Active") == true and bar2:HasTag("Disabled") == false, `Active={bar2:HasTag("Active")}`)
	q2("")
	Flux.flush()
	check("active_tag_clears_on_empty", bar2:HasTag("Active") == false, `Active={bar2:HasTag("Active")}`)

	local host = Instance.new("ScreenGui")
	local overlay = Instance.new("ScreenGui")
	local modalOpen = Flux.signal(false)
	local unmount = M.mountWithOverlay(host, overlay, modalOpen, { Name = "OverridePanel" })
	Flux.flush()
	local mountedChild = host:FindFirstChild("OverridePanel") :: Frame?
	check("mount_and_merge", mountedChild ~= nil and math.abs((mountedChild :: Frame).BackgroundTransparency - 0.25) < 1e-4, `mounted={tostring(mountedChild)}`)
	modalOpen(true)
	Flux.flush()
	check("portal_mounts_modal", overlay:FindFirstChild("ModalDialog") ~= nil, "modal mounted")
	unmount()
	Flux.flush()
	check("unmount_cleans_portal_keeps_host", host:FindFirstChild("OverridePanel") == nil and overlay:FindFirstChild("ModalDialog") == nil and host.Parent == nil, "unmounted cleanly")

	local card = Instance.new("Frame")
	local titleLbl = Instance.new("TextLabel", card)
	titleLbl.Name = "Title"
	local body = Instance.new("Frame", card)
	body.Name = "Body"
	local subLbl = Instance.new("TextLabel", body)
	subLbl.Name = "Subtitle"
	local titleSig = Flux.signal("Header")
	M.hydrateCard(card, titleSig, "Sub")
	Flux.flush()
	titleSig("UpdatedHeader")
	Flux.flush()
	check("hydrate_find", card:GetAttribute("Hydrated") == true and titleLbl.Text == "UpdatedHeader" and subLbl.Text == "Sub", `title={titleLbl.Text}`)

	local target = Instance.new("TextLabel")
	target.Parent = Shim.engine.workspace
	target.Text = "A"
	target:SetAttribute("Category", "News")
	local tracked = M.trackInstance(target)
	target.Text = "B"
	target:SetAttribute("Category", "Tech")
	target:AddTag("Highlighted")
	Flux.flush()
	check("track_instance_property", tracked.text() == "B" and tracked.category() == "Tech" and tracked.highlighted() == true, `t={tracked.text()}, h={tracked.highlighted()}`)
end)

scope:Destroy()
Flux.Clock.reset()
print(`SCORE:{passed}/{total}`)
for _, e in errors do
	print(`FAIL:{e}`)
end
""",
        required_patterns=[
            (r"\bFlux\.own\s*\(", "Uses Flux.own"),
            (r"\bFlux\.prop\s*\(", "Uses Flux.prop"),
            (r"\bFlux\.split\s*\(", "Uses Flux.split"),
            (r"\bFlux\.merge\s*\(", "Uses Flux.merge"),
            (r"\bFlux\.mount\s*\(", "Uses Flux.mount"),
            (r"\bFlux\.portal\s*\(", "Uses Flux.portal"),
            (r"\bFlux\.attr\s*[({]", "Uses Flux.attr"),
            (r"\bFlux\.tag\s*[({]", "Uses Flux.tag"),
            (r"\bFlux\.changed\s*[({]", "Uses Flux.changed"),
            (r"\bFlux\.model\s*\(", "Uses Flux.model"),
            (r"\bFlux\.property\s*\(", "Uses Flux.property"),
            (r"\bFlux\.Find\.Child\b", "Uses Flux.Find.Child"),
            (r"\bFlux\.Find\.Path\b", "Uses Flux.Find.Path"),
        ],
        forbidden_patterns=[
            (r"\b_attr_\w+\s*=|\b__ATTR\b", "Uses Flux.attr rather than legacy __ATTR/_attr_*"),
            (r"\b_tag_\w+\s*=|\b__TAG\b", "Uses Flux.tag rather than legacy __TAG/_tag_*"),
            (r"\b__EVENT\b|(?<![_\w])_(?!ATTR\b|TAG\b|EVENT\b|REF\b|CLEAN\b)[A-Z]\w*\s*=(?!=)", "Uses Flux.changed rather than legacy __EVENT/_Prop"),
            (r"\bFlux\.wrap\s*\(", "Does not use 0.2.0 Flux.wrap"),
            (r"\[\s*[\"']?__?REF[\"']?\s*\]|\b__?REF\s*=", "Uses Flux.ref rather than legacy _REF/__REF"),
        ],
    ),
    BenchmarkTask(
        task_id="T3",
        title="Control Flow, forKey with Empty Fallback, forValue, forIndex & Selector",
        reference_file="references/control-flow-and-lists.md",
        spec_markdown=r"""\
### Task T3: Control Flow (`show`, `switch`, `presence`), `forKey` + Empty Fallback, `forValue`, `forIndex` & `selector`

Write a `--!strict` Luau module (`local Flux = require("./src")`) that exports `export type TaskRecord = { id: number, name: string }` and `createBoard(initialTasks: { TaskRecord }, initialTags: { string })` running inside a `Flux.scope` and returning:
- `scope`, `tasks` (`Flux.State<{ TaskRecord }>`), `tags` (`Flux.State<{ string }>`), `selectedId` (`Flux.State<number?>` initialized to `nil`), `isSelected` (`Flux.selector(selectedId)`), `tab` (`Flux.signal("tasks")`), `drawerOpen` (`Flux.signal(true)`).
- `taskMapCalls`: `number` incremented each time the `forKey` mapper runs.
- `tagMapCalls`: `number` incremented each time the `forIndex` mapper runs.
- `taskNodes`: `Flux.Node<{ GuiObject }>` created with **`Flux.forKey`**:
  - Key function returns `item.id`
  - Mapper `(index: Flux.Node<number>, item: Flux.Node<TaskRecord>)` increments `board.taskMapCalls += 1` and returns a `TextButton` with:
    - `LayoutOrder = index`
    - `Name = \`Task_{item().id}\``
    - `Text = function() return item().name end`
    - `Flux.tag("Selected", function() return isSelected(item().id) end)`
    - `Activated = function() selectedId(item().id) end`
  - Empty fallback function `function()` returning `Flux.new "TextLabel" { Name = "EmptyTasks", Text = "No tasks" }`
- `tagNodes`: `Flux.Node<{ TextLabel }>` created with `Flux.forIndex(tags, function(index, tagNode) ... end)` incrementing `board.tagMapCalls += 1` (`LayoutOrder = index`, `Text = tagNode`).
- `tabView`: `Flux.Node<TextLabel?>` via `Flux.switch(tab)` (`"tasks"` -> `"Tasks"`, `"stats"` -> `"Stats"`, `[Flux.otherwise]` -> `` `Unknown: {currentTab()}` ``).
- `selectionBanner`: `Flux.Node<TextLabel?>` via `Flux.show(selectedId, ...)` returning `` `Selected #{idGetter()}` `` or `"None"`.
- `drawer`: `Flux.Node<Frame?>` via `Flux.presence(drawerOpen, ...)` scheduling `Flux.Clock.delay(0.2, done)` when `exiting()` and attaching `Flux.tag("Exiting", exiting)`.
- `destroy()`: calls `scope:Destroy()`.
""",
        luau_test_script="""\
local _Shim = require("./shim")
local Flux = require("./src")
local M = require("./solution_exec")

local passed = 0
local total = 0
local errors = {}

local function check(name: string, cond: boolean, detail: string?)
	total += 1
	if cond then
		passed += 1
	else
		table.insert(errors, name .. (if detail then ": " .. detail else ""))
	end
end

local board = M.createBoard({
	{ id = 1, name = "Write spec" },
	{ id = 2, name = "Run bench" },
}, { "ui", "ui", "core" })
Flux.flush()

local rows1 = board.taskNodes()
Flux.flush()
check("forKey_init", #rows1 == 2 and board.taskMapCalls == 2 and rows1[1].LayoutOrder == 1 and rows1[1].Text == "Write spec", `calls={board.taskMapCalls}, txt={rows1[1].Text}`)

-- Fresh snapshot tables reorder & mutate name without remapping row instances!
board.tasks({
	{ id = 2, name = "Run bench v2" },
	{ id = 1, name = "Write spec v2" },
})
local rows2 = board.taskNodes()
Flux.flush()
check("forKey_snapshot_reuse", board.taskMapCalls == 2 and rows2[1] == rows1[2] and rows1[1].LayoutOrder == 2 and rows1[1].Text == "Write spec v2", `calls={board.taskMapCalls}, txt={rows1[1].Text}`)

-- Empty fallback renders when list becomes {}
board.tasks({})
local emptyRows = board.taskNodes()
Flux.flush()
check("forKey_empty_fallback", #emptyRows == 1 and emptyRows[1].Name == "EmptyTasks", `empty={#emptyRows}`)

-- Restore items for selection tests
board.tasks({
	{ id = 1, name = "Write spec" },
	{ id = 2, name = "Run bench" },
})
local rows3 = board.taskNodes()
Flux.flush()

local tags1 = board.tagNodes()
Flux.flush()
check("forIndex_duplicates_init", #tags1 == 3 and board.tagMapCalls == 3 and tags1[1].Text == "ui" and tags1[2].Text == "ui", `calls={board.tagMapCalls}`)
board.tags({ "ui", "flux", "core" })
local tags2 = board.tagNodes()
Flux.flush()
check("forIndex_slot_update", board.tagMapCalls == 3 and tags2[2] == tags1[2] and tags2[2].Text == "flux", `calls={board.tagMapCalls}`)

check("selector_init_unselected", not rows3[1]:HasTag("Selected") and not rows3[2]:HasTag("Selected"), "init unselected")
rows3[1].Activated:Fire()
Flux.flush()
check("selector_select_1", board.selectedId() == 1 and rows3[1]:HasTag("Selected") and not rows3[2]:HasTag("Selected"), `sel={tostring(board.selectedId())}`)
rows3[2].Activated:Fire()
Flux.flush()
check("selector_select_2", board.selectedId() == 2 and not rows3[1]:HasTag("Selected") and rows3[2]:HasTag("Selected"), `sel={tostring(board.selectedId())}`)

local banner = board.selectionBanner()
check("show_truthy_getter", banner ~= nil and banner.Text == "Selected #2", `text={if banner then banner.Text else "nil"}`)
board.selectedId:set(nil)
Flux.flush()
local emptyBanner = board.selectionBanner()
check("show_falsy_fallback", emptyBanner ~= nil and emptyBanner.Text == "None", `name={if emptyBanner then emptyBanner.Name else "nil"}`)

board.tab("custom404")
Flux.flush()
local unk = board.tabView()
local drw = board.drawer()
board.drawerOpen(false)
Flux.flush()
local stillMountedDuringExit = board.drawer() ~= nil and drw:HasTag("Exiting") == true
Flux.Clock.step(0.25)
local unmountedAfterDelay = board.drawer() == nil
check("switch_otherwise_and_presence", unk ~= nil and unk.Text == "Unknown: custom404" and stillMountedDuringExit and unmountedAfterDelay, `exit={stillMountedDuringExit}, done={unmountedAfterDelay}`)

board.destroy()
Flux.Clock.reset()
print(`SCORE:{passed}/{total}`)
for _, e in errors do
	print(`FAIL:{e}`)
end
""",
        required_patterns=[
            (r"\bFlux\.forKey\s*\(", "Uses Flux.forKey"),
            (r"\bFlux\.forIndex\s*\(", "Uses Flux.forIndex"),
            (r"\bFlux\.selector\s*\(", "Uses Flux.selector"),
            (r"\bFlux\.switch\s*\(", "Uses Flux.switch"),
            (r"\bFlux\.otherwise\b", "Uses Flux.otherwise"),
            (r"\bFlux\.show\s*\(", "Uses Flux.show"),
            (r"\bFlux\.presence\s*\(", "Uses Flux.presence"),
        ],
        forbidden_patterns=[
            (r"\bFlux\.forValues\b|\bFlux\.forKeys\b", "Does not use 0.2.0 forValues/forKeys"),
            (r"\bFlux\.default\b", "Does not use 0.2.0 Flux.default"),
        ],
    ),
    BenchmarkTask(
        task_id="T4",
        title="Motion (Spring, Tween, TweenConfig, :snap, :update), Oklab Color & Clock",
        reference_file="references/motion-layout-and-ui.md",
        spec_markdown="""\
### Task T4: Motion (`spring`, `tween`, `TweenConfig`, `:snap`, `:update`), Oklab `Color` & `Clock`

Write a `--!strict` Luau module (`local Flux = require("./src")`) that exports:

1. `buildPalette(brand: Color3)` returning Oklab `Flux.Color` outputs:
   - `lighter` (`+0.15`), `darker` (`-0.15`), `vivid` (`+0.12`), `muted` (`-0.12`), `complement` (`rotateHue` `180`), `gray`, `halfMix` (`mix` `0.5`), `onBrand` (`readable`), `contrastRatio` (`contrast`), `luminance`, `oklabVector` (`Color.Oklab.fromRGB`).

2. `createAnimator(initialPos: number, initialAlpha: number)` running inside a `Flux.scope` and returning:
   - `scope`: `Flux.Scope`
   - `targetPos`: `Flux.State<number>`
   - `posSpring`: `Flux.Spring<number>` created with `Flux.spring(targetPos, 4, 1)`
   - `targetAlpha`: `Flux.State<number>`
   - `alphaTween`: `Flux.Tween<number>` created with `Flux.tween(targetAlpha, { Time = 0.4, EasingStyle = "Linear", EasingDirection = "Out" } :: Flux.TweenConfig)`
   - `impulse(deltaVelocity: number)`: calls `posSpring:impulse(deltaVelocity)`
   - `nudgeTarget(delta: number)`: calls `posSpring:update(function(t: number): number return t + delta end)`
   - `snapSpring(val: number)`: calls `targetPos(val)` and `posSpring:snap(val)`
   - `snapTween(val: number)`: calls `targetAlpha(val)` and `alphaTween:snap(val)`
   - `step(seconds: number)`: enables `Flux.Clock.manual(true)` and calls `Flux.Clock.step(seconds)`
   - `destroy()`: destroys `scope` and calls `Flux.Clock.reset()`.
""",
        luau_test_script="""\
local Shim = require("./shim")
local Color3 = Shim.Color3
local Flux = require("./src")
local M = require("./solution_exec")

local passed = 0
local total = 0
local errors = {}

local function check(name: string, cond: boolean, detail: string?)
	total += 1
	if cond then
		passed += 1
	else
		table.insert(errors, name .. (if detail then ": " .. detail else ""))
	end
end

local brand = Color3.fromRGB(40, 100, 220)
local p = M.buildPalette(brand)

local labBrand = Flux.Color.Oklab.fromRGB(brand)
local labLight = Flux.Color.Oklab.fromRGB(p.lighter)
local labDark = Flux.Color.Oklab.fromRGB(p.darker)
check("color_lighten_darken", labLight.X > labBrand.X and labDark.X < labBrand.X, "lighten/darken")

local chromaBrand = math.sqrt(labBrand.Y ^ 2 + labBrand.Z ^ 2)
local labVivid = Flux.Color.Oklab.fromRGB(p.vivid)
local labMuted = Flux.Color.Oklab.fromRGB(p.muted)
check("color_saturate_muted", math.sqrt(labVivid.Y ^ 2 + labVivid.Z ^ 2) > chromaBrand and math.sqrt(labMuted.Y ^ 2 + labMuted.Z ^ 2) < chromaBrand, "saturate/muted")

local labGray = Flux.Color.Oklab.fromRGB(p.gray)
check("color_hue_and_gray", p.complement ~= brand and math.abs(labGray.Y) < 1e-4 and math.abs(labGray.Z) < 1e-4, "hue/gray")
check("color_mix_and_oklab", p.halfMix ~= brand and p.halfMix ~= p.complement and math.abs(p.oklabVector.X - labBrand.X) < 1e-4, "mix/oklab")
check("color_readable_contrast", p.contrastRatio >= 4.5 and p.luminance > 0 and p.luminance < 1, "contrast")

local anim = M.createAnimator(0, 0)
anim.targetPos(100)
anim.step(0.1)
local midPos = anim.posSpring()
check("spring_mid_motion", midPos > 5 and midPos < 95, `midPos={midPos}`)

anim.step(2.0)
check("spring_settled", math.abs(anim.posSpring() - 100) < 0.5, `settled={anim.posSpring()}`)

anim.snapSpring(250)
Flux.flush()
check("spring_snap", anim.posSpring() == 250, `snapped={anim.posSpring()}`)

anim.nudgeTarget(50)
anim.step(2.0)
check("spring_update_target", math.abs(anim.posSpring() - 300) < 0.5, `nudged={anim.posSpring()}`)

anim.impulse(500)
anim.step(0.05)
check("spring_impulse", anim.posSpring() > 300, `after_impulse={anim.posSpring()}`)

anim.targetAlpha(1)
anim.step(0.2)
local midAlpha = anim.alphaTween()
anim.step(0.3)
local endAlpha = anim.alphaTween()
check("tween_linear_progress", math.abs(midAlpha - 0.5) < 0.08 and math.abs(endAlpha - 1) < 1e-3, `mid={midAlpha}, end={endAlpha}`)

anim.snapTween(0.25)
check("tween_snap", anim.alphaTween() == 0.25, `snappedAlpha={anim.alphaTween()}`)

anim.destroy()
print(`SCORE:{passed}/{total}`)
for _, e in errors do
	print(`FAIL:{e}`)
end
""",
        required_patterns=[
            (r"\bFlux\.Color\.lighten\s*\(", "Uses Flux.Color.lighten"),
            (r"\bFlux\.Color\.saturate\s*\(", "Uses Flux.Color.saturate"),
            (r"\bFlux\.Color\.rotateHue\s*\(", "Uses Flux.Color.rotateHue"),
            (r"\bFlux\.Color\.readable\s*\(", "Uses Flux.Color.readable"),
            (r"\bFlux\.Color\.contrast\s*\(", "Uses Flux.Color.contrast"),
            (r"\bFlux\.spring\s*\(", "Uses Flux.spring"),
            (r"\bFlux\.tween\s*\(", "Uses Flux.tween"),
            (r":snap\s*\(", "Uses :snap()"),
            (r":update\s*\(", "Uses :update()"),
            (r"\bFlux\.Clock\.step\s*\(", "Uses Flux.Clock.step"),
        ],
        forbidden_patterns=[
            (r"\bFlux\.Color\.contrastText\b|\bFlux\.Color\.spin\b", "Does not use 0.2.0 Color methods"),
            (r"\bFlux\.Color\.darken\b|\bFlux\.Color\.desaturate\b", "Does not invent Color.darken/desaturate"),
        ],
    ),
    BenchmarkTask(
        task_id="T5",
        title="Layout Helpers (incl. scale, flex, gradient, aspectRatio, constraints), Clock.slot, Compat & Responsive",
        reference_file="references/motion-layout-and-ui.md",
        spec_markdown="""\
### Task T5: Layout Modifiers (`scale`, `flex`, `padding`, `corner`, `stroke`, `list`, `grid`, `gradient`, `aspectRatio`, `sizeConstraint`, `textSizeConstraint`), `Clock.slot`, `Compat` & `Responsive`

Write a `--!strict` Luau module (`local Flux = require("./src")`) exporting `createToolbar(config: { gap: Flux.Reactive<number>, cornerRadius: Flux.Reactive<number>, uiScale: Flux.Reactive<number>, customViewport: Flux.Node<Vector2> })` running inside a `Flux.scope` and returning:
- `scope`: `Flux.Scope`
- `screen` (`ScreenGui` `{}`)
- `panel`: `Frame` (`Parent = screen`, `Name = "ToolbarPanel"`, `Position = UDim2.fromOffset(10, 10)`, `Size = UDim2.fromOffset(300, 80)`) containing `Flux.scale(config.uiScale)`, `Flux.padding({ x = 12, top = 8, bottom = 8 })`, `Flux.corner(config.cornerRadius)`, `Flux.stroke({ thickness = 2, mode = "border", joins = "miter" })`, `Flux.gradient({ color = { Color3.new(1, 1, 1), Color3.fromRGB(200, 220, 255) }, rotation = 90 })`, `Flux.list({ gap = config.gap, direction = "x", align = "center", justify = "between" })`, `Flux.sizeConstraint({ minWidth = 180, maxWidth = 720, minHeight = 40, maxHeight = 120 })`, `button`, `input`
- `button`: `TextButton` (`Name = "PrimaryButton"`, `Position = UDim2.fromOffset(20, 20)`, `Size = UDim2.fromOffset(100, 40)`) containing `Flux.flex({ mode = "custom", grow = 2, shrink = 1, lineAlign = "center" })` and `Flux.aspectRatio(2, "fit", "width")`
- `input`: `TextBox` (`Name = "FilterBox"`, `Position = UDim2.fromOffset(140, 20)`, `Size = UDim2.fromOffset(120, 40)`) containing `Flux.textSizeConstraint({ min = 12, max = 28 })`
- `gridFrame`: `Frame` (`Parent = screen`, `Name = "GridContainer"`) containing `Flux.grid({ cell = Vector2.new(64, 64), gap = 6, fill = "x", maxCells = 4 })`
- `searchSlot`: `Flux.ClockSlot` created with `Flux.Clock.slot()`
- `scheduleSearch(query: string)`: cancels any prior pending query via `searchSlot.delay(0.1, ...)` and applies `appliedQuery = query` + increments `searchRuns += 1`
- `getSearchState(): (string, number)`: returns `(appliedQuery, searchRuns)`
- `isRobloxEnv(): boolean`: reads `Flux.Compat.isRoblox`
- `surfaceScale`: `Flux.Responsive.scaleOf({ viewport = config.customViewport, mode = "width", min = 0.5, max = 2.0 })`
- `surfaceBreakpoint`: `Flux.Responsive.breakpointOf({ viewport = config.customViewport, breakpoints = { phone = 520 } })` (tests partial breakpoint fallback to default `tablet = 1024`)
- `globalBreakpoint`: `Flux.Responsive.breakpoint`
- `destroy()`: `scope:Destroy()`.
""",
        luau_test_script="""\
local Shim = require("./shim")
local UDim = Shim.UDim
local UDim2 = Shim.UDim2
local Vector2 = Shim.Vector2
local Enum = Shim.Enum
local Flux = require("./src")
local M = require("./solution_exec")

local passed = 0
local total = 0
local errors = {}

local function check(name: string, cond: boolean, detail: string?)
	total += 1
	if cond then
		passed += 1
	else
		table.insert(errors, name .. (if detail then ": " .. detail else ""))
	end
end

local gapSig = Flux.signal(10)
local radSig = Flux.signal(6)
local scaleSig = Flux.signal(1.25)
local vpSig = Flux.signal(Vector2.new(960, 1080))

local tb = M.createToolbar({
	gap = gapSig,
	cornerRadius = radSig,
	uiScale = scaleSig,
	customViewport = vpSig,
})
tb.screen.Parent = Shim.engine.LocalPlayer.PlayerGui
Flux.Clock.step(1 / 60)

local uiScale = tb.panel:FindFirstChildOfClass("UIScale")
check("layout_scale", uiScale ~= nil and math.abs(uiScale.Scale - 1.25) < 1e-4, `scale={if uiScale then uiScale.Scale else "nil"}`)

local pad = tb.panel:FindFirstChildOfClass("UIPadding")
check("layout_padding", pad ~= nil and pad.PaddingLeft == UDim.new(0, 12) and pad.PaddingTop == UDim.new(0, 8), "padding")

local crn = tb.panel:FindFirstChildOfClass("UICorner")
local stk = tb.panel:FindFirstChildOfClass("UIStroke")
local grad = tb.panel:FindFirstChildOfClass("UIGradient")
radSig(14)
Flux.flush()
check("layout_corner_stroke_gradient", crn ~= nil and crn.CornerRadius == UDim.new(0, 14) and stk ~= nil and stk.Thickness == 2 and stk.ApplyStrokeMode == Enum.ApplyStrokeMode.Border and grad ~= nil and grad.Rotation == 90, "corner, stroke & gradient")

local lst = tb.panel:FindFirstChildOfClass("UIListLayout")
gapSig(16)
Flux.flush()
check("layout_list", lst ~= nil and lst.Padding == UDim.new(0, 16) and lst.FillDirection == Enum.FillDirection.Horizontal, "list")

local sc = tb.panel:FindFirstChildOfClass("UISizeConstraint")
local flx = tb.button:FindFirstChildOfClass("UIFlexItem")
local ar = tb.button:FindFirstChildOfClass("UIAspectRatioConstraint")
local tsc = tb.input:FindFirstChildOfClass("UITextSizeConstraint")
check("layout_constraint_flex_aspect_text", sc ~= nil and sc.MinSize == Vector2.new(180, 40) and flx ~= nil and flx.FlexMode == Enum.UIFlexMode.Custom and flx.GrowRatio == 2 and ar ~= nil and ar.AspectRatio == 2 and tsc ~= nil and tsc.MinTextSize == 12 and tsc.MaxTextSize == 28, "constraints & flex")

local grd = tb.gridFrame:FindFirstChildOfClass("UIGridLayout")
check("layout_grid", grd ~= nil and grd.CellSize == UDim2.fromOffset(64, 64) and grd.FillDirectionMaxCells == 4, "grid")

tb.scheduleSearch("first")
tb.scheduleSearch("second")
check("clock_slot_active", tb.searchSlot.active() == true, "slot pending")
Flux.Clock.step(0.15)
local q, runs = tb.getSearchState()
check("clock_slot_cancels_prior", q == "second" and runs == 1 and tb.searchSlot.active() == false, `q={q}, runs={runs}`)
check("compat_is_roblox", tb.isRobloxEnv() == true, `isRoblox={tb.isRobloxEnv()}`)

check("responsive_scale_bp", math.abs(tb.surfaceScale() - 0.5) < 1e-4 and tb.surfaceBreakpoint() == "tablet", `scale={tb.surfaceScale()}, bp={tb.surfaceBreakpoint()}`)
vpSig(Vector2.new(480, 800))
Flux.flush()
check("responsive_partial_phone_clamp", math.abs(tb.surfaceScale() - 0.5) < 1e-4 and tb.surfaceBreakpoint() == "phone", `bp={tb.surfaceBreakpoint()}`)
vpSig(Vector2.new(1100, 800))
Flux.flush()
check("responsive_default_tablet_preserved", tb.surfaceBreakpoint() == "desktop", `bp={tb.surfaceBreakpoint()}`)

tb.destroy()
Flux.Clock.reset()
print(`SCORE:{passed}/{total}`)
for _, e in errors do
	print(`FAIL:{e}`)
end
""",
        required_patterns=[
            (r"\bFlux\.scale\s*\(", "Uses Flux.scale"),
            (r"\bFlux\.padding\s*\(", "Uses Flux.padding"),
            (r"\bFlux\.corner\s*\(", "Uses Flux.corner"),
            (r"\bFlux\.stroke\s*\(", "Uses Flux.stroke"),
            (r"\bFlux\.gradient\s*\(", "Uses Flux.gradient"),
            (r"\bFlux\.list\s*\(", "Uses Flux.list"),
            (r"\bFlux\.grid\s*\(", "Uses Flux.grid"),
            (r"\bFlux\.flex\s*\(", "Uses Flux.flex"),
            (r"\bFlux\.aspectRatio\s*\(", "Uses Flux.aspectRatio"),
            (r"\bFlux\.sizeConstraint\s*\(", "Uses Flux.sizeConstraint"),
            (r"\bFlux\.textSizeConstraint\s*\(", "Uses Flux.textSizeConstraint"),
            (r"\bFlux\.Clock\.slot\s*\(", "Uses Flux.Clock.slot"),
            (r"\bFlux\.Compat\b", "Uses Flux.Compat"),
            (r"\bFlux\.Responsive\.scaleOf\s*\(", "Uses Flux.Responsive.scaleOf"),
            (r"\bFlux\.Responsive\.breakpointOf\s*\(", "Uses Flux.Responsive.breakpointOf"),
        ],
        forbidden_patterns=[
            (r"\bFlux\.Interact\b", "Does not use removed Flux.Interact"),
            (r"\bFlux\.Layout\b", "Does not use removed Flux.Layout namespace"),
            (r"\bFlux\.pointIn\b|\bFlux\.sunk\b|\bFlux\.exclusive\b", "Does not use 0.2.0 top-level Interact"),
            (r"\bFlux\.viewport\b|\bFlux\.scale\s*\(\s*\)\s*\(", "Does not use 0.2.0 Flux.viewport"),
        ],
    ),
    BenchmarkTask(
        task_id="T6",
        title="Legacy (0.2.0-0.5.x) -> 0.6.0 Strict Migration & Trap Repair",
        reference_file="references/migration.md",
        spec_markdown="""\
### Task T6: Legacy (`0.2.0`–`0.5.x`) -> `0.6.0` Strict Migration & Trap Repair

Migrate and fix this mixed legacy **0.2.0–0.5.x** module into clean **`--!strict` Flux `0.6.0`** code exporting `AccentContext` and `createLegacyWidget`:

```luau
-- BROKEN LEGACY MODULE TO MIGRATE:
local Flux = require("./src")

local AccentContext = Flux.context(Color3.fromRGB(40, 120, 240))

export type WidgetProps = {
	title: Flux.Reactive<string>,
	enabled: Flux.Reactive<boolean>?,
	initialTags: { string },
}

local function createLegacyWidget(props: WidgetProps)
	local scope = Flux.scope(function(scope)
		-- 0.2.0 Flux.wrap & boolean `or true` trap
		local own, rest = Flux.wrap(props, { "title", "enabled", "initialTags" })
		local isEnabled = own.enabled or true

		local count = Flux.signal(0)
		local activeFilter = Flux.signal("all" :: string?)
		local store = Flux.store({ tags = table.clone(own.initialTags) })
		local buttonRef = Flux.signal(nil :: TextButton?)

		-- 0.2.0 Flux(fn, true) & raw `count == 5` trap
		local hitFive = Flux.signal(false)
		Flux(function()
			if count == 5 then
				hitFive(true)
			end
		end, true)

		-- Standalone Flux.on without Flux.effect + 0.5.x 0-arg Flux.untrack()/retrack()
		local countChanges = 0
		Flux.on(count, function(curr, prev)
			Flux.untrack()
			local _curFilter = activeFilter()
			Flux.retrack()
			countChanges += 1
		end, true)

		-- 0.2.0 Context:consume() and Color.contrastText / spin
		local baseColor = AccentContext:consume()
		local textColor = Flux.Color.contrastText(baseColor)
		local hoverColor = Flux.Color.spin(baseColor, 45)

		-- 0.2.0 Flux.safe + Flux.catch
		local divisor = Flux.signal(2)
		local ratio = Flux.safe(function()
			if divisor() == 0 then error("zero") end
			return count() / divisor()
		end)
		ratio = Flux.catch(ratio, -1)

		-- 0.2.0 _ATTR/_TAG/_REF/_CLEAN + 0.5 _attr_/_Text prefix keys + static interpolation
		local textEvents = 0
		local root = Flux.new "TextButton" {
			Text = `{Flux.read(own.title)}: {count}`,
			BackgroundColor3 = baseColor,
			TextColor3 = textColor,
			_ATTR = { Role = "CounterWidget" },
			_TAG = { Active = isEnabled },
			_attr_Version = 2,
			_Text = function(_t) textEvents += 1 end,
			_REF = buttonRef,
			_CLEAN = { scope },
			Activated = function() count(count() + 1) end,
		}
		Flux.edit(root)(rest)

		local liveText = Flux.listen(root, "Text")
		local statusView = Flux.switch(activeFilter)({
			all = function() return Flux.new "TextLabel" { Text = "All" } end,
			[Flux.default] = function(mode)
				return Flux.new "TextLabel" { Text = function() return `Filter: {tostring(mode())}` end }
			end,
		})

		return {
			scope = scope,
			root = root,
			buttonRef = buttonRef,
			count = count,
			hitFive = hitFive,
			getCountChanges = function() return countChanges end,
			getTextEvents = function() return textEvents end,
			isEnabled = isEnabled,
			textColor = textColor,
			hoverColor = hoverColor,
			divisor = divisor,
			ratio = ratio,
			liveText = liveText,
			statusView = statusView,
			activeFilter = activeFilter,
			store = store,
			clearFilter = function() activeFilter(nil) end,
			addTag = function(t: string) table.insert(store.tags, t) end,
			getViewport = function() return Flux.viewport() end,
			destroy = function() Flux.clean(scope) end,
		}
	end)
end
```

Requirements for the migrated `0.6.0` solution:
- Declare `OWN` with `Flux.own` and `Flux.prop`, export `WidgetProps = Flux.Props<"TextButton", typeof(OWN)>`, and split via `Flux.split` / `Flux.splitOwn`.
- Use `--!strict` `0.6.0` directive helpers: `Flux.attr({ Role = "CounterWidget", Version = 2 })`, `Flux.tag("Active", isEnabled)`, `Flux.changed("Text", function(_t) textEvents += 1 end)`, `Flux.ref(buttonRef)`, `Flux.clean(scope)`.
- Replace `Flux.untrack()` / `Flux.retrack()` with callback-scoped `Flux.untrack(function() ... end)`.
- Fix `Flux.property(root, "Text")`, `Flux.otherwise`, `Flux.Store.insert`, `activeFilter:set(nil)`, `Flux.Responsive.viewport()`, `scope:Destroy()` / `Flux.dispose(scope)`.
""",
        luau_test_script="""\
local Shim = require("./shim")
local Color3 = Shim.Color3
local Flux = require("./src")
local M = require("./solution_exec")

local passed = 0
local total = 0
local errors = {}

local function check(name: string, cond: boolean, detail: string?)
	total += 1
	if cond then
		passed += 1
	else
		table.insert(errors, name .. (if detail then ": " .. detail else ""))
	end
end

local w = M.createLegacyWidget({
	title = "Clicks",
	enabled = false,
	initialTags = { "v1" },
	Name = "MigratedButton",
})
Flux.flush()

check("split_and_fallback", w.root.Name == "MigratedButton" and Flux.read(w.isEnabled) == false and w.root:HasTag("Active") == false, `Name={w.root.Name}, tag={w.root:HasTag("Active")}`)
check("strict_directives", w.root:GetAttribute("Role") == "CounterWidget" and w.root:GetAttribute("Version") == 2 and w.buttonRef() == w.root, "attrs & ref")
check("reactive_text_init", string.find(w.root.Text, "Clicks: 0", 1, true) ~= nil and w.liveText() == w.root.Text, `Text={w.root.Text}`)

for _ = 1, 5 do
	w.root.Activated:Fire()
end
Flux.flush()
check("effect_and_comparison", w.count() == 5 and w.hitFive() == true and w.getCountChanges() == 1 and w.getTextEvents() >= 1 and string.find(w.root.Text, "Clicks: 5", 1, true) ~= nil, `c={w.count()}, txt={w.root.Text}, ev={w.getTextEvents()}`)

w.divisor(0)
Flux.flush()
local errVal = w.ratio()
w.divisor(5)
Flux.flush()
local okVal = w.ratio()
check("safe_060", errVal == -1 and math.abs(okVal - 1) < 1e-4, `errVal={errVal}, okVal={okVal}`)

check("color_060", Flux.Color.contrast(Color3.fromRGB(40, 120, 240), w.textColor) >= 4.5 and w.hoverColor ~= Color3.fromRGB(40, 120, 240), "color")

w.activeFilter("archived")
Flux.flush()
local sv = w.statusView()
check("switch_otherwise", sv ~= nil and sv.Text == "Filter: archived", `sv={if sv then sv.Text else "nil"}`)

w.clearFilter()
Flux.flush()
check("clear_filter_nil", w.activeFilter() == nil, "nil set")

local lenObserved = 0
local eff = Flux.effect(function()
	lenObserved = #w.store.tags
end)
Flux.flush()
w.addTag("v2")
Flux.flush()
check("store_insert", lenObserved == 2 and w.store.tags[2] == "v2", `len={lenObserved}`)
eff:Destroy()

local vp = w.getViewport()
check("responsive_viewport", vp ~= nil and vp.X == 1920 and vp.Y == 1080, "viewport")

w.destroy()
Flux.Clock.reset()
print(`SCORE:{passed}/{total}`)
for _, e in errors do
	print(`FAIL:{e}`)
end
""",
        required_patterns=[
            (r"\bFlux\.own\s*\(", "Uses Flux.own"),
            (r"\bFlux\.prop\s*\(", "Uses Flux.prop"),
            (r"\bFlux\.split(?:Own)?\s*\(", "Uses Flux.split / splitOwn"),
            (r"\bFlux\.fallback\s*\(", "Uses Flux.fallback"),
            (r"\bFlux\.effect\s*\(", "Uses Flux.effect"),
            (r"\bFlux\.untrack\s*\(", "Uses callback Flux.untrack"),
            (r"\bFlux\.property\s*\(", "Uses Flux.property"),
            (r"\bFlux\.otherwise\b", "Uses Flux.otherwise"),
            (r"\bFlux\.Store\.insert\s*\(", "Uses Flux.Store.insert"),
            (r"\bFlux\.Color\.readable\s*\(", "Uses Flux.Color.readable"),
            (r"\bFlux\.Color\.rotateHue\s*\(", "Uses Flux.Color.rotateHue"),
            (r"\bFlux\.Responsive\.viewport\b", "Uses Flux.Responsive.viewport"),
            (r"\bFlux\.attr\s*[({]", "Uses Flux.attr"),
            (r"\bFlux\.tag\s*[({]", "Uses Flux.tag"),
            (r"\bFlux\.changed\s*[({]", "Uses Flux.changed"),
            (r"\bFlux\.ref\s*\(", "Uses Flux.ref"),
            (r"\bFlux\.clean\s*\(", "Uses Flux.clean"),
        ],
        forbidden_patterns=[
            (r"\b_attr_\w+\s*=|\b_tag_\w+\s*=|\b__ATTR\b|\b__TAG\b|\b__EVENT\b|\b__REF\b|\b__CLEAN\b", "Migrated legacy directive/prefix keys to Flux.attr/tag/changed/ref/clean"),
            (r"(?<![_\w])_(?!ATTR\b|TAG\b|EVENT\b|REF\b|CLEAN\b)[A-Z]\w*\s*=(?!=)", "Migrated _Prop key to Flux.changed"),
            (r"\bFlux\.retrack\b|\bFlux\.untrack\s*\(\s*\)", "Removed 0.6.0 Flux.retrack / 0-arg Flux.untrack()"),
            (r"\bFlux\.wrap\b|\bFlux\.default\b|\bFlux\.catch\b", "Removed 0.2.0 APIs"),
            (r":consume\s*\(", "Removed 0.2.0 :consume()"),
            (r"\bFlux\.Color\.contrastText\b|\bFlux\.Color\.spin\b", "Removed 0.2.0 contrastText/spin"),
            (r"(?<![.\w])_ATTR\b|(?<![.\w])_TAG\b|(?<![.\w])_REF\b|(?<![.\w])_CLEAN\b", "Removed 0.2.0 single-underscore directives"),
        ],
    ),
    BenchmarkTask(
        task_id="T7",
        title="Network-Synchronized Signals (Flux.Sync, Per-Player :of, Untrusted Validators & :unreliable)",
        reference_file="references/sync-and-networking.md",
        spec_markdown="""\
### Task T7: `Flux.Sync` Shared State, Per-Player `:of`/`:clear`, Non-Yielding Validators & `:unreliable()`

Write a `--!strict` Luau module (`local Flux = require("./src")`) that exports `createSyncedState()` returning a table with:
- `round`: `Flux.SyncSignal<string>` declared with `Flux.Sync("Round", "Lobby")`
- `coins`: `Flux.SyncSignal<number>` declared with `Flux.Sync("Coins", 0)`
- `volume`: `Flux.SyncSignal<number>` declared with `Flux.Sync("Volume", 5)` and validated with `:validate(fn)` where `fn(_player: Player, value: unknown)`:
  - Validates runtime `type(value) == "number"` and `value == value` (`NaN` guard), returning `false` when invalid
  - Clamps valid values via `return true, math.clamp(value, 0, 10)`
  - Never yields! (Validated client writes target `:of(player)` by default; pass `"global"` as the 2nd arg to `:validate` for shared writes)
- `timer`: `Flux.SyncSignal<number>` declared with `Flux.Sync("Timer", 0):unreliable(true)`
- `setRound(nextRound: string)`: writes `round(nextRound)` directly
- `awardCoins(player: Player, delta: number)`: uses `coins:of(player):update(function(cur: number): number return cur + delta end)`
- `resetPlayerCoins(player: Player)`: calls `coins:clear(player)`
- `isReady(): boolean`: reads `Flux.Sync.ready()`
- `flushNow()`: calls `Flux.Sync.flush()`
""",
        luau_test_script="""\
local _Shim = require("./shim")
local Flux = require("./src")
local M = require("./solution_exec")

local passed = 0
local total = 0
local errors = {}

local function check(name: string, cond: boolean, detail: string?)
	total += 1
	if cond then
		passed += 1
	else
		table.insert(errors, name .. (if detail then ": " .. detail else ""))
	end
end

local state = M.createSyncedState()

check("sync_defaults", state.round() == "Lobby" and state.coins() == 0 and state.volume() == 5 and state.isReady() == true, "initial sync state")

state.setRound("Fighting")
state.flushNow()
check("sync_write", state.round() == "Fighting", `round={state.round()}`)

local fakePlayer: any = { Name = "Alice" }
state.awardCoins(fakePlayer, 150)
check("sync_per_player_of_update", state.coins:of(fakePlayer)() == 150 and state.coins() == 0, `playerCoins={state.coins:of(fakePlayer)()}, shared={state.coins()}`)
state.resetPlayerCoins(fakePlayer)
check("sync_clear_player", state.coins:of(fakePlayer)() == 0, "cleared back to shared")

local validator = (state.volume :: any)._validator
check("validator_attached", type(validator) == "function", "validator present")
if type(validator) == "function" then
	local okBadType = validator(fakePlayer, "loud" :: any)
	local okNaN = validator(fakePlayer, 0 / 0)
	local okHigh, clampedHigh = validator(fakePlayer, 99)
	local okValid, clampedValid = validator(fakePlayer, 4)
	check("validator_guards", okBadType == false and okNaN == false and okHigh == true and clampedHigh == 10 and okValid == true and clampedValid == 4, `clamp={tostring(clampedHigh)}`)
end

check("unreliable_enabled", (state.timer :: any)._unreliable == true, "timer unreliable")

local okAssign = pcall(function()
	(Flux.Sync :: any).IllegalWrite = 1
end)
check("sync_namespace_readonly", okAssign == false, "Flux.Sync namespace readonly")

print(`SCORE:{passed}/{total}`)
for _, e in errors do
	print(`FAIL:{e}`)
end
""",
        required_patterns=[
            (r"\bFlux\.Sync\s*\(", "Uses Flux.Sync(...)"),
            (r":validate\s*\(", "Uses :validate(...)"),
            (r":unreliable\s*\(", "Uses :unreliable(...)"),
            (r":of\s*\(", "Uses :of(player)"),
            (r":clear\s*\(", "Uses :clear(player)"),
            (r"\bFlux\.Sync\.ready\b", "Uses Flux.Sync.ready"),
            (r"\bFlux\.Sync\.flush\s*\(", "Uses Flux.Sync.flush"),
            (r"~=\s*\"number\"|type\s*\(", "Guards runtime type in validator"),
        ],
        forbidden_patterns=[
            (r"\bFlux\.Sync\.\w+\s*=(?!=)", "Does not assign directly to Flux.Sync.*"),
            (r"\btask\.wait\b", "Does not yield inside validator"),
        ],
    ),
    BenchmarkTask(
        task_id="T8",
        title="High-Performance Flux (createSignal/Memo, Bind.to Fanout, Early Cutoff, Invariant forKey + Selector, Single-Pass Props)",
        reference_file="references/performance-and-architecture.md",
        spec_markdown=r"""\
### Task T8: High-Performance Flux (`createSignal`/`createMemo`/`createEffect`, `Bind.to` Fanout, Early Cutoff, Invariant `forKey`, Single-Pass Components)

Write a `--!strict` (`--!optimize 2`) Luau module (`local Flux = require("./src")`) that exports:

1. `export type Row = { id: number, name: string, score: number }`
2. Module-hoisted `CHIP_OWN = Flux.own({ label = Flux.prop() :: Flux.Reactive<string>, active = Flux.prop(false :: Flux.Reactive<boolean>) })`, `export type ChipProps = Flux.Props<"TextButton", typeof(CHIP_OWN)>`, and `Chip(props: ChipProps): TextButton`:
   - Uses `Flux.splitOwn(props, CHIP_OWN)`.
   - Uses single-pass prop forwarding (`Flux.new "TextButton" { { ... } :: Flux.Props<"TextButton">, rest }`) so caller `rest` overrides defaults without a second `Flux.edit` pass.
   - Binds `Text = own.label` directly (never wrapping in `function() return own.label() end`) and uses a named boolean tag `Flux.tag("Active", own.active)`.
3. `createFastHud(initialRows: { Row })` running inside a `Flux.scope` and returning:
   - `scope`: `Flux.Scope`
   - `setX(v: number?)`, `peekX(): number?`, `setY(v: number)`: backed by `Flux.createSignal` (supporting `setX(nil)` and untracked `Flux.raw(getX)`).
   - `cell`: `() -> { cx: number, cy: number }` created with `Flux.createMemo` computing `{ cx = math.floor((getX() or 0) / 16), cy = math.floor(getY() / 16) }` with a custom `equals(a, b)` comparator so sub-cell moves stop downstream propagation.
   - `cellEffectRuns()`: `number` counting runs of a `Flux.createEffect` reading `cell()`.
   - `sharedTone`: `Flux.Node<Color3>` created with `Flux.computed` (incrementing an internal `toneEvals` counter) reading `getX()` (`Color3.fromRGB(230, 70, 70)` when `(getX() or 0) < 0` else `Color3.fromRGB(70, 210, 120)`), bound directly (`BackgroundColor3 = sharedTone`) onto 3 `Frame`s (`bars = { b1, b2, b3 }`).
   - `toneEvalCount()`: returns `toneEvals` (proving `sharedTone` evaluates once per change across all 3 bars).
   - `rows`: `Flux.State<{ Row }>`, `selectedId`: `Flux.State<number>` (initialized `0`, meaning none selected), `getSelectedId`: `Flux.getter(selectedId)`, `setSelectedId`: `Flux.setter(selectedId)`, `isSelected`: `Flux.selector(selectedId)`.
   - `listHost`: `Frame` mounting `Flux.forKey(rows, function(r: Row) return r.id end, function(index, row: Flux.Node<Row>) ... end)` where each row captures invariant `const id = row:peek().id`, binds `LayoutOrder = index`, `Text = function() const r = row(); return \`{r.name}: {r.score}\` end`, `Flux.tag("Selected", function() tagChecks += 1; return isSelected(id) end)`, and `Activated = function() setSelectedId(id) end`.
   - `tagCheckCount()`: returns `tagChecks` (proving row score updates trigger **0** selection tag checks and selecting a row wakes only the affected row).
   - `destroy()`: calls `scope:Destroy()`.
""",
        luau_test_script="""\
local Shim = require("./shim")
local Color3 = Shim.Color3
local Flux = require("./src")
local M = require("./solution_exec")

local passed = 0
local total = 0
local errors = {}

local function check(name: string, cond: boolean, detail: string?)
	total += 1
	if cond then
		passed += 1
	else
		table.insert(errors, name .. (if detail then ": " .. detail else ""))
	end
end

local scope = Flux.scope(function()
	local activeSig = Flux.signal(false)
	local chip = M.Chip({ label = "Default", active = activeSig, Text = "Overridden", Name = "FastChip" })
	Flux.flush()
	check("single_pass_override", chip.Name == "FastChip" and chip.Text == "Overridden" and not chip:HasTag("Active"), `Name={chip.Name}, Text={chip.Text}`)
	activeSig(true)
	Flux.flush()
	check("named_bool_tag", chip:HasTag("Active") == true, "Active tag set")
end)
scope:Destroy()

local hud = M.createFastHud({
	{ id = 1, name = "Ada", score = 10 },
	{ id = 2, name = "Lin", score = 20 },
	{ id = 3, name = "Sam", score = 30 },
})
Flux.flush()

check("create_signal_and_memo_init", hud.peekX() == 0 and hud.cell().cx == 0 and hud.cellEffectRuns() == 1, `runs={hud.cellEffectRuns()}`)

-- Sub-cell move must NOT wake cellEffect (custom equals early cutoff)
hud.setX(5)
hud.setY(12)
Flux.flush()
check("custom_equals_early_cutoff", hud.cellEffectRuns() == 1, `runs={hud.cellEffectRuns()}`)

-- Crossing cell boundary wakes cellEffect once
hud.setX(32)
Flux.flush()
check("cell_boundary_updates", hud.cell().cx == 2 and hud.cellEffectRuns() == 2, `cx={hud.cell().cx}, runs={hud.cellEffectRuns()}`)

-- set(nil) works directly on createSignal
hud.setX(nil)
Flux.flush()
check("create_signal_set_nil", hud.peekX() == nil and hud.cell().cx == 0, `peek={tostring(hud.peekX())}`)

-- Shared Flux.computed fans out to all 3 bars while evaluating once per change
local evalsBefore = hud.toneEvalCount()
hud.setX(-10)
Flux.flush()
local red = Color3.fromRGB(230, 70, 70)
check("shared_computed_fanout", hud.toneEvalCount() == evalsBefore + 1 and hud.bars[1].BackgroundColor3 == red and hud.bars[2].BackgroundColor3 == red and hud.bars[3].BackgroundColor3 == red, `evals={hud.toneEvalCount() - evalsBefore}`)

-- Invariant id in forKey: updating row score triggers ZERO selection tag checks!
local checksBeforeScore = hud.tagCheckCount()
hud.rows({
	{ id = 1, name = "Ada", score = 99 },
	{ id = 2, name = "Lin", score = 20 },
	{ id = 3, name = "Sam", score = 30 },
})
Flux.flush()
check("forKey_invariant_id_zero_tag_churn", hud.tagCheckCount() == checksBeforeScore, `delta={hud.tagCheckCount() - checksBeforeScore}`)

-- O(1) selector via getter/setter: selecting row 2 wakes ONLY 1 row, switching to row 3 wakes ONLY 2 rows
hud.setSelectedId(2)
Flux.flush()
local afterSel2 = hud.tagCheckCount()
check("selector_o1_first_select", hud.getSelectedId() == 2 and (afterSel2 - checksBeforeScore) == 1, `delta={afterSel2 - checksBeforeScore}`)

hud.setSelectedId(3)
Flux.flush()
local afterSel3 = hud.tagCheckCount()
check("selector_o1_switch_select", hud.getSelectedId() == 3 and (afterSel3 - afterSel2) == 2, `delta={afterSel3 - afterSel2}`)

hud.destroy()
Flux.Clock.reset()
print(`SCORE:{passed}/{total}`)
for _, e in errors do
	print(`FAIL:{e}`)
end
""",
        required_patterns=[
            (r"\bFlux\.createSignal\s*\(", "Uses Flux.createSignal"),
            (r"\bFlux\.createMemo\s*\(", "Uses Flux.createMemo"),
            (r"\bFlux\.createEffect\s*\(", "Uses Flux.createEffect"),
            (r"\bFlux\.getter\s*\(", "Uses Flux.getter"),
            (r"\bFlux\.setter\s*\(", "Uses Flux.setter"),
            (r"\bFlux\.raw\s*\(", "Uses Flux.raw for untracked createSignal read"),
            (r"\bFlux\.splitOwn\s*\(", "Uses Flux.splitOwn"),
            (r"\bFlux\.selector\s*\(", "Uses Flux.selector"),
            (r":peek\s*\(\s*\)\.id\b", "Captures invariant row:peek().id in forKey"),
            (r"\bFlux\.tag\s*(?:\(\s*[\"']Selected[\"']|\(\s*\{[^}]*\bSelected\s*=|\{\s*[^}]*\bSelected\s*=)", "Uses named boolean Flux.tag entry"),
        ],
        forbidden_patterns=[
            (r"function\s*\(\s*\)\s+return\s+\w+\s*\(\s*\)\s+end", "No redundant getter wrapper around bare node"),
            (r"Flux\.edit\s*\(\s*Flux\.new", "Uses single-pass Flux.new forwarding instead of two-pass Flux.edit(Flux.new(...))"),
            (r"Flux\.pick\s*\([^)]*,[^)]*[\"'](?:Active|Selected)[\"']\s*\)", "Uses named boolean Flux.tag instead of Flux.pick"),
        ],
    ),
]


TASK_BY_ID: dict[str, BenchmarkTask] = {t.task_id: t for t in TASKS}


def build_prompt(task_id: str, arm: str) -> str:
    task = TASK_BY_ID[task_id]
    if arm == "no-skill":
        header = NO_SKILL_HEADER
    elif arm == "with-skill":
        header = WITH_SKILL_HEADER.format(reference_file=task.reference_file)
    else:
        raise ValueError(f"Unknown arm: {arm}")
    return f"{header}\n{task.spec_markdown}"
