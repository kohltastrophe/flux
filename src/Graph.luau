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
-- signal:   VALUE nil    CHANGED NOBS    SEEN                               | observers from SIG_OBS0+1
-- computed: VALUE HEIGHT STAMP OBSERVERS SEEN CHANGED FN NSRC NEXT CHILDREN | (source, back) from SRC1
-- effect:   E_FN  INF    STAMP E_NSRC    E_CHILDREN                         | (source, back) from E_SRC1
-- scope:    nil   SCOPE  INF   true      false false true false false CHILDREN
const VALUE, HEIGHT, STAMP, OBSERVERS, SEEN, CHANGED, FN, NSRC, NEXT, CHILDREN, SRC1 = 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11
const SIG_CHANGED, SIG_OBS0, SIG_OBS1, OBS1 = 3, 5, 6, 3
const E_FN, E_NSRC, E_CHILDREN, E_SRC1 = 1, 4, 5, 6
const INF, SCOPE, DEFERRED, STALE, ERRORED, LIVE_MAX_IDLE, LIVE_BASE = math.huge, -1, -1, -2, -3, -4, -1073741824
const RERUN_LIMIT, IDLE_IDX, DIVERGED, DISPOSED_NSRC = 100, 1, 2, 2 ^ 30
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
	-- The epoch when the last try of each of those began.
	triedAt: { [any]: number },
	eqSigs: { [any]: any },
	eqComps: { [any]: any },
	propTag: any,
	fnPropTag: any,
	fnProbe: any,
	-- What was running when the shared probe was taken, `true` for nothing, or false when it is free.
	fnProbeBusy: any,
	resetProbe: () -> any,
	stopJob: (string, boolean, thread, number, number, any, any, number, number, any, number, any) -> (string, any),
	nextSource: (node: any, from: number) -> number,
	yielded: string,
	dropReads: (depth: number, err: any) -> (),
	dropFrames: (depth: number) -> any,
	failNode: (node: any, err: any) -> (),
	versionOf: (node: any) -> number,
	-- The epoch when a list last moved its rows.
	movedAt: number,
	-- How often each list moved its rows during the outermost read or the flush, and each move's epoch with the list's
	-- `born`.
	moveCounts: { [any]: number },
	moveLog: { number },
	hasMoved: (since: number) -> boolean,
	isReading: () -> boolean,
	logMove: (key: any, ep: number, born: number) -> (),
	-- When each computed that was destroyed during a read went.
	goneAt: { [any]: number },
	changedAt: (s: any) -> number,
	-- While `isOutdated` settles what a reader read, the epoch from before the first of it moved.
	checkingFrom: number,
	hasNews: (node: any, orUnsettled: boolean?) -> boolean,
	-- For each reader, the moves that happened inside its reads. `due` lists the live ones, which `checkDue` checks once
	-- after they ran.
	moves: { [any]: { number } },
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
	finishScope: (any, any, any, any, boolean, number, any, any, any, boolean, ...any) -> (any, ...any),
	hasPrunes: boolean,
	hasHooks: boolean,
	hasContexts: boolean,
	pruneDefer: number,
	relaxLate: boolean,
	instCleanTag: any,
	instCleanFn: ((any) -> ())?,
	instCleanMap: any,
	disposeFallbackFn: ((any) -> ())?,
	lastScopedInst: any,
	ownerTokens: { [any]: any },
	weakV: any,
	flatArrays: { [any]: any },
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
		triedAt = setmetatable({}, wk) :: any,
		eqSigs = setmetatable({}, wk) :: any,
		eqComps = setmetatable({}, wk) :: any,
		propTag = table.freeze({}),
		fnPropTag = fnPropTag,
		fnProbe = { fnPropTag, INF, INF, E_SRC1, false, nil, nil } :: any,
		fnProbeBusy = false :: any,
		resetProbe = nil :: any,
		stopJob = nil :: any,
		nextSource = nil :: any,
		yielded = "effects and computeds can't yield; move the waiting work into task.spawn, Flux.listen, or Flux.async",
		dropReads = nil :: any,
		dropFrames = nil :: any,
		failNode = nil :: any,
		versionOf = nil :: any,
		movedAt = 0,
		moveCounts = setmetatable({}, wk) :: any,
		moveLog = {},
		hasMoved = nil :: any,
		isReading = nil :: any,
		logMove = nil :: any,
		goneAt = setmetatable({}, wk) :: any,
		changedAt = nil :: any,
		checkingFrom = INF,
		hasNews = nil :: any,
		moves = setmetatable({}, wk) :: any,
		due = {},
		sawOldPosition = nil :: any,
		checkDue = nil :: any,
		noteMove = nil :: any,
		held = {},
		isOutdated = nil :: any,
		outdated = nil :: any,
		compRuns = {} :: any,
		callOutside = nil :: any,
		bindOnError = nil :: ((any, any) -> ())?,
		firePrune = nil :: any,
		recheckWeak = nil :: any,
		dropHook = nil :: any,
		dropDestroy = nil :: any,
		runDisposer = nil :: any,
		finishScope = nil :: any,
		hasPrunes = false,
		hasHooks = false,
		hasContexts = false,
		pruneDefer = 0,
		relaxLate = false,
		instCleanTag = nil :: any,
		instCleanFn = nil :: ((any) -> ())?,
		instCleanMap = nil :: any,
		disposeFallbackFn = nil :: ((any) -> ())?,
		lastScopedInst = setmetatable({}, wv) :: any,
		ownerTokens = setmetatable({}, { __mode = "kv" }) :: any,
		weakV = wv,
		flatArrays = setmetatable({}, wk) :: any,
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
const reruns: { [any]: number } = {}
local anyReruns = false

local curNode: any, curIdx, curNew: any, curRun, runId = nil, IDLE_IDX, nil, -1, 0
-- During a height-ordered drain the previous sources of a live reader
-- have settled before it runs. Any write, height change, pull, or escape
-- revokes that shortcut for the rest of the callback.
const NO_READER: any = table.create(SRC1, false)
local orderedReader: any = NO_READER
local curOwner: any, curChildren: any, ownerSet, evalNode: any = nil, nil, false, nil
local runningEffect: any, noEffect: any, selfWritten: any = nil, nil, nil
-- What was reading when each computed that is still running started, outermost first.
const openReads: { any } = setmetatable({}, weak.weakV) :: any
local openN = 0
-- A yield can leave computeds half-evaluated. Dormant ones stamped up to this epoch run again when read.
local lostEpoch = 0
-- Counts the reads a frame gave up on. Code that saved the graph's state inside one must not put it back later.
local abandoned, hookDepth = 0, 0
const activeEffects: { [any]: RunningFrame }, outerSlot: RunningFrame = {}, { 0, nil, -1, true, false, -1, nil, 1 }
local nestedRunning, effEpoch, outerEpoch, pullSelfNode: any, livePull = 0, -1, -1, nil, false
local pendingPrunes: { any }?, settleFn: (() -> ())? = nil, nil
local liveSigEquals, liveCompEquals = 0, 0
local hasHooks, hasDestroys, anyCleanups, hasSigEquals, slowCommit, ownExtra, hasEffContext =
	false, false, false, false, false, false, false
local hasContexts, hasFastBinds, slowPost = false, false, false
const currentContext, addTrace = Context._internal.current, Context._internal.addTrace
const safeErrorCtx = Context.context(nil :: ((unknown) -> boolean)?)

const function hasPending(): boolean
	return heapMin ~= INF or queueHead <= queueTail or pendingPrunes ~= nil or settleFn ~= nil
end
const function wakeIfPending()
	if wakeHook ~= nil and not flushing and hasPending() then
		(wakeHook :: () -> ())()
	end
end
const function setCtx(frame: any)
	if hasContexts or frame ~= nil then
		Context._internal.setCurrent(frame)
	end
end
const function isNodeObserved(n: any): boolean
	const h = n[HEIGHT]
	if h == nil then
		const obs = n[OBSERVERS]
		return obs ~= nil and obs > 0
	end
	return h ~= INF and h ~= SCOPE and n[OBSERVERS] ~= nil and n[OBSERVERS] ~= false
end
const function isObserved(node: any): boolean
	return isNodeObserved(rawget(node, 1))
end
const function currentOwner(): any
	return if ownerSet then curOwner else (curNode or curOwner)
