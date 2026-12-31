--!strict
--!optimize 2
--[[
	Shared internal helpers for FluxPrimitives (excluded from the public barrel and LuauDocs).
	All exports omit leading underscores to comply with `layer_audit.py`.
]]

const Flux = require("./Flux")

const Enum = Flux.Compat.Enum
const Internal = {}

const HAS_USER_INPUT_TYPE = Enum ~= nil and Enum.UserInputType ~= nil
const GAMEPAD_TYPES: { [any]: boolean } = {}

const function getProp(obj: any, prop: string): any
	return obj[prop]
end

const function setProp(obj: any, prop: string, value: any)
	obj[prop] = value
end

const function callDestroy(obj: any)
	obj:Destroy()
end

function Internal.readProp(obj: any, prop: string): (boolean, any)
	return pcall(getProp, obj, prop)
end

function Internal.getService(name: string): any
	if game == nil then
		return nil
	end
	const ok, svc = pcall(game.GetService, game, name)
	return if ok then svc else nil
end

function Internal.tryWriteProp(obj: any, prop: string, value: any): boolean
	const ok = pcall(setProp, obj, prop, value)
	return ok
end

Internal.HAS_INPUT_SINK = Enum ~= nil and (Enum :: any).InputSink ~= nil

function Internal.hasActiveInputSink(gui: any): boolean
	if not Internal.HAS_INPUT_SINK then
		return false
	end
	const ok, sink = Internal.readProp(gui, "InputSink")
	return ok and sink ~= nil and sink.Value ~= 0
end

function Internal.safeDestroy(obj: any): boolean
	if obj == nil then
		return false
	end
	const ok = pcall(callDestroy, obj)
	return ok
end

function Internal.disconnectList(list: { any })
	for _, conn in list do
		conn:Disconnect()
	end
	table.clear(list)
end

function Internal.tryConnectProp(instance: any, property: string, fn: () -> (), list: { any }?)
	if instance == nil then
		return
	end
	const getter = instance.GetPropertyChangedSignal
	if type(getter) ~= "function" then
		return
	end
	const ok, sig = pcall(getter, instance, property)
	if ok and sig ~= nil then
		const conn = sig:Connect(fn)
		if list ~= nil then
			table.insert(list, conn)
		end
	end
end

Internal.PRESS_TYPES = (
	if HAS_USER_INPUT_TYPE
		then {
			[Enum.UserInputType.MouseButton1] = true,
			[Enum.UserInputType.MouseButton2] = true,
			[Enum.UserInputType.MouseButton3] = true,
			[Enum.UserInputType.Touch] = true,
		}
		else {}
) :: { [any]: boolean }

if HAS_USER_INPUT_TYPE then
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
		const ok, item = Internal.readProp(userInputType, `Gamepad{i}`)
		if ok and item ~= nil then
			GAMEPAD_TYPES[item] = true
		end
	end
end

function Internal.isGamepadKind(kind: any): boolean
	if kind == nil then
		return false
	end
	const known = GAMEPAD_TYPES[kind]
	if known ~= nil then
		return known
	end
	if type(kind) ~= "userdata" and type(kind) ~= "table" then
		return false
	end
	const name = kind.Name
	return type(name) == "string" and string.sub(name, 1, 7) == "Gamepad"
end

function Internal.isGamepadInput(input: any): boolean
	return input ~= nil and Internal.isGamepadKind(input.UserInputType)
end

function Internal.provideWithArgs<T, R..., A...>(ctx: Flux.Context<T>, value: T, fn: (A...) -> R..., ...: A...): R...
	if select("#", ...) == 0 then
		return ctx:provide(value, fn :: () -> R...)
	end
	const args = (table.pack :: (...any) -> { n: number, [number]: any })(...)
	return ctx:provide(value, function(): R...
		return (fn :: any)(table.unpack(args, 1, args.n))
	end)
end

const COLLECTOR_CLASSES: { [string]: boolean } = {
	ScreenGui = true,
	SurfaceGui = true,
	BillboardGui = true,
	DockWidgetPluginGui = true,
	QWidgetPluginGui = true,
}

const function isScaleInstance(child: any): boolean
	const okClass, cls = Internal.readProp(child, "ClassName")
	if okClass and cls == "UIScale" then
		return true
	end
	const okIsA, isAFn = Internal.readProp(child, "IsA")
	if okIsA and type(isAFn) == "function" then
		const okMatch, matched = pcall(isAFn, child, "UIScale")
		return okMatch and matched == true
	end
	return false
end

const function isCollectorInstance(current: any): boolean
	const okClass, cls = Internal.readProp(current, "ClassName")
	if okClass and type(cls) == "string" and COLLECTOR_CLASSES[cls] then
		return true
	end
	const okIsA, isAFn = Internal.readProp(current, "IsA")
	if okIsA and type(isAFn) == "function" then
		const okLC, isLC = pcall(isAFn, current, "LayerCollector")
		if okLC and isLC == true then
			return true
		end
		const okPG, isPG = pcall(isAFn, current, "PluginGui")
		if okPG and isPG == true then
			return true
		end
	end
	return false
