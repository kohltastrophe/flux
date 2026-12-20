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
const cleanup, bindContext, isNode, untrack = Graph.cleanup, Graph.bindContext, Graph.isNode, Graph.untrack
const gi = Graph._internal
const get, isolate, suspend, snapshot, restore, kindOf, rawOwner, popCleanup, pushInstClean, disposeBindList, lastScopedInst, bindPropFnNew, abortBindFn, SignalMT, Node, PROP_BIND_TAG, hooksFlag, isComputed =
	gi.Node.get,
	gi.isolate,
	gi.suspend,
	gi.snapshot,
	gi.restore,
	gi.kindOf,
	gi.rawOwner,
	gi.popCleanup,
	gi.pushInstClean,
	gi.disposeBindList,
	gi.lastScopedInst,
	gi.bindPropFnNew,
	gi.abortBindFn,
	gi.SignalMT,
	gi.Node,
	gi.propBindTag,
	gi.hooksFlag,
	gi.isComputed
const commitInstClean, WEAK_PROP_BIND_TAG, enableFastBinds = gi.commitInstClean, gi.weakPropBindTag, gi.enableFastBinds
local fastBindsEnabled = false
const INF = math.huge
const newNode: (init: any, equals: any?) -> Graph.Node<any> = gi.new
const bindFrom, bindTo, bindToNew, bindToFn, bindToFnNew, releaseBinding =
	Bind.from, Bind.to, Bind.toNew, Bind.toFn, Bind.toFnNew, Bind.release
const disposeFast, isFastBind, instClean, adoptedClean, orderState, staticOrder, hasAutoFloors, hasFrozenBind, MODEL_SYMBOL, BIND_DATA_KEY, getInstRef, placeNewChildOrder =
	Bind.disposeFast,
	Bind.isFastBind,
	Bind.instClean,
	Bind.adoptedClean,
	Bind.orderState,
	Bind.staticOrder,
	Bind.hasAutoFloors,
	Bind.hasFrozenBind,
	Bind.MODEL_SYMBOL,
	Bind.BIND_DATA_KEY,
	Bind.getInstRef,
	Bind.placeNewChildOrder
const attachToBinding, isModel, onChanged, onTagChanged, setActiveClean =
	Bind.attach, Bind.isModel, Bind.onChanged, Bind.onTagChanged, Bind.setActiveClean
const setAttribute = Bind.setAttribute

-- Defaults & Find -----------------------------------------------------------------------------------------------------

const Defaults: { [string]: { [string]: unknown } } = {}
if Color3 ~= nil and Enum ~= nil and Vector3 ~= nil then
	const WHITE, BLACK = Color3.new(1, 1, 1), Color3.new(0, 0, 0)
	const gui: { [string]: unknown } = { BackgroundColor3 = WHITE, BorderColor3 = BLACK, BorderSizePixel = 0 }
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
type Fallback<Name> = index<Type.Editable & { [string]: Instance }, Name>

--- @ignore
type Selection = Type.Selection
--- @ignore
type ClassSelector = <T>(
	className: (T | keyof<Type.Editable>) & Type.PropertyArgument<T, keyof<Type.Editable>>
) -> (Type.Properties<Fallback<T>>) -> Selection
--- @ignore
type QuerySelector = (query: string) -> ({ read [string | number]: any }) -> Selection
--- @ignore
type ParentSelector = () -> ({ read [string | number]: any }) -> Selection

const function resolveFind(applied: { any }, inst: Instance, apply: (Instance, Type.Map<any>, ...any) -> ...any)
	const q, res, props = applied[4], applied[2](inst, applied[4]), applied[3]
	const kind, who = kindOf(res), if q == nil then "a Find selector" else `query "{q}"`
	if kind == "Instance" then
		apply(res, props)
	elseif kind == "table" then
		for _, item in res do
			if kindOf(item) == "Instance" then
				apply(item, props)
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
Members of `T` that a `split` group named by `G` receives. Required members stay required; when key names are only
known as `string` (an unannotated array), every member becomes optional.

[Open Documentation](https://flux.kohl.gg/guide/concepts/components#splitting-props-with-flux-split)
]]
export type Pick<T, G> = Type.Pick<T, G>

