--!strict
--[[
Roving focus controller: tracks one active `GuiObject` across a dynamic list with arrow/D-pad navigation, `Home`/`End`,
`Enter`/`Space` activation, prefix typeahead, and optional `GuiService.SelectedObject` synchronization.

```luau
local roving = RovingFocus.new(list, { items = rows, enabled = open, onActivate = pick })
```

[Open Documentation](https://flux.kohl.gg/guide/packages/primitives)
]]

const FocusWithin = require("./FocusWithin")
const Flux = require("./Flux")
const Handles = require("./Handles")
const Input = require("./Input")
const PluginHost = require("./PluginHost")
const Testing = require("./Testing")

const Enum = Flux.Compat.Enum

--[[
Navigation axes handled by arrow and D-pad keys: `"vertical"` (default), `"horizontal"`, or `"both"`.

[Open Documentation](https://flux.kohl.gg/api/RovingFocus#orientation)
]]
export type Orientation = "vertical" | "horizontal" | "both"

--[[
Configuration for `RovingFocus.new`.

[Open Documentation](https://flux.kohl.gg/api/RovingFocus#options)
]]
export type Options = {
	-- Returns the ordered list of navigable item elements.
	items: () -> { GuiObject },
	-- Reactive gate disabling navigation and activation when `false` (`true` by default).
	enabled: Flux.Reactive<boolean>?,
	-- Navigation axes for arrow and D-pad input (`"vertical"` by default).
	orientation: Orientation?,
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
	-- Focus gate: `true` creates a `FocusWithin` watcher on `container`, or pass an existing `FocusWithin` handle.
	within: (boolean | FocusWithin.FocusWithin)?,
	-- Intercept key/gamepad input before default navigation; return `true` to consume the event.
	onKey: ((input: InputObject) -> boolean?)?,
}

--[[
Handle returned by `RovingFocus.new` for inspecting and imperatively driving roving focus.

[Open Documentation](https://flux.kohl.gg/api/RovingFocus#rovingfocus-1)
]]
export type RovingFocus = {
	--[[
	Currently active item `GuiObject`, or `nil` when none is selected.

	[Open Documentation](https://flux.kohl.gg/api/RovingFocus#rovingfocus-1)
	]]
	read active: Flux.Node<GuiObject?>,
	--[[
	Clears any active typeahead buffer and sets the active item to `item`.

	[Open Documentation](https://flux.kohl.gg/api/RovingFocus#rovingfocus-1)
	]]
	read setActive: (item: GuiObject?) -> (),
	--[[
	Moves active focus by `delta` items along the current item list (wrapping if `loop` is enabled, clamping otherwise).

	[Open Documentation](https://flux.kohl.gg/api/RovingFocus#rovingfocus-1)
	]]
	read move: (delta: number) -> (),
	--[[
	Moves active focus to the first item in `items()`.

	[Open Documentation](https://flux.kohl.gg/api/RovingFocus#rovingfocus-1)
	]]
	read first: () -> (),
	--[[
	Moves active focus to the last item in `items()`.

	[Open Documentation](https://flux.kohl.gg/api/RovingFocus#rovingfocus-1)
	]]
	read last: () -> (),
	--[[
	Invokes `options.onActivate` for the current active item if it is still in `items()`, returning `true` when activated.

	[Open Documentation](https://flux.kohl.gg/api/RovingFocus#rovingfocus-1)
	]]
	read activate: () -> boolean,
	--[[
	Appends `character` to the typeahead buffer (resetting after 1 second) and selects the next matching item.

	[Open Documentation](https://flux.kohl.gg/api/RovingFocus#rovingfocus-1)
	]]
	read type: (character: string) -> (),
	--[[
	Whether keyboard navigation is currently active for this roving group.

	[Open Documentation](https://flux.kohl.gg/api/RovingFocus#rovingfocus-1)
	]]
	read focused: Flux.Node<boolean>,
	--[[
	Disconnects input/selection watchers and destroys owned reactive nodes.

	[Open Documentation](https://flux.kohl.gg/api/RovingFocus#rovingfocus-1)
	]]
	read Destroy: (self: unknown) -> (),
}

const IS_ROBLOX = game ~= nil
const TYPEAHEAD_RESET = 1
const activeDestroys: { [() -> ()]: true } = {}

const pluginGuiOf = PluginHost.of
const getSelectionChangedSignal = PluginHost.selectionChangedSignal

const function isInsideContainer(object: GuiObject?, container: GuiObject?): boolean
	if object == nil then
		return false
	end
	if container == nil or object == container then
		return true
	end
	const isDesc: any = (object :: any).IsDescendantOf
	if type(isDesc) == "function" then
		if typeof(object) == "Instance" and typeof(container) ~= "Instance" then
			return false
		end
		return (isDesc :: (any, any) -> boolean)(object, container) == true
	end
	return true
end

--[[
Creates a roving focus controller bound to optional `container` and `options`. Cleans up automatically on
`container.Destroying` or active Flux scope teardown.

[Open Documentation](https://flux.kohl.gg/api/RovingFocus#new)
]]
const function rovingFocus(container: GuiObject?, options: Options): RovingFocus
	const active = Flux.signal(nil :: GuiObject?)
	const enabled = Flux.computed(function(): boolean
		return Flux.read(options.enabled) ~= false
	end)
	const orientation = options.orientation or "vertical"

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
		const items = options.items()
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
		const items = options.items()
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
		const items = options.items()
		setSelected(items[1])
	end

	const function last()
		if destroyed or not enabled:peek() then
			return
		end
		const items = options.items()
		setSelected(items[#items])
	end

	const function activate(): boolean
		if destroyed or not enabled:peek() then
			return false
		end
		const item = active:peek()
		if item == nil or not table.find(options.items(), item) then
			return false
		end
		if options.onActivate then
			options.onActivate(item)
		end
		return true
	end

	const function typeCharacter(character: string)
		if destroyed or not enabled:peek() then
			return
		end
		const textOf = options.typeahead
		if textOf == nil then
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

		const items = options.items()
		const count = #items
		if count == 0 then
			return
		end
		const held = active:peek()
		const current = (if held then table.find(items, held) else nil) or 0
		const from = if cycling or current == 0 then current + 1 else current
		for step = 0, count - 1 do
			const index = (from - 1 + step) % count + 1
			const text = string.lower(textOf(items[index]))
			if string.sub(text, 1, #query) == query then
				setSelected(items[index])
				return
			end
		end
	end

	const cleanups: { () -> () } = {}
	const follow = options.followSelection == true
	const focused = Flux.signal(not follow)
	local gate: FocusWithin.FocusWithin? = nil
	local ownGate: FocusWithin.FocusWithin? = nil
	const within = options.within
	if type(within) == "table" then
		gate = within
	elseif within == true and container ~= nil and IS_ROBLOX then
		ownGate = FocusWithin.new(container)
		gate = ownGate
	end
	const grid = options.columns ~= nil
	const vertical = orientation ~= "horizontal" or grid
	const horizontal = orientation ~= "vertical" or grid

	const function onKey(input: InputObject, processed: boolean, source: PluginGui?)
		if destroyed or processed then
			return
		end
		if container ~= nil then
			if game ~= nil and typeof(container) == "Instance" and not container:IsDescendantOf(game) then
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
		if focusedBox == nil and Input.isTyping() then
			return
		end
		const inTextBox = focusedBox ~= nil
		if inTextBox and options.withTextBox ~= true then
			return
		end
		const own = options.onKey
		if own and own(input) == true then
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
			const selected = if IS_ROBLOX then game:GetService("GuiService").SelectedObject else nil
			if selected == nil or not table.find(options.items(), selected) then
				activate()
			end
		elseif options.typeahead and IS_ROBLOX then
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
		const ours = table.find(options.items(), selected) ~= nil
		if follow then
			focused:set(ours)
		end
		if ours then
			setActive(selected)
		end
	end

	local selectedStop: (() -> ())? = nil
	local keyStop: (() -> ())? = nil
	const function stopSelected()
		if selectedStop ~= nil then
			const stop = selectedStop
			selectedStop = nil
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
			if selectedStop == nil then
				selectedStop = Flux.withOwner(nil, function(): () -> ()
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
					onSelection(game:GetService("GuiService").SelectedObject)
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
		const syncPlugin, stopPlugin = PluginHost.watch(container)
		const ancestrySig = (container :: any).AncestryChanged
		const ancestryConn = if ancestrySig ~= nil then ancestrySig:Connect(syncPlugin) else nil
		table.insert(cleanups, function()
			if ancestryConn ~= nil then
				ancestryConn:Disconnect()
			end
			stopPlugin()
		end)
	end

	if follow and IS_ROBLOX and game:GetService("RunService"):IsClient() then
		const GuiService = game:GetService("GuiService")
		const push = Flux.effect(function()
			const item = active:get()
			if item ~= nil and focused:get() and PluginHost.canSelect(item) and GuiService.SelectedObject ~= item then
				GuiService.SelectedObject = item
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

const function reset()
	for destroy in table.clone(activeDestroys) do
		destroy()
	end
	table.clear(activeDestroys)
end

Testing.register("RovingFocus", {
	reset = reset,
	tracked = function(): number
		local n = 0
		for _ in activeDestroys do
			n += 1
		end
		return n
	end,
})

return table.freeze({ new = rovingFocus })
