--!strict
--!optimize 2
--[[
Element-first pointer drag controller for floating panels, dialogs, and HUD widgets: auto-measures `element` and its
bounding container (`"parent"`, `"viewport"`, a `GuiBase2d`, a `Rect`, or `false` for unbounded), accounts for
`AnchorPoint` and `UIScale`, waits for `Pointer.SLOP` before starting a drag so clicks on draggable headers do not
misfire, and optionally snaps to container edges or avoids keep-clear regions.

```luau
const drag = Drag.new(window, { handle = titleBar })
```

[Open Documentation](https://flux.kohl.gg/guide/packages/primitives)
]]

const Controllable = require("./Controllable")
const Flux = require("./Flux")
const Geometry = require("./Geometry")
const Handles = require("./Handles")
const Interact = require("./Interact")
const Internal = require("./Internal")
const LayerHost = require("./LayerHost")
const Pointer = require("./Pointer")
const Testing = require("./Testing")

const UDim2 = Flux.Compat.UDim2
const Vector2 = Flux.Compat.Vector2

--[[
Screen edge a dragged element can park against (`"left"`, `"right"`, `"top"`, or `"bottom"`).

[Open Documentation](https://flux.kohl.gg/api/Drag#edge)
]]
export type Edge = "left" | "right" | "top" | "bottom"

--[[
Allowed movement axes for a `Drag` controller (`"x"`, `"y"`, or `"both"`).

[Open Documentation](https://flux.kohl.gg/api/Drag#axis)
]]
export type Axis = "x" | "y" | "both"

--[[
Axis-aligned bounding rectangle in unscaled parent offset pixels (`x`, `y`, `width`, `height`).

[Open Documentation](https://flux.kohl.gg/api/Drag#rect)
]]
export type Rect = { x: number, y: number, width: number, height: number }

--[[
Clamping boundary accepted by `Drag.Options.bounds`: `"parent"` (default), `"viewport"`, an explicit `GuiBase2d`, a
`Rect` in parent offset units, or `false` for unbounded dragging.

[Open Documentation](https://flux.kohl.gg/api/Drag#bounds)
]]
export type Bounds = "parent" | "viewport" | GuiBase2d | Rect | false

--[[
Region avoided on drag settle (`GuiObject` or a `WindowManager.Clear`-shaped record).

[Open Documentation](https://flux.kohl.gg/api/Drag#keepclear)
]]
export type KeepClear = GuiObject | {
	read object: GuiObject?,
	read position: Flux.Reactive<Vector2>,
	read size: Flux.Reactive<Vector2>,
	read visible: Flux.Reactive<boolean>?,
}

--[[
Configuration options accepted by `Drag.new`.

[Open Documentation](https://flux.kohl.gg/api/Drag#options)
]]
export type Options = {
	-- Interactive handle(s) that start drags on primary press; defaults to `element`.
	handle: (GuiObject | { GuiObject })?,
	-- Clamping boundary (`"parent"` by default; pass `"viewport"`, a `GuiBase2d`, a `Rect`, or `false` for unbounded).
	bounds: Flux.Reactive<Bounds>?,
	-- Optional override returning the dragged element's size in parent unscaled offset units.
	size: (() -> Vector2)?,
	-- Optional override returning the bounding area size in parent unscaled offset units.
	area: (() -> Vector2)?,
	-- Optional override returning the parent top-left origin in screen pixels.
	origin: (() -> Vector2)?,
	-- Controlled top-left offset position in parent units or two-way `Flux.model(signal)`.
	position: (Flux.Reactive<Vector2> | Flux.Model<Vector2>)?,
	-- Initial uncontrolled top-left offset; when omitted, preserves `element`'s initial layout position.
	defaultPosition: Vector2?,
	-- Called whenever the clamped offset position changes.
	onPositionChange: ((position: Vector2) -> ())?,
	-- Automatically binds `element.Position = drag.udim2` (`true` by default; pass `false` for custom/spring motion).
	bind: boolean?,
	-- Movement axis constraint (`"both"` by default).
	axis: Flux.Reactive<Axis>?,
	-- Movement threshold in unscaled pixels before entering `dragging` (`Pointer.SLOP` by default; `0` for immediate).
	slop: number?,
	-- Distance in pixels from a boundary edge that triggers snapping, or `false`/`0` to disable (`false` by default).
	snap: (number | false)?,
	-- Reactive inset margin in pixels (`number` or `{ top, bottom, left, right }`, defaults to `0`).
	margin: Flux.Reactive<number | LayerHost.Edges>?,
	-- Also inset by `LayerHost.reserve` when clamping (`false` by default).
	respectReserve: Flux.Reactive<boolean>?,
	-- Keep-clear regions nudged clear when a drag settles.
	keepClear: Flux.Reactive<{ KeepClear }>?,
	-- Called immediately on primary press (before slop threshold), e.g. to focus a window.
	onPress: (() -> ())?,
	-- When `true`, drops `margin` during active drags and parks snapped edges flush against the boundary.
	flush: boolean?,
	-- Blocks drags and `setPosition` while `true`. Turning it on during a drag ends that drag on the next move.
	disabled: Flux.Reactive<boolean>?,
	-- Called once pointer travel exceeds `slop` and an active drag begins.
	onDragStart: (() -> ())?,
	-- Called when an active drag ends with the final clamped position and snapped edge, if any.
	onDragEnd: ((position: Vector2, edge: Edge?) -> ())?,
}

--[[
Drag controller handle returned by `Drag.new` and looked up via `Drag.of`.

[Open Documentation](https://flux.kohl.gg/api/Drag#drag-1)
]]
export type Drag = {
	--[[
	Reactive boolean node that is `true` while an active pointer drag (past `slop`) is in progress.

	[Open Documentation](https://flux.kohl.gg/api/Drag#drag-1)
	]]
	read dragging: Flux.Node<boolean>,
	--[[
	Reactive node holding the clamped top-left element offset in parent unscaled offset units.

	[Open Documentation](https://flux.kohl.gg/api/Drag#drag-1)
	]]
	read position: Flux.Node<Vector2>,
	--[[
	Reactive `UDim2` node paired with `element.AnchorPoint` in parent offset coordinates.

	[Open Documentation](https://flux.kohl.gg/api/Drag#drag-1)
	]]
	read udim2: Flux.Node<UDim2>,
	--[[
	Moves the element to `position` (top-left parent offset), clamping to `bounds` and updating parked `edge` state.

	[Open Documentation](https://flux.kohl.gg/api/Drag#drag-1)
	]]
	read setPosition: (position: Vector2) -> (),
	--[[
	Reactive node holding the edge the element is currently parked against, or `nil`.

	[Open Documentation](https://flux.kohl.gg/api/Drag#drag-1)
	]]
	read edge: Flux.Node<Edge?>,
	--[[
	Reactive node holding the candidate snap edge for the element box during an active drag, or `nil`.

	[Open Documentation](https://flux.kohl.gg/api/Drag#drag-1)
	]]
	read snapCandidate: Flux.Node<Edge?>,
	--[[
	Binds pointer drag start listeners onto an additional `target` handle and returns an idempotent `detach` callback.

	[Open Documentation](https://flux.kohl.gg/api/Drag#drag-1)
	]]
	read attach: (target: GuiObject) -> () -> (),
	--[[
	Disconnects all attached drag handles, removes the controller from `Drag.of`, and destroys its reactive nodes.

	[Open Documentation](https://flux.kohl.gg/api/Drag#drag-1)
	]]
	read Destroy: (self: unknown) -> (),
}

const EMPTY_OPTIONS: Options = table.freeze({}) :: Options
const ZERO_EDGES: LayerHost.Edges = table.freeze({ top = 0, bottom = 0, left = 0, right = 0 }) :: any

const registry = Handles.new() :: Handles.Handles<GuiObject, Drag>
const gestures: { [Drag]: (from: Vector2, to: Vector2, release: boolean?) -> () } = setmetatable({}, { __mode = "k" }) :: any
const dragTracker = Testing.tracker()

const Drag = {}

const EDGES: { Edge } = { "left", "right", "top", "bottom" }

const function toEdges(raw: (number | LayerHost.Edges)?): LayerHost.Edges
	if type(raw) == "number" then
		return { top = raw, bottom = raw, left = raw, right = raw }
	elseif type(raw) == "table" then
		return {
			top = raw.top or 0,
			bottom = raw.bottom or 0,
			left = raw.left or 0,
			right = raw.right or 0,
		}
	end
	return ZERO_EDGES
end

const function addEdges(a: LayerHost.Edges, b: LayerHost.Edges): LayerHost.Edges
	if b == ZERO_EDGES then
		return a
	elseif a == ZERO_EDGES then
		return b
	end
	return {
		top = a.top + b.top,
		bottom = a.bottom + b.bottom,
		left = a.left + b.left,
		right = a.right + b.right,
	}
end

const function clampBox(position: Vector2, size: Vector2, bounds: Rect?, insets: LayerHost.Edges): Vector2
	if bounds == nil then
		return Vector2.new(math.round(position.X), math.round(position.Y))
	end
	const minX = bounds.x + insets.left
	const minY = bounds.y + insets.top
	const maxX = math.max(minX, bounds.x + bounds.width - size.X - insets.right)
	const maxY = math.max(minY, bounds.y + bounds.height - size.Y - insets.bottom)
	return Vector2.new(math.round(math.clamp(position.X, minX, maxX)), math.round(math.clamp(position.Y, minY, maxY)))
end

const function edgeOfBox(position: Vector2, size: Vector2, bounds: Rect?, distance: number): Edge?
	if bounds == nil then
		return nil
	end
	local best: Edge? = nil
	local nearest = distance
	for index, edge in EDGES do
		const gap = if index == 1
			then position.X - bounds.x
			elseif index == 2 then (bounds.x + bounds.width) - (position.X + size.X)
			elseif index == 3 then position.Y - bounds.y
			else (bounds.y + bounds.height) - (position.Y + size.Y)
		if gap <= distance and (best == nil or gap < nearest) then
			best, nearest = edge, gap
		end
	end
	return best
end

const function isGuiBase2d(inst: any): boolean
	if inst == nil then
		return false
	end
	const isA = inst.IsA
	if type(isA) == "function" then
		const ok, res = pcall(isA, inst, "GuiBase2d")
		return ok and res == true
	end
	return inst.AbsoluteSize ~= nil
end

const function readAnchorPoint(element: GuiObject): Vector2
	const ok, ap = Internal.readProp(element, "AnchorPoint")
	return if ok and ap ~= nil then ap else Vector2.zero
end

const function parentSpaceOf(element: GuiObject): (Vector2, number, GuiBase2d?)
	if element == nil then
		return Vector2.zero, 1, nil
	end
	const okParent, parent = Internal.readProp(element, "Parent")
	if okParent and isGuiBase2d(parent) then
		const guiParent = parent :: GuiBase2d
		const okPos, pos = Internal.readProp(guiParent, "AbsolutePosition")
		const rawScale = Geometry.scaleOf(guiParent)
		const scale = if rawScale > 0 then rawScale else 1
		return if okPos and pos ~= nil then pos else Vector2.zero, scale, guiParent
	end
	const rawScale = Geometry.scaleOf(element)
	const scale = if rawScale > 0 then rawScale else 1
	return Vector2.zero, scale, nil
end

const function initialOffsetOf(element: GuiObject): (Vector2, boolean)
	const origin, scale, guiParent = parentSpaceOf(element)
	if guiParent ~= nil then
		const okParentSize, pSize = Internal.readProp(guiParent, "AbsoluteSize")
		const okElPos, elPos = Internal.readProp(element, "AbsolutePosition")
		if okParentSize and pSize ~= nil and (pSize.X > 0 or pSize.Y > 0) and okElPos and elPos ~= nil then
			return Vector2.new(math.round((elPos.X - origin.X) / scale), math.round((elPos.Y - origin.Y) / scale)), true
		end
	end
	const okPos, udim = Internal.readProp(element, "Position")
	if okPos and udim ~= nil then
		const xScale = udim.X.Scale
		const yScale = udim.Y.Scale
		if xScale == 0 and yScale == 0 then
			const ap = readAnchorPoint(element)
			const okSize, elSize = Internal.readProp(element, "AbsoluteSize")
			const w = if okSize and elSize ~= nil then elSize.X / scale else 0
			const h = if okSize and elSize ~= nil then elSize.Y / scale else 0
			return Vector2.new(math.round(udim.X.Offset - ap.X * w), math.round(udim.Y.Offset - ap.Y * h)), true
		elseif guiParent ~= nil then
			const okParentSize, pSize = Internal.readProp(guiParent, "AbsoluteSize")
			if okParentSize and pSize ~= nil and (pSize.X > 0 or pSize.Y > 0) then
				const pw, ph = pSize.X / scale, pSize.Y / scale
				const ap = readAnchorPoint(element)
				const okSize, elSize = Internal.readProp(element, "AbsoluteSize")
				const w = if okSize and elSize ~= nil then elSize.X / scale else 0
				const h = if okSize and elSize ~= nil then elSize.Y / scale else 0
				return Vector2.new(
					math.round(xScale * pw + udim.X.Offset - ap.X * w),
					math.round(yScale * ph + udim.Y.Offset - ap.Y * h)
				),
					true
			end
		end
		return Vector2.new(math.round(udim.X.Offset), math.round(udim.Y.Offset)), false
	end
	return Vector2.zero, true
end

--[[
Returns the active `Drag` handle attached to `element`, or `nil` if none is attached.

[Open Documentation](https://flux.kohl.gg/api/Drag#of)
]]
function Drag.of(element: GuiObject): Drag?
	return if element ~= nil and (element :: any).Destroying ~= nil then registry[element] else nil
end

--[[
Creates a `Drag` controller for `element` from optional `options`, attaching automatic cleanup when created inside a
Flux scope or when `element` destroys.

[Open Documentation](https://flux.kohl.gg/api/Drag#new)
]]
function Drag.new(element: GuiObject, options: Options?): Drag
	const opts: Options = options or EMPTY_OPTIONS
	const canStore = element ~= nil and (element :: any).Destroying ~= nil
	if canStore then
		const existing = registry[element]
		if existing ~= nil then
			existing:Destroy()
		end
	end

	const rawSnap = opts.snap
	const snapping: number? = if rawSnap == nil or rawSnap == false or rawSnap <= 0 then nil else rawSnap
	const slop = if opts.slop ~= nil then math.max(0, opts.slop) else Pointer.SLOP
	const shouldBind = opts.bind ~= false
	const onPositionChange = if opts.onPositionChange then Flux.bindContext(opts.onPositionChange) else nil
	const onPress = if opts.onPress then Flux.bindContext(opts.onPress) else nil
	const onDragStart = if opts.onDragStart then Flux.bindContext(opts.onDragStart) else nil
	const onDragEnd = if opts.onDragEnd then Flux.bindContext(opts.onDragEnd) else nil

	const explicitStart = opts.position ~= nil or opts.defaultPosition ~= nil
	local initOffset: Vector2
	local initSettled: boolean
	if explicitStart then
		initOffset = opts.defaultPosition or Vector2.zero
		initSettled = true
	else
		initOffset, initSettled = initialOffsetOf(element)
	end
	local positionSeeded = explicitStart or initSettled

	const isModel = Flux.modelNode(opts.position) ~= nil
	const controlProps = {
		value = opts.position,
		defaultValue = if opts.defaultPosition ~= nil then opts.defaultPosition else initOffset,
		onValueChange = onPositionChange,
	}
	const control = if isModel
		then Controllable.value<<Vector2>>(controlProps, initOffset)
		else Flux.withOwner(nil, function(): Controllable.Controllable<Vector2>
			return Controllable.value<<Vector2>>(controlProps, initOffset)
		end)
	const position = control.value
	const dragging = Flux.withOwner(nil, function(): Flux.State<boolean>
		return Flux.signal(false)
	end)
	const edge = Flux.withOwner(nil, function(): Flux.State<Edge?>
		return Flux.signal(nil :: Edge?)
	end)
	const snapCandidate = Flux.withOwner(nil, function(): Flux.State<Edge?>
		return Flux.signal(nil :: Edge?)
	end)
	const geomRev = Flux.withOwner(nil, function(): Flux.State<number>
		return Flux.signal(0)
	end)
	local destroyed = false

	const function bumpGeom()
		if not destroyed then
			geomRev:update(function(n: number): number
				return n + 1
			end)
		end
	end

	const function current(): Vector2
		return position:peek()
	end

	const function readElementSize(): Vector2
		if opts.size ~= nil then
			return opts.size()
		end
		const _, scale = parentSpaceOf(element)
		const okSize, absSize = Internal.readProp(element, "AbsoluteSize")
		if okSize and absSize ~= nil then
			return if scale == 1 then absSize else absSize / scale
		end
		return Vector2.zero
	end

	const function readOriginAndScale(): (Vector2, number)
		const parentOrigin, scale = parentSpaceOf(element)
		if opts.origin ~= nil then
			return opts.origin(), scale
		end
		return parentOrigin, scale
	end

	const function resolveBounds(trackReactive: boolean): Rect?
		if opts.area ~= nil then
			const a = opts.area()
			return { x = 0, y = 0, width = a.X, height = a.Y }
		end
		const rawBounds: Bounds = if opts.bounds ~= nil
			then (if trackReactive
				then Flux.read(opts.bounds)
				else Flux.untrack(function(): Bounds
					return Flux.read(opts.bounds :: Flux.Reactive<Bounds>)
				end))
			else "parent"
		if rawBounds == false then
			return nil
		elseif type(rawBounds) == "table" and (rawBounds :: any).IsA == nil and (rawBounds :: any).width ~= nil then
			return rawBounds :: Rect
		end
		const origin, scale, guiParent = parentSpaceOf(element)
		local host: GuiBase2d? = nil
		if rawBounds == "parent" then
			host = guiParent
			if host == nil then
				const vp = if trackReactive then Flux.Responsive.viewport:get() else Flux.Responsive.viewport:peek()
				if vp ~= nil and (vp.X > 0 or vp.Y > 0) then
					return { x = 0, y = 0, width = vp.X, height = vp.Y }
				end
				return nil
			end
		elseif rawBounds == "viewport" then
			const layerHost = LayerHost.hostOf(element)
			if layerHost ~= nil and isGuiBase2d(layerHost) then
				host = (layerHost :: any) :: GuiBase2d
			else
				const findFn: any = (element :: any).FindFirstAncestorWhichIsA
				if type(findFn) == "function" then
					const collector: Instance? = (findFn :: (any, string) -> Instance?)(element, "LayerCollector")
					if collector ~= nil and collector:IsA("GuiBase2d") then
						host = collector
					end
				end
			end
			if host == nil then
				const vp = Geometry.viewportNow(element)
				return { x = 0, y = 0, width = vp.X, height = vp.Y }
			end
		elseif isGuiBase2d(rawBounds) then
			host = rawBounds :: GuiBase2d
		end
		if host == nil then
			return nil
		end
		const okPos, hPos = Internal.readProp(host, "AbsolutePosition")
		const okSize, hSize = Internal.readProp(host, "AbsoluteSize")
		const resolvedPos = if okPos and hPos ~= nil then hPos else origin
		const resolvedSize = if okSize and hSize ~= nil then hSize else Vector2.zero
		return {
			x = (resolvedPos.X - origin.X) / scale,
			y = (resolvedPos.Y - origin.Y) / scale,
			width = resolvedSize.X / scale,
			height = resolvedSize.Y / scale,
		}
	end

	const function resolveInsets(held: boolean, trackReactive: boolean): LayerHost.Edges
		if opts.flush and held then
			return ZERO_EDGES
		end
		const rawMargin = if opts.margin ~= nil
			then (if trackReactive
				then Flux.read(opts.margin)
				else Flux.untrack(function()
					return Flux.read(opts.margin)
				end))
			else nil
		local edges = toEdges(rawMargin)
		const useReserve = if opts.respectReserve ~= nil
			then (if trackReactive
				then Flux.read(opts.respectReserve)
				else Flux.untrack(function()
					return Flux.read(opts.respectReserve)
				end)) == true
			else false
		if useReserve then
			const res = if trackReactive then LayerHost.reserve:get() else LayerHost.reserve:peek()
			edges = addEdges(edges, res)
		end
		return edges
	end

	type KeepClearRecord = {
		read object: GuiObject?,
		read position: Flux.Reactive<Vector2>,
		read size: Flux.Reactive<Vector2>,
		read visible: Flux.Reactive<boolean>?,
	}

	const function nudgeKeepClear(pos: Vector2, size: Vector2, bounds: Rect?, insets: LayerHost.Edges): Vector2
		if opts.keepClear == nil then
			return pos
		end
		const list = Flux.untrack(function(): { KeepClear }?
			return Flux.read(opts.keepClear :: Flux.Reactive<{ KeepClear }>)
		end)
		if list == nil or #list == 0 then
			return pos
		end
		const origin, scale = readOriginAndScale()
		local x, y = pos.X, pos.Y
		for _, item in list do
			local regionPos: Vector2? = nil
			local regionSize: Vector2? = nil
			local shown = true
			if isGuiBase2d(item) then
				const gui = item :: GuiObject
				const okVis, vis = Internal.readProp(gui, "Visible")
				shown = not okVis or vis ~= false
				if shown then
					const okP, p = Internal.readProp(gui, "AbsolutePosition")
					const okS, s = Internal.readProp(gui, "AbsoluteSize")
					regionPos = if okP then p else nil
					regionSize = if okS then s else nil
				end
			elseif type(item) == "table" then
				const rec = (item :: any) :: KeepClearRecord
				shown = if rec.visible ~= nil
					then Flux.untrack(function()
						return Flux.read(rec.visible)
					end) ~= false
					else true
				if shown then
					regionPos = Flux.untrack(function()
						return Flux.read(rec.position)
					end)
					regionSize = Flux.untrack(function()
						return Flux.read(rec.size)
					end)
				end
			end
			if shown and regionPos ~= nil and regionSize ~= nil and regionSize.X > 0 and regionSize.Y > 0 then
				const rx = (regionPos.X - origin.X) / scale
				const ry = (regionPos.Y - origin.Y) / scale
				const rw = regionSize.X / scale
				const rh = regionSize.Y / scale
				if x < rx + rw and x + size.X > rx and y < ry + rh and y + size.Y > ry then
					const candidates = {
						Vector2.new(rx - size.X, y),
						Vector2.new(rx + rw, y),
						Vector2.new(x, ry - size.Y),
						Vector2.new(x, ry + rh),
					}
					local bestPos: Vector2? = nil
					local bestDist = math.huge
					for _, cand in candidates do
						const clampedCand = clampBox(cand, size, bounds, insets)
						const overlaps = clampedCand.X < rx + rw
							and clampedCand.X + size.X > rx
							and clampedCand.Y < ry + rh
							and clampedCand.Y + size.Y > ry
						if not overlaps then
							const dist = (clampedCand - Vector2.new(x, y)).Magnitude
							if dist < bestDist then
								bestDist = dist
								bestPos = clampedCand
							end
						end
					end
					if bestPos ~= nil then
						x, y = bestPos.X, bestPos.Y
					end
				end
			end
		end
		return Vector2.new(math.round(x), math.round(y))
	end

	const function settle(
		value: Vector2,
		size: Vector2,
		bounds: Rect?,
		held: boolean,
		candidate: Edge?,
		commit: boolean?
	): (Vector2, Edge?)
		const insets = resolveInsets(held, false)
		local clamped = clampBox(value, size, bounds, insets)
		const parked = if commit
			then candidate
			elseif snapping ~= nil then edgeOfBox(clamped, size, bounds, snapping)
			else nil
		if bounds ~= nil and parked ~= nil and not held then
			const snapInsets = if opts.flush then ZERO_EDGES else insets
			const minX = math.round(bounds.x + snapInsets.left)
			const maxX = math.max(minX, math.round(bounds.x + bounds.width - size.X - snapInsets.right))
			const minY = math.round(bounds.y + snapInsets.top)
			const maxY = math.max(minY, math.round(bounds.y + bounds.height - size.Y - snapInsets.bottom))
			if parked == "left" then
				clamped = Vector2.new(minX, clamped.Y)
			elseif parked == "right" then
				clamped = Vector2.new(maxX, clamped.Y)
			elseif parked == "top" then
				clamped = Vector2.new(clamped.X, minY)
			else
				clamped = Vector2.new(clamped.X, maxY)
			end
		end
		if not held and not (opts.flush and parked ~= nil) then
			clamped = nudgeKeepClear(clamped, size, bounds, insets)
		end
		return clamped, parked
	end

	const function place(value: Vector2, size: Vector2, candidate: Edge?, commit: boolean?)
		if destroyed then
			return
		end
		positionSeeded = true
		const bounds = resolveBounds(false)
		const held = dragging:peek()
		const settled, parked = settle(value, size, bounds, held, candidate, commit)
		control.set(settled)
		if snapping ~= nil and not held then
			edge:set(parked)
		end
	end

	const function setPosition(value: Vector2)
		if destroyed or Flux.read(opts.disabled) == true then
			return
		end
		place(value, readElementSize())
	end

	local startPointer = Vector2.zero
	local startPosition = Vector2.zero
	local startSize = Vector2.zero
	local pointerScale = 1

	const function updateCandidate(clampedPos: Vector2, size: Vector2, bounds: Rect?)
		snapCandidate:set(if snapping ~= nil then edgeOfBox(clampedPos, size, bounds, snapping) else nil)
	end

	const function ensureSeeded()
		if not positionSeeded then
			const seeded, ready = initialOffsetOf(element)
			if ready then
				positionSeeded = true
				control.set(seeded)
			end
		end
	end

	const function begin(pointer: Vector2, scale: number?): boolean
		if destroyed or Flux.read(opts.disabled) == true then
			return false
		end
		ensureSeeded()
		positionSeeded = true
		startPointer = pointer
		startPosition = current()
		startSize = readElementSize()
		const _, parentScale = readOriginAndScale()
		const resolvedScale = if scale ~= nil and scale > 0 then scale else parentScale
		pointerScale = if resolvedScale > 0 then resolvedScale else 1
		dragging:set(true)
		updateCandidate(startPosition, startSize, resolveBounds(false))
		if onDragStart then
			onDragStart()
		end
		if destroyed then
			return false
		end
		return true
	end

	const function moveTo(pointer: Vector2)
		if destroyed or not dragging:peek() then
			return
		end
		const resolvedAxis: Axis = (if opts.axis ~= nil then Flux.read(opts.axis) else nil) or "both"
		const dx = if resolvedAxis == "y" then 0 else (pointer.X - startPointer.X) / pointerScale
		const dy = if resolvedAxis == "x" then 0 else (pointer.Y - startPointer.Y) / pointerScale
		const rawTarget = Vector2.new(startPosition.X + dx, startPosition.Y + dy)
		const bounds = resolveBounds(false)
		const clamped = clampBox(rawTarget, startSize, bounds, resolveInsets(true, false))
		updateCandidate(clamped, startSize, bounds)
		place(rawTarget, startSize)
	end

	const function finish()
		if destroyed or not dragging:peek() then
			return
		end
		const candidate = snapCandidate:peek()
		edge:set(candidate)
		dragging:set(false)
		place(position:peek(), readElementSize(), candidate, true)
		snapCandidate:set(nil)
		if not destroyed and onDragEnd then
			onDragEnd(position:peek(), edge:peek())
		end
	end

	const udim2 = Flux.withOwner(nil, function(): Flux.Node<UDim2>
		return Flux.computed(function(): UDim2
			geomRev:get()
			const pos = position:get()
			const ap = readAnchorPoint(element)
			if ap.X == 0 and ap.Y == 0 then
				return UDim2.fromOffset(math.round(pos.X), math.round(pos.Y))
			end
			const size = readElementSize()
			return UDim2.fromOffset(math.round(pos.X + ap.X * size.X), math.round(pos.Y + ap.Y * size.Y))
		end)
	end)

	const connections: { RBXScriptConnection } = {}
	const geomConns: { RBXScriptConnection } = {}
	local stopScaleWatch: (() -> ())? = nil
	local stopElementDestroy: (() -> ())? = nil
	local stopFollow: (() -> ())? = nil
	const detaches: { [() -> ()]: true } = {}

	const function rewatchGeometry()
		Internal.disconnectList(geomConns)
		if stopScaleWatch ~= nil then
			stopScaleWatch()
			stopScaleWatch = nil
		end
		if destroyed or element == nil then
			return
		end
		Internal.tryConnectProp(element, "AbsoluteSize", bumpGeom, geomConns)
		Internal.tryConnectProp(element, "AnchorPoint", bumpGeom, geomConns)
		const _, _, guiParent = parentSpaceOf(element)
		if guiParent ~= nil then
			Internal.tryConnectProp(guiParent, "AbsoluteSize", bumpGeom, geomConns)
			Internal.tryConnectProp(guiParent, "AbsolutePosition", bumpGeom, geomConns)
		end
		if game ~= nil then
			stopScaleWatch = Internal.watchScale(element, bumpGeom)
		end
	end

	rewatchGeometry()
	if element ~= nil and (element :: any).AncestryChanged ~= nil then
		connections[#connections + 1] = (element :: GuiObject).AncestryChanged:Connect(function()
			if not destroyed then
				rewatchGeometry()
				bumpGeom()
			end
		end)
	end

	const function attach(target: GuiObject): () -> ()
		local detached = false
		local began: RBXScriptConnection? = nil
		local stopDestroying: (() -> ())? = nil
		local activeTargetFollow: (() -> ())? = nil
		const function detach()
			if detached then
				return
			end
			detached = true
			detaches[detach] = nil
			if activeTargetFollow ~= nil then
				const stop = activeTargetFollow
				activeTargetFollow = nil
				if stopFollow == stop then
					stopFollow = nil
				end
				stop()
				if not destroyed and dragging:peek() then
					finish()
				end
			end
			if began ~= nil then
				began:Disconnect()
				const index = table.find(connections, began)
				if index then
					table.remove(connections, index)
				end
				began = nil
			end
			if stopDestroying ~= nil then
				stopDestroying()
				stopDestroying = nil
			end
		end
		if destroyed or target == nil or (target :: any).InputBegan == nil then
			return detach
		end
		began = target.InputBegan:Connect(function(input: InputObject)
			if
				detached
				or destroyed
				or stopFollow ~= nil
				or not Pointer.isPrimary(input)
				or Flux.read(opts.disabled) == true
				or Interact.covered(input.Position.X, input.Position.Y, target, input)
			then
				return
			end
			if onPress then
				onPress()
				if detached or destroyed or stopFollow ~= nil or Flux.read(opts.disabled) == true then
					return
				end
			end
			const pressPos = Vector2.new(input.Position.X, input.Position.Y)
			const _, parentScale = readOriginAndScale()
			const scaleAtStart = if parentScale > 0 then parentScale else Geometry.scaleOf(target)
			local startedDrag = false
			if slop <= 0 then
				if not begin(pressPos, scaleAtStart) then
					return
				end
				startedDrag = true
				if detached or destroyed or stopFollow ~= nil then
					if not destroyed and stopFollow == nil and dragging:peek() then
						finish()
					end
					return
				end
			end
			local stop: (() -> ())? = nil
			const function release()
				if stopFollow == stop then
					stopFollow = nil
				end
				if activeTargetFollow == stop then
					activeTargetFollow = nil
				end
				if startedDrag then
					finish()
				end
			end
			const pointerAxis = Flux.computed(function(): Pointer.Axis?
				const a = if opts.axis ~= nil then Flux.read(opts.axis) else "both"
				return if a == "x" or a == "y" then a else nil
			end)
			stop = Pointer.follow(input, function(pointer: Vector2)
				if Flux.read(opts.disabled) == true then
					if stop ~= nil then
						stop()
					end
					pointerAxis:Destroy()
					release()
					return
				end
				if not startedDrag then
					if not begin(pressPos, scaleAtStart) then
						if stop ~= nil then
							stop()
						end
						pointerAxis:Destroy()
						return
					end
					startedDrag = true
				end
				moveTo(pointer)
			end, function(_canceled: boolean)
				pointerAxis:Destroy()
				release()
			end, {
				target = target,
				axis = pointerAxis,
				slop = slop,
			})
			stopFollow = stop
			activeTargetFollow = stop
		end)
		table.insert(connections, began :: RBXScriptConnection)
		stopDestroying = Handles.onDestroying(target, detach)
		detaches[detach] = true
		if Flux.getOwner() ~= nil then
			Flux.cleanup(detach)
		end
		return detach
	end

	local bindWatch: Flux.Node<nil>? = nil
	local resizeWatch: Flux.Node<nil>? = nil
	local handle: Drag

	const function destroy(_self: any?)
		if destroyed then
			return
		end
		destroyed = true
		dragTracker.untrack(destroy)
		if stopElementDestroy ~= nil then
			const sd = stopElementDestroy
			stopElementDestroy = nil
			sd()
		end
		if stopScaleWatch ~= nil then
			stopScaleWatch()
			stopScaleWatch = nil
		end
		Internal.disconnectList(geomConns)
		for detach in table.clone(detaches) do
			detach()
		end
		table.clear(detaches)
		Internal.disconnectList(connections)
		const stop = stopFollow
		if stop then
			stopFollow = nil
			stop()
		end
		if bindWatch ~= nil then
			bindWatch:Destroy()
			bindWatch = nil
		end
		if resizeWatch ~= nil then
			resizeWatch:Destroy()
			resizeWatch = nil
		end
		if canStore and registry[element] == handle then
			registry[element] = nil
		end
		dragging:set(false)
		snapCandidate:set(nil)
		udim2:Destroy()
		geomRev:Destroy()
		dragging:Destroy()
		edge:Destroy()
		snapCandidate:Destroy()
		if not isModel then
			position:Destroy()
		end
	end
	dragTracker.track(destroy)
	if canStore then
		stopElementDestroy = Handles.onDestroying(element, destroy)
	end
	if Flux.getOwner() then
		Flux.cleanup(destroy)
	end

	-- Attach default or configured handle(s) without binding them only to an inner child owner.
	Flux.withOwner(nil, function()
		const rawHandle = opts.handle
		if rawHandle == nil then
			if element ~= nil then
				attach(element)
			end
		elseif
			type(rawHandle) == "table"
			and (rawHandle :: any).IsA == nil
			and (rawHandle :: any).InputBegan == nil
		then
			for _, target in rawHandle :: { GuiObject } do
				attach(target)
			end
		else
			attach((rawHandle :: any) :: GuiObject)
		end
	end)

	const function gesture(from: Vector2, to: Vector2, release: boolean?)
		if not dragging:peek() and onPress then
			onPress()
		end
		if not begin(from) then
			return
		end
		moveTo(to)
		if release ~= false then
			finish()
		end
	end

	resizeWatch = Flux.withOwner(nil, function(): Flux.Node<nil>
		return Flux.effect(function()
			geomRev:get()
			const bounds = resolveBounds(true)
			const size = readElementSize()
			const parkedEdge = edge:get()
			resolveInsets(false, true)
			if opts.keepClear ~= nil then
				const clearList = Flux.read(opts.keepClear)
				if clearList ~= nil then
					for _, item in clearList do
						if type(item) == "table" and not isGuiBase2d(item) then
							const rec = (item :: any) :: KeepClearRecord
							if rec.visible ~= nil then
								Flux.read(rec.visible)
							end
							Flux.read(rec.position)
							Flux.read(rec.size)
						end
					end
				end
			end
			if not positionSeeded then
				const seeded, ready = Flux.untrack(function(): (Vector2, boolean)
					return initialOffsetOf(element)
				end)
				if ready then
					positionSeeded = true
					Flux.untrack(function()
						control.set(seeded)
					end)
				else
					return
				end
			end
			if dragging:peek() then
				return
			end
			if bounds ~= nil and (bounds.width <= 0 or bounds.height <= 0) then
				return
			end
			Flux.untrack(function()
				local at = current()
				const held = edge:peek()
				if opts.flush and bounds ~= nil then
					if held == "right" then
						at = Vector2.new(bounds.x + bounds.width, at.Y)
					elseif held == "bottom" then
						at = Vector2.new(at.X, bounds.y + bounds.height)
					end
				end
				const settled, parked = settle(at, size, bounds, false, parkedEdge, parkedEdge ~= nil)
				if settled ~= current() then
					control.set(settled)
				end
				if snapping ~= nil then
					edge:set(parked)
				end
			end)
		end)
	end)

	if shouldBind and element ~= nil then
		bindWatch = Flux.withOwner(nil, function(): Flux.Node<nil>
			return Flux.effect(function()
				const nextUdim = udim2:get()
				if positionSeeded then
					Internal.tryWriteProp(element, "Position", nextUdim)
				end
			end)
		end)
	end

	handle = table.freeze({
		dragging = dragging :: Flux.Node<boolean>,
		position = position,
		udim2 = udim2,
		setPosition = setPosition,
		edge = edge :: Flux.Node<Edge?>,
		snapCandidate = snapCandidate :: Flux.Node<Edge?>,
		attach = attach,
		Destroy = destroy,
	})
	if canStore then
		registry[element] = handle
	end
	gestures[handle] = gesture
	return handle
end

const function reset()
	dragTracker.reset()
	Handles.clear(registry)
end

Testing.register("Drag", {
	reset = reset,
	tracked = dragTracker.count,
	gesture = function(drag: Drag, from: Vector2, to: Vector2, release: boolean?)
		gestures[drag](from, to, release)
	end,
})

return table.freeze(Drag)
