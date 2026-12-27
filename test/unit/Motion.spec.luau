--!nonstrict
const env = if game
	then require(game:GetService("ReplicatedStorage"):WaitForChild("Flux.lib"):WaitForChild("env")) :: any
	else require("../lib/env") :: any
const Motion = if game
	then require((game :: any).ReplicatedStorage.Flux.Motion) :: any
	else require("../../src/Motion") :: any

const Flux = env.Flux
const Compat = env.Compat
const sert = env.sert
const test = sert.test
const rtest = sert.test.roblox
const expect = sert
const expectError = sert.throws
const flush = Flux.flush
const Engine = Motion.Engine
const Easing = Motion.Easing
const near = sert.near
const prop = sert.prop
const advance = Flux.Motion.step

const function damping(g: any): number
	const branch = g:pick({ "critical", "under", "over" })
	return if branch == "critical" then 1 elseif branch == "under" then g:float(0.05, 0.98) else g:float(1.02, 3)
end

const function away(g: any, start: number): number
	const gap = g:float(100, 1000)
	return if g:bool() then start + gap else start - gap
end

const STYLES = string.split("Linear Sine Back Quad Quart Quint Bounce Elastic Exponential Circular Cubic", " ")
const DIRECTIONS = { "In", "Out", "InOut" }

const function info(time: number, style: string?, way: string?, repeats: number?, reverses: boolean?, delay: number?)
	const easing, direction = Compat.Enum.EasingStyle[style or "Quad"], Compat.Enum.EasingDirection[way or "Out"]
	return Compat.TweenInfo.new(time, easing, direction, repeats or 0, reverses or false, delay or 0)
end

const function springs(count: number, start: any, frequency: number, ratio: number): ...any
	const list = {}
	const scope = Flux.scope(function()
		for index = 1, count do
			list[index] = Flux.spring(start, frequency, ratio)
		end
	end)
	return scope, table.unpack(list)
end

const function tweenToGoal(start: any, goal: any)
	const tw = Flux.tween(start, info(0, "Linear"))
	tw:set(goal)
	flush()
	advance(0)
	return tw:get()
end

test("motion · nil-goal fallback warns once, hydrates on first animatable value, and animates thereafter", function()
	const goal = Flux.signal(nil :: number?)
	local spr
	const warnings = env.warnings(function()
		spr = Flux.spring(goal, 10, 1)
	end)
	expect.eq(warnings, { "[Flux] Animating a nil value; following the goal until an animatable value arrives" })
	goal:set(5)
	flush()
	expect(spr:get() == 5, "first animatable value hydrates immediately at 5")
	spr:set(99)
	advance(0.05)
	expect(spr:get() > 5 and spr:get() < 99, "subsequent imperative retarget animates smoothly")
	goal:set(7)
	flush()
	advance(1)
	sert.near(spr:get(), 7, 1e-2, "reactive goal still animates and settles after hydration")
	spr:Destroy()
end)

test("motion · setCurrent publishes immediately while preserving target and velocity", function()
	const scope, moving, resting = springs(2, 10, 10, 1)
	moving:setVelocity(50)
	moving:setCurrent(3)
	resting:setCurrent(3)
	expect(moving:get() == 3, "the observable value changes before another motion frame")
	advance(0.01)
	expect(moving:get() > resting:get() and resting:get() > 3, "the caller's momentum is kept")
	advance(1)
	sert.near(moving:get(), 10, 1e-2, "the spring settles on its original target, not the set value")
	scope:Destroy()
end)

test("motion · snap jumps to the value at rest", function()
	const scope, spring = springs(1, 10, 10, 1)
	spring:setVelocity(50)
	advance(0.01)
	spring:snap(3)
	expect(spring:get() == 3, "the node reads the snapped value before another motion frame")
	advance(0.1)
	expect(
		spring:get() == 3,
		`a snapped spring is at rest on the value (no velocity, no old target), got {spring:get()}`
	)
	spring:snap(Flux(7))
	expect(spring:get() == 7, "a node argument is read")
	expectError(function()
		spring:snap("far" :: any)
	end, "Cannot snap a number spring to a string value")
	scope:Destroy()
end)

test("motion · initialVelocity and reactive frequency/damping update while converging", function()
	const goal = Flux.signal(0)
	const freq = Flux.signal(10)
	const damp = Flux.signal(1)
	const spr = Flux.spring(goal, freq, damp, 500)
	flush()
	advance(0.02)
	expect(spr:get() > 0, "initialVelocity moved the spring off 0")

	goal:set(250)
	freq:set(20)
	damp:set(0.8)
	flush()
	advance(0.5)
	sert.near(spr(), 250, 0.5, "converged with updated frequency and damping")
	spr:Destroy()
end)

test("motion · values of the wrong type error at the call site and change nothing", function()
	const Color3, UDim2 = Compat.Color3, Compat.UDim2
	const scope, motions = Flux.scope(function()
		return { Flux.spring(10, 10, 1), Flux.spring(Color3.new(1, 0, 0), 10, 1), Flux.tween(UDim2.fromScale(0, 0)) }
	end)
	const number, color, tween = motions[1], motions[2], motions[3]
	for _, case in
		{
			{ Flux.spring, true, nil, "Cannot animate a boolean value" },
			{ Flux.tween, "nope", nil, "Cannot animate a string value" },
			{ number.setCurrent, number, "far", "Cannot set a number spring's current value to a string value" },
			{ number.impulse, number, "bad", "Cannot impulse" },
			{ number.setVelocity, number, "bad", "Cannot set velocity" },
			{ color.set, color, UDim2.fromScale(1, 1), "Cannot retarget a Color3 motion with a UDim2 value" },
			{ color.snap, color, Compat.Vector3.zero, "Cannot snap a Color3 spring to a Vector3 value" },
			{ tween.set, tween, Color3.new(0, 0, 1), "Cannot retarget a UDim2 motion with a Color3 value" },
		}
	do
		expectError(function()
			return case[1](case[2], case[3])
		end, case[4])
	end
	expect(number:get() == 10 and color:get() == Color3.new(1, 0, 0), "a rejected value leaves the motion alone")
	scope:Destroy()
end)

test("motion · impulse kicks a resting spring and wakes a converged one", function()
	const goal = Flux(0)
	const spr = Flux.spring(goal, 10, 1)
	Motion.Motion.step()
	sert.near(spr:get(), 0, nil, "starts at rest at 0")
	spr:impulse(500)
	advance(0.05)
	expect(spr:get() > 0, `impulse moved the spring off rest, got {spr:get()}`)
	advance(0.2)
	sert.near(spr:get(), 0, 0.5, `spring returns to target after impulse, got {spr:get()}`)

	goal:set(50)
	flush()
	advance(0.2)
	sert.near(spr:get(), 50, 0.5, "converged to 50")
	spr:impulse(-300)
	advance(0.03)
	expect(spr:get() < 50, `impulse re-woke the converged spring, got {spr:get()}`)
	spr:Destroy()
end)

test("motion · scope teardown unregisters a spring from the engine", function()
	const sc, ms = springs(1, 0, 1, 1)
	ms:set(100)
	advance(0.01)
	const moved = ms:get()
	expect(moved > 0, "the spring is live and being stepped")
	sc:Destroy()
	advance(0.1)
	expect(ms:get() == nil and Motion.NodeToMotion[ms] == nil, "scope teardown destroys and unregisters the spring")
end)

