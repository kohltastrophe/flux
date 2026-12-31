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
const test = Helpers.test
const ctest = Helpers.ctest
const expect = Helpers.expect
const settle = Helpers.settle

const Visible = FluxPrimitives.Visible

test("visible · clipRect, inClip, clipped, and once with Destroying + Flux.bindContext", function()
	expect.eq(Visible.now(nil :: any), true, "headless nil is treated as visible")

	const Vector2 = Compat.Vector2
	const parentPosSig = Helpers.fakeSignal()
	const parentSizeSig = Helpers.fakeSignal()
	const parentClipsSig = Helpers.fakeSignal()
	const childPosSig = Helpers.fakeSignal()
	const childVisSig = Helpers.fakeSignal()

	const clipParent: any = {
		Visible = true,
		ClipsDescendants = true,
		AbsolutePosition = Vector2.new(10, 20),
		AbsoluteSize = Vector2.new(100, 80),
		Parent = nil,
		AncestryChanged = Helpers.fakeSignal(),
		Destroying = Helpers.fakeSignal(),
		IsA = function(_, cls: string)
			return cls == "Frame" or cls == "GuiObject"
		end,
		GetPropertyChangedSignal = function(_, prop: string)
			if prop == "AbsolutePosition" then
				return parentPosSig
			elseif prop == "AbsoluteSize" then
				return parentSizeSig
			elseif prop == "ClipsDescendants" then
				return parentClipsSig
			end
			return Helpers.fakeSignal()
		end,
	}
	const child: any = {
		Visible = true,
		AbsolutePosition = Vector2.new(50, 40),
		AbsoluteSize = Vector2.new(100, 100),
		Parent = clipParent,
		AncestryChanged = Helpers.fakeSignal(),
		Destroying = Helpers.fakeSignal(),
		IsA = function(_, cls: string)
			return cls == "Frame" or cls == "GuiObject"
		end,
		GetPropertyChangedSignal = function(_, prop: string)
			if prop == "AbsolutePosition" then
				return childPosSig
			elseif prop == "Visible" then
				return childVisSig
			end
			return Helpers.fakeSignal()
		end,
	}

	-- clipRect intersects child [50..150, 40..140] with parent [10..110, 20..100] -> [50..110, 40..100].
	const lo, hi = Visible.clipRect(child)
	expect.eq(lo, Vector2.new(50, 40))
	expect.eq(hi, Vector2.new(110, 100))
	expect.eq(Visible.inClip(child, Vector2.new(80, 70)), true, "point inside clipped intersection")
	expect.eq(Visible.inClip(child, Vector2.new(120, 70)), false, "point outside parent clip fails inClip")

	-- Clipped reactive node reacts to position & Visible changes.
	const clippedNode = Visible.clipped(child)
	expect.eq(clippedNode:get(), true, "clipped node starts true while intersecting parent")

	child.AbsolutePosition = Vector2.new(200, 40)
	childPosSig:Fire()
	const loOut, hiOut = Visible.clipRect(child)
	expect.eq(loOut, nil, "fully clipped child returns nil, nil")
	expect.eq(hiOut, nil)
	expect.eq(clippedNode:get(), false, "clipped node updates to false when moved outside clip")

	child.AbsolutePosition = Vector2.new(50, 40)
	childPosSig:Fire()
	expect.eq(clippedNode:get(), true, "clipped node returns to true when moved back into clip")

	child.Visible = false
	childVisSig:Fire()
	expect.eq(clippedNode:get(), false, "clipped node becomes false when Visible = false")
	clippedNode:Destroy()

	-- Visible.once: immediate when already visible and preserves Flux.bindContext.
	const Ctx = Flux.context("default")
	local immediateCalls = 0
	local seenCtx = ""
	const stopImm = Ctx:provide("onceCtx", function()
		return Visible.once(Helpers.fakeElement(0, 0, 10, 10) :: any, function()
			immediateCalls += 1
			seenCtx = Ctx:get()
		end)
	end)
	expect.eq(immediateCalls, 1, "Visible.once fires immediately when already visible")
	expect.eq(seenCtx, "onceCtx", "Visible.once preserves captured Flux context")
	stopImm()
end)

