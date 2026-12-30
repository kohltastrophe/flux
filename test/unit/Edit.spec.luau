--!nonstrict
const env = if game
	then require(game:GetService("ReplicatedStorage"):WaitForChild("Flux.lib"):WaitForChild("env")) :: any
	else require("../lib/env") :: any

const Flux = env.Flux
const sert = env.sert
const test = sert.test
const expect = sert
const flush = Flux.flush
const settle = env.settle
const Instance = env.Instance
const workspace = env.workspace
const Find = Flux.Find
const expectError = sert.throws

const function tagsOf(instance: Instance): string
	const tags = instance:GetTags()
	table.sort(tags)
	return table.concat(tags, ",")
end

test("new · rejects a non-string className", function()
	expectError(function()
		Flux.new(123 :: any)
	end, "Flux.new expects a class name string, got number")
end)

test("edit · Flux.tag takes a string, an array, a node, a function or a mixed array; reactive tags swap", function()
	const status, alive = Flux.signal("Idle"), Flux.signal(true)
	const cases = {
		{ "Enemy", "Enemy", "Enemy" },
		{ { "Enemy", "Boss" }, "Boss,Enemy", "Boss,Enemy" },
		{ status, "Idle", "Running" },
		{
			function()
				return if alive() then "Alive" else "Dead"
			end,
			"Alive",
			"Dead",
		},
		{ { "Enemy", status }, "Enemy,Idle", "Enemy,Running" },
	}
	const frames = {}
	const s = Flux.scope(function()
		for i, case in cases do
			frames[i] = Instance.new("Frame")
			Flux.edit(frames[i])({ Flux.tag(case[1]) })
		end
	end)
	flush()
	for i, case in cases do
		expect.eq(tagsOf(frames[i]), case[2], `case {i} applied`)
	end
	status:set("Running")
	alive:set(false)
	flush()
	for i, case in cases do
		expect.eq(tagsOf(frames[i]), case[3], `case {i} after its nodes changed`)
	end
	s:Destroy()
	status:set("Done")
	flush()
	expect.eq(tagsOf(frames[3]), "Running", "the scope's Destroy ends the binding, leaving the last tag in place")
	for _, frame in frames do
		frame:Destroy()
	end
end)

test("edit · a Flux.tag node diffs its table or string value, keeping tags a static sibling declares", function()
	const frame = Instance.new("Frame")
	const tags = Flux.signal({ "A", "B" } :: any)
	const s = Flux.scope(function()
		Flux.edit(frame)({ Flux.tag({ "S", tags }) })
	end)
	flush()
	expect.eq(tagsOf(frame), "A,B,S")
	for _, step in
		{ { { "B", "C" }, "B,C,S" }, { "B", "B,S" }, { { "B", "D" }, "B,D,S" }, { "S", "S" }, { "E", "E,S" } }
	do
		tags:set(step[1])
		flush()
		expect.eq(
			tagsOf(frame),
			step[2],
			`after {if type(step[1]) == "table" then table.concat(step[1], "+") else step[1]}`
		)
	end
	s:Destroy()
	frame:Destroy()
end)

test("edit · a Flux.tag node bound without an owner stops when the instance is destroyed", function()
	const frame = Instance.new("Frame")
	const status = Flux.signal("Idle")
	Flux.edit(frame)({ Flux.tag(status) })
	status:set("Running")
	flush()
	expect.eq(tagsOf(frame), "Running", "the node's tag swaps on the flush")
	frame:Destroy()
	settle()
	status:set("Done")
	flush()
	expect.eq(tagsOf(frame), "Running", "the binding ends with the instance")
end)

test("edit · single-arg Flux.tag shares override and claim semantics with named tags", function()
	const f1 = Flux.new("Frame")({ Flux.tag("Active"), Flux.tag("Active", false) })
	expect.eq(f1:HasTag("Active"), false, "later Flux.tag(name, false) overrides earlier single-arg Flux.tag(name)")

	const f2 = Flux.new("Frame")({ { Flux.tag("Active") }, { Flux.tag("Active", false) } })
	expect.eq(
		f2:HasTag("Active"),
		false,
		"later nested Flux.tag(name, false) overrides earlier nested single-arg Flux.tag(name)"
	)

	const f3 = Flux.new("Frame")({ Flux.tag("Active"), Flux.tag("Active", Flux.signal(false)) })
	expect.eq(
		f3:HasTag("Active"),
		false,
		"later reactive Flux.tag(name, signal(false)) overrides earlier single-arg Flux.tag(name)"
	)

	const f4 = Flux.new("Frame")({ Flux.tag("Active") })
	expect.eq(f4:HasTag("Active"), true, "single-arg Flux.tag(name) applies tag")
	Flux.edit(f4)({ Flux.tag("Active", false) })
	expect.eq(
		f4:HasTag("Active"),
		false,
		"subsequent Flux.edit with Flux.tag(name, false) drops prior single-arg Flux.tag(name) claim"
	)

	const f5 = Flux.new("Frame")({ Flux.tag({ "Active", Active = false }) })
	expect.eq(f5:HasTag("Active"), false, "explicit named key overrides numeric tag string in Flux.tag table")

	f1:Destroy()
	f2:Destroy()
	f3:Destroy()
	f4:Destroy()
	f5:Destroy()
end)

test("edit · Flux.changed rejects a node, a non-function value, empty names, or an event key", function()
	const label = Instance.new("TextButton")
	const mirror = Flux.signal(nil)
	expectError(function()
		Flux.changed("Text", mirror :: any)
	end, "use Flux.model(node) for two-way binding")
	expectError(function()
		Flux.edit(label)({ Flux.changed({ Text = mirror :: any }) })
	end, "Flux.changed.Text is a node")
	expectError(function()
		Flux.edit(label)({ Flux.changed.attr({ Level = mirror :: any }) })
	end, "Flux.changed.attr.Level is a node")
	expectError(function()
		Flux.edit(label)({ Flux.changed.tag({ Boss = mirror :: any }) })
	end, "Flux.changed.tag.Boss is a node")
	expectError(function()
		Flux.changed("Text", "nope" :: any)
	end, "expects a listener function")
	expectError(function()
		Flux.edit(label)({ Flux.changed({ Text = "nope" :: any }) })
	end, "expects a function")
	expectError(function()
		Flux.edit(label)({ Flux.changed("Activated", function() end) })
	end, "connect `Activated` as a top-level key")
	expectError(function()
		Flux.changed("", function() end)
	end, "name cannot be empty")
	expectError(function()
		Flux.changed.attr("", function() end)
	end, "name cannot be empty")
	expectError(function()
		Flux.changed.tag("", function() end)
	end, "name cannot be empty")
	expectError(function()
		Flux.changed(123 :: any)
	end, "expects (name, listener) or a listener map")
	expectError(function()
		Flux.attr("", 1)
	end, "attribute name cannot be empty")
	expectError(function()
		Flux.attr(123 :: any)
	end, "expects (name, value), an attribute map, or (instance, name)")
	expectError(function()
		Flux.tag("")
	end, "tag name cannot be empty")
	expectError(function()
		Flux.tag(123 :: any)
	end, "expects a tag name")
	expectError(function()
		Flux.ref(123 :: any)
	end, "expects a writable signal node or callback")
	expectError(function()
		Flux.edit(label)({ Flux.attr({ [""] = 1 }) })
	end, "attribute name cannot be empty")
	expectError(function()
		Flux.edit(label)({ Flux.tag({ "" }) })
	end, "tag name cannot be empty")
	expectError(function()
		Flux.edit(label)({ Flux.tag({ [""] = true }) })
	end, "tag name cannot be empty")
	expectError(function()
		Flux.edit(label)({ Flux.changed.tag({ [""] = function() end }) })
	end, "name cannot be empty")
	expectError(function()
		Flux.edit(label)({ Flux.changed.attr({ [""] = function() end }) })
	end, "name cannot be empty")
	expectError(function()
		Flux.edit(label)({ Flux.changed({ [""] = function() end }) })
	end, "name cannot be empty")
	label:Destroy()
end)

