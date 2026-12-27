--!nonstrict
local Helpers
local Interact
if game ~= nil then
	const ReplicatedStorage = game:GetService("ReplicatedStorage")
	Helpers = require(ReplicatedStorage:WaitForChild("FluxPrimitives.unit"):WaitForChild("Helpers")) :: any
	Interact = require(ReplicatedStorage:WaitForChild("FluxPrimitives"):WaitForChild("Interact")) :: any
else
	Helpers = require("./Helpers")
	Interact = require("../../src/Interact") :: any
end
const Compat, Flux, IS_ROBLOX, Testing, sert =
	Helpers.Compat, Helpers.Flux, Helpers.IS_ROBLOX, Helpers.Testing, Helpers.sert
const InteractSeam = Testing.seam("Interact")

const Enum = Compat.Enum
const UDim2 = Compat.UDim2
const Vector2 = Compat.Vector2

const SINK_NONE = Enum.InputSink.None
const SINK_ACTIVATE = Enum.InputSink.Activate
const SINK_ALL = Enum.InputSink.All

const test = Helpers.test
const expect = Helpers.expect
const ptest = Helpers.ptest

const function stepEnv(simEnv: any?)
	if IS_ROBLOX then
		task.wait()
	else
		if simEnv ~= nil then
			simEnv:step(1 / 60)
		end
		Flux.Clock.drain()
	end
end

test("interact · pointIn tests inclusive absolute bounds", function()
	const object = { AbsolutePosition = Vector2.new(100, 50), AbsoluteSize = Vector2.new(200, 100) } :: any
	expect(Interact.pointIn(100, 50, object) == true, "top-left corner is inside")
	expect(Interact.pointIn(300, 150, object) == true, "bottom-right corner is inside")
	expect(Interact.pointIn(200, 100, object) == true, "interior point is inside")
	expect(Interact.pointIn(99, 100, object) == false, "left of bounds")
	expect(Interact.pointIn(301, 100, object) == false, "right of bounds")
	expect(Interact.pointIn(200, 49, object) == false, "above bounds")
	expect(Interact.pointIn(200, 151, object) == false, "below bounds")
end)

const function claimers(x: number, y: number, object: GuiObject): string
	const player = game:GetService("Players").LocalPlayer
	const names = {}
	for _, gui in player.PlayerGui:GetGuiObjectsAtPosition(x, y) do
		if gui == object then
			break
		elseif gui.Active or gui.InputSink.Value ~= 0 then
			table.insert(names, gui:GetFullName())
		end
	end
	return table.concat(names, ", ")
end

const function renderAt(target: GuiObject): (number, number)
	const run = game:GetService("RunService")
	const playerGui = game:GetService("Players").LocalPlayer:WaitForChild("PlayerGui")
	local x, y = 0, 0
	for _ = 1, 30 do
		run.RenderStepped:Wait()
		run.Heartbeat:Wait()
		const pos, size = target.AbsolutePosition, target.AbsoluteSize
		if size.X > 0 and size.Y > 0 then
			x = math.floor(pos.X + size.X * 0.5)
			y = math.floor(pos.Y + size.Y * 0.5)
			if table.find(playerGui:GetGuiObjectsAtPosition(x, y), target) ~= nil then
				return x, y
			end
		end
	end
	return x, y
end

ptest("interact · sunk detects an input-claiming gui above the object", function()
	const player = game:GetService("Players").LocalPlayer
	const gui = Flux.new("ScreenGui")({
		DisplayOrder = 1000,
		ScreenInsets = Enum.ScreenInsets.None,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		Parent = player:WaitForChild("PlayerGui"),
	})
	const position = UDim2.fromOffset(80, 120)
	const under = Flux.new("Frame")({ Parent = gui, Position = position, Size = UDim2.fromOffset(100, 100) })
	const over = Flux.new("Frame")({
		Parent = gui,
		Position = position,
		Size = UDim2.fromOffset(100, 100),
		InputSink = SINK_ALL,
		ZIndex = 2,
	})

	local x, y = renderAt(over)
	expect(
		Interact.sunk(x, y, under) == true,
		`an All sink above sinks the point (at {x}, {y}; claimed by {claimers(x, y, under)})`
	)

	over.InputSink = SINK_NONE
	expect(Interact.sunk(x, y, under) == false, `a None sink above does not sink (claimed by {claimers(x, y, under)})`)
	expect(Interact.sunk(x, y, over) == false, "the topmost gui itself is never sunk")

	const button = Instance.new("TextButton")
	button.Parent = gui
	button.Position = position
	button.Size = under.Size
	button.ZIndex = 3
	x, y = renderAt(button)
	expect.eq(Interact.sunk(x, y, under), true, "a native button (Activate by default) claims the press")
	button.InputSink = Enum.InputSink.None
	button.Active = false
	expect.eq(Interact.sunk(x, y, under), false, "a decorative native button with None permits the underlying control")
	button.InputSink = Enum.InputSink.All
	expect.eq(Interact.sunk(x, y, under), true, "the native All button claims the point")

	gui:Destroy()
end)

ptest("interact · covered ignores the object's own buttons and hears only what is on top of it", function()
	const player = game:GetService("Players").LocalPlayer
	const gui = Flux.new("ScreenGui")({
		DisplayOrder = 1000,
		ScreenInsets = Enum.ScreenInsets.None,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		Parent = player:WaitForChild("PlayerGui"),
	})
	const position = UDim2.fromOffset(80, 120)
	const list = Flux.new("Frame")({ Parent = gui, Position = position, Size = UDim2.fromOffset(100, 100) })
	const rowButton = Flux.new("TextButton")({ Parent = list, Size = UDim2.fromScale(1, 1), Text = "" })
	local x, y = renderAt(rowButton)
	expect(
		Interact.sunk(x, y, list) == true,
		`its own row sinks the point for sunk (at {x}, {y}; claimed by {claimers(x, y, list)})`
	)
	expect(Interact.covered(x, y, list) == false, `but doesn't cover it (claimed by {claimers(x, y, list)})`)

	const panel = Flux.new("Frame")({
		Parent = gui,
		Position = position,
		Size = UDim2.fromOffset(100, 100),
		InputSink = SINK_ALL,
		ZIndex = 5,
	})
	x, y = renderAt(panel)
	expect(
		Interact.covered(x, y, list) == true,
		`a panel on top covers it (at {x}, {y}; claimed by {claimers(x, y, list)})`
	)
	panel.InputSink = SINK_NONE
	expect(Interact.covered(x, y, list) == false, "unless the panel doesn't claim input")

	gui:Destroy()
end)

local virtualInput
if IS_ROBLOX and game:GetService("Players").LocalPlayer ~= nil then
	const ok, result = pcall(function()
		return game:GetService("UserInputService"):CreateVirtualInput()
	end)
	if ok and result ~= nil then
		const gui = Instance.new("ScreenGui")
		gui.Name = "VirtualInputCalibration"
		gui.DisplayOrder = 1000000
		gui.ScreenInsets = Enum.ScreenInsets.None
		gui.Parent = game:GetService("Players").LocalPlayer.PlayerGui
		const button = Instance.new("TextButton")
		button.Size = UDim2.fromOffset(160, 100)
		button.Position = UDim2.new(0.5, -80, 0.5, -50)
		button.InputSink = Enum.InputSink.Activate
		button.Parent = gui
		local began, entered, activated = 0, 0, 0
		button.InputBegan:Connect(function(input)
			if input.UserInputType == Enum.UserInputType.MouseButton1 then
				began += 1
			end
		end)
		button.MouseEnter:Connect(function()
			entered += 1
		end)
		button.Activated:Connect(function()
			activated += 1
		end)
		const delivered = pcall(function()
			task.wait(0.1)
			const at = button.AbsolutePosition + Vector2.new(32, 32) + game:GetService("GuiService"):GetGuiInset()
			result:SendMousePosition(at)
			result:SendMouseButton(at, Enum.UserInputType.MouseButton1, true)
			task.wait(0.05)
			result:SendMouseButton(at, Enum.UserInputType.MouseButton1, false)
			task.wait(0.05)
		end)
		gui:Destroy()
		if delivered and began > 0 and entered > 0 and activated > 0 then
			virtualInput = result
		end
	end
end

if virtualInput ~= nil then
	ptest("interact · native InputSink None Activate All and release outside bounds", function()
		const playerGui = game:GetService("Players").LocalPlayer.PlayerGui
		const run = game:GetService("RunService")
		const function stepFrames(count: number)
			for _ = 1, count do
				run.RenderStepped:Wait()
				run.Heartbeat:Wait()
			end
			Flux.flush()
		end
		const function waitFramesUntil(pred: () -> boolean, maxFrames: number)
			for _ = 1, maxFrames do
				run.RenderStepped:Wait()
				run.Heartbeat:Wait()
				Flux.flush()
				if pred() then
					return
				end
			end
		end
		const gui = Instance.new("ScreenGui")
		gui.Name = "InputSinkRegression"
		gui.DisplayOrder = 1000000
		gui.ResetOnSpawn = false
		gui.ScreenInsets = Enum.ScreenInsets.None
		gui.Parent = playerGui
		const button = Instance.new("TextButton")
		button.Size = UDim2.fromOffset(160, 100)
		button.Position = UDim2.new(0.5, -80, 0.5, -50)
		button.InputSink = Enum.InputSink.Activate
		button.Parent = gui
		const cover = Instance.new("Frame")
		cover.Size = button.Size
		cover.Position = button.Position
		cover.ZIndex = 2
		cover.Parent = gui
		local hovering, pressing
		const scope = Flux.scope(function()
			hovering = Interact.hover(button)
			pressing = Interact.press(button)
		end)
		local left = 0
		button.MouseLeave:Connect(function()
			left += 1
		end)
		const ok, failure = pcall(function()
			renderAt(cover)
			const at = button.AbsolutePosition + Vector2.new(32, 32) + game:GetService("GuiService"):GetGuiInset()
			const outside = at + Vector2.new(0, 120)
			virtualInput:SendMousePosition(outside)
			stepFrames(3)
			for _, sink in { Enum.InputSink.All, Enum.InputSink.Activate } do
				cover.InputSink = sink
				virtualInput:SendMousePosition(at)
				stepFrames(4)
				expect.eq(hovering:peek(), false, `{sink.Name} cover suppresses Flux hover`)
				virtualInput:SendMouseButton(at, Enum.UserInputType.MouseButton1, true)
				stepFrames(3)
				expect.eq(pressing:peek(), false, `{sink.Name} cover suppresses Flux press`)
				virtualInput:SendMouseButton(at, Enum.UserInputType.MouseButton1, false)
				stepFrames(2)
			end
			cover.InputSink = Enum.InputSink.None
			const leftBefore = left
			virtualInput:SendMousePosition(outside)
			stepFrames(3)
			if left == leftBefore then
				waitFramesUntil(function()
					return left > leftBefore
				end, 10)
			end
			virtualInput:SendMousePosition(at)
			stepFrames(2)
			waitFramesUntil(function()
				return hovering:peek() == true
			end, 20)
			expect.eq(hovering:peek(), true, "None decoration permits hover")
			virtualInput:SendMouseButton(at, Enum.UserInputType.MouseButton1, true)
			stepFrames(2)
			waitFramesUntil(function()
				return pressing:peek() == true
			end, 15)
			expect.eq(pressing:peek(), true, "None decoration permits a press")
			virtualInput:SendMousePosition(outside)
			stepFrames(3)
			virtualInput:SendMouseButton(outside, Enum.UserInputType.MouseButton1, false)
			stepFrames(2)
			waitFramesUntil(function()
				return pressing:peek() == false
			end, 15)
			expect.eq(pressing:peek(), false, "release outside the button settles the press")
		end)
		scope:Destroy()
		gui:Destroy()
		if not ok then
			error(failure, 0)
		end
	end)
end

const function fakeSignal()
	const entries: { { fn: (...any) -> (), Connected: boolean } } = {}
	const sig = {}

	function sig:Connect(fn: (...any) -> ())
		const conn: any = { fn = fn, Connected = true }
		function conn:Disconnect()
			if not self.Connected then
				return
			end
			self.Connected = false
			const idx = table.find(entries, self)
			if idx ~= nil then
				table.remove(entries, idx)
			end
		end
		table.insert(entries, conn)
		return conn
	end

	function sig:Fire(...: any)
		for _, conn in table.clone(entries) do
			if conn.Connected then
				conn.fn(...)
			end
		end
	end

	function sig:listeners(): number
		return #entries
	end

	return sig
