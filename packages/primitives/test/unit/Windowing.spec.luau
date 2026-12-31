--!nonstrict
local Helpers
if game ~= nil then
	Helpers =
		require(game:GetService("ReplicatedStorage"):WaitForChild("FluxPrimitives.unit"):WaitForChild("Helpers")) :: any
else
	Helpers = require("./Helpers")
end
const Testing = Helpers.Testing

const Compat = Helpers.Compat
const Flux = Helpers.Flux
const FluxPrimitives = Helpers.FluxPrimitives
const IS_ROBLOX = Helpers.IS_ROBLOX
const ctest = Helpers.ctest
const ptest = Helpers.ptest
const serverTest = if not Helpers.PLAYER then (if IS_ROBLOX then Helpers.ctest else Helpers.test) else Helpers.skip
const expect = Helpers.expect
const mount = Helpers.mount
const settle = Helpers.settle
const test = Helpers.test

const Vector2 = Compat.Vector2

const CoreGui = FluxPrimitives.CoreGui
const Drag = FluxPrimitives.Drag
const LayerHost = FluxPrimitives.LayerHost
const WindowManager = FluxPrimitives.WindowManager

test("drag · moves by its handle, stays in its area, and reports the edge it parks against", function()
	const scope, built = Flux.scope(function()
		const position = Flux.signal(Vector2.new(200, 200))
		const drag = Drag.new(nil :: any, {
			size = function(): Vector2
				return Vector2.new(80, 240)
			end,
			area = function(): Vector2
				return Vector2.new(800, 600)
			end,
			position = Flux.model(position),
			bind = false,
			snap = 24,
			margin = 8,
		})
		return { drag = drag, position = position }
	end)
	const drag = built.drag

	expect.eq(drag.dragging:get(), false, "nothing is moving yet")
	expect.eq(drag.edge:get(), nil, "and it sits loose in the middle")

	Testing.seam("Drag").gesture(drag, Vector2.new(240, 260), Vector2.new(340, 300), false)
	expect.eq(drag.dragging:get(), true, "a gesture is under way")
	expect.eq(drag.position:get(), Vector2.new(300, 240), "it follows the pointer by the same delta")
	expect.eq(built.position:get(), Vector2.new(300, 240), "and writes through the model")

	Testing.seam("Drag").gesture(drag, Vector2.new(340, 300), Vector2.new(-400, 300))
	expect.eq(drag.position:get().X, 8, "the margin is as far left as it goes")
	expect.eq(drag.edge:get(), "left", "and that close counts as parked")

	drag.setPosition(Vector2.new(10000, 10000))
	expect.eq(drag.position:get(), Vector2.new(712, 352), "the far corner, less its size and margin")
	expect.eq(drag.edge:get(), "right", "nearest the side it reached first")

	drag.setPosition(Vector2.new(400, 300))
	expect.eq(drag.edge:get(), nil, "loose again")
	drag:Destroy()
	scope:Destroy()
end)

test("drag · holding an edge does not park or turn until release, and reversal remains continuous", function()
	const scope, drag = Flux.scope(function()
		return Drag.new(nil :: any, {
			size = function()
				return Vector2.new(80, 60)
			end,
			area = function()
				return Vector2.new(800, 600)
			end,
			defaultPosition = Vector2.new(300, 200),
			bind = false,
			snap = 24,
			flush = true,
			margin = 8,
		})
	end)
	Testing.seam("Drag").gesture(drag, Vector2.new(340, 230), Vector2.new(2, 230), false)
	expect.eq(drag.position:get(), Vector2.new(0, 200), "a held pointer clamps at the physical boundary")
	expect.eq(drag.edge:get(), nil, "crossing an edge while held does not change the parked layout")
	Testing.seam("Drag").gesture(drag, Vector2.new(2, 230), Vector2.new(122, 230), false)
	expect.eq(drag.position:get(), Vector2.new(120, 200), "reversal follows the complete pointer delta")
	expect.eq(drag.edge:get(), nil)
	Testing.seam("Drag").gesture(drag, Vector2.new(122, 230), Vector2.new(-100, 230))
	expect.eq(drag.position:get(), Vector2.new(0, 200), "release outside parks flush")
	expect.eq(drag.edge:get(), "left")
	Testing.seam("Drag").gesture(drag, Vector2.new(20, 230), Vector2.new(21, 230), false)
	expect.eq(drag.position:get().X, 1, "leaving a flush edge has no eight-pixel jump")
	drag:Destroy()
	scope:Destroy()
end)

test("drag · box-based snap candidate commits all boundaries and stable corner ties", function()
	const extent = Flux.signal(Vector2.new(80, 60))
	const scope, drag = Flux.scope(function()
		return Drag.new(nil :: any, {
			size = function()
				return extent:get()
			end,
			area = function()
				return Vector2.new(800, 600)
			end,
			origin = function()
				return Vector2.new(100, 50)
			end,
			defaultPosition = Vector2.new(300, 200),
			bind = false,
			snap = 24,
			flush = true,
		})
	end)
	for _, case in
		{
			{ "left", Vector2.new(102, 350) },
			{ "right", Vector2.new(898, 350) },
			{ "top", Vector2.new(500, 52) },
			{ "bottom", Vector2.new(500, 648) },
			{ "left", Vector2.new(100, 50) },
			{ "right", Vector2.new(900, 650) },
		}
	do
		drag.setPosition(Vector2.new(300, 200))
		Testing.seam("Drag").gesture(drag, Vector2.new(440, 280), case[2], false)
		expect.eq(drag.snapCandidate:get(), case[1], "preview uses clamped element box in host coordinates")
		Testing.seam("Drag").gesture(drag, case[2], case[2])
		expect.eq(drag.edge:get(), case[1], "release commits the previewed edge, including ties")
		expect.eq(drag.snapCandidate:get(), nil, "the transient candidate retires after drop")
	end
	extent:set(Vector2.new(120, 100))
	Flux.flush()
	expect.eq(drag.edge:get(), "right", "packing extent changes preserve the committed candidate")
	expect.eq(drag.position:get().X, 680, "the new extent stays against its committed boundary")
	drag:Destroy()
	scope:Destroy()
end)

