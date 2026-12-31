--!strict
--!optimize 2
--[[
Maps an `Instance` to the component handle kept beside it, backing lookups such as `Pressable.of(button)` and
`Swipe.of(frame)`. Reads and writes use plain indexing, and each entry drops when its instance fires `Destroying`.

```luau
const pressables = Handles.new<<TextButton, Pressable.Pressable>>()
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
	order: { () -> () }?,
}

const destroyWatchers: { [any]: DestroyWatcher } = {}

const function noop() end

const function assignNilParent(inst: any)
	inst.Parent = nil
end

const function isAlreadyDestroyed(instance: any): boolean
	if instance == nil then
		return true
	end
	if type(instance) == "table" and rawget(instance, "_destroyed") == true then
		return true
	end
	if typeof(instance) == "Instance" and instance ~= game then
		const okParent, parent = pcall(function()
			return (instance :: Instance).Parent
		end)
		if okParent and parent == nil then
			const ok, err = pcall(assignNilParent, instance)
			if not ok and string.find(tostring(err), "locked", 1, true) ~= nil then
				return true
			end
		end
	end
	return false
end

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
		while watcher.singleCb == singleCb and watcher.singleCount > 0 do
			watcher.singleCount -= 1
			if watcher.singleCount == 0 then
				watcher.singleCb = nil
			end
			const ok, err = pcall(singleCb)
			if not ok then
				warn(`[FluxPrimitives] Destroying callback failed: {err}`)
			end
		end
		return
	end
	const callbacks = watcher.callbacks
	const order = watcher.order
	if callbacks == nil or order == nil then
		return
	end
	const snapshot = table.clone(order)
	table.clear(order)
	for _, cb in snapshot do
		while true do
			const current = callbacks[cb]
			if current == nil or current <= 0 then
				break
			end
			if current <= 1 then
				callbacks[cb] = nil
			else
				callbacks[cb] = current - 1
			end
			const ok, err = pcall(cb)
			if not ok then
				warn(`[FluxPrimitives] Destroying callback failed: {err}`)
			end
		end
	end
end

--[[
Shares a single `Destroying` connection per `instance` across callers, returning an idempotent unwatch callback.
If `instance` has already been `:Destroy()`ed, invokes `callback` immediately and retains nothing.

[Open Documentation](https://flux.kohl.gg/api/Handles#ondestroying)
]]
function Handles.onDestroying(instance: unknown, callback: () -> ()): () -> ()
	const destroySig = if instance ~= nil then (instance :: any).Destroying else nil
	if destroySig == nil then
		return noop
	end
	if isAlreadyDestroyed(instance) then
		const ok, err = pcall(callback)
		if not ok then
			warn(`[FluxPrimitives] Destroying callback failed: {err}`)
		end
		return noop
	end
	const existing = destroyWatchers[instance]
	const targetWatcher: DestroyWatcher = if existing ~= nil
		then existing
		else {
			conn = nil,
			singleCb = callback,
			singleCount = 1,
			callbacks = nil,
			order = nil,
		}
	if existing == nil then
		destroyWatchers[instance] = targetWatcher
		const function onDestroy()
			fireDestroy(instance)
		end
		const onceFn = destroySig.Once
		targetWatcher.conn = if type(onceFn) == "function"
			then (onceFn :: (any, () -> ()) -> any)(destroySig, onDestroy)
			else destroySig:Connect(onDestroy)
	else
		const cbs = targetWatcher.callbacks
		if cbs ~= nil then
			if cbs[callback] == nil then
				cbs[callback] = 1
				const ord = targetWatcher.order
				if ord ~= nil then
					table.insert(ord, callback)
				end
			else
				cbs[callback] += 1
			end
		elseif targetWatcher.singleCb == callback then
			targetWatcher.singleCount += 1
		else
			const prevCb = targetWatcher.singleCb :: () -> ()
			const promoted: { [() -> ()]: number } = {
				[prevCb] = targetWatcher.singleCount,
				[callback] = 1,
			}
			targetWatcher.singleCb = nil
			targetWatcher.singleCount = 0
			targetWatcher.callbacks = promoted
			targetWatcher.order = { prevCb, callback }
		end
	end
	local active = true
	return function()
		if not active then
			return
		end
		active = false
		const cbs = targetWatcher.callbacks
		if cbs == nil then
			if targetWatcher.singleCb ~= callback then
				return
			end
			if targetWatcher.singleCount <= 1 then
				targetWatcher.singleCb = nil
				targetWatcher.singleCount = 0
				if destroyWatchers[instance] == targetWatcher then
					destroyWatchers[instance] = nil
				end
				if targetWatcher.conn ~= nil then
					targetWatcher.conn:Disconnect()
					targetWatcher.conn = nil
				end
			else
				targetWatcher.singleCount -= 1
			end
			return
		end
		const count = cbs[callback]
		if count == nil then
			return
		end
		if count <= 1 then
			cbs[callback] = nil
			const ord = targetWatcher.order
			if ord ~= nil then
				const idx = table.find(ord, callback)
				if idx ~= nil then
					table.remove(ord, idx)
				end
			end
			if next(cbs) == nil then
				if destroyWatchers[instance] == targetWatcher then
					destroyWatchers[instance] = nil
				end
				if targetWatcher.conn ~= nil then
					targetWatcher.conn:Disconnect()
					targetWatcher.conn = nil
				end
			end
		else
			cbs[callback] = count - 1
		end
	end
end

-- Iterates the live keys; `next(map)` and `table.clear(map)` see only the empty proxy, so `isEmpty`, `forEach`,
-- and `clear` below stand in for them.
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
Supports `[]` indexing and `for k, v in map` iteration; use `Handles.isEmpty`, `Handles.forEach`, and `Handles.clear`
instead of `next` or `table.clear`.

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
			if isAlreadyDestroyed(key) then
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
Invokes `fn(key, value)` for each snapshot entry currently stored in `map`.

[Open Documentation](https://flux.kohl.gg/api/Handles#foreach)
]]
function Handles.forEach<K, V>(map: Handles<K, V>, fn: (key: K, value: V) -> ())
	const entries: { [any]: Entry } = getmetatable(map :: any).entries
	for key, entry in table.clone(entries) do
		if entries[key] == entry then
			fn(key, entry.value)
		end
	end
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
