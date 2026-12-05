--!nonstrict
local Helpers
if game ~= nil then
	Helpers =
		require(game:GetService("ReplicatedStorage"):WaitForChild("FluxPrimitives.unit"):WaitForChild("Helpers")) :: any
else
	Helpers = require("./Helpers")
end

const Flux = Helpers.Flux
const Testing = Helpers.Testing
const UserLookup = Helpers.FluxPrimitives.UserLookup
const UserLookupSeam = Testing.seam("UserLookup")

const test = Helpers.test
const ctest = Helpers.ctest
const expect = Helpers.expect

const function runAsync(fn: () -> ()): thread
	const co = coroutine.create(fn)
	const ok, err = coroutine.resume(co)
	if not ok then
		error(err, 0)
	end
	return co
end

test("user lookup · invalid IDs, headless nil safety, and negative Studio test IDs", function()
	for _, badId in { 0, -0, 0 / 0, math.huge, -math.huge, 1.5, -2.25, "42" :: any, nil :: any } do
		expect.eq(UserLookup.byId(badId), nil, `rejects invalid id {tostring(badId)}`)
		expect.eq(UserLookup.peek(badId), nil)
		UserLookup.remember(badId, { userId = 1, name = "Nope", displayName = "Nope", verified = false })
		UserLookup.invalidate(badId)
	end

	expect.eq(UserLookup.byId(1), nil, "headless without backend returns nil")
	expect.eq(UserLookup.byId(-1), nil, "absent negative test ID returns nil")
	expect.eq(UserLookup.byQuery("Builderman"), nil, "headless username query without backend returns nil")
	expect.eq(UserLookup.byQuery(""), nil)
	expect.eq(UserLookup.byQuery("   \t\n  "), nil)
	expect.eq(UserLookup.byQuery(nil :: any), nil)
	expect.eq(UserLookup.byQuery("0"), nil)
end)

test("user lookup · live player fast paths, UserService bulk lookup, and GetNameFromUserIdAsync fallback", function()
	local bulkCalls = 0
	local nameCalls = 0
	local idCalls = 0

	const liveNegative = {
		userId = -1,
		name = "Player1",
		displayName = "Tester One",
		verified = true,
	}
	const livePositive = {
		userId = 10,
		name = "LiveHero",
		displayName = "Hero",
		verified = false,
	}

	UserLookupSeam.setBackend({
		getPlayerByUserId = function(userId: number)
			if userId == -1 then
				return liveNegative
			elseif userId == 10 then
				return livePositive
			end
			return nil
		end,
		getPlayers = function()
			return { liveNegative, livePositive }
		end,
		getUserInfosByUserIdsAsync = function(userIds: { number })
			bulkCalls += 1
			const id = userIds[1]
			if id == 101 then
				return {
					{ Id = 999, Username = "Other", DisplayName = "Other", HasVerifiedBadge = false },
					{ Id = 101, Username = "Alice", DisplayName = "Ally", HasVerifiedBadge = true },
				}
			elseif id == 102 then
				-- Missing DisplayName falls back to Username; omitted Id falls back to infos[1].
				return {
					{ Username = "Bob", DisplayName = "" } :: any,
				}
			elseif id == 103 then
				error("UserService unavailable", 0)
			elseif id == 104 then
				return {}
			end
			return {}
		end,
		getNameFromUserIdAsync = function(userId: number)
			nameCalls += 1
			if userId == 103 then
				return "Charlie"
			elseif userId == 104 then
				error("Account not found", 0)
			end
			return "Unknown"
		end,
		getUserIdFromNameAsync = function(name: string)
			idCalls += 1
			if name == "Alice" then
				return 101
			elseif name == "Charlie" then
				return 103
			end
			error("No such user", 0)
		end,
	})

	-- Live fast paths (including negative Studio test ID and case-insensitive live username).
	expect.eq(UserLookup.byId(-1), liveNegative)
	expect.eq(UserLookup.byQuery("-1"), liveNegative)
	expect.eq(UserLookup.byQuery("  livehero "), livePositive)
	expect.eq(bulkCalls, 0)
	expect.eq(idCalls, 0)
	expect.eq(UserLookup.peek(-1), liveNegative, "peek resolves live Players synchronously")

	-- Bulk UserService match + verified + DisplayName + warmed cache for peek and byQuery.
	const alice = UserLookup.byId(101)
	expect.eq(alice, { userId = 101, name = "Alice", displayName = "Ally", verified = true })
	expect.eq(bulkCalls, 1)
	expect.eq(nameCalls, 0)
	expect.eq(UserLookup.peek(101), alice)
	expect.eq(UserLookup.byId(101), alice)
	expect.eq(UserLookup.byQuery("ALICE"), alice)
	expect.eq(bulkCalls, 1, "cache hits do not re-query UserService")
	expect.eq(idCalls, 0, "nameCache warmed by byId avoids GetUserIdFromNameAsync")

	-- Empty DisplayName falls back to Username and infos[1] fallback works when Id is omitted.
	const bob = UserLookup.byId(102)
	expect.eq(bob, { userId = 102, name = "Bob", displayName = "Bob", verified = false })
	expect.eq(bulkCalls, 2)

	-- Fallback to GetNameFromUserIdAsync when UserService errors.
	const charlie = UserLookup.byId(103)
	expect.eq(charlie, { userId = 103, name = "Charlie", displayName = "Charlie", verified = false })
	expect.eq(bulkCalls, 3)
	expect.eq(nameCalls, 1)

	-- Transient error when both UserService and GetNameFromUserIdAsync fail does not cache nil.
	expect.eq(UserLookup.byId(104), nil)
	expect.eq(UserLookup.peek(104), nil)
	expect.eq(bulkCalls, 4)
	expect.eq(nameCalls, 2)
end)

