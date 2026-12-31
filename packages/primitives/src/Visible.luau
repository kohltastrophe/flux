--!strict
--!optimize 2
--[[
Event-driven screen visibility queries and reactive nodes for Roblox instances. Checks `GuiObject.Visible` and
`LayerCollector.Enabled` up the ancestry chain (and clipping bounds for `Visible.onScreen`) without frame polling.
Headless environments have no screen, so `now` and `onScreen` return `true` and `new` starts `true`.

```luau
const shown = Visible.new(frame) -- Node<boolean>, owned by the caller's scope
if Visible.now(button) then ... end
if Visible.onScreen(anchor) then ... end
```

[Open Documentation](https://flux.kohl.gg/guide/packages/primitives)
]]

const Flux = require("./Flux")
const Handles = require("./Handles")
const Internal = require("./Internal")

const IS_ROBLOX = game ~= nil
const Vector2 = Flux.Compat.Vector2

const Visible = {}

const function isVisibleLocal(object: Instance, root: Instance?): boolean
	if IS_ROBLOX then
		return Visible.now(object, root)
	end
	local current: Instance? = object
	while current ~= nil and current ~= root do
		const isA = (current :: any).IsA
		if type(isA) == "function" then
			if current:IsA("GuiObject") then
				if not (current :: GuiObject).Visible then
					return false
				end
			elseif current:IsA("LayerCollector") then
				if not (current :: LayerCollector).Enabled then
					return false
				end
			end
		elseif (current :: any).Visible == false then
			return false
		end
		current = (current :: any).Parent
	end
	if root ~= nil then
		return current == root
	end
	return true
end

const function isUnrotated(gui: GuiObject): boolean
	const okRot, rot = Internal.readProp(gui, "Rotation")
	return not okRot or type(rot) ~= "number" or rot == 0
end

const function computeClipBounds(
	object: GuiObject,
	root: Instance?,
	allowEdgeTouch: boolean
): (boolean, number, number, number, number)
	if object == nil or not isVisibleLocal(object, root) then
		return false, 0, 0, 0, 0
	end
	const position: Vector2? = (object :: any).AbsolutePosition
	const size: Vector2? = (object :: any).AbsoluteSize
	if position == nil or size == nil then
		return false, 0, 0, 0, 0
	end
	local left: number, top: number = position.X, position.Y
	local right: number, bottom: number = left + size.X, top + size.Y
	const nonZeroX, nonZeroY = size.X > 0, size.Y > 0
	const function clampRect(minX: number, minY: number, maxX: number, maxY: number): boolean
		left = math.max(left, minX)
		top = math.max(top, minY)
		right = math.min(right, maxX)
		bottom = math.min(bottom, maxY)
		return not (
			right < left
			or bottom < top
			or (not allowEdgeTouch and ((nonZeroX and right <= left) or (nonZeroY and bottom <= top)))
		)
	end
	local anyRotated = not isUnrotated(object)
	local current: Instance? = (object :: any).Parent
	while current ~= nil do
		const isA = (current :: any).IsA
		if type(isA) ~= "function" then
			break
		end
		if current:IsA("LayerCollector") then
			break
		end
		if current:IsA("GuiObject") then
			const gui = current :: GuiObject
			if not isUnrotated(gui) then
				anyRotated = true
			end
			const isScrolling = gui:IsA("ScrollingFrame")
			const isCanvasGroup = gui:IsA("CanvasGroup")
			if isScrolling or isCanvasGroup or (gui.ClipsDescendants and not anyRotated) then
				const window: Vector2 = if isScrolling
					then (gui :: ScrollingFrame).AbsoluteWindowSize
					else gui.AbsoluteSize
				if not (isScrolling and window.X <= 0 and window.Y <= 0) then
					const at: Vector2 = gui.AbsolutePosition
					if not clampRect(at.X, at.Y, at.X + window.X, at.Y + window.Y) then
						return false, 0, 0, 0, 0
					end
				end
			end
		end
		if current == root then
			break
		end
		current = current.Parent
	end
	if
		current ~= nil
		and type((current :: any).IsA) == "function"
		and current:IsA("LayerCollector")
		and (root == nil or current == root)
	then
		const viewSize: Vector2? = (current :: any).AbsoluteSize
		if viewSize ~= nil and viewSize.X > 0 and viewSize.Y > 0 then
			const viewPos: Vector2? = (current :: any).AbsolutePosition
			if viewPos ~= nil then
				-- ScreenGui includes the topbar/safe-inset band above `AbsolutePosition` down to `AbsolutePosition + AbsoluteSize`.
				const isScreenGui = current:IsA("ScreenGui")
				const minX = if isScreenGui then math.min(0, viewPos.X) else viewPos.X
				const minY = if isScreenGui then math.min(0, viewPos.Y) else viewPos.Y
				if not clampRect(minX, minY, viewPos.X + viewSize.X, viewPos.Y + viewSize.Y) then
					return false, 0, 0, 0, 0
				end
			end
		end
	end
	return true, left, top, right, bottom
end

--[[
Returns `true` if `object` is currently visible. With `root`, only ancestors strictly below `root` are checked; without
`root`, `object` must reside in `game` under an enabled `LayerCollector`.

[Open Documentation](https://flux.kohl.gg/api/Visible#now)
]]
function Visible.now(object: Instance, root: Instance?): boolean
	if not IS_ROBLOX then
		return true
	end
	local layered = false
	local current: Instance? = object
	while current ~= nil and current ~= root do
		if current:IsA("GuiObject") then
			if not current.Visible then
				return false
			end
		elseif current:IsA("LayerCollector") then
			if not current.Enabled then
				return false
			end
			layered = true
		end
		current = current.Parent
	end
	if root ~= nil then
		return current == root
	end
	return layered and object:IsDescendantOf(game)
end

--[[
Returns the clamped visible `(min, max)` rectangle of `object` in viewport coordinates across every ancestor
`ScrollingFrame`, `CanvasGroup`, `ClipsDescendants` container, and enclosing `LayerCollector` up to `root`, or `nil`
when `object` is invisible or completely clipped away.

[Open Documentation](https://flux.kohl.gg/api/Visible#cliprect)
]]
function Visible.clipRect(object: GuiObject, root: Instance?): (Vector2?, Vector2?)
	const ok, left, top, right, bottom = computeClipBounds(object, root, false)
	if not ok then
		return nil, nil
	end
	return Vector2.new(left, top), Vector2.new(right, bottom)
end

--[[
Returns `true` if `object` is visible and `point` (in viewport coordinates) lies within `Visible.clipRect(object, root)`.

[Open Documentation](https://flux.kohl.gg/api/Visible#inclip)
]]
function Visible.inClip(object: GuiObject, point: Vector2, root: Instance?): boolean
	const ok, left, top, right, bottom = computeClipBounds(object, root, false)
	if not ok then
		return false
	end
	return point.X >= left and point.X <= right and point.Y >= top and point.Y <= bottom
end

--[[
Returns `true` if `object` is visible (`Visible.now(object, root?)`) and its clipped rectangle intersects every
ancestor `ScrollingFrame`, `CanvasGroup`, and `ClipsDescendants` container up to `root` and its enclosing
`LayerCollector`. Touching an edge counts as visible; reads absolute bounds once without subscribing to changes.

[Open Documentation](https://flux.kohl.gg/api/Visible#onscreen)
]]
function Visible.onScreen(object: Instance, root: Instance?): boolean
	if not IS_ROBLOX then
		return true
	elseif not Visible.now(object, root) then
		return false
	elseif not object:IsA("GuiObject") then
		return true
	end
	const ok = computeClipBounds(object :: GuiObject, root, true)
	return ok
end

const function visible(object: Instance, root: Instance?): Flux.Node<boolean>
	const shown = Flux.signal(Visible.now(object, root))
	if not IS_ROBLOX then
		return shown
	end
	local watched: { [Instance]: RBXScriptConnection } = {}
	const function clear()
		for _, connection in watched do
			connection:Disconnect()
		end
		table.clear(watched)
	end
	const function update()
		shown:set(Visible.now(object, root))
	end
	-- Keep existing ancestor connections intact when only a higher branch shifts.
	const function follow()
		const nextWatched: { [Instance]: RBXScriptConnection } = {}
		local current: Instance? = object
		while current ~= nil and current ~= root do
			const property = if current:IsA("GuiObject")
				then "Visible"
				elseif current:IsA("LayerCollector") then "Enabled"
				else nil
			if property then
				const existing = watched[current]
				if existing ~= nil then
					nextWatched[current] = existing
					watched[current] = nil
				else
					nextWatched[current] = current:GetPropertyChangedSignal(property):Connect(update)
				end
			end
			current = current.Parent
		end
		for _, stale in watched do
			stale:Disconnect()
		end
		table.clear(watched)
		watched = nextWatched
		update()
	end
	const ancestryConn = object.AncestryChanged:Connect(follow)
	local destroyingConn: (() -> ())? = Handles.onDestroying(object, function()
		ancestryConn:Disconnect()
		shown:set(false)
		clear()
	end)
	const function stopAll()
		ancestryConn:Disconnect()
		if destroyingConn ~= nil then
			const stopDestroy = destroyingConn
			destroyingConn = nil
			stopDestroy()
		end
		clear()
	end
	shown:onDestroy(stopAll)
	if Flux.getOwner() then
		Flux.cleanup(stopAll)
	end
	follow()
	return shown
end

--[[
Creates a reactive `Flux.Node<boolean>` tracking whether `object` is visible (`Visible.now(object, root?)`). Subscribes
to ancestor `Visible`, `Enabled`, and `AncestryChanged` signals without frame polling, and cleans up on `Destroying` or
active scope teardown.

[Open Documentation](https://flux.kohl.gg/api/Visible#new)
]]
Visible.new = visible

const connectProp = Internal.tryConnectProp

--[[
Creates a reactive `Flux.Node<boolean>` tracking whether `object` is visible with a non-empty clipped rectangle across
ancestor `ClipsDescendants`, `ScrollingFrame`, `CanvasGroup`, and `LayerCollector` bounds up to `root`. Event-driven
with zero frame polling; cleans up on `Destroying`, node disposal, or active scope teardown.

[Open Documentation](https://flux.kohl.gg/api/Visible#clipped)
]]
function Visible.clipped(object: GuiObject, root: Instance?): Flux.Node<boolean>
	const function read(): boolean
		const ok = computeClipBounds(object, root, false)
		return ok
	end
	const shown = Flux.signal(read())
	const conns: { RBXScriptConnection } = {}
	local stopped = false
	const function clear()
		for _, connection in conns do
			connection:Disconnect()
		end
		table.clear(conns)
	end
	const function update()
		if not stopped then
			shown:set(read())
		end
	end
	local follow: () -> ()
	follow = function()
		clear()
		if stopped then
			return
		end
		connectProp(object, "Visible", update, conns)
		connectProp(object, "AbsolutePosition", update, conns)
		connectProp(object, "AbsoluteSize", update, conns)
		connectProp(object, "Rotation", function()
			if not stopped then
				follow()
			end
		end, conns)
		Internal.watchClipAncestors(object, root, conns, update, function()
			if not stopped then
				follow()
			end
		end, true)
		update()
	end
	local ancestryConn: RBXScriptConnection? = nil
	const ancestrySig = (object :: any).AncestryChanged
	if ancestrySig ~= nil then
		ancestryConn = (ancestrySig:Connect(follow) :: any) :: RBXScriptConnection
	end
	local destroyingConn: (() -> ())? = Handles.onDestroying(object, function()
		stopped = true
		if ancestryConn ~= nil then
			ancestryConn:Disconnect()
			ancestryConn = nil
		end
		clear()
		shown:set(false)
	end)
	const function stopAll()
		if stopped then
			return
		end
		stopped = true
		if ancestryConn ~= nil then
			ancestryConn:Disconnect()
			ancestryConn = nil
		end
		if destroyingConn ~= nil then
			const stopDestroy = destroyingConn
			destroyingConn = nil
			stopDestroy()
		end
		clear()
	end
	shown:onDestroy(stopAll)
	if Flux.getOwner() ~= nil then
		Flux.cleanup(stopAll)
	end
	follow()
	return shown
end

const function noop() end

--[[
Invokes `fn()` once as soon as `object` is visible (`Visible.now(object, root?)`): immediately if already visible, or on
the first visible transition. Returns an idempotent cancel callback (also cleaned up on `Destroying` or active scope
teardown).

[Open Documentation](https://flux.kohl.gg/api/Visible#once)
]]
function Visible.once(object: Instance, fn: () -> (), root: Instance?): () -> ()
	const run = Flux.bindContext(fn)
	if Visible.now(object, root) then
		run()
		return noop
	end
	local done = false
	const node = Flux.withOwner(nil, function(): Flux.Node<boolean>
		return visible(object, root)
	end)
	local unlisten: (() -> ())? = nil
	local destroyingConn: (() -> ())? = nil
	const function cancel()
		if done then
			return
		end
		done = true
		if destroyingConn ~= nil then
			const stopDestroy = destroyingConn
			destroyingConn = nil
			stopDestroy()
		end
		if unlisten ~= nil then
			const stop: () -> () = unlisten
			unlisten = nil
			stop()
		end
		node:Destroy()
	end
	destroyingConn = Handles.onDestroying(object, cancel)
	unlisten = Flux.withOwner(nil, function(): () -> ()
		return Flux.listen(node, function(shown: boolean)
			if shown and not done then
				cancel()
				run()
			end
		end)
	end)
	if Flux.getOwner() ~= nil then
		Flux.cleanup(cancel)
	end
	return cancel
end

return table.freeze(Visible)
