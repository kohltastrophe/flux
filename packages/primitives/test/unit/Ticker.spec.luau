--!nonstrict
local Helpers
if game ~= nil then
	Helpers =
		require(game:GetService("ReplicatedStorage"):WaitForChild("FluxPrimitives.unit"):WaitForChild("Helpers")) :: any
else
	Helpers = require("./Helpers")
end
const Testing = Helpers.Testing

const Flux = Helpers.Flux
const Ticker = Helpers.FluxPrimitives.Ticker
const expect = Helpers.expect
const ctest = Helpers.ctest
const test = Helpers.test

const function tick(seconds: number)
	Helpers.advance(seconds, seconds)
end

test("ticker · frame and interval subscriptions tick, and stop with their scope", function()
	local frames, seconds = 0, 0
	const scope = Flux.scope(function()
		Ticker.frame(function(step)
			frames += step
		end)
		Ticker.every(1, function()
			seconds += 1
		end)
	end)
	expect(Testing.seam("Ticker").count() == 2, "both are registered")
	tick(0.5)
	tick(0.5)
	expect(math.abs(frames - 1) < 1e-6, "a frame subscriber sees every step")
	expect(seconds == 1, "an interval subscriber fires once its period has passed")
	tick(0.4)
	expect(seconds == 1, "and not before the next one")
	tick(0.6)
	expect(seconds == 2, "then again")
	scope:Destroy()
	expect(Testing.seam("Ticker").count() == 0, "the scope takes both with it")
	tick(1)
	expect(seconds == 2, "and nothing ticks afterwards")
end)

test("ticker · stop ends a subscription, once", function()
	local calls = 0
	const stop = Ticker.frame(function()
		calls += 1
	end)
	tick(1 / 60)
	stop()
	stop()
	tick(1 / 60)
	expect(calls == 1, "stopped after one tick")
	expect(Testing.seam("Ticker").count() == 0, "and forgotten")
end)

test("ticker · the active context and options.active pause subscriptions reactively", function()
	const active = Flux.signal(false)
	local calls = 0
	const stop = Ticker.active:provide(active, function()
		return Ticker.frame(function()
			calls += 1
		end)
	end)
	tick(1 / 60)
	expect(calls == 0, "paused while the context says false")
	active:set(true)
	Flux.flush()
	tick(1 / 60)
	expect(calls == 1, "and running once it says true")
	local outside = 0
	const stopOutside = Ticker.frame(function()
		outside += 1
	end)
	active:set(false)
	Flux.flush()
	tick(1 / 60)
	expect(calls == 1 and outside == 1, "a subscriber made outside the context is not paused by it")
	stop()
	stopOutside()

	-- Per-subscription options.active works independently and combines with Ticker.active context.
	const optGate = Flux.signal(false)
	const ctxGate = Flux.signal(true)
	local gatedFrames, gatedEvery = 0, 0
	const stopOptFrame = Ticker.active:provide(ctxGate, function()
		return Ticker.frame(function()
			gatedFrames += 1
		end, { active = optGate })
	end)
	const stopOptEvery = Ticker.every(0.5, function()
		gatedEvery += 1
	end, {
		active = function()
			return optGate:get()
		end,
	})
	tick(0.6)
	expect.eq(gatedFrames, 0, "options.active = false pauses frame subscriber")
	expect.eq(gatedEvery, 0, "options.active getter = false pauses every subscriber")

	optGate:set(true)
	Flux.flush()
	tick(0.6)
	expect.eq(gatedFrames, 1, "options.active = true resumes frame subscriber")
	expect.eq(gatedEvery, 1, "options.active = true resumes every subscriber")

	ctxGate:set(false)
	Flux.flush()
	tick(0.6)
	expect.eq(gatedFrames, 1, "enclosing Ticker.active = false still pauses subscriber when options.active is true")

	stopOptFrame()
	stopOptEvery()
end)

