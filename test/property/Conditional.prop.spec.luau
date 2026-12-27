--!strict
--[[
Property-based tests for Flux Conditional, For mappers, and Selector (Bugs B029-B041).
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

-- B029, B030, B031: forValue handles false, NaN, nil holes, and duplicates without crashing
test("prop(conditional): forValue handles false, NaN, nil holes, and duplicates without crashing", function()
	const itemGen = Prop.oneOf({
		Prop.constant(false) :: any,
		Prop.constant(true) :: any,
		Prop.constant(0 / 0) :: any,
		Prop.int(-5, 5) :: any,
		Prop.elements({ "a", "b", "c" }) :: any,
	})
	const gen = Prop.array(Prop.sparseArray(itemGen, 8, 0.25), 2, 8)

	Prop.forAll("conditional-forValue-edge-items", gen, function(frames: { { n: number, items: { [number]: any } } })
		withCleanScope(function()
			const src = Flux.signal({} :: { any })
			local builds = 0
			local cleanups = 0
			const mapped = Flux.forValue(src, function(_idx: any, v: any)
				builds += 1
				Flux.cleanup(function()
					cleanups += 1
				end)
				return { val = v, id = builds }
			end)

			for _, frame in frames do
				src:set(frame.items)
				local out: { any } = {}
				env.warnings(function()
					out = mapped()
				end)
				-- Check that boolean `false` (when present) was NOT dropped as nil
				local hasFalse = false
				for _, v in frame.items do
					if v == false then
						hasFalse = true
						break
					end
				end
				if hasFalse then
					local foundFalse = false
					for _, row in out do
						if row.val == false then
							foundFalse = true
							break
						end
					end
					assert(foundFalse, "boolean false must be mapped, not skipped as nil")
				end
			end
			mapped:Destroy()
			assertEq(cleanups, builds, "every built row cleaned up exactly once")
		end)
	end, { trials = 40 })
end)

-- B032, B038: show / showKeyed / switch preserve branch identity, LIFO cleanup, and sync frame-0 mount
test(
	"prop(conditional): show/showKeyed/switch preserve branch identity, LIFO cleanup, and sync frame-0 mount",
	function()
		const gen = Prop.record({
			keys = Prop.array(Prop.elements({ "a", "b", "c", "other" }), 2, 12),
			cleanupsPerBranch = Prop.int(2, 5),
		})

		Prop.forAll("conditional-switch-lifo-sync", gen, function(case: { [string]: any })
			withCleanScope(function()
				const keySig = Flux.signal(case.keys[1])
				const cleanupLog: { number } = {}
				local expectedLifo: { number } = {}

				const function makeBranch(tag: string)
					return function()
						expectedLifo = {}
						for i = 1, case.cleanupsPerBranch do
							table.insert(expectedLifo, 1, i) -- child scopes dispose in LIFO order
							Flux.scope(function()
								Flux.cleanup(function()
									table.insert(cleanupLog, i)
								end)
							end)
						end
						return `branch:{tag}`
					end
				end

				const sw = Flux.switch(keySig)({
					a = makeBranch("a"),
					b = makeBranch("b"),
					[Flux.otherwise] = makeBranch("otherwise"),
				})

				-- Frame 0 sync mount BEFORE flush()!
				const initTag = if case.keys[1] == "a" or case.keys[1] == "b" then case.keys[1] else "otherwise"
				assertEq(sw:peek(), `branch:{initTag}`, "switch mounts synchronously on frame 0")

				local prevTag = initTag
				for i = 2, #case.keys do
					const nextKey = case.keys[i]
					const nextTag = if nextKey == "a" or nextKey == "b" then nextKey else "otherwise"
					const prevLifo = table.clone(expectedLifo)
					table.clear(cleanupLog)
					keySig:set(nextKey)
					flush()
					assertEq(sw(), `branch:{nextTag}`, "switched branch output matches")
					if nextTag ~= prevTag then
						assertEq(#cleanupLog, #prevLifo, "previous branch ran all cleanups")
						for j = 1, #prevLifo do
							assertEq(cleanupLog[j], prevLifo[j], `LIFO cleanup order at pos {j}`)
						end
					end
					prevTag = nextTag
				end
			end)
		end, { trials = 40 })
	end
)

-- B033: Mapper errors clean up partial row nodes, restore tracking, and recover
test("prop(conditional): mapper errors clean up partial row nodes, restore tracking, and recover", function()
	const gen = Prop.record({
		items = Prop.array(Prop.int(1, 20), 2, 8),
		failAt = Prop.int(1, 8),
		failInKeyOf = Prop.bool(),
	})

	Prop.forAll("conditional-mapper-error-recovery", gen, function(case: { [string]: any })
		withCleanScope(function()
			const src = Flux.signal(case.items)
			local shouldFail = true
			local allocs = 0
			local cleanups = 0

			const mapped = Flux.forKey(src, function(item: number)
				if shouldFail and case.failInKeyOf and item == case.items[math.min(case.failAt, #case.items)] then
					error("keyOf_boom")
				end
				return `k{item}`
			end, function(_idx: any, itemSig: any)
				allocs += 1
				Flux.cleanup(function()
					cleanups += 1
				end)
				if shouldFail and not case.failInKeyOf and allocs == math.min(case.failAt, #case.items) then
					error("mapFn_boom")
				end
				return itemSig() * 10
			end)

			env.warnings(function()
				const ok1 = pcall(function()
					return mapped()
				end)
				assertEq(ok1, false, "throwing mapper propagates error")
			end)
			assertEq(Flux.isTracking(), false, "tracking restored after mapper error")

			-- Now heal and re-trigger
			shouldFail = false
			src:set(table.clone(case.items))
			local res: any = nil
			env.warnings(function()
				res = mapped()
			end)
			assert(type(res) == "table", "recovered mapper returns table")
			mapped:Destroy()
			assertEq(cleanups, allocs, "all allocated rows (including failed row's cleanups) cleaned up")
		end)
	end, { trials = 40 })
end)

-- B034: Mid-build teardown across show/switch/presence/mappers leaks zero scopes
test("prop(conditional): mid-build teardown across show/switch/presence/mappers leaks zero scopes", function()
	const gen = Prop.record({
		kind = Prop.elements({ "show", "switch", "presence", "forKey", "forIndex", "emptyFallback" }),
		throwAfterDestroy = Prop.bool(),
	})

	Prop.forAll("conditional-mid-build-teardown", gen, function(case: { [string]: any })
		withCleanScope(function()
			local cleaned = 0
			local handle: any = nil

			const function evilBody()
				Flux.cleanup(function()
					cleaned += 1
				end)
				if handle ~= nil then
					handle:Destroy()
				end
				if case.throwAfterDestroy then
					error("mid_build_err")
				end
				return "leaked"
			end

			const trigger = Flux.signal(false)
			if case.kind == "show" then
				handle = Flux.show(trigger, evilBody)
				trigger:set(true)
			elseif case.kind == "switch" then
				handle = Flux.switch(trigger)({ [true] = evilBody })
				trigger:set(true)
			elseif case.kind == "presence" then
				handle = Flux.presence(trigger, function()
					return evilBody()
				end)
				trigger:set(true)
			elseif case.kind == "forKey" then
				const list = Flux.signal({} :: { number })
				handle = Flux.forKey(list, function(x: number)
					return x
				end, function()
					return evilBody()
				end)
				list:set({ 1, 2 })
				pcall(function()
					return handle()
				end)
			elseif case.kind == "forIndex" then
				const list = Flux.signal({} :: { number })
				handle = Flux.forIndex(list, function()
					return evilBody()
				end)
				list:set({ 1, 2 })
				pcall(function()
					return handle()
				end)
			else
				const list = Flux.signal({ 1 } :: { number })
				handle = Flux.forKey(list, function(x: number)
					return x
				end, function(v: any)
					return v()
				end, evilBody)
				const _ = handle()
				list:set({})
				pcall(function()
					return handle()
				end)
			end
			env.warnings(function()
				flush()
			end)
			assertEq(Flux.isTracking(), false, "no tracking leak after mid-build teardown")
			assert(cleaned >= 1, "half-built branch cleanup must run immediately on mid-build Destroy")
		end)
	end, { trials = 35 })
end)

-- B035, B039: Presence state machine resists rapid hide/show races and stale done callbacks
test("prop(conditional): presence state machine resists rapid hide/show races and stale done callbacks", function()
	const gen = Prop.record({
		initShow = Prop.bool(),
		actions = Prop.actions(
			Prop.record({
				kind = Prop.elements({ "show", "hide", "doneLatest", "doneStale", "flush" }),
				val = Prop.int(1, 50),
			}),
			4,
			20
		),
	})

	Prop.forAll("conditional-presence-fsm", gen, function(case: { [string]: any })
		withCleanScope(function()
			const src = Flux.signal(if case.initShow then 1 else false :: any)
			const staleDones: { () -> () } = {}
			local liveBranches = 0
			local latestDone: (() -> ())? = nil
			local latestExiting: any = nil
			local latestValNode: any = nil
			local expectedMounted = case.initShow
			local expectedExiting = false
			local lastTruthy = if case.initShow then 1 else nil

			const pres = Flux.presence(src, function(exiting: any, done: () -> (), value: any)
				liveBranches += 1
				latestExiting = exiting
				latestDone = done
				latestValNode = value
				table.insert(staleDones, done)
				Flux.cleanup(function()
					liveBranches -= 1
				end)
				return { exiting = exiting, value = value }
			end)

			-- Frame-0 sync check
			assertEq(pres:peek() ~= nil, case.initShow, "presence frame-0 sync mount")

			for _, act in case.actions do
				if act.kind == "show" then
					src:set(act.val)
					lastTruthy = act.val
					flush()
					expectedMounted = true
					expectedExiting = false
				elseif act.kind == "hide" then
					src:set(false)
					flush()
					if expectedMounted then
						expectedExiting = true
					end
				elseif act.kind == "doneLatest" then
					if latestDone ~= nil then
						latestDone()
						flush()
						if expectedMounted and expectedExiting then
							expectedMounted = false
							expectedExiting = false
						end
					end
				elseif act.kind == "doneStale" then
					-- Calling an older done() from an earlier mount must NEVER kill the current branch
					if #staleDones >= 2 then
						staleDones[1]()
						flush()
					end
				elseif act.kind == "flush" then
					flush()
				end

				assertEq(liveBranches, if expectedMounted then 1 else 0, "exact live branch count")
				assertEq(pres() ~= nil, expectedMounted, "presence output presence matches model")
				if expectedMounted then
					assertEq(latestExiting:peek(), expectedExiting, "exiting signal matches model")
					assertEq(Flux.untrack(latestValNode), lastTruthy, "narrowed lastValid value matches model")
				end
			end
		end)
	end, { trials = 45 })
end)

-- B036: Selector handles nil/NaN/false/custom-equals keys and matches oracle
test("prop(conditional): selector handles nil/NaN/false/custom-equals keys and matches oracle", function()
	const keyPool = { nil :: any, 0 / 0, false, true, 0, 1, 2, "x", "y" }
	const gen = Prop.record({
		useCustomEq = Prop.bool(),
		sequence = Prop.array(Prop.int(1, #keyPool), 3, 15),
	})

	Prop.forAll("conditional-selector-oracle", gen, function(case: { [string]: any })
		withCleanScope(function()
			const src = Flux.signal(keyPool[case.sequence[1]])
			const customEq = function(a: any, b: any): boolean
				return a == b or (a ~= a and b ~= b)
			end
			const sel = if case.useCustomEq then Flux.selector(src, customEq) else Flux.selector(src)

			const observed: { [number]: boolean } = {}
			for idx = 1, #keyPool do
				const k = keyPool[idx]
				const _e = Flux.effect(function()
					observed[idx] = sel(k)
				end)
			end
			flush()

			for _, seqIdx in case.sequence do
				const cur = keyPool[seqIdx]
				src:set(cur)
				flush()
				for idx = 1, #keyPool do
					const k = keyPool[idx]
					const expected = if case.useCustomEq then customEq(cur, k) else (cur == k)
					assertEq(sel(k), expected, `selector direct read for slot {idx}`)
					assertEq(observed[idx], expected, `selector reactive effect for slot {idx}`)
				end
			end

			-- Reading a destroyed selector must error cleanly
			sel:Destroy()
			const okAfter = pcall(function()
				return sel("x")
			end)
			assertEq(okAfter, false, "reading destroyed selector must error")
		end)
	end, { trials = 40 })
end)

-- B037, B040: forKey / forIndex match functional oracle across mutations, empty fallbacks, and NaN keys
test(
	"prop(conditional): forKey/forIndex match functional oracle across mutations, empty fallbacks, and NaN keys",
	function()
		const rowGen = Prop.record({
			id = Prop.oneOf({ Prop.int(1, 6) :: any, Prop.constant(0 / 0) :: any }),
			label = Prop.int(-20, 20),
		})
		const gen = Prop.array(Prop.array(rowGen, 0, 6), 2, 10)

		Prop.forAll("conditional-forKey-forIndex-oracle", gen, function(frames: { { { [string]: any } } })
			withCleanScope(function()
				const src = Flux.signal(frames[1])
				local emptyActive = 0
				local rowBuilds = 0
				local rowCleanups = 0

				const keyed = Flux.forKey(src, function(item: { [string]: any })
					return item.id
				end, function(_idx: any, itemSig: any)
					rowBuilds += 1
					Flux.cleanup(function()
						rowCleanups += 1
					end)
					return {
						id = itemSig:peek().id,
						readLabel = function()
							return itemSig().label
						end,
					}
				end, function()
					emptyActive += 1
					Flux.cleanup(function()
						emptyActive -= 1
					end)
					return "EMPTY"
				end)

				const indexed = Flux.forIndex(src, function(index: number, itemSig: any)
					return {
						index = index,
						readLabel = function()
							return itemSig().label
						end,
					}
				end)

				for _, frame in frames do
					src:set(frame)
					local kOut: { any } = {}
					env.warnings(function()
						kOut = keyed()
					end)
					const iOut = indexed()
					if #frame == 0 then
						assertEq(emptyActive, 1, "empty fallback active when list empty")
						assertEq(#kOut, 1, "empty fallback returned")
						assertEq(kOut[1], "EMPTY", "empty fallback value")
					else
						assertEq(emptyActive, 0, "empty fallback inactive when list non-empty")
						assertEq(#iOut, #frame, "forIndex length matches")
						for i = 1, #frame do
							assertEq(iOut[i].readLabel(), frame[i].label, `forIndex[{i}] label`)
						end
					end
				end

				keyed:Destroy()
				indexed:Destroy()
				assertEq(emptyActive, 0, "empty fallback cleaned up on Destroy")
				assertEq(rowCleanups, rowBuilds, "all keyed rows cleaned up on Destroy")
			end)
		end, { trials = 40 })
	end
)

-- B041: pick / fallback and NaN-keyed showKeyed / switch uphold exact value semantics
test("prop(conditional): pick/fallback and NaN-keyed showKeyed/switch uphold exact value semantics", function()
	const valGen = Prop.oneOf({
		Prop.constant(nil) :: any,
		Prop.constant(false) :: any,
		Prop.constant(true) :: any,
		Prop.constant(0) :: any,
		Prop.constant(0 / 0) :: any,
		Prop.int(-10, 10) :: any,
		Prop.string(4) :: any,
	})
	const gen = Prop.record({
		conds = Prop.array(valGen, 2, 10),
		whenTrue = Prop.int(1, 100),
		whenFalse = Prop.int(-100, -1),
		defaultVal = Prop.string(5),
	})

	Prop.forAll("conditional-pick-fallback-nan", gen, function(case: { [string]: any })
		withCleanScope(function()
			const src = Flux.signal(case.conds[1])
			const picked = Flux.pick(src, case.whenTrue, case.whenFalse)
			const fb = Flux.fallback(src, case.defaultVal)
			local skBuilds = 0
			const sk = Flux.showKeyed(src, function(v: any)
				skBuilds += 1
				return { v = v(), build = skBuilds }
			end)

			for _, v in case.conds do
				src:set(v)
				flush()
				assertEq(picked(), if v then case.whenTrue else case.whenFalse, "pick matches Lua truthiness")
				assertEq(fb(), if v == nil then case.defaultVal else v, "fallback replaces ONLY nil, not false")
				const skVal = sk()
				if v then
					assert(skVal ~= nil, "showKeyed mounts for truthy value (including NaN)")
				else
					assertEq(skVal, nil, "showKeyed unmounts for falsy value")
				end
			end
		end)
	end, { trials = 40 })
end)

-- INV-21: forIndex and forKey on sparse/dict tables never leak deleted keys past #prev
test("prop(conditional): forIndex and forKey on sparse/dict tables never leak deleted keys past #prev", function()
	const gen = Prop.record({
		prefixLen = Prop.int(1, 3),
		sparseIdx = Prop.int(5, 10),
		hasExtraA = Prop.bool(),
		hasExtraB = Prop.bool(),
		dropSparse = Prop.bool(),
		dropExtraA = Prop.bool(),
		dropExtraB = Prop.bool(),
	})

	Prop.forAll("conditional-inv21-sparse-dict-deletion", gen, function(case: { [string]: any })
		withCleanScope(function()
			const initIdx: { [any]: any } = {}
			const initKey: { [any]: any } = {}
			for i = 1, case.prefixLen do
				initIdx[i] = `p{i}`
				initKey[i] = { id = `p{i}` }
			end
			initIdx[case.sparseIdx] = "sparse_val"
			initKey[case.sparseIdx] = { id = "sparse_id" }
			if case.hasExtraA then
				initIdx.extraA = "a_val"
				initKey.extraA = { id = "a_id" }
			end
			if case.hasExtraB then
				initIdx.extraB = "b_val"
				initKey.extraB = { id = "b_id" }
			end

			const idxSrc = Flux.signal(initIdx)
			const keySrc = Flux.signal(initKey)
			const mappedIdx = Flux.forIndex(idxSrc, function(i: any, v: any)
				return `{i}:{v()}`
			end)
			const mappedKey = Flux.forKey(keySrc, function(v: any)
				return v.id
			end, function(_i: any, v: any)
				return v().id
			end)

			const r1: any = mappedIdx()
			const k1: any = mappedKey()
			assertEq(r1[case.sparseIdx], `{case.sparseIdx}:sparse_val`, "initial sparse index mapped")
			assertEq(k1[case.sparseIdx], "sparse_id", "initial sparse key mapped")

			-- Now keep prefix 1..prefixLen IDENTICAL while deleting selected sparse/dict keys beyond #prev!
			const nextIdx: { [any]: any } = {}
			const nextKey: { [any]: any } = {}
			for i = 1, case.prefixLen do
				nextIdx[i] = `p{i}`
				nextKey[i] = { id = `p{i}` }
			end
			if not case.dropSparse then
				nextIdx[case.sparseIdx] = "sparse_val"
				nextKey[case.sparseIdx] = { id = "sparse_id" }
			end
			if case.hasExtraA and not case.dropExtraA then
				nextIdx.extraA = "a_val"
				nextKey.extraA = { id = "a_id" }
			end
			if case.hasExtraB and not case.dropExtraB then
				nextIdx.extraB = "b_val"
				nextKey.extraB = { id = "b_id" }
			end

			idxSrc:set(nextIdx)
			keySrc:set(nextKey)
			const r2: any = mappedIdx()
			const k2: any = mappedKey()

			for key in r2 do
				assert(nextIdx[key] ~= nil, `forIndex leaked deleted key {tostring(key)}`)
			end
			for key in nextIdx do
				assertEq(r2[key], `{key}:{nextIdx[key]}`, `forIndex preserved live key {tostring(key)}`)
			end
			for key in k2 do
				assert(nextKey[key] ~= nil, `forKey leaked deleted key {tostring(key)}`)
			end
			for key in nextKey do
				assertEq(k2[key], nextKey[key].id, `forKey preserved live key {tostring(key)}`)
			end
		end)
	end, { trials = 40 })
end)

-- Drives forValue and forKey with random edits on a signal list and on a store list, comparing every row with a plain
-- model: what it shows, where it sits, whether it was kept, and that each removed row is cleaned up exactly once.
test("prop(conditional): list rows match a plain model across random edits to signals and stores", function()
	const op = Prop.record({
		kind = Prop.elements({
			"swap",
			"insert",
			"remove",
			"readd",
			"replace",
			"refresh",
			"reverse",
			"shift",
			"all",
			"undo",
			"none",
		}),
		a = Prop.int(1, 60),
		b = Prop.int(1, 60),
		both = Prop.bool(),
	})
	const gen = Prop.record({
		size = Prop.elements({ 0, 1, 3, 12, 40 }),
		keyed = Prop.bool(),
		store = Prop.bool(),
		-- Rows may all map to one value, which leaves the output unchanged while the rows behind it change.
		sameOutput = Prop.bool(0.3),
		ops = Prop.array(op, 1, 12),
	})
	Prop.forAll("conditional-list-model", gen, function(case: any)
		withCleanScope(function()
			local nextId = 0
			const function newRow(id: number?): any
				if id == nil then
					nextId += 1
				end
				return { id = id or nextId, text = `t{nextId}` }
			end
			const initial: { any } = {}
			for i = 1, case.size do
				initial[i] = newRow()
			end
			const holder: any = if case.store then Flux.store({ rows = table.clone(initial) }) else nil
			const src: any = if case.store then nil else Flux.signal(table.clone(initial))
			local model, previous = table.clone(initial), table.clone(initial)
			local mounts, cleanups = 0, 0
			const live: { [any]: boolean } = {}
			const function mount(index: any, item: () -> any): any
				mounts += 1
				const row = { mount = mounts, index = index, item = item }
				live[row] = true
				Flux.cleanup(function()
					assert(live[row], "a row is cleaned up once")
					live[row] = nil
					cleanups += 1
				end)
				return if case.sameOutput then "row" else row
			end
			const source = if case.store
				then function()
					return holder.rows
				end
				else src
			const mapped = if case.keyed
				then Flux.forKey(source, function(row: any)
					return row.id
				end, mount)
				else Flux.forValue(source, function(index: any, row: any)
					return mount(index, function()
						return row
					end)
				end)
			local out: any = nil
			Flux.effect(function()
				out = mapped()
			end)
			flush()

			local kept: { [any]: any } = {}
			const function check(step: string)
				const nextKept: { [any]: any } = {}
				assertEq(#out, #model, `{step}: row count`)
				const byIndex: { [number]: any } = {}
				for row in live do
					byIndex[row.index()] = row
				end
				for i, raw in model do
					const row = byIndex[i]
					assert(row ~= nil, `{step}: row {i} is mounted`)
					assertEq(out[i], if case.sameOutput then "row" else row, `{step}: output at {i}`)
					const shown = row.item()
					assertEq(shown.id, raw.id, `{step}: id at {i}`)
					assertEq(shown.text, raw.text, `{step}: text at {i}`)
					if case.store then
						assertEq(shown, holder.rows[i], `{step}: row {i} holds the live proxy`)
					end
					-- A keyed row outlives its item. A forValue row on a store lives as long as the item's proxy.
					const identity = if case.keyed then raw.id else raw
					if kept[identity] ~= nil and (case.keyed or not case.store) then
						assertEq(row, kept[identity], `{step}: row {i} was kept`)
					end
					nextKept[identity] = row
				end
				assertEq(mounts - cleanups, #model, `{step}: only listed rows are mounted`)
				kept = nextKept
			end
			check("mount")

			for step, o in case.ops do
				const n = #model
				const a, b = if n > 0 then (o.a - 1) % n + 1 else 0, if n > 0 then (o.b - 1) % n + 1 else 0
				const nextModel = table.clone(if o.kind == "undo" then previous else model)
				if o.kind == "insert" then
					table.insert(nextModel, (o.a - 1) % (n + 1) + 1, newRow())
				elseif n > 0 then
					if o.kind == "swap" then
						nextModel[a], nextModel[b] = nextModel[b], nextModel[a]
					elseif o.kind == "remove" then
						table.remove(nextModel, a)
					elseif o.kind == "readd" then
						table.insert(nextModel, (o.b - 1) % n + 1, table.remove(nextModel, a))
					elseif o.kind == "replace" then
						nextModel[a] = newRow()
					elseif o.kind == "refresh" then
						nextModel[a] = newRow(nextModel[a].id)
						nextModel[a].text ..= "!"
					elseif o.kind == "shift" then
						table.remove(nextModel, 1)
					elseif o.kind == "reverse" then
						for i = 1, n do
							nextModel[i] = model[n + 1 - i]
						end
					elseif o.kind == "all" then
						for i = 1, n do
							nextModel[i] = newRow()
						end
					end
				end
				if case.store then
					const rows = holder.rows
					if o.kind == "readd" and n > 0 then
						const raw = Flux.Store.unwrap(Flux.Store.remove(rows, a))
						Flux.Store.insert(rows, (o.b - 1) % n + 1, raw)
					elseif (o.kind == "remove" or o.kind == "shift") and n > 0 then
						Flux.Store.remove(rows, if o.kind == "shift" then 1 else a)
					elseif o.kind == "insert" then
						const at = (o.a - 1) % (n + 1) + 1
						Flux.Store.insert(rows, at, nextModel[at])
					else
						holder.rows = table.clone(nextModel)
					end
				else
					src:set(table.clone(nextModel))
				end
				previous, model = model, nextModel
				if not o.both then
					flush()
					check(`{step} {o.kind}`)
				end
			end
			flush()
			check("end")
		end)
	end, { trials = 300 })
end)
