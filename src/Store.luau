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

type Meta = { [string]: any }
const WEAK_V, NAN_KEY: any = { __mode = "v" }, table.freeze({})
const proxyCache: { [any]: any }, proxyToRaw: { [any]: { [any]: any } }, pruneHooked: { [any]: () -> () } =
	setmetatable({}, WEAK_V), setmetatable({}, { __mode = "k" }), setmetatable({}, { __mode = "k" })
const seenPool: { { [any]: any } }, keyScratchPool: { any } = {}, {}
local seenDepth, keyScratchDepth = 0, 0
local index: (any, any) -> any, newindex: (any, any, any) -> (), iter: (any) -> ...any, len: (any) -> number

const function toRaw(v: any): any
	return if type(v) == "table" then proxyToRaw[v] or v else v
end
const function isPlainMutable(v: any): boolean
	return type(v) == "table" and getmetatable(v) == nil and not table.isfrozen(v)
end
const function isArrayIdx(k: any, n: number): boolean
	return n > 0 and type(k) == "number" and k >= 1 and k <= n and k == math.floor(k)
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
		error(`Position must be a number, got {typeof(pos)}`, 3)
	elseif pos ~= math.floor(pos) or pos < 1 or pos > max then
		error(`Position {pos} out of range [1, {max}]`, 3)
	end
	return pos
end
const function isRootReachable(startProxy: any): boolean
	const meta = getmetatable(startProxy) :: Meta?
	if meta == nil or (not meta.root and (meta.parents == nil or next(meta.parents) == nil)) then
		return false
	elseif meta.root then
		return true
	end
	const seen: { [any]: boolean }, stack: { any } = { [startProxy] = true }, { startProxy }
	local top = 1
	while top > 0 do
		const cm = getmetatable(stack[top]) :: Meta?
		stack[top], top = nil, top - 1
		if cm and cm.parents then
			for pp in cm.parents do
				const pm = if not seen[pp] then getmetatable(pp) :: Meta? else nil
				if pm then
					if pm.root then
						return true
					end
					seen[pp], top, stack[top + 1] = true, top + 1, pp
				end
			end
		end
	end
	return false
end
const function linkParent(cp: any, pp: any)
	const cm, pm =
		if pp ~= nil and cp ~= pp then getmetatable(cp) :: Meta? else nil,
		if pp ~= nil then getmetatable(pp) :: Meta? else nil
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
const function destroyProxy(proxy: any, visited: { [any]: boolean }?)
	const target, seen = proxyToRaw[proxy], visited or {}
	if target == nil or seen[proxy] then
		return
	end
	seen[proxy] = true
	const meta = getmetatable(proxy) :: Meta
	if proxyCache[target] == proxy then
		proxyCache[target] = nil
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
				if cm.parents then
					cm.parents[proxy] = nil
				end
				if not isRootReachable(cp) then
					destroyProxy(cp, seen)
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
			destroyNode(n)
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
			pruneNode(nodes, key, node)
		end
	end)
end
const function createProxy<T>(target: T, parentProxy: any?): T
	const rawTarget: any = target
	const cached = proxyCache[rawTarget]
	if cached then
		if parentProxy ~= nil then
			linkParent(cached, parentProxy)
		else
			const cm = getmetatable(cached) :: Meta?
			if cm ~= nil and not cm.root then
				cm.root = true
				if getOwner() ~= nil then
					cleanup(cached)
				end
			end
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
		root = parentProxy == nil,
	}
	const proxy: any = setmetatable({}, meta)
	meta.proxy, proxyCache[rawTarget], proxyToRaw[proxy] = proxy, proxy, rawTarget
	register(proxy, destroyProxy :: any)
	if parentProxy ~= nil then
		linkParent(proxy, parentProxy)
	elseif getOwner() ~= nil then
		cleanup(proxy)
	end
	return proxy
