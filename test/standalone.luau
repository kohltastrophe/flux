--!strict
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
end, "Flux.Sync needs Roblox", "Flux.Sync(key)")
expectError(function()
	const _ = Flux.Sync.ready
end, "Flux.Sync needs Roblox", "Flux.Sync.ready")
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
slot.delay(1, function()
	slotFired += 1
end)
assert(slot.active(), "Clock.slot() active before Destroy")
slot:Destroy()
assert(not slot.active(), "Clock.slot():Destroy() cancels scheduled timer")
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
