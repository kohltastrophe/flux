--!strict
--[[
	Compile-time checks: the barrel types every path and type alias it exports (`Flux`, `ValueTypes`,
	`ExplorerTypes`, `InstanceTree`, and `InstanceProperties`). `fail/Barrel.luau` checks that bad input errors.
]]

const Flux = require("../../src/Flux")
const FluxInspect = require("../../src")

const CFrame = Flux.Compat.CFrame
const Vector3 = Flux.Compat.Vector3

const _ns: typeof(FluxInspect) = FluxInspect
const _flux: typeof(Flux) = FluxInspect.Flux
const _count: Flux.Node<number> = FluxInspect.Flux.signal(1)
const _compatColor: Color3 = Flux.Compat.Color3.new(1, 0, 0)

-- ValueTypes types and helpers.
const _val: FluxInspect.Value = 42
const _asset: FluxInspect.AssetKind = "audio"
const _bounds: FluxInspect.Bounds = { integer = true, min = 0, max = 10 }
const _opts: FluxInspect.ValueTypeOptions = { integer = true, min = 0, max = 10 }
const _vt: FluxInspect.ValueType = FluxInspect.ValueTypes.typeFor("int", _opts)
const _codec: FluxInspect.Codec<FluxInspect.Value>? = FluxInspect.ValueTypes.codec(_vt.kind)
const _parts: FluxInspect.Parts<FluxInspect.Value>? = FluxInspect.ValueTypes.parts("Vector3")
const _flags: FluxInspect.Flags<FluxInspect.Value>? = FluxInspect.ValueTypes.flagKind("Faces")
const _editable: boolean = FluxInspect.ValueTypes.editable(_vt)
const _typed: boolean = FluxInspect.ValueTypes.typed(_vt)
const _formatted: string = FluxInspect.ValueTypes.format(_val, _vt)
const _okParse, _parsedVal = FluxInspect.ValueTypes.parse("5", _vt)
const _def: FluxInspect.Value = FluxInspect.ValueTypes.default(_vt)
const _eq: boolean = FluxInspect.ValueTypes.equal(1, 1)
const _look: CFrame? = FluxInspect.ValueTypes.CFrame.lookAt(Vector3.zero, Vector3.zAxis, Vector3.xAxis)
const _finiteCf: boolean = FluxInspect.ValueTypes.CFrame.isFinite(CFrame.identity)
const _phys: PhysicalProperties = FluxInspect.ValueTypes.physicsStart(nil)

-- ExplorerTypes.
const _rootId: string = FluxInspect.ExplorerTypes.ROOT
const _node: FluxInspect.ExplorerNode = { id = "1", name = "Workspace", className = "Workspace", branch = true }
const _arrangeOpts: FluxInspect.ArrangeOptions = { showHidden = true }
const _arranged: { FluxInspect.ExplorerNode } = FluxInspect.ExplorerTypes.arrange({ _node }, _arrangeOpts)
const _propInfo: FluxInspect.PropertyInfo = { name = "Name", category = "Data", type = { kind = "string" } }
const _group: FluxInspect.PropertySectionGroup = { category = "Data", items = { _propInfo } }
const _groups: { FluxInspect.PropertySectionGroup } = FluxInspect.ExplorerTypes.group({ _propInfo })
const _merged: { FluxInspect.PropertyInfo } = FluxInspect.ExplorerTypes.merge({ { _propInfo } })
const _nameStrings: FluxInspect.AttributeNameStrings = { nameEmpty = "Empty" }
const _validMsg: string? = FluxInspect.ExplorerTypes.validateAttributeName("Speed", _nameStrings)

const _propAdapter: FluxInspect.PropertyAdapter = {
	properties = function(_id: string): { FluxInspect.PropertyInfo }
		return { _propInfo }
	end,
	get = function(_id: string, _name: string): FluxInspect.Value
		return "Workspace"
	end,
	Destroy = function(_self: any) end,
}

