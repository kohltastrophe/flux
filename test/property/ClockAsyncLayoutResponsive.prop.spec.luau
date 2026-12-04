--!strict
--[[
Property-based tests for Flux Clock, Async, Layout, and Responsive (Bugs B108-B121).
]]

const env: any = if game ~= nil
	then require(game:GetService("ReplicatedStorage"):WaitForChild("Flux.lib"):WaitForChild("env")) :: any
	else require("../lib/env") :: any
const Prop: any = if game ~= nil
	then require(game:GetService("ReplicatedStorage"):WaitForChild("Flux.lib"):WaitForChild("Prop")) :: any
	else require("../lib/Prop") :: any

const Flux = env.Flux
const Clock = Flux.Clock
const Responsive = Flux.Responsive
const sert = env.sert
const test = sert.test
const flush = Flux.flush

const function assertEq(actual: any, expected: any, msg: string)
	if actual ~= expected then
		if actual == actual or expected == expected then
			error(`{msg}: expected {Prop.format(expected)}, got {Prop.format(actual)}`, 2)
		end
	end
end

const function assertNear(a: number, b: number, eps: number, msg: string)
	if a ~= a or b ~= b or math.abs(a - b) > eps then
		error(`{msg}: expected {b} (±{eps}), got {a}`, 2)
	end
end

const function withCleanScope(fn: () -> ())
	const s = Flux.scope(function() end)
	const ok, err = pcall(Flux.withOwner, s, fn)
	s:Destroy()
	flush()
	if not ok then
		error(err, 0)
	end
end

const function withManualClock(fn: () -> ())
	env.reset()
	if not Clock.isManual() then
		Clock.manual(true)
		Clock.reset()
	end
	const ok, err = pcall(fn)
	env.reset()
	if not ok then
		error(err, 0)
	end
end

