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

const Virtualizer = FluxPrimitives.Virtualizer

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
	const m = Helpers.mount(fn, { name = "FluxPrimitives.VirtualizerSpec" })
	return m.built, m.gui
end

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
		{ first = 3, last = 15 },
		"the rows in view and two past each edge"
	)
	expect.eq(Virtualizer.range(fixed, 0, 100, 2), { first = 1, last = 6 }, "row 4 ends at the edge")

	expect.eq(Virtualizer.range(fixed, 0, 8, 1), { first = 1, last = 0 })
	expect.eq(Virtualizer.range(fixed, 28, 4, 0), { first = 1, last = 0 })
	expect.eq(Virtualizer.range(fixed, fixed.total - 8, 8, 0), { first = 1, last = 0 })
	const spaced = Virtualizer.layout({
		count = 4,
		columns = 2,
		size = function()
			return 10
		end,
		gap = 100,
	})
	expect.eq(Virtualizer.range(spaced, 20, 5, 0), { first = 1, last = 0 })
	expect.eq(Virtualizer.range(spaced, 20, 91, 0), { first = 3, last = 4 })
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

	-- Leading zero-height rows: rowAt(0) resolves to row 1 cleanly via binary search.
	const leadingZero = Virtualizer.layout({
		count = 5,
		size = function(row)
			return if row <= 2 then 0 else 25
		end,
	})
	expect.eq(leadingZero.rowAt(0), 1, "rowAt(0) with leading zero-height rows returns row 1")
	expect.eq(leadingZero.total, 75)
	expect.eq(leadingZero.rowAt(10), 3)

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

