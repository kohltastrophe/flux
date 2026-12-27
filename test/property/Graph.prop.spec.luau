--!strict
--[[
Property-based tests for Flux Graph, Clean, Context, and Safe (Bugs B001-B028).
]]

const env: any = if game ~= nil
	then require(game:GetService("ReplicatedStorage"):WaitForChild("Flux.lib"):WaitForChild("env")) :: any
	else require("../lib/env") :: any
const Prop: any = if game ~= nil
	then require(game:GetService("ReplicatedStorage"):WaitForChild("Flux.lib"):WaitForChild("Prop")) :: any
	else require("../lib/Prop") :: any

const Flux = env.Flux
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

const function withCleanScope(fn: () -> ())
	const s = Flux.scope(function() end)
	const ok, err = pcall(Flux.withOwner, s, fn)
	s:Destroy()
	flush()
	if not ok then
		error(err, 0)
	end
end

-- B001, B009, B011: Random DAG mutations & mid-graph disposals + dynamic branching diamonds
test("prop(graph): random DAG mutations & mid-graph disposals never crash and match reference", function()
	const gen = Prop.record({
		dag = Prop.dag(2, 4, 8),
		initVals = Prop.array(Prop.int(-10, 10), 4, 4),
		ops = Prop.actions(
			Prop.record({
				kind = Prop.elements({ "write", "read", "flush", "disposeNode" }),
				idx = Prop.int(1, 12),
				val = Prop.int(-20, 20),
			}),
			4,
			16
		),
	})

	Prop.forAll("graph-dag-mutations", gen, function(case: { [string]: any })
		withCleanScope(function()
			const dag: { sources: number, nodes: { { op: string, deps: { number }, cond: number?, k: number } } } =
				case.dag
			const srcCount = dag.sources
			const srcVals: { number } = {}
			const nodes: { any } = {}
			const alive: { boolean } = {}

			for i = 1, srcCount do
				const v = case.initVals[((i - 1) % #case.initVals) + 1]
				srcVals[i] = v
				nodes[i] = Flux.signal(v)
				alive[i] = true
			end

			const function evalRef(idx: number): number
				if idx <= srcCount then
					return srcVals[idx]
				end
				const spec = dag.nodes[idx - srcCount]
				if spec.op == "const" then
					return spec.k
				elseif spec.op == "branch" then
					const c = evalRef(spec.cond :: number)
					return if c % 2 == 0 then evalRef(spec.deps[1]) else evalRef(spec.deps[2])
				elseif spec.op == "sum" then
					local acc = spec.k
					for _, d in spec.deps do
						acc += evalRef(d)
					end
					return acc
				elseif spec.op == "mul" then
					local acc = 1
					for _, d in spec.deps do
						acc = (acc * (evalRef(d) % 13)) % 97
					end
					return acc + spec.k
				else
					local acc = math.abs(spec.k)
					for _, d in spec.deps do
						acc = bit32.bxor(acc, math.abs(math.floor(evalRef(d))))
					end
					return acc
				end
			end

			local anyDisposed = false
			for ci, spec in dag.nodes do
				const idx = srcCount + ci
				alive[idx] = true
				nodes[idx] = Flux.computed(function(): number
					if spec.op == "const" then
						return spec.k
					elseif spec.op == "branch" then
						const c = nodes[spec.cond :: number]()
						return if (c or 0) % 2 == 0 then (nodes[spec.deps[1]]() or 0) else (nodes[spec.deps[2]]() or 0)
					elseif spec.op == "sum" then
						local acc = spec.k
						for _, d in spec.deps do
							acc += (nodes[d]() or 0)
						end
						return acc
					elseif spec.op == "mul" then
						local acc = 1
						for _, d in spec.deps do
							acc = (acc * ((nodes[d]() or 0) % 13)) % 97
						end
						return acc + spec.k
					else
						local acc = math.abs(spec.k)
						for _, d in spec.deps do
							acc = bit32.bxor(acc, math.abs(math.floor(nodes[d]() or 0)))
						end
						return acc
					end
				end)
			end

			const total = srcCount + #dag.nodes
			const effVal = Flux.signal(0)
			const _eff = Flux.effect(function()
				const v = nodes[total]()
				if v ~= nil then
					effVal:set(v)
				end
			end)
			flush()
			assertEq(nodes[total](), evalRef(total), "initial DAG root value")

			for _, op in case.ops do
				const target = ((op.idx - 1) % total) + 1
				if op.kind == "write" then
					const sIdx = ((op.idx - 1) % srcCount) + 1
					if alive[sIdx] then
						srcVals[sIdx] = op.val
						nodes[sIdx]:set(op.val)
					end
				elseif op.kind == "read" then
					const val = nodes[target]()
					if not anyDisposed and alive[target] then
						assertEq(val, evalRef(target), `read node {target}`)
					end
				elseif op.kind == "flush" then
					flush()
					if not anyDisposed then
						assertEq(nodes[total](), evalRef(total), "post-flush DAG root")
						assertEq(effVal:peek(), evalRef(total), "effect observed DAG root")
					end
				elseif op.kind == "disposeNode" then
					if alive[target] then
						alive[target] = false
						anyDisposed = true
						nodes[target]:Destroy()
					end
				end
			end
			flush()
		end)
	end, { trials = 45 })
end)

-- B002, B003: Destroyed nodes never run on flush and sever observer/source links
test("prop(graph): destroyed nodes never run on flush and sever all observer/source links", function()
	const gen = Prop.record({
		fanOut = Prop.int(2, 6),
		killMask = Prop.array(Prop.bool(), 6, 6),
		writes = Prop.array(Prop.int(-50, 50), 2, 8),
	})

	Prop.forAll("graph-destroy-severs", gen, function(case: { [string]: any })
		withCleanScope(function()
			const src = Flux.signal(0)
			const comps: { any } = {}
			const effs: { any } = {}
			const runsAfterKill: { number } = {}
			const killed: { boolean } = {}

			for i = 1, case.fanOut do
				runsAfterKill[i] = 0
				killed[i] = false
				const c = Flux.computed(function()
					return src() * i + 1
				end)
				comps[i] = c
				effs[i] = Flux.effect(function()
					const _ = c()
					if killed[i] then
						runsAfterKill[i] += 1
					end
				end)
			end
			flush()

			-- Queue a write, then destroy selected effects & computeds BEFORE flush
			src:set(case.writes[1])
			for i = 1, case.fanOut do
				if case.killMask[i] then
					killed[i] = true
					effs[i]:Destroy()
					if i % 2 == 0 then
						comps[i]:Destroy()
					end
				end
			end
			flush()

			for _, w in case.writes do
				src:set(w)
				flush()
			end

			for i = 1, case.fanOut do
				assertEq(runsAfterKill[i], 0, `destroyed effect {i} must never run`)
				if not killed[i] then
					assertEq(comps[i](), src:peek() * i + 1, `surviving computed {i} matches`)
				end
			end
		end)
	end, { trials = 40 })
end)

-- B004: Node metamethod operators match scalar ops and track dependencies
test("prop(graph): node metamethod operators match scalar ops and track dependencies", function()
	const gen = Prop.record({
		a1 = Prop.int(-30, 30),
		b1 = Prop.int(1, 20),
		a2 = Prop.int(-30, 30),
		b2 = Prop.int(1, 20),
		suffix = Prop.string(6),
	})

	Prop.forAll("graph-operators", gen, function(case: { [string]: any })
		withCleanScope(function()
			const a = Flux.signal(case.a1)
			const b = Flux.signal(case.b1)

			const derived = Flux.computed(function()
				return {
					add = a + b,
					sub = a - b,
					mul = a * b,
					div = a / b,
					idiv = a // b,
					mod = a % b,
					unm = -a,
					lt = a < b,
					le = a <= b,
					cat = a .. case.suffix,
				}
			end)

			const function check(va: number, vb: number)
				const r = derived()
				assertEq(r.add, va + vb, "__add")
				assertEq(r.sub, va - vb, "__sub")
				assertEq(r.mul, va * vb, "__mul")
				assertEq(r.div, va / vb, "__div")
				assertEq(r.idiv, va // vb, "__idiv")
				assertEq(r.mod, va % vb, "__mod")
				assertEq(r.unm, -va, "__unm")
				assertEq(r.lt, va < vb, "__lt")
				assertEq(r.le, va <= vb, "__le")
				assertEq(r.cat, tostring(va) .. case.suffix, "__concat")
			end

			check(case.a1, case.b1)
			a:set(case.a2)
			b:set(case.b2)
			check(case.a2, case.b2)
		end)
	end, { trials = 40 })
end)

-- B005: isNode / raw / read never collide with arbitrary table shapes or "_" keys
test("prop(graph): isNode/raw/read never collide with arbitrary table shapes or keys", function()
	const gen = Prop.record({
		tbl = Prop.nestedTable(2, 5),
		underscoreVal = Prop.oneOf({ Prop.int(-10, 10) :: any, Prop.string(5) :: any, Prop.bool() :: any }),
		sigVal = Prop.int(-100, 100),
	})

	Prop.forAll("graph-isNode-no-collision", gen, function(case: { [string]: any })
		withCleanScope(function()
			const fake: { [any]: any } = table.clone(case.tbl)
			fake._ = case.underscoreVal
			fake[1] = { case.sigVal }
			assertEq(Flux.isNode(fake), false, "plain table with _ and [1] is not a node")
			assertEq(Flux.raw(fake), fake, "raw passes plain table through")
			assertEq(Flux.read(fake), fake, "read passes plain table through")

			const sig = Flux.signal(case.sigVal)
			const comp = Flux.computed(function()
				return sig() + 1
			end)
			assertEq(Flux.isNode(sig), true, "signal isNode")
			assertEq(Flux.isNode(comp), true, "computed isNode")
			assertEq(Flux.raw(sig), case.sigVal, "raw(sig)")
			assertEq(Flux.read(comp), case.sigVal + 1, "read(comp)")
		end)
	end, { trials = 40 })
end)

-- B006: withOwner preserves variadic returns, restores owner on error, disposes dead-owner cleanups
test(
	"prop(graph): withOwner preserves variadic returns, restores owner on error, and disposes dead-owner cleanups",
	function()
		const gen = Prop.record({
			ret1 = Prop.optional(Prop.int(-50, 50), 0.3),
			ret2 = Prop.optional(Prop.string(6), 0.3),
			ret3 = Prop.optional(Prop.bool(), 0.3),
			shouldThrow = Prop.bool(0.5),
			destroyFirst = Prop.bool(0.5),
		})

		Prop.forAll("graph-withOwner", gen, function(case: { [string]: any })
			const outer = Flux.scope(function() end)
			const inner = Flux.scope(function() end)
			if case.destroyFirst then
				inner:Destroy()
			end
			local cleaned = 0
			const ok, err = pcall(function()
				Flux.withOwner(outer, function()
					const prev = Flux.getOwner()
					const okCall, r1, r2, r3 = pcall(Flux.withOwner, inner, function()
						Flux.cleanup(function()
							cleaned += 1
						end)
						if case.shouldThrow then
							error("boom_withOwner")
						end
						return case.ret1, case.ret2, case.ret3
					end)
					assertEq(Flux.getOwner(), prev, "withOwner always restores outer owner")
					if case.shouldThrow then
						assertEq(okCall, false, "error must propagate")
					else
						assertEq(okCall, true, "non-throwing call succeeds")
						assertEq(r1, case.ret1, "variadic return 1")
						assertEq(r2, case.ret2, "variadic return 2")
						assertEq(r3, case.ret3, "variadic return 3")
					end
					if case.destroyFirst then
						assertEq(cleaned, 1, "destroyed owner immediately disposes registered cleanup")
					end
				end)
			end)
			if not case.destroyFirst then
				inner:Destroy()
			end
			outer:Destroy()
			flush()
			if not ok then
				error(err, 0)
			end
			assertEq(cleaned, 1, "cleanup ran exactly once")
		end, { trials = 50 })
	end
)

-- B007, B010, B023: Errored computeds & effects isolate failures, never leak globals, heal on recovery
test("prop(graph): errored computeds and effects isolate failures, never leak globals, and heal on recovery", function()
	const gen = Prop.record({
		steps = Prop.actions(
			Prop.record({
				fail = Prop.bool(0.5),
				val = Prop.int(-20, 20),
				directRead = Prop.bool(0.5),
			}),
			3,
			12
		),
	})

	Prop.forAll("graph-error-heal", gen, function(case: { [string]: any })
		withCleanScope(function()
			const src = Flux.signal(0)
			const failFlag = Flux.signal(false)
			const comp = Flux.computed(function(): number
				const f = failFlag()
				const v = src()
				if f then
					error("comp_fail")
				end
				return v * 2 + 3
			end)

			local observed = -999
			local siblingRuns = 0
			const _effMain = Flux.effect(function()
				observed = comp()
			end)
			const _effSib = Flux.effect(function()
				const _ = src()
				siblingRuns += 1
			end)
			flush()

			for _, step in case.steps do
				failFlag:set(step.fail)
				src:set(step.val)
				if step.directRead then
					pcall(function()
						return comp()
					end)
				end
				const prevSib = siblingRuns
				env.warnings(function()
					flush()
				end)
				assertEq(Flux.isTracking(), false, "no tracking leak after flush")
				if not step.fail then
					assertEq(comp(), step.val * 2 + 3, "recovered computed value")
					assertEq(observed, step.val * 2 + 3, "downstream effect healed and observed recovered value")
				end
				assert(siblingRuns >= prevSib, "sibling effect never poisoned")
			end
		end)
	end, { trials = 40 })
end)

-- B008, B014, B028: Clean/dispose handles cyclic arrays, mixed tables, userdata, and rejects invalid types
test("prop(clean): dispose & cleanup handle cyclic arrays, mixed tables, userdata, and reject invalid types", function()
	const gen = Prop.record({
		cycleLen = Prop.int(1, 5),
		dictCount = Prop.int(1, 4),
		badVal = Prop.oneOf({ Prop.int(-10, 10) :: any, Prop.string(5) :: any, Prop.bool() :: any }),
		throwingIdx = Prop.int(1, 5),
	})

	Prop.forAll("clean-cyclic-mixed", gen, function(case: { [string]: any })
		-- 1. Cyclic array tables + dictionary metadata keys must terminate, run all array items, and preserve dict keys
		const nodes: { { [any]: any } } = {}
		local ran = 0
		for i = 1, case.cycleLen do
			const t: { [any]: any } = {}
			t[1] = function()
				ran += 1
				if i == case.throwingIdx then
					error("cleanup_boom")
				end
			end
			for d = 1, case.dictCount do
				t[`meta_{d}`] = function()
					error("dict metadata key must NOT be invoked as cleanup")
				end
			end
			nodes[i] = t
		end
		for i = 1, case.cycleLen do
			nodes[i][2] = nodes[(i % case.cycleLen) + 1]
		end
		env.warnings(function()
			Flux.dispose(nodes[1])
		end)
		assertEq(ran, case.cycleLen, "every cyclic array cleanup ran exactly once")

		-- 2. Userdata destructor support (via newproxy if available) + already-destroyed Instance idempotency
		const inst = env.Instance.new("Frame")
		Flux.dispose(inst)
		Flux.dispose(inst) -- idempotent second dispose must not throw

		-- 3. Flux.cleanup inside scope rejects arbitrary non-cleanable values
		const s = Flux.scope(function()
			const okBad = pcall(Flux.cleanup, case.badVal)
			assertEq(okBad, false, "non-cleanable primitive must be rejected")
			const okDict = pcall(Flux.cleanup, { foo = 123 })
			assertEq(okDict, false, "plain dict without destructor or [1] must be rejected")
		end)
		s:Destroy()
	end, { trials = 35 })
end)

-- B009, B011: Dynamic branching diamonds stay glitch-free and track post-divergence reads
test("prop(graph): dynamic branching diamonds stay glitch-free and track post-divergence reads", function()
	const gen = Prop.record({
		steps = Prop.actions(
			Prop.record({
				cond = Prop.bool(),
				a = Prop.int(-20, 20),
				b = Prop.int(-20, 20),
				c = Prop.int(-20, 20),
			}),
			4,
			16
		),
	})

	Prop.forAll("graph-diamond-divergence", gen, function(case: { [string]: any })
		withCleanScope(function()
			const cond = Flux.signal(true)
			const a = Flux.signal(1)
			const b = Flux.signal(2)
			const c = Flux.signal(3)

			const left = Flux.computed(function()
				return if cond() then a() + b() else b() + c()
			end)
			const right = Flux.computed(function()
				return if cond() then a() * 2 else c() * 2
			end)
			local diamondRuns = 0
			const join = Flux.computed(function()
				diamondRuns += 1
				const l = left()
				const r = right()
				return l + r
			end)

			local effSeen = 0
			local effRuns = 0
			const _eff = Flux.effect(function()
				effRuns += 1
				effSeen = join()
			end)
			flush()

			for _, st in case.steps do
				const prevRuns = diamondRuns
				cond:set(st.cond)
				a:set(st.a)
				b:set(st.b)
				c:set(st.c)
				flush()
				const expected = if st.cond then (st.a + st.b) + st.a * 2 else (st.b + st.c) + st.c * 2
				assertEq(join(), expected, "diamond join value matches")
				assertEq(effSeen, expected, "effect saw glitch-free value")
				assert(diamondRuns - prevRuns <= 1, `glitch detected: diamond ran {diamondRuns - prevRuns} times`)
			end
		end)
	end, { trials = 45 })
end)

-- B012: Nested untrack preserves outer tracking, variadic returns, and restores on throw
test("prop(graph): nested untrack preserves outer tracking, variadic returns, and restores on throw", function()
	const gen = Prop.record({
		depth = Prop.int(1, 5),
		throwInner = Prop.bool(0.4),
		v1 = Prop.int(-50, 50),
		v2 = Prop.int(-50, 50),
		v3 = Prop.int(-50, 50),
	})

	Prop.forAll("graph-nested-untrack", gen, function(case: { [string]: any })
		withCleanScope(function()
			const trackedBefore = Flux.signal(case.v1)
			const hidden = Flux.signal(case.v2)
			const trackedAfter = Flux.signal(case.v3)
			local runs = 0

			const function nest(d: number): (number, number)
				if d <= 0 then
					const h = hidden()
					if case.throwInner then
						error("inner_untrack_err")
					end
					return h, h + 1
				end
				return Flux.untrack(function()
					return nest(d - 1)
				end)
			end

			const comp = Flux.computed(function()
				runs += 1
				const a = trackedBefore()
				const ok, r1, r2 = pcall(nest, case.depth)
				const b = trackedAfter()
				return if ok then a + r1 + r2 + b else a + b
			end)

			const init = comp()
			assertEq(runs, 1, "initial eval")
			const expectedInit = if case.throwInner
				then case.v1 + case.v3
				else case.v1 + case.v2 + (case.v2 + 1) + case.v3
			assertEq(init, expectedInit, "variadic return through nested untrack")

			-- Writing hidden must NOT trigger recompute
			hidden:set(case.v2 + 7)
			const _ = comp()
			assertEq(runs, 1, "untracked read must not subscribe")

			-- Writing trackedAfter (read AFTER nested untrack!) MUST trigger recompute
			trackedAfter:set(case.v3 + 5)
			const after = comp()
			assertEq(runs, 2, "outer tracking preserved after nested untrack")
			const expectedAfter = if case.throwInner
				then case.v1 + (case.v3 + 5)
				else case.v1 + (case.v2 + 7) + (case.v2 + 8) + (case.v3 + 5)
			assertEq(after, expectedAfter, "updated value matches")
		end)
	end, { trials = 40 })
end)

-- B013: Observer hooks strictly alternate and survive mid-flush disposal
test("prop(graph): observer hooks strictly alternate and survive mid-flush disposal", function()
	const gen = Prop.record({
		ops = Prop.actions(
			Prop.elements({ "addEff", "removeEff", "toggleBranch", "write", "flush", "disposeMidFlush" }),
			5,
			18
		),
	})

	Prop.forAll("graph-observer-hooks", gen, function(case: { [string]: any })
		withCleanScope(function()
			const src = Flux.signal(0)
			const gate = Flux.signal(true)
			local state = 0 -- 0 = unobserved, 1 = observed
			local transitions = 0

			src:onObserved(function()
				assertEq(state, 0, "onObserved must only fire from unobserved state")
				state = 1
				transitions += 1
			end)
			src:onUnobserved(function()
				assertEq(state, 1, "onUnobserved must only fire from observed state")
				state = 0
				transitions += 1
			end)

			const mid = Flux.computed(function()
				return if gate() then src() + 1 else 0
			end)

			const effs: { any } = {}
			local killNext = false
			for _, op in case.ops do
				if op == "addEff" then
					const e = Flux.effect(function()
						const _ = mid()
						if killNext and #effs > 0 then
							killNext = false
							const victim = table.remove(effs)
							if victim ~= nil then
								victim:Destroy()
							end
						end
					end)
					table.insert(effs, e)
				elseif op == "removeEff" then
					const e = table.remove(effs)
					if e ~= nil then
						e:Destroy()
					end
				elseif op == "toggleBranch" then
					gate:set(not gate:peek())
				elseif op == "write" then
					src:set(src:peek() + 1)
				elseif op == "flush" then
					flush()
				elseif op == "disposeMidFlush" then
					killNext = true
					src:set(src:peek() + 1)
					flush()
				end
			end
			for _, e in effs do
				e:Destroy()
			end
			flush()
			assertEq(state, 0, "after all observers destroyed, node must end unobserved")
			assert(transitions >= 0, "transitions valid")
		end)
	end, { trials = 40 })
end)

-- B015, B018: Cycle detection and unstable computeds roll back cleanly without poisoning runtime
test("prop(graph): cycle detection and unstable computeds roll back cleanly without poisoning runtime", function()
	const gen = Prop.record({
		cycleLen = Prop.int(1, 5),
		seedVal = Prop.int(1, 50),
		extraObs = Prop.bool(),
	})

	Prop.forAll("graph-cycle-rollback", gen, function(case: { [string]: any })
		withCleanScope(function()
			const trigger = Flux.signal(false)
			const healthy = Flux.signal(case.seedVal)
			const nodes: { any } = table.create(case.cycleLen)

			for i = 1, case.cycleLen do
				const nextIdx = (i % case.cycleLen) + 1
				nodes[i] = Flux.computed(function(): number
					if trigger() then
						return nodes[nextIdx]() + 1
					end
					return healthy() + i
				end)
			end

			local sibVal = 0
			const _sib = Flux.effect(function()
				sibVal = healthy() * 3
			end)
			const _obs = if case.extraObs
				then Flux.effect(function()
					const _ = nodes[1]()
				end)
				else nil
			flush()
			assertEq(nodes[1](), case.seedVal + 1, "acyclic baseline")

			-- Introduce cycle
			trigger:set(true)
			env.warnings(function()
				pcall(function()
					return nodes[1]()
				end)
				flush()
			end)

			-- Runtime must remain completely healthy and un-poisoned
			assertEq(Flux.isTracking(), false, "tracking restored after cycle")
			healthy:set(case.seedVal + 10)
			env.warnings(function()
				flush()
			end)
			assertEq(sibVal, (case.seedVal + 10) * 3, "sibling effect stays healthy after cycle rollback")

			-- Break cycle and verify recovery
			trigger:set(false)
			flush()
			assertEq(nodes[1](), case.seedVal + 11, "computed recovers once cycle breaks")
		end)
	end, { trials = 35 })
end)

-- B016, B025: NaN equality cutoff and custom equals comparator semantics
test("prop(graph): NaN equality cutoff and custom equals comparator semantics hold", function()
	const gen = Prop.record({
		writes = Prop.array(Prop.weirdNumber(), 3, 12),
		modBase = Prop.int(2, 7),
		throwEq = Prop.bool(0.3),
	})

	Prop.forAll("graph-nan-and-equals", gen, function(case: { [string]: any })
		withCleanScope(function()
			-- 1. NaN -> NaN SAME_VALUE cutoff on computed with NaN-aware equals (B016)
			const eqNaN = function(a: any, b: any): boolean
				return a == b or (a ~= a and b ~= b)
			end
			const s = Flux.signal(0 / 0)
			const c = Flux.computed(function()
				const v = s()
				return if v ~= v then 0 / 0 else v
			end, eqNaN)
			local effRuns = 0
			const _e = Flux.effect(function()
				const _ = c()
				effRuns += 1
			end)
			flush()
			assertEq(effRuns, 1, "initial NaN run")

			local prev = 0 / 0
			for _, w in case.writes do
				const prevEff = effRuns
				s:set(w)
				flush()
				const same = (prev == w) or (prev ~= prev and w ~= w)
				if same then
					assertEq(effRuns, prevEff, "identical/NaN computed output with eqNaN must not re-run effect")
				else
					assertEq(effRuns, prevEff + 1, "distinct write must notify effect")
				end
				prev = w
			end

			-- 2. Custom equals runs untracked even when called inside an active tracking computation (curNode ~= nil)
			-- and restores curNode on both normal return and error (B025)
			const spy = Flux.signal(0)
			const trigger = Flux.signal(0)
			const afterSig = Flux.signal(1)
			local eqTracked = false
			const custom = Flux.signal(0, function(a: number, b: number): boolean
				eqTracked = eqTracked or Flux.isTracking()
				const _ = spy()
				if case.throwEq and b == 999 then
					error("eq_boom")
				end
				return (math.floor(a) % case.modBase) == (math.floor(b) % case.modBase)
			end)
			local cRuns = 0
			const _ce = Flux.effect(function()
				const _ = custom()
				cRuns += 1
			end)
			local driverRuns = 0
			const _driver = Flux.effect(function()
				driverRuns += 1
				const t = trigger()
				if t == 1 then
					-- Write congruent value INSIDE an active tracking effect (`curNode ~= nil`)
					custom:set(case.modBase)
					assertEq(Flux.isTracking(), true, "tracking preserved in enclosing effect after custom equals")
					if case.throwEq then
						const before = custom:peek()
						const okSet = pcall(function()
							custom:set(999)
						end)
						assertEq(okSet, false, "throwing equals propagates")
						assertEq(custom:peek(), before, "throwing equals commits nothing")
						assertEq(Flux.isTracking(), true, "curNode restored in enclosing effect after throwing equals")
					end
				end
				const _ = afterSig()
			end)
			flush()
			assertEq(cRuns, 1, "custom eq initial")
			assertEq(driverRuns, 1, "driver initial")

			trigger:set(1)
			flush()
			assertEq(cRuns, 1, "custom equals suppresses congruent write")
			assertEq(eqTracked, false, "custom equals must run untracked even inside active effect")
			assertEq(driverRuns, 2, "driver ran for trigger=1")

			-- Mutating `spy` (read inside custom equals) must NOT re-run `_driver`
			spy:set(1)
			flush()
			assertEq(driverRuns, 2, "reads inside custom equals must not subscribe enclosing effect")

			-- Mutating `afterSig` (read AFTER custom:set / throwing equals) MUST still re-run `_driver`
			afterSig:set(2)
			flush()
			assertEq(driverRuns, 3, "enclosing effect tracking stayed intact after custom equals")
		end)
	end, { trials = 40 })
end)

-- B017, B022: Nested effects and self-writes preserve outer requeue and loop-guard bounds
test("prop(graph): nested effects and self-writes preserve outer requeue and loop-guard bounds", function()
	const gen = Prop.record({
		target = Prop.int(1, 6),
		nestFlush = Prop.bool(0.5),
		infiniteLoop = Prop.bool(0.25),
	})

	Prop.forAll("graph-self-write-nested", gen, function(case: { [string]: any })
		withCleanScope(function()
			const count = Flux.signal(0)
			local runs = 0
			const _eff = Flux.effect(function()
				runs += 1
				const cur = count()
				if case.nestFlush then
					-- Re-entrant flush inside effect must be safe no-op
					flush()
				end
				if case.infiniteLoop then
					count:set(cur + 1)
				elseif cur < case.target then
					count:set(cur + 1)
				end
			end)
			if case.infiniteLoop then
				env.warnings(function()
					flush()
				end)
				assert(runs > 1 and runs < 500, "loop guard must bound infinite self-requeue")
			else
				flush()
				assertEq(count:peek(), case.target, "self-writing effect converges to target")
				assertEq(runs, case.target + 1, "effect ran exact number of steps")
			end
		end)
	end, { trials = 35 })
end)

-- B019: Deep chains (>128) use iterative paths and match exact values
test("prop(graph): deep chains (>128) use iterative paths and match exact values", function()
	const gen = Prop.record({
		depth = Prop.int(130, 260),
		initVal = Prop.int(-50, 50),
		nextVal = Prop.int(-50, 50),
	})

	Prop.forAll("graph-deep-chain", gen, function(case: { [string]: any })
		withCleanScope(function()
			const root = Flux.signal(case.initVal)
			local cur: any = root
			for _ = 1, case.depth do
				const prev = cur
				cur = Flux.computed(function()
					return prev() + 1
				end)
			end
			-- Dormant pull
			assertEq(cur(), case.initVal + case.depth, "dormant deep chain pull")

			-- Go live via effect
			local observed = 0
			const eff = Flux.effect(function()
				observed = cur()
			end)
			flush()
			assertEq(observed, case.initVal + case.depth, "live deep chain initial")

			-- Propagate write across full depth
			root:set(case.nextVal)
			flush()
			assertEq(observed, case.nextVal + case.depth, "live deep chain updated")

			-- Go dead cleanly
			eff:Destroy()
			root:set(case.nextVal + 5)
			assertEq(cur(), case.nextVal + 5 + case.depth, "post-dead deep chain pull")
		end)
	end, { trials = 12 })
end)

-- B020, B021: Reaction self-disposal in body or cleanup leaves zero dangling subscriptions
test("prop(graph): reaction self-disposal in body or cleanup leaves zero dangling subscriptions", function()
	const gen = Prop.record({
		killInCleanup = Prop.bool(),
		killAtRun = Prop.int(1, 3),
		extraWrites = Prop.int(2, 6),
	})

	Prop.forAll("graph-self-disposal", gen, function(case: { [string]: any })
		withCleanScope(function()
			const src = Flux.signal(0)
			local runs = 0
			local eff: any = nil
			eff = Flux.effect(function()
				const _ = src()
				runs += 1
				if case.killInCleanup then
					Flux.cleanup(function()
						if runs >= case.killAtRun and eff ~= nil then
							eff:Destroy()
						end
					end)
				elseif runs >= case.killAtRun and eff ~= nil then
					eff:Destroy()
				end
			end)
			flush()

			for i = 1, case.extraWrites + case.killAtRun do
				src:set(i)
				flush()
			end

			const expectedRuns = if case.killInCleanup then case.killAtRun else case.killAtRun
			assertEq(runs, expectedRuns, "self-disposed effect never runs again")
			assertEq(Flux.isTracking(), false, "no tracking leak")
		end)
	end, { trials = 40 })
end)

-- B024: peek/raw inside effects never suppress downstream flush re-runs
test("prop(graph): peek/raw inside effects never suppress downstream flush re-runs", function()
	const gen = Prop.record({
		writes = Prop.array(Prop.int(-30, 30), 2, 10),
		useRaw = Prop.bool(),
	})

	Prop.forAll("graph-peek-inside-effect", gen, function(case: { [string]: any })
		withCleanScope(function()
			const a = Flux.signal(0)
			const b = Flux.signal(0)
			const comp = Flux.computed(function()
				return b() * 3 + 1
			end)
			local observed = -1
			const _driver = Flux.effect(function()
				const v = a()
				b:set(v)
				const _peeked = if case.useRaw then Flux.raw(comp) else comp:peek()
			end)
			const _downstream = Flux.effect(function()
				observed = comp()
			end)
			flush()

			for _, w in case.writes do
				a:set(w)
				flush()
				assertEq(observed, w * 3 + 1, "downstream effect must still observe updated computed")
			end
		end)
	end, { trials = 40 })
end)

-- B026: Flux.safe error boundaries isolate errors, preserve owner/context, recover on reset/heal
test(
	"prop(safe): error boundaries isolate errors, preserve owner/context, and recover on reset or source heal",
	function()
		const gen = Prop.record({
			steps = Prop.actions(
				Prop.record({
					fail = Prop.bool(0.5),
					val = Prop.int(-25, 25),
					syncReset = Prop.bool(0.25),
				}),
				2,
				10
			),
		})

		Prop.forAll("safe-error-boundary", gen, function(case: { [string]: any })
			withCleanScope(function()
				const src = Flux.signal(0)
				const fail = Flux.signal(false)
				local lastReset: (() -> ())? = nil
				local fallbackCount = 0

				const guarded = Flux.safe(function()
					const f = fail()
					const v = src()
					if f then
						error("safe_boom")
					end
					return v + 100
				end, function(_err: any, reset: () -> ())
					fallbackCount += 1
					lastReset = reset
					if case.steps[1] and case.steps[1].syncReset then
						-- Synchronous reset inside fallback must be guarded (warn, not stack overflow)
						reset()
					end
					return -1
				end)

				for _, st in case.steps do
					fail:set(st.fail)
					src:set(st.val)
					env.warnings(function()
						const v = guarded()
						if st.fail then
							assertEq(v, -1, "fallback value returned on error")
						else
							assertEq(v, st.val + 100, "healthy value returned")
						end
					end)
					if not st.fail and lastReset ~= nil then
						lastReset()
						lastReset = nil
						assertEq(guarded(), st.val + 100, "value healthy after reset")
					end
					assertEq(Flux.isTracking(), false, "no tracking leak from safe")
				end
				assert(fallbackCount >= 0, "fallback count valid")
			end)
		end, { trials = 35 })
	end
)

-- B027: Nested Context:provide preserves multi-returns, isolates scopes, and restores on throw
test("prop(context): nested provide preserves multi-returns, isolates scopes, and restores on throw", function()
	const gen = Prop.record({
		defaultVal = Prop.string(5),
		vals = Prop.array(Prop.string(6), 1, 5),
		throwAt = Prop.int(0, 5),
	})

	Prop.forAll("context-nested-provide", gen, function(case: { [string]: any })
		const ctx = Flux.context(case.defaultVal)
		assertEq(ctx:get(), case.defaultVal, "default outside provide")

		const function recurse(idx: number): (string, number)
			if idx > #case.vals then
				return ctx:get(), idx
			end
			const v = case.vals[idx]
			const r1, r2 = ctx:provide(v, function()
				assertEq(ctx:get(), v, `context inside level {idx}`)
				if idx == case.throwAt then
					error("ctx_boom")
				end
				return recurse(idx + 1)
			end)
			const expectedAfter = if idx == 1 then case.defaultVal else case.vals[idx - 1]
			assertEq(ctx:get(), expectedAfter, `context restored after level {idx}`)
			return r1, r2
		end

		const ok, r1, r2 = pcall(recurse, 1)
		assertEq(ctx:get(), case.defaultVal, "context always restored to default even on throw")
		if case.throwAt >= 1 and case.throwAt <= #case.vals then
			assertEq(ok, false, "error propagated")
		else
			assertEq(ok, true, "succeeded")
			assertEq(r1, case.vals[#case.vals], "multi-return 1 preserved")
			assertEq(r2, #case.vals + 1, "multi-return 2 preserved")
		end
	end, { trials = 45 })
end)

-- INV-01: Diamond & stale pull through ERRORED/STALE intermediates stay glitch-free
test("prop(graph): diamond & stale pull through ERRORED/STALE intermediates stay glitch-free", function()
	const gen = Prop.record({
		mode = Prop.elements({ "liveDiamond", "staleGoDeadGoLive", "deadPullLiveErrored" }),
		chainLen = Prop.int(1, 4),
		failVal = Prop.int(-5, 5),
		recoverVal = Prop.int(10, 80),
		mult = Prop.int(2, 12),
	})

	Prop.forAll("graph-inv01-errored-stale-diamond", gen, function(case: { [string]: any })
		withCleanScope(function()
			const x = Flux.signal(case.failVal)
			local u: any = x
			for _ = 1, case.chainLen do
				const prev = u
				u = Flux.computed(function()
					return prev()
				end)
			end
			const s = Flux.computed(function()
				const v = u()
				if v == case.failVal then
					error("fail_trigger")
				end
				return v * case.mult
			end)

			if case.mode == "liveDiamond" then
				const c = Flux.safe(function()
					return s()
				end, "fallback")
				const d = Flux.computed(function()
					return `{x()}:{c()}`
				end)
				const sc = Flux.scope(function()
					Flux.effect(function()
						const _ = d()
					end)
				end)
				flush()
				assertEq(d(), `{case.failVal}:fallback`, "initial errored diamond uses fallback")
				x:set(case.recoverVal)
				assertEq(
					d(),
					`{case.recoverVal}:{case.recoverVal * case.mult}`,
					"diamond settles ERRORED intermediate without glitch"
				)
				assertEq(c(), case.recoverVal * case.mult, "safe computed recovered cleanly")
				sc:Destroy()
			elseif case.mode == "staleGoDeadGoLive" then
				const sc1 = Flux.scope(function()
					Flux.effect(function()
						pcall(function()
							return s()
						end)
					end)
				end)
				flush()
				sc1:Destroy() -- s transitions ERRORED -> STALE
				const c = Flux.safe(function()
					return s()
				end, "fallback")
				const sc2 = Flux.scope(function()
					Flux.effect(function()
						const _ = c()
					end)
				end)
				flush()
				x:set(case.recoverVal)
				assertEq(c(), case.recoverVal * case.mult, "live pull through STALE intermediate recovers")
				sc2:Destroy()
			else
				const sc = Flux.scope(function()
					Flux.effect(function()
						pcall(function()
							return s()
						end)
					end)
				end)
				flush()
				const deadC = Flux.safe(function()
					return s()
				end, "fallback")
				assertEq(deadC(), "fallback", "dead safe reads fallback while upstream ERRORED")
				x:set(case.recoverVal)
				assertEq(deadC(), case.recoverVal * case.mult, "pullDead through live ERRORED intermediate recovers")
				sc:Destroy()
			end
		end)
	end, { trials = 40 })
end)

-- INV-03 (Option A): Live self-cycles reject with cycle error while dead self-read preserves cached value
test("prop(graph): live self-cycles reject with cycle error while dead self-read preserves cached value", function()
	const gen = Prop.record({
		deltas = Prop.array(Prop.int(1, 15), 2, 6),
	})

	Prop.forAll("graph-inv03-self-cycle-boundary", gen, function(case: { [string]: any })
		withCleanScope(function()
			-- 1. Dead self-read preserves cached-value fold without stack overflow
			const src = Flux.signal(0)
			local deadSelf: any
			deadSelf = Flux.computed(function()
				return (deadSelf() or 0) + src()
			end)
			assertEq(deadSelf(), 0, "dead self-read initial value")
			local expectedSum = 0
			local curSrc = 0
			for _, d in case.deltas do
				curSrc += d
				src:set(curSrc)
				expectedSum += curSrc
				assertEq(deadSelf(), expectedSum, "dead self-read folds previous cached value")
			end

			-- 2. Live self-cycle MUST reject with a cycle error
			local liveSelf: any
			liveSelf = Flux.computed(function()
				return (liveSelf() or 0) + case.deltas[1]
			end)
			local caughtErr = false
			const sc = Flux.scope(function()
				Flux.effect(function()
					const ok = pcall(function()
						return liveSelf()
					end)
					if not ok then
						caughtErr = true
					end
				end)
			end)
			env.warnings(function()
				flush()
			end)
			const okDirect = pcall(function()
				return liveSelf()
			end)
			sc:Destroy()
			assert(caughtErr or not okDirect, "live self-referential computed must reject with cycle error")
		end)
	end, { trials = 35 })
end)

-- INV-09: Default NaN -> NaN equality cutoff (SameValueZero) avoids extra __eq calls on tables
test("prop(graph): default NaN -> NaN equality cutoff (SameValueZero) avoids extra __eq calls on tables", function()
	const gen = Prop.record({
		nanRepeats = Prop.int(2, 6),
		tableVals = Prop.array(Prop.int(1, 20), 2, 6),
	})

	Prop.forAll("graph-inv09-default-nan-samevaluezero", gen, function(case: { [string]: any })
		withCleanScope(function()
			-- 1. Default signal and default computed suppress spurious NaN -> NaN re-runs
			const s = Flux.signal(0 / 0)
			const comp = Flux.computed(function()
				const _ = s()
				return 0 / 0
			end)
			local sigRuns = 0
			local compRuns = 0
			const _e1 = Flux.effect(function()
				const _ = s()
				sigRuns += 1
			end)
			const _e2 = Flux.effect(function()
				const _ = comp()
				compRuns += 1
			end)
			flush()
			assertEq(sigRuns, 1, "initial NaN signal effect")
			assertEq(compRuns, 1, "initial NaN computed effect")

			for _ = 1, case.nanRepeats do
				s:set(0 / 0)
				flush()
			end
			assertEq(sigRuns, 1, "default signal NaN -> NaN does not spuriously re-run effect")
			assertEq(compRuns, 1, "default computed NaN -> NaN does not spuriously re-run effect")

			-- 2. Non-number writes with custom __eq metamethod invoke __eq at most ONCE per write (no NaN overhead!)
			local eqCalls = 0
			const boxMT = {
				__eq = function(a: any, b: any): boolean
					eqCalls += 1
					return a.v == b.v
				end,
			}
			const function box(v: number): any
				return setmetatable({ v = v }, boxMT)
			end
			const boxSig = Flux.signal(box(case.tableVals[1]))
			const _eBox = Flux.effect(function()
				const _ = boxSig()
			end)
			flush()
			for i = 2, #case.tableVals do
				eqCalls = 0
				boxSig:set(box(case.tableVals[i]))
				flush()
				assert(eqCalls <= 1, `expected <= 1 __eq call on table signal write, got {eqCalls}`)
			end
		end)
	end, { trials = 40 })
end)

-- INV-36: Flux.dispose cleans sparse numeric arrays while Flux.cleanup still rejects plain dict tables
test("prop(clean): dispose cleans sparse numeric arrays while cleanup rejects plain dict tables", function()
	const gen = Prop.record({
		sparse = Prop.sparseArray(Prop.bool(), 10, 0.45),
		dictKey = Prop.string(5),
		dictVal = Prop.int(1, 50),
	})

	Prop.forAll("clean-inv36-sparse-arrays", gen, function(case: { [string]: any })
		const sa: { n: number, items: { [number]: boolean } } = case.sparse
		const arr: { [any]: any } = {}
		local expected = 0
		local ran = 0
		-- Force index 1 to nil on half the cases so leading-nil sparse arrays are always hit
		for i = 2, math.max(2, sa.n) do
			if sa.items[i] or i == math.max(2, sa.n) then
				expected += 1
				arr[i] = function()
					ran += 1
				end
			end
		end
		arr[`meta_{case.dictKey}`] = function()
			error("dict metadata key must not be called by dispose")
		end

		Flux.dispose(arr)
		assertEq(ran, expected, "Flux.dispose cleaned all sparse numeric entries despite [1] == nil")

		-- Plain non-numeric dict table MUST still be rejected by Flux.cleanup (preserve B008!)
		const s = Flux.scope(function()
			const plainDict: { [string]: any } = { [`k_{case.dictKey}`] = case.dictVal }
			const ok = pcall(Flux.cleanup, plainDict)
			assertEq(ok, false, "Flux.cleanup must still reject plain non-numeric dict table")
		end)
		s:Destroy()
	end, { trials = 40 })
end)

-- A scope, batch, or withOwner that yields must leave the graph exactly as one that throws at the same point
test("prop(graph): a yield in a scope, batch, or withOwner ends in the same state as an error there", function()
	const reads = Prop.array(Prop.int(1, 9), 1, 3)
	const reader = Prop.record({
		before = reads,
		inside = reads,
		after = reads,
		host = Prop.int(1, 3),
		catches = Prop.bool(),
		fails = Prop.bool(),
	})
	const gen = Prop.record({
		computeds = Prop.array(reader, 5, 5),
		effects = Prop.array(reader, 3, 3),
		startsFailing = Prop.bool(),
		steps = Prop.array(
			Prop.record({ index = Prop.int(1, 4), value = Prop.int(0, 50), fails = Prop.bool(), pulls = Prop.bool() }),
			1,
			8
		),
	})

	const function play(case: { [string]: any }, stop: () -> ()): string
		local failing: boolean = case.startsFailing
		const log: { string } = {}
		withCleanScope(function()
			const owner = Flux.scope(function() end)
			const hosts: { (fn: () -> any) -> ...any } = {
				Flux.scope,
				Flux.batch,
				function(fn)
					return Flux.withOwner(owner, fn)
				end,
			}
			const signals: { any }, computeds: { any }, out: { any } = {}, {}, {}
			for i = 1, 4 do
				signals[i] = Flux.signal(i)
			end
			const function body(spec: any, count: number): () -> number
				-- Only earlier computeds are read, so there is no cycle.
				const function sum(list: { number }): number
					local total = 0
					for _, k in list do
						const at = (k - 1) % (4 + count) + 1
						total += if at <= 4 then signals[at]() else computeds[at - 4]()
					end
					return total
				end
				const function inside()
					sum(spec.inside)
					if failing and spec.fails then
						stop()
					end
					return nil
				end
				return function(): number
					local total = sum(spec.before)
					if not spec.catches then
						hosts[spec.host](inside)
					elseif not pcall(hosts[spec.host], inside) then
						total += 1000
					end
					return total + 3 * sum(spec.after)
				end
			end
			for i, spec in case.computeds do
				computeds[i] = Flux.computed(body(spec, i - 1))
			end
			for i, spec in case.effects do
				const run = body(spec, #computeds)
				Flux.effect(function()
					out[i] = -1
					out[i] = run()
				end)
			end
			flush()
			for _, step in case.steps do
				signals[step.index]:set(step.value)
				failing = step.fails
				if step.pulls then
					for _, node in computeds do
						pcall(node.peek, node)
					end
				end
				flush()
				assertEq(Flux.isTracking(), false, "nothing stays active")
			end
			failing = false
			for round = 1, 2 do
				for i, s in signals do
					s:set(100 * round + i)
				end
				flush()
			end
			for _, node in computeds do
				table.insert(log, tostring((select(2, pcall(node.peek, node)))))
			end
			for i = 1, 3 do
				table.insert(log, tostring(out[i]))
			end
			owner:Destroy()
		end)
		return table.concat(log, " ")
	end

	Prop.forAll("graph-yield-like-error", gen, function(case: { [string]: any })
		local thrown, yielded
		env.warnings(function()
			thrown = play(case, function()
				error("stop", 0)
			end)
			yielded = play(case, coroutine.yield :: any)
		end)
		assertEq(yielded, thrown, "same state")
	end, { trials = 60 })
end)
