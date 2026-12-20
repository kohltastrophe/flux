--!strict
--!optimize 2
--[[
Async resources that run a fetcher off the reactive graph and expose its progress as nodes (`data`, `error`, `loading`,
and `state`). A race guard keeps only the latest fetch result.

```luau
const profile = Flux.async(userId, function(id)
	return fetchProfile(id)
end)
```

[Open Documentation](https://flux.kohl.gg/guide/concepts/async)
]]

const Compat = require("./Compat")
const Graph = require("./Graph")
const Type = require("./Type")

const effect, isolate, raw, read, signal = Graph.effect, Graph._internal.isolate, Graph.raw, Graph.read, Graph.signal
const task = Compat.task
const MUTATE = table.freeze({})

--[[
Lifecycle state of an [async](https://flux.kohl.gg/guide/concepts/async) node, derived from its `.error`, `.loading`,
and whether a fetch has resolved:
- `"unresolved"`: nothing fetched yet
- `"pending"`: first fetch in flight with no resolved value
- `"refreshing"`: fetch in flight over an existing value
- `"ready"`: last fetch resolved
- `"errored"`: last fetch threw

[Open Documentation](https://flux.kohl.gg/guide/concepts/async#reading-async-state)
]]
export type AsyncState = "unresolved" | "pending" | "ready" | "refreshing" | "errored"

type AsyncSelf = { read __fluxAsync: true }

--[[
Async resource exposing progress nodes (`data`, `error`, `loading`, `state`) and control methods (`refetch`, `mutate`,
`Destroy`).

[Open Documentation](https://flux.kohl.gg/guide/concepts/async)
]]
export type Async<T> = {
	data: Graph.Node<T?>,
	error: Graph.Node<string?>,
	loading: Graph.Node<boolean>,
	state: Graph.Node<AsyncState>,
	--- @ignore
	read __fluxAsync: true,
	--[[
	Destroys the async node and disposes its internal signals and effect.

	[Open Documentation](https://flux.kohl.gg/guide/concepts/async)
	]]
	Destroy: (self: AsyncSelf) -> (),
	--[[
	Re-runs the fetcher with the current source value without writing the source node. Forwards an optional `refetching`
	payload to the fetcher (defaults to `true`).

	[Open Documentation](https://flux.kohl.gg/guide/concepts/async)
	]]
	refetch: (self: AsyncSelf, refetching: unknown?) -> (),
	--[[
	Writes `value` into `data` immediately, sets `state` to `"ready"`, and invalidates any in-flight fetch.

	[Open Documentation](https://flux.kohl.gg/guide/concepts/async)
	]]
	mutate: (self: AsyncSelf, value: T) -> (),
}

type Data = {
	data: Graph.State<any>,
	error: Graph.State<string?>,
	loading: Graph.State<boolean>,
	state: Graph.State<AsyncState>,
	_resolved: boolean,
	_effect: Graph.Node<any>?,
	_src: any,
	_fetcher: any,
	_fetchId: number,
	_refetching: any,
}
const function gatedOff(src: any, input: any): boolean
	return src ~= nil and (input == nil or input == false)
end

const function setStatus(self: Data, loading: boolean, err: string?, state: AsyncState)
	self.loading:set(loading)
	self.error:set(err)
	self.state:set(state)
end
const function runFetcher(self: Data, input: any, currentId: number, refetching: any)
	const ok, result = pcall(self._fetcher, input, raw(self.data), refetching)
	-- A source write queues the effect before it can invalidate this fetch.
	const watcher = self._effect
	if currentId == self._fetchId and watcher and Graph._internal.isStale(watcher) then
		raw(watcher)
	end
	if currentId ~= self._fetchId then
		return
	end
	if ok then
		self._resolved = true
		self.data:set(result)
		setStatus(self, false, self.error:peek(), "ready")
	else
		setStatus(self, false, tostring(result), "errored")
	end
end
const function trigger(self: Data, input: any, refetching: any)
	self._fetchId += 1
	setStatus(self, true, nil, if self._resolved then "refreshing" else "pending")
	isolate(task.spawn, runFetcher, self, input, self._fetchId, refetching)
end

--[[
Reactive async resource handle created by `Flux.async`, exposing `data`, `error`, `loading`, `state`, `refetch`,
`mutate`, and `Destroy`.

[Open Documentation](https://flux.kohl.gg/guide/concepts/async)
]]
const Async = {}
Async.__index = Async

const function new(source: any, fetcher: any, initialValue: any): Async<any>
	const hasSrc = type(fetcher) == "function"
	const src, fetch, init =
		if hasSrc then source else nil, if hasSrc then fetcher else source, if hasSrc then initialValue else fetcher
	const self: any = setmetatable({
		data = signal(init),
		error = signal(nil :: string?),
		loading = signal(false),
		state = signal("unresolved" :: AsyncState),
		_resolved = false,
		_effect = nil,
		_src = src,
		_fetcher = fetch,
		_fetchId = 0,
		_refetching = nil,
	}, Async)
	self._effect = effect(function()
		const refetching = self._refetching
		self._refetching = nil
		const input = read(src)
		if refetching == MUTATE then
			return
		elseif gatedOff(src, input) then
			self._fetchId += 1
			setStatus(self, false, nil, if self._resolved then "ready" else "unresolved")
		else
			trigger(self, input, if refetching == nil then false else refetching)
		end
	end)
	if Graph.getOwner() then
		Graph.cleanup(self)
	end
	return self
end

--[[
Destroys the async node and disposes its internal signals and effect.

[Open Documentation](https://flux.kohl.gg/guide/concepts/async)
]]
function Async.Destroy(self: Data)
	const eff = self._effect
	if eff == nil then
		return
	end
	self._resolved, self._effect, self._src, self._fetcher, self._fetchId = false, nil, nil, nil, self._fetchId + 1
	self._refetching = nil
	self.state:Destroy()
	self.data:Destroy()
	self.error:Destroy()
	self.loading:Destroy()
	eff:Destroy()
end

-- Pull a queued source change now so a manual request runs exactly once,
-- including before the first flush and for getters returning fresh tables.
const function consumePending(self: Data, watcher: Graph.Node<any>, request: any): boolean
	if not Graph._internal.isStale(watcher) then
		return false
	end
	self._refetching = request
	raw(watcher)
	const consumed = self._refetching == nil
	self._refetching = nil
	return consumed
end

--[[
Writes `value` into `data` immediately, sets `state` to `"ready"`, and invalidates any in-flight fetch.

[Open Documentation](https://flux.kohl.gg/guide/concepts/async)
]]
function Async.mutate(self: Data, value: any)
	const watcher = self._effect
	if watcher == nil then
		return
	end
	consumePending(self, watcher, MUTATE)
	self._fetchId += 1
	self._resolved = true
	self.data:set(value)
	setStatus(self, false, nil, "ready")
end

--[[
Re-runs the fetcher with the current source value without writing the source node. Forwards an optional `refetching`
payload to the fetcher (defaults to `true`).

[Open Documentation](https://flux.kohl.gg/guide/concepts/async)
]]
function Async.refetch(self: Data, refetching: any?)
	const watcher = self._effect
	if watcher == nil then
		return
	end
	const payload = if refetching == nil then true else refetching
	if consumePending(self, watcher, payload) then
		return
	end
	const src = self._src
	const input = raw(src)
	if gatedOff(src, input) then
		return
	end
	trigger(self, input, payload)
end

--[[
Creates an async resource that runs `fetcher(value, previous, refetching)` off the reactive graph whenever `source`
changes (or once for source-free fetchers). A race guard keeps only the latest fetch result in `data`, `error`,
`loading`, and `state`.

```luau
const profile = Flux.async(userId, function(id)
	return fetchProfile(id)
end)
```

[Open Documentation](https://flux.kohl.gg/guide/concepts/async#creating-an-async-node)
]]
Async.new = new :: (<S, T>(
	source: S,
	fetcher: (value: Type.Truthy<Graph.Unwrap<S>>, previous: T?, refetching: unknown) -> T,
	initialValue: T?
) -> Async<T>) & (<T>(
	fetcher: (value: nil, previous: T?, refetching: unknown) -> T,
	initialValue: Graph.NonFunction<T>?
) -> Async<T>)

return table.freeze(Async)
