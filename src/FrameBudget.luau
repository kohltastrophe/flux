--!strict
--[[
Time-sliced coroutine scheduler that spreads work across frames so long sorts or filters never stall a frame.

```luau
local job = FrameBudget.run(function(checkpoint) return filter(rows, checkpoint) end, { onDone = show })
```

[Open Documentation](https://flux.kohl.gg/guide/packages/primitives)
]]

const Flux = require("./Flux")
const Testing = require("./Testing")

const warn: (string) -> () = (warn :: any) or print

--[[
Yield checkpoint callback passed to `FrameBudget.run` workers to surrender the frame once the slice budget elapses.

[Open Documentation](https://flux.kohl.gg/api/FrameBudget#checkpoint)
]]
export type Checkpoint = () -> ()

--[[
Configuration options accepted by `FrameBudget.run`.

[Open Documentation](https://flux.kohl.gg/api/FrameBudget#options)
]]
export type Options = {
	-- Seconds of work per frame (default: `1 / 180`).
	budget: number?,
	onDone: ((result: any) -> ())?,
	-- Called with the error message when the work fails; errors are warned otherwise.
	onError: ((message: string) -> ())?,
}

--[[
Running budget job handle returned by `FrameBudget.run`.

[Open Documentation](https://flux.kohl.gg/api/FrameBudget#job)
]]
export type Job = {
	--[[
	Returns `true` once the job has finished, failed, or been canceled.

	[Open Documentation](https://flux.kohl.gg/api/FrameBudget#job)
	]]
	read done: () -> boolean,
	--[[
	Cancels the job and closes its suspended coroutine without invoking `onDone`.

	[Open Documentation](https://flux.kohl.gg/api/FrameBudget#job)
	]]
	read cancel: () -> (),
	--[[
	Cancels the job (`Cleanable` alias for `cancel`).

	[Open Documentation](https://flux.kohl.gg/api/FrameBudget#job)
	]]
	read Destroy: (self: unknown) -> (),
}

const DEFAULT_BUDGET = 1 / 180
-- `checkpoint` reads the clock once every this many calls.
const STRIDE = 32
-- Unique sentinel passed to `coroutine.yield` so engine/task yields are never mistaken for budget yields.
const YIELD_TOKEN = table.freeze({})

const IS_ROBLOX = game ~= nil

--- @ignore
type Entry = { thread: thread, budget: number, finish: (ok: boolean, result: any) -> (), cancelled: boolean }

-- Jobs waiting for the next frame, in the order they yielded.
const waiting: { Entry } = {}
-- Disconnects `pump` from the frame while jobs wait.
local disconnect: (() -> ())? = nil
-- Optional test clock seam so headless specs can advance budget slices deterministically.
local testClock: (() -> number)? = nil
-- Where the active frame slice expires, and the thread currently driven by `step`.
local sliceDeadline = 0
local calls = 0
local activeThread: thread? = nil

const FrameBudget = {}

const function clockNow(): number
	return if testClock ~= nil then testClock() else os.clock()
end

const function normalizeBudget(budget: number?): number
	if budget ~= nil and math.isfinite(budget) and budget > 0 then
		return budget
	end
	return DEFAULT_BUDGET
end

const function checkpoint()
	if not IS_ROBLOX and testClock == nil then
		return
	end
	if activeThread ~= coroutine.running() then
		return
	end
	if testClock == nil then
		calls += 1
		if calls < STRIDE then
			return
		end
		calls = 0
	end
	-- real time: CPU budget, the work's own cost within a frame.
	if clockNow() >= sliceDeadline and coroutine.isyieldable() then
		coroutine.yield(YIELD_TOKEN)
	end
end

-- Runs one slice of a job; true when it is no longer waiting on FrameBudget (finished, cancelled, or yielded externally).
const function step(entry: Entry, first: boolean, frameStart: number?): boolean
	if entry.cancelled then
		return true
	end
	-- real time: CPU budget.
	const prevDeadline, prevCalls, prevThread = sliceDeadline, calls, activeThread
	sliceDeadline = (frameStart or clockNow()) + entry.budget
	calls = 0
	activeThread = entry.thread
	const ok, result = coroutine.resume(entry.thread, if first then checkpoint else nil)
	sliceDeadline, calls, activeThread = prevDeadline, prevCalls, prevThread
	if entry.cancelled then
		if coroutine.status(entry.thread) == "suspended" then
			coroutine.close(entry.thread)
		end
		return true
	end
	if not ok then
		entry.finish(false, result)
		return true
	end
	if coroutine.status(entry.thread) == "dead" then
		entry.finish(true, result)
		return true
	end
	if result ~= YIELD_TOKEN then
		return true
	end
	return false
end

const function runStep(entry: Entry, first: boolean, frameStart: number?): boolean
	const ok, result: any = pcall(step, entry, first, frameStart)
	if not ok then
		if (task :: any) ~= nil and (task :: any).spawn ~= nil then
			task.spawn(error, result, 0)
		else
			warn(`[FluxPrimitives] FrameBudget job failed: {result}`)
		end
		return true
	end
	return result == true
end

const function pump()
	const frameStart = clockNow()
	const batch = table.clone(waiting)
	table.clear(waiting)
	const yielded: { Entry } = {}
	for index, entry in batch do
		if entry.cancelled then
			continue
		end
		if index > 1 and clockNow() >= frameStart + entry.budget then
			-- Append remaining unrun jobs ahead of jobs that already used a slice this frame (round-robin).
			for tail = index, #batch do
				const remaining = batch[tail]
				if not remaining.cancelled then
					table.insert(waiting, remaining)
				end
			end
			break
		end
		if not runStep(entry, false, frameStart) and not entry.cancelled then
			table.insert(yielded, entry)
		end
	end
	for _, entry in yielded do
		if not entry.cancelled then
			table.insert(waiting, entry)
		end
	end
	const stop = disconnect
	if #waiting == 0 and stop then
		disconnect = nil
		stop()
	end
end

--[[
Runs `work(checkpoint)` across frame slices of `options.budget` seconds and delivers its return value to `options.onDone`.

[Open Documentation](https://flux.kohl.gg/api/FrameBudget#run)
]]
function FrameBudget.run(work: (checkpoint: Checkpoint) -> ...unknown, options: Options?): Job
	const opts: Options = options or {}
	local finished = false
	local entry: Entry

	const function finish(ok: boolean, result: any)
		finished = true
		if entry.cancelled then
			return
		end
		if ok then
			if opts.onDone then
				opts.onDone(result)
			end
		else
			const message = tostring(result)
			if opts.onError then
				opts.onError(message)
			else
				warn(`[FluxPrimitives] FrameBudget job failed: {message}`)
			end
		end
	end

	const function cancel(_self: any?)
		if finished then
			return
		end
		entry.cancelled = true
		finished = true
		const index = table.find(waiting, entry)
		if index then
			table.remove(waiting, index)
		end
		if activeThread ~= entry.thread and coroutine.status(entry.thread) == "suspended" then
			coroutine.close(entry.thread)
		end
		const stop = disconnect
		if #waiting == 0 and stop then
			disconnect = nil
			stop()
		end
	end

	entry = {
		thread = coroutine.create(function(cp: Checkpoint): any
			const ok, res = pcall(work, cp)
			if activeThread ~= coroutine.running() then
				if not entry.cancelled then
					finish(ok, res)
				end
				return res
			end
			if not ok then
				error(res, 0)
			end
			return res
		end),
		budget = normalizeBudget(opts.budget),
		finish = finish,
		cancelled = false,
	}
	if not runStep(entry, true, clockNow()) and not entry.cancelled then
		table.insert(waiting, entry)
		if disconnect == nil and (IS_ROBLOX or testClock ~= nil) then
			disconnect = Flux.Clock.connect("Heartbeat", pump)
		end
	end
	if Flux.getOwner() then
		Flux.cleanup(cancel)
	end

	return table.freeze({
		done = function(): boolean
			return finished
		end,
		cancel = cancel,
		Destroy = cancel,
	})
end

-- Drops every waiting job and the frame connection, which `Flux.Clock.reset()` would strand on a manual clock.
Testing.register("FrameBudget", {
	reset = function()
		testClock = nil
		for _, entry in table.clone(waiting) do
			entry.cancelled = true
			if coroutine.status(entry.thread) == "suspended" then
				coroutine.close(entry.thread)
			end
		end
		table.clear(waiting)
		const stop = disconnect
		disconnect = nil
		if stop then
			stop()
		end
	end,
	setClock = function(clock: (() -> number)?)
		testClock = clock
	end,
	waiting = function(): number
		return #waiting
	end,
	connected = function(): boolean
		return disconnect ~= nil
	end,
})

return table.freeze(FrameBudget)