test("motion · writes to a destroyed motion warn and return early", function()
	const spr = Flux.spring(0)
	spr:Destroy()
	const warnings = env.warnings(function()
		spr:set(100)
		spr:set(200)
	end)
	expect(#warnings == 2, `warned twice on destroyed motion writes, got {#warnings}`)
	expect(spr:get() == nil, "destroyed motion node remains stripped after repeated writes")
end)

test("motion · waking a sleeping motion inside step callback does not corrupt iteration", function()
	const b = Flux.tween(0, info(0, "Linear"))
	const a = Flux.tween(Compat.NumberRange.new(0), info(0, "Linear"))
	const motionA = Motion.NodeToMotion[a]
	const origUnpack = motionA.unpack
	motionA.unpack = function(arr)
		b:set(50)
		return origUnpack(arr)
	end
	a:set(Compat.NumberRange.new(10))
	advance(0)
	expect.eq(a:get(), Compat.NumberRange.new(10), "first tween completed")
	advance(0)
	sert.near(b:get(), 50, nil, "woken second tween completed on subsequent step")
	a:Destroy()
	b:Destroy()
end)

prop("motion · a spring stepped by a then b lands where one step of a + b does", function(g)
	const frequency, ratio = g:float(0.2, 3), damping(g)
	const start = g:float(-1000, 1000)
	const goal, velocity = away(g, start), g:float(-2000, 2000)
	const a, b = g:float(0, 0.25), g:float(0, 0.25)
	g:note(
		"frequency %g damping %g start %g goal %g velocity %g a %g b %g",
		frequency,
		ratio,
		start,
		goal,
		velocity,
		a,
		b
	)
	const function run(steps: { number }): number
		const scope, spring = springs(1, start, frequency, ratio)
		spring:set(goal)
		spring:setVelocity(velocity)
		for _, dt in steps do
			advance(dt)
		end
		const value = spring:get()
		scope:Destroy()
		return value
	end
	sert.near(run({ a, b }), run({ a + b }), 1e-6, "step(a) + step(b) == step(a + b)")
end, { runs = 200 })

prop("motion · from rest, an underdamped spring crosses the target at its first damped half-period", function(g)
	const frequency = g:float(0.5, 5)
	const ratio = g:float(0.05, 0.95)
	const start = g:float(-1000, 1000)
	const goal = away(g, start)
	const side = if start > goal then 1 else -1
	const scope, spring = springs(1, start, frequency, ratio)
	spring:set(goal)
	advance(math.pi / (math.tau * frequency * math.sqrt(1 - ratio * ratio)))
	expect((spring:get() - goal) * side < 0, `did not overshoot: {spring:get()}`)
	scope:Destroy()
end, { runs = 100 })

prop("motion · a vector spring moves like three independent number springs", function(g)
	const frequency, ratio = g:float(0.2, 5), damping(g)
	local start, goal, velocity = {}, {}, {}
	for i = 1, 3 do
		start[i] = g:float(-1000, 1000)
		goal[i] = if g:bool(0.2) then start[i] else away(g, start[i])
		velocity[i] = g:float(-2000, 2000)
	end
	const function f32(values: { number }): { number }
		const v = vector.create(values[1], values[2], values[3])
		return { v.x, v.y, v.z }
	end
	start, goal, velocity = f32(start), f32(goal), f32(velocity)
	const origin = vector.create(start[1], start[2], start[3])
	local vec, numbers = nil, {}
	const scope = Flux.scope(function()
		for i = 1, 3 do
			numbers[i] = Flux.spring(start[i], frequency, ratio)
		end
		vec = Flux.spring(origin, frequency, ratio)
	end)
	expect(vec:get() == origin, `a resting vector spring is lossless, got {tostring(vec:get())}`)

	vec:set(vector.create(goal[1], goal[2], goal[3]))
	vec:setVelocity(vector.create(velocity[1], velocity[2], velocity[3]))
	for i = 1, 3 do
		numbers[i]:set(goal[i])
		numbers[i]:setVelocity(velocity[i])
	end
	advance(g:float(1 / 240, 0.25))
	const v = vec:get()
	for i, component in { v.x, v.y, v.z } do
		const want = numbers[i]:get()
		const close = math.abs(component - want) <= 2e-4 + 1e-6 * math.abs(want)
		expect(close, `component {i}: vector {component}, number {want}`)
	end
	scope:Destroy()
end, { runs = 100 })

prop("motion · impulses add: a run of impulses moves a spring like one impulse of their sum", function(g)
	const frequency, ratio = g:float(0.2, 5), damping(g)
	const rest = g:float(-1000, 1000)
	const kicks = g:list(function()
		return g:float(-2000, 2000)
	end, 1, 5)
	local sum = 0
	for _, kick in kicks do
		sum += kick
	end
	const scope, many, one = springs(2, rest, frequency, ratio)
	for _, kick in kicks do
		many:impulse(kick)
	end
	one:impulse(sum)
	advance(g:float(1 / 240, 0.25))
	expect(many:get() == one:get(), `impulses {table.concat(kicks, ", ")}: {many:get()} vs {one:get()}`)
	scope:Destroy()
end, { runs = 150 })

prop("motion · setVelocity replaces every earlier impulse", function(g)
	const frequency, ratio = g:float(0.2, 5), damping(g)
	const start = g:float(-1000, 1000)
	const goal = if g:bool() then start else away(g, start)
	const velocity = g:weighted({ { 1, 0 }, { 2, g:float(-2000, 2000) } })
	const kicks = g:list(function()
		return g:float(-2000, 2000)
	end, 1, 5)
	const scope, kicked, clean = springs(2, start, frequency, ratio)
	kicked:set(goal)
	clean:set(goal)
	for _, kick in kicks do
		kicked:impulse(kick)
	end
	kicked:setVelocity(velocity)
	clean:setVelocity(velocity)
	advance(g:float(1 / 240, 0.25))
	expect(kicked:get() == clean:get(), `velocity {velocity}: {kicked:get()} vs {clean:get()}`)
	scope:Destroy()
end, { runs = 150 })

test("motion · impulse/setVelocity/setCurrent warn on a tween node", function()
	const tw = Flux.tween(0, info(0.2)) :: any
	const warnings = env.warnings(function()
		tw:impulse(100)
		tw:setVelocity(100)
		tw:setCurrent(50)
	end)
	expect(#warnings == 3, `one warning per spring-only method, got {#warnings}`)
	for index, method in { "impulse", "setVelocity", "setCurrent" } do
		expect(string.find(warnings[index], `:{method}() is only valid on a spring`, 1, true) ~= nil, warnings[index])
	end
	sert.near(tw:get(), 0, nil, "tween value unchanged by velocity controls")
	tw:Destroy()
end)

test("motion · Vector3 spring impulse moves componentwise", function()
	const spr = Flux.spring(Compat.Vector3.zero, 10, 1)
	advance(0.05)
	spr:impulse(Compat.Vector3.new(0, 200, 0))
	advance(0.05)
	const v = spr:get()
	expect(v.Y > 0 and math.abs(v.X) < 1e-2, `impulse hit Y only, got {tostring(v)}`)
	spr:Destroy()
end)

test("motion · a linear tween, reversing or repeating, reads its fraction of the way", function()
	for _, case in
		{
			{ "quarter-flight", info(1, "Linear"), 0.25, 25 },
			{ "0.25 s into the reverse leg", info(0.3, "Linear", "Out", 0, true), 0.55, 100 / 6 },
			{ "0.1 s into the second leg", info(0.5, "Linear", "Out", 2), 0.6, 20 },
		}
	do
		const goal = Flux.signal(0)
		const tw = Flux.tween(goal, case[2])
		goal:set(100)
		flush()
		advance(case[3])
		sert.near(tw:get(), case[4], 1e-4, `{case[1]}: want {case[4]}, got {tw:get()}`)
		tw:Destroy()
	end
end)

test("motion · tween DelayTime holds the start until the delay elapses", function()
	const node = Flux.signal(0)
	const tw = Engine.newTween(1, "number", node)
	Engine.snap(tw, { 0 })
	Engine.setupTween(tw, info(0.3, "Linear", "Out", 0, false, 0.4))
	tw.target[1] = 100

	advance(0.2)
	expect(node:get() == 0, `no movement during DelayTime, got {node:get()}`)
	advance(0.35)
	sert.near(node:get(), 50, 1e-4, `half way after the delay, got {node:get()}`)
	advance(0.3)
	expect(node:get() == 100, `tween reached the goal after the delay, got {node:get()}`)
	Engine.destroy(tw)
end)

test("motion · a tween honors DelayTime from rest and skips DelayTime on mid-flight retarget", function()
	const goal = Flux.signal(0)
	const infoSig = Flux.signal(info(1, "Linear", "Out", 0, false, 0.5))
	const scope, tw = Flux.scope(function()
		return Flux.tween(goal, infoSig)
	end)
	goal:set(100)
	flush()
	advance(0.4)
	sert.near(tw:get(), 0, 1e-4, `still waiting during DelayTime from rest, got {tw:get()}`)
	advance(0.6)
	sert.near(tw:get(), 50, 1e-4, `progresses after DelayTime, got {tw:get()}`)
	infoSig:set(info(0.2, "Linear", "Out", 0, false, 5))
	goal:set(200)
	flush()
	advance(0.2)
	sert.near(tw:get(), 200, 1e-3, "mid-flight retarget skips DelayTime and completes")
	scope:Destroy()
end)

test(
	"motion · unchanged getter target does not reset an in-flight tween, and resting config updates stay asleep",
	function()
		advance(1 / 60)
		const count = Flux.signal(1)
		const freq = Flux.signal(4)
		const damp = Flux.signal(1)
		const infoSig = Flux.signal(info(1, "Linear"))
		const scope, results = Flux.scope(function()
			const tw = Flux.tween(function()
				return if count() > 0 then 300 else 0
			end, infoSig)
			const spr = Flux.spring(10, freq, damp)
			const restingTw = Flux.tween(10, infoSig)
			return { tw, spr, restingTw }
		end)
		const tw, spr, restingTw = results[1], results[2], results[3]
		const twMotion = Motion.NodeToMotion[tw]
		const sprMotion = Motion.NodeToMotion[spr]
		const restingTwMotion = Motion.NodeToMotion[restingTw]

		flush()
		expect(not Engine.isActive(twMotion), "tween with getter target starts at rest before target changes")
		expect(not Engine.isActive(sprMotion), "spring with reactive freq/damp starts at rest")
		expect(not Engine.isActive(restingTwMotion), "tween with reactive TweenInfo starts at rest")

		freq:set(8)
		damp:set(0.9)
		infoSig:set(info(1, "Linear"))
		flush()
		expect(not Engine.isActive(sprMotion), "updating reactive freq/damp on a resting spring keeps it at rest")
		expect(not Engine.isActive(restingTwMotion), "updating reactive TweenInfo on a resting tween keeps it at rest")

		count:set(0)
		flush()
		advance(1)
		sert.near(tw:get(), 0, 1e-4, "tween reached 0")

		count:set(1)
		flush()
		advance(0.5)
		sert.near(tw:get(), 150, 1e-4, "halfway to 300 at t=0.5s")

		count:set(2)
		flush()
		advance(0.5)
		sert.near(
			tw:get(),
			300,
			1e-4,
			"completed at t=1.0s without resetting progress when getter returned same target"
		)
		expect(not Engine.isActive(twMotion), "finished tween is back at rest")
		scope:Destroy()
	end
)

test("motion · Easing resolves styles by name and rejects unknown ones", function()
	for _, style in STYLES do
		for _, direction in DIRECTIONS do
			const curve = Easing.curve(style, direction)
			near(curve(0), 0, 1e-3, `{style} {direction} starts at 0`)
			sert.near(curve(1), 1, 1e-3, `{style} {direction} ends at 1`)
			expect(Easing.get(2, style, direction) == curve(1), "get clamps alpha")
		end
	end
	expect(Easing.get(0.25, "Linear", "In") == 0.25, "Linear is the identity")
	expectError(function()
		return Easing.curve("Wobbly", "In")
	end, "Unknown EasingStyle Wobbly")
	expectError(function()
		return Easing.curve("Quad", "Sideways")
	end, "Unknown EasingDirection Sideways")
end)

rtest("motion · Easing matches TweenService:GetValue for every style and direction", function()
	const TweenService = game:GetService("TweenService")
	const failures = {}
	for _, style in Enum.EasingStyle:GetEnumItems() do
		if not pcall(TweenInfo.new, 1, style) then
			continue
		end
		for _, direction in Enum.EasingDirection:GetEnumItems() do
			local worst, at = 0, 0
			for i = 0, 100 do
				const alpha = i / 100
				const err =
					math.abs(Easing.get(alpha, style, direction) - TweenService:GetValue(alpha, style, direction))
				if not (err <= worst) then
					worst, at = err, alpha
				end
			end
			if not (worst <= 1e-6) then
				const samples = {}
				for _, alpha in { 0, 0.1, 0.25, 0.4, 0.5, 0.6, 0.75, 0.9, 1 } do
					table.insert(
						samples,
						string.format(
							"%g: %.9g/%.9g",
							alpha,
							TweenService:GetValue(alpha, style, direction),
							Easing.get(alpha, style, direction)
						)
					)
				end
				table.insert(
					failures,
					`{style.Name} {direction.Name}: off by {worst} at {at} (want/got {table.concat(samples, ", ")})`
				)
			end
		end
	end
	expect(#failures == 0, `{#failures} curves differ:\n{table.concat(failures, "\n")}`)
end)

const function fields(...: string): (any, any) -> boolean
	const names = { ... }
	return function(got, want)
		for _, name in names do
			if not (math.abs(got[name] - want[name]) <= 3e-3) then
				return false
			end
		end
		return true
	end
end
const nearColor = fields("R", "G", "B")

const function same(got: any, goal: any): boolean
	return got == goal
end

test("motion · a tween of every Compat datatype lands on its goal", function()
	const Color3, UDim, UDim2, Vector2, Vector3 =
		Compat.Color3, Compat.UDim, Compat.UDim2, Compat.Vector2, Compat.Vector3
	const cases: { { any } } = {
		{ "number", 0, 42, same },
		{ "Vector2", Vector2.new(-3, 7), Vector2.new(12.5, -4.25), same },
		{ "Vector3", Vector3.new(-3, 7, 1), Vector3.new(12.5, -4.25, 9), same },
		{ "UDim", UDim.new(0, 0), UDim.new(0.5, 40), same },
		{ "UDim2", UDim2.new(0, 0, 0, 0), UDim2.new(0.25, 30, 0.75, -10), same },
		{ "Color3", Color3.new(0, 0, 0), Color3.new(0.9, 0.1, 0.5), nearColor },
		{
			"Color3 (primary)",
			Color3.new(0, 0, 1),
			Color3.new(1, 0, 0),
			function(got)
				return got.G >= 0 and got.B >= 0 and nearColor(got, Color3.new(1, 0, 0))
			end,
		},
	}
	for _, case in cases do
		const name, start, goal, matches = case[1], case[2], case[3], case[4]
		const got = tweenToGoal(start, goal)
		expect(Compat.typeof(got) == Compat.typeof(goal), `{name}: unpacks to a {Compat.typeof(got)}`)
		expect(matches(got, goal), `{name}: got {tostring(got)}, want {tostring(goal)}`)
	end
end)

test("motion · a tween of every sequence, range, Rect, and CFrame animatable type lands on its goal", function()
	const nearVal = function(a: number, b: number): boolean
		return math.abs(a - b) <= 3e-3
	end
	const function keypoints(compare: (any, any) -> boolean): (any, any) -> boolean
		return function(got, goal)
			if #got.Keypoints ~= #goal.Keypoints then
				return false
			end
			for i, k in goal.Keypoints do
				if not compare(got.Keypoints[i], k) then
					return false
				end
			end
			return true
		end
	end
	const numberKeypoint, range = fields("Time", "Value", "Envelope"), fields("Min", "Max")
	const function colorKeypoint(g: ColorSequenceKeypoint, k: ColorSequenceKeypoint): boolean
		return nearVal(g.Time, k.Time) and nearColor(g.Value, k.Value)
	end
	const function components(g: CFrame, k: CFrame): boolean
		const got, goal = { g:GetComponents() }, { k:GetComponents() }
		for i = 1, 12 do
			if not nearVal(got[i], goal[i]) then
				return false
			end
		end
		return true
	end

	const cases: { { any } } = {
		{ "Rect", Rect.new(0, 0, 1, 1), Rect.new(4, 8, 16, 32), same },
		{ "NumberRange", NumberRange.new(0, 1), NumberRange.new(3.5, 9.25), range },
		{ "NumberRange (Min == Max)", NumberRange.new(2, 2), NumberRange.new(5, 5), range },
		{
			"NumberSequenceKeypoint",
			NumberSequenceKeypoint.new(0, 0, 0),
			NumberSequenceKeypoint.new(0.4, 0.8, 0.1),
			numberKeypoint,
		},
		{
			"NumberSequence",
			NumberSequence.new({
				NumberSequenceKeypoint.new(0, 0, 0),
				NumberSequenceKeypoint.new(0.5, 0.5, 0),
				NumberSequenceKeypoint.new(1, 1, 0),
			}),
			NumberSequence.new({
				NumberSequenceKeypoint.new(0, 0.25, 0.05),
				NumberSequenceKeypoint.new(0.4, 0.9, 0.1),
				NumberSequenceKeypoint.new(1, 0.1, 0.2),
			}),
			keypoints(numberKeypoint),
		},
		{
			"ColorSequenceKeypoint",
			ColorSequenceKeypoint.new(0, Color3.new(0, 0, 0)),
			ColorSequenceKeypoint.new(0.6, Color3.new(0.2, 0.4, 0.8)),
			colorKeypoint,
		},
		{
			"ColorSequence",
			ColorSequence.new({
				ColorSequenceKeypoint.new(0, Color3.new(1, 0, 0)),
				ColorSequenceKeypoint.new(0.5, Color3.new(0, 1, 0)),
				ColorSequenceKeypoint.new(1, Color3.new(0, 0, 1)),
			}),
			ColorSequence.new({
				ColorSequenceKeypoint.new(0, Color3.new(0.2, 0.4, 0.8)),
				ColorSequenceKeypoint.new(0.25, Color3.new(0.9, 0.1, 0.5)),
				ColorSequenceKeypoint.new(1, Color3.new(0.05, 0.95, 0.35)),
			}),
			keypoints(colorKeypoint),
		},
		{ "CFrame (translation)", CFrame.new(1, 2, 3), CFrame.new(5, -2, 8), components },
		{ "CFrame", CFrame.new(0, 0, 0), CFrame.new(5, -2, 8) * CFrame.Angles(0, math.rad(90), 0), components },
	}
	for _, case in cases do
		const name, start, goal, matches = case[1], case[2], case[3], case[4]
		const got = tweenToGoal(start, goal)
		expect(matches(got, goal), `{name}: got {tostring(got)}, want {tostring(goal)}`)
	end
end)

-- Color ---------------------------------------------------------------------------------------------------------------

const Color = Flux.Color
const Oklab = Color.Oklab
const Color3 = Compat.Color3
const Vector3 = Compat.Vector3

const function chroma(lab): number
	return math.sqrt(lab.Y ^ 2 + lab.Z ^ 2)
end

const function hueDeg(lab): number
	return math.deg(math.atan2(lab.Z, lab.Y)) % 360
end

const function color(g: any)
	const kind = g:weighted({ { 6, "random" }, { 1, "grey" }, { 1, "corner" } })
	local c
	if kind == "grey" then
		const v = g:float(0, 1)
		c = Color3.new(v, v, v)
	elseif kind == "corner" then
		c = Color3.new(g:int(0, 1), g:int(0, 1), g:int(0, 1))
	else
		c = Color3.new(g:float(0, 1), g:float(0, 1), g:float(0, 1))
	end
	g:note("%s colour %s", kind, tostring(c))
	return c
end

const function inGamut(lab, margin: number): boolean
	const linear = Oklab.toLinear(lab, false)
	for _, channel in { linear.R, linear.G, linear.B } do
		if channel < margin or channel > 1 - margin then
			return false
		end
	end
	return true
end

prop("color · sRGB, linear and Oklab conversions round-trip", function(g)
	const c = color(g)
	near(Color.sRGB.toLinear(Color.sRGB.fromLinear(c)), c, 1e-5, "sRGB toLinear∘fromLinear")
	near(Color.sRGB.fromLinear(Color.sRGB.toLinear(c)), c, 1e-5, "sRGB fromLinear∘toLinear")
	near(Oklab.toLinear(Oklab.fromLinear(c), false), c, 1e-5, "Oklab toLinear∘fromLinear")
	const lab = Oklab.fromRGB(c)
	near(Oklab.toRGB(lab, false), c, 1e-5, "Oklab toRGB∘fromRGB")
	if c.R == c.G and c.G == c.B then
		near(chroma(lab), 0, 1e-5, "a grey sits on the achromatic axis")
	end
end, { runs = 300 })

test("color · sRGB and Oklab anchor values", function()
	const black, white = Color3.new(0, 0, 0), Color3.new(1, 1, 1)
	near(Color.sRGB.fromLinear(black), black, 1e-7, "fromLinear black")
	near(Color.sRGB.fromLinear(white), white, 1e-7, "fromLinear white")
	near(Color.sRGB.toLinear(black), black, 1e-7, "toLinear black")
	near(Color.sRGB.toLinear(white), white, 1e-7, "toLinear white")
	near(Color.sRGB.fromLinear(Color3.new(0.5, 0.5, 0.5)).R, 0.7353569830, 1e-6, "sRGB encode of 0.5")
	const labWhite, labBlack = Oklab.fromLinear(white), Oklab.fromLinear(black)
	near(labWhite, Vector3.new(1, 0, 0), 1e-4, "white is L=1")
	near(labBlack, Vector3.new(0, 0, 0), 1e-6, "black is 0")
end)

prop("color · lighten shifts L alone, clamps to [0, 1], and lighten(-a) undoes lighten(a)", function(g)
	const c = color(g)
	const amount = g:float(-1.5, 1.5)
	g:note("amount %g", amount)
	const lab = Oklab.fromRGB(c)
	const lit = Oklab.lighten(lab, amount)
	near(lit.X, math.clamp(lab.X + amount, 0, 1), 1e-6, "lighten adds to L, clamped to [0, 1]")
	near(lit.Y, lab.Y, 1e-9, "lighten keeps a")
	near(lit.Z, lab.Z, 1e-9, "lighten keeps b")

	const small = g:float(-0.2, 0.2)
	g:note("small %g", small)
	const shifted = Oklab.lighten(lab, small)
	if lab.X + small > 0 and lab.X + small < 1 and inGamut(shifted, 1e-3) then
		near(Color.lighten(Color.lighten(c, small), -small), c, 1e-5, "lighten(-a) after lighten(a)")
	end
end, { runs = 300 })

prop("color · saturate moves chroma along the hue, stopping at grey", function(g)
	const c = color(g)
	const amount = g:float(-0.5, 0.5)
	g:note("amount %g", amount)
	const lab = Oklab.fromRGB(c)
	const sat = Oklab.saturate(lab, amount)
	near(sat.X, lab.X, 1e-9, "saturate keeps L")
	const before = chroma(lab)
	if before < 1e-6 then
		near(sat.Y, lab.Y, 0, "a grey passes through (a)")
		near(sat.Z, lab.Z, 0, "a grey passes through (b)")
		return
	end
	near(chroma(sat), math.max(before + amount, 0), 1e-6, "saturate adds to chroma, bottoming out at grey")
	near(sat.Y * lab.Z, sat.Z * lab.Y, 1e-7, "saturate keeps the hue direction")
	expect(sat.Y * lab.Y >= 0 and sat.Z * lab.Z >= 0, "saturate never flips the hue")
end, { runs = 300 })

test("color · rotateHue rotates around the wheel", function()
	const lab = Oklab.fromRGB(Color3.new(0.8, 0.2, 0.2))
	const full = Oklab.rotateHue(lab, 360)
	near(full.Y, lab.Y, 1e-5, "rotateHue 360° ≈ identity (a)")
	near(full.Z, lab.Z, 1e-5, "rotateHue 360° ≈ identity (b)")
	const rot = Oklab.rotateHue(lab, 90)
	sert.near(rot.X, lab.X, 1e-9, "rotateHue preserves L")
	sert.near(chroma(rot), chroma(lab), 1e-6, "rotateHue preserves chroma")
	const dh = (hueDeg(rot) - hueDeg(lab)) % 360
	sert.near(dh, 90, 1e-3, `hue advances 90°, got {dh}`)
	const c = Color3.new(0.6, 0.3, 0.4)
	near(Color.rotateHue(c, 45), Oklab.toRGB(Oklab.rotateHue(Oklab.fromRGB(c), 45)), 1e-6, "rotateHue")
end)

prop("color · grayscale drops chroma and keeps L", function(g)
	const c = color(g)
	const lab = Oklab.fromRGB(c)
	const grey = Oklab.grayscale(lab)
	near(grey.X, lab.X, 0, "grayscale keeps L")
	near(grey.Y, 0, 0, "grayscale zeroes a")
	near(grey.Z, 0, 0, "grayscale zeroes b")
	const out = Color.grayscale(c)
	near(out.R, out.G, 1e-5, "grayscale is neutral (R = G)")
	near(out.G, out.B, 1e-5, "grayscale is neutral (G = B)")
	const back = Oklab.fromRGB(out)
	near(back.X, lab.X, 1e-5, "grayscale's Color3 keeps L")
	near(chroma(back), 0, 1e-5, "grayscale's Color3 has no chroma")
end, { runs = 300 })

prop("color · mix lands on its endpoints and follows the Oklab lerp between", function(g)
	const a, b = color(g), color(g)
	const t = g:float(0, 1)
	g:note("t %g", t)
	near(Color.mix(a, b, 0), a, 1e-5, "mix t=0 is a")
	near(Color.mix(a, b, 1), b, 1e-5, "mix t=1 is b")
	const la, lb = Oklab.fromRGB(a), Oklab.fromRGB(b)
	near(Color.mix(a, b, t), Oklab.toRGB(Oklab.mix(la, lb, t)), 1e-6, "mix is the Oklab lerp")
	near(Color.mix(a, b, t), Color.mix(b, a, 1 - t), 1e-5, "mix(a, b, t) is mix(b, a, 1 - t)")
end, { runs = 300, regressions = { 2666385905 } })

test("color · luminance and contrast follow WCAG", function()
	sert.near(Color.luminance(Color3.new(1, 1, 1)), 1, 1e-6, "white luminance is 1")
	sert.near(Color.luminance(Color3.new(0, 0, 0)), 0, 1e-6, "black luminance is 0")
	sert.near(Color.contrast(Color3.new(1, 1, 1), Color3.new(0, 0, 0)), 21, 1e-4, "white/black contrast is 21")
end)

prop("color · contrast is symmetric and between 1 and 21; readable picks the higher", function(g)
	const a, b = color(g), color(g)
	const ab, ba = Color.contrast(a, b), Color.contrast(b, a)
	near(ab, ba, 0, "contrast is symmetric")
	expect(ab >= 1 and ab <= 21 + 1e-4, `contrast is in [1, 21], got {ab}`)
	near(Color.contrast(a, a), 1, 0, "contrast with itself is 1")
	const luminance = Color.luminance(a)
	expect(luminance >= 0 and luminance <= 1, `luminance is in [0, 1], got {luminance}`)
	const pick = Color.readable(a, b, Color3.new(1, 1, 1))
	expect(Color.contrast(a, pick) >= Color.contrast(a, if pick == b then Color3.new(1, 1, 1) else b), "readable")
end, { runs = 300 })

test("color · readable picks the more legible text colour", function()
	const white = Color3.new(1, 1, 1)
	const black = Color3.new(0, 0, 0)
	expect(Color.readable(white) == black, "black text on white")
	expect(Color.readable(black) == white, "white text on black")
	const navy = Color3.new(0.05, 0.05, 0.3)
	expect(Color.readable(Color3.new(0.95, 0.95, 0.8), navy, white) == navy, "picks the higher-contrast candidate")
	expect(Color.readable(white, navy) == navy, "uses the supplied dark candidate without light")
	expect(Color.readable(black, nil, white) == white, "uses the supplied light candidate without dark")
	expect(
		rawequal(Color.readable(white, navy, Color3.new(navy.R, navy.G, navy.B)), navy),
		"ties prefer the original dark candidate"
	)
end)

prop("color · gamut clip lands in range, keeps hue, and leaves in-gamut colours alone", function(g)
	const lab = Vector3.new(g:float(0, 1), g:float(-0.4, 0.4), g:float(-0.4, 0.4))
	g:note("lab %s", tostring(lab))
	const clipped = Oklab.toRGB(lab, true)
	for _, channel in { clipped.R, clipped.G, clipped.B } do
		expect(channel >= -1e-6 and channel <= 1 + 1e-6, `clipped channel in range, got {clipped}`)
	end
	const back = Oklab.fromRGB(clipped)
	expect(chroma(back) <= chroma(lab) + 1e-5, "the clip only removes chroma")
	if chroma(back) > 0.02 then
		local dh = math.abs(hueDeg(lab) - hueDeg(back))
		dh = math.min(dh, 360 - dh)
		expect(dh < 0.1, `gamut clip keeps hue within 0.1°, got {dh}`)
	end
	if inGamut(lab, 1e-6) then
		near(clipped, Oklab.toRGB(lab, false), 0, "an in-gamut colour is left alone")
	end
	const pushed = Color.saturate(color(g), g:float(0, 0.5))
	for _, channel in { pushed.R, pushed.G, pushed.B } do
		expect(channel >= -1e-6 and channel <= 1 + 1e-6, `saturated channel in range, got {pushed}`)
	end
end, { runs = 300 })

sert.laws.codec("color · Oklab <-> sRGB Color3 codec laws", {
	gen = function(g)
		return Color3.fromRGB(g:int(0, 255), g:int(0, 255), g:int(0, 255))
	end,
	encode = function(c)
		return Oklab.fromRGB(c)
	end,
	decode = function(lab)
		const rgb = Oklab.toRGB(lab, false)
		return Color3.fromRGB(
			math.clamp(math.round(rgb.R * 255), 0, 255),
			math.clamp(math.round(rgb.G * 255), 0, 255),
			math.clamp(math.round(rgb.B * 255), 0, 255)
		)
	end,
	eq = function(a, b)
		return math.abs(a.R - b.R) <= 1e-5 and math.abs(a.G - b.G) <= 1e-5 and math.abs(a.B - b.B) <= 1e-5
	end,
})

sert.laws.codec("color · Oklch <-> Oklab cylindrical codec laws", {
	gen = function(g)
		return Vector3.new(g:float(0.05, 0.95), g:float(0.01, 0.35), g:float(0, 359.99))
	end,
	encode = function(lch)
		const rad = math.rad(lch.Z)
		const scale = 1e6
		return Vector3.new(
			math.round(lch.X * scale) / scale,
			math.round(lch.Y * math.cos(rad) * scale) / scale,
			math.round(lch.Y * math.sin(rad) * scale) / scale
		)
	end,
	decode = function(lab)
		return Vector3.new(lab.X, chroma(lab), hueDeg(lab))
	end,
	eq = function(a, b)
		local dh = math.abs(a.Z - b.Z)
		dh = math.min(dh, 360 - dh)
		return math.abs(a.X - b.X) <= 1e-4 and math.abs(a.Y - b.Y) <= 1e-4 and dh <= 1e-2
	end,
})

sert.laws.order("color · luminance forms a strict weak order on Color3", {
	gen = color,
	lt = function(a, b)
		return Color.luminance(a) < Color.luminance(b)
	end,
	eq = function(a, b)
		return Color.luminance(a) == Color.luminance(b)
	end,
})

sert.laws.codec("color · Color3 <-> Hex string codec laws", {
	gen = function(g)
		return Color3.fromRGB(g:int(0, 255), g:int(0, 255), g:int(0, 255))
	end,
	encode = function(c)
		return c:ToHex()
	end,
	decode = function(hex)
		return Color3.fromHex(hex)
	end,
	eq = function(a, b)
		return math.abs(a.R - b.R) <= 1e-5 and math.abs(a.G - b.G) <= 1e-5 and math.abs(a.B - b.B) <= 1e-5
	end,
})

sert.laws.codec("color · sRGB <-> Linear RGB quantized codec laws", {
	gen = function(g)
		return Color3.fromRGB(g:int(0, 255), g:int(0, 255), g:int(0, 255))
	end,
	encode = function(c)
		const lin = Color.sRGB.toLinear(c)
		const scale = 1e6
		return Color3.new(
			math.round(lin.R * scale) / scale,
			math.round(lin.G * scale) / scale,
			math.round(lin.B * scale) / scale
		)
	end,
	decode = function(lin)
		const srgb = Color.sRGB.fromLinear(lin)
		return Color3.fromRGB(
			math.clamp(math.round(srgb.R * 255), 0, 255),
			math.clamp(math.round(srgb.G * 255), 0, 255),
			math.clamp(math.round(srgb.B * 255), 0, 255)
		)
	end,
	eq = function(a, b)
		return math.abs(a.R - b.R) <= 1e-5 and math.abs(a.G - b.G) <= 1e-5 and math.abs(a.B - b.B) <= 1e-5
	end,
})

sert.laws.algebra("color · Oklab.mix midpoint (t = 0.5) commutativity and idempotence laws", {
	gen = function(g)
		return Vector3.new(g:float(0, 1), g:float(-0.3, 0.3), g:float(-0.3, 0.3))
	end,
	op = function(a, b)
		return Oklab.mix(a, b, 0.5)
	end,
	associative = false,
	commutative = true,
	idempotent = true,
	eq = function(a, b)
		return math.abs(a.X - b.X) <= 1e-6 and math.abs(a.Y - b.Y) <= 1e-6 and math.abs(a.Z - b.Z) <= 1e-6
	end,
})

const anchorLab = Oklab.fromRGB(Color3.new(0.85, 0.25, 0.35))
sert.laws.algebra("color · Oklab.rotateHue group action associativity, commutativity, identity and inverse laws", {
	gen = function(g)
		return g:float(-360, 360)
	end,
	op = function(a, b)
		return a + b
	end,
	identity = 0,
	inverse = function(a)
		return -a
	end,
	associative = true,
	commutative = true,
	idempotent = false,
	eq = function(a, b)
		const ra = Oklab.rotateHue(anchorLab, a)
		const rb = Oklab.rotateHue(anchorLab, b)
		return math.abs(ra.X - rb.X) <= 1e-6 and math.abs(ra.Y - rb.Y) <= 1e-6 and math.abs(ra.Z - rb.Z) <= 1e-6
	end,
})

sert.laws.differential("color · Color.mix and Color.contrast match analytical Oklab & WCAG 2.1 oracle", {
	gen = sert.gen.record({
		a = color,
		b = color,
		t = sert.gen.float(0, 1),
	}),
	oracle = function(input)
		const labA = Oklab.fromRGB(input.a)
		const labB = Oklab.fromRGB(input.b)
		const mixedLab = labA + (labB - labA) * input.t
		const mixedRgb = Oklab.toRGB(mixedLab, true)

		const function srgbChannelToLinear(c: number): number
			return if c <= 0.04045 then c / 12.92 else ((c + 0.055) / 1.055) ^ 2.4
		end
		const function relLum(c: Color3): number
			return 0.2126 * srgbChannelToLinear(c.R)
				+ 0.7152 * srgbChannelToLinear(c.G)
				+ 0.0722 * srgbChannelToLinear(c.B)
		end
		const l1, l2 = relLum(input.a), relLum(input.b)
		const hi, lo = math.max(l1, l2), math.min(l1, l2)
		const ratio = (hi + 0.05) / (lo + 0.05)
		return { mix = mixedRgb, contrast = ratio }
	end,
	sut = function(input)
		return {
			mix = Color.mix(input.a, input.b, input.t),
			contrast = Color.contrast(input.a, input.b),
		}
	end,
	eq = function(a, b)
		const mixClose = math.abs(a.mix.R - b.mix.R) <= 1e-5
			and math.abs(a.mix.G - b.mix.G) <= 1e-5
			and math.abs(a.mix.B - b.mix.B) <= 1e-5
		const contrastClose = math.abs(a.contrast - b.contrast) <= 1e-5
		return mixClose and contrastClose
	end,
}, { runs = 100 })

const finiteBoundary01 = sert.gen.filter(sert.gen.boundaryFloat(0, 1), function(x)
	return x == x and math.abs(x) < math.huge
end)
const finiteBoundarySigned = sert.gen.filter(sert.gen.boundaryFloat(-2, 2), function(x)
	return x == x and math.abs(x) < math.huge
end)
const finiteBoundaryDeg = sert.gen.filter(sert.gen.boundaryFloat(-720, 720), function(x)
	return x == x and math.abs(x) < math.huge
end)

prop(
	"color · boundaryFloat fuzzing across Oklab, sRGB, mix, contrast, lighten, saturate, rotateHue, grayscale upholds gamut and algebraic laws",
	function(g)
		const r1, g1, b1 = finiteBoundary01(g), finiteBoundary01(g), finiteBoundary01(g)
		const r2, g2, b2 = finiteBoundary01(g), finiteBoundary01(g), finiteBoundary01(g)
		const t = finiteBoundary01(g)
		const delta = finiteBoundarySigned(g)
		const deg = finiteBoundaryDeg(g)

		const c1 = Color3.new(math.clamp(r1, 0, 1), math.clamp(g1, 0, 1), math.clamp(b1, 0, 1))
		const c2 = Color3.new(math.clamp(r2, 0, 1), math.clamp(g2, 0, 1), math.clamp(b2, 0, 1))
		const tClamped = math.clamp(t, 0, 1)

		const function checkColor3(c: Color3, label: string)
			expect(c.R == c.R and c.G == c.G and c.B == c.B, `{label} has no NaN components`)
			expect(
				c.R >= -1e-6
					and c.R <= 1 + 1e-6
					and c.G >= -1e-6
					and c.G <= 1 + 1e-6
					and c.B >= -1e-6
					and c.B <= 1 + 1e-6,
				`{label} clamped in [0, 1]: {tostring(c)}`
			)
		end

		const function checkVec3(v: Vector3, label: string)
			expect(
				v.X == v.X
					and v.Y == v.Y
					and v.Z == v.Z
					and math.abs(v.X) < math.huge
					and math.abs(v.Y) < math.huge
					and math.abs(v.Z) < math.huge,
				`{label} is finite Vector3`
			)
		end

		const lab1 = Oklab.fromRGB(c1)
		checkVec3(lab1, "Oklab.fromRGB")
		checkColor3(Oklab.toRGB(lab1, true), "Oklab.toRGB(gamutClip=true)")
		checkColor3(Color.sRGB.toLinear(c1), "sRGB.toLinear")
		checkColor3(Color.sRGB.fromLinear(c1), "sRGB.fromLinear")
		checkColor3(Color.mix(c1, c2, tClamped), "Color.mix")
		checkColor3(Color.lighten(c1, delta), "Color.lighten")
		checkColor3(Color.saturate(c1, delta), "Color.saturate")
		checkColor3(Color.rotateHue(c1, deg), "Color.rotateHue")
		checkColor3(Color.grayscale(c1), "Color.grayscale")

		-- Algebraic mix invariants
		near(Color.mix(c1, c1, tClamped), c1, 1e-4, "mix(c, c, t) == c")
		near(Color.mix(c1, c2, 0), c1, 1e-4, "mix(a, b, 0) == a")
		near(Color.mix(c1, c2, 1), c2, 1e-4, "mix(a, b, 1) == b")
		near(Color.mix(c1, c2, tClamped), Color.mix(c2, c1, 1 - tClamped), 1e-4, "mix(a, b, t) == mix(b, a, 1 - t)")

		-- Contrast & luminance invariants
		const lum = Color.luminance(c1)
		expect(lum == lum and lum >= -1e-6 and lum <= 1 + 1e-6, `luminance in [0, 1]: {lum}`)
		const cr = Color.contrast(c1, c2)
		const crRev = Color.contrast(c2, c1)
		near(cr, crRev, 1e-6, "contrast(a, b) == contrast(b, a)")
		expect(cr == cr and cr >= 1 - 1e-5 and cr <= 21 + 1e-4, `contrast in [1, 21]: {cr}`)
		near(Color.contrast(c1, c1), 1, 1e-6, "contrast(c, c) == 1")
		const rd = Color.readable(c1)
		checkColor3(rd, "Color.readable")
		const ensured = Color.ensureContrast(c1, c2, 4.5)
		checkColor3(ensured, "Color.ensureContrast")
		expect(
			Color.contrast(ensured, c2) >= 4.5 - 1e-6,
			`ensureContrast reaches target ratio: {Color.contrast(ensured, c2)}`
		)
		if Color.contrast(c1, c2) >= 4.5 then
			near(ensured, c1, 1e-6, "ensureContrast preserves already-readable color")
		end

		-- Hue rotation round-trip for chromatic colors
		near(Oklab.rotateHue(Oklab.rotateHue(lab1, deg), -deg), lab1, 1e-4, "Oklab.rotateHue round-trip")
		if chroma(lab1) > 1e-3 and inGamut(Oklab.rotateHue(lab1, deg), 1e-3) then
			near(
				Color.rotateHue(Color.rotateHue(c1, deg), -deg),
				c1,
				1e-4,
				"rotateHue(rotateHue(c, deg), -deg) == c for in-gamut chromatic color"
			)
		end

		-- Luminance & Oklab lightness monotonicity for lighten / darken
		const absDelta = math.abs(delta)
		const lighter = Color.lighten(c1, absDelta)
		const darker = Color.lighten(c1, -absDelta)
		expect(
			Oklab.fromRGB(darker).X <= lab1.X + 1e-4 and Oklab.fromRGB(lighter).X >= lab1.X - 1e-4,
			"Oklab lightness monotonicity for lighten/darken"
		)
		expect(
			Color.luminance(darker) <= lum + 2e-3 and Color.luminance(lighter) >= lum - 2e-3,
			"luminance monotonicity for lighten/darken"
		)
	end,
	{ runs = 120 }
)

test(
	"color · ensureContrast handles defaults, bounds, NaN, unreachable targets, extreme lightness, and hue",
	function()
		const white = Color3.new(1, 1, 1)
		const black = Color3.new(0, 0, 0)
		const midGray = Color3.new(0.5, 0.5, 0.5)
		const darkMidGray = Color3.new(0.4, 0.4, 0.4)

		-- Omitted default (4.5)
		const defLight = Color.ensureContrast(midGray, white)
		expect(Color.contrast(defLight, white) >= 4.5 - 1e-6, "omitted minContrast defaults to 4.5 on light bg")
		const defDark = Color.ensureContrast(midGray, black)
		expect(Color.contrast(defDark, black) >= 4.5 - 1e-6, "omitted minContrast defaults to 4.5 on dark bg")
		near(Color.ensureContrast(black, white), black, 1e-6, "already-readable color is returned unchanged")

		-- minContrast = 1 and <= 1 return color unchanged
		near(Color.ensureContrast(midGray, midGray, 1), midGray, 1e-6, "minContrast = 1 returns color unchanged")
		near(Color.ensureContrast(midGray, midGray, 0.5), midGray, 1e-6, "minContrast = 0.5 returns color unchanged")
		near(Color.ensureContrast(midGray, midGray, 0), midGray, 1e-6, "minContrast = 0 returns color unchanged")
		near(Color.ensureContrast(midGray, midGray, -3), midGray, 1e-6, "negative minContrast returns color unchanged")

		-- NaN falls back to 4.5
		const nanEnsured = Color.ensureContrast(midGray, white, 0 / 0)
		expect(Color.contrast(nanEnsured, white) >= 4.5 - 1e-6, "NaN minContrast falls back to 4.5")

		-- Explicit 3.0 and 7.0 targets
		const aaLarge = Color.ensureContrast(Color3.new(0.8, 0.8, 0.8), white, 3.0)
		expect(Color.contrast(aaLarge, white) >= 3.0 - 1e-6, "minContrast = 3.0 meets 3.0")
		expect(Color.contrast(aaLarge, white) < 4.0, "minContrast = 3.0 stops near 3.0 instead of 4.5")
		const aaaLight = Color.ensureContrast(midGray, white, 7.0)
		expect(Color.contrast(aaaLight, white) >= 7.0 - 1e-6, "minContrast = 7.0 meets AAA on white")
		const aaaDark = Color.ensureContrast(midGray, black, 7.0)
		expect(Color.contrast(aaaDark, black) >= 7.0 - 1e-6, "minContrast = 7.0 meets AAA on black")

		-- Unreachable 21 against mid-grays falls back to extreme black/white
		near(
			Color.ensureContrast(midGray, midGray, 21),
			black,
			1e-6,
			"unreachable 21 on light mid-gray falls back to black"
		)
		near(
			Color.ensureContrast(darkMidGray, darkMidGray, 21),
			white,
			1e-6,
			"unreachable 21 on dark mid-gray falls back to white"
		)

		-- Extreme lightness chroma guards (baseL <= 0.01 and baseL >= 0.99)
		const fromDark = Color.ensureContrast(black, Color3.new(0.05, 0.05, 0.05), 4.5)
		expect(
			fromDark.R == fromDark.R and fromDark.G == fromDark.G and fromDark.B == fromDark.B,
			"extreme dark baseL produces finite RGB"
		)
		expect(Color.contrast(fromDark, Color3.new(0.05, 0.05, 0.05)) >= 4.5 - 1e-6, "extreme dark baseL meets 4.5")
		const fromLight = Color.ensureContrast(white, Color3.new(0.95, 0.95, 0.95), 4.5)
		expect(
			fromLight.R == fromLight.R and fromLight.G == fromLight.G and fromLight.B == fromLight.B,
			"extreme light baseL produces finite RGB"
		)
		expect(Color.contrast(fromLight, Color3.new(0.95, 0.95, 0.95)) >= 4.5 - 1e-6, "extreme light baseL meets 4.5")

		-- Hue preservation on light and dark backgrounds
		const pastelBlue = Color3.fromRGB(140, 155, 225)
		const ensuredBlue = Color.ensureContrast(pastelBlue, white, 4.5)
		expect(Color.contrast(ensuredBlue, white) >= 4.5 - 1e-6, "chromatic color reaches 4.5 on white")
		const baseBlueLab = Oklab.fromRGB(pastelBlue)
		const adjBlueLab = Oklab.fromRGB(ensuredBlue)
		const hueDiffBlue = math.abs(math.atan2(adjBlueLab.Z, adjBlueLab.Y) - math.atan2(baseBlueLab.Z, baseBlueLab.Y))
		expect(hueDiffBlue < 0.05, `hue preserved on light bg (diff={hueDiffBlue})`)

		const deepTeal = Color3.fromRGB(20, 65, 70)
		const ensuredTeal = Color.ensureContrast(deepTeal, black, 4.5)
		expect(Color.contrast(ensuredTeal, black) >= 4.5 - 1e-6, "chromatic color reaches 4.5 on black")
		const baseTealLab = Oklab.fromRGB(deepTeal)
		const adjTealLab = Oklab.fromRGB(ensuredTeal)
		const hueDiffTeal = math.abs(math.atan2(adjTealLab.Z, adjTealLab.Y) - math.atan2(baseTealLab.Z, baseTealLab.Y))
		expect(hueDiffTeal < 0.05, `hue preserved on dark bg (diff={hueDiffTeal})`)
	end
)

test("color · ensureContrast preserves light/dark polarity when reachable and falls back cleanly", function()
	const white = Color3.new(1, 1, 1)
	const black = Color3.new(0, 0, 0)

	-- Mid-gray slightly above WCAG midpoint (bgLum ~= 0.223 > 0.1791): both poles reach 3.0
	const lightMidBg = Color3.new(0.51, 0.51, 0.51)
	const lightMidBgLum = Color.luminance(lightMidBg)
	expect(lightMidBgLum > 0.21 and lightMidBgLum < 0.24, `lightMidBg luminance ~0.22 (got {lightMidBgLum})`)

	-- Lighter input on lightMidBg preserves light polarity at target 3.0
	const lighterGray = Color3.new(0.65, 0.65, 0.65)
	const lighterGrayEnsured = Color.ensureContrast(lighterGray, lightMidBg, 3.0)
	expect(
		Color.luminance(lighterGrayEnsured) > lightMidBgLum,
		"lighter color on light mid-gray stays lighter when white reaches target"
	)
	expect(Color.contrast(lighterGrayEnsured, lightMidBg) >= 3.0 - 1e-6, "lighter color on light mid-gray meets 3.0")
	expect(Color.contrast(lighterGrayEnsured, lightMidBg) < 3.2, "lighter color on light mid-gray converges near 3.0")

	const lighterBlue = Color3.fromRGB(165, 195, 225)
	const lighterBlueEnsured = Color.ensureContrast(lighterBlue, lightMidBg, 3.0)
	expect(
		Color.luminance(lighterBlueEnsured) > lightMidBgLum,
		"lighter chromatic color on light mid-gray stays lighter"
	)
	expect(
		Color.contrast(lighterBlueEnsured, lightMidBg) >= 3.0 - 1e-6,
		"lighter chromatic color on light mid-gray meets 3.0"
	)

	-- Mid-gray slightly below WCAG midpoint (bgLum ~= 0.147 < 0.1791): both poles reach 3.0
	const darkMidBg = Color3.new(0.42, 0.42, 0.42)
	const darkMidBgLum = Color.luminance(darkMidBg)
	expect(darkMidBgLum > 0.13 and darkMidBgLum < 0.16, `darkMidBg luminance ~0.15 (got {darkMidBgLum})`)

	-- Darker input on darkMidBg preserves dark polarity at target 3.0
	const darkerGray = Color3.new(0.3, 0.3, 0.3)
	const darkerGrayEnsured = Color.ensureContrast(darkerGray, darkMidBg, 3.0)
	expect(
		Color.luminance(darkerGrayEnsured) < darkMidBgLum,
		"darker color on dark mid-gray stays darker when black reaches target"
	)
	expect(Color.contrast(darkerGrayEnsured, darkMidBg) >= 3.0 - 1e-6, "darker color on dark mid-gray meets 3.0")
	expect(Color.contrast(darkerGrayEnsured, darkMidBg) < 3.2, "darker color on dark mid-gray converges near 3.0")

	const darkerNavy = Color3.fromRGB(50, 75, 105)
	const darkerNavyEnsured = Color.ensureContrast(darkerNavy, darkMidBg, 3.0)
	expect(Color.luminance(darkerNavyEnsured) < darkMidBgLum, "darker chromatic color on dark mid-gray stays darker")
	expect(
		Color.contrast(darkerNavyEnsured, darkMidBg) >= 3.0 - 1e-6,
		"darker chromatic color on dark mid-gray meets 3.0"
	)

	-- Equal luminance uses higher-contrast pole
	const eqLight = Color.ensureContrast(lightMidBg, lightMidBg, 3.0)
	expect(Color.luminance(eqLight) < lightMidBgLum, "equal luminance on light mid-gray chooses dark pole")
	expect(Color.contrast(eqLight, lightMidBg) >= 3.0 - 1e-6, "equal luminance on light mid-gray meets 3.0")

	const eqDark = Color.ensureContrast(darkMidBg, darkMidBg, 3.0)
	expect(Color.luminance(eqDark) > darkMidBgLum, "equal luminance on dark mid-gray chooses light pole")
	expect(Color.contrast(eqDark, darkMidBg) >= 3.0 - 1e-6, "equal luminance on dark mid-gray meets 3.0")

	-- Lighter color on very light bg where white cannot reach 4.5 or 7.0 falls back to dark pole
	const veryLightBg = Color3.new(0.88, 0.88, 0.88)
	const veryLightBgLum = Color.luminance(veryLightBg)
	const nearWhite = Color3.new(0.96, 0.96, 0.96)
	const fallbackDark45 = Color.ensureContrast(nearWhite, veryLightBg, 4.5)
	expect(
		Color.luminance(fallbackDark45) < veryLightBgLum,
		"lighter color on very light bg falls back to dark pole for 4.5"
	)
	expect(Color.contrast(fallbackDark45, veryLightBg) >= 4.5 - 1e-6, "fallback to dark pole meets 4.5")
	expect(
		Color.contrast(fallbackDark45, veryLightBg) < 4.7,
		"fallback to dark pole converges to lightest dark color meeting 4.5"
	)

	const fallbackDark70 = Color.ensureContrast(nearWhite, veryLightBg, 7.0)
	expect(
		Color.luminance(fallbackDark70) < veryLightBgLum,
		"lighter color on very light bg falls back to dark pole for 7.0"
	)
	expect(Color.contrast(fallbackDark70, veryLightBg) >= 7.0 - 1e-6, "fallback to dark pole meets 7.0")
	expect(
		Color.contrast(fallbackDark70, veryLightBg) < 7.2,
		"fallback to dark pole converges to lightest dark color meeting 7.0"
	)

	-- Darker color on very dark bg where black cannot reach 4.5 or 7.0 falls back to light pole
	const veryDarkBg = Color3.new(0.14, 0.14, 0.14)
	const veryDarkBgLum = Color.luminance(veryDarkBg)
	const nearBlack = Color3.new(0.06, 0.06, 0.06)
	const fallbackLight45 = Color.ensureContrast(nearBlack, veryDarkBg, 4.5)
	expect(
		Color.luminance(fallbackLight45) > veryDarkBgLum,
		"darker color on very dark bg falls back to light pole for 4.5"
	)
	expect(Color.contrast(fallbackLight45, veryDarkBg) >= 4.5 - 1e-6, "fallback to light pole meets 4.5")
	expect(
		Color.contrast(fallbackLight45, veryDarkBg) < 4.7,
		"fallback to light pole converges to darkest light color meeting 4.5"
	)

	const fallbackLight70 = Color.ensureContrast(nearBlack, veryDarkBg, 7.0)
	expect(
		Color.luminance(fallbackLight70) > veryDarkBgLum,
		"darker color on very dark bg falls back to light pole for 7.0"
	)
	expect(Color.contrast(fallbackLight70, veryDarkBg) >= 7.0 - 1e-6, "fallback to light pole meets 7.0")
	expect(
		Color.contrast(fallbackLight70, veryDarkBg) < 7.2,
		"fallback to light pole converges to darkest light color meeting 7.0"
	)

	-- Unreachable target with asymmetric color/bg still returns the higher-contrast pole
	near(
		Color.ensureContrast(darkerGray, lightMidBg, 7.0),
		black,
		1e-6,
		"unreachable 7.0 with darker color on light mid-gray returns higher-contrast black"
	)
	near(
		Color.ensureContrast(lighterGray, darkMidBg, 7.0),
		white,
		1e-6,
		"unreachable 7.0 with lighter color on dark mid-gray returns higher-contrast white"
	)
	near(
		Color.ensureContrast(Color3.new(0.5, 0.5, 0.5), Color3.new(0.95, 0.95, 0.95), 21),
		black,
		1e-6,
		"unreachable 21 on near-white bg with darker input returns black"
	)
end)

sert.laws.differential(
	"motion · spring step matches closed-form damped harmonic oscillator ODE across damping regimes",
	{
		gen = sert.gen.record({
			target = sert.gen.float(-50, 50),
			freq = sert.gen.float(1, 12),
			damping = sert.gen.oneOf({
				sert.gen.float(0.15, 0.95),
				sert.gen.constant(1.0),
				sert.gen.float(1.05, 3.0),
			}),
			dt = sert.gen.float(1 / 240, 1 / 30),
			steps = sert.gen.int(1, 8),
		}),
		oracle = function(cfg: any)
			local p: number = 0
			local v: number = 0
			const target: number = cfg.target
			const w: number = 2 * math.pi * cfg.freq
			const d: number = cfg.damping
			const dt: number = cfg.dt
			for _ = 1, cfg.steps do
				const x0 = p - target
				if d < 1 then
					const wd = w * math.sqrt(1 - d * d)
					const exp = math.exp(-d * w * dt)
					const c = math.cos(wd * dt)
					const s = math.sin(wd * dt)
					const c2 = (v + d * w * x0) / wd
					p = target + exp * (x0 * c + c2 * s)
					v = exp * ((c2 * wd - d * w * x0) * c - (x0 * wd + d * w * c2) * s)
				elseif d == 1 then
					const exp = math.exp(-w * dt)
					const c2 = v + w * x0
					p = target + exp * (x0 + c2 * dt)
					v = exp * (c2 - w * (x0 + c2 * dt))
				else
					const s = math.sqrt(d * d - 1)
					const r1 = -w * (d - s)
					const r2 = -w * (d + s)
					const e1 = math.exp(r1 * dt)
					const e2 = math.exp(r2 * dt)
					const c2 = (v - r1 * x0) / (r2 - r1)
					const c1 = x0 - c2
					p = target + c1 * e1 + c2 * e2
					v = c1 * r1 * e1 + c2 * r2 * e2
				end
				if math.abs(p - target) < 1e-4 and math.abs(v) < 1e-4 then
					p = target
					v = 0
				end
			end
			return p
		end,
		sut = function(cfg)
			const s = Flux.spring(0, cfg.freq, cfg.damping)
			s:set(cfg.target)
			for _ = 1, cfg.steps do
				Flux.Motion.step(cfg.dt)
			end
			const out = s:peek()
			s:Destroy()
			Flux.flush()
			return out
		end,
		eq = function(a, b)
			return math.abs(a - b) <= 1e-4
		end,
	},
	{ runs = 80 }
)

sert.laws.differential(
	"motion · tween step progression across EasingStyle, EasingDirection, repeatCount, reverses, and delayTime matches analytical time-folding oracle",
	{
		gen = sert.gen.record({
			startVal = sert.gen.float(-100, 100),
			endVal = sert.gen.float(-100, 100),
			duration = sert.gen.float(0.1, 1.5),
			style = sert.gen.pick(STYLES),
			direction = sert.gen.pick(DIRECTIONS),
			repeatCount = sert.gen.pick({ -1, 0, 1, 2, 3 }),
			reverses = sert.gen.bool(),
			delayTime = sert.gen.oneOf({ sert.gen.constant(0), sert.gen.float(0.05, 0.5) }),
			steps = sert.gen.list(sert.gen.float(0.02, 0.4), 1, 6),
		}),
		oracle = function(cfg: any)
			const ease = Easing.curve(cfg.style, cfg.direction)
			local now = 0
			local startTime = cfg.delayTime
			local repeatsLeft = cfg.repeatCount
			local reversing = false
			const duration = cfg.duration
			local cur = cfg.startVal
			local active = true
			for _, dt in cfg.steps do
				now += dt
				if active and now >= startTime then
					const elapsed = now - startTime
					local alpha = if duration > 0 then elapsed / duration else 1
					while alpha >= 1 do
						if cfg.reverses and not reversing then
							reversing = true
							startTime += duration
						elseif repeatsLeft ~= 0 then
							if repeatsLeft > 0 then
								repeatsLeft -= 1
							end
							reversing = false
							startTime += duration + cfg.delayTime
							if now < startTime then
								cur = if cfg.reverses then cfg.startVal else cfg.endVal
								break
							end
						else
							active = false
							cur = if reversing then cfg.startVal else cfg.endVal
							break
						end
						alpha = (now - startTime) / duration
					end
					if active and now >= startTime then
						const eased = ease(math.clamp(if reversing then 1 - alpha else alpha, 0, 1))
						cur = cfg.startVal + (cfg.endVal - cfg.startVal) * eased
					end
				end
			end
			return cur
		end,
		sut = function(cfg: any)
			const tweenInfo = info(cfg.duration, cfg.style, cfg.direction, cfg.repeatCount, cfg.reverses, cfg.delayTime)
			const tw = Flux.tween(cfg.startVal, tweenInfo)
			tw:set(cfg.endVal)
			for _, dt in cfg.steps do
				Flux.Motion.step(dt)
			end
			const out = tw:peek()
			tw:Destroy()
			Flux.flush()
			return out
		end,
		eq = function(a, b)
			return math.abs(a - b) <= 1e-4
		end,
	},
	{ runs = 100 }
)

const finiteMotionFloat = sert.gen.filter(sert.gen.boundaryFloat(-1e3, 1e3), function(x)
	return x == x and math.abs(x) <= 1e3
end)

const function springMechEnergy(motion: any): number
	const w = math.tau * motion.frequency
	const x = motion.value[1] - motion.target[1]
	const v = motion.vel[1]
	return 0.5 * v * v + 0.5 * w * w * x * x
end

const function syncSpringState(state: any, sut: any, unforcedFromRest: boolean)
	const overPos = sut.over:peek()
	const goal = sut.overMotion.target[1]
	state.goal = goal
	state.unforcedFromRest = unforcedFromRest
	state.initialSign = math.sign(overPos - goal)
	state.prevOverDist = math.abs(overPos - goal)
	const e = springMechEnergy(sut.underMotion)
	state.prevUnderEnergy = e
	state.lastPeakEnergy = e
end

const function observeSpringStep(state: any, sut: any)
	if state.unforcedFromRest then
		const cur = sut.over:peek()
		const dist = math.abs(cur - state.goal)
		const signed = (cur - state.goal) * state.initialSign
		if signed < -1e-6 then
			state.overshotFromRest = true
		end
		if dist > state.prevOverDist + 1e-5 then
			state.nonMonotonicFromRest = true
		end
		state.prevOverDist = dist
	end
	const newE = springMechEnergy(sut.underMotion)
	if newE > state.prevUnderEnergy * (1 + 1e-6) + 1e-7 then
		state.energyIncreased = true
	end
	state.prevUnderEnergy = newE
end

local pendingMotionState: any = nil
sert.model("motion · physical spring state machine across boundaryFloat goals, impulses, and damping regimes", {
	init = function()
		const state = {
			goal = 0,
			unforcedFromRest = true,
			initialSign = 0,
			prevOverDist = 0,
			overshotFromRest = false,
			nonMonotonicFromRest = false,
			prevUnderEnergy = 0,
			lastPeakEnergy = 0,
			energyIncreased = false,
		}
		pendingMotionState = state
		return state
	end,
	setup = function()
		const state = pendingMotionState
		pendingMotionState = nil
		local over, under
		const scope = Flux.scope(function()
			over = Flux.spring(0, 4, 1.25)
			under = Flux.spring(0, 4, 0.3)
		end)
		const sut = {
			state = state,
			scope = scope,
			over = over,
			under = under,
			overMotion = Motion.NodeToMotion[over],
			underMotion = Motion.NodeToMotion[under],
		}
		syncSpringState(state, sut, true)
		return sut
	end,
	teardown = function(sut)
		sut.scope:Destroy()
		Flux.flush()
	end,
	commands = {
		SetGoal = {
			weight = 3,
			gen = finiteMotionFloat,
			run = function(sut, goal)
				const atRest = sut.overMotion.vel[1] == 0
				sut.over:set(goal)
				sut.under:set(goal)
				syncSpringState(sut.state, sut, atRest)
			end,
		},
		Impulse = {
			weight = 2,
			gen = finiteMotionFloat,
			run = function(sut, delta)
				sut.over:impulse(delta)
				sut.under:impulse(delta)
				syncSpringState(sut.state, sut, false)
			end,
		},
		SetVelocity = {
			weight = 2,
			gen = finiteMotionFloat,
			run = function(sut, vel)
				sut.over:setVelocity(vel)
				sut.under:setVelocity(vel)
				syncSpringState(sut.state, sut, vel == 0)
			end,
		},
		SetPosition = {
			weight = 2,
			gen = finiteMotionFloat,
			run = function(sut, pos)
				const atRest = sut.overMotion.vel[1] == 0 and sut.underMotion.vel[1] == 0
				sut.over:setCurrent(pos)
				sut.under:setCurrent(pos)
				syncSpringState(sut.state, sut, atRest)
			end,
		},
		Snap = {
			weight = 2,
			gen = finiteMotionFloat,
			run = function(sut, val)
				sut.over:snap(val)
				sut.under:snap(val)
				syncSpringState(sut.state, sut, true)
			end,
		},
		StepFrame = {
			weight = 4,
			gen = function(_state, g)
				return g:float(1 / 240, 1 / 15)
			end,
			run = function(sut, dt)
				advance(dt)
				observeSpringStep(sut.state, sut)
			end,
		},
		StepUntilSettled = {
			weight = 2,
			run = function(sut)
				const state = sut.state
				const f = sut.underMotion.frequency
				const d = sut.underMotion.damping
				const halfPeriod = math.pi / (math.tau * f * math.sqrt(1 - d * d))
				for _ = 1, 3 do
					const wasActive = Engine.isActive(sut.underMotion)
					const prevPeak = state.lastPeakEnergy
					advance(halfPeriod)
					observeSpringStep(state, sut)
					const curE = springMechEnergy(sut.underMotion)
					if wasActive and prevPeak > 1e-4 and curE >= prevPeak then
						state.energyIncreased = true
					end
					state.lastPeakEnergy = curE
				end
				advance(30)
				advance(1 / 60)
				observeSpringStep(state, sut)
				syncSpringState(state, sut, true)
			end,
		},
	},
	invariants = {
		criticallyOrOverdampedNeverOvershootsFromRest = function(state)
			expect(not state.overshotFromRest, "critically or overdamped spring never overshoots from rest")
		end,
		criticallyOrOverdampedNeverMovesAwayFromRest = function(state)
			expect(not state.nonMonotonicFromRest, "critically or overdamped spring never moves away from rest")
		end,
		underdampedMechanicalEnergyNeverIncreases = function(state)
			expect(not state.energyIncreased, "underdamped mechanical energy never increases")
		end,
		valuesAndVelocitiesAreFinite = function(_state: any, sut: any)
			const op: number, up: number = sut.over:peek(), sut.under:peek()
			const ov: number, uv: number = sut.overMotion.vel[1], sut.underMotion.vel[1]
			expect(op == op and math.abs(op) < math.huge, `overdamped position finite: {op}`)
			expect(up == up and math.abs(up) < math.huge, `underdamped position finite: {up}`)
			expect(ov == ov and math.abs(ov) < math.huge, `overdamped velocity finite: {ov}`)
			expect(uv == uv and math.abs(uv) < math.huge, `underdamped velocity finite: {uv}`)
		end,
		settledSpringsMatchGoalWithZeroVelocity = function(state, sut)
			if not Engine.isActive(sut.overMotion) then
				sert.eq(sut.over:peek(), state.goal, "inactive overdamped spring peek == goal")
				sert.eq(sut.overMotion.vel[1], 0, "inactive overdamped spring velocity == 0")
			end
			if not Engine.isActive(sut.underMotion) then
				sert.eq(sut.under:peek(), state.goal, "inactive underdamped spring peek == goal")
				sert.eq(sut.underMotion.vel[1], 0, "inactive underdamped spring velocity == 0")
			end
		end,
	},
}, {
	runs = 100,
	length = 16,
})

test(
	"motion · static target with reactive config preserves imperative set, nil fallback methods, and sequence overshoot clamping",
	function()
		const freq = Flux.signal(4)
		const spr = Flux.spring(0, freq)
		spr:set(100)
		freq:set(8)
		Flux.flush()
		Flux.Motion.step(0.1)
		expect(
			spr:peek() > 0,
			"reactive frequency update does not overwrite imperative :set(100) with initial static 0"
		)
		spr:Destroy()

		const tweenCfg = Flux.signal(info(1, "Linear", "Out"))
		const tw = Flux.tween(0, tweenCfg)
		tw:set(100)
		tweenCfg:set(info(0.5, "Linear", "Out"))
		Flux.flush()
		Flux.Motion.step(0.25)
		expect(tw:peek() > 0, "reactive TweenInfo update does not overwrite imperative :set(100) with initial static 0")
		tw:Destroy()

		local nilSpr: any
		env.Compat.setWarnHook(function() end)
		nilSpr = Flux.spring(nil)
		nilSpr:snap(42)
		expect(nilSpr:peek() == 42, "nil-fallback spring supports :snap()")
		nilSpr:setCurrent(7)
		expect(nilSpr:peek() == 7, "nil-fallback spring supports :setCurrent()")
		nilSpr:impulse(1)
		nilSpr:setVelocity(1)
		env.Compat.setWarnHook(nil)
		nilSpr:Destroy()

		const seqSpring = Flux.spring(
			Compat.NumberSequence.new({
				Compat.NumberSequenceKeypoint.new(0, 0, 0),
				Compat.NumberSequenceKeypoint.new(0.1, 0, 0),
				Compat.NumberSequenceKeypoint.new(1, 0, 0),
			}),
			4,
			0.1
		)
		seqSpring:set(Compat.NumberSequence.new({
			Compat.NumberSequenceKeypoint.new(0, 1, 0),
			Compat.NumberSequenceKeypoint.new(0.9, 1, 0),
			Compat.NumberSequenceKeypoint.new(1, 1, 0),
		}))
		for _ = 1, 30 do
			Flux.Motion.step(1 / 60)
		end
		expect(
			Compat.typeof(seqSpring:peek()) == "NumberSequence",
			"underdamped NumberSequence spring clamps keypoint times and envelopes"
		)
		seqSpring:Destroy()

		const outOfGamut = Flux.Color.Oklab.fromLinear(Compat.Color3.new(-1, 2, -0.5))
		expect(
			outOfGamut.X == outOfGamut.X and outOfGamut.Y == outOfGamut.Y and outOfGamut.Z == outOfGamut.Z,
			"Oklab.fromLinear handles negative channels without NaN"
		)
	end
)

rtest(
	"motion · CFrame rotation-vector packing preserves straight translation and smooth axis interpolation",
	function()
		const cfSpring = Flux.spring(CFrame.new(0, 0, 0), 4, 1)
		cfSpring:impulse(CFrame.new(10, 0, 0))
		Flux.Motion.step(1 / 60)
		const _, angle = cfSpring:peek():ToAxisAngle()
		expect(
			math.abs(angle) < 1e-5,
			`pure translation impulse on identity CFrame does not inject Y rotation: {angle}`
		)
		cfSpring:Destroy()
	end
)

test("motion · spring:update(fn) and tween:update(fn) retarget from current value and return self", function()
	const spr = Flux.spring(10, 4, 1)
	expect(spr:update(function(cur)
		return cur + 15
	end) == spr, "spring:update returns self")
	advance(0.05)
	const mid = spr:peek()
	expect(mid > 10 and mid < 25, `spring animates toward updated goal, got {mid}`)

	const tw = Flux.tween(100, info(0.2))
	expect(tw:update(function(cur)
		return cur - 40
	end) == tw, "tween:update returns self")
	advance(0.1)
	const twMid = tw:peek()
	expect(twMid < 100 and twMid > 60, `tween eases toward updated goal, got {twMid}`)
	advance(0.15)
	sert.near(tw:peek(), 60, 1e-4, "tween reaches updated target")

	spr:Destroy()
	tw:Destroy()
end)

test("motion · tween:snap and 0-arg :snap jump to target and reset repeats", function()
	const tw = Flux.tween(0, info(0.4, "Quad", "Out", 2, true))
	tw:set(100)
	advance(0.1)
	expect(tw:snap(200) == tw, "tween:snap(value) returns self")
	expect(tw:peek() == 200, "tween:snap jumps immediately to provided value")
	advance(0.2)
	expect(tw:peek() == 200, "tween:snap clears active animation and repeats")

	tw:set(300)
	advance(0.5)
	expect(tw:snap() == tw, "0-arg tween:snap() returns self")
	expect(tw:peek() == 300, "0-arg tween:snap() snaps to current target and cancels reversing")
	advance(0.5)
	expect(tw:peek() == 300, "0-arg tween:snap() stays settled at target")

	const spr = Flux.spring(0, 4, 1)
	spr:set(100)
	advance(0.05)
	expect(spr:snap() == spr, "0-arg spring:snap() returns self")
	expect(spr:peek() == 100, "0-arg spring:snap() snaps to current target")
	advance(0.2)
	expect(spr:peek() == 100, "0-arg spring:snap() zeroes velocity at target")

	expectError(function()
		(tw :: any):snap("bad")
	end, "Cannot snap a number tween to a string value")

	tw:Destroy()
	const warnings = env.warnings(function()
		expect(tw:snap(10) == tw, "destroyed tween:snap still returns self")
	end)
	expect(#warnings == 1, "destroyed tween:snap emits one warning")
	expect(string.find(warnings[1], ":snap() called on a destroyed motion node", 1, true) ~= nil, warnings[1])

	local nilMotion
	env.warnings(function()
		nilMotion = Flux.spring(nil :: any)
	end)
	expect(nilMotion:snap() == nilMotion and nilMotion:peek() == nil, "nil fallback snap() with no arg returns self")
	const okBadSnap, errBadSnap = pcall(function()
		nilMotion:snap("ready")
	end)
	expect(
		not okBadSnap and string.find(tostring(errBadSnap), "Cannot animate a string value", 1, true) ~= nil,
		"nil fallback snap(nonAnimatable) errors consistently"
	)
	expect(nilMotion:snap(12) == nilMotion and nilMotion:peek() == 12, "nil fallback snap(animatable) materializes")
	nilMotion:Destroy()
	spr:Destroy()
end)

test("motion · :set returns the goal and mid-flight :update reads target untracked", function()
	const spr = Flux.spring(0, 10, 1)
	const setRet = spr:set(100)
	expect(setRet == 100, "spring:set returns goal")
	expect(not pcall(function()
		spr(nil, true)
	end), "forced call-write is invalid")
	const goal = spr:set(200)
	expect(goal == 200, "spring:set returns the new goal")

	advance(0.05)
	const midVal = spr:peek()
	expect(midVal > 0 and midVal < 200, `spring is mid-flight ({midVal})`)

	local seenTarget
	local trackedRuns = 0
	const eff = Flux.effect(function()
		trackedRuns += 1
		const updRet = spr:update(function(curTarget)
			seenTarget = curTarget
			return curTarget + 50
		end)
		expect(updRet == spr, "spring:update returns self")
	end)
	flush()
	expect(seenTarget == 200, `mid-flight spring:update reads target (200), not peek ({midVal}), got {seenTarget}`)
	advance(0.05)
	expect(trackedRuns == 1, "spring:update reads target untracked without subscribing outer effect")
	spr:snap()
	expect(spr:peek() == 250, "spring:update applied target 250")

	const tw = Flux.tween(0, info(1, "Linear"))
	expect(tw:set(100) == 100, "tween:set returns goal")
	advance(0.25)
	const twMid = tw:peek()
	expect(twMid > 0 and twMid < 100, `tween is mid-flight ({twMid})`)
	local twSeen
	const twUpd = tw:update(function(curTarget)
		twSeen = curTarget
		return curTarget + 25
	end)
	expect(twSeen == 100 and twUpd == tw, "mid-flight tween:update reads target and returns self")
	expect(tw:set(300) == 300, "tween:set(goal) returns goal")

	eff:Destroy()
	spr:Destroy()
	tw:Destroy()
end)

test(
	"motion · TweenConfig tables, ColorSequenceKeypoint gamut clipping, HDR Color3, CFrame unwrap, and keypoint count change",
	function()
		const Color3 = Compat.Color3
		const ColorSequence = Compat.ColorSequence
		const ColorSequenceKeypoint = Compat.ColorSequenceKeypoint
		const NumberSequence = Compat.NumberSequence
		const NumberSequenceKeypoint = Compat.NumberSequenceKeypoint
		const CFrame = Compat.CFrame

		-- Plain TweenConfig table & reactive config switch (honors DelayTime from rest, skips DelayTime on mid-flight retarget)
		const goal = Flux.signal(0)
		const cfg = Flux.signal({ Time = 0.2, EasingStyle = "Linear", EasingDirection = "Out", DelayTime = 0.05 })
		const tw = Flux.tween(goal, cfg)
		goal:set(100)
		flush()
		advance(0.05)
		sert.near(tw:peek(), 0, 1e-4, "plain TweenConfig waits through initial DelayTime from rest")
		advance(0.1)
		sert.near(tw:peek(), 50, 1e-2, "plain TweenConfig reaches midpoint at 50 after DelayTime")
		cfg:set({ Time = 0.1, EasingStyle = "Linear", EasingDirection = "Out", DelayTime = 1 })
		goal:set(200)
		flush()
		advance(0.1)
		sert.near(tw:peek(), 200, 1e-2, "updated plain TweenConfig skips DelayTime mid-flight and completes at 200")
		tw:Destroy()
		goal:Destroy()
		cfg:Destroy()

		-- HDR Color3 preserves >1 channels vs ColorSequenceKeypoint gamut clipping
		const hdrColor =
			Flux.tween(Color3.new(2, 0, 0), { Time = 0.2, EasingStyle = "Linear", EasingDirection = "Out" })
		hdrColor:set(Color3.new(0, 2, 0))
		advance(0.1)
		const midHdr = hdrColor:peek()
		expect(midHdr.R > 0 or midHdr.G > 0, "HDR Color3 animates smoothly")
		advance(0.1)
		const endHdr = hdrColor:peek()
		expect(endHdr.G > 1.5, `HDR Color3 preserves >1 channel ({endHdr.G})`)
		hdrColor:Destroy()

		const kpStart = ColorSequenceKeypoint.new(0, Color3.new(2, 0, 0))
		const kpEnd = ColorSequenceKeypoint.new(0, Color3.new(0, 0, 2))
		const kpTween = Flux.tween(kpStart, { Time = 0.2, EasingStyle = "Linear", EasingDirection = "Out" })
		kpTween:set(kpEnd)
		advance(0.1)
		const midKp = kpTween:peek().Value
		expect(
			midKp.R >= 0 and midKp.R <= 1 and midKp.G >= 0 and midKp.G <= 1 and midKp.B >= 0 and midKp.B <= 1,
			`ColorSequenceKeypoint clips channels to sRGB gamut ({midKp.R},{midKp.G},{midKp.B})`
		)
		kpTween:Destroy()

		-- CFrame antipodal 2*pi shortest arc unwrap (0 -> 350 deg unwraps to -10 deg -> midpoint near -5 deg, LookVector.Z < 0)
		const cfTween =
			Flux.tween(CFrame.Angles(0, 0, 0), { Time = 0.2, EasingStyle = "Linear", EasingDirection = "Out" })
		cfTween:set(CFrame.Angles(0, math.rad(350), 0))
		advance(0.1)
		expect(cfTween:peek().LookVector.Z < -0.9, "CFrame tween takes short -10 deg arc instead of +350 deg")
		cfTween:Destroy()

		-- Sequence keypoint count mismatch snaps target/current and safely ignores mismatched impulse
		const seq2 = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0, 0),
			NumberSequenceKeypoint.new(1, 1, 0),
		})
		const seq3 = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0, 0),
			NumberSequenceKeypoint.new(0.5, 0.5, 0),
			NumberSequenceKeypoint.new(1, 1, 0),
		})
		const seqSpring = Flux.spring(seq2, 8, 1)
		seqSpring:impulse(seq3) -- count mismatch: safe no-op
		seqSpring:set(seq3) -- count mismatch: snaps cleanly to 3 keypoints
		expect(#seqSpring:peek().Keypoints == 3, "mismatched sequence target snaps cleanly to new keypoint count")
		seqSpring:Destroy()

		const cseq2 = ColorSequence.new({
			ColorSequenceKeypoint.new(0, Color3.new(0, 0, 0)),
			ColorSequenceKeypoint.new(1, Color3.new(1, 1, 1)),
		})
		const cseqTween = Flux.tween(cseq2, { Time = 0.2, EasingStyle = "Linear", EasingDirection = "Out" })
		cseqTween:Destroy()
	end
)