end

const function fakeGui(cover)
	const gui = {
		InputBegan = fakeSignal(),
		InputChanged = fakeSignal(),
		InputEnded = fakeSignal(),
		Destroying = fakeSignal(),
		Focused = fakeSignal(),
		FocusLost = fakeSignal(),
	}
	const root = {}
	function root:GetGuiObjectsAtPosition()
		return { cover, gui }
	end
	function gui:FindFirstAncestorWhichIsA()
		return if cover then root else nil
	end
	function gui:IsFocused()
		return false
	end
	return gui
end

const function fakeCover()
	return {
		InputSink = SINK_ALL,
		IsA = function()
			return false
		end,
	}
end

test("interact · InputSink controls claiming, descendants, decorative buttons, and nil InputSink", function()
	expect.eq(Interact.sunk(0, 0, fakeGui()), false, "an object outside a player gui is never sunk")
	const over = fakeCover()
	const under = fakeGui(over)
	over.InputSink = SINK_NONE
	expect.eq(Interact.sunk(10, 10, under), false, "explicit None does not claim")
	over.InputSink = SINK_ACTIVATE
	expect.eq(Interact.sunk(10, 10, under), true, "Activate claims the press without a boolean Active flag")
	over.IsDescendantOf = function(_, object)
		return object == under
	end
	expect.eq(Interact.covered(10, 10, under), false, "the container permits its descendant control")
	over.InputSink = SINK_ALL
	over.IsDescendantOf = function()
		return false
	end
	expect.eq(Interact.covered(10, 10, under), true, "an unrelated All sink covers the container")
	over.InputSink = SINK_NONE
	over.IsA = function(_, class)
		return class == "GuiButton"
	end
	expect.eq(Interact.sunk(10, 10, under), false, "a decorative button explicitly permits input")
	over.IsA = function()
		return false
	end
	over.Active = true
	expect.eq(Interact.sunk(10, 10, under), true, "an Active gui claims with InputSink None")
	expect.eq(Interact.covered(10, 10, under), true, "and covers a container it isn't inside")

	over.Active = false
	over.InputSink = nil :: any
	expect.eq(Interact.sunk(10, 10, under), false, "nil InputSink on custom objects is safely treated as unclaimed")
	expect.eq(Interact.covered(10, 10, under), false, "covered safely handles nil InputSink")

	local sinkReads = 0
	const throwingCover: any = setmetatable({
		Active = false,
		IsA = function()
			return false
		end,
		IsDescendantOf = function()
			return false
		end,
	}, {
		__index = function(_, key: string)
			if key == "InputSink" then
				sinkReads += 1
				error("InputSink is not a valid member")
			end
			return nil
		end,
	})
	const underThrowing = fakeGui(throwingCover)
	expect.eq(Interact.sunk(10, 10, underThrowing), false, "throwing InputSink falls back to Active = false")
	expect.eq(Interact.covered(10, 10, underThrowing), false, "covered handles throwing InputSink")
	expect(sinkReads > 0, "InputSink was probed when Active = false")

	const readsBeforeActive = sinkReads
	throwingCover.Active = true
	expect.eq(Interact.sunk(10, 10, underThrowing), true, "Active = true claims and short-circuits before InputSink")
	expect.eq(Interact.covered(10, 10, underThrowing), true, "covered honors Active = true without reading InputSink")
	expect.eq(sinkReads, readsBeforeActive, "Active = true skips InputSink lookup")
end)

const function fakeServices()
	const selectionChanged = fakeSignal()
	const menuChanged = fakeSignal()
	const guiService = { MenuIsOpen = false }
	function guiService:GetPropertyChangedSignal(property)
		return if property == "MenuIsOpen" then menuChanged else selectionChanged
	end
	const userInputService = { InputBegan = fakeSignal(), InputEnded = fakeSignal(), focusedTextBox = nil }
	function userInputService:GetFocusedTextBox()
		return self.focusedTextBox
	end
	return {
		GuiService = guiService,
		UserInputService = userInputService,
		selectionChanged = selectionChanged,
		menuChanged = menuChanged,
	}
end

const MOUSE_MOVEMENT = Enum.UserInputType.MouseMovement
const MOUSE_BUTTON1 = Enum.UserInputType.MouseButton1
const TOUCH = Enum.UserInputType.Touch
const GAMEPAD1 = Enum.UserInputType.Gamepad1
const KEYBOARD = Enum.UserInputType.Keyboard
const BUTTON_A = Enum.KeyCode.ButtonA
const BUTTON_B = Enum.KeyCode.ButtonB
const KEY_SPACE = Enum.KeyCode.Space
const KEY_RETURN = Enum.KeyCode.Return
const UNKNOWN_KEY = Enum.KeyCode.Unknown

const function fakeInput(kind, keyCode)
	return { UserInputType = kind, KeyCode = keyCode or UNKNOWN_KEY, Position = Vector2.new(5, 5) }
end

test("interact · hover follows the pointer in and out", function()
	const gui = fakeGui()
	const hovering = Interact.hover(gui)
	expect(hovering:get() == false, "starts unhovered")

	gui.InputBegan:Fire(fakeInput(MOUSE_MOVEMENT))
	expect(hovering:get() == true, "the pointer entering hovers")
	gui.InputEnded:Fire(fakeInput(MOUSE_MOVEMENT))
	expect(hovering:get() == false, "the pointer leaving unhovers")

	const touch = fakeInput(TOUCH)
	gui.InputChanged:Fire(touch)
	expect(hovering:get() == true, "a touch contact moving over the object hovers")
	gui.InputEnded:Fire(touch)
	expect(hovering:get() == false, "lifting the touch unhovers")

	gui.InputBegan:Fire(fakeInput(MOUSE_BUTTON1))
	expect(hovering:get() == false, "a button press is not hover")
	hovering:Destroy()
end)

test("interact · hover drops while an input-claiming gui covers the object", function()
	const cover = fakeCover()
	const gui = fakeGui(cover)
	const hovering = Interact.hover(gui)

	gui.InputChanged:Fire(fakeInput(MOUSE_MOVEMENT))
	expect(hovering:get() == false, "an Active gui above claims the pointer")
	cover.InputSink = SINK_NONE
	gui.InputChanged:Fire(fakeInput(MOUSE_MOVEMENT))
	expect(hovering:get() == true, "the pointer reaches the object once the cover stops sinking input")
	cover.InputSink = SINK_ALL
	gui.InputChanged:Fire(fakeInput(MOUSE_MOVEMENT))
	expect(hovering:get() == false, "a cover arriving mid-hover drops it on the next move")
	hovering:Destroy()
end)

const function hoverWorld()
	const world = { at = {} }
	const root = { queries = 0 }
	function root:GetGuiObjectsAtPosition(x, y)
		root.queries += 1
		return world.at(x, y)
	end
	local lastInput = MOUSE_MOVEMENT
	world.root = root
	world.env = {
		GuiService = { MenuIsOpen = false },
		UserInputService = {
			InputChanged = fakeSignal(),
			InputEnded = fakeSignal(),
			LastInputTypeChanged = fakeSignal(),
			WindowFocusReleased = fakeSignal(),
			GetLastInputType = function()
				return lastInput
			end,
		},
		RunService = { Heartbeat = fakeSignal() },
	}
	function world.input(kind)
		lastInput = kind
		world.env.UserInputService.LastInputTypeChanged:Fire(kind)
	end
	function world.gui(parent)
		const gui = fakeGui()
		gui.MouseEnter = fakeSignal()
		gui.MouseLeave = fakeSignal()
		gui.InputSink = SINK_NONE
		function gui:FindFirstAncestorWhichIsA()
			return root
		end
		function gui:IsA()
			return false
		end
		function gui:IsDescendantOf(other)
			return parent ~= nil and (parent == other or parent:IsDescendantOf(other))
		end
		return gui
	end
	function world.frame()
		world.env.RunService.Heartbeat:Fire(1 / 60)
	end
	function world.listening()
		const uis = world.env.UserInputService
		return world.env.RunService.Heartbeat:listeners()
			+ uis.InputChanged:listeners()
			+ uis.InputEnded:listeners()
			+ uis.LastInputTypeChanged:listeners()
			+ uis.WindowFocusReleased:listeners()
	end
	return world
end

const function moveAt(x, y)
	const move = fakeInput(MOUSE_MOVEMENT)
	move.Position = Vector2.new(x, y)
	return move
end

test("interact · a menu over a hovered card unhovers it on the next frame, and closing it hovers it again", function()
	const world = hoverWorld()
	const card = world.gui()
	const row = world.gui()
	row.InputSink = SINK_ALL
	local menuOpen = false
	world.at = function(x)
		return if menuOpen and x >= 50 then { row, card } else { card }
	end
	const hovering = InteractSeam.hoverWith(card, world.env)
	expect(world.listening() == 0, "nothing listens globally while nothing is hovered")

	card.InputChanged:Fire(moveAt(60, 10))
	expect(hovering:get() == true, "the pointer on the card hovers it")
	expect(world.listening() > 0, "and the tracker steps each frame while it is")

	menuOpen = true
	world.frame()
	expect(hovering:get() == false, "a menu opening under a still pointer unhovers the card on the next frame")
	menuOpen = false
	world.frame()
	expect(hovering:get() == true, "and closing it with the pointer still there hovers it again")

	menuOpen = true
	world.env.UserInputService.InputChanged:Fire(moveAt(20, 10))
	world.frame()
	expect(hovering:get() == true, "on the card's uncovered half it stays hovered")
	world.env.UserInputService.InputChanged:Fire(moveAt(70, 10))
	world.frame()
	expect(hovering:get() == false, "moving onto the menu inside the card's bounds unhovers it")

	world.at = function()
		return {}
	end
	world.frame()
	expect(hovering:get() == false, "a scroll or hide that takes the card from under the pointer unhovers it")
	expect(world.listening() == 0, "and the tracker stops once nothing is under the pointer")
	hovering:Destroy()
end)

test("interact · hover asks one hit test per frame, however many objects are hovered", function()
	const world = hoverWorld()
	const outer = world.gui()
	const inner = world.gui(outer)
	world.at = function()
		return { inner, outer }
	end
	const outerHover = InteractSeam.hoverWith(outer, world.env, { within = true })
	const innerHover = InteractSeam.hoverWith(inner, world.env)
	outer.InputChanged:Fire(moveAt(5, 5))
	inner.InputChanged:Fire(moveAt(5, 5))
	const before = world.root.queries
	world.frame()
	expect(world.root.queries - before == 1, "two hovered objects, one query a frame")
	expect(outerHover:get() and innerHover:get(), "and both are hovered")
	outerHover:Destroy()
	innerHover:Destroy()
	expect(world.listening() == 0, "destroying the last hover disconnects the tracker")
end)

test("interact · with within, only a gui outside the object covers it", function()
	const world = hoverWorld()
	const rowArea = world.gui()
	const button = world.gui(rowArea)
	button.InputSink = SINK_ALL
	const panel = world.gui()
	panel.InputSink = SINK_ALL
	local above = { button, rowArea }
	world.at = function()
		return above
	end
	const prev = InteractSeam.useHoverServices(world.env)
	const within = Interact.hover(rowArea, { within = true })
	const plain = Interact.hover(rowArea)
	rowArea.InputChanged:Fire(moveAt(5, 5))
	world.frame()
	expect(within:get() == true, "its own button doesn't cover it with within")
	expect(plain:get() == false, "but does without")
	above = { panel, button, rowArea }
	world.frame()
	expect(within:get() == false, "a panel on top covers it either way")
	within:Destroy()
	plain:Destroy()
	InteractSeam.useHoverServices(prev)
end)

test("interact · hover under a cover joins on enter and lights when the cover goes, the pointer still", function()
	const world = hoverWorld()
	const card = world.gui()
	const sheet = world.gui()
	sheet.InputSink = SINK_ALL
	local open = true
	world.at = function()
		return if open then { sheet, card } else { card }
	end
	const hovering = InteractSeam.hoverWith(card, world.env)
	card.MouseEnter:Fire(5, 5)
	world.env.UserInputService.InputChanged:Fire(moveAt(5, 5))
	world.frame()
	expect(hovering:get() == false, "entering under a sheet doesn't hover")
	open = false
	world.frame()
	expect(hovering:get() == true, "the sheet closing does")
	world.env.GuiService.MenuIsOpen = true
	world.frame()
	expect(hovering:get() == false, "nothing is hovered under the Roblox menu")
	world.env.GuiService.MenuIsOpen = false
	world.frame()
	expect(hovering:get() == true)
	card.MouseLeave:Fire(0, 0)
	expect(hovering:get() == false, "leaving unhovers at once")
	expect(world.listening() == 0)
	hovering:Destroy()
end)

