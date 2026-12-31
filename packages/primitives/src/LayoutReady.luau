--!strict
--!optimize 2
--[[
Holds a newly mounted surface hidden until its first layout settles (including nested automatic sizes and layouts),
preventing single-frame flicker before bounds stabilize. `LayoutReady.reveal` returns a reactive boolean node driven by
`open` and layout stability, while `LayoutReady.new` invokes a one-shot callback.

```luau
const ready = LayoutReady.reveal(panel, open) -- pair with GroupTransparency / offscreen if AutomaticSize pauses on Visible=false
LayoutReady.new(frame, function() ready:set(true) end) -- one-shot form
```

Waits time out after `options.timeout` seconds (default `0.5` on `Flux.Clock`) so zero-size layers or edit-mode plugins
still appear. External async readiness gates (such as font loading) can register via `LayoutReady.registerGate` or pass
`options.waitFor`; both remain bounded by `timeout`.

[Open Documentation](https://flux.kohl.gg/guide/packages/primitives)
]]

const Flux = require("./Flux")
const Handles = require("./Handles")
const Testing = require("./Testing")

const IS_ROBLOX = game ~= nil
const TIMEOUT = 0.5

--[[
Configuration passed to `LayoutReady.new` and `LayoutReady.reveal`.

[Open Documentation](https://flux.kohl.gg/api/LayoutReady#options)
]]
export type Options = {
	--[[
	Runs every frame before layout metrics are read, for surfaces that size themselves from measurements.

	[Open Documentation](https://flux.kohl.gg/api/LayoutReady#options)
	]]
	measure: (() -> ())?,
	--[[
	Maximum seconds before revealing anyway (defaults to `0.5`).

	[Open Documentation](https://flux.kohl.gg/api/LayoutReady#options)
	]]
	timeout: number?,
	--[[
	Consecutive frames layout metrics must stay unchanged before revealing (defaults to `2`). Pass `0` to reveal on the
	first `PreRender` after `measure`.

	[Open Documentation](https://flux.kohl.gg/api/LayoutReady#options)
	]]
	stable: number?,
	--[[
	Per-call readiness predicate; waits while it returns `true`, bounded by `timeout`.

	[Open Documentation](https://flux.kohl.gg/api/LayoutReady#options)
	]]
	waitFor: (() -> boolean)?,
}

const gates: { [() -> boolean]: number } = {}
const activeStops = Testing.tracker()

const function anyGatePending(waitFor: (() -> boolean)?): boolean
	if waitFor ~= nil and waitFor() then
		return true
	end
	for gate in gates do
		if gate() then
			return true
		end
	end
	return false
end

const function layoutReady(element: GuiObject, onReady: () -> (), options: Options?): () -> ()
	const waitFor = if options then options.waitFor else nil
	const timeout = if options and options.timeout then options.timeout else TIMEOUT
	if not IS_ROBLOX and not anyGatePending(waitFor) then
		onReady()
		return function() end
	end

	local stopped = false
	const disconnects: { () -> () } = {}
	const watched: { [Instance]: Vector2 } = {}
	const timerSlot = Flux.withOwner(nil, function()
		return Flux.Clock.slot()
	end)

	const function stop()
		if stopped then
			return
		end
		stopped = true
		activeStops.untrack(stop)
		timerSlot:cancel()
		for _, disconnect in disconnects do
			disconnect()
		end
		table.clear(disconnects)
		table.clear(watched)
	end

	const function ready()
		if stopped then
			return
		end
		stop()
		onReady()
		Flux.flush()
	end

	if not IS_ROBLOX then
		table.insert(
			disconnects,
			Flux.Clock.connect("Heartbeat", function()
				if not stopped and not anyGatePending(waitFor) then
					ready()
				end
			end)
		)
	else
		const measure = if options then options.measure else nil
		const need = if options and options.stable then options.stable else 2
		local stable = 0
		local previousSize: Vector2? = nil
		local previousPosition: Vector2? = nil
		local previousView: Vector2? = nil

		const function track(connection: RBXScriptConnection)
			table.insert(disconnects, function()
				connection:Disconnect()
			end)
		end

		const function watch(child: Instance)
			if
				child:IsA("UIGridStyleLayout")
				or (child:IsA("GuiObject") and child.AutomaticSize ~= Enum.AutomaticSize.None)
			then
				watched[child] = Vector2.new(-1, -1)
				stable = 0
			end
		end
		watch(element)
		for _, child in element:GetDescendants() do
			watch(child)
		end

		track(element.DescendantAdded:Connect(watch))
		track(element.DescendantRemoving:Connect(function(child: Instance)
			watched[child] = nil
			stable = 0
		end))
		table.insert(disconnects, Handles.onDestroying(element, stop))

		-- A server (the Open Cloud runner) never renders, so it steps on the Heartbeat.
		const RunService = game:GetService("RunService")
		-- layout frame: the layout is read on the engine's frames, which a manual clock can't stand in for.
		track((if RunService:IsClient() then RunService.PreRender else RunService.Heartbeat):Connect(function()
			if stopped then
				return
			end
			if measure then
				measure()
			end
			Flux.flush()
			-- The flush can run what stops this wait (`reveal`'s `open` turned false meanwhile).
			if stopped then
				return
			end
			const pending = anyGatePending(waitFor)
			if need <= 0 then
				if not pending then
					ready()
				end
				return
			end
			const collector = element:FindFirstAncestorWhichIsA("LayerCollector")
			const view = if collector then (collector :: LayerCollector).AbsoluteSize else Vector2.zero
			const size, position = element.AbsoluteSize, element.AbsolutePosition
			local same = size == previousSize and position == previousPosition and view == previousView
			local hasWatchedLayout = false
			local watchedPositiveX, watchedPositiveY = false, false
			for child, previous in watched do
				if child:IsA("UIGridStyleLayout") then
					hasWatchedLayout = true
				end
				const current = if child:IsA("UIGridStyleLayout")
					then child.AbsoluteContentSize
					else (child :: GuiObject).AbsoluteSize
				if current.X > 0 then
					watchedPositiveX = true
				end
				if current.Y > 0 then
					watchedPositiveY = true
				end
				if current ~= previous then
					same = false
					watched[child] = current
				end
			end
			previousSize, previousPosition, previousView = size, position, view
			if pending then
				same = false
			end
			const autoMode = element.AutomaticSize
			const emptyAutoX = (
				autoMode == Enum.AutomaticSize.X
				or autoMode == Enum.AutomaticSize.XY
				or hasWatchedLayout
			) and not watchedPositiveX
			const emptyAutoY = (
				autoMode == Enum.AutomaticSize.Y
				or autoMode == Enum.AutomaticSize.XY
				or hasWatchedLayout
			) and not watchedPositiveY
			const sizeValid = (size.X > 0 or emptyAutoX) and (size.Y > 0 or emptyAutoY)
			stable = if same and sizeValid and view.X > 0 and view.Y > 0 then stable + 1 else 0
			if stable >= need then
				ready()
			end
		end))
	end

	activeStops.track(stop)
	timerSlot:delay(timeout, function()
		if not stopped then
			ready()
		end
	end)
	if Flux.getOwner() ~= nil then
		Flux.cleanup(stop)
	end
	return stop
end

const LayoutReady = {}

--[[
Registers a global readiness gate (`isPending()` returning `true` holds layouts until `false` or `timeout`), returning
the unregister callback (automatically cleaned up with the caller's scope if present).

[Open Documentation](https://flux.kohl.gg/api/LayoutReady#registergate)
]]
function LayoutReady.registerGate(isPending: () -> boolean): () -> ()
	gates[isPending] = (gates[isPending] or 0) + 1
	local active = true
	const function unregister()
		if active then
			active = false
			const remaining = (gates[isPending] or 1) - 1
			gates[isPending] = if remaining > 0 then remaining else nil
		end
	end
	if Flux.getOwner() ~= nil then
		Flux.cleanup(unregister)
	end
	return unregister
end

--[[
Returns a caller-owned boolean node that becomes `true` once `open` is `true` (defaulting to `true` when omitted) and
`element`'s layout settles, resetting to `false` whenever `open` turns `false`.

[Open Documentation](https://flux.kohl.gg/api/LayoutReady#reveal)
]]
function LayoutReady.reveal(element: GuiObject, open: Flux.Reactive<boolean>?, options: Options?): Flux.Node<boolean>
	const ready = Flux.signal(false)
	const watch = Flux.effect(function()
		ready:set(false)
		if open == nil or Flux.read(open) then
			layoutReady(element, function()
				ready:set(true)
			end, options)
		end
	end)
	ready:onDestroy(function()
		watch:Destroy()
	end)
	return ready
end

const function reset()
	table.clear(gates)
	activeStops.reset()
end

--[[
Waits for `element`'s first layout to settle and invokes `onReady` once, returning a stop handle (also registered on the
caller's scope if present).

[Open Documentation](https://flux.kohl.gg/api/LayoutReady#new)
]]
LayoutReady.new = layoutReady

Testing.register("LayoutReady", {
	reset = reset,
	tracked = activeStops.count,
})

return table.freeze(LayoutReady)
