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

function Internal.watchScale(object: Instance, onScaleChange: () -> ()): () -> ()
	const scaleConns: { RBXScriptConnection } = {}
	local stopped = false
	const function clearScaleConns()
		Internal.disconnectList(scaleConns)
	end
	local rewatch: () -> ()
	const function onChild(child: Instance)
		if not stopped and child:IsA("UIScale") then
			rewatch()
			onScaleChange()
		end
	end
	rewatch = function()
		clearScaleConns()
		if stopped then
			return
		end
		local current: Instance? = object
		while current ~= nil do
			const ancestor: Instance = current
			const raw: any = ancestor
			const isA = raw.IsA
			if type(isA) ~= "function" or (isA :: (any, string) -> boolean)(ancestor, "LayerCollector") then
				break
			end
			if raw.ChildAdded ~= nil then
				table.insert(scaleConns, ancestor.ChildAdded:Connect(onChild))
			end
			if raw.ChildRemoved ~= nil then
				table.insert(scaleConns, ancestor.ChildRemoved:Connect(onChild))
			end
			if type(raw.GetChildren) == "function" then
				for _, child in ancestor:GetChildren() do
					if child:IsA("UIScale") then
						table.insert(scaleConns, child:GetPropertyChangedSignal("Scale"):Connect(onScaleChange))
					end
				end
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
		clearScaleConns()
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
