--!nonstrict
local Helpers
if game ~= nil then
	Helpers =
		require(game:GetService("ReplicatedStorage"):WaitForChild("FluxPrimitives.unit"):WaitForChild("Helpers")) :: any
else
	Helpers = require("./Helpers")
end

const Flux = Helpers.Flux
const FluxPrimitives = Helpers.FluxPrimitives
const Compat = Helpers.Compat
const Testing = Helpers.Testing
const test = Helpers.test
const ptest = Helpers.ptest
const expect = Helpers.expect
const settle = Helpers.settle

const CoreGui = FluxPrimitives.CoreGui

test("coregui · refcounts requests, freezes snapshot and types, and singletons survive scope disposal", function()
	CoreGui.releaseAll()
	const initial = CoreGui.state:get()
	expect.eq(table.isfrozen(initial), true, "initial snapshot is frozen")
	expect.eq(table.isfrozen(initial.types), true, "initial snapshot.types is frozen")
	expect.eq(CoreGui.hidden:get(), false)

	-- Exercise inside a short-lived scope to verify module singletons survive scope disposal.
	const temp = Flux.scope(function()
		const rel = CoreGui.hide({ chat = true, topbar = true, types = { Compat.Enum.CoreGuiType.Backpack } })
		expect.eq(CoreGui.hidden:get(), true)
		const snap = CoreGui.state:get()
		expect.eq(table.isfrozen(snap), true, "active snapshot is frozen")
		expect.eq(table.isfrozen(snap.types), true, "active snapshot.types is frozen")
		expect.eq(snap.chat, true)
		expect.eq(snap.topbar, true)
		expect.eq(snap.types[Compat.Enum.CoreGuiType.Backpack], true)
		rel()
	end)
	temp:Destroy()

	-- Refcounting across overlapping hides works cleanly after temp scope disposal.
	const r1 = CoreGui.hide({ chat = true, resetButton = true })
	const r2 = CoreGui.hide({ chat = true })
	expect.eq(CoreGui.hidden:get(), true)
	expect.eq(CoreGui.state:get().chat, true)
	expect.eq(CoreGui.state:get().resetButton, true)

	r1()
	r1() -- idempotent double release
	expect.eq(CoreGui.state:get().chat, true, "chat stays hidden until second holder releases")
	expect.eq(CoreGui.state:get().resetButton, false, "resetButton released cleanly")

	r2()
	expect.eq(CoreGui.hidden:get(), false)
	expect.eq(CoreGui.state:get().chat, false)
	expect.eq(table.isfrozen(CoreGui.state:get().types), true)

	-- releaseAll clears all active requests.
	CoreGui.hide({ all = true, touchControls = true })
	expect.eq(CoreGui.hidden:get(), true)
	CoreGui.releaseAll()
	expect.eq(CoreGui.hidden:get(), false)
	Testing.seam("CoreGui").reset()
end)

ptest("coregui · chat hide uses TextChatService Window & InputBar Enabled and restores prior state", function()
	CoreGui.releaseAll()
	const okSvc, tcs = pcall(game.GetService, game, "TextChatService")
	if not okSvc or tcs == nil then
		return
	end
	const win = tcs:FindFirstChildOfClass("ChatWindowConfiguration")
	const bar = tcs:FindFirstChildOfClass("ChatInputBarConfiguration")
	if win == nil and bar == nil then
		return
	end
	const prevWin = if win ~= nil then win.Enabled else nil
	const prevBar = if bar ~= nil then bar.Enabled else nil

	if win ~= nil then
		win.Enabled = true
	end
	if bar ~= nil then
		bar.Enabled = true
	end

	const release = CoreGui.hide({ chat = true })
	settle()
	if win ~= nil then
		expect.eq(win.Enabled, false, "ChatWindowConfiguration.Enabled disabled while chat hidden")
	end
	if bar ~= nil then
		expect.eq(bar.Enabled, false, "ChatInputBarConfiguration.Enabled disabled while chat hidden")
	end
	release()
	settle()
	if win ~= nil then
		expect.eq(win.Enabled, true, "ChatWindowConfiguration.Enabled restored on release")
		win.Enabled = prevWin :: boolean
	end
	if bar ~= nil then
		expect.eq(bar.Enabled, true, "ChatInputBarConfiguration.Enabled restored on release")
		bar.Enabled = prevBar :: boolean
	end
end)

