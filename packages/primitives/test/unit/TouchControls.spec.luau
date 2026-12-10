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
const test = Helpers.test
const ctest = Helpers.ctest
const ptest = Helpers.ptest
const expect = Helpers.expect
const settle = Helpers.settle

const CoreGui = FluxPrimitives.CoreGui
const Input = FluxPrimitives.Input
const LayerHost = FluxPrimitives.LayerHost
const Overlay = FluxPrimitives.Overlay
const Testing = Helpers.Testing
const TouchControls = FluxPrimitives.TouchControls

const function guiService()
	return game:GetService("GuiService")
end

test("touch controls · scoped display override, caller ownership, and synchronous Now helpers", function()
	const Vector2 = Helpers.Compat.Vector2
	const root = {
		IsA = function(_, className: string): boolean
			return className == "GuiBase2d"
		end,
		AbsolutePosition = Vector2.new(10, 20),
	} :: any
	const globalAreas = TouchControls.areas()
	const globalKeyboard = TouchControls.keyboard()
	expect.eq(Input.focusedTextBox:get(), nil)

	const displaySignal = Flux.signal({
		touchAreas = { { left = 700, top = 300, right = 770, bottom = 370 } },
		keyboard = { left = 0, top = 200, right = 844, bottom = 390 },
	} :: any)

	local scopedAreas, scopedAreasOther, scopedKeyboard, scopedKeyboardOther
	Testing.provideDisplay(displaySignal, function()
		LayerHost.provide(root, function()
			scopedAreas = TouchControls.areas()
			scopedAreasOther = TouchControls.areas()
			scopedKeyboard = TouchControls.keyboard()
			scopedKeyboardOther = TouchControls.keyboard()
			expect.eq(TouchControls.origin(), Vector2.new(-10, -20))
			expect.eq(#scopedAreas:get(), 1)
			expect.eq(scopedAreas:get()[1].left, 700)
			expect.eq(scopedKeyboard:get(), { left = 0, top = 200, right = 844, bottom = 390 })
			expect.eq(#TouchControls.areasNow(), 1)
			expect.eq(TouchControls.areasNow()[1].left, 700)
			expect.eq(TouchControls.keyboardNow(), { left = 0, top = 200, right = 844, bottom = 390 })
		end)
	end)

	-- Scoped nodes retain their captured root and display source, while caller ownership isolates destroys.
	expect.eq(#scopedAreas:get(), 1, "scoped areas remain bound to provide display after return")
	expect.eq(scopedKeyboard:get(), { left = 0, top = 200, right = 844, bottom = 390 })
	expect.eq(globalAreas:get(), {}, "unscoped global areas stay isolated from scoped display")
	expect.eq(globalKeyboard:get(), nil)
	expect.eq(TouchControls.areasNow(), {})
	expect.eq(TouchControls.keyboardNow(), nil)
	expect.eq(TouchControls.origin(root), Vector2.new(-10, -20))

	scopedAreasOther:Destroy()
	scopedKeyboardOther:Destroy()
	expect.eq(scopedAreasOther:peek(), nil)
	expect.eq(scopedKeyboardOther:peek(), nil)
	expect.eq(#scopedAreas:get(), 1, "destroying one caller node leaves sibling caller nodes intact")
	expect.eq(scopedKeyboard:get(), { left = 0, top = 200, right = 844, bottom = 390 })

	displaySignal:set(nil)
	expect.eq(scopedAreas:get(), {})
	expect.eq(scopedKeyboard:get(), nil)
	globalAreas:Destroy()
	globalKeyboard:Destroy()
	scopedAreas:Destroy()
	scopedKeyboard:Destroy()
end)

ptest("touch controls · held while asked for, then put back as they were, off as well as on", function()
	const GuiService = guiService()
	CoreGui.releaseAll()
	for _, before in { true, false } do
		GuiService.TouchControlsEnabled = before
		const first = CoreGui.hide({ touchControls = true })
		const second = CoreGui.hide({ touchControls = true })
		settle()
		expect.eq(GuiService.TouchControlsEnabled, false, `held ({before})`)
		expect.eq(
			CoreGui.state:get().touchControls,
			before,
			`the state says they are held where they showed ({before})`
		)
		first()
		settle()
		expect.eq(GuiService.TouchControlsEnabled, false, `still held by the second ({before})`)
		second()
		settle()
		expect.eq(GuiService.TouchControlsEnabled, before, `put back as they were ({before})`)
		expect.eq(CoreGui.hidden:get(), false, `nothing held ({before})`)
	end
	GuiService.TouchControlsEnabled = true
	const other = CoreGui.hide({ chat = true })
	settle()
	expect.eq(GuiService.TouchControlsEnabled, true, "hiding the chat leaves the touch controls")
	other()
end)

ptest("touch controls · an overlay modal holds them while active", function()
	const GuiService = guiService()
	CoreGui.releaseAll()
	const gui = Helpers.screen("FluxPrimitives.TouchModalSpec")
	const card = Instance.new("Frame")
	card.Size = UDim2.fromOffset(200, 120)
	card.Parent = gui
	const release = Overlay.countModal(card)
	settle()
	expect.eq(GuiService.TouchControlsEnabled, false, "held under active modal")
	release()
	settle()
	expect.eq(GuiService.TouchControlsEnabled, true, "restored once modal ends")
	gui:Destroy()
end)

ctest("touch controls · areas report empty when TouchControlsEnabled is false", function()
	const GuiService = guiService()
	const m = Helpers.mount(function(target)
		return Flux.new("Frame")({ Size = UDim2.fromOffset(800, 400), BackgroundTransparency = 1, Parent = target })
	end, { area = Vector2.new(844, 390) })
	Testing.provideDisplay({
		touchAreas = { { left = 700, top = 300, right = 770, bottom = 370 } },
	}, function()
		LayerHost.provide(m.target, function()
			const areas = TouchControls.areas()
			expect.eq(#areas:get(), 1)
			GuiService.TouchControlsEnabled = false
			settle()
			expect.eq(areas:get(), {})
			areas:Destroy()
		end)
	end)
	GuiService.TouchControlsEnabled = true
end)

ptest("touch controls · reparented InputBinding reacts to newly attached InputContext.Enabled toggles", function()
	const okCtx, inputCtx = pcall(Instance.new, "InputContext" :: any)
	const okAct, inputAct = pcall(Instance.new, "InputAction" :: any)
	const okBind, binding = pcall(Instance.new, "InputBinding" :: any)
	if not (okCtx and okAct and okBind) then
		if okCtx and inputCtx then
			inputCtx:Destroy()
		end
		if okAct and inputAct then
			inputAct:Destroy()
		end
		if okBind and binding then
			binding:Destroy()
		end
		return
	end

	const stage = Helpers.stage()
	const gui = Helpers.screen("FluxPrimitives.TouchIASReparentSpec")
	const btn = Instance.new("TextButton")
	btn.Position = UDim2.fromOffset(40, 40)
	btn.Size = UDim2.fromOffset(60, 60)
	btn.Parent = gui

	const okAssign = pcall(function()
		(binding :: any).UIButton = btn
	end)
	if not okAssign then
		binding:Destroy()
		inputAct:Destroy()
		inputCtx:Destroy()
		gui:Destroy()
		return
	end

	-- Mount InputAction -> InputBinding under stage first, then reparent under InputContext after initial followBinding.
	(inputAct :: any).Enabled = true
	(inputCtx :: any).Enabled = true
	binding.Parent = inputAct
	inputAct.Parent = stage
	const areas = TouchControls.areas()
	settle()
	expect(#areas:get() >= 1, "initial mounted InputBinding UIButton is discovered")

	inputCtx.Parent = stage
	inputAct.Parent = inputCtx
	settle()
	expect(#areas:get() >= 1, "reparented InputBinding stays discovered while InputContext.Enabled = true");
	(inputCtx :: any).Enabled = false
	settle()
	expect.eq(#areas:get(), 0, "toggling newly attached InputContext.Enabled = false hides UIButton area");
	(inputCtx :: any).Enabled = true
	settle()
	expect(#areas:get() >= 1, "re-enabling InputContext restores UIButton area")

	areas:Destroy()
	binding:Destroy()
	inputAct:Destroy()
	inputCtx:Destroy()
	gui:Destroy()
end)
