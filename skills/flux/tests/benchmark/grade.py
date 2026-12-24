#!/usr/bin/env python3
"""Deterministic grader for Flux 0.7.0 benchmark tasks (runtime via sert.env + --!strict luau-lsp + idioms)."""

from __future__ import annotations

import argparse
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
from typing import Any

if __package__ in (None, ""):
    sys.path.insert(0, str(Path(__file__).resolve().parent))

from tasks import FLUX_REPO, TASK_BY_ID, TASKS, BenchmarkTask  # noqa: E402

SHIM_PATH = Path(__file__).resolve().parent / "shim.luau"


def find_global_types() -> Path | None:
    env_path = os.environ.get("ROBLOX_GLOBAL_TYPES")
    if env_path:
        p = Path(env_path).expanduser()
        if p.is_file():
            return p
    if FLUX_REPO is not None:
        sert_types = FLUX_REPO / ".sert" / "types" / "globalTypes.d.luau"
        if sert_types.is_file():
            return sert_types
    return None


GLOBAL_TYPES = find_global_types()

EXEC_PREAMBLE = """\
local __Shim = require("./shim")
local Instance = __Shim.Instance :: any
local Color3 = __Shim.Color3 :: any
local UDim = __Shim.UDim :: any
local UDim2 = __Shim.UDim2 :: any
local Vector2 = __Shim.Vector2 :: any
local Vector3 = __Shim.Vector3 :: any
local CFrame = __Shim.CFrame :: any
local Rect = __Shim.Rect :: any
local NumberRange = __Shim.NumberRange :: any
local Font = __Shim.Font :: any
local TweenInfo = __Shim.TweenInfo :: any
local Enum = __Shim.Enum :: any
local ColorSequence = __Shim.ColorSequence :: any
local ColorSequenceKeypoint = __Shim.ColorSequenceKeypoint :: any
local NumberSequence = __Shim.NumberSequence :: any
local NumberSequenceKeypoint = __Shim.NumberSequenceKeypoint :: any
local task = __Shim.task :: any
"""


def extract_luau_code(text: str) -> str:
    blocks = re.findall(r"```(?:luau|lua)?\s*\n([\s\S]*?)```", text)
    if blocks:
        return max(blocks, key=len).strip() + "\n"
    return text.strip() + "\n"


def normalize_flux_require(code: str) -> str:
    if FLUX_REPO is not None:
        code = re.sub(
            rf'require\(\s*["\'](?:{re.escape(str(FLUX_REPO / "src"))}|\.\./src|@flux|Flux)["\']\s*\)',
            'require("./src")',
            code,
        )
    else:
        code = re.sub(
            r'require\(\s*["\'](?:\.\./src|@flux|Flux)["\']\s*\)',
            'require("./src")',
            code,
        )
    code = re.sub(
        r"require\(\s*(?:game:GetService\([\"']ReplicatedStorage[\"']\)|ReplicatedStorage)[^)]*\)",
        'require("./src")',
        code,
    )
    return code


def inject_exec_preamble(code: str) -> str:
    lines = code.splitlines(keepends=True)
    if lines and lines[0].lstrip().startswith("--!"):
        return lines[0] + EXEC_PREAMBLE + "".join(lines[1:])
    return EXEC_PREAMBLE + code


def strip_comments(code: str) -> str:
    code = re.sub(r"--\[\[[\s\S]*?\]\]", "", code)
    code = re.sub(r"--[^\n]*", "", code)
    return code


def parse_transcript_metrics(transcript_path: Path | None) -> dict[str, Any]:
    if transcript_path is None or not transcript_path.is_file():
        return {
            "steps": 0,
            "tool_calls": 0,
            "src_reads": 0,
            "skill_reads": 0,
            "forbidden_reads": 0,
            "wall_seconds": 0.0,
            "files_read": [],
        }

    steps = 0
    tool_calls = 0
    src_reads = 0
    skill_reads = 0
    forbidden_reads = 0
    files_read: list[str] = []
    timestamps: list[datetime] = []

    for line in transcript_path.read_text(encoding="utf-8").splitlines():
        if not line.strip():
            continue
        obj = json.loads(line)
        steps += 1
        created = obj.get("created_at")
        if created:
            try:
                timestamps.append(datetime.fromisoformat(created.replace("Z", "+00:00")))
            except ValueError:
                pass
        for tc in obj.get("tool_calls") or []:
            tool_calls += 1
            args = tc.get("arguments") or tc.get("args") or {}
            if isinstance(args, str):
                try:
                    args = json.loads(args)
                except Exception:
                    args = {"raw": args}
            blob = json.dumps(args)
            path = args.get("Path") or args.get("AbsolutePath") or args.get("TargetFile") or ""
            if path:
                files_read.append(path)
            flux_src_marker = str((FLUX_REPO / "src").resolve()) if FLUX_REPO is not None else None
            if (flux_src_marker and flux_src_marker in blob) or "/flux/src" in blob:
                src_reads += 1
            if "/skills/flux" in blob:
                skill_reads += 1
            if ".luaudocs" in blob:
                forbidden_reads += 1

    wall_seconds = 0.0
    if len(timestamps) >= 2:
        wall_seconds = round((max(timestamps) - min(timestamps)).total_seconds(), 2)

    return {
        "steps": steps,
        "tool_calls": tool_calls,
        "src_reads": src_reads,
        "skill_reads": skill_reads,
        "forbidden_reads": forbidden_reads,
        "wall_seconds": wall_seconds,
        "files_read": files_read,
    }