const _searchOpts: FluxInspect.SearchOptions = { limit = 50, live = false }
const _delta: FluxInspect.TreeDelta = {
	parentId = _rootId,
	added = { _node },
	removed = {},
	updated = {},
	full = false,
}
const _explorerAdapter: FluxInspect.ExplorerAdapter = {
	roots = Flux.signal({ _node }),
	searchAsync = function(
		_query: string,
		_options: FluxInspect.SearchOptions?
	): ({ FluxInspect.ExplorerNode }, boolean)
		return {}, false
	end,
	properties = _propAdapter,
	Destroy = function(_self: any) end,
}

-- Idiomatic class-style adapters with `function MyAdapter:Destroy()` conform to PropertyAdapter / ExplorerAdapter.
type MyPropAdapter = {
	properties: (id: string) -> { FluxInspect.PropertyInfo },
	get: (id: string, name: string) -> FluxInspect.Value,
	Destroy: (self: MyPropAdapter) -> (),
}
const MyProp = {} :: MyPropAdapter
function MyProp:Destroy() end
const _idiomaticProp: FluxInspect.PropertyAdapter = MyProp

type MyExplorerAdapter = {
	roots: Flux.Node<{ FluxInspect.ExplorerNode }>,
	Destroy: (self: MyExplorerAdapter) -> (),
}
const MyExplorer = {} :: MyExplorerAdapter
function MyExplorer:Destroy() end
const _idiomaticExplorer: FluxInspect.ExplorerAdapter = MyExplorer

-- Live InstanceTree and InstanceProperties adapters.
const _treePropOpts: FluxInspect.InstancePropertiesTreeOptions = { interval = 0.5 }
const _treeOpts: FluxInspect.InstanceTreeOptions = { root = workspace, properties = true, active = false }
const _treeWithPropOpts: FluxInspect.InstanceTreeOptions = { root = workspace, properties = _treePropOpts }
const _treeAdapter: FluxInspect.InstanceTreeAdapter = FluxInspect.InstanceTree.adapter(_treeOpts)
const _destroyTree: (self: any) -> () = _treeAdapter.Destroy
const _cleanTree: Flux.Cleanable = _treeAdapter
const _treeChildren: (id: string) -> { FluxInspect.ExplorerNode } = _treeAdapter.children
const _treeSearchVersion: Flux.Node<number> = _treeAdapter.searchVersion
const _treePath: (id: string) -> string? = _treeAdapter.path
const _treeSort: (a: FluxInspect.ExplorerNode, b: FluxInspect.ExplorerNode) -> boolean = _treeAdapter.sort
const _treeWatch: (id: string, changed: () -> ()) -> () -> () = _treeAdapter.watch
const _treeWatchDelta: (id: string, onDelta: (delta: FluxInspect.TreeDelta) -> ()) -> () -> () = _treeAdapter.watchDelta
const _treeSetSearchPaused: (paused: boolean) -> () = _treeAdapter.setSearchPaused
const _hits: { FluxInspect.ExplorerNode }, _capped: boolean = _treeAdapter.search("Part", _searchOpts)
const _searchAsync: (query: string, options: FluxInspect.SearchOptions?) -> ({ FluxInspect.ExplorerNode }, boolean) =
	_treeAdapter.searchAsync
