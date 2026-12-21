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

const function create(hooks: GraphHooks)
	return function(tryFn: () -> any, fallback: any, equals: any): any
		local ownerRef: any, triggerSig: any, resetFn: (() -> ())?, recovering, inFallback = nil, nil, nil, false, false
		local hasEffectErr, effectErr: unknown = false, nil
		const function checkDisposed(owner: any): boolean
			if owner == nil or hooks.isDisposed(owner) then
				ownerRef = nil
				hasEffectErr, effectErr, inFallback = false, nil, false
				if triggerSig ~= nil then
					triggerSig:Destroy()
					triggerSig = nil
					resetFn = nil
				end
				return true
			end
			return false
		end
		const function ensureTrigger(owner: any)
			if owner ~= nil then
				ownerRef = owner
			end
			if triggerSig ~= nil or checkDisposed(owner) then
				return
			end
			const sig = hooks.signal(0)
			triggerSig = sig
			resetFn = function()
				if checkDisposed(ownerRef) or not inFallback then
					return
				elseif recovering then
					hooks.warn(
						"[Flux] safe: reset() called synchronously inside fallback; call reset() asynchronously or from an event handler"
					)
				else
					hasEffectErr, effectErr = false, nil
					sig:set(sig:peek() + 1)
				end
			end
		end
		const function onEffectError(err: unknown): boolean
			if checkDisposed(ownerRef) or recovering or triggerSig == nil then
				return false
			end
			hasEffectErr, effectErr = true, err
			triggerSig:set(triggerSig:peek() + 1)
			return true
		end
		const function runFallback(owner: any, err: unknown): any
			if owner == nil then
				return nil
			elseif type(fallback) ~= "function" then
				return fallback
			end
			ensureTrigger(owner)
			inFallback, recovering = true, true
			const okRecover, recovered = pcall(hooks.recover, owner, fallback, err, resetFn :: () -> ())
			recovering = false
			if not okRecover then
				error(recovered, 0)
			end
			return recovered
		end
		return hooks.computed(function()
			const owner = hooks.currentOwner()
			inFallback = false
			ensureTrigger(owner)
			if triggerSig ~= nil then
				triggerSig:get()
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
