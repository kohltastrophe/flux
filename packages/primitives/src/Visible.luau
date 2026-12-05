--!strict
--[[
Event-driven screen visibility queries and reactive nodes for Roblox instances. Checks `GuiObject.Visible` and
`LayerCollector.Enabled` up the ancestry chain (and clipping bounds for `Visible.onScreen`) without frame polling.
Headless environments have no screen, so `now` and `onScreen` return `true` and `new` starts `true`.

```luau
local shown = Visible.new(frame) -- Node<boolean>, owned by the caller's scope
if Visible.now(button) then ... end
if Visible.onScreen(anchor) then ... end
```

[Open Documentation](https://flux.kohl.gg/guide/packages/primitives)
]]

const Flux = require("./Flux")

const IS_ROBLOX = game ~= nil

const Visible = {}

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
Returns `true` if `object` is visible (`Visible.now(object, root?)`) and its clipped rectangle intersects every
ancestor `ScrollingFrame`, `CanvasGroup`, and `ClipsDescendants` container up to `root`. Touching an edge counts as
visible; reads absolute bounds once without subscribing to changes.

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
	const position, size = object.AbsolutePosition, object.AbsoluteSize
	local left: number, top: number = position.X, position.Y
	local right: number, bottom: number = left + size.X, top + size.Y
	local current = object.Parent
	while current ~= nil and not current:IsA("LayerCollector") do
		if
			current:IsA("GuiObject")
			and (current.ClipsDescendants or current:IsA("ScrollingFrame") or current:IsA("CanvasGroup"))
		then
			const isScrolling = current:IsA("ScrollingFrame")
			const window: Vector2 = if isScrolling
				then (current :: ScrollingFrame).AbsoluteWindowSize
				else current.AbsoluteSize
			if not (isScrolling and window.X <= 0 and window.Y <= 0) then
				const at: Vector2 = current.AbsolutePosition
				left = math.max(left, at.X)
				top = math.max(top, at.Y)
				right = math.min(right, at.X + window.X)
				bottom = math.min(bottom, at.Y + window.Y)
				if right < left or bottom < top then
					return false
				end
			end
		end
		if current == root then
			break
		end
		current = current.Parent
	end
	if current ~= nil and current:IsA("LayerCollector") and (root == nil or current == root) then
		const viewSize = (current :: LayerCollector).AbsoluteSize
		if viewSize.X > 0 and viewSize.Y > 0 then
			const viewPos = (current :: LayerCollector).AbsolutePosition
			left = math.max(left, viewPos.X)
			top = math.max(top, viewPos.Y)
			right = math.min(right, viewPos.X + viewSize.X)
			bottom = math.min(bottom, viewPos.Y + viewSize.Y)
			if right < left or bottom < top then
				return false
			end
		end
	end
	return true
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
	local destroyingConn: any = nil
	const destroySig = (object :: any).Destroying
	if destroySig ~= nil then
		const function onDestroy()
			ancestryConn:Disconnect()
			shown:set(false)
			clear()
		end
		const onceFn = destroySig.Once
		destroyingConn = if type(onceFn) == "function"
			then (onceFn :: (any, () -> ()) -> any)(destroySig, onDestroy)
			else destroySig:Connect(onDestroy)
	end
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

const function noop() end

--[[
Invokes `fn()` once as soon as `object` is visible (`Visible.now(object, root?)`) — immediately if already visible, or
on the first visible transition. Returns an idempotent cancel callback (also cleaned up on `Destroying` or active scope
teardown).

[Open Documentation](https://flux.kohl.gg/api/Visible#once)
]]
function Visible.once(object: Instance, fn: () -> (), root: Instance?): () -> ()
	if Visible.now(object, root) then
		fn()
		return noop
	end
	local done = false
	const node = Flux.withOwner(nil, function(): Flux.Node<boolean>
		return visible(object, root)
	end)
	local unlisten: (() -> ())? = nil
	const function cancel()
		if done then
			return
		end
		done = true
		if unlisten ~= nil then
			const stop: () -> () = unlisten
			unlisten = nil
			stop()
		end
		node:Destroy()
	end
	unlisten = Flux.withOwner(nil, function(): () -> ()
		return Flux.listen(node, function(shown: boolean)
			if shown and not done then
				cancel()
				fn()
			end
		end)
	end)
	if Flux.getOwner() ~= nil then
		Flux.cleanup(cancel)
	end
	return cancel
end

return table.freeze(Visible)
