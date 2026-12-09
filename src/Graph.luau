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
end) -- prints 0, then 10 on the flush after `count(5)`
count(5)
```

[Open Documentation](https://flux.kohl.gg/guide/concepts/signals)
]]

const Clean = require("./Clean")
const Compat = require("./Compat")
const Context = require("./Context")
const Safe = require("./Safe")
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
const RERUN_LIMIT, GUARD_PASSES, DIVERGED, DISPOSED_NSRC = 100, 32, 2, 2 ^ 30
const OWNER_TOKEN: any, SAME_VALUE: any, OUTER_ACTIVE: any, ACTIVATING: any, TOMB: any = {}, {}, {}, {}, {}
const CYCLE_ERR = "Flux detected a circular dependency between computeds"

local epoch, nFailed, heapMin, liveMax, heapMax = 1, 0, INF, LIVE_MAX_IDLE, 0
const failed: { [any]: any } = setmetatable({}, { __mode = "k" })
const heap: { any } = table.create(4096, false)
local queue: { any }, queueHead, queueTail, queueCap, flushing = {}, 1, 0, 0, false
local wakeHook: (() -> ())? = nil
local passes, counted, anyReruns, compRunActive = 0, 0, false, false
const reruns: { [any]: number }, cycles: { [any]: number }, compRuns: { [any]: number } = {}, {}, {}

local curNode: any, curIdx, curNew: any, curRun, runId = nil, 0, nil, -1, 0
local curOwner: any, curChildren: any, ownerSet, evalNode: any = nil, nil, false, nil
local runningEffect: any, noEffect: any, selfWritten: any = nil, nil, nil
const activeEffects: { [any]: RunningFrame }, outerSlot: RunningFrame = {}, { 0, nil, -1, true, false, -1 }
local nestedRunning, effEpoch, outerEpoch, pullSelfNode: any, livePull = 0, -1, -1, nil, false
local pendingPrunes: { () -> () }? = nil
local liveHooks, liveDestroys, liveSigEquals, liveCompEquals = 0, 0, 0, 0
local hasHooks, hasDestroys, anyCleanups, hasSigEquals, slowCommit, ownExtra, hasEffContext =
	false, false, false, false, false, false, false
local forceCommitNode: any, curCtx: any = nil, nil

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
	if curCtx ~= frame then
		curCtx = frame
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
@native
const function sameVal(a: any, b: any): boolean
	return a == b or (type(a) == "number" and a ~= a and type(b) == "number" and b ~= b)
end
@native
const function isLiveNode(n: any): boolean
	return n[OBSERVERS] ~= false and n[OBSERVERS] ~= nil
end
const function dropHookCount()
	liveHooks -= 1
	if liveHooks == 0 then
		hasHooks = false
	end
end
const function dropDestroyCount()
	liveDestroys -= 1
	if liveDestroys == 0 then
		hasDestroys = false
	end
end
const function clearRange(t: any, from: number, to: number)
	for c = from, to do
		t[c] = nil
	end
end
const function noop() end

@native
const function maybeFlushPrunes()
	if pendingPrunes ~= nil and curNode == nil and nestedRunning == 0 and not flushing then
		while pendingPrunes ~= nil do
			const list = pendingPrunes
			pendingPrunes = nil
			for i = 1, #list do
				list[i]()
			end
		end
	end
end
Context._internal.setHooks(function(n)
	const p = ownExtra
	curCtx, curChildren, ownExtra = n, nil, true
	return p
end, function(p)
	curCtx, curChildren, ownExtra = p, nil, ownerSet or p ~= nil
end)
@native
const function insert(node: any)
	if not node[NEXT] then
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
		elseif idx == DIVERGED and seen < run then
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
		error("Flux detected a cyclic or unstable computed in stabilize()", 0)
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
	if targetEff ~= nil then
		const f = activeEffects[targetEff]
		if f ~= nil and (not f[4] or readThisRunFrom(targetEff, f[1], f[2], f[3], node)) then
			f[5] = true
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
	elseif nestedRunning > 0 and activeEffects[o] ~= nil then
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
		else
			markOne(r)
		end
	elseif
		r == nil
		and runningEffect ~= noEffect
		and selfWritten ~= runningEffect
		and (evalNode == nil or evalNode == runningEffect)
		and readThisRunFrom(runningEffect, curIdx, curNew, curRun, node)
	then
		selfWritten = runningEffect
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
	if setRun and nestedRunning > 0 and activeEffects[eff] ~= nil then
		return nil
	end
	const frame: RunningFrame = if nestedRunning == 0 then outerSlot else { idx, new, run, canChk, false, outerEpoch }
	if nestedRunning == 0 then
		frame[1], frame[2], frame[3], frame[4], frame[5], frame[6], outerEpoch =
			idx, new, run, canChk, false, outerEpoch, nextEp
	else
		outerEpoch = -1
	end
	activeEffects[eff], nestedRunning, noEffect = frame, nestedRunning + 1, OUTER_ACTIVE
	if setRun then
		runningEffect = OUTER_ACTIVE
	end
	return frame
end
const function popOuterEffect(eff: any, frame: RunningFrame, ...: any): boolean
	const wasWritten = frame[5]
	outerEpoch, activeEffects[eff], nestedRunning = frame[6], nil, nestedRunning - 1
	if frame == outerSlot then
		outerSlot[2], outerSlot[4], outerSlot[5] = nil, true, false
	end
	if nestedRunning == 0 then
		noEffect = nil
	end
	return wasWritten
end

-- Heights & hooks -----------------------------------------------------------------------------------------------------

const function bumpH(n: any, h: number)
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
do
	const poolNode: { any }, poolH: { number } = {}, {}
	local busy = false
	@native
	function raiseVisit(root: any, rootH: number?, target: any?): boolean
		const repair = target == nil
		if not repair then
			if root == target then
				return false
			end
			bumpH(root, rootH :: number)
			const fo = root[OBSERVERS]
			if not fo or (fo[HEIGHT] and fo[HEIGHT] > (rootH :: number)) then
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
				if seen[node] or not h or h == INF or not obs then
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
				if not obs then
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
			curNode, evalNode, runningEffect, curOwner, ownerSet, curCtx, ownExtra, curChildren
		curNode, evalNode, runningEffect, curOwner, ownerSet, ownExtra, curChildren =
			nil, nil, noEffect, nil, false, false, nil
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
	const isEff = moved[HEIGHT] == INF
	for i = if isEff then E_SRC1 else SRC1, moved[if isEff then E_NSRC else NSRC] - 2, 2 do
		if moved[i] == s and moved[i + 1] == oldJ then
			moved[i + 1] = j
			return
		end
	end
end

local freeNew: { any }? = {}
local goLive: (any, any, number?) -> boolean
local goDead: (any, number?) -> ()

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
		if hasHooks and n == 1 then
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
		s[OBSERVERS], n = { 4, false, list, o, nil, nil, nil, nil }, 4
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
		if hasHooks and n == 1 then
			fireHook(s)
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

do
	const poolNode: { any }, poolI: { number }, poolHooked: { boolean } = {}, {}, {}
	local poolBusy = false
	const function pushHook(): boolean
		if hasHooks then
			hookDepth += 1
			return true
		end
		return false
	end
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
			fireHook(node)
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
	const function rollbackGoLiveShallow(
		rootNode: any,
		rootObs: any,
		lastDone: number,
		hooked: boolean,
		repairRoot: boolean
	): boolean
		for j = lastDone, SRC1, -2 do
			unsubscribe(rootNode[j], rootNode, rootNode[j + 1])
			rootNode[j + 1] = 0
		end
		rootNode[OBSERVERS] = false
		if hooked then
			endHooks()
		end
		if repairRoot and rootObs[HEIGHT] ~= INF and rootObs[OBSERVERS] then
			raiseVisit(rootObs)
		end
		return false
	end
	@native
	const function goLiveIter(rootNode: any, rootObs: any): boolean
		const rh, wasBusy = pushHook(), poolBusy
		const stNode, stI, stHooked =
			if wasBusy then {} else poolNode, if wasBusy then {} else poolI, if wasBusy then {} else poolHooked
		rootNode[OBSERVERS], poolBusy, stNode[1], stI[1], stHooked[1] =
			if rh then rootObs else ACTIVATING, true, rootNode, SRC1, rh
		local sp = 1
		while sp > 0 do
			local node, i, pushed = stNode[sp], stI[sp], false
			const last = node[NSRC] - 2
			while i <= last do
				const s = node[i]
				if not s[HEIGHT] then
					const n0 = s[OBSERVERS]
					if n0 then
						const n = n0 + 1
						s[OBSERVERS], s[n + SIG_OBS0], node[i + 1] = n, node, n
						if stHooked[sp] and n == 1 then
							fireHook(s)
						end
					else
						node[i + 1] = 0
					end
					i += 2
				elseif s[OBSERVERS] == false then
					const ch = pushHook()
					s[OBSERVERS], stI[sp], sp = if ch then node else ACTIVATING, i, sp + 1
					stNode[sp], stI[sp], stHooked[sp], pushed = s, SRC1, ch, true
					break
				else
					const res = subscribe(s, node)
					if res < 0 then
						return abortGoLive(rootObs, stNode, stI, stHooked, wasBusy, sp, i, false)
					end
					node[i + 1], i = res, i + 2
				end
			end
			if not pushed then
				const hooked = stHooked[sp]
				node[OBSERVERS] = if sp > 1 then stNode[sp - 1] else rootObs
				if not hooked and node[STAMP] == epoch then
					node[STAMP] = node[HEIGHT] + LIVE_BASE
				else
					finishGoLive(node, last, hooked)
				end
				stNode[sp], sp = nil, sp - 1
				if sp > 0 then
					const p, pi, sh = stNode[sp], stI[sp], node[HEIGHT]
					p[pi + 1], stI[sp] = OBS1, pi + 2
					if sh >= p[HEIGHT] then
						if p[OBSERVERS] == ACTIVATING then
							p[HEIGHT] = sh + 1
						elseif not raiseVisit(p, sh + 1, node) then
							return abortGoLive(rootObs, stNode, stI, stHooked, wasBusy, sp, pi + 2, true)
						end
					end
				end
			end
		end
		poolBusy = wasBusy
		return true
	end
	@native
	function goLive(rootNode: any, rootObs: any, depth: number?): boolean
		const d = depth or 0
		if d >= 64 then
			return goLiveIter(rootNode, rootObs)
		end
		const hooked = hasHooks
		if hooked then
			hookDepth += 1
		end
		rootNode[OBSERVERS] = if hooked then rootObs else ACTIVATING
		const last = rootNode[NSRC] - 2
		for i = SRC1, last, 2 do
			const s = rootNode[i]
			if not s[HEIGHT] then
				const n0 = s[OBSERVERS]
				if n0 then
					const n = n0 + 1
					s[OBSERVERS], s[n + SIG_OBS0], rootNode[i + 1] = n, rootNode, n
					if hooked and n == 1 then
						fireHook(s)
					end
				else
					rootNode[i + 1] = 0
				end
			elseif s[OBSERVERS] == false then
				if not goLive(s, rootNode, d + 1) then
					return rollbackGoLiveShallow(rootNode, rootObs, i - 2, hooked, false)
				end
				rootNode[i + 1] = OBS1
				const sh = s[HEIGHT]
				if sh >= rootNode[HEIGHT] then
					if rootNode[OBSERVERS] == ACTIVATING then
						rootNode[HEIGHT] = sh + 1
					elseif not raiseVisit(rootNode, sh + 1, s) then
						return rollbackGoLiveShallow(rootNode, rootObs, i, hooked, true)
					end
				end
			else
				const res = subscribe(s, rootNode)
				if res < 0 then
					return rollbackGoLiveShallow(rootNode, rootObs, i - 2, hooked, false)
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
	const function goDeadIter(root: any)
		const rh, wasBusy = pushHook(), poolBusy
		const stNode, stI, stHooked =
			if wasBusy then {} else poolNode, if wasBusy then {} else poolI, if wasBusy then {} else poolHooked
		poolBusy, stNode[1], stI[1], stHooked[1] = true, root, root[NSRC] - 2, rh
		local sp = 1
		while sp > 0 do
			local node, i, hooked, pushed = stNode[sp], stI[sp], stHooked[sp], false
			while i >= SRC1 do
				const s, j = node[i], node[i + 1]
				const obs = s[OBSERVERS]
				if obs == j and not hooked then
					s[j + SIG_OBS0], s[OBSERVERS], i = nil, j - 1, i - 2
				elseif obs == node then
					const ch = pushHook()
					s[OBSERVERS], stI[sp], sp = false, i - 2, sp + 1
					stNode[sp], stI[sp], stHooked[sp], pushed = s, s[NSRC] - 2, ch, true
					break
				else
					unsubscribe(s, node, j)
					i -= 2
				end
			end
			if not pushed then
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
				if hooked then
					fireHook(node)
					endHooks()
				end
				stNode[sp], sp = nil, sp - 1
			end
		end
		poolBusy = wasBusy
	end
	@native
	function goDead(root: any, depth: number?)
		const d = depth or 0
		if d >= 64 then
			goDeadIter(root)
			return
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
			elseif obs == root then
				s[OBSERVERS] = false
				goDead(s, d + 1)
			else
				unsubscribe(s, root, j)
			end
		end
		const st = root[STAMP]
		if st <= liveMax or (st > 0 and heapMin == INF) then
			root[STAMP] = epoch
		elseif st <= LIVE_MAX_IDLE then
			epoch += 1
			root[STAMP] = epoch - 1
		elseif st == DEFERRED then
			root[STAMP] = 0
		elseif st == ERRORED then
			root[STAMP] = STALE
		end
		if hooked then
			fireHook(root)
			endHooks()
		end
	end
end

-- Reconcile & disposal ------------------------------------------------------------------------------------------------

local reconcile: (node: any, nslot: number, last: number, idx: number, newList: any, live: boolean) -> ()
do
	const oldTail: { any } = {}
	local tailBusy = false
	@native
	const function dropDep(s: any, node: any, j: number)
		unsubscribe(s, node, j)
		if s[CHILDREN] == false then
			s[CHILDREN] = nil
		end
	end
	@native
	function reconcile(node: any, nslot: number, last: number, idx: number, newList: any, live: boolean)
		const hooked = hasHooks and live
		if hooked then
			hookDepth += 1
		end
		local cycle = false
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
						dropDep(node[i], node, node[i + 1])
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
					dropDep(oldS, node, oldBack)
				end
			else
				const tail, wasBusy = if tailBusy then {} else oldTail, tailBusy
				tailBusy = true
				table.move(node, idx, last - 1, 1, tail)
				local k, prevJ = idx, 1
				for i = 3, nNew do
					const s = newList[i]
					newList[i] = nil
					local back, hint = 0, prevJ + 2
					if hint <= nOld and tail[hint] == s then
						back, tail[hint], prevJ = tail[hint + 1], false, hint
					else
						for j = 1, nOld, 2 do
							if tail[j] == s then
								back, tail[j], prevJ = tail[j + 1], false, j
								break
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
			error(CYCLE_ERR, 0)
		end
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
		for i = from, #cbs do
			cbIdx = i
			const cb = cbs[i]
			if type(cb) == "function" then
				(cb :: (any, boolean) -> ())(old, dest)
			else
				clean(cb)
			end
		end
	end
	function runProtected(cbs: { any }, old: any, dest: boolean, kind: string)
		const pNode, pOwner, pSet, pIdx = curNode, curOwner, ownerSet, cbIdx
		curNode, curChildren, curOwner, ownerSet = nil, nil, nil, false
		local from = 1
		while true do
			const ok, err = (xpcall :: (...any) -> (boolean, any))(runCallbacks, traceback, cbs, from, old, dest)
			if ok then
				break
			end
			warn(`[Flux] {kind} error:\n{err}`)
			from = cbIdx + 1
		end
		curNode, curOwner, ownerSet, cbIdx, curChildren = pNode, pOwner, pSet, pIdx, nil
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
			unsubscribe(node[i], node, node[i + 1])
			node[i], node[i + 1] = nil, nil
		end
	end
	@native
	function disposeChildList(c: any, value: any, destroyed: boolean)
		curChildren = nil
		if not hasHooks and not hasDestroys and nFailed == 0 then
			const hasCompEq = liveCompEquals > 0
			local k = c[1]
			while k >= 2 do
				const node = c[k]
				if not node[OBSERVERS] then
					if node[FN] then
						if not node[CHILDREN] then
							if hasCompEq and node.equals then
								liveCompEquals -= 1
								slowCommit = liveCompEquals > 0
							end
							for i = SRC1, node[NSRC] - 1 do
								node[i] = nil
							end
							node[FN], node[NSRC], node[STAMP], node[VALUE], node[OBSERVERS] =
								nil, DISPOSED_NSRC, LIVE_MAX_IDLE, nil, nil
						else
							disposeOne(node)
						end
					end
				elseif node[HEIGHT] == INF and node[E_FN] and not node[E_CHILDREN] then
					const nsrc = node[E_NSRC]
					node[E_FN], node[STAMP], node[E_NSRC] = nil, INF, DISPOSED_NSRC
					if nsrc == E_SRC1 + 2 then
						const s, j = node[E_SRC1], node[E_SRC1 + 1]
						const obs = s[OBSERVERS]
						if obs == node and c[k - 1] == s and not s[CHILDREN] and s[FN] then
							if hasCompEq and s.equals then
								liveCompEquals -= 1
								slowCommit = liveCompEquals > 0
							end
							const snsrc = s[NSRC]
							for i = snsrc - 2, SRC1, -2 do
								const ss, sj = s[i], s[i + 1]
								if ss[OBSERVERS] == sj then
									ss[sj + SIG_OBS0], ss[OBSERVERS] = nil, sj - 1
								else
									unsubscribe(ss, s, sj)
								end
								s[i], s[i + 1] = nil, nil
							end
							s[FN], s[NSRC], s[STAMP], s[VALUE], s[OBSERVERS], k =
								nil, DISPOSED_NSRC, LIVE_MAX_IDLE, nil, nil, k - 1
						elseif obs == j then
							s[j + SIG_OBS0], s[OBSERVERS] = nil, j - 1
						else
							unsubscribe(s, node, j)
						end
						node[E_SRC1], node[E_SRC1 + 1] = nil, nil
					elseif nsrc > E_SRC1 then
						unsubSources(node, E_SRC1, nsrc)
					end
				else
					disposeOne(node)
				end
				if hasHooks or hasDestroys or nFailed > 0 then
					for rem = k - 1, 2, -1 do
						disposeOne(c[rem])
					end
					break
				end
				k -= 1
			end
		else
			for k = c[1], 2, -1 do
				disposeOne(c[k])
			end
		end
		if anyCleanups and c.fns then
			runProtected(c.fns, value, destroyed, "cleanup")
		end
	end
	@native
	function disposeChildren(owner: any, slot: number, value: any, destroyed: boolean)
		const c = owner[slot]
		owner[slot] = false
		disposeChildList(c, value, destroyed)
	end
	const function runDestroys(destroys: { any }?, value: any)
		if destroys then
			dropDestroyCount()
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
			dropHookCount()
		end
	end
	@native
	function disposeOne(node: any)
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
				dropHookCount()
				if hooks[3] then
					unobs, hooks[1], hooks[2], hooks[3] = hooks[2], nil, nil, false
				end
			end
			if node.equals then
				liveSigEquals -= 1
				hasSigEquals = liveSigEquals > 0
			end
			for i = SIG_OBS1, n + SIG_OBS0 do
				removeSource(node[i], node)
			end
			table.clear(node)
			if owned then
				disposeChildList(owned, value, true)
			end
			if unobs then
				runHookNow(unobs, "onUnobserved")
			end
			runDestroys(destroys, value)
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
				if liveCompEquals > 0 and node.equals then
					liveCompEquals -= 1
					slowCommit = liveCompEquals > 0 or nFailed > 0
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
					if hooked then
						fireHook(node)
					end
				else
					clearRange(node, SRC1, nsrc - 1)
				end
				node[VALUE], node[OBSERVERS] = nil, nil
			end
			if hooked then
				endHooks()
			end
		end
		finish(node)
		if hasDestroys and node.destroys then
			destroys, node.destroys = node.destroys, nil
			runDestroys(destroys, value)
		end
	end
end

@native
const function reap(o: any, ...: any)
	const h = o[HEIGHT]
	if h == nil then
		const owned = o.owned
		if owned then
			o.owned = nil
			disposeChildList(owned, nil, true)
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
	elseif curNode or runningEffect ~= noEffect or (nestedRunning > 0 and epoch ~= outerEpoch) then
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
	const at = failed[node]
	if at == nil then
		return false
	end
	failed[node], nFailed = nil, nFailed - 1
	if nFailed == 0 then
		slowCommit = liveCompEquals > 0
	end
	return at == node[CHANGED]
end
@native
const function commitValue(node: any, new: any, obs: any, deferred: boolean, isSelfPull: boolean)
	node[VALUE], node[CHANGED] = new, epoch
	if nFailed > 0 then
		unfail(node)
	end
	propagateChange(node, obs, deferred, isSelfPull)
end
const function finishErrored(node: any, idx: number, newList: any, err: any, isSelfPull: boolean?)
	const targetIdx, isEff = if newList then newList[1] else idx, node[HEIGHT] == INF
	if not node[if isEff then E_FN else FN] then
		reap(node)
		return
	end
	const nslot = if isEff then E_NSRC else NSRC
	const last = node[nslot]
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
	node.err, node[STAMP] = err, if node[OBSERVERS] then ERRORED else STALE
	if forceCommitNode == node then
		forceCommitNode = nil
	end
	markChanged(node, isSelfPull)
	if not failed[node] then
		nFailed, slowCommit = nFailed + 1, true
	end
	failed[node] = node[CHANGED]
end
@native
const function reconcileComputed(node: any, idx: number, last: number, newList: any): boolean
	const savedForced = slowCommit and forceCommitNode == node
	if savedForced then
		forceCommitNode = nil
	end
	if not node[FN] then
		node[VALUE] = nil
		reap(node)
		return false
	end
	reconcile(node, NSRC, last, if newList then newList[1] else idx, newList, node[OBSERVERS] ~= false)
	if not node[FN] then
		return false
	elseif savedForced then
		forceCommitNode = node
	end
	return true
end
const function commitComputedSlow(node: any, new: any, prev: any, obs: any, def: boolean, selfPull: boolean, ...: any)
	const forced = forceCommitNode == node
	if forced then
		forceCommitNode = nil
	end
	if (not sameVal(new, prev) or forced) and (prev == prev or new ~= SAME_VALUE) then
		commitValue(node, new, obs, def, selfPull)
	elseif nFailed > 0 and unfail(node) then
		markChanged(node, selfPull)
		node[STAMP] = epoch
	end
end
@native
const function runComputed(node: any)
	const pPullSelf = pullSelfNode
	const isSelfPull = pPullSelf == node
	pullSelfNode = nil
	local deferred, rerunsCount = node[STAMP] == DEFERRED, 0
	if deferred and node[CHILDREN] == nil then
		node[CHILDREN] = false
	end
	while true do
		node[STAMP] = epoch
		if node[CHILDREN] then
			disposeChildren(node, CHILDREN, node[VALUE], false)
			if not node[FN] then
				break
			end
		end
		const pNode, pIdx, pNew, pRun, pEval = curNode, curIdx, curNew, curRun, evalNode
		const hadExtra, pRunning = ownExtra, runningEffect
		local pCtx: any, pOwner: any, pSet: boolean = nil, nil, false
		if hadExtra then
			pCtx, pOwner, pSet = curCtx, curOwner, ownerSet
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
		evalNode, curRun, curNode, curIdx, curNew, curChildren = node, -1, node, SRC1, nil, nil
		const new = node[FN](node[VALUE])
		const idx, newList = curIdx, curNew
		curNode, curIdx, curNew, curRun, curChildren, runningEffect = pNode, pIdx, pNew, pRun, nil, pRunning
		if hadExtra then
			if pCtx ~= nil or curCtx ~= nil then
				setCtx(pCtx)
			end
			curOwner, ownerSet, ownExtra = pOwner, pSet, pSet or pCtx ~= nil
		elseif ownExtra then
			setCtx(nil)
			ownerSet, ownExtra = false, false
		end
		if effFrame ~= nil and popOuterEffect(pRunning, effFrame) then
			selfWritten = pRunning
		end
		local obs, last = node[OBSERVERS], node[NSRC]
		if idx ~= last then
			if not obs and idx > last then
				node[NSRC] = idx
			else
				if not slowCommit and node[FN] then
					reconcile(node, NSRC, last, if newList then newList[1] else idx, newList, obs ~= false)
					if not node[FN] then
						evalNode = pEval
						break
					end
				elseif not reconcileComputed(node, idx, last, newList) then
					evalNode = pEval
					break
				end
				obs = node[OBSERVERS]
			end
		end
		evalNode = pEval
		const selfDirty, prevVal = node[STAMP] == 0, node[VALUE]
		node[STAMP] = if obs and node[HEIGHT] <= heapMin then node[HEIGHT] + LIVE_BASE else epoch
		if slowCommit then
			commitComputedSlow(node, new, prevVal, obs, deferred, isSelfPull)
		elseif
			new ~= prevVal
			and (type(new) ~= "number" or new == new or type(prevVal) ~= "number" or prevVal == prevVal)
		then
			node[VALUE] = new
			node[CHANGED] = epoch
			if (obs and not deferred) or curNode or runningEffect ~= noEffect or nestedRunning > 0 then
				propagateChange(node, obs, deferred, isSelfPull)
			end
		end
		if not selfDirty then
			break
		end
		deferred, rerunsCount = false, rerunsCount + 1
		if rerunsCount > RERUN_LIMIT then
			curNode, curIdx, curNew, evalNode = node, node[NSRC], nil, node
			error("Flux detected a cyclic or unstable computed", 0)
		end
	end
	pullSelfNode = pPullSelf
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
		curNode, pullPoolBusy, stNode[1], stI[1] = nil, true, root, initSlot(root)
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
	const hadEffFrame = pRunning ~= noEffect and nestedRunning > 0 and activeEffects[pRunning] ~= nil
	const curPullSelf, curLivePull, hadExtra, pCtx, pOwner, pSet, wasPullBusy =
		pullSelfNode, livePull, ownExtra, curCtx, curOwner, ownerSet, pullPoolBusy
	local ok, err = pcall(f, node)
	if ok then
		return
	end
	if not wasPullBusy and pullPoolBusy then
		pullPoolBusy = false
		table.clear(pullPoolNode)
	end
	const e, idx, new = evalNode, curIdx, curNew
	curNode, curIdx, curNew, curRun, evalNode, runningEffect, curChildren =
		pNode, pIdx, pNew, pRun, pEval, pRunning, nil
	const pushed = if not hadEffFrame
			and pRunning ~= nil
			and pRunning ~= OUTER_ACTIVE
		then activeEffects[pRunning]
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
		if hadExtra then pOwner else curOwner, if hadExtra then pSet else false, hadExtra, nil, false
	if e ~= pEval and e then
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
				maybeFlushPrunes()
				error(node.err, 0)
			end
		end
	elseif (st == 0 and not live) or (live and st == DEFERRED) then
		fn = runComputed
	elseif st == 0 or (live and (st >= STALE or node[HEIGHT] > heapMin)) or (not live and node[FN]) then
		fn = pullGraph
	elseif live then
		node[STAMP] = node[HEIGHT] + LIVE_BASE
	end
	if fn then
		guarded(fn, node, 1, pPullSelf, pLivePull)
	end
	pullSelfNode, livePull = pPullSelf, pLivePull
	maybeFlushPrunes()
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
	const pNode, pIdx, pNew, pRun, pEval, pCtx = curNode, curIdx, curNew, curRun, evalNode, curCtx
	const pPullSelf, pLivePull, pOwner, pSet, pCh = pullSelfNode, livePull, curOwner, ownerSet, curChildren
	const pRunning, pSelf, pEffEpoch = runningEffect, selfWritten, effEpoch
	ownerSet = false
	if isSync then
		curOwner = nil
	else
		pullSelfNode, livePull = nil, false
		if e[E_CHILDREN] then
			disposeChildren(e, E_CHILDREN, nil, false)
			if not e[E_FN] then
				pullSelfNode, livePull, ownerSet, ownExtra = pPullSelf, pLivePull, pSet, pSet or pCtx ~= nil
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
	ownExtra, runningEffect, selfWritten, curNode, curIdx, curNew, curRun, curChildren =
		curCtx ~= nil, if isSync then noEffect else e, nil, e, E_SRC1, nil, -1, nil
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
	if curCtx ~= nil then
		n.ctx, hasEffContext = curCtx, true
	end
	return execEffect(n, true)
end

local stabilize: () -> ()
do
	@native
	const function checkDeferOrDispose(node: any, obs0: any, children: any, ...: any): boolean
		if children then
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
		node[STAMP] = DEFERRED
		return false
	end

	@native
	const function checkObsDeferred(node: any, obs0: any, children: any): boolean
		if children then
			return checkDeferOrDispose(node, obs0, children)
		end
		const oh0 = obs0[HEIGHT]
		if oh0 then
			const st1 = obs0[STAMP]
			if (st1 == 0 or st1 == DEFERRED) and oh0 ~= INF then
				node[STAMP] = DEFERRED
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
				curNode = nil
				return false
			end
		elseif not reconcileComputed(node, idx, last, newList) then
			curNode = nil
			return false
		end
		if node[STAMP] ~= 0 then
			node[STAMP] = if node[OBSERVERS] ~= false then node[HEIGHT] + LIVE_BASE else epoch
		end
		return true
	end
	@native
	const function fanoutObservers(obs: any)
		const hp, q = heap, queue
		local qt, hMax = queueTail, heapMax
		for i = OBS1, obs[1] do
			const o = obs[i]
			if o[STAMP] ~= 0 then
				o[STAMP] = 0
				const oH = o[HEIGHT]
				if oH ~= INF then
					if not o[NEXT] then
						o[NEXT], hp[oH] = hp[oH] or true, o
						if oH > hMax then
							hMax = oH
						end
					end
				else
					qt += 1
					q[qt] = o
				end
			end
		end
		queueTail, heapMax = qt, hMax
	end

	-- plexer-ignore[monster_functions]: hot-path stabilization loop kept inlined for zero-overhead benchmark throughput
	@native
	function stabilize()
		const hp, q, hasNested = heap, queue, nestedRunning > 0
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
				if node[STAMP] == 0 then
					if node[HEIGHT] ~= h then
						insert(node)
					else
						local obs0 = node[OBSERVERS]
						if obs0 and node[CHILDREN] ~= false and not checkObsDeferred(node, obs0, node[CHILDREN]) then
							obs0 = nil
						end
						if obs0 then
							while true do
								node[STAMP] = lMax
								curRun = -1
								curNode, curIdx = node, SRC1
								const old = node[VALUE]
								const new = node[FN](old)
								const idx, last = curIdx, node[NSRC]
								if idx ~= last and not stabilizeReconcile(node, idx, last) then
									break
								end
								if
									new ~= old
									and (type(new) ~= "number" or new == new or type(old) ~= "number" or old == old)
								then
									if slowCommit then
										if new == SAME_VALUE then
											commitComputedSlow(node, new, old, node[OBSERVERS], false, false)
											break
										elseif nFailed > 0 then
											unfail(node)
										end
									end
									node[VALUE] = new
									node[CHANGED] = epoch
									if hasNested and epoch ~= outerEpoch then
										scanOuterEffects(node, nil, true)
									end
									const obs = node[OBSERVERS]
									if obs then
										const oh = obs[HEIGHT]
										if oh then
											if obs[STAMP] ~= 0 then
												if oh == INF then
													if hasNested and activeEffects[obs] ~= nil then
														scanOuterEffects(node, obs, true)
													else
														obs[STAMP] = 0
														const qt = queueTail + 1
														queueTail, q[qt] = qt, obs
													end
												elseif oh <= heapMin and obs[CHILDREN] == false then
													h = oh
													const nhp = hp[oh]
													if nhp then
														nx = nhp
													else
														nx = true
														heapMin = oh + 1
													end
													lMax = oh + LIVE_BASE
													liveMax = lMax
													node = obs
													continue
												else
													obs[STAMP] = 0
													if not obs[NEXT] then
														obs[NEXT] = hp[oh] or true
														hp[oh] = obs
														if oh > heapMax then
															heapMax = oh
														end
													end
												end
											end
										elseif hasNested then
											notifyObservers(obs, node)
										else
											fanoutObservers(obs)
										end
									end
								elseif slowCommit then
									commitComputedSlow(node, new, old, node[OBSERVERS], false, false)
								end
								break
							end
						end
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
		curNode, heapMin, liveMax, heapMax = nil, INF, LIVE_MAX_IDLE, 0
	end
end

local flush: () -> ()
do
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
		if idx == last + 2 and not hasHooks and e[E_FN] then
			const s = e[last]
			if not s[HEIGHT] then
				const n0 = s[OBSERVERS]
				if n0 ~= nil then
					const n = n0 + 1
					s[OBSERVERS], s[n + SIG_OBS0], e[last + 1] = n, e, n
				else
					e[last + 1] = 0
				end
				e[E_NSRC] = idx
				return
			elseif s[OBSERVERS] == false then
				if goLive(s, e) then
					e[last + 1], e[E_NSRC] = OBS1, idx
					return
				end
			else
				const back = subscribe(s, e)
				if back >= 0 then
					e[last + 1], e[E_NSRC] = back, idx
					return
				end
			end
			curNode, runningEffect, evalNode, curIdx, curNew = nil, noEffect, e, last, nil
			reconcile(e, E_NSRC, last, idx, nil, true)
			return
		end
		const newList = curNew
		curNode, runningEffect, evalNode, curIdx, curNew = nil, noEffect, e, last, nil
		if e[E_FN] then
			reconcile(e, E_NSRC, last, if newList then newList[1] else idx, newList, true)
		end
		evalNode = nil
		if not e[E_FN] then
			reap(e)
		end
	end
	@native
	const function drain()
		while true do
			if heapMin ~= INF then
				stabilize()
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
			for i = qh, tail do
				const e = q[i]
				queueHead = i + 1
				if e[STAMP] ~= 0 or not e[E_FN] then
					continue
				end
				if e[E_CHILDREN] then
					runningEffect = noEffect
					disposeChildren(e, E_CHILDREN, nil, false)
					if not e[E_FN] then
						if heapMin ~= INF then
							break
						end
						continue
					end
				end
				const fn: () -> () = e[E_FN]
				e[STAMP], curRun, runningEffect, curNode, curIdx = INF, -1, e, e, E_SRC1
				if hasEffContext and e.ctx ~= curCtx then
					const baseCtx = curCtx
					setCtx(e.ctx)
					ownExtra = e.ctx ~= nil
					fn()
					setCtx(baseCtx)
					ownExtra = baseCtx ~= nil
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
				if heapMin ~= INF then
					break
				end
			end
			curNode, runningEffect = nil, noEffect
			if queueHead > queueTail then
				if queueTail > 16384 then
					queue, queueCap = {}, 0
				elseif queueHead == 2 and queueTail == 1 then
					q[1] = nil
				else
					queueCap = math.max(queueCap, queueTail)
					table.clear(q)
				end
				queueHead, queueTail, counted = 1, 0, 0
				if heapMin == INF then
					break
				end
			end
		end
	end
	local rawError: any = nil
	const function drainTraceback(err: any): any
		rawError = err
		return traceback(err)
	end
	const function recover(err: any)
		repeat
			if pullPoolBusy then
				pullPoolBusy = false
				table.clear(pullPoolNode)
			end
			const e, rawErr, idx = curNode or evalNode, rawError, curIdx
			curNode, evalNode, rawError, curChildren, ownExtra, runningEffect = nil, nil, nil, nil, false, noEffect
			setCtx(nil)
			if e then
				finishErrored(e, idx, curNew, rawErr)
				curNew = nil
				const h = e[HEIGHT]
				if (h == INF and e[E_FN]) or (h and h ~= SCOPE and e[FN] and not e[OBSERVERS]) then
					warn(`[Flux] suppressed effect error:\n{err}`)
				end
			end
			local ok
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
		const baseCtx, pNode, pIdx, pNew, pRun, pEval = curCtx, curNode, curIdx, curNew, curRun, evalNode
		const pPullSelf, pLivePull, pRunning, pSelf, pEffEpoch, pSet =
			pullSelfNode, livePull, runningEffect, selfWritten, effEpoch, ownerSet
		const outerFrame = if pRunning ~= noEffect
			then pushOuterEffect(pRunning, pIdx, pNew, pRun, pEval == nil or pEval == pRunning, pEffEpoch, false)
			else nil
		curNode, evalNode, ownerSet, curChildren, pullSelfNode, livePull, effEpoch, runningEffect, selfWritten, ownExtra =
			nil, nil, false, nil, nil, false, -1, noEffect, nil, false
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
		runningEffect, selfWritten, ownerSet, ownExtra =
			pRunning, if outerWritten then pRunning else pSelf, pSet, pSet or baseCtx ~= nil
		flushing = false
		if pendingPrunes ~= nil then
			maybeFlushPrunes()
		end
		if not okFlush then
			error(flushErr, 0)
		end
	end
	const function flushRecoverFast(err: any, pIdx: number, pNew: any, pRun: number)
		const okFlush, flushErr = pcall(recover, err)
		curIdx, curNew, curRun, passes = pIdx, pNew, pRun, 0
		if anyReruns then
			clearReruns()
		end
		flushing = false
		if pendingPrunes ~= nil then
			maybeFlushPrunes()
		end
		if not okFlush then
			error(flushErr, 0)
		end
	end
	@native
	function flush()
		if flushing or (heapMin == INF and queueHead > queueTail) then
			return
		end
		flushing = true
		if
			curNode == nil
			and evalNode == nil
			and runningEffect == nil
			and not ownExtra
			and not livePull
			and pullSelfNode == nil
		then
			const pIdx, pNew, pRun = curIdx, curNew, curRun
			const ok, err = (xpcall :: (any, any) -> (boolean, any))(drain, drainTraceback)
			if not ok then
				flushRecoverFast(err, pIdx, pNew, pRun)
				return
			end
			curIdx, curNew, curRun, passes = pIdx, pNew, pRun, 0
			if anyReruns then
				clearReruns()
			end
			flushing = false
			if pendingPrunes ~= nil then
				maybeFlushPrunes()
			end
			return
		end
		flushSlow()
	end
end

-- Ownership & dependency tracking -------------------------------------------------------------------------------------

@native
const function childrenOf(o: any): any
	const h = o[HEIGHT]
	const slot: any = if h == nil then "owned" elseif h == INF then E_CHILDREN else CHILDREN
	const c = o[slot] or { 1 }
	o[slot] = c
	return c
end

local attachChild: (node: any) -> ()
do
	@native
	const function attachSlow(node: any, ...: any)
		const o = if ownExtra then currentOwner() else (curNode or curOwner)
		if o then
			const c = childrenOf(o)
			const n = c[1] + 1
			c[1], c[n] = n, node
			if not ownExtra and curNode == nil and not flushing and o[HEIGHT] == SCOPE then
				curChildren = c
			end
		end
		if ownExtra and curCtx ~= nil then
			const ctx, h = curCtx, node[HEIGHT]
			node.ctx = ctx
			if h == INF then
				hasEffContext = true
			elseif h and h ~= SCOPE then
				const fn = node[FN]
				node[FN] = function(prev: any)
					const p, pe = curCtx, ownExtra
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
	function attachChild(node: any)
		const c = curChildren
		if c then
			const n = c[1] + 1
			c[1], c[n] = n, node
		elseif ownExtra or curNode or curOwner then
			attachSlow(node)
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
		node[SEEN], stampedTo, curIdx = run, idx, DIVERGED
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
		if idx ~= DIVERGED and r[idx] == nil and (idx == E_SRC1 or idx == SRC1) then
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
const function memoSlow(n: any, trackMode: number, ...: any): any
	local forSelf = trackMode == 1
	if trackMode == 2 then
		const r, idx = curNode, curIdx
		if (idx == SRC1 or idx == E_SRC1) and n[OBSERVERS] ~= nil and n ~= r and r[idx] == nil then
			r[idx], r[idx + 1], curIdx, forSelf = n, 0, idx + 2, true
		else
			forSelf = track(n)
		end
	end
	if n[STAMP] > liveMax and n[STAMP] ~= epoch then
		pull(n, forSelf)
	end
	return n[VALUE]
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
	const r = curNode
	if r then
		const i = curIdx
		if r[i] == node then
			curIdx = i + 2
			const st = node[STAMP]
			return if st <= liveMax or st == epoch then node[VALUE] else (memoSlow(node, 1))
		elseif node[SEEN] ~= curRun then
			return (memoSlow(node, 2))
		end
	end
	const st = node[STAMP]
	return if st <= liveMax or st == epoch then node[VALUE] else (memoSlow(node, 0))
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
const function checkEquals(eq: (any, any) -> boolean, a: any, b: any): boolean
	const pNode = curNode
	if pNode == nil then
		return eq(a, b)
	end
	curNode = nil
	const ok, same = pcall(eq, a, b)
	curNode = pNode
	if not ok then
		error(same, 0)
	end
	return same
end
@native
const function setSignal(node: any, value: any, force: boolean?): any
	if not force then
		const prev = node[VALUE]
		if hasSigEquals and node.equals then
			if checkEquals(node.equals, prev, value) then
				return value
			end
		elseif
			prev == value or (type(value) == "number" and value ~= value and type(prev) == "number" and prev ~= prev)
		then
			return value
		end
	end
	const n = node[OBSERVERS]
	if not n then
		return value
	end
	const ep = epoch + 1
	node[VALUE], epoch, node[SIG_CHANGED] = value, ep, ep
	if not curNode and not runningEffect then
		if n > 0 then
			const hp, q = heap, queue
			if n == 1 then
				const o = node[SIG_OBS1]
				if o[STAMP] ~= 0 then
					const h = o[HEIGHT]
					o[STAMP] = 0
					if h == INF then
						const qt = queueTail + 1
						queueTail, q[qt] = qt, o
					elseif not o[NEXT] then
						o[NEXT], hp[h] = hp[h] or true, o
						if h < heapMin then
							heapMin, liveMax = h, h + LIVE_BASE
						end
						if h > heapMax then
							heapMax = h
						end
					end
				end
			else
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
			end
			if wakeHook ~= nil and not flushing then
				(wakeHook :: () -> ())()
			end
		end
		return value
	end
	if n > 0 then
		markObservers(node, n)
		if wakeHook ~= nil and not flushing then
			(wakeHook :: () -> ())()
		end
	end
	markSelf(node)
	return value
end
@native
const function setData(n: any, v: any, f: boolean?): any
	const h = n[HEIGHT]
	if h == nil then
		return setSignal(n, v, f)
	elseif h ~= INF and h ~= SCOPE then
		error("cannot write to a read-only computed node", 3)
	end
	return v
end
@native
const function updateNode(n: any)
	const h = n[HEIGHT]
	if h == nil then
		setSignal(n, n[VALUE], true)
	elseif h ~= INF and h ~= SCOPE then
		error("cannot update a read-only computed node", 3)
	end
	wakeIfPending()
end
const function onDestroy(node: node, fn: (oldValue: any) -> ())
	if isDisposed(node) then
		runProtected({ fn }, nil, true, "onDestroy")
	elseif node.destroys then
		table.insert(node.destroys, fn)
	else
		node.destroys, liveDestroys, hasDestroys = { fn }, liveDestroys + 1, true
	end
end
const function onHook(node: node, which: number, fn: () -> ()): any?
	if isDisposed(node) then
		return nil
	end
	const h = node.hooks or { [3] = isNodeObserved(node) }
	if node.hooks == nil then
		node.hooks, liveHooks, hasHooks = h, liveHooks + 1, true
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
				dropHookCount()
			end
		end
	end
end

local untrack: <A..., R...>(fn: (A...) -> R..., A...) -> R...

const Node: any, SignalMT: any, ComputedMT: any = (function(): (any, any, any)
	local Node: any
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
		if fn ~= nil then
			if type(fn) ~= "function" then
				error(`node:update expected a function or nil, got {compatTypeof(fn)}`, 2)
			end
			const cur = self:peek()
			self:set(if curNode ~= nil then untrack(fn, cur) else fn(cur))
		else
			updateNode(rawget(self, 1))
		end
		return self
	end
	Node = {
		__call = function(self: any, value: any?, force: boolean?): any
			const n = rawget(self, 1)
			return if value == nil and not force then getData(n) else setData(n, value, force)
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
		Writes `value` (`node(value)` does the same) and skips propagation when it equals the current value under
		SameValueZero (`NaN == NaN` does not re-propagate) or the node's `equals` comparator. Pass `force = true` to
		notify dependents anyway.

		[Open Documentation](https://flux.kohl.gg/guide/concepts/signals#updating-a-signal)
		]]
		set = function(self: any, value: any, force: boolean?): any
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
			disposeOne(rawget(self, 1))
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
	@native
	const function signalSet(self: any, value: any, force: boolean?): any
		return setSignal(rawget(self, 1), value, force)
	end
	@native
	const function signalPeek(self: any): any
		return rawget(self, 1)[VALUE]
	end
	@native
	const function signalGet(self: any): any
		const node = rawget(self, 1)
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
	const function signalCall(self: any, value: any?, force: boolean?): any
		const node = rawget(self, 1)
		if value == nil and not force then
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
		return setSignal(node, value, force)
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
		const node = rawget(self, 1)
		const r = curNode
		if r then
			const i = curIdx
			if r[i] == node then
				curIdx = i + 2
				const st = node[STAMP]
				return if st <= liveMax or st == epoch then node[VALUE] else (memoSlow(node, 1))
			elseif node[SEEN] ~= curRun then
				return (memoSlow(node, 2))
			end
		end
		const st = node[STAMP]
		return if st <= liveMax or st == epoch then node[VALUE] else (memoSlow(node, 0))
	end
	@native
	const function computedCall(self: any, value: any?, force: boolean?): any
		if value ~= nil or force then
			error("cannot write to a read-only computed node", 2)
		end
		const node = rawget(self, 1)
		const r = curNode
		if r then
			const i = curIdx
			if r[i] == node then
				curIdx = i + 2
				const st = node[STAMP]
				return if st <= liveMax or st == epoch then node[VALUE] else (memoSlow(node, 1))
			elseif node[SEEN] ~= curRun then
				return (memoSlow(node, 2))
			end
		end
		const st = node[STAMP]
		return if st <= liveMax or st == epoch then node[VALUE] else (memoSlow(node, 0))
	end
	const SignalMT = deriveMT({
		__call = signalCall,
		peek = signalPeek,
		get = signalGet,
		set = signalSet,
	}, false)
	const ComputedMT = deriveMT({
		__call = computedCall,
		peek = computedPeek,
		get = computedGet,
	}, true)
	register(Node, Node.Destroy)
	register(SignalMT, Node.Destroy)
	register(ComputedMT, Node.Destroy)
	return Node, SignalMT, ComputedMT
end)()

@native
const function isNodeMT(mt: any): boolean
	return mt ~= nil
		and (mt == SignalMT or mt == ComputedMT or mt == Node or (type(mt) == "table" and mt.__type == Node))
end
@native
const function isNode(obj: unknown): boolean
	return isNodeMT(getmetatable(obj :: any))
end
@native
const function isReactive(v: unknown): boolean
	return type(v) == "function" or isNode(v)
end

-- Untracking, owners & isolation --------------------------------------------------------------------------------------

@native
const function suspendTracking(): (any, any, boolean, any)
	const n, pOwner, pSet, pEval = curNode, curOwner, ownerSet, evalNode
	curNode, curChildren = nil, nil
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
		if mt == SignalMT then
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
			n, nil, pOwner, pSet, pEval, pSet or curCtx ~= nil
		if not ok then
			error(res, 0)
		end
		return res
	end
	return object
end
@native
const function cleanup<T>(obj: T & Clean.CheckCleanable<T, false>)
	const owner = currentOwner()
	if not owner then
		error("cannot cleanup outside a reactive owner", 2)
	elseif type(obj) ~= "function" and not isCleanable(obj) then
		error(`cannot cleanup given object: {typeof(obj)}`, 2)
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
	const o, ctx = currentOwner(), curCtx
	if o ~= nil and o.ctx ~= ctx then
		const tokens = if ctx ~= nil then (ctx.tokens or setmetatable({}, { __mode = "kv" })) else rootOwnerTokens
		if ctx ~= nil then
			ctx.tokens = tokens
		end
		const tok = tokens[o] or { [HEIGHT] = OWNER_TOKEN, owner = o, ctx = ctx }
		tokens[o] = tok
		return tok
	end
	return o
end
Clock._internal.setOwnerHooks(getOwner, cleanup)

@native
const function suspend(): (boolean, any, any, boolean, any, any, any)
	const pNode, pOwner, pSet, pEval, pCh = curNode, curOwner, ownerSet, evalNode, curChildren
	if pNode == nil and pOwner == nil and not pSet and pEval == nil and pCh == nil then
		return false, nil, nil, false, nil, nil, nil
	end
	const pCtx = curCtx
	curNode, curOwner, ownerSet, ownExtra, evalNode, curChildren = nil, nil, false, pCtx ~= nil, nil, nil
	return true, pNode, pOwner, pSet, pCtx, pEval, pCh
end
@native
const function restore(active: boolean, pNode: any, pOwner: any, pSet: boolean, pCtx: any, pEval: any, pCh: any)
	if active then
		curNode, curOwner, ownerSet, evalNode, curChildren = pNode, pOwner, pSet, pEval, pCh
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
const function withOwner(node: any, fn: () -> ...any): ...any
	const raw: any = if node == nil then nil elseif isNode(node) then rawget(node, 1) else node
	const isTok = raw ~= nil and raw[HEIGHT] == OWNER_TOKEN
	local owner: node? = if isTok then raw.owner else raw
	const pNode, pOwner, pSet, pCtx, pEval = curNode, curOwner, ownerSet, curCtx, evalNode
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
	return finishScoped(pNode, pOwner, pSet, pCtx, pEval, nil, "withOwner", owner, root, xpcall(fn, traceback))
end
@native
function untrack<A..., R...>(fn: (A...) -> R..., ...: A...): R...
	if type(fn) ~= "function" then
		error("Flux.untrack expects a function", 2)
	end
	const n, o, s, ev = suspendTracking()
	return finishScoped(
		n,
		o,
		s,
		curCtx,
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
export type Here = <R...>(fn: () -> R...) -> R...
type Hooks = {
	read onObserved: (self: unknown, fn: () -> ()) -> (),
	read onUnobserved: (self: unknown, fn: () -> ()) -> (),
}
type OpReader<T> = { read get: (self: unknown) -> T }
type OpNum = number | OpReader<number>
type OpStr = string | OpReader<string>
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
--- @ignore
export type OpMul =
	((self: OpNum, rhs: OpNum) -> number)
	& ((self: OpVec3, rhs: OpVec3 | OpNum) -> Vector3)
	& ((self: OpVec2, rhs: OpVec2 | OpNum) -> Vector2)
	& ((self: OpVec, rhs: OpVec | OpNum) -> vector)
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
	read __call: (self: unknown, _: nil) -> T,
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
export type StateOperators<T> = {
	read __call: ((self: unknown, value: T?) -> T) & ((self: unknown, value: T, force: boolean) -> T),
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
--[[
Cleanup scope created by `Flux.scope` that tears down its children and `onDestroy` callbacks when destroyed.

[Open Documentation](https://flux.kohl.gg/guide/concepts/scopes)
]]
export type Scope = {
	--[[
	Tears down every child scope, reaction, instance, and `cleanup` registered inside this scope.

	[Open Documentation](https://flux.kohl.gg/guide/concepts/scopes#disposing-by-hand-with-flux-dispose)
	]]
	read Destroy: (self: unknown) -> (),
	--[[
	Registers `fn` to run when this scope is destroyed.

	[Open Documentation](https://flux.kohl.gg/guide/concepts/signals#destroying-a-signal)
	]]
	read onDestroy: (self: unknown, fn: (oldValue: unknown) -> ()) -> (),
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
		read peek: (self: unknown) -> T,
		--[[
	Reads the node's current value (`node()` does the same) and subscribes the active
	[computed](https://flux.kohl.gg/guide/concepts/computeds) or [effect](https://flux.kohl.gg/guide/concepts/effects).

	[Open Documentation](https://flux.kohl.gg/guide/concepts/signals#reading-a-signal)
	]]
		read get: (self: unknown) -> T,
		--[[
	Disconnects the node from its sources and observers, then runs its pending
	[`Flux.cleanup`](https://flux.kohl.gg/guide/concepts/effects#cleanup-with-flux-cleanup) values and `onDestroy`
	callbacks. Later reads return `nil`.

	[Open Documentation](https://flux.kohl.gg/guide/concepts/signals#destroying-a-signal)
	]]
		read Destroy: (self: unknown) -> (),
		--[[
	Registers `fn` to run with the node's last value when the node is destroyed. Unlike `Flux.cleanup`, `onDestroy`
	callbacks run only on final teardown and survive re-runs.

	[Open Documentation](https://flux.kohl.gg/guide/concepts/signals#destroying-a-signal)
	]]
		read onDestroy: (self: unknown, fn: (oldValue: T) -> ()) -> (),
		--- @ignore
		read __fluxProp: T,
	},
	Operators<T>
>
--[[
Writable signal node whose `:set(value)` and call-write arguments are type-checked against `T`. Assignable wherever
`Node<T>` or `Reactive<T>` is expected.

[Open Documentation](https://flux.kohl.gg/guide/concepts/signals)
]]
export type State<T = unknown> = setmetatable<
	{
		--[[
	Reads the node's current value without subscribing the caller.

	[Open Documentation](https://flux.kohl.gg/guide/concepts/signals#reading-a-signal)
	]]
		read peek: (self: unknown) -> T,
		--[[
	Reads the node's current value (`node()` does the same) and subscribes the active
	[computed](https://flux.kohl.gg/guide/concepts/computeds) or [effect](https://flux.kohl.gg/guide/concepts/effects).

	[Open Documentation](https://flux.kohl.gg/guide/concepts/signals#reading-a-signal)
	]]
		read get: (self: unknown) -> T,
		--[[
	Writes `value` (`node(value)` does the same) and skips propagation when it equals the current value under
	SameValueZero (`NaN == NaN` does not re-propagate) or the node's `equals` comparator. Pass `force = true` to notify
	dependents anyway.

	[Open Documentation](https://flux.kohl.gg/guide/concepts/signals#updating-a-signal)
	]]
		read set: (self: unknown, value: T, force: boolean?) -> T,
		--[[
	Notifies the node's dependents without changing its value, or updates it untracked via `fn(current)` when `fn` is
	provided.

	[Open Documentation](https://flux.kohl.gg/guide/concepts/signals#transforming-or-forcing-an-update)
	]]
		read update: <N>(self: N, fn: ((current: T) -> T)?) -> N,
		--[[
	Disconnects the node from its sources and observers, then runs its pending
	[`Flux.cleanup`](https://flux.kohl.gg/guide/concepts/effects#cleanup-with-flux-cleanup) values and `onDestroy`
	callbacks. Later reads return `nil`.

	[Open Documentation](https://flux.kohl.gg/guide/concepts/signals#destroying-a-signal)
	]]
		read Destroy: (self: unknown) -> (),
		--[[
	Registers `fn` to run with the node's last value when the node is destroyed. Unlike `Flux.cleanup`, `onDestroy`
	callbacks run only on final teardown and survive re-runs.

	[Open Documentation](https://flux.kohl.gg/guide/concepts/signals#destroying-a-signal)
	]]
		read onDestroy: (self: unknown, fn: (oldValue: T) -> ()) -> (),
		--- @ignore
		read __fluxProp: T,
	},
	StateOperators<T>
>
--- @ignore
type NodeReader<T = unknown> = setmetatable<{
	read peek: (self: unknown) -> T,
	read get: (self: unknown) -> T,
	read __fluxProp: T,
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
export type Owner = { unknown }
--[[
Extracts the underlying value type `T` from a `Node<T>`, getter `() -> T`, or plain `T` (distributing over unions).

[Open Documentation](https://flux.kohl.gg/guide/concepts/components#strict-types)
]]
export type function Unwrap(value: type): type
	const function ret(fn: type): type
		const h = fn:returns().head
		return if h and h[1] then h[1] else types.singleton(nil)
	end
	const function nodeVal(t: type): type?
		const g = if t:is("table") then t:readproperty(types.singleton("get")) else nil
		return if g and g:is("function") and t:readproperty(types.singleton("peek")) then ret(g) else nil
	end
	const function unwrap(t: type): type
		if t:is("union") then
			const parts: { type } = {}
			const function add(p: type)
				if p:is("union") then
					for _, m in p:components() do
						add(m)
					end
				elseif not table.find(parts, p) then
					table.insert(parts, p)
				end
			end
			for _, p in t:components() do
				add(unwrap(p))
			end
			return if #parts == 1 then parts[1] else types.unionof(table.unpack(parts))
		elseif t:is("intersection") then
			for _, p in t:components() do
				const f = nodeVal(p)
				if f then
					return f
				end
			end
			return t
		end
		return if t:is("function") then ret(t) else (nodeVal(t) or t)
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
	for _, c in t:components() do
		if not c:is("function") then
			table.insert(keep, c)
		end
	end
	return if #keep == 0 then types.never elseif #keep == 1 then keep[1] else types.unionof(table.unpack(keep))
end

-- Constructors & exports ----------------------------------------------------------------------------------------------

const function wrapComputedEquals(node: any, fn: any, equals: any, ...: any)
	liveCompEquals, slowCommit, node.equals = liveCompEquals + 1, true, equals
	local init = false
	node[FN] = function(prev: any)
		const v = fn(prev)
		if init then
			const pNode, pEval = curNode, evalNode
			curNode, evalNode = nil, node
			const okEq, same = pcall(equals, prev, v)
			curNode, evalNode = pNode, pEval
			if not okEq then
				error(same, 0)
			elseif same then
				return if type(prev) == "number" and prev ~= prev then SAME_VALUE else prev
			end
		else
			init = true
		end
		if sameVal(v, prev) and node[FN] ~= nil then
			forceCommitNode = node
		end
		return v
	end
end
@native
const function makeSignalGetter(n: any): () -> any
	@native
	const function get(): any
		const r = curNode
		if r then
			const i = curIdx
			if r[i] == n then
				curIdx = i + 2
				return n[VALUE]
			elseif n[SEEN] ~= curRun then
				track(n)
			end
		end
		return n[VALUE]
	end
	return get
end
@native
const function makeMemoGetter(n: any): () -> any
	@native
	const function get(): any
		const r = curNode
		if r then
			const i = curIdx
			if r[i] == n then
				curIdx = i + 2
				const st = n[STAMP]
				if st <= liveMax or st == epoch then
					return n[VALUE]
				end
				return (memoSlow(n, 1))
			elseif n[SEEN] ~= curRun then
				return (memoSlow(n, 2))
			end
		end
		const st = n[STAMP]
		if st <= liveMax or st == epoch then
			return n[VALUE]
		end
		return (memoSlow(n, 0))
	end
	return get
end
@native
const function makeSignalSetter(node: any, equals: ((any, any) -> boolean)?): (value: any, force: boolean?) -> any
	if equals then
		return @native function(v: any, f: boolean?): any
			if not node[OBSERVERS] then
				return v
			end
			return if not f and checkEquals(equals, node[VALUE], v) then v else setSignal(node, v, true)
		end
	end
	return @native function(v: any, f: boolean?): any
		return setSignal(node, v, f)
	end
end
@native
const function createSignal<T>(initial: T, equals: ((a: T, b: T) -> boolean)?): (() -> T, (value: T, force: boolean?) -> T)
	const node: any = { initial, nil, 0, 0, 0 }
	@native
	const function get(): any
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
	if equals then
		const eq: any = equals
		return get :: any,@native 
			function(v: any, f: boolean?): any
				return if not f and checkEquals(eq, node[VALUE], v) then v else setSignal(node, v, true)
			end :: any
	end
	return get :: any, @native function(v: any, f: boolean?): any
		return setSignal(node, v, f)
	end :: any
end
@native
const function createMemo<T>(fn: (prev: NoInfer<T>?) -> T, equals: ((a: T, b: T) -> boolean)?): () -> T
	const node: any = { nil, 1, 0, false, 0, 0, fn, SRC1, false, false, nil, nil }
	if equals then
		wrapComputedEquals(node, fn, equals)
	end
	const c = curChildren
	if c then
		const k = c[1] + 1
		c[1], c[k] = k, node
	elseif ownExtra or curNode or curOwner then
		attachChild(node)
	end
	@native
	const function get(): any
		const r = curNode
		if r then
			const i = curIdx
			if r[i] == node then
				curIdx = i + 2
				const st = node[STAMP]
				if st <= liveMax or st == epoch then
					return node[VALUE]
				end
				return (memoSlow(node, 1))
			elseif node[SEEN] ~= curRun then
				return (memoSlow(node, 2))
			end
		end
		const st = node[STAMP]
		if st <= liveMax or st == epoch then
			return node[VALUE]
		end
		return (memoSlow(node, 0))
	end
	return get :: any
end
@native
const function createEffect(fn: (() -> ...unknown) | ((prev: nil) -> ...unknown))
	const node: any = { fn, INF, 0, E_SRC1, false, nil, nil }
	const c = curChildren
	if c then
		const k = c[1] + 1
		c[1], c[k] = k, node
	elseif ownExtra or curNode or curOwner then
		attachChild(node)
	else
		warn("[Flux] Flux.createEffect called outside an owning scope; it will run forever and cannot be disposed")
	end
	const qt = queueTail + 1
	queueTail, queue[qt] = qt, node
	if wakeHook ~= nil and not flushing and heapMin == INF and qt == queueHead then
		(wakeHook :: () -> ())()
	end
end

@native
const function scopeImpl(fn: (scope: Scope) -> ...any): (Scope, any)
	const inner = { nil, SCOPE, INF, true, false, false, true, false, false, false }
	attachChild(inner)
	const node: any = setmetatable({ inner }, Node)
	const pNode, pOwner, pSet, pIdx, pNew, pEval = curNode, curOwner, ownerSet, curIdx, curNew, evalNode
	if pEval == nil and pNode ~= nil and pNode ~= runningEffect then
		evalNode = pNode
	end
	curNode, curOwner, ownerSet, curChildren = nil, inner, false, nil
	const ok, result = xpcall(fn, traceback, node)
	curNode, curOwner, ownerSet, curIdx, curNew, evalNode, curChildren, ownExtra =
		pNode, pOwner, pSet, pIdx, pNew, pEval, nil, pSet or curCtx ~= nil
	if inner[FN] == false then
		reap(inner)
	end
	if not ok then
		disposeOne(inner)
		error(if type(result) == "string" then `error while running scope():\n{result}` else result, 0)
	end
	return node, result
end
@native
const function makeComputedNode(fn: any, equals: any): any
	const node: any = { nil, 1, 0, false, 0, 0, fn, SRC1, false, false, nil, nil }
	if equals then
		wrapComputedEquals(node, fn, equals)
	end
	attachChild(node)
	return node
end
@native
const function makeEffectNode(fn: (...any) -> ...any): any
	const node: any = { fn, INF, 0, E_SRC1, false, nil, nil }
	attachChild(node)
	const qt = queueTail + 1
	queueTail, queue[qt] = qt, node
	if wakeHook ~= nil and not flushing and heapMin == INF and qt == queueHead then
		(wakeHook :: () -> ())()
	end
	return node
end
@native
const function signalImpl(init: any, eq: any): any
	const n: any = { init, nil, 0, 0, 0 }
	if eq then
		n.equals, liveSigEquals, hasSigEquals = eq, liveSigEquals + 1, true
	end
	return setmetatable({ n }, SignalMT)
end
@native
const function computedImpl(fn: any, eq: any): any
	return setmetatable({ makeComputedNode(fn, eq) }, ComputedMT)
end
@native
const function effectImpl(fn: (...any) -> ...any): any
	return setmetatable({ makeEffectNode(fn) }, Node)
end
@native
const function getterImpl(node: any): any
	const mt = getmetatable(node)
	if mt == SignalMT then
		return makeSignalGetter(rawget(node, 1))
	elseif mt == ComputedMT then
		return makeMemoGetter(rawget(node, 1))
	elseif isNodeMT(mt) then
		const inner, rf: ((any) -> ())? = rawget(node, 1), if mt ~= Node then (mt :: any).__refresh else nil
		return function(): any
			if rf ~= nil then
				rf(node)
			end
			return getData(inner)
		end
	end
	error(`Flux.getter expects a node, got {compatTypeof(node)}`, 2)
end
@native
const function setterImpl(node: any): any
	const mt = getmetatable(node)
	if mt == SignalMT then
		const inner = rawget(node, 1)
		return makeSignalSetter(inner, inner.equals)
	elseif mt == ComputedMT then
		error("Flux.setter expects a writable signal, got computed", 2)
	elseif isNodeMT(mt) then
		const setM: ((any, any, boolean?) -> any)? = if mt ~= Node and type((mt :: any).set) == "function"
			then (mt :: any).set
			else nil
		const inner = rawget(node, 1)
		if setM == nil and inner[HEIGHT] ~= nil then
			error("Flux.setter expects a writable signal", 2)
		end
		return function(v: any, f: boolean?): any
			return if setM ~= nil then setM(node, v, f) else setData(inner, v, f)
		end
	end
	error(`Flux.setter expects a node, got {compatTypeof(node)}`, 2)
end
@native
const function runDisposer(obj: any, isRaw: boolean)
	const n, pEval = curNode, evalNode
	if pEval == nil and n ~= nil and n ~= runningEffect then
		evalNode = n
	end
	curNode, curChildren = nil, nil
	const mt = if not isRaw and type(obj) == "table" then getmetatable(obj) else nil
	if isRaw then
		disposeOne(obj)
	elseif mt == Node or mt == SignalMT or mt == ComputedMT then
		disposeOne(rawget(obj, 1))
	else
		clean(obj)
	end
	curNode, evalNode, curChildren = n, pEval, nil
end
const safeCreate = Safe.create({
	computed = computedImpl,
	signal = signalImpl,
	onDestroy = onDestroy,
	warn = warn,
	runProtected = function(tryFn: () -> any): (boolean, any, any)
		const self, pOwner, pSet, pCtx, pEval = curNode, curOwner, ownerSet, curCtx, evalNode
		const ok, result = pcall(tryFn)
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
		const n, pOwner, pSet = curNode, curOwner, ownerSet
		curNode, curChildren, curOwner, ownerSet, ownExtra = nil, nil, owner, true, true
		const ok, result = pcall(handler, err, reset)
		curNode, curChildren, curOwner, ownerSet, ownExtra = n, nil, pOwner, pSet, pSet or curCtx ~= nil
		if not ok then
			error(result, 0)
		end
		return result
	end,
})
const function safeImpl(tryFn: any, fallback: any, equals: any): any
	return safeCreate(tryFn, fallback, equals)
end

const Graph = {
	--[[
	Creates a writable [signal](https://flux.kohl.gg/guide/concepts/signals) holding `initial`. Uses `equals`
	(default SameValueZero, so `NaN == NaN` does not re-propagate) to skip unchanged writes. Signals are not owned
	by enclosing scopes and are garbage-collected once unreferenced.

	```luau
	const count = Flux.signal(0)
	count(count() + 1)
	```

	[Open Documentation](https://flux.kohl.gg/guide/concepts/signals)
	]]
	signal = signalImpl :: <T>(initial: T, equals: ((a: T, b: T) -> boolean)?) -> State<T>,
	--[[
	Creates a lazily cached [computed](https://flux.kohl.gg/guide/concepts/computeds) node derived from `fn`.
	Re-evaluates only when read after a dependency changes, and runs `equals` (default SameValueZero, so
	`NaN == NaN` does not re-propagate) untracked to keep the previous cached value and stop propagation when
	unchanged. Live self-cycles throw a cycle error; dormant or unobserved self-reads keep their cached value until
	observed.

	```luau
	const total = Flux.computed(function()
		return price() * quantity()
	end)
	```

	[Open Documentation](https://flux.kohl.gg/guide/concepts/computeds)
	]]
	computed = computedImpl :: <T>(fn: (prev: NoInfer<T>?) -> T, equals: ((a: T, b: T) -> boolean)?) -> Node<T>,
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
	Returns a plain function that reads `node` with tracking and skips wrapper `__call` overhead in hot loops.

	```luau
	const count = Flux.signal(0)
	const getCount = Flux.getter(count)
	Flux.effect(function()
		print(getCount())
	end)
	```

	[Open Documentation](https://flux.kohl.gg/guide/tips/optimization#zero-wrapper-primitives)
	]]
	getter = getterImpl :: <T>(node: Node<T>) -> () -> T,
	--[[
	Returns a plain function that writes `node` (`setter(value, force)`) and skips wrapper `__call` overhead in hot
	loops.

	[Open Documentation](https://flux.kohl.gg/guide/tips/optimization#zero-wrapper-primitives)
	]]
	setter = setterImpl :: <T>(node: State<T>) -> (value: T, force: boolean?) -> T,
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
	`Flux.effect`.

	```luau
	const count, setCount = Flux.createSignal(0)
	Flux.createEffect(function()
		print("count is", count())
	end)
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
	Runs `fn` in a new owner [scope](https://flux.kohl.gg/guide/concepts/scopes) and returns `(scope, result)`.
	Calling `scope:Destroy()` tears down every computed, effect, instance, and `cleanup` created inside `fn`.

	```luau
	const scope, frame = Flux.scope(function()
		return Flux.new "Frame" { Parent = gui }
	end)
	scope:Destroy() -- destroys the frame and everything bound to it
	```

	[Open Documentation](https://flux.kohl.gg/guide/concepts/scopes#creating-a-scope)
	]]
	scope = scopeImpl :: ((fn: (scope: Scope) -> ()) -> Scope) & (<T>(fn: (scope: Scope) -> T) -> (Scope, T)),
	--[[
	Captures the active scope into a reusable runner function (`runHere(fn)`). Returns `nil` once that scope is
	destroyed.

	[Open Documentation](https://flux.kohl.gg/guide/concepts/scopes#capturing-the-active-scope)
	]]
	here = function(): Here
		if currentOwner() == nil then
			error("Flux.here() must be called inside a reactive scope or effect", 2)
		end
		const home = scopeImpl(noop)
		const inner = rawget(home :: any, 1)
		return function<R...>(fn: () -> R...): R...
			return if inner[FN] ~= false then withOwner(home, fn) else nil :: any
		end
	end,
	--[[
	Registers `obj` to be disposed via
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
	dispose = function<T>(obj: T & Clean.CheckCleanable<T, true>)
		runDisposer(obj, false)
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
	withOwner = withOwner :: <T...>(node: Scope | Node<unknown> | Owner | nil, fn: () -> T...) -> T...,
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
	Creates a [computed](https://flux.kohl.gg/guide/concepts/computeds) that evaluates `tryFn` and returns
	`fallback` (a static value or an untracked `(err, reset) -> T` function) if `tryFn` throws. Partial child scopes
	and cleanups from `tryFn` dispose before `fallback` runs. Recovers automatically on tracked dependency changes
	or when `reset()` is called asynchronously or from an event handler (calling `reset()` synchronously inside
	`fallback` warns and is ignored).

	[Open Documentation](https://flux.kohl.gg/guide/tips/errors#structured-error-handling-flux-safe)
	]]
	safe = safeImpl :: (<T>(
		tryFn: () -> T,
		fallback: (err: unknown, reset: () -> ()) -> T,
		equals: ((a: T, b: T) -> boolean)?
	) -> Node<T>) & (<T>(tryFn: () -> T, fallback: NonFunction<T>, equals: ((a: T, b: T) -> boolean)?) -> Node<T>),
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
	Returns `true` if `object` is a Flux [node](https://flux.kohl.gg/guide/concepts/signals).

	[Open Documentation](https://flux.kohl.gg/guide/concepts/components#_2-reading-node-or-value-props-with-flux-read)
	]]
	isNode = isNode,
	--[[
	Returns `true` if `value` is a reactive source (a Flux [node](https://flux.kohl.gg/guide/concepts/signals) or a
	getter function).

	[Open Documentation](https://flux.kohl.gg/guide/concepts/components#_2-reading-node-or-value-props-with-flux-read)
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
			return type(n) == "table" and getmetatable(n) == SignalMT
		end,
		isComputed = function(n: any): boolean
			return type(n) == "table" and getmetatable(n) == ComputedMT
		end,
		signalGet = SignalMT.get,
		signalSet = SignalMT.set,
		rawSignal = function(init: any): any
			return { init, nil, 0, 0, 0 }
		end,
		rawSignalGet = getSignal,
		wrapSignal = function(inner: any): any
			return setmetatable({ inner }, SignalMT)
		end,
		disposeRawSignal = disposeOne,
		computedGet = ComputedMT.get,
		syncEffect = syncEffect,
		disposeRaw = function(inner: any)
			if inner ~= nil and inner[E_FN] ~= nil then
				runDisposer(inner, true)
			end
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
		liveHooks = function(): number
			return liveHooks
		end,
		isCleanable = isCleanable,
		register = register,
		watchUnobserved = watchUnobserved,
		getCtx = function(): any
			return curCtx
		end,
		isolate = isolate,
		suspend = suspend,
		restore = restore,
		hasPending = hasPending,
		snapshot = function(): (any, any, boolean, any, any, any)
			return curNode, curOwner, ownerSet, curCtx, evalNode, curChildren
		end,
		setWake = function(fn: (() -> ())?): (() -> ())?
			const p = wakeHook
			wakeHook = fn
			return p
		end,
		kindOf = kindOf,
		SignalMT = SignalMT,
		Node = table.freeze(Node),
		isStale = function(node: any): boolean
			const inner = rawget(node, 1)
			if inner[STAMP] == 0 or heapMin == INF then
				return inner[STAMP] == 0
			end
			const isEff = inner[HEIGHT] == INF
			for i = if isEff then E_SRC1 else SRC1, inner[if isEff then E_NSRC else NSRC] - 2, 2 do
				const s = inner[i]
				if s[HEIGHT] ~= nil and s[STAMP] > liveMax and s[STAMP] ~= epoch then
					return true
				end
			end
			return false
		end,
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
					dropDestroyCount()
				else
					destroys[i], destroys[n] = destroys[n], nil
				end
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
			pendingPrunes = pendingPrunes or {}
			table.insert(pendingPrunes :: { () -> () }, function()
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
}

return table.freeze(Graph)
