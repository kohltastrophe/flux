--!strict
--!optimize 2
--[[
Shared `Flux.Clock.connect` coordinator for continuous animations, pulses, and periodic updates. Keeps a single frame
connection per phase only while active subscribers exist, and skips subscribers whose `anchor` is off-screen or whose
`Ticker.active` context node is `false`.

```luau
const stop = Ticker.frame(frame, function(step) spin(step) end)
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

--- @ignore
type Subscriber = {
	fn: (number, number) -> (),
	anchor: Instance?,
	active: Flux.Node<boolean>?,
	shown: boolean,
	checkedAt: number,
	-- `every` subscribers: the interval and timer state.
	period: number?,
	due: number,
	slot: Flux.ClockSlot?,
	elapsed: number?,
	remaining: number?,
	startedAt: number?,
	stopped: boolean?,
	ancestry: any?,
	destroying: (() -> ())?,
	unlistenActive: (() -> ())?,
	visNode: Flux.Node<boolean>?,
	unlistenVis: (() -> ())?,
	geomConns: { any }?,
}

const IS_ROBLOX = game ~= nil
-- How often a shown anchor's visibility is re-read from inside the tick.
const SHOWN_INTERVAL = 0.25

const Ticker = {}

--[[
Context holding an optional `Flux.Node<boolean>` that gates whether subscriptions created inside it tick.
Window and panel callers can provide an open/not-minimized node so hidden or minimized surfaces pause animations
automatically.

[Open Documentation](https://flux.kohl.gg/api/Ticker#active)
]]
Ticker.active = Flux.context(nil :: Flux.Node<boolean>?)

--- @ignore
type Phase = {
	signal: "Heartbeat" | "PreRender",
	subscribers: { [Subscriber]: true },
	scratch: { Subscriber },
	count: number,
	disconnect: (() -> ())?,
	-- Seconds of ticks so far: the clock `every` schedules against, and visibility re-reads are paced by.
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

const function subscriberRunnable(subscriber: Subscriber): boolean
	if not subscriber.shown then
		return false
	end
	const active = subscriber.active
	return active == nil or active:peek() == true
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
	if subscriber.unlistenActive ~= nil then
		subscriber.unlistenActive()
		subscriber.unlistenActive = nil
	end
	if subscriber.unlistenVis ~= nil then
		subscriber.unlistenVis()
		subscriber.unlistenVis = nil
	end
	if subscriber.visNode ~= nil then
		subscriber.visNode:Destroy()
		subscriber.visNode = nil
	end
	if subscriber.geomConns ~= nil then
		for _, conn in subscriber.geomConns do
			conn:Disconnect()
		end
		table.clear(subscriber.geomConns)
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
		const active = subscriber.active
		if active ~= nil and not active:peek() then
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
		const period = subscriber.period
		local ok, err
		if period ~= nil then
			if clock >= subscriber.due then
				subscriber.due = clock + period
				ok, err = pcall(subscriber.fn, clock, step)
			else
				ok = true
			end
		else
			ok, err = pcall(subscriber.fn, step, clock)
		end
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

const function watchAnchorGeometry(subscriber: Subscriber, refresh: () -> ())
	const conns = subscriber.geomConns
	if conns ~= nil then
		Internal.disconnectList(conns)
	end
	const anchor = subscriber.anchor
	if not IS_ROBLOX or anchor == nil or not anchor:IsA("GuiObject") then
		return
	end
	const list = conns or {}
	subscriber.geomConns = list
	Internal.tryConnectProp(anchor, "AbsolutePosition", refresh, list)
	Internal.tryConnectProp(anchor, "AbsoluteSize", refresh, list)
	Internal.watchClipAncestors(anchor, nil, list, refresh, function()
		if not subscriber.stopped then
			watchAnchorGeometry(subscriber, refresh)
			refresh()
		end
	end, false)
end

const function attachWatchers(subscriber: Subscriber, onActiveChange: () -> (), refreshShown: () -> (), stop: () -> ())
	const activeNode = subscriber.active
	if activeNode ~= nil then
		subscriber.unlistenActive = Flux.withOwner(nil, function()
			return Flux.listen(activeNode, function()
				onActiveChange()
			end)
		end)
	end
	const anchor = subscriber.anchor
	if anchor ~= nil then
		if IS_ROBLOX then
			const visNode = Flux.withOwner(nil, function()
				return Visible.new(anchor)
			end)
			subscriber.visNode = visNode
			subscriber.unlistenVis = Flux.withOwner(nil, function()
				return Flux.listen(visNode, function()
					refreshShown()
				end)
			end)
			watchAnchorGeometry(subscriber, refreshShown)
		end
		if (anchor :: any).AncestryChanged ~= nil then
			subscriber.ancestry = anchor.AncestryChanged:Connect(function()
				watchAnchorGeometry(subscriber, refreshShown)
				refreshShown()
			end)
		end
		subscriber.destroying = Handles.onDestroying(anchor, stop)
	end
	if Flux.getOwner() then
		Flux.cleanup(stop)
	end
end

const function subscribe(on: Phase, anchor: Instance?, fn: (number, number) -> (), period: number?): Stop
	const activeNode = Ticker.active:get()
	const subscriber: Subscriber = {
		fn = fn,
		anchor = anchor,
		active = activeNode,
		shown = if anchor ~= nil then shows(anchor) else true,
		checkedAt = on.clock,
		period = period,
		due = on.clock + (period or 0),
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
Calls `fn(step, now)` on `Heartbeat` each frame `anchor` is visible and `Ticker.active` permits (or every frame when
`anchor` is `nil`). Returns a `Stop` callback that unregisters on call, on `anchor.Destroying`, or on active scope teardown.
`now` counts the seconds this phase has been ticking.

[Open Documentation](https://flux.kohl.gg/api/Ticker#frame)
]]
function Ticker.frame(anchor: Instance?, fn: (step: number, now: number) -> ()): Stop
	return subscribe(heartbeat, anchor, fn)
end

--[[
Calls `fn(step, now)` on `PreRender` (falling back to `Heartbeat` on servers) each frame `anchor` is visible and
`Ticker.active` permits. Intended for camera or pointer-following updates before the frame draws.

[Open Documentation](https://flux.kohl.gg/api/Ticker#render)
]]
function Ticker.render(anchor: Instance?, fn: (step: number, now: number) -> ()): Stop
	return subscribe(render, anchor, fn)
end

const function subscribeEveryTimer(anchor: Instance?, period: number, fn: (now: number) -> ()): Stop
	const activeNode = Ticker.active:get()
	const slot = Flux.withOwner(nil, Flux.Clock.slot)
	const subscriber: Subscriber = {
		fn = fn :: any,
		anchor = anchor,
		active = activeNode,
		shown = if anchor ~= nil then shows(anchor) else true,
		checkedAt = 0,
		period = period,
		due = 0,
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
Calls `fn(now)` every `seconds` while `anchor` is visible and `Ticker.active` permits, starting one period after
subscription. Positive finite intervals run on a `Flux.Clock.slot()` timer (zero Heartbeat overhead while waiting) and
pause/resume their remaining duration cleanly; non-positive or `NaN` intervals fall back to every `Heartbeat`; infinite
intervals return a no-op stop without registering a subscriber. `now` counts the seconds `anchor` has been visible since
you subscribed.

[Open Documentation](https://flux.kohl.gg/api/Ticker#every)
]]
function Ticker.every(anchor: Instance?, seconds: number, fn: (now: number) -> ()): Stop
	if math.isnan(seconds) or seconds <= 0 then
		return subscribe(heartbeat, anchor, fn :: any, 0)
	elseif not math.isfinite(seconds) then
		return noop
	end
	return subscribeEveryTimer(anchor, seconds, fn)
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