test("coregui · TYPES populates dynamically from Enum.CoreGuiType excluding All", function()
	CoreGui.releaseAll()
	const types = Testing.seam("CoreGui").types
	expect.eq(table.isfrozen(types), true, "TYPES table is frozen")
	expect.eq(table.find(types, Compat.Enum.CoreGuiType.All), nil, "Enum.CoreGuiType.All is excluded from TYPES")

	const enumType: any = Compat.Enum.CoreGuiType
	if type(enumType.GetEnumItems) == "function" then
		for _, item in enumType:GetEnumItems() do
			if item ~= enumType.All then
				expect(table.find(types, item) ~= nil, `TYPES includes Enum.CoreGuiType.{item.Name}`)
			end
		end
	end
	for _, optionalName in { "AvatarSwitcher", "ExperienceShop" } do
		const okItem, item = pcall(function()
			return enumType[optionalName]
		end)
		if okItem and item ~= nil then
			expect(table.find(types, item) ~= nil, `TYPES includes Enum.CoreGuiType.{optionalName}`)
		end
	end

	const release = CoreGui.hide({ all = true })
	const snap = CoreGui.state:get()
	for _, kind in types do
		expect.eq(snap.types[kind], true, `hide(\{ all = true \}) hides {kind.Name}`)
	end
	expect.eq(snap.types[enumType.All], nil, "hide({ all = true }) never writes All into snapshot.types")
	release()
	Testing.seam("CoreGui").reset()
end)

test("coregui · yielding GetCore mock does not yield CoreGui.hide or resync and falls back cleanly", function()
	const CoreGuiSeam = Testing.seam("CoreGui")
	CoreGuiSeam.reset()

	local getCoreCalls = 0
	const setCoreLog: { { name: string, value: any } } = {}
	const setEnabledLog: { { kind: any, enabled: boolean } } = {}
	local touchEnabled = true

	const yieldingStarterGui: any = {
		GetCore = function(_self: any, _name: string)
			getCoreCalls += 1
			coroutine.yield("would-yield")
			return false
		end,
		SetCore = function(_self: any, name: string, value: any)
			table.insert(setCoreLog, { name = name, value = value })
		end,
		GetCoreGuiEnabled = function(_self: any, _kind: any)
			return true
		end,
		SetCoreGuiEnabled = function(_self: any, kind: any, enabled: boolean)
			table.insert(setEnabledLog, { kind = kind, enabled = enabled })
		end,
	}
	const mockGuiService: any = setmetatable({}, {
		__index = function(_self: any, key: string)
			if key == "TouchControlsEnabled" then
				return touchEnabled
			end
			return nil
		end,
		__newindex = function(_self: any, key: string, value: any)
			if key == "TouchControlsEnabled" then
				touchEnabled = value
			end
		end,
	})

	CoreGuiSeam.setServices(yieldingStarterGui, mockGuiService)

	-- Run CoreGui.hide inside a coroutine to prove it finishes synchronously without yielding.
	local release: (() -> ())? = nil
	const hideCo = coroutine.create(function()
		release = CoreGui.hide({ topbar = true, touchControls = true, resetButton = true })
		CoreGui.resync()
	end)
	const ok, err = coroutine.resume(hideCo)
	expect.eq(ok, true, `CoreGui.hide/resync succeeded without error: {tostring(err)}`)
	expect.eq(coroutine.status(hideCo), "dead", "yielding GetCore must not yield CoreGui.hide or CoreGui.resync")
	expect.eq(getCoreCalls, 2, "readCore probed GetCore during hide and resync")
	expect.eq(CoreGui.state:get().topbar, true, "yielding GetCore falls back to topbar = true so topbar hides")
	expect.eq(touchEnabled, false, "TouchControlsEnabled disabled while held")

	assert(release ~= nil)
	release()
	expect.eq(CoreGui.hidden:get(), false)
	expect.eq(touchEnabled, true, "TouchControlsEnabled restored on release")

	-- Non-yielding GetCore returning false is honored (topbar already off -> not reported hidden by CoreGui).
	yieldingStarterGui.GetCore = function(_self: any, _name: string)
		return false
	end
	const r2 = CoreGui.hide({ topbar = true })
	expect.eq(CoreGui.state:get().topbar, false, "non-yielding GetCore returning false is preserved")
	r2()

	-- Throwing GetCore falls back cleanly.
	yieldingStarterGui.GetCore = function()
		error("core scripts not ready")
	end
	const r3 = CoreGui.hide({ topbar = true })
	expect.eq(CoreGui.state:get().topbar, true, "throwing GetCore falls back to topbar = true")
	r3()

	-- Chat hide when TextChatService configs are nil on client active mock stays clean without throwing.
	const rChat = CoreGui.hide({ chat = true })
	expect.eq(CoreGui.state:get().chat, true, "chat hide reflects logical state when TextChatService configs are nil")
	rChat()
	expect.eq(CoreGui.state:get().chat, false)

	CoreGuiSeam.reset()
end)

