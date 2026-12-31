--!strict
--!optimize 2
--[[
	Internal helper for discovering an element's hosting `PluginGui`, syncing `Input.watchPluginGui` across
	reparenting, and checking Roblox gamepad selection eligibility.
]]

const Flux = require("./Flux")
const Input = require("./Input")
const Internal = require("./Internal")

const PluginHost = {}

const function isInstanceLike(object: unknown): boolean
	return type(object) == "table" or typeof(object) == "Instance"
end

const function isPluginGui(object: any): boolean
	if not isInstanceLike(object) then
		return false
	end
	const isA = object.IsA
	if type(isA) ~= "function" then
		return false
	end
	const ok, result = pcall(isA, object, "PluginGui")
	return ok and result == true
end

-- Returns whether `object` is a `PluginGui` instance or mock table.
function PluginHost.isPluginGui(object: unknown): boolean
	return isPluginGui(object)
end

-- Returns `object` if it is a `PluginGui`, or its nearest ancestor `PluginGui`, or `nil`.
function PluginHost.of(object: unknown): PluginGui?
	if not isInstanceLike(object) then
		return nil
	end
	if isPluginGui(object) then
		return object :: PluginGui
	end
	const find = (object :: any).FindFirstAncestorWhichIsA
	if type(find) == "function" then
		const ok, ancestor = pcall(find, object, "PluginGui")
		if ok and ancestor ~= nil and isPluginGui(ancestor) then
			return ancestor
		end
	end
	return nil
end

-- Returns `true` if `object == ancestor` or `object` is a descendant of `ancestor` (mock-safe).
function PluginHost.isDescendantOrSelf(object: Instance, ancestor: Instance): boolean
	if object == ancestor then
		return true
	end
	const isDesc: any = (object :: any).IsDescendantOf
	if type(isDesc) == "function" then
		if typeof(object) == "Instance" and typeof(ancestor) ~= "Instance" then
			return false
		end
		return (isDesc :: (any, any) -> boolean)(object, ancestor) == true
	end
	return false
end

-- Returns `object.SelectionChanged` for a `GuiBase2d` instance or mock table, or `nil`.
function PluginHost.selectionChangedSignal(object: unknown): any
	if object == nil then
		return nil
	end
	if typeof(object) == "Instance" then
		const inst = object :: Instance
		if not inst:IsA("GuiBase2d") then
			return nil
		end
		const ok, sig = Internal.readProp(inst, "SelectionChanged")
		return if ok then sig else nil
	end
	if type(object) == "table" then
		return (object :: any).SelectionChanged
	end
	return nil
end

-- Watches `target`'s `PluginGui` host, returning `(sync, stop)` where `sync` updates the watch after reparenting.
function PluginHost.watch(target: unknown, onChange: ((PluginGui?) -> ())?): (() -> (), () -> ())
	local currentPlugin: PluginGui? = nil
	local pluginWatch: (() -> ())? = nil
	const function sync()
		const nextPlugin = PluginHost.of(target)
		if nextPlugin ~= currentPlugin then
			if pluginWatch ~= nil then
				pluginWatch()
				pluginWatch = nil
			end
			currentPlugin = nextPlugin
			if nextPlugin ~= nil then
				pluginWatch = Flux.withOwner(nil, function(): () -> ()
					return Input.watchPluginGui(nextPlugin)
				end)
			end
			if onChange ~= nil then
				onChange(nextPlugin)
			end
		end
	end
	const function stop()
		if pluginWatch ~= nil then
			pluginWatch()
			pluginWatch = nil
		end
		currentPlugin = nil
	end
	sync()
	return sync, stop
end

-- Watches `target`'s `PluginGui` host and automatically resyncs on `target.AncestryChanged`, returning an idempotent
-- stop callback.
function PluginHost.watchAncestry(target: unknown, onChange: ((PluginGui?) -> ())?): () -> ()
	const sync, stopWatch = PluginHost.watch(target, onChange)
	local ancestryConn: RBXScriptConnection? = nil
	if isInstanceLike(target) then
		const ok, sig = Internal.readProp(target, "AncestryChanged")
		if ok and sig ~= nil then
			const okConn, conn = pcall(function()
				return sig:Connect(sync)
			end)
			if okConn then
				ancestryConn = conn :: RBXScriptConnection
			end
		end
	end
	local stopped = false
	return function()
		if stopped then
			return
		end
		stopped = true
		const conn = ancestryConn
		if conn ~= nil then
			ancestryConn = nil
			conn:Disconnect()
		end
		stopWatch()
	end