test("interact · the native menu releases touch hover without a mouse position", function()
	const world = hoverWorld()
	const card = world.gui()
	world.at = function()
		return { card }
	end
	const hovering = InteractSeam.hoverWith(card, world.env)
	card.InputBegan:Fire(fakeInput(TOUCH))
	expect.eq(hovering:get(), true)
	world.env.GuiService.MenuIsOpen = true
	world.frame()
	expect.eq(hovering:get(), false, "opening the system menu releases held touch hover")
	expect.eq(world.listening(), 0, "the touch tracker disconnects while the system menu owns input")
	card.InputBegan:Fire(fakeInput(TOUCH))
	expect.eq(hovering:get(), false, "the system menu keeps fresh touches")
	world.env.GuiService.MenuIsOpen = false
	card.InputBegan:Fire(fakeInput(TOUCH))
	expect.eq(hovering:get(), true, "a fresh contact works after the menu closes")
	hovering:Destroy()
end)

test("interact · a window losing focus releases touch hover", function()
	const world = hoverWorld()
	const card = world.gui()
	world.at = function()
		return { card }
	end
	const hovering = InteractSeam.hoverWith(card, world.env)
	card.InputBegan:Fire(fakeInput(TOUCH))
	expect.eq(hovering:get(), true)
	world.env.UserInputService.WindowFocusReleased:Fire()
	expect.eq(hovering:get(), false, "the release may never arrive once the window is gone")
	expect.eq(world.listening(), 0)
	card.InputBegan:Fire(fakeInput(TOUCH))
	expect.eq(hovering:get(), true, "a fresh contact works when focus returns")
	hovering:Destroy()
end)

test("interact · touch and gamepad leave no hover behind", function()
	const world = hoverWorld()
	const card = world.gui()
	world.at = function()
		return { card }
	end
	const hovering = InteractSeam.hoverWith(card, world.env)

	const touch = fakeInput(TOUCH)
	card.InputBegan:Fire(touch)
	expect(hovering:get() == true, "a touch contact on the card hovers it")
	world.env.UserInputService.InputEnded:Fire(touch)
	expect(hovering:get() == false, "lifting it anywhere, not only on the card, unhovers it")
	expect(world.listening() == 0)

	card.InputChanged:Fire(moveAt(5, 5))
	expect(hovering:get() == true)
	world.input(TOUCH)
	expect(hovering:get() == false, "a touch taking over from the mouse unhovers what the mouse hovered")
	world.input(MOUSE_MOVEMENT)
	card.InputChanged:Fire(moveAt(5, 5))
	world.input(GAMEPAD1)
	expect(hovering:get() == false, "and so does a gamepad")
	world.input(MOUSE_MOVEMENT)
	card.MouseEnter:Fire(5, 5)
	card.InputChanged:Fire(moveAt(5, 5))
	world.env.UserInputService.WindowFocusReleased:Fire()
	expect(hovering:get() == false, "and the window losing focus")
	world.input(TOUCH)
	card.MouseEnter:Fire(5, 5)
	expect(world.listening() == 0, "an enter the engine sends for a tap doesn't start the tracker")
	hovering:Destroy()
end)

test("interact · press holds until that input ends, wherever it is released", function()
	const env = fakeServices()
	const gui = fakeGui()
	const pressed = InteractSeam.pressWith(gui, env)
	const ended = env.UserInputService.InputEnded

	const click = fakeInput(MOUSE_BUTTON1)
	gui.InputBegan:Fire(click)
	expect(pressed:get() == true, "a mouse press on the object presses it")
	expect(ended:listeners() == 1, "the release is watched while held")

	ended:Fire(fakeInput(TOUCH))
	expect(pressed:get() == true, "an unrelated input ending does not release")
	ended:Fire(click)
	expect(pressed:get() == false, "the same input ending anywhere releases")
	expect(ended:listeners() == 0, "the release listener is dropped")

	gui.InputBegan:Fire(fakeInput(MOUSE_MOVEMENT))
	expect(pressed:get() == false, "pointer movement never presses")
	pressed:Destroy()
end)

test("interact · press follows the first touch only", function()
	const env = fakeServices()
	const gui = fakeGui()
	const pressed = InteractSeam.pressWith(gui, env)

	const first, second = fakeInput(TOUCH), fakeInput(TOUCH)
	gui.InputBegan:Fire(first)
	gui.InputBegan:Fire(second)
	env.UserInputService.InputEnded:Fire(second)
	expect(pressed:get() == true, "lifting another finger keeps the press")
	env.UserInputService.InputEnded:Fire(first)
	expect(pressed:get() == false, "lifting the pressing finger releases")
	pressed:Destroy()
end)

test("interact · the native Roblox menu releases contact and keeps activation", function()
	const env = fakeServices()
	const gui = fakeGui()
	const pressed = InteractSeam.pressWith(gui, env)
	const input = fakeInput(MOUSE_BUTTON1)
	gui.InputBegan:Fire(input)
	expect.eq(pressed:get(), true)
	env.GuiService.MenuIsOpen = true
	env.menuChanged:Fire()
	expect.eq(pressed:get(), false, "opening the native menu releases an existing contact")
	gui.InputBegan:Fire(fakeInput(MOUSE_BUTTON1))
	expect.eq(pressed:get(), false, "pointer presses cannot reach the control under the menu")
	env.GuiService.SelectedObject = gui
	env.UserInputService.InputBegan:Fire(fakeInput(GAMEPAD1, BUTTON_A))
	expect.eq(pressed:get(), false, "the native menu keeps gamepad activation")
	env.GuiService.MenuIsOpen = false
	env.menuChanged:Fire()
	gui.InputBegan:Fire(input)
	expect.eq(pressed:get(), true, "a new contact works once the menu closes")
	pressed:Destroy()
	expect.eq(env.menuChanged:listeners(), 0, "the native menu is watched only while a contact is held")
end)

test("interact · press activates the selected object via ButtonA and Return, not Space", function()
	const env = fakeServices()
	const gui = fakeGui()
	const pressed = InteractSeam.pressWith(gui, env)

	const buttonA = fakeInput(GAMEPAD1, BUTTON_A)
	env.UserInputService.InputBegan:Fire(buttonA)
	expect(pressed:get() == false, "ButtonA does nothing unless the object is selected")

	env.GuiService.SelectedObject = gui
	env.UserInputService.InputBegan:Fire(fakeInput(GAMEPAD1, BUTTON_B))
	expect(pressed:get() == false, "other buttons do not activate")
	env.UserInputService.InputBegan:Fire(buttonA)
	expect(pressed:get() == true, "ButtonA presses the selected object")
	env.UserInputService.InputEnded:Fire(fakeInput(GAMEPAD1, BUTTON_A))
	expect(pressed:get() == false, "releasing ButtonA releases, even on a fresh InputObject")

	env.UserInputService.InputBegan:Fire(fakeInput(KEYBOARD, KEY_SPACE))
	expect(pressed:get() == false, "Space does not press the selected object")

	env.UserInputService.InputBegan:Fire(fakeInput(KEYBOARD, Enum.KeyCode.Return))
	expect(pressed:get() == true, "Return presses the selected object")
	env.UserInputService.InputEnded:Fire(fakeInput(KEYBOARD, Enum.KeyCode.Return))
	expect(pressed:get() == false, "releasing Return settles the press")

	env.UserInputService.focusedTextBox = {}
	env.UserInputService.InputBegan:Fire(buttonA)
	expect(pressed:get() == false, "while a text box has focus the key is its own, not the selected object's")
	env.UserInputService.focusedTextBox = nil
	pressed:Destroy()
end)

test("interact · press ignores a press claimed by a gui above", function()
	const env = fakeServices()
	const gui = fakeGui(fakeCover())
	const pressed = InteractSeam.pressWith(gui, env)
	gui.InputBegan:Fire(fakeInput(MOUSE_BUTTON1))
	expect(pressed:get() == false, "a covered object is not pressed")
	expect(env.UserInputService.InputEnded:listeners() == 0, "and no release is watched")
	pressed:Destroy()
end)

test("interact · selected follows GuiService.SelectedObject", function()
	const env = fakeServices()
	const a, b = fakeGui(), fakeGui()
	env.GuiService.SelectedObject = a
	const aSelected = InteractSeam.selectedWith(a, env)
	const bSelected = InteractSeam.selectedWith(b, env)
	expect(aSelected:get() == true and bSelected:get() == false, "seeded from the current selection")

	env.GuiService.SelectedObject = b
	env.selectionChanged:Fire()
	expect(aSelected:get() == false and bSelected:get() == true, "the selection moves between objects")
	aSelected:Destroy()
	bSelected:Destroy()
end)

test("interact · every press and selection share one engine listener each", function()
	const env = fakeServices()
	const a, b, c = fakeGui(), fakeGui(), fakeGui()
	const presses = {
		InteractSeam.pressWith(a, env),
		InteractSeam.pressWith(b, env),
		InteractSeam.pressWith(c, env),
	}
	const selections = {
		InteractSeam.selectedWith(a, env),
		InteractSeam.selectedWith(b, env),
		InteractSeam.selectedWith(c, env),
	}
	env.GuiService.SelectedObject = b
	env.selectionChanged:Fire()
	env.UserInputService.InputBegan:Fire(fakeInput(GAMEPAD1, BUTTON_A))
	expect(presses[2]:get() == true, "ButtonA presses the selected object")
	expect(presses[1]:get() == false and presses[3]:get() == false, "and nothing else")
	env.UserInputService.InputEnded:Fire(fakeInput(GAMEPAD1, BUTTON_A))

	env.GuiService.SelectedObject = c
	env.selectionChanged:Fire()
	expect(selections[2]:get() == false and selections[3]:get() == true, "a selection change flips the two it concerns")
	expect(selections[1]:get() == false, "one it never touched stays as it was")

	presses[1]:Destroy()
	presses[2]:Destroy()
	env.UserInputService.InputBegan:Fire(fakeInput(GAMEPAD1, BUTTON_A))
	expect(presses[3]:get() == true, "the listener stays while any press remains")
	env.UserInputService.InputEnded:Fire(fakeInput(GAMEPAD1, BUTTON_A))
	presses[3]:Destroy()
	expect(env.UserInputService.InputBegan:listeners() == 0, "the last press takes the InputBegan listener with it")
	for _, node in selections do
		node:Destroy()
	end
	expect(env.selectionChanged:listeners() == 0, "the last selection takes the SelectedObject listener with it")
end)

test("interact · two states on one object both hear it, and destroying one leaves the rest listening", function()
	const env = fakeServices()
	const gui = fakeGui()
	const first = InteractSeam.pressWith(gui, env)
	const second = InteractSeam.pressWith(gui, env)
	env.GuiService.SelectedObject = gui
	env.UserInputService.InputBegan:Fire(fakeInput(GAMEPAD1, BUTTON_A))
	expect(first:get() == true and second:get() == true, "a tooltip's press and the control's both press")
	env.UserInputService.InputEnded:Fire(fakeInput(GAMEPAD1, BUTTON_A))

	const a, b = fakeGui(), fakeGui()
	const aSelected = InteractSeam.selectedWith(a, env)
	const bSelected = InteractSeam.selectedWith(b, env)
	const reaction = Flux.effect(function()
		if aSelected:get() then
			bSelected:Destroy()
		end
	end)
	env.GuiService.SelectedObject = a
	env.selectionChanged:Fire()
	Flux.flush()
	expect(aSelected:get() == true and bSelected:peek() == nil, "the selection lands and b's state is gone")
	env.GuiService.SelectedObject = b
	env.selectionChanged:Fire()
	expect(aSelected:get() == false, "a still hears the selection leave it")
	reaction:Destroy()
	aSelected:Destroy()
	first:Destroy()
	second:Destroy()
end)