test("core gui · releasing chat hide clears pending TextChatService retry and guards stale retry callbacks", function()
	const CoreGuiSeam = Testing.seam("CoreGui")
	CoreGuiSeam.reset()
	local capturedCo: thread? = nil
	const mockStarterGui: any = {
		GetCore = function()
			capturedCo = coroutine.running()
			coroutine.yield()
			return true
		end,
		SetCore = function() end,
		GetCoreGuiEnabled = function()
			return true
		end,
		SetCoreGuiEnabled = function() end,
	}
	const mockGuiService: any = { TouchControlsEnabled = true }
	CoreGuiSeam.setServices(mockStarterGui, mockGuiService)

	-- readCore cancels/closes suspended GetCore coroutine cleanly to "dead".
	const r1 = CoreGui.hide({ chat = true })
	expect(capturedCo ~= nil, "readCore invoked GetCore in a child coroutine")
	expect.eq(coroutine.status(capturedCo :: thread), "dead", "readCore cancels and closes suspended coroutine")

	const retry1 = CoreGuiSeam.pendingCall("TextChatService")
	expect(retry1 ~= nil, "failed initial TextChatService attempt records a pending retry callback")

	-- Releasing before retry succeeds clears pending["TextChatService"] so an orphaned retry cannot fire later.
	r1()
	expect.eq(CoreGuiSeam.pendingCall("TextChatService"), nil, "release clears pending TextChatService retry")

	-- Invoking the stale orphaned retry callback directly after release is a safe no-op.
	const okStale1, errStale1 = pcall(retry1 :: () -> ())
	expect.eq(okStale1, true, `stale retry after release is a no-op: {tostring(errStale1)}`)

	-- Even after a fresh hide() creates a new snapshot/applied table, the stale retry from r1 is ignored.
	const r2 = CoreGui.hide({ chat = true })
	const retry2 = CoreGuiSeam.pendingCall("TextChatService")
	expect(retry2 ~= nil and retry2 ~= retry1, "fresh hide records a distinct retry callback")
	const okStale2, errStale2 = pcall(retry1 :: () -> ())
	expect.eq(okStale2, true, `stale retry from prior snapshot is ignored under new hide: {tostring(errStale2)}`)
	expect.eq(CoreGuiSeam.pendingCall("TextChatService"), retry2, "stale retry never clobbers fresh pending retry")

	r2()
	expect.eq(CoreGuiSeam.pendingCall("TextChatService"), nil)
	CoreGuiSeam.reset()
end)

test("coregui · reactive when gate and custom BindableEvent resetButton restore cleanly", function()
	const CoreGuiSeam = Testing.seam("CoreGui")
	CoreGuiSeam.reset()

	local lastResetTarget: any = true
	const mockStarterGui: any = {
		GetCore = function()
			return true
		end,
		SetCore = function(_self: any, name: string, value: any)
			if name == "ResetButtonCallback" then
				lastResetTarget = value
			end
		end,
		GetCoreGuiEnabled = function()
			return true
		end,
		SetCoreGuiEnabled = function() end,
	}
	CoreGuiSeam.setServices(mockStarterGui, { TouchControlsEnabled = true })

	const customReset: any = { ClassName = "BindableEvent" }
	CoreGui.setResetCallback(customReset)
	expect.eq(lastResetTarget, customReset, "setResetCallback applies custom BindableEvent baseline")

	const inMatch = Flux.signal(false)
	const scope = Flux.scope(function()
		CoreGui.hide({ chat = true, resetButton = true, when = inMatch })
	end)
	expect.eq(CoreGui.hidden:get(), false, "when = false keeps CoreGui unheld")
	expect.eq(lastResetTarget, customReset)

	inMatch:set(true)
	Flux.flush()
	expect.eq(CoreGui.hidden:get(), true, "when = true acquires CoreGui hide")
	expect.eq(CoreGui.state:get().chat, true)
	expect.eq(lastResetTarget, false, "resetButton = true disables reset while active")

	-- Scoped custom BindableEvent override stacks under modal boolean disable and restores when modal releases.
	const modalReset: any = { ClassName = "BindableEvent", Name = "ScopedReset" }
	const relCustom = CoreGui.hide({ resetButton = modalReset })
	expect.eq(lastResetTarget, false, "boolean resetButton = true hold wins over custom BindableEvent")

	inMatch:set(false)
	Flux.flush()
	expect.eq(lastResetTarget, modalReset, "releasing boolean hold restores active custom BindableEvent request")

	relCustom()
	expect.eq(CoreGui.hidden:get(), false)
	expect.eq(lastResetTarget, customReset, "releasing last hold restores setResetCallback BindableEvent")

	scope:Destroy()
	CoreGuiSeam.reset()
end)
