--!nonstrict
-- Flux.Clock on a manual clock (always, headless; switched on per test in Studio), and the Compat shims built on it.
const env = if game ~= nil
	then require(game:GetService("ReplicatedStorage"):WaitForChild("Flux.lib"):WaitForChild("env")) :: any
	else require("../lib/env") :: any
const Flux, Compat, sert, IS_ROBLOX = env.Flux, env.Compat, env.sert, env.IS_ROBLOX

const test = sert.test
const rtest = sert.test.roblox
const expect = sert
const eq = sert.eq
const near = sert.near
const fails = sert.throws

const Clock = Flux.Clock

-- Runs `fn` on a clean manual clock, then drops what it left pending (and, in Studio, turns manual back off).
const function manual(fn: () -> ())
	const wasManual = Clock.isManual()
	Clock.manual(true)
	Clock.reset()
	const ok, err = pcall(fn)
	Clock.reset()
	Compat.setWarnHook(nil)
	if not wasManual then
		Clock.manual(false)
	end
	if not ok then
		error(err, 0)
	end
end

test("clock · delays fire in deadline order, ties in the order they were scheduled", function()
	manual(function()
		const order = {}
		Clock.delay(0.2, function(name)
			table.insert(order, name)
		end, "late")
		Clock.delay(0.1, function(name)
			table.insert(order, name)
		end, "first")
		Clock.delay(0.1, function(name)
			table.insert(order, name)
		end, "second")
		Clock.step(0.05)
		eq(order, {}, "nothing is due yet")
		Clock.step(0.25)
		eq(order, { "first", "second", "late" }, "earliest deadline first, then scheduling order")

		table.clear(order)
		const start, later = Clock.now(), 0.1 + 5e-10
		Clock.delay(later, table.insert, order, "later")
		Clock.delay(0.1, table.insert, order, "earlier")
		Clock.step(0.2, 0.2)
		const expected = if start + later == start + 0.1 then { "later", "earlier" } else { "earlier", "later" }
		eq(order, expected, "distinct sub-nanosecond deadlines retain their numerical order")
	end)
end)

test("clock · a zero delay scheduled by a firing timer waits for the next frame", function()
	manual(function()
		const order = {}
		Clock.delay(0, function()
			table.insert(order, "outer")
			Clock.delay(0, function()
				table.insert(order, "inner")
			end)
		end)
		Clock.step(0)
		eq(order, { "outer" }, "the inner timer is not run in the same frame")
		Clock.step(0)
		eq(order, { "outer", "inner" }, "it runs on the next frame")
	end)
end)

