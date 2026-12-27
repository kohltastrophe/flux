--!strict
--!optimize 2
-- Bare-Luau compatibility smoke suite for FluxInspect (runs directly under `luau` without sert mocks).

assert(
	game == nil
		and workspace == nil
		and Instance == nil
		and Enum == nil
		and Color3 == nil
		and Vector2 == nil
		and Vector3 == nil
		and CFrame == nil
		and UDim == nil
		and UDim2 == nil
		and Rect == nil
		and NumberRange == nil
		and NumberSequence == nil
		and ColorSequence == nil
		and Font == nil
		and TweenInfo == nil
		and task == nil,
	"standalone smoke suite must run with zero Roblox globals"
)

const FluxInspect = require("../src")
const Flux = FluxInspect.Flux
const ValueTypes = FluxInspect.ValueTypes
const ExplorerTypes = FluxInspect.ExplorerTypes
const InstanceTree = FluxInspect.InstanceTree
const InstanceProperties = FluxInspect.InstanceProperties

assert(Flux.Compat.isRoblox == false, "standalone runs with isRoblox == false")
assert(Flux.Clock.isManual() == true, "Clock defaults to manual outside Roblox")

-- ValueTypes: scalar codecs and pure-Luau helpers work cleanly outside Roblox.
assert(ValueTypes.editable({ kind = "boolean" }) == true)
assert(ValueTypes.editable({ kind = "string" }) == true)
assert(ValueTypes.editable({ kind = "number" }) == true)
assert(ValueTypes.editable({ kind = "ContentId" }) == true)
assert(ValueTypes.editable({ kind = "Content" }) == true)
assert(ValueTypes.editable({ kind = "ProtectedString" }) == false)

assert(ValueTypes.format(42) == "42")
assert(ValueTypes.format(-0) == "0")
assert(ValueTypes.format(0 / 0) == "nan")
assert(ValueTypes.format(true) == "true")
assert(ValueTypes.format(nil, { kind = "Instance" }) == "None")
assert(ValueTypes.format(nil, { kind = "PhysicalProperties" }) == "Default")

const okNum, parsedNum = ValueTypes.parse(" 12.5 ", ValueTypes.typeFor("float"))
assert(okNum == true and parsedNum == 12.5)
const okInt, parsedInt = ValueTypes.parse("-7", ValueTypes.typeFor("int"))
assert(okInt == true and parsedInt == -7)
const okBool, parsedBool = ValueTypes.parse("yes", ValueTypes.typeFor("bool"))
assert(okBool == true and parsedBool == true)
const okStr, parsedStr = ValueTypes.parse("hello", { kind = "string", maxLength = 10 })
assert(okStr == true and parsedStr == "hello")
const okAsset, parsedAsset = ValueTypes.parse("12345", { kind = "ContentId" })
assert(okAsset == true and parsedAsset == "rbxassetid://12345")
const okContent, parsedContent = ValueTypes.parse("99", { kind = "Content" })
assert(okContent == true and (parsedContent :: any).Uri == "rbxassetid://99")
assert((ValueTypes.content("rbxassetid://42") :: any).Uri == "rbxassetid://42")
assert((ValueTypes.content("") :: any).Uri == nil)
assert(ValueTypes.equal(0 / 0, 0 / 0) == true)
assert(ValueTypes.color("#ff0000") == nil, "color() returns nil cleanly outside Roblox")

