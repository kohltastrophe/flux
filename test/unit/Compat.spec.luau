--!nonstrict
const env = if game ~= nil
	then require(game:GetService("ReplicatedStorage"):WaitForChild("Flux.lib"):WaitForChild("env")) :: any
	else require("../lib/env") :: any
const Compat, Flux, sert = env.Compat, env.Flux, env.sert

const test = sert.test
const expect = sert
const Clock = Flux.Clock

test("compat · no synthetic datatype fallbacks are shipped", function()
	expect.eq((Compat :: any)._fallbacks, nil, "Compat._fallbacks must not exist")
	expect.eq((Compat :: any)._setEnv, nil, "Compat._setEnv must not exist")
	expect.eq(Compat.isRoblox, game ~= nil, "Compat.isRoblox matches game presence")
end)

test("compat · typeof and getService delegate to the active environment", function()
	expect.eq(Compat.typeof(42), "number")
	expect.eq(Compat.typeof("flux"), "string")
	expect.eq(Compat.typeof(nil), "nil")
	expect.eq(Compat.typeof({}), "table")
	expect.eq(Compat.typeof(Compat.Color3.new()), "Color3")
	expect.eq(Compat.typeof(Compat.UDim.new()), "UDim")
	expect.eq(Compat.typeof(Compat.Vector2.new()), "Vector2")
	expect.eq(Compat.typeof(Compat.Vector3.new()), "Vector3")
	expect.eq(Compat.typeof(Compat.TweenInfo.new()), "TweenInfo")
	expect.eq(Compat.typeof(Compat.Enum.EasingStyle.Quad), "EnumItem")

	expect(Compat.getService("RunService") ~= nil, "getService resolves RunService")
	expect(Compat.getService("Players") ~= nil, "getService resolves Players")
	expect.eq(
		Compat.getService("RunService"),
		Compat.services.RunService,
		"getService shares cache with Compat.services"
	)
	if game == nil then
		expect.eq(
			Compat.getService("NonExistentService"),
			nil,
			"headless getService returns nil for unmounted services"
		)
	end
end)

test("compat · task delegates to Clock and warn/traceback preserve custom values", function()
	const seen = {}
	Compat.setWarnHook(function(message)
		table.insert(seen, message)
	end)
	Compat.warn("alpha", 123, true)
	Compat.setWarnHook(nil)
	expect.eq(#seen, 1)
	expect.eq(seen[1], "alpha 123 true")

	const customErr = { code = "E_TEST" }
	expect.eq(Compat.traceback(customErr, 1), customErr, "non-string errors pass through unchanged")
	const formatted = Compat.traceback("boom", 1)
	expect(type(formatted) == "string" and string.find(formatted, "boom", 1, true) ~= nil, "string errors keep message")

	const wasManual = Clock.isManual()
	Clock.manual(true)
	Clock.reset()
	local ran = false
	Compat.task.delay(0.05, function()
		ran = true
	end)
	Clock.step(0.05)
	expect.eq(ran, true, "Compat.task.delay schedules onto Clock")
	Clock.reset()
	if not wasManual then
		Clock.manual(false)
	end
end)

test("compat · requireRoblox enforces Roblox boundaries", function()
	-- When Compat.Instance is present, requireRoblox returns cleanly
	Compat.requireRoblox("Flux.test")

	if game == nil then
		const prevInstance = Compat.Instance
		Compat.Instance = nil
		const ok, err = pcall(function()
			Compat.requireRoblox("Flux.test")
		end)
		Compat.Instance = prevInstance
		expect(not ok, "requireRoblox throws when Compat.Instance is nil")
		expect(
			string.find(tostring(err), "Flux.test requires a Roblox environment", 1, true) ~= nil,
			"requireRoblox throws clear error message"
		)
	end

	const c = Compat.Content
	expect(c ~= nil and c.none ~= nil, "Compat.Content exposes Content.none")
	const uriA = c.fromUri("rbxassetid://12345")
	const uriB = c.fromAssetId(12345)
	expect.eq(uriA, uriB, "Content.fromUri and Content.fromAssetId match")
	expect.eq(uriA.Uri, "rbxassetid://12345", "Content.Uri exposes asset string")
	const emptyUri = c.fromUri("")
	expect.eq(emptyUri, c.none, "Content.fromUri('') matches Content.none")
	const obj = if env.IS_ROBLOX then Instance.new("Folder") else { id = 1 } :: any
	const fromObj = c.fromObject(obj)
	expect(fromObj.Object == obj, "Content.fromObject preserves Object reference")
	if env.IS_ROBLOX and typeof(obj) == "Instance" then
		(obj :: Instance):Destroy()
	end
end)
