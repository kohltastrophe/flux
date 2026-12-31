--!nonstrict
local Helpers
if game ~= nil then
	Helpers =
		require(game:GetService("ReplicatedStorage"):WaitForChild("FluxPrimitives.unit"):WaitForChild("Helpers")) :: any
else
	Helpers = require("./Helpers")
end
const Compat = Helpers.Compat
const Testing = Helpers.Testing
const Enum = Compat.Enum
const InputSeam = Testing.seam("Input")
const HotkeysSeam = Testing.seam("Hotkeys")

const Flux = Helpers.Flux
const FluxPrimitives = Helpers.FluxPrimitives

const test = Helpers.test
const ctest = Helpers.ctest
const ptest = Helpers.ptest
const expect = Helpers.expect

const Hotkeys = FluxPrimitives.Hotkeys

const function keyCodeFor(name: string?): any
	if name == nil then
		return nil
	end
	const ok, item = pcall(function()
		return (Enum.KeyCode :: any)[name]
	end)
	return if ok and item ~= nil then item else { Name = name }
end

const function makeInput(text: string, gamepad: boolean?)
	const modifiers = { ctrl = false, shift = false, alt = false, meta = false }
	const parts = string.split(text, "+")
	for index = 1, #parts - 1 do
		modifiers[string.lower(parts[index])] = true
	end
	return {
		UserInputType = if gamepad then Enum.UserInputType.Gamepad1 else Enum.UserInputType.Keyboard,
		KeyCode = keyCodeFor(parts[#parts]),
		IsModifierKeyDown = function(_, mod: any): boolean
			if mod == Enum.ModifierKey.Ctrl then
				return modifiers.ctrl
			elseif mod == Enum.ModifierKey.Shift then
				return modifiers.shift
			elseif mod == Enum.ModifierKey.Alt then
				return modifiers.alt
			elseif mod == Enum.ModifierKey.Meta then
				return modifiers.meta
			end
			return false
		end,
	}
end

const function press(text: string, processed: boolean?, gamepad: boolean?)
	InputSeam.dispatchBegan(makeInput(text, gamepad), processed == true, nil)
end

test("hotkeys · reads combos and labels them", function()
	const combo = Hotkeys.parse("Ctrl+Shift+k")
	expect.eq(combo.key, "K")
	expect.eq({ combo.ctrl, combo.shift, combo.alt, combo.meta, combo.mod }, { true, true, false, false, false })
	expect.eq(Hotkeys.parse(" alt + F5 ").alt, true, "spaces around the parts")
	expect.eq(Hotkeys.parse("Cmd+Option+Esc").key, "Escape")
	expect.eq(Hotkeys.parse("Cmd+Option+Esc").meta, true)
	expect.eq(Hotkeys.parse("Mod+1").mod, true)
	expect.eq(Hotkeys.parse("Mod+1").key, "One")
	expect.eq(Hotkeys.parse("'").key, "Quote")
	expect.eq(Hotkeys.parse("Ctrl++").key, "Plus", "the plus key")
	expect.eq(Hotkeys.parse("+").key, "Plus")
	const gamepad = Hotkeys.parse("ButtonL1+ButtonA")
	expect.eq(gamepad.held, { "ButtonL1" })
	expect.eq(gamepad.key, "ButtonA")
	expect.throws(function()
		Hotkeys.parse("Ctrl++K")
	end, "empty key")

	expect.eq(Hotkeys.label("shift+ctrl+k"), "Ctrl+Shift+K", "modifiers in a fixed order")
	expect.eq(Hotkeys.label("Alt+Enter"), "Alt+Enter")
	expect.eq(Hotkeys.label("Return"), "Enter")
	expect.eq(Hotkeys.label("Ctrl+Quote"), "Ctrl+'")
	expect.eq(Hotkeys.label("Mod+Slash"), "Ctrl+/")
	expect.eq(Hotkeys.label("Meta+Del"), "Meta+Del")
	expect.eq(Hotkeys.label("ButtonL1+ButtonA"), "LB+A")
	expect.eq(Hotkeys.label(Hotkeys.parse("PageDown")), "PgDn")
	expect.eq(Hotkeys.label("LeftAlt"), "Left Alt", "a modifier key on its own says which")
	expect.eq(Hotkeys.label("Ctrl+RightShift"), "Ctrl+Right Shift")
end)

ctest("hotkeys · unknown keys are refused, and key names ignore case", function()
	expect.eq(Hotkeys.parse("ctrl+f5").key, "F5")
	expect.eq(Hotkeys.parse("buttonx").key, "ButtonX")
	expect.eq(Hotkeys.parse("leftshift").key, "LeftShift")
	expect.throws(function()
		Hotkeys.parse("Ctrl+Nope")
	end, 'unknown key "Nope"')
end)

test("hotkeys · a binding's callback runs in the contexts it was bound in", function()
	const ctx = Flux.context("default")
	const seen = {}
	const binding = ctx:provide("page", function()
		return Hotkeys.bind("Ctrl+K", function()
			table.insert(seen, ctx:get())
		end)
	end)
	press("Ctrl+K")
	Hotkeys.trigger("Ctrl+K")
	expect.eq(seen, { "page", "page" }, "a key press and a trigger both read the bound-in value")
	binding:Destroy()
end)

test("hotkeys · a binding fires on its combo with exactly its modifiers", function()
	const log = {}
	const function note(name)
		return function(input)
			table.insert(log, if input then `{name}:{input.KeyCode.Name}` else `{name}:triggered`)
		end
	end
	const search = Hotkeys.bind("Ctrl+K", note("search"))
	const delete = Hotkeys.bind({ "Delete", "Backspace" }, note("delete"))
	const any = Hotkeys.bind("Mod+S", note("save"))
	expect(table.isfrozen(search.combos))
	expect(table.isfrozen(search.combos[1]))
	expect(table.isfrozen(search.combos[1].held))
	expect.eq(Hotkeys.count(), 3)

	press("Ctrl+K")
	press("K")
	press("Ctrl+Shift+K")
	press("Alt+K")
	expect.eq(log, { "search:K" }, "exact modifiers only")
	press("Delete")
	press("Backspace")
	press("Shift+Delete")
	expect.eq(log, { "search:K", "delete:Delete", "delete:Backspace" }, "a list binds each combo")
	press("Ctrl+S")
	press("Meta+S")
	press("S")
	expect.eq(#log, 5, "Mod is Ctrl or Meta")
	InputSeam.dispatchBegan({ UserInputType = Enum.UserInputType.MouseMovement, KeyCode = nil } :: any, false, nil)
	expect.eq(#log, 5, "input without a key is ignored")

	expect.eq(Hotkeys.trigger("Ctrl+K"), true)
	expect.eq(log[6], "search:triggered")
	expect.eq(Hotkeys.trigger("Ctrl+J"), false, "nothing bound")
	expect.eq(Hotkeys.trigger("Mod+K"), false, "Mod+K trigger does not misfire a Ctrl+K-only binding")
	expect.eq(Hotkeys.trigger("Ctrl+S"), true, "Mod answers to Ctrl")

	expect.eq(Hotkeys.matches("Ctrl+K", makeInput("Ctrl+K")), true, "one input judged on its own")
	expect.eq(Hotkeys.matches("Ctrl+K", makeInput("Ctrl+Shift+K")), false)
	expect.eq(Hotkeys.matches(Hotkeys.parse("Mod+S"), makeInput("Meta+S")), true)
	expect.eq(
		Hotkeys.matches("K", { UserInputType = Enum.UserInputType.Keyboard, KeyCode = nil }),
		false,
		"input without a key"
	)
	HotkeysSeam.setDown("ButtonL1", true)
	expect.eq(Hotkeys.matches("ButtonL1+ButtonA", makeInput("ButtonA", true)), true)
	HotkeysSeam.setDown("ButtonL1", nil)
	expect.eq(Hotkeys.matches("ButtonL1+ButtonA", makeInput("ButtonA", true)), false, "LB isn't held")
	expect.eq(#log, 7, "matching fires nothing")

	search:Destroy()
	search:Destroy()
	press("Ctrl+K")
	expect.eq(#log, 7, "a destroyed binding is gone")
	delete:Destroy()
	any:Destroy()
	expect.eq(Hotkeys.count(), 0)
end)

test("hotkeys · typing, handled input, when, priority and the newest binding", function()
	const log = {}
	const focused = Flux.signal(false)
	const page = Flux.signal("home")
	const scope = Flux.scope(function()
		Hotkeys.bind("Escape", function()
			table.insert(log, "base")
		end)
		Hotkeys.bind("Escape", function()
			table.insert(log, "window")
		end, { when = focused })
		Hotkeys.bind("F", function()
			table.insert(log, "find")
		end, {
			when = function()
				return page:get() == "logs"
			end,
		})
		Hotkeys.bind("Slash", function()
			table.insert(log, "slash")
		end, { typing = true })
		Hotkeys.bind("Tab", function()
			table.insert(log, "tab")
		end, { processed = true })
	end)

	press("Escape")
	expect.eq(log, { "base" }, "an inactive binding doesn't count")
	focused:set(true)
	press("Escape")
	expect.eq(log, { "base", "window" }, "the newest active binding wins, alone")
	press("F")
	page:set("logs")
	press("F")
	expect.eq(log, { "base", "window", "find" }, "when may be a function")

	InputSeam.setTyping(true)
	press("Escape")
	press("F")
	press("Slash")
	expect.eq(log, { "base", "window", "find", "slash" }, "only typing = true fires while typing")
	table.remove(log)
	press("Escape", true)
	press("Tab", true)
	press("Slash", true)
	expect.eq(log, { "base", "window", "find", "slash" }, "Roblox marks every key handled while a TextBox has focus")
	InputSeam.setTyping(false)
	press("Escape", true)
	press("Slash", true)
	press("Tab", true)
	expect.eq(log, { "base", "window", "find", "slash", "tab" }, "handled input needs processed = true")

	const urgent = Hotkeys.bind("Escape", function()
		table.insert(log, "urgent")
	end, { priority = 10 })
	Hotkeys.bind("Escape", function()
		table.insert(log, "newest")
	end)
	press("Escape")
	expect.eq(log[#log], "urgent", "priority beats the newest")
	urgent:Destroy()
	press("Escape")
	expect.eq(log[#log], "newest")

	scope:Destroy()
	expect.eq(Hotkeys.count(), 1, "bindings end with their scope")
end)

test("hotkeys · gamepad combos hold buttons and ignore keyboard modifiers", function()
	const log = {}
	Hotkeys.bind("ButtonL1+ButtonA", function()
		table.insert(log, "combo")
	end)
	Hotkeys.bind("ButtonY", function()
		table.insert(log, "menu")
	end)
	press("ButtonA", false, true)
	expect.eq(log, {}, "LB isn't held")
	HotkeysSeam.setDown("ButtonL1", true)
	press("ButtonA", false, true)
	expect.eq(log, { "combo" })
	press("Shift+ButtonY", false, true)
	expect.eq(log, { "combo", "menu" }, "keyboard modifiers don't matter to a gamepad")
end)

test("hotkeys · a modifier key can be bound on its own", function()
	const log = {}
	Hotkeys.bind("LeftShift", function()
		table.insert(log, "shift")
	end)
	Hotkeys.bind("Ctrl+LeftAlt", function()
		table.insert(log, "ctrl alt")
	end)
	press("Shift+LeftShift")
	press("Ctrl+Alt+LeftAlt")
	press("Alt+LeftAlt")
	expect.eq(log, { "shift", "ctrl alt" })
end)

test("hotkeys · described bindings keep Mod and Ctrl distinct in Hotkeys.list()", function()
	const open = Flux.signal(false)
	Hotkeys.bind("Ctrl+K", function() end, { description = "Search", group = "General" })
	Hotkeys.bind("Ctrl+K", function() end, { description = "Search logs", group = "Logs", when = open })
	Hotkeys.bind({ "Delete", "Backspace" }, function() end, { description = "Delete", group = "Explorer" })
	Hotkeys.bind("F1", function() end)
	const entries = Hotkeys.list()
	expect.eq(entries, {
		{ label = "Backspace", combo = "Backspace", description = "Delete", group = "Explorer", active = true },
		{ label = "Del", combo = "Delete", description = "Delete", group = "Explorer", active = true },
		{ label = "Ctrl+K", combo = "Ctrl+K", description = "Search", group = "General", active = true },
	}, "each combo once, the one a press fires; undescribed bindings left out")
	open:set(true)
	expect.eq(
		Hotkeys.list()[3],
		{ label = "Ctrl+K", combo = "Ctrl+K", description = "Search logs", group = "Logs", active = true }
	)

	Hotkeys.bind("Mod+K", function() end, { description = "Palette", group = "Logs" })
	const logs = {}
	for _, entry in Hotkeys.list() do
		if entry.group == "Logs" then
			table.insert(logs, entry.combo)
		end
	end
	expect.eq(#logs, 2, "Mod+K and Ctrl+K stay distinct in list")
	expect.eq(logs[1], "Ctrl+K")
	expect.eq(logs[2], "Mod+K")

	Hotkeys.bind("ButtonL1+ButtonA", function() end, { description = "Menu", group = "Gamepad" })
	const gamepad = Hotkeys.list()[3]
	expect.eq(
		{ gamepad.label, gamepad.combo },
		{ "LB+A", "ButtonL1+ButtonA" },
		"a label can't be parsed back; combo can"
	)

	Testing.reset()
	expect.eq(Hotkeys.list(), {})
end)

test("hotkeys · nothing fires while suspended", function()
	const log = {}
	Hotkeys.bind("Ctrl+K", function()
		table.insert(log, "k")
	end, { typing = true, processed = true })
	const resume = Hotkeys.suspend()
	const again = Hotkeys.suspend()
	expect.eq(Hotkeys.suspended(), true)
	press("Ctrl+K")
	expect.eq(Hotkeys.trigger("Ctrl+K"), false, "trigger is held back too")
	resume()
	resume()
	press("Ctrl+K")
	expect.eq(log, {}, "a resume counts once, and the other suspension still holds")
	again()
	expect.eq(Hotkeys.suspended(), false)
	press("Ctrl+K")
	expect.eq(Hotkeys.trigger("Ctrl+K"), true)
	expect.eq(log, { "k", "k" })

	const envScope = Flux.scope(function()
		Hotkeys.suspend()
		expect.eq(Hotkeys.suspended(), true)
	end)
	envScope:Destroy()
	expect.eq(Hotkeys.suspended(), false, "scoped suspend resumes on teardown")
	expect.eq(Hotkeys.typing(), false)
	InputSeam.setTyping(true)
	expect.eq(Hotkeys.typing(), true)
	InputSeam.setTyping(nil)
	expect.eq(Hotkeys.image("ButtonA"), nil, "headless image returns nil")
	expect.throws(function()
		Hotkeys.parse("")
	end, "empty key")
end)

test("hotkeys · a combo written back as a string reads the same", function()
	for _, combo in { "Shift+Ctrl+K", "Mod+Enter", "Cmd+Alt+'", "Ctrl++", "ButtonL1+ButtonA", "Esc", "F5" } do
		const parsed = Hotkeys.parse(combo)
		const written = Hotkeys.format(parsed)
		expect.eq(Hotkeys.parse(written), parsed, combo)
	end
	expect.eq(Hotkeys.format(Hotkeys.parse("shift+ctrl+alt+meta+k")), "Ctrl+Alt+Shift+Meta+K")
	expect.eq(Hotkeys.format(Hotkeys.parse("Mod+Enter")), "Mod+Return")
	expect.eq(Hotkeys.format(Hotkeys.parse("Ctrl++")), "Ctrl+Plus")
end)

ptest("hotkeys · Roblox's input: bindings, typing and cleanup", function()
	const before = Hotkeys.count()
	local fired = 0
	const scope = Flux.scope(function()
		Hotkeys.bind("Ctrl+Shift+F12", function()
			fired += 1
		end, { description = "A test binding" })
	end)
	expect.eq(Hotkeys.count(), before + 1)
	expect.eq(Hotkeys.trigger("Shift+Ctrl+F12"), true)
	expect.eq(fired, 1)
	local found = false
	for _, entry in Hotkeys.list() do
		if entry.label == "Ctrl+Shift+F12" then
			found = entry.description == "A test binding" and entry.active
		end
	end
	expect.eq(found, true, "listed")

	const gui = Helpers.screen("FluxPrimitives.HotkeysSpec")
	const box = Instance.new("TextBox")
	box.Size = UDim2.fromOffset(200, 40)
	box.Parent = gui
	expect.eq(Hotkeys.typing(), false)
	box:CaptureFocus()
	Helpers.drain()
	expect.eq(Hotkeys.typing(), true, "a focused TextBox is typing")
	box:ReleaseFocus()
	Helpers.drain()
	expect.eq(Hotkeys.typing(), false)
	gui:Destroy()

	scope:Destroy()
	expect.eq(Hotkeys.count(), before, "gone with its scope")
	expect.eq(Hotkeys.trigger("Ctrl+Shift+F12"), false)
end)

ctest("hotkeys · LayerCollector targets and LayerHost roots coexist with global UserInputService bindings", function()
	const LogService = game:GetService("LogService")
	const errors = {}
	const connection = LogService.MessageOut:Connect(function(message, kind)
		if kind == Enum.MessageType.MessageError then
			table.insert(errors, message)
		end
	end)

	const gui = Helpers.screen("FluxPrimitives.HotkeysLayerSpec")
	const part = Instance.new("Part")
	part.Name = "HotkeysSurfaceHost"
	part.Parent = workspace
	const surfaceGui = Instance.new("SurfaceGui")
	surfaceGui.Name = "HotkeysSurface"
	surfaceGui.Parent = part

	const panel = Instance.new("Frame")
	panel.Name = "Panel"
	panel.Size = UDim2.fromOffset(200, 120)
	panel.Parent = gui

	const before = Hotkeys.count()
	const fired = { global = 0, target = 0, provided = 0 }
	const scope = Flux.scope(function()
		Hotkeys.bind("Ctrl+Shift+F9", function()
			fired.global += 1
		end, { description = "Global binding" })
		Hotkeys.bind("Ctrl+Shift+F10", function()
			fired.target += 1
		end, { target = panel, description = "Target binding" })
		FluxPrimitives.LayerHost.provide(panel, function()
			Hotkeys.bind("Ctrl+Shift+F11", function()
				fired.provided += 1
			end, { description = "Provided root binding" })
		end)
	end)

	expect.eq(Hotkeys.count(), before + 3, "global, target, and LayerHost.provide bindings all register")
	expect.eq(Hotkeys.trigger("Ctrl+Shift+F9"), true)
	expect.eq(Hotkeys.trigger("Ctrl+Shift+F10"), true)
	expect.eq(Hotkeys.trigger("Ctrl+Shift+F11"), true)
	expect.eq(fired, { global = 1, target = 1, provided = 1 }, "all three fire independently")

	panel.Parent = surfaceGui
	Helpers.drain()
	panel.Parent = nil
	Helpers.drain()
	panel.Parent = gui
	Helpers.drain()
	expect.eq(Hotkeys.trigger("Ctrl+Shift+F10"), true, "target binding survives LayerCollector reparenting")
	expect.eq(fired.target, 2)

	scope:Destroy()
	expect.eq(Hotkeys.count(), before, "all bindings tear down cleanly with their scope")
	expect.eq(Hotkeys.trigger("Ctrl+Shift+F9"), false)
	expect.eq(Hotkeys.trigger("Ctrl+Shift+F10"), false)
	expect.eq(Hotkeys.trigger("Ctrl+Shift+F11"), false)

	connection:Disconnect()
	gui:Destroy()
	part:Destroy()
	expect.eq(errors, {}, "zero runtime errors across LayerCollector reparenting and teardown")
end)

test("hotkeys · headless key casing, target PluginGui isolation, and Destroying cleanup", function()
	expect.eq(Hotkeys.parse("ctrl+k").key, "K")
	expect.eq(Hotkeys.parse("escape").key, "Escape")

	const guiA: any = {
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
	const guiB: any = {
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
	const function makeTarget(pluginGui: any)
		return {
			Parent = pluginGui,
			AncestryChanged = Helpers.fakeSignal(),
			Destroying = Helpers.fakeSignal(),
			IsA = function()
				return false
			end,
			FindFirstAncestorWhichIsA = function(self, cls: string)
				return if cls == "PluginGui" then self.Parent else nil
			end,
		}
	end

	const targetA = makeTarget(guiA)
	local hitsA, hitsGlobal = 0, 0
	const scope = Flux.scope(function()
		Hotkeys.bind("Ctrl+K", function()
			hitsA += 1
		end, { target = targetA :: any })
		Hotkeys.bind("Ctrl+J", function()
			hitsGlobal += 1
		end)
	end)

	-- Target binding inside guiA ignores input originating from guiB or nil source, and responds to guiA.
	InputSeam.dispatchBegan(makeInput("Ctrl+K"), false, guiB)
	InputSeam.dispatchBegan(makeInput("Ctrl+K"), false, nil)
	expect.eq(hitsA, 0, "target binding ignores other PluginGui and global events")
	InputSeam.dispatchBegan(makeInput("Ctrl+K"), false, guiA)
	expect.eq(hitsA, 1, "target binding fires for its hosting PluginGui")

	-- Global binding without target stays active across PluginGui and nil sources.
	InputSeam.dispatchBegan(makeInput("Ctrl+J"), false, guiA)
	expect.eq(hitsGlobal, 1)
	InputSeam.dispatchBegan(makeInput("Ctrl+J"), false, nil)
	expect.eq(hitsGlobal, 2)

	-- Target Destroying automatically removes binding without waiting for scope teardown.
	const before = Hotkeys.count()
	targetA.Destroying:Fire()
	expect.eq(Hotkeys.count(), before - 1, "target Destroying drops hotkey binding")

	scope:Destroy()
	guiA.Destroying:Fire()
	guiB.Destroying:Fire()
end)

test(
	"hotkeys · target childFrame normalizes to enclosing PluginGui, hears sibling controls, and tracks reparenting",
	function()
		const LayerHost = FluxPrimitives.LayerHost
		const function makePluginGui()
			const descendants: { any } = {}
			const gui: any = {
				WindowFocusReleased = Helpers.fakeSignal(),
				DescendantAdded = Helpers.fakeSignal(),
				DescendantRemoving = Helpers.fakeSignal(),
				AncestryChanged = Helpers.fakeSignal(),
				Destroying = Helpers.fakeSignal(),
				IsA = function(_, cls: string)
					return cls == "PluginGui" or cls == "LayerCollector"
				end,
				GetDescendants = function()
					return table.clone(descendants)
				end,
			}
			const function addControl(className: string): any
				const ctrl = {
					ClassName = className,
					Parent = gui,
					InputBegan = Helpers.fakeSignal(),
					InputEnded = Helpers.fakeSignal(),
					AncestryChanged = Helpers.fakeSignal(),
					Destroying = Helpers.fakeSignal(),
					IsA = function(_, cls: string)
						return cls == className
							or cls == "GuiObject"
							or (className == "TextButton" and cls == "GuiButton")
					end,
					FindFirstAncestorWhichIsA = function(self, cls: string)
						return if cls == "PluginGui" then self.Parent else nil
					end,
				}
				table.insert(descendants, ctrl)
				return ctrl
			end
			return gui, addControl
		end

		const guiA, addA = makePluginGui()
		const guiB, addB = makePluginGui()
		const childFrame = addA("Frame")
		const siblingBtnA = addA("TextButton")
		const siblingBtnB = addB("TextButton")

		local targetHits = 0
		const binding = Hotkeys.bind("Ctrl+K", function()
			targetHits += 1
		end, { target = childFrame })

		-- Keypress fired on a sibling control in the same PluginGui reaches the childFrame-targeted hotkey.
		siblingBtnA.InputBegan:Fire(makeInput("Ctrl+K"), false)
		expect.eq(targetHits, 1, "sibling control keypress in same PluginGui triggers target hotkey")

		-- Keypress in another PluginGui is ignored.
		Helpers.drain()
		siblingBtnB.InputBegan:Fire(makeInput("Ctrl+K"), false)
		expect.eq(targetHits, 1, "other PluginGui remains isolated")

		-- Reparenting childFrame from guiA to guiB switches the watched PluginGui cleanly.
		childFrame.Parent = guiB
		childFrame.AncestryChanged:Fire()
		Helpers.drain()
		siblingBtnA.InputBegan:Fire(makeInput("Ctrl+K"), false)
		expect.eq(targetHits, 1, "previous PluginGui is unwatched after reparenting")
		Helpers.drain()
		siblingBtnB.InputBegan:Fire(makeInput("Ctrl+K"), false)
		expect.eq(targetHits, 2, "new PluginGui sibling control triggers target hotkey after reparenting")

		binding:Destroy()
		Helpers.drain()
		siblingBtnB.InputBegan:Fire(makeInput("Ctrl+K"), false)
		expect.eq(targetHits, 2, "unbinding cleans up PluginGui watch and AncestryChanged listener")

		-- LayerHost.root pointing at a childFrame inside a PluginGui also normalizes to the enclosing PluginGui.
		childFrame.Parent = guiA
		LayerHost.root:set(childFrame)
		local globalHits = 0
		const globalBinding = Hotkeys.bind("Ctrl+M", function()
			globalHits += 1
		end)
		Flux.flush()
		Helpers.drain()
		siblingBtnA.InputBegan:Fire(makeInput("Ctrl+M"), false)
		expect.eq(globalHits, 1, "LayerHost.root childFrame normalizes to enclosing PluginGui")

		globalBinding:Destroy()
		LayerHost.root:set(nil)
		guiA.Destroying:Fire()
		guiB.Destroying:Fire()
	end
)

test("hotkeys · snapshots bucket across when-triggered bind/destroy in dispatch and trigger", function()
	local firedA, firedB, firedC = 0, 0, 0
	local handleA: any = nil
	local destroyTarget = false

	const whenB = function(): boolean
		if destroyTarget and handleA ~= nil then
			handleA:Destroy()
			handleA = nil
		end
		return false
	end

	-- Bind A, B, C on the same key; destroying A during B's `when` swaps C into A's slot in bucket.
	handleA = Hotkeys.bind("Ctrl+K", function()
		firedA += 1
	end, {
		when = function()
			return false
		end,
	})
	const handleB = Hotkeys.bind("Ctrl+K", function()
		firedB += 1
	end, { when = whenB })
	const handleC = Hotkeys.bind("Ctrl+K", function()
		firedC += 1
	end)

	destroyTarget = true
	press("Ctrl+K")
	expect.eq(firedA, 0)
	expect.eq(firedB, 0)
	expect.eq(firedC, 1, "dispatch visits swapped tail record C after B destroys A")

	handleB:Destroy()
	handleC:Destroy()

	-- Repeat for Hotkeys.trigger: destroying A during B's `when` must not skip swapped C, and must not fire destroyed A.
	firedA, firedB, firedC = 0, 0, 0
	destroyTarget = false
	local trigA: any = nil
	trigA = Hotkeys.bind("Ctrl+L", function()
		firedA += 1
	end, { priority = 1 })
	const trigB = Hotkeys.bind("Ctrl+L", function()
		firedB += 1
	end, {
		priority = 2,
		when = function()
			if destroyTarget and trigA ~= nil then
				trigA:Destroy()
				trigA = nil
			end
			return false
		end,
	})
	const trigC = Hotkeys.bind("Ctrl+L", function()
		firedC += 1
	end)

	destroyTarget = true
	expect.eq(Hotkeys.trigger("Ctrl+L"), true, "trigger finds C even when B destroys higher-priority A mid-loop")
	expect.eq(firedA, 0, "destroyed A never fires")
	expect.eq(firedB, 0)
	expect.eq(firedC, 1, "swapped tail record C fires in Hotkeys.trigger")

	trigB:Destroy()
	trigC:Destroy()

	-- Self-destroying higher-priority `when` returning true must not clobber surviving lower-priority `best`/`found`.
	local survFired, selfFired = 0, 0
	const survHandle = Hotkeys.bind("Ctrl+M", function()
		survFired += 1
	end, { priority = 1 })
	local selfHandle: any = nil
	selfHandle = Hotkeys.bind("Ctrl+M", function()
		selfFired += 1
	end, {
		priority = 10,
		when = function()
			if selfHandle ~= nil then
				selfHandle:Destroy()
				selfHandle = nil
			end
			return true
		end,
	})

	press("Ctrl+M")
	expect.eq(survFired, 1, "dispatch preserves surviving binding when higher-priority when destroys itself")
	expect.eq(selfFired, 0, "self-destroyed binding does not fire in dispatch")

	selfHandle = Hotkeys.bind("Ctrl+M", function()
		selfFired += 1
	end, {
		priority = 10,
		when = function()
			if selfHandle ~= nil then
				selfHandle:Destroy()
				selfHandle = nil
			end
			return true
		end,
	})
	expect.eq(Hotkeys.trigger("Ctrl+M"), true, "trigger preserves surviving binding on self-destroy")
	expect.eq(survFired, 2)
	expect.eq(selfFired, 0)

	survHandle:Destroy()
end)

test("hotkeys · throwing when() clears dispatchScratch and never locks future dispatches", function()
	HotkeysSeam.reset()
	InputSeam.setTyping(false)

	local shouldThrow = true
	local fired = 0
	const h1 = Hotkeys.bind("Ctrl+K", function()
		fired += 1
	end, {
		priority = 10,
		when = function()
			if shouldThrow then
				error("when exploded")
			end
			return true
		end,
	})
	const h2 = Hotkeys.bind("Ctrl+K", function()
		fired += 100
	end, { priority = 1 })

	-- First dispatch throws inside holds() while dispatchScratch is borrowed (bucketLen == 2).
	InputSeam.dispatchBegan(makeInput("Ctrl+K"), false, nil)
	expect.eq(fired, 0, "throwing when() aborted the first dispatch")

	-- Subsequent dispatches must continue working cleanly with dispatchScratch released.
	shouldThrow = false
	InputSeam.dispatchBegan(makeInput("Ctrl+K"), false, nil)
	expect.eq(fired, 1, "subsequent dispatch succeeds after when() threw")

	h1:Destroy()
	h2:Destroy()
	InputSeam.setTyping(nil)
	HotkeysSeam.reset()
end)

ctest("hotkeys · unparented Instance targets ignore main-viewport input until mounted", function()
	const gui = Helpers.screen("FluxPrimitives.HotkeysUnparentedSpec")
	const panel = Instance.new("Frame")
	panel.Name = "DetachedPanel"
	panel.Parent = nil

	local hits = 0
	const binding = Hotkeys.bind("Ctrl+Shift+F8", function()
		hits += 1
	end, { target = panel })

	const ok, err = pcall(function()
		InputSeam.dispatchBegan(makeInput("Ctrl+Shift+F8"), false, nil)
		expect.eq(hits, 0, "detached Instance target ignores main-viewport input")
		expect.eq(Hotkeys.trigger("Ctrl+Shift+F8"), false, "and trigger")
		expect.eq(hits, 0)

		panel.Parent = gui
		InputSeam.dispatchBegan(makeInput("Ctrl+Shift+F8"), false, nil)
		expect.eq(hits, 1, "mounted Instance target responds to main-viewport input")
		expect.eq(Hotkeys.trigger("Ctrl+Shift+F8"), true, "and to trigger")
	end)

	binding:Destroy()
	panel:Destroy()
	gui:Destroy()
	if not ok then
		error(err, 0)
	end
end)

test("hotkeys · matches bare modifier keys cleanly", function()
	const shiftInput = makeInput("LeftShift")
	expect.eq(
		Hotkeys.matches("LeftShift", shiftInput),
		true,
		"bare LeftShift matches itself without self-modifier conflict"
	)
	expect.eq(Hotkeys.matches("Ctrl+LeftShift", shiftInput), false, "Ctrl+LeftShift still requires Ctrl")
end)

test("hotkeys · InputBinding bridge (fromBinding, formatBinding, applyBinding)", function()
	const binding: any = {
		KeyCode = Enum.KeyCode.K,
		PrimaryModifier = Enum.KeyCode.LeftControl,
		SecondaryModifier = Enum.KeyCode.LeftShift,
	}
	const combo = Hotkeys.fromBinding(binding)
	expect(combo ~= nil, "fromBinding parses KeyCode and two modifiers")
	expect.eq(combo.key, "K")
	expect.eq(combo.ctrl, true)
	expect.eq(combo.shift, true)
	expect.eq(combo.alt, false)
	expect.eq(Hotkeys.formatBinding(binding), "Ctrl+Shift+K")

	expect.eq(Hotkeys.fromBinding(nil), nil, "fromBinding returns nil for nil")
	expect.eq(Hotkeys.formatBinding(nil), nil, "formatBinding returns nil for nil")
	expect.eq(
		Hotkeys.fromBinding({ KeyCode = Enum.KeyCode.Unknown }),
		nil,
		"fromBinding returns nil for Enum.KeyCode.Unknown"
	)

	-- applyBinding mutates KeyCode/PrimaryModifier/SecondaryModifier from string or Combo
	const target: any = {
		KeyCode = Enum.KeyCode.A,
		PrimaryModifier = Enum.KeyCode.Unknown,
		SecondaryModifier = Enum.KeyCode.Unknown,
	}
	expect.eq(Hotkeys.applyBinding(target, "Ctrl+Alt+S"), true)
	expect.eq(target.KeyCode, Enum.KeyCode.S)
	expect.eq(target.PrimaryModifier, Enum.KeyCode.LeftControl)
	expect.eq(target.SecondaryModifier, Enum.KeyCode.LeftAlt)
	expect.eq(Hotkeys.formatBinding(target), "Ctrl+Alt+S")

	-- Rejects >2 modifiers or invalid combos without mutating target
	expect.eq(Hotkeys.applyBinding(target, "Ctrl+Shift+Alt+S"), false, ">2 modifiers rejected cleanly")
	expect.eq(target.KeyCode, Enum.KeyCode.S, "target unchanged on >2 modifiers")
	expect.eq(Hotkeys.applyBinding(target, "NotAKeyCombo"), false, "malformed combo rejected cleanly")
	expect.eq(target.KeyCode, Enum.KeyCode.S, "target unchanged on malformed combo")

	-- Clearing with nil resets KeyCode and modifiers to Unknown
	expect.eq(Hotkeys.applyBinding(target, nil), true)
	expect.eq(target.KeyCode, Enum.KeyCode.Unknown)
	expect.eq(target.PrimaryModifier, Enum.KeyCode.Unknown)
	expect.eq(target.SecondaryModifier, Enum.KeyCode.Unknown)
	expect.eq(Hotkeys.formatBinding(target), nil)
end)

test("hotkeys · fromBinding/applyBinding cover Right modifiers, Super/Meta, and Combo struct input", function()
	const rightMod: any = {
		KeyCode = Enum.KeyCode.S,
		PrimaryModifier = Enum.KeyCode.RightControl,
		SecondaryModifier = Enum.KeyCode.RightAlt,
	}
	const c1 = Hotkeys.fromBinding(rightMod)
	expect(c1 ~= nil)
	expect.eq(c1.ctrl, true)
	expect.eq(c1.alt, true)
	expect.eq(c1.key, "S")

	const superMod: any = {
		KeyCode = Enum.KeyCode.P,
		PrimaryModifier = Enum.KeyCode.LeftMeta,
		SecondaryModifier = Enum.KeyCode.RightShift,
	}
	const c2 = Hotkeys.fromBinding(superMod)
	expect(c2 ~= nil)
	expect.eq(c2.meta, true)
	expect.eq(c2.shift, true)

	const target: any = {
		KeyCode = Enum.KeyCode.Unknown,
		PrimaryModifier = Enum.KeyCode.Unknown,
		SecondaryModifier = Enum.KeyCode.Unknown,
	}
	expect.eq(Hotkeys.applyBinding(target, { key = "F", shift = true, mod = true }), true)
	expect.eq(target.KeyCode, Enum.KeyCode.F)
	expect.eq(Hotkeys.applyBinding(nil, "Ctrl+K"), false)
end)

test(
	"hotkeys · parse/fromBinding freeze Combo, trim is linear O(N), and bind inside effect ignores LayerHost.root",
	function()
		Testing.reset()

		-- parse and fromBinding return frozen Combo and frozen held tables.
		const parsed = Hotkeys.parse(" \t Ctrl \r + \n ButtonL1 +  K \t ")
		expect.eq(parsed.ctrl, true)
		expect.eq(parsed.held, { "ButtonL1" })
		expect.eq(parsed.key, "K")
		expect.eq(table.isfrozen(parsed), true, "Hotkeys.parse freezes returned Combo")
		expect.eq(table.isfrozen(parsed.held), true, "Hotkeys.parse freezes Combo.held")

		const fromBind = Hotkeys.fromBinding({
			KeyCode = Enum.KeyCode.A,
			PrimaryModifier = Enum.KeyCode.ButtonL1,
			SecondaryModifier = Enum.KeyCode.LeftShift,
		})
		assert(fromBind ~= nil)
		expect.eq(table.isfrozen(fromBind), true, "Hotkeys.fromBinding freezes returned Combo")
		expect.eq(table.isfrozen(fromBind.held), true, "Hotkeys.fromBinding freezes Combo.held")

		-- Linear O(N) whitespace trimming handles long whitespace inputs without catastrophic backtracking.
		const spaces = string.rep(" ", 20000)
		const padded = Hotkeys.parse(`{spaces}Ctrl{spaces}+{spaces}K{spaces}`)
		expect.eq(padded.ctrl, true)
		expect.eq(padded.key, "K")

		const targetBinding: any = {
			KeyCode = Enum.KeyCode.A,
			PrimaryModifier = Enum.KeyCode.LeftControl,
			SecondaryModifier = Enum.KeyCode.Unknown,
		}
		expect.eq(Hotkeys.applyBinding(targetBinding, spaces), true, "whitespace-only string clears binding in O(N)")
		expect.eq(targetBinding.KeyCode, Enum.KeyCode.Unknown)
		expect.eq(Hotkeys.applyBinding(targetBinding, `{spaces}Alt+G{spaces}`), true)
		expect.eq(targetBinding.KeyCode, Enum.KeyCode.G)
		expect.eq(targetBinding.PrimaryModifier, Enum.KeyCode.LeftAlt)

		-- Calling Hotkeys.bind inside a Flux.effect must not track LayerHost.root.
		const LayerHost = FluxPrimitives.LayerHost
		local effectRuns = 0
		const scope = Flux.scope(function()
			Flux.effect(function()
				effectRuns += 1
				Hotkeys.bind("Ctrl+Shift+U", function() end)
			end)
		end)
		Flux.flush()
		expect.eq(effectRuns, 1)

		LayerHost.root:set({ Name = "RootA" } :: any)
		Flux.flush()
		LayerHost.root:set({ Name = "RootB" } :: any)
		Flux.flush()
		expect.eq(effectRuns, 1, "Hotkeys.bind inside Flux.effect does not track LayerHost.root")

		scope:Destroy()
		LayerHost.root:set(nil)
		Testing.reset()
	end
)

test(
	"hotkeys · gamepad inputs reject keyboard-modifier combos and errors blame caller with [FluxPrimitives] prefix",
	function()
		Testing.reset()
		const InputSeam = Testing.seam("Input")
		const gamepadA = {
			UserInputType = Enum.UserInputType.Gamepad1,
			KeyCode = Enum.KeyCode.ButtonA,
		}

		expect.eq(Hotkeys.matches("ButtonA", gamepadA), true, "plain gamepad combo matches gamepad input")
		expect.eq(Hotkeys.matches("Ctrl+ButtonA", gamepadA), false, "Ctrl+gamepad combo rejected on gamepad input")
		expect.eq(Hotkeys.matches("Shift+ButtonA", gamepadA), false, "Shift+gamepad combo rejected on gamepad input")
		expect.eq(Hotkeys.matches("Alt+ButtonA", gamepadA), false, "Alt+gamepad combo rejected on gamepad input")
		expect.eq(Hotkeys.matches("Meta+ButtonA", gamepadA), false, "Meta+gamepad combo rejected on gamepad input")
		expect.eq(Hotkeys.matches("Mod+ButtonA", gamepadA), false, "Mod+gamepad combo rejected on gamepad input")

		local modHits, plainHits = 0, 0
		const scope = Flux.scope(function()
			Hotkeys.bind("Ctrl+ButtonA", function()
				modHits += 1
			end)
			Hotkeys.bind("Shift+ButtonA", function()
				modHits += 1
			end)
			Hotkeys.bind("Mod+ButtonA", function()
				modHits += 1
			end)
			Hotkeys.bind("ButtonA", function()
				plainHits += 1
			end)
		end)

		InputSeam.dispatchBegan(gamepadA, false, nil)
		expect.eq(modHits, 0, "selectBest rejects modifier-flagged combos on gamepad dispatch")
		expect.eq(plainHits, 1, "selectBest dispatches plain gamepad binding")
		scope:Destroy()

		-- Normalized error prefix and caller stack level across public entry points.
		const okParse, errParse = pcall(Hotkeys.parse, "")
		expect.eq(okParse, false)
		expect(
			string.find(tostring(errParse), "[FluxPrimitives] Hotkeys: empty key", 1, true) ~= nil,
			tostring(errParse)
		)
		expect(
			string.find(tostring(errParse), "Hotkeys.luau", 1, true) == nil,
			`error should blame caller: {tostring(errParse)}`
		)

		const okBind, errBind = pcall(Hotkeys.bind, "", function() end)
		expect.eq(okBind, false)
		expect(string.find(tostring(errBind), "[FluxPrimitives] Hotkeys: empty key", 1, true) ~= nil, tostring(errBind))
		expect(
			string.find(tostring(errBind), "Hotkeys.luau", 1, true) == nil,
			`bind error should blame caller: {tostring(errBind)}`
		)

		Testing.reset()
	end
)

test("hotkeys · blocks main-screen dispatch while GuiService.MenuIsOpen is true but allows PluginGui", function()
	Testing.reset()
	const InputSeam = Testing.seam("Input")
	const HotkeysSeam = Testing.seam("Hotkeys")
	local mainHits = 0
	local pluginHits = 0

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
	const pluginHost: any = {
		Parent = pluginGui,
		AncestryChanged = Helpers.fakeSignal(),
		Destroying = Helpers.fakeSignal(),
		IsA = function(_, cls: string)
			return cls == "Frame" or cls == "GuiObject"
		end,
		FindFirstAncestorWhichIsA = function(_, cls: string)
			return if cls == "PluginGui" or cls == "LayerCollector" then pluginGui else nil
		end,
	}

	const scope = Flux.scope(function()
		Hotkeys.bind("K", function()
			mainHits += 1
		end)
		Hotkeys.bind("K", function()
			pluginHits += 1
		end, { target = pluginHost })
	end)

	const pressK: any = {
		UserInputType = Enum.UserInputType.Keyboard,
		KeyCode = Enum.KeyCode.K,
	}

	HotkeysSeam.setMenuOpen(true)
	InputSeam.dispatchBegan(pressK, false, nil)
	expect.eq(mainHits, 0, "main-screen hotkey is suppressed while MenuIsOpen is true")

	Helpers.drain()
	InputSeam.dispatchBegan(pressK, false, pluginGui)
	expect.eq(pluginHits, 1, "PluginGui hotkey still fires while MenuIsOpen is true")

	HotkeysSeam.setMenuOpen(false)
	Helpers.drain()
	InputSeam.dispatchBegan(pressK, false, nil)
	expect.eq(mainHits, 1, "main-screen hotkey resumes once MenuIsOpen is false")

	scope:Destroy()
	pluginGui.Destroying:Fire()
	Testing.reset()
end)

test(
	"hotkeys · reactive combo rebinding, live Hotkeys.entries node, macOS Cmd label, and willHandle priority",
	function()
		Testing.reset()
		const comboSig = Flux.signal("Ctrl+K" :: string | { string })
		local hits = 0
		const observedCounts: { number } = {}
		local latestCombo = ""

		const scope = Flux.scope(function()
			Flux.effect(function()
				const list = Hotkeys.entries:get()
				table.insert(observedCounts, #list)
				latestCombo = if list[1] ~= nil then list[1].combo else ""
			end)
		end)
		Flux.flush()
		expect.eq(observedCounts, { 0 })

		const binding = Hotkeys.bind(comboSig, function()
			hits += 1
		end, { description = "Command palette", group = "Navigation", priority = 5 })
		Flux.flush()
		expect.eq(latestCombo, "Ctrl+K", "Hotkeys.entries updates reactively on bind")
		expect.eq(binding.combos[1].key, "K")

		press("Ctrl+K")
		expect.eq(hits, 1)

		-- Rebinding comboSig dynamically re-indexes byKey and updates binding.combos & Hotkeys.entries.
		comboSig:set("Mod+P")
		Flux.flush()
		expect.eq(binding.combos[1].key, "P", "reactive combo updates binding.combos in place")
		expect.eq(latestCombo, "Mod+P", "Hotkeys.entries reflects rebound shortcut")

		press("Ctrl+K")
		expect.eq(hits, 1, "old combo no longer fires after reactive rebind")
		press("Ctrl+P")
		expect.eq(hits, 2, "new combo fires immediately")

		-- macOS Mod label renders Cmd instead of Ctrl.
		HotkeysSeam.setMac(true)
		Flux.flush()
		expect.eq(Hotkeys.label("Mod+Slash"), "Cmd+/", "Mod renders Cmd on macOS")
		expect.eq(Hotkeys.entries:get()[1].label, "Cmd+P")
		HotkeysSeam.setMac(false)
		expect.eq(Hotkeys.label("Mod+Slash"), "Ctrl+/", "Mod renders Ctrl on non-macOS")

		-- willHandle queries active non-suspended bindings at >= minPriority.
		const escActive = Flux.signal(true)
		const escBind = Hotkeys.bind("Escape", function() end, { priority = 2, when = escActive })
		const escInput = makeInput("Escape")
		expect.eq(Hotkeys.willHandle(escInput :: any, nil, 1), true, "active priority-2 Escape matches minPriority = 1")
		expect.eq(
			Hotkeys.willHandle(escInput :: any, nil, 5),
			false,
			"priority-2 Escape does not match minPriority = 5"
		)
		escActive:set(false)
		expect.eq(Hotkeys.willHandle(escInput :: any, nil, 1), false, "inactive when = false does not match willHandle")

		escBind:Destroy()
		binding:Destroy()
		Flux.flush()
		expect.eq(latestCombo, "", "Hotkeys.entries clears when binding is destroyed")
		scope:Destroy()
		Testing.reset()
	end
)
