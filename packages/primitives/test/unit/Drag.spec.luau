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
		const el = Helpers.fakeElement(0, 0, 40, 40)

		drag = Ctx:provide("dragCtx", function()
			return Drag.new(el :: any, {
				size = function()
					return Compat.Vector2.new(40, 40)
				end,
				area = function()
					return Compat.Vector2.new(300, 200)
				end,
				bind = false,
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
		expect.eq(Drag.of(el :: any), drag, "Drag.of resolves registered drag handle")

		-- Active gesture runs callbacks inside captured context.
		Testing.seam("Drag").gesture(drag, Compat.Vector2.new(10, 10), Compat.Vector2.new(80, 40), false)
		expect.eq(seenCtx, "dragCtx", "Drag callbacks run inside captured Flux context")
		expect.eq(drag.dragging:get(), true)

		-- Destroying mid-gesture suppresses onPositionChange and onDragEnd; post-destroy methods are safe no-ops.
		const countBeforeDestroy = #events
		drag:Destroy()
		expect.eq(Drag.of(el :: any), nil, "Drag.of clears on Destroy")
		expect.eq(#events, countBeforeDestroy, "Destroy() does not fire onDragEnd or onPositionChange")
		drag.setPosition(Compat.Vector2.new(100, 100))
		expect.eq(#events, countBeforeDestroy, "post-destroy setPosition suppresses callbacks cleanly")
		Testing.reset()
	end
)

test(
	"drag · element-first auto-measurement, AnchorPoint udim2, box-based snapCandidate, axis, and keepClear",
	function()
		Testing.reset()
		const parentSizeSig = Helpers.fakeSignal()
		const parent: any = {
			AbsolutePosition = Compat.Vector2.new(100, 50),
			AbsoluteSize = Compat.Vector2.new(400, 300),
			Destroying = Helpers.fakeSignal(),
			IsA = function(_, cls: string)
				return cls == "Frame" or cls == "GuiObject" or cls == "GuiBase2d"
			end,
			GetChildren = function()
				return {}
			end,
			GetPropertyChangedSignal = function(_, prop: string)
				return if prop == "AbsoluteSize" then parentSizeSig else Helpers.fakeSignal()
			end,
		}
		const panel: any = Helpers.fakeElement(180, 110, 120, 80, { "InputBegan" })
		panel.Parent = parent
		panel.AnchorPoint = Compat.Vector2.new(0.5, 0.5)
		panel.Position = Compat.UDim2.fromScale(0.5, 0.5)
		panel.IsA = function(_, cls: string)
			return cls == "Frame" or cls == "GuiObject" or cls == "GuiBase2d"
		end
		panel.GetChildren = function()
			return {}
		end
		panel.GetPropertyChangedSignal = function()
			return Helpers.fakeSignal()
		end

		const clearBox = Helpers.fakeElement(100, 50, 80, 300)
		const drag = Drag.new(panel, {
			snap = 20,
			keepClear = { clearBox :: any },
		})
		Flux.flush()

		-- Preserves initial rendered top-left offset (180 - 100 = 80, 110 - 50 = 60) and pairs udim2 with AnchorPoint (0.5, 0.5)!
		expect.eq(
			drag.position:get(),
			Compat.Vector2.new(80, 60),
			"preserves initial layout top-left offset in parent units"
		)
		expect.eq(
			drag.udim2:get(),
			Compat.UDim2.fromOffset(80 + 60, 60 + 40),
			"drag.udim2 offsets by AnchorPoint * size"
		)
		expect.eq(panel.Position, Compat.UDim2.fromOffset(140, 100), "bind = true writes Position = drag.udim2")

		-- Box-based snapCandidate: grabbing left side of 120px-wide panel at screen x=190 (offset 10 inside panel)
		-- and dragging to screen x=385 places panel top-left at 275, right edge at 395 (5px from 400 right edge <= 20 snap)!
		-- Old cursor-based snap saw cursor x=285 (115px from right edge) and failed to snap!
		const gesture = Testing.seam("Drag").gesture
		gesture(drag, Compat.Vector2.new(190, 130), Compat.Vector2.new(385, 130), false)
		expect.eq(drag.snapCandidate:get(), "right", "box-based snapCandidate detects right edge of wide panel")
		gesture(drag, Compat.Vector2.new(385, 130), Compat.Vector2.new(385, 130), true)
		expect.eq(drag.edge:get(), "right", "wide panel snaps to right boundary on release")
		expect.eq(drag.position:get().X, 400 - 120)

		-- Dropping over keepClear region (x = 0..80 in parent coordinates) pushes panel clear to x = 80!
		drag.setPosition(Compat.Vector2.new(10, 80))
		expect.eq(drag.position:get().X, 80, "keepClear nudges settled panel clear of reserved region")

		drag:Destroy()
		Testing.reset()
	end
)

test("drag · a parent resized mid-drag leaves later size, margin, and edge changes watched", function()
	Testing.reset()
	const area = Flux.signal(Compat.Vector2.new(300, 200))
	const size = Flux.signal(Compat.Vector2.new(40, 40))
	const margin = Flux.signal(0)
	const drag = Drag.new(nil :: any, {
		size = function()
			return size:get()
		end,
		area = function()
			return area:get()
		end,
		defaultPosition = Compat.Vector2.zero,
		bind = false,
		margin = margin,
		snap = false,
	})
	const gesture = Testing.seam("Drag").gesture
	gesture(drag, Compat.Vector2.zero, Compat.Vector2.new(260, 100), false)
	area:set(Compat.Vector2.new(280, 200))
	Flux.flush()
	gesture(drag, Compat.Vector2.zero, Compat.Vector2.new(260, 0), true)
	expect.eq(drag.position:peek(), Compat.Vector2.new(240, 100))

	size:set(Compat.Vector2.new(80, 40))
	Flux.flush()
	expect.eq(drag.position:peek(), Compat.Vector2.new(200, 100), "a wider panel moves back inside")
	margin:set(10)
	Flux.flush()
	expect.eq(drag.position:peek(), Compat.Vector2.new(190, 100), "a new margin moves it in again")
	drag:Destroy()
	Testing.reset()
end)

ctest(
	"drag · waits for Pointer.SLOP by default while firing onPress immediately, and disabling ends held drag",
	function()
		Testing.reset()
		const target: any = {
			InputBegan = Helpers.fakeSignal(),
			IsA = function(_, className)
				return className == "LayerCollector"
			end,
			FindFirstAncestorWhichIsA = function()
				return nil
			end,
		}
		const function pointer(kind: any, x: number): any
			return { UserInputType = kind, Position = Compat.Vector3.new(x, 0, 0) }
		end
		const Kind = Compat.Enum.UserInputType
		const move = Testing.seam("Pointer").dispatchMove

		-- 1. Default slop = Pointer.SLOP: onPress runs immediately, <10px movement does NOT enter dragging!
		local pressCalls, slopStarts = 0, 0
		const slopDrag = Drag.new(target, {
			size = function()
				return Compat.Vector2.new(40, 40)
			end,
			area = function()
				return Compat.Vector2.new(300, 200)
			end,
			defaultPosition = Compat.Vector2.zero,
			bind = false,
			onPress = function()
				pressCalls += 1
			end,
			onDragStart = function()
				slopStarts += 1
			end,
		})
		target.InputBegan:Fire(pointer(Kind.MouseButton1, 0))
		expect.eq(pressCalls, 1, "onPress fires immediately on InputBegan before slop")
		expect.eq(slopStarts, 0, "onDragStart waits for Pointer.SLOP")
		move(pointer(Kind.MouseMovement, 5))
		expect.eq(slopDrag.dragging:peek(), false, "5px movement (< Pointer.SLOP) does not start drag")
		move(pointer(Kind.MouseMovement, 25))
		expect.eq(slopDrag.dragging:peek(), true, "crossing Pointer.SLOP activates dragging")
		expect.eq(slopStarts, 1)
		slopDrag:Destroy()

		-- 2. slop = 0 immediate drag + disabling mid-drag ends it on the next move.
		const disabled = Flux.signal(false)
		const log = {}
		const drag = Drag.new(target, {
			size = function()
				return Compat.Vector2.new(40, 40)
			end,
			area = function()
				return Compat.Vector2.new(300, 200)
			end,
			defaultPosition = Compat.Vector2.zero,
			bind = false,
			slop = 0,
			disabled = disabled,
			snap = false,
			onDragStart = function()
				table.insert(log, "start")
			end,
			onDragEnd = function(position)
				table.insert(log, position.X)
			end,
		})
		target.InputBegan:Fire(pointer(Kind.MouseButton1, 0))
		move(pointer(Kind.MouseMovement, 50))
		disabled:set(true)
		move(pointer(Kind.MouseMovement, 90))
		move(pointer(Kind.MouseMovement, 120))
		expect.eq(log, { "start", 50 }, "the drag ends where it was")
		expect.eq(drag.dragging:peek(), false)
		disabled:set(false)
		target.InputBegan:Fire(pointer(Kind.MouseButton1, 0))
		expect.eq(#log, 3, "the next press starts a new drag without waiting for the old release")
		drag:Destroy()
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
		const drag = Drag.new(handle, {
			size = function()
				return Vector2.new(48, 48)
			end,
			area = function()
				return Vector2.new(240, 160)
			end,
			defaultPosition = Vector2.zero,
			snap = 24,
			flush = true,
		})
		return { drag = drag }
	end)

	Testing.seam("Drag").gesture(built.drag, Vector2.new(10, 10), Vector2.new(220, 20), false)
	expect.eq(built.drag.dragging:get(), true)
	expect.eq(built.drag.snapCandidate:get(), "right", "tracks edge snap candidate during gesture")
	Testing.seam("Drag").gesture(built.drag, Vector2.new(10, 10), Vector2.new(220, 20), true)
	expect.eq(built.drag.dragging:get(), false)
	expect.eq(built.drag.edge:get(), "right", "parks against edge on release")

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

test("drag · Flux.model position syncs bidirectionally", function()
	Testing.reset()
	const posSig = Flux.signal(Compat.Vector2.new(10, 20))
	const drag = Drag.new(nil :: any, {
		size = function()
			return Compat.Vector2.new(40, 40)
		end,
		area = function()
			return Compat.Vector2.new(200, 200)
		end,
		position = Flux.model(posSig),
		bind = false,
		snap = false,
	})
	expect.eq(drag.position:get(), Compat.Vector2.new(10, 20))
	drag.setPosition(Compat.Vector2.new(80, 90))
	expect.eq(posSig:get(), Compat.Vector2.new(80, 90), "Drag.new writes back to Flux.model signal")
	posSig:set(Compat.Vector2.new(30, 40))
	expect.eq(drag.position:get(), Compat.Vector2.new(30, 40), "Drag.new reflects external model signal writes")
	drag:Destroy()
	Testing.reset()
end)

ctest(
	"pointer · synchronous stop during scroll claim restores lease and suppresses onMove; PluginGui emits synthetic Delta",
	function()
		Testing.reset()
		const PointerSeam = Testing.seam("Pointer")
		const gui = Helpers.screen("FluxPrimitives.PointerReentrantSpec")
		const scroller = Flux.new "ScrollingFrame" {
			Size = UDim2.fromOffset(200, 200),
			CanvasSize = UDim2.fromOffset(400, 400),
			ScrollingEnabled = true,
			Parent = gui,
		} :: ScrollingFrame
		const target = Flux.new "Frame" { Size = UDim2.fromOffset(120, 40), Parent = scroller }
		const fakeTouch: any = {
			UserInputType = Compat.Enum.UserInputType.Touch,
			Position = { X = 10, Y = 10 },
		}

		local stopFollow: () -> () = function() end
		local moveCalls = 0
		const conn = scroller:GetPropertyChangedSignal("ScrollingEnabled"):Connect(function()
			if not scroller.ScrollingEnabled then
				stopFollow()
			end
		end)
		stopFollow = Pointer.follow(fakeTouch, function()
			moveCalls += 1
		end, nil, { target = target, axis = "x" })
		fakeTouch.Position = { X = 40, Y = 10 }
		PointerSeam.dispatchMove(fakeTouch)
		conn:Disconnect()
		expect.eq(scroller.ScrollingEnabled, true, "synchronous stop during claim restores ScrollingEnabled")
		expect.eq(moveCalls, 0, "synchronous stop during claim suppresses onMove")

		local mousePos = Compat.Vector2.new(10, 20)
		const fakePluginGui: any = {
			WindowFocusReleased = Helpers.fakeSignal(),
			DescendantAdded = Helpers.fakeSignal(),
			DescendantRemoving = Helpers.fakeSignal(),
			AncestryChanged = Helpers.fakeSignal(),
			Destroying = Helpers.fakeSignal(),
			IsA = function(_, cls: string)
				return cls == "PluginGui" or cls == "LayerCollector"
			end,
			GetDescendants = function()
				return {}
			end,
			GetRelativeMousePosition = function()
				return mousePos
			end,
		}
		const pluginTarget: any = {
			Destroying = Helpers.fakeSignal(),
			FindFirstAncestorWhichIsA = function(_, cls: string)
				return if cls == "PluginGui" then fakePluginGui else nil
			end,
		}
		const mouseInput: any = {
			UserInputType = Compat.Enum.UserInputType.MouseButton1,
			UserInputState = Compat.Enum.UserInputState.Begin,
			Position = Compat.Vector3.new(10, 20, 0),
		}
		const seen: { { pos: Vector2, state: any, delta: Vector3, kind: any } } = {}
		const stopPlugin = Pointer.follow(mouseInput, function(pos: Vector2, changed: any)
			table.insert(seen, {
				pos = pos,
				state = changed.UserInputState,
				delta = changed.Delta,
				kind = changed.UserInputType,
			})
		end, nil, { target = pluginTarget })

		mousePos = Compat.Vector2.new(25, 45)
		Helpers.advance(1 / 60, 1 / 60)
		mousePos = Compat.Vector2.new(20, 50)
		Helpers.advance(1 / 60, 1 / 60)
		stopPlugin()

		expect.eq(#seen, 2, "PluginGui mouse follow emits one synthetic move per position change")
		expect.eq(seen[1].kind, Compat.Enum.UserInputType.MouseMovement)
		expect.eq(seen[1].state, Compat.Enum.UserInputState.Change)
		expect.eq(seen[1].delta, Compat.Vector3.new(15, 25, 0), "first synthetic move computes Delta from start")
		expect.eq(
			seen[2].delta,
			Compat.Vector3.new(-5, 5, 0),
			"subsequent synthetic move computes frame-to-frame Delta"
		)

		gui:Destroy()
		Testing.reset()
	end
)

test("drag · Destroy disposes derived controlled position node but preserves Flux.model signal", function()
	Testing.reset()

	const sourceSig = Flux.signal(Compat.Vector2.new(12, 24))
	local controlledPosDestroyed = 0
	const scope = Flux.scope(function()
		const drag = Drag.new(nil :: any, {
			size = function()
				return Compat.Vector2.new(40, 40)
			end,
			area = function()
				return Compat.Vector2.new(200, 200)
			end,
			position = sourceSig,
			bind = false,
			snap = false,
		})
		expect.eq(drag.position:get(), Compat.Vector2.new(12, 24))
		drag.position:onDestroy(function()
			controlledPosDestroyed += 1
		end)
		drag:Destroy()
		expect.eq(controlledPosDestroyed, 1, "controlled signal Drag:Destroy() disposes derived position node once")
		sourceSig:set(Compat.Vector2.new(50, 60))
		expect.eq(sourceSig:get(), Compat.Vector2.new(50, 60), "source signal remains live after Drag:Destroy()")
	end)
	scope:Destroy()
	expect.eq(controlledPosDestroyed, 1, "scope teardown does not double-dispose controlled Drag position")

	const sourceComputed = Flux.computed(function()
		return sourceSig:get() + Compat.Vector2.new(1, 2)
	end)
	local computedDragPosDestroyed = 0
	const dragComputed = Drag.new(nil :: any, {
		size = function()
			return Compat.Vector2.new(40, 40)
		end,
		area = function()
			return Compat.Vector2.new(200, 200)
		end,
		position = sourceComputed,
		bind = false,
		snap = false,
	})
	expect.eq(dragComputed.position:get(), Compat.Vector2.new(51, 62))
	dragComputed.position:onDestroy(function()
		computedDragPosDestroyed += 1
	end)
	dragComputed:Destroy()
	expect.eq(computedDragPosDestroyed, 1, "controlled computed Drag:Destroy() disposes derived position node")
	sourceSig:set(Compat.Vector2.new(70, 80))
	expect.eq(sourceComputed:get(), Compat.Vector2.new(71, 82), "source computed remains live after Drag:Destroy()")
	sourceComputed:Destroy()
	sourceSig:Destroy()

	const modelSig = Flux.signal(Compat.Vector2.new(5, 10))
	local modelDestroyed = 0
	modelSig:onDestroy(function()
		modelDestroyed += 1
	end)
	const dragModel = Drag.new(nil :: any, {
		size = function()
			return Compat.Vector2.new(40, 40)
		end,
		area = function()
			return Compat.Vector2.new(200, 200)
		end,
		position = Flux.model(modelSig),
		bind = false,
		snap = false,
	})
	expect.eq(dragModel.position, modelSig)
	dragModel:Destroy()
	expect.eq(modelDestroyed, 0, "Drag:Destroy() does not destroy a Flux.model signal")
	modelSig:set(Compat.Vector2.new(15, 25))
	expect.eq(modelSig:get(), Compat.Vector2.new(15, 25))
	modelSig:Destroy()
	Testing.reset()
end)

ctest("pointer · PluginGui follow cancels cleanly if GetRelativeMousePosition throws or returns nil", function()
	Testing.reset()
	const function runCase(getter: any, label: string)
		const fakePluginGui: any = {
			WindowFocusReleased = Helpers.fakeSignal(),
			DescendantAdded = Helpers.fakeSignal(),
			DescendantRemoving = Helpers.fakeSignal(),
			AncestryChanged = Helpers.fakeSignal(),
			Destroying = Helpers.fakeSignal(),
			IsA = function(_, cls: string)
				return cls == "PluginGui" or cls == "LayerCollector"
			end,
			GetDescendants = function()
				return {}
			end,
			GetRelativeMousePosition = getter,
		}
		const pluginTarget: any = {
			Destroying = Helpers.fakeSignal(),
			FindFirstAncestorWhichIsA = function(_, cls: string)
				return if cls == "PluginGui" then fakePluginGui else nil
			end,
		}
		const mouseInput: any = {
			UserInputType = Compat.Enum.UserInputType.MouseButton1,
			UserInputState = Compat.Enum.UserInputState.Begin,
			Position = Compat.Vector3.new(10, 20, 0),
		}
		local moves = 0
		local endedCount = 0
		local wasCancelled = false
		const stop = Pointer.follow(mouseInput, function()
			moves += 1
		end, function(cancelled: boolean)
			endedCount += 1
			wasCancelled = cancelled
		end, { target = pluginTarget })

		Helpers.advance(1 / 60, 1 / 60)
		Helpers.advance(1 / 60, 1 / 60)
		expect.eq(moves, 0, `{label}: no move emitted`)
		expect.eq(endedCount, 1, `{label}: cancels exactly once`)
		expect.eq(wasCancelled, true, `{label}: reports cancelled = true`)
		stop()
		fakePluginGui.Destroying:Fire()
	end

	runCase(function()
		error("lacking capability Plugin")
	end, "throwing GetRelativeMousePosition")
	runCase(function()
		return nil
	end, "nil GetRelativeMousePosition return")
	runCase(nil, "missing GetRelativeMousePosition method")
	Testing.reset()
end)

test("drag · re-entrant detach during onDragStart skips Pointer.follow and finishes drag cleanly", function()
	Testing.reset()
	const PointerSeam = Testing.seam("Pointer")
	local detach: (() -> ())? = nil
	local startCount = 0
	local endCount = 0
	const drag = Drag.new(nil :: any, {
		size = function()
			return Compat.Vector2.new(40, 40)
		end,
		area = function()
			return Compat.Vector2.new(200, 200)
		end,
		defaultPosition = Compat.Vector2.new(10, 20),
		bind = false,
		slop = 0,
		snap = false,
		onDragStart = function()
			startCount += 1
			if detach ~= nil then
				detach()
			end
		end,
		onDragEnd = function()
			endCount += 1
		end,
	})

	const beganSig = Helpers.fakeSignal()
	const target: any = {
		InputBegan = beganSig,
		Destroying = Helpers.fakeSignal(),
		IsA = function(_, cls: string)
			return cls == "Frame" or cls == "GuiObject"
		end,
		FindFirstChildWhichIsA = function()
			return nil
		end,
		FindFirstAncestorWhichIsA = function()
			return nil
		end,
	}
	detach = drag.attach(target)

	const pressInput: any = {
		UserInputType = Compat.Enum.UserInputType.MouseButton1,
		UserInputState = Compat.Enum.UserInputState.Begin,
		Position = Compat.Vector3.new(10, 20, 0),
	}
	beganSig:Fire(pressInput)

	expect.eq(startCount, 1, "onDragStart fired")
	expect.eq(drag.dragging:peek(), false, "re-entrant detach finishes drag instead of sticking dragging = true")
	expect.eq(endCount, 1, "onDragEnd fired once on re-entrant detach")
	expect.eq(beganSig:listeners(), 0, "target InputBegan was disconnected")

	PointerSeam.dispatchMove({
		UserInputType = Compat.Enum.UserInputType.MouseMovement,
		Position = Compat.Vector3.new(90, 120, 0),
	})
	expect.eq(drag.position:peek(), Compat.Vector2.new(10, 20), "position stayed unchanged with no leaked follow")
	expect.eq(endCount, 1, "no duplicate onDragEnd after re-entrant detach")

	drag:Destroy()
	Testing.reset()
end)

ctest("drag · re-entrant detach during onDragStart skips live Pointer.follow on Roblox", function()
	Testing.reset()
	const PointerSeam = Testing.seam("Pointer")
	const gui = Helpers.screen("FluxPrimitives.DragReentrantDetachSpec")
	const target = Flux.new "Frame" { Size = UDim2.fromOffset(40, 40), Parent = gui }
	local detach: (() -> ())? = nil
	local startCount = 0
	local endCount = 0
	const drag = Drag.new(nil :: any, {
		size = function()
			return Vector2.new(40, 40)
		end,
		area = function()
			return Vector2.new(200, 200)
		end,
		defaultPosition = Vector2.new(10, 20),
		bind = false,
		slop = 0,
		snap = false,
		onDragStart = function()
			startCount += 1
			if detach ~= nil then
				detach()
			end
		end,
		onDragEnd = function()
			endCount += 1
		end,
	})
	const beganSig = Helpers.fakeSignal()
	const mockTarget: any = setmetatable({
		InputBegan = beganSig,
		Destroying = Helpers.fakeSignal(),
		IsA = function(_, cls: string)
			return cls == "Frame" or cls == "GuiObject"
		end,
		FindFirstChildWhichIsA = function()
			return nil
		end,
		FindFirstAncestorWhichIsA = function()
			return nil
		end,
	}, { __type = "Instance" })
	detach = drag.attach(mockTarget)
	beganSig:Fire({
		UserInputType = Enum.UserInputType.MouseButton1,
		UserInputState = Enum.UserInputState.Begin,
		Position = Vector3.new(10, 20, 0),
	})
	expect.eq(startCount, 1)
	expect.eq(drag.dragging:peek(), false)
	expect.eq(endCount, 1)
	PointerSeam.dispatchMove({
		UserInputType = Enum.UserInputType.MouseMovement,
		Position = Vector3.new(120, 140, 0),
	})
	expect.eq(drag.position:peek(), Vector2.new(10, 20), "live Pointer.follow was never registered after detach")
	drag:Destroy()
	target:Destroy()
	gui:Destroy()
	Testing.reset()
end)
