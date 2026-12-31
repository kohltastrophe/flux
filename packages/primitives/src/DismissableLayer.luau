--!strict
--!optimize 2
--[[
Dismisses a floating element on a press outside it, on Escape, or on gamepad B. Layers stack per surface
(`PluginGui` vs main screen): only the topmost active layer in that stack responds, so a menu inside a dialog closes
before the dialog does, and active `Hotkeys` bindings with `priority > 0` take precedence over Escape / gamepad B.

```luau
const layer = DismissableLayer.new(menu, {
	onDismiss = close,
	anchor = anchorButton, -- presses on the trigger button don't dismiss (the button toggles the menu itself)
})
DismissableLayer.new(drawer, { onDismiss = close, passThrough = false, focus = true })
```

[Open Documentation](https://flux.kohl.gg/guide/packages/primitives)
]]

const Flux = require("./Flux")
const Focus = require("./Focus")
const Handles = require("./Handles")
const Hotkeys = require("./Hotkeys")
const Input = require("./Input")
const Interact = require("./Interact")
const Internal = require("./Internal")
const LayerHost = require("./LayerHost")
const PluginHost = require("./PluginHost")
const Testing = require("./Testing")
const Visible = require("./Visible")

const Enum = Flux.Compat.Enum
const UDim2 = Flux.Compat.UDim2
const Vector2 = Flux.Compat.Vector2

--[[
Trigger reason passed to `options.onDismiss` (`"outside"` or `"escape"`).

[Open Documentation](https://flux.kohl.gg/api/DismissableLayer#reason)
]]
export type Reason = "outside" | "escape"

--[[
Extended `Focus.ScopeOptions` accepted by `DismissableLayer.new` when managing gamepad selection.

[Open Documentation](https://flux.kohl.gg/api/DismissableLayer#focus)
]]
export type Focus = Focus.ScopeOptions & {
	-- Selection enters only while `ready` is `true`, and re-enters if selection drifted out during a gap.
	ready: Flux.Reactive<boolean>?,
}

--[[
Configuration options accepted by `DismissableLayer.new`.

[Open Documentation](https://flux.kohl.gg/api/DismissableLayer#options)
]]
export type Options = {
	-- Called when the layer is topmost and dismissed by an outside press (`"outside"`) or Escape/gamepad B (`"escape"`).
	onDismiss: (reason: Reason) -> (),
	-- Whether presses outside the element (or `PluginGui` focus loss) dismiss the layer (`true` by default; may be reactive).
	outsidePress: Flux.Reactive<boolean>?,
	-- Dismiss on Escape and gamepad B (`true`, default), gamepad B only (`"gamepad"`), or disable (`false`); may be reactive.
	escape: Flux.Reactive<boolean | "gamepad">?,
	-- Extra `GuiObject` region(s) treated as inside the layer so presses on them do not trigger `"outside"` dismissal.
	inside: (GuiObject | { GuiObject })?,
	-- Trigger/anchor `GuiObject`(s) automatically excluded from `"outside"` dismissal alongside `inside`.
	anchor: (GuiObject | { GuiObject })?,
	-- When `false`, inserts a modal input catcher behind the element so outside presses do not reach underlying UI (`true` by default; may be reactive).
	passThrough: Flux.Reactive<boolean>?,
	-- Sets `element.Active = true` while attached so pointer hover/clicks do not leak through floating `Frame` surfaces (`true` by default).
	blockPointer: boolean?,
	-- Reactive gate keeping the layer active on its stack (`true` by default; when `false`, underlying layers remain active).
	enabled: Flux.Reactive<boolean>?,
	-- Keeps blocking underlying layers even after `element` has shown and hidden again (`false` by default; initial opening frames always hold their place).
	blockWhileHidden: Flux.Reactive<boolean>?,
	-- Enables a `Focus.scope` for gamepad selection save/restore while mounted (`true` or a `Focus` descriptor).
	focus: (boolean | Focus)?,
}

--[[
Layer handle returned by `DismissableLayer.new` and `DismissableLayer.of`.

[Open Documentation](https://flux.kohl.gg/api/DismissableLayer#layer)
]]
export type Layer = {
	--[[
	Reactive boolean node that is `true` while this layer is topmost active in its surface stack.

	[Open Documentation](https://flux.kohl.gg/api/DismissableLayer#layer)
	]]
	read active: Flux.Node<boolean>,
	--[[
	Triggers `options.onDismiss("escape")` if the layer has not been destroyed.

	[Open Documentation](https://flux.kohl.gg/api/DismissableLayer#layer)
	]]
	read dismiss: () -> (),
	--[[
	Removes the layer from its stack and disconnects its input, focus, and catcher listeners.

	[Open Documentation](https://flux.kohl.gg/api/DismissableLayer#layer)
	]]
	read Destroy: (self: unknown) -> (),
}

const IS_ROBLOX = game ~= nil
const ACTION = "FluxPrimitives.dismiss." .. string.sub(tostring({}), 8)
const MAIN_STACK: any = table.freeze({})
const SINK_ALL: any = if Enum ~= nil and Enum.InputSink ~= nil then Enum.InputSink.All else nil

const PRESS_TYPES = Internal.PRESS_TYPES

const DismissableLayer = {}

--- @ignore
type Entry = {
	element: GuiObject,
	options: Options,
	onDismiss: (reason: Reason) -> (),
	active: Flux.State<boolean>,
	stackKey: any,
	hasShown: boolean,
	destroy: () -> (),
}

const registry = Handles.new() :: Handles.Handles<Instance, Layer>
const stacks: { [any]: { Entry } } = {}
local totalEntries = 0
local inputStop: (() -> ())? = nil
local focusLostStop: (() -> ())? = nil
local casBound = false
local lastDismissInput: InputObject? = nil
const clearDismissSlot = Flux.withOwner(nil, Flux.Clock.slot)

const function markDismissInput(input: InputObject?)
	lastDismissInput = input
	if input ~= nil then
		clearDismissSlot:defer(function()
			lastDismissInput = nil
		end)
	else
		clearDismissSlot:cancel()
	end
end

const pluginGuiOf = PluginHost.of

const function stackKeyOf(element: GuiObject): any
	return pluginGuiOf(element) or MAIN_STACK
end

const function isEntryEnabled(entry: Entry): boolean
	const raw = entry.options.enabled
	if raw == nil then
		return true
	end
	return Flux.untrack(function(): boolean
		return Flux.read(raw) ~= false
	end)
end

const function readOutsidePress(entry: Entry): boolean
	const raw = entry.options.outsidePress
	if raw == nil then
		return true
	end
	return Flux.untrack(function(): boolean
		return Flux.read(raw) ~= false
	end)
end

const function readEscape(entry: Entry): boolean | "gamepad"
	const raw = entry.options.escape
	if raw == nil then
		return true
	end
	const val = Flux.untrack(function(): (boolean | "gamepad")?
		return Flux.read(raw)
	end)
	return if val == nil then true else val
end

const function readPassThrough(entry: Entry): boolean
	const raw = entry.options.passThrough
	if raw == nil then
		return true
	end
	return Flux.untrack(function(): boolean
		return Flux.read(raw) ~= false
	end)
end

const function isElementVisible(element: GuiObject): boolean
	if IS_ROBLOX then
		return Visible.now(element)
	end
	local cur: any = element
	while cur ~= nil do
		const okVis, vis = Internal.readProp(cur, "Visible")
		if okVis and vis == false then
			return false
		end
		const okEn, en = Internal.readProp(cur, "Enabled")
		if okEn and en == false then
			return false
		end
		const okParent, p = Internal.readProp(cur, "Parent")
		cur = if okParent then p else nil
	end
	return true
end

const function isEntryBlocking(entry: Entry): boolean
	if not isEntryEnabled(entry) then
		return false
	end
	if isElementVisible(entry.element) then
		entry.hasShown = true
		return true
	end
	-- A layer that mounts hidden (e.g. awaiting `LayoutReady`) holds its place until its first reveal.
	if not entry.hasShown then
		return true
	end
	const rawHold = entry.options.blockWhileHidden
	if rawHold == nil then
		return false
	end
	return Flux.untrack(function(): boolean
		return Flux.read(rawHold) == true
	end)
end

const function top(list: { Entry }?): Entry?
	if list == nil then
		return nil
	end
	for i = #list, 1, -1 do
		const candidate = list[i]
		if isEntryBlocking(candidate) then
			return candidate
		end
	end
	return nil
end

const function refreshActive(list: { Entry }?)
	if list == nil then
		return
	end
	const topmost = top(list)
	for _, entry in list do
		entry.active:set(entry == topmost)
	end
end

const function pointHitsRegion(region: (GuiObject | { GuiObject })?, point: Vector2): boolean
	if region == nil then
		return false
	end
	if typeof(region) == "Instance" or (type(region) == "table" and (region :: any)[1] == nil) then
		const single: any = region
		if single.AbsolutePosition ~= nil or typeof(region) == "Instance" then
			return Interact.isViewport2D(region :: GuiObject) and Visible.inClip(region :: GuiObject, point)
		end
		return false
	end
	for _, object in region :: { GuiObject } do
		if Interact.isViewport2D(object) and Visible.inClip(object, point) then
			return true
		end
	end
	return false
end

const function isInside(entry: Entry, x: number, y: number): boolean
	const point = Vector2.new(x, y)
	if Visible.inClip(entry.element, point) then
		return true
	end
	if pointHitsRegion(entry.options.anchor, point) then
		return true
	end
	if pointHitsRegion(entry.options.inside, point) then
		return true
	end
	return false
end

const function hotkeyClaimsInput(input: InputObject?, source: PluginGui?): boolean
	if input == nil then
		return false
	end
	const willHandle: any = (Hotkeys :: any).willHandle
	if type(willHandle) == "function" then
		return (willHandle :: (InputObject, PluginGui?, number?) -> boolean)(input, source, 1) == true
	end
	return false
end

const function handleContextAction(
	_name: string?,
	state: Enum.UserInputState,
	input: InputObject?
): Enum.ContextActionResult
	if state ~= Enum.UserInputState.Begin then
		return Enum.ContextActionResult.Pass
	end
	if IS_ROBLOX and game:GetService("GuiService").MenuIsOpen then
		return Enum.ContextActionResult.Pass
	end
	if hotkeyClaimsInput(input, nil) then
		return Enum.ContextActionResult.Pass
	end
	const entry = top(stacks[MAIN_STACK])
	if entry == nil then
		return Enum.ContextActionResult.Pass
	end
	const escape = readEscape(entry)
	if
		escape == false
		or not isElementVisible(entry.element)
		or (escape == "gamepad" and input ~= nil and input.KeyCode ~= Enum.KeyCode.ButtonB)
	then
		return Enum.ContextActionResult.Pass
	end
	if input ~= nil and input == lastDismissInput then
		return Enum.ContextActionResult.Sink
	end
	markDismissInput(input)
	entry.onDismiss("escape")
	return Enum.ContextActionResult.Sink
end

const function syncGlobalListeners()
	if totalEntries > 0 then
		if inputStop == nil then
			inputStop = Flux.withOwner(nil, function(): () -> ()
				return Input.onInputBegan(function(input: InputObject, _processed: boolean, source: PluginGui?)
					if IS_ROBLOX and source == nil and game:GetService("GuiService").MenuIsOpen then
						return
					end
					const key = source or MAIN_STACK
					const entry = top(stacks[key])
					if entry == nil then
						return
					end
					if PRESS_TYPES[input.UserInputType] then
						if
							not readOutsidePress(entry)
							or not isElementVisible(entry.element)
							or not Interact.isViewport2D(entry.element)
						then
							return
						end
						const position = input.Position
						if not isInside(entry, position.X, position.Y) then
							entry.onDismiss("outside")
						end
					else
						const escape = readEscape(entry)
						if escape ~= false and isElementVisible(entry.element) and input ~= lastDismissInput then
							const keyCode = input.KeyCode
							const kind = input.UserInputType
							const isEsc = kind == Enum.UserInputType.Keyboard and keyCode == Enum.KeyCode.Escape
							const isGamepad = Internal.isGamepadKind(kind)
							const isButtonB = isGamepad and keyCode == Enum.KeyCode.ButtonB
							if (isEsc and escape ~= "gamepad") or isButtonB then
								if hotkeyClaimsInput(input, source) then
									return
								end
								markDismissInput(input)
								entry.onDismiss("escape")
							end
						end
					end
				end)
			end)
		end
		if focusLostStop == nil then
			focusLostStop = Flux.withOwner(nil, function(): () -> ()
				return Input.onWindowFocusReleased(function(source: PluginGui?)
					if source == nil then
						return
					end
					const entry = top(stacks[source])
					if entry ~= nil and readOutsidePress(entry) and isElementVisible(entry.element) then
						entry.onDismiss("outside")
					end
				end)
			end)
		end
	else
		if inputStop ~= nil then
			const stop = inputStop
			inputStop = nil
			stop()
		end
		if focusLostStop ~= nil then
			const stop = focusLostStop
			focusLostStop = nil
			stop()
		end
	end

	const mainList = stacks[MAIN_STACK]
	const needsCas = mainList ~= nil and #mainList > 0 and IS_ROBLOX and game:GetService("RunService"):IsClient()
	if needsCas and not casBound then
		casBound = true
		game:GetService("ContextActionService"):BindActionAtPriority(
			ACTION,
			handleContextAction,
			false,
			Enum.ContextActionPriority.High.Value,
			Enum.KeyCode.Escape,
			Enum.KeyCode.ButtonB
		)
	elseif not needsCas and casBound then
		casBound = false
		if IS_ROBLOX then
			game:GetService("ContextActionService"):UnbindAction(ACTION)
		end
	end
end

const function attachToStack(key: any, entry: Entry)
	local list = stacks[key]
	if list == nil then
		list = {}
		stacks[key] = list
	end
	entry.stackKey = key
	table.insert(list, entry)
	refreshActive(list)
end

const function detachFromStack(entry: Entry): boolean
	const key = entry.stackKey
	const list = stacks[key]
	if list == nil then
		return false
	end
	const index = table.find(list, entry)
	if index == nil then
		return false
	end
	table.remove(list, index)
	if #list == 0 then
		stacks[key] = nil
	else
		refreshActive(list)
	end
	return true
end

const function pushEntry(key: any, entry: Entry)
	attachToStack(key, entry)
	totalEntries += 1
	syncGlobalListeners()
end

const function removeEntry(entry: Entry)
	if detachFromStack(entry) then
		totalEntries -= 1
		syncGlobalListeners()
	end
end

const function moveEntry(entry: Entry, nextKey: any)
	if entry.stackKey == nextKey then
		return
	end
	detachFromStack(entry)
	attachToStack(nextKey, entry)
	syncGlobalListeners()
end

const function findCatchTarget(element: GuiObject): (GuiObject?, Instance?)
	if not IS_ROBLOX or typeof(element) ~= "Instance" then
		return nil, nil
	end
	const host = LayerHost.hostOf(element)
	local branch: Instance = element
	while branch.Parent ~= nil and branch.Parent ~= host and not branch.Parent:IsA("LayerCollector") do
		branch = branch.Parent
	end
	const layer = branch.Parent
	if layer == nil or not branch:IsA("GuiObject") then
		return nil, nil
	end
	return branch, layer
end

const function maxSiblingZIndex(layer: Instance, branch: GuiObject): number
	local maxZ = 0
	for _, child in layer:GetChildren() do
		if child == branch then
			continue
		end
		if child:IsA("GuiObject") then
			if child.ZIndex > maxZ then
				maxZ = child.ZIndex
			end
		elseif child:IsA("Folder") and child.Name == "FluxPrimitives.DismissCatcherHost" then
			for _, nested in child:GetChildren() do
				if nested:IsA("GuiObject") and nested.ZIndex > maxZ then
					maxZ = nested.ZIndex
				end
			end
		end
	end
	return maxZ
end

const function catch(branch: GuiObject, layer: Instance): (Frame, Flux.Scope)
	const hasLayout = layer:FindFirstChildWhichIsA("UILayout") ~= nil
	const origZ = branch.ZIndex
	const minCatcherZ = math.max(2, maxSiblingZIndex(layer, branch) + 1)
	local bumpedZ: number? = nil
	if origZ <= minCatcherZ then
		const candidateZ = minCatcherZ + 1
		const okBump = Internal.tryWriteProp(branch, "ZIndex", candidateZ)
		if okBump then
			bumpedZ = candidateZ
		end
	end
	const scope, frame = Flux.withOwner(nil, function()
		return Flux.scope(function(): Frame
			if bumpedZ ~= nil then
				const targetZ = bumpedZ
				Flux.cleanup(function()
					if branch.Parent ~= nil and branch.ZIndex == targetZ then
						Internal.tryWriteProp(branch, "ZIndex", origZ)
					end
				end)
			end
			const hostParent: Instance = if hasLayout
				then Flux.new("Folder")({
					Name = "FluxPrimitives.DismissCatcherHost",
					Parent = layer,
				})
				else layer
			const zIndex = Flux.property(branch, "ZIndex")
			const catcherFrame = Flux.new("Frame")({
				Name = "DismissCatcher",
				Size = UDim2.fromScale(1, 1),
				BackgroundTransparency = 1,
				BorderSizePixel = 0,
				Active = true,
				Selectable = false,
				ZIndex = function(): number
					return zIndex:get() - 1
				end,
			}) :: Frame
			if SINK_ALL ~= nil then
				Internal.tryWriteProp(catcherFrame, "InputSink", SINK_ALL)
			end
			catcherFrame.Parent = hostParent
			return catcherFrame
		end)
	end)
	return frame, scope
end

-- The focus scope `focus` asks for, moving selection in once the element shows (and is `ready`); returns what ends it.
const function hold(element: GuiObject, focus: boolean | Focus): () -> ()
	const given: Focus = if type(focus) == "table" then focus else {}
	const scope = Focus.scope(element, {
		initial = given.initial,
		autoFocus = false,
		restore = given.restore,
		trap = given.trap,
		contains = given.contains,
	})
	if given.autoFocus == false then
		return function()
			scope:Destroy()
		end
	end
	const ready = given.ready
	const forceAuto = given.autoFocus == true
	const okWatch, watch = pcall(Flux.withOwner, nil, function(): Flux.Scope
		return Flux.scope(function()
			const shown = Visible.new(element)
			local moved = false
			local open = false
			Flux.effect(function()
				const inputAllowed = forceAuto or Flux.Responsive.input:get() == "gamepad"
				const readyNow = ready == nil or Flux.read(ready) == true
				const now = inputAllowed and shown:get() and readyNow
				const rose = now and not open
				open = now
				if not rose or (moved and ready == nil) then
					return
				end
				if moved and IS_ROBLOX then
					const selected = game:GetService("GuiService").SelectedObject
					if
						selected ~= nil
						and (
							selected == element
							or selected:IsDescendantOf(element)
							or (given.contains ~= nil and given.contains(selected))
						)
					then
						return
					end
				end
				moved = true
				Flux.untrack(scope.focus)
			end)
		end)
	end)
	if not okWatch then
		scope:Destroy()
		error(watch, 0)
	end
	return function()
		watch:Destroy()
		scope:Destroy()
	end
end

--[[
Looks up the live `DismissableLayer` handle attached to `element`, or `nil` when none is registered.

[Open Documentation](https://flux.kohl.gg/api/DismissableLayer#of)
]]
function DismissableLayer.of(element: GuiObject): Layer?
	return if element ~= nil and (element :: any).Destroying ~= nil then registry[element :: Instance] else nil
end

--[[
Registers `element` onto its surface dismiss stack, managing outside-press (excluding `anchor` and `inside`),
Escape/ButtonB dismissal (yielding to `Hotkeys` bindings with `priority > 0`), default pointer-blocking on `element`,
optional modal input catchers (`passThrough = false`), and optional `Focus.scope`.

[Open Documentation](https://flux.kohl.gg/api/DismissableLayer#new)
]]
function DismissableLayer.new(element: GuiObject, options: Options): Layer
	const elementInst: Instance = element :: Instance
	if element ~= nil and (element :: any).Destroying ~= nil then
		const existing = registry[elementInst]
		if existing ~= nil then
			existing:Destroy()
		end
	end

	const onDismiss = Flux.bindContext(options.onDismiss)
	local destroyed = false
	local catcher: Frame? = nil
	local catcherScope: Flux.Scope? = nil
	local catcherBranch: GuiObject? = nil
	local catcherLayer: Instance? = nil
	local catcherHasLayout = false
	local syncPluginWatch: (() -> ())? = nil
	local pluginWatch: (() -> ())? = nil
	local ancestryConn: RBXScriptConnection? = nil
	local visibleConn: RBXScriptConnection? = nil
	local reactiveOptsWatch: Flux.Node<nil>? = nil
	local stopDestroying: (() -> ())? = nil
	local releaseBlockPointer: (() -> ())? = if options.blockPointer ~= false
		then Internal.blockPointer(element)
		else nil
	local handle: Layer? = nil

	const function clearCatcher()
		if catcherScope ~= nil then
			catcherScope:Destroy()
			catcherScope = nil
		end
		catcher = nil
		catcherBranch = nil
		catcherLayer = nil
		catcherHasLayout = false
	end

	const entry: Entry = {
		element = element,
		options = options,
		onDismiss = onDismiss,
		active = Flux.withOwner(nil, function(): Flux.State<boolean>
			return Flux.signal(false)
		end),
		stackKey = stackKeyOf(element),
		hasShown = Visible.now(element),
		destroy = function() end,
	}

	const function syncAncestry()
		if destroyed then
			return
		end
		if Visible.now(element) then
			entry.hasShown = true
		end
		if syncPluginWatch ~= nil then
			syncPluginWatch()
		else
			syncPluginWatch, pluginWatch = PluginHost.watch(element, function(nextGui: PluginGui?)
				if not destroyed then
					moveEntry(entry, nextGui or MAIN_STACK)
				end
			end)
		end
		refreshActive(stacks[entry.stackKey])
		if not isEntryEnabled(entry) or readPassThrough(entry) or not IS_ROBLOX or typeof(element) ~= "Instance" then
			clearCatcher()
			return
		end
		const branch, layer = findCatchTarget(element)
		if branch == nil or layer == nil then
			clearCatcher()
			return
		end
		const hasLayout = layer:FindFirstChildWhichIsA("UILayout") ~= nil
		if
			catcher ~= nil
			and catcher.Parent ~= nil
			and catcherBranch == branch
			and catcherLayer == layer
			and catcherHasLayout == hasLayout
		then
			return
		end
		clearCatcher()
		const madeFrame, madeScope = catch(branch, layer)
		catcher = madeFrame
		catcherScope = madeScope
		catcherBranch = branch
		catcherLayer = layer
		catcherHasLayout = hasLayout
	end

	local focusRelease: (() -> ())? = nil
	const function destroy(_self: any?)
		if destroyed then
			return
		end
		destroyed = true
		if stopDestroying ~= nil then
			stopDestroying()
			stopDestroying = nil
		end
		if releaseBlockPointer ~= nil then
			const rel = releaseBlockPointer
			releaseBlockPointer = nil
			rel()
		end
		if reactiveOptsWatch ~= nil then
			const w = reactiveOptsWatch
			reactiveOptsWatch = nil
			w:Destroy()
		end
		const vConn = visibleConn
		if vConn ~= nil then
			visibleConn = nil
			vConn:Disconnect()
		end
		const aConn = ancestryConn
		if aConn ~= nil then
			ancestryConn = nil
			aConn:Disconnect()
		end
		if pluginWatch ~= nil then
			pluginWatch()
			pluginWatch = nil
		end
		syncPluginWatch = nil
		clearCatcher()
		if focusRelease ~= nil then
			focusRelease()
			focusRelease = nil
		end
		if
			handle ~= nil
			and element ~= nil
			and (element :: any).Destroying ~= nil
			and registry[elementInst] == handle
		then
			registry[elementInst] = nil
		end
		removeEntry(entry)
		entry.active:Destroy()
	end
	entry.destroy = destroy

	pushEntry(entry.stackKey, entry)
	const okInit, errInit = pcall(function()
		syncAncestry()
		const ancestrySig = (element :: any).AncestryChanged
		if ancestrySig ~= nil then
			ancestryConn = ancestrySig:Connect(syncAncestry) :: RBXScriptConnection
		end
		const propSigFn: any = (element :: any).GetPropertyChangedSignal
		if type(propSigFn) == "function" then
			const okVis, visSig = pcall(propSigFn, element, "Visible")
			if okVis and visSig ~= nil then
				visibleConn = (visSig :: RBXScriptSignal):Connect(function()
					if not destroyed then
						if isElementVisible(element) then
							entry.hasShown = true
						end
						refreshActive(stacks[entry.stackKey])
					end
				end)
			end
		end
		if
			Flux.isReactive(options.passThrough)
			or Flux.isReactive(options.enabled)
			or Flux.isReactive(options.blockWhileHidden)
		then
			reactiveOptsWatch = Flux.withOwner(nil, function(): Flux.Node<nil>
				return Flux.effect(function()
					Flux.read(options.passThrough)
					Flux.read(options.enabled)
					Flux.read(options.blockWhileHidden)
					Flux.untrack(syncAncestry)
				end)
			end)
		end
		if options.focus then
			focusRelease = hold(element, options.focus)
		end
	end)
	if not okInit then
		destroy()
		error(errInit, 0)
	end

	const builtHandle: Layer = table.freeze({
		active = entry.active,
		dismiss = function()
			if not destroyed then
				onDismiss("escape")
			end
		end,
		Destroy = destroy,
	})
	handle = builtHandle
	if element ~= nil and (element :: any).Destroying ~= nil then
		registry[elementInst] = builtHandle
	end
	stopDestroying = Handles.onDestroying(element, destroy)
	if Flux.getOwner() ~= nil then
		Flux.cleanup(destroy)
	end

	return builtHandle
end

--[[
Returns the number of layers on the stack for `pluginGui` (or the main screen when `nil`), hidden ones included.

[Open Documentation](https://flux.kohl.gg/api/DismissableLayer#depth)
]]
function DismissableLayer.depth(pluginGui: PluginGui?): number
	const list = stacks[pluginGui or MAIN_STACK]
	return if list ~= nil then #list else 0
end

--[[
Dismisses the topmost active layer on the stack for `pluginGui` (or the main screen when `nil`) and returns `true` if
one was present.

[Open Documentation](https://flux.kohl.gg/api/DismissableLayer#dismisstop)
]]
function DismissableLayer.dismissTop(pluginGui: PluginGui?): boolean
	const list = stacks[pluginGui or MAIN_STACK]
	const topmost = top(list)
	if topmost ~= nil then
		topmost.onDismiss("escape")
		return true
	end
	return false
end

const function reset()
	const live: { Entry } = {}
	for _, list in stacks do
		for _, entry in list do
			table.insert(live, entry)
		end
	end
	for _, entry in live do
		entry.destroy()
	end
	Handles.clear(registry)
	table.clear(stacks)
	totalEntries = 0
	clearDismissSlot:cancel()
	lastDismissInput = nil
	syncGlobalListeners()
end

Testing.register("DismissableLayer", {
	reset = reset,
	triggerAction = handleContextAction,
	catch = catch,
})

return table.freeze(DismissableLayer)