test("ticker · a subscriber may stop another mid-tick", function()
	local stopSecond
	const first = Ticker.frame(function()
		if stopSecond then
			stopSecond()
		end
	end)
	local secondCalls = 0
	stopSecond = Ticker.frame(function()
		secondCalls += 1
	end)
	tick(1 / 60)
	tick(1 / 60)
	expect(secondCalls <= 1, "the stopped one is not called again")
	first()
	expect(Testing.seam("Ticker").count() == 0, "nothing is left")
end)

test("ticker · the clock is listened to only while there are subscribers", function()
	const stop = Ticker.frame(function() end)
	expect(Testing.seam("Ticker").connected(), "a frame connection while there are subscribers")
	stop()
	expect(Testing.seam("Ticker").connected() == false, "and none once the last subscriber stops")
end)

test("ticker · a reset forgets every subscriber, and the next one ticks again", function()
	local calls = 0
	const stop = Ticker.frame(function()
		calls += 1
	end)
	Testing.seam("Ticker").reset()
	Helpers.Clock.reset()
	expect(Testing.seam("Ticker").count() == 0 and not Testing.seam("Ticker").connected(), "nothing is left")
	stop()
	expect(Testing.seam("Ticker").count() == 0, "a forgotten subscriber's stop does nothing")
	local again = 0
	const stopAgain = Ticker.frame(function()
		again += 1
	end)
	tick(1 / 60)
	expect(calls == 0 and again == 1, "only the new subscriber ticks")
	stopAgain()
end)

test("ticker · render subscriptions, anchored checks, and error isolation work cleanly", function()
	local rendered = 0
	const stopRender = Ticker.render(function(step)
		rendered += step
	end)
	tick(1 / 60)
	expect(rendered > 0, "render ticks on RenderStepped")
	stopRender()

	const anchor = Helpers.fakeElement(0, 0, 10, 10, { "AncestryChanged" })
	local anchoredCalls = 0
	const stopAnchor = Ticker.frame(function()
		anchoredCalls += 1
	end, { anchor = anchor :: any })
	tick(0.3)
	anchor.AncestryChanged:Fire()
	tick(0.05)
	expect.eq(anchoredCalls, 2, "anchored ticks past SHOWN_INTERVAL and refreshes on AncestryChanged")
	anchor.Destroying:Fire()
	expect.eq(Testing.seam("Ticker").count(), 0, "anchor.Destroying stops subscription")
	stopAnchor()

	-- Failing callbacks warn without stopping sibling subscribers or throwing to caller.
	local survived = 0
	const stopErr1 = Ticker.frame(function()
		error("boom-frame", 0)
	end)
	const stopErr2 = Ticker.every(0.01, function()
		error("boom-every", 0)
	end)
	const stopOk = Ticker.frame(function()
		survived += 1
	end)
	tick(0.02)
	expect.eq(survived, 1)
	stopErr1()
	stopErr2()
	stopOk()
end)

