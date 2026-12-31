--!nonstrict
local Helpers
if game ~= nil then
	Helpers =
		require(game:GetService("ReplicatedStorage"):WaitForChild("FluxPrimitives.unit"):WaitForChild("Helpers")) :: any
else
	Helpers = require("./Helpers")
end

const Flux = Helpers.Flux
const LookupCache = Helpers.FluxPrimitives.LookupCache

const test = Helpers.test
const ctest = Helpers.ctest
const expect = Helpers.expect

test("lookup cache · LRU eviction, watch/keep pinning, clear and error non-caching", function()
	const cache = LookupCache.new(2)
	local watchedA = 0
	const stopWatch = cache.watch("a", function()
		watchedA += 1
	end)

	cache.set("a", 10)
	cache.set("b", 20)
	expect.eq(cache.size(), 2)
	expect.eq(watchedA, 1)

	expect.eq(cache.get("a"), 10)
	cache.set("c", 30)
	expect.eq(cache.size(), 2)
	expect.eq(cache.get("b"), nil, "evicts oldest untouched entry")
	expect.eq(cache.get("a"), 10)
	expect.eq(cache.get("c"), 30)

	const releaseD = cache.keep("d")
	cache.set("d", 40)
	expect.eq(cache.get("c"), nil, "unpinned entry evicted before watched/kept entries")
	expect.eq(cache.get("a"), 10, "watched entry pinned against eviction")
	expect.eq(cache.get("d"), 40, "kept entry pinned against eviction")

	const releaseE = cache.keep("e")
	cache.set("e", 50)
	expect.eq(cache.size(), 3, "pinned entries allow temporary overflow until released")
	releaseE()
	expect.eq(cache.get("e"), nil, "releasing third entry when over capacity trims unpinned entry")
	expect.eq(cache.size(), 2)
	stopWatch()
	expect.eq(cache.get("a"), 10, "at capacity, unwatching alone keeps entry cached until next overflow")
	releaseD()
	releaseD()
	expect.eq(cache.size(), 2)

	local clears = 0
	const stopA = cache.watch("a", function()
		clears += 1
	end)
	cache.set("a", nil)
	expect.eq(clears, 1)
	expect.eq(cache.size(), 1)
	cache.clear()
	expect.eq(cache.size(), 0)
	expect.eq(clears, 2, "clear notifies active watchers")
	stopA()

	local calls = 0
	local parked: thread? = nil
	const results = {}
	const function runWaiter(id: number)
		const co = coroutine.create(function()
			results[id] = cache.once("slot1", function()
				calls += 1
				parked = coroutine.running()
				return coroutine.yield()
			end)
		end)
		const ok, err = coroutine.resume(co)
		if not ok then
			error(err)
		end
	end
	runWaiter(1)
	runWaiter(2)
	expect.eq(calls, 1, "concurrent callers share one in-flight lookup")
	const worker = parked :: thread
	const ok, err = coroutine.resume(worker, "answer")
	if not ok then
		error(err)
	end
	expect.eq(results, { "answer", "answer" }, "both waiters receive the single lookup result")

	local attempts = 0
	const failOut = cache.once("errSlot", function()
		attempts += 1
		error("network down", 0)
	end)
	expect.eq(failOut, nil, "erroring finder yields nil")
	const retryOut = cache.once("errSlot", function()
		attempts += 1
		return "recovered"
	end)
	expect.eq(retryOut, "recovered", "error is not cached and slot retries cleanly")
	expect.eq(attempts, 2)

	const unbounded = LookupCache.new()
	local warmWatched = 0
	const stopWarm = unbounded.watch("warm", function()
		warmWatched += 1
	end)
	unbounded.set("warm", 7)
	unbounded.set("warm", 7)
	expect.eq(warmWatched, 1, "equal set deduplicates redundant watcher notifications")
	unbounded.set("warm", 8)
	expect.eq(warmWatched, 2, "distinct set notifies active watchers")
	unbounded.set("x", 1)
	unbounded.set("y", 2)
	unbounded.set("z", 3)
	expect.eq(unbounded.size(), 4)
	stopWarm()
end)

test("lookup cache · a finder keeps the caller's context", function()
	const Region = Flux.context("none")
	const cache = LookupCache.new()
	const found = Region:provide("eu", function()
		return cache.once("slot", function()
			return Region:get()
		end)
	end)
	expect.eq(found, "eu")
end)