test("clock · step splits into frames of at most `frame` seconds and lands exactly", function()
	manual(function()
		const start = Clock.now()
		const dts = {}
		Clock.connect("Heartbeat", function(dt)
			table.insert(dts, dt)
		end)
		Clock.step(0.05, 0.02)
		eq(#dts, 3, "two full frames and a partial one")
		near(dts[1], 0.02, 1e-12)
		near(dts[2], 0.02, 1e-12)
		near(dts[3], 0.01, 1e-12)
		eq(Clock.now(), start + 0.05, "now lands on start + seconds")
		table.clear(dts)
		const secondStart = Clock.now()
		Clock.step(1)
		eq(#dts, 60, "the default frame is 1/60 s")
		eq(Clock.now(), secondStart + 1)

		local fired = false
		Clock.delay(0.3, function()
			fired = true
		end)
		Clock.step(0.1)
		Clock.step(0.2)
		expect(fired, "0.1 + 0.2 reaches a 0.3 s deadline despite float rounding")
	end)
end)

test("clock · wait yields until a step passes the deadline and returns the time waited", function()
	manual(function()
		local waited
		const thread = coroutine.create(function()
			waited = Clock.wait(0.5)
		end)
		coroutine.resume(thread)
		Clock.step(0.4)
		eq(waited, nil, "still waiting at 0.4 s")
		Clock.step(0.1)
		near(waited, 0.5, 1e-9, "resumed with the time waited")

		local frames = 0
		coroutine.resume(coroutine.create(function()
			Clock.wait()
			frames += 1
		end))
		Clock.step(1 / 60)
		eq(frames, 1, "a bare wait resumes on the next frame")
	end)
end)

if not IS_ROBLOX then
	test("clock · wait outside a coroutine errors headless", function()
		-- sert runs every test on a coroutine of its own, so the wait goes through a C call boundary (a gsub
		-- callback), where the running thread cannot yield.
		fails(function()
			string.gsub("x", "x", function()
				Clock.wait(1)
			end)
		end, "yieldable coroutine")
	end)
end

test("clock · cancel stops a delay, a deferred call and a wait", function()
	manual(function()
		const ran = {}
		const delayed = Clock.delay(0.1, function()
			table.insert(ran, "delay")
		end)
		const deferred = Clock.defer(function()
			table.insert(ran, "defer")
		end)
		const waiting = coroutine.create(function()
			Clock.wait(0.1)
			table.insert(ran, "wait")
		end)
		coroutine.resume(waiting)
		const selfThread = coroutine.create(function()
			const me = coroutine.running()
			Clock.delay(0.1, me)
			Clock.defer(me)
			Clock.cancel(me)
			coroutine.yield()
			table.insert(ran, "self")
		end)
		const ok, err = coroutine.resume(selfThread)
		expect(ok, err)
		Clock.cancel(delayed)
		Clock.cancel(deferred)
		Clock.cancel(waiting)
		if not IS_ROBLOX then
			eq(coroutine.status(waiting), "dead", "cancelled suspended thread is closed")
		end
		Clock.step(0.2)
		eq(ran, {}, "nothing cancelled runs")
		if not IS_ROBLOX then
			coroutine.close(selfThread)
		end
	end)
end)

test("clock · canceled defers do not consume the drain budget", function()
	manual(function()
		const slot = Clock.slot()
		local last = 0
		const function tick(i)
			last = i
		end
		for i = 1, 10001 do
			slot:defer(tick, i)
		end
		Clock.drain()
		eq(last, 10001, "the last replacement runs")
	end)
end)

test("clock · cancellation releases packed arguments before drain or deadline", function()
	const collect = if IS_ROBLOX then nil else (_G :: any).collectgarbage
	if collect == nil or not pcall(collect, "collect") then
		return
	end
	manual(function()
		const weak = setmetatable({}, { __mode = "v" })
		const function cancelBoth()
			const payload = {}
			weak[1] = payload
			Clock.cancel(Clock.defer(function() end, payload))
			Clock.cancel(Clock.delay(3600, function() end, payload))
		end
		cancelBoth()
		collect("collect")
		expect(weak[1] == nil, "no queue or timer retains the canceled payload")
	end)
end)

test("clock · defer queues until drain, in order, including work deferred while draining", function()
	manual(function()
		const order = {}
		Clock.defer(function(name)
			table.insert(order, name)
			Clock.defer(function()
				table.insert(order, "nested")
			end)
		end, "a")
		Clock.defer(function()
			table.insert(order, "b")
		end)
		eq(order, {}, "deferred work waits")
		Clock.drain()
		eq(order, { "a", "b", "nested" }, "FIFO, then what was deferred meanwhile")

		const function forever()
			Clock.defer(forever)
		end
		Clock.defer(forever)
		fails(Clock.drain, "did not settle")
		Clock.drain() -- the runaway queue was dropped
	end)
end)

test("clock · a frame runs render subscribers, then Flux's step and flush, then heartbeat", function()
	manual(function()
		const order = {}
		const value = Flux.signal(0)
		const scope = Flux.scope(function()
			Flux.effect(function()
				if value() > 0 then
					table.insert(order, "flush")
				end
			end)
		end)
		Flux.flush()
		Clock.connect("Heartbeat", function()
			table.insert(order, "heartbeat")
		end)
		const disconnectPostSim = Clock.connect("PostSimulation", function()
			table.insert(order, "postsim")
		end)
		Clock.delay(0, function()
			table.insert(order, "timer")
			Clock.defer(function()
				table.insert(order, "timer-defer")
			end)
		end)
		Clock.connect("PreRender", function()
			table.insert(order, "prerender")
			Clock.defer(function()
				table.insert(order, "render-defer")
			end)
			value:set(value:get() + 1)
		end)
		const disconnect = Clock.connect("RenderStepped", function()
			table.insert(order, "renderstepped")
		end)
		Clock.step(1 / 60)
		eq(
			order,
			{ "timer", "timer-defer", "prerender", "renderstepped", "render-defer", "flush", "postsim", "heartbeat" }
		)
		disconnect()
		disconnectPostSim()
		table.clear(order)
		Clock.step(1 / 60)
		eq(order, { "prerender", "render-defer", "flush", "heartbeat" }, "a disconnected subscriber stops")
		fails(function()
			Clock.connect("Stepped" :: any, function() end)
		end, "unknown phase")
		scope:Destroy()
	end)
end)

test("clock · reset drops pending work and subscribers but never moves time back", function()
	manual(function()
		local ran = false
		Clock.delay(0.1, function()
			ran = true
		end)
		Clock.defer(function()
			ran = true
		end)
		Clock.connect("Heartbeat", function()
			ran = true
		end)
		Clock.step(0.05)
		ran = false
		const before = Clock.now()
		Clock.reset()
		eq(Clock.now(), before, "now is untouched")
		Clock.step(1)
		Clock.drain()
		expect(not ran, "nothing pending survives a reset")
	end)
end)

test("clock · wall time starts at 2026-01-01T00:00:00Z and moves with now", function()
	manual(function()
		eq(Clock.wall() - Clock.now(), 1767225600)
		const wall = Clock.wall()
		Clock.step(2)
		near(Clock.wall() - wall, 2, 1e-6)
	end)
end)

test("compat · UDim offsets truncate toward zero like the engine's int32", function()
	const sum = Compat.UDim.new(0, 1.7) + Compat.UDim.new(0.5, -2.9)
	eq(sum.Scale, 0.5)
	eq(sum.Offset, -1, "1 + -2: each offset truncates when built, and the sum stays whole")
	eq((Compat.UDim.new(0, 3) - Compat.UDim.new(0, 1)).Offset, 2)
	eq(Compat.UDim2.new(0, -4.5, 0, 4.5).X.Offset, -4)
end)

test("compat · headless stubs and arithmetic metamethods behave consistently", function()
	const U = Compat.UDim
	const U2 = Compat.UDim2
	const V2 = Compat.Vector2
	const V3 = Compat.Vector3
	const C3 = Compat.Color3

	const uSum = U.new(0.25, 10) + U.new(0.5, 5)
	const uDiff = U.new(0.75, 20) - U.new(0.25, 8)
	expect(uSum == U.new(0.75, 15), "UDim __add and __eq")
	expect(uDiff == U.new(0.5, 12), "UDim __sub")

	const u2 = U2.fromScale(0.5, 0.25)
	expect(u2 == U2.new(0.5, 0, 0.25, 0) and U2.fromOffset(10, 20) == U2.new(0, 10, 0, 20), "UDim2 constructors")

	const v2 = (V2.new(3, 4) + V2.new(1, 2) - V2.new(1, 2)) * 2 / 2
	eq(v2.X, 3)
	eq(v2.Y, 4)
	eq(V2.new().X, 0)
	expect(v2 == V2.new(3, 4) and -v2 == V2.new(-3, -4), "Vector2 arithmetic")
	expect(V2.zero:Lerp(V2.new(1, 1), 0.5) == V2.new(0.5, 0.5), "Vector2 Lerp")

	const v3 = (V3.new(1, 2, 2) + V3.new(1, 1, 1) - V3.new(1, 1, 1)) * 2 / 2
	expect(v3 == V3.new(1, 2, 2) and -v3 == V3.new(-1, -2, -2), "Vector3 arithmetic")
	expect(V3.zero:Lerp(V3.new(2, 4, 6), 0.5) == V3.new(1, 2, 3), "Vector3 Lerp")

	expect(C3.fromHex("#ff8000") == C3.fromRGB(255, 128, 0), "Color3.fromHex 6-digit")
	expect(C3.fromHex("f0f") == C3.fromRGB(255, 0, 255), "Color3.fromHex 3-digit")
	fails(function()
		C3.fromHex("1234")
	end)
	fails(function()
		C3.fromHex("zzzzzz")
	end)
	expect(C3.fromRGB(255, 128, 0):ToHex() == "ff8000", "Color3:ToHex")
	expect(C3.new(0, 0, 0):Lerp(C3.new(1, 0.5, 0.25), 0.5) == C3.new(0.5, 0.25, 0.125), "Color3:Lerp")

	const kp = Compat.NumberSequenceKeypoint.new(0, 1, 0.5)
	eq(kp.Envelope, 0.5)
	eq(Compat.NumberSequenceKeypoint.new(0, 1).Envelope, 0)
	const ns1 = Compat.NumberSequence.new(0, 1)
	const ns2 = Compat.NumberSequence.new(0, 1)
	const ns3 = Compat.NumberSequence.new(0, 2)
	const ns4 = Compat.NumberSequence.new({
		Compat.NumberSequenceKeypoint.new(0, 0),
		Compat.NumberSequenceKeypoint.new(0.5, 0.5),
		Compat.NumberSequenceKeypoint.new(1, 1),
	})
	const cs1 = Compat.ColorSequence.new(C3.new(1, 0, 0))
	expect(ns1 == ns2, "equal NumberSequence")
	expect(ns1 ~= ns3, "different keypoint values")
	expect(ns1 ~= ns4, "different keypoint count")
	expect((ns1 :: any) ~= (cs1 :: any), "different sequence metatable")
end)

test("compat · typeof reports engine names for the datatypes", function()
	const typeof = Compat.typeof
	eq(typeof(Compat.Color3.new(1, 0, 0)), "Color3")
	eq(typeof(Compat.UDim.new(1, 0)), "UDim")
	eq(typeof(Compat.UDim2.fromScale(1, 1)), "UDim2")
	eq(typeof(Compat.Vector2.new(1, 2)), "Vector2")
	eq(typeof(Compat.Vector3.new(1, 2, 3)), "Vector3")
	eq(typeof(Compat.TweenInfo.new()), "TweenInfo")
	eq(typeof(Compat.Font.fromEnum(Compat.Enum.Font.Gotham)), "Font")
	eq(typeof(Compat.Enum.EasingStyle.Quad), "EnumItem")
	eq(typeof(Compat.Enum.EasingStyle), "Enum")
	eq(typeof(Compat.Enum), "Enums")
	eq(typeof(Compat.ColorSequence.new(Compat.Color3.new(1, 0, 0))), "ColorSequence")
	eq(typeof(Compat.ColorSequenceKeypoint.new(0, Compat.Color3.new(1, 0, 0))), "ColorSequenceKeypoint")
	eq(typeof(Compat.NumberSequence.new(0, 1)), "NumberSequence")
	eq(typeof(Compat.NumberSequenceKeypoint.new(0, 1)), "NumberSequenceKeypoint")
	eq(typeof(1), "number")
	eq(typeof({}), "table")
end)

test("compat · an enum item's EnumType is its enum", function()
	const quad = Compat.Enum.EasingStyle.Quad
	expect(quad.EnumType == Compat.Enum.EasingStyle, "EnumType is the enum itself")
	expect(quad.EnumType ~= Compat.Enum.EasingDirection, "and no other")
	eq(tostring(quad), "Enum.EasingStyle.Quad")
	eq(tostring(quad.EnumType), "EasingStyle")
	if not IS_ROBLOX then
		const enumA = Compat.Enum.EasingStyle
		const enumB = Compat.Enum.EasingStyle
		expect(rawequal(enumA, enumB), "enum table is cached on Compat.Enum")
		expect(rawequal(enumA.Quad, enumA.Quad), "enum item is cached on its enum")
		sert.throws(function()
			const _ = (Compat.Enum :: any)[env.fresh("CustomEnum")]
		end)
	end
end)

test("compat · TweenInfo defaults and Vector3:Lerp match the engine", function()
	const info = Compat.TweenInfo.new()
	eq(info.Time, 1)
	expect(info.EasingStyle == Compat.Enum.EasingStyle.Quad, "Quad")
	expect(info.EasingDirection == Compat.Enum.EasingDirection.Out, "Out")
	eq(info.RepeatCount, 0)
	eq(info.Reverses, false)
	eq(info.DelayTime, 0)
	eq(Compat.Enum.EasingStyle.Cubic.Value, 10)
	expect(Compat.TweenInfo.new(1) == info, "value equality")
	const mid = Compat.Vector3.new(0, 0, 0):Lerp(Compat.Vector3.new(2, 4, 6), 0.5)
	expect(mid == Compat.Vector3.new(1, 2, 3), "Lerp halfway")
end)

test("clock · a tween built from Compat.TweenInfo moves only with step", function()
	manual(function()
		-- Sample live time with the virtual clock ahead, then start a new manual session.
		Clock.manual(false)
		Clock.manual(true)
		Clock.step(1, 1)
		Clock.manual(false)
		Flux.Motion.step(0)
		Clock.manual(true)
		const goal = Flux.signal(0)
		const info = Compat.TweenInfo.new(1, Compat.Enum.EasingStyle.Linear, Compat.Enum.EasingDirection.In)
		const tween = Flux.tween(goal, info)
		Flux.flush()
		goal:set(10)
		Flux.flush()
		Flux.Motion.step() -- a real frame: no manual time has passed
		near(tween:get(), 0, 1e-9, "a frame without a step adds nothing")
		Clock.connect("PreRender", Clock.reset)
		Clock.step(0.25, 0.25)
		Flux.Motion.step()
		near(tween:get(), 0, 1e-9, "a reset before the motion phase discards the old time sample")
		Clock.step(0.5)
		near(tween:get(), 5, 1e-6, "halfway after half the time")
		Clock.step(0.5)
		near(tween:get(), 10, 1e-6, "done after the full time")
	end)
end)

test("compat · setWarnHook captures warnings until cleared", function()
	const seen = {}
	Compat.setWarnHook(function(message)
		table.insert(seen, message)
	end)
	const ok, err = pcall(Compat.warn, "[Flux] captured", 1, true)
	Compat.setWarnHook(nil)
	assert(ok, err)
	eq(seen, { "[Flux] captured 1 true" }, "the hook gets the joined message, and the warning is not printed")
end)

if not IS_ROBLOX then
	test("compat · headless task: spawn resumes now, defer and delay wait for the clock", function()
		manual(function()
			const order = {}
			Compat.task.defer(function()
				table.insert(order, "defer")
			end)
			Compat.task.delay(0.1, function()
				table.insert(order, "delay")
			end)
			Compat.task.spawn(function()
				table.insert(order, "spawn")
			end)
			eq(order, { "spawn" })
			Clock.drain()
			eq(order, { "spawn", "defer" })
			Clock.step(0.1)
			eq(order, { "spawn", "defer", "delay" })
		end)
	end)

	test("compat · an error in a resumed thread is warned, not raised", function()
		manual(function()
			const seen = {}
			Compat.setWarnHook(function(message)
				table.insert(seen, message)
			end)
			Clock.defer(function()
				error("deferred failure")
			end)
			Clock.drain()
			eq(#seen, 1)
			expect(string.find(seen[1], "deferred failure", 1, true) ~= nil, "the warning carries the error")
		end)
	end)
end

-- Studio spike: the manual clock drives frame subscribers, springs and flushes deterministically, and `Clock.defer`
-- work drains inside `step`; the engine's own `task.defer` does not (it waits for a resumption point).
rtest("clock · a manual clock steps subscribers, motion and flush; engine defers wait for the engine", function()
	manual(function()
		local beats = 0
		Clock.connect("Heartbeat", function()
			beats += 1
		end)
		const goal = Flux.signal(0)
		const spring = Flux.spring(goal, 10, 1)
		Flux.flush()
		goal:set(100)
		Flux.flush()
		const observed = {}
		Clock.defer(function()
			table.insert(observed, "clock defer")
			Clock.defer(function()
				table.insert(observed, "clock chained defer")
			end)
			task.defer(function()
				table.insert(observed, "engine defer")
			end)
		end)
		Clock.step(1)
		const atReturn = table.clone(observed)
		eq(beats, 60, "60 heartbeat frames in a 1 s step")
		near(spring:get(), 100, 0.1, "the spring converged within the step")
		eq(atReturn, { "clock defer", "clock chained defer" }, "Clock.defer chains drain inside step")
		task.wait()
		eq(observed[3], "engine defer", "task.defer from inside step runs at the engine's next resumption point")
		spring:Destroy()
	end)
end)

local pendingClockInit: any = nil
const clockModelSpec = {
	init = function()
		const wasManual = Clock.isManual()
		Clock.manual(true)
		Clock.reset()
		const baseNow = Clock.now()
		const state = {
			now = baseNow,
			nextSeq = 0,
			timers = {} :: { [number]: { id: number, due: number, seq: number, cancelled: boolean, fired: boolean } },
			defers = {} :: { [number]: { id: number, seq: number, cancelled: boolean, fired: boolean } },
			firedTimers = {} :: { { id: number, due: number, seq: number, at: number } },
			cancelledFired = false,
			outOfOrderFired = false,
		}
		pendingClockInit = { wasManual = wasManual, state = state }
		return state
	end,
	setup = function()
		const info = pendingClockInit
		pendingClockInit = nil
		return {
			wasManual = info.wasManual,
			threads = {} :: { [number]: thread },
			state = info.state,
		}
	end,
	teardown = function(sut)
		Clock.reset()
		Compat.setWarnHook(nil)
		if not sut.wasManual then
			Clock.manual(false)
		end
	end,
	commands = {
		ScheduleDelay = {
			gen = function(_state, g)
				return g:int(0, 12) * 0.025
			end,
			run = function(sut, delaySec)
				const state = sut.state
				const id = state.nextSeq + 1
				const due = state.now + delaySec
				const th = Clock.delay(delaySec, function()
					const entry = state.timers[id]
					if entry == nil or entry.cancelled then
						state.cancelledFired = true
						return
					end
					entry.fired = true
					const prev = state.firedTimers[#state.firedTimers]
					if prev ~= nil then
						-- Tolerance controls when a timer is due. Only identical deadlines are FIFO ties.
						const inOrder = prev.due < entry.due or (prev.due == entry.due and prev.seq < entry.seq)
						if not inOrder then
							state.outOfOrderFired = true
						end
					end
					table.insert(state.firedTimers, {
						id = id,
						due = due,
						seq = id,
						at = Clock.now(),
					})
				end)
				sut.threads[id] = th
				return { id = id, due = due }
			end,
			next = function(state, _, res)
				state.nextSeq = res.id
				state.timers[res.id] = {
					id = res.id,
					due = res.due,
					seq = res.id,
					cancelled = false,
					fired = false,
				}
			end,
		},
		ScheduleDefer = {
			run = function(sut)
				const state = sut.state
				const id = state.nextSeq + 1
				const th = Clock.defer(function()
					const entry = state.defers[id]
					if entry == nil or entry.cancelled then
						state.cancelledFired = true
						return
					end
					entry.fired = true
				end)
				sut.threads[id] = th
				return id
			end,
			next = function(state, _, id)
				state.nextSeq = id
				state.defers[id] = {
					id = id,
					seq = id,
					cancelled = false,
					fired = false,
				}
			end,
		},
		CancelTimer = {
			gen = function(state, g)
				const active: { number } = {}
				for id, t in state.timers do
					if not t.cancelled and not t.fired then
						table.insert(active, id)
					end
				end
				for id, d in state.defers do
					if not d.cancelled and not d.fired then
						table.insert(active, id)
					end
				end
				if #active == 0 then
					return 0
				end
				table.sort(active)
				return g:pick(active)
			end,
			run = function(sut, id)
				if id > 0 and sut.threads[id] ~= nil then
					Clock.cancel(sut.threads[id])
				end
			end,
			next = function(state, id)
				if id > 0 then
					if state.timers[id] ~= nil then
						state.timers[id].cancelled = true
					end
					if state.defers[id] ~= nil then
						state.defers[id].cancelled = true
					end
				end
			end,
		},
		StepDelta = {
			gen = function(_state, g)
				return g:int(0, 8) * 0.025
			end,
			run = function(sut, dt)
				table.clear(sut.state.firedTimers)
				Clock.step(dt)
			end,
			next = function(state, dt)
				state.now += dt
				state.steppedSeq = state.nextSeq
				for _, d in state.defers do
					if not d.cancelled then
						d.fired = true
					end
				end
			end,
		},
		Drain = {
			run = function()
				Clock.drain()
			end,
			next = function(state)
				for _, d in state.defers do
					if not d.cancelled then
						d.fired = true
					end
				end
			end,
		},
		Reset = {
			weight = 1,
			run = function(sut)
				Clock.reset()
				table.clear(sut.threads)
				table.clear(sut.state.firedTimers)
			end,
			next = function(state)
				table.clear(state.timers)
				table.clear(state.defers)
				state.steppedSeq = nil
			end,
		},
	},
	invariants = {
		cancelledTimerNeverFired = function(state)
			expect(not state.cancelledFired, "cancelled timer never fired")
		end,
		outOfOrderDeadlineNeverFired = function(state)
			expect(not state.outOfOrderFired, "timers never fire out of (due, seq) order")
		end,
		virtualNowMatchesReference = function(state)
			near(Clock.now(), state.now, 1e-9, "Clock.now() matches reference virtual time")
		end,
		dueTimersFollowReferenceQueue = function(state)
			for _, f in state.firedTimers do
				expect(f.at + 1e-9 >= f.due, "fired timer never runs before its deadline")
			end
			for _, t in state.timers do
				if not t.cancelled then
					if state.steppedSeq ~= nil and t.seq <= state.steppedSeq and t.due <= state.now + 1e-9 then
						expect(t.fired, `due timer #{t.id} (due={t.due}, now={state.now}) has fired`)
					elseif t.due > state.now + 1e-7 then
						expect(not t.fired, `future timer #{t.id} (due={t.due}, now={state.now}) has not fired yet`)
					end
				end
			end
		end,
	},
}

sert.model("clock · priority-queue scheduler matches reference virtual time and (due, seq) order", clockModelSpec, {
	runs = 120,
	length = 30,
})

test("clock · multi-child heap ordering, step validation, phase defer draining, and double cancel", function()
	manual(function()
		expect(not (pcall(Clock.step, -0.1)), "Clock.step rejects negative seconds")
		expect(not (pcall(Clock.step, 0.1, 0)), "Clock.step rejects non-positive frameLength")

		const fired = {}
		for _, delaySec in { 0.08, 0.03, 0.07, 0.01, 0.06, 0.02, 0.05, 0.04 } do
			const d = delaySec
			Clock.delay(d, function()
				table.insert(fired, math.round(d * 100))
			end)
		end
		Clock.step(0.1, 0.005)
		eq(fired, { 1, 2, 3, 4, 5, 6, 7, 8 }, "8 out-of-order timers fire in strict min-heap deadline order")

		const tDelay = Clock.delay(1, function()
			error("should not run")
		end)
		const tDefer = Clock.defer(function()
			error("should not run")
		end)
		Clock.cancel(tDelay)
		Clock.cancel(tDelay) -- idempotent second cancel
		Clock.cancel(tDefer)
		Clock.cancel(tDefer) -- idempotent second cancel
		Clock.step(2)

		const trace = {}
		const c1 = Clock.connect("PreRender", function()
			table.insert(trace, "pre")
			Clock.defer(function()
				table.insert(trace, "pre-defer")
			end)
		end)
		const c2 = Clock.connect("Heartbeat", function()
			table.insert(trace, "hb")
			Clock.defer(function()
				table.insert(trace, "hb-defer")
			end)
		end)
		Clock.step(1 / 60, 1 / 60)
		c1()
		c2()
		eq(
			trace,
			{ "pre", "pre-defer", "hb", "hb-defer" },
			"Clock.defer drains between PreRender and Heartbeat and at frame end"
		)
	end)
end)

test("clock · live mode reports real time, defers without scheduler, and restores manual mode", function()
	const wasManual = Clock.isManual()
	Clock.manual(false)
	const ok, err = pcall(function()
		eq(Clock.isManual(), false, "Clock.manual(false) enters live mode")
		expect(type(Clock.now()) == "number", "live Clock.now() returns a number")
		expect(type(Clock.wall()) == "number", "live Clock.wall() returns a number")
		local ran = false
		Clock.defer(function(v)
			ran = v == 9
		end, 9)
		if IS_ROBLOX then
			Clock.wait(0.05)
		end
		expect(ran, "live Clock.defer runs callback")
		if not IS_ROBLOX then
			fails(function()
				Clock.delay(0.1, function() end)
			end)
			fails(function()
				Clock.wait(0.1)
			end)
			fails(function()
				Clock.connect("Heartbeat", function() end)
			end)
		end
	end)
	Clock.reset()
	if wasManual then
		Clock.manual(true)
	end
	if not ok then
		error(err, 0)
	end
end)

test(
	"clock · NaN sanitization, rescheduling cancellation, step guards, live connect gating, and reset preservation",
	function()
		manual(function()
			-- 1. NaN wait / delay sanitize to 0 and fire immediately on step(0) / drain()
			local nanRan = 0
			Clock.delay(0 / 0, function()
				nanRan += 1
			end)
			const coWait = coroutine.create(function()
				Clock.wait(0 / 0)
				nanRan += 1
			end)
			const okStart, startErr = coroutine.resume(coWait)
			expect(okStart, startErr)
			Clock.step(0)
			expect(nanRan == 2, "NaN delay and wait sanitize to immediate fire")

			-- 2. Rescheduling same suspended thread cancels prior timer or deferred entry
			const wakeTimes = {}
			const t0 = Clock.now()
			const t1 = coroutine.create(function()
				table.insert(wakeTimes, Clock.now())
			end)
			Clock.delay(1, t1)
			Clock.defer(t1) -- must cancel the 1s delay timer
			Clock.drain()
			Clock.step(1.5)
			expect(#wakeTimes == 1 and wakeTimes[1] - t0 < 0.01, "defer cancels prior delay timer on same thread")

			const wake2 = {}
			const t2 = coroutine.create(function()
				table.insert(wake2, Clock.now())
			end)
			Clock.defer(t2)
			Clock.delay(0.5, t2) -- must cancel prior defer entry
			Clock.step(0.1)
			expect(#wake2 == 0, "delay cancels prior defer entry on same thread")
			Clock.step(0.5)
			expect(#wake2 == 1, "rescheduled delay fires once at 0.5s")

			-- Cancelling an already dead coroutine is a safe no-op
			Clock.cancel(t2)

			-- 3. Clock.step rejects non-finite, zero/negative, and re-entrant steps
			fails(function()
				Clock.step(-0.1)
			end)
			fails(function()
				Clock.step(0 / 0)
			end)
			fails(function()
				Clock.step(math.huge)
			end)

			local reentryFailed = false
			Clock.delay(0.05, function()
				const okStep = pcall(Clock.step, 0.05)
				reentryFailed = not okStep
			end)
			Clock.step(0.1)
			expect(reentryFailed, "re-entrant Clock.step throws inside timer callback")

			-- 4. timer.seq > last deferral: scheduling 0s timer during step runs on subsequent tick while earlier-seq due timer still runs
			const order = {}
			Clock.delay(0.1, function()
				table.insert(order, "A")
				Clock.delay(0, function()
					table.insert(order, "B-deferred")
				end)
			end)
			Clock.delay(0.15, function()
				table.insert(order, "C")
			end)
			Clock.step(0.2, 0.2)
			expect(
				#order == 2 and order[1] == "A" and order[2] == "C",
				"timer scheduled during runFrame defers past same-frame step"
			)
			Clock.step(0)
			expect(#order == 3 and order[3] == "B-deferred", "deferred timer runs on next tick")

			-- 5. Large virtualNow scaled tolerance still triggers near-boundary timers accurately
			Clock.step(1e7, 1e7)
			local bigFired = false
			Clock.delay(0.1, function()
				bigFired = true
			end)
			Clock.step(0.1)
			expect(bigFired, "scaled epsilon triggers deadline accurately at large Clock.now()")

			-- 6. Leaving manual mode inside a step stops remaining Clock.step cleanly
			local steppedTicks = 0
			const connDrop = Clock.connect("Heartbeat", function()
				steppedTicks += 1
				if steppedTicks == 1 then
					Clock.manual(false)
				end
			end)
			Clock.step(0.1)
			expect(steppedTicks == 1 and not Clock.isManual(), "turning manual off stops active step loop")
			connDrop()
			Clock.manual(true)

			-- 7. Live Clock.connect (live == true) is preserved across Clock.reset() and steps under manual(true) (Q7), or guards when RunService missing
			if IS_ROBLOX then
				Clock.manual(false)
				local liveCalls = 0
				const liveConn = Clock.connect("Heartbeat", function()
					liveCalls += 1
				end)
				Clock.manual(true)
				Clock.reset()
				Clock.step(1 / 60)
				expect(liveCalls == 1, "live Clock.connect survives Clock.reset() and steps under manual clock")
				liveConn()
				Clock.step(1 / 60)
				expect(liveCalls == 1, "disconnected live listener stops firing")
			else
				Clock.manual(false)
				fails(function()
					Clock.connect("Heartbeat", function() end)
				end, "RunService")
				Clock.manual(true)
			end
		end)
	end
)

test(
	'clock · live Clock.connect("PostSimulation", ...) connects directly, survives reset, and runs before Heartbeat',
	function()
		const wasManual = Clock.isManual()
		const ok, err = pcall(function()
			Clock.manual(false)
			if IS_ROBLOX then
				const order = {}
				const liveHb = Clock.connect("Heartbeat", function()
					table.insert(order, "heartbeat")
				end)
				const livePostSim = Clock.connect("PostSimulation", function()
					table.insert(order, "postsim")
				end)
				Clock.manual(true)
				Clock.reset()
				Clock.step(1 / 60)
				eq(
					order,
					{ "postsim", "heartbeat" },
					"live PostSimulation survives Clock.reset() and runs before Heartbeat"
				)
				livePostSim()
				liveHb()
				table.clear(order)
				Clock.step(1 / 60)
				eq(order, {}, "disconnected live PostSimulation and Heartbeat listeners stop firing")
			else
				fails(function()
					Clock.connect("PostSimulation", function() end)
				end, "RunService")
			end
		end)
		Clock.reset()
		if wasManual then
			Clock.manual(true)
		end
		if not ok then
			error(err, 0)
		end
	end
)

test("clock · same-thread delay-to-delay and defer-to-defer rescheduling cancels prior schedule", function()
	manual(function()
		const fired = {}
		const thDelay = coroutine.create(function()
			table.insert(fired, `delay@{Clock.now()}`)
		end)
		Clock.delay(0.1, thDelay)
		Clock.delay(0.5, thDelay) -- cancels 0.1s delay on same thread
		Clock.step(0.2)
		expect(#fired == 0, "second delay canceled first delay on same thread")
		Clock.step(0.4)
		expect(#fired == 1, "rescheduled delay fires once at 0.5s")

		local deferCount = 0
		const thDefer = coroutine.create(function()
			deferCount += 1
		end)
		Clock.defer(thDefer)
		Clock.defer(thDefer) -- cancels first defer on same thread
		Clock.drain()
		expect(deferCount == 1, "second defer cancels first defer on same thread")
	end)
end)

test("clock · self-disconnecting manual listener and Clock.wait(0) wake cleanly", function()
	manual(function()
		local hits = 0
		local disc: (() -> ())? = nil
		disc = Clock.connect("Heartbeat", function()
			hits += 1
			if disc ~= nil then
				disc()
			end
		end)
		Clock.step(1 / 60)
		Clock.step(1 / 60)
		expect(hits == 1, "manual Heartbeat listener disconnecting inside its callback stops on next frame")

		local waitedDt: number? = nil
		coroutine.resume(coroutine.create(function()
			waitedDt = Clock.wait(0)
		end))
		Clock.step(0)
		expect(waitedDt ~= nil and (waitedDt :: number) >= 0, "Clock.wait(0) wakes cleanly on step(0)")
	end)
end)

test("clock · slot supersedes active defer/delay, reports active(), and cancels on owner dispose", function()
	manual(function()
		const log = {}
		local slotRef: any = nil
		const s = Flux.scope(function()
			const slot = Clock.slot()
			slotRef = slot
			expect(table.isfrozen(slot), "slot handle is frozen")
			expect(not slot:active(), "fresh slot is inactive")

			slot:defer(function()
				table.insert(log, "defer1")
			end)
			expect(slot:active(), "slot is active after defer")
			slot:defer(function()
				table.insert(log, "defer2")
			end)
		end)
		Clock.drain()
		eq(log, { "defer2" }, "second defer supersedes first defer")
		expect(not slotRef:active(), "slot becomes inactive after defer fires")

		slotRef:delay(0.5, function()
			table.insert(log, "delay1")
		end)
		slotRef:delay(0.1, function()
			table.insert(log, "delay2")
		end)
		expect(slotRef:active(), "slot is active after delay")
		Clock.step(0.15)
		eq(log, { "defer2", "delay2" }, "later delay supersedes earlier delay")
		expect(not slotRef:active(), "slot becomes inactive after delay fires")

		slotRef:delay(0.5, function()
			table.insert(log, "canceled")
		end)
		slotRef:cancel()
		expect(not slotRef:active(), "cancel clears active state")
		Clock.step(1)
		eq(log, { "defer2", "delay2" }, "canceled delay never fires")

		slotRef:delay(0.5, function()
			table.insert(log, "disposed")
		end)
		s:Destroy()
		expect(not slotRef:active(), "scope Destroy cancels pending slot work")
		Clock.step(1)
		eq(log, { "defer2", "delay2" }, "disposed owner prevents pending slot timer from firing")
	end)
end)

if not IS_ROBLOX then
	test("clock · slot resets active and preserves inner reschedules in bare-Luau live mode", function()
		const wasManual = Clock.isManual()
		Clock.manual(false)
		const ok, err = pcall(function()
			const slot = Clock.slot()
			const log: { string } = {}
			slot:defer(function()
				table.insert(log, "sync")
			end)
			expect(not slot:active(), "synchronous bare-Luau defer leaves slot inactive")
			eq(log, { "sync" }, "synchronous bare-Luau defer executed")

			slot:defer(function()
				table.insert(log, "outer")
				Clock.manual(true)
				slot:delay(0.1, function()
					table.insert(log, "delayed")
				end)
			end)
			expect(slot:active(), "outer sync defer does not overwrite inner delay handle")
			slot:cancel()
			expect(not slot:active(), "cancel clears inner delay scheduled by sync defer")
			eq(log, { "sync", "outer" }, "outer ran once")
		end)
		Clock.reset()
		Clock.manual(wasManual)
		if not ok then
			error(err, 0)
		end
	end)
end

test(
	"clock · 0.6.0 regressions: reset drops deferredNext, manual(false) aborts frame, slot:Destroy and active after reset",
	function()
		const wasManual = Clock.isManual()
		Clock.manual(true)
		Clock.reset()

		-- 1. Clock.reset() inside a timer callback does not resurrect deferredNext timers
		local resurrected = false
		Clock.delay(0, function()
			Clock.delay(0, function()
				resurrected = true
			end)
		end)
		Clock.delay(0.01 + 1e-10, function()
			Clock.reset()
		end)
		Clock.step(0.01, 0.01)
		Clock.step(0.01, 0.01)
		expect(not resurrected, "Clock.reset() drops deferredNext timers scheduled earlier in the same frame")

		-- 2. Clock.slot():active() clears after Clock.reset(), and slot:Destroy() is Cleanable
		const slot = Clock.slot()
		local slotFired = false
		slot:delay(1, function()
			slotFired = true
		end)
		expect(slot:active(), "slot active after delay")
		Clock.reset()
		expect(not slot:active(), "slot:active() is false after Clock.reset()")
		Clock.step(5)
		expect(not slotFired, "reset slot never fires")

		const slot2 = Clock.slot()
		slot2:delay(1, function()
			slotFired = true
		end)
		slot2:Destroy()
		expect(not slot2:active(), "slot:Destroy() cancels pending work")

		local cleanedActive = true
		const sc = Flux.scope(function()
			const s3 = Clock.slot()
			s3:delay(1, function()
				slotFired = true
			end)
			Flux.cleanup(s3)
			cleanedActive = s3:active()
		end)
		expect(cleanedActive, "slot is Cleanable with Flux.cleanup")
		sc:Destroy()
		Clock.step(5)
		expect(not slotFired, "scope teardown cleans up registered slot")

		Clock.reset()
		Clock.manual(wasManual)
	end
)

test("clock · min-heap FIFO tie-breaking, leaf sift-down boundaries, and monotonic multi-frame step time", function()
	manual(function()
		-- 1. 5+ equal-deadline timers pop in strict FIFO seq order across heap sift-down
		const fifoOrder: { number } = {}
		for i = 1, 5 do
			Clock.delay(0.1, function()
				table.insert(fifoOrder, i)
			end)
		end
		Clock.step(0.2, 0.2)
		eq(fifoOrder, { 1, 2, 3, 4, 5 }, "equal-deadline timers preserve strict FIFO scheduling order")

		-- 2. 3-timer heap exercises left == size sift-down boundary
		const leftOrder: { string } = {}
		Clock.delay(0.1, function()
			table.insert(leftOrder, "a")
		end)
		Clock.delay(0.2, function()
			table.insert(leftOrder, "b")
		end)
		Clock.delay(0.3, function()
			table.insert(leftOrder, "c")
		end)
		Clock.step(0.5, 0.5)
		eq(leftOrder, { "a", "b", "c" }, "3-timer sift-down visits left == size leaf")

		-- 3. 4-timer heap exercises right == size sift-down boundary
		const rightOrder: { string } = {}
		Clock.delay(0.1, function()
			table.insert(rightOrder, "a")
		end)
		Clock.delay(0.3, function()
			table.insert(rightOrder, "c")
		end)
		Clock.delay(0.2, function()
			table.insert(rightOrder, "b")
		end)
		Clock.delay(0.4, function()
			table.insert(rightOrder, "d")
		end)
		Clock.step(0.5, 0.5)
		eq(rightOrder, { "a", "b", "c", "d" }, "4-timer sift-down visits right == size leaf")

		-- 4. Mixed 7-timer deadlines and ties pop in (due, seq) order in a single frame
		const mixedOrder: { string } = {}
		const mixedCases: { { any } } = {
			{ 0.3, "e" },
			{ 0.1, "a" },
			{ 0.2, "c" },
			{ 0.1, "b" },
			{ 0.2, "d" },
			{ 0.4, "g" },
			{ 0.3, "f" },
		}
		for _, spec in mixedCases do
			Clock.delay(spec[1], function()
				table.insert(mixedOrder, spec[2])
			end)
		end
		Clock.step(0.5, 0.5)
		eq(mixedOrder, { "a", "b", "c", "d", "e", "f", "g" }, "mixed heap deadlines and ties fire in (due, seq) order")

		-- 5. Multi-frame step advances Clock.now() monotonically on every intermediate frame
		const start = Clock.now()
		const frameTimes: { number } = {}
		const disc = Clock.connect("Heartbeat", function()
			table.insert(frameTimes, Clock.now())
		end)
		Clock.step(0.05, 0.02)
		disc()
		eq(#frameTimes, 3, "three frames observed")
		near(frameTimes[1], start + 0.02, 1e-12, "frame 1 advances forward from start")
		near(frameTimes[2], start + 0.04, 1e-12, "frame 2 advances forward from start")
		near(frameTimes[3], start + 0.05, 1e-12, "frame 3 lands on start + seconds")
	end)
end)

test("clock · rescheduling args, self-cancel cleanup, map teardown, sibling disconnect, and slot variadics", function()
	manual(function()
		-- 1. Re-deferring the same thread cancels the prior entry so the latest args run
		const deferArgs: { string } = {}
		const thDefer = coroutine.create(function(tag: string)
			table.insert(deferArgs, tag)
		end)
		Clock.defer(thDefer, "first")
		Clock.defer(thDefer, "second")
		Clock.drain()
		eq(deferArgs, { "second" }, "re-deferring same thread cancels prior deferred entry")

		-- 2. Self-cancelling a running thread cancels its delay/defer and removes tracking entries
		local selfDelayResumed = false
		const selfDelay = coroutine.create(function()
			const me = coroutine.running()
			Clock.delay(0.1, me)
			Clock.cancel(me)
			coroutine.yield()
			selfDelayResumed = true
		end)
		const okSd, errSd = coroutine.resume(selfDelay)
		expect(okSd, errSd)
		Clock.step(0.2)
		expect(not selfDelayResumed, "self-cancelled delay does not resume yielded thread")
		Clock.reset()
		if not IS_ROBLOX then
			eq(coroutine.status(selfDelay), "suspended", "Clock.cancel clears timerOf before reset")
			coroutine.close(selfDelay)
		end

		local selfDeferResumed = false
		const selfDefer = coroutine.create(function()
			const me = coroutine.running()
			Clock.defer(me)
			Clock.cancel(me)
			coroutine.yield()
			selfDeferResumed = true
		end)
		const okSf, errSf = coroutine.resume(selfDefer)
		expect(okSf, errSf)
		Clock.drain()
		expect(not selfDeferResumed, "self-cancelled defer does not resume yielded thread")
		Clock.reset()
		if not IS_ROBLOX then
			eq(coroutine.status(selfDefer), "suspended", "Clock.cancel clears deferredOf before reset")
			coroutine.close(selfDefer)
		end

		-- 3. Superseded and completed timers/defers clear timerOf & deferredOf so yielded threads survive reset
		const function makeYielding(out: { string }): thread
			return coroutine.create(function(tag: string)
				table.insert(out, tag)
				coroutine.yield()
			end)
		end
		const seen: { string } = {}
		const cDeferToDelay = makeYielding(seen)
		Clock.defer(cDeferToDelay, "old-defer")
		Clock.delay(0.05, cDeferToDelay, "new-delay")
		Clock.step(0.1)

		const cDelayToDefer = makeYielding(seen)
		Clock.delay(0.5, cDelayToDefer, "old-delay")
		Clock.defer(cDelayToDefer, "new-defer")
		Clock.drain()

		const cPlainDefer = makeYielding(seen)
		Clock.defer(cPlainDefer, "plain-defer")
		Clock.drain()

		const cPlainDelay = makeYielding(seen)
		Clock.delay(0.05, cPlainDelay, "plain-delay")
		Clock.step(0.1)

		eq(seen, { "new-delay", "new-defer", "plain-defer", "plain-delay" }, "all yielding threads ran expected entry")
		Clock.reset()
		if not IS_ROBLOX then
			eq(coroutine.status(cDeferToDelay), "suspended", "delay superseding defer clears deferredOf")
			eq(coroutine.status(cDelayToDefer), "suspended", "defer superseding delay clears timerOf")
			eq(coroutine.status(cPlainDefer), "suspended", "draining defer clears deferredOf")
			eq(coroutine.status(cPlainDelay), "suspended", "firing delay clears timerOf")
			coroutine.close(cDeferToDelay)
			coroutine.close(cDelayToDefer)
			coroutine.close(cPlainDefer)
			coroutine.close(cPlainDelay)
		end

		-- 4. Disconnecting a sibling subscriber mid-frame prevents it from firing in the same frame
		local secondRan = false
		local discSecond: (() -> ())? = nil
		const discFirst = Clock.connect("Heartbeat", function()
			if discSecond ~= nil then
				discSecond()
			end
		end)
		discSecond = Clock.connect("Heartbeat", function()
			secondRan = true
		end)
		Clock.step(1 / 60)
		discFirst()
		expect(not secondRan, "subscriber disconnected by an earlier subscriber does not fire in that frame")

		-- 5. Clock.slot() forwards variadic arguments and clears current before running 0-arg callbacks
		const slot = Clock.slot()
		local gotA: string? = nil
		local gotB: number? = nil
		slot:defer(function(a: string, b: number)
			gotA, gotB = a, b
		end, "x", 42)
		Clock.drain()
		expect(gotA == "x" and gotB == 42, "slot:defer forwards variadic arguments")

		slot:delay(0.05, function(a: string, b: number)
			gotA, gotB = a, b
		end, "y", 99)
		Clock.step(0.1)
		expect(gotA == "y" and gotB == 99, "slot:delay forwards variadic arguments")

		local waitFinished = false
		slot:defer(function()
			Clock.wait(0.1)
			waitFinished = true
		end)
		Clock.drain()
		expect(not slot:active(), "0-arg slot callback clears active handle before yielding")
		slot:cancel()
		Clock.step(0.2)
		expect(waitFinished, "slot:cancel after callback start does not cancel the already-running coroutine")
	end)
end)

test("clock · frameHook defer drain, reset abort across all runFrame phases, and scaled tolerance boundary", function()
	manual(function()
		-- 1. Deferred work queued by Flux's frameHook drains before Heartbeat subscribers
		const order: { string } = {}
		const sig = Flux.signal(0)
		const eff = Flux.effect(function()
			const v = sig()
			if v > 0 then
				table.insert(order, "effect")
				Clock.defer(function()
					table.insert(order, "effect-defer")
				end)
			end
		end)
		Flux.flush()
		const hbDisc = Clock.connect("Heartbeat", function()
			table.insert(order, "heartbeat")
		end)
		sig:set(1)
		Clock.step(1 / 60)
		hbDisc()
		eff:Destroy()
		sig:Destroy()
		eq(order, { "effect", "effect-defer", "heartbeat" }, "frameHook drains deferred work before Heartbeat")

		-- 2. Clock.reset() inside every runFrame phase aborts remaining stages while staying manual
		local leaked = false
		const function markLeaked()
			leaked = true
		end

		-- (a) timer callback resets -> skips post-timer drain
		leaked = false
		Clock.delay(0, function()
			Clock.reset()
			Clock.defer(markLeaked)
		end)
		Clock.step(0)
		expect(not leaked and Clock.isManual(), "Clock.reset() in timer aborts remaining runFrame stages")
		Clock.reset()

		-- (b) post-timer defer resets -> skips PreRender
		leaked = false
		Clock.defer(function()
			Clock.reset()
			Clock.connect("PreRender", markLeaked)
		end)
		Clock.step(0)
		expect(not leaked, "Clock.reset() in pre-render defer aborts PreRender")
		Clock.reset()

		-- (c) PreRender subscriber resets -> skips post-render drain
		leaked = false
		Clock.connect("PreRender", function()
			Clock.reset()
			Clock.defer(markLeaked)
		end)
		Clock.step(0)
		expect(not leaked, "Clock.reset() in PreRender aborts post-render drain")
		Clock.reset()

		-- (d) post-render defer resets -> skips frameHook
		leaked = false
		const sigD = Flux.signal(0)
		const effD = Flux.effect(function()
			if sigD() > 0 then
				leaked = true
			end
		end)
		Flux.flush()
		Clock.connect("PreRender", function()
			Clock.defer(function()
				Clock.reset()
				sigD:set(1)
			end)
		end)
		Clock.step(0)
		expect(not leaked, "Clock.reset() in post-render defer aborts frameHook")
		effD:Destroy()
		sigD:Destroy()
		Clock.reset()

		-- (e) frameHook resets -> skips post-frameHook drain
		leaked = false
		const sigE = Flux.signal(0)
		const effE = Flux.effect(function()
			if sigE() > 0 then
				Clock.reset()
				Clock.defer(markLeaked)
			end
		end)
		Flux.flush()
		sigE:set(1)
		Clock.step(0)
		expect(not leaked, "Clock.reset() in frameHook aborts post-frameHook drain")
		effE:Destroy()
		sigE:Destroy()
		Clock.reset()

		-- (f) post-frameHook defer resets -> skips Heartbeat
		leaked = false
		const sigF = Flux.signal(0)
		const effF = Flux.effect(function()
			if sigF() > 0 then
				Clock.defer(function()
					Clock.reset()
					Clock.connect("Heartbeat", markLeaked)
				end)
			end
		end)
		Flux.flush()
		sigF:set(1)
		Clock.step(0)
		expect(not leaked, "Clock.reset() in post-frameHook defer aborts Heartbeat")
		effF:Destroy()
		sigF:Destroy()
		Clock.reset()

		-- (g) Heartbeat subscriber resets -> skips post-heartbeat drain
		leaked = false
		Clock.connect("Heartbeat", function()
			Clock.reset()
			Clock.defer(markLeaked)
		end)
		Clock.step(0)
		expect(not leaked, "Clock.reset() in Heartbeat aborts post-heartbeat drain")
		Clock.reset()

		-- 3. Large Clock.now() uses scaled tolerance and inclusive <= deadline comparison
		if Clock.now() < 1e4 then
			Clock.step(1e4, 1e4)
		end
		local driftFired = false
		Clock.delay(0.3, function()
			driftFired = true
		end)
		Clock.step(0.1)
		Clock.step(0.1)
		Clock.step(0.1)
		expect(driftFired, "scaled tolerance absorbs float drift across repeated steps at large Clock.now()")

		const tol = math.max(1e-9, math.abs(Clock.now()) * 1e-12)
		local boundaryFired = false
		Clock.delay(tol, function()
			boundaryFired = true
		end)
		Clock.step(0)
		expect(boundaryFired, "timer scheduled exactly at virtualNow + tol fires on step(0)")
	end)
end)

test(
	"clock · manual(false) clears pending work, manual(true) preserves monotonic time, and live bare-Luau guards",
	function()
		const wasManual = Clock.isManual()
		Clock.manual(true)
		Clock.reset()
		const ok, err = pcall(function()
			if Clock.now() <= os.clock() + 10 then
				Clock.step(1000, 1000)
			end
			const beforeNow = Clock.now()
			local staleTimerRan = false
			local staleDeferRan = false
			Clock.delay(0.05, function()
				staleTimerRan = true
			end)
			Clock.defer(function()
				staleDeferRan = true
			end)

			Clock.manual(false)
			if not IS_ROBLOX then
				fails(function()
					Clock.delay(0.1, function() end)
				end, "Clock.delay requires a task scheduler")
				fails(function()
					Clock.wait(0.1)
				end, "Clock.wait requires a task scheduler")
				local liveDeferVal = 0
				const th = Clock.defer(function(v: number)
					liveDeferVal = v
				end, 7)
				expect(
					type(th) == "thread" and liveDeferVal == 7,
					"live bare-Luau Clock.defer returns the resumed thread"
				)
			end

			Clock.manual(true)
			expect(Clock.now() >= beforeNow, "re-entering manual mode never moves virtualNow backwards")
			Clock.step(1)
			expect(
				not staleTimerRan and not staleDeferRan,
				"Clock.manual(false) drops pending timers and defers via reset"
			)
		end)
		Clock.reset()
		Clock.manual(wasManual)
		if not ok then
			error(err, 0)
		end
	end
)

if not IS_ROBLOX then
	test("clock & frame · manual toggles, setSignal disconnect, and Graph/Motion/Sync wake hooks", function()
		const Frame: any = require("../../src/Frame")
		const SyncModule: any = require("../../src/Sync")
		const wasManual = Clock.isManual()

		const function makeFakeSignal()
			const listeners: { (number) -> () } = {}
			const state = {
				listeners = listeners,
				connects = 0,
				disconnects = 0,
				signal = nil :: any,
			}
			state.signal = {
				Connect = function(_self: any, fn: (number) -> ())
					state.connects += 1
					table.insert(listeners, fn)
					return {
						Disconnect = function()
							state.disconnects += 1
							const idx = table.find(listeners, fn)
							if idx then
								table.remove(listeners, idx)
							end
						end,
					}
				end,
			}
			return state
		end

		local s: any = nil
		local e: any = nil
		local sp: any = nil
		local syncInst: any = nil
		const ok, err = pcall(function()
			const sig1 = makeFakeSignal()
			const sig2 = makeFakeSignal()
			Clock.reset()
			Flux.flush()
			Clock.manual(false)
			Frame._internal.setSignal(sig1.signal)
			expect(not Frame._internal.isConnected() and sig1.connects == 0, "Frame starts idle and disconnected")

			-- 1. Graph wake connects Frame, and Clock.manual(true) while connected disconnects immediately
			s = Flux.signal(0)
			local seen = -1
			e = Flux.effect(function()
				seen = s()
			end)
			expect(Frame._internal.isConnected() and #sig1.listeners == 1, "Graph wake connects Frame")
			Clock.manual(true)
			expect(
				not Frame._internal.isConnected() and #sig1.listeners == 0 and sig1.disconnects == 1,
				"Clock.manual(true) disconnects an active Frame connection"
			)
			Flux.flush()
			expect(seen == 0, "manual flush drained pending Graph effect")

			-- 2. Clock.manual(false) while idle re-arms wake hooks so subsequent Graph work reconnects
			Clock.manual(false)
			expect(not Frame._internal.isConnected(), "leaving manual mode while idle stays disconnected")
			s:set(1)
			expect(Frame._internal.isConnected() and #sig1.listeners == 1, "re-armed Graph wake connects Frame")
			sig1.listeners[1](1 / 60)
			expect(
				seen == 1 and Frame._internal.isConnected(),
				"Frame flushes Graph and stays connected during idle grace"
			)
			for _ = 1, 4 do
				sig1.listeners[1](1 / 60)
			end
			expect(
				seen == 1 and not Frame._internal.isConnected() and #sig1.listeners == 0,
				"Frame disconnects after idle grace frames"
			)

			-- 3. Motion wake connects Frame, stays connected while animating, then disconnects once settled
			sp = Flux.spring(0, 5, 1, nil, false)
			expect(not Frame._internal.isConnected(), "idle spring keeps Frame disconnected")
			sp:set(10)
			expect(Frame._internal.isConnected() and #sig1.listeners == 1, "Motion wake connects Frame")
			sig1.listeners[1](1 / 60)
			expect(
				Frame._internal.isConnected() and #sig1.listeners == 1,
				"Frame stays connected while Motion is active"
			)
			sp:snap(10)
			for _ = 1, 4 do
				sig1.listeners[1](1 / 60)
			end
			expect(not Frame._internal.isConnected() and #sig1.listeners == 0, "Frame disconnects after Motion settles")

			-- 4. Sync wake connects Frame independently of Graph, then disconnects after flush
			const fakeRemote = {
				OnServerEvent = {
					Connect = function()
						return {
							Disconnect = function() end,
						}
					end,
				},
				FireAllClients = function() end,
				FireClient = function() end,
			}
			const syncNs, createdSync = SyncModule._internal.create(true, fakeRemote)
			syncInst = createdSync
			const syncSig = syncNs("frame_wake_probe", 0)
			syncSig:set(1)
			expect(Frame._internal.isConnected() and #sig1.listeners == 1, "Sync wake connects Frame")
			sig1.listeners[1](1 / 60)
			for _ = 1, 4 do
				sig1.listeners[1](1 / 60)
			end
			expect(not Frame._internal.isConnected() and #sig1.listeners == 0, "Frame disconnects after Sync flush")
			syncSig:set(2)
			expect(Frame._internal.isConnected() and #sig1.listeners == 1, "subsequent Sync write re-wakes Frame")

			-- 5. Swapping or clearing Frame signal while connected disconnects the previous connection
			Frame._internal.setSignal(sig2.signal)
			expect(#sig1.listeners == 0, "setSignal disconnects old signal when switching while connected")
			expect(
				Frame._internal.isConnected() and #sig2.listeners == 1,
				"setSignal reconnects new signal when work is pending"
			)
			Frame._internal.setSignal(nil)
			expect(
				not Frame._internal.isConnected() and #sig2.listeners == 0,
				"setSignal(nil) disconnects active signal"
			)
		end)

		if syncInst ~= nil then
			syncInst:destroy()
		end
		if sp ~= nil then
			sp:Destroy()
		end
		if e ~= nil then
			e:Destroy()
		end
		if s ~= nil then
			s:Destroy()
		end
		Frame._internal.setSignal(nil)
		Clock.reset()
		Clock.manual(wasManual)
		Flux.flush()
		if not ok then
			error(err, 0)
		end
	end)
end

test("clock · Clock.step clears frameScratch on subscriber error and Clock.reset", function()
	const collect = if IS_ROBLOX then nil else (_G :: any).collectgarbage
	manual(function()
		const weak: { any } = setmetatable({}, { __mode = "v" })
		local ranAfterError = 0
		local unsubThrow: (() -> ())? = nil
		do
			const sentinel = { tag = "scratch-subscriber-payload" }
			weak[1] = sentinel
			unsubThrow = Clock.connect("Heartbeat", function()
				error("boom-in-heartbeat", 0)
			end)
			const unsubSecond = Clock.connect("Heartbeat", function()
				ranAfterError += 1
				const _ = sentinel.tag
			end)
			const ok, err = pcall(Clock.step, 1 / 60)
			expect(
				not ok and string.find(tostring(err), "boom-in-heartbeat", 1, true) ~= nil,
				"Clock.step propagates subscriber error"
			)
			expect.eq(ranAfterError, 0, "second subscriber did not run after first threw")
			unsubSecond()
			if unsubThrow then
				unsubThrow()
			end
		end
		if type(collect) == "function" then
			collect("collect")
			collect("collect")
			expect(weak[1] == nil, "frameScratch releases remaining subscribers on Clock.step error")
		end
		-- Subsequent steps work normally after error recovery
		local recovered = 0
		const unsubOk = Clock.connect("Heartbeat", function()
			recovered += 1
		end)
		Clock.step(1 / 60)
		expect.eq(recovered, 1, "Clock.step recovers cleanly after subscriber error")
		unsubOk()
		Clock.reset()
	end)
end)

test("clock · Clock.slot validates callbacks eagerly before cancelling pending timers", function()
	manual(function()
		const slot = Clock.slot()
		local fired = 0
		slot:delay(1, function()
			fired += 1
		end)
		expect(slot:active(), "initial delay is active")

		-- Dot-syntax misuse throws eagerly with colon hint without cancelling pending timer
		fails(function()
			(slot.defer :: any)(function()
				fired += 100
			end)
		end, "Clock.slot: callback must be a function", "dot-syntax slot.defer throws eagerly")
		expect(slot:active(), "failed slot.defer preserves existing pending timer")

		fails(function()
			(slot.delay :: any)(0.5, function()
				fired += 100
			end)
		end, "Clock.slot: callback must be a function", "dot-syntax slot.delay throws eagerly")
		expect(slot:active(), "failed slot.delay preserves existing pending timer")

		fails(function()
			slot:defer("not-a-fn" :: any)
		end, "Clock.slot: callback must be a function", "non-function callback to slot:defer throws eagerly")
		fails(function()
			slot:delay(0.5, 42 :: any)
		end, "Clock.slot: callback must be a function", "non-function callback to slot:delay throws eagerly")
		expect(slot:active(), "failed non-function calls still preserve existing pending timer")

		Clock.step(1)
		eq(fired, 1, "original pending delay still fires after rejected calls")
		slot:Destroy()
	end)
end)
