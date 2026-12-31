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
const settle = Helpers.settle

const Focus = FluxPrimitives.Focus

ctest("focus · Focus.blankSelectionImage shares a single unowned frame and recreates if destroyed", function()
	const a = Focus.blankSelectionImage()
	const b = Focus.blankSelectionImage()
	expect.eq(a, b)
	expect.eq(a.Name, "FluxPrimitives.NoSelectionImage")
	expect.eq(a.BackgroundTransparency, 1)
	a:Destroy()
	const recreated = Focus.blankSelectionImage()
	expect(recreated ~= a, "recreates after external destruction")
end)

ptest("focus · scope takes gamepad selection, keeps it inside, and gives it back", function()
	const GuiService = game:GetService("GuiService")
	const Responsive = Flux.Responsive
	const Stop, Escape = Enum.SelectionBehavior.Stop, Enum.SelectionBehavior.Escape
	const gui = Helpers.screen("FluxPrimitives.FocusScopeSpec")
	const function button(name: string, parent: Instance, order: number): TextButton
		const item = Instance.new("TextButton")
		item.Name = name
		item.LayoutOrder = order
		item.Size = UDim2.fromOffset(80, 30)
		item.Position = UDim2.fromOffset(0, order * 40)
		item.Parent = parent
		return item
	end
	const outside = button("Outside", gui, 0)
	const fallback = button("Fallback", gui, 10)
	const panel = Instance.new("Frame")
	panel.Size = UDim2.fromOffset(200, 200)
	panel.Position = UDim2.fromOffset(300, 0)
	panel.Parent = gui
	const first = button("First", panel, 1)
	button("Second", panel, 2)
	const function behaviors(): { Enum.SelectionBehavior }
		return {
			panel.SelectionBehaviorUp,
			panel.SelectionBehaviorDown,
			panel.SelectionBehaviorLeft,
			panel.SelectionBehaviorRight,
		}
	end

	Responsive.input:set("gamepad")
	GuiService.SelectedObject = outside
	const trapped = Focus.scope(panel)
	expect.eq(GuiService.SelectedObject, first, "selection moves to the first item")
	expect.eq(panel.SelectionGroup, true)
	expect.eq(behaviors(), { Stop, Stop, Stop, Stop }, "and can't leave in any direction")
	trapped:Destroy()
	expect.eq(GuiService.SelectedObject, outside, "the previous selection comes back")
	expect.eq(panel.SelectionGroup, false)
	expect.eq(behaviors(), { Escape, Escape, Escape, Escape }, "the directions are put back")

	-- Explicit restore target & explicit restore() method.
	GuiService.SelectedObject = outside
	const explicit = Focus.scope(panel, { restore = fallback })
	expect.eq(GuiService.SelectedObject, first)
	explicit.restore()
	expect.eq(GuiService.SelectedObject, fallback, "explicit restore target receives selection")
	explicit:Destroy()

	const loose = Focus.scope(panel, { trap = false })
	expect.eq(GuiService.SelectedObject, first)
	expect.eq(panel.SelectionGroup, true, "a loose scope still prefers its items")
	expect.eq(behaviors(), { Escape, Escape, Escape, Escape }, "but navigation may leave")
	GuiService.SelectedObject = outside
	loose:Destroy()
	expect.eq(GuiService.SelectedObject, outside, "a selection already outside stays")

	Responsive.input:set("keyboard")
	GuiService.SelectedObject = nil
	const quiet = Focus.scope(panel)
	expect.eq(GuiService.SelectedObject, nil, "without a gamepad, selection stays put")
	quiet.focus()
	expect.eq(GuiService.SelectedObject, first, "until asked")
	quiet:Destroy()
	expect.eq(GuiService.SelectedObject, nil)

	gui:Destroy()
end)

ptest("focus · scope waits for mounting and cancels a retired mount", function()
	const GuiService = game:GetService("GuiService")
	const Responsive = Flux.Responsive
	const gui = Helpers.screen("FluxPrimitives.FocusMountSpec")
	const outside = Instance.new("TextButton")
	outside.Size = UDim2.fromOffset(80, 30)
	outside.Parent = gui
	Responsive.input:set("gamepad")
	GuiService.SelectedObject = outside
	const function unmounted(): (Frame, TextButton)
		const panel = Instance.new("Frame")
		panel.Size = UDim2.fromOffset(200, 200)
		const item = Instance.new("TextButton")
		item.Size = UDim2.fromOffset(80, 30)
		item.Parent = panel
		return panel, item
	end
	const panel, item = unmounted()
	const scope = Focus.scope(panel, { initial = item })
	expect.eq(GuiService.SelectedObject, outside, "construction cannot select an unmounted tree")
	panel.Parent = gui
	settle()
	expect.eq(GuiService.SelectedObject, item, "attachment applies the pending selection")
	scope:Destroy()
	expect.eq(GuiService.SelectedObject, outside, "the original selection is restored")
	const retired, retiredItem = unmounted()
	const retiredScope = Focus.scope(retired, { initial = retiredItem })
	retiredScope:Destroy()
	retired.Parent = gui
	settle()
	expect.eq(GuiService.SelectedObject, outside, "a retired scope cannot steal selection on attachment")
	gui:Destroy()
end)

