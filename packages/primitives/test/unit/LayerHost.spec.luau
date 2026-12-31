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

const Controllable = FluxPrimitives.Controllable
const DismissableLayer = FluxPrimitives.DismissableLayer
const Drag = FluxPrimitives.Drag
const Focus = FluxPrimitives.Focus
const Geometry = FluxPrimitives.Geometry
const LayerHost = FluxPrimitives.LayerHost
const LayoutReady = FluxPrimitives.LayoutReady
const Pressable = FluxPrimitives.Pressable
const Swipe = FluxPrimitives.Swipe

const fakeElement = Helpers.fakeElement

test("layer host · LAYERS, provideBase/currentBase, Testing.provideDisplay, and singleton scope survival", function()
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

	-- Testing.provideDisplay nests cleanly and is not exposed on LayerHost.
	expect.eq((LayerHost :: any).provideDisplay, nil, "provideDisplay moved to Testing")
	expect.eq(Testing.currentDisplay(), nil)
	const outerDisplay = { topbarHeight = 58 }
	const innerDisplay = { topbarHeight = 72 }
	Testing.provideDisplay(outerDisplay, function()
		expect.eq(Testing.currentDisplay(), outerDisplay)
		Testing.provideDisplay(innerDisplay, function()
			expect.eq(Testing.currentDisplay(), innerDisplay)
		end)
		expect.eq(Testing.currentDisplay(), outerDisplay)
	end)
	expect.eq(Testing.currentDisplay(), nil)

	-- LayerHost module singletons (root, insets, reserve) survive when read inside a disposed Flux.scope.
	const tempScope = Flux.scope(function()
		const insetsVal = LayerHost.insets:get()
		const reserveVal = LayerHost.reserve:get()
		expect.eq(insetsVal ~= nil and reserveVal ~= nil, true)
	end)
	tempScope:Destroy()
	LayerHost.reserve:set({ top = 12, bottom = 0, left = 0, right = 0 })
	expect.eq(LayerHost.reserve:get().top, 12, "LayerHost singletons remain live after inner scope disposal")

	-- Custom GuiBase2d root sizing is preserved by LayerHost.viewport(nil).
	const simEnv = Helpers.sert.env.new({
		isClient = true,
		signalBehavior = "Immediate",
		datatypes = Compat,
	})
	const okVp, errVp = pcall(function()
		const customRoot = simEnv.Instance.new("Frame")
		customRoot.Size = Compat.UDim2.fromOffset(640, 360)
		LayerHost.provide(customRoot :: any, function()
			const vp = LayerHost.viewport(nil)
			expect.eq(
				vp:get(),
				Compat.Vector2.new(640, 360),
				"LayerHost.viewport(nil) preserves custom-root GuiBase2d size"
			)
			vp:Destroy()
		end)
	end)
	simEnv:shutdown()
	if not okVp then
		error(errVp, 0)
	end
end)

test(
	"layer host · reset clears root, handles work with Flux.cleanup/dispose, and Testing seams register cleanly",
	function()
		const fakeRoot = { Name = "CustomRoot" } :: any
		LayerHost.root:set(fakeRoot)
		expect.eq(LayerHost.root:get(), fakeRoot)
		Testing.reset()
		expect.eq(LayerHost.root:get(), nil, "Testing.reset resets LayerHost.root to nil")

		const target = fakeElement(0, 0, 50, 50)
		const dLayer = DismissableLayer.new(target :: any, { onDismiss = function() end })
		expect.eq(DismissableLayer.depth(), 1)
		Flux.dispose(dLayer)
		expect.eq(DismissableLayer.depth(), 0, "Flux.dispose calls DismissableLayer:Destroy()")
		dLayer:Destroy()

		const draft = Controllable.draft({
			format = function()
				return "x"
			end,
		})
		Flux.dispose(draft)
		expect.eq(draft.text:peek(), nil, "Flux.dispose calls Draft:Destroy() and disposes text")
		expect.eq((FluxPrimitives :: any).Testing, nil, "Testing is hidden from public FluxPrimitives barrel")
		expect.eq((Focus :: any).pressed, nil, "Focus.pressed lives on Testing seam")
		expect.eq((LayerHost :: any).measure, nil, "pruned redundant LayerHost.measure re-export")
		expect.eq((LayerHost :: any).sync, nil, "pruned redundant LayerHost.sync re-export")
		expect.eq((Drag :: any).pointer, nil, "pruned redundant Drag.pointer re-export")
		expect.eq((Drag :: any).follow, nil, "pruned redundant Drag.follow re-export")
		expect.eq((Drag :: any).SLOP, nil, "pruned redundant Drag.SLOP re-export")

		expect.eq(Testing.has("Drag"), true)
		expect.eq(Testing.has("NonexistentSeam"), false)
		expect.throws(function()
			Testing.seam("NonexistentSeam")
		end, "NonexistentSeam")
		expect(
			Compat.Color3 ~= nil and Compat.UDim2 ~= nil and Compat.Vector2 ~= nil,
			"Compat exports engine datatypes"
		)
	end
)

