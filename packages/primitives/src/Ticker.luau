--!strict
--!optimize 2
--[[
Shared `Flux.Clock.connect` coordinator for continuous animations, pulses, and periodic updates. Keeps a single frame
connection per phase only while active subscribers exist, and skips subscribers whose `options.anchor` is off-screen or
whose `options.active` / `Ticker.active` gate is `false`.

```luau
const stop = Ticker.frame(function(step) spin(step) end, { anchor = frame })
```

[Open Documentation](https://flux.kohl.gg/guide/packages/primitives)
]]

const Flux = require("./Flux")
const Handles = require("./Handles")
const Internal = require("./Internal")
const Testing = require("./Testing")
const Visible = require("./Visible")

const warn: (string) -> () = (warn :: any) or print

--[[
Cleanup function returned by `Ticker` subscription methods; disconnects and unregisters the subscriber idempotently.

[Open Documentation](https://flux.kohl.gg/api/Ticker#stop)
]]
export type Stop = () -> ()

--[[
Subscription options accepted by `Ticker.frame`, `Ticker.render`, and `Ticker.every`.

[Open Documentation](https://flux.kohl.gg/api/Ticker#options)
]]
export type Options = {
	-- Optional `Instance` whose screen visibility gates ticking and whose `Destroying` stops the subscription.
	read anchor: Instance?,
	-- Optional reactive boolean gate pausing ticks while `false` (combined with any enclosing `Ticker.active` context).
	read active: Flux.Reactive<boolean>?,
}

--- @ignore
type Subscriber = {
	fn: (number, number) -> (),
	anchor: Instance?,
	contextActive: Flux.Reactive<boolean>?,
	optionActive: Flux.Reactive<boolean>?,
	activeAllowed: boolean,
	shown: boolean,
	checkedAt: number,
	-- `every` subscribers: the timer state.
	slot: Flux.ClockSlot?,
	elapsed: number?,
	remaining: number?,
	startedAt: number?,
	stopped: boolean?,
	ancestry: any?,
	destroying: (() -> ())?,
	activeWatch: Flux.Node<nil>?,
	geomConns: { any }?,
}

const IS_ROBLOX = game ~= nil
-- Fallback re-read interval when non-signal external state moves an anchor without firing layout signals.
const SHOWN_INTERVAL = 0.25

const Ticker = {}

--[[
Context holding an optional `Flux.Reactive<boolean>` that gates whether subscriptions created inside it tick.
Window and panel callers can provide an open/not-minimized source so hidden or minimized surfaces pause animations
automatically.

[Open Documentation](https://flux.kohl.gg/api/Ticker#active)
]]
Ticker.active = Flux.context(nil :: Flux.Reactive<boolean>?)

--- @ignore
type Phase = {
	signal: "Heartbeat" | "PreRender",
	subscribers: { [Subscriber]: true },
	scratch: { Subscriber },
	count: number,
	disconnect: (() -> ())?,
	-- Seconds of ticks so far, which `now` reports and visibility re-reads are paced by.
	clock: number,
}

const function phase(signal: "Heartbeat" | "PreRender"): Phase
	return { signal = signal, subscribers = {}, scratch = {}, count = 0, disconnect = nil, clock = 0 }
end
const CAN_RENDER = not IS_ROBLOX or game:GetService("RunService"):IsClient()
const heartbeat = phase("Heartbeat")
const render = phase(if CAN_RENDER then "PreRender" else "Heartbeat")
const timerSubscribers: { [Subscriber]: true } = {}
local timerCount = 0

const function noop() end

const function shows(anchor: Instance): boolean
	if not IS_ROBLOX then
		return true
	end
	return if anchor:IsA("GuiObject") then Visible.onScreen(anchor) else Visible.now(anchor)
end

const function evalActive(
	contextActive: Flux.Reactive<boolean>?,
	optionActive: Flux.Reactive<boolean>?,
	trackReads: boolean
): boolean
	if contextActive ~= nil then
		const allowed = if trackReads
			then Flux.read(contextActive)
			else Flux.untrack(function(): boolean
				return Flux.read(contextActive) == true
			end)
		if allowed ~= true then
			return false
		end
	end
	if optionActive ~= nil then
		const allowed = if trackReads
			then Flux.read(optionActive)
			else Flux.untrack(function(): boolean
				return Flux.read(optionActive) == true
			end)
		if allowed ~= true then
			return false
		end
	end
	return true
end

const function subscriberRunnable(subscriber: Subscriber): boolean
	return subscriber.shown and subscriber.activeAllowed
end

const function release(subscriber: Subscriber)
	subscriber.stopped = true
	if subscriber.slot ~= nil then
		subscriber.slot:Destroy()
		subscriber.slot = nil
	end
	subscriber.startedAt = nil
	const ancestry, destroying = subscriber.ancestry, subscriber.destroying
	if ancestry ~= nil then
		ancestry:Disconnect()
		subscriber.ancestry = nil
	end
	if destroying ~= nil then
		subscriber.destroying = nil
		destroying()
	end
	if subscriber.activeWatch ~= nil then
		subscriber.activeWatch:Destroy()
		subscriber.activeWatch = nil
	end
	if subscriber.geomConns ~= nil then
		Internal.disconnectList(subscriber.geomConns)
		subscriber.geomConns = nil
	end
end

const function disconnect(on: Phase)
	const current = on.disconnect
	on.disconnect = nil
	if current ~= nil then
		current()
	end
end

local syncPhase: (on: Phase) -> ()

const function tick(on: Phase, step: number)
	on.clock += step
	const clock = on.clock
	const scratch = on.scratch
	local count = 0
	for subscriber in on.subscribers do
		count += 1
		scratch[count] = subscriber
	end
	local needsSync = false
	for index = 1, count do
		const subscriber = scratch[index]
		scratch[index] = nil :: any
		if on.subscribers[subscriber] == nil then
			continue
		end
		if subscriber.contextActive ~= nil or subscriber.optionActive ~= nil then
			const nextAllowed = evalActive(subscriber.contextActive, subscriber.optionActive, false)
			if nextAllowed ~= subscriber.activeAllowed then
				subscriber.activeAllowed = nextAllowed
				needsSync = true
			end
		end
		if not subscriber.activeAllowed then
			continue
		end
		const anchor = subscriber.anchor
		if anchor ~= nil then
			if clock - subscriber.checkedAt >= SHOWN_INTERVAL then
				const nextShown = shows(anchor)
				if nextShown ~= subscriber.shown then
					subscriber.shown = nextShown
					needsSync = true
				end
				subscriber.checkedAt = clock
			end
			if not subscriber.shown then
				continue
			end
		end
		const ok, err = pcall(subscriber.fn, step, clock)
		if not ok then
			warn(`[FluxPrimitives] Ticker subscriber failed: {err}`)
		end
	end
	if needsSync then
		syncPhase(on)
	end
end

syncPhase = function(on: Phase)
	local anyRunnable = false
	for subscriber in on.subscribers do
		if subscriberRunnable(subscriber) then
			anyRunnable = true
			break
		end
	end
	if anyRunnable then
		if on.disconnect == nil then
			on.disconnect = Flux.Clock.connect(on.signal, function(step: number)
				tick(on, step)
			end)
		end
	else
		disconnect(on)
	end
end

const function watchAnchor(subscriber: Subscriber, refresh: () -> ())
	const conns = subscriber.geomConns
	if conns ~= nil then
		Internal.disconnectList(conns)
	end
	const anchor = subscriber.anchor
	if not IS_ROBLOX or anchor == nil then
		return
	end
	const list = conns or {}
	subscriber.geomConns = list
	if anchor:IsA("GuiObject") then
		Internal.tryConnectProp(anchor, "Visible", refresh, list)
		Internal.tryConnectProp(anchor, "AbsolutePosition", refresh, list)
		Internal.tryConnectProp(anchor, "AbsoluteSize", refresh, list)
		Internal.watchClipAncestors(anchor, nil, list, refresh, function()
			if not subscriber.stopped then
				watchAnchor(subscriber, refresh)
				refresh()
			end
		end, true)
	else
		local current: Instance? = anchor
		while current ~= nil do
			if current:IsA("GuiObject") then
				Internal.tryConnectProp(current, "Visible", refresh, list)
			elseif current:IsA("LayerCollector") then
				Internal.tryConnectProp(current, "Enabled", refresh, list)
			end
			current = current.Parent
		end
	end
end

const function attachWatchers(subscriber: Subscriber, onActiveChange: () -> (), refreshShown: () -> (), stop: () -> ())
	const ctxActive = subscriber.contextActive
	const optActive = subscriber.optionActive
	if (ctxActive ~= nil and type(ctxActive) ~= "boolean") or (optActive ~= nil and type(optActive) ~= "boolean") then
		local firstRun = true
		subscriber.activeWatch = Flux.withOwner(nil, function(): Flux.Node<nil>
			return Flux.effect(function()
				const nextAllowed = evalActive(ctxActive, optActive, true)
				if firstRun then
					firstRun = false
					if nextAllowed == subscriber.activeAllowed then
						return
					end
				end
				if nextAllowed ~= subscriber.activeAllowed then
					subscriber.activeAllowed = nextAllowed
					onActiveChange()
				end
			end)
		end)
	end
	const anchor = subscriber.anchor
	if anchor ~= nil then
		if IS_ROBLOX then
			watchAnchor(subscriber, refreshShown)
		end
		if (anchor :: any).AncestryChanged ~= nil then
			subscriber.ancestry = anchor.AncestryChanged:Connect(function()
				watchAnchor(subscriber, refreshShown)
				refreshShown()
			end)
		end
		subscriber.destroying = Handles.onDestroying(anchor, stop)
	end
	if Flux.getOwner() then
		Flux.cleanup(stop)
	end
end

const function subscribe(on: Phase, fn: (number, number) -> (), options: Options?): Stop
	const anchor = if options ~= nil then options.anchor else nil
	const ctxActive = Ticker.active:get()
	const optActive = if options ~= nil then options.active else nil
	const subscriber: Subscriber = {
		fn = fn,
		anchor = anchor,
		contextActive = ctxActive,
		optionActive = optActive,
		activeAllowed = evalActive(ctxActive, optActive, false),
		shown = if anchor ~= nil then shows(anchor) else true,
		checkedAt = on.clock,
	}
	on.subscribers[subscriber] = true
	on.count += 1
	const function onActiveChange()
		syncPhase(on)
	end
	const function refreshShown()
		if anchor ~= nil and on.subscribers[subscriber] ~= nil then
			subscriber.shown = shows(anchor)
			subscriber.checkedAt = on.clock
			syncPhase(on)
		end
	end
	const function stop()
		-- Once, and not at all after a spec's reset forgot it.
		if on.subscribers[subscriber] == nil then
			return
		end
		on.subscribers[subscriber] = nil
		on.count -= 1
		release(subscriber)
		syncPhase(on)
	end
	attachWatchers(subscriber, onActiveChange, refreshShown, stop)
	syncPhase(on)
	return stop
end

--[[
Calls `fn(step, now)` on `Heartbeat` each frame `options.anchor` is visible and `options.active` / `Ticker.active`
permits (or every frame when `options` is omitted). Returns a `Stop` callback that unregisters on call, on
`anchor.Destroying`, or on active scope teardown. `now` counts the seconds this phase has been ticking.

[Open Documentation](https://flux.kohl.gg/api/Ticker#frame)
]]
function Ticker.frame(fn: (step: number, now: number) -> (), options: Options?): Stop
	return subscribe(heartbeat, fn, options)
end

--[[
Calls `fn(step, now)` on `PreRender` (falling back to `Heartbeat` on servers) each frame `options.anchor` is visible and
`options.active` / `Ticker.active` permits. Intended for camera or pointer-following updates before the frame draws.

[Open Documentation](https://flux.kohl.gg/api/Ticker#render)
]]
function Ticker.render(fn: (step: number, now: number) -> (), options: Options?): Stop
	return subscribe(render, fn, options)
end

const function subscribeEveryTimer(period: number, fn: (now: number) -> (), options: Options?): Stop
	const anchor = if options ~= nil then options.anchor else nil
	const ctxActive = Ticker.active:get()
	const optActive = if options ~= nil then options.active else nil
	const slot = Flux.withOwner(nil, Flux.Clock.slot)
	const subscriber: Subscriber = {
		fn = fn :: any,
		anchor = anchor,
		contextActive = ctxActive,
		optionActive = optActive,
		activeAllowed = evalActive(ctxActive, optActive, false),
		shown = if anchor ~= nil then shows(anchor) else true,
		checkedAt = 0,
		slot = slot,
		elapsed = 0,
		remaining = period,
		startedAt = nil,
		stopped = false,
	}
	timerSubscribers[subscriber] = true
	timerCount += 1

	local syncTimer: () -> ()
	const function onFire()
		if subscriber.stopped or timerSubscribers[subscriber] == nil then
			return
		end
		const now = Flux.Clock.now()
		const startedAt = subscriber.startedAt
		const delta = if startedAt ~= nil then math.max(0, now - startedAt) else 0
		subscriber.startedAt = nil
		if anchor ~= nil then
			subscriber.shown = shows(anchor)
		end
		subscriber.activeAllowed = evalActive(ctxActive, optActive, false)
		if not subscriberRunnable(subscriber) then
			subscriber.remaining = math.max(0, (subscriber.remaining or period) - delta)
			return
		end
		const totalElapsed = (subscriber.elapsed or 0) + delta
		subscriber.elapsed = totalElapsed
		subscriber.remaining = period
		const ok, err = pcall(fn, totalElapsed)
		if not ok then
			warn(`[FluxPrimitives] Ticker subscriber failed: {err}`)
		end
		if not subscriber.stopped and timerSubscribers[subscriber] ~= nil then
			syncTimer()
		end
	end

	syncTimer = function()
		if subscriber.stopped then
			return
		end
		if subscriberRunnable(subscriber) then
			if subscriber.startedAt == nil then
				subscriber.startedAt = Flux.Clock.now()
				const delay = subscriber.remaining or period
				slot:delay(if delay > 0 then delay else period, onFire)
			end
		elseif subscriber.startedAt ~= nil then
			const spent = math.max(0, Flux.Clock.now() - subscriber.startedAt)
			subscriber.elapsed = (subscriber.elapsed or 0) + spent
			subscriber.remaining = math.max(0, (subscriber.remaining or period) - spent)
			subscriber.startedAt = nil
			slot:cancel()
		end
	end

	const function refreshShown()
		if anchor ~= nil and timerSubscribers[subscriber] ~= nil then
			subscriber.shown = shows(anchor)
			syncTimer()
		end
	end
	const function stop()
		if timerSubscribers[subscriber] == nil then
			return
		end
		timerSubscribers[subscriber] = nil
		timerCount -= 1
		release(subscriber)
	end
	attachWatchers(subscriber, syncTimer, refreshShown, stop)
	syncTimer()
	return stop
end

--[[
Calls `fn(now)` every `seconds` while `options.anchor` is visible and `options.active` / `Ticker.active` permits,
starting one period after subscription. Positive finite intervals run on a `Flux.Clock.slot()` timer (zero Heartbeat
overhead while waiting) and pause/resume their remaining duration cleanly; non-positive or `NaN` intervals fall back to
every `Heartbeat`; infinite intervals return a no-op stop without registering a subscriber.

[Open Documentation](https://flux.kohl.gg/api/Ticker#every)
]]
function Ticker.every(seconds: number, fn: (now: number) -> (), options: Options?): Stop
	if math.isnan(seconds) or seconds <= 0 then
		local shownFor = 0
		return subscribe(heartbeat, function(step: number)
			shownFor += step
			fn(shownFor)
		end, options)
	elseif not math.isfinite(seconds) then
		return noop
	end
	return subscribeEveryTimer(seconds, fn, options)
end

Testing.register("Ticker", {
	-- Forgets every subscriber and the frame connection, as `Flux.Clock.reset` drops a manual clock's subscribers.
	reset = function()
		for _, on in { heartbeat, render } do
			for subscriber in on.subscribers do
				release(subscriber)
			end
			table.clear(on.subscribers)
			table.clear(on.scratch)
			on.count = 0
			on.clock = 0
			disconnect(on)
		end
		for subscriber in timerSubscribers do
			release(subscriber)
		end
		table.clear(timerSubscribers)
		timerCount = 0
	end,
	-- How many subscribers there are.
	count = function(): number
		return heartbeat.count + render.count + timerCount
	end,
	-- Whether the clock's frames are listened to.
	connected = function(): boolean
		return heartbeat.disconnect ~= nil or render.disconnect ~= nil
	end,
})

return table.freeze(Ticker)