end
const function isDisposed(o: any): boolean
	const h = o[HEIGHT]
	return if h == nil then o[OBSERVERS] == nil else not o[if h == INF then E_FN else FN]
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
-- Queues `fn(arg)` for the end of the current work. A signal as `target` holds it until nothing observes that signal.
const function pushPrune(target: any, fn: any, arg: any)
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
const function checkKept(mark: number)
	if abandoned ~= mark then
		error(weak.yielded, 0)
	end
end
-- The child list to go on filling once a callback returns, unless the callback disposed its owner.
const function sameList(owner: any, list: any): any
	return if list ~= nil and owner[CHILDREN] == list then list else nil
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
		pushPrune(true, p, arg)
	end
end
Context._internal.onChange(function(active)
	hasContexts, curChildren, weak.hasContexts = active, nil, active
end)

const function recheckWave()
	checkHeap, orderedReader = true, NO_READER
end

const function invalidateQueued(node: any)
	orderedReader = NO_READER
	if node[NEXT] then
		checkHeap = true
	end
end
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
const function enqueueDirect(o: any)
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
end
const function enqueueRange(tbl: any, from: number, to: number)
	const hp, q = heap, queue
	local qt, hMin, hMax = queueTail, heapMin, heapMax
	for i = from, to do
		const o = tbl[i]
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
end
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
const function scanOuterEffects(node: any, targetEff: any?, mark: boolean): boolean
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
const function popOuterEffect(eff: any, frame: RunningFrame): boolean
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
	return eff
end

-- Returns a function that runs `fn(arg)` on its own thread, so a yield becomes an error naming the line that yielded
-- instead of leaving the graph suspended halfway through. Creating a thread costs more than most jobs, so the last one to
-- finish waits for the next call. Returns nil, the error, and what `resetProbe` returns for a yield, and false for an
-- error. With `goesOn`, whatever called this may handle the error and keep running, so its reads are kept.
const function newRunner(message: string, addTrace: boolean, goesOn: boolean): (fn: any, arg: any) -> (boolean?, ...any)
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
	function relaxHeight(root: any)
		const targetH = minNodeHeight(root)
		if targetH >= root[HEIGHT] then
			return
		elseif root[NEXT] then
			checkHeap, weak.relaxLate = true, true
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
					const mh = minNodeHeight(o)
					if mh < oh and o[NEXT] then
						checkHeap, weak.relaxLate = true, true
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

local runHookNow: (fn: () -> (), kind: string) -> ()
local endHooks: (...any) -> ()
local fireHook: (n: any, ...any) -> ()
do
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
		if abandoned == mark then
			curNode, evalNode, runningEffect, curOwner, ownerSet, ownExtra, curChildren =
				pNode, pEval, pRun, pOwner, pSet, pExtra, sameList(pOwner, pCh)
		end
	end
	runHookNow = withHookCtx :: any
	function endHooks()
		if hookDepth > 1 then
			hookDepth -= 1
			return
		elseif hookTail >= hookHead then
			withHookCtx(nil, nil)
		end
		hookDepth = 0
	end
	function fireHook(n: any)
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

-- Two readers usually list their sources in the same order, so a run of removals finds each edge next to the last one.
local fixBack: (moved: any, s: any, oldJ: number, j: number) -> ()
do
	local lastEdge = 0
	function fixBack(moved: any, s: any, oldJ: number, j: number)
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
end

local freeNew: { any }? = {}
local goLive: (any, any) -> boolean
local goDead: (any) -> ()

-- Subscription & live/dead --------------------------------------------------------------------------------------------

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

