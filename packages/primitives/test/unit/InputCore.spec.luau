--!nonstrict
local Helpers
local Geometry
local Input
local Pointer
if game ~= nil then
	const ReplicatedStorage = game:GetService("ReplicatedStorage")
	Helpers = require(ReplicatedStorage:WaitForChild("FluxPrimitives.unit"):WaitForChild("Helpers")) :: any
	const FP = ReplicatedStorage:WaitForChild("FluxPrimitives")
	Geometry = require(FP:WaitForChild("Geometry")) :: any
	Input = require(FP:WaitForChild("Input")) :: any
	Pointer = require(FP:WaitForChild("Pointer")) :: any
else
	Helpers = require("./Helpers")
	Geometry = require("../../src/Geometry") :: any
	Input = require("../../src/Input") :: any
	Pointer = require("../../src/Pointer") :: any
end

const Compat, Flux, Testing = Helpers.Compat, Helpers.Flux, Helpers.Testing
const Enum = Compat.Enum
const Vector2 = Compat.Vector2
const InputSeam = Testing.seam("Input")

const test = Helpers.test
const expect = Helpers.expect

const function makeMockPluginGui()
	const directChild = {
		InputBegan = Helpers.fakeSignal(),
		InputEnded = Helpers.fakeSignal(),
		IsA = function(_, cls: string)
			return cls == "GuiObject"
		end,
	}
	const gui: any = {
		WindowFocusReleased = Helpers.fakeSignal(),
		ChildAdded = Helpers.fakeSignal(),
		ChildRemoved = Helpers.fakeSignal(),
		AncestryChanged = Helpers.fakeSignal(),
		Destroying = Helpers.fakeSignal(),
		IsA = function(_, cls: string)
			return cls == "PluginGui" or cls == "LayerCollector"
		end,
		GetChildren = function()
			return { directChild }
		end,
	}
	return gui, directChild
end

test("input · deduplicates identical InputObject across PluginGui and global listeners", function()
	local count = 0
	local lastSource: any = "unset"
	const unsub = Input.onInputBegan(function(_input, _processed, source)
		count += 1
		lastSource = source
	end)

	const gui, child = makeMockPluginGui()
	const unwatch = Input.watchPluginGui(gui)
	const keyA = { UserInputType = Enum.UserInputType.Keyboard, KeyCode = Enum.KeyCode.A }
	child.InputBegan:Fire(keyA)
	expect.eq(count, 1, "first dispatch reaches callback")
	expect.eq(lastSource, gui, "PluginGui source is passed")
	expect.eq(Input.isKeyDown(Enum.KeyCode.A, gui), true, "downKeys tracks key per PluginGui")

	child.InputBegan:Fire(keyA)
	expect.eq(count, 1, "identical InputObject in same turn is deduplicated")

	Helpers.drain()
	const keyB = { UserInputType = Enum.UserInputType.Keyboard, KeyCode = Enum.KeyCode.B }
	child.InputBegan:Fire(keyB)
	expect.eq(count, 2, "distinct InputObject fires after drain")

	child.InputEnded:Fire(keyA)
	expect.eq(Input.isKeyDown(Enum.KeyCode.A, gui), false, "InputEnded clears held key on that PluginGui")

	unwatch()
	unsub()
end)

test("input · isolates downKeys across PluginGuis and clears on WindowFocusReleased or Destroying", function()
	const guiA, childA = makeMockPluginGui()
	const guiB, childB = makeMockPluginGui()
	local focusLostCount = 0
	local lostSource: any = nil

	const scope = Flux.scope(function()
		Input.watchPluginGui(guiA)
		Input.watchPluginGui(guiB)
		Input.onWindowFocusReleased(function(source)
			focusLostCount += 1
			lostSource = source
		end)
	end)

	const shiftA = { UserInputType = Enum.UserInputType.Keyboard, KeyCode = Enum.KeyCode.LeftShift }
	childA.InputBegan:Fire(shiftA)
	expect.eq(Input.isKeyDown(Enum.KeyCode.LeftShift, guiA), true, "LeftShift held in guiA")
	expect.eq(Input.isKeyDown(Enum.KeyCode.LeftShift, guiB), false, "isolated from guiB")

	guiA.WindowFocusReleased:Fire()
	expect.eq(focusLostCount, 1, "WindowFocusReleased fires callback once")
	expect.eq(lostSource, guiA, "passes releasing PluginGui")
	expect.eq(Input.isKeyDown(Enum.KeyCode.LeftShift, guiA), false, "clears guiA downKeys on blur")

	const ctrlB = { UserInputType = Enum.UserInputType.Keyboard, KeyCode = Enum.KeyCode.LeftControl }
	childB.InputBegan:Fire(ctrlB)
	expect.eq(Input.isKeyDown(Enum.KeyCode.LeftControl, guiB), true)
	guiB.Destroying:Fire()
	expect.eq(Input.isKeyDown(Enum.KeyCode.LeftControl, guiB), false, "Destroying drops root and downKeys")

	scope:Destroy()
	childA.InputBegan:Fire(shiftA)
	expect.eq(Input.isKeyDown(Enum.KeyCode.LeftShift, guiA), false, "scope teardown unwatches PluginGui")
end)

