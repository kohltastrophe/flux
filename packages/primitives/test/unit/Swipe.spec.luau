--!nonstrict
local Helpers
if game ~= nil then
	Helpers =
		require(game:GetService("ReplicatedStorage"):WaitForChild("FluxPrimitives.unit"):WaitForChild("Helpers")) :: any
else
	Helpers = require("./Helpers")
end
const Testing = Helpers.Testing

const Flux = Helpers.Flux
const Compat = Helpers.Compat
const Swipe = Helpers.FluxPrimitives.Swipe

const test = Helpers.test
const ptest = Helpers.ptest
const expect = Helpers.expect
const settle = Helpers.settle

const Enum = Compat.Enum
const Vector2 = Compat.Vector2
const swipeSeam = Testing.seam("Swipe")

const function nextGesture()
	Helpers.advance(0.26)
end

const fakeSignal = Helpers.fakeSignal

const function fakeElement()
	return Helpers.fakeElement(0, 0, 100, 100, { "InputBegan", "InputChanged", "TouchSwipe" })
end

const function fakeInput(kind, startPos, endPos)
	const changed = fakeSignal()
	const state = Enum.UserInputState.Begin
	const input = {
		UserInputType = kind,
		Position = startPos,
		UserInputState = state,
		GetPropertyChangedSignal = function(_, prop)
			if prop == "UserInputState" then
				return changed
			end
			return fakeSignal()
		end,
	}
	const function move(newPos)
		input.Position = newPos
		changed:Fire()
	end
	const function finish()
		input.Position = endPos
		input.UserInputState = Enum.UserInputState.End
		changed:Fire()
	end
	return input, finish, move
end

test("swipe · recognizes the directions its axis allows, and debounces", function()
	for _, case in
		{
			{ axis = "x", swipes = { "up", "down", "left", "right" }, heard = { "left" } },
			{ axis = "y", swipes = { "left", "right", "down" }, heard = { "down" } },
			{ axis = "both", swipes = { "up" }, heard = { "up" } },
		}
	do
		const target = fakeElement()
		const received = {}
		const handle = Swipe.new(target :: any, {
			axis = case.axis,
			onSwipe = function(dir)
				table.insert(received, dir)
			end,
		})
		expect.eq(Swipe.of(target :: any), handle, "the target is registered")
		for _, direction in case.swipes do
			swipeSeam.swipe(handle, direction)
		end
		expect.eq(received, case.heard, `axis {case.axis}`)
		handle:Destroy()
		expect.eq(Swipe.of(target :: any), nil, "unregistered on destroy")
	end
end)

test("swipe · disabled reactive state suppresses callbacks", function()
	const target = fakeElement()
	const disabled = Flux.signal(true)
	const received = {}
	const handle = Swipe.new(target :: any, {
		axis = "x",
		disabled = disabled,
		onSwipe = function(dir)
			table.insert(received, dir)
		end,
	})

	swipeSeam.swipe(handle, "left")
	expect.eq(received, {}, "no swipe while disabled")

	disabled:set(false)
	swipeSeam.swipe(handle, "left")
	expect.eq(received, { "left" }, "swipe triggered once enabled")

	handle:Destroy()
end)

test("swipe · pointer drag tracking recognizes swipes via InputBegan", function()
	const target = fakeElement()
	const received = {}
	const handle = Swipe.new(target :: any, {
		axis = "x",
		minDistance = 25,
		maxDuration = 0.5,
		onSwipe = function(dir)
			table.insert(received, dir)
		end,
	})

	const input, finish = fakeInput(Enum.UserInputType.Touch, Vector2.new(100, 50), Vector2.new(50, 50))
	target.InputBegan:Fire(input)
	finish()
	expect.eq(received, { "left" }, "touch drag recognized as swipe left")

	handle:Destroy()
end)

