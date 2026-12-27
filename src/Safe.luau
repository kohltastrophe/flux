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
	read runProtected: (() -> any, (unknown) -> boolean?) -> (boolean, any, any),
	read recover: (any, (unknown, () -> ()) -> any, unknown, () -> ()) -> any,
	read warn: (...any) -> (),
	-- Starts a new boundary's count of caught effect errors.
	read startCount: (any) -> (),
	-- Counts an effect error against a boundary, and returns false once it has caught too many in this flush.
	read countError: (any) -> boolean,
}

type Boundary = {
	-- Set by the first run and cleared once the boundary is destroyed.
	owner: any,
	-- Written to run the boundary again.
	trigger: any,
	reset: (() -> ())?,
	recovering: boolean,
	inFallback: boolean,
	hasEffectErr: boolean,
	effectErr: unknown,
}

const function create(hooks: GraphHooks)
	const isDisposed, runProtected = hooks.isDisposed, hooks.runProtected
	const function checkDisposed(self: Boundary): boolean
		const owner = self.owner
		if owner ~= nil and not isDisposed(owner) then
			return false
		end
		self.owner, self.hasEffectErr, self.effectErr, self.inFallback = nil, false, nil, false
		if self.trigger ~= nil then
			self.trigger:Destroy()
			self.trigger, self.reset = nil, nil
		end
		return true
	end
	const function rerun(self: Boundary)
		self.trigger:set(self.trigger:peek() + 1)
	end
	const function newReset(self: Boundary): () -> ()
		return function()
			if checkDisposed(self) or not self.inFallback then
				return
			elseif self.recovering then
				hooks.warn(
					"[Flux] safe: reset() called synchronously inside fallback; call reset() asynchronously or from an event handler"
				)
			else
				self.hasEffectErr, self.effectErr = false, nil
				rerun(self)
			end
		end
	end
	const function runFallback(self: Boundary, owner: any, fallback: any, err: unknown): any
		if owner == nil then
			return nil
		elseif type(fallback) ~= "function" then
			return fallback
		end
		const reset = self.reset or newReset(self)
		self.reset, self.inFallback, self.recovering = reset, true, true
		const okRecover, recovered = pcall(hooks.recover, owner, fallback, err, reset)
		self.recovering = false
		if not okRecover then
			error(recovered, 0)
		end
		return recovered
	end
	return function(tryFn: () -> any, fallback: any, equals: any): any
		const self: Boundary = {
			owner = nil,
			trigger = nil,
			reset = nil,
			recovering = false,
			inFallback = false,
			hasEffectErr = false,
			effectErr = nil,
		}
		hooks.startCount(self)
		-- Returns false to leave the error to an outer boundary, or nil to stop there because this one never settles.
		const function onEffectError(err: unknown): boolean?
			if checkDisposed(self) or self.recovering then
				return false
			elseif not hooks.countError(self) then
				return nil
			end
			self.hasEffectErr, self.effectErr = true, err
			rerun(self)
			return true
		end
		return hooks.computed(function()
			self.inFallback = false
			if self.trigger == nil then
				self.owner, self.trigger = hooks.currentOwner(), hooks.signal(0)
			end
			self.trigger:get()
			if self.hasEffectErr then
				const owner, err = self.owner, self.effectErr
				self.hasEffectErr, self.effectErr = false, nil
				hooks.retainSources(owner)
				return runFallback(self, owner, fallback, err)
			end
			const ok, result, activeOwner = runProtected(tryFn, onEffectError)
			if ok then
				return result
			end
			return runFallback(self, activeOwner, fallback, result)
		end, equals)
	end
end

return table.freeze({
	--- @ignore
	create = create,
})
