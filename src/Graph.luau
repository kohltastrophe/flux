--!strict
--!optimize 2
--[[
Reactive graph core: signals hold values, computeds derive them lazily, effects react to them, and scopes own the
reactions and cleanups created inside them. The documented members are exported flat on `Flux`.

```luau
const count = Flux.signal(0)
const doubled = Flux.computed(function()
	return count() * 2
end)
Flux.effect(function()
	print(doubled())
end) -- prints 0, then 10 on the flush after `count:set(5)`
count:set(5)
```

[Open Documentation](https://flux.kohl.gg/guide/concepts/signals)
]]

const Clean = require("./Clean")
const Compat = require("./Compat")
const Context = require("./Context")
const Clock = require("./Clock")

const compatTypeof, traceback, warn = Compat.typeof, Compat.traceback, Compat.warn
const kindOf, register, isCleanable, clean =
	Clean._internal.kindOf, Clean._internal.register, Clean._internal.isCleanable, Clean._internal.clean

--[[
Value that `Flux.cleanup` or `Flux.dispose` can tear down: a callback, thread, `Instance`, `RBXScriptConnection`,
table with `Destroy`/`destroy`/`Disconnect`/`disconnect`, or dense/sparse numeric array of cleanables. Plain
non-numeric record tables are left untouched.

[Open Documentation](https://flux.kohl.gg/guide/concepts/effects#cleanup-with-flux-cleanup)
]]
export type Cleanable = Clean.Cleanable
--[[
Dynamic-scoped context handle created by `Flux.context`.

[Open Documentation](https://flux.kohl.gg/guide/concepts/context)
]]
export type Context<T> = Context.Context<T>

type node = any
type RunningFrame = { any } -- [1]=idx, [2]=newList, [3]=run, [4]=canCheck, [5]=written, [6]=prevEpoch

-- Slots 1..4: VALUE, HEIGHT, STAMP, OBSERVERS.
-- signal:   VALUE nil    CHANGED NOBS    SEEN                               | observers from SIG_OBS0+1
-- computed: VALUE HEIGHT STAMP OBSERVERS SEEN CHANGED FN NSRC NEXT CHILDREN | (source, back) from SRC1
-- effect:   E_FN  INF    STAMP E_NSRC    E_CHILDREN                         | (source, back) from E_SRC1
-- scope:    nil   SCOPE  INF   true      false false true false false CHILDREN
const VALUE, HEIGHT, STAMP, OBSERVERS, SEEN, CHANGED, FN, NSRC, NEXT, CHILDREN, SRC1 = 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11
const SIG_CHANGED, SIG_OBS0, SIG_OBS1, OBS1 = 3, 5, 6, 3
const E_FN, E_NSRC, E_CHILDREN, E_SRC1 = 1, 4, 5, 6
const INF, SCOPE, DEFERRED, STALE, ERRORED, LIVE_MAX_IDLE, LIVE_BASE = math.huge, -1, -1, -2, -3, -4, -1073741824
const RERUN_LIMIT, GUARD_PASSES, IDLE_IDX, DIVERGED, DISPOSED_NSRC = 100, 32, 1, 2, 2 ^ 30
const OWNER_TOKEN: any, SAME_VALUE: any, OUTER_ACTIVE: any, ACTIVATING: any, TOMB: any = {}, {}, {}, {}, {}
const CYCLE_ERR = "Flux detected a circular dependency between computeds"

local epoch, nFailed, heapMin, liveMax, heapMax = 1, 0, INF, LIVE_MAX_IDLE, 0
local weak: {
	erroredNode: any,
	liveHooks: number,
	liveDestroys: number,
	hookNodes: { [any]: boolean },
	destroyNodes: { [any]: boolean },
	failed: { [any]: any },
	eqSigs: { [any]: any },
	eqComps: { [any]: any },
	propTag: any,
	weakPropTag: any,
	attrTag: any,
	fnPropTag: any,
	fnAttrTag: any,
	fn1PropTag: any,
	fn1AttrTag: any,
	fnProbe: any,
	fnProbeBusy: boolean,
	bindFnNew: any,
	bindOnError: ((any, any) -> ())?,
	firePrune: (any) -> (),
	pushPrune: (any, any) -> (),
	recheckWeak: () -> (),
	dropHook: (any) -> (),
	dropDestroy: (any) -> (),
	runDisposer: (any, boolean) -> (),
	finishScope: (any, any, any, any, boolean, number, any, any, boolean, ...any) -> (any, ...any),
	hasPrunes: boolean,
	hasHooks: boolean,
	hasContexts: boolean,
	anyCleanups: boolean,
	pruneDefer: number,
	abortBindFn: (() -> ())?,
	instCleanTag: any,
	instCleanFn: ((any) -> ())?,
	instCleanMap: any,
	disposeFallbackFn: ((any) -> ())?,
	lastScopedInst: any,
	weakV: any,
	flatArrays: { [any]: any },
	recentOwnerRef: any,
	flushRecent: (() -> ())?,
}
do
	const wk = { __mode = "k" }
	const wv = table.freeze({ __mode = "v" })
	const fnPropTag = table.freeze({})
	weak = {
		erroredNode = nil :: any,
		liveHooks = 0,
		liveDestroys = 0,
		hookNodes = setmetatable({}, wk) :: any,
		destroyNodes = setmetatable({}, wk) :: any,
		failed = setmetatable({}, wk) :: any,
		eqSigs = setmetatable({}, wk) :: any,
		eqComps = setmetatable({}, wk) :: any,
		propTag = table.freeze({}),
		weakPropTag = table.freeze({}),
		attrTag = table.freeze({}),
		fnPropTag = fnPropTag,
		fnAttrTag = table.freeze({}),
		fn1PropTag = table.freeze({}),
		fn1AttrTag = table.freeze({}),
		fnProbe = { fnPropTag, INF, INF, E_SRC1, false, nil, nil } :: any,
		fnProbeBusy = false,
		bindFnNew = nil :: any,
		bindOnError = nil :: ((any, any) -> ())?,
		firePrune = nil :: any,
		pushPrune = nil :: any,
		recheckWeak = nil :: any,
		dropHook = nil :: any,
		dropDestroy = nil :: any,
		runDisposer = nil :: any,
		finishScope = nil :: any,
		hasPrunes = false,
		hasHooks = false,
		hasContexts = false,
		anyCleanups = false,
		pruneDefer = 0,
		abortBindFn = nil :: (() -> ())?,
		instCleanTag = nil :: any,
		instCleanFn = nil :: ((any) -> ())?,
		instCleanMap = nil :: any,
		disposeFallbackFn = nil :: ((any) -> ())?,
		lastScopedInst = setmetatable({}, wv) :: any,
		weakV = wv,
		flatArrays = setmetatable({}, wk) :: any,
		recentOwnerRef = nil :: any,
		flushRecent = nil :: (() -> ())?,
	}
end
-- Unallocated heights and drained buckets are both empty. Grow only on enqueue.
const heap: { any } = table.create(512, false)
-- Direct pushes link live computeds at their current height. Recheck those
-- properties and the dirty stamp after a queued node moves, detaches,
-- or settles early through a pull.
local checkHeap = false
local queue: { any }, queueHead, queueTail, queueCap, flushing = {}, 1, 0, 0, false
local wakeHook: (() -> ())? = nil
local batchDepth = 0
local passes, counted, anyReruns, compRunActive = 0, 0, false, false
const reruns: { [any]: number }, cycles: { [any]: number }, compRuns: { [any]: number } = {}, {}, {}

local curNode: any, curIdx, curNew: any, curRun, runId = nil, IDLE_IDX, nil, -1, 0
-- During a height-ordered drain the previous sources of a live reader
-- have settled before it runs. Any write, height change, pull, or escape
-- revokes that shortcut for the rest of the callback.
const NO_READER: any = table.create(SRC1, false)
local orderedReader: any = NO_READER
local hasDeferred = false
local curOwner: any, curChildren: any, ownerSet, evalNode: any = nil, nil, false, nil
local runningEffect: any, noEffect: any, selfWritten: any = nil, nil, nil
const activeEffects: { [any]: RunningFrame }, outerSlot: RunningFrame = {}, { 0, nil, -1, true, false, -1, nil }
local nestedRunning, effEpoch, outerEpoch, pullSelfNode: any, livePull = 0, -1, -1, nil, false
local pendingPrunes: { any }? = nil
local liveSigEquals, liveCompEquals, liveReactionChildren = 0, 0, 0
local hasHooks, hasDestroys, anyCleanups, hasSigEquals, slowCommit, ownExtra, hasEffContext =
	false, false, false, false, false, false, false
local hasContexts, hasFastBinds, slowPost = false, false, false
const currentContext, dispatchContext = Context._internal.current, Context._internal.dispatchFrom
const safeErrorCtx = Context.context(nil :: ((unknown) -> boolean)?)

@native
const function hasPending(): boolean
	return heapMin ~= INF or queueHead <= queueTail
end
@native
const function wakeIfPending()
	if wakeHook ~= nil and not flushing and hasPending() then
		(wakeHook :: () -> ())()
	end
end
@native
const function setCtx(frame: any)
	if hasContexts or frame ~= nil then
		Context._internal.setCurrent(frame)
	end
end
@native
const function isNodeObserved(n: any): boolean
	const h = n[HEIGHT]
	if h == nil then
		const obs = n[OBSERVERS]
		return obs ~= nil and obs > 0
	end
	return h ~= INF and h ~= SCOPE and n[OBSERVERS] ~= nil and n[OBSERVERS] ~= false
end
@native
const function isObserved(node: any): boolean
	return isNodeObserved(rawget(node, 1))
end
@native
const function currentOwner(): any
	return if ownerSet then curOwner else (curNode or curOwner)
end
@native
const function isDisposed(o: any): boolean
	const h = o[HEIGHT]
	return if h == nil then o[OBSERVERS] == nil else not o[if h == INF then E_FN else FN]
end
-- A raw comparison guards the NaN case without calling a table's __eq twice.
-- A vector with NaN components can also fail the raw comparison.
@native
const function bothNaN(a: any, b: any, ...: any): boolean
	return type(a) == "number" and a ~= a and type(b) == "number" and b ~= b
end
@native
const function sameVal(a: any, b: any): boolean
	return a == b or bothNaN(a, b)
end
@native
const function isLiveNode(n: any): boolean
	return n[OBSERVERS] ~= false and n[OBSERVERS] ~= nil
end
weak.dropHook = function(node: any)
	if weak.hookNodes[node] then
		weak.hookNodes[node] = nil
		const n = math.max(0, weak.liveHooks - 1)
		weak.liveHooks = n
		if n == 0 then
			hasHooks = false
			weak.hasHooks = false
		end
	end
end
weak.dropDestroy = function(node: any)
	if weak.destroyNodes[node] then
		weak.destroyNodes[node] = nil
		const n = math.max(0, weak.liveDestroys - 1)
		weak.liveDestroys = n
		if n == 0 then
			hasDestroys = false
		end
	end
end
weak.recheckWeak = function()
	if hasHooks and next(weak.hookNodes) == nil then
		weak.liveHooks, hasHooks, weak.hasHooks = 0, false, false
	end
	if hasDestroys and next(weak.destroyNodes) == nil then
		weak.liveDestroys, hasDestroys = 0, false
	end
end
weak.pushPrune = function(pr: any, arg: any)
	const list = pendingPrunes or {}
	pendingPrunes = list
	const k = #list
	list[k + 1], list[k + 2], list[k + 3] = true, pr, if arg ~= nil then arg else false
end
const function clearRange(t: any, from: number, to: number)
	for c = from, to do
		t[c] = nil
	end
end
const function noop() end

@native
const function maybeFlushPrunes()
	if pendingPrunes ~= nil and weak.pruneDefer == 0 and curNode == nil and nestedRunning == 0 and not flushing then
		while pendingPrunes ~= nil do
			const list = pendingPrunes
			pendingPrunes = nil
			for i = 1, #list, 3 do
				const target, fn: any, arg: any = list[i], list[i + 1], list[i + 2]
				if target == true then
					const pOwner, pSet, pCh = curOwner, ownerSet, curChildren
					curOwner, ownerSet, curChildren = nil, false, nil
					fn(arg)
					curOwner, ownerSet, curChildren = pOwner, pSet, pCh
				elseif target == false then
					fn()
				elseif not isDisposed(target) then
					if isNodeObserved(target) then
						target.prune = fn
						if arg ~= nil then
							target.pruneArg = arg
						end
						weak.hasPrunes = true
					else
						const pOwner, pSet, pCh = curOwner, ownerSet, curChildren
						curOwner, ownerSet, curChildren = nil, false, nil
						fn(arg)
						curOwner, ownerSet, curChildren = pOwner, pSet, pCh
					end
				end
			end
		end
	end
end
weak.firePrune = function(s: any)
	const p: ((any) -> ())? = s.prune
	if p == nil then
		return
	end
	const arg = s.pruneArg
	s.prune, s.pruneArg = nil, nil
	if weak.pruneDefer == 0 and curNode == nil and nestedRunning == 0 and not flushing then
		const pOwner, pSet, pCh = curOwner, ownerSet, curChildren
		curOwner, ownerSet, curChildren = nil, false, nil
		p(arg)
		curOwner, ownerSet, curChildren = pOwner, pSet, pCh
	else
		weak.pushPrune(p, arg)
	end
end
Context._internal.onChange(function(active)
	hasContexts, curChildren, weak.hasContexts = active, nil, active
end)

@native
const function recheckWave()
	checkHeap, orderedReader = true, NO_READER
end

@native
const function invalidateQueued(node: any)
	orderedReader = NO_READER
	if node[NEXT] then
		checkHeap = true
	end
end
@native
const function insert(node: any)
	if not node[NEXT] then
		recheckWave()
		const h = node[HEIGHT]
		node[NEXT], heap[h] = heap[h] or true, node
		if h < heapMin then
			heapMin, liveMax = h, h + LIVE_BASE
		end
		if h > heapMax then
			heapMax = h
		end
	end
end
@native
const function readThisRunFrom(r: any, idx: number, newList: any, run: number, s: any): boolean
	if run > 0 then
		const seen = s[SEEN]
		if seen == run then
			return true
		elseif idx == DIVERGED and (seen == nil or seen < run) then
			return false
		end
	end
	for i = if r[HEIGHT] == INF then E_SRC1 else SRC1, (if idx == DIVERGED then newList[1] else idx) - 2, 2 do
		if r[i] == s then
			return true
		end
	end
	if idx == DIVERGED then
		for i = 3, newList[2] do
			if newList[i] == s then
				return true
			end
		end
	end
	return false
end
const function checkCompRun(node: any, ...: any)
	compRunActive, anyReruns = true, true
	const cn = (compRuns[node] or 0) + 1
	compRuns[node] = cn
	if cn > RERUN_LIMIT then
		curNode, curIdx, curNew, evalNode = node, node[NSRC], nil, node
		error("Flux detected a cyclic or unstable computed during flush", 0)
	end
end
@native
const function markOne(o: any)
	if o[STAMP] ~= 0 then
		o[STAMP] = 0
		if o[HEIGHT] == INF then
			queueTail += 1
			queue[queueTail] = o
		else
			insert(o)
		end
	end
end
@native
const function scanOuterEffects(node: any, targetEff: any?, mark: boolean, ...: any): boolean
	const oe = outerSlot[7]
	if targetEff ~= nil then
		const f = if oe == targetEff then outerSlot else activeEffects[targetEff]
		if f ~= nil and (not f[4] or readThisRunFrom(targetEff, f[1], f[2], f[3], node)) then
			f[5] = true
		end
		return false
	end
	if oe ~= nil then
		if
			(not mark or not outerSlot[5])
			and outerSlot[4]
			and readThisRunFrom(oe, outerSlot[1], outerSlot[2], outerSlot[3], node)
		then
			if not mark then
				return true
			end
			outerSlot[5] = true
		end
		return false
	end
	for e, f in activeEffects do
		if (not mark or not f[5]) and f[4] and readThisRunFrom(e, f[1], f[2], f[3], node) then
			if not mark then
				return true
			end
			f[5] = true
		end
	end
	return false
end
@native
const function markOrDefer(o: any, src: any, re: any)
	if o == re then
		if curNode ~= nil or readThisRunFrom(o, curIdx, curNew, curRun, src) then
			selfWritten = o
		end
	elseif nestedRunning > 0 and (outerSlot[7] == o or activeEffects[o] ~= nil) then
		scanOuterEffects(src, o, true)
	else
		markOne(o)
	end
end
@native
const function markObservers(sig: any, n: number)
	const r, re = curNode, runningEffect
	for i = SIG_OBS1, n + SIG_OBS0 do
		const o = sig[i]
		if o ~= r then
			if re == nil then
				markOne(o)
			else
				markOrDefer(o, sig, re)
			end
		end
	end
end
@native
const function markSelf(node: any)
	const r = curNode
	if r and readThisRunFrom(r, curIdx, curNew, curRun, node) then
		if r[HEIGHT] == INF then
			selfWritten = r
		elseif r[OBSERVERS] ~= false then
			markOne(r)
		else
			r[STAMP] = 0
		end
	elseif r == nil then
		if
			runningEffect ~= noEffect
			and selfWritten ~= runningEffect
			and (evalNode == nil or evalNode == runningEffect)
			and readThisRunFrom(runningEffect, curIdx, curNew, curRun, node)
		then
			selfWritten = runningEffect
		elseif
			evalNode ~= nil
			and evalNode ~= runningEffect
			and evalNode[HEIGHT] ~= INF
			and evalNode[HEIGHT] ~= SCOPE
			and readThisRunFrom(evalNode, curIdx, curNew, curRun, node)
		then
			if evalNode[OBSERVERS] ~= false then
				if node[HEIGHT] == nil then
					markOne(evalNode)
				end
			else
				evalNode[STAMP] = 0
			end
		end
	end
	if nestedRunning > 0 and epoch ~= outerEpoch then
		scanOuterEffects(node, nil, true)
	end
end
const function pushOuterEffect(
	eff: any,
	idx: number,
	new: any,
	run: number,
	canChk: boolean,
	nextEp: number,
	setRun: boolean,
	...: any
): RunningFrame?
	if setRun and nestedRunning > 0 and (outerSlot[7] == eff or activeEffects[eff] ~= nil) then
		return nil
	end
	local frame: RunningFrame
	if nestedRunning == 0 then
		frame = outerSlot
		frame[1], frame[2], frame[3], frame[4], frame[5], frame[6], frame[7], outerEpoch =
			idx, new, run, canChk, false, outerEpoch, eff, nextEp
	else
		const oe = outerSlot[7]
		if oe ~= nil then
			activeEffects[oe], outerSlot[7] = outerSlot, nil
		end
		frame = { idx, new, run, canChk, false, outerEpoch }
		activeEffects[eff], outerEpoch = frame, -1
	end
	nestedRunning, noEffect = nestedRunning + 1, OUTER_ACTIVE
	if setRun then
		runningEffect = OUTER_ACTIVE
	end
	return frame
end
const function popOuterEffect(eff: any, frame: RunningFrame, ...: any): boolean
	const wasWritten = frame[5]
	outerEpoch, nestedRunning = frame[6], nestedRunning - 1
	if frame == outerSlot then
		if outerSlot[7] ~= nil then
			outerSlot[7] = nil
		else
			activeEffects[eff] = nil
		end
		outerSlot[2], outerSlot[4], outerSlot[5] = nil, true, false
	else
		activeEffects[eff] = nil
	end
	if nestedRunning == 0 then
		noEffect = nil
	end
	return wasWritten
end

-- Heights & hooks -----------------------------------------------------------------------------------------------------

const function bumpH(n: any, h: number)
	invalidateQueued(n)
	n[HEIGHT] = h
	if n[STAMP] <= LIVE_MAX_IDLE then
		n[STAMP] = h + LIVE_BASE
	end
end
const function callHook(fn: () -> (), kind: string)
	const ok, err = (xpcall :: (...any) -> (boolean, any))(fn, traceback)
	if not ok then
		warn(`[Flux] {kind} error:\n{err}`)
	end
end
local raiseVisit: (root: any, rootH: number?, target: any?) -> boolean
local relaxHeight: (root: any) -> ()
do
	const poolNode: { any }, poolH: { number } = {}, {}
	local busy = false
	@native
	const function minNodeHeight(n: any): number
		local maxH = 0
		for i = SRC1, n[NSRC] - 2, 2 do
			const s = n[i]
			if s then
				const sh = s[HEIGHT]
				if sh and sh > maxH then
					maxH = sh
				end
			end
		end
		return maxH + 1
	end
	@native
	function relaxHeight(root: any)
		const targetH = minNodeHeight(root)
		if targetH >= root[HEIGHT] then
			return
		end
		bumpH(root, targetH)
		const rootObs = root[OBSERVERS]
		if not rootObs or rootObs == ACTIVATING then
			return
		end
		const stNode, wasBusy = if busy then {} else poolNode, busy
		busy, stNode[1] = true, root
		local sp = 1
		while sp > 0 do
			const node = stNode[sp]
			stNode[sp], sp = nil, sp - 1
			const obs = node[OBSERVERS]
			if not obs or obs == ACTIVATING then
				continue
			end
			const isList = not obs[HEIGHT]
			for i = OBS1, if isList then obs[1] else OBS1 do
				const o = if isList then obs[i] else obs
				const oh = o[HEIGHT]
				if oh ~= INF and oh > 1 then
					const mh = minNodeHeight(o)
					if mh < oh then
						bumpH(o, mh)
						sp += 1
						stNode[sp] = o
					end
				end
			end
		end
		busy = wasBusy
	end
	@native
	function raiseVisit(root: any, rootH: number?, target: any?): boolean
		const repair = target == nil
		if not repair then
			if root == target then
				return false
			end
			bumpH(root, rootH :: number)
			const fo = root[OBSERVERS]
			if not fo or fo == ACTIVATING or (fo[HEIGHT] and fo[HEIGHT] > (rootH :: number)) then
				return true
			end
		end
		const stNode, stH, wasBusy = if busy then {} else poolNode, if busy then {} else poolH, busy
		const seen: any = if repair then {} else nil
		busy, stNode[1], stH[1] = true, root, rootH or root[HEIGHT]
		local sp = 1
		while sp > 0 do
			const node, h = stNode[sp], stH[sp]
			stNode[sp], sp = nil, sp - 1
			const obs = node[OBSERVERS]
			if repair then
				if seen[node] or not h or h == INF or not obs or obs == ACTIVATING then
					continue
				end
				seen[node] = true
			else
				if node == target then
					clearRange(stNode, 1, sp)
					busy = wasBusy
					return false
				elseif node ~= root then
					if node[HEIGHT] >= h then
						continue
					end
					bumpH(node, h)
				end
				if not obs or obs == ACTIVATING then
					continue
				end
			end
			const isList = not obs[HEIGHT]
			for i = OBS1, if isList then obs[1] else OBS1 do
				const o = if isList then obs[i] else obs
				const oh = o[HEIGHT]
				if repair then
					if oh ~= INF then
						if oh <= h then
							bumpH(o, h + 1)
							seen[o] = nil
						end
						sp += 1
						stNode[sp], stH[sp] = o, o[HEIGHT]
					end
				elseif oh <= h then
					sp += 1
					stNode[sp], stH[sp] = o, h + 1
				end
			end
		end
		busy = wasBusy
		return true
	end
end

local hookDepth = 0
local runHookNow: (fn: () -> (), kind: string) -> ()
local endHooks: (...any) -> ()
local fireHook: (n: any, ...any) -> ()
do
	const hookQueue: { any } = {}
	local hookHead, hookTail = 1, 0
	const function withHookCtx(fn: (() -> ())?, kind: string?)
		const pNode, pEval, pRun, pOwner, pSet, pCtx, pExtra, pCh =
			curNode, evalNode, runningEffect, curOwner, ownerSet, currentContext(), ownExtra, curChildren
		orderedReader, curNode, evalNode, runningEffect, curOwner, ownerSet, ownExtra, curChildren =
			NO_READER, nil, nil, noEffect, nil, false, false, nil
		setCtx(nil)
		if fn then
			callHook(fn, kind :: string)
		else
			while hookHead <= hookTail do
				const n = hookQueue[hookHead]
				hookQueue[hookHead], hookHead = nil, hookHead + 1
				const h = n.hooks
				if h then
					h[4] = false
					if h[5] then
						n.hooks = nil
					end
					const now = isNodeObserved(n)
					if now ~= h[3] then
						h[3] = now
						const f = h[if now then 1 else 2]
						if f then
							callHook(f, if now then "onObserved" else "onUnobserved")
						end
					end
				end
			end
			hookHead, hookTail = 1, 0
		end
		setCtx(pCtx)
		curNode, evalNode, runningEffect, curOwner, ownerSet, ownExtra, curChildren =
			pNode, pEval, pRun, pOwner, pSet, pExtra, pCh
	end
	runHookNow = withHookCtx :: any
	function endHooks(...: any)
		if hookDepth == 1 and hookTail >= hookHead then
			withHookCtx(nil, nil)
		end
		hookDepth -= 1
	end
	function fireHook(n: any, ...: any)
		const h = n.hooks
		if not h or (not h[1] and not h[2]) then
			return
		elseif not h[4] then
			h[4], hookTail = true, hookTail + 1
			hookQueue[hookTail] = n
		end
		if hookDepth == 0 then
			hookDepth = 1
			endHooks()
		end
	end
end

@native
const function fixBack(moved: any, s: any, oldJ: number, j: number)
	if moved[HEIGHT] == INF then
		if moved[E_SRC1] == s and moved[E_SRC1 + 1] == oldJ then
			moved[E_SRC1 + 1] = j
			return
		end
		for i = E_SRC1 + 2, moved[E_NSRC] - 2, 2 do
			if moved[i] == s and moved[i + 1] == oldJ then
				moved[i + 1] = j
				return
			end
		end
		return
	end
	if moved[SRC1] == s and moved[SRC1 + 1] == oldJ then
		moved[SRC1 + 1] = j
		return
	end
	for i = SRC1 + 2, moved[NSRC] - 2, 2 do
		if moved[i] == s and moved[i + 1] == oldJ then
			moved[i + 1] = j
			return
		end
	end
end

local freeNew: { any }? = {}
local goLive: (any, any) -> boolean
local goDead: (any) -> ()

-- Subscription & live/dead --------------------------------------------------------------------------------------------

@native
const function subscribe(s: any, o: any): number
	local sh = s[HEIGHT]
	if not sh then
		const n0 = s[OBSERVERS]
		if n0 == nil then
			return 0
		end
		const n = n0 + 1
		s[OBSERVERS], s[n + SIG_OBS0] = n, o
		if hasHooks and n == 1 and s.hooks ~= nil then
			fireHook(s)
		end
		return n
	elseif s == o then
		return -1
	end
	const list = s[OBSERVERS]
	local n
	if list == nil then
		return 0
	elseif not list then
		n = OBS1
		if not goLive(s, o) then
			return -1
		end
		sh = s[HEIGHT]
	elseif list == ACTIVATING then
		return -1
	elseif list[HEIGHT] then
		-- Leave room for a third reader when promoting a single observer.
		s[OBSERVERS], n = { 4, false, list, o, nil }, 4
	else
		n = list[1] + 1
		list[1], list[n] = n, o
	end
	if sh >= o[HEIGHT] then
		const oObs = o[OBSERVERS]
		if oObs and oObs ~= ACTIVATING then
			if not raiseVisit(o, sh + 1, s) then
				if not list then
					s[OBSERVERS] = false
					goDead(s)
				elseif list[HEIGHT] then
					s[OBSERVERS] = list
				else
					list[n], list[1] = nil, n - 1
				end
				if o[OBSERVERS] then
					raiseVisit(o)
				end
				return -1
			end
		else
			o[HEIGHT] = sh + 1
		end
	end
	return n
end

@native
const function unsubscribe(s: any, o: any, j: number)
	if not s[HEIGHT] then
		const n = s[OBSERVERS]
		if n == nil then
			return
		end
		const last = n + SIG_OBS0
		if j ~= n then
			const moved = s[last]
			s[j + SIG_OBS0] = moved
			fixBack(moved, s, n, j)
		end
		s[last], s[OBSERVERS] = nil, n - 1
		if n == 1 then
			if hasHooks and s.hooks ~= nil then
				fireHook(s)
			end
			if weak.hasPrunes and s.prune ~= nil then
				weak.firePrune(s)
			end
		end
		return
	end
	const list = s[OBSERVERS]
	if list == o then
		s[OBSERVERS] = false
		goDead(s)
		return
	elseif not list or list[HEIGHT] then
		return
	end
	const n = list[1]
	if j ~= n then
		const moved = list[n]
		list[j] = moved
		fixBack(moved, s, n, j)
	end
	list[n] = nil
	if n == OBS1 then
		s[OBSERVERS] = false
		goDead(s)
	else
		list[1] = n - 1
	end
end

@native
const function finishGoDead(node: any, hooked: boolean)
	const st = node[STAMP]
	if st <= liveMax or (st > 0 and heapMin == INF) then
		node[STAMP] = epoch
	elseif st <= LIVE_MAX_IDLE then
		epoch += 1
		node[STAMP] = epoch - 1
	elseif st == DEFERRED then
		node[STAMP] = 0
	elseif st == ERRORED then
		node[STAMP] = STALE
	end
	node[HEIGHT] = 1
	if hooked then
		if node.hooks ~= nil then
			fireHook(node)
		end
		endHooks()
	end
end

do
	const poolNode: { any }, poolI: { number }, poolHooked: { boolean } = {}, {}, {}
	local poolBusy = false
	@native
	const function finishGoLive(node: any, last: number, hooked: boolean)
		const st = node[STAMP]
		if st == epoch then
			node[STAMP] = node[HEIGHT] + LIVE_BASE
		elseif st ~= STALE and st ~= ERRORED then
			local dirty = st == 0 or st == DEFERRED
			if not dirty then
				for i = SRC1, last, 2 do
					const s = node[i]
					const c = if s[HEIGHT] then s[CHANGED] else s[SIG_CHANGED]
					if c == nil or c > st then
						dirty = true
						break
					end
				end
			end
			if dirty then
				node[STAMP], epoch = 0, epoch + 1
				insert(node)
				wakeIfPending()
			end
		end
		if hooked then
			if node.hooks ~= nil then
				fireHook(node)
			end
			endHooks()
		end
	end
	const function abortGoLive(
		rootObs: any,
		stNode: { any },
		stI: { number },
		stHooked: { boolean },
		wasBusy: boolean,
		sp: number,
		failI: number,
		repairRoot: boolean
	): boolean
		stI[sp] = failI
		for k = sp, 1, -1 do
			const n = stNode[k]
			stNode[k] = nil
			for j = stI[k] - 2, SRC1, -2 do
				unsubscribe(n[j], n, n[j + 1])
				n[j + 1] = 0
			end
			invalidateQueued(n)
			n[OBSERVERS] = false
			if stHooked[k] then
				endHooks()
			end
		end
		poolBusy = wasBusy
		if repairRoot and rootObs[HEIGHT] ~= INF and rootObs[OBSERVERS] then
			raiseVisit(rootObs)
		end
		return false
	end
	@native
	const function goLiveDeep(rootNode: any, rootObs: any, startI: number, rootHooked: boolean, ...: any): boolean
		const wasBusy = poolBusy
		const stNode, stI, stHooked =
			if wasBusy then {} else poolNode, if wasBusy then {} else poolI, if wasBusy then {} else poolHooked
		poolBusy = true
		local node, i, hooked, sp = rootNode, startI, rootHooked, 0
		while true do
			const last = node[NSRC] - 2
			local pushed = false
			while i <= last do
				const s = node[i]
				if not s[HEIGHT] then
					const n0 = s[OBSERVERS]
					if n0 then
						const n = n0 + 1
						s[OBSERVERS], s[n + SIG_OBS0], node[i + 1] = n, node, n
						if hooked and n == 1 and s.hooks ~= nil then
							fireHook(s)
						end
					else
						node[i + 1] = 0
					end
					i += 2
				elseif s[OBSERVERS] == false then
					sp += 1
					stNode[sp], stI[sp], stHooked[sp] = node, i, hooked
					hooked = hasHooks
					if hooked then
						hookDepth += 1
					end
					s[OBSERVERS] = if hooked then node else ACTIVATING
					node, i, pushed = s, SRC1, true
					break
				else
					const res = subscribe(s, node)
					if res < 0 then
						sp += 1
						stNode[sp], stI[sp], stHooked[sp] = node, i, hooked
						return abortGoLive(rootObs, stNode, stI, stHooked, wasBusy, sp, i, false)
					end
					node[i + 1], i = res, i + 2
				end
			end
			if not pushed then
				node[OBSERVERS] = if sp > 0 then stNode[sp] else rootObs
				if not hooked and node[STAMP] == epoch then
					node[STAMP] = node[HEIGHT] + LIVE_BASE
				else
					finishGoLive(node, last, hooked)
				end
				if sp == 0 then
					poolBusy = wasBusy
					return true
				end
				const p, pi, pHooked, sh = stNode[sp], stI[sp], stHooked[sp], node[HEIGHT]
				stNode[sp], sp = nil, sp - 1
				p[pi + 1] = OBS1
				if sh >= p[HEIGHT] then
					if p[OBSERVERS] == ACTIVATING then
						p[HEIGHT] = sh + 1
					elseif not raiseVisit(p, sh + 1, node) then
						sp += 1
						stNode[sp], stI[sp], stHooked[sp] = p, pi + 2, pHooked
						return abortGoLive(rootObs, stNode, stI, stHooked, wasBusy, sp, pi + 2, true)
					end
				end
				node, i, hooked = p, pi + 2, pHooked
			end
		end
	end
	@native
	function goLive(rootNode: any, rootObs: any): boolean
		const hooked, last = hasHooks, rootNode[NSRC] - 2
		if not hooked and last == SRC1 then
			const s = rootNode[SRC1]
			if not s[HEIGHT] then
				const n0 = s[OBSERVERS]
				if n0 then
					const n = n0 + 1
					s[OBSERVERS], s[n + SIG_OBS0], rootNode[SRC1 + 1] = n, rootNode, n
				else
					rootNode[SRC1 + 1] = 0
				end
				rootNode[OBSERVERS] = rootObs
				if rootNode[STAMP] == epoch then
					rootNode[STAMP] = rootNode[HEIGHT] + LIVE_BASE
				else
					finishGoLive(rootNode, last, false)
				end
				return true
			end
		end
		if hooked then
			hookDepth += 1
		end
		rootNode[OBSERVERS] = if hooked then rootObs else ACTIVATING
		for i = SRC1, last, 2 do
			const s = rootNode[i]
			if not s[HEIGHT] then
				const n0 = s[OBSERVERS]
				if n0 then
					const n = n0 + 1
					s[OBSERVERS], s[n + SIG_OBS0], rootNode[i + 1] = n, rootNode, n
					if hooked and n == 1 and s.hooks ~= nil then
						fireHook(s)
					end
				else
					rootNode[i + 1] = 0
				end
			elseif s[OBSERVERS] == false then
				return goLiveDeep(rootNode, rootObs, i, hooked)
			else
				const res = subscribe(s, rootNode)
				if res < 0 then
					for j = i - 2, SRC1, -2 do
						unsubscribe(rootNode[j], rootNode, rootNode[j + 1])
						rootNode[j + 1] = 0
					end
					invalidateQueued(rootNode)
					rootNode[OBSERVERS] = false
					if hooked then
						endHooks()
					end
					return false
				end
				rootNode[i + 1] = res
			end
		end
		rootNode[OBSERVERS] = rootObs
		if not hooked and rootNode[STAMP] == epoch then
			rootNode[STAMP] = rootNode[HEIGHT] + LIVE_BASE
		else
			finishGoLive(rootNode, last, hooked)
		end
		return true
	end
	@native
	const function goDeadDeep(root: any, startI: number, rootHooked: boolean, ...: any)
		const wasBusy = poolBusy
		const stNode, stI, stHooked =
			if wasBusy then {} else poolNode, if wasBusy then {} else poolI, if wasBusy then {} else poolHooked
		poolBusy = true
		local node, i, hooked, sp = root, startI, rootHooked, 0
		while true do
			local pushed = false
			while i >= SRC1 do
				const s, j = node[i], node[i + 1]
				const obs = s[OBSERVERS]
				if obs == j and not hooked then
					s[j + SIG_OBS0], s[OBSERVERS], i = nil, j - 1, i - 2
					if j == 1 and weak.hasPrunes and s.prune ~= nil then
						weak.firePrune(s)
					end
				elseif obs == node then
					invalidateQueued(s)
					s[OBSERVERS] = false
					sp += 1
					stNode[sp], stI[sp], stHooked[sp] = node, i - 2, hooked
					hooked = hasHooks
					if hooked then
						hookDepth += 1
					end
					node, i, pushed = s, s[NSRC] - 2, true
					break
				else
					unsubscribe(s, node, j)
					i -= 2
				end
			end
			if not pushed then
				finishGoDead(node, hooked)
				if sp == 0 then
					poolBusy = wasBusy
					return
				end
				node, i, hooked = stNode[sp], stI[sp], stHooked[sp]
				stNode[sp], sp = nil, sp - 1
			end
		end
	end
	@native
	function goDead(root: any)
		orderedReader = NO_READER
		if root[NEXT] then
			checkHeap = true
		end
		const hooked = hasHooks
		if hooked then
			hookDepth += 1
		end
		for i = root[NSRC] - 2, SRC1, -2 do
			const s, j = root[i], root[i + 1]
			const obs = s[OBSERVERS]
			if obs == j and not hooked then
				s[j + SIG_OBS0], s[OBSERVERS] = nil, j - 1
				if j == 1 and weak.hasPrunes and s.prune ~= nil then
					weak.firePrune(s)
				end
			elseif obs == root then
				goDeadDeep(root, i, hooked)
				return
			else
				unsubscribe(s, root, j)
			end
		end
		if not hooked then
			const st = root[STAMP]
			if st <= liveMax or (st > 0 and heapMin == INF) then
				root[STAMP], root[HEIGHT] = epoch, 1
				return
			elseif st == DEFERRED then
				root[STAMP], root[HEIGHT] = 0, 1
				return
			end
		end
		finishGoDead(root, hooked)
	end
end

-- Reconcile & disposal ------------------------------------------------------------------------------------------------

local reconcile: (node: any, nslot: number, last: number, idx: number, newList: any, live: boolean, noThrow: boolean?) -> boolean
do
	const oldTail: { any } = {}
	local tailBusy = false
	@native
	const function indexTail(tail: { any }, last: number): { [any]: number }
		const positions = {}
		for j = 1, last, 2 do
			const dep = tail[j]
			if dep then
				positions[dep] = j
			end
		end
		return positions
	end
	@native
	const function dropDep(s: any, node: any, j: number)
		unsubscribe(s, node, j)
		if s[CHILDREN] == false then
			s[CHILDREN] = nil
		end
	end
	@native
	function reconcile(
		node: any,
		nslot: number,
		last: number,
		idx: number,
		newList: any,
		live: boolean,
		noThrow: boolean?
	): boolean
		const hooked = hasHooks and live
		if hooked then
			hookDepth += 1
		end
		local cycle, droppedHigh = false, false
		const curH = if live and nslot == NSRC then node[HEIGHT] else 0
		if not newList then
			if idx > last then
				if live then
					for i = last, idx - 2, 2 do
						const back = subscribe(node[i], node)
						if back < 0 then
							clearRange(node, i, idx - 1)
							idx, curIdx, curNew, cycle = i, i, nil, true
							break
						end
						node[i + 1] = back
					end
				end
			else
				for i = last - 2, idx, -2 do
					if live then
						const oldDep = node[i]
						if curH > 1 and oldDep[HEIGHT] == curH - 1 then
							droppedHigh = true
						end
						dropDep(oldDep, node, node[i + 1])
					end
					node[i], node[i + 1] = nil, nil
				end
			end
			node[nslot] = idx
		elseif not live then
			local k = idx
			for i = 3, newList[2] do
				node[k], node[k + 1], newList[i], k = newList[i], 0, nil, k + 2
			end
			freeNew, node[nslot] = newList, k
			clearRange(node, k, last - 1)
		else
			const nNew, nOld = newList[2], last - idx
			if nOld == 2 and nNew == 3 then
				const oldS, oldBack, s = node[idx], node[idx + 1], newList[3]
				newList[3], freeNew = nil, newList
				const back = subscribe(s, node)
				if back < 0 then
					curIdx, curNew, cycle = last, nil, true
				else
					node[idx], node[idx + 1] = s, back
					if curH > 1 then
						const oldH = oldS[HEIGHT]
						if oldH == curH - 1 and (not s[HEIGHT] or s[HEIGHT] < oldH) then
							droppedHigh = true
						end
					end
					unsubscribe(oldS, node, oldBack)
					if oldS[CHILDREN] == false then
						oldS[CHILDREN] = nil
					end
					if not hooked and not droppedHigh then
						return false
					end
				end
			else
				const tail, wasBusy = if tailBusy then {} else oldTail, tailBusy
				tailBusy = true
				table.move(node, idx, last - 1, 1, tail)
				local k, prevJ = idx, 1
				local positions: { [any]: number }? = nil
				for i = 3, nNew do
					const s = newList[i]
					newList[i] = nil
					local back, hint = 0, prevJ + 2
					if hint <= nOld and tail[hint] == s then
						back, tail[hint], prevJ = tail[hint + 1], false, hint
					else
						if nOld >= 2 * 32 then
							-- Index wide permutations on the first miss. A simple shift needs only the hint.
							const lookup = positions or indexTail(tail, nOld)
							positions = lookup
							const j = lookup[s]
							if j and tail[j] == s then
								back, tail[j], prevJ = tail[j + 1], false, j
							end
						else
							for j = 1, nOld, 2 do
								if tail[j] == s then
									back, tail[j], prevJ = tail[j + 1], false, j
									break
								end
							end
						end
						if back == 0 then
							const res = subscribe(s, node)
							if res < 0 then
								clearRange(newList, i + 1, nNew)
								curIdx, curNew, cycle = k, nil, true
								break
							end
							back, prevJ = res, if prevJ == 1 then -1 else prevJ
						end
					end
					node[k], node[k + 1], k = s, back, k + 2
				end
				freeNew, node[nslot] = newList, k
				clearRange(node, k, last - 1)
				for j = nOld - 1, 1, -2 do
					const oldDep = tail[j]
					if oldDep then
						tail[j] = false
						if curH > 1 and oldDep[HEIGHT] == curH - 1 then
							droppedHigh = true
						end
						dropDep(oldDep, node, tail[j + 1])
					end
				end
				tailBusy = wasBusy
			end
		end
		if hooked then
			endHooks()
		end
		if cycle then
			if noThrow then
				return true
			end
			error(CYCLE_ERR, 0)
		end
		if droppedHigh then
			relaxHeight(node)
		end
		return false
	end
end

@native
const function removeSource(o: any, src: any)
	const isEff = o[HEIGHT] == INF
	for i = if isEff then E_SRC1 else SRC1, o[if isEff then E_NSRC else NSRC] - 2, 2 do
		if o[i] == src then
			o[i] = TOMB
			return
		end
	end
end

local runProtected: (callbacks: { any }, oldValue: any, destroyed: boolean, kind: string) -> ()
do
	local cbIdx = 0
	const function runCallbacks(cbs: { any }, from: number, old: any, dest: boolean)
		const icTag, icFn = weak.instCleanTag, weak.instCleanFn
		for i = from, 1, -1 do
			cbIdx = i
			const cb = cbs[i]
			const ct = type(cb)
			if ct == "function" then
				(cb :: (any, boolean) -> ())(old, dest)
			elseif ct == "table" and icTag ~= nil and rawget(cb, 1) == icTag then
				(icFn :: (any) -> ())(cb)
			else
				clean(cb)
			end
		end
	end
	function runProtected(cbs: { any }, old: any, dest: boolean, kind: string)
		const pNode, pOwner, pSet, pIdx = curNode, curOwner, ownerSet, cbIdx
		orderedReader, curNode, curChildren, curOwner, ownerSet = NO_READER, nil, nil, nil, false
		local from = #cbs
		while from >= 1 do
			const ok, err = (xpcall :: (...any) -> (boolean, any))(runCallbacks, traceback, cbs, from, old, dest)
			if ok then
				break
			end
			warn(`[Flux] {kind} error:\n{err}`)
			from = cbIdx - 1
		end
		curNode, curOwner, ownerSet, cbIdx, curChildren = pNode, pOwner, pSet, pIdx, nil
	end
end

-- Keep the reverse link weak so retaining one child never retains its siblings.
const parents: { [any]: any } = setmetatable({}, { __mode = "kv" })
-- Only handles with independent lifetimes need an index for early removal.
-- Build per-list reverse indices lazily on the first early non-tail detach so
-- scopes that tear down in batch stay pure arrays with zero hash allocations.
@native
const function appendChild(list: any, child: any, detachable: boolean)
	const index = list[1] + 1
	list[1], list[index] = index, child
	if detachable then
		parents[child] = list
		if list.indexed then
			list[child] = index
		end
	end
end
const function detachChild(child: any)
	const list = parents[child]
	if not list then
		return
	end
	parents[child] = nil
	if list.disposing then
		return
	end
	const last = list[1]
	if list[last] == child then
		if list.indexed then
			list[child] = nil
		end
		list[last], list[1] = nil, last - 1
		return
	end
	local index: number? = nil
	if list.indexed then
		index = list[child]
		list[child] = nil
	elseif last <= 16 then
		for i = last - 1, 2, -1 do
			if list[i] == child then
				index = i
				break
			end
		end
	else
		list.indexed = true
		for i = 2, last do
			const item = list[i]
			if item == child then
				index = i
			elseif item ~= TOMB then
				list[item] = i
			end
		end
	end
	if index == nil then
		return
	end
	-- Preserve reverse teardown order. Pack only when at least half the slots are empty.
	list[index] = TOMB
	const holes = (list.holes or 0) + 1
	list.holes = holes
	if holes * 2 >= last - 1 then
		local write = 1
		const indexed = list.indexed
		for i = 2, last do
			const item = list[i]
			if item ~= TOMB then
				write += 1
				list[write] = item
				if indexed and list[item] then
					list[item] = write
				end
			end
		end
		for i = write + 1, last do
			list[i] = nil
		end
		list[1], list.holes = write, 0
	end
end
local disposeOne: (any) -> ()
local disposeChildList: (c: any, value: any, destroyed: boolean) -> ()
local disposeChildren: (owner: any, slot: number, value: any, destroyed: boolean) -> ()
local unfail: (node: any) -> boolean

do
	@native
	const function unsubSources(node: any, base: number, nsrc: number)
		for i = nsrc - 2, base, -2 do
			const s, back = node[i], node[i + 1]
			if s[OBSERVERS] == back and (not hasHooks or back > 1 or s.hooks == nil) then
				s[back + SIG_OBS0], s[OBSERVERS] = nil, back - 1
				if back == 1 and weak.hasPrunes and s.prune ~= nil then
					weak.firePrune(s)
				end
			else
				unsubscribe(s, node, back)
			end
			node[i], node[i + 1] = nil, nil
		end
	end
	@native
	function disposeChildList(c: any, value: any, destroyed: boolean)
		if c[1] == weak.instCleanTag then
			if curNode ~= nil or curOwner ~= nil then
				const pNode, pOwner, pSet = curNode, curOwner, ownerSet
				orderedReader, curNode, curChildren, curOwner, ownerSet = NO_READER, nil, nil, nil, false
				(weak.instCleanFn :: (any) -> ())(c)
				curNode, curOwner, ownerSet, curChildren = pNode, pOwner, pSet, nil
			else
				curChildren = nil
				(weak.instCleanFn :: (any) -> ())(c)
			end
			return
		end
		curChildren, c.disposing = nil, true
		const last = c[1]
		if
			not hasHooks
			and not hasDestroys
			and nFailed == 0
			and liveCompEquals == 0
			and liveReactionChildren == 0
			and not c.hasNested
			and last >= 2
		then
			const hasCtx, hasHoles, checkPrunes = c.hasContext, c.holes ~= nil and c.holes > 0, weak.hasPrunes
			-- Single reverse pass: effects/consumers created after their producers unlink them in L1 cache.
			local k = last
			while k >= 2 do
				const node = c[k]
				if hasHoles and node == TOMB then
					k -= 1
					continue
				end
				if hasCtx and node.ctx and node ~= curOwner and node ~= curNode then
					node.ctx = nil
				end
				if node[HEIGHT] == INF then
					const nsrc = node[E_NSRC]
					if nsrc ~= DISPOSED_NSRC then
						node[E_FN], node[STAMP], node[E_NSRC] = nil, INF, DISPOSED_NSRC
						if nsrc == E_SRC1 + 2 then
							const s = node[E_SRC1]
							if not s[HEIGHT] then
								const back = node[E_SRC1 + 1]
								if s[OBSERVERS] == back then
									s[back + SIG_OBS0], s[OBSERVERS] = nil, back - 1
									if checkPrunes and back == 1 and s.prune ~= nil then
										weak.firePrune(s)
									end
								else
									unsubscribe(s, node, back)
								end
							elseif s[OBSERVERS] == node and s[NSRC] == SRC1 + 2 then
								const ss = s[SRC1]
								if not ss[HEIGHT] then
									const sb = s[SRC1 + 1]
									if ss[OBSERVERS] == sb then
										ss[sb + SIG_OBS0], ss[OBSERVERS] = nil, sb - 1
										if checkPrunes and sb == 1 and ss.prune ~= nil then
											weak.firePrune(ss)
										end
									else
										unsubscribe(ss, s, sb)
									end
									if c[k - 1] == s and s[FN] ~= nil then
										if hasCtx and s.ctx and s ~= curOwner and s ~= curNode then
											s.ctx = nil
										end
										s[FN], s[STAMP], s[NSRC], s[VALUE], s[OBSERVERS], s[SRC1] =
											nil, LIVE_MAX_IDLE, DISPOSED_NSRC, nil, nil, nil
										if s[NEXT] then
											checkHeap = true
										end
										k -= 1
									else
										s[OBSERVERS] = false
										if s[NEXT] then
											checkHeap = true
										end
										finishGoDead(s, false)
									end
								else
									unsubscribe(s, node, node[E_SRC1 + 1])
								end
							else
								unsubscribe(s, node, node[E_SRC1 + 1])
							end
							node[E_SRC1] = nil
						elseif nsrc > E_SRC1 then
							for i = nsrc - 2, E_SRC1, -2 do
								const s, back = node[i], node[i + 1]
								if not s[HEIGHT] then
									if s[OBSERVERS] == back then
										s[back + SIG_OBS0], s[OBSERVERS] = nil, back - 1
										if checkPrunes and back == 1 and s.prune ~= nil then
											weak.firePrune(s)
										end
									else
										unsubscribe(s, node, back)
									end
								else
									unsubscribe(s, node, back)
								end
								node[i] = nil
							end
						end
					end
				else
					const obs = node[OBSERVERS]
					if not obs then
						const nsrc = node[NSRC]
						if nsrc ~= DISPOSED_NSRC then
							node[FN], node[STAMP], node[NSRC], node[VALUE], node[OBSERVERS] =
								nil, LIVE_MAX_IDLE, DISPOSED_NSRC, nil, nil
							if nsrc == SRC1 + 2 then
								node[SRC1] = nil
							else
								for i = SRC1, nsrc - 2, 2 do
									node[i] = nil
								end
							end
							if node[NEXT] then
								checkHeap = true
							end
						end
					else
						disposeOne(node)
					end
				end
				k -= 1
			end
			if anyCleanups and c.fns then
				runProtected(c.fns, value, destroyed, "cleanup")
			end
			return
		end
		for k = last, 2, -1 do
			disposeOne(c[k])
		end
		if anyCleanups and c.fns then
			runProtected(c.fns, value, destroyed, "cleanup")
		end
	end
	@native
	function disposeChildren(owner: any, slot: number, value: any, destroyed: boolean)
		const c = owner[slot]
		owner[slot] = false
		if owner[HEIGHT] ~= SCOPE then
			liveReactionChildren -= 1
		end
		weak.pruneDefer += 1
		disposeChildList(c, value, destroyed)
		weak.pruneDefer -= 1
		if pendingPrunes ~= nil and weak.pruneDefer == 0 then
			maybeFlushPrunes()
		end
	end
	const function runDestroys(node: any, destroys: { any }?, value: any)
		if destroys then
			weak.dropDestroy(node)
			runProtected(destroys, value, true, "onDestroy")
		end
	end
	const function finish(n: any)
		if hasHooks and n.hooks then
			const nh = n.hooks
			if nh[4] then
				nh[5] = true
			else
				n.hooks = nil
			end
			weak.dropHook(n)
		end
	end
	@native
	function disposeOne(node: any)
		if weak.recentOwnerRef ~= nil and weak.recentOwnerRef[1] == node then
			(weak.flushRecent :: () -> ())()
		end
		detachChild(node)
		if node.ctx and node ~= curOwner and node ~= curNode then
			node.ctx = nil
		end
		const h = node[HEIGHT]
		local value: any, destroys: { any }?, unobs: (() -> ())? = nil, nil, nil
		if h == nil then
			const n = node[OBSERVERS]
			if n == nil then
				return
			end
			const hooks, owned = node.hooks, node.owned
			destroys, value = node.destroys, node[VALUE]
			if hooks then
				weak.dropHook(node)
				if hooks[3] then
					unobs, hooks[1], hooks[2], hooks[3] = hooks[2], nil, nil, false
				end
			end
			if node.equals ~= nil then
				if weak.eqSigs[node] then
					weak.eqSigs[node] = nil
					liveSigEquals = math.max(0, liveSigEquals - 1)
					hasSigEquals = liveSigEquals > 0
				end
			end
			for i = SIG_OBS1, n + SIG_OBS0 do
				removeSource(node[i], node)
			end
			table.clear(node)
			if owned then
				weak.pruneDefer += 1
				disposeChildList(owned, value, true)
				weak.pruneDefer -= 1
				if pendingPrunes ~= nil and weak.pruneDefer == 0 then
					maybeFlushPrunes()
				end
			end
			if unobs then
				runHookNow(unobs, "onUnobserved")
			end
			runDestroys(node, destroys, value)
			return
		elseif h == SCOPE then
			if node[FN] == false then
				return
			end
			node[FN] = false
			if node[CHILDREN] then
				disposeChildren(node, CHILDREN, nil, true)
			end
			if queueCap > 4096 and queueHead > queueTail and curOwner == nil and curNode == nil and not flushing then
				queue, queueCap = {}, 0
			end
		else
			const isEff = h == INF
			const fnSlot, chSlot, nsrcSlot =
				if isEff then E_FN else FN, if isEff then E_CHILDREN else CHILDREN, if isEff then E_NSRC else NSRC
			if node[fnSlot] == nil then
				return
			end
			const hooked = hasHooks
			if hooked then
				hookDepth += 1
			end
			if not isEff then
				value = node[VALUE]
				if liveCompEquals > 0 and node.equals ~= nil then
					node.equals = nil
					if weak.eqComps[node] then
						weak.eqComps[node] = nil
						liveCompEquals = math.max(0, liveCompEquals - 1)
						slowCommit = liveCompEquals > 0 or nFailed > 0
					end
				end
				if nFailed > 0 then
					unfail(node)
				end
			end
			const obs, nsrc = if isEff then true else node[OBSERVERS], node[nsrcSlot]
			node[fnSlot], node[STAMP], node[nsrcSlot] = nil, if isEff then INF else LIVE_MAX_IDLE, DISPOSED_NSRC
			if node[chSlot] then
				disposeChildren(node, chSlot, value, true)
			end
			if isEff then
				unsubSources(node, E_SRC1, nsrc)
			else
				if obs then
					const isList = not obs[HEIGHT]
					for i = OBS1, if isList then obs[1] else OBS1 do
						removeSource(if isList then obs[i] else obs, node)
					end
					node[OBSERVERS] = false
					unsubSources(node, SRC1, nsrc)
					if hooked and node.hooks ~= nil then
						fireHook(node)
					end
				else
					clearRange(node, SRC1, nsrc - 1)
				end
				-- Cleanup can queue the node again before its sources are unlinked.
				invalidateQueued(node)
				node[VALUE], node[OBSERVERS] = nil, nil
			end
			if hooked then
				endHooks()
			end
		end
		finish(node)
		if hasDestroys and node.destroys then
			destroys, node.destroys = node.destroys, nil
			runDestroys(node, destroys, value)
		end
	end
end

@native
const function reap(o: any, ...: any)
	if weak.recentOwnerRef ~= nil and weak.recentOwnerRef[1] == o then
		(weak.flushRecent :: () -> ())()
	end
	o.ctx = nil
	const h = o[HEIGHT]
	if h == nil then
		const owned = o.owned
		if owned then
			o.owned = nil
			weak.pruneDefer += 1
			disposeChildList(owned, nil, true)
			weak.pruneDefer -= 1
			if pendingPrunes ~= nil and weak.pruneDefer == 0 then
				maybeFlushPrunes()
			end
		end
		return
	end
	const slot = if h == INF then E_CHILDREN else CHILDREN
	if o[slot] then
		disposeChildren(o, slot, nil, true)
	end
end

-- Evaluation, settling & pulling --------------------------------------------------------------------------------------

@native
const function notifyObservers(obs: any, node: any)
	const r, e, x, isList = curNode, evalNode, runningEffect, not obs[HEIGHT]
	for i = OBS1, if isList then obs[1] else OBS1 do
		const o = if isList then obs[i] else obs
		if o ~= r and o ~= e then
			if x == nil then
				markOne(o)
			else
				markOrDefer(o, node, x)
			end
		end
	end
end
@native
const function propagateChange(node: any, obs: any, deferred: boolean, isSelfPull: boolean)
	if isSelfPull then
		if nestedRunning > 0 and epoch ~= outerEpoch then
			scanOuterEffects(node, nil, true)
		end
	elseif curNode or evalNode or runningEffect ~= noEffect or (nestedRunning > 0 and epoch ~= outerEpoch) then
		markSelf(node)
	end
	if obs and not deferred then
		notifyObservers(obs, node)
		wakeIfPending()
	end
end
@native
const function markChanged(node: any, isSelfPull: boolean?)
	epoch += 1
	node[CHANGED] = epoch
	propagateChange(node, node[OBSERVERS], false, isSelfPull == true)
end
function unfail(node: any): boolean
	const at = weak.failed[node]
	if at == nil then
		return false
	end
	weak.failed[node], nFailed = nil, nFailed - 1
	if nFailed == 0 then
		slowCommit = liveCompEquals > 0
	end
	return at == node[CHANGED]
end
const function finishErrored(node: any, idx: number, newList: any, err: any, isSelfPull: boolean?)
	const targetIdx, isEff = if newList then newList[1] else idx, node[HEIGHT] == INF
	if not node[if isEff then E_FN else FN] then
		reap(node)
		return
	end
	const nslot = if isEff then E_NSRC else NSRC
	const last = node[nslot]
	if isEff then
		const efn = node[E_FN]
		if
			(efn == weak.fn1PropTag or efn == weak.fn1AttrTag)
			and (newList ~= nil or targetIdx ~= last or node[E_CHILDREN])
		then
			node[E_FN], node.fn, node.ref, node.prop, node.val =
				if efn == weak.fn1AttrTag then weak.fnAttrTag else weak.fnPropTag, node[8], node[9], node[10], node[11]
			node[8], node[9], node[10], node[11] = nil, nil, nil, nil
		end
	end
	if newList or targetIdx ~= last then
		const sIdx, sNew = curIdx, curNew
		const okRec, errRec = pcall(reconcile, node, nslot, last, targetIdx, newList, isEff or node[OBSERVERS] ~= false)
		curIdx, curNew = sIdx, sNew
		if not okRec then
			warn(`[Flux] error reconciling failed node dependencies:\n{errRec}`)
		end
	end
	if isEff then
		return
	end
	recheckWave()
	node.err, node[STAMP] = err, if node[OBSERVERS] then ERRORED else STALE
	markChanged(node, isSelfPull)
	if not weak.failed[node] then
		nFailed, slowCommit = nFailed + 1, true
	end
	weak.failed[node] = node[CHANGED]
end
@native
const function reconcileComputed(node: any, idx: number, last: number, newList: any): boolean
	if not node[FN] then
		node[VALUE] = nil
		reap(node)
		return false
	end
	reconcile(node, NSRC, last, if newList then newList[1] else idx, newList, node[OBSERVERS] ~= false)
	return node[FN] ~= nil
end
@native
const function changedSlow(node: any, new: any, prev: any, selfPull: boolean, ...: any): boolean
	-- The comparator has already decided. Never call a value's __eq again here.
	const eq = node.equals
	const changed = if eq == false then true elseif eq then not rawequal(new, SAME_VALUE) else not sameVal(new, prev)
	if nFailed > 0 and unfail(node) and not changed then
		markChanged(node, selfPull)
		if node[STAMP] ~= 0 then
			node[STAMP] = epoch
		end
	end
	return changed
end
@native
const function hasStaleSource(node: any, ep: number): boolean
	for i = SRC1, node[NSRC] - 2, 2 do
		const s = node[i]
		if s and s[HEIGHT] ~= nil then
			const st = s[STAMP]
			if st > liveMax and st ~= ep and not ((st == STALE or st == ERRORED) and s[CHANGED] == ep) then
				return true
			end
		end
	end
	return false
end
const function defaultChanged(a: any, b: any): boolean
	return a ~= b
end
const function failComputed(
	node: any,
	idx: number,
	newList: any,
	err: any,
	isSelfPull: boolean,
	pPullSelf: any,
	rPullSelf: any,
	rLivePull: boolean?,
	...: any
)
	if rLivePull ~= nil then
		pullSelfNode, livePull = rPullSelf, rLivePull
	else
		pullSelfNode = pPullSelf
	end
	finishErrored(node, idx, newList, err, isSelfPull)
	if rLivePull ~= nil then
		maybeFlushPrunes()
	else
		weak.erroredNode = node
	end
	error(err, 0)
end
const function compareComputed(
	node: any,
	new: any,
	prevVal: any,
	isSelfPull: boolean,
	pNode: any,
	pIdx: number,
	pNew: any,
	pEval: any,
	pPullSelf: any,
	rPullSelf: any,
	rLivePull: boolean?,
	...: any
): boolean
	if not slowCommit then
		if rawequal(new, prevVal) then
			return false
		elseif type(new) ~= type(prevVal) then
			return true
		end
	end
	const pOwner, hadExtra = curOwner, ownExtra or hasContexts
	local pCtx: any, pSet: boolean = nil, false
	if pOwner ~= nil then
		curOwner = nil
	end
	if hadExtra then
		pCtx, pSet = if hasContexts then currentContext() else nil, ownerSet
		ownerSet, ownExtra = false, false
		if pCtx ~= nil then
			setCtx(nil)
		end
	end
	local ok: boolean, res: any
	if slowCommit then
		ok, res = pcall(changedSlow, node, new, prevVal, isSelfPull)
	else
		ok, res = pcall(defaultChanged, new, prevVal)
	end
	curOwner, curChildren = pOwner, nil
	if hadExtra then
		if pCtx ~= nil or (hasContexts and currentContext() ~= nil) then
			setCtx(pCtx)
		end
		ownerSet, ownExtra = pSet, pSet or pCtx ~= nil
	elseif ownExtra then
		setCtx(nil)
		ownerSet, ownExtra = false, false
	end
	if ok then
		return res
	end
	curNode, curIdx, curNew, evalNode = pNode, pIdx, pNew, pEval
	failComputed(node, node[NSRC], nil, res, isSelfPull, pPullSelf, rPullSelf, rLivePull)
	return false
end
local runComputed: (node: any, rPullSelf: any, rLivePull: boolean?) -> ()
do
	@native
	const function runComputedSlow(node: any, rPullSelf: any, rLivePull: boolean?, startReruns: number, ...: any)
		if node[NEXT] then
			checkHeap = true
		end
		const pPullSelf = pullSelfNode
		const isSelfPull = pPullSelf == node
		pullSelfNode = nil
		local deferred, rerunsCount = startReruns == 0 and node[STAMP] == DEFERRED, startReruns
		if deferred and node[CHILDREN] == nil then
			node[CHILDREN] = false
		end
		while true do
			if node[CHILDREN] then
				node[STAMP] = epoch
				disposeChildren(node, CHILDREN, node[VALUE], false)
				if not node[FN] then
					break
				end
			end
			const pNode, pIdx, pNew, pRun, pEval, pOwner, pRunning =
				curNode, curIdx, curNew, curRun, evalNode, curOwner, runningEffect
			if pOwner ~= nil then
				curOwner = nil
			end
			const hadExtra = ownExtra or hasContexts
			local pCtx: any, pSet: boolean = nil, false
			if hadExtra then
				pCtx, pSet = if hasContexts then currentContext() else nil, ownerSet
				ownerSet, ownExtra = false, false
				if pCtx ~= nil then
					setCtx(nil)
				end
			end
			const effFrame = if pRunning ~= noEffect
					and selfWritten ~= pRunning
					and (pEval == nil or pEval == pRunning)
				then pushOuterEffect(pRunning, pIdx, pNew, pRun, true, effEpoch, true)
				else nil
			const startEp = epoch
			node[STAMP] = startEp
			orderedReader, evalNode, curRun, curNode, curIdx, curNew, curChildren =
				NO_READER, node, -1, node, SRC1, nil, nil
			const ok, new = pcall(node[FN], node[VALUE])
			const idx, newList = curIdx, curNew
			curNode, curIdx, curNew, curRun, curChildren, runningEffect, curOwner =
				pNode, pIdx, pNew, pRun, nil, pRunning, pOwner
			if hadExtra then
				if pCtx ~= nil or (hasContexts and currentContext() ~= nil) then
					setCtx(pCtx)
				end
				ownerSet, ownExtra = pSet, pSet or pCtx ~= nil
			elseif ownExtra then
				setCtx(nil)
				ownerSet, ownExtra = false, false
			end
			if effFrame ~= nil and popOuterEffect(pRunning, effFrame) then
				selfWritten = pRunning
			end
			if not ok then
				evalNode = pEval
				failComputed(node, idx, newList, new, isSelfPull, pPullSelf, rPullSelf, rLivePull)
			end
			local obs, last = node[OBSERVERS], node[NSRC]
			if idx ~= last then
				if not obs and idx > last then
					node[NSRC] = idx
				else
					if not node[FN] then
						node[VALUE] = nil
						reap(node)
						evalNode = pEval
						break
					end
					if
						reconcile(node, NSRC, last, if newList then newList[1] else idx, newList, obs ~= false, true)
					then
						curIdx, curNew, evalNode = pIdx, pNew, pEval
						failComputed(node, node[NSRC], nil, CYCLE_ERR, isSelfPull, pPullSelf, rPullSelf, rLivePull)
					end
					if not node[FN] then
						evalNode = pEval
						break
					end
					obs = node[OBSERVERS]
				end
			end
			const prevVal, epAfterFn = node[VALUE], epoch
			-- Keep evalNode = node and run comparison untracked before stamping clean so a
			-- throwing __eq metamethod routes through failComputed -> finishErrored(node, ...).
			local changed: boolean
			if not slowCommit then
				const nt = type(new)
				if nt == "number" then
					changed = new ~= prevVal and (new == new or type(prevVal) ~= "number" or prevVal == prevVal)
				elseif nt == "table" or nt == "userdata" then
					curNode, curIdx, curNew = nil, node[NSRC], nil
					changed = compareComputed(
						node,
						new,
						prevVal,
						isSelfPull,
						pNode,
						pIdx,
						pNew,
						pEval,
						pPullSelf,
						rPullSelf,
						rLivePull
					)
					curNode, curIdx, curNew = pNode, pIdx, pNew
					if not node[FN] then
						evalNode = pEval
						break
					end
					obs = node[OBSERVERS]
				else
					changed = new ~= prevVal
				end
			else
				curNode, curIdx, curNew = nil, node[NSRC], nil
				changed = compareComputed(
					node,
					new,
					prevVal,
					isSelfPull,
					pNode,
					pIdx,
					pNew,
					pEval,
					pPullSelf,
					rPullSelf,
					rLivePull
				)
				curNode, curIdx, curNew = pNode, pIdx, pNew
				if not node[FN] then
					evalNode = pEval
					break
				end
				obs = node[OBSERVERS]
			end
			evalNode = pEval
			const selfDirty = node[STAMP] == 0
			if not selfDirty then
				const cleanEp = if not changed
						and node[STAMP] == epoch
						and epoch == epAfterFn + 1
					then epoch
					else epAfterFn
				node[STAMP] = if obs and node[HEIGHT] <= heapMin
					then node[HEIGHT] + LIVE_BASE
					elseif startEp == epAfterFn or not hasStaleSource(node, epAfterFn) then cleanEp
					else startEp
			end
			if changed then
				node[VALUE] = new
				node[CHANGED] = epoch
				if
					(obs and not deferred)
					or (
						if isSelfPull
							then nestedRunning > 0
							else (pNode or pEval or pRunning ~= noEffect or nestedRunning > 0)
					)
				then
					propagateChange(node, obs, deferred, isSelfPull)
				end
			end
			if not selfDirty then
				break
			end
			deferred, rerunsCount = false, rerunsCount + 1
			if rerunsCount > RERUN_LIMIT then
				failComputed(
					node,
					node[NSRC],
					nil,
					"Flux detected a cyclic or unstable computed",
					isSelfPull,
					pPullSelf,
					rPullSelf,
					rLivePull
				)
			end
		end
		if rLivePull ~= nil then
			pullSelfNode, livePull = rPullSelf, rLivePull
		elseif pPullSelf ~= nil then
			pullSelfNode = pPullSelf
		end
	end
	@native
	function runComputed(node: any, rPullSelf: any, rLivePull: boolean?)
		if
			not node[CHILDREN]
			and not node[OBSERVERS]
			and nestedRunning == 0
			and not ownExtra
			and not hasContexts
			and not slowCommit
		then
			if node[NEXT] then
				checkHeap = true
			end
			const pPullSelf = pullSelfNode
			if pPullSelf ~= nil then
				pullSelfNode = nil
			end
			const pNode, pIdx, pNew, pRun, pEval, pOwner, pRunning, startEp =
				curNode, curIdx, curNew, curRun, evalNode, curOwner, runningEffect, epoch
			local pushedEff = false
			if pRunning ~= nil and selfWritten ~= pRunning and (pEval == nil or pEval == pRunning) then
				pushedEff = true
				outerSlot[1], outerSlot[2], outerSlot[3], outerSlot[4], outerSlot[5], outerSlot[6], outerSlot[7], outerEpoch, nestedRunning, noEffect, runningEffect =
					pIdx, pNew, pRun, true, false, outerEpoch, pRunning, effEpoch, 1, OUTER_ACTIVE, OUTER_ACTIVE
			end
			node[STAMP] = startEp
			orderedReader, evalNode, curRun, curNode, curIdx, curNew, curChildren, curOwner =
				NO_READER, node, -1, node, SRC1, nil, nil, nil
			const ok, new = pcall(node[FN], node[VALUE])
			const idx, newList = curIdx, curNew
			curNode, curIdx, curNew, curRun, curChildren, runningEffect, curOwner =
				pNode, pIdx, pNew, pRun, nil, pRunning, pOwner
			if ownExtra then
				setCtx(nil)
				ownerSet, ownExtra = false, false
			end
			if pushedEff then
				const wasWritten = outerSlot[5]
				outerEpoch, nestedRunning = outerSlot[6], nestedRunning - 1
				if outerSlot[7] ~= nil then
					outerSlot[7] = nil
				else
					activeEffects[pRunning] = nil
				end
				outerSlot[2], outerSlot[4], outerSlot[5] = nil, true, false
				if nestedRunning == 0 then
					noEffect = nil
				end
				if wasWritten then
					selfWritten = pRunning
				end
			end
			if not ok then
				evalNode = pEval
				failComputed(node, idx, newList, new, pPullSelf == node, pPullSelf, rPullSelf, rLivePull)
			end
			const last = node[NSRC]
			if idx ~= last then
				if not node[OBSERVERS] and idx > last then
					node[NSRC] = idx
				else
					if not node[FN] then
						node[VALUE] = nil
						reap(node)
						evalNode = pEval
						if rLivePull ~= nil then
							pullSelfNode, livePull = rPullSelf, rLivePull
						elseif pPullSelf ~= nil then
							pullSelfNode = pPullSelf
						end
						return
					end
					if
						reconcile(
							node,
							NSRC,
							last,
							if newList then newList[1] else idx,
							newList,
							node[OBSERVERS] ~= false,
							true
						)
					then
						curIdx, curNew, evalNode = pIdx, pNew, pEval
						failComputed(
							node,
							node[NSRC],
							nil,
							CYCLE_ERR,
							pPullSelf == node,
							pPullSelf,
							rPullSelf,
							rLivePull
						)
					end
					if not node[FN] then
						evalNode = pEval
						if rLivePull ~= nil then
							pullSelfNode, livePull = rPullSelf, rLivePull
						elseif pPullSelf ~= nil then
							pullSelfNode = pPullSelf
						end
						return
					end
				end
			end
			const prevVal, epAfterFn = node[VALUE], epoch
			const nt = type(new)
			if nt == "number" then
				evalNode = pEval
				const obs = node[OBSERVERS]
				if node[STAMP] ~= 0 then
					node[STAMP] = if obs and node[HEIGHT] <= heapMin
						then node[HEIGHT] + LIVE_BASE
						elseif startEp == epAfterFn or not hasStaleSource(node, epAfterFn) then epAfterFn
						else startEp
					if new ~= prevVal and (new == new or type(prevVal) ~= "number" or prevVal == prevVal) then
						node[VALUE], node[CHANGED] = new, epAfterFn
						if
							obs
							or (
								if pPullSelf == node
									then nestedRunning > 0
									else (pNode or pEval or pRunning ~= noEffect or nestedRunning > 0)
							)
						then
							propagateChange(node, obs, false, pPullSelf == node)
						end
					end
					if rLivePull ~= nil then
						pullSelfNode, livePull = rPullSelf, rLivePull
					elseif pPullSelf ~= nil then
						pullSelfNode = pPullSelf
					end
					return
				end
				if new ~= prevVal and (new == new or type(prevVal) ~= "number" or prevVal == prevVal) then
					node[VALUE], node[CHANGED] = new, epAfterFn
					if
						obs
						or (
							if pPullSelf == node
								then nestedRunning > 0
								else (pNode or pEval or pRunning ~= noEffect or nestedRunning > 0)
						)
					then
						propagateChange(node, obs, false, pPullSelf == node)
					end
				end
				pullSelfNode = pPullSelf
				runComputedSlow(node, rPullSelf, rLivePull, 1)
				return
			end
			local changed: boolean
			if nt == "table" or nt == "userdata" then
				curNode, curIdx, curNew = nil, node[NSRC], nil
				changed = compareComputed(
					node,
					new,
					prevVal,
					pPullSelf == node,
					pNode,
					pIdx,
					pNew,
					pEval,
					pPullSelf,
					rPullSelf,
					rLivePull
				)
				curNode, curIdx, curNew = pNode, pIdx, pNew
				if not node[FN] then
					evalNode = pEval
					if rLivePull ~= nil then
						pullSelfNode, livePull = rPullSelf, rLivePull
					elseif pPullSelf ~= nil then
						pullSelfNode = pPullSelf
					end
					return
				end
			else
				changed = new ~= prevVal
			end
			evalNode = pEval
			const obs, selfDirty = node[OBSERVERS], node[STAMP] == 0
			if not selfDirty then
				node[STAMP] = if obs and node[HEIGHT] <= heapMin
					then node[HEIGHT] + LIVE_BASE
					elseif startEp == epAfterFn or not hasStaleSource(node, epAfterFn) then epAfterFn
					else startEp
				if changed then
					node[VALUE], node[CHANGED] = new, epoch
					if
						obs
						or (
							if pPullSelf == node
								then nestedRunning > 0
								else (pNode or pEval or pRunning ~= noEffect or nestedRunning > 0)
						)
					then
						propagateChange(node, obs, false, pPullSelf == node)
					end
				end
				if rLivePull ~= nil then
					pullSelfNode, livePull = rPullSelf, rLivePull
				elseif pPullSelf ~= nil then
					pullSelfNode = pPullSelf
				end
				return
			end
			if changed then
				node[VALUE], node[CHANGED] = new, epoch
				if
					obs
					or (
						if pPullSelf == node
							then nestedRunning > 0
							else (pNode or pEval or pRunning ~= noEffect or nestedRunning > 0)
					)
				then
					propagateChange(node, obs, false, pPullSelf == node)
				end
			end
			pullSelfNode = pPullSelf
			runComputedSlow(node, rPullSelf, rLivePull, 1)
			return
		end
		runComputedSlow(node, rPullSelf, rLivePull, 0)
	end
end

-- stI: 0 = run now (dirty/DEFERRED), <0 = waiting on source at -i, >=SRC1 = scanning from i.
const pullPoolNode: { any }, pullPoolI: { number } = {}, {}
local pullPoolBusy = false
local pullGraph: (root: any) -> ()
do
	@native
	const function initSlot(n: any): number
		const st, live = n[STAMP], isLiveNode(n)
		return if (live and st == DEFERRED) or (not live and st <= 0) then 0 else SRC1
	end
	@native
	function pullGraph(root: any)
		const pNode, wasBusy = curNode, pullPoolBusy
		const stNode, stI = if wasBusy then {} else pullPoolNode, if wasBusy then {} else pullPoolI
		orderedReader, curNode, pullPoolBusy, stNode[1], stI[1] = NO_READER, nil, true, root, initSlot(root)
		local sp = 1
		while sp > 0 do
			const node = stNode[sp]
			local i, dirty, pushed = stI[sp], false, false
			const isLive = isLiveNode(node)
			if i < 0 then
				i = -i
				const s = node[i]
				if not s then
					stNode[sp], sp = nil, sp - 1
					continue
				end
				i = if s[CHANGED] == nil or s[CHANGED] > node[STAMP] then 0 else i + 2
			end
			if node[FN] and i > 0 then
				const stamp, last = node[STAMP], node[NSRC] - 2
				while i <= last do
					const s = node[i]
					if not s then
						break
					end
					const st, sh = s[STAMP], s[HEIGHT]
					const stale = sh ~= nil and st > liveMax and st ~= epoch
					if isLive then
						i += 2
						if stale and sh >= heapMin and (st ~= ERRORED or sh > heapMin) then
							stI[sp], sp = i, sp + 1
							stNode[sp], stI[sp], pushed = s, if st == DEFERRED then 0 else SRC1, true
							break
						end
					else
						if st == STALE or (stale and (st ~= ERRORED or (s[OBSERVERS] and sh > heapMin))) then
							const sLive = isLiveNode(s)
							if (sLive and (st == DEFERRED or st >= STALE or sh > heapMin)) or (not sLive and s[FN]) then
								stI[sp], sp = if st == STALE then 0 else -i, sp + 1
								stNode[sp], stI[sp], pushed = s, initSlot(s), true
								break
							elseif sLive and st ~= ERRORED then
								s[STAMP] = sh + LIVE_BASE
							elseif st == STALE then
								dirty = true
								break
							end
						end
						const c = if sh then s[CHANGED] else st
						if c == nil or c > stamp then
							dirty = true
							break
						end
						i += 2
					end
				end
			end
			if not pushed then
				stNode[sp], sp = nil, sp - 1
				if sp == 0 then
					curNode = pNode
				end
				if node[FN] then
					const st = node[STAMP]
					if i == 0 or (isLive and st <= 0 and st >= STALE) or (not isLive and dirty) then
						runComputed(node)
					elseif st ~= ERRORED then
						node[STAMP] = if isLive and node[HEIGHT] <= heapMin then node[HEIGHT] + LIVE_BASE else epoch
					end
				end
			end
		end
		pullPoolBusy, curNode = wasBusy, pNode
	end
end

@native
const function guarded(f: (any) -> (), node: any, check: number?, rPullSelf: any, rLivePull: boolean?)
	const pNode, pIdx, pNew, pRun, pEval, pRunning, pOuterEp =
		curNode, curIdx, curNew, curRun, evalNode, runningEffect, outerEpoch
	const hadEffFrame = pRunning ~= noEffect
		and nestedRunning > 0
		and (outerSlot[7] == pRunning or activeEffects[pRunning] ~= nil)
	const curPullSelf, curLivePull, hadExtra, pCtx, pOwner, pSet, wasPullBusy =
		pullSelfNode,
		livePull,
		ownExtra or hasContexts,
		if hasContexts then currentContext() else nil,
		curOwner,
		ownerSet,
		pullPoolBusy
	local ok, err = pcall(f, node)
	if ok then
		return
	end
	if not wasPullBusy and pullPoolBusy then
		pullPoolBusy = false
		table.clear(pullPoolNode)
	end
	const pre, idx, new = weak.erroredNode, curIdx, curNew
	weak.erroredNode = nil
	const e = pre or evalNode
	curNode, curIdx, curNew, curRun, evalNode, runningEffect, curChildren =
		pNode, pIdx, pNew, pRun, pEval, pRunning, nil
	const pushed = if not hadEffFrame
			and pRunning ~= nil
			and pRunning ~= OUTER_ACTIVE
		then (if outerSlot[7] == pRunning then outerSlot else activeEffects[pRunning])
		else nil
	if pushed ~= nil then
		const wasWritten = popOuterEffect(pRunning, pushed)
		outerEpoch = pOuterEp
		if wasWritten then
			selfWritten = pRunning
		end
	end
	setCtx(if hadExtra then pCtx else nil)
	curOwner, ownerSet, ownExtra, pullSelfNode, livePull =
		pOwner, if hadExtra then pSet else false, hadExtra, nil, false
	if pre == nil and e ~= pEval and e then
		finishErrored(e, idx, new, err, curPullSelf == e)
	end
	const st = e and e[STAMP]
	if check and check < 64 and e ~= node and (st == STALE or st == ERRORED) and node[FN] then
		const held = st == STALE
		if held then
			e[STAMP] = ERRORED
		end
		pullSelfNode, livePull = curPullSelf, curLivePull
		ok, err = pcall(guarded, f, node, check + 1, rPullSelf, rLivePull)
		if held and e[STAMP] == ERRORED then
			e[STAMP] = STALE
		end
		if ok then
			return
		end
	end
	pullSelfNode, livePull =
		if check ~= nil then rPullSelf else curPullSelf, if check ~= nil then rLivePull == true else curLivePull
	maybeFlushPrunes()
	error(err, 0)
end

@native
const function pull(node: any, forSelf: boolean?)
	const st, pLivePull, pPullSelf, live = node[STAMP], livePull, pullSelfNode, node[OBSERVERS]
	livePull = forSelf == true
		and (pLivePull or (curNode ~= nil and (curNode[HEIGHT] == INF or curNode[OBSERVERS] ~= false)))
	pullSelfNode = if forSelf then node else nil
	local fn: ((any) -> ())? = nil
	if st == ERRORED and node[FN] then
		if live and not flushing and curNode == nil and evalNode == nil then
			node[STAMP], fn = 0, pullGraph
		else
			if live and node[HEIGHT] > heapMin then
				guarded(pullGraph, node, 1, pPullSelf, pLivePull)
			end
			if node[STAMP] == ERRORED then
				pullSelfNode, livePull = pPullSelf, pLivePull
				if pendingPrunes ~= nil then
					maybeFlushPrunes()
				end
				error(node.err, 0)
			end
		end
	elseif ((st == 0 and not live) or (live and st == DEFERRED)) and node[FN] then
		runComputed(node, pPullSelf, pLivePull)
		if pendingPrunes ~= nil then
			maybeFlushPrunes()
		end
		return
	elseif st > 0 and live == false and node[FN] then
		-- Validate a dormant reader directly until a computed source needs settling.
		local dirty = false
		const nsrc = node[NSRC]
		if nsrc == SRC1 + 2 then
			const s = node[SRC1]
			if not s then
				fn = pullGraph
			else
				const stamp, height = s[STAMP], s[HEIGHT]
				if height and stamp > liveMax and stamp ~= epoch then
					fn = pullGraph
				else
					const changed = if height then s[CHANGED] else stamp
					if not changed or changed > st then
						dirty = true
					end
				end
			end
		else
			for i = SRC1, nsrc - 2, 2 do
				const s = node[i]
				if not s then
					fn = pullGraph
					break
				end
				const stamp, height = s[STAMP], s[HEIGHT]
				if height and stamp > liveMax and stamp ~= epoch then
					fn = pullGraph
					break
				end
				const changed = if height then s[CHANGED] else stamp
				if not changed or changed > st then
					dirty = true
					break
				end
			end
		end
		if dirty then
			runComputed(node, pPullSelf, pLivePull)
			if pendingPrunes ~= nil then
				maybeFlushPrunes()
			end
			return
		elseif not fn then
			node[STAMP] = epoch
		end
	elseif st == 0 or (live and (st >= STALE or node[HEIGHT] > heapMin)) or (not live and node[FN]) then
		fn = pullGraph
	elseif live then
		node[STAMP] = node[HEIGHT] + LIVE_BASE
	end
	if fn then
		guarded(fn, node, 1, pPullSelf, pLivePull)
	end
	pullSelfNode, livePull = pPullSelf, pLivePull
	if pendingPrunes ~= nil then
		maybeFlushPrunes()
	end
end

-- Effects, stabilization & flush --------------------------------------------------------------------------------------

const function runaway(e: any, ran: string)
	const fn = e[E_FN]
	if fn ~= nil then
		const s, l = (debug.info :: (any, string) -> (string, number))(fn, "sl")
		warn(`[Flux] an effect ({s}:{l}) {ran} in one flush and was disposed: does it write what it reads?`)
		disposeOne(e)
	end
end
@native
const function requeue(e: any, ...: any)
	const n = (reruns[e] or 1) + 1
	if n > RERUN_LIMIT then
		runaway(e, `ran {RERUN_LIMIT} times`)
	else
		reruns[e], anyReruns = n, true
		markOne(e)
		wakeIfPending()
	end
end
@native
const function restoreExec(
	n: any,
	idx: number,
	new: any,
	run: number,
	ev: any,
	ow: any,
	set: boolean,
	ch: any,
	ps: any,
	lp: boolean,
	ctx: any
)
	curNode, curIdx, curNew, curRun, evalNode, curOwner, ownerSet, curChildren = n, idx, new, run, ev, ow, set, ch
	pullSelfNode, livePull, ownExtra = ps, lp, set or ctx ~= nil
end
@native
const function execEffect(e: any, isSync: boolean): (boolean, any)
	if not isSync then
		for i = E_SRC1, e[E_NSRC] - 2, 2 do
			const s = e[i]
			if not s then
				break
			end
			const sh, sst = s[HEIGHT], s[STAMP]
			if
				sh
				and sst > liveMax
				and sst ~= epoch
				and (sst ~= ERRORED or sh > heapMin)
				and (s[OBSERVERS] or s[FN])
			then
				pullGraph(s)
				if not e[E_FN] then
					return true, nil
				end
			end
		end
		if e[STAMP] ~= 0 or not e[E_FN] then
			return true, nil
		end
	end
	const pNode, pIdx, pNew, pRun, pEval, pCtx =
		curNode, curIdx, curNew, curRun, evalNode, if hasContexts then currentContext() else nil
	const pPullSelf, pLivePull, pOwner, pSet, pCh = pullSelfNode, livePull, curOwner, ownerSet, curChildren
	const pRunning, pSelf, pEffEpoch = runningEffect, selfWritten, effEpoch
	curOwner, ownerSet = nil, false
	if not isSync then
		pullSelfNode, livePull = nil, false
		if e[E_CHILDREN] then
			disposeChildren(e, E_CHILDREN, nil, false)
			if not e[E_FN] then
				curOwner, pullSelfNode, livePull, ownerSet, ownExtra =
					pOwner, pPullSelf, pLivePull, pSet, pSet or pCtx ~= nil
				return true, nil
			end
		end
	end
	const outerFrame = if not isSync and pRunning ~= noEffect
		then pushOuterEffect(pRunning, pIdx, pNew, pRun, pEval == nil or pEval == pRunning, pEffEpoch, false)
		else nil
	e[STAMP], evalNode = INF, e
	if not isSync then
		setCtx(if hasEffContext then e.ctx else nil)
		effEpoch = if heapMin == INF and not slowCommit then epoch else -1
	end
	orderedReader, ownExtra, runningEffect, selfWritten, curNode, curIdx, curNew, curRun, curChildren =
		NO_READER, hasContexts and currentContext() ~= nil, if isSync then noEffect else e, nil, e, E_SRC1, nil, -1, nil
	const ok, err = pcall(e[E_FN])
	const idx, newList, wasSelf = curIdx, curNew, selfWritten == e
	setCtx(pCtx)
	effEpoch, runningEffect = pEffEpoch, pRunning
	if outerFrame ~= nil and popOuterEffect(pRunning, outerFrame) then
		requeue(pRunning)
	end
	if not ok then
		selfWritten = pSelf
		if not isSync then
			pullSelfNode, livePull = pPullSelf, pLivePull
			error(err, 0)
		end
		restoreExec(pNode, pIdx, pNew, pRun, pEval, pOwner, pSet, pCh, pPullSelf, pLivePull, pCtx)
		if newList then
			clearRange(newList, 3, newList[2])
			freeNew = newList
		end
		e[E_FN] = nil
		if e[E_CHILDREN] then
			disposeChildren(e, E_CHILDREN, nil, true)
		end
		return false, err
	end
	if wasSelf or selfWritten == nil or isSync then
		selfWritten = pSelf
	end
	if isSync then
		restoreExec(pNode, pIdx, pNew, pRun, pEval, pOwner, pSet, pCh, pPullSelf, pLivePull, pCtx)
		if not e[E_FN] or (idx == E_SRC1 and newList == nil and e[E_CHILDREN] == false) then
			e[E_FN] = nil
			return true, nil
		elseif idx == E_SRC1 and newList == nil then
			return true, e
		end
	elseif wasSelf and e[E_FN] then
		requeue(e)
	end
	const last = e[E_NSRC]
	if e[E_FN] and (isSync or idx ~= last) then
		if not isSync then
			curIdx, curNew = last, nil
		end
		reconcile(e, E_NSRC, last, if newList then newList[1] else idx, newList, true)
	end
	if isSync then
		if wasSelf and e[E_FN] then
			markOne(e)
			wakeIfPending()
		end
	else
		restoreExec(pNode, pIdx, pNew, pRun, pEval, pOwner, pSet, nil, pPullSelf, pLivePull, pCtx)
		if not e[E_FN] then
			reap(e)
		end
	end
	maybeFlushPrunes()
	return true, if isSync then e else nil
end
@native
const function runEffectNow(e: any)
	execEffect(e, false)
end
@native
const function syncEffect(fn: () -> ()): (boolean, any)
	const n: any = { fn, INF, INF, E_SRC1, false, nil, nil }
	if currentContext() ~= nil then
		n.ctx, hasEffContext = currentContext(), true
	end
	return execEffect(n, true)
end

local flush: () -> ()
do
	-- A deferred source can outlive a drain. Weak values keep dormant graphs collectible without weak-key hashing.
	local deferredList: { any } = setmetatable({}, weak.weakV)
	local deferredSeen: { [any]: boolean } = {}
	local deferredN, deferredCap = 0, 0
	local bindActive: any = nil
	local drainEffects: () -> ()
	@native
	const function deferNode(node: any): boolean
		node[STAMP] = DEFERRED
		const n = deferredN
		if n == 0 or deferredList[n] ~= node then
			deferredN = n + 1
			deferredList[n + 1] = node
		end
		hasDeferred, checkHeap, orderedReader = true, true, NO_READER
		return false
	end

	const function pruneDeferred(...: any)
		const n = deferredN
		const list = deferredList
		if n > deferredCap then
			deferredCap = n
		end
		local w = 0
		if n > 1 then
			for i = 1, n do
				const d = list[i]
				list[i] = nil
				if d ~= nil and d[STAMP] == DEFERRED and not deferredSeen[d] then
					deferredSeen[d] = true
					w += 1
					list[w] = d
				end
			end
			table.clear(deferredSeen)
		elseif n == 1 then
			const d = list[1]
			if d == nil or d[STAMP] ~= DEFERRED then
				list[1] = nil
			else
				w = 1
			end
		end
		if w == 0 and deferredCap > 256 then
			deferredList, deferredSeen, deferredCap = setmetatable({}, weak.weakV), {}, 0
		end
		deferredN, hasDeferred = w, w > 0
	end

	@native
	const function checkDeferOrDispose(node: any, obs0: any, children: any, ...: any): boolean
		if children then
			curNode = nil
			disposeChildren(node, CHILDREN, node[VALUE], false)
			return node[FN] ~= nil
		end
		const isList = not obs0[HEIGHT]
		for i = OBS1, if isList then obs0[1] else OBS1 do
			const o = if isList then obs0[i] else obs0
			const ost = o[STAMP]
			if (ost ~= 0 and ost ~= DEFERRED) or o[HEIGHT] == INF then
				return true
			end
		end
		return deferNode(node)
	end

	@native
	const function checkObsDeferred(node: any, obs0: any, children: any, ...: any): boolean
		if children then
			return checkDeferOrDispose(node, obs0, children)
		end
		const oh0 = obs0[HEIGHT]
		if oh0 then
			const st1 = obs0[STAMP]
			if (st1 == 0 or st1 == DEFERRED) and oh0 ~= INF then
				node[STAMP] = DEFERRED
				const n = deferredN
				if n == 0 or deferredList[n] ~= node then
					deferredN = n + 1
					deferredList[n + 1] = node
				end
				hasDeferred, checkHeap, orderedReader = true, true, NO_READER
				return false
			end
			return true
		end
		return checkDeferOrDispose(node, obs0, nil)
	end
	@native
	const function stabilizeReconcile(node: any, idx: number, last: number): boolean
		const newList = curNew
		curIdx, curNew = last, nil
		if not slowCommit and node[FN] then
			reconcile(node, NSRC, last, if newList then newList[1] else idx, newList, node[OBSERVERS] ~= false)
			if not node[FN] then
				orderedReader, curNode = NO_READER, nil
				return false
			end
		elseif not reconcileComputed(node, idx, last, newList) then
			orderedReader, curNode = NO_READER, nil
			return false
		end
		if node[STAMP] ~= 0 then
			node[STAMP] = if node[OBSERVERS] ~= false then node[HEIGHT] + LIVE_BASE else epoch
		end
		curIdx = node[NSRC]
		return true
	end

	@native
	const function stillReady(node: any, h: number, ...: any): boolean
		if node[HEIGHT] ~= h then
			insert(node)
			return false
		end
		return isLiveNode(node)
	end

	@native
	const function stabilizeEqSlow(node: any, new: any, old: any, ...: any): boolean
		curNode, evalNode = nil, node
		const same = new == old
		evalNode = nil
		return not same and node[FN] ~= nil
	end
	@native
	const function stabilizeChangedSlow(node: any, new: any, old: any, ...: any): boolean
		curNode, evalNode = nil, node
		const changed = changedSlow(node, new, old, false)
		evalNode = nil
		return changed and node[FN] ~= nil
	end
	const function postStabilizeSlow()
		if liveCompEquals > 0 and next(weak.eqComps) == nil then
			liveCompEquals, slowCommit = 0, nFailed > 0
		end
		if hasSigEquals and next(weak.eqSigs) == nil then
			liveSigEquals, hasSigEquals = 0, false
		end
		if hasHooks or hasDestroys then
			weak.recheckWeak()
		end
		if checkHeap then
			if hasDeferred then
				pruneDeferred()
			end
			-- Unowned failed memos can disappear from the weak table without calling unfail.
			if nFailed > 0 and next(weak.failed) == nil then
				nFailed, slowCommit = 0, liveCompEquals > 0
			end
			checkHeap = hasDeferred or nFailed > 0
		end
		slowPost = liveCompEquals > 0 or hasSigEquals or hasHooks or hasDestroys
	end

	@native
	const function stabilize(inDrain: boolean?)
		const hp, q, nested = heap, queue, nestedRunning
		if nested ~= 0 then
			checkHeap = true
		end
		curNew, curChildren = nil, nil
		local h = heapMin
		while h <= heapMax do
			local node = hp[h]
			if not node then
				const hMax = heapMax
				repeat
					h += 1
				until h > hMax or hp[h]
				heapMin = h
				if h > hMax then
					break
				end
				node = hp[h]
			end
			local lMax = h + LIVE_BASE
			liveMax = lMax
			repeat
				local nx = node[NEXT]
				if nx == true then
					hp[h], heapMin = false, h + 1
				else
					hp[h] = nx
				end
				node[NEXT] = false
				if
					(not checkHeap or (node[STAMP] == 0 and stillReady(node, h)))
					and (node[CHILDREN] == false or checkObsDeferred(node, node[OBSERVERS], node[CHILDREN]))
				then
					while true do
						node[STAMP], curRun, curNode, curIdx, orderedReader = lMax, -1, node, SRC1, node
						if checkHeap then
							orderedReader = NO_READER
						end
						const old = node[VALUE]
						const new = node[FN](old)
						const idx, last = curIdx, node[NSRC]
						if idx ~= last and not stabilizeReconcile(node, idx, last) then
							break
						end
						if not slowCommit then
							const nt = type(new)
							if nt == "number" then
								if new == old or (new ~= new and type(old) == "number" and old ~= old) then
									break
								end
							elseif nt == "table" or nt == "userdata" then
								if not stabilizeEqSlow(node, new, old) then
									break
								end
							elseif new == old then
								break
							end
						elseif not stabilizeChangedSlow(node, new, old) then
							break
						end
						node[VALUE] = new
						node[CHANGED] = epoch
						const obs = node[OBSERVERS]
						if nested ~= 0 then
							curNode = nil
							if epoch ~= outerEpoch then
								scanOuterEffects(node, nil, true)
							end
							if obs then
								notifyObservers(obs, node)
							end
							break
						end
						if obs then
							const oh = obs[HEIGHT]
							if oh then
								if obs[STAMP] ~= 0 then
									if oh == INF then
										obs[STAMP] = 0
										const qt = queueTail + 1
										queueTail, q[qt] = qt, obs
									elseif oh == heapMin and obs[CHILDREN] == false then
										h = oh
										nx = hp[oh] or true
										if nx == true then
											heapMin = oh + 1
										end
										lMax = oh + LIVE_BASE
										liveMax = lMax
										node = obs
										continue
									else
										obs[STAMP] = 0
										if not obs[NEXT] then
											obs[NEXT], hp[oh] = hp[oh] or true, obs
											if oh < heapMin then
												heapMin, liveMax = oh, oh + LIVE_BASE
											end
											if oh > heapMax then
												heapMax = oh
											end
										end
									end
								end
							else
								local qt, hMin, hMax = queueTail, heapMin, heapMax
								for i = OBS1, obs[1] do
									const o = obs[i]
									if o[STAMP] ~= 0 then
										o[STAMP] = 0
										const oH = o[HEIGHT]
										if oH == INF then
											qt += 1
											q[qt] = o
										elseif not o[NEXT] then
											o[NEXT], hp[oH] = hp[oH] or true, o
											if oH < hMin then
												hMin = oH
											end
											if oH > hMax then
												hMax = oH
											end
										end
									end
								end
								queueTail, heapMax = qt, hMax
								if hMin < heapMin then
									heapMin, liveMax = hMin, hMin + LIVE_BASE
								end
							end
						end
						break
					end
				end
				const nextH = heapMin
				if nextH == h then
					node = hp[h]
					if node ~= nx then
						checkCompRun(node)
					end
				else
					if nextH < h and hp[nextH] then
						checkCompRun(hp[nextH])
					end
					h = nextH
					break
				end
			until false
		end
		orderedReader, curNode, curIdx, heapMin, liveMax, heapMax = NO_READER, nil, IDLE_IDX, INF, LIVE_MAX_IDLE, 0
		if checkHeap or slowPost then
			if not slowPost and nFailed == 0 and deferredN == 1 and deferredCap <= 256 then
				const d = deferredList[1]
				if d == nil or d[STAMP] ~= DEFERRED then
					deferredList[1], deferredN, hasDeferred, checkHeap = nil, 0, false, false
				end
			else
				postStabilizeSlow()
			end
		end
		if not inDrain and queueHead <= queueTail then
			drainEffects()
		end
	end

	const function guard(tail: number, ...: any)
		for i = math.max(queueHead, counted + 1), tail do
			const e = queue[i]
			if e[STAMP] == 0 and e[E_FN] then
				const n = (cycles[e] or 0) + 1
				if n > RERUN_LIMIT then
					runaway(e, "kept re-running")
				else
					cycles[e] = n
				end
			end
		end
		counted, anyReruns = tail, true
	end
	@native
	const function reconcileEffectDeps(e: any, idx: number, last: number)
		if idx > last and not hasHooks and e[E_FN] then
			-- An append-only run has no previous edges to detach.
			while last < idx do
				const s = e[last]
				if not s[HEIGHT] then
					const n0 = s[OBSERVERS]
					if n0 ~= nil then
						const n = n0 + 1
						s[OBSERVERS], s[n + SIG_OBS0], e[last + 1] = n, e, n
					end
				elseif s[OBSERVERS] == false then
					if not goLive(s, e) then
						break
					end
					e[last + 1] = OBS1
				else
					const back = subscribe(s, e)
					if back < 0 then
						break
					end
					e[last + 1] = back
				end
				last += 2
			end
			e[E_NSRC] = last
			if last == idx then
				return
			end
		end
		const newList = curNew
		orderedReader, curNode, runningEffect, evalNode, curIdx, curNew = NO_READER, nil, noEffect, e, last, nil
		if e[E_FN] then
			reconcile(e, E_NSRC, last, if newList then newList[1] else idx, newList, true)
		end
		evalNode = nil
		if not e[E_FN] then
			reap(e)
		end
	end
	@native
	const function runFastBind(e: any, fn: any): boolean
		const propTag, weakPropTag, attrTag, weakV = weak.propTag, weak.weakPropTag, weak.attrTag, weak.weakV
		if fn == propTag or fn == weakPropTag or fn == attrTag then
			e[STAMP] = INF
			const ref = e[8]
			const target = if fn == propTag
				then ref
				elseif type(ref) == "table" and getmetatable(ref) == weakV then ref[1]
				else ref
			if target == nil then
				const s = e[E_SRC1]
				e[E_FN], e[E_NSRC], e[E_SRC1], e[8] = nil, DISPOSED_NSRC, nil, nil
				if s and s ~= TOMB then
					unsubscribe(s, e, e[E_SRC1 + 1])
				end
				return false
			end
			const s = e[E_SRC1]
			if s == TOMB then
				return false
			end
			if s[HEIGHT] ~= nil and s[STAMP] == ERRORED then
				curNode, curIdx = e, e[E_NSRC]
				error(s.err, 0)
			end
			orderedReader, curNode, runningEffect, bindActive = NO_READER, nil, noEffect, e
			if fn == attrTag then
				target:SetAttribute(e[5], s[VALUE])
			else
				target[e[5]] = s[VALUE]
			end
			bindActive = nil
			return heapMin ~= INF
		elseif fn == weak.fn1PropTag or fn == weak.fn1AttrTag then
			e[STAMP] = INF
			const ref = e[9]
			const target = if type(ref) == "table" and getmetatable(ref) == weakV then ref[1] else ref
			if target == nil then
				if e[E_CHILDREN] then
					disposeOne(e)
					return false
				end
				const s = e[E_SRC1]
				e[E_FN], e[E_NSRC], e[E_SRC1], e[8], e[9], e[11] = nil, DISPOSED_NSRC, nil, nil, nil, nil
				if s and s ~= TOMB then
					unsubscribe(s, e, e[E_SRC1 + 1])
				end
				return false
			end
			if e[E_CHILDREN] then
				runningEffect = noEffect
				disposeChildren(e, E_CHILDREN, nil, false)
				if not e[E_FN] then
					return heapMin ~= INF
				end
			end
			const userFn, prop, prevVal = e[8], e[10], e[11]
			curRun, runningEffect, curNode, curIdx = -1, e, e, E_SRC1
			orderedReader = if checkHeap then NO_READER else e
			local nextVal: any
			if hasEffContext and e.ctx then
				setCtx(e.ctx)
				ownExtra = true
				nextVal = userFn(prevVal)
				setCtx(nil)
				ownExtra = false
			else
				nextVal = userFn(prevVal)
			end
			const idx, last = curIdx, e[E_NSRC]
			if selfWritten == e then
				selfWritten = nil
				if e[E_FN] then
					requeue(e)
				end
			end
			if idx ~= last or curNew ~= nil or e[E_CHILDREN] then
				if e[E_FN] ~= nil then
					const isAttr1 = fn == weak.fn1AttrTag
					e[E_FN], e.fn, e.ref, e.prop, e.val =
						if isAttr1 then weak.fnAttrTag else weak.fnPropTag, userFn, ref, prop, prevVal
					e[8], e[9], e[10], e[11] = nil, nil, nil, nil
					if idx ~= last or curNew ~= nil then
						reconcileEffectDeps(e, idx, last)
					end
					if e[E_FN] ~= nil and nextVal ~= prevVal and not sameVal(nextVal, prevVal) then
						e.val = nextVal
						orderedReader, curNode, runningEffect, bindActive = NO_READER, nil, noEffect, e
						if isAttr1 then
							target:SetAttribute(prop, nextVal)
						else
							target[prop] = nextVal
						end
						bindActive = nil
					end
				else
					reconcileEffectDeps(e, idx, last)
				end
				return heapMin ~= INF
			end
			if e[E_FN] ~= nil and nextVal ~= prevVal and not sameVal(nextVal, prevVal) then
				e[11] = nextVal
				orderedReader, curNode, runningEffect, bindActive = NO_READER, nil, noEffect, e
				if fn == weak.fn1PropTag then
					target[prop] = nextVal
				else
					target:SetAttribute(prop, nextVal)
				end
				bindActive = nil
			end
			return heapMin ~= INF
		elseif fn == weak.fnPropTag or fn == weak.fnAttrTag then
			e[STAMP] = INF
			const ref = e.ref
			const target = if type(ref) == "table" and getmetatable(ref) == weak.weakV then ref[1] else ref
			if target == nil then
				disposeOne(e)
				return false
			end
			if e[E_CHILDREN] then
				runningEffect = noEffect
				disposeChildren(e, E_CHILDREN, nil, false)
				if not e[E_FN] then
					return heapMin ~= INF
				end
			end
			curRun, runningEffect, curNode, curIdx = -1, e, e, E_SRC1
			orderedReader = if checkHeap then NO_READER else e
			local nextVal: any
			if hasEffContext and e.ctx then
				setCtx(e.ctx)
				ownExtra = true
				nextVal = e.fn(e.val)
				setCtx(nil)
				ownExtra = false
			else
				nextVal = e.fn(e.val)
			end
			const idx, last = curIdx, e[E_NSRC]
			if selfWritten == e then
				selfWritten = nil
				if e[E_FN] then
					requeue(e)
				end
			end
			if idx ~= last then
				reconcileEffectDeps(e, idx, last)
			elseif e[E_FN] == nil and e[E_CHILDREN] then
				runningEffect = noEffect
				disposeChildren(e, E_CHILDREN, nil, true)
			end
			if e[E_FN] ~= nil then
				const prevVal = e.val
				if nextVal ~= prevVal and not sameVal(nextVal, prevVal) then
					e.val = nextVal
					orderedReader, curNode, runningEffect, bindActive = NO_READER, nil, noEffect, e
					if fn == weak.fnPropTag then
						target[e.prop] = nextVal
					else
						target:SetAttribute(e.prop, nextVal)
					end
					bindActive = nil
				end
			end
			return heapMin ~= INF
		end
		return false
	end
	@native
	const function drainEffectsSlow(q: { any }, start: number, tail: number, ...: any)
		const propTag = weak.propTag
		orderedReader, curNode, runningEffect = NO_READER, nil, noEffect
		for i = start, tail do
			const e = q[i]
			queueHead = i + 1
			local fn: any = e[E_FN]
			if e[STAMP] ~= 0 or not fn then
				continue
			end
			if fn == propTag then
				e[STAMP] = INF
				const s = e[E_SRC1]
				if s ~= TOMB and (s[HEIGHT] == nil or s[STAMP] ~= ERRORED) then
					bindActive = e
					e[8][e[5]] = s[VALUE]
					bindActive = nil
					if heapMin ~= INF then
						break
					end
					continue
				end
			end
			if hasFastBinds and type(fn) ~= "function" then
				if runFastBind(e, fn) then
					break
				end
				orderedReader, curNode, runningEffect = NO_READER, nil, noEffect
				continue
			end
			if e[E_CHILDREN] then
				runningEffect = noEffect
				disposeChildren(e, E_CHILDREN, nil, false)
				fn = e[E_FN]
				if not fn then
					if heapMin ~= INF then
						break
					end
					continue
				end
			end
			e[STAMP], curRun, runningEffect, curNode, curIdx = INF, -1, e, e, E_SRC1
			orderedReader = if checkHeap then NO_READER else e
			-- Both flush paths and error recovery enter the drain at root.
			if hasEffContext and e.ctx then
				setCtx(e.ctx)
				ownExtra = true
				fn()
				setCtx(nil)
				ownExtra = false
			else
				fn()
			end
			const idx, last = curIdx, e[E_NSRC]
			if selfWritten == e then
				selfWritten = nil
				if e[E_FN] then
					requeue(e)
				end
			end
			if idx ~= last then
				reconcileEffectDeps(e, idx, last)
			end
			orderedReader, curNode, runningEffect = NO_READER, nil, noEffect
			if heapMin ~= INF then
				break
			end
		end
	end
	@native
	function drainEffects()
		while true do
			const qh, tail = queueHead, queueTail
			if qh > tail then
				break
			end
			passes += 1
			if passes > GUARD_PASSES then
				guard(tail)
			end
			curNew, curChildren, effEpoch = nil, nil, if not slowCommit then epoch else -1
			const q = queue
			if not hasFastBinds and not hasEffContext and not checkHeap then
				for i = qh, tail do
					const e = q[i]
					queueHead = i + 1
					if e[STAMP] ~= 0 then
						continue
					end
					local fn: any = e[E_FN]
					if not fn then
						continue
					end
					if e[E_CHILDREN] then
						runningEffect = noEffect
						disposeChildren(e, E_CHILDREN, nil, false)
						fn = e[E_FN]
						if not fn then
							if heapMin ~= INF then
								break
							end
							if checkHeap then
								drainEffectsSlow(q, i + 1, tail)
								break
							end
							continue
						end
						if checkHeap then
							drainEffectsSlow(q, i, tail)
							break
						end
					end
					e[STAMP], curRun, runningEffect, curNode, curIdx, orderedReader = INF, -1, e, e, E_SRC1, e
					fn()
					const idx, last = curIdx, e[E_NSRC]
					if selfWritten == e then
						selfWritten = nil
						if e[E_FN] then
							requeue(e)
						end
					end
					if idx ~= last then
						reconcileEffectDeps(e, idx, last)
					end
					if heapMin ~= INF then
						break
					end
					if checkHeap then
						drainEffectsSlow(q, i + 1, tail)
						break
					end
				end
			else
				drainEffectsSlow(q, qh, tail)
			end
			orderedReader, curNode, curIdx, runningEffect = NO_READER, nil, IDLE_IDX, noEffect
			if queueHead > queueTail then
				if queueTail > 16384 then
					queue, queueCap = {}, 0
				elseif queueTail <= 4 then
					for i = 1, queueTail do
						q[i] = nil
					end
				elseif queueTail * 16 < queueCap then
					for i = 1, queueTail do
						q[i] = nil
					end
				else
					if queueTail > queueCap then
						queueCap = queueTail
					end
					table.clear(q)
				end
				queueHead, queueTail, counted = 1, 0, 0
				if heapMin == INF then
					break
				end
				stabilize(true)
			elseif heapMin ~= INF then
				stabilize(true)
			end
		end
		if slowPost and (hasHooks or hasDestroys) then
			weak.recheckWeak()
			slowPost = liveCompEquals > 0 or hasSigEquals or hasHooks or hasDestroys
		end
	end
	@native
	const function drain()
		if heapMin ~= INF then
			stabilize(true)
		end
		if queueHead <= queueTail then
			drainEffects()
		end
	end
	local rawError: any = nil
	const function drainTraceback(err: any): any
		rawError = err
		return traceback(err)
	end
	const function recover(err: any)
		local recoverCount = 0
		local ok = false
		repeat
			recoverCount += 1
			-- A failure in the last callback bypasses the normal end-of-batch clear.
			if queueHead > queueTail and queueTail > 0 then
				queue, queueCap, queueHead, queueTail, counted = {}, 0, 1, 0, 0
			end
			if pullPoolBusy then
				pullPoolBusy = false
				table.clear(pullPoolNode)
			end
			const failedBind = bindActive
			if failedBind ~= nil then
				bindActive = nil
				const bindErr = rawError
				rawError = nil
				orderedReader, curNode, curOwner, ownerSet, evalNode, curChildren, ownExtra, runningEffect, selfWritten =
					NO_READER, nil, nil, false, nil, nil, false, noEffect, nil
				setCtx(nil)
				const onErr = weak.bindOnError
				if onErr ~= nil then
					onErr(failedBind, bindErr)
				end
				ok, err = (xpcall :: (any, any) -> (boolean, any))(drain, drainTraceback)
				if ok then
					break
				end
				continue
			end
			const e, rawErr, idx = curNode or evalNode, rawError, curIdx
			checkHeap = true
			orderedReader, curNode, curOwner, ownerSet, evalNode, rawError, curChildren, ownExtra, runningEffect, selfWritten =
				NO_READER, nil, nil, false, nil, nil, nil, false, noEffect, nil
			setCtx(nil)
			if e then
				finishErrored(e, idx, curNew, rawErr)
				curNew = nil
				const h = e[HEIGHT]
				if (h == INF and e[E_FN]) or (h and h ~= SCOPE and e[FN] and not e[OBSERVERS]) then
					if
						recoverCount > RERUN_LIMIT
						or not (hasEffContext and e.ctx and dispatchContext(e.ctx, safeErrorCtx, rawErr))
					then
						warn(`[Flux] suppressed effect error:\n{err}`)
					end
				end
			end
			ok, err = (xpcall :: (any, any) -> (boolean, any))(drain, drainTraceback)
		until ok
		rawError = nil
	end
	const function clearReruns()
		table.clear(reruns)
		table.clear(cycles)
		anyReruns = false
		if compRunActive then
			table.clear(compRuns)
			compRunActive = false
		end
	end
	const function flushSlow()
		const baseCtx, pNode, pIdx, pNew, pRun, pEval = currentContext(), curNode, curIdx, curNew, curRun, evalNode
		const pPullSelf, pLivePull, pRunning, pSelf, pEffEpoch, pOwner, pSet =
			pullSelfNode, livePull, runningEffect, selfWritten, effEpoch, curOwner, ownerSet
		const outerFrame = if pRunning ~= noEffect
			then pushOuterEffect(pRunning, pIdx, pNew, pRun, pEval == nil or pEval == pRunning, pEffEpoch, false)
			else nil
		curNode, evalNode, curOwner, ownerSet, curChildren, pullSelfNode, livePull, effEpoch, runningEffect, selfWritten, ownExtra =
			nil, nil, nil, false, nil, nil, false, -1, noEffect, nil, false
		if baseCtx ~= nil then
			setCtx(nil)
		end
		const ok, err = (xpcall :: (any, any) -> (boolean, any))(drain, drainTraceback)
		local okFlush, flushErr: any = true, nil
		if not ok then
			okFlush, flushErr = pcall(recover, err)
		end
		if anyReruns then
			clearReruns()
		end
		passes = 0
		const outerWritten = if outerFrame ~= nil then popOuterEffect(pRunning, outerFrame) else false
		effEpoch, curNode, curIdx, curNew, curRun, evalNode, curChildren, pullSelfNode, livePull =
			pEffEpoch, pNode, pIdx, pNew, pRun, pEval, nil, pPullSelf, pLivePull
		setCtx(baseCtx)
		runningEffect, selfWritten, curOwner, ownerSet, ownExtra =
			pRunning, if outerWritten then pRunning else pSelf, pOwner, pSet, pSet or baseCtx ~= nil
		flushing = false
		if pendingPrunes ~= nil then
			maybeFlushPrunes()
		end
		if not okFlush then
			error(flushErr, 0)
		end
	end
	const function flushRecoverFast(err: any)
		const okRec, recErr = pcall(recover, err)
		curNew, curIdx, passes = nil, IDLE_IDX, 0
		if anyReruns then
			clearReruns()
		end
		flushing = false
		if pendingPrunes ~= nil then
			maybeFlushPrunes()
		end
		if not okRec then
			error(recErr, 0)
		end
	end
	@native
	function flush()
		if flushing then
			return
		end
		const hMin = heapMin
		if hMin == INF and queueHead > queueTail then
			return
		end
		-- A tracked pull always owns an active cursor (> IDLE_IDX), even while tracking is suspended.
		if curIdx == IDLE_IDX and evalNode == nil and curOwner == nil and not ownExtra and not hasContexts then
			flushing = true
			const ok, err = (xpcall :: (any, any) -> (boolean, any))(
				if hMin ~= INF then stabilize else drainEffects,
				drainTraceback
			)
			if ok then
				passes = 0
				if anyReruns then
					clearReruns()
				end
				flushing = false
				if pendingPrunes ~= nil then
					maybeFlushPrunes()
				end
				return
			end
			flushRecoverFast(err)
			return
		end
		if (evalNode ~= nil and evalNode[HEIGHT] ~= INF) or (curNode ~= nil and curNode[HEIGHT] ~= INF) then
			return
		end
		flushing = true
		flushSlow()
	end
end

-- Ownership & dependency tracking -------------------------------------------------------------------------------------

@native
const function childrenOf(o: any): any
	if weak.recentOwnerRef ~= nil and weak.recentOwnerRef[1] == o then
		(weak.flushRecent :: () -> ())()
	end
	const h = o[HEIGHT]
	const slot: any = if h == nil then "owned" elseif h == INF then E_CHILDREN else CHILDREN
	local c = o[slot]
	if not c then
		c = { 1 }
		o[slot] = c
		if h ~= nil and h ~= SCOPE then
			liveReactionChildren += 1
		end
	elseif h == nil and c[1] == weak.instCleanTag then
		c = { 1, fns = { c } }
		o.owned = c
	end
	return c
end

local attachChild: (node: any, detachable: boolean) -> ()
do
	@native
	const function attachSlow(node: any, detachable: boolean)
		const o = if ownExtra then currentOwner() else (curNode or curOwner)
		const ctx = if hasContexts then currentContext() else nil
		if o then
			const c = childrenOf(o)
			appendChild(c, node, detachable)
			const nh = node[HEIGHT]
			if nh == nil or nh == SCOPE then
				c.hasNested = true
			end
			if ctx then
				c.hasContext = true
			end
			if not ownExtra and not hasContexts and curNode == nil and not flushing and o[HEIGHT] == SCOPE then
				curChildren = c
			end
		end
		if ctx then
			const h = node[HEIGHT]
			node.ctx = ctx
			if h == INF then
				hasEffContext = true
			elseif h and h ~= SCOPE then
				const fn = node[FN]
				node[FN] = function(prev: any)
					const p, pe = currentContext(), ownExtra
					setCtx(ctx)
					ownExtra = true
					const v = fn(prev)
					setCtx(p)
					ownExtra = pe
					return v
				end
			end
		end
	end
	@native
	function attachChild(node: any, detachable: boolean)
		const c = curChildren
		if c then
			appendChild(c, node, detachable)
			const nh = node[HEIGHT]
			if nh == nil or nh == SCOPE then
				c.hasNested = true
			end
		elseif ownExtra or hasContexts or curNode or curOwner then
			attachSlow(node, detachable)
		end
	end
end

local track: (node: any) -> boolean
do
	local stampedRun, stampedTo = 0, 0
	@native
	const function trackSlow(node: any, r: any, run: number, new: any, idx: number, ...: any): boolean
		if new then
			if stampedRun ~= run then
				stampedRun = run
				for i = if r[HEIGHT] == INF then E_SRC1 else SRC1, new[1] - 2, 2 do
					r[i][SEEN] = run
				end
				for i = 3, new[2] do
					new[i][SEEN] = run
				end
				if node[SEEN] == run then
					return false
				end
			end
			node[SEEN] = run
			const n = new[2] + 1
			new[2], new[n] = n, node
			return true
		end
		local st = stampedTo
		if stampedRun ~= run then
			stampedRun, st = run, if idx < SRC1 or r[HEIGHT] == INF then E_SRC1 else SRC1
		end
		if st < idx then
			for i = st, idx - 2, 2 do
				r[i][SEEN] = run
			end
			if node[SEEN] == run then
				stampedTo = idx
				return false
			end
		end
		orderedReader, node[SEEN], stampedTo, curIdx = NO_READER, run, idx, DIVERGED
		const f = freeNew
		if f then
			freeNew, f[1], f[2], f[3], curNew = nil, idx, 3, node, f
		else
			curNew = { idx, 3, node }
		end
		return true
	end
	@native
	function track(node: any): boolean
		const r = curNode
		if node[OBSERVERS] == nil then
			return false
		elseif node == r then
			if node[OBSERVERS] or livePull then
				error(CYCLE_ERR, 0)
			end
			return false
		end
		const idx = curIdx
		-- For a second source a single comparison proves it is new. If a
		-- third arrives, stamp the prefix then, including the second source.
		if
			idx ~= DIVERGED
			and r[idx] == nil
			and (idx == E_SRC1 or idx == SRC1 or ((idx == E_SRC1 + 2 or idx == SRC1 + 2) and node ~= r[idx - 2]))
		then
			r[idx], r[idx + 1], curIdx = node, 0, idx + 2
			return true
		end
		local run = curRun
		if run <= 0 then
			run = runId + 1
			runId, curRun = run, run
		end
		const new = curNew
		if not new and r[idx] == nil then
			local st = stampedTo
			if stampedRun ~= run then
				stampedRun, st = run, if idx < SRC1 or r[HEIGHT] == INF then E_SRC1 else SRC1
			end
			if st < idx then
				for i = st, idx - 2, 2 do
					r[i][SEEN] = run
				end
				if node[SEEN] == run then
					stampedTo = idx
					r[idx] = false
					r[idx] = nil
					return false
				end
			end
			node[SEEN], r[idx], r[idx + 1], curIdx, stampedTo = run, node, 0, idx + 2, idx + 2
			return true
		end
		return trackSlow(node, r, run, new, idx)
	end
end

-- Reads, writes, lifecycle hooks & node wrappers ----------------------------------------------------------------------

@native
const function memoMiss(node: any, ...: any): any
	const r = curNode
	local forSelf = false
	if r then
		const i = curIdx
		if r[i] == node then
			curIdx, forSelf = i + 2, true
		elseif node[SEEN] ~= curRun then
			if (i == E_SRC1 or i == SRC1) and r[i] == nil and node ~= r and node[OBSERVERS] ~= nil then
				r[i], r[i + 1], curIdx, forSelf = node, 0, i + 2, true
			else
				forSelf = track(node)
			end
		end
	end
	const st = node[STAMP]
	if st > liveMax and st ~= epoch then
		if node[OBSERVERS] == false and node[FN] then
			if st == 0 then
				if forSelf then
					const pLivePull, pPullSelf = livePull, pullSelfNode
					if not pLivePull and (r[HEIGHT] == INF or r[OBSERVERS] ~= false) then
						livePull = true
					end
					pullSelfNode = node
					runComputed(node, pPullSelf, pLivePull)
				elseif livePull or pullSelfNode ~= nil then
					const pLivePull, pPullSelf = livePull, pullSelfNode
					livePull, pullSelfNode = false, nil
					runComputed(node, pPullSelf, pLivePull)
				else
					runComputed(node, nil, false)
				end
				if pendingPrunes ~= nil then
					maybeFlushPrunes()
				end
				return node[VALUE]
			elseif st > 0 then
				local dirty, needGraph = false, false
				const nsrc = node[NSRC]
				if nsrc == SRC1 + 2 then
					const s = node[SRC1]
					if not s then
						needGraph = true
					else
						const sst, sh = s[STAMP], s[HEIGHT]
						if sh and sst > liveMax and sst ~= epoch then
							needGraph = true
						else
							const c = if sh then s[CHANGED] else sst
							if not c or c > st then
								dirty = true
							end
						end
					end
				else
					for i = SRC1, nsrc - 2, 2 do
						const s = node[i]
						if not s then
							needGraph = true
							break
						end
						const sst, sh = s[STAMP], s[HEIGHT]
						if sh and sst > liveMax and sst ~= epoch then
							needGraph = true
							break
						end
						const c = if sh then s[CHANGED] else sst
						if not c or c > st then
							dirty = true
							break
						end
					end
				end
				if dirty then
					if forSelf then
						const pLivePull, pPullSelf = livePull, pullSelfNode
						if not pLivePull and (r[HEIGHT] == INF or r[OBSERVERS] ~= false) then
							livePull = true
						end
						pullSelfNode = node
						runComputed(node, pPullSelf, pLivePull)
					elseif livePull or pullSelfNode ~= nil then
						const pLivePull, pPullSelf = livePull, pullSelfNode
						livePull, pullSelfNode = false, nil
						runComputed(node, pPullSelf, pLivePull)
					else
						runComputed(node, nil, false)
					end
					if pendingPrunes ~= nil then
						maybeFlushPrunes()
					end
					return node[VALUE]
				elseif not needGraph then
					node[STAMP] = epoch
					return node[VALUE]
				end
			end
		end
		pull(node, forSelf)
	end
	return node[VALUE]
end
@native
const function pullValue(node: any, h: number): any
	if h == INF then
		if node[E_FN] and (node[STAMP] == 0 or heapMin ~= INF) then
			guarded(runEffectNow, node)
		end
		return nil
	elseif h ~= SCOPE and node[STAMP] > liveMax and node[STAMP] ~= epoch then
		pull(node)
	end
	return node[VALUE]
end
@native
const function getSignal(node: any): any
	const r = curNode
	if r then
		const i = curIdx
		if r[i] == node then
			curIdx = i + 2
			return node[VALUE]
		elseif node[SEEN] ~= curRun then
			track(node)
		end
	end
	return node[VALUE]
end
@native
const function getMemo(node: any): any
	const i = curIdx
	if orderedReader[i] == node then
		curIdx = i + 2
		return node[VALUE]
	elseif i == IDLE_IDX or node[SEEN] == curRun then
		const st = node[STAMP]
		if st <= liveMax or st == epoch then
			return node[VALUE]
		end
	end
	return (memoMiss(node))
end

@native
const function peekComputed(node: any): any
	if node[STAMP] > liveMax and node[STAMP] ~= epoch then
		pull(node)
	end
	return node[VALUE]
end
@native
const function getData(node: any): any
	const h = node[HEIGHT]
	return if h == nil then getSignal(node) elseif h ~= INF and h ~= SCOPE then getMemo(node) else pullValue(node, h)
end
@native
const function peekData(node: any): any
	return if node[HEIGHT] then pullValue(node, node[HEIGHT]) else node[VALUE]
end

@native
const function checkEquals(eq: (any, any) -> boolean, a: any, b: any, ...: any): boolean
	const pNode = curNode
	if pNode == nil then
		return eq(a, b)
	end
	const pEval = evalNode
	if pEval == nil and pNode ~= runningEffect then
		evalNode = pNode
	end
	orderedReader, curNode = NO_READER, nil
	const ok, same = pcall(eq, a, b)
	curNode, evalNode = pNode, pEval
	if not ok then
		error(same, 0)
	end
	return same
end
@native
const function sameValUntracked(a: any, b: any): boolean
	if rawequal(a, b) then
		return true
	elseif type(a) == "number" then
		return a ~= a and type(b) == "number" and b ~= b
	elseif (type(a) == "table" or type(a) == "userdata") and type(b) == type(a) then
		return if curNode ~= nil then checkEquals(sameVal, a, b) else a == b
	end
	return false
end
local setSignal: (node: any, value: any, force: boolean?) -> any
do
	@native
	const function equalSignalSlow(node: any, prev: any, value: any, ...: any): boolean
		if hasSigEquals then
			const eq = node.equals
			if eq ~= nil then
				return eq ~= false and checkEquals(eq, prev, value)
			end
		end
		if curNode == nil or (type(value) ~= "table" and type(value) ~= "userdata") then
			return prev == value or (not rawequal(value, value) and bothNaN(value, prev))
		end
		return rawequal(prev, value) or checkEquals(sameVal, prev, value)
	end
	@native
	const function setSignalSlow(node: any, n: number)
		if flushing then
			checkHeap, orderedReader = true, NO_READER
			if curNode == nil and n == 1 and runningEffect == noEffect and nestedRunning == 0 then
				const o = node[SIG_OBS1]
				if o[STAMP] ~= 0 then
					o[STAMP] = 0
					const h = o[HEIGHT]
					if h == INF then
						const qt = queueTail + 1
						queueTail, queue[qt] = qt, o
					elseif not o[NEXT] then
						const hp = heap
						o[NEXT], hp[h] = hp[h] or true, o
						if h < heapMin then
							heapMin, liveMax = h, h + LIVE_BASE
						end
						if h > heapMax then
							heapMax = h
						end
					end
				end
				if evalNode ~= nil and (curIdx ~= SRC1 + 2 or evalNode[SRC1] == node or curNew ~= nil) then
					markSelf(node)
				end
				return
			end
		end
		if n > 0 then
			markObservers(node, n)
			if wakeHook ~= nil and not flushing then
				(wakeHook :: () -> ())()
			end
		end
		markSelf(node)
	end
	@native
	function setSignal(node: any, value: any, force: boolean?): any
		const idx = curIdx
		if not force then
			const prev = node[VALUE]
			if not hasSigEquals and idx == IDLE_IDX then
				if
					prev == value
					or (type(value) == "number" and value ~= value and type(prev) == "number" and prev ~= prev)
				then
					return value
				end
			elseif equalSignalSlow(node, prev, value) then
				return value
			end
		end
		const n = node[OBSERVERS]
		if not n then
			return value
		end
		const ep = epoch + 1
		node[VALUE], epoch, node[SIG_CHANGED] = value, ep, ep
		if idx == IDLE_IDX and not flushing then
			if n == 1 then
				const o = node[SIG_OBS1]
				if o[STAMP] ~= 0 then
					o[STAMP] = 0
					const h = o[HEIGHT]
					if h == INF then
						const qt = queueTail + 1
						queueTail, queue[qt] = qt, o
					elseif not o[NEXT] then
						const hp = heap
						o[NEXT], hp[h] = hp[h] or true, o
						if h < heapMin then
							heapMin, liveMax = h, h + LIVE_BASE
						end
						if h > heapMax then
							heapMax = h
						end
					end
					if wakeHook ~= nil then
						(wakeHook :: () -> ())()
					end
				end
			elseif n > 1 then
				const hp, q = heap, queue
				local qt, hMin, hMax = queueTail, heapMin, heapMax
				for i = SIG_OBS1, n + SIG_OBS0 do
					const o = node[i]
					if o[STAMP] ~= 0 then
						o[STAMP] = 0
						const h = o[HEIGHT]
						if h == INF then
							qt += 1
							q[qt] = o
						elseif not o[NEXT] then
							o[NEXT], hp[h] = hp[h] or true, o
							if h < hMin then
								hMin = h
							end
							if h > hMax then
								hMax = h
							end
						end
					end
				end
				queueTail, heapMax = qt, hMax
				if hMin < heapMin then
					heapMin, liveMax = hMin, hMin + LIVE_BASE
				end
				if wakeHook ~= nil then
					(wakeHook :: () -> ())()
				end
			end
			return value
		end
		setSignalSlow(node, n)
		return value
	end
end
@native
const function setData(n: any, v: any, f: boolean?): any
	const h = n[HEIGHT]
	if h == nil then
		return (setSignal(n, v, f))
	elseif h ~= INF and h ~= SCOPE then
		error("cannot write to a read-only Flux node", 3)
	end
	return v
end
@native
const function updateNode(n: any)
	const h = n[HEIGHT]
	if h == nil then
		setSignal(n, n[VALUE], true)
	elseif h ~= INF and h ~= SCOPE then
		error("cannot update a read-only Flux node", 3)
	end
	wakeIfPending()
end
const function onDestroy(node: node, fn: (oldValue: any) -> ())
	if isDisposed(node) then
		runProtected({ fn }, nil, true, "onDestroy")
	elseif node.destroys then
		table.insert(node.destroys, fn)
	else
		node.destroys, weak.destroyNodes[node], weak.liveDestroys, hasDestroys, slowPost =
			{ fn }, true, weak.liveDestroys + 1, true, true
	end
end
const function onHook(node: node, which: number, fn: () -> ()): any?
	if isDisposed(node) then
		return nil
	end
	const h = node.hooks or { nil, nil, isNodeObserved(node), false, false }
	if node.hooks == nil then
		node.hooks, weak.hookNodes[node], weak.liveHooks, hasHooks, slowPost = h, true, weak.liveHooks + 1, true, true
		weak.hasHooks = true
	end
	const prev: (() -> ())? = h[which]
	h[which] = if prev
		then function()
			prev()
			fn()
		end
		else fn
	return h
end
const function watchUnobserved(nodeObj: any, fn: () -> ()): () -> ()
	const inner = rawget(nodeObj, 1)
	if not inner or isDisposed(inner) then
		return noop
	end
	local active = true
	const function wrapped()
		if active then
			fn()
		end
	end
	const h = onHook(inner, 2, wrapped)
	return function()
		if not active then
			return
		end
		active = false
		const cur = inner.hooks
		if cur == h and not cur[5] then
			if cur[2] == wrapped then
				cur[2] = nil
			end
			if cur[1] == nil and cur[2] == nil then
				inner.hooks = nil
				weak.dropHook(inner)
			end
		end
	end
end

local untrack: <A..., R...>(fn: (A...) -> R..., A...) -> R...

const Node: any, SignalMT: any, ComputedMT: any, ReadOnlySignalMT: any = (function(): (any, any, any, any)
	local Node: any, SignalMT: any, ComputedMT: any, ReadOnlySignalMT: any
	const function readMeta(a: any, checkType: boolean): any
		const mt: any = getmetatable(a)
		if checkType and (mt == nil or type(mt) ~= "table" or mt.__type ~= Node) then
			return a
		end
		const rf: ((any) -> ())? = if mt ~= nil and mt ~= Node then mt.__refresh else nil
		if rf ~= nil then
			rf(a)
		end
		return getData(rawget(a, 1))
	end
	@native
	const function nodeUpdate(self: any, fn: ((current: any) -> any)?): any
		const mt: any = getmetatable(self)
		if type(mt) == "table" then
			if mt == ComputedMT then
				error("cannot update a read-only Flux node", 2)
			elseif mt == ReadOnlySignalMT then
				error("cannot update a read-only Flux node", 2)
			elseif type(mt.update) == "function" and mt.update ~= nodeUpdate then
				return (mt.update :: (...any) -> ...any)(self, fn)
			elseif mt.__readOnly then
				error("cannot update a read-only Flux node", 2)
			end
		end
		if fn ~= nil then
			if type(fn) ~= "function" then
				error(`node:update expects a function or nil, got {compatTypeof(fn)}`, 2)
			end
			const cur = self:peek()
			self:set(if curNode ~= nil then untrack(fn, cur) else (fn :: any)(cur))
		else
			updateNode(rawget(self, 1))
		end
		return self
	end
	Node = {
		__call = function(self: any, ...: any): any
			if select("#", ...) ~= 0 then
				error("Flux nodes only support reads via node(). Use :set(value) to write", 2)
			end
			return getData(rawget(self, 1))
		end,
		__tostring = function(a: any): string
			return tostring(readMeta(a, false))
		end,
		__unm = function(a: any): number
			return -readMeta(a, false)
		end,
		__lt = function(a: any, b: any): boolean
			return readMeta(a, false) < readMeta(b, false)
		end,
		__le = function(a: any, b: any): boolean
			return readMeta(a, false) <= readMeta(b, false)
		end,
		__concat = function(a: any, b: any): string
			return readMeta(a, true) .. readMeta(b, true)
		end,
		__add = function(a: any, b: any): number
			return readMeta(a, true) + readMeta(b, true)
		end,
		__sub = function(a: any, b: any): number
			return readMeta(a, true) - readMeta(b, true)
		end,
		__mul = function(a: any, b: any): number
			return readMeta(a, true) * readMeta(b, true)
		end,
		__div = function(a: any, b: any): number
			return readMeta(a, true) / readMeta(b, true)
		end,
		__idiv = function(a: any, b: any): number
			return readMeta(a, true) // readMeta(b, true)
		end,
		__mod = function(a: any, b: any): number
			return readMeta(a, true) % readMeta(b, true)
		end,
		__pow = function(a: any, b: any): number
			return readMeta(a, true) ^ readMeta(b, true)
		end,
		--[[
		Reads the node's current value without subscribing the caller.

		[Open Documentation](https://flux.kohl.gg/guide/concepts/signals#reading-a-signal)
		]]
		peek = function(self: any): any
			return peekData(rawget(self, 1))
		end,
		--[[
		Reads the node's current value (`node()` does the same) and subscribes the active
		[computed](https://flux.kohl.gg/guide/concepts/computeds) or [effect](https://flux.kohl.gg/guide/concepts/effects).

		[Open Documentation](https://flux.kohl.gg/guide/concepts/signals#reading-a-signal)
		]]
		get = function(self: any): any
			return getData(rawget(self, 1))
		end,
		--[[
		Writes `value` and skips propagation when it equals the current value under
		SameValueZero (`NaN == NaN` does not re-propagate) or the node's `equals` comparator. Pass `force = true` to
		notify dependents anyway.

		[Open Documentation](https://flux.kohl.gg/guide/concepts/signals#updating-a-signal)
		]]
		set = function(self: any, value: any, force: boolean?): any
			const mt: any = getmetatable(self)
			if type(mt) == "table" then
				if mt == ComputedMT then
					error("cannot write to a read-only Flux node", 2)
				elseif mt == ReadOnlySignalMT then
					error("cannot write to a read-only Flux node", 2)
				elseif type(mt.set) == "function" and mt.set ~= Node.set and mt.set ~= SignalMT.set then
					return (mt.set :: (...any) -> ...any)(self, value, force)
				elseif mt.__readOnly then
					error("cannot write to a read-only Flux node", 2)
				end
			end
			return setData(rawget(self, 1), value, force)
		end,
		--[[
		Notifies the node's dependents without changing its value, or updates it untracked via `fn(current)` when `fn`
		is provided.

		[Open Documentation](https://flux.kohl.gg/guide/concepts/signals#transforming-or-forcing-an-update)
		]]
		update = nodeUpdate,
		--[[
		Disconnects the node from its sources and observers, then runs its pending
		[`Flux.cleanup`](https://flux.kohl.gg/guide/concepts/effects#cleanup-with-flux-cleanup) values and `onDestroy`
		callbacks. Later reads return `nil`.

		[Open Documentation](https://flux.kohl.gg/guide/concepts/signals#destroying-a-signal)
		]]
		Destroy = function(self: any)
			const mt: any = getmetatable(self)
			if type(mt) == "table" and type(mt.Destroy) == "function" and mt.Destroy ~= Node.Destroy then
				(mt.Destroy :: (...any) -> ...any)(self)
				return
			end
			if curNode ~= nil then
				weak.runDisposer(rawget(self, 1), true)
			else
				disposeOne(rawget(self, 1))
			end
		end,
		--[[
		Registers `fn` to run with the node's last value when the node is destroyed. Unlike `Flux.cleanup`, `onDestroy`
		callbacks run only on final teardown and survive re-runs.

		[Open Documentation](https://flux.kohl.gg/guide/concepts/signals#destroying-a-signal)
		]]
		onDestroy = function(self: any, fn: (oldValue: any) -> ())
			onDestroy(rawget(self, 1), fn)
		end,
		--[[
		Runs `fn()` whenever this node transitions from zero to one or more live observers.

		[Open Documentation](https://flux.kohl.gg/guide/concepts/signals#observer-lifecycle-hooks)
		]]
		onObserved = function(self: any, fn: () -> ())
			onHook(rawget(self, 1), 1, fn)
		end,
		--[[
		Runs `fn()` whenever this node transitions from observed back to zero live observers.

		[Open Documentation](https://flux.kohl.gg/guide/concepts/signals#observer-lifecycle-hooks)
		]]
		onUnobserved = function(self: any, fn: () -> ())
			onHook(rawget(self, 1), 2, fn)
		end,
	}
	Node.__type, Node.__index = Node, Node
	const function deriveMT(overrides: { [string]: any }, dropSet: boolean): any
		const mt: any = table.clone(Node)
		if dropSet then
			mt.set, mt.update = nil, nil
		end
		for k, v in overrides do
			mt[k] = v
		end
		mt.__index = mt
		return table.freeze(mt)
	end
	local signalSet: (self: any, value: any, force: boolean?) -> any
	const function signalSetSlow(self: any, mt: any, value: any, force: boolean?): any
		if type(mt) == "table" then
			if mt == ComputedMT then
				error("cannot write to a read-only Flux node", 3)
			elseif mt == ReadOnlySignalMT then
				error("cannot write to a read-only Flux node", 3)
			elseif type(mt.set) == "function" and mt.set ~= signalSet and mt.set ~= Node.set then
				return (mt.set :: (...any) -> ...any)(self, value, force)
			elseif mt.__readOnly then
				error("cannot write to a read-only Flux node", 3)
			end
		end
		return setData(rawget(self, 1), value, force)
	end
	@native
	function signalSet(self: any, value: any, force: boolean?): any
		const mt: any = getmetatable(self)
		if mt == SignalMT then
			return (setSignal(self[1], value, force))
		end
		return (signalSetSlow(self, mt, value, force))
	end
	@native
	const function signalPeek(self: any): any
		return rawget(self, 1)[VALUE]
	end
	@native
	const function signalGet(self: any): any
		const node = self[1]
		const r = curNode
		if r then
			const i = curIdx
			if r[i] == node then
				curIdx = i + 2
				return node[VALUE]
			elseif node[SEEN] ~= curRun then
				track(node)
			end
		end
		return node[VALUE]
	end
	@native
	const function signalCall(self: any, ...: any): any
		if select("#", ...) ~= 0 then
			error("Flux nodes only support reads via node(). Use :set(value) to write", 2)
		end
		const node = self[1]
		const r = curNode
		if r then
			const i = curIdx
			if r[i] == node then
				curIdx = i + 2
				return node[VALUE]
			elseif node[SEEN] ~= curRun then
				track(node)
			end
		end
		return node[VALUE]
	end
	const function readOnlyWrite()
		error("cannot write to a read-only Flux node", 2)
	end
	@native
	const function readOnlySignalCall(self: any, ...: any): any
		if select("#", ...) ~= 0 then
			error("cannot write to a read-only Flux node", 2)
		end
		const node = self[1]
		const r = curNode
		if r then
			const i = curIdx
			if r[i] == node then
				curIdx = i + 2
				return node[VALUE]
			elseif node[SEEN] ~= curRun then
				track(node)
			end
		end
		return node[VALUE]
	end
	@native
	const function computedPeek(self: any): any
		const node = rawget(self, 1)
		if node[STAMP] > liveMax and node[STAMP] ~= epoch then
			pull(node)
		end
		return node[VALUE]
	end
	@native
	const function computedGet(self: any): any
		const node = self[1]
		const i = curIdx
		if orderedReader[i] == node then
			curIdx = i + 2
			return node[VALUE]
		elseif i == IDLE_IDX or node[SEEN] == curRun then
			const st = node[STAMP]
			if st <= liveMax or st == epoch then
				return node[VALUE]
			end
		end
		return (memoMiss(node))
	end
	@native
	const function computedCall(self: any, ...: any): any
		if select("#", ...) ~= 0 then
			error("cannot write to a read-only Flux node", 2)
		end
		const node = self[1]
		const i = curIdx
		if orderedReader[i] == node then
			curIdx = i + 2
			return node[VALUE]
		elseif i == IDLE_IDX or node[SEEN] == curRun then
			const st = node[STAMP]
			if st <= liveMax or st == epoch then
				return node[VALUE]
			end
		end
		return (memoMiss(node))
	end
	SignalMT = deriveMT({
		__call = signalCall,
		peek = signalPeek,
		get = signalGet,
		set = signalSet,
	}, false)
	ComputedMT = deriveMT({
		__call = computedCall,
		peek = computedPeek,
		get = computedGet,
	}, true)
	ReadOnlySignalMT = deriveMT({
		__readOnly = true,
		__call = readOnlySignalCall,
		peek = signalPeek,
		get = signalGet,
		set = readOnlyWrite,
		update = readOnlyWrite,
	}, false)
	register(Node, Node.Destroy)
	register(SignalMT, Node.Destroy)
	register(ComputedMT, Node.Destroy)
	register(ReadOnlySignalMT, Node.Destroy)
	return Node, SignalMT, ComputedMT, ReadOnlySignalMT
end)()

@native
const function isNodeMT(mt: any): boolean
	return mt ~= nil
		and (
			mt == SignalMT
			or mt == ComputedMT
			or mt == ReadOnlySignalMT
			or mt == Node
			or (type(mt) == "table" and mt.__type == Node)
		)
end
@native
const function isNode(value: unknown): boolean
	return isNodeMT(getmetatable(value :: any))
end
@native
const function isReactive(value: unknown): boolean
	return type(value) == "function" or isNode(value)
end

-- Untracking, owners & isolation --------------------------------------------------------------------------------------

@native
const function suspendTracking(): (any, any, boolean, any)
	const n, pOwner, pSet, pEval = curNode, curOwner, ownerSet, evalNode
	orderedReader, curNode, curChildren = NO_READER, nil, nil
	if n then
		if pEval == nil and n ~= runningEffect then
			evalNode = n
		end
		if not pSet then
			curOwner, ownerSet, ownExtra = n, true, true
		end
	end
	return n, pOwner, pSet, pEval
end
@native
const function readValue(object: any, tracked: boolean): any
	const kind = type(object)
	if kind == "table" then
		const mt = getmetatable(object)
		if mt == SignalMT or mt == ReadOnlySignalMT then
			return if tracked then getSignal(rawget(object, 1)) else rawget(object, 1)[VALUE]
		elseif mt == ComputedMT then
			return if tracked then getMemo(rawget(object, 1)) else peekComputed(rawget(object, 1))
		elseif isNodeMT(mt) then
			const rf: ((any) -> ())? = (mt :: any).__refresh
			if rf ~= nil then
				rf(object)
			end
			return if tracked then getData(rawget(object, 1)) else peekData(rawget(object, 1))
		end
	elseif kind == "function" then
		if tracked or curNode == nil then
			return (object :: () -> any)()
		end
		const n, pOwner, pSet, pEval = suspendTracking()
		const ok, res = pcall(object :: () -> any)
		curNode, curChildren, curOwner, ownerSet, evalNode, ownExtra =
			n, nil, pOwner, pSet, pEval, pSet or (hasContexts and currentContext() ~= nil)
		if not ok then
			error(res, 0)
		end
		return res
	end
	return object
end
@native
const function cleanup(obj: Clean.Cleanable)
	const owner = currentOwner()
	if not owner then
		error("Flux.cleanup must be called inside a reactive scope, computed, or effect", 2)
	elseif type(obj) ~= "function" and not isCleanable(obj) then
		error(`Flux.cleanup cannot dispose a {compatTypeof(obj)} value`, 2)
	end
	anyCleanups = true
	const c = childrenOf(owner)
	if c.fns then
		table.insert(c.fns, obj)
	else
		c.fns = { obj }
	end
end
const rootOwnerTokens: { [any]: any } = setmetatable({}, { __mode = "kv" })
@native
const function getOwner(): Owner?
	const o, ctx = currentOwner(), if hasContexts then currentContext() else nil
	-- Disposal can clear o.ctx while a nested callback is running. A captured
	-- handle must keep the same context and identity across that boundary.
	if o ~= nil and (ctx ~= nil or o.ctx ~= nil) then
		const tokens = if ctx ~= nil then (ctx.tokens or setmetatable({}, { __mode = "kv" })) else rootOwnerTokens
		if ctx ~= nil then
			ctx.tokens = tokens
		end
		const tok = tokens[o] or { [HEIGHT] = OWNER_TOKEN, owner = o, ctx = ctx }
		tokens[o] = tok
		return tok :: any
	end
	return o :: any
end
Clock._internal.setOwnerHooks(getOwner, cleanup)

@native
const function suspend(): (boolean, any, any, boolean, any, any, any)
	const pNode, pOwner, pSet, pEval, pCh = curNode, curOwner, ownerSet, evalNode, curChildren
	if pNode == nil and pOwner == nil and not pSet and pEval == nil and pCh == nil then
		return false, nil, nil, false, nil, nil, nil
	end
	const pCtx = if hasContexts then currentContext() else nil
	orderedReader, curNode, curOwner, ownerSet, ownExtra, evalNode, curChildren =
		NO_READER, nil, nil, false, pCtx ~= nil, nil, nil
	return true, pNode, pOwner, pSet, pCtx, pEval, pCh
end
@native
const function restore(active: boolean, pNode: any, pOwner: any, pSet: boolean, pCtx: any, pEval: any, pCh: any)
	if active then
		orderedReader, curNode, curOwner, ownerSet, evalNode, curChildren = NO_READER, pNode, pOwner, pSet, pEval, pCh
		setCtx(pCtx)
		ownExtra = pSet or pCtx ~= nil
	end
end
const function finishScoped(
	n: any,
	o: any,
	s: boolean,
	c: any,
	ev: any,
	ch: any,
	lbl: string?,
	owner: any,
	root: any,
	ok: boolean,
	...: any
): ...any
	restore(true, n, o, s, c, ev, ch)
	if root then
		disposeOne(root)
	elseif owner and isDisposed(owner) then
		reap(owner)
	end
	if not ok then
		const err = ...
		error(if lbl and type(err) == "string" then `error while running {lbl}():\n{err}` else err, 0)
	end
	return ...
end
-- Scope setup is synchronous. Reject a suspended callback before it can
-- leave an owner installed across an unrelated task.
const function finishSetup(thread: thread, ok: boolean, ...: any): (boolean, ...any)
	if hasContexts then
		Context._internal.setCurrent(nil, thread)
	end
	if coroutine.status(thread) ~= "dead" then
		coroutine.close(thread)
		return false, "Flux scope setup cannot yield"
	end
	if not ok then
		const err = ...
		return false, if type(err) == "string" then debug.traceback(thread, err) else err
	end
	return true, ...
end
const function runSetup(fn: any, ...: any): (boolean, ...any)
	if type(fn) ~= "function" then
		return false, `Flux scope setup expects a function, got {compatTypeof(fn)}`
	end
	const thread = coroutine.create(fn)
	if hasContexts then
		Context._internal.setCurrent(currentContext(), thread)
	end
	return finishSetup(thread, coroutine.resume(thread, ...))
end
const function withOwner(node: any, fn: () -> ...any): ...any
	if type(fn) ~= "function" then
		error(`Flux.withOwner expects a function, got {compatTypeof(fn)}`, 2)
	end
	const raw: any = if node == nil then nil elseif isNode(node) then rawget(node, 1) else node
	const isTok = raw ~= nil and raw[HEIGHT] == OWNER_TOKEN
	local owner: node? = if isTok then raw.owner else raw
	const pNode, pOwner, pSet, pCtx, pEval =
		curNode, curOwner, ownerSet, if hasContexts then currentContext() else nil, evalNode
	local root = nil
	if owner then
		setCtx(if isTok then raw.ctx else owner.ctx)
		if isDisposed(owner) then
			root = { nil, SCOPE, INF, true, false, false, true, false, false, false } :: node
			owner = root
		end
	else
		setCtx(nil)
	end
	curOwner, ownerSet, ownExtra, curChildren = owner, true, true, nil
	return finishScoped(pNode, pOwner, pSet, pCtx, pEval, nil, "withOwner", owner, root, runSetup(fn))
end
@native
function untrack<A..., R...>(fn: (A...) -> R..., ...: A...): R...
	if type(fn) ~= "function" then
		error(`Flux.untrack expects a function, got {compatTypeof(fn)}`, 2)
	end
	const n, o, s, ev = suspendTracking()
	return finishScoped(
		n,
		o,
		s,
		if hasContexts then currentContext() else nil,
		ev,
		nil,
		"untrack",
		nil,
		nil,
		(xpcall :: (...any) -> (boolean, ...any))(fn, traceback, ...)
	)
end
const function isolate<A..., R...>(fn: (A...) -> R..., ...: A...): R...
	const active, n, o, s, c, ev, ch = suspend()
	if not active then
		return fn(...)
	end
	return finishScoped(n, o, s, c, ev, ch, nil, nil, nil, (pcall :: (...any) -> (boolean, ...any))(fn, ...))
end

-- Public types --------------------------------------------------------------------------------------------------------

--[[
Bound scope handle returned by `Flux.here()` that runs functions inside the scope active when `here()` ran.

[Open Documentation](https://flux.kohl.gg/guide/concepts/scopes#capturing-the-active-scope)
]]
export type Here =
	((fn: () -> ()) -> ())
	& (<A>(fn: () -> A) -> A?)
	& (<A, B>(fn: () -> (A, B)) -> (A?, B?))
	& (<A, B, C>(fn: () -> (A, B, C)) -> (A?, B?, C?))
	& (<A, B, C, D, R...>(fn: () -> (A, B, C, D, R...)) -> (A?, B?, C?, D?, ...unknown))
--- @ignore
type NodeSelf = { read __fluxNode: true }
--- @ignore
type StateSelf<T = unknown> = { read __fluxState: true, read __fluxProp: T }
--- @ignore
type ScopeSelf = { read __fluxScope: true }
type Hooks = {
	read onObserved: (self: NodeSelf, fn: () -> ()) -> (),
	read onUnobserved: (self: NodeSelf, fn: () -> ()) -> (),
}
type OpReader<T> = { read get: (self: never) -> T }
type OpNum = number | OpReader<number>
type OpCatArg = string | number | OpReader<string | number>
type OpVec3 = Vector3 | OpReader<Vector3>
type OpVec2 = Vector2 | OpReader<Vector2>
type OpVec = vector | OpReader<vector>
type OpUDim = UDim | OpReader<UDim>
type OpUDim2 = UDim2 | OpReader<UDim2>
type OpCFrame = CFrame | OpReader<CFrame>
--- @ignore
export type OpAdd =
	((self: OpNum, rhs: OpNum) -> number)
	& ((self: OpVec3, rhs: OpVec3) -> Vector3)
	& ((self: OpVec2, rhs: OpVec2) -> Vector2)
	& ((self: OpVec, rhs: OpVec) -> vector)
	& ((self: OpUDim, rhs: OpUDim) -> UDim)
	& ((self: OpUDim2, rhs: OpUDim2) -> UDim2)
	& ((self: OpCFrame, rhs: OpVec3) -> CFrame)
type OpVecLike = Vector3 | Vector2 | vector
--- @ignore
export type OpMul =
	((self: OpNum, rhs: OpNum) -> number)
	& ((self: OpVec3, rhs: OpVec3 | OpNum) -> Vector3)
	& ((self: OpVec2, rhs: OpVec2 | OpNum) -> Vector2)
	& ((self: OpVec, rhs: OpVec | OpNum) -> vector)
	& (<V>(self: OpNum, rhs: V & OpVecLike) -> V)
	& (<V>(self: OpNum, rhs: OpReader<V> & OpReader<OpVecLike>) -> V)
	& ((self: OpCFrame, rhs: OpCFrame) -> CFrame)
	& ((self: OpCFrame, rhs: OpVec3) -> Vector3)
--- @ignore
export type OpDiv =
	((self: OpNum, rhs: OpNum) -> number)
	& ((self: OpVec3, rhs: OpVec3 | OpNum) -> Vector3)
	& ((self: OpVec2, rhs: OpVec2 | OpNum) -> Vector2)
	& ((self: OpVec, rhs: OpVec | OpNum) -> vector)
--- @ignore
export type OpMod = (self: OpNum, rhs: OpNum) -> number
--- @ignore
export type OpUnm =
	((self: OpReader<number>) -> number)
	& ((self: OpReader<Vector3>) -> Vector3)
	& ((self: OpReader<Vector2>) -> Vector2)
	& ((self: OpReader<vector>) -> vector)
--- @ignore
export type OpCmp =
	((self: OpReader<number>, rhs: OpReader<number>) -> boolean)
	& ((self: OpReader<string>, rhs: OpReader<string>) -> boolean)
--- @ignore
export type OpCat = (self: OpCatArg, rhs: OpCatArg) -> string
--- @ignore
export type Operators<T> = {
	read __call: (self: unknown) -> T,
	read __concat: OpCat,
	read __tostring: (self: unknown) -> string,
	read __unm: OpUnm,
	read __add: OpAdd,
	read __sub: OpAdd,
	read __mul: OpMul,
	read __div: OpDiv,
	read __idiv: OpDiv,
	read __mod: OpMod,
	read __pow: OpMod,
	read __lt: OpCmp,
	read __le: OpCmp,
	read __index: Hooks,
}
--- @ignore
export type StateOperators<T> = Operators<T>
--[[
Cleanup scope created by `Flux.scope` that tears down its children and `onDestroy` callbacks when destroyed.

[Open Documentation](https://flux.kohl.gg/guide/concepts/scopes)
]]
export type Scope = {
	--[[
	Tears down every child scope, reaction, instance, and `cleanup` registered inside this scope.

	[Open Documentation](https://flux.kohl.gg/guide/concepts/scopes#disposing-by-hand-with-flux-dispose)
	]]
	read Destroy: (self: ScopeSelf) -> (),
	--[[
	Registers `fn` to run when this scope is destroyed.

	[Open Documentation](https://flux.kohl.gg/guide/concepts/scopes#disposing-by-hand-with-flux-dispose)
	]]
	read onDestroy: (self: ScopeSelf, fn: (oldValue: unknown) -> ()) -> (),
	--- @ignore
	read __fluxScope: true,
}
--[[
Read-only reactive node holding `T` (a computed or effect). Covariant in `T` so `Node<"a">` is assignable to
`Node<string>`, and `State<T>` is assignable to `Node<T>`.

[Open Documentation](https://flux.kohl.gg/guide/concepts/signals)
]]
export type Node<T = unknown> = setmetatable<
	{
		--[[
	Reads the node's current value without subscribing the caller.

	[Open Documentation](https://flux.kohl.gg/guide/concepts/signals#reading-a-signal)
	]]
		read peek: (self: NodeSelf) -> T,
		--[[
	Reads the node's current value (`node()` does the same) and subscribes the active
	[computed](https://flux.kohl.gg/guide/concepts/computeds) or [effect](https://flux.kohl.gg/guide/concepts/effects).

	[Open Documentation](https://flux.kohl.gg/guide/concepts/signals#reading-a-signal)
	]]
		read get: (self: NodeSelf) -> T,
		--[[
	Disconnects the node from its sources and observers, then runs its pending
	[`Flux.cleanup`](https://flux.kohl.gg/guide/concepts/effects#cleanup-with-flux-cleanup) values and `onDestroy`
	callbacks. Later reads return `nil`.

	[Open Documentation](https://flux.kohl.gg/guide/concepts/signals#destroying-a-signal)
	]]
		read Destroy: (self: NodeSelf) -> (),
		--[[
	Registers `fn` to run with the node's last value when the node is destroyed. Unlike `Flux.cleanup`, `onDestroy`
	callbacks run only on final teardown and survive re-runs.

	[Open Documentation](https://flux.kohl.gg/guide/concepts/signals#destroying-a-signal)
	]]
		read onDestroy: (self: NodeSelf, fn: (oldValue: T) -> ()) -> (),
		--- @ignore
		read __fluxNode: true,
		--- @ignore
		read __fluxProp: T,
		--- @ignore
		read __fluxWrite: nil,
	},
	Operators<T>
>
--[[
Writable signal node whose `:set(value)` arguments are type-checked against `T`. Assignable wherever
`Node<T>` or `Reactive<T>` is expected.

[Open Documentation](https://flux.kohl.gg/guide/concepts/signals)
]]
export type Signal<T = unknown> = setmetatable<
	{
		--[[
	Reads the node's current value without subscribing the caller.

	[Open Documentation](https://flux.kohl.gg/guide/concepts/signals#reading-a-signal)
	]]
		read peek: (self: NodeSelf) -> T,
		--[[
	Reads the node's current value (`node()` does the same) and subscribes the active
	[computed](https://flux.kohl.gg/guide/concepts/computeds) or [effect](https://flux.kohl.gg/guide/concepts/effects).

	[Open Documentation](https://flux.kohl.gg/guide/concepts/signals#reading-a-signal)
	]]
		read get: (self: NodeSelf) -> T,
		--[[
	Writes `value` and skips propagation when it equals the current value under
	SameValueZero (`NaN == NaN` does not re-propagate) or the node's `equals` comparator. Pass `force = true` to notify
	dependents anyway.

	[Open Documentation](https://flux.kohl.gg/guide/concepts/signals#updating-a-signal)
	]]
		read set: (self: StateSelf<T>, value: T, force: boolean?) -> T,
		--[[
	Notifies the node's dependents without changing its value, or updates it untracked via `fn(current)` when `fn` is
	provided.

	[Open Documentation](https://flux.kohl.gg/guide/concepts/signals#transforming-or-forcing-an-update)
	]]
		read update: (self: StateSelf<T>, fn: ((current: T) -> T)?) -> Signal<T>,
		--[[
	Disconnects the node from its sources and observers, then runs its pending
	[`Flux.cleanup`](https://flux.kohl.gg/guide/concepts/effects#cleanup-with-flux-cleanup) values and `onDestroy`
	callbacks. Later reads return `nil`.

	[Open Documentation](https://flux.kohl.gg/guide/concepts/signals#destroying-a-signal)
	]]
		read Destroy: (self: NodeSelf) -> (),
		--[[
	Registers `fn` to run with the node's last value when the node is destroyed. Unlike `Flux.cleanup`, `onDestroy`
	callbacks run only on final teardown and survive re-runs.

	[Open Documentation](https://flux.kohl.gg/guide/concepts/signals#destroying-a-signal)
	]]
		read onDestroy: (self: NodeSelf, fn: (oldValue: T) -> ()) -> (),
		--- @ignore
		read __fluxNode: true,
		--- @ignore
		read __fluxState: true,
		--- @ignore
		read __fluxProp: T,
		--- @ignore
		read __fluxWrite: nil,
	},
	StateOperators<T>
>
--[[
Alias for `Signal<T>`. Writable signal node whose `:set(value)` arguments are type-checked against `T`.

[Open Documentation](https://flux.kohl.gg/guide/concepts/signals)
]]
export type State<T = unknown> = Signal<T>
--- @ignore
type NodeReader<T = unknown> = setmetatable<{
	read peek: (self: never) -> T,
	read get: (self: never) -> T,
	read __fluxProp: T,
	read __fluxWrite: nil,
}, {}>
--[[
Plain `T`, `Node<T>`, or `() -> T` getter function. Read it with `Flux.read` or `Flux.raw`.

[Open Documentation](https://flux.kohl.gg/guide/concepts/components#_2-reading-node-or-value-props-with-flux-read)
]]
export type Reactive<T> = T | NodeReader<T> | (() -> T)
--[[
Owner handle from `Flux.getOwner`, passed to `Flux.withOwner` to restore scope and context.

[Open Documentation](https://flux.kohl.gg/guide/concepts/scopes#capturing-the-active-scope)
]]
export type Owner = { read __fluxOwner: true }
--[[
Extracts the underlying value type `T` from a `Node<T>`, getter `() -> T`, or plain `T` (distributing over unions).

[Open Documentation](https://flux.kohl.gg/guide/concepts/components#strict-types)
]]
export type function Unwrap(value: type): type
	const function ret(fn: type): type
		const h = fn:returns().head
		return if h and h[1] then h[1] else types.singleton(nil)
	end
	const function addFlat(parts: { type }, p: type)
		if p:is("union") then
			for _, m in p:components() do
				addFlat(parts, m)
			end
		elseif not table.find(parts, p) then
			table.insert(parts, p)
		end
	end
	const function flatten(t: type): type
		if not t:is("union") then
			return t
		end
		const parts: { type } = {}
		addFlat(parts, t)
		return if #parts == 1 then parts[1] else types.unionof(table.unpack(parts))
	end
	const function nodeVal(t: type): type?
		if t:is("table") then
			const p = t:readproperty(types.singleton("__fluxProp"))
			if p and t:readproperty(types.singleton("peek")) then
				return flatten(p)
			end
			const g = t:readproperty(types.singleton("get"))
			if g and g:is("function") and t:readproperty(types.singleton("peek")) then
				return flatten(ret(g))
			end
		elseif t:is("intersection") then
			for _, p in t:components() do
				const f = nodeVal(p)
				if f then
					return f
				end
			end
		elseif t:is("union") then
			const parts: { type } = {}
			local ok = true
			const function addArm(u: type)
				if u:is("union") then
					for _, m in u:components() do
						addArm(m)
						if not ok then
							return
						end
					end
					return
				end
				const f = nodeVal(u)
				if not f then
					ok = false
					return
				end
				addFlat(parts, f)
			end
			addArm(t)
			if ok and #parts > 0 then
				return if #parts == 1 then parts[1] else types.unionof(table.unpack(parts))
			end
		end
		return nil
	end
	const function unwrap(t: type): type
		if t:is("union") then
			const parts: { type } = {}
			const function add(p: type)
				if p:is("union") then
					for _, m in p:components() do
						add(m)
					end
				else
					addFlat(parts, unwrap(p))
				end
			end
			add(t)
			return if #parts == 1 then parts[1] else types.unionof(table.unpack(parts))
		elseif t:is("intersection") then
			return nodeVal(t) or t
		end
		return if t:is("function") then flatten(ret(t)) else (nodeVal(t) or t)
	end
	return unwrap(value)
end
--- @ignore
export type function NoInfer(t: type): type
	return t
end
--- @ignore
export type function NonFunction(t: type): type
	if not t:is("union") then
		return if t:is("function") then types.never else t
	end
	const keep: { type } = {}
	const function add(c: type)
		if c:is("union") then
			for _, m in c:components() do
				add(m)
			end
		elseif not c:is("function") and not table.find(keep, c) then
			table.insert(keep, c)
		end
	end
	add(t)
	return if #keep == 0 then types.never elseif #keep == 1 then keep[1] else types.unionof(table.unpack(keep))
end

-- Constructors & exports ----------------------------------------------------------------------------------------------

const api: any = {
	wrapComputedEquals = function(node: any, fn: any, equals: any, ...: any)
		weak.eqComps[node], liveCompEquals, slowCommit, slowPost, node.equals =
			true, liveCompEquals + 1, true, true, equals
		if equals == false then
			return
		end
		local init = false
		node[FN] = function(prev: any)
			const v = fn(prev)
			if init then
				const pNode, pEval = curNode, evalNode
				orderedReader, curNode, evalNode = NO_READER, nil, node
				const okEq, same = pcall(equals, prev, v)
				curNode, evalNode = pNode, pEval
				if not okEq then
					error(same, 0)
				elseif same then
					return SAME_VALUE
				end
			else
				init = true
			end
			return v
		end
	end,
	runDisposer = @native function(obj: any, isRaw: boolean)
		const n, pEval = curNode, evalNode
		if pEval == nil and n ~= nil and n ~= runningEffect then
			evalNode = n
		end
		orderedReader, curNode, curChildren = NO_READER, nil, nil
		const mt = if not isRaw and type(obj) == "table" then getmetatable(obj) else nil
		if isRaw then
			disposeOne(obj)
		elseif mt == Node or mt == SignalMT or mt == ComputedMT or mt == ReadOnlySignalMT then
			disposeOne(rawget(obj, 1))
		else
			clean(obj)
		end
		curNode, evalNode, curChildren = n, pEval, nil
	end,
	safeCreate = nil :: any,
}
weak.runDisposer = api.runDisposer
@native
const function createSignal<T>(
	initial: T,
	equals: (false | (a: T, b: T) -> boolean)?
): (() -> T, (value: T, force: boolean?) -> T)
	-- 6-slot signal layout keeps SEEN (5) and first observer SIG_OBS1 (6) in a 96B array with zero rehash on subscribe.
	const node: any = { initial, nil, 0, 0, 0, nil }
	if equals ~= nil then
		if equals ~= false and type(equals) ~= "function" then
			error(`Flux.createSignal equals expects a function, false, or nil, got {compatTypeof(equals)}`, 2)
		end
		weak.eqSigs[node], node.equals, liveSigEquals, hasSigEquals, slowPost =
			true, equals, liveSigEquals + 1, true, true
	end
	@native
	const function get(): any
		const n = node
		const r = curNode
		if r then
			const i = curIdx
			if r[i] == n then
				curIdx = i + 2
				return n[VALUE]
			elseif n[SEEN] ~= curRun then
				-- The closure owns a permanent signal, so the first edge needs no lifetime check.
				if (i == E_SRC1 or i == SRC1) and r[i] == nil then
					r[i], r[i + 1], curIdx = n, 0, i + 2
				else
					track(n)
				end
			end
		end
		return n[VALUE]
	end
	@native
	const function set(v: any, f: boolean?): any
		return setSignal(node, v, f)
	end
	if api.getterFallback ~= nil then
		api.getterFallback[get] = node
		api.setterFallback[set] = true
	end
	return get :: any, set :: any
end
@native
const function createMemo<T>(fn: (prev: NoInfer<T>?) -> T, equals: (false | (a: T, b: T) -> boolean)?): () -> T
	if type(fn) ~= "function" then
		error(`Flux.createMemo expects a function, got {compatTypeof(fn)}`, 2)
	end
	const node: any = { nil, 1, 0, false, 0, 0, fn, SRC1, false, false, nil, nil }
	if equals ~= nil then
		if equals ~= false and type(equals) ~= "function" then
			error(`Flux.createMemo equals expects a function, false, or nil, got {compatTypeof(equals)}`, 2)
		end
		api.wrapComputedEquals(node, fn, equals)
	end
	const c = curChildren
	if c then
		const k = c[1] + 1
		c[1], c[k] = k, node
	elseif ownExtra or hasContexts or curNode or curOwner then
		attachChild(node, false)
	end
	@native
	const function get(): any
		const n = node
		const i = curIdx
		if orderedReader[i] == n then
			curIdx = i + 2
			return n[VALUE]
		elseif i == IDLE_IDX or n[SEEN] == curRun then
			const st = n[STAMP]
			if st <= liveMax or st == epoch then
				return n[VALUE]
			end
		end
		return (memoMiss(n))
	end
	if api.getterFallback ~= nil then
		api.getterFallback[get] = node
	end
	return get :: any
end
(function()
	const sGet, sSet = createSignal(nil)
	const mGet = createMemo(function()
		return nil
	end)
	const sSrc, sLine = debug.info(sGet, "sl")
	const setSrc, setLine = debug.info(sSet, "sl")
	const mSrc, mLine = debug.info(mGet, "sl")
	const canIntrospect = type(sLine) == "number"
		and sLine > 0
		and type(setLine) == "number"
		and setLine > 0
		and type(mLine) == "number"
		and mLine > 0
		and sLine ~= mLine
		and sLine ~= setLine
	if not canIntrospect then
		api.getterFallback = setmetatable({}, { __mode = "k" })
		api.setterFallback = setmetatable({}, { __mode = "k" })
	end
	api.canIntrospect, api.sSrc, api.sLine, api.mSrc, api.mLine = canIntrospect, sSrc, sLine, mSrc, mLine
	const idProbe: any = { nil, INF, INF, E_SRC1, false, nil, nil }
	local probeRun = -2
	@native
	const function resolveGetter(fn: any): (any, boolean)
		if canIntrospect then
			const line = (debug.info :: any)(fn, "l")
			if line == sLine and (debug.info :: any)(fn, "s") == sSrc then
				const pNode, pIdx, pRun = curNode, curIdx, curRun
				probeRun -= 1
				curNode, curIdx, curRun = idProbe, E_SRC1, probeRun
				idProbe[E_SRC1] = nil
				fn()
				const inner = idProbe[E_SRC1]
				idProbe[E_SRC1] = nil
				curNode, curIdx, curRun = pNode, pIdx, pRun
				return inner, true
			elseif line == mLine and (debug.info :: any)(fn, "s") == mSrc then
				const pNode, pIdx, pRun, pNew, pOrd = curNode, curIdx, curRun, curNew, orderedReader
				probeRun -= 1
				orderedReader, curNode, curIdx, curRun, curNew = NO_READER, idProbe, E_SRC1, probeRun, nil
				idProbe[E_SRC1] = nil
				const ok = pcall(fn)
				const inner = idProbe[E_SRC1]
				idProbe[E_SRC1] = nil
				if curNew ~= nil then
					clearRange(curNew, 3, curNew[2])
					freeNew = curNew
				end
				orderedReader, curNode, curIdx, curRun, curNew = pOrd, pNode, pIdx, pRun, pNew
				if ok and inner ~= nil then
					return inner, false
				end
			end
			return nil, false
		elseif api.getterFallback ~= nil then
			const inner = api.getterFallback[fn]
			if inner ~= nil then
				return inner, inner[HEIGHT] == nil
			end
		end
		return nil, false
	end
	@native
	const function isRawSignalSetter(fn: any): boolean
		if type(fn) ~= "function" then
			return false
		elseif canIntrospect then
			const src, line = (debug.info :: any)(fn, "sl")
			return src == setSrc and line == setLine
		elseif api.setterFallback ~= nil then
			return api.setterFallback[fn] == true
		end
		return false
	end
	@native
	const function resolveRawNode(obj: any): (any, boolean)
		const t = type(obj)
		if t == "table" then
			const mt = getmetatable(obj)
			if mt == SignalMT or mt == ReadOnlySignalMT then
				return rawget(obj, 1), true
			elseif mt == ComputedMT then
				return rawget(obj, 1), false
			elseif mt == Node then
				const inner = rawget(obj, 1)
				return inner, inner ~= nil and inner[HEIGHT] == nil
			end
		elseif t == "function" then
			return resolveGetter(obj)
		end
		return nil, false
	end
	const function finishBatch(ok: boolean, ...: any): ...any
		batchDepth -= 1
		if batchDepth == 0 then
			wakeHook = api.savedWakeHook
			api.savedWakeHook = nil
			if ok then
				flush()
			else
				pcall(flush)
			end
		end
		if not ok then
			const err = ...
			error(err, 0)
		end
		return ...
	end
	const function batchImpl(fn: () -> ...any): ...any
		if type(fn) ~= "function" then
			error(`Flux.batch expects a function, got {compatTypeof(fn)}`, 3)
		end
		if batchDepth == 0 then
			api.savedWakeHook = wakeHook
			wakeHook = nil
		end
		batchDepth += 1
		return finishBatch((pcall :: (...any) -> (boolean, ...any))(fn))
	end
	const function watchImpl(
		source: any,
		fn: (nextValue: any, prevValue: any) -> (),
		opts: { immediate: boolean? }?
	): () -> ()
		if type(fn) ~= "function" then
			error(`Flux.watch expects a callback function, got {compatTypeof(fn)}`, 3)
		end
		const immediate = opts ~= nil and opts.immediate == true
		local initialized = false
		local prevValue: any = nil
		const eff = (api.effectImpl :: (fn: (...any) -> ...any) -> any)(function()
			const nextValue = readValue(source, true)
			if not initialized then
				initialized = true
				prevValue = nextValue
				if immediate then
					untrack(fn, nextValue, nil)
				end
				return
			end
			const prev = prevValue
			if nextValue ~= prev and not sameVal(nextValue, prev) then
				prevValue = nextValue
				untrack(fn, nextValue, prev)
			end
		end)
		return function()
			eff:Destroy()
		end
	end
	@native
	const function bindRawPropSub(s: any, instRef: any, prop: string, isAttr: boolean): any
		if s == nil then
			return nil
		end
		hasFastBinds = true
		const tag = if isAttr
			then weak.attrTag
			elseif type(instRef) == "table" and getmetatable(instRef) == weak.weakV then weak.weakPropTag
			else weak.propTag
		const h = s[HEIGHT]
		if h == nil then
			const n0 = s[OBSERVERS]
			if n0 == nil then
				return nil
			end
			const n = n0 + 1
			const e: any = { tag, INF, INF, E_SRC1 + 2, prop, s, n, instRef }
			if hasContexts then
				const pCtx = currentContext()
				if pCtx ~= nil then
					e.ctx, hasEffContext = pCtx, true
				end
			end
			s[OBSERVERS], s[n + SIG_OBS0] = n, e
			if hasHooks and n == 1 and s.hooks ~= nil then
				fireHook(s)
			end
			return e
		elseif h == INF or h == SCOPE or s[FN] == nil then
			return nil
		end
		const e: any = { tag, INF, INF, E_SRC1 + 2, prop, s, 0, instRef }
		if hasContexts then
			const pCtx = currentContext()
			if pCtx ~= nil then
				e.ctx, hasEffContext = pCtx, true
			end
		end
		const back = subscribe(s, e)
		if back < 0 then
			error(CYCLE_ERR, 0)
		end
		e[E_SRC1 + 1] = back
		return e
	end
	api.bindRawPropSub = bindRawPropSub
	api.resolveGetter = resolveGetter
	api.resolveRawNode = resolveRawNode
	api.isRawSignalSetter = isRawSignalSetter
	api.batch = batchImpl
	api.watch = watchImpl
end)()
@native
const function createEffect(fn: (() -> ...unknown) | ((prev: nil) -> ...unknown))
	if type(fn) ~= "function" then
		error(`Flux.createEffect expects a function, got {compatTypeof(fn)}`, 2)
	end
	const node: any = { fn, INF, 0, E_SRC1, false, nil, nil }
	const c = curChildren
	if c then
		const k = c[1] + 1
		c[1], c[k] = k, node
	elseif ownExtra or hasContexts or curNode or curOwner then
		attachChild(node, false)
	else
		warn("[Flux] createEffect: called outside an owning scope; it will run forever and cannot be disposed")
	end
	const qt = queueTail + 1
	queueTail, queue[qt] = qt, node
	if wakeHook ~= nil and not flushing and heapMin == INF and qt == queueHead then
		(wakeHook :: () -> ())()
	end
end

weak.finishScope = function(
	node: any,
	inner: any,
	pNode: any,
	pOwner: any,
	pSet: boolean,
	pIdx: number,
	pNew: any,
	pEval: any,
	ok: boolean,
	...: any
): (any, ...any)
	curNode, curOwner, ownerSet, curIdx, curNew, evalNode, curChildren, ownExtra =
		pNode, pOwner, pSet, pIdx, pNew, pEval, nil, pSet or (hasContexts and currentContext() ~= nil)
	if inner[FN] == false then
		reap(inner)
	end
	if not ok then
		disposeOne(inner)
		const err = ...
		error(if type(err) == "string" then `error while running scope():\n{err}` else err, 0)
	end
	return node, ...
end
@native
const function scopeImpl(fn: (scope: Scope) -> ...any): (Scope, ...any)
	if type(fn) ~= "function" then
		error(`Flux.scope expects a function, got {compatTypeof(fn)}`, 2)
	end
	const inner = { nil, SCOPE, INF, true, false, false, true, false, false, false }
	attachChild(inner, true)
	const node: any = setmetatable({ inner }, Node)
	const pNode, pOwner, pSet, pIdx, pNew, pEval = curNode, curOwner, ownerSet, curIdx, curNew, evalNode
	if pEval == nil and pNode ~= nil and pNode ~= runningEffect then
		evalNode = pNode
	end
	orderedReader, curNode, curOwner, ownerSet, curChildren = NO_READER, nil, inner, false, nil
	return weak.finishScope(node, inner, pNode, pOwner, pSet, pIdx, pNew, pEval, runSetup(fn, node))
end
@native
const function signalImpl(init: any, eq: any): any
	-- 6-slot signal layout keeps SEEN (5) and first observer SIG_OBS1 (6) in a 96B array with zero rehash on subscribe.
	const n: any = { init, nil, 0, 0, 0, nil }
	if eq ~= nil then
		if eq ~= false and type(eq) ~= "function" then
			error(`Flux.signal equals expects a function, false, or nil, got {compatTypeof(eq)}`, 2)
		end
		weak.eqSigs[n], n.equals, liveSigEquals, hasSigEquals, slowPost = true, eq, liveSigEquals + 1, true, true
	end
	return setmetatable({ n }, SignalMT)
end
@native
const function computedImpl(fn: any, eq: any): any
	if type(fn) ~= "function" then
		error(`Flux.computed expects a function, got {compatTypeof(fn)}`, 2)
	end
	const node: any = { nil, 1, 0, false, 0, 0, fn, SRC1, false, false, nil, nil }
	if eq ~= nil then
		if eq ~= false and type(eq) ~= "function" then
			error(`Flux.computed equals expects a function, false, or nil, got {compatTypeof(eq)}`, 2)
		end
		api.wrapComputedEquals(node, fn, eq)
	end
	const c = curChildren
	if c then
		const k = c[1] + 1
		c[1], c[k], parents[node] = k, node, c
		if c.indexed then
			c[node] = k
		end
	elseif ownExtra or hasContexts or curNode or curOwner then
		attachChild(node, true)
	end
	return setmetatable({ node }, ComputedMT)
end
@native
const function effectImpl(fn: (...any) -> ...any): any
	if type(fn) ~= "function" then
		error(`Flux.effect expects a function, got {compatTypeof(fn)}`, 2)
	end
	const node: any = { fn, INF, 0, E_SRC1, false, nil, nil }
	const c = curChildren
	if c then
		const k = c[1] + 1
		c[1], c[k], parents[node] = k, node, c
		if c.indexed then
			c[node] = k
		end
	elseif ownExtra or hasContexts or curNode or curOwner then
		attachChild(node, true)
	end
	const qt = queueTail + 1
	queueTail, queue[qt] = qt, node
	if wakeHook ~= nil and not flushing and heapMin == INF and qt == queueHead then
		(wakeHook :: () -> ())()
	end
	return setmetatable({ node }, Node)
end
api.effectImpl = effectImpl
api.safeCreate = require("./Safe").create({
	computed = computedImpl,
	signal = signalImpl,
	isDisposed = isDisposed,
	currentOwner = function(): any
		return curNode
	end,
	retainSources = function(owner: any)
		if owner == nil or curNode ~= owner then
			return
		end
		const last = owner[NSRC] - 2
		for i = curIdx, last, 2 do
			const s = owner[i]
			if s and s ~= owner and not isDisposed(s) then
				if curIdx == i then
					curIdx = i + 2
				elseif s[SEEN] ~= curRun then
					track(s)
				end
			end
		end
	end,
	warn = warn,
	runProtected = function(tryFn: () -> any, onEffectError: (unknown) -> boolean): (boolean, any, any)
		const self, pOwner, pSet, pCtx, pEval = curNode, curOwner, ownerSet, currentContext(), evalNode
		const ok, result = pcall(safeErrorCtx.provide, safeErrorCtx, onEffectError, tryFn)
		if ok then
			return true, result, self
		end
		restore(true, self, pOwner, pSet, pCtx, pEval, nil)
		if self and self[CHILDREN] then
			disposeChildren(self, CHILDREN, self[VALUE], false)
		end
		return false, result, if self and self[FN] ~= nil then self else nil
	end,
	recover = function(owner: any, handler: (unknown, () -> ()) -> any, err: unknown, reset: () -> ()): any
		const n, pOwner, pSet, pEval = curNode, curOwner, ownerSet, evalNode
		if pEval == nil and n ~= nil and n ~= runningEffect then
			evalNode = n
		end
		orderedReader, curNode, curChildren, curOwner, ownerSet, ownExtra = NO_READER, nil, nil, owner, true, true
		const ok, result = pcall(handler, err, reset)
		curNode, evalNode, curChildren, curOwner, ownerSet, ownExtra =
			n, pEval, nil, pOwner, pSet, pSet or currentContext() ~= nil
		if not ok then
			error(result, 0)
		end
		return result
	end,
})
const function safeImpl(tryFn: any, fallback: any, equals: any): any
	return api.safeCreate(tryFn, fallback, equals)
end

@native
const function unsubFastBind(s: any, item: any, back: number, checkPrunes: boolean)
	const n = s[OBSERVERS]
	if n == back and (not hasHooks or back > 1 or s.hooks == nil) then
		s[back + SIG_OBS0], s[OBSERVERS] = nil, back - 1
		if checkPrunes and back == 1 then
			const pr = s.prune
			if pr ~= nil then
				const arg = s.pruneArg
				s.prune, s.pruneArg = nil, nil
				weak.pushPrune(pr, arg)
			end
		end
	else
		unsubscribe(s, item, back)
	end
end

@native
const function disposeFastBindEntries(
	list: { any },
	fromIdx: number,
	toIdx: number,
	step: number,
	skipSrc: any,
	fallback: (any) -> ()
)
	const propTag, weakPropTag, attrTag, fnPropTag, fnAttrTag, fn1PropTag, fn1AttrTag, checkPrunes, hooksOn =
		weak.propTag,
		weak.weakPropTag,
		weak.attrTag,
		weak.fnPropTag,
		weak.fnAttrTag,
		weak.fn1PropTag,
		weak.fn1AttrTag,
		weak.hasPrunes,
		hasHooks
	for i = fromIdx, toIdx, step do
		const item = list[i]
		if not item then
			continue
		end
		const it = type(item)
		if it == "table" then
			const fn = rawget(item, 1)
			if fn == propTag or fn == weakPropTag or fn == attrTag then
				const src, back = item[E_SRC1], item[E_SRC1 + 1]
				item[E_FN], item[STAMP], item[E_SRC1], item[8] = nil, INF, nil, nil
				if src and src ~= TOMB and src ~= skipSrc then
					const n = src[OBSERVERS]
					if n == back and (not hooksOn or back > 1 or src.hooks == nil) then
						src[back + SIG_OBS0], src[OBSERVERS] = nil, back - 1
						if checkPrunes and back == 1 then
							const pr = src.prune
							if pr ~= nil then
								const arg = src.pruneArg
								src.prune, src.pruneArg = nil, nil
								weak.pushPrune(pr, arg)
							end
						end
					else
						unsubscribe(src, item, back)
					end
				end
				continue
			elseif fn == fn1PropTag or fn == fn1AttrTag then
				const src, back = item[E_SRC1], item[E_SRC1 + 1]
				item[E_FN], item[STAMP], item[E_SRC1], item[8], item[9], item[11] = nil, INF, nil, nil, nil, nil
				if src and src ~= TOMB and src ~= skipSrc then
					const n = src[OBSERVERS]
					if n == back and (not hooksOn or back > 1 or src.hooks == nil) then
						src[back + SIG_OBS0], src[OBSERVERS] = nil, back - 1
						if checkPrunes and back == 1 then
							const pr = src.prune
							if pr ~= nil then
								const arg = src.pruneArg
								src.prune, src.pruneArg = nil, nil
								weak.pushPrune(pr, arg)
							end
						end
					else
						unsubscribe(src, item, back)
					end
				end
				continue
			elseif fn == nil then
				if rawget(item, 2) == INF then
					if item.promoted ~= nil then
						fallback(item)
					end
					continue
				end
				const disc = item.Disconnect
				if type(disc) == "function" then
					disc(item)
					continue
				end
			elseif (fn == fnPropTag or fn == fnAttrTag) and item[E_CHILDREN] == false then
				const nsrc = item[E_NSRC]
				item[E_FN], item[STAMP], item[E_NSRC], item.ref, item.fn, item.val =
					nil, INF, DISPOSED_NSRC, nil, nil, nil
				for j = nsrc - 2, E_SRC1, -2 do
					const src = item[j]
					if src and src ~= TOMB and src ~= skipSrc then
						unsubFastBind(src, item, item[j + 1], checkPrunes)
					end
					item[j], item[j + 1] = nil, nil
				end
				continue
			else
				const disc = item.Disconnect
				if type(disc) == "function" then
					disc(item)
					continue
				end
			end
		elseif it == "userdata" then
			const disc: any = (item :: any).Disconnect
			if type(disc) == "function" then
				(disc :: (any) -> ())(item)
				continue
			end
		end
		fallback(item)
	end
end

const Graph = {
	--[[
	Creates a writable [signal](https://flux.kohl.gg/guide/concepts/signals) holding `initial`. Uses `equals`
	(default SameValueZero, so `NaN == NaN` does not re-propagate; pass `false` to notify on every write) to skip
	unchanged writes. Signals are not owned by enclosing scopes and are garbage-collected once unreferenced.

	```luau
	const count = Flux.signal(0)
	count:set(count() + 1)
	```

	[Open Documentation](https://flux.kohl.gg/guide/concepts/signals)
	]]
	signal = signalImpl :: <T>(initial: T, equals: (false | (a: T, b: T) -> boolean)?) -> Signal<T>,
	--[[
	Creates a lazily cached [computed](https://flux.kohl.gg/guide/concepts/computeds) node derived from `fn`.
	Re-evaluates only when read after a dependency changes, and runs `equals` (default SameValueZero, so
	`NaN == NaN` does not re-propagate; pass `false` to always propagate) untracked to keep the previous cached value
	and stop propagation when unchanged. Live self-cycles throw a cycle error; dormant or unobserved self-reads keep
	their cached value until observed.

	```luau
	const total = Flux.computed(function()
		return price() * quantity()
	end)
	```

	[Open Documentation](https://flux.kohl.gg/guide/concepts/computeds)
	]]
	computed = computedImpl :: <T>(fn: (prev: NoInfer<T>?) -> T, equals: (false | (a: T, b: T) -> boolean)?) -> Node<T>,
	--[[
	Schedules `fn` to run on the next flush and re-run whenever any node it reads changes. Owned by the enclosing
	scope or stopped manually with `node:Destroy()`.

	```luau
	Flux.effect(function()
		print("count is", count())
	end)
	```

	[Open Documentation](https://flux.kohl.gg/guide/concepts/effects)
	]]
	effect = effectImpl :: (fn: (() -> ...unknown) | ((prev: nil) -> ...unknown)) -> Node<nil>,
	--[[
	Creates a lightweight signal without a node wrapper and returns `(getter, setter)`. Uses SameValueZero equality
	(`NaN == NaN` does not re-propagate) unless `equals` is given. Faster and smaller than `Flux.signal`, with no
	methods (`Destroy`, `onObserved`, and so on).

	```luau
	const count, setCount = Flux.createSignal(0)
	Flux.effect(function()
		print(count())
	end)
	setCount(count() + 1)
	```

	[Open Documentation](https://flux.kohl.gg/guide/tips/optimization#zero-wrapper-primitives)
	]]
	createSignal = createSignal,
	--[[
	Creates a lightweight computed without a node wrapper and returns its tracked getter function. Owned by the
	active scope or reaction like `Flux.computed`, with the same SameValueZero default equality and cycle rules.

	```luau
	const count, setCount = Flux.createSignal(1)
	const doubled = Flux.createMemo(function()
		return count() * 2
	end)
	```

	[Open Documentation](https://flux.kohl.gg/guide/tips/optimization#zero-wrapper-primitives)
	]]
	createMemo = createMemo,
	--[[
	Creates a lightweight effect without returning a node wrapper. Owned by the active scope or reaction like
	`Flux.effect`; warns at root if called outside an owning scope because it cannot be disposed.

	```luau
	const scope = Flux.scope(function()
		const count, setCount = Flux.createSignal(0)
		Flux.createEffect(function()
			print("count is", count())
		end)
		setCount(1)
	end)
	scope:Destroy()
	```

	[Open Documentation](https://flux.kohl.gg/guide/tips/optimization#zero-wrapper-primitives)
	]]
	createEffect = createEffect,
	--[[
	Runs all queued [effects](https://flux.kohl.gg/guide/concepts/effects) immediately instead of waiting for the
	next frame.

	[Open Documentation](https://flux.kohl.gg/guide/tips/testing#deterministic-effects-with-flux-flush)
	]]
	flush = flush,
	--[[
	Groups reactive writes inside `fn`, suppressing intermediate frame wakeups, and flushes pending
	[effects](https://flux.kohl.gg/guide/concepts/effects) once synchronously when the outermost batch exits.
	Forwards all return values from `fn`.

	```luau
	Flux.batch(function()
		firstName:set("Ada")
		lastName:set("Lovelace")
	end)
	```

	[Open Documentation](https://flux.kohl.gg/guide/concepts/effects#batching-updates-with-flux-batch)
	]]
	batch = function<R...>(fn: () -> R...): R...
		return api.batch(fn)
	end,
	--[[
	Watches a reactive `source` (node, `createSignal`/`createMemo` getter, or getter function) and calls
	`fn(nextValue, prevValue)` untracked whenever its value changes. Pass `{ immediate = true }` to also invoke `fn`
	on the initial flush with `(initialValue, nil)`. Owned by the active scope and returns a disconnect function.

	```luau
	const stop = Flux.watch(score, function(nextScore, prevScore)
		print(`Score: {prevScore} -> {nextScore}`)
	end)
	```

	[Open Documentation](https://flux.kohl.gg/guide/concepts/effects#watching-changes-with-flux-watch)
	]]
	watch = function<S>(
		source: S,
		fn: (nextValue: Unwrap<S>, prevValue: Unwrap<S>?) -> (),
		opts: { immediate: boolean? }?
	): () -> ()
		return api.watch(source, fn, opts)
	end,
	--[[
	Runs `fn` in a new owner [scope](https://flux.kohl.gg/guide/concepts/scopes) and returns `(scope, ...)` with all
	values returned by `fn`. Calling `scope:Destroy()` tears down every computed, effect, instance, and `cleanup`
	created inside `fn`.

	```luau
	const scope, frame = Flux.scope(function()
		return Flux.new "Frame" { Parent = gui }
	end)
	scope:Destroy() -- destroys the frame and everything bound to it
	```

	[Open Documentation](https://flux.kohl.gg/guide/concepts/scopes#creating-a-scope)
	]]
	scope = scopeImpl :: <R...>(fn: (scope: Scope) -> R...) -> (Scope, R...),
	--[[
	Captures the active scope in a runner that returns all results from `fn`. Throws if called outside a reactive owner.
	After disposal it skips `fn` and returns `nil`. Strict Luau infers optional types for the first four results and
	`unknown` for additional results.

	[Open Documentation](https://flux.kohl.gg/guide/concepts/scopes#capturing-the-active-scope)
	]]
	here = function(): Here
		if currentOwner() == nil then
			error("Flux.here() must be called inside a reactive scope, computed, or effect", 2)
		end
		const inner = { nil, SCOPE, INF, true, false, false, true, false, false, false }
		attachChild(inner, true)
		const home: any = setmetatable({ inner }, Node)
		const function runHere(fn: () -> ...unknown): ...unknown
			if inner[FN] ~= false then
				return withOwner(home, fn)
			end
			return nil
		end
		return runHere :: Here
	end,
	--[[
	Registers `obj` to be disposed in LIFO (reverse registration) order via
	[`Flux.dispose`](https://flux.kohl.gg/guide/concepts/scopes#disposing-by-hand-with-flux-dispose) before the
	running reaction re-runs and when its owner is destroyed. Cleanup functions receive
	`(previousValue, isDestroyed)`.

	```luau
	Flux.effect(function()
		const connection = button.Activated:Connect(onClick)
		Flux.cleanup(connection)
	end)
	```

	[Open Documentation](https://flux.kohl.gg/guide/concepts/effects#cleanup-with-flux-cleanup)
	]]
	cleanup = cleanup,
	--[[
	Tears down `obj` immediately (functions, instances, connections, threads, objects with `Destroy`/`Disconnect`
	methods, or dense and sparse numeric arrays like `{ nil, fn }` traversed with cycle protection). Plain
	non-numeric record tables stay untouched. Runs untracked and warns on error instead of throwing.

	```luau
	const connections = { part.Touched:Connect(onTouched), part.Destroying:Connect(onGone) }
	Flux.dispose(connections)
	```

	[Open Documentation](https://flux.kohl.gg/guide/concepts/scopes#disposing-by-hand-with-flux-dispose)
	]]
	dispose = function(obj: Clean.Cleanable?)
		api.runDisposer(obj, false)
	end,
	--[[
	Returns the active reactive owner, or `nil` at the root. Pass it to
	[`Flux.withOwner`](https://flux.kohl.gg/guide/concepts/scopes#capturing-the-active-scope) to attach deferred
	work to the same scope.

	[Open Documentation](https://flux.kohl.gg/guide/concepts/scopes#capturing-the-active-scope)
	]]
	getOwner = getOwner,
	--[[
	Runs `fn` with `owner` (from `Flux.getOwner`, a node, or `nil` for unowned roots) as the active owner and
	restores its captured [context](https://flux.kohl.gg/guide/concepts/context#deferred-code). If `owner` is
	already destroyed, anything created inside `fn` disposes as soon as `fn` finishes.

	[Open Documentation](https://flux.kohl.gg/guide/concepts/scopes#capturing-the-active-scope)
	]]
	withOwner = withOwner :: <T...>(owner: Scope | Node<unknown> | Owner | nil, fn: () -> T...) -> T...,
	--[[
	Runs `fn` without dependency [tracking](https://flux.kohl.gg/guide/concepts/tracking) and returns its result.

	```luau
	Flux.effect(function()
		const id = selected() -- tracked
		const name = Flux.untrack(function()
			return names()[id]
		end) -- not tracked
	end)
	```

	[Open Documentation](https://flux.kohl.gg/guide/concepts/tracking#flux-untrack)
	]]
	untrack = untrack :: <A..., R...>(fn: (A...) -> R..., A...) -> R...,
	--[[
	Reads a `Reactive` value (node, getter function, or plain value) without subscribing the running reaction.

	[Open Documentation](https://flux.kohl.gg/guide/concepts/tracking#flux-raw)
	]]
	raw = (@native function(o: any): any
		const t = type(o)
		if t == "table" and getmetatable(o) == SignalMT then
			return o[1][VALUE]
		elseif t == "function" then
			const inner, isSig = api.resolveGetter(o)
			if inner ~= nil and isSig then
				return inner[VALUE]
			end
		end
		return readValue(o, false)
	end) :: <T>(object: T) -> Unwrap<T>,
	--[[
	Reads a `Reactive` value (node, getter function, or plain value) and subscribes the running reaction when the
	source is dynamic.

	```luau
	const function Label(props: { text: Flux.Reactive<string> })
		return Flux.new "TextLabel" {
			Text = function()
				return string.upper(Flux.read(props.text))
			end,
		}
	end
	```

	[Open Documentation](https://flux.kohl.gg/guide/concepts/tracking#flux-read)
	]]
	read = (function(o: any): any
		return readValue(o, true)
	end) :: <T>(object: T) -> Unwrap<T>,
	--[[
	Creates a [computed](https://flux.kohl.gg/guide/concepts/computeds) error boundary that evaluates `tryFn` and
	returns `fallback` (a static value or an untracked `(err, reset) -> T` function) if `tryFn` or any descendant
	effect created inside it throws. Partial child scopes and cleanups from `tryFn` dispose before `fallback` runs.
	Recovers automatically on tracked dependency changes or when `reset()` is called asynchronously or from an event
	handler (calling `reset()` synchronously inside `fallback` warns and is ignored).

	[Open Documentation](https://flux.kohl.gg/guide/tips/errors#structured-error-handling-flux-safe)
	]]
	safe = safeImpl :: (<T, F>(
		tryFn: () -> T,
		fallback: (err: unknown, reset: () -> ()) -> F,
		equals: (false | (a: T | F, b: T | F) -> boolean)?
	) -> Node<T | F>) & (<T, F>(
		tryFn: () -> T,
		fallback: F & NonFunction<F>,
		equals: (false | (a: T | F, b: T | F) -> boolean)?
	) -> Node<T | F>),
	--[[
	Creates a [context](https://flux.kohl.gg/guide/concepts/context) with the given `default` value for passing data
	down a component tree without prop drilling.

	```luau
	const Theme = Flux.context("dark")
	Theme:provide("light", function()
		return App {}
	end)
	```

	[Open Documentation](https://flux.kohl.gg/guide/concepts/context#creating-a-context)
	]]
	context = Context.context,
	--[[
	Wraps `fn` so every call sees the [context](https://flux.kohl.gg/guide/concepts/context#deferred-code) values
	active when `bindContext` ran. Event handlers in `Flux.new` and `Flux.edit` do this automatically.

	```luau
	const onClick = Flux.bindContext(function()
		print(ThemeContext:get()) -- the value provided where onClick was made
	end)
	```

	[Open Documentation](https://flux.kohl.gg/guide/concepts/context#deferred-code)
	]]
	bindContext = Context.bindContext,
	--[[
	Returns `true` if `value` is a Flux [node](https://flux.kohl.gg/guide/concepts/signals).

	[Open Documentation](https://flux.kohl.gg/guide/concepts/tracking)
	]]
	isNode = isNode,
	--[[
	Returns `true` if `value` is a reactive source (a Flux [node](https://flux.kohl.gg/guide/concepts/signals) or a
	getter function).

	[Open Documentation](https://flux.kohl.gg/guide/concepts/tracking)
	]]
	isReactive = isReactive,
	--[[
	Returns `true` inside an active dependency-tracking reaction (`computed` or `effect` evaluation).

	[Open Documentation](https://flux.kohl.gg/guide/concepts/tracking#flux-istracking)
	]]
	isTracking = function(): boolean
		return curNode ~= nil
	end,
	--- @ignore
	_internal = table.freeze({
		sameValue = sameValUntracked,
		new = function(obj: any, isEff: boolean?, eq: any): any
			return if isNode(obj)
				then obj
				elseif type(obj) == "function" then (if isEff then effectImpl(obj) else computedImpl(obj, eq))
				else signalImpl(obj, eq)
		end,
		isDynamic = isReactive,
		isRawStale = function(inner: any): boolean
			return inner[STAMP] == 0
		end,
		isSignal = function(n: any): boolean
			if type(n) ~= "table" then
				return false
			end
			const mt = getmetatable(n)
			return mt == SignalMT or mt == ReadOnlySignalMT
		end,
		isComputed = function(n: any): boolean
			return type(n) == "table" and getmetatable(n) == ComputedMT
		end,
		signalGet = SignalMT.get,
		signalSet = SignalMT.set,
		rawSignal = function(init: any): any
			return { init, nil, 0, 0, 0, nil }
		end,
		rawSignalGet = getSignal,
		wrapSignal = function(inner: any): any
			return setmetatable({ inner }, SignalMT)
		end,
		wrapReadOnlySignal = function(raw: any): any
			const inner = if getmetatable(raw) ~= nil then rawget(raw, 1) else raw
			return setmetatable({ inner }, ReadOnlySignalMT)
		end,
		disposeRawSignal = disposeOne,
		computedGet = ComputedMT.get,
		syncEffect = syncEffect,
		enableFastBinds = function()
			hasFastBinds = true
		end,
		setIndexSignal = @native function(nodeObj: any, value: any)
			setSignal(nodeObj[1], value, false)
		end,
		setIndexSignals = @native function(buf: { any }, count: number)
			if count <= 0 then
				return
			end
			const ep = epoch + 1
			epoch = ep
			const isFlushing = flushing
			if isFlushing then
				checkHeap, orderedReader = true, NO_READER
			end
			const direct = curNode == nil and runningEffect == noEffect and nestedRunning == 0
			const ev = evalNode
			const checkSelf = not direct
				or (ev ~= nil and (curIdx ~= SRC1 + 2 or curNew ~= nil or ev[HEIGHT] == INF or ev[HEIGHT] == SCOPE))
			const singleSrc = if not checkSelf and ev ~= nil then ev[SRC1] else nil
			const hp, q = heap, queue
			local qt, hMin, hMax = queueTail, heapMin, heapMax
			local woke = false
			for i = 1, count, 2 do
				const node = buf[i][1]
				const n = node[OBSERVERS]
				if not n then
					continue
				end
				node[VALUE], node[SIG_CHANGED] = buf[i + 1], ep
				if n > 0 then
					woke = true
					if direct and n == 1 then
						const o = node[SIG_OBS1]
						if o[STAMP] ~= 0 then
							o[STAMP] = 0
							const h = o[HEIGHT]
							if h == INF then
								qt += 1
								q[qt] = o
							elseif not o[NEXT] then
								o[NEXT], hp[h] = hp[h] or true, o
								if h < hMin then
									hMin = h
								end
								if h > hMax then
									hMax = h
								end
							end
						end
					else
						queueTail, heapMax = qt, hMax
						if hMin < heapMin then
							heapMin, liveMax = hMin, hMin + LIVE_BASE
						end
						markObservers(node, n)
						qt, hMin, hMax = queueTail, heapMin, heapMax
					end
				end
				if checkSelf or node == singleSrc then
					queueTail, heapMax = qt, hMax
					if hMin < heapMin then
						heapMin, liveMax = hMin, hMin + LIVE_BASE
					end
					markSelf(node)
					qt, hMin, hMax = queueTail, heapMin, heapMax
				end
			end
			queueTail, heapMax = qt, hMax
			if hMin < heapMin then
				heapMin, liveMax = hMin, hMin + LIVE_BASE
			end
			if woke and not isFlushing and wakeHook ~= nil then
				(wakeHook :: () -> ())()
			end
		end,
		mountKeyedRow = (function()
			const pLast = weak.lastScopedInst
			return @native function(
				held: any,
				value: any,
				hasItems: boolean,
				keyedByValue: boolean,
				index: any,
				map: (any, any) -> any
			): (boolean, any, any, any, boolean)
				const s: any = { held, nil, 0, 0, nil, nil, owned = nil }
				const node = setmetatable({ s }, SignalMT)
				const pCtx = if hasContexts then currentContext() else nil
				if pCtx ~= nil then
					s.ctx = pCtx
				end
				const itemNode: any = if hasItems then setmetatable({ { value, nil, 0, 0 } }, SignalMT) else nil
				const a = if hasItems then node elseif keyedByValue then node else index
				const b = if hasItems then itemNode elseif keyedByValue then value else node
				const pNode, pOwner, pSet, pEval, pCh = curNode, curOwner, ownerSet, evalNode, curChildren
				pLast[1] = nil
				orderedReader, curNode, curOwner, ownerSet, ownExtra, curChildren = NO_READER, nil, s, true, true, nil
				const ok, mapped = pcall(map, a, b)
				curNode, curOwner, ownerSet, evalNode, curChildren = pNode, pOwner, pSet, pEval, pCh
				ownExtra = pSet or pCtx ~= nil
				if pCtx ~= nil then
					setCtx(pCtx)
				end
				const owned = ok and mapped ~= nil and pLast[1] == mapped
				pLast[1] = nil
				if s[OBSERVERS] == nil then
					reap(s)
				end
				return ok, mapped, node, itemNode, owned
			end
		end)(),
		fastSelectorGet = (function()
			const fnProbe = weak.fnProbe
			return @native function(self: any, key: any): boolean
				const wi = self[1]
				if wi ~= nil and wi[STAMP] ~= 0 then
					const kt = type(key)
					if (kt == "number" and key == key) or kt == "string" or kt == "boolean" then
						const r = curNode
						if r == nil then
							return self[3] == key
						end
						const nodes = self[2]
						const s = nodes[key]
						if r == fnProbe and curIdx == E_SRC1 then
							if s ~= nil then
								r[E_SRC1], curIdx = s, E_SRC1 + 2
								return s[VALUE]
							end
							const selected = self[3] == key
							const ns: any = { selected, nil, 0, 0, nil, nil, nil, prune = self[4], pruneArg = key }
							nodes[key], self[5] = ns, self[5] + 1
							r[E_SRC1], curIdx = ns, E_SRC1 + 2
							if not weak.hasPrunes then
								weak.hasPrunes = true
							end
							return selected
						end
						if s ~= nil then
							return getSignal(s)
						end
						const selected = self[3] == key
						const ns: any = { selected, nil, 0, 0 }
						nodes[key], self[5] = ns, self[5] + 1
						const val = getSignal(ns)
						if livePull or r[HEIGHT] == INF or r[OBSERVERS] ~= false then
							if isNodeObserved(ns) then
								ns.prune = self[4]
								ns.pruneArg = key
								weak.hasPrunes = true
							else
								const list = pendingPrunes or {}
								pendingPrunes = list
								const k = #list
								list[k + 1], list[k + 2], list[k + 3] = ns, self._evictSlot, key
							end
						else
							self._pending[ns] = key
							setSignal(self._sweepSignal[1], true, true)
						end
						return val
					end
				end
				if wi == nil then
					error("Flux.selector: cannot read a destroyed selector", 2)
				end
				return self._slowGet(self, key)
			end
		end)(),
		pushInstClean = @native function(owner: any, inst: any, obj: any): { any }
			if weak.recentOwnerRef ~= nil and weak.recentOwnerRef[1] == owner then
				(weak.flushRecent :: () -> ())()
			end
			if not anyCleanups then
				anyCleanups, weak.anyCleanups = true, true
			end
			weak.lastScopedInst[1] = inst
			const h = owner[HEIGHT]
			if h == nil then
				const c = owner.owned
				if c ~= nil then
					if c[1] == weak.instCleanTag then
						const created = { c, obj, nil, nil }
						owner.owned = { 1, fns = created }
						return created
					end
					const fns = c.fns
					if fns ~= nil then
						fns[#fns + 1] = obj
						return fns
					end
					const created = { obj, nil, nil, nil }
					c.fns = created
					return created
				end
				const created = { obj, nil, nil, nil }
				owner.owned = { 1, fns = created }
				return created
			end
			const c = childrenOf(owner)
			const fns = c.fns
			if fns ~= nil then
				fns[#fns + 1] = obj
				return fns
			end
			const created = { obj, nil, nil, nil }
			c.fns = created
			return created
		end,
		commitInstClean = @native function(owner: any, obj: any, isClean: boolean)
			if not anyCleanups then
				anyCleanups, weak.anyCleanups = true, true
			end
			const h = owner[HEIGHT]
			if h == nil then
				const c = owner.owned
				if c == nil then
					owner.owned = if isClean then obj else { 1, fns = { obj } }
					return
				end
				if c[1] == weak.instCleanTag then
					owner.owned = { 1, fns = { c, obj } }
					return
				end
				const fns = c.fns
				if fns ~= nil then
					fns[#fns + 1] = obj
				else
					c.fns = { obj }
				end
				return
			end
			const c = childrenOf(owner)
			const fns = c.fns
			if fns ~= nil then
				fns[#fns + 1] = obj
			else
				c.fns = { obj }
			end
		end,
		takeFastBinds = function(nodeObj: any): { any }?
			const s = rawget(nodeObj, 1)
			if s == nil or s[HEIGHT] ~= nil then
				return nil
			end
			const n = s[OBSERVERS]
			if n == nil or n == 0 then
				return nil
			end
			const propTag, weakPropTag, attrTag = weak.propTag, weak.weakPropTag, weak.attrTag
			local found: { any }? = nil
			for i = SIG_OBS1, n + SIG_OBS0 do
				const o = s[i]
				if o ~= nil and o[HEIGHT] == INF then
					const fn = o[E_FN]
					if fn == propTag or fn == weakPropTag or fn == attrTag then
						if found == nil then
							found = { o }
						else
							found[#found + 1] = o
						end
					end
				end
			end
			return found
		end,
		createSelectorNode = function(selected: boolean, evictFn: (any) -> (), slot: any): (any, boolean, boolean)
			const s: any = { selected, nil, 0, 0 }
			const r = curNode
			if r == weak.fnProbe and curIdx == E_SRC1 then
				r[E_SRC1], curIdx = s, E_SRC1 + 2
				s.prune = evictFn
				if slot ~= nil then
					s.pruneArg = slot
				end
				weak.hasPrunes = true
				return s, selected, true
			end
			const val = getSignal(s)
			if r ~= nil and (livePull or r[HEIGHT] == INF or r[OBSERVERS] ~= false) then
				if isNodeObserved(s) then
					s.prune = evictFn
					if slot ~= nil then
						s.pruneArg = slot
					end
					weak.hasPrunes = true
				else
					const list = pendingPrunes or {}
					pendingPrunes = list
					const k = #list
					list[k + 1], list[k + 2], list[k + 3] = s, evictFn, if slot ~= nil then slot else false
				end
				return s, val, true
			end
			return s, val, false
		end,
		getRawSignal = getSignal,
		setRawSignal = setSignal,
		evictRawSignal = function(s: any)
			if s ~= nil and s[OBSERVERS] ~= nil then
				setSignal(s, false, true)
				disposeOne(s)
			end
		end,
		pruneRawSignal = function(s: any, onDrop: (any) -> (), arg: any)
			if s == nil or s[OBSERVERS] == nil then
				return
			elseif isNodeObserved(s) then
				s.prune = onDrop
				if arg ~= nil then
					s.pruneArg = arg
				end
				weak.hasPrunes = true
			else
				onDrop(arg)
			end
		end,
		destroyRowsBatch = @native function(
			rows: { [any]: any },
			disposeExtra: (any) -> (),
			keepGen: number?
		): (number, number)
			if weak.recentOwnerRef ~= nil and weak.recentOwnerRef[1] ~= nil then
				(weak.flushRecent :: () -> ())()
			end
			const propTag, weakPropTag, icTag = weak.propTag, weak.weakPropTag, weak.instCleanTag
			const icMap, fallback = weak.instCleanMap, weak.disposeFallbackFn :: (any) -> ()
			const noHooks, noDestroys, noEquals = not hasHooks, not hasDestroys, not hasSigEquals
			local liveN, removed = 0, 0
			weak.pruneDefer += 1
			for k, row in rows do
				if keepGen ~= nil then
					if row[4] == keepGen then
						liveN += 1
						continue
					end
					rows[k] = nil
					removed += 1
				end
				const s: any = row[1][1]
				if s ~= nil and s[OBSERVERS] ~= nil then
					const owned = s.owned
					if
						(noHooks or s.hooks == nil)
						and (noDestroys or s.destroys == nil)
						and (noEquals or s.equals == nil)
						and parents[s] == nil
						and owned ~= nil
						and (
							owned[1] == icTag
							or (
								owned[1] == 1
								and owned.fns ~= nil
								and #owned.fns == 1
								and type(owned.fns[1]) == "table"
								and rawget(owned.fns[1], 1) == icTag
							)
						)
					then
						const ic = if owned[1] == icTag then owned else owned.fns[1]
						s.owned = nil
						const inst: any = ic[2]
						if inst then
							ic[2] = false
							icMap[inst] = nil
							-- LIFO pass matches reverse creation order so multi-observer selector slots tail-pop in O(1).
							disposeFastBindEntries(ic, #ic, 3, -1, s, fallback)
							table.clear(ic)
							inst:Destroy()
						end
						const n = s[OBSERVERS]
						if n ~= nil and n > 0 then
							if n == 1 then
								const o = s[SIG_OBS1]
								if
									o ~= nil
									and ((o[E_FN] ~= propTag and o[E_FN] ~= weakPropTag) or o[8] ~= inst)
									and o[E_FN] ~= nil
								then
									removeSource(o, s)
								end
							else
								for i = SIG_OBS1, n + SIG_OBS0 do
									const o = s[i]
									if o ~= nil and o[E_FN] ~= nil then
										removeSource(o, s)
									end
								end
							end
						end
						s[VALUE], s[OBSERVERS] = nil, nil
					else
						disposeOne(s)
					end
				end
				const itemNode = row[2]
				if itemNode ~= nil then
					const is: any = itemNode[1]
					if is ~= nil and is[OBSERVERS] ~= nil then
						disposeOne(is)
					end
				end
				if row[8] ~= 2 then
					disposeExtra(row[3])
				end
			end
			if keepGen == nil then
				table.clear(rows)
			end
			weak.pruneDefer -= 1
			if pendingPrunes ~= nil then
				maybeFlushPrunes()
			end
			return liveN, removed
		end,
		disposePlainSignals = @native function(nodes: { [any]: any })
			for _, s in nodes do
				if s ~= nil and s[OBSERVERS] ~= nil then
					disposeOne(s)
				end
			end
			table.clear(nodes)
		end,
		flatArrays = weak.flatArrays,
		resolveGetter = api.resolveGetter,
		resolveRawNode = api.resolveRawNode,
		isRawSignalSetter = api.isRawSignalSetter,
		wrapRawSignal = function(s: any): any
			return setmetatable({ s }, SignalMT)
		end,
		bindRawPropSub = api.bindRawPropSub,
		bindPropSub = function(nodeObj: any, instRef: any, prop: string, isAttr: boolean): any
			return api.bindRawPropSub(rawget(nodeObj, 1), instRef, prop, isAttr)
		end,
		setBindErrorHook = function(fn: ((any, any) -> ())?)
			weak.bindOnError = fn
		end,
		hasNodeHooks = function(nodeObj: any): boolean
			const s = rawget(nodeObj, 1)
			return s ~= nil and s.hooks ~= nil
		end,
		propBindTag = weak.propTag,
		weakPropBindTag = weak.weakPropTag,
		attrBindTag = weak.attrTag,
		fnPropBindTag = weak.fnPropTag,
		fnAttrBindTag = weak.fnAttrTag,
		fn1PropBindTag = weak.fn1PropTag,
		fn1AttrBindTag = weak.fn1AttrTag,
		bindPropFnNew = (function()
			const probe, fnPropTag, fn1PropTag, propTag, weakPropTag =
				weak.fnProbe, weak.fnPropTag, weak.fn1PropTag, weak.propTag, weak.weakPropTag
			const canIntrospect, sSrc, sLine, mSrc, mLine = api.canIntrospect, api.sSrc, api.sLine, api.mSrc, api.mLine
			const getterFallback = api.getterFallback
			local sOwner: any, sSet: boolean, sEval: any, sIdx: number, sNew: any, sRun: number =
				nil, false, nil, 0, nil, 0
			weak.abortBindFn = function()
				if not weak.fnProbeBusy then
					return
				end
				const idx, newList, probeChildren = curIdx, curNew, probe[E_CHILDREN]
				if selfWritten == probe then
					selfWritten = nil
				end
				orderedReader, curNode, curIdx, curNew, curRun, evalNode, curOwner, ownerSet, curChildren, ownExtra =
					NO_READER, nil, sIdx, sNew, sRun, sEval, sOwner, sSet, nil, sSet
				sOwner, sEval, sNew = nil, nil, nil
				if weak.hasPrunes and idx > E_SRC1 then
					for i = E_SRC1, idx - 2, 2 do
						const s = probe[i]
						if s and s[OBSERVERS] == 0 and s.prune ~= nil then
							weak.firePrune(s)
						end
					end
				end
				if newList then
					clearRange(newList, 3, newList[2])
					freeNew = newList
				end
				for i = E_SRC1, idx - 2, 2 do
					probe[i] = nil
				end
				probe[E_FN], probe[E_NSRC], probe[E_CHILDREN] = fnPropTag, E_SRC1, false
				weak.fnProbeBusy = false
				if probeChildren then
					liveReactionChildren -= 1
					weak.pruneDefer += 1
					disposeChildList(probeChildren, nil, true)
					weak.pruneDefer -= 1
				end
				if pendingPrunes ~= nil and weak.pruneDefer == 0 then
					maybeFlushPrunes()
				end
			end
			const function resolveBindTarget(instRef: any, isDirect: boolean): any
				if isDirect then
					return instRef
				elseif type(instRef) == "table" and getmetatable(instRef) == weak.weakV then
					return instRef[1]
				end
				return instRef
			end
			const function finishSlow(
				fn: (any) -> any,
				instRef: any,
				prop: string,
				isDirect: boolean,
				nextVal: any,
				idx: number,
				newList: any,
				probeChildren: any,
				hasSkip: boolean?,
				skipVal: any?
			): (any, boolean)
				if idx == E_SRC1 and newList == nil and probeChildren == false then
					weak.fnProbeBusy = false
					if selfWritten == probe then
						selfWritten = nil
					end
					const target = resolveBindTarget(instRef, isDirect)
					if target ~= nil and not (hasSkip and nextVal == skipVal) then
						target[prop] = nextVal
					end
					return nil, false
				end
				const wasSelf = selfWritten == probe
				if wasSelf then
					selfWritten = nil
				end
				const e: any = {
					fnPropTag,
					INF,
					INF,
					E_SRC1,
					probeChildren,
					nil,
					nil,
					fn = fn,
					ref = instRef,
					prop = prop,
					val = nextVal,
				}
				for i = E_SRC1, idx - 2, 2 do
					e[i] = probe[i]
					probe[i] = nil
				end
				probe[E_CHILDREN] = false
				weak.fnProbeBusy = false
				if idx ~= E_SRC1 or newList ~= nil then
					reconcile(e, E_NSRC, E_SRC1, if newList then newList[1] else idx, newList, true)
				end
				local hookedSrc = probeChildren ~= false
				if not hookedSrc and hasHooks then
					for i = E_SRC1, e[E_NSRC] - 2, 2 do
						const s = e[i]
						if s and (s.hooks ~= nil or s[HEIGHT] ~= nil) then
							hookedSrc = true
							break
						end
					end
				end
				const target = resolveBindTarget(instRef, isDirect)
				if target ~= nil and not (hasSkip and nextVal == skipVal) then
					target[prop] = nextVal
				end
				if wasSelf and e[E_FN] then
					markOne(e)
					wakeIfPending()
				end
				if pendingPrunes ~= nil then
					maybeFlushPrunes()
				end
				return e, hookedSrc
			end
			return @native function(
				fn: (any) -> any,
				instRef: any,
				prop: string,
				isDirect: boolean,
				hasSkip: boolean?,
				skipVal: any?
			): (any, boolean)
				hasFastBinds = true
				if
					not weak.fnProbeBusy
					and curNode == nil
					and not hasContexts
					and runningEffect == noEffect
					and curChildren == nil
				then
					weak.fnProbeBusy = true
					const pOwner, pSet, pEval, pIdx, pNew, pRun = curOwner, ownerSet, evalNode, curIdx, curNew, curRun
					sOwner, sSet, sEval, sIdx, sNew, sRun = pOwner, pSet, pEval, pIdx, pNew, pRun
					curOwner, ownerSet, evalNode = nil, false, probe
					orderedReader, ownExtra, selfWritten, curNode, curIdx, curNew, curRun =
						NO_READER, false, nil, probe, E_SRC1, nil, -1
					const nextVal = fn(nil)
					const idx, newList = curIdx, curNew
					curNode, curIdx, curNew, curRun, evalNode, curOwner, ownerSet, curChildren, ownExtra =
						nil, pIdx, pNew, pRun, pEval, pOwner, pSet, nil, pSet
					sOwner, sEval, sNew = nil, nil, nil
					const probeChildren = probe[E_CHILDREN]
					if idx == E_SRC1 + 2 and newList == nil and probeChildren == false then
						const s = probe[E_SRC1]
						if not s[HEIGHT] then
							probe[E_SRC1] = nil
							weak.fnProbeBusy = false
							const isBareSig = if canIntrospect
								then (debug.info :: any)(fn, "l") == sLine and (debug.info :: any)(fn, "s") == sSrc
								else getterFallback ~= nil and getterFallback[fn] == s
							const n0 = s[OBSERVERS]
							local e: any = nil
							local hookedSrc = false
							if isBareSig then
								if n0 ~= nil then
									const n = n0 + 1
									e = {
										if isDirect then propTag else weakPropTag,
										INF,
										INF,
										E_SRC1 + 2,
										prop,
										s,
										n,
										instRef,
									}
									s[OBSERVERS], s[n + SIG_OBS0] = n, e
									if hasHooks and s.hooks ~= nil then
										hookedSrc = true
										if n == 1 then
											fireHook(s)
										end
									end
								end
							elseif n0 ~= nil then
								const n = n0 + 1
								e = { fn1PropTag, INF, INF, E_SRC1 + 2, false, s, n, fn, instRef, prop, nextVal }
								s[OBSERVERS], s[n + SIG_OBS0] = n, e
								if hasHooks and s.hooks ~= nil then
									hookedSrc = true
									if n == 1 then
										fireHook(s)
									end
								end
							else
								e = { fn1PropTag, INF, INF, E_SRC1 + 2, false, s, 0, fn, instRef, prop, nextVal }
							end
							const target = resolveBindTarget(instRef, isDirect)
							if target ~= nil and not (hasSkip and nextVal == skipVal) then
								target[prop] = nextVal
							end
							if selfWritten == probe then
								selfWritten = nil
								if e ~= nil and e[E_FN] then
									markOne(e)
									wakeIfPending()
								end
							end
							if pendingPrunes ~= nil then
								maybeFlushPrunes()
							end
							return e, hookedSrc
						else
							const isBareMemo = if canIntrospect
								then (debug.info :: any)(fn, "l") == mLine and (debug.info :: any)(fn, "s") == mSrc
								else getterFallback ~= nil and getterFallback[fn] == s
							if isBareMemo then
								probe[E_SRC1] = nil
								weak.fnProbeBusy = false
								const target = resolveBindTarget(instRef, isDirect)
								if target ~= nil and not (hasSkip and nextVal == skipVal) then
									target[prop] = nextVal
								end
								local e: any = nil
								const h = s[HEIGHT]
								if h ~= INF and h ~= SCOPE and s[FN] ~= nil then
									e = {
										if isDirect then propTag else weakPropTag,
										INF,
										INF,
										E_SRC1 + 2,
										prop,
										s,
										0,
										instRef,
									}
									const back = subscribe(s, e)
									if back < 0 then
										error(CYCLE_ERR, 0)
									end
									e[E_SRC1 + 1] = back
								end
								if pendingPrunes ~= nil then
									maybeFlushPrunes()
								end
								return e, hasHooks
							end
						end
					end
					return finishSlow(
						fn,
						instRef,
						prop,
						isDirect,
						nextVal,
						idx,
						newList,
						probeChildren,
						hasSkip,
						skipVal
					)
				end
				const rawNode, isSig = api.resolveGetter(fn)
				if rawNode ~= nil then
					const initVal = if isSig then rawNode[VALUE] else untrack(fn)
					const target = resolveBindTarget(instRef, isDirect)
					if target ~= nil and not (hasSkip and initVal == skipVal) then
						target[prop] = initVal
					end
					const e = api.bindRawPropSub(rawNode, instRef, prop, false)
					return e, hasHooks and (not isSig or rawNode.hooks ~= nil)
				end
				const ok, effInner, hookedSrc = weak.bindFnNew(fn, instRef, prop, false, isDirect)
				if not ok then
					error(effInner, 0)
				end
				return effInner, hookedSrc
			end
		end)(),
		abortBindFn = function()
			(weak.abortBindFn :: () -> ())()
		end,
		bindFnNew = @native function(
			fn: (any) -> any,
			instRef: any,
			prop: string,
			isAttr: boolean,
			isDirect: boolean?
		): (boolean, any, boolean)
			hasFastBinds = true
			const tag = if isAttr then weak.fnAttrTag else weak.fnPropTag
			const useProbe = not weak.fnProbeBusy
			const probe: any = if useProbe then weak.fnProbe else { tag, INF, INF, E_SRC1, false, nil, nil }
			if useProbe then
				weak.fnProbeBusy = true
				probe[E_FN], probe[E_NSRC], probe[E_CHILDREN], probe[E_SRC1] = tag, E_SRC1, false, nil
			end
			local ok: boolean, nextVal: any, idx: number, newList: any, wasSelf: boolean
			local pCtx: any = nil
			if curNode == nil and not hasContexts and runningEffect == noEffect and curChildren == nil then
				const pOwner, pSet, pEval, pIdx, pNew, pRun = curOwner, ownerSet, evalNode, curIdx, curNew, curRun
				curOwner, ownerSet, evalNode = nil, false, probe
				orderedReader, ownExtra, selfWritten, curNode, curIdx, curNew, curRun =
					NO_READER, false, nil, probe, E_SRC1, nil, -1
				ok, nextVal = pcall(fn, nil)
				idx, newList, wasSelf = curIdx, curNew, selfWritten == probe
				if wasSelf then
					selfWritten = nil
				end
				curNode, curIdx, curNew, curRun, evalNode, curOwner, ownerSet, curChildren, ownExtra =
					nil, pIdx, pNew, pRun, pEval, pOwner, pSet, nil, pSet
			else
				pCtx = if hasContexts then currentContext() else nil
				const pNode, pIdx, pNew, pRun, pEval = curNode, curIdx, curNew, curRun, evalNode
				const pPullSelf, pLivePull, pOwner, pSet, pCh = pullSelfNode, livePull, curOwner, ownerSet, curChildren
				const pRunning, pSelf = runningEffect, selfWritten
				curOwner, ownerSet, evalNode = nil, false, probe
				orderedReader, ownExtra, runningEffect, selfWritten, curNode, curIdx, curNew, curRun, curChildren =
					NO_READER, pCtx ~= nil, noEffect, nil, probe, E_SRC1, nil, -1, nil
				ok, nextVal = pcall(fn, nil)
				idx, newList, wasSelf = curIdx, curNew, selfWritten == probe
				runningEffect, selfWritten = pRunning, if wasSelf or selfWritten == nil then pSelf else selfWritten
				curNode, curIdx, curNew, curRun, evalNode, curOwner, ownerSet, curChildren =
					pNode, pIdx, pNew, pRun, pEval, pOwner, pSet, pCh
				pullSelfNode, livePull, ownExtra = pPullSelf, pLivePull, pSet or pCtx ~= nil
			end
			const probeChildren = probe[E_CHILDREN]
			if not ok then
				if weak.hasPrunes and idx > E_SRC1 then
					for i = E_SRC1, idx - 2, 2 do
						const s = probe[i]
						if s and s[OBSERVERS] == 0 and s.prune ~= nil then
							weak.firePrune(s)
						end
					end
				end
				if newList then
					clearRange(newList, 3, newList[2])
					freeNew = newList
				end
				for i = E_SRC1, idx - 2, 2 do
					probe[i] = nil
				end
				probe[E_FN], probe[E_CHILDREN] = if useProbe then weak.fnPropTag else nil, false
				if useProbe then
					weak.fnProbeBusy = false
				end
				if probeChildren then
					liveReactionChildren -= 1
					weak.pruneDefer += 1
					disposeChildList(probeChildren, nil, true)
					weak.pruneDefer -= 1
				end
				if pendingPrunes ~= nil and weak.pruneDefer == 0 then
					maybeFlushPrunes()
				end
				return false, nextVal, false
			end
			const target = if isDirect
				then instRef
				elseif type(instRef) == "table" and getmetatable(instRef) == weak.weakV then instRef[1]
				else instRef
			if idx == E_SRC1 and newList == nil and probeChildren == false then
				if useProbe then
					probe[E_FN], weak.fnProbeBusy = weak.fnPropTag, false
				end
				if target ~= nil then
					if isAttr then
						target:SetAttribute(prop, nextVal)
					else
						target[prop] = nextVal
					end
				end
				return true, nil, false
			end
			if idx == E_SRC1 + 2 and newList == nil and probeChildren == false then
				const s = probe[E_SRC1]
				if not s[HEIGHT] then
					probe[E_SRC1] = nil
					if useProbe then
						probe[E_FN], weak.fnProbeBusy = weak.fnPropTag, false
					end
					const n0 = s[OBSERVERS]
					const tag1 = if isAttr then weak.fn1AttrTag else weak.fn1PropTag
					local e: any
					local hookedSrc = false
					if n0 ~= nil then
						const n = n0 + 1
						e = { tag1, INF, INF, E_SRC1 + 2, false, s, n, fn, instRef, prop, nextVal }
						s[OBSERVERS], s[n + SIG_OBS0] = n, e
						if hasHooks and s.hooks ~= nil then
							hookedSrc = true
							if n == 1 then
								fireHook(s)
							end
						end
					else
						e = { tag1, INF, INF, E_SRC1 + 2, false, s, 0, fn, instRef, prop, nextVal }
					end
					if pCtx ~= nil then
						e.ctx, hasEffContext = pCtx, true
					end
					if target ~= nil then
						if isAttr then
							target:SetAttribute(prop, nextVal)
						else
							target[prop] = nextVal
						end
					end
					if wasSelf and e[E_FN] then
						markOne(e)
						wakeIfPending()
					end
					if pendingPrunes ~= nil then
						maybeFlushPrunes()
					end
					return true, e, hookedSrc
				end
			end
			const e: any =
				{ tag, INF, INF, E_SRC1, probeChildren, nil, nil, fn = fn, ref = instRef, prop = prop, val = nextVal }
			if pCtx ~= nil then
				e.ctx, hasEffContext = pCtx, true
			end
			for i = E_SRC1, idx - 2, 2 do
				e[i] = probe[i]
				probe[i] = nil
			end
			probe[E_CHILDREN] = false
			if useProbe then
				probe[E_FN], weak.fnProbeBusy = weak.fnPropTag, false
			end
			if idx ~= E_SRC1 or newList ~= nil then
				reconcile(e, E_NSRC, E_SRC1, if newList then newList[1] else idx, newList, true)
			end
			local hookedSrc = probeChildren ~= false
			if not hookedSrc and hasHooks then
				for i = E_SRC1, e[E_NSRC] - 2, 2 do
					const s = e[i]
					if s and (s.hooks ~= nil or s[HEIGHT] ~= nil) then
						hookedSrc = true
						break
					end
				end
			end
			if target ~= nil then
				if isAttr then
					target:SetAttribute(prop, nextVal)
				else
					target[prop] = nextVal
				end
			end
			if wasSelf and e[E_FN] then
				markOne(e)
				wakeIfPending()
			end
			if pendingPrunes ~= nil then
				maybeFlushPrunes()
			end
			return true, e, hookedSrc
		end,
		rawOwner = currentOwner,
		popCleanup = function(owner: any, expected: any): boolean
			if owner == nil then
				return false
			end
			if weak.recentOwnerRef ~= nil and weak.recentOwnerRef[1] == owner then
				(weak.flushRecent :: () -> ())()
			end
			const h = owner[HEIGHT]
			const c = owner[if h == nil then "owned" elseif h == INF then E_CHILDREN else CHILDREN]
			if h == nil and c ~= nil and c[1] == weak.instCleanTag then
				if c == expected then
					owner.owned = nil
					return true
				end
				return false
			end
			const fns = if c then c.fns else nil
			if fns ~= nil then
				const n = #fns
				const lo = if n > 16 then n - 15 else 1
				for i = n, lo, -1 do
					if fns[i] == expected then
						if i == n then
							fns[n] = nil
						else
							table.remove(fns, i)
						end
						return true
					end
				end
			end
			return false
		end,
		disposeRaw = function(inner: any)
			if inner == nil then
				return
			end
			const fn = inner[E_FN]
			if fn == nil then
				return
			elseif fn == weak.propTag or fn == weak.weakPropTag or fn == weak.attrTag then
				const s = inner[E_SRC1]
				inner[E_FN], inner[STAMP], inner[E_NSRC], inner[E_SRC1] = nil, INF, DISPOSED_NSRC, nil
				if inner.origTag == nil then
					inner[8] = nil
				end
				if s and s ~= TOMB then
					unsubscribe(s, inner, inner[E_SRC1 + 1])
					if pendingPrunes ~= nil then
						maybeFlushPrunes()
					end
				end
				return
			elseif fn == weak.fn1PropTag or fn == weak.fn1AttrTag then
				const s = inner[E_SRC1]
				inner[E_FN], inner[STAMP], inner[E_NSRC], inner[E_SRC1], inner[8], inner[9], inner[11] =
					nil, INF, DISPOSED_NSRC, nil, nil, nil, nil
				if s and s ~= TOMB then
					unsubscribe(s, inner, inner[E_SRC1 + 1])
					if pendingPrunes ~= nil then
						maybeFlushPrunes()
					end
				end
				return
			elseif (fn == weak.fnPropTag or fn == weak.fnAttrTag) and inner[E_CHILDREN] == false then
				const nsrc = inner[E_NSRC]
				inner[E_FN], inner[STAMP], inner[E_NSRC], inner.ref, inner.fn, inner.val =
					nil, INF, DISPOSED_NSRC, nil, nil, nil
				if nsrc == E_SRC1 + 2 then
					const s = inner[E_SRC1]
					inner[E_SRC1] = nil
					if s and s ~= TOMB then
						unsubscribe(s, inner, inner[E_SRC1 + 1])
					end
				elseif nsrc > E_SRC1 then
					for i = nsrc - 2, E_SRC1, -2 do
						const s = inner[i]
						if s and s ~= TOMB then
							unsubscribe(s, inner, inner[i + 1])
						end
						inner[i], inner[i + 1] = nil, nil
					end
				end
				maybeFlushPrunes()
				return
			end
			api.runDisposer(inner, true)
		end,
		ownerFns = function(owner: any): { any }?
			if owner == nil then
				return nil
			end
			const h = owner[HEIGHT]
			const c = owner[if h == nil then "owned" elseif h == INF then E_CHILDREN else CHILDREN]
			return if c then c.fns else nil
		end,
		isOwnedClean = function(owner: any, expected: any): boolean
			if owner == nil or expected == nil then
				return false
			end
			const h = owner[HEIGHT]
			const c = owner[if h == nil then "owned" elseif h == INF then E_CHILDREN else CHILDREN]
			if c == nil then
				return false
			elseif h == nil and c == expected then
				return true
			end
			const fns = c.fns
			if fns ~= nil then
				for i = #fns, 1, -1 do
					if fns[i] == expected then
						return true
					end
				end
			end
			return false
		end,
		disposeBindList = @native function(list: { any }, startIdx: number, fallback: (any) -> ())
			disposeFastBindEntries(list, #list, startIdx, -1, nil, fallback)
			if pendingPrunes ~= nil then
				maybeFlushPrunes()
			end
		end,
		weakV = weak.weakV,
		hooksFlag = weak,
		lastScopedInst = weak.lastScopedInst,
		setInstCleanHook = function(tag: any, fn: (any) -> (), map: any, fallback: (any) -> ())
			weak.instCleanTag, weak.instCleanFn, weak.instCleanMap, weak.disposeFallbackFn = tag, fn, map, fallback
		end,
		setRecentHook = function(ownerRef: any, flushFn: () -> ())
			weak.recentOwnerRef, weak.flushRecent = ownerRef, flushFn
		end,
		setSignalSilent = function(nodeObj: any, val: any): boolean
			const s = rawget(nodeObj, 1)
			if s ~= nil and s[OBSERVERS] == 0 then
				s[VALUE] = val
				return true
			end
			return false
		end,
		version = function(n: any): number
			const inner = rawget(n, 1)
			const h = inner[HEIGHT]
			return if h == nil then inner[SIG_CHANGED] elseif h == INF or h == SCOPE then 0 else inner[CHANGED]
		end,
		isObserved = isObserved,
		isLiveTracking = function(): boolean
			return curNode ~= nil and (livePull or curNode[HEIGHT] == INF or curNode[OBSERVERS] ~= false)
		end,
		isTrackingMemo = function(): boolean
			return curNode ~= nil and curNode[HEIGHT] ~= INF
		end,
		liveHooks = function(): number
			return weak.liveHooks
		end,
		isCleanable = isCleanable,
		register = register,
		isolate = isolate,
		suspend = suspend,
		restore = restore,
		hasPending = hasPending,
		snapshot = function(): (any, any, boolean, any, any, any)
			return curNode, curOwner, ownerSet, if hasContexts then currentContext() else nil, evalNode, curChildren
		end,
		setWake = function(fn: (() -> ())?): (() -> ())?
			if batchDepth > 0 then
				const p = api.savedWakeHook
				api.savedWakeHook = fn
				return p
			end
			const p = wakeHook
			wakeHook = fn
			return p
		end,
		kindOf = kindOf,
		SignalMT = SignalMT,
		ReadOnlySignalMT = ReadOnlySignalMT,
		Node = table.freeze(Node),
		rawDestroy = function(self: any)
			disposeOne(rawget(self, 1))
		end,
		rawSet = function(self: any, value: any, force: boolean?): any
			return (setSignal(rawget(self, 1), value, force))
		end,
		isSelfWritten = function(node: any): boolean
			return rawget(node, 1) == selfWritten
		end,
		isStale = (function()
			const function isInnerStale(inner: any, seen: { [any]: boolean }?): boolean
				const h = inner[HEIGHT]
				if h == nil or h == SCOPE or isDisposed(inner) then
					return false
				end
				const st = inner[STAMP]
				if st == 0 or st == DEFERRED or st == STALE then
					return true
				elseif h ~= INF and not isLiveNode(inner) then
					if st == epoch or st <= LIVE_MAX_IDLE then
						return false
					elseif st > 0 then
						for i = SRC1, inner[NSRC] - 2, 2 do
							const s = inner[i]
							if not s then
								return true
							end
							const stamp, height = s[STAMP], s[HEIGHT]
							if height and stamp > liveMax and stamp ~= epoch then
								const visited = seen or { [inner] = true }
								if not visited[s] then
									visited[s] = true
									if isInnerStale(s, visited) then
										return true
									end
								end
							end
							const changed = if height then s[CHANGED] else stamp
							if not changed or changed > st then
								return true
							end
						end
						return false
					end
					return false
				elseif heapMin == INF then
					return false
				end
				const isEff = h == INF
				for i = if isEff then E_SRC1 else SRC1, inner[if isEff then E_NSRC else NSRC] - 2, 2 do
					const s = inner[i]
					if s[HEIGHT] ~= nil and (s[STAMP] == 0 or (s[STAMP] > liveMax and s[STAMP] ~= epoch)) then
						return true
					end
				end
				return false
			end
			return function(node: any): boolean
				return isInnerStale(rawget(node, 1), nil)
			end
		end)(),
		isObservedOrTracking = function(nodeObj: any): boolean
			const inner = rawget(nodeObj, 1)
			return isObserved(nodeObj)
				or (
					inner ~= nil
					and (
						(
							curNode ~= nil
							and (livePull or curNode[HEIGHT] == INF or curNode[OBSERVERS] ~= false)
							and readThisRunFrom(curNode, curIdx, curNew, curRun, inner)
						) or (nestedRunning > 0 and scanOuterEffects(inner, nil, false))
					)
				)
		end,
		offDestroy = function(nodeObj: any, fn: (oldValue: any) -> ())
			const inner = rawget(nodeObj, 1)
			const destroys = inner and inner.destroys
			const i = if destroys then table.find(destroys, fn) else nil
			if i then
				const n = #destroys
				if n == 1 then
					inner.destroys = nil
					weak.dropDestroy(inner)
				else
					destroys[i], destroys[n] = destroys[n], nil
				end
			end
		end,
		onDestroyLast = function(nodeObj: any, fn: (oldValue: any) -> ())
			const inner = rawget(nodeObj, 1)
			if inner == nil then
				return
			elseif isDisposed(inner) then
				runProtected({ fn }, nil, true, "onDestroy")
			elseif inner.destroys then
				table.insert(inner.destroys, 1, fn)
			else
				inner.destroys, weak.destroyNodes[inner], weak.liveDestroys, hasDestroys, slowPost =
					{ fn }, true, weak.liveDestroys + 1, true, true
			end
		end,
		pruneWhenUnobserved = function(nodeObj: any, fn: () -> ()): () -> ()
			const inner = rawget(nodeObj, 1)
			if not inner or isDisposed(inner) then
				return noop
			elseif isObserved(nodeObj) then
				return watchUnobserved(nodeObj, fn)
			end
			local active, detach: (() -> ())? = true, nil
			const list = pendingPrunes or {}
			pendingPrunes = list
			const k = #list
			list[k + 1], list[k + 2], list[k + 3] =
				false, function()
					if active and isObserved(nodeObj) then
						detach = watchUnobserved(nodeObj, function()
							if active then
								fn()
							end
						end)
					elseif active then
						active = false
						fn()
					end
				end, false
			return function()
				if active then
					active = false
					if detach ~= nil then
						detach()
						detach = nil
					end
				end
			end
		end,
	}),
}
weak.bindFnNew = Graph._internal.bindFnNew

return table.freeze(Graph)