const function unsubSignalFast(s: any, obs: any, back: number, checkPrunes: boolean)
	const n = s[OBSERVERS]
	if n == back and (not hasHooks or back > 1 or s.hooks == nil) then
		s[back + SIG_OBS0], s[OBSERVERS] = nil, back - 1
		if checkPrunes and back == 1 and s.prune ~= nil then
			weak.firePrune(s)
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
const function finishGoDead(node: any, hooked: boolean)
	const st = node[STAMP]
	const running = curNode or evalNode
	if (st <= liveMax or (st > 0 and heapMin == INF)) and (running == nil or running[HEIGHT] == INF) then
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
	if node[NEXT] then
		checkHeap, weak.relaxLate = true, true
	else
		node[HEIGHT] = 1
	end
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
	const function finishGoLive(node: any, last: number, hooked: boolean)
		const st = node[STAMP]
		if st == epoch then
			node[STAMP] = node[HEIGHT] + LIVE_BASE
		elseif st ~= ERRORED then
			-- A dormant failure keeps the epoch it failed at in CHANGED. The read that observes it has just tried it again, so
			-- a destroyed source, which has no version, is nothing new to it.
			const since = if st == STALE then node[CHANGED] else st
			local dirty = st == 0 or st == DEFERRED
			if not dirty then
				for i = SRC1, last, 2 do
					const s = node[i]
					const c = if s[HEIGHT] then s[CHANGED] else s[SIG_CHANGED]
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
			endHooks()
		end
	end
	const function unwindGoLive(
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
	function goLive(rootNode: any, rootObs: any): boolean
		local node, i, hooked, sp = rootNode, SRC1, hasHooks, 0
		local wasBusy, stNode, stI, stHooked = false, poolNode, poolI, poolHooked
		if hooked then
			hookDepth += 1
		end
		node[OBSERVERS] = if hooked then rootObs else ACTIVATING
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
					if sp == 0 then
						wasBusy = poolBusy
						if wasBusy then
							stNode, stI, stHooked = {}, {}, {}
						end
						poolBusy = true
					end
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
						if sp == 0 then
							for j = i - 2, SRC1, -2 do
								unsubscribe(node[j], node, node[j + 1])
								node[j + 1] = 0
							end
							invalidateQueued(node)
							node[OBSERVERS] = false
							if hooked then
								endHooks()
							end
							return false
						end
						sp += 1
						stNode[sp], stI[sp], stHooked[sp] = node, i, hooked
						return unwindGoLive(rootObs, stNode, stI, stHooked, wasBusy, sp, i, false)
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
					return true
				end
				const p, pi, pHooked, sh = stNode[sp], stI[sp], stHooked[sp], node[HEIGHT]
				stNode[sp], sp = nil, sp - 1
				if sp == 0 then
					poolBusy = wasBusy
				end
				p[pi + 1] = OBS1
				if sh >= p[HEIGHT] then
					if p[OBSERVERS] == ACTIVATING then
						p[HEIGHT] = sh + 1
					elseif not raiseVisit(p, sh + 1, node) then
						if sp == 0 then
							wasBusy = poolBusy
							if wasBusy then
								stNode, stI, stHooked = {}, {}, {}
							end
							poolBusy = true
						end
						sp += 1
						stNode[sp], stI[sp], stHooked[sp] = p, pi + 2, pHooked
						return unwindGoLive(rootObs, stNode, stI, stHooked, wasBusy, sp, pi + 2, true)
					end
				end
				node, i, hooked = p, pi + 2, pHooked
			end
		end
	end
	function goDead(root: any)
		orderedReader = NO_READER
		if root[NEXT] then
			checkHeap = true
		end
		local node, i, hooked, sp = root, root[NSRC] - 2, hasHooks, 0
		local wasBusy, stNode, stI, stHooked = false, poolNode, poolI, poolHooked
		if hooked then
			hookDepth += 1
		end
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
					if sp == 0 then
						wasBusy = poolBusy
						if wasBusy then
							stNode, stI, stHooked = {}, {}, {}
						end
						poolBusy = true
					end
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
					return
				end
				node, i, hooked = stNode[sp], stI[sp], stHooked[sp]
				stNode[sp], sp = nil, sp - 1
				if sp == 0 then
					poolBusy = wasBusy
				end
			end
		end
	end
end

-- Reconcile & disposal ------------------------------------------------------------------------------------------------

local reconcile: (node: any, nslot: number, last: number, idx: number, newList: any, live: boolean, noThrow: boolean?) -> boolean
do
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
		if s[CHILDREN] == false then
			s[CHILDREN] = nil
		end
	end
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
				freeNew, node[nslot] = newList, dropEnd
				clearRange(node, dropEnd, last - 1)
				for i = dropEnd - 2, k, -2 do
					const oldDep = node[i]
					if curH > 1 and oldDep[HEIGHT] == curH - 1 then
						droppedHigh = true
					end
					dropDep(oldDep, node, node[i + 1])
					node[i], node[i + 1] = nil, nil
				end
				node[nslot] = k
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
				Clean.clean(cb)
			end
		end
	end
	function runProtected(cbs: { any }, old: any, dest: boolean, kind: string)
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

-- Keep the reverse link weak so retaining one child never retains its siblings.
const parents: { [any]: any } = setmetatable({}, { __mode = "kv" })
-- Only handles with independent lifetimes need an index for early removal.
local disposeOne: (any) -> ()
local disposeChildList: (c: any, value: any, destroyed: boolean) -> ()
-- Holds back pruning until the whole list is gone.
const function disposeDeferred(list: any, value: any, destroyed: boolean)
	const depth = weak.pruneDefer
	weak.pruneDefer = depth + 1
	disposeChildList(list, value, destroyed)
	weak.pruneDefer = depth
	if pendingPrunes ~= nil then
		maybeFlushPrunes()
	end
end
local disposeChildren: (owner: any, slot: number, value: any, destroyed: boolean) -> ()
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
	const function canDisposeInBulk(): boolean
		return not hasHooks and not hasDestroys and nFailed == 0 and liveCompEquals == 0
	end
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
		curChildren = nil
		local last = c[1]
		if last >= 2 then
			-- Only a list with children needs this: it stops them from leaving the list one by one.
			c.disposing = true
		end
		if last >= 2 and not c.hasNested and canDisposeInBulk() then
			const hasCtx, hasHoles, checkPrunes = c.hasContext, c.holes ~= nil and c.holes > 0, weak.hasPrunes
			-- Single reverse pass: effects/consumers created after their producers unlink them in L1 cache.
			-- A cleanup can add what this pass skips, so what is left then goes through `disposeOne`.
			local k, hasUserCode = last, false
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
					if node[E_CHILDREN] then
						disposeOne(node)
						hasUserCode = true
					elseif nsrc ~= DISPOSED_NSRC then
						node[E_FN], node[STAMP], node[E_NSRC] = nil, INF, DISPOSED_NSRC
						if nsrc == E_SRC1 + 2 then
							const s = node[E_SRC1]
							if not s[HEIGHT] then
								unsubSignalFast(s, node, node[E_SRC1 + 1], checkPrunes)
							elseif s[OBSERVERS] == node and s[NSRC] == SRC1 + 2 then
								const ss = s[SRC1]
								if not ss[HEIGHT] then
									unsubSignalFast(ss, s, s[SRC1 + 1], checkPrunes)
									if c[k - 1] == s and s[FN] ~= nil and not s[CHILDREN] then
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
									unsubSignalFast(s, node, back, checkPrunes)
								else
									unsubscribe(s, node, back)
								end
								node[i] = nil
							end
						end
					end
				else
					if not node[OBSERVERS] and not node[CHILDREN] then
						const nsrc = node[NSRC]
						if nsrc ~= DISPOSED_NSRC then
							node[FN], node[STAMP], node[NSRC], node[VALUE], node[OBSERVERS] =
								nil, LIVE_MAX_IDLE, DISPOSED_NSRC, nil, nil
							for i = SRC1, nsrc - 2, 2 do
								node[i] = nil
							end
							if node[NEXT] then
								checkHeap = true
							end
						end
					else
						disposeOne(node)
						hasUserCode = true
					end
				end
				k -= 1
				if hasUserCode then
					hasUserCode = false
					if not canDisposeInBulk() then
						break
					end
				end
			end
			last = k
		end
		for k = last, 2, -1 do
			disposeOne(c[k])
		end
		if anyCleanups and c.fns then
			runProtected(c.fns, value, destroyed, "cleanup")
		end
	end
	function disposeChildren(owner: any, slot: number, value: any, destroyed: boolean)
		const c = owner[slot]
		owner[slot] = false
		disposeDeferred(c, value, destroyed)
		-- An effect that registers a cleanup usually does so on every run, so keep one emptied list for the next.
		-- A scope can own thousands of cleanups, and clearing a table that once held them stays slow.
		if c[1] == 1 and c.fns ~= nil and c.fns[17] == nil and not c.hasNested and not c.indexed then
			table.clear(c.fns)
			spareChildren = c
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
	function disposeOne(node: any)
		const list = parents[node]
		if list then
			parents[node] = nil
			if not list.disposing then
				detachChild(node, list)
			end
		end
		if node.ctx and node ~= curOwner and node ~= curNode then
			node.ctx = nil
		end
		const h = node[HEIGHT]
		local value: any, destroys: { any }?, unobs: (() -> ())? = nil, nil, nil
		if h == nil then
			const owned = node.owned
			if owned then
				-- What a list row set up goes first, so its cleanups can still read the row's item.
				node.owned = nil
				disposeDeferred(owned, node[VALUE], true)
			end
			const n = node[OBSERVERS]
			if n == nil then
				return
			end
			const hooks = node.hooks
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
			-- Without a version, it counts as changed for what still reads it. `weak.changedAt` needs to know when it went.
			node[SIG_OBS1] = epoch + 1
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
			const nsrc = node[nsrcSlot]
			node[fnSlot], node[STAMP] = nil, if isEff then INF else LIVE_MAX_IDLE
			if isEff then
				node[E_NSRC] = DISPOSED_NSRC
			end
			if node[chSlot] then
				disposeChildren(node, chSlot, value, true)
			end
			if isEff then
				unsubSources(node, E_SRC1, nsrc)
			else
				-- A cleanup can destroy the last reader, which needs the sources to still be counted.
				const obs = node[OBSERVERS]
				node[STAMP], node[NSRC] = LIVE_MAX_IDLE, DISPOSED_NSRC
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
				if weak.isReading() then
					weak.goneAt[node] = epoch + 1
				end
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

-- Disposes what a node was given after it was destroyed. For one that was running, `idx` is where its reads ended: those
-- it made since are just below that, and nothing subscribed to them.
const function reap(o: any, idx: number?)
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
	if h == nil then
		const owned = o.owned
		if owned then
			o.owned = nil
			disposeDeferred(owned, nil, true)
		end
		return
	end
	const slot = if h == INF then E_CHILDREN else CHILDREN
	if o[slot] then
		disposeChildren(o, slot, nil, true)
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
				markOrDefer(o, node, x)
			end
		end
	end
end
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
-- The epoch when `s` last changed or was destroyed.
weak.changedAt = function(s: any): number
	if s[HEIGHT] then
		return weak.goneAt[s] or s[CHANGED]
	end
	return s[SIG_CHANGED] or s[SIG_OBS1] or INF
end
-- Whether anything a failed `node` reads changed since `node` last did, or can have if `orUnsettled`.
weak.hasNews = function(node: any, orUnsettled: boolean?): boolean
	const triedAt = weak.triedAt[node] or 0
	for i = SRC1, node[NSRC] - 2, 2 do
		const s = node[i]
		if not s then
			return true
		elseif s[HEIGHT] == nil then
			if weak.changedAt(s) > triedAt then
				return true
			end
		elseif s[CHANGED] > triedAt or (orUnsettled and s[STAMP] > liveMax and s[STAMP] ~= epoch) then
			return true
		end
	end
	return false
end
const function finishErrored(node: any, idx: number, newList: any, err: any, isSelfPull: boolean?, since: number?)
	const targetIdx, isEff = if newList then newList[1] else idx, node[HEIGHT] == INF
	if not node[if isEff then E_FN else FN] then
		reap(node, targetIdx)
		return
	end
	const nslot = if isEff then E_NSRC else NSRC
	const last = node[nslot]
	if
		isEff
		and node[E_FN] == weak.fnPropTag
		and node.fn == nil
		and (newList ~= nil or targetIdx ~= last or node[E_CHILDREN])
	then
		node.fn, node.ref, node.prop, node.val = node[8], node[9], node[10], node[11]
		node[8], node[9], node[10], node[11] = nil, nil, nil, nil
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
	-- The same error is no change, like an equal value, and neither is another one made from the same sources.
	const isSame = weak.failed[node] == node[CHANGED]
		and not node[OBSERVERS]
		and (rawequal(node.err, err) or (newList == nil and not weak.hasNews(node)))
	-- It can change what it reads, so that counts from when the try began.
	weak.triedAt[node] = since or 0
	-- One that a list marked to run again may only have failed because of an old position.
	const isDue = weak.outdated == node and node[STAMP] == 0 and node[NEXT]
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
	if not weak.failed[node] then
		nFailed, slowCommit = nFailed + 1, true
	end
	weak.failed[node] = node[CHANGED]
end
weak.failNode = function(node: any, err: any)
	finishErrored(node, node[NSRC], nil, err)
end
const function changedSlow(node: any, new: any, prev: any, selfPull: boolean): boolean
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
	since: number?,
	-- vararg prevents Luau -O2 from inlining cold path into hot loop
	...: any
)
	if rLivePull ~= nil then
		pullSelfNode, livePull = rPullSelf, rLivePull
	else
		pullSelfNode = pPullSelf
	end
	finishErrored(node, idx, newList, err, isSelfPull, since)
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
weak.versionOf = function(node: any): number
	const h = node[HEIGHT]
	return if h == nil then node[SIG_CHANGED] elseif h == INF or h == SCOPE then 0 else node[CHANGED]
