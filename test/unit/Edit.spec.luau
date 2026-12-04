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
	end, "String expected, got number")
end)

test("edit · __TAG takes a string, an array, a node, a function or a mixed array; reactive tags swap", function()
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
			Flux.edit(frames[i])({ __TAG = case[1] })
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

test("edit · a __TAG node diffs its table or string value, keeping tags a static sibling declares", function()
	const frame = Instance.new("Frame")
	const tags = Flux.signal({ "A", "B" } :: any)
	const s = Flux.scope(function()
		Flux.edit(frame)({ __TAG = { "S", tags } })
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

test("edit · a __TAG node bound without an owner stops when the instance is destroyed", function()
	const frame = Instance.new("Frame")
	const status = Flux.signal("Idle")
	Flux.edit(frame)({ __TAG = status })
	status:set("Running")
	flush()
	expect.eq(tagsOf(frame), "Running", "the node's tag swaps on the flush")
	frame:Destroy()
	settle()
	status:set("Done")
	flush()
	expect.eq(tagsOf(frame), "Running", "the binding ends with the instance")
end)

test("edit · __EVENT rejects a node, a non-function value or an event key", function()
	const label = Instance.new("TextButton")
	const mirror = Flux.signal(nil)
	expectError(function()
		Flux.edit(label)({ __EVENT = { Text = mirror } })
	end, "use Flux.model(node) for two-way binding or Flux.property(instance, prop) to follow a property")
	expectError(function()
		Flux.edit(label)({ __EVENT = { __ATTR = { Level = mirror } } })
	end, "__EVENT.__ATTR.Level is a node")
	expectError(function()
		Flux.edit(label)({ __EVENT = { __TAG = { Boss = mirror } } })
	end, "__EVENT.__TAG.Boss is a node")
	expectError(function()
		Flux.edit(label)({ __EVENT = { Text = "nope" } })
	end, "expects a function")
	expectError(function()
		Flux.edit(label)({ __EVENT = { Activated = function() end } })
	end, "connect `Activated` as a top-level key")
	label:Destroy()
end)

test("edit · __EVENT listeners get the new value and end with the scope; a frozen map is taken as is", function()
	const label = Instance.new("TextLabel")
	label:SetAttribute("Score", 1)
	const texts, scores = {}, {}
	const s = Flux.scope(function()
		Flux.edit(label)({
			__EVENT = table.freeze({
				Text = function(text)
					table.insert(texts, text)
				end,
				__ATTR = table.freeze({
					Score = function(score)
						table.insert(scores, score)
					end,
				}),
			}),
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
				__EVENT = {
					Text = function()
						table.insert(seen, `listener {ctx:get()}`)
					end,
				},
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
			__EVENT = {
				Text = function()
					seen = ctx:get()
				end,
			},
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
	text("world")
	count(2)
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
		Flux.new("Frame")({ first, second, third })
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

test("new · Flux.model two-way binds an attribute via __ATTR", function()
	const level = Flux.signal(1)
	local frame
	const s = Flux.scope(function()
		frame = Flux.new("Frame")({
			__ATTR = { Level = Flux.model(level) },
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

test("new · __REF (callback and node forms)", function()
	local captured
	const refNode = Flux.signal(nil)
	const s = Flux.scope(function()
		Flux.new("Frame")({
			__REF = function(inst)
				captured = inst
			end,
		})
		Flux.new("Frame")({ __REF = refNode })
	end)
	expect(captured ~= nil and captured:IsA("Frame"), "__REF callback received the instance")
	expect(refNode() ~= nil and refNode():IsA("Frame"), "__REF node set to the instance")
	s:Destroy()
end)

test("new · __ATTR sets static attributes", function()
	const f = Flux.new("Frame")({ __ATTR = { Level = 7, Tag = "boss" } })
	expect(f:GetAttribute("Level") == 7, "static numeric attribute set")
	expect(f:GetAttribute("Tag") == "boss", "static string attribute set")
	f:Destroy()
end)

test("new · directive keys in nested tables at numeric indices", function()
	const lvl = Flux.signal(1)
	const status = Flux.signal("Idle")
	local cleaned = 0
	local captured
	local f
	const s = Flux.scope(function()
		f = Flux.new("Frame")({
			{ __ATTR = { Level = lvl } },
			{ __ATTR = { Kind = "NPC" } },
			{ __TAG = { "Enemy", status } },
			{
				__REF = function(inst)
					captured = inst
				end,
			},
			{
				__CLEAN = {
					function()
						cleaned += 1
					end,
				},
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
	expect(cleaned == 1, "nested __CLEAN ran on scope destroy")
end)

test("edit · nested event and tag directives accumulate", function()
	const label = Instance.new("TextLabel")
	label.Text = "start"
	local a, b = 0, 0
	local mirror
	const function follow(text)
		mirror = text
	end
	const s = Flux.scope(function()
		Flux.edit(label)({
			{ __TAG = "Enemy" },
			{ __TAG = "Boss" },
			{
				__EVENT = {
					Text = function()
						a += 1
					end,
				},
			},
			{
				__EVENT = {
					Text = function()
						b += 1
					end,
				},
			},
			{ __EVENT = { Text = follow } },
		})
	end)
	expect(label:HasTag("Enemy") and label:HasTag("Boss"), "each nested tag applied")
	label.Text = "next"
	settle()
	expect(a == 1 and b == 1, "both nested event handlers connected")
	expect(mirror == "next", "and a third, called with the new value")
	label:Destroy()
	s:Destroy()
end)

test("new · duplicate attr names dedupe with the root table winning", function()
	local f
	const s = Flux.scope(function()
		f = Flux.new("Frame")({
			__ATTR = { Kind = "root" },
			{ __ATTR = { Kind = "nested", Other = "kept" } },
		})
	end)
	expect(f:GetAttribute("Kind") == "root", "root __ATTR wins over a nested duplicate")
	expect(f:GetAttribute("Other") == "kept", "non-duplicate nested attr still applied")
	s:Destroy()
end)

test("new · __ATTR sets static, node, function, and Flux.model attributes", function()
	const level = Flux.signal(3)
	const bonus = Flux.signal(2)
	const twoWay = Flux.signal("initial")
	local frame
	const s = Flux.scope(function()
		frame = Flux.new("Frame")({
			__ATTR = {
				Kind = "Boss",
				Level = level,
				Total = function()
					return level() + bonus()
				end,
				Status = Flux.model(twoWay),
			},
		})
	end)
	flush()
	expect(frame:GetAttribute("Kind") == "Boss", "static __ATTR assigned")
	expect(frame:GetAttribute("Level") == 3, "node __ATTR initial value")
	expect(frame:GetAttribute("Total") == 5, "function __ATTR initial value")
	expect(frame:GetAttribute("Status") == "initial", "Flux.model __ATTR initial value")

	level:set(10)
	flush()
	expect(frame:GetAttribute("Level") == 10, "node __ATTR updates")
	expect(frame:GetAttribute("Total") == 12, "function __ATTR updates")

	frame:SetAttribute("Status", "enraged")
	settle()
	expect(twoWay() == "enraged", "Flux.model __ATTR writes back when attribute changes")
	s:Destroy()
end)

test("new & edit · __TAG map sets static, node, function, and Flux.model tags", function()
	const alive = Flux.signal(true)
	const hp = Flux.signal(100)
	const stunned = Flux.signal(false)
	local frame
	const s = Flux.scope(function()
		frame = Flux.new("Frame")({
			Parent = workspace,
			__TAG = {
				Enemy = true,
				Ignored = false,
				Alive = alive,
				LowHealth = function()
					return hp() < 25
				end,
				Stunned = Flux.model(stunned),
			},
		})
	end)
	flush()
	expect(frame:HasTag("Enemy"), "static true __TAG map entry applied")
	expect(not frame:HasTag("Ignored"), "static false __TAG map entry not applied")
	expect(frame:HasTag("Alive"), "node __TAG map entry applied when truthy")
	expect(not frame:HasTag("LowHealth"), "function __TAG map entry false initially")
	expect(not frame:HasTag("Stunned"), "Flux.model __TAG map entry false initially")

	alive:set(false)
	hp:set(10)
	flush()
	expect(not frame:HasTag("Alive"), "node __TAG map entry removed when falsy")
	expect(frame:HasTag("LowHealth"), "function __TAG map entry added when truthy")

	frame:AddTag("Stunned")
	settle()
	expect(stunned() == true, "Flux.model __TAG map entry writes true back when tag is added")

	stunned:set(false)
	flush()
	expect(not frame:HasTag("Stunned"), "Flux.model __TAG map entry removes tag when node is set to false")

	-- Array refcount keeps tag alive even when sibling false map entry exists
	const shared = Instance.new("Frame")
	const s2 = Flux.scope(function()
		Flux.edit(shared)({
			__TAG = {
				"Shared",
				Shared = false,
			},
		})
	end)
	expect(shared:HasTag("Shared"), "managed array __TAG ref is preserved alongside map false")
	shared:Destroy()
	s2:Destroy()
	s:Destroy()
end)

test("new · _attr_Name prefix sets static, node, function, and Flux.model attributes", function()
	const level = Flux.signal(3)
	const bonus = Flux.signal(2)
	const twoWay = Flux.signal("initial")
	local frame
	const s = Flux.scope(function()
		frame = Flux.new("Frame")({
			_attr_Kind = "Boss",
			_attr_Level = level,
			_attr_Total = function()
				return level() + bonus()
			end,
			_attr_Status = Flux.model(twoWay),
		})
	end)
	flush()
	expect(frame:GetAttribute("Kind") == "Boss", "static _attr_Name assigned")
	expect(frame:GetAttribute("Level") == 3, "node _attr_Name initial value")
	expect(frame:GetAttribute("Total") == 5, "function _attr_Name initial value")
	expect(frame:GetAttribute("Status") == "initial", "Flux.model _attr_Name initial value")

	level:set(10)
	flush()
	expect(frame:GetAttribute("Level") == 10, "node _attr_Name updates")
	expect(frame:GetAttribute("Total") == 12, "function _attr_Name updates")

	frame:SetAttribute("Status", "enraged")
	settle()
	expect(twoWay() == "enraged", "Flux.model _attr_Name writes back when attribute changes")
	s:Destroy()
end)

test("new & edit · _tag_Name prefix sets static, node, function, and Flux.model tags", function()
	const alive = Flux.signal(true)
	const hp = Flux.signal(100)
	const stunned = Flux.signal(false)
	local frame
	const s = Flux.scope(function()
		frame = Flux.new("Frame")({
			Parent = workspace,
			_tag_Enemy = true,
			_tag_Ignored = false,
			_tag_Alive = alive,
			_tag_LowHealth = function()
				return hp() < 25
			end,
			_tag_Stunned = Flux.model(stunned),
		})
	end)
	flush()
	expect(frame:HasTag("Enemy"), "static true _tag_Name applied")
	expect(not frame:HasTag("Ignored"), "static false _tag_Name not applied")
	expect(frame:HasTag("Alive"), "node _tag_Name applied when truthy")
	expect(not frame:HasTag("LowHealth"), "function _tag_Name false initially")
	expect(not frame:HasTag("Stunned"), "Flux.model _tag_Name false initially")

	alive:set(false)
	hp:set(10)
	flush()
	expect(not frame:HasTag("Alive"), "node _tag_Name removed when falsy")
	expect(frame:HasTag("LowHealth"), "function _tag_Name added when truthy")

	frame:AddTag("Stunned")
	settle()
	expect(stunned() == true, "Flux.model _tag_Name writes true back when tag is added")

	stunned:set(false)
	flush()
	expect(not frame:HasTag("Stunned"), "Flux.model _tag_Name removes tag when node is set to false")

	const existing = Instance.new("Frame")
	existing:AddTag("Legacy")
	existing:AddTag("Shared")
	const s2 = Flux.scope(function()
		Flux.edit(existing)({
			_tag_Legacy = false,
			__TAG = "Shared",
			{
				_tag_Shared = false,
			},
		})
	end)
	expect(not existing:HasTag("Legacy"), "pre-existing unmanaged tag stripped when _tag_Name is false")
	expect(existing:HasTag("Shared"), "managed __TAG ref is preserved")
	existing:Destroy()
	s2:Destroy()
	s:Destroy()
end)

test("edit · _tag_Name replaces prior static, reactive, and Flux.model claims on the same tag", function()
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
			__TAG = "Kept",
			_tag_Kept = true,
			_tag_Static = true,
			_tag_Reactive = sig1,
			_tag_Getter = function()
				getterRuns += 1
				return getterSig()
			end,
			_tag_TwoWay = Flux.model(model1),
		})
	end)
	flush()
	expect(
		btn:HasTag("Kept")
			and btn:HasTag("Static")
			and btn:HasTag("Reactive")
			and btn:HasTag("Getter")
			and btn:HasTag("TwoWay"),
		"all initial _tag_Name bindings applied"
	)

	const s2 = Flux.scope(function()
		Flux.edit(btn)({
			_tag_Kept = false,
			_tag_Static = false,
			_tag_Reactive = sig2,
			_tag_Getter = false,
			_tag_TwoWay = Flux.model(model2),
		})
	end)
	flush()
	expect(btn:HasTag("Kept"), "__TAG ref stays when _tag_Kept claim is released")
	expect(not btn:HasTag("Static"), "static _tag_Name = false overrides prior _tag_Name = true")
	expect(not btn:HasTag("Reactive"), "new reactive _tag_Name overrides prior reactive _tag_Name")
	expect(not btn:HasTag("Getter"), "static false overrides prior getter _tag_Name")
	expect(not btn:HasTag("TwoWay") and model2() == false, "new Flux.model overrides prior Flux.model _tag_Name")

	const beforeRuns = getterRuns
	sig1:set(false)
	flush()
	sig1:set(true)
	getterSig:set(false)
	flush()
	expect(not btn:HasTag("Reactive"), "old reactive _tag_Name no longer drives the instance")
	expect(getterRuns == beforeRuns, "old getter _tag_Name node was disposed")

	sig2:set(true)
	flush()
	expect(btn:HasTag("Reactive"), "new reactive _tag_Name drives the instance")

	model1:set(false)
	flush()
	btn:AddTag("TwoWay")
	settle()
	expect(model2() == true and model1() == false, "only the new Flux.model receives tag writebacks")

	s2:Destroy()
	s:Destroy()
end)

test("edit · _PropName, __attr_Name, __tag_Name connect changed listeners and validate errors", function()
	const label = Instance.new("TextLabel")
	label.Parent = workspace
	label:SetAttribute("Score", 1)
	local seenText: string? = nil
	local seenScore: number? = nil
	local seenTag: boolean? = nil
	const s = Flux.scope(function()
		Flux.edit(label)({
			_Text = function(newText)
				seenText = newText
			end,
			__attr_Score = function(newScore)
				seenScore = newScore
			end,
			__tag_Marked = function(hasTag)
				seenTag = hasTag
			end,
		})
	end)
	expect(
		seenText == nil and seenScore == nil and seenTag == nil,
		"prefix changed listeners do not fire on initial connect"
	)

	label.Text = "hello"
	label:SetAttribute("Score", 42)
	label:AddTag("Marked")
	settle()
	expect(seenText == "hello", "_PropName listener received new property value")
	expect(seenScore == 42, "__attr_Name listener received new attribute value")
	expect(seenTag == true, "__tag_Name listener received true when tag added")

	label:RemoveTag("Marked")
	settle()
	expect(seenTag == false, "__tag_Name listener received false when tag removed")

	const bindable = Instance.new("BindableEvent")
	expectError(function()
		Flux.edit(bindable)({
			_Event = function() end,
		})
	end, "connect `Event` as a top-level key")
	bindable:Destroy()

	expectError(function()
		Flux.edit(label)({ _attr_ = 1 })
	end, 'after "_attr_" cannot be empty')
	expectError(function()
		Flux.edit(label)({ _tag_ = true })
	end, 'after "_tag_" cannot be empty')
	expectError(function()
		Flux.edit(label)({ _ = function() end })
	end, 'after "_" cannot be empty')
	expectError(function()
		Flux.edit(label)({ __attr_ = function() end })
	end, 'after "__attr_" cannot be empty')
	expectError(function()
		Flux.edit(label)({ __tag_ = function() end })
	end, 'after "__tag_" cannot be empty')
	expectError(function()
		Flux.edit(label)({ _Text = 123 :: any })
	end, '"_Text" expects a function')
	expectError(function()
		Flux.edit(label)({ __attr_Score = Flux.signal(0) :: any })
	end, '"__attr_Score" is a node')
	expectError(function()
		Flux.edit(label)({ __tag_Marked = Flux.signal(false) :: any })
	end, '"__tag_Marked" is a node')

	label:Destroy()
	s:Destroy()
end)

test("new · flattened tables deduplicate _attr_Name with __ATTR, _tag_Name, and _Prop/__attr_/__tag_", function()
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
			_attr_A = "root-prefix",
			__ATTR = { B = "root-table" },
			_tag_Boss = true,
			_Text = function()
				rootTextSeen += 1
			end,
			__attr_Count = function()
				rootAttrSeen += 1
			end,
			__tag_Tracked = function()
				rootTagSeen += 1
			end,
			{
				_attr_A = "child-prefix",
				_attr_B = "child-prefix-b",
				__ATTR = { A = "child-table" },
				_tag_Boss = false,
				_attr_C = "child-only",
				_Text = function()
					childTextSeen += 1
				end,
				__attr_Count = function()
					childAttrSeen += 1
				end,
				__tag_Tracked = function()
					childTagSeen += 1
				end,
			},
		})
	end)
	flush()
	expect(label:GetAttribute("A") == "root-prefix", "root _attr_A wins over flattened _attr_A and __ATTR.A")
	expect(label:GetAttribute("B") == "root-table", "root __ATTR.B wins over flattened _attr_B")
	expect(label:GetAttribute("C") == "child-only", "unseen flattened _attr_C is applied")
	expect(label:HasTag("Boss"), "root _tag_Boss wins over flattened _tag_Boss")
	expect(label.Parent == p1, "initial Parent getter mounted under p1")
	useSecond:set(true)
	flush()
	expect(label.Parent == p2, "Parent getter updated parent to p2")

	label.Text = "changed"
	label:SetAttribute("Count", 5)
	label:AddTag("Tracked")
	settle()
	expect(rootTextSeen == 1 and childTextSeen == 1, "both root and flattened _Text listeners fire (matching __EVENT)")
	expect(
		rootAttrSeen == 1 and childAttrSeen == 1,
		"both root and flattened __attr_Count listeners fire (matching __EVENT)"
	)
	expect(
		rootTagSeen == 1 and childTagSeen == 1,
		"both root and flattened __tag_Tracked listeners fire (matching __EVENT)"
	)

	s:Destroy()
	p1:Destroy()
	p2:Destroy()
end)

test("new · rightmost nested { base, rest } wins and root still overrides nested", function()
	const sig1 = Flux.signal(true)
	const sig2 = Flux.signal(false)
	const frame = Flux.new("Frame")({
		Name = "RootWon",
		__ATTR = { RootKey = "root" },
		__TAG = { Active = sig2 },
		{
			Name = "BaseName",
			ZIndex = 1,
			BackgroundTransparency = 0.25,
			__ATTR = { Shared = "first", OnlyFirst = 1 },
			__TAG = { Active = sig1, BaseTag = true },
		},
		{
			Name = "RestName",
			ZIndex = 9,
			__ATTR = { Shared = "second", RootKey = "overriddenByRoot" },
			__TAG = { BaseTag = false, RestTag = true },
		},
	})
	flush()
	expect.eq(frame.Name, "RootWon", "root scalar property wins over nested rest and base")
	expect.eq(frame.ZIndex, 9, "rightmost nested table wins over earlier base")
	expect.near(frame.BackgroundTransparency, 0.25, nil, "unoverridden base property kept")
	expect.eq(frame:GetAttribute("RootKey"), "root", "root __ATTR wins over nested __ATTR")
	expect.eq(frame:GetAttribute("Shared"), "second", "rightmost nested __ATTR wins over base __ATTR")
	expect.eq(frame:GetAttribute("OnlyFirst"), 1, "unoverridden base __ATTR preserved")
	expect(frame:HasTag("RestTag") and not frame:HasTag("BaseTag"), "rightmost nested __TAG map wins")
	expect(not frame:HasTag("Active"), "root __TAG map entry overrides nested __TAG map entry")
	sig1:set(false)
	flush()
	expect(not frame:HasTag("Active"), "displaced nested __TAG signal does not drive target")
	frame:Destroy()
	sig1:Destroy()
	sig2:Destroy()
end)

test("edit · __EVENT, __EVENT.__ATTR, and __EVENT.__TAG connect changed listeners and validate errors", function()
	const label = Instance.new("TextLabel")
	label.Parent = workspace
	label:SetAttribute("Score", 1)
	local seenText: string? = nil
	local seenScore: number? = nil
	local seenEventTag: boolean? = nil
	const s = Flux.scope(function()
		Flux.edit(label)({
			__EVENT = {
				Text = function(newText)
					seenText = newText
				end,
				__ATTR = {
					Score = function(newScore)
						seenScore = newScore
					end,
				},
				__TAG = {
					Pinned = function(hasTag)
						seenEventTag = hasTag
					end,
				},
			},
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
	expect(seenText == "hello", "__EVENT listener received new property value")
	expect(seenScore == 42, "__EVENT.__ATTR listener received new attribute value")
	expect(seenEventTag == true, "__EVENT.__TAG listener received true when tag added")

	label:RemoveTag("Pinned")
	settle()
	expect(seenEventTag == false, "__EVENT.__TAG listener received false when tag removed")

	label:Destroy()
	s:Destroy()
end)

test("new · nested flattened tables deduplicate __ATTR, __TAG map, and Parent while accumulating __EVENT", function()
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
			__ATTR = { A = "root-attr", B = "root-table" },
			__TAG = { Boss = true },
			__EVENT = {
				Text = function()
					rootTextSeen += 1
				end,
				__ATTR = {
					Count = function()
						rootAttrSeen += 1
					end,
				},
				__TAG = {
					Tracked = function()
						rootTagSeen += 1
					end,
				},
			},
			{
				__ATTR = { A = "child-attr", B = "child-attr-b", C = "child-only" },
				__TAG = { Boss = false },
				__EVENT = {
					Text = function()
						childTextSeen += 1
					end,
					__ATTR = {
						Count = function()
							childAttrSeen += 1
						end,
					},
					__TAG = {
						Tracked = function()
							childTagSeen += 1
						end,
					},
				},
			},
		})
	end)
	flush()
	expect(label:GetAttribute("A") == "root-attr", "root __ATTR.A wins over flattened __ATTR.A")
	expect(label:GetAttribute("B") == "root-table", "root __ATTR.B wins over flattened __ATTR.B")
	expect(label:GetAttribute("C") == "child-only", "unseen flattened __ATTR.C is applied")
	expect(label:HasTag("Boss"), "root __TAG.Boss wins over flattened __TAG.Boss")
	expect(label.Parent == p1, "initial Parent getter mounted under p1")
	useSecond:set(true)
	flush()
	expect(label.Parent == p2, "Parent getter updated parent to p2")

	label.Text = "changed"
	label:SetAttribute("Count", 5)
	label:AddTag("Tracked")
	settle()
	expect(rootTextSeen == 1 and childTextSeen == 1, "both root and flattened __EVENT.Text listeners fire")
	expect(rootAttrSeen == 1 and childAttrSeen == 1, "both root and flattened __EVENT.__ATTR.Count listeners fire")
	expect(rootTagSeen == 1 and childTagSeen == 1, "both root and flattened __EVENT.__TAG.Tracked listeners fire")

	s:Destroy()
	p1:Destroy()
	p2:Destroy()
end)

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

test("edit · __CLEAN runs once on an immediate destroy, owned or not; a node Parent keeps following", function()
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
				__CLEAN = {
					function()
						cleaned += 1
					end,
				},
			})
		end
		const s = if owned then Flux.scope(build) else build()
		expect(child.Parent == parentFrame, `node-driven Parent applied (owned: {owned})`)
		child:Destroy()
		settle()
		expect(cleaned == 1, `__CLEAN flushed on immediate destroy (owned: {owned})`)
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
end)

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
					__ATTR = { Score = Flux.model(attrSig) },
					__TAG = { "Static", tagSet, Flag = Flux.model(tagBool) },
					childrenSig,
				})
				propText = Flux.property(box, "Text")
				propAttr = Flux.property(box, "$Score")
				propFlag = Flux.property(box, "#Flag")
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
				const children = sut.box:GetChildren()
				sert.eq(#children, #state.mounted, "mounted child count")
				for idx, id in state.mounted do
					sert.eq(children[idx], sut.pool[id], `GetChildren()[{idx}]`)
					sert.eq((children[idx] :: Frame).LayoutOrder, idx, `GetChildren()[{idx}] LayoutOrder`)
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

test("edit · attribute and Parent overrides replace their bindings", function()
	const score = Flux.signal(1)
	const p1 = Instance.new("Folder")
	const p2 = Instance.new("Folder")
	const parent = Flux.signal(p1)
	local frame
	const s = Flux.scope(function()
		frame = Flux.new("Frame")({ __ATTR = { Score = score }, Parent = parent })
	end)
	flush()
	expect(frame:GetAttribute("Score") == 1 and frame.Parent == p1, "initial attribute and Parent bound")

	Flux.edit(frame)({ __ATTR = { Score = 7 }, Parent = p2 })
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
	const event = {}
	const function onClick() end
	const input = { variant = "filled", size = size, onClick = onClick, Name = "Save", [1] = child, __EVENT = event }

	const own, rest = Flux.split(input, { "variant", "size", "onClick" })
	expect(own.variant == "filled" and own.size == size and own.onClick == onClick, "named keys move by reference")
	expect(own.Name == nil and own[1] == nil, "nothing else lands in the named group")
	expect(
		rest.Name == "Save" and rest[1] == child and rest.__EVENT == event,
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

test("edit · LayoutOrder model/node pinning, Find numeric ordering, and __REF post-children ordering", function()
	const orderNode = Flux.signal(0)
	const c1 = Flux.new("Frame")({ Name = "C1", LayoutOrder = orderNode })
	const c2 = Flux.new("Frame")({ Name = "C2" })
	const parent = Flux.new("Frame")({ c1, c2 })
	flush()
	expect(
		c1.LayoutOrder == 0 and c2.LayoutOrder == 1,
		"reactive LayoutOrder=0 is pinned and not overwritten by auto-numbering"
	)
	parent:Destroy()

	const modelOrder = Flux.signal(0)
	const m1 = Flux.new("Frame")({ Name = "M1", LayoutOrder = Flux.model(modelOrder) })
	const m2 = Flux.new("Frame")({ Name = "M2" })
	const parent2 = Flux.new("Frame")({ m1, m2 })
	flush()
	expect(m1.LayoutOrder == 0 and m2.LayoutOrder == 1, "Flux.model LayoutOrder=0 is pinned and not overwritten")
	parent2:Destroy()

	local refSawChild = false
	local foundChild = false
	local refCleaned = false
	const host = Flux.new("Frame")({
		[10] = Flux.new("TextLabel")({ Name = "Second" }),
		[2] = Flux.new("TextLabel")({ Name = "Target", Text = "Initial" }),
		[5] = Flux.Find.Child("Target")({ Text = "Hydrated" }),
		__REF = function(inst: Instance)
			const target = inst:FindFirstChild("Target") :: TextLabel?
			refSawChild = target ~= nil
			foundChild = target ~= nil and target.Text == "Hydrated"
			return function()
				refCleaned = true
			end
		end,
	})
	expect(refSawChild and foundChild, "__REF runs after numeric children and Find selectors")
	expect(
		(host:FindFirstChild("Target") :: TextLabel).LayoutOrder == 1
			and (host:FindFirstChild("Second") :: TextLabel).LayoutOrder == 2,
		"sparse numeric child keys sort in ascending order"
	)
	host:Destroy()
	expect(refCleaned, "__REF cleanup function runs on Destroy")

	const auto1 = Flux.new("Frame")({ BackgroundTransparency = 0 })
	const auto2 = Flux.new("Frame")({ BackgroundTransparency = Flux.signal(0.5) })
	const auto3 = Flux.new("Frame")({ Visible = Flux.model(Flux.signal(true)) })
	const autoHost = Flux.new("Frame")({ auto1, auto2, auto3 })
	flush()
	expect(
		auto1.LayoutOrder == 1 and auto2.LayoutOrder == 2 and auto3.LayoutOrder == 3,
		"non-LayoutOrder zero/node/model properties do not pin LayoutOrder=0"
	)
	autoHost:Destroy()

	const preTagged = Instance.new("Folder")
	const tagSig = Flux.signal(1 :: any)
	Flux.edit(preTagged)({ __TAG = { Preexisting = Flux.model(tagSig) } })
	expect(tagSig:peek() == true, "map __TAG model normalizes initial HasTag boolean")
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
		_Active = function()
			activeChanges += 1
		end,
	})
	inputBox.Active = not inputBox.Active
	settle()
	expect(activeChanges == 1, "_Active connects Active property listener rather than _attr_")
	inputBox:Destroy()

	-- Multi-source tag refcounting across 3 sources
	const tagHost = Flux.new("Folder")({ Parent = workspace })
	const t1 = Flux.signal(true)
	const t2 = Flux.signal(true)
	const t3 = Flux.signal(true)
	Flux.edit(tagHost)({
		__TAG = { Flux.pick(t1, "SharedTag", nil), Flux.pick(t2, "SharedTag", nil), Flux.pick(t3, "SharedTag", nil) },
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
			__TAG = {
				DynTag = function()
					return dynSig()
				end,
				function()
					return if dynSig() then "ArrTag" else nil
				end,
			},
			__ATTR = {
				DynNum = function()
					return if dynSig() then 10 else 20
				end,
			},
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
	"edit & split · diamond default cloning, non-table split args, __TAG model guard, and sorted deferred inits",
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

		-- 3. __TAG rejects Flux.model
		const tagNode = Flux.signal(true)
		const tagHost = Instance.new("Frame")
		expectError(function()
			Flux.edit(tagHost)({
				__TAG = Flux.model(tagNode) :: any,
			})
		end)
		tagHost:Destroy()
		tagNode:Destroy()

		-- 4. Reactive tag cleanup guard prevents updates after destroy
		const dynTag = Flux.signal("Alpha" :: any)
		const dynFrame = Flux.new("Frame")({
			__TAG = dynTag,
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
					__ATTR = { Ready = true },
					__CLEAN = {
						function()
							leakedScopeCalls += 1
						end,
					},
					NoSuchPropertyForBoom = 123 :: any,
				})
			end)
		end)
		expect(leakedScopeCalls == 1, "throwing Flux.new runs __CLEAN cleanup synchronously without leaking")
		outer:Destroy()
		leakProbe:Destroy()
	end
)

test(
	"edit · tag refcounting/cleanup, nested Parent vs root Parent, nested action destroy guard, and split table props",
	function()
		-- 1. Shared tag refcounting across two separate reactive edits + double cleanup + reactive map __TAG
		const target = Instance.new("Frame")
		const tags1 = Flux.signal({ "Shared", "First" } :: any)
		const tags2 = Flux.signal({ "Shared" } :: any)
		const roleSig = Flux.signal(true)
		const sRole = Flux.scope(function()
			Flux.edit(target)({ __TAG = { Role = roleSig } })
		end)
		Flux.edit(target)({ __TAG = tags1 })
		const c2 = Flux.scope(function()
			Flux.edit(target)({ __TAG = tags2 })
		end)
		flush()
		expect(
			target:HasTag("Shared") and target:HasTag("First") and target:HasTag("Role"),
			"initial overlapping tags applied"
		)

		roleSig:set(false)
		flush()
		expect(not target:HasTag("Role"), "reactive map __TAG removes tag when falsy")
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
		const inst2 = Flux.new("Frame")({ __TAG = { "AutoClean" } })
		expect(inst2:HasTag("AutoClean"))
		inst2:Destroy()
		expect(inst2.Parent == nil, "destroying tagged instance runs cleanup cleanly")

		-- 2. Nested Parent in child table honored when root omits Parent; root Parent wins when provided
		const nestParent = Instance.new("Folder")
		const rootParent = Instance.new("Folder")
		const usedNested = Flux.new("Frame")({
			{ Parent = nestParent, __ATTR = { NestedAttr = 1 } },
			__ATTR = { Direct = "yes" },
		})
		expect(
			usedNested.Parent == nestParent
				and usedNested:GetAttribute("NestedAttr") == 1
				and usedNested:GetAttribute("Direct") == "yes",
			"nested Parent and merged nested __ATTR apply when root omits Parent"
		)

		const rootWins = Flux.new("Frame")({
			Parent = rootParent,
			__ATTR = { NestedAttr = 9 },
			{ Parent = nestParent, __ATTR = { NestedAttr = 2, Extra = true } },
		})
		expect(
			rootWins.Parent == rootParent
				and rootWins:GetAttribute("NestedAttr") == 9
				and rootWins:GetAttribute("Extra") == true,
			"root Parent and root __ATTR key override nested directives while preserving unoverridden attrs"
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

test("scope + __CLEAN tears down cleanly via scope:Destroy() or root:Destroy() without re-entrancy", function()
	local cleansA = 0
	const scopeA, rootA = Flux.scope(function(scope): Frame
		Flux.cleanup(function()
			cleansA += 1
		end)
		return Flux.new("Frame")({ Name = "ScopedA" })
	end)
	Flux.edit(rootA)({ __CLEAN = { scopeA } })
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
			__CLEAN = { scope },
		})
	end)
	rootB:Destroy()
	expect.eq(cleansB, 1, "root:Destroy tears down owning scope once even when __CLEAN is attached inside scope")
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
	"edit · reactive __TAG error is warned and recovered, and synchronous ChildAdded destroy unbinds Parent",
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
			Flux.edit(stub)({ __TAG = tagSig })
		end)
		flush()
		expect(stubTags.Init == true, "initial tag applied")

		-- Falsy/non-string entries in reactive __TAG arrays are skipped cleanly
		tagSig:set({ false :: any, "Filtered" })
		flush()
		expect(stubTags.Filtered == true and stubTags.Init == nil, "reactive __TAG filters falsy entries cleanly")

		tagSig:set({ "BadTag" })
		const warnings = env.warnings(flush)
		expect(
			#warnings == 1 and string.find(warnings[1], "effect error", 1, true) ~= nil,
			"reactive __TAG error is caught and reported rather than swallowed"
		)

		tagSig:set("Recovered")
		flush()
		expect(stubTags.Recovered == true, "reactive __TAG recovers on subsequent valid write")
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

test("edit · 0.6.0 regressions: takeChildren filtering + mixed orderFrom and tag model initial push", function()
	-- 1. takeChildren keeps Find selectors, action functions, and plain prop tables in rest
	const kid = Flux.new("Frame")({ Name = "Kid" })
	const cond = Flux.signal(true)
	const dynKid = Flux.show(cond, function()
		return Flux.new("Frame")({ Name = "DynKid" })
	end)
	const findSel = Flux.Find.Child("Target")({ Visible = false })
	const actionFn = function(_inst: Instance) end
	const propBag = { BackgroundTransparency = 0.5 }
	const kids, rest = Flux.takeChildren({
		findSel,
		actionFn,
		propBag,
		kid,
		dynKid,
		Name = "Root",
	}, 10)
	expect.eq(#kids, 2, "takeChildren extracts only GuiObjects and reactive children")
	expect(kids[1] == kid and kids[2] == dynKid, "extracted children preserve order")
	expect(
		rest[1] == findSel and rest[2] == actionFn and rest[3] == propBag,
		"Find, action, and prop table stay in rest"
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
		Flux.edit(tagged)({ __TAG = { Selected = Flux.model(sel) } })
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
	end, "Flux.own expected table")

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

test("edit · __TAG ref counting across scopes and named tag claim replacement", function()
	-- 1. Ref counting across overlapping scopes for static string, static named, reactive named, and reactive list tags
	const frame = Instance.new("Frame")
	const listSig = Flux.signal({ "S", "N", "R", "L" })
	const namedSig = Flux.signal(true)
	const list2Sig = Flux.signal({ "L" })

	const sOwner = Flux.scope(function()
		Flux.edit(frame)({ __TAG = listSig })
	end)
	const sStaticStr = Flux.scope(function()
		Flux.edit(frame)({ __TAG = "S" })
	end)
	const sStaticNamed = Flux.scope(function()
		Flux.edit(frame)({ __TAG = { N = true } })
	end)
	const sReactiveNamed = Flux.scope(function()
		Flux.edit(frame)({ __TAG = { R = namedSig } })
	end)
	const sReactiveList = Flux.scope(function()
		Flux.edit(frame)({ __TAG = list2Sig })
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
		Flux.edit(solo)({ __TAG = { KeepMe = true } })
	end)
	sSolo:Destroy()
	expect(solo:HasTag("KeepMe"), "static named tag stays in place when its scope destroys")
	Flux.edit(solo)({ __TAG = { KeepMe = false } })
	expect(not solo:HasTag("KeepMe"), "explicit false strips unmanaged tag")

	-- 2. Named tag claim replacement: destroying replaced scope does not corrupt replacement or sibling claims
	const claimed = Instance.new("Frame")
	const sig1 = Flux.signal(true)
	const sig2 = Flux.signal(true)
	const sigB = Flux.signal(true)
	const s1 = Flux.scope(function()
		Flux.edit(claimed)({ __TAG = { T = sig1 } })
	end)
	const s2 = Flux.scope(function()
		Flux.edit(claimed)({ __TAG = { T = sig2, B = sigB } })
	end)
	s1:Destroy()
	Flux.edit(claimed)({ __TAG = { T = false } })
	sig2:set(false)
	sig2:set(true)
	flush()
	expect(not claimed:HasTag("T"), "destroying superseded scope leaves active claim replaceable")

	-- Destroying scope after namedTagClaims[inst] became nil handles nil cleanly
	const cleared = Instance.new("Frame")
	const sCleared = Flux.scope(function()
		Flux.edit(cleared)({ __TAG = { Gone = true } })
	end)
	Flux.edit(cleared)({ __TAG = { Gone = false } })
	sCleared:Destroy()
	expect(not cleared:HasTag("Gone"), "destroying scope after claim table emptied succeeds")

	-- Destroying scope owning one of two sibling named tags keeps the other's claim intact
	const sib = Instance.new("Frame")
	const sibA = Flux.signal(true)
	const sibB = Flux.signal(true)
	const sSibA = Flux.scope(function()
		Flux.edit(sib)({ __TAG = { A = sibA } })
	end)
	const sSibB = Flux.scope(function()
		Flux.edit(sib)({ __TAG = { B = sibB } })
	end)
	sSibA:Destroy()
	Flux.edit(sib)({ __TAG = { B = false } })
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
			__TAG = {
				Dyn = function()
					Flux.cleanup(function()
						namedFnCleaned += 1
					end)
					return fnSrc()
				end,
			},
		})
	end)
	flush()
	Flux.edit(fnHost)({ __TAG = { Dyn = false } })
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
			__TAG = {
				Boom = function()
					errSrc()
					error("tag boom", 0)
				end,
			},
		})
	end, "tag boom")
	expect(not errObserved, "throwing function named tag disposes its computed")

	local listFnCleaned = 0
	const sFnList = Flux.scope(function()
		Flux.edit(fnHost)({
			__TAG = function()
				Flux.cleanup(function()
					listFnCleaned += 1
				end)
				return "ListTag"
			end,
		})
	end)
	flush()
	sFnList:Destroy()
	expect.eq(listFnCleaned, 1, "destroying scope destroys function __TAG computed")

	const falsySig = Flux.signal(false :: any)
	const sFalsy = Flux.scope(function()
		Flux.edit(fnHost)({ __TAG = { Unmanaged = falsySig } })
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

test("edit · __TAG Flux.model ref counting across external AddTag, RemoveTag, and shared tags", function()
	-- 1. External AddTag on model(false) increments refcount so sibling add/remove preserves tag
	const f1 = Instance.new("Frame")
	f1.Parent = workspace
	const m1 = Flux.signal(false)
	const sib1 = Flux.signal({} :: { string })
	const s1 = Flux.scope(function()
		Flux.edit(f1)({ __TAG = { Active = Flux.model(m1) } })
		Flux.edit(f1)({ __TAG = sib1 })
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
		Flux.edit(f2)({ __TAG = { Active = Flux.model(m2) } })
	end)
	const s2Sib = Flux.scope(function()
		Flux.edit(f2)({ __TAG = sib2 })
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
		Flux.edit(f2b)({ __TAG = { Active = Flux.model(m2b) } })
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
		Flux.edit(f3)({ __TAG = { Active = Flux.model(m3) } })
		Flux.edit(f3)({ __TAG = sib3 })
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
		Flux.edit(f4)({ __TAG = sib4 })
	end)
	const s4Model = Flux.scope(function()
		Flux.edit(f4)({ __TAG = { Active = Flux.model(m4), Absent = Flux.model(m4Absent) } })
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
		const propsChildren: any = {}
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

	-- 3. Prefix listeners starting with _a or _t (not _attr_/_tag_) connect as property change listeners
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
			_active = function(v: any)
				activeSeen = v
			end,
			_title = function(v: any)
				titleSeen = v
			end,
		})
	end)
	prefixStub.active = 2
	prefixStub.title = "b"
	propListeners.active()
	propListeners.title()
	expect(activeSeen == 2 and titleSeen == "b", "_active and _title connect as property listeners, not _attr_/_tag_")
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
		const staticHost = Flux.new("Frame")({ header, staticTaken, tail })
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
			Flux.edit(fStatic)({ __TAG = { StaticTag = true } })
			const fDynamic = iso.Instance.new("Frame")
			Flux.edit(fDynamic)({ __TAG = { DynamicTag = flag } })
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

test("edit · __REF callback runs untracked and nested Defaults are not double-written", function()
	const tracked = Flux.signal(1)
	local effRuns = 0
	local frame: any = nil
	const eff = Flux.effect(function()
		effRuns += 1
		frame = Flux.new("Frame")({
			__REF = function()
				const _ = tracked()
			end,
		})
	end)
	flush()
	expect.eq(effRuns, 1, "initial effect run builds frame")
	tracked(2)
	flush()
	expect.eq(effRuns, 1, "__REF callback reads must not subscribe outer effect")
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
