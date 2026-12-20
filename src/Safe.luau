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
	read currentOwner: () -> any,
	read retainSources: (any) -> (),
	read runProtected: (() -> any, (unknown) -> boolean) -> (boolean, any, any),
	read recover: (any, (unknown, () -> ()) -> any, unknown, () -> ()) -> any,
	read warn: (...any) -> (),
}

const function noop() end
const function create(hooks: GraphHooks)
	return function(tryFn: () -> any, fallback: any, equals: any): any
		local retries: any, effectErrSig: any, resetFn: (() -> ())?, destroyed, recovering = nil, nil, nil, false, false
		local hasEffectErr, effectErr: unknown = false, nil
		const function ensureSignals(owner: any)
			if effectErrSig ~= nil or destroyed or owner == nil then
				return
			end
			const errSig = hooks.signal(0)
			effectErrSig = errSig
			hooks.onDestroy(owner, function()
				destroyed = true
				hasEffectErr, effectErr = false, nil
				errSig:Destroy()
				if retries ~= nil then
					retries:Destroy()
				end
			end)
		end
		const function ensureRetry()
			if retries ~= nil or destroyed then
				return
			end
			const retryNode = hooks.signal(0)
			retries = retryNode
			resetFn = function()
				if destroyed then
					return
				elseif recovering then
					hooks.warn(
						"[Flux] safe: reset() called synchronously inside fallback; call reset() asynchronously or from an event handler"
					)
				else
					hasEffectErr, effectErr = false, nil
					retryNode:set(retryNode:peek() + 1)
				end
			end
		end
		const function onEffectError(err: unknown): boolean
			if destroyed or recovering or effectErrSig == nil then
				return false
			end
			hasEffectErr, effectErr = true, err
			effectErrSig:set(effectErrSig:peek() + 1)
			return true
		end
		const function runFallback(owner: any, err: unknown): any
			if owner == nil then
				return nil
			elseif type(fallback) ~= "function" then
				return fallback
			end
			ensureRetry()
			if retries ~= nil then
				retries:get()
			end
			recovering = true
			const okRecover, recovered = pcall(hooks.recover, owner, fallback, err, resetFn or noop)
			recovering = false
			if not okRecover then
				error(recovered, 0)
			end
			return recovered
		end
		return hooks.computed(function()
			const owner = hooks.currentOwner()
			ensureSignals(owner)
			if effectErrSig ~= nil then
				effectErrSig:get()
			end
			if hasEffectErr then
				const err = effectErr
				hasEffectErr, effectErr = false, nil
				hooks.retainSources(owner)
				return runFallback(owner, err)
			end
			const ok, result, activeOwner = hooks.runProtected(tryFn, onEffectError)
			if ok then
				return result
			end
			return runFallback(activeOwner, result)
		end, equals)
	end
end

return table.freeze({
	--- @ignore
	create = create,
})