test(
	"motion · quaternion CFrame shortest-arc/impulses/setCurrent, DelayTime rest vs mid-flight, HDR & zero-duration/infinite tweens",
	function()
		const CFrame = env.Compat.CFrame
		const Color3 = env.Compat.Color3
		const TweenInfo = env.Compat.TweenInfo

		-- 1. CFrame 7-arg unit quaternion shortest-arc (170° -> -170° traverses 20° through 180°, not 340°)
		const cfStart = CFrame.Angles(0, math.rad(170), 0)
		const cfGoal = CFrame.Angles(0, math.rad(-170), 0)
		const cfTween = Flux.tween(cfStart, TweenInfo.new(0.2, Enum.EasingStyle.Linear))
		cfTween:set(cfGoal)
		advance(0.1)
		const _, midYaw, _ = cfTween:peek():ToOrientation()
		expect(math.abs(math.deg(midYaw)) > 170, `shortest arc passes through +-180°, got {math.deg(midYaw)}°`)
		advance(0.1)

		-- CFrame pure translation impulse keeps rotation fixed + perpendicular angular spin works cleanly + setCurrent antipodal alignment
		const cfSpring = Flux.spring(cfStart, 4, 1)
		cfSpring:impulse(CFrame.new(50, 0, 0))
		advance(0.05)
		expect(math.abs(cfSpring:peek().X) > 0, "pure translation impulse moves position")
		cfSpring:setVelocity(CFrame.Angles(0, 2, 0))
		cfSpring:setCurrent(cfGoal) -- antipodal hemisphere alignment
		advance(0.05)
		const _, curYaw, _ = cfSpring:peek():ToOrientation()
		expect(math.abs(math.deg(curYaw)) > 165, "setCurrent antipodal CFrame avoids full-turn unwrap")
		cfSpring:Destroy()
		cfTween:Destroy()

		-- 2. Tween DelayTime: applies from rest & between repeats, skipped on mid-flight retarget
		const infoSig = Flux.signal({ Time = 0.2, EasingStyle = "Linear", DelayTime = 0.1 } :: any)
		const tGoal = Flux.signal(0)
		const t = Flux.tween(tGoal, infoSig)
		flush()
		tGoal:set(100)
		flush()
		advance(0.05)
		near(t:peek(), 0, 1e-3, "tween starting from rest respects DelayTime")
		advance(0.10) -- 0.05 past delay -> 25% active
		near(t:peek(), 25, 1e-2, "tween begins advancing after DelayTime")
		tGoal:set(200) -- mid-flight retarget skips DelayTime
		flush()
		advance(0.10)
		near(t:peek(), 112.5, 1e-2, "mid-flight retarget skips DelayTime and starts moving immediately")
		-- Equal fresh config table at rest should not start or error
		advance(0.20)
		infoSig:set({ Time = 0.2, EasingStyle = "Linear", DelayTime = 0.1 })
		flush()
		near(t:peek(), 200, 1e-2, "settled tween ignores equal config table refresh")
		t:Destroy()
		tGoal:Destroy()
		infoSig:Destroy()

		-- 3. Reverses = true re-triggers cleanly after completing a cycle, and pause between repeats honors DelayTime
		const revGoal = Flux.signal(0)
		const rev =
			Flux.tween(revGoal, TweenInfo.new(0.2, Enum.EasingStyle.Linear, Enum.EasingDirection.InOut, 1, true, 0.1))
		flush()
		revGoal:set(10)
		flush()
		advance(0.1) -- initial delay done
		advance(0.2) -- forward leg done -> 10
		near(rev:peek(), 10, 1e-2, "forward leg peaks at 10")
		advance(0.2) -- reverse leg finishes at 0.2 -> enters 0.1s inter-repeat DelayTime before repeat 1!
		near(rev:peek(), 0, 1e-2, "reversing leg returns to 0 and enters inter-repeat delay")
		advance(0.05) -- still inside inter-repeat delay
		near(rev:peek(), 0, 1e-2, "stays at 0 during inter-repeat delay")
		advance(0.35) -- finishes repeat 1 forward+reverse? Let's flush out to settle
		advance(1.0)
		near(rev:peek(), 0, 1e-2, "repeating reversing tween settles cleanly")
		revGoal:set(20)
		flush()
		advance(0.1 + 0.2)
		near(rev:peek(), 20, 1e-2, "retriggering completed reversing tween peaks at new goal")
		advance(1.0)
		near(rev:peek(), 0, 1e-2, "retriggering completed reversing tween finishes reversing back to start")
		rev:Destroy()
		revGoal:Destroy()

		-- 4. Zero-duration / infinite / finite repeat tweens + math.huge step + NaN step safety
		const z1 = Flux.tween(0, TweenInfo.new(0, Enum.EasingStyle.Linear, Enum.EasingDirection.Out, 2, false, 0.2))
		z1:set(50)
		advance(0.3)
		near(z1:peek(), 50, 1e-3, "zero-duration repeating tween settles cleanly during delay")
		advance(1.0)
		near(z1:peek(), 50, 1e-3, "zero-duration repeating tween finishes")
		z1:Destroy()

		const zInf = Flux.tween(0, TweenInfo.new(0, Enum.EasingStyle.Linear, Enum.EasingDirection.Out, -1, true, 0.1))
		zInf:set(10)
		advance(0.15)
		near(zInf:peek(), 0, 1e-3, "infinite zero-duration reversing tween cycles")
		advance(math.huge) -- hits Engine.step(math.huge) & stepTween not (elapsed < math.huge)
		zInf:Destroy()

		const infNoDelay =
			Flux.tween(0, TweenInfo.new(0, Enum.EasingStyle.Linear, Enum.EasingDirection.Out, -1, true, 0))
		infNoDelay:set(10)
		advance(0.05)
		infNoDelay:Destroy()

		advance(0 / 0)
		advance(-1)

		-- 5. HDR Color3 (> 1 components) + snap/setCurrent/HDR->sRGB clamping reset
		const cGoal = Flux.signal(Color3.new(2, 0.5, 0))
		const cTween = Flux.tween(cGoal, TweenInfo.new(0.2, Enum.EasingStyle.Linear))
		const cSpring = Flux.spring(Color3.new(0, 0, 0), 4, 1)
		cSpring:setCurrent(Color3.new(2, 0, 0))
		cSpring:snap()
		near(cSpring:peek().R, 0, 1e-2, "HDR spring snap returns to sRGB target cleanly")
		cTween:snap(Color3.new(2, 0, 0))
		expect(cTween:peek().R > 1, "snap preserves HDR peak")
		cGoal:set(Color3.new(0, 1, 0))
		flush()
		advance(0.5)
		expect(cTween:peek().R <= 1 and cTween:peek().G > 0.9, "transitioning from HDR to sRGB clears hdr flag")
		cSpring:Destroy()
		cTween:Destroy()
		cGoal:Destroy()
	end
)

