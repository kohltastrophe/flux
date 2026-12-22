--!strict
--[[
Scaled UI geometry measurement and synchronous refresh coordinator. Reads `UIScale` multipliers, tracks absolute
properties synchronously, and returns consistently caller-owned `measure` and `viewport` nodes.

[Open Documentation](https://flux.kohl.gg/guide/packages/primitives)
]]

const Flux = require("./Flux")
const Testing = require("./Testing")

const warn: (string) -> () = (warn :: any) or print
const Vector2 = Flux.Compat.Vector2

--- @ignore
type Tracked = { object: Instance, property: string? }

const tracked: { [any]: Tracked } = setmetatable({}, { __mode = "k" }) :: any
const syncs: { [() -> ()]: true } = {}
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
		pcall(nodes[index].set, nodes[index], values[index])
		nodes[index] = nil
		values[index] = nil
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
	syncs[callback] = true
	local active = true
	const function remove()
		if not active then
			return
		end
		active = false
		syncs[callback] = nil
	end
	if Flux.getOwner() ~= nil then
		Flux.cleanup(remove)
	end
	return remove
end

const function track(object: Instance, property: string): Flux.Node<unknown>
	const node = Flux.property(object, property)
	if game ~= nil then
		tracked[node] = { object = object, property = property }
	end
	node:onDestroy(function()
		tracked[node] = nil
	end)
	if Flux.getOwner() ~= nil then
		Flux.cleanup(node)
	end
	return node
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
	const absolute: Flux.Node<Vector2>, committedUnit: Flux.State<number>, stopScaleWatch: () -> () = Flux.withOwner(
		nil,
		function(): (Flux.Node<Vector2>, Flux.State<number>, () -> ())
			const abs = Flux.property(object, propName) :: Flux.Node<Vector2>
			const unit = Flux.signal(Geometry.scaleOf(object))
			local stopWatch: () -> () = function() end
			if game ~= nil then
				tracked[abs] = { object = object, property = propName }
				tracked[unit] = { object = object }
				stopWatch = watchScales(object, function()
					unit:set(Geometry.scaleOf(object))
				end)
			end
			abs:onDestroy(function()
				tracked[abs] = nil
			end)
			unit:onDestroy(function()
				tracked[unit] = nil
			end)
			return abs, unit, stopWatch
		end
	)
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
		stopScaleWatch()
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
	const collector = collectorOf(target)
	if collector ~= nil then
		return Geometry.measure(collector)
	end
	return Flux.computed(function(): Vector2
		return Flux.Responsive.viewport:get()
	end)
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
