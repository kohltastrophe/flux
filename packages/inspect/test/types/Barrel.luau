--!strict
--[[
	Compile-time checks: the barrel types every path and type alias it exports (`Flux`, `ValueTypes`,
	`ExplorerTypes`, `InstanceTree`, `InstanceProperties`, and `Namespace`). `fail/Barrel.luau` checks that bad input
	errors.
]]

const Flux = require("../../src/Flux")
const FluxInspect = require("../../src")

const CFrame = Flux.Compat.CFrame
const Vector3 = Flux.Compat.Vector3

const _ns: FluxInspect.Namespace = FluxInspect
const _flux: Flux.Namespace = FluxInspect.Flux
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
	get = function(_id: string, _name: string): any
		return "Workspace"
	end,
	Destroy = function(_self: any) end,
}

const _explorerAdapter: FluxInspect.ExplorerAdapter = {
	roots = Flux.signal({ _node }),
	searchAsync = function(_query: string): { FluxInspect.ExplorerNode }
		return {}
	end,
	properties = _propAdapter,
	Destroy = function(_self: any) end,
}

-- Live InstanceTree and InstanceProperties adapters.
const _treeOpts: FluxInspect.InstanceTreeOptions = { root = workspace, properties = true }
const _treeWithPropOpts: FluxInspect.InstanceTreeOptions = { root = workspace, properties = { interval = 0.5 } }
const _treeAdapter: FluxInspect.InstanceTreeAdapter = FluxInspect.InstanceTree.adapter(_treeOpts)
const _destroyTree: (self: any) -> () = _treeAdapter.Destroy
const _cleanTree: Flux.Cleanable = _treeAdapter
const _searchAsync: ((query: string) -> { FluxInspect.ExplorerNode })? = _treeAdapter.searchAsync
const _propsOpts: FluxInspect.InstancePropertiesOptions = {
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
const _destroyProps: (self: any) -> () = _propsAdapter.Destroy
const _cleanProps: Flux.Cleanable = _propsAdapter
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
	_treeWithPropOpts,
	_treeAdapter,
	_destroyTree,
	_cleanTree,
	_searchAsync,
	_propsAdapter,
	_destroyProps,
	_cleanProps,
}
const _expBase: FluxInspect.ExplorerAdapterBase = _treeAdapter
const _propBase: FluxInspect.PropertyAdapterBase = _propsAdapter
const _ = { _keep, _expBase, _propBase }

return nil