def grade_task(
    task: BenchmarkTask,
    raw_submission: str,
    transcript_path: Path | None = None,
) -> dict[str, Any]:
    if FLUX_REPO is None or not (FLUX_REPO / "src" / "init.luau").is_file():
        raise RuntimeError("Set FLUX_REPO to a Flux 0.7.0 checkout before running grade.py")
    sert_src = (FLUX_REPO / ".sert" / "sert" / "src").resolve()
    if not sert_src.is_dir():
        raise RuntimeError(f"sert runtime not found at {sert_src}; run `python3 tools/sert.py fetch` in FLUX_REPO")
    if GLOBAL_TYPES is None or not GLOBAL_TYPES.is_file():
        raise RuntimeError("globalTypes.d.luau not found; set ROBLOX_GLOBAL_TYPES or run sert fetch in FLUX_REPO")

    code = normalize_flux_require(extract_luau_code(raw_submission))
    uncommented = strip_comments(code)

    with tempfile.TemporaryDirectory(prefix=f"flux_grade_{task.task_id}_") as tmp_str:
        tmp_dir = Path(tmp_str)
        if (FLUX_REPO / "rokit.toml").is_file():
            shutil.copy(FLUX_REPO / "rokit.toml", tmp_dir / "rokit.toml")
        shutil.copytree(FLUX_REPO / "src", tmp_dir / "src")
        shutil.copytree(sert_src, tmp_dir / "sert_src")
        (tmp_dir / ".luaurc").write_text('{"aliases": {"sert": "./sert_src"}}\n', encoding="utf-8")
        shutil.copy(SHIM_PATH, tmp_dir / "shim.luau")

        sol_path = tmp_dir / "solution.luau"
        sol_path.write_text(code, encoding="utf-8")

        exec_path = tmp_dir / "solution_exec.luau"
        exec_path.write_text(inject_exec_preamble(code), encoding="utf-8")

        runner_path = tmp_dir / "runner.luau"
        runner_path.write_text(task.luau_test_script, encoding="utf-8")

        # 1. Runtime functional test via headless luau + sert.env (60 pts)
        run_proc = subprocess.run(
            ["luau", "runner.luau"],
            cwd=tmp_dir,
            capture_output=True,
            text=True,
            timeout=15,
            check=False,
        )
        runtime_passed = 0
        runtime_total = 10
        runtime_failures: list[str] = []
        score_match = re.search(r"SCORE:(\d+)/(\d+)", run_proc.stdout)
        if score_match:
            runtime_passed = int(score_match.group(1))
            runtime_total = int(score_match.group(2))
        for fail_line in re.findall(r"^FAIL:(.*)$", run_proc.stdout, flags=re.MULTILINE):
            runtime_failures.append(fail_line)
        if run_proc.returncode != 0:
            err_msg = (run_proc.stderr or run_proc.stdout).strip()
            runtime_failures.append(f"Runtime crash (rc={run_proc.returncode}): {err_msg}")

        runtime_points = round(60.0 * (runtime_passed / max(runtime_total, 1)), 2)

        # 2. --!strict Type-Check via luau-lsp analyze (20 pts)
        settings_path = tmp_dir / "settings.json"
        settings_path.write_text('{"luau-lsp.fflags.enableNewSolver": true}', encoding="utf-8")
        lsp_proc = subprocess.run(
            [
                "luau-lsp",
                "analyze",
                f"--settings={settings_path}",
                f"--defs={GLOBAL_TYPES}",
                "solution.luau",
            ],
            cwd=tmp_dir,
            capture_output=True,
            text=True,
            timeout=60,
            check=False,
        )
        lsp_lines = [
            line.strip()
            for line in (lsp_proc.stdout + "\n" + lsp_proc.stderr).splitlines()
            if line.strip() and not line.strip().startswith("[INFO]")
        ]
        has_strict_header = bool(re.match(r"^\s*--!strict\b", code))
        type_error_count = len(lsp_lines) + (0 if has_strict_header else 1)
        if not has_strict_header:
            lsp_lines.insert(0, "Missing --!strict directive at top of file")

        if type_error_count == 0:
            type_points = 20.0
        elif type_error_count == 1:
            type_points = 10.0
        else:
            type_points = 0.0

        # 3. 0.7.0 Idiom & Anti-Pattern checks (20 pts)
        idiom_checks_total = len(task.required_patterns) + len(task.forbidden_patterns)
        idiom_checks_passed = 0
        idiom_failures: list[str] = []

        for pattern, desc in task.required_patterns:
            if re.search(pattern, uncommented):
                idiom_checks_passed += 1
            else:
                idiom_failures.append(f"Missing required pattern: {desc} ({pattern})")

        for pattern, desc in task.forbidden_patterns:
            if not re.search(pattern, uncommented):
                idiom_checks_passed += 1
            else:
                idiom_failures.append(f"Forbidden pattern present: {desc} ({pattern})")

        idiom_points = round(20.0 * (idiom_checks_passed / max(idiom_checks_total, 1)), 2)
        total_points = round(runtime_points + type_points + idiom_points, 2)

    telemetry = parse_transcript_metrics(transcript_path)
    return {
        "task_id": task.task_id,
        "title": task.title,
        "total_points": total_points,
        "runtime_points": runtime_points,
        "runtime_passed": runtime_passed,
        "runtime_total": runtime_total,
        "runtime_failures": runtime_failures,
        "type_points": type_points,
        "type_error_count": type_error_count,
        "type_errors": lsp_lines,
        "idiom_points": idiom_points,
        "idiom_passed": idiom_checks_passed,
        "idiom_total": idiom_checks_total,
        "idiom_failures": idiom_failures,
        "telemetry": telemetry,
    }


