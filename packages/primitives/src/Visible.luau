--!strict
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
			if gui.ClipsDescendants or gui:IsA("ScrollingFrame") or gui:IsA("CanvasGroup") then
				const isScrolling = gui:IsA("ScrollingFrame")
				const window: Vector2 = if isScrolling
					then (gui :: ScrollingFrame).AbsoluteWindowSize
					else gui.AbsoluteSize
				if not (isScrolling and window.X <= 0 and window.Y <= 0) then
					const at: Vector2 = gui.AbsolutePosition
					left = math.max(left, at.X)
					top = math.max(top, at.Y)
					right = math.min(right, at.X + window.X)
					bottom = math.min(bottom, at.Y + window.Y)
					if
						right < left
						or bottom < top
						or (not allowEdgeTouch and ((nonZeroX and right <= left) or (nonZeroY and bottom <= top)))
					then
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
				left = math.max(left, viewPos.X)
				top = math.max(top, viewPos.Y)
				right = math.min(right, viewPos.X + viewSize.X)
				bottom = math.min(bottom, viewPos.Y + viewSize.Y)
				if
					right < left
					or bottom < top
					or (not allowEdgeTouch and ((nonZeroX and right <= left) or (nonZeroY and bottom <= top)))
				then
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

const function connectDestroy(object: Instance, onDestroy: () -> ()): any?
	const destroySig = (object :: any).Destroying
	if destroySig == nil then
		return nil
	end
	const onceFn = destroySig.Once
	return if type(onceFn) == "function"
		then (onceFn :: (any, () -> ()) -> any)(destroySig, onDestroy)
		else destroySig:Connect(onDestroy)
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
	local destroyingConn: any = connectDestroy(object, function()
		ancestryConn:Disconnect()
		shown:set(false)
		clear()
	end)
	const function stopAll()
		ancestryConn:Disconnect()
		if destroyingConn ~= nil then
			destroyingConn:Disconnect()
			destroyingConn = nil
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

const function connectProp(instance: Instance, property: string, fn: () -> (), list: { RBXScriptConnection })
	const getter = (instance :: any).GetPropertyChangedSignal
	if type(getter) ~= "function" then
		return
	end
	const ok, sig = pcall(getter, instance, property)
	if ok and sig ~= nil then
		table.insert(list, sig:Connect(fn))
	end
end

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
		local current: Instance? = (object :: any).Parent
		while current ~= nil do
			const isA = (current :: any).IsA
			if type(isA) ~= "function" then
				break
			end
			if current:IsA("LayerCollector") then
				if root == nil or current == root then
					connectProp(current, "Enabled", update, conns)
					connectProp(current, "AbsolutePosition", update, conns)
					connectProp(current, "AbsoluteSize", update, conns)
				end
				break
			end
			if current:IsA("GuiObject") then
				const gui = current :: GuiObject
				connectProp(gui, "Visible", update, conns)
				connectProp(gui, "ClipsDescendants", function()
					if not stopped then
						follow()
					end
				end, conns)
				if gui:IsA("ScrollingFrame") then
					connectProp(gui, "AbsolutePosition", update, conns)
					connectProp(gui, "AbsoluteWindowSize", update, conns)
					connectProp(gui, "CanvasPosition", update, conns)
				elseif gui.ClipsDescendants or gui:IsA("CanvasGroup") then
					connectProp(gui, "AbsolutePosition", update, conns)
					connectProp(gui, "AbsoluteSize", update, conns)
				end
			end
			if current == root then
				break
			end
			current = current.Parent
		end
		update()
	end
	local ancestryConn: RBXScriptConnection? = nil
	const ancestrySig = (object :: any).AncestryChanged
	if ancestrySig ~= nil then
		ancestryConn = (ancestrySig:Connect(follow) :: any) :: RBXScriptConnection
	end
	local destroyingConn: any = connectDestroy(object, function()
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
			destroyingConn:Disconnect()
			destroyingConn = nil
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
	local destroyingConn: any = nil
	const function cancel()
		if done then
			return
		end
		done = true
		if destroyingConn ~= nil then
			destroyingConn:Disconnect()
			destroyingConn = nil
		end
		if unlisten ~= nil then
			const stop: () -> () = unlisten
			unlisten = nil
			stop()
		end
		node:Destroy()
	end
	destroyingConn = connectDestroy(object, cancel)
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