end
-- Has every computed that a yield left half-evaluated run again: dormant ones when next read, live ones in the next flush,
-- unless `err` is given to fail them with. `depth` counts the open reads that go on, or is -1 if none do.
weak.dropReads = function(depth: number, err: any)
	table.clear(weak.moves)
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
				weak.failNode(node, err)
			else
				markOne(node)
			end
		end
	end
	for h = heapMin, if heapMin == INF then 0 else heapMax do
		local node = heap[h]
		while node and node ~= true do
			if node[STAMP] > 0 then
				node[STAMP] = 0
			end
			node = node[NEXT]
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
		const children = probe[E_CHILDREN]
		clearRange(probe, E_SRC1, weak.nextSource(probe, E_SRC1))
		probe[E_FN], probe[E_CHILDREN], weak.fnProbeBusy = weak.fnPropTag, false, false
		if children then
			disposeDeferred(children, nil, true)
		end
	end
	return host
end
do
	const run = newRunner(weak.yielded, false, false)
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
	rLivePull: boolean?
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
local pullGraph: (root: any) -> ()
local pullPoolBusy = false
const function runComputed(node: any, rPullSelf: any, rLivePull: boolean?)
	if node[NEXT] then
		checkHeap = true
	end
	const pPullSelf = pullSelfNode
	const isSelfPull = pPullSelf == node
	pullSelfNode = nil
	local deferred, rerunsCount, since = node[STAMP] == DEFERRED, 0, epoch
	if deferred and node[CHILDREN] == nil then
		node[CHILDREN] = false
	end
	while true do
		if node[CHILDREN] then
			node[STAMP] = epoch
			disposeChildren(node, CHILDREN, node[VALUE], false)
			if not node[FN] then
				break
			elseif node[NEXT] then
				-- A cleanup can flush and then write a source, which queues this again.
				checkHeap = true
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
		const mark, opened = abandoned, openN
		openN = opened + 1
		openReads[openN] = pEval or pNode
		local ok, new = pcall(node[FN], node[VALUE])
		if curNode ~= node or abandoned ~= mark then
			-- This yielded, and the graph moved on while it waited. Leave the graph's state alone and fail its reader.
			if abandoned == mark then
				weak.dropReads(-1, nil)
				abandoned += 1
			end
			error(weak.yielded, 0)
		end
		openN = opened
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
		if startEp ~= epoch and weak.movedAt > startEp then
			const moves = weak.moves[node]
			if moves ~= nil then
				weak.moves[node] = nil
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
				if reconcile(node, NSRC, last, if newList then newList[1] else idx, newList, obs ~= false, true) then
					curIdx, curNew, evalNode = pIdx, pNew, pEval
					failComputed(node, node[NSRC], nil, CYCLE_ERR, isSelfPull, pPullSelf, rPullSelf, rLivePull, since)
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
			const cleanEp = if not changed and node[STAMP] == epoch and epoch == epAfterFn + 1 then epoch else epAfterFn
			node[STAMP] = if obs and node[HEIGHT] <= heapMin
				then node[HEIGHT] + LIVE_BASE
				elseif startEp == epAfterFn or not hasStaleSource(node, epAfterFn) then cleanEp
				else startEp
		end
		if changed then
			node[VALUE], node[CHANGED] = new, epoch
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

const pullPoolNode: { any } = {}
do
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
	function pullGraph(root: any)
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
					const c = s[CHANGED]
					dirty = c == nil or c > node[STAMP]
					i = 2 - i
				else
					i = nil
				end
			end
			if i and not dirty and node[FN] then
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
							source = s
							break
						end
					else
						if st == STALE or (stale and (st ~= ERRORED or (s[OBSERVERS] and sh > heapMin))) then
							const sLive = s[OBSERVERS]
							if (sLive and (st == DEFERRED or st >= STALE or sh > heapMin)) or (not sLive and s[FN]) then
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
						node[STAMP] = if isLive and node[HEIGHT] <= heapMin then node[HEIGHT] + LIVE_BASE else epoch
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
end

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
		finishErrored(e, idx, new, err, curPullSelf == e)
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
	local fn: ((any) -> ())? = nil
	if mustSettle then
		fn = pullGraph
	elseif st == ERRORED and node[FN] then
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
	elseif ((not live and st >= 0 and st <= lostEpoch) or (live and st == DEFERRED)) and node[FN] then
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

-- Whether something can be partway through its reads.
weak.isReading = function(): boolean
	return openN > 1 or pullPoolBusy or openReads[openN] ~= nil
end
-- Notes that a list made at epoch `born` moved or removed rows at `ep`. `key` stands for the list.
weak.logMove = function(key: any, ep: number, born: number)
	const counts, held = weak.moveCounts, weak.held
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
		table.clear(weak.moveCounts)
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
	const moves = weak.moves[r]
	if moves == nil and (isEff or r[STAMP] < 0) then
		table.insert(weak.due, r)
		anyReruns = true
		recheckWave()
	end
	if moves == nil then
		weak.moves[r] = { count, since }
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
		openReads[openN] = r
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
						h ~= nil
						and st > liveMax
						and st ~= epoch
						and s[CHANGED] <= seen
						-- Trying a failed list again can move its rows every time.
						and (failure == nil or weak.hasNews(s, passes <= 2))
					then
						const ok, err = pcall(pull, s, false, true)
						if err == weak.yielded then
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
		curNode, evalNode, openN, weak.checkingFrom = pNode, pEval, openN - 1, pFrom
		return outdated
	end
	-- Whether `r`, which finished a run, has to run again because it read an old position.
	weak.sawOldPosition = function(r: any): boolean
		const moves = weak.moves[r]
		weak.moves[r] = nil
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
		const count = (weak.moveCounts[r] or 0) + 1
		weak.moveCounts[r] = count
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

const function runaway(e: any, ran: string)
	local fn = e[E_FN]
	if fn ~= nil then
		if fn == weak.fnPropTag then
			fn = e.fn or e[8]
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
		runaway(e, `ran {RERUN_LIMIT} times`)
	else
		reruns[e], anyReruns = n, true
		markOne(e)
		wakeIfPending()
	end
end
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
	curNode, curIdx, curNew, curRun, evalNode, curOwner, ownerSet, curChildren =
		n, idx, new, run, ev, ow, set, sameList(ow, ch)
	pullSelfNode, livePull, ownExtra = ps, lp, set or ctx ~= nil
end
const function execEffect(e: any, isSync: boolean, isRetry: boolean?): (boolean, any)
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
		if e[E_CHILDREN] then
			disposeChildren(e, E_CHILDREN, nil, true)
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
			reap(e, idx)
		end
	end
	maybeFlushPrunes()
	return true, if isSync then e else nil
end