test("virtualizer · nearest keeps an oversized row that already covers the viewport in place", function()
	const layout = Virtualizer.layout({ count = 5, size = 200 })
	for _, offset in { 200, 240, 350 } do
		expect.eq(Virtualizer.scrollOffset(layout, 2, offset, 50, "nearest"), offset)
	end
	expect.eq(Virtualizer.scrollOffset(layout, 2, 240, 50), 240, "nearest is the default")
	expect.eq(Virtualizer.scrollOffset(layout, 2, 240, 50, "start"), 200)
	expect.eq(Virtualizer.scrollOffset(layout, 2, 240, 50, "center"), 275)
	expect.eq(Virtualizer.scrollOffset(layout, 2, 240, 50, "end"), 350)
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
		const view = Virtualizer.new(scroller, {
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
		const view = Virtualizer.new(scroller, {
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
	"virtualizer · syncs CanvasSize before CanvasPosition on scrollToIndex and holdAnchor, invalidates shrunk segments, merges segments cleanly, and respects maxPool + post-destroy guards",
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
			const viewA = Virtualizer.new(scrollerA, {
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

			-- Post-destroy guards: scrollToIndex and elementOf are safe no-ops after Destroy.
			viewA.scrollToIndex(1, "start")
			expect.eq(viewA.elementOf(1), nil, "elementOf returns nil after Destroy")

			-- (a2) holdAnchor (anchorPrepend without key) updates CanvasSize before CanvasPosition on prepend.
			const scrollerB, logB = makeClampingScroller(300, 200)
			const countB = Flux.signal(20)
			const viewB = Virtualizer.new(scrollerB, {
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
			const viewC = Virtualizer.new(scrollerC, {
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

			-- (b) Variable-height shrink + repeated small appends triggering mergeSmallestSegments preserve exact prefix sums.
			const scrollerD = makeClampingScroller(300, 200)
			const heights: { number } = {}
			for i = 1, 80 do
				heights[i] = 15 + (i % 4) * 5
			end
			const countD = Flux.signal(5)
			const viewD = Virtualizer.new(scrollerD, {
				count = countD,
				rowSize = function(row)
					return heights[row]
				end,
				render = renderDummy,
			})
			Flux.flush()
			-- Grow one row at a time past segment merge threshold (32+ segments) and verify exact offsetOf & total!
			for n = 6, 60 do
				countD:set(n)
				Flux.flush()
			end
			const merged = viewD.layout:get()
			local expectedSum = 0
			for r = 1, 60 do
				expect.eq(merged.offsetOf(r), expectedSum, `merged prefix sum exact at row {r}`)
				expect.eq(merged.sizeOf(r), heights[r])
				expectedSum += heights[r]
			end
			expect.eq(merged.total, expectedSum, "merged total exact after segment merges")

			-- Now mutate row 2 and shrink to 3 -> prefix sums recompute accurately.
			heights[2] = 60
			countD:set(3)
			Flux.flush()
			const shrunk = viewD.layout:get()
			expect.eq(shrunk.sizeOf(2), 60, "truncated segment picked up updated row height")
			expect.eq(shrunk.offsetOf(3), heights[1] + 60, "prefix sums recomputed instead of reusing stale prevLayout")
			expect.eq(shrunk.total, heights[1] + 60 + heights[3])
			viewD:Destroy()

			const items = Flux.signal({ { size = 5 }, { size = 7 }, { size = 11 } })
			const shrinking = Virtualizer.new(makeClampingScroller(300, 200), {
				count = function()
					return #items()
				end,
				rowSize = function(row)
					return items()[row].size
				end,
				render = renderDummy,
			})
			Flux.flush()
			expect.eq(shrinking.layout:get().total, 23)
			items:set({ { size = 5 } })
			Flux.flush()
			expect.eq(shrinking.layout:get().total, 5)
			shrinking:Destroy()

			-- (c) maxPool caps hidden pool growth and disposes excess slot child scopes + elements.
			const scrollerP = makeClampingScroller(300, 200)
			const countP = Flux.signal(50)
			local destroyedSlots = 0
			local scopeCleanups = 0
			const viewP = Virtualizer.new(scrollerP, {
				count = countP,
				size = 20,
				maxPool = 2,
				render = function()
					Flux.cleanup(function()
						scopeCleanups += 1
					end)
					return {
						Position = Compat.UDim2.new(),
						Size = Compat.UDim2.new(),
						Visible = true,
						Parent = nil :: any,
						Destroy = function()
							destroyedSlots += 1
						end,
					} :: any
				end,
			})
			Flux.flush()
			-- Initial visible range at 200px viewport / 20px rows + 2 overscan = 12 slots.
			-- Shrinking count to 1 leaves 1 active slot + at most maxPool (2) hidden slots -> 9 slots disposed!
			countP:set(1)
			Flux.flush()
			expect(destroyedSlots >= 8, `maxPool trimmed excess hidden slots (destroyed={destroyedSlots})`)
			expect.eq(scopeCleanups, destroyedSlots, "trimmed slots disposed their child Flux scopes")
			viewP:Destroy()
		end)

		fluxCompat.Instance = prevInst
		simEnv:shutdown()
		if not ok then
			error(err, 0)
		end
	end
)

test("virtualizer · NaN guards and invalid layout/range edge cases", function()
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
			const view = Virtualizer.new(scroller, {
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

		const built2 = mount(function(gui)
			const scroller = Flux.new "ScrollingFrame" {
				Size = UDim2.fromOffset(300, 100),
				AutomaticCanvasSize = Compat.Enum.AutomaticSize.Y,
				CanvasSize = Compat.UDim2.fromOffset(0, 77),
				ScrollBarThickness = 0,
				Parent = gui,
			} :: ScrollingFrame
			const count2 = Flux.signal(20)
			const view = Virtualizer.new(scroller, {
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

test("virtualizer · size getter runs O(1) while rowSize computes variable per-row heights", function()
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
		const uniformView = Virtualizer.new(scroller1 :: any, {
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
		const variableView = Virtualizer.new(scroller2 :: any, {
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

test("virtualizer · mount validates size/rowSize runtime contract", function()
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
			Virtualizer.new,
			scroller :: any,
			{
				count = 5,
				render = renderRow,
			} :: any
		)
		expect.eq(okMissing, false, "missing size and rowSize throws")
		expect(
			string.find(
				tostring(errMissing),
				"[FluxPrimitives] Virtualizer.new: requires options.size or options.rowSize",
				1,
				true
			) ~= nil,
			`unexpected missing-size error: {tostring(errMissing)}`
		)

		const okBoth, errBoth = pcall(
			Virtualizer.new,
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
				"[FluxPrimitives] Virtualizer.new: accepts either options.size or options.rowSize, not both",
				1,
				true
			) ~= nil,
			`unexpected both-size error: {tostring(errBoth)}`
		)

		const okArity, errArity = pcall(
			Virtualizer.new,
			scroller :: any,
			{
				count = 5,
				size = function(row: number): number
					return row * 10
				end,
				render = renderRow,
			} :: any
		)
		expect.eq(okArity, false, "1-arg options.size callback throws with rowSize error")
		expect(
			string.find(
				tostring(errArity),
				"[FluxPrimitives] Virtualizer.new: per-row sizing requires options.rowSize",
				1,
				true
			) ~= nil,
			`unexpected arity error: {tostring(errArity)}`
		)

		const validView = Virtualizer.new(scroller :: any, {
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

test("virtualizer · scrollOffset guards NaN, Inf, and count == 0", function()
	const fixed = Virtualizer.layout({ count = 10, size = 20 })
	const empty = Virtualizer.layout({ count = 0, size = 20 })

	expect.eq(Virtualizer.scrollOffset(empty, 1, 0, 100, "start"), 0)
	expect.eq(Virtualizer.scrollOffset(empty, 1, 0 / 0, 0 / 0, "center"), 0)
	expect.eq(Virtualizer.scrollOffset(fixed, 0 / 0, 0, 100, "start"), 0)
	expect.eq(Virtualizer.scrollOffset(fixed, 5, 0 / 0, 100, "nearest"), 0)
	expect.eq(Virtualizer.scrollOffset(fixed, 8, 0 / 0, 100, "nearest"), 60)
	expect.eq(Virtualizer.scrollOffset(fixed, 5, 0, 0 / 0, "center"), 90)
	expect.eq(Virtualizer.scrollOffset(fixed, 5, 0, 0 / 0, "end"), 100)
	expect.eq(Virtualizer.scrollOffset(fixed, 5, math.huge, math.huge, "nearest"), 80)
	expect.eq(Virtualizer.scrollOffset(fixed, math.huge, 0, 100, "end"), 100)
end)

test("virtualizer · holdAnchor and scrollToIndex guard re-entrant CanvasPosition flush", function()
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
		const view = Virtualizer.new(scroller, {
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

test("virtualizer · horizontal axis, grid mount, incremental prev layout reuse, and out-of-range queries", function()
	-- Out-of-bounds offsetOf / sizeOf + incremental prev layout reuse (same, grow, shrink).
	const function sizeFn(row: number): number
		return row * 10
	end
	const prev = Virtualizer.layout({
		count = 4,
		gap = 4,
		paddingStart = 10,
		paddingEnd = 10,
		size = sizeFn,
	})
	expect.eq(prev.offsetOf(0), 10)
	expect.eq(prev.offsetOf(99), 10)
	expect.eq(prev.sizeOf(0), 0)
	expect.eq(prev.sizeOf(99), 0)

	const same = Virtualizer.layout({
		count = 4,
		gap = 4,
		paddingStart = 10,
		paddingEnd = 10,
		size = sizeFn,
		previous = prev,
	})
	expect.eq(same.total, prev.total)
	const grown = Virtualizer.layout({
		count = 6,
		gap = 4,
		paddingStart = 10,
		paddingEnd = 10,
		size = sizeFn,
		previous = same,
	})
	expect.eq(grown.sizeOf(6), 60)
	const shrunk = Virtualizer.layout({
		count = 2,
		gap = 4,
		paddingStart = 10,
		paddingEnd = 10,
		size = sizeFn,
		previous = grown,
	})
	expect.eq(shrunk.total, 10 + 10 + 4 + 20 + 10)
	-- Non-linear branch (extending from an earlier snapshot whose shared tail has already advanced).
	const branched = Virtualizer.layout({
		count = 5,
		gap = 4,
		paddingStart = 10,
		paddingEnd = 10,
		size = sizeFn,
		previous = same,
	})
	expect.eq(branched.sizeOf(5), 50)

	-- Horizontal axis ("x") and grid columns mount headlessly via simEnv.
	const simEnv = Helpers.sert.env.new({
		isClient = true,
		signalBehavior = "Immediate",
		datatypes = Compat,
	})
	const fluxCompat = require("@flux/Compat") :: any
	const prevInst = fluxCompat.Instance
	fluxCompat.Instance = simEnv.Instance

	const ok, err = pcall(function()
		const horizScroller = simEnv.Instance.new("ScrollingFrame")
		horizScroller.Size = Compat.UDim2.fromOffset(200, 80)
		const hView = Virtualizer.new(horizScroller :: any, {
			count = 40,
			size = 50,
			gap = 5,
			horizontal = true,
			paddingStart = 8,
			paddingEnd = 8,
			render = function()
				return simEnv.Instance.new("Frame") :: any
			end,
		})
		Flux.flush()
		expect.eq(horizScroller.CanvasSize.X.Offset, hView.layout:get().total)
		hView.scrollToIndex(20, "center")
		expect(horizScroller.CanvasPosition.X > 0, "horizontal scrollToIndex updates CanvasPosition.X")
		hView:Destroy()

		const gridScroller = simEnv.Instance.new("ScrollingFrame")
		gridScroller.Size = Compat.UDim2.fromOffset(300, 120)
		const gView = Virtualizer.new(gridScroller :: any, {
			count = 30,
			size = 40,
			gap = 6,
			columns = 3,
			render = function()
				return simEnv.Instance.new("Frame") :: any
			end,
		})
		Flux.flush()
		const el = gView.elementOf(2)
		expect(el ~= nil, "grid column item mounted")
		gView.scrollToIndex(25, "end")
		gView:Destroy()
	end)
	fluxCompat.Instance = prevInst
	simEnv:shutdown()
	if not ok then
		error(err, 0)
	end
end)

test("virtualizer · maxPool = 0 destroys evicted slots cleanly and preserves caller Flux contexts", function()
	const simEnv = Helpers.sert.env.new({
		isClient = true,
		signalBehavior = "Immediate",
		datatypes = Compat,
	})
	const fluxCompat = require("@flux/Compat") :: any
	const prevInst = fluxCompat.Instance
	fluxCompat.Instance = simEnv.Instance

	const ok, err = pcall(function()
		-- (a) maxPool = 0 evicts and destroys slot scopes/elements without retaining dead scopes on a parent owner.
		const scroller = simEnv.Instance.new("ScrollingFrame")
		scroller.Size = Compat.UDim2.fromOffset(200, 200)
		const evictCount = Flux.signal(60)
		local created = 0
		local cleaned = 0
		local destroyedElements = 0
		const slotOwners: { any } = {}
		const view = Virtualizer.new(scroller :: any, {
			count = evictCount,
			size = 50,
			overscan = 0,
			maxPool = 0,
			render = function(index)
				created += 1
				table.insert(slotOwners, Flux.getOwner())
				Flux.cleanup(function()
					cleaned += 1
				end)
				const frame = simEnv.Instance.new("Frame")
				frame.Destroying:Connect(function()
					destroyedElements += 1
				end)
				Flux.computed(function()
					return index()
				end)
				return frame :: any
			end,
		})
		Flux.flush()
		const initialCreated = created
		expect(initialCreated >= 4, "initial visible slots created")
		expect.eq(cleaned, 0, "no slots cleaned before eviction")

		-- Shrink and regrow count repeatedly so excess slots are evicted instead of pooled (maxPool = 0).
		for _ = 1, 3 do
			evictCount:set(1)
			Flux.flush()
			evictCount:set(60)
			Flux.flush()
		end
		const active = view.range:peek().last - view.range:peek().first + 1
		expect(created > initialCreated, "shrinking and regrowing with maxPool = 0 creates fresh slots")
		expect.eq(cleaned, created - active, "every evicted slot ran Flux.cleanup immediately")
		expect.eq(destroyedElements, created - active, "every evicted slot element was destroyed")

		-- Verify each slot scope is root-owned (no parent slotOwner retaining dead child scopes).
		for _, owner in slotOwners do
			expect(owner ~= nil, "render runs inside its own slot scope")
		end

		view:Destroy()
		expect.eq(cleaned, created, "Destroy cleans remaining live slots")
		expect.eq(destroyedElements, created, "Destroy destroys remaining live slot elements")
		scroller:Destroy()

		-- (b) Caller Flux contexts provided around Virtualizer.new stay readable in render and reactive option getters.
		const Theme = Flux.context("default")
		const RowHeight = Flux.context(20)
		const GapCtx = Flux.context(0)
		const KeyPrefix = Flux.context("none")
		const countSig = Flux.signal(2)
		const seenRenderThemes: { string } = {}
		const seenComputedThemes: { string } = {}
		const seenKeys: { string } = {}
		local seenPausedTheme: string? = nil

		const ctxScroller = simEnv.Instance.new("ScrollingFrame")
		ctxScroller.Size = Compat.UDim2.fromOffset(200, 100)
		local ctxView: any = nil
		Theme:provide("dark", function()
			RowHeight:provide(44, function()
				GapCtx:provide(6, function()
					KeyPrefix:provide("k-", function()
						ctxView = Virtualizer.new(ctxScroller :: any, {
							count = function()
								return if Theme:get() == "dark" then countSig:get() else 0
							end,
							size = function()
								return RowHeight:get()
							end,
							gap = function()
								return GapCtx:get()
							end,
							columns = function()
								return if Theme:get() == "dark" then 2 else 1
							end,
							paused = function()
								seenPausedTheme = Theme:get()
								return Theme:get() == "dark"
							end,
							key = function(i: number)
								const k = `{KeyPrefix:get()}{i}`
								table.insert(seenKeys, k)
								return k
							end,
							overscan = 0,
							maxPool = 0,
							render = function(index)
								table.insert(seenRenderThemes, Theme:get())
								const label = Flux.computed(function()
									return `{Theme:get()}:{index() or 0}`
								end)
								Flux.effect(function()
									table.insert(seenComputedThemes, label:get())
								end)
								return simEnv.Instance.new("Frame") :: any
							end,
						})
					end)
				end)
			end)
		end)
		Flux.flush()

		-- Outside provide(), active contexts are back to defaults; reactive updates and new slots must still read captured contexts.
		expect.eq(Theme:get(), "default")
		expect.eq(ctxView.layout:get().count, 2, "count getter read Theme context")
		expect.eq(ctxView.layout:get().columns, 2, "columns getter read Theme context")
		expect.eq(ctxView.layout:get().sizeOf(1), 44, "size getter read RowHeight context")
		expect(seenRenderThemes[1] == "dark", "initial render read Theme context")
		expect(string.sub(seenComputedThemes[1] or "", 1, 5) == "dark:", "computed inside render read Theme context")

		-- Trigger reactive re-evaluation and new slot creation after provide() returned.
		const beforeRenderCount = #seenRenderThemes
		countSig:set(40)
		Flux.flush()
		ctxView.scrollToIndex(30, "start")
		Flux.flush()
		expect.eq(ctxView.layout:get().count, 40, "count getter still reads captured Theme after provide returns")
		expect.eq(ctxView.layout:get().columns, 2, "columns getter still reads captured Theme after provide returns")
		expect.eq(
			ctxView.layout:get().sizeOf(1),
			44,
			"size getter still reads captured RowHeight after provide returns"
		)
		expect(#seenRenderThemes > beforeRenderCount, "scrolled slots invoked render outside provide")
		for _, seen in seenRenderThemes do
			expect.eq(seen, "dark", "every render call sees captured Theme context")
		end
		for _, seen in seenComputedThemes do
			expect.eq(string.sub(seen, 1, 5), "dark:", "every computed inside render sees captured Theme context")
		end
		expect(#seenKeys > 0, "key callback ran during scrolled anchor recording")
		for _, k in seenKeys do
			expect.eq(string.sub(k, 1, 2), "k-", "key callback sees captured KeyPrefix context")
		end

		ctxView:Destroy()
		ctxScroller:Destroy()

		-- Also verify rowSize callback and paused (without key) preserve caller context across reactive updates.
		const varScroller = simEnv.Instance.new("ScrollingFrame")
		varScroller.Size = Compat.UDim2.fromOffset(200, 100)
		const varCount = Flux.signal(5)
		local varView: any = nil
		Theme:provide("dark", function()
			RowHeight:provide(30, function()
				varView = Virtualizer.new(varScroller :: any, {
					count = varCount,
					rowSize = function(row: number)
						return RowHeight:get() + row
					end,
					anchorPrepend = true,
					paused = function()
						seenPausedTheme = Theme:get()
						return Theme:get() == "dark"
					end,
					overscan = 0,
					render = function()
						return simEnv.Instance.new("Frame") :: any
					end,
				})
			end)
		end)
		Flux.flush()
		expect.eq(varView.layout:get().sizeOf(1), 31, "rowSize reads captured RowHeight initially")
		varCount:set(12)
		Flux.flush()
		expect.eq(
			varView.layout:get().sizeOf(10),
			40,
			"rowSize reads captured RowHeight on segment growth outside provide"
		)
		expect.eq(seenPausedTheme, "dark", "paused getter reads captured Theme context outside provide")
		varView:Destroy()
		varScroller:Destroy()
	end)
	fluxCompat.Instance = prevInst
	simEnv:shutdown()
	if not ok then
		error(err, 0)
	end
end)

test("virtualizer · watches ancestor/child UIScale signals and cleans up on destroy", function()
	const simEnv = Helpers.sert.env.new({
		isClient = true,
		signalBehavior = "Immediate",
		datatypes = Compat,
	})
	const fluxCompat = require("@flux/Compat") :: any
	const prevInst = fluxCompat.Instance
	fluxCompat.Instance = simEnv.Instance

	const ok, err = pcall(function()
		const screen = simEnv.Instance.new("ScreenGui")
		screen.Parent = simEnv.LocalPlayer.PlayerGui
		const ancestor = simEnv.Instance.new("Frame")
		ancestor.Size = Compat.UDim2.fromOffset(200, 100)
		ancestor.Parent = screen
		const existingScale = simEnv.Instance.new("UIScale")
		existingScale.Scale = 1
		existingScale.Parent = ancestor

		const scroller = simEnv.Instance.new("ScrollingFrame")
		scroller.Size = Compat.UDim2.fromOffset(200, 100)
		scroller.Parent = ancestor

		const view = Virtualizer.new(scroller :: any, {
			count = 50,
			size = 20,
			overscan = 0,
			render = function()
				return simEnv.Instance.new("Frame") :: any
			end,
		})
		Flux.flush()
		const initialRange = view.range:get()
		expect(initialRange.last >= initialRange.first, "initial rows render")

		-- Mutate existing ancestor UIScale, add/remove child UIScale, and resize AbsoluteWindowSize.
		existingScale.Scale = 2
		const childScale = simEnv.Instance.new("UIScale")
		childScale.Scale = 0.5
		childScale.Parent = scroller
		childScale.Scale = 1.5
		childScale.Parent = nil
		scroller.Size = Compat.UDim2.fromOffset(200, 200)
		Flux.flush()
		expect(view.range:get().last > initialRange.last, "window resize refreshes range with scaleDirty invalidated")

		-- Reparent to a new ancestor with its own UIScale and verify destroy cleans up scale listeners.
		const otherAncestor = simEnv.Instance.new("Frame")
		otherAncestor.Size = Compat.UDim2.fromOffset(200, 200)
		otherAncestor.Parent = screen
		const otherScale = simEnv.Instance.new("UIScale")
		otherScale.Scale = 1
		otherScale.Parent = otherAncestor
		scroller.Parent = otherAncestor
		otherScale.Scale = 2

		view:Destroy()
		otherScale.Scale = 0.5
		existingScale.Scale = 1
		childScale:Destroy()
		screen:Destroy()
	end)
	fluxCompat.Instance = prevInst
	simEnv:shutdown()
	if not ok then
		error(err, 0)
	end
end)

ctest("virtualizer · reacts to ancestor and child UIScale changes without Geometry.sync()", function()
	const gui = Helpers.screen("FluxPrimitives.VirtualizerUIScaleSpec")
	const holder = Flux.new "Frame" {
		Size = UDim2.fromOffset(240, 100),
		BackgroundTransparency = 1,
		Parent = gui,
	} :: Frame
	const ancestorScale = Instance.new("UIScale")
	ancestorScale.Scale = 1
	ancestorScale.Parent = holder

	const scroller = Flux.new "ScrollingFrame" {
		Size = UDim2.fromScale(1, 1),
		CanvasSize = UDim2.fromOffset(0, 0),
		ScrollBarThickness = 0,
		Parent = holder,
	} :: ScrollingFrame
	Helpers.frames(1)

	const view = Virtualizer.new(scroller, {
		count = 100,
		size = 20,
		overscan = 0,
		render = function()
			return Flux.new "Frame" { Size = UDim2.fromOffset(200, 20) }
		end,
	})
	Helpers.frames(1)
	const initialCount = view.range:get().last - view.range:get().first + 1
	expect.eq(initialCount, 5, "initial unscaled 100px window shows 5 rows of 20px")

	-- Halving ancestor UIScale halves AbsoluteWindowSize; without live scale invalidation visible rows would halve.
	ancestorScale.Scale = 0.5
	Helpers.frames(2)
	const afterHalf = view.range:get().last - view.range:get().first + 1
	expect.eq(afterHalf, 5, "ancestor UIScale change updates Virtualizer scale without Geometry.sync()")

	-- Adding and removing a direct child UIScale on scroller also keeps unscaled row count accurate.
	const childScale = Instance.new("UIScale")
	childScale.Scale = 2
	childScale.Parent = scroller
	Helpers.frames(2)
	const afterChild = view.range:get().last - view.range:get().first + 1
	expect.eq(afterChild, 5, "child UIScale ChildAdded updates Virtualizer scale without Geometry.sync()")

	childScale:Destroy()
	Helpers.frames(2)
	const afterRemove = view.range:get().last - view.range:get().first + 1
	expect.eq(afterRemove, 5, "child UIScale ChildRemoved updates Virtualizer scale without Geometry.sync()")

	view:Destroy()
	gui:Destroy()
end)

test("virtualizer · maxPool = math.huge preserves unbounded pooling instead of collapsing to 0", function()
	const simEnv = Helpers.sert.env.new({
		isClient = true,
		signalBehavior = "Immediate",
		datatypes = Compat,
	})
	const fluxCompat = require("@flux/Compat") :: any
	const prevInst = fluxCompat.Instance
	fluxCompat.Instance = simEnv.Instance

	const ok, err = pcall(function()
		const screen = simEnv.Instance.new("ScreenGui")
		screen.Parent = simEnv.LocalPlayer.PlayerGui

		const function measureReuse(maxPool: number): number
			const scroller = simEnv.Instance.new("ScrollingFrame")
			scroller.Size = Compat.UDim2.fromOffset(200, 100)
			scroller.Parent = screen
			const countSig = Flux.signal(20)
			local renders = 0
			const view = Virtualizer.new(scroller :: any, {
				count = countSig,
				size = 20,
				overscan = 0,
				maxPool = maxPool,
				render = function()
					renders += 1
					return simEnv.Instance.new("Frame") :: any
				end,
			})
			Flux.flush()
			const initialRenders = renders
			-- Evict all visible slots by dropping count to 0, then grow back to 20.
			countSig:set(0)
			Flux.flush()
			countSig:set(20)
			Flux.flush()
			view:Destroy()
			scroller:Destroy()
			return renders - initialRenders
		end

		expect.eq(measureReuse(math.huge), 0, "maxPool = math.huge pools all evicted slots for reuse")
		expect(measureReuse(0) > 0, "maxPool = 0 destroys evicted slots and re-renders on return")
		screen:Destroy()
	end)

	fluxCompat.Instance = prevInst
	simEnv:shutdown()
	if not ok then
		error(err, 0)
	end
end)

test("virtualizer · a layout change writes only the rows it moves", function()
	const fluxCompat = require("@flux/Compat") :: any
	const prevInst = fluxCompat.Instance
	fluxCompat.Instance = table.freeze({})
	const UDim2, Vector2 = Compat.UDim2, Compat.Vector2
	const writes: { [string]: number } = {}
	const ok, err = pcall(function()
		const signals: { [string]: any } = {}
		const scroller: any = {
			AutomaticCanvasSize = Compat.Enum.AutomaticSize.None,
			CanvasSize = UDim2.new(),
			CanvasPosition = Vector2.zero,
			AbsoluteWindowSize = Vector2.new(300, 100),
			AncestryChanged = Helpers.fakeSignal(),
			Destroying = Helpers.fakeSignal(),
			GetPropertyChangedSignal = function(_, prop: string)
				signals[prop] = signals[prop] or Helpers.fakeSignal()
				return signals[prop]
			end,
		}
		const count, columns, paddingStart = Flux.signal(20), Flux.signal(1), Flux.signal(0)
		const view = Virtualizer.new(scroller, {
			count = count,
			columns = columns,
			gap = 4,
			paddingStart = paddingStart,
			size = 20,
			overscan = 0,
			render = function()
				const props: any = { Destroy = function() end }
				return setmetatable({}, {
					__index = props,
					__newindex = function(_, key: string, value: any)
						writes[key] = (writes[key] or 0) + 1
						props[key] = value
					end,
				}) :: any
			end,
		})
		Flux.flush()
		const visible = view.range:peek().last
		expect(visible > 1 and writes.Position == visible and writes.Size == visible, "each new row is placed once")

		table.clear(writes)
		count:set(40)
		Flux.flush()
		expect.eq(writes, {}, "appending past the view leaves the rows in view alone")

		paddingStart:set(10)
		Flux.flush()
		expect(writes.Position == view.range:peek().last and writes.Size == nil, "moved rows keep their size")
		expect.eq(view.elementOf(2).Position, UDim2.fromOffset(0, 34))

		columns:set(2)
		Flux.flush()
		expect.eq(view.elementOf(2).Position, UDim2.new(0.5, 2, 0, 10), "a column change moves the row")
		expect.eq(view.elementOf(2).Size, UDim2.new(0.5, -2, 0, 20))
		view:Destroy()
	end)
	fluxCompat.Instance = prevInst
	if not ok then
		error(err, 0)
	end
end)

-- A scroller that keeps `CanvasPosition` inside the canvas when it is written, as the engine does. Shrinking the canvas
-- moves nothing by itself: the engine clamps the position in a later layout pass.
const function withScroller(run: (scroller: any) -> ())
	const fluxCompat = require("@flux/Compat") :: any
	const prevInst = fluxCompat.Instance
	fluxCompat.Instance = table.freeze({})
	const moved = Helpers.fakeSignal()
	const state = {
		AutomaticCanvasSize = Compat.Enum.AutomaticSize.None,
		CanvasSize = Compat.UDim2.new(),
		CanvasPosition = Compat.Vector2.zero,
		AbsoluteWindowSize = Compat.Vector2.new(300, 100),
		AncestryChanged = Helpers.fakeSignal(),
		Destroying = Helpers.fakeSignal(),
		GetPropertyChangedSignal = function(_, prop: string)
			return if prop == "CanvasPosition" then moved else Helpers.fakeSignal()
		end,
	} :: any
	const scroller: any = setmetatable({}, {
		__index = state,
		__newindex = function(_, key: string, value: any)
			if key ~= "CanvasPosition" then
				state[key] = value
				return
			end
			const last = math.max(0, state.CanvasSize.Y.Offset - state.AbsoluteWindowSize.Y)
			const at = Compat.Vector2.new(value.X, math.clamp(value.Y, 0, last))
			if at ~= state.CanvasPosition then
				state.CanvasPosition = at
				moved:Fire()
			end
		end,
	})
	const ok, err = pcall(run, scroller)
	fluxCompat.Instance = prevInst
	if not ok then
		error(err, 0)
	end
end

const function fakeRow(): any
	return { Destroy = function() end }
end

const function ids(first: number, last: number): { number }
	const list = {}
	for id = first, last do
		table.insert(list, id)
	end
	return list
end

const function keyedList(scroller: any, list: any, options: { [string]: any }?): any
	const all: { [string]: any } = {
		count = function()
			return #list:get()
		end,
		key = function(index: number)
			return list:peek()[index]
		end,
		render = fakeRow,
	}
	for name, value in options or { size = 20 } do
		all[name] = value
	end
	const view = Virtualizer.new(scroller, all :: any)
	Flux.flush()
	return view
end

const function scrollBy(scroller: any, distance: number)
	scroller.CanvasPosition += Compat.Vector2.new(0, distance)
end

test("virtualizer · nearest moves the least distance to a row taller than the view", function()
	const layout = Virtualizer.layout({ count = 5, size = 200 })
	expect.eq(Virtualizer.scrollOffset(layout, 2, 0, 50), 200, "from above, its top edge")
	expect.eq(Virtualizer.scrollOffset(layout, 2, 500, 50), 350, "from below, its bottom edge")
	expect.eq(Virtualizer.scrollOffset(layout, 2, 0, 50, "end"), 350)
	expect.eq(Virtualizer.scrollOffset(layout, 2, 500, 50, "start"), 200)
end)

test("virtualizer · scrollToIndex right after a prepend stays where it scrolled", function()
	withScroller(function(scroller)
		const list = Flux.signal(ids(1, 100))
		const view = keyedList(scroller, list)
		scrollBy(scroller, 400)
		list:set(ids(-4, 100))
		view.scrollToIndex(50, "start")
		expect.eq(scroller.CanvasPosition.Y, 980, "keyed")
		list:set(ids(-9, 100))
		Flux.flush()
		expect.eq(scroller.CanvasPosition.Y, 1080, "and the next prepend holds it there")
		view:Destroy()
	end)
	withScroller(function(scroller)
		const count = Flux.signal(100)
		const view = Virtualizer.new(scroller, {
			count = count,
			size = 20,
			anchorPrepend = true,
			render = fakeRow,
		})
		Flux.flush()
		scrollBy(scroller, 400)
		count:set(105)
		view.scrollToIndex(50, "start")
		expect.eq(scroller.CanvasPosition.Y, 980, "anchorPrepend")
		view:Destroy()
	end)
end)

test("virtualizer · a keyed view stays on its row when most of the list goes away", function()
	withScroller(function(scroller)
		const list = Flux.signal(ids(1, 1000))
		const view = keyedList(scroller, list)
		scrollBy(scroller, 899 * 20 + 5)
		const kept = ids(861, 960)
		list:set(kept)
		Flux.flush()
		expect.eq(kept[40], 900)
		expect.eq(scroller.CanvasPosition.Y, 39 * 20 + 5)
		view:Destroy()
	end)
end)

test("virtualizer · a keyed view stays on its row when rows above it change height", function()
	withScroller(function(scroller)
		const list = Flux.signal(ids(1, 100))
		const tall = Flux.signal(20)
		const view = keyedList(scroller, list, {
			rowSize = function(row: number)
				return if row == 1 then tall:get() else 20
			end,
		})
		scrollBy(scroller, 405)
		tall:set(60)
		Flux.flush()
		expect.eq(scroller.CanvasPosition.Y, 445)
		tall:set(20)
		scrollBy(scroller, 30)
		Flux.flush()
		expect.eq(scroller.CanvasPosition.Y, 435, "a scroll in the same frame counts too")
		list:set(ids(-4, 100))
		scrollBy(scroller, 30)
		Flux.flush()
		expect.eq(scroller.CanvasPosition.Y, 565, "also with rows arriving above")
		view:Destroy()
	end)
end)

test("virtualizer · a list that shrinks under the view shows its last rows at once", function()
	withScroller(function(scroller)
		const count = Flux.signal(1000)
		local builds, emptied = 0, 0
		const view = Virtualizer.new(scroller, {
			count = count,
			size = 20,
			overscan = 0,
			render = function(index)
				builds += 1
				Flux.effect(function()
					if index:get() == nil then
						emptied += 1
					end
				end)
				return fakeRow()
			end,
		})
		Flux.flush()
		scrollBy(scroller, 19900)
		Flux.flush()
		const built = builds
		count:set(500)
		Flux.flush()
		expect.eq(view.range:peek(), { first = 496, last = 500 })
		expect(view.elementOf(500) ~= nil, "the last row is built")
		expect.eq({ builds, emptied }, { built, 0 }, "from the rows that were in view")
		view:Destroy()
	end)
end)

test("virtualizer · one row's height change measures only the rows near it", function()
	withScroller(function(scroller)
		const tall = Flux.signal(20)
		local measured = 0
		const view = Virtualizer.new(scroller, {
			count = 10000,
			rowSize = function(row: number)
				measured += 1
				return if row == 5000 then tall:get() else 20
			end,
			render = fakeRow,
		})
		Flux.flush()
		expect.eq(measured, 10000, "each row once at first")
		measured = 0
		tall:set(50)
		Flux.flush()
		expect(measured > 0 and measured <= 1000, `{measured} rows measured again`)
		expect.eq(view.layout:peek().offsetOf(5001), 5000 * 20 + 30)
		expect.eq(view.layout:peek().total, 10000 * 20 + 30)
		view:Destroy()
	end)
end)

test("virtualizer · Virtualizer.each, Virtualizer.of, and non-nil pooled index/item retention", function()
	withScroller(function(scroller)
		type Entry = { id: string, title: string }
		const items = Flux.signal({
			{ id = "a", title = "Alpha" },
			{ id = "b", title = "Bravo" },
			{ id = "c", title = "Charlie" },
			{ id = "d", title = "Delta" },
			{ id = "e", title = "Echo" },
			{ id = "f", title = "Foxtrot" },
			{ id = "g", title = "Golf" },
			{ id = "h", title = "Hotel" },
		} :: { Entry })

		local nilSeen = 0
		const observedIndices: { any } = {}
		const observedItems: { any } = {}
		const view = Virtualizer.each(scroller, items, {
			size = 40,
			overscan = 0,
			key = function(item: Entry, _index: number)
				return item.id
			end,
			render = function(item, index)
				table.insert(observedItems, item)
				table.insert(observedIndices, index)
				const row = fakeRow()
				Flux.effect(function()
					const entry = item:get()
					const idx = index:get()
					if entry == nil or idx == nil then
						nilSeen += 1
					else
						row.Text = `{idx}:{entry.title}`
					end
				end)
				return row
			end,
		})
		Flux.flush()

		expect.eq(Virtualizer.of(scroller), view, "Virtualizer.of resolves active virtualizer on scroller")
		expect.eq(view.layout:get().count, 8, "Virtualizer.each derives count from items list")
		expect.eq((view.elementOf(1) :: any).Text, "1:Alpha")
		expect.eq(nilSeen, 0)

		-- Shrink list to 1 item so excess rendered slots move into hidden pool: pooled index & item stay non-nil!
		items:set({ { id = "z", title = "Zulu" } })
		Flux.flush()
		expect.eq(nilSeen, 0, "pooled hidden slots retain last valid item and numeric index without emitting nil")
		for _, idxNode in observedIndices do
			expect(type(idxNode:peek()) == "number", "pooled index node retains a number")
		end
		for _, itemNode in observedItems do
			expect(type(itemNode:peek()) == "table", "pooled item node retains last valid item")
		end
		expect.eq((view.elementOf(1) :: any).Text, "1:Zulu")

		view:Destroy()
		expect.eq(Virtualizer.of(scroller), nil, "Destroy clears Virtualizer.of registry entry")
	end)
end)