end

function Internal.scaleOf(object: Instance): number
	if object == nil then
		return 1
	end
	local scale = 1
	local current: any = object
	while current ~= nil do
		const isCollector = isCollectorInstance(current)
		const okGetChildren, getChildren = Internal.readProp(current, "GetChildren")
		if okGetChildren and type(getChildren) == "function" then
			const okChildren, children = pcall(getChildren, current)
			if okChildren and type(children) == "table" then
				for _, child in children :: { any } do
					if isScaleInstance(child) then
						const okScale, s = Internal.readProp(child, "Scale")
						if okScale and type(s) == "number" then
							scale *= s
						end
					end
				end
			end
		else
			const okFind, findChild = Internal.readProp(current, "FindFirstChildWhichIsA")
			if okFind and type(findChild) == "function" then
				const okFirst, first = pcall(findChild, current, "UIScale")
				if okFirst and first ~= nil then
					const okScale, s = Internal.readProp(first, "Scale")
					if okScale and type(s) == "number" then
						scale *= s
					end
				end
			end
		end
		if isCollector then
			break
		end
		const okParent, parent = Internal.readProp(current, "Parent")
		current = if okParent then parent else nil
	end
	return scale
end

type ScaleHub = {
	count: number,
	listeners: { [() -> ()]: true },
	conns: { RBXScriptConnection },
	scaleConns: { [Instance]: RBXScriptConnection },
	destroyingConn: RBXScriptConnection?,
}

const scaleHubs: { [Instance]: ScaleHub } = {}

const function releaseScaleHub(ancestor: Instance, listener: () -> ())
	const hub = scaleHubs[ancestor]
	if hub == nil or not hub.listeners[listener] then
		return
	end
	hub.listeners[listener] = nil
	hub.count -= 1
	if hub.count <= 0 then
		scaleHubs[ancestor] = nil
		Internal.disconnectList(hub.conns)
		for child, conn in hub.scaleConns do
			conn:Disconnect()
			hub.scaleConns[child] = nil
		end
		if hub.destroyingConn ~= nil then
			hub.destroyingConn:Disconnect()
			hub.destroyingConn = nil
		end
	end
end

const function retainScaleHub(ancestor: Instance, listener: () -> ())
	const hub = scaleHubs[ancestor]
	if hub ~= nil then
		if not hub.listeners[listener] then
			hub.listeners[listener] = true
			hub.count += 1
		end
		return
	end
	const created: ScaleHub = {
		count = 1,
		listeners = { [listener] = true },
		conns = {},
		scaleConns = {},
		destroyingConn = nil,
	}
	scaleHubs[ancestor] = created

	const function fireAll()
		if scaleHubs[ancestor] ~= created then
			return
		end
		for fn in table.clone(created.listeners) do
			if created.listeners[fn] then
				fn()
			end
		end
	end

	const function watchChildScale(child: Instance)
		if created.scaleConns[child] ~= nil then
			return
		end
		const isA = (child :: any).IsA
		if type(isA) == "function" and child:IsA("UIScale") then
			const getSig = (child :: any).GetPropertyChangedSignal
			if type(getSig) == "function" then
				const ok, sig = pcall(getSig, child, "Scale")
				if ok and sig ~= nil then
					created.scaleConns[child] = sig:Connect(fireAll)
				end
			end
		end
	end

	const raw: any = ancestor
	if raw.ChildAdded ~= nil then
		table.insert(
			created.conns,
			ancestor.ChildAdded:Connect(function(child: Instance)
				const isA = (child :: any).IsA
				if type(isA) == "function" and child:IsA("UIScale") then
					watchChildScale(child)
					fireAll()
				end
			end)
		)
	end
	if raw.ChildRemoved ~= nil then
		table.insert(
			created.conns,
			ancestor.ChildRemoved:Connect(function(child: Instance)
				const existing = created.scaleConns[child]
				if existing ~= nil then
					created.scaleConns[child] = nil
					existing:Disconnect()
					fireAll()
				else
					const isA = (child :: any).IsA
					if type(isA) == "function" and child:IsA("UIScale") then
						fireAll()
					end
				end
			end)
		)
	end
	const findChild = raw.FindFirstChildWhichIsA
	const hasUiScale = if type(findChild) == "function"
		then (findChild :: (any, string) -> any)(ancestor, "UIScale") ~= nil
		else true
	if hasUiScale and type(raw.GetChildren) == "function" then
		for _, child in ancestor:GetChildren() do
			watchChildScale(child)
		end
	end
	if raw.Destroying ~= nil then
		const onceFn = raw.Destroying.Once
		const onDestroy = function()
			if scaleHubs[ancestor] == created then
				scaleHubs[ancestor] = nil
			end
			created.count = 0
			table.clear(created.listeners)
			Internal.disconnectList(created.conns)
			for child, conn in created.scaleConns do
				conn:Disconnect()
				created.scaleConns[child] = nil
			end
			created.destroyingConn = nil
		end
		created.destroyingConn = if type(onceFn) == "function"
			then (onceFn :: (any, () -> ()) -> any)(raw.Destroying, onDestroy)
			else raw.Destroying:Connect(onDestroy)
	end
