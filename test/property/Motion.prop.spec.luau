--!strict
--[[
Property-based tests for Flux Motion and Color (Bugs B057-B070).
]]

const env: any = if game ~= nil
	then require(game:GetService("ReplicatedStorage"):WaitForChild("Flux.lib"):WaitForChild("env")) :: any
	else require("../lib/env") :: any
const Prop: any = if game ~= nil
	then require(game:GetService("ReplicatedStorage"):WaitForChild("Flux.lib"):WaitForChild("Prop")) :: any
	else require("../lib/Prop") :: any

const Flux = env.Flux
const Motion = Flux.Motion
const Color = Flux.Color
const sert = env.sert
const test = sert.test
const flush = Flux.flush

const function isFinite(n: number): boolean
	return n == n and n ~= math.huge and n ~= -math.huge
end

const function assertNear(a: number, b: number, eps: number, msg: string)
	if not isFinite(a) or not isFinite(b) or math.abs(a - b) > eps then
		error(`{msg}: expected {b} (±{eps}), got {a}`, 2)
	end
end

const function assertEq(actual: any, expected: any, msg: string)
	if actual ~= expected then
		if actual == actual or expected == expected then
			error(`{msg}: expected {Prop.format(expected)}, got {Prop.format(actual)}`, 2)
		end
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

-- B057: Springs stay finite and converge to exact target across damping regimes and impulses
test("prop(motion): springs stay finite and converge to exact target across damping regimes and impulses", function()
	const gen = Prop.record({
		startVal = Prop.float(-100, 100),
		goalVal = Prop.float(-100, 100),
		freq = Prop.float(1.5, 12),
		damping = Prop.oneOf({
			Prop.float(0.2, 0.9), -- underdamped
			Prop.constant(1.0), -- critically damped
			Prop.float(1.1, 3.0), -- overdamped
		}),
		impulse = Prop.float(-50, 50),
		dt = Prop.elements({ 1 / 120, 1 / 60, 1 / 30, 0.05 }),
	})

	Prop.forAll("motion-spring-convergence", gen, function(case: { [string]: any })
		withCleanScope(function()
			const sp = Flux.spring(case.startVal, case.freq, case.damping)
			sp:set(case.goalVal)
			sp:impulse(case.impulse)
			for _ = 1, 600 do
				Motion.step(case.dt)
				const v = sp:peek()
				assert(isFinite(v), `spring produced non-finite value {v}`)
				if v == case.goalVal then
					break
				end
			end
			-- Step extra time for heavily overdamped springs to finish settling
			for _ = 1, 20 do
				Motion.step(0.5)
				assert(isFinite(sp:peek()), "spring stayed finite on large dt")
			end
			assertNear(sp:peek(), case.goalVal, 1e-3, "spring converged to goal")
		end)
	end, { trials = 40 })
end)