ctest(
	"visible · Visible.once defers until visible, preserves Flux.bindContext, and auto-cancels on Destroying",
	function()
		const gui = Helpers.screen("FluxPrimitives.VisibleOnceSpec")
		const Ctx = Flux.context("default")
		local deferredCalls = 0
		local seenCtx = ""
		const hiddenChild = Flux.new "Frame" { Visible = false, Size = UDim2.fromOffset(40, 40), Parent = gui }
		Ctx:provide("onceCtx", function()
			Visible.once(hiddenChild, function()
				deferredCalls += 1
				seenCtx = Ctx:get()
			end)
		end)
		expect.eq(deferredCalls, 0, "does not fire while hidden")
		hiddenChild.Visible = true
		Flux.flush()
		expect.eq(deferredCalls, 1, "fires once when becoming visible")
		expect.eq(seenCtx, "onceCtx", "Visible.once preserves captured Flux context")
		hiddenChild.Visible = false
		hiddenChild.Visible = true
		Flux.flush()
		expect.eq(deferredCalls, 1, "never fires a second time")

		const doomed = Flux.new "Frame" { Visible = false, Size = UDim2.fromOffset(40, 40), Parent = gui }
		local doomedCalls = 0
		Visible.once(doomed, function()
			doomedCalls += 1
		end)
		doomed:Destroy()
		Flux.flush()
		expect.eq(doomedCalls, 0, "Destroying cancels pending Visible.once")
		gui:Destroy()
	end
)