test("user lookup · concurrent once deduplication, clear in flight, and transient error retry", function()
	local bulkCalls = 0
	local idCalls = 0
	local parkedInfo: thread? = nil
	local parkedName: thread? = nil
	local shouldFail = true

	UserLookupSeam.setBackend({
		getUserInfosByUserIdsAsync = function(userIds: { number })
			bulkCalls += 1
			if userIds[1] == 200 then
				parkedInfo = coroutine.running()
				return coroutine.yield()
			elseif userIds[1] == 201 then
				if shouldFail then
					error("transient 503", 0)
				end
				return { { Id = 201, Username = "Recovered", DisplayName = "Rec", HasVerifiedBadge = false } }
			elseif userIds[1] == 202 then
				parkedInfo = coroutine.running()
				return coroutine.yield()
			end
			return {}
		end,
		getUserIdFromNameAsync = function(name: string)
			idCalls += 1
			if name == "AsyncUser" then
				parkedName = coroutine.running()
				return coroutine.yield()
			elseif name == "PartialFail" then
				return 201
			end
			error("missing", 0)
		end,
	})

	-- Two concurrent byId(200) share one UserService request.
	local r1: any, r2: any = nil, nil
	runAsync(function()
		r1 = UserLookup.byId(200)
	end)
	runAsync(function()
		r2 = UserLookup.byId(200)
	end)
	expect.eq(bulkCalls, 1, "concurrent byId shares one in-flight lookup")
	const ok1, err1 = coroutine.resume(parkedInfo :: thread, {
		{ Id = 200, Username = "SharedUser", DisplayName = "Shared", HasVerifiedBadge = true },
	})
	if not ok1 then
		error(err1)
	end
	expect.eq(r1, { userId = 200, name = "SharedUser", displayName = "Shared", verified = true })
	expect.eq(r2, r1)

	-- Two concurrent byQuery("AsyncUser") share one GetUserIdFromNameAsync and resolve cleanly.
	local q1: any, q2: any = nil, nil
	runAsync(function()
		q1 = UserLookup.byQuery("AsyncUser")
	end)
	runAsync(function()
		q2 = UserLookup.byQuery("  asyncuser ")
	end)
	expect.eq(idCalls, 1, "concurrent byQuery shares one name lookup")
	const ok2, err2 = coroutine.resume(parkedName :: thread, 200)
	if not ok2 then
		error(err2)
	end
	expect.eq(q1, r1)
	expect.eq(q2, r1)
	expect.eq(bulkCalls, 1, "cached byId hit after shared name lookup")

	-- Partial failure: name lookup succeeds (201), but byId(201) fails -> evicts nameCache so next call retries cleanly.
	expect.eq(UserLookup.byQuery("PartialFail"), nil)
	expect.eq(idCalls, 2)
	expect.eq(bulkCalls, 2)
	shouldFail = false
	const recovered = UserLookup.byQuery("PartialFail")
	expect.eq(recovered, { userId = 201, name = "Recovered", displayName = "Rec", verified = false })
	expect.eq(idCalls, 3, "nameCache entry was evicted on partial failure")
	expect.eq(bulkCalls, 3)

	-- clear() during in-flight lookup discards stale result.
	parkedInfo = nil
	local staleOut: any = "sentinel"
	runAsync(function()
		staleOut = UserLookup.byId(202)
	end)
	UserLookup.clear()
	const ok3, err3 = coroutine.resume(parkedInfo :: thread, {
		{ Id = 202, Username = "Stale", DisplayName = "Stale", HasVerifiedBadge = false },
	})
	if not ok3 then
		error(err3)
	end
	expect.eq(staleOut, nil)
	expect.eq(UserLookup.peek(202), nil)
end)

