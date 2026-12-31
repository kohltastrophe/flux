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

const DismissableLayer = FluxPrimitives.DismissableLayer
const Hotkeys = FluxPrimitives.Hotkeys
const fakeSignal, fakeElement = Helpers.fakeSignal, Helpers.fakeElement

const function press(x, y, kind)
	return {
		UserInputType = kind or Compat.Enum.UserInputType.MouseButton1,
		Position = { X = x, Y = y },
	}
end

test(
	"dismissable layer · closes on outside press, topmost first, partitions by PluginGui, respects clipRect, and captures Flux.bindContext",
	function()
		const InputSeam = Testing.seam("Input")
		const Ctx = Flux.context("default")
		const dismissed = {}
		local seenCtx = ""
		const menu = fakeElement(100, 100, 200, 100)
		const anchor = fakeElement(100, 60, 80, 40)
		const layer = Ctx:provide("menuCtx", function()
			return DismissableLayer.new(menu, {
				onDismiss = function()
					table.insert(dismissed, "menu")
					seenCtx = Ctx:get()
				end,
				anchor = anchor,
			})
		end)
		expect.eq(DismissableLayer.of(menu), layer, "DismissableLayer.of resolves live layer")
		expect.eq(menu.Active, true, "blockPointer defaults to setting Active = true")
		expect.eq(DismissableLayer.depth(), 1)
		expect.eq(layer.active:get(), true)

		InputSeam.dispatchBegan(press(150, 150))
		expect.eq(dismissed, {}, "a press inside does nothing")
		InputSeam.dispatchBegan(press(120, 70))
		expect.eq(dismissed, {}, "nor one on options.anchor")
		InputSeam.dispatchBegan(press(500, 500, Compat.Enum.UserInputType.MouseMovement))
		expect.eq(dismissed, {}, "movement is not a press")
		InputSeam.dispatchBegan(press(500, 500))
		expect.eq(dismissed, { "menu" }, "an outside press dismisses")
		expect.eq(seenCtx, "menuCtx", "onDismiss runs inside captured Flux context")

		const submenu = fakeElement(300, 100, 200, 100)
		const sub = DismissableLayer.new(submenu, {
			onDismiss = function()
				table.insert(dismissed, "submenu")
			end,
		})
		expect.eq(DismissableLayer.depth(), 2)
		expect.eq(layer.active:get(), false, "the menu is no longer topmost")
		expect.eq(sub.active:get(), true)
		InputSeam.dispatchBegan(press(150, 150))
		expect.eq(dismissed, { "menu", "submenu" }, "a press on the menu is outside the submenu; only the top responds")
		sub.dismiss()
		expect.eq(dismissed, { "menu", "submenu", "submenu" })
		sub:Destroy()
		expect.eq(DismissableLayer.of(submenu), nil, "DismissableLayer.of clears on Destroy")
		expect.eq(DismissableLayer.depth(), 1)
		expect.eq(layer.active:get(), true, "the menu is topmost again")
		sub:Destroy()
		expect.eq(DismissableLayer.depth(), 1, "a second destroy is harmless")

		-- Clipped element: point inside raw AbsoluteSize but outside clipping ancestor counts as outside press!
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
		const clippedElem = fakeElement(0, 0, 200, 200)
		clippedElem.Visible = true
		clippedElem.AbsolutePosition = Compat.Vector2.new(0, 0)
		clippedElem.AbsoluteSize = Compat.Vector2.new(200, 200)
		clippedElem.Parent = clipParent
		clippedElem.IsA = function(_, cls: string)
			return cls == "Frame" or cls == "GuiObject"
		end
		local clipDismissed = 0
		const clipLayer = DismissableLayer.new(clippedElem, {
			onDismiss = function()
				clipDismissed += 1
			end,
		})
		InputSeam.dispatchBegan(press(25, 25))
		expect.eq(clipDismissed, 0, "press inside clipped intersection stays inside")
		InputSeam.dispatchBegan(press(120, 120))
		expect.eq(clipDismissed, 1, "press outside ancestor clipRect dismisses")
		clipLayer:Destroy()

		-- PluginGui stack partitioning isolates floating widget dismissal from the main screen stack.
		const fakeGui = {
			WindowFocusReleased = fakeSignal(),
			ChildAdded = fakeSignal(),
			ChildRemoved = fakeSignal(),
			AncestryChanged = fakeSignal(),
			Destroying = fakeSignal(),
			IsA = function(_, cls: string)
				return cls == "PluginGui" or cls == "LayerCollector"
			end,
			GetChildren = function()
				return {}
			end,
		} :: any
		const pluginElem = fakeElement(10, 10, 80, 80)
		pluginElem.FindFirstAncestorWhichIsA = function(_, cls: string)
			return if cls == "PluginGui" then fakeGui else nil
		end
		const pluginReasons = {}
		const pluginLayer = DismissableLayer.new(pluginElem, {
			onDismiss = function(reason)
				table.insert(pluginReasons, reason)
			end,
		})
		expect.eq(DismissableLayer.depth(), 1, "main stack depth stays 1")
		expect.eq(DismissableLayer.depth(fakeGui), 1, "PluginGui has its own stack")
		expect.eq(layer.active:get(), true, "main top stays active")
		expect.eq(pluginLayer.active:get(), true, "PluginGui top is independently active")
		InputSeam.dispatchBegan(press(300, 300), false, fakeGui)
		expect.eq(pluginReasons, { "outside" }, "PluginGui outside press dismisses only PluginGui top")
		InputSeam.dispatchBegan(
			{ UserInputType = Compat.Enum.UserInputType.Keyboard, KeyCode = Compat.Enum.KeyCode.Escape } :: any,
			false,
			fakeGui
		)
		expect.eq(pluginReasons, { "outside", "escape" }, "PluginGui Escape dismisses PluginGui top")
		InputSeam.dispatchFocusReleased(fakeGui)
		expect.eq(pluginReasons, { "outside", "escape", "outside" }, "PluginGui blur dismisses top outside")
		expect.eq(DismissableLayer.dismissTop(fakeGui), true)
		expect.eq(pluginReasons, { "outside", "escape", "outside", "escape" })
		pluginLayer:Destroy()
		expect.eq(DismissableLayer.depth(fakeGui), 0)

		const quiet = DismissableLayer.new(fakeElement(0, 0, 10, 10), {
			onDismiss = function()
				table.insert(dismissed, "quiet")
			end,
			outsidePress = false,
		})
		InputSeam.dispatchBegan(press(500, 500))
		expect.eq(dismissed, { "menu", "submenu", "submenu" }, "outsidePress = false ignores presses")
		quiet:Destroy()

		menu.Destroying:Fire()
		expect.eq(DismissableLayer.depth(), 0, "an element's destruction removes its layer")
		expect.eq(DismissableLayer.of(menu), nil)
	end
)

