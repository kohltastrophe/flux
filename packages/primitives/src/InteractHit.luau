--!strict
--!optimize 2
--[[
Internal hit-testing, GUI-surface geometry, and safe signal/property helpers shared by `Interact`.
]]

const Flux = require("./Flux")
const PluginHost = require("./PluginHost")

const Enum = Flux.Compat.Enum
const HAS_INPUT_SINK = (Enum :: any) ~= nil and (Enum :: any).InputSink ~= nil
const EMPTY_GUI_LIST: { GuiObject } = table.freeze({}) :: any
const pluginGuiOf = PluginHost.of

local memoToken: any = nil
local memoRoot: Instance? = nil
local memoX, memoY = 0, 0
local memoList: { GuiObject } = EMPTY_GUI_LIST
local memoClearScheduled = false

const function clearMemo()
	memoClearScheduled = false
	memoToken, memoRoot, memoList = nil, nil, EMPTY_GUI_LIST
end

const function clearMemoFor(root: Instance?)
	if root ~= nil and memoRoot == root then
		clearMemo()
	end
end

const function scheduleClearMemo()
	if not memoClearScheduled then
		memoClearScheduled = true
		Flux.Clock.defer(clearMemo)
	end
end

const function getService(name: string): any
	if game == nil then
		return nil
	end
	const ok, svc = pcall(game.GetService, game, name)
	return if ok then svc else nil
end

const function menuOpen(env: { GuiService: any }?): boolean
	return env ~= nil and env.GuiService.MenuIsOpen == true
end

const function guiInset(env: { GuiService: any }?): (number, number)
	if env ~= nil then
		const ok, inset = pcall(env.GuiService.GetGuiInset, env.GuiService)
		if ok and inset ~= nil then
			return inset.X, inset.Y
		end
	end
	return 0, 0
end

const function pointIn(x: number, y: number, object: GuiObject): boolean
	const position, size = object.AbsolutePosition, object.AbsoluteSize
	return x >= position.X and x <= position.X + size.X and y >= position.Y and y <= position.Y + size.Y
end

const function guisAt(root: any, x: number, y: number): { GuiObject }?
	const ok, list = pcall(root.GetGuiObjectsAtPosition, root, x, y)
	return if ok then list else nil
end

const function isClass(root: any, className: string): boolean
	const ok, res = pcall(root.IsA, root, className)
	return ok and res == true
end

const function findAncestor(object: any, className: string): any
	return object:FindFirstAncestorWhichIsA(className)
end

const function getProp(object: any, prop: string): any
	return object[prop]
end

const function readProp(object: any, prop: string): (boolean, any)
	return pcall(getProp, object, prop)
end

const function connectSignal(object: any, signalName: string, handler: (...any) -> ()): RBXScriptConnection?
	const sig = object[signalName]
	return if sig ~= nil then sig:Connect(handler) else nil
end

const function tryConnect(object: any, signalName: string, handler: (...any) -> ()): RBXScriptConnection?
	const ok, conn = pcall(connectSignal, object, signalName, handler)
	return if ok then conn else nil
end

const function connectProperty(object: any, prop: string, handler: () -> ()): RBXScriptConnection
	return object:GetPropertyChangedSignal(prop):Connect(handler)
end

const function tryConnectProperty(object: any, prop: string, handler: () -> ()): RBXScriptConnection?
	const ok, conn = pcall(connectProperty, object, prop, handler)
	return if ok then conn else nil
end

const function is3DCollector(root: any): boolean
	return isClass(root, "BillboardGui") or isClass(root, "SurfaceGuiBase")
end

const isPluginGui = PluginHost.isPluginGui

const function isViewport2D(object: any): boolean
	if object == nil then
		return false
	end
	if isClass(object, "LayerCollector") then
		return not is3DCollector(object)
	end
	const ok, collector = pcall(findAncestor, object, "LayerCollector")
	if ok and collector ~= nil and is3DCollector(collector) then
		return false
	end
	return true
end

const function inPluginGui(object: any): boolean
	return pluginGuiOf(object) ~= nil
end

const function menuBlocks(env: { GuiService: any }?, object: any): boolean
	return menuOpen(env) and not inPluginGui(object)
end

const function find3DCollector(object: any): any
	const ok, collector = pcall(findAncestor, object, "LayerCollector")
	if ok and collector ~= nil and is3DCollector(collector) then
		return collector
	end
	return nil
end

