--!strict
--[[
	Headless performance benchmarks and connection-count diagnostics for FluxPrimitives.
	Run with: `python3 tools/sert.py --root packages/primitives bench tools/bench.luau`
	(Must NOT call `sert.test` so `sert run` never picks up benchmark entries.)
]]

const Helpers = require("../test/unit/Helpers") :: any
const fluxCompat = require("@flux/Compat") :: any

const Compat = Helpers.Compat
const Enum = Compat.Enum
const UDim2 = Compat.UDim2
const Vector2 = Compat.Vector2

const Flux = Helpers.Flux
const FluxPrimitives = Helpers.FluxPrimitives
const Testing = Helpers.Testing
const sert = Helpers.sert

const Hotkeys = FluxPrimitives.Hotkeys
const Input = FluxPrimitives.Input
const Pressable = FluxPrimitives.Pressable
const TextMeasure = FluxPrimitives.TextMeasure
const Virtualizer = FluxPrimitives.Virtualizer

const InputSeam = Testing.seam("Input")

const COMPAT_INSTANCE_STUB: any = table.freeze({})

const function withCompatInstance<T>(fn: () -> T): T
	const prev = fluxCompat.Instance
	fluxCompat.Instance = COMPAT_INSTANCE_STUB
	const ok, result = pcall(fn)
	fluxCompat.Instance = prev
	if not ok then
		error(result, 0)
	end
	return result
end

const function noop() end

-- 1. Hotkeys dispatch across 100 bindings -----------------------------------------------------------------------------

const HOTKEY_KEYS = {
	"A",
	"B",
	"C",
	"D",
	"E",
	"F",
	"G",
	"H",
	"I",
	"J",
	"K",
	"L",
	"M",
	"N",
	"O",
	"P",
	"Q",
	"R",
	"S",
	"T",
	"U",
	"V",
	"W",
	"X",
	"Y",
}
const HOTKEY_MODS = { "", "Ctrl+", "Alt+", "Shift+" }

const function makeKeyboardInput(keyName: string, ctrl: boolean, shift: boolean, alt: boolean): any
	const keyCode = (Enum.KeyCode :: any)[keyName]
	return {
		UserInputType = Enum.UserInputType.Keyboard,
		KeyCode = keyCode,
		IsModifierKeyDown = function(_: any, mod: any): boolean
			if mod == Enum.ModifierKey.Ctrl then
				return ctrl
			elseif mod == Enum.ModifierKey.Shift then
				return shift
			elseif mod == Enum.ModifierKey.Alt then
				return alt
			end
			return false
		end,
	}
end

sert.bench("hotkeys · dispatch across 100 bindings", function(b)
	Testing.reset()
	local hits = 0
	const gate = Flux.signal(true)
	const scope = Flux.scope(function()
		local index = 0
		for _, mod in HOTKEY_MODS do
			for _, keyName in HOTKEY_KEYS do
				index += 1
				const opts: any = if index % 5 == 0 then { when = gate } else nil
				Hotkeys.bind(`{mod}{keyName}`, function()
					hits += 1
				end, opts)
			end
		end
	end)
	if Hotkeys.count() ~= 100 then
		scope:Destroy()
		gate:Destroy()
		Testing.reset()
		error(`expected 100 hotkey bindings, got {Hotkeys.count()}`, 0)
	end

	const boundInput = makeKeyboardInput("Y", false, true, false)
	const unboundInput = makeKeyboardInput("Z", true, false, true)

	b:iter(function()
		InputSeam.dispatchBegan(unboundInput, false, nil)
		InputSeam.dispatchBegan(boundInput, false, nil)
		b:stopTimer()
		Flux.Clock.drain()
		b:startTimer()
	end)

	scope:Destroy()
	gate:Destroy()
	Testing.reset()
	if hits == 0 then
		error("expected bound hotkey to fire during dispatch benchmark", 0)
	end
end)

-- 2. TextMeasure.guess across 500 single-line and multi-line strings --------------------------------------------------

