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

const gi = Graph._internal
const effect, isolate, raw, read, signal = Graph.effect, gi.isolate, Graph.raw, Graph.read, Graph.signal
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

--- @ignore
type AsyncSelf<T> = { read __fluxAsync: true, read __fluxAsyncT: T }

--[[
Async resource exposing progress nodes (`data`, `error`, `loading`, `state`) and control methods (`refetch`, `mutate`,
`Destroy`).

[Open Documentation](https://flux.kohl.gg/guide/concepts/async)
]]
export type Async<T> = {
	--[[
	Reactive node holding the latest resolved value (or `initialValue`, or `nil` before the first resolution).

	[Open Documentation](https://flux.kohl.gg/guide/concepts/async#reading-async-state)
	]]
	read data: Graph.Node<T?>,
	--[[
	Reactive node holding the latest fetch error string, or `nil` when no error is active.

	[Open Documentation](https://flux.kohl.gg/guide/concepts/async#reading-async-state)
	]]
	read error: Graph.Node<string?>,
	--[[
	Reactive node that is `true` while a fetch is currently in flight.

	[Open Documentation](https://flux.kohl.gg/guide/concepts/async#reading-async-state)
	]]
	read loading: Graph.Node<boolean>,
	--[[
	Reactive lifecycle state (`"unresolved"`, `"pending"`, `"ready"`, `"refreshing"`, or `"errored"`).

	[Open Documentation](https://flux.kohl.gg/guide/concepts/async#reading-async-state)
	]]
	read state: Graph.Node<AsyncState>,
	--- @ignore
	read __fluxAsync: true,
	--- @ignore
	read __fluxAsyncT: T,
	--[[
	Destroys the async node and disposes its internal signals and effect.

	[Open Documentation](https://flux.kohl.gg/guide/concepts/async#cleaning-up)
	]]
	read Destroy: (self: AsyncSelf<T>) -> (),
	--[[
	Re-runs the fetcher with the current source value without writing the source node. Forwards an optional `refetching`
	payload to the fetcher (defaults to `true`).

	[Open Documentation](https://flux.kohl.gg/guide/concepts/async#refetching-and-mutating)
	]]
	read refetch: (self: AsyncSelf<T>, refetching: unknown?) -> (),
	--[[
	Writes `value` into `data` immediately, sets `loading` to `false`, clears `error`, sets `state` to `"ready"`, and
	invalidates any in-flight fetch. No-op if already destroyed.

	[Open Documentation](https://flux.kohl.gg/guide/concepts/async#refetching-and-mutating)
	]]
	read mutate: (self: AsyncSelf<T>, value: T) -> (),
}

type Data = {
	data: Graph.State<any>,
	error: Graph.State<string?>,
	loading: Graph.State<boolean>,
	state: Graph.State<AsyncState>,
	_resolved: boolean,
	_effect: Graph.Node<any>?,
	_hasSrc: boolean,
	_src: any,
	_fetcher: any,
	_fetchId: number,
	_refetching: any,
}
const function gatedOff(hasSrc: boolean, input: any): boolean
	return hasSrc and (input == nil or input == false)
end

const function setStatus(self: Data, loading: boolean, err: string?, state: AsyncState)
	self.loading:set(loading)
	self.error:set(err)
	self.state:set(state)
end
const function isSrcNodeStale(self: Data): boolean
	return self._hasSrc and Graph.isNode(self._src) and gi.isStale(self._src)
end
const function isCancelled(self: Data, currentId: number): boolean
	return currentId ~= self._fetchId or self._effect == nil
end
const function runFetcher(self: Data, input: any, currentId: number, refetching: any)
	const function isStale(): boolean
		const watcher = self._effect
		if currentId ~= self._fetchId or watcher == nil then
			return true
		elseif gi.isSelfWritten(watcher) or gi.isStale(watcher) then
			return true
		end
		return isSrcNodeStale(self)
	end
	const ok, result = pcall(self._fetcher, input, raw(self.data), refetching, isStale)
	-- A source write queues the effect before it can invalidate this fetch.
	const watcher = self._effect
	if currentId == self._fetchId and watcher then
		if gi.isSelfWritten(watcher) then
			return
		end
		const watcherStale = gi.isStale(watcher)
		if watcherStale then
			raw(watcher)
		end
		if currentId == self._fetchId and self._hasSrc and (watcherStale or isSrcNodeStale(self)) then
			const okLatest, latest = (pcall :: any)(raw, self._src)
			if not okLatest or gatedOff(self._hasSrc, latest) or not gi.sameValue(latest, input) then
				return
			end
		end
	end
	if isCancelled(self, currentId) then
		return
	end
	if ok then
		self._resolved = true
		self.data:set(result)
		setStatus(self, false, nil, "ready")
	else
		const okStr, msg = pcall(tostring, result)
		const errText = if okStr and type(msg) == "string" then msg else "<error>"
		if isCancelled(self, currentId) then
			return
		end
		setStatus(self, false, errText, "errored")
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
	if type(fetch) ~= "function" then
		error(`Flux.async expects a fetcher function, got {Compat.typeof(fetch)}`, 2)
	end
	const self: any = setmetatable({
		data = signal(init),
		error = signal(nil :: string?),
		loading = signal(false),
		state = signal("unresolved" :: AsyncState),
		_resolved = false,
		_effect = nil,
		_hasSrc = hasSrc,
		_src = if type(src) == "function" then Graph.bindContext(src) else src,
		_fetcher = Graph.bindContext(fetch),
		_fetchId = 0,
		_refetching = nil,
	}, Async)
	self._effect = effect(function()
		const refetching = self._refetching
		self._refetching = nil
		const input = read(src)
		if refetching == MUTATE then
			return
		elseif gatedOff(hasSrc, input) then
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

[Open Documentation](https://flux.kohl.gg/guide/concepts/async#cleaning-up)
]]
function Async.Destroy(self: Data)
	const eff = self._effect
	if eff == nil then
		return
	end
	self._resolved, self._effect, self._hasSrc, self._src, self._fetcher, self._fetchId =
		false, nil, false, nil, nil, self._fetchId + 1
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
	if not gi.isStale(watcher) then
		return false
	end
	self._refetching = request
	const ok, err = pcall(raw, watcher)
	const consumed = self._refetching == nil
	self._refetching = nil
	-- A write doesn't need the source, so a failing one can't stop it.
	if not ok and request ~= MUTATE then
		error(err, 0)
	end
	return consumed
end

--[[
Writes `value` into `data` immediately, sets `loading` to `false`, clears `error`, sets `state` to `"ready"`, and
invalidates any in-flight fetch. No-op if already destroyed.

[Open Documentation](https://flux.kohl.gg/guide/concepts/async#refetching-and-mutating)
]]
function Async.mutate(self: Data, value: unknown)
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

[Open Documentation](https://flux.kohl.gg/guide/concepts/async#refetching-and-mutating)
]]
function Async.refetch(self: Data, refetching: unknown?)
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
	if gatedOff(self._hasSrc, input) then
		return
	end
	trigger(self, input, payload)
end

--[[
Creates an async resource that runs `fetcher(value, previous, refetching, isStale)` off the reactive graph whenever
`source` changes (or once for source-free fetchers). Skips fetching while a provided `source` evaluates to `nil` or
`false`. The fourth `isStale()` callback returns `true` once a newer fetch supersedes or destroys the resource. A race
guard keeps only the latest fetch result in `data`, `error`, `loading`, and `state`.

```luau
const profile = Flux.async(userId, function(id)
	return fetchProfile(id)
end)
```

[Open Documentation](https://flux.kohl.gg/guide/concepts/async#creating-an-async-node)
]]
Async.new = new :: (<S, T>(
	source: S,
	fetcher: (
		value: Type.Truthy<Graph.Unwrap<S>>,
		previous: Graph.NoInfer<T>?,
		refetching: unknown,
		isStale: () -> boolean
	) -> T,
	initialValue: T?
) -> Async<T>) & (<T>(
	fetcher: (value: nil, previous: Graph.NoInfer<T>?, refetching: unknown, isStale: () -> boolean) -> T,
	initialValue: Graph.NonFunction<T>?
) -> Async<T>)

return table.freeze(Async)
