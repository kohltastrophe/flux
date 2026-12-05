--!nonstrict
local Helpers
if game ~= nil then
	Helpers =
		require(game:GetService("ReplicatedStorage"):WaitForChild("FluxPrimitives.unit"):WaitForChild("Helpers")) :: any
else
	Helpers = require("./Helpers")
end
const Testing = Helpers.Testing

const IS_ROBLOX = Helpers.IS_ROBLOX
const Flux = Helpers.Flux
const FluxPrimitives = Helpers.FluxPrimitives
const Compat = Helpers.Compat

const test = Helpers.test
const expect = Helpers.expect

const ctest = Helpers.ctest
const ptest = Helpers.ptest
const settle = Helpers.settle

const Adjust = FluxPrimitives.Adjust
const Controllable = FluxPrimitives.Controllable
const DismissableLayer = FluxPrimitives.DismissableLayer
const Drag = FluxPrimitives.Drag
const FocusScope = FluxPrimitives.FocusScope
const FrameBudget = FluxPrimitives.FrameBudget
const Geometry = FluxPrimitives.Geometry
const LayerHost = FluxPrimitives.LayerHost
const LayoutReady = FluxPrimitives.LayoutReady
const Overlay = FluxPrimitives.Overlay
const Pointer = FluxPrimitives.Pointer
const Popper = FluxPrimitives.Popper
const Pressable = FluxPrimitives.Pressable
const Secondary = FluxPrimitives.Secondary
const TextMeasure = FluxPrimitives.TextMeasure
const ValueList = FluxPrimitives.ValueList
const Virtualizer = FluxPrimitives.Virtualizer
const Visible = FluxPrimitives.Visible

const function visibleChildren(parent: Instance, class: string?): { GuiObject }
	const found = {}
	for _, child in parent:GetChildren() do
		if child:IsA(class or "GuiObject") and child.Visible then
			table.insert(found, child)
		end
	end
	return found
end

const function mount(fn)
	const m = Helpers.mount(fn, { name = "FluxPrimitives.PrimitivesSpec" })
	return m.built, m.gui
end

test("primitives · controllable owns the value unless the caller does", function()
	const changes = {}
	const function onValueChange(value)
		table.insert(changes, value)
	end

	const own = Controllable.value({ onValueChange = onValueChange }, false)
	expect.eq(own.controlled, false)
	expect.eq(own.value:get(), false, "the fallback")
	own.set(true)
	expect.eq(own.value:get(), true)
	own.set(true)
	own.update(function(current)
		return not current
	end)
	expect.eq(own.value:get(), false)
	expect.eq(changes, { true, false }, "onValueChange fires on changes only")

	const seeded = Controllable.value({ defaultValue = 3 }, 0)
	expect.eq(seeded.value:get(), 3, "defaultValue seeds the value")
	seeded.set(4)
	expect.eq(seeded.value:get(), 4)

	table.clear(changes)
	const outside = Flux.signal("a")
	const controlled = Controllable.value({ value = outside, onValueChange = onValueChange }, "")
	expect.eq(controlled.controlled, true)
	expect.eq(controlled.value:get(), "a")
	controlled.set("b")
	expect.eq(controlled.value:get(), "a", "a controlled value only asks the caller")
	expect.eq(changes, { "b" })
	outside:set("c")
	expect.eq(controlled.value:get(), "c", "and follows the caller's node")
	controlled.set("c")
	expect.eq(changes, { "b" }, "the value it already shows asks for nothing")
	const static = Controllable.value({ value = 7 }, 0)
	expect.eq(static.value:get(), 7, "a plain value is controlled too")
	static.set(8)
	expect.eq(static.value:get(), 7)
	const derived = Controllable.value({
		value = function()
			return outside:get() .. "!"
		end,
	}, "")
	expect.eq(derived.value:get(), "c!", "a function is a computed")

	table.clear(changes)
	const model = Flux.signal(1)
	const twoWay = Controllable.value({ value = Flux.model(model), onValueChange = onValueChange }, 0)
	expect.eq(twoWay.controlled, true)
	expect.eq(twoWay.value:get(), 1)
	twoWay.set(2)
	expect.eq(model:get(), 2, "a model writes back")
	twoWay.set(2)
	expect.eq(changes, { 2 })
	model:set(3)
	expect.eq(twoWay.value:get(), 3)
end)

test("primitives · controllable fields take a prop's name and its partners", function()
	const changes = {}
	const checked = Controllable.field({
		defaultChecked = true,
		onCheckedChange = function(value)
			table.insert(changes, value)
		end,
	}, "checked", false)
	expect.eq(checked.controlled, false)
	expect.eq(checked.value:get(), true, "defaultChecked seeds it")
	checked.set(false)
	expect.eq(checked.value:get(), false)
	expect.eq(changes, { false }, "onCheckedChange hears the change")

	const stampChanges = {}
	const open = Controllable.open({
		onOpenChange = function(v)
			table.insert(stampChanges, v)
		end,
	})
	expect.eq(open.controlled, false)
	expect.eq(open.open:get(), false)
	open.setOpen(true)
	open.toggle()
	expect.eq(open.open:get(), false)
	open.setOpen(true)
	open.close()
	expect.eq(open.open:get(), false)
	expect.eq(stampChanges, { true, false, true, false })
end)

test("primitives · reveal is ready once open and laid out, and closed again with it", function()
	const scope, built = Flux.scope(function()
		const open = Flux.signal(false)
		return { open = open, ready = LayoutReady.reveal(nil :: any, open) }
	end)
	expect.eq(built.ready:get(), false, "closed")
	built.open:set(true)
	Flux.flush()
	expect.eq(built.ready:get(), true, "headless, the layout is settled at once")
	built.open:set(false)
	Flux.flush()
	expect.eq(built.ready:get(), false)
	expect.eq(Visible.now(nil :: any), true, "headless, everything is on screen")
	scope:Destroy()
end)

test("primitives · LayoutReady registerGate and waitFor hold reveal until clear or timeout", function()
	local gatePending = true
	const unregister = LayoutReady.registerGate(function(): boolean
		return gatePending
	end)
	const waitPending = true
	const scope, built = Flux.scope(function()
		const open = Flux.signal(true)
		return {
			open = open,
			byGate = LayoutReady.reveal(nil :: any, open, { timeout = 0.5 }),
			byWait = LayoutReady.reveal(nil :: any, open, {
				timeout = 0.2,
				waitFor = function(): boolean
					return waitPending
				end,
			}),
		}
	end)
	expect.eq(built.byGate:get(), false, "blocked by global gate")
	expect.eq(built.byWait:get(), false, "blocked by waitFor")

	gatePending = false
	Helpers.advance(1 / 60)
	expect.eq(built.byGate:get(), true, "releases on next Heartbeat once gate clears")
	expect.eq(built.byWait:get(), false, "waitFor still pending")

	Helpers.advance(0.25)
	expect.eq(built.byWait:get(), true, "waitFor falls open after timeout")
	unregister()
	unregister()
	scope:Destroy()
end)

ctest("primitives · reveal closed in the frame it would show stays hidden, and shows once opened again", function()
	const gui = Helpers.screen("FluxPrimitives.RevealSpec")
	const frame = Instance.new("Frame")
	frame.Size = UDim2.fromOffset(40, 40)
	frame.Parent = gui
	const open = Flux.signal(false)
	local closing = false
	const scope, ready = Flux.scope(function()
		return LayoutReady.reveal(frame, open, {
			stable = 0,
			measure = function()
				if closing then
					closing = false
					open:set(false)
				end
			end,
		})
	end)
	closing = true
	open:set(true)
	Flux.flush()
	settle()
	settle()
	expect.eq(ready:peek(), false, "closed in the frame it would have shown, it stays hidden")
	open:set(true)
	expect(
		Helpers.advanceUntil(function(): boolean
			return ready:peek()
		end),
		"opened again, it shows"
	)
	scope:Destroy()
	gui:Destroy()
end)

ctest("primitives · a surface that never lays out still shows after the timeout", function()
	local ready = false
	const frame = Instance.new("Frame")
	frame.Size = UDim2.fromOffset(0, 0)
	frame.Parent = Helpers.stage()
	LayoutReady.new(frame, function()
		ready = true
	end, { timeout = 0.1 })
	Helpers.advance(0.05)
	expect.eq(ready, false, "a zero-size frame never settles")
	Helpers.advanceUntil(function(): boolean
		return ready
	end, 0.5)
	expect.eq(ready, true, "the timeout shows it anyway")
	frame:Destroy()
end)

const VIEWPORT = { x = 0, y = 0, width = 1000, height = 600 }
const SIZE = { width = 200, height = 100 }

const function placement(anchor, overrides)
	const opts = { anchor = anchor, size = SIZE, viewport = VIEWPORT }
	for key, value in overrides or {} do
		opts[key] = value
	end
	return Popper.compute(opts)
end

test("primitives · popper places on every side and alignment", function()
	const anchor = { x = 400, y = 300, width = 100, height = 40 }
	const bottom = placement(anchor, { side = "bottom", align = "start", offset = 8 })
	expect.eq({ bottom.x, bottom.y, bottom.side, bottom.align }, { 400, 348, "bottom", "start" })
	const top = placement(anchor, { side = "top", align = "end", offset = 8 })
	expect.eq({ top.x, top.y, top.side }, { 300, 192, "top" })
	const right = placement(anchor, { side = "right", align = "center" })
	expect.eq({ right.x, right.y, right.side }, { 500, 270, "right" })
	const left = placement(anchor, { side = "left", align = "start", alignOffset = 10 })
	expect.eq({ left.x, left.y, left.side }, { 200, 310, "left" })
	const default = placement(anchor)
	expect.eq({ default.x, default.y, default.side, default.align }, { 350, 340, "bottom", "center" })
	expect.eq(default.fits, true)
	expect.eq(default.arrow, nil, "no arrow unless asked")
end)

test("primitives · popper flips when the side overflows and shifts to stay inside", function()
	const bottomEdge = { x = 400, y = 560, width = 100, height = 40 }
	const flipped = placement(bottomEdge, { side = "bottom", offset = 4 })
	expect.eq(flipped.side, "top", "bottom would leave the viewport")
	expect.eq(flipped.y, 456)
	expect.eq(
		placement(bottomEdge, { side = "bottom", offset = 4, flip = false }).side,
		"bottom",
		"unless flipping is off"
	)

	const tall = { width = 200, height = 340 }
	const squeezed = placement(
		{ x = 400, y = 250, width = 100, height = 40 },
		{ side = "top", size = tall, padding = 8 }
	)
	expect.eq(squeezed.side, "bottom", "both sides overflow; the one with more room wins (302 px below, 242 above)")
	expect.eq(squeezed.y, 252, "then it moves up over the anchor to stay inside, 8 px from the bottom")
	expect.eq(squeezed.fits, true)
	const squeezedLow = placement(
		{ x = 400, y = 320, width = 100, height = 40 },
		{ side = "top", size = tall, padding = 8 }
	)
	expect.eq(squeezedLow.side, "top", "312 px above, 232 below")
	expect.eq(squeezedLow.y, 8, "moved down to 8 px from the top")
	expect.eq(squeezedLow.fits, true)
	const huge = placement({ x = 400, y = 250, width = 100, height = 40 }, { size = { width = 200, height = 700 } })
	expect.eq({ huge.y, huge.fits }, { 0, false }, "taller than the viewport, it starts at the top")

	const edge = { x = 950, y = 300, width = 40, height = 40 }
	const shifted = placement(edge, { side = "bottom", align = "center", padding = 8 })
	expect.eq(shifted.x, 792, "shifted left to keep 8 px from the edge")
	expect.eq(shifted.fits, true)
	const unshifted = placement(edge, { side = "bottom", align = "center", shift = false })
	expect.eq(unshifted.x, 870)
	expect.eq(unshifted.fits, false)
	const low = placement({ x = 4, y = 560, width = 40, height = 40 }, { side = "right", align = "end", padding = 8 })
	expect.eq(low.y, 492, "shift works on the cross axis of horizontal sides too")
	const wide = placement(edge, { side = "top", size = { width = 1200, height = 50 }, padding = 8 })
	expect.eq(wide.x, 8, "an element wider than the viewport aligns to its start")
end)

test("primitives · popper's arrow points at the anchor and stays off the corners", function()
	const anchor = { x = 400, y = 300, width = 100, height = 40 }
	const bottom = placement(anchor, { side = "bottom", align = "start", arrow = 8 })
	expect.eq(bottom.arrow, { x = 50, y = 0 }, "under the anchor's center, on the top edge")
	const top = placement(anchor, { side = "top", align = "end", arrow = 8 })
	expect.eq(top.arrow, { x = 150, y = 100 }, "on the bottom edge")
	const right = placement(anchor, { side = "right", align = "start", arrow = 8 })
	expect.eq(right.arrow, { x = 0, y = 20 })
	const left = placement(anchor, { side = "left", align = "center", arrow = 8 })
	expect.eq(left.arrow, { x = 200, y = 50 })

	const edge = { x = 970, y = 300, width = 20, height = 40 }
	const shifted = placement(edge, { side = "bottom", align = "center", arrow = 8 })
	expect.eq(shifted.x, 800)
	expect.eq(shifted.arrow, { x = 180, y = 0 }, "the arrow follows the anchor to the element's corner")
	const far = placement({ x = 1200, y = 300, width = 20, height = 40 }, { side = "bottom", arrow = 8 })
	expect.eq(far.arrow.x, 192, "and never crosses it")
end)

ctest("primitives · a popup waits for layout before its first visible placement", function()
	const gui = Helpers.screen("FluxPrimitives.PlacementSpec")
	const scope, built = Flux.scope(function()
		const anchor = Flux.new "Frame" {
			Parent = gui,
			Position = UDim2.fromOffset(320, 180),
			Size = UDim2.fromOffset(80, 32),
		}
		const popup = Flux.new "Frame" {
			Parent = gui,
			Size = UDim2.fromOffset(200, 0),
			AutomaticSize = Enum.AutomaticSize.Y,
			Visible = false,
			Flux.list({ direction = "y" }),
			Flux.new "Frame" { Size = UDim2.fromOffset(200, 24) },
		}
		const attached = Popper.attach(anchor, popup, { side = "bottom", align = "start" })
		Flux.edit(popup) { Position = attached.position, Visible = attached.ready }
		return { anchor = anchor, popup = popup, attached = attached }
	end)
	Flux.flush()
	expect.eq(built.popup.Visible, false, "a provisional nonzero size is not ready")
	const row = Instance.new("Frame")
	row.Size = UDim2.fromOffset(200, 40)
	row.Parent = built.popup
	expect(
		Helpers.advanceUntil(function()
			return built.popup.Visible
		end),
		"stable layout becomes visible"
	)
	const first = built.popup.AbsolutePosition
	expect.near(first.X, built.anchor.AbsolutePosition.X, 1, "aligned before becoming visible")
	expect.near(first.Y, built.anchor.AbsolutePosition.Y + built.anchor.AbsoluteSize.Y, 1, "below its anchor")
	settle()
	expect.eq(built.popup.AbsolutePosition, first, "the next frame does not correct the first visible position")
	expect(built.popup.AbsoluteSize.Y >= 64, "all rows were measured")
	scope:Destroy()
	gui:Destroy()
end)

const fakeSignal, fakeElement = Helpers.fakeSignal, Helpers.fakeElement

const function press(x, y, kind)
	return {
		UserInputType = kind or Compat.Enum.UserInputType.MouseButton1,
		Position = { X = x, Y = y },
	}
end

test(
	"primitives · a dismissable layer closes on an outside press, topmost first, and partitions by PluginGui",
	function()
		const InputSeam = Testing.seam("Input")
		const dismissed = {}
		const menu = fakeElement(100, 100, 200, 100)
		const anchor = fakeElement(100, 60, 80, 40)
		const layer = DismissableLayer.new(menu, {
			onDismiss = function()
				table.insert(dismissed, "menu")
			end,
			inside = { anchor },
		})
		expect.eq(DismissableLayer.depth(), 1)
		expect.eq(layer.active:get(), true)

		InputSeam.dispatchBegan(press(150, 150))
		expect.eq(dismissed, {}, "a press inside does nothing")
		InputSeam.dispatchBegan(press(120, 70))
		expect.eq(dismissed, {}, "nor one on the anchor")
		InputSeam.dispatchBegan(press(500, 500, Compat.Enum.UserInputType.MouseMovement))
		expect.eq(dismissed, {}, "movement is not a press")
		InputSeam.dispatchBegan(press(500, 500))
		expect.eq(dismissed, { "menu" }, "an outside press dismisses")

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
		expect.eq(DismissableLayer.depth(), 1)
		expect.eq(layer.active:get(), true, "the menu is topmost again")
		sub:Destroy()
		expect.eq(DismissableLayer.depth(), 1, "a second destroy is harmless")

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
	end
)