const TEXT_SAMPLES: { string } = table.create(500)
const TEXT_OPTIONS: { any } = table.create(500)
const OPTION_PRESETS = {
	{ size = 14 },
	{ size = 16, width = 180 },
	{ size = 18, width = 240 },
	{ size = 20 },
}

for i = 1, 500 do
	const kind = i % 4
	if kind == 0 then
		TEXT_SAMPLES[i] = `Action label #{i}`
	elseif kind == 1 then
		TEXT_SAMPLES[i] = `Longer single-line description item {i} with enough words to wrap across narrow bounds`
	elseif kind == 2 then
		TEXT_SAMPLES[i] = `First line {i}\nSecond line with details\nThird line {string.rep("a", i % 12 + 3)}`
	else
		TEXT_SAMPLES[i] = `Café résumé · entry {i}\nNaïve line {i % 9}`
	end
	TEXT_OPTIONS[i] = OPTION_PRESETS[(i % #OPTION_PRESETS) + 1]
end

sert.bench("textmeasure · guess 500 strings", function(b)
	local totalWidth = 0
	b:iter(function()
		local sum = 0
		for i = 1, 500 do
			sum += TextMeasure.guess(TEXT_SAMPLES[i], TEXT_OPTIONS[i]).X
		end
		totalWidth = sum
	end)
	TextMeasure.clear()
	Testing.reset()
	if totalWidth <= 0 then
		error("expected positive measured text width", 0)
	end
end)

-- 3. Virtualizer 10k row scroll steps (fixed & variable height over 4-deep hierarchy) ---------------------------------

const function makeHierarchyNode(parent: any, className: string): any
	return {
		Parent = parent,
		Destroying = Helpers.fakeSignal(),
		IsA = function(_: any, cls: string): boolean
			return cls == className or cls == "GuiObject" or cls == "GuiBase2d"
		end,
		FindFirstChildWhichIsA = function(): any
			return nil
		end,
	}
end

const function makeMockScroller(): (any, any, any, { any })
	const layer = {
		Parent = nil,
		Destroying = Helpers.fakeSignal(),
		IsA = function(_: any, cls: string): boolean
			return cls == "ScreenGui" or cls == "LayerCollector"
		end,
		FindFirstChildWhichIsA = function(): any
			return nil
		end,
	}
	const p1 = makeHierarchyNode(layer, "Frame")
	const p2 = makeHierarchyNode(p1, "Frame")
	const p3 = makeHierarchyNode(p2, "Frame")
	const p4 = makeHierarchyNode(p3, "Frame")
	const hierarchy = { layer, p1, p2, p3, p4 }

	const canvasPosSig = Helpers.fakeSignal()
	const windowSizeSig = Helpers.fakeSignal()
	const propSignals: { [string]: any } = {
		CanvasPosition = canvasPosSig,
		AbsoluteWindowSize = windowSizeSig,
	}

	const scroller = {
		Parent = p4,
		AutomaticCanvasSize = Enum.AutomaticSize.None,
		CanvasSize = UDim2.new(),
		CanvasPosition = Vector2.zero,
		AbsoluteWindowSize = Vector2.new(320, 480),
		AbsolutePosition = Vector2.zero,
		AbsoluteSize = Vector2.new(320, 480),
		Destroying = Helpers.fakeSignal(),
		IsA = function(_: any, cls: string): boolean
			return cls == "ScrollingFrame" or cls == "GuiObject" or cls == "GuiBase2d"
		end,
		FindFirstChildWhichIsA = function(): any
			return nil
		end,
		GetPropertyChangedSignal = function(_: any, prop: string): any
			local sig = propSignals[prop]
			if sig == nil then
				sig = Helpers.fakeSignal()
				propSignals[prop] = sig
			end
			return sig
		end,
	}

	return scroller, canvasPosSig, propSignals, hierarchy
end

const function makeMockRow(): any
	return {
		Name = "Row",
		Parent = nil :: any,
		Position = UDim2.new(),
		Size = UDim2.new(),
		Visible = false,
		Destroy = function(self: any)
			self.Parent = nil
		end,
	}
end

sert.bench("virtualizer · 10k row scroll steps", function(b)
	Testing.reset()
	const fixedScroller, fixedCanvasSig, _, fixedHierarchy = makeMockScroller()
	const varScroller, varCanvasSig, _, varHierarchy = makeMockScroller()

	const fixedView = withCompatInstance(function()
		return Virtualizer.new(fixedScroller :: any, {
			count = 10000,
			size = 32,
			overscan = 2,
			render = function(index)
				const row = makeMockRow()
				Flux.effect(function()
					row.Name = tostring(index:get())
				end)
				return row
			end,
		})
	end)
	const varView = withCompatInstance(function()
		return Virtualizer.new(varScroller :: any, {
			count = 10000,
			rowSize = function(row: number): number
				return 24 + (row % 5) * 8
			end,
			overscan = 2,
			render = function(index)
				const row = makeMockRow()
				Flux.effect(function()
					row.Name = tostring(index:get())
				end)
				return row
			end,
		})
	end)
	Flux.flush()

	const fixedMax = math.max(0, fixedView.layout:peek().total - 480)
	const varMax = math.max(0, varView.layout:peek().total - 480)
	const fixedSteps: { any } = {}
	const varSteps: { any } = {}
	const stepFractions = { 0, 0.01, 0.05, 0.15, 0.35, 0.65, 0.9, 1.0, 0.88, 0.6, 0.3, 0.12, 0.02, 0 }
	for i, frac in stepFractions do
		fixedSteps[i] = Vector2.new(0, math.floor(fixedMax * frac))
		varSteps[i] = Vector2.new(0, math.floor(varMax * frac))
	end

	local cursor = 0
	b:iter(function()
		cursor = (cursor % #stepFractions) + 1
		fixedScroller.CanvasPosition = fixedSteps[cursor]
		fixedCanvasSig:Fire()
		varScroller.CanvasPosition = varSteps[cursor]
		varCanvasSig:Fire()
	end)

	fixedView:Destroy()
	varView:Destroy()
	fixedScroller.Destroying:Fire()
	varScroller.Destroying:Fire()
	for _, node in fixedHierarchy do
		node.Destroying:Fire()
	end
	for _, node in varHierarchy do
		node.Destroying:Fire()
	end
	Flux.flush()
	Testing.reset()
end)

-- Connection-count diagnostics & benchmarks (Interact + Pressable on 500 buttons; Input.watchPluginGui on 250) --------

const function makeMockButton(): any
	return {
		InputSink = Enum.InputSink.Activate,
		AbsolutePosition = Vector2.zero,
		AbsoluteSize = Vector2.new(100, 32),
		Destroying = Helpers.fakeSignal(),
		InputBegan = Helpers.fakeSignal(),
		InputChanged = Helpers.fakeSignal(),
		InputEnded = Helpers.fakeSignal(),
		MouseEnter = Helpers.fakeSignal(),
		MouseLeave = Helpers.fakeSignal(),
		AncestryChanged = Helpers.fakeSignal(),
		Activated = Helpers.fakeSignal(),
		SecondaryActivated = Helpers.fakeSignal(),
		Focused = Helpers.fakeSignal(),
		FocusLost = Helpers.fakeSignal(),
		IsA = function(_: any, cls: string): boolean
			return cls == "TextButton" or cls == "GuiButton" or cls == "GuiObject"
		end,
		FindFirstAncestorWhichIsA = function(): any
			return nil
		end,
		IsFocused = function(): boolean
			return false
		end,
	}
end

const function makeMockPluginGuiTree(frameCount: number, buttonCount: number): (any, { any }, { any })
	const frames: { any } = table.create(frameCount)
	const buttons: { any } = table.create(buttonCount)
	const descendants: { any } = table.create(frameCount + buttonCount)

	for i = 1, frameCount do
		const frame = {
			InputBegan = Helpers.fakeSignal(),
			InputEnded = Helpers.fakeSignal(),
			IsA = function(_: any, cls: string): boolean
				return cls == "Frame" or cls == "GuiObject"
			end,
		}
		frames[i] = frame
		table.insert(descendants, frame)
	end

	for i = 1, buttonCount do
		const button = {
			InputBegan = Helpers.fakeSignal(),
			InputEnded = Helpers.fakeSignal(),
			IsA = function(_: any, cls: string): boolean
				return cls == "TextButton" or cls == "GuiButton" or cls == "GuiObject"
			end,
		}
		buttons[i] = button
		table.insert(descendants, button)
	end

	const pluginGui = {
		WindowFocusReleased = Helpers.fakeSignal(),
		DescendantAdded = Helpers.fakeSignal(),
		DescendantRemoving = Helpers.fakeSignal(),
		AncestryChanged = Helpers.fakeSignal(),
		Destroying = Helpers.fakeSignal(),
		IsA = function(_: any, cls: string): boolean
			return cls == "PluginGui" or cls == "LayerCollector"
		end,
		GetDescendants = function(): { any }
			return descendants
		end,
		GetChildren = function(): { any }
			return descendants
		end,
	}

	return pluginGui, frames, buttons
end

const BUTTON_SIGNAL_NAMES = {
	"Destroying",
	"InputBegan",
	"InputChanged",
	"InputEnded",
	"MouseEnter",
	"MouseLeave",
	"AncestryChanged",
	"Activated",
	"SecondaryActivated",
}

const function measureConnectionCounts(): {
	pressable: { [string]: number },
	pluginGui: { frames: number, buttons: number, totalDescendantConns: number, rootConns: number },
}
	Testing.reset()

	-- 1. Interact + Pressable across 500 mock buttons.
	const buttons: { any } = table.create(500)
	const pressables: { any } = table.create(500)
	for i = 1, 500 do
		buttons[i] = makeMockButton()
	end
	withCompatInstance(function(): nil
		for i = 1, 500 do
			pressables[i] = Pressable.new(buttons[i], {
				sound = false,
				haptics = false,
				onPress = noop,
			})
		end
		return nil
	end)

	const pressableCounts: { [string]: number } = { total = 0 }
	for _, sigName in BUTTON_SIGNAL_NAMES do
		local sum = 0
		for i = 1, 500 do
			sum += buttons[i][sigName]:listeners()
		end
		pressableCounts[sigName] = sum
		pressableCounts.total += sum
	end

	for i = 1, 500 do
		pressables[i]:Destroy()
		buttons[i].Destroying:Fire()
	end
	Flux.flush()

	-- 2. Input.watchPluginGui across 200 mock Frames + 50 mock TextButtons.
	const pluginGui, frames, pgButtons = makeMockPluginGuiTree(200, 50)
	const unwatch = Input.watchPluginGui(pluginGui)

	local frameConns = 0
	for _, frame in frames do
		frameConns += frame.InputBegan:listeners() + frame.InputEnded:listeners()
	end
	local buttonConns = 0
	for _, btn in pgButtons do
		buttonConns += btn.InputBegan:listeners() + btn.InputEnded:listeners()
	end
	const rootConns = pluginGui.WindowFocusReleased:listeners()
		+ pluginGui.DescendantAdded:listeners()
		+ pluginGui.DescendantRemoving:listeners()
		+ pluginGui.AncestryChanged:listeners()
		+ pluginGui.Destroying:listeners()

	unwatch()
	pluginGui.Destroying:Fire()
	Testing.reset()

	return {
		pressable = pressableCounts,
		pluginGui = {
			frames = frameConns,
			buttons = buttonConns,
			totalDescendantConns = frameConns + buttonConns,
			rootConns = rootConns,
		},
	}
end

const function reportConnectionCounts()
	const counts = measureConnectionCounts()
	const p = counts.pressable
	const g = counts.pluginGui
	print(
		string.format(
			"[bench diag] interact+pressable (500 buttons): total=%d Destroying=%d InputBegan=%d InputChanged=%d InputEnded=%d AncestryChanged=%d Activated=%d",
			p.total,
			p.Destroying,
			p.InputBegan,
			p.InputChanged,
			p.InputEnded,
			p.AncestryChanged,
			p.Activated
		)
	)
	print(
		string.format(
			"[bench diag] input.watchPluginGui (200 Frames + 50 TextButtons): totalDescendantConns=%d (frames=%d buttons=%d) rootConns=%d",
			g.totalDescendantConns,
			g.frames,
			g.buttons,
			g.rootConns
		)
	)
end

reportConnectionCounts()

sert.bench("interact+pressable · mount 500 mock buttons", function(b)
	Testing.reset()
	const buttons: { any } = table.create(500)
	for i = 1, 500 do
		buttons[i] = makeMockButton()
	end
	const handles: { any } = table.create(500)
	const prev = fluxCompat.Instance
	fluxCompat.Instance = COMPAT_INSTANCE_STUB

	const ok, err = pcall(function()
		b:iter(function()
			for i = 1, 500 do
				handles[i] = Pressable.new(buttons[i], {
					sound = false,
					haptics = false,
					onPress = noop,
				})
			end
			b:stopTimer()
			for i = 1, 500 do
				handles[i]:Destroy()
				handles[i] = nil
			end
			Flux.flush()
			b:startTimer()
		end)
	end)

	fluxCompat.Instance = prev
	for i = 1, 500 do
		if handles[i] ~= nil then
			handles[i]:Destroy()
		end
		buttons[i].Destroying:Fire()
	end
	Flux.flush()
	Testing.reset()
	if not ok then
		error(err, 0)
	end
end)

sert.bench("input · watchPluginGui 250 descendants", function(b)
	Testing.reset()
	const pluginGui = makeMockPluginGuiTree(200, 50)
	b:iter(function()
		const unwatch = Input.watchPluginGui(pluginGui)
		b:stopTimer()
		unwatch()
		b:startTimer()
	end)
	pluginGui.Destroying:Fire()
	Testing.reset()
end)

sert.bench("drag · 100 clamped pointer move steps", function(b)
	Testing.reset()
	const Drag = FluxPrimitives.Drag
	const parentBox = {
		AbsolutePosition = Vector2.zero,
		AbsoluteSize = Vector2.new(1280, 720),
		Destroying = Helpers.fakeSignal(),
		AncestryChanged = Helpers.fakeSignal(),
		IsA = function(_: any, cls: string): boolean
			return cls == "Frame" or cls == "GuiObject" or cls == "GuiBase2d"
		end,
		FindFirstChildWhichIsA = function(): any
			return nil
		end,
		GetPropertyChangedSignal = function(): any
			return Helpers.fakeSignal()
		end,
	}
	const panel = {
		Parent = parentBox,
		Position = UDim2.fromOffset(100, 100),
		Size = UDim2.fromOffset(240, 160),
		AnchorPoint = Vector2.zero,
		AbsolutePosition = Vector2.new(100, 100),
		AbsoluteSize = Vector2.new(240, 160),
		Visible = true,
		Active = true,
		InputSink = Enum.InputSink.Activate,
		Destroying = Helpers.fakeSignal(),
		AncestryChanged = Helpers.fakeSignal(),
		InputBegan = Helpers.fakeSignal(),
		InputChanged = Helpers.fakeSignal(),
		InputEnded = Helpers.fakeSignal(),
		IsA = function(_: any, cls: string): boolean
			return cls == "Frame" or cls == "GuiObject" or cls == "GuiBase2d"
		end,
		FindFirstAncestorWhichIsA = function(): any
			return nil
		end,
		FindFirstChildWhichIsA = function(): any
			return nil
		end,
		GetPropertyChangedSignal = function(): any
			return Helpers.fakeSignal()
		end,
	}
	const drag = withCompatInstance(function()
		return Drag.new(panel :: any, {
			bounds = parentBox :: any,
			defaultPosition = Vector2.new(100, 100),
			snap = 24,
			slop = 0,
		})
	end)
	b:iter(function()
		for step = 1, 100 do
			drag.setPosition(Vector2.new((step * 11) % 1040, (step * 7) % 560))
		end
	end)
	drag:Destroy()
	panel.Destroying:Fire()
	parentBox.Destroying:Fire()
	Flux.flush()
	Testing.reset()
end)

return table.freeze({
	measureConnectionCounts = measureConnectionCounts,
	reportConnectionCounts = reportConnectionCounts,
})
