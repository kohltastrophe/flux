--!strict
--!optimize 2
--[[
Press behavior for any `GuiObject` (both `GuiButton`s and non-button surfaces such as clickable `Frame` cards or rows):
activation by mouse, touch, gamepad `ButtonA`, and `Return` when selected, ambient feedback via `Pressable.provide`,
inline `hitArea` expansion, disabled state gating, and cross-device long-press and hold-to-repeat support. Lazily
exposes `hover`, `press`, gamepad `selected`, and `disabled` nodes on demand.

```luau
const pressable = Pressable.new(button, { disabled = props.disabled, hitArea = "auto", onPress = save })
```

[Open Documentation](https://flux.kohl.gg/guide/packages/primitives)
]]

const Flux = require("./Flux")
const Geometry = require("./Geometry")
const Handles = require("./Handles")
const Input = require("./Input")
const Interact = require("./Interact")
const InteractHit = require("./InteractHit")
const Internal = require("./Internal")
const LayerHost = require("./LayerHost")
const PluginHost = require("./PluginHost")
const Pointer = require("./Pointer")
const Testing = require("./Testing")

const Enum = Flux.Compat.Enum
const UDim2 = Flux.Compat.UDim2
const Vector2 = Flux.Compat.Vector2

--[[
Feedback event emitted to `Config.onFeedback` or `Options.onFeedback` when a target is hovered or pressed.

[Open Documentation](https://flux.kohl.gg/api/Pressable#feedbackevent)
]]
export type FeedbackEvent = {
	kind: "press" | "hover",
	sound: boolean,
	haptics: boolean,
	token: string?,
}

--[[
Ambient configuration provided through `Pressable.provide` to descendant `Pressable` and `Adjust` controls.

[Open Documentation](https://flux.kohl.gg/api/Pressable#config)
]]
export type Config = {
	-- Smallest hit area in pixels. Defaults to 48 on touch and 0 otherwise.
	hitTarget: Flux.Reactive<number>?,
	-- Handles sound and haptic feedback for every control inside.
	onFeedback: ((event: FeedbackEvent) -> ())?,
}

--[[
Sizing preset passed to `Pressable.target`, `Pressable.hitArea`, and `Options.hitArea`: `"auto"` (or `true`),
`"compact"` (capped at 32px), or `false` to disable expansion.

[Open Documentation](https://flux.kohl.gg/api/Pressable#hittargetmode)
]]
export type HitTargetMode = "auto" | "compact" | boolean

--[[
Configuration passed to `Pressable.new`.

[Open Documentation](https://flux.kohl.gg/api/Pressable#options)
]]
export type Options<T = GuiObject> = {
	-- Reactive flag that blocks activation, feedback, and press state while `true`.
	disabled: Flux.Reactive<boolean>?,
	-- Called when the target is activated via pointer, touch, gamepad `ButtonA`, or `Return` while selected.
	onPress: ((target: T) -> ())?,
	--[[
	Called after holding the target for `longPressDelay` seconds (default `0.5`) across mouse, touch, or gamepad,
	consuming the release activation; ignored when `holdRepeat` is set.

	[Open Documentation](https://flux.kohl.gg/api/Pressable#options)
	]]
	onLongPress: ((target: T) -> ())?,
	-- Hold duration in seconds before `onLongPress` fires (`0.5` by default).
	longPressDelay: number?,
	--[[
	Repeats `onPress` while held, starting after `delay` seconds (default `0.4`) and then every `interval` seconds
	(default `0.05`). Takes precedence over `onLongPress`.

	[Open Documentation](https://flux.kohl.gg/api/Pressable#options)
	]]
	holdRepeat: { delay: number?, interval: number? }?,
	-- Whether activation emits sound feedback (`true` by default).
	sound: boolean?,
	-- Optional reactive sound token attached to emitted press `FeedbackEvent`s.
	soundToken: Flux.Reactive<string>?,
	-- Whether activation emits haptic feedback (`true` by default).
	haptics: boolean?,
	-- When `true` (or truthy reactive boolean), emits a `"hover"` feedback event when hovered while enabled (`false` by default).
	hoverSound: Flux.Reactive<boolean>?,
	-- Custom feedback handler overriding any ambient `Pressable.provide` handler.
	onFeedback: ((event: FeedbackEvent) -> ())?,
	-- When `true` (or truthy reactive boolean), passes `within = true` to `Interact.hover` so descendant buttons do not break hover.
	within: Flux.Reactive<boolean>?,
	-- Optional alias `Instance` under which `Pressable.of(alias)` also resolves this handle.
	as: Instance?,
	--[[
	Expanded hit-area configuration: pass `"auto"` (or `true`), `"compact"`, or a pixel `number` to automatically measure
	and parent a lazy hit-expander `TextButton` inside `target`, or pass an explicit `GuiButton` / `Pressable.hitArea`
	node (`false` to disable).

	[Open Documentation](https://flux.kohl.gg/api/Pressable#options)
	]]
	hitArea: (HitTargetMode | number | GuiButton | Flux.Node<TextButton?> | Flux.Node<GuiButton?>)?,
	--[[
	When `true`, mirrors `not disabled` onto `target.Interactable` (default `false` so disabled hover tooltips stay
	intact unless opted in).

	[Open Documentation](https://flux.kohl.gg/api/Pressable#options)
	]]
	syncInteractable: boolean?,
	--[[
	Preserves native `GuiButton.AutoButtonColor` when `true` (`false` by default, suppressing native button tinting while
	attached and restoring the prior value on `:Destroy()`).

	[Open Documentation](https://flux.kohl.gg/api/Pressable#options)
	]]
	autoButtonColor: boolean?,
}

--[[
Configuration passed to `Pressable.secondary`.

[Open Documentation](https://flux.kohl.gg/api/Pressable#secondaryoptions)
]]
export type SecondaryOptions = {
	--[[
	Callback invoked with the screen position of the right-click, touch long-press, or target center on gamepad
	`ButtonX`.

	[Open Documentation](https://flux.kohl.gg/api/Pressable#secondaryoptions)
	]]
	onSecondary: (position: Vector2) -> (),
	--[[
	Whether touch long-press fires the secondary action (`true` by default).

	[Open Documentation](https://flux.kohl.gg/api/Pressable#secondaryoptions)
	]]
	longPress: boolean?,
	--[[
	Reactive disabled gate suppressing secondary triggers while `true`.

	[Open Documentation](https://flux.kohl.gg/api/Pressable#secondaryoptions)
	]]
	disabled: Flux.Reactive<boolean>?,
}

--[[
Interactive pressable handle returned by `Pressable.new` and `Pressable.of`.

[Open Documentation](https://flux.kohl.gg/api/Pressable#pressable-1)
]]
export type Pressable = {
	--[[
	Read-only boolean node that is `true` while a pointer hovers the target or its hit area.

	[Open Documentation](https://flux.kohl.gg/api/Pressable#pressable-1)
	]]
	read hover: Flux.Node<boolean>,
	--[[
	Read-only boolean node that is `true` while the target or its hit area is held down and not disabled.

	[Open Documentation](https://flux.kohl.gg/api/Pressable#pressable-1)
	]]
	read press: Flux.Node<boolean>,
	--[[
	Read-only boolean node tracking whether the target is currently `GuiService.SelectedObject`.

	[Open Documentation](https://flux.kohl.gg/api/Pressable#pressable-1)
	]]
	read selected: Flux.Node<boolean>,
	--[[
	Read-only boolean node reflecting `Options.disabled`.

	[Open Documentation](https://flux.kohl.gg/api/Pressable#pressable-1)
	]]
	read disabled: Flux.Node<boolean>,
	--[[
	Programmatically triggers activation and press feedback when not disabled.

	[Open Documentation](https://flux.kohl.gg/api/Pressable#pressable-1)
	]]
	read activate: () -> (),
	--[[
	Marks the active press as already handled so its release will not trigger activation.

	[Open Documentation](https://flux.kohl.gg/api/Pressable#pressable-1)
	]]
	read consume: () -> (),
	--[[
	Subscribes `handler` to run on activation and returns an unsubscribe function (auto-cleaned in an active Flux scope).

	[Open Documentation](https://flux.kohl.gg/api/Pressable#pressable-1)
	]]
	read activated: (handler: () -> ()) -> () -> (),
	--[[
	Subscribes `handler` to secondary activation across the target and any mounted `hitArea`, returning an unsubscribe
	function (auto-cleaned in an active Flux scope).

	[Open Documentation](https://flux.kohl.gg/api/Pressable#pressable-1)
	]]
	read secondaryActivated: (handler: (InputObject) -> ()) -> () -> (),
	--[[
	Tears down all reactive nodes, event connections, and handle registry entries.

	[Open Documentation](https://flux.kohl.gg/api/Pressable#pressable-1)
	]]
	read Destroy: (self: unknown) -> (),
}

const DEFAULT_TOUCH_TARGET = 48
const WITHIN: { within: boolean? } = { within = true }
const REPEAT_DELAY = 0.4
const REPEAT_INTERVAL = 0.05
const DEFAULT_LONG_PRESS_DELAY = 0.5
const IS_ROBLOX = game ~= nil
const SINK_ACTIVATE: any = if Enum ~= nil and Enum.InputSink ~= nil then Enum.InputSink.Activate else nil

const DEAD_BOOL_NODE: Flux.Node<boolean> = (function(): Flux.Node<boolean>
	const s = Flux.withOwner(nil, function(): Flux.State<boolean>
		return Flux.signal(false)
	end)
	s:Destroy()
	return s
end)()

const function isNativeGuiButton(target: any): boolean
	if typeof(target) == "Instance" then
		return (target :: Instance):IsA("GuiButton")
	end
	return type(target) == "table" and rawget(target, "Activated") ~= nil
end

const function setInputSinkActivate(gui: GuiButton)
	if IS_ROBLOX and SINK_ACTIVATE ~= nil then
		Internal.tryWriteProp(gui, "InputSink", SINK_ACTIVATE)
	end
end

const function isActivateKey(key: any): boolean
	if Enum == nil or key == nil then
		return false
	end
	return key == Enum.KeyCode.ButtonA or key == Enum.KeyCode.Return or key == Enum.KeyCode.KeypadEnter
end

const function isPressBeginInput(input: any): boolean
	if input == nil or Enum == nil then
		return false
	end
	const kind = input.UserInputType
	if kind == Enum.UserInputType.MouseButton1 or kind == Enum.UserInputType.Touch then
		return true
	end
	return isActivateKey(input.KeyCode)
end

const function pointInTarget(x: number, y: number, target: any): boolean
	if IS_ROBLOX and typeof(target) == "Instance" then
		return InteractHit.pointIn(x, y, target)
	end
	const okPos, pos = Internal.readProp(target, "AbsolutePosition")
	const okSize, size = Internal.readProp(target, "AbsoluteSize")
	if not okPos or not okSize or pos == nil or size == nil then
		return true
	end
	return x >= pos.X and x <= pos.X + size.X and y >= pos.Y and y <= pos.Y + size.Y
end

--- @ignore
type SecondaryTargetEntry = {
	handler: () -> (),
	detach: () -> (),
	stopDestroying: () -> (),
	sync: () -> (),
}

--- @ignore
type SynthKeyEntry = {
	target: GuiObject,
	onKeyBegin: (input: InputObject) -> (),
	onKeyActivate: () -> (),
}

const registry = Handles.new() :: Handles.Handles<Instance, Pressable>
const secondaryTargetEntries: { [Instance]: SecondaryTargetEntry } = {}
const synthKeyEntries: { [Instance]: SynthKeyEntry } = {}
local synthKeyCount = 0
local synthKeyBeganStop: (() -> ())? = nil
local synthKeyEndedStop: (() -> ())? = nil
local synthKeyFocusStop: (() -> ())? = nil
local activeSynthKey: { entry: SynthKeyEntry, key: any, source: PluginGui? }? = nil

const releases: { [Pressable]: () -> () } = setmetatable({}, { __mode = "k" }) :: any
const liveDestroys = Testing.tracker()
const NOOP = function() end
const EMPTY_OPTS: Options<any> = (table.freeze({}) :: any) :: Options<any>

const function currentSelectedObject(): GuiObject?
	if IS_ROBLOX then
		const sel = Input.selectedObjectNow()
		if sel ~= nil then
			return sel
		end
		return game:GetService("GuiService").SelectedObject
	end
	return Input.selectedObjectNow()
end

const function unlistenSynthKeys()
	activeSynthKey = nil
	if synthKeyBeganStop ~= nil then
		const s = synthKeyBeganStop
		synthKeyBeganStop = nil
		s()
	end
	if synthKeyEndedStop ~= nil then
		const s = synthKeyEndedStop
		synthKeyEndedStop = nil
		s()
	end
	if synthKeyFocusStop ~= nil then
		const s = synthKeyFocusStop
		synthKeyFocusStop = nil
		s()
	end
end

const function listenSynthKeys()
	if synthKeyBeganStop ~= nil then
		return
	end
	synthKeyBeganStop = Flux.withOwner(nil, function(): () -> ()
		return Input.onInputBegan(function(input: InputObject, _processed: boolean, source: PluginGui?)
			if not isActivateKey(input.KeyCode) or Input.isTyping() then
				return
			end
			if IS_ROBLOX and source == nil and game:GetService("GuiService").MenuIsOpen then
				return
			end
			const selected = currentSelectedObject()
			if selected == nil or PluginHost.of(selected) ~= source then
				return
			end
			const entry = synthKeyEntries[selected]
			if entry == nil then
				return
			end
			activeSynthKey = { entry = entry, key = input.KeyCode, source = source }
			entry.onKeyBegin(input)
		end)
	end)
	synthKeyEndedStop = Flux.withOwner(nil, function(): () -> ()
		return Input.onInputEnded(function(input: InputObject, _processed: boolean, source: PluginGui?)
			const active = activeSynthKey
			if active == nil or input.KeyCode ~= active.key then
				return
			end
			activeSynthKey = nil
			if Input.isTyping() then
				return
			end
			if IS_ROBLOX and source == nil and game:GetService("GuiService").MenuIsOpen then
				return
			end
			if
				currentSelectedObject() == active.entry.target
				and synthKeyEntries[active.entry.target] == active.entry
			then
				active.entry.onKeyActivate()
			end
		end)
	end)
	synthKeyFocusStop = Flux.withOwner(nil, function(): () -> ()
		return Input.onWindowFocusReleased(function()
			activeSynthKey = nil
		end)
	end)
end

const function registerSynthKey(target: GuiObject, entry: SynthKeyEntry)
	if synthKeyEntries[target] == nil then
		synthKeyCount += 1
	end
	synthKeyEntries[target] = entry
	listenSynthKeys()
end

const function unregisterSynthKey(target: GuiObject, entry: SynthKeyEntry)
	if synthKeyEntries[target] ~= entry then
		return
	end
	synthKeyEntries[target] = nil
	if activeSynthKey ~= nil and activeSynthKey.entry == entry then
		activeSynthKey = nil
	end
	synthKeyCount -= 1
	if synthKeyCount <= 0 then
		synthKeyCount = 0
		unlistenSynthKeys()
	end
end

const function syncSecondaryTarget(target: Instance)
	const entry = secondaryTargetEntries[target]
	if entry ~= nil then
		entry.sync()
	end
end

const function makeFalseSignal(): Flux.Node<boolean>
	return Flux.signal(false)
end

const function makeTrueSignal(): Flux.Node<boolean>
	return Flux.signal(true)
end

const ConfigContext: Flux.Context<Config?> = Flux.context(nil :: Config?)

const Pressable = {}

const function hasDestroying(instance: any): boolean
	return instance ~= nil and instance.Destroying ~= nil
end

const function defaultHitTarget(): number
	return if Flux.Responsive.input:get() == "touch" then DEFAULT_TOUCH_TARGET else 0
end

const function desiredHitTarget(mode: Flux.Reactive<HitTargetMode>?, configured: Flux.Reactive<number>?): number
	const kind = Flux.read(mode)
	if kind == false then
		return 0
	end
	const raw = if configured ~= nil then Flux.read(configured) else defaultHitTarget()
	const resolved = raw or 0
	return if kind == "compact" then math.min(resolved, 32) else resolved
end

--[[
Provides ambient `hitTarget` and `onFeedback` configuration to all `Pressable` and `Adjust` controls constructed inside
`fn()`, merging with any enclosing `Pressable.provide` config.

[Open Documentation](https://flux.kohl.gg/api/Pressable#provide)
]]
function Pressable.provide<R>(config: Config, fn: () -> R): R
	const parent = ConfigContext:get()
	if parent == nil then
		return ConfigContext:provide(config, fn)
	end
	const merged: Config = {
		hitTarget = if config.hitTarget ~= nil then config.hitTarget else parent.hitTarget,
		onFeedback = if config.onFeedback ~= nil then config.onFeedback else parent.onFeedback,
	}
	return ConfigContext:provide(merged, fn)
end

--[[
Returns `true` when an ambient `onFeedback` handler is active via `Pressable.provide`.

[Open Documentation](https://flux.kohl.gg/api/Pressable#configured)
]]
function Pressable.configured(): boolean
	const cfg = ConfigContext:get()
	return cfg ~= nil and cfg.onFeedback ~= nil
end

--[[
Dispatches `event` to the enclosing `Pressable.provide` `onFeedback` handler if one is active.

[Open Documentation](https://flux.kohl.gg/api/Pressable#emitfeedback)
]]
function Pressable.emitFeedback(event: FeedbackEvent)
	const cfg = ConfigContext:get()
	if cfg ~= nil and cfg.onFeedback ~= nil then
		cfg.onFeedback(event)
	end
end

--[[
Returns a caller-owned node computing the minimum hit-target side length for `object` in its own unscaled offset pixels,
tracking `UIScale` and ancestry changes.

[Open Documentation](https://flux.kohl.gg/api/Pressable#target)
]]
function Pressable.target(
	object: GuiObject,
	mode: Flux.Reactive<HitTargetMode>?,
	hitTarget: Flux.Reactive<number>?
): Flux.Node<number>
	const cfg = ConfigContext:get()
	const configured = if hitTarget ~= nil then hitTarget elseif cfg ~= nil then cfg.hitTarget else nil
	const absolute = Geometry.track(object, "AbsoluteSize")
	const ancestry = Flux.signal(0)
	local ancestryConn: RBXScriptConnection? = nil
	if game ~= nil and (object :: any).AncestryChanged ~= nil then
		ancestryConn = object.AncestryChanged:Connect(function()
			ancestry:update(function(n: number): number
				return n + 1
			end)
		end)
	end
	const target = Flux.computed(function(): number
		const desired = desiredHitTarget(mode, configured)
		if desired <= 0 then
			return 0
		end
		absolute:get()
		LayerHost.scale:get()
		ancestry:get()
		const scale = Geometry.scaleOf(object)
		return math.ceil(desired / math.max(scale, 1e-6))
	end)
	target:onDestroy(function()
		if ancestryConn ~= nil then
			ancestryConn:Disconnect()
			ancestryConn = nil
		end
		absolute:Destroy()
		ancestry:Destroy()
	end)
	return target
end

--[[
Dimension provider accepted by `Pressable.hitArea`: either a single square side getter `() -> number` or separate
`width` and `height` getters.

[Open Documentation](https://flux.kohl.gg/api/Pressable#hitareatarget)
]]
export type HitAreaTarget = (() -> number) | { width: () -> number, height: () -> number }

--[[
Lazily builds a centered invisible `TextButton` hit-target expander as a `Flux.Node<TextButton?>` sized to at least
the resolved minimum touch target bounds in offset pixels. Mounts zero `TextButton` instances or `Geometry.track`
watchers while the resolved `hitTarget` is `<= 0`.

[Open Documentation](https://flux.kohl.gg/api/Pressable#hitarea)
]]
function Pressable.hitArea(
	target: HitAreaTarget,
	disabled: Flux.Reactive<boolean>?,
	mode: Flux.Reactive<HitTargetMode>?,
	hitTargetOverride: Flux.Reactive<number>?
): Flux.Node<TextButton?>
	const cfg = ConfigContext:get()
	const configured = if hitTargetOverride ~= nil then hitTargetOverride elseif cfg ~= nil then cfg.hitTarget else nil
	if mode == false or (configured ~= nil and not Flux.isReactive(configured) and (configured :: number) <= 0) then
		return Flux.signal(nil :: TextButton?) :: Flux.Node<TextButton?>
	end
	local widthOf: () -> number
	local heightOf: () -> number
	if type(target) == "function" then
		widthOf = target
		heightOf = target
	else
		widthOf = target.width
		heightOf = target.height
	end
	return Flux.show(function(): boolean
		return desiredHitTarget(mode, configured) > 0
	end, function(): TextButton
		const area = Flux.new("TextButton")({
			Name = "HitArea",
			Text = "",
			AutoButtonColor = false,
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			Selectable = false,
		}) :: TextButton
		const hitTarget = Pressable.target(area, mode, configured)
		--- @ignore
		type HitMetrics = { w: number, h: number, targetW: number, targetH: number }
		const metrics = Flux.computed(function(): HitMetrics
			const minimum = hitTarget:get()
			const w = widthOf()
			const h = heightOf()
			return { w = w, h = h, targetW = math.max(minimum, w), targetH = math.max(minimum, h) }
		end, function(a: HitMetrics, b: HitMetrics): boolean
			return a.w == b.w and a.h == b.h and a.targetW == b.targetW and a.targetH == b.targetH
		end)
		return Flux.edit(area)({
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = function(): UDim2
				const m = metrics:get()
				return UDim2.fromOffset(m.targetW, m.targetH)
			end,
			Visible = function(): boolean
				const m = metrics:get()
				return m.targetW > m.w or m.targetH > m.h
			end,
			Interactable = if Flux.isReactive(disabled)
				then function(): boolean
					return Flux.read(disabled) ~= true
				end
				else Flux.read(disabled) ~= true,
			Flux.clean(hitTarget, metrics),
		}) :: TextButton
	end)
end

const function emitFeedback(
	handler: ((FeedbackEvent) -> ())?,
	kind: "press" | "hover",
	sound: boolean,
	haptics: boolean,
	token: string?
)
	if handler ~= nil then
		handler({
			kind = kind,
			sound = sound,
			haptics = haptics,
			token = token,
		})
	end
end

const function pressable<T>(target: T & GuiObject, options: Options<T>?, held: Flux.Node<boolean>?): Pressable
	const targetObj: GuiObject = target
	const targetInst: Instance = targetObj :: Instance
	if hasDestroying(targetObj) then
		const existing = registry[targetInst]
		if existing ~= nil then
			existing:Destroy()
		end
	end
	const opts: Options<T> = options or (EMPTY_OPTS :: Options<T>)
	const ambient = ConfigContext:get()
	const handler: ((FeedbackEvent) -> ())? = opts.onFeedback or (if ambient ~= nil then ambient.onFeedback else nil)
	const nativeButton = isNativeGuiButton(targetObj)
	const rawDisabled = opts.disabled
	const hasReactiveDisabled = Flux.isReactive(rawDisabled)
	const onLongPress = opts.onLongPress
	const holdRepeat = opts.holdRepeat
	const feedbackSound = opts.sound ~= false
	const feedbackHaptics = opts.haptics ~= false
	const hasFeedback = handler ~= nil and (feedbackSound or feedbackHaptics)

	local inlineAreaScope: Flux.Scope? = nil
	local hitAreaNode: Flux.Node<GuiButton?>? = nil
	local staticHitArea: GuiButton? = nil
	const rawHitArea = opts.hitArea
	if rawHitArea ~= nil and rawHitArea ~= false then
		if Flux.isNode(rawHitArea) then
			hitAreaNode = (rawHitArea :: any) :: Flux.Node<GuiButton?>
		elseif
			rawHitArea == "auto"
			or rawHitArea == true
			or rawHitArea == "compact"
			or type(rawHitArea) == "number"
		then
			const inlineMode: HitTargetMode = if rawHitArea == "compact" then "compact" else "auto"
			const inlineOverride: number? = if type(rawHitArea) == "number" then rawHitArea else nil
			if inlineOverride == nil or inlineOverride > 0 then
				const builtInlineScope, inlineNode = Flux.withOwner(nil, function(): (Flux.Scope, Flux.Node<GuiButton?>)
					return Flux.scope(function(): Flux.Node<GuiButton?>
						local measured: Flux.Node<Vector2>? = nil
						const function ensureMeasured(): Flux.Node<Vector2>
							if measured == nil then
								const m = Geometry.measure(targetObj)
								measured = m
								Flux.cleanup(m)
								return m
							end
							return (measured :: any) :: Flux.Node<Vector2>
						end
						const node = Pressable.hitArea({
							width = function(): number
								return ensureMeasured():get().X
							end,
							height = function(): number
								return ensureMeasured():get().Y
							end,
						}, rawDisabled, inlineMode, inlineOverride)
						Flux.effect(function()
							const area = node:get()
							if area ~= nil then
								Internal.tryWriteProp(area, "Parent", targetObj)
							end
						end)
						return (node :: any) :: Flux.Node<GuiButton?>
					end)
				end)
				inlineAreaScope = builtInlineScope
				hitAreaNode = inlineNode
			end
		else
			staticHitArea = (rawHitArea :: any) :: GuiButton
		end
	end
	const hasHitArea = hitAreaNode ~= nil or staticHitArea ~= nil

	local restoreAutoButtonColor = false
	local releaseBlockPointer: (() -> ())? = nil
	if nativeButton then
		setInputSinkActivate(targetObj :: GuiButton)
		if opts.autoButtonColor ~= true then
			const okAuto, autoColor = Internal.readProp(targetObj, "AutoButtonColor")
			if okAuto and autoColor == true then
				restoreAutoButtonColor = true
				Internal.tryWriteProp(targetObj, "AutoButtonColor", false)
			end
		end
	else
		releaseBlockPointer = Internal.blockPointer(targetObj)
	end

	local consumed = false
	local activePress = false
	local pendingBegan = false
	local longPressedThisHold = false
	local beganCount = 0
	local handledBegan = 0
	local destroyed = false
	local built: Pressable? = nil

	local disabledNode: Flux.Node<boolean>? = nil
	local ownHoverNode: Flux.Node<boolean>? = nil
	local withinScope: Flux.Scope? = nil
	local bundledPressNode: Flux.Node<boolean>? = nil
	local selectedNode: Flux.Node<boolean>? = nil
	local hoverOut: Flux.Node<boolean>? = nil
	local pressOut: Flux.Node<boolean>? = nil
	local shownPress: Flux.Node<boolean>? = nil

	local beganConn: RBXScriptConnection? = nil
	local endedConn: RBXScriptConnection? = nil
	local activatedConn: RBXScriptConnection? = nil
	local nonBtnSecondaryConn: RBXScriptConnection? = nil
	local nonBtnTouchLongConn: RBXScriptConnection? = nil
	local stopSynthFollow: (() -> ())? = nil
	local synthKeyEntry: SynthKeyEntry? = nil

	local extraScope: Flux.Scope? = nil
	local areaRev: Flux.State<number>? = nil
	local areaHoverNode: Flux.Node<boolean>? = nil
	local areaPressNode: Flux.Node<boolean>? = nil

	local holdSlot: Flux.ClockSlot? = nil
	local activationListeners: { [{ run: () -> () }]: boolean }? = nil
	--- @ignore
	type SecondaryEntry = { fn: (InputObject) -> (), areaConn: RBXScriptConnection?, nativeConn: RBXScriptConnection? }
	local secondaryEntries: { [SecondaryEntry]: true }? = nil
	local secondaryStops: { () -> () }? = nil
	local currentArea: GuiButton? = nil
	local areaScope: Flux.Scope? = nil
	local hitAreaWatch: Flux.Node<nil>? = nil
	local visibleConn: RBXScriptConnection? = nil
	local unmountHitAreaFn: (() -> ())? = nil
	local resetting: Flux.Node<nil>? = nil
	local holdEffect: Flux.Node<nil>? = nil
	local hoverSoundEffect: Flux.Node<nil>? = nil
	local syncInteractableEffect: Flux.Node<nil>? = nil
	local stopAliasDestroy: (() -> ())? = nil
	const alias = opts.as

	const function isDisabledNow(): boolean
		if disabledNode ~= nil then
			return disabledNode:peek() == true
		end
		if hasReactiveDisabled then
			return Flux.untrack(function(): boolean
				return Flux.read(rawDisabled) == true
			end)
		end
		return rawDisabled == true
	end

	const function ensureDisabled(): Flux.Node<boolean>
		if destroyed then
			return DEAD_BOOL_NODE
		end
		if disabledNode == nil then
			if hasReactiveDisabled then
				disabledNode = Flux.withOwner(nil, function(): Flux.Node<boolean>
					return Flux.computed(function(): boolean
						return Flux.read(rawDisabled) == true
					end)
				end)
			else
				disabledNode = Flux.withOwner(nil, if rawDisabled == true then makeTrueSignal else makeFalseSignal)
			end
		end
		return disabledNode :: Flux.Node<boolean>
	end

	const function ensureExtraScope(): Flux.State<number>
		if areaRev ~= nil then
			return areaRev :: Flux.State<number>
		end
		const builtScope, rev = Flux.withOwner(nil, function(): (Flux.Scope, Flux.State<number>)
			return Flux.scope(function(): Flux.State<number>
				return Flux.signal(0)
			end)
		end)
		extraScope = builtScope
		areaRev = rev
		return rev
	end

	const function ensureHover(): Flux.Node<boolean>
		if destroyed then
			return DEAD_BOOL_NODE
		end
		if hoverOut ~= nil then
			return hoverOut :: Flux.Node<boolean>
		end
		if Flux.isReactive(opts.within) then
			const wScope, wNode = Flux.withOwner(nil, function(): (Flux.Scope, Flux.Node<boolean>)
				return Flux.scope(function(): Flux.Node<boolean>
					local innerScope: Flux.Scope? = nil
					local currentWithin: boolean? = nil
					local innerHover: Flux.Node<boolean>? = nil
					const rev = Flux.signal(0)
					Flux.effect(function()
						const want = Flux.read(opts.within) == true
						if want == currentWithin and innerHover ~= nil then
							return
						end
						currentWithin = want
						if innerScope ~= nil then
							innerScope:Destroy()
							innerScope = nil
						end
						const s, h = Flux.withOwner(nil, function(): (Flux.Scope, Flux.Node<boolean>)
							return Flux.scope(function(): Flux.Node<boolean>
								const node = Interact.hover(targetObj, if want then WITHIN else nil)
								Flux.cleanup(node)
								return node
							end)
						end)
						innerScope = s
						innerHover = h
						rev:set(rev:peek() + 1)
					end)
					Flux.cleanup(function()
						if innerScope ~= nil then
							innerScope:Destroy()
							innerScope = nil
						end
					end)
					return Flux.computed(function(): boolean
						rev:get()
						return if innerHover ~= nil then innerHover:get() else false
					end)
				end)
			end)
			withinScope = wScope
			ownHoverNode = wNode
		else
			ownHoverNode = Flux.withOwner(nil, function(): Flux.Node<boolean>
				return Interact.hover(targetObj, if opts.within == true then WITHIN else nil)
			end)
		end
		const baseHover = ownHoverNode :: Flux.Node<boolean>
		if hasHitArea then
			const rev = ensureExtraScope()
			if areaScope ~= nil and currentArea ~= nil and areaHoverNode == nil then
				const targetArea = currentArea
				areaHoverNode = Flux.withOwner(areaScope, function(): Flux.Node<boolean>
					const node = Interact.hover(targetArea)
					Flux.cleanup(node)
					return node
				end)
			end
			hoverOut = Flux.withOwner(extraScope, function(): Flux.Node<boolean>
				return Flux.computed(function(): boolean
					rev:get()
					const aHover = areaHoverNode
					return baseHover:get() or (if aHover ~= nil then aHover:get() else false)
				end)
			end)
		else
			hoverOut = baseHover
		end
		return (hoverOut :: any) :: Flux.Node<boolean>
	end

	const function ensureRawPress(): Flux.Node<boolean>
		if destroyed then
			return DEAD_BOOL_NODE
		end
		if pressOut ~= nil then
			return pressOut :: Flux.Node<boolean>
		end
		local basePress: Flux.Node<boolean>
		if held ~= nil then
			basePress = held
		else
			const created = Flux.withOwner(nil, function(): Flux.Node<boolean>
				return Interact.press(targetObj)
			end)
			bundledPressNode = created
			basePress = created
		end
		if hasHitArea then
			const rev = ensureExtraScope()
			if areaScope ~= nil and currentArea ~= nil and areaPressNode == nil then
				const targetArea = currentArea
				areaPressNode = Flux.withOwner(areaScope, function(): Flux.Node<boolean>
					const node = Interact.press(targetArea)
					Flux.cleanup(node)
					return node
				end)
			end
			pressOut = Flux.withOwner(extraScope, function(): Flux.Node<boolean>
				return Flux.computed(function(): boolean
					rev:get()
					const aPress = areaPressNode
					return basePress:get() or (if aPress ~= nil then aPress:get() else false)
				end)
			end)
		else
			pressOut = basePress
		end
		return (pressOut :: any) :: Flux.Node<boolean>
	end

	const function ensureShownPress(): Flux.Node<boolean>
		if destroyed then
			return DEAD_BOOL_NODE
		end
		if shownPress ~= nil then
			return shownPress :: Flux.Node<boolean>
		end
		if rawDisabled == true and not hasReactiveDisabled then
			const falseNode = Flux.withOwner(nil, makeFalseSignal)
			shownPress = falseNode
			return falseNode
		end
		const rawP = ensureRawPress()
		if hasReactiveDisabled then
			const dis = ensureDisabled()
			const gatedNode = Flux.withOwner(nil, function(): Flux.Node<boolean>
				return Flux.computed(function(): boolean
					return not dis:get() and rawP:get()
				end)
			end)
			shownPress = gatedNode
			return gatedNode
		end
		return rawP
	end

	const function ensureSelected(): Flux.Node<boolean>
		if destroyed then
			return DEAD_BOOL_NODE
		end
		if selectedNode == nil then
			selectedNode = Flux.withOwner(nil, function(): Flux.Node<boolean>
				return Interact.selected(targetObj)
			end)
		end
		return selectedNode :: Flux.Node<boolean>
	end

	const function destroy(_self: any?)
		if destroyed then
			return
		end
		destroyed = true
		liveDestroys.untrack(destroy)
		const stopAD = stopAliasDestroy
		if stopAD ~= nil then
			stopAliasDestroy = nil
			(stopAD :: () -> ())()
		end
		if stopSynthFollow ~= nil then
			const stopF = stopSynthFollow
			stopSynthFollow = nil
			stopF()
		end
		if synthKeyEntry ~= nil then
			unregisterSynthKey(targetObj, synthKeyEntry)
			synthKeyEntry = nil
		end
		if releaseBlockPointer ~= nil then
			const rel = releaseBlockPointer
			releaseBlockPointer = nil
			rel()
		end
		if restoreAutoButtonColor then
			restoreAutoButtonColor = false
			const okNow, nowAuto = Internal.readProp(targetObj, "AutoButtonColor")
			if okNow and nowAuto == false then
				Internal.tryWriteProp(targetObj, "AutoButtonColor", true)
			end
		end
		if beganConn ~= nil then
			beganConn:Disconnect()
			beganConn = nil
		end
		if endedConn ~= nil then
			endedConn:Disconnect()
			endedConn = nil
		end
		if activatedConn ~= nil then
			activatedConn:Disconnect()
			activatedConn = nil
		end
		if nonBtnSecondaryConn ~= nil then
			nonBtnSecondaryConn:Disconnect()
			nonBtnSecondaryConn = nil
		end
		if nonBtnTouchLongConn ~= nil then
			nonBtnTouchLongConn:Disconnect()
			nonBtnTouchLongConn = nil
		end
		const haWatch = hitAreaWatch
		if haWatch ~= nil then
			hitAreaWatch = nil
			(haWatch :: any):Destroy()
		end
		const visConn = visibleConn
		if visConn ~= nil then
			visibleConn = nil
			visConn:Disconnect()
		end
		const unmountFn = unmountHitAreaFn
		if unmountFn ~= nil then
			(unmountFn :: () -> ())()
		end
		currentArea = nil
		if inlineAreaScope ~= nil then
			const s = inlineAreaScope
			inlineAreaScope = nil
			s:Destroy()
		end
		const slot = holdSlot
		if slot ~= nil then
			slot:cancel()
		end
		const hEff = holdEffect
		if hEff ~= nil then
			holdEffect = nil
			(hEff :: any):Destroy()
		end
		const hsEff = hoverSoundEffect
		if hsEff ~= nil then
			hoverSoundEffect = nil
			(hsEff :: any):Destroy()
		end
		const siEff = syncInteractableEffect
		if siEff ~= nil then
			syncInteractableEffect = nil
			(siEff :: any):Destroy()
		end
		const rst = resetting
		if rst ~= nil then
			resetting = nil
			(rst :: any):Destroy()
		end
		const sStops = secondaryStops
		if sStops ~= nil then
			secondaryStops = nil
			for i = #sStops, 1, -1 do
				sStops[i]()
			end
		end
		if secondaryEntries ~= nil then
			table.clear(secondaryEntries)
		end
		if activationListeners ~= nil then
			table.clear(activationListeners)
		end
		if shownPress ~= nil then
			shownPress:Destroy()
			shownPress = nil
		end
		const eScope = extraScope
		if eScope ~= nil then
			extraScope = nil
			(eScope :: any):Destroy()
		end
		if withinScope ~= nil then
			const wScope = withinScope
			withinScope = nil
			ownHoverNode = nil
			wScope:Destroy()
		elseif ownHoverNode ~= nil then
			ownHoverNode:Destroy()
			ownHoverNode = nil
		end
		if bundledPressNode ~= nil then
			bundledPressNode:Destroy()
			bundledPressNode = nil
		end
		if selectedNode ~= nil then
			selectedNode:Destroy()
			selectedNode = nil
		end
		if disabledNode ~= nil then
			disabledNode:Destroy()
			disabledNode = nil
		end
		hoverOut = nil
		pressOut = nil
		if built ~= nil then
			if registry[targetInst] == built then
				registry[targetInst] = nil
				syncSecondaryTarget(targetInst)
			end
			if alias ~= nil and registry[alias :: Instance] == built then
				registry[alias :: Instance] = nil
				syncSecondaryTarget(alias :: Instance)
			end
		end
	end

	const ok, err = pcall(function()
		if opts.syncInteractable == true then
			if hasReactiveDisabled then
				const dis = ensureDisabled()
				syncInteractableEffect = Flux.withOwner(nil, function(): Flux.Node<nil>
					return Flux.effect(function()
						Internal.tryWriteProp(targetObj, "Interactable", not dis:get())
					end)
				end)
			else
				Internal.tryWriteProp(targetObj, "Interactable", rawDisabled ~= true)
			end
		end

		const fire = Flux.bindContext(function()
			const token = if opts.soundToken ~= nil then Flux.read(opts.soundToken) else nil
			if opts.onPress then
				opts.onPress(target)
			end
			if activationListeners ~= nil and next(activationListeners) ~= nil then
				for listener in table.clone(activationListeners) do
					if activationListeners[listener] then
						listener.run()
					end
				end
			end
			if hasFeedback then
				emitFeedback(handler, "press", feedbackSound, feedbackHaptics, token)
			end
		end)

		const function onActivated()
			pendingBegan = false
			if isDisabledNow() then
				return
			end
			if consumed then
				consumed = false
				return
			end
			fire()
		end

		const function onInputBegan(input: InputObject)
			if destroyed or isDisabledNow() or activePress or not isPressBeginInput(input) then
				return
			end
			pendingBegan = true
			consumed = false
			longPressedThisHold = false
			beganCount += 1
		end

		const function dispatchNonButtonSecondary(input: InputObject)
			if secondaryEntries == nil or next(secondaryEntries) == nil then
				return
			end
			for entry in table.clone(secondaryEntries) do
				if secondaryEntries ~= nil and secondaryEntries[entry] then
					entry.fn(input)
				end
			end
		end

		const function ensureNonButtonSecondaryConns()
			if nativeButton or destroyed then
				return
			end
			if nonBtnSecondaryConn == nil and (targetObj :: any).InputBegan ~= nil then
				nonBtnSecondaryConn = targetObj.InputBegan:Connect(function(input: InputObject)
					if destroyed or isDisabledNow() or Enum == nil then
						return
					end
					if input.UserInputType == Enum.UserInputType.MouseButton2 then
						const pos = input.Position
						if not Interact.covered(pos.X, pos.Y, targetObj, input) then
							dispatchNonButtonSecondary(input)
						end
					end
				end)
			end
			if nonBtnTouchLongConn == nil and (targetObj :: any).TouchLongPress ~= nil then
				nonBtnTouchLongConn = targetObj.TouchLongPress:Connect(
					function(positions: { Vector2 }, state: Enum.UserInputState)
						if destroyed or isDisabledNow() or Enum == nil or state ~= Enum.UserInputState.Begin then
							return
						end
						const pos = positions[1]
						if pos ~= nil and not Interact.covered(pos.X, pos.Y, targetObj) then
							const fakeTouch: any = {
								UserInputType = Enum.UserInputType.Touch,
								UserInputState = Enum.UserInputState.Begin,
								KeyCode = (Enum.KeyCode :: any).Unknown,
								Position = pos,
							}
							dispatchNonButtonSecondary(fakeTouch :: InputObject)
						end
					end
				)
			end
		end

		if nativeButton then
			if (targetObj :: any).InputBegan ~= nil then
				beganConn = targetObj.InputBegan:Connect(onInputBegan)
			end
			if (targetObj :: any).InputEnded ~= nil then
				endedConn = targetObj.InputEnded:Connect(function(input: InputObject)
					if isPressBeginInput(input) then
						pendingBegan = false
					end
				end)
			end
			activatedConn = (targetObj :: GuiButton).Activated:Connect(onActivated)
		else
			if (targetObj :: any).InputBegan ~= nil then
				beganConn = targetObj.InputBegan:Connect(function(input: InputObject)
					onInputBegan(input)
					if destroyed or isDisabledNow() or stopSynthFollow ~= nil or not Pointer.isPrimary(input) then
						return
					end
					const pos = input.Position
					const startX, startY = pos.X, pos.Y
					if Interact.covered(startX, startY, targetObj, input) then
						return
					end
					if not IS_ROBLOX then
						return
					end
					const isTouch = Enum ~= nil and input.UserInputType == Enum.UserInputType.Touch
					local slopExceeded = false
					stopSynthFollow = Pointer.follow(input, function(at: Vector2)
						if isTouch and not slopExceeded then
							const dx = at.X - startX
							const dy = at.Y - startY
							const limit = Pointer.SLOP * math.max(Geometry.scaleOf(targetObj), 1e-6)
							if dx * dx + dy * dy > limit * limit then
								slopExceeded = true
							end
						end
					end, function(canceled: boolean)
						stopSynthFollow = nil
						pendingBegan = false
						if canceled or destroyed or isDisabledNow() or (isTouch and slopExceeded) then
							return
						end
						const endPos = input.Position
						if
							pointInTarget(endPos.X, endPos.Y, targetObj)
							and not Interact.covered(endPos.X, endPos.Y, targetObj, input)
						then
							onActivated()
						end
					end, { target = targetObj })
				end)
			end
			if not IS_ROBLOX and (targetObj :: any).InputEnded ~= nil then
				endedConn = targetObj.InputEnded:Connect(function(input: InputObject)
					if not Pointer.isPrimary(input) then
						return
					end
					const wasPending = pendingBegan
					pendingBegan = false
					if not wasPending or destroyed or isDisabledNow() then
						return
					end
					const endPos = input.Position
					if endPos == nil or pointInTarget(endPos.X, endPos.Y, targetObj) then
						onActivated()
					end
				end)
			end
			const keyEntry: SynthKeyEntry = {
				target = targetObj,
				onKeyBegin = onInputBegan,
				onKeyActivate = onActivated,
			}
			synthKeyEntry = keyEntry
			registerSynthKey(targetObj, keyEntry)
		end

		if hasHitArea then
			const function unmountHitArea()
				if areaScope == nil then
					return
				end
				areaHoverNode = nil
				areaPressNode = nil
				const rev: Flux.State<number>? = areaRev
				if rev ~= nil and not destroyed then
					(rev :: any):set(((rev :: any):peek() or 0) + 1)
				end
				if secondaryEntries ~= nil then
					for entry in secondaryEntries do
						if entry.areaConn ~= nil then
							entry.areaConn:Disconnect()
							entry.areaConn = nil
						end
					end
				end
				const s = areaScope
				areaScope = nil
				s:Destroy()
			end
			unmountHitAreaFn = unmountHitArea

			const function mountHitArea(targetArea: GuiButton)
				if areaScope ~= nil or destroyed then
					return
				end
				setInputSinkActivate(targetArea)
				const builtScope = Flux.withOwner(nil, function(): Flux.Scope
					return Flux.scope(function()
						if hoverOut ~= nil then
							areaHoverNode = Interact.hover(targetArea)
							Flux.cleanup(areaHoverNode :: Flux.Node<boolean>)
						end
						if pressOut ~= nil then
							areaPressNode = Interact.press(targetArea)
							Flux.cleanup(areaPressNode :: Flux.Node<boolean>)
						end
						if (targetArea :: any).InputBegan ~= nil then
							Flux.cleanup(targetArea.InputBegan:Connect(onInputBegan))
						end
						if (targetArea :: any).InputEnded ~= nil then
							Flux.cleanup(targetArea.InputEnded:Connect(function(input: InputObject)
								if isPressBeginInput(input) then
									pendingBegan = false
								end
							end))
						end
						Flux.cleanup(targetArea.Activated:Connect(onActivated))
					end)
				end)
				areaScope = builtScope
				if secondaryEntries ~= nil then
					for entry in secondaryEntries do
						if entry.areaConn == nil and (targetArea :: any).SecondaryActivated ~= nil then
							entry.areaConn = targetArea.SecondaryActivated:Connect(entry.fn)
						end
					end
				end
				const rev: Flux.State<number>? = areaRev
				if rev ~= nil and not destroyed then
					(rev :: any):set(((rev :: any):peek() or 0) + 1)
				end
			end

			const function syncHitArea()
				const targetArea = currentArea
				if targetArea ~= nil and targetArea.Visible ~= false then
					mountHitArea(targetArea)
				else
					unmountHitArea()
				end
			end

			const function bindHitArea(nextArea: GuiButton?)
				if nextArea == currentArea then
					return
				end
				const oldConn = visibleConn
				if oldConn ~= nil then
					visibleConn = nil
					oldConn:Disconnect()
				end
				unmountHitArea()
				currentArea = nextArea
				if nextArea ~= nil and not destroyed then
					syncHitArea()
					const sigFn: any = (nextArea :: any).GetPropertyChangedSignal
					if type(sigFn) == "function" then
						visibleConn = (sigFn :: (any, string) -> RBXScriptSignal)(nextArea, "Visible"):Connect(
							syncHitArea
						)
					end
				end
			end

			const areaNode: Flux.Node<GuiButton?>? = hitAreaNode
			if areaNode ~= nil then
				hitAreaWatch = Flux.withOwner(nil, function(): Flux.Node<nil>
					return Flux.effect(function()
						bindHitArea(areaNode:get())
					end)
				end)
			elseif staticHitArea ~= nil then
				bindHitArea(staticHitArea)
			end
		end

		const function attachSecondaryActivated(fn: (InputObject) -> ()): () -> ()
			if destroyed then
				return NOOP
			end
			const nativeConn: RBXScriptConnection? = if nativeButton
				then (targetObj :: GuiButton).SecondaryActivated:Connect(fn)
				else nil
			if not nativeButton then
				ensureNonButtonSecondaryConns()
			end
			const targetArea = currentArea
			const created: SecondaryEntry = {
				fn = fn,
				nativeConn = nativeConn,
				areaConn = if hasHitArea
						and areaScope ~= nil
						and targetArea ~= nil
						and (targetArea :: any).SecondaryActivated ~= nil
					then targetArea.SecondaryActivated:Connect(fn)
					else nil,
			}
			if secondaryEntries == nil then
				secondaryEntries = {}
			end
			(secondaryEntries :: { [SecondaryEntry]: true })[created] = true
			local disconnected = false
			local stop: () -> ()
			stop = function()
				if disconnected then
					return
				end
				disconnected = true
				if created.nativeConn ~= nil then
					created.nativeConn:Disconnect()
					created.nativeConn = nil
				end
				if secondaryStops ~= nil then
					const idx = table.find(secondaryStops, stop)
					if idx ~= nil then
						table.remove(secondaryStops, idx)
					end
				end
				if created.areaConn ~= nil then
					created.areaConn:Disconnect()
					created.areaConn = nil
				end
				if secondaryEntries ~= nil then
					secondaryEntries[created] = nil
				end
			end
			if secondaryStops == nil then
				secondaryStops = { stop }
			else
				table.insert(secondaryStops, stop)
			end
			return stop
		end

		const function isHeldNow(): boolean
			if pressOut ~= nil then
				return pressOut:peek() == true
			end
			if held ~= nil then
				return held:peek() == true
			end
			return pendingBegan or activePress
		end

		const function consume()
			if destroyed or not isHeldNow() then
				return
			end
			if resetting == nil and not (onLongPress or holdRepeat) then
				handledBegan = beganCount
				const rawP = ensureRawPress()
				resetting = Flux.untrack(function(): Flux.Node<nil>
					return Flux.withOwner(nil, function(): Flux.Node<nil>
						local wasPressed = rawP:peek() or pendingBegan
						return Flux.effect(function()
							const now = rawP:get()
							if not now then
								activePress = false
								handledBegan = beganCount
								wasPressed = false
								return
							end
							if isDisabledNow() then
								wasPressed = now
								return
							end
							activePress = true
							if not wasPressed then
								if beganCount ~= handledBegan then
									handledBegan = beganCount
								else
									consumed = false
								end
							end
							wasPressed = now
						end)
					end)
				end)
			end
			activePress = true
			consumed = true
		end

		const fireLongPress = if onLongPress ~= nil and not holdRepeat
			then Flux.bindContext(function()
				if destroyed or isDisabledNow() or longPressedThisHold then
					return
				end
				longPressedThisHold = true
				consumed = true
				if holdSlot ~= nil then
					holdSlot:cancel()
				end
				if isHeldNow() then
					activePress = true
				end
				(onLongPress :: (T) -> ())(target)
				if hasFeedback then
					emitFeedback(
						handler,
						"press",
						feedbackSound,
						feedbackHaptics,
						if opts.soundToken ~= nil then Flux.read(opts.soundToken) else nil
					)
				end
			end)
			else nil

		if onLongPress ~= nil or holdRepeat ~= nil then
			const rawP = ensureRawPress()
			const slot = Flux.withOwner(nil, Flux.Clock.slot)
			holdSlot = slot
			holdEffect = Flux.withOwner(nil, function(): Flux.Node<nil>
				return Flux.effect(function()
					const heldNow = rawP:get()
					slot:cancel()
					if not heldNow then
						activePress = false
						longPressedThisHold = false
						handledBegan = beganCount
						return
					end
					if isDisabledNow() then
						return
					end
					activePress = true
					if beganCount ~= handledBegan then
						handledBegan = beganCount
					else
						consumed = false
						longPressedThisHold = false
					end
					if holdRepeat ~= nil then
						const delay = holdRepeat.delay or REPEAT_DELAY
						const interval = holdRepeat.interval or REPEAT_INTERVAL
						consumed = true
						Flux.untrack(function()
							Flux.withOwner(nil, fire)
						end)
						const function step()
							if destroyed or not rawP:peek() or isDisabledNow() then
								return
							end
							fire()
							if not destroyed and rawP:peek() and not isDisabledNow() then
								slot:delay(interval, step)
							end
						end
						slot:delay(delay, step)
					elseif fireLongPress ~= nil and not consumed and not longPressedThisHold then
						const runLongPress = fireLongPress
						const delay = opts.longPressDelay or DEFAULT_LONG_PRESS_DELAY
						slot:delay(delay, function()
							if destroyed or not rawP:peek() or isDisabledNow() or consumed or longPressedThisHold then
								return
							end
							runLongPress()
						end)
					end
				end)
			end)
		end

		if fireLongPress ~= nil and nativeButton then
			attachSecondaryActivated(function(input: InputObject)
				if Enum ~= nil and input.UserInputType == Enum.UserInputType.Touch and not isDisabledNow() then
					fireLongPress()
				end
			end)
		end

		if opts.hoverSound ~= nil and opts.hoverSound ~= false and hasFeedback then
			const hNode = ensureHover()
			hoverSoundEffect = Flux.withOwner(nil, function(): Flux.Node<nil>
				return Flux.effect(function()
					if Flux.read(opts.hoverSound) == true and hNode:get() and not isDisabledNow() then
						Flux.untrack(function()
							emitFeedback(handler, "hover", feedbackSound, feedbackHaptics, nil)
						end)
					end
				end)
			end)
		end

		const methods = {
			activate = function()
				if not isDisabledNow() then
					fire()
				end
			end,
			activated = function(fn: () -> ()): () -> ()
				const listener = { run = fn }
				if not destroyed then
					if activationListeners == nil then
						activationListeners = { [listener] = true }
					else
						activationListeners[listener] = true
					end
				end
				const unsub = function()
					if activationListeners ~= nil then
						activationListeners[listener] = nil
					end
				end
				if not destroyed and Flux.getOwner() ~= nil then
					Flux.cleanup(unsub)
				end
				return unsub
			end,
			secondaryActivated = function(fn: (InputObject) -> ()): () -> ()
				const stop = attachSecondaryActivated(fn)
				if not destroyed and Flux.getOwner() ~= nil then
					Flux.cleanup(stop)
				end
				return stop
			end,
			consume = consume,
			Destroy = destroy,
		}
		const created = (
			table.freeze(setmetatable(methods, {
				__index = function(_, key: string): any
					if key == "hover" then
						return ensureHover()
					elseif key == "press" then
						return ensureShownPress()
					elseif key == "selected" then
						return ensureSelected()
					elseif key == "disabled" then
						return ensureDisabled()
					end
					return nil
				end,
			})) :: any
		) :: Pressable
		built = created
		releases[created] = onActivated
		if hasDestroying(targetObj) then
			const prior = registry[targetInst]
			if prior ~= nil and prior ~= created then
				prior:Destroy()
			end
			registry[targetInst] = created
			syncSecondaryTarget(targetInst)
			Handles.onDestroying(targetInst, destroy)
		end
		if hasDestroying(alias) then
			const aliasInst = alias :: Instance
			registry[aliasInst] = created
			syncSecondaryTarget(aliasInst)
			stopAliasDestroy = Handles.onDestroying(aliasInst, function()
				if registry[aliasInst] == created then
					registry[aliasInst] = nil
					syncSecondaryTarget(aliasInst)
				end
			end)
		end
	end)
	if not ok then
		destroy()
		error(err, 0)
	end
	liveDestroys.track(destroy)
	if Flux.getOwner() ~= nil then
		Flux.cleanup(destroy)
	end
	return built :: Pressable
end

--[[
Looks up the live `Pressable` handle registered for `instance` (or its `Options.as` alias), returning `nil` if none is
attached.

[Open Documentation](https://flux.kohl.gg/api/Pressable#of)
]]
function Pressable.of(instance: Instance): Pressable?
	return if hasDestroying(instance) then registry[instance] else nil
end

local secondaryTargetCount = 0
local secondaryInputStop: (() -> ())? = nil

const function listenSecondary()
	if secondaryInputStop ~= nil then
		return
	end
	secondaryInputStop = Flux.withOwner(nil, function(): () -> ()
		return Input.onInputBegan(function(input: InputObject, _processed: boolean, source: PluginGui?)
			if input.KeyCode ~= Enum.KeyCode.ButtonX then
				return
			end
			if IS_ROBLOX and source == nil and game:GetService("GuiService").MenuIsOpen then
				return
			end
			const selected = currentSelectedObject()
			if selected == nil or PluginHost.of(selected) ~= source then
				return
			end
			const entry = secondaryTargetEntries[selected]
			if entry ~= nil then
				entry.handler()
			end
		end)
	end)
end

const function unlistenSecondary()
	if secondaryInputStop ~= nil then
		const stop = secondaryInputStop
		secondaryInputStop = nil
		stop()
	end
end

--[[
Attaches secondary-action listeners (right-click, touch long-press, and gamepad `ButtonX` when selected) to `target`
(both `GuiButton` and non-`GuiButton` `GuiObject` targets) and invokes `options.onSecondary(position)` when triggered.
On `Pressable` targets (including non-`GuiButton` surfaces and aliases), touch long-press consumes the active press.
Returns an idempotent detach function registered with `Destroying` and the active Flux scope.

[Open Documentation](https://flux.kohl.gg/api/Pressable#secondary)
]]
function Pressable.secondary(target: GuiObject, options: SecondaryOptions): () -> ()
	const targetInst: Instance = target :: Instance
	const existing = secondaryTargetEntries[targetInst]
	if existing ~= nil then
		existing.detach()
	end
	const run = Flux.bindContext(options.onSecondary)
	const function fire(position: Vector2)
		if Flux.read(options.disabled) ~= true then
			run(position)
		end
	end
	const function middle()
		const position = target.AbsolutePosition
		const size = target.AbsoluteSize
		fire(Vector2.new(position.X + size.X / 2, position.Y + size.Y / 2))
	end
	const function consumeActive()
		const held = if hasDestroying(target) then registry[targetInst] else nil
		if held ~= nil then
			held.consume()
		end
	end

	const connections: { RBXScriptConnection } = {}
	local detached = false
	local nativeStop: (() -> ())? = nil
	local boundPressable: Pressable? = nil
	local stopPlugin: () -> () = NOOP
	local syncBinding: () -> () = NOOP
	local clearBindings: () -> () = NOOP

	if IS_ROBLOX then
		const function activated(input: InputObject)
			const touch = input.UserInputType == Enum.UserInputType.Touch
			if detached or Flux.read(options.disabled) == true or (touch and options.longPress == false) then
				return
			end
			if input.KeyCode == Enum.KeyCode.ButtonX then
				return
			end
			if touch then
				consumeActive()
			end
			fire(Vector2.new(input.Position.X, input.Position.Y))
		end

		clearBindings = function()
			const stopNative = nativeStop
			if stopNative ~= nil then
				nativeStop = nil
				(stopNative :: () -> ())()
			end
			for _, each in connections do
				each:Disconnect()
			end
			table.clear(connections)
			boundPressable = nil
		end

		syncBinding = function()
			if detached then
				return
			end
			const attached = if hasDestroying(target) then registry[targetInst] else nil
			if attached == boundPressable and (attached ~= nil or #connections > 0) then
				return
			end
			clearBindings()
			boundPressable = attached
			if attached ~= nil then
				nativeStop = Flux.withOwner(nil, function(): () -> ()
					return attached.secondaryActivated(activated)
				end)
			elseif isNativeGuiButton(target) then
				table.insert(connections, (target :: GuiButton).SecondaryActivated:Connect(activated))
			else
				table.insert(
					connections,
					target.InputBegan:Connect(function(input: InputObject)
						if detached or Flux.read(options.disabled) == true then
							return
						end
						if input.UserInputType == Enum.UserInputType.MouseButton2 then
							const pos = input.Position
							if not Interact.covered(pos.X, pos.Y, target, input) then
								fire(Vector2.new(pos.X, pos.Y))
							end
						end
					end)
				)
				if options.longPress ~= false then
					table.insert(
						connections,
						target.TouchLongPress:Connect(function(positions: { Vector2 }, state: Enum.UserInputState)
							if
								detached
								or Flux.read(options.disabled) == true
								or state ~= Enum.UserInputState.Begin
							then
								return
							end
							const pos = positions[1]
							if pos ~= nil and not Interact.covered(pos.X, pos.Y, target) then
								consumeActive()
								fire(pos)
							end
						end)
					)
				end
			end
		end

		syncBinding()
		stopPlugin = PluginHost.watchAncestry(target)
	end

	local entry: SecondaryTargetEntry
	const function detach()
		if detached then
			return
		end
		detached = true
		liveDestroys.untrack(detach)
		clearBindings()
		stopPlugin()
		if secondaryTargetEntries[targetInst] == entry then
			secondaryTargetEntries[targetInst] = nil
			entry.stopDestroying()
			secondaryTargetCount -= 1
			if secondaryTargetCount == 0 then
				unlistenSecondary()
			end
		end
	end
	entry = {
		handler = middle,
		detach = detach,
		stopDestroying = Handles.onDestroying(target, detach),
		sync = syncBinding,
	}
	secondaryTargetEntries[targetInst] = entry
	secondaryTargetCount += 1
	listenSecondary()
	liveDestroys.track(detach)
	if Flux.getOwner() ~= nil then
		Flux.cleanup(detach)
	end
	return detach
end

--[[
Attaches press, hover, selection, disabled gating, optional inline `hitArea` expansion, cross-device long-press or
hold-repeat behavior, and ambient feedback to `target` (`GuiButton` or any `GuiObject`), returning a `Pressable` handle
(cleaned up on owning scope disposal or target destruction).

[Open Documentation](https://flux.kohl.gg/api/Pressable#new)
]]
function Pressable.new<T>(target: T & GuiObject, options: Options<T>?): Pressable
	return pressable(target, options, nil)
end

const function reset()
	liveDestroys.reset()
	if next(secondaryTargetEntries) ~= nil then
		for _, entry in table.clone(secondaryTargetEntries) do
			entry.detach()
		end
		table.clear(secondaryTargetEntries)
	end
	secondaryTargetCount = 0
	unlistenSecondary()
	table.clear(synthKeyEntries)
	synthKeyCount = 0
	unlistenSynthKeys()
	Handles.clear(registry)
	table.clear(releases)
end

Testing.register("Pressable", {
	reset = reset,
	tracked = liveDestroys.count,
	with = function<T>(target: T & GuiObject, options: Options<T>?, held: Flux.Node<boolean>): Pressable
		return pressable(target, options, held)
	end,
	release = function(handle: Pressable)
		releases[handle]()
	end,
	secondaryCount = function(): number
		return secondaryTargetCount
	end,
	secondaryPress = function(target: GuiObject): boolean
		const entry = secondaryTargetEntries[target :: Instance]
		if entry == nil then
			return false
		end
		entry.handler()
		return true
	end,
})

return table.freeze(Pressable)
