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

const Geometry = FluxPrimitives.Geometry
const Popper = FluxPrimitives.Popper

const VIEWPORT = { x = 0, y = 0, width = 1000, height = 600 }
const SIZE = { width = 200, height = 100 }

const function placement(anchor, overrides)
	const opts = { anchor = anchor, size = SIZE, viewport = VIEWPORT }
	for key, value in overrides or {} do
		opts[key] = value
	end
	return Popper.compute(opts)
end

test("popper · places on every side and alignment", function()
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

test("popper · flips when the side overflows and shifts to stay inside", function()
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

test("popper · arrow points at the anchor and stays off the corners", function()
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

ctest("popper · a popup waits for layout before its first visible placement", function()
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
		const attached = Popper.new(anchor, popup, { side = "bottom", align = "start" })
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

ctest("popper · attach cleans up on destroy and does not leak watchers across refreshes", function()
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
		return Popper.new(anchor, popup, { side = "bottom", align = "start" })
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

test(
	"popper · attach observes AbsoluteSize, rebinds on AncestryChanged, lazily mounts anchorVisible, and suppresses redundant placements",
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
				const visSig = Helpers.fakeSignal()
				const ancestrySig = Helpers.fakeSignal()
				const destroyingSig = Helpers.fakeSignal()
				const obj: any = {
					ClassName = className,
					Parent = parent,
					Visible = true,
					Enabled = true,
					AbsolutePosition = Compat.Vector2.new(x, y),
					AbsoluteSize = Compat.Vector2.new(w, h),
					AncestryChanged = ancestrySig,
					Destroying = destroyingSig,
					_posSig = posSig,
					_sizeSig = sizeSig,
					_visSig = visSig,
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
					elseif prop == "Visible" then
						return visSig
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
				return Popper.new(anchor, popup, { side = "bottom", align = "start" })
			end)
			expect.eq(attached.placement:get().side, "bottom", "fits below anchor in initial 600px viewport")
			expect.eq(parentFrame._sizeSig:listeners(), 1, "watches parent AbsoluteSize")
			expect.eq(collectorA._sizeSig:listeners(), 1, "watches distinct viewport host AbsoluteSize")

			-- Lazy anchorVisible: zero Visible listeners until anchorVisible is read; reading inside a reactive effect
			-- initializes Visible.clipped untracked with exclusive scope disposal (no duplicate teardown or spurious outer re-run).
			expect.eq(anchor._visSig:listeners(), 0, "anchorVisible attaches zero visibility listeners until read")
			local visEffectRuns = 0
			const visEffect = Flux.effect(function()
				attached.anchorVisible:get()
				visEffectRuns += 1
			end)
			Flux.flush()
			expect.eq(visEffectRuns, 1, "lazy anchorVisible initialization does not re-trigger outer reactive effect")
			expect.eq(attached.anchorVisible:get(), true, "reading anchorVisible resolves live visibility")
			expect.eq(anchor._visSig:listeners(), 1, "reading anchorVisible attaches visibility watcher lazily")
			anchor.Visible = false
			anchor._visSig:Fire()
			Flux.flush()
			expect.eq(attached.anchorVisible:get(), false, "anchorVisible tracks anchor Visible changes")
			expect.eq(visEffectRuns, 2)
			anchor.Visible = true
			anchor._visSig:Fire()
			Flux.flush()
			expect.eq(attached.anchorVisible:get(), true)
			visEffect:Destroy()

			-- samePlacement suppresses redundant downstream effect runs when placement values do not change.
			local placementRuns = 0
			const sub = Flux.effect(function()
				attached.placement:get()
				placementRuns += 1
			end)
			Flux.flush()
			expect.eq(placementRuns, 1)
			anchor._posSig:Fire()
			Flux.flush()
			expect.eq(placementRuns, 1, "samePlacement suppresses downstream re-run on identical placement")
			sub:Destroy()

			-- Resizing the viewport host/collector flips placement immediately without Geometry.sync().
			collectorA.AbsoluteSize = Compat.Vector2.new(800, 520)
			collectorA._sizeSig:Fire()
			expect.eq(attached.placement:get().side, "top", "flips to top when viewport collector shrinks")

			collectorA.AbsoluteSize = Compat.Vector2.new(800, 640)
			collectorA._sizeSig:Fire()
			expect.eq(attached.placement:get().side, "bottom", "returns to bottom when viewport collector grows")

			-- Reparenting popup directly under a second collector rebinds listeners without duplicating host == parent.
			-- (Note: anchor remains under collectorA so lazy anchorVisible keeps 1 listener on collectorA until scope destroy.)
			const collectorB = makeGui("ScreenGui", 0, 0, 800, 600, nil)
			popup.Parent = collectorB
			popup.AncestryChanged:Fire(popup, collectorB)
			expect.eq(parentFrame._posSig:listeners(), 0, "disconnects old parent AbsolutePosition on reparent")
			expect.eq(parentFrame._sizeSig:listeners(), 0, "disconnects old parent AbsoluteSize on reparent")
			expect.eq(
				collectorA._posSig:listeners(),
				1,
				"only lazy anchorVisible remains on old collector AbsolutePosition"
			)
			expect.eq(
				collectorA._sizeSig:listeners(),
				1,
				"only lazy anchorVisible remains on old collector AbsoluteSize"
			)
			expect.eq(collectorB._posSig:listeners(), 1, "connects new parent/host AbsolutePosition once")
			expect.eq(collectorB._sizeSig:listeners(), 1, "connects new parent/host AbsoluteSize once")

			collectorB.AbsoluteSize = Compat.Vector2.new(800, 500)
			collectorB._sizeSig:Fire()
			expect.eq(attached.placement:get().side, "top", "updates placement when new parent/host resizes")

			scope:Destroy()
			expect.eq(
				collectorA._posSig:listeners(),
				0,
				"cleans up anchorVisible collectorA AbsolutePosition on destroy"
			)
			expect.eq(collectorA._sizeSig:listeners(), 0, "cleans up anchorVisible collectorA AbsoluteSize on destroy")
			expect.eq(collectorB._posSig:listeners(), 0, "cleans up parent/host AbsolutePosition on destroy")
			expect.eq(collectorB._sizeSig:listeners(), 0, "cleans up parent/host AbsoluteSize on destroy")
			expect.eq(anchor._posSig:listeners(), 0, "cleans up anchor AbsolutePosition on destroy")
			expect.eq(anchor._sizeSig:listeners(), 0, "cleans up anchor AbsoluteSize on destroy")
			expect.eq(anchor._visSig:listeners(), 0, "cleans up lazy anchorVisible listener on destroy")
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

ctest("popper · viewport applies TouchControls.origin consistently on IgnoreGuiInset and ScreenInsets.None", function()
	const Testing = Helpers.Testing
	const TouchControls = FluxPrimitives.TouchControls
	const gui = Helpers.screen("FluxPrimitives.PopperInsetSpec", { ignoreInset = true })
	gui.ScreenInsets = Enum.ScreenInsets.None
	const frame = Instance.new("Frame")
	frame.Size = UDim2.fromOffset(400, 600)
	frame.Parent = gui
	const popup = Instance.new("Frame")
	popup.Size = UDim2.fromOffset(100, 40)
	popup.Parent = frame
	Helpers.frames(1)

	const origin = TouchControls.origin()
	const kbTop = 320
	Testing.provideDisplay({ keyboard = { left = 0, top = kbTop, right = 4000, bottom = 4000 } }, function()
		const view = Popper.viewport(popup)
		const expectedHeight = math.clamp(kbTop - (gui.AbsolutePosition.Y + origin.Y), 0, gui.AbsoluteSize.Y)
		expect.near(
			view.height,
			expectedHeight,
			1,
			"ScreenInsets.None / IgnoreGuiInset uses TouchControls.origin() for keyboard intersection"
		)
	end)

	gui:Destroy()
	Testing.reset()
end)

test("popper · Popper.of lookup, blockPointer Active default, and element Destroying auto-cleanup", function()
	const function makeFake(x: number, y: number, w: number, h: number, parent: any?)
		return {
			Parent = parent,
			Visible = true,
			Active = false,
			AbsolutePosition = Compat.Vector2.new(x, y),
			AbsoluteSize = Compat.Vector2.new(w, h),
			AncestryChanged = Helpers.fakeSignal(),
			Destroying = Helpers.fakeSignal(),
			IsA = function(_, cls: string)
				return cls == "Frame" or cls == "GuiObject" or cls == "GuiBase2d"
			end,
			GetPropertyChangedSignal = function()
				return Helpers.fakeSignal()
			end,
			FindFirstAncestorWhichIsA = function()
				return nil
			end,
			FindFirstChildWhichIsA = function()
				return nil
			end,
		}
	end

	const host = makeFake(0, 0, 800, 600, nil)
	const anchor = makeFake(100, 100, 60, 30, host)
	const popup = makeFake(0, 0, 140, 80, host)

	const pop = Popper.new(anchor :: any, popup :: any, { side = "bottom" })
	expect.eq(Popper.of(popup :: any), pop, "Popper.of resolves active handle")
	expect.eq(popup.Active, true, "Popper.new enables Active = true by default to block pointer pass-through")

	pop:Destroy()
	expect.eq(Popper.of(popup :: any), nil, "Destroy clears Popper.of entry")
	expect.eq(popup.Active, false, "Destroy restores original Active = false")

	-- blockPointer = false leaves Active untouched, and Destroying cleans up handle.
	const tooltip = makeFake(0, 0, 100, 32, host)
	const tipPop = Popper.new(anchor :: any, tooltip :: any, { blockPointer = false })
	expect.eq(tooltip.Active, false, "blockPointer = false preserves Active = false")
	expect.eq(Popper.of(tooltip :: any), tipPop)
	tooltip.Destroying:Fire()
	expect.eq(Popper.of(tooltip :: any), nil, "element Destroying clears Popper.of entry")
end)
