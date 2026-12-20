--!strict
--!optimize 2
--[[
Dismisses a floating element on a press outside it, on Escape, or on gamepad B. Layers stack per surface
(`PluginGui` vs main screen): only the topmost layer in that stack responds, so a menu inside a dialog closes before
the dialog does.

```luau
const layer = DismissableLayer.new(menu, {
	onDismiss = close,
	inside = { anchorButton }, -- presses here don't dismiss (the button toggles the menu itself)
})
DismissableLayer.new(drawer, { onDismiss = close, passThrough = false, focus = true })
```

[Open Documentation](https://flux.kohl.gg/guide/packages/primitives)
]]

const Flux = require("./Flux")
const Focus = require("./Focus")
const Input = require("./Input")
const Interact = require("./Interact")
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
	-- Whether presses outside the element (or `PluginGui` focus loss) dismiss the layer (`true` by default).
	outsidePress: boolean?,
	-- Dismiss on Escape and gamepad B (`true`, default), gamepad B only (`"gamepad"`), or disable (`false`).
	escape: (boolean | "gamepad")?,
	-- Extra `GuiObject` regions treated as inside the layer so presses on them do not trigger `"outside"` dismissal.
	inside: { GuiObject }?,
	-- When `false`, inserts a modal input catcher behind the element so outside presses do not reach underlying UI (`true` by default).
	passThrough: boolean?,
	-- Enables a `Focus.scope` for gamepad selection save/restore while mounted (`true` or a `Focus` descriptor).
	focus: (boolean | Focus)?,
}