test("dismissable layer · reactive options, post-show hidden skipping, and Hotkeys Escape priority", function()
	Testing.reset()
	const InputSeam = Testing.seam("Input")
	InputSeam.setTyping(false)

	const modalEl = fakeElement(0, 0, 300, 200)
	const popoverEl = fakeElement(20, 20, 100, 80)
	const visChanged = fakeSignal()
	popoverEl.GetPropertyChangedSignal = function(_, prop: string)
		return if prop == "Visible" then visChanged else fakeSignal()
	end

	const outsideGate = Flux.signal(false)
	const escapeGate = Flux.signal(false :: boolean | "gamepad")
	const enabledGate = Flux.signal(true)
	const log: { string } = {}

	const modalLayer = DismissableLayer.new(modalEl, {
		onDismiss = function(r)
			table.insert(log, `modal:{r}`)
		end,
	})
	const popLayer = DismissableLayer.new(popoverEl, {
		outsidePress = outsideGate,
		escape = escapeGate,
		enabled = enabledGate,
		onDismiss = function(r)
			table.insert(log, `pop:{r}`)
		end,
	})
	Flux.flush()

	-- Reactive outsidePress=false and escape=false block dismissal on popover.
	InputSeam.dispatchBegan(press(500, 500), false, nil)
	InputSeam.dispatchBegan(
		{ UserInputType = Compat.Enum.UserInputType.Keyboard, KeyCode = Compat.Enum.KeyCode.Escape } :: any,
		false,
		nil
	)
	expect.eq(log, {}, "reactive outsidePress=false and escape=false block dismissal")

	escapeGate:set(true)
	outsideGate:set(true)
	Flux.flush()

	-- Hotkey on Escape with priority >= 1 yields DismissableLayer so the hotkey handles Escape first!
	local hotkeyHits = 0
	const hk = Hotkeys.bind("Escape", function()
		hotkeyHits += 1
	end, { priority = 1 })
	InputSeam.dispatchBegan(
		{ UserInputType = Compat.Enum.UserInputType.Keyboard, KeyCode = Compat.Enum.KeyCode.Escape } :: any,
		false,
		nil
	)
	Helpers.drain()
	expect.eq(hotkeyHits, 1, "Escape hotkey with priority >= 1 fires")
	expect.eq(log, {}, "DismissableLayer yields Escape to priority >= 1 hotkey")
	hk:Destroy()

	-- Once popover (which has already shown) becomes Visible = false, walking down the stack skips it so modal responds!
	popoverEl.Visible = false
	visChanged:Fire()
	expect.eq(popLayer.active:get(), false, "post-show hidden popover yields active status")
	expect.eq(modalLayer.active:get(), true, "underlying modal becomes active")
	InputSeam.dispatchBegan(press(500, 500), false, nil)
	expect.eq(log, { "modal:outside" }, "post-show hidden layer does not paralyze modal underneath")

	-- Re-showing popover makes it active again, and enabled = false disables it cleanly.
	popoverEl.Visible = true
	visChanged:Fire()
	expect.eq(popLayer.active:get(), true)
	enabledGate:set(false)
	Flux.flush()
	expect.eq(popLayer.active:get(), false)
	expect.eq(modalLayer.active:get(), true)

	popLayer:Destroy()
	modalLayer:Destroy()
	InputSeam.setTyping(nil)
	Testing.reset()
end)

