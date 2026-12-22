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
