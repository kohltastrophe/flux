--!strict
--!optimize 2
--[[
Pointer drag tracking for floating elements inside a bounded layer, clamping position on screen and detecting edge
snapping. Delegates low-level pointer following to `Pointer`.

```luau
const drag = Drag.new({ size = panelSize, area = hostSize, position = Flux.model(position), snap = 24 })
```

[Open Documentation](https://flux.kohl.gg/guide/packages/primitives)
]]

const Controllable = require("./Controllable")
const Flux = require("./Flux")
const Geometry = require("./Geometry")
const Interact = require("./Interact")
const Pointer = require("./Pointer")
const Testing = require("./Testing")

const Vector2 = Flux.Compat.Vector2

--[[
Screen edge a dragged element can park against (`"left"`, `"right"`, `"top"`, or `"bottom"`).

[Open Documentation](https://flux.kohl.gg/api/Drag#edge)
]]
export type Edge = "left" | "right" | "top" | "bottom"

--[[
Configuration options accepted by `Drag.new`.

[Open Documentation](https://flux.kohl.gg/api/Drag#options)
]]
export type Options = {
	-- Returns the dragged element's current size in parent units.
	size: () -> Vector2,
	-- Returns the bounding host area size in parent units.
	area: () -> Vector2,
	-- Optional host top-left offset in screen coordinates used for edge-snap detection (defaults to `Vector2.zero`).
	origin: (() -> Vector2)?,
	-- Controlled position source or two-way `Flux.model(signal)`.
	position: (Flux.Reactive<Vector2> | Flux.Model<Vector2>)?,
	-- Initial uncontrolled position (defaults to `Vector2.zero`).
	defaultPosition: Vector2?,
	-- Called whenever the clamped position changes.
	onPositionChange: ((position: Vector2) -> ())?,
	-- Distance in pixels from a host edge that triggers snapping, or `false` to disable (defaults to `24`).
	snap: (number | false)?,
	-- Reactive inset margin in pixels kept from host edges (defaults to `0`).
	margin: Flux.Reactive<number>?,
	-- When `true`, drops `margin` during drags and parks snapped edges flush against the host boundary.
	flush: boolean?,
	-- Reactive flag that blocks drags and `setPosition` updates while `true`.
	disabled: Flux.Reactive<boolean>?,
	-- Called when a pointer drag begins.
	onDragStart: (() -> ())?,
	-- Called when a drag ends with the final clamped position and snapped edge, if any.
	onDragEnd: ((position: Vector2, edge: Edge?) -> ())?,
}

--[[
Drag controller handle returned by `Drag.new`.

[Open Documentation](https://flux.kohl.gg/api/Drag#drag-1)
]]
export type Drag = {
	--[[
	Reactive boolean node that is `true` while a pointer drag is in progress.

	[Open Documentation](https://flux.kohl.gg/api/Drag#drag-1)
	]]
	read dragging: Flux.Node<boolean>,
	--[[
	Reactive node holding the clamped element position in layer coordinates.

	[Open Documentation](https://flux.kohl.gg/api/Drag#drag-1)
	]]
	read position: Flux.Node<Vector2>,
	--[[
	Moves the element to `position`, clamping to `area` and updating parked `edge` state.

	[Open Documentation](https://flux.kohl.gg/api/Drag#drag-1)
	]]
	read setPosition: (position: Vector2) -> (),
	--[[
	Reactive node holding the edge the element is currently parked against, or `nil`.

	[Open Documentation](https://flux.kohl.gg/api/Drag#drag-1)
	]]
	read edge: Flux.Node<Edge?>,
	--[[
	Reactive node holding the candidate snap edge beneath the pointer during an active drag, or `nil`.

	[Open Documentation](https://flux.kohl.gg/api/Drag#drag-1)
	]]
	read snapCandidate: Flux.Node<Edge?>,
	--[[
	Binds pointer drag start listeners onto `target` and returns a `detach` callback.

	[Open Documentation](https://flux.kohl.gg/api/Drag#drag-1)
	]]
	read attach: (target: GuiObject) -> () -> (),
	--[[
	Disconnects all attached drag handles and destroys the drag controller's reactive nodes.

	[Open Documentation](https://flux.kohl.gg/api/Drag#drag-1)
	]]
	read Destroy: (self: unknown) -> (),
}

const SNAP = 24

const gestures: { [Drag]: (from: Vector2, to: Vector2, release: boolean?) -> () } = setmetatable({}, { __mode = "k" }) :: any
const activeDestroys: { [() -> ()]: true } = {}

const Drag = {}

const function clamp(position: Vector2, size: Vector2, area: Vector2, margin: number): Vector2
	const maxX = math.max(margin, area.X - size.X - margin)
	const maxY = math.max(margin, area.Y - size.Y - margin)
	return Vector2.new(
		math.round(math.clamp(position.X, margin, maxX)),
		math.round(math.clamp(position.Y, margin, maxY))
	)
end

const EDGES: { Edge } = { "left", "right", "top", "bottom" }

const function edgeOf(position: Vector2, size: Vector2, area: Vector2, distance: number): Edge?
	local best: Edge? = nil
	local nearest = distance
	for index, edge in EDGES do
		const gap = if index == 1
			then position.X
			elseif index == 2 then area.X - position.X - size.X
			elseif index == 3 then position.Y
			else area.Y - position.Y - size.Y
		if gap <= distance and (best == nil or gap < nearest) then
			best, nearest = edge, gap
		end
	end
	return best
end

--[[
Creates a bounded `Drag` controller from `options`, attaching automatic cleanup when created inside a scope.

[Open Documentation](https://flux.kohl.gg/api/Drag#new)
]]
function Drag.new(options: Options): Drag
	const snapping = if options.snap == false then nil else (options.snap or SNAP)
	const onPositionChange = if options.onPositionChange then Flux.bindContext(options.onPositionChange) else nil
	const onDragStart = if options.onDragStart then Flux.bindContext(options.onDragStart) else nil
	const onDragEnd = if options.onDragEnd then Flux.bindContext(options.onDragEnd) else nil
	const isModel = Flux.modelNode(options.position) ~= nil
	const control = if isModel
		then Controllable.value<<Vector2>>({
			value = options.position,
			defaultValue = options.defaultPosition,
			onValueChange = onPositionChange,
		}, Vector2.new(0, 0))
		else Flux.withOwner(nil, function(): Controllable.Controllable<Vector2>
			return Controllable.value<<Vector2>>({
				value = options.position,
				defaultValue = options.defaultPosition,
				onValueChange = onPositionChange,
			}, Vector2.new(0, 0))
		end)
	const position = control.value
	const dragging = Flux.signal(false)
	const edge = Flux.signal(nil :: Edge?)
	const snapCandidate = Flux.signal(nil :: Edge?)
	local destroyed = false

	const function current(): Vector2
		return position:peek()
	end

	const function settle(
		value: Vector2,
		size: Vector2,
		area: Vector2,
		held: boolean,
		candidate: Edge?,
		commit: boolean?
	): (Vector2, Edge?)
		const currentMargin = Flux.read(options.margin) or 0
		local clamped = clamp(value, size, area, if options.flush and held then 0 else currentMargin)
		const parked = if commit then candidate else if snapping then edgeOf(clamped, size, area, snapping) else nil
		if options.flush and parked ~= nil and not held then
			if parked == "left" then
				clamped = Vector2.new(0, clamped.Y)
			elseif parked == "right" then
				clamped = Vector2.new(math.max(0, math.round(area.X - size.X)), clamped.Y)
			elseif parked == "top" then
				clamped = Vector2.new(clamped.X, 0)
			else
				clamped = Vector2.new(clamped.X, math.max(0, math.round(area.Y - size.Y)))
			end
		end
		return clamped, parked
	end

	const function place(value: Vector2, size: Vector2, candidate: Edge?, commit: boolean?)
		if destroyed then
			return
		end
		const settled, parked = settle(value, size, options.area(), dragging:peek(), candidate, commit)
		control.set(settled)
		if snapping and not dragging:peek() then
			edge:set(parked)
		end
	end

	const function setPosition(value: Vector2)
		if destroyed or Flux.read(options.disabled) == true then
			return
		end
		place(value, options.size())
	end

	local startPointer = Vector2.new(0, 0)
	local startPosition = Vector2.new(0, 0)
	local startSize = Vector2.new(0, 0)
	local pointerScale = 1

	const function candidateAt(pointer: Vector2)
		const origin = if options.origin then options.origin() else Vector2.zero
		const localPointer = Vector2.new((pointer.X - origin.X) / pointerScale, (pointer.Y - origin.Y) / pointerScale)
		snapCandidate:set(if snapping then edgeOf(localPointer, Vector2.zero, options.area(), snapping) else nil)
	end

	const function begin(pointer: Vector2, scale: number?): boolean
		if destroyed or Flux.read(options.disabled) == true then
			return false
		end
		startPointer = pointer
		startPosition = current()
		startSize = options.size()
		pointerScale = if scale and scale > 0 then scale else 1
		dragging:set(true)
		candidateAt(pointer)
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
		candidateAt(pointer)
		place(
			Vector2.new(
				startPosition.X + (pointer.X - startPointer.X) / pointerScale,
				startPosition.Y + (pointer.Y - startPointer.Y) / pointerScale
			),
			startSize
		)
	end

	const function finish()
		if destroyed or not dragging:peek() then
			return
		end
		const candidate = snapCandidate:peek()
		edge:set(candidate)
		dragging:set(false)
		place(position:peek(), options.size(), candidate, true)
		snapCandidate:set(nil)
		if not destroyed and onDragEnd then
			onDragEnd(position:peek(), edge:peek())
		end
	end

	const connections: { RBXScriptConnection } = {}
	local stopFollow: (() -> ())? = nil

	const detaches: { [() -> ()]: true } = {}

	const function attach(target: GuiObject): () -> ()
		local detached = false
		local began: RBXScriptConnection? = nil
		local targetDestroying: any = nil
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
			if targetDestroying ~= nil then
				targetDestroying:Disconnect()
				targetDestroying = nil
			end
		end
		if destroyed then
			return detach
		end
		began = target.InputBegan:Connect(function(input: InputObject)
			if
				not detached
				and not destroyed
				and stopFollow == nil
				and Pointer.isPrimary(input)
				and not Interact.covered(input.Position.X, input.Position.Y, target, input)
				and begin(Vector2.new(input.Position.X, input.Position.Y), Geometry.scaleOf(target))
			then
				if detached or destroyed or stopFollow ~= nil then
					if not destroyed and stopFollow == nil and dragging:peek() then
						finish()
					end
					return
				end
				local stop: (() -> ())? = nil
				stop = Pointer.follow(input, moveTo, function()
					if stopFollow == stop then
						stopFollow = nil
					end
					if activeTargetFollow == stop then
						activeTargetFollow = nil
					end
					finish()
				end, { target = target })
				stopFollow = stop
				activeTargetFollow = stop
			end
		end)
		table.insert(connections, began :: RBXScriptConnection)
		const destroySig = (target :: any).Destroying
		if destroySig ~= nil then
			const onceFn = destroySig.Once
			targetDestroying = if type(onceFn) == "function"
				then (onceFn :: (any, () -> ()) -> any)(destroySig, detach)
				else destroySig:Connect(detach)
		end
		detaches[detach] = true
		if Flux.getOwner() ~= nil then
			Flux.cleanup(detach)
		end
		return detach
	end

	local resizeWatch: Flux.Node<nil>? = nil
	const function destroy(_self: any?)
		if destroyed then
			return
		end
		destroyed = true
		activeDestroys[destroy] = nil
		for detach in table.clone(detaches) do
			detach()
		end
		table.clear(detaches)
		for _, connection in connections do
			connection:Disconnect()
		end
		table.clear(connections)
		const stop = stopFollow
		if stop then
			stopFollow = nil
			stop()
		end
		if resizeWatch then
			resizeWatch:Destroy()
			resizeWatch = nil
		end
		dragging:set(false)
		snapCandidate:set(nil)
		dragging:Destroy()
		edge:Destroy()
		snapCandidate:Destroy()
		if not isModel then
			position:Destroy()
		end
	end
	if Testing.isTracking() then
		activeDestroys[destroy] = true
	end
	if Flux.getOwner() then
		Flux.cleanup(destroy)
	end

	const function gesture(from: Vector2, to: Vector2, release: boolean?)
		if not begin(from) then
			return
		end
		moveTo(to)
		if release ~= false then
			finish()
		end
	end

	resizeWatch = Flux.effect(function()
		const area = options.area()
		if dragging:peek() or area.X <= 0 or area.Y <= 0 then
			return
		end
		const size = options.size()
		const parkedEdge = edge:get()
		Flux.read(options.margin)
		Flux.untrack(function()
			local at = current()
			const held = edge:peek()
			if options.flush and held == "right" then
				at = Vector2.new(area.X, at.Y)
			elseif options.flush and held == "bottom" then
				at = Vector2.new(at.X, area.Y)
			end
			const settled, parked = settle(at, size, area, false, parkedEdge, parkedEdge ~= nil)
			if settled ~= current() then
				control.set(settled)
			end
			if snapping then
				edge:set(parked)
			end
		end)
	end)

	const handle: Drag = table.freeze({
		dragging = dragging :: Flux.Node<boolean>,
		position = position,
		setPosition = setPosition,
		edge = edge :: Flux.Node<Edge?>,
		snapCandidate = snapCandidate :: Flux.Node<Edge?>,
		attach = attach,
		Destroy = destroy,
	})
	gestures[handle] = gesture
	return handle
end

const function reset()
	for destroy in table.clone(activeDestroys) do
		destroy()
	end
	table.clear(activeDestroys)
end

Testing.register("Drag", {
	reset = reset,
	tracked = function(): number
		local n = 0
		for _ in activeDestroys do
			n += 1
		end
		return n
	end,
	gesture = function(drag: Drag, from: Vector2, to: Vector2, release: boolean?)
		gestures[drag](from, to, release)
	end,
})

return table.freeze(Drag)
