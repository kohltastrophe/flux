--!strict
--!optimize 2
--[[
Maps an `Instance` to the component handle kept beside it, backing lookups such as `Pressable.of(button)` and
`Swipe.of(frame)`. Reads and writes use plain indexing, and each entry drops when its instance fires `Destroying`.

```luau
local pressables: Handles.Handles<TextButton, Pressable.Pressable> = Handles.new()
pressables[button] = pressable
```

A weak-keyed table cannot hold Roblox instances reliably because the engine caches userdata wrappers weakly and can
collect a live instance's entry before the next lookup. Keys here stay strong until `Destroying` fires, so an instance
abandoned without `:Destroy()` remains retained.

[Open Documentation](https://flux.kohl.gg/guide/packages/primitives)
]]

const Handles = {}
const warn: (string) -> () = (warn :: any) or print

--[[
Strong-keyed `Instance -> V` lookup table created by `Handles.new()` whose entries are removed automatically on
`Destroying`.

[Open Documentation](https://flux.kohl.gg/api/Handles#handles-1)
]]
export type Handles<K, V> = { [K]: V }

--- @ignore
type Entry = { value: any, stop: (() -> ())? }

--- @ignore
type DestroyWatcher = {
	conn: any?,
	singleCb: (() -> ())?,
	singleCount: number,
	callbacks: { [() -> ()]: number }?,
}

const destroyWatchers: { [any]: DestroyWatcher } = {}

const function noop() end

const function fireDestroy(instance: any)
	const watcher = destroyWatchers[instance]
	if watcher == nil then
		return
	end
	destroyWatchers[instance] = nil
	if watcher.conn ~= nil then
		watcher.conn:Disconnect()
		watcher.conn = nil
	end
	const singleCb = watcher.singleCb
	if singleCb ~= nil then
		const count = watcher.singleCount
		watcher.singleCb = nil
		watcher.singleCount = 0
		for _ = 1, count do
			const ok, err = pcall(singleCb)
			if not ok then
				warn(`[FluxPrimitives] Destroying callback failed: {err}`)
			end
		end
		return
	end
	const callbacks = watcher.callbacks
	if callbacks == nil then
		return
	end
	while true do
		const cb = next(callbacks)
		if cb == nil then
			break
		end
		const count = callbacks[cb]
		callbacks[cb] = nil
		for _ = 1, count do
			const ok, err = pcall(cb)
			if not ok then
				warn(`[FluxPrimitives] Destroying callback failed: {err}`)
			end
		end
	end
end

--[[
Shares a single `Destroying` connection per `instance` across callers, returning an idempotent unwatch callback.

[Open Documentation](https://flux.kohl.gg/api/Handles#ondestroying)
]]
function Handles.onDestroying(instance: unknown, callback: () -> ()): () -> ()
	const destroySig = if instance ~= nil then (instance :: any).Destroying else nil
	if destroySig == nil then
		return noop
	end
	const watcher = destroyWatchers[instance]
	if watcher == nil then
		const created: DestroyWatcher = {
			conn = nil,
			singleCb = callback,
			singleCount = 1,
			callbacks = nil,
		}
		destroyWatchers[instance] = created
		const function onDestroy()
			fireDestroy(instance)
		end
		const onceFn = destroySig.Once
		created.conn = if type(onceFn) == "function"
			then (onceFn :: (any, () -> ()) -> any)(destroySig, onDestroy)
			else destroySig:Connect(onDestroy)
	else
		const cbs = watcher.callbacks
		if cbs ~= nil then
			cbs[callback] = (cbs[callback] or 0) + 1
		elseif watcher.singleCb == callback then
			watcher.singleCount += 1
		elseif watcher.singleCb == nil then
			watcher.singleCb = callback
			watcher.singleCount = 1
		else
			const promoted: { [() -> ()]: number } = {
				[watcher.singleCb :: () -> ()] = watcher.singleCount,
				[callback] = 1,
			}
			watcher.singleCb = nil
			watcher.singleCount = 0
			watcher.callbacks = promoted
		end
	end
	local active = true
	return function()
		if not active then
			return
		end
		active = false
		const current = destroyWatchers[instance]
		if current == nil then
			return
		end
		const cbs = current.callbacks
		if cbs == nil then
			if current.singleCb ~= callback then
				return
			end
			if current.singleCount <= 1 then
				current.singleCb = nil
				current.singleCount = 0
				destroyWatchers[instance] = nil
				if current.conn ~= nil then
					current.conn:Disconnect()
					current.conn = nil
				end
			else
				current.singleCount -= 1
			end
			return
		end
		const count = cbs[callback]
		if count == nil then
			return
		end
		if count <= 1 then
			cbs[callback] = nil
			if next(cbs) == nil then
				destroyWatchers[instance] = nil
				if current.conn ~= nil then
					current.conn:Disconnect()
					current.conn = nil
				end
			end
		else
			cbs[callback] = count - 1
		end
	end
end

-- Iterates the live keys; `next(map)` and `table.clear(map)` see only the empty proxy, so `isEmpty` and
-- `clear` below stand in for them.
const function iterate(map: any): () -> (Instance?, any)
	const entries: { [Instance]: Entry } = getmetatable(map).entries
	local key: Instance? = nil
	return function(): (Instance?, any)
		const nextKey, entry = next(entries, key :: any)
		key = nextKey
		if nextKey == nil then
			return nil, nil
		end
		return nextKey, (entry :: Entry).value
	end
end

--[[
Creates a strong-keyed instance map whose entries drop automatically when their key instance fires `Destroying`.
Supports `[]` indexing and `for k, v in map` iteration; use `Handles.isEmpty` and `Handles.clear` instead of `next` or
`table.clear`.

[Open Documentation](https://flux.kohl.gg/api/Handles#new)
]]
function Handles.new<K, V>(): Handles<K, V>
	const entries: { [Instance]: Entry } = {}

	return setmetatable({}, {
		entries = entries,

		__index = function(_, key: Instance): any
			const entry = entries[key]
			return if entry ~= nil then entry.value else nil
		end,

		__newindex = function(_, key: Instance, value: any)
			const entry = entries[key]
			if value == nil then
				if entry ~= nil then
					if entry.stop ~= nil then
						entry.stop()
					end
					entries[key] = nil
				end
				return
			end
			if entry ~= nil then
				entry.value = value
				return
			end
			const created: Entry = {
				value = value,
				stop = nil,
			}
			entries[key] = created
			-- Captures `key`, matching the strong table entry above: both end at `Destroying`.
			created.stop = Handles.onDestroying(key, function()
				if entries[key] == created then
					entries[key] = nil
				end
			end)
		end,

		__iter = iterate,
	}) :: any
end

--[[
Returns `true` when `map` currently holds no live entries (since `next(map)` sees only the empty proxy table).

[Open Documentation](https://flux.kohl.gg/api/Handles#isempty)
]]
function Handles.isEmpty<K, V>(map: Handles<K, V>): boolean
	for _ in iterate(map) do
		return false
	end
	return true
end

--[[
Removes all entries from `map`, disconnecting their `Destroying` watchers and releasing held instance references.

[Open Documentation](https://flux.kohl.gg/api/Handles#clear)
]]
function Handles.clear<K, V>(map: Handles<K, V>)
	const entries: { [Instance]: Entry } = getmetatable(map :: any).entries
	while true do
		const key = next(entries)
		if key == nil then
			break
		end
		(map :: any)[key] = nil
	end
end

return table.freeze(Handles)