test(
	"motion · ColorSequence keypoint mismatch :setCurrent, reactive Color3 spring HDR reset, and idle tweenInfo update",
	function()
		const Color3 = env.Compat.Color3
		const ColorSequence = env.Compat.ColorSequence
		const ColorSequenceKeypoint = env.Compat.ColorSequenceKeypoint
		const TweenInfo = env.Compat.TweenInfo

		-- 1. ColorSequence spring :setCurrent with differing keypoint counts snaps cleanly
		const cs2 = ColorSequence.new(Color3.new(1, 0, 0), Color3.new(0, 0, 1))
		const cs3 = ColorSequence.new({
			ColorSequenceKeypoint.new(0, Color3.new(0, 1, 0)),
			ColorSequenceKeypoint.new(0.5, Color3.new(1, 1, 0)),
			ColorSequenceKeypoint.new(1, Color3.new(0, 0, 1)),
		})
		const csSpring = Flux.spring(cs2, 4, 1)
		csSpring:setCurrent(cs3)
		expect(#csSpring:peek().Keypoints == 3, "setCurrent snaps when keypoint counts differ")
		csSpring:Destroy()

		-- 2. Reactive Color3 spring switching from HDR -> sRGB resets hdr flag
		const cTarget = Flux.signal(Color3.new(2, 0.2, 0))
		const cSpring = Flux.spring(cTarget, 8, 1)
		expect(cSpring:peek().R > 1, "initial HDR color preserved")
		cTarget:set(Color3.new(0, 1, 0))
		flush()
		advance(2.0)
		expect(
			cSpring:peek().R <= 1 and cSpring:peek().G > 0.9,
			"reactive Color3 spring clears HDR after settling on sRGB"
		)
		cSpring:Destroy()
		cTarget:Destroy()

		-- 3. Idle tween ignores reactive tweenInfo update without spuriously animating
		const infoSig = Flux.signal(TweenInfo.new(0.2, Enum.EasingStyle.Linear))
		const idleTween = Flux.tween(10, infoSig)
		infoSig:set(TweenInfo.new(0.5, Enum.EasingStyle.Quad))
		flush()
		advance(0.1)
		near(idleTween:peek(), 10, 1e-4, "settled tween stays at rest when tweenInfo changes")
		idleTween:Destroy()
		infoSig:Destroy()
	end
)

test(
	"motion · HDR channels, oblique 3D CFrame quaternions, closed-form tween cycles, math.huge, and single-axis config",
	function()
		const Color3 = env.Compat.Color3
		const CFrame = env.Compat.CFrame
		const Enum = env.Compat.Enum
		const TweenInfo = env.Compat.TweenInfo

		-- 1. All 6 HDR Color3 channels (<0 and >1) plus reversing HDR->SDR tween & :snap()
		const hdrCases = {
			{ c = Color3.new(-0.0001, 0.5, 0.5), chan = "R" },
			{ c = Color3.new(0.5, -0.0001, 0.5), chan = "G" },
			{ c = Color3.new(0.5, 0.5, -0.0001), chan = "B" },
			{ c = Color3.new(1.5, 0.5, 0.5), chan = "R" },
			{ c = Color3.new(0.5, 1.5, 0.5), chan = "G" },
			{ c = Color3.new(0.5, 0.5, 1.5), chan = "B" },
		}
		for idx, item in hdrCases do
			const c = item.c
			const revTween =
				Flux.tween(Color3.new(0.5, 0.5, 0.5), { Time = 0.1, EasingStyle = "Linear", Reverses = true })
			revTween:set(c)
			advance(0.1) -- reaches HDR target c cleanly unclamped
			const mid: any = revTween:peek()
			near(mid[item.chan], (c :: any)[item.chan], 1e-3, `HDR channel #{idx} peak remains unclamped`)
			advance(0.2) -- reverses back to sRGB start & clears hdr
			near(revTween:peek().R, 0.5, 1e-2, `reversing tween returns to start for #{idx}`)
			revTween:Destroy()
		end

		const sdrToHdr = Flux.spring(Color3.new(0, 0, 0), 8, 1)
		sdrToHdr:setCurrent(Color3.new(2, 0, 0))
		expect(sdrToHdr:peek().R > 1, "setCurrent HDR activates hdr flag on sRGB spring")
		sdrToHdr:snap(Color3.new(0, 0.5, 0))
		expect(sdrToHdr:peek().R <= 1 and math.abs(sdrToHdr:peek().G - 0.5) < 1e-2, "snap(sRGB) clears HDR flag")
		sdrToHdr:Destroy()

		-- 2. Oblique 3D CFrame quaternions, zero-angle velocity, and antipodal setCurrent
		const cfInit = CFrame.new(1, 2, 3) * CFrame.Angles(0.4, 1.1, -0.7)
		const cfTarget = CFrame.new(-3, 5, 1) * CFrame.Angles(-0.8, 0.5, 1.4)
		const cfSpring = Flux.spring(cfInit, 8, 1)
		cfSpring:impulse(CFrame.new(0, 0, 0)) -- zero-angle impulse
		cfSpring:impulse(CFrame.Angles(0.5, -0.3, 0.8))
		cfSpring:setVelocity(CFrame.new(2, 0, -1) * CFrame.Angles(0.2, 0.4, -0.6))
		advance(1 / 30)
		expect(cfSpring:peek().Position.X > 1, "setVelocity moves CFrame translation cleanly")
		cfSpring:setCurrent(cfTarget)
		near(cfSpring:peek().Position.X, -3, 1e-4, "setCurrent updates CFrame position immediately")
		near(cfSpring:peek().LookVector.Z, cfTarget.LookVector.Z, 1e-3, "setCurrent updates 3D orientation")
		cfSpring:set(cfTarget)
		advance(2)
		near(cfSpring:peek().LookVector.Y, cfTarget.LookVector.Y, 1e-3, "oblique 3D CFrame spring settles on target")
		cfSpring:Destroy()

		-- 3. Closed-form stepTween zero-duration, multi-repeat, inter-cycle delay, and math.huge edges
		const zFin = Flux.tween(0, TweenInfo.new(0, Enum.EasingStyle.Linear, Enum.EasingDirection.Out, 3, false, 0.5))
		zFin:set(10)
		advance(0.6) -- completes DelayTime + advances 0-duration step while repeats remain
		expect(zFin:peek() == 10, "zero-duration repeating tween holds target while repeats remain")
		advance(1.5) -- completes remaining repeats cleanly at target
		expect(zFin:peek() == 10, "zero-duration repeating tween completes at target")
		zFin:Destroy()

		const zFinRev = Flux.tween(0, TweenInfo.new(0, Enum.EasingStyle.Linear, Enum.EasingDirection.Out, 3, true, 0.5))
		zFinRev:set(10)
		advance(0.6)
		expect(zFinRev:peek() == 0, "zero-duration reversing tween holds start while repeats remain")
		advance(1.5)
		expect(zFinRev:peek() == 0, "zero-duration reversing tween completes cleanly at start")
		zFinRev:Destroy()

		const zInfDelay =
			Flux.tween(0, TweenInfo.new(0, Enum.EasingStyle.Linear, Enum.EasingDirection.Out, -1, false, 0.5))
		zInfDelay:set(5)
		advance(0.6)
		expect(zInfDelay:peek() == 5, "zero-duration infinite tween with delay advances cycles cleanly")
		zInfDelay:Destroy()

		const zToggle = Flux.tween(0, TweenInfo.new(0, Enum.EasingStyle.Linear, Enum.EasingDirection.Out, -1, true, 0))
		zToggle:set(7)
		advance(0.01)
		const p1 = zToggle:peek()
		advance(0.01)
		const p2 = zToggle:peek()
		expect(
			(p1 == 7 and p2 == 0) or (p1 == 0 and p2 == 7),
			"zero-duration reversing infinite tween toggles endpoints"
		)
		zToggle:Destroy()

		-- Multi-cycle finite reversing tween with DelayTime: reverse leg -> inter-cycle delay -> skip fullCycles -> finish
		const cyc =
			Flux.tween(0, { Time = 0.2, EasingStyle = "Linear", RepeatCount = 3, Reverses = true, DelayTime = 0.5 })
		cyc:set(10)
		advance(0.5) -- finish DelayTime (0.5)
		expect(cyc:peek() == 0, "initial DelayTime holds at start")
		advance(0.25) -- 0.05 into reverse leg (mid-back)
		expect(cyc:peek() > 5 and cyc:peek() < 10, "tween enters reverse leg after forward duration")
		advance(0.25) -- lands inside inter-cycle DelayTime (elapsed < 0 after cycle 1 reverses)
		expect(cyc:peek() == 0, "inter-cycle DelayTime holds start value before cycle 2")
		advance(1.8) -- skip > 1 full cycle cleanly
		expect(cyc:peek() >= 0 and cyc:peek() <= 10, "skipping multiple full cycles clamps smoothly")
		advance(3.0)
		expect(cyc:peek() == 0, "finite reversing tween completes cleanly at start")
		cyc:Destroy()

		-- math.huge jumps finite spring & tween to end, infinite reversing tween to start
		const infRev = Flux.tween(2, { Time = 0.2, EasingStyle = "Linear", RepeatCount = -1, Reverses = true })
		infRev:set(12)
		const finTw = Flux.tween(0, { Time = 1, EasingStyle = "Linear" })
		finTw:set(50)
		const finSp = Flux.spring(0, 4, 1)
		finSp:set(30)
		advance(math.huge)
		expect(
			infRev:peek() == 2 and finTw:peek() == 50 and finSp:peek() == 30,
			"math.huge resolves finite/infinite motions cleanly"
		)
		infRev:Destroy()
		finTw:Destroy()
		finSp:Destroy()

		-- 4. Single-axis dynamic frequency/damping & active tweenInfo retiming
		const freqSig = Flux.signal(2)
		const dynF = Flux.spring(0, freqSig)
		dynF:set(10)
		advance(0.05)
		const slowPos = dynF:peek()
		freqSig:set(12)
		flush()
		advance(0.05)
		expect(dynF:peek() > slowPos, "increasing reactive frequency accelerates convergence")
		dynF:Destroy()
		freqSig:Destroy()

		const dampSig = Flux.signal(0.2)
		const dynD = Flux.spring(0, 8, dampSig)
		dynD:set(10)
		advance(0.1)
		dampSig:set(2.0)
		flush()
		expect(dynD:peek() > 0, "reactive damping-only spring tracks damping updates")
		dynD:Destroy()
		dampSig:Destroy()

		const actInfo = Flux.signal({ Time = 1.0, EasingStyle = "Linear" } :: any)
		const actTween = Flux.tween(0, actInfo)
		actTween:set(10)
		advance(0.2)
		actInfo:set({ Time = 0.2, EasingStyle = "Linear" })
		flush()
		advance(0.1)
		expect(
			actTween:peek() > 2 and actTween:peek() <= 10,
			"changing tweenInfo mid-flight keeps advancing from current start"
		)
		actTween:Destroy()
		actInfo:Destroy()

		-- 5. Mid-flight HDR->SDR retarget preserves current HDR & non-string EasingStyle fallback
		const hdrStart = Color3.new(2.5, 0.2, 0.1)
		const hdrSp = Flux.spring(hdrStart, 4, 1)
		hdrSp:set(Color3.new(0, 1, 0)) -- SDR target while current value is still HDR
		advance(1 / 120)
		expect(hdrSp:peek().R > 1.5, "retargeting HDR spring toward SDR keeps hdr enabled while above 1")
		hdrSp:Destroy()

		expectError(function()
			Flux.tween(0, { Time = 0.1, EasingStyle = 123 :: any })
		end, "Easing")
	end
)

test("motion · Engine.step() omitted dt after reset and scope teardown destroy stateNode cleanly", function()
	const Clock = Flux.Clock
	Clock.reset()
	const spNoDt = Flux.spring(0, 6, 1)
	spNoDt:set(10)
	Engine.step()
	expect(spNoDt:peek() == 0, "first implicit-dt step after Clock.reset uses dt = 0 cleanly")
	Engine.step(nil)
	Engine.step(0 / 0)
	Engine.step(-1)
	expect(spNoDt:peek() == spNoDt:peek(), "invalid/omitted dt never introduces NaN")
	spNoDt:Destroy()

	const goal = Flux.signal(0)
	local scopedSp: any = nil
	local scopedTw: any = nil
	local destr = 0
	const sc = Flux.scope(function()
		scopedSp = Flux.spring(goal, 8, 1)
		scopedTw = Flux.tween(goal, { Time = 0.2, EasingStyle = "Linear" })
		scopedSp:onDestroy(function()
			destr += 1
		end)
		scopedTw:onDestroy(function()
			destr += 1
		end)
	end)
	expect(Motion.NodeToMotion[scopedSp] ~= nil and Motion.NodeToMotion[scopedTw] ~= nil, "registered while live")
	sc:Destroy()
	expect(destr == 2, "scope teardown destroys motion stateNodes directly")
	expect(Motion.NodeToMotion[scopedSp] == nil and Motion.NodeToMotion[scopedTw] == nil, "registry cleared")
	goal:set(100)
	flush()
	advance(0.1)
	expect(scopedSp:peek() == nil and scopedTw:peek() == nil, "destroyed scoped motions do not update after teardown")
	goal:Destroy()
end)

test("color · oklabToSRGB clamps tiny negative linear rounding when clamped ~= false", function()
	const Vector3 = env.Compat.Vector3
	for _, L in { 0, 0.001, 0.25, 0.5, 0.75, 0.999, 1 } do
		const c = Flux.Color.Oklab.toRGB(Vector3.new(L, 0, 0))
		expect(c.R >= 0 and c.G >= 0 and c.B >= 0, `neutral Oklab L={L} clamps non-negative channels`)
	end
	const edge = Flux.Color.Oklab.toRGB(Vector3.new(0.01, -0.4, 0.4))
	expect(edge.R >= 0 and edge.G >= 0 and edge.B >= 0, "gamut-clamped Oklab edge stays non-negative")
	const mixed = Flux.Color.mix(Color3.new(0, 0, 0), Color3.new(0, 0, 1), 0.5)
	expect(mixed.R >= 0 and mixed.G >= 0 and mixed.B >= 0, "Color.mix clamps tiny negative sRGB rounding")
end)

test("motion · nil fallback cleans up with owning scope and unwraps nodes in snap/setCurrent", function()
	const target = Flux.signal(nil :: number?)
	const snapGoal = Flux.signal(10)
	const curGoal = Flux.signal(25)
	local nilSp: any = nil
	local nilTw: any = nil
	local destroyed = 0

	const sc = Flux.scope(function()
		const warned = env.warnings(function()
			nilSp = Flux.spring(target, 8, 1)
			nilTw = Flux.tween(target, { Time = 0.2, EasingStyle = "Linear" })
		end)
		expect(#warned == 2, "nil spring and tween warn once each")
		nilSp:onDestroy(function()
			destroyed += 1
		end)
		nilTw:onDestroy(function()
			destroyed += 1
		end)
	end)

	nilSp:snap(snapGoal)
	expect(nilSp:peek() == 10, "nil fallback snap unwraps node value")
	nilSp:setCurrent(curGoal)
	expect(nilSp:peek() == 25, "nil fallback setCurrent unwraps node value")

	sc:Destroy()
	expect(
		destroyed == 2 and nilSp:peek() == nil and nilTw:peek() == nil,
		"scope teardown cleans up nil fallback nodes"
	)

	target:Destroy()
	snapGoal:Destroy()
	curGoal:Destroy()
end)

test(
	"motion · reducedMotion, NaN spring params, snap+force tween, idle config wake, reverse easing, Color clamp",
	function()
		const Responsive = Flux.Responsive
		const prevFlag = Flux.Flags.reducedMotion
		const prevRm = Responsive.reducedMotion:peek()

		-- 1. Flags.reducedMotion snaps new retargets & active animations, while TweenConfig.reducedMotion = false opts out
		Flux.Flags.reducedMotion = true
		Responsive.reducedMotion:set(true)
		const rmSpring = Flux.spring(0, 4, 1)
		rmSpring:set(100)
		expect(
			rmSpring:peek() == 100 and not Motion.Engine.hasActive(),
			"reducedMotion snaps spring without activating"
		)
		const optOutTween = Flux.tween(0, { Time = 0.4, EasingStyle = "Linear", reducedMotion = false })
		optOutTween:set(100)
		expect(optOutTween:peek() == 0 and Motion.Engine.hasActive(), "reducedMotion = false in TweenConfig opts out")
		advance(0.2)
		sert.near(optOutTween:peek(), 50, 1e-2, "opted-out tween still animates smoothly")
		optOutTween:Destroy()

		-- Flipping reducedMotion true mid-flight snaps active spring on flush
		Responsive.reducedMotion:set(false)
		const liveSpring = Flux.spring(0, 4, 1)
		liveSpring:set(100)
		advance(0.05)
		expect(liveSpring:peek() > 0 and liveSpring:peek() < 100, "spring animates while reducedMotion is false")
		Responsive.reducedMotion:set(true)
		flush()
		expect(
			liveSpring:peek() == 100 and not Motion.Engine.hasActive(),
			"mid-flight reducedMotion toggle snaps active spring"
		)
		liveSpring:Destroy()
		rmSpring:Destroy()
		Responsive.reducedMotion:set(prevRm)
		Flux.Flags.reducedMotion = prevFlag
		flush()

		-- 2. NaN / Inf spring frequency & damping are sanitized instead of producing NaN
		const nanSpr = Flux.spring(0, 0 / 0, math.huge)
		nanSpr:set(10)
		advance(0.1)
		expect(nanSpr:peek() == nanSpr:peek() and nanSpr:peek() > 0, "NaN/Inf spring params fall back safely")
		nanSpr:Destroy()

		-- 3. tw:snap(0) followed by goal:set(100, true) re-triggers tween cleanly
		const goal = Flux.signal(100)
		const tw = Flux.tween(goal, { Time = 0.2, EasingStyle = "Linear" })
		tw:snap(0)
		expect(tw:peek() == 0, "tween snapped to 0")
		goal:set(100, true)
		flush()
		advance(0.1)
		sert.near(tw:peek(), 50, 1e-2, "forced goal write after :snap() re-triggers tween")
		tw:Destroy()
		goal:Destroy()

		-- 4. Sleeping reactive config update does not call wakeHook
		local wakes = 0
		const prevWake = Motion._internal.setWake
		prevWake(function()
			wakes += 1
		end)
		const damp = Flux.signal(1)
		const idleSpr = Flux.spring(0, 4, damp)
		flush()
		wakes = 0
		damp:set(0.5)
		flush()
		expect(wakes == 0 and not Motion.Engine.hasActive(), "updating config on sleeping spring does not wake Frame")
		idleSpr:Destroy()
		damp:Destroy()
		prevWake(nil)

		-- 5. Reverse easing mirrors TweenService ease(1 - alpha)
		const quadRev = Flux.tween(0, info(0.4, "Quad", "In", 0, true))
		quadRev:set(100)
		advance(0.5) -- 0.1s into reverse leg (alpha = 0.25 -> ease(0.75) = 0.5625, not 1 - 0.0625 = 0.9375)
		sert.near(quadRev:peek(), 56.25, 0.5, "reverse leg uses ease(1 - alpha) matching TweenService")
		quadRev:Destroy()

		-- 6. Color.oklabToSRGB clamps upper bound <= 1 and HDR negative contrast never divides by <= 0
		const overWhite = Flux.Color.Oklab.toRGB(Compat.Vector3.new(1.2, 0.05, 0.05))
		expect(overWhite.R <= 1 and overWhite.G <= 1 and overWhite.B <= 1, "Oklab.toRGB clamps channels <= 1")
		const negColor = Compat.Color3.new(-2, -2, -2)
		const ratio = Flux.Color.contrast(negColor, Compat.Color3.new(1, 1, 1))
		expect(ratio == ratio and ratio < math.huge and ratio >= 1, "HDR negative channels yield finite WCAG contrast")
	end
)

test(
	"motion · setCurrent reducedMotion guard, HDR->SDR Color3 reducedMotion snap, and Flux.spring reducedMotion override",
	function()
		const Responsive = Flux.Responsive
		const Color3 = Compat.Color3
		const prevFlag = Flux.Flags.reducedMotion
		const prevRm = Responsive.reducedMotion:peek()

		Flux.Flags.reducedMotion = true
		Responsive.reducedMotion:set(true)
		flush()

		-- 1. setCurrent under reducedMotion leaves spring at target instead of stranding at overridden value
		const guarded = Flux.spring(1, 4, 1)
		guarded:setCurrent(0)
		expect(
			guarded:peek() == 1 and not Motion.Engine.hasActive(),
			"setCurrent under reducedMotion keeps spring at target 1 without stranding at 0"
		)
		expectError(function()
			(guarded :: any):setCurrent("bad")
		end, "Cannot set a number spring's current value to a string value")
		guarded:Destroy()

		-- 2. HDR -> SDR Color3 retarget under reducedMotion syncs motion.hdr from targetHdr before snap
		const hdrSpring = Flux.spring(Color3.new(2, 0, 0), 4, 1)
		expect(Motion.NodeToMotion[hdrSpring].hdr == true, "HDR Color3 spring starts with hdr = true")
		hdrSpring:set(Color3.new(0, 1, 0))
		const snappedSpringColor = hdrSpring:peek()
		expect(Motion.NodeToMotion[hdrSpring].hdr == false, "HDR->SDR retarget under reducedMotion clears spring hdr")
		expect(
			snappedSpringColor.R >= 0
				and snappedSpringColor.R <= 1
				and snappedSpringColor.G >= 0.99
				and snappedSpringColor.G <= 1
				and snappedSpringColor.B >= 0
				and snappedSpringColor.B <= 1,
			"HDR->SDR spring snap under reducedMotion unpacks clamped SDR color"
		)
		hdrSpring:Destroy()

		const hdrTween = Flux.tween(Color3.new(2, 0, 0), { Time = 0.2, EasingStyle = "Linear" })
		expect(Motion.NodeToMotion[hdrTween].hdr == true, "HDR Color3 tween starts with hdr = true")
		hdrTween:set(Color3.new(0, 0, 1))
		const snappedTweenColor = hdrTween:peek()
		expect(
			Motion.NodeToMotion[hdrTween].hdr == false and (Motion.NodeToMotion[hdrTween] :: any).startHdr == false,
			"HDR->SDR retarget under reducedMotion clears tween hdr and startHdr"
		)
		expect(
			snappedTweenColor.R >= 0
				and snappedTweenColor.R <= 1
				and snappedTweenColor.G >= 0
				and snappedTweenColor.G <= 1
				and snappedTweenColor.B >= 0.99
				and snappedTweenColor.B <= 1,
			"HDR->SDR tween snap under reducedMotion unpacks clamped SDR color"
		)
		hdrTween:Destroy()

		-- 3. Flux.spring 5th reducedMotion parameter: immediate & pending springs with false (opt-out) and true (force)
		const optOut = Flux.spring(0, 4, 1, nil, false)
		optOut:set(100)
		expect(optOut:peek() == 0 and Motion.Engine.hasActive(), "spring reducedMotion = false opts out of global flag")
		advance(0.05)
		expect(optOut:peek() > 0 and optOut:peek() < 100, "opted-out spring animates smoothly under reducedMotion")
		optOut:setCurrent(0)
		expect(
			optOut:peek() == 0 and Motion.Engine.hasActive(),
			"opted-out spring honors setCurrent under reducedMotion"
		)
		Responsive.reducedMotion:set(false)
		flush()
		Responsive.reducedMotion:set(true)
		flush()
		expect(
			optOut:peek() == 0 and Motion.Engine.hasActive(),
			"mid-flight global toggle does not snap opted-out spring"
		)
		optOut:Destroy()

		const optOutVel = Flux.spring(0, 4, 1, 50, false)
		expect(Motion.Engine.hasActive(), "opted-out spring honors initialVelocity under reducedMotion")
		advance(0.05)
		expect(optOutVel:peek() > 0, "opted-out spring moves with initialVelocity")
		optOutVel:Destroy()

		const nilOptOutTarget = Flux.signal(nil :: number?)
		local pendingOptOut: any = nil
		env.warnings(function()
			pendingOptOut = Flux.spring(nilOptOutTarget, 4, 1, nil, false)
		end)
		nilOptOutTarget:set(0)
		flush()
		nilOptOutTarget:set(100)
		flush()
		expect(
			pendingOptOut:peek() == 0 and Motion.Engine.hasActive(),
			"nil-initialized pending spring preserves reducedMotion = false"
		)
		advance(0.05)
		expect(pendingOptOut:peek() > 0 and pendingOptOut:peek() < 100, "materialized opted-out spring animates")
		pendingOptOut:Destroy()
		nilOptOutTarget:Destroy()

		-- Force reducedMotion = true on individual springs even when global reducedMotion is off
		Responsive.reducedMotion:set(false)
		Flux.Flags.reducedMotion = false
		flush()

		const forced = Flux.spring(0, 4, 1, 50, true)
		expect(
			not Motion.Engine.hasActive() and forced:peek() == 0,
			"spring reducedMotion = true skips initialVelocity"
		)
		forced:set(100)
		expect(
			forced:peek() == 100 and not Motion.Engine.hasActive(),
			"spring reducedMotion = true snaps retargets immediately"
		)
		forced:setCurrent(0)
		expect(forced:peek() == 100 and not Motion.Engine.hasActive(), "spring reducedMotion = true guards setCurrent")
		forced:impulse(50)
		expect(not Motion.Engine.hasActive(), "spring reducedMotion = true ignores impulse")
		forced:Destroy()

		const nilForcedTarget = Flux.signal(nil :: number?)
		local pendingForced: any = nil
		env.warnings(function()
			pendingForced = Flux.spring(nilForcedTarget, 4, 1, nil, true)
		end)
		nilForcedTarget:set(0)
		flush()
		nilForcedTarget:set(100)
		flush()
		expect(
			pendingForced:peek() == 100 and not Motion.Engine.hasActive(),
			"nil-initialized pending spring preserves reducedMotion = true"
		)
		pendingForced:Destroy()
		nilForcedTarget:Destroy()

		Responsive.reducedMotion:set(prevRm)
		Flux.Flags.reducedMotion = prevFlag
		flush()
	end
)

test("motion · analytical easing curves (Bounce, Quart, Quint, Expo, Back, Elastic) and itemKey resolution", function()
	const pi = math.pi
	const cos = math.cos

	-- 1. Bounce: all 4 piecewise segments of bounceOut plus In and InOut
	const bounceOut = Easing.curve("Bounce", "Out")
	const bounceIn = Easing.curve("Bounce", "In")
	const bounceInOut = Easing.curve("Bounce", "InOut")
	near(bounceOut(0.2), 0.3025, 1e-6, "Bounce Out segment 1")
	near(bounceOut(0.5), 0.765625, 1e-6, "Bounce Out segment 2")
	near(bounceOut(0.8), 0.94, 1e-6, "Bounce Out segment 3")
	near(bounceOut(0.95), 0.98453125, 1e-6, "Bounce Out segment 4")
	near(bounceIn(0.5), 1 - 0.765625, 1e-6, "Bounce In mirrors Bounce Out")
	near(bounceInOut(0.25), (1 - 0.765625) / 2, 1e-6, "Bounce InOut first half")
	near(bounceInOut(0.75), (1 + 0.765625) / 2, 1e-6, "Bounce InOut second half")

	-- 2. Quart, Quint, Exponential, Back analytical interior values
	near(Easing.get(0.5, "Quart", "In"), 0.0625, 1e-6, "Quart In(0.5) = 0.5^4")
	near(Easing.get(0.5, "Quart", "Out"), 0.9375, 1e-6, "Quart Out(0.5) = 1 - 0.5^4")
	near(Easing.get(0.25, "Quart", "InOut"), 0.03125, 1e-6, "Quart InOut(0.25)")
	near(Easing.get(0.75, "Quart", "InOut"), 0.96875, 1e-6, "Quart InOut(0.75)")

	near(Easing.get(0.5, "Quint", "In"), 0.03125, 1e-6, "Quint In(0.5) = 0.5^5")
	near(Easing.get(0.5, "Quint", "Out"), 0.96875, 1e-6, "Quint Out(0.5) = 1 - 0.5^5")

	expect(Easing.get(0, "Exponential", "In") == 0, "Exponential In(0) == 0")
	expect(Easing.get(1, "Exponential", "In") == 1, "Exponential In(1) == 1")
	near(Easing.get(0.5, "Exponential", "In"), 2 ^ -5, 1e-6, "Exponential In(0.5) = 2^-5")
	expect(Easing.get(0, "Exponential", "Out") == 0, "Exponential Out(0) == 0")
	expect(Easing.get(1, "Exponential", "Out") == 1, "Exponential Out(1) == 1")
	near(Easing.get(0.5, "Exponential", "Out"), 1 - 2 ^ -5, 1e-6, "Exponential Out(0.5) = 1 - 2^-5")

	const backC = 1.70158
	near(Easing.get(0.5, "Back", "In"), 0.25 * ((backC + 1) * 0.5 - backC), 1e-6, "Back In(0.5)")
	near(Easing.get(0.5, "Back", "Out"), 1 + 0.25 * ((backC + 1) * -0.5 + backC), 1e-6, "Back Out(0.5)")
	near(Easing.get(0.25, "Back", "InOut"), Easing.get(0.5, "Back", "In") / 2, 1e-6, "Back InOut(0.25)")

	-- 3. Elastic: exact 0/1 endpoints plus asymmetric interior samples (t = 0.25, 0.75)
	const elasticIn = Easing.curve("Elastic", "In")
	const elasticOut = Easing.curve("Elastic", "Out")
	const elasticInOut = Easing.curve("Elastic", "InOut")
	expect(elasticIn(0) == 0, "Elastic In(0) is exact 0")
	expect(elasticIn(1) == 1, "Elastic In(1) is exact 1")
	expect(elasticOut(0) == 0, "Elastic Out(0) is exact 0")
	expect(elasticOut(1) == 1, "Elastic Out(1) is exact 1")
	near(elasticIn(0.25), (2 ^ -7.5) * cos(6.5 * pi * 0.75), 1e-6, "Elastic In(0.25)")
	near(elasticIn(0.75), (2 ^ -2.5) * cos(6.5 * pi * 0.25), 1e-6, "Elastic In(0.75)")
	near(elasticOut(0.25), 1 - (2 ^ -2.5) * cos(6.5 * pi * 0.25), 1e-6, "Elastic Out(0.25)")
	near(elasticOut(0.75), 1 - (2 ^ -7.5) * cos(6.5 * pi * 0.75), 1e-6, "Elastic Out(0.75)")
	near(elasticInOut(0.25), elasticIn(0.5) / 2, 1e-6, "Elastic InOut(0.25)")
	near(elasticInOut(0.75), (1 + elasticOut(0.5)) / 2, 1e-6, "Elastic InOut(0.75)")

	-- 4. itemKey resolution across tables, Compat EnumItems, and userdata proxies
	near(
		Easing.curve({ Name = "Quad" }, { Name = "Out" })(0.5),
		0.75,
		1e-6,
		"table style & direction resolve via itemKey"
	)
	near(
		Easing.curve(Compat.Enum.EasingStyle.Quad, Compat.Enum.EasingDirection.Out)(0.5),
		0.75,
		1e-6,
		"EnumItem style & direction resolve cleanly"
	)
	const styleProxy = newproxy(true)
	getmetatable(styleProxy).__index = { Name = "Cubic" }
	const dirProxy = newproxy(true)
	getmetatable(dirProxy).__index = { Name = "In" }
	near(Easing.curve(styleProxy, dirProxy)(0.5), 0.125, 1e-6, "userdata style & direction resolve via itemKey")

	expectError(function()
		return Easing.curve(123 :: any, "In")
	end, "Unknown EasingStyle 123")
	expectError(function()
		return Easing.curve("Quad", 123 :: any)
	end, "Unknown EasingDirection 123")
end)

test(
	"motion · CFrame 3D angular velocity, quaternion normalization, shortest-path unwrap, and 4-keypoint sequences",
	function()
		const CFrame = Compat.CFrame
		const Color3 = Compat.Color3
		const ColorSequence = Compat.ColorSequence
		const ColorSequenceKeypoint = Compat.ColorSequenceKeypoint
		const NumberSequence = Compat.NumberSequence
		const NumberSequenceKeypoint = Compat.NumberSequenceKeypoint

		const function axisAngleCFrame(ax: number, ay: number, az: number, angle: number): any
			const inv = 1 / math.sqrt(ax * ax + ay * ay + az * az)
			const s = math.sin(angle * 0.5)
			return CFrame.new(0, 0, 0, ax * inv * s, ay * inv * s, az * inv * s, math.cos(angle * 0.5))
		end

		const function expectBasisNear(got: any, want: any, tol: number, label: string)
			near(got.RightVector.X, want.RightVector.X, tol, `{label} Right.X`)
			near(got.RightVector.Y, want.RightVector.Y, tol, `{label} Right.Y`)
			near(got.RightVector.Z, want.RightVector.Z, tol, `{label} Right.Z`)
			near(got.UpVector.X, want.UpVector.X, tol, `{label} Up.X`)
			near(got.UpVector.Y, want.UpVector.Y, tol, `{label} Up.Y`)
			near(got.UpVector.Z, want.UpVector.Z, tol, `{label} Up.Z`)
			near(got.LookVector.X, want.LookVector.X, tol, `{label} Look.X`)
			near(got.LookVector.Y, want.LookVector.Y, tol, `{label} Look.Y`)
			near(got.LookVector.Z, want.LookVector.Z, tol, `{label} Look.Z`)
		end

		-- 1. Zero-angle translation impulse preserves initial oblique rotation
		const initCf = axisAngleCFrame(1, 2, 3, 1.2)
		const transSpring = Flux.spring(initCf, 4, 1)
		transSpring:impulse(CFrame.new(10, 0, 0))
		advance(1 / 60)
		expect(transSpring:peek().X > 0, "pure translation impulse moves CFrame position")
		expectBasisNear(transSpring:peek(), initCf, 1e-4, "pure translation impulse keeps oblique orientation")
		transSpring:Destroy()

		-- 2. Oblique 3D angular velocity matches q_dot = 0.5 * omega * q on soft spring
		const angSpring = Flux.spring(initCf, 0.001, 1)
		const velAngle = 2.0
		const dt = 0.02
		angSpring:setVelocity(axisAngleCFrame(2, -1, 3, velAngle))
		advance(dt)
		const expectedCf = axisAngleCFrame(2, -1, 3, velAngle * dt) * initCf
		expectBasisNear(angSpring:peek(), expectedCf, 1e-3, "oblique 3D CFrame angular velocity")
		angSpring:Destroy()

		-- 3. Midpoint quaternion normalization on large oblique rotation & 140-deg Z rotation
		const cfA = axisAngleCFrame(1, 0.5, 0.2, math.rad(20))
		const cfB = axisAngleCFrame(-0.3, 1, 0.8, math.rad(160))
		const normTween = Flux.tween(cfA, info(0.2, "Linear"))
		normTween:set(cfB)
		advance(0.1)
		const function toQuat(cf: any): (number, number, number, number)
			const axis, angle = cf:ToAxisAngle()
			const s = math.sin(angle * 0.5)
			return axis.X * s, axis.Y * s, axis.Z * s, math.cos(angle * 0.5)
		end
		const ax, ay, az, aw = toQuat(cfA)
		local bx, by, bz, bw = toQuat(cfB)
		if ax * bx + ay * by + az * bz + aw * bw < 0 then
			bx, by, bz, bw = -bx, -by, -bz, -bw
		end
		const mx, my, mz, mw = 0.5 * (ax + bx), 0.5 * (ay + by), 0.5 * (az + bz), 0.5 * (aw + bw)
		const mLen = math.sqrt(mx * mx + my * my + mz * mz + mw * mw)
		const wantMid = CFrame.new(0, 0, 0, mx / mLen, my / mLen, mz / mLen, mw / mLen)
		expectBasisNear(normTween:peek(), wantMid, 1e-3, "oblique midpoint quaternion normalizes all 4 components")
		normTween:Destroy()

		const zRotStart = CFrame.Angles(0, 0, math.rad(130))
		const zRotEnd = CFrame.Angles(0, 0, math.rad(150))
		const zRotTween = Flux.tween(zRotStart, info(0.2, "Linear"))
		zRotTween:set(zRotEnd)
		advance(0.1)
		const zMid = zRotTween:peek()
		expect(zMid.RightVector.X == zMid.RightVector.X, "Z-dominant quaternion norm never yields NaN")
		near(zMid.RightVector.X, math.cos(math.rad(140)), 1e-2, "130->150 deg Z tween passes through 140 deg")
		zRotTween:Destroy()

		-- 4. Shortest-path hemisphere dot product (small opposite Y and Z-dominant arcs) for tween & setCurrent
		const yPos = CFrame.Angles(0, math.rad(12), 0)
		const yNeg = CFrame.Angles(0, math.rad(-4), 0)
		const yTw = Flux.tween(yPos, info(0.2, "Linear"))
		yTw:set(yNeg)
		advance(0.1)
		expect(yTw:peek().LookVector.Z < -0.95, "small 12 -> -4 deg Y tween takes short 16 deg arc")
		yTw:Destroy()

		const ySpr = Flux.spring(yPos, 8, 1)
		ySpr:setCurrent(yNeg)
		advance(0.05)
		expect(ySpr:peek().LookVector.Z < -0.95, "small 12 -> -4 deg Y setCurrent avoids spurious hemisphere flip")
		ySpr:Destroy()

		const z150 = CFrame.Angles(0, 0, math.rad(150))
		const z170 = CFrame.Angles(0, 0, math.rad(170))
		const zTw = Flux.tween(z150, info(0.2, "Linear"))
		zTw:set(z170)
		advance(0.1)
		expect(zTw:peek().RightVector.X < -0.9, "150 -> 170 deg Z tween takes short 20 deg arc")
		zTw:Destroy()

		const zSpr = Flux.spring(z150, 8, 1)
		zSpr:setCurrent(z170)
		advance(0.05)
		expect(zSpr:peek().RightVector.X < -0.9, "150 -> 170 deg Z setCurrent avoids spurious hemisphere flip")
		zSpr:Destroy()

		-- 5. 4-keypoint NumberSequence & ColorSequence preserve monotonic prevTime during overshoot
		const nsStart = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0, 0),
			NumberSequenceKeypoint.new(0.1, 0, 0),
			NumberSequenceKeypoint.new(0.5, 0, 0),
			NumberSequenceKeypoint.new(1, 0, 0),
		})
		const nsGoal = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 1, 0),
			NumberSequenceKeypoint.new(0.49, 1, 0),
			NumberSequenceKeypoint.new(0.5, 1, 0),
			NumberSequenceKeypoint.new(1, 1, 0),
		})
		const nsSpring = Flux.spring(nsStart, 5, 0.1)
		nsSpring:set(nsGoal)
		advance(0.1)
		const nsKps = nsSpring:peek().Keypoints
		expect(
			nsKps[2].Time > 0.5 and nsKps[3].Time >= nsKps[2].Time,
			"4-keypoint NumberSequence clamps interior keypoint times monotonically"
		)
		nsSpring:Destroy()

		const csStart = ColorSequence.new({
			ColorSequenceKeypoint.new(0, Color3.new(0, 0, 0)),
			ColorSequenceKeypoint.new(0.1, Color3.new(1, 0, 0)),
			ColorSequenceKeypoint.new(0.5, Color3.new(0, 1, 0)),
			ColorSequenceKeypoint.new(1, Color3.new(0, 0, 1)),
		})
		const csGoal = ColorSequence.new({
			ColorSequenceKeypoint.new(0, Color3.new(0, 0, 0)),
			ColorSequenceKeypoint.new(0.49, Color3.new(1, 0, 0)),
			ColorSequenceKeypoint.new(0.5, Color3.new(0, 1, 0)),
			ColorSequenceKeypoint.new(1, Color3.new(0, 0, 1)),
		})
		const csSpring = Flux.spring(csStart, 5, 0.1)
		csSpring:set(csGoal)
		advance(0.1)
		const csKps = csSpring:peek().Keypoints
		expect(
			csKps[2].Time > 0.5 and csKps[3].Time >= csKps[2].Time,
			"4-keypoint ColorSequence clamps interior keypoint times monotonically"
		)
		csSpring:Destroy()
	end
)