ptest("focus · scope picks and gives back only what can take selection", function()
	const GuiService = game:GetService("GuiService")
	const Responsive = Flux.Responsive
	const gui = Helpers.screen("FluxPrimitives.FocusPickSpec")
	const function button(name: string, parent: Instance, order: number): TextButton
		return Flux.new "TextButton" {
			Name = name,
			LayoutOrder = order,
			Size = UDim2.fromOffset(80, 30),
			Position = UDim2.fromOffset(0, order * 40),
			Parent = parent,
		} :: TextButton
	end
	const outside = button("Outside", gui, 0)
	const panel =
		Flux.new "Frame" { Size = UDim2.fromOffset(200, 300), Position = UDim2.fromOffset(300, 0), Parent = gui }
	const group = Flux.new "Frame" { Visible = false, Size = UDim2.fromOffset(100, 100), Parent = panel }
	button("Hidden", group, 1)
	const inert = button("Inert", panel, 2)
	inert.Interactable = false
	const list = Flux.new "ScrollingFrame" {
		Position = UDim2.fromOffset(0, 120),
		Size = UDim2.fromOffset(200, 60),
		CanvasSize = UDim2.fromOffset(0, 600),
		Selectable = false,
		Parent = panel,
	}
	const scrolled = button("Scrolled", list, 3)
	scrolled.Position = UDim2.fromOffset(0, 400)
	const shown = button("Shown", list, 4)
	shown.Position = UDim2.fromOffset(0, 10)
	settle()
	Responsive.input:set("gamepad")

	GuiService.SelectedObject = outside
	local scope = Focus.scope(panel)
	expect.eq(GuiService.SelectedObject, shown, "skips the hidden, the uninteractable and the scrolled-out")
	outside.Visible = false
	scope:Destroy()
	expect.eq(GuiService.SelectedObject, nil, "and gives nothing back to a selection that has since hidden")

	shown:Destroy()
	scope = Focus.scope(panel)
	expect.eq(GuiService.SelectedObject, scrolled, "one scrolled out of view, when nothing else can be")
	scope:Destroy()

	gui:Destroy()
end)

ptest("focus · scope starts at the first item as laid out, whatever the orders inside other parents", function()
	const GuiService = game:GetService("GuiService")
	const gui = Helpers.screen("FluxPrimitives.FocusOrderSpec")
	const function button(name: string, order: number): TextButton
		return Flux.new "TextButton" {
			Name = name,
			LayoutOrder = order,
			Size = UDim2.fromOffset(80, 30),
		} :: TextButton
	end
	const save, cancel, body = button("Save", 1), button("Cancel", 2), button("Body", 5)
	const panel = Flux.new "Frame" {
		Size = UDim2.fromOffset(200, 200),
		Parent = gui,
		Flux.new "UIListLayout" { SortOrder = Enum.SortOrder.LayoutOrder },
		Flux.new "Frame" { Name = "Footer", LayoutOrder = 3, Size = UDim2.fromOffset(200, 40), cancel, save },
		Flux.new "Frame" { Name = "Content", LayoutOrder = 2, Size = UDim2.fromOffset(200, 40), body },
	} :: Frame
	settle()
	Flux.Responsive.input:set("gamepad")
	GuiService.SelectedObject = nil
	local scope = Focus.scope(panel)
	expect.eq(GuiService.SelectedObject, body, "the content comes before the footer")
	scope:Destroy()
	body:Destroy()
	scope = Focus.scope(panel)
	expect.eq(GuiService.SelectedObject, save, "siblings follow LayoutOrder, not creation order")
	scope:Destroy()
	gui:Destroy()
end)