test("user lookup · TTL expiry, remember, watch, invalidate, clear, configure, and Testing.reset", function()
	local bulkCalls = 0
	local idCalls = 0
	local version = 1

	UserLookupSeam.setBackend({
		getUserInfosByUserIdsAsync = function(userIds: { number })
			bulkCalls += 1
			const id = userIds[1]
			return {
				{
					Id = id,
					Username = `User{id}`,
					DisplayName = `User{id}_v{version}`,
					HasVerifiedBadge = version % 2 == 0,
				},
			}
		end,
		getUserIdFromNameAsync = function(name: string)
			idCalls += 1
			const num = tonumber(string.match(name, "^User(%d+)$"))
			if num ~= nil then
				return num
			end
			error("unknown", 0)
		end,
	})

	UserLookup.configure({ ttl = 10, capacity = 2 })
	expect.eq(UserLookup.byId(1).displayName, "User1_v1")
	expect.eq(bulkCalls, 1)

	-- Still valid just before TTL expires.
	Flux.Clock.step(9)
	expect.eq(UserLookup.peek(1).displayName, "User1_v1")
	expect.eq(UserLookup.byId(1).displayName, "User1_v1")
	expect.eq(bulkCalls, 1)

	-- Expires once Clock.now() reaches expiresAt.
	local watchEvents = 0
	const unwatch1 = UserLookup.watch(1, function()
		watchEvents += 1
	end)
	Flux.Clock.step(1)
	expect.eq(UserLookup.peek(1), nil, "peek evicts expired entry")
	expect.eq(watchEvents, 1, "expiry eviction notifies watcher")

	version = 2
	expect.eq(UserLookup.byId(1).displayName, "User1_v2")
	expect.eq(bulkCalls, 2)
	expect.eq(watchEvents, 2, "refill notifies watcher")

	-- remember, name replacement, invalidate(id), invalidate(nil), and watch unsubscribe.
	UserLookup.remember(2, { userId = 2, name = "OldTwo", displayName = "Old", verified = false })
	expect.eq(UserLookup.byQuery("oldtwo").userId, 2)
	UserLookup.remember(2, { userId = 2, name = "NewTwo", displayName = "New", verified = true })
	expect.eq(UserLookup.byQuery("oldtwo"), nil, "renaming evicts old lowercase name mapping")
	expect.eq(UserLookup.byQuery("newtwo").displayName, "New")

	UserLookup.remember(2, nil)
	expect.eq(UserLookup.peek(2), nil)
	expect.eq(UserLookup.byQuery("newtwo"), nil)

	-- Capacity = 2 evicts unpinned LRU entry while keeping watched id=1 pinned.
	UserLookup.remember(2, { userId = 2, name = "Two", displayName = "Two", verified = false })
	UserLookup.remember(3, { userId = 3, name = "Three", displayName = "Three", verified = false })
	UserLookup.remember(4, { userId = 4, name = "Four", displayName = "Four", verified = false })
	expect.eq(UserLookup.peek(1).userId, 1, "watched id=1 stays pinned in bounded cache")
	expect.eq(UserLookup.peek(2), nil, "oldest unpinned entry evicted")
	expect.eq(UserLookup.peek(4).userId, 4)

	-- invalidate(id) clears both idCache and nameCache for that id; invalidate(nil) clears all.
	UserLookup.invalidate(1)
	expect.eq(watchEvents, 3)
	expect.eq(UserLookup.peek(1), nil)
	expect.eq(UserLookup.byQuery("  4  ").userId, 4, "numeric string query still works")
	UserLookup.invalidate(nil)
	expect.eq(watchEvents, 4, "invalidate(nil) clears all and notifies active watchers")
	expect.eq(UserLookup.peek(3), nil)
	expect.eq(UserLookup.peek(4), nil)
	unwatch1()
	UserLookup.remember(1, { userId = 1, name = "User1", displayName = "AfterUnwatch", verified = false })
	expect.eq(watchEvents, 4, "unsubscribed watcher is not called")

	-- TTL = 0 expires immediately on next peek/byId.
	UserLookup.configure({ ttl = 0 })
	const fresh = UserLookup.byId(5)
	expect.eq(fresh.userId, 5)
	expect.eq(UserLookup.peek(5), nil)

	-- Invalid config validation errors.
	expect.throws(function()
		UserLookup.configure({ ttl = -1 })
	end)
	expect.throws(function()
		UserLookup.configure({ ttl = 0 / 0 })
	end)
	expect.throws(function()
		UserLookup.configure({ ttl = math.huge })
	end)
	expect.throws(function()
		UserLookup.configure({ ttl = "5" :: any })
	end)
	expect.throws(function()
		UserLookup.configure({ capacity = 0 })
	end)
	expect.throws(function()
		UserLookup.configure({ capacity = 1.5 })
	end)
	expect.throws(function()
		UserLookup.configure({ capacity = math.huge })
	end)
	expect.throws(function()
		UserLookup.configure({ capacity = 0 / 0 })
	end)

	-- Testing.reset restores default TTL/capacity, clears caches, and drops backendOverride.
	Testing.reset()
	expect.eq(UserLookup.peek(5), nil)
	expect.eq(UserLookup.byId(1), nil, "backendOverride reset to nil")
	UserLookup.remember(10, { userId = 10, name = "Ten", displayName = "Ten", verified = false })
	UserLookup.remember(11, { userId = 11, name = "Eleven", displayName = "Eleven", verified = false })
	UserLookup.remember(12, { userId = 12, name = "Twelve", displayName = "Twelve", verified = false })
	expect.eq(UserLookup.peek(10).userId, 10, "default capacity 512 restored after Testing.reset")
end)

