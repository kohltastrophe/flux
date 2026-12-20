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
const warn, gi = Compat.warn, Graph._internal
const computed, dispose, effect, newValue, raw, read, untrack, scope, withOwner, isTracking =
	Graph.computed,
	Graph.dispose,
	Graph.effect,
	Graph.signal,
	Graph.raw,
	Graph.read,
	Graph.untrack,
	Graph.scope,
	Graph.withOwner,
	Graph.isTracking
const set, nodePeek, destroyNode, signalGet, signalSet, isSignal, isRawStale, getCtx, isolate, kindOf, isStale, pruneWhenUnobserved =
	gi.Node.set,
	gi.Node.peek,
	gi.Node.Destroy,
	gi.signalGet,
	gi.signalSet,
	gi.isSignal,
	gi.isRawStale,
	gi.getCtx,
	gi.isolate,
	gi.kindOf,
	gi.isStale,
	gi.pruneWhenUnobserved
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
type MapperRow = { node: Node<any>, item: Node<any>?, mapped: any, gen: number, held: any, val: any }
--- @ignore
type SelectorData = { [string]: any }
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
const function destroyRow(row: MapperRow)
	destroyNode(row.node)
	dropNode(row.item)
	disposeExtra(row.mapped)
end
@native
const function keyToSlot(k: any): any
	return if k == nil then NIL_KEY elseif k ~= k then NAN_KEY else k
end
const function wireDriver(output: Node<any>, driver: Node<any>, onClean: () -> (), label: string): Node<any>
	output:onDestroy(function()
		driver:Destroy()
		onClean()
	end)
	if Graph.getOwner() ~= nil then
		Graph.cleanup(output)
	end
	const okPeek, peekErr = (pcall :: (any, any) -> (boolean, any))(nodePeek, driver)
	if not okPeek then
		warn(`[Flux] {label} branch error: {tostring(peekErr)}`)
	end
	return output
