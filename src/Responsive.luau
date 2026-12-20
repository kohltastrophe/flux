--!strict
--!optimize 2
--[[
Shared reactive nodes for viewport size, UI scale, breakpoints, input device, platform, and accessibility settings
under `Flux.Responsive`. For safe areas (topbar, notches, rounded corners), set `ScreenGui.ScreenInsets`
(`CoreUISafeInsets` or `DeviceSafeInsets`) and `ScreenGui.SafeAreaCompatibility` on the engine instance instead.

```luau
Flux.new "UIScale" { Scale = Flux.Responsive.scale }
```

[Open Documentation](https://flux.kohl.gg/guide/utilities/responsive)
]]

const Compat = require("./Compat")
const Graph = require("./Graph")

const getService, warn = Compat.getService, Compat.warn
const computed, read, signal = Graph.computed, Graph.read, Graph.signal
const SignalMT: any, isObserved, isolate = Graph._internal.SignalMT, Graph._internal.isObserved, Graph._internal.isolate

--[[
Axis policy used by `Flux.Responsive.scale` and `scaleOf`: `"min"`, `"width"`, `"height"`, or `"max"`.

[Open Documentation](https://flux.kohl.gg/guide/utilities/responsive#scale)
]]
export type ScaleMode = "min" | "width" | "height" | "max"

--[[
Viewport width bracket returned by `Flux.Responsive.breakpoint`: `"phone"`, `"tablet"`, or `"desktop"`.

[Open Documentation](https://flux.kohl.gg/guide/utilities/responsive#breakpoint)
]]
export type Breakpoint = "phone" | "tablet" | "desktop"

--[[
Detected device platform reported by `Flux.Responsive.platform`: `"console"`, `"mobile"`, `"pc"`, or `"vr"`.

[Open Documentation](https://flux.kohl.gg/guide/utilities/responsive#platform)
]]
export type Platform = "console" | "mobile" | "pc" | "vr"

--[[
Viewport display size category reported by `Flux.Responsive.displaySize`: `"Small"`, `"Medium"`, or `"Large"`.

[Open Documentation](https://flux.kohl.gg/guide/utilities/responsive#display-size)
]]
export type DisplaySize = "Small" | "Medium" | "Large"

--[[
Active player input method reported by `Flux.Responsive.input`: `"keyboard"`, `"touch"`, or `"gamepad"`.

[Open Documentation](https://flux.kohl.gg/guide/utilities/responsive#input)
]]
export type Input = "keyboard" | "touch" | "gamepad"

--[[
Player preferred text size reported by `Flux.Responsive.textSize`: `"Medium"`, `"Large"`, `"Larger"`, or `"Largest"`.

[Open Documentation](https://flux.kohl.gg/guide/utilities/responsive#text-size)
]]
export type TextSize = "Medium" | "Large" | "Larger" | "Largest"

--[[
Pixel width thresholds for `"phone"` and `"tablet"` breakpoints in `Flux.Responsive.config`.

[Open Documentation](https://flux.kohl.gg/guide/utilities/responsive#configuration)
]]
export type Breakpoints = { phone: number, tablet: number }

--[[
Global responsive defaults shared by `Flux.Responsive` derived nodes (`reference`, `mode`, `min`, `max`, `breakpoints`).

[Open Documentation](https://flux.kohl.gg/guide/utilities/responsive#configuration)
]]
export type Config = { reference: Vector2, mode: ScaleMode, min: number?, max: number?, breakpoints: Breakpoints }

--[[
Per-call override configuration accepted by `Flux.Responsive.scaleOf` and `Flux.Responsive.breakpointOf`.

[Open Documentation](https://flux.kohl.gg/guide/utilities/responsive#per-surface-overrides)
]]
export type PartialConfig = {
	read reference: Vector2?,
	read mode: ScaleMode?,
	read min: number?,
	read max: number?,
	read breakpoints: { read phone: number?, read tablet: number? }?,
	read viewport: Graph.Reactive<Vector2>?,
}

const DEFAULT_SIZE: Vector2 = if Compat.Vector2
	then Compat.Vector2.new(1920, 1080)
	else table.freeze({ X = 1920, Y = 1080 }) :: any
const DEFAULT_BP, EMPTY: PartialConfig = table.freeze({ phone = 600, tablet = 1024 }), {}
const warnedModes: { [string]: boolean }, configVersion = {}, signal(0)

const function isFinite(v: unknown): boolean
	return type(v) == "number" and v == v and math.abs(v) ~= math.huge
end
const function isVec2(v: any): boolean
	return (type(v) == "table" or Compat.typeof(v) == "Vector2") and isFinite(v.X) and isFinite(v.Y)
end
const function bumpConfig()
	configVersion:set(configVersion:peek() + 1)
end
const function readProp(obj: any, prop: string): (boolean, any)
	return pcall(function()
		return obj[prop]
	end)
end
const function nameOf(item: EnumItem): string
	return item.Name
end

const rawBp: Breakpoints = { phone = DEFAULT_BP.phone, tablet = DEFAULT_BP.tablet }
const bpProxy: Breakpoints = setmetatable({}, {
	__index = rawBp,
	__newindex = function(_: any, key: any, val: any)
		local v = val
		if key == "phone" or key == "tablet" then
			v = if val == nil then (DEFAULT_BP :: any)[key] else val
			if not isFinite(v) then
				error(`Flux.Responsive.config.breakpoints.{key} must be a finite number`, 2)
			end
		end
		if (rawBp :: any)[key] ~= v then
			(rawBp :: any)[key] = v
			bumpConfig()
		end
	end,
	__iter = function()
		return next, rawBp, nil
	end,
}) :: any

const rawCfg: { [string]: any } = { reference = DEFAULT_SIZE, mode = "min", breakpoints = bpProxy }
--[[
Default responsive configuration shared by derived nodes. Mutating fields triggers reactive updates.

[Open Documentation](https://flux.kohl.gg/guide/utilities/responsive#configuration)
]]
const config: Config = (
	setmetatable({}, {
		__index = rawCfg,
		__newindex = function(_: any, key: string, value: any)
			if key == "breakpoints" then
				if value == bpProxy then
					return
				elseif value ~= nil and type(value) ~= "table" then
					error("Flux.Responsive.config.breakpoints must be a table or nil", 2)
				end
				const p = if value ~= nil and value.phone ~= nil then value.phone else DEFAULT_BP.phone
				const t = if value ~= nil and value.tablet ~= nil then value.tablet else DEFAULT_BP.tablet
				if not isFinite(p) or not isFinite(t) then
					error("Flux.Responsive.config.breakpoints thresholds must be finite numbers", 2)
				elseif rawBp.phone ~= p or rawBp.tablet ~= t or rawCfg.breakpoints ~= bpProxy then
					rawBp.phone, rawBp.tablet, rawCfg.breakpoints = p, t, bpProxy
					bumpConfig()
				end
				return
			elseif (key == "min" or key == "max") and value ~= nil and not isFinite(value) then
				error(`Flux.Responsive.config.{key} must be a finite number or nil`, 2)
			elseif key == "reference" then
				if value == nil then
					value = DEFAULT_SIZE
				elseif not isVec2(value) then
					error("Flux.Responsive.config.reference must be a finite Vector2 or nil", 2)
				end
			end
			if rawCfg[key] ~= value then
				rawCfg[key] = value
				bumpConfig()
			end
		end,
		__iter = function()
			return next, rawCfg, nil
		end,
	}) :: any
) :: Config

--[[
Active camera `ViewportSize` as a writable `State<Vector2>`, updated live on the client and overridable in tests.

[Open Documentation](https://flux.kohl.gg/guide/utilities/responsive#viewport)
]]
const viewport: Graph.State<Vector2> = signal(DEFAULT_SIZE)

const function scaleFor(w: number, h: number, p: PartialConfig): number
	const ref, m = p.reference or rawCfg.reference, p.mode or rawCfg.mode
	const rx, ry = math.max(ref.X, 1), math.max(ref.Y, 1)
	local f = if m == "width"
		then w / rx
		elseif m == "height" then h / ry
		elseif m == "max" then math.max(w / rx, h / ry)
		else math.min(w / rx, h / ry)
	if m ~= "min" and m ~= "width" and m ~= "height" and m ~= "max" and not warnedModes[tostring(m)] then
		warnedModes[tostring(m)] = true
		warn(`[Flux] unknown scale mode "{m}"; falling back to "min"`)
	end
	const lo, hi = if p.min ~= nil then p.min else rawCfg.min, if p.max ~= nil then p.max else rawCfg.max
	if lo ~= nil and f < lo then
		f = lo
	end
	return if hi ~= nil and f > hi then hi else f
end
const function breakpointFor(w: number, p: PartialConfig): Breakpoint
	const ov = p.breakpoints
	const ph = if ov and ov.phone ~= nil then ov.phone else rawBp.phone or DEFAULT_BP.phone
	const tb = if ov and ov.tablet ~= nil then ov.tablet else rawBp.tablet or DEFAULT_BP.tablet
	return if w < ph then "phone" elseif w < tb then "tablet" else "desktop"
end
const function derivedOf<T>(partial: PartialConfig?, caller: string, fn: (Vector2, PartialConfig) -> T): Graph.Node<T>
	if partial ~= nil then
		const bp: any = if type(partial) == "table" then partial.breakpoints else nil
		if type(partial) ~= "table" then
			error(`Flux.Responsive.{caller} expects a config table or nil, got {Compat.typeof(partial)}`, 3)
		elseif partial.reference ~= nil and not isVec2(partial.reference) then
			error(`Flux.Responsive.{caller}: reference must be a finite Vector2 or nil`, 3)
		elseif partial.min ~= nil and not isFinite(partial.min) then
			error(`Flux.Responsive.{caller}: min must be a finite number or nil`, 3)
		elseif partial.max ~= nil and not isFinite(partial.max) then
			error(`Flux.Responsive.{caller}: max must be a finite number or nil`, 3)
		elseif bp ~= nil and type(bp) ~= "table" then
			error(`Flux.Responsive.{caller}: breakpoints must be a table or nil`, 3)
		elseif bp ~= nil and bp.phone ~= nil and not isFinite(bp.phone) then
			error(`Flux.Responsive.{caller}: breakpoints.phone must be a finite number`, 3)
		elseif bp ~= nil and bp.tablet ~= nil and not isFinite(bp.tablet) then
			error(`Flux.Responsive.{caller}: breakpoints.tablet must be a finite number`, 3)
		end
	end
	const cfg = partial or EMPTY
	const src = cfg.viewport or viewport
	return computed(function(): T
		configVersion:get()
		return fn((if src == viewport then viewport:get() else read(src)) or viewport:get(), cfg)
	end)
end

--[[
Creates a derived `scale` node with per-surface config overrides merged over `Flux.Responsive.config`.

[Open Documentation](https://flux.kohl.gg/guide/utilities/responsive#per-surface-overrides)
]]
const function scaleOf(partial: PartialConfig?): Graph.Node<number>
	return derivedOf(partial, "scaleOf", function(vp, cfg)
		return scaleFor(vp.X, vp.Y, cfg)
	end)
end

--[[
Creates a derived `breakpoint` node with per-surface threshold overrides merged over `Flux.Responsive.config`.

[Open Documentation](https://flux.kohl.gg/guide/utilities/responsive#per-surface-overrides)
]]
const function breakpointOf(partial: PartialConfig?): Graph.Node<Breakpoint>
	return derivedOf(partial, "breakpointOf", function(vp, cfg)
		return breakpointFor(vp.X, cfg)
	end)
end

--[[
UI scale factor derived from `viewport` (`1.0` at `config.reference`).

[Open Documentation](https://flux.kohl.gg/guide/utilities/responsive#scale)
]]
const scale: Graph.Node<number> = scaleOf()

--[[
Size class (`"phone"`, `"tablet"`, or `"desktop"`) derived from `viewport` width.

[Open Documentation](https://flux.kohl.gg/guide/utilities/responsive#breakpoint)
]]
const breakpoint: Graph.Node<Breakpoint> = breakpointOf()

const RunService = getService("RunService")
const isClient = RunService ~= nil and RunService:IsClient()
const GuiService, UserInputService, VRService =
	isClient and getService("GuiService"),
	isClient and getService("UserInputService"),
	isClient and getService("VRService")

const function readDisplaySize(): DisplaySize
	if isClient and GuiService then
		const ok, v = readProp(GuiService, "ViewportDisplaySize")
		if ok and v ~= nil and type(v.Name) == "string" then
			return v.Name :: DisplaySize
		end
	end
	return "Medium"
end
const function detectPlatform(cachedDS: DisplaySize?): Platform
	if VRService and VRService.VREnabled then
		return "vr"
	elseif GuiService and type((GuiService :: any).IsTenFootInterface) == "function" then
		const ok, tenFoot = pcall((GuiService :: any).IsTenFootInterface, GuiService)
		if ok and tenFoot then
			return "console"
		end
	end
	if not UserInputService then
		return "pc"
	end
	const u = UserInputService
	const kbm = u.KeyboardEnabled and u.MouseEnabled
	if
		(not kbm and (cachedDS or readDisplaySize()) == "Large")
		or (u.GamepadEnabled and not u.TouchEnabled and not u.KeyboardEnabled and not u.MouseEnabled)
	then
		return "console"
	end
	return if kbm or (u.KeyboardEnabled and not u.TouchEnabled) then "pc" else "mobile"
end

const INPUT_BY_NAME: { [string]: Input } = { Touch = "touch", Gamepad = "gamepad", MicroGamepad = "gamepad" }
for _, k in
	{ "KeyboardAndMouse", "Keyboard", "MouseMovement", "MouseButton1", "MouseButton2", "MouseButton3", "MouseWheel" }
do
	INPUT_BY_NAME[k] = "keyboard"
end
for slot = 1, 8 do
	INPUT_BY_NAME[`Gamepad{slot}`] = "gamepad"
end
const INPUT_BY_PLATFORM: { [Platform]: Input } =
	{ pc = "keyboard", mobile = "touch", console = "gamepad", vr = "gamepad" }

const function inputFor(name: string): Input?
	return INPUT_BY_NAME[name]
end
const function inputOf(item: EnumItem): Input?
	return INPUT_BY_NAME[item.Name]
end
--[[
Active device class (`"vr"`, `"console"`, `"pc"`, or `"mobile"`), updated live on the client (`"pc"` off-client).

[Open Documentation](https://flux.kohl.gg/guide/utilities/responsive#platform)
]]
const platform: Graph.State<Platform> = signal((if isClient then detectPlatform() else "pc") :: Platform)

--[[
Physical screen size class (`"Small"`, `"Medium"`, or `"Large"`) mirroring `GuiService.ViewportDisplaySize`.

[Open Documentation](https://flux.kohl.gg/guide/utilities/responsive#display-size)
]]
const displaySize: Graph.State<DisplaySize> = signal(readDisplaySize())

--[[
Active player input method (`"keyboard"`, `"touch"`, or `"gamepad"`), updated live on the client.

[Open Documentation](https://flux.kohl.gg/guide/utilities/responsive#input)
]]
const input: Graph.State<Input> = signal((INPUT_BY_PLATFORM[platform:peek()] or "keyboard") :: Input)

--[[
Player preferred text size class (`"Medium"`, `"Large"`, `"Larger"`, or `"Largest"`), synced from
`GuiService.PreferredTextSize`.

[Open Documentation](https://flux.kohl.gg/guide/utilities/responsive#text-size)
]]
const textSize: Graph.State<TextSize> = signal("Medium" :: TextSize)

--[[
Tracks whether the player enabled reduced motion (`GuiService.ReducedMotionEnabled`).

[Open Documentation](https://flux.kohl.gg/guide/utilities/responsive#reduced-motion)
]]
const reducedMotion: Graph.State<boolean> = signal(false)

--[[
Tracks `GuiService.PreferredTransparency` from `0` (opaque backgrounds) to `1` (default).

[Open Documentation](https://flux.kohl.gg/guide/utilities/responsive#preferred-transparency)
]]
const preferredTransparency: Graph.State<number> = signal(1)

if isClient then
	const Workspace, refreshers: { [any]: () -> () }, hooksPending: { [any]: () -> () }, lastEngine: { [any]: any } =
		getService("Workspace"), {}, {}, {}
	for _, node in { platform, displaySize, input, viewport, textSize, reducedMotion, preferredTransparency } :: { any } do
		lastEngine[node] = node:peek()
	end
	const NodeMT: { [string]: any } = table.clone(SignalMT)
	@native
	const function refreshUnobserved(self: any)
		const wire = hooksPending[self]
		if wire ~= nil then
			hooksPending[self] = nil
			wire()
		end
		if not isObserved(self) and refreshers[self] ~= nil then
			isolate(refreshers[self])
		end
	end
	NodeMT.get = @native function(self: any): any
		refreshUnobserved(self)
		return SignalMT.get(self)
	end
	NodeMT.peek = @native function(self: any): any
		refreshUnobserved(self)
		return SignalMT.peek(self)
	end
	NodeMT.__call = @native function(self: any, ...: any): any
		if select("#", ...) == 0 then
			refreshUnobserved(self)
		end
		return SignalMT.__call(self, ...)
	end
	NodeMT.__refresh, NodeMT.__index = refreshUnobserved, NodeMT
	Graph._internal.register(NodeMT, Graph._internal.Node.Destroy)
	table.freeze(NodeMT)
	const function setEngine(node: Graph.State<any>, value: any, onlyIfChanged: boolean?)
		if value ~= nil and (not onlyIfChanged or lastEngine[node] ~= value) then
			lastEngine[node] = value
			node:set(value)
		end
	end
	const function seedProp(
		obj: any,
		prop: string,
		node: Graph.State<any>,
		map: ((any) -> any)?,
		onlyIfChanged: boolean?
	): boolean
		if not obj then
			return false
		end
		const ok, v = readProp(obj, prop)
		if not ok or v == nil then
			return false
		end
		setEngine(node, if map then map(v) else v, onlyIfChanged)
		return true
	end
	const function connectProp(obj: any, prop: string, fn: () -> ()): RBXScriptConnection?
		if not obj then
			return nil
		end
		const ok, sig = pcall(obj.GetPropertyChangedSignal, obj, prop)
		return if ok and sig ~= nil then sig:Connect(fn) else nil
	end
	const function watchProp(obj: any, prop: string, node: Graph.State<any>, map: ((any) -> any)?): RBXScriptConnection?
		const conn = connectProp(obj, prop, function()
			seedProp(obj, prop, node, map, false)
		end)
		if conn ~= nil then
			seedProp(obj, prop, node, map, true)
		end
		return conn
	end
	const function attachLazy(node: Graph.State<any>, refresh: () -> (), onFirst: () -> (), onLast: () -> ())
		refreshers[node] = refresh
		setmetatable(node :: any, NodeMT)
		hooksPending[node] = function()
			const target: any = node
			local refs = 0
			target:onObserved(function()
				refs += 1
				if refs == 1 then
					onFirst()
				end
			end)
			target:onUnobserved(function()
				refs -= 1
				if refs == 0 then
					onLast()
				end
			end)
		end
	end
	const function dropConn(c: RBXScriptConnection?): nil
		if c ~= nil then
			c:Disconnect()
		end
		return nil
	end
	const function attachSingle(node: Graph.State<any>, refresh: () -> (), connect: () -> RBXScriptConnection?)
		local conn: RBXScriptConnection? = nil
		attachLazy(node, refresh, function()
			conn = connect()
		end, function()
			conn = dropConn(conn)
		end)
	end
	const function syncLastInput(onlyIfChanged: boolean?)
		if UserInputService then
			const ok, lt = pcall(UserInputService.GetLastInputType, UserInputService)
			if ok and lt ~= nil then
				setEngine(input, INPUT_BY_NAME[lt.Name], onlyIfChanged)
			end
		end
	end
	const function refreshInput(onlyIfChanged: boolean?)
		if not seedProp(UserInputService, "PreferredInput", input, inputOf, onlyIfChanged) then
			syncLastInput(onlyIfChanged)
		end
	end
	const function seedCurrentCamera(onlyIfChanged: boolean?)
		if Workspace then
			const ok, cam = readProp(Workspace, "CurrentCamera")
			if ok and cam ~= nil then
				seedProp(cam, "ViewportSize", viewport, nil, onlyIfChanged)
			end
		end
	end
	seedCurrentCamera(false)
	refreshInput(false)
	for _, spec in
		{
			{ textSize, GuiService, "PreferredTextSize", nameOf },
			{ reducedMotion, GuiService, "ReducedMotionEnabled", nil },
			{ preferredTransparency, GuiService, "PreferredTransparency", nil },
		} :: { { any } }
	do
		const node, obj, prop, map = spec[1], spec[2], spec[3], spec[4]
		seedProp(obj, prop, node, map)
		attachSingle(node, function()
			seedProp(obj, prop, node, map, true)
		end, function()
			return watchProp(obj, prop, node, map)
		end)
	end
	attachSingle(input, function()
		refreshInput(true)
	end, function()
		const conn = watchProp(UserInputService, "PreferredInput", input, inputOf)
		if conn ~= nil or not UserInputService then
			return conn
		end
		syncLastInput(true)
		return UserInputService.LastInputTypeChanged:Connect(function(t: Enum.UserInputType)
			setEngine(input, INPUT_BY_NAME[t.Name], false)
		end)
	end)
	local camConn: RBXScriptConnection?, sizeConn: RBXScriptConnection? = nil, nil
	const function bindCamera(cam: any, onlyIfChanged: boolean?)
		sizeConn = dropConn(sizeConn)
		if cam ~= nil then
			seedProp(cam, "ViewportSize", viewport, nil, onlyIfChanged)
			sizeConn = connectProp(cam, "ViewportSize", function()
				seedProp(cam, "ViewportSize", viewport, nil, false)
			end)
		end
	end
	attachLazy(viewport, function()
		seedCurrentCamera(true)
	end, function()
		if Workspace then
			bindCamera(Workspace.CurrentCamera, true)
			camConn = connectProp(Workspace, "CurrentCamera", function()
				bindCamera(Workspace.CurrentCamera, false)
			end)
		end
	end, function()
		camConn, sizeConn = dropConn(camConn), dropConn(sizeConn)
	end)
	local displayRefs, platActive, displayConn: RBXScriptConnection? = 0, false, nil
	const platConns: { RBXScriptConnection } = {}
	const function syncDisplay(onlyIfChanged: boolean?)
		const ds = readDisplaySize()
		setEngine(displaySize, ds, onlyIfChanged)
		if platActive then
			setEngine(platform, detectPlatform(ds), onlyIfChanged)
		end
	end
	const function acquireDisplay()
		displayRefs += 1
		if displayRefs == 1 then
			syncDisplay(true)
			displayConn = connectProp(GuiService, "ViewportDisplaySize", function()
				syncDisplay(false)
			end)
		end
	end
	const function releaseDisplay()
		displayRefs -= 1
		if displayRefs == 0 then
			displayConn = dropConn(displayConn)
		end
	end
	attachLazy(displaySize, function()
		setEngine(displaySize, readDisplaySize(), true)
	end, acquireDisplay, releaseDisplay)
	attachLazy(platform, function()
		setEngine(platform, detectPlatform(), true)
	end, function()
		platActive = true
		acquireDisplay()
		setEngine(platform, detectPlatform(), true)
		const function onPlat()
			setEngine(platform, detectPlatform(), false)
		end
		for _, prop in { "GamepadEnabled", "TouchEnabled", "KeyboardEnabled", "MouseEnabled" } do
			const c = connectProp(UserInputService, prop, onPlat)
			if c then
				table.insert(platConns, c)
			end
		end
		const vc = connectProp(VRService, "VREnabled", onPlat)
		if vc then
			table.insert(platConns, vc)
		end
	end, function()
		platActive = false
		for _, c in platConns do
			c:Disconnect()
		end
		table.clear(platConns)
		releaseDisplay()
	end)
end

--[[
Reactive nodes for viewport size, UI scale, breakpoints, device platform, active input mode, and accessibility settings
(`Flux.Responsive`).

[Open Documentation](https://flux.kohl.gg/guide/utilities/responsive)
]]
const Responsive = table.freeze({
	config = config,
	platform = platform :: Graph.Node<Platform>,
	viewport = viewport,
	scale = scale,
	breakpoint = breakpoint,
	displaySize = displaySize :: Graph.Node<DisplaySize>,
	input = input :: Graph.Node<Input>,
	textSize = textSize :: Graph.Node<TextSize>,
	reducedMotion = reducedMotion :: Graph.Node<boolean>,
	preferredTransparency = preferredTransparency :: Graph.Node<number>,
	scaleOf = scaleOf,
	breakpointOf = breakpointOf,
})

return table.freeze({
	Responsive = Responsive,
	--- @ignore
	_internal = table.freeze({ inputFor = inputFor }),
})
