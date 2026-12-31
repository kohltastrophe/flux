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
	const globalAreas = TouchControls.areasFor()
	const globalKeyboard = TouchControls.keyboardFor()
	expect.eq(TouchControls.areas:get(), {}, "shared TouchControls.areas node reads default root")
	expect.eq(TouchControls.keyboard:get(), nil, "shared TouchControls.keyboard node reads default root")
	expect.eq(Input.focusedTextBox:get(), nil)

	const displaySignal = Flux.signal({
		touchAreas = { { left = 700, top = 300, right = 770, bottom = 370 } },
		keyboard = { left = 0, top = 200, right = 844, bottom = 390 },
	} :: any)

	local scopedAreas, scopedAreasOther, scopedKeyboard, scopedKeyboardOther
	Testing.provideDisplay(displaySignal, function()
		LayerHost.provide(root, function()
			scopedAreas = TouchControls.areasFor()
			scopedAreasOther = TouchControls.areasFor()
			scopedKeyboard = TouchControls.keyboardFor()
			scopedKeyboardOther = TouchControls.keyboardFor()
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
			const areas = TouchControls.areasFor()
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
	const areas = TouchControls.areasFor()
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

test(
	"touch controls · watches ancestor GuiObject.Visible for InputBinding buttons and attaches late PlayerScripts",
	function()
		const touchSeam = Testing.seam("TouchControls")
		touchSeam.reset()

		const function makeNode(className: string, name: string, extra: { [string]: any }?): any
			const propSigs: { [string]: any } = {}
			const children: { any } = {}
			const childAdded = Helpers.fakeSignal()
			const childRemoved = Helpers.fakeSignal()
			const descAdded = Helpers.fakeSignal()
			const descRemoved = Helpers.fakeSignal()
			const ancestryChanged = Helpers.fakeSignal()
			const obj: any = {
				ClassName = className,
				Name = name,
				Visible = true,
				Enabled = true,
				ChildAdded = childAdded,
				ChildRemoved = childRemoved,
				DescendantAdded = descAdded,
				DescendantRemoving = descRemoved,
				AncestryChanged = ancestryChanged,
				IsA = function(_, cls: string): boolean
					if cls == className then
						return true
					end
					if className == "TextButton" and (cls == "GuiButton" or cls == "GuiObject") then
						return true
					end
					if className == "Frame" and cls == "GuiObject" then
						return true
					end
					if className == "ScreenGui" and cls == "LayerCollector" then
						return true
					end
					return false
				end,
				GetPropertyChangedSignal = function(_, prop: string)
					if propSigs[prop] == nil then
						propSigs[prop] = Helpers.fakeSignal()
					end
					return propSigs[prop]
				end,
				FindFirstChild = function(_, target: string)
					for _, c in children do
						if c.Name == target then
							return c
						end
					end
					return nil
				end,
				FindFirstChildOfClass = function(_, cls: string)
					for _, c in children do
						if c:IsA(cls) then
							return c
						end
					end
					return nil
				end,
				FindFirstAncestorOfClass = function(self, cls: string)
					local cur = self.Parent
					while cur ~= nil do
						if cur:IsA(cls) then
							return cur
						end
						cur = cur.Parent
					end
					return nil
				end,
				GetDescendants = function(self)
					const out: { any } = {}
					const function visit(node: any)
						for _, c in node._children do
							table.insert(out, c)
							visit(c)
						end
					end
					visit(self)
					return out
				end,
				_children = children,
				_propSigs = propSigs,
			}
			if extra ~= nil then
				for k, v in extra do
					obj[k] = v
				end
			end
			obj._addChild = function(child: any)
				child.Parent = obj
				table.insert(children, child)
				childAdded:Fire(child)
				local cur: any = obj
				while cur ~= nil do
					cur.DescendantAdded:Fire(child)
					cur = cur.Parent
				end
			end
			return obj
		end

		const player = makeNode("Player", "LocalPlayer")
		const playerGui = makeNode("PlayerGui", "PlayerGui")
		player._addChild(playerGui)

		-- Start watching BEFORE PlayerScripts exists.
		touchSeam.watchPlayer(player)
		expect.eq(touchSeam.trackedBindingCount(), 0, "no bindings tracked initially")

		-- Build ScreenGui -> intermediate Frame -> TextButton for UIButton.
		const screen = makeNode("ScreenGui", "ControlsGui")
		const holder = makeNode("Frame", "Holder")
		const button = makeNode("TextButton", "ActionButton")
		screen._addChild(holder)
		holder._addChild(button)
		playerGui._addChild(screen)

		-- Late PlayerScripts arrives with a pre-populated InputBinding pointing to `button`.
		const playerScripts = makeNode("Folder", "PlayerScripts")
		const binding = makeNode("InputBinding", "JumpBinding", { UIButton = button })
		-- Make typeof(button) == "Instance" check pass via Compat? Note readBindingUIButton checks typeof(button) == "Instance".
		-- In headless Luau, typeof(table) == "table", so test both PlayerScripts binding discovery and ancestor visibility via simEnv!
		playerScripts._addChild(binding)
		player._addChild(playerScripts)

		expect.eq(
			touchSeam.trackedBindingCount(),
			1,
			"late PlayerScripts arrival attaches watchBindingRoot and discovers InputBinding"
		)
		touchSeam.reset()

		-- Now verify watchBindingButton connects ancestor GuiObject.Visible using simEnv Instance objects.
		const simEnv = Helpers.sert.env.new({
			isClient = true,
			signalBehavior = "Immediate",
			datatypes = Helpers.Compat,
		})
		const ok, err = pcall(function()
			const realScreen = simEnv.Instance.new("ScreenGui")
			const realHolder = simEnv.Instance.new("Frame")
			const realButton = simEnv.Instance.new("TextButton")
			realHolder.Parent = realScreen
			realButton.Parent = realHolder
			realScreen.Parent = simEnv.LocalPlayer.PlayerGui

			const p2 = makeNode("Player", "LocalPlayer2")
			const pg2 = makeNode("PlayerGui", "PlayerGui")
			p2._addChild(pg2)
			touchSeam.watchPlayer(p2)

			const ps2 = makeNode("Folder", "PlayerScripts")
			const b2 = makeNode("InputBinding", "ShootBinding", { UIButton = realButton })
			ps2._addChild(b2)
			p2._addChild(ps2)
			expect.eq(touchSeam.trackedBindingCount(), 1, "simEnv binding discovered under late PlayerScripts")

			const verBefore = touchSeam.version()
			realHolder.Visible = false
			expect(touchSeam.version() > verBefore, "hiding intermediate ancestor Frame bumps TouchControls version")
			const verHidden = touchSeam.version()
			realHolder.Visible = true
			expect(touchSeam.version() > verHidden, "showing intermediate ancestor Frame bumps TouchControls version")

			touchSeam.reset()
			realScreen:Destroy()
		end)
		simEnv:shutdown()
		if not ok then
			error(err, 0)
		end
	end
)

ptest("touch controls · hiding an intermediate ancestor Frame updates InputBinding UIButton areas", function()
	const okBind, binding = pcall(Instance.new, "InputBinding" :: any)
	if not okBind then
		return
	end
	const stage = Helpers.stage()
	const gui = Helpers.screen("FluxPrimitives.TouchAncestorVisSpec")
	const holder = Instance.new("Frame")
	holder.Size = UDim2.fromOffset(200, 200)
	holder.Parent = gui
	const btn = Instance.new("TextButton")
	btn.Position = UDim2.fromOffset(20, 20)
	btn.Size = UDim2.fromOffset(60, 60)
	btn.Parent = holder

	const okAssign = pcall(function()
		(binding :: any).UIButton = btn
	end)
	if not okAssign then
		binding:Destroy()
		gui:Destroy()
		return
	end
	binding.Parent = stage
	const areas = TouchControls.areasFor()
	settle()
	expect(#areas:get() >= 1, "mounted InputBinding UIButton area is reported")

	holder.Visible = false
	settle()
	expect.eq(#areas:get(), 0, "hiding intermediate ancestor Frame hides InputBinding UIButton area")

	holder.Visible = true
	settle()
	expect(#areas:get() >= 1, "showing intermediate ancestor Frame restores InputBinding UIButton area")

	areas:Destroy()
	binding:Destroy()
	gui:Destroy()
end)

ptest("touch controls · stops following the player's bindings once the last areas node is destroyed", function()
	const okBind, binding = pcall(Instance.new, "InputBinding" :: any)
	if not okBind then
		return
	end
	const seam = Testing.seam("TouchControls")
	seam.reset()
	binding.Parent = Helpers.stage()
	const first, second = TouchControls.areasFor(), TouchControls.areasFor()
	expect(seam.trackedBindingCount() >= 1, "followed while a node is alive")
	first:Destroy()
	expect(seam.trackedBindingCount() >= 1, "and while another still is")
	second:Destroy()
	expect.eq(seam.trackedBindingCount(), 0)

	const scope = Flux.scope(function()
		TouchControls.areasFor()
	end)
	expect(seam.trackedBindingCount() >= 1, "a later node follows them again")
	scope:Destroy()
	expect.eq(seam.trackedBindingCount(), 0, "a scope's teardown counts too")

	TouchControls.areasNow()
	TouchControls.areasFor():Destroy()
	expect(seam.trackedBindingCount() >= 1, "a caller that polls doesn't scan again on each read")
	seam.reset()
	binding:Destroy()
end)

ptest("touch controls · InputBinding UIButton in ScreenInsets.None uses GuiInset origin consistently", function()
	const okBind, binding = pcall(Instance.new, "InputBinding" :: any)
	if not okBind then
		return
	end
	const stage = Helpers.stage()
	const gui = Helpers.screen("FluxPrimitives.TouchInsetSpec", { ignoreInset = true })
	gui.ScreenInsets = Enum.ScreenInsets.None
	const btn = Instance.new("TextButton")
	btn.Position = UDim2.fromOffset(40, 80)
	btn.Size = UDim2.fromOffset(60, 60)
	btn.Parent = gui

	const okAssign = pcall(function()
		(binding :: any).UIButton = btn
	end)
	if not okAssign then
		binding:Destroy()
		gui:Destroy()
		return
	end
	binding.Parent = stage
	const areas = TouchControls.areasFor()
	settle()
	const list = areas:get()
	expect(#list >= 1, "mounted InputBinding UIButton area is reported")
	const corner = TouchControls.origin()
	local matched = false
	for _, area in list do
		if
			math.abs(area.left - (btn.AbsolutePosition.X + corner.X)) <= 1
			and math.abs(area.top - (btn.AbsolutePosition.Y + corner.Y)) <= 1
		then
			matched = true
			break
		end
	end
	expect.eq(
		matched,
		true,
		"InputBinding UIButton area adds GuiInset corner even when IgnoreGuiInset/ScreenInsets.None"
	)

	areas:Destroy()
	binding:Destroy()
	gui:Destroy()
end)