test("input · typing, focusedTextBox, onSelectedChanged, and Testing.reset", function()
	expect.eq(Input.isTyping(), false)
	expect.eq(Input.focusedTextBox:get(), nil)

	InputSeam.setTyping(true)
	expect.eq(Input.isTyping(), true)
	InputSeam.setTyping(false)
	expect.eq(Input.isTyping(), false)

	const fakeBox = { Name = "MockBox" } :: any
	InputSeam.setFocusedTextBox(fakeBox)
	expect.eq(Input.focusedTextBox:get(), fakeBox)

	local changes = 0
	local lastNow: any, lastPrev: any
	const unsubSel = Input.onSelectedChanged(function(now, prev)
		changes += 1
		lastNow = now
		lastPrev = prev
	end)
	const btn = { Name = "Btn" } :: any
	InputSeam.setSelected(btn)
	expect.eq(changes, 1)
	expect.eq(lastNow, btn)
	expect.eq(lastPrev, nil)
	unsubSel()

	Testing.reset()
	const stop = Input.onSelectedChanged(function(_, previous)
		changes += 1
		lastPrev = previous
	end)
	InputSeam.setSelected({ Name = "AfterReset" } :: any)
	expect.eq(changes, 2)
	expect.eq(lastPrev, nil, "a reset forgets selection even without a GuiService connection")
	stop()
	Testing.reset()
	expect.eq(Input.isTyping(), false)
	expect.eq(Input.focusedTextBox:get(), nil)
end)

test("geometry · scaleOf, track/sync, measure, caller-owned viewport, and viewportNow", function()
	expect.eq(Geometry.scaleOf({} :: any), 1, "headless scaleOf returns 1")

	const simEnv = Helpers.sert.env.new({
		isClient = true,
		signalBehavior = "Immediate",
		datatypes = Compat,
	})
	const screen = simEnv.Instance.new("ScreenGui")
	screen.Parent = simEnv.LocalPlayer.PlayerGui
	const guiTarget = simEnv.Instance.new("Frame")
	guiTarget.Size = Compat.UDim2.fromOffset(800, 600)
	guiTarget.Parent = screen
	simEnv:step(1 / 60)

	const tracked = Geometry.track(guiTarget, "AbsoluteSize")
	expect.eq(tracked:get(), Vector2.new(800, 600))
	tracked:Destroy()

	local trackReleases = 0
	const trackScope, scopedTracked = Flux.scope(function()
		return Geometry.track(guiTarget, "AbsoluteSize")
	end)
	scopedTracked:onDestroy(function()
		trackReleases += 1
	end)
	expect.eq(scopedTracked:get(), Vector2.new(800, 600))
	trackScope:Destroy()
	expect.eq(trackReleases, 1, "Geometry.track destroys observer node with caller scope")

	local syncs = 0
	const scope = Flux.scope(function()
		Geometry.onSync(function()
			syncs += 1
		end)
	end)
	Geometry.sync()
	expect.eq(syncs, 1, "Geometry.sync runs onSync callback")
	scope:Destroy()
	Geometry.sync()
	expect.eq(syncs, 1, "scope cleanup detaches onSync")

	const prevViewport = Flux.Responsive.viewport:peek()
	Flux.Responsive.viewport:set(Vector2.new(1280, 720))
	expect.eq(
		Geometry.viewportNow(nil),
		Vector2.new(1280, 720),
		"viewportNow reads Responsive.viewport when target is nil"
	)

	const ownedVp = Geometry.viewport(nil)
	expect.eq(ownedVp:get(), Vector2.new(1280, 720))
	ownedVp:Destroy()
	expect.eq(ownedVp:peek(), nil, "caller owns and can destroy returned viewport node")
	expect.eq(
		Flux.Responsive.viewport:peek(),
		Vector2.new(1280, 720),
		"destroying caller node never destroys Flux.Responsive.viewport"
	)

	expect.eq(Geometry.viewportNow(guiTarget), Vector2.new(1920, 1022))
	const measured = Geometry.measure(guiTarget)
	expect.eq(measured:get(), Vector2.new(800, 600))
	const scopedVp = Geometry.viewport(guiTarget)
	expect.eq(scopedVp:get(), Vector2.new(1920, 1022))
	scopedVp:Destroy()
	measured:Destroy()

	guiTarget:Destroy()
	screen:Destroy()
	simEnv:shutdown()
	Flux.Responsive.viewport:set(prevViewport)
	Testing.reset()
end)

test("pointer · constants, isPrimary, headless follow, and Testing.reset", function()
	expect.eq(Pointer.SLOP, 10)
	expect.eq(Pointer.isPrimary({ UserInputType = Enum.UserInputType.MouseButton1 } :: any), true)
	expect.eq(Pointer.isPrimary({ UserInputType = Enum.UserInputType.Touch } :: any), true)
	expect.eq(Pointer.isPrimary({ UserInputType = Enum.UserInputType.MouseButton2 } :: any), false)
	expect.eq(Pointer.isPrimary(nil :: any), false)

	const stop = Pointer.follow({} :: any, function() end, function() end)
	stop()
	Testing.reset()
end)