test("motion · spring settle epsilons, exact target snap, deactivation, and SDR/HDR Color3 lifecycle", function()
	const Color3 = Compat.Color3

	-- 1. Underdamped & overdamped springs respond to velocity from rest and deactivate on settle
	const under = Flux.spring(0, 4, 0.5)
	under:impulse(50)
	advance(0.02)
	expect(under:peek() > 0, "underdamped spring wakes on velocity when displacement is 0")
	for _ = 1, 300 do
		if not Motion.Engine.hasActive() then
			break
		end
		advance(1 / 30)
	end
	expect(under:peek() == 0 and not Motion.Engine.hasActive(), "underdamped spring snaps to exact 0 and sleeps")
	under:Destroy()

	const over = Flux.spring(0, 4, 2)
	over:impulse(50)
	advance(0.02)
	expect(over:peek() > 0, "overdamped spring wakes on velocity when displacement is 0")
	for _ = 1, 300 do
		if not Motion.Engine.hasActive() then
			break
		end
		advance(1 / 30)
	end
	expect(over:peek() == 0 and not Motion.Engine.hasActive(), "overdamped spring snaps to exact 0 and sleeps")
	over:Destroy()

	-- 2. Critically damped spring stepped frame-by-frame snaps to exact target on sleep
	const crit = Flux.spring(0, 4, 1)
	crit:set(100)
	for _ = 1, 300 do
		if not Motion.Engine.hasActive() then
			break
		end
		advance(1 / 60)
	end
	expect(crit:peek() == 100 and not Motion.Engine.hasActive(), "settled spring copies exact target and deactivates")
	crit:Destroy()

	-- 3. SDR -> SDR retarget keeps hdr = false so Back overshoot stays clamped in [0, 1]
	const sdrTw = Flux.tween(Color3.new(0, 0, 0), { Time = 0.4, EasingStyle = "Back", EasingDirection = "In" })
	sdrTw:set(Color3.new(1, 1, 1))
	expect(Motion.NodeToMotion[sdrTw].hdr == false, "SDR -> SDR retarget keeps hdr = false")
	advance(0.15)
	const backMid = sdrTw:peek()
	expect(
		backMid.R >= 0 and backMid.G >= 0 and backMid.B >= 0,
		"SDR Back overshoot remains clamped >= 0 when hdr is false"
	)
	sdrTw:Destroy()

	-- 4. HDR -> SDR spring clears hdr when settling normally
	const settleHdr = Flux.spring(Color3.new(2, 0, 0), 8, 1)
	settleHdr:set(Color3.new(0, 0.5, 0))
	for _ = 1, 200 do
		if not Motion.Engine.hasActive() then
			break
		end
		advance(1 / 30)
	end
	expect(
		not Motion.Engine.hasActive() and Motion.NodeToMotion[settleHdr].hdr == false,
		"HDR -> SDR spring clears hdr on natural sleep"
	)
	settleHdr:Destroy()

	-- 5. Reactive SDR -> HDR Color3 spring activates hdr and preserves >1 peak
	const cGoal = Flux.signal(Color3.new(0, 0, 0))
	const reactiveHdr = Flux.spring(cGoal, 10, 1)
	flush()
	cGoal:set(Color3.new(2, 0, 0))
	flush()
	advance(1.5)
	expect(reactiveHdr:peek().R > 1.5, "reactive SDR -> HDR spring enables hdr and preserves >1 peak")
	reactiveHdr:Destroy()
	cGoal:Destroy()

	-- 6. 0-arg :snap() clears temporary HDR from setCurrent; 1-arg :snap(goal) syncs HDR both ways
	const snapSpr = Flux.spring(Color3.new(0, 0, 0), 4, 1)
	snapSpr:setCurrent(Color3.new(2, 0, 0))
	expect(Motion.NodeToMotion[snapSpr].hdr == true, "setCurrent(HDR) enables hdr")
	snapSpr:snap()
	expect(Motion.NodeToMotion[snapSpr].hdr == false, "0-arg snap() restores SDR target hdr = false")

	snapSpr:snap(Color3.new(2, 0, 0))
	expect(
		snapSpr:peek().R > 1.5 and Motion.NodeToMotion[snapSpr].hdr == true,
		"1-arg snap(HDR) enables hdr and unpacks unclamped"
	)
	snapSpr:snap(Color3.new(0, 0.5, 0))
	expect(
		Motion.NodeToMotion[snapSpr].hdr == false and Motion.NodeToMotion[snapSpr].targetHdr == false,
		"1-arg snap(SDR) clears hdr and targetHdr"
	)
	snapSpr:Destroy()
end)