ctest("ticker · pauses when clipped off-screen in a ScrollingFrame and ticks when window is zero", function()
	const mounted = Helpers.mount(function(gui)
		const scroller = Flux.new "ScrollingFrame" {
			Size = UDim2.fromOffset(0, 0),
			CanvasSize = UDim2.fromOffset(0, 500),
			ScrollBarThickness = 0,
			BorderSizePixel = 0,
			BackgroundTransparency = 1,
			Parent = gui,
		} :: ScrollingFrame
		const offCanvasAnchor = Flux.new "Frame" {
			Position = UDim2.fromOffset(0, 200),
			Size = UDim2.fromOffset(40, 20),
			BackgroundTransparency = 1,
			Parent = scroller,
		} :: Frame
		return { scroller = scroller, offCanvasAnchor = offCanvasAnchor }
	end, { name = "FluxPrimitives.TickerScrollSpec" })
	const scroller = mounted.built.scroller
	const offCanvasAnchor = mounted.built.offCanvasAnchor

	local zeroCalls = 0
	const stopZero = Ticker.frame(function()
		zeroCalls += 1
	end, { anchor = offCanvasAnchor })
	expect.eq(scroller.AbsoluteWindowSize, Vector2.zero, "starts with zero AbsoluteWindowSize")
	tick(1 / 60)
	expect(zeroCalls == 1, "does not suppress initial ticks while AbsoluteWindowSize is Vector2.zero")
	tick(0.3)
	expect(zeroCalls == 2, "still ticks past SHOWN_INTERVAL while AbsoluteWindowSize is Vector2.zero")
	stopZero()

	scroller.Size = UDim2.fromOffset(200, 100)
	const anchor = Instance.new("Frame")
	anchor.Position = UDim2.fromOffset(0, 10)
	anchor.Size = UDim2.fromOffset(100, 20)
	anchor.Parent = scroller
	Helpers.frames(1)

	local calls = 0
	const stop = Ticker.frame(function()
		calls += 1
	end, { anchor = anchor })
	tick(1 / 60)
	expect(calls == 1, "ticks while visible inside ScrollingFrame")

	scroller.CanvasPosition = Vector2.new(0, 250)
	Helpers.frames(1)
	tick(0.3)
	const pausedAt = calls
	tick(0.3)
	tick(1 / 60)
	expect.eq(calls, pausedAt, "pauses once clipped off-screen past SHOWN_INTERVAL")

	scroller.CanvasPosition = Vector2.zero
	Helpers.frames(1)
	tick(0.3)
	expect(calls > pausedAt, "resumes ticking once scrolled back into view")

	stop()
end)

test("ticker · auto-disconnects while all subscribers are paused and resets clock", function()
	Testing.seam("Ticker").reset()
	const active = Flux.signal(true)
	local frames = 0
	local everyCalls = 0
	const scope = Flux.scope(function()
		Ticker.active:provide(active, function()
			Ticker.frame(function()
				frames += 1
			end)
			Ticker.every(0 / 0, function()
				everyCalls += 1
			end)
			Ticker.every(-1, function()
				everyCalls += 1
			end)
		end)
	end)
	expect.eq(Testing.seam("Ticker").connected(), true)
	tick(0.05)
	expect.eq(frames, 1)
	expect.eq(everyCalls, 2)

	active:set(false)
	Flux.flush()
	expect.eq(Testing.seam("Ticker").connected(), false, "clock disconnects when all subscribers pause")

	tick(0.1)
	expect.eq(frames, 1, "paused subscriber receives no ticks while disconnected")

	active:set(true)
	Flux.flush()
	expect.eq(Testing.seam("Ticker").connected(), true, "clock reconnects when subscriber resumes")
	tick(0.05)
	expect.eq(frames, 2)

	scope:Destroy()
	expect.eq(Testing.seam("Ticker").connected(), false)

	-- Advance clock then reset, ensuring future every() starts at clock = 0.
	const stopClock = Ticker.frame(function() end)
	tick(5)
	stopClock()
	Testing.seam("Ticker").reset()
	local firstAt: number? = nil
	const stopEvery = Ticker.every(1, function(now)
		firstAt = now
	end)
	tick(0.4)
	expect.eq(firstAt, nil, "reset clock prevents stale due times from firing early")
	tick(0.6)
	expect.eq(math.abs((firstAt or 0) - 1) < 1e-6, true)
	stopEvery()
end)

test("ticker · every with no interval still counts from its own subscription", function()
	Testing.seam("Ticker").reset()
	const stopEarlier = Ticker.frame(function() end)
	tick(5)
	const seen = {}
	const stop = Ticker.every(0, function(now)
		table.insert(seen, now)
	end)
	tick(0.25)
	tick(0.5)
	expect.eq(seen, { 0.25, 0.75 })
	stop()
	stopEarlier()
end)