GOLD_SOLUTIONS: dict[str, str] = {
    "T1": """\
--!strict
local Flux = require("./src")

export type Item = { id: string, price: number, qty: number }
export type PingSignal = { Connect: (self: PingSignal, listener: (payload: number) -> ()) -> () -> () }

local ThemeContext: Flux.Context<string> = Flux.context("dark")

local function createCart(config: {
	items: { Item },
	discountRate: number?,
	enabled: Flux.Reactive<boolean>?,
	pingSignal: PingSignal?,
})
	local _, controller = Flux.scope(function(scope: Flux.Scope)
		local store = Flux.store({
			items = table.clone(config.items),
		})
		local coupon = Flux.signal("SAVE" :: string?)
		local isEnabled = Flux.fallback(config.enabled, true)
		local changeCount = Flux.signal(0)

		local subtotal = Flux.computed(function(): number
			local sum = 0
			for _, item in store.items do
				sum += item.price * item.qty
			end
			return sum
		end)

		local total = Flux.computed(function(): number
			local _ = Flux.raw(changeCount)
			local sub = subtotal()
			if coupon() ~= nil then
				return sub * (1 - (config.discountRate or 0.1))
			end
			return sub
		end)

		local subtotalSumHistory = Flux.computed(function(prev: number?): number
			return (prev or 0) + subtotal()
		end)

		Flux.effect(Flux.on(subtotal, function()
			changeCount:update(function(n: number): number
				return n + 1
			end)
		end, true))

		local pingSig = config.pingSignal
		local lastPing = if pingSig ~= nil
			then Flux.fromSignal(pingSig, 0)
			else Flux.signal(0)

		return {
			scope = scope,
			store = store,
			coupon = coupon,
			isEnabled = isEnabled,
			subtotal = subtotal,
			total = total,
			subtotalSumHistory = subtotalSumHistory,
			changeCount = changeCount,
			lastPing = lastPing,
			addItem = function(item: Item)
				Flux.Store.insert(store.items, item)
			end,
			removeItem = function(index: number)
				Flux.Store.remove(store.items, index)
			end,
			moveItem = function(fromIndex: number, toIndex: number)
				Flux.Store.move(store.items, fromIndex, toIndex)
			end,
			reconcileItems = function(snapshot: { Item })
				Flux.Store.reconcile(store.items, snapshot, "id")
			end,
			rawItems = function(): { Item }
				return Flux.Store.unwrap(store.items)
			end,
			clearCoupon = function()
				coupon:set(nil)
			end,
			safeUnitCost = function(divisor: Flux.Node<number>): (Flux.Node<number>, () -> (() -> ())?)
				local resetHook: (() -> ())? = nil
				local node = Flux.safe(function(): number
					local d = divisor()
					if d == 0 then
						error("div0")
					end
					return total() / d
				end, function(_err, reset)
					resetHook = reset
					return 0
				end)
				return node, function()
					return resetHook
				end
			end,
			withTheme = function(theme: string, fn: () -> string): string
				return ThemeContext:provide(theme, fn)
			end,
			currentTheme = function(): string
				return ThemeContext:get()
			end,
			destroy = function()
				scope:Destroy()
			end,
		}
	end)
	return controller
end

return {
	ThemeContext = ThemeContext,
	createCart = createCart,
}
""",
    "T2": """\
--!strict
local Flux = require("./src")

local SEARCH_OWN = Flux.own({
	query = Flux.prop() :: Flux.State<string>,
	placeholder = Flux.prop("Search...") :: Flux.Reactive<string>,
	enabled = Flux.prop(true :: Flux.Reactive<boolean>),
	inputRef = Flux.prop() :: Flux.State<TextBox?>?,
	onTextChanged = Flux.prop() :: ((newText: string) -> ())?,
})

export type SearchBarProps = Flux.Props<"Frame", typeof(SEARCH_OWN)>

local function SearchBar(props: SearchBarProps): Frame
	local own, rest = Flux.split(props, SEARCH_OWN)
	local isEnabled = Flux.fallback(own.enabled, true)

	local root = Flux.new "Frame" {
		Flux.attr("Component", "SearchBar"),
		Flux.tag({
			Active = function()
				return isEnabled() and #own.query() > 0
			end,
			Disabled = function()
				return not isEnabled()
			end,
		}),
		Flux.new "TextBox" {
			Name = "Input",
			Text = Flux.model(own.query),
			PlaceholderText = own.placeholder,
			TextEditable = isEnabled,
			if own.onTextChanged then Flux.changed("Text", own.onTextChanged) else nil,
			if own.inputRef then Flux.ref(own.inputRef) else nil,
		},
	}
	return Flux.edit(root)(rest)
end

local function mountWithOverlay(
	host: Instance,
	overlayTarget: Instance,
	modalVisible: Flux.Node<boolean>,
	cardProps: Flux.Props<"Frame">?
): () -> ()
	return Flux.mount(function()
		local merged = Flux.merge({
			BackgroundTransparency = 0.25,
			Name = "MainPanel",
		}, cardProps)
		local panel = Flux.new "Frame"(merged)
		return {
			panel,
			Flux.portal(overlayTarget, {
				Flux.show(modalVisible, function()
					return Flux.new "Frame" { Name = "ModalDialog" }
				end),
			}),
		}
	end, host)
end

local function hydrateCard(card: Instance, title: Flux.Reactive<string>, subtitle: Flux.Reactive<string>): Instance
	return Flux.edit(card) {
		Flux.attr("Hydrated", true),
		Flux.Find.Child "Title" { Text = title },
		Flux.Find.Path "Body.Subtitle" { Text = subtitle },
	}
end

local function trackInstance(target: TextLabel): { text: Flux.Node<string>, category: Flux.Node<unknown>, highlighted: Flux.Node<boolean> }
	return {
		text = Flux.property(target, "Text"),
		category = Flux.attr(target, "Category"),
		highlighted = Flux.tag(target, "Highlighted"),
	}
end

return {
	SearchBar = SearchBar,
	mountWithOverlay = mountWithOverlay,
	hydrateCard = hydrateCard,
	trackInstance = trackInstance,
}
""",
    "T3": """\
--!strict
local Flux = require("./src")

export type TaskRecord = { id: number, name: string }

local function createBoard(initialTasks: { TaskRecord }, initialTags: { string })
	local _, board = Flux.scope(function(scope: Flux.Scope)
		local tasks = Flux.signal(initialTasks)
		local tags = Flux.signal(initialTags)
		local selectedId = Flux.signal(nil :: number?)
		local isSelected = Flux.selector(selectedId)
		local tab = Flux.signal("tasks")
		local drawerOpen = Flux.signal(true)

		local state = {
			scope = scope,
			tasks = tasks,
			tags = tags,
			selectedId = selectedId,
			isSelected = isSelected,
			tab = tab,
			drawerOpen = drawerOpen,
			taskMapCalls = 0,
			tagMapCalls = 0,
			taskNodes = nil :: any,
			tagNodes = nil :: any,
			tabView = nil :: any,
			selectionBanner = nil :: any,
			drawer = nil :: any,
			destroy = function()
				scope:Destroy()
			end,
		}

		state.taskNodes = Flux.forKey(tasks, function(item: TaskRecord)
			return item.id
		end, function(index, item: () -> TaskRecord): GuiObject
			state.taskMapCalls += 1
			const id = Flux.raw(item).id
			return Flux.new "TextButton" {
				LayoutOrder = index,
				Name = `Task_{id}`,
				Text = function()
					return item().name
				end,
				Flux.tag("Selected", function()
					return isSelected(id)
				end),
				Activated = function()
					selectedId:set(id)
				end,
			}
		end, function(): GuiObject
			return Flux.new "TextLabel" {
				Name = "EmptyTasks",
				Text = "No tasks",
			}
		end)

		state.tagNodes = Flux.forIndex(tags, function(index: number, tagNode)
			state.tagMapCalls += 1
			return Flux.new "TextLabel" {
				LayoutOrder = index,
				Text = tagNode,
			}
		end)

		state.tabView = Flux.switch(tab)({
			tasks = function()
				return Flux.new "TextLabel" { Name = "TasksTab", Text = "Tasks" }
			end,
			stats = function()
				return Flux.new "TextLabel" { Name = "StatsTab", Text = "Stats" }
			end,
			[Flux.otherwise] = function(currentTab)
				return Flux.new "TextLabel" {
					Name = "UnknownTab",
					Text = function()
						return `Unknown: {currentTab()}`
					end,
				}
			end,
		})

		state.selectionBanner = Flux.show(selectedId, function(idGetter)
			return Flux.new "TextLabel" {
				Name = "SelectedBanner",
				Text = function()
					return `Selected #{idGetter()}`
				end,
			}
		end, function()
			return Flux.new "TextLabel" {
				Name = "EmptyBanner",
				Text = "None",
			}
		end)

		state.drawer = Flux.presence(drawerOpen, function(exiting, done)
			Flux.effect(function()
				if exiting() then
					Flux.Clock.delay(0.2, done)
				end
			end)
			return Flux.new "Frame" {
				Name = "Drawer",
				Flux.tag("Exiting", exiting),
			}
		end)

		return state
	end)
	return board
end

return {
	createBoard = createBoard,
}
""",
    "T4": """\
--!strict
local Flux = require("./src")

local function buildPalette(brand: Color3)
	local lighter = Flux.Color.lighten(brand, 0.15)
	local darker = Flux.Color.lighten(brand, -0.15)
	local vivid = Flux.Color.saturate(brand, 0.12)
	local muted = Flux.Color.saturate(brand, -0.12)
	local complement = Flux.Color.rotateHue(brand, 180)
	local gray = Flux.Color.grayscale(brand)
	local halfMix = Flux.Color.mix(brand, complement, 0.5)
	local onBrand = Flux.Color.readable(brand)
	local contrastRatio = Flux.Color.contrast(brand, onBrand)
	local luminance = Flux.Color.luminance(brand)
	local oklabVector = Flux.Color.Oklab.fromRGB(brand)

	return {
		lighter = lighter,
		darker = darker,
		vivid = vivid,
		muted = muted,
		complement = complement,
		gray = gray,
		halfMix = halfMix,
		onBrand = onBrand,
		contrastRatio = contrastRatio,
		luminance = luminance,
		oklabVector = oklabVector,
	}
end

local function createAnimator(initialPos: number, initialAlpha: number)
	local _, anim = Flux.scope(function(scope: Flux.Scope)
		local targetPos = Flux.signal(initialPos)
		local posSpring = Flux.spring(targetPos, 4, 1)
		local targetAlpha = Flux.signal(initialAlpha)
		local cfg: Flux.TweenConfig = { Time = 0.4, EasingStyle = "Linear", EasingDirection = "Out" }
		local alphaTween: Flux.Tween<number> = Flux.tween(targetAlpha, cfg)

		return {
			scope = scope,
			targetPos = targetPos,
			posSpring = posSpring,
			targetAlpha = targetAlpha,
			alphaTween = alphaTween,
			impulse = function(deltaVelocity: number)
				posSpring:impulse(deltaVelocity)
			end,
			nudgeTarget = function(delta: number)
				posSpring:update(function(t: number): number
					return t + delta
				end)
			end,
			snapSpring = function(val: number)
				targetPos:set(val)
				posSpring:snap(val)
			end,
			snapTween = function(val: number)
				targetAlpha:set(val)
				alphaTween:snap(val)
			end,
			step = function(seconds: number)
				Flux.Clock.manual(true)
				Flux.Clock.step(seconds)
			end,
			destroy = function()
				scope:Destroy()
				Flux.Clock.reset()
			end,
		}
	end)
	return anim
end

return {
	buildPalette = buildPalette,
	createAnimator = createAnimator,
}
""",
    "T5": """\
--!strict
local Flux = require("./src")

local function createToolbar(config: {
	gap: Flux.Reactive<number>,
	cornerRadius: Flux.Reactive<number>,
	uiScale: Flux.Reactive<number>,
	customViewport: Flux.Node<Vector2>,
})
	local _, result = Flux.scope(function(scope: Flux.Scope)
		local screen = Flux.new "ScreenGui" {}
		local button = Flux.new "TextButton" {
			Name = "PrimaryButton",
			Position = UDim2.fromOffset(20, 20),
			Size = UDim2.fromOffset(100, 40),
			Flux.flex({ mode = "custom", grow = 2, shrink = 1, lineAlign = "center" }),
			Flux.aspectRatio(2, "fit", "width"),
		}
		local input = Flux.new "TextBox" {
			Name = "FilterBox",
			Position = UDim2.fromOffset(140, 20),
			Size = UDim2.fromOffset(120, 40),
			Flux.textSizeConstraint({ min = 12, max = 28 }),
		}
		local panel = Flux.new "Frame" {
			Parent = screen,
			Name = "ToolbarPanel",
			Position = UDim2.fromOffset(10, 10),
			Size = UDim2.fromOffset(300, 80),
			Flux.scale(config.uiScale),
			Flux.padding({ x = 12, top = 8, bottom = 8 }),
			Flux.corner(config.cornerRadius),
			Flux.stroke({ thickness = 2, mode = "border", joins = "miter" }),
			Flux.gradient({ color = { Color3.new(1, 1, 1), Color3.fromRGB(200, 220, 255) }, rotation = 90 }),
			Flux.list({ gap = config.gap, direction = "x", align = "center", justify = "between" }),
			Flux.sizeConstraint({ minWidth = 180, maxWidth = 720, minHeight = 40, maxHeight = 120 }),
			button,
			input,
		}
		local gridFrame = Flux.new "Frame" {
			Parent = screen,
			Name = "GridContainer",
			Flux.grid({ cell = Vector2.new(64, 64), gap = 6, fill = "x", maxCells = 4 }),
		}

		local searchSlot: Flux.ClockSlot = Flux.Clock.slot()
		local appliedQuery = ""
		local searchRuns = 0

		local surfaceScale = Flux.Responsive.scaleOf({
			viewport = config.customViewport,
			mode = "width",
			min = 0.5,
			max = 2.0,
		})
		local surfaceBreakpoint = Flux.Responsive.breakpointOf({
			viewport = config.customViewport,
			breakpoints = { phone = 520 },
		})

		return {
			scope = scope,
			screen = screen,
			panel = panel,
			button = button,
			input = input,
			gridFrame = gridFrame,
			searchSlot = searchSlot,
			scheduleSearch = function(query: string)
				searchSlot:delay(0.1, function()
					appliedQuery = query
					searchRuns += 1
				end)
			end,
			getSearchState = function(): (string, number)
				return appliedQuery, searchRuns
			end,
			isRobloxEnv = function(): boolean
				return Flux.Compat.isRoblox
			end,
			surfaceScale = surfaceScale,
			surfaceBreakpoint = surfaceBreakpoint,
			globalBreakpoint = Flux.Responsive.breakpoint,
			destroy = function()
				scope:Destroy()
			end,
		}
	end)
	return result
end

return {
	createToolbar = createToolbar,
}
""",
    "T6": """\
--!strict
local Flux = require("./src")

local AccentContext: Flux.Context<Color3> = Flux.context(Color3.fromRGB(40, 120, 240))

local OWN = Flux.own({
	title = Flux.prop() :: Flux.Reactive<string>,
	enabled = Flux.prop(true :: Flux.Reactive<boolean>),
	initialTags = Flux.prop() :: { string },
})

export type WidgetProps = Flux.Props<"TextButton", typeof(OWN)>

local function createLegacyWidget(props: WidgetProps)
	local _, widget = Flux.scope(function(scope: Flux.Scope)
		local own, rest = Flux.split(props, OWN)
		local isEnabled = Flux.fallback(own.enabled, true)

		local count = Flux.signal(0)
		local activeFilter = Flux.signal("all" :: string?)
		local initialTags: { string } = own.initialTags
		local store = Flux.store({ tags = table.clone(initialTags) })
		local buttonRef = Flux.signal(nil :: TextButton?)

		local hitFive = Flux.signal(false)
		Flux.effect(function()
			if count() == 5 then
				hitFive:set(true)
			end
		end)

		local countChanges = 0
		Flux.effect(Flux.on(count, function()
			Flux.untrack(function()
				local _curFilter = activeFilter()
				countChanges += 1
			end)
		end, true))

		local baseColor = AccentContext:get()
		local textColor = Flux.Color.readable(baseColor)
		local hoverColor = Flux.Color.rotateHue(baseColor, 45)

		local divisor = Flux.signal(2)
		local ratio = Flux.safe(function(): number
			if divisor() == 0 then
				error("zero")
			end
			return count() / divisor()
		end, -1)

		local textEvents = 0
		local root = Flux.new "TextButton" {
			Text = function()
				return `{Flux.read(own.title)}: {count()}`
			end,
			BackgroundColor3 = baseColor,
			TextColor3 = textColor,
			Flux.attr({ Role = "CounterWidget", Version = 2 }),
			Flux.tag("Active", isEnabled),
			Flux.changed("Text", function(_t: string)
				textEvents += 1
			end),
			Flux.ref(buttonRef),
			Flux.clean(scope),
			Activated = function()
				count:set(count() + 1)
			end,
		}
		Flux.edit(root)(rest)

		local liveText = Flux.property(root, "Text")

		local statusView = Flux.switch(activeFilter)({
			all = function()
				return Flux.new "TextLabel" { Text = "All" }
			end,
			[Flux.otherwise] = function(mode)
				return Flux.new "TextLabel" {
					Text = function()
						return `Filter: {tostring(mode())}`
					end,
				}
			end,
		})

		return {
			scope = scope,
			root = root,
			buttonRef = buttonRef,
			count = count,
			hitFive = hitFive,
			getCountChanges = function()
				return countChanges
			end,
			getTextEvents = function()
				return textEvents
			end,
			isEnabled = isEnabled,
			textColor = textColor,
			hoverColor = hoverColor,
			divisor = divisor,
			ratio = ratio,
			liveText = liveText,
			statusView = statusView,
			activeFilter = activeFilter,
			store = store,
			clearFilter = function()
				activeFilter:set(nil)
			end,
			addTag = function(t: string)
				Flux.Store.insert(store.tags, t)
			end,
			getViewport = function()
				return Flux.Responsive.viewport()
			end,
			destroy = function()
				Flux.dispose(scope)
			end,
		}
	end)
	return widget
end

return {
	AccentContext = AccentContext,
	createLegacyWidget = createLegacyWidget,
}
""",
    "T7": """\
--!strict
local Flux = require("./src")

local function createSyncedState()
	local round = Flux.Sync("Round", "Lobby")
	local coins = Flux.Sync("Coins", 0)
	local volume = Flux.Sync("Volume", 5):validate(function(_player: Player, value: unknown)
		if type(value) ~= "number" or value ~= value then
			return false
		end
		return true, math.clamp(value, 0, 10)
	end)
	local timer = Flux.Sync("Timer", 0):unreliable(true)

	return {
		round = round,
		coins = coins,
		volume = volume,
		timer = timer,
		setRound = function(nextRound: string)
			round:set(nextRound)
		end,
		awardCoins = function(player: Player, delta: number)
			coins:of(player):update(function(cur: number): number
				return cur + delta
			end)
		end,
		resetPlayerCoins = function(player: Player)
			coins:clear(player)
		end,
		isReady = function(): boolean
			return Flux.Sync.ready()
		end,
		flushNow = function()
			Flux.Sync.flush()
		end,
	}
end

return {
	createSyncedState = createSyncedState,
}
""",
    "T8": """\
--!strict
--!optimize 2
const Flux = require("./src")

export type Row = { id: number, name: string, score: number }

const CHIP_OWN = Flux.own({
	label = Flux.prop() :: Flux.Reactive<string>,
	active = Flux.prop(false :: Flux.Reactive<boolean>),
})
export type ChipProps = Flux.Props<"TextButton", typeof(CHIP_OWN)>

const function Chip(props: ChipProps): TextButton
	const own, rest = Flux.splitOwn(props, CHIP_OWN)
	return Flux.new "TextButton" {
		{
			Text = own.label,
			Flux.tag("Active", own.active),
		} :: Flux.Props<"TextButton">,
		rest,
	}
end

const function createFastHud(initialRows: { Row })
	const _, hud = Flux.scope(function(scope: Flux.Scope)
		const getX, setX = Flux.createSignal(0 :: number?)
		const getY, setY = Flux.createSignal(0)
		const cell = Flux.createMemo(function()
			return {
				cx = math.floor((getX() or 0) / 16),
				cy = math.floor(getY() / 16),
			}
		end, function(a, b)
			return a.cx == b.cx and a.cy == b.cy
		end)

		local cellRuns = 0
		Flux.createEffect(function()
			const _ = cell()
			cellRuns += 1
		end)

		local toneEvals = 0
		const sharedTone = Flux.computed(function(): Color3
			toneEvals += 1
			const x = getX() or 0
			return if x < 0 then Color3.fromRGB(230, 70, 70) else Color3.fromRGB(70, 210, 120)
		end)

		const bars = {
			Flux.new "Frame" { Name = "Bar1", BackgroundColor3 = sharedTone },
			Flux.new "Frame" { Name = "Bar2", BackgroundColor3 = sharedTone },
			Flux.new "Frame" { Name = "Bar3", BackgroundColor3 = sharedTone },
		}

		const rows = Flux.signal(initialRows)
		const getSelectedId, setSelectedId = Flux.createSignal(0)
		const isSelected = Flux.selector(getSelectedId)

		local tagChecks = 0
		const listHost = Flux.new "Frame" {
			Name = "ListHost",
			Flux.forKey(rows, function(r: Row)
				return r.id
			end, function(index, row: () -> Row)
				const id = Flux.raw(row).id
				return Flux.new "TextButton" {
					LayoutOrder = index,
					Text = function()
						const r = row()
						return `{r.name}: {r.score}`
					end,
					Flux.tag("Selected", function()
						tagChecks += 1
						return isSelected(id)
					end),
					Activated = function()
						setSelectedId(id)
					end,
				}
			end),
		}

		return {
			scope = scope,
			setX = setX,
			peekX = function(): number?
				return Flux.raw(getX)
			end,
			setY = setY,
			cell = cell,
			cellEffectRuns = function(): number
				return cellRuns
			end,
			sharedTone = sharedTone,
			bars = bars,
			toneEvalCount = function(): number
				return toneEvals
			end,
			rows = rows,
			getSelectedId = getSelectedId,
			setSelectedId = setSelectedId,
			isSelected = isSelected,
			listHost = listHost,
			tagCheckCount = function(): number
				return tagChecks
			end,
			destroy = function()
				scope:Destroy()
			end,
		}
	end)
	return hud
end

return {
	Chip = Chip,
	createFastHud = createFastHud,
}
""",
}


