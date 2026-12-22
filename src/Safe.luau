--!strict
--!optimize 2
--[[
Structured reactive error boundaries (`Flux.safe`). Call `reset()` asynchronously or from an event handler, not
synchronously while `fallback` is executing.
]]

type GraphHooks = {
	read computed: ((any) -> any, any) -> any,
	read signal: (any) -> any,
	read onDestroy: (any, (any) -> ()) -> (),
	read runProtected: (() -> any) -> (boolean, any, any),
	read recover: (any, (unknown, () -> ()) -> any, unknown, () -> ()) -> any,
	read warn: (...any) -> (),
}

const function noop() end
const function create(hooks: GraphHooks)
	return function(tryFn: () -> any, fallback: any, equals: any): any
		local retries: any, resetFn: (() -> ())?, destroyed, recovering = nil, nil, false, false
		return hooks.computed(function()
			const ok, result, owner = hooks.runProtected(tryFn)
			if ok then
				return result
			elseif owner == nil then
				return nil
			elseif type(fallback) ~= "function" then
				return fallback
			end
			if retries == nil and not destroyed then
				const retryNode = hooks.signal(0)
				retries = retryNode
				resetFn = function()
					if destroyed then
						return
					elseif recovering then
						hooks.warn(
							"[Flux] Flux.safe: reset() called synchronously inside fallback; call reset() asynchronously or from an event handler"
						)
					else
						retryNode:set(retryNode:peek() + 1)
					end
				end
				hooks.onDestroy(owner, function()
					destroyed = true
					retryNode:Destroy()
				end)
			end
			if retries ~= nil then
				retries:get()
			end
			recovering = true
			const okRecover, recovered = pcall(hooks.recover, owner, fallback, result, resetFn or noop)
			recovering = false
			if not okRecover then
				error(recovered, 0)
			end
			return recovered
		end, equals)
	end
end

return table.freeze({
	--- @ignore
	create = create,
})
