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

const Drag = FluxPrimitives.Drag
const Pointer = FluxPrimitives.Pointer

test(
	"drag · Destroy suppresses callbacks, post-destroy methods are no-ops, and callbacks capture Flux.bindContext",
	function()
		Testing.reset()
		const Ctx = Flux.context("default")
		const events = {}
		local seenCtx = ""
		local drag: any

		drag = Ctx:provide("dragCtx", function()
			return Drag.new({
				size = function()
					return Compat.Vector2.new(40, 40)
				end,
				area = function()
					return Compat.Vector2.new(300, 200)
				end,
				snap = 24,
				onDragStart = function()
					table.insert(events, "start")
					seenCtx = Ctx:get()
				end,
				onPositionChange = function()
					table.insert(events, "pos")
				end,
				onDragEnd = function()
					table.insert(events, "end")
				end,
			})
		end)

		-- Active gesture runs callbacks inside captured context.
		Testing.seam("Drag").gesture(drag, Compat.Vector2.new(10, 10), Compat.Vector2.new(80, 40), false)
		expect.eq(seenCtx, "dragCtx", "Drag callbacks run inside captured Flux context")
		expect.eq(drag.dragging:get(), true)

		-- Destroying mid-gesture suppresses onPositionChange and onDragEnd; post-destroy methods are safe no-ops.
		const countBeforeDestroy = #events
		drag:Destroy()
		expect.eq(#events, countBeforeDestroy, "Destroy() does not fire onDragEnd or onPositionChange")
		drag.setPosition(Compat.Vector2.new(100, 100))
		expect.eq(#events, countBeforeDestroy, "post-destroy setPosition suppresses callbacks cleanly")
		Testing.reset()
	end
)

test("pointer · isPrimary and headless follow returns safe noop", function()
	Testing.reset()
	expect.eq(Pointer.isPrimary({ UserInputType = Compat.Enum.UserInputType.MouseButton1 } :: any), true)
	expect.eq(Pointer.isPrimary({ UserInputType = Compat.Enum.UserInputType.Touch } :: any), true)
	expect.eq(Pointer.isPrimary({ UserInputType = Compat.Enum.UserInputType.Keyboard } :: any), false)
	const stop = Pointer.follow(
		{
			UserInputType = Compat.Enum.UserInputType.MouseButton1,
			UserInputState = Compat.Enum.UserInputState.End,
			Position = Compat.Vector2.new(10, 10),
		} :: any,
		function() end,
		function() end
	)
	stop()
	Testing.reset()
end)

ctest(
	"pointer · follow cancels early-ended deferred onEnd on scope destroy and cancels on WindowFocusReleased",
	function()
		Testing.reset()
		const InputSeam = Testing.seam("Input")

		local endCalls = 0
		const endedInput: any = {
			UserInputType = Compat.Enum.UserInputType.MouseButton1,
			UserInputState = Compat.Enum.UserInputState.End,
			Position = Compat.Vector2.new(10, 10),
		}
		const earlyScope = Flux.scope(function()
			Pointer.follow(endedInput, function() end, function()
				endCalls += 1
			end)
		end)
		earlyScope:Destroy()
		Helpers.drain()
		expect.eq(endCalls, 0, "early-ended Pointer.follow cancels deferred onEnd when owning scope disposes")

		local cancelledOnBlur: boolean? = nil
		const liveInput: any = {
			UserInputType = Compat.Enum.UserInputType.MouseButton1,
			UserInputState = Compat.Enum.UserInputState.Begin,
			Position = Compat.Vector2.new(10, 10),
		}
		const stopFollow = Pointer.follow(liveInput, function() end, function(cancelled)
			cancelledOnBlur = cancelled
		end)
		InputSeam.dispatchFocusReleased(nil)
		expect.eq(cancelledOnBlur, true, "main-viewport Pointer.follow cancels gesture on WindowFocusReleased")
		stopFollow()
		Testing.reset()
	end
)

ctest("drag · works under non-PlayerGui LayerCollectors and snaps to edge", function()
	const hostFolder = Instance.new("Folder")
	hostFolder.Name = "DragLayerCollectorHost"
	const surfaceGui = Instance.new("SurfaceGui")
	surfaceGui.Name = "NonPlayerDragLayer"
	surfaceGui.Parent = hostFolder

	const holder = Instance.new("Frame")
	holder.Name = "Branch"
	holder.Size = UDim2.fromOffset(300, 200)
	holder.Parent = surfaceGui

	const scope, built = Flux.scope(function()
		const scroller = Flux.new("ScrollingFrame")({
			Name = "DragScroll",
			Size = UDim2.fromOffset(240, 160),
			CanvasSize = UDim2.fromOffset(240, 400),
			Parent = holder,
		})
		const handle = Flux.new("Frame")({
			Name = "DragHandle",
			Size = UDim2.fromOffset(48, 48),
			Parent = scroller,
		})
		const drag = Drag.new({
			size = function()
				return Vector2.new(48, 48)
			end,
			area = function()
				return Vector2.new(240, 160)
			end,
			snap = 24,
			flush = true,
		})
		const detach = drag.attach(handle)
		return { drag = drag, detach = detach }
	end)

	Testing.seam("Drag").gesture(built.drag, Vector2.new(10, 10), Vector2.new(220, 20), false)
	expect.eq(built.drag.dragging:get(), true)
	expect.eq(built.drag.snapCandidate:get(), "right", "tracks edge snap candidate during gesture")
	Testing.seam("Drag").gesture(built.drag, Vector2.new(10, 10), Vector2.new(220, 20), true)
	expect.eq(built.drag.dragging:get(), false)
	expect.eq(built.drag.edge:get(), "right", "parks against edge on release")

	built.detach()
	built.drag:Destroy()
	scope:Destroy()
	hostFolder:Destroy()
end)

ctest(
	"pointer · follow restores ancestor ScrollingFrame ScrollingEnabled when target or scope is destroyed",
	function()
		const PointerSeam = Testing.seam("Pointer")
		const gui = Helpers.screen("FluxPrimitives.PointerFollowSpec")
		const scroller = Flux.new "ScrollingFrame" {
			Size = UDim2.fromOffset(200, 200),
			CanvasSize = UDim2.fromOffset(400, 400),
			ScrollingEnabled = true,
			Parent = gui,
		} :: ScrollingFrame
		const target1 = Flux.new "Frame" { Size = UDim2.fromOffset(120, 40), Parent = scroller }
		const fakeTouch1: any = {
			UserInputType = Compat.Enum.UserInputType.Touch,
			Position = { X = 10, Y = 10 },
		}
		Pointer.follow(fakeTouch1, function() end, nil, { target = target1, axis = "x" })
		fakeTouch1.Position = { X = 40, Y = 10 }
		PointerSeam.dispatchMove(fakeTouch1)
		expect.eq(scroller.ScrollingEnabled, false, "claim disables ancestor ScrollingEnabled")
		target1:Destroy()
		expect.eq(scroller.ScrollingEnabled, true, "target Destroying restores ancestor ScrollingEnabled")

		const target2 = Flux.new "Frame" { Size = UDim2.fromOffset(120, 40), Parent = scroller }
		const fakeTouch2: any = {
			UserInputType = Compat.Enum.UserInputType.Touch,
			Position = { X = 10, Y = 10 },
		}
		const followScope = Flux.scope(function()
			Pointer.follow(fakeTouch2, function() end, nil, { target = target2, axis = "x" })
		end)
		fakeTouch2.Position = { X = 40, Y = 10 }
		PointerSeam.dispatchMove(fakeTouch2)
		expect.eq(scroller.ScrollingEnabled, false, "second claim disables ancestor ScrollingEnabled")
		followScope:Destroy()
		expect.eq(scroller.ScrollingEnabled, true, "owning scope teardown restores ancestor ScrollingEnabled")
		gui:Destroy()
	end
)
