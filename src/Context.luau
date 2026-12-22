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

--[[
Dynamic-scoped context handle created by `Flux.context`. Read it via `:get()` and override it inside a subtree via
`:provide(value, fn)`.

[Open Documentation](https://flux.kohl.gg/guide/concepts/context)
]]
export type Context<T> = {
	read default: T,
	--[[
	Returns the value from the innermost active `provide` call, or `default` when none is active. Computeds, effects,
	and scopes remember the context values active at creation.

	[Open Documentation](https://flux.kohl.gg/guide/concepts/context#providing-and-reading)
	]]
	get: (self: unknown) -> T,
	--[[
	Runs `fn` with this context set to `value` for all code and reactive nodes created inside `fn`, then restores the
	previous value.

	[Open Documentation](https://flux.kohl.gg/guide/concepts/context#providing-and-reading)
	]]
	provide: <R...>(self: unknown, value: T, fn: () -> R...) -> R...,
}

type ContextData<T> = { default: T }

local curCtx: ContextFrame? = nil
local onEnter: ((nextCtx: ContextFrame?) -> any)?, onExit: ((prevCtx: ContextFrame?, prevState: any) -> ())? = nil, nil

const function finishContext(prevCtx: ContextFrame?, prevState: any, ok: boolean, ...: any): ...any
	curCtx = prevCtx
	if onExit ~= nil then
		onExit(prevCtx, prevState)
	end
	if not ok then
		error((...), 0)
	end
	return ...
end
const function runInContext(nextCtx: ContextFrame?, fn: (...any) -> ...any, ...: any): ...any
	const prevCtx = curCtx
	curCtx = nextCtx
	return finishContext(prevCtx, if onEnter ~= nil then onEnter(nextCtx) else nil, xpcall(fn, Compat.traceback, ...))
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
@native
function Context.get<T>(self: ContextData<T>): T
	local frame = curCtx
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
		error("Context:provide() expects a function as its second argument", 2)
	end
	return runInContext({ parent = curCtx, key = self, value = value }, fn :: any)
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
		error("Flux.bindContext expects a function", 2)
	end
	const ctx = curCtx
	return function(...: A...): R...
		if curCtx == ctx then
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
		current = @native function(): ContextFrame?
			return curCtx
		end,
		setCurrent = @native function(frame: ContextFrame?)
			curCtx = frame
		end,
		setHooks = function(enterFn: (ContextFrame?) -> any, exitFn: (ContextFrame?, any) -> ())
			onEnter, onExit = enterFn, exitFn
		end,
	}),
})