ctest("visible · onScreen cuts an object down by the scrolling and clipping frames above it", function()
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

ctest("visible · Visible.new sets shown to false when root is destroyed", function()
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

test("visible · headless clipRect, inClip, clipped, and root ancestor bounds", function()
	const Vector2 = Compat.Vector2
	const function makeNode(opts: {
		pos: any?,
		size: any?,
		visible: boolean?,
		clips: boolean?,
		enabled: boolean?,
		isLayer: boolean?,
		noIsA: boolean?,
		parent: any?,
	})
		const node: any = {
			Visible = if opts.visible ~= nil then opts.visible else true,
			ClipsDescendants = opts.clips == true,
			Enabled = if opts.enabled ~= nil then opts.enabled else true,
			AbsolutePosition = opts.pos,
			AbsoluteSize = opts.size,
			Parent = opts.parent,
			AncestryChanged = Helpers.fakeSignal(),
			Destroying = Helpers.fakeSignal(),
			GetPropertyChangedSignal = function()
				return Helpers.fakeSignal()
			end,
		}
		if not opts.noIsA then
			node.IsA = function(_, cls: string)
				if opts.isLayer then
					return cls == "LayerCollector" or cls == "ScreenGui"
				end
				return cls == "GuiObject" or cls == "Frame"
			end
		end
		return node
	end

	const rootLayer = makeNode({ isLayer = true, enabled = true })
	const outerClip = makeNode({
		pos = Vector2.new(20, 30),
		size = Vector2.new(100, 80),
		clips = true,
		parent = rootLayer,
	})
	const nonClip = makeNode({
		pos = Vector2.new(0, 0),
		size = Vector2.new(10, 10),
		clips = false,
		parent = outerClip,
	})
	const item = makeNode({
		pos = Vector2.new(10, 50),
		size = Vector2.new(60, 100),
		parent = nonClip,
	})

	-- Clamped to outerClip [20..120, 30..110] intersected with item [10..70, 50..150] -> [20..70, 50..110].
	const rMin, rMax = Visible.clipRect(item, rootLayer)
	expect.eq(rMin, Vector2.new(20, 50), "clipRect clamps min to clipping ancestor while ignoring non-clipping parent")
	expect.eq(rMax, Vector2.new(70, 110), "clipRect clamps max to clipping ancestor")
	expect.eq(Visible.inClip(item, Vector2.new(40, 80), rootLayer), true, "point inside clipped rect is inClip")
	expect.eq(
		Visible.inClip(item, Vector2.new(15, 80), rootLayer),
		false,
		"point clipped away by ancestor is not inClip"
	)
	const clippedNode = Visible.clipped(item, rootLayer)
	expect.eq(clippedNode:get(), true, "visible partially-in-clip item reports clipped node = true")
	clippedNode:Destroy()

	-- Unrelated root is not an ancestor: headless isVisibleLocal must return false (matching Visible.now).
	const unrelatedRoot = makeNode({ isLayer = true, enabled = true })
	const missMin, missMax = Visible.clipRect(item, unrelatedRoot)
	expect.eq(missMin, nil, "clipRect returns nil when object is not under root")
	expect.eq(missMax, nil)
	expect.eq(
		Visible.inClip(item, Vector2.new(40, 80), unrelatedRoot),
		false,
		"inClip returns false when object is not under root"
	)

	-- Disabled LayerCollector ancestor hides descendants.
	rootLayer.Enabled = false
	expect.eq(
		Visible.inClip(item, Vector2.new(40, 80)),
		false,
		"disabled LayerCollector hides descendant in headless clip bounds"
	)
	rootLayer.Enabled = true

	-- Plain table ancestor without IsA method with Visible = false hides descendants.
	const plainHidden = makeNode({ noIsA = true, visible = false, parent = rootLayer })
	const underPlain = makeNode({ pos = Vector2.new(30, 40), size = Vector2.new(20, 20), parent = plainHidden })
	expect.eq(
		Visible.inClip(underPlain, Vector2.new(35, 45), rootLayer),
		false,
		"non-IsA ancestor with Visible = false hides descendant"
	)

	-- Non-zero item merely touching the clip edge (left == right == 120) is rejected by clipRect/inClip (allowEdgeTouch = false).
	const edgeItem = makeNode({ pos = Vector2.new(120, 40), size = Vector2.new(20, 20), parent = outerClip })
	expect.eq(
		Visible.inClip(edgeItem, Vector2.new(120, 45), rootLayer),
		false,
		"edge-touching non-zero item is not inClip"
	)
	const edgeMin = Visible.clipRect(edgeItem, rootLayer)
	expect.eq(edgeMin, nil, "edge-touching non-zero item has nil clipRect")

	-- Zero-width divider inside clip bounds stays visible on its line.
	const zeroItem = makeNode({ pos = Vector2.new(30, 40), size = Vector2.new(0, 20), parent = outerClip })
	expect.eq(
		Visible.inClip(zeroItem, Vector2.new(30, 45), rootLayer),
		true,
		"zero-width divider inside clip bounds is inClip"
	)

	-- Item completely outside outerClip reports clipped node = false.
	const outsideItem = makeNode({ pos = Vector2.new(200, 200), size = Vector2.new(20, 20), parent = outerClip })
	expect.eq(Visible.inClip(outsideItem, Vector2.new(210, 210), rootLayer), false)
	const outsideClipped = Visible.clipped(outsideItem, rootLayer)
	expect.eq(outsideClipped:get(), false, "completely clipped-out item reports clipped node = false")
	outsideClipped:Destroy()
end)

test(
	"visible · ScrollingFrame skips clipping while AbsoluteWindowSize is 0x0 and clips to AbsoluteWindowSize once laid out",
	function()
		const function makeScroller(pos: Vector2, size: Vector2, windowSize: Vector2, parent: any): any
			return {
				Visible = true,
				ClipsDescendants = true,
				AbsolutePosition = pos,
				AbsoluteSize = size,
				AbsoluteWindowSize = windowSize,
				Parent = parent,
				IsA = function(_, cls: string)
					return cls == "ScrollingFrame" or cls == "GuiObject"
				end,
			}
		end
		const function makeChild(pos: Vector2, size: Vector2, parent: any): any
			return {
				Visible = true,
				ClipsDescendants = false,
				AbsolutePosition = pos,
				AbsoluteSize = size,
				Parent = parent,
				IsA = function(_, cls: string)
					return cls == "Frame" or cls == "GuiObject"
				end,
			}
		end
		const rootLayer: any = {
			Enabled = true,
			AbsolutePosition = Vector2.zero,
			AbsoluteSize = Vector2.new(800, 600),
			IsA = function(_, cls: string)
				return cls == "LayerCollector" or cls == "ScreenGui"
			end,
		}

		-- Unlaid-out ScrollingFrame with 0x0 AbsoluteWindowSize must not suppress visibility (matching Ticker startup).
		const zeroScroller = makeScroller(Vector2.new(50, 50), Vector2.zero, Vector2.zero, rootLayer)
		const zeroChild = makeChild(Vector2.new(50, 50), Vector2.new(40, 20), zeroScroller)
		const zeroMin, zeroMax = Visible.clipRect(zeroChild, rootLayer)
		expect.eq(zeroMin, Vector2.new(50, 50), "0x0 AbsoluteWindowSize defers ScrollingFrame clipping")
		expect.eq(zeroMax, Vector2.new(90, 70))
		expect.eq(Visible.inClip(zeroChild, Vector2.new(60, 60), rootLayer), true)
		const zeroNode = Visible.clipped(zeroChild, rootLayer)
		expect.eq(zeroNode:get(), true)
		zeroNode:Destroy()

		-- Laid-out ScrollingFrame clips strictly to AbsoluteWindowSize (excluding scrollbar width).
		const laidOutScroller = makeScroller(Vector2.new(10, 20), Vector2.new(100, 80), Vector2.new(88, 80), rootLayer)
		const laidOutChild = makeChild(Vector2.new(10, 20), Vector2.new(150, 120), laidOutScroller)
		const laidMin, laidMax = Visible.clipRect(laidOutChild, rootLayer)
		expect.eq(laidMin, Vector2.new(10, 20))
		expect.eq(laidMax, Vector2.new(98, 100), "laid-out ScrollingFrame clips to AbsoluteWindowSize")
		expect.eq(Visible.inClip(laidOutChild, Vector2.new(95, 50), rootLayer), true)
		expect.eq(Visible.inClip(laidOutChild, Vector2.new(102, 50), rootLayer), false)
	end
)

test(
	"visible · ScreenGui topbar inset band stays unclipped and rotated containers skip AABB ClipsDescendants",
	function()
		const Vector2 = Compat.Vector2
		-- ScreenGui offset by GuiInset (e.g. AbsolutePosition = (0, 58)): controls at y = 12 in topbar band remain inClip.
		const insetScreen: any = {
			Enabled = true,
			AbsolutePosition = Vector2.new(0, 58),
			AbsoluteSize = Vector2.new(1280, 662),
			IsA = function(_, cls: string)
				return cls == "LayerCollector" or cls == "ScreenGui"
			end,
		}
		const topbarBtn: any = {
			Visible = true,
			ClipsDescendants = false,
			AbsolutePosition = Vector2.new(20, 8),
			AbsoluteSize = Vector2.new(36, 36),
			Parent = insetScreen,
			IsA = function(_, cls: string)
				return cls == "GuiObject" or cls == "TextButton"
			end,
		}
		expect.eq(
			Visible.inClip(topbarBtn, Vector2.new(30, 20)),
			true,
			"ScreenGui topbar band [0, AbsolutePosition.Y] is not falsely clipped away"
		)
		const tbMin, tbMax = Visible.clipRect(topbarBtn)
		expect.eq(tbMin, Vector2.new(20, 8))
		expect.eq(tbMax, Vector2.new(56, 44))

		-- Roblox disables ClipsDescendants on rotated containers (Rotation ~= 0).
		const rotatedClip: any = {
			Visible = true,
			ClipsDescendants = true,
			Rotation = 15,
			AbsolutePosition = Vector2.new(100, 100),
			AbsoluteSize = Vector2.new(50, 50),
			Parent = insetScreen,
			IsA = function(_, cls: string)
				return cls == "GuiObject" or cls == "Frame"
			end,
		}
		const spillChild: any = {
			Visible = true,
			ClipsDescendants = false,
			AbsolutePosition = Vector2.new(180, 180),
			AbsoluteSize = Vector2.new(40, 40),
			Parent = rotatedClip,
			IsA = function(_, cls: string)
				return cls == "GuiObject" or cls == "Frame"
			end,
		}
		expect.eq(
			Visible.inClip(spillChild, Vector2.new(190, 190)),
			true,
			"rotated ClipsDescendants container does not AABB-clip spilled child"
		)
	end
)