end
const function mount(
	source: any,
	selectBranch: (any, any, any, any) -> (any, any),
	argA: any,
	argB: any,
	argC: any
): Node<any>
	local activeKey: any, activeBranch: Node<any>?, lastValid: any, destroyed = UNSET, nil, nil, false
	local pendingKey: any, pendingValue: any, pendingFactory: any = nil, nil, nil
	const output = newValue(nil :: any)
	const function valueOf()
		const cur = read(source)
		const key = selectBranch(cur, argA, argB, argC)
		if key == activeKey or (key ~= key and activeKey ~= activeKey) then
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
		if key == activeKey or (key ~= key and activeKey ~= activeKey) then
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
	const function keyAllowed(k: type): boolean
		if keyType:is("any") or keyType:is("unknown") then
			return true
		elseif isOtherwiseKey(k) or matchesTarget(k, keyType) then
			return true
		elseif keyType:is("union") then
			for _, p in keyType:components() do
				if matchesTarget(k, p) then
					return true
				end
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
	const idx = map:indexer()
	if idx then
		const ik = idx.index
		if isOtherwiseKey(ik) then
			hasOtherwise = true
		elseif ik:is("union") then
			for _, p in ik:components() do
				if isOtherwiseKey(p) then
					hasOtherwise = true
				elseif not keyAllowed(p) then
					error("Flux.switch indexer key is not a valid case for source type")
				end
			end
		elseif not keyAllowed(ik) then
			error("Flux.switch indexer key is not a valid case for source type")
		end
		addRet(idx.readresult, keyType)
	end
	if #parts == 0 then
		return types.singleton(nil)
	end
	local exhaustive = hasOtherwise
	if not exhaustive then
		const arms = if keyType:is("union") then keyType:components() else { keyType }
		if #arms > 0 then
			exhaustive = true
			for _, arm in arms do
				if not (isStringSingleton(arm) and map:readproperty(arm) ~= nil) then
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
const function createMapper(
	list: any,
	mapFn: any,
	keyedByValue: boolean,
	keyOf: ((any) -> any)?,
	fallbackFn: any?
): Node<any>
	const map: (any, any) -> any = mapFn
	assert(type(mapFn) == "function", "mapFn must be a function")
	assert(fallbackFn == nil or type(fallbackFn) == "function", "fallback must be a function")
	const emptyFn: (() -> any)?, hasItems, rows: { [any]: MapperRow } = fallbackFn, keyOf ~= nil, {}
	local gen, cacheN, rebuildAborted, destroyed = 0, 0, false, false
	local fallbackOwner: Node<any>?, fallbackItem: any, fallbackOut: { any }? = nil, nil, nil
	local lastOut: { any }?, lastOutCount, rowA: any, rowB: any = nil, -1, nil, nil
	local curList: any, curOut: { any }?, curMatched, curSeen, curAdded, curLen = nil, nil, 0, 0, 0, 0
	const function build()
		const a, b = rowA, rowB
		rowA, rowB = nil, nil
		return map(a, b)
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
		lastOut, lastOutCount = nil, -1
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
	const function mountNewRow(key: any, index: any, value: any, held: any, curGen: number): (boolean, any)
		const node, activeCtx = newValue(held), getCtx()
		if activeCtx ~= nil then
			rawget(node :: any, 1).ctx = activeCtx
		end
		const itemNode: Node<any>? = if hasItems then newValue(value) else nil
		rowA, rowB =
			if hasItems then node elseif keyedByValue then node else index,
			if hasItems then itemNode elseif keyedByValue then value else node
		const ok, mapped = pcall(withOwner, node, build)
		if destroyed or not ok then
			rowA, rowB = nil, nil
			destroyNode(node)
			dropNode(itemNode)
			if destroyed then
				if ok then
					disposeExtra(mapped)
				end
				return true, nil
			end
			error(mapped, 0)
		end
		rows[key], curAdded =
			{ node = node, item = itemNode, mapped = mapped, gen = curGen, held = held, val = value }, curAdded + 1
		return false, mapped
	end
	@native
	const function buildLoop(): boolean
		const current, curGen, prev, prevCount, len = curList :: { [any]: any }, gen, lastOut, lastOutCount, curLen
		local matchedPrefix, seen, out = 0, 0, nil :: { any }?
		for index, value in current do
			if destroyed then
				curMatched, curSeen, curOut = matchedPrefix, seen, out
				return true
			end
			local key: any, held: any = index, value
			if keyedByValue then
				if value == nil then
					warn(
						`[Flux] Flux.{if keyOf then "forKey" else "forValue"}: nil item skipped; use Flux.forIndex for sparse lists`
					)
					continue
				end
				const rk = if keyOf ~= nil then (keyOf :: (any) -> any)(value) else value
				if keyOf ~= nil and rk ~= rk then
					warn("[Flux] Flux.forKey: NaN key fell back to item identity; keys must not be NaN")
					key = value
				else
					key = if rk == nil then value else rk
				end
				key, held = if key ~= key then NAN_KEY else key, index
			end
			const row = rows[key]
			local mapped: any
			if row ~= nil then
				if keyedByValue and row.gen == curGen then
					warn(
						if keyOf
							then "[Flux] Flux.forKey: duplicate keys share one mapped instance; keys must be unique"
							else "[Flux] Flux.forValue: duplicate values share one mapped instance (the value is the cache key); use Flux.forIndex"
					)
				else
					row.gen, seen = curGen, seen + 1
				end
				if row.held ~= held and (row.held == row.held or held == held) then
					row.held = held
					signalSet(row.node, held)
				end
				if hasItems and row.val ~= value and (row.val == row.val or value == value) then
					row.val = value
					signalSet(row.item, value)
				end
				mapped = row.mapped
			else
				seen += 1
				const aborted, built = mountNewRow(key, index, value, held, curGen)
				if aborted then
					curMatched, curSeen, curOut = matchedPrefix, seen, out
					return true
				end
				mapped = built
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
		curMatched, curSeen, curOut = matchedPrefix, seen, out
		return false
	end
	const function runRebuild(): { any }
		const mustScan = rebuildAborted
		rebuildAborted, curOut, curMatched, curSeen, curAdded = true, nil, 0, 0, 0
		const okLoop, abortedOrErr = pcall(buildLoop)
		const out, matchedPrefix, seen, added, prev, prevCount =
			curOut, curMatched, curSeen, curAdded, lastOut, lastOutCount
		curList, curOut = nil, nil
		if not okLoop then
			error(abortedOrErr, 0)
		elseif abortedOrErr then
			return {}
		end
		rebuildAborted = false
		if mustScan or seen ~= cacheN + added then
			local liveN = 0
			for k, r in rows do
				if r.gen ~= gen then
					rows[k] = nil
					destroyRow(r)
				else
					liveN += 1
				end
			end
			cacheN = liveN
		else
			cacheN += added
		end
		if seen == 0 and emptyFn ~= nil then
			return renderFallback()
		end
		clearFallback()
		if out == nil then
			if prev ~= nil and matchedPrefix == prevCount and seen == prevCount then
				return prev
			end
			const shrunk: { any } = table.create(matchedPrefix)
			if matchedPrefix > 0 and prev ~= nil then
				table.move(prev, 1, matchedPrefix, 1, shrunk)
			end
			lastOut, lastOutCount = shrunk, matchedPrefix
			return shrunk
		end
		lastOut, lastOutCount = out, seen
		return out
	end
	const function clearRowsUntracked()
		for _, r in rows do
			destroyRow(r)
		end
		table.clear(rows)
		cacheN, rebuildAborted = 0, false
	end
	const self = computed(function()
		const current = read(list) :: { any }
		if type(current) ~= "table" then
			lastOut, lastOutCount = nil, -1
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
		curList = if type(iterFn) == "function"
			then setmetatable({ (iterFn :: (any) -> (any, any, any))(current) }, ITER_PROXY_MT)
			else current
		return untrack(runRebuild)
	end)
	self:onDestroy(function()
		destroyed, lastOut, lastOutCount, curList = true, nil, -1, nil
		clearFallback()
		clearRowsUntracked()
	end)
	return self
