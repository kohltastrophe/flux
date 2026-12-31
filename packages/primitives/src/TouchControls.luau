--!strict
--!optimize 2
--[[
Tracks Roblox's touch controls (`TouchGui` and Input Action System `InputBinding.UIButton` controls) and on-screen
keyboard as screen-pixel rectangles so floating UI can avoid overlapping them.

```luau
const areas = TouchControls.areas -- shared node of { Area }, in screen pixels
const keyboard = TouchControls.keyboard -- shared node of Area?, while the keyboard is up
```

[Open Documentation](https://flux.kohl.gg/guide/packages/primitives)
]]

const Flux = require("./Flux")
const Internal = require("./Internal")
const LayerHost = require("./LayerHost")
const Testing = require("./Testing")
const Visible = require("./Visible")

const Vector2 = Flux.Compat.Vector2

--[[
Screen-pixel bounding rectangle (`left`, `top`, `right`, `bottom` edges).

[Open Documentation](https://flux.kohl.gg/api/TouchControls#area)
]]
export type Area = {
	--[[
	Left edge in screen pixels.

	[Open Documentation](https://flux.kohl.gg/api/TouchControls#area)
	]]
	left: number,
	--[[
	Top edge in screen pixels.

	[Open Documentation](https://flux.kohl.gg/api/TouchControls#area)
	]]
	top: number,
	--[[
	Right edge in screen pixels.

	[Open Documentation](https://flux.kohl.gg/api/TouchControls#area)
	]]
	right: number,
	--[[
	Bottom edge in screen pixels.

	[Open Documentation](https://flux.kohl.gg/api/TouchControls#area)
	]]
	bottom: number,
}

const TouchControls = {}

const JUMP = "JumpButton"
const THUMBSTICK = "ThumbstickFrame"
const DYNAMIC = "DynamicThumbstickFrame"
const DYNAMIC_RING = "ThumbstickStart"
const STATIC_CONTROLS = table.freeze({ JUMP, THUMBSTICK })
const POLL_IDLE_SECONDS = 1

const function inc(n: number): number
	return n + 1
end

const function sameArea(a: Area?, b: Area?): boolean
	if a == b then
		return true
	elseif a == nil or b == nil then
		return false
	end
	return a.left == b.left and a.top == b.top and a.right == b.right and a.bottom == b.bottom
end

const function sameAreas(a: { Area }, b: { Area }): boolean
	if a == b then
		return true
	elseif #a ~= #b then
		return false
	end
	for i = 1, #a do
		if not sameArea(a[i], b[i]) then
			return false
		end
	end
	return true
end

const version = Flux.withOwner(nil, function(): Flux.State<number>
	return Flux.signal(0)
end)
const pollSlot = Flux.withOwner(nil, Flux.Clock.slot)
local watchRefCount = 0
local watching = false
local waitingPlayer: Player? = nil
local touchGui: ScreenGui? = nil
const guiConns: { RBXScriptConnection } = {}
const descendantConns: { [Instance]: { RBXScriptConnection } } = {}
const playerGuiConns: { RBXScriptConnection } = {}
const activeCollections: { any } = {}
const watchedRoots: { [Instance]: true } = {}
const bindingConns: { [Instance]: { RBXScriptConnection } } = {}
const bindingButtonConns: { [Instance]: { RBXScriptConnection } } = {}
const trackedBindings: { [Instance]: true } = {}
local waitConn: RBXScriptConnection? = nil

const function bump()
	version:update(inc)
end

const function clearConnMap(map: { [Instance]: { RBXScriptConnection } }, key: Instance)
	const list = map[key]
	if list ~= nil then
		map[key] = nil
		Internal.disconnectList(list)
	end
end

const function clearDescendant(instance: Instance)
	clearConnMap(descendantConns, instance)
end

const function clearTouchGuiConns()
	Internal.disconnectList(guiConns)
	for instance, list in descendantConns do
		Internal.disconnectList(list)
		descendantConns[instance] = nil
	end
end

const function clearBindingButton(binding: Instance)
	clearConnMap(bindingButtonConns, binding)
end

const function clearBinding(binding: Instance)
	trackedBindings[binding] = nil
	clearBindingButton(binding)
	clearConnMap(bindingConns, binding)
end

const function clearAllBindings()
	for binding in table.clone(trackedBindings) do
		clearBinding(binding)
	end
	table.clear(trackedBindings)
end

const function destroyCollections()
	for _, col in activeCollections do
		const okDestroy, destroyFn = Internal.readProp(col, "Destroy")
		if okDestroy and type(destroyFn) == "function" then
			const _ok = pcall(destroyFn, col)
		end
	end
	table.clear(activeCollections)
end

const function readBindingUIButton(binding: Instance): GuiButton?
	const ok, button = Internal.readProp(binding, "UIButton")
	if ok and button ~= nil and Flux.Compat.typeof(button) == "Instance" and (button :: Instance):IsA("GuiButton") then
		return button :: GuiButton
	end
	return nil
end

const function isBindingActive(binding: Instance): boolean
	const parent = binding.Parent
	if parent ~= nil and parent:IsA("InputAction") and not (parent :: any).Enabled then
		return false
	end
	const context = binding:FindFirstAncestorOfClass("InputContext")
	if context ~= nil and not (context :: any).Enabled then
		return false
	end
	return true
end

const function watchBindingButton(binding: Instance)
	clearBindingButton(binding)
	const button = readBindingUIButton(binding)
	if button == nil then
		return
	end
	const list: { RBXScriptConnection } = {
		button:GetPropertyChangedSignal("Visible"):Connect(bump),
		button:GetPropertyChangedSignal("AbsolutePosition"):Connect(bump),
		button:GetPropertyChangedSignal("AbsoluteSize"):Connect(bump),
	}
	local current: Instance? = button.Parent
	while current ~= nil do
		if current:IsA("LayerCollector") then
			table.insert(list, current:GetPropertyChangedSignal("Enabled"):Connect(bump))
			break
		end
		if current:IsA("GuiObject") then
			table.insert(list, current:GetPropertyChangedSignal("Visible"):Connect(bump))
		end
		current = current.Parent
	end
	table.insert(
		list,
		button.AncestryChanged:Connect(function()
			if trackedBindings[binding] ~= nil then
				watchBindingButton(binding)
				bump()
			end
		end)
	)
	bindingButtonConns[binding] = list
end

const function isInsideWatchedRoots(instance: Instance): boolean
	const isDesc = (instance :: any).IsDescendantOf
	if type(isDesc) == "function" then
		for root in watchedRoots do
			const ok, inside = pcall(isDesc, instance, root)
			if ok and inside == true then
				return true
			end
		end
		return false
	end
	local cur: any = (instance :: any).Parent
	while cur ~= nil do
		if watchedRoots[cur] then
			return true
		end
		cur = cur.Parent
	end
	return false
end

local followBinding: (instance: Instance) -> ()
followBinding = function(instance: Instance)
	if not instance:IsA("InputBinding") or trackedBindings[instance] ~= nil then
		return
	end
	trackedBindings[instance] = true
	const list: { RBXScriptConnection } = {}
	Internal.tryConnectProp(instance, "UIButton", function()
		watchBindingButton(instance)
		bump()
	end, list)
	const parent = instance.Parent
	if parent ~= nil and parent:IsA("InputAction") then
		Internal.tryConnectProp(parent, "Enabled", bump, list)
	end
	const context = instance:FindFirstAncestorOfClass("InputContext")
	if context ~= nil then
		Internal.tryConnectProp(context, "Enabled", bump, list)
	end
	table.insert(
		list,
		instance.AncestryChanged:Connect(function()
			if trackedBindings[instance] ~= nil then
				clearBinding(instance)
				if instance.Parent ~= nil and isInsideWatchedRoots(instance) then
					followBinding(instance)
				end
				bump()
			end
		end)
	)
	bindingConns[instance] = list
	watchBindingButton(instance)
end

const function tryAttachBindingCollection(
	container: Instance,
	onAdded: (Instance) -> (),
	onRemoved: (Instance) -> ()
): boolean
	if game == nil or typeof(container) ~= "Instance" then
		return false
	end
	const collectionSvc = Internal.getService("CollectionService")
	if collectionSvc == nil then
		return false
	end
	const okCreate, createFn = Internal.readProp(collectionSvc, "CreateCollection")
	if not (okCreate and type(createFn) == "function") then
		return false
	end
	const okCol, col = pcall(createFn, collectionSvc, "InputBinding", container)
	if not okCol or col == nil then
		return false
	end
	const okDestroy, destroyFn = Internal.readProp(col, "Destroy")
	if not (okDestroy and type(destroyFn) == "function") then
		return false
	end
	const okAdded, addedVal = Internal.readProp(col, "OnAdded")
	const okRemoved, removedVal = Internal.readProp(col, "OnRemoved")
	local okAddConn, addConnect: any = false, nil
	if okAdded and addedVal ~= nil then
		okAddConn, addConnect = Internal.readProp(addedVal, "Connect")
	end
	local okRemConn, remConnect: any = false, nil
	if okRemoved and removedVal ~= nil then
		okRemConn, remConnect = Internal.readProp(removedVal, "Connect")
	end
	if okAddConn and type(addConnect) == "function" and okRemConn and type(remConnect) == "function" then
		const addConn: RBXScriptConnection = (addedVal :: any):Connect(onAdded)
		const remConn: RBXScriptConnection = (removedVal :: any):Connect(onRemoved)
		table.insert(playerGuiConns, addConn)
		table.insert(playerGuiConns, remConn)
		table.insert(activeCollections, col)
		return true
	elseif type(col) == "userdata" then
		const colAny: any = col
		const okBind = pcall(function()
			colAny.OnAdded = onAdded
			colAny.OnRemoved = onRemoved
		end)
		if okBind then
			table.insert(activeCollections, col)
			return true
		end
	end
	const _okDestroy = pcall(destroyFn, col)
	return false
end

const function watchBindingRoot(container: Instance)
	watchedRoots[container] = true
	const function onAdded(descendant: Instance)
		if descendant:IsA("InputBinding") then
			followBinding(descendant)
			bump()
		end
	end
	const function onRemoved(descendant: Instance)
		if trackedBindings[descendant] ~= nil and not isInsideWatchedRoots(descendant) then
			clearBinding(descendant)
			bump()
		end
	end
	const usedCollection = tryAttachBindingCollection(container, onAdded, onRemoved)
	local seeded = false
	if game ~= nil and typeof(container) == "Instance" then
		const okQuery, queried = pcall((container :: any).QueryDescendants, container, "InputBinding")
		if okQuery and type(queried) == "table" then
			seeded = true
			for _, item in queried :: { Instance } do
				followBinding(item)
			end
		end
	end
	if not seeded then
		for _, descendant in container:GetDescendants() do
			if descendant:IsA("InputBinding") then
				followBinding(descendant)
			end
		end
	end
	if not usedCollection then
		table.insert(playerGuiConns, container.DescendantAdded:Connect(onAdded))
		table.insert(
			playerGuiConns,
			container.DescendantRemoving:Connect(function(descendant: Instance)
				if trackedBindings[descendant] ~= nil then
					clearBinding(descendant)
					bump()
				end
			end)
		)
	end
end

const function isTrackedControl(name: string): boolean
	return name == JUMP or name == THUMBSTICK or name == DYNAMIC_RING
end

const function watchPlayer(player: Player)
	if watching then
		return
	end
	const function attach(playerGui: PlayerGui)
		if watching then
			return
		end
		watching = true
		const function adopt(gui: Instance?)
			clearTouchGuiConns()
			touchGui = if gui ~= nil and gui:IsA("ScreenGui") then gui else nil
			const current = touchGui
			if current ~= nil then
				table.insert(guiConns, current:GetPropertyChangedSignal("Enabled"):Connect(bump))
				const function follow(object: Instance)
					if object:IsA("GuiObject") and descendantConns[object] == nil then
						const list = { object:GetPropertyChangedSignal("Visible"):Connect(bump) }
						if isTrackedControl(object.Name) then
							table.insert(list, object:GetPropertyChangedSignal("AbsolutePosition"):Connect(bump))
							table.insert(list, object:GetPropertyChangedSignal("AbsoluteSize"):Connect(bump))
						end
						descendantConns[object] = list
					end
				end
				for _, object in current:GetDescendants() do
					follow(object)
				end
				table.insert(
					guiConns,
					current.DescendantAdded:Connect(function(object: Instance)
						follow(object)
						bump()
					end)
				)
				table.insert(
					guiConns,
					current.DescendantRemoving:Connect(function(object: Instance)
						clearDescendant(object)
						bump()
					end)
				)
			end
			bump()
		end
		adopt(playerGui:FindFirstChild("TouchGui"))
		table.insert(
			playerGuiConns,
			playerGui.ChildAdded:Connect(function(child: Instance)
				if child.Name == "TouchGui" then
					adopt(child)
				end
			end)
		)
		table.insert(
			playerGuiConns,
			playerGui.ChildRemoved:Connect(function(child: Instance)
				if child == touchGui then
					adopt(nil)
				end
			end)
		)
		watchBindingRoot(playerGui)
		const playerScripts = player:FindFirstChild("PlayerScripts")
		if playerScripts ~= nil then
			watchBindingRoot(playerScripts)
		else
			local scriptsConn: RBXScriptConnection? = nil
			scriptsConn = player.ChildAdded:Connect(function(child: Instance)
				if child.Name == "PlayerScripts" then
					if scriptsConn ~= nil then
						scriptsConn:Disconnect()
						scriptsConn = nil
					end
					watchBindingRoot(child)
					bump()
				end
			end)
			table.insert(playerGuiConns, scriptsConn :: RBXScriptConnection)
		end
	end
	const playerGui = player:FindFirstChildOfClass("PlayerGui")
	if playerGui ~= nil then
		attach(playerGui)
		return
	end
	if waitingPlayer == player then
		return
	end
	waitingPlayer = player
	waitConn = player.ChildAdded:Connect(function(child: Instance)
		if child:IsA("PlayerGui") then
			if waitConn ~= nil then
				waitConn:Disconnect()
				waitConn = nil
			end
			if waitingPlayer == player then
				waitingPlayer = nil
			end
			attach(child)
		end
	end)
end

const function watch()
	if watching or game == nil then
		return
	end
	const player = game:GetService("Players").LocalPlayer
	if player == nil then
		return
	end
	watchPlayer(player)
end

const function unwatch()
	clearTouchGuiConns()
	clearAllBindings()
	destroyCollections()
	table.clear(watchedRoots)
	Internal.disconnectList(playerGuiConns)
	if waitConn ~= nil then
		waitConn:Disconnect()
		waitConn = nil
	end
	watching = false
	waitingPlayer = nil
	touchGui = nil
end

const function retainWatch()
	watchRefCount += 1
	pollSlot:cancel()
	watch()
end

const function releaseWatch()
	if watchRefCount > 0 then
		watchRefCount -= 1
	end
	if watchRefCount == 0 and not pollSlot:active() then
		unwatch()
	end
end

const function ensureWatchForRead()
	watch()
	if watchRefCount == 0 and watching then
		pollSlot:delay(POLL_IDLE_SECONDS, function()
			if watchRefCount == 0 then
				unwatch()
			end
		end)
	end
end

const function visible(object: Instance?): GuiObject?
	if object ~= nil and object:IsA("GuiObject") and object.Visible then
		return object
	end
	return nil
end

const function areaOf(object: GuiObject, corner: Vector2): Area
	const at, size = object.AbsolutePosition, object.AbsoluteSize
	return {
		left = at.X + corner.X,
		top = at.Y + corner.Y,
		right = at.X + size.X + corner.X,
		bottom = at.Y + size.Y + corner.Y,
	}
end

const enabledRev = Flux.withOwner(nil, function(): Flux.State<number>
	return Flux.signal(0)
end)
local enabledConn: RBXScriptConnection? = nil

enabledRev:onObserved(function()
	if game ~= nil and enabledConn == nil then
		enabledConn = game:GetService("GuiService"):GetPropertyChangedSignal("TouchControlsEnabled"):Connect(function()
			enabledRev:update(inc)
		end)
	end
end)

enabledRev:onUnobserved(function()
	if enabledConn ~= nil then
		enabledConn:Disconnect()
		enabledConn = nil
	end
end)

const function enabledPeek(): boolean
	if game == nil then
		return true
	end
	return game:GetService("GuiService").TouchControlsEnabled
end

const function enabled(): boolean
	enabledRev:get()
	return enabledPeek()
end

const function readRealAreas(on: boolean): { Area }
	if not on or game == nil then
		return {}
	end
	const corner = game:GetService("GuiService"):GetGuiInset()
	const out: { Area } = {}
	const seen: { [GuiObject]: true } = {}
	const gui = touchGui
	if gui ~= nil and gui.Enabled then
		const frame = visible(gui:FindFirstChild("TouchControlFrame"))
		if frame ~= nil then
			for _, name in STATIC_CONTROLS do
				const control = visible(frame:FindFirstChild(name))
				if control ~= nil and control.AbsoluteSize.X > 0 and control.AbsoluteSize.Y > 0 then
					seen[control] = true
					table.insert(out, areaOf(control, corner))
				end
			end
			const dynamic = visible(frame:FindFirstChild(DYNAMIC))
			const ring = if dynamic then visible(dynamic:FindFirstChild(DYNAMIC_RING)) else nil
			if ring ~= nil and ring.AbsoluteSize.X > 0 and ring.AbsoluteSize.Y > 0 then
				seen[ring] = true
				table.insert(out, areaOf(ring, corner))
			end
		end
	end
	for binding in trackedBindings do
		if isBindingActive(binding) then
			const button = readBindingUIButton(binding)
			if
				button ~= nil
				and seen[button] == nil
				and Visible.now(button)
				and button.AbsoluteSize.X > 0
				and button.AbsoluteSize.Y > 0
			then
				seen[button] = true
				table.insert(out, areaOf(button, corner))
			end
		end
	end
	return out
end

const function areaFromExtent(corner: Vector2, extent: Vector2): Area?
	if extent.X <= 0 or extent.Y <= 0 then
		return nil
	end
	return { left = corner.X, top = corner.Y, right = corner.X + extent.X, bottom = corner.Y + extent.Y }
end

const function readRealKeyboard(): Area?
	if game == nil then
		return nil
	end
	const uis = game:GetService("UserInputService")
	if not uis.OnScreenKeyboardVisible then
		return nil
	end
	return areaFromExtent(uis.OnScreenKeyboardPosition, uis.OnScreenKeyboardSize)
end

--[[
Returns the pixel offset to add to a `GuiObject.AbsolutePosition` when comparing against `Area` rectangles.
Uses `-root.AbsolutePosition` for a `GuiBase2d` host (falling back to `LayerHost.currentRoot()`), `Vector2.zero`
headless or on non-2D hosts, and `GuiService:GetGuiInset()` on the default viewport.

[Open Documentation](https://flux.kohl.gg/api/TouchControls#origin)
]]
function TouchControls.origin(root: Instance?): Vector2
	const resolved = root or LayerHost.currentRoot()
	if resolved ~= nil then
		return if resolved:IsA("GuiBase2d") then -(resolved :: GuiBase2d).AbsolutePosition else Vector2.zero
	end
	if game == nil then
		return Vector2.zero
	end
	return (game:GetService("GuiService"):GetGuiInset())
end

--[[
Reads active touch control bounding rectangles without allocating Flux nodes. Empty under a custom root.

[Open Documentation](https://flux.kohl.gg/api/TouchControls#areasnow)
]]
function TouchControls.areasNow(root: Instance?): { Area }
	const on = enabledPeek()
	const resolved = root or Flux.untrack(LayerHost.currentRoot)
	const display = Flux.untrack(Testing.currentDisplay)
	if display ~= nil and display.touchAreas ~= nil then
		return if on then display.touchAreas else {}
	elseif resolved ~= nil then
		return {}
	end
	ensureWatchForRead()
	return readRealAreas(on)
end

--[[
Reads the active on-screen keyboard rectangle without allocating Flux nodes, or `nil` when hidden or under a custom
root.

[Open Documentation](https://flux.kohl.gg/api/TouchControls#keyboardnow)
]]
function TouchControls.keyboardNow(root: Instance?): Area?
	const resolved = root or Flux.untrack(LayerHost.currentRoot)
	const display = Flux.untrack(Testing.currentDisplay)
	if display ~= nil then
		return display.keyboard
	elseif resolved ~= nil then
		return nil
	end
	return readRealKeyboard()
end

const defaultAreas = Flux.withOwner(nil, function(): Flux.Node<{ Area }>
	return Flux.computed(function(): { Area }
		const on = enabled()
		if LayerHost.root:get() ~= nil then
			return {}
		end
		version:get()
		Flux.Responsive.viewport:get()
		if not on or game == nil then
			return {}
		end
		ensureWatchForRead()
		return readRealAreas(on)
	end, sameAreas)
end)
defaultAreas:onObserved(retainWatch)
defaultAreas:onUnobserved(releaseWatch)

--[[
Shared read-only reactive node tracking active touch control rectangles on the default root.

[Open Documentation](https://flux.kohl.gg/api/TouchControls#areas)
]]
TouchControls.areas = defaultAreas

--[[
Creates a caller-owned `Flux.Node<{ Area }>` tracking active touch control rectangles for `root` (defaulting to the
active `LayerHost` scope root or the default viewport).

[Open Documentation](https://flux.kohl.gg/api/TouchControls#areasfor)
]]
function TouchControls.areasFor(root: Instance?): Flux.Node<{ Area }>
	const resolvedRoot = if root ~= nil then root else LayerHost.scopedRoot()
	const scopedDisplay = Testing.currentDisplaySource()
	if resolvedRoot == nil and scopedDisplay == nil then
		retainWatch()
		const node = Flux.computed(function(): { Area }
			return defaultAreas:get()
		end, sameAreas)
		node:onDestroy(releaseWatch)
		return node
	end
	const holdsWatch = resolvedRoot == nil
	if holdsWatch then
		retainWatch()
	end
	const node = Flux.computed(function(): { Area }
		const on = enabled()
		const display: Testing.DisplayOverride? = if scopedDisplay ~= nil then Flux.read(scopedDisplay) else nil
		if display ~= nil and display.touchAreas ~= nil then
			return if on then display.touchAreas else {}
		elseif resolvedRoot ~= nil or LayerHost.root:get() ~= nil then
			return {}
		end
		return defaultAreas:get()
	end, sameAreas)
	if holdsWatch then
		node:onDestroy(releaseWatch)
	end
	return node
end

const keyboardRev = Flux.withOwner(nil, function(): Flux.State<number>
	return Flux.signal(0)
end)
const keyboardConns: { RBXScriptConnection } = {}

keyboardRev:onObserved(function()
	if game ~= nil and #keyboardConns == 0 then
		const uis = game:GetService("UserInputService")
		const function bumpKeyboard()
			keyboardRev:update(inc)
		end
		table.insert(keyboardConns, uis:GetPropertyChangedSignal("OnScreenKeyboardVisible"):Connect(bumpKeyboard))
		table.insert(keyboardConns, uis:GetPropertyChangedSignal("OnScreenKeyboardPosition"):Connect(bumpKeyboard))
		table.insert(keyboardConns, uis:GetPropertyChangedSignal("OnScreenKeyboardSize"):Connect(bumpKeyboard))
	end
end)

keyboardRev:onUnobserved(function()
	if #keyboardConns > 0 then
		Internal.disconnectList(keyboardConns)
	end
end)

const defaultKeyboard = Flux.withOwner(nil, function(): Flux.Node<Area?>
	return Flux.computed(function(): Area?
		if LayerHost.root:get() ~= nil then
			return nil
		end
		keyboardRev:get()
		return readRealKeyboard()
	end, sameArea)
end)

--[[
Shared read-only reactive node tracking the active on-screen keyboard rectangle on the default root (or `nil` when
closed).

[Open Documentation](https://flux.kohl.gg/api/TouchControls#keyboard)
]]
TouchControls.keyboard = defaultKeyboard

--[[
Creates a caller-owned `Flux.Node<Area?>` tracking the active on-screen keyboard rectangle for `root` (defaulting to
the active `LayerHost` scope root or the default viewport).

[Open Documentation](https://flux.kohl.gg/api/TouchControls#keyboardfor)
]]
function TouchControls.keyboardFor(root: Instance?): Flux.Node<Area?>
	const resolvedRoot = if root ~= nil then root else LayerHost.scopedRoot()
	const scopedDisplay = Testing.currentDisplaySource()
	if resolvedRoot == nil and scopedDisplay == nil then
		return Flux.computed(function(): Area?
			return defaultKeyboard:get()
		end, sameArea)
	end
	return Flux.computed(function(): Area?
		const display: Testing.DisplayOverride? = if scopedDisplay ~= nil then Flux.read(scopedDisplay) else nil
		if display ~= nil then
			return display.keyboard
		elseif resolvedRoot ~= nil or LayerHost.root:get() ~= nil then
			return nil
		end
		return defaultKeyboard:get()
	end, sameArea)
end

Testing.register("TouchControls", {
	watchPlayer = watchPlayer,
	version = function(): number
		return version:peek()
	end,
	trackedBindingCount = function(): number
		local n = 0
		for _ in trackedBindings do
			n += 1
		end
		return n
	end,
	reset = function()
		pollSlot:cancel()
		watchRefCount = 0
		unwatch()
		version:set(0)
		enabledRev:set(0)
		keyboardRev:set(0)
		if enabledConn ~= nil then
			enabledConn:Disconnect()
			enabledConn = nil
		end
		if #keyboardConns > 0 then
			Internal.disconnectList(keyboardConns)
		end
	end,
})

return table.freeze(TouchControls)