--[[
Layer handle returned by `DismissableLayer.new`.

[Open Documentation](https://flux.kohl.gg/api/DismissableLayer#layer)
]]
export type Layer = {
	--[[
	Reactive boolean node that is `true` while this layer is topmost in its surface stack.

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

const function writeInputSink(gui: any, sink: any)
	gui.InputSink = sink
end

const function writeZIndex(gui: any, value: number)
	gui.ZIndex = value
end

const PRESS_TYPES: { [any]: boolean } = if Enum ~= nil and Enum.UserInputType ~= nil
	then {
		[Enum.UserInputType.MouseButton1] = true,
		[Enum.UserInputType.MouseButton2] = true,
		[Enum.UserInputType.MouseButton3] = true,
		[Enum.UserInputType.Touch] = true,
	}
	else {}

const DismissableLayer = {}

--- @ignore
type Entry = {
	element: GuiObject,
	options: Options,
	onDismiss: (reason: Reason) -> (),
	active: Flux.State<boolean>,
	stackKey: any,
	destroy: () -> (),
}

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

const function top(list: { Entry }?): Entry?
	return if list ~= nil then list[#list] else nil
end

const function refreshActive(list: { Entry }?)
	if list == nil then
		return
	end
	const topmost = list[#list]
	for _, entry in list do
		entry.active:set(entry == topmost)
	end
end

const EMPTY_INSIDE: { GuiObject } = table.freeze({} :: { GuiObject })

const function isInside(entry: Entry, x: number, y: number): boolean
	const point = Vector2.new(x, y)
	if Visible.inClip(entry.element, point) then
		return true
	end
	for _, object in entry.options.inside or EMPTY_INSIDE do
		if Interact.isViewport2D(object) and Visible.inClip(object, point) then
			return true
		end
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
	const entry = top(stacks[MAIN_STACK])
	const escape = if entry then entry.options.escape else nil
	if
		not entry
		or escape == false
		or not Visible.now(entry.element)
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
							entry.options.outsidePress == false
							or not Visible.now(entry.element)
							or not Interact.isViewport2D(entry.element)
						then
							return
						end
						const position = input.Position
						if not isInside(entry, position.X, position.Y) then
							entry.onDismiss("outside")
						end
					else
						const escape = entry.options.escape
						if escape ~= false and Visible.now(entry.element) and input ~= lastDismissInput then
							const keyCode = input.KeyCode
							const kind = input.UserInputType
							const isEsc = kind == Enum.UserInputType.Keyboard and keyCode == Enum.KeyCode.Escape
							const isGamepad = kind ~= nil
								and type(kind.Name) == "string"
								and string.sub(kind.Name, 1, 7) == "Gamepad"
							const isButtonB = isGamepad and keyCode == Enum.KeyCode.ButtonB
							if (isEsc and escape ~= "gamepad") or isButtonB then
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
					if entry ~= nil and entry.options.outsidePress ~= false and Visible.now(entry.element) then
						entry.onDismiss("outside")
					end
				end)
			end)
		end
	else
		clearDismissSlot:cancel()
		lastDismissInput = nil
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

const function pushEntry(key: any, entry: Entry)
	local list = stacks[key]
	if list == nil then
		list = {}
		stacks[key] = list
	end
	entry.stackKey = key
	table.insert(list, entry)
	totalEntries += 1
	refreshActive(list)
	syncGlobalListeners()
end

const function removeEntry(entry: Entry)
	const key = entry.stackKey
	const list = stacks[key]
	if list == nil then
		return
	end
	const index = table.find(list, entry)
	if index == nil then
		return
	end
	table.remove(list, index)
	totalEntries -= 1
	if #list == 0 then
		stacks[key] = nil
	else
		refreshActive(list)
	end
	syncGlobalListeners()
end

const function moveEntry(entry: Entry, nextKey: any)
	const prevKey = entry.stackKey
	if prevKey == nextKey then
		return
	end
	const prevList = stacks[prevKey]
	if prevList ~= nil then
		const index = table.find(prevList, entry)
		if index ~= nil then
			table.remove(prevList, index)
			if #prevList == 0 then
				stacks[prevKey] = nil
			else
				refreshActive(prevList)
			end
		end
	end
	local nextList = stacks[nextKey]
	if nextList == nil then
		nextList = {}
		stacks[nextKey] = nextList
	end
	entry.stackKey = nextKey
	table.insert(nextList, entry)
	refreshActive(nextList)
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
		const okBump = pcall(writeZIndex, branch, candidateZ)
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
						pcall(writeZIndex, branch, origZ)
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
				pcall(writeInputSink, catcherFrame, SINK_ALL)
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
Registers `element` onto its surface dismiss stack, managing outside-press, Escape/ButtonB dismissal, optional
pointer-blocking catchers, and optional `Focus.scope`.

[Open Documentation](https://flux.kohl.gg/api/DismissableLayer#new)
]]
function DismissableLayer.new(element: GuiObject, options: Options): Layer
	const onDismiss = Flux.bindContext(options.onDismiss)
	local destroyed = false
	local catcher: Frame? = nil
	local catcherScope: Flux.Scope? = nil
	local catcherBranch: GuiObject? = nil
	local catcherLayer: Instance? = nil
	local catcherHasLayout = false
	local boundPluginGui: PluginGui? = nil
	local pluginWatch: (() -> ())? = nil
	local ancestryConn: RBXScriptConnection? = nil
	local destroyingConn: any = nil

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
		active = Flux.signal(false),
		stackKey = stackKeyOf(element),
		destroy = function() end,
	}

	const function syncAncestry()
		if destroyed then
			return
		end
		const pluginGui = pluginGuiOf(element)
		if pluginGui ~= boundPluginGui then
			if pluginWatch ~= nil then
				pluginWatch()
				pluginWatch = nil
			end
			boundPluginGui = pluginGui
			if pluginGui ~= nil then
				pluginWatch = Flux.withOwner(nil, function(): () -> ()
					return Input.watchPluginGui(pluginGui)
				end)
			end
			moveEntry(entry, pluginGui or MAIN_STACK)
		end
		if options.passThrough ~= false or not IS_ROBLOX or typeof(element) ~= "Instance" then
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
		const dConn = destroyingConn
		if dConn ~= nil then
			destroyingConn = nil
			dConn:Disconnect()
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
		boundPluginGui = nil
		clearCatcher()
		if focusRelease ~= nil then
			focusRelease()
			focusRelease = nil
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
		if options.focus then
			focusRelease = hold(element, options.focus)
		end
	end)
	if not okInit then
		destroy()
		error(errInit, 0)
	end

	const destroySig = (element :: any).Destroying
	if destroySig ~= nil then
		const onceFn = destroySig.Once
		destroyingConn = if type(onceFn) == "function"
			then (onceFn :: (any, () -> ()) -> any)(destroySig, destroy)
			else destroySig:Connect(destroy)
	end
	if Flux.getOwner() ~= nil then
		Flux.cleanup(destroy)
	end

	return table.freeze({
		active = entry.active,
		dismiss = function()
			if not destroyed then
				onDismiss("escape")
			end
		end,
		Destroy = destroy,
	})
end

--[[
Returns the number of active layers on the stack for `pluginGui` (or the main screen when `nil`).

[Open Documentation](https://flux.kohl.gg/api/DismissableLayer#depth)
]]
function DismissableLayer.depth(pluginGui: PluginGui?): number
	const list = stacks[pluginGui or MAIN_STACK]
	return if list ~= nil then #list else 0
end

--[[
Dismisses the topmost layer on the stack for `pluginGui` (or the main screen when `nil`) and returns `true` if one
was present.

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
