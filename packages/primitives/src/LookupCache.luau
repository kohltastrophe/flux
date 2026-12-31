--!strict
--!optimize 2
--[[
Shared lookup cache for asynchronous Roblox queries (user names, catalog prices, favorites): deduplicates concurrent
in-flight lookups per slot, caches answers by key, exposes reactive `read`, and notifies mounted watchers when values
change.

```luau
const cache = LookupCache.new<<string, boolean>>()
const found = cache.fetch(key, function() return service.get(id) end) -- yields once; caches non-nil answers
const live = Flux.computed(function() return cache.read(key) end)
```

[Open Documentation](https://flux.kohl.gg/guide/packages/primitives)
]]

const Flux = require("./Flux")

--[[
Keyed lookup cache handle returned by `LookupCache.new`, with optional LRU eviction that preserves watched, kept, and
in-flight keys.

[Open Documentation](https://flux.kohl.gg/api/LookupCache#cache)
]]
export type Cache<K, V> = {
	--[[
	Returns the cached value for `key`, or `nil` if absent, refreshing its LRU recency when bounded.

	[Open Documentation](https://flux.kohl.gg/api/LookupCache#cache)
	]]
	read get: (key: K) -> V?,
	--[[
	Reads the cached value for `key` reactively when called inside a tracked `Flux.computed` or `Flux.effect` (pinning `key`
	against LRU eviction while observed), or behaves like `get(key)` when untracked.

	[Open Documentation](https://flux.kohl.gg/api/LookupCache#cache)
	]]
	read read: (key: K) -> V?,
	--[[
	Stores `value` under `key` (passing `nil` removes it), trims excess entries if bounded, and notifies watchers when the
	stored value changes.

	[Open Documentation](https://flux.kohl.gg/api/LookupCache#cache)
	]]
	read set: (key: K, value: V?) -> (),
	--[[
	Clears all cached entries, drops pending waitlists, and notifies every active watcher.

	[Open Documentation](https://flux.kohl.gg/api/LookupCache#cache)
	]]
	read clear: () -> (),
	--[[
	Shares one `finder` result across concurrent callers for the same key. Doesn't cache the result, so call `set` with
	it (or use `fetch` to check the cache and store non-nil results automatically). Returns `nil` if the lookup fails or
	`clear()` runs before it finishes.

	[Open Documentation](https://flux.kohl.gg/api/LookupCache#cache)
	]]
	read once: (slot: K, finder: () -> V?) -> V?,
	--[[
	Returns the cached value for `key` immediately on hit, or shares one in-flight `finder` call across concurrent callers
	and stores non-nil results in the cache once before waking waiters.

	[Open Documentation](https://flux.kohl.gg/api/LookupCache#cache)
	]]
	read fetch: (key: K, finder: () -> V?) -> V?,
	--[[
	Subscribes `callback` to value changes for `key`, pins `key` against LRU eviction while active, registers automatic
	cleanup with the active Flux scope if present, and returns an idempotent unsubscribe function.

	[Open Documentation](https://flux.kohl.gg/api/LookupCache#cache)
	]]
	read watch: (key: K, callback: () -> ()) -> () -> (),
	--[[
	Pins `key` against LRU eviction while held, registers automatic cleanup with the active Flux scope if present, and
	returns an idempotent release callback.

	[Open Documentation](https://flux.kohl.gg/api/LookupCache#cache)
	]]
	read keep: (key: K) -> () -> (),
	--[[
	Returns the number of cached answers currently stored.

	[Open Documentation](https://flux.kohl.gg/api/LookupCache#cache)
	]]
	read size: () -> number,
}

const HAS_TASK = (task :: any) ~= nil
const warn: (...any) -> () = (warn :: any) or print

const function spawnWorker(fn: () -> ())
	if HAS_TASK then
		task.spawn(fn)
	else
		const ok, err = coroutine.resume(coroutine.create(fn))
		if not ok then
			warn(`[FluxPrimitives] LookupCache: {err}`)
		end
	end
end

const function resumeThread(thread: thread, value: any)
	if coroutine.status(thread) ~= "suspended" then
		return
	end
	if HAS_TASK then
		task.spawn(thread, value)
	else
		const ok, err = coroutine.resume(thread, value)
		if not ok then
			warn(`[FluxPrimitives] LookupCache: {err}`)
		end
	end
end

const LookupCache = {}

--- @ignore
type LruNode<K> = {
	key: K,
	prev: LruNode<K>?,
	next: LruNode<K>?,
	linked: boolean,
}

-- Optional capacity bounds warm answers; watched, kept and in-flight keys survive until released.
const function build<K, V>(capacity: number?, onEvict: ((key: K, value: V) -> ())?): Cache<K, V>
	if capacity ~= nil and not (capacity >= 1 and capacity % 1 == 0) then
		error("[FluxPrimitives] LookupCache: capacity must be a positive integer", 2)
	end
	const answers: { [K]: V } = {}
	const waiting: { [K]: { thread } } = {}
	const fetching: { [K]: boolean } = {}
	const watchers: { [K]: { [() -> ()]: number } } = {}
	const reactiveSignals: { [K]: Flux.State<number> } = {}
	const reactiveObserved: { [K]: boolean } = {}
	const kept: { [K]: number } = {}
	const lruNodes: { [K]: LruNode<K> } = {}
	local head: LruNode<K>? = nil
	local tail: LruNode<K>? = nil
	local count, generation = 0, 0

	const function unlinkNode(node: LruNode<K>)
		if not node.linked then
			return
		end
		node.linked = false
		const prev = node.prev
		const nextNode = node.next
		if prev ~= nil then
			prev.next = nextNode
		else
			head = nextNode
		end
		if nextNode ~= nil then
			nextNode.prev = prev
		else
			tail = prev
		end
		node.prev = nil
		node.next = nil
	end

	const function appendTail(node: LruNode<K>)
		if node.linked then
			if node == tail then
				return
			end
			unlinkNode(node)
		end
		node.linked = true
		node.prev = tail
		node.next = nil
		if tail ~= nil then
			tail.next = node
		else
			head = node
		end
		tail = node
	end

	const function isPinned(key: K): boolean
		return watchers[key] ~= nil or reactiveObserved[key] == true or kept[key] ~= nil or waiting[key] ~= nil
	end

	const function syncNode(key: K, moveToTail: boolean)
		if capacity == nil then
			return
		end
		if answers[key] == nil then
			const existing = lruNodes[key]
			if existing ~= nil then
				unlinkNode(existing)
				lruNodes[key] = nil
			end
			return
		end
		local node: LruNode<K>? = lruNodes[key]
		if node == nil then
			const created: LruNode<K> = { key = key, prev = nil, next = nil, linked = false }
			lruNodes[key] = created
			node = created
		end
		const resolved = node :: LruNode<K>
		if isPinned(key) then
			unlinkNode(resolved)
		elseif moveToTail or not resolved.linked then
			appendTail(resolved)
		end
	end

	const function trim()
		if capacity == nil then
			return
		end
		while count > capacity do
			const oldest = head
			if oldest == nil then
				return
			end
			const evictedKey = oldest.key
			const evictedValue = answers[evictedKey]
			unlinkNode(oldest)
			lruNodes[evictedKey] = nil
			answers[evictedKey] = nil :: any
			count -= 1
			const evictFn = onEvict
			if evictFn ~= nil and evictedValue ~= nil then
				evictFn(evictedKey, evictedValue)
			end
		end
	end

	const function notify(key: K)
		const sig = reactiveSignals[key]
		if sig ~= nil then
			sig:update(function(n: number): number
				return n + 1
			end)
		end
		const set = watchers[key]
		if set then
			for callback in table.clone(set) do
				if set[callback] ~= nil then
					callback()
				end
			end
		end
	end

	const function get(key: K): V?
		const value = answers[key]
		const node = if value ~= nil and capacity ~= nil then lruNodes[key] else nil
		if node ~= nil and node.linked then
			appendTail(node)
		end
		return value
	end

	const function setEntry(key: K, value: V?)
		const prev = answers[key]
		if rawequal(prev, value) then
			if value ~= nil then
				syncNode(key, true)
			end
			return
		end
		if prev == nil and value ~= nil then
			count += 1
		elseif prev ~= nil and value == nil then
			count -= 1
		end
		answers[key] = value :: any
		syncNode(key, value ~= nil)
		trim()
		notify(key)
	end

	const function runShared(slot: K, finder: () -> V?, storeResult: boolean): V?
		if storeResult then
			fetching[slot] = true
		end
		const queue = waiting[slot]
		if queue then
			table.insert(queue, coroutine.running())
			return coroutine.yield()
		end
		const leader = coroutine.running()
		local settled = false
		local result: V? = nil
		const activeQueue: { thread } = { leader }
		const callGen = generation
		const find = Flux.bindContext(finder)
		waiting[slot] = activeQueue
		syncNode(slot, false)
		spawnWorker(function()
			const ok, found = pcall(find)
			const stale = callGen ~= generation
			const value = if ok and not stale then found else nil
			const shouldStore = fetching[slot] == true
			if not stale and waiting[slot] == activeQueue then
				waiting[slot] = nil
				fetching[slot] = nil
				syncNode(slot, false)
			end
			if not stale and shouldStore and value ~= nil then
				setEntry(slot, value)
			elseif not stale then
				trim()
			end
			result = value
			settled = true
			for _, thread in activeQueue do
				resumeThread(thread, value)
			end
		end)
		if settled then
			return result
		end
		return coroutine.yield()
	end

	return table.freeze({
		get = get,
		read = function(key: K): V?
			if Flux.isTracking() then
				local sig = reactiveSignals[key]
				if sig == nil then
					const created = Flux.withOwner(nil, function(): Flux.State<number>
						return Flux.signal(0)
					end)
					created:onObserved(function()
						reactiveObserved[key] = true
						syncNode(key, false)
					end)
					created:onUnobserved(function()
						reactiveObserved[key] = nil
						if reactiveSignals[key] == created then
							reactiveSignals[key] = nil
							created:Destroy()
						end
						syncNode(key, false)
						trim()
					end)
					reactiveSignals[key] = created
					sig = created
				end
				(sig :: Flux.State<number>):get()
			end
			return get(key)
		end,
		set = setEntry,
		clear = function()
			generation += 1
			table.clear(answers)
			table.clear(waiting)
			table.clear(fetching)
			table.clear(lruNodes)
			head, tail = nil, nil
			count = 0
			const keysToNotify: { [K]: true } = {}
			for key in watchers do
				keysToNotify[key] = true
			end
			for key in reactiveSignals do
				keysToNotify[key] = true
			end
			for key in keysToNotify do
				notify(key)
			end
		end,
		once = function(slot: K, finder: () -> V?): V?
			return runShared(slot, finder, false)
		end,
		fetch = function(key: K, finder: () -> V?): V?
			const hit = get(key)
			if hit ~= nil then
				return hit
			end
			return runShared(key, finder, true)
		end,
		watch = function(key: K, callback: () -> ()): () -> ()
			local set = watchers[key]
			if set == nil then
				set = {}
				watchers[key] = set
			end
			set[callback] = (set[callback] or 0) + 1
			syncNode(key, false)
			local active = true
			const function stop()
				if not active then
					return
				end
				active = false
				const current = watchers[key]
				if current ~= nil then
					const remaining = (current[callback] or 1) - 1
					current[callback] = if remaining > 0 then remaining else nil
					if next(current) == nil then
						watchers[key] = nil
					end
				end
				syncNode(key, false)
				trim()
			end
			if Flux.getOwner() ~= nil then
				Flux.cleanup(stop)
			end
			return stop
		end,
		keep = function(key: K): () -> ()
			kept[key] = (kept[key] or 0) + 1
			syncNode(key, false)
			local active = true
			const function release()
				if not active then
					return
				end
				active = false
				const remaining = (kept[key] or 1) - 1
				kept[key] = if remaining > 0 then remaining else nil
				syncNode(key, false)
				trim()
			end
			if Flux.getOwner() ~= nil then
				Flux.cleanup(release)
			end
			return release
		end,
		size = function(): number
			return count
		end,
	})
end

--[[
Creates a new keyed lookup cache. When `capacity` is provided (a positive integer), cached answers beyond `capacity`
are evicted in LRU order while watched, kept, and in-flight keys stay pinned. Optional `onEvict(key, value)` runs
for entries dropped to make room, not for `set(key, nil)` or `clear()`.

[Open Documentation](https://flux.kohl.gg/api/LookupCache#new)
]]
LookupCache.new = build

return table.freeze(LookupCache)