const function is3DVisible(object: any, collector: any): boolean
	if collector == nil then
		return false
	end
	if game ~= nil and typeof(collector) == "Instance" and not (collector :: Instance):IsDescendantOf(game) then
		return false
	end
	const okEnabled, enabled = readProp(collector, "Enabled")
	if okEnabled and enabled == false then
		return false
	end
	local cur = object
	while cur ~= nil and cur ~= collector do
		if isClass(cur, "GuiObject") then
			const okVis, vis = readProp(cur, "Visible")
			if okVis and vis == false then
				return false
			end
		end
		const okParent, parent = readProp(cur, "Parent")
		if not okParent then
			break
		end
		cur = parent
	end
	return true
end

const function hitRoot(object: GuiObject): Instance?
	const collector = object:FindFirstAncestorWhichIsA("LayerCollector")
	if collector ~= nil and is3DCollector(collector) then
		return nil
	end
	return object:FindFirstAncestorWhichIsA("BasePlayerGui") or collector
end

const function hits(root: Instance, x: number, y: number, token: any?): { GuiObject }?
	if token ~= nil and token == memoToken and root == memoRoot and x == memoX and y == memoY then
		return memoList
	end
	const list = guisAt(root, x, y)
	if list ~= nil and token ~= nil then
		memoToken, memoRoot, memoX, memoY, memoList = token, root, x, y, list
		scheduleClearMemo()
	end
	return list
end

const function hasActiveInputSink(gui: any): boolean
	if not HAS_INPUT_SINK then
		return false
	end
	const okSink, sink = readProp(gui, "InputSink")
	return okSink and sink ~= nil and sink.Value ~= 0
end

const function isInteractable(gui: any): boolean
	if typeof(gui) == "Instance" then
		local cur: Instance? = gui
		while cur ~= nil do
			if cur:IsA("LayerCollector") then
				break
			end
			if cur:IsA("GuiObject") and cur.Interactable == false then
				return false
			end
			cur = cur.Parent
		end
		return true
	end
	local cur: any = gui
	while cur ~= nil do
		if isClass(cur, "LayerCollector") then
			break
		end
		const okInt, interactable = readProp(cur, "Interactable")
		if okInt and interactable == false then
			return false
		end
		const okParent, parent = readProp(cur, "Parent")
		if not okParent then
			break
		end
		cur = parent
	end
	return true
end

const function blocksInput(gui: GuiObject): boolean
	if gui.Active ~= true and not hasActiveInputSink(gui) then
		return false
	end
	return isInteractable(gui)
end

const function claims(gui: GuiObject, object: GuiObject, within: boolean): boolean
	if within and gui:IsDescendantOf(object) then
		return false
	end
	return blocksInput(gui)
end

const function scan(list: { GuiObject }, object: GuiObject, within: boolean): (boolean, boolean)
	local claimed = false
	for _, gui in list do
		if gui == object then
			return true, claimed
		elseif not claimed and claims(gui, object, within) then
			claimed = true
		end
	end
	return false, claimed
end

const function isClaimedOnRoot(
	root: Instance?,
	x: number,
	y: number,
	object: GuiObject,
	token: any?,
	within: boolean
): boolean
	if root == nil then
		return false
	end
	const list = hits(root, x, y, token)
	if list == nil then
		return false
	end
	const _, claimed = scan(list, object, within)
	return claimed
end

const function claimedAt(
	env: { GuiService: any }?,
	x: number,
	y: number,
	object: GuiObject,
	token: any?,
	within: boolean
): boolean
	if menuBlocks(env, object) then
		return true
	end
	return isClaimedOnRoot(hitRoot(object), x, y, object, token, within)
end

return table.freeze({
	EMPTY_GUI_LIST = EMPTY_GUI_LIST,
	clearMemo = clearMemo,
	clearMemoFor = clearMemoFor,
	getService = getService,
	menuOpen = menuOpen,
	guiInset = guiInset,
	pointIn = pointIn,
	guisAt = guisAt,
	isClass = isClass,
	readProp = readProp,
	tryConnect = tryConnect,
	tryConnectProperty = tryConnectProperty,
	is3DCollector = is3DCollector,
	isPluginGui = isPluginGui,
	isViewport2D = isViewport2D,
	inPluginGui = inPluginGui,
	menuBlocks = menuBlocks,
	find3DCollector = find3DCollector,
	is3DVisible = is3DVisible,
	hitRoot = hitRoot,
	hits = hits,
	hasActiveInputSink = hasActiveInputSink,
	isInteractable = isInteractable,
	blocksInput = blocksInput,
	scan = scan,
	isClaimedOnRoot = isClaimedOnRoot,
	claimedAt = claimedAt,
})