end
const function teardownDisplaced(
	parentProxy: any,
	target: { [any]: any },
	displaced: any,
	retained: { [any]: boolean }?
)
	const dp = if type(displaced) == "table" then proxyCache[displaced] else nil
	if dp == nil or (retained ~= nil and retained[displaced]) then
		return
	elseif retained == nil then
		for _, v in target do
			if v == displaced then
				return
			end
		end
	end
	const pm, cm = getmetatable(parentProxy) :: Meta?, getmetatable(dp) :: Meta?
	const pCh: any = if pm ~= nil then pm.children else nil
	if pCh ~= nil then
		pCh[dp] = nil
	end
	if cm then
		if cm.parents then
			cm.parents[parentProxy] = nil
		end
		if not isRootReachable(dp) then
			destroyProxy(dp)
		end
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
		node, absent[key], nodes[key] = absent[key], nil, absent[key]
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
const function resyncIndices(meta: Meta, from: number, to: number, includeLen: boolean)
	const nodes, absent, target = meta.nodes, meta.absent, meta.target
	if next(nodes) ~= nil or (absent ~= nil and next(absent) ~= nil) then
		for i = from, to do
			if nodes[i] ~= nil or (absent ~= nil and absent[i] ~= nil) then
				setKeyValue(meta, i, target[i])
			end
		end
	end
	notifyTrackers(meta, includeLen)
end

@native
function index(proxy: any, key: any): any
	if key == nil or key ~= key then
		return nil
	end
	const meta: Meta = getmetatable(proxy)
	const value = rawget(meta.target, key)
	if isTracking() then
		const nodes = meta.nodes
		local node: any = nodes[key]
		if node == nil then
			const absent = meta.absent
			if value == nil and not isLiveTracking() then
				const map: { [any]: any } = absent or setmetatable({}, WEAK_V) :: any
				meta.absent, node = map, map[key] or newValue(nil)
				map[key] = node
				get(node)
				return nil
			end
			node = if absent ~= nil and absent[key] ~= nil then absent[key] else newValue(value)
			if absent ~= nil then
				absent[key] = nil
			end
			nodes[key] = node
		end
		if value == nil and pruneHooked[node] == nil and (isObserved(node) or isLiveTracking()) then
			hookUnobservedPrune(meta, key, node)
		end
		get(node)
	end
	if isPlainMutable(value) then
		const cached = proxyCache[value]
		if cached ~= nil then
			if meta.children == nil or not meta.children[cached] then
				linkParent(cached, proxy)
			end
			return cached
		end
		return createProxy(value, proxy)
	end
	return value