test("interact · hover, press and selected on one services table keep separate listeners", function()
	const world = hoverWorld()
	const env = world.env
	const services = fakeServices()
	env.UserInputService.InputBegan = services.UserInputService.InputBegan
	env.UserInputService.GetFocusedTextBox = function()
		return nil
	end
	env.GuiService.GetPropertyChangedSignal = services.GuiService.GetPropertyChangedSignal
	const card = world.gui()
	world.at = function()
		return { card }
	end
	const hovering = InteractSeam.hoverWith(card, env)
	const pressed = InteractSeam.pressWith(card, env)
	const isSelected = InteractSeam.selectedWith(card, env)
	card.InputChanged:Fire(moveAt(5, 5))
	expect(hovering:get() == true and world.listening() > 0, "the hover tracker runs")
	expect(env.UserInputService.InputBegan:listeners() > 0, "beside the activate listener")
	expect(services.selectionChanged:listeners() > 0, "and the selection listener")

	pressed:Destroy()
	expect(env.UserInputService.InputBegan:listeners() == 0, "dropping the press drops only the activate listener")
	expect(world.listening() > 0 and hovering:get() == true, "the hover goes on")
	isSelected:Destroy()
	expect(services.selectionChanged:listeners() == 0, "dropping the selection drops its listener")
	hovering:Destroy()
	expect(world.listening() == 0, "and the last hover stops the tracker")
end)

test("interact · the hit test is asked once per input per point", function()
	local queries = 0
	const root = {}
	function root:GetGuiObjectsAtPosition()
		queries += 1
		return {}
	end
	const function guiUnder()
		const gui = fakeGui()
		function gui:FindFirstAncestorWhichIsA()
			return root
		end
		return gui
	end
	const outer, inner = guiUnder(), guiUnder()
	const outerHover = Interact.hover(outer)
	const innerHover = Interact.hover(inner)

	const move = fakeInput(MOUSE_MOVEMENT)
	move.Position = Vector2.new(5, 5)
	outer.InputChanged:Fire(move)
	inner.InputChanged:Fire(move)
	outer.InputChanged:Fire(move)
	expect(queries == 1, "three moves over nested objects at one point ask once")
	expect(outerHover:get() == true and innerHover:get() == true, "and both hover")

	move.Position = Vector2.new(6, 5)
	outer.InputChanged:Fire(move)
	expect(queries == 2, "a new point asks again")
	const another = fakeInput(MOUSE_MOVEMENT)
	another.Position = Vector2.new(6, 5)
	outer.InputChanged:Fire(another)
	expect(queries == 3, "and so does another input at the same point")
	outerHover:Destroy()
	innerHover:Destroy()
end)

test("interact · focused seeds from IsFocused and follows focus events", function()
	const box = fakeGui()
	function box:IsFocused()
		return true
	end
	const isFocused = Interact.focused(box)
	expect(isFocused:get() == true, "seeded from IsFocused")

	box.FocusLost:Fire(false)
	expect(isFocused:get() == false, "FocusLost clears it")
	box.Focused:Fire()
	expect(isFocused:get() == true, "Focused sets it")
	isFocused:Destroy()
end)

test("interact · states disconnect and destroy cleanly with their scope or their object", function()
	const env = fakeServices()
	const gui = fakeGui()
	const function listening()
		local count = env.UserInputService.InputBegan:listeners()
			+ env.UserInputService.InputEnded:listeners()
			+ env.selectionChanged:listeners()
		for _, name in { "InputBegan", "InputChanged", "InputEnded", "Destroying", "Focused", "FocusLost" } do
			count += gui[name]:listeners()
		end
		return count
	end

	local h, p, s, f
	const scope = Flux.scope(function()
		h = Interact.hover(gui)
		p = InteractSeam.pressWith(gui, env)
		s = InteractSeam.selectedWith(gui, env)
		f = Interact.focused(gui)
	end)
	gui.InputBegan:Fire(fakeInput(MOUSE_BUTTON1))
	expect(listening() > 0, "the states listen while their scope lives")
	scope:Destroy()
	expect(listening() == 0, "destroying the scope disconnects every listener, including a held press")
	expect(
		h:peek() == nil and p:peek() == nil and s:peek() == nil and f:peek() == nil,
		"scope cleanup destroys state nodes"
	)

	const hovering = Interact.hover(gui)
	gui.InputBegan:Fire(fakeInput(MOUSE_MOVEMENT))
	expect(hovering:get() == true, "an unowned state works too")
	gui.Destroying:Fire()
	expect(hovering:get() == false, "destroying the object settles the state")
	expect(listening() == 0, "and disconnects it")
	hovering:Destroy()
end)

test("interact · Testing.reset clears overrides and active registries", function()
	const world = hoverWorld()
	InteractSeam.useHoverServices(world.env)
	const card = world.gui()
	const hovering = Interact.hover(card)
	card.InputBegan:Fire(moveAt(5, 5))
	Testing.reset()
	expect.eq(hovering:get(), false)
	hovering:Destroy()
end)

if not IS_ROBLOX then
	sert.model(
		"interact · hover, press, selected, focused, sunk and covered match geometric hit-testing and multi-touch isolation",
		{
			init = function()
				return {
					pointerTarget = 0,
					overlayActive = false,
					activeTouchSlot = { [1] = nil :: number?, [2] = nil :: number? },
					heldTouchHover = { [1] = nil :: number?, [2] = nil :: number? },
					heldPress = { [1] = nil :: string?, [2] = nil :: string? },
					selectedIdx = nil :: number?,
					menuOpen = false,
					focused = { false, false },
				}
			end,
			setup = function()
				const simEnv = sert.env.new({
					isClient = true,
					isStudio = true,
					signalBehavior = "Immediate",
					datatypes = Compat,
				})
				const services = simEnv.services
				const input = simEnv:input()
				const screen = simEnv.Instance.new("ScreenGui")
				screen.Parent = simEnv.LocalPlayer.PlayerGui

				const overlay = simEnv.Instance.new("Frame")
				overlay.Position = UDim2.fromOffset(0, 0)
				overlay.Size = UDim2.fromOffset(300, 100)
				overlay.InputSink = SINK_NONE
				overlay.ZIndex = 3
				overlay.Parent = screen

				const g1 = simEnv.Instance.new("TextBox")
				g1.Position = UDim2.fromOffset(20, 20)
				g1.Size = UDim2.fromOffset(80, 60)
				g1.InputSink = SINK_ACTIVATE
				g1.ZIndex = 2
				g1.Parent = screen

				const g2 = simEnv.Instance.new("TextBox")
				g2.Position = UDim2.fromOffset(140, 20)
				g2.Size = UDim2.fromOffset(80, 60)
				g2.InputSink = SINK_ACTIVATE
				g2.ZIndex = 2
				g2.Parent = screen

				const guis = { g1, g2 }
				const positions = {
					[0] = Vector2.new(260, 50),
					[1] = Vector2.new(60, 50),
					[2] = Vector2.new(180, 50),
				}
				input:move(positions[0])

				const prevHoverServices = InteractSeam.useHoverServices(services)
				const hovered = {}
				const pressed = {}
				const selected = {}
				const focused = {}
				const scope = Flux.scope(function()
					for i, gui in guis do
						hovered[i] = InteractSeam.hoverWith(gui, services)
						pressed[i] = InteractSeam.pressWith(gui, services)
						selected[i] = InteractSeam.selectedWith(gui, services)
						focused[i] = Interact.focused(gui)
					end
				end)
				return {
					simEnv = simEnv,
					services = services,
					input = input,
					screen = screen,
					overlay = overlay,
					guis = guis,
					positions = positions,
					pointerTarget = 0,
					activeTouches = {} :: { [number]: any },
					hovered = hovered,
					pressed = pressed,
					selected = selected,
					focused = focused,
					scope = scope,
					prevHoverServices = prevHoverServices,
				}
			end,
			teardown = function(sut)
				sut.services.GuiService.MenuIsOpen = false
				sut.services.GuiService.SelectedObject = nil
				InteractSeam.useHoverServices(sut.prevHoverServices)
				sut.scope:Destroy()
				sut.screen:Destroy()
				sut.simEnv:shutdown()
			end,
			commands = {
				hover = {
					weight = 3,
					gen = function(_state, g)
						return g:int(0, 2)
					end,
					run = function(sut, target)
						const pos = sut.positions[target]
						const inset = sut.services.GuiService:GetGuiInset()
						sut.input:move(pos)
						if sut.pointerTarget ~= 0 and sut.pointerTarget ~= target then
							sut.guis[sut.pointerTarget].MouseLeave:Fire(pos.X + inset.X, pos.Y + inset.Y)
						end
						if target ~= 0 then
							sut.guis[target].MouseEnter:Fire(pos.X + inset.X, pos.Y + inset.Y)
						end
						sut.pointerTarget = target
						sut.simEnv:step(1 / 60)
					end,
					next = function(state, target)
						state.pointerTarget = target
					end,
				},
				ToggleOverlay = {
					weight = 2,
					gen = function(_state, g)
						return g:bool()
					end,
					run = function(sut, active)
						sut.overlay.InputSink = if active then SINK_ALL else SINK_NONE
						sut.simEnv:step(1 / 60)
					end,
					next = function(state, active)
						state.overlayActive = active
					end,
				},
				TouchPress = {
					weight = 3,
					gen = function(_state, g)
						return { idx = g:int(1, 2), slot = g:int(1, 2) }
					end,
					run = function(sut, arg)
						if sut.activeTouches[arg.slot] ~= nil then
							return
						end
						const pos = sut.positions[arg.idx]
						const t = { UserInputType = TOUCH, KeyCode = UNKNOWN_KEY, Position = pos }
						sut.activeTouches[arg.slot] = t
						sut.guis[arg.idx].InputBegan:Fire(t)
					end,
					next = function(state, arg)
						if state.activeTouchSlot[arg.slot] ~= nil then
							return
						end
						state.activeTouchSlot[arg.slot] = arg.idx
						if not state.menuOpen and not state.overlayActive then
							if state.heldTouchHover[arg.idx] == nil then
								state.heldTouchHover[arg.idx] = arg.slot
							end
							if state.heldPress[arg.idx] == nil then
								state.heldPress[arg.idx] = `touch{arg.slot}`
							end
						end
					end,
				},
				TouchRelease = {
					weight = 3,
					gen = function(_state, g)
						return g:int(1, 2)
					end,
					run = function(sut, slot)
						const t = sut.activeTouches[slot]
						if t == nil then
							return
						end
						sut.activeTouches[slot] = nil
						sut.services.UserInputService.InputEnded:Fire(t)
						sut.simEnv:step(1 / 60)
					end,
					next = function(state, slot)
						if state.activeTouchSlot[slot] == nil then
							return
						end
						state.activeTouchSlot[slot] = nil
						for i = 1, 2 do
							if state.heldTouchHover[i] == slot then
								state.heldTouchHover[i] = nil
							end
							if state.heldPress[i] == `touch{slot}` then
								state.heldPress[i] = nil
							end
						end
					end,
				},
				mouseDown = {
					weight = 3,
					gen = function(_state, g)
						return g:int(1, 2)
					end,
					run = function(sut, idx)
						const pos = sut.positions[idx]
						sut.guis[idx].InputBegan:Fire({
							UserInputType = MOUSE_BUTTON1,
							KeyCode = UNKNOWN_KEY,
							Position = pos,
						})
					end,
					next = function(state, idx)
						if not state.menuOpen and not state.overlayActive and state.heldPress[idx] == nil then
							state.heldPress[idx] = "mouse"
						end
					end,
				},
				mouseUp = {
					weight = 3,
					run = function(sut)
						sut.services.UserInputService.InputEnded:Fire(fakeInput(MOUSE_BUTTON1))
					end,
					next = function(state)
						for i = 1, 2 do
							if state.heldPress[i] == "mouse" then
								state.heldPress[i] = nil
							end
						end
					end,
				},
				select = {
					weight = 3,
					gen = function(_state, g)
						return g:int(0, 2)
					end,
					run = function(sut, idx)
						sut.services.GuiService.SelectedObject = if idx == 0 then nil else sut.guis[idx]
					end,
					next = function(state, idx)
						state.selectedIdx = if idx == 0 then nil else idx
					end,
				},
				gamepadDown = {
					weight = 2,
					run = function(sut)
						sut.services.UserInputService.InputBegan:Fire(fakeInput(GAMEPAD1, BUTTON_A))
					end,
					next = function(state)
						const idx = state.selectedIdx
						if not state.menuOpen and idx ~= nil and state.heldPress[idx] == nil then
							state.heldPress[idx] = "gamepad"
						end
					end,
				},
				gamepadUp = {
					weight = 2,
					run = function(sut)
						sut.services.UserInputService.InputEnded:Fire(fakeInput(GAMEPAD1, BUTTON_A))
					end,
					next = function(state)
						for i = 1, 2 do
							if state.heldPress[i] == "gamepad" then
								state.heldPress[i] = nil
							end
						end
					end,
				},
				menu = {
					weight = 2,
					gen = function(_state, g)
						return g:bool()
					end,
					run = function(sut, open)
						sut.services.GuiService.MenuIsOpen = open
						sut.simEnv:step(1 / 60)
					end,
					next = function(state, open)
						state.menuOpen = open
						if open then
							state.heldPress = { nil, nil }
							state.heldTouchHover = { nil, nil }
						end
					end,
				},
				focus = {
					weight = 2,
					gen = function(_state, g)
						return { idx = g:int(1, 2), gain = g:bool() }
					end,
					run = function(sut, arg)
						if arg.gain then
							sut.guis[arg.idx].Focused:Fire()
						else
							sut.guis[arg.idx].FocusLost:Fire()
						end
					end,
					next = function(state, arg)
						state.focused[arg.idx] = arg.gain
					end,
				},
			},
			invariants = {
				neverPressedWhileMenuOpen = function(state, sut)
					expect(
						not (state.menuOpen and (sut.pressed[1]:peek() or sut.pressed[2]:peek())),
						"never pressed while menu is open"
					)
				end,
				neverHoveredWhileMenuOpen = function(state, sut)
					expect(
						not (state.menuOpen and (sut.hovered[1]:peek() or sut.hovered[2]:peek())),
						"never hovered while menu is open"
					)
				end,
				neverPointerHoveredWhileOverlaySinks = function(state, sut)
					const violated = state.overlayActive
						and (
							(state.heldTouchHover[1] == nil and sut.hovered[1]:peek())
							or (state.heldTouchHover[2] == nil and sut.hovered[2]:peek())
						)
					expect(not violated, "never pointer-hovered while overlay sinks input")
				end,
				hoverAndGeometryMatchReference = function(state, sut)
					const ptr = sut.positions[state.pointerTarget]
					const expectedClaimed = state.menuOpen or state.overlayActive
					for i = 1, 2 do
						const center = sut.positions[i]
						sert.eq(
							Interact.pointIn(ptr.X, ptr.Y, sut.guis[i]),
							state.pointerTarget == i,
							`pointIn[{i}] at pointer`
						)
						sert.eq(Interact.sunk(center.X, center.Y, sut.guis[i]), expectedClaimed, `sunk[{i}] at center`)
						sert.eq(
							Interact.covered(center.X, center.Y, sut.guis[i]),
							expectedClaimed,
							`covered[{i}] at center`
						)
						const expectedHover = not state.menuOpen
							and (
								state.heldTouchHover[i] ~= nil or (state.pointerTarget == i and not state.overlayActive)
							)
						sert.eq(sut.hovered[i]:peek(), expectedHover, `hovered[{i}]`)
					end
				end,
				pressedMatchesActive = function(state, sut)
					for i = 1, 2 do
						sert.eq(sut.pressed[i]:peek(), state.heldPress[i] ~= nil, `pressed[{i}]`)
					end
				end,
				selectedMatchesGuiService = function(state, sut)
					for i = 1, 2 do
						sert.eq(sut.selected[i]:peek(), state.selectedIdx == i, `selected[{i}]`)
					end
				end,
				focusedMatchesTextBox = function(state, sut)
					for i = 1, 2 do
						sert.eq(sut.focused[i]:peek(), state.focused[i], `focused[{i}]`)
					end
				end,
			},
		},
		{
			runs = 120,
			size = 16,
			length = 16,
			exhaustive = { size = 2 },
		}
	)
