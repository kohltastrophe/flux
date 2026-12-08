--!strict
--[[
Internal test-seam registry so specs can reset module-level caches and inject synthetic inputs that Luau cannot
construct through public APIs. Not intended for production consumers.

```luau
Testing.register("Ticker", { reset = reset, count = count })     -- in the module
Testing.reset()                                                  -- in a spec: forget every cache
Testing.seam("Drag").gesture(drag, from, to, true)               -- anything else
```

[Open Documentation](https://flux.kohl.gg/guide/packages/primitives)
]]

--[[
Table of test seams registered by a module. `reset` clears module-level caches; remaining fields are module-specific helpers.

[Open Documentation](https://flux.kohl.gg/api/Testing#seams)
]]
export type Seams = {
	-- Optional cleanup callback invoked by `Testing.reset`.
	reset: (() -> ())?,
	[string]: any,
}

const order: { string } = {}
const registry: { [string]: Seams } = {}
local trackingEnabled = false

const Testing = {}

--[[
Enables or disables opt-in live-handle tracking across primitive modules (disabled by default in production).

[Open Documentation](https://flux.kohl.gg/api/Testing#enabletracking)
]]
function Testing.enableTracking(enabled: boolean)
	trackingEnabled = enabled == true
end

--[[
Returns `true` when opt-in test handle tracking is enabled.

[Open Documentation](https://flux.kohl.gg/api/Testing#istracking)
]]
function Testing.isTracking(): boolean
	return trackingEnabled
end

--[[
Registers or replaces a module's test seams under `name`.

[Open Documentation](https://flux.kohl.gg/api/Testing#register)
]]
function Testing.register(name: string, seams: Seams)
	if registry[name] == nil then
		table.insert(order, name)
	end
	registry[name] = seams
end

--[[
Returns `true` if a module has registered seams under `name`.

[Open Documentation](https://flux.kohl.gg/api/Testing#has)
]]
function Testing.has(name: string): boolean
	return registry[name] ~= nil
end

--[[
Returns the `Seams` table registered under `name`, or errors if none is registered.

[Open Documentation](https://flux.kohl.gg/api/Testing#seam)
]]
function Testing.seam(name: string): Seams
	const seams = registry[name]
	if seams == nil then
		error(`Testing: no seams registered as {name}`, 2)
	end
	return seams
end

--[[
Calls every registered `reset` callback in reverse registration order so higher-level modules tear down before their dependencies.

[Open Documentation](https://flux.kohl.gg/api/Testing#reset)
]]
function Testing.reset()
	for index = #order, 1, -1 do
		const reset = registry[order[index]].reset
		if reset then
			reset()
		end
	end
end

return table.freeze(Testing)