test("dismissable layer · ButtonB + escape='gamepad' in headless PluginGui mock", function()
	Testing.reset()
	const InputSeam = Testing.seam("Input")
	const pg: any = {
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
	}
	const layerElem: any = {
		Visible = true,
		AbsolutePosition = Compat.Vector2.zero,
		AbsoluteSize = Compat.Vector2.new(100, 100),
		Parent = pg,
		AncestryChanged = Helpers.fakeSignal(),
		Destroying = Helpers.fakeSignal(),
		IsA = function(_, cls: string)
			return cls == "Frame" or cls == "GuiObject"
		end,
		FindFirstAncestorWhichIsA = function(_, cls: string)
			return if cls == "PluginGui" or cls == "LayerCollector" then pg else nil
		end,
		GetPropertyChangedSignal = function()
			return Helpers.fakeSignal()
		end,
		FindFirstChildWhichIsA = function()
			return nil
		end,
	}
	const reasons: { string } = {}
	const dLayer = DismissableLayer.new(layerElem, {
		escape = "gamepad",
		onDismiss = function(r)
			table.insert(reasons, r)
		end,
	})
	InputSeam.dispatchBegan(
		{
			UserInputType = Compat.Enum.UserInputType.Gamepad1,
			KeyCode = Compat.Enum.KeyCode.ButtonB,
		} :: any,
		false,
		pg
	)
	expect.eq(reasons, { "escape" }, "gamepad ButtonB dismisses PluginGui layer when escape='gamepad'")
	dLayer:Destroy()
	pg.Destroying:Fire()
	Testing.reset()
end)

