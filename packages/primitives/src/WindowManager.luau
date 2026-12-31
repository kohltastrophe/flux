--!strict
--!optimize 2
--[[
Window stacking, focus tracking, automatic `ZIndex` layering, geometry persistence, keep-clear region coordination, and
one-call `attachDrag` integration for floating windows and panels. Supports isolated instances via `WindowManager.new()`
and `WindowManager.provide`, alongside a default shared manager.

```luau
WindowManager.register({ element = windowFrame, visible = isOpen, close = closeWindow, handle = "inventory" })
const drag = WindowManager.attachDrag("inventory", windowFrame, { handle = titleBar })
```

[Open Documentation](https://flux.kohl.gg/guide/packages/primitives)
]]

const Drag = require("./Drag")
const Flux = require("./Flux")
const Geometry = require("./Geometry")
const Handles = require("./Handles")
const Input = require("./Input")
const Interact = require("./Interact")
const Internal = require("./Internal")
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
	-- Window root `GuiObject`, or a reactive node/getter resolving to `GuiObject?` while mounted.
	element: GuiObject | Flux.Reactive<GuiObject?>,
	-- Reactive visibility state (defaults to `Visible.new(element)` when `element` is a `GuiObject`).
	visible: Flux.Reactive<boolean>?,
	-- Optional callback closing the window when `WindowManager.closeAll` runs.
	close: (() -> ())?,
	-- Identifier across `focus`, `depth`, and `others` calls (defaults to `element` when omitted).
	handle: unknown?,
	-- Optional boolean or reactive flag marking non-focusable overlay entries (`false` by default).
	overlay: Flux.Reactive<boolean>?,
	-- Optional boolean or reactive flag indicating whether the window is currently minimized.
	minimized: Flux.Reactive<boolean>?,
	-- Optional setter used by `WindowManager.minimizeOthers` and its restore callback.
	setMinimized: ((minimized: boolean, quiet: boolean?) -> ())?,
	-- Automatically updates `element.ZIndex` from stacking depth (`true` by default; pass `false` to opt out).
	manageZIndex: boolean?,
	-- Base offset added to 1-based `depth` when `manageZIndex` updates `element.ZIndex` (`0` by default).
	zIndexBase: Flux.Reactive<number>?,
	-- Sets `element.Active = true` while mounted so clicks do not leak through floating `Frame`s (`true` by default).
	blockPointer: boolean?,
}

