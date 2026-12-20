--!strict
--!optimize 2
--[[
Window stacking, focus tracking, geometry persistence, and keep-clear region coordinator for floating windows and panels.
Supports isolated instances via `WindowManager.new()` and `WindowManager.provide`, alongside a default shared manager.

```luau
WindowManager.configure({
	load = function(id) return settings.windows[id] end,
	save = function(id, geometry) settings.windows[id] = geometry end,
})
```

[Open Documentation](https://flux.kohl.gg/guide/packages/primitives)
]]

const Flux = require("./Flux")
const Geometry = require("./Geometry")
const Input = require("./Input")
const Interact = require("./Interact")
const PluginHost = require("./PluginHost")
const Testing = require("./Testing")
const Visible = require("./Visible")

const Enum = Flux.Compat.Enum
const Vector2 = Flux.Compat.Vector2
const rawWarn: (string) -> () = (warn :: any) or print
local warnFn: (string) -> () = rawWarn

--[[
Saved window bounds and maximized state persisted by `WindowManager.remember` and `WindowManager.geometry`.

[Open Documentation](https://flux.kohl.gg/api/WindowManager#geometry)
]]
export type Geometry = {
	-- Horizontal window position in pixels.
	x: number,
	-- Vertical window position in pixels.
	y: number,
	-- Window width in pixels.
	width: number,
	-- Window height in pixels.
	height: number,
	-- Whether the window was maximized when saved.
	maximized: boolean?,
}

--[[
Registration record describing a managed window or overlay submitted to `WindowManager.register`.

[Open Documentation](https://flux.kohl.gg/api/WindowManager#entry)
]]
export type Entry = {
	-- Returns the window's root `GuiObject`, or `nil` while unmounted.
	element: () -> GuiObject?,
	-- Returns whether the window is currently visible on screen.
	visible: () -> boolean,
	-- Closes the window when `WindowManager.closeAll` runs.
	close: () -> (),
	-- Opaque handle identifying the window across focus, depth, and exclusion calls.
	handle: unknown,
	-- Optional predicate returning `true` for non-focusable overlay entries.
	overlay: (() -> boolean)?,
	-- Optional reader returning whether the window is currently minimized.
	minimized: (() -> boolean)?,
	-- Optional setter used by `WindowManager.minimizeOthers` and its restore callback.
	setMinimized: ((minimized: boolean, quiet: boolean?) -> ())?,
}

--[[
Persistence callbacks accepted by `WindowManager.configure`.

[Open Documentation](https://flux.kohl.gg/api/WindowManager#config)
]]
export type Config = {
	-- Optional loader queried once per uncached window ID.
	load: ((id: string) -> Geometry?)?,
	-- Optional persistence callback invoked when remembered geometry changes.
	save: ((id: string, geometry: Geometry) -> ())?,
}

--[[
Tracked keep-clear region registered by `WindowManager.keepClear`.

[Open Documentation](https://flux.kohl.gg/api/WindowManager#clear)
]]
export type Clear = {
	--[[
	UI element whose bounds windows should avoid covering.

	[Open Documentation](https://flux.kohl.gg/api/WindowManager#clear)
	]]
	read object: GuiObject,
	--[[
	Reactive `AbsolutePosition` node tracked for `object`.

	[Open Documentation](https://flux.kohl.gg/api/WindowManager#clear)
	]]
	read position: Flux.Node<Vector2>,
	--[[
	Reactive `AbsoluteSize` node tracked for `object`.

	[Open Documentation](https://flux.kohl.gg/api/WindowManager#clear)
	]]
	read size: Flux.Node<Vector2>,
	--[[
	Reactive visibility node tracked for `object` (including ancestor `Visible` and `LayerCollector.Enabled`).

	[Open Documentation](https://flux.kohl.gg/api/WindowManager#clear)
	]]
	read visible: Flux.Node<boolean>,
}

--[[
Window coordinator interface returned by `WindowManager.new` and `WindowManager.current`.

[Open Documentation](https://flux.kohl.gg/api/WindowManager#manager)
]]
export type Manager = {
	--[[
	Handle of the frontmost visible non-overlay window, or `nil` when none is visible.

	[Open Documentation](https://flux.kohl.gg/api/WindowManager#manager)
	]]
	read focused: Flux.Node<unknown>,
	--[[
	Monotonic revision counter incremented whenever stacking order or visibility changes.

	[Open Documentation](https://flux.kohl.gg/api/WindowManager#manager)
	]]
	read version: Flux.Node<number>,
	--[[
	Reactive array of currently registered keep-clear regions.

	[Open Documentation](https://flux.kohl.gg/api/WindowManager#manager)
	]]
	read clearing: Flux.Node<{ Clear }>,
	--[[
	Registers `object` as a keep-clear region and returns a cleanup callback.

	[Open Documentation](https://flux.kohl.gg/api/WindowManager#manager)
	]]
	read keepClear: (object: GuiObject) -> () -> (),
	--[[
	Registers a window `Entry` and returns an unregister callback.

	[Open Documentation](https://flux.kohl.gg/api/WindowManager#manager)
	]]
	read register: (entry: Entry) -> () -> (),
	--[[
	Brings `handle` to the top of the stacking order and updates focus.

	[Open Documentation](https://flux.kohl.gg/api/WindowManager#manager)
	]]
	read focus: (handle: unknown) -> (),
	--[[
	Returns the 1-based z-stack index of `handle` among non-overlay entries (`0` if absent).

	[Open Documentation](https://flux.kohl.gg/api/WindowManager#manager)
	]]
	read depth: (handle: unknown) -> number,
	--[[
	Re-syncs entry plugin hosts and recomputes `focused` and `version`.

	[Open Documentation](https://flux.kohl.gg/api/WindowManager#manager)
	]]
	read refresh: () -> (),
	--[[
	Returns all registered handles in back-to-front stacking order.

	[Open Documentation](https://flux.kohl.gg/api/WindowManager#manager)
	]]
	read windows: () -> { unknown },
	--[[
	Returns visible `GuiObject` elements for all registered windows other than `handle`.

	[Open Documentation](https://flux.kohl.gg/api/WindowManager#manager)
	]]
	read others: (handle: unknown) -> { GuiObject },
	--[[
	Closes every visible non-overlay window.

	[Open Documentation](https://flux.kohl.gg/api/WindowManager#manager)
	]]
	read closeAll: () -> (),
	--[[
	Returns visible `GuiObject` elements for registered overlay entries.

	[Open Documentation](https://flux.kohl.gg/api/WindowManager#manager)
	]]
	read overlays: () -> { GuiObject },
	--[[
	Returns `count + 1` above all non-overlay windows for layering overlays cleanly above windows.

	[Open Documentation](https://flux.kohl.gg/api/WindowManager#manager)
	]]
	read ceiling: () -> number,
	--[[
	Minimizes all visible non-overlay windows except `except` and returns a restore callback.

	[Open Documentation](https://flux.kohl.gg/api/WindowManager#manager)
	]]
	read minimizeOthers: (except: unknown) -> () -> (),
	--[[
	Returns cached or loaded `Geometry` for `id`, or `nil` if unknown.

	[Open Documentation](https://flux.kohl.gg/api/WindowManager#manager)
	]]
	read geometry: (id: string) -> Geometry?,
	--[[
	Caches `geometry` for `id` and invokes `config.save` when changed.

	[Open Documentation](https://flux.kohl.gg/api/WindowManager#manager)
	]]
	read remember: (id: string, geometry: Geometry) -> (),
	--[[
	Replaces persistence callbacks for this manager.

	[Open Documentation](https://flux.kohl.gg/api/WindowManager#manager)
	]]
	read configure: (options: Config) -> (),
	--[[
	Tears down all entries, keep-clear regions, input listeners, and owned signals.

	[Open Documentation](https://flux.kohl.gg/api/WindowManager#manager)
	]]
	read Destroy: (self: unknown) -> (),
}

const pluginGuiOf = PluginHost.of

const function isOverlay(entry: Entry): boolean
	return entry.overlay ~= nil and entry.overlay()
end

const function createManager(owned: boolean): (Manager, () -> ())
	const order: { Entry } = {}
	const entries: { [Entry]: true } = {}
	const remembered: { [string]: Geometry } = {}
	local config: Config = {}
	const depths: { [any]: number } = {}
	local depthsVersion = -1
	const clearDisposers: { [Clear]: () -> () } = {}
	const entryWatches: { [Entry]: () -> () } = {}
	const entryElements: { [Entry]: GuiObject? } = {}
	const entryPlugins: { [Entry]: PluginGui? } = {}
	local inputStop: (() -> ())? = nil
	local destroyed = false

	const function makeSignals(): (Flux.State<unknown>, Flux.State<number>, Flux.State<{ Clear }>)
		return Flux.signal(nil :: unknown), Flux.signal(0), Flux.signal({} :: { Clear })
	end
	local focusedSignal: Flux.State<unknown>, versionSignal: Flux.State<number>, clearingSignal: Flux.State<{ Clear }>
	if owned then
		focusedSignal, versionSignal, clearingSignal = makeSignals()
	else
		focusedSignal, versionSignal, clearingSignal = Flux.withOwner(nil, makeSignals)
	end

	const function changed()
		if destroyed then
			return
		end
		local front: any = nil
		for index = #order, 1, -1 do
			const entry = order[index]
			if entry.visible() and not isOverlay(entry) then
				front = entry.handle
				break
			end
		end
		focusedSignal:set(front)
		versionSignal:update(function(n)
			return n + 1
		end)
	end

	const function focus(handle: unknown)
		for index, entry in order do
			if entry.handle == handle then
				if index ~= #order then
					table.remove(order, index)
					table.insert(order, entry)
				end
				changed()
				return
			end
		end
	end

	const function hit(entry: Entry, x: number, y: number, source: PluginGui?): boolean
		const element = entry.element()
		if element == nil or not entry.visible() or not Interact.isViewport2D(element) then
			return false
		end
		const cachedPlugin = if entryElements[entry] == element then entryPlugins[entry] else pluginGuiOf(element)
		if cachedPlugin ~= source then
			return false
		end
		if not Interact.pointIn(x, y, element) then
			return false
		end
		return Visible.inClip(element, Vector2.new(x, y))
	end

	const function onPress(input: InputObject, _processed: boolean, source: PluginGui?)
		const kind = input.UserInputType
		if kind ~= Enum.UserInputType.MouseButton1 and kind ~= Enum.UserInputType.Touch then
			return
		end
		const x, y = input.Position.X, input.Position.Y
		for _, entry in order do
			if isOverlay(entry) and hit(entry, x, y, source) then
				return
			end
		end
		for index = #order, 1, -1 do
			const entry = order[index]
			if not isOverlay(entry) and hit(entry, x, y, source) then
				const element = entry.element() :: GuiObject
				if
					type((element :: any).FindFirstAncestorWhichIsA) == "function"
					and Interact.covered(x, y, element, input)
				then
					return
				end
				if entry.handle ~= focusedSignal:peek() then
					focus(entry.handle)
				end
				return
			end
		end
	end

	const function listen()
		if inputStop ~= nil or destroyed then
			return
		end
		inputStop = Flux.withOwner(nil, function(): () -> ()
			return Input.onInputBegan(onPress)
		end)
	end

	const function unlisten()
		if inputStop ~= nil and #order == 0 then
			const stop = inputStop
			inputStop = nil
			stop()
		end
	end

	const function unsyncEntry(entry: Entry)
		const stop = entryWatches[entry]
		if stop ~= nil then
			entryWatches[entry] = nil
			stop()
		end
		entryPlugins[entry] = nil
		entryElements[entry] = nil
	end

	const function syncEntry(entry: Entry)
		const element = entry.element()
		const nextPlugin = pluginGuiOf(element)
		if element == entryElements[entry] and nextPlugin == entryPlugins[entry] and entryWatches[entry] ~= nil then
			return
		end
		unsyncEntry(entry)
		entryElements[entry] = element
		entryPlugins[entry] = nextPlugin
		if element == nil then
			return
		end
		local pluginStop: (() -> ())? = if nextPlugin ~= nil
			then Flux.withOwner(nil, function(): () -> ()
				return Input.watchPluginGui(nextPlugin)
			end)
			else nil
		const ancestrySig = (element :: any).AncestryChanged
		local ancestryConn: RBXScriptConnection? = if ancestrySig ~= nil
			then ancestrySig:Connect(function()
				syncEntry(entry)
			end)
			else nil
		entryWatches[entry] = function()
			if ancestryConn ~= nil then
				ancestryConn:Disconnect()
				ancestryConn = nil
			end
			if pluginStop ~= nil then
				pluginStop()
				pluginStop = nil
			end
		end
	end

	const function keepClear(object: GuiObject): () -> ()
		if destroyed then
			return function() end
		end
		const scope, clear = Flux.withOwner(nil, function()
			return Flux.scope(function(): Clear
				return table.freeze({
					object = object,
					position = Geometry.track(object, "AbsolutePosition"),
					size = Geometry.track(object, "AbsoluteSize"),
					visible = Visible.new(object),
				})
			end)
		end)
		local destroyingConn: any = nil
		local disposed = false
		const function release()
			if disposed then
				return
			end
			disposed = true
			if destroyingConn ~= nil then
				destroyingConn:Disconnect()
				destroyingConn = nil
			end
			clearDisposers[clear] = nil
			if not destroyed then
				const now = table.clone(clearingSignal:peek())
				const index = table.find(now, clear)
				if index then
					table.remove(now, index)
					clearingSignal:set(now)
				end
			end
			clear.position:Destroy()
			clear.size:Destroy()
			scope:Destroy()
		end
		clearDisposers[clear] = release
		const list = table.clone(clearingSignal:peek())
		table.insert(list, clear)
		clearingSignal:set(list)
		const destroySig = (object :: any).Destroying
		if destroySig ~= nil then
			const onceFn = destroySig.Once
			destroyingConn = if type(onceFn) == "function"
				then (onceFn :: (any, () -> ()) -> any)(destroySig, release)
				else destroySig:Connect(release)
		end
		if Flux.getOwner() ~= nil then
			Flux.cleanup(release)
		end
		return release
	end

	const function register(entry: Entry): () -> ()
		if destroyed then
			return function() end
		end
		if not entries[entry] then
			entries[entry] = true
			table.insert(order, entry)
			listen()
			syncEntry(entry)
			changed()
		end
		const function unregister()
			if entries[entry] then
				entries[entry] = nil
				unsyncEntry(entry)
				const index = table.find(order, entry)
				if index then
					table.remove(order, index)
				end
				unlisten()
				changed()
			end
		end
		if Flux.getOwner() ~= nil then
			Flux.cleanup(unregister)
		end
		return unregister
	end

	const function depth(handle: unknown): number
		const version = versionSignal:get()
		if version ~= depthsVersion then
			depthsVersion = version
			table.clear(depths)
			local count = 0
			for _, entry in order do
				if not isOverlay(entry) then
					count += 1
					depths[entry.handle] = count
				end
			end
		end
		return depths[handle] or 0
	end

	const function refresh()
		for _, entry in table.clone(order) do
			if entries[entry] then
				syncEntry(entry)
			end
		end
		changed()
	end

	const function windows(): { unknown }
		const list: { unknown } = {}
		for _, entry in order do
			table.insert(list, entry.handle)
		end
		return list
	end

	const function others(handle: unknown): { GuiObject }
		const list = {}
		for _, entry in order do
			const element = entry.element()
			if entry.handle ~= handle and element and entry.visible() then
				table.insert(list, element)
			end
		end
		return list
	end

	const function closeAll()
		if destroyed then
			return
		end
		for _, entry in table.clone(order) do
			if entries[entry] and entry.visible() and not isOverlay(entry) then
				const ok, problem = pcall(entry.close)
				if not ok then
					warnFn(`[FluxPrimitives] WindowManager couldn't close a window: {problem}`)
				end
			end
		end
	end

	const function overlays(): { GuiObject }
		const list: { GuiObject } = {}
		for _, entry in order do
			const element = entry.element()
			if element and isOverlay(entry) and entry.visible() then
				table.insert(list, element)
			end
		end
		return list
	end

	const function ceiling(): number
		local count = 0
		for _, entry in order do
			if not isOverlay(entry) then
				count += 1
			end
		end
		return count + 1
	end

	const function minimizeOthers(except: unknown): () -> ()
		if destroyed then
			return function() end
		end
		const was: { { entry: Entry, setMinimized: (boolean, boolean?) -> (), minimized: boolean } } = {}
		for _, entry in table.clone(order) do
			if not entries[entry] or entry.handle == except or isOverlay(entry) or not entry.visible() then
				continue
			end
			const minimizedFn = entry.minimized
			const setMinimized = entry.setMinimized
			if minimizedFn == nil or setMinimized == nil then
				continue
			end
			table.insert(was, { entry = entry, setMinimized = setMinimized, minimized = minimizedFn() == true })
			const ok, problem = pcall(setMinimized, true, true)
			if not ok then
				warnFn(`[FluxPrimitives] WindowManager couldn't minimize a window: {problem}`)
			end
		end
		local restored = false
		const function restore()
			if restored or destroyed then
				return
			end
			restored = true
			for _, previous in was do
				if not destroyed and entries[previous.entry] then
					const ok, problem = pcall(previous.setMinimized, previous.minimized, nil)
					if not ok then
						warnFn(`[FluxPrimitives] WindowManager couldn't restore a window: {problem}`)
					end
				end
			end
		end
		if Flux.getOwner() ~= nil then
			Flux.cleanup(restore)
		end
		return restore
	end

	const function geometry(id: string): Geometry?
		local known = remembered[id]
		if known == nil and config.load then
			const loaded = config.load(id)
			if loaded ~= nil then
				known = table.clone(loaded)
				remembered[id] = known
			end
		end
		return if known ~= nil then table.clone(known) else nil
	end

	const function remember(id: string, value: Geometry)
		const known = remembered[id]
		if
			known
			and known.x == value.x
			and known.y == value.y
			and known.width == value.width
			and known.height == value.height
			and known.maximized == value.maximized
		then
			return
		end
		const copy = table.clone(value)
		remembered[id] = copy
		if config.save then
			config.save(id, table.clone(copy))
		end
	end

	const function configure(options: Config)
		config = table.clone(options)
	end

	const function resetState()
		if not owned then
			destroyed = false
		end
		for _, dispose in table.clone(clearDisposers) do
			dispose()
		end
		table.clear(clearDisposers)
		for entry in table.clone(entryWatches) do
			unsyncEntry(entry)
		end
		table.clear(entryPlugins)
		table.clear(entryElements)
		if not destroyed then
			clearingSignal:set({})
		end
		table.clear(order)
		table.clear(entries)
		table.clear(remembered)
		table.clear(depths)
		depthsVersion = -1
		config = {}
		if inputStop ~= nil then
			const stop = inputStop
			inputStop = nil
			stop()
		end
		if not destroyed then
			changed()
		end
	end

	const function destroy(_self: any?)
		if not owned then
			resetState()
			return
		end
		if destroyed then
			return
		end
		destroyed = true
		resetState()
		focusedSignal:Destroy()
		versionSignal:Destroy()
		clearingSignal:Destroy()
	end

	const manager: Manager = table.freeze({
		focused = focusedSignal :: Flux.Node<unknown>,
		version = versionSignal :: Flux.Node<number>,
		clearing = clearingSignal :: Flux.Node<{ Clear }>,
		keepClear = keepClear,
		register = register,
		focus = focus,
		depth = depth,
		refresh = refresh,
		windows = windows,
		others = others,
		closeAll = closeAll,
		overlays = overlays,
		ceiling = ceiling,
		minimizeOthers = minimizeOthers,
		geometry = geometry,
		remember = remember,
		configure = configure,
		Destroy = destroy,
	})
	return manager, resetState
end

const defaultManager, resetDefault = createManager(false)
const ManagerContext: Flux.Context<Manager> = Flux.context(defaultManager)

const WindowManager = {}

--[[
Creates an isolated `WindowManager` instance owned by the active Flux scope.

[Open Documentation](https://flux.kohl.gg/api/WindowManager#new)
]]
function WindowManager.new(): Manager
	const manager = createManager(true)
	if Flux.getOwner() ~= nil then
		Flux.cleanup(manager)
	end
	return manager
end

--[[
Runs `fn` with `manager` bound as the active `WindowManager` context and returns its result.

[Open Documentation](https://flux.kohl.gg/api/WindowManager#provide)
]]
function WindowManager.provide<R>(manager: Manager, fn: () -> R): R
	return ManagerContext:provide(manager, fn)
end

--[[
Returns the `Manager` active in the current Flux context, or the default shared manager.

[Open Documentation](https://flux.kohl.gg/api/WindowManager#current)
]]
function WindowManager.current(): Manager
	return ManagerContext:get()
end

--[[
Registers `object` as a keep-clear region on the current manager and returns an idempotent release function.
Automatically cleans up on `object` destruction or active Flux scope teardown.

[Open Documentation](https://flux.kohl.gg/api/WindowManager#keepclear)
]]
function WindowManager.keepClear(object: GuiObject): () -> ()
	return ManagerContext:get().keepClear(object)
end

--[[
Registers a window `entry` on the current manager and returns an unregister callback bound to the active Flux scope.

[Open Documentation](https://flux.kohl.gg/api/WindowManager#register)
]]
function WindowManager.register(entry: Entry): () -> ()
	return ManagerContext:get().register(entry)
end

--[[
Brings the window matching `handle` to the front of the stacking order on the current manager and updates focus.

[Open Documentation](https://flux.kohl.gg/api/WindowManager#focus)
]]
function WindowManager.focus(handle: unknown)
	ManagerContext:get().focus(handle)
end

--[[
Returns the 1-based z-stack depth of `handle` among non-overlay entries on the current manager, or `0` if unregistered.

[Open Documentation](https://flux.kohl.gg/api/WindowManager#depth)
]]
function WindowManager.depth(handle: unknown): number
	return ManagerContext:get().depth(handle)
end

--[[
Re-syncs plugin host watchers for registered windows on the current manager and recomputes focus and version state.

[Open Documentation](https://flux.kohl.gg/api/WindowManager#refresh)
]]
function WindowManager.refresh()
	ManagerContext:get().refresh()
end

--[[
Returns all registered window handles on the current manager in back-to-front stacking order.

[Open Documentation](https://flux.kohl.gg/api/WindowManager#windows)
]]
function WindowManager.windows(): { unknown }
	return ManagerContext:get().windows()
end

--[[
Returns visible `GuiObject` elements for all registered windows other than `handle` on the current manager.

[Open Documentation](https://flux.kohl.gg/api/WindowManager#others)
]]
function WindowManager.others(handle: unknown): { GuiObject }
	return ManagerContext:get().others(handle)
end

--[[
Closes every visible non-overlay window registered on the current manager.

[Open Documentation](https://flux.kohl.gg/api/WindowManager#closeall)
]]
function WindowManager.closeAll()
	ManagerContext:get().closeAll()
end

--[[
Returns visible `GuiObject` elements for registered overlay entries on the current manager.

[Open Documentation](https://flux.kohl.gg/api/WindowManager#overlays)
]]
function WindowManager.overlays(): { GuiObject }
	return ManagerContext:get().overlays()
end

--[[
Returns `count + 1` above all non-overlay windows on the current manager for layering overlays above windows.

[Open Documentation](https://flux.kohl.gg/api/WindowManager#ceiling)
]]
function WindowManager.ceiling(): number
	return ManagerContext:get().ceiling()
end

--[[
Minimizes every visible non-overlay window except `except` on the current manager and returns an idempotent restore callback.

[Open Documentation](https://flux.kohl.gg/api/WindowManager#minimizeothers)
]]
function WindowManager.minimizeOthers(except: unknown): () -> ()
	return ManagerContext:get().minimizeOthers(except)
end

--[[
Returns cached or `config.load`-supplied `Geometry` for `id` on the current manager, or `nil` if none exists.

[Open Documentation](https://flux.kohl.gg/api/WindowManager#geometry-1)
]]
function WindowManager.geometry(id: string): Geometry?
	return ManagerContext:get().geometry(id)
end

--[[
Caches `geometry` under `id` on the current manager and calls `config.save` when the saved values change.

[Open Documentation](https://flux.kohl.gg/api/WindowManager#remember)
]]
function WindowManager.remember(id: string, geometry: Geometry)
	ManagerContext:get().remember(id, geometry)
end

--[[
Configures geometry persistence callbacks (`load` and `save`) on the current manager.

[Open Documentation](https://flux.kohl.gg/api/WindowManager#configure)
]]
function WindowManager.configure(options: Config)
	ManagerContext:get().configure(options)
end

--[[
Handle of the frontmost visible non-overlay window on the current manager, or `nil` when none is visible.

[Open Documentation](https://flux.kohl.gg/api/WindowManager#focused)
]]
WindowManager.focused = (nil :: any) :: Flux.Node<unknown>

--[[
Monotonic revision counter on the current manager incremented when window order or visibility changes.

[Open Documentation](https://flux.kohl.gg/api/WindowManager#version)
]]
WindowManager.version = (nil :: any) :: Flux.Node<number>

--[[
Reactive array of keep-clear regions registered on the current manager.

[Open Documentation](https://flux.kohl.gg/api/WindowManager#clearing)
]]
WindowManager.clearing = (nil :: any) :: Flux.Node<{ Clear }>

Testing.register("WindowManager", {
	setWarn = function(fn: ((string) -> ())?)
		warnFn = fn or rawWarn
	end,
	reset = function()
		warnFn = rawWarn
		resetDefault()
	end,
})

--- @ignore
type WindowManagerModule = typeof(WindowManager) & {
	--[[
	Handle of the frontmost visible non-overlay window on the current manager, or `nil` when none is visible.

	[Open Documentation](https://flux.kohl.gg/api/WindowManager#focused)
	]]
	read focused: Flux.Node<unknown>,
	--[[
	Monotonic revision counter on the current manager incremented when window order or visibility changes.

	[Open Documentation](https://flux.kohl.gg/api/WindowManager#version)
	]]
	read version: Flux.Node<number>,
	--[[
	Reactive array of keep-clear regions registered on the current manager.

	[Open Documentation](https://flux.kohl.gg/api/WindowManager#clearing)
	]]
	read clearing: Flux.Node<{ Clear }>,
}

const WindowManagerMT = table.freeze({
	__index = function(_self: any, key: any): any
		if key == "focused" then
			return ManagerContext:get().focused
		elseif key == "version" then
			return ManagerContext:get().version
		elseif key == "clearing" then
			return ManagerContext:get().clearing
		end
		return nil
	end,
})

return (table.freeze(setmetatable(WindowManager, WindowManagerMT)) :: any) :: WindowManagerModule
