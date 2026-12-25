--!nonstrict
const env = if game ~= nil
	then require(game:GetService("ReplicatedStorage"):WaitForChild("Flux.lib"):WaitForChild("env")) :: any
	else require("../lib/env") :: any
const Flux, sert = env.Flux, env.sert

const test = sert.test
const expect = sert
const new = Flux
const flush = Flux.flush
const Async = Flux.async
const untrackFn = Flux.untrack

test("async · closing a gate invalidates successes and failures before flush", function()
	for _, reject in { false, true } do
		const gate = Flux.signal(true)
		local pending
		const a = Async(gate, function()
			pending = coroutine.running()
			coroutine.yield()
			if reject then
				error("stale")
			end
			return "stale"
		end)
		flush()
		gate:set(false)
		assert(coroutine.resume(pending))
		flush()
		expect(a.state() == "unresolved" and a.data() == nil and a.error() == nil, "gated result discarded")
		a:Destroy()
		gate:Destroy()
	end
end)

test("async · synchronous self-write disabling source discards stale result", function()
	const gate = Flux.signal(true)
	const a = Async(gate, function()
		gate:set(false)
		return "stale"
	end)
	flush()
	flush()
	expect(a.state() == "unresolved" and a.data() == nil and a.error() == nil, "sync self-write gated result discarded")
	a:Destroy()
	gate:Destroy()
end)

test("async · refetch and suspended fetchers retain the resource context", function()
	const context = Flux.context("root")
	local pending
	const resource = context:provide("resource", function()
		return Async(function()
			return context:get()
		end, function(key)
			pending = coroutine.running()
			coroutine.yield()
			return key .. "/" .. context:get()
		end)
	end)
	flush()
	expect(context:get() == "root", "pending fetcher leaves the caller's context alone")
	assert(coroutine.resume(pending))
	expect(resource.data() == "resource/resource", "both callbacks see the resource context")
	context:provide("caller", function()
		resource:refetch()
		assert(coroutine.resume(pending))
		expect(context:get() == "caller", "refetch restores its caller's context")
	end)
	expect(resource.data() == "resource/resource", "manual refetch keeps the original context")
	resource:Destroy()
end)

test("async · refetch before flush tracks a getter without comparing fresh table identities", function()
	const source = Flux.signal(1)
	local reads, fetches = 0, 0
	const a = Async(function()
		reads += 1
		return { id = source() }
	end, function(input)
		fetches += 1
		return input.id
	end)
	a:refetch()
	flush()
	expect(reads == 1 and fetches == 1 and a.data() == 1, "no redundant source reads or fetches")
	source:set(2)
	flush()
	expect(fetches == 2 and a.data() == 2, "source dependency remains tracked")
	a:Destroy()
	source:Destroy()
end)

test("async · refetch consumes a queued source change with its payload exactly once", function()
	const src = Flux.signal(1)
	local runs = 0
	const a = Async(src, function(input, _, payload)
		runs += 1
		return `{input}:{payload}`
	end)
	flush()
	src:set(2)
	a:refetch("retry")
	flush()
	expect(runs == 2 and a.data() == "2:retry", "manual request replaces automatic refresh")
	a:Destroy()
	src:Destroy()
end)

test("async · source change re-triggers; the fetcher's own reads are untracked", function()
	-- dependencies arrive only through the SOURCE; nothing the (untracked) fetcher
	-- reads becomes a dependency, avoiding the "which reads happened pre-yield?" trap
	const src = new(1)
	const other = new(10)
	local fetchRuns = 0
	local fetchThread
	const a = Async(src, function(v)
		fetchRuns += 1
		fetchThread = coroutine.running()
		coroutine.yield()
		return v + other:get() -- read inside the fetcher: must NOT be a dependency
	end)
	flush()
	expect(fetchRuns == 1 and a.loading:get() == true, "fetch starts on flush")
	coroutine.resume(fetchThread)
	expect(a.loading:get() == false and a.data:get() == 11, "fetch resolves (1 + 10)")
	other:set(20)
	flush()
	expect(fetchRuns == 1, "a read inside the fetcher is not a dependency")
	src:set(2)
	flush()
	expect(fetchRuns == 2, "source change re-triggers the fetch")
	coroutine.resume(fetchThread)
	expect(a.data:get() == 22, "refetch resolves with the new source value (2 + 20)")
	a:Destroy()
end)

test("async · fetcher erroring synchronously sets error; source change recovers", function()
	const gate = new(1)
	local fetchRuns = 0
	const a = Async(gate, function(g)
		fetchRuns += 1
		if g == 1 then
			error("sync fetch failure")
		end
		return g * 10
	end)
	flush()
	expect(fetchRuns == 1 and a.loading:get() == false and a.data:get() == nil, "loading false and data nil on failure")
	expect(string.find(tostring(a.error:get()), "sync fetch failure", 1, true) ~= nil, "the error is captured")
	gate:set(2)
	flush()
	expect(
		fetchRuns == 2 and a.data:get() == 20 and a.error:get() == nil and a.loading:get() == false,
		"source change re-triggers, recovers"
	)
	a:Destroy()
end)