const _treeOnSelect: (ids: { string }) -> () = _treeAdapter.onSelect
const _treeProps: FluxInspect.InstancePropertiesAdapter = assert(_treeAdapter.properties)
const _treePropsBase = _treeAdapter.properties :: FluxInspect.PropertyAdapter
const _treeSetOk: boolean, _treeSetWhy: string? = _treeProps.set({ "1" }, "Name", "Renamed")
const _customProps = FluxInspect.InstanceTree.adapter({
	root = workspace,
	properties = function(_lookup: (id: string) -> Instance?): FluxInspect.PropertyAdapter
		return _propAdapter
	end,
})
const _propsOpts: FluxInspect.InstancePropertiesOptions = {
	categories = { "Data" },
	instance = function(_id: string): Instance?
		return workspace
	end,
	watchLimit = 10,
	set = function(): (boolean, string?)
		return true, nil
	end,
	setAttribute = function(): (boolean, string?)
		return true, nil
	end,
}
const _propsAdapter: FluxInspect.InstancePropertiesAdapter = FluxInspect.InstanceProperties.adapter(_propsOpts)
const _propsSetActive: (active: boolean) -> () = _propsAdapter.setActive
const _destroyProps: (self: unknown) -> () = _propsAdapter.Destroy
const _cleanProps: Flux.Cleanable = _propsAdapter
const _propsWatch: (id: string, changed: (name: string?) -> ()) -> () -> () = _propsAdapter.watch
const _propsSet: (ids: { string }, name: string, value: FluxInspect.Value) -> (boolean, string?) = _propsAdapter.set
const _propsDefault: (id: string, name: string) -> (boolean, FluxInspect.Value) = _propsAdapter.default
const _propsFallback: (id: string, name: string) -> FluxInspect.Value = _propsAdapter.fallback
const _propsAttributes: (id: string) -> { [string]: FluxInspect.Value } = _propsAdapter.attributes
const _propsSetAttr: (ids: { string }, name: string, value: FluxInspect.Value) -> (boolean, string?) =
	_propsAdapter.setAttribute
const _propsRenameAttr: (ids: { string }, from: string, to: string) -> (boolean, string?) =
	_propsAdapter.renameAttribute
const _propsTags: (id: string) -> { string } = _propsAdapter.tags
const _propsAddTag: (ids: { string }, tag: string) -> (boolean, string?) = _propsAdapter.addTag
const _propsRemoveTag: (ids: { string }, tag: string) -> (boolean, string?) = _propsAdapter.removeTag
const _propsResolve: (id: string) -> Instance? = _propsAdapter.resolve
const _propsDescribe: (value: FluxInspect.Value) -> string = _propsAdapter.describe
const _propsLabel: (id: string) -> (string, string?) = _propsAdapter.label
Flux.dispose(_treeAdapter)
Flux.dispose(_propsAdapter)

const _keep = {
	_ns :: any,
	_flux,
	_count,
	_compatColor,
	_asset,
	_bounds,
	_codec,
	_parts,
	_flags,
	_editable,
	_typed,
	_formatted,
	_okParse,
	_parsedVal,
	_def,
	_eq,
	_look,
	_finiteCf,
	_phys,
	_rootId,
	_arranged,
	_group,
	_groups,
	_merged,
	_validMsg,
	_explorerAdapter,
	_idiomaticProp,
	_idiomaticExplorer,
	_treeWithPropOpts,
	_treeAdapter,
	_destroyTree,
	_cleanTree,
	_treeChildren,
	_treeSearchVersion,
	_treePath,
	_treeSort,
	_treeWatch,
	_treeWatchDelta,
	_treeSetSearchPaused,
	_hits,
	_capped,
	_treeOnSelect,
	_treePropsBase,
	_treeSetOk,
	_treeSetWhy,
	_customProps,
	_searchAsync,
	_delta,
	_propsAdapter,
	_propsSetActive,
	_destroyProps,
	_cleanProps,
	_propsWatch,
	_propsSet,
	_propsDefault,
	_propsFallback,
	_propsAttributes,
	_propsSetAttr,
	_propsRenameAttr,
	_propsTags,
	_propsAddTag,
	_propsRemoveTag,
	_propsResolve,
	_propsDescribe,
	_propsLabel,
}
const _expBase: FluxInspect.ExplorerAdapterBase = _treeAdapter
const _expFull: FluxInspect.ExplorerAdapter = _treeAdapter
const _propBase: FluxInspect.PropertyAdapterBase = _propsAdapter
const _propFull: FluxInspect.PropertyAdapter = _propsAdapter
const _ = { _keep, _expBase, _expFull, _propBase, _propFull }

return nil
