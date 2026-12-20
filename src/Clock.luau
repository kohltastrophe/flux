--!strict
--!optimize 2
--[[
Shared clock for timers, frame callbacks, and deterministic stepping in tests.
Defaults to live mode in Roblox (`os.clock()`, `workspace:GetServerTimeNow()`, `task.*`, `RunService`) and manual mode
outside Roblox (`Clock.manual(false)` opts into live mode outside Roblox).

```luau
const Clock = Flux.Clock
Clock.manual(true)
Clock.delay(1, function() print("one second later") end)
Clock.step(1) -- advances 1 second in 1/60s frames
```

[Open Documentation](https://flux.kohl.gg/guide/tips/testing#virtual-time-with-flux-clock)
]]

const IS_ROBLOX, EPOCH, EPSILON, DRAIN_LIMIT, osClock = game ~= nil, 1767225600, 1e-9, 10000, os.clock

--[[
Frame phase passed to `Flux.Clock.connect`: `"PreRender"`, `"RenderStepped"`, `"PostSimulation"`, or `"Heartbeat"`.

[Open Documentation](https://flux.kohl.gg/guide/tips/testing#flux-clock-api)
]]
export type Phase = "PreRender" | "RenderStepped" | "PostSimulation" | "Heartbeat"

--- @ignore
type SlotSelf = { read __fluxSlot: true }

--[[
Single-slot timer handle created by `Flux.Clock.slot()`. Cancels prior pending callbacks on reschedule and on
owning-scope cleanup.

[Open Documentation](https://flux.kohl.gg/guide/tips/testing#flux-clock-api)
]]
export type Slot = {
	--[[
	Cancels any pending callback in this slot and defers `fn(...)` until current work finishes, like `Clock.defer`.

	[Open Documentation](https://flux.kohl.gg/guide/tips/testing#flux-clock-api)
	]]
	read defer: <A...>(self: SlotSelf, fn: (A...) -> ...unknown, A...) -> (),
	--[[
	Cancels any pending callback in this slot and schedules `fn(...)` after `seconds`.

	[Open Documentation](https://flux.kohl.gg/guide/tips/testing#flux-clock-api)
	]]
	read delay: <A...>(self: SlotSelf, seconds: number, fn: (A...) -> ...unknown, A...) -> (),
	--[[
	Cancels any pending callback currently scheduled in this slot.

	[Open Documentation](https://flux.kohl.gg/guide/tips/testing#flux-clock-api)
	]]
	read cancel: (self: SlotSelf) -> (),
	--[[
	Returns `true` while a scheduled callback is still pending in this slot.

	[Open Documentation](https://flux.kohl.gg/guide/tips/testing#flux-clock-api)
	]]
	read active: (self: SlotSelf) -> boolean,
	--[[
	Cancels any pending callback in this slot. Alias for `cancel` so slots satisfy `Cleanable`.

	[Open Documentation](https://flux.kohl.gg/guide/tips/testing#flux-clock-api)
	]]
	read Destroy: (self: SlotSelf) -> (),
	--- @ignore
	read __fluxSlot: true,
}

--- @ignore
type TaskLib = {
	spawn: (...any) -> thread,
	delay: (number?, any, ...any) -> thread,
	wait: (number?) -> number,
	defer: (any, ...any) -> thread,
	cancel: (thread) -> (),
}

--- @ignore
type Subscriber = { fn: (dt: number) -> (), active: boolean, live: boolean, conn: RBXScriptConnection? }

const engineTask: TaskLib? = task :: any
local RunService: any = nil
if IS_ROBLOX then
	const okRs, rs = pcall(game.GetService :: any, game, "RunService")
	if okRs then
		RunService = rs
	end
end
local manual, virtualNow, heapSize, seq, qHead, qTail, stepping, resetGen = not IS_ROBLOX, 0, 0, 0, 1, 0, false, 0
local resetTimeHook: (() -> ())? = nil
local manualHook: ((boolean) -> ())?, frameHook: ((number) -> ())?, getOwnerHook: (() -> any)?, cleanupHook: ((any) -> ())? =
	nil, nil, nil, nil
local report: (...any) -> () = if IS_ROBLOX then warn else print
const heapDue: { number }, heapSeq: { number }, heapItem: { any } = {}, {}, {}
const timerOf: { [thread]: { any } }, deferredOf: { [thread]: number }, q: { any } = {}, {}, {}
const render: { Subscriber }, postSimulation: { Subscriber }, heartbeat: { Subscriber }, frameScratch: { Subscriber } =
	{}, {}, {}, {}

const function toThread(fnOrThread: any): thread
	return if type(fnOrThread) == "thread" then fnOrThread else coroutine.create(fnOrThread)
end
@native
const function pushTimer(due: number, s: number, item: any)
	heapSize += 1
	local i = heapSize
	while i > 1 do
		const p = i // 2
		const pDue = heapDue[p]
		if due > pDue or (due == pDue and s >= heapSeq[p]) then
			break
		end
		heapDue[i], heapSeq[i], heapItem[i], i = pDue, heapSeq[p], heapItem[p], p
	end
	heapDue[i], heapSeq[i], heapItem[i] = due, s, item
end
@native
const function popTimer(): (number, number, any)
	const due, s, item, n = heapDue[1], heapSeq[1], heapItem[1], heapSize
	heapSize = n - 1
	if n == 1 then
		heapItem[1] = nil
		return due, s, item
	end
	const lDue, lSeq, lItem, size = heapDue[n], heapSeq[n], heapItem[n], n - 1
	heapItem[n] = nil
	local i = 1
	while true do
		const l = i * 2
		if l > size then
			break
		end
		const r = l + 1
		const sm = if r <= size
				and (heapDue[r] < heapDue[l] or (heapDue[r] == heapDue[l] and heapSeq[r] < heapSeq[l]))
			then r
			else l
		const sDue, sSeq = heapDue[sm], heapSeq[sm]
		if lDue < sDue or (lDue == sDue and lSeq <= sSeq) then
			break
		end
		heapDue[i], heapSeq[i], heapItem[i], i = sDue, sSeq, heapItem[sm], sm
	end
	heapDue[i], heapSeq[i], heapItem[i] = lDue, lSeq, lItem
	return due, s, item
end
const function resume(thread: thread, ...: any)
	if coroutine.status(thread) ~= "suspended" then
		return
	elseif (IS_ROBLOX or not manual) and engineTask ~= nil and engineTask.spawn ~= nil then
		engineTask.spawn(thread, ...)
		return
	end
	const ok, err = coroutine.resume(thread, ...)
	if not ok then
		report(debug.traceback(thread, `[Flux] Clock: error in a resumed thread: {err}`))
	end
end
const function resumeArgs(th: thread, args: any)
	if args ~= nil then
		resume(th, table.unpack(args, 1, args.n))
	else
		resume(th)
	end
end
const function unschedule(th: thread)
	const item = timerOf[th]
	if item then
		table.clear(item)
		timerOf[th] = nil
	end
	const index = deferredOf[th]
	if index then
		q[index], q[index + 1], deferredOf[th] = nil, nil, nil
	end
end
const function scheduleTimer(seconds: number?, thread: thread, start: number?, args: any)
	unschedule(thread)
	seq += 1
	const item = { thread, start, args }
	timerOf[thread] = item
	pushTimer(virtualNow + (if seconds ~= nil and seconds == seconds and seconds > 0 then seconds else 0), seq, item)
end
const function canWait(): boolean
	if not coroutine.isyieldable() then
		return false
	elseif IS_ROBLOX then
		return true
	end
	local level, bottom = 2, nil
	while true do
		const fn = debug.info(level, "f")
		if fn == nil then
			break
		end
		bottom, level = fn, level + 1
	end
	if bottom == nil or debug.info(bottom, "s") == "[C]" then
		return true
	end
	const params, vararg = debug.info(bottom, "a")
	return not (debug.info(bottom, "l") <= 1 and params == 0 and vararg)
end

--[[
Shared time source for timers, frame callbacks, and deterministic test stepping (`Flux.Clock`).

[Open Documentation](https://flux.kohl.gg/guide/tips/testing#virtual-time-with-flux-clock)
]]
const Clock = {}

--[[
Returns monotonic time in seconds for measuring intervals: `os.clock()` in live mode, or virtual time on a manual clock.

[Open Documentation](https://flux.kohl.gg/guide/tips/testing#flux-clock-api)
]]
@native
function Clock.now(): number
	return if manual then virtualNow else osClock()
end

--[[
Returns Unix time in seconds for timestamps shared across players: `workspace:GetServerTimeNow()` in Roblox,
`os.time()` outside Roblox, or `2026-01-01T00:00:00Z + now()` on a manual clock.

[Open Documentation](https://flux.kohl.gg/guide/tips/testing#flux-clock-api)
]]
function Clock.wall(): number
	return if manual
		then EPOCH + virtualNow
		elseif IS_ROBLOX and workspace ~= nil then workspace:GetServerTimeNow()
		else os.time()
end

--[[
Runs `fn(...)` (or resumes a thread) after `seconds`, like `task.delay`. Returns the scheduled thread for `cancel`.

[Open Documentation](https://flux.kohl.gg/guide/tips/testing#flux-clock-api)
]]
function Clock.delay<A...>(seconds: number?, fn: ((A...) -> ...unknown) | thread, ...: A...): thread
	if not manual then
		if engineTask == nil or engineTask.delay == nil then
			error("Clock.delay requires a task scheduler or Clock.manual(true)", 2)
		end
		return engineTask.delay(seconds, fn, ...)
	end
	const th = toThread(fn)
	scheduleTimer(seconds, th, nil, if select("#", ...) == 0 then nil else (table.pack :: any)(...))
	return th
end

--[[
Yields the running thread for `seconds` (default one frame), like `task.wait`, and returns the elapsed wait time.
On a manual clock, `wait` suspends until `step` passes the deadline and requires a yieldable coroutine.

[Open Documentation](https://flux.kohl.gg/guide/tips/testing#flux-clock-api)
]]
function Clock.wait(seconds: number?): number
	if not manual then
		if engineTask == nil or engineTask.wait == nil then
			error("Clock.wait requires a task scheduler or Clock.manual(true)", 2)
		end
		return engineTask.wait(seconds)
	end
	if not canWait() then
		error("Clock.wait on a manual clock needs a yieldable coroutine; run it in a spawned or deferred thread", 2)
	end
	scheduleTimer(seconds, coroutine.running(), virtualNow, nil)
	return coroutine.yield()
end

--[[
Runs `fn(...)` (or resumes a thread) once current work finishes, like `task.defer`. On a manual clock it waits for
`drain()` (called by every `step` frame). Returns the scheduled thread for `cancel`.

[Open Documentation](https://flux.kohl.gg/guide/tips/testing#flux-clock-api)
]]
function Clock.defer<A...>(fn: ((A...) -> ...unknown) | thread, ...: A...): thread
	if not manual then
		if engineTask ~= nil and engineTask.defer ~= nil then
			return engineTask.defer(fn, ...)
		end
		const th = toThread(fn)
		resume(th, ...)
		return th
	end
	const th = toThread(fn)
	unschedule(th)
	deferredOf[th] = qTail + 1
	q[qTail + 1], q[qTail + 2], qTail = th, if select("#", ...) == 0 then nil else (table.pack :: any)(...), qTail + 2
	return th
end

--[[
Cancels a pending thread from `delay`, `defer`, or `wait`, like `task.cancel`.

[Open Documentation](https://flux.kohl.gg/guide/tips/testing#flux-clock-api)
]]
function Clock.cancel(thread: thread)
	if manual then
		unschedule(thread)
	end
	if (not manual or IS_ROBLOX) and engineTask ~= nil and engineTask.cancel ~= nil then
		if not manual or coroutine.status(thread) == "suspended" then
			engineTask.cancel(thread)
		end
	elseif coroutine.status(thread) == "suspended" then
		coroutine.close(thread)
	end
end

--[[
Calls `fn(dt)` every frame at `phase` (`"PreRender"`, `"RenderStepped"`, `"PostSimulation"`, or `"Heartbeat"`) and
returns a disconnect function. A manual clock invokes subscribers from `step` instead of engine frames.

[Open Documentation](https://flux.kohl.gg/guide/tips/testing#flux-clock-api)
]]
function Clock.connect(phase: Phase, fn: (dt: number) -> ()): () -> ()
	const list = if phase == "Heartbeat"
		then heartbeat
		elseif phase == "PostSimulation" then postSimulation
		elseif phase == "PreRender" or phase == "RenderStepped" then render
		else error(
			`Clock.connect: unknown phase "{phase}" (PreRender, RenderStepped, PostSimulation, or Heartbeat)`,
			2
		)
	const live = not manual
	if live and RunService == nil then
		error("Clock.connect requires Roblox RunService or Clock.manual(true)", 2)
	end
	const entry: Subscriber = { fn = fn, active = true, live = live, conn = nil }
	entry.conn = if live
		then RunService[phase]:Connect(function(dt: number)
			if not manual and entry.active then
				fn(dt)
			end
		end)
		else nil
	list[#list + 1] = entry
	return function()
		if not entry.active then
			return
		end
		entry.active = false
		if entry.conn ~= nil then
			entry.conn:Disconnect()
			entry.conn = nil
		end
		const idx = table.find(list, entry)
		if idx then
			table.remove(list, idx)
		end
	end
end

--[[
Creates a single-slot timer handle over `Clock.defer` and `Clock.delay`. Scheduling a new callback cancels any
previous pending thread, and owning-scope cleanup cancels pending work automatically.

[Open Documentation](https://flux.kohl.gg/guide/tips/testing#flux-clock-api)
]]
function Clock.slot(): Slot
	local current: thread?, gen, firedGen = nil, 0, -1
	const function cancel()
		const p = current
		current, gen = nil, gen + 1
		if p ~= nil and p ~= coroutine.running() and coroutine.status(p) == "suspended" then
			Clock.cancel(p)
		end
	end
	const function runSlot(myGen: number, fn: (...any) -> ...any, ...: any)
		firedGen, current = myGen, if gen == myGen then nil else current
		fn(...)
	end
	const function schedule(isDelay: boolean, seconds: number?, fn: (...any) -> ...any, ...: any)
		if type(fn) ~= "function" then
			error("Clock.slot: callback must be a function (use colon syntax slot:defer / slot:delay)", 3)
		end
		cancel()
		const myGen = gen
		const s = if isDelay
			then Clock.delay(seconds, runSlot, myGen, fn, ...)
			else Clock.defer(runSlot, myGen, fn, ...)
		current = if firedGen ~= myGen and gen == myGen then s else current
	end
	if getOwnerHook ~= nil and getOwnerHook() ~= nil and cleanupHook ~= nil then
		cleanupHook(cancel)
	end
	return table.freeze({
		defer = function<A...>(_self: SlotSelf, fn: (A...) -> ...any, ...: A...)
			schedule(false, nil, fn :: any, ...)
		end,
		delay = function<A...>(_self: SlotSelf, seconds: number, fn: (A...) -> ...any, ...: A...)
			schedule(true, seconds, fn :: any, ...)
		end,
		cancel = function(_self: SlotSelf)
			cancel()
		end,
		Destroy = function(_self: SlotSelf)
			cancel()
		end,
		active = function(_self: SlotSelf): boolean
			const alive = current ~= nil
				and not (manual and timerOf[current] == nil and deferredOf[current] == nil)
				and coroutine.status(current) == "suspended"
			current = if alive then current else nil
			return alive
		end,
	}) :: any
end
--[[
Toggles manual clock mode for deterministic tests (defaults to `false` live mode in Roblox and `true` outside Roblox).
Disabling manual mode clears pending tasks via `Clock.reset()`.

[Open Documentation](https://flux.kohl.gg/guide/tips/testing#virtual-time-with-flux-clock)
]]
function Clock.manual(on: boolean)
	if on == manual then
		return
	elseif on then
		virtualNow, manual = math.max(virtualNow, osClock()), true
		if resetTimeHook then
			resetTimeHook()
		end
	else
		Clock.reset()
		manual = false
	end
	if manualHook ~= nil then
		manualHook(manual)
	end
end

--[[
Returns `true` when the clock is in manual mode (tests only).

[Open Documentation](https://flux.kohl.gg/guide/tips/testing#flux-clock-api)
]]
function Clock.isManual(): boolean
	return manual
end

--[[
Runs deferred work until none remains, including callbacks deferred during execution (tests only).
Errors after 10,000 calls if deferred work never settles.

[Open Documentation](https://flux.kohl.gg/guide/tips/testing#flux-clock-api)
]]
function Clock.drain()
	local count = 0
	while qHead <= qTail do
		const th, args = q[qHead], q[qHead + 1]
		q[qHead], q[qHead + 1], qHead = nil, nil, qHead + 2
		if th == nil then
			continue
		end
		count += 1
		if count > DRAIN_LIMIT then
			table.clear(q)
			table.clear(deferredOf)
			qHead, qTail = 1, 0
			error(`Clock.drain: deferred work did not settle after {DRAIN_LIMIT} calls`, 2)
		end
		deferredOf[th] = nil
		resumeArgs(th, args)
	end
	qHead, qTail = 1, 0
end
const function runSubscribers(list: { Subscriber }, dt: number, gen: number): boolean
	const n = #list
	if n == 0 then
		return true
	end
	table.move(list, 1, n, 1, frameScratch)
	for i = 1, n do
		const sub = frameScratch[i]
		frameScratch[i] = nil :: any
		if sub.active then
			sub.fn(dt)
			if resetGen ~= gen or not manual then
				for j = i + 1, n do
					frameScratch[j] = nil :: any
				end
				return false
			end
		end
	end
	Clock.drain()
	return resetGen == gen and manual
end
const function runFrame(dt: number)
	const gen, last, tol = resetGen, seq, math.max(EPSILON, math.abs(virtualNow) * 1e-12)
	local defBuf: { any }?, defN = nil, 0
	while heapSize > 0 and heapDue[1] <= virtualNow + tol do
		const due, s, item = popTimer()
		const th = item[1]
		if th == nil then
			continue
		elseif s > last then
			const buf = defBuf or {}
			defBuf, buf[defN + 1], buf[defN + 2], buf[defN + 3], defN = buf, due, s, item, defN + 3
			continue
		end
		timerOf[th] = nil
		if item[2] then
			resume(th, virtualNow - item[2])
		else
			resumeArgs(th, item[3])
		end
		if resetGen ~= gen or not manual then
			return
		end
	end
	if defBuf ~= nil then
		for i = 1, defN, 3 do
			if defBuf[i + 2][1] ~= nil then
				pushTimer(defBuf[i], defBuf[i + 1], defBuf[i + 2])
			end
		end
	end
	Clock.drain()
	-- Manual frames always run the Flux frame step between PreRender/RenderStepped and PostSimulation/Heartbeat
	-- (matching live client ordering; live Roblox servers run Flux on Heartbeat after PostSimulation).
	if resetGen ~= gen or not manual or not runSubscribers(render, dt, gen) then
		return
	elseif frameHook then
		frameHook(dt)
		if resetGen ~= gen or not manual then
			return
		end
		Clock.drain()
	end
	if resetGen ~= gen or not manual or not runSubscribers(postSimulation, dt, gen) then
		return
	end
	if resetGen == gen and manual then
		runSubscribers(heartbeat, dt, gen)
	end
end
--[[
Advances a manual clock by `seconds` in frames of at most `frameLength` seconds (default `1 / 60`; tests only).
Calling `step(0)` runs one zero-length frame in client-style order: due timers, deferred work, `PreRender` /
`RenderStepped` subscribers, the Flux frame step (`Motion`, `Graph`, `Sync`) + deferred drain, `PostSimulation`
subscribers, and `Heartbeat` subscribers. On a live Roblox server, Flux's frame step runs on `Heartbeat` (after
`PostSimulation`).

[Open Documentation](https://flux.kohl.gg/guide/tips/testing#virtual-time-with-flux-clock)
]]
function Clock.step(seconds: number, frameLength: number?)
	if not manual then
		error("Clock.step needs a manual clock; call Clock.manual(true) first", 2)
	end
	if stepping then
		error("Clock.step cannot be called re-entrantly", 2)
	end
	const length = if frameLength == nil then 1 / 60 else frameLength
	if not (type(seconds) == "number" and seconds >= 0 and seconds < math.huge) then
		error("Clock.step: seconds must be a finite non-negative number", 2)
	end
	if not (type(length) == "number" and length > 0 and length < math.huge) then
		error("Clock.step: frameLength must be a finite positive number", 2)
	end
	const start, frames = virtualNow, math.max(math.ceil(seconds / length - EPSILON), 1)
	stepping = true
	const ok, err = (pcall :: (...any) -> (boolean, any))(function()
		for i = 1, frames do
			if not manual then
				break
			end
			virtualNow = if i == frames then start + seconds else start + i * length
			runFrame(if i < frames then length else math.max(seconds - (frames - 1) * length, 0))
		end
	end)
	stepping = false
	if not ok then
		table.clear(frameScratch)
		error(err, 0)
	end
end
--[[
Drops every pending timer, `wait`, deferred call, and manual frame subscriber while keeping `now()` unchanged (tests only).

[Open Documentation](https://flux.kohl.gg/guide/tips/testing#flux-clock-api)
]]
function Clock.reset()
	resetGen += 1
	if resetTimeHook then
		resetTimeHook()
	end
	const running = coroutine.running()
	for _, map in { timerOf, deferredOf } do
		for th in map do
			if th ~= running and coroutine.status(th) == "suspended" then
				const _okClose = pcall(coroutine.close, th)
			end
		end
		table.clear(map)
	end
	for i = 1, heapSize do
		heapItem[i] = nil
	end
	heapSize, qHead, qTail = 0, 1, 0
	table.clear(q)
	table.clear(frameScratch)
	for _, list in { render, postSimulation, heartbeat } do
		local w = 1
		for r = 1, #list do
			const e = list[r]
			if e.live and e.active then
				list[w], w = e, w + 1
			else
				e.active = false
			end
		end
		for i = w, #list do
			list[i] = nil :: any
		end
	end
end
return table.freeze({
	Clock = table.freeze(Clock),
	--- @ignore
	_internal = table.freeze({
		setFrame = function(fn: ((dt: number) -> ())?)
			frameHook = fn
		end,
		setManualHook = function(fn: ((isManual: boolean) -> ())?)
			manualHook = fn
		end,
		setResetTimeHook = function(fn: () -> ())
			resetTimeHook = fn
		end,
		setReport = function(fn: (message: string) -> ())
			report = fn
		end,
		setOwnerHooks = function(g: () -> any, c: (obj: any) -> ())
			getOwnerHook, cleanupHook = g, c
		end,
		spawn = function(fnOrThread: any, ...: any): thread
			if (IS_ROBLOX or not manual) and engineTask ~= nil and engineTask.spawn ~= nil then
				return engineTask.spawn(fnOrThread, ...)
			end
			const th = toThread(fnOrThread)
			resume(th, ...)
			return th
		end,
	}),
})
