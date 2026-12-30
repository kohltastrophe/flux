--!strict
--!optimize 2
--[[
Deep reactive stores: `Flux.store(table)` returns a proxy whose fields track reads per key, with `Flux.Store` helpers
for arrays, snapshots, and teardown. Dormant or lazy computed reads of absent keys do not re-run when unrelated keys
change.

```luau
const state = Flux.store({ player = { hp = 100 } })
Flux.effect(function()
	print(state.player.hp)
end)
state.player.hp = 90
```

[Open Documentation](https://flux.kohl.gg/guide/concepts/stores)
]]

const Compat, Graph, _Type = require("./Compat"), require("./Graph"), require("./Type")
const gi = Graph._internal
const cleanup: (any) -> any = Graph.cleanup
const newValue, isTracking, getOwner, warn = Graph.signal, Graph.isTracking, Graph.getOwner, Compat.warn
const SignalMT: any = gi.SignalMT
const get, setValue, destroyNode = SignalMT.get, SignalMT.set, SignalMT.Destroy
const isObserved, isLiveTracking, isObservedOrTracking, pruneWhenUnobserved, register =
	gi.isObserved, gi.isLiveTracking, gi.isObservedOrTracking, gi.pruneWhenUnobserved, gi.register
const rawSignal, getRawSignal, wrapSignal, disposeRawSignal =
	gi.rawSignal, gi.getRawSignal, gi.wrapSignal, gi.disposeRawSignal
const sameValue = gi.sameValue

type Meta = { [string]: any }
-- Where a teardown looks for other references to a removed table. `parents` maps each raw table reachable from the live
-- roots above the proxies in `left` to the table holding it. It fills on first use, so one map serves a whole batch.
type Reach = { left: { [any]: boolean }, parents: { [any]: any }? }
const WEAK_V, NAN_KEY: any = { __mode = "v" }, table.freeze({})
const proxyCache: { [any]: any }, proxyToRaw: { [any]: { [any]: any } }, pruneHooked: { [any]: () -> () } =
	setmetatable({}, WEAK_V), setmetatable({}, { __mode = "k" }), setmetatable({}, { __mode = "k" })
-- How many places in a store hold each raw table, never too low. A removed table can still be live somewhere nobody has
-- read yet, so only a count of zero lets its proxy be destroyed without a search.
const placements: { [any]: number } = setmetatable({}, { __mode = "k" }) :: any
const seenPool: { { [any]: any } }, keyScratchPool: { any } = {}, {}
local seenDepth, keyScratchDepth = 0, 0
local index: (any, any) -> any, newindex: (any, any, any) -> (), iter: (any) -> ...any, len: (any) -> number

const function toRaw(v: any): any
	return if type(v) == "table" and getmetatable(v) ~= nil then proxyToRaw[v] or v else v
end
const function isPlainMutable(v: any): boolean
	return type(v) == "table" and getmetatable(v) == nil and not table.isfrozen(v)
end
-- The plain mutable table behind the table `value`, which can be that table itself or its proxy.
const function plainRaw(value: any): any
	if getmetatable(value) == nil then
		return if table.isfrozen(value) then nil else value
	end
	const raw = proxyToRaw[value]
	return if isPlainMutable(raw) then raw else nil
end
const function clearScratch(sc: any)
	table.clear(sc.oldElems)
	table.clear(sc.oldByKey)
	table.clear(sc.matched)
	table.clear(sc.seenKeys)
	table.clear(sc.retained)
end
const function dropNode(n: any): nil
	if n ~= nil then
		destroyNode(n)
	end
	return nil
end
const function detachPrune(n: any)
	const d = pruneHooked[n]
	if d ~= nil then
		pruneHooked[n] = nil
		d()
	end
end
const function pruneNode(nodes: { [any]: any }, key: any, node: any)
	setValue(node, nil, true)
	nodes[key] = nil
	destroyNode(node)
end
const function notifyTrackers(meta: Meta, includeLen: boolean)
	if meta.tracker ~= nil then
		setValue(meta.tracker, meta.target, true)
	end
	if includeLen and meta.lenTracker ~= nil then
		setValue(meta.lenTracker, meta.target, true)
	end
end
const function readMetaTracker(meta: Meta, field: string): { [any]: any }
	const t = meta[field] or newValue(meta.target)
	meta[field] = t
	get(t)
	return meta.target
end
const function validatePos(pos: any, max: number): number
	if type(pos) ~= "number" then
		error(`Flux.Store: position must be a number, got {Compat.typeof(pos)}`, 3)
	elseif max == 0 then
		error(`Flux.Store: cannot access index {pos} of an empty array`, 3)
	elseif pos ~= math.floor(pos) or pos < 1 or pos > max then
		error(`Flux.Store: position {pos} out of range [1, {max}]`, 3)
	end
	return pos
end
const function metaOf(p: any): Meta?
	return (getmetatable(p) :: any) :: Meta?
end
const function walkParents(startProxy: any, stopOnRoot: boolean): (boolean, { any }?)
	const meta = metaOf(startProxy)
	if meta == nil then
		return false, nil
	elseif stopOnRoot then
		if meta.root then
			return true, nil
		elseif meta.parents == nil or next(meta.parents) == nil then
			return false, nil
		end
	end
	const roots: { any }? = if stopOnRoot then nil else {}
	const seen: { [any]: boolean }, stack: { any } = { [startProxy] = true }, { startProxy }
	local top = 1
	while top > 0 do
		const p = stack[top]
		stack[top], top = nil, top - 1
		const cm = metaOf(p)
		if cm ~= nil then
			if cm.root then
				if stopOnRoot then
					return true, nil
				end
				table.insert(roots :: { any }, p)
			end
			const parents = cm.parents
			if parents ~= nil then
				for pp in parents do
					if not seen[pp] then
						seen[pp], top, stack[top + 1] = true, top + 1, pp
					end
				end
			end
		end
	end
	return false, roots
end
const function isRootReachable(startProxy: any): boolean
	return (walkParents(startProxy, true))
end
const function linkParent(cp: any, pp: any)
	const cm, pm = if pp ~= nil and cp ~= pp then metaOf(cp) else nil, if pp ~= nil then metaOf(pp) else nil
	if cm ~= nil and pm ~= nil then
		const parents, children = cm.parents or {}, pm.children or {}
		cm.parents, parents[pp], pm.children, children[cp] = parents, true, children, true
	end
end
const function linkIfProxied(rv: any, pp: any)
	if type(rv) == "table" and proxyCache[rv] ~= nil then
		linkParent(proxyCache[rv], pp)
	end
end
const function dropPlacement(row: any)
	const count = placements[row]
	if count ~= nil and count > 0 then
		placements[row] = count - 1
	end
end
-- Counts a row a snapshot adds. Tables already placed need no deeper look, since whatever they hold was counted then.
const function countPlacement(row: any)
	if not isPlainMutable(row) then
		return
	end
	const stack: { any } = { row }
	local top = 1
	while top > 0 do
		const current = stack[top]
		top -= 1
		const count = placements[current]
		placements[current] = (count or 0) + 1
		if count == nil then
			for _, value in current do
				const child = toRaw(value)
				if isPlainMutable(child) then
					top += 1
					stack[top] = child
				end
			end
		end
	end
end
local relinkShared: (reach: Reach, targetRaw: any, targetProxy: any) -> boolean
const function collectLiveRoots(startProxy: any): { any }
	const _, roots = walkParents(startProxy, false)
	return roots or {}
end
const function destroyProxy(proxy: any, visited: { [any]: boolean }?, reach: Reach?)
	const target, seen = proxyToRaw[proxy], visited or {}
	if target == nil or seen[proxy] then
		return
	end
	seen[proxy] = true
	const meta = getmetatable(proxy) :: Meta
	if proxyCache[target] == proxy then
		proxyCache[target] = nil
	end
	const unplaced = (placements[target] or 0) == 0
	if unplaced then
		placements[target] = nil
	end
	proxyToRaw[proxy] = nil
	register(proxy, nil)
	setmetatable(proxy, nil)
	if meta.parents then
		for pp in meta.parents do
			const pm = getmetatable(pp) :: Meta?
			const pCh: any = if pm ~= nil then pm.children else nil
			if pCh ~= nil then
				pCh[proxy] = nil
			end
		end
		meta.parents = nil
	end
	if meta.children then
		const ch = meta.children
		meta.children = nil
		for cp in ch do
			const cm = getmetatable(cp) :: Meta?
			if cm then
				if unplaced then
					dropPlacement(proxyToRaw[cp])
				end
				if cm.parents then
					cm.parents[proxy] = nil
				end
				if not isRootReachable(cp) then
					if reach == nil or not relinkShared(reach, proxyToRaw[cp], cp) then
						destroyProxy(cp, seen, reach)
					end
				end
			end
		end
	end
	for _, n in meta.nodes do
		detachPrune(n)
		destroyNode(n)
	end
	table.clear(meta.nodes)
	if meta.absent ~= nil then
		for _, n in meta.absent do
			disposeRawSignal(n)
		end
		table.clear(meta.absent)
		meta.absent = nil
	end
	meta.tracker, meta.lenTracker = dropNode(meta.tracker), dropNode(meta.lenTracker)
end
const function destroyOrphan(v: any)
	const p = if type(v) == "table" then proxyCache[v] else nil
	if p ~= nil and not isRootReachable(p) then
		destroyProxy(p)
	end
end
const function hookUnobservedPrune(meta: Meta, key: any, node: any)
	const nodes, target = meta.nodes, meta.target
	pruneHooked[node] = pruneWhenUnobserved(node, function()
		detachPrune(node)
		if rawget(target, key) == nil and nodes[key] == node then
			if rawget(node, "lazy") then
				-- Lazy readers still depend on the raw signal. Retire only the
				-- live wrapper so detaching an effect does not look like a write.
				const raw = rawget(node, 1)
				if not raw.destroys and not raw.hooks and not raw.owned then
					const absent: { [any]: any } = meta.absent or setmetatable({}, WEAK_V) :: any
					meta.absent, absent[key], nodes[key] = absent, raw, nil
					rawset(node, 1, {})
					return
				end
			end
			pruneNode(nodes, key, node)
		end
	end)
end
-- Counts one more `Flux.store` call that needs `proxy`. An owned call gives its hold back when its scope ends, and the
-- last one tears the proxy down unless another store still holds the table.
const function holdRoot(proxy: any, meta: Meta)
	meta.root = (meta.root or 0) + 1
	if getOwner() ~= nil then
		cleanup(function()
			if proxyToRaw[proxy] == nil then
				return
			end
			meta.root = if meta.root > 1 then meta.root - 1 else nil
			if meta.root == nil and not isRootReachable(proxy) then
				destroyProxy(proxy)
			end
		end)
	end
end
const function createProxy<T>(target: T, parentProxy: any?): T
	const rawTarget: any = target
	const cached = proxyCache[rawTarget]
	if cached then
		if parentProxy ~= nil then
			linkParent(cached, parentProxy)
		else
			holdRoot(cached, metaOf(cached) :: Meta)
		end
		return cached
	end
	const meta: Meta = {
		__index = index,
		__newindex = newindex,
		__iter = iter,
		__len = len,
		target = rawTarget,
		nodes = {},
		root = nil,
		-- Named here so the table is made large enough to hold them when they are set below.
		proxy = nil :: any,
		parents = nil,
	}
	const proxy: any = setmetatable({}, meta)
	meta.proxy, proxyCache[rawTarget], proxyToRaw[proxy] = proxy, proxy, rawTarget
	register(proxy, destroyProxy :: any)
	if parentProxy ~= nil then
		linkParent(proxy, parentProxy)
	else
		holdRoot(proxy, meta)
	end
	return proxy
end
const function materializeLink(current: any, targetProxy: any, parents: { [any]: any }, stopRaw: any?, stopProxy: any?)
	local ancestor: any, path: { any }? = current, nil
	while ancestor ~= stopRaw and not proxyCache[ancestor] do
		path = path or {}
		table.insert(path, ancestor)
		ancestor = parents[ancestor]
	end
	local parent = if stopRaw ~= nil and ancestor == stopRaw then stopProxy else proxyCache[ancestor]
	while path ~= nil and #path > 0 do
		parent = createProxy(table.remove(path), parent)
	end
	linkParent(targetProxy, parent)
end
const function linkNestedProxies(root: any, pp: any, rootProxied: boolean)
	local hasChildTable = false
	for _, v in root do
		if type(v) == "table" then
			hasChildTable = true
			break
		end
	end
	if not hasChildTable then
		return
	end
	seenDepth += 1
	const parents = seenPool[seenDepth] or {}
	seenPool[seenDepth] = parents
	table.clear(parents)
	const stopRaw = if rootProxied then root else proxyToRaw[pp]
	-- The numbered slots are the stack of tables left to visit.
	parents[root], parents[1] = stopRaw or root, root
	local top = 1
	while top > 0 do
		const current = parents[top]
		top -= 1
		for _, value in current do
			const child = if type(value) == "table" then plainRaw(value) else nil
			if child == nil then
				continue
			end
			placements[child] = (placements[child] or 0) + 1
			const existing = proxyCache[child]
			if parents[child] then
				continue
			elseif existing ~= nil then
				materializeLink(current, existing, parents, stopRaw, pp)
			else
				top += 1
				parents[child], parents[top] = current, child
			end
		end
	end
	table.clear(parents)
	seenDepth -= 1
end
const function linkAttached(rv: any, pp: any)
	const cached = if type(rv) == "table" then proxyCache[rv] else nil
	if cached == nil and not isPlainMutable(rv) then
		return
	end
	placements[rv] = (placements[rv] or 0) + 1
	if cached ~= nil then
		linkParent(cached, pp)
	else
		linkNestedProxies(rv, pp, false)
	end
end
function relinkShared(reach: Reach, targetRaw: any, targetProxy: any): boolean
	if targetRaw == nil or (placements[targetRaw] or 0) == 0 then
		return false
	end
	local parents = reach.parents
	if parents == nil then
		const found: { [any]: any }, stack: { any } = {}, {}
		for proxy in reach.left do
			for _, rootProxy in collectLiveRoots(proxy) do
				const rootRaw = proxyToRaw[rootProxy]
				if rootRaw ~= nil and not found[rootRaw] then
					found[rootRaw] = rootRaw
					table.insert(stack, rootRaw)
				end
			end
		end
		while #stack > 0 do
			const current: any = table.remove(stack)
			for _, value in current do
				const child = toRaw(value)
				if isPlainMutable(child) and not found[child] then
					found[child] = current
					table.insert(stack, child)
				end
			end
		end
		parents, reach.parents = found, found
	end
	const container = (parents :: { [any]: any })[targetRaw]
	if container == nil then
		return false
	end
	materializeLink(container, targetProxy, parents :: { [any]: any }, nil, nil)
	return true
end
-- Rows taken out of a table, and the proxies of the tables they left. They stay usable until the next flush, so
-- `rows[1], rows[2] = rows[2], rows[1]` puts the same live rows back instead of rows the first write already destroyed.
local displacedRows: { [any]: boolean }?, leftProxies: { [any]: boolean } = nil, {}
const function sweepDisplaced()
	const rows, reach: Reach = displacedRows, { left = leftProxies } :: Reach
	displacedRows, leftProxies = nil, {}
	if rows == nil then
		return
	end
	for dp in rows do
		const raw = proxyToRaw[dp]
		if raw ~= nil then
			-- A row only its own `Flux.store` call holds is linked to its other places now, before that hold ends.
			const held = (metaOf(dp) :: Meta).root ~= nil
			if (held or not isRootReachable(dp)) and not relinkShared(reach, raw, dp) and not held then
				destroyProxy(dp, nil, reach)
			end
		end
	end
end
const function teardownDisplaced(
	parentProxy: any,
	target: { [any]: any },
	displaced: any,
	retained: { [any]: boolean }?
)
	-- New snapshot containers can hold proxies alongside raw rows.
	displaced = toRaw(displaced)
	if type(displaced) ~= "table" then
		return
	end
	dropPlacement(displaced)
	const dp = proxyCache[displaced]
	if dp == nil or (retained ~= nil and retained[displaced]) then
		return
	elseif retained == nil and placements[displaced] ~= 0 then
		-- Another slot in this table may still hold it.
		for _, v in target do
			if v == displaced or v == dp then
				return
			end
		end
	end
	const pm, cm = metaOf(parentProxy), metaOf(dp)
	const pCh: any = if pm ~= nil then pm.children else nil
	if pCh ~= nil then
		pCh[dp] = nil
	end
	if cm then
		if cm.parents then
			cm.parents[parentProxy] = nil
		end
		const rows = displacedRows or {}
		if displacedRows == nil then
			displacedRows = rows
			gi.afterFlush(sweepDisplaced)
		end
		rows[dp], leftProxies[parentProxy] = true, true
	end
end
const function setKeyValue(meta: Meta, key: any, value: any)
	const nodes = meta.nodes
	local node: any = nodes[key]
	if node == nil then
		const absent = meta.absent
		if absent == nil or value == nil or absent[key] == nil then
			return
		end
		node, absent[key] = wrapSignal(absent[key]), nil
		nodes[key] = node
	end
	setValue(node, value)
	if value ~= nil or not isObservedOrTracking(node) then
		detachPrune(node)
		if value == nil then
			pruneNode(nodes, key, node)
		end
	elseif pruneHooked[node] == nil then
		hookUnobservedPrune(meta, key, node)
	end
end
const function isIntInRange(k: any, from: number, to: number): boolean
	return type(k) == "number" and k >= from and k <= to and k == math.floor(k)
end
const function resyncIndices(meta: Meta, from: number, to: number, includeLen: boolean)
	const nodes, absent, target = meta.nodes, meta.absent, meta.target
	if next(nodes) ~= nil or (absent ~= nil and next(absent) ~= nil) then
		if to - from > 32 then
			for k in nodes do
				if isIntInRange(k, from, to) then
					setKeyValue(meta, k, rawget(target, k))
				end
			end
			if absent ~= nil then
				for k in absent do
					if isIntInRange(k, from, to) then
						const v = rawget(target, k)
						if v ~= nil then
							setKeyValue(meta, k, v)
						end
					end
				end
			end
		else
			for i = from, to do
				if nodes[i] ~= nil or (absent ~= nil and absent[i] ~= nil) then
					setKeyValue(meta, i, rawget(target, i))
				end
			end
		end
	end
	notifyTrackers(meta, includeLen)
end

-- What a read of `value` from `meta`'s table returns. A nested table gives its proxy, linked to this parent once.
const function readValue(meta: Meta, value: any): any
	if not isPlainMutable(value) then
		return value
	end
	const cached, children = proxyCache[value], meta.children
	if cached ~= nil and children ~= nil and children[cached] then
		return cached
	end
	return createProxy(value, meta.proxy)
end

function index(proxy: any, key: any): any
	const meta: Meta = getmetatable(proxy)
	const value = rawget(meta.target, key)
	if isTracking() then
		const nodes = meta.nodes
		local node: any = nodes[key]
		if node == nil then
			if key == nil or not rawequal(key, key) then
				return nil
			end
			const absent = meta.absent
			if value == nil and not isLiveTracking() then
				const map: { [any]: any } = absent or setmetatable({}, WEAK_V) :: any
				const raw = map[key] or rawSignal(nil)
				meta.absent, map[key] = map, raw
				getRawSignal(raw)
				return nil
			end
			if absent ~= nil and absent[key] ~= nil then
				node, absent[key] = wrapSignal(absent[key]), nil
				rawset(node, "lazy", true)
			else
				node = newValue(value)
			end
			nodes[key] = node
		end
		if value == nil and gi.isTrackingMemo() then
			rawset(node, "lazy", true)
		end
		if value == nil and pruneHooked[node] == nil and (isObserved(node) or isLiveTracking()) then
			hookUnobservedPrune(meta, key, node)
		end
		get(node)
	end
	return readValue(meta, value)
end
function newindex(proxy: any, key: any, newVal: any)
	const meta: Meta = getmetatable(proxy)
	const target, isNewTable = meta.target, type(newVal) == "table"
	const rawValue, oldValue = if isNewTable then proxyToRaw[newVal] or newVal else newVal, rawget(target, key)
	if type(oldValue) ~= "table" and type(oldValue) ~= "userdata" then
		if
			oldValue == rawValue
			or (
				oldValue ~= oldValue
				and rawValue ~= rawValue
				and type(oldValue) == "number"
				and type(rawValue) == "number"
			)
		then
			return
		end
	elseif sameValue(oldValue, rawValue) then
		return
	end
	const checkLen = meta.lenTracker ~= nil
		and (oldValue == nil or rawValue == nil)
		and type(key) == "number"
		and key >= 1
		and key % 1 == 0
	const oldLen = if checkLen then #target else 0
	rawset(target, key, rawValue)
	if isNewTable then
		linkAttached(rawValue, proxy)
	end
	if type(oldValue) == "table" and oldValue ~= rawValue then
		teardownDisplaced(proxy, target, oldValue)
	end
	if meta.nodes[key] ~= nil or (meta.absent ~= nil and rawValue ~= nil and meta.absent[key] ~= nil) then
		setKeyValue(meta, key, rawValue)
	end
	if meta.tracker ~= nil then
		setValue(meta.tracker, target, true)
	end
	if checkLen and #target ~= oldLen then
		setValue(meta.lenTracker, target, true)
	end
end
const function nextProxy(meta: Meta, k: any): (any, any)
	const key, value = next(meta.target, k)
	return key, readValue(meta, value)
end
function iter(proxy: any)
	const meta: Meta = getmetatable(proxy)
	readMetaTracker(meta, "tracker")
	return nextProxy, meta
end
function len(proxy: any): number
	return #readMetaTracker(getmetatable(proxy), "lenTracker")
end

--[[
Array mutation (`insert`, `remove`, `move`), snapshot diffing (`reconcile`), unwrapping (`unwrap`), and teardown
(`Destroy`) for [`Flux.store`](https://flux.kohl.gg/guide/concepts/stores) proxies.

[Open Documentation](https://flux.kohl.gg/guide/concepts/stores)
]]
const Store = {}
--[[
Tears down a store and its nested proxies, destroying their per-key nodes (also invoked by
[`Flux.dispose`](https://flux.kohl.gg/guide/concepts/scopes#disposing-by-hand-with-flux-dispose)) and leaving the raw
backing table intact. A nested table that another store shares stays live if that store has already read it.

[Open Documentation](https://flux.kohl.gg/guide/concepts/stores#destroying-a-store)
]]
function Store.Destroy<T>(proxy: T & {})
	destroyProxy(proxy)
end
--[[
Returns the raw, unproxied backing table of a store for untracked reads or serialization.

[Open Documentation](https://flux.kohl.gg/guide/concepts/stores#unwrapping-a-store)
]]
function Store.unwrap<T>(proxy: T & {}): T
	return (proxyToRaw[proxy] or proxy) :: T
end
--[[
Inserts a value into a store array (appending with 2 arguments, or inserting at `pos` with 3) and notifies length and
index observers.

[Open Documentation](https://flux.kohl.gg/guide/concepts/stores#arrays-and-iteration)
]]
Store.insert = (
	function(proxy: any, ...: any)
		const argc, target = select("#", ...), proxyToRaw[proxy]
		if not target then
			if argc <= 1 then
				table.insert(proxy, (...))
			else
				const p, v = ...
				table.insert(proxy, p, v)
			end
			return
		end
		const prevLen = #target
		local pos: number, val: any = prevLen + 1, ...
		if argc > 1 then
			const p, v = ...
			pos, val = validatePos(p, prevLen + 1), v
		end
		const rv = toRaw(val)
		table.insert(target, pos, rv)
		linkAttached(rv, proxy)
		resyncIndices(getmetatable(proxy), pos, math.max(#target, prevLen + 1), true)
	end
) :: (<T>(proxy: { T }, value: T) -> ()) & (<T>(proxy: { T }, pos: number, value: T) -> ())
--[[
Removes the element at `pos` (defaults to the last element) from a store array, notifies length and index observers, and
returns it. A removed table comes back as the plain table, no longer reactive.

[Open Documentation](https://flux.kohl.gg/guide/concepts/stores#arrays-and-iteration)
]]
function Store.remove<T>(proxy: { T }, pos: number?): T?
	const target = proxyToRaw[proxy]
	if not target then
		return table.remove(proxy, pos)
	end
	const length = #target
	if pos ~= nil then
		validatePos(pos, length)
	end
	if length == 0 then
		return nil
	end
	const idx = pos or length
	const removed = table.remove(target, idx)
	teardownDisplaced(proxy, target, removed)
	resyncIndices(getmetatable(proxy :: any), idx, length, true)
	return removed
end
--[[
Moves the element at 1-based index `from` to `to` in one tracked step without tearing down nested item proxies.

[Open Documentation](https://flux.kohl.gg/guide/concepts/stores#arrays-and-iteration)
]]
function Store.move<T>(proxy: { T }, from: number, to: number)
	const target = proxyToRaw[proxy]
	const list = target or proxy
	const length = #list
	validatePos(from, length)
	validatePos(to, length)
	if from == to then
		return
	end
	table.insert(list, to, table.remove(list, from) :: T)
	if target then
		resyncIndices(getmetatable(proxy :: any), math.min(from, to), math.max(from, to), false)
	end
end

const DISPLACED = table.freeze({})
-- When live rows move, the old parent can be visited before the destination.
const function deferRemoval(proxy: any, row: any, seen: { [any]: any }): boolean
	const displaced = seen[DISPLACED]
	row = toRaw(row)
	if not displaced or not proxyCache[row] then
		return false
	end
	const rows = displaced[proxy] or {}
	displaced[proxy], rows[row] = rows, true
	return true
end

const MAX_SCRATCH_KEYS = 512

-- Reserve the snapshot's tables before any writes. A later row can be an
-- earlier row's live proxy, including through an unobserved nested table.
const function reserveSnapshot(snapshot: any, seen: { [any]: any }): number
	-- The numbered slots list the tables found so far, in the order they are visited.
	seen[snapshot], seen[1] = snapshot, snapshot
	local visited, count, live = 0, 1, false
	while visited < count do
		visited += 1
		for _, value in seen[visited] do
			if type(value) == "table" then
				const child = if getmetatable(value) == nil then value else proxyToRaw[value]
				if child ~= nil and not seen[child] and (child == value or getmetatable(child) == nil) then
					if not live and proxyCache[child] then
						live, seen[DISPLACED] = true, {}
					end
					count += 1
					seen[child], seen[count] = child, child
				end
			end
		end
	end
	return count
end

-- A shared target can only represent one incoming snapshot. Replace the
-- second edge when its snapshot diverges, even in an unproxied subtree.
const function canReuse(target: any, incoming: any, seen: { [any]: any }): boolean
	const reserved = seen[target]
	return (reserved == nil or reserved == incoming) and isPlainMutable(target)
end
local reconcileTable: (any?, { [any]: any }, { [any]: any }, string?, { [any]: any }) -> boolean
const function keySlot(k: any): any
	return if rawequal(k, k) then k else NAN_KEY
end
const function unwrapStored(target: { [any]: any }, key: any, rawOld: any, rawVal: any)
	if rawOld ~= rawVal then
		rawset(target, key, rawVal)
	end
end
const function fillRetained(raw: { [any]: any }, retained: { [any]: boolean })
	for _, v in raw do
		if type(v) == "table" then
			retained[toRaw(v)] = true
		end
	end
end
const function reconcileLeaf(
	proxy: any?,
	meta: Meta?,
	target: { [any]: any },
	key: any,
	rawNew: any,
	rk: string?,
	seen: { [any]: any }
): boolean
	const rawOld = rawget(target, key)
	if type(rawOld) ~= "table" and type(rawNew) ~= "table" then
		if sameValue(rawOld, rawNew) then
			return false
		end
		rawset(target, key, rawNew)
		if meta ~= nil then
			setKeyValue(meta, key, rawNew)
		end
		return true
	end
	const oldValue = toRaw(rawOld)
	const merged = not rawequal(oldValue, rawNew)
		and isPlainMutable(oldValue)
		and isPlainMutable(rawNew)
		and reconcileTable(proxyCache[oldValue], oldValue, rawNew, rk, seen)
	if merged or sameValue(oldValue, rawNew) then
		unwrapStored(target, key, rawOld, oldValue)
		return false
	end
	rawset(target, key, rawNew)
	countPlacement(rawNew)
	if proxy ~= nil then
		if type(oldValue) == "table" and not deferRemoval(proxy, oldValue, seen) then
			teardownDisplaced(proxy, target, oldValue)
		end
		linkIfProxied(rawNew, proxy)
		setKeyValue(meta :: Meta, key, rawNew)
	else
		destroyOrphan(oldValue)
	end
	return true
end
const function reconcilePrefixInPlace(
	target: { [any]: any },
	newData: { [any]: any },
	rk: string,
	span: number,
	seenKeys: { [any]: boolean },
	seen: { [any]: any }
): number
	const tgtPlain, newPlain = getmetatable(target) == nil, getmetatable(newData) == nil
	for i = 1, span do
		const rawOld = if tgtPlain then target[i] else rawget(target, i)
		local oldEl = rawOld
		const oldIsTable = type(rawOld) == "table"
		local oldMt: any = nil
		if oldIsTable then
			oldMt = getmetatable(rawOld)
			if oldMt ~= nil then
				const unwrapped = proxyToRaw[rawOld]
				if unwrapped ~= nil then
					oldEl = unwrapped
					oldMt = getmetatable(unwrapped)
				end
			end
		end
		const rawN = if newPlain then newData[i] else rawget(newData, i)
		local rawNew = rawN
		const newIsTable = type(rawN) == "table"
		local newMt: any = nil
		if newIsTable then
			newMt = getmetatable(rawN)
			if newMt ~= nil then
				const unwrapped = proxyToRaw[rawN]
				if unwrapped ~= nil then
					rawNew = unwrapped
					newMt = getmetatable(unwrapped)
				end
			end
		end
		const ko = if oldIsTable then (if oldMt == nil then oldEl[rk] else rawget(oldEl, rk)) else nil
		const ks = if ko ~= ko and not rawequal(ko, ko) then NAN_KEY else ko
		if ks ~= nil and seenKeys[ks] then
			return i
		elseif oldEl ~= rawNew then
			if
				ko == nil
				or oldMt ~= nil
				or not newIsTable
				or newMt ~= nil
				or ko ~= rawNew[rk]
				or table.isfrozen(oldEl)
				or table.isfrozen(rawNew)
			then
				return i
			elseif not reconcileTable(proxyCache[oldEl], oldEl, rawNew, rk, seen) then
				return i
			end
		end
		if rawOld ~= oldEl then
			if tgtPlain then
				target[i] = oldEl
			else
				rawset(target, i, oldEl)
			end
		end
		if ks ~= nil then
			seenKeys[ks] = true
		end
	end
	return span + 1
end
const function indexOldElements(
	target: { [any]: any },
	rk: string,
	splitAt: number,
	span: number,
	oldElems: { [number]: any },
	oldByKey: { [any]: any },
	matched: { [any]: boolean }
)
	for i = 1, span do
		const el = toRaw(rawget(target, i))
		if i >= splitAt and el ~= nil then
			oldElems[i] = el
		end
		if type(el) == "table" then
			if i < splitAt then
				matched[el] = true
			end
			const k = rawget(el, rk)
			if k ~= nil then
				oldByKey[keySlot(k)] = el
			end
		end
	end
end
const function teardownUnmatched(
	proxy: any?,
	target: { [any]: any },
	splitAt: number,
	span: number,
	oldElems: { [number]: any },
	matched: { [any]: boolean },
	retained: { [any]: boolean },
	seen: { [any]: any }
)
	local hasRetained = false
	for i = splitAt, span do
		const el = oldElems[i]
		if type(el) ~= "table" or matched[el] then
			continue
		end
		if proxy == nil then
			destroyOrphan(el)
			continue
		elseif proxyCache[el] == nil then
			-- Nothing read this row, so there is nothing to tear down.
			dropPlacement(el)
			continue
		elseif deferRemoval(proxy, el, seen) then
			continue
		end
		if not hasRetained then
			hasRetained = true
			fillRetained(target, retained)
		end
		teardownDisplaced(proxy, target, el, retained)
	end
end
const function releaseKeyScratch(oversized: boolean)
	const sc = keyScratchPool[keyScratchDepth]
	if sc ~= nil then
		clearScratch(sc)
		if oversized then
			keyScratchPool[keyScratchDepth] = nil
		end
	end
	keyScratchDepth -= 1
end
const function reconcileArrayKeyed(
	proxy: any?,
	meta: Meta?,
	target: { [any]: any },
	newData: { [any]: any },
	rk: string,
	seen: { [any]: any }
): (number, boolean)
	const oldLen, newLen = #target, #newData
	const span = if oldLen > newLen then oldLen else newLen
	keyScratchDepth += 1
	const sc = keyScratchPool[keyScratchDepth]
		or { oldElems = {}, oldByKey = {}, matched = {}, seenKeys = {}, retained = {} }
	keyScratchPool[keyScratchDepth] = sc
	const oldElems, oldByKey, matched, seenKeys, retained =
		sc.oldElems, sc.oldByKey, sc.matched, sc.seenKeys, sc.retained
	local structural = false
	const splitAt = if oldLen == newLen then reconcilePrefixInPlace(target, newData, rk, span, seenKeys, seen) else 1
	if splitAt > span then
		releaseKeyScratch(span > MAX_SCRATCH_KEYS)
		return span, false
	end
	indexOldElements(target, rk, splitAt, span, oldElems, oldByKey, matched)
	for i = splitAt, span do
		const rawNew = toRaw(rawget(newData, i))
		local placed, isAdded = rawNew, true
		if isPlainMutable(rawNew) then
			const k = rawget(rawNew, rk)
			local reuse: any = nil
			if k ~= nil then
				const ks = keySlot(k)
				if seenKeys[ks] then
					warn(
						`[Flux] Store.reconcile: duplicate key "{tostring(k)}" on field "{rk}"; keys must be unique or the duplicate aliases one element`
					)
				else
					seenKeys[ks] = true
				end
				reuse = oldByKey[ks]
			elseif isPlainMutable(oldElems[i]) and rawget(oldElems[i], rk) == nil then
				reuse = oldElems[i]
			end
			const again = reuse ~= nil and matched[reuse] == true
			if reuse ~= nil and ((k ~= nil and again) or canReuse(reuse, rawNew, seen)) then
				-- A duplicate key places the same row a second time.
				isAdded = again
				matched[reuse], placed = true, reuse
				if reuse ~= rawNew then
					reconcileTable(proxyCache[reuse], reuse, rawNew, rk, seen)
				end
			end
		end
		const rawOld = rawget(target, i)
		if rawequal(rawOld, placed) then
			continue
		elseif not sameValue(toRaw(rawOld), placed) then
			structural = true
			rawset(target, i, placed)
			if isAdded then
				countPlacement(placed)
			end
			if proxy ~= nil then
				if placed == rawNew then
					linkIfProxied(placed, proxy)
				end
				setKeyValue(meta :: Meta, i, placed)
			end
		elseif rawOld ~= placed then
			rawset(target, i, placed)
		end
	end
	teardownUnmatched(proxy, target, splitAt, span, oldElems, matched, retained, seen)
	releaseKeyScratch(span > MAX_SCRATCH_KEYS)
	return span, structural
end
-- Returns false when `target` already stands for a different table of the snapshot, so the caller can't reuse it.
function reconcileTable(
	proxy: any?,
	target: { [any]: any },
	newData: { [any]: any },
	rk: string?,
	seen: { [any]: any }
): boolean
	const reserved = seen[target]
	if reserved ~= nil then
		return reserved == newData
	end
	seen[target] = newData
	const meta: Meta? = if proxy ~= nil then (getmetatable(proxy :: any) :: any) :: Meta? else nil
	const lenTracker = if meta ~= nil then meta.lenTracker else nil
	const oldLen = if lenTracker ~= nil then #target else 0
	const plain = getmetatable(target) == nil and getmetatable(newData) == nil
	local structural, arrayLen = false, 0
	if
		if plain
			then (target[1] ~= nil or newData[1] ~= nil)
			else (rawget(target, 1) ~= nil or rawget(newData, 1) ~= nil)
	then
		if rk ~= nil then
			arrayLen, structural = reconcileArrayKeyed(proxy, meta, target, newData, rk, seen)
		elseif proxy ~= nil then
			arrayLen = math.max(#target, #newData)
			for i = 1, arrayLen do
				const nv = if plain then newData[i] else rawget(newData, i)
				structural = reconcileLeaf(proxy, meta, target, i, toRaw(nv), nil, seen) or structural
			end
		end
	end
	if arrayLen == 0 and plain then
		for key, newVal in newData do
			const rawOld = target[key]
			if rawOld ~= newVal then
				if type(rawOld) ~= "table" and type(newVal) ~= "table" then
					if rawOld == rawOld or newVal == newVal or type(rawOld) ~= "number" or type(newVal) ~= "number" then
						target[key] = newVal
						if meta ~= nil then
							setKeyValue(meta, key, newVal)
						end
						structural = true
					end
				else
					structural = reconcileLeaf(proxy, meta, target, key, toRaw(newVal), rk, seen) or structural
				end
			elseif type(rawOld) == "table" and proxyToRaw[rawOld] ~= nil then
				target[key] = proxyToRaw[rawOld]
			end
		end
		for key in target do
			if newData[key] == nil then
				structural = true
				reconcileLeaf(proxy, meta, target, key, nil, rk, seen)
			end
		end
		if structural and meta ~= nil then
			notifyTrackers(meta, lenTracker ~= nil and #target ~= oldLen)
		end
		return true
	end
	const newLen = if arrayLen > 0 and getmetatable(newData) == nil then #newData else -1
	if
		newLen < 0
		or newLen > arrayLen
		or (if newLen == 0 then next(newData) ~= nil else next(newData, newLen) ~= nil)
	then
		for key, newVal in newData do
			if arrayLen == 0 or not isIntInRange(key, 1, arrayLen) then
				const rawOld = rawget(target, key)
				if rawOld ~= newVal then
					if type(rawOld) ~= "table" and type(newVal) ~= "table" then
						if
							rawOld == rawOld
							or newVal == newVal
							or type(rawOld) ~= "number"
							or type(newVal) ~= "number"
						then
							rawset(target, key, newVal)
							if meta ~= nil then
								setKeyValue(meta, key, newVal)
							end
							structural = true
						end
					else
						structural = reconcileLeaf(proxy, meta, target, key, toRaw(newVal), rk, seen) or structural
					end
				elseif type(rawOld) == "table" and proxyToRaw[rawOld] ~= nil then
					rawset(target, key, proxyToRaw[rawOld])
				end
			end
		end
	end
	const targetLen = if arrayLen > 0 then #target else -1
	if
		targetLen < 0
		or targetLen > arrayLen
		or (if targetLen == 0 then next(target) ~= nil else next(target, targetLen) ~= nil)
	then
		for key in target do
			if rawget(newData, key) == nil and (arrayLen == 0 or not isIntInRange(key, 1, arrayLen)) then
				structural = true
				reconcileLeaf(proxy, meta, target, key, nil, rk, seen)
			end
		end
	end
	if structural and meta ~= nil then
		notifyTrackers(meta, lenTracker ~= nil and #target ~= oldLen)
	end
	return true
end
-- A destination can be an unread list. Only materialize paths leading
-- to existing proxies, so moving a row does not eagerly proxy its siblings.
const function relinkRows(root: any, parents: { [any]: any })
	if proxyCache[root] == nil then
		return
	end
	table.clear(parents)
	-- The numbered slots are the stack of tables left to visit.
	parents[root], parents[1] = root, root
	local top = 1
	while top > 0 do
		const current = parents[top]
		const currentMeta = metaOf(proxyCache[current])
		const linked: any = if currentMeta ~= nil then currentMeta.children else nil
		top -= 1
		for _, value in current do
			const child = if type(value) == "table" then plainRaw(value) else nil
			if child == nil then
				continue
			end
			if not parents[child] then
				top += 1
				parents[child], parents[top] = current, child
			end
			const existing = proxyCache[child]
			if existing and not (linked ~= nil and linked[existing]) then
				materializeLink(current, existing, parents, nil, nil)
			end
		end
	end
end
const function tryShallowReconcile(proxy: any, target: { [any]: any }, snapshot: { [any]: any }): boolean
	for key, newVal in snapshot do
		if type(newVal) == "table" and toRaw(newVal) ~= toRaw(rawget(target, key)) then
			return false
		end
	end
	for key, oldVal in target do
		if type(oldVal) == "table" and toRaw(rawget(snapshot, key)) ~= toRaw(oldVal) then
			return false
		end
	end
	const meta: Meta? = getmetatable(proxy) :: Meta?
	const lenTracker = if meta ~= nil then meta.lenTracker else nil
	const oldLen = if lenTracker ~= nil then #target else 0
	local structural = false
	for key, newVal in snapshot do
		if type(newVal) == "table" then
			const rawOld = rawget(target, key)
			const rawTable = toRaw(rawOld)
			if rawOld ~= rawTable then
				rawset(target, key, rawTable)
			end
		else
			const oldVal = rawget(target, key)
			if not rawequal(oldVal, newVal) and not sameValue(oldVal, newVal) then
				structural = true
				rawset(target, key, newVal)
				if meta ~= nil then
					setKeyValue(meta, key, newVal)
				end
			end
		end
	end
	for key in target do
		if rawget(snapshot, key) == nil then
			structural = true
			rawset(target, key, nil)
			if meta ~= nil then
				setKeyValue(meta, key, nil)
			end
		end
	end
	if structural and meta ~= nil then
		notifyTrackers(meta, lenTracker ~= nil and #target ~= oldLen)
	end
	return true
end
const function reconcileSnapshot(proxy: any, target: any, snapshot: any, key: string?, seen: { [any]: any }): number
	if snapshot == target then
		return 0
	end
	if tryShallowReconcile(proxy, target, snapshot) then
		return 0
	end
	const reserved = reserveSnapshot(snapshot, seen)
	seen[target] = nil
	reconcileTable(proxy, target, snapshot, key, seen)
	const displaced = seen[DISPLACED]
	if displaced then
		relinkRows(target, seen)
		if next(displaced) then
			for parent, rows in displaced do
				const raw = proxyToRaw[parent]
				if raw then
					const retained = {}
					fillRetained(raw, retained)
					for row in rows do
						teardownDisplaced(parent, raw, row, retained)
					end
				end
			end
		end
	end
	return reserved
end
--[[
Diffs `newData` into `proxy` in place so only changed leaf nodes fire and unchanged nested proxies stay intact. Pass
`key` to match array elements by `element[key]` instead of array index. Returns `proxy`.

[Open Documentation](https://flux.kohl.gg/guide/concepts/stores#reconciling-snapshots)
]]
function Store.reconcile<T>(proxy: T & {}, newData: T, key: string?): T
	const target = proxyToRaw[proxy]
	if target == nil then
		error("Store.reconcile expects a store proxy", 2)
	end
	if type(newData) ~= "table" then
		error(`Store.reconcile newData must be a table, got {Compat.typeof(newData)}`, 2)
	end
	seenDepth += 1
	const seen, prevKeyDepth = seenPool[seenDepth] or {}, keyScratchDepth
	seenPool[seenDepth] = seen
	const ok, resOrErr = (pcall :: (...any) -> (boolean, any))(
		reconcileSnapshot,
		proxy,
		target,
		toRaw(newData),
		key,
		seen
	)
	while keyScratchDepth > prevKeyDepth do
		releaseKeyScratch(true)
	end
	table.clear(seen)
	if not ok or resOrErr > MAX_SCRATCH_KEYS then
		seenPool[seenDepth] = nil
	end
	seenDepth -= 1
	if not ok then
		error(resOrErr, 0)
	end
	return proxy
end
return table.freeze({
	Store = table.freeze(Store),
	--[[
	Wraps a plain table in a deep reactive proxy that tracks each read key, nested table, and array length
	independently. Nested tables that are frozen or already have a metatable (such as Flux nodes or class instances) stay
	untouched; passing a frozen root table throws. Dormant or lazy computed reads of absent keys do not re-run on writes
	to unrelated keys.

	```luau
	const state = Flux.store({ player = { hp = 100 } })
	state.player.hp = 90
	```

	[Open Documentation](https://flux.kohl.gg/guide/concepts/stores#creating-a-store)
	]]
	new = function<T>(initialState: T & {} & _Type.PlainTable<T>): T
		const state: any = initialState
		if type(state) ~= "table" then
			error(`Store initialState must be a table, got {Compat.typeof(state)}`, 2)
		end
		const raw = proxyToRaw[state] or state
		if table.isfrozen(raw) then
			error("Store initialState cannot be a frozen table", 2)
		end
		const existed = proxyCache[raw] ~= nil
		const proxy = createProxy(raw)
		if not existed and isPlainMutable(raw) then
			linkNestedProxies(raw, proxy, true)
		end
		return proxy
	end,
	-- Lets list mapping compare raw rows and create a row's proxy only when the row changed.
	_internal = table.freeze({
		rawOf = proxyToRaw,
		proxyOf = proxyCache,
		readRow = function(proxy: any, row: any): any
			return if isPlainMutable(row) then createProxy(row, proxy) else row
		end,
	}),
})
