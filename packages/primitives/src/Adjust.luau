--!strict
--!optimize 2
--[[
Pointer drag, keyboard/gamepad step input, and high-level 1D `slider` and 2D `pad` value controls for sliders,
faders, color boards, and XY pads.

```luau
const slider = Adjust.slider(track, { min = 0, max = 100, step = 1, thumb = thumb, value = Flux.model(volume) })
```

[Open Documentation](https://flux.kohl.gg/guide/packages/primitives)
]]

const Controllable = require("./Controllable")
const Flux = require("./Flux")
const Geometry = require("./Geometry")
const Handles = require("./Handles")
const Input = require("./Input")
const Interact = require("./Interact")
const Internal = require("./Internal")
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
	-- Interactive `GuiObject` handle(s) (such as a track and thumb) that start a pointer drag on primary press; defaults to `area`.
	targets: (GuiObject | { GuiObject })?,
	-- Reference `GuiObject` used for normalized `[0, 1]` ratios, unscaled local offsets, ownership lifetime, and scroll-lease suspension.
	area: GuiObject,
	-- Optional axis constraint (`"x"` or `"y"`; omit for both axes) passed to `Pointer.follow`.
	axis: Flux.Reactive<Pointer.Axis?>?,
	-- Blocks new drags while `true`. Turning it on during a drag cancels that drag on the next move or release.
	disabled: Flux.Reactive<boolean>?,
	-- Called on pointer press and each move with `(ratio, offset, screenPosition)`: clamped `[0, 1]^2` ratio, unscaled local offset inside `area`, and raw screen coordinates.
	onMove: (ratio: Vector2, offset: Vector2, screenPosition: Vector2) -> (),
	-- Called when the drag ends. `canceled` is `true` when the menu, a lost window focus, or `disabled` ended it.
	onEnd: ((canceled: boolean) -> ())?,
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
Drag handle returned by `Adjust.drag`.

[Open Documentation](https://flux.kohl.gg/api/Adjust#drag-1)
]]
export type Drag = {
	--[[
	Reactive boolean node that is `true` while a pointer drag is in progress.

	[Open Documentation](https://flux.kohl.gg/api/Adjust#drag-1)
	]]
	read dragging: Flux.Node<boolean>,
	--[[
	Stops the current drag without calling `onEnd`, disconnects every target, and destroys `dragging`.

	[Open Documentation](https://flux.kohl.gg/api/Adjust#drag-1)
	]]
	read Destroy: (self: unknown) -> (),
}

--[[
Configuration options accepted by `Adjust.keys`.

[Open Documentation](https://flux.kohl.gg/api/Adjust#keyoptions)
]]
export type KeyOptions = {
	-- Ignores keys and thumbsticks while `true`.
	disabled: Flux.Reactive<boolean>?,
	-- Coarse step multiplier emitted on `PageUp`, `PageDown`, or `Shift` + arrow keys (`10` by default).
	pageMultiplier: number?,
	-- Optional jump handler invoked with `-1` on `Home` and `1` on `End`.
	onJump: ((edge: number) -> ())?,
}

--[[
Configuration options accepted by `Adjust.slider`.

[Open Documentation](https://flux.kohl.gg/api/Adjust#slideroptions)
]]
export type SliderOptions = {
	-- Controlled numeric value or two-way `Flux.model(signal)`.
	value: (Flux.Reactive<number> | Flux.Model<number>)?,
	-- Initial uncontrolled value (clamped to `[min, max]`; defaults to `min`).
	defaultValue: number?,
	-- Called whenever the slider value changes via pointer drag, keyboard/gamepad stepping, `set`, or `stepBy`.
	onValueChange: ((value: number) -> ())?,
	-- Minimum value (`0` by default; may be reactive).
	min: Flux.Reactive<number>?,
	-- Maximum value (`1` by default; may be reactive).
	max: Flux.Reactive<number>?,
	-- Optional quantization step (`> 0`). Single key/gamepad steps advance by `step` (or `(max - min) / 100` when omitted).
	step: Flux.Reactive<number?>?,
	-- Optional coarse step for `PageUp`, `PageDown`, or `Shift` + arrow keys (defaults to `10 * effectiveStep`).
	pageStep: Flux.Reactive<number?>?,
	-- Vertical orientation (`false` by default). Vertical sliders place `min` at the bottom and `max` at the top unless `inverted = true`.
	vertical: Flux.Reactive<boolean>?,
	-- Flips the visual direction (`right -> min` horizontally, or `top -> min` vertically).
	inverted: Flux.Reactive<boolean>?,
	-- Optional thumb `GuiObject` included as a drag target and default gamepad/keyboard selection target (`thumb or track`).
	thumb: GuiObject?,
	-- Custom reactive selection state enabling keyboard/gamepad stepping (defaults to `Interact.selected(thumb or track)`).
	selected: Flux.Reactive<boolean>?,
	-- Blocks pointer drags and keyboard/gamepad stepping while `true`.
	disabled: Flux.Reactive<boolean>?,
	-- Called when a pointer drag starts.
	onStart: (() -> ())?,
	-- Called when a pointer drag ends.
	onEnd: ((canceled: boolean) -> ())?,
	-- Custom feedback handler overriding ambient `Pressable.provide` feedback on drag start.
	onFeedback: ((event: Pressable.FeedbackEvent) -> ())?,
	-- Whether drag start emits sound feedback (`true` by default).
	sound: boolean?,
	-- Whether drag start emits haptic feedback (`true` by default).
	haptics: boolean?,
}

--[[
1D slider controller returned by `Adjust.slider`.

[Open Documentation](https://flux.kohl.gg/api/Adjust#slider-1)
]]
export type Slider = {
	--[[
	Read-only reactive node exposing the current clamped and quantized slider value in `[min, max]`.

	[Open Documentation](https://flux.kohl.gg/api/Adjust#slider-1)
	]]
	read value: Flux.Node<number>,
	--[[
	Read-only reactive node exposing the normalized `[0, 1]` progress across `[min, max]` (`0` when `max <= min`).

	[Open Documentation](https://flux.kohl.gg/api/Adjust#slider-1)
	]]
	read ratio: Flux.Node<number>,
	--[[
	Programmatically clamps, quantizes, and commits `nextValue`.

	[Open Documentation](https://flux.kohl.gg/api/Adjust#slider-1)
	]]
	read set: (nextValue: number) -> (),
	--[[
	Programmatically advances the current value by `steps * effectiveStep`, clamping and quantizing the result.

	[Open Documentation](https://flux.kohl.gg/api/Adjust#slider-1)
	]]
	read stepBy: (steps: number) -> (),
	--[[
	Read-only reactive boolean node that is `true` while a pointer drag is active.

	[Open Documentation](https://flux.kohl.gg/api/Adjust#slider-1)
	]]
	read dragging: Flux.Node<boolean>,
	--[[
	Tears down pointer drag listeners, keyboard/gamepad watchers, and owned reactive nodes.

	[Open Documentation](https://flux.kohl.gg/api/Adjust#slider-1)
	]]
	read Destroy: (self: unknown) -> (),
}

--[[
Configuration options accepted by `Adjust.pad`.

[Open Documentation](https://flux.kohl.gg/api/Adjust#padoptions)
]]
export type PadOptions = {
	-- Controlled 2D value in `[0, 1]^2` or two-way `Flux.model(signal)`.
	value: (Flux.Reactive<Vector2> | Flux.Model<Vector2>)?,
	-- Initial uncontrolled 2D value (`Vector2.zero` by default).
	defaultValue: Vector2?,
	-- Called whenever the 2D pad value changes via pointer drag, keyboard/gamepad stepping, or `set`.
	onValueChange: ((value: Vector2) -> ())?,
	-- Keyboard/gamepad single-step increment (`0.02` by default; may be reactive).
	step: Flux.Reactive<number>?,
	-- Coarse step multiplier for `PageUp`, `PageDown`, or `Shift` + arrow keys (`5` by default).
	pageMultiplier: number?,
	-- Flips the vertical axis so top is `Y = 1` and bottom is `Y = 0` (ideal for HSV saturation-value color boards; `false` by default).
	invertY: Flux.Reactive<boolean>?,
	-- Flips the horizontal axis so right is `X = 0` and left is `X = 1` (`false` by default).
	invertX: Flux.Reactive<boolean>?,
	-- Optional thumb `GuiObject` included as a drag target and default gamepad/keyboard selection target (`thumb or area`).
	thumb: GuiObject?,
	-- Custom reactive selection state enabling keyboard/gamepad stepping (defaults to `Interact.selected(thumb or area)`).
	selected: Flux.Reactive<boolean>?,
	-- Blocks pointer drags and keyboard/gamepad stepping while `true`.
	disabled: Flux.Reactive<boolean>?,
	-- Called when a pointer drag starts.
	onStart: (() -> ())?,
	-- Called when a pointer drag ends.
	onEnd: ((canceled: boolean) -> ())?,
	-- Custom feedback handler overriding ambient `Pressable.provide` feedback on drag start.
	onFeedback: ((event: Pressable.FeedbackEvent) -> ())?,
	-- Whether drag start emits sound feedback (`true` by default).
	sound: boolean?,
	-- Whether drag start emits haptic feedback (`true` by default).
	haptics: boolean?,
}

--[[
2D `[0, 1]^2` XY pad controller returned by `Adjust.pad`.

[Open Documentation](https://flux.kohl.gg/api/Adjust#pad-1)
]]
export type Pad = {
	--[[
	Read-only reactive node exposing the current clamped `[0, 1]^2` `Vector2` value.

	[Open Documentation](https://flux.kohl.gg/api/Adjust#pad-1)
	]]
	read value: Flux.Node<Vector2>,
	--[[
	Programmatically clamps `nextValue` to `[0, 1]^2` and commits it.

	[Open Documentation](https://flux.kohl.gg/api/Adjust#pad-1)
	]]
	read set: (nextValue: Vector2) -> (),
	--[[
	Read-only reactive boolean node that is `true` while a pointer drag is active.

	[Open Documentation](https://flux.kohl.gg/api/Adjust#pad-1)
	]]
	read dragging: Flux.Node<boolean>,
	--[[
	Tears down pointer drag listeners, keyboard/gamepad watchers, and owned reactive nodes.

	[Open Documentation](https://flux.kohl.gg/api/Adjust#pad-1)
	]]
	read Destroy: (self: unknown) -> (),
}

const IS_ROBLOX = game ~= nil
const TILT = 0.5
const REPEAT_DELAY = 0.35
const REPEAT_INTERVAL = 0.08
const DEFAULT_PAGE_MULT = 10
const DEFAULT_PAD_STEP = 0.02
const DEFAULT_PAD_PAGE_MULT = 5
const EMPTY_SLIDER_OPTS: SliderOptions = (table.freeze({}) :: any) :: SliderOptions
const EMPTY_PAD_OPTS: PadOptions = (table.freeze({}) :: any) :: PadOptions

const activeThumbsticks: { [(InputObject) -> ()]: true } = {}
local menuOpenOverride: boolean? = nil

const Adjust = {}

const function resolveTargets(targets: (GuiObject | { GuiObject })?, area: GuiObject?): { GuiObject }
	if targets == nil then
		return if area ~= nil then { area } else {}
	end
	if type(targets) == "table" and (targets :: any).InputBegan == nil then
		return targets :: { GuiObject }
	end
	return { targets :: GuiObject }
end

const function resolveMetrics(area: GuiObject?, position: Vector2): (Vector2, Vector2)
	const rawArea: any = area
	if rawArea == nil then
		return Vector2.zero, position
	end
	const okPos, areaPos = Internal.readProp(rawArea, "AbsolutePosition")
	if not okPos or areaPos == nil then
		return Vector2.zero, position
	end
	const dx = position.X - areaPos.X
	const dy = position.Y - areaPos.Y
	const scale = if typeof(rawArea) == "Instance"
			or (type(rawArea) == "table" and type(rawArea.GetChildren) == "function")
		then math.max(Geometry.scaleOf(area :: Instance), 1e-6)
		else 1
	const offset = Vector2.new(dx / scale, dy / scale)
	const okSize, areaSize = Internal.readProp(rawArea, "AbsoluteSize")
	if not okSize or areaSize == nil then
		return Vector2.zero, offset
	end
	const rx = if areaSize.X > 0 then math.clamp(dx / areaSize.X, 0, 1) else 0
	const ry = if areaSize.Y > 0 then math.clamp(dy / areaSize.Y, 0, 1) else 0
	return Vector2.new(rx, ry), offset
end

--[[
Starts pointer drag tracking across `options.targets` (defaulting to `{ options.area }`) against `options.area` and
returns a `Drag` handle. Passes `(ratio, offset, screenPosition)` to `options.onMove`. Also stops when the active scope
or `options.area` is destroyed.

[Open Documentation](https://flux.kohl.gg/api/Adjust#drag)
]]
function Adjust.drag(options: DragOptions): Drag
	const dragging = Flux.signal(false)
	local destroyed = false
	local stopFollow: (() -> ())? = nil
	local stopDestroying: (() -> ())? = nil
	const connections: { RBXScriptConnection } = {}

	const function destroy(_self: any?)
		if destroyed then
			return
		end
		destroyed = true
		Internal.disconnectList(connections)
		if stopDestroying ~= nil then
			stopDestroying()
		end
		if stopFollow ~= nil then
			stopFollow()
		end
		dragging:set(false)
		dragging:Destroy()
	end

	if Flux.getOwner() ~= nil then
		Flux.cleanup(destroy)
	end
	if options.area ~= nil then
		stopDestroying = Handles.onDestroying(options.area, destroy)
	end

	const handle: Drag = table.freeze({ dragging = dragging :: Flux.Node<boolean>, Destroy = destroy })
	if not IS_ROBLOX then
		return handle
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

	const function moveTo(position: Vector2)
		if not dragging:peek() then
			dragging:set(true)
			emitStart()
		end
		if not destroyed then
			const ratio, offset = resolveMetrics(options.area, position)
			onMove(ratio, offset, position)
		end
	end

	const function finish(canceled: boolean)
		stopFollow = nil
		if destroyed or not dragging:peek() then
			return
		end
		dragging:set(false)
		if onEnd then
			onEnd(canceled)
		end
	end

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
		-- A touch may turn out to be a scroll, so it starts the drag on its first move or on release.
		if input.UserInputType ~= Enum.UserInputType.Touch then
			moveTo(position)
			if destroyed then
				return
			end
		end
		stopFollow = Pointer.follow(input, function(at: Vector2)
			if destroyed then
				return
			elseif Flux.read(options.disabled) == true then
				if stopFollow ~= nil then
					stopFollow()
				end
				finish(true)
				return
			end
			moveTo(at)
		end, function(canceled: boolean)
			if destroyed then
				return
			end
			const stopped = canceled or Flux.read(options.disabled) == true
			if not stopped and not dragging:peek() then
				moveTo(position)
			end
			finish(stopped)
		end, { target = options.area, axis = options.axis })
	end

	for _, target in resolveTargets(options.targets, options.area) do
		if (target :: any).InputBegan ~= nil then
			connections[#connections + 1] = (target :: GuiObject).InputBegan:Connect(function(input: InputObject)
				onInputBegan(target, input)
			end)
		end
	end

	return handle
end

const function isShiftDown(input: any): boolean
	if input ~= nil and type(input.IsModifierKeyDown) == "function" and Enum ~= nil and Enum.ModifierKey ~= nil then
		const ok, down = pcall(input.IsModifierKeyDown, input, Enum.ModifierKey.Shift)
		if ok and down == true then
			return true
		end
	end
	if IS_ROBLOX then
		const uis: any = Internal.getService("UserInputService")
		if uis ~= nil and type(uis.IsKeyDown) == "function" then
			const okL, l = pcall(uis.IsKeyDown, uis, Enum.KeyCode.LeftShift)
			if okL and l == true then
				return true
			end
			const okR, r = pcall(uis.IsKeyDown, uis, Enum.KeyCode.RightShift)
			if okR and r == true then
				return true
			end
		end
	end
	return false
end

const function keyStep(code: any, pageMult: number, shift: boolean): (number, number)
	if Enum == nil then
		return 0, 0
	end
	const scale = if shift then pageMult else 1
	if code == Enum.KeyCode.Left or code == Enum.KeyCode.DPadLeft then
		return -scale, 0
	elseif code == Enum.KeyCode.Right or code == Enum.KeyCode.DPadRight then
		return scale, 0
	elseif code == Enum.KeyCode.Up or code == Enum.KeyCode.DPadUp then
		return 0, scale
	elseif code == Enum.KeyCode.Down or code == Enum.KeyCode.DPadDown then
		return 0, -scale
	elseif code == Enum.KeyCode.PageUp then
		return 0, pageMult
	elseif code == Enum.KeyCode.PageDown then
		return 0, -pageMult
	end
	return 0, 0
end

const function tilt(at: number): number
	return if at > TILT then 1 elseif at < -TILT then -1 else 0
end

--[[
Steps `onStep(x, y)` on arrow/D-pad/PageUp/PageDown keys (with hold-to-repeat) and left-thumbstick tilt, and optionally
invokes `options.onJump(-1 | 1)` on `Home` / `End`, while `selected` is `true`; returns a `destroy` callback.
Also stops when the active scope is destroyed.

[Open Documentation](https://flux.kohl.gg/api/Adjust#keys)
]]
function Adjust.keys(
	selected: Flux.Reactive<boolean>,
	onStep: (x: number, y: number) -> (),
	options: KeyOptions?
): () -> ()
	local destroyed = false
	const disabled = if options then options.disabled else nil
	const pageMult = if options and options.pageMultiplier ~= nil then options.pageMultiplier else DEFAULT_PAGE_MULT
	const runStep = Flux.bindContext(onStep)
	const runJump = if options and options.onJump ~= nil then Flux.bindContext(options.onJump) else nil
	const stickSlot = Flux.withOwner(nil, Flux.Clock.slot)
	const keySlot = Flux.withOwner(nil, Flux.Clock.slot)
	const watch: Flux.Node<nil> = Flux.effect(function()
		if destroyed or Flux.read(selected) ~= true then
			return
		end
		local tiltX, tiltY = 0, 0
		local heldKey: any = nil
		local heldX, heldY = 0, 0
		Flux.cleanup(function()
			heldKey = nil
			stickSlot:cancel()
			keySlot:cancel()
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
		const function processedWithoutSelection(processed: boolean): boolean
			if not processed then
				return false
			end
			-- Roblox marks D-pad and arrow keys `processed = true` whenever `GuiService.SelectedObject ~= nil`.
			if IS_ROBLOX then
				return game:GetService("GuiService").SelectedObject == nil
			end
			return Input.selectedObjectNow() == nil
		end
		Flux.cleanup(Input.onInputBegan(function(input: InputObject, processed: boolean)
			if blocked() then
				return
			end
			const code = input.KeyCode
			if runJump ~= nil and Enum ~= nil and (code == Enum.KeyCode.Home or code == Enum.KeyCode.End) then
				if processedWithoutSelection(processed) then
					return
				end
				heldKey = nil
				keySlot:cancel()
				runJump(if code == Enum.KeyCode.Home then -1 else 1)
				return
			end
			const x, y = keyStep(code, pageMult, isShiftDown(input))
			if x == 0 and y == 0 then
				return
			end
			if processedWithoutSelection(processed) then
				return
			end
			heldKey = code
			heldX, heldY = x, y
			keySlot:cancel()
			runStep(x, y)
			const function tickKey()
				if heldKey ~= code then
					return
				end
				if blocked() then
					heldKey = nil
					return
				end
				runStep(heldX, heldY)
				if not destroyed and heldKey == code then
					keySlot:delay(REPEAT_INTERVAL, tickKey)
				end
			end
			if not destroyed and heldKey == code then
				keySlot:delay(REPEAT_DELAY, tickKey)
			end
		end))
		Flux.cleanup(Input.onInputEnded(function(input: InputObject)
			if heldKey ~= nil and input.KeyCode == heldKey then
				heldKey = nil
				keySlot:cancel()
			end
		end))
		Flux.cleanup(Input.onWindowFocusReleased(function()
			heldKey = nil
			keySlot:cancel()
		end))
		const function onThumbstick(input: InputObject)
			if input.KeyCode ~= Enum.KeyCode.Thumbstick1 then
				return
			end
			const x, y = tilt(input.Position.X), tilt(input.Position.Y)
			if x == tiltX and y == tiltY then
				return
			end
			if blocked() then
				tiltX, tiltY = 0, 0
				stickSlot:cancel()
				return
			end
			tiltX, tiltY = x, y
			stickSlot:cancel()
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
					stickSlot:delay(REPEAT_INTERVAL, tickRepeat)
				end
			end
			if not destroyed and tiltX == x and tiltY == y then
				stickSlot:delay(REPEAT_DELAY, tickRepeat)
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
		stickSlot:cancel()
		keySlot:cancel()
		watch:Destroy()
	end
	if Flux.getOwner() ~= nil then
		Flux.cleanup(destroy)
	end
	return destroy
end

const function quantizeValue(v: number, lo: number, hi: number, step: number?): number
	local out = v
	if step ~= nil and step > 0 then
		if step < 1 then
			const inv = math.round(1 / step)
			if inv > 0 and math.abs(inv * step - 1) < 1e-9 then
				out = (math.round(lo * inv) + math.round((out - lo) * inv)) / inv
			else
				out = lo + math.round((out - lo) / step) * step
			end
		else
			out = lo + math.round((out - lo) / step) * step
		end
	end
	out = math.clamp(out, lo, hi)
	return if out == 0 then 0 else out
end

--[[
Attaches a 1D controlled or uncontrolled slider behavior to `track` (and optional `options.thumb`), combining
`Controllable.value`, `Adjust.drag`, and `Adjust.keys` (arrows, D-pad, `Home`/`End`, `PageUp`/`PageDown`, and
thumbstick with hold-to-repeat).

[Open Documentation](https://flux.kohl.gg/api/Adjust#slider)
]]
function Adjust.slider(track: GuiObject, options: SliderOptions?): Slider
	const opts: SliderOptions = options or EMPTY_SLIDER_OPTS
	const function readRange(): (number, number)
		const lo = Flux.read(opts.min) or 0
		const rawHi = if opts.max ~= nil then Flux.read(opts.max) else 1
		const hi = math.max(lo, if rawHi ~= nil then rawHi else 1)
		return lo, hi
	end
	const function normalize(v: number): number
		const lo, hi = readRange()
		return quantizeValue(v, lo, hi, Flux.read(opts.step))
	end
	const function unitStep(): number
		const s = Flux.read(opts.step)
		if s ~= nil and s > 0 then
			return s
		end
		const lo, hi = readRange()
		const span = hi - lo
		return if span > 0 then span / 100 else 0
	end

	const initLo, initHi = Flux.untrack(readRange)
	const initStep = Flux.untrack(function(): number?
		return Flux.read(opts.step)
	end)
	const fallback =
		quantizeValue(if opts.defaultValue ~= nil then opts.defaultValue else initLo, initLo, initHi, initStep)

	local destroyed = false
	local stopDestroying: (() -> ())? = nil
	const sliderScope, built = Flux.withOwner(nil, function(): (Flux.Scope, {
		ctrl: Controllable.Controllable<number>,
		value: Flux.Node<number>,
		ratio: Flux.Node<number>,
		drag: Drag,
	})
		return Flux.scope(function()
			const ctrl = Controllable.value({
				value = opts.value,
				defaultValue = if opts.defaultValue ~= nil then fallback else nil,
				onValueChange = opts.onValueChange,
			}, fallback)

			const valueNode = Flux.computed(function(): number
				return normalize(ctrl.value:get())
			end)

			const ratioNode = Flux.computed(function(): number
				const lo, hi = readRange()
				const span = hi - lo
				if span <= 0 then
					return 0
				end
				return math.clamp((valueNode:get() - lo) / span, 0, 1)
			end)

			const function commit(nextRaw: number)
				if destroyed then
					return
				end
				const nextVal = Flux.untrack(function(): number
					return normalize(nextRaw)
				end)
				if nextVal ~= ctrl.value:peek() then
					ctrl.set(nextVal)
				end
			end

			const axisNode: Flux.Reactive<Pointer.Axis?> = if Flux.isReactive(opts.vertical)
				then function(): Pointer.Axis?
					return if Flux.read(opts.vertical) == true then "y" else "x"
				end
				else if opts.vertical == true then "y" else "x"

			const targets: { GuiObject } = if opts.thumb ~= nil and opts.thumb ~= track
				then { track, opts.thumb }
				else { track }

			const dragHandle = Adjust.drag({
				targets = targets,
				area = track,
				axis = axisNode,
				disabled = opts.disabled,
				onStart = opts.onStart,
				onEnd = opts.onEnd,
				onFeedback = opts.onFeedback,
				sound = opts.sound,
				haptics = opts.haptics,
				onMove = function(ratio2d: Vector2)
					const vertical = Flux.read(opts.vertical) == true
					const inverted = Flux.read(opts.inverted) == true
					local t: number
					if vertical then
						t = if inverted then ratio2d.Y else 1 - ratio2d.Y
					else
						t = if inverted then 1 - ratio2d.X else ratio2d.X
					end
					const lo, hi = readRange()
					commit(lo + t * (hi - lo))
				end,
			})

			const selTarget: GuiObject? = opts.thumb or track
			const selSource: Flux.Reactive<boolean> = if opts.selected ~= nil
				then opts.selected
				elseif selTarget ~= nil then Interact.selected(selTarget)
				else false

			Adjust.keys(selSource, function(dx: number, dy: number)
				const delta = if dx ~= 0 then dx else dy
				if delta == 0 then
					return
				end
				const current = valueNode:peek()
				if current == nil then
					return
				end
				if math.abs(delta) > 1 then
					const customPage = Flux.read(opts.pageStep)
					if customPage ~= nil and customPage > 0 then
						commit(current + math.sign(delta) * customPage)
						return
					end
				end
				commit(current + delta * unitStep())
			end, {
				disabled = opts.disabled,
				pageMultiplier = DEFAULT_PAGE_MULT,
				onJump = function(edge: number)
					const lo, hi = readRange()
					commit(if edge < 0 then lo else hi)
				end,
			})

			return {
				ctrl = ctrl,
				value = valueNode,
				ratio = ratioNode,
				drag = dragHandle,
			}
		end)
	end)

	const function set(nextValue: number)
		if destroyed then
			return
		end
		const normalized = Flux.untrack(function(): number
			return normalize(nextValue)
		end)
		if normalized ~= built.ctrl.value:peek() then
			built.ctrl.set(normalized)
		end
	end

	const function stepBy(steps: number)
		if destroyed or steps == 0 then
			return
		end
		const current = built.value:peek()
		if current == nil then
			return
		end
		set(current + steps * Flux.untrack(unitStep))
	end

	const function destroy(_self: any?)
		if destroyed then
			return
		end
		destroyed = true
		if stopDestroying ~= nil then
			const stop = stopDestroying
			stopDestroying = nil
			stop()
		end
		sliderScope:Destroy()
	end

	if track ~= nil then
		stopDestroying = Handles.onDestroying(track, destroy)
	end
	if Flux.getOwner() ~= nil then
		Flux.cleanup(destroy)
	end

	return table.freeze({
		value = built.value,
		ratio = built.ratio,
		set = set,
		stepBy = stepBy,
		dragging = built.drag.dragging,
		Destroy = destroy,
	})
end

const function clampPadVec(v: Vector2): Vector2
	const cx = math.clamp(v.X, 0, 1)
	const cy = math.clamp(v.Y, 0, 1)
	if cx == v.X and cy == v.Y then
		return v
	end
	return Vector2.new(if cx == 0 then 0 else cx, if cy == 0 then 0 else cy)
end

--[[
Attaches a 2D `[0, 1]^2` controlled or uncontrolled XY pad behavior to `area` (and optional `options.thumb`), combining
`Controllable.value`, `Adjust.drag`, and 2D `Adjust.keys` stepping.

[Open Documentation](https://flux.kohl.gg/api/Adjust#pad)
]]
function Adjust.pad(area: GuiObject, options: PadOptions?): Pad
	const opts: PadOptions = options or EMPTY_PAD_OPTS
	const fallback = clampPadVec(if opts.defaultValue ~= nil then opts.defaultValue else Vector2.zero)

	local destroyed = false
	local stopDestroying: (() -> ())? = nil
	const padScope, built = Flux.withOwner(nil, function(): (Flux.Scope, {
		ctrl: Controllable.Controllable<Vector2>,
		value: Flux.Node<Vector2>,
		drag: Drag,
	})
		return Flux.scope(function()
			const ctrl = Controllable.value({
				value = opts.value,
				defaultValue = if opts.defaultValue ~= nil then fallback else nil,
				onValueChange = opts.onValueChange,
			}, fallback)

			const valueNode = Flux.computed(function(): Vector2
				return clampPadVec(ctrl.value:get())
			end)

			const function commit(nextRaw: Vector2)
				if destroyed then
					return
				end
				const nextVal = clampPadVec(nextRaw)
				if nextVal ~= ctrl.value:peek() then
					ctrl.set(nextVal)
				end
			end

			const targets: { GuiObject } = if opts.thumb ~= nil and opts.thumb ~= area
				then { area, opts.thumb }
				else { area }

			const dragHandle = Adjust.drag({
				targets = targets,
				area = area,
				disabled = opts.disabled,
				onStart = opts.onStart,
				onEnd = opts.onEnd,
				onFeedback = opts.onFeedback,
				sound = opts.sound,
				haptics = opts.haptics,
				onMove = function(ratio2d: Vector2)
					const rx = if Flux.read(opts.invertX) == true then 1 - ratio2d.X else ratio2d.X
					const ry = if Flux.read(opts.invertY) == true then 1 - ratio2d.Y else ratio2d.Y
					commit(Vector2.new(rx, ry))
				end,
			})

			const selTarget: GuiObject? = opts.thumb or area
			const selSource: Flux.Reactive<boolean> = if opts.selected ~= nil
				then opts.selected
				elseif selTarget ~= nil then Interact.selected(selTarget)
				else false

			Adjust.keys(selSource, function(dx: number, dy: number)
				const current = valueNode:peek()
				if current == nil then
					return
				end
				const step = Flux.read(opts.step) or DEFAULT_PAD_STEP
				const sx = if Flux.read(opts.invertX) == true then -dx else dx
				-- `dy > 0` means visual Up; when `invertY` is false, top is `Y = 0` so Up decreases `Y`.
				const sy = if Flux.read(opts.invertY) == true then dy else -dy
				commit(Vector2.new(current.X + sx * step, current.Y + sy * step))
			end, {
				disabled = opts.disabled,
				pageMultiplier = opts.pageMultiplier or DEFAULT_PAD_PAGE_MULT,
			})

			return {
				ctrl = ctrl,
				value = valueNode,
				drag = dragHandle,
			}
		end)
	end)

	const function set(nextValue: Vector2)
		if destroyed then
			return
		end
		const clamped = clampPadVec(nextValue)
		if clamped ~= built.ctrl.value:peek() then
			built.ctrl.set(clamped)
		end
	end

	const function destroy(_self: any?)
		if destroyed then
			return
		end
		destroyed = true
		if stopDestroying ~= nil then
			const stop = stopDestroying
			stopDestroying = nil
			stop()
		end
		padScope:Destroy()
	end

	if area ~= nil then
		stopDestroying = Handles.onDestroying(area, destroy)
	end
	if Flux.getOwner() ~= nil then
		Flux.cleanup(destroy)
	end

	return table.freeze({
		value = built.value,
		set = set,
		dragging = built.drag.dragging,
		Destroy = destroy,
	})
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
