--!strict
--!optimize 2
--[[
Pointer drag and keyboard/gamepad step input for value controls such as sliders, color boards, and dials.

```luau
Adjust.drag({ targets = { track, thumb }, area = track, onMove = function(position) set(valueAt(position)) end })
```

[Open Documentation](https://flux.kohl.gg/guide/packages/primitives)
]]

const Flux = require("./Flux")
const Input = require("./Input")
const Interact = require("./Interact")
const Pointer = require("./Pointer")
const Pressable = require("./Pressable")
const Testing = require("./Testing")

const Enum = Flux.Compat.Enum
const Vector2 = Flux.Compat.Vector2

--[[
Configuration options accepted by `Adjust.drag`.

[Open Documentation](https://flux.kohl.gg/api/Adjust#dragoptions)
]]
export type DragOptions = {
	-- Interactive `GuiObject` handles (such as a track and thumb) that start a pointer drag on primary press.
	targets: { GuiObject },
	-- Reference `GuiObject` used for ownership lifetime, hit-test fallback, and scroll-lease suspension.
	area: GuiObject,
	-- Optional axis constraint (`"x"` or `"y"`; omit for both axes) passed to `Pointer.follow`.
	axis: Flux.Reactive<Pointer.Axis?>?,
	-- Reactive disabled gate suppressing pointer drags while `true`.
	disabled: Flux.Reactive<boolean>?,
	-- Called on pointer press and each move with the current pointer position in screen coordinates.
	onMove: (position: Vector2) -> (),
	-- Called when the pointer drag ends or cancels.
	onEnd: (() -> ())?,
	-- Called when the pointer drag starts.
	onStart: (() -> ())?,
	-- Custom feedback handler overriding ambient `Pressable.provide` feedback on drag start.
	onFeedback: ((event: Pressable.FeedbackEvent) -> ())?,
	-- Whether drag start emits sound feedback (`true` by default).
	sound: boolean?,
	-- Whether drag start emits haptic feedback (`true` by default).
	haptics: boolean?,
}

--[[
Configuration options accepted by `Adjust.keys`.

[Open Documentation](https://flux.kohl.gg/api/Adjust#keyoptions)
]]
export type KeyOptions = {
	disabled: Flux.Reactive<boolean>?,
}

const IS_ROBLOX = game ~= nil
const TILT = 0.5
const REPEAT_DELAY = 0.35
const REPEAT_INTERVAL = 0.08

const activeThumbsticks: { [(InputObject) -> ()]: true } = {}
local menuOpenOverride: boolean? = nil

const Adjust = {}

--[[
Starts pointer drag tracking across `options.targets` against `options.area` and returns `(dragging, destroy)`.

[Open Documentation](https://flux.kohl.gg/api/Adjust#drag)
]]
function Adjust.drag(options: DragOptions): (Flux.Node<boolean>, () -> ())
	const dragging = Flux.signal(false)
	local destroyed = false
	local stopFollow: (() -> ())? = nil
	const connections: { RBXScriptConnection } = {}

	const function destroy()
		if destroyed then
			return
		end
		destroyed = true
		for _, conn in connections do
			conn:Disconnect()
		end
		table.clear(connections)
		if stopFollow ~= nil then
			const stop = stopFollow
			stopFollow = nil
			stop()
		end
		dragging:set(false)
		dragging:Destroy()
	end

	if Flux.getOwner() ~= nil then
		Flux.cleanup(destroy)
	end

	if options.area ~= nil and (options.area :: any).Destroying ~= nil then
		const destroySig = (options.area :: any).Destroying
		const onceFn = destroySig.Once
		const conn: any = if type(onceFn) == "function"
			then (onceFn :: (any, () -> ()) -> any)(destroySig, destroy)
			else destroySig:Connect(destroy)
		table.insert(connections, conn)
	end

	if not IS_ROBLOX then
		return dragging, destroy
	end

	const onMove = Flux.bindContext(options.onMove)
	const onEnd = if options.onEnd then Flux.bindContext(options.onEnd) else nil

	const emitStart = Flux.bindContext(function()
		if options.onStart then
			options.onStart()
		end
		const wantSound = options.sound ~= false
		const wantHaptics = options.haptics ~= false
		if wantSound or wantHaptics then
			const event: Pressable.FeedbackEvent = {
				kind = "press",
				sound = wantSound,
				haptics = wantHaptics,
				token = "press",
			}
			if options.onFeedback then
				options.onFeedback(event)
			else
				Pressable.emitFeedback(event)
			end
		end
	end)

	const function onInputBegan(target: GuiObject, input: InputObject)
		if destroyed or stopFollow ~= nil or not Pointer.isPrimary(input) or Flux.read(options.disabled) == true then
			return
		end
		const position = Vector2.new(input.Position.X, input.Position.Y)
		if
			Interact.covered(
				position.X,
				position.Y,
				if typeof(target) == "Instance" then target else options.area,
				input
			)
		then
			return
		end
		const function start()
			dragging:set(true)
			emitStart()
		end
		const touch = input.UserInputType == Enum.UserInputType.Touch
		if not touch then
			start()
			if destroyed then
				return
			end
			onMove(position)
			if destroyed then
				return
			end
		end
		stopFollow = Pointer.follow(input, function(at: Vector2)
			if destroyed then
				return
			end
			if not dragging:peek() then
				start()
				if destroyed then
					return
				end
			end
			onMove(at)
		end, function(canceled: boolean)
			stopFollow = nil
			if destroyed then
				return
			end
			if not dragging:peek() then
				if canceled then
					return
				end
				start()
				if destroyed then
					return
				end
				onMove(position)
				if destroyed then
					return
				end
			end
			dragging:set(false)
			if onEnd then
				onEnd()
			end
		end, { target = options.area, axis = options.axis })
	end

	for _, target in options.targets do
		table.insert(
			connections,
			target.InputBegan:Connect(function(input: InputObject)
				onInputBegan(target, input)
			end)
		)
	end

	return dragging, destroy
end

const function keyStep(code: Enum.KeyCode): (number, number)
	if code == Enum.KeyCode.Left or code == Enum.KeyCode.DPadLeft then
		return -1, 0
	elseif code == Enum.KeyCode.Right or code == Enum.KeyCode.DPadRight then
		return 1, 0
	elseif code == Enum.KeyCode.Up or code == Enum.KeyCode.DPadUp then
		return 0, 1
	elseif code == Enum.KeyCode.Down or code == Enum.KeyCode.DPadDown then
		return 0, -1
	end
	return 0, 0
end

const function tilt(at: number): number
	return if at > TILT then 1 elseif at < -TILT then -1 else 0
end

--[[
Steps `onStep(x, y)` on arrow/D-pad keys and left-thumbstick tilt while `selected` is `true`; returns a `destroy` callback.

[Open Documentation](https://flux.kohl.gg/api/Adjust#keys)
]]
function Adjust.keys(
	selected: Flux.Reactive<boolean>,
	onStep: (x: number, y: number) -> (),
	options: KeyOptions?
): () -> ()
	local destroyed = false
	const disabled = if options then options.disabled else nil
	const runStep = Flux.bindContext(onStep)
	const stepSlot = Flux.Clock.slot()
	const watch: Flux.Node<nil> = Flux.effect(function()
		if destroyed or Flux.read(selected) ~= true then
			return
		end
		local tiltX, tiltY = 0, 0
		Flux.cleanup(function()
			stepSlot:cancel()
		end)
		const function blocked(): boolean
			if destroyed or Flux.read(disabled) == true or Input.isTyping() then
				return true
			end
			if menuOpenOverride ~= nil then
				return menuOpenOverride
			end
			if IS_ROBLOX and game:GetService("GuiService").MenuIsOpen then
				return true
			end
			return false
		end
		Flux.cleanup(Input.onInputBegan(function(input: InputObject, processed: boolean)
			if blocked() then
				return
			end
			const x, y = keyStep(input.KeyCode)
			if x == 0 and y == 0 then
				return
			end
			if IS_ROBLOX then
				-- Roblox marks D-pad and arrow keys `processed = true` whenever `GuiService.SelectedObject ~= nil`.
				if processed and game:GetService("GuiService").SelectedObject == nil then
					return
				end
			end
			runStep(x, y)
		end))
		const function onThumbstick(input: InputObject)
			if input.KeyCode ~= Enum.KeyCode.Thumbstick1 then
				return
			end
			if blocked() then
				tiltX, tiltY = 0, 0
				stepSlot:cancel()
				return
			end
			const x, y = tilt(input.Position.X), tilt(input.Position.Y)
			if x == tiltX and y == tiltY then
				return
			end
			tiltX, tiltY = x, y
			stepSlot:cancel()
			if x == 0 and y == 0 then
				return
			end
			runStep(x, y)
			const function tickRepeat()
				if tiltX ~= x or tiltY ~= y then
					return
				end
				if blocked() then
					tiltX, tiltY = 0, 0
					return
				end
				runStep(x, y)
				if not destroyed and tiltX == x and tiltY == y then
					stepSlot:delay(REPEAT_INTERVAL, tickRepeat)
				end
			end
			if not destroyed and tiltX == x and tiltY == y then
				stepSlot:delay(REPEAT_DELAY, tickRepeat)
			end
		end
		activeThumbsticks[onThumbstick] = true
		Flux.cleanup(function()
			activeThumbsticks[onThumbstick] = nil
		end)
		if IS_ROBLOX then
			Flux.cleanup(game:GetService("UserInputService").InputChanged:Connect(onThumbstick))
		end
	end)

	const function destroy()
		if destroyed then
			return
		end
		destroyed = true
		stepSlot:cancel()
		watch:Destroy()
	end
	if Flux.getOwner() ~= nil then
		Flux.cleanup(destroy)
	end
	return destroy
end

Testing.register("Adjust", {
	reset = function()
		table.clear(activeThumbsticks)
		menuOpenOverride = nil
	end,
	dispatchThumbstick = function(input: InputObject)
		for handler in table.clone(activeThumbsticks) do
			handler(input)
		end
	end,
	setMenuOpen = function(value: boolean?)
		menuOpenOverride = value
	end,
})

return table.freeze(Adjust)
