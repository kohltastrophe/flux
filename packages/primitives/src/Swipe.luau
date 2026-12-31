--!strict
--!optimize 2
--[[
Directional swipe recognizer for `GuiObject` targets combining Roblox's `TouchSwipe` event with `Pointer` drag tracking
and optional live drag/release callbacks.

```luau
const swipe = Swipe.new(panel, {
	axis = "x",
	onSwipe = function(direction) turnPage(direction) end,
})
```

[Open Documentation](https://flux.kohl.gg/guide/packages/primitives)
]]

const Flux = require("./Flux")
const Geometry = require("./Geometry")
const Handles = require("./Handles")
const Input = require("./Input")
const Interact = require("./Interact")
const InteractHit = require("./InteractHit")
const PluginHost = require("./PluginHost")
const Pointer = require("./Pointer")
const Testing = require("./Testing")
const Visible = require("./Visible")

const Enum = Flux.Compat.Enum
const Vector2 = Flux.Compat.Vector2

--[[
Recognized cardinal swipe direction passed to `options.onSwipe`.

[Open Documentation](https://flux.kohl.gg/api/Swipe#direction)
]]
export type Direction = "left" | "right" | "up" | "down"

--[[
Axis constraint for swipe and pointer tracking (`"x"`, `"y"`, or `"both"`).

[Open Documentation](https://flux.kohl.gg/api/Swipe#axis)
]]
export type Axis = "x" | "y" | "both"

--[[
Configuration for `Swipe.new`.

[Open Documentation](https://flux.kohl.gg/api/Swipe#options)
]]
export type Options = {
	-- Callback invoked when a swipe completes along an allowed axis.
	onSwipe: (direction: Direction) -> (),
	-- Live pointer drag offset (`(newPos - startPos) / scale`) in unscaled pixels emitted while tracking.
	onDrag: ((delta: Vector2) -> ())?,
	-- Called on release with `(velocity, delta, swiped)` in unscaled pixels (or zero vectors when canceled/disabled).
	-- Return `true` to suppress threshold-based `onSwipe`. `swiped` is `true` if `TouchSwipe` already triggered `onSwipe`.
	onRelease: (
		((velocity: Vector2, delta: Vector2, swiped: boolean) -> boolean?)
		| ((velocity: Vector2, delta: Vector2, swiped: boolean) -> ())
	)?,
	-- Axis constraint (`"x"` by default).
	axis: Axis?,
	-- Blocks new gestures, `onDrag`, and `onSwipe` while `true`. A gesture held at release then counts as canceled.
	disabled: Flux.Reactive<boolean>?,
	-- Minimum pointer travel in unscaled pixels required to commit a swipe (`30` by default).
	minDistance: number?,
	-- Maximum gesture duration in seconds allowed to trigger a threshold swipe (`0.6` by default).
	maxDuration: number?,
	-- Minimum cooldown in seconds between `onSwipe` triggers (`0.25` by default).
	debounce: number?,
	-- Allow left mouse button drags in addition to touch input (`true` by default; pass `false` for touch-only).
	allowMouse: Flux.Reactive<boolean>?,
	-- Predicate returning `false` to ignore an input before tracking starts.
	filter: ((input: InputObject, target: GuiObject) -> boolean)?,
}

--[[
Handle returned by `Swipe.new` and looked up via `Swipe.of`.

[Open Documentation](https://flux.kohl.gg/api/Swipe#swipe-1)
]]
export type Swipe = {
	--[[
	Options table originally passed to `Swipe.new`.

	[Open Documentation](https://flux.kohl.gg/api/Swipe#swipe-1)
	]]
	read options: Options,
	--[[
	Disconnects input tracking and removes the handle from `Swipe.of`.

	[Open Documentation](https://flux.kohl.gg/api/Swipe#swipe-1)
	]]
	read Destroy: (self: unknown) -> (),
}

--- @ignore
type Seams = {
	swipe: (direction: Direction) -> (),
	drag: (delta: Vector2) -> (),
	release: (velocity: Vector2, delta: Vector2, swiped: boolean?) -> (),
}
const seams: { [Swipe]: Seams } = setmetatable({}, { __mode = "k" }) :: any

const MIN_DISTANCE = 30
const MAX_DURATION = 0.6
const DEBOUNCE_INTERVAL = 0.25
const MIN_MOVE_DT = 1 / 240

const IS_ROBLOX = game ~= nil

const registry = Handles.new() :: Handles.Handles<GuiObject, Swipe>
const activeDestroys = Testing.tracker()

const pluginGuiOf = PluginHost.of

--- @ignore
type StartEntry = {
	object: GuiObject,
	callback: (InputObject, boolean?) -> (),
}
const starts: { [GuiObject]: (InputObject, boolean?) -> () } = {}
local startsSnapshot: { StartEntry }? = nil
local inputStop: (() -> ())? = nil

const function register(target: GuiObject, begin: (InputObject, boolean?) -> ())
	starts[target] = begin
	startsSnapshot = nil
	if inputStop ~= nil then
		return
	end
	inputStop = Flux.withOwner(nil, function(): () -> ()
		return Input.onInputBegan(function(input: InputObject, _processed: boolean, source: PluginGui?)
			if not Pointer.isPrimary(input) then
				return
			end
			local list = startsSnapshot
			if list == nil then
				const built: { StartEntry } = {}
				for object, callback in starts do
					table.insert(built, { object = object, callback = callback })
				end
				list = built
				startsSnapshot = built
			end
			const pos = input.Position
			const px, py = pos.X, pos.Y
			const point = Vector2.new(px, py)
			for _, entry in list :: { StartEntry } do
				const object = entry.object
				if
					starts[object] == entry.callback
					and InteractHit.pointIn(px, py, object)
					and pluginGuiOf(object) == source
					and Interact.isViewport2D(object)
					and Visible.inClip(object, point)
					and InteractHit.isInteractable(object)
				then
					entry.callback(input, true)
				end
			end
		end)
	end)
end

const function unregister(target: GuiObject)
	if starts[target] ~= nil then
		starts[target] = nil
		startsSnapshot = nil
	end
	if next(starts) == nil then
		startsSnapshot = nil
		InteractHit.clearMemo()
		if inputStop ~= nil then
			const stop = inputStop
			inputStop = nil
			stop()
		end
	end
end

const Swipe = {}

--[[
Returns the active `Swipe` handle attached to `target`, or `nil` if none is attached.

[Open Documentation](https://flux.kohl.gg/api/Swipe#of)
]]
function Swipe.of(target: GuiObject): Swipe?
	return if target ~= nil and (target :: any).Destroying ~= nil then registry[target] else nil
end

const function dirFromEnum(item: any): Direction?
	if item == Enum.SwipeDirection.Left then
		return "left"
	elseif item == Enum.SwipeDirection.Right then
		return "right"
	elseif item == Enum.SwipeDirection.Up then
		return "up"
	elseif item == Enum.SwipeDirection.Down then
		return "down"
	end
	return nil
end

const function matchesAxis(dir: Direction, axis: Axis): boolean
	if axis == "x" then
		return dir == "left" or dir == "right"
	elseif axis == "y" then
		return dir == "up" or dir == "down"
	end
	return true
end

const function descendantClaims(target: GuiObject, input: InputObject, axis: Axis): boolean
	const root = InteractHit.hitRoot(target)
	if root == nil then
		return false
	end
	const pos = input.Position
	const list = InteractHit.hits(root, pos.X, pos.Y, input)
	if list == nil then
		return false
	end
	for _, gui in list do
		if gui == target then
			return false
		end
		if not gui:IsA("GuiObject") or not gui:IsDescendantOf(target) then
			continue
		end
		if not InteractHit.isInteractable(gui) then
			continue
		end
		if not gui:IsA("ScrollingFrame") and (gui.Active == true or InteractHit.hasActiveInputSink(gui)) then
			return true
		end
		const recognizer = registry[gui]
		if recognizer ~= nil and Flux.read(recognizer.options.disabled) ~= true then
			const other: Axis = recognizer.options.axis or "x"
			if axis == "both" or other == "both" or axis == other then
				return true
			end
		end
		if gui:IsA("ScrollingFrame") and gui.ScrollingEnabled then
			const dir = gui.ScrollingDirection
			if
				(axis == "x" and (dir == Enum.ScrollingDirection.X or dir == Enum.ScrollingDirection.XY))
				or (axis == "y" and (dir == Enum.ScrollingDirection.Y or dir == Enum.ScrollingDirection.XY))
				or axis == "both"
			then
				return true
			end
		end
	end
	return false
end

--[[
Attaches a directional swipe recognizer to `target`, replacing any prior `Swipe` on the same target. Cleans up on
`target.Destroying` or active Flux scope teardown.

[Open Documentation](https://flux.kohl.gg/api/Swipe#new)
]]
function Swipe.new(target: GuiObject, options: Options): Swipe
	const canStore = target ~= nil and (target :: any).Destroying ~= nil
	const existing = if canStore then registry[target] else nil
	if existing ~= nil then
		existing:Destroy()
	end

	const axis: Axis = options.axis or "x"
	const minDistance = options.minDistance or MIN_DISTANCE
	const maxDuration = options.maxDuration or MAX_DURATION
	const debounceInterval = options.debounce or DEBOUNCE_INTERVAL
	const onSwipe = Flux.bindContext(options.onSwipe)
	const onDrag = if options.onDrag then Flux.bindContext(options.onDrag) else nil
	const onRelease = if options.onRelease then Flux.bindContext(options.onRelease) else nil
	const filter = if options.filter then Flux.bindContext(options.filter) else nil
	const judgeSlot = Flux.withOwner(nil, Flux.Clock.slot)

	local destroyed = false
	local lastTrigger = -math.huge
	const connections: { RBXScriptConnection } = {}
	local stopPlugin: () -> () = function() end

	--- @ignore
	type InputTracker = {
		startPos: Vector2,
		lastPos: Vector2,
		startTime: number,
		scale: number,
		swiped: boolean,
		conns: { RBXScriptConnection },
		stop: (() -> ())?,
	}
	local judged: InputObject? = nil
	const clearJudged = function()
		judged = nil
	end
	const trackingInputs: { [InputObject]: InputTracker } = {}

	const function canTrigger(dir: Direction): boolean
		if destroyed or Flux.read(options.disabled) == true then
			return false
		end
		if not matchesAxis(dir, axis) then
			return false
		end
		return Flux.Clock.now() - lastTrigger >= debounceInterval
	end

	const function trigger(dir: Direction): boolean
		if not canTrigger(dir) then
			return false
		end
		lastTrigger = Flux.Clock.now()
		onSwipe(dir)
		return true
	end

	local handle: Swipe

	local stopDestroying: (() -> ())? = nil
	const function destroy(_self: any?)
		if destroyed then
			return
		end
		destroyed = true
		activeDestroys.untrack(destroy)
		judgeSlot:cancel()
		judged = nil
		unregister(target)
		stopPlugin()
		if stopDestroying ~= nil then
			const stop: () -> () = stopDestroying
			stopDestroying = nil
			stop()
		end
		for _, tracker in trackingInputs do
			if tracker.stop then
				tracker.stop()
			end
		end
		for _, conn in connections do
			conn:Disconnect()
		end
		table.clear(connections)
		table.clear(trackingInputs)
		if canStore and registry[target] == handle then
			registry[target] = nil
		end
	end
	activeDestroys.track(destroy)

	if canStore then
		stopDestroying = Handles.onDestroying(target, destroy)
	end

	if target and (typeof(target) == "Instance" or typeof(target) == "table") and (target :: any).TouchSwipe ~= nil then
		const conn = InteractHit.tryConnect(target, "TouchSwipe", function(swipeDirection: any, touches: number)
			if touches > 1 or next(trackingInputs) == nil then
				return
			end
			const dir = dirFromEnum(swipeDirection)
			if dir == nil or not canTrigger(dir) then
				return
			end
			local shouldTrigger = false
			for _, tracker in trackingInputs do
				if not tracker.swiped then
					tracker.swiped = true
					shouldTrigger = true
				end
			end
			if shouldTrigger then
				trigger(dir)
			end
		end)
		if conn ~= nil then
			table.insert(connections, conn)
		end
	end

	const function trackInput(input: InputObject, prechecked: boolean?)
		if destroyed or Flux.read(options.disabled) == true then
			return
		end
		if next(trackingInputs) ~= nil then
			return
		end
		const kind = input.UserInputType
		const isTouch = kind == Enum.UserInputType.Touch
		const mouseAllowed = if options.allowMouse ~= nil then Flux.read(options.allowMouse) ~= false else true
		const isMouse = mouseAllowed and (kind == Enum.UserInputType.MouseButton1)
		if not isTouch and not isMouse then
			return
		end
		-- Roblox reports one press through both the target and the shared listener, so a rejected one would be judged twice.
		if input == judged then
			return
		end
		judged = input
		judgeSlot:defer(clearJudged)
		const startPos = Vector2.new(input.Position.X, input.Position.Y)
		if IS_ROBLOX and typeof(target) == "Instance" then
			if not prechecked then
				if
					not Interact.isViewport2D(target)
					or not Visible.inClip(target, startPos)
					or not InteractHit.isInteractable(target)
				then
					return
				end
			end
			if Interact.covered(startPos.X, startPos.Y, target, input) or descendantClaims(target, input, axis) then
				return
			end
		end
		if filter and not filter(input, target) then
			return
		end

		const rawScale = if target ~= nil then Geometry.scaleOf(target) else 1
		const scale = if rawScale > 0 then rawScale else 1
		const startTime = Flux.Clock.now()
		local lastMovePos = startPos
		local lastMoveTime = startTime
		local velocity = Vector2.zero
		const tracker: InputTracker = {
			startPos = startPos,
			lastPos = startPos,
			startTime = startTime,
			scale = scale,
			swiped = false,
			conns = {},
		}
		trackingInputs[input] = tracker

		const function finish(canceled: boolean)
			if trackingInputs[input] ~= tracker then
				return
			end
			trackingInputs[input] = nil
			if tracker.stop then
				tracker.stop()
				tracker.stop = nil
			end
			for _, conn in tracker.conns do
				conn:Disconnect()
				const idx = table.find(connections, conn)
				if idx then
					table.remove(connections, idx)
				end
			end
			table.clear(tracker.conns)
			if destroyed then
				return
			end
			const currentPos = Vector2.new(input.Position.X, input.Position.Y)
			const endPos = if tracker.lastPos ~= tracker.startPos then tracker.lastPos else currentPos
			const delta = (endPos - startPos) / tracker.scale

			if canceled or Flux.read(options.disabled) == true then
				if onRelease then
					onRelease(Vector2.zero, Vector2.zero, tracker.swiped)
				end
				return
			end

			const timeSinceLastMove = Flux.Clock.now() - lastMoveTime
			const releaseVelocity = if timeSinceLastMove > 0.08 then Vector2.zero else velocity
			const dt = Flux.Clock.now() - startTime
			local detected: Direction? = nil
			if not tracker.swiped and dt <= maxDuration then
				const dx = delta.X
				const dy = delta.Y
				const absX = math.abs(dx)
				const absY = math.abs(dy)

				if axis ~= "y" and absX >= minDistance and absX >= absY * 1.25 then
					detected = if dx < 0 then "left" :: Direction else "right" :: Direction
				elseif axis ~= "x" and absY >= minDistance and absY >= absX * 1.25 then
					detected = if dy < 0 then "up" :: Direction else "down" :: Direction
				end
			end

			const recognized = tracker.swiped or detected ~= nil
			if onRelease then
				const handled = onRelease(releaseVelocity, delta, recognized)
				if handled == true then
					tracker.swiped = true
					return
				end
			end

			const direction = detected
			if not tracker.swiped and direction ~= nil then
				tracker.swiped = true
				trigger(direction)
			end
		end

		const function onMove(changed: InputObject)
			if changed == input or (isMouse and changed.UserInputType == Enum.UserInputType.MouseMovement) then
				const now = Flux.Clock.now()
				const dt = math.max(now - lastMoveTime, MIN_MOVE_DT)
				const newPos = Vector2.new(changed.Position.X, changed.Position.Y)
				velocity = ((newPos - lastMovePos) / tracker.scale) / dt
				lastMovePos = newPos
				lastMoveTime = now
				tracker.lastPos = newPos
				if onDrag and not tracker.swiped and Flux.read(options.disabled) ~= true then
					onDrag((newPos - startPos) / tracker.scale)
				end
			end
		end

		if IS_ROBLOX and typeof(target) == "Instance" then
			tracker.stop = Pointer.follow(input, function(_pos: Vector2, changed: InputObject)
				onMove(changed)
			end, finish, { target = target, axis = if axis == "both" then nil else axis })
		else
			const moved = (target :: any).InputChanged:Connect(onMove)
			const ended = input:GetPropertyChangedSignal("UserInputState"):Connect(function()
				const state = input.UserInputState
				if state == Enum.UserInputState.End or state == Enum.UserInputState.Cancel then
					finish(state == Enum.UserInputState.Cancel)
				end
			end)
			table.insert(tracker.conns, moved)
			table.insert(tracker.conns, ended)
			table.insert(connections, moved)
			table.insert(connections, ended)
		end
	end

	const targetAny = target :: any
	if target and (typeof(target) == "Instance" or typeof(target) == "table") and targetAny.InputBegan ~= nil then
		const conn = InteractHit.tryConnect(targetAny, "InputBegan", function(input: InputObject)
			trackInput(input, false)
		end)
		if conn ~= nil then
			table.insert(connections, conn)
		end
	end

	if IS_ROBLOX and typeof(target) == "Instance" then
		stopPlugin = PluginHost.watchAncestry(target)
		register(target, trackInput)
	end

	handle = table.freeze({
		options = options,
		Destroy = destroy,
	})
	seams[handle] = {
		swipe = function(dir: Direction)
			trigger(dir)
		end,
		drag = function(delta: Vector2)
			if onDrag and Flux.read(options.disabled) ~= true then
				onDrag(delta)
			end
		end,
		release = function(velocity: Vector2, delta: Vector2, swiped: boolean?)
			if onRelease and Flux.read(options.disabled) ~= true then
				onRelease(velocity, delta, swiped == true)
			end
		end,
	}

	if canStore then
		registry[target] = handle
	end
	if Flux.getOwner() then
		Flux.cleanup(destroy)
	end

	return handle
end

const function reset()
	activeDestroys.reset()
	table.clear(starts)
	startsSnapshot = nil
	if inputStop ~= nil then
		const stop = inputStop
		inputStop = nil
		stop()
	end
	InteractHit.clearMemo()
	Handles.clear(registry)
end

Testing.register("Swipe", {
	reset = reset,
	tracked = activeDestroys.count,
	descendantClaims = descendantClaims,
	swipe = function(handle: Swipe, direction: Direction)
		seams[handle].swipe(direction)
	end,
	drag = function(handle: Swipe, delta: Vector2)
		seams[handle].drag(delta)
	end,
	release = function(handle: Swipe, velocity: Vector2, delta: Vector2, swiped: boolean?)
		seams[handle].release(velocity, delta, swiped)
	end,
})

return table.freeze(Swipe)
