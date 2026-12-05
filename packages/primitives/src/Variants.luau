--!strict
--!optimize 2
--[[
Variant style resolver in the style of `cva`: combines a base style, per-axis variant styles (`variant`, `size`, ...),
compound rules matching multiple axes, and defaults into frozen style tables or reactive style nodes.

```luau
local style = button:node(props) -- a computed that follows reactive props
```

[Open Documentation](https://flux.kohl.gg/guide/packages/primitives)
]]

const Flux = require("./Flux")

--[[
Plain key-value style token map merged and frozen by `Variants`.

[Open Documentation](https://flux.kohl.gg/api/Variants#style)
]]
export type Style = { [string]: any }

--[[
Compound rule matching axis values (a single string or list of strings per axis key) plus a `style` map to merge when
all listed axes match.

[Open Documentation](https://flux.kohl.gg/api/Variants#compound)
]]
export type Compound = { [string]: any }

--[[
Variant table schema passed to `Variants.new` and `VariantTable:extend`.
`S` sets the base style shape returned by resolution, and `A` captures the axis map for typed selections.

[Open Documentation](https://flux.kohl.gg/api/Variants#definition)
]]
export type Definition<S = Style, A = { [string]: { [string]: Style } }> = {
	-- Base style applied before variant axes and compounds.
	base: S?,
	-- Map of axis names to maps of variant option names to style overrides.
	variants: A?,
	-- Extra styles applied when all specified axis conditions match.
	compound: { Compound }?,
	-- Default option name used when a selection omits an axis or reads `nil`.
	defaults: { [string]: string }?,
	-- Axis merge precedence from lowest to highest; unlisted axes follow in alphabetical order.
	order: { string }?,
}

--- @ignore
type GraphNode = Flux.Node<unknown>

--[[
Luau type function that maps an axes table `A` to a selection table with optional reactive values (`T | Flux.Node<T> | () -> T`)
for each axis.

[Open Documentation](https://flux.kohl.gg/api/Variants#selection)
]]
export type function Selection(axes: type): type
	const emptyMt = types.newtable()
	const peekKey = types.singleton("peek")
	const getKey = types.singleton("get")

	const function reactiveOptional(valueType: type): type
		const nodeTable = if valueType:is("any") then GraphNode else types.newtable()
		if not valueType:is("any") then
			const getterFn = types.newfunction({ head = { types.unknown } }, { head = { valueType } })
			nodeTable:setreadproperty(peekKey, getterFn)
			nodeTable:setreadproperty(getKey, getterFn)
			nodeTable:setmetatable(emptyMt)
		end
		const fn = types.newfunction({}, { head = { valueType } })
		return types.unionof(valueType, nodeTable, fn, types.singleton(nil))
	end

	const function uniqueUnion(list: { type }): type
		const unique: { type } = {}
		for _, item in list do
			if not table.find(unique, item) then
				table.insert(unique, item)
			end
		end
		return if #unique == 1 then unique[1] else types.unionof(table.unpack(unique))
	end

	const function fallbackTable(): type
		const wide = types.newtable()
		wide:setindexer(types.string, types.any)
		return wide
	end

	const function extractKeys(axisTable: type?): type
		if axisTable == nil or not axisTable:is("table") then
			return types.any
		end
		const keys: { type } = {}
		for key in axisTable:properties() do
			table.insert(keys, key)
		end
		if #keys == 0 then
			return types.string
		end
		return uniqueUnion(keys)
	end

	if not axes:is("table") then
		return fallbackTable()
	end
	const result = types.newtable()
	local count = 0
	for axis, prop in axes:properties() do
		count += 1
		result:setreadproperty(axis, reactiveOptional(extractKeys(prop.read or prop.write)))
	end
	if count == 0 then
		return fallbackTable()
	end
	return result
end

--[[
Callable variant resolver handle returned by `Variants.new`.

[Open Documentation](https://flux.kohl.gg/api/Variants#variants-1)
]]
export type Variants<S = Style, Sel = any> = setmetatable<{
	--[[
		Definition backing this variant table.

		[Open Documentation](https://flux.kohl.gg/api/Variants#variants-1)
		]]
	read definition: Definition<S, any>,
	--[[
		All axis names in merge precedence order.

		[Open Documentation](https://flux.kohl.gg/api/Variants#variants-1)
		]]
	read axes: { string },
	--[[
		Returns the sorted option keys defined for `axis`.

		[Open Documentation](https://flux.kohl.gg/api/Variants#options)
		]]
	read options: (self: unknown, axis: string) -> { string },
	--[[
		Resolves and freezes the merged style for `selection`, falling back to `definition.defaults` for omitted axes.

		[Open Documentation](https://flux.kohl.gg/api/Variants#resolve)
		]]
	read resolve: (self: unknown, selection: Sel?) -> S,
	--[[
		Returns a `Flux.Node<S>` computed that re-resolves `selection` reactively and deduplicates equal style tables.

		[Open Documentation](https://flux.kohl.gg/api/Variants#node)
		]]
	read node: (self: unknown, selection: Sel?) -> Flux.Node<S>,
	--[[
		Creates a new `Variants` table merging `definition`'s base, variants, compounds, defaults, and axis order onto this table.

		[Open Documentation](https://flux.kohl.gg/api/Variants#extend)
		]]
	read extend: (self: unknown, definition: Definition<Style, any>) -> Variants<S>,
}, { read __call: (self: unknown, selection: Sel?) -> S }>

--- @ignore
type Table = Variants<Style>
--- @ignore
type Picked = { [string]: any }
--- @ignore
type CacheState = {
	single: Style?,
	hot: { [any]: any },
	warm: { [any]: any },
	hotCount: number,
	axisCount: number,
	a1: string?,
	a2: string?,
	a3: string?,
	a4: string?,
	d1: string?,
	d2: string?,
	d3: string?,
	d4: string?,
}

const MAX_CACHE_ENTRIES = 128
const EMPTY_DEFAULTS: { [string]: string } = table.freeze({} :: { [string]: string })
const EMPTY_VARIANTS: { [string]: { [string]: Style } } = table.freeze({} :: { [string]: { [string]: Style } })
const NIL_KEY: any = table.freeze({})
const CACHE_SLOT = 1

const caches: { [Table]: CacheState } = setmetatable({}, { __mode = "k" }) :: any

--[[
Metatable implementing `Variants` methods and callable resolution.

[Open Documentation](https://flux.kohl.gg/api/Variants#varianttable)
]]
const VariantTable = {}
VariantTable.__index = VariantTable

const function buildCacheState(definition: Definition, axes: { string }): CacheState
	const defaults = definition.defaults or EMPTY_DEFAULTS
	const axisCount = #axes
	const a1 = axes[1]
	const a2 = axes[2]
	const a3 = axes[3]
	const a4 = axes[4]
	return {
		single = nil :: Style?,
		hot = {},
		warm = {},
		hotCount = 0,
		axisCount = axisCount,
		a1 = a1,
		a2 = a2,
		a3 = a3,
		a4 = a4,
		d1 = if a1 ~= nil then defaults[a1] else nil,
		d2 = if a2 ~= nil then defaults[a2] else nil,
		d3 = if a3 ~= nil then defaults[a3] else nil,
		d4 = if a4 ~= nil then defaults[a4] else nil,
	}
end

const function cacheFor(tableSelf: Table): CacheState
	const inline = rawget(tableSelf :: any, CACHE_SLOT)
	if inline ~= nil then
		return inline
	end
	const state = caches[tableSelf]
	if state == nil then
		const created = buildCacheState(tableSelf.definition, tableSelf.axes)
		caches[tableSelf] = created
		return created
	end
	return state
end

const function cacheKey(value: any): any
	return if value == nil then NIL_KEY else value
end

const function lookupFixed(root: { [any]: any }, axisCount: number, v1: any, v2: any, v3: any, v4: any): Style?
	local node: any = root[cacheKey(v1)]
	if node == nil or axisCount == 1 then
		return node
	end
	node = node[cacheKey(v2)]
	if node == nil or axisCount == 2 then
		return node
	end
	node = node[cacheKey(v3)]
	if node == nil or axisCount == 3 then
		return node
	end
	return node[cacheKey(v4)]
end

const function insertFixed(root: { [any]: any }, axisCount: number, v1: any, v2: any, v3: any, v4: any, value: Style)
	const k1 = cacheKey(v1)
	if axisCount == 1 then
		root[k1] = value
		return
	end
	local node: { [any]: any } = root[k1]
	if node == nil then
		node = {}
		root[k1] = node
	end
	const k2 = cacheKey(v2)
	if axisCount == 2 then
		node[k2] = value
		return
	end
	local nextNode: { [any]: any } = node[k2]
	if nextNode == nil then
		nextNode = {}
		node[k2] = nextNode
	end
	const k3 = cacheKey(v3)
	if axisCount == 3 then
		nextNode[k3] = value
		return
	end
	local leafNode: { [any]: any } = nextNode[k3]
	if leafNode == nil then
		leafNode = {}
		nextNode[k3] = leafNode
	end
	leafNode[cacheKey(v4)] = value
end

const function lookupTrie(root: { [any]: any }, keys: { any }, axisCount: number): Style?
	local node: any = root
	for i = 1, axisCount do
		node = node[keys[i]]
		if node == nil then
			return nil
		end
	end
	return node :: Style
end

const function insertTrie(root: { [any]: any }, keys: { any }, axisCount: number, value: Style)
	local node: { [any]: any } = root
	for i = 1, axisCount - 1 do
		const key = keys[i]
		local child = node[key]
		if child == nil then
			child = {}
			node[key] = child
		end
		node = child
	end
	node[keys[axisCount]] = value
end

const function merge(into: Style, from: Style?): Style
	if from then
		for key, value in from do
			into[key] = value
		end
	end
	return into
end

const function sortedKeys(map: { [string]: any }?): { string }
	const keys = {}
	if map then
		for key in map do
			table.insert(keys, key)
		end
	end
	table.sort(keys)
	return keys
end

const function axesOf(definition: Definition): { string }
	const axes = {}
	const seen = {}
	for _, axis in definition.order or {} do
		if not seen[axis] then
			seen[axis] = true
			table.insert(axes, axis)
		end
	end
	for _, axis in sortedKeys(definition.variants) do
		if not seen[axis] then
			seen[axis] = true
			table.insert(axes, axis)
		end
	end
	return axes
end

const function matches(expected: any, actual: any): boolean
	if type(expected) == "table" then
		return table.find(expected, actual) ~= nil
	end
	return expected == actual
end

--[[
Returns the sorted list of variant option names defined for `axis` (or an empty table if `axis` has no entries).

[Open Documentation](https://flux.kohl.gg/api/Variants#options)
]]
function VariantTable.options(self: Table, axis: string): { string }
	const variants = self.definition.variants
	return sortedKeys(if variants then variants[axis] else nil)
end

const function readAxisValue(selection: Picked?, axis: string, defaults: { [string]: string }): any
	const value: any = if selection then Flux.read(selection[axis]) else nil
	if value == nil then
		return defaults[axis]
	end
	return value
end

const function applyCompounds(style: Style, compounds: { Compound }?, chosen: { [string]: any })
	if compounds == nil then
		return
	end
	for _, compound in compounds do
		local applies = true
		for axis, expected in compound do
			if axis ~= "style" and not matches(expected, chosen[axis]) then
				applies = false
				break
			end
		end
		if applies then
			merge(style, compound.style)
		end
	end
end

const function freezeStyle(style: Style): Style
	if not table.isfrozen(style) then
		table.freeze(style)
	end
	return style
end

const function rotateIfFull(cache: CacheState)
	if cache.hotCount >= MAX_CACHE_ENTRIES then
		cache.warm = cache.hot
		cache.hot = {}
		cache.hotCount = 0
	end
end

@native
const function readFixedAxis(selection: Picked, axis: string, fallback: any): any
	const raw = selection[axis]
	if raw == nil then
		return fallback
	elseif type(raw) == "string" then
		return raw
	end
	const readVal: any = Flux.read(raw :: any)
	return if readVal == nil then fallback else readVal
end

@native
const function lookupHot(hot: { [any]: any }, axisCount: number, v1: any, v2: any, v3: any, v4: any): Style?
	local node: any = hot[if v1 == nil then NIL_KEY else v1]
	if node == nil or axisCount == 1 then
		return node
	end
	node = node[if v2 == nil then NIL_KEY else v2]
	if node == nil or axisCount == 2 then
		return node
	end
	node = node[if v3 == nil then NIL_KEY else v3]
	if node == nil or axisCount == 3 then
		return node
	end
	return node[if v4 == nil then NIL_KEY else v4]
end

--[[
Resolves and caches the frozen merged style for `selection`, applying `defaults` for omitted/`nil` axes and matching
`compound` entries. Errors if an axis resolves to an unknown non-`nil` option.

[Open Documentation](https://flux.kohl.gg/api/Variants#resolve)
]]
@native
function VariantTable.resolve(self: Table, selection: Picked?): Style
	const cache: CacheState = rawget(self :: any, CACHE_SLOT) or cacheFor(self)
	const axisCount = cache.axisCount

	if axisCount == 0 then
		const single = cache.single
		if single ~= nil then
			return single
		end
		const definition = self.definition
		const style = merge({}, definition.base)
		applyCompounds(style, definition.compound, EMPTY_DEFAULTS)
		const frozen = freezeStyle(style)
		cache.single = frozen
		return frozen
	end

	if axisCount <= 4 then
		local v1: any = cache.d1
		local v2: any = if axisCount >= 2 then cache.d2 else nil
		local v3: any = if axisCount >= 3 then cache.d3 else nil
		local v4: any = if axisCount == 4 then cache.d4 else nil
		if selection ~= nil then
			v1 = readFixedAxis(selection, cache.a1 :: string, cache.d1)
			if axisCount >= 2 then
				v2 = readFixedAxis(selection, cache.a2 :: string, cache.d2)
			end
			if axisCount >= 3 then
				v3 = readFixedAxis(selection, cache.a3 :: string, cache.d3)
			end
			if axisCount == 4 then
				v4 = readFixedAxis(selection, cache.a4 :: string, cache.d4)
			end
		end

		const validKeys = v1 == v1 and v2 == v2 and v3 == v3 and v4 == v4
		if validKeys then
			const hotHit = lookupHot(cache.hot, axisCount, v1, v2, v3, v4)
			if hotHit ~= nil then
				return hotHit
			end
			const warmHit = lookupFixed(cache.warm, axisCount, v1, v2, v3, v4)
			if warmHit ~= nil then
				rotateIfFull(cache)
				insertFixed(cache.hot, axisCount, v1, v2, v3, v4, warmHit)
				cache.hotCount += 1
				return warmHit
			end
		end

		const definition = self.definition
		const axes = self.axes
		const variants = definition.variants or EMPTY_VARIANTS
		const compounds = definition.compound
		const hasCompounds = compounds ~= nil and #compounds > 0
		const style = merge({}, definition.base)
		const chosen: { [string]: any }? = if hasCompounds then {} else nil
		const vals1, vals2, vals3, vals4 = v1, v2, v3, v4
		for i = 1, axisCount do
			const axis = axes[i]
			const value: any = if i == 1 then vals1 elseif i == 2 then vals2 elseif i == 3 then vals3 else vals4
			if chosen ~= nil then
				chosen[axis] = value
			end
			if value ~= nil then
				const styles: { [string]: Style }? = variants[axis]
				const found: Style? = if styles then (styles :: { [any]: Style })[value] else nil
				if found == nil then
					error(`unknown {axis} "{tostring(value)}"`, 2)
				end
				merge(style, found)
			end
		end
		if chosen ~= nil then
			applyCompounds(style, compounds, chosen)
		end
		const frozen = freezeStyle(style)
		if validKeys then
			rotateIfFull(cache)
			insertFixed(cache.hot, axisCount, v1, v2, v3, v4, frozen)
			cache.hotCount += 1
		end
		return frozen
	end

	const definition = self.definition
	const axes = self.axes
	const defaults = definition.defaults or EMPTY_DEFAULTS
	const variants = definition.variants or EMPTY_VARIANTS
	const compounds = definition.compound
	const hasCompounds = compounds ~= nil and #compounds > 0
	const values: { any } = table.create(axisCount)
	const keys: { any } = table.create(axisCount)
	local validKeys = true
	for i = 1, axisCount do
		const value = readAxisValue(selection, axes[i], defaults)
		values[i] = value
		if value ~= value then
			validKeys = false
		else
			keys[i] = cacheKey(value)
		end
	end
	if validKeys then
		local cached = lookupTrie(cache.hot, keys, axisCount)
		if cached ~= nil then
			return cached
		end
		cached = lookupTrie(cache.warm, keys, axisCount)
		if cached ~= nil then
			rotateIfFull(cache)
			insertTrie(cache.hot, keys, axisCount, cached)
			cache.hotCount += 1
			return cached
		end
	end

	const style = merge({}, definition.base)
	const chosen: { [string]: any }? = if hasCompounds then {} else nil
	for i = 1, axisCount do
		const axis = axes[i]
		const value = values[i]
		if chosen ~= nil then
			chosen[axis] = value
		end
		if value ~= nil then
			const styles: { [string]: Style }? = variants[axis]
			const found: Style? = if styles then (styles :: { [any]: Style })[value] else nil
			if found == nil then
				error(`unknown {axis} "{tostring(value)}"`, 2)
			end
			merge(style, found)
		end
	end
	if chosen ~= nil then
		applyCompounds(style, compounds, chosen)
	end
	const frozen = freezeStyle(style)
	if validKeys then
		rotateIfFull(cache)
		insertTrie(cache.hot, keys, axisCount, frozen)
		cache.hotCount += 1
	end
	return frozen
end

const function sameStyle(a: Style, b: Style): boolean
	if a == b then
		return true
	end
	local count = 0
	for key, value in a do
		if b[key] ~= value then
			return false
		end
		count += 1
	end
	for _ in b do
		count -= 1
	end
	return count == 0
end

--[[
Creates a reactive `Flux.Node<Style>` computed that resolves `selection` whenever its reactive axis values change,
suppressing downstream updates when shallow-equal styles are produced.

[Open Documentation](https://flux.kohl.gg/api/Variants#node)
]]
function VariantTable.node(self: Table, selection: Picked?): Flux.Node<Style>
	return Flux.computed(function(): Style
		return self:resolve(selection)
	end, sameStyle)
end

--[[
Builds a callable `Variants` table from `definition` with axes pre-sorted in merge order.

[Open Documentation](https://flux.kohl.gg/api/Variants#new)
]]
const function new<S, A>(definition: Definition<S, A>): Variants<S, Selection<A>>
	const axes = axesOf(definition :: any)
	const cache = buildCacheState(definition :: any, axes)
	return setmetatable({ [CACHE_SLOT] = cache, definition = definition, axes = axes }, VariantTable) :: any
end

--[[
Returns a new `Variants` table extending `self` with `definition`. Merges `base`, per-axis option tables, and `defaults`
shallowly, appends `compound` rules, and replaces `order` when specified.

[Open Documentation](https://flux.kohl.gg/api/Variants#extend)
]]
function VariantTable.extend(self: Table, definition: Definition): Table
	const base = self.definition
	const variants: { [string]: { [string]: Style } } = {}
	for axis, styles in base.variants or {} do
		variants[axis] = table.clone(styles)
	end
	for axis, styles in definition.variants or {} do
		const existing: { [string]: Style } = variants[axis] or {}
		for value, style in styles do
			existing[value] = merge(merge({}, existing[value]), style)
		end
		variants[axis] = existing
	end
	const compound = table.clone(base.compound or {})
	for _, entry in definition.compound or {} do
		table.insert(compound, entry)
	end
	return new({
		base = merge(merge({}, base.base), definition.base),
		variants = variants,
		compound = compound,
		defaults = merge(merge({}, base.defaults), definition.defaults),
		order = definition.order or base.order,
	})
end

--[[
Invokes `self:resolve(selection)` so a `Variants` handle can be called directly as a function.

[Open Documentation](https://flux.kohl.gg/api/Variants#variants-1)
]]
VariantTable.__call = VariantTable.resolve

return table.freeze({ new = new })