test("dismissable layer · main stack Escape via Input.onInputBegan dismisses and deduplicates against CAS", function()
	Testing.reset()
	const InputSeam = Testing.seam("Input")
	const triggerAction = Testing.seam("DismissableLayer").triggerAction
	const reasons: { string } = {}
	const topElem = fakeElement(0, 0, 100, 100)
	const lowerElem = fakeElement(0, 0, 100, 100)
	const lower = DismissableLayer.new(lowerElem, {
		onDismiss = function(r)
			table.insert(reasons, `lower:{r}`)
		end,
	})
	const upper = DismissableLayer.new(topElem, {
		onDismiss = function(r)
			table.insert(reasons, `upper:{r}`)
		end,
	})
	const escInput: any = {
		UserInputType = Compat.Enum.UserInputType.Keyboard,
		KeyCode = Compat.Enum.KeyCode.Escape,
	}
	InputSeam.dispatchBegan(escInput, true, nil)
	expect.eq(reasons, { "upper:escape" }, "main stack Escape via InputBegan dismisses topmost layer")
	triggerAction("FluxPrimitives.dismiss", Enum.UserInputState.Begin, escInput)
	expect.eq(reasons, { "upper:escape" }, "deduplicates same InputObject between InputBegan and CAS")

	upper:Destroy()
	const escInput2: any = {
		UserInputType = Compat.Enum.UserInputType.Keyboard,
		KeyCode = Compat.Enum.KeyCode.Escape,
	}
	triggerAction("FluxPrimitives.dismiss", Enum.UserInputState.Begin, escInput2)
	InputSeam.dispatchBegan(escInput2, false, nil)
	expect.eq(reasons, { "upper:escape", "lower:escape" }, "CAS-first Escape deduplicates against InputBegan")

	lower:Destroy()
	Testing.reset()
end)

test("dismissable layer · catcher sits strictly above ZIndex=1 siblings and restores branch ZIndex", function()
	const simEnv = Helpers.sert.env.new({
		isClient = true,
		signalBehavior = "Immediate",
		datatypes = Compat,
	})
	const fluxCompat = require("@flux/Compat") :: any
	const prevInst = fluxCompat.Instance
	fluxCompat.Instance = simEnv.Instance

	const ok, err = pcall(function()
		const layer = simEnv.Instance.new("ScreenGui")
		layer.Parent = simEnv.LocalPlayer.PlayerGui
		const sibling = simEnv.Instance.new("Frame")
		sibling.Name = "SiblingOverlay"
		sibling.ZIndex = 1
		sibling.Parent = layer
		const branch = simEnv.Instance.new("Frame")
		branch.Name = "Drawer"
		branch.ZIndex = 1
		branch.Parent = layer

		const catcher, scope = Testing.seam("DismissableLayer").catch(branch, layer)
		expect.eq(catcher.Active, true, "DismissCatcher sets Active = true alongside InputSink.All")
		expect(
			catcher.ZIndex > sibling.ZIndex,
			`catcher ZIndex ({catcher.ZIndex}) sits above sibling ({sibling.ZIndex})`
		)
		expect(branch.ZIndex > catcher.ZIndex, `branch ZIndex ({branch.ZIndex}) sits above catcher ({catcher.ZIndex})`)

		scope:Destroy()
		expect.eq(branch.ZIndex, 1, "teardown restores bumped branch.ZIndex")

		sibling.ZIndex = 5
		branch.ZIndex = 1
		const catcher2, scope2 = Testing.seam("DismissableLayer").catch(branch, layer)
		expect.eq(branch.ZIndex, 7, "branch bumped above sibling (5) + catcher (6)")
		expect.eq(catcher2.ZIndex, 6, "catcher initially sits at branch.ZIndex - 1")

		branch.ZIndex = 2
		Flux.flush()
		expect.eq(catcher2.ZIndex, 1, "lowering branch.ZIndex keeps DismissCatcher.ZIndex == branch.ZIndex - 1")

		branch.ZIndex = 1
		Flux.flush()
		expect.eq(catcher2.ZIndex, 0, "lowering branch.ZIndex to 1 keeps DismissCatcher.ZIndex strictly below branch")

		scope2:Destroy()
		expect.eq(branch.ZIndex, 1, "teardown does not clobber externally lowered branch.ZIndex")
		layer:Destroy()
	end)

	fluxCompat.Instance = prevInst
	simEnv:shutdown()
	if not ok then
		error(err, 0)
	end
end)