local flush: () -> (), flushFrame: () -> ()
do
	const GUARD_PASSES, dispatchContext = 32, Context._internal.dispatchFrom
	local passes, counted, compRunActive, hasDeferred = 0, 0, false, false
	const cycles: { [any]: number }, compRuns = {}, weak.compRuns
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
	const function reconcileComputed(node: any, idx: number, last: number, newList: any): boolean
		if not node[FN] then
			node[VALUE] = nil
			reap(node, idx)
			return false
		end
		reconcile(node, NSRC, last, if newList then newList[1] else idx, newList, node[OBSERVERS] ~= false)
		return node[FN] ~= nil
	end
	-- A deferred source can outlive a drain. Weak values keep dormant graphs collectible without weak-key hashing.
	local deferredList: { any } = setmetatable({}, weak.weakV)
	local deferredSeen: { [any]: boolean } = {}
	local deferredN, deferredCap = 0, 0
	local bindActive: any = nil
	local drainEffects: () -> ()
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

	const function pruneDeferred()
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

	const function checkObsDeferred(node: any, obs0: any, children: any): boolean
		if children then
			curNode = nil
			disposeChildren(node, CHILDREN, node[VALUE], false)
			-- A cleanup can destroy the last reader. The node then stays dirty until something reads it.
			return node[FN] ~= nil and node[OBSERVERS] ~= false
		end
		const oh0 = obs0[HEIGHT]
		if oh0 then
			const st1 = obs0[STAMP]
			return (st1 ~= 0 and st1 ~= DEFERRED) or oh0 == INF or deferNode(node)
		end
		for i = OBS1, obs0[1] do
			const o = obs0[i]
			const ost = o[STAMP]
			if (ost ~= 0 and ost ~= DEFERRED) or o[HEIGHT] == INF then
				return true
			end
		end
		return deferNode(node)
	end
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
		elseif node[HEIGHT] ~= h then
			insert(node)
			return false
		end
		return isLiveNode(node)
	end

	const function stabilizeEqSlow(node: any, new: any, old: any): boolean
		curNode, evalNode = nil, node
		const same = new == old
		evalNode = nil
		return not same and node[FN] ~= nil
	end
	const function stabilizeChangedSlow(node: any, new: any, old: any): boolean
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
					(not checkHeap or stillReady(node, h))
					and (node[CHILDREN] == false or checkObsDeferred(node, node[OBSERVERS], node[CHILDREN]))
				then
					while true do
						node[STAMP], curRun, curNode, curIdx, orderedReader = lMax, -1, node, SRC1, node
						if checkHeap then
							orderedReader = NO_READER
							if anyReruns then
								-- What it read in an earlier run no longer matters.
								weak.moves[node] = nil
							end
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
			if anyReruns and weak.due[1] ~= nil then
				weak.checkDue()
				if heapMin ~= INF then
					stabilize(inDrain)
					return
				end
			end
			weak.relaxLate = false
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

	const function guard(tail: number)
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
			reap(e, idx)
		end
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
		local isCompact = compact
		if idx ~= last or curNew ~= nil or (isCompact and e[E_CHILDREN]) then
			if isCompact and e[E_FN] ~= nil then
				e.fn, e.ref, e.prop, e.val = userFn, ref, prop, prevVal
				e[8], e[9], e[10], e[11] = nil, nil, nil, nil
				isCompact = false
			end
			if idx ~= last or curNew ~= nil then
				reconcileEffectDeps(e, idx, last)
			end
		elseif e[E_FN] == nil and e[E_CHILDREN] then
			runningEffect = noEffect
			disposeChildren(e, E_CHILDREN, nil, true)
		end
		if e[E_FN] ~= nil and nextVal ~= prevVal and not bothNaN(nextVal, prevVal) then
			if isCompact then
				e[11] = nextVal
			else
				e.val = nextVal
			end
			orderedReader, curNode, runningEffect, bindActive = NO_READER, nil, noEffect, e
			writeTarget(target, prop, nextVal, e.attr)
			bindActive = nil
		end
	end
	const function runFastBind(e: any, fn: any): boolean
		if fn == weak.propTag then
			e[STAMP] = INF
			const target = resolveTarget(e[8])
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
			writeTarget(target, e[5], s[VALUE], e[9])
			bindActive = nil
			return heapMin ~= INF
		elseif fn == weak.fnPropTag then
			e[STAMP] = INF
			const compact = e.fn == nil
			const ref = if compact then e[9] else e.ref
			const target = resolveTarget(ref)
			if target == nil then
				if compact and not e[E_CHILDREN] then
					const s = e[E_SRC1]
					e[E_FN], e[E_NSRC], e[E_SRC1], e[8], e[9], e[11] = nil, DISPOSED_NSRC, nil, nil, nil, nil
					if s and s ~= TOMB then
						unsubscribe(s, e, e[E_SRC1 + 1])
					end
					return false
				end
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
			const userFn, prop, prevVal =
				if compact then e[8] else e.fn, if compact then e[10] else e.prop, if compact then e[11] else e.val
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
			return heapMin ~= INF
		end
		return false
	end
	-- vararg prevents Luau -O2 from inlining cold path into hot loop
	const function drainEffectsSlow(q: { any }, start: number, tail: number, ...: any)
		const propTag, fnPropTag, weakV = weak.propTag, weak.fnPropTag, weak.weakV
		orderedReader, curNode, runningEffect = NO_READER, nil, noEffect
		for i = start, tail do
			const e = q[i]
			queueHead = i + 1
			local fn: any = e[E_FN]
			if e[STAMP] ~= 0 or not fn then
				continue
			end
			if fn == propTag and e[9] == nil then
				const s = e[E_SRC1]
				if s ~= TOMB and (s[HEIGHT] == nil or s[STAMP] ~= ERRORED) then
					e[STAMP], bindActive = INF, e
					e[8][e[5]] = s[VALUE]
					bindActive = nil
					if heapMin ~= INF then
						break
					end
					continue
				end
			end
			if fn == fnPropTag then
				const userFn: any, ref: any = e[8], e[9]
				const target: any = if type(ref) == "table" and getmetatable(ref) == weakV then ref[1] else ref
				if e.fn == nil and target ~= nil and not hasEffContext and not e[E_CHILDREN] then
					const prevVal = e[11]
					e[STAMP], curRun, runningEffect, curNode, curIdx = INF, -1, e, e, E_SRC1
					orderedReader = if checkHeap then NO_READER else e
					const nextVal = userFn(prevVal)
					if
						curIdx ~= e[E_NSRC]
						or curNew ~= nil
						or selfWritten == e
						or e[E_CHILDREN]
						or e.attr
						or e[E_FN] == nil
					then
						settleFnBind(e, target, userFn, ref, e[10], prevVal, nextVal, true)
					elseif nextVal ~= prevVal and not bothNaN(nextVal, prevVal) then
						e[11] = nextVal
						orderedReader, curNode, runningEffect, bindActive = NO_READER, nil, noEffect, e
						target[e[10]] = nextVal
						bindActive = nil
					end
					orderedReader, curNode, runningEffect = NO_READER, nil, noEffect
					if heapMin ~= INF then
						break
					end
					continue
				end
			end
			if fn == propTag or fn == fnPropTag then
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
				elseif queueTail <= 4 or queueTail * 16 < queueCap then
					clearRange(q, 1, queueTail)
				else
					if queueTail > queueCap then
						queueCap = queueTail
					end
					table.clear(q)
				end
				queueHead, queueTail, counted = 1, 0, 0
				if anyReruns and weak.due[1] ~= nil then
					weak.checkDue()
				end
				if heapMin ~= INF then
					stabilize(true)
				elseif queueTail == 0 then
					break
				end
			elseif heapMin ~= INF then
				stabilize(true)
			end
		end
		if slowPost and (hasHooks or hasDestroys) then
			weak.recheckWeak()
			slowPost = liveCompEquals > 0 or hasSigEquals or hasHooks or hasDestroys
		end
	end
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
	-- A yield skips the cleanup that an error unwinding through the graph would run, so put back what it would have.
	const function settleYield(err: any, host: any)
		weak.pruneDefer, hookDepth = 0, 0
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
			-- A failure in the last callback bypasses the normal end-of-batch clear.
			if queueHead > queueTail and queueTail > 0 then
				queue, queueCap, queueHead, queueTail, counted = {}, 0, 1, 0, 0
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
				ok, err = (xpcall :: (any, any) -> (boolean, any))(drain, drainTraceback)
				if ok then
					break
				end
				continue
			end
			const e, rawErr, idx = curNode or evalNode, rawError, curIdx
			const wasSelf = e ~= nil and selfWritten == e
			checkHeap = true
			orderedReader, curNode, curOwner, ownerSet, evalNode, rawError, curChildren, ownExtra, runningEffect, selfWritten =
				NO_READER, nil, nil, false, nil, nil, nil, false, noEffect, nil
			setCtx(nil)
			if e then
				finishErrored(e, idx, curNew, rawErr)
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
			ok, err = (xpcall :: (any, any) -> (boolean, any))(drain, drainTraceback)
		until ok
		rawError = nil
	end
	const function clearReruns()
		table.clear(reruns)
		table.clear(cycles)
		table.clear(weak.moveCounts)
		table.clear(weak.moveLog)
		table.clear(weak.due)
		anyReruns, weak.outdated = false, nil
		if compRunActive then
			table.clear(compRuns)
			compRunActive = false
		end
	end
	-- Ends a flush: queues what waited for it, then prunes.
	const function settle()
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
		const ok, err = (xpcall :: (any, any) -> (boolean, any))(drain, drainTraceback)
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
		flushThread = coroutine.running()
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
	const runFrame = newRunner(weak.yielded, true, false)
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
	-- Flushes for the frame loop. An effect that yields fails on the spot and the rest still run.
	function flushFrame()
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
	function flush()
		if flushing then
			-- Finishing a stalled flush resets the graph, which would break a read or cleanup still in progress. The next
			-- frame does it then.
			if not isInCallback() then
				finishStalled()
			end
			return
		end
		const hMin = heapMin
		if hMin == INF and queueHead > queueTail then
			if pendingPrunes ~= nil or settleFn ~= nil then
				settle()
			end
			return
		end
		-- A tracked pull always owns an active cursor (> IDLE_IDX), even while tracking is suspended.
		if curIdx == IDLE_IDX and evalNode == nil and curOwner == nil and not ownExtra and not hasContexts then
			flushing, flushThread = true, coroutine.running()
			const isInRead = pullPoolBusy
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
				if pendingPrunes ~= nil or settleFn ~= nil then
					settle()
				end
				return
			end
			flushRecoverFast(err, isInRead)
			return
		end
		if (evalNode ~= nil and evalNode[HEIGHT] ~= INF) or (curNode ~= nil and curNode[HEIGHT] ~= INF) then
			return
		end
		flushing, flushThread = true, coroutine.running()
		flushSlow()
	end
