--!strict
--!optimize 2
--[[
Positions a floating element (menu, popover, tooltip) relative to an anchor: side and alignment, gap, viewport flip
and edge shift, and an arrow pointing at the anchor. `Popper.compute` performs pure rectangle math; `Popper.new`
subscribes to live instance geometry and returns reactive placement nodes.

```luau
const placement = Popper.compute({
	anchor = { x = 100, y = 40, width = 80, height = 24 },
	size = { width = 160, height = 120 },
	viewport = { x = 0, y = 0, width = 1280, height = 720 },
	side = "bottom",
})
```

[Open Documentation](https://flux.kohl.gg/guide/packages/primitives)
]]

const Flux = require("./Flux")
const Geometry = require("./Geometry")
const Handles = require("./Handles")
const Internal = require("./Internal")
const LayerHost = require("./LayerHost")
const LayoutReady = require("./LayoutReady")
const Testing = require("./Testing")
const TouchControls = require("./TouchControls")
const Visible = require("./Visible")

const Compat = Flux.Compat
const UDim2 = Compat.UDim2
const Vector2 = Compat.Vector2

--[[
Axis-aligned rectangle in offset pixels (`x`, `y`, `width`, `height`).

[Open Documentation](https://flux.kohl.gg/api/Popper#rect)
]]
export type Rect = {
	--[[
	Left coordinate in offset pixels.

	[Open Documentation](https://flux.kohl.gg/api/Popper#rect)
	]]
	x: number,
	--[[
	Top coordinate in offset pixels.

	[Open Documentation](https://flux.kohl.gg/api/Popper#rect)
	]]
	y: number,
	--[[
	Horizontal extent in offset pixels.

	[Open Documentation](https://flux.kohl.gg/api/Popper#rect)
	]]
	width: number,
	--[[
	Vertical extent in offset pixels.

	[Open Documentation](https://flux.kohl.gg/api/Popper#rect)
	]]
	height: number,
}
--[[
Width and height dimensions in offset pixels.

[Open Documentation](https://flux.kohl.gg/api/Popper#size)
]]
export type Size = {
	--[[
	Horizontal extent in offset pixels.

	[Open Documentation](https://flux.kohl.gg/api/Popper#size)
	]]
	width: number,
	--[[
	Vertical extent in offset pixels.

	[Open Documentation](https://flux.kohl.gg/api/Popper#size)
	]]
	height: number,
}
--[[
Side of the anchor where the floating element is placed (`"top"`, `"bottom"`, `"left"`, or `"right"`).

[Open Documentation](https://flux.kohl.gg/api/Popper#side)
]]
export type Side = "top" | "bottom" | "left" | "right"
--[[
Alignment along the chosen `Side` (`"start"`, `"center"`, or `"end"`).

[Open Documentation](https://flux.kohl.gg/api/Popper#align)
]]
export type Align = "start" | "center" | "end"

--[[
Rectangle inputs and positioning policy passed to `Popper.compute`.

[Open Documentation](https://flux.kohl.gg/api/Popper#computeoptions)
]]
export type ComputeOptions = {
	--[[
	Anchor bounding rectangle in viewport space.

	[Open Documentation](https://flux.kohl.gg/api/Popper#computeoptions)
	]]
	anchor: Rect,
	--[[
	Floating element size.

	[Open Documentation](https://flux.kohl.gg/api/Popper#computeoptions)
	]]
	size: Size,
	--[[
	Available viewport bounds clamping placement.

	[Open Documentation](https://flux.kohl.gg/api/Popper#computeoptions)
	]]
	viewport: Rect,
	--[[
	Preferred anchor side (defaults to `"bottom"`).

	[Open Documentation](https://flux.kohl.gg/api/Popper#computeoptions)
	]]
	side: Side?,
	--[[
	Preferred alignment along `side` (defaults to `"center"`).

	[Open Documentation](https://flux.kohl.gg/api/Popper#computeoptions)
	]]
	align: Align?,
	--[[
	Gap between anchor and floating element in pixels.

	[Open Documentation](https://flux.kohl.gg/api/Popper#computeoptions)
	]]
	offset: number?,
	--[[
	Shift along the aligned edge in pixels.

	[Open Documentation](https://flux.kohl.gg/api/Popper#computeoptions)
	]]
	alignOffset: number?,
	--[[
	Flips to the opposite side when the element overflows the viewport (default `true`).

	[Open Documentation](https://flux.kohl.gg/api/Popper#computeoptions)
	]]
	flip: boolean?,
	--[[
	Shifts along and across the viewport to stay within `padding` edges (default `true`).

	[Open Documentation](https://flux.kohl.gg/api/Popper#computeoptions)
	]]
	shift: boolean?,
	--[[
	Minimum margin in pixels kept from viewport edges.

	[Open Documentation](https://flux.kohl.gg/api/Popper#computeoptions)
	]]
	padding: number?,
	--[[
	Arrow half-width in pixels; keeps the arrow base inset from the floating element's corners.

	[Open Documentation](https://flux.kohl.gg/api/Popper#computeoptions)
	]]
	arrow: number?,
}

--[[
Computed coordinates, resolved `side` and `align`, optional arrow base offset, and viewport fit returned by `Popper.compute`.

[Open Documentation](https://flux.kohl.gg/api/Popper#placement)
]]
export type Placement = {
	--[[
	Left edge of the floating element, in the units of `ComputeOptions.anchor`.

	[Open Documentation](https://flux.kohl.gg/api/Popper#placement)
	]]
	x: number,
	--[[
	Top edge of the floating element, in the units of `ComputeOptions.anchor`.

	[Open Documentation](https://flux.kohl.gg/api/Popper#placement)
	]]
	y: number,
	--[[
	Side of the anchor it is on, opposite `ComputeOptions.side` when flipped.

	[Open Documentation](https://flux.kohl.gg/api/Popper#placement)
	]]
	side: Side,
	--[[
	Alignment along that side.

	[Open Documentation](https://flux.kohl.gg/api/Popper#placement)
	]]
	align: Align,
	--[[
	Arrow base position relative to the floating element's top-left corner, when `ComputeOptions.arrow` is provided.

	[Open Documentation](https://flux.kohl.gg/api/Popper#placement)
	]]
	arrow: { x: number, y: number }?,
	--[[
	Whether the placed element lies completely inside the padded viewport bounds.

	[Open Documentation](https://flux.kohl.gg/api/Popper#placement)
	]]
	fits: boolean,
}

const OPPOSITE: { [string]: Side } = { top = "bottom", bottom = "top", left = "right", right = "left" }

const Popper = {}

const function isVertical(side: Side): boolean
	return side == "top" or side == "bottom"
end

const function clamp(value: number, min: number, max: number): number
	if max < min then
		return min
	end
	return math.clamp(value, min, max)
end

const function place(opts: ComputeOptions, side: Side, align: Align): (number, number)
	const anchor, size = opts.anchor, opts.size
	const offset, alignOffset = opts.offset or 0, opts.alignOffset or 0
	if isVertical(side) then
		const y = if side == "top" then anchor.y - size.height - offset else anchor.y + anchor.height + offset
		const x = if align == "start"
			then anchor.x
			elseif align == "end" then anchor.x + anchor.width - size.width
			else anchor.x + (anchor.width - size.width) / 2
		return x + alignOffset, y
	end
	const x = if side == "left" then anchor.x - size.width - offset else anchor.x + anchor.width + offset
	const y = if align == "start"
		then anchor.y
		elseif align == "end" then anchor.y + anchor.height - size.height
		else anchor.y + (anchor.height - size.height) / 2
	return x, y + alignOffset
end

-- How far the element pokes out of the viewport on the side's own axis.
const function mainOverflow(opts: ComputeOptions, side: Side, x: number, y: number): number
	const viewport, size, padding = opts.viewport, opts.size, opts.padding or 0
	if side == "top" then
		return math.max(0, viewport.y + padding - y)
	elseif side == "bottom" then
		return math.max(0, y + size.height - (viewport.y + viewport.height - padding))
	elseif side == "left" then
		return math.max(0, viewport.x + padding - x)
	end
	return math.max(0, x + size.width - (viewport.x + viewport.width - padding))
end

--[[
Computes a `Placement` for `opts.size` against `opts.anchor` inside `opts.viewport`, applying optional viewport flip,
edge shift, and arrow positioning.

[Open Documentation](https://flux.kohl.gg/api/Popper#compute)
]]
function Popper.compute(opts: ComputeOptions): Placement
	local side: Side = opts.side or "bottom"
	const align: Align = opts.align or "center"
	const viewport, size, padding = opts.viewport, opts.size, opts.padding or 0
	local x, y = place(opts, side, align)

	if opts.flip ~= false then
		const overflow = mainOverflow(opts, side, x, y)
		if overflow > 0 then
			const flipped = OPPOSITE[side]
			const fx, fy = place(opts, flipped, align)
			if mainOverflow(opts, flipped, fx, fy) < overflow then
				side, x, y = flipped, fx, fy
			end
		end
	end

	if opts.shift ~= false then
		x = clamp(x, viewport.x + padding, viewport.x + viewport.width - padding - size.width)
		y = clamp(y, viewport.y + padding, viewport.y + viewport.height - padding - size.height)
	end

	local arrow
	if opts.arrow then
		const half = opts.arrow
		const anchor = opts.anchor
		if isVertical(side) then
			const ax = if size.width < 2 * half
				then size.width / 2
				else clamp(anchor.x + anchor.width / 2 - x, half, size.width - half)
			arrow = {
				x = ax,
				y = if side == "top" then size.height else 0,
			}
		else
			const ay = if size.height < 2 * half
				then size.height / 2
				else clamp(anchor.y + anchor.height / 2 - y, half, size.height - half)
			arrow = {
				x = if side == "left" then size.width else 0,
				y = ay,
			}
		end
	end

	const fits = x >= viewport.x + padding
		and y >= viewport.y + padding
		and x + size.width <= viewport.x + viewport.width - padding
		and y + size.height <= viewport.y + viewport.height - padding

	return { x = x, y = y, side = side, align = align, arrow = arrow, fits = fits }
end

--[[
Reactive positioning options passed to `Popper.new`.

[Open Documentation](https://flux.kohl.gg/api/Popper#options)
]]
export type Options = {
	--[[
	Reactive preferred anchor side (default `"bottom"`).

	[Open Documentation](https://flux.kohl.gg/api/Popper#options)
	]]
	side: Flux.Reactive<Side>?,
	--[[
	Reactive alignment along `side` (default `"center"`).

	[Open Documentation](https://flux.kohl.gg/api/Popper#options)
	]]
	align: Flux.Reactive<Align>?,
	--[[
	Reactive pixel gap between anchor and floating element (default `0`).

	[Open Documentation](https://flux.kohl.gg/api/Popper#options)
	]]
	offset: Flux.Reactive<number>?,
	--[[
	Reactive pixel shift along the aligned edge (default `0`).

	[Open Documentation](https://flux.kohl.gg/api/Popper#options)
	]]
	alignOffset: Flux.Reactive<number>?,
	--[[
	Reactive flag toggling viewport flip on overflow.

	[Open Documentation](https://flux.kohl.gg/api/Popper#options)
	]]
	flip: Flux.Reactive<boolean>?,
	--[[
	Reactive flag toggling viewport edge shifting.

	[Open Documentation](https://flux.kohl.gg/api/Popper#options)
	]]
	shift: Flux.Reactive<boolean>?,
	--[[
	Reactive minimum pixel margin from viewport edges (default `0`).

	[Open Documentation](https://flux.kohl.gg/api/Popper#options)
	]]
	padding: Flux.Reactive<number>?,
	--[[
	Reactive arrow half-width in pixels.

	[Open Documentation](https://flux.kohl.gg/api/Popper#options)
	]]
	arrow: Flux.Reactive<number>?,
	--[[
	Blocks pointer pass-through on the floating `element` via `Active = true` while attached (`true` by default; pass
	`false` for non-interactive tooltips).

	[Open Documentation](https://flux.kohl.gg/api/Popper#options)
	]]
	blockPointer: boolean?,
}

const EMPTY_OPTIONS: Options = table.freeze({}) :: Options

--[[
Reactive floating placement handle returned by `Popper.new` and looked up via `Popper.of`.

[Open Documentation](https://flux.kohl.gg/api/Popper#popper-1)
]]
export type Popper = {
	--[[
	Live computed `Placement` node driven by anchor, element, and viewport geometry.

	[Open Documentation](https://flux.kohl.gg/api/Popper#popper-1)
	]]
	read placement: Flux.Node<Placement>,
	--[[
	Offset position of the floating element in its parent, assuming `AnchorPoint = (0, 0)`.

	[Open Documentation](https://flux.kohl.gg/api/Popper#popper-1)
	]]
	read position: Flux.Node<UDim2>,
	--[[
	Anchor point aligned to the edge facing the anchor; bind together with `anchored` in place of `position` so resizing
	surfaces stay anchored while placement settles.

	[Open Documentation](https://flux.kohl.gg/api/Popper#popper-1)
	]]
	read anchorPoint: Flux.Node<Vector2>,
	--[[
	Offset position paired with `anchorPoint` in the floating element's parent.

	[Open Documentation](https://flux.kohl.gg/api/Popper#popper-1)
	]]
	read anchored: Flux.Node<UDim2>,
	--[[
	Becomes `true` once the floating element has settled with nonzero layout dimensions inside its `LayerCollector`.

	[Open Documentation](https://flux.kohl.gg/api/Popper#popper-1)
	]]
	read ready: Flux.Node<boolean>,
	--[[
	Reactive boolean node tracking whether the anchor is currently visible with a non-empty clipped rectangle across
	ancestor `ClipsDescendants`, `ScrollingFrame`, `CanvasGroup`, and `LayerCollector` bounds.

	[Open Documentation](https://flux.kohl.gg/api/Popper#popper-1)
	]]
	read anchorVisible: Flux.Node<boolean>,
	--[[
	Disconnects geometry watchers, removes the handle from `Popper.of`, and tears down all derived placement nodes.

	[Open Documentation](https://flux.kohl.gg/api/Popper#popper-1)
	]]
	read Destroy: (self: unknown) -> (),
}

const registry = Handles.new() :: Handles.Handles<GuiObject, Popper>
const EMPTY: Rect = table.freeze({ x = 0, y = 0, width = 0, height = 0 }) :: any

const function sameRect(a: Rect, b: Rect): boolean
	return a.x == b.x and a.y == b.y and a.width == b.width and a.height == b.height
end

const function sameSize(a: Size, b: Size): boolean
	return a.width == b.width and a.height == b.height
end

const function samePlacement(a: Placement, b: Placement): boolean
	if a.x ~= b.x or a.y ~= b.y or a.side ~= b.side or a.align ~= b.align or a.fits ~= b.fits then
		return false
	end
	const aa, ba = a.arrow, b.arrow
	if aa == ba then
		return true
	elseif aa == nil or ba == nil then
		return false
	end
	return aa.x == ba.x and aa.y == ba.y
end

const function viewportHostOf(element: GuiObject): GuiBase2d?
	const frame = LayerHost.hostOf(element) or element:FindFirstAncestorWhichIsA("LayerCollector")
	if frame ~= nil and frame:IsA("GuiBase2d") then
		return frame
	end
	return nil
end

-- The safe host in the element parent's units. Keyboard bounds use physical screen pixels;
-- intersect only hosts they cover, converting to host coordinates once.
const function viewportCoords(element: GuiObject, origin: Vector2, scale: number): (number, number, number, number)
	const frame = viewportHostOf(element)
	if frame == nil then
		return 0, 0, 0, 0
	end
	const safeScale = if scale > 0 then scale else 1
	const fPos, fSize = frame.AbsolutePosition, frame.AbsoluteSize
	const vx = (fPos.X - origin.X) / safeScale
	const vy = (fPos.Y - origin.Y) / safeScale
	const vw = fSize.X / safeScale
	local vh = fSize.Y / safeScale
	const keyboard = TouchControls.keyboardNow()
	if keyboard then
		const at = fPos + TouchControls.origin()
		if keyboard.right > at.X and keyboard.left < at.X + fSize.X and keyboard.bottom > at.Y then
			vh = math.clamp((keyboard.top - at.Y) / safeScale, 0, vh)
		end
	end
	return vx, vy, vw, vh
end

--[[
Returns the available viewport bounds for `element` in its parent's unscaled offset coordinates, clipped to any visible
on-screen keyboard.

[Open Documentation](https://flux.kohl.gg/api/Popper#viewport)
]]
function Popper.viewport(element: GuiObject): Rect
	const parent = element.Parent
	const origin = if parent and parent:IsA("GuiBase2d") then parent.AbsolutePosition else Vector2.zero
	const rawScale = if parent then Internal.scaleOf(parent) else 1
	const scale = if rawScale > 0 then rawScale else 1
	const vx, vy, vw, vh = viewportCoords(element, origin, scale)
	return { x = vx, y = vy, width = vw, height = vh }
end

--[[
Returns the active `Popper` handle attached to `element`, or `nil` if none is attached.

[Open Documentation](https://flux.kohl.gg/api/Popper#of)
]]
function Popper.of(element: GuiObject): Popper?
	return if element ~= nil then registry[element] else nil
end

--[[
Subscribes to live geometry on `anchor` and `element`, returning reactive `placement`, `position`, `anchorPoint`,
`anchored`, `anchorVisible`, and `ready` nodes in the element parent's coordinate units. Tears down on owning scope
disposal or `element` destruction.

[Open Documentation](https://flux.kohl.gg/api/Popper#new)
]]
function Popper.new(anchor: GuiBase2d, element: GuiObject, options: Options?): Popper
	if element ~= nil then
		const existing = registry[element]
		if existing ~= nil then
			existing:Destroy()
		end
	end
	const opts: Options = options or EMPTY_OPTIONS
	const outerOwner = Flux.getOwner()
	local destroyed = false
	local stopElementDestroy: (() -> ())? = nil
	local scope: Flux.Scope
	local attached: Popper

	const function destroy(_self: any?)
		if destroyed then
			return
		end
		destroyed = true
		if element ~= nil and registry[element] == attached then
			registry[element] = nil
		end
		if stopElementDestroy ~= nil then
			const stop = stopElementDestroy
			stopElementDestroy = nil
			stop()
		end
		scope:Destroy()
	end

	const buildPopper = Flux.bindContext(function(): (Flux.Scope, Popper)
		return Flux.scope(function(): Popper
			const anchorRect = Flux.signal(EMPTY, sameRect)
			const elementSize = Flux.signal({ width = 0, height = 0 }, sameSize)
			const viewport = Flux.signal(EMPTY, sameRect)
			const laidOut = Flux.signal(game == nil)

			if opts.blockPointer ~= false then
				Flux.cleanup(Internal.blockPointer(element))
			end

			const function updateGeometry()
				const parent = element.Parent
				const origin = if parent and parent:IsA("GuiBase2d") then parent.AbsolutePosition else Vector2.zero
				const rawScale = if parent then Internal.scaleOf(parent) else 1
				const scale = if rawScale > 0 then rawScale else 1

				const aPos, aSize = anchor.AbsolutePosition, anchor.AbsoluteSize
				const ax = (aPos.X - origin.X) / scale
				const ay = (aPos.Y - origin.Y) / scale
				const aw = aSize.X / scale
				const ah = aSize.Y / scale
				const prevAnchor = anchorRect:peek()
				if prevAnchor.x ~= ax or prevAnchor.y ~= ay or prevAnchor.width ~= aw or prevAnchor.height ~= ah then
					anchorRect:set({ x = ax, y = ay, width = aw, height = ah })
				end

				const size = element.AbsoluteSize
				const w = size.X / scale
				const h = size.Y / scale
				const prevSize = elementSize:peek()
				if prevSize.width ~= w or prevSize.height ~= h then
					elementSize:set({ width = w, height = h })
				end

				const vx, vy, vw, vh = viewportCoords(element, origin, scale)
				const prevView = viewport:peek()
				if prevView.x ~= vx or prevView.y ~= vy or prevView.width ~= vw or prevView.height ~= vh then
					viewport:set({ x = vx, y = vy, width = vw, height = vh })
				end
			end

			local refreshing = false
			const refresh = Flux.bindContext(function()
				if destroyed or refreshing or (game ~= nil and not element:IsDescendantOf(game)) then
					return
				end
				refreshing = true
				const ok, err: any = (pcall :: (...any) -> (boolean, any))(Flux.untrack, updateGeometry)
				refreshing = false
				if not ok then
					error(err, 0)
				end
			end)
			refresh()

			const parentConns: { RBXScriptConnection } = {}
			const function disconnectParentConns()
				for _, conn in parentConns do
					conn:Disconnect()
				end
				table.clear(parentConns)
			end
			const function watchParent()
				disconnectParentConns()
				const parent = element.Parent
				if parent ~= nil and parent:IsA("GuiBase2d") then
					table.insert(parentConns, parent:GetPropertyChangedSignal("AbsolutePosition"):Connect(refresh))
					table.insert(parentConns, parent:GetPropertyChangedSignal("AbsoluteSize"):Connect(refresh))
				end
				const host = viewportHostOf(element)
				if host ~= nil and host ~= parent then
					table.insert(parentConns, host:GetPropertyChangedSignal("AbsolutePosition"):Connect(refresh))
					table.insert(parentConns, host:GetPropertyChangedSignal("AbsoluteSize"):Connect(refresh))
				end
			end
			watchParent()
			Flux.cleanup(disconnectParentConns)
			Flux.cleanup(anchor:GetPropertyChangedSignal("AbsolutePosition"):Connect(refresh))
			Flux.cleanup(anchor:GetPropertyChangedSignal("AbsoluteSize"):Connect(refresh))
			if (anchor :: any).AncestryChanged ~= nil then
				Flux.cleanup(anchor.AncestryChanged:Connect(refresh))
			end
			Flux.cleanup(Handles.onDestroying(anchor, refresh))
			Flux.cleanup(element:GetPropertyChangedSignal("AbsoluteSize"):Connect(refresh))
			Flux.cleanup(element.AncestryChanged:Connect(function()
				watchParent()
				refresh()
			end))
			Flux.cleanup(Internal.watchScale(element, refresh))
			-- And at once when the screen changes (a resize, an inset, a TV's scale): the signals above land a frame late.
			Geometry.onSync(refresh)
			const keyboard = if Testing.currentDisplaySource() ~= nil or LayerHost.scopedRoot() ~= nil
				then TouchControls.keyboardFor()
				else TouchControls.keyboard
			Flux.effect(Flux.on(keyboard, function()
				refresh()
			end, true))

			const placement = Flux.computed(function(): Placement
				return Popper.compute({
					anchor = anchorRect:get(),
					size = elementSize:get(),
					viewport = viewport:get(),
					side = Flux.read(opts.side),
					align = Flux.read(opts.align),
					offset = Flux.read(opts.offset),
					alignOffset = Flux.read(opts.alignOffset),
					flip = Flux.read(opts.flip),
					shift = Flux.read(opts.shift),
					padding = Flux.read(opts.padding),
					arrow = Flux.read(opts.arrow),
				})
			end, samePlacement)

			const anchorPoint = Flux.computed(function(): Vector2
				const current = placement:get()
				const along = if current.align == "start" then 0 elseif current.align == "end" then 1 else 0.5
				const side = current.side
				if isVertical(side) then
					return Vector2.new(along, if side == "top" then 1 else 0)
				end
				return Vector2.new(if side == "left" then 1 else 0, along)
			end)

			const position = Flux.computed(function(): UDim2
				const current = placement:get()
				return UDim2.fromOffset(math.round(current.x), math.round(current.y))
			end)

			const anchored = Flux.computed(function(): UDim2
				const current = placement:get()
				const point = anchorPoint:get()
				const size = elementSize:get()
				return UDim2.fromOffset(
					math.round(current.x + point.X * size.width),
					math.round(current.y + point.Y * size.height)
				)
			end)

			const ready = Flux.computed(function(): boolean
				const size = elementSize:get()
				const view = viewport:get()
				return laidOut:get() and size.width > 0 and size.height > 0 and view.width > 0 and view.height > 0
			end)

			local scopeDestroyed = false
			local anchorClipNode: Flux.Node<boolean>? = nil
			Flux.cleanup(function()
				scopeDestroyed = true
				if anchorClipNode ~= nil then
					anchorClipNode:Destroy()
					anchorClipNode = nil
				end
			end)
			const anchorVisible = Flux.computed(function(): boolean
				if destroyed or scopeDestroyed then
					return false
				end
				if anchorClipNode == nil then
					anchorClipNode = Flux.untrack(function(): Flux.Node<boolean>
						return Flux.withOwner(nil, function(): Flux.Node<boolean>
							const isA = (anchor :: any).IsA
							return if type(isA) == "function" and (anchor :: Instance):IsA("GuiObject")
								then Visible.clipped(anchor :: GuiObject)
								else Visible.new(anchor)
						end)
					end)
				end
				return (anchorClipNode :: Flux.Node<boolean>):get()
			end)

			Flux.cleanup(LayoutReady.new(element, function()
				laidOut:set(true)
			end, { measure = refresh }))

			return table.freeze({
				placement = placement,
				position = position,
				anchorPoint = anchorPoint,
				anchored = anchored,
				ready = ready,
				anchorVisible = anchorVisible,
				Destroy = destroy,
			})
		end)
	end)
	scope, attached = Flux.withOwner(nil, buildPopper)
	if element ~= nil then
		registry[element] = attached
	end
	stopElementDestroy = Handles.onDestroying(element, destroy)
	if outerOwner ~= nil then
		Flux.cleanup(destroy)
	end
	return attached
end

Testing.register("Popper", {
	reset = function()
		Handles.clear(registry)
	end,
})

return table.freeze(Popper)
