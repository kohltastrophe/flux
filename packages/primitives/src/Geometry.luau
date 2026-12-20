--!strict
--[[
Scaled UI geometry measurement and synchronous refresh coordinator. Reads `UIScale` multipliers, tracks absolute
properties synchronously, and returns consistently caller-owned `measure` and `viewport` nodes.

[Open Documentation](https://flux.kohl.gg/guide/packages/primitives)
]]

const Flux = require("./Flux")
const Handles = require("./Handles")
const Testing = require("./Testing")

const warn: (string) -> () = (warn :: any) or print
const compatTypeof = Flux.Compat.typeof
const Vector2 = Flux.Compat.Vector2

--- @ignore
type Tracked = { object: Instance, property: string? }

const tracked: { [any]: Tracked } = setmetatable({}, { __mode = "k" }) :: any
const syncs: { [() -> ()]: number } = {}
local scaleNode: Flux.Node<number>? = nil
const scratchNodes: { any } = {}
const scratchValues: { any } = {}
const scratchCallbacks: { () -> () } = {}
local syncing = false

const Geometry = {}

--[[
Returns the combined `UIScale` multiplier on `object` and its ancestors up to its enclosing `LayerCollector` (or `1` off-Roblox).

[Open Documentation](https://flux.kohl.gg/api/Geometry#scaleof)
]]
function Geometry.scaleOf(object: Instance): number
	if game == nil or object:IsA("LayerCollector") then
		return 1
	end
	const uiScale = object:FindFirstChildWhichIsA("UIScale")
	local scale = 1
	if uiScale then
		scale *= (uiScale :: UIScale).Scale
	end
	const parent = object.Parent
	if parent == nil or parent:IsA("LayerCollector") then
		return scale
	end
	const findAncestor = (parent :: any).FindFirstAncestorWhichIsA
	if type(findAncestor) == "function" then
		const collector = parent:FindFirstAncestorWhichIsA("LayerCollector")
		local current: Instance? = parent
		while current ~= nil and current ~= collector do
			const childScale = current:FindFirstChildWhichIsA("UIScale")
			if childScale then
				scale *= (childScale :: UIScale).Scale
			end
			current = current.Parent
		end
		return scale
	end
	local current: Instance? = parent
	while current ~= nil and not current:IsA("LayerCollector") do
		const childScale = current:FindFirstChildWhichIsA("UIScale")
		if childScale then
			scale *= (childScale :: UIScale).Scale
		end
		current = current.Parent
	end
	return scale
end

--[[
Registers the host scale node that scaled `measure` computeds react to.

[Open Documentation](https://flux.kohl.gg/api/Geometry#bindscale)
]]
function Geometry.bindScale(node: Flux.Node<number>?)
	scaleNode = node
end

const function readProp(object: any, property: string): any
	return object[property]
end

const function readTracked(entry: Tracked): any
	const property = entry.property
	return if property then (entry.object :: any)[property] else Geometry.scaleOf(entry.object)
end

const function runSync()
	const nodes = if syncing then {} else scratchNodes
	const values = if syncing then {} else scratchValues
	const callbacks = if syncing then {} else scratchCallbacks
	local count = 0
	for node, entry in tracked do
		const ok, value = pcall(readTracked, entry)
		if ok then
			count += 1
			nodes[count] = node
			values[count] = value
		end
	end
	for index = 1, count do
		const node = nodes[index]
		const value = values[index]
		nodes[index] = nil
		values[index] = nil
		if tracked[node] ~= nil then
			const ok, problem = pcall(node.set, node, value)
			if not ok then
				warn(`[FluxPrimitives] Geometry.sync node update failed: {problem}`)
			end
		end
	end
	local cbCount = 0
	for callback in syncs do
		cbCount += 1
		callbacks[cbCount] = callback
	end
	for index = 1, cbCount do
		const callback = callbacks[index]
		if syncs[callback] then
			const call: any = callback
			const ok, problem = pcall(call)
			if not ok then
				warn(`[FluxPrimitives] Geometry.onSync callback failed: {problem}`)
			end
		end
	end
end

--[[
Re-reads every tracked property node and runs every `Geometry.onSync` callback synchronously.

[Open Documentation](https://flux.kohl.gg/api/Geometry#sync)
]]
function Geometry.sync()
	const wasSyncing = syncing
	syncing = true
	const okRun: boolean, errRun: any = pcall(runSync)
	if not wasSyncing then
		table.clear(scratchNodes)
		table.clear(scratchValues)
		table.clear(scratchCallbacks)
	end
	syncing = wasSyncing
	if not okRun then
		error(errRun, 0)
	end
end

--[[
Subscribes `callback` to run synchronously whenever `Geometry.sync()` runs, returning an unsubscribe callback (also
cleaned up with the caller's scope if present).

[Open Documentation](https://flux.kohl.gg/api/Geometry#onsync)
]]
function Geometry.onSync(callback: () -> ()): () -> ()
	syncs[callback] = (syncs[callback] or 0) + 1
	local active = true
	const function remove()
		if not active then
			return
		end
		active = false
		const remaining = (syncs[callback] or 1) - 1
		syncs[callback] = if remaining > 0 then remaining else nil
	end
	if Flux.getOwner() ~= nil then
		Flux.cleanup(remove)
	end
	return remove
end

const function createPropertySignal(object: Instance, property: string, caller: string): (Flux.State<unknown>, () -> ())
	if compatTypeof(object) ~= "Instance" then
		error(`[FluxPrimitives] {caller} expects an Instance, got {compatTypeof(object)}`, 3)
	elseif type(property) ~= "string" then
		error(`[FluxPrimitives] {caller} expects a property name, got {compatTypeof(property)}`, 3)
	end
	const rawInst: any = object
	const raw = Flux.signal(rawInst[property] :: unknown)
	local stopped = false
	local syncingProp = false
	local propConn: RBXScriptConnection? = nil
	local ancestryConn: RBXScriptConnection? = nil
	local postLayoutConn: RBXScriptConnection? = nil
	local destroyConn: any = nil

	const function stop()
		if stopped then
			return
		end
		stopped = true
		tracked[raw] = nil
		if propConn ~= nil then
			propConn:Disconnect()
			propConn = nil
		end
		if ancestryConn ~= nil then
			ancestryConn:Disconnect()
			ancestryConn = nil
		end
		if postLayoutConn ~= nil then
			postLayoutConn:Disconnect()
			postLayoutConn = nil
		end
		if destroyConn ~= nil then
			destroyConn:Disconnect()
			destroyConn = nil
		end
	end

	const function syncProp()
		if stopped or syncingProp then
			return
		end
		if
			game ~= nil
			and typeof(object) == "Instance"
			and (property == "AbsoluteSize" or property == "AbsolutePosition")
			and not object:IsDescendantOf(game)
		then
			return
		end
		syncingProp = true
		const ok, value = pcall(readProp, rawInst, property)
		syncingProp = false
		if ok and not stopped then
			raw:set(value)
		end
	end

	const getSig = rawInst.GetPropertyChangedSignal
	if type(getSig) == "function" then
		const sig = object:GetPropertyChangedSignal(property)
		if sig ~= nil then
			propConn = sig:Connect(syncProp)
		end
	end

	if
		game ~= nil
		and typeof(object) == "Instance"
		and (property == "AbsoluteSize" or property == "AbsolutePosition")
	then
		const runService = game:GetService("RunService")
		const function scheduleSync()
			if postLayoutConn ~= nil then
				postLayoutConn:Disconnect()
				postLayoutConn = nil
			end
			if stopped or not object:IsDescendantOf(game) then
				return
			end
			syncProp()
			if not stopped and postLayoutConn == nil then
				postLayoutConn = runService.Heartbeat:Once(function()
					postLayoutConn = nil
					if not stopped then
						syncProp()
					end
				end)
			end
		end
		ancestryConn = object.AncestryChanged:Connect(scheduleSync)
		if object:IsDescendantOf(game) then
			scheduleSync()
		end
	end

	const destroySig = rawInst.Destroying
	if destroySig ~= nil then
		const onceFn = destroySig.Once
		destroyConn = if type(onceFn) == "function"
			then (onceFn :: (any, () -> ()) -> any)(destroySig, stop)
			else destroySig:Connect(stop)
	end

	tracked[raw] = { object = object, property = property }
	raw:onDestroy(stop)
	return raw, stop
end

const function track(object: Instance, property: string): Flux.Node<unknown>
	const raw, stop = Flux.withOwner(nil, function(): (Flux.State<unknown>, () -> ())
		return createPropertySignal(object, property, "Geometry.track")
	end)
	const exposed = Flux.computed(function(): unknown
		return raw:get()
	end)
	exposed:onDestroy(function()
		stop()
		raw:Destroy()
	end)
	return exposed
end

--[[
Returns a caller-owned node tracking `object[property]`, refreshed synchronously when `Geometry.sync()` runs.

[Open Documentation](https://flux.kohl.gg/api/Geometry#track)
]]
Geometry.track = (track :: any) :: typeof(Flux.property)

const function watchScales(object: Instance, onScaleChange: () -> ()): () -> ()
	if game == nil or object:IsA("LayerCollector") then
		return function() end
	end
	const scaleConns: { RBXScriptConnection } = {}
	local stopped = false
	const function clearScaleConns()
		for _, conn in scaleConns do
			conn:Disconnect()
		end
		table.clear(scaleConns)
	end
	local rewatch: () -> ()
	rewatch = function()
		clearScaleConns()
		if stopped then
			return
		end
		local current: Instance? = object
		while current ~= nil and not current:IsA("LayerCollector") do
			const ancestor = current
			table.insert(
				scaleConns,
				ancestor.ChildAdded:Connect(function(child: Instance)
					if not stopped and child:IsA("UIScale") then
						rewatch()
						onScaleChange()
					end
				end)
			)
			table.insert(
				scaleConns,
				ancestor.ChildRemoved:Connect(function(child: Instance)
					if not stopped and child:IsA("UIScale") then
						rewatch()
						onScaleChange()
					end
				end)
			)
			for _, child in ancestor:GetChildren() do
				if child:IsA("UIScale") then
					table.insert(scaleConns, child:GetPropertyChangedSignal("Scale"):Connect(onScaleChange))
				end
			end
			current = ancestor.Parent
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

--[[
Returns a caller-owned node tracking `object`'s `AbsoluteSize` (or `property`) divided by its active `UIScale`
multiplier into inner offset units.

[Open Documentation](https://flux.kohl.gg/api/Geometry#measure)
]]
function Geometry.measure(object: Instance, property: string?): Flux.Node<Vector2>
	const propName: string = property or "AbsoluteSize"
	const absolute: Flux.State<Vector2>, stopProp: () -> (), committedUnit: Flux.State<number>, stopScaleWatch: () -> () = Flux.withOwner(
		nil,
		function(): (Flux.State<Vector2>, () -> (), Flux.State<number>, () -> ())
			const abs, stopAbsolute = createPropertySignal(object, propName, "Geometry.measure")
			const unit = Flux.signal(Geometry.scaleOf(object))
			local stopWatch: () -> () = function() end
			if game ~= nil then
				tracked[unit] = { object = object }
				stopWatch = watchScales(object, function()
					unit:set(Geometry.scaleOf(object))
				end)
			end
			unit:onDestroy(function()
				tracked[unit] = nil
			end)
			return abs :: Flux.State<Vector2>, stopAbsolute, unit, stopWatch
		end
	)
	const stopDestroying = Handles.onDestroying(object, function()
		tracked[committedUnit] = nil
		stopScaleWatch()
	end)
	const measured = Flux.computed(function(): Vector2
		if scaleNode ~= nil then
			scaleNode:get()
		end
		committedUnit:get()
		const size = absolute:get()
		const rawScale = Geometry.scaleOf(object)
		const scale = if rawScale > 0 then rawScale else 1
		return if scale == 1 then size else size / scale
	end)
	measured:onDestroy(function()
		stopDestroying()
		stopScaleWatch()
		stopProp()
		absolute:Destroy()
		committedUnit:Destroy()
	end)
	return measured
end

const function collectorOf(target: Instance?): LayerCollector?
	if target == nil then
		return nil
	end
	const isA = (target :: any).IsA
	if type(isA) ~= "function" then
		return nil
	end
	if target:IsA("LayerCollector") then
		return target :: LayerCollector
	end
	const findAncestor = (target :: any).FindFirstAncestorWhichIsA
	if type(findAncestor) == "function" then
		return target:FindFirstAncestorWhichIsA("LayerCollector")
	end
	return nil
end

--[[
Returns a caller-owned node tracking the unscaled viewport size of `target`'s enclosing `LayerCollector` (or
`Flux.Responsive.viewport` when `target` is `nil` or has no enclosing `LayerCollector`).

[Open Documentation](https://flux.kohl.gg/api/Geometry#viewport)
]]
function Geometry.viewport(target: Instance?): Flux.Node<Vector2>
	if target == nil then
		return Flux.computed(function(): Vector2
			return Flux.Responsive.viewport:get()
		end)
	end
	const isA = (target :: any).IsA
	if type(isA) == "function" and target:IsA("LayerCollector") then
		return Geometry.measure(target)
	end
	local activeCollector: LayerCollector? = collectorOf(target)
	local measureNode: Flux.Node<Vector2>? = if activeCollector ~= nil
		then Flux.withOwner(nil, function(): Flux.Node<Vector2>
			return Geometry.measure(activeCollector :: LayerCollector)
		end)
		else nil
	const sourceNode = Flux.withOwner(nil, function(): Flux.State<Flux.Node<Vector2>?>
		return Flux.signal(measureNode)
	end)
	local destroyed = false
	local ancestryConn: RBXScriptConnection? = nil
	const function disconnectAncestry()
		if ancestryConn ~= nil then
			ancestryConn:Disconnect()
			ancestryConn = nil
		end
	end
	const function syncCollector()
		if destroyed then
			return
		end
		const nextCollector = collectorOf(target)
		if nextCollector == activeCollector then
			return
		end
		const prev = measureNode
		activeCollector = nextCollector
		measureNode = if nextCollector ~= nil
			then Flux.withOwner(nil, function(): Flux.Node<Vector2>
				return Geometry.measure(nextCollector)
			end)
			else nil
		sourceNode:set(measureNode)
		if prev ~= nil then
			prev:Destroy()
		end
	end
	const ancestrySig = (target :: any).AncestryChanged
	if ancestrySig ~= nil then
		ancestryConn = (ancestrySig:Connect(syncCollector) :: any) :: RBXScriptConnection
	end
	const stopDestroying = Handles.onDestroying(target, disconnectAncestry)
	const viewportNode = Flux.computed(function(): Vector2
		const current = sourceNode:get()
		if current ~= nil then
			return current:get()
		end
		return Flux.Responsive.viewport:get()
	end)
	viewportNode:onDestroy(function()
		if destroyed then
			return
		end
		destroyed = true
		stopDestroying()
		disconnectAncestry()
		const prev = measureNode
		measureNode = nil
		activeCollector = nil
		if prev ~= nil then
			prev:Destroy()
		end
		sourceNode:Destroy()
	end)
	return viewportNode
end

--[[
Reads and returns the current unscaled viewport size of `target`'s enclosing `LayerCollector` (or
`Flux.Responsive.viewport:peek()`) synchronously without allocating nodes.

[Open Documentation](https://flux.kohl.gg/api/Geometry#viewportnow)
]]
function Geometry.viewportNow(target: Instance?): Vector2
	const collector = collectorOf(target)
	if collector ~= nil then
		const size = (collector :: any).AbsoluteSize
		if size ~= nil then
			const rawScale = Geometry.scaleOf(collector)
			const scale = if rawScale > 0 then rawScale else 1
			return if scale == 1 then size else size / scale
		end
	end
	return Flux.Responsive.viewport:peek() or Vector2.zero
end

const function reset()
	table.clear(tracked)
	table.clear(syncs)
	scaleNode = nil
end

Testing.register("Geometry", {
	reset = reset,
})

return table.freeze(Geometry)
