--!nonstrict
const env = if game ~= nil
	then require(game:GetService("ReplicatedStorage"):WaitForChild("Flux.lib"):WaitForChild("env")) :: any
	else require("../lib/env") :: any
const Flux, sert = env.Flux, env.sert

const test = sert.test
const rtest = sert.test.roblox
const expect = sert

test("frame · effects auto-flush on the frame hookup", function()
	const a = Flux(1)
	const seen = {}
	const e = Flux.effect(function()
		table.insert(seen, a:get())
	end)
	-- No manual flush: run frames (engine frames in Roblox, Clock.step headless) until the hookup has run the effect.
	expect(
		env.frames(function()
			return seen[1] == 1
		end),
		"creation run flushed by the frame hookup"
	)
	a:set(2)
	expect(
		env.frames(function()
			return seen[#seen] == 2
		end),
		"set flushed by the frame hookup"
	)
	e:Destroy()
end)

const function verifyFrameFlush()
	const RunService = game:GetService("RunService")
	const client = RunService:IsClient()
	const frame = if client then RunService.PreRender else RunService.Heartbeat
	const a = Flux(1)
	local seen
	const e = Flux.effect(function()
		seen = a:get()
	end)
	Flux.flush()
	RunService.Heartbeat:Wait() -- start right after a frame's Heartbeat
	a:set(2)
	-- The engine may call this handler before Flux's own; a thread it defers runs after both, in the same frame step.
	local atStep
	local connection
	connection = frame:Connect(function()
		connection:Disconnect()
		task.defer(function()
			atStep = seen
		end)
	end)
	expect(
		env.frames(function()
			return atStep ~= nil
		end),
		"the step ran"
	)
	expect.eq(atStep, 2, `the {if client then "PreRender" else "Heartbeat"} step itself flushed the effect`)
	e:Destroy()
end

rtest("frame · the hookup flushes at Heartbeat on server", verifyFrameFlush)
sert.test.client("frame · the hookup flushes at PreRender on client", verifyFrameFlush)

rtest("frame · an effect that calls task.wait fails alone and never resumes", function()
	const source = Flux.signal(0)
	local seen, resumed = -1, false
	const waits = Flux.effect(function()
		if source() == 1 then
			task.wait()
			resumed = true
		end
	end)
	const reads = Flux.effect(function()
		seen = source()
	end)
	Flux.flush()
	local warnings: { string } = {}
	env.Compat.setWarnHook(function(message: string)
		table.insert(warnings, message)
	end)
	const ok, err = pcall(function()
		source:set(1)
		expect(
			env.frames(function()
				return seen == 1
			end),
			"the other effect ran in the frame"
		)
		source:set(2)
		expect(
			env.frames(function()
				return seen == 2
			end),
			"later frames still flush"
		)
		task.wait(0.1)
	end)
	env.Compat.setWarnHook(nil)
	waits:Destroy()
	reads:Destroy()
	if not ok then
		error(err, 0)
	end
	expect(#warnings == 1 and string.find(warnings[1], "can't yield", 1, true) ~= nil, "it says why")
	expect(not resumed, "the engine doesn't resume the stopped effect")
end)

rtest("frame · a scope or batch cut off by task.wait leaves later updates working", function()
	for name, host in { scope = Flux.scope :: any, batch = Flux.batch :: any } do
		const source, other = Flux.signal(1), Flux.signal(0)
		local waits, resumed = true, false
		const slow = Flux.computed(function()
			const value = source()
			if waits then
				task.wait()
				resumed = true
			end
			return value
		end)
		const total = Flux.computed(function()
			const ok = pcall(host, function()
				return slow()
			end)
			return if ok then "ok" else `failed {other()}`
		end)
		expect.eq(total:peek(), "failed 0", `{name}: the caller can handle it`)
		expect(not Flux.isTracking(), `{name}: nothing stays active`)
		waits = false
		local seen = ""
		const reads = Flux.effect(function()
			seen = `{total()} {source()}`
		end)
		Flux.flush()
		other:set(1)
		source:set(2)
		expect(
			env.frames(function()
				return string.find(seen, "2", 1, true) ~= nil
			end),
			`{name}: later frames still flush, got {seen}`
		)
		task.wait(0.1)
		expect(not resumed, `{name}: the engine doesn't resume what was cut off`)
		reads:Destroy()
		total:Destroy()
		slow:Destroy()
	end
end)

rtest("template · rows reach the right descendants of a real clone", function()
	const Row = Flux.template(function(props: { first: any, second: any, deep: any })
		return Flux.new "Frame" {
			Flux.new "TextLabel" { Text = props.first },
			Flux.new "UIListLayout" {},
			Flux.new "TextLabel" { Text = props.second },
			Flux.new "Folder" {
				Flux.new "TextLabel" { Name = "Name", Text = props.deep },
			},
			Flux.new "UICorner" { CornerRadius = UDim.new(0, 8) },
		}
	end)
	const second = Flux.signal("two")
	const rows = {}
	for i = 1, 20 do
		rows[i] = Row({ first = `one {i}`, second = second, deep = `deep {i}` })
	end
	second:set("changed")
	Flux.flush()
	for i, row in rows do
		const labels = {}
		for _, child in row:GetChildren() do
			if child:IsA("TextLabel") then
				table.insert(labels, child.Text)
			end
		end
		expect.eq(table.concat(labels, ","), `one {i},changed`, "children with the same name keep their order")
		const deep: any = (row:FindFirstChildOfClass("Folder") :: Folder):GetChildren()[1]
		expect.eq(deep.Text, `deep {i}`)
		row:Destroy()
	end
end)

test("init · Flux(plainTable) holds table; Flux(customSignal) bridges :Connect()", function()
	const plain = { value = 1 }
	const tableNode = Flux(plain)
	expect(tableNode:peek() == plain, "Flux(plainTable) creates a signal holding the table")
	tableNode:Destroy()
	const ok, err = pcall(function()
		Flux(plain, "start")
	end)
	expect(
		not ok and string.find(tostring(err), "only an Instance takes a property name", 1, true) ~= nil,
		"Flux(plainTable, second) errors when not an Instance or signal"
	)

	local listener: ((string) -> ())? = nil
	const customSignal = {
		Connect = function(_self, fn: (string) -> ())
			listener = fn
			return {
				Disconnect = function()
					listener = nil
				end,
			}
		end,
	}
	const sigNode = Flux(customSignal, "start")
	expect.eq(sigNode:peek(), "start", "Flux(customSignal, initial) seeds initial value")
	if listener then
		listener("fired")
	end
	expect.eq(sigNode:peek(), "fired", "Flux(customSignal, initial) updates on emit")
	sigNode:Destroy()
	expect(listener == nil, "destroying Flux(customSignal) disconnects listener")
end)

rtest("init · Flux(rbxSignal, initial?) bridges RBXScriptSignal", function()
	const event = Instance.new("BindableEvent")
	const node = Flux(event.Event, "start")
	expect.eq(node:peek(), "start", "Flux(rbxSignal, initial) seeds initial value")
	event:Fire("fired")
	expect(
		env.frames(function()
			return node:peek() == "fired"
		end),
		"Flux(rbxSignal, initial) receives emitted payloads"
	)
	node:Destroy()
	event:Destroy()
end)

test("init · exports mount, portal, merge, scale, and fromSignal", function()
	expect(type(Flux.mount) == "function", "Flux.mount is exported")
	expect(type(Flux.portal) == "function", "Flux.portal is exported")
	expect(type(Flux.merge) == "function", "Flux.merge is exported")
	expect(type(Flux.scale) == "function", "Flux.scale is exported")
	expect(type(Flux.fromSignal) == "function", "Flux.fromSignal is exported")
end)

test("init · exports every public API and namespace member", function()
	const topLevelFns = {
		"signal",
		"computed",
		"effect",
		"createSignal",
		"createMemo",
		"createEffect",
		"scope",
		"here",
		"flush",
		"cleanup",
		"dispose",
		"getOwner",
		"withOwner",
		"read",
		"raw",
		"untrack",
		"isNode",
		"isReactive",
		"isTracking",
		"on",
		"listen",
		"context",
		"bindContext",
		"async",
		"selector",
		"store",
		"split",
		"splitOwn",
		"takeChildren",
		"prop",
		"own",
		"merge",
		"safe",
		"property",
		"collection",
		"fromSignal",
		"model",
		"isModel",
		"modelNode",
		"portal",
		"show",
		"showKeyed",
		"switch",
		"presence",
		"pick",
		"fallback",
		"forValue",
		"forIndex",
		"forKey",
		"spring",
		"tween",
		"padding",
		"corner",
		"stroke",
		"aspectRatio",
		"list",
		"grid",
		"flex",
		"scale",
		"gradient",
		"sizeConstraint",
		"textSizeConstraint",
		"shadow",
		"mount",
		"edit",
		"new",
	}
	for _, key in topLevelFns do
		expect(type((Flux :: any)[key]) == "function", `Flux.{key} is exported`)
	end
	expect(type(Flux.otherwise) == "table", "Flux.otherwise sentinel is exported")

	const namespaces: { [string]: { string } } = {
		Clock = {
			"now",
			"wall",
			"delay",
			"wait",
			"defer",
			"cancel",
			"connect",
			"slot",
			"manual",
			"isManual",
			"step",
			"drain",
			"reset",
		},
		Color = {
			"lighten",
			"saturate",
			"rotateHue",
			"grayscale",
			"mix",
			"luminance",
			"contrast",
			"readable",
		},
		Motion = { "step" },
		Store = { "insert", "remove", "move", "reconcile", "unwrap", "Destroy" },
		Find = {
			"Ancestor",
			"AncestorClass",
			"AncestorIsA",
			"Child",
			"ChildClass",
			"ChildIsA",
			"Descendant",
			"Parent",
			"Path",
			"Query",
			"QueryFirst",
		},
	}
	for ns, members in namespaces do
		const tbl = (Flux :: any)[ns]
		expect(type(tbl) == "table", `Flux.{ns} is a table`)
		for _, member in members do
			expect(type(tbl[member]) == "function", `Flux.{ns}.{member} is a function`)
		end
	end
	expect(type(Flux.Color.Oklab) == "table" and type(Flux.Color.sRGB) == "table", "Flux.Color sub-tables exported")

	expect(type(Flux.Responsive) == "table", "Flux.Responsive is a table")
	expect(type(Flux.Responsive.config) == "table", "Flux.Responsive.config is a table")
	expect(
		type(Flux.Responsive.scaleOf) == "function" and type(Flux.Responsive.breakpointOf) == "function",
		"Flux.Responsive factories are functions"
	)
	const responsiveNodes = {
		"platform",
		"viewport",
		"scale",
		"breakpoint",
		"displaySize",
		"input",
		"textSize",
		"reducedMotion",
		"preferredTransparency",
	}
	for _, member in responsiveNodes do
		expect(Flux.isNode((Flux.Responsive :: any)[member]), `Flux.Responsive.{member} is a Node`)
	end

	expect(type(Flux.Flags) == "table" and type(Flux.Flags.defaults) == "boolean", "Flux.Flags.defaults is a boolean")
	expect(type(Flux.Sync) == "table", "Flux.Sync is exported as a table")

	for _, ns in { "Clock", "Motion", "Color", "Compat", "Store", "Responsive", "Find", "Defaults", "Flags" } do
		const tbl = (Flux :: any)[ns]
		expect(tbl ~= nil and tbl._internal == nil, `Flux.{ns}._internal is not exposed publicly`)
	end
	expect(rawget(Flux.Sync :: any, "_internal") == nil, "Flux.Sync._internal is not exposed publicly")

	const defaultClasses = {
		"Part",
		"BillboardGui",
		"ScreenGui",
		"SurfaceGui",
		"Frame",
		"ImageButton",
		"ImageLabel",
		"VideoFrame",
		"ViewportFrame",
		"ScrollingFrame",
		"TextBox",
		"TextButton",
		"TextLabel",
		"UIListLayout",
		"UIGridLayout",
		"UITableLayout",
		"UIPageLayout",
	}
	expect(type(Flux.Defaults) == "table", "Flux.Defaults is a table")
	expect(env.Compat.Color3 ~= nil, "Compat.Color3 is loaded in unit tests")
	expect(type(Flux.Compat) == "table" and table.isfrozen(Flux.Compat), "Flux.Compat is a frozen table")
	expect(Flux.Compat.isRoblox == (game ~= nil), "Flux.Compat.isRoblox matches runtime")
	expect(type(Flux.Compat.typeof) == "function", "Flux.Compat.typeof is exported")
	for _, dtype in
		{
			"Color3",
			"UDim",
			"UDim2",
			"Vector2",
			"Vector3",
			"CFrame",
			"Rect",
			"NumberRange",
			"Font",
			"TweenInfo",
			"Enum",
			"ColorSequence",
			"ColorSequenceKeypoint",
			"NumberSequence",
			"NumberSequenceKeypoint",
			"Content",
		}
	do
		expect((Flux.Compat :: any)[dtype] ~= nil, `Flux.Compat.{dtype} is exported`)
	end
	for _, priv in
		{ "setWarnHook", "robloxStubs", "services", "requireRoblox", "task", "warn", "traceback", "getService" }
	do
		expect((Flux.Compat :: any)[priv] == nil, `Flux.Compat.{priv} remains internal`)
	end
	for _, className in defaultClasses do
		expect(type((Flux.Defaults :: any)[className]) == "table", `Flux.Defaults.{className} is a table`)
	end

	-- Live read-through Compat proxy reflects post-require Compat updates without exposing internals
	if not env.IS_ROBLOX then
		const savedColor3 = env.Compat.Color3
		const sentinel: any = { live = true }
		env.Compat.Color3 = sentinel
		expect(Flux.Compat.Color3 == sentinel, "Flux.Compat reflects live Compat updates post-require")
		env.Compat.Color3 = savedColor3
	end
	local compatCount = 0
	for k in Flux.Compat do
		compatCount += 1
		expect((Flux.Compat :: any)[k] == (env.Compat :: any)[k], `Flux.Compat.__iter yields {k}`)
	end
	expect(compatCount == 18, `Flux.Compat.__iter yields 18 whitelisted entries, got {compatCount}`)
	expect(not pcall(function()
		(Flux.Compat :: any).Color3 = nil
	end), "Flux.Compat is read-only")
end)
