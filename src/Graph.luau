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
end)
count:set(5) -- prints 10 on the next frame
```

[Open Documentation](https://flux.kohl.gg/guide/concepts/signals)
]]

const Clean = require("./Clean")
const Compat = require("./Compat")
const Context = require("./Context")

const compatTypeof, traceback, warn = Compat.typeof, Compat.traceback, Compat.warn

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
type RunningFrame = { any } -- [1]=idx, [2]=newList, [3]=run, [4]=canCheck, [5]=written, [6]=prevEpoch, [7]=effect, [8]=depth

-- Slots 1..4: VALUE, HEIGHT, STAMP, OBSERVERS.
-- signal:   VALUE false  CHANGED OBSERVERS(false|obs|n) SEEN                                 | observers from SIG_OBS1 (n >= 2)
-- computed: VALUE HEIGHT STAMP   OBSERVERS(false|obs|list) SEEN CHANGED FN NSRC              | (source, back) from SRC1
-- effect:   E_FN  INF    STAMP   E_NSRC                                                      | (source, back) from E_SRC1
-- scope:    nil   SCOPE  INF     true   SCOPE_ALIVE(true) SCOPE_OWN(false|list)
-- propTag:  tag   INF    INF     7      s     back   instRef prop   [flag]
-- fnProp:   tag   INF    INF     7      s     back   fn      instRef prop val [flag]
-- Negative CHANGED (-(ep + 1)) marks a computed dropped by an observer as a candidate for lazy deferral.
const VALUE, HEIGHT, STAMP, OBSERVERS, SEEN, CHANGED, FN, NSRC, SRC1 = 1, 2, 3, 4, 5, 6, 7, 8, 9
const SIG_CHANGED, SIG_OBS0, SIG_OBS1, OBS1 = 3, 5, 6, 3
const E_FN, E_NSRC, E_SRC1, SCOPE_ALIVE, SCOPE_OWN = 1, 4, 5, 5, 6
const INF, SCOPE, DEFERRED, STALE, ERRORED, LIVE_MAX_IDLE, LIVE_BASE = math.huge, -1, -1, -2, -3, -4, -1073741824
const RERUN_LIMIT, IDLE_IDX, DIVERGED, DISPOSED_NSRC, PROP_TAG, FN_PROP_TAG, DEFER_OBS = 100, 1, 2, 2 ^ 30, -1, -2, -2
const OWNER_TOKEN: any, SAME_VALUE: any, OUTER_ACTIVE: any, ACTIVATING: any, TOMB: any = {}, {}, {}, {}, {}
const CYCLE_ERR = "Flux detected a circular dependency between computeds"

local epoch, nFailed, sparseMin, sparseMax, liveMax = 1, 0, INF, 0, LIVE_MAX_IDLE
type WeakState = {
	wk: any,
	wkv: any,
	erroredNode: any,
	liveHooks: number,
	liveSigEquals: number,
	liveCompEquals: number,
	wakeSlow: (...any) -> (),
	liveDestroys: number,
	hookNodes: { [any]: boolean }?,
	destroyNodes: { [any]: boolean }?,
	ctxEffs: { [any]: boolean }?,
	failed: { [any]: any }?,
	-- The epoch when the last try of each of those began.
	triedAt: { [any]: number }?,
	eqSigs: { [any]: any }?,
	eqComps: { [any]: any }?,
	fnProbe: any,
	-- What was running when the shared probe was taken, `true` for nothing, or false when it is free.
	fnProbeBusy: any,
	resetProbe: () -> any,
	stopJob: (string, boolean, thread, number, number, any, any, number, number, any, number, any) -> (string, any),
	nextSource: (node: any, from: number) -> number,
	yielded: string,
	dropReads: (depth: number, err: any) -> (),
	dropFrames: (depth: number) -> any,
	versionOf: (node: any) -> number,
	-- The epoch when a list last moved its rows.
	movedAt: number,
	-- How often each list moved its rows during the outermost read or the flush, and each move's epoch with the list's
	-- `born`.
	moveCounts: { [any]: number }?,
	moveLog: { number },
	hasMoved: (since: number) -> boolean,
	isReading: () -> boolean,
	logMove: (key: any, ep: number, born: number) -> (),
	-- When each computed that was destroyed during a read went.
	goneAt: { [any]: number }?,
	changedAt: (s: any) -> number,
	-- While `isOutdated` settles what a reader read, the epoch from before the first of it moved.
	checkingFrom: number,
	hasNews: (node: any, orUnsettled: boolean?) -> boolean,
	-- For each reader, the moves that happened inside its reads. `due` lists the live ones, which `checkDue` checks once
	-- after they ran.
	moves: { [any]: { number } }?,
	due: { any },
	sawOldPosition: (r: any) -> boolean,
	checkDue: () -> (),
	noteMove: (r: any, idx: number, new: any, node: any, since: number) -> (),
	-- Failed computeds that nothing observes, kept from trying again while `guarded` retries what reads them, each with the
	-- epoch from then. `held[node]` has the lists whose moves already let `node` try again.
	held: { [any]: any },
	isOutdated: (r: any, idx: number, new: any, moves: { number }, total: number) -> boolean,
	-- The last computed, or effect on its first run, that a list marked to run again.
	outdated: any,
	-- How often each observed computed ran in this flush.
	compRuns: { [any]: number },
	callOutside: (node: any, fn: any, arg: any) -> (boolean, any),
	bindOnError: ((any, any) -> ())?,
	firePrune: (any) -> (),
	recheckWeak: () -> (),
	dropHook: (any) -> (),
	dropDestroy: (any) -> (),
	runDisposer: (any, boolean) -> (),
	runInternalDispose: (() -> ()) -> (),
	hasPrunes: boolean,
	hasHooks: boolean,
	hasContexts: boolean,
	hasInternalDispose: boolean,
	pruneDefer: number,
	relaxLate: boolean,
	instCleanTag: any,
	coalescedCleanTag: any,
	instCleanFn: ((any) -> ())?,
	instCleanMap: any,
	disposeFallbackFn: ((any) -> ())?,
	lastScopedInst: any,
	ownerTokens: { [any]: any }?,
	weakV: any,
	flatArrays: { [any]: any },
	selfRemoved: { [any]: any },
	-- Cold helper methods stored on `weak` to preserve Luau top-level local headroom (SPARE_LOCALS >= 8).
	openReads: { any },
	parents: { [any]: any }?,
	heapCap: number,
	bucketPool: { any },
	bpLen: number,
	activeBucket: { any }?,
	singleW: { any },
	waveCap: number,
	liveDefer: number,
	deferNodes: { [any]: boolean }?,
	clearDeferred: (() -> ())?,
	trackDefer: (s: any) -> (),
	untrackDefer: (s: any) -> (),
	readThisRunFrom: (r: any, idx: number, newList: any, run: number, s: any) -> boolean,
	scanOuterEffects: (node: any, targetEff: any?, mark: boolean) -> boolean,
	markOrDefer: (o: any, src: any, re: any) -> (),
	newRunner: (message: string, addTrace: boolean, goesOn: boolean) -> (fn: any, arg: any) -> (boolean?, ...any),
	callHook: (fn: () -> (), kind: string) -> (),
	runHookNow: (fn: () -> (), kind: string) -> (),
	endHooks: (...any) -> (),
	removeSource: (o: any, src: any) -> (),
	runProtected: (callbacks: { any }, oldValue: any, destroyed: boolean, kind: string) -> (),
	finishErrored: (node: any, idx: number, newList: any, err: any, isSelfPull: boolean?, since: number?) -> (),
	changedSlow: (node: any, new: any, prev: any, selfPull: boolean) -> boolean,
	runaway: (e: any, ran: string) -> (),
	watchUnobserved: (nodeObj: any, fn: () -> ()) -> () -> (),
	runSetup: (fn: any, arg: any) -> (boolean?, ...any),
}
const weak: WeakState = (function(): WeakState
	const wk = table.freeze({ __mode = "k" })
	const wv = table.freeze({ __mode = "v" })
	const wkv = table.freeze({ __mode = "kv" })
	const init: any = {
		wk = wk,
		wkv = wkv,
		liveHooks = 0,
		liveSigEquals = 0,
		liveCompEquals = 0,
		liveDestroys = 0,
		hookNodes = setmetatable({}, wk),
		destroyNodes = setmetatable({}, wk),
		fnProbe = { FN_PROP_TAG, INF, INF, E_SRC1, nil, nil },
		fnProbeBusy = false,
		yielded = "effects and computeds can't yield; move the waiting work into task.spawn, Flux.listen, or Flux.async",
		movedAt = 0,
		moveLog = {},
		checkingFrom = INF,
		due = {},
		held = {},
		compRuns = {},
		hasPrunes = false,
		hasHooks = false,
		hasContexts = false,
		hasInternalDispose = false,
		pruneDefer = 0,
		relaxLate = false,
		lastScopedInst = setmetatable({}, wv),
		weakV = wv,
		flatArrays = setmetatable({}, wk),
		selfRemoved = setmetatable({}, wkv),
		openReads = {},
		heapCap = 64,
		bucketPool = {},
		bpLen = 0,
		singleW = { false },
		waveCap = 0,
		liveDefer = 0,
	}
	return init :: WeakState
end)()
-- Ping-Pong Wave + dense adaptive skip-height sparse heap (direct 1-node or pooled bucket per height).
local waveA: { any }, waveB: { any } = table.create(16), table.create(16)
local waveH, waveLen = INF, 0
const heap: { any } = table.create(64, false)
-- Recheck queued properties and dirty stamps after a queued node moves, detaches, or settles early through a pull.
local checkHeap = false
local queue: { any }, queueHead, queueTail, flushing = table.create(16), 1, 0, false
local fanoutSig: any, fanoutStart = nil, SIG_OBS1
local wakeHook: (() -> ())? = nil
const reruns: { [any]: number } = {}
local anyReruns = false

local curNode: any, curIdx, curNew: any, curRun, runId = nil, IDLE_IDX, nil, -1, 0
-- During a height-ordered drain the previous sources of a live reader have settled before it runs.
-- Pre-sized NO_READER keeps diverged/checked orderedReader[i] loads in-bounds under --codegen.
const NO_READER: any = table.create(128, false)
local orderedReader: any = NO_READER
local curOwner: any, curChildren: any, ownerSet, evalNode: any = nil, nil, false, nil
local runningEffect: any, noEffect: any, selfWritten: any = nil, nil, nil
local openN = 0
-- A yield can leave computeds half-evaluated. Dormant ones stamped up to this epoch run again when read.
local lostEpoch = 0
-- Counts the reads a frame gave up on. Code that saved the graph's state inside one must not put it back later.
local abandoned, hookDepth = 0, 0
const activeEffects: { [any]: RunningFrame }, outerSlot: RunningFrame = {}, { 0, nil, -1, true, false, -1, nil, 1 }
local nestedRunning, effEpoch, outerEpoch, pullSelfNode: any, livePull = 0, -1, -1, nil, false
local pendingPrunes: { any }?, settleFn: (() -> ())? = nil, nil
local compSigs: { [any]: boolean }? = nil
local hasHooks, hasDestroys, anyCleanups, hasSigEquals, slowCommit, ownExtra, hasEffContext =
	false, false, false, false, false, false, false
local hasContexts, hasFastBinds, slowPost, hasZeroWrapper, slowDrain = false, false, false, false, false
local hasCompOwned, hasEffOwned, hasDeferMarked, slowStab, stabFlags, fastPull = false, false, false, false, false, true
local ownedNodes: any = nil
const currentContext, addTrace = Context._internal.current, Context._internal.addTrace
const safeErrorCtx = Context.context(nil :: ((unknown) -> boolean)?)

-- vararg prevents Luau -O2 from inlining cold flag sync across ~50 call sites
const function syncSlow(...: any)
	slowDrain = hasFastBinds or hasEffContext or hasEffOwned or checkHeap
	slowStab = slowCommit or hasCompOwned
	stabFlags = checkHeap or slowStab
	fastPull = not slowStab and not hasContexts
end
const function minQueuedH(): number
	const qh = if waveH < sparseMin then waveH else sparseMin
	if liveMax ~= LIVE_MAX_IDLE then
		const lh = liveMax - LIVE_BASE
		return if lh < qh then lh else qh
	end
	return qh
end
const function hasPending(): boolean
	return waveH ~= INF
		or sparseMin ~= INF
		or queueHead <= queueTail
		or fanoutSig ~= nil
		or pendingPrunes ~= nil
		or settleFn ~= nil
end
weak.wakeSlow = function(...: any)
	if not flushing and hasPending() then
		(wakeHook :: () -> ())()
	end
end
const function wakeIfPending()
	if wakeHook ~= nil then
		weak.wakeSlow()
	end
end
weak.trackDefer = function(_n: any)
	weak.liveDefer += 1
	hasDeferMarked = true
end
weak.untrackDefer = function(_n: any)
	const rem = if weak.liveDefer > 1 then weak.liveDefer - 1 else 0
	weak.liveDefer, hasDeferMarked = rem, rem > 0
end
const function setCtx(frame: any, ...: any)
	if hasContexts or frame ~= nil then
		Context._internal.setCurrent(frame)
	end
end
const function isNodeObserved(n: any, ...: any): boolean
	const h = n[HEIGHT]
	if not h then
		const obs = n[OBSERVERS]
		return obs ~= false and obs ~= nil
	end
	return h ~= INF and h ~= SCOPE and n[OBSERVERS] ~= nil and n[OBSERVERS] ~= false
end
const function isObserved(node: any): boolean
	return isNodeObserved(rawget(node, 1))
end
const function currentOwner(): any
	return if ownerSet then curOwner else (curNode or curOwner)
end
const function isDisposed(o: any, ...: any): boolean
	const h = o[HEIGHT]
	if not h then
		return o[OBSERVERS] == nil
	elseif h == SCOPE then
		return not o[SCOPE_ALIVE]
	elseif h == INF then
		return o[E_FN] == nil
	end
	return o[FN] == nil
end
-- A raw comparison guards the NaN case without calling a table's __eq twice.
-- A vector with NaN components can also fail the raw comparison.
const function bothNaN(a: any, b: any): boolean
	return type(a) == "number" and a ~= a and type(b) == "number" and b ~= b
end
const function sameVal(a: any, b: any): boolean
	return a == b or bothNaN(a, b)
end
const function isLiveNode(n: any): boolean
	return n[OBSERVERS] ~= false and n[OBSERVERS] ~= nil
end
const function pushSparseCollision(n: any, h: number, slot: any, ...: any)
	if slot == nil then
		local newCap = weak.heapCap
		while newCap < h do
			newCap *= 2
		end
		for k = weak.heapCap + 1, newCap do
			heap[k] = false
		end
		weak.heapCap = newCap
		heap[h] = n
	elseif slot[HEIGHT] then
		const bpLen = weak.bpLen
		if bpLen > 0 then
			const pb = weak.bucketPool[bpLen]
			weak.bucketPool[bpLen] = nil
			weak.bpLen = bpLen - 1
			pb[1], pb[2], pb[3], pb[4] = 4, false, slot, n
			heap[h] = pb
		else
			heap[h] = { 4 :: any, false, slot, n }
		end
	else
		const len = slot[1] + 1
		slot[1], slot[len] = len, n
	end
end
const function pushSparse(n: any, h: number)
	const slot = heap[h]
	if slot == false then
		heap[h] = n
	else
		pushSparseCollision(n, h, slot)
	end
	if h < sparseMin then
		sparseMin = h
		const l = h + LIVE_BASE
		if l < liveMax then
			liveMax = l
		end
	end
	if h > sparseMax then
		sparseMax = h
	end
end
const function materializeFanout()
	const sig, start = fanoutSig, fanoutStart
	if not sig then
		return
	end
	fanoutSig, fanoutStart, orderedReader = nil, SIG_OBS1, NO_READER
	const obs = sig[OBSERVERS]
	if type(obs) ~= "number" then
		return
	end
	const q = queue
	local qt = queueTail
	for i = start, obs + SIG_OBS0 do
		const o = sig[i]
		if o[STAMP] ~= 0 then
			o[STAMP] = 0
			const h = o[HEIGHT]
			if h == INF then
				qt += 1
				q[qt] = o
			else
				pushSparse(o, h)
			end
		end
	end
	queueTail = qt
end
const function salvageWave(arr: { any })
	for k, w in arr do
		arr[k] = nil
		if w ~= nil and w[STAMP] == 0 then
			pushSparse(w, w[HEIGHT])
		end
	end
end
const function salvageWaveToHeap()
	if weak.clearDeferred ~= nil then
		weak.clearDeferred()
	end
	salvageWave(waveA)
	salvageWave(waveB)
	const sw = weak.singleW[1]
	if sw then
		weak.singleW[1] = false
		if sw[STAMP] == 0 then
			pushSparse(sw, sw[HEIGHT])
		end
	end
	const ab = weak.activeBucket
	if ab ~= nil then
		weak.activeBucket = nil
		for k = 3, ab[1] do
			const w = ab[k]
			ab[k] = nil
			if w ~= nil and w[STAMP] == 0 then
				pushSparse(w, w[HEIGHT])
			end
		end
	end
	waveH, waveLen = INF, 0
	if sparseMin == INF then
		sparseMax, liveMax = 0, LIVE_MAX_IDLE
	else
		liveMax = sparseMin + LIVE_BASE
	end
	checkHeap = true
	syncSlow()
end
weak.dropHook = function(node: any)
	const hn = weak.hookNodes
	if hn and hn[node] then
		hn[node] = nil
		const n = math.max(0, weak.liveHooks - 1)
		weak.liveHooks = n
		if n == 0 then
			hasHooks = false
			weak.hasHooks = false
		end
	end
end
weak.dropDestroy = function(node: any)
	const dn = weak.destroyNodes
	if dn and dn[node] then
		dn[node] = nil
		const n = math.max(0, weak.liveDestroys - 1)
		weak.liveDestroys = n
		if n == 0 then
			hasDestroys = false
		end
	end
end
const function markCompSig(s: any, ...: any)
	const cs: { [any]: boolean } = compSigs or setmetatable({}, weak.wk) :: any
	compSigs, cs[s] = cs, true
end
weak.recheckWeak = function()
	if hasHooks and (weak.hookNodes == nil or next(weak.hookNodes) == nil) then
		weak.liveHooks, hasHooks, weak.hasHooks = 0, false, false
	end
	if hasDestroys and (weak.destroyNodes == nil or next(weak.destroyNodes) == nil) then
		weak.liveDestroys, hasDestroys = 0, false
	end
	if hasEffContext and (weak.ctxEffs == nil or next(weak.ctxEffs) == nil) then
		hasEffContext = false
		syncSlow()
	end
end
-- Queues `fn(arg)` for the end of the current work. A signal as `target` holds it until nothing observes that signal.
const function pushPrune(target: any, fn: any, arg: any, ...: any)
	const list = pendingPrunes or {}
	pendingPrunes = list
	const k = #list
	list[k + 1], list[k + 2], list[k + 3] = target, fn, if arg ~= nil then arg else false
end
const function clearRange(t: any, from: number, to: number)
	for c = from, to do
		t[c] = nil
	end
end
-- Stops a read that returned after a frame gave up on it, so that it can't put old state back over the current one.
const function checkKept(mark: number, ...: any)
	if abandoned ~= mark then
		error(weak.yielded, 0)
	end
end
-- The child list to go on filling once a callback returns, unless the callback disposed its owner.
const function sameList(owner: any, list: any, ...: any): any
	if list == nil or owner == nil then
		return nil
	end
	const h = owner[HEIGHT]
	if h == SCOPE then
		return if owner[SCOPE_OWN] == list then list else nil
	elseif not h then
		return if owner.owned == list then list else nil
	end
	return if ownedNodes ~= nil and ownedNodes[owner] == list then list else nil
end

const function maybeFlushPrunes()
	if pendingPrunes ~= nil and weak.pruneDefer == 0 and curNode == nil and nestedRunning == 0 and not flushing then
		while pendingPrunes ~= nil do
			const list = pendingPrunes
			pendingPrunes = nil
			const pOwner, pSet, pCh = curOwner, ownerSet, curChildren
			curOwner, ownerSet, curChildren = nil, false, nil
			for i = 1, #list, 3 do
				const target, fn: any, arg: any = list[i], list[i + 1], list[i + 2]
				if target == true then
					fn(arg)
				elseif not target[HEIGHT] then
					const obs = target[OBSERVERS]
					if obs ~= nil then
						if obs ~= false then
							target.prune, target.pruneArg = fn, arg
							weak.hasPrunes = true
						else
							fn(arg)
						end
					end
				elseif not isDisposed(target) then
					if isNodeObserved(target) then
						target.prune, target.pruneArg = fn, arg
						weak.hasPrunes = true
					else
						fn(arg)
					end
				end
			end
			curOwner, ownerSet, curChildren = pOwner, pSet, sameList(pOwner, pCh)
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
		curOwner, ownerSet, curChildren = pOwner, pSet, sameList(pOwner, pCh)
	else
		pushPrune(s, p, arg)
	end
end
Context._internal.onChange(function(active)
	hasContexts, curChildren, weak.hasContexts = active, nil, active
	syncSlow()
end)

const function insert(node: any, ...: any)
	orderedReader = NO_READER
	if not checkHeap then
		checkHeap = true
		syncSlow()
	end
	pushSparse(node, node[HEIGHT])
end
weak.readThisRunFrom = function(r: any, idx: number, newList: any, run: number, s: any): boolean
	if run > 0 then
		const seen = s[SEEN]
		if seen == run then
			return true
		elseif idx == DIVERGED and seen ~= DEFER_OBS and (seen == nil or seen < run) then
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
const function markOne(o: any, ...: any)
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
weak.scanOuterEffects = function(node: any, targetEff: any?, mark: boolean): boolean
	const oe = outerSlot[7]
	if targetEff ~= nil then
		const f = if oe == targetEff then outerSlot else activeEffects[targetEff]
		if f ~= nil and (not f[4] or weak.readThisRunFrom(targetEff, f[1], f[2], f[3], node)) then
			f[5] = true
		end
		return false
	end
	if oe ~= nil then
		if
			(not mark or not outerSlot[5])
			and outerSlot[4]
			and weak.readThisRunFrom(oe, outerSlot[1], outerSlot[2], outerSlot[3], node)
		then
			if not mark then
				return true
			end
			outerSlot[5] = true
		end
		return false
	end
	for e, f in activeEffects do
		if (not mark or not f[5]) and f[4] and weak.readThisRunFrom(e, f[1], f[2], f[3], node) then
			if not mark then
				return true
			end
			f[5] = true
		end
	end
	return false
end
weak.markOrDefer = function(o: any, src: any, re: any)
	if o == re then
		if curNode ~= nil or weak.readThisRunFrom(o, curIdx, curNew, curRun, src) then
			selfWritten = o
		end
	elseif nestedRunning > 0 and (outerSlot[7] == o or activeEffects[o] ~= nil) then
		weak.scanOuterEffects(src, o, true)
	else
		markOne(o)
	end
end
const function markObservers(sig: any, obs: any)
	const r, re = curNode, runningEffect
	if type(obs) ~= "number" then
		if obs ~= r then
			if re == nil then
				markOne(obs)
			else
				weak.markOrDefer(obs, sig, re)
			end
		end
		return
	end
	for i = SIG_OBS1, obs + SIG_OBS0 do
		const o = sig[i]
		if o ~= r then
			if re == nil then
				markOne(o)
			else
				weak.markOrDefer(o, sig, re)
			end
		end
	end
end
const function markSelf(node: any)
	const r = curNode
	if r and weak.readThisRunFrom(r, curIdx, curNew, curRun, node) then
		if r[HEIGHT] == INF then
			selfWritten = r
		elseif r[OBSERVERS] ~= false then
			markOne(r)
		else
			r[STAMP] = 0
		end
	elseif r == nil then
		if
			runningEffect ~= nil
			and (nestedRunning == 0 or runningEffect ~= noEffect)
			and (selfWritten == nil or selfWritten ~= runningEffect)
			and (evalNode == nil or evalNode == runningEffect)
			and weak.readThisRunFrom(runningEffect, curIdx, curNew, curRun, node)
		then
			selfWritten = runningEffect
		elseif
			evalNode ~= nil
			and evalNode ~= runningEffect
			and evalNode[HEIGHT] ~= INF
			and evalNode[HEIGHT] ~= SCOPE
			and weak.readThisRunFrom(evalNode, curIdx, curNew, curRun, node)
		then
			if evalNode[OBSERVERS] ~= false then
				if not node[HEIGHT] then
					markOne(evalNode)
				end
			else
				evalNode[STAMP] = 0
			end
		end
	end
	if nestedRunning > 0 and epoch ~= outerEpoch then
		weak.scanOuterEffects(node, nil, true)
	end
end
const function pushOuterEffect(
	eff: any,
	idx: number,
	new: any,
	run: number,
	canChk: boolean,
	nextEp: number,
	setRun: boolean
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
		frame = { idx, new, run, canChk, false, outerEpoch, nil, nestedRunning + 1 }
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
		if frame[7] ~= nil then
			frame[7] = nil
		else
			activeEffects[eff] = nil
		end
		frame[2], frame[4], frame[5] = nil, true, false
	else
		activeEffects[eff] = nil
	end
	if nestedRunning == 0 then
		noEffect = nil
	end
	return wasWritten
end

-- A yield skips `popOuterEffect`, so drop every frame past `depth`. Returns the effect that pushed the first of them.
weak.dropFrames = function(depth: number): any
	local eff, prev = outerSlot[7], outerSlot[6]
	for e, f in activeEffects do
		if f[8] > depth then
			activeEffects[e] = nil
			if f[8] == depth + 1 then
				eff, prev = e, f[6]
			end
		end
	end
	if depth == 0 then
		outerSlot[2], outerSlot[4], outerSlot[5], outerSlot[7], noEffect = nil, true, false, nil, nil
	end
	nestedRunning, outerEpoch = depth, prev
	syncSlow()
	return eff
end

-- Returns a function that runs `fn(arg)` on its own thread, so a yield becomes an error naming the line that yielded
-- instead of leaving the graph suspended halfway through. Creating a thread costs more than most jobs, so the last one to
-- finish waits for the next call. Returns nil, the error, and what `resetProbe` returns for a yield, and false for an
-- error. With `goesOn`, whatever called this may handle the error and keep running, so its reads are kept.
weak.newRunner = function(
	message: string,
	addTrace: boolean,
	goesOn: boolean
): (fn: any, arg: any) -> (boolean?, ...any)
	const DONE = {}
	local idleThread: thread?, nextFn: any, nextArg: any = nil, nil, nil
	const function work()
		while true do
			if nextArg == nil then
				coroutine.yield(DONE, nextFn())
			else
				coroutine.yield(DONE, nextFn(nextArg))
			end
		end
	end
	const function finish(
		thread: thread,
		pPrune: number,
		pHook: number,
		pProbe: any,
		pEval: any,
		pOpen: number,
		pNested: number,
		pNode: any,
		pIdx: number,
		pNew: any,
		ok: boolean,
		result: any,
		...: any
	): (boolean?, ...any)
		-- A waiting thread must not hold on to the last job.
		nextFn, nextArg = nil, nil
		if hasContexts then
			Context._internal.setCurrent(nil, thread)
		end
		if ok and result == DONE then
			idleThread = thread
			return true, ...
		elseif ok then
			return nil,
				weak.stopJob(message, goesOn, thread, pPrune, pHook, pProbe, pEval, pOpen, pNested, pNode, pIdx, pNew)
		end
		return false,
			if addTrace and type(result) == "string"
				then Context._internal.traced(result, debug.traceback(thread, result))
				else result
	end
	return function(fn: any, arg: any): (boolean?, ...any)
		if type(fn) ~= "function" then
			return false, `Flux scope setup expects a function, got {compatTypeof(fn)}`
		end
		const thread = idleThread or coroutine.create(work)
		idleThread, nextFn, nextArg = nil, fn, arg
		if hasContexts then
			Context._internal.setCurrent(currentContext(), thread)
		end
		return finish(
			thread,
			weak.pruneDefer,
			hookDepth,
			weak.fnProbeBusy,
			evalNode,
			openN,
			nestedRunning,
			curNode,
			curIdx,
			curNew,
			coroutine.resume(thread)
		)
	end
end
-- Closes a runner's thread after a yield and puts back the state it was given. Returns the error and what `resetProbe` returns.
weak.stopJob = function(
	message: string,
	goesOn: boolean,
	thread: thread,
	pPrune: number,
	pHook: number,
	pProbe: any,
	pEval: any,
	pOpen: number,
	pNested: number,
	pNode: any,
	pIdx: number,
	pNew: any
): (string, any)
	const err = debug.traceback(thread, message)
	coroutine.close(thread)
	if goesOn then
		if evalNode ~= pEval then
			weak.dropReads(pOpen, nil)
			evalNode = pEval
			if nestedRunning > pNested then
				-- An effect called this, and its first read in here saved which one.
				runningEffect = weak.dropFrames(pNested)
			end
		end
		if pNode ~= nil then
			-- Forget what it read in here, and count reading it again as new.
			const from = math.max(pIdx, pNode[if pNode[HEIGHT] == INF then E_NSRC else NSRC])
			clearRange(pNode, from, weak.nextSource(pNode, from))
		end
		curIdx, curNew, curRun = pIdx, pNew, -1
	end
	weak.pruneDefer, hookDepth = pPrune, pHook
	return err, if pProbe then nil else weak.resetProbe()
end

-- Heights & hooks -----------------------------------------------------------------------------------------------------

const function bumpH(n: any, h: number, ...: any)
	orderedReader = NO_READER
	if n[STAMP] == 0 then
		checkHeap = true
		syncSlow()
	end
	n[HEIGHT] = h
	if n[STAMP] <= LIVE_MAX_IDLE then
		n[STAMP] = h + LIVE_BASE
	end
end
weak.callHook = function(fn: () -> (), kind: string)
	const ok, err = (xpcall :: (...any) -> (boolean, any))(fn, traceback)
	if not ok then
		warn(`[Flux] {kind} error:\n{err}`)
	end
end
const raiseVisit: (root: any, rootH: number?, target: any?) -> boolean, relaxHeight: (root: any) -> () = (function(): ((
	root: any,
	rootH: number?,
	target: any?
) -> boolean, (root: any) -> ())
	const poolNode: { any }, poolH: { number } = {}, {}
	local busy = false
	const function minNodeHeight(n: any, cap: number): number
		local maxH = 0
		for i = SRC1, n[NSRC] - 2, 2 do
			const s = n[i]
			if s then
				const sh = s[HEIGHT]
				if sh and sh > maxH then
					if sh >= cap then
						return sh + 1
					end
					maxH = sh
				end
			end
		end
		return maxH + 1
	end
	const function relaxHeight(root: any)
		const curH = root[HEIGHT]
		const targetH = minNodeHeight(root, curH - 1)
		if targetH >= curH then
			return
		elseif root[STAMP] == 0 then
			checkHeap, weak.relaxLate = true, true
			syncSlow()
			return
		end
		bumpH(root, targetH)
		const rootObs = root[OBSERVERS]
		if not rootObs or rootObs == ACTIVATING then
			return
		end
		const stNode: { any }, wasBusy = if busy then {} else poolNode, busy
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
					const mh = minNodeHeight(o, oh - 1)
					if mh < oh and o[STAMP] == 0 then
						checkHeap, weak.relaxLate = true, true
						syncSlow()
					elseif mh < oh then
						bumpH(o, mh)
						sp += 1
						stNode[sp] = o
					end
				end
			end
		end
		busy = wasBusy
	end
	const function raiseVisit(root: any, rootH: number?, target: any?): boolean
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
	return raiseVisit, relaxHeight
end)()

const fireHook: (n: any, ...any) -> () = (function(): (n: any, ...any) -> ()
	const hookQueue: { any } = {}
	local hookHead, hookTail = 1, 0
	const function withHookCtx(fn: (() -> ())?, kind: string?)
		const mark, pNode, pEval, pRun, pOwner, pSet, pCtx, pExtra, pCh =
			abandoned, curNode, evalNode, runningEffect, curOwner, ownerSet, currentContext(), ownExtra, curChildren
		-- `runningEffect` stays, so a hook that writes what the running effect has read makes it run again.
		orderedReader, curNode, evalNode, curOwner, ownerSet, ownExtra, curChildren =
			NO_READER, nil, nil, nil, false, false, nil
		setCtx(nil)
		if fn then
			weak.callHook(fn, kind :: string)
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
							weak.callHook(f, if now then "onObserved" else "onUnobserved")
						end
					end
				end
			end
			hookHead, hookTail = 1, 0
		end
		setCtx(pCtx)
		if abandoned == mark then
			curNode, evalNode, runningEffect, curOwner, ownerSet, ownExtra, curChildren =
				pNode, pEval, pRun, pOwner, pSet, pExtra, sameList(pOwner, pCh)
		end
	end
	weak.runHookNow = withHookCtx :: any
	weak.endHooks = function()
		if hookDepth > 1 then
			hookDepth -= 1
			return
		elseif hookTail >= hookHead then
			withHookCtx(nil, nil)
		end
		hookDepth = 0
	end
	const function fireHook(n: any)
		const h = n.hooks
		if not h or (not h[1] and not h[2]) then
			return
		elseif not h[4] then
			h[4], hookTail = true, hookTail + 1
			hookQueue[hookTail] = n
		end
		if hookDepth == 0 then
			hookDepth = 1
			weak.endHooks()
		end
	end
	return fireHook
end)()

-- Two readers usually list their sources in the same order, so a run of removals finds each edge next to the last one.
const fixBack: (moved: any, s: any, oldJ: number, j: number) -> () = (function(): (
	moved: any,
	s: any,
	oldJ: number,
	j: number
) -> ()
	local lastEdge = 0
	const function fixBack(moved: any, s: any, oldJ: number, j: number)
		const isEff = moved[HEIGHT] == INF
		const first = if isEff then E_SRC1 else SRC1
		for near = lastEdge - 2, lastEdge + 2, 2 do
			if near >= first and moved[near + 1] == oldJ and moved[near] == s then
				moved[near + 1], lastEdge = j, near
				return
			end
		end
		for i = first, moved[if isEff then E_NSRC else NSRC] - 2, 2 do
			if moved[i] == s and moved[i + 1] == oldJ then
				moved[i + 1], lastEdge = j, i
				return
			end
		end
	end
	return fixBack
end)()

local freeNew: { any }? = {}
local goLive: (any, any) -> boolean
local goDead: (any) -> ()

-- Subscription & live/dead --------------------------------------------------------------------------------------------

const function subscribe(s: any, o: any): number
	local sh = s[HEIGHT]
	if not sh then
		if fanoutSig == s then
			materializeFanout()
		end
		const obs = s[OBSERVERS]
		if obs == false then
			s[OBSERVERS] = o
			if hasHooks and s.hooks ~= nil then
				fireHook(s)
			end
			return 1
		elseif obs == nil then
			return 0
		elseif type(obs) ~= "number" then
			s[OBSERVERS], s[SIG_OBS1], s[SIG_OBS1 + 1] = 2, obs, o
			if o[HEIGHT] ~= INF or obs[HEIGHT] ~= INF then
				markCompSig(s)
			end
			return 2
		end
		const n = obs + 1
		s[OBSERVERS], s[n + SIG_OBS0] = n, o
		if o[HEIGHT] ~= INF and s[SIG_OBS1][HEIGHT] == INF then
			markCompSig(s)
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

const function unsubscribe(s: any, o: any, j: number)
	if not s[HEIGHT] then
		if fanoutSig == s then
			materializeFanout()
		end
		const obs = s[OBSERVERS]
		if obs == nil or obs == false then
			return
		elseif type(obs) ~= "number" then
			if obs == o then
				s[OBSERVERS] = false
				if hasHooks and s.hooks ~= nil then
					fireHook(s)
				end
				if weak.hasPrunes and s.prune ~= nil then
					weak.firePrune(s)
				end
			end
			return
		elseif obs == 2 then
			if j == 2 then
				s[OBSERVERS], s[SIG_OBS1], s[SIG_OBS1 + 1] = s[SIG_OBS1], nil, nil
			else
				const moved = s[SIG_OBS1 + 1]
				s[OBSERVERS], s[SIG_OBS1], s[SIG_OBS1 + 1] = moved, nil, nil
				fixBack(moved, s, 2, 1)
			end
			return
		end
		const last = obs + SIG_OBS0
		if j ~= obs then
			const moved = s[last]
			s[j + SIG_OBS0] = moved
			fixBack(moved, s, obs, j)
		end
		s[last], s[OBSERVERS] = nil, obs - 1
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

const function unsubSignalFast(s: any, obs: any, back: number, checkPrunes: boolean)
	if not s[HEIGHT] then
		if fanoutSig == s then
			materializeFanout()
		end
		const cur = s[OBSERVERS]
		if cur == obs and (not hasHooks or s.hooks == nil) then
			s[OBSERVERS] = false
			if checkPrunes and s.prune ~= nil then
				weak.firePrune(s)
			end
		elseif cur == back then
			if cur == 2 then
				s[OBSERVERS], s[SIG_OBS1], s[SIG_OBS1 + 1] = s[SIG_OBS1], nil, nil
			else
				s[back + SIG_OBS0], s[OBSERVERS] = nil, back - 1
			end
		else
			unsubscribe(s, obs, back)
		end
	else
		unsubscribe(s, obs, back)
	end
end
const function resolveTarget(ref: any): any
	return if type(ref) == "table" and getmetatable(ref) == weak.weakV then ref[1] else ref
end
const function writeTarget(target: any, prop: string, val: any, isAttr: boolean?)
	if isAttr then
		target:SetAttribute(prop, val)
	else
		target[prop] = val
	end
end
const function finishGoDead(node: any, hooked: boolean, ...: any)
	const st = node[STAMP]
	const running = curNode or evalNode
	if (st <= liveMax or (st > 0 and liveMax == LIVE_MAX_IDLE)) and (running == nil or running[HEIGHT] == INF) then
		node[STAMP] = epoch
	elseif st <= LIVE_MAX_IDLE then
		-- A source can still change in this epoch: one is queued, or a computed is running.
		epoch += 1
		node[STAMP] = epoch - 1
	elseif st == DEFERRED then
		node[STAMP] = 0
	elseif st == ERRORED then
		node[STAMP] = STALE
	end
	if st == 0 then
		checkHeap = true
		syncSlow()
	end
	node[HEIGHT] = 1
	if hooked then
		if node.hooks ~= nil then
			fireHook(node)
		end
		weak.endHooks()
	end
end

do
	const poolNode: { any }, poolI: { number } = {}, {}
	local poolBusy = false
	const function finishGoLive(node: any, last: number, hooked: boolean, ...: any)
		const st = node[STAMP]
		if st == epoch then
			node[STAMP] = node[HEIGHT] + LIVE_BASE
		elseif st ~= ERRORED then
			-- A dormant failure keeps the epoch it failed at in CHANGED. The read that observes it has just tried it again, so
			-- a destroyed source, which has no version, is nothing new to it.
			const rawCh = node[CHANGED]
			const since = if st == STALE then (if rawCh < 0 then -rawCh - 1 else rawCh) else st
			local dirty = st == 0 or st == DEFERRED
			if not dirty then
				for i = SRC1, last, 2 do
					const s = node[i]
					const sh = s[HEIGHT]
					local c = if sh then s[CHANGED] else s[SIG_CHANGED]
					if sh and c < 0 then
						c = -c - 1
					end
					if (c or (if st == STALE then 0 else INF)) > since then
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
			weak.endHooks()
		end
	end
	-- vararg keeps cold unwind out of hot goLive
	const function unwindGoLive(
		rootObs: any,
		cur: any,
		failI: number,
		curHooked: boolean,
		stNode: { any },
		stI: { number },
		stHooked: { boolean }?,
		wasBusy: boolean,
		sp: number,
		repairRoot: boolean,
		...: any
	): boolean
		const function rollbackNode(n: any, lastI: number, wasHooked: boolean?)
			for j = lastI - 2, SRC1, -2 do
				unsubscribe(n[j], n, n[j + 1])
				n[j + 1] = 0
			end
			n[OBSERVERS] = false
			if wasHooked then
				weak.endHooks()
			end
		end
		rollbackNode(cur, failI, curHooked)
		for k = sp, 1, -1 do
			rollbackNode(stNode[k], stI[k], stHooked ~= nil and stHooked[k])
			stNode[k] = nil
		end
		orderedReader = NO_READER
		if waveH ~= INF or sparseMin ~= INF or flushing then
			checkHeap = true
			syncSlow()
		end
		if sp > 0 then
			poolBusy = wasBusy
		end
		if repairRoot and rootObs[HEIGHT] ~= INF and rootObs[OBSERVERS] then
			raiseVisit(rootObs)
		end
		return false
	end
	function goLive(rootNode: any, rootObs: any): boolean
		if not hasHooks and rootNode[NSRC] == SRC1 + 2 then
			const s = rootNode[SRC1]
			if not s[HEIGHT] then
				rootNode[SRC1 + 1] = subscribe(s, rootNode)
				rootNode[OBSERVERS], rootNode[HEIGHT] = rootObs, 1
				if rootNode[STAMP] == epoch then
					rootNode[STAMP] = 1 + LIVE_BASE
				else
					finishGoLive(rootNode, SRC1, false)
				end
				return true
			end
		end
		local node, i, hooked, sp = rootNode, SRC1, hasHooks, 0
		local wasBusy, stNode, stI = false, poolNode, poolI
		local stHooked: { boolean }? = if hooked then {} else nil
		if hooked then
			hookDepth += 1
		end
		node[OBSERVERS] = if hooked then rootObs else ACTIVATING
		while true do
			const last = node[NSRC] - 2
			local pushed = false
			while i <= last do
				const s = node[i]
				const sh = s[HEIGHT]
				if not sh then
					if fanoutSig == s then
						materializeFanout()
					end
					const obs = s[OBSERVERS]
					if obs == false then
						s[OBSERVERS], node[i + 1] = node, 1
						if hooked and s.hooks ~= nil then
							fireHook(s)
						end
					elseif obs == nil then
						node[i + 1] = 0
					elseif type(obs) ~= "number" then
						s[OBSERVERS], s[SIG_OBS1], s[SIG_OBS1 + 1], node[i + 1] = 2, obs, node, 2
						markCompSig(s)
					else
						const n = obs + 1
						s[OBSERVERS], s[n + SIG_OBS0], node[i + 1] = n, node, n
						if s[SIG_OBS1][HEIGHT] == INF then
							markCompSig(s)
						end
					end
					i += 2
				else
					const list = s[OBSERVERS]
					if list == false then
						if sp == 0 then
							wasBusy = poolBusy
							if wasBusy then
								stNode, stI = {}, {}
							end
							poolBusy = true
						end
						sp += 1
						stNode[sp], stI[sp] = node, i
						if hooked or hasHooks then
							if stHooked == nil then
								stHooked = {}
							end
							(stHooked :: { boolean })[sp] = hooked
							hooked = hasHooks
							if hooked then
								hookDepth += 1
							end
						end
						s[OBSERVERS] = if hooked then node else ACTIVATING
						node, i, pushed = s, SRC1, true
						break
					elseif not hooked and list and list ~= ACTIVATING and s ~= node then
						-- Inline append to an already-live computed (hot in meshes like cellx).
						local b: number
						if list[HEIGHT] then
							s[OBSERVERS], b = { 4, false, list, node, nil }, 4
						else
							b = list[1] + 1
							list[1], list[b] = b, node
						end
						if sh >= node[HEIGHT] then
							node[HEIGHT] = sh + 1
						end
						node[i + 1], i = b, i + 2
					else
						const res = subscribe(s, node)
						if res < 0 then
							return unwindGoLive(rootObs, node, i, hooked, stNode, stI, stHooked, wasBusy, sp, false)
						end
						node[i + 1], i = res, i + 2
					end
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
					return true
				end
				const p, pi, sh = stNode[sp], stI[sp], node[HEIGHT]
				const pHooked = if stHooked ~= nil then stHooked[sp] == true else false
				stNode[sp], sp = nil, sp - 1
				if sp == 0 then
					poolBusy = wasBusy
				end
				p[pi + 1] = OBS1
				if sh >= p[HEIGHT] then
					if p[OBSERVERS] == ACTIVATING then
						p[HEIGHT] = sh + 1
					elseif not raiseVisit(p, sh + 1, node) then
						return unwindGoLive(rootObs, p, pi + 2, pHooked, stNode, stI, stHooked, wasBusy, sp, true)
					end
				end
				node, i, hooked = p, pi + 2, pHooked
			end
		end
	end
	function goDead(root: any)
		orderedReader = NO_READER
		if not hasHooks and root[NSRC] == SRC1 + 2 then
			const s = root[SRC1]
			if not s[HEIGHT] then
				unsubSignalFast(s, root, root[SRC1 + 1], weak.hasPrunes)
				finishGoDead(root, false)
				return
			end
		end
		if root[STAMP] == 0 then
			checkHeap = true
			syncSlow()
		end
		local node, i, hooked, sp = root, root[NSRC] - 2, hasHooks, 0
		local wasBusy, stNode, stI = false, poolNode, poolI
		local stHooked: { boolean }? = if hooked then {} else nil
		if hooked then
			hookDepth += 1
		end
		while true do
			local pushed = false
			while i >= SRC1 do
				const s, j = node[i], node[i + 1]
				if not s[HEIGHT] then
					if fanoutSig == s then
						materializeFanout()
					end
					const obs = s[OBSERVERS]
					if obs == node and not hooked then
						s[OBSERVERS], i = false, i - 2
						if weak.hasPrunes and s.prune ~= nil then
							weak.firePrune(s)
						end
					elseif obs == j and not hooked then
						if j == 2 then
							s[OBSERVERS], s[SIG_OBS1], s[SIG_OBS1 + 1] = s[SIG_OBS1], nil, nil
						else
							s[j + SIG_OBS0], s[OBSERVERS] = nil, j - 1
						end
						i -= 2
					else
						unsubscribe(s, node, j)
						i -= 2
					end
				elseif s[OBSERVERS] == node then
					if s[STAMP] == 0 then
						checkHeap = true
						syncSlow()
					end
					s[OBSERVERS] = false
					if sp == 0 then
						wasBusy = poolBusy
						if wasBusy then
							stNode, stI = {}, {}
						end
						poolBusy = true
					end
					sp += 1
					stNode[sp], stI[sp] = node, i - 2
					if hooked or hasHooks then
						if stHooked == nil then
							stHooked = {}
						end
						(stHooked :: { boolean })[sp] = hooked
						hooked = hasHooks
						if hooked then
							hookDepth += 1
						end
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
					return
				end
				node, i, hooked = stNode[sp], stI[sp], if stHooked ~= nil then stHooked[sp] == true else false
				stNode[sp], sp = nil, sp - 1
				if sp == 0 then
					poolBusy = wasBusy
				end
			end
		end
	end
end

-- Reconcile & disposal ------------------------------------------------------------------------------------------------

const reconcile: (node: any, nslot: number, last: number, idx: number, newList: any, live: boolean, noThrow: boolean?) -> boolean = (
	function(): (
		node: any,
		nslot: number,
		last: number,
		idx: number,
		newList: any,
		live: boolean,
		noThrow: boolean?
	) -> boolean
		const oldTail: { any } = {}
		local tailBusy = false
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
		const function dropDep(s: any, node: any, j: number)
			unsubscribe(s, node, j)
			if s[HEIGHT] then
				const ch = s[CHANGED]
				if ch >= 0 then
					s[CHANGED] = -ch - 1
					weak.trackDefer(s)
				end
			end
		end
		const function reconcileMultiTail(
			node: any,
			nslot: number,
			last: number,
			idx: number,
			newList: any,
			nNew: number,
			nOld: number,
			curH: number,
			...: any
		): (boolean, boolean)
			local cycle, droppedHigh = false, false
			const tail: { any }, wasBusy = if tailBusy then {} else oldTail, tailBusy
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
			-- Dropping one source can kill it and move this node's edge in another, so the rest have to be back on the node.
			local dropEnd = k
			for j = 1, nOld, 2 do
				const oldDep = tail[j]
				if oldDep then
					node[dropEnd], node[dropEnd + 1], tail[j], dropEnd = oldDep, tail[j + 1], false, dropEnd + 2
				end
			end
			freeNew, node[nslot], tailBusy = newList, dropEnd, wasBusy
			if dropEnd < last then
				clearRange(node, dropEnd, last - 1)
			end
			if dropEnd > k then
				for i = dropEnd - 2, k, -2 do
					const oldDep = node[i]
					if curH > 1 and oldDep[HEIGHT] == curH - 1 then
						droppedHigh = true
					end
					dropDep(oldDep, node, node[i + 1])
					node[i], node[i + 1] = nil, nil
				end
				node[nslot] = k
			end
			return cycle, droppedHigh
		end
		const function reconcile(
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
						if oldS[HEIGHT] then
							const ch = oldS[CHANGED]
							if ch >= 0 then
								oldS[CHANGED] = -ch - 1
								weak.trackDefer(oldS)
							end
						end
						if not hooked and not droppedHigh then
							return false
						end
					end
				else
					cycle, droppedHigh = reconcileMultiTail(node, nslot, last, idx, newList, nNew, nOld, curH)
				end
			end
			if hooked then
				weak.endHooks()
			end
			if cycle then
				if noThrow then
					return true
				end
				error(CYCLE_ERR, 0)
			end
			if droppedHigh then
				const endIdx = node[nslot] - 2
				if endIdx < SRC1 or (node[SRC1][HEIGHT] ~= curH - 1 and node[endIdx][HEIGHT] ~= curH - 1) then
					relaxHeight(node)
				end
			end
			return false
		end
		return reconcile
	end
)()

weak.removeSource = function(o: any, src: any)
	const isEff = o[HEIGHT] == INF
	for i = if isEff then E_SRC1 else SRC1, o[if isEff then E_NSRC else NSRC] - 2, 2 do
		if o[i] == src then
			o[i] = TOMB
			return
		end
	end
end

do
	local cbIdx = 0
	const function runCallbacks(cbs: { any }, from: number, old: any, dest: boolean)
		const icTag, icCoalTag, icFn = weak.instCleanTag, weak.coalescedCleanTag, weak.instCleanFn
		for i = from, 1, -1 do
			cbIdx = i
			const cb = cbs[i]
			const ct = type(cb)
			if ct == "function" then
				(cb :: (any, boolean) -> ())(old, dest)
			elseif ct == "table" and icTag ~= nil then
				const tag = rawget(cb, 1)
				if tag == icTag or tag == icCoalTag then
					(icFn :: (any) -> ())(cb)
				else
					Clean.clean(cb)
				end
			else
				Clean.clean(cb)
			end
		end
	end
	weak.runProtected = function(cbs: { any }, old: any, dest: boolean, kind: string)
		const mark, pNode, pOwner, pSet, pExtra, pIdx = abandoned, curNode, curOwner, ownerSet, ownExtra, cbIdx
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
		cbIdx = pIdx
		if abandoned == mark then
			curNode, curOwner, ownerSet, ownExtra, curChildren = pNode, pOwner, pSet, pExtra, nil
		end
	end
end

-- Only handles with independent lifetimes need an index for early removal.
local disposeOne: (any) -> ()
local disposeChildList: (c: any, value: any, destroyed: boolean) -> ()
-- Holds back pruning until the whole list is gone.
const function disposeDeferred(list: any, value: any, destroyed: boolean, ...: any)
	const depth = weak.pruneDefer
	weak.pruneDefer = depth + 1
	disposeChildList(list, value, destroyed)
	weak.pruneDefer = depth
	if pendingPrunes ~= nil then
		maybeFlushPrunes()
	end
end
local disposeChildren: (owner: any, value: any, destroyed: boolean) -> ()
local spareChildren: { any }? = nil
local unfail: (node: any) -> boolean

do
	const function detachChild(child: any, list: any)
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
	const function unsubSources(node: any, base: number, nsrc: number)
		for i = nsrc - 2, base, -2 do
			const s, back = node[i], node[i + 1]
			if not s[HEIGHT] then
				unsubSignalFast(s, node, back, weak.hasPrunes)
			else
				unsubscribe(s, node, back)
			end
			node[i], node[i + 1] = nil, nil
		end
	end
	const function canDisposeInBulk(): boolean
		return not hasHooks
			and not hasDestroys
			and nFailed == 0
			and weak.liveCompEquals == 0
			and not weak.hasPrunes
			and not weak.hasInternalDispose
			and not hasEffOwned
			and not hasCompOwned
			and waveH == INF
			and sparseMin == INF
			and not flushing
			and fanoutSig == nil
	end
	function disposeChildList(c: any, value: any, destroyed: boolean)
		const c1 = c[1]
		if c1 == weak.instCleanTag or c1 == weak.coalescedCleanTag then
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
		curChildren = nil
		local last = c[1]
		local deferredPrune = false
		if last > 2 and weak.hasPrunes then
			weak.pruneDefer += 1
			deferredPrune = true
		end
		if
			last >= 2
			and not c.hasNested
			and not c.hasContext
			and (c.holes == nil or c.holes == 0)
			and canDisposeInBulk()
		then
			-- Single reverse pass: effects/consumers created after their producers unlink them in L1 cache.
			-- A cleanup can add what this pass skips, so what is left then goes through `disposeOne`.
			local k = last
			do
				const two, inf, disp, idle, nilVal, fls, hd, oneSrc =
					2, INF, DISPOSED_NSRC, LIVE_MAX_IDLE, nil, false, hasDeferMarked, SRC1 + 2
				while k >= two do
					const node = c[k]
					if node[HEIGHT] == inf then
						const nsrc = node[E_NSRC]
						if nsrc == E_SRC1 + 2 then
							const s, sb = node[E_SRC1], node[E_SRC1 + 1]
							node[E_FN], node[STAMP], node[E_NSRC], node[E_SRC1] = nilVal, inf, disp, nilVal
							if not s[HEIGHT] then
								if s[OBSERVERS] == node then
									s[OBSERVERS] = fls
								else
									unsubSignalFast(s, node, sb, false)
								end
							elseif
								c[k - 1] == s
								and s[OBSERVERS] == node
								and s[NSRC] == oneSrc
								and not s[SRC1][HEIGHT]
							then
								const ss = s[SRC1]
								if ss[OBSERVERS] == s then
									ss[OBSERVERS] = fls
								else
									unsubSignalFast(ss, s, s[SRC1 + 1], false)
								end
								if hd and s[CHANGED] < 0 then
									weak.untrackDefer(s)
								end
								s[FN], s[STAMP], s[NSRC], s[VALUE], s[OBSERVERS], s[SRC1] =
									nilVal, idle, disp, nilVal, nilVal, nilVal
								k -= 2
								continue
							else
								unsubscribe(s, node, sb)
							end
						elseif nsrc ~= disp then
							node[E_FN], node[STAMP], node[E_NSRC] = nilVal, inf, disp
							for i = nsrc - 2, E_SRC1, -2 do
								const s, back = node[i], node[i + 1]
								node[i] = nilVal
								if not s[HEIGHT] then
									unsubSignalFast(s, node, back, false)
								else
									unsubscribe(s, node, back)
								end
							end
						end
					elseif not node[OBSERVERS] then
						const nsrc = node[NSRC]
						if nsrc ~= disp then
							if hd and node[CHANGED] < 0 then
								weak.untrackDefer(node)
							end
							node[FN], node[STAMP], node[NSRC], node[VALUE], node[OBSERVERS] =
								nilVal, idle, disp, nilVal, nilVal
							for i = SRC1, nsrc - 2, 2 do
								node[i] = nilVal
							end
						end
					else
						c.disposing = true
						disposeOne(node)
						k -= 1
						if not canDisposeInBulk() then
							break
						end
						continue
					end
					k -= 1
				end
			end
			last = k
		end
		if last >= 2 then
			c.disposing = true
			for k = last, 2, -1 do
				const item = c[k]
				if item ~= TOMB then
					disposeOne(item)
				end
			end
		end
		if anyCleanups and c.fns then
			if c[1] >= 2 then
				c.disposing = true
			end
			weak.runProtected(c.fns, value, destroyed, "cleanup")
		end
		if deferredPrune then
			weak.pruneDefer -= 1
			if pendingPrunes ~= nil then
				maybeFlushPrunes()
			end
		end
	end
	function disposeChildren(owner: any, value: any, destroyed: boolean)
		local c: any
		if owner[HEIGHT] == SCOPE then
			c = owner[SCOPE_OWN]
			owner[SCOPE_OWN] = false
		else
			const on = ownedNodes
			if on == nil then
				return
			end
			c = on[owner]
			if c == nil then
				return
			end
			on[owner] = nil
		end
		disposeDeferred(c, value, destroyed)
		-- An effect that registers a cleanup usually does so on every run, so keep one emptied list for the next.
		-- A scope can own thousands of cleanups, and clearing a table that once held them stays slow.
		if c[1] == 1 and c.fns ~= nil and c.fns[17] == nil and not c.hasNested and not c.indexed then
			table.clear(c.fns)
			spareChildren = c
		end
	end
	const function runDestroys(node: any, destroys: { any }?, value: any, ...: any)
		if destroys then
			weak.dropDestroy(node)
			weak.runProtected(destroys, value, true, "onDestroy")
		end
	end
	weak.runInternalDispose = function(fn: () -> ())
		if curNode ~= nil or curOwner ~= nil then
			const pNode, pIdx, pNew, pRun, pEval, pOwner, pSet, pCh =
				curNode, curIdx, curNew, curRun, evalNode, curOwner, ownerSet, curChildren
			const pCtx = if hasContexts then currentContext() else nil
			orderedReader, curNode, curIdx, curNew, curRun, evalNode, curOwner, ownerSet, ownExtra, curChildren =
				NO_READER, nil, IDLE_IDX, nil, -1, nil, nil, false, false, nil
			if pCtx ~= nil then
				setCtx(nil)
			end
			const ok, err = pcall(fn)
			if pCtx ~= nil then
				setCtx(pCtx)
			end
			curNode, curIdx, curNew, curRun, evalNode, curOwner, ownerSet, curChildren =
				pNode, pIdx, pNew, pRun, pEval, pOwner, pSet, sameList(pOwner, pCh)
			ownExtra = pSet or pCtx ~= nil
			if not ok then
				warn(`[Flux] cleanup error:\n{err}`)
			end
		else
			const ok, err = pcall(fn)
			if not ok then
				warn(`[Flux] cleanup error:\n{err}`)
			end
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
	function disposeOne(node: any)
		const ps = weak.parents
		if ps ~= nil then
			const list = ps[node]
			if list then
				ps[node] = nil
				if not list.disposing then
					detachChild(node, list)
				end
			end
		end
		if node.ctx and node ~= curOwner and node ~= curNode then
			node.ctx = nil
			const ce = weak.ctxEffs
			if ce ~= nil then
				ce[node] = nil
			end
		end
		const h = node[HEIGHT]
		local value: any, destroys: { any }?, unobs: (() -> ())? = nil, nil, nil
		if not h then
			if fanoutSig == node then
				materializeFanout()
			end
			const owned = node.owned
			if owned then
				-- What a list row set up goes first, so its cleanups can still read the row's item.
				node.owned = nil
				disposeDeferred(owned, node[VALUE], true)
			end
			const obs = node[OBSERVERS]
			if obs == nil then
				return
			end
			const hooks = node.hooks
			destroys, value = node.destroys, node[VALUE]
			const internalDispose, internalDisposeLast = node.onDispose, node.onDisposeLast
			if hooks then
				weak.dropHook(node)
				if hooks[3] then
					unobs, hooks[1], hooks[2], hooks[3] = hooks[2], nil, nil, false
				end
			end
			if node.equals ~= nil then
				const eqS = weak.eqSigs
				if eqS and eqS[node] then
					eqS[node] = nil
					weak.liveSigEquals = math.max(0, weak.liveSigEquals - 1)
					hasSigEquals = weak.liveSigEquals > 0
				end
			end
			if obs ~= false then
				if type(obs) ~= "number" then
					weak.removeSource(obs, node)
				else
					for i = SIG_OBS1, obs + SIG_OBS0 do
						weak.removeSource(node[i], node)
					end
				end
			end
			table.clear(node)
			-- Without a version, it counts as changed for what still reads it. `weak.changedAt` needs to know when it went.
			node[SIG_OBS1] = epoch + 1
			if unobs then
				weak.runHookNow(unobs, "onUnobserved")
			end
			if internalDispose ~= nil then
				weak.runInternalDispose(internalDispose)
			end
			runDestroys(node, destroys, value)
			if internalDisposeLast ~= nil then
				weak.runInternalDispose(internalDisposeLast)
			end
			return
		elseif h == SCOPE then
			if not node[SCOPE_ALIVE] then
				return
			end
			node[SCOPE_ALIVE] = false
			if node[SCOPE_OWN] then
				disposeChildren(node, nil, true)
			end
			if weak.waveCap > 256 and not flushing and curNode == nil and not hasPending() then
				waveA, waveB, weak.waveCap = table.create(16), table.create(16), 0
			end
		else
			const isEff = h == INF
			const fnSlot, nsrcSlot = if isEff then E_FN else FN, if isEff then E_NSRC else NSRC
			const fn = node[fnSlot]
			if fn == nil then
				return
			end
			const hooked = hasHooks
			if hooked then
				hookDepth += 1
			end
			if not isEff then
				value = node[VALUE]
				if node.equals ~= nil then
					node.equals = nil
					if weak.eqComps then
						weak.eqComps[node] = nil
					end
				end
				if nFailed > 0 then
					unfail(node)
				end
			end
			const nsrc = node[nsrcSlot]
			node[fnSlot], node[STAMP] = nil, if isEff then INF else LIVE_MAX_IDLE
			if isEff then
				node[E_NSRC] = DISPOSED_NSRC
			end
			if ownedNodes ~= nil and ownedNodes[node] ~= nil then
				disposeChildren(node, value, true)
			end
			if isEff then
				unsubSources(node, E_SRC1, nsrc)
			else
				-- A cleanup can destroy the last reader, which needs the sources to still be counted.
				const obs = node[OBSERVERS]
				if hasDeferMarked and node[CHANGED] < 0 then
					weak.untrackDefer(node)
				end
				node[STAMP], node[NSRC] = LIVE_MAX_IDLE, DISPOSED_NSRC
				if obs then
					const isList = not obs[HEIGHT]
					for i = OBS1, if isList then obs[1] else OBS1 do
						weak.removeSource(if isList then obs[i] else obs, node)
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
				orderedReader = NO_READER
				if waveH ~= INF or sparseMin ~= INF or flushing then
					checkHeap = true
					syncSlow()
				end
				node[VALUE], node[OBSERVERS], node.err = nil, nil, nil
				if weak.isReading() then
					const ga: { [any]: number } = weak.goneAt or setmetatable({}, weak.wk) :: any
					weak.goneAt = ga
					ga[node] = epoch + 1
				end
			end
			if hooked then
				weak.endHooks()
			end
		end
		finish(node)
		const internalDispose, internalDisposeLast = node.onDispose, node.onDisposeLast
		if internalDispose ~= nil then
			node.onDispose, node.sel = nil, nil
			weak.runInternalDispose(internalDispose)
		end
		if hasDestroys and node.destroys then
			destroys, node.destroys = node.destroys, nil
			runDestroys(node, destroys, value)
		end
		if internalDisposeLast ~= nil then
			node.onDisposeLast = nil
			weak.runInternalDispose(internalDisposeLast)
		end
	end
end

-- Disposes what a node was given after it was destroyed. For one that was running, `idx` is where its reads ended: those
-- it made since are just below that, and nothing subscribed to them.
const function reap(o: any, idx: number?, ...: any)
	o.ctx = nil
	const h = o[HEIGHT]
	if idx ~= nil then
		for i = idx - 2, if h == INF then E_SRC1 else SRC1, -2 do
			if o[i] == nil then
				break
			end
			o[i], o[i + 1] = nil, nil
		end
	end
	if not h then
		const owned = o.owned
		if owned then
			o.owned = nil
			disposeDeferred(owned, nil, true)
		end
		return
	elseif h == SCOPE then
		if o[SCOPE_OWN] then
			disposeChildren(o, nil, true)
		end
		return
	end
	if ownedNodes ~= nil and ownedNodes[o] ~= nil then
		disposeChildren(o, nil, true)
	end
end

-- Evaluation, settling & pulling --------------------------------------------------------------------------------------

const function notifyObservers(obs: any, node: any)
	const r, e, x, isList = curNode, evalNode, runningEffect, not obs[HEIGHT]
	for i = OBS1, if isList then obs[1] else OBS1 do
		const o = if isList then obs[i] else obs
		if o ~= r and o ~= e then
			if x == nil then
				markOne(o)
			else
				weak.markOrDefer(o, node, x)
			end
		end
	end
end
const function propagateChange(node: any, obs: any, deferred: boolean, isSelfPull: boolean)
	if isSelfPull then
		if nestedRunning > 0 and epoch ~= outerEpoch then
			weak.scanOuterEffects(node, nil, true)
		end
	elseif
		curNode
		or evalNode
		or (runningEffect ~= nil and (nestedRunning == 0 or runningEffect ~= noEffect))
		or (nestedRunning > 0 and epoch ~= outerEpoch)
	then
		markSelf(node)
	end
	if obs and not deferred then
		notifyObservers(obs, node)
		wakeIfPending()
	end
end
const function markChanged(node: any, isSelfPull: boolean?)
	epoch += 1
	node[CHANGED] = if node[CHANGED] < 0 then -epoch - 1 else epoch
	propagateChange(node, node[OBSERVERS], false, isSelfPull == true)
end
function unfail(node: any): boolean
	const f = weak.failed
	if f == nil then
		return false
	end
	const at = f[node]
	if at == nil then
		return false
	end
	f[node], nFailed = nil, nFailed - 1
	if nFailed == 0 then
		slowCommit = weak.liveCompEquals > 0
		syncSlow()
	end
	const ch = node[CHANGED]
	return at == (if ch < 0 then -ch - 1 else ch)
end
-- The epoch when `s` last changed or was destroyed.
weak.changedAt = function(s: any): number
	if s[HEIGHT] then
		const ga = weak.goneAt
		const c = (if ga then ga[s] else nil) or s[CHANGED]
		return if c and c < 0 then -c - 1 else c
	end
	return s[SIG_CHANGED] or s[SIG_OBS1] or INF
end
-- Whether anything a failed `node` reads changed since `node` last did, or can have if `orUnsettled`.
weak.hasNews = function(node: any, orUnsettled: boolean?): boolean
	const ta = weak.triedAt
	const triedAt = if ta then ta[node] or 0 else 0
	for i = SRC1, node[NSRC] - 2, 2 do
		const s = node[i]
		if not s then
			return true
		elseif not s[HEIGHT] then
			if weak.changedAt(s) > triedAt then
				return true
			end
		else
			local sc = s[CHANGED]
			if sc < 0 then
				sc = -sc - 1
			end
			if sc > triedAt or (orUnsettled and s[STAMP] > liveMax and s[STAMP] ~= epoch) then
				return true
			end
		end
	end
	return false
end
weak.finishErrored = function(node: any, idx: number, newList: any, err: any, isSelfPull: boolean?, since: number?)
	const targetIdx, isEff = if newList then newList[1] else idx, node[HEIGHT] == INF
	if not node[if isEff then E_FN else FN] then
		reap(node, targetIdx)
		return
	end
	const nslot = if isEff then E_NSRC else NSRC
	const last = node[nslot]
	if
		isEff
		and node[E_FN] == FN_PROP_TAG
		and node.fn == nil
		and (newList ~= nil or targetIdx ~= last or (hasEffOwned and ownedNodes ~= nil and ownedNodes[node] ~= nil))
	then
		node.fn, node.ref, node.prop, node.val = node[7], node[8], node[9], node[10]
		node[7], node[8], node[9], node[10], node[11] = nil, nil, nil, nil, nil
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
	checkHeap, orderedReader = true, NO_READER
	syncSlow()
	const failed = weak.failed
	const rawCh = node[CHANGED]
	const ch = if rawCh < 0 then -rawCh - 1 else rawCh
	-- The same error is no change, like an equal value, and neither is another one made from the same sources.
	const isSame = failed ~= nil
		and failed[node] == ch
		and not node[OBSERVERS]
		and (rawequal(node.err, err) or (newList == nil and not weak.hasNews(node)))
	-- It can change what it reads, so that counts from when the try began.
	const ta: { [any]: number } = weak.triedAt or setmetatable({}, weak.wk) :: any
	weak.triedAt = ta
	ta[node] = since or 0
	-- One that a list marked to run again may only have failed because of an old position.
	const isDue = weak.outdated == node and node[STAMP] == 0 and isLiveNode(node)
	if isDue then
		weak.outdated = nil
	end
	-- One that nothing observes tries again on every read, except while `guarded` holds what failed.
	const isStale = not node[OBSERVERS] and not weak.held[node]
	node.err, node[STAMP] = err, if isStale then STALE elseif isDue then 0 else ERRORED
	if isSame then
		-- A reader can catch the same failure twice.
		return
	end
	markChanged(node, isSelfPull)
	const fm: { [any]: any } = weak.failed or setmetatable({}, weak.wk) :: any
	weak.failed = fm
	if not fm[node] then
		nFailed, slowCommit = nFailed + 1, true
		syncSlow()
	end
	const nch = node[CHANGED]
	fm[node] = if nch < 0 then -nch - 1 else nch
end
weak.changedSlow = function(node: any, new: any, prev: any, selfPull: boolean): boolean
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
weak.versionOf = function(node: any): number
	const h = node[HEIGHT]
	if not h then
		return node[SIG_CHANGED]
	elseif h == INF or h == SCOPE then
		return 0
	end
	const ch = node[CHANGED]
	return if ch < 0 then -ch - 1 else ch
end
-- Has every computed that a yield left half-evaluated run again: dormant ones when next read, live ones in the next flush,
-- unless `err` is given to fail them with. `depth` counts the open reads that go on, or is -1 if none do.
weak.dropReads = function(depth: number, err: any)
	if weak.moves ~= nil then
		table.clear(weak.moves)
	end
	table.clear(weak.due)
	const held = weak.held
	for i = 1, #held, 2 do
		-- Nothing is left to let these try again.
		if held[i][STAMP] == ERRORED and not held[i][OBSERVERS] then
			held[i][STAMP] = STALE
		end
	end
	table.clear(held)
	weak.outdated, weak.checkingFrom = nil, INF
	lostEpoch, epoch = epoch, epoch + 1
	const openReads = weak.openReads
	const last = openN + 1
	openReads[last], openN = evalNode, math.max(depth, 0)
	-- What made the first read past `depth` goes on too.
	for k = depth + 2, last do
		const node = openReads[k]
		openReads[k] = nil
		-- A flush that recovers fails the innermost one itself.
		if node ~= nil and (err == nil or node ~= evalNode) and node[HEIGHT] ~= INF and node[FN] then
			-- A first run writes its sources past the end of the committed ones.
			local i = node[NSRC]
			while node[i] do
				node[i], node[i + 1] = nil, nil
				i += 2
			end
			if not isLiveNode(node) then
				continue
			elseif err ~= nil then
				weak.finishErrored(node, node[NSRC], nil, err)
			else
				markOne(node)
			end
		end
	end
	if fanoutSig ~= nil then
		materializeFanout()
	end
	for _, w in waveA do
		if w ~= nil and w[STAMP] > 0 then
			w[STAMP] = 0
		end
	end
	for _, w in waveB do
		if w ~= nil and w[STAMP] > 0 then
			w[STAMP] = 0
		end
	end
	const sw = weak.singleW[1]
	if sw and sw[STAMP] > 0 then
		sw[STAMP] = 0
	end
	const ab = weak.activeBucket
	if ab ~= nil then
		for k = 3, ab[1] do
			const w = ab[k]
			if w ~= nil and w[STAMP] > 0 then
				w[STAMP] = 0
			end
		end
	end
	if sparseMin ~= INF then
		for h = sparseMin, sparseMax do
			const slot = heap[h]
			if slot then
				if slot[HEIGHT] then
					if slot[STAMP] > 0 then
						slot[STAMP] = 0
					end
				else
					for k = 3, slot[1] do
						const w = slot[k]
						if w ~= nil and w[STAMP] > 0 then
							w[STAMP] = 0
						end
					end
				end
			end
		end
	end
end
-- Where the sources a node has read so far end.
weak.nextSource = function(node: any, from: number): number
	local i = from
	while node[i] do
		i += 2
	end
	return i
end
-- Frees the shared property probe after a yield, which skips the code in `bindPropFn` that would. Returns what was running
-- when the property function started, or false if none was.
weak.resetProbe = function(): any
	const host = weak.fnProbeBusy
	if host then
		const probe = weak.fnProbe
		const children = if ownedNodes ~= nil then ownedNodes[probe] else nil
		if children ~= nil and ownedNodes ~= nil then
			ownedNodes[probe] = nil
		end
		clearRange(probe, E_SRC1, weak.nextSource(probe, E_SRC1))
		probe[E_FN], weak.fnProbeBusy = FN_PROP_TAG, false
		if children then
			disposeDeferred(children, nil, true)
		end
	end
	return host
end
do
	const run = weak.newRunner(weak.yielded, false, false)
	-- Runs the first call of a property function or effect created outside a flush or scope, where a yield would otherwise
	-- hold up every flush.
	weak.callOutside = function(node: any, fn: any, arg: any): (boolean, any)
		const ok, value = run(fn, arg)
		if ok ~= nil then
			return ok, value
		end
		weak.dropReads(-1, nil)
		if curNode ~= node then
			-- It yielded inside something it called, so count every source it had reached.
			curIdx, curNew = weak.nextSource(node, E_SRC1), nil
		end
		return false, value
	end
end
local pullPoolBusy = false
const runComputed: (node: any, rPullSelf: any?, rLivePull: boolean?) -> (), pullDormantMemo: (node: any, r: any) -> () = (
	function(): ((node: any, rPullSelf: any?, rLivePull: boolean?) -> (), (node: any, r: any) -> ())
		const openReads = weak.openReads
		const function hasStaleSource(node: any, ep: number): boolean
			for i = SRC1, node[NSRC] - 2, 2 do
				const s = node[i]
				if s and s[HEIGHT] then
					const st = s[STAMP]
					const sc = s[CHANGED]
					if
						st > liveMax
						and st ~= ep
						and not ((st == STALE or st == ERRORED) and (if sc < 0 then -sc - 1 else sc) == ep)
					then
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
			since: number?,
			-- vararg prevents Luau -O2 from inlining cold path into hot loop
			...: any
		)
			if rLivePull ~= nil then
				pullSelfNode, livePull = rPullSelf, rLivePull
			else
				pullSelfNode = pPullSelf
			end
			weak.finishErrored(node, idx, newList, err, isSelfPull, since)
			if rLivePull ~= nil then
				if since ~= nil then
					weak.noteMove(curNode or evalNode, curIdx, curNew, node, since)
				end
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
				elseif getmetatable(new) == nil or type(new) ~= type(prevVal) then
					-- Only a metatable can make two different tables equal.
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
				ok, res = pcall(weak.changedSlow, node, new, prevVal, isSelfPull)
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
		const function runComputedImpl(
			node: any,
			rPullSelf: any,
			rLivePull: boolean?,
			hasPre: boolean?,
			preOk: boolean?,
			preNew: any,
			preIdx: number?,
			preNewList: any,
			preStartEp: number?
		)
			if not hasPre and node[STAMP] == 0 and node[OBSERVERS] ~= false then
				checkHeap = true
				syncSlow()
			end
			const pPullSelf = pullSelfNode
			const isSelfPull = pPullSelf == node
			pullSelfNode = nil
			local deferred, rerunsCount, since =
				not hasPre and node[STAMP] == DEFERRED, 0, if hasPre then preStartEp :: number else epoch
			if deferred then
				const ch = node[CHANGED]
				if ch < 0 then
					node[CHANGED] = -ch - 1
					if hasDeferMarked then
						weak.untrackDefer(node)
					end
				end
			end
			local usePre = hasPre == true
			while true do
				local pNode: any, pIdx: number, pNew: any, pEval: any, pRunning: any
				local startEp: number, ok: boolean, new: any, idx: number, newList: any
				if usePre then
					usePre = false
					pNode, pIdx, pNew, pEval, pRunning = curNode, curIdx, curNew, evalNode, runningEffect
					ok, new, idx, newList, startEp =
						preOk == true, preNew, preIdx :: number, preNewList, preStartEp :: number
					evalNode = node
				else
					if hasCompOwned and ownedNodes ~= nil and ownedNodes[node] ~= nil then
						node[STAMP] = epoch
						disposeChildren(node, node[VALUE], false)
						if not node[FN] then
							break
						elseif node[STAMP] == 0 and node[OBSERVERS] ~= false then
							-- A cleanup can flush and then write a source, which queues this again.
							checkHeap = true
							syncSlow()
						end
					end
					local pRun: number, pOwner: any
					pNode, pIdx, pNew, pRun, pEval, pOwner, pRunning =
						curNode, curIdx, curNew, curRun, evalNode, curOwner, runningEffect
					const fastEnv = pOwner == nil and not ownExtra and not hasContexts and pRunning == nil
					local hadExtra, pCtx: any, pSet, effFrame: RunningFrame? = false, nil, false, nil
					if not fastEnv then
						if pOwner ~= nil then
							curOwner = nil
						end
						hadExtra = ownExtra or hasContexts
						if hadExtra then
							pCtx, pSet = if hasContexts then currentContext() else nil, ownerSet
							ownerSet, ownExtra = false, false
							if pCtx ~= nil then
								setCtx(nil)
							end
						end
						if
							pRunning ~= nil
							and (nestedRunning == 0 or pRunning ~= noEffect)
							and (selfWritten == nil or selfWritten ~= pRunning)
							and (pEval == nil or pEval == pRunning)
						then
							if nestedRunning == 0 then
								outerSlot[1], outerSlot[2], outerSlot[3], outerSlot[4], outerSlot[5], outerSlot[6], outerSlot[7], outerEpoch =
									pIdx, pNew, pRun, true, false, outerEpoch, pRunning, effEpoch
								nestedRunning, noEffect, runningEffect, effFrame =
									1, OUTER_ACTIVE, OUTER_ACTIVE, outerSlot
							else
								effFrame = pushOuterEffect(pRunning, pIdx, pNew, pRun, true, effEpoch, true)
							end
						end
					end
					startEp = epoch
					node[STAMP] = startEp
					if node[SEEN] == DEFER_OBS then
						node[SEEN] = 0
					end
					orderedReader, evalNode, curRun, curNode, curIdx, curNew, curChildren =
						NO_READER, node, -1, node, SRC1, nil, nil
					const mark, opened = abandoned, openN
					openN = opened + 1
					openReads[openN] = pEval or pNode
					ok, new = pcall(node[FN], node[VALUE])
					if curNode ~= node or abandoned ~= mark then
						-- This yielded, and the graph moved on while it waited. Leave the graph's state alone and fail its reader.
						if abandoned == mark then
							weak.dropReads(-1, nil)
							abandoned += 1
						end
						error(weak.yielded, 0)
					end
					openReads[openN] = nil
					openN = opened
					idx, newList = curIdx, curNew
					curNode, curIdx, curNew, curRun, curChildren, runningEffect, curOwner =
						pNode, pIdx, pNew, pRun, nil, pRunning, pOwner
					if not fastEnv or ownExtra then
						if hadExtra then
							if pCtx ~= nil or (hasContexts and currentContext() ~= nil) then
								setCtx(pCtx)
							end
							ownerSet, ownExtra = pSet, pSet or pCtx ~= nil
						elseif ownExtra then
							setCtx(nil)
							ownerSet, ownExtra = false, false
						end
						if effFrame ~= nil then
							if effFrame == outerSlot and outerSlot[7] == pRunning and nestedRunning == 1 then
								const wasWritten = outerSlot[5]
								outerEpoch, nestedRunning, noEffect = outerSlot[6], 0, nil
								outerSlot[2], outerSlot[4], outerSlot[5], outerSlot[7] = nil, true, false, nil
								if wasWritten then
									selfWritten = pRunning
								end
							elseif popOuterEffect(pRunning, effFrame) then
								selfWritten = pRunning
							end
						end
					end
				end
				if startEp ~= epoch and weak.movedAt > startEp then
					const mv = weak.moves
					const moves = if mv then mv[node] else nil
					if moves ~= nil and mv ~= nil then
						mv[node] = nil
						const total = ((if newList then newList[1] else idx) - SRC1) // 2
							+ (if newList then newList[2] - 2 else 0)
						if node[FN] and weak.isOutdated(node, idx, newList, moves, total) then
							node[STAMP] = 0
							if not ok then
								-- It may only have failed because of the old position.
								ok, new = true, node[VALUE]
							end
						end
					elseif not ok and weak.outdated == node and node[STAMP] == 0 and not node[OBSERVERS] then
						-- The list marked it already.
						ok, new, weak.outdated = true, node[VALUE], nil
					end
				end
				if not ok then
					evalNode = pEval
					failComputed(node, idx, newList, new, isSelfPull, pPullSelf, rPullSelf, rLivePull, since)
				end
				local obs, last = node[OBSERVERS], node[NSRC]
				if idx ~= last then
					if not obs and idx > last then
						node[NSRC] = idx
					else
						if not node[FN] then
							node[VALUE] = nil
							reap(node, idx)
							evalNode = pEval
							break
						end
						if
							reconcile(
								node,
								NSRC,
								last,
								if newList then newList[1] else idx,
								newList,
								obs ~= false,
								true
							)
						then
							curIdx, curNew, evalNode = pIdx, pNew, pEval
							failComputed(
								node,
								node[NSRC],
								nil,
								CYCLE_ERR,
								isSelfPull,
								pPullSelf,
								rPullSelf,
								rLivePull,
								since
							)
						end
						if not node[FN] then
							evalNode = pEval
							break
						end
						obs = node[OBSERVERS]
					end
				end
				const prevVal, epAfterFn = node[VALUE], epoch
				local changed: boolean
				const nt = if not slowCommit then type(new) else "table"
				if nt == "number" then
					changed = new ~= prevVal and (new == new or type(prevVal) ~= "number" or prevVal == prevVal)
				elseif nt ~= "table" and nt ~= "userdata" then
					changed = new ~= prevVal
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
					node[STAMP] = if obs and node[HEIGHT] <= minQueuedH()
						then node[HEIGHT] + LIVE_BASE
						elseif startEp == epAfterFn or not hasStaleSource(node, epAfterFn) then cleanEp
						else startEp
				end
				if changed then
					node[VALUE], node[CHANGED] = new, if node[CHANGED] < 0 then -epoch - 1 else epoch
					if
						(obs and not deferred)
						or (
							if isSelfPull
								then nestedRunning > 0 and epoch ~= outerEpoch
								else (
									pNode
									or pEval
									or pRunning ~= noEffect
									or (nestedRunning > 0 and epoch ~= outerEpoch)
								)
						)
					then
						propagateChange(node, obs, deferred, isSelfPull)
					end
				end
				if not selfDirty then
					if since ~= epoch and rLivePull ~= nil then
						weak.noteMove(pNode or pEval, pIdx, pNew, node, since)
					end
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
						rLivePull,
						since
					)
				end
			end
			if rLivePull ~= nil then
				pullSelfNode, livePull = rPullSelf, rLivePull
			elseif pPullSelf ~= nil then
				pullSelfNode = pPullSelf
			end
		end
		const function runComputed(node: any, rPullSelf: any, rLivePull: boolean?)
			runComputedImpl(node, rPullSelf, rLivePull)
		end
		const function pullDormantMemo(node: any, r: any)
			const pIdx, pNew, pRun, pEval, pOrd, pLivePull, pPullSelf =
				curIdx, curNew, curRun, evalNode, orderedReader, livePull, pullSelfNode
			if not pLivePull and (r[HEIGHT] == INF or r[OBSERVERS] ~= false) then
				livePull = true
			end
			if pPullSelf ~= nil then
				pullSelfNode = nil
			end
			const startEp, mark, opened = epoch, abandoned, openN
			const nextOpen = opened + 1
			node[STAMP], openN, openReads[nextOpen] = startEp, nextOpen, pEval or r
			orderedReader, evalNode, curRun, curNode, curIdx, curNew = NO_READER, node, -1, node, SRC1, nil
			const ok, new = pcall(node[FN], node[VALUE])
			if curNode ~= node or abandoned ~= mark then
				if abandoned == mark then
					weak.dropReads(-1, nil)
					abandoned += 1
				end
				error(weak.yielded, 0)
			end
			openReads[nextOpen], openN = nil, opened
			const idx, newList, last = curIdx, curNew, node[NSRC]
			curNode, curIdx, curNew, curRun, orderedReader = r, pIdx, pNew, pRun, pOrd
			if curChildren ~= nil then
				curChildren = nil
			end
			if
				ok
				and not ownExtra
				and idx == last
				and startEp == epoch
				and not node[OBSERVERS]
				and node[STAMP] == startEp
			then
				if type(new) == "number" then
					const prevVal = node[VALUE]
					if new ~= prevVal and not bothNaN(new, prevVal) then
						node[VALUE], node[CHANGED] = new, if node[CHANGED] < 0 then -startEp - 1 else startEp
					end
					evalNode, pullSelfNode, livePull = pEval, pPullSelf, pLivePull
					return
				end
			end
			if ownExtra then
				setCtx(nil)
				ownerSet, ownExtra = false, false
			end
			evalNode, pullSelfNode = pEval, node
			runComputedImpl(node, pPullSelf, pLivePull, true, ok, new, idx, newList, startEp)
		end
		return runComputed, pullDormantMemo
	end
)()

const pullPoolNode: { any } = {}
const pullGraph: (root: any) -> () = (function(): (root: any) -> ()
	const pullPoolI: { number } = {}
	-- Where to start on a computed: 0 runs it now, and SRC1 checks its sources first.
	const function firstStep(st: number, live: any): number
		return if st == DEFERRED or (not live and st <= lostEpoch) then 0 else SRC1
	end
	-- Where a cycle starts on the stack, or 0. Computeds in one push each other over and over, so once the stack is long
	-- enough, the entry halfway up comes up again.
	const function cycleStart(stNode: { any }, sp: number): number
		local at = sp // 2
		const again = table.find(stNode, stNode[at], at + 1)
		if not again then
			return 0
		end
		const length = again - at
		while at > 1 and stNode[at - 1] == stNode[at - 1 + length] do
			at -= 1
		end
		return at
	end
	const function pullGraph(root: any)
		const pNode, wasBusy = curNode, pullPoolBusy
		-- Computeds waiting for a source to settle, with that source's slot (negative when dormant), 0 to run after it, or
		-- the next slot to check. `i` is nil for one whose source is gone by then.
		const stNode: { any }, stI = if wasBusy then {} else pullPoolNode, if wasBusy then {} else pullPoolI
		orderedReader, curNode, pullPoolBusy = NO_READER, nil, true
		local node, i: number?, sp, checkAt = root, firstStep(root[STAMP], root[OBSERVERS]), 0, 64
		-- Settling one source can run a list that moves its rows, and a source checked before it can be a position in that
		-- list. `rescans` has the epoch when a computed's sources were checked again because of that.
		const startEp = epoch
		local hasRun, rescans: { [any]: number }? = false, nil
		while true do
			const isLive = node[OBSERVERS]
			local dirty, source = i == 0, nil
			if i and i < 0 then
				const s = node[-i]
				if s then
					local c = s[CHANGED]
					if c ~= nil and c < 0 then
						c = -c - 1
					end
					dirty = c == nil or c > node[STAMP]
					i = 2 - i
				else
					i = nil
				end
			end
			if i and not dirty and node[FN] then
				const stamp, last = node[STAMP], node[NSRC] - 2
				const hMin = minQueuedH()
				while i <= last do
					const s = node[i]
					if not s then
						break
					end
					const st, sh = s[STAMP], s[HEIGHT]
					const stale = sh and st > liveMax and st ~= epoch
					if isLive then
						i += 2
						if stale and sh >= hMin and (st ~= ERRORED or sh > hMin) then
							source = s
							break
						end
					else
						if st == STALE or (stale and (st ~= ERRORED or (s[OBSERVERS] and sh > hMin))) then
							const sLive = s[OBSERVERS]
							if (sLive and (st == DEFERRED or st >= STALE or sh > hMin)) or (not sLive and s[FN]) then
								source, i = s, if st == STALE then 0 else -i
								break
							elseif sLive and st ~= ERRORED then
								s[STAMP] = sh + LIVE_BASE
							elseif st == STALE then
								dirty = true
								break
							end
						end
						local c = if sh then s[CHANGED] else st
						if sh and c < 0 then
							c = -c - 1
						end
						if c == nil and stamp > math.min(startEp, weak.checkingFrom) then
							-- `node` was already checked in here, so it only has to run if the signal was destroyed since.
							c = weak.changedAt(s)
						end
						if c == nil or c > stamp then
							dirty = true
							break
						end
						i += 2
					end
				end
			end
			if source then
				sp += 1
				stNode[sp], stI[sp] = node, i :: number
				node, i = source, firstStep(source[STAMP], source[OBSERVERS])
				if sp == checkAt then
					const start = cycleStart(stNode, sp)
					if start == 1 then
						-- What catches this has to run again once the cycle is gone.
						root[CHANGED] = epoch + 1
						error(CYCLE_ERR, 0)
					elseif start > 1 then
						-- What reads the cycle from outside runs again, so its own function gets the error.
						node, i = stNode[start - 1], 0
						clearRange(stNode, start - 1, sp)
						sp = start - 2
					else
						checkAt *= 2
					end
				end
			elseif
				hasRun
				and not dirty
				and i
				and weak.movedAt > startEp
				and node[STAMP] ~= ERRORED
				and node[FN]
				and weak.hasMoved(rescans and rescans[node] or startEp)
			then
				rescans = rescans or {}
				rescans[node], i = epoch, SRC1
			else
				if sp == 0 then
					curNode = pNode
				end
				if i and node[FN] then
					const st = node[STAMP]
					if dirty or (isLive and st <= 0 and st >= STALE) then
						runComputed(node)
						hasRun = true
					elseif st ~= ERRORED then
						node[STAMP] = if isLive and node[HEIGHT] <= minQueuedH()
							then node[HEIGHT] + LIVE_BASE
							else epoch
					end
				end
				if sp == 0 then
					break
				end
				node, i = stNode[sp], stI[sp]
				stNode[sp], sp = nil, sp - 1
				if hasRun and i > 0 and not node[OBSERVERS] then
					-- That source's run took this computed's last reader away, so nothing marks it dirty anymore. Start over.
					i = firstStep(node[STAMP], false)
				end
			end
		end
		pullPoolBusy, curNode = wasBusy, pNode
	end
	return pullGraph
end)()

const function guarded(f: (any) -> (), node: any, check: number?, rPullSelf: any, rLivePull: boolean?)
	const pNode, pIdx, pNew, pRun, pEval, pRunning, pOuterEp =
		curNode, curIdx, curNew, curRun, evalNode, runningEffect, outerEpoch
	const hadEffFrame = nestedRunning > 0
		and pRunning ~= nil
		and pRunning ~= noEffect
		and (outerSlot[7] == pRunning or activeEffects[pRunning] ~= nil)
	const curPullSelf, curLivePull, hadExtra, pCtx, pOwner, pSet, wasPullBusy =
		pullSelfNode,
		livePull,
		ownExtra or hasContexts,
		if hasContexts then currentContext() else nil,
		curOwner,
		ownerSet,
		pullPoolBusy
	const startEp = epoch
	local ok, err = pcall(f, node)
	if ok then
		if startEp ~= epoch then
			weak.noteMove(pNode or pEval, pIdx, pNew, node, startEp)
		end
		return
	elseif err == weak.yielded then
		error(err, 0)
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
		weak.finishErrored(e, idx, new, err, curPullSelf == e)
	end
	const st = e and e[STAMP]
	if check and check < 64 and e ~= node and (st == STALE or st == ERRORED) and node[FN] then
		const held, isHeld = weak.held, st == STALE
		const n = #held
		if isHeld then
			e[STAMP], held[n + 1], held[n + 2] = ERRORED, e, epoch
		end
		if check == 63 and not node[OBSERVERS] then
			-- Too many sources failed one after another. `node` can catch them, so it runs without checking the rest.
			node[STAMP] = 0
		end
		pullSelfNode, livePull = curPullSelf, curLivePull
		ok, err = pcall(guarded, f, node, check + 1, rPullSelf, rLivePull)
		if n == 0 then
			table.clear(held)
		else
			clearRange(held, n + 1, #held)
		end
		if isHeld then
			held[e] = nil
			if e[STAMP] == ERRORED then
				e[STAMP] = STALE
			end
		end
	end
	weak.noteMove(pNode or pEval, pIdx, pNew, node, startEp)
	if ok then
		return
	end
	pullSelfNode, livePull =
		if check ~= nil then rPullSelf else curPullSelf, if check ~= nil then rLivePull == true else curLivePull
	maybeFlushPrunes()
	error(err, 0)
end

-- `mustSettle` skips the check for a computed source that has to settle first, when the caller already found one.
const function pull(node: any, forSelf: boolean?, mustSettle: boolean?)
	const st, pLivePull, pPullSelf, live = node[STAMP], livePull, pullSelfNode, node[OBSERVERS]
	livePull = forSelf == true
		and (pLivePull or (curNode ~= nil and (curNode[HEIGHT] == INF or curNode[OBSERVERS] ~= false)))
	pullSelfNode = if forSelf then node else nil
	const hMin = minQueuedH()
	local fn: ((any) -> ())? = nil
	if mustSettle then
		fn = pullGraph
	elseif st == ERRORED and node[FN] then
		if live and not flushing and curNode == nil and evalNode == nil then
			node[STAMP], fn = 0, pullGraph
		else
			if live and node[HEIGHT] > hMin then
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
	elseif ((not live and st >= 0 and st <= lostEpoch) or (live and st == DEFERRED)) and node[FN] then
		runComputed(node, pPullSelf, pLivePull)
		if pendingPrunes ~= nil then
			maybeFlushPrunes()
		end
		return
	elseif st > 0 and live == false and node[FN] then
		-- Validate a dormant reader directly until a computed source needs settling.
		local dirty = false
		for i = SRC1, node[NSRC] - 2, 2 do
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
			local changed = if height then s[CHANGED] else stamp
			if height and changed < 0 then
				changed = -changed - 1
			end
			if not changed or changed > st then
				dirty = true
				break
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
	elseif st == 0 or (live and (st >= STALE or node[HEIGHT] > hMin)) or (not live and node[FN]) then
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

-- Whether something can be partway through its reads.
weak.isReading = function(): boolean
	return openN > 1 or pullPoolBusy or weak.openReads[openN] ~= nil
end
-- Notes that a list made at epoch `born` moved or removed rows at `ep`. `key` stands for the list.
weak.logMove = function(key: any, ep: number, born: number)
	const counts: { [any]: number } = weak.moveCounts or setmetatable({}, weak.wk) :: any
	weak.moveCounts = counts
	const held = weak.held
	const count = (counts[key] or 0) + 1
	counts[key] = count
	anyReruns = anyReruns or flushing
	-- Two lists can keep moving each other's rows. After a while nothing looks for what they moved.
	if count > RERUN_LIMIT then
		return
	end
	const log = weak.moveLog
	const n = #log
	weak.movedAt, log[n + 1], log[n + 2] = ep, ep, born
	-- Their failures can come from an old position. Once per list is enough, since a list that fails too can move its
	-- rows on every try.
	for i = 1, #held, 2 do
		const node = held[i]
		if born <= held[i + 1] and node[STAMP] == ERRORED and not node[OBSERVERS] then
			const triedFor = held[node] or {}
			if not triedFor[key] then
				held[node], triedFor[key], node[STAMP] = triedFor, true, STALE
			end
		end
	end
end
-- Whether a list that existed at epoch `since` moved its rows after it. Nothing can have read a newer list by then.
weak.hasMoved = function(since: number): boolean
	const log = weak.moveLog
	for i = #log - 1, 1, -2 do
		if log[i] <= since then
			break
		elseif log[i + 1] <= since then
			return true
		end
	end
	return false
end
-- Notes whether a list moved its rows while `r` was reading `node`, which began at epoch `since`. What `r` read before that
-- can be a position in the list, or a computed over one. `idx` and `new` say where `r` has read to.
weak.noteMove = function(r: any, idx: number, new: any, node: any, since: number)
	const hasMoved = weak.movedAt > since and weak.hasMoved(since)
	if openN == 0 and not pullPoolBusy and not flushing then
		if weak.moveCounts ~= nil then
			table.clear(weak.moveCounts)
		end
		table.clear(weak.moveLog)
	end
	if not hasMoved or r == nil or r[HEIGHT] == SCOPE then
		return
	elseif r[STAMP] == 0 or r == selfWritten then
		-- It runs again anyway.
		weak.outdated = r
		return
	end
	const isDiverged = idx == DIVERGED
	const last = if isDiverged then new[1] else idx
	const isEff = r[HEIGHT] == INF
	local count = (last - (if isEff then E_SRC1 else SRC1)) // 2 + (if isDiverged then new[2] - 2 else 0)
	-- The last one is `node` itself, unless `r` had read it before.
	if count > 0 and (if isDiverged then new[new[2]] else r[idx - 2]) == node then
		count -= 1
	end
	if count <= 0 then
		return
	elseif isEff and r[E_NSRC] == E_SRC1 then
		-- A first run can still hand what it read to another effect, so this can't wait. Checking everything again at each
		-- list adds up, so one that read a lot runs once more instead.
		if count > 64 or weak.isOutdated(r, idx, new, { count, since }, count) then
			selfWritten, weak.outdated = r, r
		end
		return
	end
	const mv: { [any]: { number } } = weak.moves or setmetatable({}, weak.wk) :: any
	weak.moves = mv
	const moves = mv[r]
	if moves == nil and (isEff or r[STAMP] < 0) then
		table.insert(weak.due, r)
		anyReruns = true
		checkHeap, orderedReader = true, NO_READER
		syncSlow()
	end
	if moves == nil then
		mv[r] = { count, since }
	elseif count > moves[#moves - 1] then
		table.insert(moves, count)
		table.insert(moves, since)
	else
		-- `guarded` notes a retry before the whole read, which began earlier.
		moves[#moves] = math.min(moves[#moves], since)
	end
end
do
	const CHECKING: any = { [HEIGHT] = SCOPE }
	-- Whether anything `r` read before a move changed after it. `moves` holds how much `r` had read by each move
	-- and the epoch from before it. `total` is how much of it to check if that moves more rows.
	weak.isOutdated = function(r: any, idx: number, new: any, moves: { number }, total: number): boolean
		const pNode, pEval, pFrom = curNode, evalNode, weak.checkingFrom
		weak.checkingFrom = math.min(pFrom, moves[2])
		const first = if r[HEIGHT] == INF then E_SRC1 else SRC1
		const prefix = ((if idx == DIVERGED then new[1] else idx) - first) // 2
		local outdated, started, passes = false, 0, 0
		-- Not nil, because a failed computed tries again for a read from outside the graph.
		curNode, evalNode, openN = nil, CHECKING, openN + 1
		weak.openReads[openN] = r
		repeat
			if started > 0 and moves[#moves - 1] < total then
				-- Settling what `r` read moved more rows, and `r` can have read their positions at any point.
				table.insert(moves, total)
				table.insert(moves, started)
			end
			started, passes = epoch, passes + 1
			local k = 1
			for i = 1, moves[#moves - 1] do
				if i > moves[k] then
					k += 2
				end
				const s = if i <= prefix then r[first + 2 * i - 2] else new[i - prefix + 2]
				if s then
					const h, st, seen = s[HEIGHT], s[STAMP], moves[k + 1]
					const failure = if st == STALE or st == ERRORED then s.err else nil
					if
						h
						and st > liveMax
						and st ~= epoch
						and (if s[CHANGED] < 0 then -s[CHANGED] - 1 else s[CHANGED]) <= seen
						-- Trying a failed list again can move its rows every time.
						and (failure == nil or weak.hasNews(s, passes <= 2))
					then
						const ok, err = pcall(pull, s, false, true)
						if err == weak.yielded then
							weak.openReads[openN] = nil
							curNode, evalNode, openN, weak.checkingFrom = pNode, pEval, openN - 1, pFrom
							error(err, 0)
						elseif not ok and failure ~= nil and rawequal(err, failure) then
							-- `r` saw this same failure.
							continue
						end
					end
					if weak.changedAt(s) > seen then
						outdated = true
						break
					end
				end
			end
		until outdated or not weak.hasMoved(started)
		weak.openReads[openN] = nil
		curNode, evalNode, openN, weak.checkingFrom = pNode, pEval, openN - 1, pFrom
		return outdated
	end
	-- Whether `r`, which finished a run, has to run again because it read an old position.
	weak.sawOldPosition = function(r: any): boolean
		const mv = weak.moves
		const moves = if mv then mv[r] else nil
		if mv then
			mv[r] = nil
		end
		const isEff = r[HEIGHT] == INF
		const last = r[if isEff then E_NSRC else NSRC]
		const total = (last - (if isEff then E_SRC1 else SRC1)) // 2
		-- One that is marked already runs again anyway.
		if moves == nil or r[STAMP] == 0 or not r[if isEff then E_FN else FN] or total <= 0 then
			return false
		end
		for i = 1, #moves, 2 do
			moves[i] = math.min(moves[i], total)
		end
		const ok, outdated = pcall(weak.isOutdated, r, last, nil, moves, total)
		const mc: { [any]: number } = weak.moveCounts or setmetatable({}, weak.wk) :: any
		weak.moveCounts = mc
		const count = (mc[r] or 0) + 1
		mc[r] = count
		return (outdated or not ok) and count <= RERUN_LIMIT and r[if isEff then E_FN else FN] ~= nil
	end
	-- Runs the live readers again that saw an old position.
	weak.checkDue = function()
		const due = weak.due
		weak.due = {}
		for _, r in due do
			if weak.sawOldPosition(r) then
				markOne(r)
			end
		end
	end
end

-- Effects, stabilization & flush --------------------------------------------------------------------------------------

weak.runaway = function(e: any, ran: string)
	local fn = e[E_FN]
	if fn ~= nil then
		if fn == FN_PROP_TAG then
			fn = e.fn or e[7]
		end
		const s, l = (debug.info :: (any, string) -> (string, number))(fn, "sl")
		warn(`[Flux] an effect ({s}:{l}) {ran} in one flush and was disposed: does it write what it reads?`)
		disposeOne(e)
	end
end
-- vararg prevents Luau -O2 from inlining cold path into hot loop
const function requeue(e: any, ...: any)
	const n = (reruns[e] or 1) + 1
	if n > RERUN_LIMIT then
		weak.runaway(e, `ran {RERUN_LIMIT} times`)
	else
		reruns[e], anyReruns = n, true
		markOne(e)
		wakeIfPending()
	end
end
const execEffect: (e: any, isSync: boolean, isRetry: boolean?) -> (boolean, any) = (function(): (
	e: any,
	isSync: boolean,
	isRetry: boolean?
) -> (boolean, any)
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
		ctx: any,
		...: any
	)
		curNode, curIdx, curNew, curRun, evalNode, curOwner, ownerSet, curChildren =
			n, idx, new, run, ev, ow, set, sameList(ow, ch)
		pullSelfNode, livePull, ownExtra = ps, lp, set or ctx ~= nil
	end
	const function execEffect(e: any, isSync: boolean, isRetry: boolean?): (boolean, any)
		if not isSync then
			if fanoutSig ~= nil then
				materializeFanout()
			end
			const hMin = minQueuedH()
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
					and (sst ~= ERRORED or sh > hMin)
					and (s[OBSERVERS] or s[FN])
				then
					const settled, err = pcall(guarded, pullGraph, s)
					if not e[E_FN] then
						return true, nil
					elseif not settled then
						if err == weak.yielded then
							error(err, 0)
						end
						-- `e` can catch the failure, so its own read gets it.
						break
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
		const mark, pRunning, pSelf, pEffEpoch = abandoned, runningEffect, selfWritten, effEpoch
		curOwner, ownerSet = nil, false
		if not isSync then
			pullSelfNode, livePull = nil, false
			if hasEffOwned and ownedNodes ~= nil and ownedNodes[e] ~= nil then
				disposeChildren(e, nil, false)
				if not e[E_FN] or e[STAMP] ~= 0 then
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
			effEpoch = if liveMax == LIVE_MAX_IDLE and not slowCommit then epoch else -1
		end
		orderedReader, ownExtra, runningEffect, selfWritten, curNode, curIdx, curNew, curRun, curChildren =
			NO_READER,
			hasContexts and currentContext() ~= nil,
			if isSync then noEffect else e,
			nil,
			e,
			E_SRC1,
			nil,
			-1,
			nil
		local ok: boolean, err: any
		if isSync and pEval == nil and pOwner == nil and not flushing then
			ok, err = weak.callOutside(e, e[E_FN], nil)
		else
			ok, err = pcall(e[E_FN])
			checkKept(mark)
		end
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
			const fn = e[E_FN]
			e[E_FN] = nil
			if hasEffOwned and ownedNodes ~= nil and ownedNodes[e] ~= nil then
				disposeChildren(e, nil, true)
			end
			if weak.outdated == e and fn and not isRetry then
				-- It may only have failed because of an old position.
				weak.outdated, e[E_FN] = nil, fn
				clearRange(e, E_SRC1, idx - 1)
				return execEffect(e, true, true)
			end
			return false, err
		end
		if wasSelf or selfWritten == nil or isSync then
			selfWritten = pSelf
		end
		if isSync then
			restoreExec(pNode, pIdx, pNew, pRun, pEval, pOwner, pSet, pCh, pPullSelf, pLivePull, pCtx)
			if
				not e[E_FN]
				or (idx == E_SRC1 and newList == nil and (not hasEffOwned or ownedNodes == nil or ownedNodes[e] == nil))
			then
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
				reap(e, idx)
			end
		end
		maybeFlushPrunes()
		return true, if isSync then e else nil
	end
	return execEffect
end)()

const function notifySelSig(s: any, val: boolean, ep: number, q: { any }, qt: number, ...: any): number
	if s ~= nil then
		const obs = s[OBSERVERS]
		if obs ~= nil and s[VALUE] ~= val then
			s[VALUE], s[SIG_CHANGED] = val, ep
			if obs ~= false then
				const isNum = type(obs) == "number"
				for i = SIG_OBS1, if isNum then obs + SIG_OBS0 else SIG_OBS1 do
					const o = if isNum then s[i] else obs
					if o[STAMP] ~= 0 then
						o[STAMP] = 0
						if o[HEIGHT] == INF then
							qt += 1
							q[qt] = o
						else
							queueTail = qt
							insert(o)
							qt = queueTail
						end
					end
				end
			end
		end
	end
	return qt
end

const flush: () -> (), flushFrame: () -> () = (function(): (() -> (), () -> ())
	const GUARD_PASSES, dispatchContext, coRunning = 32, Context._internal.dispatchFrom, coroutine.running
	local passes, counted, compRunActive = 0, 0, false
	const cycles: { [any]: number }, compRuns = {}, weak.compRuns
	local bindActive: any = nil
	local drainEffects: () -> ()
	local stabilize: (inDrain: boolean?) -> ()

	const function reconcileEffectDeps(e: any, idx: number, last: number)
		if idx > last and not hasHooks and e[E_FN] then
			-- An append-only run has no previous edges to detach.
			while last < idx do
				const s = e[last]
				if not s[HEIGHT] then
					if fanoutSig == s then
						materializeFanout()
					end
					const obs = s[OBSERVERS]
					if obs == false then
						s[OBSERVERS], e[last + 1] = e, 1
					elseif obs ~= nil then
						if type(obs) ~= "number" then
							s[OBSERVERS], s[SIG_OBS1], s[SIG_OBS1 + 1], e[last + 1] = 2, obs, e, 2
							if obs[HEIGHT] ~= INF then
								markCompSig(s)
							end
						else
							const n = obs + 1
							s[OBSERVERS], s[n + SIG_OBS0], e[last + 1] = n, e, n
						end
					else
						e[last + 1] = 0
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
			reap(e, idx)
		end
	end

	const function refreshSlowPost()
		slowPost = weak.liveCompEquals > 0
			or hasSigEquals
			or hasHooks
			or hasDestroys
			or hasEffContext
			or hasCompOwned
			or hasEffOwned
	end
	const function recheckPostEffects(...: any)
		if hasHooks or hasDestroys or hasEffContext then
			weak.recheckWeak()
			refreshSlowPost()
		end
	end
	const function drainSingleEffect()
		const e = queue[queueHead]
		queue[queueHead], queueHead, queueTail = nil, 1, 0
		const fn: (() -> ())? = e[E_FN]
		if e[STAMP] == 0 and fn then
			curNew, curChildren, effEpoch = nil, nil, if not slowCommit then epoch else -1
			e[STAMP], curRun, runningEffect, curNode, curIdx, orderedReader = INF, -1, e, e, E_SRC1, e
			fn()
			const idx, last = curIdx, e[E_NSRC]
			if selfWritten ~= nil and selfWritten == e then
				selfWritten = nil
				if e[E_FN] then
					requeue(e)
				end
			end
			if idx ~= last then
				reconcileEffectDeps(e, idx, last)
			end
			orderedReader, curNode, curIdx, runningEffect = NO_READER, nil, IDLE_IDX, noEffect
		end
		if anyReruns and weak.due[1] ~= nil then
			weak.checkDue()
		end
		if sparseMin ~= INF then
			stabilize(true)
		end
		if queueHead <= queueTail or fanoutSig ~= nil then
			drainEffects()
		elseif slowPost then
			recheckPostEffects()
		end
	end

	do
		const singleW = weak.singleW
		local hasDeferred = false
		-- vararg prevents Luau -O2 from inlining cold path into hot loop
		const function checkCompRun(node: any, ...: any)
			compRunActive, anyReruns = true, true
			const cn = (compRuns[node] or 0) + 1
			compRuns[node] = cn
			if cn > RERUN_LIMIT then
				curNode, curIdx, curNew, evalNode = node, node[NSRC], nil, node
				error("Flux detected a cyclic or unstable computed during flush", 0)
			end
		end
		const function returnBucket(b: { any }, ...: any)
			b[1] = 2
			const bpLen = weak.bpLen
			if bpLen < 64 then
				weak.bpLen = bpLen + 1
				weak.bucketPool[bpLen + 1] = b
				if bpLen >= 32 then
					anyReruns = true
				end
			end
		end
		const function reconcileComputed(node: any, idx: number, last: number, newList: any): boolean
			if not node[FN] then
				node[VALUE] = nil
				reap(node, idx)
				return false
			end
			reconcile(node, NSRC, last, if newList then newList[1] else idx, newList, node[OBSERVERS] ~= false)
			return node[FN] ~= nil
		end
		-- A deferred source can outlive a drain. Cleared inline at end of stabilize with zero syncSlow when resolved.
		local deferredList: { any } = setmetatable({}, weak.weakV) :: any
		local deferredN, deferredCap = 0, 0
		const function deferOrCheckObs(node: any, obs0: any, isSingle: any, ...: any): boolean
			local dn = deferredN
			if isSingle then
				obs0[SEEN], node[STAMP] = DEFER_OBS, DEFERRED
				deferredList[dn + 1], deferredList[dn + 2], deferredN = obs0, node, dn + 2
				return false
			end
			const n = obs0[1]
			for i = OBS1 + 1, n do
				const o = obs0[i]
				const ost = o[STAMP]
				if (ost ~= 0 and ost ~= DEFERRED) or o[HEIGHT] == INF then
					return true
				end
			end
			for i = OBS1, n do
				const o = obs0[i]
				o[SEEN] = DEFER_OBS
				dn += 1
				deferredList[dn] = o
			end
			node[STAMP] = DEFERRED
			dn += 1
			deferredList[dn], deferredN = node, dn
			return false
		end
		const function clearDeferred()
			const n, list = deferredN, deferredList
			if n > deferredCap then
				deferredCap = n
			end
			local w = 0
			for i = 1, n do
				const d = list[i]
				list[i] = nil
				if d ~= nil then
					if d[SEEN] == DEFER_OBS then
						d[SEEN] = 0
					end
					if d[STAMP] == DEFERRED and (w == 0 or list[w] ~= d) then
						w += 1
						list[w] = d
					end
				end
			end
			if w == 0 and deferredCap > 256 then
				deferredList, deferredCap = setmetatable({}, weak.weakV) :: any, 0
			end
			const nowDef = w > 0
			deferredN = w
			if nowDef ~= hasDeferred then
				hasDeferred = nowDef
				if nowDef then
					checkHeap = true
				end
				syncSlow()
			end
		end
		weak.clearDeferred = clearDeferred

		const function checkObsDeferred(node: any): boolean
			const obs0 = node[OBSERVERS]
			if not obs0 then
				return false
			end
			const oh0 = obs0[HEIGHT]
			const o1 = if oh0 then obs0 else obs0[OBS1]
			const st1 = o1[STAMP]
			return (st1 ~= 0 and st1 ~= DEFERRED) or o1[HEIGHT] == INF or deferOrCheckObs(node, obs0, oh0)
		end
		const function disposeCompOwned(node: any, ...: any): boolean
			if ownedNodes ~= nil and ownedNodes[node] ~= nil then
				curNode = nil
				disposeChildren(node, node[VALUE], false)
				-- A cleanup can destroy the last reader or pull this node early.
				return node[FN] ~= nil and node[OBSERVERS] ~= false and node[STAMP] == 0
			end
			return true
		end
		const oneSrcEnd = SRC1 + 2
		const function stabilizeReconcile(node: any, idx: number, last: number): boolean
			const newList = curNew
			curIdx, curNew = last, nil
			if not slowCommit and node[FN] then
				if newList and not hasHooks and newList[2] == 3 then
					const swapIdx = newList[1]
					const oldS, s = node[swapIdx], newList[3]
					if
						swapIdx + 2 == last
						and oldS[OBSERVERS] == node
						and oldS[NSRC] == oneSrcEnd
						and s[OBSERVERS] == false
						and s[NSRC] == oneSrcEnd
						and s[STAMP] == epoch
					then
						const oldSt, sig = oldS[STAMP], s[SRC1]
						if
							oldSt < 0
							and oldSt ~= ERRORED
							and sig == oldS[SRC1]
							and not sig[HEIGHT]
							and fanoutSig ~= sig
						then
							const jb, sigObs = oldS[SRC1 + 1], sig[OBSERVERS]
							if sigObs == oldS then
								sig[OBSERVERS], s[SRC1 + 1] = s, 1
							elseif type(sigObs) == "number" and sig[jb + SIG_OBS0] == oldS then
								sig[jb + SIG_OBS0], s[SRC1 + 1] = s, jb
							else
								s[SRC1 + 1] = subscribe(sig, s)
								unsubscribe(sig, oldS, jb)
							end
							newList[3], freeNew = nil, newList
							if oldSt == DEFERRED then
								oldS[STAMP] = 0
							else
								epoch += 1
								oldS[STAMP] = epoch - 1
							end
							s[HEIGHT], s[OBSERVERS], s[STAMP], oldS[OBSERVERS], orderedReader =
								1, node, 1 + LIVE_BASE, false, NO_READER
							const ch = oldS[CHANGED]
							if ch >= 0 then
								oldS[CHANGED] = -ch - 1
								weak.trackDefer(oldS)
							end
							node[swapIdx], node[swapIdx + 1] = s, OBS1
							return true
						end
					end
				end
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
			return true
		end

		-- vararg prevents Luau -O2 from inlining cold path into hot loop
		const function stillReady(node: any, h: number, ...: any): boolean
			if weak.relaxLate then
				if isLiveNode(node) then
					relaxHeight(node)
				elseif node[OBSERVERS] == false then
					node[HEIGHT] = 1
				end
			end
			if node[STAMP] ~= 0 then
				return false
			elseif not isLiveNode(node) then
				return false
			elseif node[HEIGHT] ~= h then
				pushSparse(node, node[HEIGHT])
				return false
			end
			return true
		end

		const function stabilizeEqSlow(node: any, new: any, old: any, ...: any): boolean
			curNode, evalNode = nil, node
			const same = new == old
			evalNode = nil
			return not same and node[FN] ~= nil
		end
		const function stabilizeEqFallback(node: any, new: any, old: any, ...: any): boolean
			const nt = type(new)
			if nt == "number" then
				return bothNaN(new, old)
			end
			return (nt == "userdata" or (nt == "table" and getmetatable(new :: any) ~= nil))
				and not stabilizeEqSlow(node, new, old)
		end
		const function sameStabilizeVal(node: any, new: any, old: any): boolean
			if type(new) == "number" then
				return new == old or (new ~= new and stabilizeEqFallback(node, new, old))
			end
			return rawequal(new, old) or stabilizeEqFallback(node, new, old)
		end
		const function stabilizeChangedSlow(node: any, new: any, old: any, ...: any): boolean
			curNode, evalNode = nil, node
			const changed = weak.changedSlow(node, new, old, false)
			evalNode = nil
			return changed and node[FN] ~= nil
		end
		const function evacuateWave(
			drainW: { any },
			from: number,
			drainEnd: number,
			nextW: { any },
			nextLen: number,
			nextH: number
		)
			for rem = from, drainEnd do
				const w = drainW[rem]
				drainW[rem] = nil
				if w ~= nil then
					pushSparse(w, w[HEIGHT])
				end
			end
			for rem = 1, nextLen do
				pushSparse(nextW[rem], nextH)
				nextW[rem] = nil
			end
		end
		const function notifyNestedObs(node: any, ...: any)
			curNode = nil
			if epoch ~= outerEpoch then
				weak.scanOuterEffects(node, nil, true)
			end
			const obs = node[OBSERVERS]
			if obs then
				notifyObservers(obs, node)
			end
		end
		const function postStabilizeSlow()
			if weak.liveCompEquals > 0 and (weak.eqComps == nil or next(weak.eqComps) == nil) then
				weak.liveCompEquals, slowCommit = 0, nFailed > 0
			end
			if hasSigEquals and (weak.eqSigs == nil or next(weak.eqSigs) == nil) then
				weak.liveSigEquals, hasSigEquals = 0, false
			end
			if hasHooks or hasDestroys or hasEffContext then
				weak.recheckWeak()
			end
			if deferredN > 0 then
				clearDeferred()
			end
			if checkHeap then
				-- Unowned failed memos can disappear from the weak table without calling unfail.
				if nFailed > 0 and (weak.failed == nil or next(weak.failed) == nil) then
					nFailed, slowCommit = 0, weak.liveCompEquals > 0
				end
				checkHeap = hasDeferred or nFailed > 0
			end
			if (hasCompOwned or hasEffOwned) and (ownedNodes == nil or next(ownedNodes) == nil) then
				hasCompOwned, hasEffOwned = false, false
			end
			refreshSlowPost()
			syncSlow()
		end

		const function finishStabilizePost(inDrain: boolean?)
			if anyReruns and weak.due[1] ~= nil then
				weak.checkDue()
				if waveH ~= INF or sparseMin ~= INF then
					stabilize(inDrain)
					return
				end
			end
			weak.relaxLate = false
			postStabilizeSlow()
			if not inDrain and (queueHead <= queueTail or fanoutSig ~= nil) then
				drainEffects()
			end
		end

		stabilize = function(inDrain: boolean?)
			const neg1, src1 = -1, SRC1
			local maxSeenH = 0
			if nestedRunning ~= 0 and not checkHeap then
				checkHeap = true
				syncSlow()
			end
			if waveLen == 1 and waveH < sparseMin and not stabFlags then
				-- Ultra-fast 1-node direct chain path (handles single-chain + 1-sparse-tail graphs like unstable & triangle).
				local node = waveA[1]
				waveA[1] = nil
				local h = waveH
				waveH, waveLen = INF, 0
				local lMax, noDefer = h + LIVE_BASE, not hasDeferMarked
				liveMax = lMax
				while true do
					local chained = false
					repeat
						local ord = node
						if not noDefer then
							if node[CHANGED] < 0 and not checkObsDeferred(node) then
								break
							end
							if node[SEEN] == DEFER_OBS then
								node[SEEN], ord = 0, NO_READER
							end
						end
						node[STAMP], curRun, curNode, curIdx, orderedReader = lMax, neg1, node, src1, ord
						const old = node[VALUE]
						const new = node[FN](old)
						const idx, last = curIdx, node[NSRC]
						if idx ~= last then
							if not stabilizeReconcile(node, idx, last) then
								break
							end
							noDefer = not hasDeferMarked
						end
						if type(new) == "number" then
							if new == old or (new ~= new and bothNaN(new, old)) then
								break
							end
						elseif rawequal(new, old) or stabilizeEqFallback(node, new, old) then
							break
						end
						node[VALUE], node[CHANGED] = new, if noDefer or node[CHANGED] >= 0 then epoch else -epoch - 1
						const obs = node[OBSERVERS]
						if obs then
							const oh = obs[HEIGHT]
							if oh then
								if obs[STAMP] ~= 0 then
									if oh == INF then
										obs[STAMP] = 0
										const t = queueTail + 1
										queueTail, queue[t] = t, obs
									elseif
										oh == h + 1
										and sparseMin > oh
										and not stabFlags
										and (noDefer or obs[CHANGED] >= 0)
									then
										h = oh
										lMax = oh + LIVE_BASE
										liveMax, node, chained = lMax, obs, true
									else
										obs[STAMP] = 0
										pushSparse(obs, oh)
									end
								end
							else
								const nextH = h + 1
								local nLen, qTail = 0, queueTail
								const wA, q = waveA, queue
								for k = OBS1, obs[1] do
									const o = obs[k]
									if o[STAMP] ~= 0 then
										o[STAMP] = 0
										const oH = o[HEIGHT]
										if oH == nextH then
											nLen += 1
											wA[nLen] = o
										elseif oH == INF then
											qTail += 1
											q[qTail] = o
										else
											pushSparse(o, oH)
										end
									end
								end
								queueTail = qTail
								if
									nLen == 1
									and sparseMin > nextH
									and not stabFlags
									and (noDefer or wA[1][CHANGED] >= 0)
								then
									const only = wA[1]
									wA[1], h = nil, nextH
									lMax = nextH + LIVE_BASE
									liveMax, node, chained = lMax, only, true
								elseif nLen > 0 then
									if nLen > 256 and nLen > weak.waveCap then
										weak.waveCap = nLen
										if nLen > 16384 then
											anyReruns = true
										end
									end
									waveH, waveLen = nextH, nLen
								end
							end
						end
					until true
					if chained then
						continue
					end
					if waveH == INF and sparseMin == sparseMax and not stabFlags then
						const nx = heap[sparseMin]
						if nx and nx[HEIGHT] then
							h, heap[sparseMin], sparseMin, sparseMax = sparseMin, false, INF, 0
							lMax = h + LIVE_BASE
							liveMax, node = lMax, nx
							continue
						end
					end
					break
				end
				maxSeenH = h
			end

			if waveH ~= INF or sparseMin ~= INF then
				const hp, q = heap, queue
				local curW, nextW = waveA, waveB
				local curLen, wH = waveLen, waveH
				waveLen, waveH = 0, INF
				local nextLen = 0
				curNew, curChildren = nil, nil

				while true do
					local h: number
					local slot: any = false
					if wH < sparseMin then
						h = wH
					else
						h = sparseMin
						if h == INF then
							break
						end
						slot = hp[h]
						hp[h] = false
						if h == sparseMax then
							sparseMin, sparseMax = INF, 0
						else
							local sm = h + 1
							const sMax = sparseMax
							while sm <= sMax and not hp[sm] do
								sm += 1
							end
							sparseMin = if sm <= sMax then sm else INF
						end
						if h ~= wH and not slot then
							continue
						end
					end

					local drainW: { any }, drainStart: number, drainEnd: number
					local returnHb: { any }? = nil
					if h == wH then
						if slot then
							if slot[HEIGHT] then
								curLen += 1
								curW[curLen] = slot
							else
								for k = 3, slot[1] do
									curLen += 1
									curW[curLen] = slot[k]
									slot[k] = nil
								end
								returnBucket(slot)
							end
						end
						drainW, drainStart, drainEnd = curW, 1, curLen
						if curLen > 256 and curLen > weak.waveCap then
							weak.waveCap = curLen
							if curLen > 16384 then
								anyReruns = true
							end
						end
						curLen, wH = 0, INF
					elseif slot[HEIGHT] then
						singleW[1] = slot
						drainW, drainStart, drainEnd = singleW, 1, 1
					else
						drainW, drainStart, drainEnd, returnHb = slot, 3, slot[1], slot
						weak.activeBucket = slot
					end

					const revisited = h <= maxSeenH
					if h > maxSeenH then
						maxSeenH = h
					end
					const lMax, nextH = h + LIVE_BASE, h + 1
					liveMax = lMax
					local i = drainStart

					if not stabFlags and not revisited then
						local done, hd = true, hasDeferMarked
						for cur = i, drainEnd do
							const node = drainW[cur]
							drainW[cur] = nil
							while true do
								local ord = node
								if hd then
									if node[CHANGED] < 0 and not checkObsDeferred(node) then
										break
									end
									if node[SEEN] == DEFER_OBS then
										node[SEEN], ord = 0, NO_READER
									end
								end
								node[STAMP], curRun, curNode, curIdx, orderedReader = lMax, neg1, node, src1, ord
								const old = node[VALUE]
								const new = node[FN](old)
								const idx, last = curIdx, node[NSRC]
								if idx ~= last then
									if not stabilizeReconcile(node, idx, last) then
										break
									end
									hd = hasDeferMarked
								end
								if type(new) == "number" then
									if new == old or (new ~= new and bothNaN(new, old)) then
										break
									end
								elseif rawequal(new, old) or stabilizeEqFallback(node, new, old) then
									break
								end
								node[VALUE], node[CHANGED] = new, if hd and node[CHANGED] < 0 then -epoch - 1 else epoch
								const obs = node[OBSERVERS]
								if obs then
									const oh = obs[HEIGHT]
									if oh then
										if obs[STAMP] ~= 0 then
											obs[STAMP] = 0
											if oh == INF then
												const t = queueTail + 1
												queueTail, q[t] = t, obs
											elseif oh == nextH then
												nextLen += 1
												nextW[nextLen] = obs
											else
												pushSparse(obs, oh)
											end
										end
									else
										local nLen = nextLen
										for k = OBS1, obs[1] do
											const o = obs[k]
											if o[STAMP] ~= 0 then
												o[STAMP] = 0
												const oH = o[HEIGHT]
												if oH == nextH then
													nLen += 1
													nextW[nLen] = o
												elseif oH == INF then
													const t = queueTail + 1
													queueTail, q[t] = t, o
												else
													pushSparse(o, oH)
												end
											end
										end
										nextLen = nLen
									end
								end
								break
							end
							if stabFlags then
								i, done = cur + 1, false
								break
							end
						end
						if done then
							i = drainEnd + 1
						end
					end

					if i <= drainEnd then
						if stabFlags and sparseMin < h then
							evacuateWave(drainW, i, drainEnd, nextW, nextLen, nextH)
							nextLen, i = 0, drainEnd + 1
						end
						const isRev = revisited
						while i <= drainEnd do
							const node = drainW[i]
							drainW[i] = nil
							i += 1
							while true do
								local ord = node
								if checkHeap then
									if not stillReady(node, h) then
										break
									end
									ord = NO_READER
									if anyReruns then
										const mv = weak.moves
										if mv ~= nil then
											mv[node] = nil
										end
									end
								end
								if hasCompOwned and not disposeCompOwned(node) then
									break
								end
								if hasDeferMarked then
									if node[CHANGED] < 0 and not checkObsDeferred(node) then
										break
									end
									if node[SEEN] == DEFER_OBS then
										node[SEEN], ord = 0, NO_READER
									end
								end
								if isRev then
									checkCompRun(node)
								end
								node[STAMP], curRun, curNode, curIdx, orderedReader = lMax, neg1, node, src1, ord
								const old = node[VALUE]
								const new = node[FN](old)
								const idx, last = curIdx, node[NSRC]
								if idx ~= last and not stabilizeReconcile(node, idx, last) then
									break
								end
								if slowCommit then
									if not stabilizeChangedSlow(node, new, old) then
										break
									end
								else
									if sameStabilizeVal(node, new, old) then
										break
									end
								end
								node[VALUE], node[CHANGED] =
									new, if hasDeferMarked and node[CHANGED] < 0 then -epoch - 1 else epoch
								if nestedRunning ~= 0 then
									notifyNestedObs(node)
									break
								end
								const obs = node[OBSERVERS]
								if obs then
									const oh = obs[HEIGHT]
									if oh then
										if obs[STAMP] ~= 0 then
											obs[STAMP] = 0
											if oh == INF then
												const t = queueTail + 1
												queueTail, q[t] = t, obs
											elseif oh == nextH then
												nextLen += 1
												nextW[nextLen] = obs
											else
												pushSparse(obs, oh)
											end
										end
									else
										for k = OBS1, obs[1] do
											const o = obs[k]
											if o[STAMP] ~= 0 then
												o[STAMP] = 0
												const oH = o[HEIGHT]
												if oH == nextH then
													nextLen += 1
													nextW[nextLen] = o
												elseif oH == INF then
													const t = queueTail + 1
													queueTail, q[t] = t, o
												else
													pushSparse(o, oH)
												end
											end
										end
									end
								end
								break
							end
							if stabFlags and i <= drainEnd and sparseMin < h then
								evacuateWave(drainW, i, drainEnd, nextW, nextLen, nextH)
								nextLen = 0
								break
							end
						end
					end

					if returnHb then
						weak.activeBucket = nil
						returnBucket(returnHb)
					end

					if nextLen > 0 then
						if nextLen > 256 and nextLen > weak.waveCap then
							weak.waveCap = nextLen
							if nextLen > 16384 then
								anyReruns = true
							end
						end
						if wH == INF then
							curW, nextW = nextW, curW
							curLen, nextLen, wH = nextLen, 0, nextH
						elseif wH == nextH then
							for k = 1, nextLen do
								curLen += 1
								curW[curLen] = nextW[k]
								nextW[k] = nil
							end
							nextLen = 0
						else
							for k = 1, nextLen do
								pushSparse(nextW[k], nextH)
								nextW[k] = nil
							end
							nextLen = 0
						end
					end
				end

				waveA, waveB = curW, nextW
			end

			orderedReader, curNode, curIdx, sparseMin, sparseMax, liveMax =
				NO_READER, nil, IDLE_IDX, INF, 0, LIVE_MAX_IDLE
			if deferredN > 0 then
				clearDeferred()
			end
			if checkHeap or slowPost then
				finishStabilizePost(inDrain)
				return
			end
			if not inDrain then
				if queueHead == queueTail and fanoutSig == nil and not slowDrain then
					const e = queue[queueHead]
					queue[queueHead], queueHead, queueTail = nil, 1, 0
					const fn: (() -> ())? = e[E_FN]
					if e[STAMP] == 0 and fn then
						curNew, curChildren, effEpoch = nil, nil, if not slowCommit then epoch else -1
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
						orderedReader, curNode, curIdx, runningEffect = NO_READER, nil, IDLE_IDX, noEffect
					end
					if anyReruns and weak.due[1] ~= nil then
						weak.checkDue()
					end
					if sparseMin ~= INF then
						stabilize(true)
					end
					if queueHead <= queueTail or fanoutSig ~= nil then
						drainEffects()
					end
				elseif
					queueHead == queueTail
					and fanoutSig == nil
					and not hasEffContext
					and not hasEffOwned
					and not checkHeap
					and type(queue[queueHead][E_FN]) == "function"
					and queue[queueHead].sel == nil
				then
					drainSingleEffect()
				elseif queueHead <= queueTail or fanoutSig ~= nil then
					drainEffects()
				end
			end
		end
	end

	const function guard(tail: number)
		for i = math.max(queueHead, counted + 1), tail do
			const e = queue[i]
			if e[STAMP] == 0 and e[E_FN] then
				const n = (cycles[e] or 0) + 1
				if n > RERUN_LIMIT then
					weak.runaway(e, "kept re-running")
				else
					cycles[e] = n
				end
			end
		end
		counted, anyReruns = tail, true
	end
	const function settleFnBind(
		e: any,
		target: any,
		userFn: any,
		ref: any,
		prop: string,
		prevVal: any,
		nextVal: any,
		compact: boolean
	)
		const idx, last = curIdx, e[E_NSRC]
		if selfWritten == e then
			selfWritten = nil
			if e[E_FN] then
				requeue(e)
			end
		end
		const hasOwn = hasEffOwned and ownedNodes ~= nil and ownedNodes[e] ~= nil
		local isCompact = compact
		if idx ~= last or curNew ~= nil or (isCompact and hasOwn) then
			if isCompact and e[E_FN] ~= nil then
				e.fn, e.ref, e.prop, e.val = userFn, ref, prop, prevVal
				e[7], e[8], e[9], e[10], e[11] = nil, nil, nil, nil, nil
				isCompact = false
			end
			if idx ~= last or curNew ~= nil then
				reconcileEffectDeps(e, idx, last)
			end
		elseif e[E_FN] == nil and hasOwn then
			runningEffect = noEffect
			disposeChildren(e, nil, true)
		end
		if e[E_FN] ~= nil and nextVal ~= prevVal and not bothNaN(nextVal, prevVal) then
			if isCompact then
				e[10] = nextVal
			else
				e.val = nextVal
			end
			orderedReader, curNode, runningEffect, bindActive = NO_READER, nil, noEffect, e
			writeTarget(target, prop, nextVal, e.attr)
			bindActive = nil
		end
	end
	const function runFastBind(e: any, fn: any): boolean
		if fn == PROP_TAG then
			e[STAMP] = INF
			const target = resolveTarget(e[7])
			if target == nil then
				const s = e[E_SRC1]
				e[E_FN], e[E_NSRC], e[E_SRC1], e[7] = nil, DISPOSED_NSRC, nil, nil
				if s and s ~= TOMB then
					unsubscribe(s, e, e[E_SRC1 + 1])
				end
				return false
			end
			const s = e[E_SRC1]
			if s == TOMB then
				return false
			end
			if s[HEIGHT] and s[STAMP] == ERRORED then
				curNode, curIdx = e, e[E_NSRC]
				error(s.err, 0)
			end
			orderedReader, curNode, runningEffect, bindActive = NO_READER, nil, noEffect, e
			writeTarget(target, e[8], s[VALUE], e[9])
			bindActive = nil
			return sparseMin ~= INF
		elseif fn == FN_PROP_TAG then
			e[STAMP] = INF
			const compact = e.fn == nil
			const ref = if compact then e[8] else e.ref
			const target = resolveTarget(ref)
			if target == nil then
				if compact and not (hasEffOwned and ownedNodes ~= nil and ownedNodes[e] ~= nil) then
					const s = e[E_SRC1]
					e[E_FN], e[E_NSRC], e[E_SRC1], e[7], e[8], e[10] = nil, DISPOSED_NSRC, nil, nil, nil, nil
					if s and s ~= TOMB then
						unsubscribe(s, e, e[E_SRC1 + 1])
					end
					return false
				end
				disposeOne(e)
				return false
			end
			if hasEffOwned and ownedNodes ~= nil and ownedNodes[e] ~= nil then
				runningEffect = noEffect
				disposeChildren(e, nil, false)
				if not e[E_FN] then
					return sparseMin ~= INF
				end
			end
			const userFn, prop, prevVal =
				if compact then e[7] else e.fn, if compact then e[9] else e.prop, if compact then e[10] else e.val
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
			settleFnBind(e, target, userFn, ref, prop, prevVal, nextVal, compact)
			return sparseMin ~= INF
		end
		return false
	end
	const function isPrimSelKey(v: any): boolean
		const t = type(v)
		return (t == "number" and v == v) or t == "string" or t == "boolean" or v == nil
	end
	const function expandFastSelector(e: any, resetQueue: boolean): boolean
		const sel, rawSrc = e.sel, e[E_SRC1]
		if
			sel == nil
			or sel[7] ~= 0
			or rawSrc == nil
			or rawSrc == TOMB
			or rawSrc[HEIGHT]
			or rawSrc[OBSERVERS] == nil
		then
			return false
		end
		const value, prev = rawSrc[VALUE], sel[3]
		const unchanged = rawequal(prev, value)
		if not unchanged and not (isPrimSelKey(prev) and isPrimSelKey(value)) then
			return false
		elseif unchanged or sel[5] <= 0 then
			e[STAMP], sel[3] = INF, value
			if resetQueue then
				queue[queueHead], queueHead, queueTail = nil, 1, 0
			end
			return true
		end
		const nodes, nilKey = sel[2], sel[6]
		const off, on = nodes[if prev == nil then nilKey else prev], nodes[if value == nil then nilKey else value]
		e[STAMP], sel[3] = INF, value
		const ep, q = epoch + 1, queue
		epoch = ep
		if resetQueue then
			q[queueHead] = nil
		end
		const qt = notifySelSig(on, true, ep, q, notifySelSig(off, false, ep, q, if resetQueue then 0 else queueTail))
		if resetQueue then
			queueHead, queueTail = 1, qt
		else
			queueTail = qt
		end
		return true
	end
	-- vararg prevents Luau -O2 from inlining cold path into hot loop
	const function drainEffectsSlow(q: { any }, start: number, tail: number, ...: any)
		orderedReader, curNode, runningEffect = NO_READER, nil, noEffect
		for i = start, tail do
			const e = q[i]
			queueHead = i + 1
			local fn: any = e[E_FN]
			if e[STAMP] ~= 0 or not fn then
				continue
			end
			if fn == PROP_TAG or fn == FN_PROP_TAG then
				if runFastBind(e, fn) then
					break
				end
				orderedReader, curNode, runningEffect = NO_READER, nil, noEffect
				continue
			end
			if
				e.sel ~= nil
				and not (hasEffOwned and ownedNodes ~= nil and ownedNodes[e] ~= nil)
				and nestedRunning == 0
				and evalNode == nil
				and expandFastSelector(e, false)
			then
				if sparseMin ~= INF then
					break
				end
				continue
			end
			if hasEffOwned and ownedNodes ~= nil and ownedNodes[e] ~= nil then
				runningEffect = noEffect
				disposeChildren(e, nil, false)
				fn = e[E_FN]
				if not fn or e[STAMP] ~= 0 then
					if sparseMin ~= INF then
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
			if selfWritten ~= nil and selfWritten == e then
				selfWritten = nil
				if e[E_FN] then
					requeue(e)
				end
			end
			if idx ~= last then
				reconcileEffectDeps(e, idx, last)
			end
			orderedReader, curNode, runningEffect = NO_READER, nil, noEffect
			if sparseMin ~= INF then
				break
			end
		end
	end
	function drainEffects()
		while true do
			if fanoutSig ~= nil then
				materializeFanout()
			end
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
			if not slowDrain then
				const inf, neg1, eSrc1 = INF, -1, E_SRC1
				for i = qh, tail do
					const e = q[i]
					queueHead = i + 1
					if e[STAMP] ~= 0 then
						continue
					end
					const fn: (() -> ())? = e[E_FN]
					if not fn then
						continue
					end
					e[STAMP], curRun, runningEffect, curNode, curIdx, orderedReader = inf, neg1, e, e, eSrc1, e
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
					if sparseMin ~= INF then
						break
					end
					if slowDrain then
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
					queue = table.create(16)
				elseif queueTail <= 4 then
					q[1], q[2], q[3], q[4] = nil, nil, nil, nil
				else
					table.clear(q)
				end
				queueHead, queueTail, counted = 1, 0, 0
				if anyReruns and weak.due[1] ~= nil then
					weak.checkDue()
				end
				if sparseMin ~= INF then
					stabilize(true)
				elseif queueTail == 0 and fanoutSig == nil then
					break
				end
			elseif sparseMin ~= INF then
				stabilize(true)
			end
		end
		if slowPost then
			recheckPostEffects()
		end
	end
	const function drain()
		const fs = fanoutSig
		if fs ~= nil and waveH == INF and sparseMin == INF and queueHead > queueTail and not slowDrain then
			const n = fs[OBSERVERS]
			if type(n) == "number" then
				const stop, neg1, eSrc1 = n + SIG_OBS0, -1, E_SRC1
				curNew, curChildren, effEpoch = nil, nil, if not slowCommit then epoch else -1
				for i = SIG_OBS1, stop do
					const e = fs[i]
					const fn: (() -> ())? = e[E_FN]
					if fn then
						fanoutStart = i + 1
						curRun, runningEffect, curNode, curIdx, orderedReader = neg1, e, e, eSrc1, e
						fn()
						if curIdx ~= e[E_NSRC] or orderedReader ~= e then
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
							if fanoutSig ~= fs or sparseMin ~= INF or queueHead <= queueTail or slowDrain then
								if fanoutSig == fs then
									materializeFanout()
								end
								break
							end
						end
					end
				end
				if fanoutSig == fs then
					fanoutSig, fanoutStart = nil, SIG_OBS1
				end
				orderedReader, curNode, curIdx, runningEffect = NO_READER, nil, IDLE_IDX, noEffect
				if sparseMin == INF and queueHead > queueTail and fanoutSig == nil then
					if slowPost then
						recheckPostEffects()
					end
					return
				end
			else
				fanoutSig, fanoutStart = nil, SIG_OBS1
			end
		elseif fs ~= nil then
			materializeFanout()
		end
		if waveH ~= INF or sparseMin ~= INF then
			stabilize(true)
		end
		if queueHead <= queueTail or fanoutSig ~= nil then
			drainEffects()
		end
	end
	local rawError: any = nil
	const function drainTraceback(err: any): any
		rawError = err
		return traceback(err)
	end
	-- A yield skips the cleanup that an error unwinding through the graph would run, so put back what it would have.
	const function settleYield(err: any, host: any)
		weak.pruneDefer, hookDepth = 0, 0
		if fanoutSig ~= nil then
			materializeFanout()
		end
		if waveH ~= INF or weak.activeBucket ~= nil or liveMax ~= LIVE_MAX_IDLE then
			salvageWaveToHeap()
		end
		if host then
			-- A property function yielded on its first run, before its binding existed. Blame what was creating it.
			curNode, evalNode, curNew, runningEffect = nil, nil, nil, noEffect
			if host ~= true and host[HEIGHT] == INF then
				runningEffect = host
			elseif host ~= true then
				evalNode, curIdx = host, weak.nextSource(host, SRC1)
			end
		end
		if nestedRunning > 0 then
			-- Each of these called something that yielded, so their own dependencies can't be trusted.
			const stopped = { outerSlot[7] }
			for e in activeEffects do
				table.insert(stopped, e)
			end
			if runningEffect == OUTER_ACTIVE then
				runningEffect = nil
			end
			weak.dropFrames(0)
			for _, e in stopped do
				weak.runDisposer(e, true)
			end
			warn(`[Flux] stopped an effect:\n{err}`)
		end
		weak.dropReads(-1, err)
		const eff = runningEffect
		if eff ~= nil and eff ~= noEffect and curNode ~= eff then
			-- It yielded inside something it called, so its own dependencies can't be trusted.
			orderedReader, curNode, curOwner, ownerSet, evalNode, curNew, curChildren, ownExtra, runningEffect, selfWritten =
				NO_READER, nil, nil, false, nil, nil, nil, false, noEffect, nil
			disposeOne(eff)
			warn(`[Flux] stopped an effect:\n{err}`)
		elseif curNode == nil and evalNode == nil then
			-- A cleanup yielded before its effect re-ran. Its cleanups are already gone, so the effect can still run.
			warn(`[Flux] stopped a cleanup:\n{err}`)
			const waiting = queue[queueHead - 1]
			if waiting ~= nil and waiting[STAMP] == 0 and waiting[E_FN] then
				queueHead -= 1
			end
		end
		rawError = err
	end
	-- `isInRead` says a read outside this flush is still using the shared pull stack.
	const function recover(err: any, isInRead: boolean?)
		local ok = false
		repeat
			if fanoutSig ~= nil then
				materializeFanout()
			end
			-- Salvage remaining wave/bucket computeds back into heap so sibling nodes survive mid-wave throws.
			salvageWaveToHeap()
			-- A failure in the last callback bypasses the normal end-of-batch clear.
			if queueHead > queueTail and queueTail > 0 then
				queue, queueHead, queueTail, counted = table.create(16), 1, 0, 0
			end
			if pullPoolBusy and not isInRead then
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
				ok, err = xpcall(drain, drainTraceback)
				if ok then
					break
				end
				continue
			end
			const e, rawErr, idx = curNode or evalNode, rawError, curIdx
			const wasSelf = e ~= nil and selfWritten == e
			checkHeap = true
			syncSlow()
			orderedReader, curNode, curOwner, ownerSet, evalNode, rawError, curChildren, ownExtra, runningEffect, selfWritten =
				NO_READER, nil, nil, false, nil, nil, nil, false, noEffect, nil
			setCtx(nil)
			if e then
				weak.finishErrored(e, idx, curNew, rawErr)
				curNew = nil
				const h = e[HEIGHT]
				-- An effect may only have failed because of an old position, so it runs again before anything hears of it.
				const isOld = h == INF and e[E_FN] and ((wasSelf and weak.outdated == e) or weak.sawOldPosition(e))
				if isOld then
					weak.outdated = nil
				elseif (h == INF and e[E_FN]) or (h and h ~= SCOPE and e[FN] and not e[OBSERVERS]) then
					const isCaught = if hasEffContext and e.ctx
						then dispatchContext(e.ctx, safeErrorCtx, Context._internal.untraced(rawErr))
						else false
					local outcome = "suppressed effect error"
					if isCaught then
						outcome = "Flux.safe caught an error"
					elseif isCaught == nil then
						outcome =
							`Flux.safe gave up after {RERUN_LIMIT} tries in one flush (does its fallback write what it reads?)`
					end
					warn(`[Flux] {outcome}:\n{err}`)
				end
				-- What it changed before it failed still asks for another run, as when an effect finishes.
				if (wasSelf or isOld) and h == INF and e[E_FN] then
					requeue(e)
				end
			end
			ok, err = xpcall(drain, drainTraceback)
		until ok
		rawError = nil
	end
	const function clearReruns()
		table.clear(reruns)
		table.clear(cycles)
		if weak.moveCounts ~= nil then
			table.clear(weak.moveCounts)
		end
		table.clear(weak.moveLog)
		table.clear(weak.due)
		anyReruns, weak.outdated = false, nil
		if compRunActive then
			table.clear(compRuns)
			compRunActive = false
		end
		if weak.waveCap > 16384 then
			waveA, waveB, weak.waveCap = table.create(16), table.create(16), 0
		end
		if weak.bpLen > 32 then
			table.clear(weak.bucketPool)
			weak.bpLen = 0
		end
	end
	-- Ends a flush: queues what waited for it, then prunes.
	const function settle(...: any)
		if settleFn ~= nil then
			pushPrune(true, settleFn, nil)
			settleFn = nil
		end
		maybeFlushPrunes()
	end
	const function flushSlow()
		const baseCtx, pNode, pIdx, pNew, pRun, pEval = currentContext(), curNode, curIdx, curNew, curRun, evalNode
		const pPullSelf, pLivePull, pRunning, pSelf, pEffEpoch, pOwner, pSet =
			pullSelfNode, livePull, runningEffect, selfWritten, effEpoch, curOwner, ownerSet
		const outerFrame = if pRunning ~= noEffect
			then pushOuterEffect(pRunning, pIdx, pNew, pRun, pEval == nil or pEval == pRunning, pEffEpoch, false)
			else nil
		const isInRead = pullPoolBusy
		curNode, evalNode, curOwner, ownerSet, curChildren, pullSelfNode, livePull, effEpoch, runningEffect, selfWritten, ownExtra =
			nil, nil, nil, false, nil, nil, false, -1, noEffect, nil, false
		if baseCtx ~= nil then
			setCtx(nil)
		end
		const ok, err = xpcall(drain :: any, drainTraceback)
		local okFlush, flushErr: any = true, nil
		if not ok then
			okFlush, flushErr = pcall(recover, err, isInRead)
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
		if pendingPrunes ~= nil or settleFn ~= nil then
			settle()
		end
		if not okFlush then
			error(flushErr, 0)
		end
	end
	local flushThread: thread? = nil
	const function flushRecoverFast(err: any, isInRead: boolean?)
		flushThread = coRunning()
		const okRec, recErr = pcall(recover, err, isInRead)
		curNew, curIdx, passes = nil, IDLE_IDX, 0
		if anyReruns then
			clearReruns()
		end
		flushing = false
		if pendingPrunes ~= nil or settleFn ~= nil then
			settle()
		end
		if not okRec then
			error(recErr, 0)
		end
	end
	const runFrame = weak.newRunner(weak.yielded, true, false)
	-- Gives up on a computed that yielded while something outside a flush read it, since waiting would hold up every flush.
	-- When the thread comes back, `runComputed` sees that it is no longer the current node and throws to its reader.
	const function abandonRead()
		const node = evalNode
		if node[HEIGHT] ~= INF and node[FN] then
			const src, line = (debug.info :: (any, string) -> (string, number))(node[FN], "sl")
			warn(`[Flux] stopped a computed ({src}:{line}): {weak.yielded}`)
		end
		weak.dropReads(-1, nil)
		weak.resetProbe()
		abandoned += 1
		orderedReader, curNode, curIdx, curNew, curRun, evalNode, curOwner, ownerSet, ownExtra, curChildren =
			NO_READER, nil, IDLE_IDX, nil, -1, nil, nil, false, false, nil
		runningEffect, selfWritten, pullSelfNode, livePull, weak.erroredNode = noEffect, nil, nil, false, nil
		if pullPoolBusy then
			pullPoolBusy = false
			table.clear(pullPoolNode)
		end
	end
	-- A direct `Flux.flush()` runs effects on its caller's thread. If one yielded there, or was cancelled while it waited,
	-- this stops it and finishes that flush.
	const function finishStalled()
		const status = if flushThread ~= nil then coroutine.status(flushThread) else nil
		if status == "suspended" or status == "dead" then
			const err = debug.traceback(flushThread :: thread, weak.yielded)
			coroutine.close(flushThread :: thread)
			settleYield(err, weak.resetProbe())
			flushRecoverFast(err)
		end
	end
	-- Whether a callback that the graph is running called the function that calls this.
	const function isInCallback(): boolean
		const info: (any, string) -> string? = debug.info
		const own = info(1, "s")
		local level = 3
		local src = info(level, "s")
		while src ~= nil and src ~= own do
			level += 1
			src = info(level, "s")
		end
		return src ~= nil
	end
	const function flush()
		if flushing then
			-- Finishing a stalled flush resets the graph, which would break a read or cleanup still in progress. The next
			-- frame does it then.
			if not isInCallback() then
				finishStalled()
			end
			return
		end
		local wH, sMin = waveH, sparseMin
		if wH == INF and sMin == INF and queueHead > queueTail and fanoutSig == nil then
			if pendingPrunes ~= nil or settleFn ~= nil then
				settle()
			end
			return
		end
		-- A tracked pull always owns an active cursor (> IDLE_IDX), even while tracking is suspended.
		if curIdx == IDLE_IDX and evalNode == nil and curOwner == nil and not ownExtra and not hasContexts then
			if
				hasFastBinds
				and wH == INF
				and sMin == INF
				and fanoutSig == nil
				and queueHead == queueTail
				and pendingPrunes == nil
				and settleFn == nil
			then
				const e = queue[queueHead]
				if e.sel ~= nil and e[STAMP] == 0 and e[E_FN] ~= nil and expandFastSelector(e, true) then
					wH, sMin = waveH, sparseMin
					if wH == INF and sMin == INF and queueHead > queueTail then
						return
					end
				end
			end
			flushing, flushThread = true, coRunning()
			const isInRead = pullPoolBusy
			const entry: any = if wH ~= INF or sMin ~= INF
				then stabilize
				elseif fanoutSig ~= nil then drain
				elseif queueHead == queueTail and not slowDrain then drainSingleEffect
				else drainEffects
			const ok, err = xpcall(entry :: () -> any, drainTraceback)
			if not ok then
				flushRecoverFast(err, isInRead)
				return
			end
			passes = 0
			if anyReruns then
				clearReruns()
			end
			flushing = false
			if pendingPrunes ~= nil or settleFn ~= nil then
				settle()
			end
			return
		end
		if (evalNode ~= nil and evalNode[HEIGHT] ~= INF) or (curNode ~= nil and curNode[HEIGHT] ~= INF) then
			return
		end
		flushing, flushThread = true, coRunning()
		flushSlow()
	end
	-- Flushes for the frame loop. An effect that yields fails on the spot and the rest still run.
	const function flushFrame()
		if not flushing then
			if evalNode ~= nil then
				abandonRead()
			end
			-- Between frames, only a cleanup or hook that is still waiting can hold these.
			weak.pruneDefer, hookDepth = 0, 0
		end
		local ran, err, host = runFrame(if flushing then finishStalled else flush, nil)
		while ran == nil do
			settleYield(err, host)
			ran, err, host = runFrame(flushRecoverFast, err)
		end
		if not ran then
			error(err, 0)
		end
	end
	return flush, flushFrame
end)()

-- Ownership & dependency tracking -------------------------------------------------------------------------------------

const function childrenOf(o: any): any
	const h = o[HEIGHT]
	if not h then
		local c = o.owned
		if not c then
			if spareChildren ~= nil then
				c, spareChildren = spareChildren, nil
			else
				c = { 1, nil, nil, nil }
			end
			o.owned = c
		elseif c[1] == weak.instCleanTag or c[1] == weak.coalescedCleanTag then
			c = { 1, fns = { c } }
			o.owned = c
		end
		return c
	end
	if h == SCOPE then
		local c = o[SCOPE_OWN]
		if not c then
			if spareChildren ~= nil then
				c, spareChildren = spareChildren, nil
			else
				c = table.create(16)
				c[1] = 1
			end
			o[SCOPE_OWN] = c
		end
		return c
	end
	local on = ownedNodes
	if on == nil then
		on = setmetatable({}, weak.wk)
		ownedNodes = on
	end
	local c = on[o]
	if not c then
		if spareChildren ~= nil then
			c, spareChildren = spareChildren, nil
		else
			c = { 1, nil, nil, nil }
		end
		on[o] = c
		if h == INF then
			if not hasEffOwned then
				hasEffOwned, slowPost = true, true
				syncSlow()
			end
		elseif not hasCompOwned then
			hasCompOwned, slowPost = true, true
			syncSlow()
		end
	end
	return c
end

const attachChild: (node: any, detachable: boolean) -> () = (function(): (node: any, detachable: boolean) -> ()
	-- Build per-list reverse indices lazily on the first early non-tail detach so
	-- scopes that tear down in batch stay pure arrays with zero hash allocations.
	const function appendChild(list: any, child: any, detachable: boolean)
		const index = list[1] + 1
		list[1], list[index] = index, child
		if detachable then
			const ps: { [any]: any } = weak.parents or setmetatable({}, weak.wkv) :: any
			weak.parents = ps
			ps[child] = list
			if list.indexed then
				list[child] = index
			end
		end
	end
	const function attachSlow(node: any, detachable: boolean)
		const o = if ownExtra then currentOwner() else (curNode or curOwner)
		const ctx = if hasContexts then currentContext() else nil
		if o then
			const c = childrenOf(o)
			appendChild(c, node, detachable)
			const nh = node[HEIGHT]
			if not nh or nh == SCOPE then
				c.hasNested = true
			end
			if ctx then
				c.hasContext = true
			end
			if not ownExtra and not hasContexts and curNode == nil and o[HEIGHT] == SCOPE then
				curChildren = c
			end
		end
		if ctx then
			const h = node[HEIGHT]
			node.ctx = ctx
			if h == INF then
				const ce: { [any]: boolean } = weak.ctxEffs or setmetatable({}, weak.wk) :: any
				weak.ctxEffs, ce[node], hasEffContext, slowPost = ce, true, true, true
				syncSlow()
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
	const function attachChild(node: any, detachable: boolean)
		const c = curChildren
		if c then
			appendChild(c, node, detachable)
			const nh = node[HEIGHT]
			if not nh or nh == SCOPE then
				c.hasNested = true
			end
		elseif ownExtra or hasContexts or curNode or curOwner then
			attachSlow(node, detachable)
		end
	end
	return attachChild
end)()

const track: (node: any) -> boolean = (function(): (node: any) -> boolean
	-- A reader destroyed partway through its run has lost the sources it started with, up to its last committed one. There
	-- is nothing to stamp then, so the loops below check the first slot.
	local stampedRun, stampedTo = 0, 0
	const function track(node: any): boolean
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
		const base = if r[HEIGHT] == INF then E_SRC1 else SRC1
		-- For up to four unique appended sources, direct slot comparisons avoid minting runId or writing SEEN.
		if idx >= base then
			if idx <= base + 6 and r[idx] == nil then
				if idx == base then
					r[idx], r[idx + 1], curIdx = node, 0, idx + 2
					return true
				end
				const s0 = r[base]
				if s0 ~= nil then
					if idx == base + 2 then
						if node ~= s0 then
							r[idx], r[idx + 1], curIdx = node, 0, idx + 2
							return true
						end
					elseif node ~= s0 and node ~= r[base + 2] and (idx == base + 4 or node ~= r[base + 4]) then
						r[idx], r[idx + 1], curIdx = node, 0, idx + 2
						return true
					end
				end
			end
			if r[idx] == nil then
				local run = curRun
				if run <= 0 then
					run = runId + 1
					runId, curRun = run, run
				end
				local st = stampedTo
				if stampedRun ~= run then
					stampedRun, st = run, base
				end
				if st < idx and r[st] ~= nil then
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
		end
		local run = curRun
		if run <= 0 then
			run = runId + 1
			runId, curRun = run, run
		end
		const new = curNew
		if new then
			if stampedRun ~= run then
				stampedRun = run
				if r[base] ~= nil then
					for i = base, new[1] - 2, 2 do
						r[i][SEEN] = run
					end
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
			stampedRun, st = run, base
		end
		if st + 2 == idx then
			const s0 = r[st]
			if s0 ~= nil then
				s0[SEEN] = run
				if s0 == node then
					stampedTo = idx
					return false
				end
			end
		elseif st < idx and r[st] ~= nil then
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
	return track
end)()

-- Reads, writes, lifecycle hooks & node wrappers ----------------------------------------------------------------------

const function memoMiss(node: any): any
	const r = curNode
	local forSelf = false
	if r then
		const i = curIdx
		if r[i] == node then
			curIdx, forSelf = i + 2, true
		elseif i > E_SRC1 and r[i - 2] == node then
			-- Immediate duplicate read of the just-tracked source needs no runId stamp.
		elseif node[SEEN] ~= curRun then
			if
				(i == E_SRC1 or (i == SRC1 and r[HEIGHT] ~= INF))
				and r[i] == nil
				and node ~= r
				and node[OBSERVERS] ~= nil
			then
				r[i], r[i + 1], curIdx, forSelf = node, 0, i + 2, true
			else
				forSelf = track(node)
			end
		end
	end
	const st = node[STAMP]
	if st > liveMax and st ~= epoch then
		local needGraph = false
		if node[OBSERVERS] == false and node[FN] then
			local dirty = st >= 0 and st <= lostEpoch
			if st > 0 and not dirty then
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
							local c = if sh then s[CHANGED] else sst
							if sh and c < 0 then
								c = -c - 1
							end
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
						local c = if sh then s[CHANGED] else sst
						if sh and c < 0 then
							c = -c - 1
						end
						if not c or c > st then
							dirty = true
							break
						end
					end
				end
				if not dirty and not needGraph then
					node[STAMP] = epoch
					return node[VALUE]
				end
			end
			if dirty then
				if forSelf then
					if fastPull and curOwner == nil and not ownExtra and runningEffect == nil then
						pullDormantMemo(node, r)
					else
						const pLivePull, pPullSelf = livePull, pullSelfNode
						if not pLivePull and (r[HEIGHT] == INF or r[OBSERVERS] ~= false) then
							livePull = true
						end
						pullSelfNode = node
						runComputed(node, pPullSelf, pLivePull)
					end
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
			end
		end
		pull(node, forSelf, needGraph)
	end
	return node[VALUE]
end
const function pullValue(node: any, h: number): any
	if h == INF then
		if fanoutSig ~= nil then
			materializeFanout()
		end
		if node[E_FN] and (node[STAMP] == 0 or liveMax ~= LIVE_MAX_IDLE) then
			guarded(function(e: any)
				execEffect(e, false)
			end, node)
		end
		return nil
	elseif h ~= SCOPE and node[STAMP] > liveMax and node[STAMP] ~= epoch then
		pull(node)
	end
	return node[VALUE]
end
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
const function getMemo(node: any): any
	const i = curIdx
	if orderedReader[i] == node then
		curIdx = i + 2
		return node[VALUE]
	end
	const st = node[STAMP]
	if st <= liveMax or st == epoch then
		if i == IDLE_IDX or node[SEEN] == curRun then
			return node[VALUE]
		elseif curNode and curNode[i] == node then
			curIdx = i + 2
			return node[VALUE]
		end
	end
	return (memoMiss(node))
end

const function peekComputed(node: any): any
	if node[STAMP] > liveMax and node[STAMP] ~= epoch then
		pull(node)
	end
	return node[VALUE]
end
const function getData(node: any): any
	const h = node[HEIGHT]
	return if not h then getSignal(node) elseif h ~= INF and h ~= SCOPE then getMemo(node) else pullValue(node, h)
end
const function peekData(node: any): any
	return if node[HEIGHT] then pullValue(node, node[HEIGHT]) else node[VALUE]
end

const function checkEquals(eq: (any, any) -> boolean, a: any, b: any): boolean
	const pNode = curNode
	if pNode == nil then
		return eq(a, b)
	end
	const mark, pEval = abandoned, evalNode
	if pEval == nil and pNode ~= runningEffect then
		evalNode = pNode
	end
	orderedReader, curNode = NO_READER, nil
	const ok, same = pcall(eq, a, b)
	checkKept(mark)
	curNode, evalNode = pNode, pEval
	if not ok then
		error(same, 0)
	end
	return same
end
const setSignal: (node: any, value: any, force: boolean?, skipEq: boolean?) -> any = (function(): (
	node: any,
	value: any,
	force: boolean?,
	skipEq: boolean?
) -> any
	const function equalSignalSlow(node: any, prev: any, value: any): boolean
		if hasSigEquals then
			const eq = node.equals
			if eq ~= nil then
				return eq ~= false and checkEquals(eq, prev, value)
			end
		end
		const kind = type(value)
		if kind ~= "table" and kind ~= "userdata" then
			return prev == value or (value ~= value and bothNaN(value, prev))
		elseif curNode == nil then
			return prev == value
		end
		return rawequal(prev, value) or (getmetatable(value) ~= nil and checkEquals(sameVal, prev, value))
	end
	const function setSignalSlow(node: any, obs: any)
		orderedReader = NO_READER
		if fanoutSig ~= nil then
			materializeFanout()
		end
		if
			flushing
			and curNode == nil
			and obs ~= false
			and type(obs) ~= "number"
			and nestedRunning == 0
			and runningEffect == nil
		then
			if obs[STAMP] ~= 0 then
				obs[STAMP] = 0
				const h = obs[HEIGHT]
				if h == INF then
					queueTail += 1
					queue[queueTail] = obs
				else
					pushSparse(obs, h)
				end
			end
			if evalNode ~= nil and (curIdx ~= SRC1 + 2 or evalNode[SRC1] == node or curNew ~= nil) then
				markSelf(node)
			end
		else
			if obs ~= false then
				markObservers(node, obs)
				if wakeHook ~= nil and not flushing then
					(wakeHook :: () -> ())()
				end
			end
			markSelf(node)
		end
		-- Without a queued computed, nothing the flush runs next can be out of order.
		if flushing and liveMax ~= LIVE_MAX_IDLE then
			checkHeap = true
			syncSlow()
		end
	end
	const function setSignal(node: any, value: any, force: boolean?, skipEq: boolean?): any
		const idx = curIdx
		if not force and not hasSigEquals and idx == IDLE_IDX and not flushing then
			if not skipEq then
				const prev = node[VALUE]
				if prev == value or (not rawequal(value, value) and bothNaN(value, prev)) then
					return value
				end
			end
			const obs = node[OBSERVERS]
			if obs == nil then
				return value
			end
			const ep = epoch + 1
			node[VALUE], epoch, node[SIG_CHANGED] = value, ep, ep
			if obs == false then
				return value
			end
			if type(obs) ~= "number" then
				const wH = waveH
				if fanoutSig ~= nil and wH == INF then
					materializeFanout()
				end
				if obs[STAMP] ~= 0 then
					obs[STAMP] = 0
					const h = obs[HEIGHT]
					if h == INF then
						const qt = queueTail + 1
						queueTail, queue[qt] = qt, obs
					else
						if wH == INF then
							waveH, waveLen, waveA[1], liveMax = h, 1, obs, math.min(liveMax, h + LIVE_BASE)
						elseif h == wH then
							const wl = waveLen + 1
							waveLen, waveA[wl] = wl, obs
						else
							pushSparse(obs, h)
						end
					end
					if wakeHook ~= nil then
						(wakeHook :: () -> ())()
					end
				end
			else
				if fanoutSig ~= nil then
					if fanoutSig == node then
						return value
					end
					materializeFanout()
				elseif waveH == INF and sparseMin == INF then
					const o1 = node[SIG_OBS1]
					const h1 = o1[HEIGHT]
					if
						h1 == INF
						and not slowDrain
						and (compSigs == nil or not compSigs[node])
						and queueHead > queueTail
					then
						fanoutSig, fanoutStart = node, SIG_OBS1
						if wakeHook ~= nil then
							(wakeHook :: () -> ())()
						end
						return value
					elseif obs == 2 and h1 ~= INF then
						const o2 = node[SIG_OBS1 + 1]
						const h2 = o2[HEIGHT]
						if h2 ~= INF and o1[STAMP] ~= 0 and o2[STAMP] ~= 0 then
							o1[STAMP], o2[STAMP] = 0, 0
							if h1 == h2 then
								waveH, waveLen, waveA[1], waveA[2] = h1, 2, o1, o2
							else
								const lo, hi = if h1 < h2 then o1 else o2, if h1 < h2 then o2 else o1
								const minH, maxH = lo[HEIGHT], hi[HEIGHT]
								waveH, waveLen, waveA[1], heap[maxH], sparseMin, sparseMax = minH, 1, lo, hi, maxH, maxH
							end
							liveMax = math.min(liveMax, waveH + LIVE_BASE)
							if wakeHook ~= nil then
								(wakeHook :: () -> ())()
							end
							return value
						end
					end
				end
				const q, wA = queue, waveA
				local wH, wL, qt = waveH, waveLen, queueTail
				for i = SIG_OBS1, obs + SIG_OBS0 do
					const o = node[i]
					if o[STAMP] ~= 0 then
						o[STAMP] = 0
						const h = o[HEIGHT]
						if h == INF then
							qt += 1
							q[qt] = o
						elseif h == wH then
							wL += 1
							wA[wL] = o
						elseif wH == INF then
							wH, wL, wA[1] = h, 1, o
						elseif h < wH and wL == 1 then
							pushSparse(wA[1], wH)
							wH, wA[1] = h, o
						else
							pushSparse(o, h)
						end
					end
				end
				if wH ~= INF then
					liveMax = math.min(liveMax, wH + LIVE_BASE)
				end
				waveH, waveLen, queueTail = wH, wL, qt
				if wakeHook ~= nil then
					(wakeHook :: () -> ())()
				end
			end
			return value
		end
		if not force and not skipEq and equalSignalSlow(node, node[VALUE], value) then
			return value
		end
		const obs = node[OBSERVERS]
		if obs == nil then
			return value
		end
		const ep = epoch + 1
		node[VALUE], epoch, node[SIG_CHANGED] = value, ep, ep
		setSignalSlow(node, obs)
		return value
	end
	return setSignal
end)()
const function onDestroy(node: node, fn: (oldValue: any) -> ())
	if isDisposed(node) then
		weak.runProtected({ fn }, nil, true, "onDestroy")
	elseif node.destroys then
		table.insert(node.destroys, fn)
	else
		local dn = weak.destroyNodes
		if dn == nil then
			dn = setmetatable({}, weak.wk) :: any
			weak.destroyNodes = dn
		end
		node.destroys, (dn :: { [any]: boolean })[node], weak.liveDestroys, hasDestroys, slowPost =
			{ fn }, true, weak.liveDestroys + 1, true, true
	end
end
const function onHook(node: node, which: number, fn: () -> ()): any?
	if isDisposed(node) then
		return nil
	end
	const h: { any } = node.hooks or { nil, nil, isNodeObserved(node), false, false }
	if node.hooks == nil then
		local hn = weak.hookNodes
		if hn == nil then
			hn = setmetatable({}, weak.wk) :: any
			weak.hookNodes = hn
		end
		node.hooks, (hn :: { [any]: boolean })[node], weak.liveHooks, hasHooks, slowPost =
			h, true, weak.liveHooks + 1, true, true
		weak.hasHooks = true
	end
	const prev: (() -> ())? = h[which]
	h[which] = if prev
		then function()
			weak.callHook(prev, if which == 1 then "onObserved" else "onUnobserved")
			fn()
		end
		else fn
	return h
end
weak.watchUnobserved = function(nodeObj: any, fn: () -> ()): () -> ()
	const inner = rawget(nodeObj, 1)
	if not inner or isDisposed(inner) then
		return function() end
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
	const function updateNode(n: any)
		const h = n[HEIGHT]
		if not h then
			setSignal(n, n[VALUE], true)
		elseif h ~= INF and h ~= SCOPE then
			error("cannot update a read-only Flux node", 3)
		end
		wakeIfPending()
	end
	local Node: any, SignalMT: any, ComputedMT: any, ReadOnlySignalMT: any
	const function readMeta(a: any, checkType: boolean, ...: any): any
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
	local signalSet: (self: any, value: any, force: boolean?) -> any
	-- Its errors name whoever called the `set` that led here.
	const function setSlow(self: any, mt: any, value: any, force: boolean?): any
		const custom = mt.set
		if custom ~= nil and custom ~= signalSet and custom ~= Node.set and mt ~= ReadOnlySignalMT then
			return (custom :: any)(self, value, force)
		end
		const node = rawget(self, 1)
		const h = node[HEIGHT]
		if mt.__readOnly or (h and h ~= INF and h ~= SCOPE) then
			error("cannot write to a read-only Flux node", 3)
		elseif not h then
			setSignal(node, value, force)
		end
		return value
	end
	const function nodeUpdate(self: any, fn: ((current: any) -> any)?): any
		const mt: any = getmetatable(self)
		if type(mt) == "table" then
			if mt == ComputedMT or mt == ReadOnlySignalMT then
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
			elseif rawget(self, 1)[OBSERVERS] == nil then
				return self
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
		peek = function(self: any): any
			return peekData(rawget(self, 1))
		end,
		get = function(self: any): any
			return getData(rawget(self, 1))
		end,
		set = function(self: any, value: any, force: boolean?): any
			return setSlow(self, getmetatable(self), value, force)
		end,
		update = nodeUpdate,
		Destroy = function(self: any)
			const mt: any = getmetatable(self)
			if mt ~= Node and type(mt) == "table" and type(mt.Destroy) == "function" and mt.Destroy ~= Node.Destroy then
				(mt.Destroy :: (...any) -> ...any)(self)
				return
			end
			if curNode ~= nil then
				weak.runDisposer(rawget(self, 1), true)
			else
				disposeOne(rawget(self, 1))
			end
		end,
		onDestroy = function(self: any, fn: (oldValue: any) -> ())
			onDestroy(rawget(self, 1), fn)
		end,
		onObserved = function(self: any, fn: () -> ())
			onHook(rawget(self, 1), 1, fn)
		end,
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
	function signalSet(self: any, value: any, force: boolean?): any
		const mt: any = getmetatable(self)
		if mt == SignalMT then
			const node = self[1]
			if not force and not hasSigEquals and curIdx == IDLE_IDX and not flushing then
				const prev = node[VALUE]
				if prev == value or (not rawequal(value, value) and bothNaN(value, prev)) then
					return value
				end
				const obs = node[OBSERVERS]
				if obs == nil then
					return value
				end
				if obs == false then
					const ep = epoch + 1
					node[VALUE], epoch, node[SIG_CHANGED] = value, ep, ep
					return value
				elseif type(obs) ~= "number" and obs[HEIGHT] == INF and fanoutSig == nil then
					const ep = epoch + 1
					node[VALUE], epoch, node[SIG_CHANGED] = value, ep, ep
					if obs[STAMP] ~= 0 then
						obs[STAMP] = 0
						const qt = queueTail + 1
						queueTail, queue[qt] = qt, obs
						if wakeHook ~= nil then
							(wakeHook :: () -> ())()
						end
					end
					return value
				end
				return (setSignal(node, value, false, true))
			end
			return (setSignal(node, value, force))
		end
		return (setSlow(self, mt, value, force))
	end
	const function signalPeek(self: any): any
		return rawget(self, 1)[VALUE]
	end
	const function signalGet(self: any): any
		return getSignal(self[1])
	end
	const function signalCall(self: any, ...: any): any
		if select("#", ...) ~= 0 then
			error("Flux nodes only support reads via node(). Use :set(value) to write", 2)
		end
		return getSignal(self[1])
	end
	const function readOnlyWrite()
		error("cannot write to a read-only Flux node", 2)
	end
	const function readOnlySignalCall(self: any, ...: any): any
		if select("#", ...) ~= 0 then
			error("cannot write to a read-only Flux node", 2)
		end
		return getSignal(self[1])
	end
	const function computedPeek(self: any): any
		return peekComputed(rawget(self, 1))
	end
	const function computedGet(self: any): any
		return getMemo(self[1])
	end
	const function computedCall(self: any, ...: any): any
		if select("#", ...) ~= 0 then
			error("cannot write to a read-only Flux node", 2)
		end
		return getMemo(self[1])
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
	Clean.register(Node, Node.Destroy)
	Clean.register(SignalMT, Node.Destroy)
	Clean.register(ComputedMT, Node.Destroy)
	Clean.register(ReadOnlySignalMT, Node.Destroy)
	return Node, SignalMT, ComputedMT, ReadOnlySignalMT
end)()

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
const function isNode(value: unknown): boolean
	return isNodeMT(getmetatable(value :: any))
end
const function isReactive(value: unknown): boolean
	return type(value) == "function" or isNode(value)
end

-- Untracking, owners & isolation --------------------------------------------------------------------------------------

const function cleanup(obj: Clean.Cleanable)
	const owner = currentOwner()
	if not owner then
		error("Flux.cleanup must be called inside a reactive scope, computed, or effect", 2)
	elseif type(obj) ~= "function" and not Clean.isCleanable(obj) then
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
const function getOwner(): Owner?
	const o, ctx = currentOwner(), if hasContexts then currentContext() else nil
	-- Disposal can clear o.ctx while a nested callback is running. A captured
	-- handle must keep the same context and identity across that boundary.
	if o ~= nil and (ctx ~= nil or o.ctx ~= nil) then
		local tokens: { [any]: any }
		if ctx ~= nil then
			tokens = ctx.tokens or setmetatable({}, weak.wkv)
			ctx.tokens = tokens
		else
			local ot = weak.ownerTokens
			if ot == nil then
				ot = setmetatable({}, weak.wkv) :: any
				weak.ownerTokens = ot
			end
			tokens = ot :: { [any]: any }
		end
		const tok = tokens[o] or { [HEIGHT] = OWNER_TOKEN, owner = o, ctx = ctx }
		tokens[o] = tok
		return tok :: any
	end
	return o :: any
end
require("./Clock")._internal.setOwnerHooks(getOwner, cleanup)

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
const function restore(
	active: boolean,
	pNode: any,
	pOwner: any,
	pSet: boolean,
	pCtx: any,
	pEval: any,
	pCh: any,
	...: any
)
	if active then
		orderedReader, curNode, curOwner, ownerSet, evalNode, curChildren =
			NO_READER, pNode, pOwner, pSet, pEval, sameList(pOwner, pCh)
		setCtx(pCtx)
		ownExtra = pSet or pCtx ~= nil
	end
end
weak.runSetup = weak.newRunner("Flux scope setup cannot yield", true, true)
local readValue: (object: any, tracked: boolean) -> any
local withOwner: (node: any, fn: () -> ...any) -> ...any
local isolate: <A..., R...>(fn: (A...) -> R..., A...) -> R...
do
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
	const function finishScoped(
		mark: number,
		n: any,
		o: any,
		s: boolean,
		c: any,
		ev: any,
		ch: any,
		lbl: string?,
		owner: any,
		root: any,
		ok: boolean?,
		...: any
	): ...any
		checkKept(mark)
		restore(true, n, o, s, c, ev, ch)
		if root then
			disposeOne(root)
		elseif owner and isDisposed(owner) then
			reap(owner)
		end
		if not ok then
			const err = ...
			error(
				if lbl and type(err) == "string"
					then Context._internal.traced(err, `error while running {lbl}():\n{err}`)
					else err,
				0
			)
		end
		return ...
	end
	function readValue(object: any, tracked: boolean): any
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
			const mark, n, pOwner, pSet, pEval = abandoned, suspendTracking()
			const ok, res = pcall(object :: () -> any)
			checkKept(mark)
			curNode, curChildren, curOwner, ownerSet, evalNode, ownExtra =
				n, nil, pOwner, pSet, pEval, pSet or (hasContexts and currentContext() ~= nil)
			if not ok then
				error(res, 0)
			end
			return res
		end
		return object
	end
	function withOwner(node: any, fn: () -> ...any): ...any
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
				root = { nil, SCOPE, INF, true, true, false } :: node
				owner = root
			end
		else
			setCtx(nil)
		end
		curOwner, ownerSet, ownExtra, curChildren = owner, true, true, nil
		return finishScoped(
			abandoned,
			pNode,
			pOwner,
			pSet,
			pCtx,
			pEval,
			nil,
			"withOwner",
			owner,
			root,
			weak.runSetup(fn, nil)
		)
	end
	function untrack<A..., R...>(fn: (A...) -> R..., ...: A...): R...
		if type(fn) ~= "function" then
			error(`Flux.untrack expects a function, got {compatTypeof(fn)}`, 2)
		end
		const n, o, s, ev = suspendTracking()
		return finishScoped(
			abandoned,
			n,
			o,
			s,
			if hasContexts then currentContext() else nil,
			ev,
			nil,
			"untrack",
			nil,
			nil,
			xpcall(fn :: any, addTrace, ...)
		)
	end
	function isolate<A..., R...>(fn: (A...) -> R..., ...: A...): R...
		const active, n, o, s, c, ev, ch = suspend()
		if not active then
			return fn(...)
		end
		return finishScoped(abandoned, n, o, s, c, ev, ch, nil, nil, nil, pcall(fn :: any, ...))
	end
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
	--[[
	Runs `fn()` whenever this node transitions from zero to one or more live observers.

	[Open Documentation](https://flux.kohl.gg/guide/concepts/signals#observer-lifecycle-hooks)
	]]
	read onObserved: (self: NodeSelf, fn: () -> ()) -> (),
	--[[
	Runs `fn()` whenever this node transitions from observed back to zero live observers.

	[Open Documentation](https://flux.kohl.gg/guide/concepts/signals#observer-lifecycle-hooks)
	]]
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
				const flat: type? = flatten(p)
				return flat
			end
			const g = t:readproperty(types.singleton("get"))
			if g and g:is("function") and t:readproperty(types.singleton("peek")) then
				const flat: type? = flatten(ret(g))
				return flat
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
	wrapComputedEquals = function(node: any, fn: any, equals: any)
		const eqC: { [any]: any } = weak.eqComps or setmetatable({}, weak.wk) :: any
		weak.eqComps = eqC
		eqC[node], weak.liveCompEquals, slowCommit, slowPost, node.equals =
			true, weak.liveCompEquals + 1, true, true, equals
		syncSlow()
		if equals == false then
			return
		end
		local init = false
		node[FN] = function(prev: any)
			const v = fn(prev)
			if init then
				const mark, pNode, pEval = abandoned, curNode, evalNode
				orderedReader, curNode, evalNode = NO_READER, nil, node
				const okEq, same = pcall(equals, prev, v)
				checkKept(mark)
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
	runDisposer = function(obj: any, isRaw: boolean)
		const mark, n, pEval = abandoned, curNode, evalNode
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
			Clean.clean(obj)
		end
		if abandoned == mark then
			curNode, evalNode, curChildren = n, pEval, nil
		end
	end,
}
weak.runDisposer = api.runDisposer
const createSignal: <T>(initial: T, equals: (false | (a: T, b: T) -> boolean)?) -> (() -> T, (value: T, force: boolean?) -> T), createMemo: <T>(fn: (prev: NoInfer<T>?) -> T, equals: (false | (a: T, b: T) -> boolean)?) -> () -> T = (
	function(): (any, any)
		const function initSigEquals(node: any, equals: any)
			if equals ~= false and type(equals) ~= "function" then
				error(`Flux.createSignal equals expects a function, false, or nil, got {compatTypeof(equals)}`, 3)
			end
			const eqS: { [any]: any } = weak.eqSigs or setmetatable({}, weak.wk) :: any
			weak.eqSigs = eqS
			eqS[node], node.equals, weak.liveSigEquals, hasSigEquals, slowPost =
				true, equals, weak.liveSigEquals + 1, true, true
		end
		const function initMemoEquals(node: any, fn: any, equals: any)
			if equals ~= false and type(equals) ~= "function" then
				error(`Flux.createMemo equals expects a function, false, or nil, got {compatTypeof(equals)}`, 3)
			end
			api.wrapComputedEquals(node, fn, equals)
		end
		const function makeSignal(initial: any, equals: any): (() -> any, (any, boolean?) -> any)
			hasZeroWrapper = true
			-- 4-slot signal layout keeps single observer inline in [4] (112B sizearray=4).
			const node: any = { initial, false, 0, false }
			if equals ~= nil then
				initSigEquals(node, equals)
			end
			const function get(): any
				const n = node
				const r = curNode
				if r then
					const i = curIdx
					const ri = r[i]
					if ri == n then
						curIdx = i + 2
						return n[VALUE]
					elseif n[SEEN] ~= curRun then
						if ri == nil and (i == E_SRC1 or (i == SRC1 and r[HEIGHT] ~= INF)) then
							-- The closure owns a permanent signal, so the first edge needs no lifetime check.
							r[i], r[i + 1], curIdx = n, 0, i + 2
						else
							track(n)
						end
					end
				end
				return n[VALUE]
			end
			const function set(v: any, f: boolean?): any
				return (setSignal(node, v, f))
			end
			return get, set
		end
		const function makeMemo(fn: any, equals: any): () -> any
			if type(fn) ~= "function" then
				error(`Flux.createMemo expects a function, got {compatTypeof(fn)}`, 2)
			end
			hasZeroWrapper = true
			const node: any = { nil, 1, 0, false, 0, 0, fn, SRC1, nil, nil }
			if equals ~= nil then
				initMemoEquals(node, fn, equals)
			end
			const c = curChildren
			if c then
				const k = c[1] + 1
				c[1], c[k] = k, node
			elseif ownExtra or hasContexts or curNode or curOwner then
				attachChild(node, false)
			end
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
			return get
		end
		const function retNil(): any
			return nil
		end
		const sGet, sSet = makeSignal(nil, nil)
		const mGet = makeMemo(retNil, nil)
		hasZeroWrapper = false
		const sSrc, sLine = debug.info(sGet, "sl")
		const setSrc, setLine = debug.info(sSet, "sl")
		const mSrc, mLine = debug.info(mGet, "sl")
		const canIntrospect = type(sLine) == "number" and sLine > 0 and sLine ~= mLine
		-- Getters mapped to their node and setters to `false`, kept only where `debug.info` can't recognize the closures above.
		const unseen: { [any]: any }? = if not canIntrospect then setmetatable({}, weak.wk) :: any else nil
		const idProbe: any = { nil, INF, INF, E_SRC1, nil, nil }
		local probeRun = -3
		const function probeSig(fn: any): any
			const pNode, pIdx, pRun = curNode, curIdx, curRun
			probeRun -= 1
			curNode, curIdx, curRun = idProbe, E_SRC1, probeRun
			idProbe[E_SRC1] = nil
			fn()
			const inner = idProbe[E_SRC1]
			idProbe[E_SRC1] = nil
			curNode, curIdx, curRun = pNode, pIdx, pRun
			return inner
		end
		const function resolveGetter(fn: any): (any, boolean, any)
			if not canIntrospect then
				const inner = (unseen :: any)[fn] or nil
				const isSig = inner ~= nil and not inner[HEIGHT]
				return inner, isSig, if isSig then inner[VALUE] else nil
			end
			const line = (debug.info :: any)(fn, "l")
			const isSig = line == sLine
			if not (isSig or line == mLine) or (debug.info :: any)(fn, "s") ~= (if isSig then sSrc else mSrc) then
				return nil, false, nil
			elseif isSig then
				const inner = probeSig(fn)
				return inner, true, if inner ~= nil then inner[VALUE] else nil
			end
			const mark, pNode, pIdx, pRun, pNew = abandoned, curNode, curIdx, curRun, curNew
			probeRun -= 1
			orderedReader, curNode, curIdx, curRun, curNew = NO_READER, idProbe, E_SRC1, probeRun, nil
			idProbe[E_SRC1] = nil
			const ok = pcall(fn)
			checkKept(mark)
			const inner = idProbe[E_SRC1]
			idProbe[E_SRC1] = nil
			if curNew ~= nil then
				clearRange(curNew, 3, curNew[2])
				freeNew = curNew
			end
			curNode, curIdx, curRun, curNew = pNode, pIdx, pRun, pNew
			if ok and inner ~= nil then
				return inner, false, nil
			end
			return nil, false, nil
		end
		const function isRawSignalSetter(fn: any): boolean
			if type(fn) ~= "function" then
				return false
			elseif canIntrospect then
				const src, line = (debug.info :: any)(fn, "sl")
				return src == setSrc and line == setLine
			end
			return (unseen :: any)[fn] == false
		end
		-- Returns the graph node behind a signal or a createSignal getter, and nil for any other source.
		const function resolveRawSignal(obj: any): any
			const t = type(obj)
			if t == "table" then
				const mt = getmetatable(obj)
				return if mt == SignalMT or mt == ReadOnlySignalMT then rawget(obj, 1) else nil
			elseif t == "function" then
				const inner, isSig = resolveGetter(obj)
				return if isSig then inner else nil
			end
			return nil
		end
		local batchDepth = 0
		const runBatch = weak.newRunner("Flux.batch can't yield; wait before or after it", false, true)
		const function finishBatch(n: any, o: any, s: boolean, ev: any, ok: boolean?, ...: any): ...any
			batchDepth = 0
			if ok == nil then
				-- It yielded partway through, so put back what an error unwinding through the graph would have.
				restore(true, n, o, s, if hasContexts then currentContext() else nil, ev, nil)
			end
			if ok then
				flush()
			else
				pcall(flush)
				const err = ...
				error(err, 0)
			end
			return ...
		end
		const function finishNested(ok: boolean, ...: any): ...any
			-- The outer batch may have ended while this one waited on another thread.
			batchDepth = math.max(0, batchDepth - 1)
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
			batchDepth += 1
			if batchDepth > 1 then
				return finishNested(pcall(fn :: any))
			end
			return finishBatch(curNode, curOwner, ownerSet, evalNode, runBatch(fn, nil))
		end
		-- Slot 9 picks the write path: nil for a direct instance, false for a weak instance reference, true for an attribute.
		const function newPropBind(prop: string, s: any, back: number, instRef: any, isAttr: boolean): any
			const e: any = { PROP_TAG, INF, INF, E_SRC1 + 2, s, back, instRef, prop }
			if isAttr then
				e[9] = true
			elseif type(instRef) == "table" and getmetatable(instRef) == weak.weakV then
				e[9] = false
			end
			return e
		end
		const function bindRawPropSub(s: any, instRef: any, prop: string, isAttr: boolean): any
			if s == nil then
				return nil
			end
			const h = s[HEIGHT]
			if not h then
				if s[OBSERVERS] == nil then
					return nil
				end
			elseif h == INF or h == SCOPE or s[FN] == nil then
				return nil
			end
			if not hasFastBinds then
				hasFastBinds = true
				syncSlow()
			end
			const e = newPropBind(prop, s, 0, instRef, isAttr)
			if hasContexts then
				const pCtx = currentContext()
				if pCtx ~= nil then
					const ce: { [any]: boolean } = weak.ctxEffs or setmetatable({}, weak.wk) :: any
					e.ctx, weak.ctxEffs, ce[e], hasEffContext, slowPost = pCtx, ce, true, true, true
					syncSlow()
				end
			end
			const back = subscribe(s, e)
			if back < 0 then
				error(CYCLE_ERR, 0)
			end
			e[E_SRC1 + 1] = back
			return e
		end
		const function bindSignalProp(
			nodeObj: any,
			target: any,
			instRef: any,
			prop: string,
			isAttr: boolean,
			hasSkip: boolean?,
			skipVal: any?,
			isDirect: boolean?
		): (any, boolean)
			const s: any = rawget(nodeObj, 1)
			if s == nil or (hasHooks and s.hooks ~= nil) then
				return nil, false
			end
			const initVal = s[VALUE]
			if not (hasSkip and initVal == skipVal) then
				if isAttr then
					target:SetAttribute(prop, initVal)
				else
					target[prop] = initVal
				end
			end
			if fanoutSig == s then
				materializeFanout()
			end
			const obs = s[OBSERVERS]
			if obs == nil then
				return nil, true
			end
			if not hasFastBinds then
				hasFastBinds = true
				syncSlow()
			end
			local e: any
			if obs == false then
				e = if isDirect and not isAttr
					then { PROP_TAG, INF, INF, E_SRC1 + 2, s, 1, instRef, prop }
					else newPropBind(prop, s, 1, instRef, isAttr)
				s[OBSERVERS] = e
			elseif type(obs) ~= "number" then
				e = if isDirect and not isAttr
					then { PROP_TAG, INF, INF, E_SRC1 + 2, s, 2, instRef, prop }
					else newPropBind(prop, s, 2, instRef, isAttr)
				s[OBSERVERS], s[SIG_OBS1], s[SIG_OBS1 + 1] = 2, obs, e
				if obs[HEIGHT] ~= INF then
					markCompSig(s)
				end
			else
				const n = obs + 1
				e = if isDirect and not isAttr
					then { PROP_TAG, INF, INF, E_SRC1 + 2, s, n, instRef, prop }
					else newPropBind(prop, s, n, instRef, isAttr)
				s[OBSERVERS], s[n + SIG_OBS0] = n, e
			end
			return e, true
		end
		api.bindRawPropSub = bindRawPropSub
		api.bindSignalProp = bindSignalProp
		api.resolveGetter = resolveGetter
		api.resolveRawSignal = resolveRawSignal
		api.isRawSignalSetter = isRawSignalSetter
		api.batch = batchImpl
		if canIntrospect then
			return makeSignal, makeMemo
		end
		const u = unseen :: { [any]: any }
		return function(initial: any, equals: any): (any, any)
			if equals ~= nil and equals ~= false and type(equals) ~= "function" then
				error(`Flux.createSignal equals expects a function, false, or nil, got {compatTypeof(equals)}`, 2)
			end
			const get, set = makeSignal(initial, equals)
			u[get], u[set] = probeSig(get), false
			return get, set
		end, function(fn: any, equals: any): any
			if type(fn) ~= "function" then
				error(`Flux.createMemo expects a function, got {compatTypeof(fn)}`, 2)
			end
			if equals ~= nil and equals ~= false and type(equals) ~= "function" then
				error(`Flux.createMemo equals expects a function, false, or nil, got {compatTypeof(equals)}`, 2)
			end
			const get = makeMemo(retNil, nil)
			const inner = probeSig(get)
			inner[STAMP], inner[FN] = 0, fn
			if equals ~= nil then
				initMemoEquals(inner, fn, equals)
			end
			u[get] = inner
			return get
		end
	end
)()
const function createEffect(fn: (() -> ...unknown) | ((prev: nil) -> ...unknown))
	if type(fn) ~= "function" then
		error(`Flux.createEffect expects a function, got {compatTypeof(fn)}`, 2)
	end
	const node: any = { fn, INF, 0, E_SRC1, nil, nil }
	const c = curChildren
	if c then
		const k = c[1] + 1
		c[1], c[k] = k, node
	elseif currentOwner() ~= nil then
		attachChild(node, false)
	else
		if hasContexts then
			attachChild(node, false)
		end
		warn("[Flux] createEffect: called outside an owning scope; it will run forever and cannot be disposed")
	end
	const qt = queueTail + 1
	queueTail, queue[qt] = qt, node
	if
		wakeHook ~= nil
		and not flushing
		and waveH == INF
		and sparseMin == INF
		and qt == queueHead
		and fanoutSig == nil
	then
		(wakeHook :: () -> ())()
	end
end

const scopeImpl: (fn: (scope: Scope) -> ...any) -> (Scope, ...any) = (function(): (
	fn: (scope: Scope) -> ...any
) -> (Scope, ...any)
	const function finishScope(
		node: any,
		inner: any,
		pNode: any,
		pOwner: any,
		pSet: boolean,
		pIdx: number,
		pNew: any,
		pEval: any,
		pCh: any,
		ok: boolean?,
		...: any
	): (any, ...any)
		curNode, curOwner, ownerSet, curIdx, curNew, evalNode, curChildren, ownExtra =
			pNode,
			pOwner,
			pSet,
			pIdx,
			pNew,
			pEval,
			sameList(pOwner, pCh),
			pSet or (hasContexts and currentContext() ~= nil)
		if not inner[SCOPE_ALIVE] then
			reap(inner)
		end
		if not ok then
			disposeOne(inner)
			const err = ...
			error(
				if type(err) == "string"
					then Context._internal.traced(err, `error while running scope():\n{err}`)
					else err,
				0
			)
		end
		return node, ...
	end
	const function scopeImpl(fn: (scope: Scope) -> ...any): (Scope, ...any)
		if type(fn) ~= "function" then
			error(`Flux.scope expects a function, got {compatTypeof(fn)}`, 2)
		end
		const inner = { nil, SCOPE, INF, true, true, false }
		attachChild(inner, true)
		const node: any = setmetatable({ inner }, Node)
		const pNode, pOwner, pSet, pIdx, pNew, pEval, pCh =
			curNode, curOwner, ownerSet, curIdx, curNew, evalNode, curChildren
		if pEval == nil and pNode ~= nil and pNode ~= runningEffect then
			evalNode = pNode
		end
		orderedReader, curNode, curOwner, ownerSet, curChildren = NO_READER, nil, inner, false, nil
		return finishScope(node, inner, pNode, pOwner, pSet, pIdx, pNew, pEval, pCh, weak.runSetup(fn, node))
	end
	return scopeImpl
end)()
const function signalImpl(init: any, eq: any): any
	-- 4-slot signal layout keeps single observer inline in [4] (112B sizearray=4).
	const n: any = { init, false, 0, false }
	if eq ~= nil then
		if eq ~= false and type(eq) ~= "function" then
			error(`Flux.signal equals expects a function, false, or nil, got {compatTypeof(eq)}`, 2)
		end
		const eqS: { [any]: any } = weak.eqSigs or setmetatable({}, weak.wk) :: any
		weak.eqSigs = eqS
		eqS[n], n.equals, weak.liveSigEquals, hasSigEquals, slowPost = true, eq, weak.liveSigEquals + 1, true, true
	end
	return setmetatable({ n }, SignalMT)
end
const function attachDetachable(node: any)
	const c = curChildren
	if c then
		const k = c[1] + 1
		local ps = weak.parents
		if ps == nil then
			ps = setmetatable({}, weak.wkv) :: any
			weak.parents = ps
		end
		c[1], c[k], (ps :: { [any]: any })[node] = k, node, c
		if c.indexed then
			c[node] = k
		end
	elseif ownExtra or hasContexts or curNode or curOwner then
		attachChild(node, true)
	end
end
const function computedImpl(fn: any, eq: any): any
	if type(fn) ~= "function" then
		error(`Flux.computed expects a function, got {compatTypeof(fn)}`, 2)
	end
	const node: any = { nil, 1, 0, false, 0, 0, fn, SRC1, nil, nil }
	if eq ~= nil then
		if eq ~= false and type(eq) ~= "function" then
			error(`Flux.computed equals expects a function, false, or nil, got {compatTypeof(eq)}`, 2)
		end
		api.wrapComputedEquals(node, fn, eq)
	end
	attachDetachable(node)
	return setmetatable({ node }, ComputedMT)
end
const function effectImpl(fn: (...any) -> ...any): any
	if type(fn) ~= "function" then
		error(`Flux.effect expects a function, got {compatTypeof(fn)}`, 2)
	end
	const node: any = { fn, INF, 0, E_SRC1, nil, nil }
	attachDetachable(node)
	const qt = queueTail + 1
	queueTail, queue[qt] = qt, node
	if
		wakeHook ~= nil
		and not flushing
		and waveH == INF
		and sparseMin == INF
		and qt == queueHead
		and fanoutSig == nil
	then
		(wakeHook :: () -> ())()
	end
	return setmetatable({ node }, Node)
end
const safeBoundary: any = require("./Safe").create({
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
	-- `reruns` empties after every flush. Its `safeErrorCtx` entry counts the tries: 1 for the first failure of all, and 1 for
	-- each boundary that fails again. A boundary made after a failure counts as failing again, because a restart can replace
	-- the one that failed.
	startCount = function(boundary: any)
		if reruns[safeErrorCtx] ~= nil then
			reruns[boundary] = 1
		end
	end,
	countError = function(boundary: any): boolean
		local tries = reruns[safeErrorCtx] or 1
		if reruns[boundary] == nil then
			-- Boundaries that each fail once can all write what one computed reads, which isn't a cycle.
			table.clear(weak.compRuns)
		elseif tries >= RERUN_LIMIT then
			return false
		else
			tries += 1
		end
		reruns[boundary], reruns[safeErrorCtx], anyReruns = 1, tries, true
		return true
	end,
	runProtected = (function()
		-- The plain error of the call that just failed.
		local caught: unknown = nil
		const function onError(err: unknown): unknown
			caught = Context._internal.untraced(err)
			return traceback(err)
		end
		return function(tryFn: () -> any, onEffectError: (unknown) -> boolean?): (boolean, any, any)
			const mark, self, pOwner, pSet, pEval = abandoned, curNode, curOwner, ownerSet, evalNode
			const pCtx = if hasContexts then currentContext() else nil
			setCtx({ parent = pCtx, key = safeErrorCtx, value = onEffectError })
			const ok, result = xpcall(tryFn, onError)
			const message = caught
			caught = nil
			setCtx(pCtx)
			checkKept(mark)
			if ok then
				return true, result, self
			elseif type(result) == "string" then
				-- A fallback gets the plain error to show or act on, so the trace goes to the output for debugging.
				warn(`[Flux] Flux.safe caught an error:\n{result}`)
			end
			restore(true, self, pOwner, pSet, pCtx, pEval, nil)
			if self and hasCompOwned and ownedNodes ~= nil and ownedNodes[self] ~= nil then
				disposeChildren(self, self[VALUE], false)
			end
			-- At the stack limit the handler above can't run, and only `result` says what happened.
			return false, if message == nil then result else message, if self and self[FN] ~= nil then self else nil
		end
	end)(),
	recover = function(owner: any, handler: (unknown, () -> ()) -> any, err: unknown, reset: () -> ()): any
		const mark, n, pOwner, pSet, pEval = abandoned, curNode, curOwner, ownerSet, evalNode
		if pEval == nil and n ~= nil and n ~= runningEffect then
			evalNode = n
		end
		orderedReader, curNode, curChildren, curOwner, ownerSet, ownExtra = NO_READER, nil, nil, owner, true, true
		const ok, result = pcall(handler, err, reset)
		checkKept(mark)
		curNode, evalNode, curChildren, curOwner, ownerSet, ownExtra =
			n, pEval, nil, pOwner, pSet, pSet or currentContext() ~= nil
		if not ok then
			error(result, 0)
		end
		return result
	end,
})
-- A named function keeps `Flux.safe` documented by LuauDocs, which can't follow a value returned by `create`.
const function safeImpl(tryFn: any, fallback: any, equals: any): any
	return safeBoundary(tryFn, fallback, equals)
end

const function disposeFastBindEntries(
	list: { any },
	fromIdx: number,
	toIdx: number,
	step: number,
	skipSrc: any,
	fallback: (any) -> ()
)
	const checkPrunes = weak.hasPrunes
	for i = fromIdx, toIdx, step do
		const item = list[i]
		if not item then
			continue
		end
		const it = type(item)
		if it == "table" then
			const fn = rawget(item, 1)
			local fastSrc: any = nil
			local fastBack = 0
			if fn == PROP_TAG and rawget(item, 2) == INF then
				fastSrc, fastBack = item[E_SRC1], item[E_SRC1 + 1]
				item[E_FN], item[STAMP], item[E_SRC1], item[7] = nil, INF, nil, nil
			elseif
				fn == FN_PROP_TAG
				and rawget(item, 2) == INF
				and not (hasEffOwned and ownedNodes ~= nil and ownedNodes[item] ~= nil)
			then
				if hasEffContext and item.ctx ~= nil then
					item.ctx = nil
					const ce = weak.ctxEffs
					if ce ~= nil then
						ce[item] = nil
					end
				end
				const nsrc = item[E_NSRC]
				if nsrc == E_SRC1 + 2 and item[7] ~= nil then
					fastSrc, fastBack = item[E_SRC1], item[E_SRC1 + 1]
					item[E_FN], item[STAMP], item[E_NSRC], item[E_SRC1], item[7], item[8], item[10] =
						nil, INF, DISPOSED_NSRC, nil, nil, nil, nil
				else
					if item.fn == nil then
						item[E_FN], item[STAMP], item[E_NSRC], item[7], item[8], item[10] =
							nil, INF, DISPOSED_NSRC, nil, nil, nil
					else
						item[E_FN], item[STAMP], item[E_NSRC], item.ref, item.fn, item.val =
							nil, INF, DISPOSED_NSRC, nil, nil, nil
					end
					for j = nsrc - 2, E_SRC1, -2 do
						const src = item[j]
						if src and src ~= TOMB and (skipSrc == nil or src ~= skipSrc) then
							unsubSignalFast(src, item, item[j + 1], checkPrunes)
						end
						item[j], item[j + 1] = nil, nil
					end
					continue
				end
			elseif fn == nil and rawget(item, 2) == INF then
				if item.promoted ~= nil then
					fallback(item)
				end
				continue
			else
				const disc = item.Disconnect
				if type(disc) == "function" then
					disc(item)
					continue
				end
				fallback(item)
				continue
			end
			if fastSrc and fastSrc ~= TOMB and (skipSrc == nil or fastSrc ~= skipSrc) then
				unsubSignalFast(fastSrc, item, fastBack, checkPrunes)
			end
			continue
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

do
	local spareOwned: any = nil
	const ownSave: { any } = {}
	api.commitInstClean = function(owner: any, obj: any, isClean: boolean)
		if not anyCleanups then
			anyCleanups = true
		end
		const h = owner[HEIGHT]
		if not h then
			const c = owner.owned
			if c == nil then
				owner.owned = if isClean then obj else { 1, fns = { obj } }
				return
			end
			if c[1] == weak.instCleanTag or c[1] == weak.coalescedCleanTag then
				if spareOwned ~= nil then
					const box = spareOwned
					spareOwned = nil
					const fns = box.fns
					fns[1], fns[2] = c, obj
					owner.owned = box
					return
				end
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
	end
	api.coalesceInstClean = function(
		owner: any,
		inst: Instance,
		props: { [any]: any },
		seqKids: number,
		clean: { any },
		cleanLen: number,
		icMap: { [any]: any },
		recycleClean: ({ any }) -> ()
	): boolean
		const h = owner[HEIGHT]
		const icTag, icCoalTag = weak.instCleanTag, weak.coalescedCleanTag
		local fns: { any }? = nil
		local c: any = nil
		local isDirectOwned = false
		if not h then
			c = owner.owned
			if c == nil then
				return false
			elseif c[1] == icTag or c[1] == icCoalTag then
				if seqKids ~= 1 or c[2] ~= props[1] then
					return false
				end
				isDirectOwned = true
			else
				fns = c.fns
			end
		elseif h == SCOPE then
			c = owner[SCOPE_OWN]
			if not c then
				return false
			end
			fns = c.fns
		else
			return false
		end
		local base = 0
		if not isDirectOwned then
			if fns == nil then
				return false
			end
			const n = #fns
			if n < seqKids then
				return false
			end
			base = n - seqKids
			for i = 1, seqKids do
				const entry = fns[base + i]
				const child = props[i]
				if entry == child then
					continue
				end
				if type(entry) ~= "table" then
					return false
				end
				const et = rawget(entry, 1)
				if (et ~= icTag and et ~= icCoalTag) or entry[2] ~= child then
					return false
				end
			end
		end
		const ownN = cleanLen - 2
		for i = 1, ownN do
			ownSave[i] = clean[2 + i]
		end
		local w, anyAbsorbed = 2, false
		for i = 1, seqKids do
			const child = props[i]
			const entry = if isDirectOwned then c else (fns :: { any })[base + i]
			if entry ~= child then
				anyAbsorbed = true
				icMap[child] = clean
				const en = #entry
				if entry[1] == icTag then
					const count = en - 2
					if count > 0 then
						table.move(entry, 3, en, w + 1, clean)
						w += count
					end
					table.clear(entry)
				else
					for j = 3, en do
						const b = entry[j]
						w += 1
						clean[w] = b
						if type(b) == "table" and rawget(b, 2) == INF then
							const tag = rawget(b, 1)
							const t = if tag == PROP_TAG
								then b[7]
								elseif tag == FN_PROP_TAG then (if b[E_NSRC] == E_SRC1 + 2 and b[7] ~= nil
									then b[8]
									else b.ref)
								else nil
							if t ~= nil and t ~= child and icMap[t] == entry then
								icMap[t] = clean
							end
						end
					end
					table.clear(entry)
				end
				recycleClean(entry)
			end
		end
		for i = 1, ownN do
			w += 1
			clean[w] = ownSave[i]
			ownSave[i] = nil
		end
		local stored: any = inst
		if w > 2 then
			if anyAbsorbed then
				clean[1] = icCoalTag
			end
			clean[2] = inst
			icMap[inst] = clean
			stored = clean
		else
			recycleClean(clean)
		end
		if isDirectOwned then
			owner.owned = if stored == clean then clean else { 1, fns = { inst } }
		else
			const list = fns :: { any }
			for i = base + 1, base + seqKids do
				list[i] = nil
			end
			list[base + 1] = stored
		end
		weak.lastScopedInst[1] = inst
		return true
	end
end

return table.freeze({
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
	After a dependency changes, it re-evaluates in the next flush if something live reads it, and otherwise not until it
	is read. Runs `equals` (default SameValueZero, so `NaN == NaN` does not re-propagate; pass `false` to always
	propagate) untracked to keep the previous cached value and stop propagation when unchanged. Live self-cycles throw a cycle error; dormant or unobserved self-reads keep
	their cached value until observed. `fn` can't yield.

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
	scope or stopped manually with `node:Destroy()`. `fn` can't yield: use `Flux.listen` or `Flux.async` for code that
	waits.

	```luau
	Flux.effect(function()
		print("count is", count())
	end)
	```

	[Open Documentation](https://flux.kohl.gg/guide/concepts/effects)
	]]
	effect = effectImpl :: (fn: (() -> ...unknown) | ((prev: nil) -> ...unknown)) -> Node<nil>,
	--[[
	Creates a signal as a plain `(getter, setter)` pair, with no node methods (`Destroy`, `onObserved`, and so on). Uses
	SameValueZero equality (`NaN == NaN` does not re-propagate) unless `equals` is given. Meant for large graphs that
	don't touch UI. For UI, use `Flux.signal`, which binds to a property faster.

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
	Creates a computed and returns only its tracked getter function. Owned by the active scope or reaction like
	`Flux.computed`, with the same SameValueZero default equality and cycle rules. Meant for large graphs that don't
	touch UI.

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
	Creates an effect without returning a node. Owned by the active scope or reaction like `Flux.effect`, and warns when
	created outside one because it can never be stopped.

	```luau
	const scope = Flux.scope(function()
		const count, setCount = Flux.createSignal(0)
		Flux.createEffect(function()
			print("count is", count())
		end)
		setCount(1)
	end)
	Flux.flush() -- prints "count is 1"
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
	Groups the writes inside `fn` and flushes pending [effects](https://flux.kohl.gg/guide/concepts/effects) once,
	synchronously, when the outermost batch exits. Forwards all return values from `fn`, which can't yield.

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
	Runs `fn` in a new owner [scope](https://flux.kohl.gg/guide/concepts/scopes) and returns `(scope, ...)` with all
	values returned by `fn`. Calling `scope:Destroy()` tears down every computed, effect, instance, and `cleanup`
	created inside `fn`. `fn` can't yield.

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
	`unknown` for additional results. `fn` can't yield.

	[Open Documentation](https://flux.kohl.gg/guide/concepts/scopes#capturing-the-active-scope)
	]]
	here = function(): Here
		if currentOwner() == nil then
			error("Flux.here() must be called inside a reactive scope, computed, or effect", 2)
		end
		const inner = { nil, SCOPE, INF, true, true, false }
		attachChild(inner, true)
		const home: any = setmetatable({ inner }, Node)
		const function runHere(fn: () -> ...unknown): ...unknown
			if inner[SCOPE_ALIVE] then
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
	already destroyed, anything created inside `fn` disposes as soon as `fn` finishes. `fn` can't yield.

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
	raw = (function(o: any): any
		const t = type(o)
		if t == "table" and getmetatable(o) == SignalMT then
			return o[1][VALUE]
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
	effect created inside it throws. `err` is the error as thrown, and its stack trace goes to the output. Partial child
	scopes and cleanups from `tryFn` dispose before `fallback` runs.
	Recovers automatically on tracked dependency changes or when `reset()` is called asynchronously or from an event
	handler (calling `reset()` synchronously inside `fallback` warns and is ignored).

	```luau
	const view = Flux.safe(Inventory, function(err, reset)
		return Flux.new "TextButton" { Text = `Try again: {err}`, Activated = reset }
	end)
	```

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
		sameValue = function(a: any, b: any): boolean
			if rawequal(a, b) then
				return true
			elseif type(a) == "number" then
				return a ~= a and type(b) == "number" and b ~= b
			elseif (type(a) == "table" or type(a) == "userdata") and type(b) == type(a) then
				return if curNode ~= nil then checkEquals(sameVal, a, b) else a == b
			end
			return false
		end,
		new = function(obj: any): any
			return if isNode(obj) then obj elseif type(obj) == "function" then computedImpl(obj) else signalImpl(obj)
		end,
		isDynamic = isReactive,
		isRawStale = function(inner: any): boolean
			if fanoutSig ~= nil then
				materializeFanout()
			end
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
		rawSignal = function(init: any): any
			return { init, false, 0, false }
		end,
		wrapSignal = function(inner: any): any
			return setmetatable({ inner }, SignalMT)
		end,
		wrapReadOnlySignal = function(raw: any): any
			const inner = if isNodeMT(getmetatable(raw)) then rawget(raw, 1) else raw
			return setmetatable({ inner }, ReadOnlySignalMT)
		end,
		disposeRawSignal = disposeOne,
		computedGet = ComputedMT.get,
		syncEffect = function(fn: () -> ()): (boolean, any)
			const n: any = { fn, INF, INF, E_SRC1, nil, nil }
			const pCtx = currentContext()
			if pCtx ~= nil then
				const ce: { [any]: boolean } = weak.ctxEffs or setmetatable({}, weak.wk) :: any
				n.ctx, weak.ctxEffs, ce[n], hasEffContext, slowPost = pCtx, ce, true, true, true
				syncSlow()
			end
			return execEffect(n, true)
		end,
		-- Flips the two keys a selection change touches. Only the selector's own watcher may call it during a flush, since
		-- nothing it notifies can be the running effect; anything else returns false and takes the general path.
		setKeyPair = function(off: any, on: any): boolean
			if not flushing or curNode == nil or curNode ~= runningEffect or nestedRunning ~= 0 then
				return false
			end
			if fanoutSig ~= nil then
				materializeFanout()
			end
			const ep = epoch + 1
			epoch, orderedReader = ep, NO_READER
			const q = queue
			const qt = notifySelSig(off, false, ep, q, queueTail)
			queueTail = notifySelSig(on, true, ep, q, qt)
			return true
		end,
		-- What a new list passes to `setRowSignals` as `born`. One made during a run is newer than that run, even
		-- in the same epoch.
		bornAt = function(): number
			return if evalNode ~= nil or curNode ~= nil then epoch + 0.5 else epoch
		end,
		-- The positions of removed rows changed too: they are gone.
		noteRemovedRows = function(buf: { any }, born: number)
			if weak.isReading() then
				epoch += 1
				if flushing then
					checkHeap, orderedReader = true, NO_READER
					syncSlow()
				end
				weak.logMove(buf, epoch, born)
			end
		end,
		setRowSignals = function(buf: { any }, count: number, born: number)
			if count <= 0 then
				return
			end
			if fanoutSig ~= nil then
				materializeFanout()
			end
			const ep = epoch + 1
			epoch = ep
			const isFlushing = flushing
			if isFlushing then
				orderedReader = NO_READER
				if curNode ~= nil or runningEffect ~= noEffect or nestedRunning ~= 0 then
					checkHeap = true
					syncSlow()
				end
			end
			if weak.isReading() then
				weak.logMove(buf, ep, born)
			end
			local woke = false
			for i = 1, count, 2 do
				const node = buf[i]
				const obs = node[OBSERVERS]
				if obs == nil then
					continue
				end
				node[VALUE], node[SIG_CHANGED] = buf[i + 1], ep
				if obs ~= false then
					woke = true
					markObservers(node, obs)
				end
				markSelf(node)
			end
			if woke and not isFlushing and wakeHook ~= nil then
				(wakeHook :: () -> ())()
			end
		end,
		mountKeyedRow = (function()
			const pLast = weak.lastScopedInst
			return function(
				held: any,
				value: any,
				hasItems: boolean,
				keyedByValue: boolean,
				index: any,
				map: (any, any) -> any
			): (boolean, any, any, any, boolean)
				const s: any = { held, false, 0, false }
				const node = setmetatable({ s }, SignalMT)
				const pCtx = if hasContexts then currentContext() else nil
				if pCtx ~= nil then
					s.ctx = pCtx
				end
				const itemNode: any = if hasItems then setmetatable({ { value, false, 0, false } }, SignalMT) else nil
				const a = if hasItems then node elseif keyedByValue then node else index
				const b = if hasItems then itemNode elseif keyedByValue then value else node
				const mark, pNode, pOwner, pSet, pEval, pCh =
					abandoned, curNode, curOwner, ownerSet, evalNode, curChildren
				pLast[1] = nil
				orderedReader, curNode, curOwner, ownerSet, ownExtra, curChildren = NO_READER, nil, s, true, true, nil
				const ok, mapped = pcall(map, a, b)
				checkKept(mark)
				curNode, curOwner, ownerSet, evalNode, curChildren = pNode, pOwner, pSet, pEval, sameList(pOwner, pCh)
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
		onInternalDestroy = function(nodeObj: any, fn: () -> ())
			const n = rawget(nodeObj, 1)
			if n == nil or isDisposed(n) then
				fn()
				return
			end
			const prev = n.onDispose
			weak.hasInternalDispose = true
			if prev == nil then
				n.onDispose = fn
			else
				n.onDispose = function()
					prev()
					fn()
				end
			end
		end,
		onInternalDestroyLast = function(nodeObj: any, fn: () -> ())
			const n = rawget(nodeObj, 1)
			if n == nil or isDisposed(n) then
				weak.runInternalDispose(fn)
				return
			end
			const prev = n.onDisposeLast
			weak.hasInternalDispose = true
			if prev == nil then
				n.onDisposeLast = fn
			else
				n.onDisposeLast = function()
					prev()
					fn()
				end
			end
		end,
		offInternalDestroy = function(nodeObj: any, fn: () -> ())
			const n = rawget(nodeObj, 1)
			if n ~= nil and n.onDisposeLast == fn then
				n.onDisposeLast = nil
			end
		end,
		registerFastSelector = function(watcherInner: any, sel: any)
			if watcherInner ~= nil and watcherInner[E_FN] ~= nil then
				watcherInner.sel = sel
				if not hasFastBinds then
					hasFastBinds = true
					syncSlow()
				end
			end
		end,
		fastSelectorGet = (function()
			const fnProbe = weak.fnProbe
			return function(self: any, key: any): boolean
				if fanoutSig ~= nil then
					materializeFanout()
				end
				const wi = self[1]
				if wi ~= nil and wi[STAMP] ~= 0 then
					const s = self[2][key]
					if s ~= nil then
						const i = curIdx
						if orderedReader[i] == s then
							curIdx = i + 2
							return s[VALUE]
						end
						const r = curNode
						if r ~= nil then
							if r[i] == s then
								curIdx = i + 2
								return s[VALUE]
							end
							if r == fnProbe and i == E_SRC1 then
								r[E_SRC1], curIdx = s, E_SRC1 + 2
								return s[VALUE]
							end
							if s[SEEN] ~= curRun then
								track(s)
							end
						end
						return s[VALUE]
					end
					const r = curNode
					const kt = type(key)
					if (kt == "number" and key == key) or kt == "string" or kt == "boolean" then
						if r == nil then
							return self[3] == key
						end
						const nodes = self[2]
						if r == fnProbe and curIdx == E_SRC1 then
							const selected = self[3] == key
							const ns: any = { selected, false, 0, false, 0, prune = self[4], pruneArg = key }
							nodes[key], self[5] = ns, self[5] + 1
							r[E_SRC1], curIdx = ns, E_SRC1 + 2
							if not weak.hasPrunes then
								weak.hasPrunes = true
							end
							return selected
						end
						const selected = self[3] == key
						const ns: any = { selected, false, 0, false }
						nodes[key], self[5] = ns, self[5] + 1
						const val = getSignal(ns)
						if livePull or r[HEIGHT] == INF or r[OBSERVERS] ~= false then
							if isNodeObserved(ns) then
								ns.prune = self[4]
								ns.pruneArg = key
								weak.hasPrunes = true
							else
								pushPrune(ns, self._evictSlot, key)
							end
						else
							self._pending[ns] = key
							setSignal(self._sweepSignal, true, true)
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
		commitInstClean = api.commitInstClean,
		coalesceInstClean = api.coalesceInstClean,
		takeFastBinds = function(nodeObj: any): { any }?
			const s = rawget(nodeObj, 1)
			if s == nil then
				return nil
			end
			if fanoutSig == s then
				materializeFanout()
			end
			if not isNodeObserved(s) then
				return nil
			end
			const obs = s[OBSERVERS]
			local list: any, first, last = s, SIG_OBS1, 0
			if not s[HEIGHT] then
				if type(obs) ~= "number" then
					if obs[E_FN] == PROP_TAG then
						return { obs }
					end
					return nil
				end
				last = obs + SIG_OBS0
			elseif obs[HEIGHT] then
				if obs[E_FN] == PROP_TAG then
					return { obs }
				end
				return nil
			else
				list, first, last = obs, OBS1, obs[1]
			end
			local found: { any }? = nil
			for i = first, last do
				const o = list[i]
				if o ~= nil and o[E_FN] == PROP_TAG then
					if found == nil then
						found = { o }
					else
						found[#found + 1] = o
					end
				end
			end
			return found
		end,
		createSelectorNode = function(selected: boolean, evictFn: (any) -> (), slot: any): (any, boolean, boolean)
			const s: any = { selected, false, 0, false }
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
					pushPrune(s, evictFn, slot)
				end
				return s, val, true
			end
			return s, val, false
		end,
		getRawSignal = getSignal,
		setRawSignal = setSignal,
		evictRawSignal = function(s: any)
			if s ~= nil and s[OBSERVERS] ~= nil then
				if fanoutSig == s then
					materializeFanout()
				end
				if s[OBSERVERS] == false and curNode == nil and not flushing then
					-- Nothing reads this key now. The new epoch makes a dormant reader re-check before it reconnects.
					epoch += 1
					table.clear(s)
				else
					setSignal(s, false, true)
					disposeOne(s)
				end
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
		destroyRowsBatch = (function()
			const destroyInstance, selfRem, kindOfFn = Clean.destroyInstance, weak.selfRemoved, Clean.kindOf
			local curDisposeExtra: (any) -> () = nil :: any
			local curMarkSelfRem, curAllGone = false, true
			local curIcTag: any, curIcCoalTag: any, curIcMap: any, curFallback: (any) -> () = nil, nil, nil, nil :: any
			const function unlinkRowSignalObs(s: any, rootInst: any)
				if fanoutSig == s then
					materializeFanout()
				end
				const obs = s[OBSERVERS]
				if obs ~= nil and obs ~= false then
					if type(obs) ~= "number" then
						if (obs[E_FN] ~= PROP_TAG or obs[7] ~= rootInst) and not isDisposed(obs) then
							weak.removeSource(obs, s)
						end
					else
						for i = SIG_OBS1, obs + SIG_OBS0 do
							const o = s[i]
							if o ~= nil and not isDisposed(o) then
								weak.removeSource(o, s)
							end
						end
					end
				end
				table.clear(s)
				s[SIG_OBS1] = epoch + 1
			end
			const function destroySingleOwned(s: any, item: any, isIc: boolean)
				const inst: any = if isIc then item[2] else item
				if isIc and inst then
					item[2] = false
					curIcMap[inst] = nil
					disposeFastBindEntries(item, #item, 3, -1, s, curFallback)
					table.clear(item)
				end
				if inst then
					if curMarkSelfRem then
						selfRem[inst] = inst.Parent
					end
					destroyInstance(inst)
				end
				unlinkRowSignalObs(s, inst)
			end
			const function destroyRow(row: any)
				const s: any = row[1][1]
				if s ~= nil and s[OBSERVERS] ~= nil then
					const owned = s.owned
					const ps = weak.parents
					if
						owned ~= nil
						and not hasHooks
						and not hasDestroys
						and not hasSigEquals
						and not weak.hasInternalDispose
						and (ps == nil or ps[s] == nil)
					then
						const icTag, icCoalTag = curIcTag, curIcCoalTag
						if owned[1] == icTag or owned[1] == icCoalTag then
							s.owned = nil
							destroySingleOwned(s, owned, true)
						elseif owned[1] == 1 and owned.fns ~= nil and #owned.fns == 1 then
							const item = owned.fns[1]
							const it = if type(item) == "table" then rawget(item, 1) else nil
							const isIc = it == icTag or it == icCoalTag
							if isIc or kindOfFn(item) == "Instance" then
								s.owned = nil
								destroySingleOwned(s, item, isIc)
							else
								disposeOne(s)
							end
						else
							if curMarkSelfRem and owned.fns ~= nil then
								for _, item in owned.fns do
									const it = if type(item) == "table" then rawget(item, 1) else nil
									const inst: any = if it == icTag or it == icCoalTag
										then item[2]
										elseif kindOfFn(item) == "Instance" then item
										else nil
									if inst then
										selfRem[inst] = inst.Parent
									end
								end
							end
							disposeOne(s)
						end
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
					curDisposeExtra(row[3])
				end
				if curAllGone and (row[8] == 0 or row[3].Parent ~= nil) then
					curAllGone = false
				end
			end
			return function(
				rows: { [any]: any }?,
				disposeExtra: (any) -> (),
				keepGen: number?,
				keepParentClean: boolean?,
				order: { any }?,
				orderIsRow: boolean?
			): (number, number, boolean)
				const pExtra, pMark, pGone = curDisposeExtra, curMarkSelfRem, curAllGone
				curDisposeExtra, curMarkSelfRem, curAllGone = disposeExtra, keepParentClean == true, true
				curIcTag, curIcCoalTag, curIcMap, curFallback =
					weak.instCleanTag, weak.coalescedCleanTag, weak.instCleanMap, weak.disposeFallbackFn :: (any) -> ()
				local liveN, removed = 0, 0
				const depth = weak.pruneDefer
				weak.pruneDefer = depth + 1
				if order ~= nil and keepGen == nil then
					if rows == nil then
						for idx = #order, 1, -1 do
							const row = order[idx]
							destroyRow(row)
						end
					else
						if orderIsRow then
							for idx = #order, 1, -1 do
								const row = order[idx]
								const key = row[7]
								if rows[key] == row then
									rows[key] = nil
									destroyRow(row)
								end
							end
						else
							for idx = #order, 1, -1 do
								const key = order[idx]
								const row = rows[key]
								if row ~= nil then
									rows[key] = nil
									destroyRow(row)
								end
							end
						end
						for k, row in rows do
							rows[k] = nil
							destroyRow(row)
						end
					end
				elseif rows ~= nil then
					for k, row in rows do
						if keepGen ~= nil then
							-- A cleanup below can run the list again, which gives the rows it keeps a higher number.
							if row[4] >= keepGen then
								liveN += 1
								continue
							end
							rows[k] = nil
							removed += 1
						end
						destroyRow(row)
					end
					if keepGen == nil then
						table.clear(rows)
					end
				end
				const allGone = curAllGone
				curDisposeExtra, curMarkSelfRem, curAllGone, weak.pruneDefer = pExtra, pMark, pGone, depth
				if pendingPrunes ~= nil then
					maybeFlushPrunes()
				end
				return liveN, removed, allGone
			end
		end)(),
		disposePlainSignals = function(nodes: { [any]: any })
			for _, s in nodes do
				if fanoutSig == s then
					materializeFanout()
				end
				const obs = s[OBSERVERS]
				if obs == false then
					table.clear(s)
				elseif obs ~= nil then
					disposeOne(s)
				end
			end
			table.clear(nodes)
		end,
		flatArrays = weak.flatArrays,
		selfRemoved = weak.selfRemoved,
		resolveGetter = api.resolveGetter,
		resolveRawSignal = api.resolveRawSignal,
		isRawSignalSetter = api.isRawSignalSetter,
		bindRawPropSub = api.bindRawPropSub,
		bindSignalProp = api.bindSignalProp,
		setBindErrorHook = function(fn: ((any, any) -> ())?)
			weak.bindOnError = fn
		end,
		hasNodeHooks = function(nodeObj: any): boolean
			const s = rawget(nodeObj, 1)
			return s ~= nil and s.hooks ~= nil
		end,
		propBindTag = PROP_TAG,
		fnBindTag = FN_PROP_TAG,
		bindPropFn = function(
			fn: (any) -> any,
			instRef: any,
			prop: string,
			isAttr: boolean,
			isDirect: boolean?,
			hasSkip: boolean?,
			skipVal: any?
		): (boolean, any, boolean)
			if hasZeroWrapper then
				const rawNode, isSig, sigVal = api.resolveGetter(fn)
				if rawNode ~= nil then
					const initVal, version = if isSig then sigVal else untrack(fn), weak.versionOf(rawNode)
					const target = if isDirect then instRef else resolveTarget(instRef)
					if target ~= nil and not (hasSkip and initVal == skipVal) then
						writeTarget(target, prop, initVal, isAttr)
					end
					const e = api.bindRawPropSub(rawNode, instRef, prop, isAttr)
					if e ~= nil and target ~= nil and weak.versionOf(rawNode) ~= version then
						-- A listener reacted to the first write by changing the source.
						writeTarget(target, prop, untrack(fn), isAttr)
					end
					return true, e, hasHooks and (not isSig or rawNode.hooks ~= nil)
				end
			end
			if not hasFastBinds then
				hasFastBinds = true
				syncSlow()
			end
			const fnTag = FN_PROP_TAG
			const useProbe = not weak.fnProbeBusy
			const probe: any = if useProbe then weak.fnProbe else { fnTag, INF, INF, E_SRC1, nil, nil }
			local ok, nextVal: any, idx, newList: any, wasSelf, probeChildren: any = false, nil, 0, nil, false, false
			if useProbe then
				weak.fnProbeBusy = evalNode or runningEffect or true
				probe[E_FN], probe[E_NSRC], probe[E_SRC1] = fnTag, E_SRC1, nil
			end
			const pCtx = if hasContexts then currentContext() else nil
			const pNode, pIdx, pNew, pRun, pEval = curNode, curIdx, curNew, curRun, evalNode
			const pPullSelf, pLivePull, pOwner, pSet, pCh = pullSelfNode, livePull, curOwner, ownerSet, curChildren
			const mark, pRunning, pSelf = abandoned, runningEffect, selfWritten
			local isRetry = false
			while not ok do
				curOwner, ownerSet, evalNode = nil, false, probe
				orderedReader, ownExtra, runningEffect, selfWritten, curNode, curIdx, curNew, curRun, curChildren =
					NO_READER, pCtx ~= nil, noEffect, nil, probe, E_SRC1, nil, -1, nil
				if pEval == nil and pOwner == nil and not flushing then
					ok, nextVal = weak.callOutside(probe, fn, nil)
				else
					ok, nextVal = pcall(fn, nil)
					checkKept(mark)
				end
				idx, newList, wasSelf = curIdx, curNew, selfWritten == probe
				runningEffect, selfWritten = pRunning, if wasSelf or selfWritten == nil then pSelf else selfWritten
				curNode, curIdx, curNew, curRun, evalNode, curOwner, ownerSet, curChildren =
					pNode, pIdx, pNew, pRun, pEval, pOwner, pSet, sameList(pOwner, pCh)
				pullSelfNode, livePull, ownExtra = pPullSelf, pLivePull, pSet or pCtx ~= nil
				probeChildren = if ownedNodes ~= nil then ownedNodes[probe] or false else false
				if not ok then
					if weak.hasPrunes and idx > E_SRC1 then
						for i = E_SRC1, idx - 2, 2 do
							const s = probe[i]
							if s and s[OBSERVERS] == false and s.prune ~= nil then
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
					probe[E_FN] = if useProbe then fnTag else nil
					if probeChildren and ownedNodes ~= nil then
						ownedNodes[probe] = nil
					end
					if useProbe then
						weak.fnProbeBusy = false
					end
					if probeChildren then
						disposeDeferred(probeChildren, nil, true)
					elseif pendingPrunes ~= nil then
						maybeFlushPrunes()
					end
					if weak.outdated ~= probe or isRetry then
						return false, nextVal, false
					end
					-- It may only have failed because of an old position.
					weak.outdated, isRetry, probe[E_FN] = nil, true, fnTag
					if useProbe then
						weak.fnProbeBusy = pEval or pRunning or true
					end
				end
			end
			const target = if isDirect then instRef else resolveTarget(instRef)
			if idx == E_SRC1 and newList == nil and probeChildren == false then
				if useProbe then
					probe[E_FN], weak.fnProbeBusy = fnTag, false
				end
				if target ~= nil and not (hasSkip and nextVal == skipVal) then
					writeTarget(target, prop, nextVal, isAttr)
				end
				return true, nil, false
			end
			local e: any, hookedSrc: boolean
			if idx == E_SRC1 + 2 and newList == nil and probeChildren == false and not probe[E_SRC1][HEIGHT] then
				const s = probe[E_SRC1]
				probe[E_SRC1] = nil
				if useProbe then
					probe[E_FN], weak.fnProbeBusy = fnTag, false
				end
				e = { fnTag, INF, INF, E_SRC1 + 2, s, 0, fn, instRef, prop, nextVal }
				e[E_SRC1 + 1], hookedSrc = subscribe(s, e), hasHooks and s.hooks ~= nil
				if not isDirect and type(instRef) == "table" and getmetatable(instRef) == weak.weakV then
					e.weak, e[11] = true, true
				end
				if isAttr then
					e.attr, e[11] = true, true
				end
			else
				-- Two sources fit before this has to grow.
				e = {
					fnTag,
					INF,
					INF,
					E_SRC1,
					nil,
					nil,
					nil,
					nil,
					fn = fn,
					ref = instRef,
					prop = prop,
					val = nextVal,
				}
				if probeChildren then
					const on = ownedNodes
					on[e], on[probe] = probeChildren, nil
				end
				if isAttr then
					e.attr = true
				end
				for i = E_SRC1, idx - 2, 2 do
					e[i], probe[i] = probe[i], nil
				end
				if useProbe then
					probe[E_FN], weak.fnProbeBusy = fnTag, false
				end
				if idx ~= E_SRC1 or newList ~= nil then
					reconcile(e, E_NSRC, E_SRC1, if newList then newList[1] else idx, newList, true)
				end
				hookedSrc = probeChildren ~= false
				if not hookedSrc and hasHooks then
					for i = E_SRC1, e[E_NSRC] - 2, 2 do
						const s = e[i]
						if s and (s.hooks ~= nil or s[HEIGHT]) then
							hookedSrc = true
							break
						end
					end
				end
			end
			if pCtx ~= nil then
				const ce: { [any]: boolean } = weak.ctxEffs or setmetatable({}, weak.wk) :: any
				e.ctx, weak.ctxEffs, ce[e], hasEffContext, slowPost = pCtx, ce, true, true, true
				syncSlow()
			end
			if target ~= nil and not (hasSkip and nextVal == skipVal) then
				writeTarget(target, prop, nextVal, isAttr)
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
		disposeRaw = function(inner: any)
			if inner == nil then
				return
			end
			const fn = inner[E_FN]
			if fn == nil then
				return
			elseif fn == PROP_TAG then
				const s = inner[E_SRC1]
				inner[E_FN], inner[STAMP], inner[E_NSRC], inner[E_SRC1] = nil, INF, DISPOSED_NSRC, nil
				if inner.origTag == nil then
					inner[7] = nil
				end
				if s and s ~= TOMB then
					unsubscribe(s, inner, inner[E_SRC1 + 1])
					if pendingPrunes ~= nil then
						maybeFlushPrunes()
					end
				end
				return
			elseif fn == FN_PROP_TAG and not (hasEffOwned and ownedNodes ~= nil and ownedNodes[inner] ~= nil) then
				const nsrc = inner[E_NSRC]
				if inner.fn == nil then
					inner[E_FN], inner[STAMP], inner[E_NSRC], inner[7], inner[8], inner[10] =
						nil, INF, DISPOSED_NSRC, nil, nil, nil
				else
					inner[E_FN], inner[STAMP], inner[E_NSRC], inner.ref, inner.fn, inner.val =
						nil, INF, DISPOSED_NSRC, nil, nil, nil
				end
				for i = nsrc - 2, E_SRC1, -2 do
					const s = inner[i]
					if s and s ~= TOMB then
						unsubscribe(s, inner, inner[i + 1])
					end
					inner[i], inner[i + 1] = nil, nil
				end
				maybeFlushPrunes()
				return
			end
			api.runDisposer(inner, true)
		end,
		disposeBindList = function(list: { any }, startIdx: number, fallback: (any) -> ())
			const depth = weak.pruneDefer
			weak.pruneDefer = depth + 1
			disposeFastBindEntries(list, #list, startIdx, -1, nil, fallback)
			weak.pruneDefer = depth
			if pendingPrunes ~= nil then
				maybeFlushPrunes()
			end
		end,
		weakV = weak.weakV,
		hooksFlag = weak,
		newRunner = weak.newRunner,
		lastScopedInst = weak.lastScopedInst,
		setInstCleanHook = function(tag: any, coalescedTag: any, fn: (any) -> (), map: any, fallback: (any) -> ())
			weak.instCleanTag, weak.coalescedCleanTag, weak.instCleanFn, weak.instCleanMap, weak.disposeFallbackFn =
				tag, coalescedTag, fn, map, fallback
		end,
		versionOf = weak.versionOf,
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
		isCleanable = Clean.isCleanable,
		register = Clean.register,
		isolate = isolate,
		suspend = suspend,
		restore = restore,
		-- A read or flush that is still waiting on a yield counts, since only the next frame can give up on it.
		hasPending = function(): boolean
			return flushing or evalNode ~= nil or hasPending()
		end,
		flushFrame = flushFrame,
		-- Runs `fn` once when the next flush ends, waking the frame loop if nothing else is due. Only `Store` uses it, so
		-- there is one slot.
		afterFlush = function(fn: () -> ())
			settleFn = fn
			wakeIfPending()
		end,
		snapshot = function(): (any, any, boolean, any, any, any)
			return curNode, curOwner, ownerSet, if hasContexts then currentContext() else nil, evalNode, curChildren
		end,
		setWake = function(fn: (() -> ())?): (() -> ())?
			const p = wakeHook
			wakeHook = fn
			return p
		end,
		kindOf = Clean.kindOf,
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
				if not h or h == SCOPE or isDisposed(inner) then
					return false
				end
				if fanoutSig ~= nil then
					materializeFanout()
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
							local changed = if height then s[CHANGED] else stamp
							if height and changed and changed < 0 then
								changed = -changed - 1
							end
							if not changed or changed > st then
								return true
							end
						end
						return false
					end
					return false
				elseif liveMax == LIVE_MAX_IDLE then
					return false
				end
				const isEff = h == INF
				for i = if isEff then E_SRC1 else SRC1, inner[if isEff then E_NSRC else NSRC] - 2, 2 do
					const s = inner[i]
					if s[HEIGHT] and (s[STAMP] == 0 or (s[STAMP] > liveMax and s[STAMP] ~= epoch)) then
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
							and weak.readThisRunFrom(curNode, curIdx, curNew, curRun, inner)
						) or (nestedRunning > 0 and weak.scanOuterEffects(inner, nil, false))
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
		pruneWhenUnobserved = function(nodeObj: any, fn: () -> ()): () -> ()
			const inner = rawget(nodeObj, 1)
			if not inner or isDisposed(inner) then
				return function() end
			elseif isObserved(nodeObj) then
				return weak.watchUnobserved(nodeObj, fn)
			end
			local active, detach: (() -> ())? = true, nil
			pushPrune(true, function()
				if active and isObserved(nodeObj) then
					detach = weak.watchUnobserved(nodeObj, function()
						if active then
							fn()
						end
					end)
				elseif active then
					active = false
					fn()
				end
			end)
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
})