ctest("dismissable layer · passes outside press through unless told to catch it", function()
	const gui = Helpers.screen("FluxPrimitives.CatchSpec")
	const root = Flux.new "Frame" { Name = "Root", ZIndex = 3, Size = UDim2.fromOffset(200, 200), Parent = gui }
	const element = Flux.new "Frame" { Size = UDim2.fromOffset(100, 100), Parent = root }
	const passing = DismissableLayer.new(element, { onDismiss = function() end })
	expect.eq(Helpers.catcher(gui), nil, "a menu's press reaches what is under it")
	passing:Destroy()
	const blocking = DismissableLayer.new(element, { onDismiss = function() end, passThrough = false })
	const catcher = Helpers.catcher(gui)
	expect(catcher ~= nil, "a dialog's catcher, across the layer")
	expect.eq(catcher.Active, true)
	expect.eq(catcher.InputSink, Enum.InputSink.All)
	expect.eq(catcher.BackgroundTransparency, 1, "unseen")
	expect.eq(catcher.Size, UDim2.fromScale(1, 1))
	expect.eq(catcher.ZIndex, 2, "just under the element's branch")
	root.ZIndex = 9
	Flux.flush()
	expect.eq(catcher.ZIndex, 8, "catcher ZIndex follows branch ZIndex reactively")
	blocking:Destroy()
	expect.eq(Helpers.catcher(gui), nil, "gone with the layer")
	gui:Destroy()
end)

test("dismissable layer · one Escape doesn't also dismiss a layer opened by the dismissed one", function()
	Testing.reset()
	const InputSeam = Testing.seam("Input")
	const triggerAction = Testing.seam("DismissableLayer").triggerAction
	const reasons: { string } = {}
	local second: any = nil
	local first: any = nil
	first = DismissableLayer.new(fakeElement(0, 0, 100, 100), {
		onDismiss = function()
			table.insert(reasons, "first")
			first:Destroy()
			second = DismissableLayer.new(fakeElement(0, 0, 100, 100), {
				onDismiss = function()
					table.insert(reasons, "second")
				end,
			})
		end,
	})
	const escape: any = {
		UserInputType = Compat.Enum.UserInputType.Keyboard,
		KeyCode = Compat.Enum.KeyCode.Escape,
	}
	InputSeam.dispatchBegan(escape, false, nil)
	triggerAction("FluxPrimitives.dismiss", Compat.Enum.UserInputState.Begin, escape)
	expect.eq(reasons, { "first" }, "the same press arriving the other way is already used")
	Helpers.advance(0)
	InputSeam.dispatchBegan(escape, false, nil)
	expect.eq(reasons, { "first", "second" })
	second:Destroy()
	Testing.reset()
end)