end

ptest("interact · selected and focused mirror a real player gui", function()
	const GuiService = game:GetService("GuiService")
	const player = game:GetService("Players").LocalPlayer
	const gui = Flux.new("ScreenGui")({ DisplayOrder = 1000, Parent = player:WaitForChild("PlayerGui") })
	const button = Flux.new("TextButton")({ Parent = gui, Size = UDim2.fromOffset(100, 40), Selectable = true })
	const box =
		Flux.new("TextBox")({ Parent = gui, Position = UDim2.fromOffset(0, 60), Size = UDim2.fromOffset(100, 40) })
	const isSelected = Interact.selected(button)
	const isFocused = Interact.focused(box)

	GuiService.SelectedObject = button
	stepEnv()
	expect(isSelected:get() == true, "selecting the button sets selected")
	GuiService.SelectedObject = nil
	stepEnv()
	expect(isSelected:get() == false, "clearing the selection clears it")

	box:CaptureFocus()
	stepEnv()
	expect(isFocused:get() == true, "capturing focus sets focused")
	box:ReleaseFocus()
	stepEnv()
	expect(isFocused:get() == false, "releasing focus clears it")

	isSelected:Destroy()
	isFocused:Destroy()
	gui:Destroy()
end)

test("interact · press, selected and focused on a sert.env engine", function()
	const simEnv = sert.env.new({
		isClient = true,
		isStudio = true,
		signalBehavior = "Immediate",
		datatypes = Compat,
	})
	const services = simEnv.services
	const gui = simEnv.Instance.new("ScreenGui")
	const button = simEnv.Instance.new("TextButton")
	button.Parent = gui
	const box = simEnv.Instance.new("TextBox")
	box.Parent = gui
	local pressed, isSelected, isFocused
	const scope = Flux.scope(function()
		pressed = InteractSeam.pressWith(button, services)
		isSelected = InteractSeam.selectedWith(button, services)
		isFocused = Interact.focused(box)
	end)
	const click = fakeInput(MOUSE_BUTTON1)
	button.InputBegan:Fire(click)
	services.GuiService.SelectedObject = button
	box:CaptureFocus()
	stepEnv(simEnv)
	expect(pressed:get() and isSelected:get() and isFocused:get(), "a click, the selection and focus each land")
	services.UserInputService.InputEnded:Fire(click)
	services.GuiService.SelectedObject = nil
	box:ReleaseFocus()
	stepEnv(simEnv)
	expect(not pressed:get() and not isSelected:get() and not isFocused:get(), "and each ends")
	scope:Destroy()
	gui:Destroy()
	simEnv:shutdown()
end)

test("interact · sunk, covered, hover and press with PlayerGui hit testing and engine:input()", function()
	const simEnv = sert.env.new({
		isClient = true,
		isStudio = true,
		signalBehavior = "Immediate",
		datatypes = Compat,
	})
	const services = simEnv.services
	const playerGui = simEnv.LocalPlayer.PlayerGui
	const input = simEnv:input()

	const gui = simEnv.Instance.new("ScreenGui")
	gui.Parent = playerGui
	const over = simEnv.Instance.new("Frame")
	over.Parent = gui
	over.Position = UDim2.fromOffset(20, 20)
	over.Size = UDim2.fromOffset(100, 60)
	over.InputSink = SINK_ALL
	over.ZIndex = 3
	const button = simEnv.Instance.new("TextButton")
	button.Parent = gui
	button.Position = UDim2.fromOffset(20, 20)
	button.Size = UDim2.fromOffset(100, 60)
	button.InputSink = SINK_ACTIVATE
	button.ZIndex = 2
	const under = simEnv.Instance.new("Frame")
	under.Parent = gui
	under.Position = UDim2.fromOffset(20, 20)
	under.Size = UDim2.fromOffset(100, 60)
	under.ZIndex = 1

	const prevHover = InteractSeam.useHoverServices(services)
	const x, y = 50, 40
	expect.eq(Interact.sunk(x, y, button), true, "All overlay above sinks the button")
	expect.eq(Interact.covered(x, y, under), true, "All overlay above covers the container")

	over.InputSink = SINK_NONE
	expect.eq(Interact.sunk(x, y, button), false, "None overlay permits the underlying button")
	expect.eq(Interact.sunk(x, y, under), true, "button with Activate above under sinks the point for under")
	expect.eq(Interact.covered(x, y, button), false, "topmost active button is not covered when overlay is None")

	local hovering, pressed
	const scope = Flux.scope(function()
		hovering = Interact.hover(button)
		pressed = InteractSeam.pressWith(button, services)
	end)

	const inset = services.GuiService:GetGuiInset()
	input:move(Vector2.new(x, y))
	button.MouseEnter:Fire(x + inset.X, y + inset.Y)
	simEnv:step(1 / 60)
	expect.eq(hovering:get(), true, "pointer over uncovered button hovers it")

	over.InputSink = SINK_ALL
	simEnv:step(1 / 60)
	expect.eq(hovering:get(), false, "overlay claiming input unhovers button on next frame")

	over.InputSink = SINK_NONE
	simEnv:step(1 / 60)
	expect.eq(hovering:get(), true, "clearing overlay input sink restores hover")

	input:move(Vector2.new(300, 300))
	button.MouseLeave:Fire(300 + inset.X, 300 + inset.Y)
	simEnv:step(1 / 60)
	expect.eq(hovering:get(), false, "leaving button bounds drops hover")

	services.GuiService.SelectedObject = button
	input:press(KEY_RETURN)
	expect.eq(pressed:get(), true, "engine:input():press(Return) activates selected button")
	input:release(KEY_RETURN)
	expect.eq(pressed:get(), false, "engine:input():release(Return) settles press")

	local clicks = 0
	button.Activated:Connect(function()
		clicks += 1
	end)
	input:click(button)
	expect.eq(clicks, 1, "engine:input():click dispatches Activated on button")

	services.GuiService.SelectedObject = nil
	InteractSeam.useHoverServices(prevHover)
	scope:Destroy()
	gui:Destroy()
	simEnv:shutdown()
end)

test("interact · multi-touch hover isolation and nil-services press/selected fallback", function()
	const gui = fakeGui()
	const hovering = Interact.hover(gui)
	const touch1 = fakeInput(TOUCH)
	const touch2 = fakeInput(TOUCH)
	gui.InputBegan:Fire(touch1)
	expect(hovering:get() == true, "first touch hovers")
	gui.InputEnded:Fire(touch2)
	expect(hovering:get() == true, "unrelated second touch ending does not drop first touch's hover")
	gui.InputEnded:Fire(touch1)
	expect(hovering:get() == false, "primary touch ending drops hover")
	hovering:Destroy()

	const btn = fakeGui()
	const pressed = InteractSeam.pressWith(btn :: any, nil)
	const sel = InteractSeam.selectedWith(btn :: any, nil)
	expect(pressed:get() == false and sel:get() == false, "nil services start false")
	const tap = fakeInput(TOUCH)
	btn.InputBegan:Fire(tap)
	expect(pressed:get() == true, "press without services tracks object.InputBegan")
	btn.InputEnded:Fire(tap)
	expect(pressed:get() == false, "press without services releases on object.InputEnded")
	pressed:Destroy()
	sel:Destroy()
end)

