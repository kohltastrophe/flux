--!strict
--!optimize 2
--[[
Windowed list and grid virtualizer for `ScrollingFrame`: renders only visible items plus overscan rows and pools item
instances as the user scrolls so large collections pay only for on-screen elements.

```luau
const list = Virtualizer.each(scroller, rows, { size = 48, render = row })
```

[Open Documentation](https://flux.kohl.gg/guide/packages/primitives)
]]

const Flux = require("./Flux")
const Geometry = require("./Geometry")
const Handles = require("./Handles")
const Internal = require("./Internal")
const Testing = require("./Testing")

const Compat = Flux.Compat
const Enum = Compat.Enum
const UDim = Compat.UDim
const UDim2 = Compat.UDim2
const Vector2 = Compat.Vector2

--[[
Target alignment when scrolling an item into view via `Virtualizer.scrollOffset` or `scrollToIndex`.

[Open Documentation](https://flux.kohl.gg/api/Virtualizer#align)
]]
export type Align = "start" | "center" | "end" | "nearest"

--[[
Inputs for `Virtualizer.layout` describing item count, row sizing, spacing, and optional incremental prefix reuse.

[Open Documentation](https://flux.kohl.gg/api/Virtualizer#layoutoptions)
]]
export type LayoutOptions = {
	--[[
	Total number of items in the collection.

	[Open Documentation](https://flux.kohl.gg/api/Virtualizer#layoutoptions)
	]]
	count: number,
	--[[
	Row length along the scroll axis: a fixed pixel size or a 1-based `(row) -> number` callback.

	[Open Documentation](https://flux.kohl.gg/api/Virtualizer#layoutoptions)
	]]
	size: number | (row: number) -> number,
	--[[
	Pixel gap inserted between consecutive rows (`0` by default).

	[Open Documentation](https://flux.kohl.gg/api/Virtualizer#layoutoptions)
	]]
	gap: number?,
	--[[
	Leading canvas padding in pixels before row 1 (`0` by default).

	[Open Documentation](https://flux.kohl.gg/api/Virtualizer#layoutoptions)
	]]
	paddingStart: number?,
	--[[
	Trailing canvas padding in pixels after the final row (`0` by default).

	[Open Documentation](https://flux.kohl.gg/api/Virtualizer#layoutoptions)
	]]
	paddingEnd: number?,
	--[[
	Items per row (`1` by default).

	[Open Documentation](https://flux.kohl.gg/api/Virtualizer#layoutoptions)
	]]
	columns: number?,
	--[[
	Optional prior layout whose cached prefix sums can extend incrementally as `count` grows.

	[Open Documentation](https://flux.kohl.gg/api/Virtualizer#layoutoptions)
	]]
	previous: Layout?,
}

--[[
Immutable row-geometry snapshot produced by `Virtualizer.layout`.

[Open Documentation](https://flux.kohl.gg/api/Virtualizer#layout)
]]
export type Layout = {
	--[[
	Total item count represented by this layout.

	[Open Documentation](https://flux.kohl.gg/api/Virtualizer#layout)
	]]
	read count: number,
	--[[
	Total row count (`math.ceil(count / columns)`).

	[Open Documentation](https://flux.kohl.gg/api/Virtualizer#layout)
	]]
	read rows: number,
	--[[
	Items per row (at least `1`).

	[Open Documentation](https://flux.kohl.gg/api/Virtualizer#layout)
	]]
	read columns: number,
	--[[
	Total canvas length along the scroll axis including `paddingStart` and `paddingEnd`.

	[Open Documentation](https://flux.kohl.gg/api/Virtualizer#layout)
	]]
	read total: number,
	--[[
	Returns the starting pixel offset along the scroll axis for the row containing 1-based item `index`.

	[Open Documentation](https://flux.kohl.gg/api/Virtualizer#layout)
	]]
	read offsetOf: (index: number) -> number,
	--[[
	Returns the pixel length along the scroll axis for the row containing 1-based item `index`.

	[Open Documentation](https://flux.kohl.gg/api/Virtualizer#layout)
	]]
	read sizeOf: (index: number) -> number,
	--[[
	Returns the clamped 1-based row index covering `offset`, or `0` when the layout is empty.

	[Open Documentation](https://flux.kohl.gg/api/Virtualizer#layout)
	]]
	read rowAt: (offset: number) -> number,
}

--[[
Inclusive 1-based item index window; `last < first` indicates an empty range.

[Open Documentation](https://flux.kohl.gg/api/Virtualizer#range)
]]
export type Range = {
	--[[
	First 1-based item index in range.

	[Open Documentation](https://flux.kohl.gg/api/Virtualizer#range)
	]]
	first: number,
	--[[
	Last 1-based item index in range (less than `first` when empty).

	[Open Documentation](https://flux.kohl.gg/api/Virtualizer#range)
	]]
	last: number,
}

--[[
Shared configuration shape parameterized by uniform `Size` or variable `RowSize` for `Virtualizer.Options`.

[Open Documentation](https://flux.kohl.gg/api/Virtualizer#mountoptions)
]]
export type MountOptions<Size, RowSize> = {
	--[[
	Reactive total item count.

	[Open Documentation](https://flux.kohl.gg/api/Virtualizer#mountoptions)
	]]
	count: Flux.Reactive<number>,
	--[[
	Reactive uniform row size in pixels.

	[Open Documentation](https://flux.kohl.gg/api/Virtualizer#mountoptions)
	]]
	size: Size,
	--[[
	1-based callback for variable row heights.

	[Open Documentation](https://flux.kohl.gg/api/Virtualizer#mountoptions)
	]]
	rowSize: RowSize,
	--[[
	Reactive pixel gap between rows (`0` by default).

	[Open Documentation](https://flux.kohl.gg/api/Virtualizer#mountoptions)
	]]
	gap: Flux.Reactive<number>?,
	--[[
	Reactive leading canvas padding in pixels (`0` by default).

	[Open Documentation](https://flux.kohl.gg/api/Virtualizer#mountoptions)
	]]
	paddingStart: Flux.Reactive<number>?,
	--[[
	Reactive trailing canvas padding in pixels (`0` by default).

	[Open Documentation](https://flux.kohl.gg/api/Virtualizer#mountoptions)
	]]
	paddingEnd: Flux.Reactive<number>?,
	--[[
	Reactive column count per row (`1` by default).

	[Open Documentation](https://flux.kohl.gg/api/Virtualizer#mountoptions)
	]]
	columns: Flux.Reactive<number>?,
	--[[
	Extra rows built past each viewport edge (`2` by default).

	[Open Documentation](https://flux.kohl.gg/api/Virtualizer#mountoptions)
	]]
	overscan: number?,
	--[[
	Builds an item `GuiObject` driven by a reactive 1-based `index` node (retaining its last valid index while pooled).

	[Open Documentation](https://flux.kohl.gg/api/Virtualizer#mountoptions)
	]]
	render: (index: Flux.Node<number>) -> GuiObject,
	--[[
	Stable identity key per index, so the view stays on its first item when rows above it arrive, leave, or change
	height. Needs a `count` that changes with the list, such as `function() return #rows:get() end`.

	[Open Documentation](https://flux.kohl.gg/api/Virtualizer#mountoptions)
	]]
	key: ((index: number) -> unknown)?,
	--[[
	Reactive cross-axis size of the canvas (`UDim.new(0, 0)` by default).

	[Open Documentation](https://flux.kohl.gg/api/Virtualizer#mountoptions)
	]]
	crossSize: Flux.Reactive<UDim>?,
	--[[
	Scroll horizontally along X instead of vertically along Y.

	[Open Documentation](https://flux.kohl.gg/api/Virtualizer#mountoptions)
	]]
	horizontal: boolean?,
	--[[
	Hold the viewport scroll position when items are prepended above a scrolled or paused view without item keys.
	Leave nil/false when appending to the bottom so growing the list does not shift the scroll offset.

	[Open Documentation](https://flux.kohl.gg/api/Virtualizer#mountoptions)
	]]
	anchorPrepend: boolean?,
	--[[
	Reactive pause flag used with `anchorPrepend` when the viewport offset is at `0`.

	[Open Documentation](https://flux.kohl.gg/api/Virtualizer#mountoptions)
	]]
	paused: Flux.Reactive<boolean>?,
	--[[
	Maximum number of hidden pooled item elements retained when the visible window shrinks (defaults to `math.max(16, visibleCount)`).

	[Open Documentation](https://flux.kohl.gg/api/Virtualizer#mountoptions)
	]]
	maxPool: number?,
}

--[[
Configures `Virtualizer.new`. Supply either a uniform reactive `size` or a `rowSize` callback for variable heights.

[Open Documentation](https://flux.kohl.gg/api/Virtualizer#options)
]]
export type Options = MountOptions<Flux.Reactive<number>, nil> | MountOptions<nil, (row: number) -> number>

--[[
Shared configuration shape parameterized by item `T` and uniform `Size` or variable `RowSize` for `Virtualizer.EachOptions`.

[Open Documentation](https://flux.kohl.gg/api/Virtualizer#eachmountoptions)
]]
export type EachMountOptions<T, Size, RowSize> = {
	--[[
	Reactive uniform row size in pixels.

	[Open Documentation](https://flux.kohl.gg/api/Virtualizer#eachmountoptions)
	]]
	size: Size,
	--[[
	1-based callback for variable row heights.

	[Open Documentation](https://flux.kohl.gg/api/Virtualizer#eachmountoptions)
	]]
	rowSize: RowSize,
	--[[
	Reactive pixel gap between rows (`0` by default).

	[Open Documentation](https://flux.kohl.gg/api/Virtualizer#eachmountoptions)
	]]
	gap: Flux.Reactive<number>?,
	--[[
	Reactive leading canvas padding in pixels (`0` by default).

	[Open Documentation](https://flux.kohl.gg/api/Virtualizer#eachmountoptions)
	]]
	paddingStart: Flux.Reactive<number>?,
	--[[
	Reactive trailing canvas padding in pixels (`0` by default).

	[Open Documentation](https://flux.kohl.gg/api/Virtualizer#eachmountoptions)
	]]
	paddingEnd: Flux.Reactive<number>?,
	--[[
	Reactive column count per row (`1` by default).

	[Open Documentation](https://flux.kohl.gg/api/Virtualizer#eachmountoptions)
	]]
	columns: Flux.Reactive<number>?,
	--[[
	Extra rows built past each viewport edge (`2` by default).

	[Open Documentation](https://flux.kohl.gg/api/Virtualizer#eachmountoptions)
	]]
	overscan: number?,
	--[[
	Builds an item `GuiObject` driven by reactive `item` and 1-based `index` nodes (retaining their last valid values while pooled).

	[Open Documentation](https://flux.kohl.gg/api/Virtualizer#eachmountoptions)
	]]
	render: (item: Flux.Node<T>, index: Flux.Node<number>) -> GuiObject,
	--[[
	Stable identity key per `(item, index)` so the view stays anchored on its top visible item when items above arrive, leave, or resize.

	[Open Documentation](https://flux.kohl.gg/api/Virtualizer#eachmountoptions)
	]]
	key: ((item: T, index: number) -> unknown)?,
	--[[
	Reactive cross-axis size of the canvas (`UDim.new(0, 0)` by default).

	[Open Documentation](https://flux.kohl.gg/api/Virtualizer#eachmountoptions)
	]]
	crossSize: Flux.Reactive<UDim>?,
	--[[
	Scroll horizontally along X instead of vertically along Y.

	[Open Documentation](https://flux.kohl.gg/api/Virtualizer#eachmountoptions)
	]]
	horizontal: boolean?,
	--[[
	Hold the viewport scroll position when items are prepended above a scrolled or paused view without item keys.

	[Open Documentation](https://flux.kohl.gg/api/Virtualizer#eachmountoptions)
	]]
	anchorPrepend: boolean?,
	--[[
	Reactive pause flag used with `anchorPrepend` when the viewport offset is at `0`.

	[Open Documentation](https://flux.kohl.gg/api/Virtualizer#eachmountoptions)
	]]
	paused: Flux.Reactive<boolean>?,
	--[[
	Maximum number of hidden pooled item elements retained when the visible window shrinks (defaults to `math.max(16, visibleCount)`).

	[Open Documentation](https://flux.kohl.gg/api/Virtualizer#eachmountoptions)
	]]
	maxPool: number?,
}

--[[
Configures `Virtualizer.each`. Supply either a uniform reactive `size` or a `rowSize` callback for variable heights.

[Open Documentation](https://flux.kohl.gg/api/Virtualizer#eachoptions)
]]
export type EachOptions<T> =
	EachMountOptions<T, Flux.Reactive<number>, nil>
	| EachMountOptions<T, nil, (row: number) -> number>

--[[
Handle returned by `Virtualizer.new` and `Virtualizer.each` exposing reactive scroll state and imperative scroll/lookup helpers.

[Open Documentation](https://flux.kohl.gg/api/Virtualizer#virtualizer-1)
]]
export type Virtualizer = {
	--[[
	Reactive `Layout` node derived from item count, sizing, spacing, and column options.

	[Open Documentation](https://flux.kohl.gg/api/Virtualizer#virtualizer-1)
	]]
	read layout: Flux.Node<Layout>,
	--[[
	Reactive `Range` currently mounted including overscan; `last < first` when nothing is built.

	[Open Documentation](https://flux.kohl.gg/api/Virtualizer#virtualizer-1)
	]]
	read range: Flux.Node<Range>,
	--[[
	Reactive scroll offset along the primary axis in layout units (DPI/UIScale-adjusted).

	[Open Documentation](https://flux.kohl.gg/api/Virtualizer#virtualizer-1)
	]]
	read offset: Flux.Node<number>,
	--[[
	Reactive viewport length along the primary axis in layout units.

	[Open Documentation](https://flux.kohl.gg/api/Virtualizer#virtualizer-1)
	]]
	read length: Flux.Node<number>,
	--[[
	Scrolls the `ScrollingFrame` so 1-based item `index` is visible using `align` (`"nearest"` by default) and flushes UI layout.

	[Open Documentation](https://flux.kohl.gg/api/Virtualizer#virtualizer-1)
	]]
	read scrollToIndex: (index: number, align: Align?) -> (),
	--[[
	Returns the currently mounted `GuiObject` displaying `index`, or `nil` if `index` is not built.

	[Open Documentation](https://flux.kohl.gg/api/Virtualizer#virtualizer-1)
	]]
	read elementOf: (index: number) -> GuiObject?,
	--[[
	Tears down reactive effects, destroys pooled and visible slots, and restores `ScrollingFrame` canvas properties.

	[Open Documentation](https://flux.kohl.gg/api/Virtualizer#virtualizer-1)
	]]
	read Destroy: (self: unknown) -> (),
}

const EMPTY_RANGE: Range = table.freeze({ first = 1, last = 0 }) :: any
const IS_ROBLOX = game ~= nil
const VIEW_EPSILON = 1e-3
const MAX_ANCHOR_SCAN = 512
const DEFAULT_MIN_POOL = 16
const MIN_SEGMENT_ROWS = 64

--- @ignore
type PrefixShared = {
	starts: { number },
	lengths: { number },
	tailRow: number,
	cursor: number,
}
--- @ignore
type PrefixCache = {
	size: (row: number) -> number,
	gap: number,
	paddingStart: number,
	columns: number,
	rows: number,
	shared: PrefixShared,
}
const prefixCaches: { [Layout]: PrefixCache } = setmetatable({}, { __mode = "k" }) :: any
const registry = Handles.new() :: Handles.Handles<ScrollingFrame, Virtualizer>

const Virtualizer = {}

const function finiteOr(value: number?, fallback: number): number
	if value ~= nil and math.isfinite(value) then
		return value
	end
	return fallback
end

--[[
Computes row positions and canvas length for `options.count` items. Fixed row sizes compute in O(1); variable row
sizes build prefix sums (extending `options.previous` incrementally when compatible) and binary-search `rowAt`.

[Open Documentation](https://flux.kohl.gg/api/Virtualizer#layout-1)
]]
function Virtualizer.layout(options: LayoutOptions): Layout
	const rawCount = finiteOr(options.count, 0)
	const count = math.max(0, math.floor(rawCount))
	const columns = math.max(1, math.floor(finiteOr(options.columns, 1)))
	const rows = math.ceil(count / columns)
	const gap = finiteOr(options.gap, 0)
	const paddingStart = finiteOr(options.paddingStart, 0)
	const paddingEnd = finiteOr(options.paddingEnd, 0)
	const size = options.size

	const function rowOf(index: number): number
		return math.floor((index - 1) / columns) + 1
	end

	if type(size) == "number" then
		const fixedSize = math.max(0, finiteOr(size, 0))
		const stride = fixedSize + gap
		const total = if rows > 0 and stride > 0
			then paddingStart + rows * fixedSize + (rows - 1) * gap + paddingEnd
			else 0
		return table.freeze({
			count = count,
			rows = rows,
			columns = columns,
			total = total,
			offsetOf = function(index: number): number
				return paddingStart + (rowOf(index) - 1) * stride
			end,
			sizeOf = function(_index: number): number
				return fixedSize
			end,
			rowAt = function(offset: number): number
				if rows == 0 or stride <= 0 or math.isnan(offset) then
					return 0
				end
				const row = math.floor((offset - paddingStart) / stride) + 1
				return math.clamp(row, 1, rows)
			end,
		})
	end

	-- starts[row] is where the row begins.
	const sizeOfRow = size :: (row: number) -> number
	const prev = options.previous
	const prevCache = if prev ~= nil then prefixCaches[prev] else nil
	local starts: { number }
	local lengths: { number }
	local cursor: number
	local shared: PrefixShared

	local fromRow = 1
	if
		prevCache ~= nil
		and prevCache.size == sizeOfRow
		and prevCache.gap == gap
		and prevCache.paddingStart == paddingStart
		and prevCache.columns == columns
	then
		const prevRows = prevCache.rows
		const prevShared = prevCache.shared
		const linear = prevShared.tailRow == prevRows
		if rows == prevRows and linear then
			starts = prevShared.starts
			lengths = prevShared.lengths
			cursor = prevShared.cursor
			shared = prevShared
			fromRow = rows + 1
		elseif rows > prevRows and linear then
			starts = prevShared.starts
			lengths = prevShared.lengths
			cursor = prevShared.cursor
			shared = prevShared
			fromRow = prevRows + 1
		else
			const keepRows = math.min(rows, prevRows)
			starts = table.create(rows) :: any
			lengths = table.create(rows) :: any
			if keepRows > 0 then
				table.move(prevShared.starts, 1, keepRows, 1, starts)
				table.move(prevShared.lengths, 1, keepRows, 1, lengths)
				cursor = starts[keepRows] + lengths[keepRows] + gap
			else
				cursor = paddingStart
			end
			fromRow = keepRows + 1
			shared = {
				starts = starts,
				lengths = lengths,
				tailRow = rows,
				cursor = cursor,
			}
		end
	else
		starts = table.create(rows) :: any
		lengths = table.create(rows) :: any
		cursor = paddingStart
		shared = {
			starts = starts,
			lengths = lengths,
			tailRow = rows,
			cursor = cursor,
		}
	end
	for row = fromRow, rows do
		const length = math.max(0, finiteOr(sizeOfRow(row), 0))
		starts[row] = cursor
		lengths[row] = length
		cursor += length + gap
	end
	shared.tailRow = rows
	shared.cursor = cursor

	const total = if rows > 0 then cursor - gap + paddingEnd else 0
	const built = table.freeze({
		count = count,
		rows = rows,
		columns = columns,
		total = total,
		offsetOf = function(index: number): number
			const row = rowOf(index)
			if row < 1 or row > rows then
				return paddingStart
			end
			return starts[row] or paddingStart
		end,
		sizeOf = function(index: number): number
			const row = rowOf(index)
			if row < 1 or row > rows then
				return 0
			end
			return lengths[row] or 0
		end,
		rowAt = function(offset: number): number
			if rows == 0 or math.isnan(offset) then
				return 0
			end
			-- The last row that starts at or before the offset.
			local low, high = 1, rows
			while low < high do
				const middle = (low + high + 1) // 2
				if starts[middle] <= offset then
					low = middle
				else
					high = middle - 1
				end
			end
			-- When multiple zero-height rows share this exact start, return the first so leading rows are not skipped.
			if starts[low] == offset and low > 1 and starts[low - 1] == offset then
				local lo, hi = 1, low
				while lo < hi do
					const middle = (lo + hi) // 2
					if starts[middle] < offset then
						lo = middle + 1
					else
						hi = middle
					end
				end
				return lo
			end
			return low
		end,
	})
	prefixCaches[built] = {
		size = sizeOfRow,
		gap = gap,
		paddingStart = paddingStart,
		columns = columns,
		rows = rows,
		shared = shared,
	}
	return built
end

-- A list that just shrank ends before the scroller's position until the engine clamps it.
const function offsetWithin(layout: Layout, offset: number, length: number): number
	return math.min(offset, math.max(0, layout.total - length))
end

const function computeRange(layout: Layout, offset: number, length: number, overscan: number?): (number, number)
	if
		layout.count == 0
		or layout.rows == 0
		or layout.total <= 0
		or math.isnan(offset)
		or math.isnan(length)
		or length <= 0
		or offset >= layout.total
		or offset + length <= 0
	then
		return 1, 0
	end
	local firstHit = layout.rowAt(offset)
	-- A row starting right where the view ends is out of view.
	const lastHit = layout.rowAt(offset + length - VIEW_EPSILON)
	if firstHit <= 0 or lastHit <= 0 or math.isnan(firstHit) or math.isnan(lastHit) then
		return 1, 0
	end
	const columns = layout.columns
	-- rowAt clamps to the preceding row in a gap and to row one in leading padding.
	while firstHit <= lastHit do
		const index = (firstHit - 1) * columns + 1
		const start = layout.offsetOf(index)
		if start >= offset + length then
			return 1, 0
		end
		if start + layout.sizeOf(index) > offset then
			break
		end
		firstHit += 1
	end
	if firstHit > lastHit then
		return 1, 0
	end
	const extra = math.max(0, math.floor(finiteOr(overscan, 0)))
	const firstRow = math.max(1, firstHit - extra)
	const lastRow = math.min(layout.rows, lastHit + extra)
	return (firstRow - 1) * columns + 1, math.min(layout.count, lastRow * columns)
end

--[[
Returns the inclusive 1-based item index `Range` visible within `[offset, offset + length)`, expanded by `overscan` rows
on each edge. Returns `last < first` when no items intersect the view.

[Open Documentation](https://flux.kohl.gg/api/Virtualizer#range-1)
]]
function Virtualizer.range(layout: Layout, offset: number, length: number, overscan: number?): Range
	const first, last = computeRange(layout, offset, length, overscan)
	if last < first then
		return EMPTY_RANGE
	end
	return {
		first = first,
		last = last,
	}
end

--[[
Computes the clamped canvas scroll offset that places 1-based item `index` according to `align` (`"nearest"` moves the
minimum distance, or stays unchanged if already in view). First and last rows include leading/trailing canvas padding.

[Open Documentation](https://flux.kohl.gg/api/Virtualizer#scrolloffset)
]]
function Virtualizer.scrollOffset(layout: Layout, index: number, offset: number, length: number, align: Align?): number
	if layout.count <= 0 or math.isnan(index) then
		return 0
	end
	const clampedIndex = math.clamp(index, 1, layout.count)
	const safeOffset = finiteOr(offset, 0)
	const safeLength = math.max(0, finiteOr(length, 0))
	const row = math.floor((clampedIndex - 1) / layout.columns) + 1
	const start = if row <= 1 then 0 else layout.offsetOf(clampedIndex)
	const finish = if row >= layout.rows
		then layout.total
		else layout.offsetOf(clampedIndex) + layout.sizeOf(clampedIndex)
	const finishOffset = finish - safeLength
	local target: number
	if align == "center" then
		target = (start + finishOffset) / 2
	elseif align == "end" then
		target = finishOffset
	elseif align == "start" then
		target = start
	elseif start > safeOffset and finishOffset > safeOffset then
		target = math.min(start, finishOffset)
	elseif start < safeOffset and finishOffset < safeOffset then
		target = math.max(start, finishOffset)
	else
		target = safeOffset
	end
	return math.clamp(target, 0, math.max(0, layout.total - safeLength))
end

--- @ignore
type Slot = {
	scope: Flux.Scope,
	element: GuiObject,
	index: Flux.State<number>,
	lastIndex: number?,
	lastAlong: number?,
	lastLength: number?,
	lastColumns: number?,
	lastGap: number?,
	visible: boolean?,
}

const function validateSizing(sizeOption: unknown, rowSizeOption: unknown, fnName: string)
	if sizeOption == nil and rowSizeOption == nil then
		error(`[FluxPrimitives] {fnName}: requires options.size or options.rowSize`, 3)
	end
	if sizeOption ~= nil and rowSizeOption ~= nil then
		error(`[FluxPrimitives] {fnName}: accepts either options.size or options.rowSize, not both`, 3)
	end
	if type(sizeOption) == "function" then
		const arity = debug.info(sizeOption :: (...any) -> ...any, "a")
		if arity ~= 0 then
			error(
				`[FluxPrimitives] {fnName}: per-row sizing requires options.rowSize (options.size accepts a uniform number, Node<number>, or 0-arg getter)`,
				3
			)
		end
	end
end

const function mountScroller(scroller: ScrollingFrame, options: Options): Virtualizer
	if scroller ~= nil then
		const existing = registry[scroller]
		if existing ~= nil then
			existing:Destroy()
		end
	end
	const sizeOption = options.size
	const rowSizeOption = options.rowSize
	const outerOwner = Flux.getOwner()
	const prevAutoSize = scroller.AutomaticCanvasSize
	const prevCanvasSize = scroller.CanvasSize
	local destroyed = false
	local destroyingConn: (() -> ())? = nil
	local scope: Flux.Scope
	local handle: Virtualizer

	const function destroy(_self: any?)
		if destroyed then
			return
		end
		destroyed = true
		if scroller ~= nil and registry[scroller] == handle then
			registry[scroller] = nil
		end
		if destroyingConn ~= nil then
			const stopDestroy = destroyingConn
			destroyingConn = nil
			stopDestroy()
		end
		scope:Destroy()
		Internal.tryWriteProp(scroller, "AutomaticCanvasSize", prevAutoSize)
		Internal.tryWriteProp(scroller, "CanvasSize", prevCanvasSize)
	end

	const keyOf = if options.key ~= nil then Flux.bindContext(options.key) else nil
	const renderSlot = Flux.bindContext(function(index: number): (Flux.Scope, GuiObject, Flux.State<number>)
		local createdIndex: Flux.State<number>
		local createdElement: GuiObject
		const childScope = Flux.scope(function()
			createdIndex = Flux.signal(index)
			createdElement = options.render(createdIndex)
			createdElement.Parent = scroller
		end)
		return childScope, createdElement, createdIndex
	end)

	const buildMount = Flux.bindContext(function(): (Flux.Scope, Virtualizer)
		return Flux.scope(function(): Virtualizer
			const horizontal = options.horizontal == true
			const wanted = options.overscan or 2
			-- No overscan until the first rows in view are built (at once headless, where there are no frames).
			const overscan = Flux.signal(if IS_ROBLOX then 0 else wanted)
			const overscanSlot = Flux.Clock.slot()

			const mountOwner = Flux.getOwner()

			-- The view in the rows' units: the scroll and the window are on the screen, which a host on a TV draws at a scale.
			const function computeScale(): number
				if not IS_ROBLOX then
					return 1
				end
				const rawScale = Geometry.scaleOf(scroller)
				return if rawScale > 0 then rawScale else 1
			end
			local scrollerScale = computeScale()
			local scaleDirty = false
			const function currentScale(): number
				if scaleDirty then
					scrollerScale = computeScale()
					scaleDirty = false
				end
				return scrollerScale
			end
			const offset = Flux.signal(0)
			const length = Flux.signal(0)
			const function readView()
				const scale = currentScale()
				const position = scroller.CanvasPosition
				const window = scroller.AbsoluteWindowSize
				offset:set((if horizontal then position.X else position.Y) / scale)
				length:set((if horizontal then window.X else window.Y) / scale)
			end
			const function readOffset()
				const scale = currentScale()
				const position = scroller.CanvasPosition
				offset:set((if horizontal then position.X else position.Y) / scale)
			end
			local adjustDepth = 0
			-- Scrolls to `target` in the rows' units.
			const function scrollTo(target: number)
				const scale = currentScale()
				const position = scroller.CanvasPosition
				adjustDepth += 1
				const ok, err = pcall(function()
					scroller.CanvasPosition = if horizontal
						then Vector2.new(target * scale, position.Y)
						else Vector2.new(position.X, target * scale)
				end)
				adjustDepth -= 1
				if not ok then
					error(err, 0)
				end
			end
			readView()
			Geometry.onSync(function()
				scaleDirty = true
				readView()
			end)
			Flux.cleanup(Internal.watchScale(scroller, function()
				scaleDirty = true
				if
					not destroyed
					and (
						if IS_ROBLOX and typeof(scroller) == "Instance"
							then scroller:IsDescendantOf(game)
							else (scroller :: any).Parent ~= nil
					)
				then
					readView()
				end
			end))

			local layoutGen = 0
			local placedLayoutGen = -1

			--- @ignore
			type SizeSegment = {
				fromRow: number,
				toRow: number,
				watch: Flux.Node<number>,
				seenVersion: number,
			}
			const segments: { SizeSegment } = {}
			const cachedLengths: { number } = {}
			const function cachedSizeOfRow(row: number): number
				return cachedLengths[row] or 0
			end
			const function destroySegments()
				for i = #segments, 1, -1 do
					const seg = table.remove(segments, i) :: SizeSegment
					seg.watch:Destroy()
				end
			end
			const function createSegment(fromRow: number, toRow: number): SizeSegment
				const sizeFn = rowSizeOption :: (row: number) -> number
				local version = 0
				const watch = Flux.withOwner(mountOwner, function(): Flux.Node<number>
					return Flux.computed(function(): number
						-- A dirty segment can run before the layout trims it. Keep count changes
						-- untracked here so appends do not remeasure existing rows.
						const count = math.max(0, math.floor(finiteOr(Flux.raw(options.count), 0)))
						const columns = math.max(1, math.floor(finiteOr(Flux.raw(options.columns), 1)))
						for row = fromRow, math.min(toRow, math.ceil(count / columns)) do
							cachedLengths[row] = math.max(0, finiteOr(sizeFn(row), 0))
						end
						version += 1
						return version
					end)
				end)
				const seg: SizeSegment = {
					fromRow = fromRow,
					toRow = toRow,
					watch = watch,
					seenVersion = 0,
				}
				seg.seenVersion = watch:get()
				return seg
			end
			const function snapshotLengths(fromRow: number, checkEnd: number, invalidated: boolean): { number }?
				if invalidated or checkEnd < fromRow then
					return nil
				end
				const checkCount = checkEnd - fromRow + 1
				const snapshot = table.create(checkCount) :: { number }
				for offsetIndex = 1, checkCount do
					snapshot[offsetIndex] = cachedLengths[fromRow + offsetIndex - 1]
				end
				return snapshot
			end
			const function lengthsChanged(fromRow: number, priorLengths: { number }?): boolean
				if priorLengths ~= nil then
					for offsetIndex = 1, #priorLengths do
						if cachedLengths[fromRow + offsetIndex - 1] ~= priorLengths[offsetIndex] then
							return true
						end
					end
				end
				return false
			end
			const function mergeSmallestSegments(prevRows: number, invalidated: boolean): boolean
				local nextInvalidated = invalidated
				while #segments >= 24 do
					local bestIndex = 1
					local bestSpan = math.huge
					for i = 1, #segments - 1 do
						const span = (segments[i + 1].toRow - segments[i].fromRow) + 1
						if span < bestSpan then
							bestSpan = span
							bestIndex = i
						end
					end
					const leftSeg = segments[bestIndex]
					const rightSeg = segments[bestIndex + 1]
					const fromRow, toRow = leftSeg.fromRow, rightSeg.toRow
					const priorLengths = snapshotLengths(fromRow, math.min(toRow, prevRows), nextInvalidated)
					leftSeg.watch:Destroy()
					rightSeg.watch:Destroy()
					table.remove(segments, bestIndex + 1)
					segments[bestIndex] = createSegment(fromRow, toRow)
					if lengthsChanged(fromRow, priorLengths) then
						nextInvalidated = true
					end
				end
				return nextInvalidated
			end

			const function shrinkSegments(rows: number, prevRows: number, invalidated: boolean): boolean
				for row = rows + 1, prevRows do
					cachedLengths[row] = nil
				end
				local nextInvalidated = invalidated
				local i = #segments
				while i >= 1 do
					const seg = segments[i]
					if seg.fromRow > rows then
						table.remove(segments, i)
						seg.watch:Destroy()
					elseif seg.toRow > rows then
						const fromRow = seg.fromRow
						const priorLengths = snapshotLengths(fromRow, rows, nextInvalidated)
						table.remove(segments, i)
						seg.watch:Destroy()
						table.insert(segments, createSegment(fromRow, rows))
						if lengthsChanged(fromRow, priorLengths) then
							nextInvalidated = true
						end
					else
						break
					end
					i -= 1
				end
				return nextInvalidated
			end

			Flux.cleanup(function()
				destroySegments()
				table.clear(cachedLengths)
			end)

			const layout = Flux.computed(function(prev: any): Layout
				layoutGen += 1
				const count = Flux.read(options.count) or 0
				const gap = Flux.read(options.gap)
				const paddingStart = Flux.read(options.paddingStart)
				const paddingEnd = Flux.read(options.paddingEnd)
				const columns = Flux.read(options.columns)
				if rowSizeOption == nil then
					return Virtualizer.layout({
						count = count,
						size = (if sizeOption ~= nil then Flux.read(sizeOption) else 0) :: number,
						gap = gap,
						paddingStart = paddingStart,
						paddingEnd = paddingEnd,
						columns = columns,
					})
				end
				-- Variable row heights via `rowSize`: track row ranges in segments so growing `count` preserves prior rows.
				const normCount = math.max(0, math.floor(finiteOr(count, 0)))
				const normCols = math.max(1, math.floor(finiteOr(columns, 1)))
				const rows = math.ceil(normCount / normCols)

				const prevLayout = prev :: Layout?
				local invalidated = prevLayout == nil
				const prevRows = if prevLayout ~= nil then prevLayout.rows else 0

				for _, seg in segments do
					const ver = seg.watch:get()
					if ver ~= seg.seenVersion then
						seg.seenVersion = ver
						invalidated = true
					end
				end

				if rows == 0 then
					destroySegments()
					table.clear(cachedLengths)
				elseif #segments == 0 then
					-- Several segments, so a row whose height changes doesn't measure every row again.
					const span = math.max(MIN_SEGMENT_ROWS, math.ceil(rows / 16))
					for fromRow = 1, rows, span do
						table.insert(segments, createSegment(fromRow, math.min(fromRow + span - 1, rows)))
					end
				elseif rows < prevRows then
					invalidated = shrinkSegments(rows, prevRows, invalidated)
				elseif rows > prevRows then
					table.insert(segments, createSegment(prevRows + 1, rows))
					invalidated = mergeSmallestSegments(prevRows, invalidated)
				end

				return Virtualizer.layout({
					count = count,
					size = cachedSizeOfRow,
					gap = gap,
					paddingStart = paddingStart,
					paddingEnd = paddingEnd,
					columns = columns,
					previous = if invalidated then nil else prevLayout,
				})
			end)
			const range = Flux.computed(function(prev: any): Range
				const current, window = layout:get(), length:get()
				const first, last =
					computeRange(current, offsetWithin(current, offset:get(), window), window, overscan:get())
				const prevRange = prev :: Range?
				if prevRange ~= nil and prevRange.first == first and prevRange.last == last then
					return prevRange
				end
				return if last < first then EMPTY_RANGE else { first = first, last = last }
			end)

			-- The canvas: the list's length along the axis, the given size across it.
			const canvas = Flux.computed(function(): UDim2
				const total = layout:get().total
				const cross = Flux.read(options.crossSize) or UDim.new(0, 0)
				return if horizontal
					then UDim2.new(0, total, cross.Scale, cross.Offset)
					else UDim2.new(cross.Scale, cross.Offset, 0, total)
			end)
			const function syncCanvasSize()
				scroller.CanvasSize = canvas:peek()
			end
			syncCanvasSize()
			Flux.edit(scroller) {
				AutomaticCanvasSize = Enum.AutomaticSize.None,
				CanvasSize = canvas,
			}

			-- Items by the index they show, and the ones waiting in the pool.
			const shown: { [number]: Slot } = {}
			const pool: { Slot } = {}
			const evicted: { Slot } = {}
			const maxPoolOption: number? = if options.maxPool == math.huge
				then math.huge
				elseif options.maxPool ~= nil then math.max(0, math.floor(finiteOr(options.maxPool, 0)))
				else nil

			const function destroySlot(slot: Slot)
				slot.scope:Destroy()
				slot.index:Destroy()
				slot.element:Destroy()
			end

			const function placeSlot(slot: Slot, index: number, current: Layout, gap: number)
				const columns = current.columns
				const along = current.offsetOf(index)
				const lengthAlong = current.sizeOf(index)
				const element = slot.element
				const resized = slot.lastLength ~= lengthAlong
					or slot.lastColumns ~= columns
					or (columns > 1 and slot.lastGap ~= gap)
				if resized or slot.lastIndex ~= index or slot.lastAlong ~= along then
					slot.lastIndex = index
					slot.lastAlong = along
					-- Shares of the cross axis: each column is 1/columns of it, less its part of the gaps.
					const column = (index - 1) % columns
					const crossScale = column / columns
					const crossOffset = column * gap / columns
					element.Position = if horizontal
						then UDim2.new(0, along, crossScale, crossOffset)
						else UDim2.new(crossScale, crossOffset, 0, along)
				end
				if resized then
					slot.lastLength = lengthAlong
					slot.lastColumns = columns
					slot.lastGap = gap
					const sizeScale = 1 / columns
					const sizeOffset = -gap * (columns - 1) / columns
					element.Size = if horizontal
						then UDim2.new(0, lengthAlong, sizeScale, sizeOffset)
						else UDim2.new(sizeScale, sizeOffset, 0, lengthAlong)
				end
				if not slot.visible then
					slot.visible = true
					element.Visible = true
				end
			end

			const function acquire(index: number, current: Layout, gap: number, evictedCount: number): number
				local slot: Slot? = nil
				if evictedCount > 0 then
					slot = evicted[evictedCount]
					evicted[evictedCount] = nil
					evictedCount -= 1
					(slot :: Slot).index:set(index)
				else
					slot = table.remove(pool)
					if slot ~= nil then
						slot.index:set(index)
					else
						const slotScope, element, indexNode = Flux.untrack(
							function(): (Flux.Scope, GuiObject, Flux.State<number>)
								return Flux.withOwner(nil, function(): (Flux.Scope, GuiObject, Flux.State<number>)
									return renderSlot(index)
								end)
							end
						)
						slot = {
							scope = slotScope,
							element = element,
							index = indexNode,
							lastIndex = nil,
							lastAlong = nil,
							lastLength = nil,
							lastColumns = nil,
							lastGap = nil,
							visible = false,
						}
						if destroyed then
							destroySlot(slot :: Slot)
							return evictedCount
						end
					end
				end
				const resolved = slot :: Slot
				placeSlot(resolved, index, current, gap)
				if destroyed then
					destroySlot(resolved)
					return evictedCount
				end
				shown[index] = resolved
				return evictedCount
			end

			-- The first item in view, where it starts, and how far the view is past that, to hold the view on it when the
			-- rows above change.
			local anchorKey: any = nil
			local anchorIndex = 0
			local anchorStart = 0
			local anchorDelta = 0
			local lastCount = 0
			local lastTotal = 0
			local currentFirst = 1
			local currentLast = 0

			const function holdAnchor(current: Layout): boolean
				if keyOf == nil then
					const isPaused = Flux.read(options.paused) == true
					if
						options.anchorPrepend == true
						and lastCount > 0
						and current.count > lastCount
						and (offset:peek() > 0 or isPaused)
					then
						const delta = current.total - lastTotal
						if delta > 0 then
							syncCanvasSize()
							scrollTo(offset:peek() + delta)
							readView()
							return true
						end
					end
					return false
				end
				if anchorKey == nil or current.count == 0 then
					return false
				end
				-- Search outward from where it was.
				const from = math.min(anchorIndex, current.count)
				local found: number? = nil
				for step = 0, math.min(MAX_ANCHOR_SCAN, math.max(from, current.count - from)) do
					const above, below = from - step, from + step
					if below <= current.count and keyOf(below) == anchorKey then
						found = below
						break
					elseif above >= 1 and keyOf(above) == anchorKey then
						found = above
						break
					end
				end
				if found == nil or current.offsetOf(found) == anchorStart then
					return false
				end
				syncCanvasSize()
				scrollTo(current.offsetOf(found) + anchorDelta)
				readView()
				return true
			end

			-- The first item in view is the anchor; at the very top there is none, so new items above show.
			const function recordAnchor(current: Layout?)
				if destroyed or current == nil then
					return
				end
				const at = offsetWithin(current, offset:peek(), length:peek())
				if keyOf and current.count > 0 and at > 0 then
					const top = math.clamp((current.rowAt(at) - 1) * current.columns + 1, 1, current.count)
					anchorIndex = top
					anchorKey = keyOf(top)
					anchorStart = current.offsetOf(top)
					anchorDelta = at - anchorStart
				else
					anchorKey = nil
				end
			end

			const function commitOverscan()
				overscan:set(wanted)
			end

			local pendingLayout: Layout? = nil
			local pendingRange: Range? = nil
			const function syncVisibleSlots()
				const current = pendingLayout :: Layout
				const now = pendingRange :: Range
				const held = holdAnchor(current)
				lastCount = current.count
				lastTotal = current.total
				local first: number, last: number
				if held then
					const window = length:peek()
					first, last =
						computeRange(current, offsetWithin(current, offset:peek(), window), window, overscan:peek())
				else
					first, last = now.first, now.last
				end
				currentFirst = first
				currentLast = last
				const gap = finiteOr(Flux.raw(options.gap), 0)
				const needsPlace = placedLayoutGen ~= layoutGen
				placedLayoutGen = layoutGen
				local evictedCount = 0
				for index, slot in shown do
					if index < first or index > last then
						shown[index] = nil
						evictedCount += 1
						evicted[evictedCount] = slot
					end
				end
				for index = first, last do
					if destroyed then
						break
					end
					const existing = shown[index]
					if existing == nil then
						evictedCount = acquire(index, current, gap, evictedCount)
					elseif needsPlace then
						placeSlot(existing, index, current, gap)
					end
				end
				if destroyed then
					for i = 1, evictedCount do
						const leftover = evicted[i]
						evicted[i] = nil
						if leftover ~= nil then
							destroySlot(leftover)
						end
					end
					return
				end
				const activeCount = if last >= first then (last - first + 1) else 0
				const poolCap = if maxPoolOption ~= nil then maxPoolOption else math.max(DEFAULT_MIN_POOL, activeCount)
				if evictedCount > 0 then
					for i = 1, evictedCount do
						const leftover = evicted[i]
						evicted[i] = nil
						if leftover == nil then
							continue
						end
						if not destroyed and #pool < poolCap then
							leftover.visible = false
							leftover.element.Visible = false
							if not destroyed then
								pool[#pool + 1] = leftover
								continue
							end
						end
						destroySlot(leftover)
					end
				end
				while #pool > poolCap do
					destroySlot(table.remove(pool) :: Slot)
				end
				if destroyed then
					return
				end
				recordAnchor(current)
				-- The rows in view are in: the overscan follows on the next clock tick.
				if last >= first and not overscanSlot:active() and overscan:peek() ~= wanted then
					overscanSlot:defer(commitOverscan)
				end
			end

			Flux.effect(function()
				pendingLayout = layout:get()
				pendingRange = range:get()
				Flux.untrack(syncVisibleSlots)
			end)

			Flux.cleanup(scroller:GetPropertyChangedSignal("CanvasPosition"):Connect(function()
				if adjustDepth > 0 then
					return
				end
				-- A layout change waiting in the same flush holds the anchor where this scroll moves it.
				const current = layout:peek()
				const window = length:peek()
				const before = offsetWithin(current, offset:peek(), window)
				readOffset()
				const nextOffset = offset:peek()
				anchorDelta += nextOffset - before
				const nextFirst, nextLast =
					computeRange(current, offsetWithin(current, nextOffset, window), window, overscan:peek())
				if nextFirst ~= currentFirst or nextLast ~= currentLast or current ~= pendingLayout then
					-- Place the new rows before this frame draws.
					Flux.flush()
					if destroyed then
						return
					end
					recordAnchor(layout:peek())
				else
					recordAnchor(current)
				end
			end))
			Flux.cleanup(scroller:GetPropertyChangedSignal("AbsoluteWindowSize"):Connect(function()
				-- Let the scheduled pass settle a resize outside Roblox's layout callback.
				scaleDirty = true
				readView()
			end))
			Flux.cleanup(function()
				overscanSlot:cancel()
				for _, slot in shown do
					destroySlot(slot)
				end
				for _, slot in pool do
					destroySlot(slot)
				end
				for i, slot in evicted do
					evicted[i] = nil
					destroySlot(slot)
				end
				table.clear(shown)
				table.clear(pool)
			end)

			const function scrollToIndex(index: number, align: Align?)
				if destroyed then
					return
				end
				const current = layout:peek()
				if current.count <= 0 or math.isnan(index) then
					return
				end
				const target = Virtualizer.scrollOffset(
					current,
					math.clamp(index, 1, current.count),
					offset:peek(),
					length:peek(),
					align or "nearest"
				)
				-- `target` is in the new layout, so rows that arrived since the last flush must not move the view again.
				anchorKey = nil
				lastCount = current.count
				lastTotal = current.total
				syncCanvasSize()
				scrollTo(target)
				readView()
				Flux.flush()
				if destroyed then
					return
				end
				recordAnchor(layout:peek())
			end

			return table.freeze({
				layout = layout,
				range = range,
				offset = offset,
				length = length,
				scrollToIndex = scrollToIndex,
				elementOf = function(index: number): GuiObject?
					if destroyed then
						return nil
					end
					const slot = shown[index]
					return if slot then slot.element else nil
				end,
				Destroy = destroy,
			})
		end)
	end)
	scope, handle = Flux.withOwner(nil, buildMount)

	if not destroyed and scroller ~= nil then
		registry[scroller] = handle
	end
	destroyingConn = Handles.onDestroying(scroller, destroy)
	if outerOwner ~= nil then
		Flux.cleanup(destroy)
	end
	return handle
end

--[[
Returns the active `Virtualizer` handle currently mounted on `scroller`, or `nil` if none is attached.

[Open Documentation](https://flux.kohl.gg/api/Virtualizer#of)
]]
function Virtualizer.of(scroller: ScrollingFrame): Virtualizer?
	return if scroller ~= nil then registry[scroller] else nil
end

--[[
Mounts a virtualized list or grid onto `scroller`. Drives `scroller.CanvasSize` along the scroll axis and pools item
elements, rendering visible rows immediately and deferring `overscan` rows by one tick in Roblox to minimize first paint.
Sets each item's `Parent`, `Position`, `Size`, and `Visible`, so leave those to it. Stops when the active scope is
destroyed.

[Open Documentation](https://flux.kohl.gg/api/Virtualizer#new)
]]
function Virtualizer.new(scroller: ScrollingFrame, options: Options): Virtualizer
	validateSizing(options.size, options.rowSize, "Virtualizer.new")
	return mountScroller(scroller, options)
end

--[[
Mounts a virtualized list or grid onto `scroller` backed directly by a reactive `{ T }` array. Derives `count` from
`#items`, supplies a per-slot reactive `item: Flux.Node<T>` alongside `index: Flux.Node<number>` to `options.render`,
and forwards optional `(item, index) -> key` anchoring to `Virtualizer.new`.

[Open Documentation](https://flux.kohl.gg/api/Virtualizer#each)
]]
function Virtualizer.each<T>(scroller: ScrollingFrame, items: Flux.Reactive<{ T }>, options: EachOptions<T>): Virtualizer
	validateSizing(options.size, options.rowSize, "Virtualizer.each")
	const itemsSource: Flux.Reactive<{ T }> = if type(items) == "function"
		then Flux.bindContext(items :: () -> { T })
		else items
	const renderItem = Flux.bindContext(options.render)
	const userKey = if options.key ~= nil then Flux.bindContext(options.key) else nil
	const count = function(): number
		const list = (Flux.read(itemsSource) :: any) :: { T }?
		return if list ~= nil then #list else 0
	end
	const wrappedKey: ((index: number) -> unknown)? = if userKey ~= nil
		then function(index: number): unknown
			const list = (Flux.read(itemsSource) :: any) :: { T }?
			return if list ~= nil and list[index] ~= nil then userKey(list[index], index) else index
		end
		else nil
	const wrappedRender = function(index: Flux.Node<number>): GuiObject
		local lastItem: T = nil :: any
		const initialList = (Flux.raw(itemsSource) :: any) :: { T }?
		if initialList ~= nil then
			const seed = initialList[index:peek()]
			if seed ~= nil then
				lastItem = seed
			end
		end
		const itemNode = Flux.computed(function(): T
			const list = (Flux.read(itemsSource) :: any) :: { T }?
			const idx = index:get()
			if list ~= nil then
				const current = list[idx]
				if current ~= nil then
					lastItem = current
				end
			end
			return lastItem :: T
		end)
		return renderItem(itemNode, index)
	end
	return mountScroller(
		scroller,
		{
			count = count,
			size = (options :: any).size,
			rowSize = (options :: any).rowSize,
			gap = options.gap,
			paddingStart = options.paddingStart,
			paddingEnd = options.paddingEnd,
			columns = options.columns,
			overscan = options.overscan,
			render = wrappedRender,
			key = wrappedKey,
			crossSize = options.crossSize,
			horizontal = options.horizontal,
			anchorPrepend = options.anchorPrepend,
			paused = options.paused,
			maxPool = options.maxPool,
		} :: any
	)
end

Testing.register("Virtualizer", {
	reset = function()
		Handles.clear(registry)
	end,
})

return table.freeze(Virtualizer)