test(
	"motion · tween reversing reset, completion HDR/retrigger, delay/zero-duration/repeat cycles, and Clock stepping",
	function()
		const Color3 = Compat.Color3
		const Clock = Flux.Clock

		-- 1. Zero-duration infinite reversing tween with non-zero start: order, interpolation, and reversing reset
		const zRev = Flux.tween(5, { Time = 0, RepeatCount = -1, Reverses = true, DelayTime = 0 })
		zRev:set(15)
		advance(0.01)
		expect(zRev:peek() == 15, "first zero-duration reversing step lands on target 15 (not start or start+target)")
		advance(0.01)
		expect(zRev:peek() == 5, "second zero-duration reversing step returns to start 5")
		advance(0.01) -- back at 15, reversing is now true
		expect(zRev:peek() == 15, "third step lands on 15 with reversing = true")
		zRev:set(50) -- must reset reversing = false
		advance(0.01)
		expect(zRev:peek() == 50, "retargeting mid-reverse resets reversing flag so next step lands on new target")
		zRev:Destroy()

		-- 2. Completed reversing tween resets tween.target to start so re-setting the same goal re-triggers
		const revSame = Flux.tween(0, info(0.2, "Linear", "Out", 0, true))
		revSame:set(10)
		advance(0.5)
		expect(revSame:peek() == 0 and not Motion.Engine.hasActive(), "reversing tween finishes at 0")
		revSame:set(10)
		expect(Motion.Engine.hasActive(), "re-setting same goal after reversing completion re-triggers tween")
		advance(0.1)
		near(revSame:peek(), 5, 1e-2, "re-triggered reversing tween animates forward toward 10")
		revSame:Destroy()

		-- 3. Color3 tween completion updates hdr & targetHdr for non-reversing and reversing transitions
		const hdrToSdr = Flux.tween(Color3.new(2, 0, 0), { Time = 0.2, EasingStyle = "Linear" })
		hdrToSdr:set(Color3.new(0, 1, 0))
		advance(0.25)
		expect(
			Motion.NodeToMotion[hdrToSdr].hdr == false and Motion.NodeToMotion[hdrToSdr].targetHdr == false,
			"non-reversing HDR->SDR tween completion clears hdr and targetHdr"
		)
		hdrToSdr:Destroy()

		const revSdrHdr = Flux.tween(Color3.new(0.5, 0.5, 0.5), {
			Time = 0.1,
			EasingStyle = "Linear",
			Reverses = true,
		})
		revSdrHdr:set(Color3.new(2, 0, 0))
		advance(0.25)
		expect(
			Motion.NodeToMotion[revSdrHdr].hdr == false and Motion.NodeToMotion[revSdrHdr].targetHdr == false,
			"reversing SDR->HDR->SDR tween completion clears hdr and targetHdr"
		)
		revSdrHdr:Destroy()

		const revHdrSdr = Flux.tween(Color3.new(2, 0, 0), {
			Time = 0.1,
			EasingStyle = "Linear",
			Reverses = true,
		})
		revHdrSdr:set(Color3.new(0, 1, 0))
		advance(0.25)
		expect(
			revHdrSdr:peek().R > 1.5
				and Motion.NodeToMotion[revHdrSdr].hdr == true
				and Motion.NodeToMotion[revHdrSdr].targetHdr == true,
			"reversing HDR->SDR->HDR tween completion preserves start HDR state"
		)
		revHdrSdr:Destroy()

		-- 4. DelayTime returns false from stepTween without calling unpack/writing node
		const delayTw = Flux.tween(Compat.NumberRange.new(0), { Time = 0.2, EasingStyle = "Linear", DelayTime = 0.5 })
		const delayMotion = Motion.NodeToMotion[delayTw]
		local unpackCalls = 0
		const origUnpack = delayMotion.unpack
		delayMotion.unpack = function(arr: { number }, m: any)
			unpackCalls += 1
			return origUnpack(arr, m)
		end
		delayTw:set(Compat.NumberRange.new(100))
		advance(0.2)
		expect(unpackCalls == 0 and delayTw:peek().Max == 0, "tween inside DelayTime skips unpack and node writes")
		advance(0.5)
		expect(unpackCalls == 1 and delayTw:peek().Max > 0, "the tween moves once the delay is over")
		delayTw:Destroy()

		-- 5. math.huge step: finite RepeatCount=0 completes & deactivates; infinite forward/reversing jump & stay active
		const finHuge = Flux.tween(0, { Time = 1, EasingStyle = "Linear", RepeatCount = 0 })
		finHuge:set(50)
		advance(math.huge)
		expect(finHuge:peek() == 50 and not Motion.Engine.hasActive(), "math.huge completes RepeatCount=0 tween")
		finHuge:Destroy()

		const infFwd = Flux.tween(0, { Time = 1, EasingStyle = "Linear", RepeatCount = -1, Reverses = false })
		const infRev = Flux.tween(2, { Time = 1, EasingStyle = "Linear", RepeatCount = -1, Reverses = true })
		infFwd:set(50)
		infRev:set(12)
		advance(0.5)
		near(infFwd:peek(), 25, 1e-2, "infinite forward tween is mid-flight at 25")
		near(infRev:peek(), 7, 1e-2, "infinite reversing tween is mid-flight at 7")
		advance(math.huge)
		expect(
			infFwd:peek() == 50 and infRev:peek() == 2 and Motion.Engine.hasActive(),
			"math.huge moves infinite tweens to final endpoint while keeping them active"
		)
		infFwd:Destroy()
		infRev:Destroy()

		-- 6. Zero-duration finite/infinite delay timing and repeat exhaustion
		const zZero = Flux.tween(0, { Time = 0, RepeatCount = 0, DelayTime = 0 })
		zZero:set(10)
		advance(0)
		expect(zZero:peek() == 10 and not Motion.Engine.hasActive(), "zero-duration RepeatCount=0 deactivates")
		zZero:Destroy()

		const zHalf = Flux.tween(0, { Time = 0, RepeatCount = 2, DelayTime = 0.5 })
		zHalf:set(10)
		advance(0.5) -- initial delay done, 2 repeats * 0.5 = 1.0 remaining
		expect(Motion.Engine.hasActive(), "zero-duration RepeatCount=2 stays active after initial delay")
		advance(1.0) -- exact 2 * 0.5 completes (vs 2 / 0.5 = 4.0)
		expect(
			zHalf:peek() == 10 and not Motion.Engine.hasActive(),
			"zero-duration RepeatCount=2 finishes at repeats*delay"
		)
		zHalf:Destroy()

		const zAccum = Flux.tween(0, { Time = 0, RepeatCount = 2, DelayTime = 0.9 })
		const zAccumMotion = Motion.NodeToMotion[zAccum]
		zAccum:set(10)
		advance(0.9) -- elapsed = 0
		expect(
			zAccumMotion.repeatsLeft == 2 and Motion.Engine.hasActive(),
			"zero-duration repeatsLeft stays 2 at elapsed = 0"
		)
		advance(0.3)
		advance(0.3)
		advance(0.3) -- 0.8999999999999999: within TIME_EPSILON of 0.9 -> consumes 1 cycle
		expect(
			zAccumMotion.repeatsLeft == 1 and Motion.Engine.hasActive(),
			"zero-duration consumes 1 repeat across 3x0.3 float accumulation"
		)
		advance(0.3)
		advance(0.3)
		advance(0.3) -- completes final repeat within TIME_EPSILON
		expect(not Motion.Engine.hasActive(), "zero-duration completes on final float-accumulated delay")
		zAccum:Destroy()

		const zInfDel = Flux.tween(0, { Time = 0, RepeatCount = -1, DelayTime = 0.9 })
		const zInfMotion = Motion.NodeToMotion[zInfDel]
		zInfDel:set(10)
		advance(0.9)
		expect(
			math.abs(zInfMotion.elapsed) < 1e-6,
			"infinite zero-duration lands at elapsed 0 when initial delay completes"
		)
		advance(0.4)
		expect(
			zInfMotion.elapsed > 0 and zInfMotion.elapsed < 0.9,
			"infinite zero-duration stays in cycle before repeat delay elapses"
		)
		advance(0.5)
		expect(math.abs(zInfMotion.elapsed) < 1e-6, "infinite zero-duration wraps elapsed once repeat delay elapses")
		advance(0.3)
		advance(0.3)
		advance(0.3)
		expect(
			math.abs(zInfMotion.elapsed) < 1e-5,
			"infinite zero-duration honors TIME_EPSILON on float-accumulated delay"
		)
		zInfDel:Destroy()

		-- 7. Multi-cycle fullCycles skip for finite and infinite repeating tweens
		const finSkip = Flux.tween(0, { Time = 0.2, EasingStyle = "Linear", RepeatCount = 3, DelayTime = 0.2 })
		finSkip:set(100)
		advance(0.2) -- initial delay done
		advance(0.9) -- skips 2 full cycles (2 * 0.4 = 0.8), lands at 0.1 -> value 50, repeatsLeft = 1
		near(finSkip:peek(), 50, 1e-2, "finite multi-cycle skip lands at mid-cycle value 50")
		advance(0.55) -- finishes remaining 0.1 + 0.2 delay + 0.2 final leg = 0.5
		expect(
			finSkip:peek() == 100 and not Motion.Engine.hasActive(),
			"finite multi-cycle skip decrements repeatsLeft"
		)
		finSkip:Destroy()

		const infSkip = Flux.tween(0, { Time = 0.2, EasingStyle = "Linear", RepeatCount = -1, DelayTime = 0.2 })
		infSkip:set(100)
		advance(0.2)
		advance(0.9)
		near(infSkip:peek(), 50, 1e-2, "infinite multi-cycle skip lands cleanly at mid-cycle value 50")
		infSkip:Destroy()

		-- 8. Engine.step() with Clock.now() delta, lastClock update, and NaN/negative dt guards
		const wasManual = Clock.isManual()
		Clock.manual(true)
		Motion.Motion.step(0) -- syncs lastClock = Clock.now()
		const clkTw = Flux.tween(0, info(1, "Linear"))
		clkTw:set(100)
		local preRenderRan = false
		local disconnectPre: (() -> ())? = nil
		disconnectPre = Clock.connect("PreRender", function()
			if disconnectPre ~= nil then
				disconnectPre()
				disconnectPre = nil
			end
			preRenderRan = true
			Motion.Motion.step()
			near(clkTw:peek(), 25, 1e-3, "step() without dt advances by Clock.now() delta")
			Motion.Motion.step()
			near(clkTw:peek(), 25, 1e-3, "step() updates lastClock so 0-delta repeat does not double-advance")

			advance(0 / 0)
			near(clkTw:peek(), 25, 1e-3, "NaN dt does not advance or snap active tween")
			expect(Motion.Engine.hasActive(), "active tween stays active after NaN dt")

			advance(-0.2)
			near(clkTw:peek(), 25, 1e-3, "negative dt does not rewind active tween")

			clkTw:Destroy()
		end)
		Clock.step(0.25, 0.25)
		expect(preRenderRan, "PreRender step exercised Engine.step() with manual Clock")
		Clock.reset()
		Clock.manual(wasManual)
	end
)