ctest("user lookup · live Players fast path or nil without crash in Studio", function()
	UserLookup.clear()
	expect.eq(UserLookup.byId(-1), nil)
	expect.eq(UserLookup.byQuery("  "), nil)
end)

test("user lookup · LRU eviction clears lowerNameById and configure preserves active watchers", function()
	UserLookup.configure({ ttl = 60, capacity = 2 })
	UserLookup.remember(1, { userId = 1, name = "Alpha", displayName = "Alpha", verified = false })
	UserLookup.remember(2, { userId = 2, name = "Beta", displayName = "Beta", verified = false })
	expect.eq(UserLookupSeam.lowerNameCount(), 2)

	-- Inserting a 3rd entry evicts id=1 from idCache, lowerNameById, and nameCache.
	UserLookup.remember(3, { userId = 3, name = "Gamma", displayName = "Gamma", verified = false })
	expect.eq(UserLookup.peek(1), nil, "oldest entry evicted from idCache")
	expect.eq(UserLookupSeam.lowerNameCount(), 2, "lowerNameById evicted alongside idCache LRU")
	expect.eq(UserLookup.byQuery("alpha"), nil, "evicted username is no longer indexed")

	-- Active watch subscriptions survive configure() capacity changes and stay unsubscribable.
	local calls = 0
	const unwatch = UserLookup.watch(42, function()
		calls += 1
	end)
	UserLookup.remember(42, { userId = 42, name = "FortyTwo", displayName = "42", verified = true })
	expect.eq(calls, 1, "watch fires before configure")

	UserLookup.configure({ capacity = 4 })
	const afterReconfig = calls
	UserLookup.remember(42, { userId = 42, name = "FortyTwoB", displayName = "42B", verified = false })
	expect.eq(calls, afterReconfig + 1, "watch continues firing after configure() rebuilds caches")

	unwatch()
	UserLookup.remember(42, { userId = 42, name = "FortyTwoC", displayName = "42C", verified = false })
	expect.eq(calls, afterReconfig + 1, "unwatch disconnects subscription on the rebuilt cache")
end)