--[[
Members of `T` that no `split` group claimed: properties forwarded to the root instance.

[Open Documentation](https://flux.kohl.gg/guide/concepts/components#splitting-props-with-flux-split)
]]
export type Omit<T, G> = Type.Omit<T, G>

const schemasWithDefaults: { [any]: boolean } = setmetatable({}, { __mode = "k" })
const takenOrderFrom: { [any]: number } = setmetatable({}, { __mode = "k" })

const function merge(...: any): any
	const merged = {}
	for i = 1, select("#", ...) do
		const src = select(i, ...)
		if src ~= nil then
			if type(src) ~= "table" then
				error(`Flux.merge expects tables or nil, got {compatTypeof(src)}`, 2)
			end
			for k, v in src do
				merged[k] = v
			end
		end
	end
	return table.freeze(merged)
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
const function isTakeableChild(v: any, seen: { [any]: boolean }?): boolean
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
	const ns = seen or {}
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
const function appendOrdered(taken: { any }, child: any, orderFrom: number, seen: { [any]: boolean }?)
	if kindOf(child) == "Instance" then
		const place = #taken + 1
		Bind.setAutoOrder(child, orderFrom + place)
		taken[place] = child
	elseif isNode(child) or Bind.isPortal(child) then
		taken[#taken + 1] = child
	elseif not (seen and seen[child]) then
		const ns = seen or {}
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
	const made: Graph.Node<any>? = if modelNode == nil and type(val) == "function" then isolate(newNode, val) else nil
	if modelNode ~= nil then
		val = modelNode
	elseif made ~= nil then
		val, clean[#clean + 1] = made, made
	end
	if isNode(val) then
		const node = val :: Graph.Node<any>
		const instRef: { Instance? } = setmetatable({ inst }, WEAK_V) :: any
		local active, disposed, disconnect: (() -> ())? = false, false, nil
		local effRef: Graph.Node<any>? = nil
		const function sync(nextOn: boolean, apply: boolean)
			const target = instRef[1]
			if target == nil then
				if not disposed then
					disposed = true
					if disconnect then
						disconnect()
					end
					if effRef then
						effRef:Destroy()
					end
					if made then
						made:Destroy()
					end
				end
				return
			end
			if not disposed and nextOn ~= active then
				active = nextOn
				setTagCount(target, tag, nextOn, apply)
			elseif not disposed and apply and not nextOn then
				stripTag(target, tag)
			end
		end
		const eff = isolate(effect, function()
			if instRef[1] == nil then
				sync(false, false)
				return
			end
			sync(not not get(node), true)
		end)
		effRef = eff
		clean[#clean + 1] = eff
		-- An immediate CollectionService listener can replace the claim during the first write.
		claimTag(inst, tag, function(target: Instance, strip: boolean)
			if not disposed then
				disposed = true
				if disconnect then
					disconnect()
				end
				eff:Destroy()
				if made then
					made:Destroy()
				end
				if active then
					active = false
					setTagCount(target, tag, false, strip)
				end
			end
		end, clean)
		sync(not not node:peek(), true)
		if modelNode ~= nil and not disposed then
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
	local made: Graph.Node<any>? = nil
	if type(val) == "function" then
		const computedNode = isolate(newNode, val)
		made, val = computedNode, computedNode
		clean[#clean + 1] = computedNode
	end
	if isNode(val) then
		const node = val :: Graph.Node<any>
		const instRef: { Instance? } = setmetatable({ inst }, WEAK_V) :: any
		local curSet: { [string]: boolean }, disposed = {}, false
		local effRef: Graph.Node<any>? = nil
		const function diffTags(nextSet: { [string]: boolean }, apply: boolean)
			const target = instRef[1]
			if target == nil then
				curSet = nextSet
				if not disposed then
					disposed = true
					if effRef then
						effRef:Destroy()
					end
					if made then
						made:Destroy()
					end
				end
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
			if disposed then
				return
			elseif instRef[1] == nil then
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
		update(node:peek())
		const eff = isolate(effect, function()
			if instRef[1] == nil then
				diffTags({}, false)
				return
			end
			update(get(node))
		end)
		effRef = eff
		clean[#clean + 1] = eff
		clean[#clean + 1] = function()
			if not disposed then
				disposed = true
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
type TagValue = Type.PropValue<boolean?> | Type.Model<boolean>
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
		read attr: ChangedMapFn,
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
			elseif type(b) ~= "function" then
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
			--[[
	Connects `GetAttributeChangedSignal(name)` listeners inside a `Flux.new` or `Flux.edit` table. Accepts
	`(name, listener)` or `{ Name = listener }`.

	[Open Documentation](https://flux.kohl.gg/guide/roblox/creation#change-listeners-flux-changed)
	]]
			attr = changedAttr :: ChangedMapFn,
			--[[
	Connects `CollectionService` tag change listeners inside a `Flux.new` or `Flux.edit` table. Listeners receive
	`present: boolean`. Accepts `(tag, listener)` or `{ Tag = listener }`.

	[Open Documentation](https://flux.kohl.gg/guide/roblox/creation#change-listeners-flux-changed)
	]]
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
		if not isNode(target) then
			error(`Flux.ref expects a writable signal node or callback, got {compatTypeof(target)}`, 2)
		end
		const mt: any = getmetatable(target)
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
}
--- @ignore
type ConstructorMap = { [any]: (properties: Type.Map<any>) -> Instance }

const pooledState: EditState = { parent = nil, clean = {} }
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
const WEAK_REC: any = table.freeze({ __mode = "v" })
const recentInst: { Instance? }, recState: { any }, recentClean: { { any }? }, recentAuto: { boolean } =
	setmetatable({}, WEAK_REC) :: any, setmetatable({}, WEAK_REC) :: any, setmetatable({}, WEAK_REC) :: any, {}
const hasAdoptedClean: { [{ any }]: true } = setmetatable({}, { __mode = "k" }) :: any
const guiClassCache: { [string]: boolean } = {}
const function isGuiClass(cls: string, inst: Instance): boolean
	const hit = guiClassCache[cls]
	if hit ~= nil then
		return hit
	end
	const g = inst:IsA("GuiObject")
	guiClassCache[cls] = g
	return g
end
local recentN, recAllAuto, recDeferred, recEpoch = 0, true, false, 0

@native
const function flushRecent()
	const n, wasDef, prevOwner = recentN, recDeferred, recState[1]
	recentN, recAllAuto, recDeferred = 0, true, false
	recEpoch += 1
	recState[1], recState[2] = nil, nil
	for r = 1, n do
		const ri, rc = recentInst[r], recentClean[r]
		recentInst[r], recentClean[r] = nil, nil
		if ri ~= nil then
			if rc ~= nil then
				instClean[ri] = rc
				if wasDef and prevOwner ~= nil then
					commitInstClean(prevOwner, rc, true)
				end
			elseif wasDef and prevOwner ~= nil then
				commitInstClean(prevOwner, ri, false)
			end
		end
	end
end

gi.setRecentHook(recState, flushRecent)

Bind.setRecentCleanLookup(function(inst: Instance): { any }?
	for r = recentN, 1, -1 do
		if recentInst[r] == inst then
			return recentClean[r]
		end
	end
	return nil
end)

@native
const function appendRecent(inst: Instance, clean: { any }?, canAuto: boolean)
	recentN += 1
	recentInst[recentN], recentClean[recentN] = inst, clean
	if canAuto then
		if not recAllAuto then
			recentAuto[recentN] = true
		end
	else
		if recAllAuto then
			for r = 1, recentN - 1 do
				recentAuto[r] = true
			end
			recAllAuto = false
		end
		recentAuto[recentN] = false
	end
end

@native
const function pushDeferredRecent(owner: any, inst: Instance, clean: { any }?, canAuto: boolean)
	if recState[1] == owner and recDeferred then
		if recentN >= 16 then
			flushRecent()
			recState[1], recDeferred = owner, true
		end
	else
		if recentN > 0 then
			flushRecent()
		end
		recState[1], recDeferred = owner, true
	end
	lastScopedInst[1] = inst
	appendRecent(inst, clean, canAuto)
end

const function pushRecent(inst: Instance, owner: any, clean: { any }?, fns: { any }?, canAuto: boolean?)
	if recState[1] ~= owner or recDeferred or recentN >= 16 then
		if recentN > 0 then
			flushRecent()
		end
		recState[1], recState[2] = owner, fns
	end
	appendRecent(inst, clean, canAuto == true)
end

const function finishAdoptedClean(child: Instance, cc: { any }, parentClean: { any }, hadBinds: boolean)
	if instClean[child] == cc then
		instClean[child] = nil
	end
	const wasAdopter = hasAdoptedClean[cc]
	if hadBinds then
		adoptedClean[child] = parentClean
		hasAdoptedClean[parentClean] = true
	end
	if wasAdopter then
		adoptedClean[cc] = parentClean
		hasAdoptedClean[parentClean] = true
	end
	cc[2] = false
	if not wasAdopter and freeCleanN < 8 then
		freeCleanN += 1
		freeCleans[freeCleanN] = cc
	end
end

const function applyAutoOrder(child: any, nextOrder: number): number
	const cur = child.LayoutOrder
	if (cur == 0 and orderState[child] ~= false) or cur == orderState[child] then
		if cur ~= nextOrder then
			child.LayoutOrder = nextOrder
		end
		orderState[child] = nextOrder
		return nextOrder + 1
	end
	return nextOrder
end

@native
const function mergeAdoptedClean(child: Instance, cc: { any }, clean: { any }, cleanLen: number): number
	const hadBinds = cc[3] ~= nil
	local j = 3
	while true do
		const item = cc[j]
		if item == nil then
			break
		end
		if item then
			cleanLen += 1
			clean[cleanLen] = item
		end
		cc[j] = nil
		j += 1
	end
	finishAdoptedClean(child, cc, clean, hadBinds)
	return cleanLen
end

const function tryAdoptChild(parentClean: { any }, child: Instance, owner: any)
	if recState[1] ~= owner then
		return
	end
	for i = recentN, 1, -1 do
		if recentInst[i] == child then
			const cc = recentClean[i]
			const expected: any = if cc ~= nil then cc else child
			if recDeferred or popCleanup(owner, expected) then
				if cc ~= nil then
					mergeAdoptedClean(child, cc, parentClean, #parentClean)
				end
				recentInst[i], recentClean[i] = nil, nil
				while recentN > 0 and recentInst[recentN] == nil do
					recentN -= 1
				end
				if recentN == 0 then
					recAllAuto = true
					if recDeferred then
						recDeferred, recState[1] = false, nil
					end
				end
			end
			return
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
const function applyVal(
	inst: Instance,
	name: any,
	val: any,
	isAttr: boolean,
	seen: any,
	clean: { any },
	isNew: boolean?,
	state: EditState?,
	scopedOverride: boolean?
)
	if seen then
		if seen[name] then
			return
		end
		seen[name] = true
	end
	if type(val) == "function" then
		if isNew then
			const scoped = if scopedOverride ~= nil then scopedOverride else state ~= nil and state.scoped == true
			if bindToFnNew(val, inst, name, isAttr, clean, scoped) and state then
				state.needsDestroy = true
			end
		else
			clean[#clean + 1] = bindToFn(val, inst, name, isAttr, isNew)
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
			const scoped = if scopedOverride ~= nil then scopedOverride else state ~= nil and state.scoped == true
			if not bindToNew(val, inst, name, isAttr, clean, scoped) and state then
				state.needsDestroy = true
			end
		else
			clean[#clean + 1] = bindTo(val, inst, name, isAttr, isNew)
		end
	else
		if not isNew then
			releaseBinding(inst, name, isAttr)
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
	state: EditState?,
	scoped: boolean
)
	if not hasCornerSide(seen) then
		if not isNew then
			for i = 1, 4 do
				releaseBinding(inst, CORNER_KEYS[i], false)
			end
		end
		applyVal(inst, "CornerRadius", val, false, nil, clean, isNew, state, scoped)
		return
	end
	if not isNew then
		releaseBinding(inst, "CornerRadius", false)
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
		applyVal(inst, t[1], val, false, nil, clean, isNew, state, scoped)
		if n > 1 then
			const node = val[2]
			for i = 2, n do
				applyVal(inst, t[i], node, false, nil, clean, isNew, state, scoped)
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
			applyVal(inst, t[i], src, false, nil, clean, isNew, state, scoped)
		end
		return
	end
	for i = 1, n do
		applyVal(inst, t[i], val, false, nil, clean, isNew, state, scoped)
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
const function memberKind(inst: Instance, rawInst: any, prop: string, state: EditState): MemberKind
	if IS_ROBLOX or type(rawInst) == "userdata" then
		const cls = state.className or inst.ClassName
		state.className = cls
		const known = classMemberKinds[cls] or {}
		classMemberKinds[cls] = known
		local hit = known[prop]
		if hit == nil then
			hit = probeMemberKind(rawInst, prop)
			known[prop] = hit
		end
		return hit
	end
	return probeMemberKind(rawInst, prop)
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
const function disposeCleanList(clean: { any })
	disposeBindList(clean, 3, disposeFallback)
	table.clear(clean)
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
	inst:Destroy()
end
gi.setInstCleanHook(INST_CLEAN_TAG, destroyInstClean, instClean, disposeFallback)
const function collectNestedPlans(
	inst: Instance,
	props: Type.Map<any>,
	state: EditState,
	nestedKeys: { number },
	seen: { [any]: boolean }?,
	collect: (Instance, Type.Map<any>, EditState, { [any]: boolean }?) -> EditPlan?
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
	const np: { [number]: EditPlan }, visited = {}, seen or {}
	visited[props] = true
	for i = #nestedKeys, 1, -1 do
		const k = nestedKeys[i]
		np[k] = collect(inst, props[k], state, visited) :: any
	end
	visited[props] = nil
	return np
end
const function collectProps(
	inst: Instance,
	props: Type.Map<any>,
	state: EditState,
	seen: { [any]: boolean }?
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
					releaseBinding(inst, key, false)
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
			const mk = memberKind(inst, rawInst, key, state)
			if mk == "signal" then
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
					signals = sg
				end
				sg[#sg + 1], sg[#sg + 2] = rawInst[key], val
				continue
			elseif mk == "callback" then
				if seenProps == nil or not seenProps[key] then
					if seenProps then
						seenProps[key] = true
					end
					if not isNew then
						releaseBinding(inst, key, false)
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

local editInstance: (instance: Instance, properties: Type.Map<any>, defaults: { [string]: unknown }?) -> Instance

const function applyChildren(inst: Instance, plan: EditPlan?, state: EditState)
	if plan == nil then
		return
	end
	const props, clean = plan.props, state.clean
	if plan.keys then
		const nested, orderBase, keys = plan.nested, takenOrderFrom[props], plan.keys
		for _, key in keys do
			const child: any = props[key]
			if kindOf(child) == "Instance" then
				if state.isNew then
					placeNewChildOrder(inst, child)
				else
					Bind.placeChildOrder(inst, child)
				end
				child.Parent = inst
			elseif type(child) == "function" then
				state.actions = push(state.actions, child)
			elseif isNode(child) then
				state.needsDestroy = true
				clean[#clean + 1] = Bind.children(child, inst, if orderBase ~= nil then orderBase + key else nil)
			elseif Bind.isPortal(child) then
				state.needsDestroy = true
				clean[#clean + 1] = Bind.mountPortal(child)
			elseif rawget(child, 1) == FIND_SYMBOL then
				resolveFind(child, inst, editInstance)
			elseif nested then
				applyChildren(inst, nested[key], state)
			end
		end
		if state.isNew and recentN > 0 then
			const ow = rawOwner()
			if ow ~= nil then
				for i = #keys, 1, -1 do
					const child: any = props[keys[i]]
					if kindOf(child) == "Instance" then
						tryAdoptChild(clean, child, ow)
					end
				end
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
				connectChanged(inst, d[3], d[4], d[5], d[6], lbl, clean)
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
const function runEdit(
	inst: Instance,
	props: Type.Map<any>,
	clean: { any },
	defaults: any,
	isNew: boolean?,
	cls: string?
)
	if not isNew and recentN > 0 then
		flushRecent()
	end
	const owner = rawOwner()
	const scoped = isNew == true and owner ~= nil
	const usingPool = not stateInUse
	const state: EditState = if usingPool
		then pooledState
		else { parent = nil, clean = clean, isNew = isNew, scoped = scoped, className = cls } :: EditState
	if usingPool then
		stateInUse = true
		state.parent, state.seenProps, state.seenAttrs, state.seenTags, state.clean, state.actions, state.refs, state.isNew, state.scoped, state.className, state.needsDestroy, state.hasCornerRadius, state.cornerRadius =
			nil, nil, nil, nil, clean, nil, nil, isNew, scoped, cls, nil, nil, nil
	end
	const plan = collectProps(inst, props, state)
	const seenAfter = state.seenProps or props
	if state.hasCornerRadius then
		const cornerVal = state.cornerRadius
		state.hasCornerRadius, state.cornerRadius = nil, nil
		applyCornerRadius(inst, cornerVal, seenAfter, clean, isNew, state, scoped)
	end
	local registeredClean = false
	if isNew and clean[3] ~= nil then
		instClean[inst] = clean
		registeredClean = true
	end
	if defaults ~= nil and type(props) == "table" then
		const seen = seenAfter
		const rawInst: any = inst
		const expandDefaultCorner = defaults.CornerRadius ~= nil
			and isUICorner(inst, state)
			and (hasCornerSide(seen) or hasCornerSide(defaults))
		if isNew then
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
		else
			const sa, s1, s2, s3, s4, s5, s6 = suspend()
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
			restore(sa, s1, s2, s3, s4, s5, s6)
		end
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
			plan.props, plan.keys, plan.signals, plan.changed, plan.refs, plan.nested =
				nil :: any, nil, nil, nil, nil, nil
			freePlan = plan
		end
	end
	const refs, parent, actions, needsDestroy = state.refs, state.parent, state.actions, state.needsDestroy == true
	if usingPool then
		state.parent, state.seenProps, state.seenAttrs, state.seenTags, state.clean, state.actions, state.refs, state.isNew, state.scoped, state.className, state.needsDestroy, state.hasCornerRadius, state.cornerRadius =
			nil, nil, nil, nil, nil :: any, nil, nil, nil, nil, nil, nil, nil, nil
		stateInUse = false
	end
	local refHasClean = false
	if refs then
		for _, r in refs do
			if type(r) == "function" then
				const rc = untrack(r :: (Instance) -> any, inst)
				if rc ~= nil then
					refHasClean = true
					clean[#clean + 1] = rc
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
	const parentIsFn, hasActions = type(parent) == "function", actions ~= nil and #actions > 0
	const parentIsModel = isModel(parent)
	const parentIsDyn = parentIsFn or parentIsModel or isNode(parent)
	local cleaned, registeredDestroy = false, false
	if parentIsDyn or clean[3] ~= nil or hasActions then
		if isNew and not registeredClean then
			instClean[inst] = clean
		end
		if isNew and owner ~= nil and not needsDestroy and not refHasClean and not parentIsDyn and not hasActions then
			registeredDestroy = true
			clean[2] = inst
			const fns = pushInstClean(owner, inst, clean)
			if parent == nil then
				pushRecent(inst, owner, clean, fns)
			end
		else
			const function cleanAll()
				if not cleaned then
					cleaned = true
					if instClean[inst] == clean then
						instClean[inst] = nil
					end
					disposeCleanList(clean)
				end
			end
			clean[#clean + 1] = inst.Destroying:Once(cleanAll)
			if owner ~= nil then
				if isNew then
					registeredDestroy = true
					lastScopedInst[1] = inst
					cleanup(function()
						cleanAll()
						inst:Destroy()
					end)
				else
					cleanup(cleanAll)
				end
			end
		end
	end
	if parent ~= nil then
		if parentIsModel then
			const node, customSetter = parent[2], parent[3]
			const unbind, claimed = bindTo(node, inst, "Parent", false)
			if cleaned then
				unbind()
			elseif claimed then
				clean[#clean + 1] = unbind
				connectModel(node, inst, "Parent", false, clean, customSetter)
			end
		elseif parentIsDyn then
			const unbind = if parentIsFn
				then bindToFn(parent, inst, "Parent", false, isNew)
				else bindTo(parent, inst, "Parent", false, isNew)
			if cleaned then
				unbind()
			else
				clean[#clean + 1] = unbind
			end
		else
			if not isNew then
				releaseBinding(inst, "Parent", false)
			end
			const sa, s1, s2, s3, s4, s5, s6 = suspend()
			const rawParentInst: any = inst
			rawParentInst.Parent = parent
			restore(sa, s1, s2, s3, s4, s5, s6)
		end
	end
	if hasActions and actions ~= nil and not cleaned then
		for _, action in actions do
			clean[#clean + 1] = task.defer(bindContext(action), inst)
		end
	end
	return registeredDestroy
end
const function runEditFallback(
	inst: Instance,
	props: Type.Map<any>,
	clean: { any },
	defaults: any,
	cls: string
): boolean
	const prevPool = stateInUse
	const prevRefs = pendingRefRollback
	pendingRefRollback = nil
	const gNode, gOwner, gSet, gCtx, gEval, gChildren = snapshot()
	const ok, res = (pcall :: (...any) -> (boolean, any))(runEdit, inst, props, clean, defaults, true, cls)
	if not ok then
		const failedRefs = pendingRefRollback
		pendingRefRollback = prevRefs
		if not prevPool then
			table.clear(pooledState)
		end
		stateInUse = prevPool
		restore(true, gNode, gOwner, gSet, gCtx, gEval, gChildren)
		rollbackRefs(failedRefs)
		error(res, 0)
	end
	pendingRefRollback = prevRefs
	return res == true
end
const function lookupMemberKindSlow(
	rawInst: any,
	key: string,
	cls: string,
	knownKinds: { [string]: MemberKind }?
): (MemberKind, { [string]: MemberKind }?)
	if knownKinds ~= nil then
		const hit = probeMemberKind(rawInst, key)
		knownKinds[key] = hit
		return hit, knownKinds
	elseif IS_ROBLOX or type(rawInst) == "userdata" then
		local km = classMemberKinds[cls]
		if km == nil then
			km = {}
			classMemberKinds[cls] = km
		end
		local hit = km[key]
		if hit == nil then
			hit = probeMemberKind(rawInst, key)
			km[key] = hit
		end
		return hit, km
	end
	return probeMemberKind(rawInst, key), nil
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

const function adoptChildrenSlow(
	inst: Instance,
	props: Type.Map<any>,
	clean: { any },
	cleanLen: number,
	childKeys: { number }?,
	childUnsorted: boolean,
	seqKids: number,
	owner: any,
	scoped: boolean
): number
	if childKeys ~= nil and childUnsorted then
		table.sort(childKeys)
	end
	const nKids = if childKeys ~= nil then #childKeys else seqKids
	for i = 1, nKids do
		const child: any = props[if childKeys ~= nil then childKeys[i] else i]
		placeNewChildOrder(inst, child)
	end
	for i = 1, nKids do
		const child: any = props[if childKeys ~= nil then childKeys[i] else i]
		child.Parent = inst
	end
	if scoped and recentN > 0 and recState[1] == owner then
		for i = nKids, 1, -1 do
			const child = props[if childKeys ~= nil then childKeys[i] else i]
			tryAdoptChild(clean, child, owner)
		end
		cleanLen = #clean
	end
	if childKeys ~= nil and freeKeys == nil then
		table.clear(childKeys)
		freeKeys = childKeys
	end
	return cleanLen
end

const function finishNewSlow(
	inst: Instance,
	props: Type.Map<any>,
	clean: { any },
	cleanLen: number,
	defaults: any,
	cls: string,
	isGuiHint: boolean?,
	owner: any,
	scoped: boolean,
	parent: any,
	needsDestroy: boolean
): boolean
	const rawInst: any = inst
	local parentIsFn, parentIsModel, parentIsDyn = false, false, false
	if parent ~= nil then
		parentIsFn = type(parent) == "function"
		parentIsModel = not parentIsFn and isModel(parent)
		parentIsDyn = parentIsFn or parentIsModel or isNode(parent)
	end
	local cleaned, registeredDestroy = false, false
	if parentIsDyn or cleanLen > 2 then
		instClean[inst] = clean
		if scoped and not needsDestroy and not parentIsDyn then
			registeredDestroy = true
			clean[2] = inst
			const rFns: { any }? = if not recDeferred and recState[1] == owner then recState[2] else nil
			local fns: { any }
			if rFns ~= nil then
				fns = rFns
				fns[#fns + 1] = clean
				lastScopedInst[1] = inst
			else
				if recentN > 0 then
					flushRecent()
				end
				fns = pushInstClean(owner, inst, clean)
				recState[1], recState[2] = owner, fns
			end
			if parent == nil then
				pushRecent(
					inst,
					owner,
					clean,
					fns,
					(isGuiHint or (isGuiHint == nil and isGuiClass(cls, inst)))
						and props.LayoutOrder == nil
						and (defaults == nil or defaults.LayoutOrder == nil)
				)
			end
		else
			const function cleanAll()
				if not cleaned then
					cleaned = true
					if instClean[inst] == clean then
						instClean[inst] = nil
					end
					disposeCleanList(clean)
				end
			end
			clean[#clean + 1] = inst.Destroying:Once(cleanAll)
			if scoped then
				registeredDestroy = true
				pushInstClean(owner, inst, function()
					cleanAll()
					inst:Destroy()
				end)
			end
		end
	end
	if parent ~= nil then
		if parentIsModel then
			const node, customSetter = parent[2], parent[3]
			const unbind, claimed = bindTo(node, inst, "Parent", false)
			if cleaned then
				unbind()
			elseif claimed then
				clean[#clean + 1] = unbind
				connectModel(node, inst, "Parent", false, clean, customSetter)
			end
		elseif parentIsDyn then
			const unbind = if parentIsFn
				then bindToFn(parent, inst, "Parent", false, true)
				else bindTo(parent, inst, "Parent", false, true)
			if cleaned then
				unbind()
			else
				clean[#clean + 1] = unbind
			end
		else
			const sa, s1, s2, s3, s4, s5, s6 = suspend()
			const ok, err = (pcall :: any)(setRawProp, rawInst, "Parent", parent)
			restore(sa, s1, s2, s3, s4, s5, s6)
			if not ok then
				error(err, 0)
			end
		end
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
	scoped: boolean
): (number, boolean)
	const s: any = val[1]
	if s ~= nil then
		if (hooksFlag.hasHooks and s.hooks ~= nil) or (hasFrozenBind.v and table.isfrozen(val)) then
			cleanLen += 1
			clean[cleanLen] = bindTo(val, inst, key, false, true)
			return cleanLen, true
		end
		const n0 = s[4]
		if n0 ~= nil and rawget(val, BIND_DATA_KEY) == nil then
			if not fastBindsEnabled then
				fastBindsEnabled = true
				enableFastBinds()
			end
			rawInst[key] = s[1]
			const n = n0 + 1
			const e: any = {
				if scoped then PROP_BIND_TAG else WEAK_PROP_BIND_TAG,
				INF,
				INF,
				8,
				key,
				s,
				n,
				if scoped then inst else getInstRef(inst),
			}
			s[4], s[n + 5] = n, e
			cleanLen += 1
			clean[cleanLen] = e
			return cleanLen, false
		elseif n0 == nil then
			rawInst[key] = s[1]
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

const function pushExtraSignal(signals: { any }?, rawInst: any, key: string, val: any): { any }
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

const function adoptNonDeferred(
	inst: Instance,
	props: Type.Map<any>,
	clean: { any },
	cleanLen: number,
	seqKids: number,
	owner: any,
	scoped: boolean,
	hasLO: boolean,
	isGuiHint: boolean?,
	cls: string,
	defaults: any,
	needsDestroy: boolean,
	parent: any,
	sig1: any,
	cb1: any,
	signals: { any }?
): (boolean, number, any)
	const expectedRecN = recentN
	const baseRec = expectedRecN - seqKids
	const fns: { any } = recState[2]
	const fnN = #fns
	const baseFn = fnN - seqKids
	if baseFn < 0 then
		return false, adoptChildrenSlow(inst, props, clean, cleanLen, nil, false, seqKids, owner, scoped), sig1
	end
	for i = 1, seqKids do
		const child: any = props[i]
		const r = baseRec + i
		const cc = recentClean[r]
		if recentInst[r] ~= child or fns[baseFn + i] ~= (cc or child) then
			return false, adoptChildrenSlow(inst, props, clean, cleanLen, nil, false, seqKids, owner, scoped), sig1
		end
	end
	const epoch = recEpoch
	local nextOrder = 1
	for i = 1, seqKids do
		const child: any = props[i]
		nextOrder = applyAutoOrder(child, nextOrder)
		child.Parent = inst
	end
	if nextOrder > 1 then
		staticOrder[inst] = nextOrder - 1
	end
	if
		recEpoch == epoch
		and not recDeferred
		and recState[1] == owner
		and recState[2] == fns
		and recentN == expectedRecN
		and #fns == fnN
	then
		for i = 1, seqKids do
			const child: any = props[i]
			const r = baseRec + i
			const cc = recentClean[r]
			fns[baseFn + i] = nil
			recentInst[r], recentClean[r] = nil, nil
			if cc ~= nil then
				cleanLen = mergeAdoptedClean(child, cc, clean, cleanLen)
			end
		end
		recentN = baseRec
		if baseRec == 0 then
			recAllAuto = true
		end
	elseif recEpoch == epoch and recState[1] == owner and recentN > 0 then
		for i = seqKids, 1, -1 do
			tryAdoptChild(clean, props[i], owner)
		end
		cleanLen = #clean
	end
	if not needsDestroy and parent == nil then
		if sig1 ~= nil then
			const useCtx = hooksFlag.hasContexts
			cleanLen += 1
			clean[cleanLen] = sig1:Connect(if useCtx then bindContext(cb1) else cb1)
			if signals ~= nil then
				cleanLen = connectExtraSignals(signals, clean, cleanLen, useCtx)
			end
			sig1 = nil
		end
		if cleanLen > 2 and not recDeferred and recState[1] == owner and recState[2] == fns then
			clean[2] = inst
			fns[#fns + 1] = clean
			lastScopedInst[1] = inst
			if recentN >= 16 then
				flushRecent()
				recState[1], recState[2] = owner, fns
			end
			appendRecent(
				inst,
				clean,
				not hasLO
					and (isGuiHint or (isGuiHint == nil and isGuiClass(cls, inst)))
					and (defaults == nil or defaults.LayoutOrder == nil)
			)
			return true, cleanLen, nil
		end
	end
	return false, cleanLen, sig1
end

const function finishLeafNonDeferred(
	inst: Instance,
	clean: { any },
	owner: any,
	hasLO: boolean,
	isGuiHint: boolean?,
	cls: string,
	defaults: any
): boolean
	const rFns: { any }? = if not recDeferred and recState[1] == owner then recState[2] else nil
	if rFns ~= nil then
		rFns[#rFns + 1] = clean
		lastScopedInst[1] = inst
		if recentN >= 16 then
			flushRecent()
			recState[1], recState[2] = owner, rFns
		end
	else
		if recentN > 0 then
			flushRecent()
		end
		recState[1], recState[2] = owner, pushInstClean(owner, inst, clean)
	end
	appendRecent(
		inst,
		clean,
		not hasLO
			and (isGuiHint or (isGuiHint == nil and isGuiClass(cls, inst)))
			and (defaults == nil or defaults.LayoutOrder == nil)
	)
	return true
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
	scoped: boolean
): (number, boolean)
	if kind == 1 then
		return bindSignalSlow(val, inst, rawInst, key, clean, cleanLen, scoped)
	elseif kind == 2 then
		const fast = bindToNew(val, inst, key, false, clean, scoped)
		return #clean, not fast
	elseif kind == 3 then
		return bindModelProp(val, inst, key, clean, cleanLen), true
	end
	const effInner, hookedSrc = bindPropFnNew(val, if scoped then inst else getInstRef(inst), key, scoped)
	if effInner ~= nil then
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
	clean[1], clean[2] = INST_CLEAN_TAG, false
	return runEditFallback(inst, props, clean, defaults, cls)
end

@native
const function runNew(
	inst: Instance,
	props: Type.Map<any>,
	clean: { any },
	defaults: any,
	cls: string,
	cachedKinds: { [string]: MemberKind }?,
	isGuiHint: boolean?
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
	local cleanLen, seqKids, recOff = 2, 0, 0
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
					hit, knownKinds = lookupMemberKindSlow(rawInst, key, cls, knownKinds)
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
						signals = pushExtraSignal(signals, rawInst, key, val)
					end
				else
					setCallbackProp(rawInst, key, val)
				end
			else
				rawInst[key] = val
			end
		elseif pt == "number" and childKeys == nil and key == seqKids + 1 then
			if recentInst[recOff + key] == val then
				seqKids = key
			elseif key == 1 and recentN > 1 then
				local foundRec = false
				for r = recentN, 2, -1 do
					if recentInst[r] == val then
						recOff = r - 1
						foundRec = true
						break
					end
				end
				if foundRec or instClean[val] ~= nil or kindOf(val) == "Instance" then
					seqKids = 1
				else
					return fallbackNew(inst, props, clean, defaults, cls, nil, signals, dynExtra)
				end
			elseif instClean[val] ~= nil or kindOf(val) == "Instance" then
				seqKids = key
			else
				return fallbackNew(inst, props, clean, defaults, cls, nil, signals, dynExtra)
			end
		elseif pt == "number" and isFiniteInt(key) and (instClean[val] ~= nil or kindOf(val) == "Instance") then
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
		for k, v in defaults do
			if
				props[k] == nil
				and not (k == "Font" and props.FontFace ~= nil)
				and not (k == "FontFace" and props.Font ~= nil)
			then
				rawInst[k] = v
			end
		end
	end
	if dynKind1 ~= 0 then
		local nd: boolean
		cleanLen, nd = applyDynProp(dynKind1, dynK1, dynV1, inst, rawInst, clean, cleanLen, scoped)
		if nd then
			needsDestroy = true
		end
		if dynExtra ~= nil then
			const list = dynExtra :: { any }
			for i = 1, #list, 3 do
				cleanLen, nd = applyDynProp(list[i], list[i + 1], list[i + 2], inst, rawInst, clean, cleanLen, scoped)
				if nd then
					needsDestroy = true
				end
			end
			if freeDyn == nil then
				table.clear(list)
				freeDyn = list
			end
		end
	end
	if hasLO then
		orderState[inst] = false
	end
	if childKeys ~= nil or seqKids > 0 then
		if
			scoped
			and not hasAutoFloors.v
			and childKeys == nil
			and recState[1] == owner
			and recentN >= seqKids
			and recDeferred
		then
			const baseRec = recentN - seqKids
			local allMatched = true
			for i = 1, seqKids do
				const r = baseRec + i
				if recentInst[r] ~= props[i] or (not recAllAuto and not recentAuto[r]) then
					allMatched = false
					break
				end
			end
			if allMatched then
				const expectedRecN = recentN
				const epoch = recEpoch
				local nextOrder = 1
				for i = 1, seqKids do
					const child: any = props[i]
					nextOrder = applyAutoOrder(child, nextOrder)
					child.Parent = inst
				end
				if nextOrder > 1 then
					staticOrder[inst] = nextOrder - 1
				end
				if recEpoch == epoch and recDeferred and recState[1] == owner and recentN == expectedRecN then
					for i = 1, seqKids do
						const child: any = props[i]
						const r = baseRec + i
						if recentInst[r] == child then
							const cc = recentClean[r]
							recentInst[r], recentClean[r] = nil, nil
							if cc ~= nil then
								cleanLen = mergeAdoptedClean(child, cc, clean, cleanLen)
							end
						end
					end
					recentN = baseRec
					if baseRec == 0 then
						recAllAuto = true
					end
				elseif recEpoch == epoch and recState[1] == owner and recentN > 0 then
					for i = seqKids, 1, -1 do
						tryAdoptChild(clean, props[i], owner)
					end
					cleanLen = #clean
				end
			else
				cleanLen = adoptChildrenSlow(inst, props, clean, cleanLen, nil, false, seqKids, owner, scoped)
			end
		elseif
			scoped
			and not hasAutoFloors.v
			and childKeys == nil
			and recState[1] == owner
			and recentN >= seqKids
			and recAllAuto
			and recState[2] ~= nil
		then
			local done: boolean
			done, cleanLen, sig1 = adoptNonDeferred(
				inst,
				props,
				clean,
				cleanLen,
				seqKids,
				owner,
				scoped,
				hasLO,
				isGuiHint,
				cls,
				defaults,
				needsDestroy,
				parent,
				sig1,
				cb1,
				signals
			)
			if done then
				return true
			end
		else
			cleanLen = adoptChildrenSlow(inst, props, clean, cleanLen, childKeys, childUnsorted, seqKids, owner, scoped)
		end
	end
	if sig1 ~= nil then
		const useCtx = hooksFlag.hasContexts
		cleanLen += 1
		clean[cleanLen] = sig1:Connect(if useCtx then bindContext(cb1) else cb1)
		if signals ~= nil then
			cleanLen = connectExtraSignals(signals, clean, cleanLen, useCtx)
		end
	end
	if parent == nil and scoped and not needsDestroy and cleanLen > 2 then
		clean[2] = inst
		const oh = owner[2]
		if oh == nil or oh == -1 then
			pushDeferredRecent(
				owner,
				inst,
				clean,
				not hasLO
					and (isGuiHint or (isGuiHint == nil and isGuiClass(cls, inst)))
					and (defaults == nil or defaults.LayoutOrder == nil)
			)
			return true
		end
		if recentN == 0 then
			recDeferred, recState[1] = false, nil
		end
		return finishLeafNonDeferred(inst, clean, owner, hasLO, isGuiHint, cls, defaults)
	end
	if recentN == 0 then
		recDeferred, recState[1] = false, nil
	end
	return finishNewSlow(inst, props, clean, cleanLen, defaults, cls, isGuiHint, owner, scoped, parent, needsDestroy)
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
		clean[2] = false
		freeCleanN += 1
		freeCleans[freeCleanN] = clean
	end
end
const function runProtectedEdit(
	inst: Instance,
	props: Type.Map<any>,
	defaults: any,
	isNew: boolean,
	cls: string?
): (Instance, boolean)
	const clean = allocClean()
	const prevPool = stateInUse
	const prevRefs = pendingRefRollback
	pendingRefRollback = nil
	const gNode, gOwner, gSet, gCtx, gEval, gChildren = snapshot()
	const probeBefore = hooksFlag.fnProbeBusy
	local ok: boolean, errOrReg: any
	if isNew and cls ~= nil then
		ok, errOrReg = (pcall :: (...any) -> (boolean, any))(runNew, inst, props, clean, defaults, cls, nil)
	else
		ok, errOrReg = (pcall :: (...any) -> (boolean, any))(runEdit, inst, props, clean, defaults, isNew, cls)
	end
	if not ok then
		const failedRefs = pendingRefRollback
		pendingRefRollback = prevRefs
		if not prevPool then
			table.clear(pooledState)
		end
		stateInUse = prevPool
		if not probeBefore and hooksFlag.fnProbeBusy then
			abortBindFn()
		end
		restore(true, gNode, gOwner, gSet, gCtx, gEval, gChildren)
		rollbackRefs(failedRefs)
		disposeCleanList(clean)
		if isNew then
			inst:Destroy()
		end
		error(withMigrationHint(errOrReg), 0)
	end
	pendingRefRollback = prevRefs
	recycleClean(clean)
	return inst, errOrReg == true
end
function editInstance(instance: Instance, properties: Type.Map<any>, defaults: { [string]: unknown }?): Instance
	Compat.requireRoblox("Flux.edit", 4)
	const inst = runProtectedEdit(instance, properties, defaults, false, nil)
	return inst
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
		local isGui: boolean? = nil
		local cachedNew: any = false
		@native
		const function ctor(props: Type.Map<any>): Instance
			local inst: Instance
			if IS_ROBLOX then
				inst = (Instance.new :: any)(class)
				if isGui == nil then
					isGui = guiClassCache[class]
					if isGui == nil then
						isGui = inst:IsA("GuiObject")
						guiClassCache[class] = isGui
					end
				end
			else
				const instApi = Compat.Instance
				if instApi == nil then
					Compat.requireRoblox("Flux.new")
				end
				const newFn = instApi.new
				inst = newFn(class)
				if cachedNew ~= newFn then
					cachedNew = newFn
					isGui = inst:IsA("GuiObject")
					guiClassCache[class] = isGui :: boolean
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
			const defaults = if Flags.defaults then Defaults[class] else nil
			const clean = allocClean()
			const probeBefore = hooksFlag.fnProbeBusy
			const ok, errOrReg = (pcall :: (...any) -> (boolean, any))(
				runNew,
				inst,
				props,
				clean,
				defaults,
				class,
				kinds,
				isGui
			)
			if not ok then
				if not probeBefore and hooksFlag.fnProbeBusy then
					abortBindFn()
				end
				disposeCleanList(clean)
				inst:Destroy()
				error(withMigrationHint(errOrReg), 0)
			end
			if errOrReg ~= true then
				recycleClean(clean)
				const owner = rawOwner()
				if owner ~= nil then
					const noParent = type(props) ~= "table" or props.Parent == nil
					const oh = owner[2]
					if noParent and (oh == nil or oh == -1) then
						pushDeferredRecent(
							owner,
							inst,
							nil,
							isGui == true
								and (type(props) ~= "table" or props.LayoutOrder == nil)
								and (defaults == nil or defaults.LayoutOrder == nil)
						)
					else
						local fns: { any }
						if not recDeferred and recState[1] == owner and recState[2] ~= nil then
							fns = recState[2] :: { any }
							fns[#fns + 1] = inst
							lastScopedInst[1] = inst
						else
							if recentN > 0 then
								flushRecent()
							end
							fns = pushInstClean(owner, inst, inst)
							recState[1], recState[2] = owner, fns
						end
						if noParent then
							pushRecent(
								inst,
								owner,
								nil,
								fns,
								isGui
									and (type(props) ~= "table" or props.LayoutOrder == nil)
									and (defaults == nil or defaults.LayoutOrder == nil)
							)
						end
					end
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
const function walkPortals(item: any, into: { any }?, seen: { [any]: boolean }?)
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
		const ns = seen or {}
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
	root:onDestroy(dropTarget)
	if target ~= nil and kindOf(target) == "Instance" then
		targetConn = (target :: Instance).Destroying:Once(unmount)
	end
	return unmount
end

const createTemplate: (classOrPrefab: any, props: any?) -> any = (function()
	type SlotEntry = {
		steps: { string },
		direct: { boolean },
		direct1: string?,
		kinds: { [string]: MemberKind },
		protoInst: Instance,
		defaults: { [string]: any },
		isCorner: boolean,
	}
	const NO_DEF: any = table.freeze({})
	const function buildSlotMap(root: Instance): ({ [string]: SlotEntry }, { [string]: MemberKind }, { [string]: any })
		const slots: { [string]: SlotEntry } = {}
		const rootKinds: { [string]: MemberKind } = {}
		const rootDefaults: { [string]: any } = {}
		const qInst: { Instance } = { root }
		const qSteps: { { string } } = { {} }
		const qDirect: { { boolean } } = { {} }
		const qPath: { string } = { "" }
		local head = 1
		while head <= #qInst do
			const cur, curSteps, curDirect, curPath = qInst[head], qSteps[head], qDirect[head], qPath[head]
			head += 1
			for _, child in cur:GetChildren() do
				const name = child.Name
				const okDirect, directVal = pcall(readRawProp, cur, name)
				const isDirect = okDirect and directVal == child
				const nextSteps = table.clone(curSteps)
				nextSteps[#nextSteps + 1] = name
				const nextDirect = table.clone(curDirect)
				nextDirect[#nextDirect + 1] = isDirect
				const relPath = if curPath == "" then name else `{curPath}/{name}`
				const entry: SlotEntry = {
					steps = nextSteps,
					direct = nextDirect,
					direct1 = if #nextSteps == 1 and isDirect then name else nil,
					kinds = {},
					protoInst = child,
					defaults = {},
					isCorner = child.ClassName == "UICorner",
				}
				if slots[relPath] == nil then
					slots[relPath] = entry
				end
				if slots[name] == nil then
					slots[name] = entry
				end
				const n = #qInst + 1
				qInst[n], qSteps[n], qDirect[n], qPath[n] = child, nextSteps, nextDirect, relPath
			end
		end
		return slots, rootKinds, rootDefaults
	end
	@native
	const function resolveSlot(root: Instance, entry: SlotEntry): Instance?
		local cur: any = root
		const steps, direct = entry.steps, entry.direct
		const n = #steps
		if n == 1 then
			return if direct[1] then cur[steps[1]] else cur:FindFirstChild(steps[1])
		end
		for i = 1, n do
			cur = if direct[i] then cur[steps[i]] else cur:FindFirstChild(steps[i])
			if cur == nil then
				return nil
			end
		end
		return cur
	end
	const function cacheDefault(protoInst: Instance, defaults: { [string]: any }, key: string): any
		const ok, cur = pcall(readRawProp, protoInst, key)
		const v = if ok and cur ~= nil then cur else NO_DEF
		defaults[key] = v
		return v
	end
	@native
	const function applyTemplateProps(
		target: Instance,
		props: { [any]: any },
		kinds: { [string]: MemberKind },
		protoInst: Instance,
		defaults: { [string]: any },
		clean: { any },
		scoped: boolean,
		isRoot: boolean,
		isCorner: boolean
	): any
		if type(props) ~= "table" then
			error(`Flux.template props must be a table, got {compatTypeof(props)}`, 0)
		end
		if props[1] ~= nil then
			editInstance(target, props)
			return nil
		end
		const rawTarget: any = target
		const expandCorner = isCorner and props.CornerRadius ~= nil and hasCornerSide(props)
		local parentVal: any = nil
		local extraNonString: { [any]: any }? = nil
		const useCtx = hooksFlag.hasContexts
		local cleanLen = #clean
		for k, v in props do
			if type(k) ~= "string" then
				if extraNonString == nil then
					extraNonString = {}
				end
				(extraNonString :: { [any]: any })[k] = v
				continue
			end
			if k == "Parent" then
				if isRoot then
					parentVal = v
					continue
				end
			elseif expandCorner and k == "CornerRadius" then
				continue
			elseif k == "LayoutOrder" then
				orderState[target] = false
			end
			const vt = type(v)
			if vt == "function" then
				local mk = kinds[k]
				if mk == nil then
					mk = probeMemberKind(rawTarget, k)
					kinds[k] = mk
				end
				if mk == "signal" then
					cleanLen += 1
					clean[cleanLen] = rawTarget[k]:Connect(if useCtx then bindContext(v) else v)
				elseif mk == "callback" then
					setCallbackProp(rawTarget, k, v)
				else
					-- UICorner.CornerRadius reads TopLeftRadius, so never skip writing it against the cached default.
					const forceCorner = isCorner and k == "CornerRadius"
					local defVal: any = NO_DEF
					if not forceCorner then
						defVal = defaults[k]
						if defVal == nil then
							defVal = cacheDefault(protoInst, defaults, k)
						end
					end
					const effInner = bindPropFnNew(
						v,
						if scoped then target else getInstRef(target),
						k,
						scoped,
						not forceCorner and defVal ~= NO_DEF,
						if not forceCorner and defVal ~= NO_DEF then defVal else nil
					)
					if effInner ~= nil then
						cleanLen += 1
						clean[cleanLen] = effInner
					end
				end
			elseif vt == "table" then
				const mt = getmetatable(v)
				if mt == SignalMT then
					const s: any = v[1]
					const n0 = if s ~= nil then s[4] else nil
					if
						s ~= nil
						and n0 ~= nil
						and (not hooksFlag.hasHooks or s.hooks == nil)
						and (not hasFrozenBind.v or not table.isfrozen(v))
						and rawget(v, BIND_DATA_KEY) == nil
					then
						if not fastBindsEnabled then
							fastBindsEnabled = true
							enableFastBinds()
						end
						const initVal = s[1]
						const forceCorner = isCorner and k == "CornerRadius"
						local defVal: any = NO_DEF
						if not forceCorner then
							defVal = defaults[k]
							if defVal == nil then
								defVal = cacheDefault(protoInst, defaults, k)
							end
						end
						if forceCorner or defVal == NO_DEF or defVal ~= initVal then
							rawTarget[k] = initVal
						end
						const n = n0 + 1
						const e: any = {
							if scoped then PROP_BIND_TAG else WEAK_PROP_BIND_TAG,
							INF,
							INF,
							8,
							k,
							s,
							n,
							if scoped then target else getInstRef(target),
						}
						s[4], s[n + 5] = n, e
						cleanLen += 1
						clean[cleanLen] = e
					else
						cleanLen = bindSignalSlow(v, target, rawTarget, k, clean, cleanLen, scoped)
					end
				elseif isNode(v) then
					bindToNew(v, target, k, false, clean, scoped)
					cleanLen = #clean
				elseif isModel(v) then
					cleanLen = bindModelProp(v, target, k, clean, cleanLen)
				else
					rawTarget[k] = v
				end
			else
				const forceCorner = isCorner and k == "CornerRadius"
				local defVal: any = NO_DEF
				if not forceCorner then
					defVal = defaults[k]
					if defVal == nil then
						defVal = cacheDefault(protoInst, defaults, k)
					end
				end
				if forceCorner or defVal == NO_DEF or defVal ~= v then
					rawTarget[k] = v
				end
			end
		end
		if expandCorner then
			applyCornerRadius(target, props.CornerRadius, props, clean, true, nil, scoped)
		end
		if extraNonString ~= nil then
			editInstance(target, extraNonString)
		end
		return parentVal
	end
	@native
	const function runTemplateHydrate(
		inst: Instance,
		proto: Instance,
		rootProps: any?,
		slotProps: { [string]: any }?,
		rootKinds: { [string]: MemberKind },
		rootDefaults: { [string]: any },
		rootIsCorner: boolean,
		slotMap: { [string]: SlotEntry },
		clean: { any },
		scoped: boolean
	): any
		local rootParent: any = nil
		if rootProps ~= nil then
			rootParent =
				applyTemplateProps(inst, rootProps, rootKinds, proto, rootDefaults, clean, scoped, true, rootIsCorner)
		end
		if slotProps ~= nil then
			if type(slotProps) ~= "table" then
				error(`Flux.template slots must be a table, got {compatTypeof(slotProps)}`, 0)
			end
			const rawInst: any = inst
			for slotName, sp in slotProps do
				const entry = slotMap[slotName]
				if entry == nil then
					error(`Flux.template slot "{tostring(slotName)}" not found`, 0)
				end
				const d1 = entry.direct1
				const slotInst = if d1 ~= nil then rawInst[d1] else resolveSlot(inst, entry)
				if slotInst == nil then
					error(`Flux.template slot "{tostring(slotName)}" could not be resolved`, 0)
				end
				applyTemplateProps(
					slotInst,
					sp,
					entry.kinds,
					entry.protoInst,
					entry.defaults,
					clean,
					scoped,
					false,
					entry.isCorner
				)
			end
		end
		if rootParent ~= nil then
			if isModel(rootParent) then
				const node, customSetter = rootParent[2], rootParent[3]
				const unbind, claimed = bindTo(node, inst, "Parent", false)
				if claimed then
					clean[#clean + 1] = unbind
					connectModel(node, inst, "Parent", false, clean, customSetter)
				end
			elseif type(rootParent) == "function" then
				clean[#clean + 1] = bindToFn(rootParent, inst, "Parent", false, true)
			elseif isNode(rootParent) then
				clean[#clean + 1] = bindTo(rootParent, inst, "Parent", false, true)
			else
				(inst :: any).Parent = rootParent
			end
		end
		return rootParent
	end
	const function hasDynamicClean(root: Instance): boolean
		if instClean[root] ~= nil then
			return true
		end
		for _, desc in root:GetDescendants() do
			if instClean[desc] ~= nil then
				return true
			end
		end
		return false
	end
	const function finishTemplate(proto: Instance): any
		const slotMap, rootKinds, rootDefaults = buildSlotMap(proto)
		const rootIsCorner = proto.ClassName == "UICorner"
		local liveProto: Instance? = proto
		@native
		const function cloneOnly(): Instance
			const p = liveProto
			if p == nil then
				error("Cannot instantiate a destroyed Flux.template", 3)
			end
			const inst = p:Clone()
			const owner = rawOwner()
			if owner ~= nil then
				const clean = allocClean()
				clean[2] = inst
				instClean[inst] = clean
				commitInstClean(owner, clean, true)
				lastScopedInst[1] = inst
				setActiveClean(owner, inst, clean)
			end
			return inst
		end
		@native
		const function instantiate(_: any, rootProps: any?, slotProps: { [string]: any }?): Instance
			if rootProps == nil and slotProps == nil then
				return cloneOnly()
			end
			const p = liveProto
			if p == nil then
				error("Cannot instantiate a destroyed Flux.template", 2)
			end
			const inst = p:Clone()
			const owner = rawOwner()
			const scoped = owner ~= nil
			const clean = allocClean()
			const probeBefore = hooksFlag.fnProbeBusy
			const ok, parentVal: any = (pcall :: (...any) -> (boolean, any))(
				runTemplateHydrate,
				inst,
				p,
				rootProps,
				slotProps,
				rootKinds,
				rootDefaults,
				rootIsCorner,
				slotMap,
				clean,
				scoped
			)
			if not ok then
				if not probeBefore and hooksFlag.fnProbeBusy then
					abortBindFn()
				end
				disposeCleanList(clean)
				inst:Destroy()
				error(withMigrationHint(parentVal), 0)
			end
			if scoped then
				clean[2] = inst
				instClean[inst] = clean
				commitInstClean(owner, clean, true)
				lastScopedInst[1] = inst
				setActiveClean(owner, inst, clean)
			elseif clean[3] ~= nil then
				instClean[inst] = clean
				local cleaned = false
				clean[#clean + 1] = inst.Destroying:Once(function()
					if not cleaned then
						cleaned = true
						if instClean[inst] == clean then
							instClean[inst] = nil
						end
						disposeCleanList(clean)
					end
				end)
			else
				recycleClean(clean)
			end
			return inst
		end
		const function destroyTemplate()
			const p = liveProto
			if p ~= nil then
				liveProto = nil
				p:Destroy()
			end
		end
		return table.freeze(setmetatable(
			{
				clone = function(): Instance
					return cloneOnly()
				end,
				Destroy = destroyTemplate,
			},
			table.freeze({
				__call = instantiate,
			})
		))
	end
	const function buildFromClass(className: string, props: any?): any
		if props ~= nil and type(props) ~= "table" then
			error(`Flux.template props must be a table or nil, got {compatTypeof(props)}`, 2)
		end
		const ok, built = isolate(pcall, Constructors[className], props or {})
		if not ok then
			error(built, 2)
		end
		if hasDynamicClean(built) then
			built:Destroy()
			error("Flux.template blueprint must be static; pass reactive bindings when instantiating the template", 2)
		end
		if rawOwner() ~= nil then
			const detached = built:Clone()
			built:Destroy()
			if detached == nil then
				error("Flux.template could not clone blueprint Instance (check Archivable)", 2)
			end
			return finishTemplate(detached)
		end
		return finishTemplate(built)
	end
	return function(classOrPrefab: any, props: any?): any
		if type(classOrPrefab) == "string" then
			if props ~= nil then
				return buildFromClass(classOrPrefab, props)
			end
			return function(blueprintProps: any?): any
				return buildFromClass(classOrPrefab, blueprintProps)
			end
		elseif kindOf(classOrPrefab) == "Instance" then
			if props ~= nil then
				error("Flux.template(prefab) does not accept a second props argument; pass props when instantiating", 2)
			end
			const cloned = (classOrPrefab :: Instance):Clone()
			if cloned == nil then
				error("Flux.template could not clone prefab Instance (check Archivable)", 2)
			end
			return finishTemplate(cloned)
		end
		error(`Flux.template expects a class name string or Instance prefab, got {compatTypeof(classOrPrefab)}`, 2)
	end
end)() :: any

return table.freeze({
	--[[
	Applies reactive properties, events, children, and directives to an existing
	[`Instance`](https://create.roblox.com/docs/reference/engine/classes/Instance). Guards against cyclic child tables
	to prevent stack overflow.

	[Open Documentation](https://flux.kohl.gg/guide/roblox/hydration#the-flux-edit-function)
	]]
	edit = function<T>(instance: T & Instance)
		return function(properties: Type.Properties<T>): T
			return editInstance(instance, properties :: any) :: any
		end
	end,
	--[[
	Creates a Roblox [`Instance`](https://create.roblox.com/docs/reference/engine/classes/Instance) of `className` with
	its per-class [defaults](https://flux.kohl.gg/guide/roblox/defaults) and applies a table of properties, events,
	children, and directives. Guards against cyclic child tables to prevent stack overflow.

	[Open Documentation](https://flux.kohl.gg/guide/roblox/creation#the-flux-new-function)
	]]
	new = function<T>(className: (T | keyof<Type.Creatable>) & Type.PropertyArgument<T, keyof<Type.Creatable>>)
		return Constructors[className] :: (Type.Properties<Type.Resolve<T>>) -> Type.Resolve<T>
	end,
	--[[
	Builds a reusable static instance template from a class name and static property table (applying
	[`Flux.Defaults`](https://flux.kohl.gg/guide/roblox/defaults) once at definition time) or from an existing Studio
	prefab [`Instance`](https://create.roblox.com/docs/reference/engine/classes/Instance). Call `template(props?,
	slots?)` for declarative hydration or `template:clone()` for zero-table cloning paired with `Flux.bind`.

	[Open Documentation](https://flux.kohl.gg/guide/roblox/creation#reusable-templates-flux-template)
	]]
	template = function<T>(
		target: (T | keyof<Type.Creatable> | Instance) & Type.TemplateArgument<T, keyof<Type.Creatable>>
	): Type.TemplateReturn<
		T,
		(props: Type.Properties<Type.ResolveTemplateTarget<T>>?) -> Type.Template<Type.ResolveTemplateTarget<T>>,
		Type.Template<T>
	>
		return createTemplate(target) :: any
	end,
	--- @ignore
	_internal = table.freeze({ construct = construct }),
	--[[
	Sets or binds [`Instance`](https://create.roblox.com/docs/reference/engine/classes/Instance) attributes inside a
	`Flux.new` or `Flux.edit` table (`Flux.attr(name, value)` or `Flux.attr({ Name = value })`, supporting static
	values, reactive nodes, getters, and `Flux.model`), or creates a reactive `Node<unknown>` mirroring an existing
	instance's attribute (`Flux.attr(instance, name)`).

	[Open Documentation](https://flux.kohl.gg/guide/roblox/creation#attributes-flux-attr)
	]]
	attr = attr :: ((instance: Instance, name: string) -> Graph.Node<unknown>) & (<V>(name: string, value: V) -> Type.Directive) & (<T>(attrs: T & CheckAttrMap<T>) -> Type.Directive),
	--[[
	Applies or binds [`CollectionService`](https://create.roblox.com/docs/reference/engine/classes/CollectionService)
	tags inside a `Flux.new` or `Flux.edit` table (`Flux.tag("Name")`, `Flux.tag("Name", condOrModel)`,
	`Flux.tag(nodeOrFn)`, or `Flux.tag({ "Static", Active = cond })`), or creates a reactive `Node<boolean>` mirroring
	an existing instance's tag (`Flux.tag(instance, tag)`).

	[Open Documentation](https://flux.kohl.gg/guide/roblox/creation#tags-flux-tag)
	]]
	tag = tag :: ((instance: Instance, tag: string) -> Graph.Node<boolean>) & ((name: string, value: TagValue) -> Type.Directive) & ((
		tags: string
			| Graph.Node<string | { read [number]: string } | nil>
			| (() -> string | { read [number]: string } | nil)
	) -> Type.Directive) & (<T>(tags: T & CheckMap<T, TagValue, string>) -> Type.Directive),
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
	destroys `target`.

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
	keeping non-`GuiObject` instances such as layouts and padding in `rest`. Guards against cyclic child tables to
	prevent stack overflow. When `orderFrom` is provided, sets `LayoutOrder = orderFrom + index` on extracted
	`GuiObject`s whose `LayoutOrder` is still `0`.

	[Open Documentation](https://flux.kohl.gg/guide/concepts/components#accepting-children)
	]]
	takeChildren = takeChildren :: <T>(props: T, orderFrom: number?) -> (Type.Children, Type.CloneProps<T>),
	--[[
	Marks a key in a component prop schema for `Flux.split`. Cast a bare call to declare the type
	(`Flux.prop() :: Flux.Reactive<string>`), or pass `default` (`Flux.prop(16)`) to fill missing or `nil` values
	automatically.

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