-- B108, B110: Clock min-heap timer ordering, FIFO tie-breaking, cancellation, and thread rescheduling
test("prop(clock): min-heap timer ordering, FIFO tie-breaking, cancellation, and thread rescheduling", function()
	const timerGen = Prop.record({
		delay = Prop.oneOf({
			Prop.constant(0),
			Prop.constant(-1),
			Prop.constant(0 / 0),
			Prop.float(0.01, 0.5),
		}),
		cancel = Prop.bool(0.25),
	})
	const gen = Prop.record({
		timers = Prop.array(timerGen, 2, 14),
		stepSize = Prop.elements({ 0.02, 0.05, 0.1 }),
		rescheduleDelay = Prop.float(0.05, 0.3),
	})

	Prop.forAll("clock-heap-ordering-and-reschedule", gen, function(case: { [string]: any })
		withManualClock(function()
			const baseNow = Clock.now()
			const fired: { { id: number, due: number, firedAt: number } } = {}
			const expectedCount = { n = 0 }

			for id, spec in case.timers do
				const normDelay = if spec.delay == spec.delay and spec.delay > 0 then spec.delay else 0
				const due = baseNow + normDelay
				const th = Clock.delay(spec.delay, function()
					table.insert(fired, { id = id, due = due, firedAt = Clock.now() })
				end)
				if spec.cancel then
					Clock.cancel(th)
				else
					expectedCount.n += 1
				end
			end

			-- Rescheduling the SAME thread supersedes its prior timer (B108)
			local reschedRuns = 0
			const sharedThread = coroutine.create(function(tag: string)
				reschedRuns += 1
				assertEq(tag, "second", "rescheduled thread must receive latest args")
			end)
			Clock.delay(0.01, sharedThread, "first")
			Clock.delay(case.rescheduleDelay, sharedThread, "second")

			-- Step monotonically
			local prevNow = Clock.now()
			for _ = 1, 40 do
				Clock.step(case.stepSize)
				const curNow = Clock.now()
				assert(curNow >= prevNow, "Clock.now() must be monotonically non-decreasing")
				prevNow = curNow
			end

			assertEq(#fired, expectedCount.n, "exact non-cancelled timer count fired")
			assertEq(reschedRuns, 1, "rescheduled thread ran exactly once")

			-- Verify non-decreasing (due, id) firing order (min-heap + FIFO tie-breaking)
			for i = 2, #fired do
				const a, b = fired[i - 1], fired[i]
				assert(
					a.due < b.due + 1e-9 or (math.abs(a.due - b.due) <= 1e-9 and a.id < b.id),
					`out-of-order timer firing: ({a.due},#{a.id}) before ({b.due},#{b.id})`
				)
			end
		end)
	end, { trials = 35 })
end)

-- B109: Frame listeners survive mid-frame disconnect and reset aborts cleanly
test("prop(clock): frame listeners survive mid-frame disconnect and reset aborts cleanly", function()
	const gen = Prop.record({
		listenerCount = Prop.int(3, 8),
		selfKillIdx = Prop.int(1, 8),
		siblingKillIdx = Prop.int(1, 8),
	})

	Prop.forAll("clock-frame-listener-disconnect", gen, function(case: { [string]: any })
		withManualClock(function()
			const n = case.listenerCount
			const selfIdx = ((case.selfKillIdx - 1) % n) + 1
			const sibIdx = ((case.siblingKillIdx - 1) % n) + 1
			const stops: { () -> () } = {}
			const hits: { number } = table.create(n, 0)

			for i = 1, n do
				stops[i] = Clock.connect("Heartbeat", function()
					hits[i] += 1
					if i == selfIdx then
						stops[i]()
					elseif i == sibIdx and sibIdx < n then
						stops[sibIdx + 1]()
					end
				end)
			end

			Clock.step(1 / 60)
			Clock.step(1 / 60)

			-- Surviving listeners (neither selfIdx nor killed sibling) must have run on BOTH frames!
			for i = 1, n do
				const killedAsSibling = (sibIdx < n and i == sibIdx + 1 and sibIdx ~= selfIdx)
				if not killedAsSibling and i == selfIdx then
					assertEq(hits[i], 1, "self-disconnecting listener ran once")
				elseif not killedAsSibling then
					assertEq(hits[i], 2, `surviving listener {i} never skipped by mid-frame disconnect`)
				end
			end

			-- Reset drops all pending timers & listeners cleanly
			local afterReset = false
			Clock.delay(0.01, function()
				afterReset = true
			end)
			Clock.reset()
			Clock.step(1)
			assertEq(afterReset, false, "Clock.reset cancels all pending timers")
		end)
	end, { trials = 35 })
end)

-- B111: Clock.slot supersedes active timers, preserves variadics, and cleans up on dispose/reset
test("prop(clock): slot supersedes active timers, preserves variadics, and cleans up on dispose/reset", function()
	const gen = Prop.record({
		ops = Prop.actions(
			Prop.record({
				kind = Prop.elements({ "delay", "defer", "cancel", "step" }),
				val = Prop.int(1, 100),
				dt = Prop.float(0.05, 0.2),
			}),
			3,
			14
		),
	})

	Prop.forAll("clock-slot-lifecycle", gen, function(case: { [string]: any })
		withManualClock(function()
			withCleanScope(function()
				const slot = Clock.slot()
				local lastA: number? = nil
				local lastB: string? = nil
				local pendingVal: number? = nil
				local fires = 0

				for _, op in case.ops do
					if op.kind == "delay" then
						pendingVal = op.val
						slot.delay(0.1, function(a: number, b: string)
							fires += 1
							lastA, lastB = a, b
							pendingVal = nil
						end, op.val, `v{op.val}`)
						assertEq(slot.active(), true, "slot.active() true after delay")
					elseif op.kind == "defer" then
						pendingVal = op.val
						slot.defer(function(a: number, b: string)
							fires += 1
							lastA, lastB = a, b
							pendingVal = nil
						end, op.val, `v{op.val}`)
						assertEq(slot.active(), true, "slot.active() true after defer")
					elseif op.kind == "cancel" then
						slot.cancel()
						pendingVal = nil
						assertEq(slot.active(), false, "slot.active() false after cancel")
					elseif op.kind == "step" then
						const expected = pendingVal
						Clock.step(0.15)
						if expected ~= nil then
							assertEq(lastA, expected, "slot delivered latest variadic arg 1")
							assertEq(lastB, `v{expected}`, "slot delivered latest variadic arg 2")
						end
						assertEq(slot.active(), false, "slot inactive after firing")
					end
				end

				slot:Destroy()
				assertEq(slot.active(), false, "slot inactive after Destroy")
				assert(fires >= 0, "fires valid")
			end)
		end)
	end, { trials = 35 })
end)

-- B112, B113, B114: Async lifecycle state machine resists races, gates, mutate, pre-flush dedup, and destroy
test("prop(async): lifecycle state machine resists races, gates, mutate, pre-flush dedup, and destroy", function()
	const gen = Prop.record({
		preFlushOp = Prop.elements({ "none", "refetch", "mutate" }),
		initInput = Prop.oneOf({ Prop.int(1, 10) :: any, Prop.constant(0 / 0) :: any }),
		actions = Prop.actions(
			Prop.record({
				kind = Prop.elements({
					"setSrc",
					"gateOff",
					"mutate",
					"mutateNil",
					"refetch",
					"resolveOldest",
					"resolveNewest",
					"failNewest",
				}),
				val = Prop.int(1, 50),
			}),
			3,
			15
		),
	})

	Prop.forAll("async-lifecycle-fsm", gen, function(case: { [string]: any })
		env.reset()
		withCleanScope(function()
			const src = Flux.signal(case.initInput)
			const secret = Flux.signal(0) -- read inside fetcher must NOT be tracked!
			const pending: { { id: number, resume: (boolean, any) -> () } } = {}
			local fetchCount = 0

			const res = Flux.async(src, function(input: any): any
				fetchCount += 1
				const myId = fetchCount
				const _ = secret() -- must be untracked (B113)
				assertEq(Flux.isTracking(), false, "fetcher runs untracked")
				assertEq(Flux.getOwner(), nil, "fetcher runs ownerless (isolated)")
				const thread = coroutine.running()
				table.insert(pending, {
					id = myId,
					resume = function(ok: boolean, val: any)
						if coroutine.status(thread) == "suspended" then
							coroutine.resume(thread, ok, val)
						end
					end,
				})
				const okRes, payload = coroutine.yield()
				if not okRes then
					error(payload)
				end
				return payload
			end)

			-- Pre-flush refetch/mutate must deduplicate against initial flush run (B113)
			if case.preFlushOp == "refetch" then
				res:refetch()
				assertEq(fetchCount, 1, "pre-flush refetch started 1 fetch")
				flush()
				assertEq(fetchCount, 1, "initial flush deduplicated pre-flush refetch (including NaN)")
			elseif case.preFlushOp == "mutate" then
				res:mutate(999)
				flush()
				assertEq(fetchCount, 0, "initial flush deduplicated pre-flush mutate")
				assertEq(res.data:peek(), 999, "pre-flush mutate data kept")
			else
				flush()
			end

			-- Mutating untracked signal read in fetcher must NOT re-trigger fetch
			const beforeSecret = fetchCount
			secret:set(42)
			flush()
			assertEq(fetchCount, beforeSecret, "fetcher reads are never tracked")

			for _, act in case.actions do
				if act.kind == "setSrc" then
					src:set(act.val)
					flush()
				elseif act.kind == "gateOff" then
					src:set(false :: any)
					flush()
					assertEq(res.loading:peek(), false, "gating off clears loading")
					assertEq(res.error:peek(), nil, "gating off clears error")
				elseif act.kind == "mutate" then
					res:mutate(act.val)
					assertEq(res.data:peek(), act.val, "mutate sets data")
					assertEq(res.loading:peek(), false, "mutate clears loading")
					assertEq(res.state:peek(), "ready", "mutate sets state=ready")
				elseif act.kind == "mutateNil" then
					res:mutate(nil)
					assertEq(res.data:peek(), nil, "mutate(nil) clears data")
					assertEq(res.loading:peek(), false, "mutate(nil) clears loading")
					assertEq(res.error:peek(), nil, "mutate(nil) clears error")
				elseif act.kind == "refetch" then
					res:refetch()
				elseif act.kind == "resolveOldest" and #pending > 0 then
					const item = table.remove(pending, 1)
					if item ~= nil then
						const snapData = res.data:peek()
						const isStale = item.id < fetchCount
						item.resume(true, act.val)
						if isStale then
							assertEq(res.data:peek(), snapData, "stale resolution must never overwrite data")
						end
					end
				elseif act.kind == "resolveNewest" and #pending > 0 then
					const item = table.remove(pending)
					if item ~= nil then
						item.resume(true, act.val)
					end
				elseif act.kind == "failNewest" and #pending > 0 then
					const item = table.remove(pending)
					if item ~= nil then
						item.resume(false, "fetch_err")
					end
				end
			end

			-- Destroy turns refetch, mutate, and in-flight resolutions into safe no-ops (B112, B114)
			const countAtDestroy = fetchCount
			res:Destroy()
			res:Destroy() -- idempotent
			res:refetch()
			res:mutate(12345)
			for _, item in pending do
				item.resume(true, 99999)
			end
			src:set(777)
			flush()
			assertEq(fetchCount, countAtDestroy, "no fetches after Destroy")
			assertEq(res.data:peek(), nil, "post-Destroy node reads return nil")
		end)
	end, { trials = 35 })
end)

-- B115, B117: Layout list/grid axis alignment and flex config resolution hold under reactive updates
test("prop(layout): list/grid axis alignment and flex config resolution hold under reactive updates", function()
	const gen = Prop.record({
		dirs = Prop.array(Prop.elements({ "x", "y" }), 2, 5),
		align = Prop.elements({ "start", "center", "end" }),
		justify = Prop.elements({ "start", "center", "end" }),
		grow = Prop.float(0, 4),
		shrink = Prop.float(0, 4),
		pinH = Prop.optional(Prop.elements({ "start", "center", "end" }), 0.5),
	})

	const H_MAP: { [string]: any } = {
		start = env.Enum.HorizontalAlignment.Left,
		center = env.Enum.HorizontalAlignment.Center,
		["end"] = env.Enum.HorizontalAlignment.Right,
	}
	const V_MAP: { [string]: any } = {
		start = env.Enum.VerticalAlignment.Top,
		center = env.Enum.VerticalAlignment.Center,
		["end"] = env.Enum.VerticalAlignment.Bottom,
	}

	Prop.forAll("layout-list-grid-flex", gen, function(case: { [string]: any })
		withCleanScope(function()
			const dirSig = Flux.signal(case.dirs[1])
			const list = Flux.list({
				direction = dirSig,
				align = case.align,
				justify = case.justify,
				horizontalAlign = case.pinH,
			})
			const grid = Flux.grid({
				fill = dirSig,
				align = case.align,
				justify = case.justify,
			})
			const flexCfg = Flux.signal({ grow = case.grow, shrink = case.shrink })
			const flex = Flux.flex(flexCfg)
			flush()

			for _, d in case.dirs do
				dirSig:set(d)
				flush()
				-- For list & grid: main axis uses justify, cross axis uses align (unless pinned!)
				const expectListH = if case.pinH ~= nil
					then H_MAP[case.pinH]
					elseif d == "x" then H_MAP[case.justify]
					else H_MAP[case.align]
				const expectListV = if d == "y" then V_MAP[case.justify] else V_MAP[case.align]
				const expectGridH = if d == "x" then H_MAP[case.justify] else H_MAP[case.align]
				const expectGridV = if d == "y" then V_MAP[case.justify] else V_MAP[case.align]

				assertEq(list.HorizontalAlignment, expectListH, `list H align for dir={d}`)
				assertEq(list.VerticalAlignment, expectListV, `list V align for dir={d}`)
				assertEq(grid.HorizontalAlignment, expectGridH, `grid H align for dir={d}`)
				assertEq(grid.VerticalAlignment, expectGridV, `grid V align for dir={d}`)
			end

			assertEq(flex.FlexMode, env.Enum.UIFlexMode.Custom, "grow/shrink infers Custom FlexMode")
			assertNear(flex.GrowRatio, case.grow, 1e-5, "flex GrowRatio")
			assertNear(flex.ShrinkRatio, case.shrink, 1e-5, "flex ShrinkRatio")

			flexCfg:set({ grow = case.grow + 1, shrink = case.shrink + 0.5 })
			flush()
			assertNear(flex.GrowRatio, case.grow + 1, 1e-5, "reactive FlexConfig updated GrowRatio")

			list:Destroy()
			grid:Destroy()
			flex:Destroy()
		end)
	end, { trials = 35 })
end)

-- B116: Layout padding/corner/gradient fallback precedence holds across nil and reactive values
test("prop(layout): padding/corner/gradient fallback precedence holds across nil and reactive values", function()
	const gen = Prop.record({
		top = Prop.optional(Prop.int(0, 32), 0.4),
		y = Prop.optional(Prop.int(0, 32), 0.4),
		left = Prop.optional(Prop.int(0, 32), 0.4),
		x = Prop.optional(Prop.int(0, 32), 0.4),
		radius = Prop.optional(Prop.int(0, 24), 0.4),
		kpCount = Prop.int(2, 4),
	})

	Prop.forAll("layout-padding-corner-gradient", gen, function(case: { [string]: any })
		withCleanScope(function()
			const topSig = Flux.signal(case.top)
			const ySig = Flux.signal(case.y)
			const leftSig = Flux.signal(case.left)
			const xSig = Flux.signal(case.x)

			const pad = Flux.padding({ top = topSig, y = ySig, left = leftSig, x = xSig })
			const expectedTop = if case.top ~= nil then case.top elseif case.y ~= nil then case.y else 0
			const expectedLeft = if case.left ~= nil then case.left elseif case.x ~= nil then case.x else 0
			assertEq(pad.PaddingTop.Offset, expectedTop, "padding top > y > 0")
			assertEq(pad.PaddingLeft.Offset, expectedLeft, "padding left > x > 0")

			-- Switching top to nil falls back cleanly to y (or 0)
			topSig:set(nil)
			flush()
			assertEq(pad.PaddingTop.Offset, case.y or 0, "reactive nil top falls back to y or 0")

			-- Corner nil fallback defaults to 8
			const radSig = Flux.signal(case.radius)
			const cor = Flux.corner(radSig)
			assertEq(cor.CornerRadius.Offset, case.radius or 8, "corner fallback radius > 8")
			radSig:set(nil)
			flush()
			assertEq(cor.CornerRadius.Offset, 8, "corner reactive nil falls back to 8")

			-- Gradient keypoint passthrough preserves exact keypoint array
			const kps: { any } = {}
			for i = 1, case.kpCount do
				const t = (i - 1) / (case.kpCount - 1)
				kps[i] = env.Compat.NumberSequenceKeypoint.new(t, t * 0.5)
			end
			const grad = Flux.gradient({ transparency = kps })
			assertEq(#grad.Transparency.Keypoints, case.kpCount, "NumberSequenceKeypoint passthrough")

			pad:Destroy()
			cor:Destroy()
			grad:Destroy()
		end)
	end, { trials = 35 })
end)

-- B118, B119, B121: Responsive scaleOf/breakpointOf match pure math across random viewports, modes, and partial configs
test(
	"prop(responsive): scaleOf/breakpointOf match pure math across random viewports, modes, and partial configs",
	function()
		const gen = Prop.record({
			w = Prop.int(200, 3840),
			h = Prop.int(200, 2160),
			refW = Prop.int(640, 1920),
			refH = Prop.int(480, 1080),
			minS = Prop.float(0.25, 0.9),
			maxS = Prop.float(1.1, 3.0),
			mode = Prop.elements({ "min", "max", "width", "height" }),
			phoneBp = Prop.int(400, 700),
			tabletBp = Prop.int(800, 1400),
			nilViewport = Prop.bool(0.2),
		})

		Prop.forAll("responsive-scale-breakpoint-math", gen, function(case: { [string]: any })
			withCleanScope(function()
				const vpSig = Flux.signal(if case.nilViewport then nil else env.Vector2.new(case.w, case.h))
				const scaleNode = Responsive.scaleOf({
					viewport = vpSig,
					reference = env.Vector2.new(case.refW, case.refH),
					mode = case.mode,
					min = case.minS,
					max = case.maxS,
				})
				const bpNode = Responsive.breakpointOf({
					viewport = vpSig,
					breakpoints = { phone = case.phoneBp, tablet = case.tabletBp },
				})

				const effVp = if case.nilViewport then Responsive.viewport:peek() else env.Vector2.new(case.w, case.h)
				const rx = effVp.X / case.refW
				const ry = effVp.Y / case.refH
				const rawFactor = if case.mode == "width"
					then rx
					elseif case.mode == "height" then ry
					elseif case.mode == "max" then math.max(rx, ry)
					else math.min(rx, ry)
				const expectedScale = math.clamp(rawFactor, case.minS, case.maxS)
				assertNear(scaleNode(), expectedScale, 1e-5, `scaleOf({case.mode}) matches pure math`)

				const expectedBp = if effVp.X < case.phoneBp
					then "phone"
					elseif effVp.X < case.tabletBp then "tablet"
					else "desktop"
				assertEq(bpNode(), expectedBp, "breakpointOf matches monotonic thresholds")

				-- Unknown scale mode warns AT MOST ONCE per distinct mode name and falls back to "min" (B118)
				const unknownMode = `weird_mode_{case.refW}`
				const badScale = Responsive.scaleOf({
					viewport = vpSig,
					reference = env.Vector2.new(case.refW, case.refH),
					mode = unknownMode :: any,
					min = case.minS,
					max = case.maxS,
				})
				const w1 = env.warnings(function()
					assertNear(
						badScale(),
						math.clamp(math.min(rx, ry), case.minS, case.maxS),
						1e-5,
						"unknown mode falls back to min"
					)
				end)
				vpSig:set(env.Vector2.new(case.w + 10, case.h + 10))
				const w2 = env.warnings(function()
					const _ = badScale()
				end)
				assert(#w1 <= 1 and #w2 == 0, "unknown scale mode warns at most once per value")
			end)
		end, { trials = 35 })
	end
)

-- B120: Partial config overrides inherit live Responsive.config mutations
test("prop(responsive): partial config overrides inherit live Responsive.config mutations", function()
	const gen = Prop.record({
		pinnedPhone = Prop.int(300, 600),
		liveTablet1 = Prop.int(700, 1000),
		liveTablet2 = Prop.int(1100, 1500),
		probeWidth = Prop.int(650, 1600),
	})

	Prop.forAll("responsive-partial-config-live", gen, function(case: { [string]: any })
		const savedTablet = Responsive.config.breakpoints.tablet
		const ok, err = pcall(withCleanScope, function()
			const vp = Flux.signal(env.Vector2.new(case.probeWidth, 900))
			Responsive.config.breakpoints.tablet = case.liveTablet1

			-- Override ONLY `phone`; `tablet` must inherit live Responsive.config.breakpoints.tablet updates!
			const bp = Responsive.breakpointOf({
				viewport = vp,
				breakpoints = { phone = case.pinnedPhone },
			})

			const expected1 = if case.probeWidth < case.pinnedPhone
				then "phone"
				elseif case.probeWidth < case.liveTablet1 then "tablet"
				else "desktop"
			assertEq(bp(), expected1, "initial partial breakpoint matches")

			-- Mutating Responsive.config.breakpoints.tablet reactively updates bp while keeping pinnedPhone fixed
			Responsive.config.breakpoints.tablet = case.liveTablet2
			const expected2 = if case.probeWidth < case.pinnedPhone
				then "phone"
				elseif case.probeWidth < case.liveTablet2 then "tablet"
				else "desktop"
			assertEq(bp(), expected2, "live Responsive.config.breakpoints.tablet mutation inherited")
		end)
		Responsive.config.breakpoints.tablet = savedTablet
		if not ok then
			error(err, 0)
		end
	end, { trials = 35 })
end)
