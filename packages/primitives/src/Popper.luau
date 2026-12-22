--!strict
--!optimize 2
--[[
Positions a floating element (menu, popover, tooltip) relative to an anchor: side and alignment, gap, viewport flip
and edge shift, and an arrow pointing at the anchor. `Popper.compute` performs pure rectangle math; `Popper.attach`
subscribes to live instance geometry and returns reactive placement nodes.

```luau
local placement = Popper.compute({ anchor = anchorRect, size = floatSize, viewport = screen, side = "bottom" })
```

[Open Documentation](https://flux.kohl.gg/guide/packages/primitives)
]]

const Flux = require("./Flux")
const Geometry = require("./Geometry")
const LayerHost = require("./LayerHost")
const LayoutReady = require("./LayoutReady")
const TouchControls = require("./TouchControls")
const Visible = require("./Visible")

const Compat = Flux.Compat
const UDim2 = Compat.UDim2
const Vector2 = Compat.Vector2

--[[
Axis-aligned rectangle in offset pixels (`x`, `y`, `width`, `height`).

[Open Documentation](https://flux.kohl.gg/api/Popper#rect)
]]
export type Rect = { x: number, y: number, width: number, height: number }
--[[
Width and height dimensions in offset pixels.

[Open Documentation](https://flux.kohl.gg/api/Popper#size)
]]
export type Size = { width: number, height: number }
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

[Open Documentation](https://flux.kohl.gg/api/Popper#options)
]]
export type Options = {
	--[[
	Anchor bounding rectangle in viewport space.

	[Open Documentation](https://flux.kohl.gg/api/Popper#options)
	]]
	anchor: Rect,
	--[[
	Floating element size.

	[Open Documentation](https://flux.kohl.gg/api/Popper#options)
	]]
	size: Size,
	--[[
	Available viewport bounds clamping placement.

	[Open Documentation](https://flux.kohl.gg/api/Popper#options)
	]]
	viewport: Rect,
	--[[
	Preferred anchor side (defaults to `"bottom"`).

	[Open Documentation](https://flux.kohl.gg/api/Popper#options)
	]]
	side: Side?,
	--[[
	Preferred alignment along `side` (defaults to `"center"`).

	[Open Documentation](https://flux.kohl.gg/api/Popper#options)
	]]
	align: Align?,
	--[[
	Gap between anchor and floating element in pixels.

	[Open Documentation](https://flux.kohl.gg/api/Popper#options)
	]]
	offset: number?,
	--[[
	Shift along the aligned edge in pixels.

	[Open Documentation](https://flux.kohl.gg/api/Popper#options)
	]]
	alignOffset: number?,
	--[[
	Flips to the opposite side when the element overflows the viewport (default `true`).

	[Open Documentation](https://flux.kohl.gg/api/Popper#options)
	]]
	flip: boolean?,
	--[[
	Shifts along and across the viewport to stay within `padding` edges (default `true`).

	[Open Documentation](https://flux.kohl.gg/api/Popper#options)
	]]
	shift: boolean?,
	--[[
	Minimum margin in pixels kept from viewport edges.

	[Open Documentation](https://flux.kohl.gg/api/Popper#options)
	]]
	padding: number?,
	--[[
	Arrow half-width in pixels; keeps the arrow base inset from the floating element's corners.

	[Open Documentation](https://flux.kohl.gg/api/Popper#options)
	]]
	arrow: number?,
}

--[[
Computed coordinates, resolved `side` and `align`, optional arrow base offset, and viewport fit returned by `Popper.compute`.

[Open Documentation](https://flux.kohl.gg/api/Popper#placement)
]]
export type Placement = {
	x: number,
	y: number,
	side: Side,
	align: Align,
	--[[
	Arrow base position relative to the floating element's top-left corner, when `Options.arrow` is provided.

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

const function place(opts: Options, side: Side, align: Align): (number, number)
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
const function mainOverflow(opts: Options, side: Side, x: number, y: number): number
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
function Popper.compute(opts: Options): Placement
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
Reactive positioning options passed to `Popper.attach`.

[Open Documentation](https://flux.kohl.gg/api/Popper#attachoptions)
]]
export type AttachOptions = {
	--[[
	Reactive preferred anchor side.

	[Open Documentation](https://flux.kohl.gg/api/Popper#attachoptions)
	]]
	side: Flux.Reactive<Side>?,
	--[[
	Reactive alignment along `side`.

	[Open Documentation](https://flux.kohl.gg/api/Popper#attachoptions)
	]]
	align: Flux.Reactive<Align>?,
	--[[
	Reactive pixel gap between anchor and floating element.

	[Open Documentation](https://flux.kohl.gg/api/Popper#attachoptions)
	]]
	offset: Flux.Reactive<number>?,
	--[[
	Reactive pixel shift along the aligned edge.

	[Open Documentation](https://flux.kohl.gg/api/Popper#attachoptions)
	]]
	alignOffset: Flux.Reactive<number>?,
	--[[
	Reactive flag toggling viewport flip on overflow.

	[Open Documentation](https://flux.kohl.gg/api/Popper#attachoptions)
	]]
	flip: Flux.Reactive<boolean>?,
	--[[
	Reactive flag toggling viewport edge shifting.

	[Open Documentation](https://flux.kohl.gg/api/Popper#attachoptions)
	]]
	shift: Flux.Reactive<boolean>?,
	--[[
	Reactive minimum pixel margin from viewport edges.

	[Open Documentation](https://flux.kohl.gg/api/Popper#attachoptions)
	]]
	padding: Flux.Reactive<number>?,
	--[[
	Reactive arrow half-width in pixels.

	[Open Documentation](https://flux.kohl.gg/api/Popper#attachoptions)
	]]
	arrow: Flux.Reactive<number>?,
}

--[[
Reactive attachment handle returned by `Popper.attach`.

[Open Documentation](https://flux.kohl.gg/api/Popper#attached)
]]
export type Attached = {
	--[[
	Live computed `Placement` node driven by anchor, element, and viewport geometry.

	[Open Documentation](https://flux.kohl.gg/api/Popper#attached)
	]]
	read placement: Flux.Node<Placement>,
	--[[
	Offset position of the floating element in its parent, assuming `AnchorPoint = (0, 0)`.

	[Open Documentation](https://flux.kohl.gg/api/Popper#attached)
	]]
	read position: Flux.Node<UDim2>,
	--[[
	Anchor point aligned to the edge facing the anchor; bind together with `anchored` in place of `position` so resizing
	surfaces stay anchored while placement settles.

	[Open Documentation](https://flux.kohl.gg/api/Popper#attached)
	]]
	read anchorPoint: Flux.Node<Vector2>,
	--[[
	Offset position paired with `anchorPoint` in the floating element's parent.

	[Open Documentation](https://flux.kohl.gg/api/Popper#attached)
	]]
	read anchored: Flux.Node<UDim2>,
	--[[
	Becomes `true` once the floating element has settled with nonzero layout dimensions inside its `LayerCollector`.

	[Open Documentation](https://flux.kohl.gg/api/Popper#attached)
	]]
	read ready: Flux.Node<boolean>,
	--[[
	Reactive boolean node tracking whether the anchor is currently visible with a non-empty clipped rectangle across
	ancestor `ClipsDescendants`, `ScrollingFrame`, `CanvasGroup`, and `LayerCollector` bounds.

	[Open Documentation](https://flux.kohl.gg/api/Popper#attached)
	]]
	read anchorVisible: Flux.Node<boolean>,
	--[[
	Disconnects geometry watchers and tears down all derived placement nodes.

	[Open Documentation](https://flux.kohl.gg/api/Popper#attached)
	]]
	read Destroy: (self: unknown) -> (),
}

-- `object`'s rectangle in the space whose origin is at `origin` on screen and where an offset pixel measures `scale`.
const function rectIn(object: GuiBase2d, origin: Vector2, scale: number): Rect
	const safeScale = if scale > 0 then scale else 1
	const position, size = object.AbsolutePosition, object.AbsoluteSize
	return {
		x = (position.X - origin.X) / safeScale,
		y = (position.Y - origin.Y) / safeScale,
		width = size.X / safeScale,
		height = size.Y / safeScale,
	}
end

const EMPTY: Rect = { x = 0, y = 0, width = 0, height = 0 }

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
const function viewportFor(element: GuiObject, origin: Vector2, scale: number): Rect
	const frame = viewportHostOf(element)
	if frame == nil then
		return EMPTY
	end
	const view = rectIn(frame, origin, scale)
	const keyboard = TouchControls.keyboardNow()
	if keyboard then
		local screenOrigin: Vector2
		if LayerHost.currentRoot() == nil then
			const collector: Instance? = if frame:IsA("LayerCollector")
				then frame
				else frame:FindFirstAncestorWhichIsA("LayerCollector")
			if
				collector ~= nil
				and collector:IsA("ScreenGui")
				and (
					collector.IgnoreGuiInset
					or (Compat.Enum ~= nil and collector.ScreenInsets == Compat.Enum.ScreenInsets.None)
				)
			then
				screenOrigin = Vector2.zero
			else
				screenOrigin = TouchControls.origin()
			end
		else
			screenOrigin = TouchControls.origin()
		end
		const at = frame.AbsolutePosition + screenOrigin
		const size = frame.AbsoluteSize
		if keyboard.right > at.X and keyboard.left < at.X + size.X and keyboard.bottom > at.Y then
			view.height = math.clamp((keyboard.top - at.Y) / scale, 0, view.height)
		end
	end
	return view
end

--[[
Returns the available viewport bounds for `element` in its parent's unscaled offset coordinates, clipped to any visible
on-screen keyboard.

[Open Documentation](https://flux.kohl.gg/api/Popper#viewport)
]]
function Popper.viewport(element: GuiObject): Rect
	const parent = element.Parent
	const origin = if parent and parent:IsA("GuiBase2d") then parent.AbsolutePosition else Vector2.zero
	const rawScale = if parent then Geometry.scaleOf(parent) else 1
	const scale = if rawScale > 0 then rawScale else 1
	return viewportFor(element, origin, scale)
end

--[[
Subscribes to live geometry on `anchor` and `element`, returning reactive `placement`, `position`, `anchorPoint`,
`anchored`, and `ready` nodes in the element parent's coordinate units. Tears down on owning scope disposal or
`element` destruction.

[Open Documentation](https://flux.kohl.gg/api/Popper#attach)
]]
function Popper.attach(anchor: GuiBase2d, element: GuiObject, options: AttachOptions?): Attached
	const opts: AttachOptions = options or {}
	const scope, attached = Flux.scope(function(innerScope: Flux.Scope): Attached
		const anchorRect = Flux.signal(EMPTY, sameRect)
		const elementSize = Flux.signal({ width = 0, height = 0 }, sameSize)
		const viewport = Flux.signal(EMPTY, sameRect)
		const laidOut = Flux.signal(game == nil)

		const function updateGeometry()
			const parent = element.Parent
			const origin = if parent and parent:IsA("GuiBase2d") then parent.AbsolutePosition else Vector2.zero
			const rawScale = if parent then Geometry.scaleOf(parent) else 1
			const scale = if rawScale > 0 then rawScale else 1
			const size = element.AbsoluteSize
			anchorRect:set(rectIn(anchor, origin, scale))
			const w = size.X / scale
			const h = size.Y / scale
			const prevSize = elementSize:peek()
			if prevSize.width ~= w or prevSize.height ~= h then
				elementSize:set({ width = w, height = h })
			end
			viewport:set(viewportFor(element, origin, scale))
		end

		local refreshing = false
		const refresh = Flux.bindContext(function()
			if refreshing or (game ~= nil and not element:IsDescendantOf(game)) then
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
		Flux.cleanup(element:GetPropertyChangedSignal("AbsoluteSize"):Connect(refresh))
		Flux.cleanup(element.AncestryChanged:Connect(function()
			watchParent()
			refresh()
		end))
		-- And at once when the screen changes (a resize, an inset, a TV's scale): the signals above land a frame late.
		Geometry.onSync(refresh)
		const keyboard = TouchControls.keyboard()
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

		local destroyed = false
		local anchorClipNode: Flux.Node<boolean>? = nil
		Flux.cleanup(function()
			destroyed = true
			if anchorClipNode ~= nil then
				anchorClipNode:Destroy()
				anchorClipNode = nil
			end
		end)
		const anchorVisible = Flux.computed(function(): boolean
			if destroyed then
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
			Destroy = function(_self: any)
				innerScope:Destroy()
			end,
		})
	end)
	Flux.edit(element) { Flux.clean(scope) }
	return attached
end

return table.freeze(Popper)