test(
	"input · nested PluginGui descendants, processed forwarding, 0-listener downKeys, and mid-dispatch unsub",
	function()
		const leaf = {
			InputBegan = Helpers.fakeSignal(),
			InputEnded = Helpers.fakeSignal(),
			IsA = function(_, cls: string)
				return cls == "GuiObject"
			end,
		}
		const gui: any = {
			WindowFocusReleased = Helpers.fakeSignal(),
			DescendantAdded = Helpers.fakeSignal(),
			DescendantRemoving = Helpers.fakeSignal(),
			AncestryChanged = Helpers.fakeSignal(),
			Destroying = Helpers.fakeSignal(),
			IsA = function(_, cls: string)
				return cls == "PluginGui" or cls == "LayerCollector"
			end,
			GetDescendants = function()
				return {}
			end,
		}

		const unwatch = Input.watchPluginGui(gui)
		gui.DescendantAdded:Fire(leaf)
		const keyE = { UserInputType = Enum.UserInputType.Keyboard, KeyCode = Enum.KeyCode.E }
		leaf.InputBegan:Fire(keyE, true)
		expect.eq(
			Input.isKeyDown(Enum.KeyCode.E, gui),
			true,
			"downKeys tracked for nested descendant even with 0 listeners"
		)

		local sawProcessed: boolean? = nil
		const calls = { a = 0, b = 0 }
		local unsubB: () -> () = function() end
		const unsubA = Input.onInputBegan(function(_input, processed, source)
			if source == gui then
				sawProcessed = processed
				calls.a += 1
				unsubB()
			end
		end)
		unsubB = Input.onInputBegan(function(_input, _processed, source)
			if source == gui then
				calls.b += 1
			end
		end)

		Helpers.drain()
		const keyF = { UserInputType = Enum.UserInputType.Keyboard, KeyCode = Enum.KeyCode.F }
		leaf.InputBegan:Fire(keyF, true)
		expect.eq(sawProcessed, true, "preserves gameProcessed flag from GuiObject.InputBegan")
		expect.eq(calls.a, 1)
		expect.eq(calls.b, 0, "unsubscribing a sibling listener mid-dispatch skips it in the same turn")

		gui.DescendantRemoving:Fire(leaf)
		Helpers.drain()
		leaf.InputBegan:Fire(keyF, false)
		expect.eq(calls.a, 1, "DescendantRemoving disconnects leaf listener")

		unsubA()
		unwatch()
		Testing.reset()
	end
)

test(
	"input · PluginGui CreateCollection path: OnAdded, OnRemoved reparent/Active guards, ChildRemoved, and Destroy",
	function()
		local createdQuery: string? = nil
		local createdRoot: any = nil
		local destroyedCount = 0
		local mockCol: any = nil

		InputSeam.setCollectionFactory(function(query: string, root: Instance)
			createdQuery = query
			createdRoot = root
			mockCol = {
				OnAdded = Helpers.fakeSignal(),
				OnRemoved = Helpers.fakeSignal(),
				Destroy = function()
					destroyedCount += 1
				end,
			}
			return mockCol
		end)

		local gui: any
		const function makeNode(className: string, parent: any, active: boolean?): any
			local node: any
			node = {
				ClassName = className,
				Parent = parent,
				Active = active == true,
				InputBegan = Helpers.fakeSignal(),
				InputEnded = Helpers.fakeSignal(),
				IsA = function(_, cls: string)
					if cls == "GuiObject" then
						return true
					end
					if cls == "GuiButton" then
						return className == "TextButton" or className == "ImageButton" or className == "GuiButton"
					end
					return cls == className
				end,
				IsDescendantOf = function(_, target: any)
					local cur = node.Parent
					while cur ~= nil do
						if cur == target then
							return true
						end
						cur = cur.Parent
					end
					return false
				end,
			}
			return node
		end

		gui = {
			WindowFocusReleased = Helpers.fakeSignal(),
			ChildAdded = Helpers.fakeSignal(),
			ChildRemoved = Helpers.fakeSignal(),
			AncestryChanged = Helpers.fakeSignal(),
			Destroying = Helpers.fakeSignal(),
			IsA = function(_, cls: string)
				return cls == "PluginGui" or cls == "LayerCollector"
			end,
			GetChildren = function()
				return {}
			end,
		}

		const directFrame = makeNode("Frame", gui, false)
		const container = makeNode("Frame", gui, false)
		const nestedButton = makeNode("TextButton", container, true)
		const nestedToggle = makeNode("Frame", container, true)
		const directToggle = makeNode("Frame", gui, true)

		local calls = 0
		const unsub = Input.onInputBegan(function()
			calls += 1
		end)
		const unwatch = Input.watchPluginGui(gui)

		expect.eq(
			createdQuery,
			"GuiButton, TextBox, GuiObject[Active = true], GuiObject[InputSink = Activate], GuiObject[InputSink = All]"
		)
		expect.eq(createdRoot, gui)
		expect.eq(mockCol.OnAdded:listeners(), 1)
		expect.eq(mockCol.OnRemoved:listeners(), 1)

		-- Direct passive Frame child attaches via ChildAdded and detaches via ChildRemoved when reparented out.
		gui.ChildAdded:Fire(directFrame)
		expect.eq(directFrame.InputBegan:listeners(), 1)
		directFrame.Parent = nil
		gui.ChildRemoved:Fire(directFrame)
		expect.eq(directFrame.InputBegan:listeners(), 0)

		-- Collection OnAdded binds nested button and active frames.
		mockCol.OnAdded:Fire(nestedButton)
		mockCol.OnAdded:Fire(nestedToggle)
		mockCol.OnAdded:Fire(directToggle)
		expect.eq(nestedButton.InputBegan:listeners(), 1)
		expect.eq(nestedToggle.InputBegan:listeners(), 1)
		expect.eq(directToggle.InputBegan:listeners(), 1)

		-- Active toggled false while still inside PluginGui: nested Frame detaches, direct child Frame stays bound.
		nestedToggle.Active = false
		mockCol.OnRemoved:Fire(nestedToggle)
		expect.eq(nestedToggle.InputBegan:listeners(), 0, "nested Frame detaches when Active becomes false")

		directToggle.Active = false
		mockCol.OnRemoved:Fire(directToggle)
		expect.eq(directToggle.InputBegan:listeners(), 1, "direct child Frame stays bound when Active becomes false")

		-- GuiButton reparented to nil: IsDescendantOf returns false so OnRemoved detaches it despite GuiButton class.
		nestedButton.Parent = nil
		mockCol.OnRemoved:Fire(nestedButton)
		expect.eq(nestedButton.InputBegan:listeners(), 0, "reparented GuiButton detaches via IsDescendantOf guard")

		-- Direct-child GuiButton reparented into a nested container inside gui stays bound on ChildRemoved,
		-- then detaches when reparented outside gui.
		const directBtn = makeNode("TextButton", gui, true)
		gui.ChildAdded:Fire(directBtn)
		expect.eq(directBtn.InputBegan:listeners(), 1)
		directBtn.Parent = container
		gui.ChildRemoved:Fire(directBtn)
		expect.eq(directBtn.InputBegan:listeners(), 1, "direct child moved to nested container stays bound")
		directBtn.Parent = nil
		gui.ChildRemoved:Fire(directBtn)
		expect.eq(directBtn.InputBegan:listeners(), 0, "direct child removed from PluginGui detaches")

		-- Dispatch still works before unwatch.
		const keyQ = { UserInputType = Enum.UserInputType.Keyboard, KeyCode = Enum.KeyCode.Q }
		directToggle.InputBegan:Fire(keyQ, false)
		expect.eq(calls, 1)

		unwatch()
		expect.eq(destroyedCount, 1, "unwatch destroys active collection")
		expect.eq(mockCol.OnAdded:listeners(), 0)
		expect.eq(mockCol.OnRemoved:listeners(), 0)
		expect.eq(directToggle.InputBegan:listeners(), 0)

		unsub()
		Testing.reset()
		expect.eq(destroyedCount, 1, "Testing.reset clears collectionFactoryOverride cleanly")
	end
)