-- B058, B066: Color3 SDR/HDR and ColorSequence/NumberSequence preserve gamut and keypoint invariants
test("prop(motion): Color3 SDR/HDR and ColorSequence/NumberSequence preserve gamut and keypoint invariants", function()
	const gen = Prop.record({
		r1 = Prop.float(0, 1),
		g1 = Prop.float(0, 1),
		b1 = Prop.float(0, 1),
		r2 = Prop.float(0, 1),
		g2 = Prop.float(0, 1),
		b2 = Prop.float(0, 1),
		hdrGain = Prop.float(1.5, 4.0),
		n1 = Prop.float(0, 1),
		n2 = Prop.float(0, 1),
	})

	Prop.forAll("motion-color-sequence-hdr", gen, function(case: { [string]: any })
		withCleanScope(function()
			const c1 = env.Color3.new(case.r1, case.g1, case.b1)
			const c2 = env.Color3.new(case.r2, case.g2, case.b2)

			-- 1. SDR Color3 spring (underdamped to force overshoot!) stays clamped in [0, 1]
			const sdr = Flux.spring(c1, 6, 0.35)
			sdr:set(c2)
			for _ = 1, 60 do
				Motion.step(1 / 60)
				const cur = sdr:peek()
				assert(
					cur.R >= -1e-6
						and cur.R <= 1 + 1e-6
						and cur.G >= -1e-6
						and cur.G <= 1 + 1e-6
						and cur.B >= -1e-6
						and cur.B <= 1 + 1e-6,
					`SDR spring escaped gamut: ({cur.R}, {cur.G}, {cur.B})`
				)
			end

			-- 2. HDR Color3 target preserves >1 channels and converges to HDR goal
			const hdrGoal = env.Color3.new(case.r2 * case.hdrGain + 1.1, case.g2, case.b2)
			const hdr = Flux.spring(c1, 8, 1)
			hdr:set(hdrGoal)
			for _ = 1, 180 do
				Motion.step(1 / 30)
			end
			const hdrFinal = hdr:peek()
			assertNear(hdrFinal.R, hdrGoal.R, 1e-2, "HDR R channel preserved and converged")

			-- 3. ColorSequence spring with overshoot stays valid & clamped in [0, 1]
			const cs1 = env.ColorSequence.new(c1, c2)
			const cs2 = env.ColorSequence.new(c2, c1)
			const csSp = Flux.spring(cs1, 6, 0.35)
			csSp:set(cs2)
			for _ = 1, 40 do
				Motion.step(1 / 60)
				const cur = csSp:peek()
				assertEq(#cur.Keypoints, 2, "ColorSequence keypoint count preserved")
				for _, kp in cur.Keypoints do
					assert(kp.Value.R >= 0 and kp.Value.R <= 1, "ColorSequence R in [0,1]")
					assert(kp.Value.G >= 0 and kp.Value.G <= 1, "ColorSequence G in [0,1]")
					assert(kp.Value.B >= 0 and kp.Value.B <= 1, "ColorSequence B in [0,1]")
				end
			end

			-- 4. NumberSequence tween lands on exact target
			const ns1 = env.NumberSequence.new(case.n1)
			const ns2 = env.NumberSequence.new(case.n2)
			const nsTw = Flux.tween(ns1, { Time = 0.2, EasingStyle = "Linear" })
			nsTw:set(ns2)
			Motion.step(0.25)
			assertNear(nsTw:peek().Keypoints[1].Value, case.n2, 1e-4, "NumberSequence tween converged")
		end)
	end, { trials = 30 })
end)

-- B059, B060, B062: Idle start, no-op retarget, :set/call return goal, and type mismatch rejection
test("prop(motion): idle start, no-op retarget, :set/call return goal, and type mismatch rejection", function()
	const gen = Prop.record({
		init = Prop.float(-50, 50),
		goal = Prop.float(-50, 50),
		useTween = Prop.bool(),
		badType = Prop.elements({ "vec2", "color", "string" }),
	})

	Prop.forAll("motion-idle-and-validation", gen, function(case: { [string]: any })
		withCleanScope(function()
			const m: any = if case.useTween
				then Flux.tween(case.init, { Time = 0.3, EasingStyle = "Linear" })
				else Flux.spring(case.init, 5, 1)

			-- Starts idle: stepping does not change value
			Motion.step(0.1)
			assertEq(m:peek(), case.init, "fresh motion starts idle")

			-- No-op retarget to same value stays idle and returns goal
			const sameRet = m:set(case.init)
			assertEq(sameRet, case.init, ":set returns goal on no-op")
			Motion.step(0.1)
			assertEq(m:peek(), case.init, "no-op retarget keeps value unchanged")

			-- Call sugar and :set return unwrapped goal
			const src = Flux.signal(case.goal)
			const ret1 = m:set(src)
			assertEq(ret1, case.goal, ":set unwraps and returns goal")
			const ret2 = m(case.goal)
			assertEq(ret2, case.goal, "call sugar returns goal")

			-- Type mismatch must error without corrupting motion
			const badVal: any = if case.badType == "vec2"
				then env.Vector2.new(1, 2)
				elseif case.badType == "color" then env.Color3.new(1, 0, 0)
				else "not_animatable"
			const okBad = pcall(function()
				m:set(badVal)
			end)
			assertEq(okBad, false, "mismatched datatype target must error")
			Motion.step(0.5)
			assert(isFinite(m:peek()), "motion stays healthy after rejected type mismatch")
		end)
	end, { trials = 40 })
end)

-- B061, B070: Color Oklab roundtrip, achromatic gray zero-chroma, mix endpoints, and gamut clamping
test("prop(color): Oklab roundtrip, achromatic gray zero-chroma, mix endpoints, and gamut clamping", function()
	const gen = Prop.record({
		r1 = Prop.float(0, 1),
		g1 = Prop.float(0, 1),
		b1 = Prop.float(0, 1),
		r2 = Prop.float(0, 1),
		g2 = Prop.float(0, 1),
		b2 = Prop.float(0, 1),
		gray = Prop.float(0, 1),
		t = Prop.float(0, 1),
	})

	Prop.forAll("color-oklab-invariants", gen, function(case: { [string]: any })
		const c1 = env.Color3.new(case.r1, case.g1, case.b1)
		const c2 = env.Color3.new(case.r2, case.g2, case.b2)

		-- 1. Oklab roundtrip is accurate and never yields negative clamped channels
		const lab1 = Color.Oklab.fromRGB(c1)
		const back1 = Color.Oklab.toRGB(lab1, true)
		assert(back1.R >= 0 and back1.G >= 0 and back1.B >= 0, "clamped oklabToSRGB never negative")
		assert(back1.R <= 1 and back1.G <= 1 and back1.B <= 1, "clamped oklabToSRGB <= 1")
		assertNear(back1.R, c1.R, 1e-3, "Oklab roundtrip R")
		assertNear(back1.G, c1.G, 1e-3, "Oklab roundtrip G")
		assertNear(back1.B, c1.B, 1e-3, "Oklab roundtrip B")

		-- 2. Achromatic grays have exact zero chroma (a == 0, b == 0)
		const grayC = env.Color3.new(case.gray, case.gray, case.gray)
		const grayLab = Color.Oklab.fromRGB(grayC)
		assertNear(grayLab.Y, 0, 1e-6, "achromatic gray Oklab a == 0")
		assertNear(grayLab.Z, 0, 1e-6, "achromatic gray Oklab b == 0")

		-- 3. Color.mix endpoints & in-gamut intermediate values
		const m0 = Color.mix(c1, c2, 0)
		const m1 = Color.mix(c1, c2, 1)
		const mid = Color.mix(c1, c2, case.t)
		assertNear(m0.R, c1.R, 1e-3, "mix(0) R")
		assertNear(m1.R, c2.R, 1e-3, "mix(1) R")
		assert(
			mid.R >= 0 and mid.R <= 1 and mid.G >= 0 and mid.G <= 1 and mid.B >= 0 and mid.B <= 1,
			"mix(t) stays in sRGB gamut"
		)
	end, { trials = 50 })
end)

-- B063, B064: Tweens honor DelayTime, RepeatCount, Reverses, mid-flight retarget, and exact endpoints
test("prop(motion): tweens honor DelayTime, RepeatCount, Reverses, mid-flight retarget, and exact endpoints", function()
	const gen = Prop.record({
		a = Prop.float(-100, 100),
		b = Prop.float(-100, 100),
		duration = Prop.float(0.1, 0.5),
		delay = Prop.float(0.05, 0.3),
		repeats = Prop.int(0, 3),
		reverses = Prop.bool(),
		substeps = Prop.int(3, 12),
	})

	Prop.forAll("motion-tween-boundaries", gen, function(case: { [string]: any })
		withCleanScope(function()
			const a = case.a
			const b = if math.abs(case.b - a) < 1 then a + 10 else case.b
			const tw = Flux.tween(a, {
				Time = case.duration,
				DelayTime = case.delay,
				RepeatCount = case.repeats,
				Reverses = case.reverses,
				EasingStyle = "Linear",
			})

			tw:set(b)

			-- 1. During DelayTime from rest, value must stay pinned at `a`
			Motion.step(case.delay * 0.5)
			assertNear(tw:peek(), a, 1e-6, "tween holds start during DelayTime from rest")

			-- Finish DelayTime
			Motion.step(case.delay * 0.5)

			-- Step through the full expected cycle duration in small substeps (exercises float rounding boundary!)
			const cycleDur = if case.reverses then case.duration * 2 else case.duration
			const totalRemaining = cycleDur + case.repeats * (case.delay + cycleDur)
			const dt = totalRemaining / case.substeps
			for _ = 1, case.substeps do
				Motion.step(dt)
				assert(isFinite(tw:peek()), "tween step finite")
			end
			const expectedEnd = if case.reverses then a else b
			assertNear(tw:peek(), expectedEnd, 1e-4, "tween completes cleanly at exact boundary without stalling")

			-- 2. Mid-flight retarget skips DelayTime!
			const tw2 = Flux.tween(0, { Time = 0.4, DelayTime = 0.5, EasingStyle = "Linear" })
			tw2:set(100)
			Motion.step(0.5) -- finish delay
			Motion.step(0.1) -- now mid-flight at 25
			const beforeRetarget = tw2:peek()
			assert(beforeRetarget > 10 and beforeRetarget < 90, "mid-flight before retarget")
			tw2:set(200)
			Motion.step(0.1) -- must move immediately, NOT wait 0.5s DelayTime!
			assert(tw2:peek() > beforeRetarget + 5, "mid-flight retarget skips DelayTime")
		end)
	end, { trials = 40 })
end)

-- B065: Multi-datatype (Vector2/Vector3/UDim2/Rect/CFrame) springs & tweens converge
test("prop(motion): multi-datatype (Vector2/Vector3/UDim2/Rect/CFrame) springs & tweens converge", function()
	const gen = Prop.record({
		x = Prop.float(-20, 20),
		y = Prop.float(-20, 20),
		z = Prop.float(-20, 20),
		angle = Prop.float(-math.pi, math.pi),
		useTween = Prop.bool(),
	})

	Prop.forAll("motion-multi-datatypes", gen, function(case: { [string]: any })
		withCleanScope(function()
			const function drive(initVal: any, goalVal: any): any
				const m: any = if case.useTween
					then Flux.tween(initVal, { Time = 0.2, EasingStyle = "Quad" })
					else Flux.spring(initVal, 10, 1)
				m:set(goalVal)
				for _ = 1, 60 do
					Motion.step(1 / 30)
				end
				return m:peek()
			end

			const v2Goal = env.Vector2.new(case.x, case.y)
			const v2Res = drive(env.Vector2.new(0, 0), v2Goal)
			assertNear(v2Res.X, v2Goal.X, 1e-2, "Vector2 X")
			assertNear(v2Res.Y, v2Goal.Y, 1e-2, "Vector2 Y")

			const u2Goal = env.UDim2.new(0.5, math.floor(case.x), 0.25, math.floor(case.y))
			const u2Res = drive(env.UDim2.new(0, 0, 0, 0), u2Goal)
			assertNear(u2Res.X.Scale, u2Goal.X.Scale, 1e-2, "UDim2 X.Scale")
			assertNear(u2Res.X.Offset, u2Goal.X.Offset, 1, "UDim2 X.Offset")

			const cfGoal = env.Compat.CFrame.new(case.x, case.y, case.z) * env.Compat.CFrame.Angles(0, case.angle, 0)
			const cfRes = drive(env.Compat.CFrame.new(0, 0, 0), cfGoal)
			assertNear(cfRes.X, cfGoal.X, 1e-1, "CFrame X")
			assertNear(cfRes.Y, cfGoal.Y, 1e-1, "CFrame Y")
			assertNear(cfRes.Z, cfGoal.Z, 1e-1, "CFrame Z")
		end)
	end, { trials = 30 })
end)

-- B067: nil-goal hydration, snap/setCurrent unwrapping, and destroyed motion safety
test("prop(motion): nil-goal hydration, snap/setCurrent unwrapping, and destroyed motion safety", function()
	const gen = Prop.record({
		firstVal = Prop.float(-50, 50),
		secondVal = Prop.float(-50, 50),
		snapVal = Prop.float(-50, 50),
		useTween = Prop.bool(),
	})

	Prop.forAll("motion-nil-hydration-and-snap", gen, function(case: { [string]: any })
		withCleanScope(function()
			const src = Flux.signal(nil :: number?)
			local m: any = nil
			env.warnings(function()
				m = if case.useTween
					then Flux.tween(src, { Time = 0.2, EasingStyle = "Linear" })
					else Flux.spring(src, 8, 1)
			end)
			assertEq(m:peek(), nil, "pending nil-goal motion starts nil")
			Motion.step(0.1)
			assertEq(m:peek(), nil, "pending motion stays nil while source is nil")

			-- Hydrate with first valid animatable value
			src:set(case.firstVal)
			flush()
			assertNear(m:peek(), case.firstVal, 1e-5, "hydrated immediately to first animatable value")

			-- Subsequent reactive change animates cleanly
			src:set(case.secondVal)
			flush()
			for _ = 1, 60 do
				Motion.step(1 / 30)
			end
			assertNear(m:peek(), case.secondVal, 1e-2, "animated after hydration")

			-- snap unwraps a signal argument
			const snapNode = Flux.signal(case.snapVal)
			m:snap(snapNode)
			assertNear(m:peek(), case.snapVal, 1e-5, "snap unwraps node and lands immediately")

			-- Destroyed motion :set warns and returns goal without crashing
			m:Destroy()
			env.warnings(function()
				const ret = m:set(case.firstVal)
				assertEq(ret, case.firstVal, "destroyed motion :set returns goal")
			end)
		end)
	end, { trials = 35 })
end)

-- B068, B069: reducedMotion snaps immediately unless opted out; NaN params and all easings stay finite
test("prop(motion): reducedMotion snaps immediately unless opted out; NaN params are sanitized", function()
	const styles = {
		"Linear",
		"Sine",
		"Quad",
		"Cubic",
		"Quart",
		"Quint",
		"Exponential",
		"Circular",
		"Back",
		"Bounce",
		"Elastic",
	}
	const dirs = { "In", "Out", "InOut" }
	const gen = Prop.record({
		startVal = Prop.float(-50, 50),
		goalVal = Prop.float(-50, 50),
		badFreq = Prop.elements({ 0 / 0, -5, 0 }),
		badDamp = Prop.elements({ 0 / 0, -2 }),
		style = Prop.elements(styles),
		dir = Prop.elements(dirs),
		reverses = Prop.bool(),
	})

	Prop.forAll("motion-reduced-and-sanitized", gen, function(case: { [string]: any })
		withCleanScope(function()
			const goal = if math.abs(case.goalVal - case.startVal) < 5 then case.startVal + 20 else case.goalVal

			-- 1. Global reducedMotion snaps regular springs/tweens, respects opt-out (reducedMotion = false)
			Flux.Responsive.reducedMotion:set(true)
			const spSnap = Flux.spring(case.startVal, 4, 1)
			const spOptOut = Flux.spring(case.startVal, 4, 1, nil, false)
			spSnap:set(goal)
			spOptOut:set(goal)
			assertNear(spSnap:peek(), goal, 1e-6, "reducedMotion snaps spring immediately")
			assertNear(spOptOut:peek(), case.startVal, 1e-6, "reducedMotion=false opt-out still animates")
			Flux.Responsive.reducedMotion:set(false)

			-- 2. NaN / negative spring parameters never produce NaN
			const badSp = Flux.spring(case.startVal, case.badFreq, case.badDamp)
			badSp:set(goal)
			for _ = 1, 10 do
				Motion.step(1 / 60)
				assert(isFinite(badSp:peek()), "sanitized spring never produces NaN")
			end

			-- 3. All analytical easing styles/directions stay finite across [0, 1] and reverses
			const tw = Flux.tween(case.startVal, {
				Time = 0.25,
				EasingStyle = case.style,
				EasingDirection = case.dir,
				Reverses = case.reverses,
			})
			tw:set(goal)
			for _ = 1, 20 do
				Motion.step(0.03)
				assert(isFinite(tw:peek()), `easing {case.style}/{case.dir} stayed finite`)
			end
		end)
	end, { trials = 40 })
end)

-- INV-26: Analytical springs stay numerically stable across extreme damping, extreme dt, and infinite goals
test("prop(motion): springs stay numerically stable across extreme damping, extreme dt, and infinite goals", function()
	const gen = Prop.record({
		goal = Prop.float(10, 500),
		freq = Prop.elements({ 0.5, 1, 4, 20 }),
		extremeDamp = Prop.elements({ 1e-4, 0.5, 1, 1e6, 1e9, 1e160 }),
		extremeDt = Prop.elements({ 1 / 60, 1, 1e6, 1e100, 1e308 }),
		infSign = Prop.elements({ 1, -1 }),
	})

	Prop.forAll("motion-inv26-spring-numerical-stability", gen, function(case: { [string]: any })
		withCleanScope(function()
			-- 1. Extreme damping with normal dt never produces NaN; large finite overdamped (1e6..1e9) makes forward progress
			const spDamp = Flux.spring(0, case.freq, case.extremeDamp)
			spDamp:set(case.goal)
			for _ = 1, 20 do
				Motion.step(1)
				const v = spDamp:peek()
				assert(v == v, `extreme damping {case.extremeDamp} produced NaN`)
			end
			if case.extremeDamp >= 1e6 and case.extremeDamp <= 1e9 then
				assert(spDamp:peek() > 0, `overdamped spring d={case.extremeDamp} froze at 0`)
			end

			-- 2. Extreme finite dt (up to 1e308) across all damping regimes never produces NaN
			const spDt = Flux.spring(0, case.freq, case.extremeDamp)
			spDt:set(case.goal)
			Motion.step(case.extremeDt)
			const vDt = spDt:peek()
			assert(vDt == vDt, `extreme dt={case.extremeDt} with d={case.extremeDamp} produced NaN`)

			-- 3. Infinite goal never produces NaN
			const spInf = Flux.spring(0, case.freq, 1)
			spInf:set(case.infSign * math.huge)
			Motion.step(1 / 60)
			const vInf = spInf:peek()
			assert(vInf == vInf, "infinite goal produced NaN")
		end)
	end, { trials = 40 })
end)

-- INV-27: Tween DelayTime = math.huge never produces NaN or leaks active tweens
test("prop(motion): tween DelayTime = math.huge never produces NaN or leaks active tweens", function()
	const gen = Prop.record({
		startVal = Prop.float(-100, 100),
		goalVal = Prop.float(-100, 100),
		duration = Prop.float(0.05, 1.0),
		stepDt = Prop.elements({ 1, 100, math.huge }),
	})

	Prop.forAll("motion-inv27-tween-inf-delay", gen, function(case: { [string]: any })
		withCleanScope(function()
			const goal = if math.abs(case.goalVal - case.startVal) < 1 then case.startVal + 10 else case.goalVal
			const tw = Flux.tween(case.startVal, {
				Time = case.duration,
				DelayTime = math.huge,
				EasingStyle = "Linear",
			})
			tw:set(goal)
			Motion.step(case.stepDt)
			const v1 = tw:peek()
			assert(v1 == v1, "DelayTime=math.huge tween must never produce NaN")
			Motion.step(math.huge)
			const v2 = tw:peek()
			assert(v2 == v2, "DelayTime=math.huge tween after step(math.huge) must never produce NaN")
			assertNear(v2, goal, 1e-4, "DelayTime=math.huge tween completes to exact goal without stalling")
		end)
	end, { trials = 35 })
end)
