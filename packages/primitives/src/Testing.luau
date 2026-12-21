--!strict
--!optimize 2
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

const Flux = require("./Flux")

--[[
Edge inset distances in pixels (`left`, `top`, `right`, `bottom`) used by `DisplayOverride`.
]]
export type DisplayEdges = { left: number, top: number, right: number, bottom: number }

--[[
Virtual screen and safe-area metrics supplied under custom roots in tests via `Testing.provideDisplay`.
]]
export type DisplayOverride = {
	-- Virtual topbar free rect relative to the display surface.
	topbar: Rect?,
	-- Topbar height in pixels reserved when `CoreUISafeInsets` is active.
	topbarHeight: number?,
	-- Safe-area edge insets applied to non-modal hosts.
	safe: DisplayEdges?,
	-- Simulated mobile touch-control bounding edges.
	touchAreas: { DisplayEdges }?,
	-- Simulated on-screen keyboard bounding edges.
	keyboard: DisplayEdges?,
}

--[[
Table of test seams registered by a module. `reset` clears module-level caches; remaining fields are module-specific helpers.
]]
export type Seams = {
	-- Optional cleanup callback invoked by `Testing.reset`.
	reset: (() -> ())?,
	[string]: any,
}

const order: { string } = {}
const registry: { [string]: Seams } = {}
const DisplayContext: Flux.Context<Flux.Reactive<DisplayOverride?>?> =
	Flux.context(nil :: Flux.Reactive<DisplayOverride?>?)
local trackingEnabled = false

const Testing = {}

--[[
Provides virtual `display` metrics while calling `fn(...)`, then restores the previous display context. Test-only seam
consumed by `LayerHost` and `TouchControls`.
]]
function Testing.provideDisplay<R..., A...>(display: Flux.Reactive<DisplayOverride?>, fn: (A...) -> R..., ...: A...): R...
	if select("#", ...) == 0 then
		return DisplayContext:provide(display, fn :: () -> R...)
	end
	const args = (table.pack :: (...any) -> { n: number, [number]: any })(...)
	return DisplayContext:provide(display, function(): R...
		return (fn :: any)(table.unpack(args, 1, args.n))
	end)
end

--[[
Returns the reactive `DisplayOverride` source from the active test display context, or `nil` when unset.
]]
function Testing.currentDisplaySource(): Flux.Reactive<DisplayOverride?>?
	return DisplayContext:get()
end

--[[
Reads and returns the current `DisplayOverride` value from the active test display context, or `nil` when unset.
]]
function Testing.currentDisplay(): DisplayOverride?
	const source = DisplayContext:get()
	return if source ~= nil then Flux.read(source) else nil
end

--[[
Enables or disables opt-in live-handle tracking across primitive modules (disabled by default in production).
]]
function Testing.enableTracking(enabled: boolean)
	trackingEnabled = enabled == true
end

--[[
Returns `true` when opt-in test handle tracking is enabled.
]]
function Testing.isTracking(): boolean
	return trackingEnabled
end

--[[
Registers or replaces a module's test seams under `name`.
]]
function Testing.register(name: string, seams: Seams)
	if registry[name] == nil then
		table.insert(order, name)
	end
	registry[name] = seams
end

--[[
Returns `true` if a module has registered seams under `name`.
]]
function Testing.has(name: string): boolean
	return registry[name] ~= nil
end

--[[
Returns the `Seams` table registered under `name`, or errors if none is registered.
]]
function Testing.seam(name: string): Seams
	const seams = registry[name]
	if seams == nil then
		error(`[FluxPrimitives] Testing: no seams registered as {name}`, 2)
	end
	return seams
end

--[[
Creates an opt-in live-handle tracker backed by `Testing.isTracking()` so modules avoid duplicating set/count/reset boilerplate.
]]
function Testing.tracker()
	const active: { [() -> ()]: true } = {}
	return table.freeze({
		track = function(destroy: () -> ())
			if trackingEnabled then
				active[destroy] = true
			end
		end,
		untrack = function(destroy: () -> ())
			active[destroy] = nil
		end,
		count = function(): number
			local n = 0
			for _ in active do
				n += 1
			end
			return n
		end,
		reset = function()
			for destroy in table.clone(active) do
				destroy()
			end
			table.clear(active)
		end,
	})
end

--[[
Calls every registered `reset` callback in reverse registration order so higher-level modules tear down before their dependencies.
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