end

-- Ownership & dependency tracking -------------------------------------------------------------------------------------

const function childrenOf(o: any): any
	const h = o[HEIGHT]
	const slot: any = if h == nil then "owned" elseif h == INF then E_CHILDREN else CHILDREN
	local c = o[slot]
	if not c then
		if spareChildren ~= nil then
			c, spareChildren = spareChildren, nil
		else
			c = { 1 }
		end
		o[slot] = c
	elseif h == nil and c[1] == weak.instCleanTag then
		c = { 1, fns = { c } }
		o.owned = c
	end
	return c
end

local attachChild: (node: any, detachable: boolean) -> ()
do
	-- Build per-list reverse indices lazily on the first early non-tail detach so
	-- scopes that tear down in batch stay pure arrays with zero hash allocations.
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
	-- A reader destroyed partway through its run has lost the sources it started with, up to its last committed one. There
	-- is nothing to stamp then, so the loops below check the first slot.
	local stampedRun, stampedTo = 0, 0
	const function trackSlow(node: any, r: any, run: number, new: any, idx: number): boolean
		if new then
			if stampedRun ~= run then
				stampedRun = run
				const first = if r[HEIGHT] == INF then E_SRC1 else SRC1
				if r[first] ~= nil then
					for i = first, new[1] - 2, 2 do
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
			stampedRun, st = run, if idx < SRC1 or r[HEIGHT] == INF then E_SRC1 else SRC1
		end
		if st < idx and r[st] ~= nil then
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
		return trackSlow(node, r, run, new, idx)
	end
end

-- Reads, writes, lifecycle hooks & node wrappers ----------------------------------------------------------------------

const function memoMiss(node: any): any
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
				if not dirty and not needGraph then
					node[STAMP] = epoch
					return node[VALUE]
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
			end
		end
		pull(node, forSelf, needGraph)
	end
	return node[VALUE]
end
const function pullValue(node: any, h: number): any
	if h == INF then
		if node[E_FN] and (node[STAMP] == 0 or heapMin ~= INF) then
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
	return if h == nil then getSignal(node) elseif h ~= INF and h ~= SCOPE then getMemo(node) else pullValue(node, h)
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
local setSignal: (node: any, value: any, force: boolean?) -> any
do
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
	const function setSignalSlow(node: any, n: number)
		orderedReader = NO_READER
		if flushing and curNode == nil and n == 1 and runningEffect == noEffect and nestedRunning == 0 then
			enqueueDirect(node[SIG_OBS1])
			if evalNode ~= nil and (curIdx ~= SRC1 + 2 or evalNode[SRC1] == node or curNew ~= nil) then
				markSelf(node)
			end
		else
			if n > 0 then
				markObservers(node, n)
				if wakeHook ~= nil and not flushing then
					(wakeHook :: () -> ())()
				end
			end
			markSelf(node)
		end
		-- Without a queued computed, nothing the flush runs next can be out of order.
		if flushing and heapMin ~= INF then
			checkHeap = true
		end
	end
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
	const h: { any } = node.hooks or { nil, nil, isNodeObserved(node), false, false }
	if node.hooks == nil then
		node.hooks, weak.hookNodes[node], weak.liveHooks, hasHooks, slowPost = h, true, weak.liveHooks + 1, true, true
		weak.hasHooks = true
	end
	const prev: (() -> ())? = h[which]
	h[which] = if prev
		then function()
			callHook(prev, if which == 1 then "onObserved" else "onUnobserved")
			fn()
		end
		else fn
	return h
end
const function watchUnobserved(nodeObj: any, fn: () -> ()): () -> ()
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
		if h == nil then
			setSignal(n, n[VALUE], true)
		elseif h ~= INF and h ~= SCOPE then
			error("cannot update a read-only Flux node", 3)
		end
		wakeIfPending()
	end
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
	local signalSet: (self: any, value: any, force: boolean?) -> any
	-- Its errors name whoever called the `set` that led here.
	const function setSlow(self: any, mt: any, value: any, force: boolean?): any
		const custom = mt.set
		if custom ~= nil and custom ~= signalSet and custom ~= Node.set and mt ~= ReadOnlySignalMT then
			return (custom :: any)(self, value, force)
		end
		const node = rawget(self, 1)
		const h = node[HEIGHT]
		if mt.__readOnly or (h ~= nil and h ~= INF and h ~= SCOPE) then
			error("cannot write to a read-only Flux node", 3)
		elseif h == nil then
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
			return setSlow(self, getmetatable(self), value, force)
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
	function signalSet(self: any, value: any, force: boolean?): any
		const mt: any = getmetatable(self)
		if mt == SignalMT then
			return (setSignal(self[1], value, force))
		end
		return (setSlow(self, mt, value, force))
	end
	const function signalPeek(self: any): any
		return rawget(self, 1)[VALUE]
	end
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
	const function computedPeek(self: any): any
		const node = rawget(self, 1)
		if node[STAMP] > liveMax and node[STAMP] ~= epoch then
			pull(node)
		end
		return node[VALUE]
	end
	const function computedGet(self: any): any
		const node = self[1]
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
	const function computedCall(self: any, ...: any): any
		if select("#", ...) ~= 0 then
			error("cannot write to a read-only Flux node", 2)
		end
		const node = self[1]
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
		const tokens = if ctx ~= nil then (ctx.tokens or setmetatable({}, { __mode = "kv" })) else weak.ownerTokens
		if ctx ~= nil then
			ctx.tokens = tokens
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
const function restore(active: boolean, pNode: any, pOwner: any, pSet: boolean, pCtx: any, pEval: any, pCh: any)
	if active then
		orderedReader, curNode, curOwner, ownerSet, evalNode, curChildren =
			NO_READER, pNode, pOwner, pSet, pEval, sameList(pOwner, pCh)
		setCtx(pCtx)
		ownExtra = pSet or pCtx ~= nil
	end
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
const runSetup = newRunner("Flux scope setup cannot yield", true, true)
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
	return finishScoped(abandoned, pNode, pOwner, pSet, pCtx, pEval, nil, "withOwner", owner, root, runSetup(fn, nil))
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
		(xpcall :: (...any) -> (boolean, ...any))(fn, addTrace, ...)
	)