test("interact · LayerCollector / PluginGui fallback isolates dock widget cursor from ScreenGui viewport", function()
	local cursor = Vector2.new(25, 35)
	const over = {
		Active = false,
		InputSink = SINK_NONE,
		IsA = function()
			return false
		end,
		IsDescendantOf = function()
			return false
		end,
	}
	const gui: any = {
		Active = true,
		InputSink = SINK_ACTIVATE,
		InputBegan = fakeSignal(),
		InputChanged = fakeSignal(),
		InputEnded = fakeSignal(),
		MouseEnter = fakeSignal(),
		MouseLeave = fakeSignal(),
		Destroying = fakeSignal(),
	}
	const dockWidget = {
		WindowFocusReleased = fakeSignal(),
		IsA = function(_, className: string)
			return className == "PluginGui" or className == "LayerCollector"
		end,
		GetRelativeMousePosition = function()
			return cursor
		end,
		GetGuiObjectsAtPosition = function(_, x: number, y: number)
			if (x == 25 and y == 35) or (x == 400 and y == 500) then
				return { over, gui }
			end
			return {}
		end,
	}
	function gui:FindFirstAncestorWhichIsA(className: string)
		if className == "BasePlayerGui" then
			return nil
		elseif className == "LayerCollector" then
			return dockWidget
		end
		return nil
	end
	expect.eq(Interact.sunk(25, 35, gui), false, "uncovered dock widget control is not sunk")
	over.InputSink = SINK_ALL
	expect.eq(Interact.sunk(25, 35, gui), true, "LayerCollector fallback detects claiming overlay in dock widget")
	over.InputSink = SINK_NONE

	const screenBtn: any = {
		Active = true,
		InputSink = SINK_ACTIVATE,
		InputBegan = fakeSignal(),
		InputChanged = fakeSignal(),
		InputEnded = fakeSignal(),
		MouseEnter = fakeSignal(),
		MouseLeave = fakeSignal(),
		Destroying = fakeSignal(),
	}
	const playerGui = {
		IsA = function(_, className: string)
			return className == "BasePlayerGui"
		end,
		GetGuiObjectsAtPosition = function(_, x: number, y: number)
			if x == 400 and y == 500 then
				return { screenBtn }
			end
			return {}
		end,
	}
	function screenBtn:FindFirstAncestorWhichIsA(className: string)
		return if className == "BasePlayerGui" then playerGui else nil
	end

	const heartbeat = fakeSignal()
	const services = {
		GuiService = {
			MenuIsOpen = false,
			GetGuiInset = function()
				return Vector2.new(0, 0)
			end,
		},
		UserInputService = {
			InputChanged = fakeSignal(),
			InputEnded = fakeSignal(),
			LastInputTypeChanged = fakeSignal(),
			WindowFocusReleased = fakeSignal(),
			GetLastInputType = function()
				return Enum.UserInputType.MouseMovement
			end,
			GetMouseLocation = function()
				return Vector2.new(400, 500)
			end,
		},
		RunService = { Heartbeat = heartbeat },
	}
	const hovering = InteractSeam.hoverWith(gui, services)
	const screenHovering = InteractSeam.hoverWith(screenBtn, services)

	gui.MouseEnter:Fire()
	gui.InputChanged:Fire({
		UserInputType = Enum.UserInputType.MouseMovement,
		Position = Vector2.new(25, 35),
	} :: any)
	screenBtn.MouseEnter:Fire()
	heartbeat:Fire()
	expect.eq(
		hovering:get(),
		true,
		"PluginGui MouseEnter + GetRelativeMousePosition enables hover without BasePlayerGui"
	)
	expect.eq(
		screenHovering:get(),
		true,
		"PluginGui local cursor does not contaminate concurrent ScreenGui viewport hit-testing"
	)

	over.InputSink = SINK_ALL
	heartbeat:Fire()
	expect.eq(hovering:get(), false, "modal claiming input inside PluginGui clears hover")
	expect.eq(screenHovering:get(), true, "PluginGui modal does not affect ScreenGui hover")

	over.InputSink = SINK_NONE
	heartbeat:Fire()
	expect.eq(hovering:get(), true, "PluginGui hover returns once modal clears")

	cursor = nil :: any
	heartbeat:Fire()
	expect.eq(hovering:get(), false, "nil PluginGui cursor clears active hover without falling back to viewport coords")

	cursor = Vector2.new(25, 35)
	heartbeat:Fire()
	expect.eq(hovering:get(), true, "PluginGui hover resumes when cursor returns")

	expect.eq(dockWidget.WindowFocusReleased:listeners(), 1, "active PluginGui hover listens for WindowFocusReleased")
	dockWidget.WindowFocusReleased:Fire()
	expect.eq(hovering:get(), false, "PluginGui WindowFocusReleased clears that PluginGui's hover")
	expect.eq(screenHovering:get(), true, "PluginGui WindowFocusReleased leaves ScreenGui hover untouched")
	expect.eq(dockWidget.WindowFocusReleased:listeners(), 0, "WindowFocusReleased listener disconnects on leave")

	cursor = Vector2.new(25, 35)
	gui.MouseEnter:Fire()
	heartbeat:Fire()
	expect.eq(hovering:get(), true, "re-entering PluginGui restores hover")

	cursor = Vector2.new(200, 200)
	heartbeat:Fire()
	expect.eq(hovering:get(), false, "moving outside PluginGui control leaves tracker")
	hovering:Destroy()
	screenHovering:Destroy()
end)

Helpers.ctest("interact · an object in a 3D gui is hidden by its gui, its ancestors, or leaving the game", function()
	const hit: any = require(game:GetService("ReplicatedStorage").FluxPrimitives.InteractHit)
	const surface = Instance.new("SurfaceGui")
	surface.Name = "FluxPrimitives.Visible3DSpec"
	surface.Parent = Helpers.stage()
	const holder = Instance.new("Frame")
	holder.Parent = surface
	const button = Instance.new("TextButton")
	button.Parent = holder
	expect.eq(hit.is3DVisible(button, surface), true)
	holder.Visible = false
	expect.eq(hit.is3DVisible(button, surface), false, "a hidden ancestor")
	holder.Visible = true
	surface.Enabled = false
	expect.eq(hit.is3DVisible(button, surface), false, "a disabled gui")
	surface.Enabled = true
	surface.Parent = nil
	expect.eq(hit.is3DVisible(button, surface), false, "outside the game")
	surface:Destroy()
end)

test("interact · BillboardGui / SurfaceGuiBase excluded and dynamic root reparenting tracks focus", function()
	for _, className in { "BillboardGui", "SurfaceGuiBase" } do
		const over = {
			Active = true,
			InputSink = SINK_ALL,
			IsA = function()
				return false
			end,
			IsDescendantOf = function()
				return false
			end,
		}
		const worldRoot = {
			IsA = function(_, c: string)
				return c == "LayerCollector" or c == className
			end,
			GetGuiObjectsAtPosition = function()
				return { over }
			end,
		}
		const playerGui = {
			IsA = function(_, c: string)
				return c == "BasePlayerGui"
			end,
			GetGuiObjectsAtPosition = function()
				return { over }
			end,
		}
		const gui: any = {
			FindFirstAncestorWhichIsA = function(_, c: string)
				if c == "LayerCollector" then
					return worldRoot
				elseif c == "BasePlayerGui" then
					return playerGui
				end
				return nil
			end,
		}
		expect.eq(Interact.sunk(10, 10, gui), false, `{className} is excluded from 2D LayerCollector hit-testing`)
	end

	const cursorA = Vector2.new(10, 10)
	const cursorB = Vector2.new(20, 20)
	local activeRoot: any = nil
	const btn: any = {
		Active = true,
		InputSink = SINK_ACTIVATE,
		InputBegan = fakeSignal(),
		InputChanged = fakeSignal(),
		InputEnded = fakeSignal(),
		MouseEnter = fakeSignal(),
		MouseLeave = fakeSignal(),
		Destroying = fakeSignal(),
	}
	const dockA = {
		WindowFocusReleased = fakeSignal(),
		IsA = function(_, c: string)
			return c == "PluginGui" or c == "LayerCollector"
		end,
		GetRelativeMousePosition = function()
			return cursorA
		end,
		GetGuiObjectsAtPosition = function(_, x: number, y: number)
			return if x == 10 and y == 10 then { btn } else {}
		end,
	}
	const dockB = {
		WindowFocusReleased = fakeSignal(),
		IsA = function(_, c: string)
			return c == "PluginGui" or c == "LayerCollector"
		end,
		GetRelativeMousePosition = function()
			return cursorB
		end,
		GetGuiObjectsAtPosition = function(_, x: number, y: number)
			return if x == 20 and y == 20 then { btn } else {}
		end,
	}
	activeRoot = dockA
	function btn:FindFirstAncestorWhichIsA(c: string)
		return if c == "LayerCollector" then activeRoot else nil
	end

	const heartbeat = fakeSignal()
	const services = {
		GuiService = { MenuIsOpen = false },
		UserInputService = {
			InputChanged = fakeSignal(),
			InputEnded = fakeSignal(),
			LastInputTypeChanged = fakeSignal(),
			WindowFocusReleased = fakeSignal(),
			GetLastInputType = function()
				return Enum.UserInputType.MouseMovement
			end,
		},
		RunService = { Heartbeat = heartbeat },
	}
	const hovering = InteractSeam.hoverWith(btn, services)
	btn.MouseEnter:Fire()
	heartbeat:Fire()
	expect.eq(hovering:get(), true, "hover starts inside dockA")
	expect.eq(dockA.WindowFocusReleased:listeners(), 1, "dockA focus listener attached")

	activeRoot = dockB
	heartbeat:Fire()
	expect.eq(hovering:get(), true, "reparenting from dockA to dockB re-queries dockB")
	expect.eq(dockA.WindowFocusReleased:listeners(), 0, "dockA focus listener detached on reparent")
	expect.eq(dockB.WindowFocusReleased:listeners(), 1, "dockB focus listener attached on reparent")

	activeRoot = nil
	heartbeat:Fire()
	expect.eq(hovering:get(), false, "reparenting out to nil leaves tracker and clears hover")
	expect.eq(dockB.WindowFocusReleased:listeners(), 0, "dockB focus listener detached after leave")
	hovering:Destroy()
end)

test("interact · MouseEnter seeds inset-adjusted cursor coordinates on an idle tracker", function()
	const world = hoverWorld()
	const card = world.gui()
	local queriedX, queriedY = nil, nil
	local mouseLocation = Vector2.new(999, 999)
	world.env.GuiService.GetGuiInset = function()
		return Vector2.new(10, 60)
	end
	world.env.UserInputService.GetMouseLocation = function()
		return mouseLocation
	end
	world.at = function(x, y)
		queriedX, queriedY = x, y
		return if x == 5 and y == 5 then { card } else {}
	end

	const hovering = InteractSeam.hoverWith(card, world.env)
	card.MouseEnter:Fire(15, 65)
	world.frame()
	expect.eq(queriedX, 5, "MouseEnter x subtracts gui inset when seeding idle tracker")
	expect.eq(queriedY, 5, "MouseEnter y subtracts gui inset when seeding idle tracker")
	expect.eq(hovering:get(), true, "MouseEnter coordinates hover without waiting for GetMouseLocation")

	card.MouseLeave:Fire()
	expect.eq(hovering:get(), false, "MouseLeave clears hover and drops tracker")

	queriedX, queriedY = nil, nil
	mouseLocation = Vector2.new(15, 65)
	card.MouseEnter:Fire()
	world.frame()
	expect.eq(queriedX, 5, "nil MouseEnter x falls back to GetMouseLocation minus gui inset")
	expect.eq(queriedY, 5, "nil MouseEnter y falls back to GetMouseLocation minus gui inset")
	expect.eq(hovering:get(), true, "fallback GetMouseLocation hovers on nil MouseEnter coordinates")
	hovering:Destroy()
end)