-- Unavailable datatype helpers blame the caller (not ValueTypes/init.luau or ValueTypes/Codecs.luau).
const okFontErr, fontErr = pcall(function()
	ValueTypes.fontOf("not a font")
end)
assert(okFontErr == false, "fontOf throws outside Roblox when Font/Enum are unavailable")
assert(
	string.find(tostring(fontErr), "standalone.luau", 1, true) ~= nil
		and string.find(tostring(fontErr), "Codecs.luau", 1, true) == nil
		and string.find(tostring(fontErr), "ValueTypes/init.luau", 1, true) == nil,
	`fontOf error must blame caller, got: {tostring(fontErr)}`
)
const okPhysErr, physErr = pcall(function()
	ValueTypes.physicsStart(nil)
end)
assert(okPhysErr == false, "physicsStart throws outside Roblox when PhysicalProperties is unavailable")
assert(
	string.find(tostring(physErr), "standalone.luau", 1, true) ~= nil
		and string.find(tostring(physErr), "Codecs.luau", 1, true) == nil
		and string.find(tostring(physErr), "ValueTypes/init.luau", 1, true) == nil,
	`physicsStart error must blame caller, got: {tostring(physErr)}`
)

const cframeCases: { { name: string, call: () -> () } } = {
	{
		name = "isFinite",
		call = function()
			ValueTypes.CFrame.isFinite(nil :: any)
		end,
	},
	{
		name = "lookAt",
		call = function()
			ValueTypes.CFrame.lookAt(nil :: any, nil :: any)
		end,
	},
	{
		name = "withPosition",
		call = function()
			ValueTypes.CFrame.withPosition(nil :: any, nil :: any)
		end,
	},
	{
		name = "withOrientation",
		call = function()
			ValueTypes.CFrame.withOrientation(nil :: any, nil :: any)
		end,
	},
	{
		name = "withLook",
		call = function()
			ValueTypes.CFrame.withLook(nil :: any, nil :: any)
		end,
	},
	{
		name = "withRight",
		call = function()
			ValueTypes.CFrame.withRight(nil :: any, nil :: any)
		end,
	},
	{
		name = "withUp",
		call = function()
			ValueTypes.CFrame.withUp(nil :: any, nil :: any)
		end,
	},
	{
		name = "orthonormalize",
		call = function()
			ValueTypes.CFrame.orthonormalize(nil :: any, nil :: any, nil :: any)
		end,
	},
}
for _, case in cframeCases do
	const okCfErr, cfErr = pcall(case.call)
	assert(okCfErr == false, `ValueTypes.CFrame.{case.name} must throw outside Roblox`)
	const cfMsg = tostring(cfErr)
	assert(
		string.find(cfMsg, "[FluxInspect] ValueTypes: Datatype unavailable outside Roblox", 1, true) ~= nil,
		`ValueTypes.CFrame.{case.name} error message mismatch: {cfMsg}`
	)
	assert(
		string.find(cfMsg, "standalone.luau", 1, true) ~= nil and string.find(cfMsg, "CFrame.luau", 1, true) == nil,
		`ValueTypes.CFrame.{case.name} error must blame caller, got: {cfMsg}`
	)
end

-- All 12 Flux.Compat datatypes plus Roblox-only datatypes report unavailability cleanly instead of crashing.
const unavailableKinds = {
	"Vector2",
	"Vector3",
	"CFrame",
	"Color3",
	"UDim",
	"UDim2",
	"Rect",
	"NumberRange",
	"NumberSequence",
	"ColorSequence",
	"Font",
	"TweenInfo",
	"Axes",
	"BrickColor",
	"DateTime",
	"EnumItem",
	"Faces",
	"Path2DControlPoint",
	"PhysicalProperties",
	"Ray",
	"Region3",
	"Region3int16",
	"SecurityCapabilities",
	"Vector2int16",
	"Vector3int16",
}
for _, kind in unavailableKinds do
	const vt = ValueTypes.typeFor(kind)
	assert(ValueTypes.editable(vt) == false, `{kind} must not be editable outside Roblox`)
	assert(ValueTypes.typed(vt) == false, `{kind} must not be typed outside Roblox`)
	const ok, reason = ValueTypes.parse("1, 2, 3", vt)
	assert(ok == false and reason == "Datatype unavailable outside Roblox", `{kind} parse: {tostring(reason)}`)
	assert(ValueTypes.default(vt) == nil, `{kind} default must be nil outside Roblox`)
end