test("swipe · small movement or vertical drag does not trigger horizontal swipe", function()
	const target = fakeElement()
	const received = {}
	const handle = Swipe.new(target :: any, {
		axis = "x",
		minDistance = 30,
		onSwipe = function(dir)
			table.insert(received, dir)
		end,
	})

	const inputSmall, finishSmall = fakeInput(Enum.UserInputType.Touch, Vector2.new(50, 50), Vector2.new(60, 50))
	target.InputBegan:Fire(inputSmall)
	finishSmall()
	expect.eq(received, {}, "small motion ignored")

	const inputVert, finishVert = fakeInput(Enum.UserInputType.Touch, Vector2.new(50, 50), Vector2.new(55, 120))
	target.InputBegan:Fire(inputVert)
	finishVert()
	expect.eq(received, {}, "vertical movement ignored for horizontal axis")

	handle:Destroy()
end)

test("swipe · native TouchSwipe event deduplicates with pointer tracking", function()
	const target = fakeElement()
	const received = {}
	local releases = 0
	const handle = Swipe.new(target :: any, {
		axis = "x",
		minDistance = 25,
		onRelease = function()
			releases += 1
		end,
		onSwipe = function(dir)
			table.insert(received, dir)
		end,
	})

	const input, finish = fakeInput(Enum.UserInputType.Touch, Vector2.new(100, 50), Vector2.new(30, 50))
	target.InputBegan:Fire(input)

	target.TouchSwipe:Fire(Enum.SwipeDirection.Left, 1)
	expect.eq(received, { "left" }, "TouchSwipe fired once")

	finish()
	expect.eq(#received, 1, "finger lift did not double-trigger swipe")
	expect.eq(releases, 1, "native recognition still releases direct manipulation")
	target.TouchSwipe:Fire(Enum.SwipeDirection.Left, 1)
	expect.eq(#received, 1, "a native event without a tracked gesture is ignored")

	handle:Destroy()
end)

test("swipe · a held pointer keeps a second finger from starting another gesture", function()
	const target = fakeElement()
	const received = {}
	const handle = Swipe.new(target, {
		debounce = 0,
		onSwipe = function(dir)
			table.insert(received, dir)
		end,
	})
	const first, releaseFirst = fakeInput(Enum.UserInputType.Touch, Vector2.new(80, 50), Vector2.new(20, 50))
	const second, releaseSecond = fakeInput(Enum.UserInputType.Touch, Vector2.new(20, 50), Vector2.new(80, 50))
	target.InputBegan:Fire(first)
	target.InputBegan:Fire(second)
	releaseSecond()
	expect.eq(#received, 0, "the second finger cannot release the first gesture")
	releaseFirst()
	expect.eq(received, { "left" }, "only the first pointer navigates")
	handle:Destroy()
end)

test("swipe · cancellation releases once and teardown disconnects a held gesture", function()
	const target = fakeElement()
	local swipes, releases, moves = 0, 0, 0
	const handle = Swipe.new(target, {
		onSwipe = function()
			swipes += 1
		end,
		onDrag = function()
			moves += 1
		end,
		onRelease = function(velocity, delta)
			releases += 1
			expect.eq(velocity, Vector2.zero)
			expect.eq(delta, Vector2.zero)
		end,
	})
	const input, finish, changed = fakeInput(Enum.UserInputType.Touch, Vector2.new(50, 50), Vector2.new(150, 50))
	target.InputBegan:Fire(input)
	input.UserInputState = Enum.UserInputState.Cancel
	changed(Vector2.new(80, 50))
	finish()
	expect.eq(releases, 1, "queued release after cancellation does not run twice")
	expect.eq(swipes, 0, "a cancelled gesture never navigates")
	const held = fakeInput(Enum.UserInputType.Touch, Vector2.new(50, 50), Vector2.new(150, 50))
	target.InputBegan:Fire(held)
	handle:Destroy()
	target.InputChanged:Fire(held)
	expect.eq(moves, 0, "teardown disconnects movement while a pointer is held")
end)

test("swipe · disabling a held gesture releases it as canceled", function()
	const target = fakeElement()
	const disabled = Flux.signal(false)
	const swipes, releases = {}, {}
	const handle = Swipe.new(target, {
		disabled = disabled,
		onSwipe = function(direction)
			table.insert(swipes, direction)
		end,
		onRelease = function(velocity, delta)
			table.insert(releases, { velocity, delta })
		end,
	})
	const input, finish, move = fakeInput(Enum.UserInputType.Touch, Vector2.new(50, 50), Vector2.new(150, 50))
	target.InputBegan:Fire(input)
	move(Vector2.new(90, 50))
	target.InputChanged:Fire(input)
	disabled:set(true)
	finish()
	expect.eq(releases, { { Vector2.zero, Vector2.zero } }, "a dragged sheet hears that it should settle back")
	expect.eq(swipes, {})
	handle:Destroy()
end)

test("swipe · a press heard twice is judged once", function()
	const target = fakeElement()
	local judged = 0
	const handle = Swipe.new(target, {
		onSwipe = function() end,
		filter = function()
			judged += 1
			return false
		end,
	})
	const input = fakeInput(Enum.UserInputType.Touch, Vector2.new(50, 50), Vector2.new(150, 50))
	target.InputBegan:Fire(input)
	target.InputBegan:Fire(input)
	expect.eq(judged, 1)
	nextGesture()
	target.InputBegan:Fire(input)
	expect.eq(judged, 2, "Roblox may reuse the input for a later press")
	handle:Destroy()
end)

test("swipe · mouse movement tracking with allowMouse works via InputChanged", function()
	const target = fakeElement()
	const received = {}
	const handle = Swipe.new(target :: any, {
		axis = "x",
		allowMouse = true,
		minDistance = 25,
		onSwipe = function(dir)
			table.insert(received, dir)
		end,
	})

	const mouseBtn, finishMouse = fakeInput(Enum.UserInputType.MouseButton1, Vector2.new(100, 50), Vector2.new(100, 50))
	target.InputBegan:Fire(mouseBtn)

	const mouseMove = {
		UserInputType = Enum.UserInputType.MouseMovement,
		Position = Vector2.new(200, 50),
	}
	target.InputChanged:Fire(mouseMove)

	finishMouse()
	expect.eq(received, { "right" }, "mouse drag recognized as swipe right")

	handle:Destroy()
end)

ptest("swipe · LayerCollector descendant hit paths and global UserInputService cleanup", function()
	const LogService = game:GetService("LogService")
	const errors = {}
	const connection = LogService.MessageOut:Connect(function(message, kind)
		if kind == Enum.MessageType.MessageError then
			table.insert(errors, message)
		end
	end)

	const gui = Helpers.screen("FluxPrimitives.SwipeLayerSpec")
	const part = Instance.new("Part")
	part.Name = "SwipeSurfaceHost"
	part.Parent = workspace
	const surfaceGui = Instance.new("SurfaceGui")
	surfaceGui.Name = "SwipeSurface"
	surfaceGui.Parent = part

	const parentSwipes, nestedSwipes = {}, {}
	const scope, built = Flux.scope(function()
		const container = Flux.new("Frame")({
			Name = "Container",
			Position = UDim2.fromOffset(20, 20),
			Size = UDim2.fromOffset(320, 220),
			Parent = gui,
		})
		const childButton = Flux.new("TextButton")({
			Name = "ChildButton",
			Position = UDim2.fromOffset(120, 10),
			Size = UDim2.fromOffset(90, 40),
			Text = "Tap",
			Parent = container,
		})
		const scroller = Flux.new("ScrollingFrame")({
			Name = "HorizontalScroller",
			Position = UDim2.fromOffset(0, 110),
			Size = UDim2.fromOffset(140, 80),
			CanvasSize = UDim2.fromOffset(400, 80),
			ScrollingDirection = Enum.ScrollingDirection.X,
			Parent = container,
		})
		const nestedCard = Flux.new("Frame")({
			Name = "NestedCard",
			Position = UDim2.fromOffset(160, 110),
			Size = UDim2.fromOffset(140, 80),
			Parent = container,
		})
		const parentSwipe = Swipe.new(container, {
			axis = "x",
			onSwipe = function(dir)
				table.insert(parentSwipes, dir)
			end,
		})
		const nestedSwipe = Swipe.new(nestedCard, {
			axis = "x",
			onSwipe = function(dir)
				table.insert(nestedSwipes, dir)
			end,
		})
		return {
			container = container,
			childButton = childButton,
			scroller = scroller,
			nestedCard = nestedCard,
			parentSwipe = parentSwipe,
			nestedSwipe = nestedSwipe,
		}
	end)

	settle()
	expect.eq(built.container:FindFirstAncestorWhichIsA("LayerCollector"), gui, "container sits in ScreenGui")
	expect.eq(Swipe.of(built.container), built.parentSwipe, "parent Swipe registered")
	expect.eq(Swipe.of(built.nestedCard), built.nestedSwipe, "nested Swipe registered")

	const btnCenter = built.childButton.AbsolutePosition + built.childButton.AbsoluteSize / 2
	const okHits, btnHits = pcall(gui.GetGuiObjectsAtPosition, gui, btnCenter.X, btnCenter.Y)
	if okHits and #btnHits > 0 then
		const btnIdx, containerIdx = table.find(btnHits, built.childButton), table.find(btnHits, built.container)
		expect(
			btnIdx ~= nil and containerIdx ~= nil and btnIdx < containerIdx,
			"child button hits before swipe container"
		)
	end

	swipeSeam.swipe(built.parentSwipe, "left")
	swipeSeam.swipe(built.nestedSwipe, "right")
	expect.eq(parentSwipes, { "left" })
	expect.eq(nestedSwipes, { "right" })

	built.container.Parent = surfaceGui
	settle()
	expect.eq(built.container:FindFirstAncestorWhichIsA("LayerCollector"), surfaceGui)
	expect.eq(Swipe.of(built.container), built.parentSwipe)
	nextGesture()
	swipeSeam.swipe(built.parentSwipe, "right")
	expect.eq(parentSwipes, { "left", "right" })

	scope:Destroy()
	expect.eq(Swipe.of(built.container), nil, "parent Swipe unregisters on scope teardown")
	expect.eq(Swipe.of(built.nestedCard), nil, "nested Swipe unregisters on scope teardown")

	connection:Disconnect()
	gui:Destroy()
	part:Destroy()
	expect.eq(errors, {}, "zero runtime errors across LayerCollector hit-testing and teardown")
end)

test("swipe · descendantClaims queries BasePlayerGui over ScreenGui and guards InputSink reads", function()
	local queriedOn: any = nil
	const fakeScreenGui = {
		GetGuiObjectsAtPosition = function()
			queriedOn = "ScreenGui"
			error("ScreenGui has no GetGuiObjectsAtPosition", 0)
		end,
	}
	local hitList: { any } = {}
	const fakePlayerGui = {
		GetGuiObjectsAtPosition = function()
			queriedOn = "BasePlayerGui"
			return hitList
		end,
	}
	const target: any = {
		FindFirstAncestorWhichIsA = function(_, cls: string)
			if cls == "LayerCollector" then
				return fakeScreenGui
			elseif cls == "BasePlayerGui" then
				return fakePlayerGui
			end
			return nil
		end,
		IsA = function(_, cls: string)
			return cls == "GuiObject"
		end,
	}
	const childBtn: any = {
		InputSink = Enum.InputSink.Activate,
		IsA = function(_, cls: string)
			return cls == "GuiObject" or cls == "GuiButton"
		end,
		IsDescendantOf = function(_, anc: any)
			return anc == target
		end,
	}
	hitList = { childBtn, target }
	const input1: any = { Position = Vector2.new(10, 10) }
	expect.eq(
		swipeSeam.descendantClaims(target, input1, "x"),
		true,
		"queries BasePlayerGui and detects descendant GuiButton with non-None InputSink"
	)
	expect.eq(queriedOn, "BasePlayerGui")

	-- Throwing InputSink getter is guarded with pcall rather than crashing.
	const throwingBtn: any = setmetatable({
		IsA = function(_, cls: string)
			return cls == "GuiObject" or cls == "GuiButton"
		end,
		IsDescendantOf = function(_, anc: any)
			return anc == target
		end,
	}, {
		__index = function(_, k: string)
			if k == "InputSink" then
				error("InputSink not supported", 0)
			end
			return nil
		end,
	})
	hitList = { throwingBtn, target }
	const input2: any = { Position = Vector2.new(12, 12) }
	expect.eq(swipeSeam.descendantClaims(target, input2, "x"), false, "pcall guards throwing InputSink reads safely")
end)

test(
	"swipe · descendantClaims returns false when target omitted, honors Active/InputSink on non-buttons, and preserves ScrollingFrame axes",
	function()
		local hitList: { any } = {}
		const fakePlayerGui = {
			GetGuiObjectsAtPosition = function()
				return hitList
			end,
		}
		const target: any = {
			FindFirstAncestorWhichIsA = function(_, cls: string)
				if cls == "LayerCollector" or cls == "BasePlayerGui" then
					return fakePlayerGui
				end
				return nil
			end,
			IsA = function(_, cls: string)
				return cls == "GuiObject"
			end,
		}
		const function makeChild(opts: {
			active: boolean?,
			sink: any?,
			isScrollingFrame: boolean?,
			scrollingEnabled: boolean?,
			scrollingDir: any?,
		}): any
			return {
				Active = opts.active,
				InputSink = opts.sink,
				ScrollingEnabled = opts.scrollingEnabled,
				ScrollingDirection = opts.scrollingDir,
				IsA = function(_, cls: string)
					if opts.isScrollingFrame and cls == "ScrollingFrame" then
						return true
					end
					return cls == "GuiObject"
				end,
				IsDescendantOf = function(_, anc: any)
					return anc == target
				end,
			}
		end

		-- Missing target in hitList must not invent a claim.
		hitList = {}
		expect.eq(
			swipeSeam.descendantClaims(target, { Position = Vector2.new(1, 1) }, "x"),
			false,
			"empty GetGuiObjectsAtPosition returns false"
		)
		const sibling = makeChild({ active = false, sink = Enum.InputSink.None })
		sibling.IsDescendantOf = function()
			return false
		end
		hitList = { sibling }
		expect.eq(
			swipeSeam.descendantClaims(target, { Position = Vector2.new(2, 2) }, "x"),
			false,
			"target absent after non-claiming hits returns false"
		)

		-- Non-GuiButton descendants with Active = true or non-None InputSink claim the point.
		const activeFrame = makeChild({ active = true, sink = Enum.InputSink.None })
		hitList = { activeFrame, target }
		expect.eq(
			swipeSeam.descendantClaims(target, { Position = Vector2.new(3, 3) }, "x"),
			true,
			"Active = true non-button Frame claims swipe"
		)

		const sinkFrame = makeChild({ active = false, sink = Enum.InputSink.Activate })
		hitList = { sinkFrame, target }
		expect.eq(
			swipeSeam.descendantClaims(target, { Position = Vector2.new(4, 4) }, "x"),
			true,
			"non-None InputSink on non-button Frame claims swipe"
		)

		const passiveFrame = makeChild({ active = false, sink = Enum.InputSink.None })
		hitList = { passiveFrame, target }
		expect.eq(
			swipeSeam.descendantClaims(target, { Position = Vector2.new(5, 5) }, "x"),
			false,
			"passive Frame with Active = false and InputSink.None does not claim"
		)

		-- ScrollingFrame defaults to Active = true in Roblox, so perpendicular ScrollingDirection must not block.
		const vertScroller = makeChild({
			active = true,
			isScrollingFrame = true,
			scrollingEnabled = true,
			scrollingDir = Enum.ScrollingDirection.Y,
		})
		hitList = { vertScroller, target }
		expect.eq(
			swipeSeam.descendantClaims(target, { Position = Vector2.new(6, 6) }, "x"),
			false,
			"vertical ScrollingFrame with Active = true allows horizontal swipe"
		)
		expect.eq(
			swipeSeam.descendantClaims(target, { Position = Vector2.new(7, 7) }, "y"),
			true,
			"vertical ScrollingFrame claims vertical swipe"
		)
	end
)

test("swipe · descendantClaims ignores Interactable == false on self or ancestor", function()
	local hitList: { any } = {}
	const fakePlayerGui = {
		GetGuiObjectsAtPosition = function()
			return hitList
		end,
	}
	const target: any = {
		FindFirstAncestorWhichIsA = function(_, cls: string)
			if cls == "LayerCollector" or cls == "BasePlayerGui" then
				return fakePlayerGui
			end
			return nil
		end,
		IsA = function(_, cls: string)
			return cls == "GuiObject"
		end,
	}
	const nonInteractableBtn: any = {
		Interactable = false,
		InputSink = Enum.InputSink.Activate,
		IsA = function(_, cls: string)
			return cls == "GuiObject" or cls == "GuiButton"
		end,
		IsDescendantOf = function(_, anc: any)
			return anc == target
		end,
	}
	hitList = { nonInteractableBtn, target }
	expect.eq(
		swipeSeam.descendantClaims(target, { Position = Vector2.new(10, 10) }, "x"),
		false,
		"descendant with Interactable == false does not claim swipe"
	)

	const disabledGroup: any = {
		Interactable = false,
		Parent = target,
		IsA = function(_, cls: string)
			return cls == "GuiObject"
		end,
	}
	const childUnderDisabled: any = {
		Interactable = true,
		InputSink = Enum.InputSink.Activate,
		Parent = disabledGroup,
		IsA = function(_, cls: string)
			return cls == "GuiObject" or cls == "GuiButton"
		end,
		IsDescendantOf = function(_, anc: any)
			return anc == target
		end,
	}
	hitList = { childUnderDisabled, target }
	expect.eq(
		swipeSeam.descendantClaims(target, { Position = Vector2.new(11, 11) }, "x"),
		false,
		"descendant under Interactable == false ancestor does not claim swipe"
	)
end)

test("swipe · cross-axis, disabled, and debounced TouchSwipe never poison tracker.swiped", function()
	const target = fakeElement()
	const disabled = Flux.signal(false)
	const swipes: { string } = {}
	const drags: { Vector2 } = {}
	const handle = Swipe.new(target :: any, {
		axis = "x",
		minDistance = 25,
		maxDuration = 0.5,
		debounce = 0.25,
		disabled = disabled,
		onSwipe = function(dir)
			table.insert(swipes, dir)
		end,
		onDrag = function(delta)
			table.insert(drags, delta)
		end,
	})

	-- 1. Cross-axis TouchSwipe (Up on axis="x") must not poison onDrag or release detection.
	const input1, finish1, move1 = fakeInput(Enum.UserInputType.Touch, Vector2.new(100, 50), Vector2.new(40, 50))
	target.InputBegan:Fire(input1)
	target.TouchSwipe:Fire(Enum.SwipeDirection.Up, 1)
	expect.eq(swipes, {}, "cross-axis TouchSwipe does not fire onSwipe")

	move1(Vector2.new(60, 50))
	target.InputChanged:Fire(input1)
	expect.eq(#drags, 1, "onDrag still runs after ignored cross-axis TouchSwipe")

	finish1()
	expect.eq(swipes, { "left" }, "release still triggers horizontal swipe after cross-axis TouchSwipe")

	-- 2. Debounced TouchSwipe within debounce window must not poison onDrag or subsequent release after cooldown.
	const dragsBefore2 = #drags
	const input2, finish2, move2 = fakeInput(Enum.UserInputType.Touch, Vector2.new(100, 50), Vector2.new(40, 50))
	target.InputBegan:Fire(input2)
	target.TouchSwipe:Fire(Enum.SwipeDirection.Left, 1)
	expect.eq(swipes, { "left" }, "debounced TouchSwipe does not fire onSwipe")

	move2(Vector2.new(60, 50))
	target.InputChanged:Fire(input2)
	expect.eq(#drags, dragsBefore2 + 1, "onDrag still runs after debounced TouchSwipe")

	nextGesture()
	finish2()
	expect.eq(swipes, { "left", "left" }, "release still fires once debounce elapses")

	-- 3. Disabled TouchSwipe must not poison tracker.swiped when re-enabled mid-gesture.
	nextGesture()
	const dragsBefore3 = #drags
	const input3, finish3, move3 = fakeInput(Enum.UserInputType.Touch, Vector2.new(100, 50), Vector2.new(40, 50))
	target.InputBegan:Fire(input3)
	disabled:set(true)
	target.TouchSwipe:Fire(Enum.SwipeDirection.Left, 1)
	expect.eq(#swipes, 2, "disabled TouchSwipe does not fire onSwipe")

	disabled:set(false)
	move3(Vector2.new(60, 50))
	target.InputChanged:Fire(input3)
	expect.eq(#drags, dragsBefore3 + 1, "onDrag still runs after re-enabling following disabled TouchSwipe")

	finish3()
	expect.eq(swipes, { "left", "left", "left" }, "release fires after re-enabling following disabled TouchSwipe")

	handle:Destroy()
end)
