--!strict
--!optimize 2
--[[
Structured reactive error boundaries (`Flux.safe`). Call `reset()` asynchronously or from an event handler, not
synchronously while `fallback` is executing.
]]

type GraphHooks = {
	read computed: ((any) -> any, any) -> any,
	read signal: (any) -> any,
	read isDisposed: (any) -> boolean,
	read currentOwner: () -> any,
	read retainSources: (any) -> (),
	read runProtected: (() -> any, (unknown) -> boolean) -> (boolean, any, any),
	read recover: (any, (unknown, () -> ()) -> any, unknown, () -> ()) -> any,
	read warn: (...any) -> (),
}

const function noop() end
const function create(hooks: GraphHooks)
	return function(tryFn: () -> any, fallback: any, equals: any): any
		local ownerRef: any, retries: any, effectErrSig: any, resetFn: (() -> ())?, recovering =
			nil, nil, nil, nil, false
		local hasEffectErr, effectErr: unknown = false, nil
		const function checkDisposed(owner: any): boolean
			if owner == nil or hooks.isDisposed(owner) then
				ownerRef = nil
				hasEffectErr, effectErr = false, nil
				if effectErrSig ~= nil then
					effectErrSig:Destroy()
					effectErrSig = nil
				end
				if retries ~= nil then
					retries:Destroy()
					retries = nil
				end
				return true
			end
			return false
		end
		const function ensureSignals(owner: any)
			if owner ~= nil then
				ownerRef = owner
			end
			if effectErrSig ~= nil or checkDisposed(owner) then
				return
			end
			effectErrSig = hooks.signal(0)
		end
		const function ensureRetry(owner: any)
			if owner ~= nil then
				ownerRef = owner
			end
			if retries ~= nil or checkDisposed(owner) then
				return
			end
			const retryNode = hooks.signal(0)
			retries = retryNode
			resetFn = function()
				if checkDisposed(ownerRef) then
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
			if checkDisposed(ownerRef) or recovering or effectErrSig == nil then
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
			ensureRetry(owner)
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
