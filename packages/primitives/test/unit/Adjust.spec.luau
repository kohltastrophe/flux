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
	"adjust · headless-safe drag/keys handles, scope cleanup, area.Destroying, and processed=true with SelectedObject",
	function()
		Testing.reset()
		const loose = Adjust.drag({
			targets = {},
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
				targets = {},
				area = area,
				onMove = function() end,
			})
			Adjust.keys(false, function() end)
		end)
		expect.eq(owned.dragging:peek(), false)
		adjScope:Destroy()
		expect.eq(owned.dragging:peek(), nil, "Adjust scope teardown disposes dragging signal")
		const unowned = Adjust.drag({
			targets = {},
			area = area,
			onMove = function() end,
		})
		area.Destroying:Fire()
		expect.eq(unowned.dragging:peek(), nil, "area.Destroying cleans up Adjust drag")
		unowned:Destroy()

		-- Adjust.keys accepts Flux.Reactive<boolean>, wraps callback with Flux.bindContext,
		-- and accepts processed = true when GuiService.SelectedObject is active (not typing).
		const InputSeam = Testing.seam("Input")
		InputSeam.setTyping(false)
		const Ctx = Flux.context("default")
		const steps = {}
		local seenCtx = ""
		const activeSig = Flux.signal(true)
		const stopAdj = Ctx:provide("sliderCtx", function()
			return Adjust.keys(activeSig, function(dx, dy)
				table.insert(steps, { dx, dy })
				seenCtx = Ctx:get()
			end)
		end)
		Flux.flush()

		-- Normal unprocessed Right arrow steps (+1, 0).
		InputSeam.dispatchBegan(
			{ UserInputType = Compat.Enum.UserInputType.Keyboard, KeyCode = Compat.Enum.KeyCode.Right },
			false
		)
		expect.eq(steps, { { 1, 0 } })
		expect.eq(seenCtx, "sliderCtx", "Adjust.keys callback runs inside captured Flux context")

		-- Processed Right arrow while SelectedObject is set (gamepad/UI selection) still steps!
		InputSeam.setSelected({ Name = "SliderThumb" } :: any)
		InputSeam.dispatchBegan(
			{ UserInputType = Compat.Enum.UserInputType.Keyboard, KeyCode = Compat.Enum.KeyCode.Right },
			true
		)
		expect.eq(#steps, 2, "Adjust.keys accepts processed=true when SelectedObject is active")

		-- Reactive boolean = false blocks stepping.
		activeSig:set(false)
		Flux.flush()
		InputSeam.dispatchBegan(
			{ UserInputType = Compat.Enum.UserInputType.Keyboard, KeyCode = Compat.Enum.KeyCode.Left },
			false
		)
		expect.eq(#steps, 2, "inactive reactive gate blocks Adjust.keys")

		stopAdj()
		InputSeam.setSelected(nil)
		InputSeam.setTyping(nil)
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
		targets = { target },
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

ctest("adjust · disabling or canceling a held drag ends it as canceled", function()
	Testing.reset()
	const move = Testing.seam("Pointer").dispatchMove
	const gui = Helpers.screen("FluxPrimitives.AdjustDisabledSpec")
	Helpers.sert.defer(function()
		gui:Destroy()
	end)
	const area = Flux.new "Frame" { Size = Compat.UDim2.fromOffset(120, 120), Parent = gui } :: Frame
	const target: any = { InputBegan = Helpers.fakeSignal() }
	const disabled = Flux.signal(false)
	const log = {}
	const drag = Adjust.drag({
		targets = { target },
		area = area,
		disabled = disabled,
		sound = false,
		haptics = false,
		onStart = function()
			table.insert(log, "start")
		end,
		onMove = function(position)
			table.insert(log, position.X)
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
	move(pointer(Kind.MouseMovement, 20))
	expect.eq(log, { "start", 10, 20 })
	disabled:set(true)
	move(pointer(Kind.MouseMovement, 30))
	move(pointer(Kind.MouseMovement, 40))
	expect.eq(log, { "start", 10, 20, "canceled" }, "the first move after disabling cancels the drag")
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
	-- Simulate thumb InputBegan through its Roblox signal or verify Interact.covered directly against thumb vs track.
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
