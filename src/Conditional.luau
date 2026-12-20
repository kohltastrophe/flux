--!strict
--!optimize 2
--[[
Control flow, list mapping, and keyed selection helpers (`show`, `showKeyed`, `switch`, `presence`, `pick`, `fallback`,
`forValue`, `forKey`, `forIndex`, `selector`).

```luau
Flux.show(loggedIn, function() return Profile {} end, function() return SignIn {} end)
```

[Open Documentation](https://flux.kohl.gg/guide/concepts/conditionals)
]]

const Compat, Graph = require("./Compat"), require("./Graph")
const Type = require("./Type")
const compatTypeof, warn, gi = Compat.typeof, Compat.warn, Graph._internal
const computed, dispose, effect, newValue, raw, read, untrack, scope, isTracking =
	Graph.computed,
	Graph.dispose,
	Graph.effect,
	Graph.signal,
	Graph.raw,
	Graph.read,
	Graph.untrack,
	Graph.scope,
	Graph.isTracking
const set, nodePeek, destroyNode, signalGet, signalSet, isRawStale, isolate, kindOf, isStale, setSignalSilent, destroyRowsBatch, disposePlainSignals, createSelectorNode, getRawSignal, setRawSignal, evictRawSignal, pruneRawSignal, flatArrays, setIndexSignal, setIndexSignals, mountKeyedRow, fastSelectorGet, wrapReadOnlySignal, resolveRawNode =
	gi.Node.set,
	gi.Node.peek,
	gi.Node.Destroy,
	gi.signalGet,
	gi.signalSet,
	gi.isRawStale,
	gi.isolate,
	gi.kindOf,
	gi.isStale,
	gi.setSignalSilent,
	gi.destroyRowsBatch,
	gi.disposePlainSignals,
	gi.createSelectorNode,
	gi.getRawSignal,
	gi.setRawSignal,
	gi.evictRawSignal,
	gi.pruneRawSignal,
	gi.flatArrays,
	gi.setIndexSignal,
	gi.setIndexSignals,
	gi.mountKeyedRow,
	gi.fastSelectorGet,
	gi.wrapReadOnlySignal,
	gi.resolveRawNode
--- @ignore
type Node<T> = Graph.Node<T>
--- @ignore
type function listEntry(src: type, wantKey: boolean): type
	const fallback = if wantKey then types.number else types.unknown
	const parts: { type } = {}
	const function add(x: type)
		if x:is("union") then
			for _, c in x:components() do
				add(c)
			end
		elseif not table.find(parts, x) then
			table.insert(parts, x)
		end
	end
	const function retOf(fn: type): type
		const h = fn:returns().head
		return if h and h[1] then h[1] else types.singleton(nil)
	end
	const function unwrapNode(t: type): type?
		const g = if t:is("table") then t:readproperty(types.singleton("get")) else nil
		return if g and g:is("function") and t:readproperty(types.singleton("peek")) then retOf(g) else nil
	end
	const function collect(cur: type)
		if cur:is("any") then
			add(types.any)
		elseif cur:is("nil") then
			return
		elseif cur:is("function") then
			collect(retOf(cur))
		elseif cur:is("union") then
			for _, c in cur:components() do
				collect(c)
			end
		elseif cur:is("intersection") then
			for _, c in cur:components() do
				const n = unwrapNode(c)
				if n then
					collect(n)
					return
				end
			end
			for _, c in cur:components() do
				collect(c)
			end
		elseif cur:is("table") then
			const n = unwrapNode(cur)
			if n then
				collect(n)
				return
			end
			const idx = cur:indexer()
			if idx then
				add(if wantKey then idx.index else idx.readresult)
			end
			for k, prop in cur:properties() do
				if wantKey then
					add(k)
				else
					const v = prop.read or prop.write
					if v then
						add(v)
					end
				end
			end
		end
	end
	collect(src)
	if #parts == 0 then
		return fallback
	elseif #parts == 1 then
		return parts[1]
	end
	return types.unionof(table.unpack(parts))
end
--- @ignore
type function ListKey(src: type): type
	return listEntry(src, true)
end
--- @ignore
type function ListItem(src: type): type
	return listEntry(src, false)
end
--- @ignore
type function CheckListSource(src: type): type
	const function retOf(fn: type): type
		const h = fn:returns().head
		return if h and h[1] then h[1] else types.singleton(nil)
	end
	const function unwrapNode(t: type): type?
		const g = if t:is("table") then t:readproperty(types.singleton("get")) else nil
		return if g and g:is("function") and t:readproperty(types.singleton("peek")) then retOf(g) else nil
	end
	const function checkValue(cur: type): boolean
		if cur:is("any") or cur:is("unknown") or cur:is("nil") or cur:is("never") then
			return true
		elseif cur:is("table") then
			const n = unwrapNode(cur)
			if n then
				return checkValue(n)
			end
			return true
		elseif cur:is("union") then
			local hasNonNil = false
			for _, c in cur:components() do
				if not c:is("nil") then
					hasNonNil = true
					if not checkValue(c) then
						return false
					end
				end
			end
			return hasNonNil
		elseif cur:is("intersection") then
			for _, c in cur:components() do
				const n = unwrapNode(c)
				if n then
					return checkValue(n)
				end
			end
			for _, c in cur:components() do
				if checkValue(c) then
					return true
				end
			end
			return false
		end
		return false
	end
	const function checkSource(cur: type): boolean
		if cur:is("any") or cur:is("unknown") or cur:is("nil") then
			return true
		elseif cur:is("function") then
			return checkValue(retOf(cur))
		elseif cur:is("table") then
			const n = unwrapNode(cur)
			if n then
				return checkValue(n)
			end
			return true
		elseif cur:is("union") then
			local hasNonNil = false
			for _, c in cur:components() do
				if not c:is("nil") then
					hasNonNil = true
					if not checkSource(c) then
						return false
					end
				end
			end
			return hasNonNil
		elseif cur:is("intersection") then
			for _, c in cur:components() do
				const n = unwrapNode(c)
				if n then
					return checkValue(n)
				end
			end
			for _, c in cur:components() do
				if checkSource(c) then
					return true
				end
			end
			return false
		end
		return false
	end
	return if checkSource(src) then types.unknown else types.never
end
-- MapperRow array slots: [1]=node [2]=item [3]=mapped [4]=gen [5]=held [6]=val [7]=key [8]=flags
--- @ignore
type MapperRow = { any }
const R_NODE, R_ITEM, R_MAPPED, R_GEN, R_HELD, R_VAL, R_KEY, R_FLAGS = 1, 2, 3, 4, 5, 6, 7, 8
--- @ignore
type SelectorData = { [any]: any }
--[[
Unique sentinel key type of `Flux.otherwise` used for catch-all branches in `Flux.switch`.

[Open Documentation](https://flux.kohl.gg/guide/concepts/conditionals#a-catch-all-branch)
]]
export type Otherwise = { read __fluxOtherwise: true }
const OTHERWISE: Otherwise, UNSET, NAN_KEY: any, NIL_KEY: any =
	table.freeze({ __fluxOtherwise = true :: true }),
	table.freeze({}),
	table.freeze({ type = "NaNKey" }),
	table.freeze({ type = "NilKey" })
const ITER_PROXY_MT = {
	__iter = function(self: any)
		return self[1], self[2], self[3]
	end,
}
local nextFlatId = 0

const function dropNode(n: any): nil
	if n ~= nil then
		destroyNode(n)
	end
	return nil
end
const function disposeExtra(item: any)
	if kindOf(item) == "Instance" then
		dispose(item)
	end
end
const function mountBranch(fn: any, a: any?, b: any?, c: any?): (boolean, any, any)
	const ok, branch, res = (pcall :: (...any) -> (boolean, any, any))(isolate, scope, function(): any
		return fn(a, b, c)
	end)
	return ok, branch, if ok then res else nil
end
const function showSelect(v: any, c: any, f: any, keyed: any): (any, any)
	return (if keyed then v else not not v), if v then c else f
end
const function switchSelect(v: any, map: { [any]: any }): (any, any)
	const f = map[v]
	return if f == nil and map[OTHERWISE] ~= nil then OTHERWISE else v, if f == nil then map[OTHERWISE] else f
end
@native
const function keyToSlot(k: any): any
	return if k == nil then NIL_KEY elseif rawequal(k, k) then k else NAN_KEY
end
const function wireDriver(output: Node<any>, driver: Node<any>, onClean: () -> (), label: string): Node<any>
	local cleaned = false
	const function teardown()
		if cleaned then
			return
		end
		cleaned = true
		driver:Destroy()
		onClean()
		output:Destroy()
	end
	driver:onDestroy(teardown)
	output:onDestroy(teardown)
	const okPeek, peekErr = (pcall :: (any, any) -> (boolean, any))(nodePeek, driver)
	if not okPeek then
		warn(`[Flux] {label} branch error: {tostring(peekErr)}`)
	end
	return wrapReadOnlySignal(output)
end
const function mount(
	source: any,
	selectBranch: (any, any, any, any) -> (any, any),
	argA: any,
	argB: any,
	argC: any
): Node<any>
	const isSwitch = selectBranch == switchSelect
	local activeKey: any, activeBranch: Node<any>?, lastValid: any, destroyed = UNSET, nil, nil, false
	local pendingKey: any, pendingValue: any, pendingFactory: any = nil, nil, nil
	const output = newValue(nil :: any)
	const function valueOf()
		const cur = read(source)
		const key = selectBranch(cur, argA, argB, argC)
		if if isSwitch then rawequal(keyToSlot(key), keyToSlot(activeKey)) else gi.sameValue(key, activeKey) then
			lastValid = cur
			return cur
		end
		return lastValid
	end
	const function switchBranch()
		activeBranch = dropNode(activeBranch)
		if destroyed then
			return
		end
		activeKey, lastValid = pendingKey, pendingValue
		if pendingFactory == nil then
			set(output, nil)
			return
		end
		const ok, branch, res = mountBranch(pendingFactory, valueOf)
		if destroyed then
			if ok then
				dropNode(branch)
			end
		elseif ok then
			activeBranch = branch
			set(output, res)
		else
			set(output, nil)
			activeKey = UNSET
			error(branch, 0)
		end
	end
	const driver = effect(function()
		const value = read(source)
		const key, factory = selectBranch(value, argA, argB, argC)
		if if isSwitch then rawequal(keyToSlot(key), keyToSlot(activeKey)) else gi.sameValue(key, activeKey) then
			lastValid = value
			return
		end
		pendingKey, pendingValue, pendingFactory = key, value, factory
		untrack(switchBranch)
	end)
	return wireDriver(output, driver, function()
		destroyed, activeBranch = true, dropNode(activeBranch)
	end, "conditional")
end
--- @ignore
type function SwitchReturn(map: type, keyType: type): type
	if not map:is("table") then
		error("Flux.switch expects a table of branch functions")
	end
	const function isOtherwiseKey(k: type): boolean
		return k:is("table") and k:readproperty(types.singleton("__fluxOtherwise")) ~= nil
	end
	const function isExternSubtype(sub: type, base: type): boolean
		if not sub:is("extern") or not base:is("extern") then
			return false
		end
		local cur: type? = sub
		while cur and cur:is("extern") do
			if cur == base then
				return true
			end
			cur = cur:readparent()
		end
		return false
	end
	const function isBooleanSingleton(t: type): boolean
		if not t:is("singleton") then
			return false
		end
		const v = t:value()
		return v == true or v == false
	end
	const function isStringSingleton(t: type): boolean
		if not t:is("singleton") then
			return false
		end
		const v = t:value()
		return v ~= nil and v ~= true and v ~= false
	end
	const function matchesTarget(k: type, target: type): boolean
		return k == target
			or (target:is("string") and isStringSingleton(k))
			or (target:is("boolean") and isBooleanSingleton(k))
			or isExternSubtype(k, target)
	end
	const function isSubtype(sub: type, sup: type): boolean
		if sup:is("any") or sup:is("unknown") or sub:is("any") or sub:is("never") or sub == sup then
			return true
		elseif sub:is("union") then
			for _, c in sub:components() do
				if not isSubtype(c, sup) then
					return false
				end
			end
			return true
		elseif sup:is("union") then
			for _, c in sup:components() do
				if isSubtype(sub, c) then
					return true
				end
			end
			return false
		end
		return matchesTarget(sub, sup)
	end
	const function isGetterParamCompatible(p: type, expectedVal: type): boolean
		if p:is("any") or p:is("unknown") or p:is("generic") then
			return true
		elseif p:is("union") then
			for _, c in p:components() do
				if isGetterParamCompatible(c, expectedVal) then
					return true
				end
			end
			return false
		elseif p:is("function") then
			const rh = p:returns().head
			const ret = if rh and rh[1] then rh[1] else types.singleton(nil)
			return ret:is("generic") or isSubtype(expectedVal, ret)
		end
		return false
	end
	const function flattenUnion(t: type, out: { type })
		if t:is("union") then
			for _, c in t:components() do
				flattenUnion(c, out)
			end
		else
			table.insert(out, t)
		end
	end
	const keyArms: { type } = {}
	flattenUnion(keyType, keyArms)
	const function keyAllowed(k: type): boolean
		if keyType:is("any") or keyType:is("unknown") then
			return true
		elseif isOtherwiseKey(k) or matchesTarget(k, keyType) then
			return true
		end
		for _, p in keyArms do
			if p:is("any") or p:is("unknown") or matchesTarget(k, p) then
				return true
			end
		end
		return false
	end
	const parts: { type } = {}
	local hasOtherwise = false
	const function addRet(fn: type, expectedVal: type)
		if fn:is("function") then
			const ph = fn:parameters().head
			if ph and ph[1] and not isGetterParamCompatible(ph[1], expectedVal) then
				error("Flux.switch branch parameter must accept () -> source value")
			end
			const h = fn:returns().head
			const r = if h and h[1] then h[1] else types.singleton(nil)
			if not table.find(parts, r) then
				table.insert(parts, r)
			end
		elseif fn:is("union") then
			for _, p in fn:components() do
				addRet(p, expectedVal)
			end
		elseif fn:is("any") then
			if not table.find(parts, types.any) then
				table.insert(parts, types.any)
			end
		else
			error("Flux.switch branch must be a function")
		end
	end
	for k, prop in map:properties() do
		if not keyAllowed(k) then
			error("Flux.switch key '" .. tostring(k:value()) .. "' is not a valid case for source type")
		end
		const v = prop.read or prop.write
		if v then
			addRet(v, k)
		end
	end
	local hasTrue, hasFalse = false, false
	const function trackBoolKey(k: type)
		if k:is("boolean") then
			hasTrue, hasFalse = true, true
		elseif isBooleanSingleton(k) then
			if k:value() == true then
				hasTrue = true
			else
				hasFalse = true
			end
		end
	end
	const idx = map:indexer()
	if idx then
		const ikArms: { type } = {}
		flattenUnion(idx.index, ikArms)
		for _, p in ikArms do
			if isOtherwiseKey(p) then
				hasOtherwise = true
			elseif not keyAllowed(p) then
				error("Flux.switch indexer key is not a valid case for source type")
			else
				trackBoolKey(p)
			end
		end
		addRet(idx.readresult, keyType)
	end
	if #parts == 0 then
		return types.singleton(nil)
	end
	local exhaustive = hasOtherwise
	if not exhaustive then
		if #keyArms > 0 then
			exhaustive = true
			for _, arm in keyArms do
				const covered = (isStringSingleton(arm) and map:readproperty(arm) ~= nil)
					or (arm:is("boolean") and hasTrue and hasFalse)
					or (isBooleanSingleton(arm) and if arm:value() == true then hasTrue else hasFalse)
				if not covered then
					exhaustive = false
					break
				end
			end
		end
	end
	const out = if #parts == 1 then parts[1] else types.unionof(table.unpack(parts))
	return if exhaustive then out else types.optional(out)
end

--[[
Mounts the branch factory matching `source`'s current value in its own child
[scope](https://flux.kohl.gg/guide/concepts/scopes). Use `[Flux.otherwise]` in `map` as a catch-all branch for
unmatched values. Only `Flux.new` and scope-owned instances are destroyed automatically when branches switch, so
borrowed instances stay intact; register raw `Instance.new` returns with `Flux.cleanup` or create them with `Flux.new`.

[Open Documentation](https://flux.kohl.gg/guide/concepts/conditionals#switching-between-many-branches)
]]
const function switch<S>(source: S)
	return function<M>(map: M): Node<SwitchReturn<M, Graph.Unwrap<S>>>
		return mount(source, switchSelect, map, nil, nil) :: any
	end
end

--[[
Mounts `component(exiting, done, value)` while `condition` is truthy and keeps it mounted while `exiting()` is `true`
until `done()` runs. `value()` returns the latest truthy value of `condition` and holds the last truthy value while
exiting. If `condition` turns truthy again before `done()` runs, `exiting` flips back to `false` without remounting.
Only `Flux.new` and scope-owned instances are destroyed automatically on unmount; register raw `Instance.new` returns
with `Flux.cleanup` or create them with `Flux.new`.

[Open Documentation](https://flux.kohl.gg/guide/concepts/conditionals#animating-exits-with-presence)
]]
const function presence<C, T>(
	condition: C,
	component: (
		exiting: () -> boolean,
		done: () -> (),
		value: () -> Type.Truthy<Graph.Unwrap<C>>
	) -> T
): Node<T?>
	const output: any, finished = newValue(nil), newValue(0)
	local branch: Node<any>?, exiting: Graph.State<boolean>?, lastValid: any = nil, nil, nil
	local handled, destroyed, pendingPresent, pendingFinishes = 0, false, nil :: any, 0
	const function valueOf(): any
		const cur = read(condition)
		if cur then
			lastValid = cur
			return cur
		end
		return lastValid
	end
	const function stepPresence()
		const present, finishes, current, leaving = pendingPresent, pendingFinishes, branch, exiting
		if present then
			lastValid, handled = present, finishes
			if current == nil then
				const exit = newValue(false)
				const ok, mounted, res = mountBranch(component, exit, function()
					if exiting == exit and exit:peek() then
						set(finished, finished:peek() + 1)
					end
				end, valueOf)
				if destroyed or not ok then
					destroyNode(exit)
					if destroyed then
						if ok then
							dropNode(mounted)
						end
						return
					end
					set(output, nil)
					error(mounted, 0)
				end
				branch, exiting = mounted, exit
				set(output, res)
			elseif leaving ~= nil and leaving:peek() then
				set(leaving, false)
			end
		elseif current ~= nil and leaving ~= nil then
			if not leaving:peek() then
				handled = finishes
				set(leaving, true)
			elseif finishes ~= handled then
				branch, exiting, lastValid = nil, nil, nil
				destroyNode(current)
				destroyNode(leaving)
				set(output, nil)
			end
		end
	end
	const driver = effect(function()
		const present, finishes = read(condition), signalGet(finished)
		if present and branch ~= nil and (exiting == nil or not exiting:peek()) then
			lastValid, handled = present, finishes
			return
		elseif not present and (branch == nil or exiting == nil) then
			return
		end
		pendingPresent, pendingFinishes = present, finishes
		untrack(stepPresence)
	end)
	return wireDriver(output, driver, function()
		destroyed, lastValid, exiting, branch = true, nil, dropNode(exiting), dropNode(branch)
		destroyNode(finished)
	end, "presence")
end
--[[
Derives a [node](https://flux.kohl.gg/guide/concepts/signals) that returns `whenTrue` while `condition` is truthy and
`whenFalse` otherwise. Reads only the active branch and creates no branch scope.

[Open Documentation](https://flux.kohl.gg/guide/concepts/conditionals#picking-between-values)
]]
const pick = function(condition: unknown, whenTrue: any, whenFalse: any?): Node<any>
	return computed(function(): any
		return if read(condition) then read(whenTrue) else read(whenFalse)
	end)
end :: (<A, B>(condition: unknown, whenTrue: A, whenFalse: B) -> Node<Graph.Unwrap<A> | Graph.Unwrap<B>>) & (<A>(condition: unknown, whenTrue: A) -> Node<Graph.Unwrap<A>?>)

--[[
Derives a [node](https://flux.kohl.gg/guide/concepts/signals) that returns `value` when non-`nil`, or `default` when
`value` is `nil`. Preserves `false` instead of replacing it like `or`.

[Open Documentation](https://flux.kohl.gg/guide/concepts/conditionals#defaulting-a-nil-value)
]]
const function fallback<V, D>(value: V, default: D): Node<Type.NonNil<Graph.Unwrap<V>> | Graph.Unwrap<D>>
	return computed(function(): any
		const c = read(value)
		return if c == nil then read(default) else c
	end)
end
@native
const function writeDenseOut(
	out: { any }?,
	prev: { any }?,
	prevCount: number,
	len: number,
	matchedPrefix: number,
	dense: boolean,
	clonedPrev: boolean,
	idx: number,
	mappedVal: any,
	unchanged: boolean
): ({ any }?, number, boolean)
	if unchanged and clonedPrev then
		return out, matchedPrefix, clonedPrev
	elseif out ~= nil then
		out[idx] = mappedVal
		return out, matchedPrefix, clonedPrev
	elseif prev ~= nil and idx == matchedPrefix + 1 and idx <= prevCount and prev[idx] == mappedVal then
		return nil, idx, false
	end
	const canClone = dense and prev ~= nil and len == prevCount
	const created: { any } = if canClone then table.clone(prev :: { any }) else table.create(len)
	if canClone then
		created[idx] = mappedVal
		return created, matchedPrefix, true
	elseif matchedPrefix > 0 and prev ~= nil then
		table.move(prev, 1, matchedPrefix, 1, created)
	end
	created[idx] = mappedVal
	return created, matchedPrefix, false
end

const function createMapper(
	list: any,
	mapFn: any,
	keyedByValue: boolean,
	keyOf: ((any) -> any)?,
	fallbackFn: any?
): Node<any>
	const map: (any, any) -> any = mapFn
	if type(mapFn) ~= "function" then
		const name = if keyOf ~= nil then "Flux.forKey" elseif keyedByValue then "Flux.forValue" else "Flux.forIndex"
		error(`{name}: mapFn must be a function, got {compatTypeof(mapFn)}`, 3)
	end
	if fallbackFn ~= nil and type(fallbackFn) ~= "function" then
		const name = if keyOf ~= nil then "Flux.forKey" elseif keyedByValue then "Flux.forValue" else "Flux.forIndex"
		error(`{name}: fallback must be a function, got {compatTypeof(fallbackFn)}`, 3)
	end
	const emptyFn: (() -> any)?, hasItems, rows: { [any]: MapperRow } = fallbackFn, keyOf ~= nil, {}
	local gen, cacheN, rebuildAborted, destroyed = 0, 0, false, false
	local fallbackOwner: Node<any>?, fallbackItem: any, fallbackOut: { any }? = nil, nil, nil
	local lastOut: { any }?, lastOutCount, lastRows: { MapperRow }?, lastFlatId: number? = nil, -1, nil, nil
	local curList: any, curOut: { any }?, curRows: { MapperRow }?, curMatched, curSeen, curAdded, curLen, curAllInst, curDense, curDenseArr =
		nil, nil, nil, 0, 0, 0, 0, true, true, false
	const dirtyIdxBuf: { any } = {}
	local dirtyIdxN = 0
	const function flushDirtyIdx()
		if dirtyIdxN > 0 then
			const n = dirtyIdxN
			dirtyIdxN = 0
			setIndexSignals(dirtyIdxBuf, n)
			table.clear(dirtyIdxBuf)
		end
	end
	const function clearFallback()
		if fallbackOwner ~= nil then
			const o, it = fallbackOwner, fallbackItem
			fallbackOwner, fallbackItem, fallbackOut = nil, nil, nil
			destroyNode(o)
			disposeExtra(it)
		end
	end
	const function renderFallback(): { any }
		lastOut, lastOutCount, lastFlatId = nil, -1, nil
		if fallbackOwner == nil then
			const ok, branch, mapped = mountBranch(emptyFn)
			if destroyed then
				if ok then
					dropNode(branch)
					disposeExtra(mapped)
				end
				return {}
			elseif not ok then
				error(branch, 0)
			end
			fallbackOwner, fallbackItem, fallbackOut = branch, mapped, if mapped == nil then {} else { mapped }
		end
		return fallbackOut :: { any }
	end
	const function mountNewRow(key: any, index: any, value: any, held: any, curGen: number): (boolean, any, MapperRow?)
		const ok, mapped, node, itemNode, owned = mountKeyedRow(held, value, hasItems, keyedByValue, index, map)
		if destroyed or not ok then
			destroyNode(node)
			dropNode(itemNode)
			if destroyed then
				if ok then
					disposeExtra(mapped)
				end
				return true, nil, nil
			end
			error(mapped, 0)
		end
		const flags = if owned then 2 elseif mapped ~= nil and kindOf(mapped) == "Instance" then 1 else 0
		const createdRow: MapperRow = { node, itemNode, mapped, curGen, held, value, key, flags }
		rows[key], curAdded = createdRow, curAdded + 1
		return false, mapped, createdRow
	end
	@native
	const function buildLoop(): boolean
		const current, curGen, prev, prevCount, len = curList :: { [any]: any }, gen, lastOut, lastOutCount, curLen
		local prevRows = lastRows
		local matchedPrefix, seen, out, allInst, dense = 0, 0, nil :: { any }?, true, true
		if (keyOf ~= nil or keyedByValue) and curDenseArr then
			const keyFn = keyOf
			if prevRows == nil then
				prevRows = table.create(len) :: { MapperRow }
				lastRows = prevRows
			end
			const pRows = prevRows :: { MapperRow }
			local clonedPrev = false
			if keyFn == nil then
				for index = 1, len do
					const value = current[index]
					if value == nil then
						warn("[Flux] forValue: nil item skipped; use Flux.forIndex for sparse lists")
						pRows[index] = nil :: any
						if out ~= nil then
							(out :: { any })[index] = nil
						end
						dense = false
						continue
					end
					const cand = pRows[index]
					if cand ~= nil and cand[R_GEN] ~= curGen and rawequal(cand[R_VAL], value) then
						cand[R_GEN], seen = curGen, seen + 1
						if cand[R_FLAGS] == 0 then
							allInst = false
						end
						if out ~= nil then
							if not clonedPrev then
								(out :: { any })[index] = cand[R_MAPPED]
							end
						elseif
							prev ~= nil
							and index == matchedPrefix + 1
							and index <= prevCount
							and prev[index] == cand[R_MAPPED]
						then
							matchedPrefix = index
						else
							out, matchedPrefix, clonedPrev = writeDenseOut(
								out,
								prev,
								prevCount,
								len,
								matchedPrefix,
								dense,
								clonedPrev,
								index,
								cand[R_MAPPED],
								true
							)
						end
						continue
					end
					local row: MapperRow? = rows[value]
					local key: any = value
					if row == nil and type(value) == "number" and value ~= value then
						key = NAN_KEY
						row = rows[NAN_KEY]
					end
					local mapped: any
					if row ~= nil then
						if row[R_GEN] == curGen then
							warn(
								"[Flux] forValue: duplicate values share one mapped instance (the value is the cache key); use Flux.forIndex"
							)
							dense = false
						else
							row[R_GEN], seen = curGen, seen + 1
						end
						if row[R_HELD] ~= index then
							row[R_HELD] = index
							dirtyIdxN += 2
							dirtyIdxBuf[dirtyIdxN - 1], dirtyIdxBuf[dirtyIdxN] = row[R_NODE], index
						end
						mapped = row[R_MAPPED]
					else
						if dirtyIdxN > 0 then
							flushDirtyIdx()
						end
						seen += 1
						const aborted, built, createdRow = mountNewRow(key, index, value, index, curGen)
						if aborted then
							curMatched, curSeen, curOut, curRows, curAllInst, curDense =
								matchedPrefix, seen, out, pRows, allInst, dense
							return true
						end
						mapped, row = built, createdRow
					end
					const rowObj = row :: MapperRow
					pRows[index] = rowObj
					if rowObj[R_FLAGS] == 0 then
						allInst = false
					end
					if index ~= seen then
						dense = false
					end
					if out ~= nil then
						(out :: { any })[index] = mapped
					elseif
						prev ~= nil
						and index == matchedPrefix + 1
						and index <= prevCount
						and prev[index] == mapped
					then
						matchedPrefix = index
					else
						out, matchedPrefix, clonedPrev = writeDenseOut(
							out,
							prev,
							prevCount,
							len,
							matchedPrefix,
							dense,
							clonedPrev,
							index,
							mapped,
							false
						)
					end
				end
			else
				for index = 1, len do
					const value = current[index]
					if value == nil then
						warn("[Flux] forKey: nil item skipped; use Flux.forIndex for sparse lists")
						pRows[index] = nil :: any
						if out ~= nil then
							(out :: { any })[index] = nil
						end
						dense = false
						continue
					end
					const rk = keyFn(value)
					if destroyed then
						curMatched, curSeen, curOut, curRows, curAllInst, curDense =
							matchedPrefix, seen, out, pRows, allInst, dense
						return true
					end
					const cand = pRows[index]
					if
						cand ~= nil
						and cand[R_GEN] ~= curGen
						and rk ~= nil
						and cand[R_KEY] == rk
						and cand[R_VAL] == value
					then
						cand[R_GEN], seen = curGen, seen + 1
						if cand[R_FLAGS] == 0 then
							allInst = false
						end
						if out ~= nil then
							if not clonedPrev then
								(out :: { any })[index] = cand[R_MAPPED]
							end
						elseif
							prev ~= nil
							and index == matchedPrefix + 1
							and index <= prevCount
							and prev[index] == cand[R_MAPPED]
						then
							matchedPrefix = index
						else
							out, matchedPrefix, clonedPrev = writeDenseOut(
								out,
								prev,
								prevCount,
								len,
								matchedPrefix,
								dense,
								clonedPrev,
								index,
								cand[R_MAPPED],
								true
							)
						end
						continue
					end
					local key: any
					if rk == nil then
						key = if value ~= value and not rawequal(value, value) then NAN_KEY else value
					elseif rk ~= rk then
						if type(rk) == "number" then
							warn("[Flux] forKey: NaN key fell back to item identity; keys must not be NaN")
							key = if value ~= value and not rawequal(value, value) then NAN_KEY else value
						else
							key = rk
						end
					else
						key = rk
					end
					local row: MapperRow? = rows[key]
					local mapped: any
					if row ~= nil then
						if row[R_GEN] == curGen then
							warn("[Flux] forKey: duplicate keys share one mapped instance; keys must be unique")
							dense = false
						else
							row[R_GEN], seen = curGen, seen + 1
						end
						if row[R_HELD] ~= index then
							row[R_HELD] = index
							dirtyIdxN += 2
							dirtyIdxBuf[dirtyIdxN - 1], dirtyIdxBuf[dirtyIdxN] = row[R_NODE], index
						end
						if row[R_VAL] ~= value and not gi.sameValue(row[R_VAL], value) then
							row[R_VAL] = value
							signalSet(row[R_ITEM], value)
						end
						mapped = row[R_MAPPED]
					else
						if dirtyIdxN > 0 then
							flushDirtyIdx()
						end
						seen += 1
						const aborted, built, createdRow = mountNewRow(key, index, value, index, curGen)
						if aborted then
							curMatched, curSeen, curOut, curRows, curAllInst, curDense =
								matchedPrefix, seen, out, pRows, allInst, dense
							return true
						end
						mapped, row = built, createdRow
					end
					const rowObj = row :: MapperRow
					pRows[index] = rowObj
					if rowObj[R_FLAGS] == 0 then
						allInst = false
					end
					if index ~= seen then
						dense = false
					end
					if out ~= nil then
						(out :: { any })[index] = mapped
					elseif
						prev ~= nil
						and index == matchedPrefix + 1
						and index <= prevCount
						and prev[index] == mapped
					then
						matchedPrefix = index
					else
						out, matchedPrefix, clonedPrev = writeDenseOut(
							out,
							prev,
							prevCount,
							len,
							matchedPrefix,
							dense,
							clonedPrev,
							index,
							mapped,
							false
						)
					end
				end
			end
			for i = len + 1, #pRows do
				pRows[i] = nil :: any
			end
			if dirtyIdxN > 0 then
				flushDirtyIdx()
			end
			curMatched, curSeen, curOut, curRows, curAllInst, curDense = matchedPrefix, seen, out, pRows, allInst, dense
			return false
		end
		local outRows: { MapperRow }? = nil
		if keyOf ~= nil then
			const keyFn = keyOf :: (any) -> any
			for index, value in current do
				if destroyed then
					curMatched, curSeen, curOut, curRows, curAllInst, curDense =
						matchedPrefix, seen, out, outRows, allInst, dense
					return true
				end
				if value == nil then
					warn("[Flux] forKey: nil item skipped; use Flux.forIndex for sparse lists")
					dense = false
					continue
				end
				const rk = keyFn(value)
				local key: any
				if rk == nil then
					key = value
				elseif rk ~= rk and type(rk) == "number" then
					warn("[Flux] forKey: NaN key fell back to item identity; keys must not be NaN")
					key = value
				else
					key = rk
				end
				if key ~= key and not rawequal(key, key) then
					key = NAN_KEY
				end
				local row: MapperRow? = rows[key]
				local mapped: any
				if row ~= nil then
					if row[R_GEN] == curGen then
						warn("[Flux] forKey: duplicate keys share one mapped instance; keys must be unique")
						dense = false
					else
						row[R_GEN], seen = curGen, seen + 1
					end
					if row[R_HELD] ~= index then
						if type(index) == "number" then
							row[R_HELD] = index
							setIndexSignal(row[R_NODE], index)
						elseif not gi.sameValue(row[R_HELD], index) then
							row[R_HELD] = index
							signalSet(row[R_NODE], index)
						end
					end
					if row[R_VAL] ~= value and not gi.sameValue(row[R_VAL], value) then
						row[R_VAL] = value
						signalSet(row[R_ITEM], value)
					end
					mapped = row[R_MAPPED]
				else
					seen += 1
					const aborted, built, createdRow = mountNewRow(key, index, value, index, curGen)
					if aborted then
						curMatched, curSeen, curOut, curRows, curAllInst, curDense =
							matchedPrefix, seen, out, outRows, allInst, dense
						return true
					end
					mapped, row = built, createdRow
				end
				if (row :: MapperRow)[R_FLAGS] == 0 then
					allInst = false
				end
				if index ~= seen then
					dense = false
				end
				if out == nil then
					if prev ~= nil and index == matchedPrefix + 1 and index <= prevCount and prev[index] == mapped then
						matchedPrefix = index
					else
						const created: { any } = table.create(len)
						const createdRows: { MapperRow } = table.create(len) :: { MapperRow }
						if matchedPrefix > 0 and prev ~= nil then
							table.move(prev, 1, matchedPrefix, 1, created)
							if prevRows ~= nil then
								table.move(prevRows, 1, matchedPrefix, 1, createdRows)
							end
						end
						created[index], createdRows[index], out, outRows =
							mapped, row :: MapperRow, created, createdRows
					end
				else
					(out :: { any })[index] = mapped;
					(outRows :: { MapperRow })[index] = row :: MapperRow
				end
			end
			curMatched, curSeen, curOut, curRows, curAllInst, curDense =
				matchedPrefix, seen, out, outRows, allInst, dense
			return false
		end
		for index, value in current do
			if destroyed then
				curMatched, curSeen, curOut, curRows, curAllInst, curDense =
					matchedPrefix, seen, out, outRows, allInst, dense
				return true
			end
			local key: any, held: any = index, value
			if keyedByValue then
				if value == nil then
					warn("[Flux] forValue: nil item skipped; use Flux.forIndex for sparse lists")
					dense = false
					continue
				end
				key, held = if rawequal(value, value) then value else NAN_KEY, index
			end
			const row = rows[key]
			local mapped: any
			local rowObj: MapperRow
			if row ~= nil then
				if keyedByValue and row[R_GEN] == curGen then
					warn(
						"[Flux] forValue: duplicate values share one mapped instance (the value is the cache key); use Flux.forIndex"
					)
					dense = false
				else
					row[R_GEN], seen = curGen, seen + 1
				end
				if row[R_HELD] ~= held and not gi.sameValue(row[R_HELD], held) then
					row[R_HELD] = held
					if not setSignalSilent(row[R_NODE], held) then
						signalSet(row[R_NODE], held)
					end
				end
				mapped, rowObj = row[R_MAPPED], row
			else
				seen += 1
				const aborted, built, createdRow = mountNewRow(key, index, value, held, curGen)
				if aborted then
					curMatched, curSeen, curOut, curRows, curAllInst, curDense =
						matchedPrefix, seen, out, outRows, allInst, dense
					return true
				end
				mapped, rowObj = built, createdRow :: MapperRow
			end
			if rowObj[R_FLAGS] == 0 then
				allInst = false
			end
			if index ~= seen then
				dense = false
			end
			if out == nil then
				if prev ~= nil and index == matchedPrefix + 1 and index <= prevCount and prev[index] == mapped then
					matchedPrefix = index
				else
					const created: { any } = table.create(len)
					if matchedPrefix > 0 and prev ~= nil then
						table.move(prev, 1, matchedPrefix, 1, created)
					end
					created[index], out = mapped, created
				end
			else
				(out :: { any })[index] = mapped
			end
		end
		curMatched, curSeen, curOut, curRows, curAllInst, curDense = matchedPrefix, seen, out, outRows, allInst, dense
		return false
	end
	const function runRebuild(): { any }
		const mustScan = rebuildAborted
		rebuildAborted, curOut, curRows, curMatched, curSeen, curAdded, curAllInst, curDense =
			true, nil, nil, 0, 0, 0, true, true
		const okLoop, abortedOrErr = pcall(buildLoop)
		if dirtyIdxN > 0 then
			flushDirtyIdx()
		end
		const out, outRows, matchedPrefix, seen, added, prev, prevCount, allInst, dense =
			curOut, curRows, curMatched, curSeen, curAdded, lastOut, lastOutCount, curAllInst, curDense
		curList, curOut, curRows = nil, nil, nil
		if not okLoop then
			lastOut, lastOutCount, lastRows, lastFlatId = nil, -1, nil, nil
			error(abortedOrErr, 0)
		elseif abortedOrErr then
			return {}
		end
		rebuildAborted = false
		local removed = 0
		if mustScan or seen ~= cacheN + added then
			cacheN, removed = destroyRowsBatch(rows, disposeExtra, gen)
		else
			cacheN += added
		end
		if seen == 0 and emptyFn ~= nil then
			lastRows = nil
			return renderFallback()
		end
		clearFallback()
		if out == nil then
			if dense and prev ~= nil and matchedPrefix == prevCount and seen == prevCount then
				return prev
			end
			const shrunk: { any } = table.create(matchedPrefix)
			if matchedPrefix > 0 and prev ~= nil then
				table.move(prev, 1, matchedPrefix, 1, shrunk)
			end
			if lastRows ~= nil then
				const shrunkRows: { MapperRow } = table.create(matchedPrefix) :: { MapperRow }
				if matchedPrefix > 0 then
					table.move(lastRows, 1, matchedPrefix, 1, shrunkRows)
				end
				lastRows = shrunkRows
			end
			local nextId: number? = nil
			if allInst and dense and matchedPrefix > 0 then
				nextFlatId += 1
				nextId = nextFlatId
				flatArrays[shrunk] = {
					len = matchedPrefix,
					pureReorder = false,
					id = nextId,
					prevId = lastFlatId,
					matchedPrefix = matchedPrefix,
				}
			end
			if dense then
				lastOut, lastOutCount, lastFlatId = shrunk, matchedPrefix, nextId
			else
				lastOut, lastOutCount, lastRows, lastFlatId = nil, -1, nil, nil
			end
			return shrunk
		end
		local nextId: number? = nil
		if allInst and dense and seen > 0 then
			nextFlatId += 1
			nextId = nextFlatId
			flatArrays[out] = {
				len = seen,
				pureReorder = (removed == 0 and added == 0 and seen == prevCount),
				id = nextId,
				prevId = lastFlatId,
				matchedPrefix = matchedPrefix,
			}
		end
		if dense then
			lastOut, lastOutCount, lastRows, lastFlatId = out, seen, outRows, nextId
		else
			lastOut, lastOutCount, lastRows, lastFlatId = nil, -1, nil, nil
		end
		return out
	end
	const function clearRowsUntracked()
		destroyRowsBatch(rows, disposeExtra)
		cacheN, rebuildAborted, lastRows = 0, false, nil
	end
	const rawList, listIsRawSig = resolveRawNode(list)
	const self = computed(function()
		const current = (if listIsRawSig then getRawSignal(rawList) else read(list)) :: { any }
		if type(current) ~= "table" then
			lastOut, lastOutCount, lastFlatId = nil, -1, nil
			if cacheN > 0 or rebuildAborted or next(rows) ~= nil then
				untrack(clearRowsUntracked)
			end
			if emptyFn ~= nil then
				return untrack(renderFallback)
			elseif fallbackOwner ~= nil then
				untrack(clearFallback)
			end
			return {}
		end
		gen += 1
		curLen = #current
		const mt: any = getmetatable(current)
		const iterFn: any = if type(mt) == "table" then mt.__iter else nil
		if type(iterFn) == "function" then
			curList = setmetatable({ (iterFn :: (any) -> (any, any, any))(current) }, ITER_PROXY_MT)
			curDenseArr = false
		else
			curList = current
			curDenseArr = curLen > 0 and current[curLen] ~= nil and next(current, curLen) == nil
		end
		return untrack(runRebuild)
	end)
	self:onDestroy(function()
		destroyed, lastOut, lastOutCount, lastFlatId, curList = true, nil, -1, nil, nil
		clearFallback()
		clearRowsUntracked()
	end)
	return self
end
--[[
Maps `list` by key or numeric index, running `mapFn(index, item)` once per slot and updating `item` in place when the
value changes. Clears deleted entries on rebuild, including sparse or dictionary keys. Destroys each removed entry's
child scope and any directly returned `Instance` (including raw `Instance.new` values). When `fallback` is provided,
mounts `fallback()` in a child [scope](https://flux.kohl.gg/guide/concepts/scopes) while `list` is empty.

[Open Documentation](https://flux.kohl.gg/guide/concepts/mapping#flux-forindex-keyed-by-index)
]]
const function forIndex(list: any, mapFn: any, fallbackFn: any?): Node<any>
	return createMapper(list, mapFn, false, nil, fallbackFn)
end

--[[
Maps `list` by item identity, running `mapFn(index, value)` once per unique value and updating `index` when an item
moves. Values must be unique (use `Flux.forIndex` for duplicate values or sparse lists). Destroys each removed entry's
child scope and any directly returned `Instance` (including raw `Instance.new` values). When `fallback` is provided,
mounts `fallback()` in a child [scope](https://flux.kohl.gg/guide/concepts/scopes) while `list` is empty.

[Open Documentation](https://flux.kohl.gg/guide/concepts/mapping#flux-forvalue-keyed-by-value)
]]
const function forValue(list: any, mapFn: any, fallbackFn: any?): Node<any>
	return createMapper(list, mapFn, true, nil, fallbackFn)
end

--[[
Maps `list` by `keyOf(item)`, running `mapFn(index, item)` once per unique key and updating both `index` and `item` in
place when entries move or rebuild. Entries whose key is `nil` or `NaN` fall back to item identity (`NaN` warns), and
keys must be unique. Skips `nil` items (use `Flux.forIndex` for sparse lists). Destroys each removed entry's child
scope and any directly returned `Instance` (including raw `Instance.new` values). If `mapFn` throws mid-rebuild,
already-created rows stay cached until the next successful update or non-table reset. When `fallback` is provided,
mounts `fallback()` in a child [scope](https://flux.kohl.gg/guide/concepts/scopes) while `list` is empty.

[Open Documentation](https://flux.kohl.gg/guide/concepts/mapping#flux-forkey-keyed-by-function)
]]
const function forKey(list: any, keyOf: any, mapFn: any, fallbackFn: any?): Node<any>
	if type(keyOf) ~= "function" then
		error(`Flux.forKey: keyOf must be a function, got {compatTypeof(keyOf)}`, 2)
	end
	return createMapper(list, mapFn, true, keyOf, fallbackFn)
end

--- @ignore
type SelectorSelf<K> = { read __fluxSelector: true, read __fluxKey: K }

--[[
Keyed O(1) reactive selector returned by `Flux.selector`. Call `selector(key)` or `selector:get(key)` to track whether
`key` matches the source value.

[Open Documentation](https://flux.kohl.gg/guide/concepts/selectors)
]]
export type Selector<K> = setmetatable<
	{
		--- @ignore
		read __fluxSelector: true,
		--- @ignore
		read __fluxKey: K,
		--[[
	Reactively reads whether `key` matches the selector's source.

	[Open Documentation](https://flux.kohl.gg/guide/concepts/selectors#reading-a-selection)
	]]
		read get: (self: SelectorSelf<K>, key: K) -> boolean,
		--[[
	Destroys the selector and disposes its internal watcher and per-key nodes.

	[Open Documentation](https://flux.kohl.gg/guide/concepts/selectors#cleaning-up)
	]]
		read Destroy: (self: SelectorSelf<K>) -> (),
	},
	{ read __call: (self: unknown, key: K) -> boolean }
>

--[[
Keyed O(1) reactive selection handle returned by `Flux.selector`. Notifies only keys whose selected status changes.

[Open Documentation](https://flux.kohl.gg/guide/concepts/selectors)

@class Selector
]]
const SelectorMT = {}
SelectorMT.__index = SelectorMT

const function usesValueEq(v: any): boolean
	const t = type(v)
	if t == "table" then
		const mt = getmetatable(v)
		return mt ~= nil and (type(mt) ~= "table" or rawget(mt, "__eq") ~= nil)
	elseif t == "userdata" then
		const tn = compatTypeof(v)
		return tn ~= "Instance" and tn ~= "EnumItem"
	end
	return false
end

--[[
Reactively reads whether `key` matches the selector's source.

[Open Documentation](https://flux.kohl.gg/guide/concepts/selectors#reading-a-selection)
]]
@native
function SelectorMT.get(self: SelectorData, key: any): boolean
	const watcher = self._watcher
	if watcher == nil then
		error("Flux.selector: cannot read a destroyed selector", 2)
	elseif if self._isSignal then isRawStale(self._watcherInner) else isStale(watcher) then
		raw(watcher)
	end
	const equals: ((any, any) -> boolean)? = self._equals
	const tracking = isTracking()
	if not tracking and equals == nil then
		return self._active ~= UNSET and self._active == key
	end
	const kt = type(key)
	const isPrim = kt == "number" or kt == "string" or kt == "boolean"
	const slot: any = if isPrim then (if kt == "number" and key ~= key then NAN_KEY else key) else keyToSlot(key)
	const nodes = self._nodes
	const node = nodes[slot]
	if node ~= nil then
		return getRawSignal(node)
	end
	const selected = if self._active == UNSET
		then false
		elseif equals ~= nil then untrack(equals, self._active, key)
		elseif isPrim or key == nil then self._active == key
		else gi.sameValue(self._active, key)
	if not tracking then
		return selected
	end
	const created, value, isLive = createSelectorNode(selected, self._evictSlot, slot)
	const isEqKey = not isPrim and equals == nil and (kt == "table" or kt == "userdata") and usesValueEq(key)
	nodes[slot], self[5] = created, self[5] + 1
	if isEqKey then
		self._eqCount += 1
		const eqSlots = self._eqSlots
		if eqSlots ~= nil then
			eqSlots[slot] = true
		else
			self._eqSlots = { [slot] = true }
		end
	end
	if not isLive then
		-- Let a cold computed keep its cached key until the next flush.
		const pending = self._pending
		pending[created] = slot
		signalSet(self._sweepSignal, true, true)
	end
	return value
end
SelectorMT.__call = SelectorMT.get
--[[
Destroys the selector and disposes its internal watcher and per-key nodes.

[Open Documentation](https://flux.kohl.gg/guide/concepts/selectors#cleaning-up)
]]
function SelectorMT.Destroy(self: SelectorData)
	self._destroyed = true
	dropNode(self._watcher)
end

const FastSelectorMT: any = {
	get = fastSelectorGet,
	__call = fastSelectorGet,
	Destroy = SelectorMT.Destroy,
	_slowGet = SelectorMT.get,
}
FastSelectorMT.__index = FastSelectorMT

--[[
Creates a keyed selector that tracks which key matches `source` in O(1) time (or O(observed keys) with a custom
`equals` comparator or value-compared keys such as `Vector3`, `Color3`, or tables with `__eq`).

[Open Documentation](https://flux.kohl.gg/guide/concepts/selectors#creating-a-selector)
]]
const function selector<S, K>(source: S, equals: ((sourceValue: Graph.Unwrap<S>, key: K) -> boolean)?): Selector<K>
	const rawSource, sourceIsSignal = resolveRawNode(source)
	const nodes: { [any]: any } = {}
	const pending: { [any]: any }, sweepSignal = {}, newValue(false)
	local selDestroyed = false
	const self: any = setmetatable({
		_nodes = nodes,
		_pending = pending,
		_sweepSignal = sweepSignal,
		_eqCount = 0,
		_eqSlots = nil,
		_equals = equals,
		_active = UNSET,
		_isSignal = sourceIsSignal,
		_destroyed = false,
	}, if equals == nil and sourceIsSignal then FastSelectorMT else SelectorMT)
	const function evictSlot(slot: any)
		if selDestroyed or self._destroyed then
			return
		end
		const node = nodes[slot]
		if node ~= nil then
			nodes[slot] = nil
			self[5] -= 1
			const eqSlots = self._eqSlots
			if eqSlots ~= nil and eqSlots[slot] then
				eqSlots[slot] = nil
				self._eqCount -= 1
			end
			-- Invalidate dormant computeds before they can reconnect to a dead key.
			evictRawSignal(node)
		end
	end
	self._evictSlot = evictSlot
	self[2], self[3], self[4], self[5] = nodes, UNSET, evictSlot, 0
	local pendingPrev: any, pendingVal: any = nil, nil
	const function notifyKeys()
		const prev, value = pendingPrev, pendingVal
		if equals == nil then
			if self._eqCount == 0 and not usesValueEq(prev) and not usesValueEq(value) then
				const pn = if prev ~= UNSET and rawequal(prev, prev) then nodes[keyToSlot(prev)] else nil
				if pn ~= nil then
					setRawSignal(pn, false)
				end
				const nn = if rawequal(value, value) then nodes[keyToSlot(value)] else nil
				if nn ~= nil then
					setRawSignal(nn, true)
				end
			else
				for k, node in nodes do
					const key = if k == NIL_KEY then nil elseif k == NAN_KEY then 0 / 0 else k
					const matched = if type(key) == "table" or type(key) == "userdata"
						then gi.sameValue(value, key)
						else value == key
					setRawSignal(node, matched)
				end
			end
		else
			for k, node in nodes do
				setRawSignal(node, equals(value, if k == NIL_KEY then nil elseif k == NAN_KEY then 0 / 0 else k))
			end
		end
	end
	const watcher = effect(function()
		const value, prev = if sourceIsSignal then getRawSignal(rawSource) else read(source), self._active
		if equals == nil and prev ~= UNSET and gi.sameValue(prev, value) then
			return
		end
		self._active, self[3] = value, value
		if self[5] > 0 then
			pendingPrev, pendingVal = prev, value
			untrack(notifyKeys)
		end
	end)
	const watcherInner = rawget(watcher :: any, 1)
	self._watcher, self._watcherInner, self[1] = watcher, watcherInner, watcherInner
	const sweeper = effect(function()
		signalGet(sweepSignal)
		for node, slot in pending do
			if nodes[slot] == node then
				pruneRawSignal(node, evictSlot, slot)
			end
		end
		table.clear(pending)
	end)
	watcher:onDestroy(function()
		selDestroyed = true
		sweeper:Destroy()
		destroyNode(sweepSignal)
		disposePlainSignals(nodes)
		table.clear(self)
	end)
	return self
end
--- @ignore
type function FallbackKey(t: type): type
	return if t:is("unknown") or t:is("never") then types.never else types.number
end
--- @ignore
type function NonUnknown(t: type): type
	return if t:is("unknown") or t:is("never") then types.never else t
end

return table.freeze({
	--[[
	Catch-all branch key for [`Flux.switch`](https://flux.kohl.gg/guide/concepts/conditionals#a-catch-all-branch) maps
	when `source` matches no explicit key.

	```luau
	Flux.switch(state) {
		loading = function() return Spinner {} end,
		[Flux.otherwise] = function(value) return Label { text = value } end,
	}
	```

	[Open Documentation](https://flux.kohl.gg/guide/concepts/conditionals#a-catch-all-branch)
	]]
	otherwise = OTHERWISE,
	--[[
	Mounts `component` while `condition` is truthy, or `fallback` when falsy, in its own child
	[scope](https://flux.kohl.gg/guide/concepts/scopes). Rebuilds only when truthiness flips (use
	[`Flux.showKeyed`](https://flux.kohl.gg/guide/concepts/conditionals#keyed-show) to rebuild on every identity change).
	Only `Flux.new` and scope-owned instances are destroyed automatically when branches switch, so borrowed instances
	stay intact; register raw `Instance.new` returns with `Flux.cleanup` or create them with `Flux.new`.

	[Open Documentation](https://flux.kohl.gg/guide/concepts/conditionals#showing-one-of-two-branches)
	]]
	show = (
			function(c: unknown, comp: any, fb: any?)
				return mount(c, showSelect, comp, fb, false)
			end
		) :: (<S, T>(condition: S, component: (value: () -> Type.Truthy<Graph.Unwrap<S>>) -> T) -> Node<T?>) & (<S, T, F>(
			condition: S,
			component: (value: () -> Type.Truthy<Graph.Unwrap<S>>) -> T,
			fallback: (value: () -> Graph.Unwrap<S>) -> F
		) -> Node<T | F>),
	--[[
	Mounts `component` while `condition` is truthy (or `fallback` when falsy) and remounts in a fresh
	[scope](https://flux.kohl.gg/guide/concepts/scopes) whenever `condition` changes identity. Only `Flux.new` and
	scope-owned instances are destroyed automatically when branches remount, so borrowed instances stay intact; register
	raw `Instance.new` returns with `Flux.cleanup` or create them with `Flux.new`.

	[Open Documentation](https://flux.kohl.gg/guide/concepts/conditionals#keyed-show)
	]]
	showKeyed = (
			function(c: unknown, comp: any, fb: any?)
				return mount(c, showSelect, comp, fb, true)
			end
		) :: (<S, T>(condition: S, component: (value: () -> Type.Truthy<Graph.Unwrap<S>>) -> T) -> Node<T?>) & (<S, T, F>(
			condition: S,
			component: (value: () -> Type.Truthy<Graph.Unwrap<S>>) -> T,
			fallback: (value: () -> Graph.Unwrap<S>) -> F
		) -> Node<T | F>),
	switch = switch,
	presence = presence,
	pick = pick,
	fallback = fallback,
	forIndex = forIndex :: <L, U, F>(
		list: L & CheckListSource<L>,
		mapFn: (index: ListKey<L>, item: () -> ListItem<L>) -> U,
		fallback: (() -> F)?
	) -> Node<{ [ListKey<L> | FallbackKey<F>]: U | NonUnknown<F> }>,
	forValue = forValue :: <L, U, F>(
		list: L & CheckListSource<L>,
		mapFn: (index: () -> ListKey<L>, value: ListItem<L>) -> U,
		fallback: (() -> F)?
	) -> Node<{ [ListKey<L> | FallbackKey<F>]: U | NonUnknown<F> }>,
	forKey = forKey :: <L, U, F>(
		list: L & CheckListSource<L>,
		keyOf: (item: ListItem<L>) -> unknown,
		mapFn: (index: () -> ListKey<L>, item: () -> ListItem<L>) -> U,
		fallback: (() -> F)?
	) -> Node<{ [ListKey<L> | FallbackKey<F>]: U | NonUnknown<F> }>,
	selector = selector :: (<S>(source: S) -> Selector<Graph.Unwrap<S>>) & (<S, K>(source: S, equals: (sourceValue: Graph.Unwrap<S>, key: K) -> boolean) -> Selector<K>),
})