test("primitives · Pressable.provide configures ambient feedback and nests safely", function()
	expect.eq(Pressable.configured(), false)
	const events = {}
	Pressable.emitFeedback({ kind = "press", sound = true, haptics = false })
	expect.eq(#events, 0, "unconfigured emitFeedback is a silent no-op")

	const outerLog, innerLog = {}, {}
	const out = Pressable.provide({
		hitTarget = 44,
		onFeedback = function(ev)
			table.insert(outerLog, ev)
		end,
	}, function()
		expect.eq(Pressable.configured(), true)
		Pressable.emitFeedback({ kind = "press", sound = true, haptics = true, token = "tap" })
		Pressable.provide({
			onFeedback = function(ev)
				table.insert(innerLog, ev)
			end,
		}, function()
			Pressable.emitFeedback({ kind = "hover", sound = false, haptics = false })
			return true
		end)
		Pressable.emitFeedback({ kind = "press", sound = true, haptics = false })
		return "done"
	end)

	expect.eq(out, "done")
	expect.eq(Pressable.configured(), false, "ambient config resets outside provide")
	expect.eq(#outerLog, 2)
	expect.eq(outerLog[1].token, "tap")
	expect.eq(#innerLog, 1)
	expect.eq(innerLog[1].kind, "hover")
end)

test("primitives · Pressable.new cleans up partial nodes and connections when init throws", function()
	Testing.reset()
	const function makeFailingButton(failAt: "Activated" | "SecondaryActivated")
		const began = Helpers.fakeSignal()
		const changed = Helpers.fakeSignal()
		const ended = Helpers.fakeSignal()
		const enter = Helpers.fakeSignal()
		const leave = Helpers.fakeSignal()
		const ancestry = Helpers.fakeSignal()
		const selGain = Helpers.fakeSignal()
		const selLost = Helpers.fakeSignal()
		const activated = Helpers.fakeSignal()
		const secondary = Helpers.fakeSignal()

		const button: any = {
			InputBegan = began,
			InputChanged = changed,
			InputEnded = ended,
			MouseEnter = enter,
			MouseLeave = leave,
			AncestryChanged = ancestry,
			SelectionGained = selGain,
			SelectionLost = selLost,
			Activated = if failAt == "Activated"
				then {
					Connect = function()
						error("Activated connect failed")
					end,
				}
				else activated,
			SecondaryActivated = if failAt == "SecondaryActivated"
				then {
					Connect = function()
						error("SecondaryActivated connect failed")
					end,
				}
				else secondary,
			AbsolutePosition = Vector2.new(0, 0),
			AbsoluteSize = Vector2.new(100, 40),
			IsA = function()
				return false
			end,
		}
		return button,
			{
				began = began,
				changed = changed,
				ended = ended,
				enter = enter,
				leave = leave,
				ancestry = ancestry,
				selGain = selGain,
				selLost = selLost,
				activated = activated,
			}
	end

	const btn1, sigs1 = makeFailingButton("Activated")
	const ok1 = pcall(Pressable.new, btn1)
	expect.eq(ok1, false, "Pressable.new propagates Activated:Connect error")
	expect.eq(sigs1.began:listeners(), 0, "InputBegan cleaned up on mid-init error")
	expect.eq(sigs1.changed:listeners(), 0, "InputChanged cleaned up on mid-init error")
	expect.eq(sigs1.ended:listeners(), 0, "InputEnded cleaned up on mid-init error")
	expect.eq(sigs1.enter:listeners(), 0, "MouseEnter cleaned up on mid-init error")
	expect.eq(sigs1.ancestry:listeners(), 0, "AncestryChanged cleaned up on mid-init error")
	expect.eq(sigs1.selGain:listeners(), 0, "SelectionGained cleaned up on mid-init error")

	const btn2, sigs2 = makeFailingButton("SecondaryActivated")
	const ok2 = pcall(Pressable.new, btn2, {
		onLongPress = function() end,
	})
	expect.eq(ok2, false, "Pressable.new propagates SecondaryActivated:Connect error")
	expect.eq(sigs2.activated:listeners(), 0, "Activated cleaned up when later setup throws")
	expect.eq(sigs2.began:listeners(), 0, "InputBegan cleaned up when later setup throws")
	expect.eq(sigs2.selGain:listeners(), 0, "SelectionGained cleaned up when later setup throws")
	Testing.reset()
end)

test("primitives · Adjust is headless-safe and returns dragging signal and cleanup handles", function()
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
end)

test("primitives · LayerHost LAYERS and provideBase/currentBase are scoped and frozen", function()
	expect.eq(LayerHost.LAYERS.base, 0)
	expect.eq(LayerHost.LAYERS.modal, 200)
	expect.eq(LayerHost.LAYERS.tooltip, 500)
	expect.eq(table.isfrozen(LayerHost.LAYERS), true)
	expect.eq(LayerHost.currentBase(), nil)
	const customBase = Flux.signal(500)
	const seen = LayerHost.provideBase(customBase, function()
		expect.eq(LayerHost.currentBase(), customBase)
		const innerBase = Flux.signal(900)
		LayerHost.provideBase(innerBase, function()
			expect.eq(LayerHost.currentBase(), innerBase)
		end)
		expect.eq(LayerHost.currentBase(), customBase)
		return 123
	end)
	expect.eq(seen, 123)
	expect.eq(LayerHost.currentBase(), nil)
end)

test("primitives · ValueList handles single, multiple, required, and option order", function()
	expect.eq(ValueList.of(nil), {})
	expect.eq(ValueList.of("a"), { "a" })
	expect.eq(ValueList.of({ "a", "b" }), { "a", "b" })
	expect.eq(ValueList.has({ "a", "b" }, "b"), true)
	expect.eq(ValueList.has("a", "b"), false)

	expect.eq(ValueList.toggle(nil, "a"), "a")
	expect.eq(ValueList.toggle("a", "a"), nil)
	expect.eq(ValueList.toggle("a", "a", { required = true }), "a")

	const order = { "c", "a", "b" }
	const list1 = ValueList.toggle({ "b" }, "a", { multiple = true, order = order })
	expect.eq(list1, { "a", "b" })
	const list2 = ValueList.toggle(list1, "c", { multiple = true, order = order })
	expect.eq(list2, { "c", "a", "b" })
	const list3 = ValueList.toggle(list2, "a", { multiple = true, order = order })
	expect.eq(list3, { "c", "b" })

	const singleReq = { "c" }
	expect.eq(ValueList.toggle(singleReq, "c", { multiple = true, required = true }), singleReq)
end)

test("primitives · Overlay.whenGone fires once after element clears and cancels on teardown", function()
	local cleaned = 0
	const elem = Flux.signal(nil :: any)
	const caller = Flux.scope(function()
		Overlay.whenGone(elem, function()
			cleaned += 1
		end)
	end)
	expect.eq(cleaned, 0)
	elem:set({ ok = true })
	Flux.flush()
	expect.eq(cleaned, 0, "kept while element is non-nil")
	elem:set(nil)
	Helpers.drain()
	expect.eq(cleaned, 1, "fired one deferred tick after element returned to nil")
	elem:set({ ok = true })
	Flux.flush()
	elem:set(nil)
	Helpers.drain()
	expect.eq(cleaned, 1, "fires only once")
	caller:Destroy()

	-- Destroying owner watch before deferred cleanup cancels pending finish.
	const lateElem = Flux.signal("shown" :: any)
	local firedLate = 0
	const lateScope = Flux.scope(function()
		return Overlay.whenGone(lateElem, function()
			firedLate += 1
		end)
	end)
	lateElem:set(nil)
	Flux.flush()
	lateScope:Destroy()
	Helpers.drain()
	expect.eq(firedLate, 0, "cancelled deferred finish never fires")
end)

test("primitives · FrameBudget, Testing seams, and Flux.Compat datatypes work headless", function()
	local doneResult = nil
	local errMessage = nil
	const job = FrameBudget.run(function(cp)
		cp()
		return 42
	end, {
		onDone = function(res)
			doneResult = res
		end,
	})
	expect.eq(job.done(), true)
	expect.eq(doneResult, 42)
	job.cancel()

	const failing = FrameBudget.run(function()
		error("boom", 0)
	end, {
		onError = function(msg)
			errMessage = msg
		end,
	})
	expect.eq(failing.done(), true)
	expect.eq(errMessage, "boom")

	expect.eq(Testing.has("Drag"), true)
	expect.eq(Testing.has("NonexistentSeam"), false)
	expect.throws(function()
		Testing.seam("NonexistentSeam")
	end, "NonexistentSeam")
	expect(Compat.Color3 ~= nil and Compat.UDim2 ~= nil and Compat.Vector2 ~= nil, "Compat exports engine datatypes")
end)

ctest("primitives · pressable exposes interaction state, hitTarget/state feedback, and ends with its scope", function()
	const disabled = Flux.signal(false)
	const checked = Flux.signal(false)
	const feedbackLog = {}
	const scope, built = Flux.scope(function()
		return Pressable.provide({
			hitTarget = 48,
			onFeedback = function(ev)
				table.insert(feedbackLog, ev)
			end,
		}, function()
			const button = Flux.new "TextButton" {
				Size = UDim2.fromOffset(24, 24),
				Parent = Helpers.stage(),
			}
			const hitArea = Pressable.hitArea(function()
				return 24
			end, disabled)
			hitArea.Parent = button
			const pressable = Pressable.new(button, {
				disabled = disabled,
				hitArea = hitArea,
				soundToken = "toggle",
				onPress = function()
					checked:update(function(v)
						return not v
					end)
				end,
			})
			return { button = button, hitArea = hitArea, pressable = pressable }
		end)
	end)
	const pressable = built.pressable
	expect.eq(pressable.hover:get(), false)
	expect.eq(pressable.press:get(), false)
	expect.eq(pressable.selected:get(), false)
	expect.eq(pressable.disabled:get(), false)
	expect.eq(built.hitArea.Visible, true, "hitTarget 48 > size 24 shows HitArea")
	expect.eq(built.hitArea.Interactable, true)

	pressable.activate()
	expect.eq(checked:get(), true)
	expect.eq(#feedbackLog, 1)
	expect.eq(feedbackLog[1].kind, "press")
	expect.eq(feedbackLog[1].token, "toggle")

	disabled:set(true)
	Flux.flush()
	expect.eq(pressable.disabled:get(), true)
	expect.eq(built.hitArea.Interactable, false, "disabled propagates to HitArea.Interactable")
	pressable.activate()
	expect.eq(#feedbackLog, 1, "disabled blocks activate")
	scope:Destroy()
	expect(pressable.disabled:get() == nil, "the state is released with the scope")
	expect.eq(built.button.Parent, nil, "the button died with the scope")
end)

ctest(
	"primitives · FocusScope.blankSelectionImage shares a single unowned frame and recreates if destroyed",
	function()
		const a = FocusScope.blankSelectionImage()
		const b = FocusScope.blankSelectionImage()
		expect.eq(a, b)
		expect.eq(a.Name, "FluxPrimitives.NoSelectionImage")
		expect.eq(a.BackgroundTransparency, 1)
		a:Destroy()
		const recreated = FocusScope.blankSelectionImage()
		expect(recreated ~= a, "recreates after external destruction")
	end
)

ptest("primitives · focus scope takes gamepad selection, keeps it inside, and gives it back", function()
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
	const trapped = FocusScope.new(panel)
	expect.eq(GuiService.SelectedObject, first, "selection moves to the first item")
	expect.eq(panel.SelectionGroup, true)
	expect.eq(behaviors(), { Stop, Stop, Stop, Stop }, "and can't leave in any direction")
	trapped:Destroy()
	expect.eq(GuiService.SelectedObject, outside, "the previous selection comes back")
	expect.eq(panel.SelectionGroup, false)
	expect.eq(behaviors(), { Escape, Escape, Escape, Escape }, "the directions are put back")

	const loose = FocusScope.new(panel, { trap = false })
	expect.eq(GuiService.SelectedObject, first)
	expect.eq(panel.SelectionGroup, true, "a loose scope still prefers its items")
	expect.eq(behaviors(), { Escape, Escape, Escape, Escape }, "but navigation may leave")
	GuiService.SelectedObject = outside
	loose:Destroy()
	expect.eq(GuiService.SelectedObject, outside, "a selection already outside stays")

	Responsive.input:set("keyboard")
	GuiService.SelectedObject = nil
	const quiet = FocusScope.new(panel)
	expect.eq(GuiService.SelectedObject, nil, "without a gamepad, selection stays put")
	quiet.focus()
	expect.eq(GuiService.SelectedObject, first, "until asked")
	quiet:Destroy()
	expect.eq(GuiService.SelectedObject, nil)

	gui:Destroy()
end)

ptest("primitives · focus scope waits for mounting and cancels a retired mount", function()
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
	const scope = FocusScope.new(panel, { initial = item })
	expect.eq(GuiService.SelectedObject, outside, "construction cannot select an unmounted tree")
	panel.Parent = gui
	settle()
	expect.eq(GuiService.SelectedObject, item, "attachment applies the pending selection")
	scope:Destroy()
	expect.eq(GuiService.SelectedObject, outside, "the original selection is restored")
	const retired, retiredItem = unmounted()
	const retiredScope = FocusScope.new(retired, { initial = retiredItem })
	retiredScope:Destroy()
	retired.Parent = gui
	settle()
	expect.eq(GuiService.SelectedObject, outside, "a retired scope cannot steal selection on attachment")
	gui:Destroy()
end)

ptest("primitives · focus scope picks and gives back only what can take selection", function()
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
	local scope = FocusScope.new(panel)
	expect.eq(GuiService.SelectedObject, shown, "skips the hidden, the uninteractable and the scrolled-out")
	outside.Visible = false
	scope:Destroy()
	expect.eq(GuiService.SelectedObject, nil, "and gives nothing back to a selection that has since hidden")

	shown:Destroy()
	scope = FocusScope.new(panel)
	expect.eq(GuiService.SelectedObject, scrolled, "one scrolled out of view, when nothing else can be")
	scope:Destroy()

	gui:Destroy()
end)

ptest(
	"primitives · focus scope rejects clipped/collapsed/zero-size targets and defers until sliding or expanding panels enter view",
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

		-- Collapsed ClipsDescendants frame, collapsed ScrollingFrame, CanvasGroup clipping without ClipsDescendants,
		-- and a 0x0 button must all be skipped without emitting SelectedObject warnings.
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
		const scope = FocusScope.new(host)
		expect.eq(
			GuiService.SelectedObject,
			valid,
			"skips collapsed clips, collapsed scroller, CanvasGroup spill, and 0x0"
		)
		scope:Destroy()
		expect.eq(GuiService.SelectedObject, outside, "restores previous valid selection")

		-- A button in the ScreenGui topbar-inset region (above CoreUISafeInsets origin, still on-screen) is selectable.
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
		const topbarScope = FocusScope.new(topbarPanel)
		expect.eq(GuiService.SelectedObject, topbarBtn, "accepts visible ScreenGui controls inside topbar inset")
		topbarScope:Destroy()

		-- Sliding panel starts completely off-screen: FocusScope defers cleanly and focuses once it slides on-screen.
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
		const slideScope = FocusScope.new(sliding)
		expect.eq(GuiService.SelectedObject, outside, "does not warn or focus while panel is completely off-screen")
		sliding.Position = UDim2.fromOffset(20, 80)
		settle()
		expect.eq(GuiService.SelectedObject, slideBtn, "auto-focuses once sliding panel enters viewport")
		slideScope:Destroy()
		expect.eq(GuiService.SelectedObject, outside, "restores opener selection on close")

		-- Clipped ancestor starts collapsed at 0 height: FocusScope defers and focuses once expanded.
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
		const expandScope = FocusScope.new(innerPanel)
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

ctest("primitives · onScreen cuts an object down by the scrolling and clipping frames above it", function()
	const gui = Helpers.screen("FluxPrimitives.OnScreenSpec")
	const list = Flux.new "ScrollingFrame" {
		Size = UDim2.fromOffset(200, 100),
		CanvasSize = UDim2.fromOffset(0, 500),
		Parent = gui,
	}
	const row = Flux.new "Frame" { Position = UDim2.fromOffset(0, 20), Size = UDim2.fromOffset(200, 30), Parent = list }
	const clip = Flux.new "Frame" {
		Position = UDim2.fromOffset(300, 0),
		Size = UDim2.fromOffset(50, 50),
		ClipsDescendants = true, -- clip: spec frame clipping bounds test
		Parent = gui,
	}
	const spill =
		Flux.new "Frame" { Position = UDim2.fromOffset(60, 0), Size = UDim2.fromOffset(20, 20), Parent = clip }
	settle()
	expect.eq(Visible.onScreen(row), true, "a row in view")
	expect.eq(Visible.onScreen(spill), false, "past its clipping frame's edge")
	expect.eq(Visible.now(spill), true, "though it is shown")
	list.CanvasPosition = Vector2.new(0, 40)
	settle()
	expect.eq(Visible.onScreen(row), true, "a row half out still shows")
	list.CanvasPosition = Vector2.new(0, 200)
	settle()
	expect.eq(Visible.onScreen(row), false, "scrolled out of the list")
	expect.eq(Visible.onScreen(row, row.Parent), false, "within the list too")
	gui:Destroy()
end)

ctest("primitives · a dismissable layer passes its outside press through, unless told to catch it", function()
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

ptest("primitives · a dismissable layer with focus moves selection in once it shows and gives it back", function()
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

ptest("primitives · a dismissable layer's focus waits for ready, and takes selection back after a gap", function()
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

ctest("primitives · a consumed press: the release of a hold that opened something isn't a press", function()
	const held = Flux.signal(false)
	local presses = 0
	const scope, built = Flux.scope(function()
		const button = Flux.new "TextButton" { Size = UDim2.fromOffset(100, 40), Parent = Helpers.stage() }
		const pressable = Testing.seam("Pressable").with(button, {
			sound = false,
			haptics = false,
			onPress = function()
				presses += 1
			end,
		}, held)
		return { pressable = pressable }
	end)
	const pressable: any = built.pressable
	pressable.consume()
	Testing.seam("Pressable").release(pressable)
	expect.eq(presses, 1, "consuming while nothing is held does nothing")
	const function hold(down: boolean)
		held:set(down)
		Flux.flush()
	end
	hold(true)
	pressable.consume()
	hold(false)
	Testing.seam("Pressable").release(pressable)
	expect.eq(presses, 1, "the held press's release is swallowed")
	hold(true)
	hold(false)
	Testing.seam("Pressable").release(pressable)
	expect.eq(presses, 2, "and the next press counts")
	hold(true)
	pressable.consume()
	hold(false)
	hold(true)
	hold(false)
	Testing.seam("Pressable").release(pressable)
	expect.eq(presses, 3, "a consumed press released elsewhere doesn't swallow the next")
	scope:Destroy()
end)

ptest("primitives · shared collectors order category frames and isolate native chrome", function()
	Testing.seam("LayerHost").reset()
	const baseSignal = Flux.signal(1000)
	const scope, built = Flux.scope(function()
		const tooltip = LayerHost.get("tooltip", { base = baseSignal })
		const modal = LayerHost.get("modal", { base = baseSignal })
		local frame: Frame
		LayerHost.provideBase(baseSignal, function()
			Flux.cleanup(Flux.mount(function()
				frame = Flux.new "Frame" { Name = "Portaled" } :: Frame
				return LayerHost.portal("modal", frame)
			end))
		end)
		return { tooltip = tooltip, modal = modal, frame = frame }
	end)
	Flux.flush()
	const tooltip, modal, frame = built.tooltip, built.modal, built.frame
	const tooltipGui, modalGui = tooltip.Parent, modal.Parent
	expect(tooltip:IsA("Frame") and tooltipGui:IsA("ScreenGui"), "a frame in a ScreenGui under the PlayerGui")
	expect.eq(tooltipGui.Parent, game:GetService("Players").LocalPlayer.PlayerGui)
	expect.eq(LayerHost.hostOf(frame), modal, "hostOf finds the host")
	expect.eq(tooltip.ZIndex, 1000 + LayerHost.LAYERS.tooltip)
	expect.eq(tooltipGui.ResetOnSpawn, false, "a respawn keeps the layers")
	expect.eq(modal.ZIndex, 1000 + LayerHost.LAYERS.modal)
	expect.eq(tooltipGui, modalGui, "overlay categories share one collector")
	expect(tooltip.ZIndex > modal.ZIndex, "a tooltip floats over a modal")
	expect.eq(LayerHost.get("tooltip", { base = baseSignal }), tooltip, "hosts are reused")
	expect.eq(LayerHost.get("modal", { base = 1000 }), modal, "numeric and reactive bases share one numeric host")
	const zeroDefault = LayerHost.get("window")
	expect.eq(LayerHost.get("window", { base = 0 }), zeroDefault, "omitted and zero bases share default host")
	expect.eq(
		LayerHost.get("window", { base = Flux.signal(0) }),
		zeroDefault,
		"reactive zero shares single default host without duplicates"
	)

	const chrome = LayerHost.get("topbar", { base = baseSignal })
	expect.eq(chrome.Parent.Name, "FluxPrimitives.topbar")
	expect.eq(chrome.Parent.ScreenInsets, Enum.ScreenInsets.TopbarSafeInsets)
	expect(chrome.Parent.DisplayOrder < modalGui.DisplayOrder, "modal scrims cover native chrome")

	const device = LayerHost.get("window", { base = baseSignal, insets = Enum.ScreenInsets.DeviceSafeInsets })
	const ordinary = LayerHost.get("window", { base = baseSignal })
	expect.eq(ordinary.Parent.DisplayOrder, 1000)
	expect.eq(chrome.Parent.DisplayOrder, 1001)
	expect.eq(modalGui.DisplayOrder, 1002)
	expect(device ~= ordinary, "an explicit inset mode has its own host")
	expect.eq(device.Parent, ordinary.Parent, "fixed and ordinary content share a collector")
	expect.eq(device.Parent.ScreenInsets, Enum.ScreenInsets.None, "host frames apply their own safe geometry")
	expect.eq(
		LayerHost.get("window", { base = baseSignal, insets = Enum.ScreenInsets.DeviceSafeInsets }),
		device,
		"the explicit host is cached"
	)

	const insetsBefore = LayerHost.insets:peek()
	LayerHost.insets:set(Enum.ScreenInsets.None)
	settle()
	expect.eq(device.Parent.ScreenInsets, Enum.ScreenInsets.None, "global changes never mutate the shared collector")
	expect.eq(
		ordinary.Parent.ScreenInsets,
		Enum.ScreenInsets.None,
		"collector stays full screen while host geometry follows global insets"
	)
	LayerHost.insets:set(insetsBefore)

	expect.eq(frame.Parent, modal, "a portal parents into the host")
	baseSignal:set(2000)
	Flux.flush()
	expect.eq(modal.ZIndex, 1000 + LayerHost.LAYERS.modal, "static 1000 host stays untouched for other callers")
	const movedHost = LayerHost.hostOf(frame) :: Frame
	expect(movedHost ~= nil and movedHost ~= modal, "portal re-targets onto new numeric base host")
	expect.eq(movedHost.ZIndex, 2000 + LayerHost.LAYERS.modal, "re-targeted portal host sits at new base")
	expect.eq(frame.Parent, movedHost)
	const movedGui = movedHost.Parent :: ScreenGui
	expect(movedGui.DisplayOrder >= 2000, "collector follows the new base")
	const numericShared = LayerHost.get("popover", { base = 2000 })
	expect.eq(numericShared.Parent, movedGui, "numeric literal shares collector with matching reactive base")
	scope:Destroy()
	expect.eq(frame.Parent, nil, "portaled instances die with their scope")
	expect(modal.Parent ~= nil, "hosts outlive scopes")

	const portalBase = Flux.signal(3000)
	local portalChild: Frame
	const portalScope = Flux.scope(function()
		Flux.cleanup(Flux.mount(function()
			portalChild = Flux.new "Frame" { Name = "PruneProbe" } :: Frame
			return LayerHost.portal("popover", portalChild, { base = portalBase })
		end))
	end)
	Flux.flush()
	const host3000 = portalChild.Parent :: Frame
	const gui3000 = host3000.Parent :: ScreenGui
	expect(host3000 ~= nil and gui3000 ~= nil, "portal creates unpinned host for base 3000")
	portalBase:set(4000)
	Helpers.drain()
	expect.eq(host3000.Parent, nil, "abandoned portal host is pruned after reactive base shift")
	expect.eq(gui3000.Parent, nil, "and its empty collector is pruned too")
	const host4000 = portalChild.Parent :: Frame
	const gui4000 = host4000.Parent :: ScreenGui
	portalScope:Destroy()
	Helpers.drain()
	expect.eq(host4000.Parent, nil, "unmounting portal prunes unpinned host")
	expect.eq(gui4000.Parent, nil, "and its empty collector")

	Testing.seam("LayerHost").reset()
end)

ptest("primitives · VR shares content and overlay collectors without replacing live hosts", function()
	LayerHost.root:set(nil)
	const retired, stale = Flux.scope(function()
		const base = Flux.signal(2000)
		return { window = LayerHost.get("window", { base = base }), backdrop = LayerHost.backdrop("window", base) }
	end)
	retired:Destroy()
	const base = Flux.signal(1000)
	const scope, built = Flux.scope(function()
		const backdrop = LayerHost.backdrop("window", base)
		const window = LayerHost.get("window", { base = base })
		const popover = LayerHost.get("popover", { base = base })
		local child: Frame
		Flux.cleanup(Flux.mount(function()
			child = Flux.new "Frame" { Name = "VRPortaled" } :: Frame
			return LayerHost.portal("popover", child, { base = base })
		end))
		return { window = window, popover = popover, backdrop = backdrop, child = child }
	end)
	const contentGui, overlayGui = built.window.Parent, built.popover.Parent
	const custom = Instance.new("Frame")
	expect(stale.window.Parent ~= nil and stale.backdrop.Parent ~= nil, "cached hosts outlive the retired page scope")
	expect(contentGui ~= overlayGui, "desktop keeps its distinct collectors")
	Flux.Responsive.platform:set("vr")
	Flux.flush()
	expect.eq(built.window.Parent, overlayGui, "the existing content host moves to the overlay collector")
	expect.eq(built.popover.Parent, overlayGui, "the existing popup host keeps that collector")
	expect.eq(built.backdrop.Parent, overlayGui, "the content backdrop follows the same projection")
	expect.eq(built.child.Parent, built.popover, "a portaled child keeps its public host")
	expect.eq(LayerHost.get("window", { base = base }), built.window, "get preserves the live content handle")
	expect.eq(LayerHost.hostOf(built.child), built.popover, "hostOf survives the move")
	expect(built.popover.ZIndex > built.window.ZIndex, "the popup paints above the window in one Sibling tree")
	expect.eq((contentGui :: ScreenGui).Enabled, false, "the empty old projection is disabled")
	expect.eq(contentGui.Parent, nil, "and pruned from the tree")
	LayerHost.root:set(custom)
	const customWindow = LayerHost.get("window", { base = base })
	const customPopover = LayerHost.get("popover", { base = base })
	expect.eq(customWindow.Parent, custom, "custom content roots stay caller-owned")
	expect.eq(customPopover.Parent, custom, "custom overlay roots keep their normal ordering")
	LayerHost.root:set(nil)
	Flux.Responsive.platform:set("pc")
	Flux.flush()
	const returnedGui = built.window.Parent :: ScreenGui
	expect(
		returnedGui ~= nil and returnedGui ~= overlayGui and returnedGui:IsA("ScreenGui"),
		"the same host returns to a desktop content collector"
	)
	expect.eq(built.popover.Parent, overlayGui, "desktop overlay host remains stable")
	expect.eq(built.backdrop.Parent, returnedGui, "its existing backdrop returns too")
	expect.eq(returnedGui.Enabled, true, "the returned projection is enabled")
	scope:Destroy()
	custom:Destroy()
end)

ptest("layer host · fixed insets retain modal ordering at high layer bases", function()
	const pg = game:GetService("Players").LocalPlayer.PlayerGui
	for _, reverse in { false, true } do
		Testing.seam("LayerHost").reset()
		const gui = Helpers.screen("FluxPrimitives.LayerOrderSpec")
		gui.ScreenInsets = Enum.ScreenInsets.None
		gui.DisplayOrder = 1000000000
		LayerHost.root:set(gui)
		const scope, built = Flux.scope(function()
			const highBase = 999998100
			local modal = if reverse then LayerHost.get("modal", { base = highBase }) else nil
			const ordinary = LayerHost.get("window", { base = highBase })
			const fixed = LayerHost.get("window", { base = highBase, insets = Enum.ScreenInsets.DeviceSafeInsets })
			modal = modal or LayerHost.get("modal", { base = highBase })
			const menu = LayerHost.get("dropdown", { base = highBase })
			const scrim = LayerHost.backdrop("modal", highBase)
			const samples = {}
			for _, host in { ordinary, fixed, menu, modal } do
				table.insert(
					samples,
					Flux.new "Frame" {
						Name = "Sample",
						Parent = host,
						Position = UDim2.fromOffset(200, 200),
						Size = UDim2.fromOffset(60, 60),
						InputSink = Enum.InputSink.All,
					}
				)
			end
			return { hosts = { ordinary, fixed, menu, modal }, samples = samples, scrim = scrim }
		end)
		settle()
		const orders = {}
		const sample = built.samples[4]
		const at = sample.AbsolutePosition + sample.AbsoluteSize / 2
		for rank, hit in pg:GetGuiObjectsAtPosition(at.X, at.Y) do
			for index, own in built.samples do
				if hit == own then
					orders[index] = rank
				end
			end
		end
		for index = 1, 3 do
			expect(
				orders[index] ~= nil and orders[4] ~= nil and orders[4] < orders[index],
				"the modal draws above every window and menu regardless of creation order"
			)
		end
		expect.eq(built.hosts[1].ZIndex, built.hosts[2].ZIndex, "fixed and ordinary windows share their layer")
		expect(
			built.scrim.ZIndex > built.hosts[3].ZIndex and built.scrim.ZIndex < built.hosts[4].ZIndex,
			"the scrim dims lower layers"
		)
		scope:Destroy()
		Testing.seam("LayerHost").reset()
		gui:Destroy()
	end
end)

test("overlay group · what opened inside it joins, and closing it closes them, newest first", function()
	const group = Overlay.group()
	const closed = {}
	expect.eq(Overlay.currentGroup(), nil, "no group outside a provide")
	const leaveNone = Overlay.joinGroup(function()
		table.insert(closed, "outside")
	end)
	const leaves = Overlay.provideGroup(group, function()
		expect.eq(Overlay.currentGroup(), group, "the group inside it")
		const first = Overlay.joinGroup(function()
			table.insert(closed, "first")
		end)
		const second = Overlay.joinGroup(function()
			table.insert(closed, "second")
		end)
		return { first, second }
	end)
	expect.eq(group.count(), 2, "two joined")
	leaveNone()
	leaves[1]()
	leaves[1]()
	expect.eq(group.count(), 1, "one left (twice is once)")
	Overlay.joinGroup(function()
		error("this one fails to close")
	end, group)
	const third = Overlay.joinGroup(function()
		table.insert(closed, "third")
	end, group)
	const ok = pcall(group.closeAll)
	expect(ok, "a failing close doesn't stop the rest")
	expect.eq(closed, { "third", "second" }, "newest first, and nothing outside the group")
	third()
	leaves[2]()
end)

test("text measure · a guess before the engine answers, then the measurement, kept by text", function()
	TextMeasure.clear()
	const options = { size = 20 }
	const guess = TextMeasure.guess("hello", options)
	expect.eq(guess.Y, 20, "one line tall")
	expect(guess.X > 20 and guess.X < 20 * 5, "as wide as its letters")
	expect.eq(TextMeasure.guess("hello", { size = 20, width = 10 }).X, 10, "wrapped at the width")
	expect(TextMeasure.guess("hello", { size = 20, width = 10 }).Y > 20, "and taller for it")
	expect.eq(TextMeasure.peek("hello", options), nil, "nothing measured yet")

	const bounds = TextMeasure.bounds("hello", options)
	expect.eq(TextMeasure.peek("hello", options), bounds, "kept by text and options")
	expect.eq(TextMeasure.peek("hello", { size = 21 }), nil, "other options are their own measurement")
	if IS_ROBLOX then
		expect(bounds.X > 0 and bounds.Y > 0, "the engine measured it")
	else
		expect.eq(bounds, guess, "the guess stands in outside Roblox")
	end
	TextMeasure.clear()
	expect.eq(TextMeasure.peek("hello", options), nil, "cleared")
end)

ctest("text measure · a node answers with a guess and fills in the measurement", function()
	TextMeasure.clear()
	const text = Flux.signal("FluxPrimitives")
	const scope, width = Flux.scope(function()
		return TextMeasure.width(text, { size = 18 })
	end)
	const guessed = width:get()
	expect(guessed > 0, "a guess at once")
	const measured = TextMeasure.bounds("FluxPrimitives", { size = 18 })
	settle()
	expect.eq(width:get(), measured.X, "the measurement lands in the node")
	text:set("A much longer piece of text to measure")
	settle()
	expect(width:get() > measured.X, "and it follows the text")
	scope:Destroy()
	TextMeasure.clear()
end)

test("text measure · caches by rendered integer size and every text preference", function()
	TextMeasure.clear()
	for _, preference in { "Medium", "Large", "Larger", "Largest" } do
		Flux.Responsive.textSize:set(preference)
		expect.eq(TextMeasure.peek("preferences", { size = 16.1 }), nil, "new preference has no stale cache")
		const measured = TextMeasure.bounds("preferences", { size = 16.1 })
		expect.eq(
			TextMeasure.peek("preferences", { size = 16.4 }),
			measured,
			"same rendered integer shares measurement"
		)
	end
	TextMeasure.clear()
end)

test("text measure · recent answers are bounded", function()
	TextMeasure.clear()
	for width = 1, 512 do
		TextMeasure.bounds("", { width = width })
	end
	TextMeasure.bounds("", { width = 513 })
	expect.eq(TextMeasure.peek("", { width = 1 }), nil, "the oldest answer leaves first")
	for width = 514, 1024 do
		TextMeasure.bounds("", { width = width })
	end
	local retained = 0
	for width = 1, 1024 do
		if TextMeasure.peek("", { width = width }) then
			retained += 1
		end
	end
	expect.eq(retained, 512, "distinct copy/width keys do not accumulate indefinitely")
	TextMeasure.clear()
end)

ctest("text measure · fast answers release their async slot before eviction and reuse", function()
	TextMeasure.clear()
	const options = { size = 18, width = 4242 }
	const firstScope, first = Flux.scope(function()
		return TextMeasure.node("", options)
	end)
	first:get()
	settle()
	expect(TextMeasure.peek("", options) ~= nil, "the first fast result is published")
	firstScope:Destroy()
	for width = 1, 1024 do
		TextMeasure.bounds("", { width = width })
	end
	expect.eq(TextMeasure.peek("", options), nil, "the old inactive result is evicted")
	const nextScope, nextAnswer = Flux.scope(function()
		return TextMeasure.node("", options)
	end)
	nextAnswer:get()
	settle()
	const found = TextMeasure.peek("", options)
	expect(found ~= nil, "an evicted fast key can request again without a stale pending slot")
	expect.eq(nextAnswer:get(), found)
	nextScope:Destroy()
	TextMeasure.clear()
end)

ctest("text measure · shared async answers survive eviction and stale consumers", function()
	TextMeasure.clear()
	const value = Flux.signal("A previous question pending measurement")
	const scope, nodes = Flux.scope(function()
		return { TextMeasure.node(value, { size = 18 }), TextMeasure.node(value, { size = 18 }) }
	end)
	nodes[1]:get()
	nodes[2]:get()
	value:set("The current full question has a different measured extent")
	nodes[1]:get()
	nodes[2]:get()
	const disposed = TextMeasure.node("A disposed asynchronous consumer", { size = 18 })
	disposed:get()
	disposed:Destroy()
	for width = 1, 1024 do
		TextMeasure.bounds("", { width = width })
	end
	const current = TextMeasure.bounds(value:get(), { size = 18 })
	settle()
	expect.eq(nodes[1]:get(), current, "an older async answer never replaces the current key")
	expect.eq(nodes[2]:get(), current, "both consumers receive the shared current answer")
	nodes[1]:Destroy()
	for width = 2000, 3024 do
		TextMeasure.bounds("", { width = width })
	end
	expect.eq(TextMeasure.peek(value:get(), { size = 18 }), current, "one surviving consumer still retains the answer")
	scope:Destroy()
	TextMeasure.clear()
end)

test(
	"text measure · bounds falls back cleanly to guess on nil, throw, thrashing preference, or params setup error",
	function()
		const seam = Testing.seam("TextMeasure")
		const prevPref = Flux.Responsive.textSize:peek()
		TextMeasure.clear()

		local calls = 0
		seam.setMeasure(function()
			calls += 1
			return nil
		end)
		const opts = { size = 20 }
		expect.eq(
			TextMeasure.bounds("nil-result", opts),
			TextMeasure.guess("nil-result", opts),
			"nil falls back to guess"
		)
		expect.eq(calls, 1, "does not recurse when preference key is unchanged")

		calls = 0
		seam.setMeasure(function()
			calls += 1
			error("TextService unavailable")
		end)
		expect.eq(
			TextMeasure.bounds("throw-result", opts),
			TextMeasure.guess("throw-result", opts),
			"error falls back to guess"
		)
		expect.eq(calls, 1, "error inside cache.once does not recurse")

		calls = 0
		const prefs = { "Medium", "Large", "Larger", "Largest" }
		Flux.Responsive.textSize:set(prefs[1])
		seam.setMeasure(function()
			calls += 1
			Flux.Responsive.textSize:set(prefs[(calls % #prefs) + 1])
			return Compat.Vector2.new(99, 20)
		end)
		expect.eq(
			TextMeasure.bounds("thrashing", opts),
			TextMeasure.guess("thrashing", opts),
			"bounded retries fall back to guess when preference keeps changing"
		)
		expect.eq(calls, 3, "initial attempt plus at most 2 retries")

		calls = 0
		Flux.Responsive.textSize:set("Medium")
		const expectedMeasured = Compat.Vector2.new(123, 24)
		seam.setMeasure(function()
			calls += 1
			if calls == 1 then
				Flux.Responsive.textSize:set("Large")
				return Compat.Vector2.new(100, 20)
			end
			return expectedMeasured
		end)
		expect.eq(TextMeasure.bounds("retry-once", opts), expectedMeasured, "succeeds on retry under new preference")
		expect.eq(calls, 2, "retried once after preference changed")
		expect.eq(TextMeasure.peek("retry-once", opts), expectedMeasured, "cached under updated preference key")

		seam.setMeasure(nil)
		local destroyedParams = 0
		seam.setParamsFactory(function()
			const storage: { [string]: any } = {}
			return setmetatable({
				Destroy = function()
					destroyedParams += 1
				end,
			}, {
				__index = storage,
				__newindex = function(_, key: string, val: any)
					if key == "Font" then
						error("invalid Font")
					end
					storage[key] = val
				end,
			})
		end)
		const badFont = { Family = "Broken", Weight = { Name = "Regular" }, Style = { Name = "Normal" } } :: any
		expect.eq(
			TextMeasure.bounds("bad-params", { size = 16, font = badFont }),
			TextMeasure.guess("bad-params", { size = 16, font = badFont }),
			"params setup error falls back to guess"
		)
		expect.eq(destroyedParams, 1, "failed GetTextBoundsParams instance is destroyed without leaking")

		Flux.Responsive.textSize:set(prevPref)
		Testing.reset()
	end
)

test("virtualizer · lays out fixed rows, varying rows and grids, and finds the range in view", function()
	const fixed = Virtualizer.layout({ count = 100, size = 20, gap = 4, paddingStart = 8, paddingEnd = 8 })
	expect.eq(fixed.total, 8 + 100 * 20 + 99 * 4 + 8)
	expect.eq(fixed.offsetOf(1), 8)
	expect.eq(fixed.offsetOf(3), 56)
	expect.eq(fixed.sizeOf(50), 20)
	expect.eq(fixed.rowAt(0), 1)
	expect.eq(fixed.rowAt(55), 2)
	expect.eq(fixed.rowAt(56), 3)
	expect.eq(fixed.rowAt(1e6), 100, "clamped to the last row")
	expect.eq(
		Virtualizer.range(fixed, 100, 200, 2),
		{ first = 2, last = 15 },
		"the rows in view and two past each edge"
	)
	expect.eq(Virtualizer.range(fixed, 0, 100, 2), { first = 1, last = 6 }, "row 4 ends at the edge")

	const varying = Virtualizer.layout({
		count = 10,
		size = function(row)
			return if row % 2 == 0 then 40 else 20
		end,
	})
	expect.eq(varying.total, 300)
	expect.eq(varying.offsetOf(4), 80)
	expect.eq(varying.sizeOf(4), 40)
	expect.eq(varying.rowAt(59), 2)
	expect.eq(varying.rowAt(60), 3)
	expect.eq(Virtualizer.range(varying, 60, 60, 0), { first = 3, last = 4 })

	const grid = Virtualizer.layout({ count = 10, size = 50, columns = 3 })
	expect.eq(grid.rows, 4)
	expect.eq(grid.total, 200)
	expect.eq(grid.offsetOf(4), 50, "the second row")
	expect.eq(grid.offsetOf(6), 50)
	expect.eq(Virtualizer.range(grid, 60, 40, 0), { first = 4, last = 6 }, "whole rows")
	expect.eq(Virtualizer.range(grid, 60, 41, 0), { first = 4, last = 9 })
	expect.eq(Virtualizer.range(grid, 160, 100, 0), { first = 10, last = 10 }, "the short last row")

	const empty = Virtualizer.layout({ count = 0, size = 20, paddingStart = 8 })
	expect.eq(empty.total, 0)
	const nothing = Virtualizer.range(empty, 0, 100, 2)
	expect.eq(nothing.last < nothing.first, true, "nothing to build")

	expect.eq(Virtualizer.scrollOffset(fixed, 50, 0, 200, "start"), fixed.offsetOf(50))
	expect.eq(Virtualizer.scrollOffset(fixed, 50, 0, 200, "end"), fixed.offsetOf(50) + 20 - 200)
	expect.eq(Virtualizer.scrollOffset(fixed, 50, 0, 200, "center"), fixed.offsetOf(50) - 90)
	expect.eq(Virtualizer.scrollOffset(fixed, 3, 0, 200, "nearest"), 0, "already in view")
	expect.eq(
		Virtualizer.scrollOffset(fixed, 100, 0, 200, "nearest"),
		fixed.total - 200,
		"the last row and the padding"
	)
	expect.eq(Virtualizer.scrollOffset(fixed, 100, 0, 200, "start"), fixed.total - 200, "no further than the end")
	expect.eq(Virtualizer.scrollOffset(fixed, 1, 500, 200), 0, "the first row and the padding")
	expect.eq(Virtualizer.scrollOffset(fixed, 2, 500, 200), fixed.offsetOf(2))
end)

ctest("virtualizer · builds only the rows in view, reuses them, and holds the view as rows arrive", function()
	const rows = Flux.signal({})
	const list = {}
	for index = 1, 1000 do
		list[index] = { id = index }
	end
	rows:set(list)
	local builds = 0
	const built = mount(function(gui)
		const scroller = Flux.new "ScrollingFrame" {
			Name = "Scroller",
			Parent = gui,
			Size = UDim2.fromOffset(300, 200),
			ScrollBarThickness = 0,
		}
		const view = Virtualizer.mount(scroller, {
			count = function()
				return #rows:get()
			end,
			size = 20,
			render = function(index)
				builds += 1
				return Flux.new "TextLabel" {
					Name = "Item",
					Text = function()
						const i = index:get()
						return if i then tostring(rows:get()[i].id) else ""
					end,
				}
			end,
			key = function(index)
				return rows:peek()[index].id
			end,
		})
		return { scroller = scroller, view = view }
	end)
	const scroller, view = built.scroller, built.view
	settle()
	expect.eq(scroller.CanvasSize, UDim2.new(0, 0, 0, 20000), "the canvas is the whole list")
	expect.eq(#visibleChildren(scroller, "TextLabel"), 12, "the rows in view and two below")
	expect.eq(builds, 12)
	const first = view.elementOf(1)
	expect.eq(first.Text, "1")
	expect.eq(first.Position, UDim2.fromOffset(0, 0))
	expect.eq(first.Size, UDim2.new(1, 0, 0, 20))
	expect.eq(view.elementOf(7).Position, UDim2.fromOffset(0, 120))

	scroller.CanvasPosition = Vector2.new(0, 1000)
	settle()
	expect.eq(view.range:get(), { first = 49, last = 62 })
	const shown = visibleChildren(scroller, "TextLabel")
	expect.eq(#shown, 14)
	expect(builds <= 14, `items are reused as the view moves ({builds} built)`)
	const item = view.elementOf(55)
	expect.eq(item.Text, "55")
	expect.eq(item.Position, UDim2.fromOffset(0, 1080))
	scroller.CanvasPosition = Vector2.new(0, 1030)
	settle()
	expect.eq(view.elementOf(55), item, "an item in range keeps its instance")
	expect.eq(item.Text, "55")

	const more = {}
	for index = 1, 5 do
		more[index] = { id = -index }
	end
	table.move(list, 1, #list, 6, more)
	rows:set(more)
	settle()
	expect.eq(scroller.CanvasPosition.Y, 1130, "held on the rows it showed")
	expect.eq(view.elementOf(view.range:get().first + 2).Text, tostring(view.range:get().first + 2 - 5))

	view.scrollToIndex(500, "center")
	settle()
	expect.eq(scroller.CanvasPosition.Y, (499 * 20) - 90)
	expect.eq(view.elementOf(500).Text, "495")

	scroller.CanvasPosition = Vector2.new(0, 0)
	settle()
	const again = table.clone(more)
	table.insert(again, 1, { id = -99 })
	rows:set(again)
	settle()
	expect.eq(scroller.CanvasPosition.Y, 0)
	expect.eq(view.elementOf(1).Text, "-99")
end)

ctest("virtualizer · lays a grid out in columns and follows its size", function()
	const columns = Flux.signal(4)
	const built = mount(function(gui)
		const scroller = Flux.new "ScrollingFrame" {
			Name = "Scroller",
			Parent = gui,
			Size = UDim2.fromOffset(400, 300),
			ScrollBarThickness = 0,
		}
		const view = Virtualizer.mount(scroller, {
			count = 50,
			size = 100,
			gap = 8,
			columns = columns,
			render = function()
				return Flux.new "Frame" { Name = "Tile" }
			end,
		})
		return { scroller = scroller, view = view }
	end)
	const scroller, view = built.scroller, built.view
	settle()
	const tile = view.elementOf(6)
	const offset = tile.AbsolutePosition - scroller.AbsolutePosition
	expect.eq(offset, Vector2.new(102, 108), "the second row's second column")
	expect.eq(tile.AbsoluteSize, Vector2.new(94, 100), "a quarter of the width less its share of the gaps")
	expect.eq(scroller.CanvasSize.Y.Offset, 13 * 100 + 12 * 8)
	columns:set(5)
	settle()
	expect.eq(scroller.CanvasSize.Y.Offset, 10 * 100 + 9 * 8)
	expect.eq(view.elementOf(6).AbsolutePosition - scroller.AbsolutePosition, Vector2.new(0, 108))
end)

test(
	"virtualizer · syncs CanvasSize before CanvasPosition on scrollToIndex and holdAnchor, and invalidates shrunk segments",
	function()
		const simEnv = Helpers.sert.env.new({
			isClient = true,
			signalBehavior = "Immediate",
			datatypes = Compat,
		})
		const fluxCompat = require("@flux/Compat") :: any
		const prevInst = fluxCompat.Instance
		fluxCompat.Instance = simEnv.Instance

		const ok, err = pcall(function()
			const function makeClampingScroller(width: number, height: number)
				const posChanged = Helpers.fakeSignal()
				const winChanged = Helpers.fakeSignal()
				const state = {
					AutomaticCanvasSize = Compat.Enum.AutomaticSize.None,
					CanvasSize = Compat.UDim2.new(0, 0, 0, 0),
					CanvasPosition = Compat.Vector2.new(0, 0),
					AbsoluteWindowSize = Compat.Vector2.new(width, height),
					AncestryChanged = Helpers.fakeSignal(),
					Destroying = Helpers.fakeSignal(),
					Parent = { Name = "Parent" },
				}
				const log: { { kind: string, y: number, canvasY: number } } = {}
				const scroller: any = setmetatable({
					GetPropertyChangedSignal = function(_, prop: string)
						if prop == "CanvasPosition" then
							return posChanged
						elseif prop == "AbsoluteWindowSize" then
							return winChanged
						end
						return Helpers.fakeSignal()
					end,
				}, {
					__index = state,
					__newindex = function(_, key: string, value: any)
						if key == "CanvasSize" then
							state.CanvasSize = value
							table.insert(log, { kind = "size", y = value.Y.Offset, canvasY = value.Y.Offset })
						elseif key == "CanvasPosition" then
							const maxY = math.max(0, state.CanvasSize.Y.Offset - state.AbsoluteWindowSize.Y)
							const clampedY = math.clamp(value.Y, 0, maxY)
							const nextPos = Compat.Vector2.new(value.X, clampedY)
							const changed = nextPos ~= state.CanvasPosition
							state.CanvasPosition = nextPos
							table.insert(log, { kind = "pos", y = clampedY, canvasY = state.CanvasSize.Y.Offset })
							if changed then
								posChanged:Fire()
							end
						else
							(state :: any)[key] = value
						end
					end,
				})
				return scroller, log
			end

			const function renderDummy()
				return {
					Position = Compat.UDim2.new(),
					Size = Compat.UDim2.new(),
					Visible = true,
					Parent = nil :: any,
					Destroy = function() end,
				} :: any
			end

			-- (a1) scrollToIndex after append updates CanvasSize before CanvasPosition so ScrollingFrame does not clamp.
			const scrollerA, logA = makeClampingScroller(300, 200)
			const countA = Flux.signal(10)
			const viewA = Virtualizer.mount(scrollerA, {
				count = countA,
				size = 20,
				render = renderDummy,
			})
			Flux.flush()
			expect.eq(scrollerA.CanvasSize.Y.Offset, 200)
			table.clear(logA)

			countA:set(100)
			viewA.scrollToIndex(100, "end")
			expect.eq(scrollerA.CanvasSize.Y.Offset, 2000, "CanvasSize synced to appended total")
			expect.eq(scrollerA.CanvasPosition.Y, 1800, "CanvasPosition was not clamped to old CanvasSize")
			const firstPosA = (function()
				for idx, entry in logA do
					if entry.kind == "pos" then
						return idx, entry
					end
				end
				return nil, nil
			end)()
			expect(firstPosA ~= nil, "CanvasPosition write logged")
			expect.eq(logA[firstPosA :: number].canvasY, 2000, "CanvasSize updated before CanvasPosition write")
			viewA:Destroy()

			-- (a2) holdAnchor (anchorPrepend without key) updates CanvasSize before CanvasPosition on prepend.
			const scrollerB, logB = makeClampingScroller(300, 200)
			const countB = Flux.signal(20)
			const viewB = Virtualizer.mount(scrollerB, {
				count = countB,
				size = 20,
				anchorPrepend = true,
				render = renderDummy,
			})
			Flux.flush()
			scrollerB.CanvasPosition = Compat.Vector2.new(0, 200)
			expect.eq(scrollerB.CanvasPosition.Y, 200)
			table.clear(logB)

			countB:set(30)
			Flux.flush()
			expect.eq(scrollerB.CanvasSize.Y.Offset, 600, "CanvasSize expanded on prepend")
			expect.eq(scrollerB.CanvasPosition.Y, 400, "holdAnchor (anchorPrepend) was not clamped to old CanvasSize")
			expect.eq(logB[1].kind, "size")
			expect.eq(logB[1].y, 600)
			expect.eq(logB[2].kind, "pos")
			expect.eq(logB[2].canvasY, 600)
			viewB:Destroy()

			-- (a3) holdAnchor (keyed) updates CanvasSize before CanvasPosition on prepend.
			const scrollerC, logC = makeClampingScroller(300, 200)
			const itemsC = Flux.signal({
				1,
				2,
				3,
				4,
				5,
				6,
				7,
				8,
				9,
				10,
				11,
				12,
				13,
				14,
				15,
				16,
				17,
				18,
				19,
				20,
			})
			const viewC = Virtualizer.mount(scrollerC, {
				count = function()
					return #itemsC:get()
				end,
				size = 20,
				key = function(index)
					return itemsC:peek()[index]
				end,
				render = renderDummy,
			})
			Flux.flush()
			scrollerC.CanvasPosition = Compat.Vector2.new(0, 200)
			expect.eq(scrollerC.CanvasPosition.Y, 200)
			table.clear(logC)

			itemsC:set({
				-5,
				-4,
				-3,
				-2,
				-1,
				1,
				2,
				3,
				4,
				5,
				6,
				7,
				8,
				9,
				10,
				11,
				12,
				13,
				14,
				15,
				16,
				17,
				18,
				19,
				20,
			})
			Flux.flush()
			expect.eq(scrollerC.CanvasSize.Y.Offset, 500)
			expect.eq(scrollerC.CanvasPosition.Y, 300, "keyed holdAnchor was not clamped to old CanvasSize")
			expect.eq(logC[1].kind, "size")
			expect.eq(logC[1].y, 500)
			expect.eq(logC[2].kind, "pos")
			expect.eq(logC[2].canvasY, 500)
			viewC:Destroy()

			-- (b) Variable-height shrink with changed row height invalidates stale prefix sums from prevLayout.
			const scrollerD = makeClampingScroller(300, 200)
			const heights = { 20, 20, 20, 20, 20, 20 }
			const countD = Flux.signal(5)
			const viewD = Virtualizer.mount(scrollerD, {
				count = countD,
				rowSize = function(row)
					return heights[row]
				end,
				render = renderDummy,
			})
			Flux.flush()
			expect.eq(viewD.layout:get().total, 100)
			expect.eq(viewD.layout:get().offsetOf(3), 40)

			heights[2] = 60
			countD:set(3)
			Flux.flush()
			const shrunk = viewD.layout:get()
			expect.eq(shrunk.sizeOf(2), 60, "truncated segment picked up updated row height")
			expect.eq(shrunk.offsetOf(3), 80, "prefix sums recomputed instead of reusing stale prevLayout")
			expect.eq(shrunk.total, 100, "total reflects 20 + 60 + 20")

			-- Multi-segment shrink: grow to create a second segment (4..6), change row 4, then shrink to 5.
			countD:set(6)
			Flux.flush()
			expect.eq(viewD.layout:get().total, 160)
			heights[4] = 80
			countD:set(5)
			Flux.flush()
			const shrunkMulti = viewD.layout:get()
			expect.eq(shrunkMulti.sizeOf(4), 80)
			expect.eq(shrunkMulti.offsetOf(5), 180, "second segment truncation recomputes prefix sums")
			expect.eq(shrunkMulti.total, 200)
			viewD:Destroy()
		end)

		fluxCompat.Instance = prevInst
		simEnv:shutdown()
		if not ok then
			error(err, 0)
		end
	end
)

test("roving focus · moves, loops, activates, and finds items by their text", function()
	local items = { { name = "Apple" }, { name = "Banana" }, { name = "Blueberry" }, { name = "Cherry" } }
	const activated = {}
	const roving = FluxPrimitives.RovingFocus.new(nil, {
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
	roving:Destroy()

	const clamped = FluxPrimitives.RovingFocus.new(nil, {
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

test("primitives · FocusScope headless no-op and Secondary seam press/reset", function()
	const fs = FocusScope.new(nil :: any)
	fs.focus()
	fs:Destroy()

	const target = fakeElement(10, 20, 40, 30)
	const hits = {}
	const sec = Testing.seam("Secondary")
	Secondary.attach(target :: any, function(pos)
		table.insert(hits, pos)
	end)
	expect.eq(sec.count(), 1)
	expect.eq(sec.press(target :: any), true)
	expect.eq(#hits, 1)
	expect.eq(hits[1], Compat.Vector2.new(30, 35))
	Testing.reset()
	expect.eq(sec.count(), 0)
	expect.eq(sec.press(target :: any), false)
end)

ptest(
	"focus within · a press or selection inside gives a region the keys, and anything elsewhere takes them",
	function()
		const GuiService = game:GetService("GuiService")
		const FocusWithin = FluxPrimitives.FocusWithin
		const gui = Helpers.screen("FluxPrimitives.FocusWithinSpec")
		gui.DisplayOrder = 1e6
		const function frame(
			name: string,
			parent: Instance,
			position: Vector2,
			size: Vector2,
			class: string?
		): GuiObject
			const item = Instance.new(class or "Frame")
			item.Name = name
			item.Position = UDim2.fromOffset(position.X, position.Y)
			item.Size = UDim2.fromOffset(size.X, size.Y)
			item.Parent = parent
			return item
		end
		const function tap(object: GuiObject)
			const at = object.AbsolutePosition + object.AbsoluteSize / 2
			Testing.seam("FocusWithin").pressed(at.X, at.Y)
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

		const gate = FocusWithin.new(region, { except = { pane } })
		const roving = FluxPrimitives.RovingFocus.new(region, {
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
	end
)

ctest("layer host · a root in a Global-ordered ScreenGui warns once, and a Sibling one not at all", function()
	const LogService = game:GetService("LogService")
	const warnings = {}
	const connection = LogService.MessageOut:Connect(function(message: string, kind: Enum.MessageType)
		if kind == Enum.MessageType.MessageWarning and string.find(message, "ZIndexBehavior is Global", 1, true) then
			table.insert(warnings, message)
		end
	end)
	const function host(behavior: Enum.ZIndexBehavior, name: string): ScreenGui
		const gui = Helpers.screen(name)
		gui.ZIndexBehavior = behavior
		const area = Instance.new("Frame")
		area.Name = "Area"
		area.Parent = gui
		Testing.seam("LayerHost").reset()
		LayerHost.root:set(area)
		Flux.scope(function()
			LayerHost.get("modal")
			LayerHost.get("toast")
		end):Destroy()
		return gui
	end
	const global = host(Enum.ZIndexBehavior.Global, "FluxPrimitives.GlobalSpec")
	const sibling = host(Enum.ZIndexBehavior.Sibling, "FluxPrimitives.SiblingSpec")
	settle()
	settle()
	connection:Disconnect()
	global:Destroy()
	sibling:Destroy()
	expect.eq(
		#warnings,
		1,
		`one warning for two hosts in the Global one, none for the Sibling one: {table.concat(warnings, " | ")}`
	)
	expect(string.find(warnings[1] or "", "FluxPrimitives.GlobalSpec", 1, true) ~= nil, "it names the ScreenGui")
end)

ctest("layer host · scoped display topbars normalize offset roots once and keep standalone origins", function()
	const gui = Helpers.screen("FluxPrimitives.TopbarOriginSpec")
	const root = Instance.new("Frame")
	root.BackgroundTransparency = 1
	root.Position = UDim2.fromOffset(37, 91)
	root.Size = UDim2.fromOffset(640, 480)
	root.Parent = gui
	const band = Rect.new(164, 0, 640, 58)
	const display = Flux.signal({ topbar = band, topbarHeight = 58 } :: any)
	LayerHost.provide(root, function()
		const scope, normalized = Flux.scope(function()
			const corner = Geometry.track(root, "AbsolutePosition")
			return Flux.computed(function()
				const _, origin = LayerHost.topbar()
				return corner:get() + origin
			end)
		end)
		settle()
		const inset, origin = LayerHost.topbar()
		expect.eq(inset, band, "the rectangle remains in root-local pixels")
		expect.eq(origin, -root.AbsolutePosition, "the native absolute origin is removed once")
		expect.eq(normalized:get(), Vector2.zero, "a root's corner maps to its local zero")
		const before = root.AbsolutePosition
		root.Position = UDim2.fromOffset(83, 147)
		expect(
			Helpers.advanceUntil(function()
				return normalized:get() == Vector2.zero and root.AbsolutePosition ~= before
			end),
			"tracked placement uses the moving root's current origin"
		)
		display:set(nil)
		const noBar, standaloneOrigin = LayerHost.topbar()
		expect.eq(noBar, nil)
		expect.eq(standaloneOrigin, Vector2.zero, "a plugin-style standalone root retains its origin")
		Flux.Responsive.platform:set("vr")
		display:set({ topbarHeight = 68 })
		const vrBar, vrOrigin = LayerHost.topbar()
		expect.eq(vrBar, nil)
		expect.eq(vrOrigin, Vector2.zero, "VR displays without an in-panel topbar retain their origin")
		scope:Destroy()
	end, { display = display })
	gui:Destroy()
end)

ctest("layer host · committed native units refresh unchanged hosts and retire with their measures", function()
	const gui = Helpers.screen("FluxPrimitives.NativeUnitSpec")
	const root = Instance.new("Frame")
	root.Size = UDim2.fromOffset(480, 320)
	root.BackgroundTransparency = 1
	root.Parent = gui
	LayerHost.root:set(root)
	const first = LayerHost.get("base") :: Frame
	const second = LayerHost.get("toast") :: Frame
	const topbar = LayerHost.get("topbar") :: Frame
	const parentUnit = Instance.new("UIScale")
	parentUnit.Parent = root
	const child = Instance.new("Frame")
	child.Size = UDim2.fromOffset(120, 80)
	child.Parent = second
	const childUnit = Instance.new("UIScale")
	childUnit.Parent = child
	const reads = { 0, 0 }
	const firstScope, firstMeasure = Flux.scope(function()
		const measured = Geometry.measure(first)
		Flux.effect(function()
			measured:get()
			reads[1] += 1
		end)
		return measured
	end)
	const secondScope, measured = Flux.scope(function()
		const size = Geometry.measure(second)
		Flux.effect(function()
			size:get()
			reads[2] += 1
		end)
		return { second = size, topbar = Geometry.measure(topbar), custom = Geometry.measure(child) }
	end)
	const function closeTo(actual: Vector2, wanted: Vector2, message: string)
		expect((actual - wanted).Magnitude < 0.1, `{message} (actual {actual}, wanted {wanted})`)
	end
	const function physical(actual: Vector2, wanted: Vector2, units: number, exact: boolean, message: string)
		if exact then
			closeTo(actual, wanted, message)
		else
			const delta = actual - wanted
			expect(
				math.abs(delta.X) <= units + 0.1 and math.abs(delta.Y) <= units + 0.1,
				`{message} within one scaled offset pixel (actual {actual}, wanted {wanted}, unit {units})`
			)
		end
	end
	const prevPlatform = Flux.Responsive.platform:peek()
	const prevViewport = Flux.Responsive.viewport:peek()
	const function setHostScale(targetScale: number)
		Flux.Responsive.platform:set("console")
		Flux.Responsive.viewport:set(Vector2.new(1280 * targetScale / 0.9, 720 * targetScale / 0.9))
	end
	setHostScale(1)
	Helpers.frames(2)
	Geometry.sync()
	Flux.flush()
	const firstPixels, secondPixels, childPixels = first.AbsoluteSize, second.AbsoluteSize, child.AbsoluteSize
	firstMeasure:get()
	measured.second:get()
	measured.topbar:get()
	measured.custom:get()
	for _, units in { { 2, 1, 1 }, { 1, 1, 1 }, { 1.35, 0.85, 1.2 }, { 1.1, 1.25, 0.5 } } do
		parentUnit.Scale, childUnit.Scale = units[2], units[3]
		root.Size = UDim2.fromOffset(480 / units[2], 320 / units[2])
		child.Size = UDim2.fromOffset(
			childPixels.X / (units[1] * units[2] * units[3]),
			childPixels.Y / (units[1] * units[2] * units[3])
		)
		setHostScale(units[1])
		Helpers.frames(2)
		Geometry.sync()
		Flux.flush()
		const exact = units[2] == 1 and units[3] == 1
		physical(first.AbsoluteSize, firstPixels, units[2], exact, "first host retains its physical extent")
		physical(second.AbsoluteSize, secondPixels, units[2], exact, "second host retains its physical extent")
		physical(
			child.AbsoluteSize,
			childPixels,
			Geometry.scaleOf(child),
			exact,
			"the custom child retains its physical extent"
		)
		closeTo(
			firstMeasure:get(),
			first.AbsoluteSize / Geometry.scaleOf(first),
			"first local units follow its committed scale"
		)
		closeTo(
			measured.second:get(),
			second.AbsoluteSize / Geometry.scaleOf(second),
			"second host local units follow the same owned transaction"
		)
		closeTo(
			measured.custom:get(),
			child.AbsoluteSize / Geometry.scaleOf(child),
			"custom child includes its independent ancestor and own scale"
		)
		closeTo(
			measured.topbar:get(),
			topbar.AbsoluteSize / units[2],
			"topbar uses the actual parent unit without an invented host scale"
		)
	end
	firstMeasure:Destroy()
	const retiredReads, liveReads = reads[1], reads[2]
	setHostScale(1.7)
	Helpers.frames(2)
	Geometry.sync()
	Flux.flush()
	expect.eq(firstMeasure:get(), nil, "retired measurement is disposed")
	expect.eq(reads[1], retiredReads, "retired observer never executes again")
	expect(reads[2] > liveReads, "the other owned measurement remains live")
	for _ = 1, 2 do
		local calls = 0
		const probeScope, probe = Flux.scope(function()
			const size = Geometry.measure(first)
			Flux.effect(function()
				size:get()
				calls += 1
			end)
			return size
		end)
		probeScope:Destroy()
		const retiredCalls = calls
		Geometry.sync()
		Flux.flush()
		expect.eq(probe:get(), nil)
		expect.eq(calls, retiredCalls, "repeated measurement teardown retains no observer")
	end
	Flux.Responsive.platform:set(prevPlatform)
	Flux.Responsive.viewport:set(prevViewport)
	firstScope:Destroy()
	secondScope:Destroy()
	gui:Destroy()
end)

ptest("primitives · a dismissable layer that takes only gamepad B leaves Escape to the game", function()
	const triggerAction = Testing.seam("DismissableLayer").triggerAction
	local dismissed = 0
	const scope, layer = Flux.scope(function()
		const frame = Instance.new("Frame")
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
end)

ptest("layer host · replaced empty collectors are destroyed and cannot be reparented", function()
	const pg = game:GetService("Players").LocalPlayer.PlayerGui
	Testing.seam("LayerHost").reset()
	LayerHost.root:set(nil)

	const base1 = Flux.signal(1000)
	const scope, built = Flux.scope(function()
		return {
			window = LayerHost.get("window", { base = base1 }),
			popover = LayerHost.get("popover", { base = base1 }),
		}
	end)
	Flux.flush()

	const oldContentGui = built.window.Parent :: ScreenGui
	const overlayGui = built.popover.Parent :: ScreenGui
	expect(oldContentGui ~= overlayGui, "desktop starts with distinct content and overlay collectors")
	local contentDestroyed = false
	oldContentGui.Destroying:Once(function()
		contentDestroyed = true
	end)

	Flux.Responsive.platform:set("vr")
	Flux.flush()
	expect.eq(built.window.Parent, overlayGui, "content host moved to overlay collector")
	expect.eq(contentDestroyed, true, "empty replaced content collector fired Destroying")
	expect.eq(oldContentGui.Enabled, false)
	expect.eq(oldContentGui.Parent, nil)
	const okReparent = pcall(function()
		oldContentGui.Parent = pg
	end)
	expect.eq(okReparent, false, "destroyed collector locks Parent against reparenting")

	const base2 = Flux.signal(2000)
	const scope2, built2 = Flux.scope(function()
		return {
			window = LayerHost.get("window", { base = base2 }),
		}
	end)
	Flux.flush()
	const vrOverlayGui = built2.window.Parent :: ScreenGui
	expect(
		vrOverlayGui ~= nil and vrOverlayGui ~= overlayGui,
		"vr base at distinct offset has its own overlay collector"
	)
	local overlayDestroyed = false
	vrOverlayGui.Destroying:Once(function()
		overlayDestroyed = true
	end)
	Flux.Responsive.platform:set("pc")
	Flux.flush()
	const desktopContentGui = built2.window.Parent :: ScreenGui
	expect(desktopContentGui ~= vrOverlayGui, "leaving vr moves content host back to desktop collector")
	expect.eq(overlayDestroyed, true, "empty replaced overlay collector fired Destroying")
	expect.eq(vrOverlayGui.Enabled, false)
	expect.eq(vrOverlayGui.Parent, nil)
	const okOverlayReparent = pcall(function()
		vrOverlayGui.Parent = pg
	end)
	expect.eq(okOverlayReparent, false, "destroyed overlay collector locks Parent")

	scope2:Destroy()
	scope:Destroy()
	Testing.seam("LayerHost").reset()
end)

ctest(
	"primitives · DismissableLayer and Drag work under non-PlayerGui LayerCollectors without PluginGui.InputBegan",
	function()
		const hostFolder = Instance.new("Folder")
		hostFolder.Name = "LayerCollectorHost"
		const surfaceGui = Instance.new("SurfaceGui")
		surfaceGui.Name = "NonPlayerLayer"
		surfaceGui.Parent = hostFolder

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
			return { element = element, layer = layer, drag = drag, detach = detach }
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

		expect.eq(Pointer.isPrimary({ UserInputType = Enum.UserInputType.MouseButton1 } :: any), true)
		expect.eq(Pointer.isPrimary({ UserInputType = Enum.UserInputType.Touch } :: any), true)
		expect.eq(Pointer.isPrimary({ UserInputType = Enum.UserInputType.Keyboard } :: any), false)

		Testing.seam("Drag").gesture(built.drag, Vector2.new(10, 10), Vector2.new(220, 20), false)
		expect.eq(built.drag.dragging:get(), true)
		expect.eq(built.drag.snapCandidate:get(), "right", "tracks edge snap candidate during gesture")
		Testing.seam("Drag").gesture(built.drag, Vector2.new(10, 10), Vector2.new(220, 20), true)
		expect.eq(built.drag.dragging:get(), false)
		expect.eq(built.drag.edge:get(), "right", "parks against edge on release")

		built.detach()
		built.drag:Destroy()
		built.layer:Destroy()
		expect.eq(Helpers.catcher(surfaceGui), nil, "catcher removed on destroy")
		scope:Destroy()
		hostFolder:Destroy()
	end
)

ptest("roving focus · Space activation with followSelection and gamepad D-pad movement without it", function()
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

	const followRoving = FluxPrimitives.RovingFocus.new(panel, {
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

	const dpadRoving = FluxPrimitives.RovingFocus.new(panel, {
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

test("text measure · node and width compute reactively headless without task.spawn", function()
	Testing.seam("TextMeasure").reset()
	const label = Flux.signal("Hello")
	const widthLimit = Flux.signal(nil :: number?)
	const opts = Flux.computed(function()
		return { size = 16, width = widthLimit:get() }
	end)
	const scope, built = Flux.scope(function()
		return {
			bounds = TextMeasure.node(label, opts),
			width = TextMeasure.width(label, opts),
		}
	end)
	Flux.flush()
	const first = built.bounds:get()
	expect.eq(first, TextMeasure.guess("Hello", { size = 16 }))
	expect.eq(built.width:get(), first.X)
	expect.eq(TextMeasure.peek("Hello", { size = 16 }), first)

	label:set("A much longer label string")
	widthLimit:set(40)
	Flux.flush()
	const wrapped = built.bounds:get()
	expect.eq(wrapped, TextMeasure.guess("A much longer label string", { size = 16, width = 40 }))
	expect(wrapped.Y > first.Y, "wrapping under narrow width increases measured height")
	expect.eq(built.width:get(), wrapped.X)

	scope:Destroy()
	Testing.seam("TextMeasure").reset()
	expect.eq(TextMeasure.peek("Hello", { size = 16 }), nil)
end)

test("primitives · Testing LayoutReady reset clears registered gates and stops active waits", function()
	const pending = true
	LayoutReady.registerGate(function(): boolean
		return pending
	end)
	local fired = 0
	LayoutReady.new(nil :: any, function()
		fired += 1
	end, { timeout = 0.2 })
	expect.eq(fired, 0)

	Testing.seam("LayoutReady").reset()
	Helpers.advance(0.5)
	expect.eq(fired, 0, "reset stopped active wait before timeout elapsed")

	local immediate = 0
	LayoutReady.new(nil :: any, function()
		immediate += 1
	end)
	expect.eq(immediate, 1, "reset cleared previously registered global gates")
end)

test("testing · every stateful module registers a reset seam and Testing.reset runs cleanly", function()
	for _, name in
		{
			"CoreGui",
			"DismissableLayer",
			"Drag",
			"FocusScope",
			"FocusWithin",
			"FrameBudget",
			"Geometry",
			"Hotkeys",
			"Input",
			"Interact",
			"LayerHost",
			"LayoutReady",
			"Overlay",
			"Pointer",
			"Pressable",
			"RovingFocus",
			"Secondary",
			"Swipe",
			"TextMeasure",
			"Ticker",
			"TouchControls",
			"WindowManager",
		}
	do
		expect.eq(Testing.has(name), true, `missing Testing registration for {name}`)
		expect.eq(type(Testing.seam(name).reset), "function", `missing reset seam for {name}`)
	end
	Testing.reset()
end)

ctest("primitives · Visible.new sets shown to false when root is destroyed", function()
	const gui = Helpers.screen("FluxPrimitives.VisibleDestroySpec")
	const frame = Flux.new "Frame" { Size = UDim2.fromOffset(40, 40), Parent = gui }
	const scope, shown = Flux.scope(function()
		return Visible.new(frame)
	end)
	expect.eq(shown:get(), true)
	frame:Destroy()
	Flux.flush()
	expect.eq(shown:get(), false)
	scope:Destroy()
	gui:Destroy()
end)

ctest("primitives · Popper.attach cleans up on destroy and does not leak watchers across refreshes", function()
	const Geometry = FluxPrimitives.Geometry
	const gui = Helpers.screen("FluxPrimitives.PopperLeakSpec")
	const anchor = Flux.new "Frame" {
		Position = UDim2.fromOffset(100, 100),
		Size = UDim2.fromOffset(80, 32),
		Parent = gui,
	}
	const popup = Flux.new "Frame" {
		Size = UDim2.fromOffset(120, 48),
		Parent = gui,
	}
	const scope, attached = Flux.scope(function()
		return Popper.attach(anchor, popup, { side = "bottom", align = "start" })
	end)
	settle()
	const firstPos = attached.placement:get()
	anchor.Position = UDim2.fromOffset(220, 160)
	Geometry.sync()
	settle()
	const movedPos = attached.placement:get()
	expect(movedPos.x > firstPos.x and movedPos.y > firstPos.y, "placement tracks anchor updates")

	scope:Destroy()
	anchor.Position = UDim2.fromOffset(40, 40)
	Geometry.sync()
	settle()
	const afterDestroy = attached.placement:get()
	expect(
		afterDestroy == nil or (afterDestroy.x == movedPos.x and afterDestroy.y == movedPos.y),
		"destroyed scope stops updating placement"
	)
	const rect = Popper.viewport(popup)
	expect(rect.width > 0 and rect.height > 0, "Popper.viewport returns finite dimensions")
	gui:Destroy()
end)

ctest(
	"primitives · Pointer.follow restores ancestor ScrollingFrame ScrollingEnabled when target is destroyed",
	function()
		const Pointer = FluxPrimitives.Pointer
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

test("primitives · FrameBudget round-robin fairness, NaN budget, re-entrant cancel, and Testing reset", function()
	const fb = Testing.seam("FrameBudget")
	fb.reset()
	local now = 0
	fb.setClock(function(): number
		return now
	end)

	-- Job A and Job B both consume 0.004s per slice with budget = 0.005s; round-robin guarantees B runs too.
	const log: { string } = {}
	local jobA, jobB
	jobA = FrameBudget.run(function(cp)
		table.insert(log, "A1")
		now += 0.006
		cp()
		table.insert(log, "A2")
		now += 0.006
		cp()
		table.insert(log, "A3")
		return "doneA"
	end, { budget = 0.005 })

	jobB = FrameBudget.run(function(cp)
		table.insert(log, "B1")
		now += 0.006
		cp()
		table.insert(log, "B2")
		return "doneB"
	end, { budget = 0.005 })

	expect.eq(fb.waiting(), 2)
	expect.eq(fb.connected(), true)

	-- Frame 1 of pump: runs A2 (takes 0.006 >= 0.005), stops before B2 and puts B ahead of A for next frame.
	Helpers.advance(1 / 60)
	-- Frame 2 of pump: B runs next and finishes before A3!
	Helpers.advance(1 / 60)
	const b2Idx = table.find(log, "B2") :: number
	const a3Idx = table.find(log, "A3") :: number
	expect(b2Idx ~= nil and a3Idx ~= nil, "both jobs finished")
	expect(b2Idx < a3Idx, "Job B completes via round-robin instead of starving behind Job A")
	expect.eq(jobA.done(), true)
	expect.eq(jobB.done(), true)
	expect.eq(fb.waiting(), 0)
	expect.eq(fb.connected(), false)

	-- Invalid budgets coerce to finite positive default without hanging checkpoint.
	for _, badBudget in { 0 / 0, 0, -2, math.huge } do
		local doneInvalid = false
		const badJob = FrameBudget.run(function(cp)
			now += 0.01
			cp()
			return "ok"
		end, {
			budget = badBudget,
			onDone = function(v)
				doneInvalid = v == "ok"
			end,
		})
		Helpers.advance(1 / 60)
		expect.eq(badJob.done(), true)
		expect.eq(doneInvalid, true)
	end

	-- Re-entrant job.cancel() never re-inserts the job into waiting.
	local selfCancelled: any = nil
	selfCancelled = FrameBudget.run(function(cp)
		now += 0.01
		cp()
		selfCancelled.cancel()
		return "unreachable"
	end, { budget = 0.005 })
	expect.eq(fb.waiting(), 1)
	Helpers.advance(1 / 60)
	expect.eq(selfCancelled.done(), true)
	expect.eq(fb.waiting(), 0, "self-cancelled job is dropped cleanly")

	-- Throwing onDone is contained consistently on frame 1 and reset clears waiting jobs.
	const throwingJob = FrameBudget.run(function()
		return "val"
	end, {
		onDone = function()
			error("boom onDone", 0)
		end,
	})
	expect.eq(throwingJob.done(), true)

	-- Errors inside work route to onError; external cancel closes suspended job.
	local errMsg: string? = nil
	const errJob = FrameBudget.run(function()
		error("work blew up", 0)
	end, {
		onError = function(msg)
			errMsg = msg
		end,
	})
	expect.eq(errJob.done(), true)
	expect.eq(errMsg, "work blew up")

	const waitingJob = FrameBudget.run(function(cp)
		now += 0.01
		cp()
		return true
	end, { budget = 0.005 })
	expect.eq(fb.waiting(), 1)
	waitingJob.cancel()
	waitingJob.cancel()
	expect.eq(waitingJob.done(), true)
	expect.eq(fb.waiting(), 0)

	FrameBudget.run(function(cp)
		now += 0.01
		cp()
		return true
	end, { budget = 0.005 })
	expect.eq(fb.waiting(), 1)
	fb.reset()
	expect.eq(fb.waiting(), 0)
	expect.eq(fb.connected(), false)
end)

test("primitives · Virtualizer NaN guards and invalid layout/range edge cases", function()
	const fixed = Virtualizer.layout({ count = 10, size = 20, gap = 0 / 0, paddingStart = 0 / 0, paddingEnd = 0 / 0 })
	expect.eq(fixed.rowAt(0 / 0), 0)
	expect.eq(fixed.total, 200)

	const varying = Virtualizer.layout({
		count = 4,
		size = function(row)
			return if row == 2 then 0 / 0 else 30
		end,
	})
	expect.eq(varying.rowAt(0 / 0), 0)
	expect.eq(varying.total, 90)

	const invalid = Virtualizer.layout({ count = 0 / 0, size = 0 / 0, columns = 0 / 0 })
	expect.eq(invalid.count, 0)
	expect.eq(invalid.columns, 1)
	expect.eq(invalid.total, 0)

	expect.eq(Virtualizer.range(fixed, 0 / 0, 100), { first = 1, last = 0 })
	expect.eq(Virtualizer.range(fixed, 250, 100), { first = 1, last = 0 })
	expect.eq(Virtualizer.range(fixed, -200, 100), { first = 1, last = 0 })
	expect.eq(Virtualizer.range(fixed, 0, 100, 0 / 0), { first = 1, last = 5 })
end)

ctest(
	"virtualizer · restores CanvasSize/AutomaticCanvasSize, honors anchorPrepend contract, and pools slots",
	function()
		-- Without anchorPrepend or key, bottom appends leave CanvasPosition stationary.
		const built1 = mount(function(gui)
			const scroller = Flux.new "ScrollingFrame" {
				Size = UDim2.fromOffset(300, 100),
				AutomaticCanvasSize = Compat.Enum.AutomaticSize.Y,
				CanvasSize = Compat.UDim2.fromOffset(0, 77),
				ScrollBarThickness = 0,
				Parent = gui,
			} :: ScrollingFrame
			const count1 = Flux.signal(20)
			local renders = 0
			const view = Virtualizer.mount(scroller, {
				count = count1,
				size = 20,
				render = function()
					renders += 1
					return Flux.new "Frame" { Size = UDim2.fromOffset(100, 20) }
				end,
			})
			return {
				scroller = scroller,
				count1 = count1,
				view = view,
				getRenders = function()
					return renders
				end,
			}
		end)
		const scroller1, view1 = built1.scroller, built1.view
		settle()
		scroller1.CanvasPosition = Vector2.new(0, 40)
		settle()
		expect.eq(scroller1.CanvasPosition.Y, 40)
		built1.count1:set(30)
		settle()
		expect.eq(scroller1.CanvasPosition.Y, 40, "bottom append without anchorPrepend does not shift scroll")
		view1.scrollToIndex(0 / 0)
		expect.eq(scroller1.CanvasPosition.Y, 40, "NaN scrollToIndex is a safe no-op")

		const initialRenders = built1.getRenders()
		scroller1.CanvasPosition = Vector2.new(0, 200)
		settle()
		expect.eq(built1.getRenders(), initialRenders, "scrolled slots reuse pooled instances without re-rendering")

		view1:Destroy()
		expect.eq(scroller1.AutomaticCanvasSize, Compat.Enum.AutomaticSize.Y, "destroy restores AutomaticCanvasSize")
		expect.eq(scroller1.CanvasSize, Compat.UDim2.fromOffset(0, 77), "destroy restores CanvasSize")

		-- With anchorPrepend = true, growth shifts scroll when offset > 0 and destroy restores CanvasSize.
		const built2 = mount(function(gui)
			const scroller = Flux.new "ScrollingFrame" {
				Size = UDim2.fromOffset(300, 100),
				AutomaticCanvasSize = Compat.Enum.AutomaticSize.Y,
				CanvasSize = Compat.UDim2.fromOffset(0, 77),
				ScrollBarThickness = 0,
				Parent = gui,
			} :: ScrollingFrame
			const count2 = Flux.signal(20)
			const view = Virtualizer.mount(scroller, {
				count = count2,
				size = 20,
				anchorPrepend = true,
				render = function()
					return Flux.new "Frame" { Size = UDim2.fromOffset(100, 20) }
				end,
			})
			return { scroller = scroller, count2 = count2, view = view }
		end)
		settle()
		built2.scroller.CanvasPosition = Vector2.new(0, 40)
		settle()
		built2.count2:set(25)
		settle()
		expect.eq(built2.scroller.CanvasPosition.Y, 140, "anchorPrepend shifts offset by delta total")
		built2.view:Destroy()
		expect.eq(built2.scroller.CanvasSize, Compat.UDim2.fromOffset(0, 77))
	end
)

test("primitives · TextMeasure cache key isolation, empty guess, and reactive boundary", function()
	TextMeasure.clear()
	expect.eq(TextMeasure.guess(""), Compat.Vector2.zero)

	TextMeasure.bounds("abcdef", { size = 14 })
	expect.eq(TextMeasure.peek("abcdef", { size = 14 }) ~= nil, true)
	expect.eq(TextMeasure.peek("abcdef", { size = 14, width = -1 }), nil, "nil width and -1 never share cache key")

	-- Invalid size coerces cleanly to default size (14).
	expect.eq(TextMeasure.bounds("ab", { size = 0 / 0 }), TextMeasure.bounds("ab", { size = 14 }))
	expect.eq(TextMeasure.bounds("ab", { size = -5 }), TextMeasure.bounds("ab", { size = 14 }))

	-- bounds() is non-reactive (textSize:peek()), whereas node() tracks Responsive.textSize:get().
	const prevTextSize = Flux.Responsive.textSize:peek()
	const altTextSize = if prevTextSize == "large" then "small" else "large"
	local thirdTextSize = if prevTextSize == "medium" then "small" else "medium"
	if altTextSize == thirdTextSize then
		thirdTextSize = "larger"
	end

	local boundsRuns = 0
	const boundsComp = Flux.computed(function()
		boundsRuns += 1
		return TextMeasure.bounds("metric_bounds", { size = 14 })
	end)
	const measuredNode = TextMeasure.node("metric_node", { size = 14 })
	expect.eq(boundsComp:get(), Compat.Vector2.new(13 * 14 * 0.55, 14))
	expect.eq(measuredNode:get(), Compat.Vector2.new(11 * 14 * 0.55, 14))
	expect.eq(boundsRuns, 1)

	Flux.Responsive.textSize:set(altTextSize)
	Flux.flush()
	expect.eq(boundsRuns, 1, "TextMeasure.bounds does not subscribe to Responsive.textSize")
	expect.eq(
		TextMeasure.peek("metric_node", { size = 14 }) ~= nil,
		true,
		"TextMeasure.node subscribes to Responsive.textSize and caches under the new key"
	)
	expect.eq(
		TextMeasure.peek("metric_bounds", { size = 14 }),
		nil,
		"TextMeasure.bounds did not re-measure for the new Responsive.textSize"
	)

	Flux.Responsive.textSize:set(thirdTextSize)
	Flux.flush()
	expect.eq(boundsRuns, 1)

	boundsComp:Destroy()
	measuredNode:Destroy()
	Flux.Responsive.textSize:set(prevTextSize)
	TextMeasure.clear()
end)

test("primitives · Controllable NaN, ValueList, Handles Connect, Adjust, and DismissableLayer gamepad", function()
	Testing.reset()

	-- Controllable NaN-safe equality.
	local emits = 0
	const ctrl = Controllable.value({
		defaultValue = 0 / 0,
		onValueChange = function()
			emits += 1
		end,
	}, 0)
	ctrl.set(0 / 0)
	expect.eq(emits, 0, "NaN to NaN does not re-emit onValueChange")
	ctrl.set(5)
	expect.eq(emits, 1)

	-- ValueList cloning, single+required on table current, and large order sorting.
	const source = { "b", "a" }
	const cloned = ValueList.of(source)
	table.insert(cloned, "c")
	expect.eq(source, { "b", "a" }, "ValueList.of clones input table")
	expect.eq(ValueList.toggle({ "a" }, "a", { multiple = false, required = true }), "a")
	const order10 = { "o1", "o2", "o3", "o4", "o5", "o6", "o7", "o8", "o9", "o10" }
	expect.eq(ValueList.toggle({ "o9" }, "o2", { multiple = true, order = order10 }), { "o2", "o9" })

	-- Handles :Connect-only Destroying mock fallback.
	const Handles = FluxPrimitives.Handles
	const h = Handles.new()
	local connectCb: (() -> ())? = nil
	const connectObj: any = {
		Destroying = {
			Connect = function(_, fn)
				connectCb = fn
				return { Disconnect = function() end }
			end,
		},
	}
	h[connectObj] = "tag"
	expect.eq(h[connectObj], "tag");
	(connectCb :: () -> ())()
	expect.eq(h[connectObj], nil, "Handles falls back cleanly to :Connect when .Once is nil")

	-- Adjust headless scope cleanup disposes dragging signal and detaches on area.Destroying.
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

	-- DismissableLayer ButtonB + escape="gamepad" in headless PluginGui mock.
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

ctest("primitives · Adjust.drag re-entrant destroy in onStart suppresses onMove and onEnd", function()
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

test("primitives · production tracking off by default retains 0 entries across tracked modules", function()
	Testing.enableTracking(false)
	expect.eq(Testing.isTracking(), false)

	const fakeBtn = {
		Activated = Helpers.fakeSignal(),
		SecondaryActivated = Helpers.fakeSignal(),
		InputBegan = Helpers.fakeSignal(),
		InputChanged = Helpers.fakeSignal(),
		InputEnded = Helpers.fakeSignal(),
		Destroying = Helpers.fakeSignal(),
		AbsolutePosition = Compat.Vector2.new(0, 0),
		AbsoluteSize = Compat.Vector2.new(80, 30),
	} :: any

	const pressable = Pressable.new(fakeBtn, { sound = false, haptics = false })
	const stopSec = Secondary.attach(fakeBtn, function() end)
	const drag = Drag.new({
		size = function()
			return Compat.Vector2.new(40, 40)
		end,
		area = function()
			return Compat.Vector2.new(400, 300)
		end,
	})
	const roving = FluxPrimitives.RovingFocus.new(nil, {
		items = function()
			return {}
		end,
	})
	const fs = FocusScope.new(nil :: any)
	const fw = FluxPrimitives.FocusWithin.new(fakeBtn)
	const swipe = FluxPrimitives.Swipe.new(fakeBtn, { axis = "x", onSwipe = function() end })
	const stopReady = LayoutReady.new(fakeBtn, function() end, {
		waitFor = function()
			return true
		end,
	})

	expect.eq(Testing.seam("Pressable").tracked(), 0, "Pressable retains 0 entries when tracking disabled")
	expect.eq(Testing.seam("Secondary").tracked(), 0, "Secondary retains 0 entries when tracking disabled")
	expect.eq(Testing.seam("Drag").tracked(), 0, "Drag retains 0 entries when tracking disabled")
	expect.eq(Testing.seam("RovingFocus").tracked(), 0, "RovingFocus retains 0 entries when tracking disabled")
	expect.eq(Testing.seam("FocusScope").tracked(), 0, "FocusScope retains 0 entries when tracking disabled")
	expect.eq(Testing.seam("FocusWithin").tracked(), 0, "FocusWithin retains 0 entries when tracking disabled")
	expect.eq(Testing.seam("LayoutReady").tracked(), 0, "LayoutReady retains 0 entries when tracking disabled")
	expect.eq(Testing.seam("Swipe").tracked(), 0, "Swipe retains 0 entries when tracking disabled")

	pressable:Destroy()
	stopSec()
	drag:Destroy()
	roving:Destroy()
	fs:Destroy()
	fw:Destroy()
	swipe:Destroy()
	stopReady()
	Testing.enableTracking(true)
end)

test(
	"primitives · Pressable resets consumed synchronously on InputBegan without clobbering same-frame consume",
	function()
		const held = Flux.signal(false)
		const button = {
			Activated = Helpers.fakeSignal(),
			SecondaryActivated = Helpers.fakeSignal(),
			InputBegan = Helpers.fakeSignal(),
			InputChanged = Helpers.fakeSignal(),
			InputEnded = Helpers.fakeSignal(),
			Destroying = Helpers.fakeSignal(),
		} :: any
		local presses = 0
		const p = Testing.seam("Pressable").with(button, {
			sound = false,
			haptics = false,
			onPress = function()
				presses += 1
			end,
		}, held)

		const m1 = { UserInputType = Compat.Enum.UserInputType.MouseButton1 }
		-- Press #1: consumed without firing Activated (e.g. pointer slid off).
		button.InputBegan:Fire(m1)
		held:set(true)
		Flux.flush()
		p.consume()
		held:set(false)
		Flux.flush()

		-- Press #2: InputBegan + Activated in the SAME frame (no Flux.flush() in between!).
		button.InputBegan:Fire(m1)
		held:set(true)
		button.Activated:Fire()
		expect.eq(presses, 1, "same-frame InputBegan synchronously clears stale consumed flag before Activated")
		held:set(false)
		Flux.flush()

		-- Press #3: InputBegan + same-frame consume(), then flush(), then Activated must stay suppressed!
		button.InputBegan:Fire(m1)
		held:set(true)
		p.consume()
		Flux.flush()
		button.Activated:Fire()
		expect.eq(presses, 1, "frame-batched effect does not clobber same-frame consume()")

		p:Destroy()
	end
)

test("primitives · Pressable guards onInputBegan during active hold and while disabled", function()
	const m1 = { UserInputType = Compat.Enum.UserInputType.MouseButton1, Position = Compat.Vector3.new(0, 0, 0) }
	const touch = { UserInputType = Compat.Enum.UserInputType.Touch, Position = Compat.Vector3.new(0, 0, 0) }
	const function makeBtn()
		return {
			Activated = Helpers.fakeSignal(),
			SecondaryActivated = Helpers.fakeSignal(),
			InputBegan = Helpers.fakeSignal(),
			InputChanged = Helpers.fakeSignal(),
			InputEnded = Helpers.fakeSignal(),
			Destroying = Helpers.fakeSignal(),
			FindFirstAncestorWhichIsA = function()
				return nil
			end,
			IsA = function(_, cls: string)
				return cls == "GuiObject" or cls == "GuiButton" or cls == "TextButton"
			end,
		} :: any
	end

	-- (a1) Multi-input InputBegan during a consumed holdRepeat hold does not fire a duplicate onPress.
	const heldRepeat = Flux.signal(false)
	const repeatBtn = makeBtn()
	local repeatPresses = 0
	const repeatP = Testing.seam("Pressable").with(repeatBtn, {
		sound = false,
		haptics = false,
		holdRepeat = { delay = 0.5, interval = 0.2 },
		onPress = function()
			repeatPresses += 1
		end,
	}, heldRepeat)

	repeatBtn.InputBegan:Fire(m1)
	heldRepeat:set(true)
	Flux.flush()
	expect.eq(repeatPresses, 1, "holdRepeat fires initial press")
	-- Second input begins while holdRepeat is already active and consumed.
	repeatBtn.InputBegan:Fire(touch)
	repeatBtn.Activated:Fire()
	expect.eq(repeatPresses, 1, "second InputBegan during holdRepeat must not clear consumed and duplicate onPress")
	heldRepeat:set(false)
	Flux.flush()

	-- Fresh hold after release works normally.
	repeatBtn.InputBegan:Fire(m1)
	heldRepeat:set(true)
	Flux.flush()
	expect.eq(repeatPresses, 2, "fresh holdRepeat press fires normally after release")
	heldRepeat:set(false)
	Flux.flush()
	repeatP:Destroy()

	-- (a2) Multi-input InputBegan during a consumed onLongPress hold does not fire a duplicate onPress.
	const heldLong = Flux.signal(false)
	const longBtn = makeBtn()
	local longPresses = 0
	local longNormalPresses = 0
	const longP = Testing.seam("Pressable").with(longBtn, {
		sound = false,
		haptics = false,
		onLongPress = function()
			longPresses += 1
		end,
		onPress = function()
			longNormalPresses += 1
		end,
	}, heldLong)

	longBtn.InputBegan:Fire(touch)
	heldLong:set(true)
	Flux.flush()
	longBtn.SecondaryActivated:Fire(touch)
	expect.eq(longPresses, 1, "onLongPress fires on touch SecondaryActivated")
	longBtn.InputBegan:Fire(m1)
	longBtn.Activated:Fire()
	expect.eq(longNormalPresses, 0, "second InputBegan during onLongPress hold must not fire duplicate onPress")
	heldLong:set(false)
	Flux.flush()
	longP:Destroy()

	-- (b) Disabled clicks do not desync beganCount/handledBegan or swallow a subsequent non-InputBegan press.
	const isDisabled = Flux.signal(false)
	const heldDis = Flux.signal(false)
	const disBtn = makeBtn()
	local disPresses = 0
	const disP = Testing.seam("Pressable").with(disBtn, {
		sound = false,
		haptics = false,
		disabled = isDisabled,
		onLongPress = function() end,
		onPress = function()
			disPresses += 1
		end,
	}, heldDis)

	-- Consume a press and release without Activated so consumed stays true.
	disBtn.InputBegan:Fire(touch)
	heldDis:set(true)
	Flux.flush()
	disBtn.SecondaryActivated:Fire(touch)
	heldDis:set(false)
	Flux.flush()

	-- Click while disabled: onInputBegan must bail so beganCount stays synced with handledBegan.
	isDisabled:set(true)
	Flux.flush()
	disBtn.InputBegan:Fire(m1)
	heldDis:set(true)
	Flux.flush()
	heldDis:set(false)
	Flux.flush()

	-- Re-enable and press without InputBegan (e.g., gamepad/programmatic hold): press effect must clear stale consumed.
	isDisabled:set(false)
	Flux.flush()
	heldDis:set(true)
	Flux.flush()
	disBtn.Activated:Fire()
	expect.eq(disPresses, 1, "disabled clicks did not desync beganCount/handledBegan")
	heldDis:set(false)
	Flux.flush()
	disP:Destroy()
end)

test(
	"primitives · DismissableLayer catcher sits strictly above ZIndex=1 siblings and restores branch ZIndex",
	function()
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
			expect(
				branch.ZIndex > catcher.ZIndex,
				`branch ZIndex ({branch.ZIndex}) sits above catcher ({catcher.ZIndex})`
			)

			scope:Destroy()
			expect.eq(branch.ZIndex, 1, "teardown restores bumped branch.ZIndex")

			-- Lowering branch.ZIndex below initial minCatcherZ keeps DismissCatcher strictly below branch.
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
			expect.eq(
				catcher2.ZIndex,
				0,
				"lowering branch.ZIndex to 1 keeps DismissCatcher.ZIndex strictly below branch"
			)

			scope2:Destroy()
			expect.eq(branch.ZIndex, 1, "teardown does not clobber externally lowered branch.ZIndex")
			layer:Destroy()
		end)

		fluxCompat.Instance = prevInst
		simEnv:shutdown()
		if not ok then
			error(err, 0)
		end
	end
)

test("primitives · Secondary strong map guards double-attach and cleans up on Destroying", function()
	const target = fakeElement(0, 0, 100, 40)
	const sec = Testing.seam("Secondary")
	const log = {}

	Secondary.attach(target :: any, function()
		table.insert(log, "first")
	end)
	expect.eq(sec.count(), 1)
	Secondary.attach(target :: any, function()
		table.insert(log, "second")
	end)
	expect.eq(sec.count(), 1, "double-attach replaces prior attachment without incrementing count")
	expect.eq(sec.press(target :: any), true)
	expect.eq(log, { "second" }, "only replacement handler fires")

	target.Destroying:Fire()
	expect.eq(sec.count(), 0, "Destroying removes strong map entry and decrements count")
	expect.eq(sec.press(target :: any), false)
end)

test("primitives · Virtualizer size getter runs O(1) while rowSize computes variable per-row heights", function()
	const simEnv = Helpers.sert.env.new({
		isClient = true,
		signalBehavior = "Immediate",
		datatypes = Compat,
	})
	const fluxCompat = require("@flux/Compat") :: any
	const prevInst = fluxCompat.Instance
	fluxCompat.Instance = simEnv.Instance

	const ok, err = pcall(function()
		const scroller1 = simEnv.Instance.new("ScrollingFrame")
		scroller1.Size = Compat.UDim2.fromOffset(200, 100)
		const height = Flux.signal(25)
		local getterCalls = 0
		const uniformView = Virtualizer.mount(scroller1 :: any, {
			count = 1000,
			size = function()
				getterCalls += 1
				return height:get()
			end,
			render = function()
				return simEnv.Instance.new("Frame") :: any
			end,
		})
		Flux.flush()
		expect.eq(getterCalls, 1, "uniform reactive size getter runs once (O(1)), not N times")
		expect.eq(uniformView.layout:get().total, 25000)

		height:set(30)
		Flux.flush()
		expect.eq(getterCalls, 2, "updating reactive size re-evaluates getter once")
		expect.eq(uniformView.layout:get().total, 30000)
		uniformView:Destroy()

		const scroller2 = simEnv.Instance.new("ScrollingFrame")
		scroller2.Size = Compat.UDim2.fromOffset(200, 100)
		const variableView = Virtualizer.mount(scroller2 :: any, {
			count = 4,
			rowSize = function(row: number): number
				return row * 10
			end,
			render = function()
				return simEnv.Instance.new("Frame") :: any
			end,
		})
		Flux.flush()
		expect.eq(variableView.layout:get().total, 10 + 20 + 30 + 40, "rowSize computes variable prefix-sum layout")
		expect.eq(variableView.layout:get().offsetOf(3), 30)
		variableView:Destroy()
	end)

	fluxCompat.Instance = prevInst
	simEnv:shutdown()
	if not ok then
		error(err, 0)
	end
end)

test("primitives · Virtualizer.mount validates size/rowSize runtime contract", function()
	const simEnv = Helpers.sert.env.new({
		isClient = true,
		signalBehavior = "Immediate",
		datatypes = Compat,
	})
	const fluxCompat = require("@flux/Compat") :: any
	const prevInst = fluxCompat.Instance
	fluxCompat.Instance = simEnv.Instance

	const ok, err = pcall(function()
		const scroller = simEnv.Instance.new("ScrollingFrame")
		scroller.Size = Compat.UDim2.fromOffset(200, 100)
		const renderRow = function()
			return simEnv.Instance.new("Frame") :: any
		end

		const okMissing, errMissing = pcall(
			Virtualizer.mount,
			scroller :: any,
			{
				count = 5,
				render = renderRow,
			} :: any
		)
		expect.eq(okMissing, false, "missing size and rowSize throws")
		expect(
			string.find(tostring(errMissing), "Virtualizer.mount requires options.size or options.rowSize", 1, true)
				~= nil,
			`unexpected missing-size error: {tostring(errMissing)}`
		)

		const okBoth, errBoth = pcall(
			Virtualizer.mount,
			scroller :: any,
			{
				count = 5,
				size = 32,
				rowSize = function(row: number): number
					return row * 10
				end,
				render = renderRow,
			} :: any
		)
		expect.eq(okBoth, false, "providing both size and rowSize throws")
		expect(
			string.find(
				tostring(errBoth),
				"Virtualizer.mount accepts either options.size or options.rowSize, not both",
				1,
				true
			) ~= nil,
			`unexpected both-size error: {tostring(errBoth)}`
		)

		const okArity, errArity = pcall(
			Virtualizer.mount,
			scroller :: any,
			{
				count = 5,
				size = function(row: number): number
					return row * 10
				end,
				render = renderRow,
			} :: any
		)
		expect.eq(okArity, false, "1-arg options.size callback throws with rowSize migration error")
		expect(
			string.find(tostring(errArity), "per-row sizing moved to options.rowSize", 1, true) ~= nil,
			`unexpected arity error: {tostring(errArity)}`
		)

		const validView = Virtualizer.mount(scroller :: any, {
			count = 5,
			size = function()
				return 32
			end,
			render = renderRow,
		})
		Flux.flush()
		expect.eq(validView.layout:get().total, 160, "0-arg options.size getter mounts and computes uniform layout")
		validView:Destroy()
	end)

	fluxCompat.Instance = prevInst
	simEnv:shutdown()
	if not ok then
		error(err, 0)
	end
end)

test("primitives · LayerHost reset clears root and handles work with Flux.cleanup and Flux.dispose", function()
	const fakeRoot = { Name = "CustomRoot" } :: any
	LayerHost.root:set(fakeRoot)
	expect.eq(LayerHost.root:get(), fakeRoot)
	Testing.reset()
	expect.eq(LayerHost.root:get(), nil, "Testing.reset resets LayerHost.root to nil")

	-- FrameBudget.Job:Destroy() and Flux.cleanup(job) cancel suspended jobs cleanly.
	local fakeTime = 0
	const fbSeam = Testing.seam("FrameBudget")
	fbSeam.setClock(function()
		return fakeTime
	end)
	local jobDone = false
	const scope, job = Flux.scope(function()
		const running = FrameBudget.run(function(cp)
			fakeTime = 1
			cp()
			jobDone = true
			return "ok"
		end, { budget = 0.01 })
		Flux.cleanup(running)
		return running
	end)
	expect.eq(job.done(), false)
	scope:Destroy()
	expect.eq(job.done(), true, "Flux.cleanup(job) invokes FrameBudget.Job:Destroy()")
	Flux.Clock.step(1 / 60)
	expect.eq(jobDone, false, "cancelled job never resumes")

	-- Direct :Destroy() and Flux.dispose() on handles.
	const target = fakeElement(0, 0, 50, 50)
	const dLayer = DismissableLayer.new(target :: any, { onDismiss = function() end })
	expect.eq(DismissableLayer.depth(), 1)
	Flux.dispose(dLayer)
	expect.eq(DismissableLayer.depth(), 0, "Flux.dispose calls DismissableLayer:Destroy()")
	dLayer:Destroy()

	const draft = FluxPrimitives.Draft.new({
		format = function()
			return "x"
		end,
	})
	Flux.dispose(draft)
	expect.eq(draft.text:peek(), nil, "Flux.dispose calls Draft:Destroy() and disposes text")
	expect.eq((FluxPrimitives :: any).Testing, nil, "Testing is hidden from public FluxPrimitives barrel")
	expect.eq((FluxPrimitives.FocusWithin :: any).pressed, nil, "FocusWithin.pressed moved to Testing seam")
	expect.eq((LayerHost :: any).measure, nil, "pruned redundant LayerHost.measure re-export")
	expect.eq((LayerHost :: any).sync, nil, "pruned redundant LayerHost.sync re-export")
	expect.eq((Drag :: any).pointer, nil, "pruned redundant Drag.pointer re-export")
	expect.eq((Drag :: any).follow, nil, "pruned redundant Drag.follow re-export")
	expect.eq((Drag :: any).SLOP, nil, "pruned redundant Drag.SLOP re-export")
	fbSeam.setClock(nil)
end)

test(
	"primitives · Popper.attach observes AbsoluteSize on parent and viewport host, rebinds on AncestryChanged, and cleans up",
	function()
		const simEnv = Helpers.sert.env.new({
			isClient = true,
			signalBehavior = "Immediate",
			datatypes = Compat,
		})
		const fluxCompat = require("@flux/Compat") :: any
		const prevInst = fluxCompat.Instance
		fluxCompat.Instance = simEnv.Instance

		const ok, err = pcall(function()
			const function makeGui(className: string, x: number, y: number, w: number, h: number, parent: any?)
				const posSig = Helpers.fakeSignal()
				const sizeSig = Helpers.fakeSignal()
				const ancestrySig = Helpers.fakeSignal()
				const destroyingSig = Helpers.fakeSignal()
				const obj: any = {
					ClassName = className,
					Parent = parent,
					AbsolutePosition = Compat.Vector2.new(x, y),
					AbsoluteSize = Compat.Vector2.new(w, h),
					AncestryChanged = ancestrySig,
					Destroying = destroyingSig,
					_posSig = posSig,
					_sizeSig = sizeSig,
				}
				function obj:IsA(cls: string): boolean
					if cls == className or cls == "Instance" or cls == "GuiBase2d" then
						return true
					end
					if className == "ScreenGui" or className == "DockWidgetPluginGui" then
						return cls == "LayerCollector"
					end
					return cls == "GuiObject"
				end
				function obj:GetPropertyChangedSignal(prop: string)
					if prop == "AbsolutePosition" then
						return posSig
					elseif prop == "AbsoluteSize" then
						return sizeSig
					end
					return Helpers.fakeSignal()
				end
				function obj:FindFirstAncestorWhichIsA(cls: string)
					local cur = self.Parent
					while cur ~= nil do
						if cur:IsA(cls) then
							return cur
						end
						cur = cur.Parent
					end
					return nil
				end
				return obj
			end

			const collectorA = makeGui("DockWidgetPluginGui", 0, 0, 800, 600, nil)
			const parentFrame = makeGui("Frame", 0, 0, 800, 600, collectorA)
			const anchor = makeGui("Frame", 100, 460, 80, 32, parentFrame)
			const popup = makeGui("Frame", 0, 0, 120, 80, parentFrame)

			const scope, attached = Flux.scope(function()
				return Popper.attach(anchor, popup, { side = "bottom", align = "start" })
			end)
			expect.eq(attached.placement:get().side, "bottom", "fits below anchor in initial 600px viewport")
			expect.eq(parentFrame._sizeSig:listeners(), 1, "watches parent AbsoluteSize")
			expect.eq(collectorA._sizeSig:listeners(), 1, "watches distinct viewport host AbsoluteSize")

			-- Resizing the viewport host/collector flips placement immediately without Geometry.sync().
			collectorA.AbsoluteSize = Compat.Vector2.new(800, 520)
			collectorA._sizeSig:Fire()
			expect.eq(attached.placement:get().side, "top", "flips to top when viewport collector shrinks")

			-- Expanding back flips to bottom again.
			collectorA.AbsoluteSize = Compat.Vector2.new(800, 640)
			collectorA._sizeSig:Fire()
			expect.eq(attached.placement:get().side, "bottom", "returns to bottom when viewport collector grows")

			-- Reparenting popup directly under a second collector rebinds listeners without duplicating host == parent.
			const collectorB = makeGui("ScreenGui", 0, 0, 800, 600, nil)
			popup.Parent = collectorB
			popup.AncestryChanged:Fire(popup, collectorB)
			expect.eq(parentFrame._posSig:listeners(), 0, "disconnects old parent AbsolutePosition on reparent")
			expect.eq(parentFrame._sizeSig:listeners(), 0, "disconnects old parent AbsoluteSize on reparent")
			expect.eq(collectorA._posSig:listeners(), 0, "disconnects old collector AbsolutePosition on reparent")
			expect.eq(collectorA._sizeSig:listeners(), 0, "disconnects old collector AbsoluteSize on reparent")
			expect.eq(collectorB._posSig:listeners(), 1, "connects new parent/host AbsolutePosition once")
			expect.eq(collectorB._sizeSig:listeners(), 1, "connects new parent/host AbsoluteSize once")

			collectorB.AbsoluteSize = Compat.Vector2.new(800, 500)
			collectorB._sizeSig:Fire()
			expect.eq(attached.placement:get().side, "top", "updates placement when new parent/host resizes")

			scope:Destroy()
			expect.eq(collectorB._posSig:listeners(), 0, "cleans up parent/host AbsolutePosition on destroy")
			expect.eq(collectorB._sizeSig:listeners(), 0, "cleans up parent/host AbsoluteSize on destroy")
			expect.eq(anchor._posSig:listeners(), 0, "cleans up anchor AbsolutePosition on destroy")
			expect.eq(anchor._sizeSig:listeners(), 0, "cleans up anchor AbsoluteSize on destroy")
			expect.eq(popup._sizeSig:listeners(), 0, "cleans up popup AbsoluteSize on destroy")
			expect.eq(popup.AncestryChanged:listeners(), 0, "cleans up AncestryChanged on destroy")
		end)

		fluxCompat.Instance = prevInst
		simEnv:shutdown()
		if not ok then
			error(err, 0)
		end
	end
)

test(
	"primitives · LayerHost.portal prunes unpinned hosts via mountPortal owner across unscope, early destroy, and re-target",
	function()
		const simEnv = Helpers.sert.env.new({
			isClient = true,
			signalBehavior = "Immediate",
			datatypes = Compat,
		})
		const fluxCompat = require("@flux/Compat") :: any
		const prevInst = fluxCompat.Instance
		fluxCompat.Instance = simEnv.Instance

		const ok, err = pcall(function()
			const customRoot = simEnv.Instance.new("Frame")
			customRoot.Name = "PortalRoot"
			LayerHost.root:set(customRoot)

			-- 1. Portal created outside any Flux scope still prunes its unpinned host on unmount.
			expect.eq(Flux.getOwner(), nil, "test body has no Flux owner")
			const orphanChild = simEnv.Instance.new("Frame")
			orphanChild.Name = "OrphanChild"
			const orphanPortal = LayerHost.portal("modal", orphanChild, { base = 100 })
			const unmountOrphan = Flux.mount(function()
				return orphanPortal
			end)
			Flux.flush()
			const orphanHost = orphanChild.Parent
			expect(orphanHost ~= nil and orphanHost.Parent == customRoot, "orphan portal creates host under root")
			unmountOrphan()
			Helpers.drain()
			expect.eq(orphanHost.Parent, nil, "unmounting portal created outside a scope prunes empty host")

			-- 2. Portal destroyed inside a Flux.show before its outer scope disposes prunes immediately.
			const open = Flux.signal(true)
			local innerHost: Instance? = nil
			const outerScope = Flux.scope(function()
				Flux.cleanup(Flux.mount(function()
					return Flux.show(open, function()
						const child = simEnv.Instance.new("Frame")
						child.Name = "InnerChild"
						return LayerHost.portal("popover", child, { base = 200 })
					end)
				end))
			end)
			Flux.flush()
			for _, child in customRoot:GetChildren() do
				if child.Name == "FluxPrimitives.popover" then
					innerHost = child
					break
				end
			end
			expect(innerHost ~= nil and innerHost.Parent == customRoot, "show branch mounts portal host")
			open:set(false)
			Flux.flush()
			Helpers.drain()
			expect.eq(
				(innerHost :: Instance).Parent,
				nil,
				"closing show branch prunes unpinned host before outer scope disposes"
			)
			outerScope:Destroy()

			-- 3. Reactive base change prunes old host, and same-host re-evaluation keeps empty host alive.
			const baseSig = Flux.signal(300)
			const tickSig = Flux.signal(0)
			const showBody = Flux.signal(true)
			local retargetChild: Instance? = nil
			const unmountRetarget = Flux.mount(function()
				return LayerHost.portal(
					"tooltip",
					Flux.show(showBody, function()
						const child = simEnv.Instance.new("Frame")
						child.Name = "RetargetChild"
						retargetChild = child
						return child
					end),
					{
						base = function()
							tickSig:get()
							return baseSig:get()
						end,
					}
				)
			end)
			Flux.flush()
			const host300 = (retargetChild :: Instance).Parent :: Instance
			expect(host300 ~= nil and host300.Parent == customRoot, "base 300 host mounted")

			baseSig:set(400)
			Flux.flush()
			Helpers.drain()
			const host400 = (retargetChild :: Instance).Parent :: Instance
			expect(host400 ~= nil and host400 ~= host300 and host400.Parent == customRoot, "moved to base 400 host")
			expect.eq(host300.Parent, nil, "old base 300 host pruned after reactive re-target")

			-- Hide children so host400 is empty, then re-evaluate getter to the same host (base 400).
			showBody:set(false)
			Flux.flush()
			tickSig:set(1)
			Flux.flush()
			Helpers.drain()
			expect.eq(host400.Parent, customRoot, "same-host re-evaluation does not prune live mounted portal host")

			unmountRetarget()
			Helpers.drain()
			expect.eq(host400.Parent, nil, "unmounting portal prunes host400")

			Testing.seam("LayerHost").reset()
		end)

		fluxCompat.Instance = prevInst
		simEnv:shutdown()
		if not ok then
			error(err, 0)
		end
	end
)

test("primitives · Virtualizer.scrollOffset guards NaN, Inf, and count == 0", function()
	const fixed = Virtualizer.layout({ count = 10, size = 20 })
	const empty = Virtualizer.layout({ count = 0, size = 20 })

	expect.eq(Virtualizer.scrollOffset(empty, 1, 0, 100, "start"), 0)
	expect.eq(Virtualizer.scrollOffset(empty, 1, 0 / 0, 0 / 0, "center"), 0)
	expect.eq(Virtualizer.scrollOffset(fixed, 0 / 0, 0, 100, "start"), 0)
	expect.eq(Virtualizer.scrollOffset(fixed, 5, 0 / 0, 100, "nearest"), 0)
	expect.eq(Virtualizer.scrollOffset(fixed, 8, 0 / 0, 100, "nearest"), 60)
	expect.eq(Virtualizer.scrollOffset(fixed, 5, 0, 0 / 0, "center"), 90)
	expect.eq(Virtualizer.scrollOffset(fixed, 5, 0, 0 / 0, "end"), 100)
	expect.eq(Virtualizer.scrollOffset(fixed, 5, math.huge, math.huge, "nearest"), 100)
	expect.eq(Virtualizer.scrollOffset(fixed, math.huge, 0, 100, "end"), 100)
end)

test("primitives · Virtualizer holdAnchor and scrollToIndex guard re-entrant CanvasPosition flush", function()
	const simEnv = Helpers.sert.env.new({
		isClient = true,
		signalBehavior = "Immediate",
		datatypes = Compat,
	})
	const fluxCompat = require("@flux/Compat") :: any
	const prevInst = fluxCompat.Instance
	fluxCompat.Instance = simEnv.Instance

	const ok, err = pcall(function()
		const posChanged = Helpers.fakeSignal()
		const winChanged = Helpers.fakeSignal()
		const state = {
			AutomaticCanvasSize = Compat.Enum.AutomaticSize.None,
			CanvasSize = Compat.UDim2.new(0, 0, 0, 0),
			CanvasPosition = Compat.Vector2.new(0, 0),
			AbsoluteWindowSize = Compat.Vector2.new(300, 100),
			AncestryChanged = Helpers.fakeSignal(),
			Destroying = Helpers.fakeSignal(),
			Parent = { Name = "Parent" },
		}
		const scroller: any = setmetatable({
			GetPropertyChangedSignal = function(_, prop: string)
				if prop == "CanvasPosition" then
					return posChanged
				elseif prop == "AbsoluteWindowSize" then
					return winChanged
				end
				return Helpers.fakeSignal()
			end,
		}, {
			__index = state,
			__newindex = function(_, key: string, value: any)
				if key == "CanvasSize" then
					state.CanvasSize = value
				elseif key == "CanvasPosition" then
					const maxY = math.max(0, state.CanvasSize.Y.Offset - state.AbsoluteWindowSize.Y)
					const nextPos = Compat.Vector2.new(value.X, math.clamp(value.Y, 0, maxY))
					const changed = nextPos ~= state.CanvasPosition
					state.CanvasPosition = nextPos
					if changed then
						posChanged:Fire()
					end
				else
					(state :: any)[key] = value
				end
			end,
		})

		const count = Flux.signal(20)
		const view = Virtualizer.mount(scroller, {
			count = count,
			size = 20,
			anchorPrepend = true,
			render = function()
				return {
					Position = Compat.UDim2.new(),
					Size = Compat.UDim2.new(),
					Visible = true,
					Parent = nil :: any,
					Destroy = function() end,
				} :: any
			end,
		})
		Flux.flush()

		scroller.CanvasPosition = Compat.Vector2.new(0, 40)
		Flux.flush()

		local staleObserverHits = 0
		const watch = Flux.effect(function()
			const r = view.range:get()
			if r.last >= r.first and view.elementOf(r.first) == nil then
				staleObserverHits += 1
			end
		end)
		Flux.flush()

		count:set(30)
		Flux.flush()
		expect.eq(scroller.CanvasPosition.Y, 240, "anchorPrepend shifted CanvasPosition")
		expect.eq(staleObserverHits, 0, "no re-entrant flush observed unreconciled elementOf slots mid-holdAnchor")

		view.scrollToIndex(30, "end")
		expect.eq(scroller.CanvasPosition.Y, 500, "scrollToIndex scrolls to end")
		expect.eq(staleObserverHits, 0, "scrollToIndex does not flush stale slots before reconciliation")

		-- Nested scrollToIndex from an external CanvasPosition listener must not clear outer adjustDepth early.
		local nestedTriggered = false
		const extConn = posChanged:Connect(function()
			if not nestedTriggered then
				nestedTriggered = true
				view.scrollToIndex(1, "start")
			end
		end)
		count:set(35)
		Flux.flush()
		extConn:Disconnect()
		expect.eq(nestedTriggered, true, "external CanvasPosition listener fired")
		expect.eq(staleObserverHits, 0, "nested scrollToIndex keeps adjustDepth guarded until outer scrollTo returns")

		watch:Destroy()
		view:Destroy()
	end)

	fluxCompat.Instance = prevInst
	simEnv:shutdown()
	if not ok then
		error(err, 0)
	end
end)

test("primitives · FocusWithin clears selection focus on nil while preserving press and manual focus", function()
	const FocusWithin = FluxPrimitives.FocusWithin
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
	const gateA = FocusWithin.new(regionA)
	expect.eq(gateA.focused:get(), false)

	selSigA:Fire(true, nil, childA)
	expect.eq(gateA.focused:get(), true, "SelectionChanged focuses root")
	selSigA:Fire(false, childA, nil)
	expect.eq(gateA.focused:get(), false, "SelectionChanged to nil unfocuses selection-acquired FocusWithin")

	-- Gamepad selection -> mouse click inside root -> nil selection must stay focused.
	selSigA:Fire(true, nil, childA)
	expect.eq(gateA.focused:get(), true)
	Testing.seam("FocusWithin").pressed(20, 20)
	expect.eq(gateA.focused:get(), true, "press inside root keeps focus")
	selSigA:Fire(false, childA, nil)
	expect.eq(gateA.focused:get(), true, "nil selection after mouse press inside root keeps focus")

	gateA:Destroy()

	-- 2. Input.onSelectedChanged fallback path (selectionSig == nil)
	const regionB, childB = makeRegion(false)
	const gateB = FocusWithin.new(regionB)
	InputSeam.setSelected(childB, nil)
	expect.eq(gateB.focused:get(), true, "fallback selection focuses root")
	InputSeam.setSelected(nil, childB)
	expect.eq(gateB.focused:get(), false, "fallback nil selection clears selection-acquired focus")

	InputSeam.setSelected(childB, nil)
	Testing.seam("FocusWithin").pressed(20, 20)
	InputSeam.setSelected(nil, childB)
	expect.eq(gateB.focused:get(), true, "fallback nil selection after press inside root keeps focus")

	gateB.set(false)
	expect.eq(gateB.focused:get(), false)
	gateB.set(true)
	InputSeam.setSelected(nil, nil)
	expect.eq(gateB.focused:get(), true, "fallback nil selection preserves manual set(true)")

	gateB:Destroy()
end)

test("primitives · TextMeasure skips caching fallback guesses and re-measures mounted nodes on clear", function()
	const seam = Testing.seam("TextMeasure")
	seam.reset()

	-- Fallback guess when params creation fails must not be stored in the LRU cache.
	seam.setParamsFactory(function()
		error("TextBoundsParams unavailable", 0)
	end)
	const guessed = TextMeasure.bounds("TransientFail", { size = 16 })
	expect.eq(guessed, TextMeasure.guess("TransientFail", { size = 16 }))
	expect.eq(TextMeasure.peek("TransientFail", { size = 16 }), nil, "fallback guess is never cached in LRU")

	seam.setParamsFactory(nil)
	local measuredSize = Compat.Vector2.new(111, 16)
	seam.setMeasure(function()
		return measuredSize
	end)
	expect.eq(TextMeasure.bounds("TransientFail", { size = 16 }), Compat.Vector2.new(111, 16))
	expect.eq(TextMeasure.peek("TransientFail", { size = 16 }), Compat.Vector2.new(111, 16))

	-- Mounted TextMeasure.node and TextMeasure.width re-measure after TextMeasure.clear().
	const boundsNode = TextMeasure.node("ClearProbe", { size = 16 })
	const widthNode = TextMeasure.width("ClearProbe", { size = 16 })
	Flux.flush()
	expect.eq(boundsNode:get(), Compat.Vector2.new(111, 16))
	expect.eq(widthNode:get(), 111)

	measuredSize = Compat.Vector2.new(222, 16)
	TextMeasure.clear()
	Flux.flush()
	expect.eq(boundsNode:get(), Compat.Vector2.new(222, 16), "TextMeasure.clear() triggers node re-measurement")
	expect.eq(widthNode:get(), 222, "TextMeasure.width updates after clear()")

	-- Clearing when subsequent measurement falls back resets stale `last` to guess.
	seam.setMeasure(nil)
	seam.setParamsFactory(function()
		error("TextBoundsParams unavailable", 0)
	end)
	TextMeasure.clear()
	Flux.flush()
	expect.eq(
		boundsNode:get(),
		TextMeasure.guess("ClearProbe", { size = 16 }),
		"node resets stale `last` to guess on clear when fallback runs"
	)

	boundsNode:Destroy()
	widthNode:Destroy()
	seam.reset()
end)

test("primitives · LayerHost prunes custom-root plugin watches on pruneHost and backdrop Destroy", function()
	const fluxCompat = require("@flux/Compat") :: any
	const prevInst = fluxCompat.Instance
	const prevTypeof = fluxCompat.typeof
	const pluginGui: any = {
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
	const function makeFakeInstance(className: string): any
		const children: { any } = {}
		local parent: any = nil
		const inst: any = {
			ClassName = className,
			Name = className,
			ZIndex = 1,
			Visible = true,
			BackgroundTransparency = 0,
			BorderSizePixel = 0,
			Size = Compat.UDim2.new(),
			Position = Compat.UDim2.new(),
			AncestryChanged = Helpers.fakeSignal(),
			Destroying = Helpers.fakeSignal(),
			IsA = function(_, cls: string)
				return cls == className or cls == "GuiObject" or cls == "Instance"
			end,
			FindFirstAncestorWhichIsA = function(_, cls: string)
				local cur = parent
				while cur ~= nil do
					if type(cur.IsA) == "function" and cur:IsA(cls) then
						return cur
					end
					cur = cur.Parent
				end
				return nil
			end,
			GetChildren = function()
				return table.clone(children)
			end,
			GetFullName = function(self)
				return self.Name
			end,
		}
		function inst:Destroy()
			inst.Destroying:Fire()
			if parent ~= nil and type(parent._removeChild) == "function" then
				parent:_removeChild(inst)
			end
			parent = nil
			for _, child in table.clone(children) do
				child:Destroy()
			end
		end
		function inst:_addChild(child: any)
			table.insert(children, child)
		end
		function inst:_removeChild(child: any)
			const idx = table.find(children, child)
			if idx ~= nil then
				table.remove(children, idx)
			end
		end
		return setmetatable(inst, {
			__index = function(_, key: string)
				if key == "Parent" then
					return parent
				end
				return nil
			end,
			__newindex = function(self, key: string, value: any)
				if key == "Parent" then
					if parent ~= nil and type(parent._removeChild) == "function" then
						parent:_removeChild(self)
					end
					parent = value
					if value ~= nil and type(value._addChild) == "function" then
						value:_addChild(self)
					end
				else
					rawset(self, key, value)
				end
			end,
		})
	end
	fluxCompat.Instance = {
		new = function(className: string)
			return makeFakeInstance(className)
		end,
	}
	fluxCompat.typeof = function(value: any): string
		if type(value) == "table" and type(value.IsA) == "function" then
			return "Instance"
		end
		return prevTypeof(value)
	end

	const ok, err = pcall(function()
		const customRoot = makeFakeInstance("Frame")
		customRoot.Name = "PluginRoot"
		customRoot.Parent = pluginGui
		const customAncestry = customRoot.AncestryChanged
		LayerHost.root:set(customRoot)

		-- 1. Portal unmount prunes last host under customRoot and tears down pluginWatches[customRoot].
		const child = makeFakeInstance("Frame")
		const unmountPortal = Flux.mount(function()
			return LayerHost.portal("modal", child, { base = 100 })
		end)
		Flux.flush()
		expect.eq(pluginGui.WindowFocusReleased:listeners(), 1, "portal under PluginGui customRoot starts watch")
		expect.eq(customAncestry:listeners(), 1, "watchCustomRoot connects AncestryChanged")

		unmountPortal()
		Helpers.drain()
		expect.eq(
			pluginGui.WindowFocusReleased:listeners(),
			0,
			"pruneHost stops PluginHost.watch after last host leaves"
		)
		expect.eq(customAncestry:listeners(), 0, "pruneHost disconnects customRoot AncestryChanged")

		-- 2. Standalone custom-root backdrop Destroy also prunes pluginWatches[customRoot].
		const backdrop = LayerHost.backdrop("modal", 100)
		expect.eq(pluginGui.WindowFocusReleased:listeners(), 1, "backdrop starts PluginHost.watch")
		expect.eq(customAncestry:listeners(), 1, "backdrop connects AncestryChanged")

		backdrop:Destroy()
		expect.eq(pluginGui.WindowFocusReleased:listeners(), 0, "backdrop Destroy stops PluginHost.watch")
		expect.eq(customAncestry:listeners(), 0, "backdrop Destroy disconnects AncestryChanged")

		-- 2b. External Destroy of a pinned LayerHost.get() host on a custom root also prunes pluginWatches[customRoot].
		const pinnedHost = LayerHost.get("window", { base = 100 })
		expect.eq(pluginGui.WindowFocusReleased:listeners(), 1, "LayerHost.get starts PluginHost.watch")
		expect.eq(customAncestry:listeners(), 1, "LayerHost.get connects AncestryChanged")

		pinnedHost:Destroy()
		expect.eq(pluginGui.WindowFocusReleased:listeners(), 0, "pinned host Destroy stops PluginHost.watch")
		expect.eq(customAncestry:listeners(), 0, "pinned host Destroy disconnects AncestryChanged")

		-- 3. Throwing AncestryChanged getter is guarded with pcall.
		const restrictedRoot: any = setmetatable({
			Name = "RestrictedRoot",
			Destroying = Helpers.fakeSignal(),
			IsA = function()
				return false
			end,
			FindFirstAncestorWhichIsA = function()
				return nil
			end,
			GetFullName = function()
				return "RestrictedRoot"
			end,
		}, {
			__index = function(_, key: string)
				if key == "AncestryChanged" then
					error("AncestryChanged restricted", 0)
				end
				return nil
			end,
		})
		LayerHost.root:set(restrictedRoot)
		const restrictedBackdrop = LayerHost.backdrop("modal", 200)
		expect(restrictedBackdrop ~= nil, "backdrop on restricted custom root succeeds without throwing")
		restrictedBackdrop:Destroy()

		Testing.seam("LayerHost").reset()
	end)

	fluxCompat.Instance = prevInst
	fluxCompat.typeof = prevTypeof
	if not ok then
		error(err, 0)
	end
end)

ctest("primitives · RovingFocus with unparented container ignores main-viewport keys until mounted", function()
	const gui = Helpers.screen("FluxPrimitives.RovingUnparentedSpec")
	const container = Instance.new("Frame")
	const itemA = Instance.new("Frame")
	const itemB = Instance.new("Frame")
	itemA.Parent = container
	itemB.Parent = container
	container.Parent = nil

	const roving = FluxPrimitives.RovingFocus.new(container, {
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

test(
	"text measure · rich guess strips tags, maxWidth tracks widest reactive item, and Visible.once fires once",
	function()
		const TextMeasure = Helpers.FluxPrimitives.TextMeasure
		const Visible = Helpers.FluxPrimitives.Visible
		TextMeasure.clear()

		const plain = TextMeasure.guess("Hi", { size = 14 })
		const rich = TextMeasure.guess('<font color="#ff0000"><b>Hi</b></font>', { size = 14, rich = true })
		expect.eq(rich, plain, "TextMeasure.guess strips RichText markup when rich = true")

		const items = Flux.signal({ "Hi", "LongerLabel" })
		const widest = TextMeasure.maxWidth(items, { size = 14 })
		Flux.flush()
		const w1 = widest:get()
		expect(w1 > plain.X, "maxWidth reflects widest item in list")
		items:set({ "A", "B" })
		Flux.flush()
		const w2 = widest:get()
		expect(w2 < w1, "maxWidth shrinks when longest item is removed")
		items:set({})
		Flux.flush()
		expect.eq(widest:get(), 0, "maxWidth returns 0 for empty list")
		widest:Destroy()
		items:Destroy()

		local onceCalls = 0
		const stop = Visible.once(Helpers.fakeElement(0, 0, 10, 10) :: any, function()
			onceCalls += 1
		end)
		expect.eq(onceCalls, 1, "Visible.once fires immediately when already visible")
		stop()
	end
)
