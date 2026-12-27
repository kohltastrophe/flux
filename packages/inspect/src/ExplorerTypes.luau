--!strict
--!optimize 2
--[[
Explorer and property panel data contracts and helpers: `ExplorerNode` and `ExplorerAdapter` for trees,
`PropertyInfo` and `PropertyAdapter` for property lists (`InstanceProperties.adapter` builds one over live
instances), sibling filtering/sorting (`arrange`), Studio category ordering (`CATEGORIES`, `group`), multi-selection
property intersection (`merge`), and attribute name validation (`validateAttributeName`).

[Open Documentation](https://flux.kohl.gg/guide/packages/inspect)
]]

const Flux = require("./Flux")
const Internal = require("./Internal")
const ValueTypes = require("./ValueTypes")

--[[
Serializable node describing one item in an explorer tree.

[Open Documentation](https://flux.kohl.gg/api/ExplorerTypes#explorernode)
]]
export type ExplorerNode = {
	--[[
	Stable explorer identifier assigned by the adapter for this node.

	[Open Documentation](https://flux.kohl.gg/api/ExplorerTypes#explorernode)
	]]
	id: string,
	--[[
	Display name shown for the node in the explorer tree.

	[Open Documentation](https://flux.kohl.gg/api/ExplorerTypes#explorernode)
	]]
	name: string,
	--[[
	Roblox class name or type label for the node.

	[Open Documentation](https://flux.kohl.gg/api/ExplorerTypes#explorernode)
	]]
	className: string,
	--[[
	Whether the node can hold children, so a row displays an expand chevron before children are fetched.

	[Open Documentation](https://flux.kohl.gg/api/ExplorerTypes#explorernode)
	]]
	branch: boolean?,
	--[[
	Pre-populated child nodes when provided eagerly by the adapter; otherwise `children(id)` fetches lazily.

	[Open Documentation](https://flux.kohl.gg/api/ExplorerTypes#explorernode)
	]]
	children: { ExplorerNode }?,
}

--[[
Incremental child/node update emitted by `watchDelta` for a single watched parent (`parentId == ROOT` for top-level roots).
When `full == true`, callers should replace the parent's children with `children(parentId)` (or `roots`).

[Open Documentation](https://flux.kohl.gg/api/ExplorerTypes#treedelta)
]]
export type TreeDelta = {
	read parentId: string,
	read added: { ExplorerNode },
	read removed: { string },
	read updated: { ExplorerNode },
	read full: boolean?,
}

--[[
Optional parameters for `search` and `searchAsync`.

[Open Documentation](https://flux.kohl.gg/api/ExplorerTypes#searchoptions)
]]
export type SearchOptions = {
	-- Maximum number of matching nodes to return (capped at `InstanceTree.SEARCH_LIMIT`).
	limit: number?,
	-- Whether live collection tracking attaches for selector/class queries (defaults to `true`).
	live: boolean?,
}

--[[
Filtering and sorting callbacks accepted by `ExplorerTypes.arrange`.

[Open Documentation](https://flux.kohl.gg/api/ExplorerTypes#arrangeoptions)
]]
export type ArrangeOptions = {
	-- Returns `true` when `a` comes before `b`.
	sort: ((a: ExplorerNode, b: ExplorerNode) -> boolean)?,
	-- Returns `true` for rows to leave out.
	hidden: ((node: ExplorerNode) -> boolean)?,
	-- Keeps the rows `hidden` would leave out.
	showHidden: boolean?,
}

--[[
Metadata for one property displayed by a properties panel.

[Open Documentation](https://flux.kohl.gg/api/ExplorerTypes#propertyinfo)
]]
export type PropertyInfo = {
	--[[
	Reflected or inspected property name.

	[Open Documentation](https://flux.kohl.gg/api/ExplorerTypes#propertyinfo)
	]]
	name: string,
	--[[
	Studio category name (`"Appearance"`, `"Data"`); grouped under `"Other"` when omitted.

	[Open Documentation](https://flux.kohl.gg/api/ExplorerTypes#propertyinfo)
	]]
	category: string?,
	--[[
	Value schema controlling formatting, text parsing, and bounds validation.

	[Open Documentation](https://flux.kohl.gg/api/ExplorerTypes#propertyinfo)
	]]
	type: ValueTypes.ValueType,
	--[[
	Reason the property cannot be written, or `nil` when writable.

	[Open Documentation](https://flux.kohl.gg/api/ExplorerTypes#propertyinfo)
	]]
	readOnly: string?,
	--[[
	Deprecation message; hidden in UI panels unless deprecated properties are shown.

	[Open Documentation](https://flux.kohl.gg/api/ExplorerTypes#propertyinfo)
	]]
	deprecated: string?,
}

--[[
Properties, attributes, and tags contract keyed by explorer id, excluding `Destroy` so concrete adapters can
require non-optional `Destroy` without creating an overloaded intersection.

[Open Documentation](https://flux.kohl.gg/api/ExplorerTypes#propertyadapterbase)
]]
export type PropertyAdapterBase = {
	--[[
	Returns reflected or inspected `PropertyInfo` entries for `id`.

	[Open Documentation](https://flux.kohl.gg/api/ExplorerTypes#propertyadapterbase)
	]]
	read properties: (id: string) -> { PropertyInfo },
	--[[
	Reads the current value of property `name` on `id`.

	[Open Documentation](https://flux.kohl.gg/api/ExplorerTypes#propertyadapterbase)
	]]
	read get: (id: string, name: string) -> ValueTypes.Value,
	--[[
	Subscribes to property, attribute (`ATTRIBUTES`), and tag (`TAGS`) changes on `id`, returning an unsubscribe callback.

	[Open Documentation](https://flux.kohl.gg/api/ExplorerTypes#propertyadapterbase)
	]]
	read watch: ((id: string, changed: (name: string?) -> ()) -> () -> ())?,
	--[[
	Writes `value` to property `name` across `ids`, returning `(ok, reason)`.

	[Open Documentation](https://flux.kohl.gg/api/ExplorerTypes#propertyadapterbase)
	]]
	read set: ((ids: { string }, name: string, value: ValueTypes.Value) -> (boolean, string?))?,
	--[[
	Returns `(found, defaultValue)` for property `name` on `id`.

	[Open Documentation](https://flux.kohl.gg/api/ExplorerTypes#propertyadapterbase)
	]]
	read default: ((id: string, name: string) -> (boolean, ValueTypes.Value))?,
	--[[
	Returns a fallback display value for `name` when the stored property value is `nil`.

	[Open Documentation](https://flux.kohl.gg/api/ExplorerTypes#propertyadapterbase)
	]]
	read fallback: ((id: string, name: string) -> ValueTypes.Value)?,
	--[[
	Returns a table of attributes keyed by attribute name on `id`.

	[Open Documentation](https://flux.kohl.gg/api/ExplorerTypes#propertyadapterbase)
	]]
	read attributes: ((id: string) -> { [string]: ValueTypes.Value })?,
	--[[
	Sets or clears (`nil`) attribute `name` across `ids`, returning `(ok, reason)`.

	[Open Documentation](https://flux.kohl.gg/api/ExplorerTypes#propertyadapterbase)
	]]
	read setAttribute: ((ids: { string }, name: string, value: ValueTypes.Value) -> (boolean, string?))?,
	--[[
	Renames attribute `from` to `to` across `ids`, returning `(ok, reason)`.

	[Open Documentation](https://flux.kohl.gg/api/ExplorerTypes#propertyadapterbase)
	]]
	read renameAttribute: ((ids: { string }, from: string, to: string) -> (boolean, string?))?,
	--[[
	Returns the list of CollectionService tags on `id`.

	[Open Documentation](https://flux.kohl.gg/api/ExplorerTypes#propertyadapterbase)
	]]
	read tags: ((id: string) -> { string })?,
	--[[
	Adds `tag` to `ids`, returning `(ok, reason)`.

	[Open Documentation](https://flux.kohl.gg/api/ExplorerTypes#propertyadapterbase)
	]]
	read addTag: ((ids: { string }, tag: string) -> (boolean, string?))?,
	--[[
	Removes `tag` from `ids`, returning `(ok, reason)`.

	[Open Documentation](https://flux.kohl.gg/api/ExplorerTypes#propertyadapterbase)
	]]
	read removeTag: ((ids: { string }, tag: string) -> (boolean, string?))?,
	--[[
	Resolves explorer `id` back to its underlying object or `Instance`.

	[Open Documentation](https://flux.kohl.gg/api/ExplorerTypes#propertyadapterbase)
	]]
	read resolve: ((id: string) -> ValueTypes.Value)?,
	--[[
	Formats an arbitrary object or `Instance` reference value into a display string.

	[Open Documentation](https://flux.kohl.gg/api/ExplorerTypes#propertyadapterbase)
	]]
	read describe: ((value: ValueTypes.Value) -> string)?,
	--[[
	Returns `(displayName, className)` for `id`.

	[Open Documentation](https://flux.kohl.gg/api/ExplorerTypes#propertyadapterbase)
	]]
	read label: ((id: string) -> (string, string?))?,
	--[[
	Optional custom Studio category display order overriding `CATEGORIES`.

	[Open Documentation](https://flux.kohl.gg/api/ExplorerTypes#propertyadapterbase)
	]]
	read categories: { string }?,
	--[[
	Reactive flag controlling whether property, attribute, and tag edits are permitted.

	[Open Documentation](https://flux.kohl.gg/api/ExplorerTypes#propertyadapterbase)
	]]
	read canEdit: Flux.Reactive<boolean>?,
}

--[[
Property panel adapter contract extending `PropertyAdapterBase` with an optional `Destroy` teardown method.

[Open Documentation](https://flux.kohl.gg/api/ExplorerTypes#propertyadapter)
]]
export type PropertyAdapter = PropertyAdapterBase & {
	--[[
	Tears down active property watches, polls, and owned resources.

	[Open Documentation](https://flux.kohl.gg/api/ExplorerTypes#propertyadapter)
	]]
	read Destroy: ((self: any) -> ())?,
}

--[[
Explorer hierarchy contract keyed by explorer id, excluding `Destroy` so concrete adapters can require
non-optional `Destroy` without creating an overloaded intersection.

[Open Documentation](https://flux.kohl.gg/api/ExplorerTypes#exploreradapterbase)
]]
export type ExplorerAdapterBase = {
	--[[
	Reactive list of top-level explorer nodes beneath the tree root.

	[Open Documentation](https://flux.kohl.gg/api/ExplorerTypes#exploreradapterbase)
	]]
	read roots: Flux.Node<{ ExplorerNode }>,
	--[[
	Returns child nodes under `id` (or root children when `id == ROOT`).

	[Open Documentation](https://flux.kohl.gg/api/ExplorerTypes#exploreradapterbase)
	]]
	read children: ((id: string) -> { ExplorerNode })?,
	--[[
	Searches the tree synchronously for nodes matching `query`, returning `(nodes, capped)`.

	[Open Documentation](https://flux.kohl.gg/api/ExplorerTypes#exploreradapterbase)
	]]
	read search: ((query: string, options: SearchOptions?) -> ({ ExplorerNode }, boolean))?,
	--[[
	Searches the tree for nodes matching `query`, yielding every 2,000 rows or 2.5 ms, and returns `(nodes, capped)`. A newer
	search makes this one return `({}, false)`. Throws inside an effect or computed, which can't yield.

	[Open Documentation](https://flux.kohl.gg/api/ExplorerTypes#exploreradapterbase)
	]]
	read searchAsync: ((query: string, options: SearchOptions?) -> ({ ExplorerNode }, boolean))?,
	--[[
	Monotonic version node bumped when live search matches change.

	[Open Documentation](https://flux.kohl.gg/api/ExplorerTypes#exploreradapterbase)
	]]
	read searchVersion: Flux.Node<number>?,
	--[[
	Reparents `ids` under `parentId` (or root when `parentId == ROOT`), returning `(ok, reason)`.

	[Open Documentation](https://flux.kohl.gg/api/ExplorerTypes#exploreradapterbase)
	]]
	read move: ((ids: { string }, parentId: string) -> (boolean, string?))?,
	--[[
	Renames node `id` to `name`, returning `(ok, reason)`.

	[Open Documentation](https://flux.kohl.gg/api/ExplorerTypes#exploreradapterbase)
	]]
	read rename: ((id: string, name: string) -> (boolean, string?))?,
	--[[
	Deletes nodes `ids`, returning `(ok, reason)`.

	[Open Documentation](https://flux.kohl.gg/api/ExplorerTypes#exploreradapterbase)
	]]
	read delete: ((ids: { string }) -> (boolean, string?))?,
	--[[
	Pastes `ids` into `targetId` (or root when `targetId == ROOT`), returning `(ok, reason)`.

	[Open Documentation](https://flux.kohl.gg/api/ExplorerTypes#exploreradapterbase)
	]]
	read paste: ((ids: { string }, targetId: string) -> (boolean, string?))?,
	--[[
	Filters `ids` to copyable nodes, returning `(keptIds, nil)` or `(nil, reason)`.

	[Open Documentation](https://flux.kohl.gg/api/ExplorerTypes#exploreradapterbase)
	]]
	read copy: ((ids: { string }) -> ({ string }?, string?))?,
	--[[
	Returns whether `node` should be hidden from normal sibling listings.

	[Open Documentation](https://flux.kohl.gg/api/ExplorerTypes#exploreradapterbase)
	]]
	read hidden: ((node: ExplorerNode) -> boolean)?,
	--[[
	Comparator ordering sibling `ExplorerNode` entries.

	[Open Documentation](https://flux.kohl.gg/api/ExplorerTypes#exploreradapterbase)
	]]
	read sort: ((a: ExplorerNode, b: ExplorerNode) -> boolean)?,
	--[[
	Returns an optional icon identifier or asset URI for `node`.

	[Open Documentation](https://flux.kohl.gg/api/ExplorerTypes#exploreradapterbase)
	]]
	read icon: ((node: ExplorerNode) -> string?)?,
	--[[
	Subscribes to child and watched-property updates under `id`, returning an unsubscribe callback.

	[Open Documentation](https://flux.kohl.gg/api/ExplorerTypes#exploreradapterbase)
	]]
	read watch: ((id: string, changed: () -> ()) -> () -> ())?,
	--[[
	Subscribes to incremental child and property deltas under `id`, returning an unsubscribe callback.

	[Open Documentation](https://flux.kohl.gg/api/ExplorerTypes#exploreradapterbase)
	]]
	read watchDelta: ((id: string, onDelta: (delta: TreeDelta) -> ()) -> () -> ())?,
	--[[
	Pauses or resumes live search version bumps without tearing down the active query.

	[Open Documentation](https://flux.kohl.gg/api/ExplorerTypes#exploreradapterbase)
	]]
	read setSearchPaused: ((paused: boolean) -> ())?,
	--[[
	Invoked when the selected explorer node `ids` change.

	[Open Documentation](https://flux.kohl.gg/api/ExplorerTypes#exploreradapterbase)
	]]
	read onSelect: ((ids: { string }) -> ())?,
	--[[
	Reactive flag controlling whether tree mutations are permitted.

	[Open Documentation](https://flux.kohl.gg/api/ExplorerTypes#exploreradapterbase)
	]]
	read canEdit: Flux.Reactive<boolean>?,
	--[[
	Companion `PropertyAdapter` paired with this explorer tree, if any.

	[Open Documentation](https://flux.kohl.gg/api/ExplorerTypes#exploreradapterbase)
	]]
	read properties: PropertyAdapter?,
	--[[
	Returns the ancestor breadcrumb string for `id`, or `nil` for direct root children or missing ids.

	[Open Documentation](https://flux.kohl.gg/api/ExplorerTypes#exploreradapterbase)
	]]
	read path: ((id: string) -> string?)?,
}

--[[
Explorer tree adapter contract extending `ExplorerAdapterBase` with an optional `Destroy` teardown method.

[Open Documentation](https://flux.kohl.gg/api/ExplorerTypes#exploreradapter)
]]
export type ExplorerAdapter = ExplorerAdapterBase & {
	--[[
	Tears down listeners, timers, search collections, and any owned `properties` adapter.

	[Open Documentation](https://flux.kohl.gg/api/ExplorerTypes#exploreradapter)
	]]
	read Destroy: ((self: any) -> ())?,
}

--[[
One grouped category heading (`category`) and its ordered `PropertyInfo` entries returned by `ExplorerTypes.group`.

[Open Documentation](https://flux.kohl.gg/api/ExplorerTypes#propertysectiongroup)
]]
export type PropertySectionGroup = { category: string, items: { PropertyInfo } }

--[[
Optional localized or custom validation error messages accepted by `ExplorerTypes.validateAttributeName`.

[Open Documentation](https://flux.kohl.gg/api/ExplorerTypes#attributenamestrings)
]]
export type AttributeNameStrings = {
	-- Shown for an empty name.
	read nameEmpty: string?,
	-- Shown for a name over the character limit.
	read tooLong: ((limit: number) -> string)?,
	-- Shown for characters Roblox rejects.
	read nameCharacters: string?,
	-- Shown for names starting with `RBX`.
	read nameReserved: string?,
}

const DEFAULT_ATTRIBUTE_STRINGS = table.freeze({
	nameEmpty = "Attribute name cannot be empty",
	tooLong = function(limit: number): string
		return `Attribute name exceeds {limit} characters`
	end,
	nameCharacters = "Attribute name may only contain letters, digits, '.', '-', '/', and '_'",
	nameReserved = "Attribute name cannot start with 'RBX'",
})

const ExplorerTypes = {
	--[[
	Sentinel branch id targeting the explorer tree root itself (`"\0root"`).

	[Open Documentation](https://flux.kohl.gg/api/ExplorerTypes#root)
	]]
	ROOT = "\0root",
	--[[
	Property watch notification sentinel passed to `changed` when Instance attributes change (`"\0attributes"`).

	[Open Documentation](https://flux.kohl.gg/api/ExplorerTypes#attributes)
	]]
	ATTRIBUTES = "\0attributes",
	--[[
	Property watch notification sentinel passed to `changed` when CollectionService tags change (`"\0tags"`).

	[Open Documentation](https://flux.kohl.gg/api/ExplorerTypes#tags)
	]]
	TAGS = "\0tags",
	--[[
	Standard error message returned when operating on an Instance that no longer exists under the tree root.

	[Open Documentation](https://flux.kohl.gg/api/ExplorerTypes#gone)
	]]
	GONE = "Instance no longer exists",
	--[[
	Maximum attribute name byte length accepted by Roblox (`100`).

	[Open Documentation](https://flux.kohl.gg/api/ExplorerTypes#name-limit)
	]]
	NAME_LIMIT = 100,
	--[[
	Canonical Roblox Studio property category display order (`40` categories from `"Appearance"` to `"Permissions"`).

	[Open Documentation](https://flux.kohl.gg/api/ExplorerTypes#categories)
	]]
	CATEGORIES = table.freeze({
		"Appearance",
		"Data",
		"Text",
		"Image",
		"Transform",
		"Pivot",
		"Behavior",
		"Collision",
		"Part",
		"Assembly",
		"Character",
		"Camera",
		"Shape",
		"Emission",
		"Motion",
		"Particles",
		"Flipbook",
		"EmitterShape",
		"Emitter",
		"Asset",
		"Playback",
		"Regions",
		"Exposure",
		"Fog",
		"Scrolling",
		"Localization",
		"Selection",
		"Surface Inputs",
		"Surface",
		"Physics",
		"State",
		"Control",
		"Jump Settings",
		"Game",
		"Goals",
		"Limits",
		"Streaming",
		"Networking",
		"Other",
		"Permissions",
	}),
}

--[[
Filters hidden siblings from `list` (unless `options.showHidden == true`) and sorts with `options.sort`.
Callbacks that error are ignored safely without dropping items or throwing.

[Open Documentation](https://flux.kohl.gg/api/ExplorerTypes#arrange)
]]
function ExplorerTypes.arrange(list: { ExplorerNode }, options: ArrangeOptions?): { ExplorerNode }
	const opts: ArrangeOptions = options or {}
	const hide = if opts.showHidden == true then nil else opts.hidden
	local shown = list
	if hide ~= nil then
		const out: { ExplorerNode } = {}
		shown = out
		local n = 0
		const okAll = pcall(function()
			for i = 1, #list do
				const entry = list[i]
				if hide(entry) ~= true then
					n += 1
					out[n] = entry
				end
			end
		end)
		if not okAll then
			table.clear(out)
			n = 0
			for i = 1, #list do
				const entry = list[i]
				const ok, hidden = pcall(hide, entry)
				if not (ok and hidden == true) then
					n += 1
					out[n] = entry
				end
			end
		end
	end
	const order = opts.sort
	if order ~= nil then
		const sorted = table.clone(shown)
		const ok = pcall(function()
			table.sort(sorted, order)
		end)
		if ok then
			return sorted
		end
	end
	return if shown == list then table.clone(list) else shown
end

const function enumsMatch(a: ValueTypes.ValueType, b: ValueTypes.ValueType): boolean
	const enumA = ValueTypes.enumOf(a)
	const enumB = ValueTypes.enumOf(b)
	if enumA ~= nil or enumB ~= nil then
		return enumA == enumB
	end
	return a.enum == b.enum
end

const FLOAT32_MAX = Internal.FLOAT32_MAX

const function mergeNumericConstraints(
	aType: ValueTypes.ValueType,
	bType: ValueTypes.ValueType,
	mutableType: () -> ValueTypes.ValueType
): boolean
	if
		(aType.min ~= nil and math.isnan(aType.min))
		or (bType.min ~= nil and math.isnan(bType.min))
		or (aType.max ~= nil and math.isnan(aType.max))
		or (bType.max ~= nil and math.isnan(bType.max))
	then
		return false
	end
	local nextMin = if aType.min ~= nil and bType.min ~= nil
		then math.max(aType.min, bType.min)
		else aType.min or bType.min
	local nextMax = if aType.max ~= nil and bType.max ~= nil
		then math.min(aType.max, bType.max)
		else aType.max or bType.max
	const nextInt: boolean? = if aType.integer == true or bType.integer == true then true else nil
	const hasFloat = aType.name == "float" or bType.name == "float"
	if nextInt then
		if hasFloat then
			nextMin = if nextMin ~= nil then math.max(nextMin, -FLOAT32_MAX) else -FLOAT32_MAX
			nextMax = if nextMax ~= nil then math.min(nextMax, FLOAT32_MAX) else FLOAT32_MAX
		end
		nextMin = if nextMin ~= nil then math.ceil(nextMin) else nil
		nextMax = if nextMax ~= nil then math.floor(nextMax) else nil
	end
	const nextName: string? = if nextInt
		then (if aType.name == bType.name and aType.name ~= "float" then aType.name else nil)
		elseif hasFloat then "float"
		elseif aType.name == bType.name then aType.name
		else nil
	if nextMin ~= nil and nextMax ~= nil and nextMin > nextMax then
		return false
	end
	if nextMin ~= aType.min or nextMax ~= aType.max or nextInt ~= aType.integer or nextName ~= aType.name then
		const nextType = mutableType()
		nextType.min = nextMin
		nextType.max = nextMax
		nextType.integer = nextInt
		nextType.name = nextName
	end
	return true
end

const function mergeStrictBool(a: boolean?, b: boolean?): boolean?
	return if a == false or b == false then false elseif a == true and b == true then true else nil
end

const function mergeCommonConstraints(
	aType: ValueTypes.ValueType,
	bType: ValueTypes.ValueType,
	mutableType: () -> ValueTypes.ValueType
): boolean
	if
		(aType.maxLength ~= nil and math.isnan(aType.maxLength))
		or (bType.maxLength ~= nil and math.isnan(bType.maxLength))
	then
		return false
	end
	const nextOptional = mergeStrictBool(aType.optional, bType.optional)
	const nextAsset = if aType.asset == bType.asset then aType.asset else nil
	const nextMaxLength = if aType.maxLength ~= nil and bType.maxLength ~= nil
		then math.min(aType.maxLength, bType.maxLength)
		else aType.maxLength or bType.maxLength
	const nextStep = if aType.step == bType.step then aType.step else nil
	const nextMultiline = mergeStrictBool(aType.multiline, bType.multiline)
	if
		nextOptional ~= aType.optional
		or nextAsset ~= aType.asset
		or nextMaxLength ~= aType.maxLength
		or nextStep ~= aType.step
		or nextMultiline ~= aType.multiline
	then
		const nextType = mutableType()
		nextType.optional = nextOptional
		nextType.asset = nextAsset
		nextType.maxLength = nextMaxLength
		nextType.step = nextStep
		nextType.multiline = nextMultiline
	end
	return true
end

const function intersectProperty(info: PropertyInfo, others: { { [string]: PropertyInfo } }): PropertyInfo?
	local merged = info
	local clonedInfo = false
	local clonedType = false
	const function mutableInfo(): PropertyInfo
		if not clonedInfo then
			clonedInfo = true
			merged = table.clone(merged)
		end
		return merged
	end
	const function mutableType(): ValueTypes.ValueType
		const copy = mutableInfo()
		if not clonedType then
			clonedType = true
			copy.type = table.clone(copy.type)
		end
		return copy.type
	end
	for _, byName in others do
		const other = byName[info.name]
		if
			other == nil
			or other.type.kind ~= merged.type.kind
			or not enumsMatch(merged.type, other.type)
			or (merged.type.kind == "Instance" and merged.type.className ~= other.type.className)
		then
			return nil
		end
		const aType, bType = merged.type, other.type
		if aType.kind == "number" and not mergeNumericConstraints(aType, bType, mutableType) then
			return nil
		end
		if not mergeCommonConstraints(merged.type, bType, mutableType) then
			return nil
		end
		if merged.readOnly == nil and other.readOnly ~= nil then
			mutableInfo().readOnly = other.readOnly
		end
		if merged.deprecated == nil and other.deprecated ~= nil then
			mutableInfo().deprecated = other.deprecated
		end
	end
	return merged
end

--[[
Intersects property metadata across multiple selected items, keeping properties shared with compatible type
(`kind`, `enum`, `className`, and overlapping numeric bounds), propagating `readOnly` and `deprecated`, and
cloning before mutating nested tables.

[Open Documentation](https://flux.kohl.gg/api/ExplorerTypes#merge)
]]
function ExplorerTypes.merge(lists: { { PropertyInfo } }): { PropertyInfo }
	if #lists <= 1 then
		return lists[1] or {}
	end
	const unique: { { PropertyInfo } } = {}
	const seen: { [{ PropertyInfo }]: boolean } = {}
	for _, list in lists do
		if not seen[list] then
			seen[list] = true
			table.insert(unique, list)
		end
	end
	const first = unique[1]
	if #unique == 1 then
		return first
	end
	const others: { { [string]: PropertyInfo } } = {}
	for index = 2, #unique do
		const byName: { [string]: PropertyInfo } = {}
		for _, info in unique[index] do
			byName[info.name] = info
		end
		table.insert(others, byName)
	end
	const out: { PropertyInfo } = {}
	for _, info in first do
		const merged = intersectProperty(info, others)
		if merged ~= nil then
			table.insert(out, merged)
		end
	end
	return out
end

const DEFAULT_CATEGORY_RANK: { [string]: number } = {}
for index, category in ExplorerTypes.CATEGORIES do
	DEFAULT_CATEGORY_RANK[category] = index
end

--[[
Groups `infos` into category sections ordered by `order` (defaulting to `ExplorerTypes.CATEGORIES`), preserving
first-seen order for unlisted categories and defaulting missing `category` fields to `"Other"`.

[Open Documentation](https://flux.kohl.gg/api/ExplorerTypes#group)
]]
function ExplorerTypes.group(infos: { PropertyInfo }, order: { string }?): { PropertySectionGroup }
	local rank: { [string]: number }
	if order == nil then
		rank = DEFAULT_CATEGORY_RANK
	else
		rank = {}
		for index, category in order do
			rank[category] = index
		end
	end
	const sections: { PropertySectionGroup } = {}
	const byCategory: { [string]: PropertySectionGroup } = {}
	for _, info in infos do
		const category = info.category or "Other"
		local section = byCategory[category]
		if section == nil then
			section = { category = category, items = {} }
			byCategory[category] = section
			table.insert(sections, section)
		end
		table.insert(section.items, info)
	end
	const seen: { [PropertySectionGroup]: number } = {}
	for index, section in sections do
		seen[section] = index
	end
	table.sort(sections, function(a: PropertySectionGroup, b: PropertySectionGroup): boolean
		const left, right = rank[a.category], rank[b.category]
		if left ~= nil and right ~= nil then
			return left < right
		elseif left ~= nil or right ~= nil then
			return left ~= nil
		end
		return seen[a] < seen[b]
	end)
	return sections
end

--[[
Validates a Roblox attribute name against length (`NAME_LIMIT = 100`), allowed characters (`[A-Za-z0-9._/-]`),
non-empty requirement, and reserved `"RBX"` prefix rules, returning `nil` when valid or a failure message.

[Open Documentation](https://flux.kohl.gg/api/ExplorerTypes#validateattributename)
]]
function ExplorerTypes.validateAttributeName(name: string, strings: AttributeNameStrings?): string?
	const given: AttributeNameStrings = strings or {}
	if name == "" then
		return given.nameEmpty or DEFAULT_ATTRIBUTE_STRINGS.nameEmpty
	elseif #name > ExplorerTypes.NAME_LIMIT then
		return (given.tooLong or DEFAULT_ATTRIBUTE_STRINGS.tooLong)(ExplorerTypes.NAME_LIMIT)
	elseif string.find(name, "[^%w%._/%-]") ~= nil then
		return given.nameCharacters or DEFAULT_ATTRIBUTE_STRINGS.nameCharacters
	elseif string.sub(name, 1, 3) == "RBX" then
		return given.nameReserved or DEFAULT_ATTRIBUTE_STRINGS.nameReserved
	end
	return nil
end

return table.freeze(ExplorerTypes)
