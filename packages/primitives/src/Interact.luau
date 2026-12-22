--!strict
--!optimize 2
--[[
Interaction state as read-only boolean nodes (`hover`, `press`, `selected`, `focused`) and hit tests (`pointIn`, `sunk`,
`covered`, `isViewport2D`).

[Open Documentation](https://flux.kohl.gg/guide/packages/primitives)
]]

const Flux = require("./Flux")
const Handles = require("./Handles")
const Input = require("./Input")
const InteractHit = require("./InteractHit")
const PluginHost = require("./PluginHost")
const Testing = require("./Testing")

const Enum = Flux.Compat.Enum

--[[
Engine services `press` and `selected` listen to; specs inject stand-ins via `Testing.seam("Interact")`.

[Open Documentation](https://flux.kohl.gg/api/Interact#services)
]]
export type Services = {
	--[[
	`GuiService` instance providing `SelectedObject`, `MenuIsOpen`, and `GetGuiInset`.

	[Open Documentation](https://flux.kohl.gg/api/Interact#services)
	]]
	GuiService: GuiService,
	--[[
	`UserInputService` instance providing pointer, touch, and keyboard state.

	[Open Documentation](https://flux.kohl.gg/api/Interact#services)
	]]
	UserInputService: UserInputService,
}

--[[
Configuration passed to `Interact.hover`.

[Open Documentation](https://flux.kohl.gg/api/Interact#hoveroptions)
]]
export type HoverOptions = {
	--[[
	When `true`, only GUIs outside the target cover it, so a row, card, or scrolling area stays hovered over its own
	descendant buttons.

	[Open Documentation](https://flux.kohl.gg/api/Interact#hoveroptions)
	]]
	within: boolean?,
}

--[[
Service container passed to `Interact.hover` (or mocked in specs), where `events` supplies an object's own pointer
signals.

[Open Documentation](https://flux.kohl.gg/api/Interact#hoverservices)
]]
export type HoverServices = {
	--[[
	`GuiService` instance or test stand-in.

	[Open Documentation](https://flux.kohl.gg/api/Interact#hoverservices)
	]]
	GuiService: any,
	--[[
	`UserInputService` instance or test stand-in.

	[Open Documentation](https://flux.kohl.gg/api/Interact#hoverservices)
	]]
	UserInputService: any,
	--[[
	`RunService` instance or test stand-in.

	[Open Documentation](https://flux.kohl.gg/api/Interact#hoverservices)
	]]
	RunService: any,
	--[[
	Optional provider returning an object's input signal surface in place of the instance itself.

	[Open Documentation](https://flux.kohl.gg/api/Interact#hoverservices)
	]]
	events: ((object: any) -> any)?,
}

const HAS_ROBLOX = Enum ~= nil and Enum.UserInputType ~= nil

const MOUSE_MOVEMENT: any = if HAS_ROBLOX then Enum.UserInputType.MouseMovement else table.freeze({})
const MOUSE_BUTTON1: any = if HAS_ROBLOX then Enum.UserInputType.MouseButton1 else table.freeze({})
const TOUCH: any = if HAS_ROBLOX then Enum.UserInputType.Touch else table.freeze({})
const STATE_END: any = if HAS_ROBLOX then Enum.UserInputState.End else table.freeze({})
const STATE_CANCEL: any = if HAS_ROBLOX then Enum.UserInputState.Cancel else table.freeze({})
const ACTIVATE_KEYS: { [any]: boolean } = if HAS_ROBLOX
	then {
		[Enum.KeyCode.ButtonA] = true,
		[Enum.KeyCode.Return] = true,
		[Enum.KeyCode.KeypadEnter] = true,
	}
	else {}

local engine: HoverServices? = nil
local hoverOverride: HoverServices? = nil

const clearMemo = InteractHit.clearMemo
const clearMemoFor = InteractHit.clearMemoFor
const getService = InteractHit.getService
const menuOpen = InteractHit.menuOpen
const guiInset = InteractHit.guiInset
const guisAt = InteractHit.guisAt
const tryConnect = InteractHit.tryConnect
const tryConnectProperty = InteractHit.tryConnectProperty
const isPluginGui = InteractHit.isPluginGui
const menuBlocks = InteractHit.menuBlocks
const find3DCollector = InteractHit.find3DCollector
const is3DVisible = InteractHit.is3DVisible
const hitRoot = InteractHit.hitRoot
const scan = InteractHit.scan
const isClaimedOnRoot = InteractHit.isClaimedOnRoot
const claimedAt = InteractHit.claimedAt
const pluginGuiOf = PluginHost.of

const function engineServices(): HoverServices?
	local resolved = engine
	if resolved == nil then
		const guiService = getService("GuiService")
		if guiService == nil then
			return nil
		end
		const created: HoverServices = {
			GuiService = guiService :: any,
			UserInputService = getService("UserInputService"),
			RunService = getService("RunService"),
		}
		engine = created
		resolved = created
	end
	return resolved
end

--[[
Returns `true` when `(x, y)` lies inside `object`'s inclusive axis-aligned bounds (ignoring rotation).

[Open Documentation](https://flux.kohl.gg/api/Interact#pointin)
]]
const function pointIn(x: number, y: number, object: GuiObject): boolean
	return InteractHit.pointIn(x, y, object)
end

--[[
Returns `true` when `object` renders in 2D viewport or `PluginGui` space rather than inside a 3D `BillboardGui` or
`SurfaceGuiBase`.

[Open Documentation](https://flux.kohl.gg/api/Interact#isviewport2d)
]]
const function isViewport2D(object: any): boolean
	return InteractHit.isViewport2D(object)
end

--[[
Returns `true` when input at `(x, y)` is claimed by an `Active` or input-sinking GUI rendered above `object`, or while
the Roblox core menu is open outside a `PluginGui`.

[Open Documentation](https://flux.kohl.gg/api/Interact#sunk)
]]
const function sunk(x: number, y: number, object: GuiObject, token: any?): boolean
	return claimedAt(hoverOverride or engineServices(), x, y, object, token, false)
end

--[[
Returns `true` when input at `(x, y)` is claimed by an `Active` or input-sinking GUI rendered above and outside
`object` (allowing descendants of `object` through).

[Open Documentation](https://flux.kohl.gg/api/Interact#covered)
]]
const function covered(x: number, y: number, object: GuiObject, token: any?): boolean
	return claimedAt(hoverOverride or engineServices(), x, y, object, token, true)
end

--- @ignore
type CleanFn = { Disconnect: (self: any) -> () } | () -> ()

--- @ignore
type Listener = {
	count: number,
	stops: { CleanFn }?,
	open: () -> { CleanFn },
	last: any?,
}

const function disposeStop(item: CleanFn)
	if type(item) == "function" then
		item()
	else
		item:Disconnect()
	end
end

const function disposeStops(list: { CleanFn })
	for _, item in list do
		disposeStop(item)
	end
end

const function retain(listener: Listener)
	listener.count += 1
	if listener.count == 1 and listener.stops == nil then
		listener.stops = Flux.withOwner(nil, listener.open)
	end
end

const function release(listener: Listener)
	listener.count -= 1
	const stops = listener.stops
	if listener.count <= 0 and stops ~= nil then
		listener.count = 0
		listener.stops = nil
		listener.last = nil
		clearMemo()
		disposeStops(stops)
	end
end

--- @ignore
type Handler = (any) -> ()
--- @ignore
type Hub = Listener & {
	handlers: { [Instance]: { [Handler]: true } },
	last: Instance?,
}

--- @ignore
type Entry = {
	object: GuiObject,
	state: Flux.State<boolean>,
	within: boolean,
	root: Instance?,
	inWorld3d: boolean?,
	touch: InputObject?,
	hasAncestry: boolean?,
	hitRootResolved: boolean?,
	cachedHitRoot: Instance?,
	pluginGuiResolved: boolean?,
	cachedPluginGui: PluginGui?,
	collector3dResolved: boolean?,
	cached3DCollector: any?,
}

--- @ignore
type Tracker = Listener & {
	envRef: { env: any },
	isDefault: boolean,
	inside: { [Entry]: true },
	world3d: { [Entry]: true },
	touched: { [Entry]: true },
	pluginFocus: { [any]: { count: number, stop: CleanFn } }?,
	x: number?,
	y: number?,
}

--- @ignore
type PressEntry = {
	held: InputObject?,
	pluginRoot: PluginGui?,
	objectReleaseListener: RBXScriptConnection?,
	stateListener: RBXScriptConnection?,
	release: () -> (),
}

--- @ignore
type PressHub = {
	envRef: { env: any },
	isDefault: boolean,
	active: { [PressEntry]: true },
	count: number,
	nonPluginCount: number,
	stops: { CleanFn }?,
	menuStop: RBXScriptConnection?,
	pluginFocus: { [any]: { count: number, conn: RBXScriptConnection } }?,
}

--- @ignore
type Registry = {
	envRef: { env: any },
	consumers: number,
	activate: Hub,
	selected: Hub,
	hover: Tracker,
	pressRelease: PressHub,
}

const registries: { [any]: Registry } = setmetatable({}, { __mode = "k" }) :: any

const scratchPool: { { any } } = {}
const rootHits: { [any]: { GuiObject } | false } = {}

const function borrowScratch<T>(): { T }
	const n = #scratchPool
	if n > 0 then
		const reused = scratchPool[n]
		scratchPool[n] = nil
		return reused :: { T }
	end
	return {}
end

const function returnScratch<T>(list: { T })
	table.clear(list)
	if #scratchPool < 8 then
		table.insert(scratchPool, list :: { any })
	end
end

const function copySet<T>(source: { [T]: true }): { T }
	const out = borrowScratch() :: { T }
	for entry in source do
		table.insert(out, entry)
	end
	return out
end

const function dispatch(hub: Hub, object: Instance?, value: any)
	const set = if object ~= nil then hub.handlers[object] else nil
	if set == nil then
		return
	end
	const first = next(set)
	if first == nil then
		return
	end
	if next(set, first) == nil then
		first(value)
		return
	end
	const list = copySet(set)
	for _, handler in list do
		if set[handler] then
			handler(value)
		end
	end
	returnScratch(list)
end

const function hubAdd(hub: Hub, object: Instance, handler: Handler)
	local set = hub.handlers[object]
	if set == nil then
		set = {}
		hub.handlers[object] = set
	end
	if not set[handler] then
		set[handler] = true
		retain(hub)
	end
end

const function hubRemove(hub: Hub, object: Instance, handler: Handler)
	const set = hub.handlers[object]
	if set == nil or not set[handler] then
		return
	end
	set[handler] = nil
	if next(set) == nil then
		hub.handlers[object] = nil
	end
	release(hub)
end

const function rootCursor(tracker: Tracker, root: any): (number?, number?)
	if isPluginGui(root) then
		const ok, at = pcall(root.GetRelativeMousePosition, root)
		if ok and at ~= nil then
			return at.X, at.Y
		end
		return nil, nil
	end
	return tracker.x, tracker.y
end

const function leavesMouse(kind: any): boolean
	if kind == nil then
		return false
	elseif TOUCH ~= nil and kind == TOUCH then
		return true
	elseif type(kind) ~= "userdata" and type(kind) ~= "table" then
		return false
	end
	const name = kind.Name
	return type(name) == "string" and string.sub(name, 1, 7) == "Gamepad"
end

const function settleTouch(tracker: Tracker, entry: Entry)
	if entry.touch ~= nil then
		entry.touch = nil
		tracker.touched[entry] = nil
		release(tracker)
	end
	if entry.root == nil and not entry.inWorld3d then
		entry.state:set(false)
	end
	clearMemo()
end

local leave: (tracker: Tracker, entry: Entry) -> ()

const function leave3D(tracker: Tracker, entry: Entry)
	if entry.inWorld3d then
		entry.inWorld3d = nil
		tracker.world3d[entry] = nil
		release(tracker)
	end
	if entry.touch == nil and entry.root == nil then
		entry.state:set(false)
	end
end

const function enter3D(tracker: Tracker, entry: Entry)
	if not entry.inWorld3d then
		entry.inWorld3d = true
		tracker.world3d[entry] = true
		retain(tracker)
	end
end

const function releaseRoot(tracker: Tracker, root: any)
	const map = tracker.pluginFocus
	if map == nil then
		return
	end
	const record = map[root]
	if record == nil then
		return
	end
	record.count -= 1
	if record.count == 0 then
		map[root] = nil
		disposeStop(record.stop)
	end
end

const function invalidateEntryCache(entry: Entry)
	entry.hitRootResolved = nil
	entry.cachedHitRoot = nil
	entry.pluginGuiResolved = nil
	entry.cachedPluginGui = nil
	entry.collector3dResolved = nil
	entry.cached3DCollector = nil
end

const function entryHitRoot(entry: Entry): Instance?
	if entry.hasAncestry then
		if not entry.hitRootResolved then
			entry.hitRootResolved = true
			entry.cachedHitRoot = hitRoot(entry.object)
		end
		return entry.cachedHitRoot
	end
	return hitRoot(entry.object)
end

const function entryPluginGui(entry: Entry): PluginGui?
	if entry.hasAncestry then
		if not entry.pluginGuiResolved then
			entry.pluginGuiResolved = true
			entry.cachedPluginGui = pluginGuiOf(entry.object)
		end
		return entry.cachedPluginGui
	end
	return pluginGuiOf(entry.object)
end

const function entry3DCollector(entry: Entry): any
	if entry.hasAncestry then
		if not entry.collector3dResolved then
			entry.collector3dResolved = true
			entry.cached3DCollector = find3DCollector(entry.object)
		end
		return entry.cached3DCollector
	end
	return find3DCollector(entry.object)
end

const function retainRoot(tracker: Tracker, root: any)
	if not isPluginGui(root) then
		return
	end
	const existing = tracker.pluginFocus
	local map: { [any]: { count: number, stop: CleanFn } }
	if existing ~= nil then
		map = existing
	else
		map = {}
		tracker.pluginFocus = map
	end
	const record = map[root]
	if record ~= nil then
		record.count += 1
		return
	end
	if tracker.isDefault then
		const stop = Flux.withOwner(nil, function(): CleanFn
			return Input.watchPluginGui(root)
		end)
		map[root] = { count = 1, stop = stop }
		return
	end
	const ok, conn = pcall(function(): any
		const sig = root.WindowFocusReleased
		if sig == nil then
			return nil
		end
		return sig:Connect(function()
			if next(tracker.inside) ~= nil then
				const list = copySet(tracker.inside)
				for _, entry in list do
					if tracker.inside[entry] and entry.root == root then
						leave(tracker, entry)
					end
				end
				returnScratch(list)
			end
			clearMemoFor(root)
		end)
	end)
	if ok and conn ~= nil then
		map[root] = { count = 1, stop = conn :: RBXScriptConnection }
	end
end

const function attachRoot(tracker: Tracker, entry: Entry, root: Instance)
	const prevRoot = entry.root
	if prevRoot == root then
		return
	end
	entry.root = root
	retainRoot(tracker, root)
	if prevRoot == nil then
		tracker.inside[entry] = true
		retain(tracker)
	else
		releaseRoot(tracker, prevRoot)
		clearMemoFor(prevRoot)
	end
end

leave = function(tracker: Tracker, entry: Entry)
	const prevRoot = entry.root
	if prevRoot ~= nil then
		clearMemoFor(prevRoot)
		entry.root = nil
		tracker.inside[entry] = nil
		releaseRoot(tracker, prevRoot)
		release(tracker)
	end
	if entry.touch == nil and not entry.inWorld3d then
		entry.state:set(false)
	end
end

const function stepTracker(tracker: Tracker)
	clearMemo()
	const curEnv: HoverServices? = tracker.envRef.env
	const open = menuOpen(curEnv)
	if open then
		if next(tracker.touched) ~= nil then
			const list = copySet(tracker.touched)
			for _, entry in list do
				if tracker.touched[entry] and entryPluginGui(entry) == nil then
					settleTouch(tracker, entry)
				end
			end
			returnScratch(list)
		end
		if next(tracker.world3d) ~= nil then
			const list = copySet(tracker.world3d)
			for _, entry in list do
				if tracker.world3d[entry] and entryPluginGui(entry) == nil then
					leave3D(tracker, entry)
				end
			end
			returnScratch(list)
		end
	elseif next(tracker.world3d) ~= nil then
		const list = copySet(tracker.world3d)
		for _, entry in list do
			if tracker.world3d[entry] then
				const collector = entry3DCollector(entry)
				if not is3DVisible(entry.object, collector) then
					leave3D(tracker, entry)
				end
			end
		end
		returnScratch(list)
	end
	if next(tracker.inside) ~= nil then
		table.clear(rootHits)
		const list = copySet(tracker.inside)
		for _, entry in list do
			if not tracker.inside[entry] then
				continue
			end
			const prevRoot: any = entry.root
			if prevRoot == nil then
				continue
			end
			const root: any = entryHitRoot(entry)
			if root == nil then
				leave(tracker, entry)
				continue
			end
			attachRoot(tracker, entry, root)
			if open and not isPluginGui(root) then
				entry.state:set(false)
				continue
			end
			local cachedList = rootHits[root]
			if cachedList == nil then
				const rx, ry = rootCursor(tracker, root)
				const queried = if rx ~= nil then guisAt(root, rx, ry :: number) else nil
				cachedList = if queried ~= nil then queried else false
				rootHits[root] = cachedList
			end
			if cachedList == false then
				if entry.touch == nil and not entry.inWorld3d then
					entry.state:set(false)
				end
				continue
			end
			const found, claimed = scan(cachedList :: { GuiObject }, entry.object, entry.within)
			if not found then
				leave(tracker, entry)
			elseif entry.touch == nil then
				entry.state:set(not claimed)
			end
		end
		returnScratch(list)
		table.clear(rootHits)
	end
end

const function connectTracker(tracker: Tracker): { CleanFn }
	const env = tracker.envRef.env
	if env == nil then
		return {}
	end
	tracker.x, tracker.y = nil, nil
	const uis = env.UserInputService
	const function clearViewportMouse()
		if next(tracker.inside) ~= nil then
			const list = copySet(tracker.inside)
			for _, entry in list do
				if tracker.inside[entry] and not isPluginGui(entry.root) then
					leave(tracker, entry)
				end
			end
			returnScratch(list)
		end
		if next(tracker.world3d) ~= nil then
			const list = copySet(tracker.world3d)
			for _, entry in list do
				if tracker.world3d[entry] then
					leave3D(tracker, entry)
				end
			end
			returnScratch(list)
		end
		clearMemo()
	end
	const function clearAllMouse()
		clearViewportMouse()
		if next(tracker.inside) ~= nil then
			const list = copySet(tracker.inside)
			for _, entry in list do
				if tracker.inside[entry] then
					leave(tracker, entry)
				end
			end
			returnScratch(list)
		end
	end
	const onHeartbeat = env.RunService.Heartbeat:Connect(function()
		stepTracker(tracker)
	end)
	const onChanged = uis.InputChanged:Connect(function(changed: InputObject)
		if changed.UserInputType == MOUSE_MOVEMENT then
			tracker.x, tracker.y = changed.Position.X, changed.Position.Y
		end
	end)
	const function handleTouchEnded(ended: InputObject)
		if ended.UserInputType == TOUCH and next(tracker.touched) ~= nil then
			const list = copySet(tracker.touched)
			for _, entry in list do
				if tracker.touched[entry] and entry.touch == ended then
					settleTouch(tracker, entry)
				end
			end
			returnScratch(list)
		end
	end
	const onLastInput = uis.LastInputTypeChanged:Connect(function(kind: any)
		if leavesMouse(kind) then
			clearAllMouse()
		end
	end)
	if tracker.isDefault then
		const onEnded: CleanFn = Input.onInputEnded(function(ended: InputObject)
			handleTouchEnded(ended)
		end)
		const onFocusReleased: CleanFn = Input.onWindowFocusReleased(function(source: PluginGui?)
			if source == nil then
				clearViewportMouse()
				return
			end
			if next(tracker.inside) ~= nil then
				const list = copySet(tracker.inside)
				for _, entry in list do
					if tracker.inside[entry] and entry.root == source then
						leave(tracker, entry)
					end
				end
				returnScratch(list)
			end
			clearMemoFor(source)
		end)
		return { onHeartbeat, onChanged, onEnded, onLastInput, onFocusReleased }
	end
	const onEnded = uis.InputEnded:Connect(handleTouchEnded)
	const onFocusReleased = uis.WindowFocusReleased:Connect(clearViewportMouse)
	return { onHeartbeat, onChanged, onEnded, onLastInput, onFocusReleased }
end

const function matchesHeld(current: InputObject?, input: InputObject): boolean
	if current == nil then
		return false
	elseif input == current then
		return true
	end
	const kind = current.UserInputType
	return kind ~= TOUCH and input.UserInputType == kind and input.KeyCode == current.KeyCode
end

const function retainPressPluginFocus(hub: PressHub, pluginRoot: PluginGui)
	const existing = hub.pluginFocus
	local map: { [any]: { count: number, conn: RBXScriptConnection } }
	if existing ~= nil then
		map = existing
	else
		map = {}
		hub.pluginFocus = map
	end
	const record = map[pluginRoot]
	if record ~= nil then
		record.count += 1
		return
	end
	const conn = tryConnect(pluginRoot, "WindowFocusReleased", function()
		if next(hub.active) == nil then
			return
		end
		const list = copySet(hub.active)
		for _, entry in list do
			if hub.active[entry] and entry.pluginRoot == pluginRoot then
				entry.release()
			end
		end
		returnScratch(list)
	end)
	if conn ~= nil then
		map[pluginRoot] = { count = 1, conn = conn }
	end
end

const function releasePressPluginFocus(hub: PressHub, pluginRoot: PluginGui)
	const map = hub.pluginFocus
	if map == nil then
		return
	end
	const record = map[pluginRoot]
	if record == nil then
		return
	end
	record.count -= 1
	if record.count <= 0 then
		map[pluginRoot] = nil
		record.conn:Disconnect()
	end
end

const function openPressGlobal(hub: PressHub)
	const curEnv = hub.envRef.env
	if curEnv == nil or hub.stops ~= nil then
		return
	end
	if hub.isDefault then
		const stopEnded = Flux.withOwner(nil, function()
			return Input.onInputEnded(function(ended: InputObject)
				if next(hub.active) == nil then
					return
				end
				const list = copySet(hub.active)
				for _, entry in list do
					if hub.active[entry] and matchesHeld(entry.held, ended) then
						entry.release()
					end
				end
				returnScratch(list)
			end)
		end)
		const stopFocus = Flux.withOwner(nil, function()
			return Input.onWindowFocusReleased(function(source: PluginGui?)
				if next(hub.active) == nil then
					return
				end
				const list = copySet(hub.active)
				for _, entry in list do
					if hub.active[entry] and (source == nil or source == entry.pluginRoot) then
						entry.release()
					end
				end
				returnScratch(list)
			end)
		end)
		hub.stops = { stopEnded, stopFocus }
		return
	end
	const stops: { CleanFn } = {}
	const uis = curEnv.UserInputService
	const endedConn: CleanFn = uis.InputEnded:Connect(function(ended: InputObject)
		if next(hub.active) == nil then
			return
		end
		const list = copySet(hub.active)
		for _, entry in list do
			if hub.active[entry] and matchesHeld(entry.held, ended) then
				entry.release()
			end
		end
		returnScratch(list)
	end)
	stops[1] = endedConn
	const focusConn: CleanFn? = tryConnect(uis, "WindowFocusReleased", function()
		if next(hub.active) == nil then
			return
		end
		const list = copySet(hub.active)
		for _, entry in list do
			if hub.active[entry] then
				entry.release()
			end
		end
		returnScratch(list)
	end)
	if focusConn ~= nil then
		stops[#stops + 1] = focusConn
	end
	hub.stops = stops
end

const function openPressMenu(hub: PressHub)
	const curEnv = hub.envRef.env
	if curEnv == nil or hub.menuStop ~= nil then
		return
	end
	const guiService: any = curEnv.GuiService
	if guiService == nil or type(guiService.GetPropertyChangedSignal) ~= "function" then
		return
	end
	const ok, sig = pcall(guiService.GetPropertyChangedSignal, guiService, "MenuIsOpen")
	if not ok or sig == nil then
		return
	end
	hub.menuStop = sig:Connect(function()
		const activeEnv = hub.envRef.env
		if activeEnv == nil or not menuOpen(activeEnv) or next(hub.active) == nil then
			return
		end
		const list = copySet(hub.active)
		for _, entry in list do
			if hub.active[entry] and entry.pluginRoot == nil then
				entry.release()
			end
		end
		returnScratch(list)
	end)
end

const function pressHubAdd(hub: PressHub, entry: PressEntry)
	if hub.active[entry] then
		return
	end
	hub.active[entry] = true
	hub.count += 1
	if hub.count == 1 then
		openPressGlobal(hub)
	end
	if entry.pluginRoot ~= nil then
		if not hub.isDefault then
			retainPressPluginFocus(hub, entry.pluginRoot)
		end
	else
		hub.nonPluginCount += 1
		if hub.nonPluginCount == 1 then
			openPressMenu(hub)
		end
	end
end

const function pressHubRemove(hub: PressHub, entry: PressEntry, prevPlugin: PluginGui?)
	if not hub.active[entry] then
		return
	end
	hub.active[entry] = nil
	hub.count -= 1
	if prevPlugin ~= nil then
		if not hub.isDefault then
			releasePressPluginFocus(hub, prevPlugin)
		end
	else
		hub.nonPluginCount -= 1
		if hub.nonPluginCount <= 0 then
			hub.nonPluginCount = 0
			if hub.menuStop ~= nil then
				hub.menuStop:Disconnect()
				hub.menuStop = nil
			end
		end
	end
	if hub.count <= 0 then
		hub.count = 0
		if hub.stops ~= nil then
			const stops = hub.stops
			hub.stops = nil
			disposeStops(stops)
		end
	end
end

const function dropIdleRegistry(reg: Registry)
	if
		reg.consumers <= 0
		and reg.activate.count == 0
		and reg.selected.count == 0
		and reg.hover.count == 0
		and reg.pressRelease.count == 0
	then
		const e = reg.envRef.env
		if e ~= nil and e ~= engine then
			registries[e] = nil
		end
	end
end

const function registryFor(env: any): Registry
	local registry = registries[env]
	if registry ~= nil then
		return registry
	end

	const envRef: { env: any } = setmetatable({ env = env }, { __mode = "v" }) :: any
	const isDefault = env == engine
	const activate: any = { handlers = {}, count = 0 }
	activate.open = function(): { CleanFn }
		const curEnv = envRef.env
		if curEnv == nil then
			return {}
		end
		if isDefault then
			const stop = Flux.withOwner(nil, function(): CleanFn
				return Input.onInputBegan(function(input: InputObject)
					const activeEnv = envRef.env
					if activeEnv ~= nil and ACTIVATE_KEYS[input.KeyCode] and not Input.isTyping() then
						const target = activeEnv.GuiService.SelectedObject
						if target ~= nil and not menuBlocks(activeEnv, target) then
							dispatch(activate, target, input)
						end
					end
				end)
			end)
			return { stop }
		end
		const userInput = curEnv.UserInputService
		const onInputBegan = userInput.InputBegan:Connect(function(input: InputObject)
			const activeEnv = envRef.env
			if activeEnv ~= nil and ACTIVATE_KEYS[input.KeyCode] and userInput:GetFocusedTextBox() == nil then
				const target = activeEnv.GuiService.SelectedObject
				if target ~= nil and not menuBlocks(activeEnv, target) then
					dispatch(activate, target, input)
				end
			end
		end)
		return { onInputBegan }
	end

	const selected: any = { handlers = {}, count = 0 }
	selected.open = function(): { CleanFn }
		const curEnv = envRef.env
		if curEnv == nil then
			return {}
		end
		const guiService = curEnv.GuiService
		if isDefault then
			selected.last = guiService.SelectedObject
			const stop = Flux.withOwner(nil, function(): CleanFn
				return Input.onSelectedChanged(function(now: GuiObject?, prev: GuiObject?)
					selected.last = now
					dispatch(selected, prev, false)
					dispatch(selected, now, true)
				end)
			end)
			return { stop }
		end
		selected.last = guiService.SelectedObject
		const onSelectedChanged = guiService:GetPropertyChangedSignal("SelectedObject"):Connect(function()
			const now = guiService.SelectedObject
			const last = selected.last
			if now ~= last then
				selected.last = now
				dispatch(selected, last, false)
				dispatch(selected, now, true)
			end
		end)
		return { onSelectedChanged }
	end

	const tracker: any = { envRef = envRef, isDefault = isDefault, inside = {}, world3d = {}, touched = {}, count = 0 }
	tracker.open = function(): { CleanFn }
		return connectTracker(tracker)
	end

	const pressRelease: PressHub = {
		envRef = envRef,
		isDefault = isDefault,
		active = {},
		count = 0,
		nonPluginCount = 0,
		stops = nil,
		menuStop = nil,
		pluginFocus = nil,
	}

	registry = {
		envRef = envRef,
		consumers = 0,
		activate = activate,
		selected = selected,
		hover = tracker,
		pressRelease = pressRelease,
	}
	registries[env] = registry
	return registry
end

const function expose(
	state: Flux.State<boolean>,
	object: Instance,
	onRelease: () -> (),
	reg: Registry?,
	pinEnv: any?
): Flux.Node<boolean>
	if reg ~= nil then
		reg.consumers += 1
	end
	local settled = false
	local stopDestroy: (() -> ())? = nil
	const function settle()
		if settled then
			return
		end
		settled = true
		const stop = stopDestroy
		if stop ~= nil then
			stopDestroy = nil
			const stopFn: () -> () = stop
			stopFn()
		end
		pinEnv = nil
		onRelease()
		if reg ~= nil then
			reg.consumers -= 1
			dropIdleRegistry(reg)
		end
	end
	if (object :: any).Destroying ~= nil then
		stopDestroy = Handles.onDestroying(object, settle)
	end
	state:onDestroy(settle)
	if Flux.getOwner() ~= nil then
		Flux.cleanup(state)
	end
	return state :: Flux.Node<boolean>
end

const function enter(tracker: Tracker, entry: Entry, x: number?, y: number?)
	const root = entryHitRoot(entry)
	if root == nil then
		if entry.root ~= nil then
			leave(tracker, entry)
		end
		const collector = entry3DCollector(entry)
		if
			is3DVisible(entry.object, collector) and not (menuOpen(tracker.envRef.env) and entryPluginGui(entry) == nil)
		then
			enter3D(tracker, entry)
		elseif entry.inWorld3d then
			leave3D(tracker, entry)
		end
		return
	end
	if entry.inWorld3d then
		leave3D(tracker, entry)
	end
	attachRoot(tracker, entry, root)
	if isPluginGui(root) then
		return
	end
	if x ~= nil then
		tracker.x, tracker.y = x, y
	elseif tracker.x == nil then
		const curEnv = tracker.envRef.env
		if curEnv ~= nil then
			const ok, at: any = pcall(curEnv.UserInputService.GetMouseLocation, curEnv.UserInputService)
			if ok and at ~= nil then
				const ix, iy = guiInset(curEnv)
				tracker.x, tracker.y = at.X - ix, at.Y - iy
			end
		end
	end
end

--- @ignore
type ObjectMux = {
	beganConn: RBXScriptConnection?,
	ancestryConn: RBXScriptConnection?,
	b1: ((InputObject) -> ())?,
	b2: ((InputObject) -> ())?,
	bExtra: { (InputObject) -> () }?,
	a1: (() -> ())?,
	a2: (() -> ())?,
	aExtra: { () -> () }?,
	refs: number,
}

const objectMuxes: { [any]: ObjectMux } = setmetatable({} :: any, { __mode = "k" }) :: any

const function acquireMux(events: any): ObjectMux
	local mux = objectMuxes[events]
	if mux == nil then
		const created: ObjectMux = {
			beganConn = nil,
			ancestryConn = nil,
			b1 = nil,
			b2 = nil,
			bExtra = nil,
			a1 = nil,
			a2 = nil,
			aExtra = nil,
			refs = 0,
		}
		objectMuxes[events] = created
		mux = created
	end
	mux.refs += 1
	return mux
end

const function muxAddBegan(events: any, mux: ObjectMux, fn: (InputObject) -> ())
	if mux.beganConn == nil then
		mux.beganConn = events.InputBegan:Connect(function(input: InputObject)
			const f1 = mux.b1
			if f1 ~= nil then
				f1(input)
			end
			const f2 = mux.b2
			if f2 ~= nil then
				f2(input)
			end
			const extra = mux.bExtra
			if extra ~= nil and #extra > 0 then
				const snapshot = table.clone(extra)
				for i = 1, #snapshot do
					const cb = snapshot[i]
					if table.find(extra, cb) ~= nil then
						cb(input)
					end
				end
			end
		end)
	end
	if mux.b1 == nil then
		mux.b1 = fn
	elseif mux.b2 == nil then
		mux.b2 = fn
	else
		local extra = mux.bExtra
		if extra == nil then
			extra = { fn }
			mux.bExtra = extra
		else
			table.insert(extra, fn)
		end
	end
end

const function muxRemoveBegan(mux: ObjectMux, fn: (InputObject) -> ())
	if mux.b1 == fn then
		mux.b1 = nil
	elseif mux.b2 == fn then
		mux.b2 = nil
	elseif mux.bExtra ~= nil then
		const idx = table.find(mux.bExtra, fn)
		if idx ~= nil then
			table.remove(mux.bExtra, idx)
		end
	end
	if mux.b1 == nil and mux.b2 == nil and (mux.bExtra == nil or #mux.bExtra == 0) then
		const conn = mux.beganConn
		if conn ~= nil then
			mux.beganConn = nil
			conn:Disconnect()
		end
	end
end

const function muxAddAncestry(object: any, mux: ObjectMux, fn: () -> ()): boolean
	if mux.ancestryConn == nil then
		mux.ancestryConn = tryConnect(object, "AncestryChanged", function()
			const f1 = mux.a1
			if f1 ~= nil then
				f1()
			end
			const f2 = mux.a2
			if f2 ~= nil then
				f2()
			end
			const extra = mux.aExtra
			if extra ~= nil and #extra > 0 then
				const snapshot = table.clone(extra)
				for i = 1, #snapshot do
					const cb = snapshot[i]
					if table.find(extra, cb) ~= nil then
						cb()
					end
				end
			end
		end)
		if mux.ancestryConn == nil then
			return false
		end
	end
	if mux.a1 == nil then
		mux.a1 = fn
	elseif mux.a2 == nil then
		mux.a2 = fn
	else
		local extra = mux.aExtra
		if extra == nil then
			extra = { fn }
			mux.aExtra = extra
		else
			table.insert(extra, fn)
		end
	end
	return true
end

const function muxRemoveAncestry(mux: ObjectMux, fn: () -> ())
	if mux.a1 == fn then
		mux.a1 = nil
	elseif mux.a2 == fn then
		mux.a2 = nil
	elseif mux.aExtra ~= nil then
		const idx = table.find(mux.aExtra, fn)
		if idx ~= nil then
			table.remove(mux.aExtra, idx)
		end
	end
	if mux.a1 == nil and mux.a2 == nil and (mux.aExtra == nil or #mux.aExtra == 0) then
		const conn = mux.ancestryConn
		if conn ~= nil then
			mux.ancestryConn = nil
			conn:Disconnect()
		end
	end
end

const function releaseMux(events: any, mux: ObjectMux)
	mux.refs -= 1
	if mux.refs <= 0 then
		if mux.beganConn ~= nil then
			mux.beganConn:Disconnect()
			mux.beganConn = nil
		end
		if mux.ancestryConn ~= nil then
			mux.ancestryConn:Disconnect()
			mux.ancestryConn = nil
		end
		if objectMuxes[events] == mux then
			objectMuxes[events] = nil
		end
	end
end

const function _hoverWith(object: GuiObject, env: HoverServices?, options: HoverOptions?): Flux.Node<boolean>
	const within = options ~= nil and options.within == true
	const hovering = Flux.signal(false)
	const events: any = if env ~= nil and env.events ~= nil then env.events(object) else object
	const entry: Entry = { object = object, state = hovering, within = within }
	const reg = if env ~= nil then registryFor(env) else nil
	const tracker = if reg ~= nil then reg.hover else nil

	const function track(input: InputObject)
		const kind = input.UserInputType
		if kind ~= MOUSE_MOVEMENT and kind ~= TOUCH then
			return
		end
		if kind == TOUCH and entry.touch ~= nil and entry.touch ~= input then
			return
		end
		const pos = input.Position
		const blocked = menuOpen(env) and entryPluginGui(entry) == nil
		const hit = entryHitRoot(entry)
		const collector3d = if hit == nil then entry3DCollector(entry) else nil
		const vis3d = collector3d == nil or is3DVisible(object, collector3d)
		const on = not blocked and vis3d and not isClaimedOnRoot(hit, pos.X, pos.Y, object, input, within)
		hovering:set(on)
		if kind == MOUSE_MOVEMENT then
			if tracker ~= nil then
				if hit ~= nil or on then
					enter(tracker, entry, pos.X, pos.Y)
				elseif entry.inWorld3d then
					leave3D(tracker, entry)
				end
			end
		elseif kind == TOUCH then
			if on and entry.touch == nil then
				entry.touch = input
				if tracker ~= nil then
					tracker.touched[entry] = true
					retain(tracker)
				end
			elseif not on and entry.touch ~= nil then
				if tracker ~= nil then
					settleTouch(tracker, entry)
				else
					entry.touch = nil
				end
			end
		end
	end

	const mux = acquireMux(events)
	muxAddBegan(events, mux, track)
	const onChanged: RBXScriptConnection = events.InputChanged:Connect(track)
	const onEnded: RBXScriptConnection = events.InputEnded:Connect(function(input: InputObject)
		const kind = input.UserInputType
		if kind == MOUSE_MOVEMENT then
			if tracker ~= nil then
				leave(tracker, entry)
				leave3D(tracker, entry)
			else
				hovering:set(false)
			end
		elseif kind == TOUCH then
			if entry.touch ~= nil and entry.touch ~= input then
				return
			end
			if tracker ~= nil and entry.touch ~= nil then
				settleTouch(tracker, entry)
			else
				entry.touch = nil
			end
			hovering:set(false)
		end
	end)
	const function onHoverAncestry()
		invalidateEntryCache(entry)
	end
	const hasHoverAncestry = muxAddAncestry(object, mux, onHoverAncestry)
	if hasHoverAncestry then
		entry.hasAncestry = true
	end
	local onEnter: RBXScriptConnection? = nil
	local onLeave: RBXScriptConnection? = nil
	if tracker ~= nil then
		const tracking: Tracker = tracker
		const mouseEnter: any = events.MouseEnter
		const mouseLeave: any = events.MouseLeave
		if mouseEnter ~= nil then
			onEnter = mouseEnter:Connect(function(mx: number?, my: number?)
				const curEnv = tracking.envRef.env
				if curEnv ~= nil and not leavesMouse(curEnv.UserInputService:GetLastInputType()) then
					if entryHitRoot(entry) == nil then
						return
					end
					if mx ~= nil and my ~= nil then
						const ix, iy = guiInset(curEnv)
						enter(tracking, entry, mx - ix, my - iy)
					else
						enter(tracking, entry)
					end
				end
			end) :: RBXScriptConnection
		end
		if mouseLeave ~= nil then
			onLeave = mouseLeave:Connect(function()
				leave(tracking, entry)
				leave3D(tracking, entry)
			end) :: RBXScriptConnection
		end
	end

	return expose(hovering, object, function()
		muxRemoveBegan(mux, track)
		if hasHoverAncestry then
			muxRemoveAncestry(mux, onHoverAncestry)
		end
		releaseMux(events, mux)
		onChanged:Disconnect()
		onEnded:Disconnect()
		const enterConn = onEnter
		if enterConn ~= nil then
			onEnter = nil
			enterConn:Disconnect()
		end
		const leaveConn = onLeave
		if leaveConn ~= nil then
			onLeave = nil
			leaveConn:Disconnect()
		end
		if tracker ~= nil then
			if entry.touch ~= nil then
				settleTouch(tracker, entry)
			end
			leave(tracker, entry)
			leave3D(tracker, entry)
		end
		hovering:set(false)
	end, reg, env)
end

--[[
Returns a caller-owned read-only boolean node that is `true` while a pointer or touch contact is over `object` and
uncovered (`options.within` ignores descendant blockers inside `object`).

[Open Documentation](https://flux.kohl.gg/api/Interact#hover)
]]
const function hover(object: GuiObject, options: HoverOptions?): Flux.Node<boolean>
	return _hoverWith(object, hoverOverride or engineServices(), options)
end

const function useHoverServices(env: HoverServices?): HoverServices?
	const previous = hoverOverride
	hoverOverride = env
	return previous
end

const function _pressWith(object: GuiObject, env: Services?): Flux.Node<boolean>
	const pressed = Flux.signal(false)
	local pluginFocusListener: RBXScriptConnection? = nil
	local hasAncestry = false
	local hitRootResolved = false
	local cachedHitRoot: Instance? = nil
	local pluginGuiResolved = false
	local cachedPluginGui: PluginGui? = nil

	const function pressHitRoot(): Instance?
		if hasAncestry then
			if not hitRootResolved then
				hitRootResolved = true
				cachedHitRoot = hitRoot(object)
			end
			return cachedHitRoot
		end
		return hitRoot(object)
	end

	const function pressPluginGui(): PluginGui?
		if hasAncestry then
			if not pluginGuiResolved then
				pluginGuiResolved = true
				cachedPluginGui = pluginGuiOf(object)
			end
			return cachedPluginGui
		end
		return pluginGuiOf(object)
	end

	const isDefault = env ~= nil and env == engine
	const reg = if env ~= nil then registryFor(env) else nil
	const pressHub = if reg ~= nil then reg.pressRelease else nil

	local entry: PressEntry? = nil
	const function releasePress()
		const pe = entry
		if pe == nil or pe.held == nil then
			return
		end
		pe.held = nil
		const prevPlugin = pe.pluginRoot
		pe.pluginRoot = nil
		if pe.objectReleaseListener ~= nil then
			pe.objectReleaseListener:Disconnect()
			pe.objectReleaseListener = nil
		end
		if pe.stateListener ~= nil then
			pe.stateListener:Disconnect()
			pe.stateListener = nil
		end
		if pluginFocusListener ~= nil then
			pluginFocusListener:Disconnect()
			pluginFocusListener = nil
		end
		if pressHub ~= nil then
			pressHubRemove(pressHub, pe, prevPlugin)
		end
		pressed:set(false)
	end

	const function hold(input: InputObject)
		const initState = (input :: any).UserInputState
		if initState ~= nil and (initState == STATE_END or initState == STATE_CANCEL) then
			return
		end
		local pe = entry
		if pe ~= nil and pe.held ~= nil then
			return
		end
		const pluginRoot = pressPluginGui()
		if menuOpen(env) and pluginRoot == nil then
			return
		end
		if pe == nil then
			const created: PressEntry = {
				held = input,
				pluginRoot = pluginRoot,
				objectReleaseListener = nil,
				stateListener = nil,
				release = releasePress,
			}
			entry = created
			pe = created
		else
			pe.held = input
			pe.pluginRoot = pluginRoot
		end
		const activePe = pe :: PressEntry
		pressed:set(true)
		if pressHub ~= nil then
			pressHubAdd(pressHub, activePe)
		elseif pluginRoot ~= nil then
			pluginFocusListener = tryConnect(pluginRoot, "WindowFocusReleased", releasePress)
		end
		if env == nil or pluginRoot ~= nil then
			activePe.objectReleaseListener = object.InputEnded:Connect(function(ended: InputObject)
				if matchesHeld(activePe.held, ended) then
					releasePress()
				end
			end)
		end
		if type((input :: any).GetPropertyChangedSignal) == "function" then
			activePe.stateListener = tryConnectProperty(input, "UserInputState", function()
				const state = input.UserInputState
				if state == STATE_END or state == STATE_CANCEL then
					releasePress()
				end
			end)
		end
	end

	local syncPluginWatch: (() -> ())? = nil
	local stopPluginWatch: (() -> ())? = nil
	if isDefault then
		syncPluginWatch, stopPluginWatch = PluginHost.watch(object)
	end
	const mux = acquireMux(object)
	local onPressAncestry: (() -> ())? = nil
	if env ~= nil then
		const function invalidatePress()
			hitRootResolved = false
			cachedHitRoot = nil
			pluginGuiResolved = false
			cachedPluginGui = nil
			if syncPluginWatch ~= nil then
				syncPluginWatch()
			end
		end
		if muxAddAncestry(object, mux, invalidatePress) then
			hasAncestry = true
			onPressAncestry = invalidatePress
		end
	end

	const function onPressBegan(input: InputObject)
		const kind = input.UserInputType
		if kind == MOUSE_BUTTON1 or kind == TOUCH then
			const position = input.Position
			const blocked = menuOpen(env) and pressPluginGui() == nil
			if not blocked and not isClaimedOnRoot(pressHitRoot(), position.X, position.Y, object, input, false) then
				hold(input)
			end
		end
	end
	muxAddBegan(object, mux, onPressBegan)
	const hub = if reg ~= nil then reg.activate else nil
	const holdHandler: any = hold
	if hub ~= nil then
		hubAdd(hub, object, holdHandler)
	end

	return expose(pressed, object, function()
		muxRemoveBegan(mux, onPressBegan)
		const ancFn = onPressAncestry
		if ancFn ~= nil then
			onPressAncestry = nil
			muxRemoveAncestry(mux, ancFn)
		end
		releaseMux(object, mux)
		const stopWatch = stopPluginWatch
		if stopWatch ~= nil then
			stopPluginWatch = nil
			syncPluginWatch = nil
			stopWatch()
		end
		if hub ~= nil then
			hubRemove(hub, object, holdHandler)
		end
		releasePress()
	end, reg, env)
end

--[[
Returns a caller-owned read-only boolean node that is `true` while `object` is held down by primary mouse press, touch,
or an activation key (`ButtonA`, `Return`, or `KeypadEnter`) while selected.

[Open Documentation](https://flux.kohl.gg/api/Interact#press)
]]
const function press(object: GuiObject): Flux.Node<boolean>
	return _pressWith(object, engineServices() :: Services?)
end

const function noop() end

const function _selectedWith(object: GuiObject, env: Services?): Flux.Node<boolean>
	if env == nil then
		return expose(Flux.signal(false), object, noop)
	end
	const guiService = env.GuiService
	const isSelected = Flux.signal(guiService.SelectedObject == object)
	const reg = registryFor(env)
	const hub = reg.selected
	const function follow(on: any)
		isSelected:set(on == true)
	end
	hubAdd(hub, object, follow)

	return expose(isSelected, object, function()
		hubRemove(hub, object, follow)
		isSelected:set(false)
	end, reg, env)
end

--[[
Returns a caller-owned read-only boolean node tracking whether `object` is currently `GuiService.SelectedObject`.

[Open Documentation](https://flux.kohl.gg/api/Interact#selected)
]]
const function selected(object: GuiObject): Flux.Node<boolean>
	return _selectedWith(object, engineServices() :: Services?)
end

--[[
Returns a caller-owned read-only boolean node tracking whether `textBox` currently has keyboard focus.

[Open Documentation](https://flux.kohl.gg/api/Interact#focused)
]]
const function focused(textBox: TextBox): Flux.Node<boolean>
	const isFocused = Flux.signal(textBox:IsFocused())
	const onFocused = textBox.Focused:Connect(function()
		isFocused:set(true)
	end)
	const onFocusLost = textBox.FocusLost:Connect(function()
		isFocused:set(false)
	end)
	const connections: { CleanFn } = { onFocused, onFocusLost }

	return expose(isFocused, textBox, function()
		disposeStops(connections)
		table.clear(connections)
		isFocused:set(false)
	end)
end

const function clearStops(bucket: { stops: { CleanFn }?, count: number })
	if bucket.stops ~= nil then
		disposeStops(bucket.stops)
		bucket.stops = nil
	end
	bucket.count = 0
end

const function reset()
	clearMemo()
	table.clear(rootHits)
	hoverOverride = nil
	engine = nil
	for _, reg in registries do
		clearStops(reg.activate)
		table.clear(reg.activate.handlers)
		clearStops(reg.selected)
		table.clear(reg.selected.handlers)
		for entry in reg.hover.inside do
			entry.root = nil
			entry.state:set(false)
		end
		for entry in reg.hover.world3d do
			entry.inWorld3d = nil
			entry.state:set(false)
		end
		for entry in reg.hover.touched do
			entry.touch = nil
			entry.state:set(false)
		end
		clearStops(reg.hover)
		if reg.hover.pluginFocus ~= nil then
			for _, record in reg.hover.pluginFocus do
				disposeStop(record.stop)
			end
			reg.hover.pluginFocus = nil
		end
		table.clear(reg.hover.inside)
		table.clear(reg.hover.world3d)
		table.clear(reg.hover.touched)
		if next(reg.pressRelease.active) ~= nil then
			const list = copySet(reg.pressRelease.active)
			for _, entry in list do
				entry.release()
			end
			returnScratch(list)
		end
		clearStops(reg.pressRelease)
		if reg.pressRelease.menuStop ~= nil then
			reg.pressRelease.menuStop:Disconnect()
			reg.pressRelease.menuStop = nil
		end
		if reg.pressRelease.pluginFocus ~= nil then
			for _, record in reg.pressRelease.pluginFocus do
				record.conn:Disconnect()
			end
			reg.pressRelease.pluginFocus = nil
		end
		table.clear(reg.pressRelease.active)
		reg.pressRelease.nonPluginCount = 0
	end
	table.clear(registries)
	for _, mux in objectMuxes do
		if mux.beganConn ~= nil then
			mux.beganConn:Disconnect()
			mux.beganConn = nil
		end
		if mux.ancestryConn ~= nil then
			mux.ancestryConn:Disconnect()
			mux.ancestryConn = nil
		end
	end
	table.clear(objectMuxes)
end

Testing.register("Interact", {
	reset = reset,
	hoverWith = _hoverWith,
	useHoverServices = useHoverServices,
	useEngine = function(services: any)
		engine = services
	end,
	pressWith = _pressWith,
	selectedWith = _selectedWith,
})

return table.freeze({
	pointIn = pointIn,
	sunk = sunk,
	covered = covered,
	isViewport2D = isViewport2D,

	hover = hover,
	press = press,
	selected = selected,
	focused = focused,
})