def run_self_test() -> int:
    print(f"Running self-test against gold solutions for T1-T{len(TASKS)}...")
    all_ok = True
    with ThreadPoolExecutor(max_workers=4) as pool:
        results = list(pool.map(lambda task: grade_task(task, GOLD_SOLUTIONS[task.task_id]), TASKS))
    for task, res in zip(TASKS, results):
        print(
            f"  {task.task_id} ({task.title}): "
            f"total={res['total_points']}/100 "
            f"(runtime={res['runtime_passed']}/{res['runtime_total']}, "
            f"type_errors={res['type_error_count']}, "
            f"idioms={res['idiom_passed']}/{res['idiom_total']})"
        )
        if res["total_points"] < 100.0:
            all_ok = False
            print("    Runtime failures:", res["runtime_failures"])
            print("    Type errors:", res["type_errors"])
            print("    Idiom failures:", res["idiom_failures"])
    return 0 if all_ok else 1


def main() -> int:
    parser = argparse.ArgumentParser(description="Deterministic grader for Flux 0.7.0 benchmark tasks")
    parser.add_argument("--gold", "--self-test", action="store_true", dest="gold", help="Validate grader against gold solutions")
    parser.add_argument("--task", choices=list(TASK_BY_ID.keys()), help="Task ID (T1-T8)")
    parser.add_argument("--submission", type=Path, help="Path to subagent submission file")
    parser.add_argument("--transcript", type=Path, help="Optional path to subagent transcript.jsonl")
    parser.add_argument("--out-json", type=Path, help="Optional path to write JSON result")
    args = parser.parse_args()

    if args.gold:
        return run_self_test()

    if not args.task or not args.submission:
        parser.error("--task and --submission are required unless --gold is used")

    task = TASK_BY_ID[args.task]
    raw = args.submission.read_text(encoding="utf-8")
    result = grade_task(task, raw, args.transcript)
    if args.out_json:
        args.out_json.parent.mkdir(parents=True, exist_ok=True)
        args.out_json.write_text(json.dumps(result, indent=2), encoding="utf-8")
    print(json.dumps(result, indent=2))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