test("edit · Flux.changed listeners get the new value and end with the scope; a frozen map is taken as is", function()
	const label = Instance.new("TextLabel")
	label:SetAttribute("Score", 1)
	const texts, scores = {}, {}
	const s = Flux.scope(function()
		Flux.edit(label)({
			Flux.changed(table.freeze({
				Text = function(text)
					table.insert(texts, text)
				end,
			})),
			Flux.changed.attr(table.freeze({
				Score = function(score)
					table.insert(scores, score)
				end,
			})),
		})
	end)
	settle()
	expect(#texts == 0 and #scores == 0, "nothing fires on connect")
	label.Text = "b"
	label:SetAttribute("Score", 2)
	settle()
	expect(texts[1] == "b" and scores[1] == 2, "each listener is called with the new value")
	s:Destroy()
	label.Text = "c"
	label:SetAttribute("Score", 3)
	settle()
	expect(#texts == 1 and #scores == 1, "both connections end with the scope")
	label:Destroy()
end)

test("edit · handlers run with the contexts provided where they were declared", function()
	const ctx = Flux.context("default")
	const label = Instance.new("TextLabel")
	const seen = {}
	const s = Flux.scope(function()
		ctx:provide("declared", function()
			Flux.edit(label)({
				Flux.changed("Text", function()
					table.insert(seen, `listener {ctx:get()}`)
				end),
				function()
					table.insert(seen, `action {ctx:get()}`)
				end,
			})
		end)
	end)
	settle()
	label.Text = "b"
	settle()
	expect(table.find(seen, "action declared") ~= nil, "an init action reads the declared value")
	expect(table.find(seen, "listener declared") ~= nil, "a change listener reads the declared value")
	expect(ctx:get() == "default", "and the caller's value is restored")
	s:Destroy()
	label:Destroy()
end)

test("edit · handlers declared outside any provide read what their caller provides", function()
	const listeners = {}
	const stub = { Text = "a" }
	function stub:GetPropertyChangedSignal()
		return {
			Connect = function(_, fn)
				table.insert(listeners, fn)
				return { Disconnect = function() end }
			end,
		}
	end
	stub.Destroying = {
		Once = function()
			return { Disconnect = function() end }
		end,
	}
	const ctx = Flux.context("default")
	local seen
	const s = Flux.scope(function()
		Flux.edit(stub)({
			Flux.changed("Text", function()
				seen = ctx:get()
			end),
		})
	end)
	ctx:provide("caller", function()
		listeners[1]()
	end)
	expect(seen == "default", "handlers declared at root preserve root defaults against caller provide")
	s:Destroy()
end)

test("edit · init actions run via task.defer, after the instance is parented", function()
	local ran, parentSeen = 0, nil
	const holder = Instance.new("Folder")
	const frame = Flux.new("Frame")({
		Parent = holder,
		function(inst)
			ran += 1
			parentSeen = inst.Parent
		end,
	})
	expect(ran == 0, "an init action waits for the deferred queue")
	settle()
	expect(ran == 1, "init action ran")
	expect(parentSeen == holder, "and saw the Parent the table set last")
	frame:Destroy()
	holder:Destroy()
end)

test("new · an event handler runs with the contexts provided where it was declared", function()
	const ctx = Flux.context("default")
	const seen = {}
	const event = ctx:provide("declared", function()
		return Flux.new("BindableEvent")({
			Event = function(tag)
				table.insert(seen, `{tag} {ctx:get()}`)
			end,
		})
	end)
	ctx:provide("caller", function()
		event:Fire("bound")
	end)
	settle()
	expect(table.find(seen, "bound declared") ~= nil, "a handler declared under provide reads that value")
	event:Destroy()
end)

test("new · a node or a function value binds a property, and edit binds one on an existing instance", function()
	const text, count = Flux("hello"), Flux(1)
	const existing = Instance.new("TextLabel")
	local label, counter
	const s = Flux.scope(function()
		label = Flux.new("TextLabel")({ Text = text })
		counter = Flux.new("TextLabel")({
			Text = function()
				return "Count: " .. count
			end,
		})
		Flux.edit(existing)({ Name = "Edited", Text = text })
	end)
	flush()
	expect(label.Text == "hello" and counter.Text == "Count: 1", "bound to the initial values")
	expect(existing.Name == "Edited" and existing.Text == "hello", "edit applies static props and bindings")
	text:set("world")
	count:set(2)
	flush()
	expect(label.Text == "world" and counter.Text == "Count: 2", "properties track their node and function")
	expect(existing.Text == "world", "and so does the existing instance's")
	s:Destroy()
	existing:Destroy()
end)

test("new · children at numeric indices and in plain arrays are parented and numbered", function()
	local a, b, c, parent
	const s = Flux.scope(function()
		a = Flux.new("TextLabel")({ Name = "A" })
		b = Flux.new("TextLabel")({ Name = "B" })
		c = Flux.new("TextLabel")({ Name = "C" })
		parent = Flux.new("Frame")({
			Name = "Parent",
			Flux.list(),
			a,
			{ b, c },
		})
	end)
	expect(a.Parent == parent and b.Parent == parent and c.Parent == parent, "every child parented")
	expect(a.LayoutOrder == 1 and b.LayoutOrder == 2 and c.LayoutOrder == 3, "children get incrementing LayoutOrder")
	s:Destroy()
end)

test("new · an explicit LayoutOrder 0 is kept, siblings still auto-number", function()
	local first, second, third
	const s = Flux.scope(function()
		first = Flux.new("TextLabel")({ Name = "First", LayoutOrder = 0 })
		second = Flux.new("TextLabel")({ Name = "Second" })
		third = Flux.new("TextLabel")({ Name = "Third", LayoutOrder = 1 })
		Flux.new("Frame")({ Flux.list(), first, second, third })
	end)
	expect(first.LayoutOrder == 0, "an explicit zero stays zero instead of taking its index")
	expect(second.LayoutOrder == 1, "the next child without an order numbers from 1")
	expect(third.LayoutOrder == 1, "an explicit order is never touched")
	s:Destroy()
end)

test("new · array flattening binds a node child (Flux.show)", function()
	const cond = Flux.signal(true)
	local static, shown, parent
	const s = Flux.scope(function()
		shown = Flux.show(cond, function()
			return Flux.new("Frame")({ Name = "Shown" })
		end)
		static = Flux.new("TextLabel")({ Name = "Static" })
		parent = Flux.new("Frame")({
			Name = "Parent",
			{ static, shown },
		})
	end)
	flush()
	expect(parent:FindFirstChild("Static") ~= nil, "static array child parented")
	expect(parent:FindFirstChild("Shown") ~= nil, "node child in the array mounted via Bind.children")
	cond:set(false)
	flush()
	expect(parent:FindFirstChild("Shown") == nil, "node child unmounts when its source goes falsy")
	s:Destroy()
end)

test("edit · synchronous tag replacement releases the initial claim", function()
	const frame = Instance.new("Frame")
	frame.Parent = workspace
	const first, replacement = Flux.signal(true), Flux.signal(false)
	const connection = env.Compat.getService("CollectionService"):GetInstanceAddedSignal("ReplacedTag"):Once(function()
		Flux.edit(frame)({ Flux.tag("ReplacedTag", replacement) })
	end)
	Flux.edit(frame)({ Flux.tag("ReplacedTag", Flux.model(first)) })
	settle()
	expect(not frame:HasTag("ReplacedTag"), "the replacement owns the tag")
	replacement:set(true)
	flush()
	expect(frame:HasTag("ReplacedTag"), "the replacement remains live")
	first:set(false)
	flush()
	expect(frame:HasTag("ReplacedTag"), "the displaced model cannot remove the new tag")
	connection:Disconnect()
	frame:Destroy()
	first:Destroy()
	replacement:Destroy()
end)

test("edit · destroying the owner stops both directions of a Parent model", function()
	const a, b, child = Instance.new("Frame"), Instance.new("Frame"), Instance.new("Frame")
	const parent = Flux.signal(a :: Instance?)
	const scope = Flux.scope(function()
		Flux.edit(child)({ Parent = Flux.model(parent) })
	end)
	expect(child.Parent == a, "initial binding is live")
	scope:Destroy()
	child.Parent = nil
	settle()
	expect(parent() == a, "external changes no longer update the signal")
	parent:set(b)
	flush()
	expect(child.Parent == nil, "signal changes no longer move the child")
	parent:Destroy()
	child:Destroy()
	a:Destroy()
	b:Destroy()
end)

test("new · Parent models follow reparenting and release both directions on replacement", function()
	const a, b = Instance.new("Frame"), Instance.new("Frame")
	const parent = Flux.signal(a :: Instance?)
	const child = Flux.new("Frame")({ Parent = Flux.model(parent) })
	expect(child.Parent == a, "the initial parent comes from the model")
	parent:set(b)
	flush()
	expect(child.Parent == b, "the model moves the instance")
	child.Parent = nil
	settle()
	expect(parent() == nil, "unparenting clears the model")
	Flux.edit(child)({ Parent = a })
	settle()
	expect(parent() == nil, "a static parent releases the reverse listener")
	parent:set(b)
	flush()
	expect(child.Parent == a, "the old model cannot move the instance")
	parent:Destroy()
	a:Destroy()
	b:Destroy()
end)

test("edit · replacing a model during its initial write prevents stale write-back", function()
	const box = Instance.new("TextBox")
	const text, level = Flux.signal("initial"), Flux.signal(1)
	box:GetPropertyChangedSignal("Text"):Once(function()
		Flux.edit(box)({ Text = "replacement" })
	end)
	box:GetAttributeChangedSignal("Level"):Once(function()
		Flux.edit(box)({ Flux.attr("Level", 2) })
	end)
	Flux.edit(box)({ Text = Flux.model(text), Flux.attr("Level", Flux.model(level)) })
	settle()
	expect(box.Text == "replacement" and box:GetAttribute("Level") == 2, "the inner edits win")
	expect(text() == "initial" and level() == 1, "the replacement does not seed the displaced models")
	box.Text = "external"
	box:SetAttribute("Level", 3)
	settle()
	expect(text() == "initial" and level() == 1, "no stale reverse listener remains")
	box:Destroy()
	text:Destroy()
	level:Destroy()
end)

test("new · Flux.model two-way binds a property", function()
	const text = Flux.signal("hello")
	local box
	const s = Flux.scope(function()
		box = Flux.new("TextBox")({
			Text = Flux.model(text),
		})
	end)
	flush()
	expect(box.Text == "hello", "instance is driven from the node (authored value wins)")

	text:set("world")
	flush()
	expect(box.Text == "world", "writing the node updates the instance")

	box.Text = "typed"
	settle()
	flush()
	expect(text() == "typed", "changing the instance writes back to the node")
	s:Destroy()
end)

test("new · Flux.model two-way binds an attribute via Flux.attr", function()
	const level = Flux.signal(1)
	local frame
	const s = Flux.scope(function()
		frame = Flux.new("Frame")({
			Flux.attr("Level", Flux.model(level)),
		})
	end)
	flush()
	expect(frame:GetAttribute("Level") == 1, "attribute driven from the node")

	level:set(5)
	flush()
	expect(frame:GetAttribute("Level") == 5, "writing the node updates the attribute")

	frame:SetAttribute("Level", 9)
	settle()
	flush()
	expect(level() == 9, "changing the attribute writes back to the node")
	s:Destroy()
end)

test("new · Flux.ref (callback and node forms)", function()
	local captured
	const refNode = Flux.signal(nil)
	const s = Flux.scope(function()
		Flux.new("Frame")({
			Flux.ref(function(inst)
				captured = inst
			end),
		})
		Flux.new("Frame")({ Flux.ref(refNode) })
	end)
	expect(captured ~= nil and captured:IsA("Frame"), "Flux.ref callback received the instance")
	expect(refNode() ~= nil and refNode():IsA("Frame"), "Flux.ref node set to the instance")
	s:Destroy()
end)

test("new · Flux.attr sets and clears static attributes", function()
	const f = Flux.new("Frame")({ Flux.attr({ Level = 7, Tag = "boss" }) })
	expect(f:GetAttribute("Level") == 7, "static numeric attribute set")
	expect(f:GetAttribute("Tag") == "boss", "static string attribute set")
	Flux.edit(f)({ Flux.attr("Level", nil) })
	expect(f:GetAttribute("Level") == nil, "Flux.attr(name, nil) clears attribute")
	f:Destroy()
end)

test("new · directives in nested tables at numeric indices", function()
	const lvl = Flux.signal(1)
	const status = Flux.signal("Idle")
	local cleaned = 0
	local captured
	local f
	const s = Flux.scope(function()
		f = Flux.new("Frame")({
			{ Flux.attr("Level", lvl) },
			{ Flux.attr("Kind", "NPC") },
			{ Flux.tag({ "Enemy", status }) },
			{
				Flux.ref(function(inst)
					captured = inst
				end),
			},
			{
				Flux.clean(function()
					cleaned += 1
				end),
			},
		})
	end)
	flush()
	expect(f:GetAttribute("Level") == 1, "reactive nested attr applied")
	expect(f:GetAttribute("Kind") == "NPC", "second nested attr applied")
	expect(f:HasTag("Enemy") and f:HasTag("Idle"), "tag array applied static and node values")
	expect(captured == f, "ref callback received the instance")
	lvl:set(2)
	status:set("Running")
	flush()
	expect(f:GetAttribute("Level") == 2, "nested attr tracks its node")
	expect(f:HasTag("Running") and not f:HasTag("Idle"), "node inside the tag array swaps")
	s:Destroy()
	expect(cleaned == 1, "nested Flux.clean ran on scope destroy")
end)

test("edit · nested changed and tag directives accumulate", function()
	const label = Instance.new("TextLabel")
	label.Text = "start"
	local a, b = 0, 0
	local mirror
	const function follow(text)
		mirror = text
	end
	const s = Flux.scope(function()
		Flux.edit(label)({
			{ Flux.tag("Enemy") },
			{ Flux.tag("Boss") },
			{
				Flux.changed("Text", function()
					a += 1
				end),
			},
			{
				Flux.changed("Text", function()
					b += 1
				end),
			},
			{ Flux.changed("Text", follow) },
		})
	end)
	expect(label:HasTag("Enemy") and label:HasTag("Boss"), "each nested tag applied")
	label.Text = "next"
	settle()
	expect(a == 1 and b == 1, "both nested changed handlers connected")
	expect(mirror == "next", "and a third, called with the new value")
	label:Destroy()
	s:Destroy()
end)

test("new · duplicate attr names dedupe with the root and rightmost directive winning", function()
	local f
	const s = Flux.scope(function()
		f = Flux.new("Frame")({
			Flux.attr("Kind", "first"),
			Flux.attr("Kind", "root"),
			{ Flux.attr({ Kind = "nested", Other = "kept" }) },
		})
	end)
	expect(f:GetAttribute("Kind") == "root", "rightmost root Flux.attr wins over earlier and nested duplicates")
	expect(f:GetAttribute("Other") == "kept", "non-duplicate nested attr still applied")
	s:Destroy()
end)

test("new · Flux.attr map sets static, node, function, and Flux.model attributes", function()
	const level = Flux.signal(3)
	const bonus = Flux.signal(2)
	const twoWay = Flux.signal("initial")
	local frame
	const s = Flux.scope(function()
		frame = Flux.new("Frame")({
			Flux.attr({
				Kind = "Boss",
				Level = level,
				Total = function()
					return level() + bonus()
				end,
				Status = Flux.model(twoWay),
			}),
		})
	end)
	flush()
	expect(frame:GetAttribute("Kind") == "Boss", "static Flux.attr assigned")
	expect(frame:GetAttribute("Level") == 3, "node Flux.attr initial value")
	expect(frame:GetAttribute("Total") == 5, "function Flux.attr initial value")
	expect(frame:GetAttribute("Status") == "initial", "Flux.model Flux.attr initial value")

	level:set(10)
	flush()
	expect(frame:GetAttribute("Level") == 10, "node Flux.attr updates")
	expect(frame:GetAttribute("Total") == 12, "function Flux.attr updates")

	frame:SetAttribute("Status", "enraged")
	settle()
	expect(twoWay() == "enraged", "Flux.model Flux.attr writes back when attribute changes")
	s:Destroy()
end)

test("new & edit · Flux.tag map sets static, node, function, and Flux.model tags", function()
	const alive = Flux.signal(true)
	const hp = Flux.signal(100)
	const stunned = Flux.signal(false)
	local frame
	const s = Flux.scope(function()
		frame = Flux.new("Frame")({
			Parent = workspace,
			Flux.tag({
				Enemy = true,
				Ignored = false,
				Alive = alive,
				LowHealth = function()
					return hp() < 25
				end,
				Stunned = Flux.model(stunned),
			}),
		})
	end)
	flush()
	expect(frame:HasTag("Enemy"), "static true Flux.tag map entry applied")
	expect(not frame:HasTag("Ignored"), "static false Flux.tag map entry not applied")
	expect(frame:HasTag("Alive"), "node Flux.tag map entry applied when truthy")
	expect(not frame:HasTag("LowHealth"), "function Flux.tag map entry false initially")
	expect(not frame:HasTag("Stunned"), "Flux.model Flux.tag map entry false initially")

	alive:set(false)
	hp:set(10)
	flush()
	expect(not frame:HasTag("Alive"), "node Flux.tag map entry removed when falsy")
	expect(frame:HasTag("LowHealth"), "function Flux.tag map entry added when truthy")

	frame:AddTag("Stunned")
	settle()
	expect(stunned() == true, "Flux.model Flux.tag map entry writes true back when tag is added")

	stunned:set(false)
	flush()
	expect(not frame:HasTag("Stunned"), "Flux.model Flux.tag map entry removes tag when node is set to false")

	-- Explicit named key wins over numeric tag string in the same table, while a separate managed array ref stays alive
	const shared = Instance.new("Frame")
	const separate = Instance.new("Frame")
	const s2 = Flux.scope(function()
		Flux.edit(shared)({
			Flux.tag({
				"Shared",
				Shared = false,
			}),
		})
		Flux.edit(separate)({ Flux.tag({ "Shared" }) })
		Flux.edit(separate)({ Flux.tag({ Shared = false }) })
	end)
	expect(not shared:HasTag("Shared"), "explicit map false overrides numeric tag in the same Flux.tag table")
	expect(separate:HasTag("Shared"), "separate managed array Flux.tag ref is preserved alongside map false")
	shared:Destroy()
	separate:Destroy()
	s2:Destroy()
	s:Destroy()
end)

test("new · single Flux.attr(name, val) sets static, node, function, and Flux.model attributes", function()
	const level = Flux.signal(3)
	const bonus = Flux.signal(2)
	const twoWay = Flux.signal("initial")
	local frame
	const s = Flux.scope(function()
		frame = Flux.new("Frame")({
			Flux.attr("Kind", "Boss"),
			Flux.attr("Level", level),
			Flux.attr("Total", function()
				return level() + bonus()
			end),
			Flux.attr("Status", Flux.model(twoWay)),
		})
	end)
	flush()
	expect(frame:GetAttribute("Kind") == "Boss", "static Flux.attr(name, val) assigned")
	expect(frame:GetAttribute("Level") == 3, "node Flux.attr(name, val) initial value")
	expect(frame:GetAttribute("Total") == 5, "function Flux.attr(name, val) initial value")
	expect(frame:GetAttribute("Status") == "initial", "Flux.model Flux.attr(name, val) initial value")

	level:set(10)
	flush()
	expect(frame:GetAttribute("Level") == 10, "node Flux.attr(name, val) updates")
	expect(frame:GetAttribute("Total") == 12, "function Flux.attr(name, val) updates")

	frame:SetAttribute("Status", "enraged")
	settle()
	expect(twoWay() == "enraged", "Flux.model Flux.attr(name, val) writes back when attribute changes")
	s:Destroy()
end)

test("new & edit · single Flux.tag(name, val) sets static, node, function, and Flux.model tags", function()
	const alive = Flux.signal(true)
	const hp = Flux.signal(100)
	const stunned = Flux.signal(false)
	local frame
	const s = Flux.scope(function()
		frame = Flux.new("Frame")({
			Parent = workspace,
			Flux.tag("Enemy", true),
			Flux.tag("Ignored", false),
			Flux.tag("Alive", alive),
			Flux.tag("LowHealth", function()
				return hp() < 25
			end),
			Flux.tag("Stunned", Flux.model(stunned)),
		})
	end)
	flush()
	expect(frame:HasTag("Enemy"), "static true Flux.tag(name, val) applied")
	expect(not frame:HasTag("Ignored"), "static false Flux.tag(name, val) not applied")
	expect(frame:HasTag("Alive"), "node Flux.tag(name, val) applied when truthy")
	expect(not frame:HasTag("LowHealth"), "function Flux.tag(name, val) false initially")
	expect(not frame:HasTag("Stunned"), "Flux.model Flux.tag(name, val) false initially")

	alive:set(false)
	hp:set(10)
	flush()
	expect(not frame:HasTag("Alive"), "node Flux.tag(name, val) removed when falsy")
	expect(frame:HasTag("LowHealth"), "function Flux.tag(name, val) added when truthy")

	frame:AddTag("Stunned")
	settle()
	expect(stunned() == true, "Flux.model Flux.tag(name, val) writes true back when tag is added")

	stunned:set(false)
	flush()
	expect(not frame:HasTag("Stunned"), "Flux.model Flux.tag(name, val) removes tag when node is set to false")

	const existing = Instance.new("Frame")
	existing:AddTag("Legacy")
	existing:AddTag("Shared")
	const s2 = Flux.scope(function()
		Flux.edit(existing)({
			Flux.tag("Legacy", false),
			Flux.tag("Shared"),
			{
				Flux.tag("Shared", false),
			},
		})
	end)
	expect(not existing:HasTag("Legacy"), "pre-existing unmanaged tag stripped when Flux.tag(name, false)")
	expect(existing:HasTag("Shared"), "managed Flux.tag ref is preserved")
	existing:Destroy()
	s2:Destroy()
	s:Destroy()
end)

test("edit · Flux.tag(name, val) replaces prior static, reactive, and Flux.model claims on the same tag", function()
	const sig1 = Flux.signal(true)
	const sig2 = Flux.signal(false)
	const model1 = Flux.signal(true)
	const model2 = Flux.signal(false)
	local getterRuns = 0
	const getterSig = Flux.signal(true)
	local btn
	const s = Flux.scope(function()
		btn = Flux.new("TextButton")({
			Parent = workspace,
			Flux.tag(Flux.signal("Kept")),
			Flux.tag("Kept", true),
			Flux.tag("Static", true),
			Flux.tag("Reactive", sig1),
			Flux.tag("Getter", function()
				getterRuns += 1
				return getterSig()
			end),
			Flux.tag("TwoWay", Flux.model(model1)),
		})
	end)
	flush()
	expect(
		btn:HasTag("Kept")
			and btn:HasTag("Static")
			and btn:HasTag("Reactive")
			and btn:HasTag("Getter")
			and btn:HasTag("TwoWay"),
		"all initial Flux.tag(name, val) bindings applied"
	)

	const s2 = Flux.scope(function()
		Flux.edit(btn)({
			Flux.tag("Kept", false),
			Flux.tag("Static", false),
			Flux.tag("Reactive", sig2),
			Flux.tag("Getter", false),
			Flux.tag("TwoWay", Flux.model(model2)),
		})
	end)
	flush()
	expect(btn:HasTag("Kept"), "unnamed Flux.tag ref stays when named claim is released")
	expect(not btn:HasTag("Static"), "static false overrides prior true")
	expect(not btn:HasTag("Reactive"), "new reactive tag overrides prior reactive tag")
	expect(not btn:HasTag("Getter"), "static false overrides prior getter tag")
	expect(not btn:HasTag("TwoWay") and model2() == false, "new Flux.model overrides prior Flux.model tag")

	const beforeRuns = getterRuns
	sig1:set(false)
	flush()
	sig1:set(true)
	getterSig:set(false)
	flush()
	expect(not btn:HasTag("Reactive"), "old reactive tag no longer drives the instance")
	expect(getterRuns == beforeRuns, "old getter tag node was disposed")

	sig2:set(true)
	flush()
	expect(btn:HasTag("Reactive"), "new reactive tag drives the instance")

	model1:set(false)
	flush()
	btn:AddTag("TwoWay")
	settle()
	expect(model2() == true and model1() == false, "only the new Flux.model receives tag writebacks")

	s2:Destroy()
	s:Destroy()
end)

test("edit · Flux.changed, Flux.changed.attr, and Flux.changed.tag single-arg forms", function()
	const label = Instance.new("TextLabel")
	label.Parent = workspace
	label:SetAttribute("Score", 1)
	local seenText: string? = nil
	local seenScore: number? = nil
	local seenTag: boolean? = nil
	const s = Flux.scope(function()
		Flux.edit(label)({
			Flux.changed("Text", function(newText)
				seenText = newText
			end),
			Flux.changed.attr("Score", function(newScore)
				seenScore = newScore
			end),
			Flux.changed.tag("Marked", function(hasTag)
				seenTag = hasTag
			end),
		})
	end)
	expect(seenText == nil and seenScore == nil and seenTag == nil, "changed listeners do not fire on initial connect")

	label.Text = "hello"
	label:SetAttribute("Score", 42)
	label:AddTag("Marked")
	settle()
	expect(seenText == "hello", "Flux.changed listener received new property value")
	expect(seenScore == 42, "Flux.changed.attr listener received new attribute value")
	expect(seenTag == true, "Flux.changed.tag listener received true when tag added")

	label:RemoveTag("Marked")
	settle()
	expect(seenTag == false, "Flux.changed.tag listener received false when tag removed")

	const bindable = Instance.new("BindableEvent")
	expectError(function()
		Flux.edit(bindable)({
			Flux.changed("Event", function() end),
		})
	end, "connect `Event` as a top-level key")
	bindable:Destroy()

	label:Destroy()
	s:Destroy()
end)

test("new · flattened tables deduplicate single and map Flux.attr/Flux.tag while accumulating Flux.changed", function()
	const p1 = Instance.new("Folder")
	const p2 = Instance.new("Folder")
	p1.Parent = workspace
	p2.Parent = workspace
	const useSecond = Flux.signal(false)
	local rootTextSeen = 0
	local childTextSeen = 0
	local rootAttrSeen = 0
	local childAttrSeen = 0
	local rootTagSeen = 0
	local childTagSeen = 0

	local label
	const s = Flux.scope(function()
		label = Flux.new("TextLabel")({
			Parent = function()
				return if useSecond() then p2 else p1
			end,
			Flux.attr("A", "root-single"),
			Flux.attr({ B = "root-map" }),
			Flux.tag("Boss", true),
			Flux.changed("Text", function()
				rootTextSeen += 1
			end),
			Flux.changed.attr("Count", function()
				rootAttrSeen += 1
			end),
			Flux.changed.tag("Tracked", function()
				rootTagSeen += 1
			end),
			{
				Flux.attr("A", "child-single"),
				Flux.attr("B", "child-single-b"),
				Flux.attr({ A = "child-map" }),
				Flux.tag("Boss", false),
				Flux.attr("C", "child-only"),
				Flux.changed("Text", function()
					childTextSeen += 1
				end),
				Flux.changed.attr("Count", function()
					childAttrSeen += 1
				end),
				Flux.changed.tag("Tracked", function()
					childTagSeen += 1
				end),
			},
		})
	end)
	flush()
	expect(label:GetAttribute("A") == "root-single", "root Flux.attr single wins over flattened single and map")
	expect(label:GetAttribute("B") == "root-map", "root Flux.attr map wins over flattened single")
	expect(label:GetAttribute("C") == "child-only", "unseen flattened Flux.attr is applied")
	expect(label:HasTag("Boss"), "root Flux.tag wins over flattened Flux.tag")
	expect(label.Parent == p1, "initial Parent getter mounted under p1")
	useSecond:set(true)
	flush()
	expect(label.Parent == p2, "Parent getter updated parent to p2")

	label.Text = "changed"
	label:SetAttribute("Count", 5)
	label:AddTag("Tracked")
	settle()
	expect(rootTextSeen == 1 and childTextSeen == 1, "both root and flattened Flux.changed listeners fire")
	expect(rootAttrSeen == 1 and childAttrSeen == 1, "both root and flattened Flux.changed.attr listeners fire")
	expect(rootTagSeen == 1 and childTagSeen == 1, "both root and flattened Flux.changed.tag listeners fire")

	s:Destroy()
	p1:Destroy()
	p2:Destroy()
end)

test("new · rightmost nested { base, rest } wins and root still overrides nested", function()
	const sig1 = Flux.signal(true)
	const sig2 = Flux.signal(false)
	const frame = Flux.new("Frame")({
		Name = "RootWon",
		Flux.attr("RootKey", "root"),
		Flux.tag("Active", sig2),
		{
			Name = "BaseName",
			ZIndex = 1,
			BackgroundTransparency = 0.25,
			Flux.attr({ Shared = "first", OnlyFirst = 1 }),
			Flux.tag({ Active = sig1, BaseTag = true }),
		},
		{
			Name = "RestName",
			ZIndex = 9,
			Flux.attr({ Shared = "second", RootKey = "overriddenByRoot" }),
			Flux.tag({ BaseTag = false, RestTag = true }),
		},
	})
	flush()
	expect.eq(frame.Name, "RootWon", "root scalar property wins over nested rest and base")
	expect.eq(frame.ZIndex, 9, "rightmost nested table wins over earlier base")
	expect.near(frame.BackgroundTransparency, 0.25, nil, "unoverridden base property kept")
	expect.eq(frame:GetAttribute("RootKey"), "root", "root Flux.attr wins over nested Flux.attr")
	expect.eq(frame:GetAttribute("Shared"), "second", "rightmost nested Flux.attr wins over base Flux.attr")
	expect.eq(frame:GetAttribute("OnlyFirst"), 1, "unoverridden base Flux.attr preserved")
	expect(frame:HasTag("RestTag") and not frame:HasTag("BaseTag"), "rightmost nested Flux.tag map wins")
	expect(not frame:HasTag("Active"), "root Flux.tag overrides nested Flux.tag")
	sig1:set(false)
	flush()
	expect(not frame:HasTag("Active"), "displaced nested Flux.tag signal does not drive target")
	frame:Destroy()
	sig1:Destroy()
	sig2:Destroy()
end)

test("edit · Flux.changed, Flux.changed.attr, and Flux.changed.tag map forms connect listeners", function()
	const label = Instance.new("TextLabel")
	label.Parent = workspace
	label:SetAttribute("Score", 1)
	local seenText: string? = nil
	local seenScore: number? = nil
	local seenEventTag: boolean? = nil
	const s = Flux.scope(function()
		Flux.edit(label)({
			Flux.changed({
				Text = function(newText)
					seenText = newText
				end,
			}),
			Flux.changed.attr({
				Score = function(newScore)
					seenScore = newScore
				end,
			}),
			Flux.changed.tag({
				Pinned = function(hasTag)
					seenEventTag = hasTag
				end,
			}),
		})
	end)
	expect(
		seenText == nil and seenScore == nil and seenEventTag == nil,
		"changed listeners do not fire on initial connect"
	)

	label.Text = "hello"
	label:SetAttribute("Score", 42)
	label:AddTag("Pinned")
	settle()
	expect(seenText == "hello", "Flux.changed map listener received new property value")
	expect(seenScore == 42, "Flux.changed.attr map listener received new attribute value")
	expect(seenEventTag == true, "Flux.changed.tag map listener received true when tag added")

	label:RemoveTag("Pinned")
	settle()
	expect(seenEventTag == false, "Flux.changed.tag map listener received false when tag removed")

	label:Destroy()
	s:Destroy()
end)

test(
	"new · nested flattened tables deduplicate Flux.attr, Flux.tag map, and Parent while accumulating Flux.changed",
	function()
		const p1 = Instance.new("Folder")
		const p2 = Instance.new("Folder")
		p1.Parent = workspace
		p2.Parent = workspace
		const useSecond = Flux.signal(false)
		local rootTextSeen = 0
		local childTextSeen = 0
		local rootAttrSeen = 0
		local childAttrSeen = 0
		local rootTagSeen = 0
		local childTagSeen = 0

		local label
		const s = Flux.scope(function()
			label = Flux.new("TextLabel")({
				Parent = function()
					return if useSecond() then p2 else p1
				end,
				Flux.attr({ A = "root-attr", B = "root-table" }),
				Flux.tag({ Boss = true }),
				Flux.changed({
					Text = function()
						rootTextSeen += 1
					end,
				}),
				Flux.changed.attr({
					Count = function()
						rootAttrSeen += 1
					end,
				}),
				Flux.changed.tag({
					Tracked = function()
						rootTagSeen += 1
					end,
				}),
				{
					Flux.attr({ A = "child-attr", B = "child-attr-b", C = "child-only" }),
					Flux.tag({ Boss = false }),
					Flux.changed({
						Text = function()
							childTextSeen += 1
						end,
					}),
					Flux.changed.attr({
						Count = function()
							childAttrSeen += 1
						end,
					}),
					Flux.changed.tag({
						Tracked = function()
							childTagSeen += 1
						end,
					}),
				},
			})
		end)
		flush()
		expect(label:GetAttribute("A") == "root-attr", "root Flux.attr.A wins over flattened Flux.attr.A")
		expect(label:GetAttribute("B") == "root-table", "root Flux.attr.B wins over flattened Flux.attr.B")
		expect(label:GetAttribute("C") == "child-only", "unseen flattened Flux.attr.C is applied")
		expect(label:HasTag("Boss"), "root Flux.tag.Boss wins over flattened Flux.tag.Boss")
		expect(label.Parent == p1, "initial Parent getter mounted under p1")
		useSecond:set(true)
		flush()
		expect(label.Parent == p2, "Parent getter updated parent to p2")

		label.Text = "changed"
		label:SetAttribute("Count", 5)
		label:AddTag("Tracked")
		settle()
		expect(rootTextSeen == 1 and childTextSeen == 1, "both root and flattened Flux.changed Text listeners fire")
		expect(
			rootAttrSeen == 1 and childAttrSeen == 1,
			"both root and flattened Flux.changed.attr Count listeners fire"
		)
		expect(
			rootTagSeen == 1 and childTagSeen == 1,
			"both root and flattened Flux.changed.tag Tracked listeners fire"
		)

		s:Destroy()
		p1:Destroy()
		p2:Destroy()
	end
)

test("new · defaults applied and toggleable via Flux.Flags", function()
	local btn
	const s = Flux.scope(function()
		btn = Flux.new("ImageButton")({})
	end)
	expect(btn.BorderSizePixel == 0, "class defaults applied when Flags.defaults is true")
	expect(btn.AutoButtonColor == false, "AutoButtonColor off via Flux.Defaults")
	s:Destroy()
	Flux.Flags.defaults = false
	local btn2, btn3
	const s2 = Flux.scope(function()
		btn2 = Flux.new("ImageButton")({})
		btn3 = Flux.new("TextButton")({ AutoButtonColor = true })
	end)
	const borderWithoutDefaults = btn2.BorderSizePixel
	const autoColorWithoutDefaults = btn2.AutoButtonColor
	const autoColorOverridden = btn3.AutoButtonColor
	s2:Destroy()
	expect(borderWithoutDefaults == 1, "no class defaults applied when Flags.defaults is false")
	expect(autoColorWithoutDefaults == true, "AutoButtonColor keeps engine default when Flags.defaults is false")
	expect(autoColorOverridden == true, "your own properties still win")
end)

test(
	"edit · Flux.clean runs once on an immediate destroy, owned or not; variadic & nil-safe; node Parent keeps following",
	function()
		const screen = Instance.new("ScreenGui")
		const parentFrame = Instance.new("Frame")
		parentFrame.Parent = screen
		const parentNode = Flux.signal(parentFrame)
		for _, owned in { false, true } do
			local cleaned = 0
			const child = Instance.new("Frame")
			const function build()
				Flux.edit(child)({
					Parent = parentNode,
					Flux.clean(),
					Flux.clean(nil),
					Flux.clean(nil, function()
						cleaned += 1
					end, nil),
				})
			end
			const s = if owned then Flux.scope(build) else build()
			expect(child.Parent == parentFrame, `node-driven Parent applied (owned: {owned})`)
			child:Destroy()
			settle()
			expect(cleaned == 1, `Flux.clean flushed on immediate destroy (owned: {owned})`)
			if s then
				s:Destroy()
				expect(cleaned == 1, "scope destroy does not re-run the cleanup")
			end
		end

		const child2 = Instance.new("Frame")
		Flux.edit(child2)({ Parent = parentNode })
		const otherParent = Instance.new("Frame")
		otherParent.Parent = screen
		parentNode:set(otherParent)
		flush()
		expect(child2.Parent == otherParent, "node Parent retargets")
		screen:Destroy()
	end
)

const TAG_POOL = { { "A" }, { "B" }, { "A", "B" }, { "B", "C" }, {} }

const function syncEditChildren(sut: any, mountedIds: { number })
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

local pendingEditState: any = nil
sert.model(
	"edit · dynamic DOM hierarchy, reactive properties, attributes, tags and two-way models stay synchronized",
	{
		init = function()
			const state = {
				mounted = {} :: { number },
				expectedText = "t0",
				expectedAttr = 1,
				expectedFlag = false,
				expectedSet = { "A" } :: { string },
			}
			pendingEditState = state
			return state
		end,
		setup = function()
			const state = pendingEditState
			pendingEditState = nil
			const textSig = Flux.signal("t0")
			const attrSig = Flux.signal(1)
			const tagBool = Flux.signal(false)
			const tagSet = Flux.signal({ "A" } :: any)
			const childrenSig = Flux.signal({} :: { any })

			const pool = {
				Flux.new("Frame")({ Name = "EditChild1" }),
				Flux.new("Frame")({ Name = "EditChild2" }),
				Flux.new("Frame")({ Name = "EditChild3" }),
			}

			local box, propText, propAttr, propFlag
			const scope = Flux.scope(function()
				box = Flux.new("TextBox")({
					Parent = workspace,
					Text = Flux.model(textSig),
					Flux.attr("Score", Flux.model(attrSig)),
					Flux.tag({ "Static", tagSet, Flag = Flux.model(tagBool) }),
					Flux.list(),
					childrenSig,
				})
				propText = Flux.property(box, "Text")
				propAttr = Flux.attr(box, "Score")
				propFlag = Flux.tag(box, "Flag")
			end)
			flush()
			settle()

			return {
				state = state,
				scope = scope,
				box = box,
				pool = pool,
				childrenSig = childrenSig,
				textSig = textSig,
				attrSig = attrSig,
				tagBool = tagBool,
				tagSet = tagSet,
				propText = propText,
				propAttr = propAttr,
				propFlag = propFlag,
			}
		end,
		teardown = function(sut)
			sut.scope:Destroy()
			for _, c in sut.pool do
				c:Destroy()
			end
			sut.box:Destroy()
			Flux.flush()
			sert.eq(env.idle(Flux), nil, "zero-leak reactive state on teardown")
		end,
		commands = {
			MountChild = {
				weight = 2,
				gen = function(_state, g)
					return g:int(1, 3)
				end,
				run = function(sut, id)
					const state = sut.state
					if table.find(state.mounted, id) ~= nil then
						return
					end
					const nextIds = table.clone(state.mounted)
					table.insert(nextIds, id)
					syncEditChildren(sut, nextIds)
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
					return g:int(1, 3)
				end,
				run = function(sut, id)
					const state = sut.state
					const idx = table.find(state.mounted, id)
					if idx == nil then
						return
					end
					const nextIds = table.clone(state.mounted)
					table.remove(nextIds, idx)
					syncEditChildren(sut, nextIds)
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
					syncEditChildren(sut, nextIds)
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
					return "n" .. tostring(g:int(1, 9))
				end,
				run = function(sut, text)
					sut.textSig:set(text)
					flush()
				end,
				next = function(state, text)
					state.expectedText = text
				end,
			},
			MutateInstanceProp = {
				weight = 2,
				gen = function(_state, g)
					return "i" .. tostring(g:int(1, 9))
				end,
				run = function(sut, text)
					sut.box.Text = text
					settle()
					flush()
				end,
				next = function(state, text)
					state.expectedText = text
				end,
			},
			MutateAttribute = {
				weight = 2,
				gen = function(_state, g)
					return { score = g:int(1, 20), viaInstance = g:bool() }
				end,
				run = function(sut, arg)
					if arg.viaInstance then
						sut.box:SetAttribute("Score", arg.score)
						settle()
					else
						sut.attrSig:set(arg.score)
					end
					flush()
				end,
				next = function(state, arg)
					state.expectedAttr = arg.score
				end,
			},
			ToggleTag = {
				weight = 2,
				gen = function(_state, g)
					return { flag = g:bool(), viaInstance = g:bool() }
				end,
				run = function(sut, arg)
					if arg.viaInstance then
						if arg.flag then
							sut.box:AddTag("Flag")
						else
							sut.box:RemoveTag("Flag")
						end
					else
						sut.tagBool:set(arg.flag)
						flush()
					end
					settle()
					flush()
				end,
				next = function(state, arg)
					state.expectedFlag = arg.flag
				end,
			},
			tags = {
				weight = 2,
				gen = function(_state, g)
					return TAG_POOL[g:int(1, #TAG_POOL)]
				end,
				run = function(sut, set)
					sut.tagSet:set(set)
					flush()
				end,
				next = function(state, set)
					state.expectedSet = set
				end,
			},
		},
		invariants = {
			staticTagRetained = function(_state, sut)
				expect(sut.box:HasTag("Static"), "Static tag is never lost")
			end,
			childrenOrderSynchronized = function(state, sut)
				const children: { Frame } = {}
				for _, ch in sut.box:GetChildren() do
					if ch:IsA("Frame") then
						table.insert(children, ch :: Frame)
					end
				end
				sert.eq(#children, #state.mounted, "mounted child count")
				for idx, id in state.mounted do
					sert.eq(children[idx], sut.pool[id], `GetChildren()[{idx}]`)
					sert.eq(children[idx].LayoutOrder, idx, `GetChildren()[{idx}] LayoutOrder`)
				end
			end,
			textSynchronized = function(state, sut)
				sert.eq(sut.box.Text, state.expectedText, "box.Text")
				sert.eq(sut.textSig:peek(), state.expectedText, "textSig")
				sert.eq(sut.propText:peek(), state.expectedText, "propText")
			end,
			attrSynchronized = function(state, sut)
				sert.eq(sut.box:GetAttribute("Score"), state.expectedAttr, "Score attr")
				sert.eq(sut.attrSig:peek(), state.expectedAttr, "attrSig")
				sert.eq(sut.propAttr:peek(), state.expectedAttr, "propAttr")
			end,
			tagsSynchronized = function(state, sut)
				sert.eq(sut.box:HasTag("Flag"), state.expectedFlag, "Flag tag")
				sert.eq(sut.tagBool:peek(), state.expectedFlag, "tagBool")
				sert.eq(sut.propFlag:peek(), state.expectedFlag, "propFlag")
				for _, t in { "A", "B", "C" } do
					const inSet = table.find(state.expectedSet, t) ~= nil
					sert.eq(sut.box:HasTag(t), inSet, `tag {t}`)
				end
			end,
		},
	},
	{
		runs = 120,
		length = 14,
		exhaustive = { size = 2 },
	}
)

test("edit · a later edit replaces a property's binding instead of stacking it", function()
	const first = Flux.signal(1)
	const second = Flux.signal(0.5)
	local frame
	const s = Flux.scope(function()
		frame = Flux.new("Frame")({ BackgroundTransparency = first })
	end)
	flush()
	expect.near(frame.BackgroundTransparency, 1, nil, "first binding applied")

	-- static override releases the first binding
	Flux.edit(frame)({ BackgroundTransparency = 0 })
	first:set(0.75)
	flush()
	expect.near(frame.BackgroundTransparency, 0, nil, "static override sticks after the old source changes")

	-- node override replaces, and the older source stays released
	Flux.edit(frame)({ BackgroundTransparency = second })
	flush()
	expect.near(frame.BackgroundTransparency, 0.5, nil, "node override applied")
	first:set(0.25)
	second:set(0.4)
	flush()
	expect.near(frame.BackgroundTransparency, 0.4, nil, "only the newest binding drives the property")

	-- a getter override replaces the node and disposes on the next override
	local getterRuns = 0
	Flux.edit(frame)({
		BackgroundTransparency = function()
			getterRuns += 1
			return second() / 2
		end,
	})
	flush()
	expect.near(frame.BackgroundTransparency, 0.2, nil, "getter override applied")
	Flux.edit(frame)({ BackgroundTransparency = 0.9 })
	const runsAtOverride = getterRuns
	second:set(0.1)
	flush()
	expect.near(frame.BackgroundTransparency, 0.9, nil, "static override replaced the getter")
	expect.eq(getterRuns, runsAtOverride, "the replaced getter node was disposed, not recomputed")

	s:Destroy()
end)

test("edit · CornerRadius with an explicit side replaces a bound CornerRadius", function()
	const radius = Flux.signal(UDim.new(0, 8))
	local corner: any
	const s = Flux.scope(function()
		corner = Flux.new("UICorner")({ CornerRadius = radius })
	end)
	flush()
	expect.eq(corner.CornerRadius, UDim.new(0, 8), "binding applied")

	Flux.edit(corner)({ CornerRadius = UDim.new(0, 4), TopLeftRadius = UDim.new(0, 2) })
	const after = corner.CornerRadius
	radius:set(UDim.new(0, 20))
	flush()
	expect.eq(corner.CornerRadius, after, "the old source no longer writes CornerRadius")
	expect.eq(corner.TopLeftRadius, UDim.new(0, 2), "explicit side stays")
	expect.eq(corner.BottomRightRadius, UDim.new(0, 4), "other sides keep the edited radius")
	s:Destroy()
end)

test("edit · one that waits in a ref and then fails leaves an edit in progress alone", function()
	const waiting = Instance.new("Frame")
	const frame = Instance.new("Frame")
	const label = Instance.new("TextLabel")
	label.Name = "Label"
	label.Parent = frame
	const thread = coroutine.create(function()
		Flux.edit(waiting)({
			Flux.ref(function()
				coroutine.yield()
				error("late")
			end),
		})
	end)
	coroutine.resume(thread)

	-- Headless property listeners run at once, so the failing ref resumes while `frame` is being edited.
	frame:GetPropertyChangedSignal("ZIndex"):Once(function()
		coroutine.resume(thread)
	end)
	Flux.edit(frame)({
		ZIndex = 5,
		{ Name = "Edited", LayoutOrder = 3 },
		Flux.Find.Child "Label" { Name = "Found", LayoutOrder = 8 },
	})
	expect.eq(frame.Name, "Edited", "outer edit keeps its properties")
	expect.eq(label.Name, "Found", "nested edit keeps Name")
	expect.eq(label.LayoutOrder, 8, "nested edit keeps LayoutOrder")
	frame:Destroy()
	waiting:Destroy()
end)

test("edit · attribute and Parent overrides replace their bindings", function()
	const score = Flux.signal(1)
	const p1 = Instance.new("Folder")
	const p2 = Instance.new("Folder")
	const parent = Flux.signal(p1)
	local frame
	const s = Flux.scope(function()
		frame = Flux.new("Frame")({ Flux.attr("Score", score), Parent = parent })
	end)
	flush()
	expect(frame:GetAttribute("Score") == 1 and frame.Parent == p1, "initial attribute and Parent bound")

	Flux.edit(frame)({ Flux.attr("Score", 7), Parent = p2 })
	score:set(2)
	parent:set(p1)
	flush()
	expect.eq(frame:GetAttribute("Score"), 7, "static attribute override sticks")
	expect(frame.Parent == p2, "static Parent override sticks")

	s:Destroy()
	p1:Destroy()
	p2:Destroy()
end)

test("edit · a replaced binding's original cleanup stays safe to run", function()
	const first = Flux.signal("a")
	const second = Flux.signal("b")
	const label = Instance.new("TextLabel")
	const s1 = Flux.scope(function()
		Flux.edit(label)({ Text = first })
	end)
	const s2 = Flux.scope(function()
		Flux.edit(label)({ Text = second })
	end)
	flush()
	expect.eq(label.Text, "b", "override applied")
	-- disposing the original edit must not release the newer binding
	s1:Destroy()
	second:set("c")
	flush()
	expect.eq(label.Text, "c", "newer binding survives the older edit's cleanup")
	s2:Destroy()
	second:set("d")
	flush()
	expect.eq(label.Text, "c", "binding released with its own edit")
	label:Destroy()
end)

-- Find ----------------------------------------------------------------------------------------------------------------

const function make(class: string, name: string, parent: Instance?): Instance
	const inst = Instance.new(class)
	inst.Name = name
	inst.Parent = parent
	return inst
end

test("find.parent · a selector miss warns without erroring", function()
	const orphan = Instance.new("Folder")
	const warned = env.warnings(function()
		Flux.edit(orphan)({ Find.Parent()({ Name = "target" }) })
	end)
	expect.eq(warned[1], "[Flux] Instance expected for a Find selector, got nil", "a miss warns")
	expect.eq(orphan.Name, "Folder", "and applies nothing")
	orphan:Destroy()
end)

const walkPath = Find.Path("")({})[2]

test("find.path · walks dot-separated child names", function()
	const root = make("Folder", "Root")
	const a = make("Folder", "A", root)
	const b = make("Folder", "B", a)
	make("Folder", "Decoy", root)

	expect(walkPath(root, "A.B") == b, "descends two named segments")
	expect(walkPath(root, "A") == a, "resolves a single segment")
	expect(walkPath(root, "A.Missing") == nil, "returns nil when a segment misses")
	expect(walkPath(root, "Missing.B") == nil, "returns nil when the first segment misses")
	root:Destroy()
end)

test("find.path · Parent and ^ segments climb, empty segments are skipped", function()
	const root = make("Folder", "Root")
	const a = make("Folder", "A", root)
	const b = make("Folder", "B", a)

	expect(walkPath(b, "Parent") == a, "'Parent' climbs one level")
	expect(walkPath(b, "^.^") == root, "'^' chains climb multiple levels")
	expect(walkPath(b, "^.B") == b, "climb then descend round-trips")
	expect(walkPath(root, "^") == nil, "climbing past a nil Parent returns nil")
	expect(walkPath(root, "") == root, "empty path resolves to the instance itself")
	expect(walkPath(root, ".A..B.") == b, "stray dots are skipped, not treated as misses")
	root:Destroy()
end)

test("find · each selector resolves its target through Flux.edit and applies props to it alone", function()
	const screen = make("ScreenGui", "Grand")
	const mid = make("Folder", "Mid", screen)
	const a = make("Frame", "A", mid)
	const b = make("Frame", "B", a)
	const label = make("TextLabel", "Label", mid)
	const button = make("TextButton", "Button", mid)
	const boxed1, boxed2 = make("Frame", "Boxed", mid), make("Frame", "Boxed", mid)
	const unboxed = make("Frame", "Unboxed", mid)
	const guis = { a, b, label, button, boxed1, boxed2, unboxed } :: { any }

	const cases = {
		{ "Child", Find.Child("A"), mid, { a } },
		{ "ChildClass", Find.ChildClass("TextLabel"), mid, { label } },
		{ "ChildIsA", Find.ChildIsA("GuiButton"), mid, { button } },
		{ "Descendant", Find.Descendant("B"), screen, { b } },
		{ "Path", Find.Path("A.B"), mid, { b } },
		{ "Path climbing", Find.Path("^.^.Label"), b, { label } },
		{ "QueryFirst", Find.QueryFirst("#Boxed"), mid, { boxed1 } },
		{ "Query", Find.Query("#Boxed"), mid, { boxed1, boxed2 } },
	}
	for i, case in cases do
		const name, selector, from, targets = case[1], case[2], case[3], case[4]
		Flux.edit(from)({ selector({ LayoutOrder = i }) })
		for _, gui in guis do
			const hit = table.find(targets, gui) ~= nil
			expect((gui.LayoutOrder == i) == hit, `{name}: {gui.Name} {if hit then "applied" else "untouched"}`)
		end
	end

	Flux.edit(b)({ Find.Ancestor("Mid")({ Name = "MidRenamed" }) })
	expect(mid.Name == "MidRenamed" and screen.Name == "Grand", "Ancestor: the named ancestor, not another")
	Flux.edit(b)({ Find.Parent()({ Name = "ARenamed" }) })
	expect(a.Name == "ARenamed", "Parent: the direct parent")
	for _, selector in { Find.AncestorClass("ScreenGui"), Find.AncestorIsA("LayerCollector") } do
		screen.Enabled = true
		Flux.edit(b)({ selector({ Enabled = false }) })
		expect(screen.Enabled == false, "AncestorClass / AncestorIsA (inherited) resolve the ScreenGui")
	end
	screen:Destroy()
end)

-- Split ---------------------------------------------------------------------------------------------------------------

test("split · separates named keys from everything else", function()
	const size = Flux("md")
	const child = {}
	const event = Flux.changed("Name", function() end)
	const function onClick() end
	const input = { variant = "filled", size = size, onClick = onClick, Name = "Save", [1] = child, [2] = event }

	const own, rest = Flux.split(input, { "variant", "size", "onClick" })
	expect(own.variant == "filled" and own.size == size and own.onClick == onClick, "named keys move by reference")
	expect(own.Name == nil and own[1] == nil, "nothing else lands in the named group")
	expect(
		rest.Name == "Save" and rest[1] == child and rest[2] == event,
		"instance props, children and directives stay in the rest"
	)
	expect(rest.variant == nil and rest.size == nil, "named keys leave the rest")
	expect(input.variant == "filled" and own ~= input and rest ~= input, "the input is left untouched")
end)

test("split · takes schemas and several groups, first group wins", function()
	const DEFAULTS = { label = "", disabled = false }
	const style, own, rest = Flux.split(
		{ label = "Row", color = "red", disabled = true, Name = "Item" },
		{ "color", "label" },
		DEFAULTS
	)
	expect(style.color == "red" and style.label == "Row", "the first group takes the keys it names")
	expect(own.disabled == true and own.label == nil, "a schema names the second group; label was already claimed")
	expect(rest.Name == "Item" and rest.label == nil, "the rest gets what no group named")
end)

test("split · a nil props table yields empty groups", function()
	const own, rest = Flux.split(nil, { "a" })
	expect(next(own) == nil and next(rest) == nil, "both tables are empty")
	const onlyRest = Flux.split({ a = 1 })
	expect(onlyRest.a == 1, "with no groups, everything is the rest")
end)

test("prop and own · schema freezing, merging, and schema-driven split", function()
	const SINGLE = Flux.own({
		label = Flux.prop() :: string,
		disabled = Flux.prop() :: boolean?,
	})
	expect(SINGLE.label == true and SINGLE.disabled == true and table.isfrozen(SINGLE), "1-arg own freezes schema")

	const EXT = Flux.own(SINGLE, {
		searchable = Flux.prop() :: boolean?,
	})
	expect(EXT.label == true and EXT.disabled == true and EXT.searchable == true, "own merges schema keys")
	expect(table.isfrozen(EXT), "own freezes the merged schema")

	const own, rest = Flux.split({ label = "Find", searchable = true, Name = "SearchBox" }, EXT)
	expect(own.label == "Find" and own.searchable == true and own.Name == nil, "schema keys split into own")
	expect(rest.Name == "SearchBox" and rest.label == nil and rest.searchable == nil, "remaining keys land in rest")
end)

test("edit · LayoutOrder model/node pinning, Find numeric ordering, and Flux.ref post-children ordering", function()
	const orderNode = Flux.signal(0)
	const c1 = Flux.new("Frame")({ Name = "C1", LayoutOrder = orderNode })
	const c2 = Flux.new("Frame")({ Name = "C2" })
	const parent = Flux.new("Frame")({ Flux.list(), c1, c2 })
	flush()
	expect(
		c1.LayoutOrder == 0 and c2.LayoutOrder == 1,
		"reactive LayoutOrder=0 is pinned and not overwritten by auto-numbering"
	)
	parent:Destroy()

	const modelOrder = Flux.signal(0)
	const m1 = Flux.new("Frame")({ Name = "M1", LayoutOrder = Flux.model(modelOrder) })
	const m2 = Flux.new("Frame")({ Name = "M2" })
	const parent2 = Flux.new("Frame")({ Flux.list(), m1, m2 })
	flush()
	expect(m1.LayoutOrder == 0 and m2.LayoutOrder == 1, "Flux.model LayoutOrder=0 is pinned and not overwritten")
	parent2:Destroy()

	local refSawChild = false
	local foundChild = false
	local refCleaned = false
	const host = Flux.new("Frame")({
		[0] = Flux.list(),
		[10] = Flux.new("TextLabel")({ Name = "Second" }),
		[2] = Flux.new("TextLabel")({ Name = "Target", Text = "Initial" }),
		[5] = Flux.Find.Child("Target")({ Text = "Hydrated" }),
		Flux.ref(function(inst: Instance)
			const target = inst:FindFirstChild("Target") :: TextLabel?
			refSawChild = target ~= nil
			foundChild = target ~= nil and target.Text == "Hydrated"
			return function()
				refCleaned = true
			end
		end),
	})
	expect(refSawChild and foundChild, "Flux.ref runs after numeric children and Find selectors")
	expect(
		(host:FindFirstChild("Target") :: TextLabel).LayoutOrder == 1
			and (host:FindFirstChild("Second") :: TextLabel).LayoutOrder == 2,
		"sparse numeric child keys sort in ascending order"
	)
	host:Destroy()
	expect(refCleaned, "Flux.ref cleanup function runs on Destroy")

	const auto1 = Flux.new("Frame")({ BackgroundTransparency = 0 })
	const auto2 = Flux.new("Frame")({ BackgroundTransparency = Flux.signal(0.5) })
	const auto3 = Flux.new("Frame")({ Visible = Flux.model(Flux.signal(true)) })
	const autoHost = Flux.new("Frame")({ Flux.list(), auto1, auto2, auto3 })
	flush()
	expect(
		auto1.LayoutOrder == 1 and auto2.LayoutOrder == 2 and auto3.LayoutOrder == 3,
		"non-LayoutOrder zero/node/model properties do not pin LayoutOrder=0"
	)
	autoHost:Destroy()

	const preTagged = Instance.new("Folder")
	const tagSig = Flux.signal(1 :: any)
	Flux.edit(preTagged)({ Flux.tag("Preexisting", Flux.model(tagSig)) })
	expect(tagSig:peek() == true, "Flux.tag model normalizes initial HasTag boolean")
	preTagged:Destroy()

	const childA = Instance.new("Frame")
	const childB = Instance.new("Frame")
	const childC = Instance.new("Frame")
	const dynChildren = Flux.signal({ childA, childB } :: any)
	const dynHost = Flux.new("Frame")({ dynChildren })
	flush()
	expect(childA.Parent == dynHost and childB.Parent == dynHost, "initial 2 children mounted")
	dynChildren:set({ childA, childC })
	flush()
	expect(
		childA.Parent == dynHost and childB.Parent == nil and childC.Parent == dynHost,
		"2-to-2 swap keeps shared child and unparents removed child"
	)
	dynChildren:set({ childA })
	flush()
	expect(childA.Parent == dynHost and childC.Parent == nil, "2-to-1 table keeps remaining child")
	dynChildren:set(childC)
	flush()
	expect(childA.Parent == nil and childC.Parent == dynHost, "table-to-Instance unparents old child")
	dynHost:Destroy()
	childA:Destroy()
	childB:Destroy()
	childC:Destroy()
end)

test("edit · defaults, scope cleanup, Parent/model replacement, tag refcounts, and invalid numeric keys", function()
	const scroll = Flux.new("ScrollingFrame")({})
	const box = Flux.new("TextBox")({})
	const label = Flux.new("TextLabel")({})
	expect(scroll.ScrollBarImageColor3 == Color3.new(0, 0, 0), "ScrollingFrame default ScrollBarImageColor3")
	expect(box.ClearTextOnFocus == false and box.Text == "", "TextBox default ClearTextOnFocus and empty Text")
	expect(label.Text == "" and label.TextColor3 == Color3.new(0, 0, 0), "TextLabel default Text and TextColor3")
	scroll:Destroy()
	box:Destroy()
	label:Destroy()

	-- Instance created inside Flux.scope is destroyed when scope tears down
	local scopedFrame: Frame = nil :: any
	const sc = Flux.scope(function()
		scopedFrame = Flux.new("Frame")({ Parent = workspace })
	end)
	expect(scopedFrame.Parent == workspace, "scoped Frame mounted")
	sc:Destroy()
	expect(scopedFrame.Parent == nil, "scope teardown destroys created Instance")

	-- Replacing reactive Parent with static Parent releases reactive Parent binding
	const folderA = Instance.new("Folder")
	const folderB = Instance.new("Folder")
	const folderC = Instance.new("Folder")
	folderA.Parent = workspace
	folderB.Parent = workspace
	folderC.Parent = workspace
	const parentSig = Flux.signal(folderA :: Instance?)
	const movable = Flux.new("Frame")({ Parent = parentSig })
	expect(movable.Parent == folderA, "initial reactive Parent")
	Flux.edit(movable)({ Parent = folderB })
	parentSig:set(folderC)
	flush()
	expect(movable.Parent == folderB, "static Parent edit releases prior reactive Parent binding")
	movable:Destroy()
	folderA:Destroy()
	folderB:Destroy()
	folderC:Destroy()

	-- Replacing Flux.model binding with static property releases model binding
	const modelSig = Flux.signal("initial")
	const inputBox = Flux.new("TextBox")({ Parent = workspace, Text = Flux.model(modelSig) })
	Flux.edit(inputBox)({ Text = "locked" })
	inputBox.Text = "userTyped"
	settle()
	expect(modelSig:peek() == "initial", "static edit releases prior two-way Flux.model listener")
	modelSig:set("fromSignal")
	flush()
	expect(inputBox.Text == "userTyped", "static edit releases prior two-way Flux.model writer")
	local activeChanges = 0
	Flux.edit(inputBox)({
		Flux.changed("Active", function()
			activeChanges += 1
		end),
	})
	inputBox.Active = not inputBox.Active
	settle()
	expect(activeChanges == 1, "Flux.changed connects Active property listener")
	inputBox:Destroy()

	-- Multi-source tag refcounting across 3 sources
	const tagHost = Flux.new("Folder")({ Parent = workspace })
	const t1 = Flux.signal(true)
	const t2 = Flux.signal(true)
	const t3 = Flux.signal(true)
	Flux.edit(tagHost)({
		Flux.tag({ Flux.pick(t1, "SharedTag", nil), Flux.pick(t2, "SharedTag", nil), Flux.pick(t3, "SharedTag", nil) }),
	})
	expect(tagHost:HasTag("SharedTag"), "tag added when 3 sources claim it")
	t1:set(false)
	flush()
	expect(tagHost:HasTag("SharedTag"), "tag stays when 2 of 3 sources still claim it")
	t2:set(false)
	flush()
	expect(tagHost:HasTag("SharedTag"), "tag stays when 1 of 3 sources still claims it")
	t3:set(false)
	flush()
	expect(not tagHost:HasTag("SharedTag"), "tag removed once all 3 sources release it")

	-- Flux.Defaults base tables and scoped cleanup of function-form tags/attrs
	expect(
		Flux.Defaults.Frame.BorderSizePixel == 0
			and Flux.Defaults.ScrollingFrame.ScrollBarImageColor3 == Color3.new(0, 0, 0)
			and Flux.Defaults.TextBox.ClearTextOnFocus == false
			and Flux.Defaults.TextBox.Text == "",
		"Flux.Defaults populates guiBase and textBase overrides"
	)
	const dynSig = Flux.signal(true)
	local dynFolder: Folder = nil :: any
	const dynScope = Flux.scope(function()
		dynFolder = Flux.new("Folder")({
			Flux.tag({
				DynTag = function()
					return dynSig()
				end,
				function()
					return if dynSig() then "ArrTag" else nil
				end,
			}),
			Flux.attr("DynNum", function()
				return if dynSig() then 10 else 20
			end),
		})
	end)
	expect(
		dynFolder:HasTag("DynTag") and dynFolder:HasTag("ArrTag") and dynFolder:GetAttribute("DynNum") == 10,
		"initial function-form tags and attr applied"
	)
	dynScope:Destroy()
	dynSig:set(false)
	flush()
	expect(
		dynFolder:HasTag("DynTag") and dynFolder:HasTag("ArrTag") and dynFolder:GetAttribute("DynNum") == 10,
		"scope teardown stops reactive tag and attr effects while leaving last applied tags in place"
	)
	dynFolder:Destroy()

	-- Non-integer numeric key is not treated as an integer child key
	const fracOk = pcall(function()
		Flux.edit(tagHost)({ [1.5] = "invalid" :: any })
	end)
	expect(not fracOk, "fractional numeric key falls through instead of acting as child index")
	tagHost:Destroy()
end)

test(
	"mount · mounts returned instances and portals without owning target; target destroy and unmount clean up",
	function()
		expectError(function()
			Flux.mount("not a function" :: any)
		end, "Flux.mount expects a function")
		expectError(function()
			Flux.mount(function()
				return nil
			end, 123 :: any)
		end, "Flux.mount expects an Instance target")

		const target = Instance.new("Folder")
		target.Name = "MountTarget"
		const tick = Flux.signal(0)
		local runs, cleanups = 0, 0
		const rawChild = Instance.new("Folder")
		rawChild.Name = "RawChild"

		const unmount = Flux.mount(function()
			Flux.effect(function()
				tick()
				runs += 1
			end)
			Flux.cleanup(function()
				cleanups += 1
			end)
			return {
				Flux.new("Frame")({ Name = "MountedCard" }),
				rawChild,
			}
		end, target)

		flush()
		expect(
			target:FindFirstChild("MountedCard") ~= nil and rawChild.Parent == target and runs == 1,
			"mount parents returned Flux and raw instances into target and runs scoped effects"
		)

		tick:set(1)
		flush()
		expect(runs == 2, "mounted effects stay active while mounted")

		unmount()
		unmount()
		tick:set(2)
		flush()
		expect(
			cleanups == 1 and runs == 2 and target:FindFirstChild("MountedCard") == nil and rawChild.Parent == nil,
			"idempotent unmount destroys mounted scope and raw instances while sparing target"
		)
		target:Destroy()

		-- Target destruction automatically unmounts
		const autoTarget = Instance.new("Folder")
		local autoRuns, autoCleanups = 0, 0
		const autoSig = Flux.signal(1)
		Flux.mount(function()
			Flux.effect(function()
				autoSig()
				autoRuns += 1
			end)
			Flux.cleanup(function()
				autoCleanups += 1
			end)
			return Flux.new("Frame")({ Name = "AutoChild" })
		end, autoTarget)
		flush()
		autoTarget:Destroy()
		autoSig:set(2)
		flush()
		expect(autoCleanups == 1 and autoRuns == 1, "destroying target automatically unmounts scope and stops effects")

		-- Mounting with nil target mounts returned nested/top-level portals
		const overlay = Instance.new("Folder")
		overlay.Name = "Overlay"
		const modal = Instance.new("Frame")
		modal.Name = "Modal"
		const unmountNil = Flux.mount(function()
			return {
				Flux.portal(overlay, modal),
			}
		end)
		expect(modal.Parent == overlay, "mount with nil target activates returned portals")
		unmountNil()
		expect(modal.Parent == nil, "unmount clears top-level portals without destroying overlay")
		overlay:Destroy()
	end
)

test("portal · mounts static, reactive target, conditional, and array children safely", function()
	expectError(function()
		Flux.portal(123 :: any, {})
	end, "Flux.portal expects an Instance")

	const overlayA = Instance.new("Folder")
	overlayA.Name = "OverlayA"
	const overlayB = Instance.new("Folder")
	overlayB.Name = "OverlayB"

	const targetSig = Flux.signal(overlayA :: Instance?)
	const showModal = Flux.signal(true)

	const portaledStatic = Instance.new("Frame")
	portaledStatic.Name = "PortaledStatic"
	const condModal = Instance.new("Frame")
	condModal.Name = "CondModal"
	const arrayBadge = Instance.new("Frame")
	arrayBadge.Name = "ArrayBadge"
	const inlineChild = Instance.new("Frame")
	inlineChild.Name = "InlineChild"

	const arrayPortalChild = Flux.new("Frame")({ Name = "ArrayPortalChild" })
	const dynArray = Flux.computed(function()
		return {
			inlineChild,
			Flux.portal(overlayB, arrayPortalChild),
		}
	end)

	const host = Flux.new("Frame")({
		Name = "Host",
		Flux.portal(overlayA, portaledStatic),
		Flux.show(showModal, function()
			return Flux.portal(targetSig, {
				condModal,
				Flux.portal(overlayB, arrayBadge),
			})
		end),
		dynArray,
	})
	flush()

	expect(
		portaledStatic.Parent == overlayA and host:FindFirstChild("PortaledStatic") == nil,
		"portal in children mounts into target instead of host"
	)
	expect(condModal.Parent == overlayA, "conditional portal mounts to reactive target A")
	expect(arrayBadge.Parent == overlayB, "nested portal mounts to its own target B")
	expect(
		inlineChild.Parent == host and overlayB:FindFirstChild("ArrayPortalChild") ~= nil,
		"array child mixes normal instances into host and portals into target"
	)

	targetSig:set(overlayB)
	flush()
	expect(condModal.Parent == overlayB, "reactive portal target switch moves child cleanly")

	targetSig:set(nil)
	flush()
	expect(condModal.Parent == nil, "nil reactive target unparents portal children cleanly")

	targetSig:set(overlayA)
	flush()
	expect(condModal.Parent == overlayA, "non-nil reactive target remounts portal children")

	showModal:set(false)
	flush()
	expect(
		condModal.Parent == nil and arrayBadge.Parent == nil,
		"falsy show unmounts conditional portal and nested portal"
	)

	host:Destroy()
	flush()
	expect(
		portaledStatic.Parent == nil and overlayB:FindFirstChild("ArrayPortalChild") == nil,
		"destroying host unparents all portaled children without destroying targets"
	)

	-- Destroying portal target cleans up without throwing
	const ephemeral = Instance.new("Folder")
	const orphan = Instance.new("Frame")
	const s = Flux.scope(function()
		Flux.new("Frame")({
			Flux.portal(ephemeral, orphan),
		})
	end)
	expect(orphan.Parent == ephemeral, "mounted into ephemeral target")
	ephemeral:Destroy()
	s:Destroy()

	-- Invalid runtime target warns cleanly
	const badTarget = Flux.signal("bad" :: any)
	local badHost: any = nil
	const warnings = env.warnings(function()
		badHost = Flux.new("Frame")({
			Flux.portal(badTarget, Instance.new("Frame")),
		})
		flush()
	end)
	expect(
		#warnings == 1
			and string.find(warnings[1], "Flux.portal target must resolve to an Instance or nil", 1, true) ~= nil,
		"invalid runtime portal target reports error"
	)
	badHost:Destroy()
	dynArray:Destroy()
	portaledStatic:Destroy()
	condModal:Destroy()
	arrayBadge:Destroy()
	inlineChild:Destroy()
	arrayPortalChild:Destroy()
	orphan:Destroy()
	overlayA:Destroy()
	overlayB:Destroy()
end)

test("split · Flux.prop(default) fills missing or nil values while preserving false", function()
	const SCHEMA = Flux.own({
		gap = Flux.prop(16),
		visible = Flux.prop(false),
		enabled = Flux.prop(true),
		label = Flux.prop() :: string?,
	})

	const own1, rest1 = Flux.split({ label = "Hi", enabled = false, Name = "Card" }, SCHEMA)
	expect(
		own1.gap == 16
			and own1.visible == false
			and own1.enabled == false
			and own1.label == "Hi"
			and rest1.Name == "Card",
		"single-group split applies defaults for missing keys and keeps explicit false"
	)

	const ownNil = Flux.split(nil :: any, SCHEMA)
	expect(
		ownNil.gap == 16 and ownNil.visible == false and ownNil.enabled == true and ownNil.label == nil,
		"single-group split applies defaults when props is nil"
	)

	const SCHEMA_B = {
		gap = Flux.prop(99),
		tone = Flux.prop("solid"),
	}
	const g1, g2, gRest = Flux.split({ enabled = false, Name = "Multi" } :: any, SCHEMA, SCHEMA_B)
	expect(
		g1.gap == 16 and g1.enabled == false and g2.gap == nil and g2.tone == "solid" and gRest.Name == "Multi",
		"multi-group split applies schema defaults per group without stealing prior owner's key"
	)
end)

test("merge · merges tables rightmost-first into a frozen snapshot", function()
	expectError(function()
		Flux.merge({}, 123 :: any)
	end, "Flux.merge expects tables or nil")

	const base = { gap = 8, label = "Default", "a", "b" }
	const store = Flux.store({ gap = 12, accent = "blue" })
	const overrides: { [any]: any } = { label = "Custom" }

	const merged = Flux.merge(nil, base, store, nil, overrides)
	expect(table.isfrozen(merged), "merged result is eagerly frozen")
	expect(
		merged.gap == 12 and merged.label == "Custom" and merged.accent == "blue",
		"rightmost non-nil values override earlier tables"
	)
	expect(#merged == 2 and merged[1] == "a" and merged[2] == "b", "array elements copied rightmost-first")

	overrides.label = "Updated"
	store.gap = 24
	expect(
		merged.label == "Custom" and merged.gap == 12,
		"eager merge snapshot is unaffected by later source mutations"
	)

	expect(not pcall(function()
		(merged :: any).gap = 0
	end), "merged table is frozen / read-only")

	const cloned = Flux.split(merged)
	expect(
		not table.isfrozen(cloned) and getmetatable(cloned) == nil and cloned.gap == 12 and cloned.label == "Custom",
		"1-arg Flux.split clones a frozen merged table into a plain writable table"
	)

	const frame = Flux.new("Frame")(Flux.merge({ Name = "Base", ZIndex = 1 }, { ZIndex = 5 }))
	expect(frame.Name == "Base" and frame.ZIndex == 5, "Flux.new applies merged property tables")
	frame:Destroy()
	Flux.dispose(store)
end)

test("edit · forKey and forValue reorder updates auto LayoutOrder while preserving static 0 and 10 pins", function()
	const pinZero = Flux.new("Frame")({ Name = "PinZero", LayoutOrder = 0 })
	const pinTen = Flux.new("Frame")({ Name = "PinTen", LayoutOrder = 10 })
	const rows = Flux.signal({ { id = "a" }, { id = "b" } })
	const vals = Flux.signal({ "x", "y" })

	const container = Flux.new("Frame")({
		Flux.list(),
		pinZero,
		Flux.forKey(rows, function(item)
			return item.id
		end, function(_idx, item)
			return Flux.new("Frame")({ Name = `k_{item:peek().id}` })
		end),
		Flux.forValue(vals, function(_idx, label)
			return Flux.new("Frame")({ Name = `v_{label}` })
		end),
		pinTen,
	})
	flush()

	const ka = container:FindFirstChild("k_a") :: Frame
	const kb = container:FindFirstChild("k_b") :: Frame
	const vx = container:FindFirstChild("v_x") :: Frame
	const vy = container:FindFirstChild("v_y") :: Frame
	expect(
		pinZero.LayoutOrder == 0
			and pinTen.LayoutOrder == 10
			and ka.LayoutOrder == 1
			and kb.LayoutOrder == 2
			and vx.LayoutOrder == 3
			and vy.LayoutOrder == 4,
		`initial LayoutOrder pins and auto-order ({ka.LayoutOrder},{kb.LayoutOrder},{vx.LayoutOrder},{vy.LayoutOrder})`
	)

	rows:set({ { id = "b" }, { id = "a" } })
	vals:set({ "y", "x" })
	flush()

	expect(
		pinZero.LayoutOrder == 0
			and pinTen.LayoutOrder == 10
			and kb.LayoutOrder == 1
			and ka.LayoutOrder == 2
			and vy.LayoutOrder == 3
			and vx.LayoutOrder == 4,
		`reordered LayoutOrder updates while static 0/10 pins stay untouched ({kb.LayoutOrder},{ka.LayoutOrder},{vy.LayoutOrder},{vx.LayoutOrder})`
	)

	container:Destroy()
	rows:Destroy()
	vals:Destroy()
end)

test(
	"mount · preserves caller-owned instances and unowned portals, supports nil-target conditional portals and reactive target switching",
	function()
		-- 1. Caller-owned instances and unowned portals survive unmount()
		const target = Instance.new("Folder")
		const overlay = Instance.new("Folder")
		const callerOwned = Instance.new("Frame")
		callerOwned.Name = "CallerOwned"
		callerOwned.Parent = target
		const callerOverlayItem = Instance.new("Frame")
		callerOverlayItem.Name = "CallerOverlayItem"
		callerOverlayItem.Parent = overlay

		const unmountOther = Flux.mount(function()
			return Flux.portal(overlay, Instance.new("Frame"))
		end, target)

		const ownedModal = Instance.new("Frame")
		ownedModal.Name = "OwnedModal"
		const unmountMain = Flux.mount(function()
			return {
				Flux.new("Frame")({ Name = "MountedChild" }),
				Flux.portal(overlay, ownedModal),
			}
		end, target)
		flush()
		expect(
			target:FindFirstChild("MountedChild") ~= nil
				and target:FindFirstChild("CallerOwned") == callerOwned
				and ownedModal.Parent == overlay
				and #overlay:GetChildren() == 3,
			"mounted children and portal coexist with caller-owned and external portal instances"
		)

		unmountMain()
		expect(
			target:FindFirstChild("MountedChild") == nil
				and callerOwned.Parent == target
				and ownedModal.Parent == nil
				and callerOverlayItem.Parent == overlay
				and #overlay:GetChildren() == 2,
			"unmount preserves caller-owned instances and unowned portals"
		)
		unmountOther()

		-- 2. Nil target mounts conditional Flux.show(..., portal)
		const showPortal = Flux.signal(true)
		const condModal = Instance.new("Frame")
		const unmountCond = Flux.mount(function()
			return Flux.show(showPortal, function()
				return Flux.portal(overlay, condModal)
			end)
		end)
		flush()
		expect(condModal.Parent == overlay, "nil-target mount activates conditional Flux.show portal")
		showPortal:set(false)
		flush()
		expect(condModal.Parent == nil, "toggling Flux.show off unmounts conditional portal")
		showPortal:set(true)
		flush()
		expect(condModal.Parent == overlay, "toggling Flux.show back on remounts conditional portal")
		unmountCond()
		expect(condModal.Parent == nil, "unmounting cleans up conditional portal")

		-- 3. Reactive target switching
		const targetA = Instance.new("Folder")
		const targetB = Instance.new("Folder")
		const targetSig = Flux.signal(targetA :: Instance?)
		const moving = Instance.new("Frame")
		moving.Name = "MovingChild"
		const sideModal = Instance.new("Frame")
		const unmountSwitch = Flux.mount(function()
			return {
				moving,
				Flux.portal(overlay, sideModal),
			}
		end, targetSig)
		flush()
		expect(moving.Parent == targetA and sideModal.Parent == overlay, "reactive mount targets A initially")

		targetSig:set(targetB)
		flush()
		expect(moving.Parent == targetB and sideModal.Parent == overlay, "reactive mount switches target to B")

		targetA:Destroy()
		expect(moving.Parent == targetB, "destroying old target A does not unmount target B")

		targetSig:set(nil)
		flush()
		expect(
			moving.Parent == nil and sideModal.Parent == nil,
			"switching reactive target to nil unparents mounted child and portal"
		)

		targetSig:set(targetB)
		flush()
		expect(
			moving.Parent == targetB and sideModal.Parent == overlay,
			"switching reactive target back from nil remounts child and portal"
		)

		unmountSwitch()
		expect(
			moving.Parent == nil and sideModal.Parent == nil,
			"unmount clears reactively mounted children and portals"
		)

		targetB:Destroy()
		target:Destroy()
		overlay:Destroy()
		condModal:Destroy()
		moving:Destroy()
		sideModal:Destroy()
		showPortal:Destroy()
		targetSig:Destroy()
	end
)

test("own · ignores nil schema arguments and rejects non-table inputs", function()
	const a = Flux.own({ alpha = Flux.prop() :: number })
	const b = Flux.own({ beta = Flux.prop() :: string })
	const combined = Flux.own(a, nil :: any, b)
	expect(
		combined.alpha == true and combined.beta == true and table.isfrozen(combined),
		"Flux.own skips nil gaps and freezes merged schema"
	)

	expectError(function()
		Flux.own(123 :: any)
	end)
	expectError(function()
		Flux.own(a, "invalid" :: any)
	end)
end)

test("prop & flags · Flux.prop clones plain defaults per split and Flags.defaults disables AutoButtonColor", function()
	const frozenDefault = table.freeze({ kept = true })
	const SCHEMA = Flux.own({
		items = Flux.prop({ "one" }),
		nested = Flux.prop({ inner = { count = 1 } }),
		frozen = Flux.prop(frozenDefault),
	})

	const first = Flux.split(nil :: any, SCHEMA)
	const second = Flux.split(nil :: any, SCHEMA)
	table.insert(first.items, "two")
	first.nested.inner.count = 99
	expect(#second.items == 1 and second.items[1] == "one", "plain array default is cloned per split")
	expect(second.nested.inner.count == 1, "nested plain table default is deep-cloned per split")
	expect(first.frozen == frozenDefault and second.frozen == frozenDefault, "frozen default keeps table identity")

	const prevDefaults = Flux.Flags.defaults
	Flux.Flags.defaults = false
	const rawBtn = Instance.new("TextButton")
	const rawAuto = rawBtn.AutoButtonColor
	rawBtn:Destroy()
	const fluxBtn = Flux.new("TextButton")({})
	expect(fluxBtn.AutoButtonColor == rawAuto, "Flags.defaults = false keeps engine default AutoButtonColor")
	fluxBtn:Destroy()
	Flux.Flags.defaults = prevDefaults
end)

test(
	"edit & split · diamond default cloning, non-table split args, Flux.tag model guard, and sorted deferred inits",
	function()
		-- 1. Diamond leaf default cloning preserves internal aliasing while isolating instances
		const leaf = { count = 1 }
		const SCHEMA = Flux.own({
			pair = Flux.prop({ left = leaf, right = leaf }),
		})
		const s1 = Flux.split(nil :: any, SCHEMA)
		const s2 = Flux.split(nil :: any, SCHEMA)
		expect(
			s1.pair.left == s1.pair.right and s1.pair.left ~= leaf,
			"diamond leaf aliases internally in cloned default"
		)
		s1.pair.left.count = 99
		expect(s2.pair.left.count == 1 and s2.pair.right.count == 1, "cloned diamond stays isolated across splits")

		-- 2. split degrades gracefully on non-table props and non-table key groups (returns {})
		const ownStr, restStr = Flux.split("not-a-table" :: any, { "a" })
		expect(next(ownStr) == nil and next(restStr) == nil, "non-table props splits into empty own and rest tables")
		const ownBadKey, restBadKey = Flux.split({ a = 1 }, 123 :: any)
		expect(next(ownBadKey) == nil and restBadKey.a == 1, "non-table key group returns empty own and preserves rest")
		const g1, g2, gRest = Flux.split({ a = 1, b = 2 }, 123 :: any, { "a" })
		expect(next(g1) == nil and g2.a == 1 and gRest.b == 2, "non-table multi-group skips bad group cleanly")

		-- 3. Flux.tag rejects bare Flux.model
		const tagNode = Flux.signal(true)
		const tagHost = Instance.new("Frame")
		expectError(function()
			Flux.edit(tagHost)({
				Flux.tag(Flux.model(tagNode) :: any),
			})
		end)
		tagHost:Destroy()
		tagNode:Destroy()

		-- 4. Reactive tag cleanup guard prevents updates after destroy
		const dynTag = Flux.signal("Alpha" :: any)
		const dynFrame = Flux.new("Frame")({
			Flux.tag(dynTag),
		})
		flush()
		expect(tagsOf(dynFrame) == "Alpha", "initial reactive tag applied")
		dynFrame:Destroy()
		dynTag:set("Beta")
		flush()
		dynTag:Destroy()

		-- 5. Dynamic Flux.portal invalid initial target warns without crashing constructor & cleans up
		const portalTarget = Flux.signal("bad-target" :: any)
		const modal = Instance.new("Frame")
		local host = nil :: any
		const warns = env.warnings(function()
			host = Flux.new("Frame")({
				Flux.portal(portalTarget, modal),
			})
			flush()
		end)
		expect(
			#warns >= 1 and modal.Parent == nil,
			"invalid initial dynamic portal target warns cleanly without throwing"
		)
		const validParent = Instance.new("Folder")
		portalTarget:set(validParent)
		flush()
		expect(modal.Parent == validParent, "valid dynamic target mounts portal after prior warning")
		host:Destroy()
		expect(modal.Parent == nil, "destroying host unmounts portal child")
		validParent:Destroy()
		modal:Destroy()
		portalTarget:Destroy()

		-- 6. Deterministic sorted init execution after Parent and cancellation on early Destroy
		const container = Instance.new("Folder")
		const order = {}
		const child = Flux.new("Frame")({
			Parent = container,
			[3] = function(inst)
				table.insert(order, `3:{inst.Parent == container}`)
			end,
			[1] = function(inst)
				table.insert(order, `1:{inst.Parent == container}`)
				inst:Destroy()
			end,
			[2] = function()
				table.insert(order, "2")
			end,
		})
		settle()
		expect(
			#order == 1 and order[1] == "1:true",
			"init callbacks run sorted after Parent and skip remaining if destroyed"
		)
		expect(child.Parent == nil, "child destroyed during init")
		container:Destroy()

		-- 7. Static property/attribute writes & Flux.new error cleanup isolate owner/untrack
		const leakProbe = Flux.signal(1)
		local leakedScopeCalls = 0
		const outer = Flux.scope(function()
			expectError(function()
				Flux.new("Frame")({
					Name = "Doomed",
					Flux.attr("Ready", true),
					Flux.clean(function()
						leakedScopeCalls += 1
					end),
					NoSuchPropertyForBoom = 123 :: any,
				})
			end)
		end)
		expect(leakedScopeCalls == 1, "throwing Flux.new runs Flux.clean synchronously without leaking")
		outer:Destroy()
		leakProbe:Destroy()
	end
)

test(
	"edit · tag refcounting/cleanup, nested Parent vs root Parent, nested action destroy guard, and split table props",
	function()
		-- 1. Shared tag refcounting across two separate reactive edits + double cleanup + reactive map Flux.tag
		const target = Instance.new("Frame")
		const tags1 = Flux.signal({ "Shared", "First" } :: any)
		const tags2 = Flux.signal({ "Shared" } :: any)
		const roleSig = Flux.signal(true)
		const sRole = Flux.scope(function()
			Flux.edit(target)({ Flux.tag("Role", roleSig) })
		end)
		Flux.edit(target)({ Flux.tag(tags1) })
		const c2 = Flux.scope(function()
			Flux.edit(target)({ Flux.tag(tags2) })
		end)
		flush()
		expect(
			target:HasTag("Shared") and target:HasTag("First") and target:HasTag("Role"),
			"initial overlapping tags applied"
		)

		roleSig:set(false)
		flush()
		expect(not target:HasTag("Role"), "reactive named Flux.tag removes tag when falsy")
		sRole:Destroy()
		roleSig:Destroy()

		tags1:set({})
		flush()
		expect(target:HasTag("Shared") and not target:HasTag("First"), "Shared tag kept while second claim remains")
		tags2:set({})
		flush()
		expect(not target:HasTag("Shared"), "Shared tag removed when final claim clears")
		c2:Destroy()
		c2:Destroy() -- idempotent double-destroy
		tags1:Destroy()
		tags2:Destroy()

		-- Destroying instance cleans up tagCounts safely
		const inst2 = Flux.new("Frame")({ Flux.tag({ "AutoClean" }) })
		expect(inst2:HasTag("AutoClean"))
		inst2:Destroy()
		expect(inst2.Parent == nil, "destroying tagged instance runs cleanup cleanly")

		-- 2. Nested Parent in child table honored when root omits Parent; root Parent wins when provided
		const nestParent = Instance.new("Folder")
		const rootParent = Instance.new("Folder")
		const usedNested = Flux.new("Frame")({
			{ Parent = nestParent, Flux.attr("NestedAttr", 1) },
			Flux.attr("Direct", "yes"),
		})
		expect(
			usedNested.Parent == nestParent
				and usedNested:GetAttribute("NestedAttr") == 1
				and usedNested:GetAttribute("Direct") == "yes",
			"nested Parent and merged nested Flux.attr apply when root omits Parent"
		)

		const rootWins = Flux.new("Frame")({
			Parent = rootParent,
			Flux.attr("NestedAttr", 9),
			{ Parent = nestParent, Flux.attr({ NestedAttr = 2, Extra = true }) },
		})
		expect(
			rootWins.Parent == rootParent
				and rootWins:GetAttribute("NestedAttr") == 9
				and rootWins:GetAttribute("Extra") == true,
			"root Parent and root Flux.attr override nested directives while preserving unoverridden attrs"
		)

		-- 3. Nested numeric action callback skipped if instance destroyed before settle()
		local ranAfterDestroy = false
		const ephemeral = Flux.new("Frame")({
			{
				function()
					ranAfterDestroy = true
				end,
			},
		})
		ephemeral:Destroy()
		settle()
		expect(not ranAfterDestroy, "deferred nested action skips cleanly when instance is destroyed early")

		-- 4. Flux.split treats non-PROP_DEFAULT literal tables as props, not defaulted schema specs
		const schema = { literalList = { "one", "two" }, flagged = { true }, opt = Flux.prop(42) }
		const matched, rest = Flux.split({ literalList = { "custom" }, extra = "x" }, schema)
		expect(
			matched.opt == 42 and matched.literalList[1] == "custom" and rest.extra == "x",
			"split preserves explicit table props and clones Flux.prop defaults"
		)

		target:Destroy()
		usedNested:Destroy()
		rootWins:Destroy()
		nestParent:Destroy()
		rootParent:Destroy()
	end
)

test("scope + Flux.clean tears down cleanly via scope:Destroy() or root:Destroy() without re-entrancy", function()
	local cleansA = 0
	const scopeA, rootA = Flux.scope(function(scope): Frame
		Flux.cleanup(function()
			cleansA += 1
		end)
		return Flux.new("Frame")({ Name = "ScopedA" })
	end)
	Flux.edit(rootA)({ Flux.clean(scopeA) })
	scopeA:Destroy()
	expect.eq(cleansA, 1, "scope:Destroy runs cleanup once")
	scopeA:Destroy()
	expect.eq(cleansA, 1, "repeated scope:Destroy is idempotent")

	local cleansB = 0
	const scopeB, rootB = Flux.scope(function(scope): Frame
		Flux.cleanup(function()
			cleansB += 1
		end)
		return Flux.new("Frame")({
			Name = "ScopedB",
			Flux.clean(scope),
		})
	end)
	rootB:Destroy()
	expect.eq(cleansB, 1, "root:Destroy tears down owning scope once even when Flux.clean is attached inside scope")
	scopeB:Destroy()
	expect.eq(cleansB, 1, "later scope:Destroy does not re-run cleanup")
end)

test("Flux.takeChildren extracts children cleanly without mutating frozen or plain props", function()
	const kidA = Flux.new("Frame")({ Name = "KidA" })
	const uiCorner = Flux.new("UICorner")({})
	const kidB = Flux.new("TextLabel")({ Name = "KidB" })
	const sigChild = Flux.signal(Flux.new("Frame")({ Name = "SigKid" }))

	const props = table.freeze({
		Name = "Wrapper",
		Size = UDim2.fromOffset(10, 10),
		uiCorner,
		kidA,
		{ kidB },
		sigChild,
	})
	const kids, rest = Flux.takeChildren(props, 5)
	expect(table.isfrozen(props), "input props table remains frozen and unmutated")
	expect.eq(#kids, 3, "extracts GuiObjects, nested child tables, and reactive nodes while keeping non-GuiObjects")
	expect(kids[1] == kidA and kids[2] == kidB and kids[3] == sigChild, "preserves extracted order")
	expect.eq(rest.Name, "Wrapper", "rest keeps string props")
	expect.eq(rest[1], uiCorner, "rest keeps non-GuiObject instances like UICorner")
	expect.eq(rest[2], nil, "rest removes extracted numeric children")
	expect.eq(kidA.LayoutOrder, 6, "GuiObject takes orderFrom + place")
	expect.eq(kidB.LayoutOrder, 7, "nested table child receives sequential orderFrom + place")

	const unorderedKids, unorderedRest = Flux.takeChildren(props)
	expect.eq(#unorderedKids, 3, "orderFrom = nil preserves nested child count")
	expect(type(unorderedKids[2]) == "table", "orderFrom = nil preserves nested table structure")
	expect.eq(unorderedRest.Name, "Wrapper", "orderFrom = nil keeps rest props")

	const emptyKids, emptyRest = Flux.takeChildren(nil)
	expect.eq(#emptyKids, 0, "nil props returns empty children list")
	expect.eq(next(emptyRest), nil, "nil props returns empty rest table")

	const infKid = Flux.new("Frame")({ Name = "InfKid" })
	const negInfKid = Flux.new("Frame")({ Name = "NegInfKid" })
	const infKids, infRest = Flux.takeChildren({ [math.huge] = infKid, [-math.huge] = negInfKid, kidA })
	expect.eq(#infKids, 1, "takeChildren ignores +-math.huge keys as integer children")
	expect(infRest[math.huge] == infKid and infRest[-math.huge] == negInfKid, "rest retains +-math.huge entries")

	expect(not pcall(function()
		Flux.new("Frame")({ [math.huge] = infKid })
	end), "Flux.new rejects math.huge key rather than treating it as a child")

	const SPLIT_OWN = Flux.own({
		label = Flux.prop() :: string,
		gap = Flux.prop(12),
		enabled = Flux.prop(true),
		tags = Flux.prop({ "a" }),
	})
	const rawInput = table.freeze({
		label = "Go",
		enabled = false,
		Name = "OwnTarget",
	})
	const splitA, restA = Flux.splitOwn(rawInput, SPLIT_OWN)
	expect.eq(splitA.label, "Go", "splitOwn extracts required own field")
	expect.eq(splitA.gap, 12, "splitOwn fills Flux.prop(default)")
	expect.eq(splitA.enabled, false, "splitOwn preserves explicit false over default true")
	expect.eq(restA.Name, "OwnTarget", "splitOwn forwards remaining props to rest")
	expect.eq(restA.label, nil, "splitOwn removes own keys from rest")
	table.insert(splitA.tags, "b")
	const splitB = Flux.splitOwn(rawInput, SPLIT_OWN)
	expect.eq(#splitB.tags, 1, "splitOwn clones plain table defaults per call")

	infKid:Destroy()
	negInfKid:Destroy()
	kidA:Destroy()
	uiCorner:Destroy()
	kidB:Destroy()
	sigChild():Destroy()
	sigChild:Destroy()
end)

test(
	"edit · reactive Flux.tag error is warned and recovered, and synchronous ChildAdded destroy unbinds Parent",
	function()
		const tagSig = Flux.signal("Init" :: any)
		const stubTags: { [string]: boolean } = {}
		const stub: any = {
			Destroying = {
				Once = function()
					return { Disconnect = function() end }
				end,
			},
			AddTag = function(_self: any, tag: any)
				if tag == "BadTag" then
					error("rejected tag")
				end
				stubTags[tag] = true
			end,
			RemoveTag = function(_self: any, tag: string)
				stubTags[tag] = nil
			end,
		}
		const scope = Flux.scope(function()
			Flux.edit(stub)({ Flux.tag(tagSig) })
		end)
		flush()
		expect(stubTags.Init == true, "initial tag applied")

		-- Falsy/non-string entries in reactive Flux.tag arrays are skipped cleanly
		tagSig:set({ false :: any, "Filtered" })
		flush()
		expect(stubTags.Filtered == true and stubTags.Init == nil, "reactive Flux.tag filters falsy entries cleanly")

		tagSig:set({ "BadTag" })
		const warnings = env.warnings(flush)
		expect(
			#warnings == 1 and string.find(warnings[1], "effect error", 1, true) ~= nil,
			"reactive Flux.tag error is caught and reported rather than swallowed"
		)

		tagSig:set("Recovered")
		flush()
		expect(stubTags.Recovered == true, "reactive Flux.tag recovers on subsequent valid write")
		scope:Destroy()
		tagSig:Destroy()

		const parentSig = Flux.signal(nil :: Instance?)
		local obsCount = 0
		parentSig:onObserved(function()
			obsCount += 1
		end)
		const host = Flux.new("Folder")({ Name = "SyncDestroyHost" })
		const conn = host.ChildAdded:Connect(function(child: Instance)
			child:Destroy()
		end)
		parentSig:set(host)
		const child = Flux.new("Frame")({ Parent = parentSig })
		flush()
		expect(obsCount == 0, "Parent binding unbinds when ChildAdded synchronously destroys child")
		conn:Disconnect()
		child:Destroy()
		host:Destroy()
		parentSig:Destroy()
	end
)

test("edit · takeChildren filtering + mixed orderFrom and tag model initial push", function()
	-- 1. takeChildren keeps Find selectors, directives, action functions, and plain prop tables in rest
	const kid = Flux.new("Frame")({ Name = "Kid" })
	const cond = Flux.signal(true)
	const dynKid = Flux.show(cond, function()
		return Flux.new("Frame")({ Name = "DynKid" })
	end)
	const findSel = Flux.Find.Child("Target")({ Visible = false })
	const attrDir = Flux.attr("Role", "Card")
	const actionFn = function(_inst: Instance) end
	const propBag = { BackgroundTransparency = 0.5 }
	const kids, rest = Flux.takeChildren({
		findSel,
		attrDir,
		actionFn,
		propBag,
		kid,
		dynKid,
		Name = "Root",
	}, 10)
	expect.eq(#kids, 2, "takeChildren extracts only GuiObjects and reactive children")
	expect(kids[1] == kid and kids[2] == dynKid, "extracted children preserve order")
	expect(
		rest[1] == findSel and rest[2] == attrDir and rest[3] == actionFn and rest[4] == propBag,
		"Find, directive, action, and prop table stay in rest"
	)
	expect.eq(kid.LayoutOrder, 11, "static child gets orderFrom + 1")

	const host = Flux.new("Frame")({ kids })
	flush()
	const dynInst = host:FindFirstChild("DynKid") :: GuiObject
	expect(dynInst ~= nil and dynInst.LayoutOrder == 12, "reactive child gets monotonic LayoutOrder after static child")
	host:Destroy()
	dynKid:Destroy()
	cond:Destroy()

	-- 2. Tag Flux.model(false) strips pre-existing tag cleanly (matching property/attribute model direction)
	const tagged = Instance.new("Folder")
	tagged:AddTag("Selected")
	const sel = Flux.signal(false)
	const s = Flux.scope(function()
		Flux.edit(tagged)({ Flux.tag("Selected", Flux.model(sel)) })
	end)
	expect(not tagged:HasTag("Selected") and sel:peek() == false, "tag model pushes initial false and strips tag")
	s:Destroy()
	tagged:Destroy()
	sel:Destroy()
end)

test(
	"edit · Flux.takeChildren orderFrom assigns monotonic LayoutOrder to nested static and reactive arrays",
	function()
		const kid1 = Flux.new("Frame")({ Name = "Kid1" })
		const kid2 = Flux.new("Frame")({ Name = "Kid2" })
		const explicitKid = Flux.new("Frame")({ Name = "ExplicitKid", LayoutOrder = 99 })
		const kid3 = Flux.new("Frame")({ Name = "Kid3" })
		const cond1 = Flux.signal(true)
		const cond2 = Flux.signal(true)
		const dyn1 = Flux.show(cond1, function()
			return Flux.new("Frame")({ Name = "Dyn1" })
		end)
		const dyn2 = Flux.show(cond2, function()
			return Flux.new("Frame")({ Name = "Dyn2" })
		end)
		const nestedFrozen = table.freeze({ kid1, kid2 })
		const deepNested = table.freeze({ [5] = kid3, [1] = dyn1, [3] = explicitKid })
		const props = table.freeze({
			nestedFrozen,
			deepNested,
			dyn2,
			Name = "OrderedHost",
		})
		const kids, rest = Flux.takeChildren(props, 10)
		expect(table.isfrozen(nestedFrozen) and table.isfrozen(deepNested), "nested arrays remain frozen and unmutated")
		expect.eq(#kids, 6, "flattens nested child arrays in deterministic key order")
		expect.eq(rest.Name, "OrderedHost", "string props remain in rest")
		expect.eq(kid1.LayoutOrder, 11, "first nested static child gets orderFrom + 1")
		expect.eq(kid2.LayoutOrder, 12, "second nested static child gets orderFrom + 2")
		expect.eq(explicitKid.LayoutOrder, 99, "non-zero LayoutOrder on nested static child is preserved")
		expect.eq(kid3.LayoutOrder, 15, "sorted nested static child gets monotonic slot after dyn1 and explicitKid")

		const host = Flux.new("Frame")({ kids })
		flush()
		const dyn1Inst = host:FindFirstChild("Dyn1") :: GuiObject
		const dyn2Inst = host:FindFirstChild("Dyn2") :: GuiObject
		expect(dyn1Inst ~= nil and dyn1Inst.LayoutOrder == 13, "nested reactive node gets sequential LayoutOrder (13)")
		expect(
			dyn2Inst ~= nil and dyn2Inst.LayoutOrder == 16,
			"trailing reactive node gets sequential LayoutOrder (16)"
		)

		host:Destroy()
		dyn1:Destroy()
		dyn2:Destroy()
		cond1:Destroy()
		cond2:Destroy()
	end
)

test("edit · Defaults, own, split, and takeChildren edge cases", function()
	-- 1. Defaults populated and applied by Flux.new
	expect(Flux.Defaults.Frame ~= nil and Flux.Defaults.TextLabel ~= nil, "per-class Defaults are populated")
	const defFrame = Flux.new("Frame")({})
	const defLabel = Flux.new("TextLabel")({})
	const defPart = Flux.new("Part")({})
	expect.eq(defFrame.BorderSizePixel, 0, "Frame applies default BorderSizePixel")
	expect.eq(defLabel.Text, "", "TextLabel applies default Text")
	expect.eq(defPart.Anchored, true, "Part applies default Anchored")
	defFrame:Destroy()
	defLabel:Destroy()
	defPart:Destroy()

	-- 2. Flux.own validation
	expectError(function()
		Flux.own(123 :: any)
	end, "Flux.own expects table")

	-- 3. Flux.split isKeyList, unfrozen schemas, metatable cloning, and 3-group / nil-group splits
	const idxSchema = { [1] = Flux.prop() }
	const oIdx, rIdx = Flux.split({ [1] = "first", keep = 2 }, idxSchema)
	expect(oIdx[1] == "first" and rIdx[1] == nil and rIdx.keep == 2, "schema with [1] = Flux.prop() is not a key list")

	const idxDefSchema = { [1] = Flux.prop("fallback") }
	const oIdxDef, rIdxDef = Flux.split({ keep = 3 }, idxDefSchema)
	expect(oIdxDef[1] == "fallback" and rIdxDef.keep == 3, "schema with [1] = Flux.prop(default) fills default")

	const tblKey = {}
	const oTblKey, rTblKey = Flux.split({ [tblKey] = 42, other = 7 }, { tblKey })
	expect(oTblKey[tblKey] == 42 and rTblKey[tblKey] == nil and rTblKey.other == 7, "key list starting with table key")

	const mutableSchema: any = { a = Flux.prop() }
	const oRaw1, rRaw1 = Flux.split({ b = 1 }, mutableSchema)
	expect(oRaw1.a == nil and rRaw1.b == 1, "unfrozen schema without defaults splits cleanly")
	mutableSchema.a = Flux.prop("addedLater")
	const oRaw2 = Flux.split({ b = 1 }, mutableSchema)
	expect.eq(oRaw2.a, "addedLater", "unfrozen schema is not cached so newly added defaults apply")

	const mt = { __index = { inherited = "hidden" } }
	const withMt = setmetatable({ ownKey = "yes" }, mt)
	const clonedMt = Flux.split(withMt)
	expect(
		getmetatable(clonedMt) == nil and clonedMt.ownKey == "yes" and clonedMt.inherited == nil,
		"single-arg split strips metatable and copies own keys"
	)

	const g1, g2, g3, gRest = Flux.split({ d = 4 }, { a = Flux.prop(10) }, { b = Flux.prop(20) }, { c = Flux.prop(30) })
	expect(
		g1.a == 10 and g2.b == 20 and g3.c == 30 and gRest.d == 4,
		"three-group split applies defaults across every schema group"
	)
	const n1, n2, nRest = Flux.split({ a = 1, z = 9 }, { a = Flux.prop() }, nil)
	expect(n1.a == 1 and next(n2) == nil and nRest.z == 9, "two-group split handles nil second group cleanly")

	-- 4. Flux.takeChildren: fractional nested key, sparse out-of-order top-level keys, single reactive orderFrom
	const kFrac = Flux.new("Frame")({ Name = "KFrac" })
	const fracBag = { [1.5] = kFrac }
	const tFrac, rFrac = Flux.takeChildren({ fracBag })
	expect(#tFrac == 0 and rFrac[1] == fracBag, "nested table with fractional key stays in rest")

	const s1 = Flux.new("Frame")({ Name = "S1" })
	const s1b = Flux.new("Frame")({ Name = "S1b" })
	const s2 = Flux.new("Frame")({ Name = "S2" })
	const s3 = Flux.new("Frame")({ Name = "S3" })
	const s4 = Flux.new("Frame")({ Name = "S4" })
	const s5 = Flux.new("Frame")({ Name = "S5" })
	const sparseProps: any = {}
	sparseProps[1000] = s5
	sparseProps[2] = s1
	sparseProps[500] = s4
	sparseProps[10] = s2
	sparseProps[200] = s3
	sparseProps[5] = s1b
	const sparseKids = Flux.takeChildren(sparseProps)
	expect(
		sparseKids[1] == s1
			and sparseKids[2] == s1b
			and sparseKids[3] == s2
			and sparseKids[4] == s3
			and sparseKids[5] == s4
			and sparseKids[6] == s5,
		"takeChildren sorts sparse out-of-order top-level integer keys ascending"
	)

	const singleDynSig = Flux.signal(Flux.new("Frame")({ Name = "SingleDyn" }))
	const singleKids = Flux.takeChildren({ singleDynSig }, 10)
	const singleHost = Flux.new("Frame")({ singleKids })
	flush()
	const mountedSingle = singleHost:FindFirstChild("SingleDyn") :: GuiObject
	expect(mountedSingle ~= nil and mountedSingle.LayoutOrder == 11, "single reactive taken child honors orderFrom")

	singleHost:Destroy()
	singleDynSig:Destroy()
	for _, inst in { kFrac, s1, s1b, s2, s3, s4, s5 } do
		inst:Destroy()
	end
end)

test("edit · Flux.tag ref counting across scopes and named tag claim replacement", function()
	-- 1. Ref counting across overlapping scopes for static string, static named, reactive named, and reactive list tags
	const frame = Instance.new("Frame")
	const listSig = Flux.signal({ "S", "N", "R", "L" })
	const namedSig = Flux.signal(true)
	const list2Sig = Flux.signal({ "L" })

	const sOwner = Flux.scope(function()
		Flux.edit(frame)({ Flux.tag(listSig) })
	end)
	const sStaticStr = Flux.scope(function()
		Flux.edit(frame)({ Flux.tag("S") })
	end)
	const sStaticNamed = Flux.scope(function()
		Flux.edit(frame)({ Flux.tag("N", true) })
	end)
	const sReactiveNamed = Flux.scope(function()
		Flux.edit(frame)({ Flux.tag("R", namedSig) })
	end)
	const sReactiveList = Flux.scope(function()
		Flux.edit(frame)({ Flux.tag(list2Sig) })
	end)
	flush()
	expect.eq(tagsOf(frame), "L,N,R,S", "all four overlapping tags applied")

	-- Destroying each secondary scope decrements ref count without stripping live tags
	sStaticStr:Destroy()
	sStaticNamed:Destroy()
	sReactiveNamed:Destroy()
	sReactiveList:Destroy()
	expect.eq(tagsOf(frame), "L,N,R,S", "scope teardown keeps tags still owned by sOwner")

	-- Turning off sOwner now drops every tag's count to 0 and removes all four
	listSig:set({})
	flush()
	expect.eq(tagsOf(frame), "", "all four tags are removed once final owner releases them")
	sOwner:Destroy()

	-- Solo static named tag stays on instance when its scope destroys, but is stripped on explicit false overwrite
	const solo = Instance.new("Frame")
	const sSolo = Flux.scope(function()
		Flux.edit(solo)({ Flux.tag("KeepMe", true) })
	end)
	sSolo:Destroy()
	expect(solo:HasTag("KeepMe"), "static named tag stays in place when its scope destroys")
	Flux.edit(solo)({ Flux.tag("KeepMe", false) })
	expect(not solo:HasTag("KeepMe"), "explicit false strips unmanaged tag")

	-- 2. Named tag claim replacement: destroying replaced scope does not corrupt replacement or sibling claims
	const claimed = Instance.new("Frame")
	const sig1 = Flux.signal(true)
	const sig2 = Flux.signal(true)
	const sigB = Flux.signal(true)
	const s1 = Flux.scope(function()
		Flux.edit(claimed)({ Flux.tag("T", sig1) })
	end)
	const s2 = Flux.scope(function()
		Flux.edit(claimed)({ Flux.tag({ T = sig2, B = sigB }) })
	end)
	s1:Destroy()
	Flux.edit(claimed)({ Flux.tag("T", false) })
	sig2:set(false)
	sig2:set(true)
	flush()
	expect(not claimed:HasTag("T"), "destroying superseded scope leaves active claim replaceable")

	-- Destroying scope after namedTagClaims[inst] became nil handles nil cleanly
	const cleared = Instance.new("Frame")
	const sCleared = Flux.scope(function()
		Flux.edit(cleared)({ Flux.tag("Gone", true) })
	end)
	Flux.edit(cleared)({ Flux.tag("Gone", false) })
	sCleared:Destroy()
	expect(not cleared:HasTag("Gone"), "destroying scope after claim table emptied succeeds")

	-- Destroying scope owning one of two sibling named tags keeps the other's claim intact
	const sib = Instance.new("Frame")
	const sibA = Flux.signal(true)
	const sibB = Flux.signal(true)
	const sSibA = Flux.scope(function()
		Flux.edit(sib)({ Flux.tag("A", sibA) })
	end)
	const sSibB = Flux.scope(function()
		Flux.edit(sib)({ Flux.tag("B", sibB) })
	end)
	sSibA:Destroy()
	Flux.edit(sib)({ Flux.tag("B", false) })
	sibB:set(false)
	sibB:set(true)
	flush()
	expect(not sib:HasTag("B"), "destroying sibling named-tag scope preserves remaining tag claim")
	sSibB:Destroy()
	s2:Destroy()

	-- 3. Function tag computed cleanup (replacement, init error, and scope destroy) and unmanaged strip on falsy update
	const fnHost = Instance.new("Frame")
	const fnSrc = Flux.signal(true)
	local namedFnCleaned = 0
	const sFnNamed = Flux.scope(function()
		Flux.edit(fnHost)({
			Flux.tag("Dyn", function()
				Flux.cleanup(function()
					namedFnCleaned += 1
				end)
				return fnSrc()
			end),
		})
	end)
	flush()
	Flux.edit(fnHost)({ Flux.tag("Dyn", false) })
	expect.eq(namedFnCleaned, 1, "replacing function named tag destroys its computed immediately")
	sFnNamed:Destroy()

	const errSrc = Flux.signal(0)
	local errObserved = false
	errSrc:onObserved(function()
		errObserved = true
	end)
	errSrc:onUnobserved(function()
		errObserved = false
	end)
	expectError(function()
		Flux.edit(fnHost)({
			Flux.tag("Boom", function()
				errSrc()
				error("tag boom", 0)
			end),
		})
	end, "tag boom")
	expect(not errObserved, "throwing function named tag disposes its computed")

	local listFnCleaned = 0
	const sFnList = Flux.scope(function()
		Flux.edit(fnHost)({
			Flux.tag(function()
				Flux.cleanup(function()
					listFnCleaned += 1
				end)
				return "ListTag"
			end),
		})
	end)
	flush()
	sFnList:Destroy()
	expect.eq(listFnCleaned, 1, "destroying scope destroys function Flux.tag computed")

	const falsySig = Flux.signal(false :: any)
	const sFalsy = Flux.scope(function()
		Flux.edit(fnHost)({ Flux.tag("Unmanaged", falsySig) })
	end)
	flush()
	fnHost:AddTag("Unmanaged")
	expect(fnHost:HasTag("Unmanaged"), "external tag added")
	falsySig:set(nil)
	flush()
	expect(not fnHost:HasTag("Unmanaged"), "falsy reactive update strips unmanaged tag")
	sFalsy:Destroy()

	for _, node in { listSig, namedSig, list2Sig, sig1, sig2, sigB, sibA, sibB, fnSrc, errSrc, falsySig } :: { any } do
		node:Destroy()
	end
	for _, inst in { frame, solo, claimed, cleared, sib, fnHost } do
		inst:Destroy()
	end
end)

test("edit · Flux.tag Flux.model ref counting across external AddTag, RemoveTag, and shared tags", function()
	-- 1. External AddTag on model(false) increments refcount so sibling add/remove preserves tag
	const f1 = Instance.new("Frame")
	f1.Parent = workspace
	const m1 = Flux.signal(false)
	const sib1 = Flux.signal({} :: { string })
	const s1 = Flux.scope(function()
		Flux.edit(f1)({ Flux.tag("Active", Flux.model(m1)) })
		Flux.edit(f1)({ Flux.tag(sib1) })
	end)
	flush()
	f1:AddTag("Active")
	settle()
	expect(m1:peek() == true, "external AddTag updates model signal")
	sib1:set({ "Active" })
	flush()
	m1:set(false)
	flush()
	expect(f1:HasTag("Active"), "refcount from external AddTag keeps tag while sibling still holds it")
	sib1:set({})
	flush()
	expect(not f1:HasTag("Active"), "tag removes once sibling also releases it")

	-- 2. External RemoveTag on model(true) resets active and decrements refcount
	const f2 = Instance.new("Frame")
	f2.Parent = workspace
	const m2 = Flux.signal(true)
	const sib2 = Flux.signal({} :: { string })
	const s2Model = Flux.scope(function()
		Flux.edit(f2)({ Flux.tag("Active", Flux.model(m2)) })
	end)
	const s2Sib = Flux.scope(function()
		Flux.edit(f2)({ Flux.tag(sib2) })
	end)
	flush()
	f2:RemoveTag("Active")
	settle()
	expect(m2:peek() == false, "external RemoveTag updates model signal to false")
	-- Destroy model scope while active is false (so releaseTagRefOnly does not run) and verify no refcount leaked
	s2Model:Destroy()
	sib2:set({ "Active" })
	flush()
	sib2:set({})
	flush()
	expect(not f2:HasTag("Active"), "external RemoveTag decremented refcount cleanly")

	const f2b = Instance.new("Frame")
	f2b.Parent = workspace
	const m2b = Flux.signal(true)
	const s2b = Flux.scope(function()
		Flux.edit(f2b)({ Flux.tag("Active", Flux.model(m2b)) })
	end)
	flush()
	f2b:RemoveTag("Active")
	settle()
	m2b:set(true)
	flush()
	expect(f2b:HasTag("Active"), "setting model back to true re-applies tag after external RemoveTag")

	-- 3. model(true) initial syncActive(true) preserves refcount against sibling add/remove
	const f3 = Instance.new("Frame")
	f3.Parent = workspace
	const m3 = Flux.signal(true)
	const sib3 = Flux.signal({} :: { string })
	const s3 = Flux.scope(function()
		Flux.edit(f3)({ Flux.tag("Active", Flux.model(m3)) })
		Flux.edit(f3)({ Flux.tag(sib3) })
	end)
	flush()
	sib3:set({ "Active" })
	flush()
	sib3:set({})
	flush()
	expect(f3:HasTag("Active"), "initial model(true) retains its refcount after sibling add/remove")

	-- 4. model(false) on already-managed tag adopts initial true + refcount; on absent tag stays inactive
	const f4 = Instance.new("Frame")
	f4.Parent = workspace
	const sib4 = Flux.signal({ "Active" })
	const m4 = Flux.signal(false)
	const m4Absent = Flux.signal(false)
	const s4Sib = Flux.scope(function()
		Flux.edit(f4)({ Flux.tag(sib4) })
	end)
	const s4Model = Flux.scope(function()
		Flux.edit(f4)({ Flux.tag({ Active = Flux.model(m4), Absent = Flux.model(m4Absent) }) })
	end)
	expect(m4:peek() == true and m4Absent:peek() == false, "model adopts managed Active tag and keeps Absent false")
	sib4:set({})
	flush()
	expect(f4:HasTag("Active"), "adopted tag keeps model refcount when sibling drops it")
	m4Absent:set(true)
	flush()
	expect(f4:HasTag("Absent"), "initially absent model tag applies when set to true")

	-- 5. Destroying tag-model scope releases its refcount via wrappedRelease
	sib4:set({ "Active" })
	flush()
	s4Model:Destroy()
	sib4:set({})
	flush()
	expect(not f4:HasTag("Active"), "destroying tag-model scope releases its refcount")

	s1:Destroy()
	s2Sib:Destroy()
	s2b:Destroy()
	s3:Destroy()
	s4Sib:Destroy()
	for _, node in { m1, sib1, m2, m2b, sib2, m3, sib3, sib4, m4, m4Absent } :: { any } do
		node:Destroy()
	end
	for _, inst in { f1, f2, f2b, f3, f4 } do
		inst:Destroy()
	end
end)

test("edit · nested props, prefix events, cleanup/restore on error, Parent claims, and mount edge cases", function()
	-- 1. Mid-edit error outside any scope cleans up Flux.model read-back connection
	const box = Instance.new("TextBox")
	box.Text = "init"
	const modelSig = Flux.signal("fromSig")
	expectError(function()
		Flux.edit(box)({
			Text = Flux.model(modelSig),
			NonExistentProp = 123,
		} :: any)
	end)
	box.Text = "afterError"
	settle()
	expect.eq(modelSig:peek(), "fromSig", "failed edit outside scope disconnects model read-back listener")

	-- 2. Nested prop tables: rightmost Parent wins, falsy primitive skipped, sparse 2-key and 3-key sort order
	const p1 = Instance.new("Folder")
	const p2 = Instance.new("Folder")
	const nestedHost = Flux.new("Frame")({
		false :: any,
		{ Parent = p1 },
		{ Parent = p2 },
	})
	expect.eq(nestedHost.Parent, p2, "rightmost nested table's Parent wins over earlier nested table")

	for _, pair in { { 100, 2 }, { 2, 100 }, { 1000, 3 }, { 50, 5 } } do
		const hi = math.max(pair[1], pair[2])
		const cLo = Flux.new("Frame")({ Name = "Lo" })
		const cHi = Flux.new("Frame")({ Name = "Hi" })
		const propsChildren: any = { [1] = Flux.list() }
		propsChildren[pair[1]] = if pair[1] == hi then cHi else cLo
		propsChildren[pair[2]] = if pair[2] == hi then cHi else cLo
		const orderHost = Flux.new("Frame")(propsChildren)
		expect(
			cLo.LayoutOrder == 1 and cHi.LayoutOrder == 2,
			`two sparse children ({pair[1]}, {pair[2]}) sort ascending`
		)
		orderHost:Destroy()

		const propsNested: any = {}
		propsNested[pair[1]] = { Name = if pair[1] == hi then "High" else "Low" }
		propsNested[pair[2]] = { Name = if pair[2] == hi then "High" else "Low" }
		const nameHost = Flux.new("Frame")(propsNested)
		expect.eq(nameHost.Name, "High", `two sparse nested tables ({pair[1]}, {pair[2]}) let higher key win`)
		nameHost:Destroy()
	end

	const threeNested: any = {}
	threeNested[100] = { Name = "Third" }
	threeNested[2] = { Name = "First" }
	threeNested[50] = { Name = "Second" }
	const threeHost = Flux.new("Frame")(threeNested)
	expect.eq(threeHost.Name, "Third", "three sparse nested tables apply highest integer key last")

	-- 3. Flux.changed connects property change listeners for arbitrary property names
	const propListeners: { [string]: () -> () } = {}
	const prefixStub: any = {
		active = 1,
		title = "a",
		GetPropertyChangedSignal = function(_self: any, name: string)
			return {
				Connect = function(_s: any, cb: () -> ())
					propListeners[name] = cb
					return { Disconnect = function() end }
				end,
			}
		end,
		Destroying = {
			Once = function()
				return { Disconnect = function() end }
			end,
		},
	}
	local activeSeen: any = nil
	local titleSeen: any = nil
	const sPrefix = Flux.scope(function()
		Flux.edit(prefixStub)({
			Flux.changed("active", function(v: any)
				activeSeen = v
			end),
			Flux.changed("title", function(v: any)
				titleSeen = v
			end),
		})
	end)
	prefixStub.active = 2
	prefixStub.title = "b"
	propListeners.active()
	propListeners.title()
	expect(activeSeen == 2 and titleSeen == "b", "Flux.changed connects active and title property listeners")
	sPrefix:Destroy()

	-- 4. Top-level event handler disconnects when scope destroys while instance stays alive
	const btn = Instance.new("TextButton")
	const btnAny: any = btn
	local clicks = 0
	const sBtn = Flux.scope(function()
		Flux.edit(btn)({
			Activated = function()
				clicks += 1
			end,
		})
	end)
	if not env.IS_ROBLOX then
		btnAny.Activated:Fire()
		expect.eq(clicks, 1, "Activated fires while scope is alive")
		sBtn:Destroy()
		btnAny.Activated:Fire()
		expect.eq(clicks, 1, "Activated disconnects when owning scope destroys")
	else
		sBtn:Destroy()
	end

	-- 5. Reactive Parent cleanup on scope destroy and immediate computed disposal on static replacement
	const pFrame = Instance.new("Frame")
	const folderSig = Flux.signal(p1 :: Instance?)
	const sParentNode = Flux.scope(function()
		Flux.edit(pFrame)({ Parent = folderSig })
	end)
	expect.eq(pFrame.Parent, p1, "Parent signal sets initial Parent")
	sParentNode:Destroy()
	folderSig:set(p2)
	flush()
	expect.eq(pFrame.Parent, p1, "destroying scope unbinds Parent signal")

	local parentFnCleaned = 0
	const sParentFnScope = Flux.scope(function()
		Flux.edit(pFrame)({
			Parent = function()
				Flux.cleanup(function()
					parentFnCleaned += 1
				end)
				return folderSig()
			end,
		})
	end)
	sParentFnScope:Destroy()
	expect.eq(parentFnCleaned, 1, "destroying scope destroys function Parent computed")

	local parentReplaceCleaned = 0
	const sParentReplace = Flux.scope(function()
		Flux.edit(pFrame)({
			Parent = function()
				Flux.cleanup(function()
					parentReplaceCleaned += 1
				end)
				return folderSig()
			end,
		})
	end)
	Flux.edit(pFrame)({ Parent = p1 })
	expect.eq(parentReplaceCleaned, 1, "replacing function Parent with static Parent destroys its computed immediately")
	sParentReplace:Destroy()

	-- 6. Deferred action is skipped if synchronous ChildAdded destroys the instance during Parent binding
	const trapHost = Instance.new("Folder")
	const trapConn = trapHost.ChildAdded:Connect(function(child: Instance)
		child:Destroy()
	end)
	local trapActionRan = 0
	const trapped = Flux.new("Frame")({
		Parent = trapHost,
		function()
			trapActionRan += 1
		end,
	})
	settle()
	expect.eq(trapActionRan, 0, "deferred action is skipped when Parent synchronously destroys instance")
	trapConn:Disconnect()
	trapped:Destroy()
	trapHost:Destroy()

	-- 7. Failed Flux.edit inside computed restores reactive tracking state
	const trackA = Flux.signal(1)
	const trackB = Flux.signal(10)
	const errFrame = Instance.new("Frame")
	const trackedComp = Flux.computed(function()
		const a = trackA()
		pcall(function()
			Flux.edit(errFrame)({ NonExistentProp = 123 } :: any)
		end)
		return a + trackB()
	end)
	expect.eq(trackedComp:get(), 11, "computed evaluates after caught Flux.edit error")
	trackB:set(20)
	expect.eq(trackedComp:get(), 21, "Flux.edit restores tracking observer after error so subsequent reads track")

	-- 8. Flux.mount without target: synchronous reactive top-level portal and non-table return; target Destroying cleanup
	const portalTarget = Instance.new("Frame")
	const portalChild = Instance.new("Frame")
	const topPortalSig = Flux.signal(Flux.portal(portalTarget, portalChild))
	const unmountTop = Flux.mount(function()
		return topPortalSig
	end)
	expect.eq(portalChild.Parent, portalTarget, "reactive top-level portal mounts synchronously before flush")
	unmountTop()
	expect.eq(portalChild.Parent, nil, "unmounting top-level reactive portal detaches child")

	const unmountPrim = Flux.mount(function()
		return 123
	end)
	unmountPrim()

	if not env.IS_ROBLOX then
		const mountTarget = Instance.new("Frame")
		const beforeListeners = (mountTarget :: any).Destroying:connections()
		const unmountManual = Flux.mount(function()
			return nil
		end, mountTarget)
		expect((mountTarget :: any).Destroying:connections() > beforeListeners, "mount subscribes to target.Destroying")
		unmountManual()
		expect.eq(
			(mountTarget :: any).Destroying:connections(),
			beforeListeners,
			"unmount disconnects target.Destroying"
		)

		const outerMountScope = Flux.scope(function()
			Flux.mount(function()
				return nil
			end, mountTarget)
		end)
		expect(
			(mountTarget :: any).Destroying:connections() > beforeListeners,
			"scoped mount subscribes to target.Destroying"
		)
		outerMountScope:Destroy()
		expect.eq(
			(mountTarget :: any).Destroying:connections(),
			beforeListeners,
			"destroying owning scope disconnects mount's target.Destroying listener"
		)
		mountTarget:Destroy()
	end

	for _, node in { modelSig, folderSig, trackA, trackB, trackedComp, topPortalSig } :: { any } do
		node:Destroy()
	end
	for _, inst in { box, p1, p2, nestedHost, threeHost, btn, pFrame, errFrame, portalTarget, portalChild } do
		inst:Destroy()
	end
end)

test(
	"edit · Flux.takeChildren with negative orderFrom pins LayoutOrder == 0 against applyLayoutOrder overwrite",
	function()
		const a = Instance.new("Frame")
		const b = Instance.new("Frame")
		const taken, _rest = Flux.takeChildren({ a, b }, -1)
		const parent = Flux.new("Frame")({ taken })
		expect.eq(a.LayoutOrder, 0, "takeChildren orderFrom=-1 pins first child at LayoutOrder 0")
		expect.eq(b.LayoutOrder, 1, "takeChildren orderFrom=-1 assigns second child LayoutOrder 1")
		parent:Destroy()
	end
)

test(
	"edit · Flux.takeChildren registers autoOrder floor so siblings do not collide and shift with reactive growth",
	function()
		-- 1. Mixed reactive show + static Body with orderFrom=10 followed by Footer
		const showBanner = Flux.signal(true)
		const banner = Flux.new("Frame")({ Name = "Banner" })
		const body = Flux.new("Frame")({ Name = "Body" })
		const footer = Flux.new("Frame")({ Name = "Footer" })
		const taken, _rest = Flux.takeChildren({
			Flux.show(showBanner, function()
				return banner
			end),
			body,
		}, 10)
		const host = Flux.new("Frame")({ taken, footer })
		flush()
		expect.eq(banner.LayoutOrder, 11, "reactive show child starts at orderFrom + 1")
		expect.eq(body.LayoutOrder, 12, "static Body keeps orderFrom + 2")
		expect.eq(footer.LayoutOrder, 13, "Footer after takeChildren gets 13 instead of colliding at 12")

		showBanner:set(false)
		flush()
		expect.eq(body.LayoutOrder, 12, "Body keeps its orderFrom + place floor when show hides")
		expect.eq(footer.LayoutOrder, 13, "Footer stays after Body when show hides")
		host:Destroy()
		banner:Destroy()
		showBanner:Destroy()

		-- 2. Preceding forKey expanding shifts takeChildren static Body and Footer forward, then restores floor on shrink
		const items = Flux.signal({ "a" })
		const list = Flux.forKey(items, function(key)
			return key
		end, function(_index, item)
			return Flux.new("Frame")({ Name = item:peek() })
		end)
		const listBody = Flux.new("Frame")({ Name = "ListBody" })
		const listFooter = Flux.new("Frame")({ Name = "ListFooter" })
		const listTaken, _listRest = Flux.takeChildren({ list, listBody }, 10)
		const listHost = Flux.new("Frame")({ listTaken, listFooter })
		flush()
		expect.eq((listHost:FindFirstChild("a") :: GuiObject).LayoutOrder, 11, "initial forKey item gets 11")
		expect.eq(listBody.LayoutOrder, 12, "static sibling after 1-item forKey gets 12")
		expect.eq(listFooter.LayoutOrder, 13, "Footer after listBody gets 13")

		items:set({ "a", "b", "c" })
		flush()
		expect.eq((listHost:FindFirstChild("a") :: GuiObject).LayoutOrder, 11, "forKey item 1 stays at 11")
		expect.eq((listHost:FindFirstChild("b") :: GuiObject).LayoutOrder, 12, "forKey item 2 gets 12")
		expect.eq((listHost:FindFirstChild("c") :: GuiObject).LayoutOrder, 13, "forKey item 3 gets 13")
		expect.eq(listBody.LayoutOrder, 14, "static takeChildren sibling shifts forward when preceding forKey grows")
		expect.eq(listFooter.LayoutOrder, 15, "Footer shifts forward behind shifted static sibling")

		items:set({})
		flush()
		expect.eq(listBody.LayoutOrder, 12, "static takeChildren sibling returns to orderFrom + place floor on shrink")
		expect.eq(listFooter.LayoutOrder, 13, "Footer settles right after static sibling floor")
		listHost:Destroy()
		list:Destroy()
		items:Destroy()

		-- 3. Static-only takeChildren with orderFrom=10 advances staticOrder for subsequent siblings and respects pinned orders
		const header = Flux.new("Frame")({ Name = "Header" })
		const pinnedZero = Flux.new("Frame")({ Name = "PinnedZero", LayoutOrder = 0 })
		const pinnedHigh = Flux.new("Frame")({ Name = "PinnedHigh", LayoutOrder = 50 })
		const staticBody = Flux.new("Frame")({ Name = "StaticBody" })
		const tail = Flux.new("Frame")({ Name = "Tail" })
		const staticTaken, _staticRest = Flux.takeChildren({ pinnedZero, pinnedHigh, staticBody }, 10)
		const staticHost = Flux.new("Frame")({ Flux.list(), header, staticTaken, tail })
		expect.eq(header.LayoutOrder, 1, "leading static child gets 1")
		expect.eq(pinnedZero.LayoutOrder, 0, "explicitly pinned LayoutOrder = 0 is untouched by takeChildren")
		expect.eq(pinnedHigh.LayoutOrder, 50, "explicitly pinned LayoutOrder = 50 is untouched by takeChildren")
		expect.eq(staticBody.LayoutOrder, 13, "unpinned static sibling takes orderFrom + place")
		expect.eq(tail.LayoutOrder, 14, "trailing sibling after static-only takeChildren advances past 13")
		staticHost:Destroy()
	end
)

test("edit · failed edit does not recycle clean list into subsequent live instance or leak pool state", function()
	const failedSig = Flux.signal("Fail")
	const liveSig = Flux.signal("Initial")
	const scopeA = Flux.scope(function()
		const ok = pcall(function()
			Flux.new("Frame")({
				Name = failedSig,
				Parent = 123 :: any,
			})
		end)
		expect(not ok, "invalid Parent errors after registering scope cleanup")
	end)

	const live = Flux.new("Frame")({
		Name = liveSig,
	})
	flush()
	expect.eq(live.Name, "Initial", "live frame receives initial reactive Name")

	scopeA:Destroy()
	liveSig:set("Updated")
	flush()
	expect.eq(live.Name, "Updated", "destroying failed edit's scope does not tear down next instance's bindings")

	live:Destroy()
	failedSig:Destroy()
	liveSig:Destroy()
end)

test("edit · cyclic nested property tables do not stack overflow while DAG reuse still applies", function()
	const cyc: any = { Name = "SelfCycle" }
	cyc[1] = cyc
	const f1 = Flux.new("Frame")(cyc)
	expect.eq(f1.Name, "SelfCycle", "self-cyclic prop table applies without stack overflow")
	f1:Destroy()

	const a: any = { Name = "MutualA" }
	const b: any = { LayoutOrder = 7 }
	a[1] = b
	b[1] = a
	const f2 = Flux.new("Frame")(a)
	expect.eq(f2.Name, "MutualA", "mutual cycle applies root properties")
	expect.eq(f2.LayoutOrder, 7, "mutual cycle applies nested properties")
	f2:Destroy()

	const shared = { LayoutOrder = 9 }
	const f3 = Flux.new("Frame")({ shared, shared })
	expect.eq(f3.LayoutOrder, 9, "shared non-cyclic DAG preset applies cleanly")
	f3:Destroy()
end)

test("edit · abandoned instances with static and reactive named tags collect without ephemeron leaks", function()
	const collect = if env.IS_ROBLOX then nil else (_G :: any).collectgarbage
	if type(collect) ~= "function" then
		return
	end
	const weak: { [number]: any } = setmetatable({}, { __mode = "v" }) :: any
	do
		-- Use an isolated sert.env so the shared test harness engine / CollectionService does not retain mock Instances
		const iso = env.sert.env.new({ isClient = true })
		for _ = 1, 10 do
			const flag = Flux.signal(true)
			const fStatic = iso.Instance.new("Frame")
			Flux.edit(fStatic)({ Flux.tag("StaticTag", true) })
			const fDynamic = iso.Instance.new("Frame")
			Flux.edit(fDynamic)({ Flux.tag("DynamicTag", flag) })
			weak[#weak + 1] = flag
			weak[#weak + 1] = fStatic
			weak[#weak + 1] = fDynamic
		end
		flush()
	end
	collect("collect")
	collect("collect")
	local retained = 0
	for _ in weak do
		retained += 1
	end
	expect.eq(retained, 0, "abandoned tagged instances and signals must be garbage collected")
end)

test("edit · Flux.ref callback runs untracked and nested Defaults are not double-written", function()
	const tracked = Flux.signal(1)
	local effRuns = 0
	local frame: any = nil
	const eff = Flux.effect(function()
		effRuns += 1
		frame = Flux.new("Frame")({
			Flux.ref(function()
				const _ = tracked()
			end),
		})
	end)
	flush()
	expect.eq(effRuns, 1, "initial effect run builds frame")
	tracked:set(2)
	flush()
	expect.eq(effRuns, 1, "Flux.ref callback reads must not subscribe outer effect")
	eff:Destroy()
	frame:Destroy()
	tracked:Destroy()

	-- Nested default table overrides Flux.Defaults without double-writing Font
	const label = Flux.new("TextLabel")({
		{ Text = "Nested", BackgroundColor3 = Color3.new(0, 0, 0) },
		{ Text = "Override" },
	})
	expect.eq(label.Text, "Override", "rightmost nested table wins over earlier defaults")
	expect.eq(label.BackgroundColor3, Color3.new(0, 0, 0), "earlier nested table wins over Flux.Defaults")
	expect.eq(label.BorderSizePixel, 0, "unoverridden Flux.Defaults still apply")
	label:Destroy()
end)

test("edit · ref cleanup runs when the ref destroys its instance synchronously", function()
	local cleaned = 0
	Flux.new "Frame" {
		Flux.ref(function(frame)
			frame:Destroy()
			return function()
				cleaned += 1
			end
		end),
	}
	settle()
	expect.eq(cleaned, 1, "destroyed refs run their returned cleanup once")
end)

test("edit · callback members assign directly with context instead of binding as reactive getters", function()
	const Ctx = Flux.context("default")
	local invokedWith: any = nil
	local capturedCtx: any = nil

	if env.IS_ROBLOX then
		const bf = Ctx:provide("from-scope", function()
			return Flux.new("BindableFunction")({
				OnInvoke = function(arg: any)
					invokedWith = arg
					capturedCtx = Ctx:get()
					return arg * 2
				end,
			})
		end) :: BindableFunction
		expect.eq(bf:Invoke(21), 42, "BindableFunction.OnInvoke assigned directly and returns result")
		expect.eq(invokedWith, 21, "OnInvoke receives invocation argument")
		expect.eq(capturedCtx, "from-scope", "OnInvoke preserves Flux context from creation scope")
		bf:Destroy()
		return
	end

	-- Headless mock simulating Roblox write-only callback member error on read
	const backing = Instance.new("Folder")
	local storedCallback: ((...any) -> ...any)? = nil
	const mockBindable: any = setmetatable({}, {
		__type = "Instance",
		__index = function(_self: any, key: any)
			if key == "OnInvoke" then
				error(
					"OnInvoke is a callback member of BindableFunction; you can only set the callback value, get is not available",
					2
				)
			elseif key == "ClassName" then
				return "BindableFunction"
			end
			return (backing :: any)[key]
		end,
		__newindex = function(_self: any, key: any, val: any)
			if key == "OnInvoke" then
				storedCallback = val
				return
			end
			(backing :: any)[key] = val
		end,
	})
	Ctx:provide("headless-ctx", function()
		Flux.edit(mockBindable)({
			OnInvoke = function(x: number)
				invokedWith = x
				capturedCtx = Ctx:get()
				return x + 1
			end,
		})
	end)
	expect(type(storedCallback) == "function", "callback member is assigned directly as a function")
	expect(invokedWith == nil, "callback member is not invoked eagerly as a reactive getter")
	expect.eq((storedCallback :: any)(41), 42, "assigned callback executes and returns value")
	expect.eq(invokedWith, 41, "assigned callback receives arguments")
	expect.eq(capturedCtx, "headless-ctx", "assigned callback preserves Flux context")
	backing:Destroy()
end)

test("edit · GC'd instances self-dispose bindNamedTag and bindTag reactive effects", function()
	const collect = if env.IS_ROBLOX then nil else (_G :: any).collectgarbage
	if type(collect) ~= "function" then
		return
	end
	const namedSrc = Flux.signal(true)
	local namedEvals = 0
	const namedComp = Flux.computed(function()
		namedEvals += 1
		return namedSrc()
	end)
	const listSrc = Flux.signal("TagA")
	local listEvals = 0
	const listComp = Flux.computed(function()
		listEvals += 1
		return listSrc()
	end)
	const weak: { any } = setmetatable({}, { __mode = "v" })
	do
		const iso = env.sert.env.new({ isClient = true })
		const frame = iso.Instance.new("Frame")
		weak[1] = frame
		Flux.edit(frame)({
			Flux.tag("NamedTag", namedComp),
			Flux.tag(listComp),
		})
		flush()
	end
	collect("collect")
	collect("collect")
	expect(weak[1] == nil, "abandoned tagged Frame is garbage collected")
	-- First update triggers both effects to observe nil weak ref and self-dispose
	namedSrc:set(false)
	listSrc:set("TagB")
	flush()
	const namedAfterDispose, listAfterDispose = namedEvals, listEvals
	-- Second update must NOT re-evaluate either computed because both effects self-disposed
	namedSrc:set(true)
	listSrc:set("TagC")
	flush()
	expect.eq(namedEvals, namedAfterDispose, "bindNamedTag self-disposes once weak instance ref is nil")
	expect.eq(listEvals, listAfterDispose, "bindTag self-disposes once weak instance ref is nil")
	namedComp:Destroy()
	listComp:Destroy()
	namedSrc:Destroy()
	listSrc:Destroy()
end)

test("edit · construction error cleans up bindings, fn probe, and half-built instance", function()
	const labelSig = Flux.signal("A")
	local fnRuns = 0
	const s = Flux.scope(function()
		-- Error inside a reactive property function mid-construction (aborts fn probe + disposes earlier signal binding).
		const okFn = pcall(function()
			Flux.new("TextLabel")({
				Name = labelSig,
				Text = function()
					fnRuns += 1
					error("boom in prop fn", 0)
				end,
			})
		end)
		expect(not okFn, "error inside reactive prop function surfaces from Flux.new")

		-- Error on invalid property after attaching signal + reactive fn + child.
		const child = Flux.new("TextLabel")({ Name = "C", Text = labelSig })
		const okProp = pcall(function()
			Flux.new("Frame")({
				Name = labelSig,
				BackgroundTransparency = function()
					fnRuns += 1
					return 0.5
				end,
				child,
				NotARealProperty = 123,
			} :: any)
		end)
		expect(not okProp, "invalid property error surfaces from Flux.new")
	end)

	const runsAfterFail = fnRuns
	labelSig:set("B")
	flush()
	expect.eq(fnRuns, runsAfterFail, "failed Flux.new bindings do not continue firing on subsequent updates")

	-- Subsequent construction works cleanly after probe/clean abort.
	const live = Flux.new("TextLabel")({
		Name = "Recovered",
		Text = function()
			return labelSig()
		end,
	})
	flush()
	expect.eq(live.Text, "B", "Flux.new reactive fn probe works cleanly after a failed construction")

	live:Destroy()
	s:Destroy()
	labelSig:Destroy()
end)

test("edit · unsupported child entries fall back cleanly without double-binding signals", function()
	local clickCount = 0
	const textSig = Flux.signal("Init")
	const showSig = Flux.signal(true)
	local host1: Frame, host2: Frame, host3: Frame

	const s = Flux.scope(function()
		-- Seed recentInst with >1 siblings so key == 1 fallback branch runs with recentN > 1.
		const _sibA = Flux.new("Frame")({ Name = "SibA" })
		const _sibB = Flux.new("Frame")({ Name = "SibB" })
		host1 = Flux.new("Frame")({
			Name = "FallbackKey1",
			Text = nil,
			Flux.show(showSig, function()
				return Flux.new("TextLabel")({ Name = "Shown1", Text = textSig })
			end),
		} :: any)

		-- Fallback on key == 2 after a valid sequential Instance child + signal binding + event.
		const lead = Flux.new("TextLabel")({ Name = "Lead", Text = textSig })
		host2 = Flux.new("TextButton")({
			Name = "FallbackKey2",
			Text = textSig,
			Activated = function()
				clickCount += 1
			end,
			lead,
			{ BackgroundTransparency = 0.25 },
		})

		-- Fallback on non-sequential / directive entry after sparse numeric child keys.
		const sparseA = Flux.new("Frame")({ Name = "SparseA" })
		const sparseB = Flux.new("Frame")({ Name = "SparseB" })
		host3 = Flux.new("Frame")({
			Name = "FallbackSparse",
			[1] = sparseA,
			[5] = sparseB,
			[9] = Flux.attr("TagAttr", "ok"),
		})
	end)
	flush()

	expect(host1:FindFirstChild("Shown1") ~= nil, "key == 1 reactive child fallback mounts Shown1")
	expect.eq(host2.Text, "Init", "key == 2 fallback preserves reactive Text binding")
	expect.eq(host2.BackgroundTransparency, 0.25, "key == 2 fallback applies nested preset table")
	expect(host2:FindFirstChild("Lead") ~= nil, "key == 2 fallback keeps earlier sequential child")
	expect.eq(host3:GetAttribute("TagAttr"), "ok", "sparse child fallback applies directive cleanly")
	expect(host3:FindFirstChild("SparseA") ~= nil and host3:FindFirstChild("SparseB") ~= nil, "sparse children mounted")

	textSig:set("Next")
	showSig:set(false)
	flush()
	expect(host1:FindFirstChild("Shown1") == nil, "reactive child cleans up after fallback mount")
	expect.eq(host2.Text, "Next", "reactive prop updates after fallback")
	const leadAfter = host2:FindFirstChild("Lead") :: TextLabel
	expect.eq(leadAfter.Text, "Next", "child reactive prop updates once after fallback")
	expect.eq(clickCount, 0, "event callback not prematurely invoked")

	s:Destroy()
	textSig:Destroy()
	showSig:Destroy()
end)

test("Flux.new binds derived node metatables (__type == Node) reactively instead of assigning raw tables", function()
	const inner = Flux.signal("First")
	const derivedMT: any = table.clone(getmetatable(inner :: any))
	derivedMT.__index = derivedMT
	const derived: any = setmetatable({ rawget(inner :: any, 1) }, derivedMT)

	const s, label = Flux.scope(function()
		return Flux.new("TextLabel")({
			Text = derived,
		})
	end)
	flush()
	expect.eq(label.Text, "First", "initial value bound instead of raw table")

	inner:set("Second")
	flush()
	expect.eq(label.Text, "Second", "reactive update propagates through derived node metatable")

	s:Destroy()
	inner:Destroy()
end)

test(
	"new · re-entrant AncestryChanged during scoped adoption does not double-recycle clean or leak instances",
	function()
		-- 1. Deferred adoption path (runNew): re-entrant Flux.edit (flushRecent) + re-entrant Flux.new
		const textA = Flux.signal("A1")
		const textB = Flux.signal("B1")
		const textExtra = Flux.signal("E1")
		local leakedFrame: Instance? = nil
		local leakedDestroyed = false
		local childA: TextLabel
		local childB: TextLabel
		local siblingUnrelated: TextLabel
		local extraLabel: TextLabel

		const s1 = Flux.scope(function()
			const target = Flux.new("Frame")({ Name = "EditTarget" })
			siblingUnrelated = Flux.new("TextLabel")({ Name = "Sibling", Text = textA })
			childA = Flux.new("TextLabel")({ Name = "ChildA", Text = textA })
			childB = Flux.new("TextLabel")({ Name = "ChildB", Text = textB })

			-- First child's AncestryChanged triggers flushRecent() via Flux.edit AND creates a new scoped instance
			local fired = false
			childA.AncestryChanged:Connect(function()
				if not fired then
					fired = true
					Flux.edit(target)({ Name = "EditedDuringAdopt" })
					leakedFrame = Flux.new("Frame")({ Name = "CreatedInAncestry" })
					if leakedFrame ~= nil then
						leakedFrame.Destroying:Connect(function()
							leakedDestroyed = true
						end)
					end
				end
			end)

			local _parent = Flux.new("Frame")({
				Name = "DeferredParent",
				childA,
				childB,
			})
			-- Allocate another bound instance right after to catch any freeCleans double-recycle collision
			extraLabel = Flux.new("TextLabel")({ Name = "AfterAdopt", Text = textExtra })
		end)
		flush()

		textA:set("A2")
		textB:set("B2")
		textExtra:set("E2")
		flush()
		expect.eq(childA.Text, "A2", "deferred: childA binding intact after re-entrant Flux.edit/Flux.new")
		expect.eq(childB.Text, "B2", "deferred: childB binding intact after re-entrant Flux.edit/Flux.new")
		expect.eq(siblingUnrelated.Text, "A2", "deferred: earlier sibling flushed cleanly")
		expect.eq(extraLabel.Text, "E2", "deferred: subsequent bound instance does not collide with child clean")
		expect(leakedFrame ~= nil, "deferred: re-entrant Flux.new instance was created")

		s1:Destroy()
		expect(
			leakedDestroyed,
			"deferred: re-entrant Flux.new instance is not truncated/leaked and destroys with scope"
		)

		-- 2. Non-deferred adoption path (adoptNonDeferred): re-entrant Flux.new must not be overwritten in fns or truncated
		const textND = Flux.signal("ND1")
		local ndExtraDestroyed = false
		local ndChild: TextLabel
		local ndParent: Frame

		const s2 = Flux.scope(function()
			-- Force non-deferred owner by registering a cleanup first
			Flux.cleanup(function() end)
			const target2 = Flux.new("Frame")({ Name = "NDTarget" })
			ndChild = Flux.new("TextLabel")({ Name = "NDChild", Text = textND })
			local fired = false
			ndChild.AncestryChanged:Connect(function()
				if not fired then
					fired = true
					const spawned = Flux.new("Frame")({ Name = "NDSpawned" })
					spawned.Destroying:Connect(function()
						ndExtraDestroyed = true
					end)
					Flux.edit(target2)({ Name = "NDEdited" })
				end
			end)
			ndParent = Flux.new("Frame")({
				Name = "NDParent",
				ndChild,
			})
		end)
		flush()

		textND:set("ND2")
		flush()
		expect.eq(ndChild.Text, "ND2", "non-deferred: child binding intact after re-entrant adoption")
		expect.eq(ndChild.Parent, ndParent, "non-deferred: child parented cleanly")

		s2:Destroy()
		expect(ndExtraDestroyed, "non-deferred: re-entrant Flux.new instance destroys with scope")

		-- 3. Slow adoption path (adoptChildrenSlow): sparse child keys with re-entrant AncestryChanged
		const textSlow = Flux.signal("S1")
		local slowExtraDestroyed = false
		local slowChild: TextLabel

		const s3 = Flux.scope(function()
			slowChild = Flux.new("TextLabel")({ Name = "SlowChild", Text = textSlow })
			local fired = false
			slowChild.AncestryChanged:Connect(function()
				if not fired then
					fired = true
					const spawned = Flux.new("Frame")({ Name = "SlowSpawned" })
					spawned.Destroying:Connect(function()
						slowExtraDestroyed = true
					end)
				end
			end)
			Flux.new("Frame")({
				Name = "SlowParent",
				[5] = slowChild,
			})
		end)
		flush()

		textSlow:set("S2")
		flush()
		expect.eq(slowChild.Text, "S2", "slow path: child binding intact after re-entrant AncestryChanged")
		s3:Destroy()
		expect(slowExtraDestroyed, "slow path: re-entrant Flux.new instance destroys with scope")

		textA:Destroy()
		textB:Destroy()
		textExtra:Destroy()
		textND:Destroy()
		textSlow:Destroy()
	end
)

test("new · restores graph owner and node state when Parent or callback assignment throws", function()
	const dep = Flux.signal(1)
	local runs = 0
	local cleanupRan = false

	const s = Flux.scope(function()
		const c = Flux.computed(function()
			runs += 1
			const before = dep:get()
			-- Invalid Parent throws inside finishNewSlow's suspend/restore block
			const okParent = pcall(function()
				Flux.new("Frame")({
					Parent = 123 :: any,
				})
			end)
			expect(not okParent, "invalid Parent assignment throws")
			-- Owner and active computed node must still be active after the caught throw
			Flux.cleanup(function()
				cleanupRan = true
			end)
			return before + dep:get()
		end)
		expect.eq(c:get(), 2, "computed still tracks dependencies after caught Parent error")
		dep:set(5)
		expect.eq(c:get(), 10, "computed recomputes because curNode was restored")
		expect(runs == 2, "computed ran twice with active dependency tracking")
	end)
	s:Destroy()
	expect(cleanupRan, "owner was restored so Flux.cleanup registered on current scope")

	-- Also verify callback prop throw restores owner/node state in headless mode
	if not env.IS_ROBLOX then
		const Compat = require("../../src/Compat") :: any
		const origInst = Compat.Instance
		const backing = Instance.new("Folder")
		Compat.Instance = {
			new = function(_cls: string)
				return setmetatable({}, {
					__type = "Instance",
					__index = function(_self: any, key: any)
						if key == "OnInvoke" then
							error("OnInvoke is a callback member; get is not available", 2)
						elseif key == "ClassName" then
							return "ThrowingBindableFunction"
						end
						return (backing :: any)[key]
					end,
					__newindex = function(_self: any, key: any, val: any)
						if key == "OnInvoke" then
							error("callback assignment failed", 2)
						end
						(backing :: any)[key] = val
					end,
				})
			end,
		}
		local cbCleanupRan = false
		local cbOk, cbErr = pcall(function()
			const s2 = Flux.scope(function()
				const okCb = pcall(function()
					Flux.new("ThrowingBindableFunction")({
						OnInvoke = function() end,
					})
				end)
				expect(not okCb, "throwing callback prop propagates error")
				Flux.cleanup(function()
					cbCleanupRan = true
				end)
			end)
			s2:Destroy()
		end)
		Compat.Instance = origInst
		backing:Destroy()
		if not cbOk then
			error(cbErr, 0)
		end
		expect(cbCleanupRan, "owner was restored after caught callback prop error")
	end

	dep:Destroy()
end)

test(
	"new · scoped child adoption preserves imperatively set non-zero LayoutOrder across all adoption paths",
	function()
		-- 1. Deferred fast path (runNew)
		local d1: TextLabel, d2: TextLabel, d3: TextLabel
		const s1 = Flux.scope(function()
			d1 = Flux.new("TextLabel")({ Name = "D1" })
			d2 = Flux.new("TextLabel")({ Name = "D2" })
			d3 = Flux.new("TextLabel")({ Name = "D3" })
			d2.LayoutOrder = 99
			Flux.new("Frame")({ Flux.list(), d1, d2, d3 })
		end)
		expect.eq(d1.LayoutOrder, 1, "deferred: first auto child gets LayoutOrder 1")
		expect.eq(d2.LayoutOrder, 99, "deferred: imperatively set non-zero LayoutOrder is preserved")
		expect.eq(d3.LayoutOrder, 2, "deferred: next auto child continues numbering at 2")
		s1:Destroy()

		-- 2. Non-deferred fast path (adoptNonDeferred)
		local n1: TextLabel, n2: TextLabel, n3: TextLabel
		const s2 = Flux.scope(function()
			Flux.cleanup(function() end)
			n1 = Flux.new("TextLabel")({ Name = "N1" })
			n2 = Flux.new("TextLabel")({ Name = "N2" })
			n3 = Flux.new("TextLabel")({ Name = "N3" })
			n2.LayoutOrder = 42
			Flux.new("Frame")({ Flux.list(), n1, n2, n3 })
		end)
		expect.eq(n1.LayoutOrder, 1, "non-deferred: first auto child gets LayoutOrder 1")
		expect.eq(n2.LayoutOrder, 42, "non-deferred: imperatively set non-zero LayoutOrder is preserved")
		expect.eq(n3.LayoutOrder, 2, "non-deferred: next auto child continues numbering at 2")
		s2:Destroy()

		-- 3. Slow adoption path (adoptChildrenSlow)
		local k1: TextLabel, k2: TextLabel, k3: TextLabel
		const s3 = Flux.scope(function()
			k1 = Flux.new("TextLabel")({ Name = "K1" })
			k2 = Flux.new("TextLabel")({ Name = "K2" })
			k3 = Flux.new("TextLabel")({ Name = "K3" })
			k2.LayoutOrder = 77
			Flux.new("Frame")({ [1] = Flux.list(), [10] = k1, [20] = k2, [30] = k3 })
		end)
		expect.eq(k1.LayoutOrder, 1, "slow path: first auto child gets LayoutOrder 1")
		expect.eq(k2.LayoutOrder, 77, "slow path: imperatively set non-zero LayoutOrder is preserved")
		expect.eq(k3.LayoutOrder, 2, "slow path: next auto child continues numbering at 2")
		s3:Destroy()
	end
)

test("edit · reactive Flux.tag ignores empty string values in both scalar and list forms", function()
	const tagVal = Flux.signal("" :: any)
	const frame = Flux.new("Frame")({
		Flux.tag(tagVal),
	})
	flush()
	expect.eq(tagsOf(frame), "", "initial empty string tag is ignored")

	tagVal:set({ "", "Alpha", "", "Beta" })
	flush()
	expect.eq(tagsOf(frame), "Alpha,Beta", "empty strings inside reactive tag array are ignored")

	tagVal:set("")
	flush()
	expect.eq(tagsOf(frame), "", "switching back to empty string removes prior tags without adding empty tag")

	tagVal:set("Gamma")
	flush()
	expect.eq(tagsOf(frame), "Gamma", "valid reactive scalar tag applies cleanly after empty string")

	frame:Destroy()
	tagVal:Destroy()
end)

test(
	"edit · non-deferred adoption inside effect preserves LayoutOrder, merges clean lists, and guards re-entrant AncestryChanged",
	function()
		const s1 = Flux.signal("a")
		const s2 = Flux.signal("b")
		const s3 = Flux.signal(false)
		local c0: TextLabel, c1: TextLabel, c2: TextLabel, c3: TextLabel
		local root: Frame? = nil
		local reentrantCreated: Frame? = nil
		const eff = Flux.effect(function()
			c0 = Flux.new("TextLabel")({ Text = s1 })
			c1 = Flux.new("TextLabel")({
				Text = s1,
				AncestryChanged = function()
					if reentrantCreated == nil then
						reentrantCreated = Flux.new("Frame")({ Name = "Reentrant" })
					end
				end,
			})
			c2 = Flux.new("TextLabel")({ Text = s1, Name = s2 })
			c3 = Flux.new("TextLabel")({ Text = s1, Name = s2, Visible = s3 })
			c2.LayoutOrder = 55
			root = Flux.new("Frame")({ Flux.list(), c0, c1, c2, c3 })
		end)
		flush()
		expect(root ~= nil, "effect created root frame")
		expect.eq(c0.LayoutOrder, 1, "non-deferred effect adoption assigns LayoutOrder 1")
		expect.eq(c1.LayoutOrder, 2, "non-deferred effect adoption assigns LayoutOrder 2")
		expect.eq(c2.LayoutOrder, 55, "non-deferred effect adoption preserves imperative LayoutOrder")
		expect.eq(c3.LayoutOrder, 3, "non-deferred effect adoption continues numbering at 3")
		expect(reentrantCreated ~= nil, "re-entrant AncestryChanged ran during non-deferred adoption")

		s1:set("a2")
		s2:set("b2")
		s3:set(true)
		flush()
		expect.eq(c1.Text, "a2", "1-bind child stayed bound after non-deferred adoption")
		expect.eq(c2.Name, "b2", "2-bind child stayed bound after non-deferred adoption")
		expect.eq(c3.Text, "a2", "3-bind child stayed bound after non-deferred adoption")
		expect.eq(c3.Visible, true, "3rd bind on child stayed bound after non-deferred adoption")

		eff:Destroy()
		expect((root :: Frame).Parent == nil, "root cleaned up with effect")
		expect(
			reentrantCreated ~= nil
				and ((reentrantCreated :: any)._destroyed == true or (reentrantCreated :: Frame).Parent == nil),
			"re-entrant child did not leak"
		)
		s1:Destroy()
		s2:Destroy()
		s3:Destroy()
	end
)

test("edit · child adoption rollback leaks zero unparented children across all 4 paths", function()
	const function checkRollback(label: string, makeHost: (c1: Frame, bad: Frame, c3: Frame) -> ())
		local c1: Frame, bad: Frame, c3: Frame
		const s = Flux.scope(function()
			c1 = Flux.new("Frame")({ Name = "C1" })
			bad = Flux.new("Frame")({ Name = "Bad" })
			c3 = Flux.new("Frame")({ Name = "C3" })
			bad:Destroy() -- locks Parent so child.Parent = inst throws mid-batch!
			const ok = pcall(makeHost, c1, bad, c3)
			expect(not ok, `{label}: parenting destroyed child throws`)
		end)
		s:Destroy()
		expect((c1 :: any)._destroyed == true, `{label}: c1 destroyed on rollback/scope teardown`)
		expect((c3 :: any)._destroyed == true, `{label}: unparented c3 destroyed by owner scope (no leak)`)
	end

	-- 1. runNew recDeferred fast path (pure static children)
	checkRollback("runNew deferred", function(c1, bad, c3)
		Flux.new("Frame")({ c1, bad, c3 })
	end)

	-- 2. adoptNonDeferred path (preceding non-deferred child or explicit LayoutOrder)
	checkRollback("adoptNonDeferred", function(c1, bad, c3)
		Flux.new("Frame")({ LayoutOrder = 1, c1, bad, c3 })
	end)

	-- 3. adoptChildrenSlow path (sparse numeric child keys)
	checkRollback("adoptChildrenSlow", function(c1, bad, c3)
		Flux.new("Frame")({ [1] = c1, [5] = bad, [10] = c3 })
	end)

	-- 4. applyChildren path (directive forces runEdit path)
	checkRollback("applyChildren", function(c1, bad, c3)
		Flux.new("Frame")({ Flux.attr("Mode", "Edit"), c1, bad, c3 })
	end)
end)

test("edit · Flux.ref rejects computed and read-only nodes at call time", function()
	const box = Flux.new("Frame")({})
	const comp = Flux.computed(function()
		return box
	end)
	const propNode = Flux.property(box, "Name")
	const attrNode = Flux.attr(box, "Kind")
	const tagNode = Flux.tag(box, "Active")
	const showNode = Flux.show(true, function()
		return box
	end)
	for label, ro in
		{
			computed = comp,
			property = propNode,
			attr = attrNode,
			tag = tagNode,
			show = showNode,
		}
	do
		expect.throws(function()
			Flux.ref(ro :: any)
		end, "read%-only", `Flux.ref rejects {label} node immediately`)
	end
	showNode:Destroy()
	tagNode:Destroy()
	attrNode:Destroy()
	propNode:Destroy()
	comp:Destroy()
	box:Destroy()
end)

test(
	"edit · runNew fallback avoids getter double-eval, isolates connectModel, and enforces Font/FontFace defaults",
	function()
		-- 1. Mixed string getter + sparse numeric directive (triggers runNew -> fallbackNew): getter runs ONCE!
		local evals = 0
		const textSig = Flux.signal("Hello")
		const lbl = Flux.new("TextLabel")({
			Text = function()
				evals += 1
				return textSig()
			end,
			[2] = Flux.attr("Tag", "Primary"),
		})
		flush()
		expect.eq(evals, 1, "getter evaluated exactly once across runNew -> fallbackNew")
		expect.eq(lbl.Text, "Hello", "getter value applied")
		expect.eq(lbl:GetAttribute("Tag"), "Primary", "directive applied")
		lbl:Destroy()

		-- 2. connectModel isolates Bind.from so destroying the instance disconnects even while enclosing scope is alive
		const modelSig = Flux.signal("Initial")
		local modelBox: TextBox
		const s = Flux.scope(function()
			modelBox = Flux.new("TextBox")({
				Text = Flux.model(modelSig),
				[2] = Flux.attr("TwoWay", true),
			})
		end)
		flush()
		expect.eq(modelBox.Text, "Initial", "model initialized")
		modelBox.Text = "FromUI"
		expect.eq(modelSig(), "FromUI", "model writes back to signal")
		modelBox:Destroy()
		modelSig:set("AfterDestroy")
		flush()
		expect.eq(modelSig(), "AfterDestroy", "signal unaffected after instance destroy while scope stays open")
		s:Destroy()

		-- 3. FontFace in runNew suppresses Defaults.TextLabel.Font
		const customFont = Font.fromEnum(Enum.Font.GothamBold)
		const ffLbl = Flux.new("TextLabel")({ FontFace = customFont })
		expect.eq(ffLbl.FontFace, customFont, "runNew preserves FontFace without Defaults.Font clobbering it")
		ffLbl:Destroy()
		textSig:Destroy()
		modelSig:Destroy()
	end
)

test("edit · Flux.ref(signal) rolls back on parent error and 0.6 magic keys emit migration hints", function()
	const destroyedParent = Flux.new("Frame")({})
	destroyedParent:Destroy()

	const refSig = Flux.signal(nil :: Frame?)
	expect.throws(function()
		Flux.new("Frame")({
			Flux.ref(refSig),
			Parent = destroyedParent,
		})
	end, nil, "invalid destroyed parent throws")
	expect(refSig() == nil, "ref signal rolled back to nil instead of retaining destroyed Frame")

	const existing = Flux.new("Frame")({ Name = "Existing" })
	refSig:set(existing)
	expect.throws(function()
		Flux.new("Frame")({
			Flux.ref(refSig),
			Parent = destroyedParent,
		})
	end, nil, "second failed parent throws")
	expect(refSig() == existing, "ref signal restored to prior valid value on rollback")
	existing:Destroy()
	refSig:Destroy()

	-- Zero-cost 0.6 magic-key migration hints
	for _, pair in
		{
			{ "__ATTR", "Flux.attr" },
			{ "__TAG", "Flux.tag" },
			{ "__EVENT", "Flux.changed" },
			{ "__REF", "Flux.ref" },
			{ "__CLEAN", "Flux.clean" },
		}
	do
		const badProps: any = {}
		badProps[pair[1]] = {}
		expect.throws(function()
			Flux.new("Frame")(badProps)
		end, pair[2], `0.6 magic key {pair[1]} emits 0.7 migration hint ({pair[2]})`)
	end

	-- bindTag cycle guard prevents stack overflow on cyclic tag tables
	const cyclicTags: any = { "TagA" }
	cyclicTags[2] = cyclicTags
	const tagged = Flux.new("Frame")({ Flux.tag(cyclicTags) })
	expect(tagged:HasTag("TagA"), "cyclic tag table applies static tags without stack overflow")
	tagged:Destroy()
end)

test(
	"edit · headless proxy-cache refreshes Instance.new across scratch envs and deferred re-entrant Flux.new preserves siblings",
	function()
		-- 1. Headless Compat.Instance.new proxy-caching regression:
		-- Creating a class while a temporary scratch env is active must NOT permanently cache scratchEnv.Instance.new.
		if not env.IS_ROBLOX and sert.roblox ~= nil and sert.roblox.newEnv ~= nil then
			const scratch = sert.roblox.newEnv({ headless = true })
			const okScratch, errScratch = pcall(function()
				scratch:withActive(function()
					const tmp = Flux.new("TextLabel")({ Name = "ScratchLabel", Text = "Tmp" })
					expect.eq(tmp.Text, "Tmp", "scratch env TextLabel constructed")
					tmp:Destroy()
				end)
			end)
			scratch:shutdown()
			if okScratch then
				const liveSig = Flux.signal("Live1")
				const sLive = Flux.scope(function()
					const live = Flux.new("TextLabel")({ Name = "LiveLabel", Text = liveSig })
					flush()
					expect.eq(live.Text, "Live1", "live env TextLabel constructed after scratch shutdown")
					liveSig:set("Live2")
					flush()
					expect.eq(live.Text, "Live2", "live env TextLabel binding updates after scratch shutdown")
					expect(
						rawget(live :: any, "_destroyed") ~= true,
						"live TextLabel is not attached to shut-down scratch env"
					)
				end)
				sLive:Destroy()
				liveSig:Destroy()
			else
				-- Ensure error wasn't hidden if scratch API exists with a different signature
				expect(type(errScratch) == "string", "scratch env error captured")
			end
		end

		-- 2. Deferred adoption path: re-entrant AncestryChanged calls Flux.new WITHOUT flushRecent (recentN > expectedRecN)
		const sigA = Flux.signal("DA1")
		const sigB = Flux.signal("DB1")
		const sigRe = Flux.signal("DR1")
		local childA: TextLabel, childB: TextLabel
		local reentrantLbl: TextLabel? = nil
		local reentrantDestroyed = false
		const sDef = Flux.scope(function()
			childA = Flux.new("TextLabel")({ Name = "DefA", Text = sigA })
			childB = Flux.new("TextLabel")({ Name = "DefB", Text = sigB })
			local fired = false
			childA.AncestryChanged:Connect(function()
				if not fired then
					fired = true
					-- Push another deferred child in the SAME owner without flushing
					const spawned = Flux.new("TextLabel")({ Name = "DefReentrant", Text = sigRe })
					reentrantLbl = spawned
					spawned.Destroying:Connect(function()
						reentrantDestroyed = true
					end)
				end
			end)
			const host = Flux.new("Frame")({ Name = "DefHost", childA, childB })
			expect.eq(childA.Parent, host, "deferred re-entrant: childA parented")
			expect.eq(childB.Parent, host, "deferred re-entrant: childB parented")
		end)
		flush()
		sigA:set("DA2")
		sigB:set("DB2")
		sigRe:set("DR2")
		flush()
		expect.eq(childA.Text, "DA2", "deferred re-entrant: childA binding intact")
		expect.eq(childB.Text, "DB2", "deferred re-entrant: childB binding intact")
		expect(
			reentrantLbl ~= nil and (reentrantLbl :: TextLabel).Text == "DR2",
			"deferred re-entrant: spawned label bound"
		)
		sDef:Destroy()
		expect(reentrantDestroyed, "deferred re-entrant: spawned label destroyed with scope (not truncated)")
		sigA:Destroy()
		sigB:Destroy()
		sigRe:Destroy()
	end
)

test(
	"edit · Flux.edit rolls back ref on error, releases prior bindings on static overwrite, and handles named tag replacement",
	function()
		-- 1. Flux.edit (runProtectedEdit path) rolls back Flux.ref on parent error without destroying edited instance
		const deadParent = Flux.new("Frame")({})
		deadParent:Destroy()
		const existing = Flux.new("TextLabel")({ Name = "KeepMe", Text = "Init" })
		const prior = Flux.new("Frame")({ Name = "Prior" })
		const refSig = Flux.signal(prior :: Instance?)
		expect.throws(function()
			Flux.edit(existing)({
				Flux.ref(refSig),
				Parent = deadParent,
			})
		end, nil, "Flux.edit with destroyed Parent throws")
		expect(refSig() == prior, "Flux.edit rolled back ref signal to prior value")
		expect(rawget(existing :: any, "_destroyed") ~= true, "Flux.edit error does not destroy existing instance")

		-- 2. Flux.edit static overwrite releases prior reactive binding (kills releaseBinding & instClean mutants)
		const s1 = Flux.signal("First")
		const s2 = Flux.signal("Second")
		const s = Flux.scope(function()
			Flux.edit(existing)({ Text = s1 })
			flush()
			expect.eq(existing.Text, "First", "first Flux.edit bound Text")

			-- Replace reactive binding with a static value
			Flux.edit(existing)({ Text = "StaticText" })
			flush()
			expect.eq(existing.Text, "StaticText", "static Flux.edit overwrote Text")
			s1:set("ShouldNotApply")
			flush()
			expect.eq(existing.Text, "StaticText", "prior reactive binding was released by static overwrite")

			-- Replace with a second reactive binding, then dispose scope
			Flux.edit(existing)({ Text = s2 })
			flush()
			expect.eq(existing.Text, "Second", "second reactive binding active")
			s2:set("Second2")
			flush()
			expect.eq(existing.Text, "Second2", "second reactive binding updates")
		end)
		s:Destroy()
		s2:set("AfterScope")
		flush()
		expect.eq(existing.Text, "Second2", "second reactive binding cleaned up when scope destroyed")

		-- 3. Named tag toggle on/off and replacement via Flux.edit
		const tagA = Flux.signal(true)
		const tagB = Flux.signal(true)
		const sTag = Flux.scope(function()
			Flux.edit(existing)({ Flux.tag("Hero", tagA) })
			flush()
			expect(existing:HasTag("Hero"), "named tag applied")
			-- Replace named tag claim on same instance
			Flux.edit(existing)({ Flux.tag("Hero", tagB) })
			flush()
			tagA:set(false)
			flush()
			expect(existing:HasTag("Hero"), "replaced tag claim ignores old signal")
			tagB:set(false)
			flush()
			expect(not existing:HasTag("Hero"), "active tag claim removes tag when false")
		end)
		sTag:Destroy()

		existing:Destroy()
		prior:Destroy()
		refSig:Destroy()
		s1:Destroy()
		s2:Destroy()
		tagA:Destroy()
		tagB:Destroy()
	end
)

test("template · one builder makes independent rows from typed props", function()
	type RowProps = {
		order: number?,
		name: any,
		color: any,
		rarity: string?,
		isNew: any,
		onPick: (() -> ())?,
		label: any,
		badge: Instance?,
	}
	local builds = 0
	const theme = Flux.signal(Color3.new(1, 0, 0))
	const clicks: { string } = {}
	const Row = Flux.template(function(props: RowProps)
		builds += 1
		return Flux.new "TextButton" {
			Name = "Row",
			Size = UDim2.new(1, 0, 0, 28),
			LayoutOrder = props.order,
			BackgroundColor3 = props.color,
			BorderColor3 = theme,
			MouseEnter = function()
				table.insert(clicks, "hover")
			end,
			Activated = props.onPick,
			Flux.attr("Rarity", props.rarity),
			Flux.attr({ Kind = "Item" }),
			Flux.tag("New", props.isNew),
			props.badge :: any,
			-- Two children share a name, and one of them changes it, so rows can't be found by name alone.
			Flux.new "TextLabel" { Text = "x" },
			Flux.new "TextLabel" { Text = props.name, Flux.ref(props.label :: any) },
			Flux.new "Folder" { Flux.new "TextLabel" { Name = "Deep", Text = props.name, TextTransparency = 0.5 } },
		}
	end)
	const function labels(row: Instance): (TextLabel, TextLabel, TextLabel)
		const list = {}
		for _, child in row:GetChildren() do
			if child.ClassName == "TextLabel" then
				table.insert(list, child)
			end
		end
		return list[1] :: any, list[2] :: any, (row:FindFirstChildOfClass("Folder") :: any).Deep
	end

	const nameA, isNewA, labelRef = Flux.signal("Sword"), Flux.signal(true), Flux.signal(nil :: Instance?)
	const badge = Instance.new("ImageLabel")
	local a: TextButton, b: TextButton
	const scope = Flux.scope(function()
		a = Row({
			order = 3,
			name = nameA,
			rarity = "Rare",
			isNew = isNewA,
			label = labelRef,
			badge = badge,
			onPick = function()
				table.insert(clicks, "a")
			end,
		})
		b = Row({
			name = function()
				return `{nameA()} copy`
			end,
		})
	end)
	flush()
	expect.eq(builds, 1, "the builder runs once")
	const plainA, nameLabelA, deepA = labels(a)
	const plainB, nameLabelB, deepB = labels(b)
	expect.eq(a.Size, UDim2.new(1, 0, 0, 28), "fixed values come with the copy")
	expect.eq(a.LayoutOrder, 3)
	expect.eq(b.LayoutOrder, 0, "a prop left out keeps the built value")
	expect(plainA.Text == "x" and plainB.Text == "x", "the other child with that name is untouched")
	expect(nameLabelA.Text == "Sword" and deepA.Text == "Sword", "a prop can be used more than once")
	expect(nameLabelB.Text == "Sword copy" and deepB.Text == "Sword copy", "each row keeps its own value")
	expect.eq(deepB.TextTransparency, 0.5)
	expect(a:GetAttribute("Rarity") == "Rare" and b:GetAttribute("Rarity") == nil, "attributes take props")
	expect(a:GetAttribute("Kind") == "Item" and b:GetAttribute("Kind") == "Item")
	expect(a:HasTag("New") and not b:HasTag("New"), "tags take props")
	expect(labelRef() == nameLabelA, "Flux.ref takes a prop")
	expect(badge.Parent == a, "a child can be a prop")
	expect(a.BorderColor3 == theme() and b.BorderColor3 == theme(), "every row follows a signal the builder used")

	nameA:set("Axe")
	isNewA:set(false)
	theme:set(Color3.new(0, 1, 0))
	flush()
	expect(nameLabelA.Text == "Axe" and nameLabelB.Text == "Axe copy" and not a:HasTag("New"), "rows stay reactive")
	expect(a.BorderColor3 == Color3.new(0, 1, 0) and b.BorderColor3 == Color3.new(0, 1, 0))
	if not env.IS_ROBLOX then
		(a.Activated :: any):Fire();
		(b.Activated :: any):Fire();
		(a.MouseEnter :: any):Fire();
		(b.MouseEnter :: any):Fire()
		expect.eq(table.concat(clicks, ","), "a,hover,hover", "handlers belong to each row")
	end
	scope:Destroy()
	expect(a.Parent == nil and nameLabelA.Parent == nil, "a row belongs to the scope that made it")
end)

test("template · builders reuse prefabs, components, and other templates", function()
	const prefab = Flux.new "Frame" { Name = "Card", Flux.new "TextLabel" { Name = "Title", Text = "prefab" } }
	const Card = Flux.template(function(props: { title: string })
		return Flux.edit(prefab:Clone()) {
			Flux.Find.Child "Title" { Text = props.title },
		}
	end)
	const Badge = Flux.template(function(props: { text: string })
		return Flux.new "TextLabel" { Name = "Badge", Text = props.text }
	end)
	const function Panel(props: { title: string, children: { Instance } }): Frame
		return Flux.new "Frame" { Name = props.title, props.children }
	end
	const Row = Flux.template(function(props: { title: string, count: string })
		return Panel({ title = props.title, children = { Badge({ text = props.count }) } })
	end)
	const Twice = Flux.template(function(props: { first: string, second: string })
		const label = Flux.new "TextLabel" { Name = props.first, Text = props.first, RichText = true }
		return Flux.edit(label) { Text = props.second, RichText = false }
	end)
	const twice = Twice({ first = "one", second = "two" })
	expect(twice.Name == "one" and twice.Text == "two" and not twice.RichText, "a later edit in the builder wins")
	twice:Destroy()
	const card: any = Card({ title = "Shop" })
	const row: any = Row({ title = "Potions", count = "12" })
	expect.eq(card.Title.Text, "Shop")
	expect.eq((prefab :: any).Title.Text, "prefab", "the prefab isn't changed")
	expect.eq(row.Name, "Potions")
	expect.eq(row.Badge.Text, "12", "a nested template passes the prop on to each row")
	card:Destroy()
	row:Destroy()
	prefab:Destroy()
end)

-- A child passed to a row used to be ordered as if the row had no children yet.
test("template · children from props keep the place the builder gives them", function()
	const function frame(name: string): any
		return Flux.new "Frame" { Name = name }
	end
	const shapes: { [string]: (child: any) -> { any } } = {
		after = function(child)
			return { Flux.list(), frame("A"), frame("B"), child }
		end,
		before = function(child)
			return { Flux.list(), child, frame("A"), frame("B") }
		end,
		between = function(child)
			return { Flux.list(), frame("A"), child, frame("B") }
		end,
		["in a nested table"] = function(child)
			return { Flux.list(), { frame("A"), child }, frame("B") }
		end,
	}
	const children: { [string]: () -> any } = {
		["one instance"] = function()
			return frame("X1")
		end,
		["an array"] = function()
			return { frame("X1"), frame("X2"), frame("X3") }
		end,
		["a node"] = function()
			return Flux.computed(function()
				return { frame("X1"), frame("X2") }
			end)
		end,
	}
	const function names(parent: Instance): string
		const list: { any } = {}
		for _, ch in parent:GetChildren() do
			if ch:IsA("GuiObject") then
				table.insert(list, ch)
			end
		end
		table.sort(list, function(a: any, b: any)
			return a.LayoutOrder < b.LayoutOrder
		end)
		const out, seen = {}, {}
		for index, child: any in list do
			expect(not seen[child.LayoutOrder], `{child.Name} shares its order`)
			seen[child.LayoutOrder], out[index] = true, child.Name
		end
		return table.concat(out, " ")
	end
	for shapeName, shape in shapes do
		for childName, make in children do
			const Row = Flux.template(function(props: { child: any })
				return Flux.new "Frame"(shape(props.child) :: any)
			end)
			const Outer = Flux.template(function(props: { child: any })
				return Row({ child = props.child })
			end)
			const scope = Flux.scope(function()
				const plain = Flux.new "Frame"(shape(make()) :: any)
				const first, second, nested =
					Row({ child = make() }), Row({ child = make() }), Outer({ child = make() })
				flush()
				const expected = names(plain)
				expect(string.find(expected, "X1", 1, true) ~= nil, "the child is there")
				expect.eq(names(first), expected, `{childName} {shapeName}`)
				expect.eq(names(second), expected, `{childName} {shapeName}, second row`)
				expect.eq(names(nested), expected, `{childName} {shapeName}, through another template`)
			end)
			scope:Destroy()
		end
	end

	const Badge = Flux.template(function(props: { icon: any })
		return Flux.new "Frame" { props.icon }
	end)
	const Card = Flux.template(function(_props: {})
		return Badge({ icon = frame("Icon") })
	end)
	const a: any, b: any = Card({}), Card({})
	expect(a:FindFirstChild("Icon") ~= nil and b:FindFirstChild("Icon") ~= nil, "each row gets a copy of a fixed child")
	a:Destroy()
	b:Destroy()
end)

test("template · a row that fails or is destroyed lets go of its bindings and refs", function()
	const text, unread = Flux.signal("a"), Flux.computed(function()
		return "b"
	end)
	local reads = 0
	const counted = Flux.computed(function()
		reads += 1
		return text()
	end)
	const Row = Flux.template(function(props: { text: any, ref: any, parent: any })
		return Flux.new "TextLabel" { Text = props.text, Flux.ref(props.ref), Parent = props.parent }
	end)
	const scope = Flux.scope(function()
		const row = Row({ text = counted } :: any)
		-- A second binding turns the node's shared effect on, which only a listener on the row can stop.
		const other = Row({ text = counted } :: any)
		flush()
		row:Destroy()
		other:Destroy()
		const before = reads
		text:set("c")
		flush()
		expect.eq(reads, before, "destroying the rows stops reading the node, though their scope lives on")
	end)
	scope:Destroy()

	const destroyed = Flux.new "Folder" {}
	destroyed:Destroy()
	const ref = Flux.signal(nil :: Instance?)
	expectError(function()
		Row({ text = unread, ref = ref, parent = destroyed })
	end, "locked", "a parent that can't take the row fails it")
	expect(ref() == nil, "a ref doesn't keep a row that failed")
end)

test("template · changed listeners can be props, and a child can name its parent", function()
	const seen: { string } = {}
	const Field = Flux.template(function(props: { onText: ((string) -> ())? })
		return Flux.new "TextBox" {
			Flux.changed("Text", props.onText :: any),
			Flux.changed.attr("Kind", props.onText :: any),
		}
	end)
	const a = Field({
		onText = function(value)
			table.insert(seen, value)
		end,
	})
	const b = Field({})
	a.Text = "typed"
	b.Text = "ignored"
	flush()
	expect.eq(table.concat(seen, ","), "typed", "only the row with a listener reports changes")

	const Row = Flux.template(function(props: { text: string })
		const box = Flux.new "Frame" { Name = "Box" }
		Flux.new "TextLabel" { Name = "Label", Text = props.text, Parent = box }
		return Flux.new "Frame" { box }
	end)
	const first: any, second: any = Row({ text = "1" }), Row({ text = "2" })
	expect(first.Box.Label.Text == "1" and second.Box.Label.Text == "2", "each row gets its own child")
	for _, inst in { a, b, first, second } do
		inst:Destroy()
	end
end)

test("template · a builder that yields fails at that line and records nothing afterwards", function()
	const thread = coroutine.create(function()
		return pcall(Flux.template, function()
			coroutine.yield()
			return Flux.new "Frame" {}
		end)
	end)
	const _, ok, err = coroutine.resume(thread)
	expect(ok == false and string.find(tostring(err), "can't yield", 1, true) ~= nil, "says why")
	const text = Flux.signal("a")
	const label = Flux.new "TextLabel" { Text = text }
	expect.eq(label.Text, "a", "an instance made later is built normally")
	label:Destroy()
end)

test("template · values a builder captured are neither copied nor walked", function()
	const destroyed: { any } = {}
	const captured: any = {
		Destroy = function(self: any)
			table.insert(destroyed, self)
		end,
	}
	captured.itself = captured
	const Row = Flux.template(function(props: { text: string })
		return Flux.new "TextLabel" { Text = props.text, Flux.clean(captured), Flux.attr({ Label = props.text }) }
	end)
	const row = Row({ text = "x" })
	expect.eq(row:GetAttribute("Label"), "x")
	row:Destroy()
	expect(#destroyed == 1 and destroyed[1] == captured, "the row cleans up the captured object itself")
end)

test("new · an instance that fails inside a list row reports its own error", function()
	const items = Flux.signal({ 1 })
	local instance: Instance?
	const scope = Flux.scope(function()
		Flux.forValue(items, function(_, item)
			local ok, err = pcall(function()
				return Flux.new "Frame" {
					Flux.ref(function(inst: Instance)
						instance = inst
					end),
					Text = "not a Frame property",
					Name = function()
						error(`item {item} failed`)
					end,
				} :: any
			end)
			expect(not ok and string.find(tostring(err), "nil", 1, true) == nil, `the real error: {err}`)
			return Flux.new "Frame" { Name = "Fallback" }
		end)()
		flush()
	end)
	scope:Destroy()
	expect(instance == nil or instance.Parent == nil, "the failed instance is gone")
	const later = Flux.signal(0)
	local runs = 0
	const effect = Flux.effect(function()
		later()
		runs += 1
	end)
	flush()
	later:set(1)
	flush()
	expect.eq(runs, 2, "later updates still run")
	effect:Destroy()
end)

test("template · misuse in a builder explains what to do", function()
	const uses: { [string]: (props: any) -> any } = {
		["calling a prop"] = function(props)
			return props.label()
		end,
		["reading a field"] = function(props)
			return props.label.text
		end,
		["joining text"] = function(props)
			return props.label .. "!"
		end,
		["doing math"] = function(props)
			return props.label + 1
		end,
	}
	for what, use in uses do
		expectError(function()
			Flux.template(function(props: any)
				return Flux.new "TextLabel" { Text = use(props) }
			end)
		end, "`label` has no value yet")
		expect(what ~= "")
	end
	expectError(function()
		Flux.template(function(props: any)
			for _ in props do
				break
			end
			return Flux.new "Frame" {}
		end)
	end, "can't loop over its props")
	expectError(function()
		Flux.template(function()
			return Flux.new "Frame" { Flux.show(true, function()
				return Flux.new "Frame" {}
			end) }
		end)
	end, "share a reactive child")
	expectError(function()
		Flux.template(function()
			return nil :: any
		end)
	end, "must return an Instance")
	expectError(function()
		Flux.template("Frame" :: any)
	end, "expects a builder function")
	-- A failed builder leaves normal construction alone.
	const label = Flux.new "TextLabel" { Text = "after" }
	expect.eq(label.Text, "after")
	label:Destroy()
end)

test("mount · mounts lists fast, keeps borrowed children, and unmounts owned rows", function()
	const Row = Flux.template(function(props: { name: string, order: any })
		return Flux.new "Frame" { Name = props.name, LayoutOrder = props.order }
	end)
	const mountTarget = Instance.new("Folder")
	const borrowed = Instance.new("Frame")
	borrowed.Name = "Borrowed"
	const items, setItems = Flux.createSignal({ { id = 1 }, { id = 2 } })
	const unmount = Flux.mount(function()
		return {
			borrowed,
			Flux.forValue(items, function(idx, item)
				return Row({ name = `Item_{item.id}`, order = idx })
			end),
		}
	end, mountTarget)
	flush()
	expect(mountTarget:FindFirstChild("Item_1") ~= nil and mountTarget:FindFirstChild("Item_2") ~= nil)
	expect(borrowed.Parent == mountTarget)
	unmount()
	expect(mountTarget:FindFirstChild("Item_1") == nil and mountTarget:FindFirstChild("Item_2") == nil)
	expect(borrowed.Parent == nil, "mount unmount unparents borrowed child without destroying it")
	setItems({ { id = 3 } })
	flush()
	expect(mountTarget:FindFirstChild("Item_3") == nil, "unmounted forValue does not remount after unmount")

	borrowed:Destroy()
	mountTarget:Destroy()
end)

test("edit · rollbackRefs warns on unexpected failure and suppresses disposed/destroyed errors", function()
	const destroyedParent = Flux.new("Frame")({})
	destroyedParent:Destroy()

	-- 1. Ref whose rollback set throws an unexpected error emits a warning while propagating the parent error
	local calls = 0
	const flaky = Flux.signal(nil :: Frame?, function(a: Frame?, b: Frame?): boolean
		calls += 1
		if calls == 2 then
			error("unexpected rollback boom", 0)
		end
		return a == b
	end)

	const warned = env.warnings(function()
		expectError(function()
			Flux.new("Frame")({
				Flux.ref(flaky),
				Parent = destroyedParent,
			})
		end, "locked", "invalid parent error still propagates when rollbackRefs fails")
	end)
	expect.eq(calls, 2, "flaky ref signal ran both initial set and rollback set")
	expect.eq(#warned, 1, "unexpected rollbackRefs error emits one warning")
	expect(
		string.find(warned[1], "Flux.ref rollback failed", 1, true) ~= nil
			and string.find(warned[1], "unexpected rollback boom", 1, true) ~= nil,
		`warning reports rollback failure details: {warned[1]}`
	)
	flaky:Destroy()

	-- 2. Ref whose rollback set throws an expected destroyed/disposed error does NOT warn
	local deadCalls = 0
	const deadRef = Flux.signal(nil :: Frame?, function(a: Frame?, b: Frame?): boolean
		deadCalls += 1
		if deadCalls == 2 then
			error("target node was destroyed", 0)
		end
		return a == b
	end)

	const quietWarned = env.warnings(function()
		expectError(function()
			Flux.new("Frame")({
				Flux.ref(deadRef),
				Parent = destroyedParent,
			})
		end, "locked", "parent error propagates when ref reports destroyed")
	end)
	expect.eq(deadCalls, 2, "dead ref signal ran both initial set and rollback set")
	expect.eq(#quietWarned, 0, "expected destroyed/disposed rollback error is suppressed silently")
	deadRef:Destroy()

	-- 3. Flux.clean accepts direct Flux handle expressions (spring, Clock.slot, scope) and tears them down
	const sp = Flux.spring(0)
	const sl = Flux.Clock.slot()
	local innerCleaned = 0
	const subScope = Flux.scope(function()
		Flux.cleanup(function()
			innerCleaned += 1
		end)
	end)
	const holder = Flux.new("Frame")({
		Flux.clean(sp, sl, subScope),
	})
	holder:Destroy()
	expect.eq(innerCleaned, 1, "Flux.clean disposes Flux handles on instance destroy")
end)

test(
	"UICorner · CornerRadius expands only to unset individual corners across new, edit, Find, template, and Defaults",
	function()
		const UDim = env.UDim
		const function px(offset: number): UDim
			return UDim.new(0, offset)
		end

		-- 1. Flux.new static, reactive signal, getter (evaluated once), single-target getter, and all-4 override
		const rSig = Flux.signal(px(12))
		local getterCalls = 0
		const rFn = function()
			getterCalls += 1
			return rSig()
		end
		local skippedCalls = 0
		const skippedFn = function()
			skippedCalls += 1
			return px(99)
		end

		const s = Flux.scope(function()
			const cStatic = Flux.new("UICorner")({
				CornerRadius = px(10),
				BottomLeftRadius = px(2),
			})
			expect.eq(cStatic.TopLeftRadius, px(10), "static new sets TopLeftRadius")
			expect.eq(cStatic.TopRightRadius, px(10), "static new sets TopRightRadius")
			expect.eq(cStatic.BottomRightRadius, px(10), "static new sets BottomRightRadius")
			expect.eq(cStatic.BottomLeftRadius, px(2), "static new preserves BottomLeftRadius")

			const cSig = Flux.new("UICorner")({
				CornerRadius = rSig,
				BottomLeftRadius = px(3),
			})
			const cFn = Flux.new("UICorner")({
				CornerRadius = rFn,
				BottomLeftRadius = px(4),
			})
			const cOne = Flux.new("UICorner")({
				CornerRadius = rSig,
				TopLeftRadius = px(1),
				TopRightRadius = px(2),
				BottomLeftRadius = px(3),
			})
			const cAll = Flux.new("UICorner")({
				CornerRadius = skippedFn,
				TopLeftRadius = px(1),
				TopRightRadius = px(2),
				BottomLeftRadius = px(3),
				BottomRightRadius = px(4),
			})
			flush()

			expect.eq(getterCalls, 1, "multi-corner getter evaluates once on init")
			expect.eq(skippedCalls, 0, "getter skipped when all 4 corners are explicit")
			expect.eq(cSig.TopLeftRadius, px(12), "signal new initializes TopLeftRadius")
			expect.eq(cSig.BottomLeftRadius, px(3), "signal new keeps BottomLeftRadius")
			expect.eq(cFn.TopRightRadius, px(12), "getter new initializes TopRightRadius")
			expect.eq(cFn.BottomLeftRadius, px(4), "getter new keeps BottomLeftRadius")
			expect.eq(cOne.BottomRightRadius, px(12), "single unset corner tracks signal")
			expect.eq(cOne.TopLeftRadius, px(1), "single-unset preserves TopLeftRadius")
			expect.eq(cAll.BottomRightRadius, px(4), "all-4 override keeps BottomRightRadius")

			rSig:set(px(20))
			flush()
			expect.eq(getterCalls, 2, "multi-corner getter evaluates once per update")
			expect.eq(cSig.TopLeftRadius, px(20), "signal update writes TopLeftRadius")
			expect.eq(cSig.TopRightRadius, px(20), "signal update writes TopRightRadius")
			expect.eq(cSig.BottomRightRadius, px(20), "signal update writes BottomRightRadius")
			expect.eq(cSig.BottomLeftRadius, px(3), "signal update never overwrites BottomLeftRadius")
			expect.eq(cFn.TopLeftRadius, px(20), "getter update writes TopLeftRadius")
			expect.eq(cFn.BottomLeftRadius, px(4), "getter update never overwrites BottomLeftRadius")
			expect.eq(cOne.BottomRightRadius, px(20), "single unset corner updates")
			expect.eq(cOne.BottomLeftRadius, px(3), "single-unset keeps BottomLeftRadius")

			-- 2. Nested prop tables in all merge positions
			const n1 = Flux.new("UICorner")({ { CornerRadius = px(14) }, BottomLeftRadius = px(1) })
			const n2 = Flux.new("UICorner")({ CornerRadius = px(14), { BottomLeftRadius = px(1) } })
			const n3 =
				Flux.new("UICorner")({ { TopLeftRadius = px(5) }, { BottomLeftRadius = px(6) }, CornerRadius = px(14) })
			expect.eq(n1.TopLeftRadius, px(14), "nested inner CornerRadius applies to unset TL")
			expect.eq(n1.BottomLeftRadius, px(1), "nested outer BottomLeftRadius wins")
			expect.eq(n2.TopRightRadius, px(14), "nested outer CornerRadius applies to unset TR")
			expect.eq(n2.BottomLeftRadius, px(1), "nested inner BottomLeftRadius wins")
			expect.eq(n3.TopLeftRadius, px(5), "nested leftmost TopLeftRadius preserved")
			expect.eq(n3.BottomLeftRadius, px(6), "nested inner BottomLeftRadius preserved")
			expect.eq(n3.TopRightRadius, px(14), "nested outer CornerRadius fills TR")
			expect.eq(n3.BottomRightRadius, px(14), "nested outer CornerRadius fills BR")

			-- 3. Flux.model reverse-syncs from TopLeftRadius when unset, else first unset corner
			const m1 = Flux.signal(px(8))
			const cm1 = Flux.new("UICorner")({ CornerRadius = Flux.model(m1), BottomLeftRadius = px(2) })
			expect.eq(cm1.TopLeftRadius, px(8), "model writes unset TopLeftRadius")
			expect.eq(cm1.BottomLeftRadius, px(2), "model keeps BottomLeftRadius")
			cm1.TopLeftRadius = px(18)
			settle()
			flush()
			expect.eq(m1(), px(18), "model reverse-syncs from TopLeftRadius")
			expect.eq(cm1.TopRightRadius, px(18), "model propagates to unset TopRightRadius")
			expect.eq(cm1.BottomLeftRadius, px(2), "model reverse-sync preserves BottomLeftRadius")

			const m2 = Flux.signal(px(9))
			const cm2 = Flux.new("UICorner")({ CornerRadius = Flux.model(m2), TopLeftRadius = px(1) })
			cm2.TopRightRadius = px(15)
			settle()
			flush()
			expect.eq(m2(), px(15), "model falls back to first unset corner (TopRightRadius)")
			expect.eq(cm2.BottomRightRadius, px(15), "model fallback propagates to BottomRightRadius")
			expect.eq(cm2.TopLeftRadius, px(1), "model fallback keeps TopLeftRadius")

			-- 4. Flux.edit releases prior CornerRadius / individual corner bindings cleanly
			const prevR = Flux.signal(px(6))
			const blSig = Flux.signal(px(2))
			const nextR = Flux.signal(px(10))
			const edited = Flux.new("UICorner")({})
			Flux.edit(edited)({ CornerRadius = prevR })
			flush()
			Flux.edit(edited)({ CornerRadius = nextR, BottomLeftRadius = blSig })
			flush()
			expect.eq(edited.TopLeftRadius, px(10), "edit replaces CornerRadius binding with expanded binding")
			expect.eq(edited.BottomLeftRadius, px(2), "edit binds BottomLeftRadius")
			prevR:set(px(30))
			flush()
			expect.eq(edited.TopLeftRadius, px(10), "previous CornerRadius binding was released")
			expect.eq(edited.BottomLeftRadius, px(2), "previous CornerRadius binding cannot clobber BottomLeftRadius")

			Flux.edit(edited)({ CornerRadius = px(4) })
			flush()
			expect.eq(edited.CornerRadius, px(4), "direct CornerRadius edit sets CornerRadius")
			if env.IS_ROBLOX then
				expect.eq(edited.TopLeftRadius, px(4), "direct CornerRadius edit sets TopLeftRadius")
				expect.eq(edited.BottomLeftRadius, px(4), "direct CornerRadius edit sets BottomLeftRadius")
			end
			const tlAfterReset, blAfterReset = edited.TopLeftRadius, edited.BottomLeftRadius
			nextR:set(px(25))
			blSig:set(px(26))
			flush()
			expect.eq(
				edited.TopLeftRadius,
				tlAfterReset,
				"direct CornerRadius edit released expanded TopLeftRadius binding"
			)
			expect.eq(
				edited.BottomLeftRadius,
				blAfterReset,
				"direct CornerRadius edit released BottomLeftRadius binding"
			)

			-- 5. Flux.Find selector goes through Flux.edit
			const host = Flux.new("Frame")({ Flux.new("UICorner")({}) })
			Flux.edit(host)({
				Find.ChildClass("UICorner")({
					CornerRadius = rSig,
					BottomLeftRadius = px(5),
				}),
			})
			flush()
			const foundCorner = host:FindFirstChildOfClass("UICorner") :: UICorner
			expect.eq(foundCorner.TopLeftRadius, px(20), "Find.ChildClass applies expanded CornerRadius")
			expect.eq(foundCorner.BottomLeftRadius, px(5), "Find.ChildClass keeps BottomLeftRadius")

			-- 6. Flux.template expands a CornerRadius prop only to corners without their own radius
			type CornerProps = { radius: any, corner: UDim? }
			const Corner = Flux.template(function(props: CornerProps)
				return Flux.new("UICorner")({ CornerRadius = props.radius, BottomLeftRadius = px(2) })
			end)
			const Card = Flux.template(function(props: CornerProps)
				return Flux.new("Frame")({
					Flux.new("UICorner")({ CornerRadius = props.radius, BottomLeftRadius = props.corner }),
				})
			end)
			const corner = Corner({ radius = rSig })
			const cardCorner = Card({ radius = rSig, corner = px(3) }):FindFirstChildOfClass("UICorner") :: UICorner
			flush()
			expect(
				corner.TopLeftRadius == px(20) and corner.BottomLeftRadius == px(2),
				"a fixed corner keeps its radius"
			)
			expect(
				cardCorner.TopRightRadius == px(20) and cardCorner.BottomLeftRadius == px(3),
				"so does one from a prop"
			)
			rSig:set(px(16))
			flush()
			expect(corner.TopRightRadius == px(16) and corner.BottomLeftRadius == px(2))
			expect(cardCorner.TopRightRadius == px(16) and cardCorner.BottomLeftRadius == px(3))
		end)

		-- 7. Custom Flux.Defaults.UICorner.CornerRadius respects explicit and default individual corners
		const prevDefault = Flux.Defaults.UICorner
		const okDef, errDef = pcall(function()
			Flux.Defaults.UICorner = { CornerRadius = px(12) }
			const d1 = Flux.new("UICorner")({ BottomLeftRadius = px(0) })
			expect.eq(d1.TopLeftRadius, px(12), "default CornerRadius applies to unset TopLeftRadius")
			expect.eq(d1.TopRightRadius, px(12), "default CornerRadius applies to unset TopRightRadius")
			expect.eq(d1.BottomRightRadius, px(12), "default CornerRadius applies to unset BottomRightRadius")
			expect.eq(d1.BottomLeftRadius, px(0), "default CornerRadius preserves explicit BottomLeftRadius")

			const dNested = Flux.new("UICorner")({ { BottomLeftRadius = px(0) } })
			expect.eq(dNested.TopLeftRadius, px(12), "default CornerRadius applies with nested BottomLeftRadius")
			expect.eq(dNested.BottomLeftRadius, px(0), "default CornerRadius preserves nested BottomLeftRadius")

			Flux.Defaults.UICorner = { CornerRadius = px(12), TopLeftRadius = px(4) }
			const dBoth = Flux.new("UICorner")({})
			expect.eq(dBoth.TopLeftRadius, px(4), "default CornerRadius preserves default TopLeftRadius")
			expect.eq(dBoth.TopRightRadius, px(12), "default CornerRadius fills default TopRightRadius")
		end)
		Flux.Defaults.UICorner = prevDefault
		s:Destroy()
		if not okDef then
			error(errDef, 0)
		end

		-- 8. In headless mode, simulate Roblox's exact UICorner.CornerRadius coupling (writes all 4, reads TopLeftRadius)
		if not env.IS_ROBLOX then
			const Compat = require("../../src/Compat") :: any
			const origInst = Compat.Instance
			const function makeCoupledCorner()
				const backing = origInst.new("UICorner")
				return setmetatable({}, {
					__type = "Instance",
					__index = function(_self: any, key: any)
						if key == "CornerRadius" then
							return backing.TopLeftRadius
						elseif key == "Clone" then
							return function(_s: any)
								const copy = makeCoupledCorner()
								copy.TopLeftRadius = backing.TopLeftRadius
								copy.TopRightRadius = backing.TopRightRadius
								copy.BottomLeftRadius = backing.BottomLeftRadius
								copy.BottomRightRadius = backing.BottomRightRadius
								return copy
							end
						elseif key == "Destroy" then
							return function(_s: any)
								backing:Destroy()
							end
						elseif key == "IsA" then
							return function(_s: any, cls: string)
								return backing:IsA(cls)
							end
						end
						return backing[key]
					end,
					__newindex = function(_self: any, key: any, val: any)
						if key == "CornerRadius" then
							backing.TopLeftRadius = val
							backing.TopRightRadius = val
							backing.BottomLeftRadius = val
							backing.BottomRightRadius = val
							return
						end
						backing[key] = val
					end,
				})
			end
			Compat.Instance = {
				new = function(cls: string)
					if cls == "UICorner" then
						return makeCoupledCorner()
					end
					return origInst.new(cls)
				end,
			}
			const okSim, errSim = pcall(function()
				const sc = Flux.scope(function()
					const cr = Flux.signal(px(10))
					const c = Flux.new("UICorner")({
						CornerRadius = cr,
						BottomLeftRadius = px(2),
					})
					flush()
					expect.eq(c.TopLeftRadius, px(10), "coupled new sets TL")
					expect.eq(c.BottomLeftRadius, px(2), "coupled new preserves BL")
					cr:set(px(18))
					flush()
					expect.eq(c.TopRightRadius, px(18), "coupled reactive update sets TR")
					expect.eq(c.BottomLeftRadius, px(2), "coupled reactive update preserves BL")

					Flux.edit(c)({ CornerRadius = px(4) })
					flush()
					expect.eq(c.TopLeftRadius, px(4), "coupled direct edit resets TL")
					expect.eq(c.BottomLeftRadius, px(4), "coupled direct edit resets BL")
					cr:set(px(30))
					flush()
					expect.eq(c.TopLeftRadius, px(4), "coupled direct edit released old expanded binding")
				end)
				sc:Destroy()
			end)
			Compat.Instance = origInst
			if not okSim then
				error(errSim, 0)
			end
		end
	end
)

test("edit · a model tag replaced by an immediate listener during its first write stays released", function()
	const added: any = env.Compat.services.CollectionService:GetInstanceAddedSignal("Swapped")
	rawset(added, "Fire", added.FireImmediate)
	const old, new = Flux.signal(true), Flux.signal(true)
	const inst = Flux.new("Frame")({ Parent = workspace })
	local swapped = false
	const conn = added:Connect(function()
		if not swapped then
			swapped = true
			Flux.edit(inst)({ Flux.tag("Swapped", Flux.model(new)) })
		end
	end)
	Flux.edit(inst)({ Flux.tag("Swapped", Flux.model(old)) })
	flush()
	settle()
	expect(swapped, "the listener replaces the binding while the first write is running")
	new:set(false)
	flush()
	settle()
	expect(not inst:HasTag("Swapped"), "the replaced model no longer holds the tag")
	conn:Disconnect()
	rawset(added, "Fire", nil)
	inst:Destroy()
end)

test("new · destroying an instance whose cleanup disposes its owner destroys it once", function()
	local owner: any = nil
	local destroys = 0
	const scope, frame = Flux.scope(function()
		return Flux.new "Frame" {
			-- A tag listener makes Flux watch Destroying itself instead of leaving teardown to the scope.
			Flux.changed.tag("Any", function() end),
			Flux.clean(function()
				owner:Destroy()
			end),
		}
	end)
	owner = scope
	const inst: any = frame
	const destroy = inst.Destroy
	const okPatch = pcall(rawset, inst, "Destroy", function(self: any)
		destroys += 1
		return destroy(self)
	end)
	inst:Destroy()
	expect(not okPatch or destroys == 1, `Destroy ran {destroys} times`)
end)

-- The engine locks `Parent` while it destroys an instance, so a cleanup that disposes the scope that made it can't
-- destroy it again. The headless engine allows that, so this needs Roblox.
sert.test.roblox("new · a scope disposed while the engine destroys its instance neither throws nor warns", function()
	const text = Flux.signal("a")
	const Template = Flux.template(function()
		return Flux.new "TextLabel" { Text = text }
	end)
	const makers = {
		["without bindings"] = function()
			return Flux.new "Frame" {}
		end,
		bound = function()
			return Flux.new "TextLabel" { Text = text }
		end,
		["with a ref callback"] = function()
			return Flux.new "TextLabel" { Text = text, Flux.ref(function() end) }
		end,
		["after a sibling"] = function()
			Flux.new "TextLabel" { Text = text }
			return Flux.new "TextLabel" { Text = text }
		end,
		["from a template"] = Template,
	}
	const disposers = {
		["Flux.clean"] = function(inst: Instance, stop: () -> ())
			Flux.edit(inst) { Flux.clean(stop) }
		end,
		Destroying = function(inst: Instance, stop: () -> ())
			inst.Destroying:Connect(stop)
		end,
		["a child's Destroying"] = function(inst: Instance, stop: () -> ())
			const child = Instance.new("Frame")
			child.Parent = inst
			child.Destroying:Connect(stop)
		end,
	}
	for made, make in makers do
		for via, connect in disposers do
			for _, destroyParent in { false, true } do
				const case = `{made}, via {via}, destroying {if destroyParent then "its parent" else "it"}`
				const holder = Instance.new("Folder")
				local inst: any, thrown: any, cleaned = nil, nil, 0
				const scope = Flux.scope(function()
					inst = make()
					Flux.cleanup(function()
						cleaned += 1
					end)
				end)
				inst.Parent = holder
				connect(inst, function()
					const ok, err = pcall(scope.Destroy, scope)
					if not ok then
						thrown = err
					end
				end)
				const warnings = env.warnings(function()
					(if destroyParent then holder else inst):Destroy()
				end)
				expect.eq(thrown, nil, `{case}: disposing the scope doesn't throw`)
				expect.eq(warnings, {}, `{case}: no cleanup error`)
				expect.eq(cleaned, 1, `{case}: the scope's other cleanups run once`)
				expect.eq(inst.Parent, nil, `{case}: the instance is gone`)
			end
		end
	end
end)

test("template · keeps every nested handler and what each side of a clash wins", function()
	const function build(props: any)
		return Flux.new "TextButton" {
			Name = "Row",
			Activated = props.outer,
			{ Activated = props.inner },
			Flux.attr("Kind", props.kind),
			Flux.attr("Kind", "fixed"),
			Flux.attr("Outer", "outer"),
			{ Flux.attr("Outer", props.kind), Flux.attr("Nested", props.kind) },
			Flux.tag("On", props.off),
			Flux.tag("On"),
			Flux.attr({ Mapped = props.kind, Both = props.kind }),
			Flux.attr({ Mapped = "fixed" }),
			Flux.tag({ props.kind, { Listed = props.on, Off = props.off } }),
		}
	end
	const template = Flux.template(build)
	for name, make in { new = build, template = template } :: { [string]: any } do
		const calls = {}
		const button: any = make({
			outer = function()
				calls.outer = true
			end,
			inner = function()
				calls.inner = true
			end,
			kind = "row",
			on = true,
			off = false,
		})
		if not env.IS_ROBLOX then
			button.Activated:Fire()
			env.settle()
			expect.eq(calls, { outer = true, inner = true }, `{name}: both handlers run`)
		end
		expect.eq(button:GetAttribute("Kind"), "fixed", `{name}: the rightmost attribute wins`)
		expect.eq(button:GetAttribute("Outer"), "outer", `{name}: the outer attribute wins`)
		expect.eq(button:GetAttribute("Nested"), "row", `{name}: a nested one still applies`)
		expect(button:HasTag("On"), `{name}: the rightmost tag wins`)
		expect.eq(button:GetAttribute("Mapped"), "fixed", `{name}: the rightmost map wins`)
		expect.eq(button:GetAttribute("Both"), "row", `{name}: the rest of a map still applies`)
		expect(button:HasTag("row") and button:HasTag("Listed"), `{name}: tags in lists apply`)
		button:Destroy()
	end
end)

test("template · CornerRadius fills around corners set in a nested table", function()
	const function build(props: any)
		return Flux.new "UICorner" { CornerRadius = props.radius, { TopLeftRadius = UDim.new(0, 4) } }
	end
	for name, make in { new = build, template = Flux.template(build) } :: { [string]: any } do
		const corner: any = make({ radius = UDim.new(0, 20) })
		expect.eq(corner.TopLeftRadius, UDim.new(0, 4), `{name}: the corner with its own radius`)
		expect.eq(corner.TopRightRadius, UDim.new(0, 20), `{name}: the rest`)
		corner:Destroy()
	end
end)

test("template · directives don't move children in a template built from another", function()
	const function build(props: any)
		return Flux.new "Frame" {
			Flux.list(),
			Flux.new "Frame" { Name = "a" },
			{ Flux.attr("X", props.x), Flux.attr("Y", props.x) },
			props.b,
			{ Flux.attr("Z", props.x), Flux.new "Frame" { Name = "c" } },
			props.d,
			Flux.new "Frame" { Name = "e" },
		}
	end
	const inner = Flux.template(build)
	const outer = Flux.template(function(props: any)
		return inner({ x = props.x, b = props.b, d = props.d })
	end)
	for name, make in { new = build, template = inner, nested = outer } :: { [string]: any } do
		const frame: any = make({
			x = 1,
			b = Flux.new "Frame" { Name = "b" },
			d = Flux.new "Frame" { Name = "d" },
		})
		const children: { any } = {}
		for _, ch in frame:GetChildren() do
			if ch:IsA("GuiObject") then
				table.insert(children, ch)
			end
		end
		table.sort(children, function(a: any, b: any)
			return a.LayoutOrder < b.LayoutOrder
		end)
		const names = {}
		for index, child in children do
			names[index] = child.Name
		end
		expect.eq(table.concat(names), "abcde", name)
		frame:Destroy()
	end
end)

test("new · what a child's own listener reads isn't tracked by the effect that builds it", function()
	const builders: { [string]: (Instance) -> Instance } = {
		new = function(child)
			return Flux.new "Frame" { child }
		end,
		nested = function(child)
			return Flux.new "Frame" { { child } }
		end,
		edit = function(child)
			return Flux.edit(Instance.new("Frame")) { child }
		end,
	}
	for name, make in builders do
		const value, runs = Flux.signal(0), { 0 }
		const effect = Flux.effect(function()
			runs[1] += 1
			const child = Instance.new("Frame")
			for _, event in { child.AncestryChanged, child:GetPropertyChangedSignal("LayoutOrder") } :: { any } do
				event:Connect(function()
					value()
				end)
			end
			make(child)
		end)
		flush()
		env.settle()
		value:set(1)
		flush()
		expect.eq(runs[1], 1, name)
		effect:Destroy()
	end
end)

test("edit · a ref set inside Flux.Find goes back when the edit fails", function()
	const ref = Flux.signal(nil :: Instance?)
	const frame, child, dead = Instance.new("Frame"), Instance.new("Frame"), Instance.new("Frame")
	child.Name, child.Parent = "Child", frame
	dead:Destroy()
	const ok = pcall(function()
		Flux.edit(frame) { Flux.Find.Child "Child" { Flux.ref(ref) }, dead }
	end)
	expect(not ok, "a destroyed child can't be parented")
	expect.eq(ref:peek(), nil)
	frame:Destroy()
end)

test("new · a missing property table says what was expected", function()
	const _, newErr = pcall(function()
		(Flux.new "Frame" :: any)()
	end)
	expect.contains(tostring(newErr), 'Flux.new "Frame" expects a table of properties, got nil')
	expect.contains(tostring(newErr), "Edit.spec")
	const _, editErr = pcall(function()
		(Flux.edit(Instance.new("Frame")) :: any)()
	end)
	expect.contains(tostring(editErr), "Flux.edit expects a table of properties, got nil")
end)

test("children · a list drops a child that another list held before it was removed or moved", function()
	const card = Flux.new "Frame" {}
	const hand, board = Flux.signal({} :: any), Flux.signal({} :: any)
	const p = Flux.new "Frame" { board }
	const scope = Flux.scope(function()
		Flux.edit(p) {
			Flux.computed(function()
				return hand()
			end),
		}
	end)
	flush()
	hand:set({ card })
	flush()
	scope:Destroy()
	expect(card.Parent == nil, "the removed list lets go of it")
	board:set({ card })
	flush()
	expect(card.Parent == p, "the other list places it")
	const warned = env.warnings(function()
		board:set({})
		flush()
	end)
	expect(card.Parent == nil and #warned == 0, `it leaves with that list: {warned[1]}`)

	const a, b = Flux.new "Frame" {}, Flux.new "Frame" {}
	const l1, l2 = Flux.signal({} :: any), Flux.signal({} :: any)
	const first, second = Flux.new "Frame" { l1, l2 }, Flux.new "Frame" {}
	flush()
	l1:set({ a })
	flush()
	Flux.edit(second) { l1 }
	flush()
	expect(a.Parent == second, "the list moved with its child")
	l2:set({ b, a })
	flush()
	expect(a.Parent == first, "the other list takes it back")
	l2:set({ b })
	flush()
	expect(a.Parent == nil, "and drops it")
end)

test("new · layout-gated auto-LayoutOrder, trimmed BorderColor3 default, and parent-owned nested children", function()
	-- 1. Non-layout container leaves LayoutOrder untouched
	const a, b, c = Flux.new("TextLabel")({}), Flux.new("TextLabel")({}), Flux.new("TextButton")({})
	const plain = Flux.new("Frame")({ a, b, c })
	expect(a.LayoutOrder == 0 and b.LayoutOrder == 0 and c.LayoutOrder == 0, "non-layout container keeps LayoutOrder 0")
	plain:Destroy()

	-- 2. Layout present (trailing Flux.list, raw Instance.new UIListLayout, or added later via Flux.edit) auto-numbers
	const t1, t2 = Flux.new("TextLabel")({}), Flux.new("TextLabel")({})
	const withTrailing = Flux.new("Frame")({ t1, t2, Flux.list() })
	expect(t1.LayoutOrder == 1 and t2.LayoutOrder == 2, "trailing Flux.list triggers auto LayoutOrder")
	withTrailing:Destroy()

	const r1, r2 = Flux.new("TextLabel")({}), Flux.new("TextLabel")({})
	const withRaw = Flux.new("Frame")({ Instance.new("UIListLayout"), r1, r2 })
	expect(r1.LayoutOrder == 1 and r2.LayoutOrder == 2, "raw UIListLayout triggers auto LayoutOrder")
	withRaw:Destroy()

	const l1, l2 = Flux.new("TextLabel")({}), Flux.new("TextLabel")({})
	const lateHost = Flux.new("Frame")({ l1, l2 })
	expect(l1.LayoutOrder == 0 and l2.LayoutOrder == 0, "before adding layout, LayoutOrder stays 0")
	Flux.edit(lateHost)({ Flux.list() })
	expect(l1.LayoutOrder == 1 and l2.LayoutOrder == 2, "adding UIListLayout via Flux.edit numbers existing children")
	lateHost:Destroy()

	-- 3. BorderColor3 omitted from GuiObject Defaults, while user override still applies
	expect.eq(Flux.Defaults.Frame.BorderColor3, nil, "BorderColor3 omitted from Frame Defaults")
	expect.eq(Flux.Defaults.Frame.BorderSizePixel, 0, "BorderSizePixel default remains 0")
	Flux.Defaults.Frame.BorderColor3 = Color3.new(0, 1, 0)
	const customDef = Flux.new("Frame")({})
	expect.eq(customDef.BorderColor3, Color3.new(0, 1, 0), "user-added BorderColor3 default still applies")
	Flux.Defaults.Frame.BorderColor3 = nil
	customDef:Destroy()
end)

test("new · anyBuiltinMutated invalidation and 1-2 child layout detection", function()
	-- 1. Mutating an existing builtin default invalidates the fast-default shortcut and applies the new field.
	const prevTransp = Flux.Defaults.Frame.BackgroundTransparency
	const beforeMut = Flux.new("Frame")({})
	expect.eq(beforeMut.BorderSizePixel, 0, "builtin fast default applies before mutation")
	Flux.Defaults.Frame.BackgroundTransparency = 0.5
	const afterMut = Flux.new("Frame")({})
	expect.eq(
		{ afterMut.BorderSizePixel, afterMut.BackgroundTransparency },
		{ 0, 0.5 },
		"mutating builtin Defaults table invalidates fast-default shortcut"
	)
	Flux.Defaults.Frame.BackgroundTransparency = prevTransp
	beforeMut:Destroy()
	afterMut:Destroy()

	-- 2. 1-child and 2-child scanNewChildrenOrder fast path.
	const n1 = Flux.new("TextLabel")({})
	const host1 = Flux.new("Frame")({ n1 })
	expect.eq(n1.LayoutOrder, 0, "1 non-layout child keeps LayoutOrder 0")
	host1:Destroy()

	const n2a, n2b = Flux.new("TextLabel")({}), Flux.new("TextLabel")({})
	const host2 = Flux.new("Frame")({ n2a, n2b })
	expect.eq({ n2a.LayoutOrder, n2b.LayoutOrder }, { 0, 0 }, "2 non-layout children keep LayoutOrder 0")
	host2:Destroy()

	const onlyLayoutHost = Flux.new("Frame")({ Flux.list() })
	const laterChild = Flux.new("TextLabel")({})
	Flux.edit(onlyLayoutHost)({ laterChild })
	expect.eq(laterChild.LayoutOrder, 1, "1-child UIListLayout marks parent as layout container")
	onlyLayoutHost:Destroy()

	const labelAfter = Flux.new("TextLabel")({})
	const layoutFirst = Flux.new("Frame")({ Flux.list(), labelAfter })
	expect.eq(labelAfter.LayoutOrder, 1, "2-child (layout, label) auto-numbers label")
	layoutFirst:Destroy()

	const labelBefore = Flux.new("TextLabel")({})
	const layoutSecond = Flux.new("Frame")({ labelBefore, Flux.list() })
	expect.eq(labelBefore.LayoutOrder, 1, "2-child (label, layout) auto-numbers label")
	layoutSecond:Destroy()

	-- 3. Auto-order floor from takeChildren with 2 children still applies even without UIListLayout.
	const taken, _ = Flux.takeChildren({ Flux.new("TextLabel")({}), Flux.new("TextLabel")({}) }, 10)
	const floorHost = Flux.new("Frame")({ taken[1], taken[2] })
	expect.eq({ taken[1].LayoutOrder, taken[2].LayoutOrder }, { 11, 12 }, "2-child auto-order floor still applies")
	floorHost:Destroy()
end)

test("edit · preserves user clean arrays matching numeric bind tags and remaps 3-level coalesced subtrees", function()
	-- 1. User clean arrays whose slot 1 matches PROP_TAG (-1) or FN_PROP_TAG (-2) still run normally.
	local ranA, ranB = 0, 0
	const s1 = Flux.scope(function()
		return Flux.new("Frame")({
			Flux.clean({
				-1,
				function()
					ranA += 1
				end,
			}),
			Flux.clean({
				-2,
				function()
					ranB += 1
				end,
			}),
		})
	end)
	s1:Destroy()
	expect.eq({ ranA, ranB }, { 1, 1 }, "numeric bind tags do not hijack user Flux.clean arrays")

	-- 2. Grandparent -> parent -> leaf coalescing remaps leaf bindings for both signal and function props.
	const sigA = Flux.signal("a0")
	const sigB = Flux.signal("b0")
	const sigC = Flux.signal("c0")
	local leaf: TextLabel = nil :: any
	local mid: Frame = nil :: any
	const s2 = Flux.scope(function()
		leaf = Flux.new("TextLabel")({
			Text = sigA,
			Name = function()
				return `leaf-{sigB()}`
			end,
		})
		mid = Flux.new("Frame")({
			Name = sigC,
			leaf,
		})
		return Flux.new("Frame")({
			mid,
		})
	end)
	flush()
	expect.eq(leaf.Text, "a0", "grandchild signal binding mounted")
	expect.eq(leaf.Name, "leaf-b0", "grandchild fn binding mounted")
	-- Re-editing leaf must find and release its coalesced bindings inside the grandparent's clean list.
	Flux.edit(leaf)({ Text = "static", Name = "static-name" })
	sigA:set("a1")
	sigB:set("b1")
	flush()
	expect.eq(leaf.Text, "static", "coalesced grandchild signal binding released on edit")
	expect.eq(leaf.Name, "static-name", "coalesced grandchild fn binding released on edit")
	s2:Destroy()
	sigA:Destroy()
	sigB:Destroy()
	sigC:Destroy()
end)