--[[
Options accepted by `WindowManager.attachDrag` (extending `Drag.Options`).

[Open Documentation](https://flux.kohl.gg/api/WindowManager#dragoptions)
]]
export type DragOptions = Drag.Options & {
	-- Explicit window `handle` focused on pointer press (defaults to the registered `Entry.handle` for `element`, `id`, or `element`).
	windowHandle: unknown?,
	-- Optional reactive maximized flag persisted alongside window bounds on drag end.
	maximized: Flux.Reactive<boolean>?,
}

--[[
Persistence callbacks accepted by `WindowManager.configure`.

[Open Documentation](https://flux.kohl.gg/api/WindowManager#config)
]]
export type Config = {
	-- Optional loader for a window ID with no remembered geometry. A `nil` result isn't remembered, so the next lookup
	-- calls it again.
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
	Handle of the frontmost visible un-minimized non-overlay window, or `nil` when none is visible.

	[Open Documentation](https://flux.kohl.gg/api/WindowManager#manager)
	]]
	read focused: Flux.Node<unknown>,
	--[[
	Revision counter that goes up when windows are added, removed, focused, or refreshed, even if the order stays the same.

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
	Attaches a `Drag` controller to `element` wired to focus the window on press, avoid `clearing` regions, restore
	initial `defaultPosition` from `geometry(id)`, and persist position via `remember(id, ...)` on drag end.

	[Open Documentation](https://flux.kohl.gg/api/WindowManager#manager)
	]]
	read attachDrag: (id: string?, element: GuiObject, options: DragOptions?) -> Drag.Drag,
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
	Re-syncs entry plugin hosts and recomputes `focused`, `ZIndex`, and `version`.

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
const EMPTY_DRAG_OPTS: DragOptions = (table.freeze({}) :: any) :: DragOptions

const function isDirectElement(raw: any): boolean
	if raw == nil or type(raw) == "function" or Flux.isNode(raw) then
		return false
	end
	return true
end

--- @ignore
type Record = {
	raw: Entry,
	handle: unknown,
	directElement: GuiObject?,
	visibleSource: Flux.Reactive<boolean>?,
	ownedVisible: Flux.Node<boolean>?,
	watchEffect: Flux.Node<nil>?,
	stopPlugin: (() -> ())?,
	stopBlockPointer: (() -> ())?,
	stopDestroying: (() -> ())?,
	currentElement: GuiObject?,
	currentPlugin: PluginGui?,
}

const function readElementTracked(rec: Record): GuiObject?
	if rec.directElement ~= nil then
		return rec.directElement
	end
	return Flux.read(rec.raw.element :: Flux.Reactive<GuiObject?>)
end

const function readElementNow(rec: Record): GuiObject?
	if rec.directElement ~= nil then
		return rec.directElement
	end
	return Flux.untrack(function(): GuiObject?
		return Flux.read(rec.raw.element :: Flux.Reactive<GuiObject?>)
	end)
end

const function readVisibleTracked(rec: Record): boolean
	const src = rec.visibleSource
	if src ~= nil then
		return Flux.read(src) == true
	end
	const el = readElementTracked(rec)
	return if el ~= nil then Visible.now(el) else false
end

const function readVisibleNow(rec: Record): boolean
	return Flux.untrack(function(): boolean
		return readVisibleTracked(rec)
	end)
end

const function readOverlayTracked(rec: Record): boolean
	const src = rec.raw.overlay
	return src ~= nil and Flux.read(src) == true
end

const function readOverlayNow(rec: Record): boolean
	const src = rec.raw.overlay
	if src == nil then
		return false
	end
	return Flux.untrack(function(): boolean
		return Flux.read(src) == true
	end)
end

const function readMinimizedTracked(rec: Record): boolean
	const src = rec.raw.minimized
	return src ~= nil and Flux.read(src) == true
end

const function readMinimizedNow(rec: Record): boolean
	const src = rec.raw.minimized
	if src == nil then
		return false
	end
	return Flux.untrack(function(): boolean
		return Flux.read(src) == true
	end)
end

const function createManager(owned: boolean): (Manager, () -> ())
	const order: { Record } = {}
	const recordsByEntry: { [Entry]: Record } = {}
	const remembered: { [string]: Geometry } = {}
	local config: Config = {}
	const depths: { [any]: number } = {}
	local depthsVersion = -1
	const clearDisposers: { [Clear]: () -> () } = {}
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

	const function applyZIndices()
		local winCount = 0
		for _, rec in order do
			if not readOverlayNow(rec) then
				winCount += 1
				if rec.raw.manageZIndex ~= false then
					const el = rec.currentElement or readElementNow(rec)
					if el ~= nil then
						const base = if rec.raw.zIndexBase ~= nil
							then (Flux.untrack(function(): number?
								return Flux.read(rec.raw.zIndexBase)
							end) or 0)
							else 0
						Internal.tryWriteProp(el, "ZIndex", base + winCount)
					end
				end
			end
		end
		const overlayDepth = winCount + 1
		for _, rec in order do
			if readOverlayNow(rec) and rec.raw.manageZIndex ~= false then
				const el = rec.currentElement or readElementNow(rec)
				if el ~= nil then
					const base = if rec.raw.zIndexBase ~= nil
						then (Flux.untrack(function(): number?
							return Flux.read(rec.raw.zIndexBase)
						end) or 0)
						else 0
					Internal.tryWriteProp(el, "ZIndex", base + overlayDepth)
				end
			end
		end
	end

	const function changed()
		if destroyed then
			return
		end
		applyZIndices()
		local front: any = nil
		for index = #order, 1, -1 do
			const rec = order[index]
			if readVisibleNow(rec) and not readOverlayNow(rec) and not readMinimizedNow(rec) then
				front = rec.handle
				break
			end
		end
		focusedSignal:set(front)
		versionSignal:update(function(n)
			return n + 1
		end)
	end

	const function focus(handle: unknown)
		for index, rec in order do
			if rec.handle == handle then
				if index ~= #order then
					table.remove(order, index)
					table.insert(order, rec)
				end
				changed()
				return
			end
		end
	end

	const function hit(rec: Record, x: number, y: number, source: PluginGui?): boolean
		const element = readElementNow(rec)
		if element == nil or not readVisibleNow(rec) or not Interact.isViewport2D(element) then
			return false
		end
		const cachedPlugin = if rec.currentElement == element then rec.currentPlugin else pluginGuiOf(element)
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
		for _, rec in order do
			if readOverlayNow(rec) and hit(rec, x, y, source) then
				return
			end
		end
		for index = #order, 1, -1 do
			const rec = order[index]
			if not readOverlayNow(rec) and hit(rec, x, y, source) then
				const element = readElementNow(rec) :: GuiObject
				if
					type((element :: any).FindFirstAncestorWhichIsA) == "function"
					and Interact.covered(x, y, element, input)
				then
					return
				end
				if rec.handle ~= focusedSignal:peek() then
					focus(rec.handle)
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

	const function detachRecordElement(rec: Record)
		if rec.stopPlugin ~= nil then
			const stop = rec.stopPlugin
			rec.stopPlugin = nil
			stop()
		end
		if rec.stopBlockPointer ~= nil then
			const rel = rec.stopBlockPointer
			rec.stopBlockPointer = nil
			rel()
		end
		rec.currentPlugin = nil
		rec.currentElement = nil
	end

	const function teardownRecord(rec: Record)
		if rec.watchEffect ~= nil then
			const w = rec.watchEffect
			rec.watchEffect = nil
			w:Destroy()
		end
		if rec.stopDestroying ~= nil then
			const stopD = rec.stopDestroying
			rec.stopDestroying = nil
			stopD()
		end
		if rec.ownedVisible ~= nil then
			const vis = rec.ownedVisible
			rec.ownedVisible = nil
			vis:Destroy()
		end
		detachRecordElement(rec)
	end

	const function syncRecord(rec: Record)
		const element = readElementNow(rec)
		const nextPlugin = pluginGuiOf(element)
		if
			element == rec.currentElement
			and nextPlugin == rec.currentPlugin
			and (element == nil or rec.stopPlugin ~= nil)
		then
			return
		end
		detachRecordElement(rec)
		rec.currentElement = element
		rec.currentPlugin = nextPlugin
		if element == nil then
			return
		end
		if rec.raw.blockPointer ~= false then
			rec.stopBlockPointer = Internal.blockPointer(element)
		end
		rec.stopPlugin = PluginHost.watchAncestry(element, function(nextGui: PluginGui?)
			rec.currentPlugin = nextGui
		end)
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
		local destroyingConn: (() -> ())? = nil
		local disposed = false
		const function release()
			if disposed then
				return
			end
			disposed = true
			if destroyingConn ~= nil then
				const stopDestroy = destroyingConn
				destroyingConn = nil
				stopDestroy()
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
		destroyingConn = Handles.onDestroying(object, release)
		if Flux.getOwner() ~= nil then
			Flux.cleanup(release)
		end
		return release
	end

	const function register(entry: Entry): () -> ()
		if destroyed then
			return function() end
		end
		local rec = recordsByEntry[entry]
		local unregister: () -> ()
		unregister = function()
			const activeRec = recordsByEntry[entry]
			if activeRec ~= nil then
				recordsByEntry[entry] = nil
				teardownRecord(activeRec)
				const index = table.find(order, activeRec)
				if index then
					table.remove(order, index)
				end
				unlisten()
				changed()
			end
		end

		if rec == nil then
			const direct = if isDirectElement(entry.element) then entry.element :: GuiObject else nil
			local ownedVisible: Flux.Node<boolean>? = nil
			local visibleSource: Flux.Reactive<boolean>? = entry.visible
			if visibleSource == nil and direct ~= nil then
				ownedVisible = Flux.withOwner(nil, function(): Flux.Node<boolean>
					return Visible.new(direct)
				end)
				visibleSource = ownedVisible
			end
			const resolvedHandle: unknown = if entry.handle ~= nil then entry.handle else entry.element
			const created: Record = {
				raw = entry,
				handle = resolvedHandle,
				directElement = direct,
				visibleSource = visibleSource,
				ownedVisible = ownedVisible,
				watchEffect = nil,
				stopPlugin = nil,
				stopBlockPointer = nil,
				stopDestroying = nil,
				currentElement = nil,
				currentPlugin = nil,
			}
			rec = created
			recordsByEntry[entry] = created
			table.insert(order, created)
			listen()
			syncRecord(created)
			if direct ~= nil then
				created.stopDestroying = Handles.onDestroying(direct, unregister)
			end

			const needsWatch = direct == nil
				or Flux.isReactive(visibleSource)
				or Flux.isReactive(entry.overlay)
				or Flux.isReactive(entry.minimized)
				or Flux.isReactive(entry.zIndexBase)
			if needsWatch and recordsByEntry[entry] == created and not destroyed then
				local prevEl = readElementNow(created)
				local prevVis = readVisibleNow(created)
				local prevOv = readOverlayNow(created)
				local prevMin = readMinimizedNow(created)
				local prevZBase: number? = if entry.zIndexBase ~= nil
					then Flux.untrack(function(): number?
						return Flux.read(entry.zIndexBase)
					end)
					else nil
				created.watchEffect = Flux.withOwner(nil, function(): Flux.Node<nil>
					return Flux.effect(function()
						const nextEl = readElementTracked(created)
						const nextVis = readVisibleTracked(created)
						const nextOv = readOverlayTracked(created)
						const nextMin = readMinimizedTracked(created)
						const nextZBase: number? = if entry.zIndexBase ~= nil then Flux.read(entry.zIndexBase) else nil
						if
							nextEl == prevEl
							and nextVis == prevVis
							and nextOv == prevOv
							and nextMin == prevMin
							and nextZBase == prevZBase
						then
							return
						end
						prevEl = nextEl
						prevVis = nextVis
						prevOv = nextOv
						prevMin = nextMin
						prevZBase = nextZBase
						if recordsByEntry[entry] == created and not destroyed then
							Flux.untrack(function()
								syncRecord(created)
								changed()
							end)
						end
					end)
				end)
			end

			if recordsByEntry[entry] == created and not destroyed then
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
			for _, rec in order do
				if not readOverlayNow(rec) then
					count += 1
					depths[rec.handle] = count
				end
			end
		end
		return depths[handle] or 0
	end

	const function refresh()
		for _, rec in table.clone(order) do
			if recordsByEntry[rec.raw] == rec then
				syncRecord(rec)
			end
		end
		changed()
	end

	const function windows(): { unknown }
		const list: { unknown } = {}
		for _, rec in order do
			table.insert(list, rec.handle)
		end
		return list
	end

	const function others(handle: unknown): { GuiObject }
		const list = {}
		for _, rec in order do
			const element = readElementNow(rec)
			if rec.handle ~= handle and element and readVisibleNow(rec) then
				table.insert(list, element)
			end
		end
		return list
	end

	const function closeAll()
		if destroyed then
			return
		end
		for _, rec in table.clone(order) do
			if recordsByEntry[rec.raw] == rec and readVisibleNow(rec) and not readOverlayNow(rec) then
				const closeFn = rec.raw.close
				if closeFn ~= nil then
					const ok, problem = pcall(closeFn)
					if not ok then
						warnFn(`[FluxPrimitives] WindowManager couldn't close a window: {problem}`)
					end
				end
			end
		end
	end

	const function overlays(): { GuiObject }
		const list: { GuiObject } = {}
		for _, rec in order do
			const element = readElementNow(rec)
			if element and readOverlayNow(rec) and readVisibleNow(rec) then
				table.insert(list, element)
			end
		end
		return list
	end

	const function ceiling(): number
		local count = 0
		for _, rec in order do
			if not readOverlayNow(rec) then
				count += 1
			end
		end
		return count + 1
	end

	const function minimizeOthers(except: unknown): () -> ()
		if destroyed then
			return function() end
		end
		const was: { { rec: Record, setMinimized: (boolean, boolean?) -> () } } = {}
		for _, rec in table.clone(order) do
			if
				recordsByEntry[rec.raw] ~= rec
				or rec.handle == except
				or readOverlayNow(rec)
				or not readVisibleNow(rec)
			then
				continue
			end
			const setMinimized = rec.raw.setMinimized
			if rec.raw.minimized == nil or setMinimized == nil or readMinimizedNow(rec) then
				continue
			end
			table.insert(was, { rec = rec, setMinimized = setMinimized })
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
				if not destroyed and recordsByEntry[previous.rec.raw] == previous.rec then
					const ok, problem = pcall(previous.setMinimized, false, nil)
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

	const function resolveFocusHandle(element: GuiObject, explicit: unknown?, id: string?): unknown
		if explicit ~= nil then
			return explicit
		end
		for i = #order, 1, -1 do
			const rec = order[i]
			if rec.currentElement == element or readElementNow(rec) == element then
				return rec.handle
			end
		end
		if id ~= nil and id ~= "" then
			for i = #order, 1, -1 do
				const rec = order[i]
				if rec.handle == id then
					return rec.handle
				end
			end
		end
		return element
	end

	const function measureUnscaledSize(element: GuiObject, fallback: Geometry?): (number, number)
		const okSize, absSize = Internal.readProp(element, "AbsoluteSize")
		if okSize and absSize ~= nil then
			const scale = if typeof(element) == "Instance"
					or (type(element) == "table" and type((element :: any).GetChildren) == "function")
				then math.max(Geometry.scaleOf(element), 1e-6)
				else 1
			const w = absSize.X / scale
			const h = absSize.Y / scale
			if w > 0 or h > 0 or fallback == nil then
				return w, h
			end
		end
		if fallback ~= nil then
			return fallback.width, fallback.height
		end
		return 0, 0
	end

	const function attachDrag(id: string?, element: GuiObject, options: DragOptions?): Drag.Drag
		const opts: DragOptions = options or EMPTY_DRAG_OPTS
		const saved = if id ~= nil and id ~= "" then geometry(id) else nil
		const userOnPress = opts.onPress
		const userOnDragEnd = opts.onDragEnd

		const merged: Drag.Options = {
			handle = opts.handle,
			bounds = opts.bounds,
			size = opts.size,
			area = opts.area,
			origin = opts.origin,
			position = opts.position,
			defaultPosition = if opts.defaultPosition ~= nil
				then opts.defaultPosition
				elseif saved ~= nil then Vector2.new(saved.x, saved.y)
				else nil,
			onPositionChange = opts.onPositionChange,
			bind = opts.bind,
			axis = opts.axis,
			slop = opts.slop,
			snap = opts.snap,
			margin = opts.margin,
			respectReserve = opts.respectReserve,
			keepClear = if opts.keepClear ~= nil
				then opts.keepClear
				else (clearingSignal :: any) :: Flux.Reactive<{ Drag.KeepClear }>,
			flush = opts.flush,
			disabled = opts.disabled,
			onDragStart = opts.onDragStart,
			onPress = function()
				if not destroyed then
					focus(resolveFocusHandle(element, opts.windowHandle, id))
				end
				if userOnPress ~= nil then
					userOnPress()
				end
			end,
			onDragEnd = function(pos: Vector2, edge: Drag.Edge?)
				if not destroyed and id ~= nil and id ~= "" then
					const latest = geometry(id) or saved
					const w, h = measureUnscaledSize(element, latest)
					const maxFlag: boolean? = if opts.maximized ~= nil
						then Flux.untrack(function(): boolean
							return Flux.read(opts.maximized) == true
						end)
						elseif latest ~= nil then latest.maximized
						else nil
					remember(id, {
						x = pos.X,
						y = pos.Y,
						width = w,
						height = h,
						maximized = maxFlag,
					})
				end
				if userOnDragEnd ~= nil then
					userOnDragEnd(pos, edge)
				end
			end,
		}
		return Drag.new(element, merged)
	end

	const function resetState()
		for _, dispose in table.clone(clearDisposers) do
			dispose()
		end
		table.clear(clearDisposers)
		for _, rec in table.clone(order) do
			teardownRecord(rec)
		end
		if not destroyed then
			clearingSignal:set({})
		end
		table.clear(order)
		table.clear(recordsByEntry)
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
		attachDrag = attachDrag,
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
Attaches a `Drag` controller to `element` on the current manager, focusing the window on press, avoiding `clearing`
regions, restoring `defaultPosition` from `geometry(id)`, and persisting bounds via `remember(id, ...)` on drag end.

[Open Documentation](https://flux.kohl.gg/api/WindowManager#attachdrag)
]]
function WindowManager.attachDrag(id: string?, element: GuiObject, options: DragOptions?): Drag.Drag
	return ManagerContext:get().attachDrag(id, element, options)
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
Re-syncs plugin host watchers for registered windows on the current manager and recomputes focus, `ZIndex`, and version.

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
Handle of the frontmost visible un-minimized non-overlay window on the current manager, or `nil` when none is visible.

[Open Documentation](https://flux.kohl.gg/api/WindowManager#focused)
]]
WindowManager.focused = (nil :: any) :: Flux.Node<unknown>

--[[
Revision counter on the current manager that goes up when windows are added, removed, focused, or refreshed, even if the
order stays the same.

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
type WindowManagerModule = typeof(WindowManager)

-- `focused`, `version`, and `clearing` belong to the current manager, so each read looks them up.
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