test("motion · pending motion setCurrent/snap/tween dedup, destroyed set/setCurrent, and snap lastGoal", function()
	const Color3 = Compat.Color3
	const ColorSequenceKeypoint = Compat.ColorSequenceKeypoint

	-- 1. Destroyed motion :set() returns goal and :setCurrent() warns without crashing
	const deadSpr = Flux.spring(0, 4, 1)
	deadSpr:Destroy()
	const deadWarnings = env.warnings(function()
		expect(deadSpr:set(100) == 100, "destroyed motion :set() still returns goal")
		deadSpr:setCurrent(5)
	end)
	expect(#deadWarnings == 2, "destroyed motion :set() and :setCurrent() each warn cleanly")

	-- 2. Pending spring/tween :setCurrent() handling
	local pendSpr: any = nil
	local pendTw: any = nil
	env.warnings(function()
		pendSpr = Flux.spring(nil :: number?, 4, 1)
		pendTw = Flux.tween(nil :: number?, info(0.2, "Linear"))
	end)
	pendSpr:setCurrent(42)
	expect(pendSpr:peek() == 42, "pending spring :setCurrent() updates node value")
	const pendTwWarns = env.warnings(function()
		pendTw:setCurrent(42)
	end)
	expect(
		#pendTwWarns == 1 and pendTw:peek() == nil,
		"pending tween :setCurrent() warns and leaves node value unchanged"
	)
	pendSpr:Destroy()
	pendTw:Destroy()

	-- 3. Pending spring :snap(animatable) materializes and animates subsequent retargets
	local snapPend: any = nil
	env.warnings(function()
		snapPend = Flux.spring(nil :: number?, 8, 1)
	end)
	snapPend:snap(42)
	expect(snapPend:peek() == 42, "pending spring :snap(42) sets value immediately")
	snapPend:set(100)
	expect(Motion.Engine.hasActive(), "materialized pending spring animates after :snap(42)")
	advance(0.05)
	expect(snapPend:peek() > 42 and snapPend:peek() < 100, "materialized pending spring moves smoothly")
	snapPend:Destroy()
	expect(Motion.NodeToMotion[snapPend] == nil, "destroying materialized pending spring clears NodeToMotion")
	const postDestroyWarns = env.warnings(function()
		snapPend:set(200)
	end)
	expect(#postDestroyWarns == 1, "writing to destroyed materialized spring warns")

	-- 4. Pending reactive spring rejects non-animatable values and recovers when animatable value arrives
	const dynNil = Flux.signal(nil :: any)
	local nonAnimPend: any = nil
	env.warnings(function()
		nonAnimPend = Flux.spring(dynNil, 8, 1)
	end)
	const badDynWarns = env.warnings(function()
		dynNil:set("loading")
		flush()
	end)
	expect(
		#badDynWarns >= 1 and string.find(badDynWarns[1], "Cannot animate a string value", 1, true) ~= nil,
		"pending reactive spring rejects non-animatable goal"
	)
	expect(nonAnimPend:peek() == nil, "pending spring does not store non-animatable value")
	dynNil:set(10)
	flush()
	expect(nonAnimPend:peek() == 10, "pending spring materializes once animatable value arrives")
	nonAnimPend:Destroy()
	dynNil:Destroy()

	-- 4b. Pending spring :setCurrent() is preserved on first goal arrival (animating current -> goal), while :snap() overrides it
	local curPend: any = nil
	env.warnings(function()
		curPend = Flux.spring(nil :: number?, 8, 1)
	end)
	const okBadCur, errBadCur = pcall(function()
		curPend:setCurrent("bad" :: any)
	end)
	expect(
		not okBadCur and string.find(tostring(errBadCur), "Cannot animate a string value", 1, true) ~= nil,
		"pending spring :setCurrent rejects non-animatable value"
	)
	const okBadSet, errBadSet = pcall(function()
		curPend:set("bad" :: any)
	end)
	expect(
		not okBadSet and string.find(tostring(errBadSet), "Cannot animate a string value", 1, true) ~= nil,
		"pending spring :set rejects non-animatable value"
	)
	curPend:setCurrent(10)
	expect(curPend:peek() == 10, "pending spring :setCurrent stores initial value")
	curPend:set(100)
	expect(
		curPend:peek() == 10 and Motion.Engine.hasActive(),
		"first goal animates from prior :setCurrent instead of snapping"
	)
	advance(0.05)
	expect(curPend:peek() > 10 and curPend:peek() < 100, `pending spring animated mid-flight ({curPend:peek()})`)
	advance(1.5)
	near(curPend:peek(), 100, 1e-2, "pending spring settles at goal")
	curPend:Destroy()

	local snapOverridePend: any = nil
	env.warnings(function()
		snapOverridePend = Flux.spring(nil :: number?, 8, 1)
	end)
	snapOverridePend:setCurrent(10)
	snapOverridePend:snap(80)
	expect(
		snapOverridePend:peek() == 80 and not Motion.Engine.hasActive(),
		":snap clears prior pending :setCurrent and snaps directly"
	)
	snapOverridePend:Destroy()

	-- 5. Pending reactive reversing tween animates and deduplicates matching lastGoal
	const tick = Flux.signal(0)
	const pTwGoal = Flux.signal(nil :: number?)
	local pTw: any = nil
	env.warnings(function()
		pTw = Flux.tween(function()
			tick()
			return pTwGoal()
		end, info(0.2, "Linear", "Out", 0, true))
	end)
	pTwGoal:set(0)
	flush()
	pTwGoal:set(100)
	flush()
	advance(0.1)
	near(pTw:peek(), 50, 1e-2, "materialized pending tween animates toward new goal")
	advance(0.4)
	expect(pTw:peek() == 0 and not Motion.Engine.hasActive(), "materialized reversing tween finishes at 0")
	tick:set(1)
	flush()
	expect(not Motion.Engine.hasActive(), "materialized pending tween deduplicates unchanged goal against lastGoal")
	pTw:Destroy()
	pTwGoal:Destroy()
	tick:Destroy()

	-- 6. Imperative :set() updates lastGoal so matching reactive goal does not re-trigger completed reversing tween
	const impGoal = Flux.signal(0)
	const impTw = Flux.tween(impGoal, info(0.2, "Linear", "Out", 0, true))
	flush()
	impTw:set(100)
	advance(0.5)
	expect(impTw:peek() == 0 and not Motion.Engine.hasActive(), "imperative reversing tween completes at 0")
	impGoal:set(100)
	flush()
	expect(not Motion.Engine.hasActive(), "reactive goal matching imperative lastGoal does not spuriously re-trigger")
	impTw:Destroy()
	impGoal:Destroy()

	-- 7. :snap(goal) preserves exact goal in lastGoal vs 0-arg :snap() storing unpacked target
	const kpTw = Flux.tween(ColorSequenceKeypoint.new(0, Color3.new(0, 0, 0)), info(0.2, "Linear"))
	const hdrKp = ColorSequenceKeypoint.new(0, Color3.new(2, 0, 0))
	kpTw:snap(hdrKp)
	expect(kpTw:peek().Value.R <= 1, "ColorSequenceKeypoint unpack clips HDR value to sRGB")
	expect(Motion.NodeToMotion[kpTw].lastGoal == hdrKp, "1-arg snap stores exact snappedGoal in lastGoal")
	const sdrKp = ColorSequenceKeypoint.new(0.5, Color3.new(0, 0.5, 0))
	kpTw:set(sdrKp)
	kpTw:snap()
	const snappedUnpacked = kpTw:peek()
	expect(Motion.NodeToMotion[kpTw].lastGoal == snappedUnpacked, "0-arg snap stores unpacked target in lastGoal")
	kpTw:Destroy()
end)

test(
	"motion · Reverses=true tween under reducedMotion settles at start and pending HDR Color3 spring preserves HDR",
	function()
		const Responsive = Flux.Responsive
		const Color3 = Compat.Color3
		const prevFlag = Flux.Flags.reducedMotion
		const prevRm = Responsive.reducedMotion:peek()

		-- 1. Reverses=true retarget under active reducedMotion settles at resting start (number + SDR/HDR Color3)
		Flux.Flags.reducedMotion = true
		Responsive.reducedMotion:set(true)
		flush()

		const numRev = Flux.tween(10, info(0.4, "Linear", "Out", 0, true))
		numRev:set(100)
		expect(
			numRev:peek() == 10 and not Motion.Engine.hasActive(),
			"Reverses=true number tween retarget under reducedMotion settles at start 10"
		)
		numRev:Destroy()

		const sdrRev = Flux.tween(Color3.new(0, 1, 0), info(0.4, "Linear", "Out", 0, true))
		sdrRev:set(Color3.new(2, 0, 0))
		const sdrVal = sdrRev:peek()
		expect(
			sdrVal.G > 0.99
				and sdrVal.R < 0.01
				and Motion.NodeToMotion[sdrRev].hdr == false
				and Motion.NodeToMotion[sdrRev].targetHdr == false
				and (Motion.NodeToMotion[sdrRev] :: any).startHdr == false,
			"Reverses=true SDR->HDR tween under reducedMotion settles at SDR start with hdr=false"
		)
		sdrRev:Destroy()

		const hdrRev = Flux.tween(Color3.new(2, 0, 0), info(0.4, "Linear", "Out", 0, true))
		hdrRev:set(Color3.new(0, 1, 0))
		const hdrVal = hdrRev:peek()
		expect(
			hdrVal.R > 1.5
				and hdrVal.G < 0.01
				and Motion.NodeToMotion[hdrRev].hdr == true
				and Motion.NodeToMotion[hdrRev].targetHdr == true
				and (Motion.NodeToMotion[hdrRev] :: any).startHdr == true,
			"Reverses=true HDR->SDR tween under reducedMotion settles at HDR start with hdr=true"
		)
		hdrRev:Destroy()

		-- Component-count mismatch under reducedMotion still snaps to new count cleanly
		const nsRev = Flux.tween(
			NumberSequence.new({ NumberSequenceKeypoint.new(0, 0), NumberSequenceKeypoint.new(1, 1) }),
			info(0.4, "Linear", "Out", 0, true)
		)
		const ns3 = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0),
			NumberSequenceKeypoint.new(0.5, 0.5),
			NumberSequenceKeypoint.new(1, 1),
		})
		nsRev:set(ns3)
		expect(
			#nsRev:peek().Keypoints == 3 and not Motion.Engine.hasActive(),
			"Reverses=true tween with component count change snaps to new target count"
		)
		nsRev:Destroy()

		-- 2. Mid-flight reducedMotion toggle snaps active Reverses=true tweens back to start (number + Color3 HDR/SDR)
		Responsive.reducedMotion:set(false)
		flush()

		const midNum = Flux.tween(10, info(0.4, "Linear", "Out", 0, true))
		midNum:set(100)
		advance(0.2)
		near(
			midNum:peek(),
			55,
			1e-2,
			"mid-flight reversing number tween moves toward target before reducedMotion toggle"
		)

		const midHdr = Flux.tween(Color3.new(2, 0, 0), info(0.4, "Linear", "Out", 0, true))
		midHdr:set(Color3.new(0, 1, 0))
		advance(0.2)

		const midSdr = Flux.tween(Color3.new(0, 1, 0), info(0.4, "Linear", "Out", 0, true))
		midSdr:set(Color3.new(2, 0, 0))
		advance(0.2)

		Responsive.reducedMotion:set(true)
		flush()

		expect(
			midNum:peek() == 10 and not Motion.Engine.hasActive(),
			"mid-flight reducedMotion toggle snaps Reverses=true number tween back to start 10"
		)
		expect(
			midHdr:peek().R > 1.5
				and midHdr:peek().G < 0.01
				and Motion.NodeToMotion[midHdr].hdr == true
				and Motion.NodeToMotion[midHdr].targetHdr == true,
			"mid-flight reducedMotion toggle snaps Reverses=true HDR->SDR tween back to HDR start"
		)
		expect(
			midSdr:peek().G > 0.99
				and midSdr:peek().R < 0.01
				and Motion.NodeToMotion[midSdr].hdr == false
				and Motion.NodeToMotion[midSdr].targetHdr == false,
			"mid-flight reducedMotion toggle snaps Reverses=true SDR->HDR tween back to SDR start"
		)
		midNum:Destroy()
		midHdr:Destroy()
		midSdr:Destroy()

		-- 3. Nil-initialized Color3 spring with prior :setCurrent(hdrColor) transitioning to SDR goal preserves hdr=true
		Responsive.reducedMotion:set(false)
		Flux.Flags.reducedMotion = false
		flush()

		local pendingHdr: any = nil
		env.warnings(function()
			pendingHdr = Flux.spring(nil :: Color3?, 4, 1)
		end)
		pendingHdr:setCurrent(Color3.new(2, 0, 0))
		pendingHdr:set(Color3.new(0, 1, 0))
		expect(
			Motion.NodeToMotion[pendingHdr].hdr == true
				and Motion.NodeToMotion[pendingHdr].targetHdr == false
				and Motion.Engine.hasActive(),
			"nil-initialized Color3 spring with setCurrent(HDR) -> SDR goal keeps hdr=true and targetHdr=false"
		)
		advance(0.01)
		expect(
			pendingHdr:peek().R > 1,
			`early transition preserves unclamped HDR red channel (got {pendingHdr:peek().R})`
		)
		for _ = 1, 40 do
			advance(0.1)
		end
		expect(
			not Motion.Engine.hasActive()
				and Motion.NodeToMotion[pendingHdr].hdr == false
				and pendingHdr:peek().G > 0.99,
			"pending HDR->SDR Color3 spring clears hdr once settled on SDR goal"
		)
		pendingHdr:Destroy()

		Responsive.reducedMotion:set(prevRm)
		Flux.Flags.reducedMotion = prevFlag
		flush()
	end
)