test("input · CreateCollection fallback when factory returns nil or incomplete collection", function()
	local badDestroyed = 0
	InputSeam.setCollectionFactory(function()
		return {
			Destroy = function()
				badDestroyed += 1
			end,
		}
	end)

	const leaf = {
		InputBegan = Helpers.fakeSignal(),
		InputEnded = Helpers.fakeSignal(),
		IsA = function(_, cls: string)
			return cls == "GuiObject"
		end,
	}
	const gui: any = {
		WindowFocusReleased = Helpers.fakeSignal(),
		DescendantAdded = Helpers.fakeSignal(),
		DescendantRemoving = Helpers.fakeSignal(),
		AncestryChanged = Helpers.fakeSignal(),
		Destroying = Helpers.fakeSignal(),
		IsA = function(_, cls: string)
			return cls == "PluginGui" or cls == "LayerCollector"
		end,
		GetDescendants = function()
			return {}
		end,
	}

	const unwatch = Input.watchPluginGui(gui)
	expect.eq(badDestroyed, 1, "incomplete collection is destroyed before falling back")
	expect.eq(gui.DescendantAdded:listeners(), 1, "falls back to DescendantAdded")
	gui.DescendantAdded:Fire(leaf)
	expect.eq(leaf.InputBegan:listeners(), 1)
	gui.DescendantRemoving:Fire(leaf)
	expect.eq(leaf.InputBegan:listeners(), 0)

	unwatch()
	Testing.reset()
end)

test("input · throwing listener is isolated so downstream listeners and depth unwind cleanly", function()
	local ranBegan, ranSel = 0, 0
	const unsubBadBegan = Input.onInputBegan(function()
		error("boom-began")
	end)
	const unsubGoodBegan = Input.onInputBegan(function()
		ranBegan += 1
	end)
	const unsubBadSel = Input.onSelectedChanged(function()
		error("boom-sel")
	end)
	const unsubGoodSel = Input.onSelectedChanged(function()
		ranSel += 1
	end)

	InputSeam.dispatchBegan({ UserInputType = Enum.UserInputType.Keyboard, KeyCode = Enum.KeyCode.Z } :: any, false)
	InputSeam.setSelected({ Name = "NextSel" } :: any)

	unsubBadBegan()
	unsubGoodBegan()
	unsubBadSel()
	unsubGoodSel()
	Testing.reset()

	expect.eq(ranBegan, 1, "downstream Input.onInputBegan listener still runs after earlier throw")
	expect.eq(ranSel, 1, "downstream Input.onSelectedChanged listener still runs after earlier throw")
end)

test("input · PluginGui CreateCollection still binds InputSink descendants via DescendantAdded", function()
	local mockCol: any = nil
	InputSeam.setCollectionFactory(function()
		mockCol = {
			OnAdded = Helpers.fakeSignal(),
			OnRemoved = Helpers.fakeSignal(),
			Destroy = function() end,
		}
		return mockCol
	end)

	const gui: any = {
		WindowFocusReleased = Helpers.fakeSignal(),
		DescendantAdded = Helpers.fakeSignal(),
		DescendantRemoving = Helpers.fakeSignal(),
		ChildAdded = Helpers.fakeSignal(),
		ChildRemoved = Helpers.fakeSignal(),
		AncestryChanged = Helpers.fakeSignal(),
		Destroying = Helpers.fakeSignal(),
		IsA = function(_, cls: string)
			return cls == "PluginGui" or cls == "LayerCollector"
		end,
		GetDescendants = function()
			return {}
		end,
	}

	const sinkFrame: any = {
		ClassName = "Frame",
		Parent = {},
		Active = false,
		InputSink = Enum.InputSink.All,
		InputBegan = Helpers.fakeSignal(),
		InputEnded = Helpers.fakeSignal(),
		IsA = function(_, cls: string)
			return cls == "GuiObject" or cls == "Frame"
		end,
	}

	local hits = 0
	const unsub = Input.onInputBegan(function(_input, _processed, source)
		if source == gui then
			hits += 1
		end
	end)
	const unwatch = Input.watchPluginGui(gui)
	gui.DescendantAdded:Fire(sinkFrame)
	expect.eq(sinkFrame.InputBegan:listeners(), 1, "InputSink Frame binds even when CreateCollection is active")

	sinkFrame.InputBegan:Fire({ UserInputType = Enum.UserInputType.MouseButton1 } :: any, false)
	expect.eq(hits, 1, "InputSink descendant forwards input through Input")

	gui.DescendantRemoving:Fire(sinkFrame)
	expect.eq(sinkFrame.InputBegan:listeners(), 0, "DescendantRemoving disconnects InputSink Frame")

	unwatch()
	unsub()
	Testing.reset()
end)

