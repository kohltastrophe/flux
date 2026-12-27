--!strict
--!optimize 2
--[[
Press behavior for a `GuiButton`: activation by mouse, touch, gamepad A, and Enter on a selected button, ambient
feedback via `Pressable.provide`, disabled state gating, and optional long-press and hold-to-repeat support. Exposes
`hover`, `press`, gamepad `selected`, and `disabled` nodes.

```luau
const pressable = Pressable.new(button, { disabled = props.disabled, onPress = save })
```

[Open Documentation](https://flux.kohl.gg/guide/packages/primitives)
]]

const Flux = require("./Flux")
const Geometry = require("./Geometry")
const Handles = require("./Handles")
const Input = require("./Input")
const Interact = require("./Interact")
const Internal = require("./Internal")
const LayerHost = require("./LayerHost")
const PluginHost = require("./PluginHost")
const Testing = require("./Testing")

const Enum = Flux.Compat.Enum
const UDim2 = Flux.Compat.UDim2
const Vector2 = Flux.Compat.Vector2

--[[
Feedback event emitted to `Config.onFeedback` or `Options.onFeedback` when a button is hovered or pressed.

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
Configuration passed to `Pressable.new`.

[Open Documentation](https://flux.kohl.gg/api/Pressable#options)
]]
export type Options = {
	-- Reactive flag that blocks activation, feedback, and press state while `true`.
	disabled: Flux.Reactive<boolean>?,
	-- Called when the button is activated via pointer, touch, gamepad A, or Enter on the selected button.
	onPress: ((button: GuiButton) -> ())?,
	--[[
	Called on touch long press; ignored when `holdRepeat` is set.

	[Open Documentation](https://flux.kohl.gg/api/Pressable#options)
	]]
	onLongPress: ((button: GuiButton) -> ())?,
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
	-- When `true`, emits a `"hover"` feedback event when the button becomes hovered while enabled (`false` by default).
	hoverSound: boolean?,
	-- Custom feedback handler overriding any ambient `Pressable.provide` handler.
	onFeedback: ((event: FeedbackEvent) -> ())?,
	-- When `true`, passes `within = true` to `Interact.hover` so descendant buttons do not break hover.
	within: boolean?,
	-- Optional alias `Instance` under which `Pressable.of(alias)` also resolves this handle.
	as: Instance?,
	-- Expanded hit-area button (or reactive node from `Pressable.hitArea`) whose events mirror onto `button`, or `false` to disable.
	hitArea: (GuiButton | Flux.Node<TextButton?> | Flux.Node<GuiButton?> | false)?,
	--[[
	When `true`, mirrors `not disabled` onto `button.Interactable` (default `false` so disabled hover tooltips stay
	intact unless opted in).

	[Open Documentation](https://flux.kohl.gg/api/Pressable#options)
	]]
	syncInteractable: boolean?,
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
Sizing preset passed to `Pressable.target` and `Pressable.hitArea`: `"auto"` (or `true`), `"compact"` (capped at 32px),
or `false` to disable expansion.

[Open Documentation](https://flux.kohl.gg/api/Pressable#hittargetmode)
]]
export type HitTargetMode = "auto" | "compact" | boolean

--[[
Interactive button handle returned by `Pressable.new` and `Pressable.of`.

[Open Documentation](https://flux.kohl.gg/api/Pressable#pressable-1)
]]
export type Pressable = {
	--[[
	Read-only boolean node that is `true` while a pointer hovers the button or its hit area.

	[Open Documentation](https://flux.kohl.gg/api/Pressable#pressable-1)
	]]
	read hover: Flux.Node<boolean>,
	--[[
	Read-only boolean node that is `true` while the button or its hit area is held down and not disabled.

	[Open Documentation](https://flux.kohl.gg/api/Pressable#pressable-1)
	]]
	read press: Flux.Node<boolean>,
	--[[
	Read-only boolean node tracking whether the button is currently `GuiService.SelectedObject`.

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
	Marks the active press as already handled so its release will not trigger `Activated`.

	[Open Documentation](https://flux.kohl.gg/api/Pressable#pressable-1)
	]]
	read consume: () -> (),
	--[[
	Subscribes `handler` to run on activation and returns an unsubscribe function.

	[Open Documentation](https://flux.kohl.gg/api/Pressable#pressable-1)
	]]
	read activated: (handler: () -> ()) -> () -> (),
	--[[
	Subscribes `handler` to `SecondaryActivated` across the button and any mounted `hitArea`, returning an unsubscribe
	function.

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
const IS_ROBLOX = game ~= nil
const SINK_ACTIVATE: any = if Enum ~= nil and Enum.InputSink ~= nil then Enum.InputSink.Activate else nil

const function setInputSinkActivate(gui: GuiButton)
	if IS_ROBLOX and SINK_ACTIVATE ~= nil then
		Internal.tryWriteProp(gui, "InputSink", SINK_ACTIVATE)
	end
end

const function isPressBeginInput(input: any): boolean
	if input == nil or Enum == nil then
		return false
	end
	const kind = input.UserInputType
	if kind == Enum.UserInputType.MouseButton1 or kind == Enum.UserInputType.Touch then
		return true
	end
	const key = input.KeyCode
	return key == Enum.KeyCode.ButtonA or key == Enum.KeyCode.Return or key == Enum.KeyCode.KeypadEnter
end

--- @ignore
type SecondaryTargetEntry = {
	handler: () -> (),
	detach: () -> (),
	stopDestroying: () -> (),
	sync: () -> (),
}

const registry: { [Instance]: Pressable } = {}
const secondaryTargetEntries: { [Instance]: SecondaryTargetEntry } = {}
const releases: { [Pressable]: () -> () } = setmetatable({}, { __mode = "k" }) :: any
const liveDestroys = Testing.tracker()
const NOOP = function() end
const EMPTY_OPTS: Options = (table.freeze({}) :: any) :: Options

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

const function pressable(button: GuiButton, options: Options?, held: Flux.Node<boolean>?): Pressable
	if hasDestroying(button) then
		const existing = registry[button]
		if existing ~= nil then
			existing:Destroy()
		end
	end
	const opts: Options = options or EMPTY_OPTS
	const ambient = ConfigContext:get()
	const handler: ((FeedbackEvent) -> ())? = opts.onFeedback or (if ambient ~= nil then ambient.onFeedback else nil)
	const rawHitArea = opts.hitArea
	const hitAreaNode: Flux.Node<GuiButton?>? = if rawHitArea and Flux.isNode(rawHitArea)
		then rawHitArea :: any
		else nil
	const staticHitArea: GuiButton? = if rawHitArea and hitAreaNode == nil
		then (rawHitArea :: any) :: GuiButton
		else nil
	const hasHitArea = hitAreaNode ~= nil or staticHitArea ~= nil
	const onLongPress = opts.onLongPress
	const holdRepeat = opts.holdRepeat
	const rawDisabled = opts.disabled
	const hasReactiveDisabled = Flux.isReactive(rawDisabled)
	const feedbackSound = opts.sound ~= false
	const feedbackHaptics = opts.haptics ~= false
	const hasFeedback = handler ~= nil and (feedbackSound or feedbackHaptics)

	setInputSinkActivate(button)

	local consumed = false
	local activePress = false
	local beganCount = 0
	local handledBegan = 0
	local destroyed = false
	local built: Pressable? = nil

	local disabledNode: Flux.Node<boolean>? = nil
	local ownHoverNode: Flux.Node<boolean>? = nil
	local bundledPressNode: Flux.Node<boolean>? = nil
	local selectedNode: Flux.Node<boolean>? = nil
	local beganConn: RBXScriptConnection? = nil
	local activatedConn: RBXScriptConnection? = nil
	local extraScope: Flux.Scope? = nil
	local holdSlot: Flux.ClockSlot? = nil
	local activationListeners: { [{ run: () -> () }]: boolean }? = nil
	--- @ignore
	type SecondaryEntry = { fn: (InputObject) -> (), areaConn: RBXScriptConnection? }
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
	local shownPress: Flux.Node<boolean>? = nil
	local stopDestroy: (() -> ())? = nil
	local stopAliasDestroy: (() -> ())? = nil
	const alias = opts.as

	const function destroy(_self: any?)
		if destroyed then
			return
		end
		destroyed = true
		liveDestroys.untrack(destroy)
		const stopD = stopDestroy
		if stopD ~= nil then
			stopDestroy = nil
			(stopD :: () -> ())()
		end
		const stopAD = stopAliasDestroy
		if stopAD ~= nil then
			stopAliasDestroy = nil
			(stopAD :: () -> ())()
		end
		if beganConn ~= nil then
			beganConn:Disconnect()
			beganConn = nil
		end
		if activatedConn ~= nil then
			activatedConn:Disconnect()
			activatedConn = nil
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
		if ownHoverNode ~= nil then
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
		if built ~= nil then
			if registry[button] == built then
				registry[button] = nil
				syncSecondaryTarget(button)
			end
			if alias ~= nil and registry[alias :: Instance] == built then
				registry[alias :: Instance] = nil
				syncSecondaryTarget(alias :: Instance)
			end
		end
	end

	const ok, err = pcall(function()
		local disabled: Flux.Node<boolean>
		if hasReactiveDisabled then
			disabled = Flux.withOwner(nil, function(): Flux.Node<boolean>
				return Flux.computed(function(): boolean
					return Flux.read(rawDisabled) == true
				end)
			end)
		else
			disabled = Flux.withOwner(nil, if rawDisabled == true then makeTrueSignal else makeFalseSignal)
		end
		disabledNode = disabled

		if opts.syncInteractable == true then
			if hasReactiveDisabled then
				syncInteractableEffect = Flux.withOwner(nil, function(): Flux.Node<nil>
					return Flux.effect(function()
						Internal.tryWriteProp(button, "Interactable", not disabled:get())
					end)
				end)
			else
				Internal.tryWriteProp(button, "Interactable", not disabled:peek())
			end
		end

		const function onInputBegan(input: InputObject)
			if destroyed or disabled:peek() or activePress or not isPressBeginInput(input) then
				return
			end
			consumed = false
			beganCount += 1
		end

		const ownHover, bundledPress, selected = Flux.withOwner(
			nil,
			function(): (Flux.Node<boolean>, Flux.Node<boolean>?, Flux.Node<boolean>)
				const h = Interact.hover(button, if opts.within == true then WITHIN else nil)
				ownHoverNode = h
				const p: Flux.Node<boolean>? = if held == nil then Interact.press(button) else nil
				bundledPressNode = p
				const s = Interact.selected(button)
				selectedNode = s
				return h, p, s
			end
		)
		if (button :: any).InputBegan ~= nil then
			beganConn = button.InputBegan:Connect(onInputBegan)
		end
		const ownPress: Flux.Node<boolean> = held or (bundledPress :: Flux.Node<boolean>)
		local hover: Flux.Node<boolean> = ownHover
		local press: Flux.Node<boolean> = ownPress

		local areaRev: Flux.State<number>? = nil
		local areaHoverNode: Flux.Node<boolean>? = nil
		local areaPressNode: Flux.Node<boolean>? = nil
		if hasHitArea then
			const builtScope, nodes = Flux.withOwner(
				nil,
				function(): (
					Flux.Scope,
					{ rev: Flux.State<number>, hover: Flux.Node<boolean>, press: Flux.Node<boolean> }
				)
					return Flux.scope(function()
						const rev = Flux.signal(0)
						const h = Flux.computed(function(): boolean
							rev:get()
							const aHover = areaHoverNode
							return ownHover:get() or (if aHover ~= nil then aHover:get() else false)
						end)
						const p = Flux.computed(function(): boolean
							rev:get()
							const aPress = areaPressNode
							return ownPress:get() or (if aPress ~= nil then aPress:get() else false)
						end)
						return { rev = rev, hover = h, press = p }
					end)
				end
			)
			extraScope = builtScope
			areaRev = nodes.rev
			hover = nodes.hover
			press = nodes.press
		end

		const fire = Flux.bindContext(function()
			const token = if opts.soundToken ~= nil then Flux.read(opts.soundToken) else nil
			if opts.onPress then
				opts.onPress(button)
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
			if disabled:peek() then
				return
			end
			if consumed then
				consumed = false
				return
			end
			fire()
		end
		activatedConn = button.Activated:Connect(onActivated)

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
				const builtScope, nodes = Flux.withOwner(
					nil,
					function(): (Flux.Scope, { hover: Flux.Node<boolean>, press: Flux.Node<boolean> })
						return Flux.scope(function(): { hover: Flux.Node<boolean>, press: Flux.Node<boolean> }
							const aHover = Interact.hover(targetArea)
							const aPress = Interact.press(targetArea)
							if (targetArea :: any).InputBegan ~= nil then
								Flux.cleanup(targetArea.InputBegan:Connect(onInputBegan))
							end
							Flux.cleanup(targetArea.Activated:Connect(onActivated))
							return { hover = aHover, press = aPress }
						end)
					end
				)
				areaScope = builtScope
				areaHoverNode = nodes.hover
				areaPressNode = nodes.press
				if secondaryEntries ~= nil then
					for entry in secondaryEntries do
						if entry.areaConn == nil then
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

			const areaNode = hitAreaNode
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

		const function secondaryActivated(fn: (InputObject) -> ()): () -> ()
			if destroyed then
				return NOOP
			end
			const native = button.SecondaryActivated:Connect(fn)
			local entry: SecondaryEntry? = nil
			if hasHitArea then
				const targetArea = currentArea
				const created: SecondaryEntry = {
					fn = fn,
					areaConn = if areaScope ~= nil and targetArea ~= nil
						then targetArea.SecondaryActivated:Connect(fn)
						else nil,
				}
				entry = created
				if secondaryEntries == nil then
					secondaryEntries = {}
				end
				(secondaryEntries :: { [SecondaryEntry]: true })[created] = true
			end
			local disconnected = false
			local stop: () -> ()
			stop = function()
				if disconnected then
					return
				end
				disconnected = true
				native:Disconnect()
				if secondaryStops ~= nil then
					const idx = table.find(secondaryStops, stop)
					if idx ~= nil then
						table.remove(secondaryStops, idx)
					end
				end
				if entry ~= nil then
					if entry.areaConn ~= nil then
						entry.areaConn:Disconnect()
						entry.areaConn = nil
					end
					if secondaryEntries ~= nil then
						secondaryEntries[entry] = nil
					end
				end
			end
			if secondaryStops == nil then
				secondaryStops = { stop }
			else
				table.insert(secondaryStops, stop)
			end
			return stop
		end

		const function consume()
			if destroyed or not press:peek() then
				return
			end
			if resetting == nil and not (onLongPress or holdRepeat) then
				handledBegan = beganCount
				resetting = Flux.untrack(function(): Flux.Node<nil>
					return Flux.withOwner(nil, function(): Flux.Node<nil>
						local wasPressed = press:peek()
						return Flux.effect(function()
							const now = press:get()
							if not now then
								activePress = false
								handledBegan = beganCount
								wasPressed = false
								return
							end
							if disabled:peek() then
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

		if onLongPress or holdRepeat then
			local repeatSlot: Flux.ClockSlot? = nil
			if holdRepeat then
				const slot = Flux.withOwner(nil, Flux.Clock.slot)
				holdSlot = slot
				repeatSlot = slot
			end
			holdEffect = Flux.withOwner(nil, function(): Flux.Node<nil>
				return Flux.effect(function()
					const heldNow = press:get()
					if repeatSlot ~= nil then
						repeatSlot:cancel()
					end
					if not heldNow then
						activePress = false
						handledBegan = beganCount
						return
					end
					if disabled:peek() then
						return
					end
					activePress = true
					if beganCount ~= handledBegan then
						handledBegan = beganCount
					else
						consumed = false
					end
					if holdRepeat and repeatSlot ~= nil then
						const activeSlot = repeatSlot
						const delay = holdRepeat.delay or REPEAT_DELAY
						const interval = holdRepeat.interval or REPEAT_INTERVAL
						consumed = true
						Flux.untrack(function()
							Flux.withOwner(nil, fire)
						end)
						const function step()
							if destroyed or not press:peek() or disabled:peek() then
								return
							end
							fire()
							if not destroyed and press:peek() and not disabled:peek() then
								activeSlot:delay(interval, step)
							end
						end
						activeSlot:delay(delay, step)
					end
				end)
			end)
		end

		if onLongPress ~= nil and not holdRepeat then
			const longPress = onLongPress
			secondaryActivated(Flux.bindContext(function(input: InputObject)
				if input.UserInputType == Enum.UserInputType.Touch and not disabled:peek() then
					consumed = true
					if press:peek() then
						activePress = true
					end
					longPress(button)
					if hasFeedback then
						emitFeedback(
							handler,
							"press",
							feedbackSound,
							feedbackHaptics,
							if opts.soundToken ~= nil then Flux.read(opts.soundToken) else nil
						)
					end
				end
			end))
		end

		if opts.hoverSound == true and hasFeedback then
			hoverSoundEffect = Flux.withOwner(nil, function(): Flux.Node<nil>
				return Flux.effect(function()
					if hover:get() and not disabled:peek() then
						Flux.untrack(function()
							emitFeedback(handler, "hover", feedbackSound, feedbackHaptics, nil)
						end)
					end
				end)
			end)
		end

		-- Holds and repeats follow the raw press, so enabling a button that is already held doesn't press it.
		if hasReactiveDisabled or rawDisabled == true then
			const heldNow = press
			shownPress = Flux.withOwner(
				nil,
				if hasReactiveDisabled
					then function(): Flux.Node<boolean>
						return Flux.computed(function(): boolean
							return not disabled:get() and heldNow:get()
						end)
					end
					else makeFalseSignal
			)
		end

		const fields: Pressable = {
			hover = hover,
			press = shownPress or press,
			selected = selected,
			disabled = disabled,
			activate = function()
				if not disabled:peek() then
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
				return function()
					if activationListeners ~= nil then
						activationListeners[listener] = nil
					end
				end
			end,
			secondaryActivated = secondaryActivated,
			consume = consume,
			Destroy = destroy,
		}
		const created = table.freeze(fields)
		built = created
		releases[created] = onActivated
		if hasDestroying(button) then
			const prior = registry[button]
			if prior ~= nil and prior ~= created then
				prior:Destroy()
			end
			registry[button] = created
			syncSecondaryTarget(button)
			stopDestroy = Handles.onDestroying(button, destroy)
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
			const selected = if IS_ROBLOX then game:GetService("GuiService").SelectedObject else nil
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
On `Pressable` targets (including non-`GuiButton` aliases), touch long-press consumes the active press. Returns an
idempotent detach function registered with `Destroying` and the active Flux scope.

[Open Documentation](https://flux.kohl.gg/api/Pressable#secondary)
]]
function Pressable.secondary(target: GuiObject, options: SecondaryOptions): () -> ()
	const existing = secondaryTargetEntries[target]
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
		const held = if hasDestroying(target) then registry[target] else nil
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
			const attached = if hasDestroying(target) then registry[target] else nil
			if attached == boundPressable and (attached ~= nil or #connections > 0) then
				return
			end
			clearBindings()
			boundPressable = attached
			if attached ~= nil then
				nativeStop = attached.secondaryActivated(activated)
			elseif target:IsA("GuiButton") then
				table.insert(connections, target.SecondaryActivated:Connect(activated))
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
		if secondaryTargetEntries[target] == entry then
			secondaryTargetEntries[target] = nil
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
	secondaryTargetEntries[target] = entry
	secondaryTargetCount += 1
	listenSecondary()
	liveDestroys.track(detach)
	if Flux.getOwner() ~= nil then
		Flux.cleanup(detach)
	end
	return detach
end

--[[
Attaches press, hover, selection, disabled gating, optional long-press or hold-repeat behavior, and ambient feedback to
`button`, returning a `Pressable` handle (cleaned up on owning scope disposal or button destruction).

[Open Documentation](https://flux.kohl.gg/api/Pressable#new)
]]
function Pressable.new(button: GuiButton, options: Options?): Pressable
	return pressable(button, options, nil)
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
	table.clear(registry)
	table.clear(releases)
end

Testing.register("Pressable", {
	reset = reset,
	tracked = liveDestroys.count,
	with = function(button: GuiButton, options: Options?, held: Flux.Node<boolean>): Pressable
		return pressable(button, options, held)
	end,
	release = function(handle: Pressable)
		releases[handle]()
	end,
	secondaryCount = function(): number
		return secondaryTargetCount
	end,
	secondaryPress = function(target: GuiObject): boolean
		const entry = secondaryTargetEntries[target]
		if entry == nil then
			return false
		end
		entry.handler()
		return true
	end,
})

return table.freeze(Pressable)
