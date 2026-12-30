--!nonstrict
const env = if game ~= nil
	then require(game:GetService("ReplicatedStorage"):WaitForChild("Flux.lib"):WaitForChild("env")) :: any
	else require("../lib/env") :: any
const Flux, sert, IS_ROBLOX = env.Flux, env.sert, env.IS_ROBLOX

const test = sert.test
const expect = sert
const settle = env.settle
const Instance = env.Instance
const workspace = env.workspace
const Bind = if IS_ROBLOX
	then require((game :: any).ReplicatedStorage.Flux.Bind) :: any
	else require("../../src/Bind") :: any
const expectError = sert.throws
const flush = Flux.flush

test("property, attr, tag · follow a property, attribute, and tag, and stop when destroyed", function()
	const box = Instance.new("TextBox")
	box.Text = "a"
	box:SetAttribute("Health", 10)
	const text = Flux.property(box, "Text")
	const health = Flux.attr(box, "Health")
	const terse = Flux(box, "Text")
	expect(text:get() == "a" and terse:get() == "a" and health:get() == 10, "seeded from the instance")
	box.Text = "b"
	box:SetAttribute("Health", 5)
	settle()
	expect(text:get() == "b" and terse:get() == "b" and health:get() == 5, "follows changes")
	text:Destroy()
	health:Destroy()
	box.Text = "c"
	box:SetAttribute("Health", 1)
	settle()
	expect(text:peek() ~= "c" and health:peek() ~= 1 and terse:get() == "c", "a destroyed node stops following")
	terse:Destroy()
	box:Destroy()
end)

test("bind · reentrant binding during init preserves newer ownership without leaking", function()
	const newer = Flux.signal("new")
	const host: any = {}
	const outer = Flux.computed(function()
		Bind.to(newer, host, "Text")
		return "old"
	end)
	Bind.to(outer, host, "Text")
	flush()
	expect(host.Text == "new", "reentrant inner binding wins over outer init value")
	Bind.release(host, "Text", false, Bind.findBindList(host))
	newer:set("new2")
	flush()
	expect(host.Text == "new", "releasing host disconnects reentrant binding cleanly")
	outer:Destroy()
	newer:Destroy()

	const newerFn = Flux.signal("fnNew")
	const host2: any = {}
	Bind.toFn(function()
		Bind.to(newerFn, host2, "Text")
		return "fnOld"
	end, host2, "Text")
	flush()
	expect(host2.Text == "fnNew", "reentrant Bind.to inside Bind.toFn is not overwritten")
	Bind.release(host2, "Text", false, Bind.findBindList(host2))
	newerFn:set("fnNew2")
	flush()
	expect(host2.Text == "fnNew", "releasing host2 disconnects inner binding cleanly")
	newerFn:Destroy()
end)

test("tag · follows an instance tag reactively via Flux.tag(instance, tag)", function()
	const frame = Instance.new("Frame")
	const other = Instance.new("Frame")
	frame:AddTag("PreExisting")
	frame.Parent = workspace
	other.Parent = workspace

	const hasEnemy = Flux.tag(frame, "Enemy")
	const hasEnemy2 = Flux.tag(frame, "Enemy")
	const hasPre = Flux.tag(frame, "PreExisting")
	expect(hasEnemy:get() == false and hasEnemy2:get() == false, "seeded with false when tag is absent")
	expect(hasPre:get() == true, "seeded with true when tag is already present")

	other:AddTag("Enemy")
	settle()
	expect(hasEnemy:get() == false and hasEnemy2:get() == false, "tag added to another instance is ignored")

	frame:AddTag("Enemy")
	settle()
	expect(hasEnemy:get() == true and hasEnemy2:get() == true, "updates to true when tag is added")

	frame.Parent = nil
	settle()
	expect(hasEnemy:get() == true, "unparenting an instance does not falsely clear its Flux.tag node")
	frame.Parent = workspace

	frame:RemoveTag("Enemy")
	settle()
	expect(hasEnemy:get() == false and hasEnemy2:get() == false, "updates to false when tag is removed")

	hasEnemy:Destroy()
	frame:AddTag("Enemy")
	settle()
	expect(hasEnemy:get() == nil and hasEnemy2:get() == true, "destroyed tag node stops following")

	hasEnemy2:Destroy()
	hasPre:Destroy()
	other:Destroy()
	frame:Destroy()

	const doomed = Instance.new("Frame")
	doomed.Parent = workspace
	const doomedTag = Flux.tag(doomed, "Enemy")
	expect(doomedTag:get() == false, "seeded before instance destroy")
	const cs = env.Compat.services.CollectionService
	const addedBefore = cs:GetInstanceAddedSignal("Enemy"):connections()
	doomed:Destroy()
	expect(
		cs:GetInstanceAddedSignal("Enemy"):connections() < addedBefore,
		"destroying instance disconnects CollectionService tag listeners"
	)
	doomedTag:Destroy()
end)

test("property, attr, tag & call · reject non-Instance, missing property, non-string or empty names", function()
	expectError(function()
		Flux.property({} :: any, "Text")
	end, "expects an Instance")
	expectError(function()
		Flux(123, "Name")
	end, "only an Instance takes a property name")

	const box = Instance.new("TextBox")
	expectError(function()
		Flux(box)
	end, "expects a property")
	expectError(function()
		Flux(box, true)
	end, "expects a property")
	expectError(function()
		Flux.property(box, 5 :: any)
	end, "expects a property")
	expectError(function()
		Flux.attr(box, "")
	end, "attribute name cannot be empty")
	expectError(function()
		Flux.attr(box, 5 :: any)
	end, "expects an attribute name string")
	expectError(function()
		Flux.tag(box, "")
	end, "tag name cannot be empty")
	expectError(function()
		Flux.tag(box, 5 :: any)
	end, "expects a tag name string")
	box:Destroy()
end)