end

-- Returns whether `object` sits inside a `LayerCollector` that `GuiService.SelectedObject` accepts
-- (`PlayerGui`, `CoreGui`, or a Studio `PluginGui`; not `Workspace`).
function PluginHost.canSelectHost(object: Instance): boolean
	if game == nil or not object:IsDescendantOf(game) then
		return false
	end
	const layer: Instance? = if object:IsA("LayerCollector")
		then object
		else object:FindFirstAncestorWhichIsA("LayerCollector")
	if layer == nil then
		return false
	end
	if layer:IsA("PluginGui") then
		return true
	end
	const localPlayer = game:GetService("Players").LocalPlayer
	if localPlayer ~= nil then
		const playerGui = localPlayer:FindFirstChildOfClass("PlayerGui")
		if playerGui ~= nil and layer:IsDescendantOf(playerGui) then
			return true
		end
	end
	const okCore, inCore = pcall(function(): boolean
		return layer:IsDescendantOf(game:GetService("CoreGui"))
	end)
	return okCore and inCore
end

-- Returns whether `object` can be assigned to `GuiService.SelectedObject` without engine warnings:
-- visible, selectable, interactable, non-empty size through its ancestor chain, hosted in a selectable enabled
-- `LayerCollector`, and intersecting any non-scrolling `ClipsDescendants` / `CanvasGroup` frames and the viewport.
function PluginHost.canSelect(object: GuiObject): boolean
	if
		game == nil
		or not object.Visible
		or not object.Selectable
		or not object.Interactable
		or not object:IsDescendantOf(game)
	then
		return false
	end
	const size = object.AbsoluteSize
	if size.X <= 0 or size.Y <= 0 then
		return false
	end
	local layer: LayerCollector? = nil
	const pos = object.AbsolutePosition
	local left, top, right, bottom = pos.X, pos.Y, pos.X + size.X, pos.Y + size.Y
	local current: Instance? = object.Parent
	while current ~= nil do
		if current:IsA("LayerCollector") then
			layer = current
			break
		elseif current:IsA("GuiObject") then
			if not current.Visible or not current.Interactable then
				return false
			end
			if current:IsA("ScrollingFrame") then
				const frameSize = current.AbsoluteSize
				const win = current.AbsoluteWindowSize
				if frameSize.X <= 0 or frameSize.Y <= 0 or win.X <= 0 or win.Y <= 0 then
					return false
				end
				-- A ScrollingFrame scrolls off-canvas children into view on selection, so outer clips test the scroll window.
				const at = current.AbsolutePosition
				left = at.X
				top = at.Y
				right = at.X + math.min(frameSize.X, win.X)
				bottom = at.Y + math.min(frameSize.Y, win.Y)
			elseif (current.ClipsDescendants and current.Rotation == 0) or current:IsA("CanvasGroup") then
				const frameSize = current.AbsoluteSize
				if frameSize.X <= 0 or frameSize.Y <= 0 then
					return false
				end
				const at = current.AbsolutePosition
				left = math.max(left, at.X)
				top = math.max(top, at.Y)
				right = math.min(right, at.X + frameSize.X)
				bottom = math.min(bottom, at.Y + frameSize.Y)
				if right <= left or bottom <= top then
					return false
				end
			end
		end
		current = current.Parent
	end
	if layer == nil or not layer.Enabled or not PluginHost.canSelectHost(layer) then
		return false
	end
	const layerSize = layer.AbsoluteSize
	if layerSize.X > 0 and layerSize.Y > 0 then
		const layerPos = layer.AbsolutePosition
		-- ScreenGui selection includes the topbar/safe-inset band above `AbsolutePosition` down to `AbsolutePosition + AbsoluteSize`.
		const minX = if layer:IsA("ScreenGui") then 0 else layerPos.X
		const minY = if layer:IsA("ScreenGui") then 0 else layerPos.Y
		left = math.max(left, minX)
		top = math.max(top, minY)
		right = math.min(right, layerPos.X + layerSize.X)
		bottom = math.min(bottom, layerPos.Y + layerSize.Y)
		if right <= left or bottom <= top then
			return false
		end
	end
	return true
end

return table.freeze(PluginHost)
