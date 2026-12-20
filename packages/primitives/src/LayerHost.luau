--!strict
--[[
Hosts for floating UI: one `ScreenGui` per category under `PlayerGui`, created on first use with `DisplayOrder` bound
to the layer's base offset plus a 3-bucket stride (`0` content, `1` topbar, `2` overlays).

```luau
const menu = LayerHost.portal("dropdown", Flux.new "Frame" { ... }) -- mounts into the host and follows LayerHost.root
```

Set `LayerHost.root` (or `LayerHost.provide`) to render inside a plugin widget or `SurfaceGui`: hosts become full-size
frames ordered by `ZIndex`, since `LayerCollector`s cannot nest. Hosts scale by `LayerHost.scale` and inset by
`LayerHost.margin` for TV overscan and VR panels; layouts read host dimensions in unscaled offset units via
`Geometry.measure`, and screen positions divide by `Geometry.scaleOf(parent)`.

[Open Documentation](https://flux.kohl.gg/guide/packages/primitives)
]]

const Flux = require("./Flux")
const Geometry = require("./Geometry")
const Handles = require("./Handles")
const PluginHost = require("./PluginHost")
const Testing = require("./Testing")

const warn: (string) -> () = (warn :: any) or print

const Enum = Flux.Compat.Enum
const UDim2 = Flux.Compat.UDim2
const Vector2 = Flux.Compat.Vector2

--[[
Named Z-order tier accepted by `LayerHost.get`, `LayerHost.portal`, and `LayerHost.backdrop`.

[Open Documentation](https://flux.kohl.gg/api/LayerHost#layername)
]]
export type LayerName =
	| "base"
	| "sticky"
	| "window"
	| "dropdown"
	| "topbar"
	| "scrim"
	| "modal"
	| "popover"
	| "toast"
	| "tooltip"
	| "drag"

--[[
Options passed to `LayerHost.get` and `LayerHost.portal`.

[Open Documentation](https://flux.kohl.gg/api/LayerHost#options)
]]
export type Options = {
	--[[
	Base `DisplayOrder` / `ZIndex` offset added to the layer's tier offset. When targeting a `BasePlayerGui`,
	`LayerHost` creates up to 3 `ScreenGui` collectors at `DisplayOrder = base`, `base + 1`, and `base + 2` (content,
	topbar, overlays), so separate host groups should space `base` by at least `3`.

	[Open Documentation](https://flux.kohl.gg/api/LayerHost#options)
	]]
	base: Flux.Reactive<number>?,
	--[[
	Safe-area screen insets mode overriding `LayerHost.insets` for this host.

	[Open Documentation](https://flux.kohl.gg/api/LayerHost#options)
	]]
	insets: Enum.ScreenInsets?,
}

--[[
Edge inset distances in pixels (`left`, `top`, `right`, `bottom`).

[Open Documentation](https://flux.kohl.gg/api/LayerHost#edges)
]]
export type Edges = { left: number, top: number, right: number, bottom: number }

--[[
Scoped options passed to `LayerHost.provide`.

[Open Documentation](https://flux.kohl.gg/api/LayerHost#provideoptions)
]]
export type ProvideOptions = {
	--[[
	Scoped base order override active within the `provide` callback.

	[Open Documentation](https://flux.kohl.gg/api/LayerHost#provideoptions)
	]]
	base: Flux.Reactive<number>?,
}

--[[
Reserved edge padding in pixels set on `LayerHost.reserve`.

[Open Documentation](https://flux.kohl.gg/api/LayerHost#reserve)
]]
export type Reserve = { top: number, bottom: number, left: number, right: number }

--[[
Full-bleed frame position, size, and inset margin emitted by `LayerHost.fill`.

[Open Documentation](https://flux.kohl.gg/api/LayerHost#fill)
]]
export type Fill = { position: UDim2, size: UDim2, inset: number }

--[[
Topbar-aware fullscreen viewport bounds returned by `LayerHost.fullscreenBounds`.

[Open Documentation](https://flux.kohl.gg/api/LayerHost#fullscreenbounds)
]]
export type FullscreenBounds = {
	read position: Vector2,
	read size: Vector2,
	read topbarHeight: number,
	read topbarLeft: number,
	read topbarRight: number,
}

const LAYERS: { [LayerName]: number } = table.freeze({
	base = 0,
	sticky = 10,
	window = 50,
	dropdown = 100,
	topbar = 180,
	scrim = 190,
	modal = 200,
	popover = 300,
	toast = 400,
	tooltip = 500,
	drag = 600,
}) :: { [LayerName]: number }

const LayerHost = {
	--[[
	Frozen map from `LayerName` to its relative order offset (`base = 0` through `drag = 600`).

	[Open Documentation](https://flux.kohl.gg/api/LayerHost#layers)
	]]
	LAYERS = LAYERS :: { [LayerName]: number },
}

--[[
Global root `Instance` where hosts are created (`nil` uses the local player's `PlayerGui`).

[Open Documentation](https://flux.kohl.gg/api/LayerHost#root)
]]
LayerHost.root = Flux.withOwner(nil, function(): Flux.State<Instance?>
	return Flux.signal(nil :: Instance?)
end) :: Flux.State<Instance?>

-- Scoped root override for embedded surfaces such as Studio `DockWidgetPluginGui`s or `SurfaceGui`s.
const RootContext: Flux.Context<Instance?> = Flux.context(nil :: Instance?)

-- Scoped base order override (e.g. a design system's theme layerBase).
const BaseContext: Flux.Context<Flux.Reactive<number>?> = Flux.context(nil :: Flux.Reactive<number>?)

const function provideWithArgs<T, R..., A...>(ctx: Flux.Context<T>, value: T, fn: (A...) -> R..., ...: A...): R...
	if select("#", ...) == 0 then
		return ctx:provide(value, fn :: () -> R...)
	end
	const args = (table.pack :: (...any) -> { n: number, [number]: any })(...)
	return ctx:provide(value, function(): R...
		return (fn :: any)(table.unpack(args, 1, args.n))
	end)
end

--[[
Provides a scoped host `root` (and optional `base` order) while calling `fn(...)`, then restores the previous context
values.

[Open Documentation](https://flux.kohl.gg/api/LayerHost#provide)
]]
function LayerHost.provide<R..., A...>(root: Instance?, fn: (A...) -> R..., options: ProvideOptions?, ...: A...): R...
	const base = if options ~= nil then options.base else nil
	if base == nil then
		return provideWithArgs(RootContext, root, fn, ...)
	end
	if select("#", ...) == 0 then
		return RootContext:provide(root, function(): R...
			return BaseContext:provide(base, fn :: () -> R...)
		end)
	end
	const args = (table.pack :: (...any) -> { n: number, [number]: any })(...)
	return RootContext:provide(root, function(): R...
		return BaseContext:provide(base, function(): R...
			return (fn :: any)(table.unpack(args, 1, args.n))
		end)
	end)
end

--[[
Returns the currently scoped host root from `LayerHost.provide`, or `nil` when none is active.

[Open Documentation](https://flux.kohl.gg/api/LayerHost#scopedroot)
]]
function LayerHost.scopedRoot(): Instance?
	return RootContext:get()
end

--[[
Returns the active host root: the innermost `LayerHost.provide` root if present, otherwise `LayerHost.root:get()`.

[Open Documentation](https://flux.kohl.gg/api/LayerHost#currentroot)
]]
function LayerHost.currentRoot(): Instance?
	return RootContext:get() or LayerHost.root:get()
end

--[[
Provides a scoped base order offset `base` while calling `fn(...)`, then restores the previous base context.

[Open Documentation](https://flux.kohl.gg/api/LayerHost#providebase)
]]
function LayerHost.provideBase<R..., A...>(base: Flux.Reactive<number>, fn: (A...) -> R..., ...: A...): R...
	return provideWithArgs(BaseContext, base, fn, ...)
end

--[[
Returns the currently scoped base order source from `LayerHost.provide` or `LayerHost.provideBase`.

[Open Documentation](https://flux.kohl.gg/api/LayerHost#currentbase)
]]
function LayerHost.currentBase(): Flux.Reactive<number>?
	return BaseContext:get()
end

local topbarNode: Flux.Node<Rect>? = nil
const function safeGuiInset(guiService: GuiService): Vector2
	const ok, corner = pcall(guiService.GetGuiInset, guiService)
	return if ok and corner ~= nil then corner else Vector2.zero
end

--[[
Returns `(freeRect, guiOrigin)` for Roblox's topbar where layers render: `GuiService.TopbarInset` (or `nil` in VR or
when absent) and the top-left `GuiInset` origin. Under a custom root, returns the scoped display override's topbar
relative to the root's corner.

[Open Documentation](https://flux.kohl.gg/api/LayerHost#topbar)
]]
function LayerHost.topbar(): (Rect?, Vector2)
	const root = LayerHost.currentRoot()
	if root ~= nil then
		const display = Testing.currentDisplay()
		const inset = if display ~= nil then display.topbar else nil
		const origin = if inset ~= nil and root:IsA("GuiBase2d")
			then -(root :: GuiBase2d).AbsolutePosition
			else Vector2.zero
		return inset, origin
	end
	if game == nil then
		return nil, Vector2.zero
	end
	const GuiService = game:GetService("GuiService")
	-- VR: Roblox's buttons are on its bar below the GUI's panel, and `TopbarInset` isn't in the GUI's pixels.
	if Flux.Responsive.platform:get() == "vr" then
		return nil, safeGuiInset(GuiService)
	end
	if topbarNode == nil then
		topbarNode = Flux.withOwner(nil, function(): Flux.Node<Rect>
			return Flux.property(GuiService, "TopbarInset")
		end)
	end
	const inset = (topbarNode :: Flux.Node<Rect>):get()
	const corner = safeGuiInset(GuiService)
	return if inset.Width > 0 and inset.Height > 0 then inset else nil, corner
end

--- @ignore
type RootViewportEntry = {
	node: Flux.Node<Vector2>,
	stop: () -> (),
	destroy: () -> (),
}
const rootViewports: { [Instance]: RootViewportEntry } = {}

const function rootViewportNode(root: Instance): Flux.Node<Vector2>?
	const existing = rootViewports[root]
	if existing ~= nil then
		return existing.node
	end
	const isA = (root :: any).IsA
	if type(isA) ~= "function" then
		return nil
	end
	const node: Flux.Node<Vector2> = Flux.untrack(function(): Flux.Node<Vector2>
		return Flux.withOwner(nil, function(): Flux.Node<Vector2>
			if root:IsA("GuiBase2d") and (root :: any).AbsoluteSize ~= nil then
				return Geometry.measure(root)
			end
			return Geometry.viewport(root)
		end)
	end)
	local entry: RootViewportEntry
	local cleaned = false
	const function cleanupEntry()
		if cleaned then
			return
		end
		cleaned = true
		if rootViewports[root] == entry then
			rootViewports[root] = nil
		end
		entry.stop()
		node:Destroy()
	end
	const stop = Handles.onDestroying(root, cleanupEntry)
	entry = { node = node, stop = stop, destroy = cleanupEntry }
	rootViewports[root] = entry
	return node
end

const function fullscreenViewport(root: Instance?): Vector2
	if root ~= nil then
		const node = rootViewportNode(root)
		if node ~= nil then
			const size = node:get()
			if size ~= nil then
				return size
			end
		end
	end
	return Flux.Responsive.viewport:get() or Vector2.zero
end

--[[
Computes fullscreen overlay bounds in `LayerHost`'s `ScreenInsets.None` host coordinates (`position = Vector2.zero`,
`size` matching the active host viewport or custom `LayerHost.root`) while reporting the left/right CoreGui button
clearance (`topbarLeft`, `topbarRight`) and effective `topbarHeight` (clamped to at least `minTopbarHeight`, default
`44`).

[Open Documentation](https://flux.kohl.gg/api/LayerHost#fullscreenbounds-1)
]]
function LayerHost.fullscreenBounds(minTopbarHeight: number?): FullscreenBounds
	const root = LayerHost.currentRoot()
	const vp = fullscreenViewport(root)
	const free, origin = LayerHost.topbar()
	const minH = minTopbarHeight or 44
	const fullW = math.max(1, vp.X)
	const fullH = math.max(1, vp.Y)
	local topbarH = math.max(minH, origin.Y)
	local topbarL = 0
	local topbarR = 0
	if free ~= nil then
		topbarH = math.max(minH, free.Height)
		topbarL = math.max(0, free.Min.X)
		topbarR = math.max(0, fullW - free.Max.X)
	end
	return table.freeze({
		position = Vector2.zero,
		size = Vector2.new(fullW, fullH),
		topbarHeight = topbarH,
		topbarLeft = topbarL,
		topbarRight = topbarR,
	})
end

--[[
Writable signal controlling the default `Enum.ScreenInsets` mode applied to non-modal host frames (defaults to
`Enum.ScreenInsets.CoreUISafeInsets`).

[Open Documentation](https://flux.kohl.gg/api/LayerHost#insets)
]]
LayerHost.insets = Flux.withOwner(nil, function(): Flux.State<Enum.ScreenInsets>
	return Flux.signal((if Enum ~= nil then Enum.ScreenInsets.CoreUISafeInsets else nil) :: any)
end) :: Flux.State<Enum.ScreenInsets>

const NO_RESERVE: Reserve = table.freeze({ top = 0, bottom = 0, left = 0, right = 0 }) :: any
--[[
Writable signal specifying minimum reserved pixel insets (`top`, `bottom`, `left`, `right`) applied to non-modal,
non-topbar host frames.

[Open Documentation](https://flux.kohl.gg/api/LayerHost#reserve-1)
]]
LayerHost.reserve = Flux.withOwner(nil, function(): Flux.State<Reserve>
	return Flux.signal(NO_RESERVE, function(a: Reserve, b: Reserve): boolean
		return a.top == b.top and a.bottom == b.bottom and a.left == b.left and a.right == b.right
	end)
end) :: Flux.State<Reserve>

const TV_SAFE = 0.05
const VR_SAFE = 0.05
const TV_LAYOUT_WIDTH, TV_LAYOUT_HEIGHT = 1280, 720

--[[
Read-only node returning the overscan safe-area fraction (`0.05` on `"console"` and `"vr"`, `0` elsewhere).

[Open Documentation](https://flux.kohl.gg/api/LayerHost#margin)
]]
LayerHost.margin = Flux.withOwner(nil, function(): Flux.Node<number>
	return Flux.computed(function(): number
		const platform = Flux.Responsive.platform:get()
		return if platform == "console" then TV_SAFE elseif platform == "vr" then VR_SAFE else 0
	end)
end) :: Flux.Node<number>

const scaleOverride = Flux.withOwner(nil, function(): Flux.State<number?>
	return Flux.signal(nil :: number?)
end)

--[[
Read-only node returning the `UIScale` factor applied to host frames (scales up from `1280x720` safe bounds on console;
`1` elsewhere).

[Open Documentation](https://flux.kohl.gg/api/LayerHost#scale)
]]
LayerHost.scale = Flux.withOwner(nil, function(): Flux.Node<number>
	return Flux.computed(function(): number
		const ov = scaleOverride:get()
		if ov ~= nil then
			return ov
		end
		if Flux.Responsive.platform:get() ~= "console" then
			return 1
		end
		const viewport = Flux.Responsive.viewport:get()
		const safe = 1 - 2 * TV_SAFE
		return math.max(1, math.min(viewport.X * safe / TV_LAYOUT_WIDTH, viewport.Y * safe / TV_LAYOUT_HEIGHT))
	end)
end) :: Flux.Node<number>

Geometry.bindScale(LayerHost.scale)

const function viewportForRoot(root: Instance): Flux.Node<Vector2>
	const isA = (root :: any).IsA
	if type(isA) == "function" and root:IsA("GuiBase2d") then
		return Geometry.measure(root)
	end
	return Geometry.viewport(root)
end

--[[
Returns a caller-owned node tracking the unscaled viewport size of `target` (defaulting to `LayerHost.currentRoot()` or
`Flux.Responsive.viewport`).

[Open Documentation](https://flux.kohl.gg/api/LayerHost#viewport)
]]
function LayerHost.viewport(target: Instance?): Flux.Node<Vector2>
	if target ~= nil then
		return Geometry.viewport(target)
	end
	const scoped = LayerHost.scopedRoot()
	if scoped ~= nil then
		return viewportForRoot(scoped)
	end
	local trackedRoot: Instance? = nil
	local inner: Flux.Node<Vector2>? = nil
	const node = Flux.computed(function(): Vector2
		const root = LayerHost.root:get()
		if root ~= trackedRoot then
			const prev = inner
			trackedRoot = root
			inner = if root ~= nil
				then Flux.untrack(function(): Flux.Node<Vector2>
					return Flux.withOwner(nil, function(): Flux.Node<Vector2>
						return viewportForRoot(root)
					end)
				end)
				else nil
			if prev ~= nil then
				prev:Destroy()
			end
		end
		if inner ~= nil then
			return inner:get()
		end
		return Flux.Responsive.viewport:get()
	end)
	node:onDestroy(function()
		trackedRoot = nil
		const prev = inner
		inner = nil
		if prev ~= nil then
			prev:Destroy()
		end
	end)
	return node
end

-- root → baseNum → layerKey → host
const hosts: { [Instance]: { [number]: { [string]: Frame } } } = Handles.new() :: any
const isHost = Handles.new<<Instance, boolean>>()
const pinned = Handles.new<<Instance, boolean>>()
const ownGui = Handles.new<<Instance, boolean>>()
const collectors: { [Instance]: { [number]: { [string]: ScreenGui } } } = Handles.new() :: any
const warned = Handles.new<<Instance, boolean>>()
const pluginWatches = Handles.new<<Instance, () -> ()>>()
const activePortalHosts: { [Instance]: number } = {}

local playerGuiSignal: Flux.State<Instance?>? = nil
local playerGuiConn: RBXScriptConnection? = nil
local playerGuiWatched: Player? = nil

const function clearPlayerGuiWatch()
	if playerGuiConn ~= nil then
		playerGuiConn:Disconnect()
		playerGuiConn = nil
	end
	playerGuiWatched = nil
end

const function readPlayerGuiReactive(): Instance?
	const player = if game ~= nil then game:GetService("Players").LocalPlayer else nil
	if player == nil then
		return nil
	end
	const existing = player:FindFirstChildOfClass("PlayerGui")
	if existing ~= nil then
		clearPlayerGuiWatch()
		return existing
	end
	if playerGuiSignal == nil then
		playerGuiSignal = Flux.withOwner(nil, function(): Flux.State<Instance?>
			return Flux.signal(nil :: Instance?)
		end)
	end
	if playerGuiWatched ~= player then
		clearPlayerGuiWatch()
		playerGuiWatched = player
		playerGuiConn = player.ChildAdded:Connect(function(child: Instance)
			if child:IsA("PlayerGui") then
				clearPlayerGuiWatch()
				if playerGuiSignal ~= nil then
					playerGuiSignal:set(child)
				end
			end
		end)
	end
	return (playerGuiSignal :: Flux.State<Instance?>):get()
end

const function playerGui(): Instance
	const player = game:GetService("Players").LocalPlayer
	if not player then
		error("[FluxPrimitives] LayerHost: needs a LocalPlayer or a LayerHost.root", 4)
	end
	const existing = player:FindFirstChildOfClass("PlayerGui")
	if existing ~= nil then
		return existing
	end
	if Flux.getOwner() ~= nil or Flux.isTracking() or not coroutine.isyieldable() then
		error(
			"[FluxPrimitives] LayerHost: PlayerGui is not ready yet; use LayerHost.portal or set LayerHost.root inside reactive scopes",
			4
		)
	end
	return player:WaitForChild("PlayerGui")
end

const function resolveBase(explicit: Flux.Reactive<number>?): Flux.Reactive<number>?
	return if explicit ~= nil then explicit else BaseContext:get()
end

const function readBase(source: Flux.Reactive<number>?): (boolean, number)
	if source == nil then
		return true, 0
	elseif type(source) == "number" then
		return true, source
	end
	const ok, value = pcall(Flux.read, source)
	if ok and type(value) == "number" then
		return true, value
	end
	return false, 0
end

const function isBasePlayerGui(root: Instance): boolean
	const isA = (root :: any).IsA
	if type(isA) ~= "function" then
		return false
	end
	const ok, result = pcall(isA, root, "BasePlayerGui")
	return ok and result == true
end

const function prunePluginWatch(root: Instance)
	if hosts[root] == nil and collectors[root] == nil then
		const stop = pluginWatches[root]
		if stop ~= nil then
			stop()
		end
	end
end

const function removeHostEntry(root: Instance, baseNum: number, key: string, host: Instance)
	const byBase = hosts[root]
	if byBase ~= nil then
		const byLayer = byBase[baseNum]
		if byLayer ~= nil and byLayer[key] == host then
			byLayer[key] = nil
			if next(byLayer) == nil then
				byBase[baseNum] = nil
			end
			if next(byBase) == nil then
				hosts[root] = nil :: any
			end
		end
	end
end

const function watchCustomRoot(root: Instance)
	if not isBasePlayerGui(root) and pluginWatches[root] == nil then
		const syncPlugin, stopPlugin = PluginHost.watch(root)
		local ancestryConn: any = nil
		const okAncestry, connOrErr = pcall(function()
			const ancestrySig = (root :: any).AncestryChanged
			return if ancestrySig ~= nil then ancestrySig:Connect(syncPlugin) else nil
		end)
		if okAncestry then
			ancestryConn = connOrErr
		end
		local destroyingConn: any = nil
		local stopped = false
		const function stop()
			if stopped then
				return
			end
			stopped = true
			pluginWatches[root] = nil
			if ancestryConn ~= nil then
				ancestryConn:Disconnect()
				ancestryConn = nil
			end
			if destroyingConn ~= nil then
				destroyingConn:Disconnect()
				destroyingConn = nil
			end
			stopPlugin()
		end
		const okDestroy, destroyConn = pcall(function()
			const destroySig = (root :: any).Destroying
			if destroySig ~= nil then
				const onceFn: any = destroySig.Once
				return if type(onceFn) == "function"
					then (onceFn :: (any, () -> ()) -> any)(destroySig, stop)
					else destroySig:Connect(stop)
			end
			return nil
		end)
		if okDestroy then
			destroyingConn = destroyConn
		end
		pluginWatches[root] = stop
	end
end

const function collector(root: Instance, layer: string, baseNum: number): ScreenGui
	local byBase = collectors[root]
	if not byBase then
		byBase = {}
		collectors[root] = byBase
	end
	local group = byBase[baseNum]
	if not group then
		group = {}
		byBase[baseNum] = group
	end
	const category = if layer == "topbar"
		then "topbar"
		elseif
			layer == "scrim"
			or layer == "modal"
			or layer == "popover"
			or layer == "toast"
			or layer == "tooltip"
			or layer == "drag"
		then "overlays"
		else "content"
	-- Native VR projects collectors onto a world panel; keep one Sibling collector in VR so ZIndex orders cleanly.
	const kind = if (category == "content" or category == "topbar") and Flux.Responsive.platform:peek() == "vr"
		then "overlays"
		else category
	local gui = group[kind]
	if gui and gui.Parent ~= nil then
		gui.Enabled = true
		return gui
	end
	gui = Flux.new "ScreenGui" {
		Name = if kind == "topbar"
			then "FluxPrimitives.topbar"
			elseif kind == "content" then "FluxPrimitives.Surface"
			else "FluxPrimitives",
		DisplayOrder = baseNum + (if kind == "topbar" then 1 elseif kind == "overlays" then 2 else 0),
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		ResetOnSpawn = false,
		ScreenInsets = (if kind ~= "topbar"
			then Enum.ScreenInsets.None
			else function(): Enum.ScreenInsets
				return if Flux.Responsive.platform:get() == "vr"
					then Enum.ScreenInsets.DeviceSafeInsets
					else Enum.ScreenInsets.TopbarSafeInsets
			end) :: Flux.PropValue<Enum.ScreenInsets>,
		SafeAreaCompatibility = Enum.SafeAreaCompatibility.None,
		ClipToDeviceSafeArea = false,
		Parent = root,
	} :: ScreenGui
	ownGui[gui] = true
	group[kind] = gui
	return gui
end

const function pruneCollector(root: Instance, gui: ScreenGui)
	ownGui[gui] = nil
	const byBase = collectors[root]
	if byBase ~= nil then
		for baseNum, group in byBase do
			for kind, candidate in group do
				if candidate == gui then
					group[kind] = nil
				end
			end
			if next(group) == nil then
				byBase[baseNum] = nil
			end
		end
		if next(byBase) == nil then
			collectors[root] = nil :: any
		end
	end
	gui.Enabled = false
	gui:Destroy()
end

--- @ignore
type Canvas = {
	frame: Frame,
	layer: string,
	custom: boolean,
	gui: ScreenGui?,
	baseNum: number,
	scale: UIScale?,
	backdrop: boolean?,
	insets: Enum.ScreenInsets?,
	display: Flux.Reactive<Testing.DisplayOverride?>?,
	displayWatch: Flux.Node<nil>?,
	dead: boolean?,
}
local canvases: { Canvas } = {}
local placingAll = false

const function place(entry: Canvas)
	if entry.backdrop then
		return
	end
	const frame = entry.frame
	if frame.Parent == nil then
		return
	end
	const modal = entry.layer == "modal"
	const native = entry.layer == "topbar"
	const margin = if modal or native then 0 else LayerHost.margin:peek()
	const reserve = if modal or native then NO_RESERVE else LayerHost.reserve:peek()
	const insets = entry.insets or LayerHost.insets:peek()
	const display: Testing.DisplayOverride? = if entry.custom
			and not modal
			and entry.display ~= nil
		then Flux.untrack(function(): Testing.DisplayOverride?
			return Flux.read(entry.display :: Flux.Reactive<Testing.DisplayOverride?>)
		end)
		else nil
	const safe: Edges = if display ~= nil and display.safe ~= nil then display.safe else NO_RESERVE
	local top = safe.top
	if display ~= nil and display.topbarHeight ~= nil and insets == Enum.ScreenInsets.CoreUISafeInsets then
		top = math.max(top, display.topbarHeight)
	end
	local left, right, bottom = safe.left, safe.right, safe.bottom
	if entry.gui ~= nil and not modal and insets ~= nil and (not native or Flux.Responsive.platform:peek() == "vr") then
		const service = game:GetService("GuiService")
		const okFull, full = pcall(service.GetInsetArea, service, Enum.ScreenInsets.None)
		const okArea, area =
			pcall(service.GetInsetArea, service, if native then Enum.ScreenInsets.DeviceSafeInsets else insets)
		if okFull and okArea and full ~= nil and area ~= nil then
			left = math.max(area.Min.X - full.Min.X, 0)
			top = math.max(area.Min.Y - full.Min.Y, 0)
			right = math.max(full.Max.X - area.Max.X, 0)
			bottom = math.max(full.Max.Y - area.Max.Y, 0)
		end
	end
	if reserve ~= NO_RESERVE then
		const parent = frame.Parent
		const area = if parent and parent:IsA("GuiBase2d") then parent.AbsoluteSize else Vector2.zero
		const across, down = margin * area.X, margin * area.Y
		left = math.max(left, reserve.left - across)
		right = math.max(right, reserve.right - across)
		top = math.max(top, reserve.top - down)
		bottom = math.max(bottom, reserve.bottom - down)
	end
	const scale = if native then 1 else LayerHost.scale:peek()
	frame.Position = UDim2.new(margin, left, margin, top)
	const side = (1 - 2 * margin) / scale
	frame.Size = UDim2.new(side, -(left + right) / scale, side, -(top + bottom) / scale)
	local uiScale = entry.scale
	if scale ~= 1 then
		if uiScale == nil or uiScale.Parent ~= frame then
			uiScale = Instance.new("UIScale")
			entry.scale = uiScale
		end
		const own = uiScale :: UIScale
		own.Scale = scale
		own.Parent = frame
	elseif uiScale ~= nil then
		uiScale:Destroy()
		entry.scale = nil
	end
end

local placing: Flux.Node<nil>? = nil
const function placeAll()
	placingAll = true
	const snapshot = table.clone(canvases)
	const live: { Canvas } = {}
	for _, entry in snapshot do
		if not entry.dead and entry.frame.Parent ~= nil then
			const previous = entry.gui
			const root = if previous then previous.Parent else nil
			if previous and root and entry.frame.Parent == previous then
				const current = Flux.withOwner(nil, function(): ScreenGui
					return collector(root, entry.layer, entry.baseNum)
				end)
				if current ~= previous then
					entry.frame.Parent = current
					entry.gui = current
					if #previous:GetChildren() == 0 then
						pruneCollector(root, previous)
					end
				end
			end
			place(entry)
			table.insert(live, entry)
		else
			if entry.displayWatch ~= nil then
				entry.displayWatch:Destroy()
				entry.displayWatch = nil
			end
		end
	end
	placingAll = false
	canvases = live
	Geometry.sync()
end

const function follow()
	if placing ~= nil or game == nil then
		return
	end
	placing = Flux.withOwner(nil, function(): Flux.Node<nil>
		return Flux.effect(Flux.on({
			Flux.Responsive.platform :: any,
			LayerHost.insets,
			LayerHost.reserve,
			LayerHost.margin,
			LayerHost.scale,
			LayerHost.root,
			Flux.Responsive.viewport,
			LayerHost.topbar,
		}, function()
			placeAll()
		end))
	end)
end

const function watchHostDestroy(frame: Frame, entry: Canvas, root: Instance, baseNum: number, key: string)
	const destroySig = (frame :: any).Destroying
	if destroySig == nil then
		return
	end
	const function onDestroy()
		entry.dead = true
		if entry.displayWatch ~= nil then
			entry.displayWatch:Destroy()
			entry.displayWatch = nil
		end
		isHost[frame] = nil
		pinned[frame] = nil
		activePortalHosts[frame] = nil
		removeHostEntry(root, baseNum, key, frame)
		prunePluginWatch(root)
		if not placingAll then
			const idx = table.find(canvases, entry)
			if idx ~= nil then
				table.remove(canvases, idx)
			end
		end
	end
	const onceFn: any = destroySig.Once
	if type(onceFn) == "function" then
		(onceFn :: (any, () -> ()) -> any)(destroySig, onDestroy)
	else
		destroySig:Connect(onDestroy)
	end
end

const function canvas(
	layer: LayerName,
	props: { [any]: any },
	custom: boolean?,
	gui: ScreenGui?,
	insets: Enum.ScreenInsets?,
	baseNum: number,
	root: Instance,
	key: string,
	displayOverride: Flux.Reactive<Testing.DisplayOverride?>?
): Frame
	const frame = Flux.new "Frame" {
		{ BackgroundTransparency = 1, BorderSizePixel = 0 },
		props,
	} :: Frame
	isHost[frame] = true
	const displaySource = if custom then (displayOverride or Testing.currentDisplaySource()) else nil
	const entry: Canvas = {
		frame = frame,
		layer = layer,
		custom = custom == true,
		gui = gui,
		insets = insets,
		baseNum = baseNum,
		display = displaySource,
		displayWatch = nil,
	}
	if custom and displaySource ~= nil and Flux.isReactive(displaySource) then
		local initialized = false
		entry.displayWatch = Flux.withOwner(nil, function(): Flux.Node<nil>
			return Flux.effect(function()
				Flux.read(displaySource :: any)
				if not initialized then
					initialized = true
					return
				end
				place(entry)
				Geometry.sync()
			end)
		end)
	end
	watchHostDestroy(frame, entry, root, baseNum, key)
	table.insert(canvases, entry)
	place(entry)
	follow()
	return frame
end

--[[
Read-only node computing full-bleed `position`, `size`, and `inset` compensation for backdrop frames inside an inset
console host.

[Open Documentation](https://flux.kohl.gg/api/LayerHost#fill-1)
]]
LayerHost.fill = Flux.withOwner(nil, function(): Flux.Node<Fill>
	return Flux.computed(function(): Fill
		const margin = if Flux.Responsive.platform:get() == "console" then LayerHost.margin:get() else 0
		if margin <= 0 then
			return { position = UDim2.new(), size = UDim2.fromScale(1, 1), inset = 0 }
		end
		const side = 1 - 2 * margin
		return {
			position = UDim2.fromScale(-margin / side, -margin / side),
			size = UDim2.fromScale(1 / side, 1 / side),
			inset = margin,
		}
	end)
end) :: Flux.Node<Fill>

const function warnGlobal(root: Instance)
	if game == nil then
		return
	end
	const found = if root:IsA("LayerCollector") then root else root:FindFirstAncestorWhichIsA("LayerCollector")
	if found == nil or warned[found] then
		return
	end
	if (found :: any).ZIndexBehavior == Enum.ZIndexBehavior.Global then
		warned[found] = true
		warn(
			`[FluxPrimitives] LayerHost.root is inside {found:GetFullName()}, whose ZIndexBehavior is Global: page content `
				.. "will paint over dialogs, drawers, and scrims. Set its ZIndexBehavior to Sibling."
		)
	end
end

const function createHost(
	root: Instance,
	layer: LayerName,
	baseNum: number,
	insets: Enum.ScreenInsets?,
	errorLevel: number
): Frame
	const layerOrder = LAYERS[layer]
	if layerOrder == nil then
		error(`[FluxPrimitives] LayerHost: unknown layer "{layer}"`, errorLevel)
	end
	const isCustom = not root:IsA("BasePlayerGui")
	const displaySource = if isCustom then Testing.currentDisplaySource() else nil
	if isCustom then
		warnGlobal(root)
		watchCustomRoot(root)
	end
	return Flux.withOwner(nil, function(): Frame
		const order = baseNum + layerOrder
		const key = if insets then `{layer}.{insets.Name}` else layer
		if not isCustom then
			const gui = collector(root, layer, baseNum)
			return canvas(
				layer,
				{ Name = `FluxPrimitives.{layer}`, ZIndex = order, Parent = gui },
				false,
				gui,
				insets,
				baseNum,
				root,
				key,
				nil
			)
		end
		return canvas(layer, {
			Name = if insets then `FluxPrimitives.{layer}.{insets.Name}` else `FluxPrimitives.{layer}`,
			ZIndex = order,
			Parent = root,
		}, true, nil, insets, baseNum, root, key, displaySource)
	end)
end

const function createBackdrop(root: Instance, layer: LayerName, baseNum: number): Frame
	const layerOrder = LAYERS[layer]
	if layerOrder == nil then
		error(`[FluxPrimitives] LayerHost: unknown layer "{layer}"`, 3)
	end
	if not root:IsA("BasePlayerGui") then
		watchCustomRoot(root)
	end
	return Flux.withOwner(nil, function(): Frame
		const below = baseNum + layerOrder - 1
		const custom = not root:IsA("BasePlayerGui")
		const gui = if custom then nil else collector(root, layer, baseNum)
		const frame = Flux.new "Frame" {
			Name = `FluxPrimitives.{layer}.Backdrop`,
			ZIndex = below,
			Size = UDim2.fromScale(1, 1),
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			Parent = gui or root,
		} :: Frame
		isHost[frame] = true
		const entry: Canvas = {
			frame = frame,
			layer = layer,
			custom = custom,
			backdrop = true,
			gui = gui,
			baseNum = baseNum,
		}
		watchHostDestroy(frame, entry, root, baseNum, `{layer}.backdrop`)
		table.insert(canvases, entry)
		follow()
		return frame
	end)
end

const function slotWithRoot(
	root: Instance,
	explicitBase: Flux.Reactive<number>?
): (Instance, number, { [string]: Frame })
	const _, baseNum = readBase(resolveBase(explicitBase))
	local byBase = hosts[root]
	if not byBase then
		byBase = {}
		hosts[root] = byBase
	end
	local byLayer = byBase[baseNum]
	if not byLayer then
		byLayer = {}
		byBase[baseNum] = byLayer
	end
	return root, baseNum, byLayer
end

const function slot(explicitBase: Flux.Reactive<number>?): (Instance, number, { [string]: Frame })
	return slotWithRoot(LayerHost.currentRoot() or playerGui(), explicitBase)
end

const function acquireHostForRoot(
	root: Instance,
	layer: LayerName,
	options: Options?,
	pin: boolean,
	errorLevel: number
): (Frame, Instance, number, string)
	const opts: Options = options or {}
	const resolvedRoot, baseNum, byLayer = slotWithRoot(root, opts.base)
	const insets = opts.insets
	const key = if insets then `{layer}.{insets.Name}` else layer
	local host = byLayer[key]
	if not host or host.Parent == nil then
		host = createHost(resolvedRoot, layer, baseNum, insets, errorLevel)
		byLayer[key] = host
	end
	if pin then
		pinned[host] = true
	end
	return host, resolvedRoot, baseNum, key
end

const function acquireHost(layer: LayerName, options: Options?, pin: boolean): (Frame, Instance, number, string)
	const host, root, baseNum, key = acquireHostForRoot(LayerHost.currentRoot() or playerGui(), layer, options, pin, 5)
	return host, root, baseNum, key
end

const function acquireHostNonYielding(layer: LayerName, options: Options?): (Instance?, Instance?, number, string)
	const root = LayerHost.currentRoot() or readPlayerGuiReactive()
	if root == nil then
		return nil, nil, 0, ""
	end
	return acquireHostForRoot(root, layer, options, false, 2)
end

const function hostEmpty(host: Instance): boolean
	local scaleObj: Instance? = nil
	for _, entry in canvases do
		if entry.frame == host then
			scaleObj = entry.scale
			break
		end
	end
	for _, child in host:GetChildren() do
		if child ~= scaleObj then
			return false
		end
	end
	return true
end

const function pruneHost(host: Instance, root: Instance, baseNum: number, key: string)
	if host.Parent == nil or pinned[host] or activePortalHosts[host] ~= nil or not hostEmpty(host) then
		return
	end
	removeHostEntry(root, baseNum, key, host)
	isHost[host] = nil
	for index, entry in canvases do
		if entry.frame == host then
			if entry.displayWatch ~= nil then
				entry.displayWatch:Destroy()
				entry.displayWatch = nil
			end
			table.remove(canvases, index)
			break
		end
	end
	const parent = host.Parent
	const parentGui: ScreenGui? = if parent ~= nil and ownGui[parent] then (parent :: any) :: ScreenGui else nil
	host:Destroy()
	if parentGui ~= nil and parentGui.Parent ~= nil and #parentGui:GetChildren() == 0 then
		pruneCollector(root, parentGui)
	end
	prunePluginWatch(root)
end

const function schedulePrune(host: Instance, root: Instance, baseNum: number, key: string)
	Flux.Clock.defer(function()
		pruneHost(host, root, baseNum, key)
	end)
end

--[[
Acquires and pins a full-bleed backdrop frame placed one `ZIndex` below `layer` (`base + LAYERS[layer] - 1`).

[Open Documentation](https://flux.kohl.gg/api/LayerHost#backdrop)
]]
function LayerHost.backdrop(layer: LayerName, base: Flux.Reactive<number>?): Frame
	const root, baseNum, byLayer = slot(base)
	const key = `{layer}.backdrop`
	local host = byLayer[key]
	if not host or host.Parent == nil then
		host = createBackdrop(root, layer, baseNum)
		byLayer[key] = host
	end
	pinned[host] = true
	return host
end

--[[
Acquires and pins a host canvas for `layer`. Reads `options.base` when creating the host; use `LayerHost.portal` when
`base` changes reactively.

[Open Documentation](https://flux.kohl.gg/api/LayerHost#get)
]]
function LayerHost.get(layer: LayerName, options: Options?): Frame
	const host = acquireHost(layer, options, true)
	return host
end

--[[
Mounts `children` into the host canvas for `layer` via `Flux.portal`, following reactive `LayerHost.root`,
`options.base`, and scoped display overrides and pruning empty unpinned hosts when removed.

[Open Documentation](https://flux.kohl.gg/api/LayerHost#portal)
]]
function LayerHost.portal(layer: LayerName, children: Flux.PortalChild?, options: Options?): Flux.Portal
	const opts: Options = options or {}
	const scopedBase = resolveBase(opts.base)
	const scopedRoot = RootContext:get()
	const scopedDisplay = Testing.currentDisplaySource()
	const insets = opts.insets
	local lastBase = 0

	return Flux.portal(function(): Instance?
		local ok, baseNum = readBase(scopedBase)
		if ok then
			lastBase = baseNum
		else
			baseNum = lastBase
		end
		const getOpts: Options = { base = baseNum, insets = insets }
		const function pick(): (Instance?, Instance?, number, string)
			if scopedDisplay ~= nil then
				return Testing.provideDisplay(scopedDisplay, acquireHostNonYielding, layer, getOpts)
			end
			return acquireHostNonYielding(layer, getOpts)
		end
		local host: Instance?, root: Instance?, resolvedBase: number, key: string
		if scopedRoot ~= nil then
			host, root, resolvedBase, key = RootContext:provide(scopedRoot, pick)
		else
			host, root, resolvedBase, key = pick()
		end
		if host == nil then
			return nil
		end
		if root == nil then
			return nil
		end
		const liveHost: Instance, liveRoot: Instance = host, root
		if Flux.getOwner() ~= nil then
			activePortalHosts[liveHost] = (activePortalHosts[liveHost] or 0) + 1
			Flux.cleanup(function()
				const remaining = (activePortalHosts[liveHost] or 1) - 1
				if remaining <= 0 then
					activePortalHosts[liveHost] = nil
					schedulePrune(liveHost, liveRoot, resolvedBase, key)
				else
					activePortalHosts[liveHost] = remaining
				end
			end)
		end
		return liveHost
	end, children)
end

--[[
Walks up from `object` to find its enclosing layer host frame, returning `nil` if `object` is not inside one.

[Open Documentation](https://flux.kohl.gg/api/LayerHost#hostof)
]]
function LayerHost.hostOf(object: Instance): Instance?
	local current: Instance? = object
	while current ~= nil do
		if isHost[current] then
			return current
		end
		current = current.Parent
	end
	return nil
end

const function reset()
	if placing ~= nil then
		placing:Destroy()
		placing = nil
	end
	if topbarNode ~= nil then
		topbarNode:Destroy()
		topbarNode = nil
	end
	const viewportEntries: { RootViewportEntry } = {}
	for _, entry in rootViewports do
		table.insert(viewportEntries, entry)
	end
	table.clear(rootViewports)
	for _, entry in viewportEntries do
		entry.destroy()
	end
	clearPlayerGuiWatch()
	if playerGuiSignal ~= nil then
		playerGuiSignal:Destroy()
		playerGuiSignal = nil
	end
	for _, entry in canvases do
		if entry.displayWatch ~= nil then
			entry.displayWatch:Destroy()
			entry.displayWatch = nil
		end
	end
	table.clear(canvases)
	const stops: { () -> () } = {}
	for _, stop in pluginWatches do
		table.insert(stops, stop)
	end
	for _, stop in stops do
		stop()
	end
	Handles.clear(pluginWatches)
	const hostList: { Instance } = {}
	for _, byBase in hosts do
		for _, byLayer in byBase do
			for _, host in byLayer do
				table.insert(hostList, host)
			end
		end
	end
	for _, host in hostList do
		host:Destroy()
	end
	const guis: { Instance } = {}
	for gui in ownGui do
		table.insert(guis, gui)
	end
	for _, gui in guis do
		gui:Destroy()
	end
	table.clear(activePortalHosts)
	Handles.clear(ownGui)
	Handles.clear(collectors)
	Handles.clear(hosts)
	Handles.clear(isHost)
	Handles.clear(pinned)
	Handles.clear(warned)
	LayerHost.root:set(nil)
	LayerHost.insets:set((if Enum ~= nil then Enum.ScreenInsets.CoreUISafeInsets else nil) :: any)
	LayerHost.reserve:set(NO_RESERVE)
	scaleOverride:set(nil)
	Geometry.bindScale(LayerHost.scale)
end
Testing.register("LayerHost", {
	reset = reset,
	setScale = function(s: number?)
		scaleOverride:set(s)
	end,
})

return table.freeze(LayerHost)
