--!strict
--!optimize 2
--[[
	Generalized seam and reset registry for specs (`register`, `seam`, `has`, `reset`). Modules register their
	internal caches or test seams here without creating upward requires, and test hooks tear everything down in reverse
	registration order.
]]

type Seams = {
	reset: (() -> ())?,
	[string]: any,
}

const order: { string } = {}
const registry: { [string]: Seams } = {}

const Testing = {}

-- Registers (or replaces) a module's seams under `name`.
function Testing.register(name: string, seams: Seams)
	if registry[name] == nil then
		table.insert(order, name)
	end
	registry[name] = seams
end

-- Returns whether any seams are registered under `name`.
function Testing.has(name: string): boolean
	return registry[name] ~= nil
end

-- Returns a module's seams; errors when nothing is registered under `name`.
function Testing.seam(name: string): Seams
	const seams = registry[name]
	if seams == nil then
		error(`[FluxInspect] Testing: no seams registered as {name}`, 2)
	end
	return seams
end

-- Calls every registered `reset` in reverse registration order.
function Testing.reset()
	for index = #order, 1, -1 do
		const reset = registry[order[index]].reset
		if reset then
			reset()
		end
	end
end

return table.freeze(Testing)