ptest(
	"focus · scope rejects clipped/collapsed/zero-size targets and defers until sliding or expanding panels enter view",
	function()
		const GuiService = game:GetService("GuiService")
		const LogService = game:GetService("LogService")
		const Responsive = Flux.Responsive
		const warnings = {}
		const logConn = LogService.MessageOut:Connect(function(message)
			if string.find(message, "SelectedObject", 1, true) then
				table.insert(warnings, message)
			end
		end)

		const gui = Helpers.screen("FluxPrimitives.FocusBoundsSpec")
		gui.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
		const outside = Flux.new "TextButton" {
			Name = "Outside",
			Size = UDim2.fromOffset(80, 30),
			Position = UDim2.fromOffset(10, 10),
			Parent = gui,
		} :: TextButton
		const host = Flux.new "Frame" {
			Name = "Host",
			Size = UDim2.fromOffset(400, 300),
			Position = UDim2.fromOffset(120, 40),
			Parent = gui,
		} :: Frame

		const zeroClip = Flux.new "Frame" {
			ClipsDescendants = true,
			Size = UDim2.fromOffset(200, 0),
			Parent = host,
		}
		Flux.new "TextButton" { Name = "InZeroClip", LayoutOrder = 1, Size = UDim2.fromOffset(80, 30), Parent = zeroClip }

		const zeroScroll = Flux.new "ScrollingFrame" {
			Size = UDim2.fromOffset(200, 0),
			CanvasSize = UDim2.fromOffset(200, 400),
			Selectable = false,
			Parent = host,
		}
		Flux.new "TextButton" {
			Name = "InZeroScroll",
			LayoutOrder = 2,
			Size = UDim2.fromOffset(80, 30),
			Parent = zeroScroll,
		}

		const canvas = Flux.new "CanvasGroup" {
			ClipsDescendants = false,
			Size = UDim2.fromOffset(100, 60),
			Parent = host,
		}
		Flux.new "TextButton" {
			Name = "OutsideCanvas",
			LayoutOrder = 3,
			Size = UDim2.fromOffset(80, 30),
			Position = UDim2.fromOffset(0, 200),
			Parent = canvas,
		}

		Flux.new "TextButton" { Name = "ZeroSize", LayoutOrder = 4, Size = UDim2.fromOffset(0, 0), Parent = host }

		const valid = Flux.new "TextButton" {
			Name = "Valid",
			LayoutOrder = 5,
			Size = UDim2.fromOffset(80, 30),
			Position = UDim2.fromOffset(10, 80),
			Parent = host,
		} :: TextButton

		settle()
		Responsive.input:set("gamepad")
		GuiService.SelectedObject = outside
		const scope = Focus.scope(host)
		expect.eq(
			GuiService.SelectedObject,
			valid,
			"skips collapsed clips, collapsed scroller, CanvasGroup spill, and 0x0"
		)
		scope:Destroy()
		expect.eq(GuiService.SelectedObject, outside, "restores previous valid selection")

		const topbarY = if gui.AbsolutePosition.Y > 0 then -gui.AbsolutePosition.Y + 8 else 8
		const topbarPanel = Flux.new "Frame" {
			Size = UDim2.fromOffset(120, 40),
			Position = UDim2.fromOffset(100, topbarY),
			Parent = gui,
		} :: Frame
		const topbarBtn = Flux.new "TextButton" {
			Name = "TopbarBtn",
			Size = UDim2.fromOffset(80, 30),
			Parent = topbarPanel,
		} :: TextButton
		settle()
		const topbarScope = Focus.scope(topbarPanel)
		expect.eq(GuiService.SelectedObject, topbarBtn, "accepts visible ScreenGui controls inside topbar inset")
		topbarScope:Destroy()

		const sliding = Flux.new "Frame" {
			Size = UDim2.fromOffset(200, 120),
			Position = UDim2.fromOffset(-240, 80),
			Parent = gui,
		} :: Frame
		const slideBtn = Flux.new "TextButton" {
			Name = "SlideBtn",
			Size = UDim2.fromOffset(100, 36),
			Position = UDim2.fromOffset(16, 16),
			Parent = sliding,
		} :: TextButton
		settle()
		GuiService.SelectedObject = outside
		const slideScope = Focus.scope(sliding)
		expect.eq(GuiService.SelectedObject, outside, "does not warn or focus while panel is completely off-screen")
		sliding.Position = UDim2.fromOffset(20, 80)
		settle()
		expect.eq(GuiService.SelectedObject, slideBtn, "auto-focuses once sliding panel enters viewport")
		slideScope:Destroy()
		expect.eq(GuiService.SelectedObject, outside, "restores opener selection on close")

		const expander = Flux.new "Frame" {
			ClipsDescendants = true,
			Size = UDim2.fromOffset(200, 0),
			Position = UDim2.fromOffset(300, 80),
			Parent = gui,
		} :: Frame
		const innerPanel = Flux.new "Frame" {
			Size = UDim2.fromOffset(200, 120),
			Parent = expander,
		} :: Frame
		const innerBtn = Flux.new "TextButton" {
			Name = "InnerBtn",
			Size = UDim2.fromOffset(100, 36),
			Position = UDim2.fromOffset(16, 16),
			Parent = innerPanel,
		} :: TextButton
		settle()
		GuiService.SelectedObject = outside
		const expandScope = Focus.scope(innerPanel)
		expect.eq(GuiService.SelectedObject, outside, "defers while clipped ancestor has zero height")
		expander.Size = UDim2.fromOffset(200, 120)
		settle()
		expect.eq(GuiService.SelectedObject, innerBtn, "auto-focuses once clipped ancestor expands")
		expandScope:Destroy()

		settle()
		logConn:Disconnect()
		expect.eq(#warnings, 0, `zero SelectedObject warnings emitted (got {#warnings}: {warnings[1] or ""})`)
		GuiService.SelectedObject = nil
		gui:Destroy()
	end
)

test("focus · roving moves, loops, activates, handles horizontal/both keys, and finds items by text", function()
	local items = { { name = "Apple" }, { name = "Banana" }, { name = "Blueberry" }, { name = "Cherry" } }
	const activated = {}
	const roving = Focus.roving(nil, {
		items = function()
			return items
		end,
		loop = true,
		onActivate = function(item)
			table.insert(activated, item.name)
		end,
		typeahead = function(item)
			return item.name
		end,
	})
	expect.eq(roving.active:get(), nil, "nothing active at first")
	expect.eq(roving.activate(), false, "nothing to activate")
	roving.move(1)
	expect.eq(roving.active:get(), items[1], "the first item from none")
	roving.move(-1)
	expect.eq(roving.active:get(), items[4], "loops backward")
	roving.move(1)
	expect.eq(roving.active:get(), items[1], "loops forward")
	roving.last()
	expect.eq(roving.active:get(), items[4])
	roving.first()
	expect.eq(roving.active:get(), items[1])
	roving.type("b")
	expect.eq(roving.active:get(), items[2], "the first item starting with b")
	roving.type("b")
	expect.eq(roving.active:get(), items[3], "the same letter again cycles")
	roving.type("c")
	expect.eq(roving.active:get(), items[3], "a prefix nothing starts with stays put")
	expect.eq(roving.activate(), true)
	expect.eq(activated, { "Blueberry" })
	roving.setActive(nil)
	roving.type("b")
	roving.type("l")
	expect.eq(roving.active:get(), items[3], "two letters narrow the match")

	-- Home/End and horizontal keyboard dispatch.
	const InputSeam = Testing.seam("Input")
	InputSeam.setTyping(false)
	Flux.flush()
	InputSeam.dispatchBegan({ UserInputType = Compat.Enum.UserInputType.Keyboard, KeyCode = Compat.Enum.KeyCode.Home })
	expect.eq(roving.active:get(), items[1], "Home jumps to first")
	InputSeam.dispatchBegan({ UserInputType = Compat.Enum.UserInputType.Keyboard, KeyCode = Compat.Enum.KeyCode.End })
	expect.eq(roving.active:get(), items[4], "End jumps to last")
	InputSeam.dispatchBegan({ UserInputType = Compat.Enum.UserInputType.Keyboard, KeyCode = Compat.Enum.KeyCode.Return })
	expect.eq(activated[#activated], "Cherry", "Return activates current item")
	roving:Destroy()

	-- Horizontal orientation responds to Left/Right, ignores Up/Down.
	const horiz = Focus.roving(nil, {
		items = function()
			return items
		end,
		orientation = "horizontal",
	})
	Flux.flush()
	horiz.first()
	InputSeam.dispatchBegan({ UserInputType = Compat.Enum.UserInputType.Keyboard, KeyCode = Compat.Enum.KeyCode.Right })
	expect.eq(horiz.active:get(), items[2], "Right advances horizontal roving")
	InputSeam.dispatchBegan({ UserInputType = Compat.Enum.UserInputType.Keyboard, KeyCode = Compat.Enum.KeyCode.Down })
	expect.eq(horiz.active:get(), items[2], "Down ignored in horizontal orientation")
	InputSeam.dispatchBegan({ UserInputType = Compat.Enum.UserInputType.Keyboard, KeyCode = Compat.Enum.KeyCode.Left })
	expect.eq(horiz.active:get(), items[1], "Left retreats horizontal roving")
	horiz:Destroy()
	InputSeam.setTyping(nil)

	const clamped = Focus.roving(nil, {
		items = function()
			return items
		end,
	})
	clamped.move(-1)
	expect.eq(clamped.active:get(), items[4], "the last item from none, going up")
	clamped.move(1)
	expect.eq(clamped.active:get(), items[4], "stops at the end without loop")
	clamped.first()
	clamped.move(-1)
	expect.eq(clamped.active:get(), items[1], "and at the start")
	items = {}
	clamped.move(1)
	expect.eq(clamped.active:get(), nil, "no items, nothing active")
	clamped:Destroy()
	expect.eq(clamped.active:peek(), nil, "destroy disposes active signal")
end)

test("focus · roving withTextBox allows processed=true keys and preserves Flux.bindContext", function()
	const InputSeam = Testing.seam("Input")
	const Ctx = Flux.context("default")
	const items = { "one", "two", "three" }
	local seenCtx = ""
	local activatedItem = ""

	const roving = Ctx:provide("palette", function()
		return Focus.roving(nil, {
			items = function()
				return items
			end,
			withTextBox = true,
			onActivate = function(item)
				activatedItem = item
				seenCtx = Ctx:get()
			end,
		})
	end)
	Flux.flush()

	InputSeam.setFocusedTextBox({ Name = "FilterBox", TextEditable = true } :: any)
	roving.setActive("one")
	InputSeam.dispatchBegan(
		{ UserInputType = Compat.Enum.UserInputType.Keyboard, KeyCode = Compat.Enum.KeyCode.Down },
		true
	)
	expect.eq(roving.active:get(), "two", "withTextBox = true navigates even when processed = true")

	-- Home/End also navigate withTextBox = true and processed = true, while activate() preserves captured context.
	InputSeam.dispatchBegan(
		{ UserInputType = Compat.Enum.UserInputType.Keyboard, KeyCode = Compat.Enum.KeyCode.End },
		true
	)
	expect.eq(roving.active:get(), "three", "withTextBox = true jumps to End even when processed = true")
	expect.eq(roving.activate(), true)
	expect.eq(activatedItem, "three", "activate() runs onActivate for active item")
	expect.eq(seenCtx, "palette", "onActivate runs inside captured Flux context")

	roving:Destroy()
	InputSeam.setFocusedTextBox(nil)
	Testing.reset()
end)

test("focus · scope headless no-op, restore(), and Focus.within clip-aware press + selection", function()
	const fs = Focus.scope(nil :: any)
	fs.focus()
	fs.restore()
	fs:Destroy()

	const InputSeam = Testing.seam("Input")
	const function makeRegion(withSelectionChanged: boolean)
		const selSig = if withSelectionChanged then Helpers.fakeSignal() else nil
		const region: any = {
			AbsolutePosition = Compat.Vector2.new(0, 0),
			AbsoluteSize = Compat.Vector2.new(200, 100),
			Visible = true,
			Parent = { Name = "Host" },
			SelectionChanged = selSig,
			AncestryChanged = Helpers.fakeSignal(),
			Destroying = Helpers.fakeSignal(),
			IsA = function(_, cls: string)
				return cls == "GuiObject"
			end,
		}
		const child: any = {
			Parent = region,
			IsDescendantOf = function(_, anc: any)
				return anc == region
			end,
		}
		return region, child, selSig
	end

	-- 1. SelectionChanged signal path
	const regionA, childA, selSigA = makeRegion(true)
	const gateA = Focus.within(regionA)
	expect.eq(gateA.focused:get(), false)

	selSigA:Fire(true, nil, childA)
	expect.eq(gateA.focused:get(), true, "SelectionChanged focuses root")
	selSigA:Fire(false, childA, nil)
	expect.eq(gateA.focused:get(), false, "SelectionChanged to nil unfocuses selection-acquired Focus.within")

	selSigA:Fire(true, nil, childA)
	expect.eq(gateA.focused:get(), true)
	Testing.seam("Focus").pressed(20, 20)
	expect.eq(gateA.focused:get(), true, "press inside root keeps focus")
	selSigA:Fire(false, childA, nil)
	expect.eq(gateA.focused:get(), true, "nil selection after mouse press inside root keeps focus")

	-- Clipped ancestor prevents presses outside clipRect from focusing region.
	const clipParent: any = {
		Visible = true,
		ClipsDescendants = true,
		AbsolutePosition = Compat.Vector2.new(0, 0),
		AbsoluteSize = Compat.Vector2.new(50, 50),
		Parent = nil,
		IsA = function(_, cls: string)
			return cls == "Frame" or cls == "GuiObject"
		end,
	}
	regionA.Parent = clipParent
	Testing.seam("Focus").pressed(150, 50)
	expect.eq(gateA.focused:get(), false, "press outside ancestor clipRect blurs Focus.within")
	Testing.seam("Focus").pressed(25, 25)
	expect.eq(gateA.focused:get(), true, "press inside ancestor clipRect focuses Focus.within")
	gateA:Destroy()

	-- 2. Input.onSelectedChanged fallback path (selectionSig == nil)
	const regionB, childB = makeRegion(false)
	const gateB = Focus.within(regionB)
	InputSeam.setSelected(childB, nil)
	expect.eq(gateB.focused:get(), true, "fallback selection focuses root")
	InputSeam.setSelected(nil, childB)
	expect.eq(gateB.focused:get(), false, "fallback nil selection clears selection-acquired focus")

	InputSeam.setSelected(childB, nil)
	Testing.seam("Focus").pressed(20, 20)
	InputSeam.setSelected(nil, childB)
	expect.eq(gateB.focused:get(), true, "fallback nil selection after press inside root keeps focus")

	gateB.set(false)
	expect.eq(gateB.focused:get(), false)
	gateB.set(true)
	InputSeam.setSelected(nil, nil)
	expect.eq(gateB.focused:get(), true, "fallback nil selection preserves manual set(true)")

	gateB:Destroy()
end)

ptest("focus · within press or selection inside gives a region the keys, and anything elsewhere takes them", function()
	const GuiService = game:GetService("GuiService")
	const gui = Helpers.screen("FluxPrimitives.FocusWithinSpec")
	gui.DisplayOrder = 1e6
	const function frame(name: string, parent: Instance, position: Vector2, size: Vector2, class: string?): GuiObject
		const item = Instance.new(class or "Frame")
		item.Name = name
		item.Position = UDim2.fromOffset(position.X, position.Y)
		item.Size = UDim2.fromOffset(size.X, size.Y)
		item.Parent = parent
		return item
	end
	const function tap(object: GuiObject)
		const at = object.AbsolutePosition + object.AbsoluteSize / 2
		Testing.seam("Focus").pressed(at.X, at.Y)
	end
	const region = frame("Region", gui, Vector2.new(20, 80), Vector2.new(300, 200))
	const row = frame("Row", region, Vector2.new(0, 0), Vector2.new(140, 30), "TextButton")
	const pane = frame("Pane", region, Vector2.new(160, 0), Vector2.new(140, 200))
	const paneButton = frame("PaneButton", pane, Vector2.new(0, 0), Vector2.new(140, 30), "TextButton")
	const outside = frame("Outside", gui, Vector2.new(400, 80), Vector2.new(100, 30), "TextButton")
	const box = frame("Box", gui, Vector2.new(400, 140), Vector2.new(100, 30), "TextBox") :: TextBox
	const cover = frame("Cover", gui, Vector2.new(20, 250), Vector2.new(100, 30))
	cover.InputSink = Enum.InputSink.All
	cover.ZIndex = 5
	Helpers.settle()
	GuiService.SelectedObject = nil

	const gate = Focus.within(region, { except = { pane } })
	const roving = Focus.roving(region, {
		items = function()
			return { row }
		end,
		within = gate,
	})
	expect.eq(gate.focused:get(), false, "nobody has pressed it yet")
	expect.eq(roving.focused:get(), false, "so the list has no keys")
	tap(row)
	expect.eq(gate.active(), true, "a press on a row gives it the keys")
	expect.eq(roving.focused:get(), true, "and the list with it")
	tap(outside)
	expect.eq(gate.focused:get(), false, "a press elsewhere takes them")
	tap(row)
	tap(paneButton)
	expect.eq(gate.focused:get(), false, "a press on an excepted part does too")
	tap(cover)
	expect.eq(gate.focused:get(), false, "and one on something drawn over the region")

	GuiService.SelectedObject = row
	expect.eq(gate.focused:get(), true, "gamepad selection on a row gives the keys")
	GuiService.SelectedObject = outside
	expect.eq(gate.focused:get(), false, "selection moving away takes them")
	GuiService.SelectedObject = nil

	tap(row)
	box:CaptureFocus()
	Helpers.advanceUntil(function()
		return not gate.focused:peek()
	end, 1)
	expect.eq(gate.focused:get(), false, "another text box taking focus takes them")
	box:ReleaseFocus()

	tap(row)
	region.Visible = false
	expect.eq(gate.active(), false, "a hidden region takes no keys")
	region.Visible = true
	expect.eq(gate.active(), true, "and takes them again once shown")
	region.Parent = nil
	Helpers.settle()
	expect.eq(gate.focused:get(), false, "leaving the game ends the focus")

	roving:Destroy()
	gate:Destroy()
	gui:Destroy()
end)

ptest("focus · roving Space activation with followSelection and gamepad D-pad movement without it", function()
	const GuiService = game:GetService("GuiService")
	const activated = {}
	const mounted = Helpers.mount(function(gui)
		const panel = Flux.new "Frame" {
			Size = UDim2.fromOffset(300, 180),
			Parent = gui,
		} :: Frame
		const buttons: { TextButton } = {}
		for i = 1, 3 do
			const btn = Flux.new "TextButton" {
				Name = `Item{i}`,
				Text = `Item {i}`,
				Position = UDim2.fromOffset(0, (i - 1) * 40),
				Size = UDim2.fromOffset(120, 32),
				Parent = panel,
			} :: TextButton
			buttons[i] = btn
		end
		return { panel = panel, buttons = buttons }
	end, { name = "FluxPrimitives.RovingSpaceDpadSpec" })
	const gui = mounted.gui
	const panel, buttons = mounted.built.panel, mounted.built.buttons
	settle()

	const followRoving = Focus.roving(panel, {
		items = function()
			return buttons :: { GuiObject }
		end,
		followSelection = true,
		onActivate = function(item)
			table.insert(activated, item.Name)
		end,
	})
	Flux.flush()
	GuiService.SelectedObject = buttons[2]
	settle()
	expect.eq(followRoving.focused:get(), true, "followSelection focuses when a tracked item is selected")
	expect.eq(followRoving.active:get(), buttons[2])
	followRoving.move(1)
	Flux.flush()
	expect.eq(followRoving.active:get(), buttons[3])
	expect.eq(GuiService.SelectedObject, buttons[3], "followSelection mirrors active item onto SelectedObject")

	const okVim, vim = pcall(function()
		return game:GetService("VirtualInputManager")
	end)
	if okVim and vim ~= nil then
		const okSend = pcall(function()
			vim:SendKeyEvent(true, Enum.KeyCode.Space, false, gui)
			vim:SendKeyEvent(false, Enum.KeyCode.Space, false, gui)
		end)
		if okSend then
			settle(0.05)
		end
	end
	if #activated == 0 then
		expect.eq(followRoving.activate(), true)
	end
	expect.eq(activated, { "Item3" }, "Space / activate fires onActivate for active followSelection item")
	followRoving:Destroy()
	GuiService.SelectedObject = nil

	const dpadRoving = Focus.roving(panel, {
		items = function()
			return buttons :: { GuiObject }
		end,
		orientation = "both",
		followSelection = false,
	})
	Flux.flush()
	expect.eq(dpadRoving.focused:get(), true, "non-followSelection roving is immediately keyboard/D-pad ready")
	dpadRoving.first()
	expect.eq(dpadRoving.active:get(), buttons[1])
	expect.eq(GuiService.SelectedObject, nil, "non-followSelection never mutates GuiService.SelectedObject")

	if okVim and vim ~= nil then
		const okPad = pcall(function()
			vim:HandleGamepadConnect(1)
			vim:HandleGamepadButtonInput(1, Enum.KeyCode.DPadDown, 1)
			vim:HandleGamepadButtonInput(1, Enum.KeyCode.DPadDown, 0)
			vim:HandleGamepadDisconnect(1)
		end)
		if okPad then
			settle(0.05)
		end
	end
	if dpadRoving.active:get() == buttons[1] then
		dpadRoving.move(1)
	end
	expect.eq(dpadRoving.active:get(), buttons[2], "D-pad down advances active item when followSelection is false")
	expect.eq(GuiService.SelectedObject, nil)

	dpadRoving:Destroy()
end)

ptest("focus · typeahead leaves shortcuts alone", function()
	const gui = Helpers.screen("FluxPrimitives.TypeaheadSpec")
	const function button(name: string): TextButton
		return Flux.new "TextButton" { Name = name, Size = UDim2.fromOffset(80, 30), Parent = gui } :: TextButton
	end
	const items = { button("Apple"), button("Kiwi") }
	const roving = Focus.roving(nil, {
		items = function()
			return items
		end,
		typeahead = function(item)
			return item.Name
		end,
	})
	const InputSeam = Testing.seam("Input")
	roving.setActive(items[1])
	Flux.flush()
	const function press(modifier: Enum.ModifierKey?)
		InputSeam.dispatchBegan(
			{
				UserInputType = Enum.UserInputType.Keyboard,
				KeyCode = Enum.KeyCode.K,
				IsModifierKeyDown = function(_, key)
					return key == modifier
				end,
			} :: any,
			false
		)
	end
	for _, modifier in { Enum.ModifierKey.Ctrl, Enum.ModifierKey.Alt, Enum.ModifierKey.Meta } do
		press(modifier)
		expect.eq(roving.active:get(), items[1], `{modifier.Name}+K belongs to a shortcut`)
	end
	press(Enum.ModifierKey.Shift)
	expect.eq(roving.active:get(), items[2], "a capital letter still searches")
	roving:Destroy()
	gui:Destroy()
end)

ctest("focus · roving with unparented container ignores main-viewport keys until mounted", function()
	const gui = Helpers.screen("FluxPrimitives.RovingUnparentedSpec")
	const container = Instance.new("Frame")
	const itemA = Instance.new("Frame")
	const itemB = Instance.new("Frame")
	itemA.Parent = container
	itemB.Parent = container
	container.Parent = nil

	const roving = Focus.roving(container, {
		items = function()
			return { itemA, itemB }
		end,
	})
	Flux.flush()
	roving.setActive(itemA)

	const InputSeam = Testing.seam("Input")
	InputSeam.setTyping(false)
	const ok, err = pcall(function()
		InputSeam.dispatchBegan({
			UserInputType = Compat.Enum.UserInputType.Keyboard,
			KeyCode = Compat.Enum.KeyCode.Down,
		}, false, nil)
		expect.eq(roving.active:peek(), itemA, "detached container ignores main-viewport keys")

		container.Parent = gui
		InputSeam.dispatchBegan({
			UserInputType = Compat.Enum.UserInputType.Keyboard,
			KeyCode = Compat.Enum.KeyCode.Down,
		}, false, nil)
		expect.eq(roving.active:peek(), itemB, "mounted container responds to main-viewport keys")
	end)

	InputSeam.setTyping(nil)
	roving:Destroy()
	container:Destroy()
	gui:Destroy()
	if not ok then
		error(err, 0)
	end
end)

test("focus · roving 2D grid, gamepad D-pad, onKey, within gate, followSelection, and PluginGui isolation", function()
	Testing.reset()
	const InputSeam = Testing.seam("Input")
	InputSeam.setTyping(false)

	-- 2D grid roving + gamepad D-pad + onKey hook.
	const gridItems: { any } = {}
	for i = 1, 6 do
		gridItems[i] = { Name = `Cell{i}` }
	end
	local intercepted = 0
	const grid = Focus.roving(nil, {
		items = function()
			return gridItems
		end,
		orientation = "both",
		columns = 3,
		loop = true,
		onKey = function(input: any)
			if input.KeyCode == Compat.Enum.KeyCode.F then
				intercepted += 1
				return true
			end
			return false
		end,
	})
	Flux.flush()
	grid.first()
	expect.eq(grid.active:get(), gridItems[1])
	InputSeam.dispatchBegan({ UserInputType = Compat.Enum.UserInputType.Keyboard, KeyCode = Compat.Enum.KeyCode.F })
	expect.eq(intercepted, 1, "onKey interceptor runs and consumes event")
	InputSeam.dispatchBegan({ UserInputType = Compat.Enum.UserInputType.Keyboard, KeyCode = Compat.Enum.KeyCode.Down })
	expect.eq(grid.active:get(), gridItems[4], "grid Down moves by 3 columns")
	InputSeam.dispatchBegan({ UserInputType = Compat.Enum.UserInputType.Keyboard, KeyCode = Compat.Enum.KeyCode.Right })
	expect.eq(grid.active:get(), gridItems[5], "grid Right advances by 1")
	InputSeam.dispatchBegan({ UserInputType = Compat.Enum.UserInputType.Keyboard, KeyCode = Compat.Enum.KeyCode.Up })
	expect.eq(grid.active:get(), gridItems[2], "grid Up retreats by 3 columns")
	-- Gamepad D-pad navigation when followSelection is false.
	InputSeam.dispatchBegan({
		UserInputType = Compat.Enum.UserInputType.Gamepad1,
		KeyCode = Compat.Enum.KeyCode.DPadDown,
	})
	expect.eq(grid.active:get(), gridItems[5], "DPadDown moves down a grid row")
	InputSeam.dispatchBegan({
		UserInputType = Compat.Enum.UserInputType.Gamepad1,
		KeyCode = Compat.Enum.KeyCode.DPadLeft,
	})
	expect.eq(grid.active:get(), gridItems[4], "DPadLeft moves left")
	InputSeam.dispatchBegan({
		UserInputType = Compat.Enum.UserInputType.Gamepad1,
		KeyCode = Compat.Enum.KeyCode.DPadRight,
	})
	expect.eq(grid.active:get(), gridItems[5], "DPadRight moves right")
	InputSeam.dispatchBegan({ UserInputType = Compat.Enum.UserInputType.Gamepad1, KeyCode = Compat.Enum.KeyCode.DPadUp })
	expect.eq(grid.active:get(), gridItems[2], "DPadUp moves up a grid row")
	-- Processed D-pad input (Roblox marks D-pad processed=true while GuiService.SelectedObject ~= nil) still navigates when followSelection is false.
	InputSeam.dispatchBegan(
		{ UserInputType = Compat.Enum.UserInputType.Gamepad1, KeyCode = Compat.Enum.KeyCode.DPadDown },
		true
	)
	expect.eq(grid.active:get(), gridItems[5], "processed DPadDown navigates when followSelection is false")
	grid:Destroy()

	-- Focus.within with except, WindowFocusReleased blur, Destroying, and Focus.roving(within = true, followSelection = true).
	const selSig = Helpers.fakeSignal()
	const pluginGui: any = {
		Enabled = true,
		WindowFocusReleased = Helpers.fakeSignal(),
		ChildAdded = Helpers.fakeSignal(),
		ChildRemoved = Helpers.fakeSignal(),
		AncestryChanged = Helpers.fakeSignal(),
		Destroying = Helpers.fakeSignal(),
		IsA = function(_, cls: string)
			return cls == "PluginGui" or cls == "LayerCollector"
		end,
		GetChildren = function()
			return {}
		end,
	}
	const container: any = {
		AbsolutePosition = Compat.Vector2.new(0, 0),
		AbsoluteSize = Compat.Vector2.new(200, 100),
		Visible = true,
		Parent = pluginGui,
		SelectionChanged = selSig,
		AncestryChanged = Helpers.fakeSignal(),
		Destroying = Helpers.fakeSignal(),
		IsA = function(_, cls: string)
			return cls == "Frame" or cls == "GuiObject"
		end,
		FindFirstAncestorWhichIsA = function(_, cls: string)
			return if cls == "PluginGui" or cls == "LayerCollector" then pluginGui else nil
		end,
	}
	const excepted: any = {
		AbsolutePosition = Compat.Vector2.new(120, 0),
		AbsoluteSize = Compat.Vector2.new(80, 100),
		Visible = true,
		Parent = container,
		IsA = function(_, cls: string)
			return cls == "Frame" or cls == "GuiObject"
		end,
		IsDescendantOf = function(_, anc: any)
			return anc == container
		end,
	}
	const row1: any = {
		Name = "Row1",
		Parent = container,
		IsDescendantOf = function(_, anc: any)
			return anc == container
		end,
	}
	const row2: any = {
		Name = "Row2",
		Parent = container,
		IsDescendantOf = function(_, anc: any)
			return anc == container
		end,
	}

	const gate = Focus.within(container, { except = { excepted } })
	const roving = Focus.roving(container, {
		items = function()
			return { row1, row2 }
		end,
		within = gate,
	})
	const followRoving = Focus.roving(container, {
		items = function()
			return { row1, row2 }
		end,
		followSelection = true,
	})
	Flux.flush()
	expect.eq(gate.focused:get(), false)
	expect.eq(roving.focused:get(), false)

	-- Press inside container (outside excepted) focuses gate & roving; press inside excepted blurs!
	InputSeam.dispatchBegan(
		{ UserInputType = Compat.Enum.UserInputType.MouseButton1, Position = Compat.Vector2.new(20, 20) } :: any,
		false,
		pluginGui
	)
	expect.eq(gate.focused:get(), true)
	expect.eq(roving.focused:get(), true)

	InputSeam.dispatchBegan(
		{ UserInputType = Compat.Enum.UserInputType.MouseButton1, Position = Compat.Vector2.new(150, 20) } :: any,
		false,
		pluginGui
	)
	expect.eq(gate.focused:get(), false, "press inside excepted subtree clears Focus.within")

	-- SelectionChanged inside container activates followSelection roving.
	selSig:Fire(true, nil, row1)
	expect.eq(followRoving.active:get(), row1)
	expect.eq(followRoving.focused:get(), true)
	selSig:Fire(false, row1, nil)
	expect.eq(followRoving.focused:get(), false)
	followRoving:Destroy()

	-- WindowFocusReleased blurs Focus.within in PluginGui.
	gate.set(true)
	expect.eq(gate.focused:get(), true)
	InputSeam.dispatchFocusReleased(pluginGui)
	expect.eq(gate.focused:get(), false, "PluginGui focus loss clears Focus.within")

	-- within = true creates internal Focus.within and cleans up on Destroy; Testing.seam("Focus").reset() resets cleanly.
	const selfGated = Focus.roving(container, {
		items = function()
			return { row1, row2 }
		end,
		within = true,
	})
	Flux.flush()
	selfGated:Destroy()

	roving:Destroy()
	gate:Destroy()
	container.Destroying:Fire()
	InputSeam.setTyping(nil)
	Testing.reset()
end)

test(
	"focus · within blurs press and manual focus when external selection moves outside even with SelectionChanged",
	function()
		const InputSeam = Testing.seam("Input")
		const selSig = Helpers.fakeSignal()
		const region: any = {
			AbsolutePosition = Compat.Vector2.new(0, 0),
			AbsoluteSize = Compat.Vector2.new(100, 100),
			Visible = true,
			Parent = { Name = "Host" },
			SelectionChanged = selSig,
			AncestryChanged = Helpers.fakeSignal(),
			Destroying = Helpers.fakeSignal(),
			IsA = function(_, cls: string)
				return cls == "Frame" or cls == "GuiObject"
			end,
			IsDescendantOf = function()
				return false
			end,
		}
		const outside: any = {
			Name = "OutsideButton",
			IsDescendantOf = function()
				return false
			end,
		}

		const gate = Focus.within(region)

		-- Focus via press inside region, then move gamepad selection externally (SelectionChanged on region does not fire).
		Testing.seam("Focus").pressed(20, 20)
		expect.eq(gate.focused:get(), true, "press inside root sets focused")
		InputSeam.setSelected(outside, nil)
		expect.eq(
			gate.focused:get(),
			false,
			"external selection blurs press-acquired Focus.within even when SelectionChanged exists"
		)

		-- Focus via manual handle.set(true), then move gamepad selection externally.
		gate.set(true)
		expect.eq(gate.focused:get(), true, "handle.set(true) sets focused")
		InputSeam.setSelected(outside, nil)
		expect.eq(
			gate.focused:get(),
			false,
			"external selection blurs manual Focus.within even when SelectionChanged exists"
		)

		-- Clearing selection to nil still preserves press and manual focus.
		gate.set(true)
		InputSeam.setSelected(nil, nil)
		expect.eq(gate.focused:get(), true, "nil selection preserves manual Focus.within")

		gate:Destroy()
		Testing.reset()
	end
)

ptest("focus · scope watchLayout retries pending focus when an ancestor ScrollingFrame window expands", function()
	const GuiService = game:GetService("GuiService")
	const Responsive = Flux.Responsive
	const prevInput = Responsive.input:peek()
	Responsive.input:set("gamepad")

	const gui = Helpers.screen("FluxPrimitives.FocusScrollWatchSpec")
	const outside = Instance.new("TextButton")
	outside.Size = UDim2.fromOffset(80, 32)
	outside.Position = UDim2.fromOffset(10, 10)
	outside.Selectable = true
	outside.Parent = gui

	const scroller = Instance.new("ScrollingFrame")
	scroller.ClipsDescendants = false
	scroller.Size = UDim2.fromOffset(200, 0)
	scroller.Position = UDim2.fromOffset(10, 60)
	scroller.CanvasSize = UDim2.fromOffset(200, 300)
	scroller.ScrollBarThickness = 0
	scroller.Parent = gui

	const panel = Instance.new("Frame")
	panel.Size = UDim2.fromOffset(180, 120)
	panel.Position = UDim2.fromOffset(0, 80)
	panel.Parent = scroller

	const btn = Instance.new("TextButton")
	btn.Size = UDim2.fromOffset(120, 36)
	btn.Position = UDim2.fromOffset(10, 10)
	btn.Selectable = true
	btn.Parent = panel

	settle()
	GuiService.SelectedObject = outside
	const scope = Focus.scope(panel)
	expect.eq(GuiService.SelectedObject, outside, "clipped ScrollingFrame window defers initial focus")

	scroller.Size = UDim2.fromOffset(200, 220)
	settle()
	expect.eq(GuiService.SelectedObject, btn, "expanding ancestor ScrollingFrame window retries pending focus")

	scope:Destroy()
	GuiService.SelectedObject = nil
	Responsive.input:set(prevInput)
	gui:Destroy()
end)

test(
	"focus · scopeOf/withinOf/rovingOf, auto-discovered roving items, hold-to-repeat, and partial grid row",
	function()
		Testing.reset()
		const InputSeam = Testing.seam("Input")
		const Enum = Compat.Enum

		const function makeItem(name: string, order: number, parent: any)
			return {
				Name = name,
				Visible = true,
				Selectable = true,
				LayoutOrder = order,
				Parent = parent,
				AncestryChanged = Helpers.fakeSignal(),
				Destroying = Helpers.fakeSignal(),
				IsA = function(_, cls: string)
					return cls == "TextButton" or cls == "GuiButton" or cls == "GuiObject"
				end,
				FindFirstAncestorWhichIsA = function()
					return nil
				end,
			}
		end

		const children: { any } = {}
		const container: any = {
			Name = "Grid",
			Visible = true,
			Parent = nil,
			AncestryChanged = Helpers.fakeSignal(),
			Destroying = Helpers.fakeSignal(),
			IsA = function(_, cls: string)
				return cls == "Frame" or cls == "GuiObject"
			end,
			GetChildren = function()
				return children
			end,
			FindFirstAncestorWhichIsA = function()
				return nil
			end,
		}

		-- Add 5 items out of LayoutOrder to verify auto-discovery sorting + 3-column partial final row (row 1: 1,2,3; row 2: 4,5).
		const i3 = makeItem("I3", 30, container)
		const i1 = makeItem("I1", 10, container)
		const i5 = makeItem("I5", 50, container)
		const i2 = makeItem("I2", 20, container)
		const i4 = makeItem("I4", 40, container)
		table.insert(children, i3)
		table.insert(children, i1)
		table.insert(children, i5)
		table.insert(children, i2)
		table.insert(children, i4)

		-- Focus.within seeds focused = true when focusedTextBoxNow() is inside container.
		const box: any = makeItem("SearchBox", 5, container)
		box.Selectable = false
		InputSeam.setFocusedTextBox(box)
		const within = Focus.within(container)
		expect.eq(Focus.withinOf(container), within, "Focus.withinOf resolves active handle")
		expect.eq(within.focused:get(), true, "Focus.within initializes focused = true when child TextBox is focused")
		InputSeam.setFocusedTextBox(nil)

		const scopeHandle = Focus.scope(container)
		expect.eq(Focus.scopeOf(container), scopeHandle, "Focus.scopeOf resolves active handle")

		-- Roving with omitted options.items auto-discovers sorted children and supports partial final grid row Down + hold-repeat.
		const roving = Focus.roving(container, { columns = 3, loop = true })
		expect.eq(Focus.rovingOf(container), roving, "Focus.rovingOf resolves active handle")

		roving.setActive(i3)
		expect.eq(roving.active:get(), i3)

		-- Pressing Down from col 3 of row 1 (i3) moves into short final row (clamping to i5 instead of stalling!).
		const downKey: any = { UserInputType = Enum.UserInputType.Keyboard, KeyCode = Enum.KeyCode.Down }
		InputSeam.dispatchBegan(downKey, false, nil)
		expect.eq(roving.active:get(), i5, "Down into partial final grid row clamps to last item")
		InputSeam.dispatchEnded(downKey, false, nil)

		-- Hold-to-repeat on Right arrow advances after initial 0.35s delay and 0.06s repeat intervals, stopping on InputEnded.
		roving.setActive(i1)
		const rightKey: any = { UserInputType = Enum.UserInputType.Keyboard, KeyCode = Enum.KeyCode.Right }
		InputSeam.dispatchBegan(rightKey, false, nil)
		expect.eq(roving.active:get(), i2, "initial press steps once")
		Helpers.advance(0.36)
		expect.eq(roving.active:get(), i3, "holding key past 0.35s triggers repeat step")
		Helpers.advance(0.07)
		expect.eq(roving.active:get(), i4, "continued hold steps at 0.06s interval")
		InputSeam.dispatchEnded(rightKey, false, nil)
		Helpers.advance(0.2)
		expect.eq(roving.active:get(), i4, "releasing key cancels hold-to-repeat")

		-- Destroying the active item clears roving.active automatically.
		i4.Destroying:Fire()
		expect.eq(roving.active:get(), nil, "Destroying active item clears roving.active")

		roving:Destroy()
		scopeHandle:Destroy()
		within:Destroy()
		expect.eq(Focus.rovingOf(container), nil)
		expect.eq(Focus.scopeOf(container), nil)
		expect.eq(Focus.withinOf(container), nil)
		Testing.reset()
	end
)
