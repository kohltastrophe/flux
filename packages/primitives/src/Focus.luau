--!strict
--!optimize 2
--[[
Unified focus management: gamepad selection scopes with save/restore (`Focus.scope`), region focus tracking
(`Focus.within`), roving focus navigation with typeahead and TextBox support (`Focus.roving`), and a shared blank
selection image (`Focus.blankSelectionImage`) for custom focus rings.

```luau
local scope = Focus.scope(dialog, { initial = confirmButton, restore = triggerButton })
local gate = Focus.within(tree, { except = { propertiesPane } })
local roving = Focus.roving(list, { items = rows, enabled = open, onActivate = pick })
```

[Open Documentation](https://flux.kohl.gg/guide/packages/primitives)
]]

const Flux = require("./Flux")
const Handles = require("./Handles")
const Input = require("./Input")
const Interact = require("./Interact")
const PluginHost = require("./PluginHost")
const Testing = require("./Testing")
const Visible = require("./Visible")

const Enum = Flux.Compat.Enum
const UDim2 = Flux.Compat.UDim2
const Vector2 = Flux.Compat.Vector2

--[[
Configuration options accepted by `Focus.scope`.

[Open Documentation](https://flux.kohl.gg/api/Focus#scopeoptions)
]]
export type ScopeOptions = {
	--[[
	Preferred initial `GuiObject` to select when entering the scope; falls back to the first selectable descendant.

	[Open Documentation](https://flux.kohl.gg/api/Focus#scopeoptions)
	]]
	initial: GuiObject?,
	--[[
	When `true`, moves selection into the scope immediately regardless of active input device; when `nil`, auto-focuses
	only when gamepad input is active; when `false`, waits for an explicit `focus()` call.

	[Open Documentation](https://flux.kohl.gg/api/Focus#scopeoptions)
	]]
	autoFocus: boolean?,
	--[[
	Controls gamepad `GuiService.SelectedObject` restoration on exit: `true`/`nil` restores the saved prior selection,
	`false` disables restoration, or pass an explicit fallback `GuiObject` / `() -> GuiObject?` getter.

	[Open Documentation](https://flux.kohl.gg/api/Focus#scopeoptions)
	]]
	restore: (boolean | GuiObject | (() -> GuiObject?))?,
	--[[
	When `true` (default), sets all directional `SelectionBehavior*` properties on the container to `Stop`.

	[Open Documentation](https://flux.kohl.gg/api/Focus#scopeoptions)
	]]
	trap: boolean?,
	--[[
	Optional predicate treating additional external `GuiObject`s (e.g., portaled popovers) as inside this scope.

	[Open Documentation](https://flux.kohl.gg/api/Focus#scopeoptions)
	]]
	contains: ((object: GuiObject) -> boolean)?,
}

--[[
Focus scope handle returned by `Focus.scope`.

[Open Documentation](https://flux.kohl.gg/api/Focus#scopehandle)
]]
export type ScopeHandle = {
	--[[
	Saves the current external `GuiService.SelectedObject` (if any) and moves selection to `options.initial` or the
	first selectable descendant inside the container, waiting for mount/visibility if needed.

	[Open Documentation](https://flux.kohl.gg/api/Focus#scopehandle)
	]]
	read focus: () -> (),
	--[[
	Restores the saved (or explicitly configured) `GuiService.SelectedObject` if selection is inside the scope or
	cleared while on gamepad.

	[Open Documentation](https://flux.kohl.gg/api/Focus#scopehandle)
	]]
	read restore: () -> (),
	--[[
	Restores the container's `SelectionGroup` and directional behaviors, and restores the prior `SelectedObject`.

	[Open Documentation](https://flux.kohl.gg/api/Focus#scopehandle)
	]]
	read Destroy: (self: unknown) -> (),
}

--[[
Configuration options accepted by `Focus.within`.

[Open Documentation](https://flux.kohl.gg/api/Focus#withinoptions)
]]
export type WithinOptions = {
	--[[
	Subtrees excluded from the focused region; presses or selections inside these elements clear region focus.

	[Open Documentation](https://flux.kohl.gg/api/Focus#withinoptions)
	]]
	except: { GuiObject }?,
}

--[[
Region focus handle returned by `Focus.within`.

[Open Documentation](https://flux.kohl.gg/api/Focus#withinhandle)
]]
export type WithinHandle = {
	--[[
	Reactive boolean node tracking whether keyboard focus currently belongs to this region.

	[Open Documentation](https://flux.kohl.gg/api/Focus#withinhandle)
	]]
	read focused: Flux.Node<boolean>,
	--[[
	Returns `true` when not destroyed, `focused:peek()` is `true`, and the root is currently visible.

	[Open Documentation](https://flux.kohl.gg/api/Focus#withinhandle)
	]]
	read active: () -> boolean,
	--[[
	Explicitly sets `focused` to `on` while the handle has not been destroyed.

	[Open Documentation](https://flux.kohl.gg/api/Focus#withinhandle)
	]]
	read set: (on: boolean) -> (),
	--[[
	Unregisters global input listeners and destroys the `focused` node.

	[Open Documentation](https://flux.kohl.gg/api/Focus#withinhandle)
	]]
	read Destroy: (self: unknown) -> (),
}

--[[
Navigation axes handled by arrow and D-pad keys in `Focus.roving`: `"vertical"` (default), `"horizontal"`, or `"both"`.

[Open Documentation](https://flux.kohl.gg/api/Focus#rovingorientation)
]]
export type RovingOrientation = "vertical" | "horizontal" | "both"

--[[
Configuration options accepted by `Focus.roving`.

[Open Documentation](https://flux.kohl.gg/api/Focus#rovingoptions)
]]
export type RovingOptions = {
	-- Returns the ordered list of navigable item elements.
	items: () -> { GuiObject },
	-- Reactive gate disabling navigation and activation when `false` (`true` by default).
	enabled: Flux.Reactive<boolean>?,
	-- Navigation axes for arrow and D-pad input (`"vertical"` by default).
	orientation: RovingOrientation?,
	-- Wrap past the first and last items when moving with arrow keys.
	loop: boolean?,
	-- Callback invoked by `activate()` or `Enter`/`Space` when an item is active.
	onActivate: ((item: GuiObject) -> ())?,
	-- Maps an item to searchable text for alphanumeric prefix typeahead (1-second buffer reset).
	typeahead: ((item: GuiObject) -> string)?,
	-- Allow arrow and `Home`/`End` navigation while a `TextBox` has focus.
	withTextBox: boolean?,
	-- Grid column count; enables 2D vertical row stepping across columns.
	columns: Flux.Reactive<number>?,
	-- Mirror `GuiService.SelectedObject` / container selection changes into `active` and push `active` back to `SelectedObject`.
	followSelection: boolean?,
	-- Focus gate: `true` creates a `Focus.within` watcher on `container`, or pass an existing `WithinHandle`.
	within: (boolean | WithinHandle)?,
	-- Intercept key/gamepad input before default navigation; return `true` to consume the event.
	onKey: ((input: InputObject) -> boolean?)?,
}

--[[
Handle returned by `Focus.roving` for inspecting and imperatively driving roving focus.

[Open Documentation](https://flux.kohl.gg/api/Focus#rovinghandle)
]]
export type RovingHandle = {
	--[[
	Currently active item `GuiObject`, or `nil` when none is selected.

	[Open Documentation](https://flux.kohl.gg/api/Focus#rovinghandle)
	]]
	read active: Flux.Node<GuiObject?>,
	--[[
	Clears any active typeahead buffer and sets the active item to `item`.

	[Open Documentation](https://flux.kohl.gg/api/Focus#rovinghandle)
	]]
	read setActive: (item: GuiObject?) -> (),
	--[[
	Moves active focus by `delta` items along the current item list (wrapping if `loop` is enabled, clamping otherwise).

	[Open Documentation](https://flux.kohl.gg/api/Focus#rovinghandle)
	]]
	read move: (delta: number) -> (),
	--[[
	Moves active focus to the first item in `items()`.

	[Open Documentation](https://flux.kohl.gg/api/Focus#rovinghandle)
	]]
	read first: () -> (),
	--[[
	Moves active focus to the last item in `items()`.

	[Open Documentation](https://flux.kohl.gg/api/Focus#rovinghandle)
	]]
	read last: () -> (),
	--[[
	Invokes `options.onActivate` for the current active item if it is still in `items()`, returning `true` when activated.

	[Open Documentation](https://flux.kohl.gg/api/Focus#rovinghandle)
	]]
	read activate: () -> boolean,
	--[[
	Appends `character` to the typeahead buffer (resetting after 1 second) and selects the next matching item.

	[Open Documentation](https://flux.kohl.gg/api/Focus#rovinghandle)
	]]
	read type: (character: string) -> (),
	--[[
	Whether keyboard navigation is currently active for this roving group.

	[Open Documentation](https://flux.kohl.gg/api/Focus#rovinghandle)
	]]
	read focused: Flux.Node<boolean>,
	--[[
	Disconnects input/selection watchers and destroys owned reactive nodes.

	[Open Documentation](https://flux.kohl.gg/api/Focus#rovinghandle)
	]]
	read Destroy: (self: unknown) -> (),
}

const IS_ROBLOX = game ~= nil
const TYPEAHEAD_RESET = 1
const BEHAVIORS = { "SelectionBehaviorUp", "SelectionBehaviorDown", "SelectionBehaviorLeft", "SelectionBehaviorRight" }
const PRESSES: { [any]: boolean } = if Enum ~= nil and Enum.UserInputType ~= nil
	then {
		[Enum.UserInputType.MouseButton1] = true,
		[Enum.UserInputType.MouseButton2] = true,
		[Enum.UserInputType.MouseButton3] = true,
		[Enum.UserInputType.Touch] = true,
	}
	else {}

const pluginGuiOf = PluginHost.of
const getSelectionChangedSignal = PluginHost.selectionChangedSignal
const canSelect = PluginHost.canSelect
const canSelectHost = PluginHost.canSelectHost
const isDescendantOrSelf = PluginHost.isDescendantOrSelf

const activeDestroys: { [() -> ()]: true } = {}
local blankFrame: Frame? = nil

const function noop(_self: any?) end

const function currentSelected(): GuiObject?
	return if IS_ROBLOX then game:GetService("GuiService").SelectedObject else nil
end

const function writeSelected(guiService: GuiService, target: GuiObject?)
	guiService.SelectedObject = target
end

const function setSelectedObject(guiService: GuiService, target: GuiObject?)
	pcall(writeSelected, guiService, target)
end

const function selectable(object: GuiObject, root: Instance?): boolean
	if root ~= nil and not isDescendantOrSelf(object, root) then
		return false
	end
	return canSelect(object)
end

const function firstSelectable(container: GuiObject): GuiObject?
	if not (Visible.now(container) and canSelectHost(container)) then
		return nil
	end
	local best: GuiObject? = nil
	local bestOrder = math.huge
	local hidden: GuiObject? = nil
	local hiddenOrder = math.huge
	for _, descendant in container:GetDescendants() do
		if descendant:IsA("GuiObject") and selectable(descendant, container) then
			const order = descendant.LayoutOrder
			if Visible.onScreen(descendant, container) then
				if order < bestOrder then
					best, bestOrder = descendant, order
				end
			elseif order < hiddenOrder then
				hidden, hiddenOrder = descendant, order
			end
		end
	end
	return best or hidden
end

const function blankSelectionImage(): Frame
	const existing = blankFrame
	if existing ~= nil then
		const ok = pcall(function()
			existing.Parent = existing.Parent
		end)
		if ok then
			return existing
		end
		blankFrame = nil
	end
	const created = Flux.withOwner(nil, function(): Frame
		return Flux.new("Frame")({
			Name = "FluxPrimitives.NoSelectionImage",
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			Size = UDim2.fromScale(1, 1),
		}) :: Frame
	end)
	if IS_ROBLOX then
		created.Destroying:Once(function()
			if blankFrame == created then
				blankFrame = nil
			end
		end)
	end
	blankFrame = created
	return created
end

-- Focus.scope -----------------------------------------------------------------

const function focusScope(container: GuiObject, options: ScopeOptions?): ScopeHandle
	if not IS_ROBLOX then
		return table.freeze({ focus = noop, restore = noop, Destroy = noop })
	end
	const opts: ScopeOptions = options or {}
	const containsFn: ((object: GuiObject) -> boolean)? = if opts.contains ~= nil
		then Flux.bindContext(opts.contains)
		else nil
	const restoreGetter: (() -> GuiObject?)? = if type(opts.restore) == "function"
		then Flux.bindContext(opts.restore :: () -> GuiObject?)
		else nil
	const restoreTarget: GuiObject? = if opts.restore ~= nil
			and type(opts.restore) ~= "boolean"
			and type(opts.restore) ~= "function"
		then opts.restore :: GuiObject
		else nil
	const GuiService = game:GetService("GuiService")
	local savedSelected: GuiObject? = GuiService.SelectedObject

	const wasGroup = container.SelectionGroup
	container.SelectionGroup = true
	const directions = container :: any
	const wasBehavior: { [string]: Enum.SelectionBehavior } = {}
	if opts.trap ~= false then
		for _, property in BEHAVIORS do
			wasBehavior[property] = directions[property]
			directions[property] = Enum.SelectionBehavior.Stop
		end
	end

	const selects = game:GetService("RunService"):IsClient()
	local destroyed = false
	local restored = false
	local mounting: RBXScriptConnection? = nil
	const layoutConns: { RBXScriptConnection } = {}
	local visNode: Flux.Node<boolean>? = nil
	local visUnlisten: (() -> ())? = nil
	local pendingFocus = false

	const function clearLayout()
		for _, conn in layoutConns do
			conn:Disconnect()
		end
		table.clear(layoutConns)
	end
	const function releaseMounting()
		clearLayout()
		if mounting then
			mounting:Disconnect()
			mounting = nil
		end
		if visUnlisten then
			visUnlisten()
			visUnlisten = nil
		end
		if visNode then
			visNode:Destroy()
			visNode = nil
		end
	end

	const function isMounted(object: Instance): boolean
		return Visible.now(object) and canSelectHost(object)
	end

	const function inScope(object: GuiObject): boolean
		if isDescendantOrSelf(object, container) then
			return true
		end
		return if containsFn ~= nil then containsFn(object) == true else false
	end

	const function captureExternalSelection()
		const current = GuiService.SelectedObject
		if current ~= nil and not inScope(current) then
			savedSelected = current
		end
	end

	const function resolveRestoreTarget(): GuiObject?
		if opts.restore == false then
			return nil
		end
		local explicit: GuiObject? = restoreTarget
		if restoreGetter ~= nil then
			explicit = restoreGetter()
		end
		if explicit ~= nil and canSelect(explicit) then
			return explicit
		end
		if savedSelected ~= nil and not inScope(savedSelected) and canSelect(savedSelected) then
			return savedSelected
		end
		return nil
	end

	const function restoreSelection()
		if opts.restore == false or not selects or restored then
			return
		end
		restored = true
		const selected = GuiService.SelectedObject
		const inputKind = Flux.Responsive.input:peek()
		if selected ~= nil then
			if inScope(selected) then
				const target = if inputKind == "touch" then nil else resolveRestoreTarget()
				setSelectedObject(GuiService, target)
			end
		elseif inputKind == "gamepad" then
			const target = resolveRestoreTarget()
			setSelectedObject(GuiService, target)
		end
	end

	local ensureMounting: () -> ()
	local watchLayout: () -> ()
	const function focus()
		if destroyed or not selects then
			return
		end
		restored = false
		captureExternalSelection()
		if not isMounted(container) then
			pendingFocus = true
			ensureMounting()
			return
		end
		const initial = opts.initial
		const target = if initial ~= nil
				and inScope(initial)
				and canSelect(initial)
			then initial
			else firstSelectable(container)
		if target == nil then
			-- Defer until sliding/expanding overlays or newly added controls enter selectable bounds.
			pendingFocus = true
			ensureMounting()
			watchLayout()
			return
		end
		pendingFocus = false
		releaseMounting()
		setSelectedObject(GuiService, target)
	end
	const function retryFocus()
		if not pendingFocus or destroyed then
			return
		end
		const selected = GuiService.SelectedObject
		if selected ~= nil and inScope(selected) then
			pendingFocus = false
			releaseMounting()
			return
		end
		focus()
	end
	watchLayout = function()
		if #layoutConns > 0 or destroyed or not selects then
			return
		end
		table.insert(layoutConns, container:GetPropertyChangedSignal("AbsolutePosition"):Connect(retryFocus))
		table.insert(layoutConns, container:GetPropertyChangedSignal("AbsoluteSize"):Connect(retryFocus))
		table.insert(layoutConns, container.DescendantAdded:Connect(retryFocus))
		local current: Instance? = container.Parent
		while current ~= nil and not current:IsA("LayerCollector") do
			if current:IsA("GuiObject") and (current.ClipsDescendants or current:IsA("CanvasGroup")) then
				table.insert(layoutConns, current:GetPropertyChangedSignal("AbsolutePosition"):Connect(retryFocus))
				table.insert(layoutConns, current:GetPropertyChangedSignal("AbsoluteSize"):Connect(retryFocus))
			end
			current = current.Parent
		end
	end
	ensureMounting = function()
		if mounting ~= nil or destroyed or not selects or (isMounted(container) and not pendingFocus) then
			return
		end
		const function checkMount()
			if pendingFocus then
				clearLayout()
				focus()
			elseif isMounted(container) then
				releaseMounting()
			end
		end
		mounting = container.AncestryChanged:Connect(checkMount)
		Flux.withOwner(nil, function()
			const node = Visible.new(container)
			visNode = node
			visUnlisten = Flux.listen(node, function(shown: boolean)
				if shown then
					checkMount()
				end
			end)
		end)
	end
	ensureMounting()

	if opts.autoFocus == true or (opts.autoFocus == nil and Flux.Responsive.input:peek() == "gamepad") then
		focus()
	end

	local stopDestroying: (() -> ())? = nil
	const function destroy(_self: any?)
		if destroyed then
			return
		end
		destroyed = true
		activeDestroys[destroy] = nil
		pendingFocus = false
		releaseMounting()
		if stopDestroying then
			const stop = stopDestroying
			stopDestroying = nil
			stop()
		end
		pcall(function()
			container.SelectionGroup = wasGroup
			for property, behavior in wasBehavior do
				directions[property] = behavior
			end
		end)
		restoreSelection()
	end

	if Testing.isTracking() then
		activeDestroys[destroy] = true
	end
	stopDestroying = Handles.onDestroying(container, destroy)
	if Flux.getOwner() then
		Flux.cleanup(destroy)
	end

	return table.freeze({ focus = focus, restore = restoreSelection, Destroy = destroy })
end

-- Focus.within ----------------------------------------------------------------

--- @ignore
type WithinMember = {
	press: (x: number, y: number, input: InputObject?, source: PluginGui?) -> (),
	selection: ((selected: GuiObject?) -> ())?,
	textBox: (box: TextBox) -> (),
	blur: (source: PluginGui?) -> (),
	chat: () -> (),
}

const withinMembers: { [WithinMember]: true } = {}
local memberSnapshot: { WithinMember }? = nil
local withinCount = 0
local selectionFallbackCount = 0
const withinStops: { () -> () } = {}
local selectedStop: (() -> ())? = nil

const function broadcastWithin(each: (member: WithinMember) -> ())
	local list = memberSnapshot
	if list == nil then
		const built: { WithinMember } = {}
		for member in withinMembers do
			table.insert(built, member)
		end
		list = built
		memberSnapshot = built
	end
	for _, member in list :: { WithinMember } do
		if withinMembers[member] then
			each(member)
		end
	end
end

const function listenSelectionFallback()
	if selectedStop ~= nil then
		return
	end
	selectedStop = Flux.withOwner(nil, function(): () -> ()
		return Input.onSelectedChanged(function(selected: GuiObject?)
			broadcastWithin(function(member: WithinMember)
				const onSel = member.selection
				if onSel ~= nil then
					onSel(selected)
				end
			end)
		end)
	end)
end

const function unlistenSelectionFallback()
	if selectedStop ~= nil then
		const stop = selectedStop
		selectedStop = nil
		stop()
	end
end

const function listenWithin()
	Flux.withOwner(nil, function()
		table.insert(
			withinStops,
			Input.onInputBegan(function(input: InputObject, _processed: boolean, source: PluginGui?)
				if PRESSES[input.UserInputType] then
					const position = input.Position
					broadcastWithin(function(member: WithinMember)
						member.press(position.X, position.Y, input, source)
					end)
				end
			end)
		)
		table.insert(
			withinStops,
			Input.onWindowFocusReleased(function(source: PluginGui?)
				broadcastWithin(function(member: WithinMember)
					member.blur(source)
				end)
			end)
		)
		local boxInitialized = false
		const boxWatch = Flux.effect(function()
			const box = Input.focusedTextBox:get()
			if not boxInitialized then
				boxInitialized = true
				return
			end
			if box ~= nil then
				broadcastWithin(function(member: WithinMember)
					member.textBox(box)
				end)
			end
		end)
		table.insert(withinStops, function()
			boxWatch:Destroy()
		end)
		table.insert(
			withinStops,
			Input.onChatFocusChanged(function(focused: boolean)
				if focused then
					broadcastWithin(function(member: WithinMember)
						member.chat()
					end)
				end
			end)
		)
	end)
end

const function unlistenWithin()
	for _, stop in withinStops do
		stop()
	end
	table.clear(withinStops)
end

const function joinWithin(member: WithinMember)
	withinMembers[member] = true
	memberSnapshot = nil
	withinCount += 1
	if withinCount == 1 then
		listenWithin()
	end
	if member.selection ~= nil then
		selectionFallbackCount += 1
		if selectionFallbackCount == 1 then
			listenSelectionFallback()
		end
	end
end

const function leaveWithin(member: WithinMember)
	if not withinMembers[member] then
		return
	end
	withinMembers[member] = nil
	memberSnapshot = nil
	withinCount -= 1
	if member.selection ~= nil then
		selectionFallbackCount -= 1
		if selectionFallbackCount == 0 then
			unlistenSelectionFallback()
		end
	end
	if withinCount == 0 then
		unlistenWithin()
	end
end

const function focusWithin(root: GuiObject, options: WithinOptions?): WithinHandle
	const except = if options then options.except else nil
	const focused = Flux.signal(false)
	local focusOrigin: ("press" | "selection" | "manual")? = nil
	local destroyed = false

	const function setFocused(on: boolean, origin: "press" | "selection" | "manual")
		focusOrigin = if on then origin else nil
		focused:set(on)
	end

	const function excepted(object: Instance): boolean
		if except == nil then
			return false
		end
		for _, part in except do
			if isDescendantOrSelf(object, part) then
				return true
			end
		end
		return false
	end

	const function within(object: Instance): boolean
		return isDescendantOrSelf(object, root) and not excepted(object)
	end

	const function inside(x: number, y: number, input: InputObject?, source: PluginGui?): boolean
		const point = Vector2.new(x, y)
		if not Interact.isViewport2D(root) or pluginGuiOf(root) ~= source or not Visible.inClip(root, point) then
			return false
		end
		if type((root :: any).FindFirstAncestorWhichIsA) == "function" and Interact.covered(x, y, root, input) then
			return false
		end
		if except ~= nil then
			for _, part in except do
				if part.Parent ~= nil and Visible.inClip(part, point) then
					return false
				end
			end
		end
		return true
	end

	const selectionSig = getSelectionChangedSignal(root)
	local selectionConn: RBXScriptConnection? = nil

	const member: WithinMember = {
		press = function(x: number, y: number, input: InputObject?, source: PluginGui?)
			setFocused(inside(x, y, input, source), "press")
		end,
		selection = if selectionSig == nil
			then function(selected: GuiObject?)
				if selected == nil then
					if focusOrigin == "selection" then
						setFocused(false, "selection")
					end
				else
					setFocused(within(selected), "selection")
				end
			end
			else nil,
		textBox = function(box: TextBox)
			setFocused(within(box), "manual")
		end,
		blur = function(source: PluginGui?)
			if pluginGuiOf(root) == source then
				setFocused(false, "manual")
			end
		end,
		chat = function()
			setFocused(false, "manual")
		end,
	}
	joinWithin(member)

	if selectionSig ~= nil then
		selectionConn = selectionSig:Connect(
			function(amISelected: boolean, _previousSelection: GuiObject?, newSelection: GuiObject?)
				if destroyed then
					return
				end
				if newSelection == nil then
					if not amISelected and focusOrigin == "selection" then
						setFocused(false, "selection")
					end
					return
				end
				if not amISelected and not isDescendantOrSelf(newSelection, root) then
					setFocused(false, "selection")
					return
				end
				setFocused(not excepted(newSelection), "selection")
			end
		) :: RBXScriptConnection
	end

	local ancestryConn: RBXScriptConnection? = nil
	local stopDestroying: (() -> ())? = nil
	const syncPlugin, stopPlugin = PluginHost.watch(root)

	const ancestrySig = (root :: any).AncestryChanged
	if ancestrySig ~= nil then
		ancestryConn = ancestrySig:Connect(function()
			if IS_ROBLOX and typeof(root) == "Instance" and not root:IsDescendantOf(game) then
				setFocused(false, "manual")
			end
			syncPlugin()
		end) :: RBXScriptConnection
	end
	if IS_ROBLOX and typeof(root) == "Instance" then
		const selected = currentSelected()
		if selected ~= nil and within(selected) then
			setFocused(true, "selection")
		end
	end

	const function destroy(_self: any?)
		if destroyed then
			return
		end
		destroyed = true
		activeDestroys[destroy] = nil
		leaveWithin(member)
		const sConn = selectionConn
		if sConn ~= nil then
			selectionConn = nil
			sConn:Disconnect()
		end
		const aConn = ancestryConn
		if aConn ~= nil then
			ancestryConn = nil
			aConn:Disconnect()
		end
		if stopDestroying ~= nil then
			const stop: () -> () = stopDestroying
			stopDestroying = nil
			stop()
		end
		stopPlugin()
		focused:Destroy()
	end
	if Testing.isTracking() then
		activeDestroys[destroy] = true
	end
	stopDestroying = Handles.onDestroying(root, destroy)
	if Flux.getOwner() ~= nil then
		Flux.cleanup(destroy)
	end

	return table.freeze({
		focused = focused :: Flux.Node<boolean>,
		active = function(): boolean
			return not destroyed and focused:peek() and Visible.now(root)
		end,
		set = function(on: boolean)
			if not destroyed then
				setFocused(on, "manual")
			end
		end,
		Destroy = destroy,
	})
end

-- Focus.roving ----------------------------------------------------------------

const function isInsideContainer(object: GuiObject?, container: GuiObject?): boolean
	if object == nil then
		return false
	end
	if container == nil then
		return true
	end
	if isDescendantOrSelf(object, container) then
		return true
	end
	const isDesc: any = (object :: any).IsDescendantOf
	return type(isDesc) ~= "function"
end

const function rovingFocus(container: GuiObject?, options: RovingOptions): RovingHandle
	const active = Flux.signal(nil :: GuiObject?)
	const enabled = Flux.computed(function(): boolean
		return Flux.read(options.enabled) ~= false
	end)
	const orientation = options.orientation or "vertical"
	const getItems = Flux.bindContext(options.items)
	const onActivate = if options.onActivate then Flux.bindContext(options.onActivate) else nil
	const typeaheadFn = if options.typeahead then Flux.bindContext(options.typeahead) else nil
	const onKeyHook = if options.onKey then Flux.bindContext(options.onKey) else nil

	local destroyed = false
	local buffer = ""
	local typedAt = -math.huge

	const function setSelected(item: GuiObject?)
		if destroyed or not enabled:peek() then
			return
		end
		active:set(item)
	end

	const function setActive(item: GuiObject?)
		if destroyed or not enabled:peek() then
			return
		end
		buffer = ""
		setSelected(item)
	end

	const function move(delta: number)
		if destroyed or not enabled:peek() then
			return
		end
		const items = getItems()
		const count = #items
		if count == 0 then
			setSelected(nil)
			return
		end
		const held = active:peek()
		const current = if held then table.find(items, held) else nil
		local index: number
		if current == nil then
			index = if delta >= 0 then 1 else count
		elseif options.loop then
			index = (current + delta - 1) % count + 1
		else
			index = math.clamp(current + delta, 1, count)
		end
		setSelected(items[index])
	end

	const function moveRow(direction: number)
		if destroyed or not enabled:peek() then
			return
		end
		const columns = math.max(1, math.floor(Flux.read(options.columns) or 1))
		const items = getItems()
		const held = active:peek()
		const current = if held then table.find(items, held) else nil
		if current == nil then
			move(direction)
			return
		end
		const index = current + direction * columns
		if index >= 1 and index <= #items then
			setSelected(items[index])
		end
	end

	const function first()
		if destroyed or not enabled:peek() then
			return
		end
		const items = getItems()
		setSelected(items[1])
	end

	const function last()
		if destroyed or not enabled:peek() then
			return
		end
		const items = getItems()
		setSelected(items[#items])
	end

	const function activate(): boolean
		if destroyed or not enabled:peek() then
			return false
		end
		const item = active:peek()
		if item == nil or not table.find(getItems(), item) then
			return false
		end
		if onActivate then
			onActivate(item)
		end
		return true
	end

	const function typeCharacter(character: string)
		if destroyed or not enabled:peek() then
			return
		end
		if typeaheadFn == nil then
			return
		end
		const now = Flux.Clock.now()
		if now - typedAt > TYPEAHEAD_RESET then
			buffer = ""
		end
		typedAt = now
		const letter = string.lower(character)
		const cycling = #buffer > 0 and buffer == string.rep(letter, #buffer)
		buffer ..= letter
		const query = if cycling then letter else buffer

		const items = getItems()
		const count = #items
		if count == 0 then
			return
		end
		const held = active:peek()
		const current = (if held then table.find(items, held) else nil) or 0
		const from = if cycling or current == 0 then current + 1 else current
		for step = 0, count - 1 do
			const index = (from - 1 + step) % count + 1
			const text = string.lower(typeaheadFn(items[index]))
			if string.sub(text, 1, #query) == query then
				setSelected(items[index])
				return
			end
		end
	end

	const cleanups: { () -> () } = {}
	const follow = options.followSelection == true
	const focused = Flux.signal(not follow)
	local gate: WithinHandle? = nil
	local ownGate: WithinHandle? = nil
	const withinOpt = options.within
	if type(withinOpt) == "table" then
		gate = withinOpt
	elseif withinOpt == true and container ~= nil and IS_ROBLOX then
		ownGate = focusWithin(container)
		gate = ownGate
	end
	const grid = options.columns ~= nil
	const vertical = orientation ~= "horizontal" or grid
	const horizontal = orientation ~= "vertical" or grid

	const function onKey(input: InputObject, processed: boolean, source: PluginGui?)
		if destroyed then
			return
		end
		if IS_ROBLOX and source == nil and game:GetService("GuiService").MenuIsOpen then
			return
		end
		if container ~= nil then
			if IS_ROBLOX and typeof(container) == "Instance" and not container:IsDescendantOf(game) then
				return
			end
			if pluginGuiOf(container) ~= source then
				return
			end
		end
		if (gate ~= nil and not gate.active()) or not enabled:peek() then
			return
		end
		const kind = input.UserInputType
		const isGamepad = kind ~= nil and string.sub(kind.Name, 1, 7) == "Gamepad"
		if kind ~= Enum.UserInputType.Keyboard and not isGamepad then
			return
		end
		const focusedBox = Input.focusedTextBoxNow()
		const inTextBox = focusedBox ~= nil
		if not inTextBox and Input.isTyping() then
			return
		end
		if inTextBox and options.withTextBox ~= true then
			return
		end
		-- Roblox passes `processed = true` for all key events while a `TextBox` is focused, and for gamepad D-pad
		-- whenever `GuiService.SelectedObject ~= nil` (unless `MenuIsOpen`).
		local allowGamepadProcessed = false
		if processed and isGamepad and not follow then
			if IS_ROBLOX then
				const guiService = game:GetService("GuiService")
				allowGamepadProcessed = not guiService.MenuIsOpen and guiService.SelectedObject ~= nil
			else
				allowGamepadProcessed = true
			end
		end
		if processed and not (inTextBox and options.withTextBox == true) and not allowGamepadProcessed then
			return
		end
		if onKeyHook and onKeyHook(input) == true then
			return
		end
		const key = input.KeyCode
		if isGamepad then
			if follow then
				return
			end
			if vertical and (key == Enum.KeyCode.DPadUp or key == Enum.KeyCode.DPadDown) then
				const direction = if key == Enum.KeyCode.DPadUp then -1 else 1
				if grid then
					moveRow(direction)
				else
					move(direction)
				end
			elseif horizontal and key == Enum.KeyCode.DPadLeft then
				move(-1)
			elseif horizontal and key == Enum.KeyCode.DPadRight then
				move(1)
			end
			return
		end
		local delta: number? = nil
		if vertical and (key == Enum.KeyCode.Up or key == Enum.KeyCode.Down) then
			const direction = if key == Enum.KeyCode.Up then -1 else 1
			if grid then
				moveRow(direction)
			else
				move(direction)
			end
			return
		elseif horizontal and key == Enum.KeyCode.Left then
			delta = -1
		elseif horizontal and key == Enum.KeyCode.Right then
			delta = 1
		end
		if delta then
			move(delta)
		elseif key == Enum.KeyCode.Home or key == Enum.KeyCode.End then
			if key == Enum.KeyCode.Home then
				first()
			else
				last()
			end
		elseif inTextBox then
			return
		elseif key == Enum.KeyCode.Space or key == Enum.KeyCode.Return or key == Enum.KeyCode.KeypadEnter then
			const selected = currentSelected()
			if selected == nil or not table.find(getItems(), selected) then
				activate()
			end
		elseif typeaheadFn and IS_ROBLOX then
			const text = game:GetService("UserInputService"):GetStringForKeyCode(key)
			if #text == 1 and string.match(text, "^%w$") then
				typeCharacter(text)
			end
		end
	end

	const selectionSig = getSelectionChangedSignal(container)

	const function onSelection(selected: GuiObject?)
		if destroyed then
			return
		end
		if selected == nil or (container ~= nil and not isInsideContainer(selected, container)) then
			if follow then
				focused:set(false)
			end
			return
		end
		const ours = table.find(getItems(), selected) ~= nil
		if follow then
			focused:set(ours)
		end
		if ours then
			setActive(selected)
		end
	end

	local rovingSelectedStop: (() -> ())? = nil
	local keyStop: (() -> ())? = nil
	const function stopSelected()
		if rovingSelectedStop ~= nil then
			const stop = rovingSelectedStop
			rovingSelectedStop = nil
			stop()
		end
	end
	const function stopKeys()
		if keyStop ~= nil then
			const stop = keyStop
			keyStop = nil
			stop()
		end
	end

	const watch = Flux.effect(function()
		if enabled:get() then
			if rovingSelectedStop == nil then
				rovingSelectedStop = Flux.withOwner(nil, function(): () -> ()
					if selectionSig ~= nil then
						const conn: any = selectionSig:Connect(
							function(amISelected: boolean, previousSelection: GuiObject?, newSelection: GuiObject?)
								if destroyed then
									return
								end
								if newSelection == nil then
									if
										follow
										and (
											previousSelection == nil
											or isInsideContainer(previousSelection, container)
											or focused:peek()
										)
									then
										focused:set(false)
									end
									return
								end
								if not amISelected and not isInsideContainer(newSelection, container) then
									if
										follow
										and (
											previousSelection == nil
											or isInsideContainer(previousSelection, container)
											or focused:peek()
										)
									then
										focused:set(false)
									end
									return
								end
								onSelection(newSelection)
							end
						)
						return function()
							conn:Disconnect()
						end
					end
					return Input.onSelectedChanged(onSelection)
				end)
				if follow and IS_ROBLOX then
					onSelection(currentSelected())
				end
			end
		else
			stopSelected()
			if follow then
				focused:set(false)
			end
		end
		if enabled:get() and focused:get() and (gate == nil or gate.focused:get()) then
			if keyStop == nil then
				keyStop = Flux.withOwner(nil, function(): () -> ()
					return Input.onInputBegan(onKey)
				end)
			end
		else
			stopKeys()
		end
	end)
	table.insert(cleanups, function()
		watch:Destroy()
		stopKeys()
		stopSelected()
	end)

	if container ~= nil then
		table.insert(cleanups, PluginHost.watchAncestry(container))
	end

	if follow and IS_ROBLOX and game:GetService("RunService"):IsClient() then
		const GuiService = game:GetService("GuiService")
		const push = Flux.effect(function()
			const item = active:get()
			if item ~= nil and focused:get() and canSelect(item) and GuiService.SelectedObject ~= item then
				setSelectedObject(GuiService, item)
			end
		end)
		table.insert(cleanups, function()
			push:Destroy()
		end)
	end

	const keysOn = Flux.computed(function(): boolean
		return enabled:get() and (gate == nil or gate.focused:get())
	end)

	const function destroy(_self: any?)
		if destroyed then
			return
		end
		destroyed = true
		activeDestroys[destroy] = nil
		for _, cleanup in cleanups do
			cleanup()
		end
		if ownGate ~= nil then
			ownGate:Destroy()
		end
		keysOn:Destroy()
		enabled:Destroy()
		focused:Destroy()
		active:Destroy()
	end
	if Testing.isTracking() then
		activeDestroys[destroy] = true
	end
	if container ~= nil then
		table.insert(cleanups, Handles.onDestroying(container, destroy))
	end
	if Flux.getOwner() ~= nil then
		Flux.cleanup(destroy)
	end

	return table.freeze({
		active = active :: Flux.Node<GuiObject?>,
		setActive = setActive,
		move = move,
		first = first,
		last = last,
		activate = activate,
		type = typeCharacter,
		focused = if follow then focused :: Flux.Node<boolean> elseif gate ~= nil then keysOn else enabled,
		Destroy = destroy,
	})
end

-- Testing & Exports -----------------------------------------------------------

const function pressed(x: number, y: number)
	broadcastWithin(function(member: WithinMember)
		member.press(x, y, nil, nil)
	end)
end

const function reset()
	for destroy in table.clone(activeDestroys) do
		destroy()
	end
	table.clear(activeDestroys)
	table.clear(withinMembers)
	memberSnapshot = nil
	withinCount = 0
	selectionFallbackCount = 0
	unlistenSelectionFallback()
	unlistenWithin()
	if blankFrame ~= nil then
		blankFrame:Destroy()
		blankFrame = nil
	end
end

Testing.register("Focus", {
	reset = reset,
	pressed = pressed,
	tracked = function(): number
		local n = 0
		for _ in activeDestroys do
			n += 1
		end
		return n
	end,
})

return table.freeze({
	--[[
	Creates a focus scope managing `SelectionGroup`, navigation trapping, and gamepad `GuiService.SelectedObject`
	save/restore for `container`.

	[Open Documentation](https://flux.kohl.gg/api/Focus#scope)
	]]
	scope = focusScope,
	--[[
	Creates a region focus handle tracking keyboard and gamepad focus inside `root`.

	[Open Documentation](https://flux.kohl.gg/api/Focus#within)
	]]
	within = focusWithin,
	--[[
	Creates a roving focus controller bound to optional `container` and `options`. Cleans up automatically on
	`container.Destroying` or active Flux scope teardown.

	[Open Documentation](https://flux.kohl.gg/api/Focus#roving)
	]]
	roving = rovingFocus,
	--[[
	Returns a shared transparent `Frame` suitable for `GuiObject.SelectionImageObject` when drawing custom focus rings.

	[Open Documentation](https://flux.kohl.gg/api/Focus#blankselectionimage)
	]]
	blankSelectionImage = blankSelectionImage,
})
