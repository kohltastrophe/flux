--!nonstrict
const env = if game
	then require(game:GetService("ReplicatedStorage"):WaitForChild("Flux.lib"):WaitForChild("env")) :: any
	else require("../lib/env") :: any
const Model = if game
	then require(game:GetService("ReplicatedStorage"):WaitForChild("Flux.lib"):WaitForChild("Model")) :: any
	else require("../lib/Model") :: any

const Flux = env.Flux
const sert = env.sert
const test = sert.test
const expect = sert
const new = Flux
const flush = Flux.flush

test("show · a throwing component is warned and does not strand tracking", function()
	const cond = Flux.signal(false)
	const node = Flux.show(cond, function()
		error("component boom")
	end)
	cond:set(true)
	const warnings = env.warnings(flush)
	expect(#warnings == 1, `the build error was warned once, got {#warnings}`)
	const probe = Flux.signal(1)
	local seen = 0
	const e = Flux.effect(function()
		probe()
		seen += 1
	end)
	flush()
	probe:set(2)
	flush()
	expect(seen == 2, "tracking restored after a throwing component")
	expect(node() == nil, "output is nil after the failed build")
	e:Destroy()
	node:Destroy()
end)

test("show · the value accessor tracks the live condition without remounting", function()
	const user = Flux.signal({ name = "Ada" })
	local builds, seen = 0, nil
	const node = Flux.show(user, function(value)
		builds += 1
		Flux.effect(function()
			seen = value().name
		end)
		return "panel"
	end)
	flush()
	expect(builds == 1 and seen == "Ada", "mounted once; accessor effect saw the initial value")

	user:set({ name = "Grace" })
	flush()
	expect(builds == 1, "no rebuild across a truthy -> truthy change")
	expect(seen == "Grace", "accessor effect re-ran with the live value")
	node:Destroy()
end)

test("switch · the default branch value accessor tracks the live unmatched value", function()
	const route = Flux.signal("home")
	local defaultBuilds, seen = 0, {}
	const node = Flux.switch(route)({
		home = function(value)
			return "home:" .. value()
		end,
		[Flux.otherwise] = function(value)
			defaultBuilds += 1
			Flux.effect(function()
				seen[#seen + 1] = value()
			end)
			return "default"
		end,
	})
	flush()
	expect(node() == "home:home", "keyed branch value() returns the matched key")

	route:set("about")
	flush()
	route:set("contact")
	flush()
	expect(defaultBuilds == 1, "the one default mount is reused across unmatched values")
	expect(table.concat(seen, ",") == "about,contact", "default accessor tracked each live unmatched value")
	node:Destroy()
end)

test("show and switch · mount, swap and unmount real instances under a parent", function()
	const cond, key = Flux.signal(true), Flux.signal("red")
	const cases = {
		{
			"show",
			function()
				return Flux.show(cond, function()
					return Flux.new("Frame")({ Name = "Branch" })
				end)
			end,
			{ "Branch" },
			function()
				cond:set(false)
			end,
			{},
		},
		{
			"switch",
			function()
				return Flux.switch(key)({
					red = function()
						return Flux.new("Frame")({ Name = "Red" })
					end,
					blue = function()
						return Flux.new("Frame")({ Name = "Blue" })
					end,
				})
			end,
			{ "Red" },
			function()
				key:set("blue")
			end,
			{ "Blue" },
		},
	}
	const function names(parent)
		const list = {}
		for _, child in parent:GetChildren() do
			table.insert(list, child.Name)
		end
		return list
	end
	for _, case in cases do
		local root
		const s = Flux.scope(function()
			root = Flux.new("Frame")({ Name = "Root", case[2]() })
		end)
		flush()
		expect.eq(names(root), case[3], `{case[1]}: mounted under the parent`)
		case[4]()
		flush()
		expect.eq(names(root), case[5], `{case[1]}: after the change`)
		expect.eq(
			env.warnings(function()
				s:Destroy()
			end),
			{},
			`{case[1]}: unmounts without a warning`
		)
	end
end)

test("presence · an exit keeps the branch mounted until done", function()
	const visible = Flux.signal(true)
	local exitingNode, finish
	local builds, cleaned = 0, 0
	const node = Flux.presence(visible, function(exiting, done)
		builds += 1
		exitingNode, finish = exiting, done
		Flux.cleanup(function()
			cleaned += 1
		end)
		return { tag = "P" }
	end)
	flush()
	expect(node().tag == "P" and builds == 1 and exitingNode() == false, "mounted and not exiting")

	finish()
	flush()
	expect(node() ~= nil and cleaned == 0, "done() outside an exit is ignored")

	visible:set(false)
	flush()
	expect(exitingNode() == true, "a falsy condition starts the exit")
	expect(node().tag == "P" and cleaned == 0, "the branch stays mounted while exiting")

	finish()
	flush()
	expect(node() == nil and cleaned == 1, "done() unmounts the branch")

	visible:set(true)
	flush()
	expect(builds == 2 and node().tag == "P", "turning truthy again mounts a fresh branch")
	node:Destroy()
end)

test("presence · re-entering during an exit reverses it", function()
	const visible = Flux.signal(true)
	local exitingNode, finish
	local builds = 0
	const node = Flux.presence(visible, function(exiting, done)
		builds += 1
		exitingNode, finish = exiting, done
		return "P"
	end)
	flush()
	visible:set(false)
	flush()

	finish()
	visible:set(true)
	flush()
	expect(builds == 1 and node() == "P", "the same branch stays; the stale done() is dropped")
	expect(exitingNode() == false, "exiting flips back")

	visible:set(false)
	flush()
	flush()
	expect(exitingNode() == true and node() == "P", "a new exit waits for its own done()")
	finish()
	flush()
	expect(node() == nil, "which unmounts")
	node:Destroy()
end)

test("presence · done() from a branch effect unmounts on the same flush", function()
	const visible = Flux.signal(true)
	local cleaned = 0
	const node = Flux.presence(visible, function(exiting, done)
		Flux.effect(function()
			if exiting() then
				done()
			end
		end)
		Flux.cleanup(function()
			cleaned += 1
		end)
		return "P"
	end)
	flush()
	visible:set(false)
	flush()
	expect(node() == nil and cleaned == 1, "unmounted within one flush")
	node:Destroy()
end)

test("presence · keeps an exiting instance parented until done", function()
	const visible = Flux.signal(true)
	local finish
	local root
	const s = Flux.scope(function()
		const panel = Flux.presence(visible, function(_, done)
			finish = done
			return Flux.new("Frame")({ Name = "Panel" })
		end)
		root = Flux.new("Frame")({ Name = "Root", panel })
	end)
	flush()
	expect(root:FindFirstChild("Panel") ~= nil, "mounted")
	visible:set(false)
	flush()
	expect(root:FindFirstChild("Panel") ~= nil, "still parented while exiting")
	finish()
	flush()
	expect(root:FindFirstChild("Panel") == nil, "unparented after done")
	s:Destroy()
end)

test("presence · destroys exiting node on completion or Destroy, and throwing factory recovers", function()
	const visible = Flux.signal(true)
	local exitDestroyed = 0
	local finishFn: (() -> ())?
	const out = Flux.presence(visible, function(exiting, done)
		exiting:onDestroy(function()
			exitDestroyed += 1
		end)
		finishFn = done
		return "mounted"
	end)
	flush()
	expect(out() == "mounted" and exitDestroyed == 0, "mounted with live exiting node")

	visible:set(false)
	flush()
	expect(exitDestroyed == 0, "exiting node still alive while exit animation is in progress")
	assert(finishFn)()
	flush()
	expect(out() == nil and exitDestroyed == 1, "completing exit destroys the per-mount exiting node")

	visible:set(true)
	flush()
	expect(out() == "mounted" and exitDestroyed == 1, "re-mounted with a fresh exiting node")
	out:Destroy()
	expect(exitDestroyed == 2, "destroying presence output destroys the active exiting node")

	const badCond = Flux.signal(false)
	const bad = Flux.presence(badCond, function()
		error("presence boom")
	end)
	badCond:set(true)
	const warnings = env.warnings(flush)
	expect(#warnings == 1 and bad() == nil, "throwing presence factory warns once and leaves output nil")
	bad:Destroy()
	badCond:Destroy()
end)

test("show · presence · a branch is torn down before its owner's cleanups", function()
	for _, kind in { "show", "presence" } do
		const order = {}
		const s = Flux.scope(function()
			const function branch()
				Flux.cleanup(function()
					table.insert(order, "branch")
				end)
				return "B"
			end
			const node = if kind == "show" then Flux.show(true, branch) else Flux.presence(true, branch)
			Flux.cleanup(function()
				table.insert(order, "owner")
			end)
			return node
		end)
		flush()
		s:Destroy()
		expect.eq(table.concat(order, ","), "branch,owner", kind)
	end
end)

test("show · an owner's re-run tears down the branch it built before", function()
	const source = Flux.signal(1)
	local cleaned = 0
	const owner = Flux.computed(function()
		source:get()
		return Flux.show(true, function()
			Flux.cleanup(function()
				cleaned += 1
			end)
			return "B"
		end)
	end)
	owner:get()
	flush()
	source:set(2)
	owner:get()
	flush()
	expect.eq(cleaned, 1, "the first run's branch went with the re-run")
	owner:Destroy()
	expect.eq(cleaned, 2)
end)

test("show · a branch can take back an instance before the owner's frames are destroyed", function()
	const lent = env.Instance.new("Frame")
	lent.Name = "Lent"
	const s = Flux.scope(function()
		const branch = Flux.show(true, function()
			const holder = Flux.new("Frame")({ Name = "Holder" })
			lent.Parent = holder
			Flux.cleanup(function()
				lent.Parent = nil
			end)
			return holder
		end)
		Flux.new("Frame")({ Name = "Root", branch })
	end)
	flush()
	expect(lent.Parent ~= nil and lent.Parent.Name == "Holder", "mounted")
	expect.eq(
		env.warnings(function()
			s:Destroy()
		end),
		{},
		"the teardown warns nothing"
	)
	const folder = env.Instance.new("Folder")
	expect(
		pcall(function()
			lent.Parent = folder
		end),
		"the lent frame survived its owner's teardown"
	)
	folder:Destroy()
end)

-- Conditional models ----------------------------------------------------------------------------------------------

const TABLE_A, TABLE_B = { id = "A" }, { id = "B" }
const function showValue(value: any): string
	return if type(value) == "table" then `table {value.id}` else tostring(value)
end

const BRANCH_DOMAIN: { any } = { nil, false, true, 1, TABLE_A, TABLE_B, "x", "y", "z" }
const OTHER_KEY = {}
const BRANCH_CASES = {
	{ id = "show", kind = "show", withFallback = false, useGetter = false, directDestroy = true },
	{ id = "show+fb", kind = "show", withFallback = true, useGetter = true, directDestroy = false },
	{ id = "showKeyed", kind = "showKeyed", withFallback = false, useGetter = true, directDestroy = true },
	{ id = "showKeyed+fb", kind = "showKeyed", withFallback = true, useGetter = false, directDestroy = false },
	{ id = "switch", kind = "switch", withFallback = false, useGetter = false, directDestroy = true },
	{ id = "switch+other", kind = "switch+otherwise", withFallback = false, useGetter = true, directDestroy = false },
}

const function selectCaseBranch(caseSpec: any, value: any): (any, string?)
	const kind = caseSpec.kind
	if kind == "switch" or kind == "switch+otherwise" then
		if value == "x" or value == "y" then
			return value, value
		elseif kind == "switch+otherwise" then
			return OTHER_KEY, "otherwise"
		end
		return value, nil
	end
	const key = if kind == "showKeyed" then value else not not value
	return key, if value then "on" elseif caseSpec.withFallback then "off" else nil
end

const function syncBranchModel(state: any)
	if not state.dirty then
		return
	end
	state.dirty = false
	const value = state.value
	for _, caseSpec in BRANCH_CASES do
		const cState = state.cases[caseSpec.id]
		const key, name = selectCaseBranch(caseSpec, value)
		if not cState.mounted or key ~= cState.activeKey then
			cState.mounted, cState.activeKey = true, key
			if cState.live then
				cState.live.retired = true
			end
			cState.live = nil
			if name then
				cState.count += 1
				cState.live = { name = name, value = value }
			end
		end
	end
end

local pendingBranchState: any = nil
sert.model("show/showKeyed/switch · the mounted branch follows the source's key", {
	init = function()
		const state: any = {
			value = nil,
			dirty = true,
			cases = {},
		}
		for _, caseSpec in BRANCH_CASES do
			state.cases[caseSpec.id] = { mounted = false, activeKey = nil, live = nil, count = 0 }
		end
		syncBranchModel(state)
		pendingBranchState = state
		return state
	end,
	setup = function()
		const state = pendingBranchState
		pendingBranchState = nil
		const source = Flux.signal(nil :: any)
		const sut: any = {
			state = state,
			source = source,
			cases = {},
		}
		for _, caseSpec in BRANCH_CASES do
			const mounts = {}
			const function factory(name: string)
				return function(value)
					const mount = { branch = name, cleaned = 0, value = value() }
					table.insert(mounts, mount)
					Flux.cleanup(function()
						mount.cleaned += 1
					end)
					return mount
				end
			end
			const input: any = if caseSpec.useGetter
				then function()
					return source:get()
				end
				else source
			local node
			const owner = Flux.scope(function()
				if caseSpec.kind == "switch" or caseSpec.kind == "switch+otherwise" then
					const map: { [any]: any } = { x = factory("x"), y = factory("y") }
					if caseSpec.kind == "switch+otherwise" then
						map[Flux.otherwise] = factory("otherwise")
					end
					node = Flux.switch(input)(map)
				elseif caseSpec.kind == "show" then
					node = Flux.show(input, factory("on"), if caseSpec.withFallback then factory("off") else nil)
				else
					node = Flux.showKeyed(input, factory("on"), if caseSpec.withFallback then factory("off") else nil)
				end
			end)
			sut.cases[caseSpec.id] = { spec = caseSpec, owner = owner, node = node, mounts = mounts }
		end
		Flux.flush()
		return sut
	end,
	teardown = function(sut)
		const state = sut.state
		Flux.flush()
		syncBranchModel(state)
		for _, caseSpec in BRANCH_CASES do
			const cSut = sut.cases[caseSpec.id]
			if caseSpec.directDestroy then
				cSut.node:Destroy()
			else
				cSut.owner:Destroy()
			end
		end
		for _, caseSpec in BRANCH_CASES do
			const cSut = sut.cases[caseSpec.id]
			for index, mount in cSut.mounts do
				sert.eq(mount.cleaned, 1, `{caseSpec.id}: mount {index} ({mount.branch}) cleaned up once in all`)
			end
			cSut.owner:Destroy()
		end
		Flux.flush()
	end,
	commands = {
		set = {
			weight = 3,
			gen = function(_state, g)
				return BRANCH_DOMAIN[g:int(1, #BRANCH_DOMAIN)]
			end,
			run = function(sut, value)
				sut.source:set(value)
			end,
			next = function(state, value)
				state.value = value
				state.dirty = true
			end,
		},
		flush = {
			weight = 2,
			run = function()
				Flux.flush()
			end,
			next = function(state)
				syncBranchModel(state)
			end,
		},
	},
	invariants = {
		mountNeverCleanedTwice = function(_state, sut)
			for _, cSut in sut.cases do
				for _, mount in cSut.mounts do
					sert(mount.cleaned <= 1, "mount never cleaned more than once")
				end
			end
		end,
		activeMountNotCleanedWhileSynced = function(state, sut)
			if state.dirty then
				return
			end
			for id, cState in state.cases do
				const mounts = sut.cases[id].mounts
				if cState.live ~= nil and #mounts > 0 then
					sert.eq(mounts[#mounts].cleaned, 0, `{id}: active mount not cleaned while synced`)
				end
			end
		end,
		mountCountMatchesReference = function(state, sut)
			if state.dirty then
				return
			end
			for _, caseSpec in BRANCH_CASES do
				const cState = state.cases[caseSpec.id]
				const cSut = sut.cases[caseSpec.id]
				sert.eq(#cSut.mounts, cState.count, `{caseSpec.id}: one factory call per key change`)
			end
		end,
		retiredMountsCleanedOnce = function(state, sut)
			if state.dirty then
				return
			end
			for _, caseSpec in BRANCH_CASES do
				const cState = state.cases[caseSpec.id]
				const cSut = sut.cases[caseSpec.id]
				for index, mount in cSut.mounts do
					const alive = index == #cSut.mounts and cState.live ~= nil
					sert.eq(
						mount.cleaned,
						if alive then 0 else 1,
						`{caseSpec.id}: mount {index} ({mount.branch}) cleaned up once when swapped out`
					)
				end
			end
		end,
		liveBranchMatchesReference = function(state, sut)
			if state.dirty then
				return
			end
			for _, caseSpec in BRANCH_CASES do
				const cState = state.cases[caseSpec.id]
				const cSut = sut.cases[caseSpec.id]
				if cState.live then
					const mount = cSut.mounts[#cSut.mounts]
					sert(cSut.node:peek() == mount, `{caseSpec.id}: the output is the live mount`)
					sert.eq(
						mount.branch,
						cState.live.name,
						`{caseSpec.id}: {showValue(state.value)} mounts {cState.live.name}`
					)
					sert(
						mount.value == cState.live.value,
						`{caseSpec.id}: value() in the factory is the value it mounted for`
					)
				else
					sert(cSut.node:peek() == nil, `{caseSpec.id}: no branch for {showValue(state.value)}`)
				end
			end
		end,
	},
}, {
	runs = 150,
	length = 14,
	exhaustive = { size = 2 },
})

const function syncPresenceState(state: any)
	if not state.dirty then
		return
	end
	state.dirty = false
	if state.visible then
		if state.mode == "unmounted" then
			state.mode = "mounted"
			state.count += 1
		elseif state.mode == "exiting" then
			state.mode = "mounted"
		end
		state.pendingDone = false
	else
		if state.pendingDone then
			if state.mode == "exiting" then
				state.mode = "unmounted"
			end
			state.pendingDone = false
		elseif state.mode == "mounted" then
			state.mode = "exiting"
		end
	end
end

local pendingPresenceState: any = nil
sert.model("presence · mounts on truthy, holds during exit, reverses on re-truthy, and unmounts on done", {
	init = function()
		const state = {
			mode = "unmounted",
			visible = false,
			count = 0,
			pendingDone = false,
			dirty = false,
		}
		pendingPresenceState = state
		return state
	end,
	setup = function()
		const state = pendingPresenceState
		pendingPresenceState = nil
		const visible = Flux.signal(false)
		const mounts = {}
		local node
		const owner = Flux.scope(function()
			node = Flux.presence(visible, function(exiting, done)
				const mount = { exiting = exiting, done = done, cleaned = 0 }
				table.insert(mounts, mount)
				Flux.cleanup(function()
					mount.cleaned += 1
				end)
				return mount
			end)
		end)
		Flux.flush()
		return {
			state = state,
			visible = visible,
			mounts = mounts,
			node = node,
			owner = owner,
		}
	end,
	teardown = function(sut)
		Flux.flush()
		syncPresenceState(sut.state)
		sut.node:Destroy()
		sut.owner:Destroy()
		Flux.flush()
		for i, mount in sut.mounts do
			sert.eq(mount.cleaned, 1, `mount {i} cleaned once after Destroy`)
		end
	end,
	commands = {
		set = {
			weight = 4,
			gen = sert.gen.bool(),
			run = function(sut, v)
				sut.visible:set(v)
			end,
			next = function(state, v)
				state.visible = v
				state.dirty = true
			end,
		},
		done = {
			weight = 3,
			run = function(sut)
				if #sut.mounts > 0 then
					sut.mounts[#sut.mounts].done()
				end
			end,
			next = function(state, _, _)
				if state.count > 0 and state.mode == "exiting" and not state.visible then
					state.pendingDone = true
					state.dirty = true
				end
			end,
		},
		flush = {
			weight = 3,
			run = function()
				Flux.flush()
			end,
			next = function(state)
				syncPresenceState(state)
			end,
		},
	},
	invariants = {
		neverCleanedMoreThanOnce = function(_state, sut)
			for _, mount in sut.mounts do
				sert(mount.cleaned <= 1, "presence mount never cleaned more than once")
			end
		end,
		mountCountMatches = function(state, sut)
			if state.dirty then
				return
			end
			sert.eq(#sut.mounts, state.count, "mount count matches reference")
		end,
		outputMatchesMode = function(state, sut)
			if state.dirty then
				return
			end
			if state.mode == "unmounted" then
				sert(sut.node:peek() == nil, "output is nil when unmounted")
			else
				const active = sut.mounts[#sut.mounts]
				sert(sut.node:peek() == active, "output is the active mount")
				sert.eq(active.exiting:peek(), state.mode == "exiting", "exiting node matches state")
				sert.eq(active.cleaned, 0, "active mount not yet cleaned")
			end
		end,
		retiredMountsCleanedOnce = function(state, sut)
			if state.dirty then
				return
			end
			for i = 1, #sut.mounts - (if state.mode == "unmounted" then 0 else 1) do
				sert.eq(sut.mounts[i].cleaned, 1, `retired mount {i} cleaned once`)
			end
		end,
	},
}, {
	runs = 150,
	length = 16,
	exhaustive = { size = 2 },
})

const PICK_DOMAIN: { any } = { nil, false, "A", "B" }
const function genPickValue(_state, g): any
	return PICK_DOMAIN[g:int(1, #PICK_DOMAIN)]
end

local pendingPickState: any = nil
sert.model("pick/fallback · the value matches and a reader re-runs only when it changes", {
	init = function()
		const state = {
			cond = true :: any,
			whenTrue = "A" :: any,
			whenFalse = "B" :: any,
			val = nil :: any,
			def = "A" :: any,
			expectedPick3 = "A" :: any,
			expectedPick2 = "A" :: any,
			expectedFb = "A" :: any,
			expectedRuns = { pick3 = 1, pick2 = 1, fb = 1 },
			unusedEvaluated = false,
		}
		pendingPickState = state
		return state
	end,
	setup = function()
		const state = pendingPickState
		pendingPickState = nil
		const condSig = Flux.signal(true :: any)
		const trueSig = Flux.signal("A" :: any)
		const falseSig = Flux.signal("B" :: any)
		const valSig = Flux.signal(nil :: any)
		const defSig = Flux.signal("A" :: any)

		const evals = { trueBranch = 0, falseBranch = 0, defBranch = 0 }
		const runs = { pick3 = 0, pick2 = 0, fb = 0 }
		local pick3, pick2, fb
		local rPick3, rPick2, rFb
		const scope = Flux.scope(function()
			pick3 = Flux.pick(condSig, function()
				evals.trueBranch += 1
				return trueSig:get()
			end, function()
				evals.falseBranch += 1
				return falseSig:get()
			end)
			pick2 = Flux.pick(function()
				return condSig:get()
			end, trueSig)
			fb = Flux.fallback(valSig, function()
				evals.defBranch += 1
				return defSig:get()
			end)
			rPick3 = Flux.computed(function()
				runs.pick3 += 1
				return pick3()
			end)
			rPick2 = Flux.computed(function()
				runs.pick2 += 1
				return pick2()
			end)
			rFb = Flux.computed(function()
				runs.fb += 1
				return fb()
			end)
		end)
		sert(rPick3:get() == "A" and runs.pick3 == 1, "pick starts at A")
		sert(rPick2:get() == "A" and runs.pick2 == 1, "pick (omitFalse) starts at A")
		sert(rFb:get() == "A" and runs.fb == 1, "fallback starts at A")

		return {
			state = state,
			scope = scope,
			condSig = condSig,
			trueSig = trueSig,
			falseSig = falseSig,
			valSig = valSig,
			defSig = defSig,
			rPick3 = rPick3,
			rPick2 = rPick2,
			rFb = rFb,
			evals = evals,
			runs = runs,
		}
	end,
	teardown = function(sut)
		sut.scope:Destroy()
		Flux.flush()
	end,
	commands = {
		setCond = {
			weight = 3,
			gen = genPickValue,
			run = function(sut, value)
				sut.condSig:set(value)
				sut.rPick3:get()
				sut.rPick2:get()
			end,
			next = function(state, value)
				state.cond = value
				const next3 = if state.cond then state.whenTrue else state.whenFalse
				const next2 = if state.cond then state.whenTrue else nil
				if next3 ~= state.expectedPick3 then
					state.expectedRuns.pick3 += 1
					state.expectedPick3 = next3
				end
				if next2 ~= state.expectedPick2 then
					state.expectedRuns.pick2 += 1
					state.expectedPick2 = next2
				end
			end,
		},
		setTrue = {
			weight = 3,
			gen = genPickValue,
			run = function(sut, value)
				const state = sut.state
				const beforeEvals = sut.evals.trueBranch
				sut.trueSig:set(value)
				sut.rPick3:get()
				sut.rPick2:get()
				if not state.cond and sut.evals.trueBranch ~= beforeEvals then
					state.unusedEvaluated = true
				end
			end,
			next = function(state, value)
				state.whenTrue = value
				const next3 = if state.cond then state.whenTrue else state.whenFalse
				const next2 = if state.cond then state.whenTrue else nil
				if next3 ~= state.expectedPick3 then
					state.expectedRuns.pick3 += 1
					state.expectedPick3 = next3
				end
				if next2 ~= state.expectedPick2 then
					state.expectedRuns.pick2 += 1
					state.expectedPick2 = next2
				end
			end,
		},
		setFalse = {
			weight = 3,
			gen = genPickValue,
			run = function(sut, value)
				const state = sut.state
				const beforeEvals = sut.evals.falseBranch
				sut.falseSig:set(value)
				sut.rPick3:get()
				sut.rPick2:get()
				if state.cond and sut.evals.falseBranch ~= beforeEvals then
					state.unusedEvaluated = true
				end
			end,
			next = function(state, value)
				state.whenFalse = value
				const next3 = if state.cond then state.whenTrue else state.whenFalse
				if next3 ~= state.expectedPick3 then
					state.expectedRuns.pick3 += 1
					state.expectedPick3 = next3
				end
			end,
		},
		setVal = {
			weight = 3,
			gen = genPickValue,
			run = function(sut, value)
				sut.valSig:set(value)
				sut.rFb:get()
			end,
			next = function(state, value)
				state.val = value
				const nextFb = if state.val == nil then state.def else state.val
				if nextFb ~= state.expectedFb then
					state.expectedRuns.fb += 1
					state.expectedFb = nextFb
				end
			end,
		},
		setDefault = {
			weight = 3,
			gen = genPickValue,
			run = function(sut, value)
				const state = sut.state
				const beforeEvals = sut.evals.defBranch
				sut.defSig:set(value)
				sut.rFb:get()
				if state.val ~= nil and sut.evals.defBranch ~= beforeEvals then
					state.unusedEvaluated = true
				end
			end,
			next = function(state, value)
				state.def = value
				const nextFb = if state.val == nil then state.def else state.val
				if nextFb ~= state.expectedFb then
					state.expectedRuns.fb += 1
					state.expectedFb = nextFb
				end
			end,
		},
	},
	invariants = {
		unusedBranchNeverEvaluated = function(state)
			sert(not state.unusedEvaluated, "unused branch is never evaluated")
		end,
		pickMatchesReference = function(state, sut)
			sert.eq(sut.rPick3:get(), state.expectedPick3, "pick matches reference")
			sert.eq(sut.runs.pick3, state.expectedRuns.pick3, "pick reader re-runs only when value changes")
		end,
		pickOmitFalseMatchesReference = function(state, sut)
			sert.eq(sut.rPick2:get(), state.expectedPick2, "pick (omitFalse) matches reference")
			sert.eq(sut.runs.pick2, state.expectedRuns.pick2, "pick (omitFalse) reader re-runs only when value changes")
		end,
		fallbackMatchesReference = function(state, sut)
			sert.eq(sut.rFb:get(), state.expectedFb, "fallback matches reference")
			sert.eq(sut.runs.fb, state.expectedRuns.fb, "fallback reader re-runs only when value changes")
		end,
	},
}, {
	runs = 150,
	length = 16,
	exhaustive = { size = 1 },
})

-- For -----------------------------------------------------------------------------------------------------------------

const For = { value = Flux.forValue, index = Flux.forIndex }

test("forValue · duplicates share one mapped instance, with a warning", function()
	const list = new({ "x", "x", "y" })
	local mapRuns = 0
	const mapped = For.value(list, function(indexNode, value)
		mapRuns += 1
		return { value = value }
	end)
	local out
	const warnings = env.warnings(function()
		out = mapped:get()
	end)
	expect(#warnings == 1 and string.find(warnings[1], "duplicate values", 1, true) ~= nil, "warned once")
	expect(out[1] == out[2] and out[1] ~= out[3], "shared mapped instance")
	expect(mapRuns == 2, "mapper runs once per unique value")
	mapped:Destroy()
end)

test("forIndex · node and function elements stay opaque", function()
	const userNode = new(5)
	const items = {}
	const list = new({ userNode })
	const mapped = For.index(list, function(index, item)
		table.insert(items, item)
		return item
	end)
	mapped:get()
	expect(items[1] ~= userNode and items[1]:get() == userNode, "item node boxes the user node")
	list:set({ 42 })
	mapped:get()
	expect(userNode:get() == 5, "reassignment leaves the user node intact")
	list:set({})
	mapped:get()
	expect(getmetatable(userNode) ~= nil, "eviction doesn't destroy the user node")
	mapped:Destroy()
	expect(getmetatable(userNode) ~= nil, "mapper destroy doesn't destroy the user node")

	local fnCalls = 0
	const fnEl = function()
		fnCalls += 1
	end
	const list2 = new({ fnEl })
	const mapped2 = For.index(list2, function(index, item)
		return item:get()
	end)
	expect(mapped2:get()[1] == fnEl and fnCalls == 0, "fn element returned raw, never executed")
end)

test("for · non-table source returns empty array and recovers cleanly after mapFn throws", function()
	const src = new(nil :: any)
	local cleaned = 0
	local nodeDestroyed = 0
	const mapped = For.value(src, function(indexNode, _value)
		indexNode:onDestroy(function()
			nodeDestroyed += 1
		end)
		Flux.cleanup(function()
			cleaned += 1
		end)
		return function()
			cleaned += 100
		end
	end)
	expect(#mapped:get() == 0, "non-table source maps to empty table")
	src:set({ "row1", "row2" })
	expect(#mapped:get() == 2, "populates once source becomes a table")
	mapped:Destroy()
	expect(
		nodeDestroyed == 2 and cleaned == 2,
		"mapper Destroy tears down all row nodes and cleanups without invoking returned functions"
	)

	local shouldThrow = true
	const src2 = new({ "ok", "bad" })
	const mapped2 = For.value(src2, function(_index, val)
		if shouldThrow and val == "bad" then
			error("row boom")
		end
		return string.upper(val)
	end)
	sert.throws(function()
		mapped2:get()
	end, "row boom")

	shouldThrow = false
	src2:set({ "ok", "fixed" })
	const res = mapped2:get()
	expect(#res == 2 and res[1] == "OK" and res[2] == "FIXED", "subsequent evaluation succeeds cleanly")
	mapped2:Destroy()
end)

const function counters(): { maps: number, disposed: number, nodeDestroyed: number, cleaned: number }
	return { maps = 0, disposed = 0, nodeDestroyed = 0, cleaned = 0 }
end

const function makeMapperSpec(
	map: any,
	genList: (state: any, g: any) -> { any },
	keyOf: (list: { any }, i: number) -> any,
	check
)
	const function row(rows: { [any]: any }, key: any)
		local counts = rows[key]
		if counts == nil then
			counts = counters()
			rows[key] = counts
		end
		return counts
	end

	const function readAndCheck(state: any, sut: any)
		const result = sut.mapper:get()
		if not state.changed then
			sert(result == sut.lastResult, "no list change, no rebuild (mapper and teardown reads untracked)")
		end
		sert.eq(#result, #state.current, "one result per element")
		const nextLive = {}
		for i = 1, #state.current do
			const key = keyOf(state.current, i)
			const counts = row(state.rows, key)
			const before = state.live[key]
			if before ~= nil then
				sert(result[i] == before, `the row for {key} keeps its result`)
				sert.eq(counts.maps, counts.cleaned + 1, `a surviving row ({key}) is not re-mapped`)
			else
				sert.eq(counts.maps, counts.cleaned + 1, `a new row ({key}) is mapped once`)
			end
			nextLive[key] = result[i]
		end
		check(result, state.current)
		state.live = nextLive
		state.changed = false
		sut.lastResult = result
	end

	local pendingState: any = nil
	return {
		init = function()
			const state = {
				current = {},
				live = {} :: { [any]: any },
				rows = {} :: { [any]: any },
				changed = true,
			}
			pendingState = state
			return state
		end,
		setup = function()
			const state = pendingState
			pendingState = nil
			const rows = state.rows
			const list = Flux.signal({})
			const noise = Flux.signal(0)
			local mapper
			const owner = Flux.scope(function()
				mapper = map(list, function(a, b, key)
					const counts = row(rows, key)
					counts.maps += 1
					noise:get()
					Flux.cleanup(function()
						counts.cleaned += 1
						noise:get()
					end)
					const node = if Flux.isNode(a) then a else b
					node:onDestroy(function()
						counts.nodeDestroyed += 1
					end)
					return {
						a = a,
						b = b,
						Destroy = function()
							counts.disposed += 1
							noise:get()
						end,
					}
				end)
			end)
			const sut = {
				state = state,
				list = list,
				noise = noise,
				mapper = mapper,
				owner = owner,
				lastResult = nil :: any,
			}
			readAndCheck(state, sut)
			return sut
		end,
		teardown = function(sut)
			const state = sut.state
			readAndCheck(state, sut)
			sut.mapper:Destroy()
			sut.owner:Destroy()
			Flux.flush()
			for key, counts in state.rows do
				sert.eq(counts.disposed, 0, `{key}: plain returned tables are not auto-disposed by mapper`)
				sert.eq(counts.nodeDestroyed, counts.maps, `{key}: and destroys every node once`)
				sert.eq(counts.cleaned, counts.maps, `{key}: and runs every cleanup once`)
			end
		end,
		commands = {
			set = {
				weight = 3,
				gen = genList,
				run = function(sut, nextList)
					sut.list:set(table.clone(nextList))
				end,
				next = function(state, nextList)
					state.current = table.clone(nextList)
					state.changed = true
				end,
			},
			noise = {
				weight = 1,
				run = function(sut)
					sut.noise:set(sut.noise:peek() + 1)
				end,
			},
			read = {
				weight = 2,
				run = function(sut)
					readAndCheck(sut.state, sut)
				end,
			},
		},
		invariants = {
			teardownCountNeverExceedsMaps = function(state)
				for _, counts in state.rows do
					expect(
						counts.disposed <= counts.maps
							and counts.nodeDestroyed <= counts.maps
							and counts.cleaned <= counts.maps,
						"teardown counts never exceed map count"
					)
				end
			end,
			rowLifecyclesBalanced = function(state, sut)
				if state.changed then
					return
				end
				sert.eq(#sut.lastResult, #state.current, "one result per element")
				check(sut.lastResult, state.current)
				for key, counts in state.rows do
					const alive = if state.live[key] ~= nil then 1 else 0
					sert.eq(counts.disposed, 0, `{key}: plain returned tables are not auto-disposed on removal`)
					sert.eq(counts.nodeDestroyed, counts.maps - alive, `{key}: and its node destroyed once`)
					sert.eq(counts.cleaned, counts.maps - alive, `{key}: and its cleanup run once`)
				end
			end,
		},
	}
end

const FOR_VALUE_POOL = { "a", "b", "c", "d" }
sert.model(
	"forValue · rows follow unique values: mapped once per new value, torn down once",
	makeMapperSpec(function(source, mapFn)
		return Flux.forValue(source, function(indexNode, value)
			return mapFn(indexNode, value, value)
		end)
	end, function(_state, g)
		const pool, out = table.clone(FOR_VALUE_POOL), {}
		for _ = 1, g:int(0, math.min(#FOR_VALUE_POOL, g.size + 1)) do
			table.insert(out, table.remove(pool, g:int(1, #pool)))
		end
		return out
	end, function(list, i)
		return list[i]
	end, function(result, list)
		for i, value in list do
			sert(result[i].b == value and result[i].a:peek() == i, `row {i} holds {value} with index {i}`)
		end
	end),
	{
		runs = 150,
		length = 12,
		exhaustive = { size = 2 },
	}
)

sert.model(
	"forIndex · rows follow positions: mapped once per new slot, torn down once",
	makeMapperSpec(function(source, mapFn)
		return Flux.forIndex(source, function(index, itemNode)
			return mapFn(index, itemNode, index)
		end)
	end, function(_state, g)
		return g:list(function(g)
			return g:int(1, 3)
		end, 0, math.min(4, g.size + 1))
	end, function(_, i)
		return i
	end, function(result, list)
		for i, value in list do
			sert(result[i].a == i and result[i].b:peek() == value, `slot {i} holds {value}`)
		end
	end),
	{
		runs = 150,
		length = 12,
		exhaustive = { size = 2 },
	}
)

-- Selector ------------------------------------------------------------------------------------------------------------

test("selector · a custom equals re-tests every key after an in-place update", function()
	const row = { id = 1 }
	const source = new(row)
	const sel = Flux.selector(source, function(value, key)
		return value.id == key
	end)
	const reads, seen = {}, {}
	for k = 1, 2 do
		reads[k] = Flux.effect(function()
			seen[k] = sel(k)
		end)
	end
	flush()
	expect(seen[1] == true and seen[2] == false, "seeded by the comparator")
	row.id = 2
	source:update()
	flush()
	expect(seen[1] == false and seen[2] == true, "the same value, mutated, is re-tested")
	for k = 1, 2 do
		reads[k]:Destroy()
	end
	sel:Destroy()
end)

const function selectorRef(custom: boolean, value: number?, key: number): boolean
	if custom then
		return value ~= nil and value % 3 == key % 3
	end
	return value == key
end

const function genSelectorValue(_state, g): number?
	const n = g:int(0, 5)
	return if n == 0 then nil else n
end

const function checkSelectorFlush(state: any, sut: any, where: string)
	Flux.flush()
	const value = sut.source:peek()
	for _, reader in sut.readers do
		const expected = selectorRef(reader.custom, value, reader.key)
		sert.eq(reader.value, expected, `{where}: reader of key {reader.key} (custom: {reader.custom})`)
		if reader.checked ~= nil then
			const flipped = expected ~= reader.checked
			const reran = reader.runs - reader.checkedRuns
			if reran > state.maxReran then
				state.maxReran = reran
			end
			sert(reran <= 1, `{where}: key {reader.key} re-ran at most once`)
			if not flipped and not state.earlyRun then
				if reran ~= 0 then
					state.spuriousRun = true
				end
				sert(reran == 0, `{where}: key {reader.key} did not flip, so did not re-run`)
			end
		end
		reader.checked, reader.checkedRuns = expected, reader.runs
	end
	state.earlyRun = false
	state.dirty = false
end

local pendingSelectorState: any = nil
sert.model("selector · per-key readers match the reference and only flipped keys re-run", {
	init = function()
		const state = {
			value = 1 :: number?,
			dirty = false,
			earlyRun = false,
			maxReran = 0,
			spuriousRun = false,
		}
		pendingSelectorState = state
		return state
	end,
	setup = function()
		const state = pendingSelectorState
		pendingSelectorState = nil
		const source = Flux.signal(1 :: number?)
		const noise = Flux.signal(0)
		const sut: any = {
			state = state,
			source = source,
			noise = noise,
			getterRuns = 0,
			selStd = nil,
			selCustom = nil,
			selScope = nil,
			readerScope = nil,
			readers = {},
		}
		sut.selScope = Flux.scope(function()
			sut.selStd = Flux.selector(source)
			sut.selCustom = Flux.selector(function()
				sut.getterRuns += 1
				return source:get()
			end, function(v, k)
				return selectorRef(true, v, k)
			end)
		end)
		Flux.flush()
		sut.readerScope = Flux.scope(function() end)
		return sut
	end,
	teardown = function(sut)
		const state = sut.state
		checkSelectorFlush(state, sut, "end")
		sut.selStd:Destroy()
		sut.selScope:Destroy()
		sut.source:set((sut.source:peek() or 0) + 1)
		Flux.flush()
		for _, reader in sut.readers do
			sert.eq(reader.runs, reader.checkedRuns, `key {reader.key}: a destroyed selector re-runs no reader`)
		end
		sert(not pcall(sut.selStd, 1), "a read after Destroy errors (std)")
		sert(not pcall(sut.selCustom, 1), "a read after Destroy errors (custom)")
		sut.readerScope:Destroy()
		sut.selCustom:Destroy()
		Flux.flush()
	end,
	commands = {
		set = {
			weight = 4,
			gen = genSelectorValue,
			run = function(sut, value)
				sut.source:set(value)
			end,
			next = function(state, value)
				state.value = value
				state.dirty = true
			end,
		},
		noise = {
			weight = 1,
			run = function(sut)
				const state = sut.state
				checkSelectorFlush(state, sut, "before noise")
				sut.noise:set(sut.noise:peek() + 1)
				const before = sut.getterRuns
				checkSelectorFlush(state, sut, "noise")
				sert.eq(sut.getterRuns, before, "an unrelated write does not re-run the source getter")
			end,
		},
		peek = {
			weight = 2,
			gen = function(_state, g)
				return { key = g:int(1, 5), tracked = g:bool(), custom = g:bool() }
			end,
			run = function(sut, arg)
				const sel = if arg.custom then sut.selCustom else sut.selStd
				const expected = selectorRef(arg.custom, sut.source:peek(), arg.key)
				if arg.tracked then
					const probe = Flux.computed(function()
						return sel(arg.key)
					end)
					sert.eq(probe:get(), expected, `a fresh tracked read of key {arg.key} is current before the flush`)
					probe:Destroy()
				else
					sert.eq(
						sel:get(arg.key),
						expected,
						`an untracked read of key {arg.key} is current before the flush`
					)
				end
				sut.state.earlyRun = true
			end,
		},
		reader = {
			weight = 3,
			gen = function(_state, g)
				return { key = g:int(1, 5), custom = g:bool() }
			end,
			run = function(sut, arg)
				const sel = if arg.custom then sut.selCustom else sut.selStd
				const reader = Model.reader(sut.readerScope, true, function()
					return sel(arg.key)
				end)
				reader.key = arg.key
				reader.custom = arg.custom
				table.insert(sut.readers, reader)
			end,
			next = function(state)
				state.dirty = true
			end,
		},
		drop = {
			weight = 1,
			gen = function(_state, g)
				return g:int(1, 8)
			end,
			run = function(sut, index)
				if #sut.readers > 0 then
					const i = math.clamp(index, 1, #sut.readers)
					table.remove(sut.readers, i).node:Destroy()
				end
			end,
		},
		flush = {
			weight = 3,
			run = function(sut)
				checkSelectorFlush(sut.state, sut, "flush")
			end,
		},
	},
	invariants = {
		noOverrunOrSpuriousRun = function(state)
			expect(state.maxReran <= 1, "key reader re-ran at most once")
			expect(not state.spuriousRun, "unflipped key reader never re-ran")
		end,
		readersMatchReferenceWhenFlushed = function(state, sut)
			if state.dirty then
				return
			end
			for _, reader in sut.readers do
				if reader.checked ~= nil then
					const expected = selectorRef(reader.custom, state.value, reader.key)
					sert.eq(reader.value, expected, `reader of key {reader.key} matches reference`)
				end
			end
		end,
	},
}, {
	runs = 150,
	length = 16,
	exhaustive = { size = 2 },
})

const flickerTest = if env.IS_ROBLOX and game:GetService("Players").LocalPlayer == nil then sert.test.skip else test
flickerTest("conditional & list layout · transitions settle cleanly without visibility or rect flicker", function()
	const Layout = sert.roblox.Layout
	const Flicker = sert.roblox.Flicker
	const UDim2 = env.UDim2
	const rs = if env.IS_ROBLOX then game:GetService("RunService") else nil

	const showBanner = Flux.signal(true)
	const items = Flux.signal({ "Alpha", "Beta" })
	const idxItems = Flux.signal({ 10, 20 })
	local bannerFrame: Frame? = nil
	const rowFrames: { [string]: Frame } = {}
	const slotFrames: { [number]: Frame } = {}
	local columnFrame: Frame

	const screenParent = if env.IS_ROBLOX
		then (if game:GetService("Players").LocalPlayer
			then game:GetService("Players").LocalPlayer:WaitForChild("PlayerGui")
			else env.workspace)
		else env.engine.LocalPlayer.PlayerGui
	local screen
	const scope = Flux.scope(function()
		columnFrame = Flux.new("Frame")({
			Name = "Column",
			Position = UDim2.fromOffset(16, 16),
			Size = UDim2.fromOffset(240, 260),
			Flux.list({ gap = 6 }),
			Flux.show(showBanner, function()
				const f = Flux.new("Frame")({
					Name = "Banner",
					LayoutOrder = 0,
					Size = UDim2.fromOffset(240, 28),
				})
				bannerFrame = f
				return f
			end),
			Flux.forValue(items, function(indexNode, label)
				const row = Flux.new("Frame")({
					Name = `Row_{label}`,
					LayoutOrder = indexNode,
					Size = UDim2.fromOffset(240, 24),
				})
				rowFrames[label] = row
				return row
			end),
			Flux.forIndex(idxItems, function(idx, _valNode)
				const slot = Flux.new("Frame")({
					Name = `Slot_{idx}`,
					LayoutOrder = 10 + idx,
					Size = UDim2.fromOffset(240, 24),
				})
				slotFrames[idx] = slot
				return slot
			end),
		})
		screen = Flux.new("ScreenGui")({
			Parent = screenParent,
			Enabled = true,
			columnFrame,
		})
	end)
	sert.defer(function()
		scope:Destroy()
		screen:Destroy()
		Flux.flush()
	end)

	env.frame()
	const settleOpts = { stableFrames = 2, runService = rs }
	expect(Layout.settle(screen, settleOpts) <= 30, "initial conditional/list layout settled")
	expect(bannerFrame ~= nil and Layout.geometry.visible(bannerFrame :: any), "banner is visible")
	expect(rowFrames.Alpha ~= nil and Layout.geometry.visible(rowFrames.Alpha), "Row_Alpha is visible")
	Layout.fitsParent(columnFrame)

	-- Insertion across forValue and forIndex
	items:set({ "Alpha", "Beta", "Gamma" })
	idxItems:set({ 10, 20, 30 })
	flush()
	Flicker.steady(rowFrames.Gamma, { step = env.frame, stableFrames = 2, label = "Row_Gamma enter" })
	Layout.fitsParent(columnFrame)

	-- Permutation across forValue and forIndex
	items:set({ "Gamma", "Alpha", "Beta" })
	idxItems:set({ 30, 10, 20 })
	flush()
	Flicker.steady(rowFrames.Gamma, { step = env.frame, stableFrames = 2, label = "Row_Gamma permutation" })
	Layout.fitsParent(columnFrame)

	-- Removal across forValue, forIndex, and conditional banner hide
	showBanner:set(false)
	items:set({ "Gamma", "Beta" })
	idxItems:set({ 30, 20 })
	flush()
	Flicker.steady(rowFrames.Beta, {
		step = env.frame,
		stableFrames = 2,
		label = "Row_Beta shift on removal and banner hide",
	})
	Layout.fitsParent(columnFrame)

	expect(Layout.settle(screen, settleOpts) <= 30, "post-transition layout settled")
end)

test("selector · a cached computation can gain a reader after its key was pruned", function()
	const active = Flux.signal(1)
	const selected = Flux.selector(active)
	local runs = 0
	const first = Flux.computed(function()
		runs += 1
		return selected(1)
	end)
	expect(first(), "first read is selected")
	expect(first() and runs == 1, "unobserved reads share the cached result")
	flush()
	local seen = false
	const observer = Flux.effect(function()
		seen = first()
	end)
	flush()
	expect(seen, "live reader sees the cached selection")
	active:set(2)
	flush()
	expect(not seen, "live reader reconnects and updates when the key changes")
	observer:Destroy()
	active:set(1)
	flush()
	expect(first(), "a dormant reader stays current after the live reader leaves")
	first:Destroy()
	selected:Destroy()
	active:Destroy()
end)

local pendingSweepState: any = nil
sert.model("selector · subscription lifecycle and cache sweeping evicts unobserved keys and preserves active keys", {
	init = function()
		const state = {
			active = "k1",
			subscribed = { k1 = false, k2 = false, k3 = false, k4 = false } :: { [string]: boolean },
			sweptSinceUnsub = false,
		}
		pendingSweepState = state
		return state
	end,
	setup = function()
		const state = pendingSweepState
		pendingSweepState = nil
		const active = Flux.signal("k1")
		const sel = Flux.selector(active)
		const lazyComputeds: { [string]: any } = {}
		const subs: { [string]: any } = {}
		const seen: { [string]: boolean } = {}
		const scope = Flux.scope(function()
			for i = 1, 4 do
				const k = `k{i}`
				lazyComputeds[k] = Flux.computed(function()
					return sel(k)
				end)
			end
		end)
		return {
			state = state,
			scope = scope,
			active = active,
			sel = sel,
			lazyComputeds = lazyComputeds,
			subs = subs,
			seen = seen,
			probeCounter = 0,
		}
	end,
	teardown = function(sut)
		for _, eff in sut.subs do
			eff:Destroy()
		end
		sut.scope:Destroy()
		sut.sel:Destroy()
		flush()
	end,
	commands = {
		SelectKey = {
			weight = 3,
			gen = function(_state, g)
				return `k{g:int(1, 4)}`
			end,
			run = function(sut, key)
				sut.active:set(key)
				flush()
			end,
			next = function(state, key)
				state.active = key
			end,
		},
		SubscribeKey = {
			weight = 3,
			gen = function(_state, g)
				return `k{g:int(1, 4)}`
			end,
			run = function(sut, key)
				if sut.subs[key] ~= nil then
					return
				end
				sut.subs[key] = Flux.effect(function()
					sut.seen[key] = sut.sel(key)
				end)
				flush()
			end,
			next = function(state, key)
				state.subscribed[key] = true
			end,
		},
		UnsubscribeKey = {
			weight = 2,
			gen = function(_state, g)
				return `k{g:int(1, 4)}`
			end,
			run = function(sut, key)
				const eff = sut.subs[key]
				if eff ~= nil then
					sut.subs[key] = nil
					sut.seen[key] = nil
					eff:Destroy()
				end
			end,
			next = function(state, key)
				state.subscribed[key] = false
				state.sweptSinceUnsub = false
			end,
		},
		ReadLazyComputed = {
			weight = 2,
			gen = function(_state, g)
				return `k{g:int(1, 4)}`
			end,
			run = function(sut, key)
				sert.eq(sut.lazyComputeds[key](), sut.state.active == key, `lazy computed for {key}`)
			end,
			next = function(state)
				state.sweptSinceUnsub = false
			end,
		},
		TriggerSweep = {
			weight = 2,
			run = function(sut)
				sut.probeCounter += 1
				const probeKey = `probe_{sut.probeCounter}`
				const c = Flux.computed(function()
					return sut.sel(probeKey)
				end)
				c()
				c:Destroy()
				flush()
			end,
			next = function(state)
				state.sweptSinceUnsub = true
			end,
		},
	},
	invariants = {
		unobservedKeysEvictedAfterSweep = function(state, sut)
			if not state.sweptSinceUnsub then
				return
			end
			for k, isSub in state.subscribed do
				expect(isSub or (sut.sel :: any)._nodes[k] == nil, `unobserved key {k} evicted after sweep`)
			end
		end,
		activeSubscribersAndLazyComputedsMatchSelection = function(state, sut)
			local activeCount = 0
			for k, isSub in state.subscribed do
				const want = state.active == k
				if isSub then
					activeCount += 1
					sert.eq(sut.seen[k], want, `subscribed effect for {k}`)
					expect((sut.sel :: any)._nodes[k] ~= nil, `subscribed key {k} retained in _nodes`)
				end
				sert.eq(sut.sel:get(k), want, `untracked sel:get({k})`)
			end
			if state.sweptSinceUnsub then
				sert.eq((sut.sel :: any)[5], activeCount, "swept count matches active subscriber count")
			end
		end,
	},
}, {
	runs = 120,
	length = 16,
	exhaustive = { size = 2 },
})

local lastDynamicControls: {
	showAlert: any,
	tab: any,
	valueItems: any,
	indexItems: any,
} = nil :: any

sert.roblox.Layout.matrix(
	"conditional · dynamic forValue, forIndex, show, and switch UI reconciliation",
	function(parent, preset)
		const viewport = preset.size
		const UDim2 = env.UDim2
		const hostParent, cleanHost = env.mountUi(parent, viewport)
		const showAlert = Flux.signal(true)
		const tab = Flux.signal("value")
		const valueItems = Flux.signal({ "Sword", "Shield", "Potion" })
		const indexItems = Flux.signal({ 10, 20, 30 })

		local root: Frame
		const scope = Flux.scope(function()
			const w = math.min(viewport.X - 24, 420)
			const h = math.min(viewport.Y - 24, 360)
			root = Flux.new("Frame")({
				Name = "DynamicPanel",
				Parent = hostParent,
				Position = UDim2.fromOffset(12, 12),
				Size = UDim2.fromOffset(w, h),
				Flux.padding(10),
				Flux.list({ direction = "y", gap = 6 }),
				Flux.show(showAlert, function()
					return Flux.new("Frame")({
						Name = "AlertBanner",
						LayoutOrder = 1,
						Size = UDim2.new(1, 0, 0, 28),
						Flux.new("TextLabel")({
							Name = "AlertText",
							Size = UDim2.fromScale(1, 1),
							Text = "System Online",
							TextSize = 12,
							TextScaled = true,
						}),
					})
				end),
				Flux.switch(tab)({
					value = function()
						return Flux.new("Frame")({
							Name = "ValueList",
							LayoutOrder = 2,
							Size = UDim2.new(1, 0, 0, 140),
							Flux.list({ direction = "y", gap = 4 }),
							Flux.forValue(valueItems, function(idx, item)
								return Flux.new("Frame")({
									Name = `Val_{item}`,
									LayoutOrder = idx,
									Size = UDim2.new(1, 0, 0, 24),
									Flux.new("TextLabel")({
										Size = UDim2.fromScale(1, 1),
										Text = function()
											return `#{idx()} {item}`
										end,
										TextSize = 12,
										TextScaled = true,
									}),
								})
							end),
						})
					end,
					index = function()
						return Flux.new("Frame")({
							Name = "IndexList",
							LayoutOrder = 2,
							Size = UDim2.new(1, 0, 0, 140),
							Flux.list({ direction = "y", gap = 4 }),
							Flux.forIndex(indexItems, function(idx, valNode)
								return Flux.new("Frame")({
									Name = `Idx_{idx}`,
									LayoutOrder = idx,
									Size = UDim2.new(1, 0, 0, 24),
									Flux.new("TextLabel")({
										Size = UDim2.fromScale(1, 1),
										Text = function()
											return `Slot {idx}: {valNode()}`
										end,
										TextSize = 12,
										TextScaled = true,
									}),
								})
							end),
						})
					end,
				}),
			})
		end)
		flush()
		lastDynamicControls = {
			showAlert = showAlert,
			tab = tab,
			valueItems = valueItems,
			indexItems = indexItems,
		}
		return {
			root = root,
			cleanup = function()
				scope:Destroy()
				root:Destroy()
				cleanHost()
				flush()
			end,
		}
	end,
	{
		audit = { textOverflow = not env.IS_ROBLOX },
		check = function(root, vp)
			const RobloxLayout = sert.roblox.Layout
			const controls = lastDynamicControls
			const checkText = not env.IS_ROBLOX
			RobloxLayout.fitsParent(root :: GuiObject)
			RobloxLayout.audit(root, { viewport = vp.size, textOverflow = checkText })

			const valList = root:FindFirstChild("ValueList") :: Frame
			expect(valList ~= nil, "ValueList initially mounted")
			const sword = valList:FindFirstChild("Val_Sword") :: Frame
			const shield = valList:FindFirstChild("Val_Shield") :: Frame
			const potion = valList:FindFirstChild("Val_Potion") :: Frame
			env.expectSpacing({ sword, shield, potion }, "Y", 4)
			RobloxLayout.aligned({ sword, shield, potion }, "left")

			-- Reorder + insert + hide banner
			controls.showAlert:set(false)
			controls.valueItems:set({ "Potion", "Bow", "Sword" })
			flush()
			RobloxLayout.fitsParent(root :: GuiObject)
			RobloxLayout.audit(root, { viewport = vp.size, textOverflow = checkText })
			expect(root:FindFirstChild("AlertBanner") == nil, "AlertBanner unmounted when showAlert is false")
			const bow = valList:FindFirstChild("Val_Bow") :: Frame
			expect(valList:FindFirstChild("Val_Shield") == nil, "Val_Shield unmounted")
			env.expectSpacing({ potion, bow, sword }, "Y", 4)

			-- Switch to forIndex tab and mutate
			controls.tab:set("index")
			controls.indexItems:set({ 100, 200, 300, 400 })
			flush()
			RobloxLayout.fitsParent(root :: GuiObject)
			RobloxLayout.audit(root, { viewport = vp.size, textOverflow = checkText })
			const idxList = root:FindFirstChild("IndexList") :: Frame
			expect(idxList ~= nil, "IndexList mounted on switch")
			const i1 = idxList:FindFirstChild("Idx_1") :: Frame
			const i2 = idxList:FindFirstChild("Idx_2") :: Frame
			const i3 = idxList:FindFirstChild("Idx_3") :: Frame
			const i4 = idxList:FindFirstChild("Idx_4") :: Frame
			env.expectSpacing({ i1, i2, i3, i4 }, "Y", 4)
			RobloxLayout.aligned({ i1, i2, i3, i4 }, "left")
		end,
	}
)

sert.laws.differential("conditional · forValue and forIndex reconciliation matches functional oracle", {
	gen = sert.gen.list(sert.gen.list(sert.gen.pick({ "A", "B", "C", "D", "E", "F" }), 0, 5), 1, 8),
	oracle = function(steps: { { string } })
		const final = steps[#steps]
		const byVal: { string } = {}
		const seen: { [string]: boolean } = {}
		local rank = 0
		for _, item in final do
			if not seen[item] then
				seen[item] = true
				rank += 1
				table.insert(byVal, `{rank}:{item}`)
			end
		end
		const byIdx: { string } = {}
		for i, item in final do
			table.insert(byIdx, `{i}={item}`)
		end
		return `{table.concat(byVal, ",")}|{table.concat(byIdx, ",")}`
	end,
	sut = function(steps: { { string } })
		const valSig = Flux.signal({} :: { string })
		const idxSig = Flux.signal({} :: { string })
		local valContainer: Frame
		local idxContainer: Frame
		const scope = Flux.scope(function()
			valContainer = Flux.new("Frame")({
				Flux.forValue(valSig, function(idxNode, val)
					return Flux.new("TextLabel")({
						Name = val,
						LayoutOrder = idxNode,
						Text = function()
							return `{idxNode()}:{val}`
						end,
					})
				end),
			})
			idxContainer = Flux.new("Frame")({
				Flux.forIndex(idxSig, function(idx, valNode)
					return Flux.new("TextLabel")({
						Name = `Slot_{idx}`,
						LayoutOrder = idx,
						Text = function()
							return `{idx}={valNode()}`
						end,
					})
				end),
			})
		end)
		for _, step in steps do
			const uniq: { string } = {}
			const seen: { [string]: boolean } = {}
			for _, v in step do
				if not seen[v] then
					seen[v] = true
					table.insert(uniq, v)
				end
			end
			valSig:set(uniq)
			idxSig:set(step)
			flush()
		end
		const valChildren = valContainer:GetChildren()
		table.sort(valChildren, function(a: any, b: any)
			return a.LayoutOrder < b.LayoutOrder
		end)
		const gotVal: { string } = {}
		for _, c in valChildren do
			table.insert(gotVal, (c :: TextLabel).Text)
		end

		const idxChildren = idxContainer:GetChildren()
		table.sort(idxChildren, function(a: any, b: any)
			return a.LayoutOrder < b.LayoutOrder
		end)
		const gotIdx: { string } = {}
		for _, c in idxChildren do
			table.insert(gotIdx, (c :: TextLabel).Text)
		end

		scope:Destroy()
		valContainer:Destroy()
		idxContainer:Destroy()
		flush()
		return `{table.concat(gotVal, ",")}|{table.concat(gotIdx, ",")}`
	end,
}, { runs = 60 })

test(
	"forKey · maps by key once per item, keeps untouched rows asleep, warns on duplicate keys, and cleans up scopes",
	function()
		type Entry = { id: string?, label: string }
		const rowA: Entry = { id = "a", label = "Alpha" }
		const rowB: Entry = { id = "b", label = "Beta" }
		const list = Flux.signal({ rowA, rowB })
		local builds = 0
		local keyCalls = 0
		const evalsByKey: { [string]: number } = { a = 0, b = 0 }
		local unmounted = 0

		const scope, mapped = Flux.scope(function()
			return Flux.forKey(list, function(entry: Entry)
				keyCalls += 1
				return entry.id
			end, function(index, item)
				builds += 1
				Flux.cleanup(function()
					unmounted += 1
				end)
				const labelComp = Flux.computed(function()
					const cur = item()
					if cur.id then
						evalsByKey[cur.id] = (evalsByKey[cur.id] or 0) + 1
					end
					return cur.label
				end)
				return Flux.computed(function()
					return `{index()}:{labelComp()}`
				end)
			end)
		end)

		flush()
		expect(mapped()[1]() == "1:Alpha" and mapped()[2]() == "2:Beta", "initial mapped rows")
		expect(builds == 2, "two unique keys built initially")
		expect(keyCalls == 2, "keyOf called exactly once per item on initial pass")
		expect(evalsByKey.a == 1 and evalsByKey.b == 1, "each row evaluated once")

		-- Update only rowB (keeping rowA identical reference) -> rowA's item signal stays asleep!
		keyCalls = 0
		const uniqueWarnings = env.warnings(function()
			list:set({ rowA, { id = "b", label = "Beta2" } })
			expect(mapped()[1]() == "1:Alpha" and mapped()[2]() == "2:Beta2", "updated rowB label")
		end)
		expect(#uniqueWarnings == 0, "unique keys emit zero warnings")
		expect(keyCalls == 2, "keyOf called once per item on update")
		expect(builds == 2, "no rows rebuilt")
		expect(evalsByKey.a == 1 and evalsByKey.b == 2, "unchanged sibling rowA stays asleep in O(1)")

		-- Reorder and rebuild both tables
		list:set({
			{ id = "b", label = "Beta3" },
			{ id = "a", label = "Alpha2" },
		})
		flush()
		expect(builds == 2, "rebuilt item tables with existing keys update in place without rebuilding rows")
		expect(mapped()[1]() == "1:Beta3" and mapped()[2]() == "2:Alpha2", "updated labels and reordered indices")

		-- Replacing one of two unique keys with a duplicate of the other still sweeps the evicted key ('b') even though #list == 2
		const dupSweepWarnings = env.warnings(function()
			list:set({
				{ id = "a", label = "Alpha3" },
				{ id = "a", label = "AlphaDup" },
			})
			mapped()
			flush()
		end)
		expect(
			#dupSweepWarnings == 1 and unmounted == 1,
			"evicted key 'b' unmounts even when duplicate keeps #list == 2"
		)

		-- Duplicate keys warn with Flux.forKey prefix
		const warned = env.warnings(function()
			list:set({
				{ id = "dup", label = "First" },
				{ id = "dup", label = "Second" },
			})
			mapped()
			flush()
		end)
		expect(
			#warned == 1 and string.find(warned[1], "[Flux] forKey:", 1, true) ~= nil,
			"duplicate keys warn accurately"
		)
		expect(unmounted == 2, "leaving key 'a' unmounts and runs row cleanups")

		-- Item with nil key falls back to item identity, and itemNode destroys on eviction and mapper Destroy
		const rawItem: Entry = { id = nil, label = "NilKey" }
		local itemDestroyed = 0
		const itemScope, mappedItems = Flux.scope(function()
			return Flux.forKey(list, function(e: Entry)
				return e.id
			end, function(_idx, itemNode)
				itemNode:onDestroy(function()
					itemDestroyed += 1
				end)
				return "row"
			end)
		end)
		list:set({ rawItem, { id = "keep", label = "Keep" } })
		mapped()
		mappedItems()
		flush()
		expect(mapped()[1]() == "1:NilKey" and builds == 5 and unmounted == 3, "nil key falls back to item identity")
		list:set({ { id = "keep", label = "Keep" } })
		mapped()
		mappedItems()
		flush()
		expect(itemDestroyed == 1, "evicting a keyed row destroys its item signal")
		itemScope:Destroy()
		expect(itemDestroyed == 2, "destroying forKey destroys remaining item signals")

		scope:Destroy()
		expect(unmounted == 5, "destroying outer scope tears down remaining mapped row")
	end
)

test("conditional · show/presence error recovery, stale exit done guard, and selector sweep/Destroy", function()
	-- show: factory reads are untracked; throwing directly from a mounted branch resets output from non-nil to nil and resets activeKey
	const cond = Flux.signal(0 :: any)
	const innerUntracked = Flux.signal("a")
	local showBuilds = 0
	const showScope, shown = Flux.scope(function()
		return Flux.showKeyed(cond, function(val)
			showBuilds += 1
			innerUntracked() -- must be untracked by driver
			const v = val()
			if v == 1 then
				error("branch boom")
			end
			return `ok:{tostring(v)}`
		end)
	end)
	flush()
	expect(shown() == "ok:0" and showBuilds == 1, "initial showKeyed value")
	innerUntracked:set("b")
	flush()
	expect(showBuilds == 1, "reads inside show factory do not re-trigger driver")
	cond:set(1) -- transition directly from mounted "ok:0" to throwing branch so set(output, nil) is exercised
	const warned = env.warnings(flush)
	expect(#warned == 1 and shown() == nil, "throwing branch warns and resets non-nil output to nil")
	-- Also verify non-keyed show resets activeKey so a subsequent truthy value re-mounts
	const boolCond = Flux.signal(false :: any)
	const boolShow = Flux.show(boolCond, function(val)
		const v = val()
		if v == 1 then
			error("bool boom")
		end
		return `ok:{tostring(v)}`
	end)
	boolCond:set(1)
	env.warnings(flush)
	boolCond:set(2)
	flush()
	expect(boolShow() == "ok:2", "healing on next truthy value re-mounts cleanly")
	boolShow:Destroy()
	boolCond:Destroy()
	showScope:Destroy()

	-- presence: throwing mount destroys exit node and resets output; factory reads are untracked; premature done() is ignored
	local badExitDestroyed = 0
	const badPresCond = Flux.signal(false)
	const badPres = Flux.presence(badPresCond, function(exiting)
		exiting:onDestroy(function()
			badExitDestroyed += 1
		end)
		error("presence boom")
	end)
	flush()
	badPresCond:set(true)
	const presWarned = env.warnings(flush)
	expect(
		#presWarned == 1 and badPres() == nil and badExitDestroyed == 1,
		"throwing presence destroys exit node and leaves output nil"
	)
	badPres:Destroy()

	const presCond = Flux.signal(true)
	const presUntracked = Flux.signal(1)
	local presMounts = 0
	local capturedDone: (() -> ())? = nil
	local capturedExiting: any = nil
	local exitNodeDestroyed = 0
	const presScope, pres = Flux.scope(function()
		return Flux.presence(presCond, function(exiting, done)
			presMounts += 1
			presUntracked()
			capturedExiting = exiting
			capturedDone = done
			exiting:onDestroy(function()
				exitNodeDestroyed += 1
			end)
			return "mounted"
		end)
	end)
	flush()
	presUntracked:set(2)
	flush()
	expect(pres() == "mounted" and presMounts == 1 and capturedExiting() == false, "presence mounted untracked");
	(capturedDone :: () -> ())() -- premature done while present: must be ignored
	flush()
	expect(pres() == "mounted", "premature done() while not exiting is ignored")

	presCond:set(false)
	flush()
	expect(capturedExiting() == true and pres() == "mounted", "first exit started")
	presCond:set(true)
	flush()
	expect(capturedExiting() == false and pres() == "mounted", "re-entry cancels first exit")
	presCond:set(false)
	flush()
	expect(capturedExiting() == true, "second exit started");
	(capturedDone :: () -> ())()
	flush()
	expect(pres() == nil and exitNodeDestroyed == 1, "completing second exit unmounts and destroys exiting node")
	presScope:Destroy()

	-- selector: >40 unobserved keys sweep cleanly while keeping 20 observed keys, and Destroy tears down per-key nodes
	const selSrc = Flux.signal(1)
	const sel = Flux.selector(selSrc)
	const obsScopes = {}
	for i = 1, 20 do
		const k = i
		obsScopes[i] = Flux.scope(function()
			Flux.effect(function()
				sel(k)
			end)
		end)
	end
	for i = 21, 70 do
		const k = i
		const tempScope = Flux.scope(function()
			Flux.effect(function()
				sel(k)
			end)
		end)
		flush()
		tempScope:Destroy() -- drops observer so _nodes[k] becomes eligible for sweep
	end
	selSrc:set(2)
	flush()
	expect(sel(2) == true and sel(1) == false, "observed keys stay accurate after temporary readers detach")
	const keyInner = (sel :: any)._nodes[2]
	expect(keyInner ~= nil and keyInner[4] ~= nil, "active key has live internal signal before Destroy")
	sel:Destroy()
	expect(keyInner[4] == nil and (sel :: any)._nodes == nil, "selector:Destroy destroys internal per-key nodes")
	for _, pair in obsScopes do
		pair:Destroy()
	end
end)

test("show · value accessor keeps lastValid during branch switch and onDestroy", function()
	const user = Flux.signal({ name = "Ada" } :: { name: string }?)
	local onDestroyVal: any = nil
	local seenName: string? = nil

	const node = Flux.show(user, function(value)
		const upper = Flux.computed(function()
			return string.upper(value().name)
		end)
		Flux.effect(function()
			seenName = upper()
		end)
		Flux.cleanup(function()
			onDestroyVal = value()
		end)
		return upper
	end)

	flush()
	expect(seenName == "ADA", "initial mounted branch computes name")

	user:set({ name = "Grace" })
	flush()
	expect(seenName == "GRACE", "truthy update keeps branch alive and updates derived value")

	const warnings = env.warnings(function()
		user:set(nil)
		flush()
	end)
	expect(#warnings == 0, `switching away from branch should not error on inner computed, got {#warnings}`)
	expect(onDestroyVal ~= nil and onDestroyVal.name == "Grace", "onDestroy reads last valid branch value")
	expect(node() == nil, "show output clears to nil after branch unmounts")

	node:Destroy()
end)

test("forIndex / forValue / forKey · non-table transitions clean up rows and recover from aborted builds", function()
	local destroyed = 0
	const list = Flux.signal({ "a", "b" } :: any)
	const mapped = Flux.forIndex(list, function(_, item)
		Flux.cleanup(function()
			destroyed += 1
		end)
		return item
	end)

	const first = mapped()
	expect(#first == 2, "forIndex maps initial rows")
	list:set(nil :: any)
	const cleared = mapped()
	expect(#cleared == 0, "forIndex returns empty array on nil source")
	expect(destroyed == 2, `forIndex destroys previous rows on non-table transition, got {destroyed}`)

	list:set({ "c" })
	expect(#mapped() == 1 and mapped()[1]() == "c", "forIndex rebuilds cleanly after nil source")
	mapped:Destroy()

	-- Aborted rebuild + non-table transition resets cache and recovers
	local shouldThrow = true
	const keyedSource = Flux.signal({ { id = 1 }, { id = 2 } } :: any)
	local partialCleaned = 0
	const keyed = Flux.forKey(keyedSource, function(item)
		return item.id
	end, function(_, item)
		if shouldThrow and item:peek().id == 2 then
			error("row 2 boom")
		end
		Flux.cleanup(function()
			partialCleaned += 1
		end)
		return item
	end)

	const ok = pcall(function()
		return keyed()
	end)
	expect(not ok, "aborted row build raises on read")

	shouldThrow = false
	keyedSource:set("not-a-table" :: any)
	expect(#keyed() == 0, "non-table transition after aborted rebuild returns empty table")
	expect(partialCleaned == 1, `non-table transition cleans up surviving partial row, got {partialCleaned}`)

	keyedSource:set({ { id = 3 } })
	const recovered = keyed()
	expect(#recovered == 1 and recovered[1]().id == 3, "forKey recovers cleanly after non-table reset")
	keyed:Destroy()
end)

test("forIndex / forValue / forKey · rejects non-function callbacks eagerly", function()
	expect(not pcall(Flux.forIndex, {}, 123 :: any), "forIndex rejects non-function mapFn")
	expect(not pcall(Flux.forValue, {}, "bad" :: any), "forValue rejects non-function mapFn")
	expect(not pcall(Flux.forKey, {}, "bad" :: any, function()
		return 1
	end), "forKey rejects non-function keyOf")
	expect(not pcall(Flux.forKey, {}, function(v: any)
		return v
	end, "bad" :: any), "forKey rejects non-function mapFn")
end)

test("forValue / forKey / selector · handles NaN safely without table index errors", function()
	const nan = 0 / 0

	const valWarnings = env.warnings(function()
		const mapped = Flux.forValue({ nan, nan }, function(idx)
			return idx
		end)
		expect(#mapped() == 2, "forValue maps array containing duplicate NaN without crashing")
		mapped:Destroy()
	end)
	expect(#valWarnings == 1, `forValue warns once on duplicate NaN items, got {#valWarnings}`)

	const keyWarnings = env.warnings(function()
		const mapped = Flux.forKey({ nan }, function(item)
			return item
		end, function(_, item)
			return item
		end)
		const rows = mapped()
		expect(#rows == 1 and rows[1]() ~= rows[1](), "forKey maps NaN entry with identity fallback")
		mapped:Destroy()
	end)
	expect(#keyWarnings == 1, `forKey warns once on NaN key fallback, got {#keyWarnings}`)

	const src = Flux.signal(nan :: any)
	const defaultSel = Flux.selector(src)
	local defaultSeen: boolean? = nil
	const e1 = Flux.effect(function()
		defaultSeen = defaultSel(nan)
	end)
	flush()
	expect(defaultSeen == false, "default selector treats NaN == NaN as false without table index error")
	src:set(1)
	flush()
	expect(defaultSeen == false and defaultSel(1) == true, "default selector still matches non-NaN keys")

	const nanSel = Flux.selector(src, function(a, b)
		return (a ~= a and b ~= b) or a == b
	end)
	local nanSeen: boolean? = nil
	const e2 = Flux.effect(function()
		nanSeen = nanSel(nan)
	end)
	flush()
	expect(nanSeen == false, "custom selector reads initial non-NaN state for NaN key")
	src:set(nan)
	flush()
	expect(nanSeen == true, "custom selector flips observed NaN slot to true when source becomes NaN")
	src:set(2)
	flush()
	expect(nanSeen == false, "custom selector flips observed NaN slot back to false when leaving NaN")

	e1:Destroy()
	e2:Destroy()
	defaultSel:Destroy()
	nanSel:Destroy()
end)

test(
	"forIndex / forValue / forKey · empty-list fallback caches scope while empty and disposes on fill, non-table, or destroy",
	function()
		local emptyRuns, emptyCleanups = 0, 0
		const list = Flux.signal({} :: { any })

		for _, entry in
			{
				{
					name = "forIndex",
					make = function(src: any, fb: any)
						return Flux.forIndex(src, function(_i, item)
							return Flux.new("Frame")({ Name = tostring(item()) })
						end, fb)
					end,
				},
				{
					name = "forValue",
					make = function(src: any, fb: any)
						return Flux.forValue(src, function(_i, value)
							return Flux.new("Frame")({ Name = tostring(value) })
						end, fb)
					end,
				},
				{
					name = "forKey",
					make = function(src: any, fb: any)
						return Flux.forKey(src, function(item)
							return item.id
						end, function(_i, item)
							return Flux.new("Frame")({ Name = item().name })
						end, fb)
					end,
				},
			}
		do
			emptyRuns, emptyCleanups = 0, 0
			list:set({})
			const tick = Flux.signal(0)
			local tickEffects = 0
			const mapped = entry.make(list, function()
				emptyRuns += 1
				Flux.effect(function()
					tick()
					tickEffects += 1
				end)
				Flux.cleanup(function()
					emptyCleanups += 1
				end)
				return Flux.new("TextLabel")({ Name = `Empty_{emptyRuns}` })
			end)
			const host = Flux.new("Frame")({
				mapped,
			})
			flush()
			const firstOut = host:FindFirstChild("Empty_1")
			expect(emptyRuns == 1 and firstOut ~= nil, `{entry.name}: initial empty list mounts fallback`)
			expect(tickEffects == 1, `{entry.name}: fallback scoped effect ran`)

			list:set({})
			flush()
			expect(
				emptyRuns == 1 and host:FindFirstChild("Empty_1") == firstOut and emptyCleanups == 0,
				`{entry.name}: staying empty reuses cached fallback without remounting`
			)

			list:set({ if entry.name == "forKey" then { id = 1, name = "Row1" } else "Row1" })
			flush()
			expect(
				emptyCleanups == 1 and host:FindFirstChild("Empty_1") == nil and host:FindFirstChild("Row1") ~= nil,
				`{entry.name}: filling list disposes fallback scope and swaps to mapped row`
			)

			tick:set(1)
			flush()
			expect(tickEffects == 1, `{entry.name}: disposed fallback effect no longer reacts`)

			list:set({})
			flush()
			expect(
				emptyRuns == 2 and host:FindFirstChild("Empty_2") ~= nil and host:FindFirstChild("Row1") == nil,
				`{entry.name}: emptying list again mounts fresh fallback`
			)

			list:set(nil :: any)
			flush()
			expect(
				emptyRuns == 2 and emptyCleanups == 1 and host:FindFirstChild("Empty_2") ~= nil,
				`{entry.name}: nil list preserves active fallback`
			)

			list:set({})
			flush()
			expect(
				emptyRuns == 2 and host:FindFirstChild("Empty_2") ~= nil,
				`{entry.name}: returning to empty table keeps fallback mounted`
			)
			host:Destroy()
			flush()
			expect(
				#host:GetChildren() == 0 and emptyCleanups == 1,
				`{entry.name}: destroying host unparents fallback child while keeping unowned mapper alive`
			)
			mapped:Destroy()
			flush()
			expect(emptyCleanups == 2, `{entry.name}: destroying mapper disposes active fallback`)
		end

		-- Edge cases: nil-returning fallback, throwing fallback, and non-function fallback
		const emptySrc = Flux.signal({} :: { string })
		local nilRuns = 0
		const nilNode = Flux.forValue(emptySrc, function(_i, v)
			return v
		end, function()
			nilRuns += 1
			return nil
		end)
		expect(#nilNode() == 0 and nilRuns == 1, "nil-returning fallback produces empty array and caches")
		emptySrc:set({})
		expect(#nilNode() == 0 and nilRuns == 1, "cached nil-returning fallback does not rerun")
		nilNode:Destroy()

		const boomNode = Flux.forIndex({}, function()
			return 1
		end, function()
			error("empty boom")
		end)
		sert.throws(function()
			boomNode()
		end, "empty boom")
		boomNode:Destroy()

		sert.throws(function()
			Flux.forIndex({}, function()
				return 1
			end, "not a function" :: any)
		end, "fallback must be a function")

		-- Unowned Instance returned by fallback is destroyed when items mount, while plain tables are left untouched
		local plainDestroyed = 0
		const fbInst = env.Instance.new("Frame")
		const unownedSrc = Flux.signal({} :: { string })
		const unownedNode = Flux.forValue(unownedSrc, function(_i, v)
			return v
		end, function()
			return fbInst
		end)
		expect(#unownedNode() == 1 and unownedNode()[1] == fbInst, "unowned fallback Instance stays alive while empty")
		unownedSrc:set({ "x" })
		expect(unownedNode()[1] == "x", "filling list swaps out unowned fallback Instance")
		unownedNode:Destroy()

		const plainSrc = Flux.signal({} :: { string })
		const plainNode = Flux.forValue(plainSrc, function(_i, v)
			return v
		end, function()
			return {
				Destroy = function()
					plainDestroyed += 1
				end,
			}
		end)
		expect(#plainNode() == 1 and plainDestroyed == 0, "plain fallback table stays alive while empty")
		plainSrc:set({ "x" })
		expect(plainNode()[1] == "x" and plainDestroyed == 0, "plain fallback table is not auto-destroyed")
		plainNode:Destroy()

		-- Mapper row sweep accounting: replacing 2 rows with 1 new row (seen == cacheN - added) still sweeps old rows
		const sweepCleaned: { [string]: number } = {}
		const sweepSrc = Flux.signal({ "a", "b" })
		const sweepNode = Flux.forValue(sweepSrc, function(_i, v)
			Flux.cleanup(function()
				sweepCleaned[v] = (sweepCleaned[v] or 0) + 1
			end)
			return v
		end)
		expect(#sweepNode() == 2, "initial 2-item list builds both rows")
		sweepSrc:set({ "c" })
		expect(
			#sweepNode() == 1 and sweepCleaned.a == 1 and sweepCleaned.b == 1 and sweepCleaned.c == nil,
			"shrinking to 1 disjoint item sweeps both removed rows"
		)
		sweepSrc:set({})
		expect(#sweepNode() == 0 and sweepCleaned.c == 1, "emptying list sweeps final row")
		sweepNode:Destroy()

		-- forKey NaN key falls back to item identity and preserves mapped row across moves
		const nanRow = { name = "nan" }
		const okRow = { id = "ok", name = "ok" }
		const nanSrc = Flux.signal({ nanRow } :: { any })
		local nanBuilds, nanCleanups = 0, 0
		local nanLastIdx: any = nil
		local nanNode: any
		const nanWarns = env.warnings(function()
			nanNode = Flux.forKey(nanSrc, function(item)
				return if item == nanRow then 0 / 0 else item.id
			end, function(idx, item)
				if item() == nanRow then
					nanBuilds += 1
					nanLastIdx = idx
					Flux.cleanup(function()
						nanCleanups += 1
					end)
				end
				return item().name
			end)
			expect(nanNode()[1] == "nan" and nanBuilds == 1 and nanLastIdx() == 1, "forKey builds NaN-key row")
			nanSrc:set({ okRow, nanRow })
			expect(
				nanNode()[1] == "ok"
					and nanNode()[2] == "nan"
					and nanBuilds == 1
					and nanCleanups == 0
					and nanLastIdx() == 2,
				"forKey reuses NaN-key row by item identity when moved"
			)
		end)
		expect(#nanWarns == 2, "forKey warns on each NaN key evaluation")
		nanNode:Destroy()

		-- Aborted mapper rebuild -> non-table reset cleans partial rows and preserves outer tracking
		local shouldThrow = true
		const abortSrc = Flux.signal({ "first", "boom" } :: { string }?)
		const afterSrc = Flux.signal(0)
		local firstCleaned = 0
		const abortNode = Flux.forValue(abortSrc, function(_i, v)
			if v == "boom" and shouldThrow then
				error("row boom")
			end
			if v == "first" then
				Flux.cleanup(function()
					firstCleaned += 1
				end)
			end
			return v
		end)
		sert.throws(function()
			abortNode()
		end, "row boom")
		expect(firstCleaned == 0, "aborted rebuild leaves already-created row alive until reset")

		local outerRuns = 0
		const outer = Flux.computed(function()
			outerRuns += 1
			pcall(function()
				return abortNode()
			end)
			return afterSrc()
		end)
		abortSrc:set(nil)
		expect(outer() == 0 and firstCleaned == 1, "non-table transition after aborted rebuild cleans partial rows")
		afterSrc:set(1)
		expect(outer() == 1 and outerRuns == 2, "retrack after non-table cleanup keeps downstream reads tracked")
		shouldThrow = false
		abortSrc:set({ "recovered" })
		expect(abortNode()[1] == "recovered", "mapper recovers cleanly after non-table reset")
		outer:Destroy()
		abortNode:Destroy()

		-- Throwing empty fallback preserves outer reactive tracking via retrack
		const errSrc = Flux.signal({} :: { string })
		const errAfter = Flux.signal(10)
		const errNode = Flux.forIndex(errSrc, function(_i, v)
			return v
		end, function()
			error("empty retrack boom")
		end)
		local errOuterRuns = 0
		const errOuter = Flux.computed(function()
			errOuterRuns += 1
			pcall(function()
				return errNode()
			end)
			return errAfter()
		end)
		expect(errOuter() == 10 and errOuterRuns == 1, "outer computed captures fallback throw")
		errAfter:set(20)
		expect(
			errOuter() == 20 and errOuterRuns == 2,
			"retrack after throwing empty fallback keeps downstream reads tracked"
		)
		errOuter:Destroy()
		errNode:Destroy()
	end
)

test(
	"forIndex, forValue, forKey · throwing mapFn or keyOf cleans up row state and preserves outer tracking",
	function()
		const function verifyThrowingMapper(
			label: string,
			makeMapped: (src: any, onRow: (failNow: boolean) -> ()) -> any
		)
			const src = Flux.signal({ { id = 1 }, { id = 2 } })
			const ping = Flux.signal(0)
			const outerDep = Flux.signal("a")
			local cleanups = 0
			local leakedRuns = 0
			local outerRuns = 0

			const mapped = makeMapped(src, function(failNow: boolean)
				if failNow then
					Flux.cleanup(function()
						cleanups += 1
					end)
					Flux.effect(function()
						ping()
						leakedRuns += 1
					end)
					error(`{label} boom`, 0)
				end
			end)

			const outer = Flux.computed(function()
				outerRuns += 1
				const ok = pcall(mapped)
				return { ok = ok, dep = outerDep() }
			end)

			const res1 = outer()
			expect(not res1.ok and res1.dep == "a" and outerRuns == 1, `{label}: throwing mapper error caught cleanly`)
			expect(cleanups == 1, `{label}: row cleanup runs when mapper throws (got {cleanups})`)

			const baselineLeaked = leakedRuns
			ping:set(1)
			flush()
			expect(leakedRuns == baselineLeaked, `{label}: leaked row effects do not survive throw`)

			outerDep:set("b")
			const res2 = outer()
			expect(
				not res2.ok and res2.dep == "b" and outerRuns == 2,
				`{label}: outer computed retains downstream tracking after throw`
			)

			outer:Destroy()
			mapped:Destroy()
			src:Destroy()
			ping:Destroy()
			outerDep:Destroy()
		end

		verifyThrowingMapper("forIndex", function(src, onRow)
			return Flux.forIndex(src, function(idx)
				onRow(idx == 2)
				return idx
			end)
		end)

		verifyThrowingMapper("forValue", function(src, onRow)
			return Flux.forValue(src, function(_idx, val)
				onRow(val.id == 2)
				return val.id
			end)
		end)

		verifyThrowingMapper("forKey mapFn", function(src, onRow)
			return Flux.forKey(src, function(item)
				return item.id
			end, function(idx)
				onRow(idx:peek() == 2)
				return idx:peek()
			end)
		end)

		-- Throwing keyOf in forKey cleans up built rows on recovery sweep and restores outer tracking
		const src = Flux.signal({ { id = 1 }, { id = 2 } })
		const outerDep = Flux.signal(1)
		local keyOuterRuns = 0
		local rowCleanups = 0
		local throwKey = true
		const mappedKey = Flux.forKey(src, function(item)
			if throwKey and item.id == 2 then
				error("keyOf boom", 0)
			end
			return item.id
		end, function(_idx, item)
			Flux.cleanup(function()
				rowCleanups += 1
			end)
			return item:peek().id
		end)
		const outer = Flux.computed(function()
			keyOuterRuns += 1
			const ok = pcall(mappedKey)
			return { ok = ok, dep = outerDep() }
		end)
		const r1 = outer()
		expect(not r1.ok and r1.dep == 1 and keyOuterRuns == 1, "forKey keyOf error propagates cleanly")
		outerDep:set(2)
		const r2 = outer()
		expect(
			not r2.ok and r2.dep == 2 and keyOuterRuns == 2,
			"forKey keyOf throw preserves outer downstream tracking"
		)
		throwKey = false
		src:set({ { id = 3 } })
		const r3 = outer()
		expect(r3.ok and rowCleanups == 1, "forKey sweep cleans up rows cached before aborted keyOf throw")
		outer:Destroy()
		mappedKey:Destroy()
		src:Destroy()
		outerDep:Destroy()
	end
)

test("presence · rapid hide/show race keeps remounted branch alive and ignores stale done", function()
	const cond = Flux.signal(true)
	local staleDone: (() -> ())? = nil
	local activeExit: any = nil
	local mounts = 0
	local unmounts = 0

	const p = Flux.presence(cond, function(exiting, done)
		mounts += 1
		const id = mounts
		staleDone = done
		activeExit = exiting
		Flux.cleanup(function()
			unmounts += 1
		end)
		return `branch-{id}`
	end)
	flush()
	expect(p() == "branch-1" and mounts == 1 and unmounts == 0, "initially mounted")

	-- Hide and finish exiting
	cond:set(false)
	flush()
	expect(activeExit:get() == true, "entering exit state")
	const done1 = staleDone :: () -> ()
	done1()
	flush()
	expect(p() == nil and unmounts == 1, "done unmounts first branch")

	-- Remount new branch; calling stale done1 from branch-1 must not close branch-2
	cond:set(true)
	flush()
	expect(p() == "branch-2" and mounts == 2 and activeExit:get() == false, "remounted second branch")
	const done2 = staleDone :: () -> ()
	done1()
	flush()
	expect(p() == "branch-2" and unmounts == 1, "stale done ignored on active branch-2")

	-- Rapid hide -> stale done1 must not finish branch-2's exit, then show cancels exit, then hide -> done2 closes it
	cond:set(false)
	flush()
	done1()
	flush()
	expect(
		p() == "branch-2" and activeExit:get() == true and unmounts == 1,
		"stale done ignored during exit of branch-2"
	)

	cond:set(true)
	flush()
	expect(p() == "branch-2" and activeExit:get() == false, "re-showing before done cancels exit")
	done2() -- done2 while not exiting is a no-op
	flush()
	expect(p() == "branch-2" and unmounts == 1, "done while not exiting is ignored")

	cond:set(false)
	flush()
	done2()
	flush()
	expect(p() == nil and unmounts == 2, "matching done unmounts branch-2")
	p:Destroy()
	cond:Destroy()
end)

test("conditional & mapper · mid-build destruction and selector NaN/destroy edge cases", function()
	-- 1. show: destroy output inside previous branch cleanup during switch (hits L107-108)
	const s1 = Flux.signal(1)
	local out1: any = nil
	out1 = Flux.showKeyed(s1, function(v)
		const cur = v()
		if cur == 1 then
			Flux.cleanup(function()
				out1:Destroy()
			end)
		end
		return `v-{cur}`
	end)
	flush()
	s1:set(2)
	flush()
	expect(out1() == nil, "destroying show during previous branch cleanup cleanly aborts")
	s1:Destroy()

	-- 2. show & presence: destroy output synchronously inside factory
	const s2 = Flux.signal(false)
	local out2: any = nil
	out2 = Flux.show(s2, function()
		Flux.cleanup(function() end)
		out2:Destroy()
		return "unreachable"
	end)
	s2:set(true)
	flush()
	expect(out2() == nil, "destroying show inside factory cleans up mounted branch")
	s2:Destroy()

	const pCond = Flux.signal(false)
	local pOut: any = nil
	pOut = Flux.presence(pCond, function()
		Flux.cleanup(function() end)
		pOut:Destroy()
		return "unreachable"
	end)
	pCond:set(true)
	flush()
	expect(pOut() == nil, "destroying presence inside component cleans up mounted branch")
	pCond:Destroy()

	-- 3. forValue / forKey: destroy mapper output mid-iteration and inside empty fallback (hits L420-421, L479-488, L521-528)
	const listSig = Flux.signal({ "first", "second" })
	local mapOut: any = nil
	local rowCleanups = 0
	mapOut = Flux.forKey(listSig, function(v)
		return v
	end, function(_idx, item)
		const cur = item:peek()
		Flux.cleanup(function()
			rowCleanups += 1
		end)
		if cur == "first" then
			mapOut:Destroy()
		end
		return cur
	end)
	mapOut()
	expect(rowCleanups == 1, "row cleanup runs when forKey destroyed mid-loop")
	listSig:Destroy()

	const emptySig = Flux.signal({})
	local emptyOut: any = nil
	local emptyCleanups = 0
	emptyOut = Flux.forIndex(emptySig, function(_idx, v)
		return v
	end, function()
		Flux.cleanup(function()
			emptyCleanups += 1
		end)
		emptyOut:Destroy()
		return "empty"
	end)
	emptyOut()
	expect(emptyCleanups == 1, "empty fallback cleanup runs when mapper destroyed in fallback")
	emptySig:Destroy()

	-- 4. forValue nil yielded by custom iterator warns and skips cleanly (hits L439-440)
	const customIter = setmetatable({}, {
		__iter = function()
			local i = 0
			return function()
				i += 1
				if i == 1 then
					return 1, nil
				elseif i == 2 then
					return 2, "ok"
				end
				return nil
			end
		end,
	})
	const nilIterSig = Flux.signal(customIter)
	local nilMapped: any = nil
	const warned = env.warnings(function()
		nilMapped = Flux.forValue(nilIterSig, function(_idx, val)
			return val
		end)
		nilMapped()
	end)
	const resNil = nilMapped()
	expect(#warned == 1 and resNil[1] == nil and resNil[2] == "ok", "forValue skips yielded nil items")
	nilMapped:Destroy()
	nilIterSig:Destroy()

	-- 5. selector with NaN under default vs custom equals, plus destroyed selector error
	const nanSig = Flux.signal(0 / 0)
	const selDefault = Flux.selector(nanSig)
	const selNanEq = Flux.selector(nanSig, function(a, b)
		return (a ~= a and b ~= b) or a == b
	end)
	const defMatch = Flux.computed(function()
		return selDefault:get(0 / 0)
	end)
	const eqMatch = Flux.computed(function()
		return selNanEq:get(0 / 0)
	end)
	flush()
	expect(defMatch() == false, "default selector does not match NaN")
	expect(eqMatch() == true, "custom equals selector can match NaN")
	nanSig:set(1)
	flush()
	expect(eqMatch() == false, "leaving NaN clears match")
	nanSig:set(0 / 0)
	flush()
	expect(defMatch() == false and eqMatch() == true, "returning to NaN updates selectors cleanly")
	selDefault:Destroy()
	const okErr = pcall(function()
		selDefault:get(1)
	end)
	expect(not okErr, "reading destroyed selector errors")
	defMatch:Destroy()
	eqMatch:Destroy()
	selNanEq:Destroy()
	nanSig:Destroy()
end)

test(
	"conditional · presence/mapper error recovery, tracking restoration, and late destroyed presence done()",
	function()
		-- 1. Throwing presence branch cleans up exit node and restores outer effect tracking via untrack(fn)
		const visible = Flux.signal(false)
		const trackedAfter = Flux.signal(1)
		local afterCount = 0
		const presNode = Flux.presence(visible, function()
			error("presence mount failure")
		end)
		visible:set(true)
		const warns = env.warnings(flush)
		expect(#warns == 1, "throwing presence branch warns once")

		-- Also test late done() after destroying presence while exiting
		const vis2 = Flux.signal(true)
		local savedDone: (() -> ())? = nil
		const pres2 = Flux.presence(vis2, function(_exiting, done)
			savedDone = done
			return "alive"
		end)
		flush()
		expect(pres2() == "alive")
		vis2:set(false)
		flush()
		pres2:Destroy()
		if savedDone ~= nil then
			savedDone() -- late done() after destroy is a safe no-op
		end
		expect(presNode:peek() == nil, "destroyed/errored presence stays nil")
		const probeEff = Flux.effect(function()
			const _ = trackedAfter()
			afterCount += 1
		end)
		flush()
		trackedAfter:set(2)
		flush()
		expect(afterCount == 2, "tracking state restored cleanly after throwing presence")
		probeEff:Destroy()
		trackedAfter:Destroy()
		presNode:Destroy()
		visible:Destroy()
		vis2:Destroy()

		-- 2. Throwing mapper callback in forValue / forIndex / forKey cleans partial rows & recovers tracking
		const items = Flux.signal({ "ok", "boom" })
		local cleanups = 0
		for idx, makeMapper in
			{
				function()
					return Flux.forValue(items, function(_i, v)
						Flux.cleanup(function()
							cleanups += 1
						end)
						if v == "boom" then
							error("forValue fail")
						end
						return v
					end)
				end,
				function()
					return Flux.forIndex(items, function(_i, v)
						Flux.cleanup(function()
							cleanups += 1
						end)
						if Flux.read(v) == "boom" then
							error("forIndex fail")
						end
						return v
					end)
				end,
				function()
					return Flux.forKey(items, function(v)
						return v
					end, function(_i, v)
						Flux.cleanup(function()
							cleanups += 1
						end)
						if Flux.read(v) == "boom" then
							error("forKey fail")
						end
						return v
					end)
				end,
			}
		do
			const prevCleanups = cleanups
			const out: any = makeMapper()
			const okRun = pcall(function()
				out()
			end)
			expect(
				not okRun and cleanups > prevCleanups,
				`mapper #{idx} failure propagates error and disposes partial rows`
			)
			out:Destroy()
		end
		const afterMap = Flux.signal(1)
		local afterSeen = 0
		const afterEff = Flux.effect(function()
			afterSeen = afterMap()
		end)
		flush()
		afterMap:set(9)
		flush()
		expect(afterSeen == 9, "tracking remains intact after throwing mappers")
		afterEff:Destroy()
		afterMap:Destroy()
		items:Destroy()
	end
)

test("show / showKeyed / switch / presence · mount synchronously on frame 0 without flush()", function()
	const showCond = Flux.signal(true)
	const keyedVal = Flux.signal("alpha")
	const switchKey = Flux.signal("one")
	const presVis = Flux.signal(true)

	const s = Flux.scope(function()
		const nShow = Flux.show(showCond, function()
			return Flux.new("Frame")({ Name = "Frame0Show" })
		end)
		const nKeyed = Flux.showKeyed(keyedVal, function(v)
			return Flux.new("Frame")({ Name = `Frame0Key_{v()}` })
		end)
		const nSwitch = Flux.switch(switchKey)({
			one = function()
				return Flux.new("Frame")({ Name = "Frame0Switch" })
			end,
		})
		const nPres = Flux.presence(presVis, function()
			return Flux.new("Frame")({ Name = "Frame0Pres" })
		end)

		expect(nShow() ~= nil and nShow().Name == "Frame0Show", "show mounts synchronously on frame 0")
		expect(nKeyed() ~= nil and nKeyed().Name == "Frame0Key_alpha", "showKeyed mounts synchronously on frame 0")
		expect(nSwitch() ~= nil and nSwitch().Name == "Frame0Switch", "switch mounts synchronously on frame 0")
		expect(nPres() ~= nil and nPres().Name == "Frame0Pres", "presence mounts synchronously on frame 0")

		const host = Flux.new("Frame")({ nShow, nKeyed, nSwitch, nPres })
		expect(host:FindFirstChild("Frame0Show") ~= nil, "show child mounted in parent on frame 0")
		expect(host:FindFirstChild("Frame0Key_alpha") ~= nil, "showKeyed child mounted in parent on frame 0")
		expect(host:FindFirstChild("Frame0Switch") ~= nil, "switch child mounted in parent on frame 0")
		expect(host:FindFirstChild("Frame0Pres") ~= nil, "presence child mounted in parent on frame 0")
	end)
	s:Destroy()

	-- Throwing on frame 0 warns once and leaves no stale output
	local badNode: any = nil
	const warned = env.warnings(function()
		badNode = Flux.show(true, function()
			Flux.cleanup(function() end)
			error("frame0 boom")
		end)
	end)
	expect(#warned == 1 and badNode() == nil, "frame-0 throw warns once and resets output to nil")
	badNode:Destroy()
	showCond:Destroy()
	keyedVal:Destroy()
	switchKey:Destroy()
	presVis:Destroy()
end)

test("conditional · presence narrowed value arg and forKey nil item skip", function()
	const user = Flux.signal({ name = "Alice" } :: { name: string }?)
	local lastSeen = ""
	local finishExit: (() -> ())? = nil
	const p = Flux.presence(user, function(exiting, done, value)
		finishExit = done
		Flux.effect(function()
			const u = value()
			if exiting() then
				lastSeen = `exiting:{u.name}`
			else
				lastSeen = `live:{u.name}`
			end
		end)
		return value().name
	end)
	flush()
	expect(p:peek() == "Alice" and lastSeen == "live:Alice", "presence passes narrowed truthy value getter")
	user:set({ name = "Bob" })
	flush()
	expect(lastSeen == "live:Bob", "presence value() reacts to updated truthy payload")
	user:set(nil)
	flush()
	expect(lastSeen == "exiting:Bob" and p:peek() == "Alice", "presence value() holds last truthy value during exit")
	assert(finishExit ~= nil)
	finishExit()
	flush()
	expect(p:peek() == nil, "presence unmounts after done()")
	p:Destroy()
	user:Destroy()

	-- presence clears lastValid on exit completion and onDestroy so exiting payloads can be collected
	const collect = if env.IS_ROBLOX then nil else (_G :: any).collectgarbage
	if type(collect) == "function" then
		const weakPayload = setmetatable({}, { __mode = "v" }) :: { [number]: any }
		local exitDone: (() -> ())? = nil
		const payloadSig: any = Flux.signal({ tag = "retained-check" })
		weakPayload[1] = payloadSig:peek()
		const pGc = Flux.presence(payloadSig, function(_exiting, done, value)
			exitDone = done
			return value().tag
		end)
		flush()
		payloadSig:set(nil)
		flush()
		assert(exitDone ~= nil)
		exitDone()
		flush()
		for _ = 1, 4 do
			collect("collect")
		end
		expect(weakPayload[1] == nil, "presence releases lastValid payload after exit completes")
		pGc:Destroy()
		payloadSig:Destroy()

		const weakDestroyed = setmetatable({}, { __mode = "v" }) :: { [number]: any }
		const destroySig: any = Flux.signal({ tag = "destroy-check" })
		weakDestroyed[1] = destroySig:peek()
		const pDestroy = Flux.presence(destroySig, function(_exiting, _done, value)
			return value().tag
		end)
		flush()
		pDestroy:Destroy()
		destroySig:set(nil)
		destroySig:Destroy()
		for _ = 1, 4 do
			collect("collect")
		end
		expect(weakDestroyed[1] == nil, "presence releases lastValid payload on Destroy")
	end

	-- forKey skips nil items cleanly without crashing keyOf
	const sparse = Flux.signal({ [1] = { id = "a" }, [3] = { id = "c" } } :: any)
	const fk = Flux.forKey(sparse, function(item)
		return item.id
	end, function(_idx, item)
		return item().id
	end)
	const out = fk:get()
	expect(out[1] == "a" and out[3] == "c", "forKey maps sparse entries cleanly")
	fk:Destroy()
	sparse:Destroy()
end)

test(
	"forKey / forValue / forIndex · disposes unowned Instances on removal, non-table, fallback swap, destroy, and mid-build abort",
	function()
		const host = env.Instance.new("Frame")
		const function makeUnowned(name: string): any
			const f = env.Instance.new("Frame")
			f.Name = name
			f.Parent = host
			return f
		end

		-- 1. forKey: unowned Instance disposal on row removal, non-table reset, and Destroy
		const keyList = Flux.signal({ { id = 1 }, { id = 2 } } :: any)
		const keyFrames: { [number]: any } = {}
		const fk = Flux.forKey(keyList, function(item: any)
			return item.id
		end, function(_idx, item)
			const id = item:peek().id
			const f = makeUnowned(`Key_{id}`)
			keyFrames[id] = f
			return f
		end)
		fk:get()
		expect(keyFrames[1].Parent == host and keyFrames[2].Parent == host, "unowned key frames mounted")

		keyList:set({ { id = 1 } })
		fk:get()
		expect(keyFrames[2].Parent == nil, "removing a key disposes its unowned Instance")
		expect(keyFrames[1].Parent == host, "surviving key retains its unowned Instance")

		keyList:set(nil)
		fk:get()
		expect(keyFrames[1].Parent == nil, "non-table list disposes remaining unowned Instances")

		keyList:set({ { id = 3 } })
		fk:get()
		expect(keyFrames[3].Parent == host, "re-populated key mounts unowned Instance")
		fk:Destroy()
		expect(keyFrames[3].Parent == nil, "Destroy disposes unowned Instances in forKey")
		keyList:Destroy()

		-- 2. forValue & forIndex: unowned Instance disposal on removal and Destroy
		const valList = Flux.signal({ "a", "b" })
		const valFrames: { [string]: any } = {}
		const fv = Flux.forValue(valList, function(_idx, v)
			const f = makeUnowned(`Val_{v}`)
			valFrames[v] = f
			return f
		end)
		fv:get()
		valList:set({ "a" })
		fv:get()
		expect(valFrames.b.Parent == nil and valFrames.a.Parent == host, "forValue disposes removed unowned Instance")
		fv:Destroy()
		expect(valFrames.a.Parent == nil, "forValue Destroy disposes remaining unowned Instance")
		valList:Destroy()

		const idxList = Flux.signal({ 10, 20 })
		const idxFrames: { [number]: any } = {}
		const fi = Flux.forIndex(idxList, function(i, _item)
			const f = makeUnowned(`Idx_{i}`)
			idxFrames[i] = f
			return f
		end)
		fi:get()
		idxList:set({ 10 })
		fi:get()
		expect(idxFrames[2].Parent == nil and idxFrames[1].Parent == host, "forIndex disposes removed unowned Instance")
		fi:Destroy()
		expect(idxFrames[1].Parent == nil, "forIndex Destroy disposes remaining unowned Instance")
		idxList:Destroy()

		-- 3. Fallback unowned Instance disposal on non-empty transition, Destroy, and mid-fallback Destroy
		const fbList = Flux.signal({} :: { string })
		local lastFbFrame: any = nil
		const fbMap = Flux.forValue(fbList, function(_idx, v)
			return v
		end, function()
			const f = makeUnowned("EmptyFB")
			lastFbFrame = f
			return f
		end)
		fbMap:get()
		expect(lastFbFrame ~= nil and lastFbFrame.Parent == host, "fallback unowned Instance mounts while empty")
		const firstFb = lastFbFrame
		fbList:set({ "x" })
		fbMap:get()
		expect(firstFb.Parent == nil, "leaving empty list disposes fallback unowned Instance")
		fbList:set({})
		fbMap:get()
		const secondFb = lastFbFrame
		expect(secondFb ~= firstFb and secondFb.Parent == host, "re-entering empty list mounts fresh fallback")
		fbMap:Destroy()
		expect(secondFb.Parent == nil, "Destroy disposes active fallback unowned Instance")
		fbList:Destroy()

		const midFbList = Flux.signal({} :: { string })
		local midFbFrame: any = nil
		local midFbMap: any = nil
		midFbMap = Flux.forValue(midFbList, function(_idx, v)
			return v
		end, function()
			midFbMap:Destroy()
			const f = makeUnowned("MidDestroyFB")
			midFbFrame = f
			return f
		end)
		const midFbRes = midFbMap:get()
		expect(
			midFbFrame ~= nil and midFbFrame.Parent == nil,
			"mid-fallback Destroy disposes returned unowned Instance"
		)
		expect(midFbRes == nil, "mid-fallback Destroy does not commit destroyed fallback")
		midFbList:Destroy()

		-- 4. Mid-build Destroy in forKey cleans itemNode, disposes unowned Instance, and does not commit aborted frame
		const abortList = Flux.signal({ { id = "keep" } })
		local abortItemDestroyed = 0
		local abortFrame: any = nil
		local abortMap: any = nil
		abortMap = Flux.forKey(abortList, function(item)
			return item.id
		end, function(_idx, item)
			const id = item:peek().id
			if id == "keep" then
				return "K"
			end
			item:onDestroy(function()
				abortItemDestroyed += 1
			end)
			abortMap:Destroy()
			const f = makeUnowned("MidBuildAbort")
			abortFrame = f
			return f
		end)
		const beforeAbort = abortMap:get()
		expect(beforeAbort[1] == "K", "cached row builds normally before mid-build Destroy")
		abortList:set({ { id = "keep" }, { id = "abort" } })
		const afterAbort = abortMap:get()
		expect(abortItemDestroyed == 1, "mid-build Destroy disposes in-flight forKey itemNode")
		expect(abortFrame ~= nil and abortFrame.Parent == nil, "mid-build Destroy disposes returned unowned Instance")
		expect(afterAbort == nil, "mid-build Destroy leaves destroyed mapper output cleared")
		abortList:Destroy()

		-- 5. Throwing forKey callback disposes its per-row itemNode
		const errList = Flux.signal({ { id = "boom" } })
		local errItemDestroyed = 0
		const errMap = Flux.forKey(errList, function(item)
			return item.id
		end, function(_idx, item)
			item:onDestroy(function()
				errItemDestroyed += 1
			end)
			error("row build failed")
		end)
		const okErr = pcall(function()
			errMap:get()
		end)
		expect(not okErr and errItemDestroyed == 1, "throwing forKey callback cleans up its itemNode")
		errMap:Destroy()
		errList:Destroy()

		host:Destroy()
	end
)

test(
	"forKey / forValue · preserves output identity, resets lastOut across fallback/non-table, and sweeps duplicates",
	function()
		-- 1. Reusing identical mapped references preserves lastOut table identity
		const keyed = Flux.signal({ { id = 1, v = "a" }, { id = 2, v = "b" } })
		const mapped = Flux.forKey(keyed, function(item)
			return item.id
		end, function(_idx, _item)
			return "row"
		end)
		const out1 = mapped:get()
		keyed:set({ { id = 1, v = "a2" }, { id = 2, v = "b2" } })
		const out2 = mapped:get()
		expect(out2 == out1, "identical mapped output array reuses lastOut table identity")
		mapped:Destroy()
		keyed:Destroy()

		-- 2. Sparse updates beyond #out do not return stale lastOut
		const sparse = Flux.signal({ [1] = "a", [3] = "c" } :: any)
		const sparseMap = Flux.forValue(sparse, function(_idx, v)
			return v
		end)
		const s1 = sparseMap:get()
		sparse:set({ [1] = "a", [3] = "d" } :: any)
		const s2 = sparseMap:get()
		expect(s2 ~= s1 and s2[1] == "a" and s2[3] == "d", "sparse change beyond #out returns a fresh table")
		sparseMap:Destroy()
		sparse:Destroy()

		-- 3. Fallback and non-table transitions clear cached lastOut
		const list = Flux.signal({ "a" } :: any)
		const withFb = Flux.forValue(list, function(_idx, v)
			return v
		end, function()
			return "empty"
		end)
		const r1 = withFb:get()
		list:set({})
		const fbOut = withFb:get()
		expect(fbOut[1] == "empty", "empty list renders fallback")
		list:set({ "a" })
		const r2 = withFb:get()
		expect(r2 ~= r1 and r2[1] == "a", "returning from fallback produces a fresh output table")

		list:set(nil)
		withFb:get()
		list:set({ "a" })
		const r3 = withFb:get()
		expect(r3 ~= r2 and r3[1] == "a", "returning from non-table produces a fresh output table")
		withFb:Destroy()
		list:Destroy()

		-- 4. Duplicate keys shrinking unique key count still sweep removed rows
		const dupList = Flux.signal({ "a", "b", "c" })
		const swept: { [string]: boolean } = {}
		const dupMap = Flux.forValue(dupList, function(_idx, v)
			Flux.cleanup(function()
				swept[v] = true
			end)
			return v
		end)
		dupMap:get()
		dupList:set({ "a", "a" })
		const dupWarns = env.warnings(function()
			dupMap:get()
		end)
		expect(#dupWarns == 1, "duplicate values warn once")
		expect(swept.b == true and swept.c == true and not swept.a, "removed keys are swept despite duplicate entry")
		dupMap:Destroy()
		dupList:Destroy()
	end
)

test("show / showKeyed / switch · NaN keys, lastValid updates, and mid-build Destroy with ok and throw", function()
	-- 1. showKeyed NaN <-> finite key transitions in driver and value()
	const k = Flux.signal(0 / 0 :: number)
	local builds = 0
	local savedVal: (() -> number)? = nil
	const keyed = Flux.showKeyed(k, function(v)
		builds += 1
		savedVal = v
		return builds
	end)
	flush()
	expect(builds == 1 and savedVal ~= nil, "showKeyed mounts initial NaN branch")

	k:set(42)
	const heldNan = (savedVal :: () -> number)()
	expect(heldNan ~= heldNan, "value() holds NaN while activeKey is NaN and source changed to finite")
	flush()
	expect(builds == 2, "showKeyed remounts when leaving NaN for a finite key")

	k:set(0 / 0)
	const heldFinite = (savedVal :: () -> number)()
	expect(heldFinite == 42, "value() holds finite value while activeKey is finite and source changed to NaN")
	flush()
	expect(builds == 3, "showKeyed remounts when moving from a finite key to NaN")

	k:set(0 / 0, true)
	flush()
	expect(builds == 3, "showKeyed stays mounted across NaN -> NaN")
	keyed:Destroy()
	k:Destroy()

	-- 2. show records lastValid on initial mount, same-branch value() read, and same-branch driver flush
	const s0 = Flux.signal("init" :: string?)
	local v0: (() -> string)? = nil
	const n0 = Flux.show(s0, function(v)
		v0 = v
		return "ok"
	end)
	s0:set(nil)
	expect((v0 :: () -> string)() == "init", "initial mount records lastValid before unmount")
	n0:Destroy()
	s0:Destroy()

	const s1 = Flux.signal("a" :: string?)
	local v1: (() -> string)? = nil
	const n1 = Flux.show(s1, function(v)
		v1 = v
		return "ok"
	end)
	flush()
	s1:set("b")
	expect((v1 :: () -> string)() == "b", "value() reads live same-branch update before flush")
	s1:set(nil)
	expect((v1 :: () -> string)() == "b", "value() updated lastValid before condition turned falsy")
	n1:Destroy()
	s1:Destroy()

	const s2 = Flux.signal("a" :: string?)
	local v2: (() -> string)? = nil
	const n2 = Flux.show(s2, function(v)
		v2 = v
		return "ok"
	end)
	flush()
	s2:set("b")
	flush()
	s2:set(nil)
	expect((v2 :: () -> string)() == "b", "driver updated lastValid on same-branch flush")
	n2:Destroy()
	s2:Destroy()

	-- 3. Mid-build Destroy in show and switch cleans branch when ok and does not crash when factory also throws
	const cOk = Flux.signal(false)
	local okCleaned = 0
	local nOk: any = nil
	nOk = Flux.show(cOk, function()
		Flux.cleanup(function()
			okCleaned += 1
		end)
		nOk:Destroy()
		return "built"
	end)
	cOk:set(true)
	flush()
	expect(okCleaned == 1 and nOk:peek() == nil, "show mid-build Destroy cleans mounted branch and drops output")
	cOk:Destroy()

	const cErr = Flux.signal(false)
	local nErr: any = nil
	nErr = Flux.show(cErr, function()
		nErr:Destroy()
		error("mid-build boom")
	end)
	cErr:set(true)
	const errWarns = env.warnings(flush)
	expect(#errWarns == 0 and nErr:peek() == nil, "show mid-build Destroy + throw exits cleanly without warning")
	cErr:Destroy()

	const swKey = Flux.signal("off")
	local swCleaned = 0
	local swOk: any = nil
	swOk = Flux.switch(swKey)({
		on = function()
			Flux.cleanup(function()
				swCleaned += 1
			end)
			swOk:Destroy()
			return "on"
		end,
	})
	swKey:set("on")
	flush()
	expect(swCleaned == 1 and swOk:peek() == nil, "switch mid-build Destroy cleans branch scope")
	swKey:Destroy()
end)

test("presence · lastValid lifecycle, stale done() isolation, mid-build Destroy, and frame-0 warnings", function()
	-- 1. lastValid updated by value() before flush, by driver on flush, and cleared on Destroy
	const u1 = Flux.signal("a" :: string?)
	local pv1: (() -> string)? = nil
	const p1 = Flux.presence(u1, function(_ex, _done, v)
		pv1 = v
		return "ok"
	end)
	flush()
	u1:set("b")
	expect((pv1 :: () -> string)() == "b", "presence value() returns live truthy value before flush")
	u1:set(nil)
	expect((pv1 :: () -> string)() == "b", "presence value() updated lastValid before falsy transition")
	p1:Destroy()
	u1:Destroy()

	const u2 = Flux.signal("a" :: string?)
	local pv2: (() -> string)? = nil
	const p2 = Flux.presence(u2, function(_ex, _done, v)
		pv2 = v
		return "ok"
	end)
	flush()
	u2:set("b")
	flush()
	u2:set(nil)
	expect((pv2 :: () -> string)() == "b", "presence driver updated lastValid on truthy flush")
	p2:Destroy()
	expect((pv2 :: () -> string)() == nil, "presence Destroy clears lastValid")
	u2:Destroy()

	-- 2. Stale done() from an earlier mount cannot unmount a newer exiting mount
	const vis = Flux.signal(true)
	local mountNum = 0
	local done1: (() -> ())? = nil
	local done2: (() -> ())? = nil
	const pStale = Flux.presence(vis, function(_ex, done)
		mountNum += 1
		if mountNum == 1 then
			done1 = done
		else
			done2 = done
		end
		return `mount{mountNum}`
	end)
	flush()
	vis:set(false)
	flush()
	assert(done1 ~= nil, "expected first presence done callback")
	done1()
	flush()
	expect(pStale() == nil, "first mount unmounts on its own done()")

	vis:set(true)
	flush()
	expect(pStale() == "mount2", "second mount active")
	vis:set(false)
	flush()
	done1()
	flush()
	expect(pStale() == "mount2", "stale done() from prior mount is ignored while second mount exits")
	assert(done2 ~= nil, "expected second presence done callback")
	done2()
	flush()
	expect(pStale() == nil, "second mount unmounts on its own done()")
	pStale:Destroy()
	vis:Destroy()

	-- 3. Mid-build Destroy cleans exit node & branch on ok, and does not crash on throw
	const visOk = Flux.signal(false)
	local exitCleaned = 0
	local branchCleaned = 0
	local pOk: any = nil
	pOk = Flux.presence(visOk, function(exiting)
		exiting:onDestroy(function()
			exitCleaned += 1
		end)
		Flux.cleanup(function()
			branchCleaned += 1
		end)
		pOk:Destroy()
		return "built"
	end)
	visOk:set(true)
	flush()
	expect(
		exitCleaned == 1 and branchCleaned == 1 and pOk:peek() == nil,
		"presence mid-build Destroy cleans exit and branch"
	)
	visOk:Destroy()

	const visErr = Flux.signal(false)
	local pErr: any = nil
	pErr = Flux.presence(visErr, function()
		pErr:Destroy()
		error("presence mid-destroy boom")
	end)
	visErr:set(true)
	const errWarns = env.warnings(flush)
	expect(#errWarns == 0 and pErr:peek() == nil, "presence mid-build Destroy + throw exits cleanly without warning")
	visErr:Destroy()

	-- 4. Frame-0 mount warns only when initial mount throws
	local pGood: any = nil
	const goodWarns = env.warnings(function()
		pGood = Flux.presence(true, function()
			return "ok"
		end)
	end)
	expect(#goodWarns == 0 and pGood() == "ok", "healthy frame-0 presence mount emits no warning")
	pGood:Destroy()

	local pBad: any = nil
	const badWarns = env.warnings(function()
		pBad = Flux.presence(true, function()
			error("presence frame0 boom")
		end)
	end)
	expect(#badWarns == 1 and pBad() == nil, "throwing frame-0 presence mount warns once and yields nil")
	pBad:Destroy()
end)

test("selector · tracked table keys follow their equality metamethod", function()
	const mt = {
		__metatable = false,
		__eq = function(a, b)
			return a.id == b.id
		end,
	}
	const first = setmetatable({ id = 1 }, mt)
	const equivalent = setmetatable({ id = 1 }, mt)
	const different = setmetatable({ id = 2 }, mt)
	const source = Flux.signal(first)
	const selected = Flux.selector(source)
	const observed = Flux.computed(function()
		return selected(equivalent)
	end)

	flush()
	expect(observed() and selected(equivalent), "both reads select an equivalent table initially")

	source:set(different)
	flush()
	expect(not observed() and not selected(equivalent), "both reads deselect an equivalent table")

	source:set("plain key")
	flush()
	expect(not observed() and not selected(equivalent), "switching to a plain key leaves the table deselected")

	source:set(first)
	flush()
	expect(observed() and selected(equivalent), "both reads select the equivalent table again")

	observed:Destroy()
	selected:Destroy()
end)

test(
	"selector · NaN transitions, force-write short-circuit, destroyed message, and cleanup after the last reader detaches",
	function()
		-- 1. Default selector handles 1 -> NaN -> 1 and ignores equal force-write
		const src = Flux.signal(1 :: number)
		const sel = Flux.selector(src)
		local runs = 0
		local matched = false
		const eff = Flux.effect(function()
			runs += 1
			matched = sel:get(1)
		end)
		flush()
		expect(matched and runs == 1, "initial selector match")

		src:set(1, true)
		flush()
		expect(matched and runs == 1, "force-writing the same selected value does not notify key observers")

		src:set(0 / 0)
		flush()
		expect(not matched, "transitioning from finite key to NaN deselects finite key")

		src:set(1)
		flush()
		expect(matched, "transitioning from NaN to finite key selects finite key")

		eff:Destroy()
		sel:Destroy()
		const okRead, errRead = pcall(function()
			sel:get(1)
		end)
		expect(
			not okRead
				and string.find(tostring(errRead), "Flux.selector: cannot read a destroyed selector", 1, true)
					~= nil,
			"reading a destroyed selector raises the explicit destroyed-selector error"
		)
		src:Destroy()

		-- 2. Only keys with active subscribers should invoke the custom matcher.
		const src2 = Flux.signal(0)
		local eqCalls = 0
		const sel2 = Flux.selector(src2, function(a, b)
			eqCalls += 1
			return a == b
		end)
		const readers = {}
		for i = 1, 1000 do
			readers[i] = Flux.effect(function()
				const _ = sel2:get(i)
			end)
		end
		flush()
		for i = 2, 1000 do
			readers[i]:Destroy()
		end
		eqCalls = 0
		src2:set(1)
		flush()
		expect(eqCalls == 1, `expected one observed key, got {eqCalls} calls`)
		readers[1]:Destroy()
		eqCalls = 0
		src2:set(2)
		flush()
		expect(eqCalls == 0, "no stale keys remain after the last reader detaches")
		sel2:Destroy()
		src2:Destroy()
	end
)

test(
	"conditional & list · branches, rows, fallbacks, and Flux.here inherit creation-site context and isolate root",
	function()
		const Theme = Flux.context("default")
		const cond = Flux.signal(true)
		const keySig = Flux.signal("a")
		const presSig = Flux.signal(true)
		const rowsSig = Flux.signal({ { id = 1 } })

		local showCtx, showHereCtx = "", ""
		local keyedCtx = ""
		local switchCtx = ""
		local presCtx = ""
		local rowCtx, rowHereCtx, fallbackCtx = "", "", ""

		const rootScope = Flux.scope(function()
			Theme:provide("light", function()
				Flux.show(cond, function()
					showCtx = Theme:get()
					const runHere = Flux.here()
					runHere(function()
						showHereCtx = Theme:get()
					end)
					return showCtx
				end, function()
					showCtx = Theme:get() .. ":falsy"
					return showCtx
				end)

				Flux.showKeyed(keySig, function()
					keyedCtx = Theme:get()
					return keyedCtx
				end)

				Flux.switch(keySig)({
					a = function()
						switchCtx = Theme:get()
						return switchCtx
					end,
					[Flux.otherwise] = function()
						switchCtx = Theme:get() .. ":other"
						return switchCtx
					end,
				})

				Flux.presence(presSig, function(_exiting, done)
					presCtx = Theme:get()
					Flux.cleanup(done)
					return presCtx
				end)

				const mapped = Flux.forKey(rowsSig, function(r)
					return r.id
				end, function(_idx, _item)
					rowCtx = Theme:get()
					const runHere = Flux.here()
					runHere(function()
						rowHereCtx = Theme:get()
					end)
					return rowCtx
				end, function()
					fallbackCtx = Theme:get()
					return fallbackCtx
				end)
				mapped:peek()
			end)
		end)

		expect(
			showCtx == "light"
				and showHereCtx == "light"
				and keyedCtx == "light"
				and switchCtx == "light"
				and presCtx == "light",
			"initial branches inherit provided creation-site context"
		)
		expect(
			rowCtx == "light" and rowHereCtx == "light",
			"initial forKey row and Flux.here() inherit creation-site context"
		)

		-- Updates outside provide still restore creation-site context
		cond:set(false)
		keySig:set("b")
		rowsSig:set({})
		flush()
		expect(
			showCtx == "light:falsy" and keyedCtx == "light" and switchCtx == "light:other",
			"re-mounted branches outside provide retain creation-site context"
		)

		-- Re-evaluate mapped for empty fallback and new row outside provide
		const rootForSig = Flux.signal({ { id = 1 } })
		local rootShowCtx, rootRowCtx = "", ""
		const rootShowCond = Flux.signal(true)
		const rootShow = Flux.show(rootShowCond, function()
			rootShowCtx = Theme:get()
			return rootShowCtx
		end)
		const rootRows = Flux.forKey(rootForSig, function(r)
			return r.id
		end, function()
			rootRowCtx = Theme:get()
			return rootRowCtx
		end)
		Theme:provide("leak", function()
			rootShowCond:set(false)
			flush()
			rootShowCond:set(true)
			flush()
			rootForSig:set({ { id = 2 } })
			rootRows:peek()
		end)
		expect(
			rootShowCtx == "default" and rootRowCtx == "default",
			"root-created conditionals and for* stay isolated from unrelated outer provide"
		)

		-- Verify empty fallback of provided forKey inherited "light"
		const provRows = Flux.signal({} :: { { id: number } })
		local provFallbackCtx = ""
		const provList = Theme:provide("solar", function()
			return Flux.forKey(provRows, function(r)
				return r.id
			end, function()
				return "row"
			end, function()
				provFallbackCtx = Theme:get()
				return provFallbackCtx
			end)
		end)
		provList:peek()
		expect(provFallbackCtx == "solar", "forKey empty fallback inherits creation-site context")

		provList:Destroy()
		rootShow:Destroy()
		rootRows:Destroy()
		rootScope:Destroy()
	end
)

test(
	"forKey / forValue / forIndex · react to Store.move, in-place replacement, same-length reconcile, and dict stores",
	function()
		const Store = Flux.Store

		-- 1. forKey on a store array: move, in-place replacement, same-length reconcile, untracked keyOf/mapFn
		const keyStore = Flux.store({
			items = {
				{ id = "a", label = "A" },
				{ id = "b", label = "B" },
				{ id = "c", label = "C" },
			},
		})
		const noise = Flux.signal(0)
		local keyBuilds = 0
		const keyMapped = Flux.forKey(keyStore.items, function(item)
			const _ = noise()
			return item.id
		end, function(idx, item)
			const _ = noise()
			keyBuilds += 1
			return { idx = idx, item = item }
		end)

		const r0 = keyMapped()
		expect(
			#r0 == 3 and r0[1].item().id == "a" and r0[2].item().id == "b" and r0[3].item().id == "c" and keyBuilds == 3,
			"forKey initial seed from store array"
		)

		-- Store.move reorders same-length array without recreating rows
		Store.move(keyStore.items, 1, 3)
		const r1 = keyMapped()
		expect(
			#r1 == 3 and r1[1].item().id == "b" and r1[2].item().id == "c" and r1[3].item().id == "a",
			"forKey reacts to Store.move"
		)
		expect(
			r1[1].idx() == 1 and r1[3].idx() == 3 and keyBuilds == 3,
			"forKey updates indices in place on Store.move"
		)

		-- In-place array index replacement (same length)
		keyStore.items[2] = { id = "d", label = "D" }
		const r2 = keyMapped()
		expect(
			#r2 == 3 and r2[1].item().id == "b" and r2[2].item().id == "d" and r2[3].item().id == "a" and keyBuilds == 4,
			"forKey reacts to in-place s.items[i] = newItem"
		)

		-- Same-length Store.reconcile
		Store.reconcile(keyStore.items, {
			{ id = "a", label = "A2" },
			{ id = "b", label = "B2" },
			{ id = "e", label = "E2" },
		}, "id")
		const r3 = keyMapped()
		expect(
			#r3 == 3 and r3[1].item().id == "a" and r3[2].item().id == "b" and r3[3].item().id == "e" and keyBuilds == 5,
			"forKey reacts to same-length Store.reconcile"
		)

		-- keyOf / mapFn remain untracked
		local outerRuns = 0
		const watchEff = Flux.effect(function()
			keyMapped()
			outerRuns += 1
		end)
		flush()
		noise:set(1)
		flush()
		expect(outerRuns == 1, "keyOf and mapFn remain untracked during store rebuild")
		watchEff:Destroy()
		keyMapped:Destroy()
		noise:Destroy()
		Store.Destroy(keyStore)

		-- 2. forValue on a store array: move, in-place replacement, same-length reconcile
		const valStore = Flux.store({
			items = { "x", "y", "z" },
		})
		local valBuilds = 0
		const valMapped = Flux.forValue(valStore.items, function(idx, val)
			valBuilds += 1
			return { idx = idx, val = val }
		end)
		const v0 = valMapped()
		expect(#v0 == 3 and v0[1].val == "x" and v0[3].val == "z" and valBuilds == 3, "forValue initial seed")

		Store.move(valStore.items, 3, 1)
		const v1 = valMapped()
		expect(
			v1[1].val == "z" and v1[2].val == "x" and v1[3].val == "y" and v1[1].idx() == 1 and valBuilds == 3,
			"forValue reacts to Store.move without rebuilding rows"
		)

		valStore.items[2] = "w"
		const v2 = valMapped()
		expect(
			v2[1].val == "z" and v2[2].val == "w" and v2[3].val == "y" and valBuilds == 4,
			"forValue reacts to in-place replacement"
		)

		Store.reconcile(valStore.items, { "y", "z", "q" })
		const v3 = valMapped()
		expect(
			v3[1].val == "y" and v3[2].val == "z" and v3[3].val == "q" and valBuilds == 5,
			"forValue reacts to same-length Store.reconcile"
		)
		valMapped:Destroy()
		Store.Destroy(valStore)

		-- 3. forIndex on a store array: move, in-place replacement, same-length reconcile
		const idxStore = Flux.store({
			items = { 10, 20, 30 },
		})
		local idxBuilds = 0
		const idxMapped = Flux.forIndex(idxStore.items, function(i, item)
			idxBuilds += 1
			return { index = i, item = item }
		end)
		const i0 = idxMapped()
		expect(
			i0[1].item() == 10 and i0[2].item() == 20 and i0[3].item() == 30 and idxBuilds == 3,
			"forIndex initial seed"
		)

		Store.move(idxStore.items, 1, 3)
		const i1 = idxMapped()
		expect(
			i1[1].item() == 20 and i1[2].item() == 30 and i1[3].item() == 10 and idxBuilds == 3,
			"forIndex reacts to Store.move"
		)

		idxStore.items[2] = 99
		const i2 = idxMapped()
		expect(i2[2].item() == 99 and idxBuilds == 3, "forIndex reacts to in-place replacement")

		Store.reconcile(idxStore.items, { 100, 200, 300 })
		const i3 = idxMapped()
		expect(
			i3[1].item() == 100 and i3[2].item() == 200 and i3[3].item() == 300,
			"forIndex reacts to same-length Store.reconcile"
		)
		idxMapped:Destroy()
		Store.Destroy(idxStore)

		-- 4. Dictionary-store mutations across forKey, forValue, and forIndex
		const dictStore = Flux.store({ a = "alpha", b = "beta" } :: { [string]: string })
		const dictKey = Flux.forKey(dictStore, function(v)
			return v
		end, function(k, v)
			return { k = k, v = v }
		end)
		const dictVal = Flux.forValue(dictStore, function(k, v)
			return { k = k, v = v }
		end)
		const dictIdx = Flux.forIndex(dictStore, function(k, v)
			return { k = k, v = v }
		end)

		expect(
			dictKey().a.v() == "alpha" and dictVal().b.v == "beta" and dictIdx().a.v() == "alpha",
			"dict store initial map"
		)

		dictStore.c = "gamma"
		expect(
			dictKey().c.v() == "gamma" and dictVal().c.v == "gamma" and dictIdx().c.v() == "gamma",
			"dict store addition propagates to forKey, forValue, and forIndex"
		)

		dictStore.a = "ALPHA"
		expect(
			dictKey().a.v() == "ALPHA" and dictVal().a.v == "ALPHA" and dictIdx().a.v() == "ALPHA",
			"dict store update propagates to forKey, forValue, and forIndex"
		)

		dictStore.b = nil :: any
		expect(
			dictKey().b == nil and dictVal().b == nil and dictIdx().b == nil,
			"dict store deletion propagates to forKey, forValue, and forIndex"
		)

		dictKey:Destroy()
		dictVal:Destroy()
		dictIdx:Destroy()
		Store.Destroy(dictStore)

		-- 5. Custom __iter is invoked once per rebuild (not duplicated)
		local iterCalls = 0
		const iterTick = Flux.signal(0)
		const customIter = setmetatable({ "one", "two" }, {
			__iter = function(self)
				iterTick()
				iterCalls += 1
				return next, self, nil
			end,
		})
		const customMapped = Flux.forIndex(customIter, function(_, v)
			return v
		end)
		expect(#customMapped() == 2 and iterCalls == 1, "custom __iter runs exactly once on initial build")
		iterTick:set(1)
		expect(#customMapped() == 2 and iterCalls == 2, "custom __iter runs exactly once on reactive rebuild")
		customMapped:Destroy()
		iterTick:Destroy()
	end
)

test("selector · custom equals never receives internal UNSET sentinel after errored source", function()
	const boom = Flux.signal(true)
	const src = Flux.computed(function(): number
		if boom() then
			error("boom", 0)
		end
		return 42
	end)
	local sawTable = false
	const sel = Flux.selector(src, function(a: number, b: number): boolean
		if type(a) == "table" then
			sawTable = true
		end
		return a == b
	end)
	local res = true
	env.warnings(function()
		Flux.flush()
		res = sel(42)
	end)
	expect(not sawTable and res == false, "custom equals must not receive internal UNSET table")
	sel:Destroy()
	src:Destroy()
	boom:Destroy()
end)

test("selector · default __eq table keys stay consistent between tracked effects and direct reads", function()
	const eqMT = {
		__eq = function(a: any, b: any): boolean
			return a.id == b.id
		end,
	}
	const function makeKey(id: number): any
		return setmetatable({ id = id }, eqMT)
	end
	const a, b, c = makeKey(1), makeKey(1), makeKey(2)
	const source = Flux.signal(a)
	const sel = Flux.selector(source)

	local observed = false
	const eff = Flux.effect(function()
		observed = sel(b)
	end)
	flush()
	expect(observed == true and sel(b) == true, "initial tracked and direct reads both match via __eq")

	source:set(c)
	flush()
	expect(observed == false and sel(b) == false, "changing source deselects __eq-equal key consistently")

	source:set(a)
	flush()
	expect(observed == true and sel(b) == true, "returning to __eq-equal source re-selects key consistently")

	eff:Destroy()
	sel:Destroy()
	source:Destroy()
end)

test("selector · SelectorMT.get untracks custom equals and table __eq and restores tracking on throw", function()
	const probe = Flux.signal(0)
	const source = Flux.signal(1)
	local shouldThrow = false

	-- 1. Custom equals must not subscribe caller to signals read inside comparator
	const customSel = Flux.selector(source, function(a: number, b: number): boolean
		probe()
		if shouldThrow then
			error("custom eq boom", 0)
		end
		return a == b
	end)
	local customRuns = 0
	const customEff = Flux.effect(function()
		customRuns += 1
		customSel(1)
	end)
	flush()
	expect(customRuns == 1, "initial custom selector run")
	probe:set(1)
	flush()
	expect(customRuns == 1, "probe read inside custom equals must not subscribe calling effect")

	-- 2. Table __eq must not subscribe caller to signals read inside __eq
	const keyMT = {
		__eq = function(x: any, y: any): boolean
			probe()
			if shouldThrow then
				error("table eq boom", 0)
			end
			return x.id == y.id
		end,
	}
	const t1 = setmetatable({ id = 1 }, keyMT)
	const t2 = setmetatable({ id = 1 }, keyMT)
	const tSrc = Flux.signal(t1)
	const tSel = Flux.selector(tSrc)
	local tRuns = 0
	const tEff = Flux.effect(function()
		tRuns += 1
		tSel(t2)
	end)
	flush()
	expect(tRuns == 1, "initial __eq selector run")
	probe:set(2)
	flush()
	expect(tRuns == 1, "probe read inside __eq must not subscribe calling effect")

	-- 3. Throwing inside custom equals restores caller tracking cleanly
	shouldThrow = true
	const afterSig = Flux.signal(10)
	local afterVal = 0
	const recoverEff = Flux.effect(function()
		pcall(function()
			customSel(2)
		end)
		afterVal = afterSig()
	end)
	flush()
	expect(afterVal == 10, "effect read afterSig after catching comparator error")
	afterSig:set(20)
	flush()
	expect(afterVal == 20, "caller tracking remains intact after comparator throws")

	recoverEff:Destroy()
	afterSig:Destroy()
	tEff:Destroy()
	tSel:Destroy()
	tSrc:Destroy()
	customEff:Destroy()
	customSel:Destroy()
	source:Destroy()
	probe:Destroy()
end)

test("switch · transitions between distinct __eq-equal table keys matching map identity", function()
	const eqMT = {
		__eq = function(x: any, y: any): boolean
			return x.id == y.id
		end,
	}
	const a: any = setmetatable({ id = 1 }, eqMT)
	const b: any = setmetatable({ id = 1 }, eqMT)
	const src = Flux.signal(a, false)
	const out = Flux.switch(src)({
		[a] = function()
			return "branch-a"
		end,
		[b] = function()
			return "branch-b"
		end,
	})
	flush()
	expect(out() == "branch-a", "initial branch matches key a")

	src:set(b)
	flush()
	expect(out() == "branch-b", "switching to distinct __eq-equal key b mounts branch-b")

	out:Destroy()
	src:Destroy()
end)

test("forKey · validated flatArrays metadata tracks id/prevId/matchedPrefix without retaining prevOut", function()
	const items = Flux.signal({ { id = "a" }, { id = "b" }, { id = "c" } } :: any)
	const rows = Flux.forKey(items, function(r)
		return r.id
	end, function(idx, item)
		return Flux.new("Frame")({
			Name = Flux.raw(item).id,
			LayoutOrder = idx,
		})
	end, function()
		return Flux.new("Frame")({ Name = "empty", LayoutOrder = 1 })
	end)

	const host = Flux.new("Frame")({ rows })
	flush()

	const function sortedNames(parent: Instance): string
		const out = {}
		for _, c in parent:GetChildren() do
			table.insert(out, c.Name)
		end
		table.sort(out)
		return table.concat(out, ",")
	end

	expect.eq(sortedNames(host), "a,b,c", "initial forKey mount")

	if not env.IS_ROBLOX then
		const GraphMod: any = require("../../src/Graph")
		const flatArrays = GraphMod._internal.flatArrays

		const out1 = rows:peek()
		const m1 = flatArrays[out1]
		expect(m1 ~= nil and type(m1.id) == "number" and m1.prevId == nil, "gen 1 has numeric id and nil prevId")
		expect(m1.len == 3 and m1.matchedPrefix == 0 and m1.pureReorder == false, "gen 1 metadata fields")

		const id1 = m1.id

		-- Append: matchedPrefix == 3, prevId == id1
		items:set({ { id = "a" }, { id = "b" }, { id = "c" }, { id = "d" } })
		flush()
		const out2 = rows:peek()
		const m2 = flatArrays[out2]
		expect.eq(sortedNames(host), "a,b,c,d", "append mounted d")
		expect(
			m2 ~= nil and m2.id > id1 and m2.prevId == id1 and m2.matchedPrefix == 3 and m2.pureReorder == false,
			"append publishes prevId and matchedPrefix == 3"
		)

		-- Pure reorder (swap indices 3 and 4): matchedPrefix == 2, pureReorder == true
		const id2 = m2.id
		items:set({ { id = "a" }, { id = "b" }, { id = "d" }, { id = "c" } })
		flush()
		const out3 = rows:peek()
		const m3 = flatArrays[out3]
		expect.eq(sortedNames(host), "a,b,c,d", "pure reorder preserves mounted children")
		expect(
			m3 ~= nil and m3.id > id2 and m3.prevId == id2 and m3.matchedPrefix == 2 and m3.pureReorder == true,
			"swap publishes pureReorder == true, prevId == id2, matchedPrefix == 2"
		)

		-- Shrink (keep prefix [a, b]): matchedPrefix == 2, pureReorder == false
		const id3 = m3.id
		items:set({ { id = "a" }, { id = "b" } })
		flush()
		const out4 = rows:peek()
		const m4 = flatArrays[out4]
		expect.eq(sortedNames(host), "a,b", "shrink unparents d and c")
		expect(
			m4 ~= nil and m4.id > id3 and m4.prevId == id3 and m4.matchedPrefix == 2 and m4.pureReorder == false,
			"shrink publishes matchedPrefix == 2 and prevId == id3"
		)

		-- Empty fallback clears lastFlatId so next non-empty list has prevId == nil
		items:set({})
		flush()
		expect.eq(sortedNames(host), "empty", "empty list renders fallback")

		items:set({ { id = "a" }, { id = "b" } })
		flush()
		const out5 = rows:peek()
		const m5 = flatArrays[out5]
		expect.eq(sortedNames(host), "a,b", "recovery after fallback mounts rows")
		expect(m5 ~= nil and m5.prevId == nil, "prevId resets to nil after fallback transition")
	end

	-- Separate GC check confirming intermediate forKey output tables are collectible
	if not env.IS_ROBLOX and type((_G :: any).collectgarbage) == "function" then
		const collect = (_G :: any).collectgarbage
		const weakMid: { any } = setmetatable({}, { __mode = "v" })
		do
			items:set({ { id = "a" }, { id = "b" }, { id = "c" } })
			flush()
			weakMid[1] = rows:peek()
		end
		items:set({ { id = "c" }, { id = "b" }, { id = "a" } })
		flush()
		collect("collect")
		collect("collect")
		expect(weakMid[1] == nil, "previous forKey output table is GC'd (no prevOut retention chain)")
	end

	host:Destroy()
	rows:Destroy()
	items:Destroy()
end)

test("forValue · dense array fast path handles append, swap, reverse, holes, NaN, and custom __eq", function()
	const eqMT = {
		__eq = function()
			return true
		end,
	}
	const a = setmetatable({ name = "a" }, eqMT)
	const b = setmetatable({ name = "b" }, eqMT)
	const c = setmetatable({ name = "c" }, eqMT)
	const d = setmetatable({ name = "d" }, eqMT)

	const list = new({ a, b, c } :: { any })
	local mounts = 0
	const idxNodes: { [any]: any } = {}
	const mapped = For.value(list, function(indexNode, item: any)
		mounts += 1
		if item == item then
			idxNodes[item] = indexNode
		end
		return { item = item, id = mounts }
	end)

	const r1 = mapped:get()
	expect.eq(#r1, 3, "initial mount builds all 3 distinct __eq tables")
	expect(r1[1].item == a and r1[2].item == b and r1[3].item == c, "distinct __eq tables preserve identity order")
	expect(idxNodes[a]:peek() == 1 and idxNodes[b]:peek() == 2 and idxNodes[c]:peek() == 3, "initial indices")

	-- Append (prefix fast path)
	list:set({ a, b, c, d })
	const r2 = mapped:get()
	expect.eq(mounts, 4, "append mounts only new item")
	expect(r2[1] == r1[1] and r2[2] == r1[2] and r2[3] == r1[3] and r2[4].item == d, "append keeps prefix rows")
	expect(idxNodes[d]:peek() == 4, "appended item gets index 4")

	-- Swap 2 (clonedPrev + tail scan + batched index updates)
	list:set({ a, d, c, b })
	const r3 = mapped:get()
	expect.eq(mounts, 4, "swap mounts nothing")
	expect(r3[2].item == d and r3[4].item == b, "swap moves d and b")
	expect(
		idxNodes[a]:peek() == 1 and idxNodes[d]:peek() == 2 and idxNodes[c]:peek() == 3 and idxNodes[b]:peek() == 4,
		"swap updates moved index signals"
	)

	-- Full reverse (batched setIndexSignals)
	list:set({ b, c, d, a })
	const r4 = mapped:get()
	expect.eq(mounts, 4, "reverse mounts nothing")
	expect(
		rawequal(r4[1].item, b)
			and rawequal(r4[2].item, c)
			and rawequal(r4[3].item, d)
			and rawequal(r4[4].item, a)
			and idxNodes[b]:peek() == 1
			and idxNodes[c]:peek() == 2
			and idxNodes[d]:peek() == 3
			and idxNodes[a]:peek() == 4,
		"reverse updates all index signals via batch"
	)

	-- Swap two distinct __eq-equal tables at the same index (rawequal must NOT treat them as identical)
	const a2 = setmetatable({ name = "a2" }, eqMT)
	list:set({ a2, c, d, a })
	const r5 = mapped:get()
	expect.eq(mounts, 5, "distinct table with __eq=true mounts a new row")
	expect(rawequal(r5[1].item, a2), "slot 1 holds a2 by rawequal identity")

	-- Interior nil hole followed by rebuild must not crash prefix/tail scans
	local r6: any
	const sparse: { any } = { a, b, c }
	sparse[2] = nil
	const holeWarnings = env.warnings(function()
		list:set(sparse)
		r6 = mapped:get()
	end)
	expect(r6[1] == r1[1] and r6[3] == r1[3] and #holeWarnings >= 1, "nil hole warns and maps non-nil entries")
	list:set({ a, b, c })
	const r7 = mapped:get()
	expect(
		rawequal(r7[1].item, a) and rawequal(r7[2].item, b) and rawequal(r7[3].item, c),
		"recovery after nil hole succeeds"
	)

	-- NaN key stability
	const nan = 0 / 0
	list:set({ a, nan })
	const r8 = mapped:get()
	const nanRow = r8[2]
	list:set({ nan, a })
	const r9 = mapped:get()
	expect(r9[1] == nanRow and rawequal(r9[2].item, a), "NaN item reuses its mapped row across reorder")

	mapped:Destroy()
	list:Destroy()
end)

test("forKey / forValue · a large cut or growth keeps the rows that stay", function()
	const function range(n: number): { number }
		const out = table.create(n)
		for i = 1, n do
			out[i] = i
		end
		return out
	end
	for _, mode in { "forKey", "forValue" } do
		const list = Flux.signal(range(100))
		local mounts, gone = 0, 0
		const function row(index: any): any
			mounts += 1
			Flux.cleanup(function()
				gone += 1
			end)
			return { index = index }
		end
		const mapped = if mode == "forKey"
			then Flux.forKey(list, function(v)
				return v
			end, row)
			else Flux.forValue(list, row)
		const full = mapped:get()
		list:set(range(20))
		const cut = mapped:get()
		expect(#cut == 20 and gone == 80 and mounts == 100, `{mode}: cutting 100 rows to 20 destroys only the other 80`)
		list:set(range(100))
		const grown = mapped:get()
		expect(#grown == 100 and gone == 80 and mounts == 180, `{mode}: growing back mounts only the 80 new rows`)
		for i = 1, 20 do
			expect(cut[i] == full[i] and grown[i] == full[i], `{mode}: row {i} survives both changes`)
		end
		expect(grown[100].index:peek() == 100, `{mode}: the last new row has its index`)
		mapped:Destroy()
		list:Destroy()
	end
end)

test(
	"forKey and forValue · interior sparse holes drop destroyed rows without resurrection and duplicate shrinkage trims output",
	function()
		for _, mode in { "forKey", "forValue" } do
			-- 1. Interior nil hole: { "a", "b", "c" } -> t[2] = nil -> repopulate index 2
			const src = Flux.signal({ "a", "b", "c" } :: { any })
			const destroyedRows: { [any]: boolean } = {}
			local mounts = 0
			const mapped = if mode == "forKey"
				then Flux.forKey(src, function(v)
					return v
				end, function(_idx, item)
					mounts += 1
					const inst = Flux.new("TextLabel")({ Name = tostring(item:peek()) })
					inst.Destroying:Connect(function()
						destroyedRows[inst] = true
					end)
					return inst
				end)
				else Flux.forValue(src, function(_idx, v)
					mounts += 1
					const inst = Flux.new("TextLabel")({ Name = tostring(v) })
					inst.Destroying:Connect(function()
						destroyedRows[inst] = true
					end)
					return inst
				end)

			const r1 = mapped:get()
			expect.eq(mounts, 3, `{mode}: initial 3 items mount once each`)
			const instA, instB, instC = r1[1], r1[2], r1[3]

			local r2: any
			const sparse: { any } = { "a", "b", "c" }
			sparse[2] = nil
			const holeWarns = env.warnings(function()
				src:set(sparse)
				r2 = mapped:get()
			end)
			expect(#holeWarns >= 1, `{mode}: interior nil hole emits warning`)
			expect(r2[1] == instA and r2[3] == instC, `{mode}: surviving items keep their instances`)
			expect(r2[2] == nil, `{mode}: interior nil hole does not leak destroyed instance from prev`)
			expect(destroyedRows[instB] == true, `{mode}: skipped row at hole is destroyed`)

			-- Repopulating index 2 must mount a fresh instance, never resurrect destroyed instB
			src:set({ "a", "b", "c" })
			const r3 = mapped:get()
			expect.eq(mounts, 4, `{mode}: repopulating hole mounts a fresh row`)
			expect(r3[1] == instA and r3[3] == instC, `{mode}: outer items stay reused on repopulation`)
			expect(
				r3[2] ~= instB and not destroyedRows[r3[2]],
				`{mode}: repopulated index 2 is fresh and not destroyed`
			)

			-- 2. Interior nil hole AFTER an earlier replacement (clonedPrev path): { "a", "b", "c", "d" } -> { "a", "X", nil, "d" }
			src:set({ "a", "b", "c", "d" })
			const r4 = mapped:get()
			const dInst = r4[4]
			const cInst = r4[3]
			local r5: any
			const sparseAfterEdit: { any } = { "a", "X", "c", "d" }
			sparseAfterEdit[3] = nil
			env.warnings(function()
				src:set(sparseAfterEdit)
				r5 = mapped:get()
			end)
			expect(r5[1] == instA and r5[4] == dInst, `{mode}: clonedPrev hole keeps outer entries`)
			expect(
				r5[2] ~= nil and (r5[2] :: TextLabel).Name == "X",
				`{mode}: clonedPrev hole mounts replacement at index 2`
			)
			expect(r5[3] == nil, `{mode}: clonedPrev hole clears cloned prev[3] instead of leaking destroyed instance`)
			expect(destroyedRows[cInst] == true, `{mode}: hole entry c is destroyed`)

			-- 3. Duplicate shrinkage: { "a", "a" } -> { "a" } must not return oversized stale array
			local rDup: any
			env.warnings(function()
				src:set({ "a", "a" })
				rDup = mapped:get()
			end)
			expect(#rDup == 2 and rDup[1] == instA and rDup[2] == instA, `{mode}: duplicate list has length 2`)

			src:set({ "a" })
			const rShrunk = mapped:get()
			expect(
				#rShrunk == 1 and rShrunk[1] == instA and rShrunk[2] == nil,
				`{mode}: shrinking duplicate list returns length-1 array instead of stale oversized prev`
			)

			mapped:Destroy()
			src:Destroy()
		end
	end
)

test("conditional · mapper mid-rebuild error invalidates dense cache and recovers cleanly", function()
	for _, mode in { "forKey", "forValue" } do
		const src = Flux.signal({ { id = "a" }, { id = "b" }, { id = "c" } })
		local failOn = nil :: string?
		const destroyed: { [any]: boolean } = {}
		const function mapItem(_idx: () -> number, itemOrGetter: any): TextLabel
			const item = if mode == "forKey" then itemOrGetter() else itemOrGetter
			if failOn == item.id then
				error("mid-rebuild boom")
			end
			const lbl = Flux.new("TextLabel")({ Name = item.id })
			Flux.cleanup(function()
				destroyed[lbl] = true
			end)
			return lbl
		end
		const mapped = if mode == "forKey"
			then Flux.forKey(src, function(x)
				return x.id
			end, mapItem)
			else Flux.forValue(src, mapItem)

		const r1 = mapped:get()
		expect.eq(#r1, 3, `{mode}: initial build has 3 instances`)
		const instA, instB, instC = r1[1], r1[2], r1[3]

		-- Trigger an error mid-rebuild while introducing a new item and removing c
		failOn = "bad"
		src:set({ { id = "a" }, { id = "bad" }, { id = "b" } })
		expect.throws(function()
			mapped:get()
		end, "mid%-rebuild boom", `{mode}: mid-rebuild error propagates`)

		-- Recover on next rebuild with a different prefix/order
		failOn = nil
		const newD = { id = "d" }
		src:set({ { id = "b" }, newD })
		const r2 = mapped:get()
		expect.eq(#r2, 2, `{mode}: recovered rebuild has exact length 2`)
		expect(r2[1] == instB or (r2[1] :: TextLabel).Name == "b", `{mode}: recovered slot 1 is b`)
		expect((r2[2] :: TextLabel).Name == "d", `{mode}: recovered slot 2 is d`)
		expect(not destroyed[r2[1]] and not destroyed[r2[2]], `{mode}: recovered outputs are live, not destroyed`)
		expect(destroyed[instA] == true and destroyed[instC] == true, `{mode}: removed items destroyed on recovery`)

		mapped:Destroy()
		src:Destroy()
	end
end)

test("conditional · show/showKeyed/switch/presence return strictly read-only nodes", function()
	const cond = Flux.signal(true)
	const keySig = Flux.signal("a")
	const s = Flux.scope(function()
		const nodes = {
			show = Flux.show(cond, function()
				return "shown"
			end),
			showKeyed = Flux.showKeyed(keySig, function(v)
				return v()
			end),
			switch = Flux.switch(keySig)({
				a = function()
					return "A"
				end,
				[Flux.otherwise] = function()
					return "other"
				end,
			}),
			presence = Flux.presence(cond, function(_exiting, done)
				return done
			end),
		}
		flush()
		for label, node in nodes do
			expect(Flux.isNode(node), `{label} returns a Flux node`)
			expect.throws(function()
				(node :: any):set("hack")
			end, "read%-only", `{label}:set throws read-only`)
			expect.throws(function()
				(node :: any):update(function()
					return "hack"
				end)
			end, "read%-only", `{label}:update throws read-only`)
			expect.throws(function()
				(node :: any)("hack")
			end, "read%-only", `{label}(val) throws read-only`)
		end
		expect.eq(nodes.show(), "shown", "show still reads")
		expect.eq(nodes.showKeyed(), "a", "showKeyed still reads")
		expect.eq(nodes.switch(), "A", "switch still reads")
		expect(type(nodes.presence()) == "function", "presence still reads")
	end)
	s:Destroy()
	cond:Destroy()
	keySig:Destroy()
end)

test("conditional · mapper argument validation names the exact helper", function()
	const src = Flux.signal({ 1, 2 })
	expect.throws(function()
		Flux.forKey(src, function(v)
			return v
		end, "bad" :: any)
	end, "Flux%.forKey: mapFn", "forKey invalid mapFn names Flux.forKey")
	expect.throws(function()
		Flux.forKey(src, function(v)
			return v
		end, function(v)
			return v
		end, "bad" :: any)
	end, "Flux%.forKey: fallback", "forKey invalid fallback names Flux.forKey")
	expect.throws(function()
		Flux.forValue(src, "bad" :: any)
	end, "Flux%.forValue: mapFn", "forValue invalid mapFn names Flux.forValue")
	expect.throws(function()
		Flux.forValue(src, function(v)
			return v
		end, 123 :: any)
	end, "Flux%.forValue: fallback", "forValue invalid fallback names Flux.forValue")
	expect.throws(function()
		Flux.forIndex(src, "bad" :: any)
	end, "Flux%.forIndex: mapFn", "forIndex invalid mapFn names Flux.forIndex")
	expect.throws(function()
		Flux.forIndex(src, function(v)
			return v
		end, true :: any)
	end, "Flux%.forIndex: fallback", "forIndex invalid fallback names Flux.forIndex")
	src:Destroy()
end)

test(
	"conditional · forKey dense reconciliation: same-length clone, shrink, >64 dirty moves, mutated key, nil holes, NaN, destroy mid-build",
	function()
		-- 1. Instance list: prefix match + middle swap (clonedPrev) + shrink + mutated keyFn + non-owned Instance.new
		const a = { id = "a", label = "A1" }
		const b = { id = "b", label = "B1" }
		const c = { id = "c", label = "C1" }
		const d = { id = "d", label = "D1" }
		const src = Flux.signal({ a, b, c, d })
		local mounts = 0
		const mapped = Flux.forKey(src, function(x)
			return x.id
		end, function(idx, item)
			mounts += 1
			return Flux.new("TextLabel")({
				Name = function()
					return item().id
				end,
				Text = function()
					return `{idx()}:{item().label}`
				end,
			})
		end)
		const host = Flux.new("Frame")({ mapped })
		flush()
		expect.eq(mounts, 4, "initial 4 mounts")
		const r1 = mapped()
		expect.eq(#r1, 4, "initial 4 outputs")
		expect.eq((r1[2] :: TextLabel).Text, "2:B1", "initial item 2 text")

		-- Same-length partial update: prefix [a] matches, [b] replaced with [b2] (same key, new value), [c,d] unchanged after clone
		const b2 = { id = "b", label = "B2" }
		const e = { id = "e", label = "E1" }
		src:set({ a, e, c, d })
		flush()
		const r2 = mapped()
		expect.eq(#r2, 4, "same-length replace preserves length")
		expect(r2[1] == r1[1] and r2[3] == r1[3] and r2[4] == r1[4], "unchanged prefix & suffix reused via clonedPrev")
		expect.eq((r2[2] :: TextLabel).Name, "e", "slot 2 replaced")

		-- Same key, updated value table + shrink to 2 items (triggers shrunk + shrunkRows + flatArrays[shrunk])
		src:set({ a, b2 })
		flush()
		const r3 = mapped()
		expect.eq(#r3, 2, "shrunk to 2")
		expect(r3[1] == r1[1], "prefix kept on shrink")
		expect.eq((r3[2] :: TextLabel).Text, "2:B2", "updated value propagated")

		-- Mutate key of same table object in place so prefix loop hits cand[R_KEY] ~= rk
		a.id = "a_mut"
		src:set({ a, b2 })
		flush()
		const r4 = mapped()
		expect.eq((r4[1] :: TextLabel).Name, "a_mut", "mutated key remounted row")

		-- Non-instance outputs with prefix match, same-length middle replace, shrink, and append
		const primSrc = Flux.signal({ { id = 1, v = "x" }, { id = 2, v = "y" }, { id = 3, v = "z" } })
		const primMap = Flux.forKey(primSrc, function(it)
			return it.id
		end, function(idx, it)
			return { id = it:peek().id, idx = idx, it = it }
		end)
		const p1 = primMap()
		expect.eq(#p1, 3, "non-instance initial length")
		primSrc:set({ { id = 1, v = "x" }, { id = 4, v = "w" }, { id = 3, v = "z" } })
		const p2 = primMap()
		expect.eq(#p2, 3, "non-instance same-length replace")
		expect(p2[1] == p1[1] and p2[3] == p1[3], "non-instance prefix and suffix reused")
		primSrc:set({ { id = 1, v = "x" } })
		const p3 = primMap()
		expect.eq(#p3, 1, "non-instance shrink")
		expect(p3[1] == p1[1], "non-instance prefix kept on shrink")

		-- >64 moved items + new item added after moves (exercises dirtyIdxN > 64 table.clear AND flushDirtyIdx before mount)
		const bigItems: { { id: number } } = {}
		for i = 1, 70 do
			bigItems[i] = { id = i }
		end
		const bigSrc = Flux.signal(bigItems)
		const idxTracker: { [number]: number } = {}
		const bigMap = Flux.forKey(bigSrc, function(it)
			return it.id
		end, function(idx, it)
			const id = it:peek().id
			Flux.effect(function()
				idxTracker[id] = idx()
			end)
			return Flux.new("Frame")({ Name = tostring(id) })
		end)
		bigMap()
		flush()
		expect.eq(idxTracker[1], 1, "big item 1 initial idx")
		expect.eq(idxTracker[70], 70, "big item 70 initial idx")
		-- Reverse all 70 items and append item 71 so 70 dirty moves flush before mounting 71 and >64 clear runs
		const revItems: { { id: number } } = {}
		for i = 1, 70 do
			revItems[i] = bigItems[71 - i]
		end
		revItems[71] = { id = 71 }
		bigSrc:set(revItems)
		bigMap()
		flush()
		expect.eq(idxTracker[70], 1, "reversed item 70 moved to index 1")
		expect.eq(idxTracker[1], 70, "reversed item 1 moved to index 70")
		expect.eq(idxTracker[71], 71, "appended item 71 mounted at index 71")

		-- Dense array with nil hole, NaN key, nil key returning NaN item, and duplicate keys
		const nan = 0 / 0
		const edgeSrc = Flux.signal({ { k = "ok" }, nil :: any, { k = nan }, { k = nil } } :: { any })
		const edgeMap = Flux.forKey(edgeSrc, function(it)
			return it.k
		end, function(_idx, it)
			return it:peek()
		end)
		const edgeWarnings = env.warnings(function()
			const out = edgeMap()
			expect(
				out[1] ~= nil and out[2] == nil and out[3] ~= nil and out[4] ~= nil,
				"nil hole skipped, NaN/nil keys mapped"
			)
		end)
		expect(#edgeWarnings >= 2, "warned for nil hole and NaN key")

		-- Destroy mapper inside keyFn AND inside mapFn (must abort cleanly and dispose built instance)
		local abortInst: Frame? = nil
		local selfRef: any = nil
		const abortSrc = Flux.signal({ { id = "stay" }, { id = "kill" } })
		selfRef = Flux.forKey(abortSrc, function(it)
			return it.id
		end, function(_idx, it)
			const f = Flux.new("Frame")({ Name = it:peek().id })
			if it:peek().id == "kill" then
				abortInst = f
				selfRef:Destroy()
			end
			return f
		end)
		const abortedOut = selfRef()
		expect(abortedOut == nil or #abortedOut == 0, "aborted build returns empty or nil")
		expect(
			abortInst ~= nil and (abortInst :: any)._destroyed == true,
			"instance created on aborting build is disposed"
		)

		-- Destroy inside keyFn during prefix scan
		local selfRef2: any = nil
		const abortKeySrc = Flux.signal({ { id = "k1" }, { id = "k2" } })
		local killInKey = false
		selfRef2 = Flux.forKey(abortKeySrc, function(it)
			if killInKey and it.id == "k2" then
				selfRef2:Destroy()
			end
			return it.id
		end, function(_idx, it)
			return Flux.new("Frame")({ Name = it:peek().id })
		end)
		selfRef2()
		killInKey = true
		abortKeySrc:set({ { id = "k1" }, { id = "k2" } })
		const abortedKeyOut = selfRef2()
		expect(abortedKeyOut == nil or #abortedKeyOut == 0, "destroy inside keyFn during prefix scan aborts cleanly")

		-- Raw Instance.new returned from forKey is tracked (flags == 1) and disposed on row removal
		const rawReturned = env.Instance.new("Frame")
		rawReturned.Name = "RawReturned"
		const borrowSrc = Flux.signal({ { id = 1 } })
		const borrowMap = Flux.forKey(borrowSrc, function(it)
			return it.id
		end, function()
			return rawReturned
		end)
		expect(borrowMap()[1] == rawReturned, "raw instance returned")
		borrowSrc:set({})
		expect.eq(#borrowMap(), 0, "raw instance row removed")
		expect((rawReturned :: any)._destroyed == true, "raw returned instance disposed on row removal")

		host:Destroy()
		mapped:Destroy()
		src:Destroy()
		primMap:Destroy()
		primSrc:Destroy()
		bigMap:Destroy()
		bigSrc:Destroy()
		edgeMap:Destroy()
		edgeSrc:Destroy()
		abortSrc:Destroy()
		abortKeySrc:Destroy()
		borrowMap:Destroy()
		borrowSrc:Destroy()
	end
)

test("conditional · forValue dense & dict reconciliation, forKey dict/iter, and forIndex sparse/dict", function()
	-- 1. forValue dense instances: clonedPrev, shrink, >64 dirty moves, nil hole, duplicate, NaN, non-instance, abort
	const vSrc = Flux.signal({ "a", "b", "c", "d" })
	const vMap = Flux.forValue(vSrc, function(idx, val)
		return Flux.new("TextLabel")({
			Name = tostring(val),
			Text = function()
				return `{idx()}:{tostring(val)}`
			end,
		})
	end)
	const vHost = Flux.new("Frame")({ vMap })
	flush()
	const vr1 = vMap()
	expect.eq(#vr1, 4, "forValue initial 4")
	vSrc:set({ "a", "x", "c", "d" })
	flush()
	const vr2 = vMap()
	expect(vr2[1] == vr1[1] and vr2[3] == vr1[3] and vr2[4] == vr1[4], "forValue clonedPrev reuses unchanged slots")
	vSrc:set({ "a", "x" })
	flush()
	const vr3 = vMap()
	expect.eq(#vr3, 2, "forValue shrink to 2")
	expect(vr3[1] == vr1[1] and vr3[2] == vr2[2], "forValue shrink keeps prefix")

	-- forValue >64 moves + new mount
	const bigVals: { number } = {}
	for i = 1, 68 do
		bigVals[i] = i
	end
	const bigVSrc = Flux.signal(bigVals)
	const vIdx: { [number]: number } = {}
	const bigVMap = Flux.forValue(bigVSrc, function(idx, val)
		Flux.effect(function()
			vIdx[val] = idx()
		end)
		return Flux.new("Frame")({ Name = tostring(val) })
	end)
	bigVMap()
	flush()
	const revVals: { number } = {}
	for i = 1, 68 do
		revVals[i] = 69 - i
	end
	revVals[69] = 69
	bigVSrc:set(revVals)
	bigVMap()
	flush()
	expect.eq(vIdx[68], 1, "forValue big reverse moved 68 to 1")
	expect.eq(vIdx[1], 68, "forValue big reverse moved 1 to 68")
	expect.eq(vIdx[69], 69, "forValue big reverse mounted 69")

	-- forValue nil hole + NaN + duplicate in dense array + non-instance outputs
	const nan = 0 / 0
	const vEdgeSrc = Flux.signal({ "p", nil :: any, nan, "p", "q" } :: { any })
	const vEdgeMap = Flux.forValue(vEdgeSrc, function(idx, val)
		return { idx = idx, val = val }
	end)
	const vWarns = env.warnings(function()
		const vo = vEdgeMap()
		expect(
			vo[1] ~= nil and vo[2] == nil and vo[3] ~= nil and vo[4] == vo[1] and vo[5] ~= nil,
			"forValue hole/NaN/dup"
		)
	end)
	expect(#vWarns >= 2, "forValue warned for nil hole and duplicate")

	-- forValue destroy mid-build
	local vAbortSelf: any = nil
	local vAbortFrame: Frame? = nil
	const vAbortSrc = Flux.signal({ "ok", "boom" })
	vAbortSelf = Flux.forValue(vAbortSrc, function(_idx, val)
		const f = Flux.new("Frame")({ Name = val })
		if val == "boom" then
			vAbortFrame = f
			vAbortSelf:Destroy()
		end
		return f
	end)
	const vAborted = vAbortSelf()
	expect(vAborted == nil or #vAborted == 0, "forValue abort returns empty or nil")
	expect(vAbortFrame ~= nil and (vAbortFrame :: any)._destroyed == true, "forValue abort disposes built instance")

	-- 2. forKey on dictionary (non-dense path L1091-1193): string key changes, value updates, duplicate key, custom __iter
	const d1 = { id = "k1", v = 1 }
	const d2 = { id = "k2", v = 2 }
	const dictSrc = Flux.signal({ alpha = d1, beta = d2 } :: { [string]: any })
	const keyTracker: { [string]: any } = {}
	const valTracker: { [string]: any } = {}
	const dictMap = Flux.forKey(dictSrc, function(it)
		return it.id
	end, function(kNode, vNode)
		const id = vNode:peek().id
		Flux.effect(function()
			keyTracker[id] = kNode()
			valTracker[id] = vNode().v
		end)
		return Flux.new("Frame")({ Name = id })
	end)
	dictMap()
	flush()
	expect.eq(keyTracker.k1, "alpha", "forKey dict initial key")
	expect.eq(valTracker.k1, 1, "forKey dict initial val")
	-- Move k1 from alpha -> gamma and update value; also emit duplicate key warning
	dictSrc:set({ gamma = { id = "k1", v = 10 }, beta = d2 })
	dictMap()
	flush()
	expect.eq(keyTracker.k1, "gamma", "forKey dict updated string index signal")
	expect.eq(valTracker.k1, 10, "forKey dict updated item signal")
	const dupDictWarns = env.warnings(function()
		dictSrc:set({ x = { id = "k1", v = 10 }, y = { id = "k1", v = 11 } })
		dictMap()
	end)
	expect(#dupDictWarns >= 1, "forKey dict warns on duplicate keys")

	-- forKey with custom __iter
	const makeIter = function(pairsList: { { any } })
		return setmetatable({}, {
			__iter = function()
				local i = 0
				return function()
					i += 1
					const p = pairsList[i]
					if p then
						return p[1], p[2]
					end
					return nil
				end
			end,
		})
	end
	const iterSrc = Flux.signal(makeIter({ { 1, { id = "i1", v = "a" } }, { 2, { id = "i2", v = "b" } } }))
	const iterIdx: { [string]: number } = {}
	const iterMap = Flux.forKey(iterSrc, function(it)
		return it.id
	end, function(kNode, vNode)
		const id = vNode:peek().id
		Flux.effect(function()
			iterIdx[id] = kNode()
		end)
		return id
	end)
	const ir1 = iterMap()
	flush()
	expect.eq(ir1[1], "i1", "custom __iter slot 1")
	expect.eq(iterIdx.i1, 1, "custom __iter initial numeric index")
	iterSrc:set(makeIter({ { 2, { id = "i1", v = "a" } }, { 1, { id = "i2", v = "b" } } }))
	iterMap()
	flush()
	expect.eq(iterIdx.i1, 2, "custom __iter updated numeric index via signalSet")

	-- 3. forValue on dictionary + forIndex on sparse array & dictionary (L1194-1258)
	const vdSrc = Flux.signal({ left = "L", right = "R" } :: { [string]: string })
	const vdIdx: { [string]: string } = {}
	const vdMap = Flux.forValue(vdSrc, function(kNode, val)
		Flux.effect(function()
			vdIdx[val] = kNode()
		end)
		return val
	end)
	vdMap()
	flush()
	expect.eq(vdIdx.L, "left", "forValue dict initial key")
	vdSrc:set({ top = "L", right = "R" })
	vdMap()
	flush()
	expect.eq(vdIdx.L, "top", "forValue dict moved key updates signal")
	const vdDupWarns = env.warnings(function()
		vdSrc:set({ a = "L", b = "L" })
		vdMap()
	end)
	expect(#vdDupWarns >= 1, "forValue dict duplicate value warns")

	const sparseSrc = Flux.signal({ [1] = "one", [3] = "three" } :: { [number]: string })
	local seenThree = ""
	const sparseMap = Flux.forIndex(sparseSrc, function(idx, valNode)
		if idx == 3 then
			Flux.effect(function()
				seenThree = valNode()
			end)
		end
		return `{idx}`
	end)
	const sr1 = sparseMap()
	flush()
	expect.eq(sr1[1], "1", "forIndex sparse key 1")
	expect.eq(sr1[3], "3", "forIndex sparse key 3")
	expect.eq(seenThree, "three", "forIndex sparse tracked value")
	-- Nothing subscribes to slot 1, and an effect subscribes to slot 3.
	sparseSrc:set({ [1] = "ONE", [3] = "THREE" })
	sparseMap()
	flush()
	expect.eq(seenThree, "THREE", "forIndex sparse updated subscribed slot")

	vHost:Destroy()
	vMap:Destroy()
	vSrc:Destroy()
	bigVMap:Destroy()
	bigVSrc:Destroy()
	vEdgeMap:Destroy()
	vEdgeSrc:Destroy()
	vAbortSrc:Destroy()
	dictMap:Destroy()
	dictSrc:Destroy()
	iterMap:Destroy()
	iterSrc:Destroy()
	vdMap:Destroy()
	vdSrc:Destroy()
	sparseMap:Destroy()
	sparseSrc:Destroy()
end)

test("conditional · selector value-equality keys, cold sweep, NaN/nil keys, and Destroy lifecycle", function()
	-- 1. Value-equality keys (Vector2 / Color3 / custom __eq tables) without custom equals
	const makeEq = function(n: number)
		return setmetatable({ v = n }, {
			__eq = function(a, b)
				return type(b) == "table" and a.v == b.v
			end,
		})
	end
	const k1a, k1b = makeEq(1), makeEq(1)
	const k2a, k2b = makeEq(2), makeEq(2)
	const src = Flux.signal(k1a :: any)
	const sel = Flux.selector(src)

	-- Untracked reads with value-eq, primitive, nil, NaN
	expect.eq(sel(k1b), true, "untracked value-eq match")
	expect.eq(sel(k2b), false, "untracked value-eq mismatch")
	expect.eq(sel(nil), false, "untracked nil mismatch")
	expect.eq(sel(0 / 0), false, "untracked NaN mismatch")

	-- Subscribe two value-eq keys (exercises _eqCount 1 -> 2 and _eqSlots reuse) + primitive + nil + NaN
	local hit1, hit2, hitPrim, hitNil, hitNan = false, false, false, false, false
	const e1 = Flux.effect(function()
		hit1 = sel(k1b)
	end)
	const e2 = Flux.effect(function()
		hit2 = sel(k2b)
	end)
	const ePrim = Flux.effect(function()
		hitPrim = sel("hello")
	end)
	const eNil = Flux.effect(function()
		hitNil = sel(nil)
	end)
	const eNan = Flux.effect(function()
		hitNan = sel(0 / 0)
	end)
	flush()
	expect(hit1 and not hit2 and not hitPrim and not hitNil and not hitNan, "initial value-eq selection")

	src:set(k2a)
	flush()
	expect(not hit1 and hit2, "switched to second value-eq key")

	src:set(nil)
	flush()
	expect(not hit2 and hitNil, "switched to nil key under _eqCount > 0")

	src:set(0 / 0)
	flush()
	expect(not hitNil and not hitNan, "NaN never matches NaN under _eqCount > 0")

	src:set("hello")
	flush()
	expect(not hitNan and hitPrim, "switched to primitive key under _eqCount > 0")

	-- Evict both value-eq subscriptions so _eqCount returns to 0 and fast O(1) path resumes
	e1:Destroy()
	e2:Destroy()
	src:set("other")
	flush()
	expect(not hitPrim, "primitive deselected after value-eq keys evicted")
	src:set("hello")
	flush()
	expect(hitPrim, "primitive re-selected on fast path after _eqCount == 0")

	-- Cold computed read triggers pending sweep via _sweepSignal
	const cold = Flux.computed(function()
		return sel("cold_key")
	end)
	expect.eq(cold(), false, "cold computed reads selector")
	flush()
	src:set("cold_key")
	flush()
	expect.eq(cold(), true, "cold computed recomputes after sweep")
	cold:Destroy()

	-- Destroy selector: subsequent evictions are safe no-ops and updates stop
	sel:Destroy()
	src:set("hello")
	flush()
	expect.eq(hitPrim, false, "destroyed selector stops firing")
	ePrim:Destroy()
	eNil:Destroy()
	eNan:Destroy()
	src:Destroy()
end)

test("conditional · presence error clears output, re-entry cancels exit, and falsy-to-falsy no-ops", function()
	const cond = Flux.signal(false :: any)
	local mounts = 0
	local lastDone: (() -> ())? = nil
	local lastExit: any = nil
	local shouldThrow = false
	const p = Flux.presence(cond, function(exiting, done, val)
		mounts += 1
		if shouldThrow then
			error("presence boom")
		end
		lastExit = exiting
		lastDone = done
		return { v = val, exiting = exiting }
	end)
	flush()
	expect(p() == nil, "initially unmounted")
	expect.eq(mounts, 0, "no mount on initial false")

	-- Falsy -> falsy while unmounted does nothing
	cond:set(nil)
	flush()
	expect.eq(mounts, 0, "falsy to falsy stays unmounted")

	-- Mount with truthy value, then update truthy value without remounting
	cond:set("first")
	flush()
	expect.eq(mounts, 1, "mounted once")
	expect.eq(p().v(), "first", "initial value")
	cond:set("second")
	flush()
	expect.eq(mounts, 1, "truthy update does not remount")
	expect.eq(p().v(), "second", "updated value tracked")

	-- Begin exit, then cancel exit by turning truthy again before done()
	cond:set(false)
	flush()
	expect.eq(lastExit(), true, "entered exiting state")
	cond:set("reentered")
	flush()
	expect.eq(mounts, 1, "re-entry during exit did not remount")
	expect.eq(lastExit(), false, "re-entry flipped exiting back to false")

	-- Stale done() call while not exiting does not unmount; real exit + done() unmounts
	const doneFn = lastDone :: () -> ()
	doneFn()
	flush()
	expect(p() ~= nil, "done() while active does not unmount")
	cond:set(false)
	flush()
	expect.eq(lastExit(), true, "exiting again")
	doneFn()
	flush()
	expect(p() == nil, "done() while exiting unmounts cleanly")

	-- Throwing during presence build sets output to nil
	shouldThrow = true
	cond:set("fail")
	const warns = env.warnings(flush)
	expect(#warns >= 1, "presence build error warned")
	expect(p() == nil, "presence output cleared to nil on build error")

	p:Destroy()
	cond:Destroy()
end)

test("selector & forValue · first-class createSignal fast path", function()
	const selected, setSelected = Flux.createSignal(1)
	const isSelected = Flux.selector(selected)
	local runs1, runs2, runs3 = 0, 0, 0
	local v1, v2, v3 = false, false, false

	const s = Flux.scope(function()
		Flux.createEffect(function()
			runs1 += 1
			v1 = isSelected(1)
		end)
		Flux.createEffect(function()
			runs2 += 1
			v2 = isSelected(2)
		end)
		Flux.createEffect(function()
			runs3 += 1
			v3 = isSelected(3)
		end)
	end)
	flush()
	expect(v1 == true and v2 == false and v3 == false)
	expect(runs1 == 1 and runs2 == 1 and runs3 == 1)

	setSelected(2)
	flush()
	expect(v1 == false and v2 == true and v3 == false)
	expect(
		runs1 == 2 and runs2 == 2 and runs3 == 1,
		"selector(createSignal) updates O(1): untouched key 3 did not rerun"
	)

	-- forValue accepts a createSignal getter directly
	const list, setList = Flux.createSignal({ "a", "b" })
	const mapped = Flux.forValue(list, function(idx, item)
		return `{item}:{idx()}`
	end)
	expect.eq(#mapped(), 2)
	setList({ "b", "a", "c" })
	expect.eq(#mapped(), 3)

	mapped:Destroy()
	isSelected:Destroy()
	s:Destroy()
end)

do
	const function rows(): (any, Instance, any)
		const list = Flux.signal({ "a", "b", "c" })
		const parent = env.Instance.new("Folder")
		const scope = Flux.scope(function()
			Flux.edit(parent) {
				Flux.forKey(list, function(value)
					return value
				end, function(value)
					return Flux.new "TextLabel" { Text = value }
				end),
			}
		end)
		flush()
		return list, parent, scope
	end
	const function expectCleared(list: any, parent: Instance, scope: any)
		expect.eq(#parent:GetChildren(), 0, "every row is gone")
		list:set({ "d" })
		flush()
		expect.eq(#parent:GetChildren(), 1, "the list still updates")
		scope:Destroy()
	end
	test("forKey · a row whose Destroy throws is reported and doesn't stop the others", function()
		const list, parent, scope = rows()
		const row = parent:GetChildren()[2]
		rawset(row :: any, "Destroy", function()
			error("can't destroy")
		end)
		const warnings = env.warnings(function()
			list:set({})
			flush()
		end)
		expect.eq(#warnings, 1, "the failure is reported once")
		expect.contains(warnings[1], "[Flux] cleanup error", "the list's own update isn't aborted")
		rawset(row :: any, "Destroy", nil)
		row:Destroy()
		expectCleared(list, parent, scope)
	end)
	sert.test.roblox("forKey · a list emptied while the engine destroys one of its rows drops them all", function()
		const list, parent, scope = rows()
		const row = parent:GetChildren()[2]
		row.Destroying:Connect(function()
			list:set({})
			flush()
		end)
		const warnings = env.warnings(function()
			row:Destroy()
		end)
		expect.eq(warnings, {}, "destroying the row again is not an error")
		expectCleared(list, parent, scope)
	end)
end

test("for* · a row's cleanup can still read its item and index", function()
	const makers: { [string]: (list: any, map: (any, any) -> any) -> any } = {
		forValue = Flux.forValue,
		forIndex = Flux.forIndex,
		forKey = function(list, map)
			return Flux.forKey(list, function(item)
				return item
			end, map)
		end,
	}
	for name, make in makers do
		const list, seen = Flux.signal({ "a", "b" }), {}
		const rows = make(list, function(first, second)
			Flux.cleanup(function()
				table.insert(seen, `{Flux.read(first)}{Flux.read(second)}`)
			end)
			return true
		end)
		rows:peek()
		list:set({ "a" })
		rows:peek()
		expect.eq(#seen, 1, `{name}: a removed row`)
		expect(string.find(seen[1], "b", 1, true) ~= nil and string.find(seen[1], "2", 1, true) ~= nil, seen[1])
		rows:Destroy()
		expect.eq(#seen, 2, name)
		expect(string.find(seen[2], "a", 1, true) ~= nil and string.find(seen[2], "1", 1, true) ~= nil, seen[2])
	end
end)

test("presence · a branch's cleanup can still read its value and exiting", function()
	for _, how in { "done", "Destroy" } do
		const source, seen = Flux.signal("item" :: string?), {}
		local finish: any
		const node = Flux.presence(source, function(exiting, done, value: any)
			finish = done
			Flux.cleanup(function()
				table.insert(seen, { value(), exiting() })
			end)
			return true
		end)
		node:peek()
		if how == "done" then
			source:set(nil)
			flush()
			finish()
			flush()
		else
			node:Destroy()
		end
		expect.eq(seen, { { "item", how == "done" } }, how)
		node:Destroy()
	end
end)

test("forIndex · a computed nothing observes follows its row's item", function()
	const source = Flux.signal({ 1, 2 })
	const list = Flux.forIndex(source, function(_index, item)
		return Flux.computed(function()
			return item() * 10
		end)
	end)
	const rows: any = list:peek()
	expect.eq({ rows[1]:peek(), rows[2]:peek() }, { 10, 20 })
	source:set({ 3, 2 })
	list:peek()
	expect.eq({ rows[1]:peek(), rows[2]:peek() }, { 30, 20 })
	list:Destroy()
end)

test("forKey / forValue / forIndex · a callback that runs its own list again leaves the newest list shown", function()
	const source: any = Flux.signal({ 7 })
	local list: any, runsAgain, cleansAgain, mounted = nil, false, false, 0
	const function runAgain()
		if runsAgain then
			runsAgain = false
			source:set({ 9, 1, 5, 2 })
			list:peek()
		end
	end
	const function row(_index: any, item: any): any
		mounted += 1
		Flux.cleanup(function()
			mounted -= 1
			if cleansAgain then
				cleansAgain, runsAgain = false, true
				runAgain()
			end
		end)
		runAgain()
		return Flux.computed(function()
			return Flux.read(item)
		end)
	end
	const kinds: { [string]: () -> any } = {
		forKey = function()
			return Flux.forKey(source, function(item: any)
				return item
			end, row)
		end,
		["forKey from keyOf"] = function()
			return Flux.forKey(source, function(item: any)
				runAgain()
				return item
			end, row)
		end,
		forValue = function()
			return Flux.forValue(source, row)
		end,
		forIndex = function()
			return Flux.forIndex(source, row)
		end,
	}
	const function check(name: string, items: { number })
		const shown = {}
		for index, node in list:peek() do
			shown[index] = node:peek()
		end
		expect.eq(shown, items, name)
		expect.eq(mounted, #items, `{name}: every mounted row is shown`)
	end
	for name, make in kinds do
		source:set({ 7 })
		list = make()
		check(name, { 7 })
		runsAgain = true
		source:set({ 6, 4, 3 })
		check(name, { 9, 1, 5, 2 })
		for _, items in { { 6 }, { 9 }, { 9, 8 } } do
			source:set(items)
			check(name, items)
		end
		cleansAgain = true
		source:set({ 9 })
		check(name, { 9, 1, 5, 2 })
		cleansAgain = true
		source:set(nil)
		check(name, { 9, 1, 5, 2 })
		list:Destroy()
		expect.eq(mounted, 0, name)
	end
end)

test("forKey / forValue / forIndex · an overtaken run takes the newest run's list or error", function()
	const makers: { (source: any, row: (item: any) -> any) -> any } = {
		function(source, row)
			return Flux.forKey(source, function(item: any)
				return item
			end, function(_index, item: any)
				return row(item:peek())
			end)
		end,
		function(source, row)
			return Flux.forValue(source, function(_index, value: any)
				return row(value)
			end)
		end,
		function(source, row)
			return Flux.forIndex(source, function(_index, item: any)
				return row(item:peek())
			end)
		end,
	}
	const function shown(make: any, nextItems: any): (boolean, any)
		const source: any = Flux.signal({ 1 })
		local list: any = nil
		list = make(source, function(item: any): any
			if item == 3 then
				source:set(nextItems)
				pcall(list.peek, list)
			elseif item == 6 then
				error("row failed", 0)
			end
			return item
		end)
		list:peek()
		source:set({ 1, 3 })
		const ok, items = pcall(list.peek, list)
		source:set({ 1, 2 })
		expect.eq(#list:peek(), 2, "the next change shows")
		list:Destroy()
		return ok, items
	end
	for _, make in makers do
		const hasGap: any = { 1 }
		hasGap[3] = 5
		for _, items in { { 1, 5, 5 }, hasGap } do
			env.warnings(function()
				const _, got = shown(make, items)
				expect.eq(got, items, "a list with a repeated or missing item shows")
			end)
		end
		const ok, err = shown(make, { 1, 6 })
		expect(not ok and string.find(tostring(err), "row failed", 1, true) ~= nil, "the newest run's error surfaces")
	end
end)

test("selector · watcher keeps table __eq untracked and invokes it once per transition", function()
	const probe = Flux.signal(0)
	local eqCalls = 0
	const mt = {
		__eq = function(x: any, y: any)
			eqCalls += 1
			probe()
			return x.v == y.v
		end,
	}
	const function box(v: number)
		return setmetatable({ v = v }, mt)
	end
	const src = Flux.signal(box(1), false)
	const comp = Flux.computed(function()
		return src()
	end, false)
	const sel = Flux.selector(comp)
	flush()
	eqCalls = 0
	src:set(box(2))
	flush()
	expect.eq(eqCalls, 1, "watcher invokes table __eq once per change")
	expect.eq(rawget(probe :: any, 1)[4], false, "signal read inside __eq does not leak into watcher deps")
	probe:set(1)
	flush()
	expect.eq(eqCalls, 1, "writing probe does not spuriously re-run watcher")
	sel:Destroy()
	comp:Destroy()
	src:Destroy()
	probe:Destroy()
end)

test("pureShrink · allRemovedGone fast path and edge cases (pinned, non-Instance, mixed, empty)", function()
	-- 1. Pinned forKey list under UIListLayout: pure shrink (both small patchRows and large runRebuild) + shrink to empty.
	const items = Flux.signal({
		{ id = 1 },
		{ id = 2 },
		{ id = 3 },
		{ id = 4 },
		{ id = 5 },
		{ id = 6 },
		{ id = 7 },
		{ id = 8 },
		{ id = 9 },
		{ id = 10 },
	})
	const byId: { [number]: any } = {}
	const host = Flux.new("Frame")({
		Flux.list(),
		Flux.forKey(items, function(x)
			return x.id
		end, function(idx, item)
			const f = Flux.new("Frame")({
				Name = tostring(item:peek().id),
				LayoutOrder = idx,
			})
			byId[item:peek().id] = f
			return f
		end),
	})
	flush()
	expect.eq(#host:GetChildren(), 11, "10 pinned rows + UIListLayout mounted")

	-- Small removal (patchRows pureShrink: remove ids 2 and 9)
	items:set({
		{ id = 1 },
		{ id = 3 },
		{ id = 4 },
		{ id = 5 },
		{ id = 6 },
		{ id = 7 },
		{ id = 8 },
		{ id = 10 },
	})
	flush()
	expect(byId[2].Parent == nil and byId[9].Parent == nil, "patchRows pureShrink unparents removed rows")
	expect(byId[1].Parent == host and byId[10].Parent == host, "patchRows pureShrink keeps surviving rows")
	expect.eq({ byId[1].LayoutOrder, byId[3].LayoutOrder, byId[10].LayoutOrder }, { 1, 2, 8 }, "idx signals updated")

	-- Mixed add + remove (noAdded == false): drop 3, add 11
	items:set({
		{ id = 1 },
		{ id = 4 },
		{ id = 5 },
		{ id = 6 },
		{ id = 7 },
		{ id = 8 },
		{ id = 10 },
		{ id = 11 },
	})
	flush()
	expect(byId[3].Parent == nil and byId[11].Parent == host, "mixed add+remove unparents dropped and mounts added")

	-- Large removal exceeding patchRows limit (runRebuild pureShrink): drop 6 of 8 rows
	items:set({ { id = 1 }, { id = 11 } })
	flush()
	expect(
		byId[4].Parent == nil and byId[10].Parent == nil and byId[1].Parent == host and byId[11].Parent == host,
		"runRebuild pureShrink unparents all dropped rows and keeps survivors"
	)

	-- Shrink all the way to empty via patchRows, then re-populate.
	items:set({})
	flush()
	expect(byId[1].Parent == nil and byId[11].Parent == nil, "shrink to empty unparents all remaining rows")
	items:set({ { id = 20 } })
	flush()
	expect(byId[20].Parent == host, "re-populating after shrink to empty mounts new row")
	host:Destroy()
	items:Destroy()

	-- 2. Non-Instance row return (table wrapping an external Instance, row[8] == 0 -> allGone == false) still unparents via dropChild.
	const extA, extB = Flux.new("Frame")({}), Flux.new("Frame")({})
	const wrappedSrc = Flux.signal({ "a", "b" })
	const wrapHost = Flux.new("Frame")({
		Flux.list(),
		Flux.forValue(wrappedSrc, function(_i, k)
			return { if k == "a" then extA else extB }
		end),
	})
	flush()
	expect(extA.Parent == wrapHost and extB.Parent == wrapHost, "wrapped external instances mounted")
	wrappedSrc:set({ "a" })
	flush()
	expect(extA.Parent == wrapHost and extB.Parent == nil, "non-Instance row falls back and unparents extB")
	wrapHost:Destroy()
	wrappedSrc:Destroy()
	extA:Destroy()
	extB:Destroy()
end)

test("forValue · maps NaN numbers and NaN vectors without table-index errors", function()
	const nanNum = 0 / 0
	const nanVec = vector.create(nanNum, 1, 0)
	const src = Flux.signal({ nanVec, "ok" } :: { any })
	local mounts = 0
	const host = Flux.new("Frame")({
		Flux.forValue(src, function(idx, item)
			mounts += 1
			return Flux.new("TextLabel")({
				Name = if type(item) == "string" then item else "nan",
				Text = function()
					return tostring(idx())
				end,
			})
		end),
	})
	flush()
	expect.eq(mounts, 2, "NaN vector and string both mount")
	src:set({ "ok", nanVec } :: { any })
	flush()
	expect.eq(mounts, 2, "reordering NaN vector reuses existing row")
	src:set({ nanNum, "ok" } :: { any })
	flush()
	expect.eq(mounts, 2, "NaN number shares NAN_KEY slot cleanly")
	host:Destroy()
	src:Destroy()
end)