test(
	"interact · PluginGui stays active during MenuIsOpen and 3D collectors survive Heartbeat until MenuIsOpen or MouseLeave",
	function()
		const world = hoverWorld()
		const pluginRoot = {
			WindowFocusReleased = fakeSignal(),
			IsA = function(_, c)
				return c == "PluginGui"
			end,
			GetRelativeMousePosition = function()
				return Vector2.new(10, 10)
			end,
			GetGuiObjectsAtPosition = function()
				return {}
			end,
		}
		const pluginBtn = fakeGui()
		pluginBtn.MouseEnter = fakeSignal()
		pluginBtn.MouseLeave = fakeSignal()
		function pluginBtn:IsA()
			return false
		end
		function pluginBtn:FindFirstAncestorWhichIsA(cls)
			return if cls == "LayerCollector" or cls == "PluginGui" then pluginRoot else nil
		end
		pluginRoot.GetGuiObjectsAtPosition = function()
			return { pluginBtn }
		end

		const services: any = world.env
		const baseServices = fakeServices()
		services.UserInputService.InputBegan = baseServices.UserInputService.InputBegan
		services.UserInputService.GetFocusedTextBox = function()
			return nil
		end
		services.GuiService.GetPropertyChangedSignal = baseServices.GuiService.GetPropertyChangedSignal
		const heartbeat = services.RunService.Heartbeat

		const pluginHover = InteractSeam.hoverWith(pluginBtn, services)
		const pluginPress = InteractSeam.pressWith(pluginBtn, services)
		services.GuiService.MenuIsOpen = true

		const moveIn = fakeInput(Enum.UserInputType.MouseMovement)
		moveIn.Position = Vector2.new(10, 10)
		pluginBtn.InputBegan:Fire(moveIn)
		heartbeat:Fire()
		expect.eq(pluginHover:get(), true, "PluginGui hover remains active while MenuIsOpen is true")

		const pressIn = fakeInput(Enum.UserInputType.MouseButton1)
		pressIn.Position = Vector2.new(10, 10)
		pluginBtn.InputBegan:Fire(pressIn)
		expect.eq(pluginPress:get(), true, "PluginGui press succeeds while MenuIsOpen is true")

		services.GuiService.MenuIsOpen = false
		pluginHover:Destroy()
		pluginPress:Destroy()

		const surfaceRoot = {
			IsA = function(_, c)
				return c == "SurfaceGuiBase"
			end,
		}
		const surfaceBtn = fakeGui()
		surfaceBtn.MouseEnter = fakeSignal()
		surfaceBtn.MouseLeave = fakeSignal()
		function surfaceBtn:IsA()
			return false
		end
		function surfaceBtn:FindFirstAncestorWhichIsA(cls)
			return if cls == "LayerCollector" then surfaceRoot else nil
		end

		const surfaceHover = InteractSeam.hoverWith(surfaceBtn, services)
		const surfMove = fakeInput(Enum.UserInputType.MouseMovement)
		surfMove.Position = Vector2.new(20, 20)
		surfaceBtn.InputBegan:Fire(surfMove)
		heartbeat:Fire()
		expect.eq(surfaceHover:get(), true, "3D SurfaceGui hover survives Heartbeat")

		surfaceBtn.MouseLeave:Fire()
		expect.eq(surfaceHover:get(), false, "3D SurfaceGui MouseLeave clears hover")

		surfaceBtn.InputBegan:Fire(surfMove)
		expect.eq(surfaceHover:get(), true)
		services.GuiService.MenuIsOpen = true
		heartbeat:Fire()
		expect.eq(surfaceHover:get(), false, "MenuIsOpen clears 3D SurfaceGui hover")
		surfaceHover:Destroy()
	end
)

test(
	"interact · PluginGui input end, WindowFocusReleased, InputState cancel, 3D visibility & deferred memo clear",
	function()
		const world = hoverWorld()
		const pluginRoot = {
			WindowFocusReleased = fakeSignal(),
			IsA = function(_, c)
				return c == "PluginGui" or c == "LayerCollector"
			end,
			GetRelativeMousePosition = function()
				return Vector2.new(10, 10)
			end,
			GetGuiObjectsAtPosition = function()
				return {}
			end,
		}
		const pluginBtn = fakeGui()
		pluginBtn.MouseEnter = fakeSignal()
		pluginBtn.MouseLeave = fakeSignal()
		function pluginBtn:IsA()
			return false
		end
		function pluginBtn:FindFirstAncestorWhichIsA(cls)
			return if cls == "LayerCollector" or cls == "PluginGui" then pluginRoot else nil
		end
		pluginRoot.GetGuiObjectsAtPosition = function()
			return { pluginBtn }
		end

		const services: any = world.env
		const baseServices = fakeServices()
		services.UserInputService.InputBegan = baseServices.UserInputService.InputBegan
		services.UserInputService.GetFocusedTextBox = function()
			return nil
		end
		services.GuiService.GetPropertyChangedSignal = baseServices.GuiService.GetPropertyChangedSignal

		const pluginPress = InteractSeam.pressWith(pluginBtn, services)
		const p1 = fakeInput(Enum.UserInputType.MouseButton1)
		p1.Position = Vector2.new(10, 10)
		pluginBtn.InputBegan:Fire(p1)
		expect.eq(pluginPress:get(), true, "PluginGui press starts")

		services.UserInputService.InputEnded:Fire(p1)
		expect.eq(pluginPress:get(), false, "PluginGui press releases on UserInputService.InputEnded")

		const p2 = fakeInput(Enum.UserInputType.MouseButton1)
		p2.Position = Vector2.new(10, 10)
		pluginBtn.InputBegan:Fire(p2)
		expect.eq(pluginPress:get(), true, "second PluginGui press starts")
		pluginRoot.WindowFocusReleased:Fire()
		expect.eq(pluginPress:get(), false, "PluginGui WindowFocusReleased releases active press")

		const p3 = fakeInput(Enum.UserInputType.MouseButton1)
		p3.Position = Vector2.new(10, 10)
		const stateChangedSig = fakeSignal()
		p3.GetPropertyChangedSignal = function(_self, prop)
			return if prop == "UserInputState" then stateChangedSig else fakeSignal()
		end
		pluginBtn.InputBegan:Fire(p3)
		expect.eq(pluginPress:get(), true, "third PluginGui press starts")
		p3.UserInputState = Enum.UserInputState.Cancel
		stateChangedSig:Fire()
		expect.eq(pluginPress:get(), false, "UserInputState.Cancel releases active press")

		const p4 = fakeInput(Enum.UserInputType.MouseButton1)
		p4.Position = Vector2.new(10, 10)
		pluginBtn.InputBegan:Fire(p4)
		expect.eq(pluginPress:get(), true, "fourth PluginGui press starts")
		services.UserInputService.WindowFocusReleased:Fire()
		expect.eq(pluginPress:get(), false, "UserInputService.WindowFocusReleased releases PluginGui press")

		pluginPress:Destroy()

		const billboard = {
			Enabled = true,
			IsA = function(_, c)
				return c == "BillboardGui" or c == "SurfaceGuiBase"
			end,
		}
		const ancestorVisible: any = {
			Visible = true,
			Parent = billboard,
			IsA = function(_, c)
				return c == "GuiObject"
			end,
		}
		const card3D = fakeGui()
		card3D.Parent = ancestorVisible
		card3D.MouseEnter = fakeSignal()
		card3D.MouseLeave = fakeSignal()
		function card3D:IsA(c)
			return c == "GuiObject"
		end
		function card3D:FindFirstAncestorWhichIsA(cls)
			return if cls == "LayerCollector" or cls == "BillboardGui" then billboard else nil
		end

		const hover3D = InteractSeam.hoverWith(card3D, services)
		const move3D = fakeInput(Enum.UserInputType.MouseMovement)
		move3D.Position = Vector2.new(20, 20)
		card3D.InputBegan:Fire(move3D)
		services.RunService.Heartbeat:Fire()
		expect.eq(hover3D:get(), true, "3D BillboardGui hover active while visible & enabled")

		billboard.Enabled = false
		services.RunService.Heartbeat:Fire()
		expect.eq(hover3D:get(), false, "disabling BillboardGui clears 3D hover on Heartbeat")

		billboard.Enabled = true
		card3D.InputBegan:Fire(move3D)
		services.RunService.Heartbeat:Fire()
		expect.eq(hover3D:get(), true, "3D BillboardGui hover restores when re-enabled")

		ancestorVisible.Visible = false
		services.RunService.Heartbeat:Fire()
		expect.eq(hover3D:get(), false, "hiding ancestor clears 3D hover on Heartbeat")
		hover3D:Destroy()

		local queries = 0
		const tokenObj = {}
		const gui2D = {
			GetGuiObjectsAtPosition = function()
				queries += 1
				return {}
			end,
			IsA = function(_, c)
				return c == "ScreenGui" or c == "LayerCollector"
			end,
			Enabled = true,
		}
		const item = {
			Visible = true,
			Parent = gui2D,
			FindFirstAncestorWhichIsA = function(_, cls)
				return if cls == "LayerCollector" then gui2D else nil
			end,
		}
		expect.eq(Interact.sunk(10, 10, item :: any, tokenObj), false, "sunk false on empty hit list")
		expect.eq(Interact.covered(10, 10, item :: any, tokenObj), false, "covered reuses memoized query with token")
		expect.eq(queries, 1, "single GetGuiObjectsAtPosition call per memo token")
		stepEnv()
		expect.eq(Interact.sunk(10, 10, item :: any, tokenObj), false, "memo cache clears after deferred turn")
		expect.eq(queries, 2, "memo cache re-queries after deferred turn")

		-- Multi-press PressHub, AncestryChanged invalidation, and Testing.reset() active cleanup.
		const btnA = fakeGui()
		const sigAnc = fakeSignal()
		btnA.AncestryChanged = sigAnc
		const btnB = fakeGui()
		const pressA = InteractSeam.pressWith(btnA, services)
		const pressB = InteractSeam.pressWith(btnB, services)

		const inA = fakeInput(Enum.UserInputType.MouseButton1)
		const inB = fakeInput(Enum.UserInputType.Touch)
		btnA.InputBegan:Fire(inA)
		btnB.InputBegan:Fire(inB)
		expect.eq(pressA:get(), true)
		expect.eq(pressB:get(), true)

		sigAnc:Fire()
		services.UserInputService.InputEnded:Fire(inB)
		expect.eq(pressA:get(), true, "ending touch does not release mouse press")
		expect.eq(pressB:get(), false, "ending matching input releases second press")

		const pluginPress2 = InteractSeam.pressWith(pluginBtn, services)
		pluginBtn.InputBegan:Fire(fakeInput(Enum.UserInputType.MouseButton1))

		ancestorVisible.Visible = true
		const hover3D2 = InteractSeam.hoverWith(card3D, services)
		card3D.InputBegan:Fire(move3D)
		expect.eq(hover3D2:get(), true)

		const touchBtn = fakeGui()
		const hoverTouch = InteractSeam.hoverWith(touchBtn, services)
		const touchIn = fakeInput(Enum.UserInputType.Touch)
		touchIn.Position = Vector2.new(15, 15)
		touchBtn.InputBegan:Fire(touchIn)
		expect.eq(hoverTouch:get(), true)

		Testing.reset()
		expect.eq(pressA:get(), false, "Testing.reset releases active non-plugin press")
		expect.eq(hover3D2:get(), false, "Testing.reset clears active 3D hover")
		expect.eq(hoverTouch:get(), false, "Testing.reset clears active touch hover")

		pressA:Destroy()
		pressB:Destroy()
		pluginPress2:Destroy()
		hover3D2:Destroy()
		hoverTouch:Destroy()
	end
)

test(
	"interact · singleton activate and selected Input listeners survive unmounting the first scoped caller",
	function()
		const simEnv = sert.env.new({
			isClient = true,
			isStudio = true,
			signalBehavior = "Immediate",
			datatypes = Compat,
		})
		const services = simEnv.services
		const gui = simEnv.Instance.new("ScreenGui")
		gui.Parent = simEnv.LocalPlayer.PlayerGui
		const btnA = simEnv.Instance.new("TextButton")
		btnA.Parent = gui
		const btnB = simEnv.Instance.new("TextButton")
		btnB.Parent = gui

		InteractSeam.useEngine(services)

		local pressA: any, selA: any
		local pressB: any, selB: any
		const scopeA = Flux.scope(function()
			pressA = Interact.press(btnA)
			selA = Interact.selected(btnA)
		end)
		const scopeB = Flux.scope(function()
			pressB = Interact.press(btnB)
			selB = Interact.selected(btnB)
		end)
		expect.eq(pressA:get(), false, "pressA starts false")
		expect.eq(selA:get(), false, "selA starts false")

		-- Unmount the first caller whose scope hosted the hub 0 -> 1 transition.
		scopeA:Destroy()
		expect.eq(pressA:peek(), nil, "pressA disposed with scopeA")
		expect.eq(selA:peek(), nil, "selA disposed with scopeA")

		const InputSeam = Testing.seam("Input")
		services.GuiService.SelectedObject = btnB
		InputSeam.setSelected(btnB)
		expect.eq(selB:get(), true, "Interact.selected keeps working for remaining caller after scopeA:Destroy()")

		InputSeam.dispatchBegan(
			{
				UserInputType = Enum.UserInputType.Keyboard,
				KeyCode = Enum.KeyCode.Return,
			} :: any,
			false
		)
		expect.eq(pressB:get(), true, "Interact.press activate listener keeps working after scopeA:Destroy()")

		services.GuiService.SelectedObject = nil
		InputSeam.setSelected(nil)
		expect.eq(selB:get(), false, "Interact.selected clears cleanly after scopeA:Destroy()")

		scopeB:Destroy()
		gui:Destroy()
		Testing.reset()
		simEnv:shutdown()
	end
)