test("user lookup · watch auto-cleans on Flux scope disposal and unpins LRU entries", function()
	UserLookup.configure({ ttl = 60, capacity = 2 })
	local calls = 0
	local stopInside: () -> () = function() end
	const scope = Flux.scope(function()
		stopInside = UserLookup.watch(1, function()
			calls += 1
		end)
	end)

	UserLookup.remember(1, { userId = 1, name = "One", displayName = "One", verified = false })
	expect.eq(calls, 1, "watch fires while owning scope is alive")

	-- While watched, entry 1 is pinned in the LRU cache even as new entries fill capacity.
	UserLookup.remember(2, { userId = 2, name = "Two", displayName = "Two", verified = false })
	UserLookup.remember(3, { userId = 3, name = "Three", displayName = "Three", verified = false })
	expect(UserLookup.peek(1) ~= nil, "watched entry stays pinned while scope is active")

	-- Disposing the scope automatically stops the watcher and unpins entry 1.
	scope:Destroy()
	stopInside() -- idempotent after scope disposal
	UserLookup.remember(1, { userId = 1, name = "OneB", displayName = "OneB", verified = false })
	expect.eq(calls, 1, "watch stops firing after owning scope disposes")

	-- With capacity 2, inserting two newer entries now evicts the unpinned entry 1.
	UserLookup.remember(4, { userId = 4, name = "Four", displayName = "Four", verified = false })
	UserLookup.remember(5, { userId = 5, name = "Five", displayName = "Five", verified = false })
	expect.eq(UserLookup.peek(1), nil, "entry 1 is no longer pinned after scope disposal and evicts normally")

	-- Manual stop before scope disposal is also idempotent.
	local manualCalls = 0
	const scope2 = Flux.scope(function()
		const stopManual = UserLookup.watch(9, function()
			manualCalls += 1
		end)
		UserLookup.remember(9, { userId = 9, name = "Nine", displayName = "Nine", verified = false })
		stopManual()
	end)
	UserLookup.remember(9, { userId = 9, name = "NineB", displayName = "NineB", verified = false })
	expect.eq(manualCalls, 1, "manual stop unsubscribes before scope disposal")
	scope2:Destroy()
	expect.eq(manualCalls, 1, "disposing scope after manual stop is a clean no-op")
end)

test("user lookup · byIds resolves live, cached, and batched offline IDs in one UserService call", function()
	Testing.seam("UserLookup").reset()
	local bulkCalls = 0
	local nameCalls = 0
	const liveOne = { userId = 1, name = "LiveOne", displayName = "Live One", verified = true }
	Testing.seam("UserLookup").setBackend({
		getPlayerByUserId = function(id)
			return if id == 1 then liveOne else nil
		end,
		getPlayers = function()
			return { liveOne }
		end,
		getUserInfosByUserIdsAsync = function(ids)
			bulkCalls += 1
			const out = {}
			for _, id in ids do
				if id == 201 or id == 202 then
					table.insert(out, {
						Id = id,
						Username = `User{id}`,
						DisplayName = `Display{id}`,
						HasVerifiedBadge = id == 201,
					})
				end
			end
			return out
		end,
		getNameFromUserIdAsync = function(id)
			nameCalls += 1
			return if id == 203 then "Fallback203" else nil
		end,
	})

	const batch = UserLookup.byIds({ 1, 201, 202, 203, 201, 0 })
	expect.eq(bulkCalls, 1, "all offline IDs fetched in a single batched UserService request")
	expect.eq(nameCalls, 1, "only missing ID falls back to GetNameFromUserIdAsync")
	expect.eq(batch[1].name, "LiveOne")
	expect.eq(batch[201].verified, true)
	expect.eq(batch[202].displayName, "Display202")
	expect.eq(batch[203].name, "Fallback203")
	expect.eq(UserLookup.peek(201).name, "User201", "byIds populates cache for peek")

	const cached = UserLookup.byIds({ 201, 202 })
	expect.eq(bulkCalls, 1, "second byIds hits cache with zero extra requests")
	expect.eq(cached[202].name, "User202")
	Testing.seam("UserLookup").reset()
end)