end
const function isolate<A..., R...>(fn: (A...) -> R..., ...: A...): R...
	const active, n, o, s, c, ev, ch = suspend()
	if not active then
		return fn(...)
	end
	return finishScoped(abandoned, n, o, s, c, ev, ch, nil, nil, nil, (pcall :: (...any) -> (boolean, ...any))(fn, ...))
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
		weak.eqComps[node], liveCompEquals, slowCommit, slowPost, node.equals =
			true, liveCompEquals + 1, true, true, equals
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
-- Getters mapped to their node and setters to `false`, kept only where `debug.info` can't recognize the closures below.
local unseen: { [any]: any }? = nil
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
	const function set(v: any, f: boolean?): any
		return setSignal(node, v, f)
	end
	if unseen ~= nil then
		unseen[get], unseen[set] = node, false
	end
	return get :: any, set :: any
end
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
	if unseen ~= nil then
		unseen[get] = node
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
		unseen = setmetatable({}, { __mode = "k" }) :: any
	end
	const idProbe: any = { nil, INF, INF, E_SRC1, false, nil, nil }
	local probeRun = -2
	const function resolveGetter(fn: any): (any, boolean, any)
		if not canIntrospect then
			const inner = (unseen :: any)[fn] or nil
			const isSig = inner ~= nil and inner[HEIGHT] == nil
			return inner, isSig, if isSig then inner[VALUE] else nil
		end
		const line = (debug.info :: any)(fn, "l")
		const isSig = line == sLine
		if not (isSig or line == mLine) or (debug.info :: any)(fn, "s") ~= (if isSig then sSrc else mSrc) then
			return nil, false, nil
		elseif isSig then
			const pNode, pIdx, pRun = curNode, curIdx, curRun
			probeRun -= 1
			curNode, curIdx, curRun = idProbe, E_SRC1, probeRun
			idProbe[E_SRC1] = nil
			fn()
			const inner = idProbe[E_SRC1]
			idProbe[E_SRC1] = nil
			curNode, curIdx, curRun = pNode, pIdx, pRun
			return inner, true, if inner ~= nil then inner[VALUE] else nil
		end
		const mark, pNode, pIdx, pRun, pNew, pOrd = abandoned, curNode, curIdx, curRun, curNew, orderedReader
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
		orderedReader, curNode, curIdx, curRun, curNew = pOrd, pNode, pIdx, pRun, pNew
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
	const runBatch = newRunner("Flux.batch can't yield; wait before or after it", false, true)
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
			return finishNested((pcall :: (...any) -> (boolean, ...any))(fn))
		end
		return finishBatch(curNode, curOwner, ownerSet, evalNode, runBatch(fn, nil))
	end
	-- Slot 9 picks the write path: nil for a direct instance, false for a weak instance reference, true for an attribute.
	const function newPropBind(prop: string, s: any, back: number, instRef: any, isAttr: boolean): any
		const e: any = { weak.propTag, INF, INF, E_SRC1 + 2, prop, s, back, instRef }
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
		hasFastBinds = true
		const h = s[HEIGHT]
		if h == nil then
			const n0 = s[OBSERVERS]
			if n0 == nil then
				return nil
			end
			const n = n0 + 1
			const e = newPropBind(prop, s, n, instRef, isAttr)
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
		const e = newPropBind(prop, s, 0, instRef, isAttr)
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
	const function bindSignalProp(
		nodeObj: any,
		target: any,
		instRef: any,
		prop: string,
		isAttr: boolean,
		hasSkip: boolean?,
		skipVal: any?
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
		const n0 = s[OBSERVERS]
		if n0 == nil then
			return nil, true
		end
		hasFastBinds = true
		const n = n0 + 1
		const e = newPropBind(prop, s, n, instRef, isAttr)
		s[OBSERVERS], s[n + SIG_OBS0] = n, e
		return e, true
	end
	api.bindRawPropSub = bindRawPropSub
	api.bindSignalProp = bindSignalProp
	api.resolveGetter = resolveGetter
	api.resolveRawSignal = resolveRawSignal
	api.isRawSignalSetter = isRawSignalSetter
	api.batch = batchImpl
end)()
const function createEffect(fn: (() -> ...unknown) | ((prev: nil) -> ...unknown))
	if type(fn) ~= "function" then
		error(`Flux.createEffect expects a function, got {compatTypeof(fn)}`, 2)
	end
	const node: any = { fn, INF, 0, E_SRC1, false, nil, nil }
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
	pCh: any,
	ok: boolean,
	...: any
): (any, ...any)
	curNode, curOwner, ownerSet, curIdx, curNew, evalNode, curChildren, ownExtra =
		pNode, pOwner, pSet, pIdx, pNew, pEval, sameList(pOwner, pCh), pSet or (hasContexts and currentContext() ~= nil)
	if inner[FN] == false then
		reap(inner)
	end
	if not ok then
		disposeOne(inner)
		const err = ...
		error(
			if type(err) == "string" then Context._internal.traced(err, `error while running scope():\n{err}`) else err,
			0
		)
	end
	return node, ...
end
const function scopeImpl(fn: (scope: Scope) -> ...any): (Scope, ...any)
	if type(fn) ~= "function" then
		error(`Flux.scope expects a function, got {compatTypeof(fn)}`, 2)
	end
	const inner = { nil, SCOPE, INF, true, false, false, true, false, false, false }
	attachChild(inner, true)
	const node: any = setmetatable({ inner }, Node)
	const pNode, pOwner, pSet, pIdx, pNew, pEval, pCh =
		curNode, curOwner, ownerSet, curIdx, curNew, evalNode, curChildren
	if pEval == nil and pNode ~= nil and pNode ~= runningEffect then
		evalNode = pNode
	end
	orderedReader, curNode, curOwner, ownerSet, curChildren = NO_READER, nil, inner, false, nil
	return weak.finishScope(node, inner, pNode, pOwner, pSet, pIdx, pNew, pEval, pCh, runSetup(fn, node))