end
--[[
Maps `list` by key or numeric index, running `mapFn(index, item)` once per slot and updating `item` in place when the
value changes. Clears deleted entries on rebuild, including sparse or dictionary keys past `#prev`. When `fallback` is
provided, mounts `fallback()` in a child [scope](https://flux.kohl.gg/guide/concepts/scopes) while `list` is empty.

[Open Documentation](https://flux.kohl.gg/guide/concepts/mapping#flux-forindex-keyed-by-index)
]]
const function forIndex(list: any, mapFn: any, fallbackFn: any?): Node<any>
	return createMapper(list, mapFn, false, nil, fallbackFn)
end

--[[
Maps `list` by item identity, running `mapFn(index, value)` once per unique value and updating `index` when an item
moves. Values must be unique (use `Flux.forIndex` for primitive or duplicate values). When `fallback` is provided,
mounts `fallback()` in a child [scope](https://flux.kohl.gg/guide/concepts/scopes) while `list` is empty.

[Open Documentation](https://flux.kohl.gg/guide/concepts/mapping#flux-forvalue-keyed-by-value)
]]
const function forValue(list: any, mapFn: any, fallbackFn: any?): Node<any>
	return createMapper(list, mapFn, true, nil, fallbackFn)
end

--[[
Maps `list` by `keyOf(item)`, running `mapFn(index, item)` once per unique key and updating both `index` and `item` in
place when entries move or rebuild. Entries whose key is `nil` fall back to item identity, and keys must be unique.
Clears deleted entries on rebuild, including sparse or dictionary keys past `#prev`. If `mapFn` throws mid-rebuild,
already-created rows stay cached until the next successful update or non-table reset. When `fallback` is provided,
mounts `fallback()` in a child [scope](https://flux.kohl.gg/guide/concepts/scopes) while `list` is empty.

[Open Documentation](https://flux.kohl.gg/guide/concepts/mapping#flux-forkey-keyed-by-function)
]]
const function forKey(list: any, keyOf: any, mapFn: any, fallbackFn: any?): Node<any>
	assert(type(keyOf) == "function", "keyOf must be a function")
	return createMapper(list, mapFn, true, keyOf, fallbackFn)
end

type SelectorSelf = { read __fluxSelector: true }

--[[
Keyed O(1) reactive selector returned by `Flux.selector`. Call `selector(key)` or `selector:get(key)` to track whether
`key` matches the source value.

[Open Documentation](https://flux.kohl.gg/guide/concepts/selectors)
]]
export type Selector<K> = setmetatable<
	{
		--- @ignore
		read __fluxSelector: true,
		--[[
	Reactively reads whether `key` matches the selector's source.

	[Open Documentation](https://flux.kohl.gg/guide/concepts/selectors#reading-a-selection)
	]]
		get: (self: SelectorSelf, key: K) -> boolean,
		--[[
	Destroys the selector and disposes its internal watcher and per-key nodes.

	[Open Documentation](https://flux.kohl.gg/guide/concepts/selectors#cleaning-up)
	]]
		Destroy: (self: SelectorSelf) -> (),
	},
	{ __call: (self: unknown, key: K) -> boolean }
>

--[[
Keyed O(1) reactive selection handle returned by `Flux.selector`. Notifies only keys whose selected status changes.

[Open Documentation](https://flux.kohl.gg/guide/concepts/selectors)

@class Selector
]]
const SelectorMT = {}
SelectorMT.__index = SelectorMT

--[[
Reactively reads whether `key` matches the selector's source.

[Open Documentation](https://flux.kohl.gg/guide/concepts/selectors#reading-a-selection)
]]
@native
function SelectorMT.get(self: SelectorData, key: any): boolean
	const watcher = self._watcher
	if watcher == nil then
		error("Cannot read a destroyed selector", 2)
	elseif if self._isSignal then isRawStale(self._watcherInner) else isStale(watcher) then
		raw(watcher)
	end
	const equals: ((any, any) -> boolean)? = self._equals
	if not isTracking() and equals == nil then
		return self._active ~= UNSET and self._active == key
	end
	const nodes, slot = self._nodes, keyToSlot(key)
	const node = nodes[slot]
	if node ~= nil then
		return signalGet(node)
	end
	const selected = if self._active == UNSET
		then false
		elseif equals ~= nil then equals(self._active, key)
		else self._active == key
	if not isTracking() then
		return selected
	end
	const created = newValue(selected)
	nodes[slot], self._count = created, self._count + 1
	const value = signalGet(created)
	const function evict()
		if nodes[slot] == created then
			nodes[slot] = nil
			self._count -= 1
			-- Invalidate dormant computeds before they can reconnect to a dead key.
			signalSet(created, false, true)
			destroyNode(created)
		end
	end
	if gi.isLiveTracking() then
		pruneWhenUnobserved(created, evict)
	else
		-- Let a cold computed keep its cached key until the next flush.
		const pending = self._pending
		pending[created] = evict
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
	dropNode(self._watcher)
end

--[[
Creates a keyed selector that tracks which key matches `source` in O(1) time (or O(observed keys) with a custom
`equals` comparator).

[Open Documentation](https://flux.kohl.gg/guide/concepts/selectors#creating-a-selector)
]]
const function selector<S, K>(source: S, equals: ((sourceValue: Graph.Unwrap<S>, key: K) -> boolean)?): Selector<K>
	const nodes: { [any]: Graph.Node<boolean> }, sourceIsSignal = {}, isSignal(source)
	const pending: { [any]: () -> () }, sweepSignal = {}, newValue(false)
	const self: any = setmetatable({
		_nodes = nodes,
		_pending = pending,
		_sweepSignal = sweepSignal,
		_count = 0,
		_equals = equals,
		_active = UNSET,
		_isSignal = sourceIsSignal,
	}, SelectorMT)
	local pendingPrev: any, pendingVal: any = nil, nil
	const function notifyKeys()
		const prev, value = pendingPrev, pendingVal
		if equals == nil then
			const pn = if prev ~= UNSET and prev == prev then nodes[keyToSlot(prev)] else nil
			if pn ~= nil then
				signalSet(pn, false)
			end
			const nn = if value == value then nodes[keyToSlot(value)] else nil
			if nn ~= nil then
				signalSet(nn, true)
			end
		else
			for k, node in nodes do
				signalSet(node, equals(value, if k == NIL_KEY then nil elseif k == NAN_KEY then 0 / 0 else k))
			end
		end
	end
	const watcher = effect(function()
		const value, prev = if sourceIsSignal then signalGet(source) else read(source), self._active
		if equals == nil and (prev == value or (prev ~= prev and value ~= value)) then
			return
		end
		self._active = value
		if self._count > 0 then
			pendingPrev, pendingVal = prev, value
			untrack(notifyKeys)
		end
	end)
	self._watcher, self._watcherInner = watcher, rawget(watcher :: any, 1)
	const sweeper = effect(function()
		signalGet(sweepSignal)
		for node, evict in pending do
			pruneWhenUnobserved(node, evict)
		end
		table.clear(pending)
	end)
	watcher:onDestroy(function()
		sweeper:Destroy()
		destroyNode(sweepSignal)
		for k, n in nodes do
			nodes[k] = nil
			destroyNode(n)
		end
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
		list: L,
		mapFn: (index: ListKey<L>, item: () -> ListItem<L>) -> U,
		fallback: (() -> F)?
	) -> Node<{ [ListKey<L> | FallbackKey<F>]: U | NonUnknown<F> }>,
	forValue = forValue :: <L, U, F>(
		list: L,
		mapFn: (index: () -> ListKey<L>, value: ListItem<L>) -> U,
		fallback: (() -> F)?
	) -> Node<{ [ListKey<L> | FallbackKey<F>]: U | NonUnknown<F> }>,
	forKey = forKey :: <L, U, F>(
		list: L,
		keyOf: (item: ListItem<L>) -> unknown,
		mapFn: (index: () -> ListKey<L>, item: () -> ListItem<L>) -> U,
		fallback: (() -> F)?
	) -> Node<{ [ListKey<L> | FallbackKey<F>]: U | NonUnknown<F> }>,
	selector = selector :: (<S>(source: S) -> Selector<Graph.Unwrap<S>>) & (<S, K>(source: S, equals: (sourceValue: Graph.Unwrap<S>, key: K) -> boolean) -> Selector<K>),
})