test("input · chatFocused and onChatFocusChanged drive Focus.within chat dismissal", function()
	const Focus = Helpers.FluxPrimitives.Focus
	const events = {}
	const unsub = Input.onChatFocusChanged(function(focused: boolean)
		table.insert(events, focused)
	end)
	expect.eq(Input.chatFocused:get(), false)
	expect.eq(Input.isTyping(), false)

	const region = Helpers.fakeElement(0, 0, 200, 100)
	const gate = Focus.within(region)
	gate.set(true)
	expect.eq(gate.focused:get(), true)

	InputSeam.setChatFocused(true)
	expect.eq(Input.chatFocused:get(), true, "Input.chatFocused updates reactively")
	expect.eq(Input.isTyping(), true, "Input.isTyping reflects chat focus")
	expect.eq(events, { true }, "onChatFocusChanged fires on focus")
	expect.eq(gate.focused:get(), false, "Focus.within clears focus when Input reports chat focus")

	InputSeam.setChatFocused(false)
	expect.eq(Input.chatFocused:get(), false)
	expect.eq(events, { true, false })

	gate:Destroy()
	unsub()
	Testing.reset()
end)

test("input · syncChatFocus seeds silently on subscribe, resets when unwatched, and avoids stale callbacks", function()
	const function makeMockBar(initialFocused: boolean)
		const focusedSig = Helpers.fakeSignal()
		const bar: any = {
			IsFocused = initialFocused,
			IsA = function(_, cls: string)
				return cls == "ChatInputBarConfiguration"
			end,
			GetPropertyChangedSignal = function(_, prop: string)
				return if prop == "IsFocused" then focusedSig else Helpers.fakeSignal()
			end,
			_focusedSig = focusedSig,
		}
		return bar
	end

	local activeBar: any = makeMockBar(true)
	const mockTextChatSvc: any = {
		ChildAdded = Helpers.fakeSignal(),
		ChildRemoved = Helpers.fakeSignal(),
		FindFirstChildOfClass = function(_, cls: string)
			return if cls == "ChatInputBarConfiguration" then activeBar else nil
		end,
	}

	InputSeam.setTextChatService(mockTextChatSvc)
	expect.eq(Input.chatFocused:peek(), false, "unwatched chatFocused stays false before subscribing")

	-- Subscribing while chat is already focused seeds silently without firing a spurious callback.
	const events1 = {}
	const unsub1 = Input.onChatFocusChanged(function(focused: boolean)
		table.insert(events1, focused)
	end)
	expect.eq(events1, {}, "subscribing while chat is already focused must not fire synchronously")
	expect.eq(Input.chatFocused:peek(), true, "chatFocused is seeded silently to true on subscribe")
	expect.eq(activeBar._focusedSig:listeners(), 1, "subscribing connects IsFocused listener")

	-- Live IsFocused property changes dispatch normally.
	activeBar.IsFocused = false
	activeBar._focusedSig:Fire()
	expect.eq(events1, { false }, "IsFocused blur dispatches false")
	expect.eq(Input.chatFocused:peek(), false)

	activeBar.IsFocused = true
	activeBar._focusedSig:Fire()
	expect.eq(events1, { false, true }, "IsFocused focus dispatches true")
	expect.eq(Input.chatFocused:peek(), true)

	-- Unsubscribing while focused disconnects IsFocused and resets chatFocused / lastChatFocused.
	unsub1()
	expect.eq(activeBar._focusedSig:listeners(), 0, "unsubscribing disconnects IsFocused connection")
	expect.eq(Input.chatFocused:peek(), false, "unsubscribing resets chatFocused to false")

	-- Subsequent subscribe after an unwatched blur does not fire a stale callback.
	activeBar.IsFocused = false
	const events2 = {}
	const unsub2 = Input.onChatFocusChanged(function(focused: boolean)
		table.insert(events2, focused)
	end)
	expect.eq(events2, {}, "re-subscribing after an unwatched blur does not fire a stale callback")
	expect.eq(Input.chatFocused:peek(), false)

	-- Live ChatInputBarConfiguration swap while watched dispatches the state transition.
	const replacementBar = makeMockBar(true)
	activeBar = replacementBar
	mockTextChatSvc.ChildAdded:Fire(replacementBar)
	expect.eq(events2, { true }, "live ChatInputBarConfiguration swap while watched dispatches focus change")
	expect.eq(Input.chatFocused:peek(), true)

	activeBar = nil
	mockTextChatSvc.ChildRemoved:Fire(replacementBar)
	expect.eq(events2, { true, false }, "removing focused ChatInputBarConfiguration while watched dispatches false")
	expect.eq(Input.chatFocused:peek(), false)

	unsub2()
	Testing.reset()
end)

