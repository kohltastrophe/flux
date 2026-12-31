--!strict
--!optimize 2
--[[
Unified focus management: gamepad selection scopes with save/restore (`Focus.scope`), region focus tracking
(`Focus.within`), roving focus navigation with typeahead and TextBox support (`Focus.roving`), and a shared blank
selection image (`Focus.blankSelectionImage`) for custom focus rings.

```luau
const scope = Focus.scope(dialog, { initial = confirmButton, restore = triggerButton })
const gate = Focus.within(tree, { except = { propertiesPane } })
const roving = Focus.roving(list, { items = function() return rows end, enabled = open, onActivate = pick })
```

[Open Documentation](https://flux.kohl.gg/guide/packages/primitives)
]]

const Flux = require("./Flux")
const Handles = require("./Handles")
const Input = require("./Input")
const Interact = require("./Interact")
const InteractHit = require("./InteractHit")
const Internal = require("./Internal")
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
	--[[
	Ordered list (or reactive node/getter) of navigable item elements; when omitted, auto-discovers visible interactive
	`GuiObject` children of `container` ordered by `LayoutOrder`.

	[Open Documentation](https://flux.kohl.gg/api/Focus#rovingoptions)
	]]
	items: Flux.Reactive<{ GuiObject }>?,
	--[[
	Reactive gate disabling navigation and activation when `false` (`true` by default).

	[Open Documentation](https://flux.kohl.gg/api/Focus#rovingoptions)
	]]
	enabled: Flux.Reactive<boolean>?,
	--[[
	Navigation axes for arrow and D-pad input (`"vertical"` by default).

	[Open Documentation](https://flux.kohl.gg/api/Focus#rovingoptions)
	]]
	orientation: RovingOrientation?,
	--[[
	Wrap past the first and last items when moving with arrow keys (`false` by default).

	[Open Documentation](https://flux.kohl.gg/api/Focus#rovingoptions)
	]]
	loop: boolean?,
	--[[
	Callback invoked by `activate()` or `Enter`/`Space` when an item is active.

	[Open Documentation](https://flux.kohl.gg/api/Focus#rovingoptions)
	]]
	onActivate: ((item: GuiObject) -> ())?,
	--[[
	Maps an item to searchable text for alphanumeric prefix typeahead (1-second buffer reset).

	[Open Documentation](https://flux.kohl.gg/api/Focus#rovingoptions)
	]]
	typeahead: ((item: GuiObject) -> string)?,
	--[[
	Allow arrow and `Home`/`End` navigation while a `TextBox` has focus (`false` by default).

	[Open Documentation](https://flux.kohl.gg/api/Focus#rovingoptions)
	]]
	withTextBox: boolean?,
	--[[
	Grid column count; enables 2D vertical row stepping across columns.

	[Open Documentation](https://flux.kohl.gg/api/Focus#rovingoptions)
	]]
	columns: Flux.Reactive<number>?,
	--[[
	Mirror `GuiService.SelectedObject` / container selection changes into `active` and push `active` back to
	`SelectedObject` (`false` by default).

	[Open Documentation](https://flux.kohl.gg/api/Focus#rovingoptions)
	]]
	followSelection: boolean?,
	--[[
	Focus gate: `true` creates a `Focus.within` watcher on `container`, or pass an existing `WithinHandle`.

	[Open Documentation](https://flux.kohl.gg/api/Focus#rovingoptions)
	]]
	within: (boolean | WithinHandle)?,
	--[[
	Intercept key/gamepad input before default navigation; return `true` to consume the event.

	[Open Documentation](https://flux.kohl.gg/api/Focus#rovingoptions)
	]]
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
const ROVING_REPEAT_DELAY = 0.35
const ROVING_REPEAT_INTERVAL = 0.06
const BEHAVIORS = { "SelectionBehaviorUp", "SelectionBehaviorDown", "SelectionBehaviorLeft", "SelectionBehaviorRight" }
const PRESSES = Internal.PRESS_TYPES
const EMPTY_ROVING_OPTIONS: RovingOptions = table.freeze({}) :: RovingOptions
const EMPTY_ITEMS: { GuiObject } = table.freeze({}) :: any

const pluginGuiOf = PluginHost.of
const getSelectionChangedSignal = PluginHost.selectionChangedSignal
const canSelect = PluginHost.canSelect
const canSelectHost = PluginHost.canSelectHost
const isDescendantOrSelf = PluginHost.isDescendantOrSelf

const scopes = Handles.new() :: Handles.Handles<GuiObject, ScopeHandle>
const withins = Handles.new() :: Handles.Handles<GuiObject, WithinHandle>
const rovings = Handles.new() :: Handles.Handles<GuiObject, RovingHandle>
const activeDestroys = Testing.tracker()
local blankFrame: Frame? = nil

const function noop(_self: any?) end
const NOOP_SCOPE: ScopeHandle = table.freeze({ focus = noop, restore = noop, Destroy = noop })

const function scopeOf(root: GuiObject): ScopeHandle?
	return if root ~= nil then scopes[root] else nil
end

const function withinOf(root: GuiObject): WithinHandle?
	return if root ~= nil then withins[root] else nil
end

const function rovingOf(container: GuiObject): RovingHandle?
	return if container ~= nil then rovings[container] else nil
end

const function currentSelected(): GuiObject?
	return if IS_ROBLOX then game:GetService("GuiService").SelectedObject else nil
end

const function setSelectedObject(guiService: GuiService, target: GuiObject?)
	Internal.tryWriteProp(guiService, "SelectedObject", target)
end

const function canSelectInLayer(object: GuiObject, validLayer: LayerCollector): boolean
	if not object.Selectable or not object.Interactable then
		return false
	end
	const size = object.AbsoluteSize
	if size.X <= 0 or size.Y <= 0 then
		return false
	end
	const pos = object.AbsolutePosition
	local left, top, right, bottom = pos.X, pos.Y, pos.X + size.X, pos.Y + size.Y
	local hostLayer: LayerCollector? = nil
	local current: Instance? = object.Parent
	while current ~= nil do
		if current:IsA("LayerCollector") then
			hostLayer = current
			break
		elseif current:IsA("GuiObject") then
			if not current.Visible or not current.Interactable then
				return false
			end
			if current:IsA("ScrollingFrame") then
				const frameSize = current.AbsoluteSize
				const win = current.AbsoluteWindowSize
				if frameSize.X <= 0 or frameSize.Y <= 0 or win.X <= 0 or win.Y <= 0 then
					return false
				end
				const at = current.AbsolutePosition
				left = at.X
				top = at.Y
				right = at.X + math.min(frameSize.X, win.X)
				bottom = at.Y + math.min(frameSize.Y, win.Y)
			elseif (current.ClipsDescendants and current.Rotation == 0) or current:IsA("CanvasGroup") then
				const frameSize = current.AbsoluteSize
				if frameSize.X <= 0 or frameSize.Y <= 0 then
					return false
				end
				const at = current.AbsolutePosition
				left = math.max(left, at.X)
				top = math.max(top, at.Y)
				right = math.min(right, at.X + frameSize.X)
				bottom = math.min(bottom, at.Y + frameSize.Y)
				if right <= left or bottom <= top then
					return false
				end
			end
		end
		current = current.Parent
	end
	if hostLayer == nil then
		return false
	elseif hostLayer ~= validLayer and (not hostLayer.Enabled or not canSelectHost(hostLayer)) then
		return false
	end
	const layerSize = hostLayer.AbsoluteSize
	if layerSize.X > 0 and layerSize.Y > 0 then
		const layerPos = hostLayer.AbsolutePosition
		const minX = if hostLayer:IsA("ScreenGui") then 0 else layerPos.X
		const minY = if hostLayer:IsA("ScreenGui") then 0 else layerPos.Y
		left = math.max(left, minX)
		top = math.max(top, minY)
		right = math.min(right, layerPos.X + layerSize.X)
		bottom = math.min(bottom, layerPos.Y + layerSize.Y)
		if right <= left or bottom <= top then
			return false
		end
	end
	return true
end

const function firstSelectable(container: GuiObject): GuiObject?
	const validLayer: LayerCollector? = if container:IsA("LayerCollector")
		then container
		else container:FindFirstAncestorWhichIsA("LayerCollector")
	if validLayer == nil or not validLayer.Enabled or not Visible.now(container) or not canSelectHost(validLayer) then
		return nil
	end
	local hidden: GuiObject? = nil
	const function search(parent: Instance): GuiObject?
		const children = parent:GetChildren()
		const childCount = #children
		if childCount == 0 then
			return nil
		end
		if childCount > 1 then
			-- LayoutOrder only ranks siblings. The fraction keeps siblings with the same order in child order.
			const rank: { [Instance]: number } = {}
			for index, child in children do
				rank[child] = (if child:IsA("GuiObject") then child.LayoutOrder else 0) + index / (childCount + 1)
			end
			table.sort(children, function(a: Instance, b: Instance): boolean
				return rank[a] < rank[b]
			end)
		end
		for _, child in children do
			const isGui = child:IsA("GuiObject")
			if isGui and not (child :: GuiObject).Visible then
				continue
			end
			if isGui and canSelectInLayer(child :: GuiObject, validLayer) then
				const gui = child :: GuiObject
				if Visible.onScreen(gui, container) then
					return gui
				end
				hidden = hidden or gui
			end
			const found = search(child)
			if found ~= nil then
				return found
			end
		end
		return nil
	end
	return search(container) or hidden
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
		if container == nil then
			return NOOP_SCOPE
		end
		local destroyedHeadless = false
		local stopHeadlessDestroy: (() -> ())? = nil
		local headlessHandle: ScopeHandle
		const function destroyHeadless(_self: any?)
			if destroyedHeadless then
				return
			end
			destroyedHeadless = true
			activeDestroys.untrack(destroyHeadless)
			if stopHeadlessDestroy ~= nil then
				const stop = stopHeadlessDestroy
				stopHeadlessDestroy = nil
				stop()
			end
			if scopes[container] == headlessHandle then
				scopes[container] = nil
			end
		end
		headlessHandle = table.freeze({
			focus = function() end,
			restore = function() end,
			Destroy = destroyHeadless,
		}) :: ScopeHandle
		scopes[container] = headlessHandle
		activeDestroys.track(destroyHeadless)
		stopHeadlessDestroy = Handles.onDestroying(container, destroyHeadless)
		if Flux.getOwner() ~= nil then
			Flux.cleanup(destroyHeadless)
		end
		return headlessHandle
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
			if current:IsA("ScrollingFrame") then
				table.insert(layoutConns, current:GetPropertyChangedSignal("AbsolutePosition"):Connect(retryFocus))
				table.insert(layoutConns, current:GetPropertyChangedSignal("AbsoluteWindowSize"):Connect(retryFocus))
			elseif current:IsA("GuiObject") and (current.ClipsDescendants or current:IsA("CanvasGroup")) then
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
	local handle: ScopeHandle
	const function destroy(_self: any?)
		if destroyed then
			return
		end
		destroyed = true
		activeDestroys.untrack(destroy)
		pendingFocus = false
		releaseMounting()
		if stopDestroying then
			const stop = stopDestroying
			stopDestroying = nil
			stop()
		end
		if container ~= nil and scopes[container] == handle then
			scopes[container] = nil
		end
		-- The container may already be destroyed or locked during teardown.
		const _okRestore = pcall(function()
			container.SelectionGroup = wasGroup
			for property, behavior in wasBehavior do
				directions[property] = behavior
			end
		end)
		restoreSelection()
	end

	handle = table.freeze({ focus = focus, restore = restoreSelection, Destroy = destroy })
	if container ~= nil then
		scopes[container] = handle
	end
	activeDestroys.track(destroy)
	stopDestroying = Handles.onDestroying(container, destroy)
	if Flux.getOwner() then
		Flux.cleanup(destroy)
	end

	return handle
end

-- Focus.within ----------------------------------------------------------------

--- @ignore
type WithinMember = {
	press: (x: number, y: number, input: InputObject?, source: PluginGui?) -> (),
	selection: (selected: GuiObject?) -> (),
	textBox: (box: TextBox) -> (),
	blur: (source: PluginGui?) -> (),
	chat: () -> (),
}

const withinMembers: { [WithinMember]: true } = {}
local memberSnapshot: { WithinMember }? = nil
local withinCount = 0
const withinStops: { () -> () } = {}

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
		table.insert(
			withinStops,
			Input.onSelectedChanged(function(selected: GuiObject?)
				broadcastWithin(function(member: WithinMember)
					member.selection(selected)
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
end

const function leaveWithin(member: WithinMember)
	if not withinMembers[member] then
		return
	end
	withinMembers[member] = nil
	memberSnapshot = nil
	withinCount -= 1
	if withinCount == 0 then
		unlistenWithin()
	end
end

const function isDescendantOrSelfSafe(object: Instance, ancestor: Instance): boolean
	if isDescendantOrSelf(object, ancestor) then
		return true
	end
	if typeof(object) ~= "Instance" and type((object :: any).IsDescendantOf) ~= "function" then
		local cur: any = (object :: any).Parent
		while cur ~= nil do
			if cur == ancestor then
				return true
			end
			cur = cur.Parent
		end
	end
	return false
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
			if isDescendantOrSelfSafe(object, part) then
				return true
			end
		end
		return false
	end

	const function within(object: Instance): boolean
		return isDescendantOrSelfSafe(object, root) and not excepted(object)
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
		selection = function(selected: GuiObject?)
			if selected == nil then
				if focusOrigin == "selection" then
					setFocused(false, "selection")
				end
			else
				setFocused(within(selected), "selection")
			end
		end,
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
				if not amISelected and not isDescendantOrSelfSafe(newSelection, root) then
					setFocused(false, "selection")
					return
				end
				setFocused(not excepted(newSelection), "selection")
			end
		) :: RBXScriptConnection
	end

	local ancestryConn: RBXScriptConnection? = nil
	local stopDestroying: (() -> ())? = nil
	local handle: WithinHandle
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
	if not focused:peek() then
		const focusedBox = Input.focusedTextBoxNow()
		if focusedBox ~= nil and within(focusedBox) then
			setFocused(true, "manual")
		end
	end

	const function destroy(_self: any?)
		if destroyed then
			return
		end
		destroyed = true
		activeDestroys.untrack(destroy)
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
		if root ~= nil and withins[root] == handle then
			withins[root] = nil
		end
		stopPlugin()
		focused:Destroy()
	end

	handle = table.freeze({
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
	if root ~= nil then
		withins[root] = handle
	end
	activeDestroys.track(destroy)
	stopDestroying = Handles.onDestroying(root, destroy)
	if Flux.getOwner() ~= nil then
		Flux.cleanup(destroy)
	end

	return handle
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

const function discoverContainerItems(container: GuiObject?): { GuiObject }
	if container == nil then
		return EMPTY_ITEMS
	end
	const getChildren: unknown = (container :: any).GetChildren
	if type(getChildren) ~= "function" then
		return EMPTY_ITEMS
	end
	const children: { Instance } = (getChildren :: (any) -> { Instance })(container)
	if #children == 0 then
		return EMPTY_ITEMS
	end
	const discovered: { GuiObject } = {}
	local prevOrder = -math.huge
	local needsSort = false
	for _, child in children do
		const isA = (child :: any).IsA
		if type(isA) == "function" and child:IsA("GuiObject") then
			const gui = child :: GuiObject
			if
				gui.Visible ~= false
				and gui.Selectable ~= false
				and InteractHit.isInteractable(gui)
				and (gui.Selectable == true or gui:IsA("GuiButton") or gui:IsA("TextBox"))
			then
				const orderVal = gui.LayoutOrder or 0
				if orderVal < prevOrder then
					needsSort = true
				else
					prevOrder = orderVal
				end
				table.insert(discovered, gui)
			end
		end
	end
	if needsSort and #discovered > 1 then
		const indexOf: { [GuiObject]: number } = {}
		for i, gui in discovered do
			indexOf[gui] = i
		end
		table.sort(discovered, function(a: GuiObject, b: GuiObject): boolean
			const oa, ob = a.LayoutOrder or 0, b.LayoutOrder or 0
			if oa ~= ob then
				return oa < ob
			end
			return indexOf[a] < indexOf[b]
		end)
	end
	return discovered
end

const function rovingFocus(container: GuiObject?, options: RovingOptions?): RovingHandle
	const opts: RovingOptions = options or EMPTY_ROVING_OPTIONS
	const active = Flux.signal(nil :: GuiObject?)
	const enabled = Flux.computed(function(): boolean
		return Flux.read(opts.enabled) ~= false
	end)
	const orientation = opts.orientation or "vertical"
	const rawItems = opts.items
	const itemsSource: Flux.Reactive<{ GuiObject }>? = if type(rawItems) == "function"
		then Flux.bindContext(rawItems :: () -> { GuiObject })
		else rawItems
	const function getItems(): { GuiObject }
		if itemsSource == nil then
			return discoverContainerItems(container)
		end
		const resolved = Flux.untrack(function(): { GuiObject }?
			return Flux.read(itemsSource)
		end)
		return if resolved ~= nil then resolved else EMPTY_ITEMS
	end
	const onActivate = if opts.onActivate then Flux.bindContext(opts.onActivate) else nil
	const typeaheadFn = if opts.typeahead then Flux.bindContext(opts.typeahead) else nil
	const onKeyHook = if opts.onKey then Flux.bindContext(opts.onKey) else nil

	local destroyed = false
	local buffer = ""
	local typedAt = -math.huge
	local stopActiveDestroy: (() -> ())? = nil

	const function clearActiveDestroy()
		if stopActiveDestroy ~= nil then
			const stop = stopActiveDestroy
			stopActiveDestroy = nil
			stop()
		end
	end

	const function assignActive(item: GuiObject?)
		if destroyed then
			return
		end
		if active:peek() == item and (item == nil or stopActiveDestroy ~= nil) then
			return
		end
		clearActiveDestroy()
		active:set(item)
		if
			item ~= nil
			and not destroyed
			and (type(item) == "table" or typeof(item) == "Instance")
			and (item :: any).Destroying ~= nil
		then
			local cleared = false
			stopActiveDestroy = Handles.onDestroying(item, function()
				cleared = true
				stopActiveDestroy = nil
				if not destroyed and active:peek() == item then
					active:set(nil)
				end
			end)
			if cleared then
				stopActiveDestroy = nil
			end
		end
	end

	const function setSelected(item: GuiObject?)
		if destroyed or not enabled:peek() then
			return
		end
		assignActive(item)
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
		elseif opts.loop then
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
		const cols = math.max(1, math.floor(Flux.read(opts.columns) or 1))
		const items = getItems()
		const count = #items
		if count == 0 then
			setSelected(nil)
			return
		end
		const held = active:peek()
		const current = if held then table.find(items, held) else nil
		if current == nil then
			move(direction)
			return
		end
		const totalRows = math.ceil(count / cols)
		const row = math.ceil(current / cols)
		const col = (current - 1) % cols + 1
		if direction > 0 then
			if row < totalRows then
				setSelected(items[math.min(current + cols, count)])
			elseif opts.loop then
				setSelected(items[math.min(col, count)])
			end
		elseif direction < 0 then
			if row > 1 then
				setSelected(items[current - cols])
			elseif opts.loop then
				setSelected(items[math.min((totalRows - 1) * cols + col, count)])
			end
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
	const follow = opts.followSelection == true
	const focused = Flux.signal(not follow)
	local gate: WithinHandle? = nil
	local ownGate: WithinHandle? = nil
	const withinOpt = opts.within
	if type(withinOpt) == "table" then
		gate = withinOpt
	elseif withinOpt == true and container ~= nil and IS_ROBLOX then
		ownGate = focusWithin(container)
		gate = ownGate
	end
	const grid = opts.columns ~= nil
	const vertical = orientation ~= "horizontal" or grid
	const horizontal = orientation ~= "vertical" or grid

	const repeatSlot = Flux.withOwner(nil, Flux.Clock.slot)
	local repeatKey: any = nil
	local repeatSource: PluginGui? = nil
	local repeatStep: (() -> ())? = nil

	const function cancelRepeat()
		repeatKey = nil
		repeatSource = nil
		repeatStep = nil
		repeatSlot:cancel()
	end

	const function canContinueRepeat(): boolean
		if destroyed or not enabled:peek() or not focused:peek() then
			return false
		end
		if gate ~= nil and not gate.active() then
			return false
		end
		if IS_ROBLOX and repeatSource == nil and game:GetService("GuiService").MenuIsOpen then
			return false
		end
		if container ~= nil then
			if IS_ROBLOX and typeof(container) == "Instance" and not container:IsDescendantOf(game) then
				return false
			end
			if pluginGuiOf(container) ~= repeatSource then
				return false
			end
		end
		const box = Input.focusedTextBoxNow()
		if box ~= nil then
			if opts.withTextBox ~= true then
				return false
			end
		elseif Input.isTyping() then
			return false
		end
		return true
	end

	const function startRepeat(key: any, source: PluginGui?, stepFn: () -> ())
		cancelRepeat()
		repeatKey = key
		repeatSource = source
		repeatStep = stepFn
		const function tick()
			if repeatKey ~= key or repeatStep ~= stepFn or not canContinueRepeat() then
				cancelRepeat()
				return
			end
			stepFn()
			if repeatKey == key and repeatStep == stepFn and not destroyed then
				repeatSlot:delay(ROVING_REPEAT_INTERVAL, tick)
			end
		end
		if not destroyed then
			repeatSlot:delay(ROVING_REPEAT_DELAY, tick)
		end
	end

	const function stepDirectional(key: any, source: PluginGui?, isRow: boolean, delta: number)
		const function stepFn()
			if isRow then
				moveRow(delta)
			else
				move(delta)
			end
		end
		stepFn()
		startRepeat(key, source, stepFn)
	end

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
		const isGamepad = Internal.isGamepadKind(kind)
		if kind ~= Enum.UserInputType.Keyboard and not isGamepad then
			return
		end
		const focusedBox = Input.focusedTextBoxNow()
		const inTextBox = focusedBox ~= nil
		if not inTextBox and Input.isTyping() then
			return
		end
		if inTextBox and opts.withTextBox ~= true then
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
		if processed and not (inTextBox and opts.withTextBox == true) and not allowGamepadProcessed then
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
				stepDirectional(key, source, grid, direction)
			elseif horizontal and key == Enum.KeyCode.DPadLeft then
				stepDirectional(key, source, false, -1)
			elseif horizontal and key == Enum.KeyCode.DPadRight then
				stepDirectional(key, source, false, 1)
			end
			return
		end
		if vertical and (key == Enum.KeyCode.Up or key == Enum.KeyCode.Down) then
			const direction = if key == Enum.KeyCode.Up then -1 else 1
			stepDirectional(key, source, grid, direction)
			return
		elseif horizontal and key == Enum.KeyCode.Left then
			stepDirectional(key, source, false, -1)
			return
		elseif horizontal and key == Enum.KeyCode.Right then
			stepDirectional(key, source, false, 1)
			return
		end
		cancelRepeat()
		if key == Enum.KeyCode.Home or key == Enum.KeyCode.End then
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
		elseif
			typeaheadFn
			and IS_ROBLOX
			and not (
				input:IsModifierKeyDown(Enum.ModifierKey.Ctrl)
				or input:IsModifierKeyDown(Enum.ModifierKey.Alt)
				or input:IsModifierKeyDown(Enum.ModifierKey.Meta)
			)
		then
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
		cancelRepeat()
		if keyStop ~= nil then
			const stop = keyStop
			keyStop = nil
			stop()
		end
	end

	const function syncRovingListeners()
		if enabled:get() then
			if rovingSelectedStop == nil then
				rovingSelectedStop = Flux.withOwner(nil, function(): () -> ()
					if selectionSig ~= nil then
						const conn: any = selectionSig:Connect(
							function(amISelected: boolean, previousSelection: GuiObject?, newSelection: GuiObject?)
								if destroyed then
									return
								end
								if
									newSelection == nil
									or (not amISelected and not isInsideContainer(newSelection, container))
								then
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
					Flux.untrack(function()
						onSelection(currentSelected())
					end)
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
					const stopBegan = Input.onInputBegan(onKey)
					const stopEnded = Input.onInputEnded(function(input: InputObject)
						if repeatKey ~= nil and input.KeyCode == repeatKey then
							cancelRepeat()
						end
					end)
					const stopBlur = Input.onWindowFocusReleased(function(source: PluginGui?)
						if repeatKey ~= nil and source == repeatSource then
							cancelRepeat()
						end
					end)
					return function()
						cancelRepeat()
						stopBegan()
						stopEnded()
						stopBlur()
					end
				end)
			end
		else
			stopKeys()
		end
	end

	Flux.untrack(syncRovingListeners)
	const watch = Flux.effect(syncRovingListeners)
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

	local keysOn: Flux.Node<boolean>? = nil
	if not follow and gate ~= nil then
		const activeGate = gate
		keysOn = Flux.computed(function(): boolean
			return enabled:get() and activeGate.focused:get()
		end)
	end

	local handle: RovingHandle
	const function destroy(_self: any?)
		if destroyed then
			return
		end
		destroyed = true
		activeDestroys.untrack(destroy)
		cancelRepeat()
		clearActiveDestroy()
		for _, cleanup in cleanups do
			cleanup()
		end
		if container ~= nil and rovings[container] == handle then
			rovings[container] = nil
		end
		if ownGate ~= nil then
			ownGate:Destroy()
		end
		if keysOn ~= nil then
			keysOn:Destroy()
		end
		enabled:Destroy()
		focused:Destroy()
		active:Destroy()
	end

	handle = table.freeze({
		active = active :: Flux.Node<GuiObject?>,
		setActive = setActive,
		move = move,
		first = first,
		last = last,
		activate = activate,
		type = typeCharacter,
		focused = if follow then focused :: Flux.Node<boolean> elseif keysOn ~= nil then keysOn else enabled,
		Destroy = destroy,
	})
	if container ~= nil then
		rovings[container] = handle
	end
	activeDestroys.track(destroy)
	if container ~= nil then
		table.insert(cleanups, Handles.onDestroying(container, destroy))
	end
	if Flux.getOwner() ~= nil then
		Flux.cleanup(destroy)
	end

	return handle
end

-- Testing & Exports -----------------------------------------------------------

const function pressed(x: number, y: number)
	broadcastWithin(function(member: WithinMember)
		member.press(x, y, nil, nil)
	end)
end

const function reset()
	activeDestroys.reset()
	Handles.clear(scopes)
	Handles.clear(withins)
	Handles.clear(rovings)
	table.clear(withinMembers)
	memberSnapshot = nil
	withinCount = 0
	unlistenWithin()
	if blankFrame ~= nil then
		blankFrame:Destroy()
		blankFrame = nil
	end
end

Testing.register("Focus", {
	reset = reset,
	pressed = pressed,
	tracked = activeDestroys.count,
})

return table.freeze({
	--[[
	Creates a focus scope managing `SelectionGroup`, navigation trapping, and gamepad `GuiService.SelectedObject`
	save/restore for `container`.

	[Open Documentation](https://flux.kohl.gg/api/Focus#scope)
	]]
	scope = focusScope,
	--[[
	Returns the active `ScopeHandle` attached to `root`, or `nil` if none is attached.

	[Open Documentation](https://flux.kohl.gg/api/Focus#scopeof)
	]]
	scopeOf = scopeOf,
	--[[
	Creates a region focus handle tracking keyboard and gamepad focus inside `root`.

	[Open Documentation](https://flux.kohl.gg/api/Focus#within)
	]]
	within = focusWithin,
	--[[
	Returns the active `WithinHandle` attached to `root`, or `nil` if none is attached.

	[Open Documentation](https://flux.kohl.gg/api/Focus#withinof)
	]]
	withinOf = withinOf,
	--[[
	Creates a roving focus controller bound to optional `container` and `options`. Cleans up automatically on
	`container.Destroying` or active Flux scope teardown.

	[Open Documentation](https://flux.kohl.gg/api/Focus#roving)
	]]
	roving = rovingFocus,
	--[[
	Returns the active `RovingHandle` attached to `container`, or `nil` if none is attached.

	[Open Documentation](https://flux.kohl.gg/api/Focus#rovingof)
	]]
	rovingOf = rovingOf,
	--[[
	Returns a shared transparent `Frame` suitable for `GuiObject.SelectionImageObject` when drawing custom focus rings.

	[Open Documentation](https://flux.kohl.gg/api/Focus#blankselectionimage)
	]]
	blankSelectionImage = blankSelectionImage,
})