end

function Internal.watchScale(object: Instance, onScaleChange: () -> ()): () -> ()
	const heldAncestors: { Instance } = {}
	local stopped = false
	const function listener()
		if not stopped then
			onScaleChange()
		end
	end
	const function clearHeld()
		for i = #heldAncestors, 1, -1 do
			releaseScaleHub(heldAncestors[i], listener)
			heldAncestors[i] = nil
		end
	end
	const function rewatch()
		clearHeld()
		if stopped then
			return
		end
		local current: Instance? = object
		while current ~= nil do
			const ancestor: Instance = current
			const raw: any = ancestor
			const isA = raw.IsA
			if type(isA) ~= "function" then
				break
			end
			table.insert(heldAncestors, ancestor)
			retainScaleHub(ancestor, listener)
			if (isA :: (any, string) -> boolean)(ancestor, "LayerCollector") then
				break
			end
			current = raw.Parent
		end
	end
	rewatch()
	local ancestryConn: RBXScriptConnection? = nil
	const ancestrySig = (object :: any).AncestryChanged
	if ancestrySig ~= nil then
		ancestryConn = (
			ancestrySig:Connect(function()
				if not stopped then
					rewatch()
					onScaleChange()
				end
			end) :: any
		) :: RBXScriptConnection
	end
	return function()
		if stopped then
			return
		end
		stopped = true
		if ancestryConn ~= nil then
			ancestryConn:Disconnect()
			ancestryConn = nil
		end
		clearHeld()
	end
end

const pointerBlockCounts: { [GuiObject]: number } = setmetatable({}, { __mode = "k" }) :: any

const function noop() end

function Internal.blockPointer(gui: GuiObject): () -> ()
	if gui == nil then
		return noop
	end
	const existing = pointerBlockCounts[gui]
	if existing ~= nil then
		pointerBlockCounts[gui] = existing + 1
	else
		const ok, prev = Internal.readProp(gui, "Active")
		if not ok or prev == true then
			return noop
		end
		if not Internal.tryWriteProp(gui, "Active", true) then
			return noop
		end
		pointerBlockCounts[gui] = 1
	end
	local released = false
	return function()
		if released then
			return
		end
		released = true
		const count = pointerBlockCounts[gui]
		if count == nil then
			return
		end
		if count <= 1 then
			pointerBlockCounts[gui] = nil
			const ok, cur = Internal.readProp(gui, "Active")
			if ok and cur == true then
				Internal.tryWriteProp(gui, "Active", false)
			end
		else
			pointerBlockCounts[gui] = count - 1
		end
	end
end

function Internal.watchClipAncestors(
	object: GuiObject,
	root: Instance?,
	list: { RBXScriptConnection },
	update: () -> (),
	onClipToggle: () -> (),
	includeVisibility: boolean
)
	const tryProp = Internal.tryConnectProp
	local current: Instance? = (object :: any).Parent
	while current ~= nil do
		const isA = (current :: any).IsA
		if type(isA) ~= "function" then
			break
		end
		if current:IsA("LayerCollector") then
			if root == nil or current == root then
				if includeVisibility then
					tryProp(current, "Enabled", update, list)
				end
				tryProp(current, "AbsolutePosition", update, list)
				tryProp(current, "AbsoluteSize", update, list)
			end
			break
		end
		if current:IsA("GuiObject") then
			const gui = current :: GuiObject
			if includeVisibility then
				tryProp(gui, "Visible", update, list)
			end
			tryProp(gui, "ClipsDescendants", onClipToggle, list)
			tryProp(gui, "Rotation", onClipToggle, list)
			if gui:IsA("ScrollingFrame") then
				tryProp(gui, "AbsolutePosition", update, list)
				tryProp(gui, "AbsoluteWindowSize", update, list)
				if includeVisibility then
					tryProp(gui, "CanvasPosition", update, list)
				end
			elseif gui.ClipsDescendants or gui:IsA("CanvasGroup") then
				tryProp(gui, "AbsolutePosition", update, list)
				tryProp(gui, "AbsoluteSize", update, list)
			end
		end
		if current == root then
			break
		end
		current = current.Parent
	end
end

return table.freeze(Internal)