test(
	"input · watchPluginGui narrows DescendantAdded to InputSink with CreateCollection and avoids duplicate direct checks",
	function()
		local mockCol: any = nil
		InputSeam.setCollectionFactory(function()
			mockCol = {
				OnAdded = Helpers.fakeSignal(),
				OnRemoved = Helpers.fakeSignal(),
				Destroy = function() end,
			}
			return mockCol
		end)

		const gui: any = {
			WindowFocusReleased = Helpers.fakeSignal(),
			DescendantAdded = Helpers.fakeSignal(),
			DescendantRemoving = Helpers.fakeSignal(),
			ChildAdded = Helpers.fakeSignal(),
			ChildRemoved = Helpers.fakeSignal(),
			AncestryChanged = Helpers.fakeSignal(),
			Destroying = Helpers.fakeSignal(),
			IsA = function(_, cls: string)
				return cls == "PluginGui" or cls == "LayerCollector"
			end,
			GetDescendants = function()
				return {}
			end,
		}

		const unwatch = Input.watchPluginGui(gui)

		-- Passive nested Frame with InputSink = None does not bind initially, and watches post-mount InputSink changes.
		const sinkChanged = Helpers.fakeSignal()
		const passiveFrame: any = {
			ClassName = "Frame",
			Parent = {},
			Active = false,
			InputSink = Enum.InputSink.None,
			InputBegan = Helpers.fakeSignal(),
			InputEnded = Helpers.fakeSignal(),
			GetPropertyChangedSignal = function(_, prop: string)
				return if prop == "InputSink" then sinkChanged else Helpers.fakeSignal()
			end,
			IsA = function(_, cls: string)
				return cls == "GuiObject" or cls == "Frame"
			end,
			IsDescendantOf = function(_, anc: any)
				return anc == gui
			end,
		}
		gui.DescendantAdded:Fire(passiveFrame)
		expect.eq(passiveFrame.InputBegan:listeners(), 0, "passive nested Frame does not bind")
		expect.eq(sinkChanged:listeners(), 1, "passive nested Frame watches post-mount InputSink mutation")
		passiveFrame.InputSink = Enum.InputSink.Activate
		sinkChanged:Fire()
		expect.eq(passiveFrame.InputBegan:listeners(), 1, "post-mount InputSink mutation binds Frame dynamically")

		-- Nested GuiButton without InputSink is left to activeCollection rather than bound by DescendantAdded.
		const nestedBtn: any = {
			ClassName = "TextButton",
			Parent = {},
			Active = true,
			InputSink = Enum.InputSink.None,
			InputBegan = Helpers.fakeSignal(),
			InputEnded = Helpers.fakeSignal(),
			IsA = function(_, cls: string)
				return cls == "GuiObject" or cls == "GuiButton" or cls == "TextButton"
			end,
		}
		gui.DescendantAdded:Fire(nestedBtn)
		expect.eq(
			nestedBtn.InputBegan:listeners(),
			0,
			"DescendantAdded leaves GuiButton without InputSink to activeCollection"
		)
		mockCol.OnAdded:Fire(nestedBtn)
		expect.eq(nestedBtn.InputBegan:listeners(), 1, "activeCollection.OnAdded binds nested GuiButton")

		-- Direct passive child Frame still binds via ChildAdded.
		const directFrame: any = {
			ClassName = "Frame",
			Parent = gui,
			Active = false,
			InputSink = Enum.InputSink.None,
			InputBegan = Helpers.fakeSignal(),
			InputEnded = Helpers.fakeSignal(),
			IsA = function(_, cls: string)
				return cls == "GuiObject" or cls == "Frame"
			end,
			IsDescendantOf = function(_, anc: any)
				return anc == gui
			end,
		}
		gui.ChildAdded:Fire(directFrame)
		expect.eq(directFrame.InputBegan:listeners(), 1, "direct child GuiObject binds via ChildAdded")

		unwatch()
		Testing.reset()

		-- Without activeCollection, DescendantAdded covers direct children so ChildAdded is not redundantly connected.
		const unwatchFallback = Input.watchPluginGui(gui)
		expect.eq(gui.DescendantAdded:listeners(), 1, "fallback connects DescendantAdded")
		expect.eq(gui.ChildAdded:listeners(), 0, "fallback avoids redundant ChildAdded when DescendantAdded exists")
		unwatchFallback()
		Testing.reset()
	end
)