test("testing · every stateful module registers a reset seam and Testing.reset runs cleanly", function()
	for _, name in
		{
			"CoreGui",
			"DismissableLayer",
			"Drag",
			"Focus",
			"Geometry",
			"Hotkeys",
			"Input",
			"Interact",
			"LayerHost",
			"LayoutReady",
			"Overlay",
			"Pointer",
			"Pressable",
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

test("testing · production tracking off by default retains 0 entries across tracked modules", function()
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
	const stopSec = Pressable.secondary(fakeBtn, { onSecondary = function() end })
	const drag = Drag.new(fakeBtn, {
		size = function()
			return Compat.Vector2.new(40, 40)
		end,
		area = function()
			return Compat.Vector2.new(400, 300)
		end,
		bind = false,
	})
	const roving = Focus.roving(nil, {
		items = function()
			return {}
		end,
	})
	const fs = Focus.scope(nil :: any)
	const fw = Focus.within(fakeBtn)
	const swipe = Swipe.new(fakeBtn, { axis = "x", onSwipe = function() end })
	const stopReady = LayoutReady.new(fakeBtn, function() end, {
		waitFor = function()
			return true
		end,
	})

	expect.eq(Testing.seam("Pressable").tracked(), 0, "Pressable retains 0 entries when tracking disabled")
	expect.eq(Testing.seam("Drag").tracked(), 0, "Drag retains 0 entries when tracking disabled")
	expect.eq(Testing.seam("Focus").tracked(), 0, "Focus retains 0 entries when tracking disabled")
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

ptest("layer host · shared collectors order category frames and isolate native chrome", function()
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

ptest("layer host · backdrops fill their parent under player gui and custom roots", function()
	const customRoot = Instance.new("Frame")
	for _, root in { false, customRoot } do
		LayerHost.root:set(root or nil)
		for _, layer in { "window", "modal" } do
			expect.eq(LayerHost.backdrop(layer, 5000).Size, UDim2.fromScale(1, 1), `{layer} backdrop is full bleed`)
		end
	end
	Testing.seam("LayerHost").reset()
	customRoot:Destroy()
end)

ptest("layer host · VR shares content and overlay collectors without replacing live hosts", function()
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
	Testing.provideDisplay(display, function()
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
		end)
	end)
	gui:Destroy()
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

test(
	"layer host · portal prunes unpinned hosts via mountPortal owner across unscope, early destroy, and re-target",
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

test("layer host · prunes custom-root plugin watches on pruneHost and backdrop Destroy", function()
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

		const backdrop = LayerHost.backdrop("modal", 100)
		expect.eq(pluginGui.WindowFocusReleased:listeners(), 1, "backdrop starts PluginHost.watch")
		expect.eq(customAncestry:listeners(), 1, "backdrop connects AncestryChanged")

		backdrop:Destroy()
		expect.eq(pluginGui.WindowFocusReleased:listeners(), 0, "backdrop Destroy stops PluginHost.watch")
		expect.eq(customAncestry:listeners(), 0, "backdrop Destroy disconnects AncestryChanged")

		const pinnedHost = LayerHost.get("window", { base = 100 })
		expect.eq(pluginGui.WindowFocusReleased:listeners(), 1, "LayerHost.get starts PluginHost.watch")
		expect.eq(customAncestry:listeners(), 1, "LayerHost.get connects AncestryChanged")

		pinnedHost:Destroy()
		expect.eq(pluginGui.WindowFocusReleased:listeners(), 0, "pinned host Destroy stops PluginHost.watch")
		expect.eq(customAncestry:listeners(), 0, "pinned host Destroy disconnects AncestryChanged")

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

test(
	"layer host · collector ScreenInsets binds via Bind.toFn on topbar, stays static elsewhere, and disposes on gui Destroy",
	function()
		const simEnv = Helpers.sert.env.new({
			isClient = true,
			signalBehavior = "Immediate",
			datatypes = Compat,
		})
		const fluxCompat = require("@flux/Compat") :: any
		const prevInst = fluxCompat.Instance
		const prevPlatform = Flux.Responsive.platform:peek()
		fluxCompat.Instance = simEnv.Instance

		const ok, err = pcall(function()
			Flux.Responsive.platform:set("desktop")
			const playerGui = simEnv.LocalPlayer.PlayerGui
			LayerHost.root:set(playerGui :: any)

			local modalGui: any = nil
			local topbarGui: any = nil
			const callerScope = Flux.scope(function()
				const modalHost = LayerHost.get("modal")
				const topbarHost = LayerHost.get("topbar")
				modalGui = modalHost.Parent
				topbarGui = topbarHost.Parent
			end)
			Flux.flush()
			expect(modalGui ~= nil and modalGui:IsA("ScreenGui"), "modal host mounts under a ScreenGui collector")
			expect(topbarGui ~= nil and topbarGui:IsA("ScreenGui"), "topbar host mounts under a ScreenGui collector")
			expect.eq(
				modalGui.ScreenInsets,
				Compat.Enum.ScreenInsets.None,
				"non-topbar collector uses static ScreenInsets.None"
			)
			expect.eq(
				topbarGui.ScreenInsets,
				Compat.Enum.ScreenInsets.TopbarSafeInsets,
				"topbar collector starts at TopbarSafeInsets on desktop"
			)

			-- Disposing the caller's scope does not kill the shared collector's ScreenInsets binding.
			callerScope:Destroy()
			Flux.Responsive.platform:set("vr")
			Flux.flush()
			expect.eq(modalGui.ScreenInsets, Compat.Enum.ScreenInsets.None, "non-topbar ScreenInsets stays None on vr")
			expect.eq(
				topbarGui.ScreenInsets,
				Compat.Enum.ScreenInsets.DeviceSafeInsets,
				"topbar collector ScreenInsets reacts to platform change after caller scope disposal"
			)

			Flux.Responsive.platform:set("desktop")
			Flux.flush()
			expect.eq(
				topbarGui.ScreenInsets,
				Compat.Enum.ScreenInsets.TopbarSafeInsets,
				"topbar collector ScreenInsets returns to TopbarSafeInsets on desktop"
			)

			-- Destroying the topbar ScreenGui auto-disposes its Bind.toFn property effect (no further writes).
			topbarGui:Destroy()
			Flux.Responsive.platform:set("vr")
			Flux.flush()
			expect.eq(
				topbarGui.ScreenInsets,
				Compat.Enum.ScreenInsets.TopbarSafeInsets,
				"destroyed topbar ScreenGui stops receiving ScreenInsets updates"
			)

			Testing.seam("LayerHost").reset()
		end)

		Flux.Responsive.platform:set(prevPlatform)
		fluxCompat.Instance = prevInst
		simEnv:shutdown()
		if not ok then
			error(err, 0)
		end
	end
)

test(
	"layer host · fullscreenBounds targets ScreenInsets.None host coordinates and respects custom root and topbar",
	function()
		Testing.reset()
		const prevVp = Flux.Responsive.viewport:peek()
		const simEnv = Helpers.sert.env.new({
			isClient = true,
			signalBehavior = "Immediate",
			datatypes = Compat,
		})
		const ok, err = pcall(function()
			Flux.Responsive.viewport:set(Compat.Vector2.new(1280, 720))

			const defaultBounds = LayerHost.fullscreenBounds()
			expect.eq(defaultBounds.position, Compat.Vector2.zero, "default fullscreenBounds starts at host origin")
			expect.eq(
				defaultBounds.size,
				Compat.Vector2.new(1280, 720),
				"default fullscreenBounds matches Responsive.viewport"
			)
			expect.eq(defaultBounds.topbarHeight, 44, "default minTopbarHeight is 44")
			expect.eq(defaultBounds.topbarLeft, 0)
			expect.eq(defaultBounds.topbarRight, 0)

			-- Custom GuiBase2d root with non-zero topbar override: no origin.Y double-counting, uses root size.
			const customRoot = simEnv.Instance.new("Frame")
			customRoot.Position = Compat.UDim2.fromOffset(0, 58)
			customRoot.Size = Compat.UDim2.fromOffset(640, 360)
			LayerHost.provide(customRoot :: any, function()
				Testing.provideDisplay({ topbar = Compat.Rect.new(80, 0, 560, 58) }, function()
					const bounds = LayerHost.fullscreenBounds()
					expect.eq(bounds.position, Compat.Vector2.zero, "custom root fullscreenBounds starts at (0, 0)")
					expect.eq(
						bounds.size,
						Compat.Vector2.new(640, 360),
						"custom root fullscreenBounds uses root size without double-counting topbar"
					)
					expect.eq(bounds.topbarHeight, 58, "topbarHeight reflects Rect.Height")
					expect.eq(bounds.topbarLeft, 80, "topbarLeft reflects Rect.Min.X")
					expect.eq(bounds.topbarRight, 80, "topbarRight reflects fullW - Rect.Max.X")

					const clamped = LayerHost.fullscreenBounds(72)
					expect.eq(clamped.topbarHeight, 72, "minTopbarHeight clamps topbarHeight upward")
				end)
			end)

			-- Non-GuiBase2d root inside a ScreenGui resolves the enclosing LayerCollector viewport.
			const screen = simEnv.Instance.new("ScreenGui")
			screen.Parent = simEnv.LocalPlayer.PlayerGui
			const folderRoot = simEnv.Instance.new("Folder")
			folderRoot.Parent = screen
			LayerHost.provide(folderRoot :: any, function()
				const bounds = LayerHost.fullscreenBounds()
				expect.eq(bounds.position, Compat.Vector2.zero)
				expect.eq(
					bounds.size,
					screen.AbsoluteSize,
					"Folder root inside ScreenGui uses enclosing LayerCollector size"
				)
			end)
			screen:Destroy()
			customRoot:Destroy()
		end)
		Flux.Responsive.viewport:set(prevVp)
		simEnv:shutdown()
		Testing.reset()
		if not ok then
			error(err, 0)
		end
	end
)

ctest("layer host · fullscreenBounds never double-counts GuiInset on live viewport", function()
	Testing.reset()
	const bounds = LayerHost.fullscreenBounds()
	const vp = Flux.Responsive.viewport:peek()
	expect.eq(bounds.position, Compat.Vector2.zero, "live fullscreenBounds uses ScreenInsets.None origin (0, 0)")
	expect.eq(bounds.size.X, math.max(1, vp.X), "live fullscreenBounds width matches viewport")
	expect.eq(bounds.size.Y, math.max(1, vp.Y), "live fullscreenBounds height matches viewport without adding GuiInset")
	Testing.reset()
end)

test("layer host · viewport() and fullscreenBounds() react to dynamic LayerHost.root and root size updates", function()
	Testing.reset()
	const prevVp = Flux.Responsive.viewport:peek()
	Flux.Responsive.viewport:set(Compat.Vector2.new(1280, 720))

	const function makeGuiRoot(initialSize: Vector2): any
		local curSize = initialSize
		const sizeSig = Helpers.fakeSignal()
		const destroySig = Helpers.fakeSignal()
		const root: any = {
			AbsolutePosition = Compat.Vector2.zero,
			Destroying = destroySig,
			IsA = function(_, cls: string)
				return cls == "GuiBase2d" or cls == "Frame"
			end,
			GetPropertyChangedSignal = function(_, prop: string)
				return if prop == "AbsoluteSize" then sizeSig else Helpers.fakeSignal()
			end,
			_sizeSig = sizeSig,
			_setSize = function(nextSize: Vector2)
				curSize = nextSize
				sizeSig:Fire()
			end,
		}
		return setmetatable(root, {
			__type = "Instance",
			__index = function(_self: any, key: string)
				if key == "AbsoluteSize" then
					return curSize
				end
				return nil
			end,
		})
	end

	const rootA = makeGuiRoot(Compat.Vector2.new(640, 360))
	const rootB = makeGuiRoot(Compat.Vector2.new(900, 500))

	const vpNode = LayerHost.viewport()
	const boundsNode = Flux.computed(function()
		return LayerHost.fullscreenBounds()
	end)

	expect.eq(vpNode:get(), Compat.Vector2.new(1280, 720), "viewport() starts at Responsive.viewport when root is nil")
	expect.eq(boundsNode:get().size, Compat.Vector2.new(1280, 720))

	-- Swapping LayerHost.root updates both LayerHost.viewport() and reactive fullscreenBounds().
	LayerHost.root:set(rootA)
	Flux.flush()
	expect.eq(vpNode:get(), Compat.Vector2.new(640, 360), "viewport() reacts to LayerHost.root:set(rootA)")
	expect.eq(
		boundsNode:get().size,
		Compat.Vector2.new(640, 360),
		"fullscreenBounds() reacts to LayerHost.root:set(rootA)"
	)

	-- Resizing rootA updates both reactively.
	rootA._setSize(Compat.Vector2.new(720, 405))
	Flux.flush()
	expect.eq(vpNode:get(), Compat.Vector2.new(720, 405), "viewport() reacts to rootA AbsoluteSize change")
	expect.eq(
		boundsNode:get().size,
		Compat.Vector2.new(720, 405),
		"fullscreenBounds() reacts to rootA AbsoluteSize change"
	)

	-- Swapping to rootB disposes rootA's viewport() inner measure node and follows rootB.
	LayerHost.root:set(rootB)
	Flux.flush()
	expect.eq(vpNode:get(), Compat.Vector2.new(900, 500), "viewport() reacts to root swap to rootB")
	expect.eq(boundsNode:get().size, Compat.Vector2.new(900, 500), "fullscreenBounds() reacts to root swap to rootB")

	rootB._setSize(Compat.Vector2.new(960, 540))
	Flux.flush()
	expect.eq(vpNode:get(), Compat.Vector2.new(960, 540), "viewport() reacts to rootB resize")
	expect.eq(boundsNode:get().size, Compat.Vector2.new(960, 540), "fullscreenBounds() reacts to rootB resize")

	-- Clearing LayerHost.root falls back to Responsive.viewport.
	LayerHost.root:set(nil)
	Flux.flush()
	expect.eq(vpNode:get(), Compat.Vector2.new(1280, 720), "viewport() falls back to Responsive.viewport on root nil")
	expect.eq(boundsNode:get().size, Compat.Vector2.new(1280, 720))

	-- Destroying roots cleans up cached fullscreenBounds rootViewports watchers.
	rootA.Destroying:Fire()
	rootB.Destroying:Fire()
	expect.eq(rootA._sizeSig:listeners(), 0, "rootA Destroying cleans up cached viewport watchers")
	expect.eq(rootB._sizeSig:listeners(), 0, "rootB Destroying cleans up cached viewport watchers")

	boundsNode:Destroy()
	vpNode:Destroy()
	Flux.Responsive.viewport:set(prevVp)
	Testing.reset()
end)

test(
	"layer host · destroying custom root always destroys cached rootViewportNode regardless of onDestroying order",
	function()
		Testing.reset()
		const Handles = FluxPrimitives.Handles
		const prevVp = Flux.Responsive.viewport:peek()
		Flux.Responsive.viewport:set(Compat.Vector2.new(1280, 720))

		const sizeSig = Helpers.fakeSignal()
		const destroyingSig = Helpers.fakeSignal()
		const root: any = setmetatable({
			AbsoluteSize = Compat.Vector2.new(640, 360),
			AbsolutePosition = Compat.Vector2.zero,
			Destroying = destroyingSig,
			AncestryChanged = Helpers.fakeSignal(),
			IsA = function(_, cls: string)
				return cls == "GuiBase2d" or cls == "GuiObject" or cls == "Frame"
			end,
			GetPropertyChangedSignal = function(_, prop: string)
				return if prop == "AbsoluteSize" then sizeSig else Helpers.fakeSignal()
			end,
			FindFirstChildWhichIsA = function()
				return nil
			end,
			FindFirstAncestorWhichIsA = function()
				return nil
			end,
		}, { __type = "Instance" })

		-- Register competing Handles.new and Handles.onDestroying watchers before and after fullscreenBounds() caches root.
		const mapBefore = Handles.new()
		mapBefore[root] = "before"
		const mapAfter = Handles.new()

		LayerHost.provide(root, function()
			const bounds = LayerHost.fullscreenBounds()
			expect.eq(bounds.size, Compat.Vector2.new(640, 360))
		end)
		mapAfter[root] = "after"
		expect.eq(sizeSig:listeners(), 1, "rootViewportNode subscribes to root AbsoluteSize")

		destroyingSig:Fire()
		expect.eq(sizeSig:listeners(), 0, "destroying root always destroys cached rootViewportNode")
		expect.eq(mapBefore[root], nil)
		expect.eq(mapAfter[root], nil)

		Flux.Responsive.viewport:set(prevVp)
		Testing.reset()
	end
)

test("layer host · provide({ root, base }, fn, ...), scrim full-bleed, and vr LayerHost.fill margin", function()
	Testing.reset()
	const prevPlatform = Flux.Responsive.platform:peek()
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
		customRoot.Size = Compat.UDim2.fromOffset(800, 600)
		const baseSig = Flux.signal(400)

		-- 1. LayerHost.provide({ root, base }, fn, ...) sets both root and base and forwards extra arguments/returns.
		const a, b = LayerHost.provide({ root = customRoot :: any, base = baseSig }, function(x: number, y: string)
			expect.eq(LayerHost.scopedRoot(), customRoot)
			expect.eq(LayerHost.currentBase(), baseSig)
			return x * 2, y .. "!"
		end, 21, "ok")
		expect.eq(a, 42)
		expect.eq(b, "ok!")

		-- 2. "scrim" tier is full-bleed (0, 0, 1, 1), ignoring LayerHost.reserve and TV/VR LayerHost.margin!
		LayerHost.root:set(customRoot :: any)
		LayerHost.reserve:set({ top = 36, bottom = 20, left = 12, right = 12 })
		Flux.Responsive.platform:set("console")
		const scrimHost = LayerHost.get("scrim")
		const windowHost = LayerHost.get("window")
		Flux.flush()
		const hostScale = LayerHost.scale:get()
		expect.eq(scrimHost.Position, Compat.UDim2.new(), "scrim host starts at full-bleed origin (0, 0)")
		expect.eq(
			scrimHost.Size,
			Compat.UDim2.fromScale(1 / hostScale, 1 / hostScale),
			"scrim host spans full-bleed (1 / scale, 1 / scale) ignoring reserve/margin"
		)
		expect(windowHost.Position ~= Compat.UDim2.new(), "non-scrim window host still insets by reserve/margin")

		-- 3. LayerHost.fill compensates overscan margin on "vr" platform alongside "console".
		Flux.Responsive.platform:set("vr")
		Flux.flush()
		const vrFill = LayerHost.fill:get()
		expect(vrFill.inset > 0, "LayerHost.fill applies margin inset compensation on vr platform")
		const vrSide = 1 - 2 * vrFill.inset
		expect.eq(vrFill.position, Compat.UDim2.fromScale(-vrFill.inset / vrSide, -vrFill.inset / vrSide))

		customRoot:Destroy()
	end)

	Flux.Responsive.platform:set(prevPlatform)
	fluxCompat.Instance = prevInst
	simEnv:shutdown()
	Testing.reset()
	if not ok then
		error(err, 0)
	end
end)