ctest("lookup cache · canceling a waiting thread in flight does not deadlock remaining or future callers", function()
	const cache = LookupCache.new(4)
	const gate = Instance.new("BindableEvent")
	local calls = 0
	local firstDone, secondDone = false, false
	local secondValue: any = nil

	const firstThread = task.spawn(function()
		cache.once("shared", function()
			calls += 1
			gate.Event:Wait()
			return "ok"
		end)
		firstDone = true
	end)
	task.spawn(function()
		secondValue = cache.once("shared", function()
			calls += 1
			return "unexpected"
		end)
		secondDone = true
	end)

	task.cancel(firstThread)
	gate:Fire()
	expect(
		Helpers.advanceUntil(function(): boolean
			return secondDone
		end, 1),
		"second waiter resumes even after first caller is cancelled"
	)
	expect.eq(firstDone, false)
	expect.eq(secondValue, "ok")
	expect.eq(calls, 1)

	const thirdValue = cache.once("shared", function()
		calls += 1
		return "fresh"
	end)
	expect.eq(thirdValue, "fresh", "slot is cleared for future calls after cancellation")
	expect.eq(calls, 2)
	gate:Destroy()
end)

test("lookup cache · false answers count as hits and update eviction order", function()
	const cache = LookupCache.new(2)
	cache.set("false", false)
	cache.set("other", true)
	expect.eq(cache.get("false"), false)
	cache.set("new", true)
	expect.eq(cache.get("other"), nil)
	expect.eq(cache.get("false"), false)
	cache.set("false", nil)
	expect.eq(cache.size(), 1)
end)

test("lookup cache · LRU ordering, watch refcounting, trim before notify, and generation discard", function()
	const cache = LookupCache.new(2)
	local observedSizeOnNotify = -1
	local evictedDuringNotify = nil
	local seenCalls = 0
	const function sharedCb()
		seenCalls += 1
	end

	const stop1 = cache.watch("c", function()
		observedSizeOnNotify = cache.size()
		evictedDuringNotify = cache.get("b")
	end)
	cache.set("a", 1)
	cache.set("b", 2)
	-- Access "a" so "b" becomes LRU, then set "c" -> "b" is trimmed before "c" watcher fires.
	expect.eq(cache.get("a"), 1)
	cache.set("c", 3)
	expect.eq(observedSizeOnNotify, 2, "trim runs before notify")
	expect.eq(evictedDuringNotify, nil, "LRU entry evicted before watcher runs")
	expect.eq(cache.get("a"), 1, "recently touched entry retained")
	stop1()

	-- Re-insert "b" and touch middle/tail nodes to exercise all LRU unlink paths.
	cache.set("b", 2)
	cache.set("d", 4)
	expect.eq(cache.size(), 2)
	expect.eq(cache.get("d"), 4)
	cache.set("d", nil)
	expect.eq(cache.size(), 1)

	-- Duplicate watch disposers refcount and remain idempotent.
	const w1 = cache.watch("k", sharedCb)
	const w2 = cache.watch("k", sharedCb)
	w1()
	w1()
	cache.set("k", 9)
	expect.eq(seenCalls, 1, "second watch stays active after idempotent double-stop of first")
	w2()
	cache.set("k", 10)
	expect.eq(seenCalls, 1, "last watch stops cleanly")

	-- Generation bump on clear() discards stale in-flight once() results.
	local parked: thread? = nil
	local staleResult: any = "sentinel"
	const co = coroutine.create(function()
		staleResult = cache.once("slotGen", function()
			parked = coroutine.running()
			return coroutine.yield()
		end)
	end)
	const ok, err = coroutine.resume(co)
	if not ok then
		error(err)
	end
	cache.clear()
	const ok2, err2 = coroutine.resume(parked :: thread, "staleAnswer")
	if not ok2 then
		error(err2)
	end
	expect.eq(staleResult, nil, "cleared generation discards stale in-flight result")
	expect.eq(cache.get("slotGen"), nil)
end)