end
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
			if self and self[CHILDREN] then
				disposeChildren(self, CHILDREN, self[VALUE], false)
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
	const propTag, fnPropTag, checkPrunes = weak.propTag, weak.fnPropTag, weak.hasPrunes
	for i = fromIdx, toIdx, step do
		const item = list[i]
		if not item then
			continue
		end
		const it = type(item)
		if it == "table" then
			const fn = rawget(item, 1)
			if fn == propTag then
				const src, back = item[E_SRC1], item[E_SRC1 + 1]
				item[E_FN], item[STAMP], item[E_SRC1], item[8] = nil, INF, nil, nil
				if src and src ~= TOMB and src ~= skipSrc then
					unsubSignalFast(src, item, back, checkPrunes)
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
			elseif fn == fnPropTag and item[E_CHILDREN] == false then
				const nsrc = item[E_NSRC]
				if item.fn == nil then
					item[E_FN], item[STAMP], item[E_NSRC], item[8], item[9], item[11] =
						nil, INF, DISPOSED_NSRC, nil, nil, nil
				else
					item[E_FN], item[STAMP], item[E_NSRC], item.ref, item.fn, item.val =
						nil, INF, DISPOSED_NSRC, nil, nil, nil
				end
				for j = nsrc - 2, E_SRC1, -2 do
					const src = item[j]
					if src and src ~= TOMB and src ~= skipSrc then
						unsubSignalFast(src, item, item[j + 1], checkPrunes)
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
			return { init, nil, 0, 0, 0, nil }
		end,
		wrapSignal = function(inner: any): any
			return setmetatable({ inner }, SignalMT)
		end,
		wrapReadOnlySignal = function(raw: any): any
			const inner = if getmetatable(raw) ~= nil then rawget(raw, 1) else raw
			return setmetatable({ inner }, ReadOnlySignalMT)
		end,
		disposeRawSignal = disposeOne,
		computedGet = ComputedMT.get,
		syncEffect = function(fn: () -> ()): (boolean, any)
			const n: any = { fn, INF, INF, E_SRC1, false, nil, nil }
			if currentContext() ~= nil then
				n.ctx, hasEffContext = currentContext(), true
			end
			return execEffect(n, true)
		end,
		-- Flips the two keys a selection change touches. Only the selector's own watcher may call it during a flush, since
		-- nothing it notifies can be the running effect; anything else returns false and takes the general path.
		setKeyPair = function(off: any, on: any): boolean
			if not flushing or curNode == nil or curNode ~= runningEffect or nestedRunning ~= 0 then
				return false
			end
			const ep = epoch + 1
			epoch, orderedReader = ep, NO_READER
			if off ~= nil and off[OBSERVERS] ~= nil and off[VALUE] then
				off[VALUE], off[SIG_CHANGED] = false, ep
				for i = SIG_OBS1, off[OBSERVERS] + SIG_OBS0 do
					markOne(off[i])
				end
			end
			if on ~= nil and on[OBSERVERS] ~= nil and not on[VALUE] then
				on[VALUE], on[SIG_CHANGED] = true, ep
				for i = SIG_OBS1, on[OBSERVERS] + SIG_OBS0 do
					markOne(on[i])
				end
			end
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
					recheckWave()
				end
				weak.logMove(buf, epoch, born)
			end
		end,
		setRowSignals = function(buf: { any }, count: number, born: number)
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
			if weak.isReading() then
				weak.logMove(buf, ep, born)
			end
			const ev = evalNode
			const checkSelf = not direct
				or (ev ~= nil and (curIdx ~= SRC1 + 2 or curNew ~= nil or ev[HEIGHT] == INF or ev[HEIGHT] == SCOPE))
			const singleSrc = if not checkSelf and ev ~= nil then ev[SRC1] else nil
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
						enqueueDirect(node[SIG_OBS1])
					elseif direct then
						enqueueRange(node, SIG_OBS1, n + SIG_OBS0)
					else
						markObservers(node, n)
					end
				end
				if checkSelf or node == singleSrc then
					markSelf(node)
				end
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
				const s: any = { held, nil, 0, 0, nil, nil, owned = nil }
				const node = setmetatable({ s }, SignalMT)
				const pCtx = if hasContexts then currentContext() else nil
				if pCtx ~= nil then
					s.ctx = pCtx
				end
				const itemNode: any = if hasItems then setmetatable({ { value, nil, 0, 0, 0, nil } }, SignalMT) else nil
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
		fastSelectorGet = (function()
			const fnProbe = weak.fnProbe
			return function(self: any, key: any): boolean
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
						const ns: any = { selected, nil, 0, 0, 0, nil }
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
		commitInstClean = function(owner: any, obj: any, isClean: boolean)
			if not anyCleanups then
				anyCleanups = true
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
			if s == nil or not isNodeObserved(s) then
				return nil
			end
			const propTag, obs = weak.propTag, s[OBSERVERS]
			local list: any, first, last = s, SIG_OBS1, 0
			if s[HEIGHT] == nil then
				last = obs + SIG_OBS0
			elseif obs[HEIGHT] then
				list, first, last = { obs }, 1, 1
			else
				list, first, last = obs, OBS1, obs[1]
			end
			local found: { any }? = nil
			for i = first, last do
				const o = list[i]
				if o ~= nil and o[E_FN] == propTag then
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
			const s: any = { selected, nil, 0, 0, 0, nil }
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
				if s[OBSERVERS] == 0 and curNode == nil and not flushing then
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
		destroyRowsBatch = function(
			rows: { [any]: any },
			disposeExtra: (any) -> (),
			keepGen: number?
		): (number, number)
			const propTag, icTag = weak.propTag, weak.instCleanTag
			const icMap, fallback = weak.instCleanMap, weak.disposeFallbackFn :: (any) -> ()
			const destroyInstance = Clean.destroyInstance
			const noHooks, noDestroys, noEquals = not hasHooks, not hasDestroys, not hasSigEquals
			local liveN, removed = 0, 0
			const depth = weak.pruneDefer
			weak.pruneDefer = depth + 1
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
							destroyInstance(inst)
						end
						const n = s[OBSERVERS]
						if n ~= nil and n > 0 then
							if n == 1 then
								const o = s[SIG_OBS1]
								if o ~= nil and (o[E_FN] ~= propTag or o[8] ~= inst) and o[E_FN] ~= nil then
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
						s[VALUE], s[OBSERVERS], s[SIG_CHANGED], s[SIG_OBS1] = nil, nil, nil, epoch + 1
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
			weak.pruneDefer = depth
			if pendingPrunes ~= nil then
				maybeFlushPrunes()
			end
			return liveN, removed
		end,
		disposePlainSignals = function(nodes: { [any]: any })
			for _, s in nodes do
				const n = s[OBSERVERS]
				if n == 0 then
					table.clear(s)
				elseif n ~= nil then
					disposeOne(s)
				end
			end
			table.clear(nodes)
		end,
		flatArrays = weak.flatArrays,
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
		propBindTag = weak.propTag,
		fnBindTag = weak.fnPropTag,
		bindPropFn = function(
			fn: (any) -> any,
			instRef: any,
			prop: string,
			isAttr: boolean,
			isDirect: boolean?,
			hasSkip: boolean?,
			skipVal: any?
		): (boolean, any, boolean)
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
			hasFastBinds = true
			const fnTag = weak.fnPropTag
			const useProbe = not weak.fnProbeBusy
			const probe: any = if useProbe then weak.fnProbe else { fnTag, INF, INF, E_SRC1, false, nil, nil }
			if useProbe then
				weak.fnProbeBusy = evalNode or runningEffect or true
				probe[E_FN], probe[E_NSRC], probe[E_CHILDREN], probe[E_SRC1] = fnTag, E_SRC1, false, nil
			end
			const pCtx = if hasContexts then currentContext() else nil
			const pNode, pIdx, pNew, pRun, pEval = curNode, curIdx, curNew, curRun, evalNode
			const pPullSelf, pLivePull, pOwner, pSet, pCh = pullSelfNode, livePull, curOwner, ownerSet, curChildren
			const mark, pRunning, pSelf = abandoned, runningEffect, selfWritten
			local ok: boolean, nextVal: any, idx: number, newList: any, wasSelf: boolean, probeChildren: any =
				false, nil, 0, nil, false, nil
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
				probeChildren = probe[E_CHILDREN]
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
					probe[E_FN], probe[E_CHILDREN] = if useProbe then fnTag else nil, false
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
			if idx == E_SRC1 + 2 and newList == nil and probeChildren == false then
				const s = probe[E_SRC1]
				if not s[HEIGHT] then
					probe[E_SRC1] = nil
					if useProbe then
						probe[E_FN], weak.fnProbeBusy = fnTag, false
					end
					const n0 = s[OBSERVERS]
					const n = if n0 ~= nil then n0 + 1 else 0
					const e: any = { fnTag, INF, INF, E_SRC1 + 2, false, s, n, fn, instRef, prop, nextVal }
					if isAttr then
						e.attr = true
					end
					if pCtx ~= nil then
						e.ctx, hasEffContext = pCtx, true
					end
					local hookedSrc = false
					if n0 ~= nil then
						s[OBSERVERS], s[n + SIG_OBS0] = n, e
						if hasHooks and s.hooks ~= nil then
							hookedSrc = true
							if n == 1 then
								fireHook(s)
							end
						end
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
				end
			end
			-- Two sources fit before this has to grow.
			const e: any = {
				fnTag,
				INF,
				INF,
				E_SRC1,
				probeChildren,
				nil,
				nil,
				nil,
				nil,
				fn = fn,
				ref = instRef,
				prop = prop,
				val = nextVal,
			}
			if isAttr then
				e.attr = true
			end
			if pCtx ~= nil then
				e.ctx, hasEffContext = pCtx, true
			end
			for i = E_SRC1, idx - 2, 2 do
				e[i] = probe[i]
				probe[i] = nil
			end
			probe[E_CHILDREN] = false
			if useProbe then
				probe[E_FN], weak.fnProbeBusy = fnTag, false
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
			elseif fn == weak.propTag then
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
			elseif fn == weak.fnPropTag and inner[E_CHILDREN] == false then
				const nsrc = inner[E_NSRC]
				if inner.fn == nil then
					inner[E_FN], inner[STAMP], inner[E_NSRC], inner[8], inner[9], inner[11] =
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
		newRunner = newRunner,
		lastScopedInst = weak.lastScopedInst,
		setInstCleanHook = function(tag: any, fn: (any) -> (), map: any, fallback: (any) -> ())
			weak.instCleanTag, weak.instCleanFn, weak.instCleanMap, weak.disposeFallbackFn = tag, fn, map, fallback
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
				return function() end
			elseif isObserved(nodeObj) then
				return watchUnobserved(nodeObj, fn)
			end
			local active, detach: (() -> ())? = true, nil
			pushPrune(true, function()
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
