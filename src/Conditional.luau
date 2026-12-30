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

const Compat, Graph, StoreModule = require("./Compat"), require("./Graph"), require("./Store")
const Type = require("./Type")
const compatTypeof, warn, gi = Compat.typeof, Compat.warn, Graph._internal
const rawOf, proxyOf, readRow =
	StoreModule._internal.rawOf, StoreModule._internal.proxyOf, StoreModule._internal.readRow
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
const set, nodePeek, destroyNode, signalGet, isRawStale, isolate, kindOf, isStale, destroyRowsBatch, disposePlainSignals, createSelectorNode, getRawSignal, setRawSignal, evictRawSignal, pruneRawSignal, flatArrays, setRowSignals, noteRemovedRows, bornAt, mountKeyedRow, fastSelectorGet, wrapReadOnlySignal, resolveRawSignal, onInternalDestroy, registerFastSelector =
	gi.rawSet,
	gi.Node.peek,
	gi.Node.Destroy,
	gi.signalGet,
	gi.isRawStale,
	gi.isolate,
	gi.kindOf,
	gi.isStale,
	gi.destroyRowsBatch,
	gi.disposePlainSignals,
	gi.createSelectorNode,
	gi.getRawSignal,
	gi.setRawSignal,
	gi.evictRawSignal,
	gi.pruneRawSignal,
	gi.flatArrays,
	gi.setRowSignals,
	gi.noteRemovedRows,
	gi.bornAt,
	gi.mountKeyedRow,
	gi.fastSelectorGet,
	gi.wrapReadOnlySignal,
	gi.resolveRawSignal,
	gi.onInternalDestroy,
	gi.registerFastSelector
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
				const ok: boolean = checkValue(n)
				return ok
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
					const ok: boolean = checkValue(n)
					return ok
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
			const ok: boolean = checkValue(retOf(cur))
			return ok
		elseif cur:is("table") then
			const n = unwrapNode(cur)
			if n then
				const ok: boolean = checkValue(n)
				return ok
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
					const ok: boolean = checkValue(n)
					return ok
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
-- Generation of a row whose slot changed and that no new slot has claimed yet.
const VACATED = 0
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
-- Call it inside `isolate`, or whatever is running then owns the branch.
const function mountBranch(fn: any, a: any?, b: any?, c: any?): (boolean, any, any)
	const ok, branch, res = (pcall :: (...any) -> (boolean, any, any))(scope, function(): any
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
	onInternalDestroy(driver, teardown)
	onInternalDestroy(output, teardown)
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
	const function buildBranch(): any
		return pendingFactory(valueOf, nil, nil)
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
		const ok, branch, res = (pcall :: (...any) -> (boolean, any, any))(scope, buildBranch)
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
		isolate(switchBranch)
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
		const ok: boolean = matchesTarget(sub, sup)
		return ok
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
			const returns = p:returns()
			const rh = returns.head
			-- An unannotated `value` that only gets called leaves its result open.
			if not (rh and rh[1]) and returns.tail then
				return true
			end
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
			const returns = fn:returns()
			const h = returns.head
			const r = if h and h[1] then h[1] elseif returns.tail then types.unknown else types.singleton(nil)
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

```luau
const page = Flux.switch(tab)({
	shop = Shop,
	inventory = Inventory,
	[Flux.otherwise] = Home,
})
```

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

```luau
Flux.presence(open, function(exiting, done)
	const fade = Flux.tween(function() return if exiting() then 1 else 0 end)
	Flux.effect(function() if exiting() and fade() == 1 then done() end end)
	return Flux.new "Frame" { BackgroundTransparency = fade }
end)
```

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
				branch, exiting = nil, nil
				destroyNode(current)
				destroyNode(leaving)
				lastValid = nil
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
		isolate(stepPresence)
	end)
	return wireDriver(output, driver, function()
		destroyed, lastValid, branch, exiting = true, nil, dropNode(branch), dropNode(exiting)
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
-- A row in several slots is set once for each. Keeps the last value of each node in `buf`, and only if it is new, so
-- building the same list again changes nothing. Returns how much of `buf` is left.
const function keepChanged(buf: { any }, count: number): number
	const last: { [any]: any } = {}
	for i = 1, count, 2 do
		last[buf[i]] = buf[i + 1]
	end
	local n = 0
	for i = 1, count, 2 do
		const node = buf[i]
		const value = last[node]
		last[node] = nil
		if value ~= nil and not rawequal(node[1], value) then
			buf[n + 1], buf[n + 2] = node, value
			n += 2
		end
	end
	return n
end

-- Whether the value in a slot changed. Like `~=`, except that two NaNs count as the same value.
const function differs(prev: any, value: any): boolean
	return prev ~= value and (type(value) ~= "number" or value == value or not gi.sameValue(prev, value))
end
const function warnNil(label: string)
	warn(`[Flux] {label}: nil item skipped; use Flux.forIndex for sparse lists`)
end
-- The row key for an item whose `keyOf` result is nil or doesn't equal itself.
const function itemKey(rk: any, value: any): any
	local key = rk
	if rk == nil then
		key = value
	elseif rk ~= rk and type(rk) == "number" then
		warn("[Flux] forKey: NaN key fell back to item identity; keys must not be NaN")
		key = value
	end
	const tk = type(key)
	return if (tk == "number" or tk == "vector") and key ~= key then NAN_KEY else key
end
const function trackFlat(
	out: { any },
	len: number,
	pureReorder: boolean,
	matchedPrefix: number,
	prevId: number?,
	allRemovedGone: boolean?,
	noAdded: boolean?
): number
	nextFlatId += 1
	flatArrays[out] = {
		len = len,
		pureReorder = pureReorder,
		id = nextFlatId,
		prevId = prevId,
		matchedPrefix = matchedPrefix,
		allRemovedGone = allRemovedGone == true,
		noAdded = noAdded == true,
	}
	return nextFlatId
end
const function createMapper(
	list: any,
	mapFn: any,
	keyedByValue: boolean,
	keyOf: ((any) -> any)?,
	fallbackFn: any?
): Node<any>
	const map: (any, any) -> any = mapFn
	const label = if keyOf ~= nil then "forKey" elseif keyedByValue then "forValue" else "forIndex"
	if type(mapFn) ~= "function" then
		error(`Flux.{label}: mapFn must be a function, got {compatTypeof(mapFn)}`, 3)
	end
	if fallbackFn ~= nil and type(fallbackFn) ~= "function" then
		error(`Flux.{label}: fallback must be a function, got {compatTypeof(fallbackFn)}`, 3)
	end
	const emptyFn: (() -> any)?, hasItems, rows: { [any]: MapperRow } = fallbackFn, keyOf ~= nil, {}
	-- `gen` goes up with every run. A run that finds it changed by a callback was overtaken by a newer one (a row can run
	-- its own list again, and `keyOf` can wait), so it stops there and leaves the rows alone.
	local gen, cacheN, rebuildAborted, destroyed = 0, 0, false, false
	local fallbackOwner: Node<any>?, fallbackItem: any, fallbackOut: { any }? = nil, nil, nil
	-- What the newest run returned or threw, which is also the result of every run it overtook.
	local latest: { any }?, failure: any = nil, nil
	-- `lastSlots` says what each slot last held: its row, or its value where that is also the row's key. Checking a value
	-- there spots an unchanged slot without visiting the row. It is nil after a run that skipped a slot, had a
	-- duplicate, or was cut short.
	local lastOut: { any }?, lastOutCount, lastSlots: { any }?, lastFlatId: number? = nil, -1, nil, nil
	const dirtyBuf: { any }, born = {}, bornAt()
	local dirtyN, hasDuplicate = 0, false
	const function flushDirty()
		if dirtyN > 0 then
			local n = dirtyN
			dirtyN = 0
			if hasDuplicate then
				n, hasDuplicate = keepChanged(dirtyBuf, n), false
			end
			setRowSignals(dirtyBuf, n, born)
			table.clear(dirtyBuf)
		end
	end
	const function markDirty(node: any, value: any)
		const n = dirtyN + 2
		dirtyN, dirtyBuf[n - 1], dirtyBuf[n] = n, node, value
	end
	const function clearFallback()
		if fallbackOwner ~= nil then
			const o, it = fallbackOwner, fallbackItem
			fallbackOwner, fallbackItem, fallbackOut = nil, nil, nil
			destroyNode(o)
			disposeExtra(it)
		end
	end
	const function newest(): { any }
		if failure ~= nil then
			error(failure, 0)
		end
		return latest or {}
	end
	const function fail(err: any): never
		lastOut, lastOutCount, lastSlots, lastFlatId, rebuildAborted, failure = nil, -1, nil, nil, true, err
		error(err, 0)
	end
	const function renderFallback(): { any }
		lastOut, lastOutCount, lastFlatId = nil, -1, nil
		if fallbackOwner == nil then
			const run = gen
			const ok, branch, mapped = isolate(mountBranch, emptyFn)
			if ok and (destroyed or gen ~= run) then
				dropNode(branch)
				disposeExtra(mapped)
				return newest()
			elseif destroyed then
				return {}
			elseif not ok then
				fail(branch)
			end
			fallbackOwner, fallbackItem, fallbackOut = branch, mapped, if mapped == nil then {} else { mapped }
		end
		return fallbackOut :: { any }
	end
	-- Returns nil when mounting the row destroyed the list or ran it again.
	const function mountNewRow(key: any, index: any, value: any, held: any, curGen: number): MapperRow?
		if dirtyN > 0 then
			flushDirty()
		end
		const ok, mapped, node, itemNode, owned = mountKeyedRow(held, value, hasItems, keyedByValue, index, map)
		if destroyed or not ok or gen ~= curGen then
			destroyNode(node)
			dropNode(itemNode)
			if ok then
				disposeExtra(mapped)
			elseif not destroyed then
				error(mapped, 0)
			end
			return nil
		end
		const flags = if owned then 2 elseif mapped ~= nil and kindOf(mapped) == "Instance" then 1 else 0
		const createdRow: MapperRow = { node, itemNode, mapped, curGen, held, value, key, flags }
		rows[key] = createdRow
		return createdRow
	end
	-- Returns nil when the list was destroyed or ran again on the way, else how many rows it saw and added, the new
	-- output, how many leading results stayed the same, whether every result is an instance, and whether no slot was
	-- skipped.
	const function buildLoop(
		current: { [any]: any },
		len: number,
		isArray: boolean
	): (number?, number, { any }?, number, boolean, boolean)
		const curGen, prev, prevCount = gen, lastOut, lastOutCount
		local matchedPrefix, seen, added, out, allInst, dense = 0, 0, 0, nil :: { any }?, true, true
		const keyFn, slots = keyOf, lastSlots
		if isArray and keyedByValue and keyFn == nil then
			for index = 1, len do
				const value = current[index]
				if value == nil then
					warnNil(label)
					dense = false
					continue
				end
				const tv = type(value)
				const key = if (tv == "number" or tv == "vector") and value ~= value then NAN_KEY else value
				local row: MapperRow? = rows[key]
				if row == nil then
					row = mountNewRow(key, index, value, index, curGen)
					if row == nil then
						return nil, 0, nil, 0, false, false
					end
					seen, added = seen + 1, added + 1
					if slots ~= nil then
						slots[index] = value
					end
				else
					if row[R_GEN] == curGen then
						warn(
							"[Flux] forValue: duplicate values share one mapped instance (the value is the cache key); use Flux.forIndex"
						)
						dense, hasDuplicate = false, true
					else
						row[R_GEN], seen = curGen, seen + 1
					end
					if row[R_HELD] ~= index then
						row[R_HELD] = index
						const dn = dirtyN + 2
						dirtyN, dirtyBuf[dn - 1], dirtyBuf[dn] = dn, row[R_NODE][1], index
						if slots ~= nil then
							slots[index] = value
						end
					end
				end
				const rowObj = row :: MapperRow
				const mapped = rowObj[R_MAPPED]
				if rowObj[R_FLAGS] == 0 then
					allInst = false
				end
				if out ~= nil then
					out[index] = mapped
				elseif prev ~= nil and index == matchedPrefix + 1 and index <= prevCount and prev[index] == mapped then
					matchedPrefix = index
				else
					const created: { any } = table.create(len)
					if matchedPrefix > 0 and prev ~= nil then
						table.move(prev, 1, matchedPrefix, 1, created)
					end
					created[index], out = mapped, created
				end
			end
			return seen, added, out, matchedPrefix, allInst, dense
		elseif isArray and keyedByValue then
			const keyOfFn = keyFn :: (any) -> any
			for index = 1, len do
				const value = current[index]
				if value == nil then
					warnNil(label)
					dense = false
					continue
				end
				local key = keyOfFn(value)
				if key == nil or key ~= key then
					key = itemKey(key, value)
				end
				if destroyed or gen ~= curGen then
					return nil, 0, nil, 0, false, false
				end
				local row: MapperRow? = rows[key]
				if row == nil then
					row = mountNewRow(key, index, value, index, curGen)
					if row == nil then
						return nil, 0, nil, 0, false, false
					end
					seen, added = seen + 1, added + 1
					if slots ~= nil then
						slots[index] = row
					end
				else
					if row[R_GEN] == curGen then
						warn("[Flux] forKey: duplicate keys share one mapped instance; keys must be unique")
						dense, hasDuplicate = false, true
					else
						row[R_GEN], seen = curGen, seen + 1
					end
					if row[R_HELD] ~= index then
						row[R_HELD] = index
						const dn = dirtyN + 2
						dirtyN, dirtyBuf[dn - 1], dirtyBuf[dn] = dn, row[R_NODE][1], index
						if slots ~= nil then
							slots[index] = row
						end
					end
					if not rawequal(row[R_VAL], value) then
						if differs(row[R_VAL], value) then
							const dn = dirtyN + 2
							dirtyN, dirtyBuf[dn - 1], dirtyBuf[dn] = dn, row[R_ITEM][1], value
						end
						row[R_VAL] = value
					end
				end
				const rowObj = row :: MapperRow
				const mapped = rowObj[R_MAPPED]
				if rowObj[R_FLAGS] == 0 then
					allInst = false
				end
				if out ~= nil then
					out[index] = mapped
				elseif prev ~= nil and index == matchedPrefix + 1 and index <= prevCount and prev[index] == mapped then
					matchedPrefix = index
				else
					const created: { any } = table.create(len)
					if matchedPrefix > 0 and prev ~= nil then
						table.move(prev, 1, matchedPrefix, 1, created)
					end
					created[index], out = mapped, created
				end
			end
			return seen, added, out, matchedPrefix, allInst, dense
		end
		for index, value in current do
			local key: any, held: any = index, value
			if keyedByValue then
				if value == nil then
					warnNil(label)
					dense = false
					continue
				end
				key, held = value, index
				if keyFn ~= nil then
					key = keyFn(value)
					if key == nil or key ~= key then
						key = itemKey(key, value)
					end
					if destroyed or gen ~= curGen then
						return nil, 0, nil, 0, false, false
					end
				elseif (type(value) == "number" or type(value) == "vector") and value ~= value then
					key = NAN_KEY
				end
			end
			local row: MapperRow? = rows[key]
			if row == nil then
				row = mountNewRow(key, index, value, held, curGen)
				if row == nil then
					return nil, 0, nil, 0, false, false
				end
				seen, added = seen + 1, added + 1
				if slots ~= nil then
					slots[index] = if hasItems then row else value
				end
			elseif keyedByValue then
				if row[R_GEN] == curGen then
					warn(
						if keyFn ~= nil
							then "[Flux] forKey: duplicate keys share one mapped instance; keys must be unique"
							else "[Flux] forValue: duplicate values share one mapped instance (the value is the cache key); use Flux.forIndex"
					)
					dense, hasDuplicate = false, true
				else
					row[R_GEN], seen = curGen, seen + 1
				end
				-- A row still held at `index` is already in its slot.
				if row[R_HELD] ~= held then
					row[R_HELD] = held
					markDirty(row[R_NODE][1], held)
					if slots ~= nil then
						slots[index] = if hasItems then row else value
					end
				end
				if hasItems and not rawequal(row[R_VAL], value) then
					if differs(row[R_VAL], value) then
						markDirty(row[R_ITEM][1], value)
					end
					row[R_VAL] = value
				end
			else
				row[R_GEN], seen = curGen, seen + 1
				if differs(row[R_HELD], held) then
					row[R_HELD] = held
					markDirty(row[R_NODE][1], held)
				end
			end
			const rowObj = row :: MapperRow
			const mapped = rowObj[R_MAPPED]
			if rowObj[R_FLAGS] == 0 then
				allInst = false
			end
			if index ~= seen then
				dense = false
			end
			if out ~= nil then
				out[index] = mapped
			elseif prev ~= nil and index == matchedPrefix + 1 and index <= prevCount and prev[index] == mapped then
				matchedPrefix = index
			else
				const created: { any } = table.create(len)
				if matchedPrefix > 0 and prev ~= nil then
					table.move(prev, 1, matchedPrefix, 1, created)
				end
				created[index], out = mapped, created
			end
		end
		if isArray and seen < len then
			for index = 1, len do
				if current[index] == nil then
					warnNil(label)
				end
			end
		end
		return seen, added, out, matchedPrefix, allInst, dense
	end
	const changed: { number }, vacated: { MapperRow }, newRows: { any }, newKeys: { any }, newVals: { any } =
		{}, {}, {}, {}, {}
	-- Updates only the slots whose value or key differs from what their row holds. Returns nil, before touching any row
	-- signal, when a changed value is missing or used twice, which leaves the list to `buildLoop`. Also returns nil when
	-- a callback destroyed the list or ran it again.
	const function patchRows(raw: { any }, store: any, len: number): { any }?
		const prev, prevSlots, prevLen, keyFn, curGen = lastOut, lastSlots, lastOutCount, keyOf, gen
		if prev == nil or prevSlots == nil or cacheN ~= prevLen then
			return nil
		end
		const proxies = if store ~= nil then proxyOf else nil
		-- Past this many changes the bookkeeping costs more than rebuilding every row.
		const limit = len // 8 + 8
		local n = 0
		for index = 1, math.min(len, prevLen) do
			const slot = prevSlots[index]
			local value = raw[index]
			if proxies ~= nil then
				value = proxies[value] or value
			end
			if keyFn == nil then
				if rawequal(slot, value) then
					continue
				end
			elseif rawequal(slot[R_VAL], value) and keyFn(value) == slot[R_KEY] then
				continue
			end
			n += 1
			if n > limit then
				return nil
			end
			changed[n] = index
		end
		if math.abs(len - prevLen) > limit or gen ~= curGen then
			return nil
		end
		-- Rows are only looked up now, since most lists that change a lot stop above.
		const nVacated = n + math.max(0, prevLen - len)
		for k = 1, nVacated do
			const slot = prevSlots[if k <= n then changed[k] else len + k - n]
			const row = if keyFn == nil then rows[slot] else slot
			if row == nil then
				return nil
			end
			vacated[k], row[R_GEN] = row, VACATED
		end
		for index = prevLen + 1, len do
			n += 1
			changed[n] = index
		end
		if n == 0 and nVacated == 0 then
			return prev
		end
		local fresh: { [any]: boolean }?, claimed = nil, 0
		for k = 1, n do
			const item = raw[changed[k]]
			const value = if store ~= nil then readRow(store, item) else item
			local key = value
			if keyFn ~= nil and value ~= nil then
				key = keyFn(value)
			end
			const row = if key ~= nil then rows[key] else nil
			-- A row that still belongs to an untouched slot, or that an earlier slot claimed, is a duplicate.
			if row ~= nil and row[R_GEN] == VACATED then
				row[R_GEN], newRows[k], claimed = curGen, row, claimed + 1
			elseif destroyed or row ~= nil or key == nil or key ~= key or (fresh ~= nil and fresh[key]) then
				return nil
			else
				fresh = fresh or {}
				(fresh :: { [any]: boolean })[key], newRows[k], newKeys[k] = true, false, key
			end
			newVals[k] = value
		end
		if gen ~= curGen then
			return nil
		end
		-- Stays `prev` while every slot maps to the same result, so readers of the output don't re-run.
		local out, matched, allInst =
			if len == prevLen then prev else table.clone(prev),
			math.min(len, prevLen),
			lastFlatId ~= nil or prevLen == 0
		for index = prevLen, len + 1, -1 do
			prevSlots[index], out[index] = nil :: any, nil
		end
		for k = 1, n do
			const index, value = changed[k], newVals[k]
			local row: MapperRow? = newRows[k] or nil
			if row == nil then
				row = mountNewRow(newKeys[k], index, value, index, curGen)
				if row == nil then
					return nil
				end
			else
				if row[R_HELD] ~= index then
					row[R_HELD] = index
					markDirty(row[R_NODE][1], index)
				end
				if hasItems and not rawequal(row[R_VAL], value) then
					if differs(row[R_VAL], value) then
						markDirty(row[R_ITEM][1], value)
					end
					row[R_VAL] = value
				end
			end
			const rowObj = row :: MapperRow
			const mapped = rowObj[R_MAPPED]
			if rowObj[R_FLAGS] == 0 then
				allInst = false
			end
			prevSlots[index] = if keyFn ~= nil then rowObj else value
			if out[index] ~= mapped then
				if out == prev then
					out = table.clone(prev)
				end
				if index <= matched then
					matched = index - 1
				end
				out[index] = mapped
			end
		end
		if dirtyN > 0 then
			flushDirty()
		end
		local allRemovedGone = true
		if claimed < nVacated then
			const gone: { MapperRow } = {}
			local gn = 0
			for k = 1, nVacated do
				const row = vacated[k]
				if row[R_GEN] == VACATED then
					rows[row[R_KEY]] = nil
					gn += 1
					gone[gn] = row
				end
			end
			const _, _, goneClean = destroyRowsBatch(nil, disposeExtra, nil, len > 0, gone, true)
			allRemovedGone = goneClean
			noteRemovedRows(dirtyBuf, born)
			if gen ~= curGen then
				return nil
			end
		end
		cacheN = len
		if out == prev then
			return prev
		elseif allInst then
			lastFlatId = trackFlat(
				out,
				len,
				claimed == nVacated and len == prevLen,
				matched,
				lastFlatId,
				allRemovedGone,
				fresh == nil
			)
		else
			lastFlatId = nil
		end
		lastOut, lastOutCount = out, len
		return out
	end
	-- `raw` is the list as a plain array, or nil if `patchRows` can't read it, and `store` is the store it came from.
	const function runRebuild(current: any, len: number, raw: { any }?, store: any): { any }
		const mustScan, run = rebuildAborted, gen
		rebuildAborted = true
		if mustScan then
			-- The run that was cut short may have changed some of the slots.
			lastSlots = nil
		elseif raw ~= nil then
			const ok, patched = pcall(patchRows, raw, store, len)
			table.clear(changed)
			table.clear(vacated)
			table.clear(newRows)
			table.clear(newKeys)
			table.clear(newVals)
			if not ok then
				fail(patched)
			elseif destroyed or gen ~= run then
				return newest()
			elseif patched ~= nil then
				rebuildAborted = false
				return patched
			end
			-- `patchRows` can leave some rows marked as this run's.
			gen += 1
		end
		const curGen = gen
		const okLoop, seen: any, added, out, matchedPrefix, allInst, dense =
			pcall(buildLoop, current, len, raw ~= nil and store == nil)
		if dirtyN > 0 then
			flushDirty()
		end
		if not okLoop then
			fail(seen)
		elseif seen == nil or gen ~= curGen then
			return newest()
		end
		-- The loop edits the slots in place, so an error from here on must not leave them behind.
		const prev, prevCount, slots = lastOut, lastOutCount, lastSlots
		lastSlots = nil
		local removed, allRemovedGone = 0, not mustScan
		if mustScan or seen ~= cacheN + added then
			const live, gone, goneClean = destroyRowsBatch(rows, disposeExtra, curGen, seen > added)
			if not goneClean then
				allRemovedGone = false
			end
			if gone > 0 then
				noteRemovedRows(dirtyBuf, born)
			end
			if gen ~= curGen then
				return newest()
			end
			cacheN, removed = live, gone
		else
			cacheN += added
		end
		rebuildAborted = false
		if seen == 0 and emptyFn ~= nil then
			return renderFallback()
		end
		clearFallback()
		if gen ~= curGen then
			return newest()
		end
		if dense and keyedByValue then
			if slots ~= nil then
				for index = seen + 1, prevCount do
					slots[index] = nil
				end
				lastSlots = slots
			else
				const built: { any } = table.create(seen)
				for _, row in rows do
					built[row[R_HELD]] = if hasItems then row else row[R_VAL]
				end
				lastSlots = built
			end
		end
		if out == nil then
			if dense and prev ~= nil and matchedPrefix == prevCount and seen == prevCount then
				return prev
			end
			const shrunk: { any } = table.create(matchedPrefix)
			if matchedPrefix > 0 and prev ~= nil then
				table.move(prev, 1, matchedPrefix, 1, shrunk)
			end
			if allInst and dense and matchedPrefix > 0 then
				lastFlatId =
					trackFlat(shrunk, matchedPrefix, false, matchedPrefix, lastFlatId, allRemovedGone, added == 0)
			else
				lastFlatId = nil
			end
			if dense then
				lastOut, lastOutCount = shrunk, matchedPrefix
			else
				lastOut, lastOutCount = nil, -1
			end
			return shrunk
		end
		if allInst and dense and seen > 0 then
			lastFlatId = trackFlat(
				out,
				seen,
				removed == 0 and added == 0 and seen == prevCount,
				matchedPrefix,
				lastFlatId,
				allRemovedGone,
				added == 0
			)
		else
			lastFlatId = nil
		end
		if dense then
			lastOut, lastOutCount = out, seen
		else
			lastOut, lastOutCount = nil, -1
		end
		return out
	end
	const function clearRowsUntracked(keepGen: number?)
		const slots = if keepGen == nil
				and not rebuildAborted
				and lastSlots ~= nil
				and #lastSlots == cacheN
			then lastSlots
			else nil
		cacheN, rebuildAborted, lastSlots = 0, true, nil
		destroyRowsBatch(rows, disposeExtra, keepGen, false, slots, hasItems)
	end
	const rawList = resolveRawSignal(list)
	const self = computed(function()
		const current = (if rawList ~= nil then getRawSignal(rawList) else read(list)) :: { any }
		gen, failure = gen + 1, nil
		if type(current) ~= "table" then
			lastOut, lastOutCount, lastFlatId = nil, -1, nil
			if cacheN > 0 or rebuildAborted or next(rows) ~= nil then
				const run = gen
				untrack(clearRowsUntracked, run)
				noteRemovedRows(dirtyBuf, born)
				if gen ~= run then
					return newest()
				end
				rebuildAborted = false
			end
			latest = if emptyFn ~= nil then untrack(renderFallback) else {}
			return latest :: { any }
		end
		const len = #current
		local items: any, plain: any, store: any = current, current, nil
		const mt: any = getmetatable(current)
		const iterFn: any = if type(mt) == "table" then mt.__iter else nil
		if type(iterFn) == "function" then
			items = setmetatable({ (iterFn :: (any) -> (any, any, any))(current) }, ITER_PROXY_MT)
			plain = rawOf[current]
			store = if plain ~= nil then current else nil
		end
		if not keyedByValue or len == 0 or plain == nil or plain[len] == nil or next(plain, len) ~= nil then
			plain, store = nil, nil
		end
		latest = untrack(runRebuild, items, len, plain, store)
		return latest :: { any }
	end)
	onInternalDestroy(self, function()
		destroyed, lastOut, lastOutCount, lastFlatId, latest, failure = true, nil, -1, nil, nil, nil
		clearFallback()
		clearRowsUntracked()
		const inner = rawget(self :: any, 1)
		if inner ~= nil then
			inner.rowsDestroyed = true
		end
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

```luau
Flux.forValue(names, function(index, name: string)
	return Flux.new "TextLabel" { Text = name, LayoutOrder = index }
end)
```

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
already-created rows stay cached until the next successful update. When `fallback` is provided,
mounts `fallback()` in a child [scope](https://flux.kohl.gg/guide/concepts/scopes) while `list` is empty.

```luau
Flux.forKey(items, function(item: Item) return item.id end, function(index, item: () -> Item)
	return Flux.new "TextLabel" { Text = function() return item().name end, LayoutOrder = index }
end)
```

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
function SelectorMT.get(self: SelectorData, key: any): boolean
	const watcher = self._watcher
	if watcher == nil then
		error("Flux.selector: cannot read a destroyed selector", 2)
	elseif if self._isSignal then isRawStale(self._watcherInner) else isStale(watcher) then
		raw(watcher :: any)
	end
	const equals: ((any, any) -> boolean)? = self._equals
	const tracking = isTracking()
	const active = self[3]
	if not tracking and equals == nil then
		return active ~= UNSET and active == key
	end
	const kt = type(key)
	const isPrim = kt == "number" or kt == "string" or kt == "boolean"
	const slot: any = if isPrim then (if kt == "number" and key ~= key then NAN_KEY else key) else keyToSlot(key)
	const nodes = self._nodes
	const node = nodes[slot]
	if node ~= nil then
		return getRawSignal(node)
	end
	const selected = if active == UNSET
		then false
		elseif equals ~= nil then untrack(equals, active, key)
		elseif isPrim or key == nil then active == key
		else gi.sameValue(active, key)
	if not tracking then
		return selected
	end
	const created, value, isLive = createSelectorNode(selected, self._evictSlot, slot)
	const isEqKey = not isPrim and equals == nil and (kt == "table" or kt == "userdata") and usesValueEq(key)
	nodes[slot], self[5] = created, self[5] + 1
	if isEqKey then
		self[7] += 1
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
		setRawSignal(self._sweepSignal, true, true)
	end
	return value
end
SelectorMT.__call = SelectorMT.get
--[[
Destroys the selector and disposes its internal watcher and per-key nodes.

[Open Documentation](https://flux.kohl.gg/guide/concepts/selectors#cleaning-up)
]]
function SelectorMT.Destroy(self: SelectorData)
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

```luau
const isSelected = Flux.selector(selectedId)
Flux.new "Frame" { Visible = function() return isSelected(item.id) end }
```

[Open Documentation](https://flux.kohl.gg/guide/concepts/selectors#creating-a-selector)
]]
const function selector<S, K>(source: S, equals: ((sourceValue: Graph.Unwrap<S>, key: K) -> boolean)?): Selector<K>
	const rawSource = resolveRawSignal(source)
	const sourceIsSignal = rawSource ~= nil
	const nodes: { [any]: any } = {}
	const pending: { [any]: any }, sweepSignal = {}, gi.rawSignal(false)
	local selDestroyed = false
	-- Lists every field so the table never has to grow. `Graph` reads the numbered ones: watcher, nodes, active, evict, count, nilKey, eqCount.
	const self: any = setmetatable({
		nil,
		nodes,
		UNSET,
		nil,
		0,
		NIL_KEY,
		0,
		_nodes = nodes,
		_pending = pending,
		_sweepSignal = sweepSignal,
		_eqSlots = nil,
		_equals = equals,
		_isSignal = sourceIsSignal,
		_evictSlot = nil,
		_watcher = nil,
		_watcherInner = nil,
	}, if equals == nil and sourceIsSignal then FastSelectorMT else SelectorMT)
	const function evictSlot(slot: any)
		if selDestroyed then
			return
		end
		const node = nodes[slot]
		if node ~= nil then
			nodes[slot] = nil
			self[5] -= 1
			const eqSlots = self._eqSlots
			if eqSlots ~= nil and eqSlots[slot] then
				eqSlots[slot] = nil
				self[7] -= 1
			end
			-- Invalidate dormant computeds before they can reconnect to a dead key.
			evictRawSignal(node)
		end
	end
	self._evictSlot, self[4] = evictSlot, evictSlot
	const function notifyKeys(prev: any, value: any)
		if equals == nil then
			if self[7] == 0 and not usesValueEq(prev) and not usesValueEq(value) then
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
		const value, prev = if sourceIsSignal then getRawSignal(rawSource) else read(source), self[3]
		if equals == nil and prev ~= UNSET then
			if rawequal(prev, value) then
				return
			elseif
				(type(prev) == "table" or type(prev) == "userdata" or prev ~= prev) and gi.sameValue(prev, value)
			then
				return
			end
		end
		self[3] = value
		if self[5] > 0 then
			const pt, vt = type(prev), type(value)
			if
				equals ~= nil
				or self[7] ~= 0
				or (pt ~= "number" and pt ~= "string" and pt ~= "boolean")
				or (vt ~= "number" and vt ~= "string" and vt ~= "boolean")
				or not gi.setKeyPair(nodes[prev], nodes[value])
			then
				untrack(notifyKeys, prev, value)
			end
		end
	end)
	const watcherInner = rawget(watcher :: any, 1)
	self._watcher, self._watcherInner, self[1] = watcher, watcherInner, watcherInner
	if equals == nil and sourceIsSignal then
		registerFastSelector(watcherInner, self)
	end
	const sweeper = effect(function()
		getRawSignal(sweepSignal)
		for node, slot in pending do
			if nodes[slot] == node then
				pruneRawSignal(node, evictSlot, slot)
			end
		end
		table.clear(pending)
	end)
	onInternalDestroy(watcher, function()
		selDestroyed = true
		sweeper:Destroy()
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

	```luau
	Flux.show(loggedIn, Menu, LoginButton)
	```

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

	```luau
	Flux.showKeyed(selectedItem, function(item)
		return Flux.new "TextLabel" { Text = item().name }
	end)
	```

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