test("input · focusedTextBoxNow, onUnobserved reset, and Focus.roving withTextBox without observers", function()
	const Focus = Helpers.FluxPrimitives.Focus
	const textBoxFocused = Helpers.fakeSignal()
	const textBoxReleased = Helpers.fakeSignal()
	local liveBox: any = nil
	const mockUIS: any = {
		TextBoxFocused = textBoxFocused,
		TextBoxFocusReleased = textBoxReleased,
		GetFocusedTextBox = function()
			return liveBox
		end,
	}
	InputSeam.setUserInputService(mockUIS)

	const box = { Name = "SearchInput" } :: any
	liveBox = box

	-- Without any observer on Input.focusedTextBox, focusedTextBoxNow() still sees the live UIS TextBox.
	expect.eq(Input.focusedTextBox:peek(), nil, "unobserved focusedTextBox signal stays nil")
	expect.eq(Input.focusedTextBoxNow(), box, "focusedTextBoxNow queries UIS synchronously when unobserved")
	expect.eq(Input.isTyping(), true, "isTyping reports true for focused UIS TextBox")

	const function downKey(): any
		return {
			UserInputType = Enum.UserInputType.Keyboard,
			KeyCode = Enum.KeyCode.Down,
		}
	end

	-- Focus.roving with withTextBox = true navigates while a TextBox is focused even with no focusedTextBox observer
	-- and even when Roblox marks the event gameProcessedEvent = true.
	const items: { any } = { { Name = "a" }, { Name = "b" }, { Name = "c" } }
	const function getItems()
		return items
	end
	const rovingAllow = Focus.roving(nil, {
		items = getItems,
		withTextBox = true,
	})
	Flux.flush()
	rovingAllow.setActive(items[1])
	InputSeam.dispatchBegan(downKey(), true)
	expect.eq(
		rovingAllow.active:get(),
		items[2],
		"withTextBox = true moves focus even when focusedTextBox is unobserved and processed = true"
	)
	rovingAllow:Destroy()

	-- Focus.roving with withTextBox = false still blocks navigation while a TextBox is focused.
	const rovingBlock = Focus.roving(nil, {
		items = getItems,
		withTextBox = false,
	})
	Flux.flush()
	rovingBlock.setActive(items[1])
	InputSeam.dispatchBegan(downKey())
	expect.eq(rovingBlock.active:get(), items[1], "withTextBox = false blocks navigation when a TextBox is focused")
	rovingBlock:Destroy()

	-- Chat focus (no TextBox focused, isTyping() == true) blocks navigation even with withTextBox = true.
	liveBox = nil
	InputSeam.setChatFocused(true)
	const rovingChat = Focus.roving(nil, {
		items = getItems,
		withTextBox = true,
	})
	Flux.flush()
	rovingChat.setActive(items[1])
	InputSeam.dispatchBegan(downKey())
	expect.eq(rovingChat.active:get(), items[1], "chat focus blocks navigation even with withTextBox = true")
	rovingChat:Destroy()
	InputSeam.setChatFocused(nil)

	-- Observing focusedTextBox wires UIS events; unobserving disconnects and clears stale TextBox state.
	liveBox = box
	const scope = Flux.scope(function()
		Flux.effect(function()
			Input.focusedTextBox:get()
		end)
	end)
	Flux.flush()
	expect.eq(textBoxFocused:listeners(), 1, "onObserved connects TextBoxFocused")
	expect.eq(textBoxReleased:listeners(), 1, "onObserved connects TextBoxFocusReleased")
	expect.eq(Input.focusedTextBox:peek(), box, "onObserved seeds focusedTextBox from UIS")

	scope:Destroy()
	expect.eq(textBoxFocused:listeners(), 0, "onUnobserved disconnects TextBoxFocused")
	expect.eq(textBoxReleased:listeners(), 0, "onUnobserved disconnects TextBoxFocusReleased")
	expect.eq(Input.focusedTextBox:peek(), nil, "onUnobserved clears stale TextBox when no override is active")

	-- Explicit test override is preserved across onUnobserved.
	const overrideBox = { Name = "OverrideBox" } :: any
	InputSeam.setFocusedTextBox(overrideBox)
	const overrideScope = Flux.scope(function()
		Flux.effect(function()
			Input.focusedTextBox:get()
		end)
	end)
	Flux.flush()
	overrideScope:Destroy()
	expect.eq(Input.focusedTextBox:peek(), overrideBox, "onUnobserved preserves explicit focusedTextBoxOverride")
	expect.eq(Input.focusedTextBoxNow(), overrideBox, "focusedTextBoxNow honors focusedTextBoxOverride")

	-- Read-only TextBox (TextEditable == false) does not count as typing, while editable TextBox & chat do
	const readOnlyBox = { TextEditable = false }
	const editableBox = { TextEditable = true }
	const typingSeen = {}
	const typingScope = Flux.scope(function()
		Flux.effect(function()
			table.insert(typingSeen, Input.typing:get())
		end)
	end)
	Flux.flush()
	Testing.seam("Input").setFocusedTextBox(readOnlyBox :: any)
	Flux.flush()
	expect.eq(Input.isTyping(), false, "read-only TextBox does not block hotkeys")
	expect.eq(Input.typing:peek(), false, "reactive Input.typing ignores read-only TextBox")

	Testing.seam("Input").setFocusedTextBox(editableBox :: any)
	Flux.flush()
	expect.eq(Input.isTyping(), true, "editable TextBox reports typing")
	expect.eq(Input.typing:peek(), true, "reactive Input.typing tracks editable TextBox")

	Testing.seam("Input").setFocusedTextBox(nil)
	Testing.seam("Input").setChatFocused(true)
	Flux.flush()
	expect.eq(Input.chatFocusedNow(), true, "chatFocusedNow mirrors chat focus state")
	expect.eq(Input.isTyping(), true, "chat focus reports typing")
	expect.eq(Input.typing:peek(), true, "reactive Input.typing tracks chat focus")

	typingScope:Destroy()
	Testing.reset()
end)

