--!strict
--!optimize 2
--[[
Declarative Roblox instance creation (`new`), hydration (`edit`), templates (`template`), root mounting (`mount`),
portals (`portal`), directives (`attr`, `tag`, `changed`, `ref`, `clean`), per-class `Defaults`, global `Flags`, `Find`
selectors, and component prop helpers (`own`, `prop`, `split`, `splitOwn`, `takeChildren`, `merge`).

[Open Documentation](https://flux.kohl.gg/guide/roblox/creation)
]]

const Bind = require("./Bind")
const Clean = require("./Clean")
const Compat = require("./Compat")
const Flags = require("./Flags")
const Graph = require("./Graph")
const Type = require("./Type")

const IS_ROBLOX, Color3, Enum, Vector3 = Compat.isRoblox, Compat.Color3, Compat.Enum, Compat.Vector3
const compatTypeof, task, warn = Compat.typeof, Compat.task, Compat.warn
const dispose, effect = Graph.dispose, Graph.effect
const destroyInstance = Clean.destroyInstance
const cleanup, bindContext, isNode, untrack, isTracking =
	Graph.cleanup, Graph.bindContext, Graph.isNode, Graph.untrack, Graph.isTracking
const gi = Graph._internal
const get, isolate, suspend, snapshot, restore, kindOf, rawOwner, disposeBindList, lastScopedInst, bindPropFn, bindSignalProp, commitInstClean, coalesceInstClean, SignalMT, Node, hooksFlag, isComputed, onInternalDestroy =
	gi.Node.get,
	gi.isolate,
	gi.suspend,
	gi.snapshot,
	gi.restore,
	gi.kindOf,
	gi.rawOwner,
	gi.disposeBindList,
	gi.lastScopedInst,
	gi.bindPropFn,
	gi.bindSignalProp,
	gi.commitInstClean,
	gi.coalesceInstClean,
	gi.SignalMT,
	gi.Node,
	gi.hooksFlag,
	gi.isComputed,
	gi.onInternalDestroy
const newNode: (init: any) -> Graph.Node<any> = gi.new
const bindFrom, bindTo, bindToNew, bindToFn, releaseBinding, findBindList =
	Bind.from, Bind.to, Bind.toNew, Bind.toFn, Bind.release, Bind.findBindList
const disposeFast, isFastBind, instClean, orderState, hasFrozenBind, MODEL_SYMBOL, BIND_DATA_KEY, getInstRef, placeChildOrder, placeNewChildrenOrder, isLayoutObject, markLayoutParent, enableLayoutParent, autoOrderFloor, hasAutoFloor =
	Bind.disposeFast,
	Bind.isFastBind,
	Bind.instClean,
	Bind.orderState,
	Bind.hasFrozenBind,
	Bind.MODEL_SYMBOL,
	Bind.BIND_DATA_KEY,
	Bind.getInstRef,
	Bind.placeChildOrder,
	Bind.placeNewChildrenOrder,
	Bind.isLayoutObject,
	Bind.markLayoutParent,
	Bind.enableLayoutParent,
	Bind.autoOrderFloor,
	Bind.hasAutoFloor
const recentNonLayout: { Instance? } = setmetatable({ nil, nil, nil, nil }, { __mode = "v" }) :: any
local recentNLIdx = 0
const attachToBinding, isModel, onChanged, onTagChanged = Bind.attach, Bind.isModel, Bind.onChanged, Bind.onTagChanged
const setAttribute = Bind.setAttribute

-- Defaults & Find -----------------------------------------------------------------------------------------------------

const Defaults: { [string]: { [string]: unknown } } = {}
const builtinDefaults: { [string]: { [string]: unknown } } = {}
const fastDefaults: { [string]: ((any, { [string]: any }, { [any]: any }) -> ())? } = {}
local anyBuiltinMutated = false
if Color3 ~= nil and Enum ~= nil and Vector3 ~= nil then
	const WHITE, BLACK = Color3.new(1, 1, 1), Color3.new(0, 0, 0)
	const gui: { [string]: unknown } = { BackgroundColor3 = WHITE, BorderSizePixel = 0 }
	const txt = table.clone(gui)
	txt.Font, txt.Text, txt.TextColor3 = Enum.Font.SourceSans, "", BLACK
	Defaults.Part = { Material = Enum.Material.SmoothPlastic, Size = Vector3.new(1, 1, 1), Anchored = true }
	const groups: { { any } } = {
		{
			{ "BillboardGui", "ScreenGui", "SurfaceGui" },
			{ ResetOnSpawn = false, ZIndexBehavior = Enum.ZIndexBehavior.Sibling },
		},
		{ { "Frame", "ImageButton", "ImageLabel", "VideoFrame", "ViewportFrame", "ScrollingFrame" }, gui },
		{ { "TextBox", "TextButton", "TextLabel" }, txt },
		{
			{ "UIListLayout", "UIGridLayout", "UITableLayout", "UIPageLayout" },
			{ SortOrder = Enum.SortOrder.LayoutOrder },
		},
	}
	for _, g in groups do
		for _, n in g[1] do
			Defaults[n] = table.clone(g[2])
		end
	end
	Defaults.SurfaceGui.PixelsPerStud, Defaults.SurfaceGui.SizingMode = 50, Enum.SurfaceGuiSizingMode.PixelsPerStud
	Defaults.ImageButton.AutoButtonColor, Defaults.ScrollingFrame.ScrollBarImageColor3 = false, BLACK
	Defaults.TextBox.ClearTextOnFocus, Defaults.TextButton.AutoButtonColor = false, false

	const function applyGuiDef(rawInst: any, d: { [string]: any }, seen: { [any]: any })
		if seen.BackgroundColor3 == nil then
			const v = d.BackgroundColor3
			if v ~= nil then
				rawInst.BackgroundColor3 = v
			end
		end
		if seen.BorderSizePixel == nil then
			const v = d.BorderSizePixel
			if v ~= nil then
				rawInst.BorderSizePixel = v
			end
		end
	end
	const function applyTextDef(rawInst: any, d: { [string]: any }, seen: { [any]: any })
		applyGuiDef(rawInst, d, seen)
		if seen.Font == nil and seen.FontFace == nil then
			const v = d.Font
			if v ~= nil then
				rawInst.Font = v
			end
		end
		if seen.Text == nil then
			const v = d.Text
			if v ~= nil then
				rawInst.Text = v
			end
		end
		if seen.TextColor3 == nil then
			const v = d.TextColor3
			if v ~= nil then
				rawInst.TextColor3 = v
			end
		end
	end
	const function applyTextButtonDef(rawInst: any, d: { [string]: any }, seen: { [any]: any })
		applyTextDef(rawInst, d, seen)
		if seen.AutoButtonColor == nil then
			const v = d.AutoButtonColor
			if v ~= nil then
				rawInst.AutoButtonColor = v
			end
		end
	end
	const function applyTextBoxDef(rawInst: any, d: { [string]: any }, seen: { [any]: any })
		applyTextDef(rawInst, d, seen)
		if seen.ClearTextOnFocus == nil then
			const v = d.ClearTextOnFocus
			if v ~= nil then
				rawInst.ClearTextOnFocus = v
			end
		end
	end
	const function applyImageButtonDef(rawInst: any, d: { [string]: any }, seen: { [any]: any })
		applyGuiDef(rawInst, d, seen)
		if seen.AutoButtonColor == nil then
			const v = d.AutoButtonColor
			if v ~= nil then
				rawInst.AutoButtonColor = v
			end
		end
	end
	const function applyScrollingDef(rawInst: any, d: { [string]: any }, seen: { [any]: any })
		applyGuiDef(rawInst, d, seen)
		if seen.ScrollBarImageColor3 == nil then
			const v = d.ScrollBarImageColor3
			if v ~= nil then
				rawInst.ScrollBarImageColor3 = v
			end
		end
	end
	const function applyLayerDef(rawInst: any, d: { [string]: any }, seen: { [any]: any })
		if seen.ResetOnSpawn == nil then
			const v = d.ResetOnSpawn
			if v ~= nil then
				rawInst.ResetOnSpawn = v
			end
		end
		if seen.ZIndexBehavior == nil then
			const v = d.ZIndexBehavior
			if v ~= nil then
				rawInst.ZIndexBehavior = v
			end
		end
	end
	const function applySurfaceDef(rawInst: any, d: { [string]: any }, seen: { [any]: any })
		applyLayerDef(rawInst, d, seen)
		if seen.PixelsPerStud == nil then
			const v = d.PixelsPerStud
			if v ~= nil then
				rawInst.PixelsPerStud = v
			end
		end
		if seen.SizingMode == nil then
			const v = d.SizingMode
			if v ~= nil then
				rawInst.SizingMode = v
			end
		end
	end
	const function applyLayoutDef(rawInst: any, d: { [string]: any }, seen: { [any]: any })
		if seen.SortOrder == nil then
			const v = d.SortOrder
			if v ~= nil then
				rawInst.SortOrder = v
			end
		end
	end
	const function applyPartDef(rawInst: any, d: { [string]: any }, seen: { [any]: any })
		if seen.Material == nil then
			const v = d.Material
			if v ~= nil then
				rawInst.Material = v
			end
		end
		if seen.Size == nil then
			const v = d.Size
			if v ~= nil then
				rawInst.Size = v
			end
		end
		if seen.Anchored == nil then
			const v = d.Anchored
			if v ~= nil then
				rawInst.Anchored = v
			end
		end
	end
	fastDefaults.Frame, fastDefaults.ImageLabel, fastDefaults.VideoFrame, fastDefaults.ViewportFrame =
		applyGuiDef, applyGuiDef, applyGuiDef, applyGuiDef
	fastDefaults.ImageButton, fastDefaults.ScrollingFrame = applyImageButtonDef, applyScrollingDef
	fastDefaults.TextLabel, fastDefaults.TextButton, fastDefaults.TextBox =
		applyTextDef, applyTextButtonDef, applyTextBoxDef
	fastDefaults.ScreenGui, fastDefaults.BillboardGui, fastDefaults.SurfaceGui =
		applyLayerDef, applyLayerDef, applySurfaceDef
	fastDefaults.UIListLayout, fastDefaults.UIGridLayout, fastDefaults.UITableLayout, fastDefaults.UIPageLayout =
		applyLayoutDef, applyLayoutDef, applyLayoutDef, applyLayoutDef
	fastDefaults.Part = applyPartDef
	for cls, orig in Defaults do
		builtinDefaults[cls] = orig
		setmetatable(orig, {
			__newindex = function(self: any, k: any, v: any)
				if self == orig then
					fastDefaults[cls] = nil
					anyBuiltinMutated = true
				end
				rawset(self, k, v)
			end,
		})
	end
end
const FIND_SYMBOL: any, rawGame: any = table.freeze({ type = "Symbol" }), game
const PROP_DEFAULT: any = table.freeze({ type = "PropDefault" })
const DIRECTIVE_SYMBOL: any = table.freeze({ type = "Directive" })
const DIR_ATTR, DIR_ATTR_MAP, DIR_TAG, DIR_TAG_NAMED, DIR_CHANGED, DIR_CHANGED_MAP, DIR_REF, DIR_CLEAN =
	1, 2, 3, 4, 5, 6, 7, 8
const EMPTY_CLEAN_DIR: any = table.freeze({ DIRECTIVE_SYMBOL, DIR_CLEAN, nil })

const function makeSelector(find: any): any
	const fn = if type(find) ~= "string"
		then find
		elseif IS_ROBLOX then rawGame[find]
		else function(inst: any, q: string): any
			return inst[find](inst, q)
		end
	return function(query: string)
		return function(props: Type.Map<any>)
			return { FIND_SYMBOL, fn, props, query }
		end
	end
end
const function push<T>(list: { T }?, v: T): { T }
	const out = list or {}
	out[#out + 1] = v
	return out
end
const function isDefaultSpec(s: any): boolean
	return type(s) == "table" and rawget(s, 1) == PROP_DEFAULT
end
const function isKeyList(g: { [any]: any }): boolean
	return g[1] ~= nil and g[1] ~= true and not isDefaultSpec(g[1])
end
const function isFiniteInt(k: any): boolean
	return type(k) == "number" and k == math.floor(k) and math.abs(k) ~= math.huge
end
const function rawAddTag(inst: Instance, tag: string)
	inst:AddTag(tag)
end
const function rawRemoveTag(inst: Instance, tag: string)
	inst:RemoveTag(tag)
end
const function isPlainTbl(v: any): boolean
	return type(v) == "table" and getmetatable(v) == nil and not table.isfrozen(v)
end
--- @ignore
type Selection = Type.Selection
-- A `string` that isn't a literal resolves to plain `Instance`. Any other name reaches `index` unchanged, so an unknown
-- class fails there. Never pass `keyof` a class map to a type function, and keep this out of `Type`, whose lists
-- it would convert: both cost time on every editor keystroke.
--- @ignore
type function classNameKey(name: type): type
	return if name:is("string") or name:is("any") then types.singleton("Instance") else name
end
--- @ignore
type Resolve<Name> = index<Type.Creatable & { Instance: Instance }, classNameKey<Name>>
--- @ignore
type ResolveEditable<Name> = index<Type.Editable, classNameKey<Name>>
--- @ignore
type ClassSelector = <T>(
	className: T | keyof<Type.Editable>
) -> (Type.ConstructorProperties<ResolveEditable<T>, Instance>) -> Selection
--- @ignore
type QuerySelector = (query: string) -> ({ read [string | number]: any }) -> Selection
--- @ignore
type ParentSelector = () -> ({ read [string | number]: any }) -> Selection

const function resolveFind(
	applied: { any },
	inst: Instance,
	apply: (Instance, Type.Map<any>, ...any) -> ...any,
	setRefs: { any }
)
	const q, res, props = applied[4], applied[2](inst, applied[4]), applied[3]
	const kind, who = kindOf(res), if q == nil then "a Find selector" else `query "{q}"`
	if kind == "Instance" then
		apply(res, props, setRefs)
	elseif kind == "table" then
		for _, item in res do
			if kindOf(item) == "Instance" then
				apply(item, props, setRefs)
			else
				warn(`[Flux] Instance expected for {who}, got {compatTypeof(item)}`)
			end
		end
	else
		warn(`[Flux] Instance expected for {who}, got {compatTypeof(res)}`)
	end
end

--[[
Instance selectors (`Child`, `Descendant`, `Ancestor`, `Parent`, `Path`, `Query`, and class/`IsA` variants) for
hydrating trees inside [`Flux.new`](https://flux.kohl.gg/guide/roblox/creation) or
[`Flux.edit`](https://flux.kohl.gg/guide/roblox/hydration).

[Open Documentation](https://flux.kohl.gg/guide/roblox/hydration#instance-selectors-flux-find)
]]
const Find = table.freeze({
	--[[
	Selects the first ancestor named `name` via
	[`Instance:FindFirstAncestor`](https://create.roblox.com/docs/reference/engine/classes/Instance#FindFirstAncestor)
	and applies the property table to it.

	[Open Documentation](https://flux.kohl.gg/guide/roblox/hydration#available-selectors)
	]]
	Ancestor = makeSelector("FindFirstAncestor") :: QuerySelector,
	--[[
	Selects the first ancestor of class `className` via
	[`Instance:FindFirstAncestorOfClass`](https://create.roblox.com/docs/reference/engine/classes/Instance#FindFirstAncestorOfClass)
	and applies the property table to it.

	[Open Documentation](https://flux.kohl.gg/guide/roblox/hydration#available-selectors)
	]]
	AncestorClass = makeSelector("FindFirstAncestorOfClass") :: ClassSelector,
	--[[
	Selects the first ancestor matching `IsA(className)` via
	[`Instance:FindFirstAncestorWhichIsA`](https://create.roblox.com/docs/reference/engine/classes/Instance#FindFirstAncestorWhichIsA)
	and applies the property table to it.

	[Open Documentation](https://flux.kohl.gg/guide/roblox/hydration#available-selectors)
	]]
	AncestorIsA = makeSelector("FindFirstAncestorWhichIsA") :: ClassSelector,
	--[[
	Selects the first direct child named `name` via
	[`Instance:FindFirstChild`](https://create.roblox.com/docs/reference/engine/classes/Instance#FindFirstChild)
	and applies the property table to it.

	[Open Documentation](https://flux.kohl.gg/guide/roblox/hydration#available-selectors)
	]]
	Child = makeSelector("FindFirstChild") :: QuerySelector,
	--[[
	Selects the first direct child of class `className` via
	[`Instance:FindFirstChildOfClass`](https://create.roblox.com/docs/reference/engine/classes/Instance#FindFirstChildOfClass)
	and applies the property table to it.

	[Open Documentation](https://flux.kohl.gg/guide/roblox/hydration#available-selectors)
	]]
	ChildClass = makeSelector("FindFirstChildOfClass") :: ClassSelector,
	--[[
	Selects the first direct child matching `IsA(className)` via
	[`Instance:FindFirstChildWhichIsA`](https://create.roblox.com/docs/reference/engine/classes/Instance#FindFirstChildWhichIsA)
	and applies the property table to it.

	[Open Documentation](https://flux.kohl.gg/guide/roblox/hydration#available-selectors)
	]]
	ChildIsA = makeSelector("FindFirstChildWhichIsA") :: ClassSelector,
	--[[
	Selects the first descendant named `name` via `Instance:FindFirstChild(name, true)` and applies the property table
	to it.

	[Open Documentation](https://flux.kohl.gg/guide/roblox/hydration#available-selectors)
	]]
	Descendant = makeSelector(function(i: Instance, n: string): Instance?
		return i:FindFirstChild(n, true)
	end) :: QuerySelector,
	--[[
	Selects the target's [`Instance.Parent`](https://create.roblox.com/docs/reference/engine/classes/Instance#Parent)
	and applies the property table to it (`Find.Parent() { ... }`).

	[Open Documentation](https://flux.kohl.gg/guide/roblox/hydration#available-selectors)
	]]
	Parent = makeSelector(function(i: Instance): Instance?
		return i.Parent
	end) :: ParentSelector,
	--[[
	Walks a `.`-separated child path from the target (`Parent` or `^` climbs to `Instance.Parent`) and applies the
	property table to the final [`Instance`](https://create.roblox.com/docs/reference/engine/classes/Instance).

	[Open Documentation](https://flux.kohl.gg/guide/roblox/hydration#available-selectors)
	]]
	Path = makeSelector(function(inst: Instance, pathStr: string): Instance?
		local cur: Instance? = inst
		for _, seg in string.split(pathStr, ".") do
			if seg ~= "" and cur ~= nil then
				cur = if seg == "Parent" or seg == "^" then cur.Parent else cur:FindFirstChild(seg)
			end
		end
		return cur
	end) :: QuerySelector,
	--[[
	Selects every descendant matching a Roblox query string via
	[`Instance:QueryDescendants`](https://create.roblox.com/docs/reference/engine/classes/Instance#QueryDescendants)
	and applies the property table to each match.

	[Open Documentation](https://flux.kohl.gg/guide/roblox/hydration#available-selectors)
	]]
	Query = makeSelector("QueryDescendants") :: QuerySelector,
	--[[
	Selects the first descendant matching a Roblox query string via
	[`Instance:QueryDescendants`](https://create.roblox.com/docs/reference/engine/classes/Instance#QueryDescendants)
	and applies the property table to it.

	[Open Documentation](https://flux.kohl.gg/guide/roblox/hydration#available-selectors)
	]]
	QueryFirst = makeSelector(function(i: Instance, q: string): Instance?
		return i:QueryDescendants(q)[1]
	end) :: QuerySelector,
})

-- Split, Own, Prop, Merge, TakeChildren -------------------------------------------------------------------------------

--[[
Members of `T` that a `Flux.split` group named by `G` receives. Required members stay required; when key names are only
known as `string` (an unannotated array), every member becomes optional.

[Open Documentation](https://flux.kohl.gg/guide/concepts/components#splitting-props-with-flux-split)
]]
export type Pick<T, G> = Type.Pick<T, G>

--[[
Members of `T` that no `Flux.split` group claimed: properties forwarded to the root instance.

[Open Documentation](https://flux.kohl.gg/guide/concepts/components#splitting-props-with-flux-split)
]]
export type Omit<T, G> = Type.Omit<T, G>

const schemasWithDefaults: { [any]: boolean } = setmetatable({}, { __mode = "k" })
const takenOrderFrom: { [any]: number } = setmetatable({}, { __mode = "k" })

const function merge(...: any): any
	local merged: { [any]: any }? = nil
	for i = 1, select("#", ...) do
		const src = select(i, ...)
		if src ~= nil then
			if type(src) ~= "table" then
				error(`Flux.merge expects tables or nil, got {compatTypeof(src)}`, 2)
			elseif merged == nil and getmetatable(src) == nil then
				merged = table.clone(src)
				continue
			end
			const out = merged or {}
			for k, v in src do
				out[k] = v
			end
			merged = out
		end
	end
	return table.freeze(merged or {})
end
const function prop(...: any): any
	const d = if select("#", ...) > 0 then select(1, ...) else nil
	return if d == nil then true else table.freeze({ PROP_DEFAULT, d })
end
const function own(...: { [string]: any }): any
	const schema = {}
	local hasDefaults = false
	for i = 1, select("#", ...) do
		const part: any = select(i, ...)
		if part ~= nil then
			if type(part) ~= "table" then
				error(`Flux.own expects table at argument #{i}, got {compatTypeof(part)}`, 2)
			end
			for k, v in part do
				schema[k], hasDefaults = v, hasDefaults or isDefaultSpec(v)
			end
		end
	end
	schemasWithDefaults[schema] = hasDefaults
	return table.freeze(schema)
end
const function clonePlainDefault(v: any, seen: { [any]: any }?): any
	if not isPlainTbl(v) then
		return v
	elseif seen and seen[v] ~= nil then
		return seen[v]
	end
	const copy = table.clone(v)
	local ns = seen
	if ns then
		ns[v] = copy
	end
	for k, sv in copy do
		if isPlainTbl(sv) then
			ns = ns or { [v] = copy }
			copy[k] = clonePlainDefault(sv, ns)
		end
	end
	return copy
end
const function applyDefaults(target: { [any]: any }, schema: { [any]: any }, owners: { [any]: number }?, idx: number?)
	local has = schemasWithDefaults[schema]
	if has == nil then
		has = false
		for _, spec in schema do
			if isDefaultSpec(spec) then
				has = true
				break
			end
		end
		if table.isfrozen(schema) then
			schemasWithDefaults[schema] = has
		end
	end
	if has then
		for k, spec in schema do
			if target[k] == nil and (owners == nil or owners[k] == idx) and isDefaultSpec(spec) then
				target[k] = clonePlainDefault(rawget(spec, 2))
			end
		end
	end
end
const function split(props: any, keys: any, ...: any): ...any
	const extra, isTbl = select("#", ...), type(props) == "table"
	if extra == 0 and keys == nil then
		if not isTbl then
			return {}
		elseif getmetatable(props) == nil then
			return table.clone(props)
		end
		const out: { [any]: any } = {}
		for k, v in props do
			out[k] = v
		end
		return out
	elseif extra == 0 and type(keys) == "table" and not isKeyList(keys) then
		const own, rest = {}, {}
		if isTbl then
			for k, v in props do
				const dst = if keys[k] ~= nil then own else rest
				dst[k] = v
			end
		end
		applyDefaults(own, keys, nil, nil)
		return own, rest
	end
	const groups = table.pack(keys, ...)
	const count, owners: { [any]: number }, isSchema: { [number]: boolean }, results: any = groups.n, {}, {}, {}
	for i = 1, count do
		const g = groups[i]
		const kl = type(g) ~= "table" or isKeyList(g)
		results[i], isSchema[i] = {}, not kl
		if type(g) == "table" then
			for k, v in g do
				const name = if kl then v else k
				if owners[name] == nil then
					owners[name] = i
				end
			end
		end
	end
	const rest = {}
	results[count + 1] = rest
	if isTbl then
		for k, v in props do
			const o = owners[k]
			const dst = if o ~= nil then results[o] else rest
			dst[k] = v
		end
	end
	for i = 1, count do
		if isSchema[i] then
			applyDefaults(results[i], groups[i], owners, i)
		end
	end
	return table.unpack(results, 1, count + 1)
end
const function isTakeableChild(v: any, seen: { [any]: boolean? }?): boolean
	if kindOf(v) == "Instance" then
		return (v :: Instance):IsA("GuiObject")
	elseif isNode(v) or Bind.isPortal(v) then
		return true
	elseif
		type(v) ~= "table"
		or isModel(v)
		or rawget(v, 1) == FIND_SYMBOL
		or rawget(v, 1) == DIRECTIVE_SYMBOL
		or (seen and seen[v])
	then
		return false
	end
	const ns: { [any]: boolean? } = seen or {}
	ns[v] = true
	local ok = false
	for k, sv in v do
		if not isFiniteInt(k) or not isTakeableChild(sv, ns) then
			ns[v] = nil
			return false
		end
		ok = true
	end
	ns[v] = nil
	return ok
end
const function sortedIntKeys(tbl: { [any]: any }, filter: boolean, rest: { [any]: any }?): { number }
	const keys: { number } = {}
	local n, last, sorted = 0, -math.huge, true
	for k, v in tbl do
		if not filter or (isFiniteInt(k) and isTakeableChild(v, nil)) then
			n += 1
			keys[n], sorted, last = k, sorted and k >= last, k
		elseif rest then
			rest[k] = v
		end
	end
	if n > 1 and not sorted then
		table.sort(keys)
	end
	return keys
end
const function appendOrdered(taken: { any }, child: any, orderFrom: number, seen: { [any]: boolean? }?)
	if kindOf(child) == "Instance" then
		const place = #taken + 1
		Bind.setAutoOrder(child, orderFrom + place)
		taken[place] = child
	elseif isNode(child) or Bind.isPortal(child) then
		taken[#taken + 1] = child
	elseif not (seen and seen[child]) then
		const ns: { [any]: boolean? } = seen or {}
		ns[child] = true
		for _, k in sortedIntKeys(child, false, nil) do
			appendOrdered(taken, child[k], orderFrom, ns)
		end
		ns[child] = nil
	end
end
const function takeChildren(props: any, orderFrom: number?): ({ any }, { [any]: any })
	if props == nil then
		return {}, {}
	elseif type(props) ~= "table" then
		error(`Flux.takeChildren expects a table or nil, got {compatTypeof(props)}`, 2)
	end
	const rest: { [any]: any } = {}
	const keys = sortedIntKeys(props, true, rest)
	const taken = table.create(#keys)
	for place, key in keys do
		if orderFrom ~= nil then
			appendOrdered(taken, props[key], orderFrom, nil)
		else
			taken[place] = props[key]
		end
	end
	if orderFrom ~= nil and #taken > 0 then
		takenOrderFrom[taken] = orderFrom
	end
	return taken, rest
end

-- Tags ----------------------------------------------------------------------------------------------------------------

const WEAK_V: any = table.freeze({ __mode = "v" })
const tagCounts: { [Instance]: { [string]: number } } = setmetatable({}, { __mode = "k" })
const namedTagClaims: { [Instance]: { [string]: (inst: Instance, strip: boolean) -> () } } = setmetatable(
	{},
	{ __mode = "k" }
)

const function setTagCount(inst: Instance, tag: string, on: boolean, apply: boolean)
	const counts = tagCounts[inst]
	const prev = counts and counts[tag]
	if on then
		const c = counts or {}
		tagCounts[inst], c[tag] = c, (prev or 0) + 1
		if apply and not prev then
			isolate(rawAddTag, inst, tag)
		end
	elseif prev and prev > 1 then
		(counts :: { [string]: number })[tag] = prev - 1
	else
		if counts then
			counts[tag] = nil
			if next(counts) == nil then
				tagCounts[inst] = nil
			end
		end
		if apply then
			isolate(rawRemoveTag, inst, tag)
		end
	end
end
const function stripTag(inst: Instance, tag: string)
	const c = tagCounts[inst]
	if (not c or not c[tag]) and inst:HasTag(tag) then
		isolate(rawRemoveTag, inst, tag)
	end
end
const function dropClaim(inst: Instance, tag: string, expected: ((Instance, boolean) -> ())?, strip: boolean)
	const claims = namedTagClaims[inst]
	const rel = claims and claims[tag]
	if rel and (expected == nil or rel == expected) then
		claims[tag] = nil
		if next(claims) == nil then
			namedTagClaims[inst] = nil
		end
		rel(inst, strip)
	end
end
const function claimTag(inst: Instance, tag: string, rel: (Instance, boolean) -> (), clean: { any })
	const claims = namedTagClaims[inst] or {}
	namedTagClaims[inst], claims[tag] = claims, rel
	clean[#clean + 1] = function()
		dropClaim(inst, tag, rel, false)
	end
end
const function holdStaticTag(inst: Instance, tag: string, clean: { any }, named: boolean)
	local released = false
	const function rel(target: Instance, strip: boolean)
		if not released then
			released = true
			setTagCount(target, tag, false, strip)
		end
	end
	if named then
		claimTag(inst, tag, rel, clean)
	else
		clean[#clean + 1] = function()
			rel(inst, false)
		end
	end
	setTagCount(inst, tag, true, true)
end
const function resolveTagNode(val: any, clean: { any }): (Graph.Node<any>?, Graph.Node<any>?)
	if type(val) == "function" then
		const made = isolate(newNode, val)
		clean[#clean + 1] = made
		return made, made
	end
	return if isNode(val) then val :: Graph.Node<any> else nil, nil
end
const function createWeakTagEffect(
	inst: Instance,
	made: Graph.Node<any>?,
	clean: { any },
	onRun: () -> (),
	onDispose: (() -> ())?
): ({ Instance? }, () -> boolean)
	const instRef: { Instance? } = setmetatable({ inst }, WEAK_V) :: any
	local disposed = false
	local effRef: Graph.Node<any>? = nil
	const function disposeAll(): boolean
		if disposed then
			return false
		end
		disposed = true
		if onDispose then
			onDispose()
		end
		if effRef then
			effRef:Destroy()
		end
		if made then
			made:Destroy()
		end
		return true
	end
	const eff = isolate(effect, function()
		if instRef[1] == nil then
			disposeAll()
			return
		end
		onRun()
	end)
	effRef = eff
	clean[#clean + 1] = eff
	return instRef, disposeAll
end
const function bindNamedTag(inst: Instance, tag: string, val: any, clean: { any }, seenTags: { [string]: boolean }?)
	if seenTags then
		if seenTags[tag] then
			return
		end
		seenTags[tag] = true
	end
	dropClaim(inst, tag, nil, true)
	const modelNode: any = if isModel(val) then val[2] else nil
	const modelSetter: ((any) -> unknown)? = if isModel(val) then val[3] else nil
	local node: Graph.Node<any>?, made: Graph.Node<any>? = nil, nil
	if modelNode ~= nil then
		node = modelNode
	else
		node, made = resolveTagNode(val, clean)
	end
	if node ~= nil then
		const tagNode: Graph.Node<any> = node
		local active, released, disconnect: (() -> ())? = false, false, nil
		local instRef: { Instance? } = {}
		local disposeAll: () -> boolean
		const function sync(nextOn: boolean, apply: boolean)
			const target = instRef[1]
			if released then
				return
			elseif target == nil then
				disposeAll()
				return
			end
			if nextOn ~= active then
				active = nextOn
				setTagCount(target, tag, nextOn, apply)
			elseif apply and not nextOn then
				stripTag(target, tag)
			end
		end
		instRef, disposeAll = createWeakTagEffect(inst, made, clean, function()
			sync(not not get(tagNode), true)
		end, function()
			released = true
			if disconnect then
				disconnect()
			end
		end)
		-- An immediate CollectionService listener can replace the claim during the first write.
		claimTag(inst, tag, function(target: Instance, strip: boolean)
			if disposeAll() and active then
				active = false
				setTagCount(target, tag, false, strip)
			end
		end, clean)
		sync(not not tagNode:peek(), true)
		if modelNode ~= nil and not released then
			const initial = inst:HasTag(tag)
			sync(initial, false)
			if modelSetter ~= nil then
				modelSetter(initial)
			else
				modelNode:set(initial)
			end
			disconnect = Bind.bindDestroy(
				modelNode,
				onTagChanged(inst, tag, function(h)
					sync(h, false)
					if modelSetter ~= nil then
						modelSetter(h)
					else
						modelNode:set(h)
					end
				end)
			)
			clean[#clean + 1] = disconnect
		end
	elseif val then
		holdStaticTag(inst, tag, clean, true)
	else
		stripTag(inst, tag)
	end
end
const function bindTag(
	inst: Instance,
	val: any,
	clean: { any },
	seenTags: { [string]: boolean }?,
	seenTables: { [any]: boolean }?
)
	if type(val) == "string" then
		if val == "" then
			error("Flux.tag tag name cannot be empty", 0)
		end
		if seenTags and seenTags[val] then
			return
		end
		holdStaticTag(inst, val, clean, false)
		return
	elseif isModel(val) then
		error(
			'Flux.tag does not accept Flux.model; use Flux.tag("TagName", Flux.model(node)) or Flux.tag({ TagName = Flux.model(node) })',
			0
		)
	end
	const node, made = resolveTagNode(val, clean)
	if node ~= nil then
		local curSet: { [string]: boolean } = {}
		local instRef: { Instance? } = {}
		local disposeAll: () -> boolean
		const function diffTags(nextSet: { [string]: boolean }, apply: boolean)
			const target = instRef[1]
			if target == nil then
				curSet = nextSet
				disposeAll()
				return
			end
			for t in nextSet do
				if not curSet[t] then
					setTagCount(target, t, true, apply)
				end
			end
			for t in curSet do
				if not nextSet[t] then
					setTagCount(target, t, false, apply)
				end
			end
			curSet = nextSet
		end
		const function update(newTag: string | { string })
			if instRef[1] == nil then
				diffTags({}, false)
				return
			end
			const nextSet: { [string]: boolean } = {}
			if type(newTag) == "table" then
				for _, t in newTag do
					if type(t) == "string" and t ~= "" then
						nextSet[t] = true
					end
				end
			elseif type(newTag) == "string" and newTag ~= "" then
				nextSet[newTag] = true
			end
			diffTags(nextSet, true)
		end
		instRef, disposeAll = createWeakTagEffect(inst, made, clean, function()
			update(get(node))
		end, nil)
		update(node:peek())
		clean[#clean + 1] = function()
			if disposeAll() then
				diffTags({}, false)
			end
		end
	elseif type(val) == "table" then
		const visited = seenTables or {}
		if visited[val] then
			return
		end
		visited[val] = true
		for k, v in val do
			if type(k) == "string" then
				if k == "" then
					error("Flux.tag tag name cannot be empty", 0)
				end
				bindNamedTag(inst, k, v, clean, seenTags)
			end
		end
		for k, v in val do
			if type(k) == "number" then
				bindTag(inst, v, clean, seenTags, visited)
			end
		end
	end
end

-- Directives ----------------------------------------------------------------------------------------------------------

--- @ignore
type TagValue = boolean? | (() -> boolean?) | Type.PropSource<boolean?> | Type.PropSource<boolean>
--- @ignore
type TagNames =
	string
	| Graph.Node<string | { read [number]: string } | nil>
	| (() -> string | { read [number]: string } | nil)
--- @ignore
type ChangedListener = (value: any) -> ()
--- @ignore
type TagChangedListener = (present: boolean) -> ()
--- @ignore
type function CheckAttrMap(map: type)
	if not map:is("table") or map:metatable() ~= nil then
		return types.never
	end
	const brands = {
		"__fluxNode",
		"__fluxModel",
		"__fluxScope",
		"__fluxSlot",
		"__fluxContext",
		"__fluxAsync",
		"__fluxOwner",
		"__fluxOtherwise",
	}
	for _, brand in brands do
		if map:readproperty(types.singleton(brand)) ~= nil then
			return types.never
		end
	end
	const idx = map:indexer()
	if idx and not idx.index:is("string") then
		return types.never
	end
	return types.unknown
end
--- @ignore
type function CheckMap(map: type, value: type, item: type)
	if not map:is("table") then
		return types.never
	end
	for _, prop in map:properties() do
		if not prop.read or not prop.read:issubtypeof(value) then
			return types.never
		end
	end
	const idx = map:indexer()
	if idx and not idx.readresult:issubtypeof(if idx.index:is("number") then item else value) then
		return types.never
	end
	return types.unknown
end
--- @ignore
type ChangedMapFn =
	((name: string, listener: ChangedListener) -> Type.Directive)
	& (<T>(listeners: T & CheckMap<T, ((never) -> ())?, never>) -> Type.Directive)
--- @ignore
type TagChangedMapFn =
	((tag: string, listener: TagChangedListener) -> Type.Directive)
	& (<T>(listeners: T & CheckMap<T, TagChangedListener, never>) -> Type.Directive)
--- @ignore
type Changed = setmetatable<
	{
		--[[
		Connects `GetAttributeChangedSignal(name)` listeners inside a `Flux.new` or `Flux.edit` table. Accepts
		`(name, listener)` or `{ Name = listener }`.

		[Open Documentation](https://flux.kohl.gg/guide/roblox/creation#change-listeners-flux-changed)
		]]
		read attr: ChangedMapFn,
		--[[
		Connects `CollectionService` tag change listeners inside a `Flux.new` or `Flux.edit` table. Listeners receive
		`present: boolean`. Accepts `(tag, listener)` or `{ Tag = listener }`.

		[Open Documentation](https://flux.kohl.gg/guide/roblox/creation#change-listeners-flux-changed)
		]]
		read tag: TagChangedMapFn,
	},
	{
		read __call: (<K, F>(
			self: unknown,
			property: K | "",
			listener: F & ((never) -> ())
		) -> Type.Directive<Type.ChangedPropHost<K, F>>) & (<T>(
			self: unknown,
			listeners: T & CheckMap<T, ((never) -> ())?, never>
		) -> Type.Directive<Type.ChangedMapHost<T>>),
	}
>

const function attr(a: any, b: any): any
	if kindOf(a) == "Instance" then
		return Bind.attrNode(a, b)
	elseif type(a) == "string" then
		if a == "" then
			error("Flux.attr attribute name cannot be empty", 2)
		end
		return table.freeze({ DIRECTIVE_SYMBOL, DIR_ATTR, a, b })
	elseif type(a) == "table" and not isNode(a) and not isModel(a) and rawget(a, 1) ~= DIRECTIVE_SYMBOL then
		return table.freeze({ DIRECTIVE_SYMBOL, DIR_ATTR_MAP, a })
	end
	error(`Flux.attr expects (name, value), an attribute map, or (instance, name), got {compatTypeof(a)}`, 2)
end

const function tag(a: any, ...: any): any
	if kindOf(a) == "Instance" then
		return Bind.tagNode(a, (...))
	elseif type(a) == "string" then
		if a == "" then
			error("Flux.tag tag name cannot be empty", 2)
		elseif select("#", ...) >= 1 then
			return table.freeze({ DIRECTIVE_SYMBOL, DIR_TAG_NAMED, a, (...) })
		end
		return table.freeze({ DIRECTIVE_SYMBOL, DIR_TAG_NAMED, a, true })
	elseif isModel(a) then
		error(
			'Flux.tag does not accept Flux.model; use Flux.tag("TagName", Flux.model(node)) or Flux.tag({ TagName = Flux.model(node) })',
			2
		)
	elseif isNode(a) or type(a) == "function" or (type(a) == "table" and rawget(a, 1) ~= DIRECTIVE_SYMBOL) then
		return table.freeze({ DIRECTIVE_SYMBOL, DIR_TAG, a })
	end
	error(`Flux.tag expects a tag name, (name, value), tag spec, or (instance, tag), got {compatTypeof(a)}`, 2)
end

const function readTemplateProp(prop: any)
	error(
		`Flux.template: \`{rawget(prop, 1)}\` has no value yet, because the builder runs once for every row. Use it directly `
			.. "as a property, attribute, tag, handler, or child, and compute anything derived from it before calling the template",
		2
	)
end
-- Stands in for one prop while a builder runs.
const PropMT: any = table.freeze({
	__call = readTemplateProp,
	__index = readTemplateProp,
	__iter = readTemplateProp,
	__len = readTemplateProp,
	__unm = readTemplateProp,
	__add = readTemplateProp,
	__sub = readTemplateProp,
	__mul = readTemplateProp,
	__div = readTemplateProp,
	__concat = readTemplateProp,
	__lt = readTemplateProp,
	__le = readTemplateProp,
	__tostring = readTemplateProp,
})
const function makeChanged(isAttr: boolean, isTag: boolean, label: string, level: number): (any, any) -> any
	return function(a: any, b: any): any
		if type(a) == "string" then
			if a == "" then
				error(`{label} name cannot be empty`, level)
			elseif isNode(b) then
				error(
					`{label}("{a}") is a node: use Flux.model(node) for two-way binding or Flux.property / Flux.attr / Flux.tag to follow changes`,
					level
				)
			elseif type(b) ~= "function" and getmetatable(b :: any) ~= PropMT then
				error(`{label}("{a}") expects a listener function, got {compatTypeof(b)}`, level)
			end
			return table.freeze({ DIRECTIVE_SYMBOL, DIR_CHANGED, a, isAttr, isTag, b })
		elseif type(a) == "table" and not isNode(a) and not isModel(a) and rawget(a, 1) ~= DIRECTIVE_SYMBOL then
			return table.freeze({ DIRECTIVE_SYMBOL, DIR_CHANGED_MAP, isAttr, isTag, a })
		end
		error(`{label} expects (name, listener) or a listener map, got {compatTypeof(a)}`, level)
	end
end

const changedProp = makeChanged(false, false, "Flux.changed", 3)
const changedAttr = makeChanged(true, false, "Flux.changed.attr", 2)
const changedTag = makeChanged(false, true, "Flux.changed.tag", 2)
const changed: Changed = (
	table.freeze(setmetatable(
		{
			attr = changedAttr :: ChangedMapFn,
			tag = changedTag :: TagChangedMapFn,
		},
		table.freeze({
			__call = function(_: any, a: any, b: any): any
				return changedProp(a, b)
			end,
		})
	)) :: any
) :: Changed

const function ref(target: any): any
	if type(target) ~= "function" then
		if type(target) == "table" and getmetatable(target) == PropMT then
			return table.freeze({ DIRECTIVE_SYMBOL, DIR_REF, target })
		elseif not isNode(target) then
			error(`Flux.ref expects a writable signal node or callback, got {compatTypeof(target)}`, 2)
		end
		const mt: any = getmetatable(target :: any)
		if isComputed(target) or (type(mt) == "table" and mt.__readOnly) then
			error("Flux.ref expects a writable signal node or callback, got a read-only node", 2)
		end
	end
	return table.freeze({ DIRECTIVE_SYMBOL, DIR_REF, target })
end

const function cleanDir(...: any): any
	const n = select("#", ...)
	if n == 0 then
		return EMPTY_CLEAN_DIR
	elseif n == 1 then
		const c = select(1, ...)
		return if c == nil then EMPTY_CLEAN_DIR else table.freeze({ DIRECTIVE_SYMBOL, DIR_CLEAN, c })
	end
	const list: { any } = {}
	for i = 1, n do
		const c = select(i, ...)
		if c ~= nil then
			list[#list + 1] = c
		end
	end
	if #list == 0 then
		return EMPTY_CLEAN_DIR
	elseif #list == 1 then
		return table.freeze({ DIRECTIVE_SYMBOL, DIR_CLEAN, list[1] })
	end
	return table.freeze({ DIRECTIVE_SYMBOL, DIR_CLEAN, list })
end

-- Edit & Construct ----------------------------------------------------------------------------------------------------

--- @ignore
type EditPlan = {
	props: Type.Map<any>,
	keys: { number }?,
	signals: { any }?,
	changed: { number }?,
	refs: { number }?,
	nested: { [number]: EditPlan }?,
}
--- @ignore
type EditState = {
	parent: any,
	seenProps: { [any]: boolean }?,
	seenAttrs: { [any]: boolean }?,
	seenTags: { [string]: boolean }?,
	clean: { any },
	actions: { any }?,
	refs: { any }?,
	isNew: boolean?,
	scoped: boolean?,
	className: string?,
	needsDestroy: boolean?,
	hasCornerRadius: boolean?,
	cornerRadius: any,
	bindList: ({ any } | false)?,
}
--- @ignore
type ConstructorMap = { [any]: (properties: Type.Map<any>) -> Instance }

-- Lists every field, so the table has room for all of them and never grows during an edit.
const pooledState: EditState = {
	parent = nil,
	seenProps = nil,
	seenAttrs = nil,
	seenTags = nil,
	clean = {},
	actions = nil,
	refs = nil,
	isNew = nil,
	scoped = nil,
	className = nil,
	needsDestroy = nil,
	hasCornerRadius = nil,
	cornerRadius = nil,
	bindList = nil,
}
const freeCleans: { { any } } = {}
local stateInUse, freeCleanN = false, 0
local freePlan: EditPlan?, freeKeys: { number }?, freeSigs: { any }?, freeDyn: { any }? = nil, nil, nil, nil
local pendingRefRollback: { any }? = nil
const REF_NIL: any = table.freeze({})
const MAGIC_HINTS: { { string } } = {
	{ "__ATTR", "use Flux.attr(...) instead of __ATTR" },
	{ "__TAG", "use Flux.tag(...) instead of __TAG" },
	{ "__EVENT", "use Flux.changed(...) or direct event keys instead of __EVENT" },
	{ "__REF", "use Flux.ref(...) instead of __REF" },
	{ "__CLEAN", "use Flux.clean(...) instead of __CLEAN" },
}
const function withMigrationHint(err: any): any
	if type(err) == "string" then
		for _, pair in MAGIC_HINTS do
			if string.find(err, pair[1], 1, true) ~= nil then
				return `{err} (Flux 0.7 migration: {pair[2]})`
			end
		end
	end
	return err
end
const function rollbackRefs(assignedRefs: { any }?)
	if assignedRefs ~= nil then
		for i = #assignedRefs - 1, 1, -2 do
			const refNode, prev = assignedRefs[i], assignedRefs[i + 1]
			const ok, err = pcall(refNode.set, refNode, if prev == REF_NIL then nil else prev)
			if not ok then
				const msg = tostring(err)
				if string.find(msg, "disposed", 1, true) == nil and string.find(msg, "destroyed", 1, true) == nil then
					warn(`[Flux] Flux.ref rollback failed:\n{msg}`)
				end
			end
		end
	end
end
type MemberKind = "signal" | "callback" | "other"
const classMemberKinds: { [string]: { [string]: MemberKind } } = {}
const classMemberKindsByApi: { [any]: { [string]: { [string]: MemberKind } } } = setmetatable({}, { __mode = "k" }) :: any

const function connectModel(
	node: any,
	inst: Instance,
	name: string,
	isAttr: boolean,
	clean: { any },
	customSetter: ((any) -> unknown)?
)
	const _, disc = isolate(bindFrom, node, inst, name, isAttr, false, customSetter)
	clean[#clean + 1] = disc
	attachToBinding(inst, name, isAttr, disc)
end

const CORNER_KEYS: { string } = table.freeze({
	"TopLeftRadius",
	"TopRightRadius",
	"BottomLeftRadius",
	"BottomRightRadius",
})
const CORNER_SET: { [string]: any } = table.freeze({
	CornerRadius = true,
	TopLeftRadius = true,
	TopRightRadius = true,
	BottomLeftRadius = true,
	BottomRightRadius = true,
} :: any)
const function hasCornerSide(props: { [any]: any }): boolean
	return props.TopLeftRadius ~= nil
		or props.TopRightRadius ~= nil
		or props.BottomLeftRadius ~= nil
		or props.BottomRightRadius ~= nil
end
const function isUICorner(inst: Instance, state: EditState): boolean
	local cls = state.className
	if cls == nil then
		cls = inst.ClassName
		state.className = cls
	end
	return cls == "UICorner"
end
const function writeCornerDefaults(rawInst: any, val: any, seen: { [any]: any }, defaults: { [any]: any })
	for i = 1, 4 do
		const ck = CORNER_KEYS[i]
		if seen[ck] == nil and defaults[ck] == nil then
			rawInst[ck] = val
		end
	end
end
-- Finding the list walks up through every ancestor, so the plain values and attributes in one edit share one lookup.
const function bindListOf(inst: Instance, state: EditState?): { any } | false
	local list = if state ~= nil then state.bindList else nil
	if list == nil then
		list = findBindList(inst)
		if state ~= nil then
			state.bindList = list
		end
	end
	return list :: { any } | false
end
const function applyVal(
	inst: Instance,
	name: any,
	val: any,
	isAttr: boolean,
	seen: any,
	clean: { any },
	isNew: boolean?,
	state: EditState?
)
	if seen then
		if seen[name] then
			return
		end
		seen[name] = true
	end
	if type(val) == "function" then
		if isNew then
			const scoped = state ~= nil and state.scoped == true
			const okFn, effInner, hookedSrc =
				bindPropFn(val, if scoped then inst else getInstRef(inst), name, isAttr, scoped)
			if not okFn then
				error(effInner, 0)
			elseif effInner ~= nil then
				clean[#clean + 1] = effInner
			end
			if hookedSrc and state then
				state.needsDestroy = true
			end
		else
			clean[#clean + 1] = bindToFn(val, inst, name, isAttr)
		end
	elseif isModel(val) then
		if state then
			state.needsDestroy = true
		end
		const node, customSetter = val[2], val[3]
		const unbind, claimed = bindTo(node, inst, name, isAttr)
		-- The initial write can synchronously replace this binding.
		if claimed then
			clean[#clean + 1] = unbind
			connectModel(node, inst, name, isAttr, clean, customSetter)
		end
	elseif isNode(val) then
		if isNew then
			const scoped = state ~= nil and state.scoped == true
			if not bindToNew(val, inst, name, isAttr, clean, scoped) and state then
				state.needsDestroy = true
			end
		else
			clean[#clean + 1] = bindTo(val, inst, name, isAttr)
		end
	else
		if not isNew then
			releaseBinding(inst, name, isAttr, bindListOf(inst, state))
			const sa, s1, s2, s3, s4, s5, s6 = suspend()
			if isAttr then
				setAttribute(inst, name, val)
			else
				(inst :: any)[name] = val
			end
			restore(sa, s1, s2, s3, s4, s5, s6)
		elseif isAttr then
			setAttribute(inst, name, val)
		else
			(inst :: any)[name] = val
		end
	end
	if not isAttr and name == "LayoutOrder" then
		Bind.pinOrder(inst)
	end
end
const function applyCornerRadius(
	inst: Instance,
	val: any,
	seen: { [any]: any },
	clean: { any },
	isNew: boolean?,
	state: EditState?
)
	if not hasCornerSide(seen) then
		if not isNew then
			for i = 1, 4 do
				releaseBinding(inst, CORNER_KEYS[i], false, bindListOf(inst, state))
			end
		end
		applyVal(inst, "CornerRadius", val, false, nil, clean, isNew, state)
		return
	end
	if not isNew then
		releaseBinding(inst, "CornerRadius", false, bindListOf(inst, state))
	end
	local targets: { string }? = nil
	for i = 1, 4 do
		const ck = CORNER_KEYS[i]
		if seen[ck] == nil then
			if targets == nil then
				targets = { ck }
			else
				(targets :: { string })[#(targets :: { string }) + 1] = ck
			end
		end
	end
	if targets == nil then
		return
	end
	const t = targets :: { string }
	const n = #t
	if isModel(val) then
		-- TopLeftRadius is first in CORNER_KEYS, so t[1] is TopLeftRadius when unset, else the first unset corner.
		applyVal(inst, t[1], val, false, nil, clean, isNew, state)
		if n > 1 then
			const node = val[2]
			for i = 2, n do
				applyVal(inst, t[i], node, false, nil, clean, isNew, state)
			end
		end
		return
	elseif n > 1 and type(val) == "function" then
		const src = isolate(newNode, if hooksFlag.hasContexts then bindContext(val) else val)
		clean[#clean + 1] = src
		if state ~= nil then
			state.needsDestroy = true
		end
		for i = 1, n do
			applyVal(inst, t[i], src, false, nil, clean, isNew, state)
		end
		return
	end
	for i = 1, n do
		applyVal(inst, t[i], val, false, nil, clean, isNew, state)
	end
end
const function readRawProp(obj: any, prop: string): any
	return obj[prop]
end
const function setRawProp(obj: any, prop: string, val: any)
	obj[prop] = val
end
const function probeMemberKind(rawInst: any, prop: string): MemberKind
	const ok, res = pcall(readRawProp, rawInst, prop)
	if not ok then
		return if type(res) == "string"
				and (
					string.find(res, "callback member", 1, true) ~= nil
					or string.find(res, "only set the callback", 1, true) ~= nil
				)
			then "callback"
			else "other"
	end
	if res ~= nil and (type(res) == "table" or type(res) == "userdata") and kindOf(res) == "RBXScriptSignal" then
		return "signal"
	end
	return "other"
end
-- `kinds` caches what each member of a class is. Without one, only a real engine class gets a cache.
const function memberKind(
	rawInst: any,
	key: string,
	cls: string,
	kinds: { [string]: MemberKind }?
): (MemberKind, { [string]: MemberKind }?)
	local known = kinds
	if known == nil then
		if not IS_ROBLOX and type(rawInst) ~= "userdata" then
			return probeMemberKind(rawInst, key), nil
		end
		known = classMemberKinds[cls] or {}
		classMemberKinds[cls] = known :: { [string]: MemberKind }
	end
	const cache = known :: { [string]: MemberKind }
	const hit = cache[key] or probeMemberKind(rawInst, key)
	cache[key] = hit
	return hit, cache
end
const function connectChanged(
	inst: Instance,
	name: string,
	isAttr: boolean,
	isTag: boolean,
	val: any,
	lbl: string,
	clean: { any }
)
	if isNode(val) then
		error(
			`{lbl} is a node: use Flux.model(node) for two-way binding or Flux.property / Flux.attr / Flux.tag to follow changes`,
			0
		)
	elseif type(val) ~= "function" then
		error(`{lbl} expects a function called with the new value, got {compatTypeof(val)}`, 0)
	elseif not isAttr and not isTag and probeMemberKind(inst, name) == "signal" then
		error(`{lbl} is an event, not a property: connect \`{name}\` as a top-level key`, 0)
	end
	const bound = bindContext(val)
	clean[#clean + 1] = if isTag then onTagChanged(inst, name, bound) else onChanged(inst, name, isAttr, bound)
end
const function disposeFallback(item: any)
	if isFastBind(item) then
		disposeFast(item)
	else
		dispose(item)
	end
end
const INST_CLEAN_TAG: any = table.freeze({})
const COALESCED_CLEAN_TAG: any = table.freeze({})
const function disposeCleanList(clean: { any })
	disposeBindList(clean, 3, disposeFallback)
	table.clear(clean)
	-- An owner may still hold this list, so it has to keep looking like one.
	clean[1], clean[2] = INST_CLEAN_TAG, false
end
const function destroyInstClean(clean: { any })
	const inst: Instance? = clean[2]
	if not inst then
		return
	end
	clean[2] = false
	if instClean[inst] == clean then
		instClean[inst] = nil
	end
	disposeBindList(clean, 3, disposeFallback)
	table.clear(clean)
	destroyInstance(inst)
end
gi.setInstCleanHook(INST_CLEAN_TAG, COALESCED_CLEAN_TAG, destroyInstClean, instClean, disposeFallback)
const function collectNestedPlans(
	inst: Instance,
	props: Type.Map<any>,
	state: EditState,
	nestedKeys: { number },
	seen: { [any]: boolean? }?,
	collect: (Instance, Type.Map<any>, EditState, { [any]: boolean? }?) -> EditPlan?
): { [number]: EditPlan }
	if state.seenProps == nil then
		const seenMap: { [any]: boolean } = {}
		for k in props do
			if type(k) ~= "number" then
				seenMap[k] = true
			end
		end
		state.seenProps = seenMap
	end
	table.sort(nestedKeys)
	const np: { [number]: EditPlan }, visited: { [any]: boolean? } = {}, seen or {}
	visited[props] = true
	for i = #nestedKeys, 1, -1 do
		const k = nestedKeys[i]
		np[k] = collect(inst, props[k], state, visited) :: any
	end
	visited[props] = nil
	return np
end
const function pushSignal(signals: { any }?, rawInst: any, key: string, val: any): { any }
	local sg: { any }
	if signals ~= nil then
		sg = signals
	else
		const pooledSigs = freeSigs
		if pooledSigs ~= nil then
			sg = pooledSigs
			freeSigs = nil
		else
			sg = {}
		end
	end
	sg[#sg + 1], sg[#sg + 2] = rawInst[key], val
	return sg
end

const function collectProps(
	inst: Instance,
	props: Type.Map<any>,
	state: EditState,
	seen: { [any]: boolean? }?
): EditPlan?
	if seen and seen[props] then
		return nil
	end
	const clean, seenProps, rawInst: any, isNew = state.clean, state.seenProps, inst, state.isNew
	if props.Parent ~= nil and (seenProps == nil or not seenProps.Parent) then
		if seenProps then
			seenProps.Parent = true
		end
		state.parent = props.Parent
	end
	local signals: { any }?, dirKeys: { number }?, changedKeys: { number }?, refKeys: { number }?, childKeys: { number }?, nestedKeys: { number }? =
		nil, nil, nil, nil, nil, nil
	local prevChildKey, childUnsorted = -math.huge, false
	local isSusp, sa, s3, s1: any, s2: any, s4: any, s5: any, s6: any = false, false, false, nil, nil, nil, nil, nil
	for key, val in props do
		const pt = type(key)
		if pt == "number" and isFiniteInt(key) then
			const isInst = kindOf(val) == "Instance"
			const isTbl = not isInst and type(val) == "table" and not isModel(val)
			if isTbl and rawget(val, 1) == DIRECTIVE_SYMBOL then
				const kind = val[2]
				if kind == DIR_CLEAN then
					if val[3] ~= nil then
						state.needsDestroy = true
						clean[#clean + 1] = val[3]
					end
				elseif kind == DIR_CHANGED or kind == DIR_CHANGED_MAP then
					state.needsDestroy = true
					changedKeys = push(changedKeys, key)
				elseif kind == DIR_REF then
					refKeys = push(refKeys, key)
				else
					dirKeys = push(dirKeys, key)
				end
			elseif isInst or isTbl or type(val) == "function" then
				if key < prevChildKey then
					childUnsorted = true
				end
				prevChildKey = key
				if childKeys == nil then
					if freeKeys ~= nil then
						childKeys = freeKeys
						freeKeys = nil
					else
						childKeys = {}
					end
				end
				(childKeys :: { number })[#(childKeys :: { number }) + 1] = key
				if isTbl and rawget(val, 1) ~= FIND_SYMBOL and not Bind.isPortal(val) and not isNode(val) then
					nestedKeys = push(nestedKeys, key)
				end
			end
			continue
		elseif pt == "string" and key == "Parent" then
			continue
		elseif pt == "string" and key == "CornerRadius" and isUICorner(inst, state) then
			if seenProps == nil or not seenProps.CornerRadius then
				if seenProps then
					seenProps.CornerRadius = true
				end
				if not state.hasCornerRadius then
					state.hasCornerRadius = true
					state.cornerRadius = val
				end
			end
			continue
		end
		const vt = type(val)
		if vt ~= "function" and (vt ~= "table" or rawget(val, 1) == nil or (not isNode(val) and not isModel(val))) then
			if seenProps == nil or not seenProps[key] then
				if seenProps then
					seenProps[key] = true
				end
				if not isNew then
					releaseBinding(inst, key, false, bindListOf(inst, state))
					if not isSusp then
						sa, s1, s2, s3, s4, s5, s6 = suspend()
						isSusp = true
					end
				end
				rawInst[key] = val
				if key == "LayoutOrder" then
					Bind.pinOrder(inst)
				end
			end
			continue
		end
		if isSusp then
			isSusp = false
			restore(sa, s1, s2, s3, s4, s5, s6)
		end
		if vt == "function" then
			const cls = state.className or inst.ClassName
			state.className = cls
			const mk = memberKind(rawInst, key, cls, nil)
			if mk == "signal" then
				signals = pushSignal(signals, rawInst, key, val)
				continue
			elseif mk == "callback" then
				if seenProps == nil or not seenProps[key] then
					if seenProps then
						seenProps[key] = true
					end
					if not isNew then
						releaseBinding(inst, key, false, bindListOf(inst, state))
					end
					const bound = bindContext(val)
					sa, s1, s2, s3, s4, s5, s6 = suspend()
					isSusp = true
					rawInst[key] = bound
				end
				continue
			end
		end
		applyVal(inst, key, val, false, seenProps, clean, isNew, state)
	end
	if isSusp then
		isSusp = false
		restore(sa, s1, s2, s3, s4, s5, s6)
	end
	if dirKeys then
		if #dirKeys > 1 then
			table.sort(dirKeys)
		end
		for i = #dirKeys, 1, -1 do
			const d = props[dirKeys[i]]
			const kind = d[2]
			if kind == DIR_ATTR then
				state.seenAttrs = state.seenAttrs or {}
				applyVal(inst, d[3], d[4], true, state.seenAttrs, clean, isNew, state)
			elseif kind == DIR_ATTR_MAP then
				state.seenAttrs = state.seenAttrs or {}
				for k, v in d[3] do
					if k == "" then
						error("Flux.attr attribute name cannot be empty", 0)
					end
					applyVal(inst, k, v, true, state.seenAttrs, clean, isNew, state)
				end
			elseif kind == DIR_TAG_NAMED then
				state.needsDestroy = true
				state.seenTags = state.seenTags or {}
				bindNamedTag(inst, d[3], d[4], clean, state.seenTags)
			elseif kind == DIR_TAG then
				state.needsDestroy = true
				state.seenTags = state.seenTags or {}
				bindTag(inst, d[3], clean, state.seenTags)
			end
		end
	end
	if changedKeys and #changedKeys > 1 then
		table.sort(changedKeys)
	end
	if refKeys and #refKeys > 1 then
		table.sort(refKeys)
	end
	local nestedPlans: { [number]: EditPlan }? = nil
	if childKeys then
		if childUnsorted then
			table.sort(childKeys)
		end
		if nestedKeys then
			nestedPlans = collectNestedPlans(inst, props, state, nestedKeys, seen, collectProps)
		end
	elseif signals == nil and changedKeys == nil and refKeys == nil then
		return nil
	end
	const plan = freePlan
	if plan ~= nil then
		freePlan = nil
		plan.props, plan.keys, plan.signals, plan.changed, plan.refs, plan.nested =
			props, childKeys, signals, changedKeys, refKeys, nestedPlans
		return plan
	end
	return {
		props = props,
		keys = childKeys,
		signals = signals,
		changed = changedKeys,
		refs = refKeys,
		nested = nestedPlans,
	}
end

local editInstance: (instance: Instance, properties: Type.Map<any>, setRefs: { any }?) -> Instance

const function attachChild(inst: Instance, child: any, isNew: boolean?)
	placeChildOrder(inst, child, isNew)
	child.Parent = inst
end
const function scanNewChildrenOrder(inst: Instance, props: Type.Map<any>, childKeys: { number }?, count: number)
	const checkFloor = hasAutoFloor.v
	const r1, r2, r3, r4 = recentNonLayout[1], recentNonLayout[2], recentNonLayout[3], recentNonLayout[4]
	if childKeys == nil and not checkFloor and count <= 2 then
		const c1: any = props[1]
		local hasLayout = c1 ~= r1 and c1 ~= r2 and c1 ~= r3 and c1 ~= r4 and isLayoutObject(c1)
		if not hasLayout and count == 2 then
			const c2: any = props[2]
			hasLayout = c2 ~= r1 and c2 ~= r2 and c2 ~= r3 and c2 ~= r4 and isLayoutObject(c2)
		end
		if hasLayout then
			markLayoutParent(inst)
			placeNewChildrenOrder(inst, props, nil, count)
		end
		return
	end
	local hasLayout, anyFloor = false, false
	for i = 1, count do
		const ch: any = props[if childKeys ~= nil then childKeys[i] else i]
		if checkFloor and autoOrderFloor[ch] ~= nil then
			anyFloor = true
		end
		if not hasLayout and ch ~= r1 and ch ~= r2 and ch ~= r3 and ch ~= r4 and isLayoutObject(ch) then
			hasLayout = true
		end
	end
	if hasLayout then
		markLayoutParent(inst)
		placeNewChildrenOrder(inst, props, childKeys, count)
	elseif anyFloor then
		placeNewChildrenOrder(inst, props, childKeys, count, true)
	end
end
const function attachNewChildren(inst: Instance, props: Type.Map<any>, childKeys: { number }?, count: number)
	scanNewChildrenOrder(inst, props, childKeys, count)
	for i = 1, count do
		const child: any = props[if childKeys ~= nil then childKeys[i] else i]
		child.Parent = inst
	end
end
const function scanPlanLayouts(plan: EditPlan): boolean
	if plan.keys then
		const props, nested = plan.props, plan.nested
		for _, key in plan.keys do
			const child: any = props[key]
			if kindOf(child) == "Instance" then
				if isLayoutObject(child) then
					return true
				end
			elseif nested and nested[key] ~= nil and scanPlanLayouts(nested[key]) then
				return true
			end
		end
	end
	return false
end
-- Runs one of the functions above untracked, so an effect that builds UI doesn't track what listeners on a child read.
const function adoptChildren(attach: (...any) -> (), ...: any)
	if isTracking() then
		const ok, err = (untrack :: any)(pcall, attach, ...)
		if not ok then
			error(err, 0)
		end
	else
		attach(...)
	end
end
const function applyChildren(inst: Instance, plan: EditPlan?, state: EditState, scannedLayouts: boolean?)
	if plan == nil then
		return
	end
	if not scannedLayouts and scanPlanLayouts(plan) then
		if state.isNew then
			markLayoutParent(inst)
		else
			enableLayoutParent(inst)
		end
	end
	const props, clean = plan.props, state.clean
	if plan.keys then
		const nested, orderBase, keys = plan.nested, takenOrderFrom[props], plan.keys
		for _, key in keys do
			const child: any = props[key]
			if kindOf(child) == "Instance" then
				adoptChildren(attachChild, inst, child, state.isNew)
			elseif type(child) == "function" then
				state.actions = push(state.actions, child)
			elseif isNode(child) then
				state.needsDestroy = true
				clean[#clean + 1] = Bind.children(child, inst, if orderBase ~= nil then orderBase + key else nil)
			elseif Bind.isPortal(child) then
				state.needsDestroy = true
				clean[#clean + 1] = Bind.mountPortal(child)
			elseif rawget(child, 1) == FIND_SYMBOL then
				const setRefs = pendingRefRollback or {}
				pendingRefRollback = setRefs
				resolveFind(child, inst, editInstance, setRefs)
			elseif nested then
				applyChildren(inst, nested[key], state, true)
			end
		end
	end
	if plan.signals then
		for i = 1, #plan.signals, 2 do
			clean[#clean + 1] = plan.signals[i]:Connect(bindContext(plan.signals[i + 1]))
		end
	end
	if plan.changed then
		for _, key in plan.changed do
			const d = props[key]
			if d[2] == DIR_CHANGED then
				const lbl = if d[4]
					then `Flux.changed.attr("{d[3]}")`
					elseif d[5] then `Flux.changed.tag("{d[3]}")`
					else `Flux.changed("{d[3]}")`
				if d[6] ~= nil then
					connectChanged(inst, d[3], d[4], d[5], d[6], lbl, clean)
				end
			else
				const isAttr, isTag = d[3], d[4]
				const prefix = if isAttr
					then "Flux.changed.attr"
					elseif isTag then "Flux.changed.tag"
					else "Flux.changed"
				for k, v in d[5] do
					if k == "" then
						error(`{prefix} name cannot be empty`, 0)
					end
					connectChanged(inst, k, isAttr, isTag, v, `{prefix}.{k}`, clean)
				end
			end
		end
	end
	if plan.refs then
		for _, key in plan.refs do
			state.refs = push(state.refs, props[key][3])
		end
	end
end
const function applyClassDefaults(
	rawInst: any,
	inst: Instance,
	defaults: { [string]: any },
	seen: { [any]: any },
	state: EditState?
)
	const expandDefaultCorner = state ~= nil
		and defaults.CornerRadius ~= nil
		and isUICorner(inst, state)
		and (hasCornerSide(seen) or hasCornerSide(defaults))
	for k, v in defaults do
		if
			seen[k] == nil
			and not (k == "Font" and seen.FontFace ~= nil)
			and not (k == "FontFace" and seen.Font ~= nil)
		then
			if expandDefaultCorner and k == "CornerRadius" then
				writeCornerDefaults(rawInst, v, seen, defaults)
			else
				rawInst[k] = v
			end
		end
	end
end
const function attachDestroyingClean(inst: Instance, clean: { any }, owner: any, isNew: boolean): { boolean }
	const flag = { false }
	const function cleanAll()
		if not flag[1] then
			flag[1] = true
			if instClean[inst] == clean then
				instClean[inst] = nil
			end
			disposeCleanList(clean)
		end
	end
	clean[#clean + 1] = inst.Destroying:Once(cleanAll)
	if owner ~= nil then
		if isNew then
			lastScopedInst[1] = inst
			commitInstClean(owner, function()
				-- Already cleaned means `inst` is being destroyed, and one of its cleanups disposed this owner.
				if not flag[1] then
					cleanAll()
					destroyInstance(inst)
				end
			end, false)
		else
			commitInstClean(owner, cleanAll, false)
		end
	end
	return flag
end
const function applyParent(inst: Instance, parent: any, clean: { any }, isNew: boolean?, cleanedFlag: { boolean }?)
	if isModel(parent) then
		const node, customSetter = parent[2], parent[3]
		const unbind, claimed = bindTo(node, inst, "Parent", false)
		if cleanedFlag ~= nil and cleanedFlag[1] then
			unbind()
		elseif claimed then
			clean[#clean + 1] = unbind
			connectModel(node, inst, "Parent", false, clean, customSetter)
		end
	elseif type(parent) == "function" or isNode(parent) then
		const unbind = if type(parent) == "function"
			then bindToFn(parent, inst, "Parent", false, isNew)
			else bindTo(parent, inst, "Parent", false, isNew)
		if cleanedFlag ~= nil and cleanedFlag[1] then
			unbind()
		else
			clean[#clean + 1] = unbind
		end
	else
		if not isNew then
			releaseBinding(inst, "Parent", false, findBindList(inst))
		end
		if parent ~= nil and kindOf(parent) == "Instance" and isLayoutObject(inst) then
			enableLayoutParent(parent :: Instance)
		end
		const sa, s1, s2, s3, s4, s5, s6 = suspend()
		const ok, err = (pcall :: any)(setRawProp, inst, "Parent", parent)
		restore(sa, s1, s2, s3, s4, s5, s6)
		if not ok then
			error(err, 0)
		end
	end
end
const function runEdit(
	inst: Instance,
	props: Type.Map<any>,
	clean: { any },
	defaults: any,
	isNew: boolean?,
	cls: string?
)
	const owner = rawOwner()
	const scoped = isNew == true and owner ~= nil
	const usingPool = not stateInUse
	const state: EditState = if usingPool
		then pooledState
		else { parent = nil, clean = clean, isNew = isNew, scoped = scoped, className = cls } :: EditState
	if usingPool then
		stateInUse = true
		state.clean, state.isNew, state.scoped, state.className = clean, isNew, scoped, cls
	end
	const plan = collectProps(inst, props, state)
	const seenAfter = state.seenProps or props
	if state.hasCornerRadius then
		const cornerVal = state.cornerRadius
		state.hasCornerRadius, state.cornerRadius = nil, nil
		applyCornerRadius(inst, cornerVal, seenAfter, clean, isNew, state)
	end
	local registeredClean = false
	if isNew and clean[3] ~= nil then
		instClean[inst] = clean
		registeredClean = true
	end
	if defaults ~= nil then
		applyClassDefaults(inst, inst, defaults, seenAfter, state)
	end
	applyChildren(inst, plan, state)
	if plan ~= nil then
		if plan.keys ~= nil and freeKeys == nil then
			table.clear(plan.keys)
			freeKeys = plan.keys
		end
		if plan.signals ~= nil and freeSigs == nil then
			table.clear(plan.signals)
			freeSigs = plan.signals
		end
		if freePlan == nil then
			table.clear(plan)
			freePlan = plan
		end
	end
	const refs, parent, actions, needsDestroy = state.refs, state.parent, state.actions, state.needsDestroy == true
	if usingPool then
		-- Fields set to nil would make the table rehash on every edit. Clearing it keeps its size.
		table.clear(state)
		stateInUse = false
	end
	local cleanedFlag: { boolean }?, registeredDestroy = nil, false
	if refs then
		for _, r in refs do
			if type(r) == "function" then
				-- A ref can destroy its instance, so listen for that before the first one runs.
				if cleanedFlag == nil then
					if isNew and not registeredClean then
						instClean[inst] = clean
						registeredClean = true
					end
					cleanedFlag = attachDestroyingClean(inst, clean, owner, isNew == true)
					registeredDestroy = owner ~= nil and isNew == true
				end
				const rc = untrack(r :: (Instance) -> any, inst)
				if rc ~= nil then
					if (cleanedFlag :: { boolean })[1] then
						dispose(rc)
					else
						clean[#clean + 1] = rc
					end
				end
			elseif isNode(r) then
				const prevVal = r:peek()
				const stored = if prevVal == nil then REF_NIL else prevVal
				r:set(inst)
				if pendingRefRollback == nil then
					pendingRefRollback = { r, stored }
				else
					const ar = pendingRefRollback :: { any }
					ar[#ar + 1], ar[#ar + 2] = r, stored
				end
			end
		end
	end
	const hasActions = actions ~= nil and #actions > 0
	const parentIsDyn = parent ~= nil and (type(parent) == "function" or isModel(parent) or isNode(parent))
	if cleanedFlag == nil and (parentIsDyn or clean[3] ~= nil or hasActions) then
		if isNew and not registeredClean then
			instClean[inst] = clean
		end
		if isNew and owner ~= nil and not needsDestroy and not parentIsDyn and not hasActions then
			registeredDestroy = true
			clean[2] = inst
			commitInstClean(owner, clean, true)
			lastScopedInst[1] = inst
		else
			cleanedFlag = attachDestroyingClean(inst, clean, owner, isNew == true)
			if owner ~= nil and isNew then
				registeredDestroy = true
			end
		end
	end
	if parent ~= nil and not (cleanedFlag ~= nil and cleanedFlag[1]) then
		applyParent(inst, parent, clean, isNew, cleanedFlag)
	end
	if hasActions and actions ~= nil and not (cleanedFlag ~= nil and cleanedFlag[1]) then
		for _, action in actions do
			clean[#clean + 1] = task.defer(bindContext(action), inst)
		end
	end
	return registeredDestroy
end
-- Runs `runEdit`. When it fails, puts back the reactive state, pooled state, and refs it had changed.
const function tryEdit(
	inst: Instance,
	props: Type.Map<any>,
	clean: { any },
	defaults: any,
	isNew: boolean,
	cls: string?
): (boolean, any, { any }?)
	const prevRefs = pendingRefRollback
	pendingRefRollback = nil
	const gNode, gOwner, gSet, gCtx, gEval, gChildren = snapshot()
	const ok, res = (pcall :: (...any) -> (boolean, any))(runEdit, inst, props, clean, defaults, isNew, cls)
	const setRefs = pendingRefRollback
	pendingRefRollback = prevRefs
	if not ok then
		-- An edit whose ref waits has already given the pooled state back, and another edit may hold it now.
		if pooledState.clean == clean then
			table.clear(pooledState)
			stateInUse = false
		end
		restore(true, gNode, gOwner, gSet, gCtx, gEval, gChildren)
		rollbackRefs(setRefs)
	end
	return ok, res, setRefs
end
const function runEditFallback(
	inst: Instance,
	props: Type.Map<any>,
	clean: { any },
	defaults: any,
	cls: string
): boolean
	const ok, res = tryEdit(inst, props, clean, defaults, true, cls)
	if not ok then
		error(res, 0)
	end
	return res == true
end
const function connectExtraSignals(signals: { any }, clean: { any }, cleanLen: number, useCtx: boolean): number
	for i = 1, #signals, 2 do
		const cb = signals[i + 1]
		cleanLen += 1
		clean[cleanLen] = signals[i]:Connect(if useCtx then bindContext(cb) else cb)
	end
	if freeSigs == nil then
		table.clear(signals)
		freeSigs = signals
	end
	return cleanLen
end

const function parentNewChildren(
	inst: Instance,
	props: Type.Map<any>,
	childKeys: { number }?,
	childUnsorted: boolean,
	seqKids: number
)
	if childKeys ~= nil and childUnsorted then
		table.sort(childKeys)
	end
	adoptChildren(attachNewChildren, inst, props, childKeys, if childKeys ~= nil then #childKeys else seqKids)
	if childKeys ~= nil and freeKeys == nil then
		table.clear(childKeys)
		freeKeys = childKeys
	end
end

const function finishNewSlow(
	inst: Instance,
	clean: { any },
	cleanLen: number,
	owner: any,
	scoped: boolean,
	parent: any,
	needsDestroy: boolean
): boolean
	const parentIsDyn = parent ~= nil and (type(parent) == "function" or isModel(parent) or isNode(parent))
	local cleanedFlag: { boolean }?, registeredDestroy = nil, false
	if parentIsDyn or cleanLen > 2 then
		instClean[inst] = clean
		if scoped and not needsDestroy and not parentIsDyn then
			registeredDestroy = true
			clean[2] = inst
			commitInstClean(owner, clean, true)
			lastScopedInst[1] = inst
		else
			cleanedFlag = attachDestroyingClean(inst, clean, owner, scoped)
			if scoped then
				registeredDestroy = true
			end
		end
	end
	if parent ~= nil then
		applyParent(inst, parent, clean, true, cleanedFlag)
	end
	return registeredDestroy
end

const function bindSignalSlow(
	val: any,
	inst: Instance,
	rawInst: any,
	key: string,
	clean: { any },
	cleanLen: number,
	scoped: boolean,
	hasSkip: boolean?,
	skipVal: any?
): (number, boolean)
	if not (hasFrozenBind.v and table.isfrozen(val)) and rawget(val, BIND_DATA_KEY) == nil then
		const ref = if scoped then inst else getInstRef(inst)
		const e, handled = bindSignalProp(val, rawInst, ref, key, false, hasSkip, skipVal)
		if handled then
			if e ~= nil then
				cleanLen += 1
				clean[cleanLen] = e
			end
			return cleanLen, false
		end
	end
	cleanLen += 1
	clean[cleanLen] = bindTo(val, inst, key, false, true)
	return cleanLen, true
end

const function bindModelProp(val: any, inst: Instance, key: string, clean: { any }, cleanLen: number): number
	const node, customSetter = val[2], val[3]
	const unbind, claimed = bindTo(node, inst, key, false)
	if claimed then
		cleanLen += 1
		clean[cleanLen] = unbind
		connectModel(node, inst, key, false, clean, customSetter)
		return #clean
	end
	return cleanLen
end

const function setCallbackProp(rawInst: any, key: string, val: any)
	const bound = if hooksFlag.hasContexts then bindContext(val) else val
	const sa, s1, s2, s3, s4, s5, s6 = suspend()
	const ok, err = (pcall :: any)(setRawProp, rawInst, key, bound)
	restore(sa, s1, s2, s3, s4, s5, s6)
	if not ok then
		error(err, 0)
	end
end

const function pushExtraDyn(dynExtra: { any }?, kind: number, key: string, val: any): { any }
	local list = dynExtra
	if list == nil then
		const pooled = freeDyn
		if pooled ~= nil then
			list = pooled
			freeDyn = nil
		else
			list = {}
		end
	end
	const t = list :: { any }
	const n = #t
	t[n + 1], t[n + 2], t[n + 3] = kind, key, val
	return t
end

const function applyDynProp(
	kind: number,
	key: string,
	val: any,
	inst: Instance,
	rawInst: any,
	clean: { any },
	cleanLen: number,
	scoped: boolean,
	hasSkip: boolean?,
	skipVal: any?
): (number, boolean)
	if kind == 1 then
		return bindSignalSlow(val, inst, rawInst, key, clean, cleanLen, scoped, hasSkip, skipVal)
	elseif kind == 2 then
		const fast = bindToNew(val, inst, key, false, clean, scoped)
		return #clean, not fast
	elseif kind == 3 then
		return bindModelProp(val, inst, key, clean, cleanLen), true
	end
	const ref = if scoped then inst else getInstRef(inst)
	const ok, effInner, hookedSrc = bindPropFn(val, ref, key, false, scoped, hasSkip, skipVal)
	if not ok then
		error(effInner, 0)
	elseif effInner ~= nil then
		cleanLen += 1
		clean[cleanLen] = effInner
	end
	return cleanLen, hookedSrc == true
end

const function fallbackNew(
	inst: Instance,
	props: Type.Map<any>,
	clean: { any },
	defaults: any,
	cls: string,
	childKeys: { number }?,
	signals: { any }?,
	dynExtra: { any }?
): boolean
	if childKeys ~= nil and freeKeys == nil then
		table.clear(childKeys)
		freeKeys = childKeys
	end
	if signals ~= nil and freeSigs == nil then
		table.clear(signals)
		freeSigs = signals
	end
	if dynExtra ~= nil and freeDyn == nil then
		table.clear(dynExtra)
		freeDyn = dynExtra
	end
	disposeCleanList(clean)
	return runEditFallback(inst, props, clean, defaults, cls)
end

const function allocClean(): { any }
	if freeCleanN > 0 then
		const clean = freeCleans[freeCleanN]
		freeCleans[freeCleanN] = nil
		freeCleanN -= 1
		clean[1], clean[2] = INST_CLEAN_TAG, false
		return clean
	end
	return { INST_CLEAN_TAG, false, nil, nil, nil, nil, nil, nil }
end
const function recycleClean(clean: { any })
	if clean[3] == nil and freeCleanN < 8 then
		clean[1], clean[2] = INST_CLEAN_TAG, false
		freeCleanN += 1
		freeCleans[freeCleanN] = clean
	end
end
const function runNew(
	inst: Instance,
	props: Type.Map<any>,
	clean: { any },
	defaults: any,
	cls: string,
	cachedKinds: { [string]: MemberKind }?,
	isLayoutClass: boolean,
	builtinDef: any,
	fastDef: ((any, { [string]: any }, { [any]: any }) -> ())?
): boolean
	if type(props) ~= "table" then
		return runEditFallback(inst, props, clean, defaults, cls)
	elseif
		cls == "UICorner"
		and (
			(props.CornerRadius ~= nil and hasCornerSide(props))
			or (defaults ~= nil and defaults.CornerRadius ~= nil and (hasCornerSide(props) or hasCornerSide(defaults)))
		)
	then
		return fallbackNew(inst, props, clean, defaults, cls, nil, nil, nil)
	end
	const owner = rawOwner()
	const scoped = owner ~= nil
	const rawInst: any = inst
	local parent: any = nil
	local hasLO, needsDestroy = false, false
	local cleanLen, seqKids = 2, 0
	local childKeys: { number }?, signals: { any }?, dynExtra: { any }? = nil, nil, nil
	local sig1: any, cb1: any = nil, nil
	local dynKind1: number, dynK1: any, dynV1: any = 0, nil, nil
	local prevChildKey, childUnsorted = -math.huge, false
	local knownKinds: { [string]: MemberKind }? = cachedKinds
	for key, val in props do
		const pt = type(key)
		if pt == "string" then
			if key == "Parent" then
				parent = val
				continue
			elseif key == "LayoutOrder" then
				hasLO = true
			end
			const vt = type(val)
			if vt == "table" then
				const mt: any = getmetatable(val :: any)
				if mt == SignalMT then
					if dynKind1 == 0 then
						dynKind1, dynK1, dynV1 = 1, key, val
					else
						dynExtra = pushExtraDyn(dynExtra, 1, key, val)
					end
				elseif mt ~= nil then
					if type(mt) == "table" and mt.__type == Node then
						if dynKind1 == 0 then
							dynKind1, dynK1, dynV1 = 2, key, val
						else
							dynExtra = pushExtraDyn(dynExtra, 2, key, val)
						end
					else
						rawInst[key] = val
					end
				elseif rawget(val, 1) == MODEL_SYMBOL then
					if dynKind1 == 0 then
						dynKind1, dynK1, dynV1 = 3, key, val
					else
						dynExtra = pushExtraDyn(dynExtra, 3, key, val)
					end
				else
					rawInst[key] = val
				end
			elseif vt == "function" then
				local hit: MemberKind? = if knownKinds ~= nil then knownKinds[key] else nil
				if hit == nil then
					hit, knownKinds = memberKind(rawInst, key, cls, knownKinds)
				end
				if hit == "other" then
					if dynKind1 == 0 then
						dynKind1, dynK1, dynV1 = 4, key, val
					else
						dynExtra = pushExtraDyn(dynExtra, 4, key, val)
					end
				elseif hit == "signal" then
					if sig1 == nil then
						sig1, cb1 = rawInst[key], val
					else
						signals = pushSignal(signals, rawInst, key, val)
					end
				else
					setCallbackProp(rawInst, key, val)
				end
			else
				rawInst[key] = val
			end
		elseif pt == "number" and childKeys == nil and key == seqKids + 1 then
			if
				if IS_ROBLOX then typeof(val) == "Instance" else (instClean[val] ~= nil or kindOf(val) == "Instance")
			then
				seqKids = key
			else
				return fallbackNew(inst, props, clean, defaults, cls, nil, signals, dynExtra)
			end
		elseif
			pt == "number"
			and isFiniteInt(key)
			and (if IS_ROBLOX then typeof(val) == "Instance" else (instClean[val] ~= nil or kindOf(val) == "Instance"))
		then
			if childKeys == nil then
				if freeKeys ~= nil then
					childKeys = freeKeys
					freeKeys = nil
				else
					childKeys = {}
				end
				for s = 1, seqKids do
					(childKeys :: { number })[s] = s
				end
				prevChildKey = if seqKids > 0 then seqKids else -math.huge
			end
			if key < prevChildKey then
				childUnsorted = true
			end
			prevChildKey = key
			const ck = childKeys :: { number }
			ck[#ck + 1] = key
		else
			return fallbackNew(inst, props, clean, defaults, cls, childKeys, signals, dynExtra)
		end
	end
	if defaults ~= nil then
		if fastDef ~= nil and defaults == builtinDef and (not anyBuiltinMutated or fastDefaults[cls] ~= nil) then
			fastDef(rawInst, defaults, props)
		else
			applyClassDefaults(rawInst, inst, defaults, props, nil)
		end
	end
	if dynKind1 ~= 0 then
		const checkFrozen = hasFrozenBind.v
		local instRef: any = if scoped then inst else nil
		local i, list = 0, dynExtra
		local dk, dkey, dval = dynKind1, dynK1, dynV1
		while true do
			if
				dk == 1
				and scoped
				and not (checkFrozen and table.isfrozen(dval))
				and rawget(dval, BIND_DATA_KEY) == nil
			then
				const e, handled = bindSignalProp(dval, rawInst, inst, dkey, false, nil, nil, true)
				if handled then
					if e ~= nil then
						cleanLen += 1
						clean[cleanLen] = e
					end
				else
					cleanLen += 1
					clean[cleanLen] = bindTo(dval, inst, dkey, false, true)
					needsDestroy = true
				end
			elseif dk == 4 then
				if instRef == nil then
					instRef = getInstRef(inst)
				end
				const ok, effInner, hookedSrc = bindPropFn(dval, instRef, dkey, false, scoped)
				if not ok then
					error(effInner, 0)
				elseif effInner ~= nil then
					cleanLen += 1
					clean[cleanLen] = effInner
				end
				if hookedSrc == true then
					needsDestroy = true
				end
			else
				local nd: boolean
				cleanLen, nd = applyDynProp(dk, dkey, dval, inst, rawInst, clean, cleanLen, scoped)
				if nd then
					needsDestroy = true
				end
			end
			if list == nil then
				break
			end
			i += 3
			if i > #list then
				if freeDyn == nil then
					table.clear(list)
					freeDyn = list
				end
				break
			end
			dk, dkey, dval = list[i - 2], list[i - 1], list[i]
		end
	end
	if hasLO then
		orderState[inst] = false
	end
	if not isLayoutClass then
		const idx = if recentNLIdx == 4 then 1 else recentNLIdx + 1
		recentNLIdx = idx
		recentNonLayout[idx] = inst
	end
	if childKeys == nil and seqKids > 0 then
		if not isTracking() then
			scanNewChildrenOrder(inst, props, nil, seqKids)
			for i = 1, seqKids do
				(props[i] :: any).Parent = inst
			end
		else
			parentNewChildren(inst, props, nil, false, seqKids)
		end
	elseif childKeys ~= nil then
		parentNewChildren(inst, props, childKeys, childUnsorted, seqKids)
	end
	if sig1 ~= nil then
		const useCtx = hooksFlag.hasContexts
		cleanLen += 1
		clean[cleanLen] = sig1:Connect(if useCtx then bindContext(cb1) else cb1)
		if signals ~= nil then
			cleanLen = connectExtraSignals(signals, clean, cleanLen, useCtx)
		end
	end
	if parent == nil and scoped and not needsDestroy then
		if
			seqKids > 0
			and childKeys == nil
			and coalesceInstClean(owner, inst, props, seqKids, clean, cleanLen, instClean, recycleClean)
		then
			return true
		elseif cleanLen > 2 then
			clean[2] = inst
			instClean[inst] = clean
			commitInstClean(owner, clean, true)
			lastScopedInst[1] = inst
			return true
		end
		recycleClean(clean)
		commitInstClean(owner, inst, false)
		lastScopedInst[1] = inst
		return true
	end
	return finishNewSlow(inst, clean, cleanLen, owner, scoped, parent, needsDestroy)
end
-- Templates -----------------------------------------------------------------------------------------------------------

-- While `Flux.template` runs a builder, this lists each instance it makes next to the values that differ per row.
local recording: { any }? = nil
const TEMPLATE_PROPS: any = setmetatable({}, {
	__index = function(props: any, name: any): any
		const prop = setmetatable({ name }, PropMT)
		rawset(props, name, prop)
		return prop
	end,
	__iter = function()
		error("Flux.template: a builder can't loop over its props; name each one it uses", 2)
	end,
})
const function isPerRow(value: any): boolean
	if type(value) == "function" then
		return true
	elseif type(value) ~= "table" or kindOf(value) == "Instance" then
		return false
	end
	return getmetatable(value) == PropMT or isNode(value) or isModel(value)
end
-- Splits a map of attributes or tags, leaving out names that an outer or later directive already set.
const function splitNames(map: any, prefix: string, seen: { [any]: boolean }): ({ [any]: any }, { [any]: any })
	const fixed, perRow = {}, {}
	for name, value in map do
		const slot = prefix .. tostring(name)
		if type(name) ~= "number" and not seen[slot] then
			const into = if isPerRow(value) then perRow else fixed
			into[name], seen[slot] = value, true
		end
	end
	for index, value in map do
		if type(index) == "number" and type(value) == "table" and not isPerRow(value) then
			fixed[index], perRow[index] = splitNames(value, prefix, seen)
		elseif type(index) == "number" then
			const into = if isPerRow(value) then perRow else fixed
			into[index] = value
		end
	end
	return fixed, perRow
end
-- Splits a builder's property table into what the shared prototype keeps and what each row applies. Outer keys win over
-- nested ones, and later nested tables over earlier ones, as in `Flux.new`. `items` lists the children and the numbered
-- entries that differ per row, last one first.
const function splitProps(inst: Instance, props: any, seen: { [any]: boolean }, perRow: any, items: { any }): any
	const fixed, numbers: { any }, directives: { any } = {}, {}, {}
	const isCorner = inst.ClassName == "UICorner"
	for key, value in props do
		if type(key) == "number" then
			const isDirective = type(value) == "table" and rawget(value, 1) == DIRECTIVE_SYMBOL
			table.insert(if isDirective then directives else numbers, key)
		elseif not seen[key] then
			seen[key] = true
			const isRowKey = key == "Parent" or (isCorner and CORNER_SET[key] ~= nil)
			const into = if isRowKey or isPerRow(value) then perRow else fixed
			into[key] = value
		elseif isPerRow(value) and probeMemberKind(inst, key) == "signal" then
			items[#items + 1] = { [key] = value }
		end
	end
	table.sort(directives)
	for k = #directives, 1, -1 do
		const key = directives[k]
		const directive = props[key]
		const kind, value = directive[2], directive[3]
		const isAttr = kind == DIR_ATTR or kind == DIR_ATTR_MAP
		const prefix = if isAttr then "@" elseif kind == DIR_TAG or kind == DIR_TAG_NAMED then "#" else nil
		if prefix ~= nil and type(value) == "string" then
			if not seen[prefix .. value] then
				seen[prefix .. value] = true
				if isPerRow(directive[4]) then
					items[#items + 1] = directive
				else
					fixed[key] = directive
				end
			end
		elseif prefix ~= nil and type(value) == "table" and not isPerRow(value) then
			const still, perRowNames = splitNames(value, prefix, seen)
			fixed[key] = { DIRECTIVE_SYMBOL, kind, still }
			if next(perRowNames) ~= nil then
				items[#items + 1] = { DIRECTIVE_SYMBOL, kind, perRowNames }
			end
		else
			items[#items + 1] = directive
		end
	end
	table.sort(numbers)
	for k = #numbers, 1, -1 do
		const key = numbers[k]
		const value = props[key]
		if kindOf(value) == "Instance" then
			fixed[key], items[#items + 1] = value, value
			continue
		elseif type(value) == "table" and getmetatable(value) ~= PropMT then
			if isNode(value) or Bind.isPortal(value) then
				error(
					"Flux.template: every row would share a reactive child made in the builder; pass it in as a prop instead",
					0
				)
			elseif rawget(value, 1) ~= FIND_SYMBOL then
				fixed[key] = splitProps(inst, value, seen, perRow, items)
				continue
			end
		end
		items[#items + 1] = value
	end
	return fixed
end
-- How many children a prop can hold before their order runs into the fixed children after it.
const PROP_CHILD_ROOM, DIRECTIVE_PLACE = 10_000, -1_000_000
const function recordProps(inst: Instance, props: any): any
	if type(props) ~= "table" then
		return props
	end
	const perRow: any, items: { any } = {}, {}
	const fixed = splitProps(inst, props, {}, perRow, items)
	-- CornerRadius fills the corners without their own radius, so rows get all of them together or none.
	local cornersVary = false
	for key in CORNER_SET do
		cornersVary = cornersVary or isPerRow(perRow[key])
	end
	if not cornersVary then
		for key in CORNER_SET do
			fixed[key], perRow[key] = perRow[key], nil
		end
	end
	const list = recording :: { any }
	const known = table.find(list, inst)
	const earlier = if known ~= nil then list[known + 1] else nil
	-- Numbered entries use their place among the children as the key, which later becomes the order of a child from a prop.
	-- Directives use negative keys, so they never move a child.
	local place, directivePlace = #inst:GetChildren(), DIRECTIVE_PLACE
	if earlier ~= nil then
		for key in earlier do
			if type(key) == "number" and key < 0 then
				directivePlace = math.max(directivePlace, key)
			elseif type(key) == "number" then
				place = math.max(place, key + PROP_CHILD_ROOM)
			end
		end
	end
	local isOpen = place > 0
	for k = #items, 1, -1 do
		const item = items[k]
		if type(item) == "table" and rawget(item, 1) == DIRECTIVE_SYMBOL then
			directivePlace += 1
			perRow[directivePlace] = item
			continue
		end
		place += 1
		if kindOf(item) ~= "Instance" then
			perRow[place] = item
			if getmetatable(item) == PropMT then
				place, isOpen = place + PROP_CHILD_ROOM, true
			end
		elseif isOpen then
			Bind.setAutoOrder(item, place)
		end
	end
	if earlier ~= nil then
		-- The builder configured this instance before, so its latest values win.
		for key in fixed do
			if type(key) == "string" then
				earlier[key] = nil
			end
		end
		for key, value in perRow do
			earlier[key] = value
		end
	elseif next(perRow) ~= nil then
		list[#list + 1], list[#list + 2] = inst, perRow
	end
	return fixed
end

function editInstance(instance: Instance, properties: Type.Map<any>, setRefs: { any }?): Instance
	Compat.requireRoblox("Flux.edit", 4)
	const props = if recording ~= nil then recordProps(instance, properties) else properties
	const clean = allocClean()
	const ok, err, refs = tryEdit(instance, props, clean, nil, false, nil)
	if not ok then
		disposeCleanList(clean)
		if type(props) ~= "table" then
			error(`Flux.edit expects a table of properties, got {compatTypeof(props)}`, 2)
		end
		error(withMigrationHint(err), 0)
	elseif setRefs ~= nil and refs ~= nil then
		-- What contains this edit can still fail, and then these go back too.
		table.move(refs, 1, #refs, #setRefs + 1, setRefs)
	end
	recycleClean(clean)
	return instance
end

const Constructors: ConstructorMap = setmetatable({} :: ConstructorMap, {
	__index = function(self: ConstructorMap, class: string)
		if type(class) ~= "string" then
			error(`Flux.new expects a class name string, got {compatTypeof(class)}`, 3)
		end
		local kinds: { [string]: MemberKind }? = nil
		if IS_ROBLOX then
			kinds = classMemberKinds[class]
			if kinds == nil then
				kinds = {}
				classMemberKinds[class] = kinds :: { [string]: MemberKind }
			end
		end
		local cachedNew: any = false
		const isLayoutClass = class == "UIListLayout"
			or class == "UIGridLayout"
			or class == "UITableLayout"
			or class == "UIPageLayout"
		const builtinDef = builtinDefaults[class]
		const fastDef = fastDefaults[class]
		const function ctor(props: Type.Map<any>): Instance
			local inst: Instance
			if IS_ROBLOX then
				inst = (Instance.new :: any)(class)
			else
				const instApi = Compat.Instance
				if instApi == nil then
					Compat.requireRoblox("Flux.new")
				end
				const newFn = instApi.new
				inst = newFn(class)
				if cachedNew ~= newFn then
					cachedNew = newFn
					local byClass = classMemberKindsByApi[newFn]
					if byClass == nil then
						byClass = {}
						classMemberKindsByApi[newFn] = byClass
					end
					local km = byClass[class]
					if km == nil then
						km = {}
						byClass[class] = km
					end
					kinds = km
				end
			end
			if recording ~= nil then
				props = recordProps(inst, props)
			end
			const defaults = if Flags.defaults then Defaults[class] else nil
			const clean = allocClean()
			const ok, errOrReg = (pcall :: (...any) -> (boolean, any))(
				runNew,
				inst,
				props,
				clean,
				defaults,
				class,
				kinds,
				isLayoutClass,
				builtinDef,
				fastDef
			)
			if not ok then
				disposeCleanList(clean)
				inst:Destroy()
				if type(props) ~= "table" then
					error(`Flux.new "{class}" expects a table of properties, got {compatTypeof(props)}`, 2)
				end
				error(withMigrationHint(errOrReg), 0)
			end
			if errOrReg ~= true then
				recycleClean(clean)
				const owner = rawOwner()
				if owner ~= nil then
					commitInstClean(owner, inst, false)
					lastScopedInst[1] = inst
				end
			end
			return inst
		end
		self[class] = ctor
		return ctor
	end,
})

const function construct(className: string, properties: any): Instance
	return Constructors[className](properties)
end

const EMPTY_PORTALS: { any } = table.freeze({} :: { any })
const function walkPortals(item: any, into: { any }?, seen: { [any]: boolean? }?)
	if into ~= nil then
		while isNode(item) do
			item = get(item)
		end
	end
	if item == nil then
		return
	elseif Bind.isPortal(item) then
		if into ~= nil then
			into[#into + 1] = item
		else
			Bind.mountPortal(item)
		end
	elseif into == nil and isNode(item) then
		const pd: { portals: any?, nextPortals: any? } = {}
		local stopped = false
		cleanup(function()
			if not stopped then
				stopped = true
				Bind.syncPortals(pd, EMPTY_PORTALS, 0)
			end
		end)
		effect(function()
			if not stopped then
				const d: { any } = {}
				walkPortals(item, d, nil)
				Bind.syncPortals(pd, d, #d)
			end
		end):peek()
	elseif type(item) == "table" and kindOf(item) ~= "Instance" and not (seen and seen[item]) then
		const ns: { [any]: boolean? } = seen or {}
		ns[item] = true
		for _, child in item do
			walkPortals(child, into, ns)
		end
		ns[item] = nil
	end
end
const function mount(fn: () -> ...unknown, target: Graph.Reactive<Instance?>?): () -> ()
	if type(fn) ~= "function" then
		error(`Flux.mount expects a function, got {compatTypeof(fn)}`, 2)
	elseif target ~= nil and kindOf(target) ~= "Instance" and not gi.isDynamic(target) then
		error(`Flux.mount expects an Instance target, reactive target, or nil, got {compatTypeof(target)}`, 2)
	end
	local portalStop: ((beforeClear: () -> ()) -> ())? = nil
	const root = Graph.scope(function()
		const result = fn()
		if target ~= nil then
			const _, stopBefore = Bind.mountPortal(Bind.portal(target, result :: any))
			portalStop = stopBefore
		elseif result ~= nil then
			walkPortals(result, nil, nil)
		end
	end)
	local done, targetConn: RBXScriptConnection? = false, nil
	const function dropTarget()
		if targetConn ~= nil then
			targetConn:Disconnect()
			targetConn = nil
		end
	end
	const function destroyRoot()
		root:Destroy()
	end
	const function unmount()
		if not done then
			done = true
			dropTarget()
			if portalStop ~= nil then
				const stop = portalStop
				portalStop = nil
				stop(destroyRoot)
			else
				root:Destroy()
			end
		end
	end
	onInternalDestroy(root, dropTarget)
	if target ~= nil and kindOf(target) == "Instance" then
		targetConn = (target :: Instance).Destroying:Once(unmount)
	end
	return unmount
end

const createTemplate: (build: any) -> any = (function()
	type Step = string | number
	-- Where the props are inside a value: true for a prop itself, a table of those by key for a table, nil for neither.
	type PropMap = true | { [any]: PropMap } | nil
	type Target = {
		-- How to reach the instance from a clone's root: a child's name, or its position when the name isn't unique.
		steps: { Step },
		keys: { string },
		-- The prop each value comes from, or false for one that never changes.
		props: { string | false },
		values: { any },
		kinds: { MemberKind },
		-- What the prototype already holds, so an equal value isn't written again. NO_DEFAULT when it can't be read.
		defaults: { any },
		-- Directives, callbacks, and selectors, applied through `Flux.edit`.
		extra: { [any]: any }?,
		extraProps: PropMap,
		parent: any,
		parentProps: PropMap,
	}
	const NO_DEFAULT: any = table.freeze({})
	const function findSteps(root: Instance, target: Instance): { Step }
		const steps: { Step } = {}
		local current = target
		while current ~= root do
			const parent = current.Parent
			if parent == nil then
				error("Flux.template: an instance with per-row values isn't part of the returned tree", 0)
			end
			local isDirect, step: Step = false, current.Name
			const ok, direct = pcall(readRawProp, parent, current.Name)
			isDirect = ok and direct == current
			const siblings = parent:GetChildren()
			for _, sibling in siblings do
				if sibling ~= current and sibling.Name == current.Name then
					isDirect = false
				end
			end
			if not isDirect then
				step = table.find(siblings, current) :: number
			end
			table.insert(steps, 1, step)
			current = parent
		end
		return steps
	end
	const function isProp(value: any): boolean
		return type(value) == "table" and getmetatable(value) == PropMT
	end
	const function mapProps(value: any, seen: { [any]: boolean }): PropMap
		if type(value) ~= "table" then
			return nil
		end
		const mt = getmetatable(value)
		if mt == PropMT then
			return true
		elseif mt ~= nil or kindOf(value) == "Instance" or seen[value] then
			return nil
		end
		seen[value] = true
		local map: { [any]: PropMap }? = nil
		for key, item in value do
			const inner = mapProps(item, seen)
			if inner ~= nil then
				const found = map or {}
				map, found[key] = found, inner
			end
		end
		return map
	end
	-- Copies only what holds a prop, so tables the builder captured keep their identity.
	const function fill(value: any, map: PropMap, props: any): any
		if map == nil then
			return value
		elseif map == true then
			return props[rawget(value, 1)]
		end
		const filled = table.clone(value)
		for key, inner in map :: { [any]: PropMap } do
			filled[key] = fill(value[key], inner, props)
		end
		return filled
	end
	-- Also returns whether any instance has directives or a parent to apply after the plain values.
	const function compile(root: Instance, recorded: { any }): ({ Target }, boolean)
		for k = 1, #recorded, 2 do
			const inst, dynamic = recorded[k], recorded[k + 1]
			-- Inside the tree, a parent the builder made is part of the prototype.
			if inst ~= root and kindOf(dynamic.Parent) == "Instance" then
				inst.Parent, dynamic.Parent = dynamic.Parent, nil
			end
		end
		const targets: { Target } = {}
		local hasMore = false
		for k = 1, #recorded, 2 do
			const inst, dynamic = recorded[k], recorded[k + 1]
			if next(dynamic) == nil then
				continue
			end
			const parent = dynamic.Parent
			const target: Target = {
				steps = findSteps(root, inst),
				keys = {},
				props = {},
				values = {},
				kinds = {},
				defaults = {},
				extra = nil,
				extraProps = nil,
				parent = parent,
				parentProps = mapProps(parent, {}),
			}
			const isCorner = inst.ClassName == "UICorner"
			for key, value in dynamic do
				if key == "Parent" then
					continue
				elseif isCorner or type(key) ~= "string" then
					const extra = target.extra or {}
					target.extra, extra[key] = extra, value
				else
					const n = #target.keys + 1
					const ok, current = pcall(readRawProp, inst, key)
					target.props[n] = if isProp(value) then rawget(value :: any, 1) else false
					target.keys[n], target.values[n], target.kinds[n], target.defaults[n] =
						key, value, probeMemberKind(inst, key), if ok and current ~= nil then current else NO_DEFAULT
				end
			end
			target.extraProps = mapProps(target.extra, {})
			hasMore = hasMore or target.extra ~= nil or parent ~= nil
			targets[#targets + 1] = target
		end
		return targets, hasMore
	end
	const function fillExtra(target: Target, props: any): { [any]: any }
		const extra = fill(target.extra, target.extraProps, props)
		if type(target.extraProps) == "table" then
			for key, map in target.extraProps do
				-- A prop on its own at a number is usually a child, or a list of them. Its key is its order.
				const child = extra[key]
				if map == true and type(key) == "number" and not isProp(child) and isTakeableChild(child, nil) then
					extra[key] = takeChildren({ child }, key - 1)
				end
			end
		end
		return extra
	end
	-- Returns the clean list's new length and whether the binding needs the instance's `Destroying`.
	const function applyValue(
		target: Instance,
		key: string,
		value: any,
		kind: MemberKind,
		default: any,
		clean: { any },
		cleanLen: number,
		scoped: boolean
	): (number, boolean)
		const rawTarget: any, hasDefault = target, default ~= NO_DEFAULT
		if key == "LayoutOrder" then
			orderState[target] = false
		end
		const vt = type(value)
		if vt == "function" then
			if kind == "signal" then
				cleanLen += 1
				clean[cleanLen] = rawTarget[key]:Connect(if hooksFlag.hasContexts then bindContext(value) else value)
			elseif kind == "callback" then
				setCallbackProp(rawTarget, key, value)
			else
				return applyDynProp(4, key, value, target, rawTarget, clean, cleanLen, scoped, hasDefault, default)
			end
		elseif vt == "table" and getmetatable(value) == SignalMT then
			return applyDynProp(1, key, value, target, rawTarget, clean, cleanLen, scoped, hasDefault, default)
		elseif vt == "table" and isNode(value) then
			return applyDynProp(2, key, value, target, rawTarget, clean, cleanLen, scoped)
		elseif vt == "table" and isModel(value) then
			return applyDynProp(3, key, value, target, rawTarget, clean, cleanLen, scoped)
		elseif value ~= default then
			rawTarget[key] = value
		end
		return cleanLen, false
	end
	-- Applies one row's values and returns whether its owner already tears it down.
	const function hydrate(
		inst: Instance,
		props: any,
		targets: { Target },
		clean: { any },
		owner: any,
		setRefs: { any }?
	): boolean
		local found: { Instance }? = nil
		if #targets > 1 or #targets[1].steps > 0 then
			-- Find every instance first, since a row can rename the ones on the way.
			const list: { Instance } = table.create(#targets) :: { Instance }
			for k, target in targets do
				local current: any = inst
				for _, step in target.steps do
					current = if type(step) == "string" then current[step] else current:GetChildren()[step]
				end
				list[k] = current
			end
			found = list
		end
		if recording ~= nil then
			-- This row is itself part of a builder, so what still depends on a prop waits for the outer template's rows.
			for k, target in targets do
				const values = if target.extra ~= nil then table.clone(fillExtra(target, props)) else {}
				values.Parent = fill(target.parent, target.parentProps, props)
				for index, key in target.keys do
					const value = target.values[index]
					values[key] = if isProp(value) then props[rawget(value, 1)] else value
				end
				editInstance(if found ~= nil then found[k] else inst, values)
			end
			return false
		end
		const scoped = owner ~= nil
		local cleanLen, needsDestroy, rootParent: any = #clean, false, nil
		for k, target in targets do
			const current = if found ~= nil then found[k] else inst
			const names, values, kinds, defaults = target.props, target.values, target.kinds, target.defaults
			for index, key in target.keys do
				const name = names[index]
				local value, isSlow = if name then props[name] else values[index], false
				if value ~= nil then
					cleanLen, isSlow =
						applyValue(current, key, value, kinds[index], defaults[index], clean, cleanLen, scoped)
					needsDestroy = needsDestroy or isSlow
				end
			end
		end
		if setRefs ~= nil then
			for k, target in targets do
				if target.extra ~= nil then
					editInstance(if found ~= nil then found[k] else inst, fillExtra(target, props), setRefs)
				end
			end
			for k, target in targets do
				const parent = fill(target.parent, target.parentProps, props)
				const current = if found ~= nil then found[k] else inst
				if current == inst then
					rootParent = parent
				elseif parent ~= nil then
					applyParent(current, parent, clean, true, nil)
				end
			end
			cleanLen = #clean
		end
		return finishNewSlow(inst, clean, cleanLen, owner, scoped, rootParent, needsDestroy)
	end
	const runBuilder = gi.newRunner("Flux.template builders can't yield; load what they need first", false, true)
	return function(build: any): any
		if type(build) ~= "function" then
			error(`Flux.template expects a builder function, got {compatTypeof(build)}`, 3)
		end
		const outer, recorded = recording, {}
		recording = recorded
		const ok, proto = isolate(runBuilder, build, TEMPLATE_PROPS)
		recording = outer
		if not ok then
			error(proto, 3)
		elseif kindOf(proto) ~= "Instance" then
			error(`Flux.template: the builder must return an Instance, got {compatTypeof(proto)}`, 3)
		end
		const targets, hasMore = compile(proto, recorded)
		const hasTargets, isPinned = #targets > 0, orderState[proto] == false
		return function(props: any): Instance
			if props ~= nil and type(props) ~= "table" then
				error(`Flux.template props must be a table, got {compatTypeof(props)}`, 2)
			end
			const inst = proto:Clone()
			if inst == nil then
				error("Flux.template could not clone the returned Instance (check Archivable)", 2)
			elseif isPinned then
				orderState[inst] = false
			end
			const owner = rawOwner()
			local isOwned = false
			if hasTargets then
				const clean, setRefs = allocClean(), if hasMore then {} else nil
				const ok, res = (pcall :: (...any) -> (boolean, any))(
					hydrate,
					inst,
					props or {},
					targets,
					clean,
					owner,
					setRefs
				)
				if not ok then
					disposeCleanList(clean)
					inst:Destroy()
					if setRefs ~= nil then
						rollbackRefs(setRefs)
					end
					error(withMigrationHint(res), 0)
				end
				isOwned = res
				if not isOwned then
					recycleClean(clean)
				end
			end
			if owner ~= nil and not isOwned then
				commitInstClean(owner, inst, false)
				lastScopedInst[1] = inst
			end
			return inst
		end
	end
end)() :: any

return table.freeze({
	--[[
	Applies reactive properties, events, children, and directives to an existing
	[`Instance`](https://create.roblox.com/docs/reference/engine/classes/Instance) and returns it. Use `Flux.Find` to
	reach instances around it.

	```luau
	Flux.edit(prefab:Clone()) {
		Parent = gui,
		Flux.Find.Child "Title" { Text = title },
	}
	```

	[Open Documentation](https://flux.kohl.gg/guide/roblox/hydration#the-flux-edit-function)
	]]
	edit = function<T>(instance: T & Instance)
		return function(properties: Type.ConstructorProperties<T, Instance>): T
			return editInstance(instance, properties :: any) :: any
		end
	end,
	--[[
	Creates a Roblox [`Instance`](https://create.roblox.com/docs/reference/engine/classes/Instance) of `className` with
	its per-class [defaults](https://flux.kohl.gg/guide/roblox/defaults) and applies a table of properties, events,
	children, and directives. Properties and children accept nodes and getter functions, which stay bound.

	```luau
	const button = Flux.new "TextButton" {
		Text = function()
			return `Clicks: {count()}`
		end,
		Activated = onClick,
		Flux.corner(8),
	}
	```

	[Open Documentation](https://flux.kohl.gg/guide/roblox/creation#the-flux-new-function)
	]]
	new = function<T>(className: T | keyof<Type.Creatable>)
		return Constructors[className] :: (Type.ConstructorProperties<Resolve<T>, Instance>) -> Resolve<T>
	end,
	--[[
	Turns a component into a fast way to make many copies of it. `build` runs once with placeholder props, and each call
	to the returned function clones the result and applies that row's values. Use each prop directly as a property,
	attribute, tag, handler, or child. A prop you leave out keeps what the builder set. `build` can't yield, so load what
	it needs first.

	```luau
	const Row = Flux.template(function(props: { name: Flux.Reactive<string>, onPick: () -> () })
		return Flux.new "TextButton" {
			Activated = props.onPick,
			Flux.new "TextLabel" { Text = props.name },
		}
	end)
	Row({ name = "Sword", onPick = equip })
	```

	[Open Documentation](https://flux.kohl.gg/guide/roblox/creation#reusable-templates-flux-template)
	]]
	template = function<P, T>(build: (props: P) -> T): (props: P) -> T
		return createTemplate(build)
	end,
	--- @ignore
	_internal = table.freeze({ construct = construct }),
	--[[
	Sets or binds [`Instance`](https://create.roblox.com/docs/reference/engine/classes/Instance) attributes inside a
	`Flux.new` or `Flux.edit` table (`Flux.attr(name, value)` or `Flux.attr({ Name = value })`, supporting static
	values, reactive nodes, getters, and `Flux.model`), or creates a reactive `Node<unknown>` mirroring an existing
	instance's attribute (`Flux.attr(instance, name)`).

	```luau
	Flux.new "Frame" { Flux.attr("Kind", "Card"), Flux.attr { Level = level } }
	const health = Flux.attr(character, "Health") -- reads one from an instance
	```

	[Open Documentation](https://flux.kohl.gg/guide/roblox/creation#attributes-flux-attr)
	]]
	attr = attr :: ((instance: Instance, name: string) -> Graph.Node<unknown>) & (<V>(name: string, value: V) -> Type.Directive) & (<T>(attrs: T & CheckAttrMap<T>) -> Type.Directive),
	--[[
	Applies or binds [`CollectionService`](https://create.roblox.com/docs/reference/engine/classes/CollectionService)
	tags inside a `Flux.new` or `Flux.edit` table (`Flux.tag("Name")`, `Flux.tag("Name", condOrModel)`,
	`Flux.tag(nodeOrFn)`, or `Flux.tag({ "Static", Active = cond })`), or creates a reactive `Node<boolean>` mirroring
	an existing instance's tag (`Flux.tag(instance, tag)`).

	```luau
	Flux.new "Frame" { Flux.tag("Card"), Flux.tag("Selected", isSelected) }
	const isEnemy = Flux.tag(character, "Enemy") -- follows one on an instance
	```

	[Open Documentation](https://flux.kohl.gg/guide/roblox/creation#tags-flux-tag)
	]]
	tag = tag :: ((instance: Instance, tag: string) -> Graph.Node<boolean>) & ((name: string, value: TagValue) -> Type.Directive) & ((tags: TagNames) -> Type.Directive) & (<T>(tags: T & CheckMap<T, TagValue, TagNames>) -> Type.Directive),
	--[[
	Connects `GetPropertyChangedSignal` listeners inside a `Flux.new` or `Flux.edit` table (`Flux.changed(prop, fn)` or
	`Flux.changed({ Prop = fn })`). Use `Flux.changed.attr` for attribute changes and `Flux.changed.tag` for tag
	changes.

	[Open Documentation](https://flux.kohl.gg/guide/roblox/creation#change-listeners-flux-changed)
	]]
	changed = changed,
	--[[
	Captures the constructed or edited [`Instance`](https://create.roblox.com/docs/reference/engine/classes/Instance)
	synchronously after children and listeners are wired and before `Parent` is set. Accepts a writable state node
	(`Flux.signal(nil :: Frame?)`) or a callback `(instance) -> Cleanable?`.

	[Open Documentation](https://flux.kohl.gg/guide/roblox/creation#references-flux-ref)
	]]
	ref = ref :: <T>(
		target: { read __fluxState: true, read get: (never) -> Instance?, read set: (never, T, boolean?) -> unknown }
			| ((instance: T) -> ())
			| ((instance: T) -> Clean.Cleanable?)
	) -> Type.Directive<T>,
	--[[
	Registers one or more [`Cleanable`](https://flux.kohl.gg/guide/concepts/effects#cleanup-with-flux-cleanup) values
	inside a `Flux.new` or `Flux.edit` table to be disposed when the instance is destroyed or its owning scope tears
	down.

	[Open Documentation](https://flux.kohl.gg/guide/roblox/creation#cleanup-flux-clean)
	]]
	clean = cleanDir :: (...Clean.Cleanable?) -> Type.Directive,
	--[[
	Runs `fn` inside a new root [scope](https://flux.kohl.gg/guide/concepts/scopes), mounts the returned UI into
	`target` (or mounts returned portals when `target` is omitted), and returns an idempotent `unmount` function. Never
	destroys `target`. `fn` can't yield.

	```luau
	const unmount = Flux.mount(App, player:WaitForChild("PlayerGui"))
	```

	[Open Documentation](https://flux.kohl.gg/guide/roblox/creation#mounting-a-root-flux-mount)
	]]
	mount = mount,
	portal = Bind.portal,
	--- @ignore
	Flags = Flags,
	--[[
	Mutable table of per-class default properties applied by
	[`Flux.new`](https://flux.kohl.gg/guide/roblox/creation#the-flux-new-function).

	[Open Documentation](https://flux.kohl.gg/guide/roblox/defaults)
	]]
	Defaults = Defaults,
	Find = Find,
	--[[
	Partitions `props` into one table per key group plus a final table holding every remaining key, leaving `props`
	untouched (returns a single shallow clone when no key group is passed). Pass a `Flux.prop()` / `Flux.own()`
	schema or an annotated key-literal array (`{ "label" | "onClick" }`) to preserve exact `Pick` and `Omit` types on a
	single group.

	```luau
	const OWN = {
		label = Flux.prop() :: Flux.Reactive<string>,
		onClick = Flux.prop() :: ((...any) -> ())?,
	}
	const own, rest = Flux.split(props, OWN)
	```

	[Open Documentation](https://flux.kohl.gg/guide/concepts/components#splitting-props-with-flux-split)
	]]
	split = split :: <T, G1, G2, G3>(
		props: T,
		g1: G1?,
		g2: G2?,
		g3: G3?,
		...{ [any]: any }
	) -> (Type.SplitFirst<T, G1>, Type.SplitSecond<T, G1, G2>, Type.SplitThird<T, G1, G2, G3>, ...Type.SplitRest<
		T,
		G1,
		G2,
		G3
	>),
	--[[
	Partitions `props` into `(own, rest)` for a single `Flux.own` schema. Supports optional `props` and
	`Flux.prop(default)` defaults.

	[Open Documentation](https://flux.kohl.gg/guide/concepts/components#splitting-props-with-flux-split)
	]]
	splitOwn = split :: <T, G>(props: T, schema: G) -> (Type.Pick<T, G>, Type.Omit<T, G>),
	--[[
	Extracts integer-keyed children into a sorted dense array and returns `(children, rest)` without mutating `props`,
	keeping non-`GuiObject` instances such as layouts and padding in `rest`. When `orderFrom` is provided, sets
	`LayoutOrder = orderFrom + index` on extracted `GuiObject`s whose `LayoutOrder` is still `0`.

	[Open Documentation](https://flux.kohl.gg/guide/concepts/components#accepting-children)
	]]
	takeChildren = takeChildren :: <T>(props: T, orderFrom: number?) -> (Type.Children, Type.CloneProps<T>),
	--[[
	Marks a key in a component prop schema for `Flux.split`. Cast a bare call to declare the type
	(`Flux.prop() :: Flux.Reactive<string>`), or pass `default` (`Flux.prop(16)`) to fill missing or `nil` values
	automatically.

	```luau
	const OWN = Flux.own({ label = Flux.prop() :: Flux.Reactive<string>, radius = Flux.prop(8) })
	```

	[Open Documentation](https://flux.kohl.gg/guide/concepts/components#splitting-props-with-flux-split)
	]]
	prop = prop :: (() -> any) & (<T>(default: T) -> Type.DefaultProp<T>),
	--[[
	Merges 1 to 4 component prop schemas into a single frozen schema table for `Flux.Props` and `Flux.split`.

	[Open Documentation](https://flux.kohl.gg/guide/concepts/components#splitting-props-with-flux-split)
	]]
	own = own :: (<A>(a: A & {}) -> A) & (<A, B, C, D>(
		a: A & {},
		b: B & {},
		c: (C & {})?,
		d: (D & {})?
	) -> Type.MergeOwn<A, B, C, D>),
	--[[
	Returns a frozen shallow snapshot merging 1 to 4 prop tables left-to-right so the rightmost non-`nil` value wins per
	key. Nest `{ base, rest }` arrays or chain `Flux.edit` to combine children and directives instead.

	[Open Documentation](https://flux.kohl.gg/guide/concepts/components#merging-props-with-flux-merge)
	]]
	merge = merge :: <A, B, C, D>(a: A & {}, b: (B & {})?, c: (C & {})?, d: (D & {})?) -> Type.MergeTables<A, B, C, D>,
})
