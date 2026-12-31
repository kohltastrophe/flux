--!strict
--!optimize 2
--[[
Low-level pointer gesture follower (`follow`, `isPrimary`, `SLOP`): tracks a mouse or touch press across screen, releases
drags on window blur, and suspends ancestor `ScrollingFrame`s under temporary refcounted leases that restore on end,
object destroy, or owning scope teardown.

[Open Documentation](https://flux.kohl.gg/guide/packages/primitives)
]]

const Flux = require("./Flux")
const Handles = require("./Handles")
const Input = require("./Input")
const Internal = require("./Internal")
const PluginHost = require("./PluginHost")
const Testing = require("./Testing")
const Ticker = require("./Ticker")

const Enum = Flux.Compat.Enum
const Vector2 = Flux.Compat.Vector2
const Vector3 = Flux.Compat.Vector3

--[[
Preferred drag axis for touch disambiguation against ancestor `ScrollingFrame`s (`"x"` or `"y"`).

[Open Documentation](https://flux.kohl.gg/api/Pointer#axis)
]]
export type Axis = "x" | "y"

--[[
Configuration passed to `Pointer.follow` for touch scrolling disambiguation, pointer movement slop, and `PluginGui`
scoping.

[Open Documentation](https://flux.kohl.gg/api/Pointer#followoptions)
]]
export type FollowOptions = {
	--[[
	Control being dragged; after moving past `slop` along `axis` on touch, holds ancestor `ScrollingFrame`s disabled until
	the gesture ends. Also scopes `PluginGui` tracking, `UIScale` slop scaling, and destruction cancellation.

	[Open Documentation](https://flux.kohl.gg/api/Pointer#followoptions)
	]]
	target: GuiObject?,
	--[[
	Axis along which pointer motion claims the gesture over ancestor scrolling frames (`"x"` or `"y"`).

	[Open Documentation](https://flux.kohl.gg/api/Pointer#followoptions)
	]]
	axis: Flux.Reactive<Axis?>?,
	--[[
	Optional movement threshold in unscaled pixels (scaled by `target`'s `UIScale`) before `onMove` begins firing. When
	provided explicitly, applies to both mouse and touch; when omitted, defaults to `Pointer.SLOP` on touch only.

	[Open Documentation](https://flux.kohl.gg/api/Pointer#followoptions)
	]]
	slop: number?,
}

const function noop() end

const function readRelativeMousePosition(gui: any): Vector2?
	const fn = gui.GetRelativeMousePosition
	if type(fn) ~= "function" then
		return nil
	end
	return (fn :: (any) -> Vector2?)(gui)
end

const scrollLeases = Handles.new<<ScrollingFrame, { count: number, enabled: boolean }>>()
const activeMoves: { [(InputObject) -> ()]: true } = {}

const Pointer = {}

--[[
Pixel movement threshold before a touch gesture resolves as a drag along `axis` or yields to scrolling across it (`10`).

[Open Documentation](https://flux.kohl.gg/api/Pointer#slop)
]]
Pointer.SLOP = 10

--[[
Returns `true` when `input` can start a primary pointer gesture (`MouseButton1` or `Touch`).

[Open Documentation](https://flux.kohl.gg/api/Pointer#isprimary)
]]
function Pointer.isPrimary(input: InputObject): boolean
	if Enum == nil or input == nil then
		return false
	end
	const kind = input.UserInputType
	return kind == Enum.UserInputType.MouseButton1 or kind == Enum.UserInputType.Touch
end

--[[
Follows `input` until it ends or cancels, invoking `onMove(position, changed)` per move and `onEnd(canceled)` once.
Automatically cleans up on owning scope disposal, `MenuIsOpen`, `PluginGui` focus loss, or target destruction. Inside a
`PluginGui`, mouse movement passes a lightweight synthetic `changed` table with `UserInputType`, `UserInputState`,
`Position`, and `Delta`.

[Open Documentation](https://flux.kohl.gg/api/Pointer#follow)
]]
function Pointer.follow(
	input: InputObject,
	onMove: (position: Vector2, changed: InputObject) -> (),
	onEnd: ((canceled: boolean) -> ())?,
	options: FollowOptions?
): () -> ()
	if game == nil then
		return noop
	end
	local stopped = false
	const state = (input :: any).UserInputState
	if Enum ~= nil and (state == Enum.UserInputState.End or state == Enum.UserInputState.Cancel) then
		if onEnd then
			const canceled = state == Enum.UserInputState.Cancel
			const slot = Flux.withOwner(nil, Flux.Clock.slot)
			const function stopEarly()
				stopped = true
				slot:cancel()
			end
			slot:defer(function()
				if not stopped then
					stopped = true
					onEnd(canceled)
				end
			end)
			if Flux.getOwner() ~= nil then
				Flux.cleanup(stopEarly)
			end
			return stopEarly
		end
		return noop
	end
	const UserInputService = game:GetService("UserInputService")
	const GuiService = game:GetService("GuiService")
	const isTouch = input.UserInputType == Enum.UserInputType.Touch
	const mouse = input.UserInputType == Enum.UserInputType.MouseButton1
		or input.UserInputType == Enum.UserInputType.MouseButton2
	const optionTarget = if options then options.target else nil
	const explicitSlop = if options then options.slop else nil
	const baseSlop = if explicitSlop ~= nil then explicitSlop else (if isTouch then Pointer.SLOP else 0)
	const targetScale = if optionTarget ~= nil then math.max(Internal.scaleOf(optionTarget), 1e-6) else 1
	const scaledSlop = baseSlop * targetScale
	local needsClaim = scaledSlop > 0 and (optionTarget ~= nil or explicitSlop ~= nil)
	const scrollTarget = if optionTarget ~= nil and isTouch then optionTarget else nil
	const pluginGui: PluginGui? = if optionTarget ~= nil then PluginHost.of(optionTarget) else nil
	const axis: Flux.Reactive<Axis?>? = if options then options.axis else nil
	const start = Vector2.new(input.Position.X, input.Position.Y)
	const held: { ScrollingFrame } = {}
	local moved: RBXScriptConnection? = nil
	local moveHandler: ((InputObject) -> ())? = nil
	local stopRender: (() -> ())? = nil
	local unwatchPlugin: (() -> ())? = nil
	local focusReleased: (() -> ())? = nil
	local targetDestroying: (() -> ())? = nil
	local ended: RBXScriptConnection? = nil
	local menuChanged: RBXScriptConnection? = nil

	const function stop()
		if stopped then
			return
		end
		stopped = true
		if moveHandler ~= nil then
			activeMoves[moveHandler] = nil
			moveHandler = nil
		end
		if moved ~= nil then
			moved:Disconnect()
			moved = nil
		end
		const stopTicker = stopRender
		if stopTicker ~= nil then
			stopRender = nil
			(stopTicker :: () -> ())()
		end
		const stopFocus = focusReleased
		if stopFocus ~= nil then
			focusReleased = nil
			(stopFocus :: () -> ())()
		end
		const stopUnwatch = unwatchPlugin
		if stopUnwatch ~= nil then
			unwatchPlugin = nil
			(stopUnwatch :: () -> ())()
		end
		if targetDestroying ~= nil then
			const stopDestroy = targetDestroying
			targetDestroying = nil
			stopDestroy()
		end
		if ended ~= nil then
			ended:Disconnect()
			ended = nil
		end
		if menuChanged ~= nil then
			menuChanged:Disconnect()
			menuChanged = nil
		end
		for _, frame in held do
			const lease = scrollLeases[frame]
			if lease ~= nil then
				lease.count -= 1
				if lease.count == 0 then
					scrollLeases[frame] = nil
					Internal.tryWriteProp(frame, "ScrollingEnabled", lease.enabled)
				end
			end
		end
		table.clear(held)
	end

	const function claim(position: Vector2): boolean?
		const resolvedAxis = Flux.read(axis)
		const dx, dy = math.abs(position.X - start.X), math.abs(position.Y - start.Y)
		const along = if resolvedAxis == "x" then dx elseif resolvedAxis == "y" then dy else math.max(dx, dy)
		const across = if isTouch then (if resolvedAxis == "x" then dy elseif resolvedAxis == "y" then dx else 0) else 0
		if isTouch and across >= scaledSlop and across > along then
			return false
		elseif along < scaledSlop then
			return nil
		end
		if scrollTarget ~= nil then
			local current = scrollTarget.Parent
			while current ~= nil do
				if current:IsA("ScrollingFrame") then
					local lease = scrollLeases[current]
					if lease ~= nil or current.ScrollingEnabled then
						if lease == nil then
							lease = { count = 0, enabled = current.ScrollingEnabled }
							scrollLeases[current] = lease
						end
						lease.count += 1
						table.insert(held, current)
						current.ScrollingEnabled = false
						if stopped then
							return false
						end
					end
				end
				current = current.Parent
			end
		end
		needsClaim = false
		return true
	end

	const function cancel()
		if stopped then
			return
		end
		stop()
		if onEnd then
			onEnd(true)
		end
	end

	if pluginGui ~= nil and mouse then
		local lastPos = start
		const synthetic: any = {
			UserInputType = Enum.UserInputType.MouseMovement,
			UserInputState = Enum.UserInputState.Change,
			Position = Vector3.new(start.X, start.Y, 0),
			Delta = Vector3.new(0, 0, 0),
		}
		stopRender = Flux.withOwner(nil, function()
			return Ticker.render(function()
				if stopped then
					return
				end
				const ok, pos = pcall(readRelativeMousePosition, pluginGui)
				if not ok or pos == nil then
					cancel()
					return
				end
				const curPos: Vector2 = pos
				if curPos.X ~= lastPos.X or curPos.Y ~= lastPos.Y then
					if needsClaim then
						const claimed = claim(curPos)
						if stopped then
							return
						elseif claimed == false then
							cancel()
							return
						elseif claimed == nil then
							return
						end
					end
					const delta = Vector3.new(curPos.X - lastPos.X, curPos.Y - lastPos.Y, 0)
					lastPos = curPos
					synthetic.Position = Vector3.new(curPos.X, curPos.Y, 0)
					synthetic.Delta = delta
					onMove(curPos, synthetic)
				end
			end)
		end)
	else
		const function onInputChanged(changed: InputObject)
			if stopped then
				return
			end
			if changed == input or (mouse and changed.UserInputType == Enum.UserInputType.MouseMovement) then
				const position = Vector2.new(changed.Position.X, changed.Position.Y)
				if needsClaim then
					const claimed = claim(position)
					if stopped then
						return
					end
					if claimed == false then
						cancel()
						return
					elseif claimed == nil then
						return
					end
				end
				onMove(position, changed)
			end
		end
		moveHandler = onInputChanged
		activeMoves[onInputChanged] = true
		moved = UserInputService.InputChanged:Connect(onInputChanged)
	end

	if pluginGui ~= nil then
		unwatchPlugin = Flux.withOwner(nil, function()
			return Input.watchPluginGui(pluginGui)
		end)
	end
	focusReleased = Flux.withOwner(nil, function()
		return Input.onWindowFocusReleased(function(source: PluginGui?)
			if source == pluginGui then
				cancel()
			end
		end)
	end)
	if optionTarget ~= nil then
		targetDestroying = Handles.onDestroying(optionTarget, cancel)
	end
	if
		typeof(input) == "Instance"
		or (type(input) == "table" and type((input :: any).GetPropertyChangedSignal) == "function")
	then
		ended = input:GetPropertyChangedSignal("UserInputState"):Connect(function()
			if stopped then
				return
			end
			const nextState = input.UserInputState
			if nextState == Enum.UserInputState.End or nextState == Enum.UserInputState.Cancel then
				stop()
				if onEnd then
					onEnd(nextState == Enum.UserInputState.Cancel)
				end
			end
		end)
	end
	if pluginGui == nil then
		menuChanged = GuiService:GetPropertyChangedSignal("MenuIsOpen"):Connect(function()
			if GuiService.MenuIsOpen then
				cancel()
			end
		end)
	end
	if Flux.getOwner() ~= nil then
		Flux.cleanup(stop)
	end
	return stop
end

const function reset()
	table.clear(activeMoves)
	for frame, lease in scrollLeases do
		(frame :: any).ScrollingEnabled = lease.enabled
	end
	Handles.clear(scrollLeases)
end

Testing.register("Pointer", {
	reset = reset,
	dispatchMove = function(changed: InputObject)
		for handler in table.clone(activeMoves) do
			handler(changed)
		end
	end,
})

return table.freeze(Pointer)
