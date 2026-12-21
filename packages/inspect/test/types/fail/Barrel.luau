--!strict
--[[
	Compile-fail checks for the FluxInspect barrel and sub-modules. Lint requires a type error on each marked line.
]]

const FluxInspect = require("../../../src")

-- Touch a real export first so missing-key checks stay active across large barrel tables.
const _missingVT = FluxInspect.ValueTypes.nonexistent -- expect-error: ValueTypes has no such export
const _missing = FluxInspect.nonexistent -- expect-error: barrel has no such export
const _noCompat = FluxInspect.Compat -- expect-error: Compat was removed; use Flux.Compat
const _noTesting = FluxInspect.Testing -- expect-error: Testing is internal to test suites
const _noPropertySections = FluxInspect.PropertySections -- expect-error: merged into ExplorerTypes
const _noDefine = FluxInspect.ValueTypes.define -- expect-error: define was removed
const _noTopLookAt = FluxInspect.ValueTypes.lookAt -- expect-error: moved to ValueTypes.CFrame.lookAt
const _badTypeFor = FluxInspect.ValueTypes.typeFor(123) -- expect-error: name must be a string
const _badEditable = FluxInspect.ValueTypes.editable({ kind = 123 }) -- expect-error: kind must be a string
const _badAsset: FluxInspect.AssetKind = "video" -- expect-error: AssetKind excludes "video"
const _badArrange = FluxInspect.ExplorerTypes.arrange({}, { showHidden = "yes" }) -- expect-error: showHidden is a boolean
const _badArrangeRet: string = FluxInspect.ExplorerTypes.arrange({}) -- expect-error: arrange returns { ExplorerNode }
const _badValidate = FluxInspect.ExplorerTypes.validateAttributeName(5) -- expect-error: attribute name is a string
const _badGroup: FluxInspect.PropertySectionGroup = { category = "Data", properties = {} } -- expect-error: group uses items, not properties
const _badTree = FluxInspect.InstanceTree.adapter({}) -- expect-error: root is required
const _badProps = FluxInspect.InstanceProperties.adapter({}) -- expect-error: instance lookup is required
const _badBounds: FluxInspect.Bounds = { min = "nope" } -- expect-error: Bounds.min must be a number
const _badWatchLimit: FluxInspect.InstancePropertiesOptions = {
	instance = function()
		return nil
	end,
	watchLimit = "many", -- expect-error: watchLimit must be a number
}
const _leakedProps: FluxInspect.InstanceTreeProps = nil :: any -- expect-error: *Props aliases are not exported from the barrel
const _treeAdapter: FluxInspect.InstanceTreeAdapter = FluxInspect.InstanceTree.adapter({ root = workspace })
const _oldTreeDestroy = _treeAdapter.destroy -- expect-error: adapters use :Destroy(), not .destroy
const _propsAdapter: FluxInspect.InstancePropertiesAdapter = FluxInspect.InstanceProperties.adapter({
	instance = function()
		return nil
	end,
})
const _oldPropsDestroy = _propsAdapter.destroy -- expect-error: adapters use :Destroy(), not .destroy
const _noSearchPaged = _treeAdapter.searchPaged -- expect-error: searchPaged was folded into search/searchAsync

return nil