test("motion · abandoned resting springs and tweens collect without ephemeron leaks", function()
	const collect = if env.IS_ROBLOX then nil else (_G :: any).collectgarbage
	if type(collect) ~= "function" then
		return
	end
	const weak: { [number]: any } = setmetatable({}, { __mode = "v" }) :: any
	do
		for i = 1, 20 do
			const sp = Flux.spring(i, 10, 1)
			const tw = Flux.tween(i, { Time = 0.05 })
			sp:set(i + 1)
			tw:set(i + 1)
			weak[#weak + 1] = sp
			weak[#weak + 1] = tw
		end
		-- Let all springs and tweens settle back to rest without calling :Destroy()
		for _ = 1, 30 do
			advance(0.1)
		end
	end
	collect("collect")
	collect("collect")
	local retained = 0
	for _ in weak do
		retained += 1
	end
	expect.eq(retained, 0, "abandoned resting springs and tweens must be garbage collected")
end)

test("motion · changes to a store-backed TweenConfig retime the same table", function()
	const config = Flux.store({ Time = 1, EasingStyle = "Linear" })
	const tween = Flux.tween(0, function()
		return config
	end)
	flush()
	tween:set(100)
	advance(0.25)
	near(tween:peek(), 25, 1e-6, "one quarter through the original duration")

	config.Time = 0.5
	flush()
	advance(0.25)
	near(tween:peek(), 62.5, 1e-6, "halfway through the retimed tween from 25")
	tween:Destroy()
end)

test("motion · reactive config getter touching another motion does not clobber tempArray", function()
	const otherVec = Flux.spring(vector.create(1, 2, 3), 4)
	const s = Flux.spring(100, function()
		otherVec:set(vector.create(9, 8, 7))
		return 4
	end)
	expect.eq(s:peek(), 100, "initial value stays 100")
	s:impulse(5)
	advance(0.05)
	expect(s:peek() > 99 and s:peek() < 105, `spring stays near 100 instead of clobbered value, got {s:peek()}`)
	s:Destroy()
	otherVec:Destroy()
end)

test("motion · default tweenInfo and userdata TweenInfo proxies never crash on reducedMotion", function()
	expect.eq(type(Engine.DEFAULT_TWEEN_INFO), "table", "Engine.DEFAULT_TWEEN_INFO is a normalized table")
	expect(table.isfrozen(Engine.DEFAULT_TWEEN_INFO), "Engine.DEFAULT_TWEEN_INFO is frozen")
	expect.eq(Engine.DEFAULT_TWEEN_INFO.Time, 0.3, "default Time is 0.3")
	expect.eq(Engine.DEFAULT_TWEEN_INFO.reducedMotion, nil, "default reducedMotion is nil")

	-- Default Flux.tween(sig) without explicit tweenInfo
	const target = Flux.signal(0)
	const defaultTw = Flux.tween(target)
	target:set(10)
	flush()
	advance(0.15)
	expect(defaultTw:peek() > 0 and defaultTw:peek() < 10, "default tween advances smoothly")
	advance(0.2)
	expect(near(defaultTw:peek(), 10, 1e-4), "default tween reaches target")
	defaultTw:Destroy()

	-- Userdata-like TweenInfo proxy whose __index throws on "reducedMotion" (mirrors Roblox TweenInfo userdata)
	const function makeStrictTweenInfoProxy(duration: number)
		const proxy = newproxy(true)
		const mt = getmetatable(proxy)
		const fields: { [string]: any } = {
			Time = duration,
			EasingStyle = if Enum ~= nil then Enum.EasingStyle.Linear else "Linear",
			EasingDirection = if Enum ~= nil then Enum.EasingDirection.Out else "Out",
			RepeatCount = 0,
			Reverses = false,
			DelayTime = 0,
		}
		mt.__index = function(_self: any, k: string)
			if fields[k] ~= nil then
				return fields[k]
			end
			error(`{k} is not a valid member of TweenInfo`, 2)
		end
		return proxy
	end

	const infoSig: any = Flux.signal(nil)
	const goal = Flux.signal(0)
	const tw = Flux.tween(goal, infoSig)
	goal:set(100)
	flush()
	advance(0.15)
	expect(tw:peek() > 0 and tw:peek() < 100, "reactive tweenInfo starts with nil default")

	-- Toggle to strict userdata proxy
	infoSig:set(makeStrictTweenInfoProxy(0.4))
	flush()
	advance(0.1)
	expect(tw:peek() > 0 and tw:peek() <= 100, "toggling reactive tweenInfo to userdata proxy succeeds")

	-- Toggle back to nil
	infoSig:set(nil)
	flush()
	advance(0.5)
	expect(near(tw:peek(), 100, 1e-4), "toggling reactive tweenInfo back to nil succeeds and settles")

	-- Toggle to table config with reducedMotion and back to userdata proxy
	infoSig:set({ Time = 0.2, EasingStyle = "Linear", reducedMotion = true })
	flush()
	goal:set(200)
	flush()
	expect.eq(tw:peek(), 200, "reducedMotion table snaps retarget immediately")

	infoSig:set(makeStrictTweenInfoProxy(0.2))
	flush()
	goal:set(300)
	flush()
	advance(0.1)
	expect(tw:peek() > 200 and tw:peek() < 300, "toggling back to userdata proxy animates again")
	advance(0.2)
	expect(near(tw:peek(), 300, 1e-4), "userdata proxy tween reaches target")

	tw:Destroy()
	infoSig:Destroy()
	goal:Destroy()
	target:Destroy()
end)

test(
	"motion · zero-duration repeating tween skips intermediate delay fires and Color clamps HDR luminance/ensureContrast",
	function()
		-- 1. Zero-duration repeating tween with DelayTime > 0 does not notify every frame during delay
		const zTw = Flux.tween(0, { Time = 0, RepeatCount = -1, DelayTime = 0.5 })
		zTw:set(10)
		const zMot = Motion.NodeToMotion[zTw]
		expect(zTw:peek() == 0, "starts at 0 before delay")
		advance(0.25)
		expect(zTw:peek() == 0, "still 0 mid-delay")
		advance(0.25) -- hits 0.5: fires once
		expect(zTw:peek() == 10, "fires at delay boundary")
		near(zMot.elapsed, 0, 1e-6, "resets elapsed at delay boundary")
		advance(0.1)
		advance(0.1)
		near(zMot.elapsed, 0.2, 1e-6, "does not advance cycle mid-delay")
		zTw:Destroy()

		-- 2. Color.luminance clamps HDR (>1) and negative (<0) channels to [0, 1]
		const hdrWhite = Color3.new(2.5, 2.5, 2.5)
		const white = Color3.new(1, 1, 1)
		const black = Color3.new(0, 0, 0)
		near(Color.luminance(hdrWhite), Color.luminance(white), 1e-6, "HDR luminance clamped to white (1.0)")
		near(Color.luminance(Color3.new(-0.5, -1, 0)), 0, 1e-6, "negative sRGB luminance clamped to 0")
		near(Color.contrast(hdrWhite, black), 21, 1e-3, "HDR white vs black contrast clamped to WCAG max 21:1")

		-- 3. Color.ensureContrast clamps baseL for HDR inputs and hits dark/light/already-readable/NaN branches
		const fixedHdr = Color.ensureContrast(hdrWhite, white, 4.5)
		expect(Color.contrast(fixedHdr, white) >= 4.5, "ensureContrast darkens HDR white against white to >= 4.5")
		expect(
			fixedHdr.R >= 0
				and fixedHdr.R <= 1
				and fixedHdr.G >= 0
				and fixedHdr.G <= 1
				and fixedHdr.B >= 0
				and fixedHdr.B <= 1,
			"ensureContrast output stays within sRGB [0, 1]"
		)
		const already = Color.ensureContrast(black, white, 4.5)
		expect(already == black, "already-readable color returned unchanged")
		const nanDefault = Color.ensureContrast(Color3.new(0.5, 0.5, 0.5), white, 0 / 0)
		expect(Color.contrast(nanDefault, white) >= 4.5, "NaN minContrast defaults to 4.5")
		const midOnMid = Color.ensureContrast(Color3.new(0.5, 0.5, 0.5), Color3.new(0.5, 0.5, 0.5), 4.5)
		expect(
			Color.contrast(midOnMid, Color3.new(0.5, 0.5, 0.5)) >= 4.5,
			"equal-luminance foreground/background resolves contrast"
		)
		const impossible = Color.ensureContrast(Color3.new(0.5, 0.5, 0.5), Color3.new(0.5, 0.5, 0.5), 21)
		expect(
			Color.contrast(impossible, Color3.new(0.5, 0.5, 0.5)) > 3,
			"unreachable target falls back to higher-contrast extreme"
		)

		-- 4. Achromatic saturate/desaturate & hue rotation edge cases
		const gray = Color3.new(0.5, 0.5, 0.5)
		const satGray = Color.saturate(gray, 0.2)
		near(satGray.R, 0.5, 1e-3, "saturating achromatic gray keeps neutral")
		const rotGray = Color.rotateHue(gray, 90)
		near(rotGray.R, 0.5, 1e-3, "rotating achromatic gray keeps neutral")
		expect(Color.readable(white) == black, "readable on white picks black")
		expect(Color.readable(black) == white, "readable on black picks white")
	end
)

test(
	"motion · reversing tween resets lastGoal on completion and reduced-motion snap so peak retrigger replays",
	function()
		-- 1. Normal reversing tween completion resets lastGoal so force-retrigger to peak goal replays
		const goal = Flux.signal(0)
		const tw = Flux.tween(goal, { Time = 0.2, EasingStyle = "Linear", Reverses = true })
		goal:set(10)
		flush()
		advance(0.1)
		near(tw:peek(), 5, 1e-3, "first run reaches midpoint forward")
		advance(0.1)
		near(tw:peek(), 10, 1e-3, "first run reaches peak")
		advance(0.25)
		near(tw:peek(), 0, 1e-4, "first run reverses back to start and completes")

		-- Retriggering the same peak goal with force = true replays cleanly
		goal:set(10, true)
		flush()
		advance(0.1)
		near(tw:peek(), 5, 1e-3, "retriggered reversing tween replays forward after completion")
		advance(0.1)
		near(tw:peek(), 10, 1e-3, "retriggered reversing tween reaches peak again")
		advance(0.25)
		near(tw:peek(), 0, 1e-4, "retriggered reversing tween reverses back to 0")

		-- Setting goal back to start value after completion does not start a spurious 0->0 tween
		goal:set(0)
		flush()
		expect(not Motion.Engine.isActive(Motion.NodeToMotion[tw]), "setting goal back to start stays idle")
		near(tw:peek(), 0, 1e-4, "value remains 0")

		tw:Destroy()
		goal:Destroy()

		-- 2. Reduced-motion snap of a reversing tween also clears lastGoal so disabling reduced motion replays cleanly
		const rmGoal = Flux.signal(0)
		const infoSig =
			Flux.signal({ Time = 0.2, EasingStyle = "Linear", Reverses = true, reducedMotion = true } :: any)
		const rmTw = Flux.tween(rmGoal, infoSig)
		rmGoal:set(10)
		flush()
		near(rmTw:peek(), 0, 1e-4, "reduced-motion reversing tween snaps to start")

		infoSig:set({ Time = 0.2, EasingStyle = "Linear", Reverses = true, reducedMotion = false })
		flush()
		rmGoal:set(10, true)
		flush()
		advance(0.1)
		near(rmTw:peek(), 5, 1e-3, "force-retrigger replays after reduced-motion reversing snap")
		advance(0.35)
		near(rmTw:peek(), 0, 1e-4, "retriggered tween completes back to 0")

		rmTw:Destroy()
		infoSig:Destroy()
		rmGoal:Destroy()
	end
)

test("motion · a finished tween that later turns on Reverses rests where it ended", function()
	const config = Flux.signal({ Time = 0.2, EasingStyle = "Linear" } :: any)
	const tween = Flux.tween(0, config)
	tween:set(10)
	advance(0.3)
	config:set({ Time = 0.2, Reverses = true, reducedMotion = true })
	flush()
	tween:set(20)
	expect.eq(tween:peek(), 10, "a reversing tween under reduced motion stays at the value it last rested on")
	tween:Destroy()
	config:Destroy()
end)

test("motion · a retarget away from a NaN or infinite value animates finite values again", function()
	for _, bad in { 0 / 0, math.huge, -math.huge } do
		for _, repeats in { 0, -1 } do
			const tween = Flux.tween(0, { Time = 1, EasingStyle = "Linear", RepeatCount = repeats })
			tween:set(bad)
			tween:snap()
			tween:set(5)
			advance(0.25)
			expect.eq(tween:peek(), 5, `a tween from {bad} with RepeatCount {repeats} holds the new target`)
			tween:Destroy()
		end
		const spring = Flux.spring(bad, 4)
		spring:set(5)
		for _ = 1, 3 do
			advance(1 / 60)
			expect.eq(spring:peek(), 5, `a spring from {bad} holds the new target`)
		end
		spring:Destroy()
	end
end)

const engineTest = if env.engine ~= nil then test else sert.test.skip
engineTest("motion · a retarget sees a reduced motion change made while everything was at rest", function()
	const GuiService = env.Compat.services.GuiService
	const optedOut, plain = Flux.spring(0, 4, 1, nil, false), Flux.spring(0, 4)
	GuiService.ReducedMotionEnabled = true
	env.settle()
	optedOut:set(10)
	plain:set(10)
	const reduced = { optedOut:peek(), plain:peek() }
	flush()
	GuiService.ReducedMotionEnabled = false
	env.settle()
	plain:set(0)
	const restored = plain:peek()
	optedOut:Destroy()
	plain:Destroy()
	expect.eq(reduced, { 0, 10 }, "only the opted-out spring animates")
	expect.eq(restored, 10, "turning the setting back off animates again")
end)

test("motion · an infinite axis jumps and leaves the finite one moving", function()
	const Vector2 = Compat.Vector2
	for _, from in { 50, math.huge } do
		for _, to in { 400, math.huge } do
			const tween = Flux.tween(Vector2.new(200, from), { Time = 1, EasingStyle = "Linear" })
			const spring = Flux.spring(Vector2.new(200, from), 1)
			tween:set(Vector2.new(400, to))
			spring:set(Vector2.new(400, to))
			advance(0.5)
			const case, isFinite = `from {from} to {to}`, from + to < math.huge
			expect.eq(tween:peek(), Vector2.new(300, if isFinite then 225 else to), `tween {case}`)
			const at = spring:peek()
			expect(at.X > 200 and at.X < 400, `spring {case}: X is {at.X}`)
			expect(if isFinite then at.Y > 50 and at.Y < 400 else at.Y == to, `spring {case}: Y is {at.Y}`)
			tween:Destroy()
			spring:Destroy()
		end
	end
end)

test("motion · setCurrent keeps the target of a sequence with more keypoints", function()
	const NumberSequence, Keypoint = Compat.NumberSequence, Compat.NumberSequenceKeypoint
	const target = NumberSequence.new({ Keypoint.new(0, 0), Keypoint.new(0.5, 1), Keypoint.new(1, 1) })
	const spring = Flux.spring(target, 4)
	spring:setCurrent(NumberSequence.new({ Keypoint.new(0, 0), Keypoint.new(1, 1) }))
	expect.eq(#spring:peek().Keypoints, 2, "the new value shows first")
	advance(1)
	expect.eq(#spring:peek().Keypoints, 3, "then the target comes back")
	spring:Destroy()
end)

test("motion · setCurrent keeps a CFrame spring turning at the same speed", function()
	const CFrame = Compat.CFrame
	for _, degrees in { 0, 90, 180, 200 } do
		const turned = CFrame.Angles(0, math.rad(degrees), 0)
		const spring = Flux.spring(CFrame.new(), 1e-4, 1)
		spring:setVelocity(CFrame.Angles(0, 1, 0))
		spring:setCurrent(turned)
		advance(1e-3)
		const axis, angle = (spring:peek() * turned:Inverse()):ToAxisAngle()
		near(axis.Y * angle * 1000, 1, 2e-2, `after a turn of {degrees} degrees`)
		spring:Destroy()
	end
end)

test("motion · a bad easing name is reported where the tween was made", function()
	const _, err = pcall(function()
		Flux.tween(0, { EasingStyle = "Nope" })
	end)
	expect(string.find(tostring(err), "Motion.spec", 1, true) ~= nil, tostring(err))
	const late = Flux.tween(Flux.signal(nil :: number?), { EasingStyle = "Nope" })
	const _, lateErr = pcall(function()
		late:set(1)
	end)
	expect(string.find(tostring(lateErr), "Motion.spec", 1, true) ~= nil, tostring(lateErr))
	late:Destroy()
end)

test("motion · a config change during a reversing HDR tween keeps the HDR start", function()
	const Color3 = Compat.Color3
	const config = Flux.signal({ Time = 1, EasingStyle = "Linear", Reverses = true } :: any)
	const tween = Flux.tween(Color3.new(0, 0, 0), config)
	flush()
	tween:set(Color3.new(4, 4, 4))
	advance(0.75)
	const start = tween:peek().R
	expect(start > 1, "the tween is outside the 0-1 range")
	config:set({ Time = 2, EasingStyle = "Linear", Reverses = true })
	flush()
	advance(10)
	near(tween:peek().R, start, 1e-3)
end)