test(
	"interact · hover.pluginFocus disconnects on reset, 3D MouseEnter avoids idle Heartbeat, and nil UserInputType never matches",
	function()
		const world = hoverWorld()
		const dock = {
			WindowFocusReleased = fakeSignal(),
			IsA = function(_, c)
				return c == "PluginGui" or c == "LayerCollector"
			end,
			GetRelativeMousePosition = function()
				return Vector2.new(10, 10)
			end,
			GetGuiObjectsAtPosition = function()
				return {}
			end,
		}
		const btn = fakeGui()
		function btn:IsA()
			return false
		end
		function btn:FindFirstAncestorWhichIsA(cls)
			return if cls == "LayerCollector" or cls == "PluginGui" then dock else nil
		end
		dock.GetGuiObjectsAtPosition = function()
			return { btn }
		end

		const hovering = InteractSeam.hoverWith(btn, world.env)
		btn.InputBegan:Fire(moveAt(10, 10))
		expect.eq(dock.WindowFocusReleased:listeners(), 1, "hover retains PluginGui WindowFocusReleased")
		Testing.reset()
		expect.eq(dock.WindowFocusReleased:listeners(), 0, "Testing.reset disconnects reg.hover.pluginFocus")
		hovering:Destroy()

		-- 3D collector MouseEnter without InputBegan must not spin an idle Heartbeat.
		const world3d = hoverWorld()
		const surfaceRoot = {
			Enabled = true,
			IsA = function(_, c)
				return c == "SurfaceGuiBase"
			end,
		}
		const card3D = fakeGui()
		card3D.MouseEnter = fakeSignal()
		card3D.MouseLeave = fakeSignal()
		function card3D:IsA()
			return false
		end
		function card3D:FindFirstAncestorWhichIsA(cls)
			return if cls == "LayerCollector" then surfaceRoot else nil
		end
		const hover3d = InteractSeam.hoverWith(card3D, world3d.env)
		card3D.MouseEnter:Fire(10, 10)
		expect.eq(world3d.env.RunService.Heartbeat:listeners(), 0, "3D MouseEnter alone starts no idle Heartbeat")
		expect.eq(hover3d:get(), false)
		hover3d:Destroy()

		-- nil UserInputType never matches MOUSE_BUTTON1 or MOUSE_MOVEMENT.
		const env = fakeServices()
		const target = fakeGui()
		const pressed = InteractSeam.pressWith(target, env)
		target.InputBegan:Fire({ UserInputType = nil, Position = Vector2.new(0, 0) } :: any)
		expect.eq(pressed:get(), false, "nil UserInputType never triggers press")
		pressed:Destroy()

		-- Default mode PluginGui press does not attach a duplicate WindowFocusReleased listener.
		const defaultEnv = fakeServices()
		InteractSeam.useEngine(defaultEnv)
		const defaultDock: any = {
			WindowFocusReleased = fakeSignal(),
			ChildAdded = fakeSignal(),
			ChildRemoved = fakeSignal(),
			AncestryChanged = fakeSignal(),
			Destroying = fakeSignal(),
			IsA = function(_, c)
				return c == "PluginGui" or c == "LayerCollector"
			end,
			GetChildren = function()
				return {}
			end,
		}
		const dockBtn = fakeGui()
		dockBtn.FindFirstAncestorWhichIsA = function(_, cls)
			return if cls == "PluginGui" or cls == "LayerCollector" then defaultDock else nil
		end
		const dockPress = Interact.press(dockBtn)
		expect.eq(defaultDock.WindowFocusReleased:listeners(), 1, "PluginHost.watch attaches single focus listener")
		dockBtn.InputBegan:Fire(fakeInput(MOUSE_BUTTON1))
		expect.eq(dockPress:get(), true)
		expect.eq(
			defaultDock.WindowFocusReleased:listeners(),
			1,
			"holding press in default mode does not duplicate WindowFocusReleased"
		)
		defaultDock.WindowFocusReleased:Fire()
		expect.eq(dockPress:get(), false, "PluginGui focus release via Input still releases press")
		dockPress:Destroy()
		Testing.reset()
	end
)

test("interact · ObjectMux snapshots bExtra and aExtra when 3+ listeners dispose mid-dispatch", function()
	Testing.reset()
	const env = fakeServices()
	InteractSeam.useEngine(env)
	const target = fakeGui()
	target.AncestryChanged = fakeSignal()

	local p3: any = nil
	local p4: any = nil
	local mode: string? = nil
	local findCalls = 0
	local disposedMidBegan = false
	local disposedMidAncestry = false
	target.FindFirstAncestorWhichIsA = function()
		findCalls += 1
		if mode == "self" and findCalls == 3 and p3 ~= nil then
			disposedMidBegan = true
			const toKill = p3
			p3 = nil
			toKill:Destroy()
		elseif mode == "sibling" and findCalls == 3 and p4 ~= nil then
			disposedMidAncestry = true
			const toKill = p4
			p4 = nil
			toKill:Destroy()
		end
		return nil
	end

	-- Self-disposing 3rd listener during InputBegan must not crash or skip 4th listener.
	const p1 = Interact.press(target)
	const p2 = Interact.press(target)
	p3 = Interact.press(target)
	p4 = Interact.press(target)

	findCalls = 0
	mode = "self"
	const okBegan, errBegan = pcall(function()
		target.InputBegan:Fire(fakeInput(MOUSE_BUTTON1))
	end)
	expect.eq(okBegan, true, `InputBegan self-dispose did not throw: {tostring(errBegan)}`)
	expect.eq(disposedMidBegan, true, "3rd listener self-disposed mid-InputBegan")
	expect.eq(p1:get(), true)
	expect.eq(p2:get(), true)
	expect.eq(p4:get(), true, "4th listener still ran after 3rd self-disposed")

	-- Re-attach p3 and test sibling disposal during AncestryChanged on aExtra.
	mode = nil
	p3 = Interact.press(target)
	const p5 = Interact.press(target)
	findCalls = 0
	mode = "sibling"
	const okAnc, errAnc = pcall(function()
		target.AncestryChanged:Fire()
	end)
	expect.eq(okAnc, true, `AncestryChanged sibling-dispose did not throw: {tostring(errAnc)}`)
	expect.eq(disposedMidAncestry, true, "sibling disposed mid-AncestryChanged")

	p1:Destroy()
	p2:Destroy()
	if p3 ~= nil then
		p3:Destroy()
	end
	if p4 ~= nil then
		p4:Destroy()
	end
	p5:Destroy()
	Testing.reset()
end)

test("interact · hover ignores obscuring hit with Interactable == false on self or ancestor", function()
	const world = hoverWorld()
	const target = fakeGui()
	function target:FindFirstAncestorWhichIsA(cls)
		return if cls == "LayerCollector" or cls == "BasePlayerGui" then world.root else nil
	end
	const overlay = fakeGui()
	overlay.Interactable = false
	overlay.Active = true
	overlay.InputSink = Enum.InputSink.Activate
	world.at = function()
		return { overlay, target }
	end

	const hovering = InteractSeam.hoverWith(target, world.env)
	target.InputBegan:Fire(moveAt(10, 10))
	expect.eq(hovering:get(), true, "overlay with Interactable == false does not block hover on target below")
	hovering:Destroy()

	-- Ancestor with Interactable == false also makes child non-claiming.
	const disabledAncestor: any = {
		Interactable = false,
		Parent = nil,
		IsA = function(_, cls: string)
			return cls == "GuiObject"
		end,
	}
	const childOverlay = fakeGui()
	childOverlay.Interactable = true
	childOverlay.Active = true
	childOverlay.Parent = disabledAncestor
	world.at = function()
		return { childOverlay, target }
	end

	const hovering2 = InteractSeam.hoverWith(target, world.env)
	target.InputBegan:Fire(moveAt(10, 10))
	expect.eq(hovering2:get(), true, "child under Interactable == false ancestor does not block hover")
	hovering2:Destroy()
	Testing.reset()
end)

test("interact · re-entrant unmount during pressed:set(true) does not leak pressHub or listeners", function()
	const Graph = require("@flux/Graph") :: any
	const env = fakeServices()
	const target = fakeGui()
	const stateChanged = Helpers.fakeSignal()
	const pressInput: any = {
		UserInputType = MOUSE_BUTTON1,
		UserInputState = Enum.UserInputState.Begin,
		Position = Compat.Vector2.new(10, 10),
		GetPropertyChangedSignal = function(_, prop: string)
			if prop == "UserInputState" then
				return stateChanged
			end
			return Helpers.fakeSignal()
		end,
	}

	local pressNode: any = nil
	local scope: any = nil
	local unmountedDuringSet = false
	scope = Flux.scope(function()
		pressNode = InteractSeam.pressWith(target, env)
		Flux.effect(function()
			pressNode:get()
		end)
	end)
	Flux.flush()

	const prevWake = Graph._internal.setWake(function()
		if not unmountedDuringSet and pressNode:peek() == true then
			unmountedDuringSet = true
			scope:Destroy()
		end
	end)
	const ok, err = pcall(function()
		target.InputBegan:Fire(pressInput)
	end)
	Graph._internal.setWake(prevWake)
	if not ok then
		error(err, 0)
	end

	expect.eq(unmountedDuringSet, true, "re-entrant unmount fired synchronously during pressed:set(true)")
	expect.eq(pressNode:peek(), nil, "press node was destroyed re-entrantly during pressed:set(true)")
	expect.eq(target.InputEnded:listeners(), 0, "no leaked object InputEnded listener after re-entrant unmount")
	expect.eq(stateChanged:listeners(), 0, "no leaked UserInputState listener after re-entrant unmount")
	expect.eq(
		env.UserInputService.InputEnded:listeners(),
		0,
		"pressRelease hub never leaked an active entry on re-entrant unmount"
	)

	-- Firing InputEnded later is a safe no-op with zero leaked hub listeners.
	pressInput.UserInputState = Enum.UserInputState.End
	env.UserInputService.InputEnded:Fire(pressInput, false)
	expect.eq(env.UserInputService.InputEnded:listeners(), 0)
	Testing.reset()
end)

test("interact · re-entrant unmount during hovering:set(on) does not leak hover tracker or touch entries", function()
	const Graph = require("@flux/Graph") :: any
	const function runHoverUnmount(inputKind: any, label: string)
		Testing.reset()
		const world = hoverWorld()
		const target = fakeGui()
		target.MouseEnter = fakeSignal()
		target.MouseLeave = fakeSignal()
		target.Parent = world.playerGui
		target.FindFirstAncestorWhichIsA = function(_, cls: string)
			return if cls == "BasePlayerGui" or cls == "PlayerGui" then world.playerGui else nil
		end

		local hoverNode: any = nil
		local scope: any = nil
		local unmountedDuringSet = false
		scope = Flux.scope(function()
			hoverNode = InteractSeam.hoverWith(target, world.env)
			Flux.effect(function()
				hoverNode:get()
			end)
		end)
		Flux.flush()

		const input: any = {
			UserInputType = inputKind,
			UserInputState = Enum.UserInputState.Begin,
			Position = Compat.Vector3.new(10, 10, 0),
		}

		const prevWake = Graph._internal.setWake(function()
			if not unmountedDuringSet and hoverNode:peek() == true then
				unmountedDuringSet = true
				scope:Destroy()
			end
		end)
		const ok, err = pcall(function()
			target.InputBegan:Fire(input)
		end)
		Graph._internal.setWake(prevWake)
		if not ok then
			error(err, 0)
		end

		expect.eq(unmountedDuringSet, true, `{label}: re-entrant unmount fired synchronously during hovering:set(true)`)
		expect.eq(hoverNode:peek(), nil, `{label}: hover node was destroyed re-entrantly`)
		expect.eq(world.listening(), 0, `{label}: hover tracker leaked zero global listeners`)
		expect.eq(target.InputBegan:listeners(), 0, `{label}: target InputBegan cleaned up`)
		expect.eq(target.InputChanged:listeners(), 0, `{label}: target InputChanged cleaned up`)
		expect.eq(target.InputEnded:listeners(), 0, `{label}: target InputEnded cleaned up`)

		-- Subsequent events after disposal are safe no-ops and do not re-retain tracker.
		target.InputEnded:Fire(input)
		target.MouseEnter:Fire(10, 10)
		target.MouseLeave:Fire()
		expect.eq(world.listening(), 0, `{label}: post-disposal events never re-retain hover tracker`)
		Testing.reset()
	end

	runHoverUnmount(MOUSE_MOVEMENT, "mouse hover")
	runHoverUnmount(TOUCH, "touch hover")
end)