test("bind.to · a failing write is warned and the remaining bindings still apply", function()
	const holder = Instance.new("ObjectValue")
	holder.Name = "Holder"
	const label = Instance.new("TextLabel")
	const v = Flux(nil :: any)
	Bind.to(v, holder, "Value")
	Bind.to(v, label, "Tint", true)

	const red = env.Color3.new(1, 0, 0)
	const warned = env.warnings(function()
		v:set(red)
		flush()
	end)
	expect(#warned >= 1, "the failing write warned")
	expect(
		string.find(warned[1], 'failed to set property "Value" of Holder', 1, true) ~= nil,
		`with the instance and key: {warned[1]}`
	)
	expect(label:GetAttribute("Tint") == red, "the other write applied")

	const target = Instance.new("Folder")
	v:set(target)
	flush()
	expect(holder.Value == target, "binding keeps working after a failed write")

	holder:Destroy()
	label:Destroy()
	target:Destroy()
end)

test("bind.children · a stale disconnect doesn't sever the live binding, to another parent or the same one", function()
	for _, same in { false, true } do
		const screen = Instance.new("ScreenGui")
		const parentA = Instance.new("Frame")
		parentA.Parent = screen
		const parentB = if same then parentA else Instance.new("Frame")
		parentB.Parent = screen

		const c1 = Instance.new("Frame")
		const node = Flux.signal(c1)
		const discA = Bind.children(node, parentA)
		const discB = Bind.children(node, parentB)
		expect(c1.Parent == parentB, "rebound")

		discA()
		const c2 = Instance.new("Frame")
		node:set(c2)
		flush()
		expect(c2.Parent == parentB, `the live binding survives the stale unbind (same parent: {same})`)

		discB()
		const c3 = Instance.new("Frame")
		node:set(c3)
		flush()
		expect(c3.Parent == nil and c2.Parent == nil, `the current unbind still works (same parent: {same})`)
		screen:Destroy()
	end
end)

test("bind.to · a shared node keeps writing after the first binding's scope dies", function()
	const node = Flux.signal("one")
	const first, second = Instance.new("StringValue"), Instance.new("StringValue")
	const scopeA = Flux.scope(function()
		Bind.to(node, first, "Value")
	end)
	Bind.to(node, second, "Value")

	node:set("two")
	flush()
	expect(second.Value == "two", "binding written while scopeA is alive")

	scopeA:Destroy()
	node:set("three")
	flush()
	expect(second.Value == "three", "surviving binding still written after scopeA dies")
	first:Destroy()
	second:Destroy()
end)

test("bind.children · re-parenting before a change flushes doesn't leak old children", function()
	const screen = Instance.new("ScreenGui")
	const A = Instance.new("Frame")
	A.Name = "A"
	A.Parent = screen
	const B = Instance.new("Frame")
	B.Name = "B"
	B.Parent = screen

	const c1 = Instance.new("Frame")
	const c2 = Instance.new("Frame")
	const node = Flux.signal(c1)

	Bind.children(node, A)
	expect(c1.Parent == A, "c1 parented under A")

	node:set(c2)
	Bind.children(node, B)

	expect(c2.Parent == B, "c2 parented under B")
	expect(c1.Parent == nil, "stale c1 is not left behind under A")
	flush()
	screen:Destroy()
end)

test("bind.children · mounting a nested node doesn't subscribe the code that built the parent", function()
	const first, second = Instance.new("Frame"), Instance.new("Frame")
	const inner = Flux.signal(first)
	const children = Flux.signal({ inner })
	local builds, frame = 0, nil
	const s = Flux.scope(function()
		Flux.effect(function()
			builds += 1
			frame = Flux.new("Frame")({ children })
		end)
	end)
	flush()
	expect(builds == 1 and first.Parent == frame, "built once, with the nested node's child mounted")
	inner:set(second)
	flush()
	expect(builds == 1, `the effect that built the frame didn't re-run: {builds} builds`)
	expect(second.Parent == frame and first.Parent == nil, "the binding itself still follows the nested node")
	s:Destroy()
	first:Destroy()
	second:Destroy()
end)

test("bind · a property that fills a cache it read shows what it filled", function()
	const key = Flux.signal("a")
	const function lookup(): () -> string
		const cache = Flux.signal({})
		return function(): string
			const k = key:get()
			const hit = cache:get()[k]
			if hit then
				return hit
			end
			env.task.spawn(function()
				const current = cache:peek()
				const filled = table.clone(current)
				filled[k] = string.upper(k)
				cache:set(filled)
			end)
			return "..."
		end
	end
	local byFunction, byComputed
	const scope = Flux.scope(function()
		byFunction = Flux.new("TextLabel")({ Text = lookup() })
		byComputed = Flux.new("TextLabel")({ Text = Flux.computed(lookup()) })
	end)
	flush()
	expect(byFunction.Text == "A", `a bound function shows the first answer, not {byFunction.Text}`)
	expect(byComputed.Text == "A", `a bound computed shows the first answer, not {byComputed.Text}`)
	key:set("b")
	flush()
	expect(byFunction.Text == "B" and byComputed.Text == "B", `and the next: {byFunction.Text}, {byComputed.Text}`)
	scope:Destroy()
end)

test("model · isModel and modelNode recognise a model; Flux.model rejects a non-node", function()
	const node = Flux("text")
	const model = Flux.model(node)
	expect(Flux.isModel(model) and Flux.modelNode(model) == node, "a model and its node")
	expect(not Flux.isModel(node) and Flux.modelNode(node) == nil, "a node is not a model")
	expect(not Flux.isModel("text") and Flux.modelNode(nil) == nil, "nor is a plain value")
	expectError(function()
		Flux.model("not a node")
	end, "expects a reactive node")
end)

test("bind · destroying a child source only detaches children still under its parent", function()
	const moved, retained = Instance.new("Frame"), Instance.new("Frame")
	const children = Flux.signal({ moved, retained })
	const host, other = Flux.new("Frame")({ children }), Instance.new("Frame")
	expect(moved.Parent == host and retained.Parent == host, "both children mounted")
	moved.Parent = other
	children:Destroy()
	expect(moved.Parent == other and retained.Parent == nil, "the new parent keeps its child")
	host:Destroy()
	other:Destroy()
	retained:Destroy()
end)

test("bind · late Bind.children attachment, model destroy pruning, and untracked initial Bind.to write", function()
	const inner = Flux.signal(Flux.new("Frame")({ Name = "First" }))
	const outer = Flux.signal({ inner })
	const p1 = Flux.new("Folder")({})
	const p2 = Flux.new("Folder")({})

	const scope1 = Flux.scope(function()
		Flux.edit(p1)({ outer })
	end)
	flush()
	expect(p1:FindFirstChild("First") ~= nil, "p1 received initial nested child")

	const scope2 = Flux.scope(function()
		Flux.edit(p2)({ outer })
	end)
	flush()

	const second = Flux.new("Frame")({ Name = "Second" })
	inner:set(second)
	flush()
	expect(p2:FindFirstChild("Second") ~= nil, "p2 tracks inner child node even when attached after outer flushed")
	scope1:Destroy()
	scope2:Destroy()
	p1:Destroy()
	p2:Destroy()

	const shared = Flux.signal("hello")
	const sharedTag = Flux.signal(true)
	const boxA = Flux.new("TextBox")({ Text = Flux.model(shared), Flux.tag("Active", Flux.model(sharedTag)) })
	const boxB = Flux.new("TextBox")({ Text = Flux.model(shared), Flux.tag("Active", Flux.model(sharedTag)) })
	boxA:Destroy()
	boxB:Destroy()
	const afterCount = if (shared :: any)[1].destroys then #(shared :: any)[1].destroys else 0
	const afterTagCount = if (sharedTag :: any)[1].destroys then #(sharedTag :: any)[1].destroys else 0
	expect(
		afterCount == 0 and afterTagCount == 0,
		`destroying model-bound instances prunes node destroys: {afterCount}/{afterTagCount}`
	)
	shared:Destroy()
	sharedTag:Destroy()

	const source = Flux.signal("init")
	const outerTrigger = Flux.signal(0)
	local outerRuns = 0
	const frame = Flux.new("Frame")({})
	const listenerScope = Flux.scope(function()
		const propNode = Flux.property(frame, "Name")
		Flux.effect(function()
			propNode()
		end)
	end)
	flush()
	const ownerScope = Flux.scope(function()
		Flux.effect(function()
			outerRuns += 1
			outerTrigger()
			Flux.edit(frame)({ Name = source })
		end)
	end)
	flush()
	expect(
		outerRuns == 1 and frame.Name == "init",
		"initial synchronous Bind.to write does not re-trigger enclosing effect"
	)
	ownerScope:Destroy()
	listenerScope:Destroy()
	frame:Destroy()
end)

const function syncMountedChildren(sut: any, mountedIds: { number })
	for _, c in sut.pool do
		c.Parent = nil
		c.LayoutOrder = 0
	end
	const list = {}
	for _, id in mountedIds do
		table.insert(list, sut.pool[id])
	end
	sut.childrenSig:set(list)
	flush()
end

local pendingBindState: any = nil
sert.model("bind · dynamic DOM hierarchy and two-way Flux.property/Flux.model binding reconciliation", {
	init = function()
		const state = {
			mounted = {} :: { number },
			text = "t0",
			score = 10,
			active = false,
		}
		pendingBindState = state
		return state
	end,
	setup = function()
		const state = pendingBindState
		pendingBindState = nil
		const textSig = Flux.signal("t0")
		const attrSig = Flux.signal(10)
		const tagSig = Flux.signal(false)
		const childrenSig = Flux.signal({} :: { any })

		const pool = {
			Flux.new("Frame")({ Name = "Child1" }),
			Flux.new("Frame")({ Name = "Child2" }),
			Flux.new("Frame")({ Name = "Child3" }),
			Flux.new("Frame")({ Name = "Child4" }),
		}

		local host, propText, propAttr, propTag
		const scope = Flux.scope(function()
			host = Flux.new("TextBox")({
				Name = "BindHost",
				Parent = workspace,
				Text = Flux.model(textSig),
				Flux.attr("Score", Flux.model(attrSig)),
				Flux.tag("Active", Flux.model(tagSig)),
				Flux.new("UIListLayout")({}),
				childrenSig,
			})
			propText = Flux.property(host, "Text")
			propAttr = Flux.attr(host, "Score")
			propTag = Flux.tag(host, "Active")
		end)
		flush()
		settle()

		return {
			state = state,
			scope = scope,
			host = host,
			pool = pool,
			childrenSig = childrenSig,
			textSig = textSig,
			attrSig = attrSig,
			tagSig = tagSig,
			propText = propText,
			propAttr = propAttr,
			propTag = propTag,
		}
	end,
	teardown = function(sut)
		sut.scope:Destroy()
		for _, c in sut.pool do
			c:Destroy()
		end
		sut.host:Destroy()
		flush()
		sert.eq(env.idle(Flux), nil, "zero-leak reactive state on teardown")
		sert.eq(env.drained(Flux), nil, "zero pending effects on teardown")
	end,
	commands = {
		MountChild = {
			weight = 3,
			gen = function(_state, g)
				return g:int(1, 4)
			end,
			run = function(sut, id)
				const state = sut.state
				if table.find(state.mounted, id) ~= nil then
					return
				end
				const nextIds = table.clone(state.mounted)
				table.insert(nextIds, id)
				syncMountedChildren(sut, nextIds)
			end,
			next = function(state, id)
				if table.find(state.mounted, id) == nil then
					table.insert(state.mounted, id)
				end
			end,
		},
		UnmountChild = {
			weight = 2,
			gen = function(_state, g)
				return g:int(1, 4)
			end,
			run = function(sut, id)
				const state = sut.state
				const idx = table.find(state.mounted, id)
				if idx == nil then
					return
				end
				const nextIds = table.clone(state.mounted)
				table.remove(nextIds, idx)
				syncMountedChildren(sut, nextIds)
			end,
			next = function(state, id)
				const idx = table.find(state.mounted, id)
				if idx ~= nil then
					table.remove(state.mounted, idx)
				end
			end,
		},
		ReorderChildren = {
			weight = 2,
			run = function(sut)
				const state = sut.state
				if #state.mounted < 2 then
					return
				end
				const nextIds = {}
				for i = #state.mounted, 1, -1 do
					table.insert(nextIds, state.mounted[i])
				end
				syncMountedChildren(sut, nextIds)
			end,
			next = function(state)
				if #state.mounted < 2 then
					return
				end
				const rev = {}
				for i = #state.mounted, 1, -1 do
					table.insert(rev, state.mounted[i])
				end
				state.mounted = rev
			end,
		},
		WriteSignalProp = {
			weight = 2,
			gen = function(_state, g)
				return `sig_{g:int(1, 20)}`
			end,
			run = function(sut, val)
				sut.textSig:set(val)
				flush()
			end,
			next = function(state, val)
				state.text = val
			end,
		},
		MutateInstanceProp = {
			weight = 2,
			gen = function(_state, g)
				return `inst_{g:int(1, 20)}`
			end,
			run = function(sut, val)
				sut.host.Text = val
				settle()
				flush()
			end,
			next = function(state, val)
				state.text = val
			end,
		},
		MutateAttribute = {
			weight = 2,
			gen = function(_state, g)
				return { score = g:int(1, 50), viaInstance = g:bool() }
			end,
			run = function(sut, arg)
				if arg.viaInstance then
					sut.host:SetAttribute("Score", arg.score)
					settle()
				else
					sut.attrSig:set(arg.score)
				end
				flush()
			end,
			next = function(state, arg)
				state.score = arg.score
			end,
		},
		ToggleTag = {
			weight = 2,
			gen = function(_state, g)
				return { active = g:bool(), viaInstance = g:bool() }
			end,
			run = function(sut, arg)
				if arg.viaInstance then
					if arg.active then
						sut.host:AddTag("Active")
					else
						sut.host:RemoveTag("Active")
					end
				else
					sut.tagSig:set(arg.active)
					flush()
				end
				settle()
				flush()
			end,
			next = function(state, arg)
				state.active = arg.active
			end,
		},
	},
	invariants = {
		unmountedChildNeverRetainedInHost = function(state, sut)
			for id, inst in sut.pool do
				expect(
					table.find(state.mounted, id) ~= nil or inst.Parent == nil,
					`unmounted child #{id} has nil Parent`
				)
			end
		end,
		childrenOrderMatchesState = function(state, sut)
			const children: { Frame } = {}
			for _, ch in sut.host:GetChildren() do
				if ch:IsA("Frame") then
					table.insert(children, ch :: Frame)
				end
			end
			sert.eq(#children, #state.mounted, "mounted child count")
			for idx, id in state.mounted do
				const expected = sut.pool[id]
				sert.eq(children[idx], expected, `GetChildren()[{idx}] identity`)
				sert.eq(children[idx].LayoutOrder, idx, `GetChildren()[{idx}] LayoutOrder`)
			end
		end,
		twoWayPropertyAndModelParity = function(state, sut)
			sert.eq(sut.host.Text, state.text, "host.Text")
			sert.eq(sut.textSig:peek(), state.text, "textSig")
			sert.eq(sut.propText:peek(), state.text, "Flux.property Text")

			sert.eq(sut.host:GetAttribute("Score"), state.score, "host Score attribute")
			sert.eq(sut.attrSig:peek(), state.score, "attrSig")
			sert.eq(sut.propAttr:peek(), state.score, "Flux.property $Score")

			sert.eq(sut.host:HasTag("Active"), state.active, "host Active tag")
			sert.eq(sut.tagSig:peek(), state.active, "tagSig")
			sert.eq(sut.propTag:peek(), state.active, "Flux.property #Active")
		end,
	},
}, {
	runs = 120,
	length = 16,
	exhaustive = { size = 2 },
})

test("listen · fires only on updates after subscribing and stops when disconnected or destroyed", function()
	const v = Flux(1)
	const received = {}
	const disconnect = Flux.listen(v, function(val)
		table.insert(received, val)
	end)
	expect(type(disconnect) == "function", "listen returns a disconnect function")
	flush()
	expect(#received == 0, "listen does not fire on initial flush when value has not changed")

	v:set(2)
	flush()
	expect(#received == 1 and received[1] == 2, "listener receives first update")

	v:set(3)
	flush()
	expect(#received == 2 and received[2] == 3, "listener receives subsequent updates")

	disconnect()
	disconnect()
	v:set(4)
	flush()
	expect(#received == 2, "listener stops firing after disconnect")

	const received2 = {}
	Flux.listen(v, function(val)
		table.insert(received2, val)
	end)
	v:Destroy()
	v:set(5)
	flush()
	expect(#received2 == 0, "destroyed node clears listeners")
end)

test("listen · hears immediate mutation before first flush and survives scope teardown on shared node", function()
	const v = Flux("a")
	const seen = {}
	Flux.listen(v, function(val)
		table.insert(seen, val)
	end)
	v:set("b")
	flush()
	expect(#seen == 1 and seen[1] == "b", "mutation immediately after listen before first flush is observed")

	const shared = Flux.signal("one")
	const out = {}
	const scopeA = Flux.scope(function()
		Flux.listen(shared, function() end)
	end)
	Flux.listen(shared, function(val)
		table.insert(out, val)
	end)
	shared:set("two")
	flush()
	expect(out[#out] == "two", "listener notified while scopeA is alive")

	scopeA:Destroy()
	shared:set("three")
	flush()
	expect(out[#out] == "three", "surviving listener still notified after first listener's scope dies")
end)

test("bind · a computed shared by several properties keeps every binding when it gains a listener", function()
	const source = Flux.signal(1)
	const shared = Flux.computed(function()
		return source() * 2
	end)
	local first: any, second: any
	const scopeA = Flux.scope(function()
		first = Flux.new "Frame" { LayoutOrder = shared, ZIndex = shared }
	end)
	const scopeB = Flux.scope(function()
		second = Flux.new "Frame" { LayoutOrder = shared, Flux.attr("Order", shared) }
	end)
	source:set(2)
	flush()
	expect(first.LayoutOrder == 4 and first.ZIndex == 4 and second.LayoutOrder == 4, "every property follows")
	expect(second:GetAttribute("Order") == 4, "an attribute follows with the properties")
	-- One write is still waiting for a flush when the listener attaches.
	source:set(3)
	const heard: { number } = {}
	const stop = Flux.listen(shared, function(value)
		table.insert(heard, value)
	end)
	flush()
	expect(first.LayoutOrder == 6 and first.ZIndex == 6 and second.LayoutOrder == 6, "the listener loses no write")
	expect(second:GetAttribute("Order") == 6, "the listener loses no attribute write")
	const kept = first
	scopeA:Destroy()
	source:set(4)
	flush()
	expect(kept.LayoutOrder == 6 and second.LayoutOrder == 8, "destroying one owner stops only its bindings")
	expect(heard[#heard] == 8, "the listener keeps hearing changes")
	stop()
	scopeB:Destroy()
	source:set(5)
	flush()
	expect(second.LayoutOrder == 8, "nothing stays bound after every owner is gone")
	shared:Destroy()
end)

test("listen · callbacks run untracked, ownerless, and safe across mid-flush add/remove and Bind.children", function()
	const src = Flux(10)
	const unrelated = Flux(100)
	local ownerSeen: any = "unset"
	local reactiveSeen: any = "unset"
	local innerDisposed = 0
	local runs = 0

	Flux.listen(src, function(_val)
		runs += 1
		ownerSeen = Flux.getOwner()
		reactiveSeen = Flux.isTracking()
		const _ = unrelated()
		const c = Flux.computed(function()
			return 1
		end)
		c:onDestroy(function()
			innerDisposed += 1
		end)
	end)

	src:set(20)
	flush()
	expect(
		runs == 1 and ownerSeen == nil and reactiveSeen == false,
		"listener ran untracked and ownerless on src update"
	)

	unrelated:set(200)
	flush()
	expect(runs == 1, "reading unrelated signal inside listener does not subscribe src's bind effect")

	src:set(30)
	flush()
	expect(runs == 2 and innerDisposed == 0, "listener runs ownerless without bind effect adopting created nodes")

	-- Multi-listener mid-flush add and disconnect safety
	const multi = Flux(0)
	const log = {}
	local discA: () -> ()
	local discB: () -> ()
	const function addC()
		Flux.listen(multi, function(v2)
			table.insert(log, `C:{v2}`)
		end)
	end
	discA = Flux.listen(multi, function(val)
		table.insert(log, `A:{val}`)
		discB()
		addC()
	end)
	discB = Flux.listen(multi, function(val)
		table.insert(log, `B:{val}`)
		discA()
		addC()
	end)

	multi:set(1)
	flush()
	expect(#log == 1, "disconnecting sibling listener mid-flush prevents it from firing, and newly added C waits")
	multi:set(2)
	flush()
	expect(table.find(log, "C:2") ~= nil, "listener added mid-flush fires on subsequent update")

	-- Re-attaching Bind.children on a listened node does not falsely trigger listeners
	const childA = Instance.new("Frame")
	const childB = Instance.new("Frame")
	const parent1 = Instance.new("Frame")
	const parent2 = Instance.new("Frame")
	const childNode = Flux.signal(childA)
	local childEvents = 0
	Flux.listen(childNode, function()
		childEvents += 1
	end)
	const unbind1 = Bind.children(childNode, parent1)
	flush()
	const unbind2 = Bind.children(childNode, parent2)
	flush()
	expect(
		childEvents == 0,
		"attaching or re-parenting Bind.children does not fire listen when node value is unchanged"
	)
	childNode:set(childB)
	flush()
	expect(childEvents == 1, "listener still fires when childNode updates after Bind.children restart")
	unbind1()
	unbind2()
	childA:Destroy()
	childB:Destroy()
	parent1:Destroy()
	parent2:Destroy()

	expectError(function()
		Flux.listen("not a node" :: any, function() end)
	end, "expects a reactive node")
	expectError(function()
		Flux.listen(src, "not a function" :: any)
	end, "expects a function")
end)

test("property & Bind.from · owning scope teardown disconnects property, attribute, and tag listeners", function()
	const frame = Instance.new("Frame")
	frame.Name = "Initial"
	frame:SetAttribute("Score", 1)
	frame.Parent = workspace

	local propNode: any
	local attrNode: any
	local tagNode: any
	const scope = Flux.scope(function()
		propNode = Flux.property(frame, "Name")
		attrNode = Flux.attr(frame, "Score")
		tagNode = Flux.tag(frame, "Highlighted")
	end)

	frame.Name = "Updated"
	frame:SetAttribute("Score", 2)
	frame:AddTag("Highlighted")
	settle()
	expect(propNode:peek() == "Updated" and attrNode:peek() == 2 and tagNode:peek() == true, "active bindings follow")

	scope:Destroy()
	frame.Name = "AfterDestroy"
	frame:SetAttribute("Score", 3)
	frame:RemoveTag("Highlighted")
	settle()
	expect(
		propNode:peek() == "Updated" and attrNode:peek() == 2 and tagNode:peek() == true,
		"scope teardown disconnects property, attribute, and tag listeners"
	)

	-- Child-scoped Bind.from on an outer signal disconnects without destroying the outer signal
	const outer = Flux.signal("")
	const childScope = Flux.scope(function()
		Bind.from(outer, frame, "Name")
	end)
	expect(outer:peek() == "AfterDestroy", "Bind.from syncs initial value")
	childScope:Destroy()
	frame.Name = "PostChildDestroy"
	settle()
	expect(outer:peek() == "AfterDestroy", "child scope teardown disconnects Bind.from listener")
	outer:set("StillWritable")
	expect(outer:peek() == "StillWritable", "outer signal stays alive after child scope teardown")

	-- Stale release closure on the SAME signal after replacement does not evict newer claim, and dual attr+prop buckets stay independent
	const sig1 = Flux.signal("One")
	const rel1 = Bind.to(sig1, frame, "Name", false)
	Bind.attach(frame, "Name", false, rel1)
	Bind.release(frame, "Name", false, Bind.findBindList(frame))
	sig1:set("Two")
	const rel2 = Bind.to(sig1, frame, "Name", false)
	Bind.attach(frame, "Name", false, rel2)
	rel1() -- stale release from first binding on the SAME signal must not drop second claim
	sig1:set("Three")
	flush()
	expect(frame.Name == "Three", "second claim on same signal survived stale release")
	Bind.release(frame, "Name", false, Bind.findBindList(frame))
	sig1:set("IgnoredAfterRelease")
	flush()
	expect(frame.Name == "Three", "cleanly released by Bind.release")

	const dualSig = Flux.signal("InitDual")
	const relProp = Bind.to(dualSig, frame, "Name", false)
	const relAttr = Bind.to(dualSig, frame, "DualAttr", true)
	relAttr() -- release attr bucket while prop bucket remains active
	dualSig:set("PropOnly")
	flush()
	expect(
		frame.Name == "PropOnly" and frame:GetAttribute("DualAttr") == "InitDual",
		"releasing attr keeps prop bucket live"
	)
	const relAttr2 = Bind.to(dualSig, frame, "DualAttr", true)
	relProp() -- release prop bucket while attr bucket remains active
	dualSig:set("AttrOnly")
	flush()
	expect(
		frame.Name == "PropOnly" and frame:GetAttribute("DualAttr") == "AttrOnly",
		"releasing prop keeps attr bucket live"
	)
	relAttr2()
	dualSig:set("NoneActive")
	flush()
	expect(frame:GetAttribute("DualAttr") == "AttrOnly", "both buckets released")

	-- Flux.on with defer = true preserves initial prevInput and returns initial prevResult
	const onDep = Flux.signal("a")
	const deferredStep = Flux.on(onDep, function(inp, prevInp, prevRes)
		return `{inp}:{tostring(prevInp)}:{tostring(prevRes)}`
	end, true)
	expect(deferredStep("seed") == "seed", "deferred Flux.on returns prevResult on initial call")
	onDep:set("b")
	expect(
		deferredStep("seed2") == "b:a:seed2",
		"second call receives initial input as prevInput and latest prevResult"
	)

	-- Bind.to inside an effect or scope isolatesChanged side-effects from outer tracking and ownership
	const sideSig = Flux.signal(1)
	local innerLeak = 0
	const sideInst = Instance.new("Frame")
	sideInst:GetPropertyChangedSignal("Name"):Connect(function()
		sideSig()
		Flux.effect(function()
			innerLeak += 1
		end)
	end)
	local outerRuns = 0
	const effNode = Flux.effect(function()
		outerRuns += 1
		const r = Bind.to(Flux.signal("InEffect"), sideInst, "Name", false)
		r()
	end)
	flush()
	expect(outerRuns == 1, "outer effect ran once")
	sideSig:set(2)
	flush()
	expect(outerRuns == 1, "Bind.to inside effect did not subscribe outer effect to Changed reads")
	effNode:Destroy()
	const ownerScope = Flux.scope(function()
		const r = Bind.to(Flux.signal("InScope"), sideInst, "Name", false)
		r()
	end)
	ownerScope:Destroy()
	sideInst:Destroy()

	const host = Instance.new("Frame")
	host.Parent = workspace
	const kid1 = Instance.new("Frame")
	const kid2 = Instance.new("Frame")
	const kid3 = Instance.new("Frame")
	const kidsSig = Flux.signal(kid1 :: any)
	local heardKids = 0
	const unlistenKids = Flux.listen(kidsSig, function()
		heardKids += 1
	end)
	const reactiveMountScope = Flux.scope(function()
		return Flux.effect(function()
			Bind.children(kidsSig, host, 5)
		end)
	end)
	flush()
	reactiveMountScope:Destroy()
	Bind.children(kidsSig, host, 5)
	expect(kid1.Parent == host and kid1.LayoutOrder == 5, "single-Instance Bind.children applies layoutOrder offset")
	kidsSig:set({ kid2, kid3 })
	flush()
	expect(
		heardKids >= 1 and kid1.Parent == nil and kid2.LayoutOrder == 5 and kid3.LayoutOrder == 6,
		"Bind.children keeps pre-existing Flux.listen alive and applies sequential layoutOrder"
	)
	unlistenKids()
	host:Destroy()
	kidsSig:set(Instance.new("Frame"))
	flush()

	frame:Destroy()
end)

sert.test("bind.from · cleans up destroys entries on instance destroy and preserves computed onDestroy", function()
	const sharedSig = Flux.signal("")
	for i = 1, 5 do
		const frame = Instance.new("Frame")
		frame.Name = `Item{i}`
		Bind.from(sharedSig, frame, "Name")
		frame:Destroy()
	end
	const destroys = (sharedSig :: any)[1].destroys
	expect(destroys == nil or #destroys == 0, "destroying bound instances removes bindDestroy hooks from shared node")

	const frame = Instance.new("Frame")
	frame.Name = "First"
	const sig = Flux.signal("First")
	local userDestroyed = false
	Bind.from(sig, frame, "Name")
	sig:onDestroy(function()
		userDestroyed = true
	end)
	sig:Destroy()
	expect(userDestroyed, "destroying signal with Bind.from still runs subsequent onDestroy callbacks")
	frame:Destroy()
	sharedSig:Destroy()
end)

test("fromSignal · bridges RBXScriptSignal and custom Connect/connect tables and cleans up", function()
	local disconnected = 0
	const listeners = {}
	const customUpper = {
		Connect = function(_self, fn)
			table.insert(listeners, fn)
			return {
				Disconnect = function()
					disconnected += 1
					const idx = table.find(listeners, fn)
					if idx then
						table.remove(listeners, idx)
					end
				end,
			}
		end,
	}

	const node = Flux.fromSignal(customUpper, "idle")
	expect(node:peek() == "idle", "fromSignal seeds initial value")
	listeners[1]("active")
	expect(node:peek() == "active", "fromSignal updates node when Connect signal fires")
	node:Destroy()
	expect(disconnected == 1, "fromSignal disconnects on node:Destroy()")

	local scopeDisconnected = 0
	const lowerListeners = {}
	const customLower = {
		connect = function(_self, fn)
			table.insert(lowerListeners, fn)
			return function()
				scopeDisconnected += 1
				const idx = table.find(lowerListeners, fn)
				if idx then
					table.remove(lowerListeners, idx)
				end
			end
		end,
	}

	const scope, scopedNode = Flux.scope(function()
		return Flux.fromSignal(customLower)
	end)
	expect(scopedNode:peek() == nil, "fromSignal defaults initial to nil")
	lowerListeners[1](42)
	expect(scopedNode:peek() == 42, "lowercase :connect signal fires node")
	scope:Destroy()
	expect(scopeDisconnected == 1, "enclosing scope teardown disconnects fromSignal listener")

	-- RBXScriptSignal via Instance.Changed
	const box = Instance.new("TextBox")
	box.Text = "one"
	const changedNode = Flux.fromSignal(box.Changed, "Text")
	expect(changedNode:peek() == "Text", "fromSignal supports RBXScriptSignal with initial")
	box.Text = "two"
	settle()
	expect(changedNode:peek() == "Text", "RBXScriptSignal event updates node")
	changedNode:Destroy()
	box:Destroy()

	-- Strict proxy metatable table passed to Flux(proxy) does not fail getSignalConnector
	const strictProxy = setmetatable({}, {
		__index = function(_, key)
			error(`strict miss: {key}`)
		end,
	})
	const proxySig = Flux(strictProxy)
	expect(proxySig:peek() == strictProxy, "Flux(strictProxy) creates a signal rather than crashing")
	proxySig:Destroy()

	expectError(function()
		Flux.fromSignal(123 :: any)
	end, "Flux.fromSignal expects an RBXScriptSignal or signal with :Connect()")
end)

test("bind · idle BindData teardown fires onUnobserved and cleanly rebinds across listen, to, and children", function()
	const s = Flux.signal("A")
	local obs, unobs = 0, 0
	s:onObserved(function()
		obs += 1
	end)
	s:onUnobserved(function()
		unobs += 1
	end)

	const host = Instance.new("Frame")
	host.Parent = workspace
	const lbl = Instance.new("TextLabel")
	lbl.Parent = host
	local heard = 0

	local unlisten = Bind.listen(s, function()
		heard += 1
	end)
	local stopTo = Bind.to(s, lbl, "Text", false)
	expect(obs == 1 and unobs == 0, "listen + to observe shared signal once")

	stopTo()
	expect(obs == 1 and unobs == 0, "stopping to keeps listen active and observed")

	unlisten()
	expect(obs == 1 and unobs == 1, "stopping final binding tears down idle BindData and fires onUnobserved")
	const destroys = (s :: any)[1].destroys
	expect(destroys == nil or #destroys == 0, "idle BindData teardown prunes node destroys")

	stopTo = Bind.to(s, lbl, "Text", false)
	flush()
	expect(obs == 2 and unobs == 1, "rebinding Bind.to re-creates BindData and fires onObserved")
	s:set("B")
	flush()
	expect(lbl.Text == "B", "rebound Bind.to tracks updates")

	unlisten = Bind.listen(s, function()
		heard += 1
	end)
	s:set("C")
	flush()
	expect(lbl.Text == "C" and heard >= 1, "rebound Bind.listen receives subsequent updates")
	stopTo()
	unlisten()
	expect(obs == 2 and unobs == 2, "releasing rebound listen + to tears down BindData again")

	const childA = Instance.new("Frame")
	const childB = Instance.new("Frame")
	const kidsSig = Flux.signal({ childA } :: any)
	local kObs, kUnobs = 0, 0
	kidsSig:onObserved(function()
		kObs += 1
	end)
	kidsSig:onUnobserved(function()
		kUnobs += 1
	end)

	local stopKids = Bind.children(kidsSig, host)
	flush()
	expect(kObs == 1 and kUnobs == 0 and childA.Parent == host, "Bind.children observes and mounts childA")
	stopKids()
	expect(kObs == 1 and kUnobs == 1 and childA.Parent == nil, "stopping Bind.children tears down idle BindData")

	stopKids = Bind.children(kidsSig, host)
	flush()
	expect(kObs == 2 and kUnobs == 1 and childA.Parent == host, "rebinding Bind.children re-observes signal")
	kidsSig:set({ childB })
	flush()
	expect(childA.Parent == nil and childB.Parent == host, "rebound Bind.children updates mounted children")
	stopKids()
	expect(kObs == 2 and kUnobs == 2, "releasing rebound Bind.children fires onUnobserved")

	host:Destroy()
	lbl:Destroy()
	childA:Destroy()
	childB:Destroy()
	s:Destroy()
	kidsSig:Destroy()
end)

test("bind · applyChildren keeps unchanged portals mounted and stops removed portals before replacements", function()
	const overlay = Instance.new("Frame")
	overlay.Parent = workspace
	const host = Instance.new("Frame")
	host.Parent = workspace
	const sharedChild = Instance.new("Frame")
	const extra = Instance.new("Frame")

	const portal1 = Flux.portal(overlay, sharedChild)
	const kids = Flux.signal({ portal1 } :: any)
	const stop = Bind.children(kids, host)
	expect(sharedChild.Parent == overlay, "initial portal mounts child into overlay")

	const ancestryParents: { any } = {}
	const conn = sharedChild.AncestryChanged:Connect(function()
		table.insert(ancestryParents, if sharedChild.Parent == nil then "nil" else sharedChild.Parent)
	end)

	kids:set({ portal1, extra })
	flush()
	expect(
		#ancestryParents == 0 and sharedChild.Parent == overlay and extra.Parent == host,
		`unchanged portal stays mounted without AncestryChanged (got {#ancestryParents})`
	)

	const portal2 = Flux.portal(overlay, sharedChild)
	kids:set({ portal2 })
	flush()
	expect(
		sharedChild.Parent == overlay
			and #ancestryParents == 2
			and ancestryParents[1] == "nil"
			and ancestryParents[2] == overlay,
		`removed portal stops before replacement shares child ({#ancestryParents})`
	)

	conn:Disconnect()
	stop()
	overlay:Destroy()
	host:Destroy()
	sharedChild:Destroy()
	extra:Destroy()
	kids:Destroy()
end)

test("bind · reordering duplicate portals reuses mounts in insertion order", function()
	const host, overlay = Instance.new("Frame"), Instance.new("Frame")
	const created = {}
	const shared = Flux.portal(overlay, function()
		const child = Instance.new("Frame")
		table.insert(created, child)
		return child
	end)
	const other = Flux.portal(overlay, nil)
	const kids = Flux.signal({ shared, other, shared })
	const stop = Bind.children(kids, host)
	flush()
	expect(#created == 2, "each occurrence has its own mount")
	kids:set({ other, shared, shared })
	flush()
	expect(#created == 2 and created[1].Parent == overlay and created[2].Parent == overlay, "no remount")
	kids:set({ shared, other })
	flush()
	expect(created[1].Parent == overlay and created[2].Parent == nil, "the first matching mount survives")
	stop()
	expect(created[1].Parent == nil, "the remaining mount stops with its host")
	for _, child in created do
		child:Destroy()
	end
	kids:Destroy()
	overlay:Destroy()
	host:Destroy()
end)

test("bind · mountPortal cleans up already-mounted children when a nested item errors", function()
	const overlay = Instance.new("Frame")
	overlay.Parent = workspace
	const host = Instance.new("Frame")
	host.Parent = workspace
	const goodChild = Instance.new("Frame")
	const throwing = Flux.computed(function()
		error("nested portal boom", 0)
	end)

	const portal = Flux.portal(overlay, { goodChild, throwing })
	const ok, err = pcall(function()
		Bind.children(Flux.signal(portal :: any), host)
	end)
	expect(
		not ok and string.find(tostring(err), "nested portal boom", 1, true) ~= nil,
		"nested portal error propagates"
	)
	expect(goodChild.Parent == nil, "already-mounted portal child is cleaned up on error")

	throwing:Destroy()
	goodChild:Destroy()
	overlay:Destroy()
	host:Destroy()
end)

test(
	"bind & portal & on · fromSignal isolation, listen NaN/epoch, children portal switching, and Flux.on modes",
	function()
		-- 1. fromSignal owner/untrack isolation, metatable Connect/connect, throwing Connect, and sync destroy inside Connect
		const trackedDep = Flux.signal(1)
		local leakedCleanups = 0
		local badOuter = false
		const mtUpperSig = setmetatable({}, {
			__index = {
				Connect = function(_self, fn)
					if Flux.getOwner() ~= nil then
						badOuter = true
					end
					pcall(Flux.cleanup, function()
						leakedCleanups += 1
					end)
					const _ = trackedDep()
					fn("hello")
					return function() end
				end,
			},
		})
		const mtLowerSig = setmetatable({}, {
			__index = {
				connect = function(_self, fn)
					fn(42)
					return function() end
				end,
			},
		})
		local nUpper: any
		local nLower: any
		local effectRuns = 0
		const sc = Flux.scope(function()
			Flux.effect(function()
				effectRuns += 1
				nUpper = Flux.fromSignal(mtUpperSig)
				nLower = Flux.fromSignal(mtLowerSig)
			end)
		end)
		flush()
		expect(not badOuter and leakedCleanups == 0, "fromSignal Connect runs ownerless")
		expect(nUpper() == "hello" and nLower() == 42, "fromSignal supports metatable Connect and connect")
		trackedDep:set(2)
		flush()
		expect(effectRuns == 1, "tracked reads inside Connect do not subscribe outer effect")
		sc:Destroy()

		-- Throwing Connect / __index error propagates cleanly without leaking node
		const throwingConnectSig = {
			Connect = function()
				error("connect boom")
			end,
		}
		expectError(function()
			Flux.fromSignal(throwingConnectSig)
		end, "connect boom")

		const badIndexSig = setmetatable({}, {
			__index = function()
				error("index boom")
			end,
		})
		expectError(function()
			Flux.fromSignal(badIndexSig)
		end, "RBXScriptSignal")

		expectError(function()
			Flux.fromSignal(123 :: any)
		end)

		local syncConnDisconnected = 0
		const raceSig = {
			Connect = function(_self, fn)
				env.task.defer(function()
					fn(1)
				end)
				return function()
					syncConnDisconnected += 1
				end
			end,
		}
		const killerNode = Flux.fromSignal(raceSig)
		killerNode:Destroy()
		settle()
		expect(syncConnDisconnected == 1, "destroying fromSignal node disconnects listener")

		local directDisconn = 0
		const bombSig = {
			Connect = function(_self, _fn)
				return {
					Disconnect = function()
						directDisconn += 1
					end,
				}
			end,
		}
		const bomb = Flux.fromSignal(bombSig)
		bomb:Destroy()
		expect(directDisconn == 1, "Disconnect method on connection is called on Destroy")

		-- 2. Bind.listen with NaN initial / updates and rapid round-trip writes across flush
		const lSig = Flux.signal(0 / 0 :: any)
		const seenListen = {}
		const unlisten = Flux.listen(lSig, function(v)
			table.insert(seenListen, v)
		end)
		flush()
		expect(#seenListen == 0, "listen does not fire on initial flush when initial value is NaN")
		lSig:set(1)
		lSig:set(2)
		lSig:set(1)
		flush()
		expect(#seenListen == 1 and seenListen[1] == 1, "listen detects rapid round-trip version change after NaN")
		lSig:set(0 / 0)
		flush()
		expect(#seenListen == 2 and seenListen[2] ~= seenListen[2], "listen delivers NaN update")
		unlisten()
		lSig:Destroy()

		-- 3. Bind.children switching between direct Portal, Portal array, Child table, and Instance, plus autoOrder & dead prefix pruning
		const portalTarget = Instance.new("Folder")
		const childA = Instance.new("Frame")
		childA.Name = "ChildA"
		const childB = Instance.new("Frame")
		childB.Name = "ChildB"
		const pChild1 = Instance.new("Frame")
		pChild1.Name = "PortalChild1"
		const pChild2 = Instance.new("Frame")
		pChild2.Name = "PortalChild2"
		const pSpec1 = Flux.portal(portalTarget, pChild1)
		const pSpec2 = Flux.portal(portalTarget, pChild2)

		const kidsNode = Flux.signal(pSpec1 :: any)
		const parent = Flux.new("Frame")({
			Flux.new("Frame")({ Name = "ManualOrder", LayoutOrder = 5 }),
			kidsNode,
			Flux.new("Frame")({ Name = "TailSibling" }),
		})
		flush()
		expect(pChild1.Parent == portalTarget, "direct portal in reactive children mounts")

		kidsNode:set({ pSpec1, pSpec2, childA })
		flush()
		expect(
			pChild1.Parent == portalTarget and pChild2.Parent == portalTarget and childA.Parent == parent,
			"table of portals + child mounts"
		)

		kidsNode:set(childB)
		flush()
		expect(
			childB.Parent == parent and childA.Parent == nil and pChild1.Parent == nil and pChild2.Parent == nil,
			"switching to single Instance unmounts portals and prior table children"
		)

		kidsNode:set({ childA, childB })
		flush()
		expect(
			childA.Parent == parent and childB.Parent == parent,
			"single child survives transition to multi-child array"
		)

		parent:Destroy()
		portalTarget:Destroy()
		childA:Destroy()
		childB:Destroy()
		pChild1:Destroy()
		pChild2:Destroy()
		kidsNode:Destroy()

		-- 4. Flux.on with single node, empty array, and record / store non-array dep
		const recDep = Flux.store({ count = 3 })
		const onStore = Flux.computed(Flux.on(recDep, function(s)
			return s.count * 10
		end))
		expect(onStore() == 30, "Flux.on reads store directly rather than treating non-array table as array")
		const onEmpty = Flux.computed(Flux.on({}, function(inp)
			return #inp
		end))
		expect(onEmpty() == 0, "Flux.on handles empty array deps")
		onEmpty:Destroy()
		onStore:Destroy()
		Flux.dispose(recDep)

		-- 5. Dynamic Flux.portal evaluates targetSpec once on initial mount
		local targetEvalCount = 0
		const dest = Instance.new("Folder")
		const payload = Instance.new("Frame")
		const portalHost = Flux.new("Frame")({
			Flux.portal(function()
				targetEvalCount += 1
				return dest
			end, payload),
		})
		flush()
		expect(
			targetEvalCount == 1 and payload.Parent == dest,
			"dynamic portal evaluates target getter once on initial mount"
		)
		portalHost:Destroy()
		dest:Destroy()
		payload:Destroy()
		trackedDep:Destroy()
	end
)

test(
	"bind · mixed static + multiple dynamic child slots, slot compaction, portal cleanup, and Bind.on edges",
	function()
		-- 1. Frame with staticA, kids1, staticB, kids2 shifts LayoutOrder and compacts removed slots
		const staticA = Flux.new("Frame")({ Name = "StaticA" })
		const staticB = Flux.new("Frame")({ Name = "StaticB" })
		const k1a, k1b, k1c = Instance.new("Frame"), Instance.new("Frame"), Instance.new("Frame")
		const k2a = Instance.new("Frame")
		const kids1 = Flux.signal({ k1a } :: any)
		const kids2 = Flux.signal({ k2a } :: any)

		const listHost = Flux.new("Frame")({
			Flux.new("UIListLayout")({}),
			staticA,
			kids1,
			staticB,
			kids2,
		})
		flush()
		expect(
			(staticA :: any).LayoutOrder == 1
				and k1a.LayoutOrder == 2
				and (staticB :: any).LayoutOrder == 3
				and k2a.LayoutOrder == 4,
			"mixed static and dynamic child slots receive contiguous LayoutOrder"
		)

		-- Expanding kids1 pushes staticB and kids2 forward
		kids1:set({ k1a, k1b, k1c })
		flush()
		expect(
			k1b.LayoutOrder == 3 and k1c.LayoutOrder == 4 and (staticB :: any).LayoutOrder == 5 and k2a.LayoutOrder == 6,
			"expanding middle children slot shifts following static sibling and second children slot"
		)

		-- Reparenting staticB marks its slot stale and shrinks k2a to 3 immediately; emptying kids1 shifts k2a to 2
		staticB.Parent = nil
		kids1:set({ k1a })
		flush()
		expect(k1a.LayoutOrder == 2 and k2a.LayoutOrder == 3, "shrinking kids1 compacts stale staticB and shifts kids2")

		const extraPortalPayload = Instance.new("Frame")
		const extraScope = Flux.scope(function()
			Flux.new("Frame")({ Flux.portal(listHost, extraPortalPayload) })
		end)
		kids1:set({})
		flush()
		expect(k2a.LayoutOrder == 2, "emptying kids1 shifts k2a down to 2")
		extraScope:Destroy()
		expect(k2a.LayoutOrder == 2, "portal teardown runs refreshParentSlots cleanly")
		extraPortalPayload:Destroy()

		-- 2. Portal into target containing static + dynamic slot shifts target orders and cleans on target Destroy
		const portalTarget = Instance.new("Frame")
		const portalTargetLayout = Instance.new("UIListLayout")
		portalTargetLayout.Parent = portalTarget
		const targetStatic = Flux.new("Frame")({ Name = "TargetStatic" })
		const pItem1, pItem2 = Instance.new("Frame"), Instance.new("Frame")
		const dynTarget = Flux.signal(portalTarget :: any)
		const hostScope = Flux.scope(function()
			Flux.edit(portalTarget)({ targetStatic })
			const pHost = Flux.new("Frame")({
				Flux.portal(dynTarget, { pItem1, pItem2 }),
			})
			expect(pHost ~= nil)
		end)
		flush()
		expect(
			pItem1.Parent == portalTarget
				and pItem2.Parent == portalTarget
				and pItem1.LayoutOrder == 2
				and pItem2.LayoutOrder == 3,
			"portal mounts after existing static slot child on target"
		)

		-- Stopping scope unmounts portal children cleanly
		hostScope:Destroy()
		expect(pItem1.Parent == nil and pItem2.Parent == nil, "scope destroy unmounts multi-instance portal cleanly")
		dynTarget:set(Instance.new("Folder"))
		flush()
		expect(pItem1.Parent == nil, "stopped dynamic portal ignores subsequent target changes")

		-- Separate portal attached to target that gets destroyed cleans up cleanly
		const fragileTarget = Instance.new("Frame")
		const payload = Instance.new("Frame")
		const fragileScope = Flux.scope(function()
			Flux.new("Frame")({ Flux.portal(fragileTarget, payload) })
		end)
		expect(payload.Parent == fragileTarget)
		fragileTarget:Destroy()
		expect(payload.Parent == nil, "destroying portal target clears mounted payload Parent")
		fragileScope:Destroy()

		-- 3. Bind.on / fromSignal error validation, pre-flush/post-flush listen, self-write, and sibling disconnect
		expectError(function()
			Flux.fromSignal(123 :: any)
		end, "Signal")
		expectError(function()
			Flux.fromSignal({} :: any)
		end, "Signal")

		const src = Flux.signal(1)
		local preSeen = 0
		const d1 = Flux.listen(src, function(v)
			preSeen += v
		end)
		src:set(2)
		flush()
		expect(preSeen == 2, "pre-flush Bind.on listener receives flushed value once")

		const postSeen = {}
		local d2: any, d3: any
		d2 = Flux.listen(src, function(v)
			table.insert(postSeen, `d2:{v}`)
			if v == 5 then
				src:set(6) -- mid-dispatch write updates ver without skipping d3 on next flush
				d3() -- disconnect sibling mid-dispatch
			end
		end)
		d3 = Flux.listen(src, function(v)
			table.insert(postSeen, `d3:{v}`)
		end)
		src:set(5)
		flush()
		flush()
		expect(
			postSeen[1] == "d2:5" and src:peek() == 6,
			"listener mid-dispatch mutation and sibling disconnect stay safe"
		)
		d1()
		d2()

		const deadSigTable = {
			Connect = function()
				return { Disconnect = function() end }
			end,
		}
		const bridged = Flux.fromSignal(deadSigTable :: any, "start")
		bridged:Destroy()
		expect(bridged:peek() == nil, "destroyed fromSignal node reads nil cleanly")

		listHost:Destroy()
		portalTarget:Destroy()
		k1a:Destroy()
		k1b:Destroy()
		k1c:Destroy()
		k2a:Destroy()
		pItem1:Destroy()
		pItem2:Destroy()
		payload:Destroy()
		kids1:Destroy()
		kids2:Destroy()
		dynTarget:Destroy()
		src:Destroy()

		-- 4. Non-instance children fallback and preserving parentSlots when 1 slot remains
		const slotHost = Instance.new("Frame")
		const slotHostLayout = Instance.new("UIListLayout")
		slotHostLayout.Parent = slotHost
		const slotA = Flux.signal({ Instance.new("Frame") } :: any)
		const sHost = Flux.edit(slotHost)({ slotA })
		expect(sHost == slotHost)
		slotA:set("non-instance-string" :: any)
		flush()
		const f1 = Instance.new("Frame")
		slotA:set({ f1 })
		flush()
		const extraP = Instance.new("Frame")
		const sc = Flux.scope(function()
			Flux.new("Frame")({ Flux.portal(slotHost, extraP) })
		end)
		sc:Destroy() -- unmounts portal while slotA remains (#slots == 1; kills #slots - 1 == 0 off-by-one)
		const fNew = Instance.new("Frame")
		slotA:set({ f1, fNew })
		flush()
		expect(fNew.LayoutOrder == 2, "parentSlots retains single remaining slot after portal teardown")
		extraP:Destroy()
		slotHost:Destroy()
		slotA:Destroy()
	end
)

test("bind.to · skips redundant initial flush write and prunes destroyed parent slots", function()
	local writes = 0
	local lastWritten: any = nil
	const proxyTarget = setmetatable({}, {
		__newindex = function(_, key, value)
			if key == "Value" then
				writes += 1
				lastWritten = value
			end
		end,
	})
	const src = Flux.signal("alpha")
	const off = Bind.to(src, proxyTarget, "Value")
	expect(writes == 1 and lastWritten == "alpha", "Bind.to performs initial write synchronously once")
	flush()
	expect(writes == 1, "first flush skips redundant identical initial write")
	src:set("beta")
	flush()
	expect(writes == 2 and lastWritten == "beta", "subsequent signal change writes once")
	off()
	src:Destroy()

	const host = Instance.new("Frame")
	const kids = Flux.signal({ Instance.new("Frame") } :: { any })
	const sc = Flux.scope(function()
		Flux.edit(host)({ kids })
	end)
	expect(#host:GetChildren() == 1, "child slot mounted initially")
	host:Destroy()
	settle()
	kids:set({ Instance.new("Frame") })
	flush()
	expect(#host:GetChildren() == 0, "destroying host cleans slot listeners safely")
	sc:Destroy()
	kids:Destroy()
end)

test("property · AbsoluteSize catches off-tree sizing on mount and stays quiet on Destroy", function()
	const screenParent = if IS_ROBLOX
		then (if game:GetService("Players").LocalPlayer
			then game:GetService("Players").LocalPlayer:WaitForChild("PlayerGui")
			else workspace)
		else env.engine.LocalPlayer.PlayerGui

	local frame: Frame
	local sizeNode: any
	local updates = 0
	local destroyed = false
	local destroyUpdates = 0

	const sc = Flux.scope(function()
		frame = Flux.new("Frame")({})
		sizeNode = Flux.property(frame, "AbsoluteSize")
		frame.Size = env.UDim2.fromOffset(220, 44)
		Flux.effect(function()
			const _ = sizeNode:get()
			if destroyed then
				destroyUpdates += 1
			else
				updates += 1
			end
		end)
	end)
	flush()

	const screen = Instance.new("ScreenGui")
	screen.IgnoreGuiInset = true
	frame.Parent = screen
	screen.Parent = screenParent
	if IS_ROBLOX then
		const runService = game:GetService("RunService")
		for _ = 1, 3 do
			runService.PreRender:Wait()
		end
	end
	flush()

	const measured = sizeNode:peek()
	expect(
		measured.X == 220 and measured.Y == 44,
		`AbsoluteSize reflects mounted offset size (got {measured.X}x{measured.Y})`
	)

	destroyed = true
	screen:Destroy()
	flush()
	expect(destroyUpdates == 0, "destroying ancestor does not fire teardown AbsoluteSize updates")
	sc:Destroy()
end)

test("property · AbsolutePosition matches settled layout inside ScreenGui with IgnoreGuiInset = false", function()
	const screenParent = if IS_ROBLOX
		then (if game:GetService("Players").LocalPlayer
			then game:GetService("Players").LocalPlayer:WaitForChild("PlayerGui")
			else workspace)
		else env.engine.LocalPlayer.PlayerGui

	local frame: Frame
	local posNode: any
	const sc = Flux.scope(function()
		frame = Flux.new("Frame")({ Size = env.UDim2.fromOffset(120, 48) })
		posNode = Flux.property(frame, "AbsolutePosition")
	end)
	flush()

	const screen = Instance.new("ScreenGui")
	screen.IgnoreGuiInset = false
	screen.Parent = screenParent
	frame.Parent = screen
	if IS_ROBLOX then
		const runService = game:GetService("RunService")
		for _ = 1, 3 do
			runService.Heartbeat:Wait()
		end
	end
	flush()

	expect(
		posNode:peek() == frame.AbsolutePosition,
		`AbsolutePosition node matches live layout ({posNode:peek()} vs {frame.AbsolutePosition})`
	)

	-- Rapid reparenting across ScreenGuis with different IgnoreGuiInset values stays accurate without leaks.
	const screenIgnore = Instance.new("ScreenGui")
	screenIgnore.IgnoreGuiInset = true
	screenIgnore.Parent = screenParent
	frame.Parent = screenIgnore
	frame.Parent = screen
	frame.Parent = screenIgnore
	if IS_ROBLOX then
		const runService = game:GetService("RunService")
		for _ = 1, 3 do
			runService.Heartbeat:Wait()
		end
	end
	flush()
	expect(
		posNode:peek() == frame.AbsolutePosition,
		`AbsolutePosition matches after rapid ScreenGui reparenting ({posNode:peek()} vs {frame.AbsolutePosition})`
	)

	screen:Destroy()
	screenIgnore:Destroy()
	sc:Destroy()
end)

test("bind · destroying target parent or child mid-flush stays silent for portals and children", function()
	const host = Instance.new("Frame")
	host.Parent = workspace
	const target = Instance.new("Frame")
	target.Parent = workspace
	const targetSig = Flux.signal(target :: Instance?)
	const child = Instance.new("Frame")
	const listChild = Instance.new("Frame")
	const kidsSig = Flux.signal({ listChild } :: any)

	const sc = Flux.scope(function()
		Flux.edit(host)({
			kidsSig,
			Flux.portal(targetSig, child),
		})
	end)
	flush()
	expect(child.Parent == target and listChild.Parent == host, "initial portal and child mount cleanly")

	-- Destroy target and child before flushing a target switch and list update.
	child:Destroy()
	target:Destroy()
	const nextTarget = Instance.new("Frame")
	nextTarget.Parent = workspace
	targetSig:set(nextTarget)
	listChild:Destroy()
	kidsSig:set(listChild)
	flush()

	sc:Destroy()
	nextTarget:Destroy()
	host:Destroy()
	targetSig:Destroy()
	kidsSig:Destroy()
end)

test(
	"bind.to · sibling write error warns without double-writing earlier instances or dropping initial skip",
	function()
		const holder = Instance.new("ObjectValue")
		holder.Name = "FailHolder"
		const labels: { TextLabel } = {}
		const attrWrites: { number } = {}
		const conns: { RBXScriptConnection } = {}

		const sig = Flux.signal(nil :: any)
		Bind.to(sig, holder, "Value")

		for i = 1, 4 do
			const lbl = Instance.new("TextLabel")
			attrWrites[i] = 0
			conns[i] = lbl:GetAttributeChangedSignal("Tint"):Connect(function()
				attrWrites[i] += 1
			end)
			labels[i] = lbl
			if i <= 2 then
				Bind.to(sig, lbl, "Tint", true)
			end
		end

		-- Update signal before flush, then bind labels 3 and 4 at the new value so their skipBucket matches ver.
		attrWrites[1], attrWrites[2], attrWrites[3], attrWrites[4] = 0, 0, 0, 0
		sig:set("not-an-instance")
		Bind.to(sig, labels[3], "Tint", true)
		Bind.to(sig, labels[4], "Tint", true)
		attrWrites[3], attrWrites[4] = 0, 0

		const warned = env.warnings(flush)
		expect(
			#warned == 1 and string.find(warned[1], 'failed to set property "Value" of FailHolder', 1, true) ~= nil,
			`expected single warning for FailHolder (got {#warned})`
		)
		expect(
			attrWrites[1] == 1 and attrWrites[2] == 1,
			`sibling labels written exactly once without double-write ({attrWrites[1]}, {attrWrites[2]})`
		)
		expect(
			attrWrites[3] == 0 and attrWrites[4] == 0,
			`initial Bind.to skip preserved when sibling fails ({attrWrites[3]}, {attrWrites[4]})`
		)
		for i = 1, 4 do
			expect(labels[i]:GetAttribute("Tint") == "not-an-instance", `label {i} holds final value`)
			conns[i]:Disconnect()
			labels[i]:Destroy()
		end
		holder:Destroy()
		sig:Destroy()
	end
)

test("Flux.collection validates args and wraps CollectionService:CreateCollection or falls back safely", function()
	expect.throws(function()
		(Flux.collection :: any)(123)
	end, "Flux.collection expects a query string")
	expect.throws(function()
		(Flux.collection :: any)("Frame", "not-an-instance")
	end, "Flux.collection expects an Instance root or nil")

	-- Headless or unsupported root without QueryDescendants yields empty node cleanly
	const emptyNode = Flux.collection("Part", nil)
	if not env.IS_ROBLOX then
		expect(#emptyNode() == 0, "Flux.collection with nil root returns empty list headless")
	end
	emptyNode:Destroy()

	-- Mock CollectionService:CreateCollection path (both headless and testable deterministically)
	const cs = env.Compat.getService("CollectionService")
	if not env.IS_ROBLOX then
		const fakeInstA = Instance.new("Frame")
		const fakeInstB = Instance.new("Frame")
		local destroyedCount = 0
		local createdHandle: any = nil
		const services = (env.Compat :: any).services
		const prevCS = services.CollectionService
		services.CollectionService = {
			CreateCollection = function(_self: any, query: string, root: Instance?)
				expect.eq(query, "Frame.Item", "CreateCollection receives query")
				expect.eq(root, fakeInstA, "CreateCollection receives root")
				const handle: any = {
					ForEach = function(_col: any, cb: (Instance) -> ())
						cb(fakeInstA)
					end,
					Destroy = function(_col: any)
						destroyedCount += 1
					end,
				}
				createdHandle = handle
				return handle
			end,
		}
		const scope, colNode = Flux.scope(function()
			return Flux.collection("Frame.Item", fakeInstA)
		end)
		expect(#colNode() == 1 and colNode()[1] == fakeInstA, "ForEach seeds initial item")
		-- Dedupe OnAdded for same item, add new item, then remove
		createdHandle.OnAdded(fakeInstA)
		expect(#colNode() == 1, "OnAdded deduplicates item already seeded by ForEach")
		createdHandle.OnAdded(fakeInstB)
		expect(#colNode() == 2 and colNode()[2] == fakeInstB, "OnAdded appends newly matched item")
		createdHandle.OnRemoved(fakeInstA)
		expect(#colNode() == 1 and colNode()[1] == fakeInstB, "OnRemoved removes item and shifts indices")
		createdHandle.OnRemoved(fakeInstA)
		expect(#colNode() == 1, "OnRemoved ignores absent item")
		scope:Destroy()
		expect.eq(destroyedCount, 1, "scope destruction destroys underlying Collection")
		-- Post-destroy callbacks are ignored cleanly
		createdHandle.OnAdded(fakeInstA)
		createdHandle.OnRemoved(fakeInstB)
		services.CollectionService = prevCS
		fakeInstA:Destroy()
		fakeInstB:Destroy()

		-- Fallback path via QueryDescendants + DescendantAdded / DescendantRemoving when CreateCollection errors
		const realRoot = Instance.new("Folder")
		const btn1 = Instance.new("TextButton")
		btn1.Parent = realRoot
		services.CollectionService = {
			CreateCollection = function()
				error("CreateCollection unsupported", 0)
			end,
		}
		const fbNode = Flux.collection("TextButton", realRoot)
		local updates = 0
		const stopListen = Flux.listen(fbNode, function()
			updates += 1
		end)
		expect(#fbNode() == 1 and fbNode()[1] == btn1, "fallback seeds initial QueryDescendants match")
		const btn2 = Instance.new("TextButton")
		btn2.Parent = realRoot
		expect(#fbNode() == 2, "fallback updates on DescendantAdded")
		btn1:Destroy()
		expect(#fbNode() == 1 and fbNode()[1] == btn2, "fallback updates on DescendantRemoving")
		flush()
		const beforeDestroyUpdates = updates
		fbNode:Destroy()
		stopListen()
		const btn3 = Instance.new("TextButton")
		btn3.Parent = realRoot
		flush()
		expect(fbNode:peek() == nil and updates == beforeDestroyUpdates, "destroyed fallback collection stops reacting")
		services.CollectionService = prevCS
		btn2:Destroy()
		btn3:Destroy()
		realRoot:Destroy()
	end

	-- Studio live CollectionService:CreateCollection check (updates asynchronously after parenting)
	if env.IS_ROBLOX and cs ~= nil then
		const container = Instance.new("Folder")
		container.Name = "FluxCollectionProbe"
		container.Parent = workspace
		const scope, liveNode = Flux.scope(function()
			return Flux.collection("Frame.FluxLiveTag", container)
		end)
		const box = Instance.new("Frame")
		box:AddTag("FluxLiveTag")
		box.Parent = container
		local deadline = os.clock() + 3
		while #liveNode:peek() == 0 and os.clock() < deadline do
			task.wait(0.05)
		end
		expect(
			#liveNode:peek() == 1 and liveNode:peek()[1] == box,
			"live Studio CollectionService updates Flux.collection"
		)
		box:Destroy()
		deadline = os.clock() + 3
		while #liveNode:peek() > 0 and os.clock() < deadline do
			task.wait(0.05)
		end
		expect(#liveNode:peek() == 0, "live Studio CollectionService removes destroyed item")
		scope:Destroy()
		container:Destroy()
	end
end)

test("model · same-frame clamp back to prior value and forced single-instance writes resync instance", function()
	const text = Flux.signal("abc")
	const box = Flux.new("TextBox")({ Text = Flux.model(text) })
	flush()
	expect(box.Text == "abc", "initial flush sets model Text")

	box.Text = "abcd"
	expect(text:peek() == "abcd", "TextBox change writes back to signal")
	text:set("abc")
	flush()
	expect(box.Text == "abc", "same-frame clamp back to previous value resyncs TextBox.Text")

	const label = Flux.new("TextLabel")({ Text = text })
	flush()
	expect(label.Text == "abc", "single-instance binding seeded")
	label.Text = "external"
	text:set("abc", true)
	flush()
	expect(label.Text == "abc", "forced :set(val, true) overwrites external drift on single-instance binding")

	label.Text = "external2"
	text:update()
	flush()
	expect(label.Text == "abc", "forced :update() overwrites external drift on single-instance binding")

	box:Destroy()
	label:Destroy()
	text:Destroy()
end)

test(
	"bind · Bind.to error/re-entrancy, listen auto-clean & dirty computed, sparse on, sync portal, rootless collection",
	function()
		-- 1. Bind.to error restores caller owner
		const badSig = Flux.signal("not-a-color" :: any)
		local ownerAfterError: any = nil
		const errHost = Instance.new("TextLabel")
		const errScope = Flux.scope(function()
			const before = Flux.getOwner()
			pcall(function()
				Bind.to(badSig, errHost, "NonExistentReadOnlyProp")
			end)
			ownerAfterError = Flux.getOwner()
			expect(ownerAfterError == before and before ~= nil, "Bind.to error preserves caller reactive owner")
		end)
		errScope:Destroy()
		errHost:Destroy()
		badSig:Destroy()

		-- 2. Re-entrant Changed handler binding a newer signal is not clobbered by outer Bind.to
		const sig1 = Flux.signal("v1")
		const sig2 = Flux.signal("v2")
		const reHost = Instance.new("TextLabel")
		local reentered = false
		const reConn = reHost:GetPropertyChangedSignal("Text"):Connect(function()
			if not reentered then
				reentered = true
				Bind.to(sig2, reHost, "Text")
			end
		end)
		Bind.to(sig1, reHost, "Text")
		flush()
		expect(reHost.Text == "v2", "re-entrant newer binding wins initial write")
		sig1:set("stale-v1")
		flush()
		expect(reHost.Text == "v2", "outer Bind.to did not overwrite re-entrant claim or leak binding")
		sig2:set("fresh-v2")
		flush()
		expect(reHost.Text == "fresh-v2", "re-entrant newer binding remains active")
		reConn:Disconnect()
		reHost:Destroy()
		sig1:Destroy()
		sig2:Destroy()

		-- 3. Bind.listen auto-cleans in Flux.scope, handles dirty computed skipVer, and avoids sync DOM flush
		const src = Flux.signal(1)
		const doubled = Flux.computed(function()
			return src() * 2
		end)
		local scopeHits = 0
		const ls = Flux.scope(function()
			Flux.listen(src, function()
				scopeHits += 1
			end)
		end)
		src:set(2)
		flush()
		settle()
		expect(scopeHits == 1, "scoped Flux.listen fires while scope is live")
		ls:Destroy()
		src:set(3)
		flush()
		settle()
		expect(scopeHits == 1, "scoped Flux.listen auto-disconnects when scope destroys")

		-- Dirty computed skipVer
		local c1Hits, c2Hits = 0, 0
		const u1 = Flux.listen(doubled, function()
			c1Hits += 1
		end)
		src:set(4) -- doubled is now dirty, not flushed yet
		const u2 = Flux.listen(doubled, function()
			c2Hits += 1
		end)
		flush()
		settle()
		expect(c1Hits == 1 and c2Hits == 0, "listen on dirty computed skips pre-subscription write consistently")
		src:set(5)
		flush()
		settle()
		expect(c1Hits == 2 and c2Hits == 1, "both listeners receive subsequent computed updates")
		u1()
		u2()

		-- Listen on Bind.to-bound signal does not synchronously flush DOM
		const domSig = Flux.signal("A")
		const domLbl = Instance.new("TextLabel")
		const unbindDom = Bind.to(domSig, domLbl, "Text")
		expect(domLbl.Text == "A", "initial Bind.to applied")
		domSig:set("B")
		local domHeard = 0
		const unlistenDom = Flux.listen(domSig, function()
			domHeard += 1
		end)
		expect(domLbl.Text == "A", "Flux.listen does not synchronously flush pending DOM write")
		flush()
		settle()
		expect(domLbl.Text == "B" and domHeard == 0, "flush updates DOM without firing post-write listener")
		domSig:set("C")
		flush()
		settle()
		expect(domLbl.Text == "C" and domHeard == 1, "subsequent write updates DOM and fires listener")
		unlistenDom()
		unbindDom()
		domLbl:Destroy()
		domSig:Destroy()
		doubled:Destroy()
		src:Destroy()

		-- 4. Flux.on with nil at index 1 still tracks index 2
		const optB = Flux.signal(10)
		local onSum = 0
		const onEff = Flux.effect(Flux.on({ nil :: any, optB }, function(vals)
			onSum = vals[2]
		end))
		flush()
		expect(onSum == 10, "sparse Flux.on array with nil at [1] reads [2]")
		optB:set(25)
		flush()
		expect(onSum == 25, "sparse Flux.on array tracks signal at [2]")
		onEff:Destroy()
		optB:Destroy()

		-- 5. Dynamic Flux.portal mounts synchronously on frame 0 and supports function children
		const pTarget = Flux.signal(Instance.new("Folder"))
		const fnText = Flux.signal("hello")
		const pScope = Flux.scope(function()
			Flux.new("Frame")({
				Flux.portal(pTarget, function()
					return Flux.new("TextLabel")({ Name = "FnPortalKid", Text = fnText })
				end),
			})
		end)
		expect(
			pTarget:peek():FindFirstChild("FnPortalKid") ~= nil,
			"dynamic portal with function child mounts synchronously"
		)
		pScope:Destroy()
		expect(pTarget:peek():FindFirstChild("FnPortalKid") == nil, "portal function child unmounts on scope destroy")
		pTarget:peek():Destroy()
		pTarget:Destroy()
		fnText:Destroy()

		-- 6. Bind.collection handles container DescendantRemoving by excluding removed subtree descendants
		if not env.IS_ROBLOX then
			const root = Instance.new("Folder")
			const container = Instance.new("Folder")
			const nested = Instance.new("Frame")
			nested.Parent = container
			container.Parent = root
			local liveFound = { nested }
			rawset(root :: any, "QueryDescendants", function(_self: any, _q: string)
				return liveFound
			end)
			const col = Flux.collection("Frame", root)
			expect(#col:peek() == 1 and col:peek()[1] == nested, "collection seeds from root:QueryDescendants")
			liveFound = { nested } -- still returned during DescendantRemoving
			(root :: any).DescendantRemoving:Fire(container)
			expect(#col:peek() == 0, "container DescendantRemoving excludes removed subtree descendants")
			col:Destroy()
			root:Destroy()
		end
	end
)

test("bind · pre-flush listeners straddling a write fire only the earlier listener", function()
	const sig = Flux.signal("A")
	const lbl = Instance.new("TextLabel")
	const unbind = Bind.to(sig, lbl, "Text")
	const seen1: { string } = {}
	const seen2: { string } = {}
	const un1 = Flux.listen(sig, function(v)
		table.insert(seen1, v)
	end)
	sig:set("B")
	const un2 = Flux.listen(sig, function(v)
		table.insert(seen2, v)
	end)
	flush()
	settle()
	expect.eq(#seen1, 1, "pre-write listener fires once on first flush")
	expect.eq(seen1[1], "B", "pre-write listener receives written value")
	expect.eq(#seen2, 0, "post-write listener skips pre-subscription write on shared first flush")
	expect.eq(lbl.Text, "B", "bound property updates on flush")

	sig:set("C")
	flush()
	settle()
	expect.eq(#seen1, 2, "first listener continues receiving updates")
	expect.eq(#seen2, 1, "second listener receives subsequent updates")
	expect.eq(seen2[1], "C", "second listener receives subsequent value")

	un1()
	un2()
	unbind()
	lbl:Destroy()
	sig:Destroy()
end)

test("bind · Flux.collection single-tag CollectionService and DescendantRemoving prune fast paths", function()
	if env.IS_ROBLOX then
		return
	end

	-- 1. Rootless single-tag selector uses CollectionService:GetTagged + tag signals when CreateCollection is unavailable
	const services = (env.Compat :: any).services
	const prevCS = services.CollectionService
	const itemA = Instance.new("Frame")
	const itemB = Instance.new("Frame")
	local addedCb: ((Instance) -> ())? = nil
	local removedCb: ((Instance) -> ())? = nil
	local disconnected = 0
	local queriedTag: string? = nil
	services.CollectionService = {
		GetTagged = function(_self: any, tag: string)
			queriedTag = tag
			return { itemA }
		end,
		GetInstanceAddedSignal = function(_self: any, tag: string)
			expect.eq(tag, "Enemy_1-a", "GetInstanceAddedSignal receives tag without leading dot")
			return {
				Connect = function(_sig: any, cb: (Instance) -> ())
					addedCb = cb
					return {
						Disconnect = function()
							disconnected += 1
						end,
					}
				end,
			}
		end,
		GetInstanceRemovedSignal = function(_self: any, tag: string)
			expect.eq(tag, "Enemy_1-a", "GetInstanceRemovedSignal receives tag without leading dot")
			return {
				Connect = function(_sig: any, cb: (Instance) -> ())
					removedCb = cb
					return {
						Disconnect = function()
							disconnected += 1
						end,
					}
				end,
			}
		end,
	}

	const tagCol = Flux.collection(".Enemy_1-a")
	expect.eq(queriedTag, "Enemy_1-a", "single-tag rootless query uses CollectionService:GetTagged")
	expect(#tagCol:peek() == 1 and tagCol:peek()[1] == itemA, "single-tag fast path seeds tagged items")
	assert(addedCb ~= nil and removedCb ~= nil, "tag add/remove signals connected")
	addedCb(itemA)
	expect.eq(#tagCol:peek(), 1, "duplicate tag add is ignored")
	addedCb(itemB)
	expect(#tagCol:peek() == 2 and tagCol:peek()[2] == itemB, "tag added signal appends item")
	removedCb(itemA)
	expect(#tagCol:peek() == 1 and tagCol:peek()[1] == itemB, "tag removed signal removes item")
	tagCol:Destroy()
	expect.eq(disconnected, 2, "destroying single-tag collection disconnects both tag signals")
	addedCb(itemA)
	removedCb(itemB)
	expect.eq(tagCol:peek(), nil, "post-destroy tag callbacks are ignored cleanly")
	queriedTag = nil
	const compoundCol = Flux.collection(".A.B")
	expect.eq(queriedTag, nil, "compound selector does not use single-tag GetTagged fast path")
	compoundCol:Destroy()
	services.CollectionService = prevCS
	itemA:Destroy()
	itemB:Destroy()

	-- 2. QueryDescendants fallback prunes DescendantRemoving in O(|items|) without re-querying
	const root = Instance.new("Folder")
	const container = Instance.new("Folder")
	const nestedA = Instance.new("Frame")
	const keepB = Instance.new("Frame")
	const unrelated = Instance.new("TextLabel")
	nestedA.Parent = container
	container.Parent = root
	keepB.Parent = root
	unrelated.Parent = root

	const rootAny: any = root
	local queryCalls = 0
	rawset(rootAny, "QueryDescendants", function(_self: any, _q: string)
		queryCalls += 1
		return { nestedA, keepB }
	end)
	services.CollectionService = {
		CreateCollection = function()
			error("CreateCollection unsupported", 0)
		end,
	}

	const pruneCol = Flux.collection("Frame", root)
	local publishCount = 0
	const unlistenPrune = Flux.listen(pruneCol, function()
		publishCount += 1
	end)
	expect.eq(queryCalls, 1, "initial seed runs QueryDescendants once")
	expect.eq(#pruneCol:peek(), 2, "seeded both matching Frames")

	rootAny.DescendantRemoving:Fire(unrelated)
	flush()
	settle()
	expect.eq(queryCalls, 1, "removing unrelated descendant does not call QueryDescendants")
	expect.eq(publishCount, 0, "removing unrelated descendant does not publish")
	expect.eq(#pruneCol:peek(), 2, "tracked items remain unchanged")

	rootAny.DescendantRemoving:Fire(container)
	flush()
	settle()
	expect.eq(queryCalls, 1, "removing container prunes subtree without calling QueryDescendants")
	expect.eq(publishCount, 1, "pruning matched subtree publishes once")
	expect(#pruneCol:peek() == 1 and pruneCol:peek()[1] == keepB, "remaining item stays tracked after prune")

	rootAny.DescendantRemoving:Fire(keepB)
	flush()
	settle()
	expect.eq(queryCalls, 1, "removing final matched item prunes without calling QueryDescendants")
	expect.eq(#pruneCol:peek(), 0, "final item pruned cleanly")
	unlistenPrune()
	pruneCol:Destroy()

	-- 3. Structural / negation pseudo-selectors (:not, :has, :empty) still refresh on DescendantRemoving
	for _, selector in { "Frame:not(.Hidden)", "Frame:has(UICorner)", "Frame:empty" } do
		local pseudoCalls = 0
		local currentResult: { Instance } = {}
		rawset(rootAny, "QueryDescendants", function(_self: any, _q: string)
			pseudoCalls += 1
			return currentResult
		end)
		const pseudoCol = Flux.collection(selector, root)
		expect.eq(pseudoCalls, 1, `{selector} seeds via QueryDescendants`)
		currentResult = { keepB }
		rootAny.DescendantRemoving:Fire(unrelated)
		expect.eq(pseudoCalls, 2, `{selector} re-runs QueryDescendants on DescendantRemoving`)
		expect(
			#pseudoCol:peek() == 1 and pseudoCol:peek()[1] == keepB,
			`{selector} publishes newly matching item after DescendantRemoving`
		)
		pseudoCol:Destroy()
	end

	services.CollectionService = prevCS
	root:Destroy()
end)

test("bind.release & attach · releases function and cleanable releasers once and isolates sibling claims", function()
	const label = Instance.new("TextLabel")
	const sigText = Flux.signal("t1")
	const sigName = Flux.signal("n1")
	const sigAttr = Flux.signal(10)

	Bind.to(sigText, label, "Text")
	Bind.to(sigName, label, "Name")
	Bind.to(sigAttr, label, "Score", true)

	local fnReleases = 0
	local tableReleases = 0
	local nodeReleases = 0
	const auxNode = Flux.signal(0)
	auxNode:onDestroy(function()
		nodeReleases += 1
	end)
	Bind.attach(label, "Text", false, function()
		fnReleases += 1
	end)
	Bind.attach(label, "Text", false, {
		Destroy = function()
			tableReleases += 1
		end,
	})
	Bind.attach(label, "Text", false, auxNode)

	Bind.release(label, "Text", false, Bind.findBindList(label))
	expect.eq(fnReleases, 1, "attached function releaser runs once on release")
	expect.eq(tableReleases, 1, "attached cleanable table releaser is disposed on release")
	expect.eq(nodeReleases, 1, "attached node releaser is destroyed on release")

	Bind.release(label, "Text", false, Bind.findBindList(label))
	expect.eq(fnReleases, 1, "re-releasing cleared key does not re-run function releaser")
	expect.eq(tableReleases, 1, "re-releasing cleared key does not re-run cleanable releaser")

	sigText:set("t2")
	flush()
	expect.eq(label.Text, "t1", "released Text binding no longer writes")

	-- Sibling claims on the same instance stay intact until individually released
	Bind.release(label, "Name", false, Bind.findBindList(label))
	Bind.release(label, "Score", true, Bind.findBindList(label))
	sigName:set("n2")
	sigAttr:set(20)
	flush()
	expect.eq(label.Name, "n1", "sibling property claim remained releasable")
	expect.eq(label:GetAttribute("Score"), 10, "sibling attribute claim remained releasable")

	-- Replacing a function-backed Flux.edit property disposes its computed immediately
	const src = Flux.signal("live")
	local observed = false
	src:onObserved(function()
		observed = true
	end)
	src:onUnobserved(function()
		observed = false
	end)
	local evals = 0
	const s = Flux.scope(function()
		Flux.edit(label)({
			Text = function()
				evals += 1
				return src()
			end,
		})
	end)
	flush()
	expect(observed and label.Text == "live", "function binding observes source")
	const beforeReplace = evals
	Flux.edit(label)({ Text = "static" })
	flush()
	expect(not observed and label.Text == "static", "static overwrite releases and destroys function computed")
	src:set("after")
	flush()
	expect.eq(evals, beforeReplace, "destroyed function computed no longer evaluates")
	expect.eq(label.Text, "static", "static overwrite sticks after source updates")

	s:Destroy()
	src:Destroy()
	sigText:Destroy()
	sigName:Destroy()
	sigAttr:Destroy()
	label:Destroy()
end)

test("bind.order · parent Destroying resets slot, static, pinned, and auto LayoutOrder tracking", function()
	-- Parent without a Destroying signal still assigns static order safely
	const noDestroyParent: any = {}
	Bind.markLayoutParent(noDestroyParent)
	const orphan = Instance.new("Frame")
	Bind.placeChildOrder(noDestroyParent, orphan)
	expect.eq(orphan.LayoutOrder, 1, "placeChildOrder succeeds when parent has no Destroying signal")
	orphan:Destroy()

	if IS_ROBLOX then
		return
	end

	-- 1. watchParent deduplicates Destroying:Once, clears staticOrder + watchedParents, and re-watches on reuse
	const parent = Instance.new("Frame")
	const parentLayout = Instance.new("UIListLayout")
	parentLayout.Parent = parent
	const parentAny: any = parent
	const c1 = Instance.new("Frame")
	const c2 = Instance.new("Frame")
	const c3 = Instance.new("Frame")
	const c4 = Instance.new("Frame")
	Bind.placeChildOrder(parent, c1)
	Bind.placeChildOrder(parent, c2)
	expect.eq(c1.LayoutOrder, 1, "first static child gets order 1")
	expect.eq(c2.LayoutOrder, 2, "second static child gets order 2")
	expect.eq(parentAny.Destroying:connections(), 1, "watchParent registers only one Destroying listener")

	parentAny.Destroying:Fire()
	Bind.placeChildOrder(parent, c3)
	expect.eq(c3.LayoutOrder, 1, "Destroying resets staticOrder tracking for parent")
	expect.eq(parentAny.Destroying:connections(), 1, "Destroying clears watchedParents so reuse re-watches")

	parentAny.Destroying:Fire()
	Bind.placeChildOrder(parent, c4)
	expect.eq(c4.LayoutOrder, 1, "second Destroying clears staticOrder again after re-watching")

	-- 2. Destroying clears parentSlots even when a trailing static slot still points at parent
	const parent2 = Instance.new("Frame")
	const parent2Layout = Instance.new("UIListLayout")
	parent2Layout.Parent = parent2
	const parent2Any: any = parent2
	const a1 = Instance.new("Frame")
	const staticAfter = Instance.new("Frame")
	const fresh = Instance.new("Frame")
	const sig = Flux.signal({ a1 })
	const unbindSig = Bind.children(sig, parent2)
	Bind.placeChildOrder(parent2, staticAfter)
	staticAfter.Parent = parent2
	expect.eq(staticAfter.LayoutOrder, 2, "static child after children slot gets order 2")
	parent2Any.Destroying:Fire()
	Bind.placeChildOrder(parent2, fresh)
	expect.eq(fresh.LayoutOrder, 1, "Destroying clears parentSlots so fresh child starts at order 1")
	unbindSig()
	sig:Destroy()

	-- 3. Destroying clears pinnedOrder and autoOrder for the destroyed instance
	const p3 = Instance.new("Frame")
	const p3Layout = Instance.new("UIListLayout")
	p3Layout.Parent = p3
	const p3Any: any = p3
	const helper1 = Instance.new("Frame")
	Bind.pinOrder(p3)
	Bind.placeChildOrder(p3, helper1)
	expect.eq(Bind.applyLayoutOrder(p3, 5), 5, "pinned instance skips applyLayoutOrder before Destroying")
	expect.eq(p3.LayoutOrder, 0, "pinned instance keeps LayoutOrder 0")
	p3Any.Destroying:Fire()
	expect.eq(Bind.applyLayoutOrder(p3, 5), 6, "Destroying clears pinnedOrder")
	expect.eq(p3.LayoutOrder, 5, "cleared instance accepts applyLayoutOrder")

	const p4 = Instance.new("Frame")
	const p4Layout = Instance.new("UIListLayout")
	p4Layout.Parent = p4
	const p4Any: any = p4
	const helper2 = Instance.new("Frame")
	Bind.applyLayoutOrder(p4, 3)
	Bind.placeChildOrder(p4, helper2)
	expect.eq(p4.LayoutOrder, 3, "autoOrder recorded for p4")
	p4Any.Destroying:Fire()
	expect.eq(Bind.applyLayoutOrder(p4, 7), 7, "Destroying clears autoOrder so non-zero LayoutOrder is preserved")
	expect.eq(p4.LayoutOrder, 3, "non-zero LayoutOrder is not overwritten once autoOrder is cleared")

	for _, inst in
		{
			parent,
			parentLayout,
			c1,
			c2,
			c3,
			c4,
			parent2,
			parent2Layout,
			a1,
			staticAfter,
			fresh,
			p3,
			p3Layout,
			helper1,
			p4,
			p4Layout,
			helper2,
		}
	do
		inst:Destroy()
	end
end)

test("bind.order · dynamic slot compaction across shrink, unbind, rebind, dead prefixes, and init errors", function()
	-- 1. Shrinking and unbinding dynamic slots compacts trailing slots and updates bindState.order
	const host = Instance.new("Frame")
	const hostLayout = Instance.new("UIListLayout")
	hostLayout.Parent = host
	const a1 = Instance.new("Frame")
	const a2 = Instance.new("Frame")
	const b1 = Instance.new("Frame")
	const b2 = Instance.new("Frame")
	const trailing = Instance.new("Frame")
	const pinned = Flux.new("Frame")({ LayoutOrder = 99 })

	const sig1 = Flux.signal({ a1, a2 } :: { Instance })
	const sig2 = Flux.signal({ b1 } :: { Instance })
	const disc1 = Bind.children(sig1, host)
	const disc2 = Bind.children(sig2, host)
	Bind.placeChildOrder(host, trailing)
	trailing.Parent = host
	Bind.placeChildOrder(host, pinned)
	pinned.Parent = host
	expect(
		a1.LayoutOrder == 1
			and a2.LayoutOrder == 2
			and b1.LayoutOrder == 3
			and trailing.LayoutOrder == 4
			and pinned.LayoutOrder == 99,
		"initial slots assign sequential orders while respecting pinned sibling"
	)

	sig1:set({})
	flush()
	expect(b1.LayoutOrder == 1 and trailing.LayoutOrder == 2 and pinned.LayoutOrder == 99, "shrinking slot 1 compacts")

	-- Updating slot 2 after compaction uses its updated bindState.order (1), not stale 3
	sig2:set({ b2 })
	flush()
	expect(b2.LayoutOrder == 1 and trailing.LayoutOrder == 2, "compacted slot 2 applies its updated start order")

	sig1:set({ a1, a2 })
	flush()
	expect(a1.LayoutOrder == 1 and a2.LayoutOrder == 2 and b2.LayoutOrder == 3 and trailing.LayoutOrder == 4, "regrown")

	-- Removing slot 1 compacts slot 2 and trailing static child
	disc1()
	expect(b2.LayoutOrder == 1 and trailing.LayoutOrder == 2, "removing slot 1 compacts remaining slots")
	disc2()
	expect.eq(trailing.LayoutOrder, 1, "removing slot 2 compacts trailing static child to order 1")

	-- 2. Removing one of two slots retains parentSlots (#slots == 1), removing the last clears parentSlots (#slots == 0)
	const pKeep = Instance.new("Frame")
	const pKeepLayout = Instance.new("UIListLayout")
	pKeepLayout.Parent = pKeep
	const x1 = Instance.new("Frame")
	const x2 = Instance.new("Frame")
	const y1 = Instance.new("Frame")
	const afterX = Instance.new("Frame")
	const sx = Flux.signal({ x1, x2 })
	const sy = Flux.signal({ y1 })
	const dx = Bind.children(sx, pKeep)
	const dy = Bind.children(sy, pKeep)
	dy()
	Bind.placeChildOrder(pKeep, afterX)
	afterX.Parent = pKeep
	expect.eq(afterX.LayoutOrder, 3, "removing last of two slots keeps remaining slot tracked")
	dx()

	const pEmpty = Instance.new("Frame")
	const pEmptyLayout = Instance.new("UIListLayout")
	pEmptyLayout.Parent = pEmpty
	const onlyChild = Instance.new("Frame")
	const sOnly = Flux.signal({ onlyChild })
	const dOnly = Bind.children(sOnly, pEmpty)
	dOnly()
	const s1 = Instance.new("Frame")
	const s2 = Instance.new("Frame")
	Bind.placeChildOrder(pEmpty, s1)
	s1.Parent = pEmpty
	expect.eq(s1.LayoutOrder, 1, "first static child after emptying slots gets order 1")
	s1.Parent = nil
	Bind.placeChildOrder(pEmpty, s2)
	s2.Parent = pEmpty
	expect.eq(s2.LayoutOrder, 2, "clearing empty parentSlots restores staticOrder fast path")

	-- 3. Dead prefix slot before final dynamic slot triggers full compaction
	const pPrefix = Instance.new("Frame")
	const pPrefixLayout = Instance.new("UIListLayout")
	pPrefixLayout.Parent = pPrefix
	const pHead = Instance.new("Frame")
	const t1 = Instance.new("Frame")
	const t2 = Instance.new("Frame")
	const stopPortal = Bind.mountPortal(Flux.portal(pPrefix, pHead))
	const sTail = Flux.signal({ t1 })
	const dTail = Bind.children(sTail, pPrefix)
	expect(pHead.LayoutOrder == 1 and t1.LayoutOrder == 2, "portal child precedes dynamic tail slot")
	pHead.Parent = nil
	sTail:set({ t1, t2 })
	flush()
	expect(
		t1.LayoutOrder == 1 and t2.LayoutOrder == 2,
		"dead prefix slot triggers compaction for trailing dynamic slot"
	)
	dTail()
	stopPortal()

	-- 4. Rebinding Bind.children: same-parent no detach, cross-parent token + slot cleanup, moved child, parent destroy
	const hostA = Instance.new("Frame")
	const hostALayout = Instance.new("UIListLayout")
	hostALayout.Parent = hostA
	const hostB = Instance.new("Frame")
	const hostBLayout = Instance.new("UIListLayout")
	hostBLayout.Parent = hostB
	const otherHost = Instance.new("Frame")
	const c1 = Instance.new("Frame")
	const c2 = Instance.new("Frame")
	const afterA = Instance.new("Frame")
	const rebindSig = Flux.signal(c1 :: Instance)
	local rebindObserved = false
	rebindSig:onObserved(function()
		rebindObserved = true
	end)
	rebindSig:onUnobserved(function()
		rebindObserved = false
	end)

	local removedOnSame = 0
	const sameConn = hostA.ChildRemoved:Connect(function()
		removedOnSame += 1
	end)
	const dSame1 = Bind.children(rebindSig, hostA)
	const dSame2 = Bind.children(rebindSig, hostA)
	expect.eq(removedOnSame, 0, "rebinding children to the same parent does not detach existing child")
	sameConn:Disconnect()

	Bind.placeChildOrder(hostA, afterA)
	afterA.Parent = hostA
	expect.eq(afterA.LayoutOrder, 2, "static sibling after rebindSig on hostA gets order 2")

	-- Interleave Bind.to between Bind.children calls to verify monotonic tokens
	const tmpLabel = Instance.new("TextLabel")
	const tmpSig = Flux.signal("tok")
	const unbindTmp = Bind.to(tmpSig, tmpLabel, "Text")
	const dHostB = Bind.children(rebindSig, hostB)
	expect.eq(afterA.LayoutOrder, 1, "rebinding to hostB removes old slot and compacts hostA")
	if not IS_ROBLOX then
		expect.eq((hostA :: any).Destroying:connections(), 1, "rebinding disconnects old parent's children cleanup")
	end
	dSame1()
	dSame2()
	rebindSig:set(c2)
	flush()
	expect.eq(c2.Parent, hostB, "stale disconnects do not sever live binding on hostB")
	dHostB()
	expect(not rebindObserved, "rebinding destroys prior child effect so final unbind leaves node unobserved")
	unbindTmp()

	-- Manually reparented child is not detached from its new parent when computed rebinds elsewhere
	const mSrc = Flux.signal(c1 :: Instance)
	const mComp = Flux.computed(function()
		return mSrc()
	end)
	const dMove1 = Bind.children(mComp, hostA)
	expect.eq(c1.Parent, hostA, "computed mounts c1 into hostA")
	c1.Parent = otherHost
	mSrc:set(c2)
	const dMove2 = Bind.children(mComp, hostB)
	expect.eq(c1.Parent, otherHost, "child already moved to otherHost is left untouched on rebind")
	expect.eq(c2.Parent, hostB, "new computed child mounts into hostB")
	dMove1()
	dMove2()

	-- Destroying parent disconnects Bind.children automatically
	const hostDoom = Instance.new("Frame")
	const doomChild1 = Instance.new("Frame")
	const doomChild2 = Instance.new("Frame")
	const doomSig = Flux.signal(doomChild1 :: Instance)
	Bind.children(doomSig, hostDoom)
	expect.eq(doomChild1.Parent, hostDoom, "mounted before parent destroy")
	hostDoom:Destroy()
	doomSig:set(doomChild2)
	flush()
	expect.eq(doomChild2.Parent, nil, "destroying parent unbinds Bind.children")

	-- Initial Bind.children error cleans up slot and unsubscribes; re-entrant rebind preserves new parent
	const hostErr = Instance.new("Frame")
	const hostErrLayout = Instance.new("UIListLayout")
	hostErrLayout.Parent = hostErr
	const hostLive = Instance.new("Frame")
	const errDep = Flux.signal(0)
	local errObserved = false
	errDep:onObserved(function()
		errObserved = true
	end)
	errDep:onUnobserved(function()
		errObserved = false
	end)
	const badComp = Flux.computed(function()
		errDep()
		error("child boom", 0)
	end)
	expectError(function()
		Bind.children(badComp, hostErr)
	end, "child boom")
	expect(not errObserved, "initial Bind.children error cleans up effect and unsubscribes deps")
	const afterErr = Instance.new("Frame")
	Bind.placeChildOrder(hostErr, afterErr)
	expect.eq(afterErr.LayoutOrder, 1, "initial Bind.children error removes failed slot from parent")

	const liveChild = Instance.new("Frame")
	const liveChild2 = Instance.new("Frame")
	local reentrantSig: any = nil
	local liveDisc: (() -> ())? = nil
	const badPortal = Flux.portal(hostErr, function()
		reentrantSig:set(liveChild)
		liveDisc = Bind.children(reentrantSig, hostLive)
		error("stale init fail", 0)
	end)
	reentrantSig = Flux.signal(badPortal :: any)
	expectError(function()
		Bind.children(reentrantSig, hostErr)
	end, "stale init fail")
	expect.eq(liveChild.Parent, hostLive, "stale init error after re-entrant rebind keeps new parent's binding")
	reentrantSig:set(liveChild2)
	flush()
	expect.eq(liveChild2.Parent, hostLive, "rebound parent continues receiving reactive child updates")
	if liveDisc then
		liveDisc()
	end

	for _, node in
		{ sig1, sig2, sx, sy, sOnly, sTail, rebindSig, tmpSig, mComp, mSrc, doomSig, badComp, errDep, reentrantSig } :: { any }
	do
		node:Destroy()
	end
	for _, inst in
		{
			host,
			a1,
			a2,
			b1,
			b2,
			trailing,
			pinned,
			pKeep,
			x1,
			x2,
			y1,
			afterX,
			pEmpty,
			onlyChild,
			s1,
			s2,
			pPrefix,
			pHead,
			t1,
			t2,
			hostA,
			hostB,
			otherHost,
			c1,
			c2,
			afterA,
			tmpLabel,
			doomChild1,
			doomChild2,
			hostErr,
			hostLive,
			afterErr,
			liveChild,
			liveChild2,
		}
	do
		inst:Destroy()
	end
end)

test("bind.children & portal · multi-child diff, primitive values, portal reuse, nil target, and teardown", function()
	-- 1. Multi-child diff keeps surviving children attached without firing ChildRemoved; primitive clears cleanly
	const host = Instance.new("Frame")
	const a = Instance.new("Frame")
	const b = Instance.new("Frame")
	const c = Instance.new("Frame")
	const childrenSig = Flux.signal({ a, b } :: any)
	const disc = Bind.children(childrenSig, host)

	const removed: { Instance } = {}
	const remConn = host.ChildRemoved:Connect(function(child: Instance)
		table.insert(removed, child)
	end)
	childrenSig:set({ c, b })
	flush()
	expect(#removed == 1 and removed[1] == a, "multi-child diff detaches only removed children, not retained b")
	expect(b.Parent == host and c.Parent == host, "retained and incoming children stay parented")

	childrenSig:set(false)
	flush()
	expect(b.Parent == nil and c.Parent == nil, "non-instance primitive clears children without error")
	remConn:Disconnect()
	disc()

	-- 2. Destroying bound node directly detaches children; function portal stop keeps child already moved elsewhere
	const k1 = Instance.new("Frame")
	const directNode = Flux.signal(k1 :: Instance)
	Bind.children(directNode, host)
	expect.eq(k1.Parent, host, "direct node mounted k1")
	directNode:Destroy()
	expect.eq(k1.Parent, nil, "destroying node directly detaches its bound children")

	const otherHost = Instance.new("Frame")
	const k2 = Instance.new("Frame")
	const stopFnPortal = Bind.mountPortal(Flux.portal(host, function()
		return k2
	end))
	expect.eq(k2.Parent, host, "function portal mounted k2")
	k2.Parent = otherHost
	stopFnPortal()
	expect.eq(k2.Parent, otherHost, "stopping function portal preserves child already reparented elsewhere")

	-- 3. Portal spec reuse across reactive child array updates
	const target = Instance.new("Frame")
	const pChild1 = Instance.new("Frame")
	const pChild2 = Instance.new("Frame")
	local p1Mounts = 0
	const portal1 = Flux.portal(target, function()
		p1Mounts += 1
		return pChild1
	end)
	const portal2 = Flux.portal(target, pChild2)
	const portalList = Flux.signal({ portal1 } :: { any })
	const discPortals = Bind.children(portalList, host)
	expect(p1Mounts == 1 and pChild1.Parent == target, "first portal mounts once")

	portalList:set({ portal1, portal2 })
	flush()
	expect.eq(p1Mounts, 1, "retained portal spec is reused without remounting")
	expect(pChild1.Parent == target and pChild2.Parent == target, "both portals mounted")

	portalList:set({ portal2 })
	flush()
	expect(pChild1.Parent == nil and pChild2.Parent == target, "removed portal unmounts while retained portal stays")
	discPortals()

	-- 4. Unmounting a portal compacts trailing target LayoutOrder slots
	const orderTarget = Instance.new("Frame")
	const orderTargetLayout = Instance.new("UIListLayout")
	orderTargetLayout.Parent = orderTarget
	const pFrame = Instance.new("Frame")
	const afterFrame = Instance.new("Frame")
	const stopOrderPortal = Bind.mountPortal(Flux.portal(orderTarget, pFrame))
	Flux.edit(orderTarget)({ afterFrame })
	expect(pFrame.LayoutOrder == 1 and afterFrame.LayoutOrder == 2, "portal child precedes static sibling in target")
	stopOrderPortal()
	expect(pFrame.Parent == nil and afterFrame.LayoutOrder == 1, "unmounting portal compacts trailing target slots")

	-- 5. Nil target, unchanged reactive target, target Destroying nested portals, and re-entrant stop
	const nilChild = Instance.new("Frame")
	const stopNil = Bind.mountPortal(Flux.portal(nil, nilChild))
	expect.eq(nilChild.Parent, nil, "nil portal target mounts nothing without error")
	stopNil()

	const sameTarget = Instance.new("Frame")
	const sameChild = Instance.new("Frame")
	local sameAdds = 0
	const addConn = sameTarget.ChildAdded:Connect(function()
		sameAdds += 1
	end)
	const tick = Flux.signal(1)
	local tickObserved = false
	tick:onObserved(function()
		tickObserved = true
	end)
	tick:onUnobserved(function()
		tickObserved = false
	end)
	const stopSame = Bind.mountPortal(Flux.portal(function()
		tick()
		return sameTarget
	end, sameChild))
	expect.eq(sameAdds, 1, "reactive target mounts initially")
	tick:set(2)
	flush()
	expect.eq(sameAdds, 1, "reactive target returning same instance does not remount")
	stopSame()
	expect(not tickObserved and sameChild.Parent == nil, "stopping reactive portal destroys target effect")
	addConn:Disconnect()

	const outerTarget = Instance.new("Frame")
	const innerTarget = Instance.new("Frame")
	const nestedChild = Instance.new("Frame")
	Bind.mountPortal(Flux.portal(outerTarget, Flux.portal(innerTarget, nestedChild)))
	expect.eq(nestedChild.Parent, innerTarget, "nested portal mounted")
	outerTarget:Destroy()
	expect.eq(nestedChild.Parent, nil, "destroying outer portal target clears nested portal sub-cleanups")

	const switchA = Instance.new("Frame")
	const switchB = Instance.new("Frame")
	const reChild = Instance.new("Frame")
	const switchTarget = Flux.signal(switchA :: Instance?)
	local stopSwitch: () -> () = function() end
	stopSwitch = Bind.mountPortal(Flux.portal(switchTarget, reChild))
	expect.eq(reChild.Parent, switchA, "mounted into switchA")
	switchA.ChildRemoved:Once(function()
		stopSwitch()
	end)
	switchTarget:set(switchB)
	flush()
	expect.eq(reChild.Parent, nil, "re-entrant stop during target switch cancels mounting into next target")

	for _, node in { childrenSig, portalList, tick, switchTarget } :: { any } do
		node:Destroy()
	end
	for _, inst in
		{
			host,
			a,
			b,
			c,
			k1,
			otherHost,
			k2,
			target,
			pChild1,
			pChild2,
			orderTarget,
			pFrame,
			afterFrame,
			nilChild,
			sameTarget,
			sameChild,
			innerTarget,
			nestedChild,
			switchA,
			switchB,
			reChild,
		}
	do
		inst:Destroy()
	end
end)

test("bind.to · single-target warnings, initial-flush skip across promotion, and error recovery", function()
	-- 1. Single-target fast path warns only on failing writes
	const holder = Instance.new("ObjectValue")
	holder.Name = "SingleHolder"
	const targetFolder = Instance.new("Folder")
	const singleSig = Flux.signal(nil :: any)
	const unbindSingle = Bind.to(singleSig, holder, "Value")

	const okWarns = env.warnings(function()
		singleSig:set(targetFolder)
		flush()
	end)
	expect(#okWarns == 0 and holder.Value == targetFolder, "valid single-target write emits no warning")

	const badWarns = env.warnings(function()
		singleSig:set(env.Color3.new(1, 0, 0))
		flush()
	end)
	expect(
		#badWarns == 1 and string.find(badWarns[1], 'failed to set property "Value" of SingleHolder', 1, true) ~= nil,
		"failing single-target write emits warning"
	)
	unbindSingle()

	-- 2. Initial flush skips redundant writes after single -> multi-target promotion and handles nil skipBucket
	const lblA = Instance.new("TextLabel")
	const lblB = Instance.new("TextLabel")
	const promoSig = Flux.signal("init")
	const uA = Bind.to(promoSig, lblA, "Text")
	const uB = Bind.to(promoSig, lblB, "Text")
	const uAttr = Bind.to(promoSig, lblA, "Tag", true)
	lblA.Text = "manualA"
	lblB.Text = "manualB"
	lblA:SetAttribute("Tag", "manualTag")
	flush()
	expect(
		lblA.Text == "manualA" and lblB.Text == "manualB" and lblA:GetAttribute("Tag") == "manualTag",
		"initial flush skips redundant writes for promoted property, sibling property, and attribute"
	)
	promoSig:set("next")
	flush()
	expect(
		lblA.Text == "next" and lblB.Text == "next" and lblA:GetAttribute("Tag") == "next",
		"subsequent change writes all targets"
	)
	uA()
	uB()
	uAttr()

	-- Post-flush promotion leaves prop skipBucket nil while attr skipBucket exists
	const nilBucketSig = Flux.signal("v0")
	const uNB1 = Bind.to(nilBucketSig, lblA, "Text")
	flush()
	const uNB2 = Bind.to(nilBucketSig, lblA, "Extra", true)
	nilBucketSig:set("v1")
	flush()
	expect(
		lblA.Text == "v1" and lblA:GetAttribute("Extra") == "v1",
		"missing skipBucket still allows subsequent property writes"
	)
	uNB1()
	uNB2()

	-- 3. Multi-target failure recovery warns failed attr/prop without double-writing completed targets
	local okAttrWrites = 0
	const propWrites: { [string]: number } = {}
	local firstPropKey: string? = nil
	const stub: any = setmetatable({
		GetFullName = function()
			return "RecoveryStub"
		end,
		SetAttribute = function(_self: any, attr: string, val: any)
			if attr == "OkAttr" then
				okAttrWrites += 1
			elseif attr == "BadAttr" and val == "fail" then
				error("bad attr", 0)
			end
		end,
	}, {
		__newindex = function(_self: any, key: string, val: any)
			if val == "fail" then
				if firstPropKey == nil then
					firstPropKey = key
				end
				if key ~= firstPropKey then
					error("bad prop", 0)
				end
			end
			propWrites[key] = (propWrites[key] or 0) + 1
		end,
	})

	const errSig = Flux.signal("ok")
	const ue1 = Bind.to(errSig, stub, "OkAttr", true)
	const ue2 = Bind.to(errSig, stub, "PropA")
	const ue3 = Bind.to(errSig, stub, "PropB")
	flush()
	okAttrWrites = 0
	table.clear(propWrites)
	firstPropKey = nil

	const propErrWarns = env.warnings(function()
		errSig:set("fail")
		flush()
	end)
	expect.eq(okAttrWrites, 1, "completed attribute write is not duplicated during recovery")
	assert(firstPropKey ~= nil, "first property write executed")
	expect.eq(propWrites[firstPropKey], 1, "completed property write is not duplicated during recovery")
	expect(
		#propErrWarns == 1 and string.find(propErrWarns[1], "failed to set property", 1, true) ~= nil,
		"failing property warns during recovery"
	)
	ue1()
	ue2()
	ue3()

	const attrErrSig = Flux.signal("ok")
	const ua1 = Bind.to(attrErrSig, stub, "OkAttr", true)
	const ua2 = Bind.to(attrErrSig, stub, "BadAttr", true)
	flush()
	const attrErrWarns = env.warnings(function()
		attrErrSig:set("fail")
		flush()
	end)
	expect(
		#attrErrWarns == 1 and string.find(attrErrWarns[1], 'failed to set attribute "BadAttr"', 1, true) ~= nil,
		"failing attribute warns during recovery without warning on ok attribute"
	)
	ua1()
	ua2()

	for _, node in { singleSig, promoSig, nilBucketSig, errSig, attrErrSig } :: { any } do
		node:Destroy()
	end
	for _, inst in { holder, targetFolder, lblA, lblB } do
		inst:Destroy()
	end
end)

test("bind.to · init errors, re-entrant handoff, promoted unbind, and idle effect teardown", function()
	-- 1. Failed initial Bind.to cleans pendingClaim, unsubscribes node, and preserves sibling claims
	const holder = Instance.new("ObjectValue")
	const nameSig = Flux.signal("orig")
	Bind.to(nameSig, holder, "Name")
	const badSig = Flux.signal(env.Color3.new(1, 0, 0) :: any)
	local badObserved = false
	badSig:onObserved(function()
		badObserved = true
	end)
	badSig:onUnobserved(function()
		badObserved = false
	end)
	expectError(function()
		Bind.to(badSig, holder, "Value")
	end)
	expect(not badObserved, "failed initial Bind.to releases idle effect")
	local ghostCalls = 0
	Bind.attach(holder, "Value", false, function()
		ghostCalls += 1
	end)
	Bind.release(holder, "Value", false, Bind.findBindList(holder))
	expect.eq(ghostCalls, 0, "failed initial Bind.to leaves no pendingClaim behind")
	Bind.release(holder, "Name", false, Bind.findBindList(holder))
	nameSig:set("changed")
	flush()
	expect.eq(holder.Name, "orig", "failed Bind.to preserves sibling claims on the same instance")

	-- 2. Re-entrant claim handoff and node destroy during initial write
	const sigA = Flux.signal("fromA")
	const sigB = Flux.signal("fromB")
	local obsA = false
	sigA:onObserved(function()
		obsA = true
	end)
	sigA:onUnobserved(function()
		obsA = false
	end)
	local writtenVal: any = nil
	local handoff = true
	const reStub: any = setmetatable({}, {
		__newindex = function(self: any, _key: string, val: any)
			writtenVal = val
			if handoff then
				handoff = false
				Bind.to(sigB, self, "Val")
			end
		end,
	})
	const unbindA = Bind.to(sigA, reStub, "Val")
	expect.eq(type(unbindA), "function", "overridden Bind.to returns callable noop unbind")
	unbindA()
	expect(not obsA, "overridden Bind.to releases idle effect")
	expect.eq(writtenVal, "fromB", "re-entrant winner wrote its value")
	sigB:set("fromB2")
	flush()
	expect.eq(writtenVal, "fromB2", "re-entrant winner continues driving target")

	const sigC = Flux.signal("fromC")
	const destroyStub: any = setmetatable({}, {
		__newindex = function()
			sigC:Destroy()
		end,
	})
	const unbindC = Bind.to(sigC, destroyStub, "Val")
	expect.eq(type(unbindC), "function", "destroyed-mid-init Bind.to returns callable noop")
	local leakedC = 0
	Bind.attach(destroyStub, "Val", false, function()
		leakedC += 1
	end)
	Bind.release(destroyStub, "Val", false, Bind.findBindList(destroyStub))
	expect.eq(leakedC, 0, "destroyed-mid-init Bind.to clears pendingClaim")

	-- 3. Promoted-single unbind paths (nil instSkip, nil skipBucket, sibling prop/attr retention, stale unbind)
	const a = Instance.new("TextLabel")
	const b = Instance.new("TextLabel")
	const s1 = Flux.signal("v1")
	local s1Observed = false
	s1:onObserved(function()
		s1Observed = true
	end)
	s1:onUnobserved(function()
		s1Observed = false
	end)

	const u1 = Bind.to(s1, a, "Text")
	flush()
	const u2 = Bind.to(s1, b, "Text")
	u1()
	u2()
	expect(not s1Observed, "unbinding promoted single then second binding leaves signal unobserved")

	const u3 = Bind.to(s1, a, "Text")
	flush()
	const u4 = Bind.to(s1, a, "Attr", true)
	u3()
	u4()
	expect(not s1Observed, "unbinding promoted single with nil prop skipBucket succeeds cleanly")

	-- Two properties on same instance (binds[1] == nil, binds[2] keeps sibling)
	const uProp1 = Bind.to(s1, a, "Text")
	const uProp2 = Bind.to(s1, a, "Name")
	uProp1()
	s1:set("propStay")
	flush()
	expect.eq(a.Name, "propStay", "unbinding one property keeps sibling property on same instance")
	uProp2()

	-- Two attributes on same instance (binds[2] == nil, binds[1] keeps sibling)
	const uAttr1 = Bind.to(s1, a, "A1", true)
	const uAttr2 = Bind.to(s1, a, "A2", true)
	uAttr1()
	s1:set("attrStay")
	flush()
	expect.eq(a:GetAttribute("A2"), "attrStay", "unbinding one attribute keeps sibling attribute on same instance")
	uAttr2()

	-- Stale promoted unbind when rbx[a] was recreated with attributes only (binds[2] == nil)
	const uStale = Bind.to(s1, a, "Text")
	const uOther = Bind.to(s1, b, "Text")
	uStale()
	const uAttrOnly = Bind.to(s1, a, "Only", true)
	uStale()
	uOther()
	uAttrOnly()

	-- 4. Idle signal effect teardown while Bind.children stays attached, and full bindData reset on idle
	const host = Instance.new("Frame")
	const child1 = Instance.new("Frame")
	const child2 = Instance.new("Frame")
	const sharedSig = Flux.signal(child1 :: Instance)
	const discShared = Bind.children(sharedSig, host)
	const un1 = Flux.listen(sharedSig, function() end)
	un1()
	const received: { Instance } = {}
	const un2 = Flux.listen(sharedSig, function(v)
		table.insert(received, v)
	end)
	sharedSig:set(child2)
	flush()
	settle()
	expect(#received == 1 and received[1] == child2, "re-listening after idle signal-effect teardown restarts effect")
	un2()
	discShared()

	const reuseSig = Flux.signal(child1 :: Instance)
	local reuseObserved = false
	reuseSig:onObserved(function()
		reuseObserved = true
	end)
	reuseSig:onUnobserved(function()
		reuseObserved = false
	end)
	const unReuse = Flux.listen(reuseSig, function() end)
	unReuse()
	expect(not reuseObserved, "unlistening idle node destroys its bind effect")
	Bind.children(reuseSig, host)
	expect.eq(child1.Parent, host, "children mounted after prior bindData teardown")
	reuseSig:Destroy()
	expect.eq(child1.Parent, nil, "fresh destroyCleanup detaches children after bindData reset")

	for _, node in { nameSig, badSig, sigA, sigB, s1, sharedSig } :: { any } do
		node:Destroy()
	end
	for _, inst in { holder, a, b, host, child1, child2 } do
		inst:Destroy()
	end
end)

test("bind.listen, tag ancestry, fromSignal, on, and collection · edge cases", function()
	-- 1. Single pre-write listener registered before first flush fires on flush
	const lSig = Flux.signal("A")
	const lbl = Instance.new("TextLabel")
	const unTo = Bind.to(lSig, lbl, "Text")
	const seen: { string } = {}
	const unListen = Flux.listen(lSig, function(v)
		table.insert(seen, v)
	end)
	lSig:set("B")
	flush()
	settle()
	expect(#seen == 1 and seen[1] == "B", "sole pre-write listener fires on first flush")
	unListen()
	unTo()
	lbl:Destroy()
	lSig:Destroy()

	-- 2. onTagChanged re-checks HasTag on AncestryChanged
	local stubTagged = false
	local ancestryCb: (() -> ())? = nil
	const tagStub: any = {
		HasTag = function()
			return stubTagged
		end,
		AncestryChanged = {
			Connect = function(_self: any, cb: () -> ())
				ancestryCb = cb
				return { Disconnect = function() end }
			end,
		},
		Destroying = {
			Connect = function()
				return { Disconnect = function() end }
			end,
		},
	}
	const tagEvents: { boolean } = {}
	const stopTag = Bind.onTagChanged(tagStub, "AncestryTag", function(hasTag: boolean)
		table.insert(tagEvents, hasTag)
	end)
	assert(ancestryCb ~= nil, "AncestryChanged connected")
	stubTagged = true
	ancestryCb()
	expect(#tagEvents == 1 and tagEvents[1] == true, "AncestryChanged refreshes tag state")
	stopTag()

	-- 3. Flux.fromSignal with metatable non-function connect, userdata signals, and rawset Instance
	expectError(function()
		Flux.fromSignal(setmetatable({ connect = 123 }, {}) :: any)
	end, "expects an RBXScriptSignal")

	local udCb: ((any) -> ())? = nil
	const udSig = newproxy(true)
	getmetatable(udSig).__index = {
		Connect = function(_self: any, cb: (any) -> ())
			udCb = cb
			return { Disconnect = function() end }
		end,
	}
	const udNode = Flux.fromSignal(udSig :: any, "init")
	expect.eq(udNode:get(), "init", "userdata signal seeds from initial value")
	assert(udCb ~= nil, "userdata signal connected")
	udCb("fired")
	expect.eq(udNode:get(), "fired", "userdata signal delivers updates")
	udNode:Destroy()

	const bareProxy = newproxy(false)
	expectError(function()
		Flux.fromSignal(bareProxy :: any)
	end, "expects an RBXScriptSignal")

	if not IS_ROBLOX then
		const fakeSigInst = Instance.new("Frame")
		rawset(fakeSigInst :: any, "Connect", function()
			return { Disconnect = function() end }
		end)
		expectError(function()
			Flux.fromSignal(fakeSigInst :: any)
		end, "expects an RBXScriptSignal")
		fakeSigInst:Destroy()
	end

	-- 4. Flux.on treats non-array tables (string keys or key 0) as single static values
	const depSig = Flux.signal(1)
	const dictInput = { a = depSig }
	const zeroInput = { [0] = depSig }
	const dictComp = Flux.computed(Flux.on(dictInput, function(input)
		return input
	end))
	const zeroComp = Flux.computed(Flux.on(zeroInput, function(input)
		return input
	end))
	expect.eq(dictComp:get(), dictInput, "string-keyed table is passed as a single input, not unpacked as array")
	expect.eq(zeroComp:get(), zeroInput, "zero-keyed table is passed as a single input, not unpacked as array")
	dictComp:Destroy()
	zeroComp:Destroy()
	depSig:Destroy()

	if IS_ROBLOX then
		return
	end

	-- 5. Flux.collection edge cases (duplicate add / unknown remove silence, index reindex on 3 items, partial CS, refresh dedup/equality)
	const services = (env.Compat :: any).services
	const prevCS = services.CollectionService
	const iA = Instance.new("Frame")
	const iB = Instance.new("Frame")
	const iC = Instance.new("Frame")
	const iUnknown = Instance.new("Frame")
	local addedCb: ((Instance) -> ())? = nil
	local removedCb: ((Instance) -> ())? = nil
	services.CollectionService = {
		GetTagged = function()
			return { iA, iB, iC }
		end,
		GetInstanceAddedSignal = function()
			return {
				Connect = function(_s: any, cb: (Instance) -> ())
					addedCb = cb
					return { Disconnect = function() end }
				end,
			}
		end,
		GetInstanceRemovedSignal = function()
			return {
				Connect = function(_s: any, cb: (Instance) -> ())
					removedCb = cb
					return { Disconnect = function() end }
				end,
			}
		end,
	}
	const col = Flux.collection(".ThreeItems")
	local publishes = 0
	const unCol = Flux.listen(col, function()
		publishes += 1
	end)
	assert(addedCb ~= nil and removedCb ~= nil, "tag callbacks attached")
	addedCb(iA)
	removedCb(iUnknown)
	flush()
	settle()
	expect.eq(publishes, 0, "duplicate add and unknown remove do not publish")

	-- Removing item 1 of 3 reindexes item 3 so removing item 3 succeeds
	removedCb(iA)
	removedCb(iC)
	expect(#col:peek() == 1 and col:peek()[1] == iB, "removing first then last of three items reindexes cleanly")
	unCol()
	col:Destroy()

	-- Partial signal (missing removedSig.Connect) skips fast path without throwing
	services.CollectionService = {
		GetTagged = function()
			return {}
		end,
		GetInstanceAddedSignal = function()
			return {
				Connect = function()
					return { Disconnect = function() end }
				end,
			}
		end,
		GetInstanceRemovedSignal = function()
			return {}
		end,
	}
	const partialCol = Flux.collection(".Partial")
	expect.eq(#partialCol:peek(), 0, "partial CollectionService signals fall through cleanly")
	partialCol:Destroy()

	-- QueryDescendants refresh: nil return, duplicate dedup, unchanged silence, and same-length reorder publish
	services.CollectionService = {}
	const qRoot = Instance.new("Folder")
	const qRootAny: any = qRoot
	local queryResult: any = { iA, iA, iB }
	rawset(qRootAny, "QueryDescendants", function()
		return queryResult
	end)
	const qCol = Flux.collection("Frame", qRoot)
	expect(#qCol:peek() == 2 and qCol:peek()[1] == iA and qCol:peek()[2] == iB, "refresh deduplicates returned items")

	local qPublishes = 0
	const unQ = Flux.listen(qCol, function()
		qPublishes += 1
	end)
	qRootAny.DescendantAdded:Fire(iC)
	flush()
	settle()
	expect.eq(qPublishes, 0, "refresh with unchanged result does not publish")

	queryResult = { iB, iA }
	qRootAny.DescendantAdded:Fire(iC)
	flush()
	settle()
	expect(
		qPublishes == 1 and qCol:peek()[1] == iB and qCol:peek()[2] == iA,
		"refresh with same-length reordered result publishes"
	)

	queryResult = nil
	qRootAny.DescendantAdded:Fire(iC)
	flush()
	settle()
	expect.eq(qPublishes, 1, "non-table QueryDescendants return is ignored safely")

	unQ()
	qCol:Destroy()
	services.CollectionService = prevCS
	for _, inst in { iA, iB, iC, iUnknown, qRoot } do
		inst:Destroy()
	end
end)

test("listen · throwing initial computed evaluation cleans up effect without leaking on later flushes", function()
	const trigger = Flux.signal(0)
	local evals = 0
	const badComp = Flux.computed(function()
		evals += 1
		const _ = trigger()
		error("listen boom")
	end)
	const ok = pcall(function()
		Flux.listen(badComp, function() end)
	end)
	expect(not ok, "Flux.listen propagates initial computed error")
	const evalsAfterFail = evals
	const warnings = env.warnings(function()
		trigger:set(1)
		flush()
	end)
	expect(
		#warnings == 0 and evals == evalsAfterFail,
		`failed Flux.listen left no leaking effect (warnings={#warnings}, evals={evals}/{evalsAfterFail})`
	)
	badComp:Destroy()
	trigger:Destroy()
end)

test("listen · second Flux.listen on throwing computed propagates error without leaking listener", function()
	const trigger = Flux.signal(0)
	const comp = Flux.computed(function()
		const v = trigger()
		if v > 0 then
			error("second listen boom")
		end
		return v
	end)
	local firstCalls = 0
	const un1 = Flux.listen(comp, function()
		firstCalls += 1
	end)
	local secondCalls = 0
	trigger:set(1)
	const ok, err = pcall(function()
		Flux.listen(comp, function()
			secondCalls += 1
		end)
	end)
	expect(
		not ok and string.find(tostring(err), "second listen boom", 1, true) ~= nil,
		"second Flux.listen propagates error from throwing dirty computed"
	)

	trigger:set(-1)
	flush()
	settle()
	expect(firstCalls == 1, "existing first listener remains functional after failed second listen")
	expect(secondCalls == 0, "failed second Flux.listen did not register a leaking listener")

	un1()
	comp:Destroy()
	trigger:Destroy()
end)

test("listen · Flux.listen on already-bound throwing computed propagates error cleanly", function()
	const trigger = Flux.signal(0)
	const comp = Flux.computed(function()
		const v = trigger()
		if v > 0 then
			error("bound listen boom")
		end
		return `val:{v}`
	end)
	const lbl = Instance.new("TextLabel")
	const unbind = Bind.to(comp, lbl, "Text")
	expect.eq(lbl.Text, "val:0", "initial Bind.to applies computed value")

	trigger:set(1)
	local listenerCalls = 0
	const ok, err = pcall(function()
		Flux.listen(comp, function()
			listenerCalls += 1
		end)
	end)
	expect(
		not ok and string.find(tostring(err), "bound listen boom", 1, true) ~= nil,
		"Flux.listen on already-bound throwing computed propagates error"
	)
	expect.eq(lbl.Text, "val:0", "Bind.to value unchanged after failed Flux.listen")

	trigger:set(-1)
	flush()
	settle()
	expect.eq(lbl.Text, "val:-1", "existing Bind.to continues updating after failed Flux.listen")
	expect.eq(listenerCalls, 0, "failed Flux.listen did not register a leaking listener")

	unbind()
	lbl:Destroy()
	comp:Destroy()
	trigger:Destroy()
end)

test("collection · fallback DescendantRemoving schedules coalesced deferred refresh for :empty/:has/:not", function()
	if env.IS_ROBLOX then
		return
	end
	const services = (env.Compat :: any).services
	const prevCS = services.CollectionService
	services.CollectionService = {}

	const qRoot = Instance.new("Folder")
	const qRootAny: any = qRoot
	const box = Instance.new("Frame")
	box.Parent = qRoot
	const childA = Instance.new("Frame")
	childA.Parent = box
	const childB = Instance.new("Frame")
	childB.Parent = box

	local detached = false
	local queryCalls = 0
	rawset(qRootAny, "QueryDescendants", function()
		queryCalls += 1
		if detached then
			return { box }
		end
		return {}
	end)

	const col = Flux.collection("Frame:empty", qRoot)
	expect.eq(#col:peek(), 0, "initial :empty collection is empty while children are attached")
	const callsAfterInit = queryCalls

	-- Simulate Roblox DescendantRemoving firing BEFORE child.Parent changes
	qRootAny.DescendantRemoving:Fire(childA)
	qRootAny.DescendantRemoving:Fire(childB)
	expect.eq(#col:peek(), 0, "synchronous DescendantRemoving still sees children attached")
	const callsBeforeDefer = queryCalls

	-- Detach completes immediately after DescendantRemoving signals finish
	detached = true
	settle()
	expect.eq(#col:peek(), 1, "deferred refresh picks up :empty match after detachment completes")
	expect.eq(col:peek()[1], box, "deferred refresh returns newly empty container")
	expect.eq(
		queryCalls - callsBeforeDefer,
		1,
		`multiple synchronous removals coalesce into one deferred refresh (init={callsAfterInit}, after={queryCalls})`
	)

	-- Destroying the collection before the deferred callback runs skips refresh
	const callsBeforeDestroy = queryCalls
	qRootAny.DescendantRemoving:Fire(childA)
	const callsAfterSyncRemove = queryCalls
	col:Destroy()
	settle()
	expect.eq(
		queryCalls,
		callsAfterSyncRemove,
		`destroyed collection skips queued deferred refresh (before={callsBeforeDestroy}, after={queryCalls})`
	)

	services.CollectionService = prevCS
	for _, inst in { childA, childB, box, qRoot } do
		inst:Destroy()
	end
end)

test("portal · captures active Flux.Context for reactive target, child factories, and error restore", function()
	const ThemeCtx = Flux.context("default")
	const TargetCtx = Flux.context(nil :: Instance?)

	const overlayA = Instance.new("Frame")
	const overlayB = Instance.new("Frame")
	const host = Instance.new("Frame")
	const targetTick = Flux.signal(0)
	const labelTick = Flux.signal(1)
	const useB = Flux.signal(false)

	local capturedPortal: any = nil
	local staticPortal: any = nil
	ThemeCtx:provide("dark", function()
		TargetCtx:provide(overlayA, function()
			capturedPortal = Flux.portal(function()
				targetTick()
				return if useB() then overlayB else TargetCtx:get()
			end, function()
				return Flux.new("TextLabel")({
					Name = "PortalLabel",
					Text = `{ThemeCtx:get()}:{labelTick()}`,
				})
			end)
			staticPortal = Flux.portal(overlayA, {
				function()
					return Flux.new("TextLabel")({
						Name = "StaticPortalLabel",
						Text = ThemeCtx:get(),
					})
				end,
			})
		end)
	end)

	-- Mount AFTER provide exits and inside a conflicting context to prove creation-site capture
	local scope: any = nil
	ThemeCtx:provide("override", function()
		scope = Flux.scope(function()
			Flux.new("Frame")({
				Parent = host,
				capturedPortal,
				staticPortal,
			})
		end)
	end)
	flush()

	const lbl1 = overlayA:FindFirstChild("PortalLabel") :: TextLabel?
	const staticLbl = overlayA:FindFirstChild("StaticPortalLabel") :: TextLabel?
	expect(lbl1 ~= nil and lbl1.Text == "dark:1", "portal reactive target and child factory read captured context")
	expect(staticLbl ~= nil and staticLbl.Text == "dark", "static-target portal table factory reads captured context")

	-- Later reactive child update outside provide still uses captured context
	labelTick:set(2)
	flush()
	const lbl2 = overlayA:FindFirstChild("PortalLabel") :: TextLabel?
	expect(lbl2 ~= nil and lbl2.Text == "dark:2", "portal child factory retains captured context across updates")

	-- Later reactive target update outside provide still uses captured context
	useB:set(true)
	flush()
	const lblB = overlayB:FindFirstChild("PortalLabel") :: TextLabel?
	expect(lblB ~= nil and lblB.Text == "dark:2", "portal remount on target switch preserves captured context")
	useB:set(false)
	targetTick:set(1)
	flush()
	const lblBack = overlayA:FindFirstChild("PortalLabel") :: TextLabel?
	expect(lblBack ~= nil and lblBack.Text == "dark:2", "portal target getter reads captured TargetCtx on re-run")

	-- Error inside portal child factory restores caller context frame cleanly
	local badPortal: any = nil
	ThemeCtx:provide("inner", function()
		badPortal = Flux.portal(overlayB, function()
			error("portal ctx boom", 0)
		end)
	end)
	ThemeCtx:provide("outer", function()
		const ok = pcall(function()
			Flux.new("Frame")({ badPortal })
		end)
		expect(not ok, "throwing portal factory propagates error")
		expect.eq(ThemeCtx:get(), "outer", "caller context is restored after portal mount error")
	end)

	scope:Destroy()
	for _, sig in { targetTick, labelTick, useB } :: { any } do
		sig:Destroy()
	end
	for _, inst in { host, overlayA, overlayB } do
		inst:Destroy()
	end
end)

test(
	"bind · Flux.collection rootless CreateCollection target and rooted fallback AddTag/RemoveTag & reparenting",
	function()
		if env.IS_ROBLOX then
			return
		end

		const services = (env.Compat :: any).services
		const prevCS = services.CollectionService

		-- 1. Rootless Flux.collection(query) passes `game` to CollectionService:CreateCollection
		const fakeGame = Instance.new("Folder")
		fakeGame.Name = "FakeDataModel"
		const bindEnv = (getfenv :: any)(Bind.collection)
		const prevGame = bindEnv.game
		local seenRoot: any = "unset"
		services.CollectionService = {
			CreateCollection = function(_self: any, _query: string, colRoot: any)
				seenRoot = colRoot
				return {
					ForEach = function() end,
					Destroy = function() end,
				}
			end,
		}
		const okRootless, errRootless = pcall(function()
			bindEnv.game = fakeGame
			const col = Flux.collection("Frame.Item")
			col:Destroy()
		end)
		bindEnv.game = prevGame
		services.CollectionService = prevCS
		fakeGame:Destroy()
		if not okRootless then
			error(errRootless, 0)
		end
		expect.eq(seenRoot, fakeGame, "rootless CreateCollection receives game as root")

		-- 2. Single-tag rooted fallback responds to AddTag, RemoveTag, and reparenting in/out of root
		const tagRoot = Instance.new("Folder")
		tagRoot.Parent = workspace
		const outside = Instance.new("Folder")
		outside.Parent = workspace
		const initialIn = Instance.new("Frame")
		initialIn.Parent = tagRoot
		initialIn:AddTag("Hero")
		const initialOut = Instance.new("Frame")
		initialOut.Parent = outside
		initialOut:AddTag("Hero")

		const liveCS = prevCS
		services.CollectionService = {
			GetTagged = function(_self: any, tag: string)
				return liveCS:GetTagged(tag)
			end,
			GetInstanceAddedSignal = function(_self: any, tag: string)
				return liveCS:GetInstanceAddedSignal(tag)
			end,
			GetInstanceRemovedSignal = function(_self: any, tag: string)
				return liveCS:GetInstanceRemovedSignal(tag)
			end,
			HasTag = function(_self: any, inst: Instance, tag: string)
				return liveCS:HasTag(inst, tag)
			end,
		}
		const addedSigBefore = liveCS:GetInstanceAddedSignal("Hero"):connections()
		const removedSigBefore = liveCS:GetInstanceRemovedSignal("Hero"):connections()
		const rootAddedBefore = (tagRoot :: any).DescendantAdded:connections()
		const rootRemovingBefore = (tagRoot :: any).DescendantRemoving:connections()

		const rootedTagCol = Flux.collection(".Hero", tagRoot)
		expect(
			#rootedTagCol:peek() == 1 and rootedTagCol:peek()[1] == initialIn,
			"single-tag rooted fallback seeds only descendants of root"
		)

		-- AddTag on existing descendant inside root adds it; AddTag outside root is ignored
		const insideLate = Instance.new("Frame")
		insideLate.Parent = tagRoot
		const outsideLate = Instance.new("Frame")
		outsideLate.Parent = outside
		outsideLate:AddTag("Hero")
		expect.eq(#rootedTagCol:peek(), 1, "AddTag outside root is ignored")
		insideLate:AddTag("Hero")
		expect(
			#rootedTagCol:peek() == 2 and rootedTagCol:peek()[2] == insideLate,
			"single-tag rooted fallback adds existing descendant on AddTag"
		)

		-- RemoveTag removes it
		initialIn:RemoveTag("Hero")
		expect(
			#rootedTagCol:peek() == 1 and rootedTagCol:peek()[1] == insideLate,
			"single-tag rooted fallback removes descendant on RemoveTag"
		)

		-- Reparenting a pre-tagged instance into root adds it; reparenting container out removes descendants
		const carrier = Instance.new("Folder")
		const preTagged = Instance.new("Frame")
		preTagged:AddTag("Hero")
		preTagged.Parent = carrier
		carrier.Parent = tagRoot
		expect(
			#rootedTagCol:peek() == 2 and rootedTagCol:peek()[2] == preTagged,
			"single-tag rooted fallback adds pre-tagged instance reparented into root"
		)
		carrier.Parent = outside
		expect(
			#rootedTagCol:peek() == 1 and rootedTagCol:peek()[1] == insideLate,
			"single-tag rooted fallback removes tagged descendants reparented out of root"
		)

		rootedTagCol:Destroy()
		expect.eq(
			liveCS:GetInstanceAddedSignal("Hero"):connections(),
			addedSigBefore,
			"destroy cleans tag added listener"
		)
		expect.eq(
			liveCS:GetInstanceRemovedSignal("Hero"):connections(),
			removedSigBefore,
			"destroy cleans tag removed listener"
		)
		expect.eq(
			(tagRoot :: any).DescendantAdded:connections(),
			rootAddedBefore,
			"destroy cleans DescendantAdded listener"
		)
		expect.eq(
			(tagRoot :: any).DescendantRemoving:connections(),
			rootRemovingBefore,
			"destroy cleans DescendantRemoving listener"
		)

		-- 3. Selector rooted QueryDescendants fallback responds to AddTag / RemoveTag on existing descendants
		const qRoot = Instance.new("Folder")
		qRoot.Parent = workspace
		const qFrame = Instance.new("Frame")
		qFrame.Parent = qRoot
		const qOutside = Instance.new("Frame")
		qOutside.Parent = outside
		local queryRuns = 0
		rawset(qRoot :: any, "QueryDescendants", function(self: any, _q: string)
			queryRuns += 1
			const found: { Instance } = {}
			for _, child in self:GetDescendants() do
				if child:IsA("Frame") and child:HasTag("ActiveBtn") then
					table.insert(found, child)
				end
			end
			return found
		end)

		const qTagAddBefore = liveCS:GetInstanceAddedSignal("ActiveBtn"):connections()
		const qTagRemBefore = liveCS:GetInstanceRemovedSignal("ActiveBtn"):connections()
		const selectorCol = Flux.collection("Frame.ActiveBtn", qRoot)
		expect.eq(#selectorCol:peek(), 0, "selector fallback initially excludes untagged descendant")
		expect.eq(queryRuns, 1, "selector fallback runs initial QueryDescendants")

		qOutside:AddTag("ActiveBtn")
		expect.eq(queryRuns, 1, "AddTag outside queryRoot does not trigger QueryDescendants refresh")

		qFrame:AddTag("ActiveBtn")
		expect(
			#selectorCol:peek() == 1 and selectorCol:peek()[1] == qFrame,
			"selector QueryDescendants fallback updates when existing descendant gains tag"
		)
		expect.eq(queryRuns, 2, "AddTag on descendant refreshed QueryDescendants")

		qFrame:RemoveTag("ActiveBtn")
		expect.eq(
			#selectorCol:peek(),
			0,
			"selector QueryDescendants fallback updates when existing descendant loses tag"
		)
		expect.eq(queryRuns, 3, "RemoveTag on descendant refreshed QueryDescendants")

		selectorCol:Destroy()
		expect.eq(
			liveCS:GetInstanceAddedSignal("ActiveBtn"):connections(),
			qTagAddBefore,
			"destroy cleans selector tag added listener"
		)
		expect.eq(
			liveCS:GetInstanceRemovedSignal("ActiveBtn"):connections(),
			qTagRemBefore,
			"destroy cleans selector tag removed listener"
		)

		services.CollectionService = prevCS
		for _, inst in
			{ initialIn, initialOut, insideLate, outsideLate, carrier, tagRoot, qFrame, qOutside, qRoot, outside }
		do
			inst:Destroy()
		end
	end
)

test("portal · cyclic child tables mount without stack overflow and unmount cleanly", function()
	const target = Instance.new("Folder")
	const child = Flux.new("Frame")({ Name = "PortalLeaf" })
	const cyc: any = { child }
	cyc[2] = cyc

	const a: any = {}
	const b: any = {}
	a[1] = b
	b[1] = a
	cyc[3] = a

	const host = Flux.new("Frame")({
		Flux.portal(target, cyc),
	})
	flush()
	expect.eq(child.Parent, target, "cyclic portal child table mounts leaf into target")

	host:Destroy()
	flush()
	expect.eq(child.Parent, nil, "destroying portal host unmounts cyclic portal leaf")
	child:Destroy()
	target:Destroy()
end)

test("Flux(...) · custom :Connect() and :connect() signals work with 1 or 2 arguments", function()
	local cbUpper: ((any) -> ())? = nil
	local discUpper = 0
	const upperSig = {
		Connect = function(_self: any, fn: (any) -> ())
			cbUpper = fn
			return function()
				discUpper += 1
				cbUpper = nil
			end
		end,
	}

	const n1 = Flux(upperSig)
	expect.eq(n1:peek(), nil, "1-arg Flux(customSig) starts nil")
	assert(cbUpper ~= nil, "1-arg Flux(customSig) connects");
	(cbUpper :: any)("hello")
	expect.eq(n1:peek(), "hello", "1-arg Flux(customSig) updates on fire")
	n1:Destroy()
	expect.eq(discUpper, 1, "1-arg Flux(customSig) disconnects on destroy")

	local cbLower: ((any) -> ())? = nil
	local discLower = 0
	const lowerSig = {
		connect = function(_self: any, fn: (any) -> ())
			cbLower = fn
			return function()
				discLower += 1
				cbLower = nil
			end
		end,
	}

	const n2 = Flux(lowerSig, 42)
	expect.eq(n2:peek(), 42, "2-arg Flux(customSig, initial) seeds initial value")
	assert(cbLower ~= nil, "2-arg Flux(customSig, initial) connects");
	(cbLower :: any)(99)
	expect.eq(n2:peek(), 99, "2-arg Flux(customSig, initial) updates on fire")
	n2:Destroy()
	expect.eq(discLower, 1, "2-arg Flux(customSig, initial) disconnects on destroy")
end)

test("bind · abandoned listeners, property claims, and watched parents collect without ephemeron leaks", function()
	const collect = if env.IS_ROBLOX then nil else (_G :: any).collectgarbage
	if type(collect) ~= "function" then
		return
	end
	const weak: { [number]: any } = setmetatable({}, { __mode = "v" }) :: any
	do
		-- Use an isolated sert.env so the shared test harness engine does not retain mock Instances
		const iso = env.sert.env.new({ isClient = true })
		for i = 1, 10 do
			const sig = Flux.signal(i)
			Flux.listen(sig, function() end)
			const f1 = iso.Instance.new("Frame")
			Flux.edit(f1)({ Name = sig })
			const f2 = iso.Instance.new("Frame")
			Flux.edit(f2)({
				Name = function()
					return `fn_{sig()}`
				end,
			})
			const parent = iso.Instance.new("Frame")
			const child = iso.Instance.new("Frame")
			Flux.edit(parent)({ child })
			weak[#weak + 1] = sig
			weak[#weak + 1] = f1
			weak[#weak + 1] = f2
			weak[#weak + 1] = parent
		end
		flush()
	end
	collect("collect")
	collect("collect")
	local retained = 0
	for _ in weak do
		retained += 1
	end
	expect.eq(retained, 0, "abandoned listen/to/toFn/watchedParent entries must be garbage collected")
end)

test("bind · O(1) listener and property-binding teardown preserves FIFO order and handles high fanout", function()
	const sig = Flux.signal("v0")
	const order: { number } = {}
	local unsub2: (() -> ())? = nil
	const unsub1 = Flux.listen(sig, function()
		table.insert(order, 1)
		if unsub2 then
			unsub2()
			unsub2 = nil
		end
	end)
	unsub2 = Flux.listen(sig, function()
		table.insert(order, 2)
	end)
	const unsub3 = Flux.listen(sig, function()
		table.insert(order, 3)
	end)
	sig:set("v1")
	flush()
	expect.eq(#order, 2, "mid-dispatch disconnect skips unsubscribed listener")
	expect.eq(order[1], 1, "first listener runs first")
	expect.eq(order[2], 3, "third listener runs after first in FIFO order")
	unsub1()
	unsub3()

	-- High-fanout listener & Bind.to teardown (exercises linked-list unlink and swap-remove)
	const shared = Flux.signal("a")
	const n = 2000
	const unsubs = table.create(n) :: { () -> () }
	const frames = table.create(n) :: { Instance }
	const scope = Flux.scope(function()
		for i = 1, n do
			unsubs[i] = Flux.listen(shared, function() end)
			frames[i] = Flux.new("Frame")({ Name = shared })
		end
	end)
	shared:set("b")
	flush()
	expect.eq(frames[1].Name, "b", "first bound frame received fanout update")
	expect.eq(frames[n].Name, "b", "last bound frame received fanout update")
	-- Disconnect listeners in forward order (worst case for O(N^2) table.remove)
	for i = 1, n do
		unsubs[i]()
	end
	-- Re-calling disconnect must be idempotent
	unsubs[1]()
	unsubs[n]()
	scope:Destroy()
	shared:set("c")
	flush()
	expect.eq(frames[1].Name, "b", "torn-down bindings ignore subsequent updates")
	shared:Destroy()
	sig:Destroy()
end)

test("bind · Flux.collection stops and disconnects listeners when a non-game root is destroyed", function()
	if env.IS_ROBLOX then
		return
	end
	const services = (env.Compat :: any).services
	const prevCS = services.CollectionService

	-- 1. CreateCollection path: destroying non-game root destroys underlying Collection handle
	local createdDestroyed = 0
	local createdHandle: any = nil
	services.CollectionService = {
		CreateCollection = function(_self: any, _query: string, _root: Instance?)
			const handle: any = {
				ForEach = function() end,
				Destroy = function()
					createdDestroyed += 1
				end,
			}
			createdHandle = handle
			return handle
		end,
	}
	const rootA = Instance.new("Folder")
	const colA = Flux.collection("Frame.RootDestroy", rootA)
	const probeA = Instance.new("Frame")
	createdHandle.OnAdded(probeA)
	expect.eq(#colA(), 1, "collection receives updates while root is alive")
	rootA:Destroy()
	expect.eq(createdDestroyed, 1, "destroying non-game root destroys CreateCollection handle")
	const probeA2 = Instance.new("Frame")
	createdHandle.OnAdded(probeA2)
	expect.eq(#colA(), 1, "post-root-destroy callbacks are ignored")
	colA:Destroy()
	probeA:Destroy()
	probeA2:Destroy()

	-- 2. Single-tag fallback path: destroying non-game root disconnects global CollectionService signals
	local addedConns, removedConns = 0, 0
	const function makeSignal(counter: string)
		return {
			Connect = function(_self: any, _cb: (...any) -> ())
				if counter == "add" then
					addedConns += 1
				else
					removedConns += 1
				end
				local alive = true
				return {
					Disconnect = function()
						if alive then
							alive = false
							if counter == "add" then
								addedConns -= 1
							else
								removedConns -= 1
							end
						end
					end,
				}
			end,
		}
	end
	services.CollectionService = {
		CreateCollection = function()
			error("CreateCollection unsupported", 0)
		end,
		GetTagged = function()
			return {}
		end,
		GetInstanceAddedSignal = function()
			return makeSignal("add")
		end,
		GetInstanceRemovedSignal = function()
			return makeSignal("rem")
		end,
	}
	const rootB = Instance.new("Folder")
	const colB = Flux.collection(".GlobalTag", rootB)
	expect.eq(addedConns, 1, "fallback connects global GetInstanceAddedSignal")
	expect.eq(removedConns, 1, "fallback connects global GetInstanceRemovedSignal")
	rootB:Destroy()
	expect.eq(addedConns, 0, "destroying non-game root disconnects GetInstanceAddedSignal")
	expect.eq(removedConns, 0, "destroying non-game root disconnects GetInstanceRemovedSignal")
	colB:Destroy()

	services.CollectionService = prevCS
end)

test("bind · GC'd weak-ref instances prune Bind.to, Bind.toFn, and Bind.children effects cleanly", function()
	const collect = if env.IS_ROBLOX then nil else (_G :: any).collectgarbage
	if type(collect) ~= "function" then
		return
	end

	-- 1. Bind.to: GC'd instance removes zombie BindEntry and releases signal's bind effect
	const src = Flux.signal(1)
	local compEvals = 0
	const comp = Flux.computed(function()
		compEvals += 1
		return `v{src()}`
	end)
	const weak: { any } = setmetatable({}, { __mode = "v" })
	do
		const iso = env.sert.env.new({ isClient = true })
		const frame = iso.Instance.new("Frame")
		weak[1] = frame
		Flux.edit(frame)({ Name = comp })
		flush()
		expect.eq(frame.Name, "v1", "initial Bind.to write succeeds")
	end
	collect("collect")
	collect("collect")
	expect(weak[1] == nil, "abandoned bound Frame is garbage collected")
	-- First update triggers writeBinds, prunes dead entry, and releases idle bind effect
	src:set(2)
	flush()
	const evalsAfterPrune = compEvals
	-- Second update must NOT re-evaluate comp because bind effect was released
	src:set(3)
	flush()
	expect.eq(compEvals, evalsAfterPrune, "Bind.to releases idle bind effect after pruning GC'd entry")
	comp:Destroy()
	src:Destroy()

	-- 2. Bind.toFn: GC'd instance self-disposes its sync effect
	const fnSrc = Flux.signal(10)
	local fnRuns = 0
	const weakFn: { any } = setmetatable({}, { __mode = "v" })
	do
		const iso = env.sert.env.new({ isClient = true })
		const frame = iso.Instance.new("Frame")
		weakFn[1] = frame
		Flux.edit(frame)({
			Name = function()
				fnRuns += 1
				return `fn{fnSrc()}`
			end,
		})
		flush()
		expect.eq(frame.Name, "fn10", "initial Bind.toFn write succeeds")
	end
	collect("collect")
	collect("collect")
	expect(weakFn[1] == nil, "abandoned Bind.toFn Frame is garbage collected")
	const runsBefore = fnRuns
	fnSrc:set(20)
	flush()
	fnSrc:set(30)
	flush()
	expect.eq(fnRuns, runsBefore, "Bind.toFn self-disposes effect once weak instance ref is nil")
	fnSrc:Destroy()

	-- 3. Bind.children: GC'd parent self-disposes children effect
	const chSrc = Flux.signal(0)
	local chEvals = 0
	const chComp = Flux.computed(function()
		chEvals += 1
		const _ = chSrc()
		return {}
	end)
	const weakCh: { any } = setmetatable({}, { __mode = "v" })
	do
		const iso = env.sert.env.new({ isClient = true })
		const host = iso.Instance.new("Frame")
		weakCh[1] = host
		Flux.edit(host)({ chComp })
		flush()
	end
	collect("collect")
	collect("collect")
	expect(weakCh[1] == nil, "abandoned Bind.children parent is garbage collected")
	-- First update triggers childEff to observe nil weak parent ref and self-dispose
	chSrc:set(1)
	flush()
	const chAfterDispose = chEvals
	-- Second update must NOT re-evaluate chComp because childEff self-disposed
	chSrc:set(2)
	flush()
	expect.eq(chEvals, chAfterDispose, "Bind.children self-disposes effect once weak parent ref is nil")
	chComp:Destroy()
	chSrc:Destroy()
end)

test("bind · forKey flat metadata validates consumer prevId across multi-consumer and skipped generations", function()
	const function childNames(parent: Instance): { string }
		const out = {}
		for _, c in parent:GetChildren() do
			table.insert(out, c.Name)
		end
		table.sort(out)
		return out
	end

	-- 1. Multi-consumer forKey: two computed views sharing one forKey output (pureReorder, append, shrink)
	do
		const items = Flux.signal({ { id = "a" }, { id = "b" }, { id = "c" } })
		const rows = Flux.forKey(items, function(r)
			return r.id
		end, function(idx, item)
			return Flux.new("Frame")({
				Name = Flux.raw(item).id,
				LayoutOrder = idx,
			})
		end)
		const showA = Flux.signal(true)
		const showB = Flux.signal(false)
		const altB = {
			Flux.new("Frame")({ Name = "x", LayoutOrder = 1 }),
			Flux.new("Frame")({ Name = "y", LayoutOrder = 2 }),
			Flux.new("Frame")({ Name = "z", LayoutOrder = 3 }),
		}
		const viewA = Flux.computed(function()
			return if showA() then rows() else nil
		end)
		const viewB = Flux.computed(function()
			return if showB() then rows() else altB
		end)
		const parentA = Flux.new("Frame")({ viewA })
		const parentB = Flux.new("Frame")({ viewB })
		flush()

		expect.eq(table.concat(childNames(parentA), ","), "a,b,c", "parentA initially mounts forKey rows")
		expect.eq(table.concat(childNames(parentB), ","), "x,y,z", "parentB initially mounts same-length pinned altB")

		-- Reorder rows (pureReorder = true) while simultaneously moving rows to parentB (whose data.list is altB!)
		items:set({ { id = "c" }, { id = "b" }, { id = "a" } })
		showA:set(false)
		showB:set(true)
		flush()

		expect.eq(#parentA:GetChildren(), 0, "parentA unparents rows when switched off")
		expect.eq(
			table.concat(childNames(parentB), ","),
			"a,b,c",
			"parentB unparents altB and mounts reordered rows instead of taking bogus pureReorder fast path"
		)
		for _, alt in altB do
			expect(alt.Parent == nil, `altB child {alt.Name} unparented on switch to pureReorder output`)
		end

		-- Consecutive pure reorders, append, and shrink on parentB
		items:set({ { id = "b" }, { id = "a" }, { id = "c" } })
		flush()
		items:set({ { id = "a" }, { id = "c" }, { id = "b" } })
		flush()
		expect.eq(table.concat(childNames(parentB), ","), "a,b,c", "consecutive pure reorders keep all rows parented")

		items:set({ { id = "a" }, { id = "c" }, { id = "b" }, { id = "d" } })
		flush()
		expect.eq(table.concat(childNames(parentB), ","), "a,b,c,d", "append after pure reorder mounts new row")

		items:set({ { id = "a" }, { id = "c" } })
		flush()
		expect.eq(table.concat(childNames(parentB), ","), "a,c", "shrink unparents trailing rows")

		parentA:Destroy()
		parentB:Destroy()
		viewA:Destroy()
		viewB:Destroy()
		rows:Destroy()
		items:Destroy()
		showA:Destroy()
		showB:Destroy()
		for _, alt in altB do
			alt:Destroy()
		end
	end

	-- 2. Skipped-generation pureReorder: consumer holds generation 1 while forKey advances 1 -> 2 (replace) -> 3 (pureReorder)
	do
		const items = Flux.signal({ { id = "a" }, { id = "b" }, { id = "c" } })
		const rows = Flux.forKey(items, function(r)
			return r.id
		end, function(idx, item)
			return Flux.new("Frame")({
				Name = Flux.raw(item).id,
				LayoutOrder = idx,
			})
		end)
		const gate = Flux.signal(true)
		local held: any = nil
		const view = Flux.computed(function()
			if gate() then
				held = rows()
			end
			return held
		end)
		const host = Flux.new("Frame")({ view })
		flush()
		expect.eq(table.concat(childNames(host), ","), "a,b,c", "initial mount commits generation 1")

		-- Pause consumer while forKey advances through a replacement (gen 2) and then a pure reorder (gen 3)
		gate:set(false)
		flush()
		items:set({ { id = "a" }, { id = "d" }, { id = "c" } })
		rows:peek()
		items:set({ { id = "c" }, { id = "d" }, { id = "a" } })
		rows:peek()

		-- Re-open consumer: data.list still has [a, b, c] (gen 1) while flatMeta has pureReorder=true from gen 2!
		gate:set(true)
		flush()
		expect.eq(
			table.concat(childNames(host), ","),
			"a,c,d",
			"skipped-generation pureReorder does not skip unparenting stale b or parenting new d"
		)

		-- 3. Skipped-generation matchedPrefix: consumer holds [c, d, a] while forKey replaces index 1 then appends (matchedPrefix=3)
		gate:set(false)
		flush()
		items:set({ { id = "e" }, { id = "d" }, { id = "a" } })
		rows:peek()
		items:set({ { id = "e" }, { id = "d" }, { id = "a" }, { id = "f" } })
		rows:peek()

		gate:set(true)
		flush()
		expect.eq(
			table.concat(childNames(host), ","),
			"a,d,e,f",
			"skipped-generation matchedPrefix does not skip unparenting stale c or parenting e"
		)

		host:Destroy()
		view:Destroy()
		rows:Destroy()
		items:Destroy()
		gate:Destroy()
	end
end)

test("edit · releases adopted fast property binding after reparenting to another parent or nil", function()
	-- 1. Single-level adoption: child adopted by parent1, reparented to parent2 (with its own clean list), then edited
	const sig1 = Flux.signal("Initial1")
	const parent2Name = Flux.signal("Parent2")
	local child1: TextLabel
	local parent2: Frame
	const s1 = Flux.scope(function()
		child1 = Flux.new("TextLabel")({ Text = sig1 })
		local _parent1 = Flux.new("Frame")({ Name = "Parent1", child1 })
		parent2 = Flux.new("Frame")({ Name = parent2Name })
	end)
	flush()
	expect.eq(child1.Text, "Initial1", "initial bound text applied")

	child1.Parent = parent2
	Flux.edit(child1)({ Text = "Static1" })
	sig1:set("Clobber1")
	flush()
	expect.eq(child1.Text, "Static1", "reparented-to-parent2 child releases original adopted binding")

	-- 2. Reparented to nil before Flux.edit
	const sig2 = Flux.signal("Initial2")
	local child2: TextLabel
	const s2 = Flux.scope(function()
		child2 = Flux.new("TextLabel")({ Text = sig2 })
		local _parent1 = Flux.new("Frame")({ Name = "ParentNil", child2 })
	end)
	flush()
	child2.Parent = nil
	Flux.edit(child2)({ Text = "Static2" })
	sig2:set("Clobber2")
	flush()
	expect.eq(child2.Text, "Static2", "reparented-to-nil child releases original adopted binding")

	-- 3. Multi-level adoption (child -> parent -> grandparent): reparented to nil before Flux.edit
	const sig3 = Flux.signal("Initial3")
	local child3: TextLabel
	const s3 = Flux.scope(function()
		child3 = Flux.new("TextLabel")({ Text = sig3 })
		const mid = Flux.new("Frame")({ Name = "Mid", child3 })
		local _grand = Flux.new("Frame")({ Name = "Grand", mid })
	end)
	flush()
	child3.Parent = nil
	Flux.edit(child3)({ Text = "Static3" })
	sig3:set("Clobber3")
	flush()
	expect.eq(child3.Text, "Static3", "grandparent-adopted child releases binding after reparenting to nil")

	s1:Destroy()
	s2:Destroy()
	s3:Destroy()
	sig1:Destroy()
	sig2:Destroy()
	sig3:Destroy()
	parent2Name:Destroy()
end)

test("bind · read-only producers reject writes and Flux.model rejects read-only/computed nodes", function()
	const box = Flux.new("TextBox")({ Text = "Hello", Parent = workspace })
	box:SetAttribute("Score", 10)
	box:AddTag("Hero")

	local fireCb: ((any) -> ())? = nil
	const customSig = {
		Connect = function(_, cb)
			fireCb = cb
			return {
				Disconnect = function()
					fireCb = nil
				end,
			}
		end,
	}

	const propNode = Flux.property(box, "Text")
	const shorthandNode = Flux(box, "Text")
	const attrNode = Flux.attr(box, "Score")
	const tagNode = Flux.tag(box, "Hero")
	const bridgedNode = Flux.fromSignal(customSig, "init")
	const collNode = Flux.collection(".Hero")
	const compNode = Flux.computed(function()
		return propNode()
	end)

	const readOnlyNodes = {
		property = propNode,
		shorthand = shorthandNode,
		attr = attrNode,
		tag = tagNode,
		fromSignal = bridgedNode,
		collection = collNode,
	}

	for label, node in readOnlyNodes do
		expect(Flux.isNode(node), `{label} is a Flux node`)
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
		expect.throws(function()
			Flux.model(node :: any)
		end, "read%-only", `Flux.model rejects read-only {label} node immediately`)
	end
	expect.throws(function()
		Flux.model(compNode :: any)
	end, "read%-only", "Flux.model rejects computed node immediately")

	-- Producers still track live changes internally
	box.Text = "Updated"
	box:SetAttribute("Score", 42)
	box:RemoveTag("Hero")
	if fireCb then
		fireCb("fired")
	end
	expect.eq(propNode(), "Updated", "Flux.property still updates from Instance")
	expect.eq(shorthandNode(), "Updated", "Flux(inst, prop) still updates from Instance")
	expect.eq(attrNode(), 42, "Flux.attr still updates from Instance")
	expect.eq(tagNode(), false, "Flux.tag still updates from Instance")
	expect.eq(bridgedNode(), "fired", "Flux.fromSignal still updates from signal")

	compNode:Destroy()
	collNode:Destroy()
	bridgedNode:Destroy()
	tagNode:Destroy()
	attrNode:Destroy()
	shorthandNode:Destroy()
	propNode:Destroy()
	box:Destroy()
end)

test(
	"bind · a later edit clears deferred/adopted fast-binds across prop/attr/fn1/fnMulti and Bind.toFn lifecycle",
	function()
		const s1 = Flux.signal("V1")
		const s2 = Flux.signal("W1")

		-- 1. Overwrite bindings on a deferred (not yet flushed) child AND an adopted child via Flux.edit
		const scope = Flux.scope(function()
			const deferredChild = Flux.new("TextLabel")({
				Text = s1,
				Name = function()
					return s1()
				end,
				Flux.attr("A1", s1),
				Flux.attr("FA1", function()
					return s1()
				end),
				Flux.attr("FAM", function()
					return `{s1()}:{s2()}`
				end),
			})
			-- Overwrite BEFORE flushing so the edit clears instClean[child] directly
			Flux.edit(deferredChild)({
				Text = "StaticText",
				Name = "StaticName",
				Flux.attr("A1", "StaticA1"),
				Flux.attr("FA1", "StaticFA1"),
				Flux.attr("FAM", "StaticFAM"),
			})

			-- Child inside parent Frame retains its own instClean entry
			const adoptedChild = Flux.new("TextLabel")({
				Text = s1,
				Name = function()
					return `{s1()}-{s2()}`
				end,
				Flux.attr("AA", s2),
				Flux.attr("FAA", function()
					return s2()
				end),
			})
			const _parent = Flux.new("Frame")({ adoptedChild })
			Flux.edit(adoptedChild)({
				Text = "AdoptedStatic",
				Name = "AdoptedName",
				Flux.attr("AA", "AdoptedAA"),
				Flux.attr("FAA", "AdoptedFAA"),
			})

			s1:set("V2")
			s2:set("W2")
			flush()
			expect.eq(deferredChild.Text, "StaticText", "deferred prop fast-bind released")
			expect.eq(deferredChild.Name, "StaticName", "deferred fn1 prop fast-bind released")
			expect.eq(deferredChild:GetAttribute("A1"), "StaticA1", "deferred attr fast-bind released")
			expect.eq(deferredChild:GetAttribute("FA1"), "StaticFA1", "deferred fn1 attr fast-bind released")
			expect.eq(deferredChild:GetAttribute("FAM"), "StaticFAM", "deferred fnMulti attr fast-bind released")

			expect.eq(adoptedChild.Text, "AdoptedStatic", "adopted prop fast-bind released")
			expect.eq(adoptedChild.Name, "AdoptedName", "adopted fnMulti prop fast-bind released")
			expect.eq(adoptedChild:GetAttribute("AA"), "AdoptedAA", "adopted attr fast-bind released")
			expect.eq(adoptedChild:GetAttribute("FAA"), "AdoptedFAA", "adopted fn1 attr fast-bind released")
		end)
		scope:Destroy()

		-- 2. Bind.toFn direct lifecycle: static fn returns callable NOOP, throwing fn clears claim, unbind stops updates, replacement wins
		const lbl = Instance.new("TextLabel")
		const noopUnbind = Bind.toFn(function()
			return "StaticFn"
		end, lbl, "Text", false)
		expect.eq(lbl.Text, "StaticFn", "Bind.toFn static fn applies initial value")
		expect(type(noopUnbind) == "function", "Bind.toFn static fn returns callable NOOP")
		noopUnbind()

		expectError(function()
			Bind.toFn(function()
				error("toFn boom")
			end, lbl, "Text", false)
		end, "toFn boom", "Bind.toFn propagates error and clears pending claim")

		const unbind1 = Bind.toFn(function()
			return s1()
		end, lbl, "Text", false)
		expect.eq(lbl.Text, "V2", "Bind.toFn reactive fn applies initial value")
		s1:set("V3")
		flush()
		expect.eq(lbl.Text, "V3", "Bind.toFn reactive fn updates")
		unbind1()
		s1:set("V4")
		flush()
		expect.eq(lbl.Text, "V3", "Bind.toFn unbind stops further updates")

		-- Re-entrant claim replacement during Bind.toFn initial eval
		local innerUnbind: (() -> ())? = nil
		const outerUnbind = Bind.toFn(function()
			if innerUnbind == nil then
				innerUnbind = Bind.toFn(function()
					return "InnerWins"
				end, lbl, "Name", false)
			end
			return s1()
		end, lbl, "Name", false)
		expect.eq(lbl.Name, "InnerWins", "re-entrant Bind.toFn replacement wins claim")
		outerUnbind()
		if innerUnbind ~= nil then
			innerUnbind()
		end

		-- 3. Bind.to promotion of existing fast-binds on a signal (exercises takeFastBinds!)
		const promoSig = Flux.signal("P1")
		const promoLbl1 = Flux.new("TextLabel")({ Text = promoSig, Flux.attr("PA", promoSig) })
		const promoLbl2 = Instance.new("TextLabel")
		const normalEff = Flux.effect(function()
			const _ = promoSig()
		end)
		-- Adding a Bind.to on promoSig promotes existing fast-binds cleanly
		const unbindPromo = Bind.to(promoSig, promoLbl2, "Text", false)
		promoSig:set("P2")
		flush()
		expect.eq(promoLbl1.Text, "P2", "promoted fast-bind prop still updates")
		expect.eq(promoLbl1:GetAttribute("PA"), "P2", "promoted fast-bind attr still updates")
		expect.eq(promoLbl2.Text, "P2", "Bind.to target updates")
		unbindPromo()
		normalEff:Destroy()
		promoLbl1:Destroy()
		promoLbl2:Destroy()
		promoSig:Destroy()

		-- 4. applyChildren with mixed table (non-flat: extra non-numeric key or nested table)
		const host = Instance.new("Frame")
		const k1 = Instance.new("Frame")
		const k2 = Instance.new("Frame")
		const kidsSig = Flux.signal({ k1, extra = k2 } :: any)
		const unbindKids = Bind.children(kidsSig, host)
		flush()
		expect(k1.Parent == host and k2.Parent == host, "applyChildren mounts mixed array+dict table")
		kidsSig:set({ k2 })
		flush()
		expect(k1.Parent == nil and k2.Parent == host, "applyChildren unmounts removed child on switch to flat")
		unbindKids()
		k1:Destroy()
		k2:Destroy()
		host:Destroy()
		kidsSig:Destroy()

		lbl:Destroy()
		s1:Destroy()
		s2:Destroy()
	end
)

test("model(get, set) & createSignal/createMemo direct bindings via edit/new", function()
	expectError(function()
		Flux.model(function()
			return 1
		end, function() end)
	end, "Flux.model(get, set) expects a writable Flux.createSignal")

	-- Direct createSignal & createMemo binding via Flux.edit and Flux.attr
	const title, setTitle = Flux.createSignal("Alpha")
	const upper = Flux.createMemo(function()
		return string.upper(title())
	end)
	const countSig = Flux.signal(1)
	const label = Instance.new("TextLabel")

	const sc = Flux.scope(function()
		Flux.edit(label)({
			Text = upper,
			LayoutOrder = countSig,
			Flux.attr("RawTitle", title),
		})
	end)
	expect.eq(label.Text, "ALPHA", "Flux.edit writes initial createMemo value immediately")
	expect.eq(label:GetAttribute("RawTitle"), "Alpha", "Flux.attr writes initial createSignal value")
	expect.eq(label.LayoutOrder, 1, "Flux.edit writes initial signal node value")

	setTitle("Beta")
	countSig:set(5)
	flush()
	expect.eq(label.Text, "BETA", "createMemo prop binding updates on flush")
	expect.eq(label:GetAttribute("RawTitle"), "Beta", "createSignal attr binding updates on flush")
	expect.eq(label.LayoutOrder, 5, "Node prop binding updates on flush")

	-- Overwriting an existing binding via Flux.edit releases the previous binding
	const other, setOther = Flux.createSignal("Gamma")
	Flux.edit(label)({ Text = other })
	expect.eq(label.Text, "Gamma")
	setTitle("Ignored")
	flush()
	expect.eq(label.Text, "Gamma", "overwritten binding no longer reacts to old source")
	setOther("Delta")
	flush()
	expect.eq(label.Text, "Delta")
	Flux.edit(label)({ Text = "DeltaStatic" })
	setOther("AfterOverwrite")
	flush()
	expect.eq(label.Text, "DeltaStatic", "static overwrite detaches binding")

	-- Scope teardown cleans up bindings without destroying borrowed instance
	sc:Destroy()
	setTitle("AfterScope")
	countSig:set(99)
	flush()
	expect.eq(label:GetAttribute("RawTitle"), "Ignored", "scope destroy detaches borrowed Flux.attr")
	expect.eq(label.LayoutOrder, 5, "scope destroy detaches borrowed Flux.edit binding")

	-- Unowned Flux.edit cleans up on instance.Destroying
	const tempLbl = Instance.new("TextLabel")
	const g, setG = Flux.createSignal("Start")
	Flux.edit(tempLbl)({ Text = g })
	expect.eq(tempLbl.Text, "Start")
	setG("Next")
	flush()
	expect.eq(tempLbl.Text, "Next")
	tempLbl:Destroy()
	setG("Gone")
	flush()

	-- 2-arg Flux.model(get, set) works with TextBox, custom setter, and Flux.modelNode
	const tb = Instance.new("TextBox")
	const text, setText = Flux.createSignal("hello")
	const m = Flux.model(text, setText)
	expect(Flux.isModel(m), "2-arg Flux.model produces a valid Model")
	expect(Flux.modelNode(m) ~= nil, "Flux.modelNode unwraps createSignal model")
	const mScope = Flux.scope(function()
		Flux.edit(tb)({ Text = m })
	end)
	expect.eq(tb.Text, "hello")
	tb.Text = "typed"
	expect.eq(text(), "typed", "instance change writes back to createSignal")
	setText("pushed")
	flush()
	expect.eq(tb.Text, "pushed", "createSignal write updates bound instance")
	mScope:Destroy()

	-- Custom setter on Flux.model(get, customSet)
	const rawName, setRawName = Flux.createSignal("ok")
	const tb2 = Instance.new("TextBox")
	const m2Scope = Flux.scope(function()
		Flux.edit(tb2)({
			Text = Flux.model(rawName, function(v: string)
				setRawName(string.upper(v))
			end),
		})
	end)
	tb2.Text = "abc"
	expect.eq(rawName(), "ABC", "custom setter transforms writeback from instance")
	m2Scope:Destroy()

	label:Destroy()
	tb:Destroy()
	tb2:Destroy()
	countSig:Destroy()
end)

test("bind · canFastBind & bindPropFn tear down upstream observer hooks immediately on Instance:Destroy()", function()
	local obsCount, unobsCount = 0, 0
	const src = Flux.signal(1)
	src:onObserved(function()
		obsCount += 1
	end)
	src:onUnobserved(function()
		unobsCount += 1
	end)
	const derived = Flux.computed(function()
		return src() * 2
	end)
	const memo = Flux.createMemo(function()
		return src() * 3
	end)

	-- 1. Scoped Flux.new direct Computed bind (e.g. Flux.Responsive.scale) destroys subscription on early Inst:Destroy()
	const s1, ui1 = Flux.scope(function()
		return Flux.new("UIScale")({ Scale = derived })
	end)
	flush()
	expect.eq(ui1.Scale, 2, "scoped Computed bind applies initial value")
	expect.eq(obsCount, 1, "scoped Computed bind activates upstream onObserved")
	expect.eq(unobsCount, 0, "upstream remains observed while UIScale is alive")
	ui1:Destroy()
	expect.eq(unobsCount, 1, "early UIScale:Destroy() disconnects upstream hook before scope ends")
	s1:Destroy()

	-- 2. Unscoped Flux.new direct Computed bind
	const ui2 = Flux.new("UIScale")({ Scale = derived })
	flush()
	expect.eq(obsCount, 2, "unscoped Computed bind activates upstream onObserved")
	ui2:Destroy()
	expect.eq(unobsCount, 2, "unscoped UIScale:Destroy() fires upstream onUnobserved immediately")

	-- 3. Scoped Flux.new attribute Computed bind (applyVal -> bindToNew)
	const s3, f3 = Flux.scope(function()
		return Flux.new("Frame")({ Flux.attr("Scaled", derived) })
	end)
	flush()
	expect.eq(f3:GetAttribute("Scaled"), 2, "attr Computed bind applies initial value")
	expect.eq(obsCount, 3, "attr Computed bind activates upstream onObserved")
	f3:Destroy()
	expect.eq(unobsCount, 3, "early Frame:Destroy() disconnects attr Computed upstream hook")
	s3:Destroy()

	-- 4. Sibling: scoped Flux.new direct createMemo getter bind (applyDynProp / bindPropFn)
	const s4, ui4 = Flux.scope(function()
		return Flux.new("UIScale")({ Scale = memo })
	end)
	flush()
	expect.eq(ui4.Scale, 3, "createMemo bind applies initial value")
	expect.eq(obsCount, 4, "createMemo bind activates upstream onObserved")
	ui4:Destroy()
	expect.eq(unobsCount, 4, "early UIScale:Destroy() disconnects createMemo upstream hook")
	s4:Destroy()

	derived:Destroy()
	src:Destroy()
end)

test(
	"bind · applyChildren flat-array fast path rejects sparse, zero, negative, and fractional numeric keys",
	function()
		const parent = Instance.new("Folder")
		const c0 = Instance.new("Frame")
		c0.Name = "C0"
		const c1 = Instance.new("Frame")
		c1.Name = "C1"
		const c2 = Instance.new("Frame")
		c2.Name = "C2"
		const c3 = Instance.new("Frame")
		c3.Name = "C3"
		const cFrac = Instance.new("Frame")
		cFrac.Name = "CFrac"

		const kids = Flux.signal({} :: any)
		const stop = Flux.edit(parent)({ kids })

		-- Case A: key 0 + hole at index 2 where #t == 3 and total key count == 3
		const zeroHole: any = { c1, c2, c3 }
		zeroHole[2] = nil
		zeroHole[0] = c0
		kids:set(zeroHole)
		flush()
		expect(
			c0.Parent == parent and c1.Parent == parent and c3.Parent == parent,
			"zero-key sparse table mounts all instances"
		)
		expect(c2.Parent == nil, "removed hole instance stays unparented")

		-- Case B: fractional key 1.5 + hole at index 2 where #t == 3 and total key count == 3
		const fracHole: any = { c1, c2, c3 }
		fracHole[2] = nil
		fracHole[1.5] = cFrac
		kids:set(fracHole)
		flush()
		expect(
			c1.Parent == parent and c3.Parent == parent and cFrac.Parent == parent,
			"fractional-key sparse table falls back to collectChildren and mounts all instances"
		)
		expect(c0.Parent == nil, "previous child detached on update")

		-- Case C: negative key + out-of-range key > #t
		const negSparse: any = { c1, c2, c3 }
		negSparse[2] = nil
		negSparse[-1] = c0
		kids:set(negSparse)
		flush()
		expect(
			c0.Parent == parent and c1.Parent == parent and c3.Parent == parent,
			"negative-key sparse table mounts all instances"
		)

		const _ = stop
		kids:Destroy()
		parent:Destroy()
		c0:Destroy()
		c1:Destroy()
		c2:Destroy()
		c3:Destroy()
		cFrac:Destroy()
	end
)

test(
	"bind · Flux.collection falls back when a collection refuses its callbacks, and warns once per bad query",
	function()
		if env.IS_ROBLOX then
			return
		end
		const services = (env.Compat :: any).services
		const prevCS = services.CollectionService
		const ok, testErr = pcall(function()
			-- 1. A handle that refuses OnAdded/OnRemoved is destroyed, and QueryDescendants takes over
			local failedHandleDestroyed = 0
			const fbRoot = Instance.new("Folder")
			const btn = Instance.new("TextButton")
			btn.Parent = fbRoot
			services.CollectionService = {
				CreateCollection = function()
					return table.freeze({
						Destroy = function()
							failedHandleDestroyed += 1
						end,
					})
				end,
			}
			const fbCol = Flux.collection("TextButton", fbRoot)
			expect.eq(failedHandleDestroyed, 1, "failed Beta CreateCollection handle is destroyed before fallback")
			expect(
				#fbCol() == 1 and fbCol()[1] == btn,
				"fallback QueryDescendants runs when Beta CreateCollection wiring fails"
			)
			fbCol:Destroy()

			-- 2. A single-tag query falls back to the tag signals instead
			local tagHandleDestroyed = 0
			const taggedInst = Instance.new("Frame")
			const tagSignal = {
				Connect = function(): any
					return { Disconnect = function() end }
				end,
			}
			services.CollectionService = {
				CreateCollection = function()
					return table.freeze({
						Destroy = function()
							tagHandleDestroyed += 1
						end,
					})
				end,
				GetTagged = function(_self: any, tag: string)
					return if tag == "BetaFallback" then { taggedInst } else {}
				end,
				GetInstanceAddedSignal = function()
					return tagSignal
				end,
				GetInstanceRemovedSignal = function()
					return tagSignal
				end,
			}
			const tagCol = Flux.collection(".BetaFallback", nil)
			expect.eq(tagHandleDestroyed, 1, "a handle that refuses its callbacks is destroyed")
			expect(#tagCol() == 1 and tagCol()[1] == taggedInst, "falls back to GetTagged")
			tagCol:Destroy()

			-- 3. QueryDescendants throwing an actual query error warns ONCE per collection across refreshes
			const badRoot = Instance.new("Folder")
			const badChild = Instance.new("Frame")
			const rawBadRoot: any = badRoot
			const origQD = rawget(rawBadRoot, "QueryDescendants")
			rawset(rawBadRoot, "QueryDescendants", function()
				error("invalid selector syntax", 0)
			end)
			services.CollectionService = {
				CreateCollection = function()
					error("CreateCollection unsupported", 0)
				end,
			}
			local badCol: any = nil
			const warned = env.warnings(function()
				badCol = Flux.collection(">>bad", badRoot)
				badChild.Parent = badRoot
			end)
			expect.eq(#warned, 1, "QueryDescendants error warns exactly once per collection across refreshes")
			expect(
				string.find(warned[1], 'QueryDescendants error for ">>bad"', 1, true) ~= nil
					and string.find(warned[1], "invalid selector syntax", 1, true) ~= nil,
				`QueryDescendants warning includes query and error: {warned[1]}`
			)
			badCol:Destroy()
			rawset(rawBadRoot, "QueryDescendants", origQD)

			btn:Destroy()
			fbRoot:Destroy()
			taggedInst:Destroy()
			badChild:Destroy()
			badRoot:Destroy()
		end)
		services.CollectionService = prevCS
		if not ok then
			error(testErr, 0)
		end
	end
)

test("listen · callbacks see the context that was provided where they were added", function()
	const theme = Flux.context("none")
	const volume = Flux.signal(0)
	const seen: { string } = {}
	const scope = Flux.scope(function()
		theme:provide("dark", function()
			Flux.listen(volume, function(value: number)
				table.insert(seen, `{value} {theme:get()}`)
			end)
		end)
		Flux.listen(volume, function(value: number)
			table.insert(seen, `{value} {theme:get()}`)
		end)
	end)
	flush()
	volume:set(1)
	flush()
	expect.eq(table.concat(seen, ", "), "1 dark, 1 none")
	scope:Destroy()
end)

test("bind · a child listed twice stays when one of its places is removed", function()
	const function pinned(name: string, order: number): any
		return Flux.new "Frame" { Name = name, LayoutOrder = order }
	end
	const a, b, c = pinned("a", 1), pinned("b", 2), pinned("c", 3)
	const list = Flux.signal({ a, b, a, c } :: { any })
	const holder = Flux.new "Frame" { list }
	flush()
	expect(a.Parent == holder and b.Parent == holder and c.Parent == holder, "all are mounted")
	list:set({ a, b, c })
	flush()
	expect(a.Parent == holder, "the first place still holds it")
	list:set({ b, c })
	flush()
	expect(a.Parent == nil and b.Parent == holder and c.Parent == holder, "removing its last place unmounts it")
	for _, inst in { holder, a, b, c } do
		inst:Destroy()
	end
end)

test("edit · a property getter keeps a change made while its first value is written", function()
	for _, isEdit in { false, true } do
		const get, set = Flux.createSignal("first")
		const label = Instance.new("TextLabel")
		const connection = label:GetPropertyChangedSignal("Text"):Connect(function()
			if label.Text == "first" then
				set("second")
			end
		end)
		Flux.edit(label) { Text = if isEdit
			then get
			else function()
				return get()
			end }
		flush()
		expect.eq(label.Text, "second")
		connection:Disconnect()
		label:Destroy()
	end
end)

test("bind · a child can move between lists under one parent in one flush", function()
	const function trial(seed: number)
		const rng = Random.new(seed)
		const parent = Instance.new("Folder")
		const children, lists, contents = {}, {}, {}
		for i = 1, 6 do
			children[i] = Instance.new("Frame")
			children[i].Name = tostring(i)
		end
		for i = 1, 3 do
			lists[i], contents[i] = Flux.signal({}), {}
		end
		const scope = Flux.scope(function()
			Flux.edit(parent) { lists[1], lists[2], lists[3] }
		end)
		for step = 1, 12 do
			const next: { { Instance } } = { {}, {}, {} }
			const placed = {}
			for _, child in children do
				const list = rng:NextInteger(1, 4)
				if list <= 3 then
					table.insert(next[list], child)
					placed[child] = true
				end
			end
			const first = rng:NextInteger(0, 2)
			for i = 1, 3 do
				const list = (i + first) % 3 + 1
				lists[list]:set(next[list])
			end
			flush()
			for _, child in children do
				expect(
					(child.Parent == parent) == (placed[child] == true),
					`seed {seed}, step {step}: child {child.Name}`
				)
			end
		end
		scope:Destroy()
		expect.eq(#parent:GetChildren(), 0, `seed {seed}: nothing is left behind`)
	end
	for seed = 1, 60 do
		trial(seed)
	end
end)

test("bind · a list with fixed orders recovers after a child it couldn't parent", function()
	const function pinned(name: string): Frame
		return Flux.new "Frame" { Name = name, LayoutOrder = 5 }
	end
	const a, b, c, d, e, above = pinned("a"), pinned("b"), pinned("c"), pinned("d"), pinned("e"), pinned("above")
	const parent = Instance.new("Frame")
	parent.Parent = above
	const list = Flux.signal({ a, b, c })
	const scope = Flux.scope(function()
		Flux.edit(parent) { list }
	end)
	flush()
	const warnings = env.warnings(function()
		list:set({ d, above, e }) -- a parent can't go inside its own child
		flush()
	end)
	expect.eq(#warnings, 1, "the failure is reported")
	list:set({ d, e, c })
	flush()
	for _, child in { d, e, c } do
		expect.eq(child.Parent, parent, `{child.Name} is parented`)
	end
	scope:Destroy()
end)

test("children · a list whose children set their own LayoutOrder puts back one that was moved out", function()
	const function item(order: number): any
		return Flux.new "Frame" { LayoutOrder = order }
	end
	const x, y, z, other = item(1), item(2), item(3), item(4)
	const first, second = Flux.signal({ x, y } :: any), Flux.signal({ other } :: any)
	const parent = Flux.new "Frame" { first, second }
	flush()
	x.Parent = Flux.new "Frame" {}
	-- Both lists share a parent, so an update of one must not hide the loss from the other.
	second:set({})
	flush()
	first:set({ x, y, z })
	flush()
	expect(x.Parent == parent, "the kept child is back")
	expect.eq(#parent:GetChildren(), 3)
end)

test("bind · a property function that destroys its instance or scope still runs to its end", function()
	for _, route in { "instance", "scope" } do
		for before = 1, 3 do
			for after = 1, 3 do
				for _, hooked in { false, true } do
					const sources = {}
					for i = 1, 6 do
						sources[i] = Flux.signal(i)
						if hooked then
							sources[i]:onUnobserved(function() end)
						end
					end
					local stopping, finished, sum = false, 0, 0
					local frame: any
					local scope: any
					const function build()
						frame = Flux.new("Frame")({
							LayoutOrder = function()
								for i = 1, before do
									sources[i]()
								end
								if stopping then
									if route == "instance" then
										frame:Destroy()
									else
										scope:Destroy()
									end
									for i = before + 1, before + after do
										sum += sources[i]()
									end
									finished += 1
								end
								return 0
							end,
						})
					end
					if route == "instance" then
						build()
					else
						scope = Flux.scope(build)
					end
					flush()
					stopping = true
					const warnings = env.warnings(function()
						sources[1]:set(0)
						flush()
					end)
					const name = `{route}, {before} + {after} reads, hooks = {hooked}`
					expect.eq(warnings, {}, name)
					expect.eq({ finished, sum }, { 1, after * before + after * (after + 1) / 2 }, name)
					for i, source in sources do
						expect(rawget(source, 1)[4] == false, `{name}: source {i} has no observer`)
						source:set(-1)
					end
					flush()
					expect.eq(finished, 1, `{name}: it never runs again`)
					frame:Destroy()
				end
			end
		end
	end
end)

test("bind · selfRemoved isolation, late/reactive UILayout promotion, and ordered-to-unordered rebind", function()
	-- 1. Stale selfRemoved from no-layout drop, dirty drop, or unbind never swallows a future external removal.
	const a = Flux.new("Frame")({ Name = "A", LayoutOrder = 0 })
	const b = Flux.new("Frame")({ Name = "B", LayoutOrder = 0 })
	const listNoLayout = Flux.signal({ a })
	const hostNoLayout = Flux.new("Frame")({ listNoLayout })
	flush()
	listNoLayout:set({})
	flush()

	const listLayout = Flux.signal({ a })
	const hostLayout = Flux.new("Frame")({ Flux.list(), listLayout })
	flush()
	expect.eq(a.Parent, hostLayout)
	a.Parent = nil
	listLayout:set({ a, b })
	flush()
	expect.eq(a.Parent, hostLayout, "external removal is detected after earlier no-layout drop")

	-- Unbind via cleanupChildrenBind also leaves no stale selfRemoved entry.
	const hostLayout2 = Flux.new("Frame")({ Flux.list() })
	const list3 = Flux.signal({ a })
	const unbind3 = Bind.children(list3, hostLayout2)
	flush()
	unbind3()
	const list4 = Flux.signal({ a })
	const hostLayout3 = Flux.new("Frame")({ Flux.list(), list4 })
	flush()
	a.Parent = nil
	list4:set({ a, b })
	flush()
	expect.eq(a.Parent, hostLayout3, "external removal is detected after cleanupChildrenBind")
	hostLayout3:Destroy()
	hostLayout2:Destroy()
	hostLayout:Destroy()
	hostNoLayout:Destroy()
	a:Destroy()
	b:Destroy()

	-- 2. Late UILayout via Flux.edit promotes noOrder binds without double-counting into staticOrder.
	const pA, pB, pC = Flux.new("Frame")({}), Flux.new("Frame")({}), Flux.new("Frame")({})
	const footer = Flux.new("Frame")({})
	const dynList = Flux.signal({ pA, pB })
	const lateHost = Flux.new("Frame")({ dynList, footer })
	flush()
	Flux.edit(lateHost)({ Flux.list() })
	expect.eq({ pA.LayoutOrder, pB.LayoutOrder, footer.LayoutOrder }, { 1, 2, 3 })
	dynList:set({ pA, pB, pC })
	flush()
	expect.eq(
		{ pA.LayoutOrder, pB.LayoutOrder, pC.LayoutOrder, footer.LayoutOrder },
		{ 1, 2, 3, 4 },
		"growing promoted dynamic list shifts trailing static sibling cleanly"
	)
	lateHost:Destroy()
	pA:Destroy()
	pB:Destroy()
	pC:Destroy()
	footer:Destroy()

	-- 3. Late UILayout via raw Instance.new and Flux.edit still updates forValue reorder (no fake allPinned).
	const items = Flux.signal({ "A", "B" })
	const labels: { [string]: any } = {}
	const rawHost = Flux.new("Frame")({
		Flux.forValue(items, function(_i, v)
			const l = Flux.new("TextLabel")({ Name = v, Text = v })
			labels[v] = l
			return l
		end),
	})
	flush()
	const rawLayout = Instance.new("UIListLayout")
	rawLayout.Parent = rawHost
	items:set({ "B", "A" })
	flush()
	expect.eq({ labels.B.LayoutOrder, labels.A.LayoutOrder }, { 1, 2 }, "raw late UILayout reorders forValue")
	rawHost:Destroy()

	-- 4. Same-parent Bind.children rebind from ordered to unordered cleans up parentSlots.
	const rebindHost = Instance.new("Frame")
	const r1, r2, trailing = Instance.new("Frame"), Instance.new("Frame"), Instance.new("Frame")
	const rList = Flux.signal({ r1, r2 })
	const d1 = Bind.children(rList, rebindHost, 10)
	flush()
	const d2 = Bind.children(rList, rebindHost, nil)
	flush()
	Flux.edit(rebindHost)({ trailing })
	rList:set({ r1 })
	flush()
	expect.eq(trailing.LayoutOrder, 0, "unordered rebind removes dangling ordered slot")
	d2()
	d1()
	rebindHost:Destroy()
	r1:Destroy()
	r2:Destroy()
	trailing:Destroy()

	-- 5. Reactive UILayout mounted via Flux.show enables auto-LayoutOrder for siblings and co-mounted items.
	const showLayout = Flux.signal(true)
	const sA, sB = Flux.new("Frame")({}), Flux.new("Frame")({})
	const reactHost = Flux.new("Frame")({
		sA,
		sB,
		Flux.show(showLayout, function()
			return Flux.list()
		end),
	})
	flush()
	expect.eq({ sA.LayoutOrder, sB.LayoutOrder }, { 1, 2 }, "reactive Flux.show UILayout numbers existing siblings")
	reactHost:Destroy()

	const showBundle = Flux.signal(false)
	const b1, b2 = Flux.new("Frame")({}), Flux.new("Frame")({})
	const bundleHost = Flux.new("Frame")({
		Flux.show(showBundle, function()
			return { Flux.list(), b1, b2 }
		end),
	})
	flush()
	showBundle:set(true)
	flush()
	expect.eq({ b1.LayoutOrder, b2.LayoutOrder }, { 1, 2 }, "co-mounted reactive UILayout numbers sibling array items")
	bundleHost:Destroy()
	b1:Destroy()
	b2:Destroy()
end)

test("collectChildren · inline portal arrays, nested portals, and cyclic tables", function()
	const host = Instance.new("Frame")
	const target = Instance.new("Frame")
	const p1Child, p2Child, p3Child = Instance.new("TextLabel"), Instance.new("TextLabel"), Instance.new("TextLabel")
	const directInst = Instance.new("Frame")
	const p1 = Flux.portal(target, p1Child)
	const p2 = Flux.portal(target, p2Child)
	const p3 = Flux.portal(target, p3Child)
	const src = Flux.signal({ p1, p2 } :: any)
	const stop = Bind.children(src, host)
	flush()
	expect(p1Child.Parent == target and p2Child.Parent == target, "flat portal array mounts both portals")

	-- Reorder flat portal array without tearing down mounted portals.
	src:set({ p2, p1 })
	flush()
	expect(p1Child.Parent == target and p2Child.Parent == target, "reordered flat portal array keeps both mounted")

	-- Nested portal array + direct instance + self-referencing cyclic table.
	const cyclic: { any } = { directInst, { p1, p3 } }
	cyclic[3] = cyclic
	src:set(cyclic)
	flush()
	expect(directInst.Parent == host, "direct instance inside cyclic table mounts to host")
	expect(
		p1Child.Parent == target and p3Child.Parent == target and p2Child.Parent == nil,
		"nested portals mount and dropped portal unmounts cleanly"
	)

	-- Clear everything.
	src:set({})
	flush()
	expect(
		directInst.Parent == nil and p1Child.Parent == nil and p3Child.Parent == nil,
		"clearing unmounts direct instance and all portals"
	)

	stop()
	src:Destroy()
	p1Child:Destroy()
	p2Child:Destroy()
	p3Child:Destroy()
	directInst:Destroy()
	target:Destroy()
	host:Destroy()
end)
