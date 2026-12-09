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
const expect = Helpers.expect

const Adjust = FluxPrimitives.Adjust

test(
	"adjust · headless-safe drag/keys handles, scope cleanup, area.Destroying, and processed=true with SelectedObject",
	function()
		Testing.reset()
		const dragging, stopDrag = Adjust.drag({
			targets = {},
			area = nil :: any,
			onMove = function() end,
		})
		expect.eq(dragging:get(), false)
		const selected = Flux.signal(true)
		const stopKeys = Adjust.keys(selected, function() end)
		stopDrag()
		stopDrag()
		stopKeys()
		stopKeys()
		expect.eq(dragging:peek(), nil)

		-- Scope cleanup disposes dragging signal and detaches on area.Destroying.
		const area: any = {
			AbsolutePosition = Compat.Vector2.zero,
			AbsoluteSize = Compat.Vector2.new(100, 100),
			Destroying = Helpers.fakeSignal(),
		}
		local dragSignal: any
		const adjScope = Flux.scope(function()
			dragSignal = Adjust.drag({
				targets = {},
				area = area,
				onMove = function() end,
			})
			Adjust.keys(false, function() end)
		end)
		expect.eq(dragSignal:peek(), false)
		adjScope:Destroy()
		expect.eq(dragSignal:peek(), nil, "Adjust scope teardown disposes dragging signal")
		const drag2, stop2 = Adjust.drag({
			targets = {},
			area = area,
			onMove = function() end,
		})
		area.Destroying:Fire()
		expect.eq(drag2:peek(), nil, "area.Destroying cleans up Adjust drag")
		stop2()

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
	local stopReentrant: () -> () = nil :: any
	local dragging: any
	dragging, stopReentrant = Adjust.drag({
		targets = { target },
		area = area,
		sound = false,
		haptics = false,
		onStart = function()
			stopReentrant()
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
	expect.eq(dragging:peek(), nil, "re-entrant destroy disposes dragging signal")
	gui:Destroy()
	Testing.reset()
end)