test(
	"input · PluginGui skips redundant watchInputSink and DescendantAdded when collection tracks InputSink",
	function()
		local mockCol: any = nil
		InputSeam.setCollectionFactory(function()
			mockCol = {
				OnAdded = Helpers.fakeSignal(),
				OnRemoved = Helpers.fakeSignal(),
				Destroy = function() end,
			}
			return mockCol, true
		end)

		const sinkChanged = Helpers.fakeSignal()
		local gui: any
		const initialFrame: any = {
			ClassName = "Frame",
			Parent = {},
			Active = false,
			InputSink = Enum.InputSink.None,
			InputBegan = Helpers.fakeSignal(),
			InputEnded = Helpers.fakeSignal(),
			GetPropertyChangedSignal = function(_, prop: string)
				return if prop == "InputSink" then sinkChanged else Helpers.fakeSignal()
			end,
			IsA = function(_, cls: string)
				return cls == "GuiObject" or cls == "Frame"
			end,
			IsDescendantOf = function(_, anc: any)
				return anc == gui
			end,
		}
		gui = {
			WindowFocusReleased = Helpers.fakeSignal(),
			DescendantAdded = Helpers.fakeSignal(),
			DescendantRemoving = Helpers.fakeSignal(),
			ChildAdded = Helpers.fakeSignal(),
			ChildRemoved = Helpers.fakeSignal(),
			AncestryChanged = Helpers.fakeSignal(),
			Destroying = Helpers.fakeSignal(),
			IsA = function(_, cls: string)
				return cls == "PluginGui" or cls == "LayerCollector"
			end,
			GetDescendants = function()
				return { initialFrame }
			end,
		}

		const unwatch = Input.watchPluginGui(gui)
		expect.eq(
			sinkChanged:listeners(),
			0,
			"no redundant InputSink property watcher when collection tracks InputSink"
		)
		expect.eq(gui.DescendantAdded:listeners(), 0, "no redundant DescendantAdded when collection tracks InputSink")

		initialFrame.InputSink = Enum.InputSink.Activate
		mockCol.OnAdded:Fire(initialFrame)
		expect.eq(initialFrame.InputBegan:listeners(), 1, "collection OnAdded binds InputSink descendant")

		initialFrame.InputSink = Enum.InputSink.None
		mockCol.OnRemoved:Fire(initialFrame)
		expect.eq(initialFrame.InputBegan:listeners(), 0, "collection OnRemoved detaches when InputSink becomes None")

		unwatch()
		Testing.reset()
	end
)

test("input · focusedTextBox and chatFocused singletons are ownerless and survive scope disposal", function()
	Testing.reset()
	const box: any = { TextEditable = true }
	const scope = Flux.scope(function()
		InputSeam.setFocusedTextBox(box)
		InputSeam.setChatFocused(true)
		expect.eq(Input.focusedTextBox:get(), box, "focusedTextBox reflects box inside scope")
		expect.eq(Input.chatFocused:get(), true, "chatFocused reflects true inside scope")
		expect.eq(Input.typing:get(), true, "typing reflects true inside scope")
	end)
	scope:Destroy()

	-- Signals remain live (not destroyed with the scope) and continue reacting to updates.
	expect.eq(Input.focusedTextBox:get(), box, "focusedTextBox survives scope disposal")
	expect.eq(Input.chatFocused:get(), true, "chatFocused survives scope disposal")
	InputSeam.setFocusedTextBox(nil)
	InputSeam.setChatFocused(false)
	expect.eq(Input.focusedTextBox:get(), nil, "focusedTextBox updates after scope disposal")
	expect.eq(Input.chatFocused:get(), false, "chatFocused updates after scope disposal")
	expect.eq(Input.typing:get(), false, "typing updates after scope disposal")
	Testing.reset()
end)

test("input · watchPluginGui guards restricted WindowFocusReleased getter and throwing Connect", function()
	Testing.reset()

	-- Case 1: reading WindowFocusReleased throws (e.g. lacking PluginSecurity).
	const baseFields: { [string]: any } = {
		ChildAdded = Helpers.fakeSignal(),
		DescendantAdded = Helpers.fakeSignal(),
		DescendantRemoving = Helpers.fakeSignal(),
		Destroying = Helpers.fakeSignal(),
		IsA = function(_, cls: string)
			return cls == "PluginGui" or cls == "LayerCollector"
		end,
		GetChildren = function()
			return {}
		end,
		GetDescendants = function()
			return {}
		end,
	}
	const restrictedGui: any = setmetatable({}, {
		__index = function(_self: any, key: string)
			if key == "WindowFocusReleased" then
				error("The current thread cannot access 'WindowFocusReleased' (lacking capability Plugin)")
			end
			return baseFields[key]
		end,
	})
	const okWatch1, unwatch1 = pcall(Input.watchPluginGui, restrictedGui)
	expect.eq(okWatch1, true, "watchPluginGui succeeds when reading WindowFocusReleased throws")
	if okWatch1 then
		(unwatch1 :: () -> ())()
	end

	-- Case 2: WindowFocusReleased:Connect throws.
	const throwingConnectGui: any = {
		WindowFocusReleased = {
			Connect = function()
				error("cannot connect WindowFocusReleased")
			end,
		},
		ChildAdded = Helpers.fakeSignal(),
		DescendantAdded = Helpers.fakeSignal(),
		DescendantRemoving = Helpers.fakeSignal(),
		Destroying = Helpers.fakeSignal(),
		IsA = function(_, cls: string)
			return cls == "PluginGui" or cls == "LayerCollector"
		end,
		GetChildren = function()
			return {}
		end,
		GetDescendants = function()
			return {}
		end,
	}
	const okWatch2, unwatch2 = pcall(Input.watchPluginGui, throwingConnectGui)
	expect.eq(okWatch2, true, "watchPluginGui succeeds when WindowFocusReleased:Connect throws")
	if okWatch2 then
		(unwatch2 :: () -> ())()
	end

	Testing.reset()
end)
