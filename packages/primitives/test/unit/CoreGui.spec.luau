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
