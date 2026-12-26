--!strict
--!optimize 2
--[[
Dynamic-scoped context propagation (`context`, `bindContext`) shared with `Graph` scopes and reactions.

```luau
const Theme = Flux.context("dark")
Theme:provide("light", function()
	return App {}
end)
```

[Open Documentation](https://flux.kohl.gg/guide/concepts/context)
]]

const Compat = require("./Compat")

type ContextFrame = { parent: ContextFrame?, key: any, value: any, tokens: { [any]: any }? }

--- @ignore
type ContextSelf<T> = { read __fluxContext: true, read default: T }

--[[
Dynamic-scoped context handle created by `Flux.context`. Read it via `:get()` and override it inside a subtree via
`:provide(value, fn)`.

[Open Documentation](https://flux.kohl.gg/guide/concepts/context)
]]
export type Context<T> = {
	--[[
	Default value returned by `:get()` when no `:provide()` call is active.

	[Open Documentation](https://flux.kohl.gg/guide/concepts/context#creating-a-context)
	]]
	read default: T,
	--- @ignore
	read __fluxContext: true,
	--[[
	Returns the value from the innermost active `provide` call, or `default` when none is active. Computeds, effects,
	and scopes remember the context values active at creation.

	[Open Documentation](https://flux.kohl.gg/guide/concepts/context#providing-and-reading)
	]]
	read get: (self: ContextSelf<T>) -> T,
	--[[
	Runs `fn` with this context set to `value` for all code and reactive nodes created inside `fn`, then restores the
	previous value.

	[Open Documentation](https://flux.kohl.gg/guide/concepts/context#providing-and-reading)
	]]
	read provide: <R...>(self: ContextSelf<T>, value: T, fn: () -> R...) -> R...,
}

type ContextData<T> = { default: T }

-- Bound handlers can suspend and resume in any order. A cancelled thread must
-- not keep its provider chain alive.
const frames: { [thread]: ContextFrame } = setmetatable({}, { __mode = "k" }) :: any
local changed: ((boolean) -> ())? = nil
const function current(): ContextFrame?
	return frames[coroutine.running()]
end
const function setCurrent(frame: ContextFrame?, target: thread?)
	frames[target or coroutine.running()] = frame :: any
	if changed then
		changed(frame ~= nil or next(frames) ~= nil)
	end
end
-- Adding a trace to an error changes its text. This keeps the plain text of the latest one for `Flux.safe`.
local plain: string?, withTrace: string? = nil, nil
const function traced(err: string, full: string): string
	plain, withTrace = if err == withTrace then plain else err, full
	return full
end
const function untraced(err: unknown): unknown
	return if withTrace ~= nil and err == withTrace then plain else err
end
const function addTrace(err: unknown): unknown
	const full = Compat.traceback(err)
	return if type(err) == "string" then traced(err, full :: any) else full
end
const function finishContext(thread: thread, prevCtx: ContextFrame?, ok: boolean, ...: any): ...any
	setCurrent(prevCtx, thread)
	if not ok then
		error((...), 0)
	end
	return ...
end
const function runInContext(nextCtx: ContextFrame?, fn: (...any) -> ...any, ...: any): ...any
	const thread = coroutine.running()
	const prevCtx = frames[thread]
	setCurrent(nextCtx, thread)
	return finishContext(thread, prevCtx, xpcall(fn, addTrace, ...))
end

--[[
Dynamic-scoped context handle created by `Flux.context`. Read it via `:get()` and override it inside a subtree via
`:provide(value, fn)`.

[Open Documentation](https://flux.kohl.gg/guide/concepts/context)
]]
const Context = {}
Context.__index = Context

--[[
Returns the value from the innermost active `provide` call, or `default` when none is active. Computeds, effects, and
scopes remember the context values active at creation.

[Open Documentation](https://flux.kohl.gg/guide/concepts/context#providing-and-reading)
]]
function Context.get<T>(self: ContextData<T>): T
	local frame = current()
	while frame do
		if frame.key == self then
			return frame.value
		end
		frame = frame.parent
	end
	return self.default
end
--[[
Runs `fn` with this context set to `value` for all code and reactive nodes created inside `fn`, then restores the
previous value.

[Open Documentation](https://flux.kohl.gg/guide/concepts/context#providing-and-reading)
]]
function Context.provide<T, R...>(self: ContextData<T>, value: T, fn: () -> R...): R...
	if type(fn) ~= "function" then
		error(`Context:provide() expects a function as its second argument, got {Compat.typeof(fn)}`, 2)
	end
	const thread = coroutine.running()
	const prevCtx = frames[thread]
	setCurrent({ parent = prevCtx, key = self, value = value }, thread)
	return finishContext(thread, prevCtx, xpcall(fn :: any, addTrace))
end
--[[
Creates a [context](https://flux.kohl.gg/guide/concepts/context) with the given `default` value for passing data down a
component tree without prop drilling.

```luau
const Theme = Flux.context("dark")
Theme:provide("light", function()
	return App {}
end)
```

[Open Documentation](https://flux.kohl.gg/guide/concepts/context#creating-a-context)
]]
const function context<T>(default: T): Context<T>
	return table.freeze(setmetatable({ default = default }, Context)) :: any
end
--[[
Captures the active context stack for a deferred callback so every call sees the context values active when
`bindContext` ran (including root defaults when called outside any `provide`).

[Open Documentation](https://flux.kohl.gg/guide/concepts/context#deferred-code)
]]
const function bindContext<A..., R...>(fn: (A...) -> R...): (A...) -> R...
	if type(fn) ~= "function" then
		error(`Flux.bindContext expects a function, got {Compat.typeof(fn)}`, 2)
	end
	const ctx = current()
	return function(...: A...): R...
		if current() == ctx then
			return fn(...)
		end
		return runInContext(ctx, fn :: any, ...)
	end
end

table.freeze(Context)

return table.freeze({
	context = context,
	bindContext = bindContext,
	--- @ignore
	_internal = table.freeze({
		current = current,
		setCurrent = setCurrent,
		addTrace = addTrace,
		traced = traced,
		untraced = untraced,
		-- Offers `arg` to each handler from the inside out, and returns the first answer that isn't false.
		dispatchFrom = function(frame: ContextFrame?, key: any, arg: any): boolean?
			local cur = frame
			while cur do
				if cur.key == key then
					const answer = (cur.value :: (any) -> boolean?)(arg)
					if answer ~= false then
						return answer
					end
				end
				cur = cur.parent
			end
			return false
		end,
		onChange = function(fn: (boolean) -> ())
			changed = fn
		end,
	}),
})