test("drag · a disabled drag never starts, and default `false` snapping never parks", function()
	const scope, built = Flux.scope(function()
		const disabled = Flux.signal(true)
		const drag = Drag.new(nil :: any, {
			size = function(): Vector2
				return Vector2.new(100, 100)
			end,
			area = function(): Vector2
				return Vector2.new(500, 500)
			end,
			defaultPosition = Vector2.new(50, 50),
			bind = false,
			disabled = disabled,
		})
		return { drag = drag, disabled = disabled }
	end)
	const drag = built.drag

	Testing.seam("Drag").gesture(drag, Vector2.new(60, 60), Vector2.new(200, 200))
	expect.eq(drag.position:get(), Vector2.new(50, 50), "a disabled drag doesn't move")
	expect.eq(drag.dragging:get(), false)

	built.disabled:set(false)
	Flux.flush()
	Testing.seam("Drag").gesture(drag, Vector2.new(60, 60), Vector2.new(70, 70))
	expect.eq(drag.position:get(), Vector2.new(60, 60), "and moves once it is allowed")

	drag.setPosition(Vector2.new(0, 0))
	expect.eq(drag.edge:get(), nil, "default `snap = false` never reports an edge, however close it sits")
	drag:Destroy()
	scope:Destroy()
end)

test("window manager · stack ordering, overlays, minimized presenter, claims, and geometry store", function()
	WindowManager.configure({
		load = function(id)
			if id == "saved" then
				return { x = 10, y = 20, width = 320, height = 240 }
			end
			return nil
		end,
		save = function() end,
	})
	expect.eq(WindowManager.geometry("saved"), { x = 10, y = 20, width = 320, height = 240 })
	local saves = 0
	WindowManager.configure({
		save = function()
			saves += 1
		end,
	})
	const g = { x = 50, y = 60, width = 400, height = 300 }
	WindowManager.remember("win.a", g)
	WindowManager.remember("win.a", g)
	expect.eq(saves, 1, "identical geometry skips duplicate save")
	expect.eq(WindowManager.geometry("win.a"), g)

	const function makeFakeWindow(name: string)
		const open = Flux.signal(true)
		const minimized = Flux.signal(false)
		const elem = Helpers.fakeElement(0, 0, 200, 150)
		const handle = name
		const function setMinimized(v: boolean)
			minimized:set(v)
		end
		const function close()
			open:set(false)
		end
		const entry = {
			element = function()
				return elem
			end,
			visible = function()
				return open:peek()
			end,
			close = close,
			handle = handle,
			minimized = function()
				return minimized:peek()
			end,
			setMinimized = setMinimized,
		}
		return {
			name = name,
			open = open,
			minimized = minimized,
			setMinimized = setMinimized,
			close = close,
			handle = handle,
		},
			entry,
			elem
	end

	const w1, e1 = makeFakeWindow("first")
	const w2, e2 = makeFakeWindow("second")
	const w3, e3 = makeFakeWindow("third")
	const overlayElem = Helpers.fakeElement(0, 0, 100, 100)
	const overlayEntry = {
		element = function()
			return overlayElem
		end,
		visible = function()
			return true
		end,
		close = function() end,
		handle = overlayElem,
		overlay = function()
			return true
		end,
	}

	const u1 = WindowManager.register(e1)
	const u2 = WindowManager.register(e2)
	const u3 = WindowManager.register(e3)
	const uo = WindowManager.register(overlayEntry)

	expect.eq(WindowManager.focused:get(), w3.handle)
	expect.eq(WindowManager.depth(w1.handle), 1)
	expect.eq(WindowManager.depth(w3.handle), 3)
	expect.eq(WindowManager.depth(overlayElem), 0)
	expect.eq(WindowManager.ceiling(), 4)
	expect.eq(WindowManager.overlays(), { overlayElem })
	expect.eq(#WindowManager.windows(), 4)
	expect.eq(#WindowManager.others(w2.handle), 3)

	WindowManager.focus(w1.handle)
	expect.eq(WindowManager.focused:get(), w1.handle)
	expect.eq(WindowManager.depth(w1.handle), 3)

	w2.setMinimized(true)
	const restore = WindowManager.minimizeOthers(w3.handle)
	expect.eq(w1.minimized:get(), true)
	expect.eq(w2.minimized:get(), true)
	expect.eq(w3.minimized:get(), false)
	restore()
	restore()
	expect.eq(w1.minimized:get(), false)
	expect.eq(w2.minimized:get(), true)

	const restoreAgain = WindowManager.minimizeOthers(w3.handle)
	w2.setMinimized(false)
	restoreAgain()
	expect.eq(w1.minimized:get(), false)
	expect.eq(w2.minimized:get(), false, "a window the user opened meanwhile stays open")

	WindowManager.closeAll()
	expect.eq(w1.open:get(), false)
	expect.eq(WindowManager.overlays(), { overlayElem })
	u1()
	u2()
	u3()
	uo()
end)

test("window manager · new() and provide() isolate focus, depths, geometry, and Input routing", function()
	const InputSeam = Testing.seam("Input")
	const Enum = Compat.Enum
	const mgrA = WindowManager.new()
	const mgrB = WindowManager.new()

	WindowManager.provide(mgrA, function()
		expect.eq(WindowManager.current(), mgrA)
		WindowManager.configure({
			load = function(id)
				return if id == "panel" then { x = 11, y = 22, width = 200, height = 100 } else nil
			end,
		})
	end)
	WindowManager.provide(mgrB, function()
		expect.eq(WindowManager.current(), mgrB)
		WindowManager.configure({
			load = function(id)
				return if id == "panel" then { x = 33, y = 44, width = 300, height = 200 } else nil
			end,
		})
	end)
	expect.eq(mgrA.geometry("panel").x, 11)
	expect.eq(mgrB.geometry("panel").x, 33)
	expect.eq(WindowManager.geometry("panel"), nil, "default manager stays separate")

	const a1Open = Flux.signal(true)
	const a2Open = Flux.signal(true)
	const b1Open = Flux.signal(true)
	const a1Elem = Helpers.fakeElement(0, 0, 100, 100)
	const a2Elem = Helpers.fakeElement(200, 0, 100, 100)
	const b1Elem = Helpers.fakeElement(0, 0, 100, 100)

	const ua1 = WindowManager.provide(mgrA, function()
		return WindowManager.register({
			element = function()
				return a1Elem
			end,
			visible = function()
				return a1Open:peek()
			end,
			close = function()
				a1Open:set(false)
			end,
			handle = "a1",
		})
	end)
	const ua2 = WindowManager.provide(mgrA, function()
		return WindowManager.register({
			element = function()
				return a2Elem
			end,
			visible = function()
				return a2Open:peek()
			end,
			close = function()
				a2Open:set(false)
			end,
			handle = "a2",
		})
	end)
	const ub1 = WindowManager.provide(mgrB, function()
		return WindowManager.register({
			element = function()
				return b1Elem
			end,
			visible = function()
				return b1Open:peek()
			end,
			close = function()
				b1Open:set(false)
			end,
			handle = "b1",
		})
	end)

	expect.eq(mgrA.focused:get(), "a2")
	expect.eq(mgrB.focused:get(), "b1")
	expect.eq(WindowManager.focused:get(), nil)
	expect.eq(mgrA.depth("a1"), 1)
	expect.eq(mgrA.depth("a2"), 2)

	InputSeam.dispatchBegan(
		{
			UserInputType = Enum.UserInputType.MouseButton1,
			Position = Vector2.new(50, 50),
		} :: any,
		false,
		nil
	)
	expect.eq(mgrA.focused:get(), "a1", "click on a1 via Input focuses a1 in mgrA")
	expect.eq(mgrA.depth("a1"), 2)
	expect.eq(mgrB.focused:get(), "b1")
	expect.eq(WindowManager.focused:get(), nil)

	WindowManager.provide(mgrA, function()
		WindowManager.closeAll()
	end)
	expect.eq(a1Open:get(), false)
	expect.eq(a2Open:get(), false)
	expect.eq(b1Open:get(), true, "closeAll in mgrA leaves mgrB windows open")

	ua1()
	ua2()
	ub1()
	mgrA:Destroy()
	mgrB:Destroy()
	expect.eq(mgrA.focused:peek(), nil)
end)

serverTest("core gui · server leases stay synchronous, counted and scoped without native core scripts", function()
	CoreGui.releaseAll()
	const function synchronous(callback)
		const thread = coroutine.create(callback)
		const ok, message = coroutine.resume(thread)
		const completed = coroutine.status(thread) == "dead"
		if not completed then
			if task and task.cancel then
				task.cancel(thread)
			else
				coroutine.close(thread)
			end
		end
		expect.eq(ok, true, tostring(message))
		expect.eq(completed, true, "native core-script calls never suspend the server adapter")
	end
	local first
	synchronous(function()
		first = CoreGui.hide({ all = true, topbar = true, chat = true, resetButton = true, touchControls = true })
	end)
	expect.eq(CoreGui.hidden:get(), true)
	for _, kind in Testing.seam("CoreGui").types do
		expect.eq(CoreGui.state:get().types[kind], true, "the logical type lease is counted")
	end
	expect.eq(CoreGui.state:get().topbar, true)
	expect.eq(CoreGui.state:get().chat, true)
	expect.eq(CoreGui.state:get().resetButton, true)
	expect.eq(CoreGui.state:get().touchControls, true)
	const second = CoreGui.hide({ touchControls = true })
	synchronous(CoreGui.resync)
	synchronous(first)
	first()
	expect.eq(CoreGui.state:get().chat, false, "the first owner released its own request")
	expect.eq(CoreGui.state:get().touchControls, true, "the overlapping request remains")
	local scope
	synchronous(function()
		scope = Flux.scope(function()
			CoreGui.hide({ chat = true })
		end)
	end)
	expect.eq(CoreGui.state:get().chat, true)
	scope:Destroy()
	expect.eq(CoreGui.state:get().chat, false, "scope teardown releases its request")
	synchronous(second)
	expect.eq(CoreGui.hidden:get(), false, "the final release retires the server lease")
	expect.eq(CoreGui.state:get().touchControls, false)
end)

ptest("core gui · a chat window the player had closed stays closed, and only its button comes back", function()
	const StarterGui = game:GetService("StarterGui")
	CoreGui.releaseAll()
	const readable = pcall(function()
		StarterGui:SetCore("ChatActive", false)
		return StarterGui:GetCore("ChatActive")
	end)
	if not readable then
		return
	end
	settle()
	const closed = StarterGui:GetCore("ChatActive")
	const release = CoreGui.hide({ all = true, chat = true })
	settle()
	release()
	settle(0.2)
	expect.eq(StarterGui:GetCore("ChatActive"), closed, "the window is as the player left it")
	expect.eq(StarterGui:GetCoreGuiEnabled(Enum.CoreGuiType.Chat), true, "and the chat's button is back")

	const other = CoreGui.hide({ types = { Enum.CoreGuiType.Backpack } })
	settle()
	other()
	settle(0.2)
	expect.eq(StarterGui:GetCore("ChatActive"), closed, "a request without the chat leaves the window alone")
	pcall(function()
		StarterGui:SetCore("ChatActive", true)
	end)
end)

ptest("core gui · requests are counted, and the last release puts everything back", function()
	const StarterGui = game:GetService("StarterGui")
	const types = Testing.seam("CoreGui").types
	CoreGui.releaseAll()
	for _, kind in types do
		pcall(function()
			StarterGui:SetCoreGuiEnabled(kind, true)
		end)
	end
	settle()

	expect.eq(CoreGui.hidden:get(), false, "nothing is held to begin with")

	const first = CoreGui.hide({ all = true, topbar = true, chat = true })
	settle()
	expect.eq(CoreGui.hidden:get(), true)
	expect.eq(StarterGui:GetCoreGuiEnabled(Enum.CoreGuiType.PlayerList), false, "the player list went")
	expect.eq(StarterGui:GetCoreGuiEnabled(Enum.CoreGuiType.Backpack), false)
	expect.eq(CoreGui.state:get().chat, true, "and the state says the chat is hidden")
	expect.eq(CoreGui.state:get().resetButton, false, "the reset button is never taken unless asked")

	const second = CoreGui.hide({ types = { Enum.CoreGuiType.Chat } })
	settle()
	first()
	settle()
	expect.eq(CoreGui.hidden:get(), true, "the second owner still holds something")
	expect.eq(StarterGui:GetCoreGuiEnabled(Enum.CoreGuiType.PlayerList), true, "what only the first held came back")
	expect.eq(StarterGui:GetCoreGuiEnabled(Enum.CoreGuiType.Chat), false, "what the second holds did not")

	second()
	settle()
	expect.eq(CoreGui.hidden:get(), false)
	expect.eq(StarterGui:GetCoreGuiEnabled(Enum.CoreGuiType.Chat), true, "the last release puts it all back")
	expect.eq(CoreGui.state:get().topbar, false, "and nothing is left marked hidden")

	first()
	second()
	settle()
	expect.eq(CoreGui.hidden:get(), false)
end)

ptest("core gui · resync keeps what the game changed while something was held", function()
	const StarterGui = game:GetService("StarterGui")
	CoreGui.releaseAll()
	StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.Backpack, true)
	StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.Health, true)
	settle()

	const release = CoreGui.hide({ types = { Enum.CoreGuiType.Backpack } })
	settle()
	expect.eq(StarterGui:GetCoreGuiEnabled(Enum.CoreGuiType.Backpack), false)

	StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.Health, false)
	CoreGui.resync()
	settle()
	release()
	settle()
	expect.eq(StarterGui:GetCoreGuiEnabled(Enum.CoreGuiType.Backpack), true, "what was held comes back")
	expect.eq(StarterGui:GetCoreGuiEnabled(Enum.CoreGuiType.Health), false, "and what the game turned off stays off")

	StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.Health, true)
	CoreGui.releaseAll()