test("ticker · every uses Clock.slot timers (no Heartbeat loop) and pauses/resumes remaining time", function()
	Testing.seam("Ticker").reset()
	const active = Flux.signal(true)
	local calls = 0
	local lastNow = 0
	const stop = Ticker.active:provide(active, function()
		return Ticker.every(2, function(now)
			calls += 1
			lastNow = now
		end)
	end)
	expect.eq(Testing.seam("Ticker").count(), 1, "timer subscriber is counted")
	expect.eq(
		Testing.seam("Ticker").connected(),
		false,
		"positive finite Ticker.every does not attach a 60 Hz Heartbeat"
	)

	tick(0.75)
	expect.eq(calls, 0, "does not fire before 2s period")
	active:set(false)
	Flux.flush()
	tick(5)
	expect.eq(calls, 0, "paused while active is false")

	active:set(true)
	Flux.flush()
	tick(1.0)
	expect.eq(calls, 0, "1.25s remaining after 0.75s prior elapsed")
	tick(0.25)
	expect.eq(calls, 1, "fires right when remaining 1.25s elapses")
	expect(math.abs(lastNow - 2) < 1e-5, `accumulated active elapsed should be ~2, got {lastNow}`)

	const stopInf = Ticker.every(math.huge, function()
		calls += 100
	end)
	expect.eq(Testing.seam("Ticker").connected(), false, "infinite period never connects Heartbeat")
	tick(10)
	expect(calls < 100, "infinite period never fires")

	stopInf()
	stop()
	expect.eq(Testing.seam("Ticker").count(), 0)
end)

test("ticker · math.huge early returns noop and render ticks on PreRender", function()
	Testing.seam("Ticker").reset()
	const noopStop = Ticker.every(math.huge, function() end)
	expect.eq(Testing.seam("Ticker").count(), 0, "math.huge returns noop without registering subscriber")
	noopStop()

	local renderCalls = 0
	const stopRender = Ticker.render(function()
		renderCalls += 1
	end)
	tick(1 / 60)
	expect(renderCalls >= 1, "Ticker.render runs on frame step")
	stopRender()
	Testing.seam("Ticker").reset()
end)

ctest("ticker · ClipsDescendants toggle on ancestor pauses and resumes anchored Ticker", function()
	Testing.seam("Ticker").reset()
	const gui = Helpers.screen("FluxPrimitives.TickerClipSpec")
	const parent = Instance.new("Frame")
	parent.Size = UDim2.fromOffset(50, 50)
	parent.ClipsDescendants = false
	parent.Parent = gui
	const anchor = Instance.new("Frame")
	anchor.Position = UDim2.fromOffset(100, 100)
	anchor.Size = UDim2.fromOffset(40, 40)
	anchor.Parent = parent
	Helpers.frames(1)

	local hits = 0
	const stopAnchor = Ticker.frame(function()
		hits += 1
	end, { anchor = anchor })
	tick(1 / 60)
	expect.eq(hits, 1, "ticks while parent ClipsDescendants is false")

	parent.ClipsDescendants = true
	Helpers.frames(1)
	expect.eq(Testing.seam("Ticker").connected(), false, "enabling ClipsDescendants disconnects clipped anchor")
	const pausedHits = hits
	tick(1 / 60)
	expect.eq(hits, pausedHits, "enabling ClipsDescendants on ancestor pauses clipped anchor")

	parent.ClipsDescendants = false
	Helpers.frames(1)
	expect.eq(Testing.seam("Ticker").connected(), true, "disabling ClipsDescendants reconnects anchor")
	const beforeResume = hits
	tick(1 / 60)
	expect.eq(hits, beforeResume + 1, "disabling ClipsDescendants resumes anchor")

	stopAnchor()
	gui:Destroy()
	Testing.seam("Ticker").reset()
end)

test("ticker · isolates throwing frame and every callbacks", function()
	Testing.seam("Ticker").reset()
	local goodCalls = 0
	const s1 = Ticker.frame(function()
		error("frame boom", 0)
	end)
	const s2 = Ticker.frame(function()
		goodCalls += 1
	end)
	const s3 = Ticker.every(0, function()
		error("every boom", 0)
	end)
	tick(1 / 60)
	expect.eq(goodCalls, 1, "throwing subscriber does not prevent sibling subscriber from ticking")
	s1()
	s2()
	s3()
	Testing.seam("Ticker").reset()
end)