ctest("dismissable layer · one that opens hidden holds its place until it shows", function()
	Testing.reset()
	const InputSeam = Testing.seam("Input")
	const gui = Helpers.screen("FluxPrimitives.OpeningLayerSpec")
	const sheet = Flux.new "Frame" { Size = UDim2.fromOffset(100, 100), Parent = gui }
	const dialog = Flux.new "Frame" { Visible = false, Size = UDim2.fromOffset(200, 300), Parent = gui }
	const reasons: { string } = {}
	const lower = DismissableLayer.new(sheet, {
		onDismiss = function(reason)
			table.insert(reasons, `sheet:{reason}`)
		end,
	})
	const upper = DismissableLayer.new(dialog, {
		onDismiss = function(reason)
			table.insert(reasons, `dialog:{reason}`)
		end,
	})
	settle()
	const escape: any = { UserInputType = Enum.UserInputType.Keyboard, KeyCode = Enum.KeyCode.Escape }
	InputSeam.dispatchBegan(escape, false, nil)
	InputSeam.dispatchBegan(press(600, 400), false, nil)
	expect.eq(reasons, {}, "input meant for the dialog doesn't close the sheet under it")
	expect.eq({ lower.active:get(), upper.active:get() }, { false, true })
	expect.eq(DismissableLayer.dismissTop(), true)
	expect.eq(reasons, { "dialog:escape" })
	upper:Destroy()
	expect.eq(DismissableLayer.dismissTop(), true)
	expect.eq(reasons, { "dialog:escape", "sheet:escape" })
	lower:Destroy()
	gui:Destroy()
end)

ptest("dismissable layer · with focus moves selection in once it shows and gives it back", function()
	const GuiService = game:GetService("GuiService")
	const Responsive = Flux.Responsive
	const gui = Helpers.screen("FluxPrimitives.LayerFocusSpec")
	const opener = Flux.new "TextButton" { Name = "Navigation", Size = UDim2.fromOffset(40, 40), Parent = gui }
	const drawer = Flux.new "Frame" { Visible = false, Size = UDim2.fromOffset(200, 300), Parent = gui }
	const first = Flux.new "TextButton" { Name = "First", Size = UDim2.fromOffset(100, 30), Parent = drawer }
	settle()
	Responsive.input:set("gamepad")
	GuiService.SelectedObject = opener
	const layer = DismissableLayer.new(drawer, { onDismiss = function() end, focus = true })
	expect.eq(GuiService.SelectedObject, opener, "nothing hidden takes selection")
	drawer.Visible = true
	settle()
	expect.eq(GuiService.SelectedObject, first, "it moves in once the drawer shows")
	expect.eq(drawer.SelectionGroup, true, "and stays inside")
	layer:Destroy()
	expect.eq(GuiService.SelectedObject, opener, "and goes back to the button that opened it")
	gui:Destroy()
end)

ptest("dismissable layer · focus waits for ready and takes selection back after a gap", function()
	const GuiService = game:GetService("GuiService")
	const Responsive = Flux.Responsive
	const gui = Helpers.screen("FluxPrimitives.LayerReadySpec")
	const opener = Flux.new "TextButton" { Name = "Navigation", Size = UDim2.fromOffset(40, 40), Parent = gui }
	const ready = Flux.signal(false)
	const dialog = Flux.new "Frame" { Size = UDim2.fromOffset(200, 300), Parent = gui }
	const content = Flux.new "Frame" { Size = UDim2.fromScale(1, 1), Visible = ready, Parent = dialog }
	const first = Flux.new "TextButton" { Name = "First", Size = UDim2.fromOffset(100, 30), Parent = content }
	const header = Flux.new "TextButton" {
		Name = "Header",
		Position = UDim2.fromOffset(0, 260),
		Size = UDim2.fromOffset(100, 30),
		LayoutOrder = 1,
		Parent = dialog,
	}
	settle()
	Responsive.input:set("gamepad")
	GuiService.SelectedObject = opener
	const layer = DismissableLayer.new(dialog, { onDismiss = function() end, focus = { ready = ready } })
	settle()
	expect.eq(GuiService.SelectedObject, opener, "the dialog shows, but not its content: selection waits")
	ready:set(true)
	settle()
	expect.eq(GuiService.SelectedObject, first, "it moves in once the content shows")
	GuiService.SelectedObject = header
	ready:set(false)
	settle()
	ready:set(true)
	settle()
	expect.eq(GuiService.SelectedObject, header, "a selection still inside after a gap is left where it is")
	ready:set(false)
	settle()
	GuiService.SelectedObject = opener
	ready:set(true)
	settle()
	expect.eq(GuiService.SelectedObject, first, "one that left during the gap is taken back")
	layer:Destroy()
	expect.eq(GuiService.SelectedObject, opener, "and the button that opened it gets it back")
	gui:Destroy()
end)