end
@native
function newindex(proxy: any, key: any, newVal: any)
	const meta: Meta = getmetatable(proxy)
	const target, isNewTable = meta.target, type(newVal) == "table"
	const rawValue, oldValue = if isNewTable then proxyToRaw[newVal] or newVal else newVal, rawget(target, key)
	if oldValue == rawValue or (oldValue ~= oldValue and rawValue ~= rawValue) then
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
		linkIfProxied(rawValue, proxy)
	end
	if type(oldValue) == "table" and oldValue ~= rawValue then
		teardownDisplaced(proxy, target, oldValue)
	end
	setKeyValue(meta, key, rawValue)
	notifyTrackers(meta, checkLen and #target ~= oldLen)
end
const function nextProxy(meta: Meta, k: any): (any, any)
	const key, value = next(meta.target, k)
	return key, if isPlainMutable(value) then createProxy(value, meta.proxy) else value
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
Tears down a store and all of its nested proxies. Disposes their per-key nodes via
[`Flux.dispose`](https://flux.kohl.gg/api/Flux#dispose) and leaves the raw backing table intact.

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
		linkIfProxied(rv, proxy)
		resyncIndices(getmetatable(proxy), pos, math.max(#target, prevLen + 1), true)
	end
) :: (<T>(proxy: { T }, value: T) -> ()) & (<T>(proxy: { T }, pos: number, value: T) -> ())
--[[
Removes and returns the element at `pos` (defaults to the last element) from a store array and notifies length and
index observers.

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
	if not target then
		table.insert(proxy, to, table.remove(proxy, from) :: T)
		return
	end
	const length = #target
	validatePos(from, length)
	validatePos(to, length)
	if from ~= to then
		table.insert(target, to, table.remove(target, from))
		resyncIndices(getmetatable(proxy :: any), math.min(from, to), math.max(from, to), false)
	end
end

-- A shared target can only represent one incoming snapshot. Replace the
-- second edge when its snapshot diverges, even in an unproxied subtree.
const function canReuse(target: any, incoming: any, seen: { [any]: any }): boolean
	return isPlainMutable(target) and (seen[target] == nil or seen[target] == incoming)
end
local reconcileTable: (any?, { [any]: any }, { [any]: any }, string?, { [any]: any }) -> ()
@native
const function reconcileLeaf(
	proxy: any?,
	meta: Meta?,
	target: { [any]: any },
	key: any,
	rawNew: any,
	rk: string?,
	seen: { [any]: any }
): boolean
	const oldValue = rawget(target, key)
	if oldValue == rawNew or (oldValue ~= oldValue and rawNew ~= rawNew) then
		return false
	elseif canReuse(oldValue, rawNew, seen) and isPlainMutable(rawNew) then
		reconcileTable(proxyCache[oldValue], oldValue, rawNew, rk, seen)
		return false
	end
	rawset(target, key, rawNew)
	if proxy ~= nil then
		if type(oldValue) == "table" then
			teardownDisplaced(proxy, target, oldValue)
		end
		linkIfProxied(rawNew, proxy)
		setKeyValue(meta :: Meta, key, rawNew)
	else
		destroyOrphan(oldValue)
	end
	return true
end
@native
const function reconcilePrefixInPlace(
	target: { [any]: any },
	newData: { [any]: any },
	rk: string,
	span: number,
	seenKeys: { [any]: boolean },
	seen: { [any]: any }
): number
	for i = 1, span do
		const oldEl, rawNew = rawget(target, i), toRaw(rawget(newData, i))
		const sameRef = oldEl == rawNew
		const canInPlace = not sameRef and canReuse(oldEl, rawNew, seen) and isPlainMutable(rawNew)
		const ko = if type(oldEl) == "table" then rawget(oldEl, rk) else nil
		if not sameRef and not (canInPlace and ko ~= nil and ko == rawget(rawNew, rk)) then
			return i
		end
		if ko ~= nil then
			const ks = if ko ~= ko then NAN_KEY else ko
			if seenKeys[ks] then
				return i
			end
			seenKeys[ks] = true
		end
		if canInPlace then
			reconcileTable(proxyCache[oldEl], oldEl, rawNew, rk, seen)
		end
	end
	return span + 1
end
@native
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
		const el = rawget(target, i)
		if i >= splitAt and el ~= nil then
			oldElems[i] = el
		end
		if type(el) == "table" then
			if i < splitAt then
				matched[el] = true
			end
			const k = rawget(el, rk)
			if k ~= nil then
				oldByKey[if k ~= k then NAN_KEY else k] = el
			end
		end
	end
end
@native
const function teardownUnmatched(
	proxy: any?,
	target: { [any]: any },
	splitAt: number,
	span: number,
	oldElems: { [number]: any },
	matched: { [any]: boolean },
	retained: { [any]: boolean }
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
		end
		if not hasRetained then
			hasRetained = true
			for _, v in target do
				if type(v) == "table" then
					retained[v] = true
				end
			end
		end
		teardownDisplaced(proxy, target, el, retained)
	end
end
@native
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
		table.clear(seenKeys)
		keyScratchDepth -= 1
		return span, false
	end
	indexOldElements(target, rk, splitAt, span, oldElems, oldByKey, matched)
	for i = splitAt, span do
		const rawNew = toRaw(rawget(newData, i))
		local placed = rawNew
		if isPlainMutable(rawNew) then
			const k = rawget(rawNew, rk)
			local reuse: any = nil
			if k ~= nil then
				const ks = if k ~= k then NAN_KEY else k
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
			if reuse ~= nil and ((k ~= nil and matched[reuse]) or canReuse(reuse, rawNew, seen)) then
				matched[reuse], placed = true, reuse
				if reuse ~= rawNew then
					reconcileTable(proxyCache[reuse], reuse, rawNew, rk, seen)
				end
			end
		end
		if rawget(target, i) ~= placed then
			structural = true
			rawset(target, i, placed)
			if proxy ~= nil then
				if placed == rawNew then
					linkIfProxied(placed, proxy)
				end
				setKeyValue(meta :: Meta, i, placed)
			end
		end
	end
	teardownUnmatched(proxy, target, splitAt, span, oldElems, matched, retained)
	clearScratch(sc)
	keyScratchDepth -= 1
	return span, structural
end
@native
function reconcileTable(proxy: any?, target: { [any]: any }, newData: { [any]: any }, rk: string?, seen: { [any]: any })
	if seen[target] then
		return
	end
	seen[target] = newData
	const meta: Meta? = if proxy ~= nil then getmetatable(proxy) :: Meta else nil
	const lenTracker = if meta ~= nil then meta.lenTracker else nil
	const oldLen = if lenTracker ~= nil then #target else 0
	local structural, arrayLen = false, 0
	if rawget(target, 1) ~= nil or rawget(newData, 1) ~= nil then
		if rk ~= nil then
			arrayLen, structural = reconcileArrayKeyed(proxy, meta, target, newData, rk, seen)
		elseif proxy ~= nil then
			arrayLen = math.max(#target, #newData)
			for i = 1, arrayLen do
				structural = reconcileLeaf(proxy, meta, target, i, toRaw(rawget(newData, i)), nil, seen) or structural
			end
		end
	end
	for key, newVal in newData do
		if not isArrayIdx(key, arrayLen) and rawget(target, key) ~= newVal then
			structural = reconcileLeaf(proxy, meta, target, key, toRaw(newVal), rk, seen) or structural
		end
	end
	for key in target do
		if not isArrayIdx(key, arrayLen) and rawget(newData, key) == nil then
			structural = true
			reconcileLeaf(proxy, meta, target, key, nil, rk, seen)
		end
	end
	if structural and meta ~= nil then
		notifyTrackers(meta, lenTracker ~= nil and #target ~= oldLen)
	end
end
--[[
Diffs `newData` into `proxy` in place so only changed leaf nodes fire and unchanged nested proxies stay intact. Pass
`key` to match array elements by `element[key]` instead of array index.

[Open Documentation](https://flux.kohl.gg/guide/concepts/stores#reconciling-snapshots)
]]
function Store.reconcile<T>(proxy: T & {}, newData: T, key: string?): T
	const target = proxyToRaw[proxy]
	assert(target ~= nil, "Store.reconcile expects a store proxy")
	assert(type(newData) == "table", "Store.reconcile newData must be a table")
	seenDepth += 1
	const seen, prevKeyDepth = seenPool[seenDepth] or {}, keyScratchDepth
	seenPool[seenDepth] = seen
	const ok, err = (pcall :: (...any) -> (boolean, any))(reconcileTable, proxy, target, toRaw(newData), key, seen)
	while keyScratchDepth > prevKeyDepth do
		clearScratch(keyScratchPool[keyScratchDepth])
		keyScratchDepth -= 1
	end
	table.clear(seen)
	seenDepth -= 1
	if not ok then
		error(err, 0)
	end
	return proxy
end
return table.freeze({
	Store = table.freeze(Store),
	--[[
	Wraps a plain table in a deep reactive proxy that tracks each read key, nested table, and array length
	independently. Values that already have a metatable (such as Flux nodes or class instances) stay untouched, and
	dormant or lazy computed reads of absent keys do not re-run on writes to unrelated keys.

	```luau
	const state = Flux.store({ player = { hp = 100 } })
	state.player.hp = 90
	```

	[Open Documentation](https://flux.kohl.gg/guide/concepts/stores#creating-a-store)
	]]
	new = function<T>(initialState: T & {} & _Type.PlainTable<T>): T
		const state: any = initialState
		assert(type(state) == "table", "Store initialState must be a table")
		return createProxy(proxyToRaw[state] or state)
	end,
})