end)

ctest("window manager · keepClear disposes property listeners on release and resets cleanly", function()
	mount(function()
		return {}
	end, { area = Vector2.new(800, 600) })
	const host = LayerHost.get("window")

	const dock = Instance.new("Frame")
	dock.Name = "DisposableDock"
	dock.Size = UDim2.fromOffset(60, 200)
	dock.Visible = true
	dock.Parent = host

	const release = WindowManager.keepClear(dock)
	const entry = WindowManager.clearing:peek()[1]
	expect(entry ~= nil, "dock tracked in clearing")
	expect.eq(entry.visible:get(), true)

	dock.Visible = false
	settle()
	expect.eq(entry.visible:get(), false, "tracks Visible while active")
	dock.Visible = true
	settle()
	expect.eq(entry.visible:get(), true)

	release()
	expect.eq(#WindowManager.clearing:peek(), 0, "removed from clearing on release")
	dock.Visible = false
	settle()
	expect.eq(entry.visible:peek(), true, "released keepClear stops listening to Visible")

	dock.Visible = true
	WindowManager.keepClear(dock)
	const second = WindowManager.clearing:peek()[1]
	expect(second ~= nil, "re-added to clearing")
	Testing.seam("WindowManager").reset()
	expect.eq(#WindowManager.clearing:peek(), 0, "Testing reset clears clearing")
	dock.Visible = false
	settle()
	expect.eq(second.visible:peek(), true, "Testing reset disposes active keepClear listeners")

	dock:Destroy()
end)

test("window manager · register and minimizeOthers auto-clean with Flux.getOwner()", function()
	Testing.reset()
	const mgr = WindowManager.new()
	const elemA: any = {
		Visible = true,
		Destroying = Helpers.fakeSignal(),
		AncestryChanged = Helpers.fakeSignal(),
		GetPropertyChangedSignal = function()
			return Helpers.fakeSignal()
		end,
		FindFirstAncestorWhichIsA = function()
			return nil
		end,
		IsA = function()
			return false
		end,
	}
	const entryA = {
		element = function()
			return elemA
		end,
		visible = function()
			return true
		end,
		close = function() end,
		handle = "winA",
		minimized = function()
			return false
		end,
		setMinimized = function() end,
	}
	local minimized = false
	const entryB = {
		element = function()
			return nil
		end,
		visible = function()
			return true
		end,
		close = function() end,
		handle = "winB",
		minimized = function()
			return minimized
		end,
		setMinimized = function(v: boolean)
			minimized = v
		end,
	}
	const unregB = mgr.register(entryB)

	const regScope = Flux.scope(function()
		mgr.register(entryA)
		mgr.minimizeOthers("winA")
	end)
	expect.eq(mgr.windows(), { "winB", "winA" })
	expect.eq(minimized, true)

	regScope:Destroy()
	expect.eq(mgr.windows(), { "winB" }, "scope teardown unregisters WindowManager.register")
	expect.eq(minimized, false, "scope teardown releases WindowManager.minimizeOthers")
	unregB()
	mgr:Destroy()
	Testing.reset()
end)

ctest("window manager · keepClear auto-cleans with Flux.getOwner()", function()
	mount(function()
		return {}
	end, { area = Vector2.new(800, 600) })
	const host = LayerHost.get("window")
	const dock = Instance.new("Frame")
	dock.Size = UDim2.fromOffset(60, 200)
	dock.Parent = host

	const clearScope = Flux.scope(function()
		WindowManager.keepClear(dock)
	end)
	expect.eq(#WindowManager.clearing:peek(), 1)
	clearScope:Destroy()
	expect.eq(#WindowManager.clearing:peek(), 0, "scope teardown releases WindowManager.keepClear")
	dock:Destroy()
end)

test("core gui · resetButton=true hides and request mutation cannot corrupt refcounts", function()
	CoreGui.releaseAll()
	const types = Testing.seam("CoreGui").types
	const anchor = CoreGui.hide({ touchControls = true })
	const reqTypes = { types[1] }
	const req = {
		types = reqTypes,
		topbar = true,
		resetButton = true,
	}
	const release = CoreGui.hide(req)
	expect.eq(CoreGui.state:get().resetButton, true, "resetButton = true hides the reset button")
	expect.eq(CoreGui.state:get().topbar, true)
	expect.eq(CoreGui.state:get().types[types[1]], true)

	-- Mutating caller's request table and types array after hide must not corrupt release refcounts.
	req.topbar = false
	req.resetButton = false
	req.chat = true
	table.clear(reqTypes)

	release()
	expect.eq(CoreGui.hidden:get(), true, "overlapping anchor lease stays active")
	expect.eq(CoreGui.state:get().topbar, false, "mutated topbar refcount still decremented cleanly")
	expect.eq(CoreGui.state:get().resetButton, false, "mutated resetButton refcount still decremented cleanly")
	expect.eq(CoreGui.state:get().chat, false, "mutated chat field did not underflow or corrupt refcount")
	expect.eq(CoreGui.state:get().types[types[1]], false, "mutated types array did not leak held type refcount")
	expect.eq(CoreGui.state:get().touchControls, true)

	anchor()
	expect.eq(CoreGui.hidden:get(), false)
	expect.eq(CoreGui.state:get().types[types[1]], nil, "nothingHidden clears types map when no leases remain")

	-- Explicitly passing resetButton = false does NOT hide the reset button.
	const keepReset = CoreGui.hide({ topbar = true, resetButton = false })
	expect.eq(CoreGui.state:get().topbar, true)
	expect.eq(CoreGui.state:get().resetButton, false, "resetButton = false leaves reset button enabled")
	keepReset()
end)

test("window manager · context-scoped focused/version/clearing and defaultManager Destroy safety", function()
	Testing.reset()
	const custom = WindowManager.new()

	-- Default manager: calling Destroy() resets state without permanently bricking defaultManager.
	const defElem: any = {
		Visible = true,
		AbsolutePosition = Vector2.new(0, 0),
		AbsoluteSize = Vector2.new(100, 100),
		Destroying = Helpers.fakeSignal(),
		AncestryChanged = Helpers.fakeSignal(),
		GetPropertyChangedSignal = function()
			return Helpers.fakeSignal()
		end,
		FindFirstAncestorWhichIsA = function()
			return nil
		end,
		IsA = function()
			return false
		end,
	}
	WindowManager.register({
		element = function()
			return defElem
		end,
		visible = function()
			return true
		end,
		close = function() end,
		handle = "def1",
	})
	expect.eq(WindowManager.focused:get(), "def1")
	WindowManager.current():Destroy()
	expect.eq(WindowManager.focused:get(), nil, "defaultManager:Destroy() clears active entries")

	-- Default manager remains usable after Destroy()!
	const unregDef2 = WindowManager.register({
		element = function()
			return defElem
		end,
		visible = function()
			return true
		end,
		close = function() end,
		handle = "def2",
	})
	expect.eq(WindowManager.focused:get(), "def2", "defaultManager is not bricked after Destroy()")

	-- Inside WindowManager.provide(custom, ...), WindowManager.focused/.version/.clearing forward to custom!
	const seenFocus = {}
	const seenVersion = {}
	const scope = WindowManager.provide(custom, function()
		return Flux.scope(function()
			expect.eq(WindowManager.focused, custom.focused, "WindowManager.focused resolves via ManagerContext")
			expect.eq(WindowManager.version, custom.version, "WindowManager.version resolves via ManagerContext")
			expect.eq(WindowManager.clearing, custom.clearing, "WindowManager.clearing resolves via ManagerContext")
			Flux.effect(function()
				table.insert(seenFocus, WindowManager.focused:get() or "none")
			end)
			Flux.effect(function()
				table.insert(seenVersion, WindowManager.version:get())
			end)
		end)
	end)
	Flux.flush()
	expect.eq(seenFocus, { "none" })
	const initialVer = seenVersion[#seenVersion]

	const unregCustom = custom.register({
		element = function()
			return defElem
		end,
		visible = function()
			return true
		end,
		close = function() end,
		handle = "custom1",
	})
	Flux.flush()
	expect.eq(seenFocus[#seenFocus], "custom1", "reactive effect inside provide() tracks custom.focused")
	expect(seenVersion[#seenVersion] > initialVer, "reactive effect inside provide() tracks custom.version")
	expect.eq(WindowManager.focused:get(), "def2", "defaultManager.focused stays isolated outside provide()")

	unregCustom()
	unregDef2()
	scope:Destroy()
	custom:Destroy()
	Testing.reset()
end)

test(
	"window manager · geometry clones prevent cache aliasing and minimizeOthers restore skips removed or destroyed entries",
	function()
		Testing.reset()
		const mgr = WindowManager.new()
		const loadedSource = { x = 10, y = 20, width = 300, height = 200, maximized = false }
		const saved: { { id: string, value: any } } = {}
		mgr.configure({
			load = function(id: string)
				return if id == "win1" then loadedSource else nil
			end,
			save = function(id: string, value: any)
				table.insert(saved, { id = id, value = table.clone(value) })
				-- Mutating the table handed to config.save must not corrupt manager cache.
				value.x = -999
			end,
		})

		const g1 = mgr.geometry("win1")
		expect(g1 ~= nil, "loaded geometry returned")
		loadedSource.x = 777
		expect.eq(mgr.geometry("win1").x, 10, "mutating loader table does not mutate cached geometry")

		g1.x = 50
		expect.eq(mgr.geometry("win1").x, 10, "mutating table returned by geometry() does not alias internal cache")
		mgr.remember("win1", g1)
		expect.eq(#saved, 1, "remember() detects change after caller mutates table returned by geometry()")
		expect.eq(saved[1].value.x, 50)
		expect.eq(mgr.geometry("win1").x, 50, "mutating table inside config.save does not corrupt cached geometry")

		const g2 = mgr.geometry("win1")
		g2.width = 450
		mgr.remember("win1", g2)
		expect.eq(#saved, 2, "subsequent mutation of returned geometry still triggers config.save")
		expect.eq(saved[2].value.width, 450)

		-- minimizeOthers restore skips unregistered windows.
		local minB, minC = false, false
		const callsB, callsC = {}, {}
		const unregA = mgr.register({
			element = function()
				return nil
			end,
			visible = function()
				return true
			end,
			close = function() end,
			handle = "winA",
		})
		const unregB = mgr.register({
			element = function()
				return nil
			end,
			visible = function()
				return true
			end,
			close = function() end,
			handle = "winB",
			minimized = function()
				return minB
			end,
			setMinimized = function(v: boolean)
				minB = v
				table.insert(callsB, v)
			end,
		})
		const unregC = mgr.register({
			element = function()
				return nil
			end,
			visible = function()
				return true
			end,
			close = function() end,
			handle = "winC",
			minimized = function()
				return minC
			end,
			setMinimized = function(v: boolean)
				minC = v
				table.insert(callsC, v)
			end,
		})

		const restore = mgr.minimizeOthers("winA")
		expect.eq(callsB, { true })
		expect.eq(callsC, { true })

		-- Unregister winC before restoring.
		unregC()
		restore()
		expect.eq(callsB, { true, false }, "registered window restores cleanly")
		expect.eq(callsC, { true }, "closed/unregistered window is skipped by restore()")

		unregA()
		unregB()
		mgr:Destroy()

		-- minimizeOthers restore skips all windows when manager is destroyed.
		const mgr2 = WindowManager.new()
		local minD = false
		const callsD = {}
		mgr2.register({
			element = function()
				return nil
			end,
			visible = function()
				return true
			end,
			close = function() end,
			handle = "winD",
			minimized = function()
				return minD
			end,
			setMinimized = function(v: boolean)
				minD = v
				table.insert(callsD, v)
			end,
		})
		const restore2 = mgr2.minimizeOthers("other")
		expect.eq(callsD, { true })
		mgr2:Destroy()
		restore2()
		expect.eq(callsD, { true }, "destroyed manager skips restore() callbacks")
		Testing.reset()
	end
)

test("window manager · depth() tracks versionSignal reactively", function()
	const mgr = WindowManager.new()
	const w1, w2 = { id = 1 }, { id = 2 }
	const u1 = mgr.register({
		handle = w1,
		element = function()
			return nil
		end,
		visible = function()
			return true
		end,
		close = function() end,
	})
	const u2 = mgr.register({
		handle = w2,
		element = function()
			return nil
		end,
		visible = function()
			return true
		end,
		close = function() end,
	})
	const d1 = Flux.computed(function(): number
		return mgr.depth(w1)
	end)
	expect.eq(d1(), 1)
	mgr.focus(w1)
	expect.eq(d1(), 2, "depth() computed reacts automatically on focus reorder")
	d1:Destroy()
	u1()
	u2()
	mgr:Destroy()
end)

test(
	"window manager · destroy skips reactive broadcasts, keepClear disconnects on Destroying, and hit respects clipRect",
	function()
		Testing.reset()
		const mgr = WindowManager.new()
		const Vector2 = Helpers.Compat.Vector2
		const winElem = Helpers.fakeElement(0, 0, 100, 100)
		winElem.Visible = true
		winElem.IsA = function(_, cls: string)
			return cls == "Frame" or cls == "GuiObject"
		end

		mgr.register({
			handle = "w1",
			element = function()
				return winElem
			end,
			visible = function()
				return true
			end,
			close = function() end,
		})

		-- keepClear uses Visible.new and disconnects directly on Destroying.
		const simEnv = Helpers.sert.env.new({
			isClient = true,
			signalBehavior = "Immediate",
			datatypes = Helpers.Compat,
		})
		const okClear, errClear = pcall(function()
			const clearObj = simEnv.Instance.new("Frame")
			clearObj.Visible = true
			clearObj.Position = Helpers.Compat.UDim2.fromOffset(10, 10)
			clearObj.Size = Helpers.Compat.UDim2.fromOffset(40, 40)
			const stopClear = mgr.keepClear(clearObj :: any, "top")
			expect.eq(#mgr.clearing:get(), 1)
			clearObj:Destroy()
			expect.eq(#mgr.clearing:get(), 0, "keepClear removes entry when object Destroying fires")
			stopClear()
		end)
		simEnv:shutdown()
		if not okClear then
			error(errClear, 0)
		end

		-- hit() respects Visible.inClip: a window clipped by a parent with ClipsDescendants does not receive click focus outside clip.
		const InputSeam = Testing.seam("Input")
		const w2Elem = Helpers.fakeElement(300, 300, 100, 100)
		w2Elem.Visible = true
		w2Elem.IsA = function(_, cls: string)
			return cls == "Frame" or cls == "GuiObject"
		end
		mgr.register({
			handle = "w2",
			element = function()
				return w2Elem
			end,
			visible = function()
				return true
			end,
			close = function() end,
		})
		expect.eq(mgr.focused:get(), "w2")

		const clipParent: any = {
			Visible = true,
			ClipsDescendants = true,
			AbsolutePosition = Vector2.new(0, 0),
			AbsoluteSize = Vector2.new(50, 50),
			Parent = nil,
			IsA = function(_, cls: string)
				return cls == "Frame" or cls == "GuiObject"
			end,
		}
		winElem.AbsolutePosition = Vector2.new(0, 0)
		winElem.AbsoluteSize = Vector2.new(100, 100)
		winElem.Parent = clipParent
		InputSeam.dispatchBegan({
			UserInputType = Helpers.Compat.Enum.UserInputType.MouseButton1,
			Position = Vector2.new(75, 75),
		} :: any)
		expect.eq(mgr.focused:get(), "w2", "click outside ancestor clipRect does not hit or focus clipped window")
		InputSeam.dispatchBegan({
			UserInputType = Helpers.Compat.Enum.UserInputType.MouseButton1,
			Position = Vector2.new(25, 25),
		} :: any)
		expect.eq(mgr.focused:get(), "w1", "click inside clipped window rect hits and focuses w1")

		-- destroy() skips reactive broadcasts (effects observing focused/version/clearing do not re-run during Destroy).
		local focusRuns = 0
		local versionRuns = 0
		local clearingRuns = 0
		const scope = Flux.scope(function()
			Flux.effect(function()
				mgr.focused:get()
				focusRuns += 1
			end)
			Flux.effect(function()
				mgr.version:get()
				versionRuns += 1
			end)
			Flux.effect(function()
				mgr.clearing:get()
				clearingRuns += 1
			end)
		end)
		Flux.flush()
		expect.eq(focusRuns, 1)
		expect.eq(versionRuns, 1)
		expect.eq(clearingRuns, 1)

		mgr:Destroy()
		Flux.flush()
		expect.eq(focusRuns, 1, "Destroy skips focused reactive broadcast")
		expect.eq(versionRuns, 1, "Destroy skips version reactive broadcast")
		expect.eq(clearingRuns, 1, "Destroy skips clearing reactive broadcast")

		scope:Destroy()
		Testing.reset()
	end
)

test("window manager · closeAll and minimizeOthers warn instead of swallowing failing callbacks", function()
	const wmSeam = Testing.seam("WindowManager")
	const warned: { string } = {}
	wmSeam.setWarn(function(message: string)
		table.insert(warned, message)
	end)
	const ok, err = pcall(function()
		const mgr = WindowManager.new()
		const e1 = Helpers.fakeElement(0, 0, 100, 100)
		const e2 = Helpers.fakeElement(120, 0, 100, 100)
		local siblingClosed = 0
		local siblingMinState: boolean? = false

		const u1 = mgr.register({
			element = function()
				return e1
			end,
			visible = function()
				return true
			end,
			close = function()
				error("boom-window-close", 0)
			end,
			minimized = function()
				return false
			end,
			setMinimized = function(nextState: boolean)
				if nextState then
					error("boom-window-minimize", 0)
				else
					error("boom-window-restore", 0)
				end
			end,
			handle = "bad",
		})
		const u2 = mgr.register({
			element = function()
				return e2
			end,
			visible = function()
				return true
			end,
			close = function()
				siblingClosed += 1
			end,
			minimized = function()
				return siblingMinState == true
			end,
			setMinimized = function(nextState: boolean)
				siblingMinState = nextState
			end,
			handle = "good",
		})

		const restore = mgr.minimizeOthers("other")
		expect.eq(siblingMinState, true, "sibling window still minimizes when another throws")
		expect.eq(#warned, 1, "minimizeOthers warns on throwing setMinimized")
		expect(string.find(warned[1] or "", "boom-window-minimize", 1, true) ~= nil, "minimize warning includes error")

		restore()
		expect.eq(siblingMinState, false, "sibling window still restores when another throws")
		expect.eq(#warned, 2, "restore warns on throwing setMinimized")
		expect(string.find(warned[2] or "", "boom-window-restore", 1, true) ~= nil, "restore warning includes error")

		mgr.closeAll()
		expect.eq(siblingClosed, 1, "sibling window still closes when another throws")
		expect.eq(#warned, 3, "closeAll warns on throwing close")
		expect(string.find(warned[3] or "", "boom-window-close", 1, true) ~= nil, "closeAll warning includes error")

		u1()
		u2()
		mgr:Destroy()
	end)
	wmSeam.setWarn(nil)
	Testing.reset()
	if not ok then
		error(err, 0)
	end
end)

test("window manager · top-level keepClear and refresh delegate to current manager", function()
	Testing.reset()
	const simEnv = Helpers.sert.env.new({
		isClient = true,
		signalBehavior = "Immediate",
		datatypes = Helpers.Compat,
	})
	const ok, err = pcall(function()
		const bar = simEnv.Instance.new("Frame")
		bar.Visible = true
		bar.Position = Helpers.Compat.UDim2.fromOffset(0, 0)
		bar.Size = Helpers.Compat.UDim2.fromOffset(1280, 48)

		const releaseClear = WindowManager.keepClear(bar :: any)
		expect.eq(
			#WindowManager.clearing:get(),
			1,
			"WindowManager.keepClear registers keep-clear region on default manager"
		)
		expect.eq(WindowManager.clearing:get()[1].object, bar)

		const versionBefore = WindowManager.version:peek()
		const unregister = WindowManager.register({
			element = function()
				return bar :: any
			end,
			visible = function()
				return true
			end,
			close = function() end,
			handle = "refresh-win",
		})
		const versionAfterReg = WindowManager.version:peek()
		expect(versionAfterReg > versionBefore, "register increments manager version")
		WindowManager.refresh()
		expect(
			WindowManager.version:peek() > versionAfterReg,
			"WindowManager.refresh recomputes focus and bumps version"
		)
		const topDrag = WindowManager.attachDrag("refresh-win", bar :: any, { bind = false })
		expect(topDrag.position ~= nil, "WindowManager.attachDrag delegates to current manager")
		topDrag:Destroy()

		unregister()
		releaseClear()
		expect.eq(#WindowManager.clearing:get(), 0, "releasing keepClear clears region")
		bar:Destroy()
	end)
	simEnv:shutdown()
	Testing.reset()
	if not ok then
		error(err, 0)
	end
end)

test("window manager · reactive Entry fields, auto-ZIndex, Destroying cleanup, and attachDrag persistence", function()
	Testing.reset()
	const simEnv = Helpers.sert.env.new({
		isClient = true,
		signalBehavior = "Immediate",
		datatypes = Helpers.Compat,
	})
	const ok, err = pcall(function()
		const screen = simEnv.Instance.new("ScreenGui")
		screen.Parent = simEnv.LocalPlayer.PlayerGui
		const stage = simEnv.Instance.new("Frame")
		stage.Size = Helpers.Compat.UDim2.fromOffset(800, 600)
		stage.Parent = screen

		const mgr = WindowManager.new()
		const savedSnapshots: { [string]: any } = {}
		mgr.configure({
			load = function(id: string)
				return savedSnapshots[id]
			end,
			save = function(id: string, geo: any)
				savedSnapshots[id] = geo
			end,
		})
		savedSnapshots["inspector"] = { x = 40, y = 60, width = 200, height = 140 }

		const winA = simEnv.Instance.new("Frame")
		winA.Visible = true
		winA.Size = Helpers.Compat.UDim2.fromOffset(200, 140)
		winA.Parent = stage

		const winB = simEnv.Instance.new("Frame")
		winB.Visible = true
		winB.Size = Helpers.Compat.UDim2.fromOffset(220, 150)
		winB.Parent = stage

		const minB = Helpers.Flux.signal(false)
		mgr.register({
			element = winA :: any,
			handle = "inspector",
			zIndexBase = 10,
		})
		mgr.register({
			element = winB :: any,
			handle = "console",
			minimized = minB,
			zIndexBase = 10,
		})

		expect.eq(mgr.focused:get(), "console", "second visible window starts focused")
		expect.eq(winA.ZIndex, 11, "back window receives zIndexBase + 1")
		expect.eq(winB.ZIndex, 12, "front window receives zIndexBase + 2")
		expect.eq(winA.Active, true, "blockPointer sets Active = true on window root")

		-- Reactive minimized signal automatically transfers focus without manual refresh().
		minB:set(true)
		Helpers.Flux.flush()
		expect.eq(mgr.focused:get(), "inspector", "minimizing front window reactively focuses next visible window")

		minB:set(false)
		Helpers.Flux.flush()
		expect.eq(mgr.focused:get(), "console", "un-minimizing restores focus to frontmost window")

		-- attachDrag restores saved geometry, focuses on press, and persists new position on drag end.
		const dragA = mgr.attachDrag("inspector", winA :: any, { slop = 0 })
		expect.eq(
			dragA.position:get(),
			Helpers.Compat.Vector2.new(40, 60),
			"attachDrag restores saved geometry position"
		)

		Testing.seam("Drag")
			.gesture(dragA, Helpers.Compat.Vector2.new(50, 70), Helpers.Compat.Vector2.new(110, 120), true)
		expect.eq(mgr.focused:get(), "inspector", "pressing attached window brings it to focus")
		expect.eq(winA.ZIndex, 12, "focused window advances ZIndex above background window")

		expect.eq(savedSnapshots["inspector"].x, 100, "attachDrag saves updated x on drag end")
		expect.eq(savedSnapshots["inspector"].y, 110, "attachDrag saves updated y on drag end")

		-- Destroying a registered direct GuiObject automatically unregisters it.
		winA:Destroy()
		Helpers.Flux.flush()
		expect.eq(mgr.focused:get(), "console", "destroying focused window auto-unregisters and focuses remaining")

		dragA:Destroy()
		mgr:Destroy()
		screen:Destroy()
	end)
	simEnv:shutdown()
	Testing.reset()
	if not ok then
		error(err, 0)
	end
end)
