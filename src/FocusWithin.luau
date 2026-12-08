--!strict
--[[
Tracks whether keyboard focus belongs to a UI region (a list, tree, or calendar grid). Focus enters on a press
inside the region or when gamepad selection moves into it, and leaves on outside presses, `TextBox` or chat bar
focus, window blur, external selection changes, or ancestry removal.

```luau
local gate = FocusWithin.new(tree, { except = { propertiesPane } })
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

--[[
Configuration options accepted by `FocusWithin.new`.

[Open Documentation](https://flux.kohl.gg/api/FocusWithin#options)
]]
export type Options = {
	except: { GuiObject }?,
}

--[[
Region focus handle returned by `FocusWithin.new`.

[Open Documentation](https://flux.kohl.gg/api/FocusWithin#focuswithin-1)
]]
export type FocusWithin = {
	--[[
	Reactive boolean node tracking whether keyboard focus currently belongs to this region.

	[Open Documentation](https://flux.kohl.gg/api/FocusWithin#focuswithin-1)
	]]
	read focused: Flux.Node<boolean>,
	--[[
	Returns `true` when not destroyed, `focused:peek()` is `true`, and the root is currently visible.

	[Open Documentation](https://flux.kohl.gg/api/FocusWithin#focuswithin-1)
	]]
	read active: () -> boolean,
	--[[
	Explicitly sets `focused` to `on` while the handle has not been destroyed.

	[Open Documentation](https://flux.kohl.gg/api/FocusWithin#focuswithin-1)
	]]
	read set: (on: boolean) -> (),
	--[[
	Unregisters global input listeners and destroys the `focused` node.

	[Open Documentation](https://flux.kohl.gg/api/FocusWithin#focuswithin-1)
	]]
	read Destroy: (self: unknown) -> (),
}

--- @ignore
type Member = {
	press: (x: number, y: number, input: InputObject?, source: PluginGui?) -> (),
	selection: ((selected: GuiObject?) -> ())?,
	textBox: (box: TextBox) -> (),
	blur: (source: PluginGui?) -> (),
	chat: () -> (),
}

const IS_ROBLOX = game ~= nil
const PRESSES: { [any]: boolean } = {
	[Enum.UserInputType.MouseButton1] = true,
	[Enum.UserInputType.MouseButton2] = true,
	[Enum.UserInputType.MouseButton3] = true,
	[Enum.UserInputType.Touch] = true,
}

const members: { [Member]: true } = {}
local memberSnapshot: { Member }? = nil
const activeDestroys: { [() -> ()]: true } = {}
local count = 0
local selectionFallbackCount = 0
const stops: { () -> () } = {}
local selectedStop: (() -> ())? = nil

const pluginGuiOf = PluginHost.of
const getSelectionChangedSignal = PluginHost.selectionChangedSignal

const function isDescendantOrSelf(object: Instance, ancestor: Instance): boolean
	if object == ancestor then
		return true
	end
	const isDesc: any = (object :: any).IsDescendantOf
	if type(isDesc) == "function" then
		if typeof(object) == "Instance" and typeof(ancestor) ~= "Instance" then
			return false
		end
		return (isDesc :: (any, any) -> boolean)(object, ancestor) == true
	end
	return false
end

const function broadcast(each: (member: Member) -> ())
	local list = memberSnapshot
	if list == nil then
		const built: { Member } = {}
		for member in members do
			table.insert(built, member)
		end
		list = built
		memberSnapshot = built
	end
	for _, member in list :: { Member } do
		if members[member] then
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
			broadcast(function(member: Member)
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

const function listen()
	Flux.withOwner(nil, function()
		table.insert(
			stops,
			Input.onInputBegan(function(input: InputObject, _processed: boolean, source: PluginGui?)
				if PRESSES[input.UserInputType] then
					const position = input.Position
					broadcast(function(member: Member)
						member.press(position.X, position.Y, input, source)
					end)
				end
			end)
		)
		table.insert(
			stops,
			Input.onWindowFocusReleased(function(source: PluginGui?)
				broadcast(function(member: Member)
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
				broadcast(function(member: Member)
					member.textBox(box)
				end)
			end
		end)
		table.insert(stops, function()
			boxWatch:Destroy()
		end)
		table.insert(
			stops,
			Input.onChatFocusChanged(function(focused: boolean)
				if focused then
					broadcast(function(member: Member)
						member.chat()
					end)
				end
			end)
		)
	end)
end

const function unlisten()
	for _, stop in stops do
		stop()
	end
	table.clear(stops)
end

const function join(member: Member)
	members[member] = true
	memberSnapshot = nil
	count += 1
	if count == 1 then
		listen()
	end
	if member.selection ~= nil then
		selectionFallbackCount += 1
		if selectionFallbackCount == 1 then
			listenSelectionFallback()
		end
	end
end

const function leave(member: Member)
	if not members[member] then
		return
	end
	members[member] = nil
	memberSnapshot = nil
	count -= 1
	if member.selection ~= nil then
		selectionFallbackCount -= 1
		if selectionFallbackCount == 0 then
			unlistenSelectionFallback()
		end
	end
	if count == 0 then
		unlisten()
	end
end

const shown = Visible.now

const function focusWithin(root: GuiObject, options: Options?): FocusWithin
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
		if
			not Interact.isViewport2D(root)
			or pluginGuiOf(root) ~= source
			or not shown(root)
			or not Interact.pointIn(x, y, root)
		then
			return false
		end
		if type((root :: any).FindFirstAncestorWhichIsA) == "function" and Interact.covered(x, y, root, input) then
			return false
		end
		if except ~= nil then
			for _, part in except do
				if part.Parent ~= nil and Interact.pointIn(x, y, part) and shown(part) then
					return false
				end
			end
		end
		return true
	end

	const selectionSig = getSelectionChangedSignal(root)
	local selectionConn: RBXScriptConnection? = nil

	const member: Member = {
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
	join(member)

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
		const selected = game:GetService("GuiService").SelectedObject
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
		leave(member)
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
			return not destroyed and focused:peek() and shown(root)
		end,
		set = function(on: boolean)
			if not destroyed then
				setFocused(on, "manual")
			end
		end,
		Destroy = destroy,
	})
end

const FocusWithin = {}

const function pressed(x: number, y: number)
	broadcast(function(member: Member)
		member.press(x, y, nil, nil)
	end)
end

--[[
Creates a `FocusWithin` handle tracking focus inside `root`.

[Open Documentation](https://flux.kohl.gg/api/FocusWithin#new)
]]
FocusWithin.new = focusWithin

const function reset()
	for destroy in table.clone(activeDestroys) do
		destroy()
	end
	table.clear(activeDestroys)
	table.clear(members)
	memberSnapshot = nil
	count = 0
	selectionFallbackCount = 0
	unlistenSelectionFallback()
	unlisten()
end

Testing.register("FocusWithin", {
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

return table.freeze(FocusWithin)