-- ExplorerTypes: Explorer and PropertySheet contract helpers run purely in Luau.
const nodes: { FluxInspect.ExplorerNode } = {
	{ id = "2", name = "Beta", className = "Folder" },
	{ id = "1", name = "Alpha", className = "Part" },
	{ id = "3", name = "Cam", className = "Camera" },
}
const arranged = ExplorerTypes.arrange(nodes, {
	hidden = function(node)
		return node.className == "Camera"
	end,
	sort = function(a, b)
		return a.name < b.name
	end,
})
assert(#arranged == 2 and arranged[1].name == "Alpha" and arranged[2].name == "Beta")
const merged = ExplorerTypes.merge({
	{
		{ name = "Name", category = "Data", type = { kind = "string" } },
		{ name = "Opacity", category = "Appearance", type = { kind = "number", min = 0, max = 10 } },
	},
	{
		{ name = "Name", category = "Data", type = { kind = "string" } },
		{ name = "Opacity", category = "Appearance", type = { kind = "number", min = 2, max = 8 } },
	},
})
assert(#merged == 2 and merged[2].type.min == 2 and merged[2].type.max == 8)
const grouped = ExplorerTypes.group(merged)
assert(#grouped == 2 and grouped[1].category == "Appearance" and grouped[2].category == "Data")
assert(ExplorerTypes.validateAttributeName("Speed_1") == nil)
assert(ExplorerTypes.validateAttributeName("RBXReserved") ~= nil)

-- Plain-table mock instances for non-Roblox InstanceTree / InstanceProperties paths.
const function makeSignal()
	const listeners: { (...any) -> () } = {}
	return {
		Connect = function(_self: any, fn: (...any) -> ())
			table.insert(listeners, fn)
			return {
				Disconnect = function()
					const index = table.find(listeners, fn)
					if index ~= nil then
						table.remove(listeners, index)
					end
				end,
			}
		end,
		Once = function(self: any, fn: (...any) -> ())
			local conn: any = nil
			conn = self:Connect(function(...: any)
				if conn ~= nil then
					conn:Disconnect()
				end
				fn(...)
			end)
			return conn
		end,
		Fire = function(_self: any, ...: any)
			for _, fn in table.clone(listeners) do
				fn(...)
			end
		end,
	}
end

const function makeNode(name: string, className: string, parent: any?): any
	const children: { any } = {}
	const attrs: { [string]: any } = {}
	const tags: { string } = {}
	const propSignals: { [string]: any } = {}
	const node: any = {
		Name = name,
		ClassName = className,
		Parent = parent,
		ChildAdded = makeSignal(),
		ChildRemoved = makeSignal(),
		DescendantRemoving = makeSignal(),
		Destroying = makeSignal(),
		Changed = makeSignal(),
		AttributeChanged = makeSignal(),
	}
	function node:GetChildren()
		return table.clone(children)
	end
	function node:GetDescendants()
		const out: { any } = {}
		const function walk(container: any)
			for _, child in container:GetChildren() do
				table.insert(out, child)
				walk(child)
			end
		end
		walk(self)
		return out
	end
	function node:FindFirstChildWhichIsA(_className: string)
		return children[1]
	end
	function node:IsDescendantOf(ancestor: any): boolean
		local current = self.Parent
		while current ~= nil do
			if current == ancestor then
				return true
			end
			current = current.Parent
		end
		return false
	end
	function node:IsA(target: string): boolean
		return self.ClassName == target
	end
	function node:GetPropertyChangedSignal(prop: string)
		if propSignals[prop] == nil then
			propSignals[prop] = makeSignal()
		end
		return propSignals[prop]
	end
	function node:GetAttributes()
		return table.clone(attrs)
	end
	function node:GetAttribute(attrName: string)
		return attrs[attrName]
	end
	function node:SetAttribute(attrName: string, value: any)
		attrs[attrName] = value
		self.AttributeChanged:Fire(attrName)
	end
	function node:GetTags()
		return table.clone(tags)
	end
	function node:AddTag(tag: string)
		if table.find(tags, tag) == nil then
			table.insert(tags, tag)
		end
	end
	function node:RemoveTag(tag: string)
		const index = table.find(tags, tag)
		if index ~= nil then
			table.remove(tags, index)
		end
	end
	function node:GetFullName(): string
		return if self.Parent ~= nil then `{self.Parent:GetFullName()}.{self.Name}` else self.Name
	end
	if parent ~= nil then
		table.insert(parent._children, node)
		parent.ChildAdded:Fire(node)
	end
	node._children = children
	return node
end

const mockRoot = makeNode("Root", "Folder", nil)
const mockFolder = makeNode("FolderA", "Folder", mockRoot)
const mockLeaf = makeNode("LeafPart", "Part", mockFolder)

-- InstanceProperties non-Roblox path, including `default` when `Instance == nil` and `:Destroy()`.
assert(#InstanceProperties.reflect("Part") == 0)
const byId: { [string]: any } = { leaf = mockLeaf }
const propsAdapter = InstanceProperties.adapter({
	instance = function(id: string): Instance?
		return byId[id]
	end,
})
assert(#propsAdapter.properties("leaf") == 0)
assert(propsAdapter.get("leaf", "Name") == "LeafPart")
const hasDefault, defaultVal = (propsAdapter.default :: any)("leaf", "Transparency")
assert(hasDefault == false and defaultVal == nil, "InstanceProperties.default must not crash when Instance == nil")
const okAttr = (propsAdapter.setAttribute :: any)({ "leaf" }, "Rank", 3)
assert(okAttr == true and (propsAdapter.attributes :: any)("leaf").Rank == 3)
const okTag = (propsAdapter.addTag :: any)({ "leaf" }, "Hero")
assert(okTag == true and (propsAdapter.tags :: any)("leaf")[1] == "Hero")
propsAdapter:Destroy()
propsAdapter:Destroy() -- idempotent

-- InstanceTree non-Roblox path, synchronous `search` inside `Flux.computed`, `searchAsync` tracking guard, and `:Destroy()`.
const tree = InstanceTree.adapter({
	root = mockRoot,
	properties = true,
})
const rootRows = tree.roots:peek()
assert(#rootRows == 1 and rootRows[1].name == "FolderA" and rootRows[1].branch == true)
const folderId = tree.id(mockFolder) :: string
const childRows = (tree.children :: any)(folderId)
assert(#childRows == 1 and childRows[1].name == "LeafPart")
assert((tree.path :: any)(childRows[1].id) == "FolderA")

const treePropDefaultOk, treePropDefaultVal = ((tree.properties :: any).default)("i2", "Transparency")
assert(treePropDefaultOk == false and treePropDefaultVal == nil)

local computedHits: { FluxInspect.ExplorerNode } = {}
local asyncGuarded = false
const computedScope = Flux.scope(function()
	const query = Flux.signal("LeafPart")
	const derived = Flux.computed(function()
		return (tree.search :: any)(query())
	end)
	computedHits = derived()
	const badDerived = Flux.computed(function()
		const ok, err = pcall(tree.searchAsync :: any, "LeafPart")
		if not ok and string.find(tostring(err), "reactive computation", 1, true) ~= nil then
			asyncGuarded = true
		end
		return ok
	end)
	assert(badDerived() == false)
end)
assert(#computedHits == 1 and computedHits[1].name == "LeafPart")
assert(asyncGuarded == true, "searchAsync must throw inside Flux.computed")
computedScope:Destroy()

-- Direct Flux.cleanup / Flux.dispose integration via :Destroy().
const cleanupScope = Flux.scope(function()
	Flux.cleanup(tree)
end)
cleanupScope:Destroy()
tree:Destroy() -- idempotent after scope disposal

const disposeProps = InstanceProperties.adapter({
	instance = function(id: string): Instance?
		return byId[id]
	end,
})
Flux.dispose(disposeProps)
disposeProps:Destroy() -- idempotent

print("standalone inspect ok")