test("async · mutate sets data without fetching and drops in-flight fetch", function()
	const source = new(1)
	local fetchRuns = 0
	local fetchThread
	const a = Async(source, function(v)
		fetchRuns += 1
		fetchThread = coroutine.running()
		coroutine.yield()
		return v * 10
	end)
	flush()
	expect(fetchRuns == 1 and a.state:get() == "pending", "initial fetch in flight")
	a:mutate(999)
	expect(a.data:get() == 999 and a.state:get() == "ready", "mutate writes data immediately and resolves")
	expect(a.loading:get() == false, "mutate clears loading")
	expect(fetchRuns == 1, "mutate does not trigger a fetch")
	coroutine.resume(fetchThread) -- resolve the stale in-flight fetch
	expect(a.data:get() == 999 and a.state:get() == "ready", "stale in-flight fetch is dropped, mutate value kept")
	a:Destroy()
end)

test("async · refetch re-runs with the live source value, a node's or a function's, flushed or not", function()
	const source = new(5)
	local fetchRuns = 0
	const seen = {}
	const a = Async(source, function(v)
		fetchRuns += 1
		seen[fetchRuns] = v
		return v * 2
	end)
	flush()
	expect(fetchRuns == 1 and a.data:get() == 10, "initial fetch")
	a:refetch()
	expect(fetchRuns == 2 and seen[2] == 5, "refetch re-runs with current source value")
	expect(a.data:get() == 10 and a.loading:get() == false, "synchronous refetch resolves")
	source:set(7) -- write source but do NOT flush the effect
	a:refetch()
	expect(seen[fetchRuns] == 7, "refetch reads the live source value, not the flushed one")
	a:Destroy()

	const fromFn = Async(function()
		return source:get() * 2
	end, function(v)
		table.insert(seen, v)
		return v
	end)
	flush()
	source:set(10) -- no flush
	fromFn:refetch()
	expect(seen[#seen] == 20, "a function source is re-evaluated on refetch")
	fromFn:Destroy()
end)

test("async · mutate keeps its value while the source is failing", function()
	const id = Flux.signal(1)
	local fetches = 0
	const user = Async(function()
		if id() == 2 then
			error("source failed")
		end
		return id()
	end, function(value)
		fetches += 1
		return value
	end)
	flush()
	expect(user.data:get() == 1 and fetches == 1, "fetches the first value")
	id:set(2)
	user:mutate(99)
	expect(user.data:get() == 99 and user.state:get() == "ready", "the value is written")
	env.warnings(flush)
	expect(user.data:get() == 99, "the failing source doesn't drop it")
	expect(not pcall(user.refetch, user) or fetches == 1, "a refetch can't use a failing source")
	id:set(3)
	flush()
	expect(user.data:get() == 3 and fetches == 2, "a working source fetches normally again")
	user:Destroy()
end)

test("async · refetch, mutate and an in-flight fetch after Destroy are safe no-ops", function()
	local fetches = 0
	const source = new(1)
	const a = Async(source, function(v)
		fetches += 1
		return v
	end)
	flush()
	expect(fetches == 1, "initial fetch ran once")
	a:Destroy()
	expect((pcall(function()
		a:refetch()
	end)) == true, "refetch after destroy does not error")
	expect((pcall(function()
		a:mutate(5)
	end)) == true, "mutate after destroy does not error")
	flush()
	-- true no-ops, not just non-throwing: the post-Destroy guard returns before
	-- re-running the fetcher, so the count stays put
	expect(fetches == 1, "no fetch ran after Destroy")

	-- destroy() must bump the race guard, else the suspended fetcher resumes, passes
	-- the `currentId == _fetchId` check, and writes to now-nil state nodes (crash)
	local resumeThread
	const parked = Async(function()
		resumeThread = coroutine.running()
		coroutine.yield() -- in-flight: resolves only after Destroy
		return 7
	end, nil)
	flush() -- effect runs, spawns the fetcher, which yields
	parked:Destroy()
	const ok = coroutine.resume(resumeThread)
	expect(ok == true, "an in-flight fetcher resolving after Destroy does not error")
end)

test("async · refetch leaves its caller's tracking alone: an effect, a scope body, untrack(fn)", function()
	const source = new(1)
	const a = Async(source, function(v)
		return v
	end)
	flush()
	local outerRuns = 0
	const e = Flux.effect(function()
		outerRuns += 1
		a:refetch() -- must not capture `source` as a dep of `e`
	end)
	flush()
	expect(outerRuns == 1, "enclosing effect ran once")
	source:set(2)
	flush()
	-- e re-runs ONLY if it captured source; refetch's raw() read must prevent that
	expect(outerRuns == 1, "refetch's untracked read did not subscribe the outer effect")
	e:Destroy()

	local seen
	const root = Flux.scope(function()
		a:refetch()
		seen = Flux.isTracking()
	end)
	expect(seen == false, "refetch() did not switch tracking on in a scope body")
	root:Destroy()

	const dep = new(1)
	local runs = 0
	const inner = Flux.effect(function()
		runs += 1
		untrackFn(function()
			a:refetch()
			dep:get()
		end)
	end)
	flush()
	dep:set(2)
	flush()
	expect(runs == 1, "the read after refetch() inside untrack(fn) did not subscribe")
	inner:Destroy()
	a:Destroy()
end)

test("async · latest in-flight wins; stale resolution discarded", function()
	-- hold two in-flight fetches at once (each parks on yield) and choose the resume
	-- order. Resuming the OLDER one LAST must not clobber the newer: runFetcher's
	-- `currentId == self._fetchId` guard drops the stale write.
	const src = new(1)
	const threads = {} -- threads[inputValue] = parked coroutine
	local fetchRuns = 0
	const a = Async(src, function(v)
		fetchRuns += 1
		threads[v] = coroutine.running()
		coroutine.yield()
		return v * 100
	end)

	flush() -- starts the fetch for v = 1, which parks on yield
	expect(fetchRuns == 1 and threads[1] ~= nil, "first fetch (v=1) is in flight and parked")
	expect(a.loading:get() == true, "loading is true during the pending window")
	expect(a.data:get() == nil, "no data resolved yet")

	src:set(2)
	flush() -- starts the fetch for v = 2 while v = 1 is still parked
	expect(fetchRuns == 2 and threads[2] ~= nil, "second fetch (v=2) is now also in flight")
	expect(a.loading:get() == true, "still loading with the newer fetch pending")

	-- Resume the NEWER fetch first: it wins the race and resolves.
	coroutine.resume(threads[2])
	expect(a.data:get() == 200, "newer fetch (v=2) resolves and wins")
	expect(a.loading:get() == false, "loading clears once the latest fetch resolves")

	-- Now resume the OLDER, stale fetch LAST. Its result (100) must be discarded.
	coroutine.resume(threads[1])
	expect(a.data:get() == 200, "stale older fetch (v=1) does NOT clobber the newer result")
	expect(a.loading:get() == false, "stale resolution does not re-toggle loading")
	expect(a.error:get() == nil, "stale resolution leaves error untouched")
	a:Destroy()
end)

test("async · state and loading: unresolved → pending → ready → refreshing → ready", function()
	-- the resolved flag (not data presence) drives state, so an initialValue reads as
	-- unresolved/pending until the first real fetch completes, then ready/refreshing after
	local fetchThread
	local result = 42
	const a = Async(function()
		fetchThread = coroutine.running()
		coroutine.yield()
		return result
	end, 0)
	expect(a.data:get() == 0, "data starts at the initial value")
	expect(a.state:get() == "unresolved", "unresolved before the first flush, despite an initial value")
	expect(a.loading:get() == false, "not loading before the effect flushes")
	flush()
	expect(a.state:get() == "pending", "pending while the first fetch is in flight (no resolved value yet)")
	expect(a.loading:get() == true and a.data:get() == 0, "loading, data still the initial value")
	coroutine.resume(fetchThread)
	expect(a.state:get() == "ready" and a.data:get() == 42, "ready once the fetch resolves")
	expect(a.loading:get() == false and a.error:get() == nil, "loading cleared, no error")
	a:refetch()
	expect(a.state:get() == "refreshing", "refreshing while a refetch runs over an already-resolved value")
	coroutine.resume(fetchThread)
	expect(a.state:get() == "ready", "back to ready after the refetch resolves")
	result = nil
	a:refetch()
	coroutine.resume(fetchThread)
	expect(a.state:get() == "ready" and a.data:get() == nil, "a nil result is ready too, not unresolved")
	a:Destroy()
end)

test("async · retry after a never-resolved error is pending, not refreshing", function()
	-- the first fetch errors before ever resolving, so a refetch shows pending
	-- (no prior value) rather than refreshing
	local fetchThread, first = nil, true
	const a = Async(function()
		fetchThread = coroutine.running()
		coroutine.yield()
		if first then
			first = false
			error("boom")
		end
		return 7
	end, nil)
	flush()
	expect(a.state:get() == "pending", "first fetch is pending")
	coroutine.resume(fetchThread)
	expect(a.state:get() == "errored", "errored after the failure")
	a:refetch()
	expect(a.state:get() == "pending", "retry is pending since nothing ever resolved")
	coroutine.resume(fetchThread)
	expect(a.state:get() == "ready" and a.data:get() == 7, "ready after the successful retry")
	a:Destroy()
end)

test("async · a falsy source gates the fetch until it turns truthy", function()
	-- nil/false source = "not ready": the fetcher is skipped and state stays unresolved
	const gate = new(nil :: any)
	local runs = 0
	const a = Async(gate, function(g)
		runs += 1
		return g * 100
	end, "init")
	flush()
	expect(runs == 0, "fetcher not called while the source is nil")
	a:refetch()
	expect(runs == 0, "refetch does not bypass the gate")
	expect(a.state:get() == "unresolved" and a.loading:get() == false, "unresolved and not loading while gated")
	gate:set(3)
	flush()
	expect(runs == 1 and a.data:get() == 300, "fetches once the source turns truthy")
	expect(a.state:get() == "ready", "ready after the gated fetch resolves")
	gate:set(false)
	flush()
	expect(runs == 1, "a falsy source again does not refetch")
	expect(a.state:get() == "ready", "the latest value is retained while re-gated")
	a:Destroy()
end)

test("async · fetcher receives the previous value and the refetching payload", function()
	local seen, fetchThread = {}, nil
	const a = Async(function(_input, previous, refetching)
		seen[#seen + 1] = { value = previous, refetching = refetching }
		fetchThread = coroutine.running()
		coroutine.yield()
		return (previous or 0) + 1
	end, 10)
	flush()
	coroutine.resume(fetchThread)
	expect(a.data:get() == 11, "first run sees previous == initial value (10 + 1)")
	expect(seen[1].refetching == false, "a source/initial run reports refetching = false")
	a:refetch("manual")
	coroutine.resume(fetchThread)
	expect(a.data:get() == 12, "refetch sees the previous resolved value (11 + 1)")
	expect(seen[2].refetching == "manual", "the refetch payload is forwarded as the refetching arg")
	a:Destroy()
end)

test("async · fetchers yielding on the scheduler resolve and fail", function()
	-- Fetchers yield a frame (Flux.Clock.wait: virtual headless), not a set time, and both run at once; env.frames
	-- steps frames until the results are in.
	const wait = Flux.Clock.wait
	const res = Flux.async(function()
		wait()
		return 42
	end, 0)
	const failing = Flux.async(function()
		wait()
		error("boom")
	end)
	flush()
	expect(res.loading() == true, "loading once the fetch starts")
	expect(
		env.frames(function()
			return not res.loading() and failing.error() ~= nil
		end),
		"every fetch settles after a real yield"
	)
	expect(res.data() == 42 and res.error() == nil, "resolves")
	expect(string.find(tostring(failing.error()), "boom", 1, true) ~= nil, "an error across a yield is captured")
	expect(failing.loading() == false and failing.data() == nil, "loading cleared, no data")
	res:Destroy()
	failing:Destroy()
end)

test("gate · gating the source off drops an in-flight fetch", function()
	const gate = new(1)
	local fetchThread
	const a = Async(gate, function(v)
		fetchThread = coroutine.running()
		coroutine.yield() -- park the fetch in flight
		return v * 100
	end, "init")
	flush() -- spawns the fetch, which parks at the yield
	expect(a.loading() == true, "loading while the fetch is in flight")

	gate:set(false) -- gate off while the fetch is still parked
	flush()
	coroutine.resume(fetchThread) -- the now-stale fetch resolves

	expect(a.data() == "init", "the stale in-flight result is discarded")
	expect(a.state() == "unresolved", "the gated-off node reads as unresolved")
	a:Destroy()
end)

test("gate · gating off after an error clears the error", function()
	const gate = new(1)
	const a = Async(gate, function()
		error("boom")
	end, "x")
	flush() -- the synchronous fetcher throws
	expect(a.state() == "errored", "errored after the fetcher throws")

	gate:set(false)
	flush()
	expect(a.error() == nil, "error cleared when gated off")
	expect(a.state() == "unresolved", "gated-off node reads as unresolved, not errored")
	a:Destroy()
end)

local pendingAsyncState: any = nil
const asyncLifecycleSpec = {
	init = function()
		const state = {
			requestSeq = 0,
			activeSeq = nil :: number?,
			inFlight = {} :: { [number]: { seq: number, input: any, settled: boolean } },
			status = "unresolved" :: string,
			value = "init" :: any,
			error = nil :: string?,
			resolved = false,
			gated = false,
			sourceVal = 1,
			mutatedAtSeq = 0,
			lastMutateValue = nil :: any,
			destroyed = false,
			snapshotAtDestroy = nil :: { status: string, value: any, error: string?, loading: boolean }?,
			staleOverwrote = false,
			inFlightOverwroteMutate = false,
			updatedAfterDestroy = false,
		}
		pendingAsyncState = state
		return state
	end,
	setup = function()
		const state = pendingAsyncState
		pendingAsyncState = nil
		const source = Flux.signal(1 :: any)
		const sut: any = {
			state = state,
			source = source,
			threads = {} :: { [number]: thread },
			node = nil :: any,
			scope = nil :: any,
		}
		sut.scope = Flux.scope(function()
			sut.node = Async(source, function(v)
				state.requestSeq += 1
				const mySeq = state.requestSeq
				state.activeSeq = mySeq
				state.inFlight[mySeq] = {
					seq = mySeq,
					input = v,
					settled = false,
				}
				sut.threads[mySeq] = coroutine.running()
				const ok, payload = coroutine.yield()
				if not ok then
					error(payload, 0)
				end
				return payload
			end, "init")
		end)
		flush()
		state.status = "pending"
		return sut
	end,
	teardown = function(sut)
		if sut.scope ~= nil then
			sut.scope:Destroy()
			sut.scope = nil
		end
		for _, th in sut.threads do
			if coroutine.status(th) == "suspended" then
				coroutine.close(th)
			end
		end
		table.clear(sut.threads)
		env.reset()
		const idleErr = env.idle(Flux)
		if idleErr ~= nil then
			error(idleErr, 0)
		end
	end,
	commands = {
		ChangeSource = {
			gen = function(_state, g)
				return g:int(1, 8)
			end,
			run = function(sut, val)
				const state = sut.state
				const beforeSeq = state.requestSeq
				sut.source:set(val)
				flush()
				return state.requestSeq > beforeSeq
			end,
			next = function(state, val, spawned)
				state.sourceVal = val
				if not state.destroyed then
					state.gated = false
					if spawned then
						state.error = nil
						state.status = if state.resolved then "refreshing" else "pending"
					end
				end
			end,
		},
		ToggleGate = {
			gen = function(_state, g)
				return g:bool()
			end,
			run = function(sut, gatedOff)
				const state = sut.state
				const beforeSeq = state.requestSeq
				if gatedOff then
					sut.source:set(false)
				else
					sut.source:set(state.sourceVal)
				end
				flush()
				return state.requestSeq > beforeSeq
			end,
			next = function(state, gatedOff, spawned)
				if state.destroyed then
					return
				end
				state.gated = gatedOff
				if gatedOff then
					state.activeSeq = nil
					state.error = nil
					state.status = if state.resolved then "ready" else "unresolved"
				elseif spawned then
					state.error = nil
					state.status = if state.resolved then "refreshing" else "pending"
				end
			end,
		},
		Refetch = {
			run = function(sut)
				const state = sut.state
				const beforeSeq = state.requestSeq
				sut.node:refetch("manual")
				return state.requestSeq > beforeSeq
			end,
			next = function(state, _, spawned)
				if not state.destroyed and not state.gated and spawned then
					state.error = nil
					state.status = if state.resolved then "refreshing" else "pending"
				end
			end,
		},
		Mutate = {
			gen = function(_state, g)
				return `mut-{g:int(1, 50)}`
			end,
			run = function(sut, val)
				sut.node:mutate(val)
			end,
			next = function(state, val)
				if state.destroyed then
					return
				end
				state.activeSeq = nil
				state.mutatedAtSeq = state.requestSeq
				state.lastMutateValue = val
				state.resolved = true
				state.value = val
				state.error = nil
				state.status = "ready"
			end,
		},
		ResolveInFlight = {
			gen = function(state, g)
				const pending: { number } = {}
				for seq, entry in state.inFlight do
					if not entry.settled then
						table.insert(pending, seq)
					end
				end
				if #pending == 0 then
					return 0
				end
				table.sort(pending)
				return g:pick(pending)
			end,
			run = function(sut, seq)
				const state = sut.state
				if seq == 0 then
					return
				end
				const entry = state.inFlight[seq]
				entry.settled = true
				const th = sut.threads[seq]
				const payload = `res-{seq}-{entry.input}`
				const isStale = state.destroyed or state.activeSeq ~= seq
				const wasMutatedAfter = state.mutatedAtSeq >= seq and state.activeSeq == nil
				const beforeVal = if not state.destroyed then sut.node.data:peek() else nil
				if th ~= nil and coroutine.status(th) == "suspended" then
					coroutine.resume(th, true, payload)
				end
				if state.destroyed then
					if sut.node._effect ~= nil then
						state.updatedAfterDestroy = true
					end
				elseif isStale then
					if sut.node.data:peek() ~= beforeVal then
						state.staleOverwrote = true
						if wasMutatedAfter then
							state.inFlightOverwroteMutate = true
						end
					end
				end
				return payload
			end,
			next = function(state, seq, payload)
				if seq == 0 or state.destroyed then
					return
				end
				if state.activeSeq == seq then
					state.activeSeq = nil
					state.resolved = true
					state.value = payload
					state.error = nil
					state.status = "ready"
				end
			end,
		},
		RejectInFlight = {
			gen = function(state, g)
				const pending: { number } = {}
				for seq, entry in state.inFlight do
					if not entry.settled then
						table.insert(pending, seq)
					end
				end
				if #pending == 0 then
					return 0
				end
				table.sort(pending)
				return g:pick(pending)
			end,
			run = function(sut, seq)
				const state = sut.state
				if seq == 0 then
					return
				end
				const entry = state.inFlight[seq]
				entry.settled = true
				const th = sut.threads[seq]
				const errMsg = `err-{seq}`
				const isStale = state.destroyed or state.activeSeq ~= seq
				const wasMutatedAfter = state.mutatedAtSeq >= seq and state.activeSeq == nil
				const beforeState = if not state.destroyed then sut.node.state:peek() else nil
				if th ~= nil and coroutine.status(th) == "suspended" then
					coroutine.resume(th, false, errMsg)
				end
				if state.destroyed then
					if sut.node._effect ~= nil then
						state.updatedAfterDestroy = true
					end
				elseif isStale then
					if sut.node.state:peek() ~= beforeState or sut.node.error:peek() == errMsg then
						state.staleOverwrote = true
						if wasMutatedAfter then
							state.inFlightOverwroteMutate = true
						end
					end
				end
				return errMsg
			end,
			next = function(state, seq, errMsg)
				if seq == 0 or state.destroyed then
					return
				end
				if state.activeSeq == seq then
					state.activeSeq = nil
					state.error = errMsg
					state.status = "errored"
				end
			end,
		},
		Destroy = {
			weight = 1,
			run = function(sut)
				const state = sut.state
				if not state.destroyed then
					state.snapshotAtDestroy = {
						status = sut.node.state:peek(),
						value = sut.node.data:peek(),
						error = sut.node.error:peek(),
						loading = sut.node.loading:peek(),
					}
				end
				sut.scope:Destroy()
			end,
			next = function(state)
				state.destroyed = true
				state.activeSeq = nil
			end,
		},
	},
	invariants = {
		staleRequestNeverOverwritesLatest = function(state)
			expect(not state.staleOverwrote, "stale request never overwrites latest")
		end,
		inFlightNeverOverwritesManualMutate = function(state)
			expect(not state.inFlightOverwroteMutate, "in-flight request never overwrites manual mutate")
		end,
		neverUpdatedAfterDestroy = function(state, sut)
			if state.destroyed then
				expect(not state.updatedAfterDestroy and sut.node._effect == nil, "never updated after Destroy")
			end
		end,
		lifecycleMatchesReference = function(state, sut)
			if state.destroyed then
				expect(
					sut.node._effect == nil
						and sut.node.data:peek() == nil
						and sut.node.error:peek() == nil
						and sut.node.loading:peek() == nil
						and sut.node.state:peek() == nil,
					"destroyed Async node cleared its internal effect and returns nil on node reads"
				)
				return
			end
			const expectedLoading = state.activeSeq ~= nil
			expect.eq(sut.node.state:peek(), state.status, "Async.state matches reference status")
			expect.eq(sut.node.loading:peek(), expectedLoading, "Async.loading matches reference activeSeq")
			expect.eq(sut.node.data:peek(), state.value, "Async.data matches reference value")
			expect.eq(sut.node.error:peek(), state.error, "Async.error matches reference error")
		end,
	},
}

sert.model(
	"async · lifecycle state machine holds across source changes, gates, mutate, out-of-order resolution and destroy",
	asyncLifecycleSpec,
	{
		runs = 120,
		length = 30,
	}
)

test("async · overlapping fetches never overwrite a later mutate or resolve after Destroy", function()
	const src = Flux.signal(1)
	const parked: { thread } = {}
	const a = Async(src, function(v)
		table.insert(parked, coroutine.running())
		return coroutine.yield() or v
	end, "init")
	flush()
	src:set(2)
	flush()
	expect(#parked == 2, "two overlapping fetches parked")

	a:mutate("manual")
	coroutine.resume(parked[1], "stale-1")
	coroutine.resume(parked[2], "stale-2")
	expect(a.data() == "manual" and a.loading() == false, "neither overlapping fetch overwrites manual mutate")
	a:Destroy()

	const src2 = Flux.signal(1)
	const parked2: { thread } = {}
	const b = Async(src2, function(v)
		table.insert(parked2, coroutine.running())
		return coroutine.yield() or v
	end, "init")
	flush()
	src2:set(2)
	flush()
	expect(#parked2 == 2, "two overlapping fetches parked before Destroy")
	b:Destroy()
	coroutine.resume(parked2[1], "after-destroy-1")
	coroutine.resume(parked2[2], "after-destroy-2")
	expect(
		b._effect == nil and b.data() == nil and b.error() == nil and b.loading() == nil and b.state() == nil,
		"neither overlapping fetch mutates state after Destroy"
	)
end)

test("async · mutate(nil) clears data and resets loading and error state", function()
	const src = new("key")
	const resource = Async(src, function(v)
		return `val:{v}`
	end, "seed")
	flush()
	expect(resource.data:get() == "val:key" and resource.state:get() == "ready", "initial fetch resolves")

	resource:mutate(nil)
	expect(resource.data:get() == nil, "mutate(nil) writes nil into data")
	expect(resource.loading:get() == false and resource.error:get() == nil, "mutate(nil) clears loading and error")
	expect(resource.state:get() == "ready", "mutate(nil) transitions state to ready")
	resource:Destroy()
	src:Destroy()
end)

test("async · pre-flush refetch and mutate skip duplicate flush run (including NaN inputs)", function()
	const nan = 0 / 0
	const src1 = new(nan)
	local runs1 = 0
	local lastRef: any = nil
	const a1 = Async(src1, function(_v, _prev, refetching)
		runs1 += 1
		lastRef = refetching
		return "done"
	end)
	a1:refetch("init")
	flush()
	env.settle()
	expect(
		runs1 == 1 and lastRef == "init" and a1.data:get() == "done" and a1.state:get() == "ready",
		"pre-flush refetch on NaN input runs once without duplicate effect flush"
	)

	src1:set(42)
	flush()
	env.settle()
	expect(runs1 == 2, "changing source away from NaN triggers subsequent fetch")
	a1:Destroy()
	src1:Destroy()

	const src2 = new(10)
	local runs2 = 0
	const a2 = Async(src2, function(v)
		runs2 += 1
		return v * 2
	end)
	a2:mutate(99)
	flush()
	env.settle()
	expect(
		runs2 == 0 and a2.data:get() == 99 and a2.state:get() == "ready" and not a2.loading:get(),
		"pre-flush mutate suppresses initial fetcher run and settles ready"
	)
	a2:Destroy()
	src2:Destroy()
end)

test("async · re-entrant Destroy inside onDestroy is a safe no-op", function()
	const src = new(1)
	const a = Async(src, function(v)
		return v
	end)
	local destroyCalls = 0
	a.state:onDestroy(function()
		destroyCalls += 1
		a:Destroy()
	end)
	a:Destroy()
	a:Destroy()
	expect(destroyCalls == 1 and a._effect == nil, "re-entrant Destroy clears once without indexing nil")
	src:Destroy()
end)

test("async · post-Destroy node reads return nil and refetch/mutate/in-flight fetches stay no-ops", function()
	const src = new(1)
	const parked: { thread } = {}
	local calls = 0
	const res = Async(src, function(v)
		calls += 1
		if v == 2 then
			table.insert(parked, coroutine.running())
			return coroutine.yield()
		end
		return `ok:{v}`
	end, "init")
	flush()
	expect(
		res.data() == "ok:1" and res.state() == "ready" and res.loading() == false and res.error() == nil,
		"initial fetch resolves"
	)

	src:set(2)
	flush()
	expect(#parked == 1 and res.loading() == true and res.state() == "refreshing", "second fetch parked in flight")

	res:Destroy()

	expect(res.data() == nil, "res.data() returns nil after Destroy")
	expect(res.error() == nil, "res.error() returns nil after Destroy")
	expect(res.loading() == nil, "res.loading() returns nil after Destroy")
	expect(res.state() == nil, "res.state() returns nil after Destroy")
	expect(
		res.data:peek() == nil and res.error:peek() == nil and res.loading:peek() == nil and res.state:peek() == nil,
		"peek() on destroyed Async nodes returns nil"
	)

	res:refetch("after-destroy")
	res:mutate("mutated-after-destroy")
	expect(calls == 2, "post-Destroy refetch does not invoke fetcher")
	expect(
		res.data() == nil and res.error() == nil and res.loading() == nil and res.state() == nil,
		"post-Destroy refetch and mutate remain no-ops"
	)

	const ok = coroutine.resume(parked[1], "late-payload")
	expect(ok == true, "in-flight fetch resumes cleanly after Destroy")
	expect(
		res.data() == nil and res.error() == nil and res.loading() == nil and res.state() == nil,
		"in-flight fetch remains discarded after Destroy"
	)

	src:Destroy()
end)

test("async · 4th isStale callback tracks supersession and Destroy", function()
	const src = new(1)
	const threads: { thread } = {}
	const staleChecks: { () -> boolean } = {}
	const res = Async(src, function(id, _prev, _refetching, isStale)
		threads[#threads + 1] = coroutine.running()
		staleChecks[#staleChecks + 1] = isStale
		expect(not isStale(), "isStale() starts false for active fetch")
		coroutine.yield()
		return `v{id}:{if isStale() then "stale" else "fresh"}`
	end)
	flush()
	expect(#threads == 1 and not staleChecks[1](), "fetch #1 is active")

	src:set(2)
	flush()
	expect(#threads == 2 and staleChecks[1]() == true, "fetch #1 becomes stale when superseded by fetch #2")
	expect(staleChecks[2]() == false, "fetch #2 is fresh")

	coroutine.resume(threads[1])
	coroutine.resume(threads[2])
	expect(res.data() == "v2:fresh", "fresh fetch #2 resolves cleanly")

	src:set(3)
	flush()
	expect(#threads == 3 and staleChecks[3]() == false, "fetch #3 is active")
	res:Destroy()
	expect(staleChecks[3]() == true, "Destroy marks in-flight fetch #3 stale")
	coroutine.resume(threads[3])
	src:Destroy()
end)

test("async · yielding fetcher over written signal resolves while unrelated live computed is dirty", function()
	const src = new(0)
	src:set(1)
	const unrelated = new(10)
	const liveComp = Flux.computed(function()
		return unrelated() * 2
	end)
	const liveEff = Flux.effect(function()
		liveComp()
	end)
	flush()

	local fetchThread: thread? = nil
	const res = Async(src, function(v)
		fetchThread = coroutine.running()
		coroutine.yield()
		return v * 10
	end)
	flush()
	expect(res.loading() == true and fetchThread ~= nil, "fetch started and yielded")

	-- Dirty unrelated live computed so Graph heapMin ~= INF before fetcher resumes.
	unrelated:set(20)
	coroutine.resume(fetchThread :: thread)
	expect(res.loading() == false and res.state() == "ready" and res.data() == 10, "async resolves without crashing")

	flush()
	res:Destroy()
	liveEff:Destroy()
	liveComp:Destroy()
	unrelated:Destroy()
	src:Destroy()
end)

test("async · throwing or re-entrant __tostring on error object settles safely", function()
	-- 1. Throwing __tostring falls back to "<error>" without crashing
	const badErr = setmetatable({}, {
		__tostring = function()
			error("tostring-kaboom")
		end,
	})
	const a1 = Async(function()
		error(badErr)
	end)
	flush()
	expect.eq(a1.state(), "errored", "throwing __tostring still transitions to errored")
	expect.eq(a1.loading(), false, "loading clears on fallback error")
	expect.eq(a1.error(), "<error>", "fallback error string is used")
	a1:Destroy()

	-- 2. Re-entrant mutate() inside __tostring is not overwritten by stale errored status
	local a2: any = nil
	const reentrantErr = setmetatable({}, {
		__tostring = function()
			a2:mutate("from-tostring")
			return "ignored-err"
		end,
	})
	a2 = Async(function()
		error(reentrantErr)
	end)
	flush()
	expect.eq(a2.state(), "ready", "re-entrant mutate inside __tostring wins over errored status")
	expect.eq(a2.data(), "from-tostring", "mutated data is preserved")
	expect.eq(a2.error(), nil, "error remains cleared after re-entrant mutate")
	expect.eq(a2.loading(), false, "loading remains false")
	a2:Destroy()
end)

test("async · explicit nil source stays gated off on initial flush and manual refetch", function()
	local gatedCalls = 0
	const gated = Async(nil, function()
		gatedCalls += 1
		return "should-not-run"
	end)
	flush()
	expect.eq(gatedCalls, 0, "Flux.async(nil, fetcher) does not fetch on initial flush")
	expect.eq(gated.state(), "unresolved", "explicit nil source stays unresolved")
	expect.eq(gated.loading(), false, "explicit nil source is not loading")

	gated:refetch()
	flush()
	expect.eq(gatedCalls, 0, "Flux.async(nil, fetcher) refetch() stays gated off")
	expect.eq(gated.state(), "unresolved", "state remains unresolved after refetch")
	gated:Destroy()

	-- 1-arg source-free Flux.async(fetcher) still runs normally on flush and refetch
	local freeCalls = 0
	const free = Async(function()
		freeCalls += 1
		return freeCalls
	end)
	flush()
	expect.eq(freeCalls, 1, "1-arg Flux.async(fetcher) fetches on initial flush")
	expect.eq(free.data(), 1, "1-arg fetcher resolves data")

	free:refetch()
	flush()
	expect.eq(freeCalls, 2, "1-arg Flux.async(fetcher) refetch() runs again")
	expect.eq(free.data(), 2, "1-arg fetcher updates data on refetch")
	free:Destroy()
end)

test("async · isStale detects pre-flush source changes and eager fetcher validation", function()
	-- 1. Signal source write before next flush makes in-flight isStale() immediately true
	const src = new(1)
	local staleFn: (() -> boolean)? = nil
	local th: thread? = nil
	const res = Async(src, function(id, _prev, _refetching, isStale)
		th = coroutine.running()
		staleFn = isStale
		coroutine.yield()
		return `v{id}`
	end)
	flush()
	expect(staleFn ~= nil and not (staleFn :: () -> boolean)(), "isStale() is false before source write")

	-- Write source WITHOUT flushing yet
	const first = th :: thread
	src:set(2)
	expect((staleFn :: () -> boolean)(), "isStale() immediately returns true after signal write before flush")
	coroutine.resume(first)
	flush()
	expect(res.data() == nil, "stale fetch #1 result was dropped")
	-- Finish fetch #2 cleanly
	if th ~= nil and coroutine.status(th) == "suspended" then
		coroutine.resume(th)
	end
	expect.eq(res.data(), "v2", "fetch #2 resolves after flush")
	res:Destroy()
	src:Destroy()

	-- 2. Computed source write before next flush makes in-flight isStale() immediately true
	const base = new(1)
	local compEvalCount = 0
	const derived = Flux.computed(function()
		compEvalCount += 1
		return base() * 10
	end)
	local compStale: (() -> boolean)? = nil
	local compTh: thread? = nil
	const resComp = Async(derived, function(v, _prev, _refetching, isStale)
		compTh = coroutine.running()
		compStale = isStale
		coroutine.yield()
		return v
	end)
	flush()
	expect(compStale ~= nil and not (compStale :: () -> boolean)(), "computed source isStale() starts false")
	const evalsBefore, firstComp = compEvalCount, compTh :: thread
	base:set(2)
	expect(
		(compStale :: () -> boolean)(),
		"isStale() returns true immediately when computed source changed before flush"
	)
	flush()
	expect.eq(compEvalCount, evalsBefore + 1, "the source runs once for the check and the flush")
	coroutine.resume(firstComp)
	resComp:Destroy()
	derived:Destroy()
	base:Destroy()

	-- 3. Eager fetcher validation rejects non-function fetchers at call time
	expect.throws(function()
		Async(123 :: any)
	end, "expects a fetcher function", "1-arg Async rejects non-function fetcher eagerly")
	const s = new(1)
	expect.throws(function()
		Async(s, "not-a-fn" :: any)
	end, "expects a fetcher function", "2-arg Async rejects non-function fetcher eagerly")
	s:Destroy()
end)

test("async · a source write that changes nothing keeps the running fetch", function()
	const count = new(0)
	const region = Flux.computed(function()
		return count() // 10
	end)
	local pending: any = nil
	local runs = 0
	const a = Async(function()
		return { region = region() }
	end, function(query: any)
		runs += 1
		pending = coroutine.running()
		coroutine.yield()
		return `region {query.region}`
	end)
	flush()
	count:set(1)
	coroutine.resume(pending)
	flush()
	expect.eq(`{a.state()} {a.loading()} {a.data()} {runs}`, "ready false region 0 1")
	a:Destroy()
end)

test("async · isStale stays false when a write leaves the source as it was", function()
	const count = new(0)
	const region = Flux.computed(function()
		return count() // 10
	end)
	const threads: { thread } = {}
	const a = Async(region, function(value, _previous, _refetching, isStale): any
		table.insert(threads, coroutine.running())
		coroutine.yield()
		return if isStale() then nil else `region {value}`
	end)
	flush()
	count:set(1)
	coroutine.resume(threads[1])
	flush()
	expect.eq(`{a.state()} {a.data()} {#threads}`, "ready region 0 1", "the result is kept")
	a:refetch()
	count:set(10)
	coroutine.resume(threads[2])
	flush()
	expect.eq(`{a.state()} {a.data()} {#threads}`, "refreshing region 0 3", "a real change starts one newer fetch")
	coroutine.resume(threads[3])
	expect.eq(`{a.state()} {a.data()}`, "ready region 1")
	a:Destroy()
end)

test("async · a source that fails partway leaves the running fetch alone", function()
	const id = new(0)
	for _, asks in { false, true } do
		id:set(0)
		local pending: any = nil
		const a = Async(function()
			if id() == 1 then
				error("no id", 0)
			end
			return id()
		end, function(value, _previous, _refetching, isStale): any
			pending = coroutine.running()
			coroutine.yield()
			return if asks and isStale() then nil else `user {value}`
		end)
		flush()
		id:set(1)
		local ok, err
		const warnings = env.warnings(function()
			ok, err = coroutine.resume(pending)
			flush()
		end)
		expect(ok, err)
		expect.eq(`{a.state()} {a.data()}`, "ready user 0", "the result is kept")
		expect(
			#warnings == 1 and string.find(warnings[1], "no id", 1, true) ~= nil,
			"the source's error is reported once"
		)
		id:set(2)
		flush()
		coroutine.resume(pending)
		expect.eq(`{a.state()} {a.data()}`, "ready user 2", "it follows the source again")
		a:Destroy()
	end
end)
