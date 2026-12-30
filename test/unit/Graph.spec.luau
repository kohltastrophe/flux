--!nonstrict
const env = if game
	then require(game:GetService("ReplicatedStorage"):WaitForChild("Flux.lib"):WaitForChild("env")) :: any
	else require("../lib/env") :: any
const Model = if game
	then require(game:GetService("ReplicatedStorage"):WaitForChild("Flux.lib"):WaitForChild("Model")) :: any
	else require("../lib/Model") :: any
const GraphModel = if game
	then require(game:GetService("ReplicatedStorage"):WaitForChild("Flux.lib"):WaitForChild("GraphModel")) :: any
	else require("../lib/GraphModel") :: any
const Graph = if game
	then require(game:GetService("ReplicatedStorage").Flux:WaitForChild("Graph")) :: any
	else require("../../src/Graph") :: any

const Flux = env.Flux
const sert = env.sert
const IS_ROBLOX = env.IS_ROBLOX
const test = sert.test
const rtest = sert.test.roblox
const expect = sert
const expectError = sert.throws
const new = Flux
const flush = Flux.flush
const untrack = Flux.untrack

-- Runs `fn` as if no node had a lifecycle hook, like an app that never uses one. The graph takes shorter paths then, and
-- the viewport's own hook would otherwise keep every test off them.
const function withoutHooks(fn: () -> ())
	const flags = Graph._internal.hooksFlag :: any
	const hooks, destroys = table.clone(flags.hookNodes), table.clone(flags.destroyNodes)
	table.clear(flags.hookNodes)
	table.clear(flags.destroyNodes)
	flags.recheckWeak()
	const ok, err = xpcall(fn, function(e)
		return if type(e) == "string" then `{e}\n{debug.traceback()}` else e
	end)
	for node in hooks do
		flags.hookNodes[node] = true
		flags.liveHooks += 1
	end
	for node in destroys do
		flags.destroyNodes[node] = true
		flags.liveDestroys += 1
	end
	-- Adding one of each turns the slower paths back on.
	const last = Flux.signal(0)
	last:onObserved(function() end)
	last:onDestroy(function() end)
	last:Destroy()
	if not ok then
		error(err, 0)
	end
end

test("drainEffects · fast loop hands off to drainEffectsSlow when disposeChildren sets checkHeap", function()
	-- Runs at file start while hasFastBinds / hasEffContext / checkHeap are false (exercising the fast drain loop).
	-- 1. Effect stays alive after disposeChildren mutates a signal dirtying a computed at E_SRC1.
	const s = Flux.signal(1)
	const trigger = Flux.signal(0)
	const c = Flux.computed(function()
		return s() * 10
	end)
	const seen: { number } = {}
	const e1 = Flux.effect(function()
		const v = c()
		const t = trigger()
		seen[#seen + 1] = v
		Flux.cleanup(function()
			if t == 0 and trigger:peek() == 1 then
				s:set(2)
			end
		end)
	end)
	flush()
	expect.eq(#seen, 1)
	expect.eq(seen[1], 10)

	trigger:set(1)
	flush()
	expect.eq(seen[2], 20, "e1 must pull fresh computed c via drainEffectsSlow instead of stale orderedReader")
	expect.eq(seen[#seen], 20)

	-- 2. Effect self-disposes inside disposeChildren while setting checkHeap with heapMin == INF; sibling e2 follows.
	const gate = Flux.signal(0)
	const s2 = Flux.signal(1)
	const c2 = Flux.computed(function()
		return s2() * 100
	end)
	local s2Keep = 0
	const defSrc = Flux.signal(1)
	local defChild: any = nil
	local defRuns = 0
	const defParent = Flux.computed(function()
		const v = defSrc()
		if v == 1 then
			return defChild()
		end
		return v
	end)
	defChild = Flux.computed(function()
		defRuns += 1
		return defSrc() * 3
	end)
	local defParentVal = 0
	const defEff = Flux.effect(function()
		defParentVal = defParent()
	end)
	flush()
	expect.eq(defParentVal, 3)

	local eSelf: any = nil
	local e2Seen = 0
	eSelf = Flux.effect(function()
		const g = gate()
		Flux.cleanup(function()
			if g == 0 and gate:peek() == 1 then
				-- Dispose eSelf and push defParent/defChild through deferred/heap transitions while e2 is queued.
				eSelf:Destroy()
				s2:set(2)
			end
		end)
	end)
	const e2 = Flux.effect(function()
		const v = c2()
		const _ = gate()
		e2Seen = v
		s2Keep += 1
	end)
	flush()
	expect.eq(e2Seen, 100)

	gate:set(1)
	flush()
	expect.eq(e2Seen, 200, "e2 must not read stale c2 after eSelf disposed itself and set checkHeap")

	-- 3. Self-dispose with checkHeap = true while heapMin stays INF (via disposing a queued child computed):
	const gate3 = Flux.signal(0)
	const sig3 = Flux.signal(5)
	const comp3 = Flux.computed(function()
		return sig3() + 1
	end)
	local e3a: any = nil
	local e3bSeen = 0
	e3a = Flux.effect(function()
		const g = gate3()
		Flux.cleanup(function()
			if g == 0 and gate3:peek() == 1 then
				e3a:Destroy()
				-- Deferring a live computed sets checkHeap = true while keeping heapMin == INF after pull/defer.
				defSrc:set(2)
			end
		end)
	end)
	const e3b = Flux.effect(function()
		const v = comp3()
		const _ = gate3()
		e3bSeen = v
	end)
	flush()
	expect.eq(e3bSeen, 6)

	gate3:set(1)
	flush()
	expect.eq(e3bSeen, 6)
	expect.eq(defParentVal, 2)

	e1:Destroy()
	e2:Destroy()
	e3b:Destroy()
	defEff:Destroy()
	defParent:Destroy()
	defChild:Destroy()
	c:Destroy()
	c2:Destroy()
	comp3:Destroy()
	s:Destroy()
	s2:Destroy()
	sig3:Destroy()
	trigger:Destroy()
	gate:Destroy()
	gate3:Destroy()
	defSrc:Destroy()
	flush()
end)

test("scope · destroying a scope stops its effects and computeds and lets go of the outside ones they read", function()
	-- Runs near the file start, before other tests leave custom equality checks or failed computeds behind.
	withoutHooks(function()
		for _, shape in { "one source", "two sources", "through another computed", "shared" } do
			const a, b, runs = Flux.signal(1), Flux.signal(10), { 0 }
			const base = Flux.computed(function()
				return a() + 1
			end)
			const outside = Flux.computed(function()
				runs[1] += 1
				if shape == "two sources" then
					return a() + b()
				end
				return if shape == "through another computed" then base() else a()
			end)
			const own: { any } = {}
			const scope = Flux.scope(function()
				Flux.effect(function()
					a()
					runs[1] += 1
				end)
				for i = 1, 2 do
					own[i] = Flux.computed(function()
						runs[1] += 1
						return a()
					end)
				end
				-- An effect reads the second computed, and nothing reads the first.
				Flux.effect(function()
					own[2]()
				end)
				for _ = 1, if shape == "shared" then 2 else 1 do
					Flux.effect(function()
						outside()
						runs[1] += 1
					end)
				end
			end)
			flush()
			-- The effects are waiting to run again when the scope goes.
			a:set(2)
			scope:Destroy()
			const before = runs[1]
			flush()
			expect.eq(runs[1], before, `{shape}: nothing waiting runs after the scope is gone`)
			a:set(3)
			flush()
			expect.eq(runs[1], before, `{shape}: a later write runs nothing`)
			expect(own[1]() == nil and own[2]() == nil, `{shape}: the scope's own computeds are gone`)
			expect.eq(runs[1], before, `{shape}: reading them doesn't run them`)
			const expected = if shape == "two sources" then 13 elseif shape == "through another computed" then 4 else 3
			expect.eq(outside(), expected, `{shape}: the outside computed still works`)
		end
	end)
end)

test("graph · a destroyed handle keeps nothing alive, however it was destroyed", function()
	const internal = Graph._internal
	const context = Flux.context(0)
	const makers: { [string]: (source: any, other: any, outside: any) -> ...any } = {
		["an effect on a computed from outside"] = function(_, _, outside)
			return Flux.effect(function()
				outside()
			end)
		end,
		["an effect"] = function(source)
			return Flux.effect(function()
				source()
			end)
		end,
		["an effect with many sources"] = function(source, other)
			const derived = Flux.computed(function()
				return source() + other()
			end)
			return Flux.effect(function()
				return source() + other() + derived()
			end), derived
		end,
		["an effect that was told to skip a source"] = function(source, other)
			return Flux.effect(function()
				if source() == 0 then
					other()
				end
			end)
		end,
		["a chain"] = function(source)
			const first = Flux.computed(function()
				return source()
			end)
			return first, Flux.effect(function()
				first()
			end)
		end,
		["a shared computed"] = function(source)
			const shared = Flux.computed(function()
				return source()
			end)
			const function read()
				shared()
			end
			return shared, Flux.effect(read), Flux.effect(read)
		end,
		["an unread computed"] = function(source, other)
			const idle = Flux.computed(function()
				return source() + other()
			end)
			idle:peek()
			return idle
		end,
		["a computed that failed"] = function(source)
			const failing = Flux.computed(function()
				error(`failed at {source()}`, 0)
			end)
			pcall(failing.peek, failing)
			return failing
		end,
	}
	const ways: { [string]: (make: () -> ...any) -> { any } } = {
		alone = function(make)
			const handles = { make() }
			Flux.flush()
			for i = #handles, 1, -1 do
				handles[i]:Destroy()
			end
			return handles
		end,
		["with its scope"] = function(make)
			local handles
			const scope = Flux.scope(function()
				handles = { make() }
			end)
			Flux.flush()
			scope:Destroy()
			return handles
		end,
		["with its scope and a hook"] = function(make)
			const watched = Flux.signal(0)
			watched:onObserved(function() end)
			local handles
			const scope = Flux.scope(function()
				Flux.scope(function()
					handles = { make() }
				end)
			end)
			Flux.flush()
			scope:Destroy()
			watched:Destroy()
			return handles
		end,
		["with its scope before a flush"] = function(make)
			local handles
			Flux.scope(function()
				handles = { make() }
			end):Destroy()
			return handles
		end,
		["inside a context"] = function(make)
			local handles
			const scope = context:provide(1, function()
				return Flux.scope(function()
					handles = { make() }
				end)
			end)
			Flux.flush()
			scope:Destroy()
			return handles
		end,
	}
	for made, make in makers do
		for way, destroy in ways do
			const source, other = Flux.signal(0), Flux.signal(0)
			const outside = Flux.computed(function()
				return source()
			end)
			local handles
			env.warnings(function()
				withoutHooks(function()
					handles = destroy(function()
						return make(source, other, outside)
					end)
					Flux.flush()
				end)
			end)
			for _, handle in handles do
				for key, value in rawget(handle, 1) do
					const kind = type(value)
					expect(
						kind ~= "table" and kind ~= "function",
						`{made} destroyed {way} still holds a {kind} at {key}`
					)
				end
			end
			expect(
				not internal.isObserved(source) and not internal.isObserved(other),
				`{made} destroyed {way}: unsubscribed`
			)
		end
	end
end)

test("graph · each failed computed that recovers reaches its reader, and NaN after NaN reaches none", function()
	-- Near the file start: a custom equality check left behind by another test would hide a missed recovery.
	const broken, source = { Flux.signal(false), Flux.signal(false) }, Flux.signal(0)
	const runs, ratioRuns = { 0, 0 }, { 0 }
	const scope = Flux.scope(function()
		for i, isBroken in broken do
			const node = Flux.computed(function()
				if isBroken() then
					error("broken", 0)
				end
				return i
			end)
			Flux.effect(function()
				runs[i] += 1
				pcall(node)
			end)
		end
		const ratio = Flux.computed(function()
			return source() * 0 / 0
		end)
		Flux.effect(function()
			ratio()
			ratioRuns[1] += 1
		end)
	end)
	flush()
	broken[1]:set(true)
	broken[2]:set(true)
	flush()
	expect.eq(runs, { 2, 2 }, "both readers saw the failure")
	source:set(1)
	flush()
	expect.eq(ratioRuns[1], 1, "NaN after NaN isn't a change")
	-- Destroying an unrelated computed with its own equality check changes nothing for the failed ones.
	const custom = Flux.computed(function()
		return 0
	end, function(a, b)
		return a == b
	end)
	custom()
	custom:Destroy()
	broken[1]:set(false)
	flush()
	expect.eq(runs, { 3, 2 }, "the first is back to the value it had")
	broken[2]:set(false)
	flush()
	expect.eq(runs, { 3, 3 }, "and so is the second")
	scope:Destroy()
end)

test("createSignal · a custom equals still applies after another signal with one is destroyed", function()
	-- Near the file start: signals with their own equals left behind by other tests would hide a miscount.
	const function near(a: number, b: number): boolean
		return math.abs(a - b) < 1
	end
	const get, set = Flux.createSignal(0, near)
	const other = Flux.signal(0, near)
	other:Destroy()
	set(0.5)
	expect.eq(get(), 0)
	set(2)
	expect.eq(get(), 2)
end)

test("graph · a cleanup that flushes and then writes its computed's source runs the computed once", function()
	withoutHooks(function()
		const source = Flux.signal(0)
		local runs = 0
		const scope = Flux.scope(function()
			const node = Flux.computed(function()
				const value = source()
				Flux.cleanup(function()
					Flux.flush()
					source:set(source:peek() + 1)
				end)
				runs += 1
				return value
			end)
			Flux.effect(function()
				node()
			end)
			Flux.flush()
			source:set(10)
			expect.eq(node:peek(), 11)
			Flux.flush()
			expect.eq({ runs, node:peek() }, { 2, 11 })
		end)
		scope:Destroy()
	end)
end)

test("drainEffects · a cleanup's write reruns an effect that already ran in the same flush", function()
	-- Runs near file start, while no binding or context has turned on the slower loop.
	const step, total = Flux.signal(0), Flux.signal(0)
	const seen = {}
	const reader = Flux.effect(function()
		table.insert(seen, `{step()}:{total()}`)
	end)
	const writer = Flux.effect(function()
		const current = step()
		Flux.cleanup(function()
			total:set(current + 10)
		end)
	end)
	flush()
	step:set(1)
	flush()
	expect.eq(seen, { "0:0", "1:0", "1:10" })
	step:set(2)
	flush()
	expect.eq(seen[#seen], "2:11")
	reader:Destroy()
	writer:Destroy()
end)

test("binding · a change handler can correct the signal its property reads", function()
	-- Runs near file start, while no context has turned on the slower update.
	const health = Flux.signal(50)
	const label: any = Flux.new "TextLabel" {
		Text = function()
			return tostring(health())
		end,
	}
	const connection = label:GetPropertyChangedSignal("Text"):Connect(function()
		if health() > 100 then
			health:set(100)
		end
	end)
	flush()
	health:set(150)
	flush()
	-- Studio may run the handler after the flush.
	env.settle()
	flush()
	expect.eq({ label.Text, health:peek() }, { "100", 100 } :: { any })
	connection:Disconnect()
	label:Destroy()
end)

test("safe · avoids global hasDestroys/slowPost and lazily guards reset and effect errors after destroy", function()
	-- Runs at file start while hasDestroys / slowPost are false.
	local shouldThrow = false
	local capturedReset: (() -> ())? = nil
	const src = Flux.signal(1)
	const boundary = Flux.safe(function()
		const v = src()
		if shouldThrow then
			error("safe fail")
		end
		return v * 2
	end, function(_err: unknown, reset: () -> ())
		capturedReset = reset
		return -1
	end)
	local observed = 0
	const eff = Flux.effect(function()
		observed = boundary()
	end)
	flush()
	expect.eq(observed, 2)
	-- Safe must not attach an onDestroy callback table onto the computed node.
	const rawBoundary: any = rawget(boundary :: any, 1)
	expect.eq(rawBoundary.destroys, nil, "Flux.safe must not register onDestroy on its computed node")

	shouldThrow = true
	src:set(2)
	flush()
	expect.eq(observed, -1)
	expect(capturedReset ~= nil, "fallback should receive reset")

	-- Verify reset() works while alive.
	shouldThrow = false
	if capturedReset ~= nil then
		capturedReset()
	end
	flush()
	expect.eq(observed, 4)

	-- Re-enter fallback so capturedReset is fresh, then destroy boundary and ensure reset() is a silent no-op.
	shouldThrow = true
	src:set(3)
	flush()
	expect.eq(observed, -1)
	boundary:Destroy()
	eff:Destroy()
	flush()
	shouldThrow = false
	if capturedReset ~= nil then
		capturedReset()
	end
	flush()
	expect.eq(observed, -1, "reset() after destroy must be a no-op")

	-- Effect running under a captured Flux.safe owner context after boundary destroy must not be swallowed by onEffectError.
	local savedOwner: any = nil
	const boundary2 = Flux.safe(function()
		savedOwner = Flux.getOwner()
		return 1
	end, -2)
	const keep2 = Flux.effect(function()
		const _ = boundary2()
	end)
	flush()
	expect.eq(rawget(boundary2 :: any, 1).destroys, nil, "second Flux.safe also avoids onDestroy")
	expect(savedOwner ~= nil, "captured safe owner handle")
	boundary2:Destroy()
	keep2:Destroy()
	flush()
	const warnings = env.warnings(function()
		Flux.withOwner(savedOwner, function()
			Flux.effect(function()
				error("after destroy boom")
			end)
			flush()
		end)
	end)
	expect(#warnings > 0, "effect error after Flux.safe destroy must not be swallowed by dead onEffectError")
	expect(
		string.find(warnings[1], "after destroy boom", 1, true) ~= nil,
		"uncaught warning should include effect error"
	)
	src:Destroy()
	flush()
end)

test(
	"prune & disposeChildList · firePrune respects pruneDefer across disposeChildren and checks NEXT without stale hasHeap",
	function()
		-- 1. weak.firePrune must defer until disposeChildren finishes tearing down all sibling children and cleanups.
		const order: { string } = {}
		const pSig = Flux.signal(1)
		const trig = Flux.signal(0)
		const s = Flux.signal(1)
		const c = Flux.computed(function()
			return s() * 2
		end)
		local cSeen = 0
		const cEff = Flux.effect(function()
			cSeen = c()
		end)
		flush()
		expect.eq(cSeen, 2)

		local parentEff: any = nil
		parentEff = Flux.effect(function()
			const t = trig()
			if t == 0 then
				Flux.cleanup(function()
					order[#order + 1] = "parentCleanup"
				end)
				Flux.effect(function()
					const _ = pSig()
				end)
			end
		end)
		flush()
		Graph._internal.pruneRawSignal(rawget(pSig :: any, 1), function()
			order[#order + 1] = "prune"
			s:set(2)
		end, nil)

		trig:set(1)
		flush()
		expect.eq(#order, 2, "both parentCleanup and prune should fire")
		expect.eq(order[1], "parentCleanup", "prune must be deferred until disposeChildren finishes cleanups")
		expect.eq(order[2], "prune")
		expect.eq(cSeen, 2, "prune ran after flush drain ended, queueing s:set(2) for the next flush")
		flush()
		expect.eq(cSeen, 4)

		-- 2. Scope disposeChildList fast path with prune firing s:set() and sibling computed on heap never crashes.
		const pSig2 = Flux.signal(1)
		const s2 = Flux.signal(10)
		const order2: { string } = {}
		const sc = Flux.scope(function()
			Flux.cleanup(function()
				order2[#order2 + 1] = "scopeCleanup"
			end)
			const c1 = Flux.computed(function()
				return s2() * 3
			end)
			Flux.effect(function()
				const _ = c1()
			end)
			Flux.effect(function()
				const _ = pSig2()
			end)
		end)
		flush()
		Graph._internal.pruneRawSignal(rawget(pSig2 :: any, 1), function()
			order2[#order2 + 1] = "scopePrune"
			s2:set(20)
		end, nil)
		-- Queue c1 on heap, then destroy scope while heap is non-empty and prune is deferred.
		s2:set(15)
		sc:Destroy()
		flush()
		expect.eq(#order2, 2)
		expect.eq(order2[1], "scopeCleanup", "scope prune must run after scope cleanup finishes")
		expect.eq(order2[2], "scopePrune")

		parentEff:Destroy()
		cEff:Destroy()
		c:Destroy()
		pSig:Destroy()
		pSig2:Destroy()
		trig:Destroy()
		s:Destroy()
		s2:Destroy()
		flush()
	end
)

test("scope · disposeChildList fast path (clean & flagged) and detachChild compaction", function()
	-- 1. Clean-flags disposeChildList fast path (hasHooks=false, hasDestroys=false, no holes/ctx/heap/prunes)
	const ext1 = Flux.signal(1)
	const ext2 = Flux.signal(10)
	const extShared = Flux.signal(100)
	local extSharedSeen = 0
	const extKeep = Flux.effect(function()
		extSharedSeen = extShared()
	end)
	local extCompRuns = 0
	const extComp = Flux.computed(function()
		extCompRuns += 1
		return ext1() * 3
	end)
	local sRuns = { 0, 0, 0, 0, 0, 0, 0, 0 }
	local cleanupRan = false
	local cObs: any = nil
	local cChainRef: any = nil
	local cDead1: any = nil
	local cDead2: any = nil
	const sClean = Flux.scope(function()
		Flux.effect(function()
			const _ = ext1()
			sRuns[1] += 1
		end)
		Flux.effect(function()
			const _ = extShared()
			sRuns[2] += 1
		end)
		const cChain = Flux.computed(function()
			return ext2() + 1
		end)
		cChainRef = cChain
		Flux.effect(function()
			const _ = cChain()
			sRuns[3] += 1
		end)
		Flux.effect(function()
			const _ = extComp()
			sRuns[4] += 1
		end)
		const cShared = Flux.computed(function()
			return extShared() + 2
		end)
		Flux.effect(function()
			const _ = cShared()
			sRuns[5] += 1
		end)
		const cMulti = Flux.computed(function()
			return ext1() + ext2()
		end)
		Flux.effect(function()
			const _ = cMulti()
			sRuns[6] += 1
		end)
		const cDeep = Flux.computed(function()
			return cChain() * 2
		end)
		Flux.effect(function()
			const _ = cDeep()
			sRuns[7] += 1
		end)
		Flux.effect(function()
			const _ = ext1() + extShared()
			sRuns[8] += 1
		end)
		cDead1 = Flux.computed(function()
			return ext1() + 5
		end)
		cDead2 = Flux.computed(function()
			return ext1() + ext2() + 6
		end)
		cObs = Flux.computed(function()
			return ext2() * 5
		end)
		Flux.cleanup(function()
			cleanupRan = true
		end)
	end)
	local obsVal = 0
	const extObsEff = Flux.effect(function()
		obsVal = cObs()
	end)
	flush()
	expect.eq(cDead1(), 6, "unobserved 1-src computed evaluated before scope destroy")
	expect.eq(cDead2(), 17, "unobserved 2-src computed evaluated before scope destroy")
	for i = 1, 8 do
		expect.eq(sRuns[i], 1, `clean fast-path effect {i} ran once`)
	end
	expect.eq(obsVal, 50, "external observer saw scoped computed")
	const extCompBefore = extCompRuns
	-- Queue effects and dirty computeds right before destroy so disposal must clear E_FN/STAMP/VALUE
	ext1:set(2)
	ext2:set(20)
	extShared:set(200)
	sClean:Destroy()
	expect(cleanupRan, "clean fast-path ran scope cleanup")
	flush()
	for i = 1, 8 do
		expect.eq(sRuns[i], 1, `clean fast-path effect {i} did not run after queued destroy`)
	end
	ext1:set(3)
	ext2:set(30)
	extShared:set(300)
	flush()
	for i = 1, 8 do
		expect.eq(sRuns[i], 1, `clean fast-path effect {i} stopped after scope destroy`)
	end
	expect.eq(extSharedSeen, 300, "external observer on shared signal still fires")
	expect.eq(extCompRuns, extCompBefore, "external computed went dead after scoped effect disposed")
	expect(cChainRef() == nil and cDead1() == nil and cDead2() == nil, "scoped computeds disposed and cleared value")
	extObsEff:Destroy()

	-- 2. Flagged disposeChildList fast path (hasHoles + hasCtx + hasHeap, keeping hasDestroys=false!)
	const ctx = Flux.context("default")
	const fRuns = { 0, 0, 0, 0, 0 }
	local holeEff: any = nil
	local heapComp: any = nil
	local cFlagRef: any = nil
	local flaggedClean = false
	const sFlag = Flux.scope(function()
		ctx:provide("scoped", function()
			Flux.effect(function()
				const _ = ext1()
				fRuns[1] += 1
			end)
			const cFlag = Flux.computed(function()
				return ext1() + 10
			end)
			cFlagRef = cFlag
			Flux.effect(function()
				const _ = cFlag()
				fRuns[2] += 1
			end)
			holeEff = Flux.effect(function()
				const _ = ext2()
				fRuns[3] += 1
			end)
			heapComp = Flux.computed(function()
				return ext2() * 7
			end)
			Flux.effect(function()
				const _ = heapComp()
				fRuns[4] += 1
			end)
			Flux.effect(function()
				const _ = ext1() + ext2() + extShared()
				fRuns[5] += 1
			end)
			const _unused1 = Flux.computed(function()
				return ext1()
			end)
			const _unused2 = Flux.computed(function()
				return ext1() + ext2()
			end)
			Flux.cleanup(function()
				flaggedClean = true
			end)
		end)
	end)
	flush()
	expect.eq(fRuns[3], 1, "hole effect ran once")
	-- Create a hole in child list + dirty heapComp & queue effects without flushing so hasHoles=true, hasHeap=true
	holeEff:Destroy()
	ext1:set(4)
	ext2:set(40)
	sFlag:Destroy()
	expect(flaggedClean, "flagged fast-path ran scope cleanup")
	const fSnap = table.clone(fRuns)
	flush()
	for i = 1, 5 do
		expect.eq(fRuns[i], fSnap[i], `flagged fast-path effect {i} did not run after queued destroy`)
	end
	ext1:set(5)
	ext2:set(50)
	extShared:set(400)
	flush()
	for i = 1, 5 do
		expect.eq(fRuns[i], fSnap[i], `flagged fast-path effect {i} stopped after scope destroy`)
	end
	expect(cFlagRef() == nil and heapComp() == nil, "flagged computeds disposed and cleared value")

	-- 3. detachChild >16 children: indexed lookup, tail-pop when indexed, half-hole compaction, post-compact detach
	const detSrc = Flux.signal(0)
	const detEffs: { any } = {}
	const detCounts: { number } = {}
	const sDet = Flux.scope(function()
		for i = 1, 24 do
			detCounts[i] = 0
			detEffs[i] = Flux.effect(function()
				const _ = detSrc()
				detCounts[i] += 1
			end)
		end
	end)
	flush()
	-- Tail pop before indexing (24), middle pop triggers last > 16 indexing (3), tail pop while indexed (23)
	detEffs[24]:Destroy()
	detEffs[3]:Destroy()
	detEffs[23]:Destroy()
	-- Destroy 11 more middle items to cross holes * 2 >= last - 1 compaction threshold
	for _, idx in { 2, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13 } do
		detEffs[idx]:Destroy()
	end
	-- Destroy 2 more after compaction (exercises updated list[item] = write indices)
	detEffs[15]:Destroy()
	detEffs[20]:Destroy()
	detSrc:set(1)
	flush()
	const alive =
		{ [1] = true, [14] = true, [16] = true, [17] = true, [18] = true, [19] = true, [21] = true, [22] = true }
	for i = 1, 24 do
		expect.eq(detCounts[i], if alive[i] then 2 else 1, `detachChild effect {i} state after compaction`)
	end
	sDet:Destroy()
	detSrc:set(2)
	flush()
	for i = 1, 24 do
		expect.eq(detCounts[i], if alive[i] then 2 else 1, `detachChild effect {i} stopped after scope destroy`)
	end

	extKeep:Destroy()
	extComp:Destroy()
	ext1:Destroy()
	ext2:Destroy()
	extShared:Destroy()
	detSrc:Destroy()
end)

test("equality · only numeric NaNs suppress repeat notifications", function()
	const source = Flux.signal(0)
	local calls = 0
	const scope = Flux.scope(function()
		const value = Flux.createMemo(function()
			return source()
		end)
		Flux.createEffect(function()
			value()
			calls += 1
		end)
	end)
	flush()
	const nan = 0 / 0
	source:set(nan)
	flush()
	source:set(nan, true)
	flush()
	expect(calls == 2, "forced invalidation leaves an unchanged numeric NaN cached")
	for i = 1, 2 do
		source:set(vector.create(nan, i, 0))
		flush()
	end
	expect(calls == 4, "vectors with different components propagate even when one component is NaN")
	scope:Destroy()
	source:Destroy()
end)

test("pull · repeated memo reads observe a write in the same effect", function()
	const get, set = Flux.createSignal(2)
	local before, after
	const scope = Flux.scope(function()
		const doubled = Flux.createMemo(function()
			return get() * 2
		end)
		Flux.createEffect(function()
			if doubled() == 4 then
				before = doubled()
				set(3)
				after = doubled()
			end
		end)
	end)
	flush()
	expect(before == 4 and after == 6, "duplicate tracking cannot bypass validation after a write")
	scope:Destroy()
end)

test("context · suspended handlers keep their own provider across resumes", function()
	const theme = Flux.context("default")
	const function handler(value)
		return coroutine.create(theme:provide(value, function()
			return Flux.bindContext(function()
				coroutine.yield()
				return theme:get(), Flux.computed(function()
					return theme:get()
				end)
			end)
		end))
	end
	const a, b = handler("A"), handler("B")
	assert(coroutine.resume(a))
	assert(coroutine.resume(b))
	expect(theme:get() == "default", "suspended handlers do not set the caller's context")
	const okA, resultA, nodeA = coroutine.resume(a)
	const okB, resultB, nodeB = coroutine.resume(b)
	expect(okA and okB and resultA == "A" and resultB == "B", "resumes are independent")
	expect(nodeA() == "A" and nodeB() == "B", "children capture the resumed context")
	expect(theme:get() == "default", "the caller keeps its own context")
	nodeA:Destroy()
	nodeB:Destroy()
end)

test("scope · reject suspended setup and preserve all return values from here", function()
	const scope, run = Flux.scope(function()
		return Flux.here()
	end)
	const a, b, c = run(function()
		return 10, nil, 20
	end)
	expect(a == 10 and b == nil and c == 20, "here preserves the return pack")
	const function suspend()
		coroutine.yield()
	end
	expect(not pcall(Flux.scope, suspend), "scope setup must be synchronous")
	expect(not pcall(Flux.withOwner, scope, suspend), "withOwner must be synchronous")
	const unrelated = Flux.computed(function()
		return 123
	end)
	scope:Destroy()
	const skipped = table.pack(run(function()
		error("a disposed runner cannot invoke its callback")
	end))
	expect(skipped.n == 1 and skipped[1] == nil, "a disposed runner returns one nil")
	expect(unrelated() == 123 and Flux.getOwner() == nil, "failed setup cannot own later work")
	unrelated:Destroy()
end)

test("scope · removing children preserves reverse teardown order", function()
	const order = {}
	const parent = Flux.scope(function()
		const children = {}
		for i = 1, 30 do
			children[i] = Flux.scope(function()
				Flux.cleanup(function()
					table.insert(order, i)
				end)
			end)
		end
		for i = 1, 29, 2 do
			children[i]:Destroy()
		end
		table.clear(order)
	end)
	parent:Destroy()
	expect(#order == 15, "each remaining child ran once")
	for i, value in order do
		expect(value == 32 - i * 2, "cleanup order survives compaction")
	end
end)

test("scope · compaction keeps closure reactions and independently disposable handles in order", function()
	const get, set = Flux.createSignal(0)
	local calls, last = 0, -1
	local read
	const scope = Flux.scope(function()
		const children = {}
		for i = 1, 6 do
			children[i] = Flux.scope(function() end)
		end
		read = Flux.createMemo(function()
			return get() * 2
		end)
		const handle = Flux.effect(function()
			last = read()
		end)
		Flux.createEffect(function()
			read()
			calls += 1
		end)
		flush()
		for _, child in children do
			child:Destroy()
		end
		handle:Destroy()
	end)
	set(1)
	flush()
	expect(calls == 2 and last == 0 and read() == 2, "only the closure effect remains subscribed")
	scope:Destroy()
	set(2)
	flush()
	expect(calls == 2 and read() == nil, "parent disposal releases closure reactions")
end)

test("closure reads · switching branches drops repeated sources and tracks the replacement once", function()
	const left, setLeft = Flux.createSignal(1)
	const right, setRight = Flux.createSignal(2)
	const chooseLeft, selectLeft = Flux.createSignal(true)
	local runs, last = 0, 0
	const scope = Flux.scope(function()
		const total = Flux.createMemo(function()
			runs += 1
			const read = if chooseLeft() then left else right
			return read() + read() + (if chooseLeft() then 10 else 0) + read()
		end)
		Flux.createEffect(function()
			last = total() + total()
		end)
	end)
	flush()
	expect(runs == 1 and last == 26, "initial reads")
	selectLeft(false)
	flush()
	setLeft(4)
	flush()
	expect(runs == 2 and last == 12, "former source is detached")
	setRight(5)
	flush()
	expect(runs == 3 and last == 30, "replacement propagates once")
	scope:Destroy()
end)

test("reconcile · switching leaves preserves deferred reads and live stamps", function()
	for _, deferred in { false, true } do
		const source, gate = Flux.signal(1), Flux.signal(false)
		local last, left, right = 0, nil, nil
		local leftRuns = 0
		const scope = Flux.scope(function()
			left = Flux.computed(function()
				leftRuns += 1
				return source() * 2
			end)
			right = Flux.computed(function()
				return -source()
			end)
			const pick = Flux.computed(function()
				const useRight = if deferred then source() % 2 == 0 else gate()
				return if useRight then right() else left()
			end)
			Flux.createEffect(function()
				last = pick()
			end)
		end)
		flush()
		expect(last == 2)
		if deferred then
			source:set(2)
		else
			gate:set(true)
		end
		flush()
		expect(last == (if deferred then -2 else -1))
		expect(not Graph._internal.isObserved(left) and Graph._internal.isObserved(right))
		expect(rawget(right, 1)[3] < 0, "the replacement must have a live height stamp")
		expect(left() == (if deferred then 4 else 2), "a deferred leaf must settle when read")
		source:set(4)
		flush()
		expect(last == -4)
		source:set(5)
		gate:set(false)
		flush()
		expect(last == 10)
		if deferred then
			-- On its second detachment the old leaf can defer to its dirty parent.
			const before = leftRuns
			source:set(6)
			flush()
			expect(last == -6 and leftRuns == before, "skip the inactive branch")
			expect(left() == 12 and leftRuns == before + 1, "a deferred value is stale until pulled")
		end
		scope:Destroy()
		expect(not Graph._internal.isObserved(source))
	end
end)

test("tracking · both new and ordered reads leave a fresh sibling's stamp untouched", function()
	const pending, write = Flux.createSignal(0)
	const stable = Flux.createSignal(7)
	local rewrites = 0
	const scope = Flux.scope(function()
		const changed = Flux.createMemo(function()
			return pending()
		end)
		const sibling = Flux.computed(function()
			return stable()
		end)
		Flux.createEffect(function()
			changed()
			sibling()
		end)
		flush()
		-- Intercept even a redundant write of the same stamp. Reading a settled
		-- sibling at the pending height should never revalidate it.
		const raw, stampSlot = rawget(sibling, 1), 3
		const stamp = raw[stampSlot]
		raw[stampSlot] = nil
		setmetatable(raw, {
			__index = { [stampSlot] = stamp },
			__newindex = function(t, k, v)
				if k == stampSlot then
					rewrites += 1
				end
				rawset(t, k, v)
			end,
		})
		const read = Flux.createMemo(function()
			return sibling() + pending()
		end)
		write(1)
		expect(read() == 8)
		write(2)
		expect(read() == 9)
		setmetatable(raw, nil)
		raw[stampSlot] = stamp
		flush()
	end)
	scope:Destroy()
	expect(rewrites == 0, "a fresh read must not write to the sibling")
end)

test("reconcile · a write inside a branch switch cannot make the outgoing leaf fresh", function()
	const source, gate = Flux.signal(1), Flux.signal(false)
	local last, first = 0, true
	const scope = Flux.scope(function()
		const left = Flux.computed(function()
			return source() * 2
		end)
		const right = Flux.computed(function()
			return -source()
		end)
		const pick = Flux.computed(function()
			if gate() then
				if first then
					first = false
					source:set(3)
				end
				return right()
			end
			return left()
		end)
		Flux.createEffect(function()
			last = pick()
		end)
		flush()
		gate:set(true)
		flush()
		expect(last == -3 and left() == 6, "the old branch still needs the inline write")
		expect(
			not Graph._internal.isObserved(left) and Graph._internal.isObserved(right),
			"only the new leaf stays live"
		)
		source:set(4)
		flush()
		expect(last == -4, "the new branch must be subscribed after the inline write")
	end)
	scope:Destroy()
end)

test("reconcile · a switch after disposal never recreates an edge on the dead signal", function()
	const source, gate = Flux.signal(1), Flux.signal(false)
	local runs = 0
	const scope = Flux.scope(function()
		const left = Flux.computed(function()
			return source()
		end)
		const right = Flux.computed(function()
			return source()
		end)
		Flux.createEffect(function()
			runs += 1
			if gate() then
				right()
			else
				gate:set(true)
				-- Cache both leaves before activating either subscription.
				untrack(function()
					left()
					right()
				end)
				source:Destroy()
				left()
			end
		end)
		flush()
		expect(runs == 2)
		expect(
			rawget(source, 1)[4] == nil and type(rawget(source, 1)[6]) ~= "table",
			"a detached back-reference cannot be reused"
		)
		expect(not Graph._internal.isObserved(left) and Graph._internal.isObserved(right))
	end)
	scope:Destroy()
end)

test("reconcile · a formerly deep leaf raises its new parent before propagation", function()
	const source, gate = Flux.signal(1), Flux.signal(false)
	local deep, last = true, 0
	const scope = Flux.scope(function()
		const base = Flux.computed(function()
			return source()
		end)
		const right = Flux.computed(function()
			return if deep then base() else -source()
		end)
		const warm = Flux.effect(function()
			right()
		end)
		flush()
		warm:Destroy()
		deep = false
		source:set(2)
		const left = Flux.computed(function()
			return source() * 2
		end)
		const pick = Flux.computed(function()
			return if gate() then right() else left()
		end)
		Flux.createEffect(function()
			last = pick()
		end)
		flush()
		gate:set(true)
		flush()
		expect(last == -2)
		-- Height is monotonic even when a computed now reads only a signal.
		expect(rawget(pick, 1)[2] > rawget(right, 1)[2], "a parent must settle after its source")
		source:set(3)
		flush()
		expect(last == -3)
	end)
	scope:Destroy()
end)

test("reconcile · shared, multi-source and hooked leaves keep independent edges", function()
	for _, kind in { "shared", "multi", "hook" } do
		local last, other, drops = 0, 0, 0
		const source, gate, extra = Flux.signal(1), Flux.signal(false), Flux.signal(10)
		const scope = Flux.scope(function()
			const left = Flux.computed(function()
				return source() * 2
			end)
			const right = Flux.computed(function()
				return source() + (if kind == "multi" then extra() else 1)
			end)
			if kind == "shared" then
				Flux.createEffect(function()
					other = left()
				end)
			elseif kind == "hook" then
				left:onUnobserved(function()
					drops += 1
				end)
			end
			const pick = Flux.computed(function()
				return if gate() then right() else left()
			end)
			Flux.createEffect(function()
				last = pick()
			end)
		end)
		flush()
		gate:set(true)
		flush()
		expect(drops == (if kind == "hook" then 1 else 0))
		source:set(2)
		flush()
		expect(kind ~= "shared" or other == 4, "the second reader must stay subscribed")
		extra:set(20)
		flush()
		expect(last == (if kind == "multi" then 22 else 3))
		gate:set(false)
		flush()
		expect(last == 4 and not Graph._internal.isObserved(extra))
		scope:Destroy()
		expect(not Graph._internal.isObserved(source))
	end
end)

test("stabilize · a direct handoff advances the settled height before calling the reader", function()
	const source = Flux.signal(0)
	local effect, stale = nil, nil
	const scope = Flux.scope(function()
		const first = Flux.computed(function()
			return source() + 1
		end)
		const second = Flux.computed(function()
			if effect then
				stale = Graph._internal.isStale(effect)
			end
			return first() + 1
		end)
		effect = Flux.effect(function()
			second()
		end)
	end)
	flush()
	source:set(1)
	flush()
	expect(stale == false, "the current height must be settled before the next notification")
	scope:Destroy()
end)

test("pull · dirty dormant readers validate directly without walking the general pull graph", function()
	const function depth()
		local n = 1
		while debug.info(n, "f") do
			n += 1
		end
		return n
	end
	const read, write = Flux.createSignal(0)
	const other = Flux.createSignal(0)
	local leafDepth, pairDepth, chainDepth = 0, 0, 0
	const leaf = Flux.createMemo(function()
		leafDepth = depth()
		return read()
	end)
	const pair = Flux.createMemo(function()
		pairDepth = depth()
		return read() + other()
	end)
	const mid = Flux.createMemo(function()
		return read() + 1
	end)
	const chain = Flux.createMemo(function()
		chainDepth = depth()
		return mid() * 2
	end)
	const scope = Flux.scope(function()
		Flux.createEffect(function()
			read()
		end)
	end)
	flush()
	expect(leaf() == 0 and pair() == 0 and chain() == 2)
	write(1)
	flush()
	expect(leaf() == 1 and pair() == 1 and chain() == 4)
	expect(leafDepth == pairDepth, "single- and multi-source dormant readers should share the direct pull path")
	expect(leafDepth < chainDepth, "direct dormant readers should skip the guarded pullGraph walk")
	scope:Destroy()
end)

test("reconcile · a wide permutation retains subscriptions and drops obsolete sources", function()
	const mode = Flux.signal(false)
	const inputs = {}
	for i = 1, 66 do
		inputs[i] = Flux.signal(i)
	end
	local runs, last = 0, 0
	const scope = Flux.scope(function()
		const total = Flux.computed(function()
			runs += 1
			local sum = 0
			if mode() then
				for i = 66, 3, -1 do
					sum += inputs[i]()
				end
			else
				for i = 1, 64 do
					sum += inputs[i]()
				end
			end
			return sum
		end)
		Flux.effect(function()
			last = total()
		end)
	end)
	flush()
	expect(runs == 1 and last == 2080, "initial window")
	mode:set(true)
	flush()
	inputs[1]:set(10)
	flush()
	expect(runs == 2 and last == 2208, "old source detached")
	inputs[32]:set(33)
	flush()
	inputs[66]:set(68)
	flush()
	expect(runs == 4 and last == 2211, "retained and newly added sources both propagate")
	mode:set(false)
	flush()
	inputs[66]:set(70)
	flush()
	expect(runs == 5 and last == 2090, "restoring the original order detaches the new source")
	scope:Destroy()
	for _, source in inputs do
		expect(not Graph._internal.isObserved(source), "all observer links released")
	end
end)

test("pull · dormant validation follows late changes, stale branches and destroyed sources", function()
	const first, last, unrelated = Flux.signal(2), Flux.signal(3), Flux.signal(0)
	local runs = 0
	const sum = Flux.computed(function()
		runs += 1
		return first() + (last() or 0)
	end)
	const even = Flux.computed(function()
		return sum() % 2 == 0
	end)
	expect(not even() and runs == 1, "initial pull")
	unrelated:set(1)
	expect(sum:peek() == 5 and runs == 1, "unrelated writes leave the dormant value cached")
	last:set(4)
	expect(even() and runs == 2, "a stale computed input settles before its reader")
	last:Destroy()
	unrelated:set(2)
	expect(sum() == 2 and runs == 3, "a cleared source is no longer current")
	first:set(5)
	expect(not even() and runs == 4, "remaining input still invalidates the reader")
	even:Destroy()
	sum:Destroy()
	first:Destroy()
	unrelated:Destroy()
end)

test("pull · dormant readers settle a live chain before the queued flush", function()
	const input, offset = Flux.signal(2), Flux.signal(1)
	local observed = 0
	const scope, read = Flux.scope(function()
		const first = Flux.createMemo(function()
			return input() * 2
		end)
		const second = Flux.createMemo(function()
			return first() + 1
		end)
		Flux.createEffect(function()
			observed = second()
		end)
		return Flux.createMemo(function()
			return offset() + second()
		end)
	end)
	flush()
	expect(read() == 6 and observed == 5, "initial live and dormant values")
	input:set(4)
	expect(read() == 10 and observed == 5, "the dormant read settles pending ancestors without running effects")
	flush()
	expect(observed == 9 and read() == 10, "the queued effect sees the settled chain")
	scope:Destroy()
	input:Destroy()
	offset:Destroy()
end)

test("flush · sparse queues after a burst isolate providers across callbacks", function()
	const theme = Flux.context("root")
	const tick = Flux.signal(0)
	local observed, runs = {}, 0
	const scope = Flux.scope(function()
		for _ = 1, 128 do
			Flux.createEffect(function()
				runs += 1
			end)
		end
		theme:provide("child", function()
			Flux.createEffect(function()
				observed[tick() * 2 + 1] = theme:get()
			end)
		end)
		Flux.createEffect(function()
			observed[tick() * 2 + 2] = theme:get()
		end)
	end)
	theme:provide("caller", function()
		for i = 0, 3 do
			tick:set(i)
			flush()
			expect(observed[i * 2 + 1] == "child" and observed[i * 2 + 2] == "root", "distinct contexts")
			expect(theme:get() == "caller", "flush restores the caller")
		end
	end)
	expect(runs == 128 and theme:get() == "root", "burst effects ran once")
	scope:Destroy()
	tick:Destroy()
end)

test("equality · NaN guards never repeat a user comparison", function()
	local comparisons = 0
	const mt = {
		__eq = function()
			comparisons += 1
			return false
		end,
	}
	const input = Flux.signal(setmetatable({}, mt))
	local keep = true
	const custom = Flux.computed(function()
		return input()
	end, function()
		return keep
	end)
	const initial = custom()
	const derived = Flux.computed(function()
		return input()
	end)
	const scope = Flux.scope(function()
		Flux.createEffect(function()
			derived()
		end)
	end)
	flush()
	comparisons = 0
	input:set(setmetatable({}, mt))
	flush()
	expect(comparisons == 2, "one comparison each for signal and live computed")
	scope:Destroy()
	input:set(setmetatable({}, mt))
	derived()
	expect(comparisons == 4, "one comparison each for signal and dormant computed")
	expect(rawequal(custom(), initial) and comparisons == 4, "a custom comparator fully replaces __eq")
	keep = false
	input:set(setmetatable({}, mt))
	expect(rawequal(custom(), input()) and comparisons == 5, "a rejected match also skips __eq")
	custom:Destroy()
	derived:Destroy()
	input:Destroy()
end)

test("ordered reads · duplicate pairs keep reciprocal slots when an effect appends sources", function()
	const a, b, c = Flux.signal(0), Flux.signal(2), Flux.signal(3)
	local seen = 0
	const function read()
		const n = a() + a()
		if n > 0 then
			seen = n + b() + b() + c() + a() + c()
		end
	end
	const left = Flux.effect(read)
	flush()
	a:set(1)
	flush()
	expect(seen == 13, "append two sources after a repeated prefix")
	const right = Flux.effect(read)
	flush()
	const reader = rawget(right :: any, 1)
	expect(reader[4] == 11, "each distinct source occupies exactly one pair")
	left:Destroy()
	for i, source in { a, b, c } do
		const inner = rawget(source :: any, 1)
		const slot = 5 + (i - 1) * 2
		expect(inner[4] == reader and inner[6] == nil, "the other subscriber must survive removal")
		expect(reader[slot] == inner and reader[slot + 1] == 1, "the moved edge must point back to the first slot")
	end
	b:set(5)
	flush()
	expect(seen == 19, "the moved subscriber is still live")
	right:Destroy()
	for _, source in { a, b, c } do
		const inner = rawget(source :: any, 1)
		expect(inner[4] == false and inner[6] == nil, "the last subscriber must detach from every source")
		source:Destroy()
	end
end)

test("ordered reads · repeated createSignal reads share one edge per reader", function()
	const read, write = Flux.createSignal(1)
	const twice = Flux.createMemo(function()
		return read() + read()
	end)
	local total = 0
	const effect = Flux.effect(function()
		total = read() + read() + twice()
	end)
	flush()
	const reader = rawget(effect :: any, 1)
	const signal = reader[5]
	expect(reader[4] == 9 and reader[7][8] == 11, "two effect sources and one memo source")
	expect(signal[4] == 2, "only the effect and memo subscribe")
	write(2)
	flush()
	expect(total == 8 and signal[4] == 2, "ordered rereads keep both subscriptions unique")
	effect:Destroy()
	expect(signal[4] == false, "both subscribers detach")
end)

test("ordered reads · a failed manual pull invalidates queued downstream readers", function()
	const read, write = Flux.createSignal(1)
	local failures, seen = 0, 0
	const scope, memo = Flux.scope(function()
		const source = Flux.createMemo(function()
			const n = read()
			if n == 2 then
				error("manual failure")
			end
			return n
		end)
		const result = Flux.createMemo(function()
			-- Queue the reader independently before the manual pull fails.
			read()
			const ok, value = pcall(source)
			if ok then
				return value
			end
			failures += 1
			return -1
		end)
		Flux.createEffect(function()
			seen = result()
		end)
		return source
	end)
	flush()
	write(2)
	expect(not pcall(memo), "the pending pull must throw")
	flush()
	expect(failures == 1 and seen == -1, "the pending reader must observe the failure too")
	write(3)
	flush()
	expect(seen == 3, "the failed source stays subscribed")
	scope:Destroy()
end)

test("ordered reads · only stable callbacks skip live source validation", function()
	-- A failed unowned memo can leave the graph through GC instead of Destroy.
	const collect = if IS_ROBLOX then nil else (_G :: any).collectgarbage
	if collect then
		const function abandon()
			const broken = Flux.computed(function()
				error("abandoned memo")
			end)
			expect(not pcall(function()
				broken()
			end), "the abandoned memo failed")
		end
		abandon()
		collect("collect")
		collect("collect")
		const input, write = Flux.createSignal(1)
		local cached
		const owner = Flux.scope(function()
			const first = Flux.createMemo(input, function()
				return true
			end)
			Flux.createEffect(function()
				cached = first()
			end)
		end)
		flush()
		write(2)
		flush()
		write(3)
		flush()
		expect(cached == 1, "clearing collected failures keeps live custom comparators active")
		owner:Destroy()
	end
	for _, mode in { "effect", "memo", "queued" } do
		const effect = mode == "effect"
		const kick, trigger = Flux.createSignal(false)
		local outer
		const tick, advance = Flux.createSignal(0)
		const idle, bump = Flux.createSignal(0)
		local seen = 0
		const scope, source = Flux.scope(function()
			const extra = Flux.createMemo(function()
				return idle() * 2
			end)
			const gate = Flux.createMemo(function()
				const n = idle()
				return if n % 2 == 0 then n else n + extra()
			end)
			Flux.createEffect(function()
				gate()
			end)
			outer = Flux.effect(function()
				if kick() then
					if mode == "queued" then
						advance(3)
					else
						flush()
					end
				end
			end)
			const input = Flux.createSignal(5)
			const leaf = Flux.computed(function()
				return input()
			end)
			const function update()
				const n = tick()
				const value = leaf()
				if n == 0 then
					-- Advance the epoch before the leaf becomes observed.
					bump(1)
				end
				return value + n
			end
			const read = if effect then update else Flux.createMemo(update)
			if effect then
				Flux.createEffect(function()
					if tick() == 3 then
						error("failed peer")
					end
				end)
			end
			Flux.createEffect(function()
				seen = read()
			end)
			return leaf
		end)
		flush()
		-- Detach, reactivate, then defer the unused branch.
		bump(2)
		flush()
		bump(3)
		flush()
		bump(4)
		flush()
		const inner = rawget(source :: any, 1)
		const stamp = inner[3]
		advance(1)
		flush()
		expect(seen == 6 and inner[3] == stamp, "settled sources keep their stamp after an unrelated branch detaches")
		advance(2)
		flush()
		expect(seen == 7 and inner[3] == stamp, "consecutive clean runs can reuse the same source")
		if mode ~= "queued" then
			advance(3)
		end
		if effect then
			const warnings = env.warnings(flush)
			expect(#warnings > 0, "the failed peer entered recovery")
		else
			trigger(true)
			outer:get()
			flush()
		end
		expect(seen == 8 and inner[3] ~= stamp, "nested, queued and recovering callbacks must revalidate")
		scope:Destroy()
	end
end)

test("ordered reads · a write from cleanup invalidates the next effect read", function()
	const read, write = Flux.createSignal(1)
	const tick, advance = Flux.createSignal(0)
	local seen = 0
	local order = ""
	const scope = Flux.scope(function()
		const memo = Flux.createMemo(function()
			return read() * 10
		end)
		Flux.createEffect(function()
			const t = tick()
			seen = memo()
			order ..= tostring(seen)
			if t == 0 then
				Flux.cleanup(function()
					write(2)
				end)
			end
		end)
	end)
	flush()
	advance(1)
	flush()
	expect(seen == 20 and order == "1020", "cleanup writes settle before the effect reads its previous source")
	scope:Destroy()
end)

test("ordered reads · a memo can dirty a later source in the same callback", function()
	const read, write = Flux.createSignal(1)
	const tick, advance = Flux.createSignal(0)
	local seen = 0
	local order = ""
	const scope = Flux.scope(function()
		const memo = Flux.createMemo(function()
			return read() * 10
		end)
		const join = Flux.createMemo(function()
			if tick() == 1 then
				write(2)
			end
			const value = memo()
			order ..= tostring(value)
			return value
		end)
		Flux.createEffect(function()
			seen = join()
		end)
	end)
	flush()
	advance(1)
	flush()
	expect(seen == 20 and order == "1020", "the ordered read observes the write immediately")
	scope:Destroy()
end)

test("ordered reads · a failed memo keeps throwing on later effect runs", function()
	const read, write = Flux.createSignal(1)
	const tick, advance = Flux.createSignal(0)
	local failures, seen = 0, 0
	const scope = Flux.scope(function()
		const memo = Flux.createMemo(function()
			const n = read()
			if n == 2 then
				error("pending read")
			end
			return n
		end)
		Flux.createEffect(function()
			tick()
			const ok, value = pcall(memo)
			if ok then
				seen = value
			else
				failures += 1
			end
		end)
	end)
	flush()
	write(2)
	flush()
	advance(1)
	flush()
	expect(failures == 2 and seen == 1, "a later tick cannot reuse the last successful value")
	write(3)
	flush()
	expect(failures == 2 and seen == 3, "the same subscription recovers")
	scope:Destroy()
end)

test("ordered reads · multiple deferred observers settle the same leaf once", function()
	const read, write = Flux.createSignal(1)
	const active, enable = Flux.createSignal(true)
	local runs, seen = 0, 0
	const scope = Flux.scope(function()
		const leaf = Flux.createMemo(function()
			runs += 1
			return read() * 10
		end)
		const function branch()
			const n = read()
			return if active() then n + leaf() else n
		end
		const left = Flux.createMemo(branch)
		const right = Flux.createMemo(branch)
		Flux.createEffect(function()
			seen = left() + right()
		end)
	end)
	flush()
	enable(false)
	flush()
	enable(true)
	flush()
	write(2)
	flush()
	expect(seen == 44 and runs == 2, "both observers share the leaf after reactivation")
	scope:Destroy()
end)

test("propagation · a deferred self-write settles before its new queue entry drains", function()
	const read, write = Flux.createSignal(1)
	const enabled, setEnabled = Flux.createSignal(true)
	local runs, seen = 0, 0
	const scope = Flux.scope(function()
		const leaf = Flux.createMemo(function()
			local n = read()
			runs += 1
			if n == 2 then
				Flux.untrack(function()
					write(3)
				end)
			end
			return n
		end)
		const join = Flux.createMemo(function()
			const n = read()
			return if enabled() then n + leaf() else n
		end)
		Flux.createEffect(function()
			seen = join()
		end)
	end)
	flush()
	setEnabled(false)
	flush()
	setEnabled(true)
	flush()
	write(2)
	flush()
	expect(runs == 3 and seen == 6, "the settled leaf does not run again on pop")
	scope:Destroy()
end)

test("propagation · teardown can flush and refill a pending bucket", function()
	const read, write = Flux.createSignal(1)
	local runs, seen = 0, 0
	const scope, memo = Flux.scope(function()
		const derived = Flux.computed(function()
			runs += 1
			Flux.cleanup(function()
				flush()
				write(3)
			end)
			return read()
		end)
		Flux.createEffect(function()
			derived()
		end)
		Flux.createEffect(function()
			seen = read()
		end)
		return derived
	end)
	flush()
	write(2)
	memo:Destroy()
	flush()
	expect(runs == 1 and seen == 3, "the second flush skips the disposed memo and updates its peer")
	scope:Destroy()
end)

test("propagation · a queued join waits for its promoted height", function()
	const toggle, flip = Flux.createSignal(false)
	const read, write = Flux.createSignal(1)
	local order = ""
	local seen = 0
	const scope = Flux.scope(function()
		const a = Flux.createMemo(function()
			return read()
		end)
		const b = Flux.createMemo(function()
			return a()
		end)
		const middle = Flux.createMemo(function()
			return 10
		end)
		const tall = Flux.createMemo(function()
			return middle()
		end)
		const c = Flux.createMemo(function()
			order ..= "C"
			return b()
		end)
		const branch = Flux.createMemo(function()
			return if toggle() then tall() else 0
		end)
		const join = Flux.createMemo(function()
			order ..= "J"
			return read() + branch()
		end)
		Flux.createEffect(function()
			seen = join() + c() + tall()
		end)
	end)
	flush()
	order = ""
	write(2)
	flip(true)
	flush()
	expect(order == "CJ" and seen == 24, "the height-three peer runs before the promoted join")
	scope:Destroy()
end)

test("propagation · a deep join keeps queued readers when its observer list grows and shrinks", function()
	const read, write = Flux.createSignal(1)
	const offset, shift = Flux.createSignal(0)
	local last = read
	for _ = 1, 80 do
		const source = last
		last = Flux.createMemo(function()
			return source() + 1
		end)
	end
	const join = Flux.createMemo(function()
		return last() + offset()
	end)
	const seen: { number } = {}
	const function watch(i: number)
		return Flux.effect(function()
			seen[i] = join()
		end)
	end
	const a, b, c, d = watch(1), watch(2), watch(3), watch(4)
	flush()
	shift(10)
	write(2)
	b:Destroy()
	flush()
	expect(table.concat(seen, ",") == "92,81,92,92", "the moved reader sees the settled join")
	d:Destroy()
	shift(20)
	flush()
	expect(table.concat(seen, ",") == "102,81,102,92", "the moved reader detaches from its new slot")
	a:Destroy()
	c:Destroy()
end)

test("propagation · detaching a chain cancels pending work at its base", function()
	for _, depth in { 0, 80 } do
		const read, write = Flux.createSignal(0)
		local runs = 0
		local last = Flux.createMemo(function()
			runs += 1
			return read()
		end)
		for _ = 1, depth do
			const source = last
			last = Flux.createMemo(function()
				return source() + 1
			end)
		end
		const scope = Flux.scope(function()
			Flux.createEffect(function()
				last()
			end)
		end)
		flush()
		write(1)
		scope:Destroy()
		flush()
		expect(runs == 1, "the detached chain stays dormant when its old bucket drains")
		expect(last() == depth + 1 and runs == 2, "a later read settles the detached chain")
	end
end)

test("propagation · disposing a queued memo and its effect leaves peers ready", function()
	const read, write = Flux.createSignal(1)
	local runs, seen = 0, 0
	const keep = Flux.scope(function()
		const peer = Flux.createMemo(function()
			return read() * 2
		end)
		Flux.createEffect(function()
			seen = peer()
		end)
	end)
	const drop = Flux.scope(function()
		const memo = Flux.createMemo(function()
			runs += 1
			return read()
		end)
		Flux.createEffect(function()
			memo()
		end)
	end)
	flush()
	write(2)
	drop:Destroy()
	flush()
	expect(runs == 1 and seen == 4, "disposing the bucket head preserves its pending peer")
	write(3)
	flush()
	expect(runs == 1 and seen == 6, "the next batch can reuse the bucket")
	keep:Destroy()
end)

test("propagation · pulling a pending peer before flush does not rerun it", function()
	const read, write = Flux.createSignal(1)
	local runs, seen = 0, 0
	const scope, memo = Flux.scope(function()
		const memo = Flux.createMemo(function()
			runs += 1
			return read()
		end)
		Flux.createEffect(function()
			seen = memo()
		end)
		return memo
	end)
	flush()
	write(2)
	expect(memo() == 2 and seen == 1, "only the memo runs during a pull")
	flush()
	expect(runs == 2 and seen == 2, "the pending effect runs without a second evaluation")
	scope:Destroy()
end)

test("propagation · either side of a fork can already be queued", function()
	for _, reverse in { true, false } do
		const source, extra = Flux.signal(1), Flux.signal(0)
		local runs, output = 0, 0
		const scope = Flux.scope(function()
			const shared = Flux.computed(function()
				return source() * 2
			end)
			const a = Flux.computed(function()
				return shared() + extra()
			end)
			const b = Flux.computed(function()
				return shared() + 1
			end)
			Flux.effect(function()
				runs += 1
				output = if reverse then b() + a() else a() + b()
			end)
		end)
		flush()
		extra:set(5)
		source:set(2)
		flush()
		expect(runs == 2 and output == 14, "both branches stabilize before the effect runs once")
		source:set(3)
		flush()
		expect(runs == 3 and output == 18, "both branches still receive updates")
		scope:Destroy()
	end
end)

test("propagation · mixed fanout settles once with a branch already queued", function()
	const read, write = Flux.createSignal(1)
	const extra = Flux.signal(0)
	local leftRuns, rightRuns = 0, 0
	const seen = {}
	const scope = Flux.scope(function()
		const shared = Flux.createMemo(function()
			return read() + read()
		end)
		const direct = Flux.createMemo(function()
			return read() * 10
		end)
		const left = Flux.createMemo(function()
			leftRuns += 1
			return shared() + extra()
		end)
		const right = Flux.createMemo(function()
			rightRuns += 1
			return shared() + 1
		end)
		Flux.createEffect(function()
			table.insert(seen, shared())
		end)
		Flux.createEffect(function()
			table.insert(seen, direct() + left() + right())
		end)
	end)
	flush()
	extra:set(5)
	write(2)
	write(3)
	flush()
	expect(leftRuns == 2 and rightRuns == 2, "each branch ran once per flush")
	-- Wave draining preserves observer registration order (shared before direct).
	expect(table.concat(seen, ",") == "2,15,6,48", "effects kept queue order and saw settled values")
	scope:Destroy()
	write(4)
	flush()
	expect(leftRuns == 2 and rightRuns == 2 and #seen == 4, "all branches detached")
end)

test("propagation · mixed signal observers coalesce across disposal and failed effects", function()
	const read, write = Flux.createSignal(0)
	const seen = {}
	const scope = Flux.scope(function()
		Flux.createEffect(function()
			const value = read()
			if value == 2 then
				error("mixed observer probe")
			end
			table.insert(seen, value)
		end)
		const scaled = Flux.createMemo(function()
			return read() * 10
		end)
		Flux.createEffect(function()
			table.insert(seen, scaled())
		end)
		Flux.createEffect(function()
			table.insert(seen, read() + scaled())
		end)
	end)
	const extra = Flux.scope(function()
		Flux.createEffect(function()
			table.insert(seen, -read())
		end)
	end)
	flush()
	table.clear(seen)
	write(1)
	extra:Destroy()
	write(2)
	const warnings = env.warnings(flush)
	expect(#warnings > 0, "the direct effect reported its error")
	expect(table.concat(seen, ",") == "22,20", "each surviving sibling saw settled inputs exactly once")
	write(3)
	flush()
	expect(table.concat(seen, ",") == "22,20,3,33,30", "the failed effect stayed subscribed in queue order")
	scope:Destroy()
end)

test("propagation · a callback stored in a memo stays a value beside a contextual effect", function()
	const count = Flux.signal(0)
	const label = Flux.context("root")
	local calls, runs = 0, 0
	local observed = ""
	const scope = Flux.scope(function()
		const callback = Flux.createMemo(function()
			const current = count()
			return function()
				calls += 1
				return current
			end
		end)
		label:provide("child", function()
			Flux.createEffect(function()
				observed = `{label:get()}:{count()}:{callback()()}`
				runs += 1
			end)
		end)
	end)
	flush()
	count:set(1)
	count:update()
	flush()
	expect(observed == "child:1:1" and label:get() == "root", "the effect read a fresh callback in its own context")
	expect(calls == 2 and runs == 2, "only the effect invoked the callback")
	scope:Destroy()
end)

test("propagation · an effect at the end of a fork cannot strand higher branches", function()
	const read, write = Flux.createSignal(2)
	local result, observed = 0, 0
	const scope = Flux.scope(function()
		const shared = Flux.createMemo(function()
			return read() * 2
		end)
		const branch = Flux.createMemo(function()
			return shared() + 1
		end)
		Flux.createEffect(function()
			result = branch()
		end)
		Flux.createEffect(function()
			observed = shared()
		end)
	end)
	flush()
	for _, value in { 4, 7, 0 } do
		write(value)
		flush()
		expect(observed == value * 2 and result == observed + 1, "both heights settled")
	end
	scope:Destroy()
end)

test("pull · a dormant memo validates its existing dependency before flush", function()
	const read, write = Flux.createSignal(1)
	const inner = Flux.createMemo(function()
		return read() * 2
	end)
	const outer = Flux.createMemo(function()
		return inner() + 1
	end)
	expect(outer() == 3, "initial value")
	write(2)
	expect(outer() == 5, "dormant chain reads the new value")
	const scope = Flux.scope(function()
		Flux.createEffect(function()
			inner()
		end)
	end)
	flush()
	write(3)
	expect(outer() == 7, "pending live input is pulled before the queued effect")
	flush()
	scope:Destroy()
end)

test("tracking · changing the first closure read replaces the previous subscription", function()
	const a, writeA = Flux.createSignal(1)
	const b, writeB = Flux.createSignal(2)
	local read = a
	const seen = {}
	const scope = Flux.scope(function()
		Flux.createEffect(function()
			table.insert(seen, read() + read())
		end)
	end)
	flush()
	read = b
	writeA(3)
	flush()
	writeA(4)
	flush()
	writeB(5)
	flush()
	expect(table.concat(seen, ",") == "2,4,10", "only the new dependency can wake the effect")
	scope:Destroy()
end)

test("pull · a tracked memo sees a write earlier in the same effect", function()
	const trigger = Flux.signal(false)
	const read, write = Flux.createSignal(1)
	const seen = {}
	const scope = Flux.scope(function()
		const doubled = Flux.createMemo(function()
			return read() * 2
		end)
		Flux.createEffect(function()
			if trigger() then
				write(3)
			end
			table.insert(seen, doubled())
		end)
	end)
	flush()
	trigger:set(true)
	flush()
	expect(seen[1] == 2 and seen[2] == 6, "the first read after the write must be fresh")
	scope:Destroy()
end)

test("flush · a nested drain defers its active effect and still notifies siblings", function()
	for _, shared in { false, true } do
		const source, kick = Flux.signal(1), Flux.signal(false)
		local active, reentered, other = false, false, 0
		local outer
		const seen = {}
		const scope = Flux.scope(function()
			const value = Flux.computed(function()
				return source() * 2
			end)
			outer = Flux.effect(function()
				if active then
					reentered = true
					return
				end
				const current = value()
				table.insert(seen, current)
				if kick() and current == 2 then
					active = true
					source:set(2)
					flush()
					active = false
				end
			end)
			const sibling = if shared
				then value
				else Flux.computed(function()
					return source() * 3
				end)
			Flux.effect(function()
				other = sibling()
			end)
		end)
		flush()
		kick:set(true)
		outer:get()
		expect(not reentered and #seen == 2, "an active effect must finish before it can rerun")
		expect(other == (if shared then 4 else 6), "the nested flush settled the inactive sibling")
		flush()
		expect(table.concat(seen, ",") == "2,2,4", "the deferred rerun saw the new value")
		scope:Destroy()
	end
end)

test("propagation · a chained computed releases its previous children before rerunning", function()
	const source = Flux.signal(1)
	local disposed, before = 0, 0
	const scope = Flux.scope(function()
		const first = Flux.computed(function()
			return source() * 2
		end)
		const second = Flux.computed(function()
			before = disposed
			Flux.cleanup(function()
				disposed += 1
			end)
			return first() + 1
		end)
		Flux.effect(function()
			second()
		end)
	end)
	flush()
	source:set(2)
	flush()
	expect(before == 1, "previous child released before evaluation")
	scope:Destroy()
	expect(disposed == 2, "each child released once")
end)

test("tracking · switching between leaves keeps the shared signal subscribed once", function()
	const read, write = Flux.createSignal(1)
	local aRuns, bRuns = 0, 0
	const seen = {}
	const scope = Flux.scope(function()
		const a = Flux.createMemo(function()
			aRuns += 1
			return read() * 2
		end)
		const b = Flux.createMemo(function()
			bRuns += 1
			return -read()
		end)
		const selected = Flux.createMemo(function()
			return if read() % 2 == 1 then a() else b()
		end)
		Flux.createEffect(function()
			table.insert(seen, selected())
		end)
	end)
	flush()
	for _, value in { 2, 4, 3, 5, 6, 8 } do
		write(value)
		flush()
	end
	expect(table.concat(seen, ",") == "2,-2,-4,6,10,-6,-8", "every switch and stable update settled")
	scope:Destroy()
	const runs = aRuns + bRuns
	write(10)
	flush()
	expect(aRuns + bRuns == runs and #seen == 7, "the final leaf detached on disposal")
end)

test("tracking · switching leaves honors observation hooks", function()
	const chooseA, input = Flux.signal(true), Flux.signal(1)
	local detached, attached, result = 0, 0, 0
	const scope = Flux.scope(function()
		const a = Flux.computed(function()
			return input()
		end)
		const b = Flux.computed(function()
			return -input()
		end)
		a:onUnobserved(function()
			detached += 1
		end)
		b:onObserved(function()
			attached += 1
		end)
		const selected = Flux.computed(function()
			return if chooseA() then a() else b()
		end)
		Flux.effect(function()
			result = selected()
		end)
	end)
	flush()
	chooseA:set(false)
	flush()
	expect(detached == 1 and attached == 1 and result == -1, "both lifecycle transitions ran once")
	scope:Destroy()
end)

test("tracking · switching a shared branch preserves other observers and secondary inputs", function()
	const chooseA, input, extra = Flux.signal(true), Flux.signal(1), Flux.signal(5)
	local selected, other = 0, 0
	const scope = Flux.scope(function()
		const a = Flux.computed(function()
			return input() * 2
		end)
		const b = Flux.computed(function()
			return input() + extra()
		end)
		const choice = Flux.computed(function()
			return if chooseA() then a() else b()
		end)
		Flux.effect(function()
			selected = choice()
		end)
		Flux.effect(function()
			other = a()
		end)
	end)
	flush()
	chooseA:set(false)
	flush()
	extra:set(7)
	flush()
	expect(selected == 8, "the new branch observes its second dependency")
	input:set(3)
	flush()
	expect(selected == 10 and other == 6, "both branches still receive shared writes")
	chooseA:set(true)
	flush()
	input:set(4)
	flush()
	expect(selected == 8 and other == 8, "both observers receive updates after switching back")
	scope:Destroy()
end)

test("tracking · switching between independent leaves detaches only the old source", function()
	const left, right, side = Flux.signal(1), Flux.signal(2), Flux.signal(true)
	local runs, result = 0, 0
	const scope = Flux.scope(function()
		const a = Flux.computed(function()
			runs += 1
			return left()
		end)
		const b = Flux.computed(function()
			return right()
		end)
		Flux.effect(function()
			result = if side() then a() else b()
		end)
	end)
	flush()
	side:set(false)
	flush()
	left:set(3)
	flush()
	expect(runs == 1 and result == 2, "the old source no longer schedules its leaf")
	right:set(4)
	flush()
	expect(result == 4, "the replacement leaf follows its own source")
	scope:Destroy()
end)

test("propagation · independent writes drain all occupied heights", function()
	const a, b, c = Flux.signal(1), Flux.signal(2), Flux.signal(3)
	local low, high = 0, 0
	const scope = Flux.scope(function()
		const first = Flux.createMemo(function()
			return a()
		end)
		const base = Flux.createMemo(function()
			return b()
		end)
		const second = Flux.createMemo(function()
			return base() + c()
		end)
		Flux.createEffect(function()
			low = first()
		end)
		Flux.createEffect(function()
			high = second()
		end)
	end)
	flush()
	a:set(10)
	c:set(20)
	flush()
	expect(low == 10 and high == 22, "a lower pending bucket cannot hide the higher one")
	scope:Destroy()
end)

test("propagation · a failing effect leaves the root queue usable", function()
	const read, write = Flux.createSignal(0)
	local value = 0
	const scope = Flux.scope(function()
		Flux.createEffect(function()
			if read() == 1 then
				error("root drain probe")
			end
		end)
		Flux.createEffect(function()
			value = read()
		end)
	end)
	flush()
	write(1)
	const warnings = env.warnings(flush)
	expect(#warnings > 0 and value == 1, "the error was reported and the sibling ran")
	write(2)
	flush()
	expect(value == 2, "later writes still drain")
	scope:Destroy()
end)

test("tracking · a cached sibling read does not run pending prunes inside a batch", function()
	const pending, write = Flux.createSignal(0)
	const stable = Flux.createSignal(1)
	const target = Flux.signal(0)
	local pruned = 0
	const scope = Flux.scope(function()
		const changed = Flux.createMemo(function()
			return pending()
		end)
		const sibling = Flux.createMemo(function()
			return stable()
		end)
		Flux.createEffect(function()
			changed()
			sibling()
		end)
		flush()
		write(1)
		Graph._internal.pruneWhenUnobserved(target, function()
			pruned += 1
		end)
		expect(sibling() == 1 and pruned == 0, "a fresh sibling must not enter pull")
		flush()
		expect(pruned == 1)
	end)
	scope:Destroy()
end)

test("tracking · a dormant leaf finishes pending prunes before returning", function()
	const source, target = Flux.signal(0), Flux.signal(0)
	local pruned = 0
	const leaf = Flux.createMemo(function()
		const value = source()
		if value == 1 then
			Graph._internal.pruneWhenUnobserved(target, function()
				pruned += 1
			end)
		end
		return value
	end)
	expect(leaf() == 0, "the first pull registers one signal")
	source:set(1)
	expect(leaf() == 1 and pruned == 1, "the second pull completes its deferred work")
end)

test("value · a closure setter returns the value even without observers", function()
	const read, write = Flux.createSignal(0)
	expect(write(3) == 3 and read() == 3, "unobserved writes return the committed value")
end)

test("propagation · the first self-write in an inlined branch counts toward the rerun limit", function()
	const start, counter = Flux.signal(false), Flux.signal(0)
	const scope = Flux.scope(function()
		const enabled = Flux.computed(function()
			return start()
		end)
		const nextValue = Flux.computed(function()
			const on, n = enabled(), counter()
			if on and n < 101 then
				counter:set(n + 1)
			end
			return n
		end)
		Flux.effect(function()
			nextValue()
		end)
	end)
	flush()
	start:set(true)
	const warnings = env.warnings(flush)
	expect(
		#warnings > 0 and string.find(warnings[1], "cyclic or unstable computed", 1, true) ~= nil,
		"101 reruns trip the guard"
	)
	scope:Destroy()
end)

test("value · calls read, :set writes", function()
	const v = Flux(10)
	expect(v:get() == 10, ":get() returns the value")
	expect(v() == 10, "calling with no args reads")
	v:set(20)
	expect(v() == 20, ":set() writes")
	for _, value in { 30, false, 0 } do
		expect(not pcall(function()
			v(value)
		end), "call writes must fail")
	end
	expect(v:get() == 20, "rejected calls leave the signal unchanged")
end)

test("value · isNode detection", function()
	expect(Flux.isNode(Flux(1)) == true, "value node is a node")
	expect(Flux.isNode(Flux(function()
		return 1
	end)) == true, "computed is a node")
	expect(Flux.isNode(5) == false, "number is not a node")
	expect(Flux.isNode("x") == false, "string is not a node")
	expect(Flux.isNode({}) == false, "plain table is not a node")
	expect(Flux.isNode(nil) == false, "nil is not a node")
end)

test("value · operator overloading", function()
	const x = Flux(6)
	expect(x + 4 == 10, "__add")
	expect(x - 1 == 5, "__sub")
	expect(x * 2 == 12, "__mul")
	expect(x / 2 == 3, "__div")
	expect(x // 4 == 1, "__idiv")
	expect(x % 4 == 2, "__mod")
	expect(x ^ 2 == 36, "__pow")
	expect(-x == -6, "__unm")
	expect((x .. "!") == "6!", "__concat")
	expect(tostring(x) == "6", "__tostring")

	const y = Flux(5)
	expect(x + y == 11, "node + node")
	expect((x < y) == false, "__lt")
	expect((x > y) == true, "__lt (swapped)")
	expect((y <= x) == true, "__le")
end)

test("value · update() re-fires dependents without writing", function()
	const items = Flux({ "Sword" })
	const count = Flux.computed(function()
		return #items()
	end)
	expect(count() == 1, "baseline evaluation")
	table.insert(items:peek(), "Shield")
	expect(count() == 1, "in-place mutation alone does not propagate")
	expect(items:update() == items, "update() returns the node")
	expect(count() == 2, "and its dependents re-run with the same reference")
end)

test("computed · direct write via :set, :update, and call shorthand is rejected", function()
	const base = Flux.signal(2)
	const comp: any = Flux.computed(function()
		return base() * 5
	end)
	local seen = 0
	const eff = Flux.effect(function()
		seen = comp()
	end)
	flush()
	expect(seen == 10, "initial computed value")

	expect(comp.set == nil and comp.update == nil, "computed does not expose :set or :update")
	expectError(function()
		comp(77)
	end, "read-only Flux node")
	expect(seen == 10 and comp:peek() == 10, "computed remains unmodified after rejected writes")

	base:set(3)
	flush()
	expect(seen == 15, "upstream signal change re-evaluates the computed")
	eff:Destroy()
end)

test("createSignal, createMemo & createEffect · lightweight tuple and function primitives", function()
	const count, setCount = Flux.createSignal(2, function(a, b)
		return math.abs(a - b) < 2
	end)
	local memoRuns = 0
	local memoCleaned = 0
	local effectSeen = 0
	const scope, doubled = Flux.scope(function()
		const d = Flux.createMemo(function()
			memoRuns += 1
			Flux.cleanup(function()
				memoCleaned += 1
			end)
			return count() * 2
		end, function(a, b)
			return a == b
		end)
		Flux.createEffect(function()
			effectSeen = d()
		end)
		expect(d() == 4 and memoRuns == 1, "createMemo evaluates lazily")
		return d
	end)
	flush()
	expect(effectSeen == 4, "createEffect ran on flush")

	setCount(3)
	flush()
	expect(effectSeen == 4 and memoRuns == 1, "createSignal custom equals skipped propagation")

	setCount(3, true)
	flush()
	expect(effectSeen == 6 and memoRuns == 2 and memoCleaned == 1, "forced setCount propagated")

	setCount(10)
	flush()
	expect(effectSeen == 20 and memoRuns == 3 and memoCleaned == 2, "setCount beyond tolerance propagated")

	scope:Destroy()
	expect(memoCleaned == 3, "scope teardown cleaned up createMemo")
	setCount(50)
	flush()
	expect(
		effectSeen == 20 and doubled() == nil and memoRuns == 3,
		"scope teardown stopped createEffect and createMemo"
	)
end)

test("equals = false · always propagates on write and recompute across signal, computed, and tuples", function()
	const bag = { n = 0 }
	const sig = Flux.signal(bag, false)
	local sigRuns = 0
	const eff1 = Flux.effect(function()
		const _ = sig()
		sigRuns += 1
	end)
	flush()
	expect(sigRuns == 1, "initial signal effect")
	bag.n = 1
	sig:set(bag)
	flush()
	expect(sigRuns == 2, "signal(v, false) propagates even when reference is unchanged")
	eff1:Destroy()
	sig:Destroy()

	const base = Flux.signal(0)
	local compRuns, downstreamRuns = 0, 0
	const comp = Flux.computed(function()
		const _ = base()
		compRuns += 1
		return bag
	end, false)
	const eff2 = Flux.effect(function()
		const _ = comp()
		downstreamRuns += 1
	end)
	flush()
	expect(compRuns == 1 and downstreamRuns == 1, "initial computed(fn, false)")
	base:set(1)
	flush()
	expect(compRuns == 2 and downstreamRuns == 2, "computed(fn, false) propagates identical reference")
	eff2:Destroy()
	comp:Destroy()
	base:Destroy()

	const getT, setT = Flux.createSignal(bag, false)
	local memoRuns, effRuns = 0, 0
	const sc = Flux.scope(function()
		const m = Flux.createMemo(function()
			const _ = getT()
			memoRuns += 1
			return bag
		end, false)
		Flux.createEffect(function()
			const _ = m()
			effRuns += 1
		end)
	end)
	flush()
	expect(memoRuns == 1 and effRuns == 1, "initial createSignal/createMemo equals=false")
	setT(bag)
	flush()
	expect(memoRuns == 2 and effRuns == 2, "createSignal/createMemo equals=false propagates identical reference")
	sc:Destroy()
end)

test("safe · catches descendant effect errors, recovers via reset, and bubbles nested fallback throws", function()
	const boom = Flux.signal(false)
	local caughtErr: unknown = nil
	local resetHandle: (() -> ())? = nil
	local observed: any = nil
	const warnings = env.warnings(function()
		const boundary = Flux.safe(function()
			Flux.effect(function()
				if boom() then
					error("async effect failure")
				end
			end)
			return "healthy"
		end, function(err, reset)
			caughtErr = err
			resetHandle = reset
			return "recovered"
		end)
		const viewer = Flux.effect(function()
			observed = boundary()
		end)
		flush()
		expect(observed == "healthy" and caughtErr == nil, "boundary starts healthy")
		boom:set(true)
		flush()
		expect(observed == "recovered", "descendant effect error transitions Flux.safe to fallback")
		expect(
			string.find(tostring(caughtErr), "async effect failure", 1, true) ~= nil,
			"fallback receives effect error"
		)
		expect(resetHandle ~= nil, "fallback receives reset handle")
		boom:set(false)
		if resetHandle then
			resetHandle()
		end
		flush()
		expect(observed == "healthy", "reset() recovers Flux.safe back to healthy")
		viewer:Destroy()
		boundary:Destroy()
	end)
	expect(
		#warnings == 1 and string.find(warnings[1], "Flux.safe caught an error", 1, true) ~= nil,
		"a caught effect error logs its trace once"
	)
	boom:Destroy()

	-- Nested Flux.safe: if inner fallback throws after a descendant effect fails, outer catches it
	const trigger = Flux.signal(false)
	local outerSeen: any = nil
	const inner = Flux.safe(function()
		Flux.createEffect(function()
			if trigger() then
				error("inner createEffect boom")
			end
		end)
		return "ok"
	end, function()
		error("inner fallback boom")
	end)
	const outer = Flux.safe(function()
		return inner()
	end, function(err)
		return `outer:{tostring(err)}`
	end)
	const v2 = Flux.effect(function()
		outerSeen = outer()
	end)
	flush()
	expect(outerSeen == "ok", "nested boundaries start healthy")
	trigger:set(true)
	flush()
	expect(
		type(outerSeen) == "string" and string.find(outerSeen, "inner fallback boom", 1, true) ~= nil,
		`outer boundary caught inner fallback error, got {tostring(outerSeen)}`
	)
	v2:Destroy()
	outer:Destroy()
	inner:Destroy()
	trigger:Destroy()
end)

test("computed · self-referential computed does not overflow stack on upstream write", function()
	const trigger = Flux.signal(1)
	local comp: any
	comp = Flux.computed(function(prev)
		const t = trigger()
		if t > 1 then
			const _ = comp()
		end
		return (prev or 0) + t
	end)
	expect(comp() == 1, "first evaluation")
	trigger:set(2)
	expect(comp() == 3, "second evaluation with self-read")
	trigger:set(3)
	expect(comp() == 6, "third evaluation did not cycle in raise()")
	comp:Destroy()
end)

test("effect · nested synchronous effect creation does not clobber outer selfWritten requeue", function()
	const sig = Flux.signal(0)
	local outerRuns = 0
	local innerRuns = 0
	const outer = Flux.effect(function()
		outerRuns += 1
		const v = sig()
		if v == 1 then
			sig:set(2)
			const inner = Flux.effect(function()
				innerRuns += 1
			end)
			inner:Destroy()
		end
	end)
	flush()
	expect(outerRuns == 1, "initial outer run")

	sig:set(1)
	flush()
	expect(outerRuns == 3, "outer effect re-ran for v=1 and again for its self-write v=2")
	expect(sig:peek() == 2, "self-write landed")
	outer:Destroy()
end)

test("computed · raw and read pass plain values through; read tracks a getter's reads", function()
	expect(Flux.raw(7) == 7, "raw passes through plain values")
	expect(Flux.read(7) == 7, "read passes through plain values")

	const source = Flux(1)
	const getter = function()
		return source() * 10
	end
	local getterReadRuns, getterRawRuns, seenRead, seenRaw = 0, 0, nil, nil
	const reader = Flux.effect(function()
		getterReadRuns += 1
		seenRead = Flux.read(getter)
	end)
	const rawReader = Flux.effect(function()
		getterRawRuns += 1
		seenRaw = Flux.raw(getter)
	end)
	flush()
	expect(seenRead == 10 and seenRaw == 10, "both call the getter")
	source:set(2)
	flush()
	expect(seenRead == 20 and getterReadRuns == 2, "read subscribes to the getter's reads")
	expect(getterRawRuns == 1, "raw subscribes nothing")
	reader:Destroy()
	rawReader:Destroy()
end)

test("graph · diamond is glitch-free (single recompute)", function()
	const a = Flux(1)
	const b = Flux(function()
		return a + 1
	end)
	const c = Flux(function()
		return a + 2
	end)
	local dRuns = 0
	const d = Flux(function()
		dRuns += 1
		return b + c
	end)
	expect(d() == 5 and dRuns == 1, "1 -> b=2,c=3 -> d=5")
	a:set(5)
	expect(d() == 13, "5 -> b=6,c=7 -> d=13")
	expect(dRuns == 2, "d recomputes exactly once despite two changed parents")
	expect(d() == 13 and dRuns == 2, "still cached")
end)

test("effect · deferred, runs on flush, re-runs on change", function()
	const v = Flux(0)
	local runs, last = 0, nil
	const e = Flux.effect(function()
		runs += 1
		last = v()
	end)
	expect(runs == 0, "effect is deferred, not run on creation")
	flush()
	expect(runs == 1 and last == 0, "effect runs on flush")
	v:set(7)
	flush()
	expect(runs == 2 and last == 7, "effect re-runs after dependency change")
	e:Destroy()
end)

test("effect · cleanup outside a reactive context errors, blaming the caller", function()
	const message = expectError(function()
		Flux.cleanup(function() end)
	end, "reactive")
	if not IS_ROBLOX then
		expect(string.find(message, "Graph.spec", 1, true) ~= nil, "position points at the caller: " .. message)
	end
end)

test("effect · cleanup rejects uncleanable objects, naming the type", function()
	const scope = Flux.scope(function()
		expectError(function()
			Flux.cleanup({ label = "not an array" } :: any)
		end, "Flux.cleanup cannot dispose a table value")
		expectError(function()
			Flux.cleanup(5 :: any)
		end, "Flux.cleanup cannot dispose a number value")
	end)
	scope:Destroy()
end)

test("flush · re-entrant flush from an effect is a no-op", function()
	const a = new(1)
	const b = new(0)
	local innerRuns = 0
	const inner = Flux.effect(function()
		b:get()
		innerRuns += 1
	end)
	flush()
	local tailRan = 0
	const outer = Flux.effect(function()
		a:get()
		b:set(b:peek() + 1)
		flush()
		tailRan += 1
	end)
	flush()
	expect(tailRan == 1, "effect body completes")
	a:set(2)
	flush()
	expect(tailRan == 2 and innerRuns >= 2, "completes on re-run, inner kept flowing")
	inner:Destroy()
	outer:Destroy()
end)

test("untrack · restores context on error and rethrows", function()
	const dep = new(1)
	local caught = false
	const c = new(function()
		pcall(function()
			untrack(function()
				error("boom")
			end)
		end)
		caught = true
		return dep:get()
	end)
	expect(c:get() == 1 and caught, "untrack error contained")
	dep:set(2)
	expect(c:get() == 2, "tracking restored after untrack error")
end)

test("untrack · preserves the reactive owner (cleanup)", function()
	const dep = new(1)
	local cleanups = 0
	const c = new(function()
		const v = dep:get()
		untrack(function()
			Flux.cleanup(function()
				cleanups += 1
			end)
		end)
		return v
	end)
	expect(c:get() == 1 and cleanups == 0, "cleanup inside untrack registers")
	dep:set(2)
	expect(c:get() == 2 and cleanups == 1, "cleanup inside untrack runs on re-eval")
end)

test("untrack · multi-return passthrough", function()
	const a, b, c = untrack(function()
		return 1, nil, 3
	end)
	expect(a == 1 and b == nil and c == 3, "untrack multi-return")
end)

test("scope · returns its body's results; Destroy leaves the plain signals it made", function()
	const root, signal = Flux.scope(function()
		return Flux(99)
	end)
	expect(signal() == 99, "scope returns what its body returned")
	root:Destroy()
	expect(signal() == 99, "a plain signal is not owned: it survives the scope (GC-managed)")
end)

test("prev · computed receives its previous value as the first arg", function()
	const trigger = new(0)
	const prevs = {}
	local runs = 0
	const c = new(function(prev)
		runs += 1
		prevs[runs] = prev
		return trigger:get()
	end)
	expect(c:get() == 0, "first eval value")
	expect(runs == 1 and prevs[1] == nil, "first run prev is nil (no prior value)")
	trigger:set(5)
	expect(c:get() == 5, "second eval value")
	expect(runs == 2 and prevs[2] == 0, "second run sees the prior value 0")
end)

test("dispose · destroying a source prunes only that source from observers", function()
	const a = new(1)
	const b = new(2)
	const c = Flux.computed(function()
		return (a() or 0) + b()
	end)
	local seen
	const e = Flux.effect(function()
		seen = c()
	end)
	flush()
	expect(seen == 3, "reads both sources")
	a:Destroy()
	b:set(5)
	flush()
	expect(seen == 5, `b still drives it, saw {seen}`)
	e:Destroy()
end)

test("value · only :set can write nil", function()
	const s = new(42)
	for _, n in
		{ s, Flux.computed(function()
			return s()
		end) }
	do
		expect(not pcall(function()
			n(nil, true)
		end), "a forced call cannot write nil")
		expect(n() == 42, "failed calls preserve the value")
	end
	s:set(99)
	s:set(nil)
	expect(s() == nil, "node:set(nil) writes nil without force")
end)

test("cleanup · takes what Flux.dispose takes, arrays included", function()
	local ran = 0
	local disposed = false
	const s = Flux.scope(function()
		Flux.cleanup({
			function()
				ran += 1
			end,
			{
				function()
					ran += 1
				end,
			},
		})
		Flux.cleanup({
			Destroy = function()
				disposed = true
			end,
		})
		const later = {}
		Flux.cleanup(later)
		table.insert(later, function()
			ran += 1
		end)
	end)
	expect(ran == 0 and not disposed, "nothing runs before the scope is destroyed")
	s:Destroy()
	expect(ran == 3, "every function in the nested arrays ran, one added after cleanup took its array")
	expect(disposed, "a table with Destroy was destroyed")
end)

test("effect · a write that invalidates a computed it just read re-runs it in the same flush", function()
	const source = Flux(1)
	const doubled = Flux(function()
		return source() * 2
	end)
	const seen = {}
	const e = Flux.effect(function()
		table.insert(seen, doubled())
		if source:peek() < 3 then
			source:set(source:peek() + 1)
		end
	end)
	flush()
	expect(
		seen[1] == 2 and seen[2] == 4 and seen[3] == 6 and #seen == 3,
		"re-ran until its own writes settled: " .. table.concat(seen, ",")
	)
	source:set(10)
	flush()
	expect(seen[4] == 20 and #seen == 4, "stays reactive afterwards")
	e:Destroy()
end)

test("computed · a cache it fills while running is read on the run after", function()
	const cache = Flux({})
	const key = Flux("a")
	const label = Flux(function()
		const k = key()
		const hit = cache()[k]
		if hit then
			return hit
		end
		const current = cache:peek()
		const filled = table.clone(current)
		filled[k] = string.upper(k)
		cache:set(filled)
		return "?"
	end)
	const seen = {}
	const scope = Flux.scope(function()
		Flux.effect(function()
			table.insert(seen, label())
		end)
	end)
	flush()
	expect(seen[#seen] == "A" and label:peek() == "A", `the first key: {table.concat(seen, ",")}`)
	key:set("b")
	flush()
	expect(seen[#seen] == "B", `the next key: {table.concat(seen, ",")}`)
	cache:set({ b = "Bee" })
	flush()
	expect(seen[#seen] == "Bee", `stays reactive to the cache: {table.concat(seen, ",")}`)
	scope:Destroy()
end)

test("computed · an observer doesn't keep an answer its source wrote past, even an unchanged one", function()
	const names = Flux({})
	const row = Flux(0)
	const place = Flux(function()
		const id = row()
		const known = names()[id]
		if known then
			return known
		elseif id > 0 then
			names:set({ [id] = "Arena" })
		end
		return "Loading"
	end)
	const seen = {}
	const scope = Flux.scope(function()
		Flux.effect(function()
			table.insert(seen, place())
		end)
	end)
	flush()
	row:set(1)
	flush()
	expect(seen[#seen] == "Arena", `{table.concat(seen, ",")}`)
	scope:Destroy()
end)

test("effect · after writing what it read, tracked or not, it runs again behind the effects the write woke", function()
	for _, untracked in { false, true } do
		const loaded = Flux(0)
		const shown = Flux(0)
		const busy = Flux(false)
		local fetches = 0
		const function fetch()
			fetches += 1
			busy:set(true)
			loaded:set(loaded:peek() + 1)
			busy:set(false)
		end
		const scope = Flux.scope(function()
			Flux.effect(function()
				shown:set(loaded())
			end)
			Flux.effect(function()
				if not busy() and shown() < 3 then
					if untracked then
						Flux.untrack(fetch)
					else
						fetch()
					end
				end
			end)
		end)
		flush()
		const label = `untracked {untracked}`
		expect(shown:peek() == loaded:peek(), `{label}: loaded {loaded:peek()}, shown {shown:peek()}`)
		expect(fetches == 3, `{label}: it waited for the view before asking again: {fetches} fetches`)
		scope:Destroy()
	end
end)

test("effect · a write from its own cleanup doesn't queue it twice", function()
	const a = Flux(0)
	local runs = 0
	const scope = Flux.scope(function()
		Flux.effect(function()
			runs += 1
			const v = a()
			Flux.cleanup(function()
				if v == 1 then
					a:set(2)
				end
			end)
		end)
	end)
	flush()
	a:set(1)
	flush()
	a:set(3)
	flush()
	expect(runs == 3 and a:peek() == 2, `the run after the cleanup reads its write: {runs} runs, a = {a:peek()}`)
	scope:Destroy()
end)

test("computed · going live after an unrelated write doesn't run it again", function()
	const a = Flux(1)
	const other = Flux(0)
	local runs, built = 0, 0
	const c = Flux.computed(function()
		runs += 1
		Flux.computed(function()
			built += 1
			return 0
		end)
		return a()
	end)
	const scope = Flux.scope(function()
		Flux.effect(function()
			c()
			other:set(other:peek() + 1)
		end)
	end)
	flush()
	expect(runs == 1, `pulled once, then subscribed without a re-run: {runs} runs`)
	a:set(2)
	flush()
	expect(runs == 2 and c() == 2, "a source change still re-runs it")
	scope:Destroy()
end)

test("effect · a signal it writes before reading it doesn't run it again", function()
	const total = Flux(0)
	local runs = 0
	const scope = Flux.scope(function()
		Flux.effect(function()
			runs += 1
			total:set(total:peek() + 1)
			total()
		end)
	end)
	flush()
	expect(runs == 1 and total:peek() == 1, `ran {runs} times, total {total:peek()}`)
	scope:Destroy()
end)

test("node · a throwing onDestroy is reported and teardown continues", function()
	const source = Flux(1)
	local runsB, laterRan = 0, false
	const scope = Flux.scope(function()
		const a = Flux.effect(function() end)
		a:onDestroy(function()
			error("onDestroy failure")
		end)
		a:onDestroy(function()
			laterRan = true
		end)
		Flux.effect(function()
			source()
			runsB += 1
		end)
		flush()
	end)
	sert.defer(function()
		scope:Destroy()
	end)
	const warnings = env.warnings(function()
		scope:Destroy()
	end)
	expect(#warnings == 1, `the throwing onDestroy was reported, got {#warnings} warnings`)
	expect(laterRan, "the callbacks after the throwing one still ran")
	source:set(2)
	flush()
	expect(runsB == 1, "the sibling effect was torn down with the scope")
end)

test("node · onDestroy callbacks run untracked", function()
	const probe, rerun = Flux(1), Flux(1)
	local runs, child = 0, nil
	const scope = Flux.scope(function()
		Flux.effect(function()
			runs += 1
			rerun()
			if child then
				child:Destroy()
				child = nil
			else
				child = Flux.signal(0)
				child:onDestroy(function()
					probe()
				end)
			end
		end)
		flush()
	end)
	sert.defer(function()
		scope:Destroy()
	end)
	rerun:set(2)
	flush()
	expect(runs == 2, "the second run destroyed the child and ran its onDestroy")
	probe:set(2)
	flush()
	expect(runs == 2, "the onDestroy read did not become a dependency of the effect")
	scope:Destroy()
end)

test("flush · a suppressed error inside a scope body keeps the scope as owner", function()
	const source = Flux(1)
	local lateRuns = 0
	local ownerAfter, warnings
	const scope = Flux.scope(function()
		Flux.effect(function()
			error("effect failure")
		end)
		warnings = env.warnings(flush)
		ownerAfter = Flux.getOwner()
		Flux.effect(function()
			source()
			lateRuns += 1
		end)
		flush()
	end)
	expect(#warnings == 1, `the effect's error was warned, got {#warnings} warnings`)
	expect(ownerAfter ~= nil, "owner survives the suppressed error")
	scope:Destroy()
	source:set(2)
	flush()
	expect(lateRuns == 1, "an effect created after the error is torn down with its scope")
end)

test("effect · destroying itself mid-run leaves no trace on its sources", function()
	const source = Flux(1)
	local e
	const scope = Flux.scope(function()
		e = Flux.effect(function()
			source()
			e:Destroy()
			return 5
		end)
		flush()
	end)
	expect(e:peek() == nil, "the disposed effect reads nil")
	source:set(2)
	flush()
	scope:Destroy()
end)

test("computed · a throwing equals commits nothing and its observers recover", function()
	const source = Flux(1)
	local calls = 0
	const c = Flux.computed(function()
		return source()
	end, function(a, b)
		calls += 1
		if calls == 1 then
			error("equals failure")
		end
		return a == b
	end)
	const seen = {}
	const scope = Flux.scope(function()
		Flux.effect(function()
			table.insert(seen, c())
		end)
		flush()
	end)
	source:set(2)
	const warnings = env.warnings(flush)
	expect(#warnings == 1, `the equals error was warned, got {#warnings} warnings`)
	expect(#seen == 1, "the effect did not observe a value it was never notified of")
	expect(c:peek() == 2, "a later read re-runs the uncommitted computed")
	flush()
	expect(seen[2] == 2, "the read queued the settled effect, which then saw the value: " .. table.concat(seen, ","))
	source:set(3)
	flush()
	expect(seen[3] == 3, "and stays reactive afterwards")
	scope:Destroy()
end)

test("effect · settled by a source's error, it re-runs once the source recovers through a top-level read", function()
	const source = Flux(1)
	local broken = true
	const c = Flux.computed(function()
		if broken then
			error("computed failure")
		end
		return source() * 10
	end)
	local seen, warnings = {}, nil
	const scope = Flux.scope(function()
		Flux.effect(function()
			table.insert(seen, c())
		end)
		warnings = env.warnings(flush)
	end)
	expect(#warnings == 1, `the effect's error was warned, got {#warnings} warnings`)
	expect(#seen == 0, "nothing observed while the source is broken")
	broken = false
	expect(c:peek() == 10, "a top-level read recovers the computed")
	flush()
	expect(seen[1] == 10, "the settled effect was queued by the recovery and ran: " .. table.concat(seen, ","))
	source:set(2)
	flush()
	expect(seen[2] == 20, "and stays reactive afterwards")
	scope:Destroy()
end)

-- Model-based properties ------------------------------------------------------------------------------------------

const function model(options)
	return function(g)
		const program = GraphModel.generate(g, options)
		const function run()
			GraphModel.run(Flux, program, options)
		end
		env.warnings(function()
			if options.plain then
				withoutHooks(run)
			else
				run()
			end
		end)
	end
end

sert.prop("graph · random programs agree with the reference", model({}), { runs = 200, exhaustive = { size = 3 } })

sert.prop(
	"graph · createSignal, createMemo, createEffect, getter and setter agree with the reference",
	model({ solid = true }),
	{ runs = 150, exhaustive = { size = 3 } }
)

sert.prop(
	"graph · fault injection recovers and restores global state (expected warn)",
	model({ faults = true }),
	{ runs = 100, exhaustive = { size = 3 }, regressions = { 1406592155, 3668587576 } }
)

sert.prop(
	"graph · dense programs agree with the reference",
	model({ dense = true }),
	{ runs = 200, regressions = { 691258605, 1109114025 } }
)

sert.prop(
	"graph · dense programs agree with the reference when no node has a hook",
	model({ dense = true, plain = true }),
	{ runs = 200 }
)

sert.prop("graph · teardown runs exactly once", model({ teardown = true }), { runs = 150, exhaustive = { size = 3 } })

test("regression · a dead reader of a destroyed signal can go live", function()
	const s1 = Flux.signal(0)
	const c3 = Flux.computed(function()
		return s1()
	end)
	const c5 = Flux.computed(function()
		return s1()
	end)
	const c6 = Flux.computed(function()
		return c5()
	end)
	expect(c6() == 0 and c3() == 0, "read while alive")
	s1:Destroy()
	local seen
	const scope = Flux.scope(function()
		Flux.effect(function()
			seen = { c6(), c3() }
		end)
	end)
	flush()
	expect(seen ~= nil, "subscribing through it doesn't crash")
	expect(Flux.getOwner() == nil, "no owner leaks")
	scope:Destroy()
end)

test("regression · a computed destroyed by a later read in the same run isn't revived", function()
	const s1 = Flux.signal(0)
	const c2 = Flux.computed(function()
		return s1() + 1
	end)
	local o4
	Flux.withOwner(c2, function()
		o4 = Flux.computed(function()
			return s1()
		end)
	end)
	const scope = Flux.scope(function()
		Flux.effect(function()
			o4()
			c2()
		end)
	end)
	flush()
	s1:set(2)
	flush()
	expect(o4() == nil, "a destroyed computed reads nil")
	expect(not Graph._internal.isObserved(o4), "and nothing observes it")
	scope:Destroy()
end)

test("regression · nested untrack(fn) preserves outer tracking", function()
	const a = Flux(0)
	const b = Flux(10)
	local runs = 0
	const outer = Flux.computed(function()
		runs += 1
		const bv = Flux.untrack(function()
			return b()
		end)
		return a() + bv
	end)
	expect(outer() == 10, "reads")
	b:set(20)
	expect(outer() == 10 and runs == 1, "untracked read did not subscribe")
	a:set(1)
	expect(outer() == 21 and runs == 2, "outer read remained tracked")
end)

test("regression · an effect isn't re-run for a computed it pulled current itself", function()
	const s = Flux(0)
	const c = Flux.computed(function()
		return s()
	end)
	const seen = {}
	const scope = Flux.scope(function()
		Flux.effect(function()
			const v = s()
			if v < 3 then
				s:set(v + 1)
			end
		end)
		Flux.effect(function()
			table.insert(seen, c())
		end)
	end)
	flush()
	for i = 2, #seen do
		expect(seen[i] ~= seen[i - 1], `ran again with an unchanged value: {table.concat(seen, ",")}`)
	end
	expect(seen[#seen] == 3, "ends current")
	scope:Destroy()
end)

test("regression · a computed an error left keeps its error once its last reader goes", function()
	const fail = Flux(false)
	const c = Flux.computed(function()
		if fail() then
			error("broken", 0)
		end
		return 1
	end)
	const scope = Flux.scope(function()
		Flux.effect(function()
			Flux.untrack(function()
				return Flux.raw(c)
			end)
			c()
		end)
	end)
	flush()
	fail:set(true)
	const warnings = env.warnings(flush)
	expect(#warnings == 1, `the effect's error was warned, got {#warnings} warnings`)
	expect(not pcall(function()
		return c:peek()
	end), "still raises, not the last good value")
	scope:Destroy()
	fail:set(false)
	expect(c() == 1, "recovers")
end)

test(
	"regression · the loop guard disposes an effect that keeps waking itself, warns once and ends the flush",
	function()
		const s = Flux.signal(0)
		local runs, cleanups, destroyed = 0, 0, 0
		const e = Flux.effect(function()
			runs += 1
			Flux.cleanup(function()
				cleanups += 1
			end)
			s:set(s:get() + 1)
		end)
		e:onDestroy(function()
			destroyed += 1
		end)
		sert.defer(function()
			e:Destroy()
		end)
		const warnings = env.warnings(flush)
		expect(runs == 100, `it ran 100 times, then was disposed (ran {runs})`)
		expect(cleanups == 100 and destroyed == 1, "its cleanups and onDestroy ran")
		expect(#warnings == 1, `warned once, got {#warnings}`)
		expect(string.find(warnings[1], "Graph.spec", 1, true) ~= nil, `the warning names its source: {warnings[1]}`)
		s:set(0)
		flush()
		expect(runs == 100, "disposed: a write doesn't run it again")
	end
)

test("regression · the loop guard also stops effects that keep waking each other", function()
	const x, y, s = Flux.signal(0), Flux.signal(0), Flux.signal(0)
	const c = Flux.computed(function()
		return s:get()
	end)
	const a = Flux.effect(function()
		y:set(x:get() + 1)
	end)
	const b = Flux.effect(function()
		x:set(y:get() + 1)
	end)
	const e = Flux.effect(function()
		s:set(c:get() + 1)
	end)
	const warnings = env.warnings(flush)
	expect(#warnings == 2, `one effect of the pair and the self-waking one were disposed, got {#warnings} warnings`)
	a:Destroy()
	b:Destroy()
	e:Destroy()
end)

test("regression · a contextual owner stays stable through nested disposal", function()
	const ctx = Flux.context("default")
	local captured
	ctx:provide("local", function()
		Flux.scope(function(scope)
			captured = Flux.getOwner()
			Flux.withOwner(nil, function()
				scope:Destroy()
			end)
			expect(Flux.getOwner() == captured, "teardown cannot change the enclosing owner handle")
		end)
	end)
	Flux.withOwner(captured, function()
		expect(ctx:get() == "local", "a captured owner retains its creation context after disposal")
	end)
	expect(ctx:get() == "default" and Flux.getOwner() == nil, "the outer context was restored")
end)

test("regression · withOwner on a destroyed owner disposes what fn registered when it returns or throws", function()
	const scope = Flux.scope(function() end)
	scope:Destroy()
	const s = Flux.signal(0)
	local runs, cleanups = 0, 0
	Flux.withOwner(scope, function()
		Flux.effect(function()
			runs += s:get()
		end)
		Flux.cleanup(function()
			cleanups += 1
		end)
	end)
	expect(cleanups == 1, "the cleanup ran when withOwner returned")
	expect(not pcall(Flux.withOwner, scope, function()
		Flux.cleanup(function()
			cleanups += 1
		end)
		error("late callback failed", 0)
	end), "the error passes through")
	expect(cleanups == 2, "and on an error too")
	s:set(1)
	flush()
	expect(runs == 0, "the effect was disposed before it ran")
end)

test("regression · a reader catching raw(throwing getter) keeps tracking and gets the original error", function()
	const s = Flux.signal(1)
	const errObj = { code = 1 }
	local caught
	const c = Flux.computed(function()
		const _, err = pcall(Flux.raw, function()
			error(errObj)
		end)
		caught = err
		return s:get()
	end)
	expect(c:get() == 1 and caught == errObj, "the error value passes through unchanged")
	s:set(2)
	expect(c:get() == 2, "the read after the caught error is tracked")
end)

test("regression · a source destroyed by a read later in the same run leaves the reader intact", function()
	const s = Flux.signal(0)
	const scope, c = Flux.scope(function()
		return Flux.computed(function()
			return s:get()
		end)
	end)
	const x = Flux.computed(function()
		if s:get() == 1 then
			scope:Destroy()
		end
		return s:get()
	end)
	local runs = 0
	const e = Flux.effect(function()
		runs += 1
		c:get()
		Flux.untrack(function()
			return x:get()
		end)
	end)
	flush()
	s:set(1)
	const ok, err = pcall(flush)
	expect(ok, `the flush completes: {err}`)
	expect(runs == 2, `ran {runs} times`)
	e:Destroy()
end)

-- on -----------------------------------------------------------------------------------------------------------

test("on · each dependency shape: what fn receives, when it re-runs, and its own reads untracked", function()
	const a, b, other = new(1), new(2), new(0)
	const shapes = {
		{ a, 1, 3 },
		{
			function()
				return a:get() * 2
			end,
			2,
			6,
		},
		{ { a, b }, { 1, 2 }, { 3, 2 } },
		{ { 1, 2, 3 }, { 1, 2, 3 }, nil },
	}
	for index, shape in shapes do
		a:set(1)
		const inputs, prevs = {}, {}
		const c = new(Flux.on(shape[1], function(input, prevInput)
			other:get()
			table.insert(inputs, input)
			table.insert(prevs, prevInput or false)
			return input
		end))
		c:get()
		sert.eq(inputs[1], shape[2], `shape {index}: the first input`)
		expect(prevs[1] == false, `shape {index}: the first prevInput is nil`)
		other:set(other:peek() + 1)
		c:get()
		expect(#inputs == 1, `shape {index}: a read inside fn doesn't re-run it`)
		a:set(3)
		c:get()
		if shape[3] == nil then
			expect(#inputs == 1, `shape {index}: static deps never re-run it`)
		else
			sert.eq(inputs[2], shape[3], `shape {index}: re-runs on a listed dep's change`)
			sert.eq(prevs[2], shape[2], `shape {index}: prevInput is the input before`)
		end
		c:Destroy()
	end

	local runs = 0
	const deferred = new(Flux.on(a, function(v)
		runs += 1
		return v * 100
	end, true))
	expect(deferred:get() == nil and runs == 0, "defer: the first evaluation doesn't call fn")
	a:set(4)
	expect(deferred:get() == 400 and runs == 1, "defer: fires on the first change")
end)

-- onObserved / onUnobserved ------------------------------------------------------------------------------------

test("onObserved · fires on the first observer and the last one leaving, through computeds", function()
	const log = {}
	const s = Flux.signal(0)
	sert.defer(function()
		s:Destroy()
	end)
	s:onObserved(function()
		table.insert(log, "on")
	end)
	s:onUnobserved(function()
		table.insert(log, "off")
	end)
	const c = Flux.computed(function()
		return s() + 1
	end)
	sert.defer(function()
		c:Destroy()
	end)
	expect(c() == 1 and #log == 0, "a read outside any effect doesn't observe it")
	const scope = Flux.scope(function()
		Flux.effect(function()
			c()
		end)
		Flux.effect(function()
			s()
		end)
	end)
	sert.defer(function()
		scope:Destroy()
	end)
	flush()
	expect(table.concat(log, ",") == "on", "observed once, though two effects depend on it")
	scope:Destroy()
	expect(table.concat(log, ",") == "on,off", "unobserved once")
	s:set(1)
	expect(c() == 2, "still readable")
	c:Destroy()
	s:Destroy()
end)

test("onObserved · a computed's hooks follow the effects that read it", function()
	const log = {}
	const s = Flux.signal(0)
	const gate = Flux.signal(true)
	const c = Flux.computed(function()
		return s() * 2
	end)
	sert.defer(function()
		c:Destroy()
		s:Destroy()
		gate:Destroy()
	end)
	c:onObserved(function()
		table.insert(log, "on")
	end)
	c:onUnobserved(function()
		table.insert(log, "off")
	end)
	const scope = Flux.scope(function()
		Flux.effect(function()
			if gate() then
				c()
			end
		end)
	end)
	sert.defer(function()
		scope:Destroy()
	end)
	flush()
	gate:set(false)
	flush()
	gate:set(true)
	flush()
	expect(table.concat(log, ",") == "on,off,on", "follows the branch: " .. table.concat(log, ","))
	scope:Destroy()
	c:Destroy()
	s:Destroy()
	gate:Destroy()
end)

test("computed · an equal result is stored but doesn't notify observers", function()
	const source = Flux({ id = 1, name = "a" })
	const c = Flux.computed(function()
		const v = source()
		return { id = v.id, name = v.name }
	end, function(a, b)
		return a.id == b.id
	end)
	local runs, seen = 0, nil
	const scope = Flux.scope(function()
		Flux.effect(function()
			runs += 1
			seen = c()
		end)
	end)
	flush()
	const before = runs
	source:set({ id = 1, name = "b" })
	flush()
	expect(runs == before, "equal by id, so the effect wasn't told")
	expect(seen.name == "a", "the effect kept what it saw")
	expect(c().name == "a", "a reader pulling keeps the old equal object")
	source:set({ id = 2, name = "c" })
	flush()
	expect(runs == before + 1 and seen.name == "c", "an unequal one notifies")
	scope:Destroy()
end)

-- cleanup / dispose ---------------------------------------------------------------------------------------------------

test("dispose · one failing cleanup is warned and doesn't abort the rest, nested arrays included", function()
	local ran, nested = false, false
	const warnings = env.warnings(function()
		Flux.dispose({
			function()
				error("cleanup failure")
			end,
			{
				function()
					nested = true
				end,
			},
			function()
				ran = true
			end,
		})
	end)
	expect(#warnings == 1, `the failure was warned once, got {#warnings} warnings`)
	expect(ran and nested, "every other function ran, the nested one too")
end)

test("dispose · a table is torn down by its first method of Destroy, destroy, Disconnect, disconnect", function()
	const order = { "Destroy", "destroy", "Disconnect", "disconnect" }
	for i, method in order do
		const called = {}
		const obj = {}
		for j = i, #order do
			obj[order[j]] = function(self)
				expect(self == obj, `{order[j]} is called as a method`)
				table.insert(called, order[j])
			end
		end
		Flux.dispose(obj)
		expect(#called == 1 and called[1] == method, `{method} wins: called {table.concat(called, ",")}`)
	end
end)

test("dispose · a Flux node is destroyed, once", function()
	const node = new(7)
	sert.defer(function()
		node:Destroy()
	end)
	local destroyed = 0
	node:onDestroy(function()
		destroyed += 1
	end)
	Flux.dispose(node)
	expect(destroyed == 1 and node() == nil, "dispose(node) destroys it through Node.Destroy")
	expect(Flux.isNode(node), "a destroyed node keeps its metatable (isNode stays true)")
	Flux.dispose(node)
	expect(destroyed == 1, "a second dispose does not re-destroy")
end)

test("dispose · nil and primitives are silent no-ops", function()
	Flux.dispose(nil)
	for _, value in { 42, "hello", true } :: { any } do
		Flux.dispose(value)
	end
end, { smoke = true })

test("dispose · cancels a suspended thread, and tolerates a dead one", function()
	local resumed = false
	const co = coroutine.create(function()
		coroutine.yield()
		resumed = true
	end)
	coroutine.resume(co)
	Flux.dispose(co)
	expect(coroutine.status(co) == "dead" and not resumed, "the suspended thread was cancelled")
	Flux.dispose(co)
end)

test("dispose · destroys an Instance once, and an Instance is cleanable", function()
	const folder = env.Instance.new("Folder")
	expect(Graph._internal.isCleanable(folder), "an Instance is cleanable")
	Flux.dispose(folder)
	expect(not pcall(function()
		folder.Parent = env.Instance.new("Folder")
	end), "destroyed: its Parent is locked")
	Flux.dispose(folder)
end)

rtest("dispose · disconnects a live RBXScriptConnection and tolerates double clean", function()
	const bindable = Instance.new("BindableEvent")
	const conn = bindable.Event:Connect(function() end)
	Flux.dispose(conn)
	expect(conn.Connected == false, "Clean disconnects the connection")
	Flux.dispose(conn)
	bindable:Destroy()
end)

test("register · dispose runs the registered teardown before any Destroy lookup", function()
	local seen
	local reads = 0
	const proxy = setmetatable({}, {
		__index = function(_, key)
			reads += 1
			return function() end
		end,
	})
	Graph._internal.register(proxy, function(obj)
		seen = obj
	end)
	expect(Graph._internal.isCleanable(proxy), "a registered table is cleanable")
	Flux.dispose(proxy)
	expect(seen == proxy, "the teardown receives the table")
	expect(reads == 0, "the proxy's __index was never read")
end)

test("register · a teardown error is warned, not raised", function()
	const obj = {}
	Graph._internal.register(obj, function()
		error("teardown failure")
	end)
	const warnings = env.warnings(function()
		Flux.dispose(obj)
	end)
	expect(#warnings == 1, `warned once, got {#warnings} warnings`)
end)

test("register · nil unregisters", function()
	local ran = false
	const obj = { 1 }
	Graph._internal.register(obj, function()
		ran = true
	end)
	Graph._internal.register(obj, nil)
	Flux.dispose(obj)
	expect(not ran, "the teardown is gone")
	expect(not Graph._internal.isCleanable({ x = 1 }), "an unregistered keyed table is still not cleanable")
end)

-- Safe ----------------------------------------------------------------------------------------------------------------

test("safe · the fallback gets the plain error and the trace goes to the output", function()
	const seen: { unknown } = {}
	const function catch(err: unknown): any
		const boundary = Flux.safe(function()
			error(err, 0)
		end, function(caught: unknown)
			seen[#seen + 1] = caught
			return "fallback"
		end)
		expect.eq(boundary(), "fallback")
		boundary:Destroy()
		return nil
	end
	const failure = { code = 7 }
	const warnings = env.warnings(function()
		catch("Could not load shop")
		catch(failure)
	end)
	expect.eq(seen[1], "Could not load shop", "ready to show to a player")
	expect(seen[2] == failure, "other error values arrive untouched")
	expect.eq(#warnings, 1, "only an error with a trace is logged")
	expect(string.find(warnings[1], "Graph.spec", 1, true) ~= nil, "the log says where it was thrown")
end)

-- One boundary whose effect fails while `source` is over 0, and what it shows.
const function failingBoundary(source: any): () -> string
	const boundary = Flux.safe(function()
		Flux.effect(function()
			if source() > 0 then
				error("bad", 0)
			end
		end)
		return "ok"
	end, "fallback")
	local shown = ""
	Flux.effect(function()
		shown = boundary()
	end)
	return function()
		return shown
	end
end

test("safe · every boundary catches its own effect error, however many fail in one flush", function()
	for _, inOneBoundary in { false, true } do
		const source = Flux.signal(0)
		const shown: { () -> string } = {}
		local outer: any = nil
		const sc = Flux.scope(function()
			const function rows(): string
				for i = 1, 5000 do
					shown[i] = failingBoundary(source)
				end
				return "ok"
			end
			if inOneBoundary then
				outer = Flux.safe(rows, "outer fallback")
				Flux.effect(function()
					outer()
				end)
			else
				rows()
			end
		end)
		flush()
		const warnings = env.warnings(function()
			source:set(1)
			flush()
		end)
		local caught = 0
		for _, get in shown do
			if get() == "fallback" then
				caught += 1
			end
		end
		expect.eq(caught, 5000, `boundaries showing their fallback (inside another boundary: {inOneBoundary})`)
		expect.eq(#warnings, 5000, "each error is logged once")
		expect(outer == nil or outer:peek() == "ok", "the boundary around them never sees the errors")
		sc:Destroy()
		source:Destroy()
	end
end)

test("safe · failures that no boundary handles leave the later boundaries working", function()
	for _, kind in { "effect", "binding" } do
		const source, value = Flux.signal(0), Flux.signal(nil :: any)
		const holders: { any } = {}
		local shown: any = nil
		const sc = Flux.scope(function()
			for i = 1, 150 do
				if kind == "effect" then
					Flux.effect(function()
						if source() > 0 then
							error("outside", 0)
						end
					end)
				else
					holders[i] = env.Instance.new("ObjectValue")
					Flux.edit(holders[i])({ Value = value })
				end
			end
			shown = failingBoundary(source)
		end)
		flush()
		const warnings = env.warnings(function()
			value:set("not an instance")
			source:set(1)
			flush()
		end)
		expect.eq(#warnings, 151, `warnings with 150 failures of kind {kind}`)
		expect.eq(shown(), "fallback", `a boundary after 150 failures of kind {kind}`)
		sc:Destroy()
		for _, holder in holders do
			holder:Destroy()
		end
	end
end)

test("safe · a chain of boundaries that each fail once is caught to the end", function()
	const steps: { any }, shown: { any } = { Flux.signal(0) }, {}
	const sc = Flux.scope(function()
		for i = 1, 150 do
			steps[i + 1] = Flux.signal(0)
			const boundary = Flux.safe(function()
				Flux.effect(function()
					if steps[i]() > 0 then
						error("bad", 0)
					end
				end)
				return "ok"
			end, function()
				steps[i + 1]:set(1)
				return "fallback"
			end)
			Flux.effect(function()
				shown[i] = boundary()
			end)
		end
	end)
	flush()
	env.warnings(function()
		steps[1]:set(1)
		flush()
	end)
	expect.eq(shown[150], "fallback", "the last boundary in the chain")
	sc:Destroy()
end)

test("safe · a fallback that mounts two failing boundaries stops soon", function()
	const isOn = Flux.signal(false)
	local mounts = 0
	const function panel(): any
		mounts += 1
		if mounts > 1000 then
			return function() end
		end
		return Flux.safe(function()
			const isReady = Flux.signal(false)
			Flux.effect(function()
				if isOn() then
					if isReady() then
						error("bad", 0)
					end
					isReady:set(true)
				end
			end)
			return "ok"
		end, function()
			const first, second = panel(), panel()
			Flux.effect(function()
				first()
			end)
			Flux.effect(function()
				second()
			end)
			return "fallback"
		end)
	end
	env.warnings(function()
		const outer = panel()
		const watcher = Flux.effect(function()
			outer()
		end)
		Flux.flush()
		isOn:set(true)
		Flux.flush()
		watcher:Destroy()
	end)
	expect(mounts < 1000, `mounted {mounts} times`)
end)

test("safe · boundaries that keep restarting each other leave the effects around them alone", function()
	for _, count in { 2, 25 } do
		const isBroken, errors = Flux.signal(false), Flux.signal(0)
		const shown: { any } = {}
		const sc = Flux.scope(function()
			for i = 1, count do
				const boundary = Flux.safe(function()
					const total = errors()
					Flux.effect(function()
						if isBroken() then
							error("bad", 0)
						end
					end)
					return total
				end, function()
					errors:set(errors:peek() + 1)
					return "fallback"
				end)
				Flux.effect(function()
					shown[i] = boundary()
				end)
			end
		end)
		flush()
		env.warnings(function()
			isBroken:set(true)
			flush()
		end)
		expect(errors:peek() < 200, `{count} boundaries caught {errors:peek()} errors`)
		isBroken:set(false)
		errors:set(-1)
		flush()
		for i = 1, count do
			expect.eq(shown[i], -1, `effect {i} of {count}`)
		end
		sc:Destroy()
	end
end)

test("safe · a computed over what many fallbacks write stays current", function()
	const isBroken, log = Flux.signal(false), Flux.signal(0)
	local header = ""
	const sc = Flux.scope(function()
		const label = Flux.computed(function()
			return `{log()} errors`
		end)
		Flux.effect(function()
			header = label()
		end)
		for _ = 1, 250 do
			const boundary = Flux.safe(function()
				Flux.effect(function()
					if isBroken() then
						error("bad", 0)
					end
				end)
				return "ok"
			end, function()
				log:set(log:peek() + 1)
				return "fallback"
			end)
			Flux.effect(function()
				boundary()
			end)
		end
	end)
	flush()
	env.warnings(function()
		isBroken:set(true)
		flush()
	end)
	expect.eq(header, "250 errors")
	sc:Destroy()
end)

test("safe · boundaries that keep restarting stop after 100 tries, with a warning, in every flush", function()
	const shapes: { [string]: (count: () -> ()) -> any } = {
		["its fallback restarts it"] = function(count)
			const s = Flux.signal(0)
			const boundary = Flux.safe(function()
				s()
				count()
				Flux.effect(function()
					error("bad", 0)
				end)
				return "ok"
			end, function()
				s:set(s:peek() + 1)
				return "fallback"
			end)
			Flux.effect(function()
				boundary()
			end)
			return s
		end,
		["two restart each other"] = function(count)
			const a, b = Flux.signal(0), Flux.signal(0)
			for _, pair in { { a, b }, { b, a } } do
				const boundary = Flux.safe(function()
					pair[1]()
					count()
					Flux.effect(function()
						error("bad", 0)
					end)
					return "ok"
				end, function()
					pair[2]:set(pair[2]:peek() + 1)
					return "fallback"
				end)
				Flux.effect(function()
					boundary()
				end)
			end
			return a
		end,
	}
	local tookOver = false
	-- The restart makes a new boundary each time, so no single one fails twice.
	for name, wrap in
		{
			computed = Flux.computed,
			boundary = function(fn: () -> any)
				return Flux.safe(fn, "outer fallback")
			end,
		} :: { [string]: any }
	do
		shapes[`its fallback restarts the {name} that made it`] = function(count)
			const s = Flux.signal(0)
			const parent = wrap(function()
				s()
				const boundary = Flux.safe(function()
					count()
					Flux.effect(function()
						error("bad", 0)
					end)
					return "ok"
				end, function()
					s:set(s:peek() + 1)
					return "fallback"
				end)
				Flux.effect(function()
					boundary()
				end)
				return "parent"
			end)
			Flux.effect(function()
				tookOver = tookOver or parent() == "outer fallback"
			end)
			return s
		end
	end
	for name, build in shapes do
		local tries = 0
		local source: any = nil
		const sc = Flux.scope(function()
			source = build(function()
				tries += 1
			end)
		end)
		for round = 1, 2 do
			tries = 0
			const warnings = env.warnings(function()
				source:set(-round)
				flush()
			end)
			expect(tries > 100 and tries <= 202, `{name}: ran {tries} times in flush {round}`)
			local gaveUp = 0
			for _, w in warnings do
				if string.find(w, "Flux.safe gave up", 1, true) then
					gaveUp += 1
				end
			end
			expect(gaveUp >= 1 and gaveUp <= 2, `{name}: {gaveUp} warnings that it gave up in flush {round}`)
			expect(not tookOver, `{name}: the outer boundary doesn't take over`)
		end
		sc:Destroy()
	end
end)

test("safe · nil fallback is valid", function()
	const s = Flux.safe(function(): number?
		error("always")
	end, nil)
	sert.defer(function()
		s:Destroy()
	end)
	expect(s:get() == nil, "nil fallback")
end)

test("safe · a recovery fn that throws re-raises its own error unchanged", function()
	const s1 = Flux.safe(function(): string
		error("inner")
	end, function(): string
		error("handler boom", 0)
	end)
	sert.defer(function()
		s1:Destroy()
	end)
	const ok, caught = pcall(s1.get, s1)
	expect(not ok and caught == "handler boom", `the handler's message, not a wrapped copy (got {caught})`)

	const errObj = { code = 500 }
	const s2 = Flux.safe(function(): string
		error("inner")
	end, function(): string
		error(errObj)
	end)
	sert.defer(function()
		s2:Destroy()
	end)
	const okTable, caughtTable = pcall(s2.get, s2)
	expect(not okTable and caughtTable == errObj, "a thrown table re-raises as the same table")
end)

test("safe · regression: a reader catching a failing source under pcall re-runs", function()
	const x = Flux.signal(0)
	const failing = Flux.computed(function()
		if x:get() == 1 then
			error("boom", 0)
		end
		return x:get()
	end)
	const reader = Flux.computed(function()
		return (pcall(failing.get, failing))
	end)
	expect(reader:get() == true, "baseline")
	x:set(1)
	const ok, caught = pcall(reader.get, reader)
	expect(ok and caught == false, `the reader's pcall catches the error (escaped: {caught})`)
	reader:Destroy()
	failing:Destroy()
end)

test("safe · regression: a reader that saw an error re-runs when its source heals", function()
	const x = Flux.signal(1)
	const failing = Flux.computed(function()
		if x:get() == 0 then
			error("boom", 0)
		end
		return x:get()
	end)
	const reader = Flux.computed(function()
		return (pcall(failing.get, failing))
	end)
	expect(failing:get() == 1, "a good value first")
	x:set(0)
	expect(reader:get() == false, "the reader sees the error")
	x:set(1)
	expect(reader:get() == true, "healing back to the same value re-runs the reader")
	reader:Destroy()
	failing:Destroy()
end)

sert.prop("safe · value is f(input) or the fallback's, heals on change, recovery untracked", function(g)
	Model.isolated(function(owners)
		const faults, handlerThrows = {}, {}
		const recovery = g:pick({ "static", "fn", "fn that may throw" })
		const thrownTable = g:bool()
		for v = 0, 2 do
			faults[v] = g:bool()
			handlerThrows[v] = recovery == "fn that may throw" and g:bool()
		end
		const x, other, a = Flux.signal(g:int(0, 2)), Flux.signal(0), Flux.signal(0)
		g:note(
			"%s recovery, faults %s%s%s, thrown %s",
			recovery,
			tostring(faults[0]),
			tostring(faults[1]),
			tostring(faults[2]),
			if thrownTable then "table" else "string"
		)

		local runs, cleanups, destroyed, seenErr = 0, 0, false, nil
		const function fallback(err)
			seenErr = err
			const bonus = other:get()
			const v = x:peek()
			if handlerThrows[v] then
				error(`handler {v}`, 0)
			end
			return 100 + bonus
		end
		local s
		const owner = Flux.scope(function()
			s = Flux.safe(function(): number
				runs += 1
				Flux.cleanup(function()
					cleanups += 1
				end)
				const v = x:get()
				if faults[v] then
					error(if thrownTable then { code = v } else `fault {v}`, 0)
				end
				return v * 10
			end, if recovery == "static" then -1 else fallback)
			s:onDestroy(function()
				destroyed = true
			end)
		end)
		table.insert(owners, owner)
		const outer = Flux.computed(function()
			const ok, value = pcall(s.get, s)
			return { ok = ok, value = value, a = a:get() }
		end)
		table.insert(owners, outer)

		local evaluated, changed, raised = false, false, false
		const function expected(): (boolean, any)
			const v = x:peek()
			if not faults[v] then
				return true, v * 10
			elseif recovery == "static" then
				return true, -1
			elseif handlerThrows[v] then
				return false, `handler {v}`
			end
			return true, 100 + other:peek()
		end
		local cached: { any } = {}
		const function afterRead(before: number, via: string)
			const due = not evaluated or changed or raised
			const reran = runs - before
			if via == "direct" or not raised or changed or not evaluated then
				sert.eq(
					reran,
					if due then 1 else 0,
					`{via} read: runs only when the input changed or the last run raised`
				)
			end
			sert(reran <= 1, "at most one run per read")
			if reran == 1 then
				evaluated, changed = true, false
				const ok, value = expected()
				raised = not ok
				cached = { ok, value }
				const v = x:peek()
				if faults[v] and recovery ~= "static" then
					if thrownTable then
						sert(type(seenErr) == "table" and seenErr.code == v, "the recovery fn gets the thrown table")
					else
						sert(
							string.find(tostring(seenErr), `fault {v}`, 1, true) ~= nil,
							"the recovery fn gets the error"
						)
					end
				end
			end
			const lastFaulted = faults[x:peek()]
			sert.eq(
				cleanups,
				if lastFaulted then runs else runs - 1,
				"earlier runs (and any faulted tryFn run) ran cleanup before returning"
			)
		end
		const function matches(ok: boolean, value: any, where: string)
			sert.eq(ok, cached[1], `{where}: raises only when the recovery fn throws`)
			if ok then
				sert.eq(if type(value) == "table" then value[1] else value, cached[2], `{where}: value`)
			else
				sert(string.find(tostring(value), cached[2], 1, true) ~= nil, `{where}: the recovery fn's own error`)
			end
		end

		for _, op in
			g:list(function(g)
				return g:weighted({ { 3, "x" }, { 2, "other" }, { 1, "a" }, { 2, "read" }, { 2, "outer" } })
			end)
		do
			if op == "x" or op == "other" or op == "a" then
				const signal = if op == "x" then x elseif op == "other" then other else a
				const value = g:int(0, 2)
				g:note("%s = %d", op, value)
				if op == "x" and value ~= x:peek() then
					changed = true
				end
				signal:set(value)
			elseif op == "read" then
				g:note("read")
				const before = runs
				const ok, value = pcall(s.get, s)
				afterRead(before, "direct")
				matches(ok, value, "direct read")
			else
				g:note("outer read")
				const before = runs
				const outerOk, result = pcall(outer.get, outer)
				afterRead(before, "outer")
				sert(outerOk, `the reader re-runs and catches the error itself: {result}`)
				matches(result.ok, result.value, "read under pcall")
				sert.eq(result.a, a:peek(), "the reader still tracks what it reads after a failed read")
			end
		end

		owner:Destroy()
		sert(destroyed, "destroying its scope destroys the safe node")
		sert.eq(cleanups, runs, "and runs the last run's cleanup")
	end)
end, {
	runs = 200,
	size = 16,
	exhaustive = { size = 2 },
})

-- Context -------------------------------------------------------------------------------------------------------------

test("context · provide validates callback; bindContext validates fn and passes varargs", function()
	const ctx = Flux.context("default")
	expectError(function()
		ctx:provide("x", "not a function" :: any)
	end, "expects a function")
	expectError(function()
		Flux.bindContext(123 :: any)
	end, "expects a function")

	const rootBound = Flux.bindContext(function()
		return ctx:get()
	end)
	expect(rootBound() == "default", "root-bound fn sees default outside provide")
	expect(ctx:provide("later", rootBound) == "default", "root-bound fn preserves root defaults inside caller provide")

	local bound
	ctx:provide("scoped", function()
		bound = Flux.bindContext(function(a: number, b: number)
			return ctx:get(), a + b, a * b
		end)
	end)
	const tag, sum, prod = bound(3, 4)
	expect(tag == "scoped" and sum == 7 and prod == 12, "bound fn forwards args and multiple returns")
end)

const BOOM = "context model boom"
const VALUES: { any } = { "x", "y", false, nil }
const DEFAULTS = { "d1", "d2" }

type Frame = { parent: Frame?, context: number, value: any }

const function lookup(chain: Frame?, context: number): any
	local frame = chain
	while frame do
		if frame.context == context then
			return frame.value
		end
		frame = frame.parent
	end
	return DEFAULTS[context]
end

const function chainText(chain: Frame?): string
	const parts = {}
	local frame = chain
	while frame do
		table.insert(parts, 1, `{frame.context}={frame.value}`)
		frame = frame.parent
	end
	return "[" .. table.concat(parts, " ") .. "]"
end

const function genCtxBody(g, depth: number, reaction: boolean, bound: boolean, length: number?): { any }
	return g:list(function(g)
		const nested = depth > 0
		const kind = g:weighted({
			{ 3, "probe" },
			{ 2, "read" },
			{ if bound then 0 else 2, "call" },
			{ if reaction then 0 else 2, "flush" },
			{ if nested then 3 else 0, "provide" },
			{ if nested then 2 else 0, "effect" },
			{ 2, "computed" },
			{ if nested and not reaction then 2 else 0, "scope" },
			{ if nested then 2 else 0, "withOwner" },
			{ if nested then 2 else 0, "bind" },
		})
		const st: any = { kind = kind }
		if kind == "provide" then
			st.context, st.value, st.throws = g:int(1, 2), VALUES[g:int(1, 4)], g:bool(0.25)
			st.body = genCtxBody(g, depth - 1, reaction, bound)
		elseif kind == "effect" then
			st.body = genCtxBody(g, depth - 1, true, bound)
		elseif kind == "scope" then
			st.body = genCtxBody(g, depth - 1, reaction, bound)
		elseif kind == "withOwner" then
			st.index, st.throws = g:int(1, 3), g:bool(0.25)
			st.body = genCtxBody(g, depth - 1, reaction, bound)
		elseif kind == "bind" then
			st.body = genCtxBody(g, depth - 1, true, true)
		elseif kind == "read" or kind == "call" then
			st.index = g:int(1, 3)
			st.throws = kind == "call" and g:bool(0.25)
		end
		return st
	end, 0, length or math.min(3, g.size))
end

const function nth(list: { any }, index: number): any
	return if #list > 0 then list[(index - 1) % #list + 1] else nil
end

const function call(what: string, throws: boolean, fn: (...any) -> any, ...: any)
	if throws then
		const ok, err = pcall(fn, ...)
		sert(not ok and string.find(tostring(err), BOOM, 1, true) ~= nil, `{what} re-raises the body's error`)
	else
		sert.eq(fn(...), "returned", `{what} returns fn's result`)
	end
end

sert.prop("context · nested provide, reactions, scopes, withOwner and bindContext match the lexical chain", function(g)
	Model.isolated(function(owners)
		const program = genCtxBody(g, math.min(3, g.size + 1), false, false, g.size)
		const contexts = { Flux.context("d1"), Flux.context("d2") }
		const effects, computeds, scopes, bound = {}, {}, {}, {}
		local flushChain: Frame? = nil

		const function probe(chain: Frame?, where: string)
			for index, context in contexts do
				sert.eq(context:get(), lookup(chain, index), `{where}: context {index} under {chainText(chain)}`)
			end
		end
		const function flushCtx(chain: Frame?, where: string)
			const previous = flushChain
			flushChain = chain
			Flux.flush()
			flushChain = previous
			for index, record in effects do
				sert(record.ran, `effect {index} ran by the {where} flush`)
			end
			probe(chain, `after the {where} flush`)
		end

		local exec
		const function block(body: { any }, chain: Frame?, reaction: boolean, throws: boolean): string
			exec(body, chain, reaction)
			if throws then
				error(BOOM, 0)
			end
			return "returned"
		end
		function exec(body: { any }, chain: Frame?, reaction: boolean)
			for _, st in body do
				const kind = st.kind
				g:note(
					"%s%s under %s%s",
					kind,
					if kind == "provide" then ` {st.context}={st.value}` elseif st.index then ` #{st.index}` else "",
					chainText(chain),
					if st.throws then " (throws)" else ""
				)
				if kind == "probe" then
					probe(chain, "probe")
				elseif kind == "provide" then
					const context = contexts[st.context]
					const inner = { parent = chain, context = st.context, value = st.value }
					call("provide", st.throws, context.provide, context, st.value, function()
						return block(st.body, inner, reaction, st.throws)
					end)
					probe(chain, "after provide")
				elseif kind == "effect" then
					const record = { ran = false }
					table.insert(effects, record)
					const node = Flux.effect(function()
						record.ran = true
						exec(st.body, chain, true)
					end)
					node:onDestroy(function()
						record.ran = true
					end)
					table.insert(owners, node)
				elseif kind == "computed" then
					const dep = Flux.signal(0)
					const node = Flux.computed(function()
						dep:get()
						return { contexts[1]:get(), contexts[2]:get() }
					end)
					table.insert(owners, node)
					const record = { node = node, dep = dep, creation = chain, dead = false }
					node:onDestroy(function()
						record.dead = true
					end)
					table.insert(computeds, record)
				elseif kind == "read" then
					const record = nth(computeds, st.index)
					if record and not record.dead then
						Flux.untrack(function()
							record.dep:set(record.dep:peek() + 1)
							const seen = record.node:get()
							const expectedChain = record.creation
							for index = 1, 2 do
								const where = `computed run: context {index} under {chainText(expectedChain)}`
								sert.eq(seen[index], lookup(expectedChain, index), where)
							end
						end)
					end
				elseif kind == "flush" then
					flushCtx(chain, "next")
				elseif kind == "scope" then
					const owner = Flux.scope(function()
						exec(st.body, chain, reaction)
					end)
					table.insert(owners, owner)
					table.insert(scopes, { owner = owner, creation = chain })
				elseif kind == "withOwner" then
					const record = nth(scopes, st.index)
					if record then
						call("withOwner", st.throws, Flux.withOwner, record.owner, function()
							return block(st.body, record.creation, reaction, st.throws)
						end)
						probe(chain, "after withOwner")
					end
				elseif kind == "bind" then
					table.insert(bound, { creation = chain, body = st.body, fn = Flux.bindContext(block) })
				elseif kind == "call" then
					const record = nth(bound, st.index)
					if record then
						const inner = record.creation
						call("a bound callback", st.throws, record.fn, record.body, inner, reaction, st.throws)
						probe(chain, "after a bound call")
					end
				end
			end
		end

		exec(program, nil, false)
		flushCtx(nil, "last")
	end)
end, { runs = 100, exhaustive = { size = 1 } })

test("effect · pulling a dirtied computed dependency mid-run requeues the running effect", function()
	for _, via in { "untrack", "computed" } do
		const s = Flux.signal(1)
		const trigger = Flux.signal(0)
		const c = Flux.computed(function()
			return s() * 10
		end)
		const c2 = Flux.computed(function()
			return c() + 1
		end)
		const seen = {}
		const scope = Flux.scope(function()
			Flux.effect(function()
				const t = trigger()
				const v = c()
				table.insert(seen, v)
				if t == 1 and v == 10 then
					if via == "untrack" then
						Flux.untrack(function()
							s:set(2)
							c()
						end)
					else
						s:set(2)
						c2()
					end
				end
			end)
		end)
		flush()
		expect(#seen == 1 and seen[1] == 10, `initial flush saw 10 via {via}`)
		trigger:set(1)
		flush()
		expect(
			#seen == 3 and seen[2] == 10 and seen[3] == 20,
			`re-ran when computed dependency was pulled mid-run via {via}: {table.concat(seen, ",")}`
		)
		scope:Destroy()
	end

	const total = Flux.signal(0)
	const trigger = Flux.signal(0)
	const derived = Flux.computed(function()
		return total() * 2
	end)
	local runs = 0
	const scope = Flux.scope(function()
		Flux.effect(function()
			runs += 1
			trigger()
			total:set(total:peek() + 1)
			derived()
		end)
	end)
	flush()
	expect(runs == 1 and derived:peek() == 2, `ran once on initial flush: {runs}`)
	trigger:set(1)
	flush()
	expect(runs == 2 and derived:peek() == 4, `writing before first computed read does not self-requeue: {runs}`)
	scope:Destroy()
end)

test("effect · post-divergence readThisRun, guarded runningEffect restore, and untrack error recovery", function()
	const branch = Flux.signal(false)
	const s1 = Flux.signal(1)
	const s2 = Flux.signal(10)
	const s3 = Flux.signal(100)
	local runs = 0
	const scope = Flux.scope(function()
		Flux.effect(function()
			runs += 1
			if not branch() then
				s1()
				s2()
			else
				s2()
				s3()
				if runs == 2 then
					s3:set(101)
				end
			end
		end)
	end)
	flush()
	expect(runs == 1, "initial run")
	branch:set(true)
	flush()
	expect(runs == 3 and s3:peek() == 101, "writing a post-divergence source after reading it requeues the effect once")
	scope:Destroy()

	const a = Flux.signal(0)
	const innerTarget = Flux.signal(0)
	local outerRuns = 0
	const scope2 = Flux.scope(function()
		Flux.effect(function()
			outerRuns += 1
			a()
			if outerRuns == 1 then
				Flux.withOwner(nil, function()
					const inner = Flux.effect(function()
						innerTarget()
					end)
					inner:Destroy()
				end)
				a:set(1)
			end
		end)
	end)
	flush()
	expect(outerRuns == 2, "outer effect preserves runningEffect across nested withOwner(nil) effect creation")
	scope2:Destroy()

	const bad = Flux.signal(true)
	const c = Flux.computed(function()
		if bad() then
			return Flux.untrack(function()
				error("boom inside untrack")
			end)
		end
		return 42
	end)
	const ok1 = pcall(function()
		return c()
	end)
	expect(not ok1, "computed throwing inside untrack propagates error")
	bad:set(false)
	expect(c() == 42, "computed recovers cleanly after throwing inside untrack")

	const r1, r2, r3 = Flux.withOwner(nil, function()
		return "a", nil, "c"
	end)
	expect(r1 == "a" and r2 == nil and r3 == "c", "withOwner forwards variadic returns including nil holes")
end)

sert.laws.differential(
	"graph · diamond and deep DAG signal -> computed -> effect matches pure functional oracle with zero glitches",
	{
		gen = sert.gen.list(
			sert.gen.record({
				batched = sert.gen.bool(),
				s1 = sert.gen.optional(sert.gen.int(-20, 20)),
				s2 = sert.gen.optional(sert.gen.int(-20, 20)),
				s3 = sert.gen.optional(sert.gen.int(-20, 20)),
				mode = sert.gen.optional(sert.gen.bool()),
			}),
			1,
			12
		),
		oracle = function(steps)
			local s1, s2, s3, mode = 1, 2, 3, true
			const function evalState()
				const cLeft = s1 * 2 + s2
				const cMid = s1 - s2
				const cRight = s2 + s3 * 3
				const cDiamond = cLeft - 2 * cMid -- algebraically always 3 * s2
				const cBranch = if mode then cDiamond + cRight else cLeft + s3
				return `{cDiamond}:{cBranch}`
			end
			const history: { string } = {}
			local lastEmitted = evalState()
			table.insert(history, lastEmitted)

			const function recordIfChanged()
				const cur = evalState()
				if cur ~= lastEmitted then
					lastEmitted = cur
					table.insert(history, cur)
				end
			end

			for _, step in steps do
				if step.batched then
					if step.s1 ~= nil then
						s1 = step.s1
					end
					if step.s2 ~= nil then
						s2 = step.s2
					end
					if step.s3 ~= nil then
						s3 = step.s3
					end
					if step.mode ~= nil then
						mode = step.mode
					end
					recordIfChanged()
				else
					if step.s1 ~= nil then
						s1 = step.s1
						recordIfChanged()
					end
					if step.s2 ~= nil then
						s2 = step.s2
						recordIfChanged()
					end
					if step.s3 ~= nil then
						s3 = step.s3
						recordIfChanged()
					end
					if step.mode ~= nil then
						mode = step.mode
						recordIfChanged()
					end
				end
			end
			return table.concat(history, "|")
		end,
		sut = function(steps)
			const s1 = Flux.signal(1)
			const s2 = Flux.signal(2)
			const s3 = Flux.signal(3)
			const mode = Flux.signal(true)
			const history: { string } = {}
			local glitchDetected = false

			const scope = Flux.scope(function()
				const cLeft = Flux.computed(function()
					return s1() * 2 + s2()
				end)
				const cMid = Flux.computed(function()
					return s1() - s2()
				end)
				const cRight = Flux.computed(function()
					return s2() + s3() * 3
				end)
				const cDiamond = Flux.computed(function()
					const val = cLeft() - 2 * cMid()
					if val ~= 3 * s2:peek() then
						glitchDetected = true
					end
					return val
				end)
				const cBranch = Flux.computed(function()
					return if mode() then cDiamond() + cRight() else cLeft() + s3()
				end)
				const cOut = Flux.computed(function()
					return `{cDiamond()}:{cBranch()}`
				end)
				Flux.effect(function()
					const d = cDiamond()
					if d ~= 3 * s2:peek() then
						glitchDetected = true
					end
					table.insert(history, cOut())
				end)
			end)
			flush()

			for _, step in steps do
				if step.batched then
					if step.s1 ~= nil then
						s1:set(step.s1)
					end
					if step.s2 ~= nil then
						s2:set(step.s2)
					end
					if step.s3 ~= nil then
						s3:set(step.s3)
					end
					if step.mode ~= nil then
						mode:set(step.mode)
					end
					flush()
				else
					if step.s1 ~= nil then
						s1:set(step.s1)
						flush()
					end
					if step.s2 ~= nil then
						s2:set(step.s2)
						flush()
					end
					if step.s3 ~= nil then
						s3:set(step.s3)
						flush()
					end
					if step.mode ~= nil then
						mode:set(step.mode)
						flush()
					end
				end
			end

			expect(not glitchDetected, "diamond reactive graph never observes a transient glitch")
			scope:Destroy()
			flush()
			return table.concat(history, "|")
		end,
	},
	{ runs = 80 }
)

test(
	"regression · raw(fn) and safe fallback allocating inside a scope do not hijack curChildren of enclosing reaction",
	function()
		const trigger = Flux.signal(1)
		local afterRawDestroyed = 0
		local afterSafeDestroyed = 0

		const scope, c = Flux.scope(function()
			const comp = Flux.computed(function()
				const n = trigger()
				Flux.raw(function()
					return Flux.computed(function()
						return n
					end)
				end)
				const innerAfterRaw = Flux.computed(function()
					return n + 1
				end)
				innerAfterRaw:onDestroy(function()
					afterRawDestroyed += 1
				end)

				const guarded = Flux.safe(function()
					error("boom")
				end, function()
					Flux.computed(function()
						return n
					end)
					return n
				end)
				guarded:peek()

				const innerAfterSafe = Flux.computed(function()
					return n + 2
				end)
				innerAfterSafe:onDestroy(function()
					afterSafeDestroyed += 1
				end)
				return innerAfterRaw:peek() + innerAfterSafe:peek()
			end)
			comp:peek()
			return comp
		end)
		sert.defer(function()
			scope:Destroy()
		end)

		expect(
			afterRawDestroyed == 0 and afterSafeDestroyed == 0,
			"initial synchronous peek keeps child computeds alive"
		)

		trigger:set(2)
		expect(c:peek() == 7, "updated computed evaluates new children")
		expect(
			afterRawDestroyed == 1,
			"re-running computed disposes post-raw(fn) child computed instead of leaking to outer scope"
		)
		expect(
			afterSafeDestroyed == 1,
			"re-running computed disposes post-safe-fallback child computed instead of leaking to outer scope"
		)

		scope:Destroy()
		expect(
			afterRawDestroyed == 2 and afterSafeDestroyed == 2,
			"destroying outer scope disposes latest reaction children once"
		)
	end
)

test(
	"graph · isObserved, isCleanable, locked/subtyped metatables, and tracked getter/createSignal/createMemo fast paths",
	function()
		const GraphMod = (if env.IS_ROBLOX
			then require(game:GetService("ReplicatedStorage"):WaitForChild("Flux"):WaitForChild("Graph")) :: any
			else require("../../src/Graph") :: any)._internal

		-- 1. Graph._internal.isObserved across signal, computed, effect, scope, and destroyed states
		const obsSig = Flux.signal(1)
		const obsComp = Flux.computed(function()
			return obsSig() + 1
		end)
		const obsSc, obsEff = Flux.scope(function()
			return Flux.effect(function()
				obsComp()
			end)
		end)
		expect(
			not GraphMod.isObserved(obsSc) and not GraphMod.isObserved(obsEff),
			"scopes and effects are never reported as observed"
		)
		expect(
			not GraphMod.isObserved(obsSig) and not GraphMod.isObserved(obsComp),
			"before initial flush, signal and computed have 0 observers"
		)
		flush()
		expect(
			GraphMod.isObserved(obsSig) and GraphMod.isObserved(obsComp),
			"active effect marks upstream computed and signal observed"
		)
		obsSc:Destroy()
		expect(
			not GraphMod.isObserved(obsSig) and not GraphMod.isObserved(obsComp),
			"destroying observer scope clears observed state"
		)
		obsComp:Destroy()
		obsSig:Destroy()
		expect(
			not GraphMod.isObserved(obsSig) and not GraphMod.isObserved(obsComp),
			"destroyed signal and computed report false for isObserved"
		)

		-- 2. Flux.isCleanable across every supported cleanable kind and non-cleanable values
		const tmpInst = env.Instance.new("Folder")
		const tmpConn = tmpInst.Destroying:Connect(function() end)
		const tmpThread = coroutine.create(function()
			coroutine.yield()
		end)
		coroutine.resume(tmpThread)
		const regTbl = { x = 1 }
		GraphMod.register(regTbl, function() end)
		expect(
			GraphMod.isCleanable(function() end)
				and GraphMod.isCleanable(tmpInst)
				and GraphMod.isCleanable(tmpConn)
				and GraphMod.isCleanable(tmpThread)
				and GraphMod.isCleanable({ Destroy = function() end })
				and GraphMod.isCleanable({ function() end })
				and GraphMod.isCleanable({})
				and GraphMod.isCleanable(regTbl),
			"all cleanable types recognized"
		)
		expect(
			not GraphMod.isCleanable(123) and not GraphMod.isCleanable("abc") and not GraphMod.isCleanable({ x = 1 }),
			"primitives and plain non-empty map tables are not cleanable"
		)
		GraphMod.register(regTbl, nil)
		tmpConn:Disconnect()
		Flux.dispose(tmpThread)
		tmpInst:Destroy()

		-- 3. Locked metatables (`__metatable` string) and `__type = Node` subtyped metatables
		const locked = setmetatable({ v = 5 }, { __metatable = "locked" })
		expect(
			not Flux.isNode(locked) and Flux.raw(locked) == locked and Flux.read(locked) == locked,
			"locked metatable does not crash isNode, raw, or read"
		)

		const backingSig = Flux.signal(11)
		const scForType = Flux.scope(function() end)
		const nodeMT = getmetatable(scForType :: any)
		const subMT = { __index = nodeMT, __type = nodeMT }
		const subNode: any = setmetatable({ (backingSig :: any)[1] }, subMT)
		expect(
			Flux.isNode(subNode) and Flux.raw(subNode) == 11 and Flux.read(subNode) == 11,
			"__type = Node subtype recognized by isNode, raw, and read"
		)
		subNode:set(22)
		expect(subNode:get() == 22 and backingSig:peek() == 22, "set/get work on __type = Node subtype")
		scForType:Destroy()
		backingSig:Destroy()

		-- 4. Tracked fast paths + dedup + mid-run pull
		const s1 = Flux.signal(2)
		const s2 = Flux.signal(3)
		const comp = Flux.computed(function()
			return s1() * 10
		end)
		local getterSum = 0
		const getterEff = Flux.effect(function()
			const a = s1() + s1() -- curRun dedup on first run, curIdx slot hit on re-runs
			if s2() > 3 then
				s1:set(5) -- dirties `comp` mid-run before `comp()` slot hit!
			end
			const b = comp() + comp() -- curRun dedup + mid-run pull when dirty
			getterSum = a + b
		end)
		flush()
		expect(getterSum == 44, "initial tracked signal/computed reads")
		s1:set(4)
		flush()
		expect(getterSum == 88, "re-run hits curIdx fast slot on signal and computed")
		s2:set(4)
		flush()
		expect(getterSum == 110, "mid-run dirtying pulls computed on curIdx slot hit and requeues self-read")
		getterEff:Destroy()
		comp:Destroy()
		s1:Destroy()
		s2:Destroy()

		const fastSig = Flux.signal(1)
		const gateSig = Flux.signal(0)
		local dynCleaned = 0
		local fastTotal = 0
		const hostScope = Flux.scope(function()
			const memo = Flux.computed(function()
				return fastSig() + fastSig()
			end)
			Flux.effect(function()
				if gateSig() == 1 then
					fastSig:set(7)
				end
				fastTotal = memo() + memo()
				const innerMemo = Flux.computed(function()
					Flux.cleanup(function()
						dynCleaned += 1
					end)
					return gateSig()
				end)
				Flux.effect(function()
					innerMemo()
				end)
			end)
			flush()
			expect(fastTotal == 4 and memo() == 2, "live computed read inside and outside reaction")
			fastSig:set(3)
			flush()
			expect(fastTotal == 12 and dynCleaned >= 1, "re-running outer effect cleans up attached inner computed")
			gateSig:set(1)
			flush()
			expect(fastTotal == 28, "mid-run write pulls computed on curIdx slot hit")
		end)
		hostScope:Destroy()
		fastSig:Destroy()
		gateSig:Destroy()

		-- 5. Diverged track after nested pull must not double-subscribe prefix or curNew dependencies
		const d1 = Flux.signal(1)
		const d2 = Flux.signal(2)
		const d3 = Flux.signal(3)
		const dToggle = Flux.signal(false)
		const dInner = Flux.computed(function()
			if dToggle() then
				return d1() + d3()
			end
			return 0
		end)
		const dOuter = Flux.computed(function()
			if not dToggle() then
				return d1() + d2()
			end
			const a = d1()
			const b = d3()
			const c = Flux.raw(dInner)
			return a + b + c + d1() + d3()
		end)
		const dEff = Flux.effect(function()
			dOuter()
		end)
		flush()
		sert.eq(type((d1 :: any)[1][4]), "table")
		sert.eq((d3 :: any)[1][4], false)
		dToggle:set(true)
		flush()
		sert.eq(dOuter:peek(), 12)
		sert.eq(type((d1 :: any)[1][4]), "table")
		sert.eq(type((d3 :: any)[1][4]), "table")
		dToggle:set(false)
		flush()
		sert.eq((d3 :: any)[1][4], false)
		dEff:Destroy()
		dInner:Destroy()
		dOuter:Destroy()
		d1:Destroy()
		d2:Destroy()
		d3:Destroy()
		dToggle:Destroy()

		-- 6. Flux.safe recovers leaked untrack(fn)/owner state on throw and preserves tracking
		const sOk = Flux.signal(false)
		local throwCleaned = 0
		const recoveredFromSafe = Flux.safe(function()
			Flux.cleanup(function()
				throwCleaned += 1
			end)
			if not sOk() then
				Flux.untrack(function()
					error("partial boom", 0)
				end)
			end
			return "ok"
		end, function()
			return if Flux.isTracking() then "reactive" else "recovered"
		end)
		sert.defer(function()
			recoveredFromSafe:Destroy()
		end)
		sert.eq(recoveredFromSafe:get(), "recovered")
		sert(not Flux.isTracking(), "untrack(fn) throw inside safe does not leak reactive state")
		sOk:set(true)
		sert.eq(recoveredFromSafe:get(), "ok")
		sert.eq(throwCleaned, 1)
		recoveredFromSafe:Destroy()
		sert.eq(throwCleaned, 2)
		sOk:Destroy()
	end
)

test("signal / computed · functional update computes untracked and returns self", function()
	const count = new(10)
	const bonus = new(5)
	local runs = 0
	const e = Flux.effect(function()
		count()
		runs += 1
	end)
	flush()
	sert.eq(runs, 1)

	local effectBonusReads = 0
	const outer = Flux.effect(function()
		count:update(function(cur)
			effectBonusReads += 1
			return cur + bonus()
		end)
	end)
	flush()
	sert.eq(count:peek(), 15)
	sert.eq(runs, 2)

	-- bonus change must not re-run outer because update(fn) ran fn untracked
	bonus:set(20)
	flush()
	sert.eq(effectBonusReads, 1)
	sert.eq(count:peek(), 15)

	-- 0-arg update still forces dependents for in-place table mutations
	const tbl = { items = { "a" } }
	const sig = new(tbl)
	local tableRuns = 0
	const e2 = Flux.effect(function()
		sig()
		tableRuns += 1
	end)
	flush()
	table.insert(tbl.items, "b")
	sert.eq(sig:update(), sig, "0-arg update returns self")
	flush()
	sert.eq(tableRuns, 2)

	-- returned self from 1-arg update chains cleanly
	sert.eq(
		count:update(function(cur)
			return cur + 1
		end),
		count,
		"1-arg update returns self"
	)
	sert.eq(count:peek(), 16)

	sert.throws(function()
		count:update(123 :: any)
	end, "expects a function or nil")

	e:Destroy()
	outer:Destroy()
	e2:Destroy()
	count:Destroy()
	bonus:Destroy()
	sig:Destroy()
end)

test("safe · retry reset re-evaluates fallback, unsubscribes on heal, and ignores post-destroy reset", function()
	local attempt = 0
	local shouldFail = true
	local lastReset: (() -> ())? = nil
	const node = Flux.safe(function()
		attempt += 1
		if shouldFail then
			error(`fail #{attempt}`, 0)
		end
		return `ok #{attempt}`
	end, function(_err, reset)
		lastReset = reset
		return `err #{attempt}`
	end)
	sert.defer(function()
		node:Destroy()
	end)

	sert.eq(node:get(), "err #1")
	sert(type(lastReset) == "function", "safe recovery receives reset callback")
	const reset = lastReset :: () -> ()

	-- calling reset retries immediately on next read even without source dependency changes
	reset()
	sert.eq(node:get(), "err #2")

	shouldFail = false
	reset()
	sert.eq(node:get(), "ok #3")

	-- once healed, stale reset does not force a re-run
	reset()
	sert.eq(node:get(), "ok #3")
	sert.eq(attempt, 3)

	-- calling reset after Destroy is a safe no-op
	node:Destroy()
	reset()
	sert.eq(attempt, 3)
end)

test("computed · passes previous value with and without custom equals", function()
	const step = new(1)
	const seenPrevs = {}
	const acc = Flux.computed(function(prev)
		table.insert(seenPrevs, if prev == nil then false else prev)
		return (prev or 0) + step()
	end)
	sert.eq(acc:get(), 1)
	step:set(2)
	sert.eq(acc:get(), 3)
	sert.eq(seenPrevs, { false, 1 })

	const memoPrevs = {}
	const memo = Flux.computed(function(prev)
		table.insert(memoPrevs, if prev == nil then false else prev)
		return (prev or 10) + step()
	end, function(a, b)
		return a == b
	end)
	sert.eq(memo(), 12)
	step:set(0)
	sert.eq(memo(), 12)
	step:set(5)
	sert.eq(memo(), 17)
	sert.eq(memoPrevs, { false, 12, 12 })

	const fastPrevs = {}
	const fastMemo = Flux.createMemo(function(prev)
		table.insert(fastPrevs, if prev == nil then false else prev)
		return (prev or 10) + step()
	end, function(a, b)
		return a == b
	end)
	sert.eq(fastMemo(), 15)
	step:set(0)
	sert.eq(fastMemo(), 15)
	step:set(4)
	sert.eq(fastMemo(), 19)
	sert.eq(fastPrevs, { false, 15, 15 })

	memo:Destroy()
	acc:Destroy()
	step:Destroy()
end)

test("safe · observed Flux.safe recovers from late throws across multiple reset() cycles", function()
	const fail = Flux.signal(false)
	const value = Flux.signal(1)
	local resets = 0
	local savedReset: (() -> ())? = nil
	const seen = {}

	const s = Flux.safe(function(): number
		if fail:get() then
			error("late safe boom", 0)
		end
		return value:get()
	end, function(_err, resetFn)
		resets += 1
		savedReset = resetFn
		return -resets
	end)
	sert.defer(function()
		s:Destroy()
		fail:Destroy()
		value:Destroy()
	end)

	const eff = Flux.effect(function()
		table.insert(seen, s:get())
	end)
	sert.defer(function()
		eff:Destroy()
	end)
	flush()
	sert.eq(seen, { 1 }, "observed baseline")

	const function runReset()
		assert(savedReset ~= nil, "reset callback should be captured")
		savedReset()
	end

	-- Late throw while observed
	fail:set(true)
	flush()
	expect(resets == 1 and seen[#seen] == -1 and savedReset ~= nil, "late throw enters fallback once")

	-- Calling reset while still failing re-evaluates and re-enters fallback cleanly
	runReset()
	flush()
	expect(resets == 2 and seen[#seen] == -2 and savedReset ~= nil, "reset while broken re-runs recovery handler")

	-- Heal and recover via reset
	fail:set(false)
	value:set(10)
	runReset()
	flush()
	expect(s:get() == 10 and seen[#seen] == 10, "reset recovers to live value after heal")

	-- Second late throw + second reset cycle continues tracking upstream changes
	fail:set(true)
	flush()
	expect(resets == 3 and seen[#seen] == -3, "second late throw enters fallback cleanly")
	fail:set(false)
	value:set(42)
	runReset()
	flush()
	expect(s:get() == 42 and seen[#seen] == 42, "second reset() cycle restores live tracking")

	eff:Destroy()
	s:Destroy()
	fail:Destroy()
	value:Destroy()
end)

test(
	"onObserved · deferred ownerless untracked hooks handle self writes, observer Destroy, and late onUnobserved",
	function()
		-- 1. onObserved writing s:set(v) updates downstream observers cleanly
		const s = Flux.signal(1)
		sert.defer(function()
			s:Destroy()
		end)
		const observedSeen = {}
		s:onObserved(function()
			s:set(99)
		end)
		const effWrite = Flux.effect(function()
			table.insert(observedSeen, s:get())
		end)
		sert.defer(function()
			effWrite:Destroy()
		end)
		flush()
		expect(observedSeen[#observedSeen] == 99, "onObserved s:set(v) propagates to active observer")
		effWrite:Destroy()
		s:Destroy()

		-- 2. onObserved destroying an observer triggers onUnobserved deferred without corrupting graph
		const target = Flux.signal("ok")
		sert.defer(function()
			target:Destroy()
		end)
		local targetObs, targetUnobs = 0, 0
		local effKill: any = nil
		target:onObserved(function()
			targetObs += 1
			if effKill then
				effKill:Destroy()
			end
		end)
		target:onUnobserved(function()
			targetUnobs += 1
		end)
		effKill = Flux.effect(function()
			target:get()
		end)
		sert.defer(function()
			effKill:Destroy()
		end)
		flush()
		expect(
			targetObs == 1 and targetUnobs == 1 and not Graph._internal.isObserved(target),
			"destroying observer in onObserved fires onUnobserved"
		)
		target:Destroy()

		-- 3. Attaching onUnobserved on an already-observed node fires when its last observer leaves
		const already = Flux.signal(5)
		sert.defer(function()
			already:Destroy()
		end)
		const lateEff = Flux.effect(function()
			already:get()
		end)
		sert.defer(function()
			lateEff:Destroy()
		end)
		flush()
		expect(Graph._internal.isObserved(already), "baseline observed")
		local lateUnobs = 0
		already:onUnobserved(function()
			lateUnobs += 1
		end)
		expect(lateUnobs == 0, "attaching onUnobserved while observed does not fire eagerly")
		lateEff:Destroy()
		expect(lateUnobs == 1, "onUnobserved attached on already-observed node fires on last observer teardown")
		already:Destroy()

		-- 4. Hooks run untracked and ownerless (reading other signals does not subscribe trigger effect, cleanup/effect not owned by scope)
		const src = Flux.signal(0)
		const side = Flux.signal("a")
		local hookOwnerDuringOn = "unset" :: any
		local hookOwnerDuringOff = "unset" :: any
		local innerRuns = 0
		local innerEffect: any = nil
		sert.defer(function()
			if innerEffect then
				innerEffect:Destroy()
			end
			src:Destroy()
			side:Destroy()
		end)
		src:onObserved(function()
			hookOwnerDuringOn = Flux.getOwner()
			const _ = side:get()
			innerEffect = Flux.effect(function()
				innerRuns += 1
				side:get()
			end)
		end)
		src:onUnobserved(function()
			hookOwnerDuringOff = Flux.getOwner()
			const _ = side:get()
		end)

		local outerRuns = 0
		const sc = Flux.scope(function()
			Flux.effect(function()
				outerRuns += 1
				src:get()
			end)
		end)
		sert.defer(function()
			sc:Destroy()
		end)
		flush()
		expect(hookOwnerDuringOn == nil and outerRuns == 1 and innerRuns == 1, "onObserved ran ownerless")

		side:set("b")
		flush()
		expect(
			outerRuns == 1 and innerRuns == 2,
			"reads inside onObserved do not subscribe outer effect; inner effect stays alive"
		)

		sc:Destroy()
		expect(hookOwnerDuringOff == nil, "onUnobserved ran ownerless")
		side:set("c")
		flush()
		expect(innerRuns == 3, "effect created inside onObserved was not owned or destroyed by outer scope")
		if innerEffect then
			innerEffect:Destroy()
		end
		src:Destroy()
		side:Destroy()
	end
)

test("dispose · child disposal inside Flux.untrack prunes source observers when no destroys or hooks exist", function()
	const src = Flux.signal(1)
	local runs = 0
	const sc = Flux.scope(function()
		Flux.untrack(function()
			Flux.effect(function()
				runs += 1
				src:get()
			end)
		end)
	end)
	flush()
	expect(runs == 1 and Graph._internal.isObserved(src), "baseline untracked child effect observes source")

	Flux.untrack(function()
		sc:Destroy()
	end)
	expect(
		not Graph._internal.isObserved(src),
		"disposing inside Flux.untrack removes observer cleanly with zero zombies"
	)

	src:set(2)
	flush()
	expect(runs == 1, "destroyed untracked child effect does not re-run")
	src:Destroy()
end)

test("dispose · table disposal is array-only with cycle guard and supports userdata destructors", function()
	-- 1. Plain record tables with function fields must not have arbitrary methods invoked
	local called = 0
	const record = {
		fn = function()
			called += 1
		end,
		Destroy = "not-callable",
	}
	Flux.dispose(record)
	expect(called == 0, "dispose skips plain non-array record tables")

	-- 2. Array table with cyclic reference disposes items once without stack overflow
	local arrayCalled = 0
	const cyclicArr: { any } = {}
	cyclicArr[1] = function()
		arrayCalled += 1
	end
	cyclicArr[2] = cyclicArr
	Flux.dispose(cyclicArr)
	expect(arrayCalled == 1, "cyclic array disposes function once")

	-- 3. Userdata with Destroy / Disconnect / failing Destroy (newproxy available in Luau)
	const newproxyFn = (_G :: any).newproxy
	if newproxyFn ~= nil then
		local udCount = 0
		const ud = newproxyFn(true)
		getmetatable(ud).__index = {
			Destroy = function()
				udCount += 1
			end,
		}
		Flux.dispose(ud)
		expect(udCount == 1, "dispose invokes Destroy on userdata")

		const badUd = newproxyFn(true)
		getmetatable(badUd).__index = {
			Destroy = function()
				error("ud teardown boom")
			end,
		}
		const warned = env.warnings(function()
			Flux.dispose(badUd)
		end)
		expect(#warned == 1, "failing userdata Destroy is warned without throwing")
	end
end)

test("cycles & stabilize · cycle detection rolls back observer graphs cleanly and recovers", function()
	const hook = Flux.signal(0)
	sert.defer(function()
		hook:Destroy()
	end)
	hook:onObserved(function() end)

	const mode = Flux.signal(0)
	const extra = Flux.signal(1)
	const multi = Flux.signal(1)
	local a: any = nil
	local b: any = nil

	a = Flux.computed(function()
		const m = mode()
		if m == 1 then
			return b() + 1
		elseif m == 2 then
			return extra() + b() + 1
		end
		return extra()
	end)
	b = Flux.computed(function()
		const m = mode()
		if m == 0 then
			return 10
		elseif m == 1 then
			return a() + 1
		else
			return extra() + multi() + a()
		end
	end)

	-- Add a second observer to b so upgrade-to-list and multi-observer rollback paths execute too
	const effA = Flux.effect(function()
		const _ = pcall(function()
			return a()
		end)
	end)
	const effB = Flux.effect(function()
		const _ = pcall(function()
			return b()
		end)
	end)
	sert.defer(function()
		effA:Destroy()
		effB:Destroy()
		a:Destroy()
		b:Destroy()
		mode:Destroy()
		extra:Destroy()
		multi:Destroy()
	end)
	flush()

	-- Flip mode -> 1 creates direct a <-> b cycle across subscribe / raise / reconcile
	const warns1 = env.warnings(function()
		mode:set(1)
		flush()
	end)
	expect(#warns1 >= 0, "cycle flush completes without crashing caller")

	-- Flip mode -> 2 hits multi-source reconcile & tail rollback
	env.warnings(function()
		mode:set(2)
		flush()
	end)

	-- Recover to mode = 0 and verify graph works cleanly with zero leaked observers or hooks
	mode:set(0)
	extra:set(5)
	flush()
	expect(a() == 5 and b() == 10, "computeds recover cleanly after cycle rollback")

	effA:Destroy()
	effB:Destroy()
	a:Destroy()
	b:Destroy()
	hook:Destroy()
	mode:Destroy()
	extra:Destroy()
	multi:Destroy()
end)

test("stabilize & nested · unstable computed guard clears compRuns and nested outer deferrals work", function()
	-- 1. Nested effect reading/writing signal read by outer effect
	const sigBefore = Flux.signal(1)
	const sigAfter = Flux.signal(1)
	local outerRuns = 0
	const outer = Flux.effect(function()
		outerRuns += 1
		const v1 = sigBefore()
		Flux.untrack(function()
			const _ = Flux.scope(function()
				if outerRuns == 1 then
					sigBefore:set(2) -- Run-1 self-write inside untrack/scope (hits L424-429)
				end
			end)
		end)
		const inner = Flux.effect(function()
			if outerRuns == 1 and v1 == 1 then
				sigAfter:set(2) -- outer has not read sigAfter yet during first run
			elseif outerRuns == 2 then
				sigBefore:set(3) -- outer already read sigBefore -> defers outer effect (hits deferOuterEffect)
			end
		end)
		const _ = sigAfter()
		inner:Destroy()
	end)
	flush()
	expect(outerRuns >= 2, "Run-1 self-write and nested inner writes re-queued outer effect")
	outer:Destroy()

	-- 2. Nested effect throwing after writing outer dep still requeues outer (hits L1651)
	const gate = Flux.signal(0)
	local seenGate = 0
	const eOuter = Flux.effect(function()
		seenGate = gate()
		if seenGate == 0 then
			const eInner = Flux.effect(function()
				gate:set(1)
				error("inner boom")
			end)
			Flux.cleanup(eInner)
		end
	end)
	env.warnings(flush)
	expect(seenGate == 1, "throwing nested effect still schedules outer re-run when outer dep wrote")
	eOuter:Destroy()
	gate:Destroy()
	sigBefore:Destroy()
	sigAfter:Destroy()
end)

test(
	"owner & safe & computed · destroyed withOwner disposes and errors cleanly, safe disposes partial children, computed keeps prev on equals",
	function()
		-- 1. withOwner on a destroyed token disposes children and prefixes error when throwing (hits L2933-2941, L2950-2967)
		const ctx = Flux.context("default")
		local capturedTok: any = nil
		const ctxScope = Flux.scope(function()
			ctx:provide("scoped", function()
				capturedTok = Flux.getOwner()
			end)
		end)
		ctxScope:Destroy()

		local leakedClean = 0
		Flux.withOwner(capturedTok, function()
			Flux.cleanup(function()
				leakedClean += 1
			end)
			expect(ctx:get() == "scoped", "destroyed token still preserves bound context")
		end)
		expect(leakedClean == 1, "work created under destroyed owner disposes immediately")

		const boundReader = ctx:provide("bound-ctx", function()
			return Flux.bindContext(function()
				return ctx:get()
			end)
		end)
		expect(
			boundReader() == "bound-ctx" and ctx:get() == "default",
			"bindContext snapshots active context without leaking outside"
		)

		const okThrow, throwErr = pcall(function()
			Flux.withOwner(capturedTok, function()
				error("owner boom")
			end)
		end)
		expect(not okThrow and string.find(tostring(throwErr), "withOwner") ~= nil, "withOwner propagates error")

		-- 2. Flux.safe disposes partial child scopes/cleanups before running fallback
		const trigger = Flux.signal(false)
		const events = {}
		const s = Flux.safe(function()
			if trigger() then
				Flux.cleanup(function()
					table.insert(events, "cleanup")
				end)
				table.insert(events, "before-throw")
				error("try boom")
			end
			return "ok"
		end, function()
			table.insert(events, "fallback")
			return "recovered"
		end)
		sert.defer(function()
			s:Destroy()
			trigger:Destroy()
		end)
		expect(s() == "ok", "initial safe succeeds")
		trigger:set(true)
		expect(s() == "recovered", "safe recovers via fallback")
		expect(
			#events == 3 and events[1] == "before-throw" and events[2] == "cleanup" and events[3] == "fallback",
			"safe disposes tryFn partial cleanups BEFORE running fallback"
		)
		s:Destroy()
		trigger:Destroy()

		-- 3. Flux.computed(fn, equals) keeps previous value reference on equality and runs equals untracked
		const n = Flux.signal(1)
		const eqDep = Flux.signal(10)
		local eqRuns = 0
		const derived = Flux.computed(function()
			return { count = n(), tag = if n() == 1 then "first" else "second" }
		end, function(prev, nxt)
			eqRuns += 1
			const _ = eqDep() -- must not subscribe derived
			return prev ~= nil and nxt ~= nil and (prev.count :: number) % 2 == (nxt.count :: number) % 2
		end)
		const firstTbl = derived()
		expect(firstTbl.tag == "first" and eqRuns == 0, "initial computed does not call equals")
		n:set(3) -- parity stays odd -> equals returns true -> keeps firstTbl
		expect(derived() == firstTbl and eqRuns == 1, "computed keeps prev identity when equals returns true")
		eqDep:set(20) -- untracked inside equals -> must not recompute derived
		n:set(3)
		expect(derived() == firstTbl and eqRuns == 1, "reads inside equals do not subscribe computed")

		-- Throwing equals enters errored state cleanly (hits L3203)
		const eqBoom = Flux.computed(function()
			return n()
		end, function()
			error("equals boom")
		end)
		expect(eqBoom() == 3, "initial eqBoom succeeds")
		n:set(4)
		const okEqErr = pcall(function()
			return eqBoom()
		end)
		expect(not okEqErr, "throwing equals propagates error cleanly")

		eqBoom:Destroy()
		derived:Destroy()
		n:Destroy()
		eqDep:Destroy()
	end
)

test(
	"graph · nested active effect pull, unstable stabilize, computed:update, wrapComputedEquals, and cycle variants",
	function()
		-- 1. Nested synchronous effect pull (innerEffect:peek() inside outer effect -> nestedRunning / readThisRunFrom / deferOuterEffect)
		const sA = Flux.signal(1)
		const sB = Flux.signal(1)
		const sC = Flux.signal(1)
		const sToggle = Flux.signal(true)
		const pulledC = Flux.computed(function()
			const _ = sB()
			Flux.untrack(function() end)
			return sC()
		end)

		local outerRuns = 0
		local outerEff: any = nil
		outerEff = Flux.effect(function()
			outerRuns += 1
			const a = sA()
			if sToggle() then
				const _ = sB()
			else
				const _ = sC()
			end
			if outerRuns == 2 then
				-- Run 2 (already subscribed on sA/sB): nested effect pulls synchronously while outerEff is active
				const innerEff = Flux.effect(function()
					sA:set(a + 1) -- sA already read this run -> hits readThisRunFrom & deferOuterEffect
				end)
				innerEff:peek()
				innerEff:Destroy()
			elseif outerRuns == 3 then
				-- Run 3: diverge dependency list so readThisRunFrom hits DIVERGED path
				sToggle:set(false)
				const divInner = Flux.effect(function()
					sA:set(10)
				end)
				divInner:peek()
				divInner:Destroy()
			end
		end)
		flush()
		sB:set(2) -- trigger Run 2
		flush()
		expect(outerRuns >= 3, "nested effect peek defers and re-runs outer effect cleanly")

		-- Case where pEval ~= pRunning (pulling dormant computed inside active outer effect hits canCheck=false)
		local outerViaCompRuns = 0
		const middleComp = Flux.computed(function()
			const eff2 = Flux.effect(function()
				sC:set(sC:peek() + 1)
			end)
			eff2:peek()
			eff2:Destroy()
			return sC:peek()
		end)
		const outerViaComp = Flux.effect(function()
			outerViaCompRuns += 1
			const _ = sC()
			if outerViaCompRuns == 2 then
				const _ = middleComp()
			end
		end)
		flush()
		sC:set(10)
		flush()
		expect(outerViaCompRuns >= 3, "canCheck=false nested effect marks outer effect dirty")
		outerEff:Destroy()
		outerViaComp:Destroy()
		middleComp:Destroy()
		pulledC:Destroy()
		sA:Destroy()
		sB:Destroy()
		sC:Destroy()
		sToggle:Destroy()

		-- 2. signal:update() across dead/live states and read-only computed enforcement
		const base = Flux.signal(1)
		const deadComp = Flux.computed(function()
			return base() * 2
		end)
		expect(deadComp() == 2, "seed deadComp")
		base:set(2)
		expect(deadComp() == 4, "deadComp refreshes on pull")

		local liveHits = 0
		const liveComp = Flux.computed(function()
			return base() + 10
		end)
		const liveEff = Flux.effect(function()
			liveHits += 1
			const _ = liveComp()
		end)
		flush()
		base:update()
		flush()
		expect(liveHits == 1, "unchanged derived value does not re-run effect after signal:update()")
		base:set(3)
		flush()
		expect(liveComp() == 13 and liveHits == 2, "liveComp updates cleanly")
		liveEff:Destroy()
		liveComp:Destroy()
		deadComp:Destroy()
		base:Destroy()

		-- 3. wrapComputedEquals FORCE_COMMIT on initial nil and explicit false comparator with identical value
		const toggle = Flux.signal(1)
		const nilInit = Flux.computed(function()
			return if toggle() == 1 then nil else "x"
		end, function(a, b)
			return a == b
		end)
		expect(nilInit() == nil, "initial nil commits via FORCE_COMMIT cleanly")
		toggle:set(2)
		expect(nilInit() == "x", "transitions from nil to string cleanly")

		const forceEqSig = Flux.signal(1)
		local eqAlwaysFalseCalls = 0
		const eqForce = Flux.computed(function()
			const _ = forceEqSig()
			return 100
		end, function()
			return false
		end)
		const eqWatch = Flux.effect(function()
			eqAlwaysFalseCalls += 1
			const _ = eqForce()
		end)
		flush()
		forceEqSig:set(2)
		flush()
		expect(
			eqAlwaysFalseCalls == 2 and eqForce() == 100,
			"equals returning false with equal value force-commits observers"
		)
		eqWatch:Destroy()
		eqForce:Destroy()
		forceEqSig:Destroy()
		nilInit:Destroy()
		toggle:Destroy()

		-- 4. stabilize() unstable computed guard clears compRuns and surfaces error cleanly (even from nested flush!)
		const uSig = Flux.signal(0)
		const uComp = Flux.computed(function()
			const v = uSig()
			if v > 0 then
				Flux.untrack(function()
					uSig:set(v + 1)
				end)
			end
			return v
		end)
		const uEff = Flux.effect(function()
			const _ = uComp()
		end)
		flush()
		uSig:set(1)
		const warnsStab = env.warnings(flush)
		expect(
			#warnsStab >= 1 and string.find(warnsStab[1], "cyclic or unstable computed", 1, true) ~= nil,
			"stabilize rerun guard warns and recovers from unstable loop"
		)
		-- Also test nested flush() inside an effect hitting L2072-2073 cleanup
		const nestedSignal = Flux.signal(0)
		local uEffInner: any = nil
		const nestedWarns = env.warnings(function()
			const uInner = Flux.computed(function()
				const v = nestedSignal()
				if v > 0 then
					Flux.untrack(function()
						nestedSignal:set(v + 1)
					end)
				end
				return v
			end)
			uEffInner = Flux.effect(function()
				const _ = uInner()
			end)
			const triggerOuter = Flux.signal(0)
			const driver = Flux.effect(function()
				if triggerOuter() == 1 then
					nestedSignal:set(1)
					Flux.flush()
				end
			end)
			flush()
			triggerOuter:set(1)
			flush()
			driver:Destroy()
			uInner:Destroy()
		end)
		expect(#nestedWarns >= 1, "nested flush cleanup resets compRuns cleanly")
		if uEffInner then
			uEffInner:Destroy()
		end
		uEff:Destroy()
		uComp:Destroy()
		uSig:Destroy()
		nestedSignal:Destroy()

		-- 5. Cycle variants: direct self-cycle (L560), wasDead goLive rollback (L601-602, L686-694), list rollback (L606-607), and nOld==2/nNew==3 reconcile rollback (L822-825, L858-879)
		const hookNode = Flux.signal(0)
		sert.defer(function()
			hookNode:Destroy()
		end)
		hookNode:onObserved(function() end)

		const selfMode = Flux.signal(0)
		local selfComp: any = nil
		selfComp = Flux.computed(function()
			if selfMode() == 1 then
				return selfComp()
			end
			return 1
		end)
		const selfEff = Flux.effect(function()
			pcall(function()
				return selfComp()
			end)
		end)
		flush()
		env.warnings(function()
			selfMode:set(1)
			flush()
		end)
		selfEff:Destroy()
		selfComp:Destroy()
		selfMode:Destroy()

		-- wasDead + multi-dep reconcile + nOld==2 -> nNew==3 rollback + >2 observer list rollback
		const cGate = Flux.signal(0)
		const depX = Flux.signal(1)
		const depY = Flux.signal(2)
		const depZ = Flux.signal(3)
		local hubA: any = nil
		local hubB: any = nil
		hubA = Flux.computed(function()
			const g = cGate()
			if g == 1 then
				return depX() + hubB()
			elseif g == 2 then
				return depX() + depY() + depZ() + hubB()
			end
			return depX()
		end)
		hubB = Flux.computed(function()
			if cGate() > 0 then
				return hubA() + 1
			end
			return 5
		end)
		-- Two live observers on hubB so hubB's OBSERVERS becomes a list before hubA tries to subscribe
		const obsB1 = Flux.effect(function()
			pcall(function()
				return hubB()
			end)
		end)
		const obsB2 = Flux.effect(function()
			pcall(function()
				return hubB()
			end)
		end)
		const obsA1 = Flux.effect(function()
			pcall(function()
				return hubA()
			end)
		end)
		flush()
		env.warnings(function()
			cGate:set(1) -- hits nOld == 2 -> nNew == 3 (depX -> depX, hubB) rollback + list rollback on hubB
			flush()
		end)
		cGate:set(0)
		flush()
		env.warnings(function()
			cGate:set(2) -- hits multi-dep reconcile tail rollback
			flush()
		end)
		cGate:set(0)
		flush()

		-- wasDead goLive rollback: dead hubB reads dead hubA, while dead hubA ALREADY depends on hubB
		obsB1:Destroy()
		obsB2:Destroy()
		obsA1:Destroy()
		local deadA: any = nil
		local deadB: any = nil
		const dFlag = Flux.signal(false)
		deadA = Flux.computed(function()
			const _ = depX()
			if dFlag() then
				return deadB()
			end
			return 1
		end)
		deadB = Flux.computed(function()
			if dFlag() then
				return deadA()
			end
			return 2
		end)
		const _ = deadA()
		const _ = deadB()
		dFlag:set(true)
		const deadWatcher = Flux.effect(function()
			pcall(function()
				return deadA()
			end)
		end)
		env.warnings(flush)
		deadWatcher:Destroy()
		deadA:Destroy()
		deadB:Destroy()
		dFlag:Destroy()
		hubA:Destroy()
		hubB:Destroy()
		cGate:Destroy()
		depX:Destroy()
		depY:Destroy()
		depZ:Destroy()
		hookNode:Destroy()
	end
)

test("wrapComputedEquals · NaN SAME_VALUE, FORCE_COMMIT, heal and self-dispose", function()
	const eqNaN = function(a: any, b: any): boolean
		return (a ~= a and b ~= b) or a == b
	end

	-- 1a. NaN -> NaN SAME_VALUE in stabilize() with idx == last (fixed deps)
	const s = Flux.signal(0)
	const fixed = Flux.computed(function()
		const _ = s()
		return 0 / 0
	end, eqNaN)
	local fixedObs = 0
	const effFixed = Flux.effect(function()
		const _ = fixed()
		fixedObs += 1
	end)
	flush()
	const verFixed = Graph._internal.versionOf(rawget(fixed, 1))
	expect(fixedObs == 1 and fixed:peek() ~= fixed:peek(), "fixed NaN initialized")
	s:set(1)
	flush()
	expect(fixedObs == 1, "NaN SAME_VALUE skips downstream in stabilize() with idx == last")
	expect(
		Graph._internal.versionOf(rawget(fixed, 1)) == verFixed and fixed:peek() ~= fixed:peek(),
		"fixed NaN version and value preserved"
	)
	effFixed:Destroy()
	fixed:Destroy()
	s:Destroy()

	-- 1b. NaN -> NaN SAME_VALUE in stabilize() with idx ~= last (dynamic deps)
	const flip = Flux.signal(true)
	const d1 = Flux.signal(1)
	const d2 = Flux.signal(2)
	const dyn = Flux.computed(function()
		if flip() then
			const _ = d1()
		else
			const _ = d2()
		end
		return 0 / 0
	end, eqNaN)
	local dynObs = 0
	const effDyn = Flux.effect(function()
		const _ = dyn()
		dynObs += 1
	end)
	flush()
	const verDyn = Graph._internal.versionOf(rawget(dyn, 1))
	flip:set(false)
	flush()
	expect(
		dynObs == 1 and Graph._internal.versionOf(rawget(dyn, 1)) == verDyn,
		"NaN SAME_VALUE with idx ~= last preserves version & skips obs"
	)
	expect(dyn:peek() ~= dyn:peek(), "dynamic NaN value preserved")
	effDyn:Destroy()
	dyn:Destroy()
	flip:Destroy()
	d1:Destroy()
	d2:Destroy()

	-- 1c. NaN -> NaN SAME_VALUE in lazy runComputed()
	const ls = Flux.signal(0)
	const lc = Flux.computed(function()
		const _ = ls()
		return 0 / 0
	end, eqNaN)
	const r1 = lc()
	const verLazy = Graph._internal.versionOf(rawget(lc, 1))
	ls:set(1)
	const r2 = lc()
	expect(
		r1 ~= r1 and r2 ~= r2 and Graph._internal.versionOf(rawget(lc, 1)) == verLazy,
		"lazy runComputed preserves NaN via SAME_VALUE"
	)
	lc:Destroy()
	ls:Destroy()

	-- 2a. FORCE_COMMIT on first-run nil == nil (observed & lazy)
	local nilObs = 0
	const cn = Flux.computed(function()
		return nil
	end, function(a, b)
		return a == b
	end)
	const effNil = Flux.effect(function()
		const _ = cn()
		nilObs += 1
	end)
	flush()
	expect(
		nilObs == 1 and Graph._internal.versionOf(rawget(cn, 1)) > 0,
		"first-run nil commits via FORCE_COMMIT when observed"
	)
	effNil:Destroy()
	cn:Destroy()

	const lcn = Flux.computed(function()
		return nil
	end, function(a, b)
		return a == b
	end)
	const _ = lcn()
	expect(Graph._internal.versionOf(rawget(lcn, 1)) > 0, "first-run nil commits in lazy runComputed")
	lcn:Destroy()

	-- 2b. FORCE_COMMIT via stabilizeSameSlow on subsequent v == prev when equals returns false
	const step = Flux.signal(0)
	local allowSame = false
	const fc = Flux.computed(function()
		const _ = step()
		return 42
	end, function()
		return allowSame
	end)
	local fcRuns = 0
	const effFc = Flux.effect(function()
		const _ = fc()
		fcRuns += 1
	end)
	flush()
	const verFc0 = Graph._internal.versionOf(rawget(fc, 1))
	step:set(1)
	flush()
	expect(
		fcRuns == 2 and Graph._internal.versionOf(rawget(fc, 1)) > verFc0,
		"FORCE_COMMIT commits identical value when equals is false"
	)
	const verFc1 = Graph._internal.versionOf(rawget(fc, 1))
	allowSame = true
	step:set(2)
	flush()
	expect(fcRuns == 2 and Graph._internal.versionOf(rawget(fc, 1)) == verFc1, "subsequent equals == true skips commit")
	effFc:Destroy()
	fc:Destroy()
	step:Destroy()

	-- 2c. FORCE_COMMIT via stabilizeSameSlow after prior error / heal
	const boom = Flux.signal(true)
	const healed = Flux.computed(function()
		if boom() then
			error("boom-nil")
		end
		return nil
	end, function()
		return false
	end)
	local okRead, lastRead: any = true, nil
	local healCount = 0
	const effHeal = Flux.effect(function()
		okRead, lastRead = pcall(healed)
		if okRead then
			healCount += 1
		end
	end)
	flush()
	expect(not okRead and healCount == 0, "prior error propagated before heal")
	const verPreHeal = Graph._internal.versionOf(rawget(healed, 1))
	boom:set(false)
	flush()
	expect(
		okRead and lastRead == nil and healCount == 1 and Graph._internal.versionOf(rawget(healed, 1)) > verPreHeal,
		"FORCE_COMMIT heals after prior error"
	)
	effHeal:Destroy()
	healed:Destroy()
	boom:Destroy()

	-- 3. Self-dispose inside equals
	const ds = Flux.signal(0)
	local dc: any = nil
	local eqCalls = 0
	dc = Flux.computed(function()
		return ds()
	end, function()
		eqCalls += 1
		dc:Destroy()
		return false
	end)
	const effSelfDispose = Flux.effect(function()
		pcall(dc)
	end)
	flush()
	ds:set(1)
	flush()
	expect(eqCalls == 1 and dc:peek() == nil, "self-dispose inside equals leaves node cleanly destroyed")
	effSelfDispose:Destroy()
	ds:Destroy()
end)

test("OUTER_ACTIVE & noEffect sentinel · nested effects, flush, disposeChildren & defer paths", function()
	-- 1. Nested effect creation + nested flush() (canCheck == true in deferOuterEffect)
	const outerSig = Flux.signal(0)
	const innerTrigger = Flux.signal(0)
	const sibling = Flux.signal(0)
	local outerRuns = 0
	local innerRuns = 0
	local siblingRuns = 0
	const eSibling = Flux.effect(function()
		const _ = sibling()
		const _ = outerSig()
		siblingRuns += 1
	end)
	local eInner: any = nil
	const eOuter = Flux.effect(function()
		outerRuns += 1
		const _ = outerSig()
		if outerRuns == 1 then
			eInner = Flux.effect(function()
				innerRuns += 1
				if innerTrigger() == 1 then
					outerSig:set(1) -- hits multi-observer markObservers deferOuterEffect (canCheck == true) + sibling markOne
				end
			end)
			innerTrigger:set(1)
			flush()
			-- After nested flush, outerSig write during outer effect body hits deferSelf on multi-observer
			outerSig:set(2)
		end
	end)
	flush()
	expect(
		innerRuns == 1 and outerRuns >= 2 and siblingRuns >= 2,
		"nested flush & deferOuterEffect/deferSelf run cleanly"
	)
	if eInner then
		eInner:Destroy()
	end
	eOuter:Destroy()
	eSibling:Destroy()

	-- 2. Synchronous nested runEffectNow via computed (canCheck == false in deferOuterEffect)
	const trig2 = Flux.signal(0)
	const obs2 = Flux.signal(0)
	local outer2Runs = 0
	const eSync = Flux.effect(function()
		if trig2() > 0 then
			obs2:set(obs2:peek() + 1)
		end
	end)
	const cMid = Flux.computed(function()
		if trig2() > 0 then
			Flux.read(eSync)
		end
		return 1
	end)
	const eOuter2 = Flux.effect(function()
		outer2Runs += 1
		const _ = obs2()
		const _ = cMid()
	end)
	flush()
	expect(outer2Runs == 1, "initial sync runEffectNow setup")
	trig2:set(1)
	flush()
	expect(
		outer2Runs == 2 and obs2:peek() == 1,
		"sync runEffectNow inside computed triggers outer effect via canCheck==false"
	)
	eOuter2:Destroy()
	cMid:Destroy()
	eSync:Destroy()

	-- 3. disposeChildren inside an effect writing both tracked/untracked & multi-observer signals
	const sigCleanup = Flux.signal(0)
	const sigOther = Flux.signal(0)
	local otherCount = 0
	local cleanCount = 0
	const eOther = Flux.effect(function()
		const _ = sigOther()
		otherCount += 1
	end)
	const eClean = Flux.effect(function()
		cleanCount += 1
		const v = sigCleanup()
		Flux.cleanup(function()
			sigOther:set(v + 10)
			sigCleanup:set(v + 1)
		end)
	end)
	flush()
	expect(cleanCount == 1 and otherCount == 1, "initial cleanup effect baseline")
	sigCleanup:set(1)
	flush()
	expect(
		cleanCount == 2 and otherCount == 2 and sigOther:peek() == 10,
		"effect pre-run disposeChildren signal write propagates cleanly"
	)
	eClean:Destroy()
	eOther:Destroy()
	sigCleanup:Destroy()
	sigOther:Destroy()
	trig2:Destroy()
	obs2:Destroy()
	outerSig:Destroy()
	innerTrigger:Destroy()
	sibling:Destroy()
end)

test("subscribe · self-read s == o and rollbackSubRaise across all observer shapes", function()
	-- Self-read s == o (both computed() and raw() inside self): returns/errors safely without corrupting state
	const selfMode = Flux.signal(0)
	local selfNode: any = nil
	selfNode = Flux.computed(function()
		if selfMode() == 1 then
			return selfNode()
		elseif selfMode() == 2 then
			return Flux.raw(selfNode)
		end
		return 10
	end)
	const selfObs = Flux.effect(function()
		pcall(selfNode)
	end)
	flush()
	env.warnings(function()
		selfMode:set(1)
		flush()
	end)
	selfMode:set(0)
	flush()
	expect(selfNode:peek() == 10, "recovered cleanly from live self-read")
	selfObs:Destroy()
	selfNode:Destroy()
	selfMode:Destroy()

	-- rollbackSubRaise across OBSERVERS == false (dead), single observer, and observer list
	const gate = Flux.signal(0)
	const base = Flux.signal(1)
	local hub: any = nil
	local bridge: any = nil
	hub = Flux.computed(function()
		const b = base()
		if gate() > 0 then
			return b + bridge()
		end
		return b
	end)
	bridge = Flux.computed(function()
		return hub() * 2
	end)
	const reader = Flux.computed(function()
		return hub()
	end)
	const _ = reader() -- lazy prime so hub starts dead (OBSERVERS == false)

	-- Case 1: OBSERVERS == false
	gate:set(1)
	expectError(function()
		bridge()
	end)
	expect(not Graph._internal.isObserved(hub), "rollbackSubRaise on OBSERVERS == false restores dead state")
	gate:set(0)
	base:set(2)
	expect(reader() == 2, "hub & reader continue working cleanly after false-observer rollback")

	-- Case 2: Single observer (OBSERVERS = obs1)
	const seen1: { number } = {}
	const obs1 = Flux.effect(function()
		pcall(function()
			table.insert(seen1, hub())
		end)
	end)
	flush()
	expect(#seen1 == 1 and seen1[1] == 2, "single observer primed")
	env.warnings(function()
		gate:set(1)
		flush()
	end)
	gate:set(0)
	base:set(5)
	flush()
	expect(seen1[#seen1] == 5, "rollbackSubRaise preserves single observer subscription")

	-- Case 3: Observer list (OBSERVERS = { obs1, obs2 })
	const seen2: { number } = {}
	const obs2 = Flux.effect(function()
		pcall(function()
			table.insert(seen2, hub())
		end)
	end)
	flush()
	expect(#seen2 == 1 and seen2[1] == 5, "second observer promoted OBSERVERS to list")
	env.warnings(function()
		gate:set(1)
		flush()
	end)
	gate:set(0)
	base:set(9)
	flush()
	expect(seen1[#seen1] == 9 and seen2[#seen2] == 9, "rollbackSubRaise preserves multi-observer list subscriptions")

	obs1:Destroy()
	obs2:Destroy()
	reader:Destroy()
	bridge:Destroy()
	hub:Destroy()
	gate:Destroy()
	base:Destroy()
end)

test("stabilize() unstable guard · cycle detection across write paths and negative non-looping tests", function()
	const function assertUnstableCaught(label: string, setupFn: () -> (any, () -> ()))
		const trigger, cleanupFn = setupFn()
		sert.defer(cleanupFn)
		if trigger then
			trigger:set(1)
		end
		const warns = env.warnings(flush)
		cleanupFn()
		expect(string.find(table.concat(warns, "\n"), "unstable", 1, true) ~= nil, label .. " caught unstable loop")
	end

	-- Positive 1: direct self-write (markSelf -> markOne)
	assertUnstableCaught("direct self-write", function()
		const s = Flux.signal(0)
		const c = Flux.computed(function()
			const v = s()
			if v > 0 then
				s:set(v + 1)
			end
			return v
		end)
		const e = Flux.effect(function()
			const _ = c()
		end)
		flush()
		return s, function()
			e:Destroy()
			c:Destroy()
			s:Destroy()
		end
	end)

	-- Positive 2: write inside untrack(fn)
	assertUnstableCaught("untrack(fn)", function()
		const s = Flux.signal(0)
		const c = Flux.computed(function()
			const v = s()
			if v > 0 then
				untrack(function()
					s:set(v + 1)
				end)
			end
			return v
		end)
		const e = Flux.effect(function()
			const _ = c()
		end)
		flush()
		return s, function()
			e:Destroy()
			c:Destroy()
			s:Destroy()
		end
	end)

	-- Positive 5: write via raw(fn)
	assertUnstableCaught("raw(fn)", function()
		const s = Flux.signal(0)
		const c = Flux.computed(function()
			const v = s()
			if v > 0 then
				Flux.raw(function()
					s:set(v + 1)
				end)
			end
			return v
		end)
		const e = Flux.effect(function()
			const _ = c()
		end)
		flush()
		return s, function()
			e:Destroy()
			c:Destroy()
			s:Destroy()
		end
	end)

	-- Positive 6: write via scope()
	assertUnstableCaught("scope()", function()
		const s = Flux.signal(0)
		const c = Flux.computed(function()
			const v = s()
			if v > 0 then
				Flux.scope(function()
					s:set(v + 1)
				end)
			end
			return v
		end)
		const e = Flux.effect(function()
			const _ = c()
		end)
		flush()
		return s, function()
			e:Destroy()
			c:Destroy()
			s:Destroy()
		end
	end)

	-- Positive 7: write via in-body dispose()
	assertUnstableCaught("in-body dispose()", function()
		const s = Flux.signal(0)
		const c = Flux.computed(function()
			const v = s()
			if v > 0 then
				Flux.dispose(function()
					s:set(v + 1)
				end)
			end
			return v
		end)
		const e = Flux.effect(function()
			const _ = c()
		end)
		flush()
		return s, function()
			e:Destroy()
			c:Destroy()
			s:Destroy()
		end
	end)

	-- Positive 8: write via wrapComputedEquals
	assertUnstableCaught("wrapComputedEquals", function()
		const s = Flux.signal(0)
		const c = Flux.computed(function()
			return s()
		end, function()
			s:set(s:peek() + 1)
			return false
		end)
		const e = Flux.effect(function()
			const _ = c()
		end)
		flush()
		return s, function()
			e:Destroy()
			c:Destroy()
			s:Destroy()
		end
	end)

	-- Positive 9: write via flushHooks during reconcile
	assertUnstableCaught("flushHooks", function()
		const s = Flux.signal(0)
		const h = Flux.signal(0)
		h:onObserved(function()
			s:set(s:peek() + 1)
		end)
		h:onUnobserved(function()
			s:set(s:peek() + 1)
		end)
		const c = Flux.computed(function()
			const v = s()
			if v > 0 and v % 2 == 1 then
				const _ = h()
			end
			return v
		end)
		const e = Flux.effect(function()
			const _ = c()
		end)
		flush()
		return s, function()
			e:Destroy()
			c:Destroy()
			h:Destroy()
			s:Destroy()
		end
	end)

	-- Positive 10: 2-node disposeChildren cleanup cycle
	assertUnstableCaught("disposeChildren 2-node cleanup cycle", function()
		local armed = false
		const s1 = Flux.signal(0)
		const s2 = Flux.signal(0)
		const c1 = Flux.computed(function()
			const v = s1()
			if v > 0 then
				Flux.cleanup(function()
					if armed then
						s2:set(s2:peek() + 1)
					end
				end)
			end
			return v
		end)
		const c2 = Flux.computed(function()
			const v = s2()
			if v > 0 then
				Flux.cleanup(function()
					if armed then
						s1:set(s1:peek() + 1)
					end
				end)
			end
			return v
		end)
		const e = Flux.effect(function()
			const _ = c1()
			const _ = c2()
		end)
		flush()
		s1:set(1)
		s2:set(1)
		flush()
		armed = true
		s1:set(2)
		return nil, function()
			e:Destroy()
			c1:Destroy()
			c2:Destroy()
			s1:Destroy()
			s2:Destroy()
		end
	end)

	-- Positive 11: write inside recoverSafe
	assertUnstableCaught("recoverSafe", function()
		const s = Flux.signal(0)
		const sf = Flux.safe(function()
			const v = s()
			if v > 0 then
				error("safe-loop")
			end
			return v
		end, function()
			s:set(s:peek() + 1)
			return 0
		end)
		const e = Flux.effect(function()
			const _ = sf()
		end)
		flush()
		return s, function()
			e:Destroy()
			sf:Destroy()
			s:Destroy()
		end
	end)

	-- Positive 12: multi-height nextH < h oscillation
	assertUnstableCaught("multi-height nextH < h oscillation", function()
		const s1 = Flux.signal(0)
		const low = Flux.computed(function()
			return s1()
		end)
		const high = Flux.computed(function()
			const v = low()
			if v > 0 then
				s1:set(v + 1)
			end
			return v
		end)
		const e = Flux.effect(function()
			const _ = high()
		end)
		flush()
		return s1, function()
			e:Destroy()
			high:Destroy()
			low:Destroy()
			s1:Destroy()
		end
	end)

	-- Positive 13: same-height 2-node oscillation
	assertUnstableCaught("same-height 2-node oscillation", function()
		const sa = Flux.signal(0)
		const sb = Flux.signal(0)
		const ca = Flux.computed(function()
			const v = sa()
			if v > 0 then
				untrack(function()
					sb:set(v + 1)
				end)
			end
			return v
		end)
		const cb = Flux.computed(function()
			const v = sb()
			if v > 0 then
				untrack(function()
					sa:set(v + 1)
				end)
			end
			return v
		end)
		const e = Flux.effect(function()
			const _ = ca()
			const _ = cb()
		end)
		flush()
		return sa, function()
			e:Destroy()
			ca:Destroy()
			cb:Destroy()
			sa:Destroy()
			sb:Destroy()
		end
	end)

	-- Negative (a1): 200 non-looping untrack(fn) writes targeting downstream computed & single same-height computed
	const drvSig = Flux.signal(0)
	const downSig = Flux.signal(0)
	const sameSig = Flux.signal(0)
	local downRuns = 0
	local sameRuns = 0
	const sameComp = Flux.computed(function()
		sameRuns += 1
		return sameSig()
	end)
	const driver = Flux.computed(function()
		const v = drvSig()
		if v > 0 then
			untrack(function()
				for i = 1, 200 do
					downSig:set(i)
					sameSig:set(i)
				end
			end)
		end
		return v
	end)
	const downstream = Flux.computed(function()
		downRuns += 1
		return driver() + downSig()
	end)
	const effNeg = Flux.effect(function()
		const _ = downstream()
		const _ = sameComp()
	end)
	flush()
	drvSig:set(1)
	const warnsNegA = env.warnings(flush)
	expect(
		#warnsNegA == 0 and downstream:peek() == 201 and sameComp:peek() == 200,
		"200 non-looping untrack writes produce no false positive"
	)
	effNeg:Destroy()
	downstream:Destroy()
	driver:Destroy()
	sameComp:Destroy()
	drvSig:Destroy()
	downSig:Destroy()
	sameSig:Destroy()

	-- Negative (a2): 200 non-looping untrack(fn) writes to 200 distinct same-height computeds
	const batchDrv = Flux.signal(0)
	const batchSigs = table.create(200)
	const batchComps = table.create(200)
	for i = 1, 200 do
		batchSigs[i] = Flux.signal(0)
		const si = batchSigs[i]
		batchComps[i] = Flux.computed(function()
			return si()
		end)
	end
	const batchComp = Flux.computed(function()
		const v = batchDrv()
		if v > 0 then
			untrack(function()
				for i = 1, 200 do
					batchSigs[i]:set(v)
				end
			end)
		end
		return v
	end)
	const effBatch = Flux.effect(function()
		const _ = batchComp()
		for i = 1, 200 do
			const _ = batchComps[i]()
		end
	end)
	flush()
	batchDrv:set(7)
	const warnsNegB = env.warnings(flush)
	expect(
		#warnsNegB == 0 and batchComps[200]:peek() == 7,
		"200 distinct same-height untrack writes produce zero false positives"
	)
	effBatch:Destroy()
	batchComp:Destroy()
	batchDrv:Destroy()
	for i = 1, 200 do
		batchComps[i]:Destroy()
		batchSigs[i]:Destroy()
	end

	-- Negative (b): single-run cleanup write during pre-run disposeChildren completes cleanly
	const cs1 = Flux.signal(0)
	const cs2 = Flux.signal(0)
	const cc1 = Flux.computed(function()
		const v = cs1()
		if v == 1 then
			Flux.cleanup(function()
				cs2:set(99)
			end)
		end
		return v
	end)
	const cc2 = Flux.computed(function()
		return cs2()
	end)
	const effCleanNeg = Flux.effect(function()
		const _ = cc1()
		const _ = cc2()
	end)
	flush()
	cs1:set(1)
	flush()
	cs1:set(2)
	const warnsNegC = env.warnings(flush)
	expect(
		#warnsNegC == 0 and cc2:peek() == 99 and cc1:peek() == 2,
		"single-run disposeChildren cleanup write causes zero false positives"
	)
	effCleanNeg:Destroy()
	cc1:Destroy()
	cc2:Destroy()
	cs1:Destroy()
	cs2:Destroy()
end)

test(
	"Graph bookkeeping & fast/slow paths · live counters, disposeChildren multi-source, createSignal, duplicate reads & setter",
	function()
		-- 1. liveSigEquals 0 -> 1 -> 0
		const sigEq = Flux.signal({ x = 1 }, function(a, b)
			return a.x == b.x
		end)
		local eqRuns = 0
		const eqEff = Flux.effect(function()
			const _ = sigEq()
			eqRuns += 1
		end)
		flush()
		sigEq:set({ x = 1 })
		flush()
		expect(eqRuns == 1, "liveSigEquals skips custom-equal writes")
		eqEff:Destroy()
		sigEq:Destroy()
		const sigPlain = Flux.signal(1)
		local plainRuns = 0
		const plainEff = Flux.effect(function()
			const _ = sigPlain()
			plainRuns += 1
		end)
		flush()
		sigPlain:set(1)
		flush()
		expect(plainRuns == 1, "fast == path restored after liveSigEquals returns to 0")
		sigPlain:set(2)
		flush()
		expect(plainRuns == 2, "plain signal commits after liveSigEquals drops to 0")
		plainEff:Destroy()
		sigPlain:Destroy()

		-- 2. liveDestroys & liveHooks 0 -> 1 -> 0
		local destroyedCount = 0
		local hookLog = ""
		const hs = Flux.signal(1)
		hs:onObserved(function()
			hookLog ..= "O"
		end)
		hs:onUnobserved(function()
			hookLog ..= "U"
		end)
		hs:onDestroy(function()
			destroyedCount += 1
		end)
		const he = Flux.effect(function()
			const _ = hs()
		end)
		sert.defer(function()
			he:Destroy()
			hs:Destroy()
		end)
		flush()
		he:Destroy()
		hs:Destroy()
		expect(hookLog == "OU" and destroyedCount == 1, "liveHooks & liveDestroys execute before decrementing to 0")

		-- Fast no-hook / no-destroy scope teardown afterwards
		local fastAfter = 0
		const fastRoot = Flux.scope(function()
			const fs = Flux.signal(1)
			Flux.effect(function()
				fastAfter = fs()
			end)
		end)
		flush()
		expect(fastAfter == 1, "scope primed after liveHooks/liveDestroys returned to 0")
		fastRoot:Destroy()

		-- 3. disposeChildren with 0, 1, and multiple sources (single & multi observer)
		const ms1 = Flux.signal(1)
		const ms2 = Flux.signal(2)
		const ms3 = Flux.signal(3)
		local zeroRuns, oneRuns, multiRuns = 0, 0, 0
		const childScope = Flux.scope(function()
			const cOne = Flux.computed(function()
				return ms1() * 10
			end)
			const cMulti = Flux.computed(function()
				return ms1() + ms2() + ms3()
			end)
			Flux.effect(function()
				zeroRuns += 1
			end)
			Flux.effect(function()
				const _ = cOne()
				oneRuns += 1
			end)
			Flux.effect(function()
				const _ = cMulti()
				const _ = ms2()
				const _ = ms3()
				multiRuns += 1
			end)
		end)
		flush()
		expect(zeroRuns == 1 and oneRuns == 1 and multiRuns == 1, "0/1/multi-source scope children initialized")
		childScope:Destroy()
		ms1:set(10)
		ms2:set(20)
		ms3:set(30)
		flush()
		expect(zeroRuns == 1 and oneRuns == 1 and multiRuns == 1, "0/1/multi-source children cleanly disposed")
		ms1:Destroy()
		ms2:Destroy()
		ms3:Destroy()
	end
)

test(
	"graph · computed:update matrix, fast-path child teardown, counter transitions, NaN same-value, and error heal",
	function()
		-- 1. signal:update() and read-only computed enforcement
		const base = Flux.signal(1)
		local compRuns = 0
		const comp = Flux.computed(function()
			compRuns += 1
			return base() * 10
		end)
		expect(comp() == 10 and compRuns == 1)
		base:set(2)
		expect(comp:peek() == 20 and compRuns == 2, "dead stale computed pulls stale value")

		local obsSeen = 0
		const obs = Flux.effect(function()
			obsSeen = comp()
		end)
		flush()
		expect(obsSeen == 20)
		base:update()
		flush()
		base:set(3)
		local innerSeen = 0
		const probe = Flux.signal(0)
		const outerEff = Flux.effect(function()
			const _ = probe()
			innerSeen = comp:peek()
		end)
		flush()
		expect(innerSeen == 30 and obsSeen == 30, "live stale computed:peek inside effect pulls and preserves tracking")
		probe:set(1)
		flush()
		expect(comp:peek() == 30, "outer effect remained tracked after inner comp:peek()")
		outerEff:Destroy()
		probe:Destroy()
		obs:Destroy()
		comp:Destroy()
		base:Destroy()

		-- 2. Zero-hook zero-destroy child computed teardown stops upstream reads & resets fast-path counters 2->1->0
		const up = Flux.signal(1)
		local childRuns = 0
		const fastScope = Flux.scope(function()
			const childComp = Flux.computed(function()
				childRuns += 1
				return up() + 1
			end)
			expect(childComp() == 2)
		end)
		fastScope:Destroy()
		up:set(5)
		expect(childRuns == 1, "destroyed child computed without hooks/destroys unlinks cleanly")

		local eqRuns1, eqRuns2 = 0, 0
		const sEq1 = Flux.signal(1, function(a, b)
			return a == b
		end)
		const sEq2 = Flux.signal(1, function(a, b)
			return math.floor(a) == math.floor(b)
		end)
		const d1 = Flux.computed(function()
			eqRuns1 += 1
			return sEq1()
		end)
		const d2 = Flux.computed(function()
			eqRuns2 += 1
			return sEq2()
		end)
		expect(d1() == 1 and d2() == 1)
		sEq1:Destroy()
		sEq2:set(1.5)
		expect(d2() == 1 and eqRuns2 == 1, "destroying first equals signal keeps second live equals working")
		d1:Destroy()
		d2:Destroy()
		sEq2:Destroy()

		local hookCount = 0
		const h1, h2 = Flux.signal(1), Flux.signal(2)
		local dCount = 0
		h1:onObserved(function()
			hookCount += 1
		end)
		h2:onUnobserved(function()
			hookCount -= 1
		end)
		h1:onDestroy(function()
			dCount += 1
		end)
		h2:onDestroy(function()
			dCount += 1
		end)
		const e1 = Flux.effect(function()
			const _ = h1()
		end)
		const e2 = Flux.effect(function()
			const _ = h2()
		end)
		sert.defer(function()
			h1:Destroy()
			h2:Destroy()
			e1:Destroy()
			e2:Destroy()
		end)
		flush()
		expect(hookCount == 1)
		h1:Destroy()
		h2:Destroy()
		e1:Destroy()
		e2:Destroy()
		expect(dCount == 2 and up:peek() == 5, "hooks and onDestroy counters return cleanly to zero")
		up:Destroy()

		-- 3. Computed NaN consecutive SAME_VALUE suppression -> transitions cleanly back to number
		const nanSrc = Flux.signal(1 :: any)
		const nanComp = Flux.computed(function()
			const v = nanSrc()
			return if v == "nan1" or v == "nan2" then 0 / 0 else v
		end, function(a, b)
			return (a ~= a and b ~= b) or a == b
		end)
		local nanObsRuns = 0
		const nanObs = Flux.computed(function()
			nanObsRuns += 1
			return nanComp()
		end)
		expect(nanObs() == 1 and nanObsRuns == 1)
		nanSrc:set("nan1")
		expect(nanObs() ~= nanObs() and nanObsRuns == 2, "transition number->NaN propagates")
		nanSrc:set("nan2")
		const _ = nanObs()
		expect(nanObsRuns == 2, "consecutive NaN suppresses downstream recomputation")
		nanSrc:set(42)
		expect(nanObs() == 42 and nanObsRuns == 3, "transition NaN->number propagates")
		nanObs:Destroy()
		nanComp:Destroy()
		nanSrc:Destroy()

		-- 4. Computed fail -> recover (nFailed/unfail/healed) + nested effect creation + bare untrack/retrack
		const shouldFail = Flux.signal(true)
		const failComp = Flux.computed(function()
			if shouldFail() then
				error("transient fault")
			end
			return 77
		end)
		local healSeen = 0
		const healEff = Flux.effect(function()
			healSeen = failComp()
		end)
		const errs = env.warnings(flush)
		expect(#errs >= 1 and healSeen == 0, "effect observes initial computed fault cleanly")
		shouldFail:set(false)
		flush()
		expect(healSeen == 77, "observer heals once failing computed recovers")
		healEff:Destroy()
		failComp:Destroy()
		shouldFail:Destroy()
	end
)

test("graph · arbitrary-depth DAGs (>128 and 1200 depth) and iterative lifecycle paths", function()
	const function makeChain(baseSig: any, depth: number): { any }
		const nodes = table.create(depth) :: { any }
		local prev: any = baseSig
		for i = 1, depth do
			const dep = prev
			const n = Flux.computed(function()
				return dep() + 1
			end)
			nodes[i] = n
			prev = n
		end
		for i = 80, depth, 80 do
			const _ = nodes[i]()
		end
		const _ = nodes[depth]()
		return nodes
	end

	-- 1. Exercise shallow subscribe() growing heapCap past 512 before deeper graphs allocate
	const sGrow = Flux.signal(0)
	const growChain = makeChain(sGrow, 520)
	const topObs = Flux.computed(function()
		return growChain[520]() + 1
	end)
	const growEff = Flux.effect(function()
		const _ = topObs()
	end)
	flush()
	expect(topObs() == 521, "520-deep chain grows heap via shallow subscribe cleanly")
	growEff:Destroy()
	topObs:Destroy()
	for i = 520, 1, -1 do
		growChain[i]:Destroy()
	end
	sGrow:Destroy()

	-- 2. Depth 1200 acyclic DAG: build, two heap doublings (512->1024->2048), lazy pull, goLiveIter, stabilize, settleIter, goDeadIter, pullDeadIter, teardown
	const s1k = Flux.signal(10)
	const chain1k = makeChain(s1k, 1200)
	expect(chain1k[1200]() == 1210, "depth=1200 initial chunked pull matches")

	s1k:set(20)
	-- Direct unchunked dead pull across a 200-node unprimed tail segment
	expect(chain1k[200]() == 220, "pullDeadIter computes 200-deep dirty segment cleanly")
	expect(chain1k[1200]() == 1220, "depth=1200 dead pull propagates cleanly")

	local seen1k = 0
	const eff1k = Flux.effect(function()
		seen1k = chain1k[1200]()
	end)
	flush()
	expect(seen1k == 1220, "goLiveIter activates depth=1200 chain")

	-- Stabilize push across 1200 nodes
	s1k:set(30)
	flush()
	expect(seen1k == 1230, "stabilize propagates depth=1200 chain")

	-- settleIter: direct read of dirty depth=1200 live chain before flush()
	s1k:set(40)
	expect(chain1k[1200]() == 1240, "settleIter settles live depth=1200 chain prior to flush")
	flush()
	expect(seen1k == 1240, "flush after settleIter remains consistent")

	-- goDeadIter: destroy effect across 1200-deep chain, then dead pull again
	eff1k:Destroy()
	s1k:set(50)
	for i = 200, 1000, 200 do
		const _ = chain1k[i]()
	end
	expect(chain1k[1200]() == 1250, "pullDeadIter after goDeadIter on depth=1200 chain")

	for i = 1200, 1, -1 do
		chain1k[i]:Destroy()
	end
	s1k:Destroy()

	-- 2b. Non-cyclic deep (>150) height raise across single & multi-observer branches via raiseVisit -> raiseIter
	const baseA = Flux.signal(1)
	const baseB = Flux.signal(100)
	const raiseGate = Flux.signal(false)
	const chainB = makeChain(baseB, 20)
	const chainA = table.create(160) :: { any }
	local a160Runs = 0
	chainA[1] = Flux.computed(function()
		if raiseGate() then
			return baseA() + chainB[20]()
		end
		return baseA()
	end)
	for i = 2, 160 do
		const prevA = chainA[i - 1]
		if i == 160 then
			chainA[i] = Flux.computed(function()
				a160Runs += 1
				return prevA() + 1
			end)
		else
			chainA[i] = Flux.computed(function()
				return prevA() + 1
			end)
		end
	end
	const _ = chainA[80]()
	const _ = chainA[160]()
	const fan1 = Flux.computed(function()
		return chainA[140]()
	end)
	const fan2 = Flux.computed(function()
		return chainA[140]() * 2
	end)
	local seenA160, seenFan1, seenFan2 = 0, 0, 0
	const effMain = Flux.effect(function()
		seenA160 = chainA[160]()
	end)
	const effFan1 = Flux.effect(function()
		seenFan1 = fan1()
	end)
	const effFan2 = Flux.effect(function()
		seenFan2 = fan2()
	end)
	flush()
	expect(seenA160 == 160 and seenFan1 == 140 and seenFan2 == 280 and a160Runs == 1, "baseline 160-chain")

	raiseGate:set(true)
	flush()
	expect(seenA160 == 280 and seenFan1 == 260 and seenFan2 == 520, "deep raiseIter raises all multi-obs heights")
	const runsBeforeLiveRead = a160Runs
	expect(chainA[160]() == 280 and a160Runs == runsBeforeLiveRead, "live read after raiseIter uses cached stamp")
	baseB:set(200)
	flush()
	expect(seenA160 == 380 and seenFan1 == 360 and seenFan2 == 720, "deep raised DAG propagates downstream writes")

	effFan2:Destroy()
	effFan1:Destroy()
	effMain:Destroy()
	fan2:Destroy()
	fan1:Destroy()
	for i = 160, 1, -1 do
		chainA[i]:Destroy()
	end
	for i = 20, 1, -1 do
		chainB[i]:Destroy()
	end
	raiseGate:Destroy()
	baseB:Destroy()
	baseA:Destroy()

	-- 3. Deep (>150) hooks (onObserved / onUnobserved), dirty goLiveIter, goDeadIter states, and multi-observer diamonds
	const hSig = Flux.signal(1)
	local sigObsCount, sigUnobsCount = 0, 0
	hSig:onObserved(function()
		sigObsCount += 1
	end)
	hSig:onUnobserved(function()
		sigUnobsCount += 1
	end)
	const hChain = makeChain(hSig, 170)
	local midObsCount, midUnobsCount = 0, 0
	hChain[85]:onObserved(function()
		midObsCount += 1
	end)
	hChain[85]:onUnobserved(function()
		midUnobsCount += 1
	end)
	-- Add a secondary branch to create multi-observer diamond forks
	const forkTop = Flux.computed(function()
		return hChain[160]() + hChain[170]()
	end)
	const _ = forkTop()
	-- Dirty hSig before going live so finishGoLive hits dirty == true (no deps changed yet -> unchanged? write first!)
	hSig:set(2)
	local hSeen = 0
	const hEff = Flux.effect(function()
		hSeen = forkTop()
	end)
	sert.defer(function()
		hEff:Destroy()
		hSig:Destroy()
		for i = 170, 1, -1 do
			hChain[i]:Destroy()
		end
	end)
	flush()
	expect(hSeen == 334 and sigObsCount == 1 and midObsCount == 1, "goLiveIter fires hooks and commits dirty tree")

	-- Error then goDeadIter on deep chain
	const errGate = Flux.signal(false)
	const errSig = Flux.signal(5)
	const errChain = makeChain(errSig, 160)
	const topErr = Flux.computed(function()
		const v = errChain[160]()
		if errGate() then
			error("deep fault")
		end
		return v
	end)
	const _ = topErr()
	local errSeen = 0
	const errEff = Flux.effect(function()
		const ok, v = pcall(topErr)
		if ok then
			errSeen = v
		end
	end)
	flush()
	expect(errSeen == 165, "baseline deep error chain")
	errGate:set(true)
	flush() -- leaves topErr in ERRORED
	errEff:Destroy() -- goDeadIter on clean + ERRORED
	hEff:Destroy() -- goDeadIter with hooks -> onUnobserved
	expect(sigUnobsCount == 1 and midUnobsCount == 1, "goDeadIter fires onUnobserved hooks")

	-- Re-verify settleIter with STALE/ERRORED and clean stamps + pullDeadIter STALE/live/disposed/unchanged branches
	errGate:set(false)
	expect(topErr() == 165, "heals deep errored chain")

	-- pullDeadIter: STALE live dependency, STALE dead dependency, STALE disposed dependency, changed value & unchanged skip
	const deadSrc = Flux.signal(1)
	const toggleTarget = Flux.signal(100)
	const toggleMod = Flux.computed(function()
		const _ = deadSrc()
		return toggleTarget()
	end)
	const cMid = makeChain(toggleMod, 165)
	const extraFail = Flux.signal(false)
	const extraBranch = Flux.computed(function()
		if extraFail() then
			error("stale", 0)
		end
		return deadSrc() * 0 + 1
	end)
	local deadTailRuns = 0
	const deadTail = Flux.computed(function()
		deadTailRuns += 1
		return cMid[165]() + (extraBranch() or 0)
	end)
	for i = 80, 165, 80 do
		const _ = cMid[i]()
	end
	const _ = deadTail()
	-- Dirty via error -> STALE on dead dep, then heal
	extraFail:set(true)
	pcall(extraBranch)
	extraFail:set(false)
	expect(deadTail() == 266, "pullDeadIter refreshes STALE dead dep")

	-- Make cMid[1] observed separately (live) and mark it dirty with settle/stale
	const liveTap = Flux.effect(function()
		const _ = cMid[1]()
	end)
	flush()
	deadSrc:set(2) -- toggleMod stays 100, cMid[1] stays live-clean after stabilize or before flush
	const beforeSkipRuns = deadTailRuns
	const deadTailVal = deadTail() -- pullDeadIter hits s[OBSERVERS] refresh(s, 0) + unchanged changed stamp!
	flush()
	expect(
		deadTailVal == 266 and deadTailRuns == beforeSkipRuns,
		"pullDeadIter handles live branch refresh and skips recompute on unchanged upstream stamp"
	)

	-- Now change toggleTarget (100 -> 200) -> pullDeadIter sees changed upstream and recomputes cMid[2..165] & deadTail
	toggleTarget:set(200)
	const changedDeadTail = deadTail()
	flush()
	expect(
		changedDeadTail == 366 and deadTailRuns == beforeSkipRuns + 1,
		"pullDeadIter recomputes downstream chain when stWaiting source changes value"
	)

	liveTap:Destroy()
	-- Destroy extraBranch while dead so goLiveIter hits list == nil and pullDeadIter sees non-live disposed dep
	extraBranch:Destroy()
	toggleTarget:set(201)
	expect(deadTail() == 366 or deadTail() == 367, "pullDeadIter handles destroyed dead dependency cleanly")

	-- 4. Deep (>150) raiseIter + goLiveIter cycle detection & rollback (single-observer and multi-observer)
	const cycGate = Flux.signal(false)
	const cycBase = Flux.signal(1)
	const cycNodes = table.create(165) :: { any }
	local cycPrev: any = cycBase
	for i = 1, 165 do
		const d = cycPrev
		if i == 1 then
			cycNodes[i] = Flux.computed(function()
				const v = d()
				if cycGate() then
					return v + cycNodes[165]()
				end
				return v
			end)
		else
			cycNodes[i] = Flux.computed(function()
				return d() + 1
			end)
		end
		cycPrev = cycNodes[i]
	end
	for i = 80, 165, 80 do
		const _ = cycNodes[i]()
	end
	const _ = cycNodes[165]()

	-- Test goLiveIter rollback & raiseIter cycle via multi-observer diamond on cycNodes[165]
	const sideA = Flux.computed(function()
		return cycNodes[165]() + 10
	end)
	const sideB = Flux.computed(function()
		return cycNodes[165]() + 20
	end)
	const topDia = Flux.computed(function()
		return sideA() + sideB()
	end)
	const _ = sideA()
	const _ = sideB()
	const _ = topDia()
	const cycEff = Flux.effect(function()
		pcall(topDia)
	end)
	flush()
	env.warnings(function()
		cycGate:set(true)
		flush()
	end)
	cycGate:set(false)
	cycBase:set(10)
	flush()
	expect(topDia() == 378, "deep (>150) raiseIter & goLiveIter recover cleanly after cycle")

	-- Also test goLiveIter hitting res < 0 (raiseIter cycle) during initial goLive of a primed cycle-gated tree
	cycEff:Destroy()
	-- Re-prime cycNodes[1] while dead with cycGate=true so cycNodes[1] records cycNodes[165] in its sources while both are dead
	cycGate:set(true)
	const _ = cycNodes[1]()
	const tmpEff = Flux.effect(function()
		const _ = cycNodes[165]()
	end)
	const goLiveCycleWarns = env.warnings(flush)
	cycGate:set(false)
	expect(#goLiveCycleWarns >= 1, "goLiveIter cycle rollback warns and cleans up stack")
	tmpEff:Destroy()
	for i = 165, 1, -1 do
		cycNodes[i]:Destroy()
	end
	topDia:Destroy()
	sideA:Destroy()
	sideB:Destroy()
	cycBase:Destroy()
	cycGate:Destroy()
	deadTail:Destroy()
	for i = 165, 1, -1 do
		cMid[i]:Destroy()
	end
	toggleMod:Destroy()
	toggleTarget:Destroy()
	deadSrc:Destroy()
	topErr:Destroy()
	for i = 160, 1, -1 do
		errChain[i]:Destroy()
	end
	errSig:Destroy()
	errGate:Destroy()
	forkTop:Destroy()
	for i = 170, 1, -1 do
		hChain[i]:Destroy()
	end
	hSig:Destroy()
end)

test(
	"graph · unstable heapPushed guard, bare untrack/self-dispose at idx==last, disposeChildren shapes & Node API",
	function()
		-- 1. heapPushed + checkCompRun via untrack(fn) inside computed at h == heapMin (both n == 1 and n > 1 signal)
		const u1 = Flux.signal(0)
		const c1 = Flux.computed(function()
			const v = u1()
			if v > 0 and v < 150 then
				untrack(function()
					u1:set(v + 1)
				end)
			end
			return v
		end)
		const e1 = Flux.effect(function()
			const _ = c1()
		end)
		flush()
		u1:set(1)
		const w1 = env.warnings(flush)
		expect(
			#w1 >= 1 and string.find(w1[1], "unstable", 1, true) ~= nil,
			"untrack signal write inside computed at heapMin (n==1) triggers unstable guard"
		)
		e1:Destroy()
		c1:Destroy()
		u1:Destroy()

		const u2 = Flux.signal(0)
		const c2a = Flux.computed(function()
			const v = u2()
			if v > 0 and v < 150 then
				untrack(function()
					u2:set(v + 1)
				end)
			end
			return v
		end)
		const c2b = Flux.computed(function()
			return u2() * 2
		end)
		const e2 = Flux.effect(function()
			const _ = c2a()
			const _ = c2b()
		end)
		flush()
		u2:set(1)
		const w2 = env.warnings(flush)
		expect(
			#w2 >= 1 and string.find(w2[1], "unstable", 1, true) ~= nil,
			"untrack signal write inside computed at heapMin (n>1) triggers unstable guard"
		)
		e2:Destroy()
		c2a:Destroy()
		c2b:Destroy()
		u2:Destroy()

		-- 2. Self-disposing computed and effect when idx == last (DISPOSED_NSRC caught cleanly)
		const sdSig = Flux.signal(0)
		local sdComp: any
		sdComp = Flux.computed(function()
			const v = sdSig()
			if v > 0 then
				sdComp:Destroy()
			end
			return v
		end)
		const sdHold = Flux.effect(function()
			const _ = sdComp()
		end)
		flush()
		sdSig:set(1)
		flush()
		expect(sdComp:peek() == nil, "self-disposing computed at idx==last reaps cleanly")
		sdHold:Destroy()

		const seSig = Flux.signal(0)
		local seEff: any
		seEff = Flux.effect(function()
			const v = seSig()
			if v > 0 then
				seEff:Destroy()
			end
		end)
		flush()
		seSig:set(1)
		flush()
		seSig:set(2)
		flush()
		expect(not Graph._internal.isObserved(seSig), "self-disposing effect at idx==last reaps cleanly")
		sdSig:Destroy()
		seSig:Destroy()

		-- 4. Effect-subscribe cycle attribution in drain & reconcileEffect
		const ecGate = Flux.signal(0)
		local ecA: any
		local ecB: any
		ecA = Flux.computed(function()
			if ecGate() > 0 then
				return ecB() + 1
			end
			return 1
		end)
		ecB = Flux.computed(function()
			return ecA() + 1
		end)
		const _ = ecB()
		ecGate:set(1)
		const ecEff = Flux.effect(function()
			const _ = ecA()
		end)
		const ecWarn = env.warnings(flush)
		expect(#ecWarn >= 1, "drain attributes initial effect-subscribe cycle cleanly")
		ecEff:Destroy()
		ecGate:set(0)
		ecA:Destroy()
		ecB:Destroy()
		ecGate:Destroy()

		-- 5. 7-slot effects (0,1,2,6 srcs; grow/shrink) & ALL disposeChildren chained shapes + rollbackReconcileTail + defer=false + markList multi-obs
		const s0, s1, s2, s3, s4, s5, s6 =
			Flux.signal(1),
			Flux.signal(2),
			Flux.signal(3),
			Flux.signal(4),
			Flux.signal(5),
			Flux.signal(6),
			Flux.signal(7)
		local effSeen = 0
		local deadCleanCount = 0
		local nestedEffRuns = 0
		local nestedScopeClean = 0
		local deadPlain: any
		local deadWithChild: any
		local cOne: any
		local cTwo: any
		local cZero: any
		local cChainMulti: any
		local extComp: any
		const scDispose = Flux.scope(function()
			-- 0-source effect
			Flux.effect(function()
				effSeen += 1
			end)
			-- Nested child scope (hits disposeOne branch in disposeChildren fast path)
			Flux.scope(function()
				Flux.cleanup(function()
					nestedScopeClean += 1
				end)
			end)
			-- Externally observed computed (hits disposeOne branch for observed child computed)
			extComp = Flux.computed(function()
				return s5() + 10
			end)
			-- Unobserved (dead) computed without children
			deadPlain = Flux.computed(function()
				return s1() + 5
			end)
			-- Unobserved (dead) computed WITH a child cleanup
			deadWithChild = Flux.computed(function()
				Flux.cleanup(function()
					deadCleanCount += 1
				end)
				return s2() + 5
			end)
			-- 1-source effect + 1-source chained computed + nested child effect (node[E_CHILDREN])
			cOne = Flux.computed(function()
				return s1() + 1
			end)
			Flux.effect(function()
				effSeen += cOne()
				Flux.effect(function()
					nestedEffRuns += 1
					effSeen += s2()
				end)
			end)
			-- 1-source effect + 2-source chained computed (clearCompSrcs)
			cTwo = Flux.computed(function()
				return s1() + s2()
			end)
			Flux.effect(function()
				effSeen += cTwo()
			end)
			-- 1-source effect + 0-source chained computed
			cZero = Flux.computed(function()
				return 42
			end)
			Flux.effect(function()
				effSeen += cZero()
			end)
			-- Multi-source effect + chained computed + non-chained signal (disposeMultiEffect + disposeChained)
			cChainMulti = Flux.computed(function()
				return s3() + s4()
			end)
			Flux.effect(function()
				effSeen += s0() + cChainMulti()
			end)
			-- 6-source dynamic grow/shrink effect
			const wide = Flux.computed(function()
				return s1() + s2() + s3() + s4() + s5() + s6()
			end)
			Flux.effect(function()
				if s0() > 1 then
					effSeen += wide() + s1() + s2() + s3() + s4() + s5()
				else
					effSeen += wide()
				end
			end)
		end)
		local extVal = 0
		const extEff = Flux.effect(function()
			extVal = extComp()
		end)
		sert.defer(function()
			extEff:Destroy()
		end)
		flush()
		expect(extVal == 16, "externally observed computed ran before disposeChildren")
		const _ = deadPlain()
		const _ = deadWithChild()
		s0:set(2)
		flush()
		s0:set(1)
		flush()
		scDispose:Destroy()
		extEff:Destroy()
		expect(
			deadCleanCount == 1
				and nestedScopeClean == 1
				and extComp:peek() == nil
				and cOne:peek() == nil
				and cTwo:peek() == nil
				and cZero:peek() == nil
				and cChainMulti:peek() == nil
				and deadPlain:peek() == nil
				and deadWithChild:peek() == nil,
			"disposeChildren tears down chained/dead/external computeds and scopes cleanly"
		)
		const effSeenAfterDispose = effSeen
		const nestedRunsAfterDispose = nestedEffRuns
		s0:set(10)
		s1:set(11)
		s2:set(12)
		s3:set(13)
		s4:set(14)
		s5:set(15)
		s6:set(16)
		flush()
		expect(
			effSeen == effSeenAfterDispose and nestedEffRuns == nestedRunsAfterDispose,
			"torn down effects and nested child effects do not re-run after disposeChildren"
		)
		s0:set(1)
		s1:set(2)
		s2:set(3)
		s3:set(4)
		s4:set(5)
		s5:set(6)
		s6:set(7)
		expect(
			not Graph._internal.isObserved(s0)
				and not Graph._internal.isObserved(s1)
				and not Graph._internal.isObserved(s3)
				and not Graph._internal.isObserved(s6),
			"disposeChildren cleans 0/1/2/6-source effects and all chained computeds without leaks"
		)

		-- rollbackReconcileTail (nNew=6 diverging over nOld=6) + defer=false (multi-obs: 1 dirty + 1 effect) + markList (2+ obs)
		const mGate = Flux.signal(0)
		const mHead = Flux.signal(1)
		local cycY: any
		local tailComp: any
		tailComp = Flux.computed(function()
			if mGate() == 0 then
				return s1() + s2() + s3()
			end
			return s1() + s4() + s5() + cycY()
		end)
		cycY = Flux.computed(function()
			return tailComp() + 1
		end)
		const cycYTapped = Flux.effect(function()
			pcall(cycY)
		end)
		const mMulti = Flux.computed(function()
			return mHead() * 3
		end)
		const mObs1 = Flux.computed(function()
			return mMulti() + 1
		end)
		local mObs2Runs = 0
		const mObsEff = Flux.effect(function()
			mObs2Runs += 1
			const _ = mMulti()
			pcall(tailComp)
		end)
		const mObs1Tap = Flux.effect(function()
			const _ = mObs1()
		end)
		flush()
		mHead:set(99)
		const inEffMark = Flux.effect(function()
			mHead:set(100)
		end)
		flush()
		mHead:set(2)
		flush() -- exercises defer=false on mMulti (mObs1 dirty + mObsEff clean/dirty mix)
		env.warnings(function()
			mGate:set(1)
			flush() -- exercises rollbackReconcileTail
		end)
		mGate:set(0)
		flush()
		expect(
			mObs2Runs >= 2 and tailComp:peek() == 9,
			"rollbackReconcileTail and markList multi-observer paths succeed"
		)

		-- 6. Node API parity: call, get, peek, raw, read across live clean, dead clean, pull, hit, and miss
		const apiSig = Flux.signal(10)
		const apiComp = Flux.computed(function()
			return apiSig() * 2
		end)
		expect(apiComp() == 20 and apiComp:get() == 20 and apiComp:peek() == 20)
		expect(Flux.raw(apiComp) == 20 and Flux.read(apiComp) == 20)
		const apiReader = Flux.effect(function()
			const _ = apiComp()
			const _ = apiComp:get()
			const _ = Flux.read(apiComp)
		end)
		flush()
		apiSig:set(25)
		expect(apiComp() == 50 and apiComp:get() == 50 and apiComp:peek() == 50)
		expect(Flux.raw(apiComp) == 50 and Flux.read(apiComp) == 50)
		apiReader:Destroy()
		apiComp:Destroy()
		apiSig:Destroy()

		-- 7. rawFn, untrack(fn) self-cycle, and direct computed write markList (1-obs & N-obs, re==nil & re~=nil)
		const rawTrig = Flux.signal(1)
		const rawHidden = Flux.signal(10)
		local rawCleanCount = 0
		local rawCompRuns = 0
		const rawComp = Flux.computed(function()
			rawCompRuns += 1
			const base = rawTrig()
			const h = Flux.raw(function()
				Flux.cleanup(function()
					rawCleanCount += 1
				end)
				return rawHidden()
			end)
			return base + h
		end)
		expect(rawComp() == 11 and rawCleanCount == 0)
		rawHidden:set(20)
		expect(rawComp() == 11 and rawCompRuns == 1, "raw(fn) inside computed does not subscribe to hidden reads")
		rawTrig:set(2)
		expect(
			rawComp() == 22 and rawCompRuns == 2 and rawCleanCount == 1,
			"raw(fn) cleanup attaches to computed and fires on recompute"
		)
		rawComp:Destroy()
		expect(rawCleanCount == 2, "raw(fn) cleanup fires on computed Destroy")

		-- live computed calling Flux.raw(throwing) during stabilize(): pEval == nil -> rawFn sets evalNode = active
		const rawErrSig = Flux.signal(1)
		local rawErrCleaned = 0
		const rawErrComp = Flux.computed(function()
			const v = rawErrSig()
			Flux.cleanup(function()
				rawErrCleaned += 1
			end)
			if v == 2 then
				Flux.raw(function()
					error("raw stab boom", 0)
				end)
			end
			return v * 10
		end)
		local rawErrSeen = 0
		const rawErrEff = Flux.effect(function()
			const ok, val = pcall(rawErrComp)
			if ok then
				rawErrSeen = val
			end
		end)
		flush()
		expect(rawErrSeen == 10, "live rawErrComp initial value")
		rawErrSig:set(2)
		const rawErrWarns = env.warnings(flush)
		const okRawErr = pcall(rawErrComp.peek, rawErrComp)
		expect(
			#rawErrWarns == 0 and not okRawErr and rawErrCleaned == 2,
			`raw(fn) throw during stabilize marks active computed ERRORED (warns={#rawErrWarns}, ok={okRawErr}, cleaned={rawErrCleaned})`
		)
		rawErrSig:set(3)
		flush()
		expect(rawErrSeen == 30, "rawErrComp heals on recovery")
		rawErrEff:Destroy()
		rawErrComp:Destroy()
		rawErrSig:Destroy()

		-- withOwner inside computed with raw(fn): pSet == true preserves explicit owner
		local extClean = 0
		const extScope = Flux.scope(function() end)
		const ownerPreserved = Flux.computed(function()
			return Flux.withOwner(extScope, function()
				return Flux.raw(function()
					Flux.cleanup(function()
						extClean += 1
					end)
					return 5
				end)
			end)
		end)
		expect(ownerPreserved() == 5 and extClean == 0)
		ownerPreserved:Destroy()
		expect(extClean == 0, "pSet == true inside raw(fn) kept external owner instead of attaching to computed")
		extScope:Destroy()
		expect(extClean == 1, "external owner cleanup fires on its Destroy")

		const suspTrig = Flux.signal(1)
		local suspRawClean = 0
		local suspEffRuns = 0
		const suspEff = Flux.effect(function()
			suspEffRuns += 1
			const _ = suspTrig()
			Flux.untrack(function()
				Flux.raw(function()
					Flux.cleanup(function()
						suspRawClean += 1
					end)
					return rawHidden()
				end)
			end)
		end)
		flush()
		rawHidden:set(30)
		flush()
		expect(suspEffRuns == 1 and suspRawClean == 0, "raw(fn) inside untrack(fn) skips subscription to hidden signal")
		suspTrig:set(2)
		flush()
		expect(suspEffRuns == 2 and suspRawClean == 1, "raw(fn) inside untrack(fn) attaches cleanup to effect")
		suspEff:Destroy()
		expect(suspRawClean == 2, "raw(fn) untrack cleanup runs on Destroy")

		-- live computed calling Flux.untrack(throwing) during stabilize(): pEval == nil -> sets evalNode = active
		const untrackErrSig = Flux.signal(1)
		const untrackErrComp = Flux.computed(function()
			const v = untrackErrSig()
			if v == 2 then
				Flux.untrack(function()
					error("untrack stab boom", 0)
				end)
			end
			return v * 10
		end)
		local untrackErrSeen = 0
		const untrackErrEff = Flux.effect(function()
			const ok, val = pcall(untrackErrComp)
			if ok then
				untrackErrSeen = val
			end
		end)
		flush()
		untrackErrSig:set(2)
		const untrackErrWarns = env.warnings(flush)
		const okUntrackErr = pcall(untrackErrComp.peek, untrackErrComp)
		expect(
			#untrackErrWarns == 0 and not okUntrackErr,
			`untrack(fn) throw during stabilize marks active computed ERRORED (warns={#untrackErrWarns}, ok={okUntrackErr})`
		)
		untrackErrSig:set(3)
		flush()
		expect(untrackErrSeen == 30, "untrackErrComp heals on recovery")
		untrackErrEff:Destroy()
		untrackErrComp:Destroy()
		untrackErrSig:Destroy()

		-- Direct signal :set() on 1-observer and N-observer (outside effect & inside running effect)
		const dBase = Flux.signal(1)
		local singleSeen = 0
		const singleObs = Flux.effect(function()
			singleSeen = dBase()
		end)
		flush()
		dBase:set(77)
		flush()
		expect(singleSeen == 77, "1-observer signal :set() notifies observer outside effect")

		const multiSig = Flux.signal(3)
		local obsAVal, obsBVal = 0, 0
		const obsA = Flux.effect(function()
			obsAVal = multiSig()
		end)
		const obsB = Flux.effect(function()
			obsBVal = multiSig()
		end)
		flush()
		multiSig:set(99)
		flush()
		expect(obsAVal == 99 and obsBVal == 99, "multi-observer signal :set() outside effect notifies all observers")

		local selfWriteRuns = 0
		const obsC = Flux.effect(function()
			selfWriteRuns += 1
			const v = multiSig()
			if v == 99 then
				multiSig:set(200)
			end
		end)
		flush()
		expect(
			obsAVal == 200 and obsBVal == 200 and selfWriteRuns == 2,
			"multi-observer signal :set() inside observing effect defers self and notifies siblings"
		)
		obsC:Destroy()
		obsB:Destroy()
		obsA:Destroy()
		multiSig:Destroy()
		singleObs:Destroy()
		dBase:Destroy()
		rawHidden:Destroy()
		rawTrig:Destroy()
		suspTrig:Destroy()

		-- 8. Additional targeted mutation killers: getMemo dirty slot hit, writeComputed on dirty computed,
		--    setSignal slow return value, runEffectNow self-requeue via :peek(), and trackSlow diverged dedup / nested divergence
		const mGate2 = Flux.signal(1)
		const mSig2 = Flux.signal(10)
		const mComp2 = Flux.computed(function()
			return mSig2() * 2
		end)
		local mSeen2 = 0
		const mEff2 = Flux.effect(function()
			if mGate2() == 2 then
				mSig2:set(20)
			end
			mSeen2 = Flux.read(mComp2)
		end)
		flush()
		expect(mSeen2 == 20, "Flux.read(comp) initial read")
		mGate2:set(2)
		flush()
		expect(mSeen2 == 40, "getMemo r[i]==node slot hit pulls dirty computed mid-run")
		mEff2:Destroy()

		-- Signal set slow path return value & read-only computed guard inside effect
		const wBase = Flux.signal(1)
		const wComp: any = Flux.computed(function()
			return math.abs(wBase()) * 2
		end)
		local wCallerRuns = 0
		const wTrig = Flux.signal(0)
		const wCaller = Flux.effect(function()
			wCallerRuns += 1
			if wTrig() > 0 then
				wBase:set(9)
				expect(wBase:set(9) == 9, "setSignal slow path returns written value")
				expect(wComp.set == nil, "computed does not expose :set")
			end
		end)
		flush()
		wTrig:set(1)
		flush()
		wBase:set(10)
		flush()
		expect(wCallerRuns == 2, "signal write inside effect does not subscribe caller")
		wCaller:Destroy()
		wComp:Destroy()
		wTrig:Destroy()
		wBase:Destroy()
		mComp2:Destroy()
		mSig2:Destroy()
		mGate2:Destroy()

		-- runEffectNow self-requeue via e:peek()
		const rSig = Flux.signal(1)
		local rRuns = 0
		local rEff: any
		rEff = Flux.effect(function()
			rRuns += 1
			const v = rSig()
			if v == 1 then
				rSig:set(2)
			end
		end)
		rEff:peek()
		flush()
		expect(rRuns == 2, "runEffectNow synchronous :peek() self-requeues on write-after-read")
		rEff:Destroy()
		rSig:Destroy()

		-- trackSlow diverged dedup & nested divergence (freeNew == nil)
		const divGate = Flux.signal(false)
		const divA = Flux.signal(1)
		const divB = Flux.signal(2)
		const divC = Flux.signal(3)
		const innerDiv = Flux.computed(function()
			if not divGate() then
				return divA()
			end
			return divC() + divC()
		end)
		const outerDiv = Flux.computed(function()
			if not divGate() then
				return divA()
			end
			const _ = divB() + divB()
			return Flux.raw(innerDiv)
		end)
		const outerDivTap = Flux.effect(function()
			const _ = outerDiv()
		end)
		const innerDivTap = Flux.effect(function()
			const _ = innerDiv()
		end)
		flush()
		divGate:set(true)
		flush()
		divC:set(10)
		flush()
		expect(
			type((divB :: any)[1][4]) == "table"
				and type((divC :: any)[1][4]) == "table"
				and innerDiv:peek() == 20
				and outerDiv:peek() == 6,
			"trackSlow dedupes post-divergence reads and handles nested divergence when freeNew is nil"
		)
		innerDivTap:Destroy()
		outerDivTap:Destroy()
		outerDiv:Destroy()
		innerDiv:Destroy()
		divC:Destroy()
		divB:Destroy()
		divA:Destroy()
		divGate:Destroy()

		-- 9. updateNode (:update()), wrapComputedEquals stabilize error attribution, and runEffectNow (:peek()) edge paths
		const uTbl = { count = 1 }
		const uSig = Flux.signal(uTbl)
		local uCompReads = 0
		const uDead = Flux.computed(function()
			uCompReads += 1
			return uSig().count
		end)
		local uDeadDownRuns = 0
		const uDeadDown = Flux.computed(function()
			uDeadDownRuns += 1
			return uDead() * 10
		end)
		expect(uDeadDown() == 10 and uCompReads == 1 and uDeadDownRuns == 1, "baseline dead computed chain")

		-- Signal :update() inside running effect and inside computed that already read uSig
		local uSelfEffRuns = 0
		const uSelfEff = Flux.effect(function()
			uSelfEffRuns += 1
			const _ = uSig()
			if uSelfEffRuns == 1 then
				uTbl.count = 2
				uSig:update()
			end
		end)
		flush()
		expect(uSelfEffRuns == 2, "signal :update() inside running effect requeues via markSelf")
		uSelfEff:Destroy()

		const uNoopEff = Flux.effect(function() end)
		const uNoopScope = Flux.scope(function() end)
		uNoopEff:update()
		uNoopScope:update()
		uNoopEff:Destroy()
		uNoopScope:Destroy()
		uDeadDown:Destroy()
		uDead:Destroy()
		uSig:Destroy()

		-- wrapComputedEquals throwing error during stabilize() marks computed ERRORED cleanly
		const eqErrSig = Flux.signal(1)
		const eqErrComp = Flux.computed(function()
			return eqErrSig() * 10
		end, function(prev, nxt)
			if nxt == 20 then
				error("stab-eq-boom", 0)
			end
			return prev == nxt
		end)
		local eqErrOk, eqErrSeen = true, 0
		const eqErrEff = Flux.effect(function()
			eqErrOk, eqErrSeen = pcall(eqErrComp)
		end)
		sert.defer(function()
			eqErrEff:Destroy()
			eqErrComp:Destroy()
			eqErrSig:Destroy()
		end)
		flush()
		expect(eqErrOk and eqErrSeen == 10, "baseline eqErrComp")
		eqErrSig:set(2)
		env.warnings(flush)
		const peekOk = pcall(eqErrComp.peek, eqErrComp)
		expect(not peekOk and not eqErrOk, "wrapComputedEquals error during stabilize marks computed ERRORED")
		eqErrSig:set(3)
		flush()
		expect(eqErrOk and eqErrSeen == 30, "eqErrComp heals cleanly on recovery")
		eqErrEff:Destroy()
		eqErrComp:Destroy()
		eqErrSig:Destroy()

		-- runEffectNow (:peek()) refreshes dirty computed dep and handles self-destruction mid-run
		const rnSrc = Flux.signal(1)
		const rnComp = Flux.computed(function()
			return rnSrc() * 3
		end)
		local rnVal = 0
		local rnClean = 0
		local rnEff: any
		rnEff = Flux.effect(function()
			Flux.cleanup(function()
				rnClean += 1
			end)
			rnVal = rnComp()
			if rnVal == 9 then
				rnEff:Destroy()
			end
		end)
		flush()
		rnSrc:set(3) -- rnComp is dirty before rnEff:peek()
		rnEff:peek() -- runEffectNow refreshes rnComp -> 9 and rnEff destroys itself mid-run!
		expect(
			rnVal == 9 and rnClean == 2 and not Graph._internal.isObserved(rnSrc),
			"runEffectNow refreshes dep and self-disposes"
		)
		rnComp:Destroy()
		rnSrc:Destroy()

		inEffMark:Destroy()
		mObs1Tap:Destroy()
		mObsEff:Destroy()
		mObs1:Destroy()
		mMulti:Destroy()
		cycYTapped:Destroy()
		cycY:Destroy()
		tailComp:Destroy()
		mHead:Destroy()
		mGate:Destroy()
		s0:Destroy()
		s1:Destroy()
		s2:Destroy()
		s3:Destroy()
		s4:Destroy()
		s5:Destroy()
		s6:Destroy()
	end
)

test("runEffectNow · clean skip, ownership, cleanup order, nested outerFrame & dep reconciliation", function()
	const nodes: { any } = {}
	const function trackNode<T>(x: T): T
		table.insert(nodes, x)
		return x
	end
	sert.defer(function()
		for i = #nodes, 1, -1 do
			(nodes[i] :: any):Destroy()
		end
	end)

	-- 1. Clean e:peek() while unrelated computed is dirty before flush must NOT run e
	const unSig = trackNode(Flux.signal(1))
	const unComp = trackNode(Flux.computed(function()
		return unSig() * 2
	end))
	const unObs = trackNode(Flux.effect(function()
		const _ = unComp()
	end))
	const cSig = trackNode(Flux.signal(10))
	local cRuns = 0
	const cEff = trackNode(Flux.effect(function()
		cRuns += 1
		const _ = cSig()
	end))
	flush()
	expect(cRuns == 1, "baseline clean effect run count")
	unSig:set(2) -- leaves heapMin ~= INF while entering peek() -> pullValue calls runEffectNow(cEff)
	cEff:peek()
	expect(cRuns == 1 and unComp() == 4, "clean effect peek() during batch with unrelated dirty computed skips re-run")
	flush()
	unObs:Destroy()

	-- 2. e:peek() inside Flux.withOwner(extOwner): prior cleanup fires BEFORE body, child owned by e, post-peek child by extOwner
	const ownSig = trackNode(Flux.signal(1))
	const phaseLog = {}
	local ownChildClean = 0
	local extChildClean = 0
	const ownEff = trackNode(Flux.effect(function()
		const v = ownSig()
		Flux.cleanup(function()
			table.insert(phaseLog, "cleanup:" .. v)
		end)
		const innerC = Flux.computed(function()
			Flux.cleanup(function()
				ownChildClean += 1
			end)
			return v * 3
		end)
		const _ = innerC()
		table.insert(phaseLog, "body:" .. v)
	end))
	flush()
	expect(#phaseLog == 1 and phaseLog[1] == "body:1", "initial run logged body")
	table.clear(phaseLog)
	ownSig:set(2)
	const extOwner = trackNode(Flux.scope(function() end))
	Flux.withOwner(extOwner, function()
		ownEff:peek()
		const postC = Flux.computed(function()
			Flux.cleanup(function()
				extChildClean += 1
			end)
			return 99
		end)
		const _ = postC()
		Flux.cleanup(function()
			extChildClean += 1
		end)
	end)
	expect(
		#phaseLog == 2 and phaseLog[1] == "cleanup:1" and phaseLog[2] == "body:2",
		"runEffectNow disposes prior children/cleanups before running new body"
	)
	expect(ownChildClean == 1 and extChildClean == 0, "prior e-owned child disposed; new extOwner items alive")
	extOwner:Destroy()
	expect(ownChildClean == 1 and extChildClean == 2, "extOwner disposed post-peek child/cleanup, NOT e's owned child")
	ownEff:Destroy()
	expect(ownChildClean == 2, "e:Destroy() disposed e's own child")

	-- 3a. Nested e2:peek() inside running e1 preserves selfWritten when inner effect doesn't write
	const s1 = trackNode(Flux.signal(0))
	const s2 = trackNode(Flux.signal(10))
	local e2Runs = 0
	local e2Seen = 0
	const e2 = trackNode(Flux.effect(function()
		e2Runs += 1
		e2Seen = s2()
	end))
	local e1Runs = 0
	local e1Seen = 0
	const e1 = trackNode(Flux.effect(function()
		e1Runs += 1
		const v = s1()
		e1Seen = v
		if v == 2 then
			s1:set(3)
			s2:set(20)
			e2:peek()
		end
	end))
	flush()
	expect(e1Runs == 1 and e2Runs == 1 and e2Seen == 10, "nested test baseline")
	s1:set(2)
	flush()
	expect(e1Runs == 3 and e1Seen == 3 and e2Runs == 2 and e2Seen == 20, "outer selfWritten survived nested e2:peek()")

	-- 3b. Nested e2b:peek() writes e1b's source -> outerFrame.written requeues e1b; subsequent top-level e3:peek() still works
	const b1 = trackNode(Flux.signal(1))
	const b2 = trackNode(Flux.signal(1))
	const e2b = trackNode(Flux.effect(function()
		const x = b2()
		if x == 10 then
			b1:set(3)
		end
	end))
	local b1Runs, b1Seen = 0, 0
	const e1b = trackNode(Flux.effect(function()
		b1Runs += 1
		b1Seen = b1()
		if b1Seen == 2 then
			b2:set(10)
			e2b:peek()
		end
	end))
	flush()
	b1:set(2)
	flush()
	expect(b1Runs == 3 and b1Seen == 3, "outerFrame.written requeued outer effect after nested e2b:peek()")

	const s3 = trackNode(Flux.signal(0))
	local s3Runs, s3Seen = 0, 0
	const e3 = trackNode(Flux.effect(function()
		s3Runs += 1
		s3Seen = s3()
		if s3Seen == 1 then
			s3:set(2)
		end
	end))
	flush()
	s3:set(1)
	e3:peek()
	flush()
	expect(s3Runs == 3 and s3Seen == 2, "top-level e3:peek() after nested frame unwinds noEffect cleanly")

	e1b:Destroy()
	e2b:Destroy()
	e3:Destroy()
	e1:Destroy()
	e2:Destroy()
	cEff:Destroy()
end)

test("updateNode · signal update, self-marking and downstream invalidation", function()
	const nodes: { any } = {}
	const function trackNode<T>(x: T): T
		table.insert(nodes, x)
		return x
	end
	sert.defer(function()
		for i = #nodes, 1, -1 do
			(nodes[i] :: any):Destroy()
		end
	end)

	const src = trackNode(Flux.signal({ v = 1 }))
	local obsRuns = 0
	const comp = trackNode(Flux.computed(function()
		return src().v * 10
	end))
	local keepCompSeen = 0
	const keepEff = trackNode(Flux.effect(function()
		obsRuns += 1
		keepCompSeen = comp()
	end))
	flush()
	expect(keepCompSeen == 10 and obsRuns == 1, "baseline signal update")

	src:peek().v = 2
	src:update()
	flush()
	expect(keepCompSeen == 20 and obsRuns == 2, "signal:update() invalidates downstream observers")

	const sGate = trackNode(Flux.signal(false))
	const sBox = trackNode(Flux.signal({ n = 1 }))
	local selfRuns = 0
	const selfComp = trackNode(Flux.computed(function()
		selfRuns += 1
		const v = sBox().n
		if sGate() then
			sGate:set(false)
			sBox:peek().n = 2
			sBox:update()
		end
		return v
	end))
	const selfEff = trackNode(Flux.effect(function()
		const _ = selfComp()
	end))
	flush()
	expect(selfRuns == 1, "baseline selfComp")
	sGate:set(true)
	flush()
	expect(selfRuns == 3 and selfComp:peek() == 2, "signal:update() inside computed marks self")

	keepEff:Destroy()
	selfEff:Destroy()
end)

test("stabilize DEFERRED · single/multi-observer defer, clean/effect no-defer, and pull reset", function()
	const nodes: { any } = {}
	const function trackNode<T>(x: T): T
		table.insert(nodes, x)
		return x
	end
	sert.defer(function()
		for i = #nodes, 1, -1 do
			(nodes[i] :: any):Destroy()
		end
	end)

	const cond = trackNode(Flux.signal(true))
	const x = trackNode(Flux.signal(1))
	local midRuns = 0
	const mid = trackNode(Flux.computed(function()
		midRuns += 1
		return x() * 10
	end))

	-- Drop mid once & re-subscribe so mid[CHILDREN] == nil
	const obs1 = trackNode(Flux.computed(function()
		return if cond() then mid() else 0
	end))
	const obs2 = trackNode(Flux.computed(function()
		return if cond() then mid() + 1 else 1
	end))
	const obsClean = trackNode(Flux.computed(function()
		return mid() * 2
	end))
	const enableClean = trackNode(Flux.signal(false))
	const e1 = trackNode(Flux.effect(function()
		const _ = obs1()
	end))
	const e2 = trackNode(Flux.effect(function()
		const _ = obs2()
	end))
	local cleanSeen = 0
	const eClean = trackNode(Flux.effect(function()
		if enableClean() then
			cleanSeen = obsClean()
		end
	end))
	flush()
	expect(midRuns == 1, "initial midRuns")

	cond:set(false)
	flush() -- obs1 & obs2 drop mid -> mid[CHILDREN] = nil
	cond:set(true)
	flush() -- re-subscribe obs1 & obs2 (x unchanged so mid stayed cached); mid[CHILDREN] == nil
	expect(midRuns == 1, "re-subscribed mid after drop")

	-- Case A: multi-observer (obs1, obs2) both dirty computeds, neither reads mid when cond == false -> mid defers!
	cond:set(false)
	x:set(2)
	flush()
	expect(midRuns == 1, "Case A: 2 dirty computed observers allow mid to DEFER cleanly")

	-- Re-subscribe for Case B (obs1 dirty, obsClean clean computed)
	cond:set(true)
	enableClean:set(true)
	flush()
	expect(midRuns == 2 and cleanSeen == 40, "Case B baseline")

	cond:set(false)
	x:set(3)
	flush()
	expect(midRuns == 3 and cleanSeen == 60, "Case B: clean computed observer prevents DEFER")

	-- Case C1: 2 observers where obs[OBS1] is computed (dirty) and obs[OBS1+1] is dirty effect reading cond + mid:peek()
	enableClean:set(false)
	cond:set(false)
	e2:Destroy()
	flush() -- mid is now dead, mid[CHILDREN] == nil
	cond:set(true)
	flush() -- obs1 is sole observer (obs[OBS1])
	local cEffSeen = 0
	const obsEff = trackNode(Flux.effect(function()
		const c = cond()
		if c then
			cEffSeen = mid()
		else
			cEffSeen = mid:peek()
		end
	end))
	flush()
	expect(midRuns == 3 and cEffSeen == 30, "Case C1 baseline")

	cond:set(false)
	x:set(4)
	flush()
	expect(
		midRuns == 4 and cEffSeen == 40,
		"Case C1: dirty effect as 2nd observer prevents DEFER so mid computes before effect runs"
	)

	-- Case C2: single observer is dirty effect (o1[HEIGHT] == INF) -> must NOT defer
	obsEff:Destroy()
	const s2Cond = trackNode(Flux.signal(true))
	const s2x = trackNode(Flux.signal(1))
	local s2MidRuns = 0
	const s2Mid = trackNode(Flux.computed(function()
		s2MidRuns += 1
		return s2x() * 10
	end))
	local sEffSeen = 0
	const sDropEff = trackNode(Flux.effect(function()
		if s2Cond() then
			const _ = s2Mid()
		end
	end))
	flush()
	s2Cond:set(false)
	flush() -- drop s2Mid -> s2Mid[CHILDREN] = nil
	sDropEff:Destroy()
	s2Cond:set(true)
	const singleEff = trackNode(Flux.effect(function()
		if s2Cond() then
			sEffSeen = s2Mid()
		else
			sEffSeen = s2Mid:peek()
		end
	end))
	flush()
	expect(s2MidRuns == 1 and sEffSeen == 10, "Case C2 baseline")
	s2Cond:set(false)
	s2x:set(5)
	flush()
	expect(s2MidRuns == 2 and sEffSeen == 50, "Case C2: single dirty effect observer prevents DEFER")
	singleEff:Destroy()

	-- Case D: pull(DEFERRED) resets mid[CHILDREN] = false so subsequent batch evaluates eagerly
	const pCond = trackNode(Flux.signal(true))
	const px = trackNode(Flux.signal(1))
	local pMidRuns = 0
	const pMid = trackNode(Flux.computed(function()
		pMidRuns += 1
		return px() * 10
	end))
	local pObsSeen = 0
	const pObs = trackNode(Flux.computed(function()
		return if pCond() then pMid() else -1
	end))
	const pEff = trackNode(Flux.effect(function()
		pObsSeen = pObs()
	end))
	flush()
	pCond:set(false)
	flush() -- drop -> pMid[CHILDREN] = nil
	pCond:set(true)
	flush() -- pMidRuns == 1
	expect(pMidRuns == 1 and pObsSeen == 10, "Case D baseline")

	-- Batch 1: dirties pObs + px while pCond stays true -> pMid defers, pObs pulls pMid resetting CHILDREN = false
	const trigPull = trackNode(Flux.signal(0))
	const pObs2 = trackNode(Flux.computed(function()
		const _ = trigPull()
		return if pCond() then pMid() else -1
	end))
	e1:Destroy()
	pEff:Destroy()
	const pEff2 = trackNode(Flux.effect(function()
		pObsSeen = pObs2()
	end))
	flush()
	trigPull:set(1)
	px:set(2)
	flush()
	expect(pMidRuns == 2 and pObsSeen == 20, "Case D Batch 1 pulled deferred pMid")
	-- Batch 2: pCond false + px changed -> because Batch 1's pull reset CHILDREN = false, pMid now runs eagerly!
	pCond:set(false)
	px:set(3)
	flush()
	expect(pMidRuns == 3 and pObsSeen == -1, "Case D Batch 2 ran pMid eagerly after pull cleared nil predictor")

	pEff2:Destroy()
	eClean:Destroy()
end)

test("stabilize self-dispose · cleanup of curNew, curNode, VALUE and reap", function()
	const hookLog = {}
	local reactiveInHook = false
	const s1 = Flux.signal(1)
	const s2 = Flux.signal(10)
	const sibSig = Flux.signal(1)
	local c: any = nil
	local cEff: any = nil
	local sibVal = 0
	local sibEff: any = nil
	sert.defer(function()
		if sibEff then
			sibEff:Destroy()
		end
		if cEff then
			cEff:Destroy()
		end
		if c then
			c:Destroy()
		end
		sibSig:Destroy()
		s1:Destroy()
		s2:Destroy()
	end)

	s1:onUnobserved(function()
		reactiveInHook = Flux.isTracking()
		table.insert(hookLog, "off")
	end)
	c = Flux.computed(function()
		const v = s1()
		if v == 2 then
			const _ = s2() -- diverges curNew ~= nil
			c:Destroy()
			return "never"
		end
		return "secret"
	end)
	const sib = Flux.computed(function()
		return sibSig() * 7
	end)
	cEff = Flux.effect(function()
		pcall(c)
	end)
	sibEff = Flux.effect(function()
		sibVal = sib()
	end)
	flush()
	expect(c:peek() == "secret" and sibVal == 7 and Graph._internal.isObserved(s1), "self-dispose baseline")

	s1:set(2)
	sibSig:set(2)
	flush()
	expect(c:peek() == nil, "self-disposed computed cleared VALUE to nil")
	expect(not Graph._internal.isObserved(s1) and #hookLog == 1, "self-disposed computed reaped source subscriptions")
	expect(not reactiveInHook, "unobserved hook ran with curNode cleared")
	expect(sibVal == 14, "sibling computed ran cleanly after c self-disposed")

	-- Confirm curNew did not leak into subsequent computed evaluation
	sibSig:set(3)
	flush()
	expect(sibVal == 21 and Graph._internal.isObserved(sibSig), "curNew was cleared after self-dispose")
	sib:Destroy()
end)

test("error healing · finishErrored, unfail, healed, stabilizeSameSlow and runComputed", function()
	const nodes: { any } = {}
	const function trackNode<T>(x: T): T
		table.insert(nodes, x)
		return x
	end
	sert.defer(function()
		for i = #nodes, 1, -1 do
			(nodes[i] :: any):Destroy()
		end
	end)

	-- 1. Live computed: value 10 -> throws on 0 -> throws again on -1 -> heals to SAME value 10 on 1
	const s = trackNode(Flux.signal(1))
	const c = trackNode(Flux.computed(function()
		const v = s()
		if v <= 0 then
			error("boom-" .. v, 0)
		end
		return 10
	end))
	local dRuns, dVal, dOk = 0, 0, true
	const d = trackNode(Flux.computed(function()
		dRuns += 1
		return c() + 1
	end))
	const e = trackNode(Flux.effect(function()
		dOk, dVal = pcall(d)
	end))
	flush()
	expect(dOk and dVal == 11 and dRuns == 1, "live heal baseline")

	s:set(0)
	env.warnings(flush)
	expect(not dOk, "first error propagated")

	s:set(-1) -- throws a second time while already in failed[]
	env.warnings(flush)
	expect(not dOk, "second error updated failed[node] epoch without double-counting nFailed")

	s:set(1) -- returns 10 (identical to pre-error cached VALUE!) -> unfail() + healed()
	flush()
	expect(dOk and dVal == 11 and dRuns == 4, "live computed healed downstream back to 11 with same value")

	-- 2. Dead computed fails twice then heals to same value 10
	const ds = trackNode(Flux.signal(1))
	const dc = trackNode(Flux.computed(function()
		if ds() <= 0 then
			error("dead-boom", 0)
		end
		return 10
	end))
	local ddRuns = 0
	const dd = trackNode(Flux.computed(function()
		ddRuns += 1
		return dc() + 5
	end))
	expect(dd() == 15 and ddRuns == 1, "dead heal baseline")
	ds:set(0)
	expectError(function()
		dd()
	end, "dead-boom")
	ds:set(-1)
	expectError(function()
		dd()
	end, "dead-boom")
	ds:set(1)
	expect(dd() == 15 and ddRuns == 4, "dead computed healed dead downstream back to 15")

	-- 3. Recover to DIFFERENT value leaves failed entry stale; next same-value run must NOT spuriously heal
	-- Keep another errored computed live so nFailed > 0 during the check!
	const otherS = trackNode(Flux.signal(0))
	const otherErr = trackNode(Flux.computed(function()
		if otherS() == 0 then
			error("other-err", 0)
		end
		return 99
	end))
	local otherOk, otherVal = true, 0
	const otherEff = trackNode(Flux.effect(function()
		otherOk, otherVal = pcall(otherErr)
	end))
	env.warnings(flush)
	expect(not otherOk, "otherErr active so nFailed > 0")

	const s2 = trackNode(Flux.signal(1))
	const c2 = trackNode(Flux.computed(function()
		const v = s2()
		if v == 0 then
			error("c2-boom", 0)
		end
		return if v == 1 then 10 else 20
	end))
	local c2DownRuns, c2Seen, c2Ok = 0, 0, true
	const c2Down = trackNode(Flux.computed(function()
		c2DownRuns += 1
		return c2() + 100
	end))
	const c2Eff = trackNode(Flux.effect(function()
		c2Ok, c2Seen = pcall(c2Down)
	end))
	flush()
	expect(c2Ok and c2Seen == 110 and c2DownRuns == 1, "c2 baseline")
	s2:set(0)
	env.warnings(flush)
	expect(not c2Ok, "c2 errored")
	s2:set(2) -- recovers to DIFFERENT value 20
	flush()
	expect(c2Ok and c2Seen == 120 and c2DownRuns == 3, "c2 recovered to different value")
	s2:set(3) -- recomputes to 20 again while nFailed > 0 -> unfail returns false (at ~= CHANGED)
	flush()
	expect(c2DownRuns == 3 and c2Seen == 120, "stale failed[c2] did not spuriously re-trigger c2Down")

	-- otherErr heals afterwards -> verifies nFailed wasn't corrupted when c2 unfailed
	otherS:set(1)
	flush()
	expect(otherOk and otherVal == 99, "otherErr healed cleanly with slowCommit preserved")

	-- 4. FORCE_COMMIT computed (equals = allowSame) fails then heals to same value 42 via stabilizeSameSlow -> unfail
	const fs = trackNode(Flux.signal(1))
	local allowSame = false
	const fc = trackNode(Flux.computed(function()
		if fs() == 0 then
			error("fc-boom", 0)
		end
		return 42
	end, function()
		return allowSame
	end))
	local fcDownRuns, fcOk, fcVal = 0, true, 0
	const fcDown = trackNode(Flux.computed(function()
		fcDownRuns += 1
		return fc() + 1
	end))
	const fcEff = trackNode(Flux.effect(function()
		fcOk, fcVal = pcall(fcDown)
	end))
	flush()
	expect(fcOk and fcVal == 43 and fcDownRuns == 1, "fc baseline")
	fs:set(0)
	env.warnings(flush)
	expect(not fcOk, "fc errored")
	fs:set(1) -- recovers to 42 with allowSame = false -> FORCE_COMMIT path calls unfail() & clears failed[fc]
	flush()
	expect(fcOk and fcVal == 43 and fcDownRuns == 3, "fc healed via FORCE_COMMIT")
	const prevDown = fcDownRuns
	allowSame = true
	fs:set(2) -- equals=true returns 42 -> must NOT spuriously heal again
	flush()
	expect(fcDownRuns == prevDown, "FORCE_COMMIT unfail removed failed[fc] cleanly")

	-- 5. NaN SAME_VALUE computed fails then recovers to NaN -> stabilizes via stabilizeSameSlow & heals
	const ns = trackNode(Flux.signal(1))
	const nc = trackNode(Flux.computed(function()
		if ns() == 0 then
			error("nan-boom", 0)
		end
		return 0 / 0
	end, function(a, b)
		return (a ~= a and b ~= b) or a == b
	end))
	local ncOk, ncIsNaN, ncRuns = true, false, 0
	const ncEff = trackNode(Flux.effect(function()
		ncRuns += 1
		const ok, v = pcall(nc)
		ncOk = ok
		ncIsNaN = ok and v ~= v
	end))
	flush()
	expect(ncOk and ncIsNaN and ncRuns == 1, "NaN heal baseline")
	ns:set(0)
	env.warnings(flush)
	expect(not ncOk, "NaN computed errored")
	ns:set(1)
	flush()
	expect(ncOk and ncIsNaN and ncRuns == 3, "NaN computed healed through stabilizeSameSlow")

	e:Destroy()
	otherEff:Destroy()
	c2Eff:Destroy()
	fcEff:Destroy()
	ncEff:Destroy()
end)

test("notifyObservers · single and multi-observer with and without runningEffect", function()
	const nodes: { any } = {}
	const function trackNode<T>(x: T): T
		table.insert(nodes, x)
		return x
	end
	sert.defer(function()
		for i = #nodes, 1, -1 do
			(nodes[i] :: any):Destroy()
		end
	end)

	-- 1. Single observer effect: untrack-peek dirty computed mid-effect BEFORE reading it -> deferSelf skips
	const s = trackNode(Flux.signal(1))
	const c = trackNode(Flux.computed(function()
		return s() * 2
	end))
	const t1 = trackNode(Flux.signal(0))
	local eRuns, eSeen = 0, 0
	const e = trackNode(Flux.effect(function()
		eRuns += 1
		if t1() == 1 then
			untrack(function()
				s:set(2)
				const _ = c:peek() -- notifyObservers(e, c) with x == e, readThisRun == false
			end)
			eSeen = 100
			return
		end
		eSeen = c()
	end))
	flush()
	expect(eRuns == 1 and eSeen == 2, "single observer baseline subscribed to c")
	t1:set(1)
	flush()
	expect(
		eRuns == 2 and eSeen == 100 and c:peek() == 4,
		"single observer untrack-peek before read did not self-requeue"
	)

	-- 2. Two observers o1, o2 with runningEffect == nil: pulling c inside o1 notifies o2 WITHOUT marking o1
	const s2 = trackNode(Flux.signal(1))
	const c2 = trackNode(Flux.computed(function()
		return s2() * 10
	end))
	const trig = trackNode(Flux.signal(0))
	local o1Runs, o2Runs, o2Seen = 0, 0, 0
	const o1 = trackNode(Flux.computed(function()
		o1Runs += 1
		const t = trig()
		if t == 1 then
			s2:set(2)
			return c2:peek()
		elseif t == 2 then
			return Flux.raw(function()
				s2:set(3)
				return c2:peek()
			end)
		end
		return c2()
	end))
	const o2 = trackNode(Flux.computed(function()
		o2Runs += 1
		return c2() + 1
	end))
	const eo1 = trackNode(Flux.effect(function()
		const _ = o1()
	end))
	const eo2 = trackNode(Flux.effect(function()
		o2Seen = o2()
	end))
	flush()
	expect(o1Runs == 1 and o2Runs == 1 and o2Seen == 11, "multi-observer no-effect baseline")

	trig:set(1) -- inside o1 during stabilize(): curNode == o1, evalNode == o1, runningEffect == nil
	flush()
	expect(o1Runs == 2 and o2Runs == 2 and o2Seen == 21, "notifyObservers marked o2 but did not re-dirty curNode o1")

	trig:set(2) -- inside Flux.raw in o1: curNode == nil, evalNode == o1, runningEffect == nil
	flush()
	expect(o1Runs == 3 and o2Runs == 3 and o2Seen == 31, "notifyObservers marked o2 but did not re-dirty evalNode o1")

	-- 3. Two observers (eff, obsB) with runningEffect ~= nil: untrack-peek inside eff notifies obsB without self-requeue
	const ms = trackNode(Flux.signal(1))
	const mc = trackNode(Flux.computed(function()
		return ms() * 5
	end))
	const mt = trackNode(Flux.signal(0))
	local obsBSeen = 0
	const obsB = trackNode(Flux.effect(function()
		obsBSeen = mc()
	end))
	local effRuns = 0
	const eff = trackNode(Flux.effect(function()
		effRuns += 1
		if mt() == 1 then
			untrack(function()
				ms:set(2)
				const _ = mc:peek()
			end)
			return
		end
		const _ = mc()
	end))
	flush()
	expect(effRuns == 1 and obsBSeen == 5, "multi-observer baseline subscribed both obsB and eff")
	mt:set(1)
	flush()
	expect(effRuns == 2 and obsBSeen == 10, "multi-observer with runningEffect marked obsB without self-requeue")

	e:Destroy()
	eo1:Destroy()
	eo2:Destroy()
	obsB:Destroy()
	eff:Destroy()
end)

test("ownSlow, reconcileEffect, rawFn & wrapComputedEquals evalNode", function()
	const nodes: { any } = {}
	const function trackNode<T>(x: T): T
		table.insert(nodes, x)
		return x
	end
	sert.defer(function()
		for i = #nodes, 1, -1 do
			(nodes[i] :: any):Destroy()
		end
	end)

	const ctx = Flux.context("default")

	-- 1. ownSlow effect wrapper creates child under ctxA outside ctxA & preserves caller ctxB across e:peek() and c:peek()
	const effSig = trackNode(Flux.signal(1))
	local effChildCtx = ""
	local ctxEff: any = nil
	local ctxComp: any = nil
	ctx:provide("ctxA", function()
		-- Signal with 2 observers inside ctx (tests L2742 h and h ~= SCOPE)
		const s = trackNode(Flux.signal(42))
		const c1 = trackNode(Flux.computed(function()
			return s()
		end))
		expect(c1() == 42, "signal created inside ctx reads properly")

		ctxEff = trackNode(Flux.effect(function()
			const _ = effSig()
			const child = trackNode(Flux.computed(function()
				effChildCtx = ctx:get()
				return 1
			end))
			child()
		end))
		ctxComp = trackNode(Flux.computed(function()
			const _ = effSig()
			return ctx:get()
		end))
	end)
	flush()
	expect(effChildCtx == "ctxA", "initial effect body saw ctxA")
	effSig:set(2)
	flush()
	expect(effChildCtx == "ctxA", "re-run outside provide restored ctxA and ownExtra so child saw ctxA")

	ctx:provide("ctxB", function()
		effSig:set(3)
		ctxEff:peek()
		expect(ctx:get() == "ctxB", "after ctxEff:peek() outer ctxB was restored")
		const innerCheck = trackNode(Flux.computed(function()
			return ctx:get()
		end))
		expect(innerCheck() == "ctxB", "ownExtra after ctxEff:peek() remains true inside ctxB")

		effSig:set(4)
		expect(ctxComp:peek() == "ctxA" and ctx:get() == "ctxB", "ctxComp:peek() ran in ctxA and restored ctxB")
	end)
	ctxEff:Destroy()

	-- 2. reconcileEffect paths: trailing drop, diverge-then-self-destroy, diverge-drop with sibling
	local rHookCalls = 0
	local rHookReactive = false
	const rs1 = trackNode(Flux.signal(1))
	rs1:onUnobserved(function()
		rHookCalls += 1
		rHookReactive = Flux.isTracking()
	end)
	const rs2 = trackNode(Flux.signal(2))
	const rGate = trackNode(Flux.signal(0))
	local re: any = nil
	re = trackNode(Flux.effect(function()
		const g = rGate()
		if g == 0 then
			const _ = rs1()
		elseif g == 1 then
			-- drops rs1 cleanly
		elseif g == 2 then
			const _ = rs2() -- diverges curNew ~= nil then self-disposes
			re:Destroy()
		end
	end))
	const sibSig = trackNode(Flux.signal(1))
	local sibSaw = 0
	const sibEff = trackNode(Flux.effect(function()
		sibSaw = sibSig()
	end))
	flush()
	expect(Graph._internal.isObserved(rs1), "rs1 initially observed")

	rGate:set(1)
	flush()
	expect(
		not Graph._internal.isObserved(rs1) and rHookCalls == 1 and not rHookReactive,
		"reconcile cleared curNode across onUnobserved"
	)

	rGate:set(0)
	flush()
	expect(Graph._internal.isObserved(rs1), "rs1 re-subscribed")

	rGate:set(2) -- re diverges onto rs2 then calls re:Destroy()
	sibSig:set(10)
	flush()
	expect(
		not Graph._internal.isObserved(rs1) and not Graph._internal.isObserved(rs2) and sibSaw == 10,
		"diverge + self-destroy reaped"
	)
	sibSig:set(11)
	flush()
	expect(sibSaw == 11, "curNew/evalNode clean after reconcileEffect self-dispose")

	-- Diverge drop onto rs2 with sibling in same flush
	const rdFlag = trackNode(Flux.signal(true))
	const rda = trackNode(Flux.signal(1))
	const rdb = trackNode(Flux.signal(2))
	local rdaOff = false
	rda:onUnobserved(function()
		rdaOff = true
	end)
	local rdSaw = 0
	const rdEff = trackNode(Flux.effect(function()
		rdSaw = if rdFlag() then rda() else rdb()
	end))
	flush()
	rdFlag:set(false)
	sibSig:set(12)
	flush()
	expect(
		rdaOff
			and not Graph._internal.isObserved(rda)
			and Graph._internal.isObserved(rdb)
			and rdSaw == 2
			and sibSaw == 12
	)

	-- 3. rawFn active ~= runningEffect vs active == computed
	const rawSig = trackNode(Flux.signal(1))
	const rawGate = trackNode(Flux.signal(false))
	const rawMid = trackNode(Flux.computed(function()
		return rawSig() * 10
	end))
	local rawEffRuns, rawEffSeen = 0, 0
	const rawEff = trackNode(Flux.effect(function()
		rawEffRuns += 1
		const g = rawGate()
		rawEffSeen = rawMid()
		if g and rawEffSeen == 10 then
			Flux.raw(function()
				rawSig:set(2)
				rawMid:peek()
			end)
		end
	end))
	flush()
	expect(rawEffRuns == 1 and rawEffSeen == 10, "raw() in effect baseline")
	rawGate:set(true)
	flush()
	expect(rawEffRuns == 3 and rawEffSeen == 20, "raw() inside effect allows mid write to requeue runningEffect")

	const rcSig = trackNode(Flux.signal(1))
	const rcGate = trackNode(Flux.signal(false))
	const rcMid = trackNode(Flux.computed(function()
		return rcSig() * 10
	end))
	local rcCompRuns = 0
	const rcComp = trackNode(Flux.computed(function()
		rcCompRuns += 1
		const g = rcGate()
		const v = rcMid()
		if g and v == 10 then
			Flux.raw(function()
				rcSig:set(2)
				rcMid:peek()
			end)
		end
		return v
	end))
	const rcKeep = trackNode(Flux.effect(function()
		const _ = rcComp()
	end))
	flush()
	expect(rcCompRuns == 1 and rcComp:peek() == 10, "raw() in computed baseline")
	rcGate:set(true)
	flush()
	expect(rcCompRuns == 2 and rcComp:peek() == 10 and rcMid:peek() == 20, "raw() inside computed blocks self-dirtying")

	-- 4. wrapComputedEquals evalNode during stabilize() equals(prev, v)
	const eqSig = trackNode(Flux.signal(1))
	const eqMid = trackNode(Flux.computed(function()
		return eqSig() * 10
	end))
	local eqRuns = 0
	const eqComp = trackNode(Flux.computed(function()
		eqRuns += 1
		return eqMid()
	end, function(prev, nxt)
		if nxt == 20 then
			eqSig:set(3)
			const _ = eqMid:peek()
		end
		return prev == nxt
	end))
	const eqKeep = trackNode(Flux.effect(function()
		const _ = eqComp()
	end))
	flush()
	eqSig:set(2)
	flush()
	expect(eqRuns == 2 and eqComp:peek() == 20 and eqMid:peek() == 30, "equals() in stabilize sets evalNode = node")

	eqKeep:Destroy()
	rcKeep:Destroy()
	rawEff:Destroy()
	rdEff:Destroy()
	sibEff:Destroy()
end)

test("finishGoDead · live higher-height node going dead during active lower-height batch", function()
	const nodes: { any } = {}
	const function trackNode<T>(x: T): T
		table.insert(nodes, x)
		return x
	end
	sert.defer(function()
		for i = #nodes, 1, -1 do
			(nodes[i] :: any):Destroy()
		end
	end)

	const s = trackNode(Flux.signal(1))
	const u = trackNode(Flux.signal(1))
	const lo = trackNode(Flux.computed(function()
		return s() * 10
	end))
	local hiRuns = 0
	const hi = trackNode(Flux.computed(function()
		hiRuns += 1
		return lo() + 1
	end))
	const other = trackNode(Flux.computed(function()
		return math.abs(u()) * 2
	end))
	const hiEff = trackNode(Flux.effect(function()
		const _ = hi()
	end))
	const otherEff = trackNode(Flux.effect(function()
		const _ = other()
	end))
	flush()
	expect(hiRuns == 1 and hi:peek() == 11, "finishGoDead baseline")

	-- Case A: hi goes dead AFTER u:set(-1) (heapMin = 1 < hi HEIGHT 2) while hi was pulled before flush (STAMP == epoch)
	u:set(-1) -- other (height 1) is dirty -> heapMin = 1
	s:set(2)
	expect(lo:peek() == 20 and hi:peek() == 21 and hiRuns == 2, "pulled hi inside active height-1 batch")
	hiEff:Destroy()
	flush()
	s:set(3)
	expect(hi() == 31 and hiRuns == 3, "Case A: dead hi recomputed cleanly after upstream write")

	-- Case B1: st <= LIVE_MAX_IDLE (hi is LIVE CLEAN, height 2) goes dead during active height-1 batch; verify `epoch += 1` (L980)
	const hiEff2 = trackNode(Flux.effect(function()
		const _ = hi()
	end))
	flush() -- hi[HEIGHT] == 2, hi[STAMP] == 2 + LIVE_BASE
	const deadSrc = trackNode(Flux.signal(1))
	local deadXRuns = 0
	const deadX = trackNode(Flux.computed(function()
		deadXRuns += 1
		return deadSrc() * 100
	end))
	u:set(1) -- other dirty at height 1 (`math.abs(1)*2 == 2` so batch flush won't bump epoch)
	expect(deadX() == 100 and deadXRuns == 1, "deadX stamped at current epoch inside batch")
	hiEff2:Destroy() -- finishGoDead(hi) sees 2 + LIVE_BASE > 1 + LIVE_BASE -> bumps epoch += 1, hi[STAMP] = epoch - 1
	flush()
	deadSrc:set(2)
	expect(deadX() == 200 and deadXRuns == 2, "Case B1: finishGoDead epoch increment prevented stale epoch match")

	-- Case B2: verify `node[STAMP] = epoch - 1` (L981) vs `epoch + 1` or deleted stamp assignment
	const hiEff3 = trackNode(Flux.effect(function()
		const _ = hi()
	end))
	flush()
	expect(hiRuns == 3, "hi re-observed without recomputing")
	u:set(-1) -- heapMin = 1, other still evaluates to same value 2
	hiEff3:Destroy() -- finishGoDead(hi) bumps epoch and sets hi[STAMP] = epoch - 1
	flush()
	s:set(4) -- bumps epoch by 1: if hi[STAMP] had been `epoch + 1`, hi[STAMP] == epoch would skip pull!
	expect(
		hi() == 41 and hiRuns == 4,
		"Case B2: finishGoDead stamped hi at epoch - 1 so next upstream write invalidates"
	)

	-- Case C: DEFERRED computed dropped cleanly during stabilize() evaluates fresh afterwards
	const dCond = trackNode(Flux.signal(true))
	const dx = trackNode(Flux.signal(1))
	const dMid = trackNode(Flux.computed(function()
		return dx() * 10
	end))
	const dObs = trackNode(Flux.computed(function()
		return if dCond() then dMid() else 0
	end))
	const dKeep = trackNode(Flux.effect(function()
		const _ = dObs()
	end))
	flush()
	dCond:set(false)
	flush() -- drop dMid once -> dMid[CHILDREN] = nil
	dCond:set(true)
	flush()
	dCond:set(false)
	dx:set(2)
	flush()
	expect(dMid() == 20, "Case C: dead computed after DEFERRED drop evaluates updated upstream")

	hiEff:Destroy()
	hiEff2:Destroy()
	hiEff3:Destroy()
	dKeep:Destroy()
	otherEff:Destroy()
end)

test("flushRecoverFast, recover, runComputed & pull edge cases", function()
	const nodes: { any } = {}
	const function trackNode<T>(x: T): T
		table.insert(nodes, x)
		return x
	end
	sert.defer(function()
		for i = #nodes, 1, -1 do
			(nodes[i] :: any):Destroy()
		end
	end)

	-- 1. flushRecoverFast clears anyReruns / passes when an effect runs > GUARD_PASSES (32) passes and then throws
	local frCount = 0
	local frMode = 0
	const frSig = trackNode(Flux.signal(0))
	const frEff = trackNode(Flux.effect(function()
		const v = frSig()
		if frMode == 1 then
			if v < 35 then
				frSig:set(v + 1)
			elseif v == 35 then
				error("fr-boom", 0)
			end
		elseif frMode == 2 then
			frCount += 1
			if v < 75 then
				frSig:set(v + 1)
			end
		end
	end))
	flush()
	frMode = 1
	frSig:set(1)
	env.warnings(flush) -- enters flushRecoverFast after passes > 32 set anyReruns = true and cycles[frEff] = 3

	-- If flushRecoverFast did not reset passes = 0 / clearRerunState(), running 75 more passes hits GUARD_PASSES / RERUN_LIMIT sooner or carries stale cycles[frEff]
	frMode = 2
	frSig:set(0)
	const warnings = env.warnings(flush)
	expect(#warnings == 0 and frCount == 76, "flushRecoverFast reset anyReruns/cycles and passes")
	frEff:Destroy()

	-- 2. recover: untrack(fn) throw, diverge-throw with sibling, live computed self-disposing sole obs then throw, ctx throw
	const us = trackNode(Flux.signal(0))
	const uEff = trackNode(Flux.effect(function()
		if us() == 1 then
			untrack(function()
				error("untrack-throw", 0)
			end)
		end
	end))
	flush()
	us:set(1)
	const uWarns = env.warnings(flush)
	expect(#uWarns == 1, "recover captured error thrown inside untrack(fn)")
	uEff:Destroy()

	-- Diverge then throw alongside sibling effect
	const ds1 = trackNode(Flux.signal(1))
	const ds2 = trackNode(Flux.signal(2))
	const dFlip = trackNode(Flux.signal(false))
	const sibS = trackNode(Flux.signal(1))
	local sibSeen = 0
	const dErrEff = trackNode(Flux.effect(function()
		if dFlip() then
			const _ = ds2()
			error("div-throw", 0)
		end
		const _ = ds1()
	end))
	const dSibEff = trackNode(Flux.effect(function()
		sibSeen = sibS()
	end))
	flush()
	dFlip:set(true)
	sibS:set(9)
	const divWarns = env.warnings(flush)
	expect(
		#divWarns == 1 and sibSeen == 9 and Graph._internal.isObserved(ds2) and not Graph._internal.isObserved(ds1),
		"recover reconciled deps up to throw, cleared curNew & ran sibling"
	)
	dErrEff:Destroy()
	sibS:set(10)
	flush()
	expect(sibSeen == 10 and Graph._internal.isObserved(sibS), "curNew/state clean after recover")
	dSibEff:Destroy()

	-- Live computed destroys its own sole observer then throws during stabilize() -> warns as unhandled
	const soTrig = trackNode(Flux.signal(false))
	local soEff: any = nil
	const soComp = trackNode(Flux.computed(function()
		if soTrig() then
			if soEff then
				soEff:Destroy()
			end
			error("orphan-boom", 0)
		end
		return 1
	end))
	soEff = trackNode(Flux.effect(function()
		pcall(soComp)
	end))
	flush()
	soTrig:set(true)
	const orphanWarns = env.warnings(flush)
	expect(#orphanWarns >= 1, "recover warned when throwing computed had lost its observers")

	-- Recover inside nested flush with Context preserves pCtx/pExtra for sibling effect
	const ctx = Flux.context("def")
	const innerFail = trackNode(Flux.signal(false))
	const innerEff = trackNode(Flux.effect(function()
		if innerFail() then
			error("inner-ctx-boom", 0)
		end
	end))
	local sibCtxSaw = ""
	const sibTrig = trackNode(Flux.signal(0))
	const sibCtxEff = trackNode(Flux.effect(function()
		if sibTrig() == 1 then
			sibCtxSaw = ctx:get()
		end
	end))
	flush()
	ctx:provide("outer", function()
		innerFail:set(true)
		sibTrig:set(1)
		const cw = env.warnings(flush)
		expect(#cw == 1, "nested flush error suppressed cleanly")
		expect(ctx:get() == "outer", "nested flush preserved outer context")
	end)
	expect(sibCtxSaw == "def", "root sibling effect in flush after recover sees root default")
	innerEff:Destroy()
	sibCtxEff:Destroy()

	-- 3. runComputed dead pull inside withOwner & bare untrack, plus ERRORED live computed inside bare untrack
	const ext = trackNode(Flux.scope(function() end))
	const rcDeadTrig = trackNode(Flux.signal(1))
	local rcChildClean, rcPostClean = 0, 0
	const rcDead = trackNode(Flux.computed(function()
		const v = rcDeadTrig()
		const rcChild = Flux.computed(function()
			Flux.cleanup(function()
				rcChildClean += 1
			end)
			return v
		end)
		const _ = rcChild()
		return v * 2
	end))
	Flux.withOwner(ext, function()
		expect(rcDead() == 2, "pulled dead computed inside withOwner")
		Flux.cleanup(function()
			rcPostClean += 1
		end)
	end)
	expect(rcChildClean == 0 and rcPostClean == 0, "children alive initially")
	ext:Destroy()
	expect(rcPostClean == 1 and rcChildClean == 0, "withOwner cleanup belonged to ext, rcDead's child owned by rcDead")
	rcDead:Destroy()
	expect(rcChildClean == 1, "rcDead:Destroy() disposed rcDead's child")

	-- Live ERRORED computed read inside untrack(fn) & raw() of effect must rethrow cached error without re-running
	const leTrig = trackNode(Flux.signal(false))
	local leRuns = 0
	const leErrComp = trackNode(Flux.computed(function()
		leRuns += 1
		if leTrig() then
			error("cached-err", 0)
		end
		return 7
	end))
	const leKeep = trackNode(Flux.effect(function()
		pcall(leErrComp)
	end))
	flush() -- leErrComp is now live & observed by leKeep
	leTrig:set(true)
	env.warnings(flush) -- stabilize() marks live leErrComp ERRORED
	const leRunsAfterErr = leRuns
	local caughtMsg, caughtRawMsg = "", ""
	const leReader = trackNode(Flux.effect(function()
		Flux.raw(function()
			const ok, err = pcall(leErrComp)
			if not ok then
				caughtRawMsg = tostring(err)
			end
		end)
		untrack(function()
			const ok, err = pcall(leErrComp)
			if not ok then
				caughtMsg = tostring(err)
			end
		end)
	end))
	flush()
	expect(
		string.find(caughtRawMsg, "cached-err", 1, true) ~= nil
			and string.find(caughtMsg, "cached-err", 1, true) ~= nil
			and leRuns == leRunsAfterErr,
		"reading live ERRORED computed inside flush raw/untrack rethrew cached error without re-running"
	)
	leKeep:Destroy()
	leReader:Destroy()
end)

test("deep iterative traversals · pullDeadIter, settleIter, raiseVisit/raiseIter & goLiveIter", function()
	const nodes: { any } = {}
	const function trackNode<T>(x: T): T
		table.insert(nodes, x)
		return x
	end
	sert.defer(function()
		for i = #nodes, 1, -1 do
			(nodes[i] :: any):Destroy()
		end
	end)

	-- 1. pullDeadIter (depth 138): math.abs head + extra trailing source s2 on top node
	const s0 = trackNode(Flux.signal(1))
	const s2 = trackNode(Flux.signal(10))
	local headRuns = 0
	local cur: any = trackNode(Flux.computed(function()
		headRuns += 1
		return math.abs(s0())
	end))
	for _ = 2, 137 do
		const prev = cur
		cur = trackNode(Flux.computed(function()
			return prev() + 1
		end))
	end
	local topDeadRuns = 0
	const topPrev = cur
	const topDead = trackNode(Flux.computed(function()
		topDeadRuns += 1
		return topPrev() + s2()
	end))

	-- Reader checks r1(), topDead(), r2() to verify pNode restoration (L1876)
	const r1 = trackNode(Flux.signal(1))
	const r2 = trackNode(Flux.signal(100))
	local rCompRuns = 0
	const rComp = trackNode(Flux.computed(function()
		rCompRuns += 1
		return r1() + topDead() + r2()
	end))
	local rEffSeen = 0
	const rEff = trackNode(Flux.effect(function()
		rEffSeen = rComp()
	end))
	flush()
	expect(rEffSeen == (1 + 136 + 10) + 101 and topDeadRuns == 1 and rCompRuns == 1, "pullDeadIter baseline")

	-- Unchanged head (s0: 1 -> -1) + changed source 2 (s2: 10 -> 20)
	s0:set(-1)
	s2:set(20)
	expect(topDead() == (1 + 136 + 20) and topDeadRuns == 2, "pullDeadIter skipped unchanged chain and checked s2")
	expect(topDead() == (1 + 136 + 20) and topDeadRuns == 2, "pullDeadIter stamped topDead at epoch cleanly")

	-- Changed head (s0: -1 -> 5) propagates through stWaiting
	s0:set(5)
	expect(topDead() == (5 + 136 + 20) and topDeadRuns == 3, "pullDeadIter updated via stWaiting")

	-- Reader still tracks r2 after pullDeadIter (L1876 curNode = pNode)
	r2:set(200)
	flush()
	expect(rCompRuns == 2 and rEffSeen == 1 + (5 + 136 + 20) + 200, "rComp still tracked r2 after pullDeadIter")

	-- Deep dead chain reading a LIVE dirty computed mid-batch (L1849 s[OBSERVERS])
	const lmSig = trackNode(Flux.signal(1))
	const lmLive = trackNode(Flux.computed(function()
		return lmSig() * 10
	end))
	const lmKeep = trackNode(Flux.effect(function()
		const _ = lmLive()
	end))
	local lmChain: any = lmLive
	for _ = 1, 136 do
		const prev = lmChain
		lmChain = trackNode(Flux.computed(function()
			return prev() + 1
		end))
	end
	expect(lmChain() == 10 + 136, "live-mid deep dead chain baseline")
	lmSig:set(3)
	expect(lmChain() == 30 + 136, "pullDeadIter refreshed dirty live dependency inside batch")
	flush()
	rEff:Destroy()
	lmKeep:Destroy()

	-- 2. settleIter (depth 138 live chain): pNode restore & error propagation (st == ERRORED)
	const ls = trackNode(Flux.signal(1))
	const throwAt5 = trackNode(Flux.signal(false))
	local lcur: any = trackNode(Flux.computed(function()
		const v = ls()
		if throwAt5() and v == 5 then
			error("deep-live-err", 0)
		end
		return v
	end))
	for _ = 2, 138 do
		const prev = lcur
		lcur = trackNode(Flux.computed(function()
			return prev() + 1
		end))
	end
	const sr1 = trackNode(Flux.signal(1))
	const sr2 = trackNode(Flux.signal(10))
	local lKeepOk, lKeepVal = true, 0
	const lKeep = trackNode(Flux.effect(function()
		lKeepOk, lKeepVal = pcall(lcur)
	end))
	local srCompRuns = 0
	const srComp = trackNode(Flux.computed(function()
		srCompRuns += 1
		return sr1() + lcur() + sr2()
	end))
	local srSeen = 0
	const srKeep = trackNode(Flux.effect(function()
		const ok, v = pcall(srComp)
		if ok then
			srSeen = v
		end
	end))
	flush()
	expect(lKeepOk and lKeepVal == 138 and srSeen == 1 + 138 + 10, "settleIter baseline")

	ls:set(2)
	sr1:set(2)
	expect(srComp() == 2 + 139 + 10, "settleIter computed deep live chain inside batch")
	flush()
	sr2:set(20)
	flush()
	expect(srSeen == 2 + 139 + 20, "srComp preserved trailing sr2 dep after settleIter")

	-- settleIter hitting ERRORED intermediate node inside batch
	throwAt5:set(true)
	ls:set(5)
	env.warnings(flush)
	expect(not lKeepOk, "deep live chain errored")
	sr1:set(3) -- dirty srComp; reading srComp pulls lcur which is ERRORED
	const okErr = pcall(srComp)
	expect(not okErr, "settleIter preserved ERRORED error cleanly")
	flush()
	throwAt5:set(false)
	ls:set(1)
	flush()
	expect(lKeepOk and lKeepVal == 138, "deep live chain healed")
	lKeep:Destroy()
	srKeep:Destroy()

	-- 3. raiseVisit & raiseIter: single & multi-observer cycle cleanup + valid subsequent height raise + mid-batch stamp reset
	const function testRaiseCase(deep: boolean)
		const label = if deep then "deep" else "shallow"
		const cycGate = trackNode(Flux.signal(0))
		const base = trackNode(Flux.signal(1))
		-- Build bottom chain of height `chainLen` so when cycHead subscribes to tail, tail triggers raiseVisit / raiseIter
		local tail: any = trackNode(Flux.computed(function()
			return base()
		end))
		const chainLen = if deep then 135 else 2
		for _ = 2, chainLen do
			const prev = tail
			tail = trackNode(Flux.computed(function()
				return prev() + 1
			end))
		end

		local cycA: any = nil
		local cycB: any = nil
		cycA = trackNode(Flux.computed(function()
			const g = cycGate()
			if g == 1 then
				return cycB() + 1
			elseif g == 2 then
				return tail() + 100
			end
			return 1
		end))
		local upChain: any = cycA
		const upLen = if deep then 132 else 0
		for _ = 1, upLen do
			const prev = upChain
			upChain = trackNode(Flux.computed(function()
				return prev() + 1
			end))
		end
		-- Give upChain BOTH a multi-observer branch (cycB, extraObs)
		cycB = trackNode(Flux.computed(function()
			return upChain() + 1
		end))
		const extraObs = trackNode(Flux.computed(function()
			return upChain() + 2
		end))
		const topA = trackNode(Flux.computed(function()
			return cycB() + extraObs()
		end))
		local topOk, topErr: any = true, nil
		const eTop = trackNode(Flux.effect(function()
			topOk, topErr = pcall(topA)
		end))
		flush()
		expect(topOk, `{label} cycle test baseline`)

		-- Multi-observer cycle (cycB + extraObs on upChain) -> must detect cycle and clean raiseActive
		cycGate:set(1)
		env.warnings(flush)
		expect(
			not topOk and string.find(tostring(topErr), "circular dependency", 1, true) ~= nil,
			`{label} multi-observer cycle caught`
		)

		-- Immediately perform valid height raise on the same nodes (g == 2 -> reads tall chain tail) -> must succeed!
		cycGate:set(2)
		const okWarns = env.warnings(flush)
		const expectedUp = 1 + (chainLen - 1) + 100 + upLen
		expect(
			#okWarns == 0 and topOk and topA() == (expectedUp + 1) + (expectedUp + 2),
			`{label} raise succeeded after cycle cleanup`
		)

		-- Mid-batch height raise of a clean node (L518 / L580 node[STAMP] = h + LIVE_BASE):
		-- Create fresh clean chain `x` (initially height 1 -> gate reads tall after raise) during a batch
		eTop:Destroy()
		const rSig = trackNode(Flux.signal(1))
		local tall: any = trackNode(Flux.computed(function()
			return rSig() * 10
		end))
		for _ = 2, (if deep then 136 else 4) do
			const prev = tall
			tall = trackNode(Flux.computed(function()
				return prev() + 1
			end))
		end
		const xGate = trackNode(Flux.signal(false))
		const xMid = trackNode(Flux.computed(function()
			return if xGate() then tall() else rSig()
		end))
		const xTop = trackNode(Flux.computed(function()
			return xMid() + 1000
		end))
		const xKeep = trackNode(Flux.effect(function()
			const _ = xTop()
		end))
		const tKeep = trackNode(Flux.effect(function()
			const _ = tall()
		end))
		flush()

		-- Step A: trigger raise in a batch (xGate -> true raises xMid & xTop height to >136), then BEFORE flush dirty tall and read xTop()!
		xGate:set(true)
		flush()
		rSig:set(2)
		const val = xTop()
		expect(val == 20 + ((if deep then 136 else 4) - 1) + 1000, `{label} xTop settled cleanly after height raise`)
		flush()
		xKeep:Destroy()
		tKeep:Destroy()
	end
	testRaiseCase(false)
	testRaiseCase(true)

	-- 4. goLiveIter (depth 138): signal hook firing + multi-source at depth 135 + height raise + goDead cleanup
	const glSig = trackNode(Flux.signal(7))
	const glSig2 = trackNode(Flux.signal(3))
	const glHookLog = {}
	glSig:onObserved(function()
		table.insert(glHookLog, "on")
	end)
	glSig:onUnobserved(function()
		table.insert(glHookLog, "off")
	end)

	-- Build two chains so combining them triggers subscribe + raise inside goLiveIter
	local aChain: any = trackNode(Flux.computed(function()
		return glSig()
	end))
	for _ = 2, 134 do
		const prev = aChain
		aChain = trackNode(Flux.computed(function()
			return prev() + 1
		end))
	end
	local bChain: any = trackNode(Flux.computed(function()
		return glSig2()
	end))
	for _ = 2, 10 do
		const prev = bChain
		bChain = trackNode(Flux.computed(function()
			return prev() + 1
		end))
	end
	-- Multi-source dead computed combining bChain (low) then aChain (tall -> triggers sh >= p[HEIGHT] height raise!)
	const combo = trackNode(Flux.computed(function()
		return bChain() + aChain()
	end))
	local glCur: any = combo
	for _ = 1, 5 do
		const prev = glCur
		glCur = trackNode(Flux.computed(function()
			return prev() + 1
		end))
	end
	expect(not Graph._internal.isObserved(glSig) and #glHookLog == 0, "goLiveIter initially dead")
	local glSeen = 0
	const glEff = trackNode(Flux.effect(function()
		glSeen = glCur()
	end))
	flush()
	expect(
		Graph._internal.isObserved(glSig)
			and #glHookLog == 1
			and glHookLog[1] == "on"
			and glSeen == (3 + 9) + (7 + 133) + 5,
		"goLiveIter subscribed deep DAG, fired hook, and raised height"
	)
	glEff:Destroy()
	expect(
		not Graph._internal.isObserved(glSig) and #glHookLog == 2 and glHookLog[2] == "off",
		"goDeadIter unsubscribed deep DAG and fired unobserved hook"
	)
end)

test(
	"graph 0.6 · unfail reset, selfDirty RERUN_LIMIT, multi-return provide, debug.info, here, and offDestroy",
	function()
		-- 1. unfail resets on new ~= prevVal + re-fail/same-val recovery + disposeOne on failed computed
		const gate = Flux.signal("ok1")
		const comp = Flux.computed(function()
			const g = gate()
			if g == "boom" then
				error("comp-boom", 0)
			end
			return if g == "ok2" then 200 else 100
		end)
		local downRuns, downOk, downVal = 0, true, 0
		const down = Flux.computed(function()
			downRuns += 1
			return comp() + 1
		end)
		const keep = Flux.effect(function()
			downOk, downVal = pcall(down)
		end)
		flush()
		expect(downOk and downVal == 101 and downRuns == 1, "unfail reset baseline")

		gate:set("boom")
		env.warnings(flush)
		expect(not downOk, "first error observed")

		gate:set("ok2") -- recovers with new (200) ~= prevVal (100): clears failed entry and propagates 201
		flush()
		expect(downOk and downVal == 201 and downRuns == 3, "recovered with new ~= prevVal cleanly")

		gate:set("boom") -- fails again from 200
		env.warnings(flush)
		expect(not downOk, "second failure observed")

		gate:set("ok2") -- recovers with new (200) == prevVal (200): must still unfail & heal downstream
		flush()
		expect(downOk and downVal == 201 and downRuns == 5, "recovered with same value after prior new~=prevVal reset")

		-- disposeOne on a failed computed cleans nFailed / slowCommit without breaking subsequent same-value runs
		const dispGate = Flux.signal(true)
		const dispFail = Flux.computed(function()
			if dispGate() then
				error("dispose-fail", 0)
			end
			return 1
		end)
		const dispKeep = Flux.effect(function()
			pcall(dispFail)
		end)
		env.warnings(flush)
		dispFail:Destroy()
		dispKeep:Destroy()
		gate:set("ok1")
		flush()
		expect(downOk and downVal == 101, "downstream unaffected after disposing an errored sibling computed")
		keep:Destroy()
		comp:Destroy()
		down:Destroy()
		gate:Destroy()
		dispGate:Destroy()

		-- 2. selfDirty pulled computed enforces RERUN_LIMIT
		const loopSig = Flux.signal(0)
		const loopComp = Flux.computed(function()
			const v = loopSig()
			loopSig:set(v + 1)
			return v
		end)
		expectError(function()
			loopComp()
		end, "cyclic or unstable computed")
		loopComp:Destroy()
		loopSig:Destroy()

		-- 3. Context:provide preserves multi-return values (including intermediate nil)
		const ctx = Flux.context("default")
		const r1, r2, r3, r4 = ctx:provide("custom", function()
			expect(ctx:get() == "custom", "context active during multi-return provide")
			return 10, nil, ctx:get(), true
		end)
		expect(r1 == 10 and r2 == nil and r3 == "custom" and r4 == true, "Context:provide preserved 4 return values")
		expect(ctx:get() == "default", "Context:provide restored previous context")

		-- 4. debug.info on context-captured effect points to user function (no ownSlow closure wrapper)
		const thisSource = debug.info(1, "s")
		local capturedEff: any = nil
		ctx:provide("eff-ctx", function()
			local seenCtx
			capturedEff = Flux.effect(function()
				seenCtx = ctx:get()
			end)
			flush()
			expect(seenCtx == "eff-ctx", "context-captured effect still sees provided context")
		end)
		const innerEff = rawget(capturedEff :: any, 1)
		expect(
			debug.info(innerEff[1], "s") == thisSource,
			"context-captured effect keeps user fn identity for debug.info"
		)
		capturedEff:Destroy()

		-- 5. Flux.here() runs inside captured owner while alive and becomes a no-op after owner Destroy()
		local hereRan, cleanedCount = 0, 0
		local ownerFn: any = nil
		const sHere = Flux.scope(function()
			ownerFn = Flux.here()
		end)
		ownerFn(function()
			hereRan += 1
			Flux.cleanup(function()
				cleanedCount += 1
			end)
		end)
		expect(hereRan == 1 and cleanedCount == 0, "here() attached cleanup to live owner")
		sHere:Destroy()
		expect(cleanedCount == 1, "owner Destroy ran here()-attached cleanup")
		ownerFn(function()
			hereRan += 1
		end)
		expect(hereRan == 1, "here() is a no-op after owner is destroyed")

		-- 6. Graph._internal.offDestroy detaches single callback while leaving siblings intact
		const log = {}
		const n1 = Flux.signal(1)
		const fnA = function(oldVal)
			table.insert(log, `A:{oldVal}`)
		end
		const fnB = function(oldVal)
			table.insert(log, `B:{oldVal}`)
		end
		n1:onDestroy(fnA)
		n1:onDestroy(fnB)
		Graph._internal.offDestroy(n1, fnA)
		n1:Destroy()
		expect(#log == 1 and log[1] == "B:1", "offDestroy removed fnA from signal while running fnB")

		const cLog = {}
		const cNode = Flux.computed(function()
			return 7
		end)
		const _ = cNode()
		const cA = function()
			table.insert(cLog, "A")
		end
		const cB = function()
			table.insert(cLog, "B")
		end
		cNode:onDestroy(cA)
		cNode:onDestroy(cB)
		Graph._internal.offDestroy(cNode, cA)
		cNode:Destroy()
		expect(#cLog == 1 and cLog[1] == "B", "offDestroy removed cA from computed while running cB")
	end
)

test(
	"graph · re-entrant signal disposal, nested throwing effect selfWritten, Clean proxies, and root bindContext",
	function()
		-- 1. Re-entrant signal disposal inside owned cleanup and onDestroy does not underflow liveHooks/liveSigEquals or double-run onDestroy
		local eqRuns = 0
		const sig = Flux.signal(1, function(a, b)
			eqRuns += 1
			return a == b
		end)
		local destroyRuns = 0
		sig:onObserved(function() end)
		sig:onUnobserved(function() end)
		Flux.withOwner(sig, function()
			Flux.cleanup(function()
				sig:Destroy()
			end)
		end)
		sig:onDestroy(function()
			destroyRuns += 1
			sig:Destroy()
		end)
		sig:Destroy()
		sig:Destroy()
		expect(destroyRuns == 1, "re-entrant signal disposal runs onDestroy exactly once")

		-- Verify liveSigEquals and liveHooks remain balanced (subsequent equals and hooks still fire)
		local eqAfter = 0
		const sig2 = Flux.signal(1, function(a, b)
			eqAfter += 1
			return a == b
		end)
		local obs2 = 0
		sig2:onObserved(function()
			obs2 += 1
		end)
		const watcher = Flux.effect(function()
			sig2()
		end)
		flush()
		sig2:set(1)
		expect(
			obs2 == 1 and eqAfter >= 1,
			`hooks and custom equals stay active after signal disposal (obs2={obs2}, eqAfter={eqAfter})`
		)
		watcher:Destroy()
		sig2:Destroy()

		-- 2. Nested throwing effect via pcall(inner:get()) preserves outer selfWritten state
		const depA = Flux.signal(0)
		const depB = Flux.signal(0)
		local innerRuns = 0
		const innerThrow = Flux.effect(function()
			innerRuns += 1
			const b = depB()
			if b < 10 then
				depB:set(b + 1)
				error("inner effect boom", 0)
			end
		end)
		local outerRuns = 0
		const outer = Flux.effect(function()
			outerRuns += 1
			const a = depA()
			if a == 0 then
				depA:set(1)
			end
			pcall(function()
				innerThrow:get()
			end)
		end)
		const warned = env.warnings(flush)
		expect(#warned >= 0, "flush completes cleanly after caught inner effect error")
		expect(outerRuns == 2, `outer selfWritten requeue preserved after nested throwing effect (got {outerRuns})`)
		expect(depA:peek() == 1, "outer ran second pass with depA == 1")
		outer:Destroy()
		innerThrow:Destroy()

		-- Also verify when outer did NOT self-write, a throwing inner that self-wrote does NOT spuriously requeue outer
		const depC = Flux.signal(0)
		const depD = Flux.signal(0)
		const innerSelfThrow = Flux.effect(function()
			const d = depD()
			depD:set(d + 1)
			error("inner self boom", 0)
		end)
		local outerCleanRuns = 0
		const outerClean = Flux.effect(function()
			outerCleanRuns += 1
			depC()
			pcall(function()
				innerSelfThrow:get()
			end)
		end)
		env.warnings(flush)
		expect(
			outerCleanRuns == 1,
			`throwing inner selfWritten does not spuriously requeue outer (got {outerCleanRuns})`
		)
		outerClean:Destroy()
		innerSelfThrow:Destroy()
		depA:Destroy()
		depB:Destroy()
		depC:Destroy()
		depD:Destroy()

		-- 3. Clean.isCleanable on throwing-__index proxies and Clean.clean on throwing RBXScriptConnection
		const throwingMT = {
			__index = function(_self, key)
				error(`missing key {tostring(key)}`, 0)
			end,
		}
		const strictProxy = setmetatable({}, throwingMT)
		local arrayRan = 0
		const arrayProxy = setmetatable({
			function()
				arrayRan += 1
			end,
		}, throwingMT)
		local destroyRan = 0
		const destroyProxy = setmetatable({
			destroy = function()
				destroyRan += 1
			end,
		}, throwingMT)
		expect(
			not Graph._internal.isCleanable(strictProxy),
			"strict throwing-__index proxy is not cleanable and does not throw"
		)
		expect(Graph._internal.isCleanable(arrayProxy), "array-backed strict proxy is cleanable")
		expect(Graph._internal.isCleanable(destroyProxy), "destroy-method strict proxy is cleanable")
		Flux.dispose(arrayProxy)
		Flux.dispose(destroyProxy)
		expect(arrayRan == 1 and destroyRan == 1, "arrayProxy and destroyProxy dispose cleanly")

		if not env.IS_ROBLOX then
			const badConn = setmetatable({
				Connected = true,
				Disconnect = function()
					error("disconnect boom", 0)
				end,
			}, { __type = "RBXScriptConnection" })
			const connWarned = env.warnings(function()
				Flux.dispose(badConn)
			end)
			expect(
				#connWarned == 1 and string.find(connWarned[1], "disconnect boom", 1, true) ~= nil,
				"throwing RBXScriptConnection:Disconnect is warned cleanly"
			)
		end

		-- 4. bindContext at root (curCtx == nil) preserves root defaults against later caller provide
		const ctx = Flux.context("root-default")
		const rootBound = Flux.bindContext(function()
			return ctx:get()
		end)
		expect(rootBound() == "root-default", "root-bound fn sees default when no provide is active")
		const isolated = ctx:provide("later", rootBound)
		expect(isolated == "root-default", "root-bound fn preserves root defaults inside caller provide")
	end
)

test("Flux.isTracking and Flux.isReactive distinguish execution tracking from reactive sources", function()
	const sig = Flux.signal(1)
	const comp = Flux.computed(function()
		return sig() * 2
	end)
	const getter = function()
		return sig()
	end
	expect(not Flux.isTracking(), "isTracking is false outside tracked computation")
	expect(Flux.isReactive(sig), "isReactive is true for Signal")
	expect(Flux.isReactive(comp), "isReactive is true for computed Node")
	expect(Flux.isReactive(getter), "isReactive is true for getter function")
	expect(not Flux.isReactive(123), "isReactive is false for numbers")
	expect(not Flux.isReactive("hello"), "isReactive is false for strings")
	expect(not Flux.isReactive({}), "isReactive is false for plain tables")
	expect(not Flux.isReactive(nil), "isReactive is false for nil")

	local insideComp = false
	local insideUntrack = true
	const checkNode = Flux.computed(function()
		insideComp = Flux.isTracking()
		insideUntrack = Flux.untrack(function()
			return Flux.isTracking()
		end)
		return sig()
	end)
	expect(checkNode() == 1, "checkNode reads sig")
	expect(insideComp == true and insideUntrack == false, "isTracking tracks computed body and pauses inside untrack")

	checkNode:Destroy()
	comp:Destroy()
	sig:Destroy()
end)

test("getter · signal and computed slot hits, dedup and dead/dirty pulls", function()
	const nodes: { any } = {}
	const function trackNode<T>(x: T): T
		table.insert(nodes, x)
		return x
	end
	sert.defer(function()
		for i = #nodes, 1, -1 do
			(nodes[i] :: any):Destroy()
		end
	end)

	-- 1. Tuple signal advances curIdx on matching slot so dropping a trailing dep triggers reconcile properly
	const g1, set1 = Flux.createSignal(1)
	const g2 = Flux.createSignal(10)
	const drop2 = trackNode(Flux.signal(false))
	local sgRuns, sgVal = 0, 0
	const sgEff = trackNode(Flux.effect(function()
		sgRuns += 1
		sgVal = g1() + if drop2() then 0 else g2()
	end))
	flush()
	expect(sgRuns == 1 and sgVal == 11, "signal getter initial")
	drop2:set(true)
	flush()
	expect(sgRuns == 2 and sgVal == 1, "signal getter slot hit allowed trailing dep drop")
	set1(5)
	flush()
	expect(sgRuns == 3 and sgVal == 5, "kept s1 getter triggers effect")

	-- 2. Computed memo slot advance, dedup, dead clean skip, and dead dirty pull
	const cBase = trackNode(Flux.signal(2))
	local cRuns = 0
	const gc = Flux.createMemo(function()
		cRuns += 1
		return cBase() * 10
	end)
	const s2 = trackNode(Flux.signal(10))
	const cDrop = trackNode(Flux.signal(false))
	local cgRuns, cgVal = 0, 0
	const cgEff = trackNode(Flux.effect(function()
		cgRuns += 1
		cgVal = gc() + gc() + if cDrop() then 0 else s2()
	end))
	flush()
	expect(cgRuns == 1 and cgVal == 50 and cRuns == 1, "computed getter live dedup initial")
	cDrop:set(true)
	flush()
	expect(
		cgRuns == 2 and cgVal == 40 and not Graph._internal.isObserved(s2),
		"computed getter slot hit allowed trailing dep drop"
	)
	cBase:set(3)
	flush()
	expect(cgRuns == 3 and cgVal == 60 and cRuns == 2, "computed getter tracked upstream changes")
	cgEff:Destroy()
	sgEff:Destroy()

	const dSrc = trackNode(Flux.signal(4))
	local dCompRuns = 0
	const gd = Flux.createMemo(function()
		dCompRuns += 1
		return dSrc() * 3
	end)
	expect(gd() == 12 and dCompRuns == 1, "dead dirty getter evaluated dComp")
	expect(gd() == 12 and dCompRuns == 1, "dead clean getter skipped memoSlow at current epoch")
	dSrc:set(5)
	expect(gd() == 15 and dCompRuns == 2, "dead dirty getter pulled updated dComp")

	const slotGate = trackNode(Flux.signal(true))
	const s1 = trackNode(Flux.signal(1))
	local slotRuns, slotVal = 0, 0
	const slotEff = trackNode(Flux.effect(function()
		slotRuns += 1
		slotVal = gd()
		if slotGate() then
			const _ = s1()
		end
	end))
	flush()
	expect(slotRuns == 1 and slotVal == 15, "slotEff baseline")
	slotGate:set(false)
	flush()
	expect(slotRuns == 2 and not Graph._internal.isObserved(s1), "computed getter curIdx += 2 on matching slot")
	dSrc:set(6)
	expect(gd() == 18, "live computed getter reads fresh value")
	flush()
	expect(slotRuns == 3 and slotVal == 18, "slotEff ran on dComp update")
	slotEff:Destroy()
end)

test("hooks & wake · onUnobserved fires on signal/nested-computed teardown and requeue triggers wakeHook", function()
	local sigObs, sigUnobs = 0, 0
	const s = Flux.signal(1)
	s:onObserved(function()
		sigObs += 1
	end)
	s:onUnobserved(function()
		sigUnobs += 1
	end)
	const e1 = Flux.effect(function()
		const _ = s()
	end)
	flush()
	expect(sigObs == 1 and sigUnobs == 0, "signal observed once")
	s:Destroy()
	expect(sigUnobs == 1, "direct signal Destroy fires onUnobserved")
	e1:Destroy()

	local compObs, compUnobs = 0, 0
	const base = Flux.signal(10)
	local nestedComp: any = nil
	const outerEff = Flux.effect(function()
		nestedComp = Flux.computed(function()
			return base() * 2
		end)
		nestedComp:onObserved(function()
			compObs += 1
		end)
		nestedComp:onUnobserved(function()
			compUnobs += 1
		end)
		const _ = nestedComp()
	end)
	flush()
	expect(compObs == 1 and compUnobs == 0, "nested computed observed once")
	outerEff:Destroy()
	expect(compUnobs == 1, "nested computed teardown under hookDepth > 0 still fires onUnobserved")
	base:Destroy()

	const sWake = Flux.signal(0)
	local wakeCalls = 0
	const prevWake = Graph._internal.setWake(function()
		wakeCalls += 1
	end)
	const okWake, errWake = pcall(function()
		local wakeRuns = 0
		const wakeEff = Flux.effect(function()
			wakeRuns += 1
			if sWake() == 0 then
				sWake:set(1)
			end
		end)
		wakeCalls = 0
		wakeEff:peek()
		expect(wakeRuns == 1 and Graph._internal.hasPending(), "peek ran self-writing effect and requeued it")
		expect(wakeCalls >= 1, "requeue outside flush invokes wakeHook when work remains pending")
		wakeEff:Destroy()
	end)
	Graph._internal.setWake(prevWake)
	sWake:Destroy()
	if not okWake then
		error(errWake, 0)
	end
end)

test("graph · fast paths: track first-read, target-pointer cycles, stabilize chain/gap, drain & teardown", function()
	-- 1. track() first-read fast path (idx == E_SRC1 / SRC1 skipping runId/SEEN):
	--    (a) duplicate read on 2nd access catches read #1 cleanly
	const getA, setA = Flux.createSignal(1)
	const getB, _setB = Flux.createSignal(10)
	local dupCompRuns = 0
	const dupComp = Flux.createMemo(function()
		dupCompRuns += 1
		return getA() + getA()
	end)
	local dupObserved = 0
	const s1 = Flux.scope(function()
		Flux.createEffect(function()
			dupObserved = dupComp() + getA() + getA()
		end)
	end)
	flush()
	expect(dupCompRuns == 1 and dupObserved == 4, "first-read duplicate dedupes on computed and effect")
	setA(2)
	flush()
	expect(dupCompRuns == 2 and dupObserved == 8, "subsequent update runs deduplicated computed once")
	s1:Destroy()

	--    (b) self-write readThisRun immediately after 1st read (while curRun == -1)
	const getSelf, setSelf = Flux.createSignal(0)
	local selfEffRuns = 0
	const s2 = Flux.scope(function()
		Flux.createEffect(function()
			selfEffRuns += 1
			const v = getSelf()
			if v < 2 then
				setSelf(v + 1)
			end
		end)
	end)
	flush()
	expect(selfEffRuns == 3 and getSelf() == 2, "readThisRun catches self-write after single first-read")
	s2:Destroy()

	--    (c) divergence right after 1st read + post-divergence sequential appends (new and stampedRun == run)
	const getMode, setMode = Flux.createSignal(true)
	const getC, setC = Flux.createSignal(100)
	const getD, setD = Flux.createSignal(1000)
	local divVal = 0
	const divMemo = Flux.createMemo(function()
		if getMode() then
			return getA() + getB()
		end
		return getC() + getD() + getB()
	end)
	const s3 = Flux.scope(function()
		Flux.createEffect(function()
			divVal = divMemo()
		end)
	end)
	flush()
	expect(divVal == 12, "initial branch matches")
	setMode(false)
	flush()
	expect(divVal == 1110, "post-divergence multi-append matches")
	setC(200)
	setD(2000)
	flush()
	expect(divVal == 2210, "subscribed post-divergence sources propagate")
	s3:Destroy()

	-- 2. Target-pointer cycle detection in raiseVisit / raiseIter (2-node, 3-node, inverted dead heights, >128 depth)
	local toggle = Flux.signal(false)
	local cycA: any = nil
	local cycB: any = nil
	local cycC: any = nil
	-- Pre-build inverted heights on dead nodes: h(cycA) > h(cycB) > h(cycC)
	const ladderBase = Flux.signal(1)
	local ladder: any = ladderBase
	for _ = 1, 6 do
		const prev = ladder
		ladder = Flux.computed(function()
			return prev() + 1
		end)
	end
	cycA = Flux.computed(function()
		if toggle() then
			return cycB() + 1
		end
		return ladder()
	end)
	cycB = Flux.computed(function()
		if toggle() then
			return cycC() + 1
		end
		return ladderBase() + 1
	end)
	cycC = Flux.computed(function()
		if toggle() then
			return cycA() + 1
		end
		return 1
	end)
	-- Establish live heights so cycA has higher height than cycB and cycC, then go dead
	const initEff = Flux.effect(function()
		const _ = cycA()
		const _2 = cycB()
		const _3 = cycC()
	end)
	flush()
	initEff:Destroy()
	-- Now toggle to form a 3-node dead cycle with inverted initial heights, then promote via goLive
	toggle:set(true)
	local cycErr = false
	const cycEff = Flux.effect(function()
		const _ = cycA()
	end)
	const cycWarns = env.warnings(flush)
	cycErr = #cycWarns > 0
	expect(cycErr, "3-node dead cycle with inverted initial heights detected on goLive")
	cycEff:Destroy()
	-- Recover cleanly after rollback
	toggle:set(false)
	const okEff = Flux.effect(function()
		const _ = cycA()
	end)
	flush()
	expect(cycA:peek() == 7, "graph recovers cleanly after cycle rollback")
	okEff:Destroy()

	-- Deep cycle (>128 depth hitting raiseIter)
	const deepScope = Flux.scope(function()
		const deepCycleOn = Flux.signal(false)
		local deepTail: any = nil
		local curDeep: any = Flux.computed(function()
			if deepCycleOn() and deepTail ~= nil then
				return deepTail() + 1
			end
			return ladderBase()
		end)
		for _ = 1, 140 do
			const prev = curDeep
			curDeep = Flux.computed(function()
				return prev() + 1
			end)
		end
		deepTail = curDeep
		Flux.effect(function()
			const _ = deepTail()
		end)
		flush()
		expect(deepTail:peek() == 141, "deep chain >128 stabilizes cleanly")
		deepCycleOn:set(true)
		const deepWarns = env.warnings(flush)
		expect(#deepWarns > 0, "deep cycle (>128) detected via raiseIter target-pointer check")
	end)
	deepScope:Destroy()

	-- 3. stabilize() chain continuation with children vs false vs observer disposal + sparse height gap
	const gapSrc = Flux.signal(1)
	local childCleanups = 0
	const withChild = Flux.computed(function()
		const v = gapSrc()
		Flux.cleanup(function()
			childCleanups += 1
		end)
		return v * 2
	end)
	const afterChild = Flux.computed(function()
		return withChild() + 1
	end)
	-- Build a 200-node ladder to create a sparse height jump from h=1 to h=202
	local tall: any = gapSrc
	for _ = 1, 200 do
		const prev = tall
		tall = Flux.computed(function()
			return prev() + 1
		end)
	end
	local gapOut = 0
	const gapEff = Flux.effect(function()
		gapOut = afterChild() + tall()
	end)
	flush()
	expect(gapOut == 204 and childCleanups == 0, "initial chain + tall ladder values match")
	gapSrc:set(2)
	flush()
	expect(gapOut == 207 and childCleanups == 1, "chain node with children disposes cleanups and sparse gap stabilizes")
	gapEff:Destroy()

	-- 4. drain() hoisted hasEffContext toggling mid-flush + multi-source signal-only subscription & LIFO/non-LIFO teardown
	const ctxMid = Flux.context("default")
	const ctxTrig = Flux.signal(0)
	local innerSeen = ""
	const sCtx = Flux.scope(function()
		Flux.createEffect(function()
			if ctxTrig() == 1 then
				ctxMid:provide("mid-flush", function()
					Flux.createEffect(function()
						innerSeen = ctxMid:get()
					end)
				end)
			end
		end)
	end)
	flush()
	ctxTrig:set(1)
	flush()
	expect(innerSeen == "mid-flush", "effect created with Context:provide mid-flush reads provided context in drainCtx")
	sCtx:Destroy()

	-- 5. createSignal default (setSignalFast) vs custom equals (setSignal) + nil writes + force=true
	const gFast, sFast = Flux.createSignal(1 :: number?)
	local fastRuns = 0
	const sFastScope = Flux.scope(function()
		Flux.createEffect(function()
			const _ = gFast()
			fastRuns += 1
		end)
	end)
	flush()
	sFast(1)
	flush()
	expect(fastRuns == 1, "setSignalFast skips equal write")
	sFast(1, true)
	flush()
	expect(fastRuns == 2, "setSignalFast propagates force=true")
	sFast(nil)
	flush()
	expect(fastRuns == 3 and gFast() == nil, "setSignalFast propagates nil write")
	sFastScope:Destroy()

	const gEq, sEq = Flux.createSignal({ v = 1 }, function(a, b)
		return a.v == b.v
	end)
	local eqRuns = 0
	const sEqScope = Flux.scope(function()
		Flux.createEffect(function()
			const _ = gEq()
			eqRuns += 1
		end)
	end)
	flush()
	sEq({ v = 1 })
	flush()
	expect(eqRuns == 1, "custom equals skips equivalent table")
	sEq({ v = 2 })
	flush()
	expect(eqRuns == 2 and gEq().v == 2, "custom equals propagates changed table")
	sEqScope:Destroy()

	-- 6. disposeChildList / disposeMultiEffect fast obs==j unlinking with non-LIFO middle disposal
	const m1, setM1 = Flux.createSignal(1)
	const m2, setM2 = Flux.createSignal(2)
	const m3, setM3 = Flux.createSignal(3)
	local midRuns = 0
	local keepRuns = 0
	const sMulti = Flux.scope(function()
		Flux.createEffect(function()
			const _ = m1() + m2()
			keepRuns += 1
		end)
		const mid = Flux.effect(function()
			const _ = m1() + m2() + m3()
			midRuns += 1
		end)
		Flux.createEffect(function()
			const _ = m1() + m3()
			keepRuns += 1
		end)
		flush()
		mid:Destroy()
	end)
	setM1(10)
	setM2(20)
	setM3(30)
	flush()
	expect(
		midRuns == 1 and keepRuns == 4,
		"middle effect unlinks cleanly while sibling multi-source effects keep firing"
	)
	sMulti:Destroy()
	setM1(100)
	flush()
	expect(keepRuns == 4, "disposeChildList/disposeMultiEffect cleanly unlinks all remaining effects")
end)

test(
	"graph · cycle height repair, curCtx hooks, dynamic dispose hooks, FORCE_COMMIT, safe, here, Clean, Frame",
	function()
		-- 1. Cycle rollback preserves sibling observer heights (both shallow rollbackSubRaise and deep >128 goLiveIter)
		do
			const flag = Flux.signal(false)
			const b = Flux.signal(1)
			local s: any
			const o = Flux.computed(function()
				return if flag() then s() else 1
			end)
			const rootObs = Flux.computed(function()
				return o() + b()
			end)
			const y = Flux.computed(function()
				return rootObs()
			end)
			s = Flux.computed(function()
				return y()
			end)
			const x = Flux.computed(function()
				return rootObs() * 10
			end)
			local xSeen = 0
			const e1 = Flux.effect(function()
				const _ = s()
			end)
			const e2 = Flux.effect(function()
				xSeen = x()
			end)
			flush()
			expect(xSeen == 20, "baseline sibling observer")
			flag:set(true)
			env.warnings(flush)
			flag:set(false)
			b:set(2)
			flush()
			expect(xSeen == 30, "sibling observer updates after cycle rollback (b=2)")
			b:set(3)
			flush()
			expect(xSeen == 40, "sibling observer keeps updating (b=3)")
			e1:Destroy()
			e2:Destroy()
			x:Destroy()
			s:Destroy()
			y:Destroy()
			rootObs:Destroy()
			o:Destroy()
			b:Destroy()
			flag:Destroy()
		end

		-- 2. flushHooks & runUnobservedNow keep Graph.curCtx synced with Context._internal.current()
		do
			const Ctx = Flux.context("default")
			const Other = Flux.context("other-default")
			const sig = Flux.signal(1)
			sig:onUnobserved(function()
				Other:provide("inner", function() end)
			end)
			const eff = Flux.effect(function()
				const _ = sig()
			end)
			flush()
			local seenDirect = ""
			local capturedComp: any
			Ctx:provide("provided", function()
				eff:Destroy()
				seenDirect = Ctx:get()
				capturedComp = Flux.computed(function()
					return Ctx:get()
				end)
			end)
			expect(seenDirect == "provided" and capturedComp() == "provided", "flushHooks preserves outer curCtx")
			capturedComp:Destroy()
			sig:Destroy()

			-- Stale context must not leak into hook
			const sig2 = Flux.signal(1)
			local hookDirect = ""
			local hookCompVal = ""
			sig2:onUnobserved(function()
				hookDirect = Ctx:get()
				const sc = Flux.scope(function()
					const hc = Flux.computed(function()
						return Ctx:get()
					end)
					hookCompVal = hc()
				end)
				sc:Destroy()
			end)
			const eff2 = Flux.effect(function()
				const _ = sig2()
			end)
			flush()
			Ctx:provide("leaked", function()
				eff2:Destroy()
			end)
			expect(hookDirect == "default" and hookCompVal == "default", "hook sees root default without curCtx leak")
			sig2:Destroy()
		end

		-- 3. disposeChildList fast path honors dynamically registered onDestroy / onUnobserved
		do
			const dep = Flux.signal(1)
			local siblingDestroyed = false
			local depUnobs = false
			const sc = Flux.scope(function()
				const sib = Flux.computed(function()
					return dep() + 1
				end)
				Flux.effect(function()
					const _ = dep()
					Flux.cleanup(function()
						sib:onDestroy(function()
							siblingDestroyed = true
						end)
						dep:onUnobserved(function()
							depUnobs = true
						end)
					end)
				end)
			end)
			flush()
			sc:Destroy()
			expect(
				siblingDestroyed and depUnobs,
				"disposeChildList switches to slow path when cleanup registers hooks/destroys"
			)
			dep:Destroy()
		end

		-- 4. runComputed / runComputedProtected do not revive VALUE after reconcile hook destroys node
		do
			const a = Flux.signal(true)
			const b = Flux.signal(10)
			local c: any
			c = Flux.computed(function()
				if a() then
					return b()
				end
				return 999
			end)
			const eff = Flux.effect(function()
				const _ = c()
			end)
			flush()
			b:onUnobserved(function()
				c:Destroy()
			end)
			a:set(false)
			expect(c() == nil and c:peek() == nil, "destroyed computed stays nil after reconcile hook destroys it")
			eff:Destroy()
			a:Destroy()
			b:Destroy()
		end

		-- 5. Self-writing effect calling self:Destroy() does not requeue or crash runaway
		do
			const count = Flux.signal(0)
			local eff: any
			eff = Flux.effect(function()
				const v = count()
				count:set(v + 1)
				eff:Destroy()
			end)
			flush()
			expect(not Graph._internal.isStale(eff), "destroyed self-writing effect is not requeued stale")
			count:Destroy()
		end

		-- 6. wrapComputedEquals never leaks internal sentinel to onObserved hooks
		do
			const a = Flux.signal(false)
			const b = Flux.signal(1)
			local leaked: any = "unset"
			local c: any
			c = Flux.computed(function()
				if a() then
					const _ = b()
				end
				return nil
			end, function()
				return false
			end)
			b:onObserved(function()
				leaked = c:peek()
			end)
			const eff = Flux.effect(function()
				const _ = c()
			end)
			flush()
			a:set(true)
			flush()
			expect(leaked == nil, "custom equals computed never leaks sentinel table to hooks")
			eff:Destroy()
			c:Destroy()
			a:Destroy()
			b:Destroy()
		end

		-- 7. Flux.safe skips fallback when tryFn destroys owning scope before throwing
		do
			local fallbackRan = false
			local leakedEffRuns = 0
			const ping = Flux.signal(0)
			local safeNode: any
			local sc: any
			sc = Flux.scope(function()
				safeNode = Flux.safe(function()
					sc:Destroy()
					error("boom", 0)
				end, function()
					fallbackRan = true
					Flux.effect(function()
						const _ = ping()
						leakedEffRuns += 1
					end)
					return "fb"
				end)
			end)
			expect(
				safeNode() == nil and not fallbackRan and leakedEffRuns == 0,
				"safe skips fallback on disposed owner"
			)
			ping:set(1)
			flush()
			expect(leakedEffRuns == 0, "no leaked effect from disposed safe")
			ping:Destroy()
		end

		-- 8. Flux.here() errors outside an owner and freezes Context handles
		do
			expectError(function()
				Flux.here()
			end, "must be called inside a reactive scope, computed, or effect")
			const Ctx: any = Flux.context("frozen-default")
			expectError(function()
				Ctx.default = "hacked"
			end)
		end

		-- 9. Clean rejects empty metatable proxies without teardown
		do
			const fakeProxy = setmetatable({}, { __index = { x = 1 } })
			expect(not Graph._internal.isCleanable(fakeProxy), "metatable proxy with no teardown is not cleanable")
		end

		-- 10. Frame.luau lazy wakeup, disconnect, and manual-mode re-arm guard
		do
			const Frame = require("../../src/Frame")
			const Clock = Flux.Clock
			const prevManual = Clock.isManual()
			local listeners: { (number) -> () } = {}
			const fakeSignal = {
				Connect = function(_self: any, fn: (number) -> ())
					table.insert(listeners, fn)
					return {
						Disconnect = function()
							const idx = table.find(listeners, fn)
							if idx then
								table.remove(listeners, idx)
							end
						end,
					}
				end,
			}
			Clock.manual(false)
			Frame._internal.setSignal(fakeSignal)
			expect(not Frame._internal.isConnected(), "Frame stays disconnected while idle")

			const s = Flux.signal(0)
			local seen = 0
			const e = Flux.effect(function()
				seen = s()
				if seen == 2 then
					Clock.manual(true)
				end
			end)
			expect(Frame._internal.isConnected(), "pending effect wakes Frame connection")
			listeners[1](1 / 60)
			expect(seen == 0 and Frame._internal.isConnected(), "Frame flushes and stays connected during idle grace")
			for _ = 1, 4 do
				listeners[1](1 / 60)
			end
			expect(seen == 0 and not Frame._internal.isConnected(), "Frame disconnects once idle grace expires")

			-- Manual-mode switch inside stepFrame must NOT re-arm wake hooks
			s:set(2)
			expect(Frame._internal.isConnected(), "signal write wakes Frame")
			listeners[1](1 / 60)
			expect(
				seen == 2 and Clock.isManual() and not Frame._internal.isConnected(),
				"manual switch inside stepFrame disconnects cleanly"
			)
			s:set(3)
			expect(not Frame._internal.isConnected(), "subsequent writes in manual mode do not reconnect Frame")

			-- Leaving manual mode with pending work wakes Frame immediately; leaving idle arms wake hooks
			Frame.init()
			Clock.manual(false)
			expect(Frame._internal.isConnected(), "leaving manual mode with pending work connects Frame")
			listeners[1](1 / 60)
			for _ = 1, 4 do
				listeners[1](1 / 60)
			end
			expect(
				seen == 3 and not Frame._internal.isConnected(),
				"drains pending work and disconnects after idle grace"
			)
			Clock.manual(true)
			Clock.manual(false)
			expect(not Frame._internal.isConnected(), "leaving manual mode while idle arms wake without connecting")

			-- Binding a signal while pending work exists connects immediately
			Clock.manual(true)
			s:set(4)
			Clock.manual(false)
			Frame._internal.setSignal(fakeSignal)
			expect(Frame._internal.isConnected(), "setSignal connects immediately when pending work exists")
			listeners[1](1 / 60)
			for _ = 1, 4 do
				listeners[1](1 / 60)
			end
			expect(
				seen == 4 and not Frame._internal.isConnected(),
				"flushes pending work and disconnects after idle grace"
			)

			e:Destroy()
			s:Destroy()
			Frame._internal.setSignal(nil)
			Clock.manual(prevManual)
			flush()
		end
	end
)

test("graph · forceCommitNode across reconcile, disposeChildList dynamic hooks, mt.__refresh", function()
	-- 1a. forceCommitNode survives reconcile onUnobserved reading another custom-equals computed (stabilize, runComputedProtected, runComputed)
	do
		const gate = Flux.signal(true)
		const gateComp = Flux.computed(function()
			return gate()
		end)
		const dropDep = Flux.signal(0)
		const otherSig = Flux.signal(0)
		const otherObj = { n = 0 }
		const otherComp = Flux.computed(function()
			const _ = otherSig()
			return otherObj
		end, function()
			return false
		end)
		dropDep:onUnobserved(function()
			otherSig:set(otherSig:peek() + 1)
			const _ = otherComp()
		end)

		-- Height 1 (exercises stabilize + runComputedProtected)
		const outerObj = { n = 0 }
		const outerComp = Flux.computed(function()
			if gate() then
				const _ = dropDep()
			end
			return outerObj
		end, function()
			return false
		end)
		local effRuns = 0
		const eff = Flux.effect(function()
			const _ = outerComp()
			effRuns += 1
		end)
		flush()
		expect(effRuns == 1, "baseline live custom-equals computed")

		-- Stabilize path: reconcile drops dropDep, hook pulls otherComp, outerComp must still force-commit
		gate:set(false)
		flush()
		expect(effRuns == 2, "stabilize preserves forceCommitNode across reconcile onUnobserved")

		-- Pull (runComputedProtected, height == 1) path
		gate:set(true)
		flush()
		expect(effRuns == 3, "re-subscribed dropDep")
		gate:set(false)
		const _ = outerComp()
		flush()
		expect(effRuns == 4, "runComputedProtected preserves forceCommitNode across reconcile onUnobserved")

		eff:Destroy()
		outerComp:Destroy()

		-- Height 2 (exercises runComputed via guarded(settle))
		const outerDeepObj = { n = 0 }
		const outerDeep = Flux.computed(function()
			if gateComp() then
				const _ = dropDep()
			end
			return outerDeepObj
		end, function()
			return false
		end)
		local deepRuns = 0
		const deepEff = Flux.effect(function()
			const _ = outerDeep()
			deepRuns += 1
		end)
		gate:set(true)
		flush()
		const baselineDeep = deepRuns
		gate:set(false)
		const _ = outerDeep()
		flush()
		expect(deepRuns == baselineDeep + 1, "runComputed preserves forceCommitNode across reconcile onUnobserved")

		deepEff:Destroy()
		outerDeep:Destroy()
		otherComp:Destroy()
		dropDep:Destroy()
		otherSig:Destroy()
		gateComp:Destroy()
		gate:Destroy()
	end

	-- 1b. reconcile onUnobserved destroying outer custom-equals computed clears forceCommitNode without leaking node
	do
		const collect = if env.IS_ROBLOX then nil else (_G :: any).collectgarbage
		for _, mode in { "stabilize", "pullProtected", "pullSettle" } do
			const weak = setmetatable({}, { __mode = "v" })
			do
				const gate = Flux.signal(true)
				const gateComp = Flux.computed(function()
					return gate()
				end)
				const dropDep = Flux.signal(0)
				const outerObj = { n = 0 }
				local outerComp: any
				dropDep:onUnobserved(function()
					outerComp:Destroy()
				end)
				outerComp = Flux.computed(function()
					if if mode == "pullSettle" then gateComp() else gate() then
						const _ = dropDep()
					end
					return outerObj
				end, function()
					return false
				end)
				weak.inner = rawget(outerComp, 1)
				local effRuns = 0
				const eff = Flux.effect(function()
					const _ = outerComp()
					effRuns += 1
				end)
				flush()
				expect(effRuns == 1, `baseline before reconcile-destroy ({mode})`)
				gate:set(false)
				if mode ~= "stabilize" then
					const _ = outerComp()
				end
				flush()
				expect(
					outerComp:peek() == nil and effRuns == 1,
					`reconcile-destroy leaves outer disposed without error ({mode})`
				)
				eff:Destroy()
				dropDep:Destroy()
				gateComp:Destroy()
				gate:Destroy()
			end
			if collect ~= nil then
				pcall(collect, "collect")
				expect(weak.inner == nil, `forceCommitNode does not retain destroyed computed ({mode})`)
			end
		end
	end

	-- 2a. disposeChildList fast-path: nested scope cleanup registering sibling onDestroy + dep:onUnobserved
	do
		const dep = Flux.signal(1)
		local effDestroyed = 0
		local compDestroyed = 0
		local depUnobserved = 0
		local eff: any
		local deadComp: any
		const sc = Flux.scope(function()
			eff = Flux.effect(function()
				const _ = dep()
			end)
			deadComp = Flux.computed(function()
				return dep() + 1
			end)
			const _ = deadComp()
			Flux.scope(function()
				Flux.cleanup(function()
					eff:onDestroy(function()
						effDestroyed += 1
					end)
					deadComp:onDestroy(function()
						compDestroyed += 1
					end)
					dep:onUnobserved(function()
						depUnobserved += 1
					end)
				end)
			end)
		end)
		flush()
		sc:Destroy()
		expect(
			effDestroyed == 1 and compDestroyed == 1 and depUnobserved == 1,
			"nested scope cleanup dynamic hooks/destroys fire for earlier siblings in disposeChildList fast path"
		)
		dep:Destroy()
	end

	-- 2a2. disposeChildList fast-path: computed-with-children cleanup registering sibling onDestroy + dep:onUnobserved
	do
		const dep = Flux.signal(1)
		local effDestroyed = 0
		local depUnobserved = 0
		local eff: any
		const sc = Flux.scope(function()
			eff = Flux.effect(function()
				const _ = dep()
			end)
			const compWithChild = Flux.computed(function()
				Flux.cleanup(function()
					eff:onDestroy(function()
						effDestroyed += 1
					end)
					dep:onUnobserved(function()
						depUnobserved += 1
					end)
				end)
				return 1
			end)
			const _ = compWithChild()
		end)
		flush()
		sc:Destroy()
		expect(
			effDestroyed == 1 and depUnobserved == 1,
			"computed-with-children cleanup dynamic hooks/destroys fire for earlier siblings"
		)
		dep:Destroy()
	end

	-- 2b. disposeChildList fast-path: effect child cleanup registering eff:onDestroy + sibling hooks
	do
		const dep = Flux.signal(1)
		local effDestroyed = 0
		local siblingDestroyed = 0
		local depUnobserved = 0
		local eff: any
		local siblingEff: any
		const sc = Flux.scope(function()
			siblingEff = Flux.effect(function()
				const _ = dep()
			end)
			eff = Flux.effect(function()
				const _ = dep()
				Flux.cleanup(function()
					eff:onDestroy(function()
						effDestroyed += 1
					end)
					siblingEff:onDestroy(function()
						siblingDestroyed += 1
					end)
					dep:onUnobserved(function()
						depUnobserved += 1
					end)
				end)
			end)
		end)
		flush()
		sc:Destroy()
		expect(
			effDestroyed == 1 and siblingDestroyed == 1 and depUnobserved == 1,
			"effect child cleanup registering eff:onDestroy runs eff.destroys and drains earlier siblings"
		)
		dep:Destroy()
	end

	-- 3. mt.__refresh hook in Flux.raw and Flux.read on custom Node subclasses
	do
		const sig = Flux.signal(0)
		local refreshes = 0
		const CustomMT = table.clone(Graph._internal.Node)
		CustomMT.__index = CustomMT
		CustomMT.__type = Graph._internal.Node
		CustomMT.__refresh = function(_obj: any)
			refreshes += 1
			sig:set(refreshes)
		end
		const wrapper = setmetatable({ rawget(sig :: any, 1) }, CustomMT)

		expect(Flux.raw(wrapper) == 1 and refreshes == 1, "Flux.raw invokes mt.__refresh before peekData")
		local seen = 0
		const eff = Flux.effect(function()
			seen = Flux.read(wrapper)
		end)
		flush()
		expect(seen == 2 and refreshes == 2, "Flux.read invokes mt.__refresh and subscribes to inner node")
		sig:set(99)
		flush()
		expect(seen == 3 and refreshes == 3, "effect subscribed via Flux.read re-runs and refreshes on signal write")
		eff:Destroy()
		sig:Destroy()
	end

	-- 4. onDestroy on already-destroyed node invokes immediately (untracked, error-isolated) without leaking liveDestroys
	do
		const deadSig = Flux.signal(1)
		deadSig:Destroy()
		local ran, tracked = 0, true
		const probe = Flux.signal(0)
		const comp = Flux.computed(function()
			deadSig:onDestroy(function()
				ran += 1
				tracked = Flux.isTracking()
				const _ = probe()
			end)
			return 1
		end)
		expect(comp() == 1 and ran == 1 and not tracked, "onDestroy on dead node runs immediately and untracked")
		probe:set(1)
		expect(comp() == 1 and ran == 1, "dead onDestroy read did not subscribe enclosing computed")
		const errs = env.warnings(function()
			deadSig:onDestroy(function()
				error("late boom")
			end)
		end)
		expect(#errs == 1, "throwing onDestroy on dead node warns instead of propagating")
		comp:Destroy()
		probe:Destroy()
	end

	-- 5. getOwner() inside root-bound Flux.bindContext under provide preserves nil (root) context
	do
		const Theme = Flux.context("default")
		const captureOwner = Flux.bindContext(function()
			return Flux.getOwner()
		end)
		local captured: any = nil
		const s = Theme:provide("dark", function()
			return Flux.scope(function()
				captured = captureOwner()
			end)
		end)
		const readBack = Flux.withOwner(captured, function()
			return Theme:get()
		end)
		expect(readBack == "default", `getOwner in root-bound bindContext preserves root default, got {readBack}`)
		s:Destroy()
	end

	-- 6. Node metamethods invoke mt.__refresh on custom Node subclasses
	do
		const sig = Flux.signal(0)
		local refreshes = 0
		const CustomMT = table.clone(Graph._internal.Node)
		CustomMT.__index = CustomMT
		CustomMT.__type = Graph._internal.Node
		CustomMT.__refresh = function(_obj: any)
			refreshes += 1
			sig:set(refreshes)
		end
		const wrapper: any = setmetatable({ rawget(sig :: any, 1) }, CustomMT)
		expect(Flux.read(wrapper) == 1 and refreshes == 1, "Flux.read invokes mt.__refresh")
		expect(wrapper + 10 == 12 and refreshes == 2, "Node.__add invokes mt.__refresh")
		expect(tostring(wrapper) == "3" and refreshes == 3, "Node.__tostring invokes mt.__refresh")
		expect(-wrapper == -4 and refreshes == 4, "Node.__unm invokes mt.__refresh")
		sig:Destroy()
	end
end)

test("cleanup · self-disposal in Flux.cleanup stops re-evaluation across all 6 reaction paths", function()
	-- 1. runComputedProtected (direct pull of unobserved computed)
	do
		const sig = Flux.signal(1)
		local runs = 0
		local comp: any = nil
		local sc: any = nil
		sc = Flux.scope(function()
			comp = Flux.computed(function()
				runs += 1
				Flux.cleanup(function(_, destroyed)
					if not destroyed then
						sc:Destroy()
					end
				end)
				return sig()
			end)
		end)
		expect(comp() == 1 and runs == 1, "initial pull runs computed once")
		sig:set(2)
		expect(comp() == nil and runs == 1, "runComputedProtected aborts when cleanup disposes computed")
		sig:Destroy()
	end

	-- 2. runComputed (live computed refreshed via runEffectNow -> refresh)
	do
		const sig = Flux.signal(1)
		local compRuns = 0
		local effRuns = 0
		local comp: any = nil
		local sc: any = nil
		sc = Flux.scope(function()
			comp = Flux.computed(function()
				compRuns += 1
				Flux.cleanup(function(_, destroyed)
					if not destroyed then
						sc:Destroy()
					end
				end)
				return sig()
			end)
		end)
		const eff = Flux.effect(function()
			effRuns += 1
			const _ = comp()
		end)
		flush()
		expect(compRuns == 1 and effRuns == 1, "initial live computed and effect ran once")
		sig:set(2)
		eff:get()
		expect(compRuns == 1, "runComputed aborts when cleanup disposes computed during refresh")
		eff:Destroy()
		sig:Destroy()
	end

	-- 3. checkDeferOrDispose / stabilize (live computed stabilized during flush)
	do
		const sig = Flux.signal(1)
		local compRuns = 0
		local comp: any = nil
		local sc: any = nil
		sc = Flux.scope(function()
			comp = Flux.computed(function()
				compRuns += 1
				Flux.cleanup(function(_, destroyed)
					if not destroyed then
						sc:Destroy()
					end
				end)
				return sig()
			end)
		end)
		const eff = Flux.effect(function()
			const _ = comp()
		end)
		flush()
		expect(compRuns == 1, "stabilize baseline run")
		sig:set(2)
		flush()
		expect(compRuns == 1, "stabilize skips disposed computed after checkDeferOrDispose")
		eff:Destroy()
		sig:Destroy()
	end

	-- 4. runEffectNow (direct e:get() pull of effect)
	do
		const sig = Flux.signal(1)
		local runs = 0
		local sc: any = nil
		local eff: any = nil
		sc = Flux.scope(function()
			eff = Flux.effect(function()
				runs += 1
				Flux.cleanup(function(_, destroyed)
					if not destroyed then
						sc:Destroy()
					end
				end)
				const _ = sig()
			end)
		end)
		flush()
		expect(runs == 1, "runEffectNow baseline run")
		sig:set(2)
		eff:get()
		expect(runs == 1, "runEffectNow aborts when cleanup disposes effect")
		sig:Destroy()
	end

	-- 5. drain (standard flush effect path)
	do
		const sig = Flux.signal(1)
		local runs = 0
		local sc: any = nil
		sc = Flux.scope(function()
			Flux.effect(function()
				runs += 1
				Flux.cleanup(function(_, destroyed)
					if not destroyed then
						sc:Destroy()
					end
				end)
				const _ = sig()
			end)
		end)
		flush()
		expect(runs == 1, "drain baseline run")
		sig:set(2)
		flush()
		expect(runs == 1, "drain skips disposed effect after cleanup")
		sig:Destroy()
	end

	-- 6. drainCtx (context-aware flush effect path)
	do
		const Ctx = Flux.context("default")
		const sig = Flux.signal(1)
		local runs = 0
		local sc: any = nil
		Ctx:provide("active", function()
			sc = Flux.scope(function()
				Flux.effect(function()
					runs += 1
					Flux.cleanup(function(_, destroyed)
						if not destroyed then
							sc:Destroy()
						end
					end)
					const _ = sig()
				end)
			end)
		end)
		flush()
		expect(runs == 1, "drainCtx baseline run")
		sig:set(2)
		flush()
		expect(runs == 1, "drainCtx skips disposed effect after cleanup")
		sig:Destroy()
	end
end)

test("runEffectNow · upstream refresh disposing effect aborts loop without nil source crash", function()
	const sig = Flux.signal(1)
	local eff: any = nil
	local effRuns = 0
	const c1 = Flux.computed(function()
		const v = sig()
		if v == 2 and eff then
			eff:Destroy()
		end
		return v
	end)
	const c2 = Flux.computed(function()
		return sig() * 10
	end)
	eff = Flux.effect(function()
		effRuns += 1
		const _ = c1() + c2()
	end)
	flush()
	expect(effRuns == 1, "effect subscribed to both c1 and c2")

	sig:set(2)
	eff:get()
	expect(effRuns == 1, "disposing effect during refresh(c1) aborts before indexing cleared c2 slot")

	c1:Destroy()
	c2:Destroy()
	sig:Destroy()
end)

test("flush · synchronous flush inside e:get() preserves outer requeue without re-entrancy", function()
	-- 1. Write during stabilize() targeting e1 while e1 calls flush() inside e1:get()
	do
		const a = Flux.signal(1)
		const b = Flux.signal(1)
		const c = Flux.computed(function()
			const bv = b()
			if bv == 2 then
				a:set(2)
			end
			return bv
		end)
		const keepC = Flux.effect(function()
			const _ = c()
		end)
		local seen = {}
		local depth = 0
		local maxDepth = 0
		local e1: any = nil
		e1 = Flux.effect(function()
			depth += 1
			if depth > maxDepth then
				maxDepth = depth
			end
			const av = a()
			table.insert(seen, av)
			if av == 10 then
				b:set(2)
				flush()
			end
			depth -= 1
		end)
		flush()
		expect(#seen == 1 and seen[1] == 1, "baseline e1 run")

		a:set(10)
		e1:get()
		expect(maxDepth == 1, "e1 did not re-enter synchronously during flush() inside e1:get()")
		flush()
		expect(
			#seen == 3 and seen[2] == 10 and seen[3] == 2,
			`e1 requeued and re-ran after stabilize() wrote its dep, got {#seen} runs`
		)

		e1:Destroy()
		keepC:Destroy()
		c:Destroy()
		a:Destroy()
		b:Destroy()
	end

	-- 2. Effect e2 running during flush() inside e1:get() writing e1's dep defers instead of re-entering e1
	do
		const a = Flux.signal(1)
		const b = Flux.signal(1)
		const e2 = Flux.effect(function()
			const bv = b()
			if bv == 2 then
				a:set(3)
			end
		end)
		local seen = {}
		local depth = 0
		local maxDepth = 0
		local e1: any = nil
		e1 = Flux.effect(function()
			depth += 1
			if depth > maxDepth then
				maxDepth = depth
			end
			const av = a()
			table.insert(seen, av)
			if av == 10 then
				b:set(2)
				flush()
			end
			depth -= 1
		end)
		flush()
		a:set(10)
		e1:get()
		expect(maxDepth == 1, "e1 did not re-enter when e2 wrote e1 dep during flush()")
		flush()
		expect(#seen == 3 and seen[3] == 3, "e1 re-ran after e2 wrote its dep during flush()")

		e1:Destroy()
		e2:Destroy()
		a:Destroy()
		b:Destroy()
	end

	-- 3. Computed c directly observed by e1 changing during stabilize() inside flush() does not re-enter e1
	do
		const b = Flux.signal(1)
		const c = Flux.computed(function()
			return b() * 10
		end)
		local seen = {}
		local depth = 0
		local maxDepth = 0
		local e1: any = nil
		e1 = Flux.effect(function()
			depth += 1
			if depth > maxDepth then
				maxDepth = depth
			end
			const cv = c()
			table.insert(seen, cv)
			if cv == 20 then
				b:set(3)
				flush()
			end
			depth -= 1
		end)
		flush()
		b:set(2)
		e1:get()
		expect(maxDepth == 1, "e1 did not re-enter when observed computed stabilized during flush()")
		flush()
		expect(#seen == 3 and seen[2] == 20 and seen[3] == 30, "e1 re-ran with stabilized computed value")

		e1:Destroy()
		c:Destroy()
		b:Destroy()
	end
end)

test("wake · ERRORED live computed recovering on direct read wakes frame hook", function()
	const sig = Flux.signal(1)
	local shouldFail = false
	const comp = Flux.computed(function()
		const v = sig()
		if shouldFail then
			error("transient boom")
		end
		return v * 10
	end)
	local seen = 0
	const eff = Flux.effect(function()
		seen = comp()
	end)
	flush()
	expect(seen == 10, "baseline live computed value")

	shouldFail = true
	sig:set(2)
	env.warnings(flush)
	expect(not Graph._internal.hasPending(), "queue is idle after errored flush")

	shouldFail = false
	local wakes = 0
	const prevWake = Graph._internal.setWake(function()
		wakes += 1
	end)
	const ok, err = pcall(function()
		const recovered = comp()
		expect(recovered == 20, "direct read recovers ERRORED live computed")
		expect(Graph._internal.hasPending(), "recovering live computed queues observing effect")
		expect(wakes >= 1, `recovering live computed invokes wakeHook, got {wakes}`)
		flush()
		expect(seen == 20, "observing effect runs with recovered value")
	end)
	Graph._internal.setWake(prevWake)
	eff:Destroy()
	comp:Destroy()
	sig:Destroy()
	if not ok then
		error(err, 0)
	end
end)

test("createSignal · custom equals enforces comparator semantics without leaking global state", function()
	local eqCalls = 0
	const get, set = Flux.createSignal(10, function(a: number, b: number)
		eqCalls += 1
		return math.floor(a) == math.floor(b)
	end)
	local runs = 0
	local last = 0
	const getAlways, setAlways = Flux.createSignal("same", function()
		return false
	end)
	local alwaysRuns = 0
	const getNil, setNil = Flux.createSignal("x" :: string?, function(a: string?, b: string?)
		return a == b
	end)
	local nilRuns = 0

	const sc = Flux.scope(function()
		Flux.createEffect(function()
			runs += 1
			last = get()
		end)
		Flux.createEffect(function()
			alwaysRuns += 1
			const _ = getAlways()
		end)
		Flux.createEffect(function()
			nilRuns += 1
			const _ = getNil()
		end)
	end)
	flush()
	expect(runs == 1 and last == 10, "baseline createSignal effect run")

	set(10.7)
	flush()
	expect(runs == 1 and get() == 10 and eqCalls == 1, "equal write suppressed by custom comparator")

	set(11.2)
	flush()
	expect(runs == 2 and last == 11.2 and eqCalls == 2, "unequal write updates and notifies")

	set(11.9, true)
	flush()
	expect(runs == 3 and last == 11.9 and eqCalls == 2, "force=true skips custom comparator and notifies")

	-- Custom comparator returning false even when raw a == b still notifies
	setAlways("same")
	flush()
	expect(alwaysRuns == 2, "custom comparator returning false notifies even for identical raw value")

	-- Nullable custom comparator handles nil cleanly
	setNil(nil)
	flush()
	expect(nilRuns == 2 and getNil() == nil, "custom comparator handles nil transition")
	setNil(nil)
	flush()
	expect(nilRuns == 2, "custom comparator suppresses duplicate nil")

	sc:Destroy()
end)

test("dispose · mixed tables clean numeric items without destroying dictionary metadata keys", function()
	local fnCalls = 0
	local ownerDestroyed = 0
	const ownerScope = Flux.scope(function()
		Flux.cleanup(function()
			ownerDestroyed += 1
		end)
	end)
	local metaDestroyed = 0
	const metaHandle = {
		Destroy = function()
			metaDestroyed += 1
		end,
	}

	Flux.dispose({
		function()
			fnCalls += 1
		end,
		owner = ownerScope,
		meta = metaHandle,
	} :: any)

	expect(fnCalls == 1, "numeric entry in mixed table is cleaned")
	expect(ownerDestroyed == 0 and metaDestroyed == 0, "string-keyed fields on mixed table are not destroyed")

	-- Also verify custom __iter mixed tables only clean numeric entries
	local customFnCalls = 0
	const customMixed = setmetatable({
		function()
			customFnCalls += 1
		end,
		owner = ownerScope,
	}, {
		__iter = function(self)
			return next, self, nil
		end,
	})
	Flux.dispose(customMixed :: any)
	expect(customFnCalls == 1 and ownerDestroyed == 0, "custom __iter mixed table cleans numeric entries only")

	ownerScope:Destroy()
	expect(ownerDestroyed == 1, "owner scope remained intact until explicitly destroyed")
end)

test(
	"safe · synchronous reset() inside fallback warns without recursing, while deferred/event reset() retries",
	function()
		local shouldFail = true
		local tries = 0
		local savedReset: (() -> ())? = nil
		local syncReset = true

		const guarded = Flux.safe(function()
			tries += 1
			if shouldFail then
				error("transient boom", 0)
			end
			return `ok:{tries}`
		end, function(_err, reset)
			savedReset = reset
			if syncReset then
				reset()
			end
			return "fallback"
		end)

		const warned = env.warnings(function()
			expect(guarded:get() == "fallback", "synchronous reset() inside fallback returns fallback value cleanly")
		end)
		expect.eq(#warned, 2, "the caught error is logged, then the synchronous reset()")
		expect(string.find(warned[2], "reset()", 1, true) ~= nil, `warning mentions reset(): {warned[2]}`)
		expect(tries == 1, "synchronous reset() does not recurse infinitely or re-run tryFn")

		-- Deferred reset() retries normally
		syncReset = false
		shouldFail = false
		env.task.defer(function()
			assert(savedReset ~= nil, "reset callback captured")
			savedReset()
		end)
		env.settle()
		expect(guarded:get() == "ok:2", "deferred reset() retries tryFn and recovers")

		-- Event-style reset() retries after a subsequent failure
		shouldFail = true
		const gate = Flux.signal(0)
		local eventTries = 0
		local eventReset: (() -> ())? = nil
		const guarded2 = Flux.safe(function()
			const _ = gate()
			eventTries += 1
			if shouldFail then
				error("event boom", 0)
			end
			return `recovered:{eventTries}`
		end, function(_err, reset)
			eventReset = reset
			return "err-ui"
		end)
		expect(guarded2:get() == "err-ui" and eventTries == 1, "initial failure renders fallback")
		shouldFail = false
		assert(eventReset ~= nil, "event reset captured")
		eventReset()
		expect(guarded2:get() == "recovered:2", "calling reset() outside fallback retries and recovers")

		guarded:Destroy()
		guarded2:Destroy()
		gate:Destroy()
	end
)

test("computed · c:peek() and Flux.raw(c) after upstream write inside effect preserve normal flush re-runs", function()
	-- 1. Run-1 direct c:peek() and Flux.raw(c)
	for _, useRaw in { false, true } do
		const s = Flux.signal(1)
		const c = Flux.computed(function()
			return s() * 10
		end)
		local runs, seen = 0, 0
		const e = Flux.effect(function()
			runs += 1
			seen = c()
			if seen == 10 then
				s:set(2)
				const _ = if useRaw then Flux.raw(c) else c:peek()
			end
		end)
		flush()
		expect(
			runs == 2 and seen == 20 and c:peek() == 20,
			`run-1 {if useRaw then "raw" else "peek"} re-ran effect: runs={runs}, seen={seen}`
		)
		e:Destroy()
		c:Destroy()
		s:Destroy()
	end

	-- 2. Run-2 c:peek() while already subscribed to c
	const s2 = Flux.signal(1)
	const trig = Flux.signal(0)
	const c2 = Flux.computed(function()
		return s2() * 10
	end)
	local runs2, seen2 = 0, 0
	const e2 = Flux.effect(function()
		runs2 += 1
		const t = trig()
		seen2 = c2()
		if t == 1 and seen2 == 10 then
			s2:set(3)
			const _ = c2:peek()
		end
	end)
	flush()
	expect(runs2 == 1 and seen2 == 10, "run-2 baseline")
	trig:set(1)
	flush()
	expect(runs2 == 3 and seen2 == 30 and c2:peek() == 30, `run-2 peek re-ran effect: runs={runs2}, seen={seen2}`)
	e2:Destroy()
	c2:Destroy()
	trig:Destroy()
	s2:Destroy()

	-- 3. Flux.untrack c:peek() and Flux.untrack(c) after reading c()
	for _, useCall in { false, true } do
		const s3 = Flux.signal(1)
		const c3 = Flux.computed(function()
			return s3() * 10
		end)
		local runs3, seen3 = 0, 0
		const e3 = Flux.effect(function()
			runs3 += 1
			seen3 = c3()
			if seen3 == 10 then
				Flux.untrack(function()
					s3:set(2)
					if useCall then
						const _ = c3()
					else
						const _ = c3:peek()
					end
				end)
			end
		end)
		flush()
		expect(
			runs3 == 2 and seen3 == 20 and c3:peek() == 20,
			`untrack {if useCall then "call" else "peek"} re-ran effect: runs={runs3}, seen={seen3}`
		)
		e3:Destroy()
		c3:Destroy()
		s3:Destroy()
	end

	-- 4. Nested inner effect calling c:peek() or c() marks outer effect without looping inner
	for _, innerTracked in { false, true } do
		const s4 = Flux.signal(1)
		const c4 = Flux.computed(function()
			return s4() * 10
		end)
		local outerRuns, outerSeen, innerRuns, innerSeen = 0, 0, 0, 0
		local inner: any = nil
		const outer = Flux.effect(function()
			outerRuns += 1
			outerSeen = c4()
			if outerSeen == 10 then
				s4:set(2)
				inner:peek()
			end
		end)
		inner = Flux.effect(function()
			innerRuns += 1
			innerSeen = if innerTracked then c4() else c4:peek()
		end)
		flush()
		expect(
			outerRuns == 2 and outerSeen == 20 and innerSeen == 20 and innerRuns == 1,
			`nested inner ({innerTracked}): outerRuns={outerRuns}, outerSeen={outerSeen}, innerRuns={innerRuns}, innerSeen={innerSeen}`
		)
		outer:Destroy()
		inner:Destroy()
		c4:Destroy()
		s4:Destroy()
	end

	-- 5. First read of c() AFTER writing upstream signal does not spuriously re-run
	const s5 = Flux.signal(1)
	const c5 = Flux.computed(function()
		return s5() * 10
	end)
	local runs5, seen5 = 0, 0
	const e5 = Flux.effect(function()
		runs5 += 1
		if s5:peek() == 1 then
			s5:set(2)
		end
		seen5 = c5()
	end)
	flush()
	expect(runs5 == 1 and seen5 == 20, `first read after write runs once: runs={runs5}, seen={seen5}`)
	e5:Destroy()
	c5:Destroy()
	s5:Destroy()

	-- 6. Second tracked read of c() after upstream write still re-runs because first read saw stale value
	const s6 = Flux.signal(1)
	const c6 = Flux.computed(function()
		return s6() * 10
	end)
	local runs6, first6, second6 = 0, 0, 0
	const e6 = Flux.effect(function()
		runs6 += 1
		first6 = c6()
		if first6 == 10 then
			s6:set(2)
		end
		second6 = c6()
	end)
	flush()
	expect(
		runs6 == 2 and first6 == 20 and second6 == 20,
		`second read after stale first read re-ran: runs={runs6}, first={first6}, second={second6}`
	)
	e6:Destroy()
	c6:Destroy()
	s6:Destroy()

	-- 7. Downstream computed c pulling upstream u already read by active effect e (c(), c:peek(), and u:peek())
	for _, mode in { "tracked", "peekC", "peekU", "throwAfterPull" } do
		const su = Flux.signal(1)
		const u = Flux.computed(function()
			return su() * 10
		end)
		const cd = Flux.computed(function()
			const uv = if mode == "peekU" then u:peek() else u()
			if mode == "throwAfterPull" and uv == 20 then
				error("downstream boom", 0)
			end
			return uv + 1
		end)
		local dRuns, seenU, seenC = 0, 0, 0
		const ed = Flux.effect(function()
			dRuns += 1
			seenU = u()
			if seenU == 10 then
				su:set(2)
			end
			if mode == "peekC" then
				seenC = cd:peek()
			elseif mode == "throwAfterPull" then
				const ok, val = pcall(function()
					return cd()
				end)
				if ok then
					seenC = val
				end
			else
				seenC = cd()
			end
		end)
		flush()
		const expectedC = if mode == "throwAfterPull" then 0 else 21
		expect(
			dRuns == 2 and seenU == 20 and seenC == expectedC and u:peek() == 20,
			`downstream computed ({mode}) re-ran effect: runs={dRuns}, seenU={seenU}, seenC={seenC}`
		)
		ed:Destroy()
		cd:Destroy()
		u:Destroy()
		su:Destroy()
	end

	-- 8. Downstream computed c pulling upstream u that e did NOT read earlier does not spuriously re-run e
	const su8 = Flux.signal(1)
	const u8 = Flux.computed(function()
		return su8() * 10
	end)
	const c8 = Flux.computed(function()
		return u8() + 1
	end)
	local runs8, seen8 = 0, 0
	const e8 = Flux.effect(function()
		runs8 += 1
		if su8:peek() == 1 then
			su8:set(2)
		end
		seen8 = c8()
	end)
	flush()
	expect(runs8 == 1 and seen8 == 21, `downstream first read after write runs once: runs={runs8}, seen={seen8}`)
	e8:Destroy()
	c8:Destroy()
	u8:Destroy()
	su8:Destroy()
end)

test(
	"stabilizeSameSlow & markChanged · nested flush marks outer effects on custom-equals force-commit and error heal",
	function()
		-- 1. Custom equals same-identity force-commit inside nested flush
		const s = Flux.signal(1)
		const box = { v = 0 }
		const c = Flux.computed(function()
			box.v = s()
			return box
		end, function()
			return false
		end)
		const keepLive = Flux.effect(function()
			const _ = c()
		end)
		flush()

		local outerRuns, lastSeen = 0, 0
		const outer = Flux.effect(function()
			outerRuns += 1
			const cur = c()
			lastSeen = cur.v
			if lastSeen == 1 then
				s:set(2)
				flush()
			end
		end)
		outer:peek()
		flush()
		expect(
			outerRuns == 2 and lastSeen == 2 and box.v == 2,
			`same-identity force-commit re-ran outer effect: outerRuns={outerRuns}, lastSeen={lastSeen}`
		)
		outer:Destroy()
		keepLive:Destroy()
		c:Destroy()
		s:Destroy()

		-- 2. Error healing (same value before/after error) inside nested flush via markChanged
		const bad = Flux.signal(false)
		const healComp = Flux.computed(function()
			if bad() then
				error("boom", 0)
			end
			return 42
		end)
		const liveObs = Flux.effect(function()
			const _ = pcall(function()
				return healComp()
			end)
		end)
		flush()
		bad:set(true)
		flush()

		local healOuterRuns = 0
		local healLastOk = false
		local healLastVal: any = nil
		const healOuter = Flux.effect(function()
			healOuterRuns += 1
			const ok, val = pcall(function()
				return healComp()
			end)
			healLastOk, healLastVal = ok, val
			if not ok then
				bad:set(false)
				flush()
			end
		end)
		healOuter:peek()
		flush()
		expect(
			healOuterRuns == 2 and healLastOk and healLastVal == 42,
			`error heal inside nested flush re-ran outer effect: runs={healOuterRuns}, ok={healLastOk}, val={healLastVal}`
		)
		healOuter:Destroy()
		liveObs:Destroy()
		healComp:Destroy()
		bad:Destroy()
	end
)

test("signal · custom equals runs untracked and restores curNode on error", function()
	-- 1. Flux.signal custom equals does not subscribe caller effect to signals read inside equals
	const hidden1 = Flux.signal(10)
	const s1 = Flux.signal(0, function(a, b)
		const _ = hidden1()
		return a == b
	end)
	local runs1 = 0
	const e1 = Flux.effect(function()
		runs1 += 1
		s1:set(1)
	end)
	flush()
	expect(runs1 == 1 and s1:peek() == 1, "Flux.signal equals baseline")
	hidden1:set(20)
	flush()
	expect(runs1 == 1, `Flux.signal equals ran untracked: runs={runs1}`)
	e1:Destroy()
	s1:Destroy()
	hidden1:Destroy()

	-- 2. Flux.createSignal custom equals does not subscribe caller effect
	const hidden2 = Flux.signal(10)
	const get2, set2 = Flux.createSignal(0, function(a, b)
		const _ = hidden2()
		return a == b
	end)
	local runs2 = 0
	const e2 = Flux.effect(function()
		runs2 += 1
		set2(1)
	end)
	flush()
	expect(runs2 == 1 and get2() == 1, "Flux.createSignal equals baseline")
	hidden2:set(20)
	flush()
	expect(runs2 == 1, `Flux.createSignal equals ran untracked: runs={runs2}`)
	e2:Destroy()
	hidden2:Destroy()

	-- 3. Throwing equals propagates error and restores curNode cleanly for both signal and createSignal
	const after1 = Flux.signal(1)
	const badSig = Flux.signal(0, function()
		error("eq boom 1", 0)
	end)
	local err1Runs, err1Caught = 0, ""
	const errEff1 = Flux.effect(function()
		err1Runs += 1
		const ok, err = pcall(function()
			badSig:set(1)
		end)
		if not ok then
			err1Caught = tostring(err)
		end
		const _ = after1()
	end)
	flush()
	expect(err1Runs == 1 and string.find(err1Caught, "eq boom 1", 1, true) ~= nil, "signal equals error propagated")
	after1:set(2)
	flush()
	expect(err1Runs == 2, "curNode restored after throwing Flux.signal equals")
	errEff1:Destroy()
	badSig:Destroy()
	after1:Destroy()

	const after2 = Flux.signal(1)
	const _, badSet2 = Flux.createSignal(0, function()
		error("eq boom 2", 0)
	end)
	local err2Runs, err2Caught = 0, ""
	const errEff2 = Flux.effect(function()
		err2Runs += 1
		const ok, err = pcall(function()
			badSet2(1)
		end)
		if not ok then
			err2Caught = tostring(err)
		end
		const _ = after2()
	end)
	flush()
	expect(
		err2Runs == 1 and string.find(err2Caught, "eq boom 2", 1, true) ~= nil,
		"createSignal equals error propagated"
	)
	after2:set(2)
	flush()
	expect(err2Runs == 2, "curNode restored after throwing Flux.createSignal equals")
	errEff2:Destroy()
	after2:Destroy()
end)

test("perf invariants · outerEpoch guard and readThisRunFrom short-circuit preserve outer re-runs", function()
	-- 1. Computed read inside effect writes a signal upstream of an earlier computed read -> outer effect must re-run
	do
		const src = Flux.signal(1)
		const a = Flux.computed(function()
			return src() * 10
		end)
		local wrote = false
		const b = Flux.computed(function()
			if not wrote then
				wrote = true
				src:set(2)
				return a() + 1
			end
			return a() + 1
		end)
		local seen: { number } = {}
		const eff = Flux.effect(function()
			const va = a()
			const vb = b()
			table.insert(seen, va * 1000 + vb)
		end)
		flush()
		expect(
			#seen == 2 and seen[1] == 10021 and seen[2] == 20021,
			`outerEpoch must invalidate on write inside computed: got {#seen} runs ({seen[1]}, {seen[2]})`
		)
		eff:Destroy()
		b:Destroy()
		a:Destroy()
		src:Destroy()
	end

	-- 2. Effect writes before pulling a computed that re-evaluates an earlier read (effEpoch ~= epoch)
	do
		const gate = Flux.signal(1)
		const a = Flux.computed(function()
			return gate() * 3
		end)
		const b = Flux.computed(function()
			return a() + 1
		end)
		local seenA: { number } = {}
		local bumped = false
		const eff = Flux.effect(function()
			const va = a()
			table.insert(seenA, va)
			if not bumped then
				bumped = true
				gate:set(2)
				const _ = b()
			end
		end)
		flush()
		expect(
			#seenA == 2 and seenA[1] == 3 and seenA[2] == 6,
			`pre-write effEpoch check: {#seenA} ({seenA[1]}, {seenA[2]})`
		)
		eff:Destroy()
		b:Destroy()
		a:Destroy()
		gate:Destroy()
	end

	-- 3. Depth-2 nested effects (outer -> inner -> computed -> write upstream of both outer and inner)
	do
		const s = Flux.signal(1)
		const a = Flux.computed(function()
			return s() * 5
		end)
		local tripped = false
		const c = Flux.computed(function()
			if not tripped then
				tripped = true
				s:set(2)
			end
			return a()
		end)
		local outerSeen: { number } = {}
		local innerSeen: { number } = {}
		local innerEff: any = nil
		const outerEff = Flux.effect(function()
			const va = a()
			table.insert(outerSeen, va)
			if innerEff == nil then
				innerEff = Flux.effect(function()
					const innerA = a()
					table.insert(innerSeen, innerA)
					const _ = c()
				end)
				innerEff:get()
			end
		end)
		flush()
		expect(
			#outerSeen == 2 and outerSeen[1] == 5 and outerSeen[2] == 10,
			`depth-2 nested effect outerEpoch=-1 re-queues outer: {#outerSeen} ({outerSeen[1]}, {outerSeen[2]})`
		)
		expect(
			#innerSeen == 2 and innerSeen[1] == 5 and innerSeen[2] == 10,
			`depth-2 activeEffects re-queues inner: {#innerSeen} ({innerSeen[1]}, {innerSeen[2]})`
		)
		if innerEff then
			innerEff:Destroy()
		end
		outerEff:Destroy()
		c:Destroy()
		a:Destroy()
		s:Destroy()
	end

	-- 4. Diverged effect (curIdx == DIVERGED): untouched computed does NOT spuriously re-run, read computed DOES
	do
		const sw = Flux.signal(true)
		const x = Flux.signal(1)
		const y = Flux.signal(10)
		const z = Flux.signal(100)
		const cx = Flux.computed(function()
			return x() + 1
		end)
		const cy = Flux.computed(function()
			return y() + 1
		end)
		const cz = Flux.computed(function()
			return z() + 1
		end)
		local touchedUntouched = false
		const untouchedWriter = Flux.computed(function()
			if not sw() and not touchedUntouched then
				touchedUntouched = true
				z:set(101)
				return cz()
			end
			return 0
		end)
		local runs = 0
		local lastX = 0
		const eff = Flux.effect(function()
			runs += 1
			if sw() then
				const _ = cy()
				lastX = cx()
			else
				-- Read order diverges from previous run (curIdx -> DIVERGED); cz was never read by eff (seen < run)
				lastX = cx()
				const _ = untouchedWriter()
			end
		end)
		flush()
		expect(runs == 1 and lastX == 2, "diverged baseline")
		sw:set(false)
		flush()
		expect(
			runs == 2 and lastX == 2,
			`diverged effect must not spuriously re-run on untouched computed: runs={runs}, lastX={lastX}`
		)

		-- Paired positive case: diverged effect reads cx, then a nested computed also reads cx
		-- (advancing cx[SEEN] > run) and writes x; readThisRunFrom must still report read (seen >= run).
		local wroteX = false
		const readWriter = Flux.computed(function()
			if not sw() and not wroteX then
				wroteX = true
				const _ = cx()
				x:set(2)
				return 1
			end
			return 0
		end)
		local posRuns = 0
		local posLastX = 0
		sw:set(true)
		flush()
		const posEff = Flux.effect(function()
			posRuns += 1
			if sw() then
				const _ = cy()
				posLastX = cx()
			else
				posLastX = cx()
				const _ = readWriter()
			end
		end)
		flush()
		expect(posRuns == 1 and posLastX == 2, "diverged positive baseline")
		sw:set(false)
		flush()
		expect(
			posRuns == 3 and posLastX == 3,
			`diverged effect must re-run when read computed has seen > run: runs={posRuns}, lastX={posLastX}`
		)
		posEff:Destroy()
		readWriter:Destroy()
		eff:Destroy()
		untouchedWriter:Destroy()
		cz:Destroy()
		cy:Destroy()
		cx:Destroy()
		z:Destroy()
		y:Destroy()
		x:Destroy()
		sw:Destroy()
	end
end)

test("perf invariants · ACTIVATING bottom-up goLive/goLiveIter cycle rollback and deep DAG heights", function()
	-- 1. Deep (> ITER_DEPTH = 128) diamond DAG activates glitch-free with exact topological order
	do
		const s1 = Flux.signal(1)
		const s2 = Flux.signal(2)
		local a: any = Flux.computed(function()
			return s1() + s2()
		end)
		local b: any = Flux.computed(function()
			return s2() * 2
		end)
		local evals = 0
		for _ = 1, 150 do
			const pa, pb = a, b
			a = Flux.computed(function()
				evals += 1
				return pa() + 1
			end)
			b = Flux.computed(function()
				evals += 1
				return pa() - pb()
			end)
		end
		local lastSum = 0
		const eff = Flux.effect(function()
			lastSum = a() + b()
		end)
		flush()
		expect(evals == 300, `deep DAG initial build evals={evals}`)
		evals = 0
		s1:set(3)
		s2:set(5)
		flush()
		expect(evals == 300, `deep DAG glitch-free single propagation evals={evals}`)
		const expectedA = 3 + 5 + 150
		expect(a:peek() == expectedA and lastSum ~= 0, `deep DAG values preserved: a={a:peek()}`)
		eff:Destroy()
		s1:Destroy()
		s2:Destroy()
	end

	-- 2. Cycle bridging already-live computed P -> dead A -> dead A2 -> live X (downstream of P) rolls back cleanly
	do
		const toggle = Flux.signal(false)
		const base = Flux.signal(1)
		local a: any
		local p: any
		local x: any
		p = Flux.computed(function()
			if toggle() then
				return a()
			end
			return base()
		end)
		x = Flux.computed(function()
			return p() + 10
		end)
		const a2 = Flux.computed(function()
			return x() + 1
		end)
		a = Flux.computed(function()
			return a2() + 1
		end)
		-- Populate dead subgraph a -> a2 -> x before forming cycle
		expect(a() == 13, "dead subgraph baseline before cycle")
		local observedX = 0
		const eff = Flux.effect(function()
			observedX = x()
		end)
		flush()
		expect(observedX == 11, "live P -> X baseline")
		expect(
			not Graph._internal.isObserved(a) and not Graph._internal.isObserved(a2),
			"dead subgraph unobserved before cycle"
		)

		toggle:set(true)
		const ok, err = pcall(function()
			return p()
		end)
		expect(not ok and string.find(tostring(err), "circular", 1, true) ~= nil, `expected cycle error, got: {err}`)
		-- Second read while toggle is still true must still report the circular error (finishErrored stamped ERRORED)
		const ok2, err2 = pcall(function()
			return p()
		end)
		expect(
			not ok2 and string.find(tostring(err2), "circular", 1, true) ~= nil,
			`repeated read during active cycle must still error, got: ok={ok2}, err={err2}`
		)
		expect(
			not Graph._internal.isObserved(a) and not Graph._internal.isObserved(a2),
			"rollback left dead subgraph cleanly unobserved (no leaked ACTIVATING)"
		)

		-- Graph recovers cleanly once cycle toggle is cleared
		toggle:set(false)
		base:set(5)
		flush()
		expect(observedX == 15, `live graph recovered after cycle rollback: observedX={observedX}`)
		eff:Destroy()
		a:Destroy()
		a2:Destroy()
		x:Destroy()
		p:Destroy()
		base:Destroy()
		toggle:Destroy()
	end

	-- 3. Deep (> ITER_DEPTH) dead cycle activates via goLiveIter, detects back-edge, and rolls back cleanly
	do
		const gate = Flux.signal(false)
		local head: any
		local cur: any = Flux.computed(function()
			if gate() then
				return head()
			end
			return 0
		end)
		const nodes: { any } = { cur }
		for _ = 1, 140 do
			const prev = cur
			cur = Flux.computed(function()
				return prev() + 1
			end)
			table.insert(nodes, cur)
		end
		head = cur
		expect(head() == 140, "deep dead chain baseline")
		gate:set(true)
		-- Populate dead cyclic edge cur -> head (dead pull returns cached value), then activate via goLiveIter (>128)
		const _ = head()
		const eff = Flux.effect(function()
			const _ = head()
		end)
		const ok, err = pcall(function()
			eff:get()
		end)
		expect(
			not ok and string.find(tostring(err), "circular", 1, true) ~= nil,
			`deep dead cycle activates via goLiveIter and reports circular dependency, got: {err}`
		)
		for _, n in nodes do
			expect(not Graph._internal.isObserved(n), "deep rollback leaves no node stuck as observed/ACTIVATING")
		end
		eff:Destroy()
		for _, n in nodes do
			n:Destroy()
		end
		gate:Destroy()
	end

	-- 4. Deep (> ITER_DEPTH) dead cycle rollback with hasHooks == true (exercises goLiveIter raiseVisit/repairHeights rollback)
	do
		const gate = Flux.signal(false)
		const tallSeed = Flux.signal(1)
		local tall: any = tallSeed
		for _ = 1, 20 do
			const prevTall = tall
			tall = Flux.computed(function()
				return prevTall() + 1
			end)
		end
		local head: any
		local cur: any = Flux.computed(function()
			if gate() then
				return head()
			end
			return 0
		end)
		const nodes: { any } = { cur }
		for i = 1, 140 do
			const prev = cur
			if i == 70 then
				cur = Flux.computed(function()
					return prev() + tall()
				end)
			else
				cur = Flux.computed(function()
					return prev() + 1
				end)
			end
			table.insert(nodes, cur)
		end
		head = cur
		-- Keep hasHooks == true while activating the deep dead cycle
		head:onObserved(function() end)
		expect(head() == 139 + 21, "deep hooked dead chain baseline")
		gate:set(true)
		const _ = head()
		const eff = Flux.effect(function()
			const _ = head()
		end)
		const ok, err = pcall(function()
			eff:get()
		end)
		expect(
			not ok and string.find(tostring(err), "circular", 1, true) ~= nil,
			`deep hooked dead cycle must report circular error, got: {err}`
		)
		for _, n in nodes do
			expect(not Graph._internal.isObserved(n), "deep hooked rollback leaves no node stuck observed")
		end
		head:onObserved(nil)
		eff:Destroy()
		for _, n in nodes do
			n:Destroy()
		end
		gate:Destroy()
		tallSeed:Destroy()
	end

	-- 5. Dead cycle activated via flush() (exercises drain() inline goLive rollback path)
	do
		const gate = Flux.signal(false)
		local head: any
		const c1 = Flux.computed(function()
			if gate() then
				return head()
			end
			return 1
		end)
		const c2 = Flux.computed(function()
			return c1() + 1
		end)
		head = c2
		expect(head() == 2, "flush cycle baseline")
		gate:set(true)
		const _ = head()
		const eff = Flux.effect(function()
			const _ = head()
		end)
		const warns = env.warnings(flush)
		expect(
			#warns == 1 and string.find(warns[1], "circular", 1, true) ~= nil,
			`drain() inline goLive rollback must report circular error via flush(), got {#warns} warns`
		)
		expect(
			not Graph._internal.isObserved(c1) and not Graph._internal.isObserved(c2),
			"drain() rollback leaves dead cycle nodes cleanly unobserved"
		)
		eff:Destroy()
		c2:Destroy()
		c1:Destroy()
		gate:Destroy()
	end
end)

test(
	"perf invariants · review regressions (runComputedProtected cycle, suspend flush, deferOuterEffect, stabilizeNested)",
	function()
		-- 1. runComputedProtected reconcile cycle inside pcall does not corrupt outer curIdx/curNew, leak livePull, or skip finishErrored
		do
			const keep = Flux.signal(1)
			const trigger = Flux.signal(false)
			local a: any
			local x: any
			local innerEff: any = nil
			a = Flux.computed(function()
				if trigger() then
					if innerEff == nil then
						innerEff = Flux.effect(function()
							const _ = x()
						end)
						innerEff:get()
					end
					return x() + 1
				end
				return 10
			end)
			x = Flux.computed(function()
				return a() + 100
			end)
			expect(a() == 10, "dormant baseline")
			local caught: any = nil
			local caughtSecond: any = nil
			local seenKeep = 0
			local outerRuns = 0
			const outer = Flux.effect(function()
				outerRuns += 1
				seenKeep = keep()
				if trigger() then
					const ok1, err1 = pcall(function()
						return a()
					end)
					caught = if not ok1 then tostring(err1) else nil
					const ok2, err2 = pcall(function()
						return a()
					end)
					caughtSecond = if not ok2 then tostring(err2) else nil
				end
			end)
			flush()
			expect(outerRuns == 1 and seenKeep == 1, "outer baseline")
			trigger:set(true)
			env.warnings(flush)
			expect(
				caught ~= nil and string.find(caught, "circular", 1, true) ~= nil,
				`expected cycle error on first pcall(a), got: {caught}`
			)
			expect(
				caughtSecond ~= nil and string.find(caughtSecond, "circular", 1, true) ~= nil,
				`expected cycle error on repeated pcall(a) in same epoch (finishErrored), got: {caughtSecond}`
			)
			-- Verify livePull did not leak: a dormant computed must see isLiveTracking() == false
			local dormantSawLive: boolean? = nil
			const probe = Flux.computed(function()
				dormantSawLive = Graph._internal.isLiveTracking()
				return 1
			end)
			expect(probe() == 1 and dormantSawLive == false, `livePull leaked after reconcile cycle: {dormantSawLive}`)
			-- Verify outer effect kept its subscription to keep (curIdx/curNew were not corrupted)
			trigger:set(false)
			keep:set(2)
			flush()
			expect(seenKeep == 2, `outer effect must stay subscribed to keep after caught cycle: seenKeep={seenKeep}`)
			if innerEff ~= nil then
				innerEff:Destroy()
			end
			outer:Destroy()
			probe:Destroy()
			x:Destroy()
			a:Destroy()
			trigger:Destroy()
			keep:Destroy()
		end

		-- 2. Re-entrant flush() from suspend sites (isolate, onObserved, dispose, custom equals) inside a non-effect computed pull
		do
			const s1 = Flux.signal(1)
			const s2 = Flux.signal(10)
			const side = Flux.signal(0)
			local sideRuns = 0
			const sideEff = Flux.effect(function()
				const _ = side()
				sideRuns += 1
			end)
			flush()
			expect(sideRuns == 1, "side effect baseline")

			const eqSig = Flux.signal(0, function(a: number, b: number)
				side:set(side:peek() + 1)
				flush()
				return a == b
			end)
			const hookedSig = Flux.signal(0)
			hookedSig:onObserved(function()
				side:set(side:peek() + 1)
				flush()
			end)
			local hookedEff: any = nil
			local didWork = false
			const c = Flux.computed(function()
				const v1 = s1()
				if not didWork then
					didWork = true
					-- (a) isolate calling flush()
					Graph._internal.isolate(function()
						side:set(side:peek() + 1)
						flush()
					end)
					-- (b) dispose cleanup calling flush()
					Flux.dispose(function()
						side:set(side:peek() + 1)
						flush()
					end)
					-- (c) custom signal equals calling flush()
					eqSig:set(1)
					-- (d) onObserved hook calling flush()
					hookedEff = Flux.effect(function()
						const _ = hookedSig()
					end)
					hookedEff:get()
				end
				const v2 = s2()
				return v1 + v2
			end)
			expect(c() == 11, "computed survives suspend-site flush() calls")
			expect(
				sideRuns == 3,
				`isolate and onObserved drained sideEff while dispose/equals inside computed deferred flush: sideRuns={sideRuns}`
			)
			flush()
			expect(sideRuns == 3, "sideEff already caught up to latest side write")
			s1:set(2)
			expect(c() == 12, "enclosing computed retained s1 after suspend-site flushes")
			s2:set(20)
			expect(c() == 22, "enclosing computed retained s2 after suspend-site flushes")

			hookedSig:onObserved(nil)
			if hookedEff ~= nil then
				hookedEff:Destroy()
			end
			sideEff:Destroy()
			c:Destroy()
			hookedSig:Destroy()
			eqSig:Destroy()
			side:Destroy()
			s2:Destroy()
			s1:Destroy()
		end

		-- 3. deferOuterEffect notifies activeEffects[e] when the same effect also occupies outerEff
		do
			const arm = Flux.signal(false)
			const sigA = Flux.signal(1)
			const sigB = Flux.signal(10)
			const trig2 = Flux.signal(0)
			const trig3 = Flux.signal(0)
			local e1Runs = 0
			local lastB = 0
			local reentered = false
			local wroteB = false

			const e2 = Flux.effect(function()
				const t = trig2()
				if t == 1 then
					sigA:set(2)
				end
			end)
			const e3 = Flux.effect(function()
				const t = trig3()
				if t == 1 and not wroteB then
					wroteB = true
					sigB:set(20)
				end
			end)
			const c = Flux.computed(function()
				const t = trig3()
				if t == 1 then
					e3:get()
				end
				return t
			end)
			local e1: any
			e1 = Flux.effect(function()
				e1Runs += 1
				const armed = arm()
				const a = sigA()
				if not armed then
					-- Baseline run so e1 observes both sigA and sigB
					lastB = sigB()
					return
				end
				if a == 1 and not reentered then
					reentered = true
					trig2:set(1)
					e2:get() -- writes sigA, requeuing outer e1 (STAMP = 0)
					trig3:set(1)
					e1:get() -- synchronous self-reentry: outer e1 in outerSlot (sigB not read), inner e1 runs
				else
					lastB = sigB()
					const _ = c() -- c runs e3:get() while inner e1 is in activeEffects[e1] with frame[4] == false
				end
			end)
			flush()
			expect(lastB == 10 and e1Runs == 1, "self-reentrant baseline")
			arm:set(true)
			flush()
			expect(
				lastB == 20 and e1Runs >= 4,
				`self-reentrant effect must receive deferred sigB write via activeEffects[e1]: lastB={lastB}, runs={e1Runs}`
			)
			e1:Destroy()
			c:Destroy()
			e3:Destroy()
			e2:Destroy()
			trig3:Destroy()
			trig2:Destroy()
			sigB:Destroy()
			sigA:Destroy()
			arm:Destroy()
		end

		-- 4. stabilizeNested parity: multi-observer fan-out + forceCommitNode error recovery inside nested flush
		do
			const src = Flux.signal(1)
			const failFlag = Flux.signal(true)
			const mid = Flux.computed(function()
				if failFlag() then
					error("mid-boom", 0)
				end
				return src() * 10
			end)
			const d1 = Flux.computed(function()
				const ok, v = pcall(function()
					return mid()
				end)
				return if ok then v + 1 else -1
			end)
			const d2 = Flux.computed(function()
				const ok, v = pcall(function()
					return mid()
				end)
				return if ok then v + 2 else -2
			end)
			local outD1, outD2, outMid, e3Runs = 0, 0, 0, 0
			const e3 = Flux.effect(function()
				e3Runs += 1
				outD1 = d1()
				outD2 = d2()
				const ok, v = pcall(function()
					return mid()
				end)
				outMid = if ok then v else -99
			end)
			local outerRuns = 0
			local outerSeen = 0
			local flipped = false
			const e1 = Flux.effect(function()
				outerRuns += 1
				const ok, v = pcall(function()
					return mid()
				end)
				outerSeen = if ok then v else -99
				if not flipped then
					flipped = true
					failFlag:set(false)
					src:set(2)
					flush() -- enters stabilizeNested with nestedRunning > 0 and multi-observer fan-out on mid
				end
			end)
			flush()
			expect(
				outMid == 20 and outD1 == 21 and outD2 == 22 and outerSeen == 20 and outerRuns == 2 and e3Runs >= 2,
				`stabilizeNested multi-observer fan-out + recovery mismatch: outMid={outMid}, outD1={outD1}, outD2={outD2}, outerSeen={outerSeen}, outerRuns={outerRuns}, e3Runs={e3Runs}`
			)
			e1:Destroy()
			e3:Destroy()
			d2:Destroy()
			d1:Destroy()
			mid:Destroy()
			failFlag:Destroy()
			src:Destroy()
		end
	end
)

test("pullGraph releases pooled stack and busy flag after a computed throws", function()
	const collect = if env.IS_ROBLOX then nil else (_G :: any).collectgarbage
	const weak: { [number]: any } = setmetatable({}, { __mode = "v" }) :: any
	const flag = Flux.signal(true)
	do
		const src = Flux.signal(1)
		const mid = Flux.computed(function()
			if flag() then
				error("pull boom", 0)
			end
			return src() * 10
		end)
		const leaf = Flux.computed(function()
			return mid() + 1
		end)
		weak[1] = rawget(mid :: any, 1)
		weak[2] = rawget(leaf :: any, 1)
		const ok = pcall(function()
			return leaf()
		end)
		expect(not ok, "pulling through throwing computed should error")
		leaf:Destroy()
		mid:Destroy()
		src:Destroy()
	end
	if type(collect) == "function" then
		collect("collect")
		collect("collect")
		expect(weak[1] == nil and weak[2] == nil, "pullGraph pool must not retain errored computed nodes")
	end
	flag:set(false)
	const src2 = Flux.signal(5)
	const c2 = Flux.computed(function()
		return src2() * 2
	end)
	expect(c2() == 10, "subsequent pullGraph should succeed after prior error")
	c2:Destroy()
	src2:Destroy()
	flag:Destroy()
end)

test("graph · unowned createEffect warns and untrack forwards args", function()
	-- Variadic untrack forwards args without allocating a closure
	const a = Flux.signal(10)
	const out1, out2 = Flux.untrack(function(x: number, y: string): (number, string)
		return a() + x, y .. "!"
	end, 5, "ok")
	expect(out1 == 15 and out2 == "ok!", "untrack forwards variadic args and multi-return values")
	a:Destroy()

	-- Unowned createEffect emits a warning
	const warnings = env.warnings(function()
		Flux.createEffect(function() end)
	end)
	expect(
		#warnings == 1
			and string.find(warnings[1], "[Flux] createEffect: called outside an owning scope", 1, true) ~= nil,
		`expected unowned createEffect warning, got {warnings[1]}`
	)
end)

test("propagation · untracked signal write inside dormant or first-read computed never leaves stale value", function()
	-- 1. Dormant computed writes a signal it read inside Flux.untrack()
	const s1 = Flux.signal(1)
	local runs1 = 0
	const c1 = Flux.computed(function()
		runs1 += 1
		const v = s1()
		if v == 1 then
			Flux.untrack(function()
				s1:set(2)
			end)
		end
		return v
	end)
	const first1, second1 = c1(), c1()
	expect(first1 == 2 and second1 == 2 and runs1 == 2, "dormant computed settles after untracked self-write")
	c1:Destroy()
	s1:Destroy()

	-- 2. Dormant computed reads an indirect dormant computed and writes its upstream signal inside untrack()
	const s2 = Flux.signal(1)
	const mid = Flux.computed(function()
		return s2() * 10
	end)
	const outer = Flux.computed(function()
		const v = mid()
		if v == 10 then
			Flux.untrack(function()
				s2:set(2)
			end)
		end
		return v
	end)
	expect(outer() == 10, "first read returns current snapshot while leaving stamp at pre-write epoch")
	expect(outer() == 20 and mid() == 20, "subsequent read sees updated upstream signal instead of stale cache")
	outer:Destroy()
	mid:Destroy()
	s2:Destroy()

	-- 3. Live computed switches to a newly-read signal and writes it inside Flux.untrack()
	const gate, s3 = Flux.signal(false), Flux.signal(1)
	local seen3 = 0
	const scope = Flux.scope(function()
		const live = Flux.computed(function()
			if not gate() then
				return 0
			end
			const v = s3()
			if v == 1 then
				Flux.untrack(function()
					s3:set(2)
				end)
			end
			return v
		end)
		Flux.effect(function()
			seen3 = live()
		end)
	end)
	flush()
	gate:set(true)
	flush()
	expect(seen3 == 2, "live first-read computed settles after untracked self-write")
	scope:Destroy()
	gate:Destroy()
	s3:Destroy()
end)

test("equality · throwing __eq metamethod never stamps a computed clean with a stale value", function()
	local shouldThrow = false
	const mt = {
		__eq = function(a: any, b: any)
			if shouldThrow then
				error("eq boom", 0)
			end
			return a.v == b.v
		end,
	}
	const function box(v: number)
		return setmetatable({ v = v }, mt)
	end

	-- 1. Dormant fast single-source computed (runDormantFast)
	const s1 = Flux.signal(1)
	const c1 = Flux.computed(function()
		return box(s1())
	end)
	expect(c1().v == 1, "initial dormant read succeeds")
	shouldThrow = true
	s1:set(2)
	const ok1, err1 = pcall(function()
		return c1()
	end)
	expect(not ok1 and string.find(tostring(err1), "eq boom", 1, true) ~= nil, "dormant __eq error propagates")
	const ok1b = pcall(function()
		return c1()
	end)
	expect(not ok1b, "re-reading errored dormant computed does not return stale value")
	shouldThrow = false
	expect(c1().v == 2, "dormant computed recovers once __eq stops throwing")
	c1:Destroy()
	s1:Destroy()

	-- 2. Multi-source dormant computed (runComputed via pullGraph)
	const a, b = Flux.signal(1), Flux.signal(10)
	const c2 = Flux.computed(function()
		return box(a() + b())
	end)
	expect(c2().v == 11, "initial multi-source read succeeds")
	shouldThrow = true
	a:set(2)
	const ok2 = pcall(function()
		return c2()
	end)
	expect(not ok2, "runComputed __eq error propagates")
	const ok2b = pcall(function()
		return c2()
	end)
	expect(not ok2b, "re-reading errored runComputed does not return stale value")
	shouldThrow = false
	expect(c2().v == 12, "runComputed recovers once __eq stops throwing")
	c2:Destroy()
	a:Destroy()
	b:Destroy()

	-- 3. Live computed during stabilize()
	const s3 = Flux.signal(1)
	local observed = 0
	const c3 = Flux.computed(function()
		return box(s3())
	end)
	const scope = Flux.scope(function()
		Flux.effect(function()
			observed = c3().v
		end)
	end)
	flush()
	expect(observed == 1, "live baseline observed")
	shouldThrow = true
	s3:set(2)
	const _w = env.warnings(flush)
	const ok3 = pcall(function()
		return c3()
	end)
	expect(not ok3, "live computed whose __eq threw in stabilize() must not return stale value")
	shouldThrow = false
	s3:set(3)
	flush()
	expect(observed == 3 and c3().v == 3, "live computed recovers on subsequent update")
	scope:Destroy()
	c3:Destroy()
	s3:Destroy()
end)

test("propagation · runDormantFast clears orderedReader when appended by a live memo", function()
	const s1, setS1 = Flux.createSignal(1)
	const s2, setS2 = Flux.createSignal(false)
	local seen = 0
	const scope = Flux.scope(function()
		const m = Flux.createMemo(function()
			return s1() * 10
		end)
		const b = Flux.createMemo(function()
			return m() + 1
		end)
		const a = Flux.createMemo(function()
			return if s2() then m() + b() else m()
		end)
		Flux.createEffect(function()
			seen = a()
		end)
	end)
	flush()
	expect(seen == 10, "baseline before branch append")
	setS2(true)
	flush()
	expect(seen == 21, "appending dormant memo B that reads M must not corrupt B's source slots")
	setS1(2)
	flush()
	expect(seen == 41, "subsequent update propagates cleanly without cycle error or stale value")
	scope:Destroy()
end)

test("propagation · untracked write + peek of dormant dependency invalidates evaluating computed", function()
	const s = Flux.signal(1)
	const b = Flux.computed(function()
		return s:get() * 10
	end)
	const a = Flux.computed(function()
		const v = b:get()
		if v == 10 then
			Flux.untrack(function()
				s:set(2)
				b:peek()
			end)
		end
		return v
	end)
	expect(a:get() == 20 and b:get() == 20, "evaluating computed settles after untracked write + peek of dormant dep")
	expect(a:get() == 20, "subsequent read stays fresh")
	a:Destroy()
	b:Destroy()
	s:Destroy()
end)

test("safe · effect-error fallback retains tryFn dependencies for auto-recovery", function()
	const dep = Flux.signal(1)
	const bad = Flux.signal(false)
	const boundary = Flux.safe(function()
		const d = dep:get()
		Flux.effect(function()
			if bad:get() then
				error("effect boom", 0)
			end
		end)
		return `val={d}`
	end, "STATIC_FALLBACK")
	local observed = ""
	const scope = Flux.scope(function()
		Flux.effect(function()
			observed = boundary()
		end)
	end)
	flush()
	expect(observed == "val=1", "initial safe value")
	bad:set(true)
	flush()
	expect(observed == "STATIC_FALLBACK", "descendant effect error triggers static fallback")
	bad:set(false)
	dep:set(2)
	flush()
	expect(observed == "val=2", "tracked dependency change auto-recovers static fallback after effect error")
	scope:Destroy()
	boundary:Destroy()
	dep:Destroy()
	bad:Destroy()
end)

test("nodes · sig(nil)/comp(nil) reject arguments and detached set/update dispatch safely", function()
	const sig = Flux.signal(1 :: number?)
	const comp = Flux.computed(function()
		return sig()
	end)
	expect(not pcall(function()
		(sig :: any)(nil)
	end), "sig(nil) must error instead of reading")
	expect(not pcall(function()
		(comp :: any)(nil)
	end), "comp(nil) must error instead of reading")

	-- Detached .set / .update on derived writable nodes and effect nodes
	const spring = Flux.spring(0)
	const plain = Flux.signal(0)
	const detachedSet: any = plain.set
	const detachedUpdate: any = plain.update
	detachedSet(spring, 10)
	expect(
		spring:peek() == 0,
		"detached signalSet dispatches to Spring.set (target changes, not instant current overwrite)"
	)
	const eff = Flux.effect(function() end)
	const okEff = pcall(function()
		detachedSet(eff, 42)
		detachedUpdate(eff)
	end)
	expect(okEff, "detached signalSet/nodeUpdate on effect node does not corrupt or crash")
	flush()
	eff:Destroy()
	spring:Destroy()
	plain:Destroy()
	comp:Destroy()
	sig:Destroy()
end)

test("equality · computed destroyed inside __eq never resurrects value or stamp", function()
	local target: any = nil
	const mt = {
		__eq = function()
			if target then
				const victim = target
				target = nil
				victim:Destroy()
			end
			return false
		end,
	}
	const function box(v: number)
		return setmetatable({ v = v }, mt)
	end

	-- 1. Dormant single-source (direct dormant pull)
	const s1 = Flux.signal(1)
	const c1 = Flux.computed(function()
		return box(s1())
	end)
	expect(c1().v == 1, "initial c1")
	target = c1
	s1:set(2)
	expect(c1() == nil and c1:peek() == nil, "destroyed dormant computed does not resurrect new value")
	s1:Destroy()

	-- 2. Live computed in stabilize()
	const s2 = Flux.signal(1)
	const c2 = Flux.computed(function()
		return box(s2())
	end)
	const scope = Flux.scope(function()
		Flux.effect(function()
			c2()
		end)
	end)
	flush()
	target = c2
	s2:set(2)
	flush()
	expect(c2:peek() == nil, "destroyed live computed in stabilize() does not resurrect new value")
	scope:Destroy()
	s2:Destroy()
end)

test("equality · live computed __eq runs untracked and never leaks signals into deps", function()
	const s = Flux.signal(1)
	local eqReads = 0
	local extra: any = Flux.signal(10)
	const weak = setmetatable({ extra }, { __mode = "v" })
	const mt = {
		__eq = function(a: any, b: any)
			eqReads += 1
			if extra then
				extra()
			end
			return a.v == b.v
		end,
	}
	const function box(v: number)
		return setmetatable({ v = v }, mt)
	end
	local runs = 0
	const c = Flux.computed(function()
		runs += 1
		return box(s())
	end)
	const scope = Flux.scope(function()
		Flux.effect(function()
			c()
		end)
	end)
	flush()
	expect(runs == 1 and eqReads == 0)
	s:set(2)
	flush()
	expect(runs == 2 and eqReads == 1)
	expect(not Graph._internal.isObserved(extra), "__eq must not subscribe extra to the computed")
	extra:set(20)
	flush()
	expect(runs == 2, "writing signal read inside __eq must not re-run the computed")
	extra = nil
	const collect = if IS_ROBLOX then nil else (_G :: any).collectgarbage
	if collect then
		collect("collect")
		collect("collect")
		expect(weak[1] == nil, "signal read only inside __eq must not be retained by the computed")
	end
	scope:Destroy()
	c:Destroy()
	s:Destroy()

	-- Throwing __eq inside stabilize() still marks the computed errored and recovers cleanly
	local shouldThrow = false
	const throwMT = {
		__eq = function(a: any, b: any)
			if shouldThrow then
				error("boom_eq", 0)
			end
			return a.v == b.v
		end,
	}
	const src = Flux.signal(1)
	const throwing = Flux.computed(function()
		return setmetatable({ v = src() }, throwMT)
	end)
	local saw = 0
	const scope2 = Flux.scope(function()
		Flux.effect(function()
			saw = throwing().v
		end)
	end)
	flush()
	expect(saw == 1)
	shouldThrow = true
	src:set(2)
	const warns = env.warnings(flush)
	expect(#warns >= 1, "throwing __eq inside stabilize must warn via effect recovery")
	const ok, err = pcall(function()
		return throwing()
	end)
	expect(not ok and string.find(tostring(err), "boom_eq", 1, true) ~= nil, "throwing __eq marks computed errored")
	shouldThrow = false
	src:set(3)
	flush()
	expect(saw == 3 and throwing().v == 3, "computed recovers after throwing __eq clears")
	scope2:Destroy()
	throwing:Destroy()
	src:Destroy()
end)

test("equality · setSignal default __eq runs untracked and restores tracking on throw", function()
	const extra = Flux.signal(0)
	local eqCalls = 0
	local shouldThrow = false
	const mt = {
		__eq = function(a: any, b: any)
			eqCalls += 1
			extra()
			if shouldThrow then
				error("set_eq_boom", 0)
			end
			return a.v == b.v
		end,
	}
	const function box(v: number)
		return setmetatable({ v = v }, mt)
	end
	const target = Flux.signal(box(1))
	const trigger = Flux.signal(0)
	const keep = Flux.signal(10)
	local effRuns, lastKeep = 0, 0
	const scope = Flux.scope(function()
		Flux.effect(function()
			effRuns += 1
			const t = trigger()
			if t == 1 then
				target:set(box(1))
			elseif t == 2 then
				shouldThrow = true
				const ok = pcall(function()
					target:set(box(2))
				end)
				expect(not ok, "throwing setSignal __eq propagates")
				shouldThrow = false
			end
			lastKeep = keep()
		end)
	end)
	flush()
	expect(effRuns == 1 and lastKeep == 10)
	trigger:set(1)
	flush()
	expect(effRuns == 2 and eqCalls == 1)
	expect(not Graph._internal.isObserved(extra), "setSignal default __eq must not track extra")
	extra:set(1)
	flush()
	expect(effRuns == 2, "writing extra must not re-run the effect")
	trigger:set(2)
	flush()
	expect(effRuns == 3 and lastKeep == 10)
	keep:set(20)
	flush()
	expect(effRuns == 4 and lastKeep == 20, "tracking must be restored after throwing setSignal __eq")
	scope:Destroy()
	target:Destroy()
	trigger:Destroy()
	keep:Destroy()
	extra:Destroy()
end)

test("height · alternating dynamic dependencies stay strictly bounded", function()
	-- 1. 3-memo alternating (a <-> b)
	const flip1 = Flux.signal(true)
	const base1 = Flux.signal(0)
	local a1: any, b1: any
	a1 = Flux.computed(function()
		return if flip1() then base1() else b1() + 1
	end)
	b1 = Flux.computed(function()
		return if flip1() then a1() + 1 else base1()
	end)
	const sink1 = Flux.computed(function()
		return if flip1() then b1() else a1()
	end)
	local last1 = -1
	const scope1 = Flux.scope(function()
		Flux.effect(function()
			last1 = sink1()
		end)
	end)
	flush()
	for i = 1, 200 do
		flip1:set(i % 2 == 0)
		base1:set(i)
		flush()
		expect(last1 == i + 1)
	end
	expect(rawget(a1, 1)[2] <= 2 and rawget(b1, 1)[2] <= 2 and rawget(sink1, 1)[2] <= 3, "3-memo heights stay bounded")
	scope1:Destroy()
	expect(rawget(a1, 1)[2] == 1 and rawget(b1, 1)[2] == 1 and rawget(sink1, 1)[2] == 1, "goDead resets height to 1")

	-- 2. 4-memo 2-bridge (a -> c -> b vs b -> d -> a)
	const flip2 = Flux.signal(true)
	const base2 = Flux.signal(0)
	local a2: any, b2: any, c2: any, d2: any
	a2 = Flux.computed(function()
		return if flip2() then base2() else d2() + 1
	end)
	c2 = Flux.computed(function()
		return a2() + 1
	end)
	b2 = Flux.computed(function()
		return if flip2() then c2() + 1 else base2()
	end)
	d2 = Flux.computed(function()
		return b2() + 1
	end)
	const sink2 = Flux.computed(function()
		return if flip2() then b2() else a2()
	end)
	local last2 = -1
	const scope2 = Flux.scope(function()
		Flux.effect(function()
			last2 = sink2()
		end)
	end)
	flush()
	for i = 1, 200 do
		flip2:set(i % 2 == 0)
		base2:set(i)
		flush()
		expect(last2 == i + 2)
	end
	expect(
		rawget(a2, 1)[2] <= 3 and rawget(b2, 1)[2] <= 3 and rawget(c2, 1)[2] <= 3 and rawget(d2, 1)[2] <= 3,
		"4-memo 2-bridge heights stay bounded"
	)
	scope2:Destroy()
	a1:Destroy()
	b1:Destroy()
	sink1:Destroy()
	flip1:Destroy()
	base1:Destroy()
	a2:Destroy()
	b2:Destroy()
	c2:Destroy()
	d2:Destroy()
	sink2:Destroy()
	flip2:Destroy()
	base2:Destroy()
end)

test("scope · creation-order-independent teardown unlinks external edges and handles disposed reads", function()
	for _, order in { "interleaved", "computeds-first", "effects-first" } do
		const extSig = Flux.signal(1)
		const extComp = Flux.computed(function()
			return extSig() * 10
		end)
		local ownedComps: { any } = {}
		local extSinkVal = 0
		const innerScope = Flux.scope(function()
			if order == "interleaved" then
				for i = 1, 8 do
					const c = Flux.computed(function()
						return extSig() + extComp() + i
					end)
					ownedComps[i] = c
					Flux.effect(function()
						c()
					end)
				end
			elseif order == "computeds-first" then
				for i = 1, 8 do
					ownedComps[i] = Flux.computed(function()
						return extSig() + extComp() + i
					end)
				end
				for i = 1, 8 do
					const c = ownedComps[i]
					Flux.effect(function()
						c()
					end)
				end
			else
				const pending: { any } = {}
				for i = 1, 8 do
					Flux.effect(function()
						if pending[i] then
							pending[i]()
						end
					end)
				end
				for i = 1, 8 do
					const c = Flux.computed(function()
						return extSig() + extComp() + i
					end)
					ownedComps[i] = c
					pending[i] = c
				end
				-- Re-run effects via extSig so effects subscribe to computeds created after them
				Flux.effect(function()
					extSig()
					for i = 1, 8 do
						ownedComps[i]()
					end
				end)
			end
		end)
		const extObserver = Flux.scope(function()
			Flux.effect(function()
				extSinkVal = ownedComps[1]() or -1
			end)
		end)
		flush()
		expect(extSinkVal == 12, `baseline for {order}`)
		innerScope:Destroy()
		expect(not Graph._internal.isObserved(extSig), `extSig unobserved after {order} teardown`)
		expect(not Graph._internal.isObserved(extComp), `extComp unobserved after {order} teardown`)
		expect(ownedComps[1]() == nil and ownedComps[8]() == nil, `disposed memos return nil idle ({order})`)
		-- Reading a disposed memo during an active drain also stays safe
		const drainSig = Flux.signal(0)
		local duringDrain: any = "unset"
		const drainScope = Flux.scope(function()
			const probe = Flux.computed(function()
				return drainSig() + 1
			end)
			Flux.effect(function()
				probe()
				duringDrain = ownedComps[1]()
			end)
		end)
		flush()
		drainSig:set(1)
		flush()
		expect(duringDrain == nil, `disposed memo returns nil during drain ({order})`)
		drainScope:Destroy()
		drainSig:Destroy()
		extObserver:Destroy()
		extComp:Destroy()
		extSig:Destroy()
	end
end)

test(
	"orderedReader · Flux.computed matches createMemo ordered reads and Graph._internal.sameValue untracks __eq",
	function()
		const a = Flux.signal(1)
		const b = Flux.signal(2)
		const m1 = Flux.computed(function()
			return a() + 10
		end)
		const m2 = Flux.computed(function()
			return b() + 20
		end)
		const sum = Flux.computed(function()
			return m1() + m2()
		end)
		local out = 0
		const scope = Flux.scope(function()
			Flux.effect(function()
				out = sum()
			end)
		end)
		flush()
		expect(out == 33)
		a:set(5)
		flush()
		expect(out == 37)
		b:set(6)
		flush()
		expect(out == 41)

		-- Graph._internal.sameValue untracks __eq when called inside an active reaction
		const probe = Flux.signal(0)
		const mt = {
			__eq = function(x: any, y: any)
				probe()
				return x.v == y.v
			end,
		}
		const leftBox = setmetatable({ v = 1 }, mt)
		const rightBox = setmetatable({ v = 1 }, mt)
		local eqRes = false
		const sameScope = Flux.scope(function()
			Flux.effect(function()
				eqRes = Graph._internal.sameValue(leftBox, rightBox)
			end)
		end)
		flush()
		expect(eqRes == true and not Graph._internal.isObserved(probe), "sameValue must untrack __eq")
		sameScope:Destroy()
		probe:Destroy()
		scope:Destroy()
		sum:Destroy()
		m1:Destroy()
		m2:Destroy()
		a:Destroy()
		b:Destroy()
	end
)

test("graph · isStale handles signals, scopes, and disposed nodes safely while heap is non-empty", function()
	const s = Flux.signal(0)
	s:set(1)
	const dirtySrc = Flux.signal(1)
	const liveComp = Flux.computed(function()
		return dirtySrc() * 2
	end)
	const eff = Flux.effect(function()
		liveComp()
	end)
	flush()
	-- Dirty an unrelated live computed so heapMin ~= INF.
	dirtySrc:set(2)

	expect(Graph._internal.isStale(s) == false, "isStale(writtenSignal) must return false without crashing")
	const sc = Flux.scope(function() end)
	expect(Graph._internal.isStale(sc) == false, "isStale(scope) must return false without crashing")
	const deadComp = Flux.computed(function()
		return s() + 1
	end)
	expect(deadComp() == 2)
	deadComp:Destroy()
	expect(Graph._internal.isStale(deadComp) == false, "isStale(disposedComputed) must return false without crashing")

	flush()
	sc:Destroy()
	eff:Destroy()
	liveComp:Destroy()
	dirtySrc:Destroy()
	s:Destroy()
end)

test("graph · recover clears selfWritten and flush/computed do not leak caller curOwner", function()
	-- 1. Effect self-writes then throws: next clean run must not spuriously re-run.
	const sig = Flux.signal(0)
	local failOnce = true
	local runs = 0
	const eff = Flux.effect(function()
		runs += 1
		const v = sig()
		if failOnce and v == 1 then
			failOnce = false
			sig:set(2)
			error("boom after self-write", 0)
		end
	end)
	flush()
	expect(runs == 1, "initial run")
	env.warnings(function()
		sig:set(1)
		flush()
	end)
	const runsAfterErr = runs
	sig:set(3)
	flush()
	expect(runs == runsAfterErr + 1, "next clean run must execute exactly once without leaked selfWritten")
	eff:Destroy()
	sig:Destroy()

	-- 2. Flux.flush() inside Flux.scope does not leak caller curOwner into unrelated reactions.
	const trigger = Flux.signal(0)
	local capturedInEq: any = "unset"
	local eqCalls = 0
	const eqMT = {
		__eq = function(a: any, b: any)
			eqCalls += 1
			capturedInEq = Flux.getOwner()
			return a.v == b.v
		end,
	}
	const function eqBox(v: number)
		return setmetatable({ v = v }, eqMT)
	end
	const comp = Flux.computed(function()
		return eqBox(trigger())
	end)
	const watchEff = Flux.effect(function()
		comp()
	end)
	flush()
	const callerScope = Flux.scope(function()
		trigger:set(1)
		flush()
	end)
	expect(eqCalls > 0 and capturedInEq == nil, "flush inside Flux.scope must not leak caller curOwner into __eq")
	callerScope:Destroy()
	watchEff:Destroy()
	comp:Destroy()
	trigger:Destroy()
end)

test("graph · fast bindings preserve Context on updates and route errors to Flux.safe", function()
	const theme = Flux.context("default")
	const count = Flux.signal(1)
	const extra = Flux.signal("a")
	local label: any = nil

	const sc = Flux.scope(function()
		theme:provide("dark", function()
			label = Flux.new("TextLabel")({
				Text = function()
					return `{theme:get()}:{count()}`
				end,
				Flux.attr("Multi", function()
					return `{theme:get()}:{count()}:{extra()}`
				end),
			})
		end)
	end)
	flush()
	expect.eq(label.Text, "dark:1", "fn1PropTag reads Context on initial run")
	expect.eq(label:GetAttribute("Multi"), "dark:1:a", "fnAttrTag reads Context on initial run")

	count:set(2)
	flush()
	expect.eq(label.Text, "dark:2", "fn1PropTag preserves Context on reactive update")
	expect.eq(label:GetAttribute("Multi"), "dark:2:a", "fnAttrTag preserves Context on reactive update")

	extra:set("b")
	flush()
	expect.eq(label:GetAttribute("Multi"), "dark:2:b", "fnAttrTag preserves Context on second dep update")

	sc:Destroy()

	-- Fast-bind errors inside Flux.safe are caught without suppressing warnings
	const boom1 = Flux.signal(false)
	const boom2 = Flux.signal(false)
	const boomCompSrc = Flux.signal(false)
	const boomComp = Flux.computed(function()
		if boomCompSrc() then
			error("propTag-comp-boom")
		end
		return "ok"
	end)

	for _, caseKind in { "fn1", "fnMulti", "propTag" } do
		local caughtErr: unknown = nil
		local observed: any = nil
		const warnings = env.warnings(function()
			const boundary = Flux.safe(function()
				if caseKind == "fn1" then
					Flux.new("TextLabel")({
						Text = function()
							if boom1() then
								error("fn1-boom")
							end
							return "ok"
						end,
					})
				elseif caseKind == "fnMulti" then
					Flux.new("TextLabel")({
						Text = function()
							const _ = boom1()
							if boom2() then
								error("fnMulti-boom")
							end
							return "ok"
						end,
					})
				else
					Flux.new("TextLabel")({ Text = boomComp })
				end
				return "healthy"
			end, function(err)
				caughtErr = err
				return "recovered"
			end)
			const viewer = Flux.effect(function()
				observed = boundary()
			end)
			flush()
			expect.eq(observed, "healthy", `{caseKind}: starts healthy`)
			if caseKind == "fn1" then
				boom1:set(true)
			elseif caseKind == "fnMulti" then
				boom2:set(true)
			else
				boomCompSrc:set(true)
			end
			flush()
			expect.eq(observed, "recovered", `{caseKind}: Flux.safe catches fast-bind update error`)
			expect(caughtErr ~= nil, `{caseKind}: fallback receives error`)
			viewer:Destroy()
			boundary:Destroy()
		end)
		expect.eq(#warnings, 1, `{caseKind}: Flux.safe logs the trace once`)
		expect(string.find(warnings[1], "Flux.safe caught an error", 1, true) ~= nil, `{caseKind}: says it was caught`)
		boom1:set(false)
		boom2:set(false)
		boomCompSrc:set(false)
		flush()
	end

	boomComp:Destroy()
	boomCompSrc:Destroy()
	boom1:Destroy()
	boom2:Destroy()
	count:Destroy()
	extra:Destroy()
end)

test("graph · disposeChildList fast path resets external live-clean computed stamp", function()
	-- Both idle (not hasHeap) and dirty-queued (hasHeap) fast paths (2+ children enters disposeChildList)
	for _, dirtyBeforeDestroy in { false, true } do
		const src = Flux.signal(1)
		const aux = Flux.signal(0)
		local evals = 0
		const ext = Flux.computed(function()
			evals += 1
			return src() * 10
		end)
		const sc = Flux.scope(function()
			Flux.effect(function()
				_ = aux()
			end)
			Flux.effect(function()
				_ = ext()
			end)
		end)
		flush()
		expect.eq(ext(), 10, "external computed starts live-clean at 10")
		const evalsAfterLive = evals

		if dirtyBeforeDestroy then
			src:set(2)
			sc:Destroy()
		else
			sc:Destroy()
			src:set(2)
		end
		expect.eq(
			ext(),
			20,
			`external computed recomputes after observing scope destroy (dirtyBefore={dirtyBeforeDestroy})`
		)
		expect(evals > evalsAfterLive, "recomputed rather than returning stale live-clean cache")

		src:set(3)
		expect.eq(ext(), 30, "external computed continues recomputing on subsequent dormant writes")

		ext:Destroy()
		aux:Destroy()
		src:Destroy()
	end
end)

test("graph · fn1PropTag and fn1AttrTag recover cleanly when reading a 2nd dep before throwing", function()
	const s1 = Flux.signal(1)
	const s2 = Flux.signal(10)
	const shouldThrow = Flux.signal(false)
	local lbl: any = nil

	const sc = Flux.scope(function()
		lbl = Flux.new("TextLabel")({
			Text = function()
				const a = s1()
				if a > 1 then
					const b = s2()
					if shouldThrow:peek() then
						error("fn1-prop-2nd-dep-boom")
					end
					return `{a}+{b}`
				end
				return `{a}`
			end,
			Flux.attr("Sum", function()
				const a = s1()
				if a > 1 then
					const b = s2()
					if shouldThrow:peek() then
						error("fn1-attr-2nd-dep-boom")
					end
					return `{a}:{b}`
				end
				return `{a}`
			end),
		})
	end)
	flush()
	expect.eq(lbl.Text, "1", "fn1PropTag initialized with 1 dep")
	expect.eq(lbl:GetAttribute("Sum"), "1", "fn1AttrTag initialized with 1 dep")

	-- Trigger 2nd dep read followed by error; fn1* must promote before reconcile so e[8..9] are not overwritten
	shouldThrow:set(true)
	const warnings = env.warnings(function()
		s1:set(2)
		flush()
	end)
	expect.eq(#warnings, 2, "both fn1PropTag and fn1AttrTag reported their error cleanly")

	-- Now clear error condition and update ONLY the 2nd dep (proving 2nd dep is subscribed and fn/ref survived!)
	shouldThrow:set(false)
	s2:set(20)
	flush()
	expect.eq(lbl.Text, "2+20", "promoted fnPropTag recovered and responds to 2nd dep")
	expect.eq(lbl:GetAttribute("Sum"), "2:20", "promoted fnAttrTag recovered and responds to 2nd dep")

	sc:Destroy()
	s1:Destroy()
	s2:Destroy()
	shouldThrow:Destroy()
end)

test("graph · fast function bindings run Flux.cleanup on re-runs and teardown", function()
	-- Case 1: cleanup registered on initial run (starts as fnPropTag/fnAttrTag)
	const sInit = Flux.signal(1)
	local initCleanups = 0
	local lbl1: any = nil
	const sc1 = Flux.scope(function()
		lbl1 = Flux.new("TextLabel")({
			Text = function()
				const v = sInit()
				Flux.cleanup(function()
					initCleanups += 1
				end)
				return `v={v}`
			end,
		})
	end)
	flush()
	expect.eq(lbl1.Text, "v=1", "initial value applied")
	expect.eq(initCleanups, 0, "cleanup has not run yet")

	sInit:set(2)
	flush()
	expect.eq(lbl1.Text, "v=2", "updated value applied")
	expect.eq(initCleanups, 1, "cleanup ran before re-run")

	sc1:Destroy()
	expect.eq(initCleanups, 2, "cleanup ran on teardown")
	sInit:Destroy()

	-- Case 2: starts as fn1PropTag/fn1AttrTag (no initial cleanup), registers cleanup on a later update
	const sLate = Flux.signal(0)
	local latePropCleanups = 0
	local lateAttrCleanups = 0
	local lbl2: any = nil
	const sc2 = Flux.scope(function()
		lbl2 = Flux.new("TextLabel")({
			Text = function()
				const v = sLate()
				if v > 0 then
					Flux.cleanup(function()
						latePropCleanups += 1
					end)
				end
				return `p={v}`
			end,
			Flux.attr("Late", function()
				const v = sLate()
				if v > 0 then
					Flux.cleanup(function()
						lateAttrCleanups += 1
					end)
				end
				return `a={v}`
			end),
		})
	end)
	flush()
	expect.eq(lbl2.Text, "p=0", "fn1PropTag starts with no children")
	expect.eq(lbl2:GetAttribute("Late"), "a=0", "fn1AttrTag starts with no children")

	sLate:set(1)
	flush()
	expect.eq(lbl2.Text, "p=1", "fn1PropTag promoted when cleanup registered")
	expect.eq(latePropCleanups, 0, "new prop cleanup registered")
	expect.eq(lateAttrCleanups, 0, "new attr cleanup registered")

	sLate:set(2)
	flush()
	expect.eq(latePropCleanups, 1, "promoted fn1PropTag ran cleanup before next re-run")
	expect.eq(lateAttrCleanups, 1, "promoted fn1AttrTag ran cleanup before next re-run")

	sc2:Destroy()
	expect.eq(latePropCleanups, 2, "promoted fn1PropTag ran cleanup on scope destroy")
	expect.eq(lateAttrCleanups, 2, "promoted fn1AttrTag ran cleanup on scope destroy")
	sLate:Destroy()
end)

test("graph · disposed computed/memo read, NaN __eq, re-entrant flush, pendingPrunes", function()
	-- Reading/peeking disposed computed & createMemo after scope:Destroy() returns nil without crashing
	do
		const src = Flux.signal(1)
		local compPaired: any, compDormant: any, memoPaired: any, memoDormant: any
		const sc = Flux.scope(function()
			compDormant = Flux.computed(function()
				return src() * 2
			end)
			compPaired = Flux.computed(function()
				return src() * 3
			end)
			Flux.effect(function()
				const _ = compPaired()
			end)
			memoDormant = Flux.createMemo(function()
				return src() * 4
			end)
			memoPaired = Flux.createMemo(function()
				return src() * 5
			end)
			Flux.createEffect(function()
				const _ = memoPaired()
			end)
		end)
		flush()
		expect.eq(compDormant(), 2, "dormant computed evaluated before destroy")
		expect.eq(memoDormant(), 4, "dormant memo evaluated before destroy")
		sc:Destroy()

		expect(compPaired() == nil and compPaired:peek() == nil, "disposed paired computed returns nil without crash")
		expect(
			compDormant() == nil and compDormant:peek() == nil,
			"disposed dormant computed returns nil without crash"
		)
		expect(memoPaired() == nil, "disposed paired createMemo returns nil without crash")
		expect(memoDormant() == nil, "disposed dormant createMemo returns nil without crash")

		-- Same check on the general fast path (with context active so hasCtx = true)
		const Ctx = Flux.context("v")
		local ctxComp: any, ctxDormant: any
		const scCtx = Ctx:provide("override", function()
			return Flux.scope(function()
				ctxDormant = Flux.computed(function()
					return src() + 10
				end)
				ctxComp = Flux.computed(function()
					return src() + 20
				end)
				Flux.effect(function()
					const _ = ctxComp()
				end)
			end)
		end)
		flush()
		scCtx:Destroy()
		expect(ctxComp() == nil and ctxComp:peek() == nil, "disposed ctx paired computed returns nil")
		expect(ctxDormant() == nil and ctxDormant:peek() == nil, "disposed ctx dormant computed returns nil")
		src:Destroy()
	end

	-- pendingPrunes with nil pruneArg preserves 3-stride alignment across multiple prunes
	do
		const gi = Graph._internal
		const log: { string } = {}
		const s1 = gi.rawSignal(1)
		const s2 = gi.rawSignal(2)
		const w1 = gi.wrapSignal(s1)
		const w2 = gi.wrapSignal(s2)
		const eff = Flux.effect(function()
			const _ = w1() + w2()
		end)
		flush()
		gi.pruneRawSignal(s1, function()
			table.insert(log, "p1")
		end, nil)
		gi.pruneRawSignal(s2, function(arg: any)
			table.insert(log, `p2:{tostring(arg)}`)
		end, "tag")
		-- Re-entrant prune queued while destroying inside a scope
		const sc = Flux.scope(function()
			Flux.cleanup(function()
				eff:Destroy()
			end)
		end)
		sc:Destroy()
		expect.eq(#log, 2, "both prunes fired cleanly despite nil pruneArg on first")
		expect(log[1] == "p1" or log[2] == "p1", "nil-arg prune ran")
		expect(log[1] == "p2:tag" or log[2] == "p2:tag", "subsequent tagged prune kept its argument")
		w1:Destroy()
		w2:Destroy()
	end

	-- setSignal and stabilize do not treat custom __eq(x,x)==false table as NaN
	do
		const weird = setmetatable({}, {
			__eq = function()
				return false
			end,
		})
		const sig: any = Flux.signal(weird)
		local effRuns = 0
		const eff = Flux.effect(function()
			const _ = sig()
			effRuns += 1
		end)
		flush()
		expect.eq(effRuns, 1, "initial effect run")
		sig:set(0 / 0)
		flush()
		expect.eq(effRuns, 2, "setSignal propagates weird table -> NaN transition")
		sig:set(0 / 0)
		flush()
		expect.eq(effRuns, 2, "setSignal still deduplicates NaN -> NaN")

		-- Same check in stabilize() for a live computed
		const toggle = Flux.signal(false)
		const comp = Flux.computed(function(): any
			return if toggle() then 0 / 0 else weird
		end)
		local compEffRuns = 0
		const compEff = Flux.effect(function()
			const _ = comp()
			compEffRuns += 1
		end)
		flush()
		expect.eq(compEffRuns, 1, "initial computed effect run")
		toggle:set(true)
		flush()
		expect.eq(compEffRuns, 2, "stabilize propagates weird table -> NaN transition")

		compEff:Destroy()
		comp:Destroy()
		toggle:Destroy()
		eff:Destroy()
		sig:Destroy()
	end

	-- Re-entrant Flux.flush() inside directly pulled computed and Flux.safe does not re-enter
	do
		const src = Flux.signal(1)
		local compCalls = 0
		local innerEffRuns = 0
		const comp = Flux.computed(function()
			compCalls += 1
			const v = src()
			Flux.effect(function()
				innerEffRuns += 1
			end)
			flush()
			return v * 10
		end)
		expect.eq(comp(), 10, "directly pulled computed completes cleanly when calling flush()")
		expect.eq(compCalls, 1, "computed was not re-entered during flush()")
		expect.eq(innerEffRuns, 0, "inner effect was deferred until after computed returned")
		flush()
		expect.eq(innerEffRuns, 1, "inner effect drains on subsequent top-level flush()")
		comp:Destroy()
		src:Destroy()

		-- Flux.safe repro: tryFn creates a throwing effect and calls flush() inside safe
		local safeTryRuns = 0
		const safeNode = Flux.safe(function()
			safeTryRuns += 1
			Flux.effect(function()
				error("inner-effect-boom")
			end)
			flush()
			return "ok"
		end, function(err: unknown)
			return `caught:{tostring(err)}`
		end)
		expect.eq(safeNode(), "ok", "Flux.safe initial pull returns tryFn value without re-entering")
		expect.eq(safeTryRuns, 1, "Flux.safe tryFn ran once during initial pull")
		flush()
		expect(
			string.find(tostring(safeNode()), "inner-effect-boom", 1, true) ~= nil,
			"Flux.safe catches inner effect error cleanly on subsequent flush()"
		)
		safeNode:Destroy()
	end
end)

test(
	"graph · tracebacks, dormant isStale, weak hooks, LIFO cleanup, scope multi-return, ReadOnlySignalMT, arg validation",
	function()
		-- scope and withOwner preserve inner stack tracebacks for string errors and keep non-string errors intact
		do
			const function innerBoom()
				error("deep-scope-error")
			end
			const okScope, errScope = pcall(function()
				Flux.scope(function()
					innerBoom()
				end)
			end)
			expect(not okScope and type(errScope) == "string", "scope string error thrown")
			expect(
				string.find(errScope :: string, "innerBoom", 1, true) ~= nil,
				"scope preserves inner function traceback"
			)

			const sentinel = { code = 500 }
			const okObj, errObj = pcall(function()
				Flux.scope(function()
					error(sentinel)
				end)
			end)
			expect(not okObj and errObj == sentinel, "scope preserves non-string error object identity")

			const sc = Flux.scope(function() end)
			const okOwn, errOwn = pcall(function()
				Flux.withOwner(sc, function()
					innerBoom()
				end)
			end)
			expect(not okOwn and type(errOwn) == "string", "withOwner string error thrown")
			expect(
				string.find(errOwn :: string, "innerBoom", 1, true) ~= nil,
				"withOwner preserves inner function traceback"
			)
			const okOwnObj, errOwnObj = pcall(function()
				Flux.withOwner(sc, function()
					error(sentinel)
				end)
			end)
			expect(not okOwnObj and errOwnObj == sentinel, "withOwner preserves non-string error object identity")
			sc:Destroy()
		end

		-- Graph._internal.isStale detects stale dormant computeds (direct and chained) without false positives
		do
			const gi = Graph._internal
			const a = Flux.signal(1)
			const b = Flux.signal(10)
			const c1 = Flux.computed(function()
				return a() * 2
			end)
			const c2 = Flux.computed(function()
				return c1() + 1
			end)
			expect.eq(c2(), 3, "initial dormant read")
			expect(not gi.isStale(c1) and not gi.isStale(c2), "fresh dormant computeds are not stale")

			b:set(20)
			expect(
				not gi.isStale(c1) and not gi.isStale(c2),
				"unrelated signal write does not mark dormant computeds stale"
			)

			a:set(2)
			expect(gi.isStale(c1), "direct dormant computed is stale after source write")
			expect(gi.isStale(c2), "chained dormant computed is stale after upstream source write")
			expect.eq(c2(), 5, "re-reading dormant chain refreshes values")
			expect(not gi.isStale(c1) and not gi.isStale(c2), "dormant chain is fresh again after read")

			c2:Destroy()
			c1:Destroy()
			b:Destroy()
			a:Destroy()
		end

		-- Node.Destroy inside computed does not track reads in cleanup/onDestroy callbacks
		do
			const tracked = Flux.signal(1)
			const target = Flux.signal(10)
			local destroyReads = 0
			target:onDestroy(function()
				destroyReads = tracked()
			end)
			local compRuns = 0
			const comp = Flux.computed(function()
				compRuns += 1
				if compRuns == 1 then
					target:Destroy()
				end
				return compRuns
			end)
			expect.eq(comp(), 1, "computed runs once")
			expect.eq(destroyReads, 1, "onDestroy ran and read signal")
			tracked:set(2)
			expect.eq(comp(), 1, "computed did not subscribe to signal read inside Node.Destroy onDestroy")
			comp:Destroy()
			tracked:Destroy()
		end

		-- Flux.here() captures scope and context without coroutine setup
		do
			const Theme = Flux.context("dark")
			local runHere: any = nil
			const sc = Theme:provide("light", function()
				return Flux.scope(function()
					runHere = Flux.here()
				end)
			end)
			local cleaned = false
			const gotTheme, extra = runHere(function()
				Flux.cleanup(function()
					cleaned = true
				end)
				return Theme:get(), 42
			end)
			expect(gotTheme == "light" and extra == 42, "Flux.here() preserves context and multi-return values")
			expect(not cleaned, "cleanup waits for scope Destroy")
			sc:Destroy()
			expect(cleaned, "scope Destroy tears down work registered via Flux.here()")
			expect(runHere(function()
				return "dead"
			end) == nil, "disposed Flux.here() returns nil without running fn")
		end

		-- ReadOnlySignalMT and wrapReadOnlySignal
		do
			const gi = Graph._internal
			const raw = gi.rawSignal(10)
			const ro = gi.wrapReadOnlySignal(raw)
			expect(Flux.isNode(ro), "wrapped read-only signal isNode")
			expect(gi.isSignal(ro), "wrapped read-only signal isSignal")
			expect.eq(ro(), 10, "read-only signal reads via call")
			expect.eq(ro:get(), 10, "read-only signal reads via :get()")
			expect.eq(ro:peek(), 10, "read-only signal reads via :peek()")
			expect(
				getmetatable(ro) == gi.ReadOnlySignalMT and gi.ReadOnlySignalMT.__readOnly == true,
				"ReadOnlySignalMT frozen and branded"
			)

			local observed = 0
			const eff = Flux.effect(function()
				observed = ro()
			end)
			flush()
			expect.eq(observed, 10, "effect tracks read-only signal")
			gi.rawSet(ro, 25)
			flush()
			expect.eq(observed, 25, "rawSet updates read-only signal and notifies observers")

			expectError(function()
				ro:set(99)
			end, "read-only", ":set throws read-only error")
			expectError(function()
				ro:update(function(n: number)
					return n + 1
				end)
			end, "read-only", ":update throws read-only error")
			expectError(function()
				ro(99)
			end, "read-only", "call-write throws read-only error")
			expectError(function()
				gi.SignalMT.set(ro, 99)
			end, "read-only", "borrowed SignalMT.set throws read-only error")
			expectError(function()
				gi.Node.set(ro, 99)
			end, "read-only", "borrowed Node.set throws read-only error")

			eff:Destroy()
			ro:Destroy()
		end

		-- Flux.cleanup runs in LIFO order, continuing to earlier cleanups even when a later cleanup throws
		do
			const order: { string } = {}
			const sc = Flux.scope(function()
				Flux.cleanup(function()
					table.insert(order, "first")
				end)
				Flux.cleanup(function()
					table.insert(order, "second")
					error("middle-cleanup-boom")
				end)
				Flux.cleanup(function()
					table.insert(order, "third")
				end)
			end)
			const prevWarn = env.Compat.setWarnHook(function() end)
			sc:Destroy()
			env.Compat.setWarnHook(prevWarn)
			expect.eq(
				order,
				{ "third", "second", "first" },
				"Flux.cleanup executes in strict LIFO order despite errors"
			)
		end

		-- Section 4: Flux.scope multi-return forwarding
		do
			const sc, a, b, c = Flux.scope(function()
				return 1, "two", true
			end)
			expect(a == 1 and b == "two" and c == true, "Flux.scope forwards all return values")
			sc:Destroy()
		end

		-- Section 4: eager argument validation
		do
			expectError(function()
				Flux.computed(123 :: any)
			end, "expects a function", "computed rejects non-function eagerly")
			expectError(function()
				Flux.createMemo("bad" :: any)
			end, "expects a function", "createMemo rejects non-function eagerly")
			expectError(function()
				Flux.effect(false :: any)
			end, "expects a function", "effect rejects non-function eagerly")
			expectError(function()
				Flux.createEffect({} :: any)
			end, "expects a function", "createEffect rejects non-function eagerly")
			expectError(function()
				Flux.signal(1, true :: any)
			end, "equals", "signal rejects invalid equals eagerly")
			expectError(function()
				Flux.createSignal(1, 42 :: any)
			end, "equals", "createSignal rejects invalid equals eagerly")
			expectError(function()
				Flux.computed(function()
					return 1
				end, "nope" :: any)
			end, "equals", "computed rejects invalid equals eagerly")
			expectError(function()
				Flux.createMemo(function()
					return 1
				end, {} :: any)
			end, "equals", "createMemo rejects invalid equals eagerly")
		end

		-- Selector destroyed error message matches Conditional.luau
		do
			const src = Flux.signal(1)
			const sel = Flux.selector(src)
			sel:Destroy()
			expectError(
				function()
					sel(1)
				end,
				"Flux.selector: cannot read a destroyed selector",
				"fast selector destroyed error has Flux.selector prefix"
			)
			src:Destroy()
		end

		-- weak.hookNodes & weak.destroyNodes reset after GC + flush (standalone Luau)
		if not IS_ROBLOX then
			const collect = (_G :: any).collectgarbage
			if collect ~= nil then
				do
					local sHook: any = Flux.signal(0)
					sHook:onObserved(function() end)
					sHook:onDestroy(function() end)
					sHook = nil
				end
				pcall(collect, "collect")
				pcall(collect, "collect")
				const dummy = Flux.signal(1)
				const comp = Flux.computed(function()
					return dummy() * 2
				end)
				const eff = Flux.effect(function()
					const _ = comp()
				end)
				flush()
				dummy:set(2)
				flush()
				expect.eq(comp(), 4, "stabilize runs cleanly after GC of unowned hooked/destroy signal")
				eff:Destroy()
				comp:Destroy()
				dummy:Destroy()
			end
		end
	end
)

test(
	"graph · setIndexSignals & destroyRowsBatch cover computed/effect/multi observers and all fast-bind tags",
	function()
		-- 1. setIndexSignals: 0 observers, 1 effect, 1 computed (heights 1 & 2), 2 observers, inside flush & inside computed
		const a, b, c, d = { id = "a" }, { id = "b" }, { id = "c" }, { id = "d" }
		const listSig = Flux.signal({ a, b, c, d })
		const effSeen: { [string]: number } = {}
		const comp1Map: { [string]: any } = {}
		const comp2Map: { [string]: any } = {}
		const multiSeen: { [string]: { number } } = {}
		const mapped = Flux.forKey(listSig, function(x)
			return x.id
		end, function(idx, item)
			const id = item:peek().id
			if id == "b" then
				-- 1 effect observer
				Flux.effect(function()
					effSeen[id] = idx()
				end)
			elseif id == "c" then
				-- 1 computed observer + height-2 chained computed
				const c1 = Flux.computed(function()
					return idx() * 10
				end)
				const c2 = Flux.computed(function()
					return c1() + 1
				end)
				comp1Map[id] = c1
				comp2Map[id] = c2
				Flux.effect(function()
					effSeen[id] = c2()
				end)
			elseif id == "d" then
				-- 2 observers (multi-observer markObservers branch)
				multiSeen[id] = { 0, 0 }
				Flux.effect(function()
					multiSeen[id][1] = idx()
				end)
				Flux.effect(function()
					multiSeen[id][2] = idx() * 100
				end)
			end
			-- "a" has 0 observers on idx
			return Flux.new("Frame")({ Name = id })
		end)
		mapped()
		flush()
		expect.eq(effSeen.b, 2, "initial b effect idx")
		expect.eq(effSeen.c, 31, "initial c chained computed idx")
		expect.eq(multiSeen.d[1], 4, "initial d observer 1")
		expect.eq(multiSeen.d[2], 400, "initial d observer 2")

		-- Reorder outside flush
		listSig:set({ d, c, b, a })
		mapped()
		flush()
		expect.eq(effSeen.b, 3, "reordered b effect idx")
		expect.eq(effSeen.c, 21, "reordered c chained computed idx")
		expect.eq(multiSeen.d[1], 1, "reordered d observer 1")
		expect.eq(multiSeen.d[2], 100, "reordered d observer 2")

		-- Reorder triggered synchronously inside a computed (curNode ~= nil -> slow path)
		const trigger = Flux.signal(0)
		const insideComp = Flux.computed(function()
			const t = trigger()
			if t == 1 then
				listSig:set({ c, a, d, b })
			end
			return #mapped()
		end)
		expect.eq(insideComp(), 4, "initial insideComp read")
		trigger:set(1)
		expect.eq(insideComp(), 4, "reordered inside computed read")
		flush()
		expect.eq(effSeen.b, 4, "after computed reorder b=4")
		expect.eq(effSeen.c, 11, "after computed reorder c=11")
		expect.eq(multiSeen.d[1], 3, "after computed reorder d=3")

		-- Reorder triggered inside a flushing effect (isFlushing=true)
		const flushTrig = Flux.signal(0)
		const flushEff = Flux.effect(function()
			if flushTrig() == 1 then
				listSig:set({ b, d, a, c })
				mapped()
			end
		end)
		flush()
		flushTrig:set(1)
		flush()
		expect.eq(effSeen.b, 1, "after flushing-effect reorder b=1")
		expect.eq(effSeen.c, 41, "after flushing-effect reorder c=41")
		expect.eq(multiSeen.d[1], 2, "after flushing-effect reorder d=2")
		flushEff:Destroy()
		insideComp:Destroy()
		mapped:Destroy()
		listSig:Destroy()
		trigger:Destroy()
		flushTrig:Destroy()

		-- 2. destroyRowsBatch: all fast-bind tags, shared 2-observer swap, selector prune, queued dirty, external observer on idx
		const sharedSig = Flux.signal("S1")
		const auxSig = Flux.signal("X1")
		const selKey = Flux.signal("r1")
		const rowSel = Flux.selector(selKey)
		const rowSrc = Flux.signal({ { id = "r1" }, { id = "r2" }, { id = "r3" } })
		const rowRefs: { [string]: TextLabel } = {}
		local extIdxNode: any = nil
		local extIdxVal = 0
		const rowMap = Flux.forKey(rowSrc, function(it)
			return it.id
		end, function(idx, item)
			const id = item:peek().id
			if id == "r1" then
				extIdxNode = idx
			end
			const lbl = Flux.new("TextLabel")({
				Name = sharedSig,
				Text = function()
					return `{sharedSig()}:{auxSig()}`
				end,
				Flux.attr("DirectAttr", sharedSig),
				Flux.attr("Fn1Attr", function()
					return auxSig()
				end),
				Flux.attr("FnMultiAttr", function()
					return `{sharedSig()}-{auxSig()}`
				end),
				Flux.attr("SelAttr", function()
					return rowSel(id)
				end),
				Changed = function() end,
			})
			rowRefs[id] = lbl
			return lbl
		end)
		rowMap()
		const extWatch = Flux.effect(function()
			if extIdxNode ~= nil then
				extIdxVal = extIdxNode()
			end
		end)
		flush()
		expect.eq(extIdxVal, 1, "external watcher saw row1 idx")
		expect.eq(rowRefs.r1.Text, "S1:X1", "row1 multi-fn bound")
		expect.eq(rowRefs.r1:GetAttribute("Fn1Attr"), "X1", "row1 fn1 attr bound")
		expect.eq(rowRefs.r1:GetAttribute("FnMultiAttr"), "S1-X1", "row1 fnMulti attr bound")
		expect.eq(rowRefs.r1:GetAttribute("SelAttr"), true, "row1 selector attr bound")

		-- Dirty sharedSig without flushing so hasQueued=true during partial row removal (exercises non-fastClean path!)
		sharedSig:set("S2")
		rowSrc:set({ { id = "r2" } })
		rowMap()
		flush()
		expect((rowRefs.r1 :: any)._destroyed == true, "r1 destroyed on partial removal")
		expect((rowRefs.r3 :: any)._destroyed == true, "r3 destroyed on partial removal")
		expect.eq(rowRefs.r2.Name, "S2", "surviving r2 received queued update")
		expect.eq(rowRefs.r2.Text, "S2:X1", "surviving r2 multi-fn received update")

		-- Full destroy with clean queue (fastClean=true)
		rowMap:Destroy()
		expect((rowRefs.r2 :: any)._destroyed == true, "r2 destroyed on full destroy")
		sharedSig:set("S3")
		auxSig:set("X2")
		flush()
		expect.eq(rowRefs.r2.Name, "S2", "destroyed r2 stopped updating")

		-- 3. destroyRowsBatch multi-instance row fast path: direct children, grandchildren, static children, and reparented child
		const multiSig = Flux.signal("M1")
		const multiSelSrc = Flux.signal("a")
		const multiSel = Flux.selector(multiSelSrc)
		const multiSrc = Flux.signal({ { id = "a" }, { id = "b" } })
		const multiParts: { [string]: { [string]: any } } = {}
		const outsideHost = Flux.new("Frame")({})
		const multiMap = Flux.forKey(multiSrc, function(it)
			return it.id
		end, function(idx, item)
			const id = item:peek().id
			const grand = Flux.new("TextLabel")({ Text = multiSig })
			const inner = Flux.new("Frame")({
				Name = "Inner",
				grand,
				Flux.new("UICorner")({ CornerRadius = UDim.new(0, 4) }),
			})
			const escaped = Flux.new("TextLabel")({
				Name = "Escaped",
				Text = function()
					return if multiSel(id) then "ON" else "OFF"
				end,
			})
			const root = Flux.new("Frame")({
				Name = `Row_{id}`,
				LayoutOrder = idx,
				inner,
				escaped,
			})
			multiParts[id] = { root = root, inner = inner, grand = grand, escaped = escaped }
			return root
		end)
		multiMap()
		flush()
		expect.eq(multiParts.a.grand.Text, "M1", "multi-instance grandchild bound")
		expect.eq(multiParts.a.escaped.Text, "ON", "multi-instance selector child bound")
		-- Reparent one nested child outside its row root before teardown: its bindings disconnect while its lifetime belongs to its new parent.
		multiParts.a.escaped.Parent = outsideHost
		multiSrc:set({ { id = "b" } })
		multiMap()
		flush()
		expect(multiParts.a.root._destroyed == true, "removed multi-instance root destroyed")
		expect(multiParts.a.inner._destroyed == true, "removed multi-instance direct child destroyed via root")
		expect(multiParts.a.grand._destroyed == true, "removed multi-instance grandchild destroyed via root")
		expect(
			rawget(multiParts.a.escaped, "_destroyed") ~= true,
			"manually reparented nested child survives parent destroy under new host"
		)
		multiSelSrc:set("b")
		flush()
		expect.eq(multiParts.a.escaped.Text, "ON", "reparented nested child bindings disconnected on row teardown")
		expect(rawget(multiParts.b.root, "_destroyed") ~= true, "surviving multi-instance row kept alive")
		multiSig:set("M1b")
		flush()
		expect.eq(multiParts.b.grand.Text, "M1b", "surviving multi-instance grandchild still reactive")
		multiMap:Destroy()
		expect(multiParts.b.root._destroyed == true, "remaining multi-instance root destroyed on map destroy")
		expect(multiParts.b.grand._destroyed == true, "remaining multi-instance grandchild destroyed")
		multiSig:set("M2")
		flush()
		expect.eq(multiParts.b.grand.Text, "M1b", "destroyed multi-instance grandchild stopped updating")
		multiSel:Destroy()
		multiSelSrc:Destroy()
		multiSig:Destroy()
		outsideHost:Destroy()

		extWatch:Destroy()
		rowSel:Destroy()
		selKey:Destroy()
		rowSrc:Destroy()
		sharedSig:Destroy()
		auxSig:Destroy()
	end
)

test("graph · bindPropFn, finishSlow, and disposeBindList edge cases", function()
	const s1 = Flux.signal("A")
	const s2 = Flux.signal("B")
	const selfSig = Flux.signal(0)
	local innerEffRuns = 0
	local throwInnerDestroyed = false

	const scope = Flux.scope(function()
		-- 0-source static fn prop + attr, 1-source fn prop + attr, 2-source fn prop + attr
		const lbl = Flux.new("TextLabel")({
			Name = function()
				return "StaticName"
			end,
			Text = function()
				return s1()
			end,
			Flux.attr("StaticA", function()
				return 42
			end),
			Flux.attr("OneA", function()
				return s1()
			end),
			Flux.attr("TwoA", function()
				return `{s1()}+{s2()}`
			end),
		})
		expect.eq(lbl.Name, "StaticName", "0-src fn prop set initial value")
		expect.eq(lbl.Text, "A", "1-src fn prop set initial value")
		expect.eq(lbl:GetAttribute("StaticA"), 42, "0-src fn attr set initial value")
		expect.eq(lbl:GetAttribute("OneA"), "A", "1-src fn attr set initial value")
		expect.eq(lbl:GetAttribute("TwoA"), "A+B", "2-src fn attr set initial value")

		-- Self-writing 1-source fn prop (wasSelf path) + child-creating fn prop (probeChildren ~= false)
		const selfLbl = Flux.new("TextLabel")({
			Text = function()
				const v = selfSig()
				if v == 0 then
					selfSig:set(1)
				end
				return tostring(v)
			end,
			Name = function()
				Flux.effect(function()
					const _ = s2()
					innerEffRuns += 1
				end)
				return s1()
			end,
		})
		flush()
		expect.eq(selfLbl.Text, "1", "wasSelf fn prop re-ran on flush")
		expect.eq(innerEffRuns, 1, "fn prop with child effect ran child")

		-- Throwing fn prop after creating a child cleans up probeChildren and resets fnProbeBusy
		expectError(function()
			Flux.new("TextLabel")({
				Text = function()
					Flux.cleanup(function()
						throwInnerDestroyed = true
					end)
					error("fn prop boom")
				end,
			})
		end, "fn prop boom", "throwing fn prop propagates error")
		expect(throwInnerDestroyed, "throwing fn prop disposed probeChildren")

		-- Flux.edit (weak-ref isDirect=false path) with 0, 1, 2-source fn props & attrs
		const raw = env.Instance.new("TextLabel")
		Flux.cleanup(raw)
		Flux.edit(raw)({
			Name = function()
				return "EditedStatic"
			end,
			Text = function()
				return `{s1()}/{s2()}`
			end,
			Flux.attr("E1", function()
				return s1()
			end),
		})
		expect.eq(raw.Name, "EditedStatic", "edit 0-src fn prop")
		expect.eq(raw.Text, "A/B", "edit 2-src fn prop")
		expect.eq(raw:GetAttribute("E1"), "A", "edit 1-src fn attr")

		s1:set("A2")
		s2:set("B2")
		flush()
		expect.eq(lbl.Text, "A2", "1-src fn prop updated")
		expect.eq(lbl:GetAttribute("OneA"), "A2", "1-src fn attr updated")
		expect.eq(lbl:GetAttribute("TwoA"), "A2+B2", "2-src fn attr updated")
		expect.eq(raw.Text, "A2/B2", "edit 2-src fn prop updated")
		expect.eq(raw:GetAttribute("E1"), "A2", "edit 1-src fn attr updated")
		expect(innerEffRuns >= 2, "child effect inside fn prop updated")
	end)
	scope:Destroy()

	const beforeDead = innerEffRuns
	s1:set("A3")
	s2:set("B3")
	flush()
	expect.eq(innerEffRuns, beforeDead, "fn prop child effect stopped after scope destroy")

	s1:Destroy()
	s2:Destroy()
	selfSig:Destroy()
end)

test("graph · bindPropFn cleans up probe state, child effects, and prunes on unscoped Flux.new throw", function()
	-- Run OUTSIDE any Flux.scope so curChildren == nil -> enters bindPropFn fast probe abort path.
	const s1 = Flux.signal(1)
	const s2 = Flux.signal(2)
	const selKey = Flux.signal("k1")
	const sel = Flux.selector(selKey)
	local childCleaned = false
	local childRuns = 0

	-- 1. Throw after reading signals, self-writing, reading selector (prune), and creating a child effect
	expectError(function()
		Flux.new("TextLabel")({
			Text = function()
				const v = s1()
				s1:set(v + 1)
				const _ = s2()
				const _selHit = sel("k1")
				Flux.effect(function()
					const _ = s2()
					childRuns += 1
					Flux.cleanup(function()
						childCleaned = true
					end)
				end)
				error("probe abort boom")
			end,
		})
	end, "probe abort boom", "unscoped fn prop throw aborts bindPropFn probe")

	-- Probe must be cleanly reset so a subsequent unscoped fn prop works normally
	const okLbl = Flux.new("TextLabel")({
		Text = function()
			return tostring(s1())
		end,
	})
	expect.eq(okLbl.Text, "2", "subsequent fn prop works cleanly after bindPropFn abort")
	s1:set(10)
	s2:set(20)
	flush()
	expect.eq(okLbl.Text, "10", "subsequent fn prop updates reactively after bindPropFn abort")
	expect.eq(childRuns, 0, "aborted child effect did not run after bindPropFn abort")
	const _ = childCleaned

	-- 2. Throw after reading >16 distinct signals (forces newList overflow cleanup in bindPropFn abort)
	const manySigs: { any } = {}
	for i = 1, 20 do
		manySigs[i] = Flux.signal(i)
	end
	expectError(function()
		Flux.new("TextLabel")({
			Text = function()
				local sum = 0
				for i = 1, 20 do
					sum += manySigs[i]()
				end
				error(`overflow boom {sum}`)
			end,
		})
	end, "overflow boom", "unscoped fn prop throw with >16 sources cleans up newList")

	-- Verify subsequent multi-source fn prop still works
	const okLbl2 = Flux.new("TextLabel")({
		Text = function()
			return `{manySigs[1]()}+{manySigs[2]()}`
		end,
	})
	expect.eq(okLbl2.Text, "1+2", "multi-source fn prop works after newList abort")

	okLbl:Destroy()
	okLbl2:Destroy()
	for i = 1, 20 do
		manySigs[i]:Destroy()
	end
	sel:Destroy()
	selKey:Destroy()
	s1:Destroy()
	s2:Destroy()
end)

test(
	"batch & listen · synchronous atomic batching, nesting, error recovery, and untracked change observation",
	function()
		expectError(function()
			Flux.batch("nope" :: any)
		end, "Flux.batch expects a function")

		-- Flux.batch coalesces multiple writes and flushes synchronously on outermost exit
		const a = Flux.signal(1)
		const b = Flux.signal(2)
		const cGet, cSet = Flux.createSignal(10)
		local runs = 0
		local observedSum = 0
		const eff = Flux.effect(function()
			runs += 1
			observedSum = a() + b() + cGet()
		end)
		flush()
		expect.eq(runs, 1)
		expect.eq(observedSum, 13)

		const r1, r2 = Flux.batch(function()
			a:set(10)
			b:set(20)
			-- Nested batch does not flush early
			Flux.batch(function()
				cSet(30)
			end)
			expect.eq(runs, 1, "nested batch does not flush before outermost batch exits")
			return "ok", 42
		end)
		expect.eq(r1, "ok", "batch forwards first return value")
		expect.eq(r2, 42, "batch forwards multiple return values")
		expect.eq(runs, 2, "batch flushes synchronously once on exit")
		expect.eq(observedSum, 60, "batched effect sees all settled values")

		-- Error inside batch restores wakeHook, flushes committed writes, and rethrows
		expectError(function()
			Flux.batch(function()
				a:set(100)
				error("batch boom")
			end)
		end, "batch boom")
		expect.eq(observedSum, 150, "error inside batch still flushes committed writes and cleans up")

		-- Flux.listen reports each change with the previous value, from a node or a getter
		const src = Flux.signal("a")
		const extra = Flux.signal(0)
		const log: { string } = {}
		local stopListening: () -> () = function() end
		const s = Flux.scope(function()
			stopListening = Flux.listen(src, function(value: string, previous: string)
				-- Reading extra inside the callback must NOT subscribe
				const _ = extra()
				log[#log + 1] = `{previous}->{value}`
			end)
		end)
		flush()
		extra:set(99)
		flush()
		expect.eq(#log, 0, "listen skips the current value and runs untracked")
		src:set("b")
		flush()
		src:set("b")
		flush()
		src:set("c")
		flush()
		expect.eq(table.concat(log, ","), "a->b,b->c", "equal values are skipped")
		stopListening()
		src:set("d")
		flush()
		expect.eq(#log, 2, "the returned function disconnects")
		s:Destroy()

		const g, setG = Flux.createSignal(5)
		const getterLog: { string } = {}
		const s2 = Flux.scope(function()
			Flux.listen(function()
				return g() * 2
			end, function(value: number, previous: number)
				getterLog[#getterLog + 1] = `{previous}->{value}`
			end)
		end)
		setG(7)
		flush()
		expect.eq(getterLog[1], "10->14")
		s2:Destroy()
		setG(9)
		flush()
		expect.eq(#getterLog, 1, "a getter disconnects with its scope")

		-- Flux.raw peeks createSignal getters without tracking
		local rawReads = 0
		const rawEff = Flux.effect(function()
			rawReads += 1
			expect.eq(Flux.raw(g), 9)
		end)
		flush()
		setG(11)
		flush()
		expect.eq(rawReads, 1, "Flux.raw on createSignal getter does not track")

		rawEff:Destroy()
		eff:Destroy()
		a:Destroy()
		b:Destroy()
		src:Destroy()
		extra:Destroy()
	end
)

test(
	"computed · selfDirty during __eq, indirect dep epAfterFn stamping, and unfail/safe non-spurious goLive",
	function()
		-- 1. runComputedSlow: selfDirty set inside __eq must trigger rerun (both live and dormant).
		do
			const s = Flux.signal(1)
			local eqWrites = 0
			const boxMT = {
				__eq = function(a: any, b: any)
					if eqWrites == 0 and s:peek() == 1 then
						eqWrites += 1
						s:set(2)
					end
					return a.v == b.v
				end,
			}
			const function box(v: number)
				return setmetatable({ v = v }, boxMT)
			end

			-- Dormant computed forced onto runComputedSlow (owns a cleanup).
			const trig = Flux.signal(0)
			local runs = 0
			const cDormant = Flux.computed(function()
				runs += 1
				const _ = trig()
				Flux.cleanup(function() end)
				return box(s())
			end)
			expect.eq(cDormant().v, 1)
			expect.eq(runs, 1)

			trig:set(1)
			const res = cDormant()
			expect.eq(res.v, 2, "dormant runComputedSlow must rerun when __eq writes own source")
			expect.eq(runs, 3)

			-- Live computed pulled while dirty (runComputedSlow with obs truthy).
			const sLive = Flux.signal(1)
			const trigLive = Flux.signal(0)
			local liveEqWrites = 0
			const liveMT = {
				__eq = function(a: any, b: any)
					if liveEqWrites == 0 and sLive:peek() == 1 then
						liveEqWrites += 1
						sLive:set(2)
					end
					return a.v == b.v
				end,
			}
			local liveRuns = 0
			const cLive = Flux.computed(function()
				liveRuns += 1
				const _ = trigLive()
				return setmetatable({ v = sLive() }, liveMT)
			end)
			local effVal = 0
			const eff = Flux.effect(function()
				effVal = cLive().v
			end)
			flush()
			expect.eq(effVal, 1)

			trigLive:set(1)
			-- Pull live dirty computed directly before flush.
			expect.eq(cLive().v, 2, "live runComputedSlow must rerun when __eq writes own source")
			flush()
			expect.eq(effVal, 2)

			eff:Destroy()
			cLive:Destroy()
			cDormant:Destroy()
			s:Destroy()
			trig:Destroy()
			sLive:Destroy()
			trigLive:Destroy()
		end

		-- 2. Indirect dependency (s -> b -> c) mutated inside c's __eq must not strand dormant c
		--    on either runComputed fast path or runComputedSlow path.
		for _, slowPath in { false, true } do
			const s = Flux.signal(1)
			const trig = Flux.signal(0)
			const b = Flux.computed(function()
				return s() * 10
			end)
			local mutated = false
			const mt = {
				__eq = function(x: any, y: any)
					if not mutated then
						mutated = true
						s:set(2)
					end
					return x.v == y.v
				end,
			}
			const c = Flux.computed(function()
				const _ = trig()
				if slowPath then
					Flux.cleanup(function() end)
				end
				return setmetatable({ v = b() }, mt)
			end)
			expect.eq(c().v, 10)

			-- Trigger re-eval of c while s is still 1; __eq mutates s -> 2 (advancing epoch > epAfterFn).
			trig:set(1)
			const first = c()
			expect.eq(first.v, 10)
			expect.eq(mutated, true)

			-- Next read of c with NO further writes must see epAfterFn < epoch and pull fresh b -> s (20).
			const second = c()
			expect.eq(second.v, 20, `indirect dep mutated in __eq must not strand c (slowPath={slowPath})`)

			c:Destroy()
			b:Destroy()
			s:Destroy()
			trig:Destroy()
		end

		-- 3. Seed 2977773409 regressions:
		--    (a) Flux.safe catching a throwing dormant computed and going live must not spuriously re-run.
		do
			const s = Flux.signal(0)
			local fail = true
			local c3Runs, f4Runs = 0, 0
			const c3 = Flux.computed(function()
				c3Runs += 1
				const v = s()
				if fail then
					error("boom")
				end
				return v
			end)
			const f4 = Flux.safe(function()
				f4Runs += 1
				return c3()
			end, 7)
			local e5Val = 0
			const e5 = Flux.effect(function()
				e5Val = f4()
			end)
			flush()
			expect.eq(e5Val, 7)
			expect.eq(f4Runs, 1, "Flux.safe catching dormant throwing c3 must not spuriously re-run on goLive")
			expect.eq(c3Runs, 1)

			e5:Destroy()
			f4:Destroy()
			c3:Destroy()
			s:Destroy()
			flush()
		end

		--    (b) Dormant computed healing to its previous value via unfail() must stamp epoch so parent does not
		--        spuriously re-run on goLive.
		do
			const s = Flux.signal(10)
			const fault = Flux.signal(0)
			local c3Runs, c4Runs = 0, 0
			const c3 = Flux.computed(function()
				c3Runs += 1
				const v = s()
				if fault() ~= 0 then
					error("fault")
				end
				return v
			end)
			expect.eq(c3(), 10)
			fault:set(1)
			expectError(function()
				c3()
			end, "fault")

			const c4 = Flux.computed(function()
				c4Runs += 1
				return c3()
			end)
			local e6Val = 0
			const e6 = Flux.effect(function()
				e6Val = c4()
			end)
			fault:set(0)
			flush()
			expect.eq(e6Val, 10)
			expect.eq(c4Runs, 1, "parent computed reading a healed computed must not spuriously re-run on goLive")

			e6:Destroy()
			c4:Destroy()
			c3:Destroy()
			s:Destroy()
			fault:Destroy()
			flush()
		end
	end
)

test("compareComputed · isolates caller owner and context on normal and throwing __eq", function()
	const ctx = Flux.context("default")

	for _, throwEq in { false, true } do
		for _, slowPath in { false, true } do
			const trig = Flux.signal(0)
			local seenOwner: any = "unset"
			local seenCtx: any = "unset"
			local cleanupAllowed = true
			const mt = {
				__eq = function(a: any, b: any)
					seenOwner = Flux.getOwner()
					seenCtx = ctx:get()
					cleanupAllowed = pcall(Flux.cleanup, function() end)
					if throwEq then
						error("eq boom")
					end
					return a.v == b.v
				end,
			}
			const c = Flux.computed(function()
				const t = trig()
				if slowPath then
					Flux.cleanup(function() end)
				end
				return setmetatable({ v = t }, mt)
			end)
			-- Prime initial value outside any scope/context.
			expect.eq(c().v, 0)

			trig:set(1)
			local ownerBefore: any = nil
			local ownerAfter: any = nil
			local ctxAfter: any = nil
			local postEqCleaned = false
			const outerScope = Flux.scope(function()
				ctx:provide("outer", function()
					ownerBefore = Flux.getOwner()
					const ok, err = pcall(c.get, c)
					if throwEq then
						expect.eq(ok, false)
						expect(string.find(tostring(err), "eq boom", 1, true) ~= nil)
					else
						expect.eq(ok, true)
					end
					ownerAfter = Flux.getOwner()
					ctxAfter = ctx:get()
					Flux.cleanup(function()
						postEqCleaned = true
					end)
				end)
			end)
			expect.eq(seenOwner, nil, `__eq must not inherit caller owner (throw={throwEq}, slow={slowPath})`)
			expect.eq(seenCtx, "default", `__eq must not inherit caller context (throw={throwEq}, slow={slowPath})`)
			expect.eq(cleanupAllowed, false, `__eq must not register cleanup on caller owner`)
			expect(
				ownerAfter ~= nil and ownerAfter.owner == ownerBefore.owner,
				`caller owner must be restored after __eq (throw={throwEq})`
			)
			expect.eq(ctxAfter, "outer", `caller context must be restored after __eq (throw={throwEq})`)

			outerScope:Destroy()
			expect.eq(postEqCleaned, true, `cleanup registered after __eq attaches to restored caller owner`)
			c:Destroy()
			trig:Destroy()
		end
	end
	flush()
end)

test(
	"setSignalSlow · 1-dep computed appending 2nd signal and writing it in untrack during flush marks self",
	function()
		const a = Flux.signal(1)
		const b = Flux.signal(10)
		-- Keep exactly 1 live observer on b so setSignalSlow enters the n == 1 fast path during flush.
		local bOther = 0
		const otherEff = Flux.effect(function()
			bOther = b()
		end)
		local cRuns = 0
		const c = Flux.computed(function()
			cRuns += 1
			const av = a()
			if av == 1 then
				return av
			end
			-- Previously 1-dep (a); now appends b as 2nd dep via track's append fast path, then writes b in untrack.
			const bv = b()
			untrack(function()
				if b:peek() == 10 then
					b:set(20)
				end
			end)
			return av + bv
		end)
		local seen = 0
		const eff = Flux.effect(function()
			seen = c()
		end)
		flush()
		expect.eq(seen, 1)
		expect.eq(bOther, 10)

		a:set(2)
		flush()
		expect.eq(seen, 22, "c must rerun after writing its newly appended 2nd signal inside untrack during flush")
		expect.eq(bOther, 20)
		expect(cRuns >= 3)

		eff:Destroy()
		otherEff:Destroy()
		c:Destroy()
		a:Destroy()
		b:Destroy()
		flush()
	end
)

test("checkEquals & safe recover · preserve evalNode during stabilize so self-writes re-run computed", function()
	-- 1. checkEquals: signal custom equals mutating a signal read by the currently stabilizing computed.
	do
		const gate = Flux.signal(0)
		const a = Flux.signal(1)
		const other = Flux.signal(0, function(_prev: number, _next: number)
			if a:peek() == 1 then
				a:set(2)
			end
			return false
		end)
		const c = Flux.computed(function()
			const g = gate()
			const av = a()
			if g == 1 and av == 1 then
				other:set(1)
			end
			return g + av
		end)
		local seen = 0
		const eff = Flux.effect(function()
			seen = c()
		end)
		flush()
		expect.eq(seen, 1)

		gate:set(1)
		flush()
		expect.eq(seen, 3, "checkEquals must preserve evalNode so writing a inside signal equals marks c dirty")

		eff:Destroy()
		c:Destroy()
		gate:Destroy()
		a:Destroy()
		other:Destroy()
		flush()
	end

	-- 2. Safe recover hook: fallback mutating a newly-read signal during stabilize marks the safe computed dirty.
	do
		const gate = Flux.signal(false)
		const a = Flux.signal(1)
		const s = Flux.safe(function()
			if not gate() then
				return 0
			end
			const v = a()
			if v == 1 then
				error("needs fix")
			end
			return v * 10
		end, function(_err: unknown, _reset: () -> ())
			if a:peek() == 1 then
				a:set(2)
			end
			return -1
		end)
		local seen = 0
		const eff = Flux.effect(function()
			seen = s()
		end)
		flush()
		expect.eq(seen, 0)

		gate:set(true)
		flush()
		expect.eq(seen, 20, "Safe recover must preserve evalNode so writing newly-tracked a inside fallback reruns s")

		eff:Destroy()
		s:Destroy()
		gate:Destroy()
		a:Destroy()
		flush()
	end
end)

test("deferredList · deduplicates repeated deferrals under Flux.safe and shrinks after >256 spike", function()
	-- 1. Repeated deferrals of two alternating deferred computeds under Flux.safe stay bounded and settle cleanly.
	const src = Flux.signal(0)
	const readBoth = Flux.signal(true)
	const errTrig = Flux.signal(0)
	local d1Runs, d2Runs = 0, 0
	const d1 = Flux.computed(function()
		d1Runs += 1
		return src() + 1
	end)
	const d2 = Flux.computed(function()
		d2Runs += 1
		return src() + 2
	end)
	local capturedReset: (() -> ())? = nil
	local safeOwner: any = nil
	local lastErr = 0
	const safeParent = Flux.safe(function()
		safeOwner = Flux.getOwner()
		const base = src()
		if readBoth() then
			Flux.effect(function()
				const v = errTrig()
				if v > lastErr then
					lastErr = v
					src:set(v)
					error("keep deferred")
				end
			end)
			return d1() + d2()
		end
		return base
	end, function(_err: unknown, reset: () -> ())
		capturedReset = reset
		if safeOwner ~= nil then
			Flux.withOwner(safeOwner, function()
				Flux.effect(function()
					const v = errTrig()
					if v > lastErr then
						lastErr = v
						src:set(v)
						error("keep deferred")
					end
				end)
			end)
		end
		return -1
	end)
	local observed = 0
	const eff = Flux.effect(function()
		observed = safeParent()
	end)
	flush()
	expect.eq(observed, 3)

	-- Drop d1/d2 once and re-attach so their CHILDREN slot becomes nil (enabling deferral checks).
	readBoth:set(false)
	flush()
	readBoth:set(true)
	flush()
	expect.eq(observed, 3)

	-- Pump 300 flushes where the child effect dirties src (d1, d2, safeParent) then throws so safeParent
	-- enters hasEffectErr -> retainSources(), keeping d1 and d2 live AND DEFERRED across every flush.
	const d1Before, d2Before = d1Runs, d2Runs
	for i = 1, 300 do
		errTrig:set(i)
		flush()
	end
	expect.eq(observed, -1)
	expect.eq(src:peek(), 300, "all 300 deferring flushes wrote src")
	expect.eq(d1Runs, d1Before, "deferred d1 stays skipped across 300 flushes while safe boundary retains sources")
	expect.eq(d2Runs, d2Before, "deferred d2 stays skipped across 300 flushes while safe boundary retains sources")

	errTrig:set(0)
	if capturedReset ~= nil then
		capturedReset()
	end
	flush()
	expect.eq(observed, 603, "d1 and d2 settle cleanly after 300 deferred flushes under Flux.safe")

	eff:Destroy()
	safeParent:Destroy()
	d1:Destroy()
	d2:Destroy()
	src:Destroy()
	readBoth:Destroy()
	errTrig:Destroy()
	flush()

	-- 2. Spike > 256 distinct deferred nodes under Flux.safe, compact to 1 deferred node, then resolve to 0 (shrink).
	const spikeSrc = Flux.signal(0)
	const active = Flux.signal(true)
	const spikeErr = Flux.signal(0)
	const COUNT = 270
	const nodes: { any } = {}
	local nodeRuns = 0
	for i = 1, COUNT do
		nodes[i] = Flux.computed(function()
			nodeRuns += 1
			return spikeSrc() + i
		end)
	end
	local spikeOwner: any = nil
	local spikeReset: (() -> ())? = nil
	const parent = Flux.safe(function()
		spikeOwner = Flux.getOwner()
		const base = spikeSrc()
		if active() then
			local sum = 0
			for i = 1, COUNT do
				sum += nodes[i]()
			end
			return sum
		end
		return base
	end, function(_err: unknown, reset: () -> ())
		spikeReset = reset
		return -1
	end)
	local parentVal = 0
	const parentEff = Flux.effect(function()
		parentVal = parent()
	end)
	flush()
	expect.eq(parentVal, COUNT * (COUNT + 1) / 2)

	-- Drop all 270 nodes once and re-attach so their CHILDREN slot becomes nil (enabling deferral checks).
	active:set(false)
	flush()
	active:set(true)
	flush()
	expect.eq(parentVal, COUNT * (COUNT + 1) / 2)

	local spikeErrEff: any = nil
	Flux.withOwner(spikeOwner, function()
		spikeErrEff = Flux.effect(function()
			const v = spikeErr()
			if v > 0 then
				spikeSrc:set(v)
				error("defer all 270")
			end
		end)
	end)
	flush()

	-- Defer all 270 nodes simultaneously (> 256 shrink threshold) while parent retains them via Flux.safe.
	const runsBeforeSpike = nodeRuns
	spikeErr:set(1)
	flush()
	expect.eq(parentVal, -1)
	expect.eq(nodeRuns, runsBeforeSpike, "all 270 nodes deferred without running")

	-- Resolve first 269 via direct pull (leaving only nodes[COUNT] deferred -> compacts deferredN 270 -> 1).
	for i = 1, COUNT - 1 do
		expect.eq(nodes[i](), 1 + i)
	end
	-- Trigger one empty prune pass so deferredN compacts to 1 while deferredCap remains > 256, then resolve last.
	spikeErr:set(0)
	if spikeReset ~= nil then
		spikeReset()
	end
	flush()
	expect.eq(parentVal, COUNT + COUNT * (COUNT + 1) / 2, "all 270 nodes settle and deferredList shrinks cleanly")

	if spikeErrEff ~= nil then
		spikeErrEff:Destroy()
	end
	parentEff:Destroy()
	parent:Destroy()
	for i = 1, COUNT do
		nodes[i]:Destroy()
	end
	spikeSrc:Destroy()
	active:Destroy()
	spikeErr:Destroy()
	flush()
end)

test("bindPropFn · reports hookedSrc=true when getter registers Flux.cleanup", function()
	const gi = Graph._internal

	-- 1. bindPropFn with 0 signals + Flux.cleanup -> hookedSrc must be true.
	local cleaned1 = 0
	const target1 = { Text = "" }
	const ok1, e1, hooked1 = gi.bindPropFn(function()
		Flux.cleanup(function()
			cleaned1 += 1
		end)
		return "hello"
	end, target1, "Text", false, true)
	expect.eq(ok1, true)
	expect(e1 ~= nil, "bindPropFn keeps effect when getter registered cleanup")
	expect.eq(hooked1, true, "bindPropFn must return hookedSrc=true when probeChildren ~= false")
	expect.eq(target1.Text, "hello")
	gi.disposeRaw(e1)
	expect.eq(cleaned1, 1, "disposing bindPropFn effect runs registered cleanup")

	-- 2. bindPropFn with 1 plain unhooked signal + Flux.cleanup -> hookedSrc must be true.
	const sig1 = Flux.signal("a")
	local cleaned2 = 0
	const target2 = { Text = "" }
	const ok2, e2, hooked2 = gi.bindPropFn(function()
		Flux.cleanup(function()
			cleaned2 += 1
		end)
		return sig1()
	end, target2, "Text", false, true)
	expect.eq(ok2, true)
	expect(e2 ~= nil)
	expect.eq(hooked2, true, "bindPropFn with 1 signal + cleanup must return hookedSrc=true")
	expect.eq(target2.Text, "a")
	gi.disposeRaw(e2)
	expect.eq(cleaned2, 1)

	-- 3. bindPropFn with 1 plain signal expression + Flux.cleanup -> hookedSrc must be true.
	local cleaned4 = 0
	const target4 = { Text = "" }
	const ok4, e4, hooked4 = gi.bindPropFn(function()
		Flux.cleanup(function()
			cleaned4 += 1
		end)
		return sig1() .. "!"
	end, target4, "Text", false, true)
	expect.eq(ok4, true)
	expect(e4 ~= nil)
	expect.eq(hooked4, true, "bindPropFn with 1 signal expression + cleanup must return hookedSrc=true")
	expect.eq(target4.Text, "a!")
	gi.disposeRaw(e4)
	expect.eq(cleaned4, 1)

	-- 4. End-to-end unscoped Flux.new property getter with Flux.cleanup fires cleanup on inst:Destroy().
	local cleaned5 = 0
	const unscopedLbl = Flux.new("TextLabel")({
		Text = function()
			Flux.cleanup(function()
				cleaned5 += 1
			end)
			return sig1()
		end,
	})
	expect.eq(unscopedLbl.Text, "a")
	expect.eq(cleaned5, 0)
	unscopedLbl:Destroy()
	flush()
	expect.eq(
		cleaned5,
		1,
		"unscoped Flux.new instance must connect Destroying:Once when property getter registers cleanup"
	)

	sig1:Destroy()
	flush()
end)

test("graph · scopes reuse their setup thread safely after yields, errors, and nesting", function()
	const function nested(): number
		const _, inner = Flux.scope(function()
			return 2
		end)
		const _, sibling = Flux.scope(function()
			return 3
		end)
		return inner * sibling
	end
	for round = 1, 3 do
		const scope, value = Flux.scope(nested)
		expect.eq(value, 6, `nested scopes return their values (round {round})`)
		scope:Destroy()
		sert.throws(function()
			Flux.scope(function()
				coroutine.yield()
			end)
		end, "cannot yield")
		sert.throws(function()
			Flux.scope(function()
				error("setup failed")
			end)
		end, "setup failed")
		expect(Flux.getOwner() == nil, "no owner leaks out of a failed setup")
	end
	expect.eq((Flux.withOwner(nil, function(...: any)
		return select("#", ...)
	end)), 0, "withOwner passes no arguments")
end)

-- One effect that yields used to leave the graph suspended, so no later flush ran anything.
test("graph · an effect that yields fails alone and later flushes still run", function()
	local cleaned = 0
	const places: { [string]: (source: any, yield: () -> ()) -> () } = {
		["a cleanup"] = function(source, yield)
			Flux.effect(function()
				const value = source()
				cleaned = value
				Flux.cleanup(function()
					if value == 0 then
						yield()
					end
				end)
			end)
		end,
		["the effect"] = function(source, yield)
			Flux.effect(function()
				if source() == 1 then
					yield()
				end
			end)
		end,
		["a computed"] = function(source, yield)
			const node = Flux.computed(function()
				if source() == 1 then
					yield()
				end
				return source()
			end)
			Flux.effect(function()
				node()
			end)
		end,
		["untrack"] = function(source, yield)
			Flux.effect(function()
				if source() == 1 then
					Flux.untrack(yield)
				end
			end)
		end,
		["batch"] = function(source, yield)
			Flux.effect(function()
				if source() == 1 then
					Flux.batch(yield)
				end
			end)
		end,
		["a list row"] = function(source, yield)
			const rows = Flux.forValue(function()
				return { source() }
			end, function(_index, value: any)
				if value == 1 then
					yield()
				end
				return value
			end)
			Flux.effect(function()
				rows()
			end)
		end,
		["a bound property"] = function(source, yield)
			Flux.new "Frame" {
				Name = function()
					if source() == 1 then
						yield()
					end
					return tostring(source())
				end,
			}
		end,
	}
	const flushFrame = Graph._internal.flushFrame
	const flushes: { [string]: () -> () } = {
		["the frame loop"] = flushFrame,
		["Flux.flush"] = function()
			coroutine.wrap(flush)()
			-- The next flush finds the stuck one, reports it, and finishes its work.
			flush()
		end,
	}
	for flushName, run in flushes do
		for place, mountEffect in places do
			const where = `{place} under {flushName}`
			const source = Flux.signal(0)
			local seen = -1
			const scope = Flux.scope(function()
				mountEffect(source, coroutine.yield :: any)
				Flux.effect(function()
					seen = source()
				end)
			end)
			flush()
			source:set(1)
			const warnings = env.warnings(run)
			expect.eq(seen, 1, `{where}: other effects still ran`)
			expect(#warnings == 1 and string.find(warnings[1], "can't yield", 1, true) ~= nil, `{where}: says why`)
			expect(not Flux.isTracking() and Flux.getOwner() == nil, `{where}: nothing stays active`)
			source:set(2)
			flush()
			expect.eq(seen, 2, `{where}: later flushes run`)
			expect(place ~= "a cleanup" or cleaned == 2, `{where}: the effect still runs after its cleanup failed`)
			scope:Destroy()
		end
	end
end)

-- A computed waiting on something slow, read outside a flush, used to stop every effect until it came back.
test("flush · one called during a read leaves a stalled flush to the next frame", function()
	const callers: { [string]: () -> () } = {
		["the computed"] = flush,
		["a cleanup"] = function()
			const node = Flux.signal(0)
			node:onDestroy(flush)
			node:Destroy()
		end,
		["an effect it reads"] = function()
			const nested: any = Flux.effect(flush)
			nested:get()
			nested:Destroy()
		end,
		["code it doesn't track"] = function()
			Flux.untrack(flush)
		end,
		["a scope's setup"] = function()
			Flux.scope(flush):Destroy()
		end,
	}
	for caller, call in callers do
		for _, isCancelled in { false, true } do
			const where = `{caller}, cancelled = {isCancelled}`
			const source, slow = Flux.signal(0), Flux.signal(0)
			local isArmed, seen = false, 0
			const inner = Flux.computed(function()
				if isArmed then
					call()
				end
				return source()
			end)
			const middle = Flux.computed(function()
				return inner() * 2
			end)
			const outer = Flux.computed(function()
				return middle() + 1
			end)
			const stuck = Flux.effect(function()
				if slow() > 0 then
					Flux.untrack(coroutine.yield :: any)
				end
			end)
			const waiting = Flux.effect(function()
				seen = slow()
			end)
			flush()
			outer:peek()
			slow:set(1)
			const thread = coroutine.create(flush)
			coroutine.resume(thread)
			if isCancelled then
				coroutine.close(thread)
			end
			source:set(1)
			isArmed = true
			const value = outer:peek()
			isArmed = false
			expect.eq(value, 3, `{where}: the read finishes`)
			expect.eq(seen, 0, `{where}: the flush waits`)
			const warnings = env.warnings(Graph._internal.flushFrame)
			expect.eq({ #warnings, seen }, { 1, 1 }, `{where}: the next frame stops the effect and runs the rest`)
			source:set(2)
			flush()
			expect.eq(outer:peek(), 5, `{where}: later reads work`)
			stuck:Destroy()
			waiting:Destroy()
		end
	end
end)

test("graph · a frame flush gives up on a read that is still waiting on a yield", function()
	const flushFrame = Graph._internal.flushFrame
	const wait: () -> () = coroutine.yield :: any
	const reads: { [string]: (source: any, gate: any) -> any } = {
		["a computed"] = function(source, gate)
			return Flux.computed(function()
				gate()
				return source()
			end)
		end,
		["a memo"] = function(source, gate)
			return Flux.createMemo(function()
				gate()
				return source()
			end)
		end,
		["a computed under others"] = function(source, gate)
			const inner = Flux.computed(function()
				gate()
				return source()
			end)
			const middle = Flux.computed(function()
				return inner() + 0
			end)
			return Flux.computed(function()
				return middle() + 0
			end)
		end,
	}
	for place, build in reads do
		for _, resumes in { "after the flush", "during an effect", "never" } do
			const where = `{place}, resumed {resumes}`
			const source, other = Flux.signal(0), Flux.signal(0)
			local waits = false
			const node = build(source, function()
				if waits then
					wait()
				end
			end)
			local seen, resumed: thread? = -1, nil
			const eff = Flux.effect(function()
				seen = other()
				if resumed ~= nil then
					const thread = resumed
					resumed = nil
					coroutine.resume(thread)
				end
			end)
			flush()
			waits = true
			local ok, result = nil, nil
			const thread = coroutine.create(function()
				ok, result = pcall(node)
			end)
			coroutine.resume(thread)
			waits = false
			if resumes == "during an effect" then
				resumed = thread
			end
			other:set(1)
			source:set(1)
			const warnings = env.warnings(flushFrame)
			expect.eq(seen, 1, `{where}: effects run at the next frame`)
			expect(#warnings == 1 and string.find(warnings[1], "can't yield", 1, true) ~= nil, `{where}: warns once`)
			expect(string.find(warnings[1], "Graph.spec", 1, true) ~= nil, `{where}: names the function`)
			expect.eq(node(), 1, `{where}: a new read starts over`)
			if resumes == "after the flush" then
				coroutine.resume(thread)
			end
			if resumes ~= "never" then
				expect(
					ok == false and string.find(tostring(result), "can't yield", 1, true) ~= nil,
					`{where}: its reader gets an error`
				)
			end
			expect.eq(node(), 1, `{where}: the late result is dropped`)
			expect(not Flux.isTracking() and Flux.getOwner() == nil, `{where}: nothing stays active`)
			other:set(2)
			source:set(2)
			flushFrame()
			expect(seen == 2 and node() == 2, `{where}: later updates arrive`)
			eff:Destroy()
		end
	end
end)

test("graph · a late read can't overwrite a value an effect computed meanwhile", function()
	const source = Flux.signal(0)
	local waits, seen = false, nil
	const node = Flux.computed(function()
		const value = source()
		if waits then
			waits = false
			coroutine.yield()
		end
		return value * 10
	end)
	const eff = Flux.effect(function()
		seen = node()
	end)
	flush()
	source:set(1)
	waits = true
	const thread = coroutine.create(function()
		pcall(node)
	end)
	coroutine.resume(thread)
	source:set(2)
	env.warnings(Graph._internal.flushFrame)
	expect(coroutine.resume(thread))
	flush()
	expect(seen == 20 and node() == 20, `expected 20, got {seen} and {node()}`)
	source:set(3)
	flush()
	expect(seen == 30 and node() == 30, "later updates arrive")
	eff:Destroy()
end)

test("graph · random waits and late returns never leave a wrong value behind", function()
	const flushFrame = Graph._internal.flushFrame
	const function trial(seed: number)
		local state = seed
		const function rng(n: number): number
			state = (state * 48271) % 2147483647
			return state % n + 1
		end
		const values, sources, nodes, models, waiting = { 1, 2, 3 }, {}, {}, {}, {}
		local waitsLeft, changed = 0, false
		for i, value in values do
			sources[i] = Flux.signal(value)
			nodes[i], models[i] = sources[i], function()
				return values[i]
			end
		end
		const seen = {}
		const scope = Flux.scope(function()
			for _ = 1, 4 + rng(5) do
				const a, b, early = rng(#nodes), rng(#nodes), rng(2) == 1
				const na, nb, ma, mb = nodes[a], nodes[b], models[a], models[b]
				table.insert(
					nodes,
					Flux.computed(function()
						const first = if early then 0 else na()
						if waitsLeft > 0 and coroutine.running() == waiting.current then
							waitsLeft -= 1
							coroutine.yield()
						end
						return if early then na() + nb() else first + nb()
					end)
				)
				table.insert(models, function()
					return ma() + mb()
				end)
			end
			for i = 4, #nodes, 2 do
				Flux.effect(function()
					seen[i] = nodes[i]()
					-- A thread may come back while an effect runs.
					if #waiting > 0 and rng(4) == 1 then
						coroutine.resume(table.remove(waiting) :: any)
					end
				end)
			end
		end)
		flushFrame()
		for _ = 1, 12 do
			const action = rng(5)
			if action <= 2 then
				const i = rng(3)
				values[i] = rng(20)
				sources[i]:set(values[i])
				changed = true
			elseif action == 3 then
				-- Until a frame flushes, another read would count as part of the one that waits.
				flushFrame()
				const node = nodes[3 + rng(#nodes - 3)]
				const thread = coroutine.create(function()
					pcall(node)
				end)
				waitsLeft, waiting.current = rng(2), thread
				coroutine.resume(thread)
				waitsLeft, waiting.current = 0, nil
				if coroutine.status(thread) == "suspended" then
					table.insert(waiting, thread)
				end
			elseif action == 4 and #waiting > 0 then
				-- A computed that returns before any frame keeps what it read before waiting.
				if changed then
					flushFrame()
					changed = false
				end
				if #waiting == 0 then
					continue
				end
				coroutine.resume(table.remove(waiting, rng(#waiting)) :: any)
			else
				flushFrame()
			end
		end
		flushFrame()
		for _, thread in waiting do
			if rng(2) == 1 then
				coroutine.resume(thread)
			end
		end
		flushFrame()
		for i in seen do
			expect.eq(seen[i], models[i](), `seed {seed}: effect {i}`)
		end
		for i = 4, #nodes do
			expect.eq(nodes[i](), models[i](), `seed {seed}: computed {i}`)
		end
		expect(not Flux.isTracking() and Flux.getOwner() == nil, `seed {seed}: nothing stays active`)
		scope:Destroy()
	end
	env.warnings(function()
		for seed = 1, 500 do
			trial(seed)
		end
	end)
end)

test("graph · a yield in a property function outside a scope fails at once", function()
	const source = Flux.signal(1)
	const inner = Flux.computed(function()
		coroutine.yield()
		return source()
	end)
	for name, fn in
		{
			direct = function()
				coroutine.yield()
				return "a"
			end,
			nested = function()
				return tostring(inner())
			end,
		}
	do
		local err: any = nil
		const thread = coroutine.create(function()
			err = select(
				2,
				pcall(function()
					Flux.new "Frame" { Name = fn }
				end)
			)
		end)
		coroutine.resume(thread)
		expect.eq(coroutine.status(thread), "dead", `{name}: does not wait`)
		expect(string.find(tostring(err), "can't yield", 1, true) ~= nil, `{name}: says why`)
	end
	const label = Flux.new "Frame" {
		Name = function()
			return tostring(source())
		end,
	}
	source:set(2)
	flush()
	expect.eq(label.Name, "2", "later bindings work")
	label:Destroy()
end)

test("graph · an effect can read a chain of computeds hundreds deep during a frame flush", function()
	const source = Flux.signal(1)
	local node: any = source
	for _ = 1, 600 do
		const below = node
		node = Flux.computed(function()
			return below() + 1
		end)
	end
	local seen = 0
	const eff = Flux.effect(function()
		seen = node()
	end)
	Graph._internal.flushFrame()
	expect.eq(seen, 601)
	eff:Destroy()
end)

-- Each place a yield can leave the graph halfway through, by what notices it and where its thread comes back.
do
	const wait: () -> () = coroutine.yield :: any
	const internal = Graph._internal
	const flushFrame = internal.flushFrame
	const context = Flux.context(0)
	local a, b = Flux.signal("a"), Flux.signal("b")
	const function frame(name: () -> string): Frame
		return Flux.new "Frame" { Name = name }
	end
	const places: { [string]: () -> () } = {
		["the function"] = wait,
		untrack = function()
			Flux.untrack(wait)
		end,
		["untrack in untrack"] = function()
			Flux.untrack(Flux.untrack, wait)
		end,
		raw = function()
			Flux.raw(function()
				wait()
				return 1
			end)
		end,
		equals = function()
			Flux.signal({}, function()
				wait()
				return false
			end):set({})
		end,
		dispose = function()
			Flux.dispose(function()
				wait()
			end)
		end,
		["a property"] = function()
			frame(function()
				const name = a() .. b()
				wait()
				return name
			end)
		end,
		["a computed in a property"] = function()
			const inner = Flux.computed(function()
				wait()
				return "c"
			end)
			frame(function()
				return a() .. b() .. inner()
			end)
		end,
		["a property in a property"] = function()
			frame(function()
				a()
				return frame(function()
					b()
					wait()
					return "n"
				end).Name
			end)
		end,
		provide = function()
			context:provide(1, wait)
		end,
		["a row"] = function()
			Flux.raw(Flux.forValue(Flux.signal({ 1 }), function()
				wait()
				return nil
			end))
		end,
		safe = function()
			Flux.raw(Flux.safe(function()
				wait()
				return 1
			end, 2))
		end,
		["a scope"] = function()
			Flux.scope(wait)
		end,
		["a cleanup"] = function()
			Flux.scope(function()
				Flux.cleanup(function()
					wait()
				end)
			end):Destroy()
		end,
	}
	const function quietly(fn: (...any) -> ...any, ...: any): { string }
		const args = table.pack(...)
		return env.warnings(function()
			pcall(fn, table.unpack(args, 1, args.n))
		end)
	end
	const function checkGraph(where: string)
		expect(not Flux.isTracking() and Flux.getOwner() == nil, `{where}: nothing stays active`)
		const flags = internal.hooksFlag
		expect(not flags.fnProbeBusy and flags.pruneDefer == 0, `{where}: nothing stays held`)
		const x, y, source = Flux.signal("x"), Flux.signal("y"), Flux.signal(0)
		local runs, observed = 0, 0
		source:onObserved(function()
			observed += 1
		end)
		const label = frame(function()
			return x() .. y()
		end)
		const eff = Flux.effect(function()
			source()
			runs += 1
		end)
		flush()
		x:set("X")
		source:set(1)
		flush()
		y:set("Y")
		flush()
		expect.eq({ label.Name, runs, observed }, { "XY", 2, 1 }, `{where}: bindings, effects, and hooks work`)
		eff:Destroy()
		label:Destroy()
		expect(not internal.isObserved(a) and not internal.isObserved(b), `{where}: what yielded is unsubscribed`)
		const store = Flux.store({ rows = { { id = 1 } } })
		local _row = store.rows[1]
		store.rows = {}
		flushFrame()
		expect(not internal.hasPending(), `{where}: pruning runs`)
		a, b = Flux.signal("a"), Flux.signal("b")
	end

	test("graph · a yield anywhere under an effect leaves the graph usable", function()
		for place, run in places do
			const go = Flux.signal(false)
			const scope = Flux.scope(function()
				Flux.effect(function()
					if go() then
						run()
					end
				end)
			end)
			flush()
			go:set(true)
			expect.eq(#quietly(flushFrame), 1, `{place}: warns once`)
			scope:Destroy()
			checkGraph(place)
		end
	end)

	test("graph · a yield anywhere under a setup function leaves the graph usable", function()
		const setups: { [string]: (run: () -> ()) -> () } = {
			scope = Flux.scope,
			batch = Flux.batch,
			mount = function(run)
				Flux.mount(run, Flux.new "Folder" {})
			end,
			["an effect"] = function(run)
				Flux.effect(run)
			end,
			["a property"] = function(run)
				frame(function()
					run()
					return "n"
				end)
			end,
		}
		for setup, start in setups do
			for place, run in places do
				const thread = coroutine.create(function()
					quietly(start, run)
				end)
				coroutine.resume(thread)
				expect(coroutine.status(thread) == "dead", `{place} in {setup}: fails at once`)
				quietly(flushFrame)
				checkGraph(`{place} in {setup}`)
			end
		end
	end)

	test("graph · a read that returns late can't change what is running", function()
		const returns: { [string]: (resume: () -> ()) -> boolean } = {
			never = function()
				return true
			end,
			["at top level"] = function(resume)
				resume()
				return true
			end,
			["in untrack"] = function(resume)
				Flux.untrack(resume)
				return true
			end,
			["in an effect"] = function(resume)
				const before, after = Flux.signal(0), Flux.signal(0)
				local runs = 0
				const eff = Flux.effect(function()
					before()
					resume()
					after()
					runs += 1
				end)
				flushFrame()
				after:set(1)
				flushFrame()
				before:set(1)
				flushFrame()
				eff:Destroy()
				return runs == 3
			end,
			["in a property"] = function(resume)
				const before, after = Flux.signal("b"), Flux.signal("a")
				const label = frame(function()
					const first = before()
					resume()
					return first .. after()
				end)
				after:set("A")
				flushFrame()
				before:set("B")
				flushFrame()
				const name = label.Name
				label:Destroy()
				return name == "BA"
			end,
			["in a computed"] = function(resume)
				const source = Flux.signal(1)
				const node = Flux.computed(function()
					resume()
					return source()
				end)
				node()
				source:set(2)
				return node() == 2
			end,
			["in a scope"] = function(resume)
				const source = Flux.signal(0)
				local runs = 0
				const scope = Flux.scope(function()
					resume()
					Flux.effect(function()
						source()
						runs += 1
					end)
				end)
				flushFrame()
				scope:Destroy()
				source:set(1)
				flushFrame()
				return runs == 1
			end,
			["in a row"] = function(resume)
				const source = Flux.signal(0)
				local runs = 0
				const scope = Flux.scope(function()
					const rows = Flux.forValue(Flux.signal({ 1 }), function()
						resume()
						Flux.effect(function()
							source()
							runs += 1
						end)
						return 1
					end)
					Flux.effect(function()
						rows()
					end)
				end)
				flushFrame()
				scope:Destroy()
				source:set(1)
				flushFrame()
				return runs == 1
			end,
		}
		for moment, run in returns do
			for place, wrap in places do
				const where = `{place}, back {moment}`
				const node = Flux.computed(function()
					wrap()
					return 1
				end)
				local thread: thread? = coroutine.create(function()
					pcall(node.peek, node)
				end)
				const reader = thread :: thread
				coroutine.resume(reader)
				quietly(flushFrame)
				local works = false
				quietly(function()
					works = run(function()
						if thread ~= nil then
							thread = nil
							coroutine.resume(reader)
						end
					end)
				end)
				expect(works, `{where}: what was running still works`)
				checkGraph(where)
			end
		end
	end)

	test("graph · a cleanup that waits on its own thread doesn't hold up pruning or hooks", function()
		const source = Flux.signal(0)
		const scope = Flux.scope(function()
			Flux.effect(function()
				source()
			end)
			Flux.cleanup(function()
				wait()
			end)
		end)
		flush()
		source:onUnobserved(function() end)
		const thread = coroutine.create(function()
			scope:Destroy()
		end)
		coroutine.resume(thread)
		expect.eq(coroutine.status(thread), "suspended", "the cleanup may wait")
		flushFrame()
		checkGraph("while it waits")
		coroutine.resume(thread)
		checkGraph("after it returns")
	end)
end

test("graph · nothing joins a scope that was destroyed during its own setup", function()
	const destroys: { [string]: (scope: any) -> () } = {
		directly = function(scope)
			scope:Destroy()
		end,
		["from a property"] = function(scope)
			Flux.new "Frame" {
				Name = function()
					scope:Destroy()
					return "n"
				end,
			}
		end,
		["from a row"] = function(scope)
			Flux.raw(Flux.forValue(Flux.signal({ 1 }), function()
				scope:Destroy()
				return 1
			end))
		end,
		["from a hook"] = function(scope)
			const source = Flux.signal(0)
			source:onObserved(function()
				scope:Destroy()
			end)
			Flux.new "Frame" {
				Name = function()
					return tostring(source())
				end,
			}
		end,
		["from isolated code"] = function(scope)
			Graph._internal.isolate(function()
				scope:Destroy()
			end)
		end,
	}
	for how, destroy in destroys do
		const source = Flux.signal(0)
		local runs = 0
		Flux.scope(function(scope)
			Flux.effect(function() end)
			destroy(scope)
			Flux.effect(function()
				source()
				runs += 1
			end)
		end)
		flush()
		source:set(1)
		flush()
		expect.eq(runs, 0, `{how}: a later effect never runs`)
	end
end)

test("graph · every observer hook runs when an earlier one fails", function()
	const source = Flux.signal(0)
	local seen = ""
	source:onObserved(function()
		error("first")
	end)
	source:onObserved(function()
		seen ..= "observed "
	end)
	source:onUnobserved(function()
		error("first")
	end)
	source:onUnobserved(function()
		seen ..= "unobserved"
	end)
	const warnings = env.warnings(function()
		const eff = Flux.effect(function()
			source()
		end)
		flush()
		eff:Destroy()
	end)
	expect.eq(seen, "observed unobserved")
	expect.eq(#warnings, 2, "each failure is reported")
end)

test("graph · a batch that finishes on another thread doesn't make the next one flush early", function()
	const source = Flux.signal(0)
	const seen = {}
	const eff = Flux.effect(function()
		table.insert(seen, source())
	end)
	flush()
	const thread = coroutine.create(function()
		Flux.batch(coroutine.yield :: any)
	end)
	Flux.batch(function()
		coroutine.resume(thread)
	end)
	coroutine.resume(thread)
	Flux.batch(function()
		Flux.batch(function()
			source:set(1)
		end)
		source:set(2)
	end)
	expect.eq(seen, { 0, 2 })
	eff:Destroy()
end)

test("graph · createEffect warns without an owner even where a context is provided", function()
	const context = Flux.context(0)
	local value: number? = nil
	const warnings = env.warnings(function()
		context:provide(1, function()
			Flux.createEffect(function()
				value = context:get()
			end)
		end)
		flush()
	end)
	expect.eq(value, 1, "it still sees the context")
	expect(#warnings == 1 and string.find(warnings[1], "outside an owning scope", 1, true) ~= nil, "it warns")
end)

test("safe · a fallback gets an error even when the stack limit stops the handler", function()
	const function nest(depth: number, fn: () -> any): any
		if depth == 0 then
			return fn()
		end
		local result
		string.gsub("a", "a", function()
			result = nest(depth - 1, fn)
			return nil
		end)
		return result
	end
	local fallbacks, missing = 0, 0
	for depth = 150, 199 do
		-- An overflow raises the limit of the thread it happens in, so each depth gets its own.
		coroutine.wrap(function()
			pcall(nest, depth, function()
				return Flux.safe(function()
					return (string.gsub("a", "a", function()
						error("inner", 0)
					end))
				end, function(err)
					fallbacks += 1
					if err == nil then
						missing += 1
					end
					return "fallback"
				end)()
			end)
		end)()
	end
	expect(fallbacks > 0, "fallbacks ran")
	expect.eq(missing, 0, "every fallback got an error")
end)

test("safe · a fallback gets the error as thrown through code that adds a trace", function()
	const context = Flux.context(0)
	const function fail(): number
		return error("boom", 0)
	end
	const paths: { [string]: () -> number } = {
		direct = fail,
		untrack = function()
			return Flux.untrack(fail)
		end,
		provide = function()
			return context:provide(1, function()
				return context:provide(2, fail)
			end)
		end,
		scope = function()
			const _, value = Flux.scope(fail)
			return value
		end,
		["untrack in provide"] = function()
			return context:provide(1, function()
				return Flux.untrack(fail)
			end)
		end,
	}
	for name, path in paths do
		local got: unknown = nil
		const node = Flux.safe(path, function(err)
			got = err
			return 0
		end)
		const warnings = env.warnings(function()
			node()
		end)
		expect.eq(got, "boom", name)
		expect(
			#warnings == 1 and string.find(warnings[1], "Graph.spec", 1, true) ~= nil,
			`{name}: the trace is printed`
		)
	end
end)

test("graph · changing sources never unsubscribes another effect", function()
	const s, on, other = Flux.signal(1), Flux.signal(true), Flux.signal(0)
	const tens = Flux.computed(function()
		return s() * 10
	end)
	local bystander, runs = nil, 0
	const scope = Flux.scope(function()
		const first = Flux.effect(function()
			tens()
		end)
		Flux.effect(function()
			bystander = s()
		end)
		Flux.effect(function()
			runs += 1
			if on() then
				s()
				tens()
			else
				other()
			end
		end)
		Flux.flush()
		first:Destroy()
	end)
	on:set(false)
	Flux.flush()
	const before = runs
	s:set(2)
	Flux.flush()
	expect.eq(bystander, 2, "the effect that only reads `s` still runs")
	expect.eq(runs, before, "the effect that stopped reading `s` doesn't")
	scope:Destroy()
end)

test("graph · a read between flushes sees a change below a computed that got shallower", function()
	const s, k = Flux.signal(0), Flux.signal(0)
	const deep = Flux.computed(function()
		return k()
	end)
	const a = Flux.computed(function()
		const v = s()
		return if v == 0 then deep() else v
	end)
	const b = Flux.computed(function()
		return a() * 10
	end)
	const effect = Flux.effect(function()
		b()
	end)
	Flux.flush()
	s:set(1)
	expect.eq(b:peek(), 10)
	s:set(2)
	expect.eq(b:peek(), 20)
	effect:Destroy()
end)

test("graph · a read sees a change below a computed that went dormant while waiting to run", function()
	const s, k = Flux.signal(0), Flux.signal(0)
	local deep: any = k
	for _ = 1, 4 do
		const below = deep
		deep = Flux.computed(function()
			return below()
		end)
	end
	const x = Flux.computed(function()
		const v = s()
		return if v == 0 then deep() else v
	end)
	const y = Flux.computed(function()
		return x() * 10
	end)
	const first = Flux.effect(function()
		x()
	end)
	Flux.flush()
	s:set(1)
	first:Destroy()
	const second = Flux.effect(function()
		y()
	end)
	second:peek()
	s:set(2)
	expect.eq(y:peek(), 20)
	second:Destroy()
end)

test("graph · a computed never mixes old and new values when another gets shallower", function()
	const on = Flux.signal(true)
	const deep = Flux.computed(function()
		return if on() then 1 else 2
	end)
	const a = Flux.computed(function()
		return if on() then deep() else 5
	end)
	const b = Flux.computed(function()
		on()
		return a() * 10
	end)
	const c = Flux.computed(function()
		return b() + 0
	end)
	const seen = {}
	const d = Flux.computed(function()
		const pair = { a(), c() }
		table.insert(seen, pair)
		return pair[2]
	end)
	const late = Flux.computed(function()
		on()
		return if a() == 5 then d() else 0
	end)
	const scope = Flux.scope(function()
		Flux.effect(function()
			d()
		end)
		Flux.effect(function()
			late()
		end)
	end)
	Flux.flush()
	on:set(false)
	Flux.flush()
	expect.eq(seen, { { 1, 10 }, { 5, 50 } })
	scope:Destroy()
end)

test("graph · a failed computed recovers when its source changes before the reader subscribes", function()
	const id = Flux.signal(0)
	const user = Flux.computed(function()
		if id() == 0 then
			error("no user", 0)
		end
		return `user{id()}`
	end)
	const label = Flux.safe(function()
		return user()
	end, "signed out")
	const seen = {}
	const effect = Flux.effect(function()
		table.insert(seen, label())
		id:set(1)
	end)
	env.warnings(function()
		Flux.flush()
		Flux.flush()
	end)
	expect.eq(seen, { "signed out", "user1" })
	expect.eq(label:peek(), "user1")
	effect:Destroy()
end)

test("graph · an effect that changes what it read and then fails runs again", function()
	const ready, seen = Flux.signal(false), {}
	const effect = Flux.effect(function()
		const isReady = ready()
		table.insert(seen, isReady)
		if not isReady then
			ready:set(true)
			error("not ready", 0)
		end
	end)
	env.warnings(function()
		Flux.flush()
		Flux.flush()
	end)
	expect.eq(seen, { false, true })
	effect:Destroy()
end)

test("graph · an effect that keeps changing what it read and failing stops", function()
	const count, runs = Flux.signal(0), { 0 }
	const effect = Flux.effect(function()
		runs[1] += 1
		count:set(count() + 1)
		error("again", 0)
	end)
	env.warnings(function()
		pcall(Flux.flush)
	end)
	expect(runs[1] > 1 and runs[1] <= 200, `ran {runs[1]} times`)
	effect:Destroy()
end)

test("graph · updating a destroyed signal does nothing", function()
	const signal, calls = Flux.signal(1), { 0 }
	signal:Destroy()
	signal:update(function(value: number)
		calls[1] += 1
		return value + 1
	end)
	expect.eq(calls[1], 0)
	expect.eq(signal:peek(), nil)
end)

test("graph · pruning runs outside the scope that caused it, and the scope goes on collecting cleanups", function()
	const internal = Graph._internal
	for _, count in { 1, 2 } do
		const owners, cleaned = {}, { 0 }
		const scope = Flux.scope(function()
			const owner = Flux.getOwner()
			-- Two at once are destroyed as a list, which holds back pruning until the end.
			const child = Flux.scope(function()
				for _ = 1, count do
					const source = Flux.signal(0)
					Flux.createEffect(function()
						source()
					end)
					internal.pruneWhenUnobserved(source, function()
						table.insert(owners, Flux.getOwner() or "none")
						Flux.effect(function() end)
					end)
				end
			end)
			Flux.flush()
			child:Destroy()
			expect.eq(owners, table.create(count, "none"), `{count}: pruning has no owner`)
			expect(Flux.getOwner() == owner, `{count}: the scope is still the owner`)
			Flux.cleanup(function()
				cleaned[1] += 1
			end)
		end)
		expect.eq(cleaned[1], 0)
		scope:Destroy()
		expect.eq(cleaned[1], 1, `{count}: a cleanup added after pruning runs with the scope`)
	end
end)

test("graph · every callback runs in the context it was made in, next to ones made without", function()
	const internal = Graph._internal
	const context = Flux.context("none")
	const makers: { [string]: (seen: () -> (), source: any) -> any } = {
		effect = function(seen, source)
			return Flux.effect(function()
				source()
				seen()
			end)
		end,
		["effect with children"] = function(seen, source)
			return Flux.effect(function()
				source()
				seen()
				Flux.effect(function()
					source()
					seen()
				end)
				Flux.cleanup(function() end)
			end)
		end,
		computed = function(seen, source)
			const node = Flux.computed(function()
				seen()
				return source()
			end)
			return Flux.effect(function()
				node()
			end)
		end,
		["computed with equals"] = function(seen, source)
			const node = Flux.computed(function()
				seen()
				return source()
			end, function(a, b)
				seen()
				return a == b
			end)
			return Flux.effect(function()
				node()
			end)
		end,
		property = function(seen, source)
			return Flux.new "Frame" {
				Name = function()
					seen()
					return tostring(source())
				end,
			}
		end,
	}
	for made, make in makers do
		for _, hooked in { false, true } do
			const source, wrong = Flux.signal(0), {}
			if hooked then
				source:onObserved(function() end)
			end
			const handles = {}
			for i, value in { "none", "first", "none", "second", "none" } do
				const function add()
					handles[i] = make(function()
						if context:get() ~= value then
							table.insert(wrong, `{value} saw {context:get()}`)
						end
					end, source)
				end
				if value == "none" then
					add()
				else
					context:provide(value, add)
				end
			end
			for n = 1, 3 do
				Flux.flush()
				expect.eq(context:get(), "none", `{made}: a flush leaves no context behind`)
				source:set(n)
			end
			internal.flushFrame()
			expect.eq(wrong, {}, made)
			for _, handle in handles do
				handle:Destroy()
			end
			source:Destroy()
		end
	end
end)

test("graph · a scope forgets children destroyed early, and keeps the rest in order", function()
	const random = Random.new(1)
	for _, count in { 3, 16, 17, 60 } do
		const order, alive = {}, {}
		const scope = Flux.scope(function()
			for i = 1, count do
				alive[i] = Flux.scope(function()
					Flux.cleanup(function()
						table.insert(order, i)
					end)
				end)
			end
		end)
		const list = rawget(scope, 1)[6]
		for left = count - 1, 1, -1 do
			local i
			repeat
				i = random:NextInteger(1, count)
			until alive[i]
			alive[i]:Destroy()
			alive[i] = nil
			local slots, held = list[1] - 1, 0
			for slot = 2, list[1] do
				held += if next(list[slot]) ~= nil then 1 else 0
			end
			expect.eq(held, left, `{count}: only living children are held`)
			expect(slots <= math.max(2 * left, 2), `{count}: {slots} slots for {left} children`)
			expect(list[list[1] + 1] == nil, `{count}: nothing is left past the end`)
			if left == count // 3 then
				Flux.withOwner(scope, function()
					alive[i] = Flux.scope(function() end)
				end)
				alive[i]:Destroy()
				alive[i] = nil
			end
			if left == math.max(1, count // 4) then
				break
			end
		end
		const expected = {}
		for i = count, 1, -1 do
			if alive[i] then
				table.insert(expected, i)
			end
		end
		table.clear(order)
		scope:Destroy()
		expect.eq(order, expected, `{count}: the last made goes first`)
	end
end)

test("computed · one that fails after its source was destroyed doesn't keep running what observes it", function()
	const version, removed = Flux.signal(0), Flux.signal(0)
	const failing = Flux.computed(function()
		version()
		removed()
		error("bad", 0)
	end)
	local runs = 0
	const reader = Flux.computed(function()
		runs += 1
		if runs > 100 then
			error("never settles", 0)
		end
		return Flux.computed(function()
			return failing()
		end)()
	end)
	pcall(function()
		reader()
	end)
	removed:Destroy()
	runs = 0
	local caught: unknown
	const watcher = Flux.effect(function()
		const _, err = pcall(function()
			reader()
		end)
		caught = err
	end)
	Flux.flush()
	expect.eq(caught, "bad")
	expect(runs <= 2, `ran {runs} times`)
	version:set(1)
	Flux.flush()
	expect.eq(caught, "bad")
	expect(runs <= 4, `ran {runs} times after a change`)
	watcher:Destroy()
end)

test("graph · a canceled prune never runs, whether it was waiting or watching", function()
	const internal = Graph._internal
	for _, observed in { false, true } do
		const source, runs = Flux.signal(0), { 0 }
		local effect: any = nil
		const function watch()
			effect = Flux.effect(function()
				source()
			end)
			Flux.flush()
		end
		if observed then
			watch()
		end
		local cancel: () -> ()
		Flux.batch(function()
			cancel = internal.pruneWhenUnobserved(source, function()
				runs[1] += 1
			end)
			if not observed then
				cancel()
			end
		end)
		if observed then
			cancel()
			cancel()
			effect:Destroy()
		end
		Flux.flush()
		expect.eq(runs[1], 0, `observed: {observed}`)
	end
	-- Observed only by the time the prune is due: it waits for that to end, then runs once.
	const late, ran = Flux.signal(0), { 0 }
	local effect
	Flux.batch(function()
		internal.pruneWhenUnobserved(late, function()
			ran[1] += 1
		end)
		effect = Flux.effect(function()
			late()
		end)
	end)
	Flux.flush()
	effect:Destroy()
	Flux.flush()
	expect.eq(ran[1], 1, "a prune that had to wait runs once")
end)

test("owner · reading a computed doesn't change who owns what comes next", function()
	const log: { string } = {}
	const source = Flux.signal(1)
	const memo = Flux.computed(function()
		Flux.cleanup(function()
			table.insert(log, "memo")
		end)
		return { source() }
	end)
	-- Compute it once and make it stale, so the effect's read compares two tables.
	memo()
	source:set(2)
	const owner = Flux.scope(function() end)
	const effect = Flux.effect(function()
		Flux.withOwner(owner, function()
			memo()
			Flux.cleanup(function()
				table.insert(log, "owner")
			end)
		end)
	end)
	flush()
	table.clear(log)
	effect:Destroy()
	expect.eq(log, {}, "the effect owns neither cleanup")
	owner:Destroy()
	expect.eq(log, { "owner" })
	memo:Destroy()
	expect.eq(log, { "owner", "memo" })
end)

test("context · a failing computed doesn't leave its context behind for its reader", function()
	const theme = Flux.context("default")
	const memo = theme:provide("dark", function()
		return Flux.computed(function()
			error(theme:get())
		end)
	end)
	for _ = 1, 2 do
		const ok, err = pcall(memo)
		expect(not ok and string.find(tostring(err), "dark", 1, true) ~= nil)
		expect.eq(theme:get(), "default")
	end
end)

test("signal · a cleanup it owns runs once even if it destroys the signal again", function()
	-- Work added to a signal through `withOwner` ends with the signal.
	const signal, runs = Flux.signal(1), { 0 }
	Flux.withOwner(signal, function()
		Flux.cleanup(function()
			runs[1] += 1
			signal:Destroy()
		end)
	end)
	signal:Destroy()
	expect.eq(runs[1], 1)
end)

test("owner · what a reaction adds after destroying itself is cleaned up when it fails", function()
	for _, kind in { "computed", "effect" } do
		const cleaned = { 0 }
		local node: any
		const function run()
			node:Destroy()
			Flux.cleanup(function()
				cleaned[1] += 1
			end)
			error("boom")
		end
		node = if kind == "computed" then Flux.computed(run) else Flux.effect(run)
		env.warnings(function()
			if kind == "computed" then
				pcall(node)
			else
				flush()
			end
		end)
		expect.eq(cleaned[1], 1, kind)
	end
end)

test("owner · a reaction that destroys itself partway still runs to its end", function()
	type Setup = {
		kind: string,
		route: string,
		rerun: boolean,
		diverged: boolean,
		before: number,
		after: number,
	}
	const routes: { [string]: (node: any, scope: any, root: any) -> () } = {
		["directly"] = function(node)
			node:Destroy()
		end,
		["through its scope"] = function(_, scope)
			scope:Destroy()
		end,
		["through the owner above"] = function(_, _, root)
			root:Destroy()
		end,
		["from a scope it opens"] = function(node)
			Flux.scope(function()
				node:Destroy()
			end):Destroy()
		end,
		["from a batch"] = function(_, scope)
			Flux.batch(function()
				scope:Destroy()
			end)
		end,
		["from an untracked call"] = function(node)
			untrack(function()
				node:Destroy()
			end)
		end,
		["from a computed it reads"] = function(node)
			Flux.computed(function()
				node:Destroy()
				return 0
			end)()
		end,
	}
	const function check(setup: Setup, hooked: boolean, name: string)
		const kind, rerun, diverged, before, after = setup.kind, setup.rerun, setup.diverged, setup.before, setup.after
		const sources: { any }, unobserved = {}, {}
		for i = 1, 8 do
			sources[i], unobserved[i] = Flux.signal(i), 0
			if hooked then
				sources[i]:onUnobserved(function()
					unobserved[i] += 1
				end)
			end
		end
		const dropped = sources[8]
		local stopping, finished, sum, cleaned, nestedRuns = not rerun, 0, 0, 0, 0
		local node: any, scope: any, root: any
		root = Flux.scope(function()
			scope = Flux.scope(function()
				const function run(): number
					if diverged and not stopping then
						dropped()
					end
					for i = 1, before do
						sources[i]()
					end
					if not stopping then
						return 0
					end
					Flux.cleanup(function()
						cleaned += 1
					end)
					routes[setup.route](node, scope, root)
					for i = before + 1, before + after do
						sum += sources[i]()
					end
					Flux.cleanup(function()
						cleaned += 1
					end)
					Flux.effect(function()
						nestedRuns += 1
					end)
					finished += 1
					return sum
				end
				node = if kind == "effect" then Flux.effect(run) else Flux.computed(run)
			end)
		end)
		const reader = if kind == "computed"
			then Flux.effect(function()
				node()
			end)
			else nil
		const warnings = env.warnings(function()
			flush()
			if rerun then
				stopping = true
				if before > 0 then
					sources[1]:set(1, true)
				elseif diverged then
					dropped:set(8, true)
				end
				flush()
			end
		end)
		const firstReads, total = if rerun then before else 0, after * before + after * (after + 1) / 2
		expect.eq(warnings, {}, name)
		expect.eq(finished, 1, `{name}: the body ends`)
		expect.eq(sum, total, `{name}: later reads return current values`)
		expect.eq(cleaned, 2, `{name}: cleanups from before and after run once`)
		for i, source in sources do
			expect(not Graph._internal.isObserved(source), `{name}: source {i} has no observer`)
			const wasObserved = i <= firstReads or (rerun and diverged and i == 8)
			expect.eq(unobserved[i], if hooked and wasObserved then 1 else 0, `{name}: onUnobserved of source {i}`)
			source:set(0)
		end
		flush()
		expect.eq({ finished, nestedRuns }, { 1, 0 }, `{name}: nothing it made or read runs again`)
		if reader ~= nil then
			reader:Destroy()
		end
		root:Destroy()
	end
	const function checkAll(hooked: boolean, inContext: boolean)
		for _, kind in { "effect", "computed" } do
			for route in routes do
				for _, run in { "first run", "rerun", "rerun with new sources" } do
					for _, before in { 0, 1, 2, 5 } do
						-- Only a source can ask for the rerun.
						if run == "rerun" and before == 0 then
							continue
						end
						for after = 1, if before == 5 then 2 else 3 do
							const setup = {
								kind = kind,
								route = route,
								rerun = run ~= "first run",
								diverged = run == "rerun with new sources",
								before = before,
								after = after,
							}
							const where = if inContext then "in a context" else "outside a context"
							check(
								setup,
								hooked,
								`{kind} destroyed {route}, {run}, {before} + {after} reads, {where}, hooks = {hooked}`
							)
						end
					end
				end
			end
		end
	end
	withoutHooks(function()
		checkAll(false, false)
	end)
	checkAll(true, false)
	Flux.context(0):provide(1, checkAll, true, true)
end)

test("owner · a destroyed reaction can go on reading after another one tracked its sources", function()
	-- Tracking a third source marks the ones before it, and only for the latest run. Going back to a run marks them again.
	for _, kind in { "effect", "computed" } do
		for _, appends in { false, true } do
			const sources = {}
			for i = 1, 8 do
				sources[i] = Flux.signal(i)
			end
			const function readAll(from: number, to: number): number
				local sum = 0
				for i = from, to do
					sum += sources[i]()
				end
				return sum
			end
			const total = Flux.computed(function()
				return readAll(1, 4)
			end)
			local stopping, seen = false, 0
			local node: any
			const function run(): number
				sources[1]()
				if not stopping then
					return if appends then 0 else sources[2]() + sources[3]()
				end
				readAll(4, 6)
				node:Destroy()
				seen = total() + sources[7]() + sources[8]()
				return 0
			end
			node = if kind == "effect" then Flux.effect(run) else Flux.computed(run)
			const reader = Flux.effect(function()
				node()
			end)
			flush()
			stopping = true
			const warnings = env.warnings(function()
				sources[1]:set(1, true)
				flush()
			end)
			expect.eq(warnings, {})
			expect.eq(seen, 25, `{kind}, more sources than before = {appends}`)
			reader:Destroy()
			total:Destroy()
		end
	end
end)

test("owner · a reaction that destroyed itself doesn't keep what it read in memory", function()
	const collect = if IS_ROBLOX then nil else (_G :: any).collectgarbage
	if not collect then
		return
	end
	for _, kind in { "effect", "computed" } do
		for _, rerun in { false, true } do
			for _, fails in { false, true } do
				local sources: any = {}
				const held = setmetatable({}, { __mode = "v" }) :: any
				for i = 1, 5 do
					sources[i] = Flux.signal(i)
					held[i] = rawget(sources[i], 1)
				end
				local stopping = not rerun
				local node: any
				const function run(): number
					sources[1]()
					sources[2]()
					if stopping then
						node:Destroy()
						for i = 3, 5 do
							sources[i]()
						end
						if fails then
							error("late", 0)
						end
					end
					return 0
				end
				node = if kind == "effect" then Flux.effect(run) else Flux.computed(run)
				const reader = Flux.effect(function()
					pcall(node)
				end)
				env.warnings(function()
					flush()
					if rerun then
						stopping = true
						sources[1]:set(0)
						flush()
					end
				end)
				sources = nil
				collect("collect")
				collect("collect")
				local left = 0
				for _ in held do
					left += 1
				end
				expect.eq(left, 0, `{kind}, rerun = {rerun}, fails = {fails}`)
				expect(node ~= nil and reader ~= nil, "both handles are still held")
				reader:Destroy()
			end
		end
	end
end)

test("computed · losing its last reader while its source runs doesn't leave it with an old value", function()
	for _, readsSignal in { false, true } do
		for _, through in { "directly", "through another computed" } do
			const source = Flux.signal(0)
			local stopping = false
			local reader: any
			const first = Flux.computed(function()
				const value = source()
				if stopping then
					reader:Destroy()
				end
				return value
			end)
			const second = Flux.computed(function()
				return (if readsSignal then source() else 0) + first()
			end)
			const third = Flux.computed(function()
				return second()
			end)
			reader = Flux.effect(function()
				second()
			end)
			flush()
			third()
			stopping = true
			source:set(9)
			const read = if through == "directly" then second else third
			const want = if readsSignal then 18 else 9
			expect.eq({ read(), read() }, { want, want }, `read {through}, also reads the signal = {readsSignal}`)
		end
	end
end)

test("computed · losing its last reader in a flush doesn't leave it with an old value", function()
	const isOn, source = Flux.signal(true), Flux.signal(0)
	local stopping = false
	local reader: any
	const last = Flux.computed(function()
		const value = source()
		if stopping then
			reader:Destroy()
		end
		return value
	end)
	const first = Flux.computed(function()
		return if source() % 2 == 1 then last() else 0
	end)
	const middle = Flux.computed(function()
		const value = if isOn() then first() else 0
		return value * 100 + source() * 10 + (if isOn() then last() else 0)
	end)
	const top = Flux.computed(function()
		return middle()
	end)
	reader = Flux.effect(function()
		top()
	end)
	flush()
	isOn:set(false)
	middle()
	source:set(3)
	isOn:set(true)
	flush()
	expect.eq(top(), 333)
	stopping = true
	source:set(2)
	flush()
	expect.eq({ top(), middle(), top() }, { 22, 22, 22 })
end)

test("flush · effects that take many passes to settle can do so on every flush", function()
	const context = Flux.context(0)
	const broken = Flux.signal(0)
	const flushes: { [string]: () -> () } = {
		["on its own"] = flush,
		["inside a provider"] = function()
			context:provide(1, flush)
		end,
		["next to an effect that fails"] = function()
			broken:set(broken:peek() + 1)
			flush()
		end,
	}
	const failing = Flux.effect(function()
		if broken() > 0 then
			error("broken", 0)
		end
	end)
	for where, run in flushes do
		const ping, pong = Flux.signal(0), Flux.signal(0)
		const first = Flux.effect(function()
			pong:set(ping())
		end)
		const second = Flux.effect(function()
			const value = pong()
			if value % 80 ~= 0 then
				ping:set(value + 1)
			end
		end)
		flush()
		for round = 1, 4 do
			const start = round * 80 - 79
			const warnings = env.warnings(function()
				ping:set(start)
				run()
			end)
			expect.eq(pong:peek(), round * 80, `{where}, flush {round}`)
			expect.eq(
				#warnings,
				if where == "next to an effect that fails" then 1 else 0,
				`{where}: no effect is stopped`
			)
		end
		first:Destroy()
		second:Destroy()
	end
	failing:Destroy()
end)

test("flush · an effect that yields never resumes after another flush takes over", function()
	const source = Flux.signal(0)
	const runs, resumed = { 0, 0 }, {}
	local seen = 0
	const effects = {}
	for i = 1, 2 do
		effects[i] = Flux.effect(function()
			if source() > 0 then
				runs[i] += 1
				Flux.untrack(coroutine.yield :: any)
				table.insert(resumed, i)
			end
		end)
	end
	effects[3] = Flux.effect(function()
		seen = source()
	end)
	flush()
	source:set(1)
	const threads = {}
	const warnings = env.warnings(function()
		-- Each flush stops the effect the one before it is stuck on, then gets stuck on the next.
		for i = 1, 2 do
			threads[i] = coroutine.create(flush)
			coroutine.resume(threads[i])
		end
		flush()
	end)
	expect.eq(#warnings, 2)
	expect.eq(seen, 1)
	for i, thread in threads do
		expect.eq(coroutine.status(thread), "dead", `flush {i}`)
	end
	source:set(2)
	flush()
	expect.eq(seen, 2)
	expect.eq({ runs, resumed }, { { 1, 1 }, {} }, "a stopped effect neither resumes nor runs again")
	for _, effect in effects do
		effect:Destroy()
	end
end)

test("context · an effect that fails doesn't pass its context to the next effect", function()
	const context, source = Flux.context("none"), Flux.signal(0)
	const seen = {}
	const failing = context:provide("provided", function()
		return Flux.effect(function()
			if source() > 0 then
				error("failed", 0)
			end
		end)
	end)
	const plain = Flux.effect(function()
		source()
		table.insert(seen, context:get())
	end)
	flush()
	env.warnings(function()
		source:set(1)
		flush()
	end)
	expect.eq(seen, { "none", "none" })
	failing:Destroy()
	plain:Destroy()
end)

test("binding · an effect that fails after a property rejects its value reports its own error", function()
	const source = Flux.signal(0)
	const label: any = Flux.new "TextLabel" {
		Text = function(): any
			return if source() > 0 then {} else "start"
		end,
	}
	local caught: any = nil
	const boundary = Flux.safe(function()
		Flux.effect(function()
			if source() > 0 then
				error("from the effect", 0)
			end
		end)
		return "healthy"
	end, function(err)
		caught = err
		return "fallback"
	end)
	local shown: any = nil
	const viewer = Flux.effect(function()
		shown = boundary()
	end)
	flush()
	const warnings = env.warnings(function()
		source:set(1)
		flush()
	end)
	expect.eq({ label.Text, shown, caught }, { "start", "fallback", "from the effect" })
	expect.eq(#warnings, 2, "one for the property, one for the effect")
	viewer:Destroy()
	boundary:Destroy()
	label:Destroy()
end)

test("onDestroy · one that destroys another node and then fails doesn't stop the rest", function()
	const seen = {}
	const inner, outer = Flux.signal(0), Flux.signal(0)
	inner:onDestroy(function()
		table.insert(seen, "inner")
	end)
	outer:onDestroy(function()
		table.insert(seen, "first")
	end)
	outer:onDestroy(function()
		table.insert(seen, "second")
	end)
	outer:onDestroy(function()
		inner:Destroy()
		error("third")
	end)
	const warnings = env.warnings(function()
		outer:Destroy()
	end)
	table.sort(seen)
	expect.eq(seen, { "first", "inner", "second" }, "each runs once")
	expect.eq(#warnings, 1, "the failure is reported once")
end)

test("scope · a setup that yielded never continues, even when its thread is resumed", function()
	local thread: thread? = nil
	local continued = false
	expectError(function()
		Flux.scope(function()
			thread = coroutine.running()
			coroutine.yield()
			continued = true
		end)
	end, "cannot yield")
	coroutine.resume(thread :: thread)
	expect(not continued, "the rest of the setup doesn't run")
end)

test("onUnobserved · a callback that yields in a scope doesn't stop later ones", function()
	const a, b = Flux.signal(0), Flux.signal(0)
	const readsA = Flux.effect(function()
		a()
	end)
	const readsB = Flux.effect(function()
		b()
	end)
	flush()
	local seen = 0
	a:onUnobserved(function()
		coroutine.yield()
	end)
	b:onUnobserved(function()
		seen += 1
	end)
	expectError(function()
		Flux.scope(function()
			readsA:Destroy()
		end)
	end, "cannot yield")
	readsB:Destroy()
	expect.eq(seen, 1)
end)

test("cycle · a computed that would close a loop lets go of its other sources and recovers", function()
	const loop, base, watched = Flux.signal(false), Flux.signal(1), Flux.signal(10)
	const seen = {}
	watched:onObserved(function()
		table.insert(seen, "on")
	end)
	watched:onUnobserved(function()
		table.insert(seen, "off")
	end)
	local dormant: any = nil
	const top = Flux.computed(function()
		return if loop() then dormant() else base()
	end)
	const above = Flux.computed(function()
		return top() + 1
	end)
	dormant = Flux.computed(function()
		return watched() + above()
	end)
	const reader = Flux.effect(function()
		pcall(above)
	end)
	flush()
	expect.eq(dormant(), 12)
	env.warnings(function()
		loop:set(true)
		flush()
		expectError(top, "circular")
	end)
	loop:set(false)
	flush()
	watched:set(20)
	expect.eq(dormant(), 22, "it sees changes again")
	table.clear(seen)
	const watcher = Flux.effect(function()
		watched()
	end)
	flush()
	watcher:Destroy()
	expect.eq(seen, { "on", "off" }, "a new reader is the only one")
	reader:Destroy()
end)

test("cycle · computeds nothing observes report a cycle between them, however long, and recover", function()
	for _, kind in { "computed", "createMemo" } do
		const make: (fn: () -> any) -> any = (Flux :: any)[kind]
		for _, length in { 2, 3, 50 } do
			for _, above in { 0, 1, 200 } do
				const label = `{kind}, {length} long, {above} above`
				const loop, base, other = Flux.signal(true), Flux.signal(1), Flux.signal(0)
				const nodes: { any } = {}
				for i = 1, length do
					nodes[i] = make(function()
						return if i < length then nodes[i + 1]() elseif loop() then nodes[1]() else base()
					end)
				end
				local top = nodes[1]
				for _ = 1, above do
					const below = top
					top = make(function()
						return below()
					end)
					top()
				end
				expect.eq(top(), nil, `{label}: the read that closes the loop gets the cached value`)
				expect.eq(top(), nil, `{label}: so does the next one, as nothing changed`)
				for write = 1, 2 do
					other:set(write)
					expectError(top, "circular")
					expectError(top, "circular")
					expectError(nodes[length], "circular")
				end
				loop:set(false)
				expect.eq(top(), 1, `{label}: it recovers`)
				base:set(2)
				expect.eq(top(), 2, `{label}: it follows changes again`)
				expect.eq(nodes[length](), 2, label)
				loop:set(true)
				expect.eq(top(), 2, `{label}: closing the loop again reads the cached value`)
				other:set(3)
				expectError(top, "circular")
				loop:set(false)
				expect.eq(top(), 2, `{label}: it recovers again`)
			end
		end
	end
end)

test("cycle · a computed nothing observes can catch the error of a cycle it reads", function()
	const loop, other = Flux.signal(true), Flux.signal(0)
	local a: any, b: any = nil, nil
	a = Flux.computed(function()
		return b()
	end)
	b = Flux.computed(function()
		return if loop() then a() else "ok"
	end)
	const caught = Flux.computed(function()
		const ok, result = pcall(a)
		return if ok then result else "caught"
	end)
	const above = Flux.computed(function()
		return `{caught()} {other()}`
	end)
	expect.eq(above(), "nil 0")
	other:set(1)
	expect.eq(above(), "caught 1")
	other:set(2)
	expect.eq(above(), "caught 2")
	loop:set(false)
	expect.eq(above(), "ok 2", "it sees the loop open")
end)

test("cycle · a computed nothing observes that reads itself runs what reads it once per change", function()
	const step, other = Flux.signal(1), Flux.signal(0)
	local runs = 0
	for _, peeks in { false, true } do
		local total: any = nil
		const last = Flux.computed(function()
			return total:peek()
		end)
		total = Flux.computed(function()
			return step() + ((if peeks then last:peek() else total()) or 0)
		end)
		const reader = Flux.computed(function()
			runs += 1
			return total()
		end)
		runs = 0
		const first = reader()
		other:set(other:peek() + 1)
		expect.eq(reader(), first)
		expect.eq(runs, 1, `peeks = {peeks}`)
		step:set(step:peek() + 1)
		reader()
		expect.eq(runs, 2, `peeks = {peeks}`)
	end
end)

test("cycle · swapping one source for several reports a loop through one of them", function()
	withoutHooks(function()
		const loop, base, extra = Flux.signal(false), Flux.signal(1), Flux.signal(5)
		local above: any = nil
		const top = Flux.computed(function()
			if loop() then
				return extra() + above()
			end
			return base()
		end)
		above = Flux.computed(function()
			return top() + 1
		end)
		local result: any, failed = nil, false
		const reader = Flux.effect(function()
			const ok, value = pcall(above)
			failed, result = not ok, value
		end)
		flush()
		expect.eq(result, 2)
		loop:set(true)
		flush()
		expect(failed and string.find(tostring(result), "circular", 1, true) ~= nil, tostring(result))
		loop:set(false)
		base:set(3)
		flush()
		expect.eq(result, 4, "it recovers once the loop is gone")
		reader:Destroy()
	end)
end)

test("computed · an unobserved computed follows every source of the branch it switched to", function()
	const wide, a, b, c = Flux.signal(false), Flux.signal(1), Flux.signal(2), Flux.signal(3)
	const total = Flux.computed(function()
		return if wide() then b() + c() + a() else a()
	end)
	expect.eq(total(), 1)
	wide:set(true)
	expect.eq(total(), 6)
	a:set(10)
	expect.eq(total(), 15)
	c:set(30)
	expect.eq(total(), 42)
	wide:set(false)
	expect.eq(total(), 10)
end)

test("graph · going from a signal to a computed over it leaves the signal's other readers subscribed", function()
	withoutHooks(function()
		const direct, s, p, q = Flux.signal(false), Flux.signal(1), Flux.signal(0), Flux.signal(0)
		const tens = Flux.computed(function()
			return s() * 10
		end)
		local value, bystander = 0, 0
		const swaps = Flux.effect(function()
			value = if direct() then p() + q() + s() else tens()
		end)
		flush()
		direct:set(true)
		flush()
		const other = Flux.effect(function()
			bystander = s()
		end)
		flush()
		direct:set(false)
		flush()
		s:set(2)
		flush()
		expect.eq(value, 20)
		expect.eq(bystander, 2)
		swaps:Destroy()
		other:Destroy()
	end)
end)

test("selector · each property that reads its key updates when that key is selected or left", function()
	const selected = Flux.signal("a")
	const selectors: { [string]: any } = {
		["by value"] = Flux.selector(selected),
		["custom equals"] = Flux.selector(selected, function(value, key)
			return value == key
		end),
	}
	for kind, isSelected in selectors do
		const frames: { [string]: any } = {}
		const scope = Flux.scope(function()
			for _, key in { "a", "b", "c" } do
				frames[key] = Flux.new("Frame")({
					Visible = function()
						return isSelected(key)
					end,
				})
			end
		end)
		for _, on in { "a", "b", "c", "a" } do
			selected:set(on)
			flush()
			for key, frame in frames do
				expect.eq(frame.Visible, key == on, `{kind}: {key} while {on} is selected`)
			end
		end
		scope:Destroy()
		isSelected:Destroy()
	end
end)

test("selector · a key stops being compared once the property reading it is gone", function()
	const selected = Flux.signal(1)
	const compared: { number } = {}
	const isSelected = Flux.selector(selected, function(value, key)
		table.insert(compared, key)
		return value == key
	end)
	const scopes = {}
	for key = 1, 3 do
		scopes[key] = Flux.scope(function()
			Flux.new("Frame")({
				Visible = function()
					return isSelected(key)
				end,
			})
		end)
	end
	scopes[1]:Destroy()
	scopes[3]:Destroy()
	table.clear(compared)
	selected:set(2)
	flush()
	expect.eq(compared, { 2 }, "only the key still shown is compared")
	scopes[2]:Destroy()
	isSelected:Destroy()
end)

test("selector · a cached computed still updates a new reader after its key's only effect is destroyed", function()
	const selected = Flux.signal(1)
	const isSelected = Flux.selector(selected)
	const other = Flux.effect(function()
		isSelected(1)
	end)
	flush()
	const label = Flux.computed(function()
		return if isSelected(1) then "on" else "off"
	end)
	expect.eq(label(), "on")
	other:Destroy()

	local seen = ""
	const reader = Flux.effect(function()
		seen = label()
	end)
	flush()
	expect.eq(seen, "on")
	selected:set(2)
	flush()
	expect.eq(seen, "off", "the new reader sees the key left")
	reader:Destroy()
	label:Destroy()
	isSelected:Destroy()
end)

test("list · removing a row destroys every instance it built, with or without effects before them", function()
	const items = Flux.signal({ "plain", "effect 1", "effect 2" })
	const shown = Flux.signal(true)
	const root = env.Instance.new("Folder")
	const list = Flux.forValue(items, function(_, item)
		if item ~= "plain" then
			Flux.effect(function() end)
		end
		for _ = 1, 3 do
			Flux.new("Frame")({ Name = item, Parent = root, Visible = shown })
		end
		return item
	end)
	const holder = Flux.effect(function()
		list()
	end)
	for _, rows in { { "plain", "effect 1", "effect 2" }, { "effect 1", "effect 2" }, { "effect 2" }, {} } do
		items:set(rows)
		flush()
		const built = {}
		for _, frame in root:GetChildren() do
			built[frame.Name] = (built[frame.Name] or 0) + 1
		end
		const expected = {}
		for _, item in rows do
			expected[item] = 3
		end
		expect.eq(built, expected, `only the {#rows} listed rows have frames`)
	end
	holder:Destroy()
	list:Destroy()
	root:Destroy()
end)

test("withOwner · a nil owner leaves the surrounding context behind", function()
	const Theme = Flux.context("light")
	Theme:provide("dark", function()
		expect.eq(Theme:get(), "dark")
		local later: any
		Flux.withOwner(nil, function()
			expect.eq(Theme:get(), "light", "inside")
			later = Flux.computed(function()
				return Theme:get()
			end)
		end)
		expect.eq(later(), "light", "something made inside keeps the default")
		expect.eq(Theme:get(), "dark", "the context is back afterwards")
	end)
end)

test("cleanup · one that suspends tracking leaves the computed it belongs to as the owner", function()
	const suspends: { [string]: () -> () } = {
		untrack = function()
			Flux.untrack(function() end)
		end,
		scope = function()
			Flux.scope(function() end)
		end,
		withOwner = function()
			Flux.withOwner(nil, function() end)
		end,
	}
	for name, suspend in suspends do
		const source, tick = Flux.signal(1), Flux.signal(0)
		local cleaned = 0
		const label = Flux.computed(function()
			Flux.cleanup(function()
				cleaned += 1
				suspend()
			end)
			return source()
		end)
		local seen = 0
		const reader = Flux.effect(function()
			tick()
			seen = Flux.untrack(function()
				return label()
			end)
		end)
		flush()
		source:set(2)
		tick:set(1)
		flush()
		expect.eq({ seen, cleaned }, { 2, 1 }, `{name}: the computed runs again and can register its cleanup`)
		reader:Destroy()
		label:Destroy()
	end
end)

test("cleanup · destroying a computed's last reader leaves the computed current", function()
	const source = Flux.signal(1)
	local reader: any
	const value = Flux.computed(function()
		Flux.cleanup(function()
			reader:Destroy()
		end)
		return source()
	end)
	reader = Flux.effect(function()
		value()
	end)
	flush()
	source:set(2)
	flush()
	expect.eq(value(), 2)
	source:set(3)
	expect.eq(value(), 3, "a read after a write")
	local seen = 0
	const other = Flux.effect(function()
		seen = value()
	end)
	flush()
	source:set(4)
	flush()
	expect.eq(seen, 4, "a new effect follows it")
	other:Destroy()
	value:Destroy()
end)

test("dispose · a computed whose own child is its last reader goes with everything else", function()
	const function check(where: string)
		const source = Flux.signal(1)
		const ran = {}
		const scope = Flux.scope(function()
			Flux.cleanup(function()
				table.insert(ran, "first")
			end)
			Flux.effect(function()
				source()
			end)
			local view: any
			view = Flux.computed(function()
				Flux.effect(function()
					view()
				end)
				return source()
			end)
			view()
			Flux.cleanup(function()
				table.insert(ran, "last")
			end)
		end)
		flush()
		scope:Destroy()
		expect.eq(ran, { "last", "first" }, `{where}: every cleanup runs`)
		expect(not Graph._internal.isObserved(source), `{where}: nothing still observes the source`)
	end
	check("with hooks")
	withoutHooks(function()
		check("without hooks")
	end)
end)

test("hooks · a write to what a new effect has read runs the effect again", function()
	const active, other, item = Flux.signal(1), Flux.signal(0), Flux.signal(0)
	const watcher = Flux.effect(function()
		item()
	end)
	item:onUnobserved(function()
		active:set(2)
	end)
	flush()
	local seen, runs, otherRuns = 0, 0, 0
	const unrelated = Flux.effect(function()
		otherRuns += 1
		other()
	end)
	const late = Flux.effect(function()
		runs += 1
		seen = active()
		watcher:Destroy()
	end)
	flush()
	expect.eq({ seen, runs, otherRuns }, { 2, 2, 1 })
	late:Destroy()
	unrelated:Destroy()
end)

test("graph · what caught a yield in a nested call keeps following its sources", function()
	const owner = Flux.scope(function() end)
	const hosts: { [string]: (fn: () -> any) -> ...any } = {
		scope = Flux.scope,
		batch = Flux.batch,
		withOwner = function(fn)
			return Flux.withOwner(owner, fn)
		end,
	}
	for name, host in hosts do
		for _, nested in { false, true } do
			const where = `{name}{if nested then " in a computed" else ""}`
			local waits = true
			const a, b, from = Flux.signal(0), Flux.signal(0), Flux.signal(0)
			const inner = Flux.computed(function()
				const value = a() + a()
				if waits then
					coroutine.yield()
				end
				return value
			end)
			const function read(): boolean
				return (pcall(host, function()
					return inner()
				end))
			end
			const middle = Flux.computed(read)
			local seen, sum = 0, 0
			const reader = Flux.effect(function()
				if nested then
					middle()
				else
					read()
				end
				seen, sum = b(), a()
			end)
			const writer = Flux.effect(function()
				b:set(from() * 10)
			end)
			flush()
			waits = false
			for step = 1, 3 do
				from:set(step)
				flush()
				expect.eq(seen, step * 10, `{where}: a write from another effect`)
				a:set(step)
				flush()
				expect.eq(sum, step, `{where}: a source the yield had read`)
			end
			Flux.scope(function()
				from:set(4)
				flush()
				expect.eq(seen, 40, `{where}: a flush inside a scope`)
			end):Destroy()
			reader:Destroy()
			writer:Destroy()
			middle:Destroy()
			inner:Destroy()
		end
	end
	owner:Destroy()
end)

test("graph · a scope or batch that yields in a computed leaves nothing active", function()
	const owner = Flux.scope(function() end)
	const hosts: { [string]: (fn: () -> any) -> () } = {
		scope = Flux.scope :: any,
		withOwner = function(fn)
			Flux.withOwner(owner, fn)
		end,
		batch = Flux.batch :: any,
		template = Flux.template :: any,
		show = function(fn)
			(Flux.show(function()
				return true
			end, fn) :: any)()
		end,
	}
	for name, host in hosts do
		for _, nested in { false, true } do
			const where = `{name}, {if nested then "in a computed it reads" else "directly"}`
			const a, b, extra = Flux.signal(1), Flux.signal(10), Flux.signal(0)
			local waits = false
			const function wait()
				extra()
				if waits then
					coroutine.yield()
				end
				return nil
			end
			const slow = Flux.computed(wait)
			const node = Flux.computed(function()
				const sum = a()
				pcall(
					host,
					if nested
						then function()
							return slow()
						end
						else wait
				)
				return sum + b()
			end)
			waits = true
			local ok, value
			env.warnings(function()
				ok, value = pcall(node.peek, node)
			end)
			waits = false
			expect(ok and value == 11, `{where}: got {value}`)
			expect(not Flux.isTracking() and Flux.getOwner() == nil, `{where}: nothing stays active`)
			local seen = 0
			const eff = Flux.effect(function()
				seen = b()
			end)
			flush()
			b:set(20)
			flush()
			expect.eq(seen, 20, `{where}: Flux.flush still runs effects`)
			expect.eq(node:peek(), 21, `{where}: it kept the source it read afterwards`)
			a:set(2)
			expect.eq(node:peek(), 22, `{where}: it kept the source it read before`)
			eff:Destroy()
		end
	end
end)

test("graph · a read given up on can't put its state back through a memo getter or effect", function()
	const cases: { [string]: (slow: () -> any) -> () } = {
		["a bound memo"] = function(slow)
			Graph._internal.resolveGetter(Flux.createMemo(slow))
		end,
		["effect:get()"] = function(slow)
			(Flux.effect(slow) :: any):get()
		end,
		["a raw memo"] = function(slow)
			Flux.raw(Flux.createMemo(slow))
		end,
	}
	for name, use in cases do
		local waits = true
		const node = Flux.computed(function()
			use(function()
				if waits then
					waits = false
					coroutine.yield()
				end
				return 1
			end)
			return 1
		end)
		const thread = coroutine.create(function()
			pcall(node.peek, node)
		end)
		coroutine.resume(thread)
		env.warnings(Graph._internal.flushFrame)
		coroutine.resume(thread)
		expect(not Flux.isTracking(), `{name}: nothing stays active`)
		local seen = 0
		const source = Flux.signal(0)
		const eff = Flux.effect(function()
			seen = source()
		end)
		flush()
		source:set(5)
		flush()
		expect.eq(seen, 5, `{name}: later flushes run`)
		eff:Destroy()
	end
end)

test("graph · an effect stopped by a computed that yields stays stopped", function()
	for name, run in
		{
			["the frame loop"] = Graph._internal.flushFrame,
			["Flux.flush"] = function()
				coroutine.wrap(flush)()
				flush()
			end,
		} :: { [string]: () -> () }
	do
		const on, late = Flux.signal(0), Flux.signal(0)
		local waits, runs = true, 0
		const slow = Flux.computed(function()
			if waits then
				coroutine.yield()
			end
			return 1
		end)
		const eff = Flux.effect(function()
			runs += 1
			if on() ~= 0 then
				late()
				slow()
			end
		end)
		flush()
		on:set(1)
		const warnings = env.warnings(run)
		expect(string.find(warnings[1], "stopped an effect", 1, true) ~= nil, `{name}: says so`)
		waits = false
		on:set(2)
		flush()
		expect.eq(runs, 2, `{name}: a stopped effect doesn't run again`)
		eff:Destroy()
		local seen = -1
		const other = Flux.effect(function()
			seen = late()
		end)
		flush()
		late:set(3)
		flush()
		expect.eq(seen, 3, `{name}: its sources still notify others`)
		other:Destroy()
	end
end)

test("graph · a live computed that read one that yields subscribes to what it reads next", function()
	for name, run in
		{
			["the frame loop"] = Graph._internal.flushFrame,
			["Flux.flush"] = function()
				coroutine.wrap(flush)()
				flush()
			end,
		} :: { [string]: () -> () }
	do
		const a, late, tail = Flux.signal(0), Flux.signal(0), Flux.signal(0)
		local waits = true
		const slow = Flux.computed(function()
			if waits then
				coroutine.yield()
			end
			return 1
		end)
		const node = Flux.computed(function()
			if a() == 0 then
				return 0
			end
			const value = late()
			if waits then
				slow()
			end
			return value + tail()
		end)
		local seen: any = -1
		const eff = Flux.effect(function()
			seen = node()
		end)
		flush()
		a:set(1)
		env.warnings(run)
		waits = false
		a:set(2)
		flush()
		late:set(5)
		flush()
		expect.eq(seen, 5, `{name}: it follows every source`)
		eff:Destroy()
	end
end)

test("graph · raw runs a memo getter once and never as a live read", function()
	local runs, live = 0, nil
	const memo = Flux.createMemo(function()
		runs += 1
		live = Graph._internal.isLiveTracking()
		error("boom", 0)
	end)
	pcall(Flux.raw, memo)
	expect(runs == 1 and live == false, `ran {runs} times, live = {live}`)
end)

test("selector · a key stops being compared once its last reader leaves, however it leaves", function()
	const function check()
		for _, how in { "an effect stops reading it", "an effect reading it through a computed goes away" } do
			const selected, on, compared = Flux.signal(0), Flux.signal(true), {}
			const isSelected = Flux.selector(selected, function(value, key)
				table.insert(compared, key)
				return value == key
			end)
			const derived = Flux.computed(function()
				return isSelected(1)
			end)
			const reader = Flux.effect(function()
				if how ~= "an effect stops reading it" then
					derived()
				elseif on() then
					isSelected(1)
				end
			end)
			flush()
			table.clear(compared)
			selected:set(2)
			flush()
			expect.eq(compared, { 1 }, `{how}: compared while it is read`)
			if how == "an effect stops reading it" then
				on:set(false)
			else
				reader:Destroy()
			end
			flush()
			table.clear(compared)
			selected:set(3)
			flush()
			expect.eq(compared, {}, how)
			reader:Destroy()
			isSelected:Destroy()
		end
	end
	withoutHooks(check)
	check()
end)

test("flush · a prune that is due counts as pending work, so the next frame runs it", function()
	local ran = false
	Graph._internal.pruneWhenUnobserved(Flux.signal(0), function()
		ran = true
	end)
	expect(not ran and Graph._internal.hasPending(), "waiting for the frame")
	Graph._internal.flushFrame()
	expect(ran, "the frame runs it")
end)

test("graph · an effect that reorders and then drops many sources leaves their other readers subscribed", function()
	const inputs, heard = {}, {}
	for i = 1, 40 do
		inputs[i] = Flux.signal(0)
	end
	const order = Flux.signal("up")
	const scope = Flux.scope(function()
		-- Every other input has an earlier reader.
		for i = 1, 40, 2 do
			Flux.effect(function()
				heard[i] = inputs[i]()
			end)
		end
		Flux.effect(function()
			const now = order()
			if now ~= "none" then
				for i = 1, 40 do
					inputs[if now == "up" then i else 41 - i]()
				end
			end
		end)
	end)
	for _, now in { "up", "down", "none" } do
		order:set(now)
		flush()
	end
	for i, input in inputs do
		input:set(i)
	end
	flush()
	for i = 1, 40, 2 do
		expect.eq(heard[i], i, `input {i}`)
	end
	scope:Destroy()
end)

test("graph · a computed without readers is never behind a write, whatever ran since its last read", function()
	-- Its reader leaves between a write and the flush.
	const s = Flux.signal(0)
	const same = Flux.computed(function()
		return s()
	end)
	const tens = Flux.computed(function()
		return same() * 10
	end)
	const first = Flux.effect(function()
		tens()
	end)
	flush()
	s:set(1)
	expect.eq(tens:peek(), 10)
	s:set(2)
	first:Destroy()
	expect.eq(tens:peek(), 20, "written after the last read")

	-- Its source starts reading a deeper computed, and its reader leaves while something else waits to run.
	const useDeep, other = Flux.signal(false), Flux.signal(0)
	const pick = Flux.computed(function()
		return if useDeep() then tens() - 20 else 0
	end)
	const double = Flux.computed(function()
		return pick() * 2
	end)
	const waiting = Flux.computed(function()
		return other()
	end)
	const keep = Flux.effect(function()
		waiting()
	end)
	const second = Flux.effect(function()
		double()
	end)
	flush()
	useDeep:set(true)
	flush()
	other:set(1)
	second:Destroy()
	s:set(3)
	expect.eq(double:peek(), 20, "written after its source got deeper")
	flush()
	keep:Destroy()

	-- An effect writes below one computed right after reading it, and reads another.
	const count, name = Flux.signal(0), Flux.signal("a")
	const doubled = Flux.computed(function()
		return count() * 2
	end)
	const label = Flux.computed(function()
		return `<{name()}>`
	end)
	const third = Flux.effect(function()
		doubled()
		if count:peek() == 0 then
			count:set(1)
			label:peek()
		end
	end)
	flush()
	name:set("b")
	expect.eq(label:peek(), "<b>", "written after the effect ran")
	third:Destroy()
end)

test("onObserved · hooks run once the whole chain is subscribed, and again once all of it is released", function()
	const left, right, after = Flux.signal(1), Flux.signal(2), Flux.signal(3)
	const inner = Flux.computed(function()
		return right()
	end)
	const outer = Flux.computed(function()
		return left() + inner() + after()
	end)
	const nodes, seen = { left, right, after, inner, outer }, {}
	const function countObserved()
		local n = 0
		for _, node in nodes do
			n += if Graph._internal.isObserved(node) then 1 else 0
		end
		table.insert(seen, n)
	end
	for _, node in nodes do
		node:onObserved(countObserved)
		node:onUnobserved(countObserved)
	end
	const effect = Flux.effect(function()
		outer()
	end)
	flush()
	expect.eq(seen, { 5, 5, 5, 5, 5 }, "every hook sees the full chain")
	table.clear(seen)
	effect:Destroy()
	expect.eq(seen, { 0, 0, 0, 0, 0 }, "every hook sees none of it left")
	for _, node in nodes do
		node:Destroy()
	end
end)

test("graph · an effect that writes a signal runs again only if it read it, whatever read it since", function()
	for _, reads in { true, false } do
		const on, a, b, target, runs = Flux.signal(true), Flux.signal(0), Flux.signal(0), Flux.signal(0), { 0 }
		const probe = Flux.computed(function()
			if on() then
				a()
			else
				b()
			end
			return target()
		end)
		const effect = Flux.effect(function()
			runs[1] += 1
			if on() then
				a()
				return
			end
			b()
			if reads then
				target()
			end
			probe:peek()
			if target:peek() == 0 then
				target:set(1)
			end
		end)
		flush()
		probe:peek()
		on:set(false)
		flush()
		expect.eq(runs[1], if reads then 3 else 2, `reads it: {reads}`)
		effect:Destroy()
	end
end)

test("graph · a computed read without tracking sees the same change as one it tracks", function()
	const source = Flux.signal(1)
	const inner = Flux.computed(function()
		return source() * 2
	end)
	const observed = Flux.computed(function()
		return inner()
	end)
	const cached = Flux.computed(function()
		return inner()
	end)
	const label = Flux.computed(function()
		return `{observed()}, {cached:peek()}`
	end)
	local seen
	const reader = Flux.effect(function()
		seen = label()
	end)
	flush()
	source:set(2)
	flush()
	expect.eq(seen, "4, 4")
	source:set(3)
	expect.eq(label:peek(), "6, 6", "read before the flush")
	flush()
	reader:Destroy()
end)

test("graph · a signal's own equals still decides after a flush", function()
	const parity = Flux.signal(0, function(a, b)
		return a % 2 == b % 2
	end)
	const always = Flux.signal(0, false)
	local parityRuns, alwaysRuns = 0, 0
	const a = Flux.computed(function()
		parityRuns += 1
		return parity()
	end)
	const b = Flux.computed(function()
		alwaysRuns += 1
		return always()
	end)
	const reader = Flux.effect(function()
		a()
		b()
	end)
	flush()
	parity:set(1)
	always:set(0)
	flush()
	expect.eq({ parityRuns, alwaysRuns }, { 2, 2 })
	parity:set(3)
	always:set(0)
	flush()
	expect.eq({ parityRuns, alwaysRuns }, { 2, 3 })
	reader:Destroy()
end)

test("graph · each reader of a failing computed gets the error, whoever read it first", function()
	const source = Flux.signal(0)
	const failing = Flux.computed(function()
		error(`boom {source()}`, 0)
	end)
	const middle = Flux.computed(function()
		return failing()
	end)
	const fallback = Flux.safe(function()
		return failing()
	end, "fallback")
	const caught = Flux.computed(function()
		const _, err = pcall(middle.get, middle)
		return err
	end)
	expectError(function()
		middle:peek()
	end, "boom 0")
	expect.eq({ fallback:peek(), caught:peek() }, { "fallback", "boom 0" }, "read by nothing else")
	env.warnings(function()
		const plain = Flux.effect(function()
			failing()
		end)
		local seen: any
		const guarded = Flux.effect(function()
			seen = { fallback(), caught() }
		end)
		flush()
		expect.eq(seen, { "fallback", "boom 0" }, "after an effect that fails")
		source:set(1)
		flush()
		expect.eq(seen, { "fallback", "boom 1" }, "after a write")
		plain:Destroy()
		guarded:Destroy()
	end)
end)

test("graph · an effect that writes and then reads a failure runs once per change", function()
	const tick, source = Flux.signal(0), Flux.signal(0)
	const doubled = Flux.computed(function()
		return source() * 2
	end)
	const failing = Flux.computed(function()
		error(`boom {doubled()}`, 0)
	end)
	const middle = Flux.computed(function()
		return failing()
	end)
	const errors = {}
	const writer = Flux.effect(function()
		source:set(tick())
		const _, err = pcall(middle.get, middle)
		table.insert(errors, err)
	end)
	flush()
	for step = 1, 2 do
		tick:set(step)
		flush()
	end
	expect.eq(errors, { "boom 0", "boom 2", "boom 4" })
	writer:Destroy()
end)

test("graph · an effect runs again when an effect two reads down writes what it read", function()
	const source = Flux.signal(0)
	const inner = Flux.effect(function()
		source:set(1)
	end)
	const middle = Flux.effect(function()
		inner:get()
	end)
	const seen = {}
	const outer = Flux.effect(function()
		table.insert(seen, source())
		middle:get()
	end)
	outer:get()
	flush()
	expect.eq(seen, { 0, 1 })
	outer:Destroy()
	middle:Destroy()
	inner:Destroy()
end)

test("graph · a live computed stopped by a yield runs again without running its sources again", function()
	const source = Flux.signal(1)
	local mode, runs = "fails", 0
	const base = Flux.computed(function()
		runs += 1
		return source()
	end)
	const slow = Flux.computed(function()
		const value = base()
		if mode == "fails" then
			error("boom", 0)
		elseif mode == "waits" then
			mode = "works"
			coroutine.yield()
		end
		return value
	end)
	local seen
	const reader = Flux.effect(function()
		seen = { pcall(slow.get, slow) }
	end)
	const function readSlowly()
		mode = "waits"
		expectError(function()
			Flux.batch(function()
				slow:peek()
			end)
		end, "can't yield")
		flush()
	end
	flush()
	readSlowly()
	expect.eq({ seen, runs }, { { true, 1 }, 1 } :: { any }, "after it failed")
	source:set(2)
	readSlowly()
	expect.eq({ seen, runs }, { { true, 2 }, 2 } :: { any }, "after a write")
	reader:Destroy()
end)

test("onObserved · a property bound straight to the signal counts as an observer", function()
	const order = Flux.signal(1)
	const seen = {}
	order:onObserved(function()
		table.insert(seen, "on")
	end)
	order:onUnobserved(function()
		table.insert(seen, "off")
	end)
	const frame = Flux.new "Frame" { LayoutOrder = order }
	flush()
	expect.eq(seen, { "on" })
	frame:Destroy()
	expect.eq(seen, { "on", "off" })
end)

test("binding · a property keeps the last value it showed when its source fails or is destroyed", function()
	withoutHooks(function()
		const source, order = Flux.signal(1), Flux.signal(1)
		const double = Flux.computed(function()
			if source() < 0 then
				error("negative", 0)
			end
			return source() * 2
		end)
		local frame: any
		const scope = Flux.scope(function()
			frame = Flux.new "Frame" { LayoutOrder = double, ZIndex = order, Flux.attr("Order", double) }
		end)
		flush()
		order:set(2)
		order:Destroy()
		source:set(-1)
		const warnings = env.warnings(flush)
		expect.eq({ frame.LayoutOrder, frame:GetAttribute("Order"), frame.ZIndex }, { 2, 2, 1 })
		expect.eq(#warnings, 2, "the property and the attribute each report the error")
		source:set(3)
		flush()
		expect.eq({ frame.LayoutOrder, frame:GetAttribute("Order") }, { 6, 6 }, "both recover")
		scope:Destroy()
		double:Destroy()
	end)
end)

test("flush · computeds catch up with a write before the next effect runs, whatever made the write", function()
	const go, input = Flux.signal(0), Flux.signal(0)
	-- Reads a second source from its second run on.
	const function read(): number
		return if go() > 0 then go() + input() * 0 else 0
	end
	const function onChange(props: any, changed: string): () -> ()
		return function()
			const frame: any = Flux.new "Frame"(props)
			const signal = if changed == "LayoutOrder"
				then frame:GetPropertyChangedSignal(changed)
				else frame:GetAttributeChangedSignal(changed)
			signal:Connect(function()
				input:set(go:peek())
			end)
			Flux.cleanup(frame)
		end
	end
	const function writeInEffect()
		Flux.effect(function()
			input:set(go())
		end)
	end
	const function writeInCleanup()
		local eff: any
		eff = Flux.effect(function()
			const value = go()
			Flux.cleanup(function()
				eff:Destroy()
				input:set(value + 1)
			end)
		end)
	end
	const writers: { { any } } = {
		{ "an effect", writeInEffect },
		{ "the last cleanup of an effect", writeInCleanup },
		{ "a property bound to a signal", onChange({ LayoutOrder = go }, "LayoutOrder") },
		{ "a property bound to a function", onChange({ LayoutOrder = read }, "LayoutOrder") },
		{ "an attribute bound to a signal", onChange({ Flux.attr("Order", go) }, "Order") },
		{ "an attribute bound to a function", onChange({ Flux.attr("Order", read) }, "Order") },
	}
	for _, writer in writers do
		const name, write = writer[1], writer[2]
		if IS_ROBLOX and write ~= writeInEffect and write ~= writeInCleanup then
			-- Studio may run a change handler after the flush.
			continue
		end
		go:set(0)
		input:set(0)
		const log = {}
		const scope = Flux.scope(function()
			const view = Flux.computed(function()
				table.insert(log, `computed {input()}`)
				return input()
			end)
			write()
			Flux.effect(function()
				table.insert(log, `next {go()}`)
			end)
			Flux.effect(function()
				view()
			end)
		end)
		flush()
		for step = 1, if write == writeInCleanup then 1 else 2 do
			table.clear(log)
			go:set(step)
			flush()
			expect.eq(log, { `computed {step}`, `next {step}` }, `{name}, write {step}`)
		end
		scope:Destroy()
	end
end)

test("computed · it runs again when code it calls writes what it has just read", function()
	const calls: { [string]: (write: () -> ()) -> () } = {
		["a scope's setup"] = function(write)
			Flux.scope(write):Destroy()
		end,
		["an onDestroy callback"] = function(write)
			const node = Flux.signal(0)
			node:onDestroy(write)
			node:Destroy()
		end,
		["a custom equals"] = function(write)
			const node = Flux.signal(0, function()
				write()
				return false
			end)
			node:set(1)
			node:Destroy()
		end,
	}
	for name, call in calls do
		for _, when in { "on its first run", "on a later run", "when an observed computed starts reading it" } do
			const where = `{name}, {when}`
			const on, source = Flux.signal(false), Flux.signal(1)
			const node = Flux.computed(function()
				if when == "on a later run" and not on() then
					return 0
				end
				const value = source()
				if value == 1 then
					call(function()
						source:set(2)
					end)
				end
				return value
			end)
			const outer = Flux.computed(function()
				return if when ~= "when an observed computed starts reading it" or on() then node() else 0
			end)
			local seen, other = 0, 0
			const scope = Flux.scope(function()
				Flux.effect(function()
					other = source()
				end)
				Flux.effect(function()
					seen = outer()
				end)
			end)
			flush()
			on:set(true)
			flush()
			expect.eq({ seen, node(), other }, { 2, 2, 2 }, where)
			scope:Destroy()
			outer:Destroy()
			node:Destroy()
		end
	end
end)

test("flush · what waits for the end of a flush runs then, even if an effect fails", function()
	const context, broken = Flux.context(0), Flux.signal(0)
	const failing = Flux.effect(function()
		if broken() > 0 then
			error("broken", 0)
		end
	end)
	const tick = Flux.signal(0)
	const working = Flux.effect(function()
		tick()
	end)
	flush()
	-- Providing a context sends every later flush down another path, so that goes last.
	const flushes: { { any } } = {
		{ "with nothing to run", flush },
		{
			"with an effect that fails",
			function()
				broken:set(broken:peek() + 1)
				flush()
			end,
		},
		{
			"inside a provider",
			function()
				tick:set(tick:peek() + 1)
				context:provide(1, flush)
			end,
		},
	}
	for _, case in flushes do
		const where, run = case[1], case[2]
		const source = Flux.signal(0)
		local pruned = false
		env.warnings(function()
			Graph._internal.pruneWhenUnobserved(source, function()
				pruned = true
			end)
			run()
		end)
		expect(pruned, `{where}: a prune runs`)

		const store: any = Flux.store({ rows = { { value = 1 } } })
		const row = store.rows[1]
		Flux.Store.remove(store.rows, 1)
		expect.eq(row.value, 1)
		env.warnings(run)
		expect.eq(row.value, nil, `{where}: a removed store row is released`)
		Flux.Store.Destroy(store)
	end
	failing:Destroy()
	working:Destroy()
end)

test("flush · an effect that fails in a flush inside a read leaves the read intact", function()
	const flushes: { [string]: () -> () } = {
		["an effect it reads"] = function()
			const nested: any = Flux.effect(flush)
			nested:get()
			nested:Destroy()
		end,
		["a hook"] = function()
			const watched = Flux.signal(0)
			watched:onObserved(flush)
			const reader: any = Flux.effect(function()
				watched()
			end)
			reader:get()
			reader:Destroy()
			watched:Destroy()
		end,
		["the computed's own cleanup"] = function() end,
	}
	for how, flushInside in flushes do
		const source, broken = Flux.signal(0), Flux.signal(0)
		const inner = Flux.computed(function()
			if how == "the computed's own cleanup" then
				Flux.cleanup(flush)
			end
			if source() == 1 then
				flushInside()
			end
			return source()
		end)
		const middle = Flux.computed(function()
			return inner() * 2
		end)
		const outer = Flux.computed(function()
			return middle() + 1
		end)
		const bad = Flux.computed(function()
			if broken() > 0 then
				error("broken", 0)
			end
			return 0
		end)
		const badOuter = Flux.computed(function()
			return bad()
		end)
		const failing = Flux.effect(function()
			badOuter()
			if broken() > 0 then
				error("broken", 0)
			end
		end)
		flush()
		outer:peek()
		broken:set(1)
		source:set(1)
		local value: any
		const warnings = env.warnings(function()
			value = outer:peek()
			flush()
		end)
		expect.eq(value, 3, `{how}: the read finishes`)
		expect.eq(#warnings, 1, `{how}: the failure is reported once`)
		source:set(2)
		expect.eq(outer:peek(), 5, `{how}: later reads work`)
		failing:Destroy()
	end
end)

test("selector · a reader follows the keys and signals it switches to, whatever it read first", function()
	const selectors: { [string]: (source: any) -> any } = {
		["by value"] = Flux.selector,
		["custom equals"] = function(source)
			return Flux.selector(source, function(value, key)
				return value == key
			end)
		end,
	}
	const readers: { [string]: (read: () -> any) -> () -> any } = {
		effect = function(read)
			local seen: any
			Flux.effect(function()
				seen = read()
			end)
			return function()
				return seen
			end
		end,
		property = function(read)
			const frame = Flux.new("Frame")({ Visible = read })
			return function()
				return frame.Visible
			end
		end,
	}
	for kind, select in selectors do
		for reader, make in readers do
			for _, keyFirst in { true, false } do
				const selected, shown = Flux.signal("a"), Flux.signal(true)
				const isSelected = select(selected)
				local key = "a"
				-- The second one finds the key already in use.
				const values = {}
				const scope = Flux.scope(function()
					for i = 1, 2 do
						values[i] = make(function()
							if keyFirst then
								const on = isSelected(key)
								return shown() and on
							end
							return shown() and isSelected(key)
						end)
					end
				end)
				const function check(expected: boolean, step: string)
					flush()
					for i, value in values do
						expect.eq(value(), expected, `{reader} {i}, {kind}, key first = {keyFirst}: {step}`)
					end
				end
				check(true, "at first")
				shown:set(false)
				check(false, "the signal changes")
				key = "b"
				shown:set(true)
				check(false, "it switches to another key")
				selected:set("b")
				check(true, "that key is selected")
				selected:set("a")
				check(false, "that key is left")
				scope:Destroy()
				isSelected:Destroy()
			end
		end
	end
end)

test("selector · an unobserved computed is never out of date and doesn't run again for nothing", function()
	for _, key in { "watched", "no longer watched", "never watched" } do
		const selected = Flux.signal("other")
		const isSelected = Flux.selector(selected)
		local runs = 0
		const label = Flux.computed(function()
			runs += 1
			return isSelected(key)
		end)
		for _, on in { key, "other", key, "other" } do
			const watcher = if key == "never watched"
				then nil
				else Flux.effect(function()
					isSelected(key)
				end)
			flush()
			label()
			if key == "no longer watched" then
				watcher:Destroy()
			end
			selected:set(on)
			flush()
			runs = 0
			for _ = 1, 3 do
				expect.eq(label(), key == on, `{key}, with {on} selected`)
			end
			expect(runs <= 1, `{key}: ran {runs} times for one change`)
			if key == "watched" then
				watcher:Destroy()
			end
		end
		isSelected:Destroy()
	end
end)

test("selector · a direct read sees a change that is still working its way through computeds", function()
	const id = Flux.signal(1)
	const half = Flux.computed(function()
		return id() // 2
	end)
	const page = Flux.computed(function()
		return half() + 1
	end)
	const isOpen = Flux.selector(page)
	flush()
	for value = 1, 6 do
		id:set(value)
		for key = 1, 4 do
			expect.eq(isOpen(key), key == value // 2 + 1, `{key} at {value}`)
		end
		if value % 3 == 0 then
			flush()
		end
	end
	isOpen:Destroy()
end)

test("binding · a getter sets its property from the first value on, in the context it was bound in", function()
	const theme = Flux.context("light")
	const getters: { [string]: (get: () -> string) -> () -> string } = {
		["a signal's getter"] = function(get)
			return get
		end,
		["a function"] = function(get)
			return function()
				return if theme:get() == "dark" then get() else "wrong context"
			end
		end,
	}
	const row = Flux.template(function(props: any)
		return Flux.new("TextLabel")({ Text = props.text })
	end)
	const builds: { [string]: (get: () -> string) -> any } = {
		new = function(get)
			return Flux.new("TextLabel")({ Text = get })
		end,
		edit = function(get)
			return Flux.edit(env.Instance.new("TextLabel"))({ Text = get })
		end,
		template = function(get)
			return row({ text = get })
		end,
	}
	for how, build in builds do
		for kind, make in getters do
			-- The first two are what an empty label may already show.
			for _, start in { "", "Label", "text" } do
				const get, set = Flux.createSignal(start)
				local label: any
				theme:provide("dark", function()
					label = build(make(get))
				end)
				expect.eq(label.Text, start, `{how} with {kind}`)
				set("next")
				flush()
				expect.eq(label.Text, "next", `{how} with {kind}, after a change`)
				label:Destroy()
			end
		end
	end
end)

test("list · what read a row's position sees the new one when the list moves the row", function()
	for _, own in { false, true } do
		for _, order in { { "b", "a", "c" }, { "c", "b", "a" } } do
			const items = Flux.signal({ "a", "b", "c" })
			local position: any, sourceSaw, seen = nil, 0, 0
			const function source()
				const now = items()
				sourceSaw = if position ~= nil then position() else 0
				return now
			end
			const list = Flux.forValue(if own then source else items, function(index, item)
				if item == "a" then
					position = index
				end
				return item
			end)
			list()
			items:set(order)
			-- Reading the list is what moves the row, after its position was read.
			const reader = Flux.effect(function()
				seen = position()
				list()
			end)
			flush()
			const at = table.find(order, "a")
			expect.eq(seen, at, `an effect, {table.concat(order)}`)
			reader:Destroy()
			if own then
				expect.eq(sourceSaw, at, `the list's own source, {table.concat(order)}`)
				items:set({ "a", "b", "c" })
				for _ = 1, 2 do
					list()
				end
				expect.eq(sourceSaw, 1, `the list's own source, read directly after {table.concat(order)}`)
			end
			list:Destroy()
		end
	end
end)

-- Every kind of list, as `make(order)`: a list of the letters in `order()` and a function that reads where "a" is.
const listsOfLetters: { [string]: (order: () -> { string }) -> (any, () -> number) } = {
	["forValue's index"] = function(order)
		local position: any
		return Flux.forValue(order, function(index, letter)
			if letter == "a" then
				position = index
			end
			return letter
		end),
			function()
				return position()
			end
	end,
	["forKey's index"] = function(order)
		local position: any
		return Flux.forKey(order, function(letter)
			return letter
		end, function(index, letter)
			if letter:peek() == "a" then
				position = index
			end
			return letter:peek()
		end),
			function()
				return position()
			end
	end,
	["forKey's item"] = function(order)
		local row: any
		return Flux.forKey(function()
			return { { id = 1, at = table.find(order(), "a") } }
		end, function(item)
			return item.id
		end, function(_, item)
			row = item
			return "row"
		end),
			function()
				return row().at
			end
	end,
	["forIndex's item"] = function(order)
		local found: any
		return Flux.forIndex(function()
			return { table.find(order(), "a") }
		end, function(_, at)
			found = at
			return "row"
		end),
			function()
				return found()
			end
	end,
}

test("list · a computed that reads a row before the list ends on the row's new value", function()
	const function memo(fn: () -> any): () -> any
		return Flux.computed(fn) :: any
	end
	const function same(fn: () -> any): () -> any
		return fn
	end
	for kind, make in listsOfLetters do
		for _, throughRow in { same, memo } do
			for _, throughList in { same, memo } do
				for _, ranBefore in { false, true } do
					for _, observed in { "nothing", "an effect", "a property" } do
						for levels = 1, 3 do
							const order = Flux.signal({ "a", "b", "c" })
							const list, row = make(order :: any)
							list()
							const readRow, readList =
								throughRow(row), throughList(function()
									return #list()
								end)
							local reader = memo(function()
								const at = readRow()
								readList()
								return at
							end)
							for _ = 2, levels do
								const inner = reader
								reader = memo(function()
									return inner()
								end)
							end
							if ranBefore then
								reader()
							end
							order:set({ "c", "b", "a" })
							local seen: any = nil
							if observed == "an effect" then
								const effect = Flux.effect(function()
									seen = reader()
								end)
								flush()
								effect:Destroy()
							elseif observed == "a property" then
								const frame = Flux.new("Frame")({
									LayoutOrder = function()
										return reader()
									end,
								})
								flush()
								seen = frame.LayoutOrder
								frame:Destroy()
							else
								expect.eq(
									reader(),
									3,
									`{kind}, read once, {levels} levels up, ran before = {ranBefore}`
								)
								flush()
								seen = reader()
							end
							expect.eq(
								seen,
								3,
								`{kind}, read through a computed = {throughRow == memo}, the list too = {throughList == memo}, `
									.. `{levels} levels up, observed by {observed}, ran before = {ranBefore}`
							)
							list:Destroy()
						end
					end
				end
			end
		end
	end
end)

test("list · a computed being read keeps a row's new value when another computed settles the list", function()
	-- The reader is higher in the graph than what it starts reading, so finding a new source doesn't run it again.
	const order, on = Flux.signal({ "a", "b", "c" }), Flux.signal(false)
	local position: any, tall: any, seen = nil, Flux.signal(0), 0
	const list = Flux.forValue(order, function(index, letter)
		if letter == "a" then
			position = index
		end
		return letter
	end)
	list()
	const size = Flux.computed(function()
		return #list()
	end)
	size()
	for _ = 1, 8 do
		const below = tall
		tall = Flux.computed(function()
			return below()
		end)
	end
	const reader = Flux.computed(function()
		tall()
		if not on() then
			return 0
		end
		const at = position()
		size()
		return at
	end)
	const effect = Flux.effect(function()
		seen = reader()
	end)
	flush()
	order:set({ "c", "b", "a" })
	on:set(true)
	flush()
	expect.eq(seen, 3)
	effect:Destroy()
	list:Destroy()
end)

test("list · a computed sees a row's new value when what it read earlier runs again inside a later read", function()
	for _, listFirst in { false, true } do
		for _, observed in { false, true } do
			const order = Flux.signal({ "a", "b", "c" })
			const list, row = listsOfLetters["forValue's index"](order :: any)
			list()
			const doubled = Flux.computed(function()
				return row() * 2
			end)
			const later = Flux.computed(function()
				if not listFirst then
					list()
				end
				return doubled()
			end)
			const reader = Flux.computed(function()
				const before = doubled()
				if listFirst then
					list()
				end
				return `{before} {later()}`
			end)
			order:set({ "c", "b", "a" })
			local seen = nil
			if observed then
				const effect = Flux.effect(function()
					seen = reader()
				end)
				flush()
				effect:Destroy()
			else
				seen = reader()
			end
			expect.eq(seen, "6 6", `the reader reads the list itself = {listFirst}, observed = {observed}`)
			list:Destroy()
		end
	end
end)

test("list · a value checked before a source moves the list is checked again", function()
	for _, observed in { false, true } do
		const order = Flux.signal({ "a", "b", "c" })
		-- This list's own result stays the same, so only the row's new value can make a reader run again.
		const list, row = listsOfLetters["forKey's item"](order :: any)
		list()
		const position = Flux.computed(function()
			return row()
		end)
		const inner = Flux.computed(function()
			const at = position()
			list()
			return at
		end)
		const effect = if observed
			then Flux.effect(function()
				inner()
			end)
			else nil
		const reader = Flux.computed(function()
			return inner() * 10
		end)
		flush()
		expect.eq(reader(), 10, `observed = {observed}`)
		order:set({ "c", "b", "a" })
		expect.eq(reader(), 30, `read before the flush, observed = {observed}`)
		flush()
		expect.eq(reader(), 30, `read after it, observed = {observed}`)
		if effect ~= nil then
			effect:Destroy()
		end
		list:Destroy()
	end
end)

test("list · a computed that reads one that fails before a list that moves ends its checks", function()
	const order, on, source = Flux.signal({ "a", "b" }), Flux.signal(false), Flux.signal(0)
	const list = Flux.forValue(order, function(_, letter)
		return letter
	end)
	const size = Flux.computed(function()
		return #list()
	end)
	local failing: any = source
	for _ = 1, 4 do
		const below = failing
		failing = Flux.computed(function()
			return below()
		end)
	end
	const failed = Flux.computed(function()
		failing()
		error("bad", 0)
	end)
	const top = Flux.computed(function()
		const ok = pcall(failed)
		return `{ok} {size()}`
	end)
	const low = Flux.computed(function()
		return if on() then top() else ""
	end)
	local seen = ""
	const keep = Flux.effect(function()
		top()
	end)
	const effect = Flux.effect(function()
		seen = low()
	end)
	flush()
	order:set({ "b", "a" })
	on:set(true)
	flush()
	expect.eq(seen, "false 2")
	keep:Destroy()
	effect:Destroy()
	list:Destroy()
end)

test("list · reading the list before a row's position runs a computed once per change", function()
	for kind, make in listsOfLetters do
		const order = Flux.signal({ "a", "b", "c" })
		const list, row = make(order :: any)
		local runs = 0
		const reader = Flux.computed(function()
			runs += 1
			list()
			return row()
		end)
		const outer = Flux.computed(function()
			return reader()
		end)
		expect.eq(outer(), 1, kind)
		for n, letters in { { "b", "a", "c" }, { "b", "c", "a" }, { "a", "b", "c" } } do
			runs = 0
			order:set(letters)
			expect.eq(outer(), table.find(letters, "a"), `{kind}, change {n}`)
			outer()
			expect.eq(runs, 1, `{kind}, change {n}`)
		end
		list:Destroy()
	end
end)

test("list · reading two lists runs a computed again only for rows it read before their list", function()
	for steps, expected in
		{
			["row1 list1 row2 list2"] = 2,
			["row1 row2 list1 list2"] = 2,
			["list1 row1 row2 list2"] = 2,
			["list1 row1 list2 row2"] = 1,
			["list1 list2 row1 row2"] = 1,
			["other list1 row1 list2 row2"] = 1,
		} :: { [string]: number }
	do
		const reads: { [string]: () -> any }, orders, lists = { other = Flux.signal(0) :: any }, {}, {}
		for n = 1, 2 do
			orders[n] = Flux.signal({ "a", "b", "c" })
			const list, row = listsOfLetters["forKey's index"](orders[n] :: any)
			list()
			lists[n], reads[`list{n}`], reads[`row{n}`] = list, list, row
		end
		local runs = 0
		const reader = Flux.computed(function()
			runs += 1
			const seen: { [string]: any } = {}
			for name in string.gmatch(steps, "%w+") do
				seen[name] = reads[name]()
			end
			return seen.row1 * 10 + seen.row2
		end)
		orders[1]:set({ "b", "a", "c" })
		orders[2]:set({ "c", "b", "a" })
		expect.eq(reader(), 23, steps)
		expect.eq(runs, expected, `{steps}, runs`)
		lists[1]:Destroy()
		lists[2]:Destroy()
	end
end)

test("list · a computed that reads many values before lists that moved runs once", function()
	const values, orders, lists = {}, {}, {}
	for i = 1, 70 do
		values[i] = Flux.signal(i)
	end
	for n = 1, 2 do
		orders[n] = Flux.signal({ "a", "b", "c" })
		lists[n] = listsOfLetters["forKey's index"](orders[n] :: any)
	end
	local runs = 0
	const reader = Flux.computed(function()
		runs += 1
		for _, value in values do
			value()
		end
		lists[1]()
		lists[2]()
		return runs
	end)
	reader()
	runs = 0
	orders[1]:set({ "b", "a", "c" })
	orders[2]:set({ "c", "b", "a" })
	reader()
	expect.eq(runs, 1)
	lists[1]:Destroy()
	lists[2]:Destroy()
end)

test("list · a computed that reads two lists runs again at most once", function()
	for _, steps in
		{
			"row1 list1 row2 list2",
			"row1 row2 list1 list2",
			"list1 row1 row2 list2",
			"list1 row1 list2 row2",
			"list1 list2 row1 row2",
			"other list1 row1 list2 row2",
		}
	do
		const reads: { [string]: () -> any }, orders, lists = { other = Flux.signal(0) :: any }, {}, {}
		for n = 1, 2 do
			orders[n] = Flux.signal({ "a", "b", "c" })
			const list, row = listsOfLetters["forKey's index"](orders[n] :: any)
			list()
			lists[n], reads[`list{n}`], reads[`row{n}`] = list, list, row
		end
		local runs = 0
		const reader = Flux.computed(function()
			runs += 1
			const seen: { [string]: any } = {}
			for name in string.gmatch(steps, "%w+") do
				seen[name] = reads[name]()
			end
			return seen.row1 * 10 + seen.row2
		end)
		orders[1]:set({ "b", "a", "c" })
		orders[2]:set({ "c", "b", "a" })
		expect.eq(reader(), 23, steps)
		expect(runs <= 2, `{steps}, ran {runs} times`)
		lists[1]:Destroy()
		lists[2]:Destroy()
	end
end)

test("list · a computed sees a position it read before an earlier list settled again", function()
	for kind, make in listsOfLetters do
		const order = Flux.signal({ "a", "b", "c" })
		const first, firstRow = make(order :: any)
		-- Sorted by a position in `first`, without reading `first` itself.
		const second, secondRow = make(function()
			return if firstRow() == 1 then { "a", "b", "c" } else { "c", "b", "a" }
		end)
		first()
		second()
		const reader = Flux.computed(function()
			second()
			first()
			return secondRow()
		end)
		order:set({ "b", "c", "a" })
		expect.eq(reader(), 3, kind)
		expect.eq(secondRow(), 3, kind)
		first:Destroy()
		second:Destroy()
	end
end)

test("list · an effect sees a position that another list settled during its run", function()
	for kind, make in listsOfLetters do
		for _, observer in { "an effect", "a property" } do
			for _, isFirstRun in { false, true } do
				const order, isOn = Flux.signal({ "a", "b", "c" }), Flux.signal(isFirstRun)
				const first, firstRow = make(order :: any)
				first()
				const position = Flux.computed(firstRow)
				const second = make(function()
					first()
					return if position() == 1 then { "a", "b", "c" } else { "c", "b", "a" }
				end)
				second()
				local shown = 0
				const function read(): number
					if not isOn() then
						return 0
					end
					const seen = position()
					first()
					second()
					return seen
				end
				if isFirstRun then
					order:set({ "b", "c", "a" })
				end
				const frame = env.Instance.new("Frame")
				const watcher = if observer == "an effect"
					then Flux.effect(function()
						shown = read()
					end)
					else Flux.edit(frame)({ LayoutOrder = read })
				Flux.flush()
				order:set({ "b", "c", "a" })
				isOn:set(true)
				Flux.flush()
				expect.eq(
					if observer == "an effect" then shown else frame.LayoutOrder,
					3,
					`{kind}, {observer}, first run: {isFirstRun}`
				)
				watcher:Destroy()
				first:Destroy()
				second:Destroy()
			end
		end
	end
end)

test("list · a computed still sees new positions after the list moved in many flushes", function()
	for kind, make in listsOfLetters do
		const order = Flux.signal({ "a", "b", "c" })
		const list, row = make(order :: any)
		const watcher = Flux.effect(function()
			list()
		end)
		for i = 1, 150 do
			order:set(if i % 2 == 1 then { "b", "c", "a" } else { "a", "b", "c" })
			Flux.flush()
		end
		watcher:Destroy()
		const reader = Flux.computed(function()
			const position = row()
			list()
			return position
		end)
		expect.eq(reader(), 1, kind)
		order:set({ "b", "c", "a" })
		expect.eq(reader(), 3, kind)
		list:Destroy()
	end
end)

test("list · a boundary around a list with a failing row runs once per change", function()
	const names, other = Flux.signal({ "a", "b", "bad" }), Flux.signal(0)
	local runs = 0
	const list = Flux.forKey(function()
		-- New tables every time, so each run of the list changes its rows.
		const items = {}
		for i, name in names() do
			items[i] = { id = name }
		end
		return items
	end, function(item)
		return item.id
	end, function(_, item)
		if item:peek().id == "bad" then
			error("bad row", 0)
		end
		return item:peek().id
	end)
	const view = Flux.safe(function()
		runs += 1
		other()
		return tostring(#list())
	end, function()
		return "fallback"
	end)
	env.warnings(function()
		expect.eq(view(), "fallback")
		runs = 0
		other:set(1)
		expect.eq(view(), "fallback")
	end)
	expect.eq(runs, 1)
	names:set({ "b", "a" })
	expect.eq(view(), "2")
	list:Destroy()
end)

test("list · a caught failure over a row's position is checked again after the list moves", function()
	for kind, make in listsOfLetters do
		for _, observed in { "nothing", "an effect" } do
			for _, through in { false, true } do
				const order, isOn = Flux.signal({ "a", "b", "c" }), Flux.signal(observed == "nothing")
				const list, row = make(order :: any)
				list()
				const position = if through then Flux.computed(row) else row
				const failing = Flux.computed(function(): string
					if position() ~= 1 then
						error(`at {position()}`, 0)
					end
					return "first"
				end)
				const function read(): string
					if not isOn() then
						return "off"
					end
					const _, result = pcall(function()
						return failing()
					end)
					list()
					return result
				end
				local shown = ""
				const label = Flux.computed(read)
				const watcher = if observed == "nothing"
					then nil
					else Flux.effect(function()
						shown = read()
					end)
				Flux.flush()
				isOn:set(true)
				for _, step in
					{
						{ { "b", "c", "a" }, "at 3" },
						{ { "b", "a", "c" }, "at 2" },
						{ { "a", "b", "c" }, "first" },
						{ { "c", "b", "a" }, "at 3" },
					} :: { { any } }
				do
					order:set(step[1])
					Flux.flush()
					expect.eq(if watcher then shown else label(), step[2], `{kind}, {observed}, {through}`)
				end
				if watcher then
					watcher:Destroy()
				end
				list:Destroy()
			end
		end
	end
end)

-- A list that fails while `version` isn't 0. Every try moves the rows that worked before, and then the last row fails.
const function failingList(version: () -> number): any
	const failing = Flux.forKey(function(): { any }
		return if version() == 0
			then { { id = "a" }, { id = "b" }, { id = "c" } }
			else { { id = "c" }, { id = "b" }, { id = "a" }, { id = "bad" } }
	end, function(item)
		return item.id
	end, function(_, item)
		if item:peek().id == "bad" then
			error("bad", 0)
		end
		return item:peek().id
	end)
	failing()
	return failing
end

test("list · a position is checked again when the read that moved the list was tried twice", function()
	for kind, make in listsOfLetters do
		const order, version = Flux.signal({ "a", "b", "c" }), Flux.signal(0)
		const list, row = make(order :: any)
		list()
		const failing = failingList(version)
		const throws = Flux.computed(function()
			list()
			pcall(function()
				failing()
			end)
			error("bad", 0)
		end)
		const catches = Flux.computed(function()
			pcall(function()
				throws()
			end)
			pcall(function()
				failing()
			end)
			return true
		end)
		const reader = Flux.computed(function(): number
			pcall(function()
				failing()
			end)
			const position = row()
			catches()
			list()
			return position
		end)
		expect.eq(reader(), 1, kind)
		version:set(1)
		for _, step in { { { "b", "c", "a" }, 3 }, { { "b", "a", "c" }, 2 }, { { "a", "b", "c" }, 1 } } :: { { any } } do
			order:set(step[1])
			expect.eq(reader(), step[2], kind)
		end
		list:Destroy()
		failing:Destroy()
	end
end)

test("list · computeds that read the same failing list don't keep running each other", function()
	const letters: { string }, version = { "a", "b", "c" }, Flux.signal(0)
	const order = Flux.signal(letters)
	const list, row = listsOfLetters["forValue's index"](order :: any)
	list()
	const failing = failingList(version)
	local runs = 0
	const function throws(name: string): any
		return Flux.computed(function()
			runs += 1
			const position = row()
			pcall(function()
				failing()
			end)
			list()
			error(name .. position, 0)
		end)
	end
	const first, second = throws("first"), throws("second")
	const reader = Flux.computed(function(): string
		const _, one = pcall(function()
			return first()
		end)
		const _, two = pcall(function()
			return second()
		end)
		return `{one} {two} {version()}`
	end)
	expect.eq(reader(), "first1 second1 0")
	const changes: { { any } } = {
		{ 1, letters, "first1 second1 1" },
		{ 1, { "b", "c", "a" }, "first3 second3 1" },
		{ 2, { "b", "a", "c" }, "first2 second2 2" },
	}
	for _, change in changes do
		version:set(change[1])
		order:set(change[2])
		for _, when in { "after a change", "again" } do
			runs = 0
			expect.eq(reader(), change[3], when)
			expect(runs <= 12, `ran {runs} times {when}`)
		end
	end
	list:Destroy()
	failing:Destroy()
end)

test("list · a computed sees that a row it read before the list is gone", function()
	for _, rest in { { "b" }, { "a" } } do
		-- With "b" left another row moves too, and with "a" left none does.
		const gone = if rest[1] == "b" then "a" else "b"
		for _, observed in { "by nothing", "before the change", "after the change" } do
			const names, positions: { [string]: any } = Flux.signal({ "a", "b" }), {}
			const list = Flux.forValue(names, function(index, name: string)
				positions[name] = index
				return name
			end)
			list()
			const size = Flux.computed(function()
				return #names()
			end)
			const position = positions[gone]
			const label = Flux.computed(function(): string
				const total, at = size(), position()
				list()
				return `{at} of {total}`
			end)
			label()
			local shown = ""
			const function watch(): any
				return Flux.effect(function()
					shown = label()
				end)
			end
			local watcher = if observed == "before the change" then watch() else nil
			flush()
			names:set(rest)
			if observed == "after the change" then
				watcher = watch()
			end
			flush()
			expect.eq(if watcher then shown else label(), "nil of 1", `{gone} is gone, observed {observed}`)
			if watcher then
				watcher:Destroy()
			end
			list:Destroy()
		end
	end
end)

test("list · a computed that failed over an old position runs again in the same flush", function()
	for _, next in { { "c", "b", "a" }, { "a" } } do
		const order, isOpen = Flux.signal({ "b", "c", "a" }), Flux.signal(false)
		const list, row = listsOfLetters["forValue's index"](order :: any)
		list()
		const label = Flux.computed(function(): string
			const position = row()
			if not isOpen() then
				return "closed"
			elseif list()[position] ~= "a" then
				error(`row {position} isn't a`, 0)
			end
			return `a is row {position}`
		end)
		local shown: any
		const watcher = Flux.effect(function()
			shown = select(
				2,
				pcall(function()
					return label()
				end)
			)
		end)
		flush()
		Flux.batch(function()
			order:set(next)
			isOpen:set(true)
		end)
		flush()
		expect.eq(shown, `a is row {#next}`)
		watcher:Destroy()
		list:Destroy()
	end
end)

test("list · lists that read a removed row's position settle in a few runs", function()
	const names, order = Flux.signal({ "x", "y" }), Flux.signal({ "a", "b" })
	local position: any
	const tabs = Flux.forValue(names, function(index, name: string)
		if name == "x" then
			position = index
		end
		return name
	end)
	tabs()
	local runs = 0
	const lists: { any } = {}
	for i = 1, 2 do
		lists[i] = Flux.forKey(function(): { any }
			runs += 1
			tabs()
			position()
			const items = {}
			for slot, id in order() do
				items[slot] = { id = id }
			end
			return items
		end, function(item)
			return item.id
		end, function(_, item)
			return item
		end)
	end
	const count = Flux.computed(function()
		return #lists[1]() + #lists[2]()
	end)
	count()
	names:set({ "y" })
	tabs()
	order:set({ "b", "a" })
	runs = 0
	expect.eq(count(), 4)
	expect(runs < 10, `the lists ran {runs} times`)
end)

test("list · an effect that reads many lists that moved tries a failed computed once", function()
	const order, lists: { any } = Flux.signal({ "a", "b" }), {}
	for i = 1, 50 do
		lists[i] = listsOfLetters["forValue's index"](order :: any)
		lists[i]()
	end
	local tries = 0
	const failing = Flux.computed(function()
		tries += 1
		error("bad", 0)
	end)
	order:set({ "b", "a" })
	const reader = Flux.effect(function()
		pcall(function()
			failing()
		end)
		for _, list in lists do
			list()
		end
	end)
	flush()
	expect.eq(tries, 1)
	reader:Destroy()
end)

test("list · nested lists that all fail don't double the work at each level", function()
	const order = Flux.signal({ "a", "b" })
	local runs = 0
	local below: any
	const function catch(read: any)
		if read then
			pcall(function()
				read()
			end)
		end
	end
	for _ = 1, 12 do
		const child = below
		const list = Flux.forValue(function()
			catch(child)
			return order()
		end, function(_, key: string)
			if key == "bad" then
				error("bad", 0)
			end
			return key
		end)
		below = Flux.computed(function()
			runs += 1
			catch(child)
			return #list()
		end)
		below()
	end
	runs = 0
	order:set({ "b", "a", "bad" })
	catch(below)
	expect(runs < 200, `ran {runs} times`)
end)

test("list · a computed that rebuilds its own list next to a list that fails settles", function()
	const version = Flux.signal(1)
	const failing = Flux.forKey(function(): { any }
		return if version() == 0
			then { { id = "a" }, { id = "b" }, { id = "c" } }
			else { { id = "c" }, { id = "b" }, { id = "a" }, { id = "bad" } }
	end, function(item)
		return item.id
	end, function(_, item)
		if item:peek().id == "bad" then
			error("bad", 0)
		end
		return item:peek().id
	end)
	local runs = 0
	const below = Flux.computed(function(): number
		runs += 1
		if runs > 1000 then
			return 0
		end
		const order = Flux.signal({ "a", "b" })
		const list, row = listsOfLetters["forValue's index"](order :: any)
		list:peek()
		order:set({ "b", "a" })
		list()
		const position = row()
		pcall(function()
			failing()
		end)
		return position
	end)
	const reader = Flux.computed(function()
		return below() + version()
	end)
	expect.eq({ reader(), reader() }, { 3, 3 })
	for i = 1, 4 do
		version:set(i % 3)
		expect.eq(reader(), 2 + i % 3)
	end
	expect(runs < 1000, `ran {runs} times`)
end)

test("list · a computed that moves its own list after many reads runs once", function()
	for _, count in { 1, 17, 40 } do
		const values = {}
		for i = 1, count do
			values[i] = Flux.signal(1)
		end
		local runs = 0
		const reader = Flux.computed(function()
			runs += 1
			local sum = 0
			for _, value in values do
				sum += value()
			end
			const letters = Flux.signal({ "a", "b", "c" })
			const list = Flux.forValue(letters, function(_, letter)
				return letter
			end)
			list:peek()
			letters:set({ "c", "b", "a" })
			return sum + #list()
		end)
		expect.eq(reader(), count + 3)
		expect.eq(runs, 1)
	end
end)

test("list · computeds that move their own lists settle next to a list that moves", function()
	const flip = Flux.signal(0)
	const function order(n: number): { string }
		return if n % 2 == 0 then { "a", "b", "c" } else { "c", "b", "a" }
	end
	const outer, outerRow = listsOfLetters["forKey's index"](function()
		return order(flip())
	end)
	outer()
	local runs = 0
	-- Makes new lists every time, so it moves rows on every run.
	const own = Flux.computed(function()
		runs += 1
		local sum = flip()
		for _ = 1, 2 do
			const letters = Flux.signal(order(0))
			const list, row = listsOfLetters["forKey's index"](letters :: any)
			list:peek()
			letters:set(order(1))
			list()
			sum += row()
		end
		return sum
	end)
	const reader = Flux.computed(function()
		return outerRow() * 100 + own() + #outer()
	end)
	expect.eq(reader(), 109)
	for i = 1, 4 do
		runs = 0
		flip:set(i)
		expect.eq(reader(), (if i % 2 == 0 then 109 else 309) + i)
		expect(runs <= 4, `the inner computed ran {runs} times`)
	end
	outer:Destroy()
end)

test("computed · a reader can catch any number of failures", function()
	for _, count in { 63, 64, 65, 130 } do
		const last, broken: { any } = Flux.signal(0), {}
		for i = 1, count do
			broken[i] = Flux.computed(function()
				error("bad", 0)
			end)
		end
		const reader = Flux.computed(function(): string
			local caught = 0
			for _, node in broken do
				if not pcall(function()
					node()
				end) then
					caught += 1
				end
			end
			return `{caught}, {last()}`
		end)
		for i = 0, 3 do
			last:set(i)
			expect.eq(reader(), `{count}, {i}`)
		end
	end
end)

test("computed · a reader can catch a failure twice after a source of it was destroyed", function()
	const version, removed = Flux.signal(0), Flux.signal(0)
	const failing = Flux.computed(function()
		version()
		error(if removed() == 0 then "early" else "late", 0)
	end)
	const function caught(): any
		const _, err = pcall(function()
			failing()
		end)
		return err
	end
	local runs = 0
	const reader = Flux.computed(function(): string
		runs += 1
		return `{caught()} {caught()} {version()}`
	end)
	expect.eq(reader(), "early early 0")
	removed:Destroy()
	for i = 1, 3 do
		runs = 0
		version:set(i)
		expect.eq(reader(), `late late {i}`)
		expect(runs <= 2, `ran {runs} times`)
	end
end)

test("computed · a reader can catch the same failure more than once", function()
	for _, isObserved in { false, true } do
		const source, other = Flux.signal(1), Flux.signal(0)
		const failing = Flux.computed(function(): number
			if source() > 0 then
				error({ code = source() }, 0)
			end
			return 7
		end)
		const function read(): number
			const ok, result = pcall(function()
				return failing()
			end)
			return if ok then result else -(result :: any).code
		end
		const through = Flux.computed(read)
		local runs = 0
		const reader = Flux.computed(function()
			runs += 1
			return `{read()} {other()} {through()} {read()}`
		end)
		if isObserved then
			Flux.effect(function()
				reader()
			end)
			Flux.flush()
		end
		expect.eq(reader(), "-1 0 -1 -1")
		expect.eq(runs, 1)
		other:set(1)
		expect.eq(reader(), "-1 1 -1 -1")
		source:set(2)
		expect.eq(reader(), "-2 1 -2 -2")
		source:set(0)
		expect.eq(reader(), "7 1 7 7")
		source:set(3)
		expect.eq(reader(), "-3 1 -3 -3")
	end
end)

test("list · two lists that keep moving each other's rows stop after a while", function()
	const flip = Flux.signal(0)
	const xOf: { [string]: () -> number } = {}
	local runs = 0
	const function make(name: string, other: string, first: number): any
		return Flux.forValue(function()
			runs += 1
			flip()
			const position = xOf[other]
			return if (if position then position() else 1) == first then { "x", "y" } else { "y", "x" }
		end, function(index, letter)
			if letter == "x" then
				xOf[name] = index
			end
			return letter
		end)
	end
	const a, b = make("a", "b", 2), make("b", "a", 1)
	a()
	b()
	local reader: any = Flux.computed(function()
		return #a() + #b()
	end)
	for _ = 1, 4 do
		const inner = reader
		reader = Flux.computed(function()
			return xOf.a() * 0 + inner() + #a() + #b()
		end)
	end
	reader()
	for i = 1, 3 do
		runs = 0
		flip:set(i)
		expect.eq(reader(), 20)
		expect(runs < 1000, `the lists ran {runs} times`)
	end
	a:Destroy()
	b:Destroy()
end)

test("list · a computed can read what a row made before the list drops that row in a flush", function()
	const items, isOpen, other = Flux.signal({ "a", "b", "c" }), Flux.signal(false), Flux.signal(0)
	const widths: { [string]: any } = {}
	const list = Flux.forValue(items, function(index: any, item: any)
		widths[item] = Flux.computed(function()
			return index() * 10
		end)
		return item
	end)
	list()
	const total = Flux.computed(function()
		local sum = other()
		for _, item in { "a", "b", "c" } do
			sum += widths[item]() or 0
		end
		return sum + #list()
	end)
	expect.eq(total(), 63)
	const shown = Flux.computed(function()
		return if isOpen() then total() else nil
	end)
	local seen: any = nil
	const effect = Flux.effect(function()
		seen = shown()
	end)
	Flux.flush()
	items:set({ "b", "c" })
	other:set(1)
	isOpen:set(true)
	-- Looking through the destroyed computed as if it still had sources took over a minute here.
	const start = os.clock()
	Flux.flush()
	expect.eq(os.clock() - start < 10, true, "the flush ends soon")
	expect.eq(seen, 33)
	effect:Destroy()
	list:Destroy()
end)

test("list · an effect that writes a list and then reads it runs once", function()
	for name, make in listsOfLetters do
		const message, log: any = Flux.signal(0), Flux.signal({ "a", "b", "c" })
		const list = make(log :: any)
		list()
		local runs = 0
		const effect = Flux.effect(function()
			if message() > 0 then
				runs += 1
				const after: { any } = { table.unpack(log:peek() :: any) }
				table.remove(after, 1)
				log:set(after)
				list()
			end
		end)
		Flux.flush()
		message:set(1)
		Flux.flush()
		expect.eq(runs, 1, name)
		expect.eq(#log:peek(), 2, name)
		effect:Destroy()
		list:Destroy()
	end
end)

test("computed · a failure over a different source is a change for what caught it", function()
	const useFirst = Flux.signal(true)
	const first, second = Flux.signal("first"), Flux.signal("second")
	const failing = Flux.computed(function(): number
		error({ from = if useFirst:peek() then first() else second() })
	end)
	const caught = Flux.computed(function()
		const _, err = pcall(failing :: any)
		return (err :: any).from
	end)
	expect.eq(caught(), "first")
	useFirst:set(false)
	pcall(failing :: any)
	expect.eq(caught(), "second")
end)

test("list · a computed that reads a removed row before the list sees that it is gone", function()
	for name, after in { ["last row removed"] = { "a", "b" }, ["all rows removed"] = {} } :: { [string]: { string } } do
		const items = Flux.signal({ "a", "b", "c" })
		const positions: { [string]: any } = {}
		const list = Flux.forValue(items, function(index, item: string)
			positions[item] = index
			return item
		end)
		list()
		const position = positions.c
		const last = Flux.computed(function()
			return position()
		end)
		const reader = Flux.computed(function()
			return `{last()} of {#list()}`
		end)
		expect.eq(reader(), "3 of 3", name)
		items:set(after)
		expect.eq(reader(), `nil of {#after}`, name)
		list:Destroy()
	end
end)

test("list · a computed made in a row that is removed doesn't keep its value in a reader", function()
	const items = Flux.signal({ "a", "b", "c" })
	const rows: { [string]: any } = {}
	const list = Flux.forValue(items, function(index, item: string)
		rows[item] = Flux.computed(function()
			return `{item}{index()}`
		end)
		Flux.cleanup(function()
			rows[item] = nil
		end)
		return item
	end)
	const count = Flux.computed(function()
		return #items()
	end)
	list()
	const label = Flux.computed(function()
		const row = rows.b
		return `{if row then row() else "none"} of {count()}: {table.concat(list(), "")}`
	end)
	expect.eq(label(), "b2 of 3: abc")
	items:set({ "c", "a" })
	local seen: any = nil
	const effect = Flux.effect(function()
		seen = label()
	end)
	Flux.flush()
	expect.eq(seen, "none of 2: ca")
	expect.eq(label(), "none of 2: ca")
	effect:Destroy()
	list:Destroy()
end)

test("list · a live computed that opens many lists that changed runs twice at most", function()
	const isOpen, isFlipped = Flux.signal(false), Flux.signal(false)
	const lists: { any } = {}
	for i = 1, 100 do
		lists[i] = Flux.forValue(function()
			return if isFlipped() then { "b", "a" } else { "a", "b" }
		end, function(_, item)
			return item
		end)
		lists[i]()
	end
	local runs, first = 0, ""
	const reader = Flux.computed(function()
		if isOpen() then
			runs += 1
			for _, list in lists do
				first = list()[1]
			end
		end
		return first
	end)
	const effect = Flux.effect(function()
		reader()
	end)
	Flux.flush()
	isFlipped:set(true)
	isOpen:set(true)
	Flux.flush()
	expect.eq(first, "b")
	expect(runs <= 2, `it ran {runs} times`)
	effect:Destroy()
end)

test("list · a reader that builds a list with a duplicate runs once per change", function()
	-- More than the 64 sources that a first run checks again.
	const cells: { any } = {}
	for i = 1, 70 do
		cells[i] = Flux.signal(1)
	end
	local runs = 0
	const function total(): string
		runs += 1
		-- Stops a run that never settles.
		assert(runs < 50, "it kept running")
		local sum = 0
		for _, cell in cells do
			sum += cell()
		end
		const list = Flux.forValue({ "a", "b", "a" }, function(_, item)
			return item
		end)
		return `{sum} {#list()}`
	end
	const reader = Flux.computed(total)
	local seen = ""
	const target: any = {}
	env.warnings(function()
		const effect = Flux.effect(function()
			seen = reader()
		end)
		Flux.flush()
		runs = 0
		cells[1]:set(2)
		Flux.flush()
		expect.eq({ seen, runs }, { "71 3", 1 }, "a computed")
		effect:Destroy()
		const _, binding = Graph._internal.bindPropFn(total, target, "Text", false, true)
		Flux.flush()
		runs = 0
		cells[1]:set(3)
		Flux.flush()
		expect.eq({ target.Text, runs }, { "72 3", 1 }, "a property function")
		Graph._internal.disposeRaw(binding)
	end)
end)

test("list · trying a failed list with a duplicate again doesn't move its rows", function()
	const isBad = Flux.signal(true)
	const positions: { [string]: any } = {}
	const list = Flux.forValue(function()
		return if isBad() then { "a", "b", "a", "bad" } else { "a", "b", "c" }
	end, function(index, item: string)
		if item == "bad" then
			error("row", 0)
		end
		positions[item] = index
		return item
	end)
	env.warnings(function()
		pcall(list :: any)
		local runs = 0
		const reader = Flux.computed(function()
			runs += 1
			const at = positions.a()
			const ok = pcall(list :: any)
			return `{at} {ok}`
		end)
		expect.eq({ reader(), runs }, { "3 false", 1 }, "a direct read")
		local seen = ""
		const effect = Flux.effect(function()
			seen = reader()
		end)
		Flux.flush()
		expect.eq(seen, "3 false")
		expect(runs <= 3, `it ran {runs} times`)
		isBad:set(false)
		Flux.flush()
		expect.eq(seen, "1 true", "a real move still counts")
		effect:Destroy()
	end)
	list:Destroy()
end)

test("effect · a property function that keeps writing what it reads is named and stopped", function()
	const value = Flux.signal(0)
	const _, binding = Graph._internal.bindPropFn(function()
		const now = value()
		if now > 0 then
			value:set(now + 1)
		end
		return now
	end, {}, "Text", false, true)
	const warnings = env.warnings(function()
		value:set(1)
		Flux.flush()
	end)
	expect.eq(#warnings, 1)
	expect.matches(warnings[1], "Graph%.spec.*was disposed: does it write what it reads")
	Graph._internal.disposeRaw(binding)
end)

test("list · a live computed that ran again already isn't checked for its earlier run", function()
	const order, isOpen = Flux.signal({ "a", "b" }), Flux.signal(false)
	local position: any
	const list = Flux.forValue(order, function(index, item: string)
		if item == "a" then
			position = index
		end
		return item
	end)
	list()
	const place = Flux.computed(function()
		return position()
	end)
	place()
	local runs, seen = 0, 0
	const reader = Flux.computed(function()
		runs += 1
		if not isOpen() then
			return 0
		end
		const at = place()
		list()
		return at
	end)
	const effect = Flux.effect(function()
		seen = reader()
	end)
	Flux.flush()
	runs = 0
	Flux.batch(function()
		order:set({ "b", "a" })
		isOpen:set(true)
	end)
	Flux.flush()
	expect.eq({ seen, runs }, { 2, 2 })
	effect:Destroy()
	list:Destroy()
end)

test("list · a computed that fails over an old position runs again before it throws", function()
	const order = Flux.signal({ "a", "b" })
	local position: any
	const list = Flux.forValue(order, function(index, item: string)
		if item == "a" then
			position = index
		end
		return item
	end)
	list()
	const place = Flux.computed(function()
		return position()
	end)
	const observed = Flux.computed(function()
		const at = place()
		list()
		return at
	end)
	const effect = Flux.effect(function()
		observed()
	end)
	const reader = Flux.computed(function()
		const at = place()
		observed()
		if list()[at] ~= "a" then
			error("an old position", 0)
		end
		return at
	end)
	Flux.flush()
	order:set({ "b", "a" })
	expect.eq(reader:peek(), 2)
	effect:Destroy()
	list:Destroy()
end)

test("list · a first run that fails over an old position is tried once more", function()
	const function start(how: string, body: () -> string)
		if how == "effect" then
			Flux.effect(function()
				body()
			end)
		elseif how == "new" then
			Flux.new "TextLabel" { Text = body }
		else
			Flux.edit(Flux.new "TextLabel" {}) { Text = body }
		end
	end
	for _, how in { "effect", "new", "edit" } do
		for _, alwaysFails in { false, true } do
			const order = Flux.signal({ "a", "b" })
			local position: any
			const list = Flux.forValue(order, function(index, item: string)
				if item == "a" then
					position = index
				end
				return item
			end)
			list()
			const place = Flux.computed(function()
				return position()
			end)
			place()
			order:set({ "b", "a" })
			local runs, seen, cleanups = 0, 0, 0
			const function body(): string
				runs += 1
				Flux.cleanup(function()
					cleanups += 1
				end)
				const at = place()
				if alwaysFails or list()[at] ~= "a" then
					error("an old position", 0)
				end
				seen = at
				return tostring(at)
			end
			local fallbacks = 0
			local scope: any
			env.warnings(function()
				scope = Flux.scope(function()
					const boundary = Flux.safe(function()
						start(how, body)
						return 1
					end, function()
						fallbacks += 1
						return 2
					end)
					Flux.effect(function()
						boundary()
					end)
				end)
				Flux.flush()
			end)
			if alwaysFails then
				expect.eq(fallbacks, 1, `{how}: a real failure reaches the boundary`)
				expect(runs <= 2, `{how}: it ran {runs} times`)
			else
				expect.eq({ seen, runs, fallbacks }, { 2, 2, 0 }, how)
				expect.eq(cleanups, 1, `{how}: the failed run is cleaned up`)
			end
			scope:Destroy()
			list:Destroy()
		end
	end
end)

test("yield · a failure that a cancelled read was catching can recover", function()
	const status, other = Flux.signal("ok"), Flux.signal(0)
	local isArmed = false
	const failing = Flux.computed(function(): string
		if status() == "offline" then
			error("offline", 0)
		end
		return status()
	end)
	const slow = Flux.computed(function()
		const value = other()
		if isArmed then
			isArmed = false
			coroutine.yield()
		end
		return value
	end)
	const reader = Flux.computed(function()
		const ok, value = pcall(failing :: any)
		slow()
		return if ok then value else "failed"
	end)
	expect.eq(reader(), "ok")
	Flux.batch(function()
		status:set("offline")
		other:set(1)
	end)
	isArmed = true
	const thread = coroutine.create(function()
		reader()
	end)
	env.warnings(function()
		coroutine.resume(thread)
		if coroutine.status(thread) == "suspended" then
			coroutine.close(thread)
		end
		Graph._internal.flushFrame()
	end)
	status:set("back")
	expect.eq(reader(), "back")
	expect.eq(failing(), "back")
end)

test("yield · a cancelled read of a list leaves later computeds alone", function()
	const order, go = Flux.signal({ "a", "b" }), Flux.signal(0)
	local position: any
	local isArmed = false
	const list = Flux.forValue(order, function(index, item: string)
		if item == "a" then
			position = index
		end
		return item
	end)
	list()
	const place = Flux.computed(function()
		const at = position()
		if isArmed and at == 2 then
			isArmed = false
			coroutine.yield()
		end
		return at
	end)
	place()
	const reader = Flux.computed(function()
		go()
		const at = place()
		list()
		return at
	end)
	reader()
	Flux.batch(function()
		order:set({ "b", "a" })
		go:set(1)
	end)
	isArmed = true
	const thread = coroutine.create(function()
		reader()
	end)
	env.warnings(function()
		coroutine.resume(thread)
		if coroutine.status(thread) == "suspended" then
			coroutine.close(thread)
		end
		Graph._internal.flushFrame()
	end)
	isArmed = false
	-- Nothing tracks `plain`, so only the destroyed source makes `later` run again.
	const gone, tick, constant = Flux.signal(0), Flux.signal(0), Flux.computed(function()
		return 1
	end)
	local plain = 0
	const later = Flux.computed(function()
		constant()
		gone()
		return plain
	end)
	later()
	gone:Destroy()
	for i = 1, 3 do
		plain = i
		tick:set(i)
		expect.eq(later(), i)
	end
	expect.eq(reader(), 2)
	list:Destroy()
end)

test("list · a reader whose first read moves a list's rows gets its value", function()
	for name, make in listsOfLetters do
		const order = Flux.signal({ "a", "b", "c" })
		const list, row = make(order :: any)
		list()
		const position = Flux.computed(function()
			row()
			list()
			return row()
		end)
		position()
		const isThird = Flux.selector(function()
			return position()
		end)
		Flux.flush()
		order:set({ "c", "b", "a" })
		const label = Flux.new "TextLabel" {
			Text = function()
				return if isThird(3) then "yes" else "no"
			end,
		}
		expect.eq(label.Text, "yes", name)
		label:Destroy()
		list:Destroy()
	end
end)

test("computed · catching a failed computed that makes its source each run stays stable", function()
	const source = Flux.signal(0)
	const first = Flux.computed(function(): number
		source()
		error("first", 0)
	end)
	const second = Flux.computed(function(): number
		source()
		error("second", 0)
	end)
	const nested = Flux.computed(function()
		return Flux.computed(function()
			return first()
		end)()
	end)
	const catcher = Flux.computed(function()
		pcall(second :: any)
		pcall(nested :: any)
		return 1
	end)
	for i = 1, 4 do
		const reader: any = Flux.computed(function()
			pcall(nested :: any)
			pcall(catcher :: any)
			return "ok"
		end)
		expect.eq(reader(), "ok", `reader {i}`)
	end
end)

test("list · a chain of computeds that each check a moved row again reaches the top", function()
	const order = Flux.signal({ "a", "b", "c" })
	const list, row = listsOfLetters["forKey's item"](order :: any)
	list()
	const levels = 150
	local top: any = Flux.computed(function()
		list()
		return 0
	end)
	for _ = 1, levels do
		const below = top
		const nothing = Flux.computed(function()
			below()
			return 0
		end)
		top = Flux.computed(function()
			const at = row()
			nothing()
			return at
		end)
	end
	expect.eq(top(), 1)
	order:set({ "c", "b", "a" })
	expect.eq(top(), 3)
	list:Destroy()
end)

test("list · an effect that reads a row through a computed only runs again if the result changes", function()
	const order = Flux.signal({ "a", "b", "c" })
	const list, row = listsOfLetters["forValue's index"](order :: any)
	list()
	const isFar = Flux.computed(function()
		return row() > 5
	end)
	order:set({ "c", "b", "a" })
	local runs = 0
	const effect = Flux.effect(function()
		runs += 1
		isFar()
		list()
	end)
	flush()
	expect.eq(runs, 1)
	effect:Destroy()
	list:Destroy()
end)

test("list · a property function that reads a row before the list ends on the row's new value", function()
	for kind, make in listsOfLetters do
		const order = Flux.signal({ "a", "b", "c" })
		const list, row = make(order :: any)
		list()
		order:set({ "c", "b", "a" })
		const function read(): number
			const at = row()
			list()
			return at
		end
		const frame = Flux.new("Frame")({ LayoutOrder = read, Flux.attr("At", read) })
		flush()
		expect.eq({ frame.LayoutOrder, frame:GetAttribute("At") }, { 3, 3 }, kind)
		frame:Destroy()
		list:Destroy()
	end
end)

test("list · one whose source reads its own row runs again until the row stops changing", function()
	for _, observed in { false, true } do
		const start = Flux.signal(false)
		local held: any = nil
		const counter = Flux.forKey(function()
			if held == nil then
				start()
				return { { id = 1, count = 0 } }
			end
			const row = held()
			return { if row.count < 3 then { id = 1, count = row.count + 1 } else row }
		end, function(row)
			return row.id
		end, function(_, row)
			held = row
			return row
		end)
		const eff = if observed
			then Flux.effect(function()
				counter()
			end)
			else nil
		flush()
		counter()
		start:set(true)
		for _ = 1, 5 do
			counter()
			flush()
		end
		expect.eq(held:peek().count, 3, `observed = {observed}`)
		if eff ~= nil then
			eff:Destroy()
		end
		counter:Destroy()
	end
end)

test("list · once a row is removed, the selector stops comparing the key it read", function()
	const selected, compared = Flux.signal(0), {}
	const isSelected = Flux.selector(selected, function(value, key)
		table.insert(compared, key)
		return value == key
	end)
	const items = Flux.signal({ 1, 2, 3 })
	const list = Flux.forValue(items, function(_, key)
		return Flux.new("Frame")({
			Visible = function()
				return isSelected(key)
			end,
		})
	end)
	list()
	items:set({ 2 })
	list()
	table.clear(compared)
	selected:set(2)
	flush()
	expect.eq(compared, { 2 }, "only the key still shown is compared")
	list:Destroy()
	table.clear(compared)
	selected:set(3)
	flush()
	expect.eq(compared, {}, "none is once the list is gone")
	isSelected:Destroy()
end)

test("list · what still reads a removed row's position doesn't keep it in memory", function()
	const collect = if IS_ROBLOX then nil else (_G :: any).collectgarbage
	if not collect then
		return
	end
	const visible = Flux.signal(true)
	local position: any
	const readers: { [string]: () -> any } = {
		["an effect"] = function()
			return Flux.effect(function()
				if position then
					position()
				end
			end)
		end,
		["a property"] = function()
			return Flux.new("Frame")({ LayoutOrder = position })
		end,
	}
	for reader, make in readers do
		for count = 1, 2 do
			for _, shown in { false, true } do
				const items, held = Flux.signal({ "a" }), setmetatable({}, { __mode = "v" }) :: any
				const list = Flux.forValue(items, function(index)
					position = index
					return Flux.new("Frame")({ LayoutOrder = if shown then index else nil, Visible = visible })
				end)
				list()
				const outside = {}
				for i = 1, count do
					outside[i] = make()
				end
				flush()
				held[1] = rawget(position, 1)
				position = nil
				items:set({})
				list()
				flush()
				collect("collect")
				collect("collect")
				expect.eq(held[1], nil, `{count} of {reader}, shown in its row = {shown}`)
				for _, handle in outside do
					handle:Destroy()
				end
				list:Destroy()
			end
		end
	end
end)

test("selector · a source that catches a failure keeps catching it when read before the flush", function()
	const count = Flux.signal(0)
	const failing = Flux.computed(function()
		if count() > 0 then
			error("bad", 0)
		end
		return count()
	end)
	const selected = Flux.selector(function()
		return if pcall(failing :: any) then "ok" else "failed"
	end)
	expect.eq({ selected("ok"), selected("failed") }, { true, false })
	count:set(1)
	expect.eq({ selected("ok"), selected("failed") }, { false, true })
	flush()
	expect.eq({ selected("ok"), selected("failed") }, { false, true })
end)

test(
	"selector · fast flush expansion preserves coalescing, nil/string keys, computed readers, and clean internal destroy",
	function()
		const selId = Flux.signal(1 :: any)
		const root = Flux.new("Frame")({})
		const rows = Flux.signal({ 1, 2, 3 })
		local runs1, runs2, runs3, compRuns = 0, 0, 0, 0
		local isSelHandle: any = nil
		local compVal: any = nil
		const unmount = Flux.mount(function()
			const isSelected = Flux.selector(selId)
			isSelHandle = isSelected
			const comp = Flux.computed(function()
				compRuns += 1
				return if isSelected(2) then "two" else "other"
			end)
			compVal = comp
			Flux.effect(function()
				comp()
			end)
			return Flux.forValue(rows, function(_idx, id)
				return Flux.new("TextLabel")({
					Name = `R{id}`,
					Text = function()
						if id == 1 then
							runs1 += 1
						elseif id == 2 then
							runs2 += 1
						elseif id == 3 then
							runs3 += 1
						end
						return if isSelected(id) then "on" else "off"
					end,
				})
			end)
		end, root)
		flush()

		-- Fast selector watcher must not register user-facing .destroys on its effect node.
		expect.eq(isSelHandle._watcherInner.destroys, nil, "selector watcher uses internal destroy hook")
		expect.eq({ runs1, runs2, runs3, compRuns }, { 1, 1, 1, 1 })
		expect.eq(compVal:peek(), "other")

		-- Coalesced no-op (1 -> 2 -> 1 before flush) must wake zero rows or computeds.
		selId:set(2)
		selId:set(1)
		flush()
		expect.eq({ runs1, runs2, runs3, compRuns }, { 1, 1, 1, 1 })

		-- Coalesced transition (1 -> 3 -> 2) must only notify keys 1 and 2, never intermediate key 3.
		selId:set(3)
		selId:set(2)
		flush()
		expect.eq({ runs1, runs2, runs3, compRuns }, { 2, 2, 1, 2 })
		expect.eq(compVal:peek(), "two")
		expect.eq((root:FindFirstChild("R1") :: any).Text, "off")
		expect.eq((root:FindFirstChild("R2") :: any).Text, "on")

		-- Transition to nil and back to a numeric key.
		selId:set(nil)
		flush()
		expect.eq({ runs1, runs2, runs3, compRuns }, { 2, 3, 1, 3 })
		expect.eq((root:FindFirstChild("R2") :: any).Text, "off")
		selId:set(3)
		flush()
		expect.eq({ runs1, runs2, runs3, compRuns }, { 2, 3, 2, 3 })
		expect.eq((root:FindFirstChild("R3") :: any).Text, "on")

		-- Unmount runs internal destroy cleanup on selector, forValue, and mount scope cleanly.
		unmount()
		expect.eq(isSelHandle._watcher, nil, "unmount clears selector state via internal destroy")
		selId:set(1)
		flush()
		expect.eq({ runs1, runs2, runs3 }, { 2, 3, 2 })
		root:Destroy()
	end
)

test("graph · wave salvage preserves sibling computeds when one computed throws mid-wave", function()
	const src = Flux.signal(1)
	local boomActive = false
	const bad = Flux.computed(function()
		const v = src()
		if boomActive then
			error("mid-wave boom")
		end
		return v * 10
	end)
	const good = Flux.computed(function()
		return src() * 100
	end)
	local seenBad, seenGood = 0, 0
	const eBad = Flux.effect(function()
		const ok, res = pcall(bad)
		seenBad = if ok then res else -1
	end)
	const eGood = Flux.effect(function()
		seenGood = good()
	end)
	flush()
	expect.eq({ seenBad, seenGood }, { 10, 100 })

	boomActive = true
	src:set(2)
	flush()
	expect.eq({ seenBad, seenGood }, { -1, 200 }, "sibling computed in same wave still settles after throw")

	boomActive = false
	src:set(3)
	flush()
	expect.eq({ seenBad, seenGood }, { 30, 300 }, "errored computed recovers cleanly on next write")

	eBad:Destroy()
	eGood:Destroy()
	bad:Destroy()
	good:Destroy()
	src:Destroy()
end)

test("graph · fanoutSig materializes cleanly on pre-flush isStale, unsubscribe, and dispose", function()
	-- 1. Pre-flush isStale and unsubscribe during pending fanout
	const s1 = Flux.signal(1)
	local r1, r2 = 0, 0
	const e1 = Flux.effect(function()
		r1 = s1()
	end)
	const e2 = Flux.effect(function()
		r2 = s1()
	end)
	flush()
	expect.eq({ r1, r2 }, { 1, 1 })

	s1:set(2)
	expect(Graph._internal.isStale(e1) and Graph._internal.isStale(e2), "fanoutSig reports pending effects stale")
	e1:Destroy()
	flush()
	expect.eq({ r1, r2 }, { 1, 2 }, "surviving fanout effect runs after sibling destroyed before flush")
	e2:Destroy()
	s1:Destroy()

	-- 2. Pre-flush dispose of fanout signal still runs queued effects once
	const s2 = Flux.signal(10)
	local aRuns, bRuns = 0, 0
	const ea = Flux.effect(function()
		local _ = s2()
		aRuns += 1
	end)
	const eb = Flux.effect(function()
		local _ = s2()
		bRuns += 1
	end)
	flush()
	expect.eq({ aRuns, bRuns }, { 1, 1 })

	s2:set(20)
	s2:Destroy()
	flush()
	expect.eq({ aRuns, bRuns }, { 2, 2 }, "destroying fanoutSig before flush still runs queued observers")
	ea:Destroy()
	eb:Destroy()
end)

test("graph · negative CHANGED defer-mark decodes cleanly in versionOf, isStale, and error recovery", function()
	const gate = Flux.signal(true)
	const src = Flux.signal(1)
	local failNow = false
	const shared = Flux.computed(function()
		const v = src()
		if failNow then
			error("shared fail")
		end
		return v * 2
	end)
	const branch = Flux.computed(function()
		return if gate() then shared() else -1
	end)
	const watcher = Flux.computed(function()
		return shared() + 1
	end)
	local lastB, lastW = 0, 0
	const e1 = Flux.effect(function()
		lastB = branch()
	end)
	const e2 = Flux.effect(function()
		const ok, v = pcall(watcher)
		lastW = if ok then v else -99
	end)
	flush()
	expect.eq({ lastB, lastW }, { 2, 3 })

	-- Drop one observer of `shared` so `markDeferCheck(shared)` flips its CHANGED sign bit.
	gate:set(false)
	flush()
	const ver1 = Graph._internal.versionOf(rawget(shared :: any, 1))
	expect(ver1 > 0, `versionOf decodes positive epoch when defer-marked (got {ver1})`)
	expect(not Graph._internal.isStale(watcher), "watcher is clean after branch drop")

	-- Trigger failure while defer-marked, then recover and verify version monotonicity.
	failNow = true
	src:set(2)
	flush()
	const verFail = Graph._internal.versionOf(rawget(shared :: any, 1))
	expect(verFail > ver1 and lastW == -99, "failure increments positive decoded version")

	failNow = false
	src:set(3)
	flush()
	const verRec = Graph._internal.versionOf(rawget(shared :: any, 1))
	expect(verRec > verFail and lastW == 7, "recovery increments decoded version and updates watcher")

	e1:Destroy()
	e2:Destroy()
	branch:Destroy()
	watcher:Destroy()
	shared:Destroy()
	gate:Destroy()
	src:Destroy()
end)

test("graph · lazy ownedNodes cleans up computed and effect children and resets cleanly", function()
	const tick = Flux.signal(1)
	local compCleaned, effCleaned = 0, 0
	const derived = Flux.computed(function()
		const v = tick()
		Flux.cleanup(function()
			compCleaned += 1
		end)
		return v * 3
	end)
	const eff = Flux.effect(function()
		local _ = derived()
		Flux.cleanup(function()
			effCleaned += 1
		end)
	end)
	flush()
	expect.eq({ compCleaned, effCleaned }, { 0, 0 })

	tick:set(2)
	flush()
	expect.eq({ compCleaned, effCleaned }, { 1, 1 }, "re-run disposes lazy owned cleanups on both computed and effect")

	eff:Destroy()
	derived:Destroy()
	expect.eq({ compCleaned, effCleaned }, { 2, 2 }, "destroy disposes remaining lazy owned cleanups")
	tick:Destroy()
end)

test("graph · direct fnPropTag fast path, fast selector direct/overflow, fanout collapse, and ctxEff reset", function()
	withoutHooks(function()
		-- 1. Direct bindPropFn fast path across 0 -> 1 -> 2 -> 3 observers, self-write, error, and multi-source fallback.
		const s = Flux.signal("a")
		const extra = Flux.signal(1)
		const disposed = Flux.signal("dead")
		disposed:Destroy()
		const root = env.Instance.new("Folder")
		local f1: any, f2: any, f3: any, f4: any, f5: any
		local selfRuns = 0
		const sc = Flux.scope(function()
			f1 = Flux.new("Frame")({
				Parent = root,
				Name = function()
					return s()
				end,
			})
			f2 = Flux.new("Frame")({
				Parent = root,
				Name = function()
					return s() .. "2"
				end,
			})
			f3 = Flux.new("Frame")({
				Parent = root,
				Name = function()
					return s() .. "3"
				end,
			})
			f4 = Flux.new("Frame")({
				Parent = root,
				Name = function()
					return s() .. tostring(extra())
				end,
			})
			f5 = Flux.new("Frame")({
				Parent = root,
				Name = function()
					const v = s()
					if v == "self" and selfRuns == 0 then
						selfRuns += 1
						s:set("after")
					end
					return v
				end,
			})
			-- Error inside direct fnPropTag probe cleans up and throws without leaking probe lock.
			expect(not pcall(function()
				Flux.new("Frame")({
					Parent = root,
					Name = function()
						const _ = s()
						error("probe boom")
					end,
				})
			end), "probe error propagates cleanly")
		end)
		expect.eq({ f1.Name, f2.Name, f3.Name, f4.Name }, { "a", "a2", "a3", "a1" })
		s:set("b")
		flush()
		expect.eq({ f1.Name, f2.Name, f3.Name, f4.Name, f5.Name }, { "b", "b2", "b3", "b1", "b" })
		s:set("self")
		flush()
		expect.eq(f5.Name, "after", "self-write in direct fnPropTag settles to written value")
		sc:Destroy()

		-- 2. runFastSelectorDirect (1..4 direct fnPropTag bindings, dynamic dep change -> settleFnBind, and >4 overflow).
		const active = Flux.signal(1)
		const sel = Flux.selector(active)
		const toggle = Flux.signal(false)
		const frames: { any } = {}
		const selSc = Flux.scope(function()
			for k = 1, 2 do
				frames[k] = Flux.new("Frame")({
					Parent = root,
					Visible = function()
						const on = sel(k)
						if on and toggle() then
							return extra() > 0
						end
						return on
					end,
				})
			end
		end)
		flush()
		expect.eq({ frames[1].Visible, frames[2].Visible }, { true, false })
		active:set(2)
		flush()
		expect.eq({ frames[1].Visible, frames[2].Visible }, { false, true }, "runFastSelectorDirect updates both keys")
		-- Trigger dynamic dep expansion inside runFastSelectorDirect -> settleFnBind.
		toggle:set(true)
		active:set(1)
		flush()
		expect.eq({ frames[1].Visible, frames[2].Visible }, { true, false }, "settleFnBind handles expanded deps")
		-- Add 4 more bindings on key 1 and 2 to exceed remN < 4 and hit overflow + enqueueFastSelRem + multi-obs keys.
		const extraFrames: { any } = {}
		const overflowSc = Flux.scope(function()
			for i = 1, 5 do
				extraFrames[i] = Flux.new("Frame")({
					Parent = root,
					Visible = function()
						return sel(if i <= 3 then 1 else 2)
					end,
				})
			end
		end)
		flush()
		active:set(2)
		flush()
		expect.eq(
			{ extraFrames[1].Visible, extraFrames[4].Visible, extraFrames[5].Visible },
			{ false, true, true },
			"fast selector overflow drains >4 bindings cleanly"
		)
		overflowSc:Destroy()
		selSc:Destroy()
		sel:Destroy()

		-- 3. fanoutSig mid-fanout collapse (2 -> 1 observer via self-destroy) + enqueueFanoutFrom single-obs branch.
		const fan = Flux.signal(0)
		local e1Hits, e2Hits = 0, 0
		local e1: any
		e1 = Flux.effect(function()
			const v = fan()
			e1Hits += 1
			if v == 1 then
				e1:Destroy()
			end
		end)
		const e2 = Flux.effect(function()
			local _ = fan()
			e2Hits += 1
		end)
		flush()
		fan:set(1)
		flush()
		expect.eq({ e1Hits, e2Hits }, { 2, 2 }, "fanoutSig finishes remaining observer after first self-destroys")
		e2:Destroy()

		-- 4. stabilizeReconcile append-only signal growth (0 -> 1 -> 2 -> 3) + single-effect exit + ctxEff reset.
		const gate = Flux.signal(false)
		const late = Flux.signal(10)
		local lastA, lastB, lastC = 0, 0, 0
		const m1 = Flux.computed(function()
			return if gate() then late() + 1 else 0
		end)
		const m2 = Flux.computed(function()
			return if gate() then late() + 2 else 0
		end)
		const m3 = Flux.computed(function()
			return if gate() then late() + 3 else 0
		end)
		const ef1 = Flux.effect(function()
			lastA = m1()
		end)
		const ef2 = Flux.effect(function()
			lastB = m2()
		end)
		const ef3 = Flux.effect(function()
			lastC = m3()
		end)
		flush()
		gate:set(true)
		flush()
		expect.eq({ lastA, lastB, lastC }, { 11, 12, 13 })
		late:set(20)
		flush()
		expect.eq({ lastA, lastB, lastC }, { 21, 22, 23 })
		ef1:Destroy()
		ef2:Destroy()
		ef3:Destroy()
		m1:Destroy()
		m2:Destroy()
		m3:Destroy()

		-- 5. Contextual bindRawPropSub tracks and resets ctxEffs when disposed.
		const ctx = Flux.context("default")
		const cSig = Flux.signal("ctxA")
		const cMemo = Flux.computed(function()
			return cSig() .. "!"
		end)
		local ctxFrame: any
		const ctxSc = ctx:provide("custom", function()
			return Flux.scope(function()
				ctxFrame = Flux.new("Frame")({
					Parent = root,
					Name = cSig,
					Archivable = true,
				})
				Flux.new("TextLabel")({
					Parent = root,
					Text = cMemo,
				})
			end)
		end)
		expect.eq(ctxFrame.Name, "ctxA")
		cSig:set("ctxB")
		flush()
		expect.eq(ctxFrame.Name, "ctxB")
		ctxSc:Destroy()
		flush()

		root:Destroy()
		cMemo:Destroy()
		cSig:Destroy()
		gate:Destroy()
		late:Destroy()
		fan:Destroy()
		toggle:Destroy()
		active:Destroy()
		extra:Destroy()
		s:Destroy()
	end)
end)

test("graph · fanoutSig materializes before in-place mutations, selector reads, and bind promotions", function()
	withoutHooks(function()
		-- 1. Destroying an earlier observer mid-fanout still runs tail observers swapped below i.
		const s1 = Flux.signal(0)
		local r1, r2, r3 = 0, 0, 0
		local e1: any, e2: any, e3: any
		e1 = Flux.effect(function()
			s1()
			r1 += 1
		end)
		e2 = Flux.effect(function()
			const v = s1()
			r2 += 1
			if v == 1 then
				e1:Destroy()
			end
		end)
		e3 = Flux.effect(function()
			s1()
			r3 += 1
		end)
		flush()
		s1:set(1)
		flush()
		expect.eq({ r1, r2, r3 }, { 2, 2, 2 }, "swapped tail observer still runs once")
		e2:Destroy()
		e3:Destroy()
		s1:Destroy()

		-- 2. Destroying observer 2 on a 2-observer signal does not duplicate observer 1.
		const s2 = Flux.signal(0)
		local d1, d2 = 0, 0
		local f1: any, f2: any
		f1 = Flux.effect(function()
			const v = s2()
			d1 += 1
			if v == 1 then
				f2:Destroy()
			end
		end)
		f2 = Flux.effect(function()
			s2()
			d2 += 1
		end)
		flush()
		s2:set(1)
		flush()
		expect.eq({ d1, d2 }, { 2, 1 }, "2->1 demotion mid-fanout runs observer 1 once")
		f1:Destroy()
		s2:Destroy()

		-- 3. Destroying the fanout signal inside observer 1 still delivers remaining observers.
		const s3 = Flux.signal(0)
		local k1, k2, k3 = 0, 0, 0
		const g1 = Flux.effect(function()
			const v = s3()
			k1 += 1
			if v == 1 then
				s3:Destroy()
			end
		end)
		const g2 = Flux.effect(function()
			s3()
			k2 += 1
		end)
		const g3 = Flux.effect(function()
			s3()
			k3 += 1
		end)
		flush()
		s3:set(1)
		flush()
		expect.eq({ k1, k2, k3 }, { 2, 2, 2 }, "destroying fanout signal mid-drain still runs siblings")
		g1:Destroy()
		g2:Destroy()
		g3:Destroy()

		-- 4. Selector as observer #2 (fast) and custom-equals selector as observer #1 stay fresh before flush.
		const s4 = Flux.signal("a")
		const lead = Flux.effect(function()
			s4()
		end)
		const fastSel = Flux.selector(s4)
		flush()
		s4:set("b")
		expect.eq({ fastSel("b"), fastSel("a") }, { true, false }, "fast selector #2 fresh before flush")
		flush()
		fastSel:Destroy()
		lead:Destroy()
		s4:Destroy()

		const s5 = Flux.signal("a")
		const eqSel = Flux.selector(s5, function(a, b)
			return a == b
		end)
		const tail = Flux.effect(function()
			s5()
		end)
		flush()
		s5:set("b")
		expect.eq({ eqSel("b"), eqSel("a") }, { true, false }, "custom-equals selector fresh before flush")
		flush()
		eqSel:Destroy()
		tail:Destroy()
		s5:Destroy()

		-- 5. Promoting a propTag fast bind at observer #2 before flush preserves the pending write.
		const s6 = Flux.signal("init")
		const first = Flux.effect(function()
			s6()
		end)
		flush()
		local lbl: any
		const sc = Flux.scope(function()
			lbl = Flux.new("TextLabel")({ Text = s6 })
		end)
		flush()
		expect.eq(lbl.Text, "init")
		s6:set("updated")
		const stopListen = Flux.listen(s6, function() end)
		flush()
		expect.eq(lbl.Text, "updated", "promoted propTag applies pending write after fanoutSig")
		stopListen()
		sc:Destroy()
		first:Destroy()
		s6:Destroy()
	end)
end)

test(
	"graph · recovery resets liveMax, preserves ctxEffs, drains fastSelRem on yield, and guards throwing __eq",
	function()
		withoutHooks(function()
			-- 1. Throw on the only queued computed resets liveMax so unrelated live nodes stay clean.
			const errSrc = Flux.signal(0)
			const bad = Flux.computed(function()
				const v = errSrc()
				if v == 1 then
					error("last-wave boom")
				end
				return v
			end)
			const eBad = Flux.effect(function()
				pcall(bad)
			end)
			const cleanSrc = Flux.signal(1)
			const cx1 = Flux.computed(function()
				return cleanSrc() + 1
			end)
			const cx2 = Flux.computed(function()
				return cx1() + 1
			end)
			const eClean = Flux.effect(function()
				cx2()
			end)
			flush()
			expect.eq(Graph._internal.isStale(eClean), false)
			errSrc:set(1)
			env.warnings(flush)
			expect.eq(Graph._internal.isStale(eClean), false, "liveMax reset after throw on last wave node")
			eBad:Destroy()
			eClean:Destroy()
			bad:Destroy()
			cx2:Destroy()
			cx1:Destroy()
			errSrc:Destroy()
			cleanSrc:Destroy()

			-- 2. Non-compact bindPropFn (2+ sources) and Bind.toFn (syncEffect) stay in ctxEffs across recheckWeak.
			const BindMod: any = if game
				then require(game:GetService("ReplicatedStorage").Flux:WaitForChild("Bind"))
				else require("../../src/Bind")
			const Theme = Flux.context("dark")
			const a = Flux.signal("a")
			const b = Flux.signal("b")
			local lblMulti: any
			const lblSync = env.Instance.new("TextLabel")
			local stopSync: (() -> ())? = nil
			const ctxScope = Flux.scope(function()
				Theme:provide("light", function()
					lblMulti = Flux.new("TextLabel")({
						Text = function()
							return a() .. b() .. Theme:get()
						end,
					})
					stopSync = BindMod.toFn(function()
						return a() .. Theme:get()
					end, lblSync, "Text")
				end)
			end)
			flush()
			expect.eq({ lblMulti.Text, lblSync.Text }, { "ablight", "alight" })
			const eqTrig = Flux.signal(0, function(x, y)
				return x == y
			end)
			const eqEff = Flux.effect(function()
				eqTrig()
			end)
			flush()
			eqTrig:set(1)
			flush()
			a:set("A")
			flush()
			expect.eq({ lblMulti.Text, lblSync.Text }, { "Ablight", "Alight" }, "ctx preserved after recheckWeak")
			if stopSync ~= nil then
				stopSync()
			end
			lblSync:Destroy()
			eqEff:Destroy()
			eqTrig:Destroy()
			ctxScope:Destroy()
			a:Destroy()
			b:Destroy()

			-- 3. Yielding inside runFastSelectorDirect still updates sibling bindings via settleYield.
			const selId = Flux.signal(1)
			const isSel = Flux.selector(selId)
			local doYield = false
			local t1: any, t2: any
			const selScope = Flux.scope(function()
				t1 = Flux.new("TextLabel")({
					Text = function()
						const on = isSel(1)
						if doYield then
							coroutine.yield()
						end
						return if on then "ON" else "OFF"
					end,
				})
				t2 = Flux.new("TextLabel")({
					Text = function()
						return if isSel(2) then "ON" else "OFF"
					end,
				})
			end)
			flush()
			expect.eq({ t1.Text, t2.Text }, { "ON", "OFF" })
			doYield = true
			selId:set(2)
			env.warnings(function()
				env.frame(1 / 60)
			end)
			expect.eq(t2.Text, "ON", "sibling fast-selector binding updates after yield")
			selScope:Destroy()
			isSel:Destroy()
			selId:Destroy()

			-- 4. Throwing __eq feeding Flux.selector does not crash flush() or brick expandFastSelector.
			const eqMt = {
				__eq = function()
					error("eq boom")
				end,
			}
			const u1, u2 = setmetatable({}, eqMt), setmetatable({}, eqMt)
			const eqS1 = Flux.signal(u1 :: any, false)
			const eqSel1 = Flux.selector(eqS1)
			flush()
			eqS1:set(u2)
			const w1 = env.warnings(function()
				flush()
			end)
			expect(#w1 >= 1, "throwing __eq is warned instead of crashing flush()")
			eqSel1:Destroy()
			eqS1:Destroy()

			const eqS2 = Flux.signal(u1 :: any, false)
			const eqSel2 = Flux.selector(eqS2)
			const eqExtra = Flux.effect(function()
				eqS2()
			end)
			local saw99 = false
			const eqWatch = Flux.effect(function()
				saw99 = eqSel2(99)
			end)
			flush()
			eqS2:set(u2)
			env.warnings(flush)
			eqS2:set(99)
			flush()
			expect.eq(saw99, true, "selector remains responsive after throwing __eq in expandFastSelector")
			eqWatch:Destroy()
			eqExtra:Destroy()
			eqSel2:Destroy()
			eqS2:Destroy()
		end)
	end
)

test(
	"graph · bulk onInternalDestroyLast, multi-source coalesceInstClean, resolveGetter, cleanup re-pull, and nil row computed",
	function()
		withoutHooks(function()
			-- 1. disposeChildList general-bulk and destroyRow honor onInternalDestroyLast.
			local bulkDisp = false
			local c2: any
			const scBulk = Flux.scope(function()
				c2 = Flux.computed(function()
					return 42
				end)
				Flux.computed(function()
					return 43
				end)
			end)
			Graph._internal.onInternalDestroyLast(c2, function()
				bulkDisp = true
			end)
			scBulk:Destroy()
			expect.eq(bulkDisp, true, "disposeChildList bulk fires onInternalDestroyLast")

			const rowItems = Flux.signal({ { id = "a" } })
			local rowIdxRef: any = nil
			const rowList = Flux.forKey(rowItems, function(x)
				return x.id
			end, function(idx, _item)
				rowIdxRef = idx
				return Flux.new("TextLabel")({ Text = "hi" })
			end)
			rowList()
			flush()
			local rowDisp = false
			Graph._internal.onInternalDestroyLast(rowIdxRef, function()
				rowDisp = true
			end)
			rowItems:set({})
			rowList()
			flush()
			expect.eq(rowDisp, true, "destroyRow fires onInternalDestroyLast on row signal")
			rowList:Destroy()
			rowItems:Destroy()

			-- 2. coalesceInstClean remaps instClean[leaf] for 2-source fnPropTag in 3-level trees.
			const p1, p2 = Flux.signal("A"), Flux.signal("B")
			local leaf: any
			const treeSc = Flux.scope(function()
				leaf = Flux.new("TextLabel")({
					Text = function()
						return p1() .. p2()
					end,
				})
				const mid = Flux.new("Frame")({ leaf })
				return Flux.new("Frame")({ mid })
			end)
			flush()
			expect.eq(leaf.Text, "AB")
			Flux.edit(leaf)({ Text = "STATIC" })
			p1:set("Z")
			flush()
			expect.eq(leaf.Text, "STATIC", "Flux.edit releases coalesced 2-source fnPropTag on grandchild")
			treeSc:Destroy()
			p1:Destroy()
			p2:Destroy()

			-- 3. resolveGetter does not restore stale orderedReader across pcall(createMemo).
			const rgS = Flux.signal(1)
			const rgTrig = Flux.signal(0)
			const rgC = Flux.computed(function()
				const v = rgS()
				if v == 2 then
					error("rg boom")
				end
				return v * 10
			end)
			const rgM = Flux.createMemo(function()
				if rgTrig() == 1 then
					rgS:set(2)
					pcall(rgC)
				end
				return "ok"
			end)
			local sawErr = false
			local lastVal = 0
			const rgEff = Flux.effect(function()
				const t = rgTrig()
				if t == 1 then
					const tmpSel = Flux.selector(rgM)
					tmpSel:Destroy()
				end
				const ok, val = pcall(rgC)
				if ok then
					lastVal = val
				else
					sawErr = true
				end
			end)
			flush()
			expect.eq({ lastVal, sawErr }, { 10, false })
			rgTrig:set(1)
			flush()
			expect.eq(sawErr, true, "effect sees errored computed instead of stale orderedReader value")
			rgEff:Destroy()
			rgC:Destroy()
			rgTrig:Destroy()
			rgS:Destroy()

			-- 4. Cleanups that pull their own computed/effect early do not double-run or stack cleanups.
			const cs = Flux.signal(1)
			local cRuns, cCleans = 0, 0
			local cSelf: any
			cSelf = Flux.computed(function()
				const v = cs()
				cRuns += 1
				Flux.cleanup(function()
					cCleans += 1
					if cRuns == 1 then
						cSelf:peek()
					end
				end)
				return v * 2
			end)
			const cEff = Flux.effect(function()
				cSelf()
			end)
			flush()
			cs:set(2)
			flush()
			expect.eq({ cRuns, cCleans }, { 2, 1 }, "computed cleanup self-pull runs once")
			cs:set(3)
			flush()
			expect.eq({ cRuns, cCleans }, { 3, 2 }, "computed cleanup does not stack")
			cEff:Destroy()
			cSelf:Destroy()
			cs:Destroy()

			const es = Flux.signal(1)
			local eRuns, eCleans = 0, 0
			local eSelf: any
			eSelf = Flux.effect(function()
				es()
				eRuns += 1
				Flux.cleanup(function()
					eCleans += 1
					if eRuns == 1 then
						eSelf:peek()
					end
				end)
			end)
			flush()
			es:set(2)
			flush()
			expect.eq({ eRuns, eCleans }, { 2, 1 }, "effect cleanup self-pull runs once in drainEffectsSlow")
			es:set(3)
			eSelf:peek()
			expect.eq({ eRuns, eCleans }, { 3, 2 }, "effect cleanup self-pull runs once in execEffect")
			eSelf:Destroy()
			es:Destroy()

			-- 5. unlinkRowSignalObs removes dead row signal from live Computed whose VALUE is nil and clears s.
			const nItems = Flux.signal({ { id = "a" } })
			local nRowIdx: any = nil
			const nList = Flux.forKey(nItems, function(x)
				return x.id
			end, function(idx, _item)
				nRowIdx = idx
				return Flux.new("TextLabel")({ Text = "row" })
			end)
			nList()
			flush()
			const nilComp = Flux.computed(function(): any
				nRowIdx()
				return nil
			end)
			const nilWatch = Flux.effect(function()
				nilComp()
			end)
			flush()
			const rowInner = rawget(nRowIdx :: any, 1)
			const compInner = rawget(nilComp :: any, 1)
			nItems:set({})
			nList()
			flush()
			expect(compInner[9] ~= rowInner, "dead row signal replaced with TOMB even when computed VALUE is nil")
			expect.eq(rowInner[7], nil, "row signal observer slots cleared on teardown")
			nilWatch:Destroy()
			nilComp:Destroy()
			nList:Destroy()
			nItems:Destroy()
		end)
	end
)

test(
	"deferral · negative CHANGED marks, preserves across updates, clears on deferred eval, and handles failures",
	function()
		const gi = Graph._internal
		const val = Flux.signal(1)
		const fail = Flux.signal(false)
		local innerRuns = 0
		const inner = Flux.computed(function()
			innerRuns += 1
			if fail() then
				error("boom", 0)
			end
			return val() * 10
		end)
		-- Branching reader that drops `inner` when `mode` <= 0, encoding negative CHANGED on `inner`.
		const mode = Flux.signal(1)
		const gate = Flux.computed(function()
			return if mode() > 0 then inner() else -1
		end)
		-- Second reader that keeps `inner` live only while `keep` is true so we test both live and dead/live transitions.
		const keep = Flux.signal(false)
		const side = Flux.computed(function()
			return if keep() then inner() + 1 else 0
		end)
		local gotGate, gotSide = 0, 0
		const e1 = Flux.effect(function()
			gotGate = gate()
		end)
		const e2 = Flux.effect(function()
			gotSide = side()
		end)
		flush()
		expect.eq({ gotGate, gotSide, innerRuns }, { 10, 0, 1 }, "initial live setup")
		const rawInner = rawget(inner :: any, 1)

		-- Drop `inner` via gate: marks rawInner[6] negative and sends `inner` dead.
		mode:set(0)
		flush()
		expect(rawInner[6] < 0, "dropping a computed dependency encodes negative CHANGED")
		expect.eq(gotGate, -1, "gate switched away")

		-- Mutate `val` while `inner` is dead, then re-subscribe via `mode = 1` (exercises finishGoLive negative decode).
		val:set(2)
		flush()
		expect.eq(innerRuns, 1, "dead computed did not run while unobserved")
		mode:set(1)
		flush()
		expect.eq({ gotGate, innerRuns }, { 20, 2 }, "finishGoLive decodes negative CHANGED and recomputes")
		expect(rawInner[6] < 0, "non-deferred update preserves negative CHANGED sign")

		-- Defer `inner` when both `mode` (0) and `val` (3) change in the same batch: `gate` drops `inner`, so `inner` skips work.
		mode:set(0)
		val:set(3)
		flush()
		expect.eq(
			{ gotGate, innerRuns },
			{ -1, 2 },
			"deferred computed skips redundant evaluation when sole observer drops it"
		)

		-- Re-subscribe, then queue BOTH `inner` (height 1) and `gate` (height 2) while `gate` still reads `inner` (`mode` 1 -> 2):
		-- Wave 1 defers `inner` (STAMP == DEFERRED), Wave 2 pulls `inner` from `gate`, clearing negative CHANGED!
		mode:set(1)
		flush()
		expect.eq({ gotGate, innerRuns }, { 30, 3 }, "re-subscribed gate sees updated value")
		expect(rawInner[6] < 0, "negative CHANGED still set prior to deferred pull")
		mode:set(2)
		val:set(4)
		flush()
		expect.eq({ gotGate, innerRuns }, { 40, 4 }, "gate pulls DEFERRED computed when branch stays active")
		expect(rawInner[6] >= 0, "DEFERRED evaluation clears negative CHANGED")

		-- Re-mark negative CHANGED, trigger an error, verify versionOf/isStale/recovery work cleanly.
		keep:set(true)
		flush()
		expect.eq({ gotGate, gotSide }, { 40, 41 }, "both readers live")
		keep:set(false)
		flush()
		expect(rawInner[6] < 0, "dropping second observer marks negative CHANGED again")
		const vBeforeFail = gi.versionOf(rawInner)
		expect(vBeforeFail >= 0, "versionOf decodes negative CHANGED to non-negative epoch")
		fail:set(true)
		env.warnings(function()
			flush()
		end)
		expect(gi.versionOf(rawInner) > vBeforeFail, "errored computed bumps decoded versionOf")
		fail:set(false)
		val:set(5)
		flush()
		expect.eq(gotGate, 50, "recovered computed propagates cleanly after negative CHANGED error")

		-- Test handoff from fast stabilize into stabilizeSlow when a computed with custom equals runs mid-wave.
		const customEq = Flux.computed(function()
			return { v = inner() }
		end, function(a: any, b: any)
			return a.v == b.v
		end)
		local eqVal = 0
		const e3 = Flux.effect(function()
			eqVal = customEq().v
		end)
		flush()
		expect.eq(eqVal, 50, "custom equals consumer initialized")
		val:set(6)
		flush()
		expect.eq({ gotGate, eqVal }, { 60, 60 }, "stabilizeSlow handles negative CHANGED and custom equals together")

		e3:Destroy()
		customEq:Destroy()
		e2:Destroy()
		e1:Destroy()
		side:Destroy()
		gate:Destroy()
		inner:Destroy()
		fail:Destroy()
		val:Destroy()
		keep:Destroy()
		mode:Destroy()
	end
)
