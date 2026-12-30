--!strict
--!optimize 2
--!nolint DeprecatedApi
-- Bare-Luau compatibility smoke suite (runs directly under `luau` without sert mocks).

assert(
	game == nil
		and workspace == nil
		and Instance == nil
		and Enum == nil
		and Color3 == nil
		and Vector3 == nil
		and UDim == nil
		and UDim2 == nil
		and TweenInfo == nil
		and task == nil,
	"standalone smoke suite must run with zero Roblox globals"
)

const Flux = require("../src")
assert(type(Flux.Compat) == "table" and table.isfrozen(Flux.Compat) and Flux.Compat.isRoblox == false)
assert(Flux.Compat.typeof(123) == "number" and (Flux.Compat :: any).setWarnHook == nil)

-- Destroying a scope takes a fast path until something registers a hook or an `onDestroy`, which other suites do early on.
-- Build and tear down random graphs on it, checking every effect against a plain recomputation, then repeat with a hook.
do
	const isObserved = require("../src/Graph")._internal.isObserved
	type Reaction = { ran: number, value: number, expect: () -> number, stoppedAt: number? }

	type Outer = { nodes: { any }, models: { () -> number } }

	const function build(rng: (n: number) -> number, outer: Outer, reactions: { Reaction }): any
		const own: { Reaction }, nodes, models = {}, table.clone(outer.nodes), table.clone(outer.models)
		const scope = Flux.scope(function()
			for _ = 1, rng(12) do
				const a, b = rng(#nodes), rng(#nodes)
				const na, nb, ma, mb, kind = nodes[a], nodes[b], models[a], models[b], rng(4)
				if kind == 1 then
					table.insert(
						nodes,
						Flux.computed(function()
							return na() + 1
						end)
					)
					table.insert(models, function()
						return ma() + 1
					end)
				elseif kind == 2 then
					table.insert(
						nodes,
						Flux.computed(function()
							return if na() % 2 == 0 then nb() else na()
						end)
					)
					table.insert(models, function()
						return if ma() % 2 == 0 then mb() else ma()
					end)
				else
					const reaction: Reaction = { ran = 0, value = 0, expect = ma }
					if kind == 4 then
						reaction.expect = function()
							return ma() + mb()
						end
					end
					table.insert(own, reaction)
					table.insert(reactions, reaction)
					Flux.effect(function()
						reaction.ran += 1
						reaction.value = if kind == 3 then na() else na() + nb()
					end)
				end
			end
		end)
		return {
			Destroy = function()
				scope:Destroy()
				for i = #outer.nodes + 1, #nodes do
					assert(nodes[i]:peek() == nil, "a destroyed computed kept its value")
				end
				for _, reaction in own do
					reaction.stoppedAt = reaction.ran
				end
			end,
		}
	end

	const function trial(seed: number)
		local state = seed
		const function rng(n: number): number
			state = (state * 48271) % 2147483647
			return state % n + 1
		end
		const values, sources, reactions, scopes = { 1, 2, 3 }, {}, {}, {}
		for i, value in values do
			sources[i] = Flux.signal(value)
		end
		-- Computeds that outlive the scopes reading them.
		const sum = Flux.computed(function()
			return sources[1]() + sources[2]()
		end)
		const double = Flux.computed(function()
			return sources[3]() * 2
		end)
		const outer: Outer = { nodes = { sources[1], sources[2], sources[3], sum, double }, models = {} }
		for i in sources do
			outer.models[i] = function()
				return values[i]
			end
		end
		outer.models[4] = function()
			return values[1] + values[2]
		end
		outer.models[5] = function()
			return values[3] * 2
		end
		for step = 1, 8 do
			for _ = 1, rng(4) do
				const action = rng(4)
				if action == 1 or #scopes == 0 then
					table.insert(scopes, build(rng, outer, reactions))
				elseif action == 2 then
					(table.remove(scopes, rng(#scopes)) :: any):Destroy()
				else
					const i = rng(#sources)
					values[i] = rng(9)
					sources[i]:set(values[i])
				end
			end
			Flux.flush()
			for _, reaction in reactions do
				if reaction.stoppedAt ~= nil then
					assert(reaction.ran == reaction.stoppedAt, `seed {seed}, step {step}: a destroyed effect ran`)
				else
					assert(reaction.value == reaction.expect(), `seed {seed}, step {step}: a live effect is stale`)
				end
			end
		end
		for _, scope in scopes do
			scope:Destroy()
		end
		for i, source in sources do
			assert(not isObserved(source), `seed {seed}: signal {i} is still observed after every scope is gone`)
			source:set(0)
		end
		Flux.flush()
	end

	for seed = 1, 400 do
		trial(seed)
	end
	const hooked = Flux.signal(0)
	hooked:onObserved(function() end)
	for seed = 1, 400 do
		trial(seed)
	end
	hooked:Destroy()
end

-- Exercise the root drain before any contexts or lifecycle hooks are registered.
do
	const a, b, c = Flux.signal(1), Flux.signal(2), Flux.signal(3)
	local runs, total = 0, 0
	const function read()
		const n = a()
		total = if n > 0 then n + b() + a() + c() else n
		runs += 1
	end
	const first, last = Flux.effect(read), Flux.effect(read)
	Flux.flush()
	assert(total == 7 and runs == 2)
	b:set(4)
	Flux.flush()
	assert(total == 9 and runs == 4, "a shared source must schedule both readers once")
	first:Destroy()
	assert(rawget(b :: any, 1)[4] == rawget(last :: any, 1), "the first reader must detach before another write")
	b:set(5)
	Flux.flush()
	assert(total == 10 and runs == 5, "removing the first reader must repair the moved subscriber")
	a:set(0)
	Flux.flush()
	c:set(4)
	Flux.flush()
	assert(total == 0 and runs == 6, "shrinking a reader must detach the whole suffix")
	a:set(2)
	Flux.flush()
	assert(total == 13 and runs == 7, "reappending sources must restore each subscription once")
	last:Destroy()
	for _, source in { a, b, c } do
		const inner = rawget(source :: any, 1)
		assert(inner[4] == false and inner[6] == nil, "teardown left a dangling signal observer")
	end
	a:Destroy()
	b:Destroy()
	c:Destroy()
end

do
	const input, other = Flux.signal(0), Flux.signal(0)
	local value = 0
	const root = Flux.scope(function()
		const first = Flux.computed(function()
			return input() + 1
		end)
		const base = Flux.computed(function()
			return other()
		end)
		const offset = Flux.computed(function()
			return base() + 1
		end)
		const second = Flux.computed(function()
			return first() + offset()
		end)
		Flux.effect(function()
			value = second()
		end)
	end)
	Flux.flush()
	input:set(1)
	Flux.flush()
	assert(value == 3, "the update must cross an empty height bucket to reach its effect")
	root:Destroy()
end

do
	const input = Flux.signal(0)
	local x, y = 0, 0
	const root = Flux.scope(function()
		const first = Flux.computed(function()
			return input() + 1
		end)
		const second = Flux.computed(function()
			return input() + 2
		end)
		Flux.effect(function()
			x, y = first(), second()
		end)
	end)
	Flux.flush()
	input:set(3)
	Flux.flush()
	assert(x == 4 and y == 5, "both branches must settle before the effect")
	root:Destroy()
end

do
	const a, b = Flux.signal(0), Flux.signal(0)
	local source, runs = a, 0
	const root = Flux.scope(function()
		Flux.effect(function()
			runs += 1
			source()
		end)
	end)
	Flux.flush()
	source = b
	a:set(1)
	Flux.flush()
	a:set(2)
	Flux.flush()
	assert(runs == 2, "effect remained subscribed to its previous source")
	root:Destroy()
end

do
	const source, gate = Flux.signal(1), Flux.signal(false)
	const root = Flux.scope(function()
		const left = Flux.computed(function()
			return source() * 2
		end)
		const right = Flux.computed(function()
			return -source()
		end)
		const pick = Flux.computed(function()
			return if gate() then right() else left()
		end)
		local last = 0
		Flux.createEffect(function()
			last = pick()
		end)
		Flux.flush()
		assert(last == 2)
		gate:set(true)
		Flux.flush()
		assert(last == -1)
		-- Check both directions before another flush can follow a broken link.
		const reader, leaf = rawget(pick :: any, 1), rawget(right :: any, 1)
		assert(reader[11] == leaf and leaf[4] == reader, "branch transfer must install exactly one reciprocal edge")
		gate:set(false)
		Flux.flush()
		assert(last == 2)
	end)
	root:Destroy()
end

do
	const input = Flux.signal(0)
	local value = 0
	const root = Flux.scope(function()
		Flux.effect(function()
			if input() == 1 then
				error("expected root drain failure")
			end
		end)
		Flux.effect(function()
			value = input()
		end)
	end)
	Flux.flush()
	input:set(1)
	Flux.flush()
	input:set(2)
	Flux.flush()
	assert(value == 2, "a failed effect blocked subsequent writes")
	root:Destroy()
end

-- Weak references expose retained child records and comparator captures even
-- when the public handles are already unreachable.
do
	const seen = setmetatable({}, { __mode = "v" }) :: { [number]: any }
	const parent = Flux.scope(function()
		for i = 1, 2000 do
			const child = Flux.scope(function()
				seen[i] = Flux.getOwner()
			end)
			child:Destroy()
			const captured = {}
			seen[i + 2000] = captured
			const memo = Flux.computed(function()
				return 1
			end, function()
				return next(captured) ~= nil
			end)
			memo:Destroy()
		end
	end)
	const collect = collectgarbage :: any
	collect("collect")
	collect("collect")
	assert(next(seen) == nil, "destroyed scopes and comparator captures must be collectible")
	parent:Destroy()
end

-- A failed final callback must release the batch without another flush.
do
	const compat = require("../src/Compat")
	const seen = setmetatable({}, { __mode = "v" }) :: { [number]: any }
	local warnings = 0
	compat.setWarnHook(function(message)
		assert(string.find(message, "expected batch failure", 1, true) ~= nil)
		warnings += 1
	end)
	const function batch(size: number, fail: boolean)
		const owner = Flux.scope(function()
			for i = 1, size do
				Flux.createEffect(function()
					seen[i] = Flux.getOwner()
					if fail and i == size then
						error("expected batch failure")
					end
				end)
			end
		end)
		Flux.flush()
		assert(seen[1] and seen[size])
		owner:Destroy()
	end
	const collect = collectgarbage :: any
	for i, n in { 128, 2, 1, 128 } do
		batch(n, i > 2)
		collect("collect")
		collect("collect")
		assert(next(seen) == nil, "completed effects must be collectible after every batch")
	end
	compat.setWarnHook(nil)
	assert(warnings == 2)
end

const function expectError(fn: () -> (), pattern: string, label: string)
	const ok, err = pcall(fn)
	assert(not ok and string.find(tostring(err), pattern, 1, true) ~= nil, `{label}: got {err}`)
end
const function callWith(fn: any, ...: any): () -> ()
	const args = { ... }
	return function()
		fn(table.unpack(args))
	end
end
const function ret(v: any)
	return function()
		return v
	end
end

-- Clock defaults to manual outside Roblox and supports opting into live mode.
local Clock, trace, waited = Flux.Clock, {}, false
assert(Clock.isManual() == true and type(Clock.now()) == "number" and type(Clock.wall()) == "number")
const disconnectHb = Clock.connect("Heartbeat", function(dt)
	table.insert(trace, `hb:{dt}`)
end)
Clock.delay(0.1, function()
	table.insert(trace, "delay")
end)
Clock.defer(function()
	table.insert(trace, "defer")
end)
coroutine.resume(coroutine.create(function()
	Clock.wait(0.05)
	waited = true
end))
Clock.drain()
Clock.step(0.1, 0.05)
assert(trace[1] == "defer" and waited and table.find(trace, "delay") ~= nil and table.find(trace, "hb:0.05") ~= nil)
disconnectHb()
Clock.reset()

Clock.manual(false)
local deferRanSync = false
Clock.defer(function()
	deferRanSync = true
end)
assert(not Clock.isManual() and deferRanSync and type(Clock.now()) == "number" and type(Clock.wall()) == "number")
expectError(callWith(Clock.connect, "Heartbeat", function() end), "requires Roblox RunService", "live connect")
expectError(callWith(Clock.delay, 0.01, function() end), "requires a task scheduler", "live delay")
expectError(callWith(Clock.wait, 0.01), "requires a task scheduler", "live wait")
Clock.manual(true)

-- Core reactive graph, stores, control flow, and async.
const cleanupScope = Flux.scope(function()
	local count, seen = Flux.signal(1), 0
	const doubled = Flux.computed(function()
		return count() * 2
	end)
	Flux.effect(function()
		seen = doubled()
	end)
	Flux.flush()
	assert(seen == 2)
	count:set(3)
	count:set(4)
	Flux.flush()
	assert(seen == 8 and doubled() == 8)

	const ctx = Flux.context("fallback")
	assert(ctx:get() == "fallback" and ctx:provide("scoped", function()
		return ctx:get()
	end) == "scoped")
	assert(Flux.safe(function(): string
		return error("boom")
	end, ret("off"))() == "off")

	const st = Flux.store({ items = { "a", "b" }, nested = { n = 10 } })
	const sum = Flux.computed(function()
		return st.nested.n + #st.items
	end)
	st.nested.n = 20
	assert(sum() == 22)

	const flag, arr = Flux.signal(true), Flux.signal({ "x", "y" })
	const shown = Flux.show(flag, ret("on"), ret("off"))
	const picked = Flux.switch(flag :: any)({ [true] = ret("ok") })
	const vals = Flux.forValue(arr, function(_i, v)
		return string.upper(v)
	end)
	const idxs = Flux.forIndex(arr, function(i, v)
		return `{i}={v}`
	end)
	const keys = Flux.forKey(arr, function(v)
		return v
	end, function(i, v)
		return `{v}:{i}`
	end)
	const sel = Flux.selector(Flux.signal("x"))
	Flux.flush()
	assert(
		shown() == "on"
			and picked() == "ok"
			and vals()[2] == "Y"
			and idxs()[2] == "2=y"
			and keys()[1] == "x:1"
			and sel("x")
	)
	flag:set(false)
	Flux.flush()
	const res = Flux.async(ret("ok"))
	Flux.flush()
	assert(shown() == "off" and picked() == nil and res.data() == "ok" and res.state() == "ready" and not res.loading())
end)
cleanupScope:Destroy()

-- Pure-Luau motion, Oklab vectors, and Responsive defaults.
const motionScope = Flux.scope(function()
	const nSpring = Flux.spring(0, 4, 1)
	nSpring:set(10)
	const vTween = Flux.tween(vector.create(0, 0, 0), { Time = 0.2, EasingStyle = "Linear" })
	vTween:set(vector.create(10, 20, 30))
	Clock.step(0.1)
	assert(nSpring() > 0 and vTween().x > 0 and vTween().x < 10)
	Clock.step(2)
	assert(math.abs(nSpring() - 10) < 1e-2 and math.abs(vTween().y - 20) < 1e-4)
end)
motionScope:Destroy()

const Oklab, lab: any = Flux.Color.Oklab, vector.create(0.5, 0.1, -0.05)
const lighter = Oklab.lighten(lab, 0.2)
assert(lighter.X > 0.69 and Oklab.saturate(lab, 0.1).Y ~= lab.Y and Oklab.rotateHue(lab, 90).Z ~= lab.Z)
assert(Oklab.grayscale(lab).Y == 0 and math.abs(Oklab.mix(lab, lighter, 0.5).X - 0.6) < 1e-5)
assert(Flux.Responsive.viewport:get().X == 1920 and Flux.Responsive.scale:get() == 1)
assert(Flux.Responsive.breakpoint:get() == "desktop" and type(Flux.Responsive.platform:get()) == "string")

-- Roblox-only boundaries fail fast outside Roblox.
expectError(function()
	Flux.new("Frame")({})
end, "requires a Roblox environment", "Flux.new")
expectError(function()
	Flux.edit({} :: any)({})
end, "requires a Roblox environment", "Flux.edit")
expectError(function()
	Flux.Sync("server", 0)
end, "Flux.Sync requires a Roblox environment", "Flux.Sync(key)")
expectError(function()
	const _ = Flux.Sync.ready
end, "Flux.Sync requires a Roblox environment", "Flux.Sync.ready")
for _, name in
	string.split(
		"padding,corner,stroke,aspectRatio,list,grid,flex,scale,gradient,sizeConstraint,textSizeConstraint,shadow",
		","
	)
do
	expectError(callWith((Flux :: any)[name]), "requires a Roblox environment", `Flux.{name}`)
end
expectError(function()
	Flux.here()
end, "must be called inside a reactive", "Flux.here() outside owner")
local hereRan = 0
local hereFn: ((() -> ...any) -> ...any)? = nil
const hereScope = Flux.scope(function()
	hereFn = Flux.here()
	Flux.cleanup(function()
		hereRan += 1
	end)
end)
assert(hereFn ~= nil)
hereFn(function()
	Flux.cleanup(function()
		hereRan += 10
	end)
end)
hereScope:Destroy()
assert(hereRan == 11, "Flux.here() attaches cleanups to its captured owning scope")

-- Clock.slot():Destroy(), splitOwn, takeChildren, and merge in standalone Luau
local slotFired = 0
const slot = Flux.Clock.slot()
slot:delay(1, function()
	slotFired += 1
end)
assert(slot:active(), "Clock.slot() active before Destroy")
slot:Destroy()
assert(not slot:active(), "Clock.slot():Destroy() cancels scheduled timer")
Flux.Clock.step(2)
assert(slotFired == 0, "destroyed Clock.slot() timer never fires")

const OWN_SCHEMA = Flux.own({ gap = Flux.prop(8), label = Flux.prop() :: string? })
const splitOwnOut, splitOwnRest = Flux.splitOwn({ label = "Hi", extra = 42 } :: any, OWN_SCHEMA)
assert(
	splitOwnOut.gap == 8 and splitOwnOut.label == "Hi" and splitOwnRest.extra == 42,
	"Flux.splitOwn works standalone"
)

const childSig = Flux.signal("child")
const actionFn = function() end
const takenKids, takenRest = Flux.takeChildren({ childSig, actionFn, Name = "Card" })
assert(
	#takenKids == 1 and takenKids[1] == childSig and takenRest.Name == "Card" and takenRest[2] == actionFn,
	"Flux.takeChildren filters standalone"
)

const merged = Flux.merge({ a = 1, b = 2 }, { b = 20, c = 3 })
assert(table.isfrozen(merged) and merged.a == 1 and merged.b == 20 and merged.c == 3, "Flux.merge snapshots standalone")
const function expectColorCallerError(fn: () -> (), label: string)
	const ok, err = pcall(fn)
	assert(not ok, `expected error for {label}`)
	const text = tostring(err)
	assert(string.find(text, "Flux.Color requires Roblox Color3", 1, true) ~= nil, `{label}: {text}`)
	assert(string.find(text, "Color.luau", 1, true) == nil, `{label} blamed Color.luau instead of caller: {text}`)
end

assert((Flux.Compat :: any).Color3 == nil)
const fakeColor: any = vector.create(0.5, 0.5, 0.5)
for _, name in string.split("luminance,readable,contrast", ",") do
	expectColorCallerError(callWith((Flux.Color :: any)[name], fakeColor, fakeColor), name)
end
expectColorCallerError(callWith(Flux.Color.lighten, fakeColor, 0.1), "Color.lighten")
for _, name in string.split("fromLinear,toLinear", ",") do
	expectColorCallerError(callWith((Flux.Color.sRGB :: any)[name], fakeColor), `sRGB.{name}`)
	expectColorCallerError(callWith((Oklab :: any)[name], lab), `Oklab.{name}`)
end
expectColorCallerError(callWith(Oklab.fromRGB, fakeColor), "Oklab.fromRGB")
expectColorCallerError(callWith(Oklab.toRGB, lab), "Oklab.toRGB")
print("standalone ok")
