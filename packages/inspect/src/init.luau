--!strict
--!optimize 2
--[[
Roblox Instance reflection, explorer/property adapters, Studio property semantics, and value codecs for Flux.
Zero UI dependencies so server tools and non-UI plugins can depend on it directly.

[Open Documentation](https://flux.kohl.gg/guide/packages/inspect)
]]

const ExplorerTypes = require("@self/ExplorerTypes")
const Flux = require("@self/Flux")
const InstanceProperties = require("@self/InstanceProperties")
const InstanceTree = require("@self/InstanceTree")
const ValueTypes = require("@self/ValueTypes")

--[[
Opaque value accepted and returned by `ValueTypes` formatters, parsers, defaults, and equality checks.

[Open Documentation](https://flux.kohl.gg/api/FluxInspect#value)
]]
export type Value = ValueTypes.Value
--[[
Asset kind hint (`"image"`, `"audio"`, `"mesh"`, `"animation"`, or `"other"`) attached to asset-backed `ValueType` entries.

[Open Documentation](https://flux.kohl.gg/api/FluxInspect#assetkind)
]]
export type AssetKind = ValueTypes.AssetKind
--[[
Numeric validation constraints (`integer`, `min`, `max`) shared by number codecs and `Parts<T>` descriptors.

[Open Documentation](https://flux.kohl.gg/api/FluxInspect#bounds)
]]
export type Bounds = ValueTypes.Bounds
--[[
Optional schema metadata (enum reference, class constraint, asset kind, numeric bounds, and string/nullability hints) on a `ValueType`.

[Open Documentation](https://flux.kohl.gg/api/FluxInspect#valuetypeoptions)
]]
export type ValueTypeOptions = ValueTypes.ValueTypeOptions
--[[
Schema descriptor for a Roblox datatype or primitive (`kind` plus optional constraints from `ValueTypeOptions`).

[Open Documentation](https://flux.kohl.gg/api/FluxInspect#valuetype)
]]
export type ValueType = ValueTypes.ValueType
--[[
Formatting, text parsing, default construction, and equality contract for a single `ValueType` kind `T`.

[Open Documentation](https://flux.kohl.gg/api/FluxInspect#codec)
]]
export type Codec<T> = ValueTypes.Codec<T>
--[[
Component splitter and joiner for multi-number datatypes (such as `Vector3`, `UDim2`, `Rect`, `Ray`, `Region3`).

[Open Documentation](https://flux.kohl.gg/api/FluxInspect#parts)
]]
export type Parts<T> = ValueTypes.Parts<T>
--[[
Bitmask and flag-set inspection and construction contract for `Faces`, `Axes`, and `SecurityCapabilities`.

[Open Documentation](https://flux.kohl.gg/api/FluxInspect#flags)
]]
export type Flags<T> = ValueTypes.Flags<T>

--[[
Serializable descriptor for one node in an explorer tree (`id`, `name`, `className`, optional `branch` flag, and optional `children`).

[Open Documentation](https://flux.kohl.gg/api/FluxInspect#explorernode)
]]
export type ExplorerNode = ExplorerTypes.ExplorerNode
--[[
Incremental child/node delta payload emitted by `watchDelta`.

[Open Documentation](https://flux.kohl.gg/api/FluxInspect#treedelta)
]]
export type TreeDelta = ExplorerTypes.TreeDelta
--[[
Optional parameters accepted by `search` and `searchAsync`.

[Open Documentation](https://flux.kohl.gg/api/FluxInspect#searchoptions)
]]
export type SearchOptions = ExplorerTypes.SearchOptions
--[[
Core explorer tree data source and mutation adapter contract without the `Destroy` method.

[Open Documentation](https://flux.kohl.gg/api/FluxInspect#exploreradapterbase)
]]
export type ExplorerAdapterBase = ExplorerTypes.ExplorerAdapterBase
--[[
Explorer tree data source and mutation adapter contract, including optional `Destroy`.

[Open Documentation](https://flux.kohl.gg/api/FluxInspect#exploreradapter)
]]
export type ExplorerAdapter = ExplorerTypes.ExplorerAdapter
--[[
Filtering and sorting options accepted by `ExplorerTypes.arrange`.

[Open Documentation](https://flux.kohl.gg/api/FluxInspect#arrangeoptions)
]]
export type ArrangeOptions = ExplorerTypes.ArrangeOptions
--[[
Metadata for one reflected or inspected property (`name`, `category`, `type`, `readOnly`, `deprecated`).

[Open Documentation](https://flux.kohl.gg/api/FluxInspect#propertyinfo)
]]
export type PropertyInfo = ExplorerTypes.PropertyInfo
--[[
Core properties, attributes, and tags adapter contract keyed by explorer id, without the `Destroy` method.

[Open Documentation](https://flux.kohl.gg/api/FluxInspect#propertyadapterbase)
]]
export type PropertyAdapterBase = ExplorerTypes.PropertyAdapterBase
--[[
Properties, attributes, and tags adapter contract keyed by explorer id, including optional `Destroy`.

[Open Documentation](https://flux.kohl.gg/api/FluxInspect#propertyadapter)
]]
export type PropertyAdapter = ExplorerTypes.PropertyAdapter
--[[
Grouped category section (`category` and `items`) returned by `ExplorerTypes.group`.

[Open Documentation](https://flux.kohl.gg/api/FluxInspect#propertysectiongroup)
]]
export type PropertySectionGroup = ExplorerTypes.PropertySectionGroup
--[[
Custom error-message overrides accepted by `ExplorerTypes.validateAttributeName`.

[Open Documentation](https://flux.kohl.gg/api/FluxInspect#attributenamestrings)
]]
export type AttributeNameStrings = ExplorerTypes.AttributeNameStrings

--[[
Configuration table accepted by `InstanceTree.adapter`.

[Open Documentation](https://flux.kohl.gg/api/FluxInspect#instancetreeoptions)
]]
export type InstanceTreeOptions = InstanceTree.Options
--[[
Live instance explorer adapter handle returned by `InstanceTree.adapter`.

[Open Documentation](https://flux.kohl.gg/api/FluxInspect#instancetreeadapter)
]]
export type InstanceTreeAdapter = InstanceTree.Adapter

--[[
Property-adapter options accepted inline under `InstanceTree.Options.properties`.

[Open Documentation](https://flux.kohl.gg/api/FluxInspect#instancepropertiestreeoptions)
]]
export type InstancePropertiesTreeOptions = InstanceProperties.TreeOptions
--[[
Configuration table accepted by `InstanceProperties.adapter`.

[Open Documentation](https://flux.kohl.gg/api/FluxInspect#instancepropertiesoptions)
]]
export type InstancePropertiesOptions = InstanceProperties.Options
--[[
Live instance property adapter handle returned by `InstanceProperties.adapter`.

[Open Documentation](https://flux.kohl.gg/api/FluxInspect#instancepropertiesadapter)
]]
export type InstancePropertiesAdapter = InstanceProperties.Adapter

const FluxInspect = table.freeze({
	--[[
	Re-exported shared `Flux` core library namespace used by `FluxInspect`.

	[Open Documentation](https://flux.kohl.gg/api/FluxInspect#flux)
	]]
	Flux = Flux,
	--[[
	Pure Roblox value schemas, codecs, parsers, formatters, defaults, equality, parts, flag sets, and `CFrame` helpers.

	[Open Documentation](https://flux.kohl.gg/api/FluxInspect#valuetypes)
	]]
	ValueTypes = ValueTypes,
	--[[
	Explorer and property adapter contracts, sentinel ids, sibling arrangement, category grouping, and attribute name validation.

	[Open Documentation](https://flux.kohl.gg/api/FluxInspect#explorertypes)
	]]
	ExplorerTypes = ExplorerTypes,
	--[[
	Reactive `ExplorerAdapter` factory over a live Roblox `Instance` hierarchy.

	[Open Documentation](https://flux.kohl.gg/api/FluxInspect#instancetree)
	]]
	InstanceTree = InstanceTree,
	--[[
	`ReflectionService`-backed `PropertyAdapter` factory with security-isolated reflection, silent-property polling, and attribute/tag editing.

	[Open Documentation](https://flux.kohl.gg/api/FluxInspect#instanceproperties)
	]]
	InstanceProperties = InstanceProperties,
})

return FluxInspect
