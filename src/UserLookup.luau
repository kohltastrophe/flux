--!strict
--[[
Shared Roblox user account lookup and TTL/LRU cache (`UserId` <-> `Username`, `DisplayName`, `HasVerifiedBadge`).
Checks live `Players` before falling back to bounded `LookupCache` entries and single-flight `UserService` / `Players`
async lookups.

```luau
const info = UserLookup.byId(1)
const found = UserLookup.byQuery("Builderman")
```

[Open Documentation](https://flux.kohl.gg/guide/packages/primitives)
]]

const Flux = require("./Flux")
const LookupCache = require("./LookupCache")
const Testing = require("./Testing")

--[[
Normalized Roblox user account metadata returned by `UserLookup` queries.

[Open Documentation](https://flux.kohl.gg/api/UserLookup#userinfo)
]]
export type UserInfo = {
	-- Numeric Roblox account ID.
	userId: number,
	-- Canonical Roblox username (`Username`).
	name: string,
	-- Account display name (falls back to `name` when empty).
	displayName: string,
	-- Whether the account holds Roblox's verified badge.
	verified: boolean,
}

--[[
Cache configuration passed to `UserLookup.configure`.

[Open Documentation](https://flux.kohl.gg/api/UserLookup#config)
]]
export type Config = {
	-- Cache entry lifetime in seconds (default `300`).
	ttl: number?,
	-- Maximum cached user entries per map before LRU eviction (default `512`).
	capacity: number?,
}

--[[
Custom lookup backend table accepted by the `"UserLookup"` test seam (`Testing.seam("UserLookup").setBackend`).

[Open Documentation](https://flux.kohl.gg/api/UserLookup#backend)
]]
export type Backend = {
	-- Synchronous live player lookup by user ID.
	getPlayerByUserId: ((userId: number) -> UserInfo?)?,
	-- Synchronous list of currently connected players.
	getPlayers: (() -> { UserInfo })?,
	-- Async batch metadata lookup matching `UserService:GetUserInfosByUserIdsAsync`.
	getUserInfosByUserIdsAsync: ((
		userIds: { number }
	) -> { { Id: number, Username: string, DisplayName: string, HasVerifiedBadge: boolean? } })?,
	-- Async fallback username lookup matching `Players:GetNameFromUserIdAsync`.
	getNameFromUserIdAsync: ((userId: number) -> string)?,
	-- Async user ID lookup by username matching `Players:GetUserIdFromNameAsync`.
	getUserIdFromNameAsync: ((name: string) -> number)?,
}

--- @ignore
type CacheEntry<T> = {
	value: T,
	expiresAt: number,
}

--- @ignore
type WatchSubscription = {
	userId: number,
	callback: () -> (),
	stop: () -> (),
}

const DEFAULT_TTL = 300
const DEFAULT_CAPACITY = 512

local ttl = DEFAULT_TTL
local capacity = DEFAULT_CAPACITY
local cacheEpoch = 0
local backendOverride: Backend? = nil

const lowerNameById: { [number]: string } = {}
const activeWatches: { [WatchSubscription]: true } = {}
local idCache: LookupCache.Cache<number, CacheEntry<UserInfo>>
local nameCache: LookupCache.Cache<string, CacheEntry<number>>

const function evictNameIfOwned(lower: string, userId: number)
	const entry = nameCache.get(lower)
	if entry ~= nil and entry.value == userId then
		nameCache.set(lower, nil)
	end
end

const function onIdEvicted(userId: number)
	const prevLower = lowerNameById[userId]
	lowerNameById[userId] = nil
	if prevLower ~= nil then
		evictNameIfOwned(prevLower, userId)
	end
end

idCache = LookupCache.new<<number, CacheEntry<UserInfo>>>(DEFAULT_CAPACITY, onIdEvicted)
nameCache = LookupCache.new<<string, CacheEntry<number>>>(DEFAULT_CAPACITY)

const UserLookup = {}

const function getService(name: string): any
	if game == nil then
		return nil
	end
	const ok, svc = pcall(game.GetService, game, name)
	return if ok then svc else nil
end

const function isValidId(userId: any): boolean
	return type(userId) == "number" and math.isfinite(userId) and userId ~= 0 and userId % 1 == 0
end

const function infoFromPlayer(player: Player, fallbackId: number?): UserInfo
	const raw: any = player
	const userId = if type(raw.UserId) == "number" then raw.UserId else fallbackId :: number
	const name = raw.Name
	const displayName = raw.DisplayName
	return {
		userId = userId,
		name = name,
		displayName = if type(displayName) == "string" and displayName ~= "" then displayName else name,
		verified = raw.HasVerifiedBadge == true,
	}
end

const function evictId(userId: number)
	const prevLower = lowerNameById[userId]
	lowerNameById[userId] = nil
	if prevLower ~= nil then
		evictNameIfOwned(prevLower, userId)
	end
	idCache.set(userId, nil)
end

const function storeInfo(info: UserInfo)
	const userId = info.userId
	const lower = string.lower(info.name)
	const prevLower = lowerNameById[userId]
	if prevLower ~= nil and prevLower ~= lower then
		evictNameIfOwned(prevLower, userId)
	end
	const expiresAt = Flux.Clock.now() + ttl
	lowerNameById[userId] = lower
	idCache.set(userId, {
		value = info,
		expiresAt = expiresAt,
	})
	if lower ~= "" then
		nameCache.set(lower, {
			value = userId,
			expiresAt = expiresAt,
		})
	end
end

const function readValidIdEntry(userId: number): UserInfo?
	const entry = idCache.get(userId)
	if entry == nil then
		return nil
	end
	if Flux.Clock.now() >= entry.expiresAt then
		evictId(userId)
		return nil
	end
	return entry.value
end

const function livePlayerById(userId: number): UserInfo?
	const override = backendOverride
	if override ~= nil then
		if override.getPlayerByUserId == nil then
			return nil
		end
		const ok, found = pcall(override.getPlayerByUserId, userId)
		return if ok then found else nil
	end
	const players = getService("Players")
	if players == nil then
		return nil
	end
	const ok, player = pcall(players.GetPlayerByUserId, players, userId)
	if ok and player ~= nil then
		return infoFromPlayer(player, userId)
	end
	return nil
end

const function livePlayerByQuery(lower: string): UserInfo?
	const override = backendOverride
	if override ~= nil then
		if override.getPlayers == nil then
			return nil
		end
		const ok, list = pcall(override.getPlayers)
		if ok and type(list) == "table" then
			for _, info in list do
				if type(info) == "table" and type(info.name) == "string" and string.lower(info.name) == lower then
					return info
				end
			end
		end
		return nil
	end
	const players = getService("Players")
	if players == nil then
		return nil
	end
	const ok, list = pcall(players.GetPlayers, players)
	if ok and type(list) == "table" then
		for _, player in list do
			const name = (player :: any).Name
			if type(name) == "string" and string.lower(name) == lower then
				return infoFromPlayer(player)
			end
		end
	end
	return nil
end

const function parseBulkInfos(userId: number, infos: any): UserInfo?
	if type(infos) ~= "table" then
		return nil
	end
	local matched: any = nil
	for _, entry in infos do
		if type(entry) == "table" and entry.Id == userId then
			matched = entry
			break
		end
	end
	if matched == nil then
		const first = infos[1]
		if type(first) == "table" and (first.Id == nil or first.Id == userId) then
			matched = first
		end
	end
	if matched == nil then
		return nil
	end
	const username = matched.Username
	if type(username) ~= "string" or username == "" then
		return nil
	end
	const displayName = matched.DisplayName
	return {
		userId = userId,
		name = username,
		displayName = if type(displayName) == "string" and displayName ~= "" then displayName else username,
		verified = (matched :: any).HasVerifiedBadge == true,
	}
end

const function fetchUserInfo(userId: number): UserInfo?
	const override = backendOverride
	if override ~= nil then
		if override.getUserInfosByUserIdsAsync ~= nil then
			const okInfos, infos = pcall(override.getUserInfosByUserIdsAsync, { userId })
			if okInfos then
				const parsed = parseBulkInfos(userId, infos)
				if parsed ~= nil then
					return parsed
				end
			end
		end
		if override.getNameFromUserIdAsync ~= nil then
			const okName, accountName = pcall(override.getNameFromUserIdAsync, userId)
			if okName and type(accountName) == "string" and accountName ~= "" then
				return {
					userId = userId,
					name = accountName,
					displayName = accountName,
					verified = false,
				}
			end
		end
		return nil
	end

	const userService = getService("UserService")
	if userService ~= nil then
		const okInfos, infos = pcall(userService.GetUserInfosByUserIdsAsync, userService, { userId })
		if okInfos then
			const parsed = parseBulkInfos(userId, infos)
			if parsed ~= nil then
				return parsed
			end
		end
	end
	const players = getService("Players")
	if players ~= nil then
		const okName, accountName = pcall(players.GetNameFromUserIdAsync, players, userId)
		if okName and type(accountName) == "string" and accountName ~= "" then
			return {
				userId = userId,
				name = accountName,
				displayName = accountName,
				verified = false,
			}
		end
	end
	return nil
end

const function fetchUserIdByName(cleanName: string): number?
	const override = backendOverride
	if override ~= nil then
		if override.getUserIdFromNameAsync == nil then
			return nil
		end
		const okId, foundId = pcall(override.getUserIdFromNameAsync, cleanName)
		return if okId and isValidId(foundId) then foundId else nil
	end
	const players = getService("Players")
	if players == nil then
		return nil
	end
	const okId, foundId = pcall(players.GetUserIdFromNameAsync, players, cleanName)
	return if okId and isValidId(foundId) then foundId else nil
end

const function rebuildCaches(nextCapacity: number)
	cacheEpoch += 1
	table.clear(lowerNameById)
	const oldIdCache = idCache
	const oldNameCache = nameCache
	idCache = LookupCache.new<<number, CacheEntry<UserInfo>>>(nextCapacity, onIdEvicted)
	nameCache = LookupCache.new<<string, CacheEntry<number>>>(nextCapacity)
	const snapshot = table.clone(activeWatches)
	for sub in snapshot do
		if activeWatches[sub] then
			sub.stop = idCache.watch(sub.userId, sub.callback)
		end
	end
	oldIdCache.clear()
	oldNameCache.clear()
end

--[[
Resolves user metadata for `userId` from live `Players`, bounded TTL cache, or `UserService`/`Players` async APIs.
Yields only on cache miss for an offline account; concurrent callers for the same ID share one request.

[Open Documentation](https://flux.kohl.gg/api/UserLookup#byid)
]]
function UserLookup.byId(userId: number): UserInfo?
	if not isValidId(userId) then
		return nil
	end
	const live = livePlayerById(userId)
	if live ~= nil then
		return live
	end
	const cached = readValidIdEntry(userId)
	if cached ~= nil then
		return cached
	end
	if userId < 0 and backendOverride == nil then
		return nil
	end
	if backendOverride == nil and game == nil then
		return nil
	end
	const requestEpoch = cacheEpoch
	const found: UserInfo? = idCache.once(userId, function(): UserInfo?
		const info = fetchUserInfo(userId)
		if info ~= nil and requestEpoch == cacheEpoch then
			storeInfo(info)
		end
		return info
	end)
	return found
end

--[[
Resolves user metadata from a trimmed numeric user ID string or case-insensitive username, yielding on cache miss.

[Open Documentation](https://flux.kohl.gg/api/UserLookup#byquery)
]]
function UserLookup.byQuery(query: string): UserInfo?
	if type(query) ~= "string" then
		return nil
	end
	const clean = string.match(query, "^%s*(.-)%s*$") or ""
	if clean == "" then
		return nil
	end
	if string.match(clean, "^%-?%d+$") ~= nil then
		const numericId = tonumber(clean)
		if numericId == nil then
			return nil
		end
		return UserLookup.byId(numericId)
	end
	const lower = string.lower(clean)
	const live = livePlayerByQuery(lower)
	if live ~= nil then
		return live
	end
	const cachedName = nameCache.get(lower)
	if cachedName ~= nil then
		if Flux.Clock.now() >= cachedName.expiresAt then
			nameCache.set(lower, nil)
		else
			const resolved = UserLookup.byId(cachedName.value)
			if resolved == nil then
				evictNameIfOwned(lower, cachedName.value)
			end
			return resolved
		end
	end
	if backendOverride == nil and game == nil then
		return nil
	end
	const requestEpoch = cacheEpoch
	const resolvedId: number? = nameCache.once(lower, function(): number?
		const foundId = fetchUserIdByName(clean)
		if foundId ~= nil and requestEpoch == cacheEpoch then
			nameCache.set(lower, {
				value = foundId,
				expiresAt = Flux.Clock.now() + ttl,
			})
		end
		return foundId
	end)
	if resolvedId == nil then
		return nil
	end
	const info = UserLookup.byId(resolvedId)
	if info == nil then
		evictNameIfOwned(lower, resolvedId)
		return nil
	end
	return info
end

const MAX_BATCH_IDS = 200

const function parseBulkMap(requested: { number }, infos: any): { [number]: UserInfo }
	const found: { [number]: UserInfo } = {}
	if type(infos) ~= "table" then
		return found
	end
	const wanted: { [number]: boolean } = {}
	for _, id in requested do
		wanted[id] = true
	end
	for _, entry in infos do
		if type(entry) ~= "table" then
			continue
		end
		const id = entry.Id
		if type(id) == "number" and wanted[id] then
			const username = entry.Username
			if type(username) == "string" and username ~= "" then
				const displayName = entry.DisplayName
				found[id] = {
					userId = id,
					name = username,
					displayName = if type(displayName) == "string" and displayName ~= "" then displayName else username,
					verified = entry.HasVerifiedBadge == true,
				}
			end
		end
	end
	return found
end

--[[
Resolves user metadata for multiple `userIds` in batches of up to 200 IDs per `UserService:GetUserInfosByUserIdsAsync`
call, checking live `Players` and the bounded TTL cache first. Returns a map from resolved `UserId` to `UserInfo`.

[Open Documentation](https://flux.kohl.gg/api/UserLookup#byids)
]]
function UserLookup.byIds(userIds: { number }): { [number]: UserInfo }
	const results: { [number]: UserInfo } = {}
	const missing: { number } = {}
	const seen: { [number]: boolean } = {}
	for _, userId in userIds do
		if not isValidId(userId) or seen[userId] then
			continue
		end
		seen[userId] = true
		const live = livePlayerById(userId)
		if live ~= nil then
			results[userId] = live
			continue
		end
		const cached = readValidIdEntry(userId)
		if cached ~= nil then
			results[userId] = cached
			continue
		end
		if userId < 0 and backendOverride == nil then
			continue
		end
		if backendOverride ~= nil or game ~= nil then
			table.insert(missing, userId)
		end
	end
	if #missing == 0 then
		return results
	end
	const requestEpoch = cacheEpoch
	const override = backendOverride
	local index = 1
	while index <= #missing do
		const stopAt = math.min(index + MAX_BATCH_IDS - 1, #missing)
		const chunk: { number } = {}
		for i = index, stopAt do
			table.insert(chunk, missing[i])
		end
		index = stopAt + 1
		local bulk: { [number]: UserInfo } = {}
		if override ~= nil then
			if override.getUserInfosByUserIdsAsync ~= nil then
				const okInfos, infos = pcall(override.getUserInfosByUserIdsAsync, chunk)
				if okInfos then
					bulk = parseBulkMap(chunk, infos)
				end
			end
		else
			const userService = getService("UserService")
			if userService ~= nil then
				const okInfos, infos = pcall(userService.GetUserInfosByUserIdsAsync, userService, chunk)
				if okInfos then
					bulk = parseBulkMap(chunk, infos)
				end
			end
		end
		for _, id in chunk do
			local info: UserInfo? = bulk[id]
			if info == nil then
				if override ~= nil and override.getNameFromUserIdAsync ~= nil then
					const okName, accountName = pcall(override.getNameFromUserIdAsync, id)
					if okName and type(accountName) == "string" and accountName ~= "" then
						const name: string = accountName
						info = { userId = id, name = name, displayName = name, verified = false }
					end
				elseif override == nil then
					const players = getService("Players")
					if players ~= nil then
						const okName, accountName = pcall(players.GetNameFromUserIdAsync, players, id)
						if okName and type(accountName) == "string" and accountName ~= "" then
							const name: string = accountName
							info = { userId = id, name = name, displayName = name, verified = false }
						end
					end
				end
			end
			if info ~= nil then
				results[id] = info
				if requestEpoch == cacheEpoch then
					storeInfo(info)
				end
			end
		end
	end
	return results
end

--[[
Reads `UserInfo` synchronously for `userId` from live `Players` or the active TTL cache, returning `nil` when missing
or expired.

[Open Documentation](https://flux.kohl.gg/api/UserLookup#peek)
]]
function UserLookup.peek(userId: number): UserInfo?
	if not isValidId(userId) then
		return nil
	end
	const live = livePlayerById(userId)
	if live ~= nil then
		return live
	end
	return readValidIdEntry(userId)
end

--[[
Stores `info` in the cache with the active TTL (updating its lowercase name index), or evicts `userId` when `info` is `nil`.

[Open Documentation](https://flux.kohl.gg/api/UserLookup#remember)
]]
function UserLookup.remember(userId: number, info: UserInfo?)
	if not isValidId(userId) then
		return
	end
	if info == nil then
		evictId(userId)
		return
	end
	const normalized: UserInfo = if info.userId == userId
		then info
		else {
			userId = userId,
			name = info.name,
			displayName = info.displayName,
			verified = info.verified == true,
		}
	storeInfo(normalized)
end

--[[
Subscribes `callback` to cache changes for `userId` and returns an unsubscribe function (automatically cleaned up with
the caller's scope if present).

[Open Documentation](https://flux.kohl.gg/api/UserLookup#watch)
]]
function UserLookup.watch(userId: number, callback: () -> ()): () -> ()
	const sub: WatchSubscription = {
		userId = userId,
		callback = callback,
		stop = idCache.watch(userId, callback),
	}
	activeWatches[sub] = true
	local active = true
	const function stop()
		if not active then
			return
		end
		active = false
		activeWatches[sub] = nil
		sub.stop()
	end
	if Flux.getOwner() ~= nil then
		Flux.cleanup(stop)
	end
	return stop
end

--[[
Evicts `userId` and its cached username mapping, or clears all cached entries when `userId` is `nil`.

[Open Documentation](https://flux.kohl.gg/api/UserLookup#invalidate)
]]
function UserLookup.invalidate(userId: number?)
	if userId == nil then
		UserLookup.clear()
		return
	end
	if not isValidId(userId) then
		return
	end
	evictId(userId)
end

--[[
Clears all cached user entries and increments the epoch so stale in-flight fetches do not repopulate the cache.

[Open Documentation](https://flux.kohl.gg/api/UserLookup#clear)
]]
function UserLookup.clear()
	cacheEpoch += 1
	table.clear(lowerNameById)
	idCache.clear()
	nameCache.clear()
end

--[[
Updates cache `ttl` (seconds) and `capacity`, rebuilding bounded caches when capacity changes.

[Open Documentation](https://flux.kohl.gg/api/UserLookup#configure)
]]
function UserLookup.configure(config: Config)
	assert(type(config) == "table", "UserLookup.configure: config must be a table")
	const nextTtl = config.ttl
	assert(
		nextTtl == nil or (type(nextTtl) == "number" and math.isfinite(nextTtl) and nextTtl >= 0),
		"UserLookup.configure: ttl must be a finite non-negative number"
	)
	const nextCapacity = config.capacity
	assert(
		nextCapacity == nil
			or (
				type(nextCapacity) == "number"
				and math.isfinite(nextCapacity)
				and nextCapacity >= 1
				and nextCapacity % 1 == 0
			),
		"UserLookup.configure: capacity must be a positive integer"
	)
	if nextTtl ~= nil then
		ttl = nextTtl
	end
	if nextCapacity ~= nil and nextCapacity ~= capacity then
		capacity = nextCapacity
		rebuildCaches(nextCapacity)
	end
end

Testing.register("UserLookup", {
	reset = function()
		backendOverride = nil
		ttl = DEFAULT_TTL
		for sub in table.clone(activeWatches) do
			activeWatches[sub] = nil
			sub.stop()
		end
		if capacity ~= DEFAULT_CAPACITY then
			capacity = DEFAULT_CAPACITY
			rebuildCaches(DEFAULT_CAPACITY)
		else
			UserLookup.clear()
		end
	end,
	setBackend = function(backend: Backend?)
		backendOverride = backend
	end,
	lowerNameCount = function(): number
		local n = 0
		for _ in lowerNameById do
			n += 1
		end
		return n
	end,
})

return table.freeze(UserLookup)
