--!strict
--!optimize 2
--[[
Declarative Roblox instance creation (`new`), hydration (`edit`), root mounting (`mount`), per-class `Defaults`,
global `Flags`, `Find` selectors, and component prop helpers (`own`, `prop`, `split`, `splitOwn`, `takeChildren`,
`merge`).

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
const dispose, effect, getOwner = Graph.dispose, Graph.effect, Graph.getOwner
const cleanup, bindContext, isNode, untrack = Graph.cleanup, Graph.bindContext, Graph.isNode, Graph.untrack
const gi = Graph._internal
const get, isolate, suspend, snapshot, restore, kindOf =
	gi.Node.get, gi.isolate, gi.suspend, gi.snapshot, gi.restore, gi.kindOf
const newNode: (init: any, equals: any?) -> Graph.Node<any> = gi.new
const bindFrom, bindTo, bindToFn, releaseBinding = Bind.from, Bind.to, Bind.toFn, Bind.release
const attachToBinding, isModel, onChanged, onTagChanged = Bind.attach, Bind.isModel, Bind.onChanged, Bind.onTagChanged
const setAttribute, setProperty = Bind.setAttribute, Bind.setProperty

-- Defaults & Find -----------------------------------------------------------------------------------------------------

const function buildDefaults(): { [string]: { [string]: unknown } }
	if Color3 == nil or Enum == nil or Vector3 == nil then
		return {}
	end
	const WHITE, BLACK = Color3.new(1, 1, 1), Color3.new(0, 0, 0)
	const gui: { [string]: unknown } = { BackgroundColor3 = WHITE, BorderColor3 = BLACK, BorderSizePixel = 0 }
	const txt = table.clone(gui)
	txt.Font, txt.Text, txt.TextColor3 = Enum.Font.SourceSans, "", BLACK
	const out: { [string]: { [string]: unknown } } = {
		Part = { Material = Enum.Material.SmoothPlastic, Size = Vector3.new(1, 1, 1), Anchored = true },
	}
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
			out[n] = table.clone(g[2])
		end
	end
	out.SurfaceGui.PixelsPerStud, out.SurfaceGui.SizingMode = 50, Enum.SurfaceGuiSizingMode.PixelsPerStud
	out.ImageButton.AutoButtonColor, out.ScrollingFrame.ScrollBarImageColor3 = false, BLACK
	out.TextBox.ClearTextOnFocus, out.TextButton.AutoButtonColor = false, false
	return out
end

--[[
Mutable table of per-class default properties applied by
[`Flux.new`](https://flux.kohl.gg/guide/roblox/creation#the-flux-new-function).

[Open Documentation](https://flux.kohl.gg/guide/roblox/defaults)
]]
const Defaults: { [string]: { [string]: unknown } } = buildDefaults()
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

--[[
Result type returned by `Flux.Find` selectors when placed as children inside `Flux.edit`.

[Open Documentation](https://flux.kohl.gg/guide/roblox/hydration#instance-selectors-flux-find)
]]
export type Selection = Type.Selection

--[[
Class-matched `Flux.Find` selector accepting typed properties for `className`.

[Open Documentation](https://flux.kohl.gg/guide/roblox/hydration#available-selectors)
]]
export type ClassSelector = <T>(className: T | keyof<Type.Editable>) -> (Type.Properties<Fallback<T>>) -> Selection

--[[
Name, path, or query `Flux.Find` selector returning a property-table applier.

[Open Documentation](https://flux.kohl.gg/guide/roblox/hydration#available-selectors)
]]
export type QuerySelector = (query: string) -> ({ read [string | number]: any }) -> Selection

--[[
Zero-argument parent `Flux.Find` selector (`Find.Parent() { ... }`).

[Open Documentation](https://flux.kohl.gg/guide/roblox/hydration#available-selectors)
]]
export type ParentSelector = () -> ({ read [string | number]: any }) -> Selection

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
Instance selectors (`Child`, `Descendant`, `Ancestor`, `Path`, `Query`) for hydrating trees inside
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

	[Open Documentation](https://flux.kohl.gg/guide/roblox/hydration#instance-selectors-flux-find)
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

	[Open Documentation](https://flux.kohl.gg/guide/roblox/hydration#instance-selectors-flux-find)
	]]
	Descendant = makeSelector(function(i: Instance, n: string): Instance?
		return i:FindFirstChild(n, true)
	end) :: QuerySelector,
	--[[
	Selects the target's [`Instance.Parent`](https://create.roblox.com/docs/reference/engine/classes/Instance#Parent)
	and applies the property table to it (`Find.Parent() { ... }`).

	[Open Documentation](https://flux.kohl.gg/guide/roblox/hydration#instance-selectors-flux-find)
	]]
	Parent = makeSelector(function(i: Instance): Instance?
		return i.Parent
	end) :: ParentSelector,
	--[[
	Walks a `.`-separated child path from the target (`Parent` or `^` climbs to `Instance.Parent`) and applies the
	property table to the final [`Instance`](https://create.roblox.com/docs/reference/engine/classes/Instance).

	[Open Documentation](https://flux.kohl.gg/guide/roblox/hydration#instance-selectors-flux-find)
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

--- @ignore
export type Portal = Bind.Portal
--- @ignore
export type DefaultProp<T> = Type.DefaultProp<T>

--[[
`T` with every property optional.

[Open Documentation](https://flux.kohl.gg/guide/concepts/components#strict-types)
]]
export type Partial<T> = Type.Partial<T>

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
				error(`Flux.own expected table at argument #{i}, got {compatTypeof(part)}`, 2)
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
	setTagCount(inst, tag, true, true)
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
		const function sync(nextOn: boolean, apply: boolean)
			const target = instRef[1]
			if target == nil then
				return
			end
			if not disposed and nextOn ~= active then
				active = nextOn
				setTagCount(target, tag, nextOn, apply)
			elseif not disposed and apply and not nextOn then
				stripTag(target, tag)
			end
		end
		sync(not not node:peek(), true)
		const eff = isolate(effect, function()
			sync(not not get(node), true)
		end)
		clean[#clean + 1] = eff
		if modelNode ~= nil then
			const initial = inst:HasTag(tag)
			if initial then
				sync(true, false)
			end
			modelNode:set(initial)
			disconnect = Bind.bindDestroy(
				modelNode,
				onTagChanged(inst, tag, function(h)
					sync(h, false)
					modelNode:set(h)
				end)
			)
			clean[#clean + 1] = disconnect
		end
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
	elseif val then
		holdStaticTag(inst, tag, clean, true)
	else
		stripTag(inst, tag)
	end
end
const function bindTag(inst: Instance, val: any, clean: { any }, seenTags: { [string]: boolean }?)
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
	elseif type(val) == "function" then
		val = isolate(newNode, val)
		clean[#clean + 1] = val
	end
	if isNode(val) then
		const node = val :: Graph.Node<any>
		const instRef: { Instance? } = setmetatable({ inst }, WEAK_V) :: any
		local curSet: { [string]: boolean }, disposed = {}, false
		const function diffTags(nextSet: { [string]: boolean }, apply: boolean)
			const target = instRef[1]
			if target == nil then
				curSet = nextSet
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
			end
			const nextSet: { [string]: boolean } = {}
			if type(newTag) == "table" then
				for _, t in newTag do
					if type(t) == "string" then
						nextSet[t] = true
					end
				end
			elseif type(newTag) == "string" then
				nextSet[newTag] = true
			end
			diffTags(nextSet, true)
		end
		update(node:peek())
		clean[#clean + 1] = isolate(effect, function()
			update(get(node))
		end)
		clean[#clean + 1] = function()
			if not disposed then
				disposed = true
				diffTags({}, false)
			end
		end
	elseif type(val) == "table" then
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
				bindTag(inst, v, clean, seenTags)
			end
		end
	end
end

-- Directives ----------------------------------------------------------------------------------------------------------

--- @ignore
type TagValue = Type.PropValue<boolean?>
--- @ignore
type ChangedListener = (value: any) -> ()
--- @ignore
type TagChangedListener = (present: boolean) -> ()
--- @ignore
type AttrFn =
	((instance: Instance, name: string) -> Graph.Node<any>)
	& (<V>(name: string, value: V) -> Type.Directive)
	& ((attrs: { [string]: any } | { read [string]: any } | {}) -> Type.Directive)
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
type TagFn =
	((instance: Instance, tag: string) -> Graph.Node<boolean>)
	& ((name: string, value: TagValue) -> Type.Directive)
	& ((
		tags: string
			| Graph.Node<string | { read [number]: string } | nil>
			| (() -> string | { read [number]: string } | nil)
	) -> Type.Directive)
	& (<T>(tags: T & CheckMap<T, TagValue, string>) -> Type.Directive)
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
		__call: ((self: any, property: string, listener: ChangedListener) -> Type.Directive)
			& (<T>(self: any, listeners: T & CheckMap<T, ((never) -> ())?, never>) -> Type.Directive),
	}
>
--- @ignore
type RefFn = (
	target: { read get: (never) -> Instance?, read set: (never, never, boolean?) -> unknown }
		| ((instance: any) -> ())
		| ((instance: any) -> Clean.Cleanable?)
) -> Type.Directive
--- @ignore
type CleanFn = (...Clean.Cleanable?) -> Type.Directive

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
const changed: Changed = table.freeze(setmetatable(
	{
		--[[
	Connects `GetAttributeChangedSignal(name)` listeners inside a `Flux.new` or `Flux.edit` table. Accepts
	`(name, listener)` or `{ Name = listener }`.

	[Open Documentation](https://flux.kohl.gg/guide/roblox/creation)
	]]
		attr = changedAttr :: ChangedMapFn,
		--[[
	Connects `CollectionService` tag change listeners inside a `Flux.new` or `Flux.edit` table. Listeners receive
	`present: boolean`. Accepts `(tag, listener)` or `{ Tag = listener }`.

	[Open Documentation](https://flux.kohl.gg/guide/roblox/creation)
	]]
		tag = changedTag :: TagChangedMapFn,
	},
	table.freeze({
		__call = function(_: any, a: any, b: any): any
			return changedProp(a, b)
		end,
	})
)) :: any

const function ref(target: any): any
	if type(target) ~= "function" and not isNode(target) then
		error(`Flux.ref expects a writable state node or callback, got {compatTypeof(target)}`, 2)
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
	className: string?,
}
--- @ignore
type ConstructorMap = { [any]: (properties: Type.Map<any>) -> Instance }
--- @ignore
type MergeProps = <A, B, C, D>(a: A & {}, b: (B & {})?, c: (C & {})?, d: (D & {})?) -> Type.MergeTables<A, B, C, D>
--- @ignore
type Split = <T, G1, G2, G3>(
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
>)
--- @ignore
type SplitOwn = <T, G>(props: T, schema: G) -> (Type.Pick<T, G>, Type.Omit<T, G>)
--- @ignore
type TakeChildren = <T>(props: T, orderFrom: number?) -> (Type.Children, Type.CloneProps<T>)
--- @ignore
type Prop = (() -> any) & (<T>(default: T) -> Type.DefaultProp<T>)
--- @ignore
type Own =
	(<A>(a: A & {}) -> A)
	& (<A, B, C, D>(a: A & {}, b: B & {}, c: (C & {})?, d: (D & {})?) -> Type.MergeOwn<A, B, C, D>)

const pooledState: EditState = { parent = nil, clean = {} }
local stateInUse, freeClean: { any }? = false, {}
const classSignalKeys: { [string]: { [string]: boolean } } = {}

const function applyVal(
	inst: Instance,
	name: any,
	val: any,
	isAttr: boolean,
	seen: any,
	clean: { any },
	isNew: boolean?
)
	if seen then
		if seen[name] then
			return
		end
		seen[name] = true
	end
	if type(val) == "function" then
		clean[#clean + 1] = bindToFn(val, inst, name, isAttr, isNew)
	elseif isModel(val) then
		const node = val[2]
		clean[#clean + 1] = bindTo(node, inst, name, isAttr)
		const _, disc = bindFrom(node, inst, name, isAttr)
		clean[#clean + 1] = disc
		attachToBinding(inst, name, isAttr, disc)
	elseif isNode(val) then
		clean[#clean + 1] = bindTo(val, inst, name, isAttr, isNew)
	else
		if not isNew then
			releaseBinding(inst, name, isAttr)
		end
		const sa, s1, s2, s3, s4, s5, s6 = suspend()
		if isAttr then
			setAttribute(inst, name, val)
		else
			(inst :: any)[name] = val
		end
		restore(sa, s1, s2, s3, s4, s5, s6)
	end
	if not isAttr and name == "LayoutOrder" then
		Bind.pinOrder(inst)
	end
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
	elseif not isAttr and not isTag and kindOf((inst :: any)[name]) == "RBXScriptSignal" then
		error(`{lbl} is an event, not a property: connect \`{name}\` as a top-level key`, 0)
	end
	const bound = bindContext(val)
	clean[#clean + 1] = if isTag then onTagChanged(inst, name, bound) else onChanged(inst, name, isAttr, bound)
end
const function isSignalKey(inst: Instance, rawInst: any, prop: string, state: EditState): boolean
	if IS_ROBLOX then
		const cls = state.className or inst.ClassName
		state.className = cls
		const known = classSignalKeys[cls] or {}
		classSignalKeys[cls] = known
		local hit = known[prop]
		if hit == nil then
			hit = kindOf(rawInst[prop]) == "RBXScriptSignal"
			known[prop] = hit
		end
		return hit
	end
	const s = rawInst[prop]
	return s ~= nil and (type(s) == "table" or type(s) == "userdata") and kindOf(s) == "RBXScriptSignal"
end
const function disposeCleanList(clean: { any })
	for i = 1, #clean do
		dispose(clean[i])
	end
	table.clear(clean)
end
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
	local isSusp, sa, s3, s1: any, s2: any, s4: any, s5: any, s6: any = false, false, false, nil, nil, nil, nil, nil
	const function resumeIfSuspended()
		if isSusp then
			isSusp = false
			restore(sa, s1, s2, s3, s4, s5, s6)
		end
	end
	for key, val in props do
		const pt = type(key)
		if pt == "number" and isFiniteInt(key) then
			const isInst = kindOf(val) == "Instance"
			const isTbl = not isInst and type(val) == "table" and not isModel(val)
			if isTbl and rawget(val, 1) == DIRECTIVE_SYMBOL then
				const kind = val[2]
				if kind == DIR_CLEAN then
					if val[3] ~= nil then
						clean[#clean + 1] = val[3]
					end
				elseif kind == DIR_CHANGED or kind == DIR_CHANGED_MAP then
					changedKeys = push(changedKeys, key)
				elseif kind == DIR_REF then
					refKeys = push(refKeys, key)
				else
					dirKeys = push(dirKeys, key)
				end
			elseif isInst or isTbl or type(val) == "function" then
				childKeys = push(childKeys, key)
				if isTbl and rawget(val, 1) ~= FIND_SYMBOL and not Bind.isPortal(val) and not isNode(val) then
					nestedKeys = push(nestedKeys, key)
				end
			end
			continue
		elseif pt == "string" and key == "Parent" then
			continue
		end
		const vt = type(val)
		if vt ~= "function" and (vt ~= "table" or (not isNode(val) and not isModel(val))) then
			if seenProps == nil or not seenProps[key] then
				if seenProps then
					seenProps[key] = true
				end
				if not isNew then
					releaseBinding(inst, key, false)
				end
				if not isSusp then
					sa, s1, s2, s3, s4, s5, s6 = suspend()
					isSusp = true
				end
				rawInst[key] = val
				if key == "LayoutOrder" then
					Bind.pinOrder(inst)
				end
			end
			continue
		end
		resumeIfSuspended()
		if vt == "function" and isSignalKey(inst, rawInst, key, state) then
			const sg = signals or {}
			signals = sg
			sg[#sg + 1], sg[#sg + 2] = rawInst[key], val
			continue
		end
		applyVal(inst, key, val, false, seenProps, clean, isNew)
	end
	resumeIfSuspended()
	if dirKeys then
		if #dirKeys > 1 then
			table.sort(dirKeys)
		end
		for i = #dirKeys, 1, -1 do
			const d = props[dirKeys[i]]
			const kind = d[2]
			if kind == DIR_ATTR then
				state.seenAttrs = state.seenAttrs or {}
				applyVal(inst, d[3], d[4], true, state.seenAttrs, clean, isNew)
			elseif kind == DIR_ATTR_MAP then
				state.seenAttrs = state.seenAttrs or {}
				for k, v in d[3] do
					if k == "" then
						error("Flux.attr attribute name cannot be empty", 0)
					end
					applyVal(inst, k, v, true, state.seenAttrs, clean, isNew)
				end
			elseif kind == DIR_TAG_NAMED then
				state.seenTags = state.seenTags or {}
				bindNamedTag(inst, d[3], d[4], clean, state.seenTags)
			elseif kind == DIR_TAG then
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
		table.sort(childKeys)
		if nestedKeys then
			nestedPlans = collectNestedPlans(inst, props, state, nestedKeys, seen, collectProps)
		end
	elseif signals == nil and changedKeys == nil and refKeys == nil then
		return nil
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
		const nested, orderBase = plan.nested, takenOrderFrom[props]
		for _, key in plan.keys do
			const child: any = props[key]
			if kindOf(child) == "Instance" then
				Bind.placeChildOrder(inst, child)
				child.Parent = inst
			elseif type(child) == "function" then
				state.actions = push(state.actions, child)
			elseif isNode(child) then
				clean[#clean + 1] = Bind.children(child, inst, if orderBase ~= nil then orderBase + key else nil)
			elseif Bind.isPortal(child) then
				clean[#clean + 1] = Bind.mountPortal(child)
			elseif rawget(child, 1) == FIND_SYMBOL then
				resolveFind(child, inst, editInstance)
			elseif nested then
				applyChildren(inst, nested[key], state)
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
	const usingPool = not stateInUse
	const state: EditState = if usingPool
		then pooledState
		else { parent = nil, clean = clean, isNew = isNew, className = cls } :: EditState
	if usingPool then
		stateInUse = true
		state.parent, state.seenProps, state.seenAttrs, state.seenTags, state.clean, state.actions, state.refs, state.isNew, state.className =
			nil, nil, nil, nil, clean, nil, nil, isNew, cls
	end
	const plan = collectProps(inst, props, state)
	if defaults ~= nil and type(props) == "table" then
		const seen = state.seenProps or props
		const rawInst: any, hasFF, hasF = inst, seen.FontFace ~= nil, seen.Font ~= nil
		const sa, s1, s2, s3, s4, s5, s6 = suspend()
		for k, v in defaults do
			if seen[k] == nil and not (k == "Font" and hasFF) and not (k == "FontFace" and hasF) then
				rawInst[k] = v
			end
		end
		restore(sa, s1, s2, s3, s4, s5, s6)
	end
	applyChildren(inst, plan, state)
	const refs, parent, actions = state.refs, state.parent, state.actions
	if usingPool then
		table.clear(state)
		stateInUse = false
	end
	if refs then
		for _, r in refs do
			if type(r) == "function" then
				const rc = untrack(r :: (Instance) -> any, inst)
				if rc ~= nil then
					clean[#clean + 1] = rc
				end
			elseif isNode(r) then
				r:set(inst)
			end
		end
	end
	const parentIsFn, hasActions = type(parent) == "function", actions ~= nil and #actions > 0
	const parentIsDyn = parentIsFn or isNode(parent)
	local cleaned = false
	if parentIsDyn or clean[1] ~= nil or hasActions then
		const function cleanAll()
			if not cleaned then
				cleaned = true
				disposeCleanList(clean)
			end
		end
		clean[#clean + 1] = inst.Destroying:Once(cleanAll)
		if getOwner() then
			cleanup(cleanAll)
		end
	end
	if parent ~= nil then
		if parentIsDyn then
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
			isolate(setProperty, inst, "Parent", parent)
		end
	end
	if hasActions and actions ~= nil and not cleaned then
		for _, action in actions do
			clean[#clean + 1] = task.defer(bindContext(action), inst)
		end
	end
end
const function runProtectedEdit(
	inst: Instance,
	props: Type.Map<any>,
	defaults: any,
	isNew: boolean,
	cls: string?
): Instance
	const clean, prevPool = freeClean or {}, stateInUse
	freeClean = nil
	const gNode, gOwner, gSet, gCtx, gEval, gChildren = snapshot()
	const ok, err = (pcall :: (...any) -> (boolean, any))(runEdit, inst, props, clean, defaults, isNew, cls)
	if not ok then
		if not prevPool then
			table.clear(pooledState)
		end
		stateInUse = prevPool
		restore(true, gNode, gOwner, gSet, gCtx, gEval, gChildren)
		disposeCleanList(clean)
		if isNew then
			inst:Destroy()
		end
		error(err, 0)
	end
	if clean[1] == nil then
		freeClean = clean
	end
	return inst
end
function editInstance(instance: Instance, properties: Type.Map<any>, defaults: { [string]: unknown }?): Instance
	Compat.requireRoblox("Flux.edit")
	return runProtectedEdit(instance, properties, defaults, false, nil)
end
const function construct(className: string, properties: any): Instance
	Compat.requireRoblox("Flux.new")
	const inst = runProtectedEdit(
		Compat.Instance.new(className),
		properties,
		if Flags.defaults then Defaults[className] else nil,
		true,
		className
	)
	if getOwner() then
		cleanup(inst)
	end
	return inst
end

const Constructors: ConstructorMap = setmetatable({} :: ConstructorMap, {
	__index = function(self: ConstructorMap, class: string)
		if type(class) ~= "string" then
			error(`String expected, got {typeof(class)}`, 3)
		end
		self[class] = function(props: Type.Map<any>): Instance
			return construct(class, props)
		end
		return self[class]
	end,
})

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
const function mount(fn: () -> unknown, target: Graph.Reactive<Instance?>?): () -> ()
	if type(fn) ~= "function" then
		error(`Flux.mount expects a function, got {compatTypeof(fn)}`, 2)
	elseif target ~= nil and kindOf(target) ~= "Instance" and not gi.isDynamic(target) then
		error(`Flux.mount expects an Instance target, reactive target, or nil, got {compatTypeof(target)}`, 2)
	end
	const root = Graph.scope(function()
		const result = fn()
		if target ~= nil then
			Bind.mountPortal(Bind.portal(target, result :: any))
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
	const function unmount()
		if not done then
			done = true
			dropTarget()
			root:Destroy()
		end
	end
	root:onDestroy(dropTarget)
	if target ~= nil and kindOf(target) == "Instance" then
		targetConn = (target :: Instance).Destroying:Once(unmount)
	end
	return unmount
end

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
	new = function<T>(className: T | keyof<Type.Creatable>)
		return Constructors[className] :: (Type.Properties<Type.Resolve<T>>) -> Type.Resolve<T>
	end,
	--- @ignore
	_internal = table.freeze({ construct = construct, edit = editInstance }),
	--[[
	Sets or binds [`Instance`](https://create.roblox.com/docs/reference/engine/classes/Instance) attributes inside a
	`Flux.new` or `Flux.edit` table (`Flux.attr(name, value)` or `Flux.attr({ Name = value })`, supporting static
	values, reactive nodes, getters, and `Flux.model`), or creates a reactive `Node<any>` mirroring an existing
	instance's attribute (`Flux.attr(instance, name)`).

	[Open Documentation](https://flux.kohl.gg/guide/roblox/creation)
	]]
	attr = attr :: AttrFn,
	--[[
	Applies or binds [`CollectionService`](https://create.roblox.com/docs/reference/engine/classes/CollectionService)
	tags inside a `Flux.new` or `Flux.edit` table (`Flux.tag("Name")`, `Flux.tag("Name", condOrModel)`,
	`Flux.tag(nodeOrFn)`, or `Flux.tag({ "Static", Active = cond })`), or creates a reactive `Node<boolean>` mirroring
	an existing instance's tag (`Flux.tag(instance, tag)`).

	[Open Documentation](https://flux.kohl.gg/guide/roblox/creation)
	]]
	tag = tag :: TagFn,
	--[[
	Connects `GetPropertyChangedSignal` listeners inside a `Flux.new` or `Flux.edit` table (`Flux.changed(prop, fn)` or
	`Flux.changed({ Prop = fn })`). Use `Flux.changed.attr` for attribute changes and `Flux.changed.tag` for tag
	changes.

	[Open Documentation](https://flux.kohl.gg/guide/roblox/creation)
	]]
	changed = changed,
	--[[
	Captures the constructed or edited [`Instance`](https://create.roblox.com/docs/reference/engine/classes/Instance)
	synchronously after children and listeners are wired and before `Parent` is set. Accepts a writable state node
	(`Flux.signal(nil :: Frame?)`) or a callback `(instance) -> Cleanable?`.

	[Open Documentation](https://flux.kohl.gg/guide/roblox/creation)
	]]
	ref = ref :: RefFn,
	--[[
	Registers one or more [`Cleanable`](https://flux.kohl.gg/guide/concepts/effects#cleanup-with-flux-cleanup) values
	inside a `Flux.new` or `Flux.edit` table to be disposed when the instance is destroyed or its owning scope tears
	down.

	[Open Documentation](https://flux.kohl.gg/guide/roblox/creation)
	]]
	clean = cleanDir :: CleanFn,
	--[[
	Runs `fn` inside a new root [scope](https://flux.kohl.gg/guide/concepts/scopes), mounts the returned UI into
	`target` (or mounts returned portals when `target` is omitted), and returns an idempotent `unmount` function. Never
	destroys `target`.

	[Open Documentation](https://flux.kohl.gg/guide/roblox/creation#mounting-a-root-flux-mount)
	]]
	mount = mount,
	portal = Bind.portal,
	Flags = Flags,
	--[[
	Mutable table of per-class default properties applied by
	[`Flux.new`](https://flux.kohl.gg/guide/roblox/creation#the-flux-new-function).

	[Open Documentation](https://flux.kohl.gg/guide/roblox/defaults)
	]]
	Defaults = Defaults,
	Find = Find,
	--[[
	Partitions `props` into one table per `keys` group plus a final table holding every remaining key, leaving `props`
	untouched. Pass a `Flux.prop()` / `Flux.own()` schema or an annotated key-literal array (`{ "label" | "onClick" }`)
	to preserve exact `Pick` and `Omit` types on a single group.

	```luau
	const OWN = {
		label = Flux.prop() :: Flux.Reactive<string>,
		onClick = Flux.prop() :: ((...any) -> ())?,
	}
	const own, rest = Flux.split(props, OWN)
	```

	[Open Documentation](https://flux.kohl.gg/guide/concepts/components#splitting-props-with-flux-split)
	]]
	split = split :: Split,
	--[[
	Partitions `props` into `(own, rest)` for a single `Flux.own` schema. Supports optional `props` and
	`Flux.prop(default)` defaults.

	[Open Documentation](https://flux.kohl.gg/guide/concepts/components#splitting-props-with-flux-split)
	]]
	splitOwn = split :: SplitOwn,
	--[[
	Extracts integer-keyed children into a sorted dense array and returns `(children, rest)` without mutating `props`,
	keeping non-`GuiObject` instances such as layouts and padding in `rest`. Guards against cyclic child tables to
	prevent stack overflow. When `orderFrom` is provided, sets `LayoutOrder = orderFrom + index` on extracted
	`GuiObject`s whose `LayoutOrder` is still `0`.

	[Open Documentation](https://flux.kohl.gg/guide/concepts/components#accepting-children)
	]]
	takeChildren = takeChildren :: TakeChildren,
	--[[
	Marks a key in a component prop schema for `Flux.split`. Cast a bare call to declare the type
	(`Flux.prop() :: Flux.Reactive<string>`), or pass `default` (`Flux.prop(16)`) to fill missing or `nil` values
	automatically.

	[Open Documentation](https://flux.kohl.gg/guide/concepts/components#splitting-props-with-flux-split)
	]]
	prop = prop :: Prop,
	--[[
	Merges one or more component prop schemas into a single frozen schema table for `Flux.Props` and `Flux.split`.

	[Open Documentation](https://flux.kohl.gg/guide/concepts/components#splitting-props-with-flux-split)
	]]
	own = own :: Own,
	--[[
	Returns a frozen shallow snapshot merging 1 to 4 prop tables left-to-right so the rightmost non-`nil` value wins per
	key. Nest `{ base, rest }` arrays or chain `Flux.edit` to combine children and directives instead.

	[Open Documentation](https://flux.kohl.gg/guide/concepts/components#merging-props-with-flux-merge)
	]]
	merge = merge :: MergeProps,
})
