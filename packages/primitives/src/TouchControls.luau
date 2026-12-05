--!strict
--[[
Tracks Roblox's touch controls (`TouchGui`) and on-screen keyboard as screen-pixel rectangles so floating UI can
avoid overlapping them. Under a custom `LayerHost.root`, scoped `LayerHost.provide(..., { display = ... })` overrides
`touchAreas` and `keyboard` in the root's pixel space.

```luau
local areas = TouchControls.areas() -- caller-owned node of { Area }, in screen pixels
local keyboard = TouchControls.keyboard() -- caller-owned node of Area?, while the keyboard is up
```

[Open Documentation](https://flux.kohl.gg/guide/packages/primitives)
]]

const Flux = require("./Flux")
const LayerHost = require("./LayerHost")
const Testing = require("./Testing")

const Vector2 = Flux.Compat.Vector2

--[[
Screen-pixel bounding rectangle (`left`, `top`, `right`, `bottom` edges).

[Open Documentation](https://flux.kohl.gg/api/TouchControls#area)
]]
export type Area = { left: number, top: number, right: number, bottom: number }

const TouchControls = {}

const JUMP = "JumpButton"
const THUMBSTICK = "ThumbstickFrame"
const DYNAMIC = "DynamicThumbstickFrame"
const DYNAMIC_RING = "ThumbstickStart"
const STATIC_CONTROLS = table.freeze({ JUMP, THUMBSTICK })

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

const version = Flux.signal(0)
local watching = false
local waitingPlayer: Player? = nil
local touchGui: ScreenGui? = nil
const guiConns: { RBXScriptConnection } = {}
const descendantConns: { [Instance]: { RBXScriptConnection } } = {}
const playerGuiConns: { RBXScriptConnection } = {}
local waitConn: RBXScriptConnection? = nil

const function bump()
	version:update(function(n)
		return n + 1
	end)
end

const function clearDescendant(instance: Instance)
	const list = descendantConns[instance]
	if list ~= nil then
		descendantConns[instance] = nil
		for _, conn in list do
			conn:Disconnect()
		end
	end
end

const function clearTouchGuiConns()
	for _, conn in guiConns do
		conn:Disconnect()
	end
	table.clear(guiConns)
	for instance, list in descendantConns do
		for _, conn in list do
			conn:Disconnect()
		end
		descendantConns[instance] = nil
	end
end

const function isTrackedControl(name: string): boolean
	return name == JUMP or name == THUMBSTICK or name == DYNAMIC_RING
end

const function watch()
	if watching or game == nil then
		return
	end
	const player = game:GetService("Players").LocalPlayer
	if player == nil then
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

local enabledNode: Flux.Node<boolean>? = nil
const function enabled(): boolean
	if game == nil then
		return true
	end
	if enabledNode == nil then
		enabledNode = Flux.withOwner(nil, function(): Flux.Node<boolean>
			return Flux.property(game:GetService("GuiService"), "TouchControlsEnabled")
		end)
	end
	return (enabledNode :: Flux.Node<boolean>):get()
end

const function enabledPeek(): boolean
	if game == nil then
		return true
	end
	if enabledNode ~= nil then
		return enabledNode:peek()
	end
	return game:GetService("GuiService").TouchControlsEnabled
end

const function readRealAreas(on: boolean): { Area }
	const gui = touchGui
	if not on or gui == nil or not gui.Enabled then
		return {}
	end
	const frame = visible(gui:FindFirstChild("TouchControlFrame"))
	if frame == nil then
		return {}
	end
	const corner = game:GetService("GuiService"):GetGuiInset()
	const out: { Area } = {}
	for _, name in STATIC_CONTROLS do
		const control = visible(frame:FindFirstChild(name))
		if control ~= nil and control.AbsoluteSize.X > 0 and control.AbsoluteSize.Y > 0 then
			table.insert(out, areaOf(control, corner))
		end
	end
	const dynamic = visible(frame:FindFirstChild(DYNAMIC))
	const ring = if dynamic then visible(dynamic:FindFirstChild(DYNAMIC_RING)) else nil
	if ring ~= nil and ring.AbsoluteSize.X > 0 and ring.AbsoluteSize.Y > 0 then
		table.insert(out, areaOf(ring, corner))
	end
	return out
end

const function readRealKeyboard(): Area?
	if game == nil then
		return nil
	end
	const uis = game:GetService("UserInputService")
	if not uis.OnScreenKeyboardVisible then
		return nil
	end
	const corner, extent = uis.OnScreenKeyboardPosition, uis.OnScreenKeyboardSize
	if extent.X <= 0 or extent.Y <= 0 then
		return nil
	end
	return { left = corner.X, top = corner.Y, right = corner.X + extent.X, bottom = corner.Y + extent.Y }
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
Reads active touch control bounding rectangles without allocating Flux nodes.

[Open Documentation](https://flux.kohl.gg/api/TouchControls#areasnow)
]]
function TouchControls.areasNow(root: Instance?): { Area }
	const on = enabledPeek()
	const resolved = root or Flux.untrack(LayerHost.currentRoot)
	const display = Flux.untrack(LayerHost.currentDisplay)
	if display ~= nil and display.touchAreas ~= nil then
		return if on then display.touchAreas else {}
	elseif resolved ~= nil then
		return {}
	end
	watch()
	return readRealAreas(on)
end

--[[
Reads the active on-screen keyboard rectangle without allocating Flux nodes, or `nil` when hidden.

[Open Documentation](https://flux.kohl.gg/api/TouchControls#keyboardnow)
]]
function TouchControls.keyboardNow(root: Instance?): Area?
	const resolved = root or Flux.untrack(LayerHost.currentRoot)
	const display = Flux.untrack(LayerHost.currentDisplay)
	if display ~= nil then
		return display.keyboard
	elseif resolved ~= nil then
		return nil
	end
	return readRealKeyboard()
end

--[[
Creates a caller-owned `Flux.Node<{ Area }>` tracking active touch control rectangles, respecting scoped `LayerHost`
display overrides.

[Open Documentation](https://flux.kohl.gg/api/TouchControls#areas)
]]
function TouchControls.areas(): Flux.Node<{ Area }>
	watch()
	const scopedRoot = LayerHost.scopedRoot()
	const scopedDisplay = LayerHost.currentDisplaySource()
	return Flux.computed(function(): { Area }
		const on = enabled()
		const display: LayerHost.DisplayOverride? = if scopedDisplay ~= nil then Flux.read(scopedDisplay) else nil
		if display ~= nil and display.touchAreas ~= nil then
			return if on then display.touchAreas else {}
		elseif scopedRoot ~= nil or LayerHost.root:get() ~= nil then
			return {}
		end
		version:get()
		Flux.Responsive.viewport:get()
		return readRealAreas(on)
	end, sameAreas)
end

--- @ignore
type Keys = { shown: Flux.Node<boolean>, at: Flux.Node<Vector2>, size: Flux.Node<Vector2> }
local keyboardKeys: Keys? = nil

const function getKeyboardKeys(): Keys?
	if game == nil then
		return nil
	end
	if keyboardKeys == nil then
		keyboardKeys = Flux.withOwner(nil, function(): Keys
			const input = game:GetService("UserInputService")
			return {
				shown = Flux.property(input, "OnScreenKeyboardVisible"),
				at = Flux.property(input, "OnScreenKeyboardPosition"),
				size = Flux.property(input, "OnScreenKeyboardSize"),
			}
		end)
	end
	return keyboardKeys
end

--[[
Creates a caller-owned `Flux.Node<Area?>` tracking the active on-screen keyboard rectangle (or `nil` when closed),
respecting scoped `LayerHost` display overrides.

[Open Documentation](https://flux.kohl.gg/api/TouchControls#keyboard)
]]
function TouchControls.keyboard(): Flux.Node<Area?>
	const keys = getKeyboardKeys()
	const scopedRoot = LayerHost.scopedRoot()
	const scopedDisplay = LayerHost.currentDisplaySource()
	return Flux.computed(function(): Area?
		const display: LayerHost.DisplayOverride? = if scopedDisplay ~= nil then Flux.read(scopedDisplay) else nil
		if display ~= nil then
			return display.keyboard
		elseif scopedRoot ~= nil or LayerHost.root:get() ~= nil then
			return nil
		end
		const own = keys
		if own == nil or not own.shown:get() then
			return nil
		end
		const corner, extent = own.at:get(), own.size:get()
		if extent.X <= 0 or extent.Y <= 0 then
			return nil
		end
		return { left = corner.X, top = corner.Y, right = corner.X + extent.X, bottom = corner.Y + extent.Y }
	end, sameArea)
end

Testing.register("TouchControls", {
	reset = function()
		clearTouchGuiConns()
		for _, conn in playerGuiConns do
			conn:Disconnect()
		end
		table.clear(playerGuiConns)
		if waitConn ~= nil then
			waitConn:Disconnect()
			waitConn = nil
		end
		watching = false
		waitingPlayer = nil
		touchGui = nil
		version:set(0)
		if enabledNode ~= nil then
			enabledNode:Destroy()
			enabledNode = nil
		end
		if keyboardKeys ~= nil then
			keyboardKeys.shown:Destroy()
			keyboardKeys.at:Destroy()
			keyboardKeys.size:Destroy()
			keyboardKeys = nil
		end
	end,
})

return table.freeze(TouchControls)