test("lookup cache · watch auto-registers Flux.cleanup inside active scope while remaining idempotent", function()
	const cache = LookupCache.new(4)
	local hits = 0
	local manualStop: (() -> ())? = nil
	const scope = Flux.scope(function()
		manualStop = cache.watch("auto", function()
			hits += 1
		end)
	end)
	cache.set("auto", 1)
	expect.eq(hits, 1)

	scope:Destroy()
	cache.set("auto", 2)
	expect.eq(hits, 1, "scope teardown automatically disconnects cache.watch")

	-- Manual stop after scope teardown is a safe idempotent no-op.
	if manualStop ~= nil then
		manualStop()
	end
	cache.set("auto", 3)
	expect.eq(hits, 1)
end)

test(
	"lookup cache · keep auto-cleans with active Flux scope and invalid capacity uses [FluxPrimitives] prefix",
	function()
		const cache = LookupCache.new(1)
		local manualRelease: (() -> ())? = nil
		const scope = Flux.scope(function()
			manualRelease = cache.keep("pinned")
			cache.set("pinned", 1)
			cache.set("other", 2)
			expect.eq(cache.get("pinned"), 1, "kept entry stays pinned while scope is live")
		end)

		scope:Destroy()
		-- Releasing on scope disposal trims overflow beyond capacity = 1.
		expect.eq(cache.size(), 1, "scope disposal releases cache.keep lease and trims overflow")
		cache.set("next", 3)
		expect.eq(cache.get("pinned"), nil, "unpinned entry is evicted after scope disposal")
		expect.eq(cache.get("next"), 3)

		-- Calling returned release after scope disposal is an idempotent no-op.
		if manualRelease ~= nil then
			manualRelease()
		end
		expect.eq(cache.get("next"), 3)

		const okCap, errCap = pcall(LookupCache.new, 0)
		expect.eq(okCap, false)
		expect(
			string.find(tostring(errCap), "[FluxPrimitives] LookupCache: capacity must be a positive integer", 1, true)
				~= nil,
			tostring(errCap)
		)
	end
)

test("lookup cache · fetch deduplicates misses and stores answers, and read subscribes Flux owners", function()
	const cache = LookupCache.new(2)
	local fetchCalls = 0
	local parked: thread? = nil
	const seen: { any } = {}

	const function spawnFetch(slot: number)
		const co = coroutine.create(function()
			seen[slot] = cache.fetch("user:1", function()
				fetchCalls += 1
				parked = coroutine.running()
				return coroutine.yield()
			end)
		end)
		assert(coroutine.resume(co))
	end
	spawnFetch(1)
	spawnFetch(2)
	expect.eq(fetchCalls, 1, "concurrent fetch callers share one finder")
	assert(coroutine.resume(parked :: thread, "Ada"))
	expect.eq(seen, { "Ada", "Ada" })
	expect.eq(cache.get("user:1"), "Ada", "fetch caches resolved value")

	-- Subsequent fetch hits cache immediately without running finder.
	const cached = cache.fetch("user:1", function()
		fetchCalls += 1
		return "Other"
	end)
	expect.eq(cached, "Ada")
	expect.eq(fetchCalls, 1)

	-- Failed fetch returns nil without caching.
	const failed = cache.fetch("user:err", function()
		error("offline", 0)
	end)
	expect.eq(failed, nil)
	expect.eq(cache.get("user:err"), nil)

	-- Reactive cache.read tracks key changes inside Flux.computed/Flux.effect and pins while observed.
	expect.eq(cache.read("user:1"), "Ada", "untracked cache.read behaves like cache.get")
	local runs = 0
	local latest: any = nil
	const scope = Flux.scope(function()
		const derived = Flux.computed(function()
			runs += 1
			return cache.read("user:1")
		end)
		Flux.effect(function()
			latest = derived:get()
		end)
	end)
	Flux.flush()
	expect.eq(latest, "Ada")
	expect.eq(runs, 1)

	-- Pinning while observed prevents LRU eviction under capacity = 2.
	cache.set("other:1", "B")
	cache.set("other:2", "C")
	expect.eq(cache.get("user:1"), "Ada", "observed cache.read key stays pinned against LRU eviction")

	-- Equal set does not re-trigger reactive reader.
	cache.set("user:1", "Ada")
	Flux.flush()
	expect.eq(runs, 1, "equal set deduplicates reactive cache.read invalidation")

	-- Distinct set updates reactive reader.
	cache.set("user:1", "Grace")
	Flux.flush()
	expect.eq(latest, "Grace")
	expect.eq(runs, 2)

	-- clear() notifies reactive reader.
	cache.clear()
	Flux.flush()
	expect.eq(latest, nil)

	scope:Destroy()
end)