ptest("dismissable layer · takes only gamepad B and leaves Escape to the game", function()
	const triggerAction = Testing.seam("DismissableLayer").triggerAction
	const gui = Helpers.screen("FluxPrimitives.DismissGamepadBSpec")
	local dismissed = 0
	const scope, layer = Flux.scope(function()
		const frame = Instance.new("Frame")
		frame.Parent = gui
		return DismissableLayer.new(frame, {
			onDismiss = function()
				dismissed += 1
			end,
			outsidePress = false,
			escape = "gamepad",
		})
	end)
	const escape = triggerAction("FluxPrimitives.dismiss", Enum.UserInputState.Begin, { KeyCode = Enum.KeyCode.Escape })
	expect.eq(escape, Enum.ContextActionResult.Pass, "Escape passes")
	expect.eq(dismissed, 0)
	const b = triggerAction("FluxPrimitives.dismiss", Enum.UserInputState.Begin, { KeyCode = Enum.KeyCode.ButtonB })
	expect.eq(b, Enum.ContextActionResult.Sink, "B is taken")
	expect.eq(dismissed, 1, "and dismisses")
	layer:Destroy()
	scope:Destroy()
	gui:Destroy()
end)

ctest("dismissable layer · works under non-PlayerGui LayerCollectors without PluginGui.InputBegan", function()
	const hostFolder = Instance.new("Folder")
	hostFolder.Name = "LayerCollectorHost"
	const surfaceGui = Instance.new("SurfaceGui")
	surfaceGui.Name = "NonPlayerLayer"
	surfaceGui.Parent = hostFolder
	hostFolder.Parent = game:GetService("Workspace")

	const holder = Instance.new("Frame")
	holder.Name = "Branch"
	holder.ZIndex = 4
	holder.Size = UDim2.fromOffset(300, 200)
	holder.Parent = surfaceGui

	const dismissed = {}
	const scope, built = Flux.scope(function()
		const element = Flux.new("Frame")({
			Name = "Panel",
			Size = UDim2.fromOffset(120, 80),
		})
		const layer = DismissableLayer.new(element, {
			onDismiss = function(reason)
				table.insert(dismissed, reason)
			end,
			passThrough = false,
		})
		return { element = element, layer = layer }
	end)

	expect.eq(Helpers.catcher(surfaceGui), nil, "no catcher while unparented")
	built.element.Parent = holder
	settle()
	const catcher = Helpers.catcher(surfaceGui)
	expect(catcher ~= nil, "AncestryChanged into non-PlayerGui LayerCollector mounts DismissCatcher")
	expect.eq(catcher.Parent, surfaceGui)
	expect.eq(catcher.InputSink, Enum.InputSink.All)
	expect.eq(catcher.ZIndex, 3, "placed just under holder branch in LayerCollector")

	expect.eq(DismissableLayer.dismissTop(), true)
	expect.eq(dismissed, { "escape" })

	built.layer:Destroy()
	expect.eq(Helpers.catcher(surfaceGui), nil, "catcher removed on destroy")
	scope:Destroy()
	hostFolder:Destroy()
end)

