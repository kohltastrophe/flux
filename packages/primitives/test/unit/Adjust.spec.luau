--!nonstrict
local Helpers
if game ~= nil then
	Helpers =
		require(game:GetService("ReplicatedStorage"):WaitForChild("FluxPrimitives.unit"):WaitForChild("Helpers")) :: any
else
	Helpers = require("./Helpers")
end

const Flux = Helpers.Flux
const FluxPrimitives = Helpers.FluxPrimitives
const Compat = Helpers.Compat
const Testing = Helpers.Testing
const test = Helpers.test
const ctest = Helpers.ctest
const ptest = Helpers.ptest
const expect = Helpers.expect

const Adjust = FluxPrimitives.Adjust

test(
	"adjust · headless-safe drag/keys handles, optional targets, scope cleanup, area.Destroying, and key repeat/jump",
	function()
		Testing.reset()
		const loose = Adjust.drag({
			area = nil :: any,
			onMove = function() end,
		})
		expect.eq(loose.dragging:get(), false)
		const selected = Flux.signal(true)
		const stopKeys = Adjust.keys(selected, function() end)
		loose:Destroy()
		loose:Destroy()
		stopKeys()
		stopKeys()
		expect.eq(loose.dragging:peek(), nil)

		-- Scope cleanup disposes dragging signal and detaches on area.Destroying.
		const area: any = {
			AbsolutePosition = Compat.Vector2.zero,
			AbsoluteSize = Compat.Vector2.new(100, 100),
			Destroying = Helpers.fakeSignal(),
		}
		local owned: any
		const adjScope = Flux.scope(function()
			owned = Adjust.drag({
				area = area,
				onMove = function() end,
			})
			Adjust.keys(false, function() end)
		end)
		expect.eq(owned.dragging:peek(), false)
		adjScope:Destroy()
		expect.eq(owned.dragging:peek(), nil, "Adjust scope teardown disposes dragging signal")
		const unowned = Adjust.drag({
			area = area,
			onMove = function() end,
		})
		area.Destroying:Fire()
		expect.eq(unowned.dragging:peek(), nil, "area.Destroying cleans up Adjust drag")
		unowned:Destroy()

		-- Adjust.keys accepts Flux.Reactive<boolean>, wraps callback with Flux.bindContext,
		-- supports hold-to-repeat, PageUp/PageDown, Shift coarse step, and Home/End onJump.
		const InputSeam = Testing.seam("Input")
		InputSeam.setTyping(false)
		const Ctx = Flux.context("default")
		const steps = {}
		const jumps = {}
		local seenCtx = ""
		const activeSig = Flux.signal(true)
		const stopAdj = Ctx:provide("sliderCtx", function()
			return Adjust.keys(activeSig, function(dx, dy)
				table.insert(steps, { dx, dy })
				seenCtx = Ctx:get()
			end, {
				pageMultiplier = 10,
				onJump = function(edge)
					table.insert(jumps, edge)
				end,
			})
		end)
		Flux.flush()

		-- Normal unprocessed Right arrow steps (+1, 0) and hold-repeats after REPEAT_DELAY until InputEnded.
		const rightKey: any =
			{ UserInputType = Compat.Enum.UserInputType.Keyboard, KeyCode = Compat.Enum.KeyCode.Right }
		InputSeam.dispatchBegan(rightKey, false)
		expect.eq(steps, { { 1, 0 } })
		expect.eq(seenCtx, "sliderCtx", "Adjust.keys callback runs inside captured Flux context")
		Helpers.advance(0.36)
		expect.eq(#steps, 2, "held arrow key repeats after REPEAT_DELAY")
		Helpers.advance(0.085)
		expect.eq(#steps, 3, "held arrow key continues repeating at REPEAT_INTERVAL")
		InputSeam.dispatchEnded(rightKey, false)
		Helpers.advance(0.2)
		expect.eq(#steps, 3, "InputEnded stops arrow key hold-repeat")

		-- PageUp / PageDown and Shift+Left emit coarse steps; Home / End emit onJump(-1 | 1).
		InputSeam.dispatchBegan(
			{ UserInputType = Compat.Enum.UserInputType.Keyboard, KeyCode = Compat.Enum.KeyCode.PageUp },
			false
		)
		InputSeam.dispatchEnded(
			{ UserInputType = Compat.Enum.UserInputType.Keyboard, KeyCode = Compat.Enum.KeyCode.PageUp },
			false
		)
		expect.eq(steps[#steps], { 0, 10 }, "PageUp emits coarse positive step")
		InputSeam.dispatchBegan(
			{
				UserInputType = Compat.Enum.UserInputType.Keyboard,
				KeyCode = Compat.Enum.KeyCode.Left,
				IsModifierKeyDown = function(_, mod)
					return mod == Compat.Enum.ModifierKey.Shift
				end,
			} :: any,
			false
		)
		InputSeam.dispatchEnded(
			{ UserInputType = Compat.Enum.UserInputType.Keyboard, KeyCode = Compat.Enum.KeyCode.Left },
			false
		)
		expect.eq(steps[#steps], { -10, 0 }, "Shift+Left emits coarse negative step")

		InputSeam.dispatchBegan(
			{ UserInputType = Compat.Enum.UserInputType.Keyboard, KeyCode = Compat.Enum.KeyCode.Home },
			false
		)
		InputSeam.dispatchBegan(
			{ UserInputType = Compat.Enum.UserInputType.Keyboard, KeyCode = Compat.Enum.KeyCode.End },
			false
		)
		expect.eq(jumps, { -1, 1 }, "Home and End invoke onJump(-1) and onJump(1)")

		-- Processed Right arrow while SelectedObject is set (gamepad/UI selection) still steps!
		const prevSteps = #steps
		InputSeam.setSelected({ Name = "SliderThumb" } :: any)
		InputSeam.dispatchBegan(rightKey, true)
		InputSeam.dispatchEnded(rightKey, true)
		expect.eq(#steps, prevSteps + 1, "Adjust.keys accepts processed=true when SelectedObject is active")

		-- Reactive boolean = false blocks stepping.
		activeSig:set(false)
		Flux.flush()
		InputSeam.dispatchBegan(
			{ UserInputType = Compat.Enum.UserInputType.Keyboard, KeyCode = Compat.Enum.KeyCode.Left },
			false
		)
		expect.eq(#steps, prevSteps + 1, "inactive reactive gate blocks Adjust.keys")

		stopAdj()
		InputSeam.setSelected(nil)
		InputSeam.setTyping(nil)
		Testing.reset()
	end
)

test(
	"adjust · high-level Adjust.slider and Adjust.pad support Controllable state, quantization, keys, and cleanup",
	function()
		Testing.reset()
		const InputSeam = Testing.seam("Input")
		const AdjustSeam = Testing.seam("Adjust")
		InputSeam.setTyping(false)
		AdjustSeam.setMenuOpen(false)

		const track: any = Helpers.fakeElement(0, 0, 200, 20, { "InputBegan" })
		const vol = Flux.signal(20)
		const sel = Flux.signal(true)
		const changes: { number } = {}
		const slider = Adjust.slider(track, {
			value = Flux.model(vol),
			min = 0,
			max = 100,
			step = 5,
			pageStep = 25,
			selected = sel,
			sound = false,
			haptics = false,
			onValueChange = function(v)
				table.insert(changes, v)
			end,
		})
		Flux.flush()

		expect.eq(slider.value:get(), 20)
		expect.eq(slider.ratio:get(), 0.2)
		expect.eq(slider.dragging:get(), false)

		-- Programmatic set and stepBy quantize and clamp cleanly.
		slider.set(23)
		expect.eq(vol:get(), 25, "slider.set quantizes to nearest step")
		expect.eq(slider.ratio:get(), 0.25)
		slider.stepBy(2)
		expect.eq(vol:get(), 35, "slider.stepBy advances by steps * step")
		slider.set(999)
		expect.eq(vol:get(), 100, "slider.set clamps to max")

		-- Keyboard stepping: Home -> min, Right -> +step, PageUp -> +pageStep, End -> max.
		const function tapKey(code: any)
			const inp: any = { UserInputType = Compat.Enum.UserInputType.Keyboard, KeyCode = code }
			InputSeam.dispatchBegan(inp, false)
			InputSeam.dispatchEnded(inp, false)
		end
		tapKey(Compat.Enum.KeyCode.Home)
		expect.eq(vol:get(), 0, "Home jumps slider to min")
		tapKey(Compat.Enum.KeyCode.Right)
		expect.eq(vol:get(), 5, "Right steps slider by +5")
		tapKey(Compat.Enum.KeyCode.PageUp)
		expect.eq(vol:get(), 30, "PageUp steps slider by custom pageStep (+25)")
		tapKey(Compat.Enum.KeyCode.PageDown)
		expect.eq(vol:get(), 5, "PageDown steps slider by -25")
		tapKey(Compat.Enum.KeyCode.End)
		expect.eq(vol:get(), 100, "End jumps slider to max")

		-- Decimal step avoids binary float drift (0.1 + 0.2 == 0.3).
		const decTrack: any = Helpers.fakeElement(0, 0, 100, 20, { "InputBegan" })
		const decSlider = Adjust.slider(decTrack, {
			min = 0,
			max = 1,
			step = 0.1,
			defaultValue = 0.1,
			selected = false,
		})
		decSlider.stepBy(2)
		expect.eq(decSlider.value:get(), 0.3, "decimal quantization produces exact 0.3")
		decSlider:Destroy()

		slider:Destroy()
		expect.eq(slider.value:peek(), nil, "slider:Destroy() disposes owned nodes")
		expect.eq(vol:get(), 100, "slider:Destroy() preserves caller Flux.model signal")

		-- 2D Adjust.pad with invertY = true (HSV saturation/value board: Up increases Y, Right increases X).
		const padArea: any = Helpers.fakeElement(0, 0, 160, 160, { "InputBegan" })
		const padSel = Flux.signal(true)
		const pad = Adjust.pad(padArea, {
			defaultValue = Compat.Vector2.new(0.5, 0.5),
			step = 0.1,
			invertY = true,
			selected = padSel,
			sound = false,
			haptics = false,
		})
		Flux.flush()
		expect.eq(pad.value:get(), Compat.Vector2.new(0.5, 0.5))
		tapKey(Compat.Enum.KeyCode.Right)
		tapKey(Compat.Enum.KeyCode.Up)
		expect(
			math.abs(pad.value:get().X - 0.6) < 1e-6 and math.abs(pad.value:get().Y - 0.6) < 1e-6,
			"invertY=true pad moves (+step, +step) on Right + Up"
		)
		pad.set(Compat.Vector2.new(2, -1))
		expect.eq(pad.value:get(), Compat.Vector2.new(1, 0), "pad.set clamps to [0, 1]^2")
		padArea.Destroying:Fire()
		expect.eq(pad.value:peek(), nil, "area.Destroying tears down Adjust.pad")

		InputSeam.setTyping(nil)
		AdjustSeam.setMenuOpen(nil)
		Testing.reset()
	end
)

ctest("adjust · drag re-entrant destroy in onStart suppresses onMove and onEnd", function()
	const gui = Helpers.screen("FluxPrimitives.AdjustReentrantSpec")
	const area = Flux.new "Frame" {
		Size = Compat.UDim2.fromOffset(120, 120),
		Parent = gui,
	} :: Frame
	const target = {
		InputBegan = Helpers.fakeSignal(),
		Destroying = Helpers.fakeSignal(),
	} :: any
	Helpers.sert.defer(function()
		gui:Destroy()
	end)

	local moves, ends = 0, 0
	local drag: any
	drag = Adjust.drag({
		targets = target,
		area = area,
		sound = false,
		haptics = false,
		onStart = function()
			drag:Destroy()
		end,
		onMove = function()
			moves += 1
		end,
		onEnd = function()
			ends += 1
		end,
	})
	target.InputBegan:Fire({
		UserInputType = Compat.Enum.UserInputType.MouseButton1,
		Position = Compat.Vector2.new(10, 10),
		UserInputState = Compat.Enum.UserInputState.Begin,
	})
	expect.eq(moves, 0, "re-entrant destroy inside onStart suppresses onMove")
	expect.eq(ends, 0, "re-entrant destroy inside onStart suppresses onEnd")
	expect.eq(drag.dragging:peek(), nil, "re-entrant destroy disposes dragging signal")
	gui:Destroy()
	Testing.reset()
end)

ctest("adjust · drag passes (ratio, offset, screenPosition) and disabling or canceling ends it as canceled", function()
	Testing.reset()
	const move = Testing.seam("Pointer").dispatchMove
	const gui = Helpers.screen("FluxPrimitives.AdjustDisabledSpec")
	Helpers.sert.defer(function()
		gui:Destroy()
	end)
	const area = Flux.new "Frame" {
		Position = Compat.UDim2.fromOffset(0, 0),
		Size = Compat.UDim2.fromOffset(100, 100),
		Parent = gui,
	} :: Frame
	const target: any = { InputBegan = Helpers.fakeSignal() }
	const disabled = Flux.signal(false)
	const log = {}
	local lastRatio = Compat.Vector2.zero
	local lastOffset = Compat.Vector2.zero
	const drag = Adjust.drag({
		targets = { target },
		area = area,
		disabled = disabled,
		sound = false,
		haptics = false,
		onStart = function()
			table.insert(log, "start")
		end,
		onMove = function(ratio, offset, screenPosition)
			lastRatio = ratio
			lastOffset = offset
			table.insert(log, screenPosition.X)
		end,
		onEnd = function(canceled)
			table.insert(log, if canceled then "canceled" else "end")
		end,
	})
	const function pointer(kind: any, x: number): any
		return { UserInputType = kind, Position = Compat.Vector3.new(x, 10, 0) }
	end
	const Kind = Compat.Enum.UserInputType

	target.InputBegan:Fire(pointer(Kind.MouseButton1, 10))
	move(pointer(Kind.MouseMovement, 25))
	expect.eq(log, { "start", 10, 25 })
	expect(math.abs(lastRatio.X - 0.25) < 1e-4, "onMove first argument is normalized clamped ratio")
	expect(math.abs(lastOffset.X - 25) < 1e-4, "onMove second argument is unscaled local offset")
	disabled:set(true)
	move(pointer(Kind.MouseMovement, 30))
	move(pointer(Kind.MouseMovement, 40))
	expect.eq(log, { "start", 10, 25, "canceled" }, "the first move after disabling cancels the drag")
	expect.eq(drag.dragging:peek(), false)

	table.clear(log)
	disabled:set(false)
	const touch = pointer(Kind.Touch, 10)
	target.InputBegan:Fire(touch)
	disabled:set(true)
	touch.Position = Compat.Vector3.new(60, 10, 0)
	move(touch)
	expect.eq(log, {}, "a touch disabled before it starts a drag stays silent")

	disabled:set(false)
	target.InputBegan:Fire(pointer(Kind.MouseButton1, 10))
	Testing.seam("Input").dispatchFocusReleased(nil)
	expect.eq(log, { "start", 10, "canceled" }, "a lost window focus reaches onEnd as canceled")
	drag:Destroy()
end)

test("adjust · keys Thumbstick1 respects Input.isTyping and MenuIsOpen on tilt and repeat", function()
	Testing.reset()
	const InputSeam = Testing.seam("Input")
	const AdjustSeam = Testing.seam("Adjust")
	InputSeam.setTyping(false)
	AdjustSeam.setMenuOpen(false)

	const steps: { { number } } = {}
	const stop = Adjust.keys(Flux.signal(true), function(dx, dy)
		table.insert(steps, { dx, dy })
	end)
	Flux.flush()

	const stickRight: any = {
		KeyCode = Compat.Enum.KeyCode.Thumbstick1,
		Position = Compat.Vector3.new(1, 0, 0),
	}
	const stickZero: any = {
		KeyCode = Compat.Enum.KeyCode.Thumbstick1,
		Position = Compat.Vector3.new(0, 0, 0),
	}

	-- Initial tilt fires once and repeats after REPEAT_DELAY.
	AdjustSeam.dispatchThumbstick(stickRight)
	expect.eq(#steps, 1, "initial Thumbstick1 tilt fires immediately")
	Helpers.advance(0.36)
	expect.eq(#steps, 2, "Thumbstick1 repeats after REPEAT_DELAY")

	-- Opening Roblox menu blocks tickRepeat and cancels further repeats.
	AdjustSeam.setMenuOpen(true)
	Helpers.advance(0.1)
	expect.eq(#steps, 2, "MenuIsOpen stops Thumbstick1 repeat")
	AdjustSeam.dispatchThumbstick(stickRight)
	expect.eq(#steps, 2, "MenuIsOpen blocks fresh Thumbstick1 tilt")

	-- Closing menu allows tilting again cleanly (tiltX/tiltY were zeroed while blocked).
	AdjustSeam.setMenuOpen(false)
	AdjustSeam.dispatchThumbstick(stickRight)
	expect.eq(#steps, 3, "Thumbstick1 resumes after MenuIsOpen closes")

	-- Typing blocks tickRepeat and new tilts.
	InputSeam.setTyping(true)
	Helpers.advance(0.4)
	expect.eq(#steps, 3, "Input.isTyping stops Thumbstick1 repeat")
	AdjustSeam.dispatchThumbstick(stickZero)
	AdjustSeam.dispatchThumbstick(stickRight)
	expect.eq(#steps, 3, "Input.isTyping blocks fresh Thumbstick1 tilt")

	stop()
	InputSeam.setTyping(nil)
	AdjustSeam.setMenuOpen(nil)
	Testing.reset()
end)

ptest("adjust · drag checks coverage against connected target so sibling thumb over Active track works", function()
	Testing.reset()
	const gui = Helpers.screen("FluxPrimitives.AdjustTargetCoverageSpec")
	const holder = Flux.new "Frame" {
		Size = Compat.UDim2.fromOffset(200, 40),
		BackgroundTransparency = 1,
		Parent = gui,
	} :: Frame
	const track = Flux.new "Frame" {
		Size = Compat.UDim2.fromOffset(200, 20),
		Position = Compat.UDim2.fromOffset(0, 10),
		Active = true,
		ZIndex = 1,
		Parent = holder,
	} :: Frame
	const thumb = Flux.new "Frame" {
		Size = Compat.UDim2.fromOffset(24, 24),
		Position = Compat.UDim2.fromOffset(10, 8),
		Active = true,
		ZIndex = 2,
		Parent = holder,
	} :: Frame
	Helpers.frames(1)

	local moves = 0
	const drag = Adjust.drag({
		targets = { track, thumb },
		area = track,
		sound = false,
		haptics = false,
		onMove = function()
			moves += 1
		end,
	})
	const center = thumb.AbsolutePosition + thumb.AbsoluteSize * 0.5
	const fakePress: any = {
		UserInputType = Compat.Enum.UserInputType.MouseButton1,
		UserInputState = Compat.Enum.UserInputState.Begin,
		Position = Compat.Vector3.new(center.X, center.Y, 0),
	}
	expect.eq(
		FluxPrimitives.Interact.covered(center.X, center.Y, track, fakePress),
		true,
		"sibling Active thumb above track covers track"
	)
	expect.eq(
		FluxPrimitives.Interact.covered(center.X, center.Y, thumb, fakePress),
		false,
		"connected sibling thumb is not covered by itself"
	)
	drag:Destroy()
	expect.eq(drag.dragging:peek(), nil)
	expect.eq(moves, 0)
	gui:Destroy()
	Testing.reset()
end)
