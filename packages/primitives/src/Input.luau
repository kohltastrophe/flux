--!strict
--!optimize 2
--[[
Shared Roblox and `PluginGui` input coordinator: multiplexes `UserInputService` and watched `PluginGui`s with one
deferred `InputObject` deduplication pass, tracks per-`PluginGui` held keys, multiplexes `GuiService.SelectedObject`
changes, and exposes chat-safe typing detection.

[Open Documentation](https://flux.kohl.gg/guide/packages/primitives)
]]

const Flux = require("./Flux")
const Testing = require("./Testing")

const Enum = Flux.Compat.Enum
const warn: (string) -> () = (warn :: any) or print

--[[
Listener callback registered with `Input.onInputBegan` or `Input.onInputEnded`.

[Open Documentation](https://flux.kohl.gg/api/Input#inputcallback)
]]
export type InputCallback = (input: InputObject, processed: boolean, source: PluginGui?) -> ()
--[[
Listener callback registered with `Input.onSelectedChanged`, receiving `(selected, previous)`.

[Open Documentation](https://flux.kohl.gg/api/Input#selectedcallback)
]]
export type SelectedCallback = (selected: GuiObject?, previous: GuiObject?) -> ()
--[[
Listener callback registered with `Input.onWindowFocusReleased`, receiving the unfocused `PluginGui` (or `nil` for the
main viewport).

[Open Documentation](https://flux.kohl.gg/api/Input#focuslostcallback)
]]
export type FocusLostCallback = (source: PluginGui?) -> ()
--[[
Listener callback registered with `Input.onChatFocusChanged`, receiving whether Roblox chat input is focused.

[Open Documentation](https://flux.kohl.gg/api/Input#chatfocuscallback)
]]
export type ChatFocusCallback = (focused: boolean) -> ()

--- @ignore
type RootEntry = {
	count: number,
	stop: (() -> ())?,
	destroying: any?,
}

--- @ignore
type FocusWatcher = {
	count: number,
	conn: any?,
}

const function noop() end

const function getService(name: string): any
	if game == nil then
		return nil
	end
	const ok, svc = pcall(game.GetService, game, name)
	return if ok then svc else nil
end

const HAS_ENUM = Enum ~= nil and Enum.UserInputType ~= nil
const SINK_NONE: any = if Enum ~= nil and Enum.InputSink ~= nil then Enum.InputSink.None else nil
const KEYBOARD_INPUT: any = if HAS_ENUM then Enum.UserInputType.Keyboard else nil
const GAMEPAD_TYPES: { [any]: boolean } = {}

const function getProp(obj: any, prop: string): any
	return obj[prop]
end

const function readProp(obj: any, prop: string): (boolean, any)
	return pcall(getProp, obj, prop)
end

if HAS_ENUM then
	const userInputType = Enum.UserInputType
	const getItems = (userInputType :: any).GetEnumItems
	if type(getItems) == "function" then
		const ok, items = pcall(getItems, userInputType)
		if ok and type(items) == "table" then
			for _, item in items do
				const name = item.Name
				GAMEPAD_TYPES[item] = type(name) == "string" and string.sub(name, 1, 7) == "Gamepad"
			end
		end
	end
	for i = 1, 8 do
		const ok, item = readProp(userInputType, `Gamepad{i}`)
		if ok and item ~= nil then
			GAMEPAD_TYPES[item] = true
		end
	end
end

const function isGamepadInput(input: any): boolean
	if input == nil then
		return false
	end
	const kind = input.UserInputType
	if kind == nil then
		return false
	end
	const known = GAMEPAD_TYPES[kind]
	if known ~= nil then
		return known
	end
	return type(kind.Name) == "string" and string.sub(kind.Name, 1, 7) == "Gamepad"
end

const function isKeyOrButtonInput(input: any): boolean
	if input == nil or Enum == nil then
		return false
	end
	const kind = input.UserInputType
	if kind == nil then
		return false
	end
	return kind == KEYBOARD_INPUT or isGamepadInput(input)
end

--- @ignore
type ListenerEntry<T> = {
	fn: T,
	active: boolean,
	index: number,
}

--- @ignore
type ListenerList<T> = {
	items: { ListenerEntry<T> },
	depth: number,
	locked: boolean,
}

const beganListeners: ListenerList<InputCallback> = { items = {}, depth = 0, locked = false }
const endedListeners: ListenerList<InputCallback> = { items = {}, depth = 0, locked = false }
const focusLostListeners: ListenerList<FocusLostCallback> = { items = {}, depth = 0, locked = false }
const selectedListeners: ListenerList<SelectedCallback> = { items = {}, depth = 0, locked = false }
const chatFocusListeners: ListenerList<ChatFocusCallback> = { items = {}, depth = 0, locked = false }

const downKeys: { [PluginGui]: { [Enum.KeyCode]: boolean } } = {}
const rootEntries: { [Instance]: RootEntry } = {}
const focusWatchers: { [PluginGui]: FocusWatcher } = {}

const seenBegan: { [any]: boolean } = {}
const seenEnded: { [any]: boolean } = {}
local clearPending = false
const clearSlot = Flux.withOwner(nil, Flux.Clock.slot)

local uisBeganConn: any = nil
local uisEndedConn: any = nil
local uisFocusConn: any = nil
local selectedConn: any = nil
local lastSelected: GuiObject? = nil

local typingOverride: boolean? = nil
local focusedBoxOverride: TextBox? = nil
local uisOverride: any = nil
local chatFocusedOverride: boolean? = nil
local chatServiceOverride: any = nil
local collectionFactoryOverride: ((query: string, root: Instance) -> ...any)? = nil
local chatConfig: any = false
local chatWatchedSvc: any = nil
const chatConns: { any } = {}
local chatFocusConn: any = nil
local chatFocusWatchedBar: any = nil
local chatFocusedObserved = false
local chatFocusWatching = false
local lastChatFocused = false

const focusedBoxSignal: Flux.State<TextBox?> = Flux.withOwner(nil, function(): Flux.State<TextBox?>
	return Flux.signal(nil :: TextBox?)
end)
const chatFocusedSignal: Flux.State<boolean> = Flux.withOwner(nil, function(): Flux.State<boolean>
	return Flux.signal(false)
end)
const boxConns: { any } = {}

const function clearSeenInputs()
	clearPending = false
	table.clear(seenBegan)
	table.clear(seenEnded)
end

const function scheduleClearSeen()
	if clearPending then
		return
	end
	clearPending = true
	clearSlot:defer(clearSeenInputs)
end

const function markInput(seen: { [any]: boolean }, input: any): boolean
	if input ~= nil then
		if seen[input] then
			return false
		end
		seen[input] = true
		scheduleClearSeen()
	end
	return true
end

const function dispatch<T>(list: ListenerList<T>, ...: any)
	const items = list.items
	const count = #items
	if count == 0 then
		return
	end
	const prevDepth = list.depth
	list.depth = prevDepth + 1
	list.locked = true
	for i = 1, count do
		const entry = items[i]
		if entry.active then
			const ok, err = pcall(entry.fn :: any, ...)
			if not ok then
				warn(`[FluxPrimitives] Input listener failed: {err}`)
			end
		end
	end
	list.depth = prevDepth
	if prevDepth == 0 then
		list.locked = false
	end
end

const function dispatchBegan(input: InputObject, processed: boolean, source: PluginGui?)
	if #beganListeners.items == 0 or not markInput(seenBegan, input) then
		return
	end
	dispatch(beganListeners, input, processed, source)
end

const function dispatchEnded(input: InputObject, processed: boolean, source: PluginGui?)
	if #endedListeners.items == 0 or not markInput(seenEnded, input) then
		return
	end
	dispatch(endedListeners, input, processed, source)
end

const function dispatchFocusReleased(source: PluginGui?)
	if source ~= nil then
		downKeys[source] = nil
	end
	dispatch(focusLostListeners, source)
end

const function dispatchSelected(now: GuiObject?, prev: GuiObject?)
	dispatch(selectedListeners, now, prev)
end

const function dispatchChatFocus(focused: boolean)
	dispatch(chatFocusListeners, focused)
end

const function retainFocusWatcher(pluginGui: PluginGui)
	const watcher = focusWatchers[pluginGui]
	if watcher == nil then
		const created: FocusWatcher = { count = 1, conn = nil }
		focusWatchers[pluginGui] = created
		const okSig, sig = readProp(pluginGui, "WindowFocusReleased")
		if okSig and sig ~= nil then
			const okConn, conn = pcall(function(): RBXScriptConnection
				return sig:Connect(function()
					dispatchFocusReleased(pluginGui)
				end)
			end)
			if okConn then
				created.conn = conn
			end
		end
		return
	end
	watcher.count += 1
end

const function releaseFocusWatcher(pluginGui: PluginGui)
	const watcher = focusWatchers[pluginGui]
	if watcher == nil then
		return
	end
	watcher.count -= 1
	if watcher.count <= 0 then
		focusWatchers[pluginGui] = nil
		if watcher.conn ~= nil then
			watcher.conn:Disconnect()
			watcher.conn = nil
		end
		downKeys[pluginGui] = nil
	end
end

const function hasInputListeners(): boolean
	return #beganListeners.items > 0 or #endedListeners.items > 0 or #focusLostListeners.items > 0
end

const function isGuiObject(descendant: Instance): boolean
	const d: any = descendant
	if game ~= nil and typeof(descendant) == "Instance" then
		return descendant:IsA("GuiObject")
	end
	const isA = d.IsA
	if type(isA) ~= "function" then
		return false
	end
	if type(d) == "table" and getmetatable(d) == nil then
		return (isA :: (any, string) -> boolean)(d, "GuiObject") == true
	end
	const okGui, isGui = pcall(isA, d, "GuiObject")
	return okGui and isGui == true
end

const function hasActiveInputSink(d: any): boolean
	const okSink, sink = readProp(d, "InputSink")
	if okSink and sink ~= nil and sink ~= SINK_NONE then
		const okVal, val = readProp(sink, "Value")
		if not okVal or val ~= 0 then
			return true
		end
	end
	return false
end

const function shouldBindPluginDescendant(descendant: Instance, pluginGui: PluginGui): boolean
	const d: any = descendant
	if type(d) == "table" and getmetatable(d) == nil then
		const isA = d.IsA
		if type(isA) ~= "function" or not isA(d, "GuiObject") then
			return false
		end
		if d.Parent == pluginGui or isA(d, "GuiButton") or isA(d, "TextBox") or d.Active == true then
			return true
		end
		const sink = d.InputSink
		if sink ~= nil and sink ~= SINK_NONE then
			const val = if type(sink) == "table" then sink.Value else nil
			if val == nil or val ~= 0 then
				return true
			end
		end
		if isA(d, "Frame") or isA(d, "TextLabel") or isA(d, "ImageLabel") then
			return false
		end
		const cls = d.ClassName
		return type(cls) ~= "string" or cls == ""
	end
	if game ~= nil and typeof(descendant) == "Instance" then
		if not descendant:IsA("GuiObject") then
			return false
		end
		if
			descendant.Parent == pluginGui
			or descendant:IsA("GuiButton")
			or descendant:IsA("TextBox")
			or d.Active == true
		then
			return true
		end
		if SINK_NONE ~= nil and hasActiveInputSink(d) then
			return true
		end
		if descendant:IsA("Frame") or descendant:IsA("TextLabel") or descendant:IsA("ImageLabel") then
			return false
		end
		return descendant.ClassName == ""
	end
	if not isGuiObject(descendant) then
		return false
	end
	const isA = d.IsA
	const okParent, parent = readProp(d, "Parent")
	if okParent and parent == pluginGui then
		return true
	end
	const okBtn, isBtn = pcall(isA, d, "GuiButton")
	if okBtn and isBtn == true then
		return true
	end
	const okBox, isBox = pcall(isA, d, "TextBox")
	if okBox and isBox == true then
		return true
	end
	const okActive, active = readProp(d, "Active")
	if okActive and active == true then
		return true
	end
	if hasActiveInputSink(d) then
		return true
	end
	-- Passive Frame/TextLabel/ImageLabel mocks or real descendants never need their own connections when nested.
	const okFrame, isFrame = pcall(isA, d, "Frame")
	if okFrame and isFrame == true then
		return false
	end
	const okText, isText = pcall(isA, d, "TextLabel")
	if okText and isText == true then
		return false
	end
	const okImage, isImage = pcall(isA, d, "ImageLabel")
	if okImage and isImage == true then
		return false
	end
	-- Headless generic GuiObject mocks without ClassName (e.g., InputCore.spec) still bind.
	const okCls, cls = readProp(d, "ClassName")
	return not okCls or cls == nil
end

const PLUGIN_INTERACTIVE_QUERY_BASE = "GuiButton, TextBox, GuiObject[Active = true]"
const PLUGIN_INTERACTIVE_QUERY =
	"GuiButton, TextBox, GuiObject[Active = true], GuiObject[InputSink = Activate], GuiObject[InputSink = All]"

const function isInsidePluginGui(descendant: Instance, pluginGui: PluginGui): boolean
	const okFn, isDescendantOf = readProp(descendant, "IsDescendantOf")
	if okFn and type(isDescendantOf) == "function" then
		const ok, inside = pcall(isDescendantOf, descendant, pluginGui)
		return ok and inside == true
	end
	local okParent, parent = readProp(descendant, "Parent")
	while okParent and parent ~= nil do
		if parent == pluginGui then
			return true
		end
		okParent, parent = readProp(parent, "Parent")
	end
	return false
end

const function createPluginCollection(pluginGui: PluginGui): (any, boolean)
	if collectionFactoryOverride ~= nil then
		const ok, col, tracksInputSink = pcall(collectionFactoryOverride, PLUGIN_INTERACTIVE_QUERY, pluginGui)
		if ok and col ~= nil then
			return col, tracksInputSink == true
		end
		return nil, false
	end
	const collectionSvc = getService("CollectionService")
	if collectionSvc ~= nil then
		const okCreate, createFn = readProp(collectionSvc, "CreateCollection")
		if okCreate and type(createFn) == "function" then
			const okCol, col = pcall(createFn, collectionSvc, PLUGIN_INTERACTIVE_QUERY, pluginGui)
			if okCol and col ~= nil then
				return col, true
			end
			const okBase, baseCol = pcall(createFn, collectionSvc, PLUGIN_INTERACTIVE_QUERY_BASE, pluginGui)
			if okBase and baseCol ~= nil then
				return baseCol, false
			end
		end
	end
	return nil, false
end

const function watchPluginInstance(root: Instance): () -> ()
	const conns: { any } = {}
	const childBound: { [Instance]: boolean } = {}
	const childBegan: { [Instance]: any } = {}
	const childEnded: { [Instance]: any } = {}
	const childSinkConn: { [Instance]: any } = {}
	local activeGui: PluginGui? = nil
	local activeCollection: any = nil

	const function clearGui()
		for _, conn in conns do
			conn:Disconnect()
		end
		table.clear(conns)
		for child in childBound do
			const bc = childBegan[child]
			if bc ~= nil then
				bc:Disconnect()
			end
			const ec = childEnded[child]
			if ec ~= nil then
				ec:Disconnect()
			end
		end
		for _, sc in childSinkConn do
			sc:Disconnect()
		end
		table.clear(childBound)
		table.clear(childBegan)
		table.clear(childEnded)
		table.clear(childSinkConn)
		if activeCollection ~= nil then
			const col = activeCollection
			activeCollection = nil
			const okDestroy, destroyFn = readProp(col, "Destroy")
			if okDestroy and type(destroyFn) == "function" then
				pcall(destroyFn, col)
			end
		end
		if activeGui ~= nil then
			const prev = activeGui
			activeGui = nil
			releaseFocusWatcher(prev)
		end
	end

	const function makePluginHandlers(pluginGui: PluginGui): ((InputObject, any) -> (), (InputObject, any) -> ())
		const function onBegan(input: InputObject, gameProcessed: any)
			const processed = gameProcessed == true
			if isKeyOrButtonInput(input) then
				local map = downKeys[pluginGui]
				if map == nil then
					map = {}
					downKeys[pluginGui] = map
				end
				map[input.KeyCode] = true
				dispatchBegan(input, processed, pluginGui)
			elseif #beganListeners.items > 0 then
				-- Forward non-key inputs only if not already handled by UIS; keeps mouse clicks in PluginGui deduped.
				dispatchBegan(input, processed, pluginGui)
			end
		end
		const function onEnded(input: InputObject, gameProcessed: any)
			if isKeyOrButtonInput(input) then
				const map = downKeys[pluginGui]
				if map ~= nil then
					map[input.KeyCode] = nil
				end
			end
			dispatchEnded(input, gameProcessed == true, pluginGui)
		end
		return onBegan, onEnded
	end

	const function attachPluginCollection(
		pluginGui: PluginGui,
		onAdded: (Instance) -> (),
		onRemoved: (Instance) -> ()
	): (any, boolean)
		const col, tracksInputSink = createPluginCollection(pluginGui)
		if col == nil then
			return nil, false
		end
		const okDestroy, destroyFn = readProp(col, "Destroy")
		if not (okDestroy and type(destroyFn) == "function") then
			return nil, false
		end
		const okAdded, addedVal = readProp(col, "OnAdded")
		const okRemoved, removedVal = readProp(col, "OnRemoved")
		local okAddConn, addConnect: any = false, nil
		if okAdded and addedVal ~= nil then
			okAddConn, addConnect = readProp(addedVal, "Connect")
		end
		local okRemConn, remConnect: any = false, nil
		if okRemoved and removedVal ~= nil then
			okRemConn, remConnect = readProp(removedVal, "Connect")
		end
		if okAddConn and type(addConnect) == "function" and okRemConn and type(remConnect) == "function" then
			conns[#conns + 1] = (addedVal :: any):Connect(onAdded)
			conns[#conns + 1] = (removedVal :: any):Connect(onRemoved)
			return col, tracksInputSink
		elseif type(col) == "userdata" then
			const colAny: any = col
			const okBind = pcall(function()
				colAny.OnAdded = onAdded
				colAny.OnRemoved = onRemoved
			end)
			if okBind then
				return col, tracksInputSink
			end
		end
		const _okDestroy = pcall(destroyFn, col)
		return nil, false
	end

	const function sync()
		clearGui()
		const isA = (root :: any).IsA
		if type(isA) ~= "function" then
			return
		end
		const okPlugin, isPlugin = pcall(isA, root, "PluginGui")
		if okPlugin and isPlugin == true then
			const pluginGui = root :: PluginGui
			activeGui = pluginGui
			retainFocusWatcher(pluginGui)
			const onBegan, onEnded = makePluginHandlers(pluginGui)
			const function bindChild(descendant: Instance)
				childBound[descendant] = true
				const beganSig = (descendant :: any).InputBegan
				if beganSig ~= nil then
					childBegan[descendant] = beganSig:Connect(onBegan)
				end
				const endedSig = (descendant :: any).InputEnded
				if endedSig ~= nil then
					childEnded[descendant] = endedSig:Connect(onEnded)
				end
			end
			const function attachDescendant(descendant: Instance)
				if not childBound[descendant] and shouldBindPluginDescendant(descendant, pluginGui) then
					bindChild(descendant)
				end
			end
			const function detachDescendant(descendant: Instance)
				if childBound[descendant] then
					childBound[descendant] = nil
					const bc = childBegan[descendant]
					if bc ~= nil then
						childBegan[descendant] = nil
						bc:Disconnect()
					end
					const ec = childEnded[descendant]
					if ec ~= nil then
						childEnded[descendant] = nil
						ec:Disconnect()
					end
				end
			end
			const function unwatchInputSink(descendant: Instance)
				const sc = childSinkConn[descendant]
				if sc ~= nil then
					childSinkConn[descendant] = nil
					sc:Disconnect()
				end
			end
			const function watchInputSink(descendant: Instance)
				if SINK_NONE == nil or childSinkConn[descendant] ~= nil or not isGuiObject(descendant) then
					return
				end
				const d: any = descendant
				if game ~= nil and typeof(descendant) == "Instance" then
					if descendant:IsA("GuiButton") or descendant:IsA("TextBox") then
						return
					end
				else
					const dIsA = d.IsA
					if type(dIsA) == "function" then
						const okBtn, isBtn = pcall(dIsA, d, "GuiButton")
						if okBtn and isBtn == true then
							return
						end
						const okBox, isBox = pcall(dIsA, d, "TextBox")
						if okBox and isBox == true then
							return
						end
					end
				end
				const okGetSig, getSig = readProp(d, "GetPropertyChangedSignal")
				if not (okGetSig and type(getSig) == "function") then
					return
				end
				const okSig, sig = pcall(getSig, d, "InputSink")
				if not (okSig and sig ~= nil) then
					return
				end
				childSinkConn[descendant] = sig:Connect(function()
					if not isInsidePluginGui(descendant, pluginGui) then
						unwatchInputSink(descendant)
						detachDescendant(descendant)
					elseif shouldBindPluginDescendant(descendant, pluginGui) then
						attachDescendant(descendant)
					else
						detachDescendant(descendant)
					end
				end)
			end
			const function handleCollectionRemoved(descendant: Instance)
				if not isInsidePluginGui(descendant, pluginGui) then
					unwatchInputSink(descendant)
					detachDescendant(descendant)
				elseif not shouldBindPluginDescendant(descendant, pluginGui) then
					detachDescendant(descendant)
				end
			end
			const col, tracksInputSink = attachPluginCollection(pluginGui, attachDescendant, handleCollectionRemoved)
			activeCollection = col
			const getDesc: any = (pluginGui :: any).GetDescendants
			const getChildren: any = (pluginGui :: any).GetChildren
			const descendants: { Instance } = if type(getDesc) == "function"
				then (getDesc :: (any) -> { Instance })(pluginGui)
				elseif type(getChildren) == "function" then (getChildren :: (any) -> { Instance })(pluginGui)
				else {}
			for i = 1, #descendants do
				const descendant = descendants[i]
				attachDescendant(descendant)
				if not tracksInputSink then
					watchInputSink(descendant)
				end
			end
			const function attachDirectChild(child: Instance)
				if not childBound[child] and isGuiObject(child) then
					bindChild(child)
				end
				if not tracksInputSink then
					watchInputSink(child)
				end
			end
			const function attachInputSinkDescendant(descendant: Instance)
				if not childBound[descendant] and isGuiObject(descendant) and hasActiveInputSink(descendant) then
					bindChild(descendant)
				end
				watchInputSink(descendant)
			end
			const function attachFallbackDescendant(descendant: Instance)
				attachDescendant(descendant)
				watchInputSink(descendant)
			end
			const function removeDescendant(descendant: Instance)
				unwatchInputSink(descendant)
				detachDescendant(descendant)
			end
			const hasDescendantAdded = (pluginGui :: any).DescendantAdded ~= nil
			const hasDescendantRemoving = (pluginGui :: any).DescendantRemoving ~= nil
			const hasChildAdded = (pluginGui :: any).ChildAdded ~= nil
			const hasChildRemoved = (pluginGui :: any).ChildRemoved ~= nil
			if hasDescendantAdded and not (activeCollection ~= nil and tracksInputSink) then
				conns[#conns + 1] = pluginGui.DescendantAdded:Connect(
					if activeCollection ~= nil then attachInputSinkDescendant else attachFallbackDescendant
				)
			end
			if hasDescendantRemoving then
				conns[#conns + 1] = pluginGui.DescendantRemoving:Connect(removeDescendant)
			end
			if hasChildAdded and (activeCollection ~= nil or not hasDescendantAdded) then
				conns[#conns + 1] = pluginGui.ChildAdded:Connect(attachDirectChild)
			end
			if hasChildRemoved then
				if activeCollection ~= nil or hasDescendantRemoving then
					conns[#conns + 1] = pluginGui.ChildRemoved:Connect(function(child: Instance)
						const inside = isInsidePluginGui(child, pluginGui)
						if not inside then
							unwatchInputSink(child)
						end
						if childBound[child] and (not inside or not shouldBindPluginDescendant(child, pluginGui)) then
							detachDescendant(child)
						end
					end)
				else
					conns[#conns + 1] = pluginGui.ChildRemoved:Connect(removeDescendant)
				end
			end
		else
			const okGui, isGui = pcall(isA, root, "GuiObject")
			if okGui and isGui == true then
				const findAncestor: any = (root :: any).FindFirstAncestorWhichIsA
				if type(findAncestor) == "function" then
					const okAnc, pluginGui = pcall(findAncestor :: (any, string) -> any, root, "PluginGui")
					if okAnc and pluginGui ~= nil then
						activeGui = pluginGui
						retainFocusWatcher(pluginGui)
						const onBegan, onEnded = makePluginHandlers(pluginGui)
						const beganSig = (root :: any).InputBegan
						if beganSig ~= nil then
							conns[#conns + 1] = beganSig:Connect(onBegan)
						end
						const endedSig = (root :: any).InputEnded
						if endedSig ~= nil then
							conns[#conns + 1] = endedSig:Connect(onEnded)
						end
					end
				end
			end
		end
	end

	sync()
	const ancestrySig = (root :: any).AncestryChanged
	local ancestryConn = if ancestrySig ~= nil then ancestrySig:Connect(sync) else nil
	return function()
		if ancestryConn ~= nil then
			ancestryConn:Disconnect()
			ancestryConn = nil
		end
		clearGui()
	end
end

const function getUIS(): any
	return if uisOverride ~= nil then uisOverride else getService("UserInputService")
end

const function syncListeners()
	const active = hasInputListeners()
	if active then
		const uis = getUIS()
		if uis ~= nil then
			if #beganListeners.items > 0 and uisBeganConn == nil then
				const sig = uis.InputBegan
				if sig ~= nil then
					uisBeganConn = sig:Connect(function(input: InputObject, processed: boolean)
						dispatchBegan(input, processed, nil)
					end)
				end
			elseif #beganListeners.items == 0 and uisBeganConn ~= nil then
				uisBeganConn:Disconnect()
				uisBeganConn = nil
			end
			if #endedListeners.items > 0 and uisEndedConn == nil then
				const sig = uis.InputEnded
				if sig ~= nil then
					uisEndedConn = sig:Connect(function(input: InputObject, processed: boolean)
						dispatchEnded(input, processed, nil)
					end)
				end
			elseif #endedListeners.items == 0 and uisEndedConn ~= nil then
				uisEndedConn:Disconnect()
				uisEndedConn = nil
			end
			if #focusLostListeners.items > 0 and uisFocusConn == nil then
				const sig = uis.WindowFocusReleased
				if sig ~= nil then
					uisFocusConn = sig:Connect(function()
						dispatchFocusReleased(nil)
					end)
				end
			elseif #focusLostListeners.items == 0 and uisFocusConn ~= nil then
				uisFocusConn:Disconnect()
				uisFocusConn = nil
			end
		end
	else
		if uisBeganConn ~= nil then
			uisBeganConn:Disconnect()
			uisBeganConn = nil
		end
		if uisEndedConn ~= nil then
			uisEndedConn:Disconnect()
			uisEndedConn = nil
		end
		if uisFocusConn ~= nil then
			uisFocusConn:Disconnect()
			uisFocusConn = nil
		end
	end
end

const function dropRoot(root: Instance)
	const entry = rootEntries[root]
	if entry == nil then
		return
	end
	rootEntries[root] = nil
	if entry.destroying ~= nil then
		entry.destroying:Disconnect()
		entry.destroying = nil
	end
	if entry.stop ~= nil then
		entry.stop()
		entry.stop = nil
	end
	const isA: any = (root :: any).IsA
	if type(isA) == "function" and (isA :: (any, string) -> boolean)(root, "PluginGui") then
		downKeys[root :: PluginGui] = nil
	end
end

const function subscribe<T>(list: ListenerList<T>, callback: T, onSync: () -> ()): () -> ()
	if list.locked then
		list.items = table.clone(list.items)
		list.locked = false
	end
	const items = list.items
	const idx = #items + 1
	const entry: ListenerEntry<T> = { fn = callback, active = true, index = idx }
	items[idx] = entry
	onSync()
	const function unsubscribe()
		if not entry.active then
			return
		end
		entry.active = false
		if list.locked then
			list.items = table.clone(list.items)
			list.locked = false
		end
		const cur = list.items
		const removeIdx = entry.index
		const last = #cur
		if removeIdx > 0 and removeIdx <= last and cur[removeIdx] == entry then
			if removeIdx ~= last then
				const tail = cur[last]
				cur[removeIdx] = tail
				tail.index = removeIdx
			end
			cur[last] = nil
		end
		entry.index = 0
		onSync()
	end
	if Flux.getOwner() ~= nil then
		Flux.cleanup(unsubscribe)
	end
	return unsubscribe
end

const function syncSelected()
	if #selectedListeners.items > 0 then
		if selectedConn == nil then
			const guiService = getService("GuiService")
			if guiService ~= nil then
				lastSelected = guiService.SelectedObject
				selectedConn = guiService:GetPropertyChangedSignal("SelectedObject"):Connect(function()
					const now = guiService.SelectedObject
					const prev = lastSelected
					if now ~= prev then
						lastSelected = now
						dispatchSelected(now, prev)
					end
				end)
			end
		end
	elseif selectedConn ~= nil then
		selectedConn:Disconnect()
		selectedConn = nil
		lastSelected = nil
	end
end

const function disconnectBoxConns()
	for _, conn in boxConns do
		conn:Disconnect()
	end
	table.clear(boxConns)
end

const function disconnectChatFocusBar()
	if chatFocusConn ~= nil then
		chatFocusConn:Disconnect()
		chatFocusConn = nil
	end
	chatFocusWatchedBar = nil
end

const function disconnectChatConns()
	disconnectChatFocusBar()
	for _, conn in chatConns do
		conn:Disconnect()
	end
	table.clear(chatConns)
	chatWatchedSvc = nil
end

const function seedChatFocusedState(focused: boolean)
	lastChatFocused = focused
	chatFocusedSignal:set(focused)
end

const function setChatFocusedState(focused: boolean)
	chatFocusedSignal:set(focused)
	if focused ~= lastChatFocused then
		lastChatFocused = focused
		dispatchChatFocus(focused)
	end
end

const function readChatBarFocused(bar: any): boolean
	if bar == nil or bar == false then
		return false
	end
	const ok, focused = readProp(bar, "IsFocused")
	return ok and focused == true
end

const function wantsChatFocusWatch(): boolean
	return chatFocusedObserved or #chatFocusListeners.items > 0
end

local syncChatFocusState: (dispatchSwap: boolean) -> ()

const function syncChatFocus()
	syncChatFocusState(false)
end

const function ensureChatConfig(): any
	if game == nil and chatServiceOverride == nil then
		return nil
	end
	if
		chatConfig == false
		or chatConfig == nil
		or (typeof(chatConfig) == "Instance" and (chatConfig :: Instance).Parent == nil)
	then
		const svc = if chatServiceOverride ~= nil then chatServiceOverride else getService("TextChatService")
		if svc ~= nil then
			chatConfig = svc:FindFirstChildOfClass("ChatInputBarConfiguration")
			if chatWatchedSvc ~= svc then
				disconnectChatConns()
				chatWatchedSvc = svc
				const addedSig = (svc :: any).ChildAdded
				if addedSig ~= nil then
					chatConns[#chatConns + 1] = addedSig:Connect(function(child: Instance)
						if child:IsA("ChatInputBarConfiguration") then
							chatConfig = child
							syncChatFocusState(true)
						end
					end)
				end
				const removedSig = (svc :: any).ChildRemoved
				if removedSig ~= nil then
					chatConns[#chatConns + 1] = removedSig:Connect(function(child: Instance)
						if child == chatConfig then
							chatConfig = svc:FindFirstChildOfClass("ChatInputBarConfiguration")
							syncChatFocusState(true)
						end
					end)
				end
			end
		else
			chatConfig = false
		end
	end
	return if chatConfig == false then nil else chatConfig
end

syncChatFocusState = function(dispatchSwap: boolean)
	if chatFocusedOverride ~= nil then
		disconnectChatFocusBar()
		chatFocusWatching = wantsChatFocusWatch()
		seedChatFocusedState(chatFocusedOverride)
		return
	end
	if not wantsChatFocusWatch() then
		disconnectChatFocusBar()
		disconnectChatConns()
		chatConfig = false
		chatFocusWatching = false
		seedChatFocusedState(false)
		return
	end
	const wasWatching = chatFocusWatching
	const prevBar = chatFocusWatchedBar
	chatFocusWatching = true
	const bar = ensureChatConfig()
	if bar ~= chatFocusWatchedBar then
		disconnectChatFocusBar()
		chatFocusWatchedBar = bar
		if bar ~= nil then
			const getSig = (bar :: any).GetPropertyChangedSignal
			if type(getSig) == "function" then
				const okSig, sig = pcall(getSig, bar, "IsFocused")
				if okSig and sig ~= nil then
					chatFocusConn = sig:Connect(function()
						if chatFocusedOverride == nil then
							setChatFocusedState(readChatBarFocused(bar))
						end
					end)
				end
			end
		end
	end
	const current = readChatBarFocused(bar)
	if wasWatching and dispatchSwap then
		setChatFocusedState(current)
	elseif not wasWatching or bar ~= prevBar then
		seedChatFocusedState(current)
	end
end

const function readFocusedTextBox(): TextBox?
	if focusedBoxOverride ~= nil then
		return focusedBoxOverride
	end
	const uis = getUIS()
	if uis ~= nil then
		const ok, focused = pcall(uis.GetFocusedTextBox, uis)
		if ok then
			return focused
		end
	end
	return nil
end

focusedBoxSignal:onObserved(function()
	focusedBoxSignal:set(readFocusedTextBox())
	const uis = getUIS()
	if uis ~= nil then
		const focusedConn: any = uis.TextBoxFocused:Connect(function(box: TextBox)
			if focusedBoxOverride == nil then
				focusedBoxSignal:set(box)
			end
		end)
		table.insert(boxConns, focusedConn)
		const releasedConn: any = uis.TextBoxFocusReleased:Connect(function()
			if focusedBoxOverride == nil then
				focusedBoxSignal:set(nil)
			end
		end)
		table.insert(boxConns, releasedConn)
	end
end)

focusedBoxSignal:onUnobserved(function()
	disconnectBoxConns()
	if focusedBoxOverride == nil then
		focusedBoxSignal:set(nil)
	end
end)

chatFocusedSignal:onObserved(function()
	chatFocusedObserved = true
	syncChatFocus()
end)

chatFocusedSignal:onUnobserved(function()
	chatFocusedObserved = false
	syncChatFocus()
end)

const function isChatInputFocused(): boolean
	if chatFocusedOverride ~= nil then
		return chatFocusedOverride
	end
	if game == nil and chatServiceOverride == nil then
		return false
	end
	return readChatBarFocused(ensureChatConfig())
end

const Input = {}

--[[
Read-only reactive node holding the currently focused `TextBox`, or `nil` when none is focused.

[Open Documentation](https://flux.kohl.gg/api/Input#focusedtextbox)
]]
Input.focusedTextBox = focusedBoxSignal :: Flux.Node<TextBox?>

--[[
Returns the currently focused `TextBox` synchronously, or `nil` when none is focused.

[Open Documentation](https://flux.kohl.gg/api/Input#focusedtextboxnow)
]]
function Input.focusedTextBoxNow(): TextBox?
	return readFocusedTextBox()
end

const function isEditableTextBox(box: TextBox?): boolean
	if box == nil then
		return false
	end
	const ok, editable = pcall(function()
		return (box :: any).TextEditable
	end)
	return not ok or editable ~= false
end

const typingOverrideSignal = Flux.withOwner(nil, function(): Flux.State<boolean?>
	return Flux.signal(nil :: boolean?)
end)

--[[
Read-only reactive node that is `true` while Roblox's `TextChatService` chat input bar has keyboard focus.

[Open Documentation](https://flux.kohl.gg/api/Input#chatfocused)
]]
Input.chatFocused = chatFocusedSignal :: Flux.Node<boolean>

--[[
Returns `true` synchronously while Roblox's `TextChatService` chat input bar has keyboard focus.

[Open Documentation](https://flux.kohl.gg/api/Input#chatfocusednow)
]]
function Input.chatFocusedNow(): boolean
	return isChatInputFocused()
end

--[[
Read-only reactive node that is `true` while an editable `TextBox` (`TextEditable ~= false`) or `TextChatService` chat
input bar has keyboard focus.

[Open Documentation](https://flux.kohl.gg/api/Input#typing)
]]
Input.typing = Flux.withOwner(nil, function(): Flux.Node<boolean>
	return Flux.computed(function(): boolean
		const override = typingOverrideSignal:get()
		if override ~= nil then
			return override
		end
		if isEditableTextBox(Input.focusedTextBox:get()) then
			return true
		end
		return Input.chatFocused:get()
	end)
end) :: Flux.Node<boolean>

--[[
Watches a `PluginGui` (or a `GuiObject` inside one) so `Input` receives its pointer/keyboard events and tracks held
keys per `PluginGui` until the returned unwatch function runs or the owning scope disposes.

[Open Documentation](https://flux.kohl.gg/api/Input#watchplugingui)
]]
function Input.watchPluginGui(root: Instance): () -> ()
	if root == nil then
		return noop
	end
	const entry = rootEntries[root]
	if entry == nil then
		const created: RootEntry = { count = 1, stop = nil, destroying = nil }
		const destroySig = (root :: any).Destroying
		if destroySig ~= nil then
			const function onDestroy()
				dropRoot(root)
			end
			const onceFn: any = destroySig.Once
			created.destroying = if type(onceFn) == "function"
				then (onceFn :: (any, () -> ()) -> any)(destroySig, onDestroy)
				else destroySig:Connect(onDestroy)
		end
		rootEntries[root] = created
		created.stop = watchPluginInstance(root)
	else
		entry.count += 1
	end
	local active = true
	const function unwatch()
		if not active then
			return
		end
		active = false
		const current = rootEntries[root]
		if current == nil then
			return
		end
		current.count -= 1
		if current.count <= 0 then
			dropRoot(root)
		end
	end
	if Flux.getOwner() ~= nil then
		Flux.cleanup(unwatch)
	end
	return unwatch
end

--[[
Subscribes `callback` to deduplicated `InputBegan` events from `UserInputService` and watched `PluginGui`s, returning an
unsubscribe function (automatically cleaned up with the caller's scope if present).

[Open Documentation](https://flux.kohl.gg/api/Input#oninputbegan)
]]
function Input.onInputBegan(callback: InputCallback): () -> ()
	return subscribe(beganListeners, callback, syncListeners)
end

--[[
Subscribes `callback` to deduplicated `InputEnded` events from `UserInputService` and watched `PluginGui`s, returning an
unsubscribe function (automatically cleaned up with the caller's scope if present).

[Open Documentation](https://flux.kohl.gg/api/Input#oninputended)
]]
function Input.onInputEnded(callback: InputCallback): () -> ()
	return subscribe(endedListeners, callback, syncListeners)
end

--[[
Subscribes `callback` to `WindowFocusReleased` from `UserInputService` (`source = nil`) and watched `PluginGui`s,
returning an unsubscribe function (automatically cleaned up with the caller's scope if present).

[Open Documentation](https://flux.kohl.gg/api/Input#onwindowfocusreleased)
]]
function Input.onWindowFocusReleased(callback: FocusLostCallback): () -> ()
	return subscribe(focusLostListeners, callback, syncListeners)
end

--[[
Subscribes `callback` to `GuiService.SelectedObject` changes, passing `(selected, previous)` and returning an
unsubscribe function (automatically cleaned up with the caller's scope if present).

[Open Documentation](https://flux.kohl.gg/api/Input#onselectedchanged)
]]
function Input.onSelectedChanged(callback: SelectedCallback): () -> ()
	return subscribe(selectedListeners, callback, syncSelected)
end

--[[
Subscribes `callback` to `TextChatService` chat input focus changes, passing `focused` and returning an unsubscribe
function (automatically cleaned up with the caller's scope if present).

[Open Documentation](https://flux.kohl.gg/api/Input#onchatfocuschanged)
]]
function Input.onChatFocusChanged(callback: ChatFocusCallback): () -> ()
	return subscribe(chatFocusListeners, callback, syncChatFocus)
end

--[[
Returns `true` if `keyCode` is currently held in `pluginGui` (or in `UserInputService` when `pluginGui` is `nil`).

[Open Documentation](https://flux.kohl.gg/api/Input#iskeydown)
]]
function Input.isKeyDown(keyCode: Enum.KeyCode, pluginGui: PluginGui?): boolean
	if pluginGui ~= nil then
		const map = downKeys[pluginGui]
		return map ~= nil and map[keyCode] == true
	end
	const uis = getUIS()
	if uis == nil then
		return false
	end
	const ok, down = pcall(uis.IsKeyDown, uis, keyCode)
	return ok and down == true
end

--[[
Returns `true` while an editable `TextBox` (`TextEditable ~= false`) or `TextChatService` chat input bar has keyboard
focus.

[Open Documentation](https://flux.kohl.gg/api/Input#istyping)
]]
function Input.isTyping(): boolean
	if typingOverride ~= nil then
		return typingOverride
	end
	if isEditableTextBox(readFocusedTextBox()) then
		return true
	end
	return isChatInputFocused()
end

const function deactivateListeners<T>(list: ListenerList<T>)
	for _, entry in list.items do
		entry.active = false
		entry.index = 0
	end
	table.clear(list.items)
	list.depth = 0
	list.locked = false
end

const function reset()
	clearSlot:cancel()
	clearPending = false
	table.clear(seenBegan)
	table.clear(seenEnded)
	deactivateListeners(beganListeners)
	deactivateListeners(endedListeners)
	deactivateListeners(focusLostListeners)
	deactivateListeners(selectedListeners)
	deactivateListeners(chatFocusListeners)
	const roots = {}
	for root in rootEntries do
		table.insert(roots, root)
	end
	for _, root in roots do
		dropRoot(root)
	end
	for _, watcher in focusWatchers do
		if watcher.conn ~= nil then
			watcher.conn:Disconnect()
		end
	end
	table.clear(focusWatchers)
	table.clear(downKeys)
	syncListeners()
	syncSelected()
	lastSelected = nil
	disconnectBoxConns()
	disconnectChatConns()
	typingOverride = nil
	focusedBoxOverride = nil
	uisOverride = nil
	chatFocusedOverride = nil
	chatServiceOverride = nil
	collectionFactoryOverride = nil
	chatConfig = false
	chatFocusWatching = false
	lastChatFocused = false
	focusedBoxSignal:set(nil)
	chatFocusedSignal:set(false)
	typingOverrideSignal:set(nil)
end

Testing.register("Input", {
	reset = reset,
	dispatchBegan = function(input: InputObject, processed: boolean?, source: PluginGui?)
		if source ~= nil and isKeyOrButtonInput(input) then
			local map = downKeys[source]
			if map == nil then
				map = {}
				downKeys[source] = map
			end
			map[input.KeyCode] = true
		end
		dispatchBegan(input, processed == true, source)
	end,
	dispatchFocusReleased = dispatchFocusReleased,
	setTyping = function(value: boolean?)
		typingOverride = value
		typingOverrideSignal:set(value)
	end,
	setFocusedTextBox = function(box: TextBox?)
		focusedBoxOverride = box
		focusedBoxSignal:set(box)
	end,
	setUserInputService = function(svc: any)
		disconnectBoxConns()
		uisOverride = svc
		if focusedBoxOverride == nil then
			focusedBoxSignal:set(nil)
		end
	end,
	setChatFocused = function(focused: boolean?)
		chatFocusedOverride = focused
		if focused ~= nil then
			disconnectChatFocusBar()
			setChatFocusedState(focused)
		else
			syncChatFocusState(true)
		end
	end,
	setTextChatService = function(svc: any)
		disconnectChatConns()
		chatConfig = false
		chatServiceOverride = svc
		syncChatFocus()
	end,
	setCollectionFactory = function(factory: ((query: string, root: Instance) -> ...any)?)
		collectionFactoryOverride = factory
	end,
	setSelected = function(nextSelected: GuiObject?, prevSelected: GuiObject?)
		const prev = if prevSelected ~= nil then prevSelected else lastSelected
		lastSelected = nextSelected
		dispatchSelected(nextSelected, prev)
	end,
})

return table.freeze(Input)