ctest("dismissable layer · WindowFocusReleased ignores invisible PluginGui layers", function()
	Testing.reset()
	const InputSeam = Testing.seam("Input")
	const enabledChanged, visibleChanged = Helpers.fakeSignal(), Helpers.fakeSignal()
	const pg: any = {
		Enabled = true,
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
		GetPropertyChangedSignal = function()
			return enabledChanged
		end,
	}
	const layerElem: any = {
		Visible = false,
		AbsolutePosition = Compat.Vector2.zero,
		AbsoluteSize = Compat.Vector2.new(100, 100),
		Parent = pg,
		AncestryChanged = Helpers.fakeSignal(),
		Destroying = Helpers.fakeSignal(),
		IsA = function(_, cls: string)
			return cls == "Frame" or cls == "GuiObject"
		end,
		IsDescendantOf = function(_, ancestor: any)
			return ancestor == game or ancestor == pg
		end,
		FindFirstAncestorWhichIsA = function(_, cls: string)
			return if cls == "PluginGui" or cls == "LayerCollector" then pg else nil
		end,
		GetPropertyChangedSignal = function()
			return visibleChanged
		end,
		FindFirstChildWhichIsA = function()
			return nil
		end,
	}
	const reasons: { string } = {}
	const dLayer = DismissableLayer.new(layerElem, {
		onDismiss = function(r)
			table.insert(reasons, r)
		end,
	})

	InputSeam.dispatchFocusReleased(pg)
	expect.eq(reasons, {}, "invisible PluginGui layer does not dismiss on WindowFocusReleased")

	layerElem.Visible = true
	visibleChanged:Fire()
	pg.Enabled = false
	enabledChanged:Fire()
	InputSeam.dispatchFocusReleased(pg)
	expect.eq(reasons, {}, "disabled PluginGui host does not dismiss on WindowFocusReleased")

	pg.Enabled = true
	enabledChanged:Fire()
	InputSeam.dispatchFocusReleased(pg)
	expect.eq(reasons, { "outside" }, "visible PluginGui layer dismisses on WindowFocusReleased")

	dLayer:Destroy()
	pg.Destroying:Fire()
	Testing.reset()
end)

test(
	"dismissable layer · reused gamepad ButtonB InputObject deduplicates same frame then dismisses next layer",
	function()
		Testing.reset()
		const InputSeam = Testing.seam("Input")
		const LayerSeam = Testing.seam("DismissableLayer")
		const dismissed: { string } = {}
		const dialogElem = fakeElement(0, 0, 300, 200)
		const menuElem = fakeElement(20, 20, 120, 120)

		local menuLayer: any = nil
		local dialogLayer: any = nil
		dialogLayer = DismissableLayer.new(dialogElem, {
			onDismiss = function(reason)
				table.insert(dismissed, `dialog:{reason}`)
				dialogLayer:Destroy()
			end,
		})
		menuLayer = DismissableLayer.new(menuElem, {
			onDismiss = function(reason)
				table.insert(dismissed, `menu:{reason}`)
				menuLayer:Destroy()
			end,
		})

		const buttonB: any = {
			UserInputType = Compat.Enum.UserInputType.Gamepad1,
			KeyCode = Compat.Enum.KeyCode.ButtonB,
			Position = { X = 0, Y = 0 },
		}

		LayerSeam.triggerAction("FluxPrimitivesDismissableLayer", Compat.Enum.UserInputState.Begin, buttonB)
		InputSeam.dispatchBegan(buttonB, false, nil)
		expect.eq(dismissed, { "menu:escape" }, "same-frame CAS + UIS InputBegan deduplicates to topmost layer")

		Helpers.advance(0)
		InputSeam.dispatchBegan(buttonB, false, nil)
		expect.eq(
			dismissed,
			{ "menu:escape", "dialog:escape" },
			"reused ButtonB InputObject dismisses second layer after defer"
		)

		Helpers.advance(0)
		const stayElem = fakeElement(0, 0, 100, 100)
		const stayLayer = DismissableLayer.new(stayElem, {
			onDismiss = function()
				table.insert(dismissed, "stay")
			end,
		})
		InputSeam.dispatchBegan(buttonB, false, nil)
		stayLayer:Destroy()
		Helpers.advance(0)
		expect.eq(dismissed, { "menu:escape", "dialog:escape", "stay" })

		Testing.reset()
	end
)
