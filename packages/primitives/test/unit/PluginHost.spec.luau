--!nonstrict
local Helpers
local Input
local PluginHost
if game ~= nil then
	const ReplicatedStorage = game:GetService("ReplicatedStorage")
	Helpers = require(ReplicatedStorage:WaitForChild("FluxPrimitives.unit"):WaitForChild("Helpers")) :: any
	const FP = ReplicatedStorage:WaitForChild("FluxPrimitives")
	Input = require(FP:WaitForChild("Input")) :: any
	PluginHost = require(FP:WaitForChild("PluginHost")) :: any
else
	Helpers = require("./Helpers")
	Input = require("../../src/Input") :: any
	PluginHost = require("../../src/PluginHost") :: any
end

const Testing = Helpers.Testing
const test = Helpers.test
const ctest = Helpers.ctest
const expect = Helpers.expect

const function makeMockPluginGui()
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
			return {}
		end,
	}
	return gui
end

test("pluginHost · of returns nil safely for primitives, nil, and non-PluginGui mocks", function()
	expect.eq(PluginHost.of(nil), nil)
	expect.eq(PluginHost.of(42), nil)
	expect.eq(PluginHost.of(true), nil)
	expect.eq(PluginHost.of(false), nil)
	expect.eq(PluginHost.of("PluginGui"), nil)
	expect.eq(PluginHost.of(function() end), nil)
	expect.eq(PluginHost.of({}), nil)
	expect.eq(PluginHost.of({ IsA = true }), nil)
	expect.eq(
		PluginHost.of({
			IsA = function()
				error("boom")
			end,
		}),
		nil
	)
	expect.eq(
		PluginHost.of({
			IsA = function()
				return false
			end,
			FindFirstAncestorWhichIsA = function()
				error("ancestor boom")
			end,
		}),
		nil
	)

	const dock = makeMockPluginGui()
	expect.eq(PluginHost.of(dock), dock, "PluginGui mock resolves to itself")

	const notDock = {
		IsA = function()
			return false
		end,
	}
	const badChild = {
		IsA = function()
			return false
		end,
		FindFirstAncestorWhichIsA = function()
			return notDock
		end,
	}
	expect.eq(PluginHost.of(badChild), nil, "non-PluginGui ancestor returns nil")

	const child = {
		IsA = function()
			return false
		end,
		FindFirstAncestorWhichIsA = function(_, cls: string)
			return if cls == "PluginGui" then dock else nil
		end,
	}
	expect.eq(PluginHost.of(child), dock, "child resolves to ancestor PluginGui")
end)

test("pluginHost · watch tracks reparenting between PluginGui hosts and cleans up on stop", function()
	Testing.reset()
	const dockA = makeMockPluginGui()
	const dockB = makeMockPluginGui()
	local host: any = nil
	const target = {
		IsA = function()
			return false
		end,
		FindFirstAncestorWhichIsA = function(_, cls: string)
			return if cls == "PluginGui" then host else nil
		end,
	}

	const sync, stop = PluginHost.watch(target)
	expect.eq(dockA.WindowFocusReleased:listeners(), 0)
	expect.eq(dockB.WindowFocusReleased:listeners(), 0)

	host = dockA
	sync()
	expect.eq(dockA.WindowFocusReleased:listeners(), 1, "reparenting into dockA attaches watch")

	sync()
	expect.eq(dockA.WindowFocusReleased:listeners(), 1, "redundant sync keeps single watch")

	host = dockB
	sync()
	expect.eq(dockA.WindowFocusReleased:listeners(), 0, "moving to dockB detaches dockA")
	expect.eq(dockB.WindowFocusReleased:listeners(), 1, "moving to dockB attaches dockB")

	host = nil
	sync()
	expect.eq(dockB.WindowFocusReleased:listeners(), 0, "detaching stops dockB watch")

	host = dockA
	sync()
	expect.eq(dockA.WindowFocusReleased:listeners(), 1)
	stop()
	expect.eq(dockA.WindowFocusReleased:listeners(), 0, "stop disconnects active watch")
	stop()
	expect.eq(dockA.WindowFocusReleased:listeners(), 0, "stop is idempotent")
	Testing.reset()
end)

test("pluginHost · selectionChangedSignal and headless canSelect guards", function()
	const sig = Helpers.fakeSignal()
	expect.eq(PluginHost.selectionChangedSignal(nil), nil)
	expect.eq(PluginHost.selectionChangedSignal(123), nil)
	expect.eq(PluginHost.selectionChangedSignal("x"), nil)
	expect.eq(PluginHost.selectionChangedSignal({}), nil)
	expect.eq(PluginHost.selectionChangedSignal({ SelectionChanged = sig }), sig)

	expect.eq(PluginHost.canSelectHost({} :: any), false)
	expect.eq(PluginHost.canSelect({} :: any), false)
	expect(Input ~= nil)
end)

ctest("pluginHost · canSelectHost and canSelect evaluate mounted Roblox GuiObjects", function()
	const gui = Helpers.screen("FluxPrimitives.PluginHostSpec")
	const clip = Instance.new("Frame")
	clip.Size = UDim2.fromOffset(100, 100)
	clip.Position = UDim2.fromOffset(20, 20)
	clip.ClipsDescendants = true
	clip.Parent = gui

	const btn = Instance.new("TextButton")
	btn.Size = UDim2.fromOffset(40, 30)
	btn.Position = UDim2.fromOffset(10, 10)
	btn.Selectable = true
	btn.Interactable = true
	btn.Visible = true
	btn.Parent = clip

	const detached = Instance.new("TextButton")
	detached.Size = UDim2.fromOffset(40, 30)
	detached.Selectable = true

	Helpers.advance(0.05)

	const ok, err = pcall(function()
		expect.eq(PluginHost.of(btn), nil, "ScreenGui child has no PluginGui host")
		expect.eq(PluginHost.canSelectHost(detached), false, "unparented instance cannot host selection")
		expect.eq(PluginHost.canSelectHost(btn), true, "PlayerGui ScreenGui hosts selection")
		expect.eq(PluginHost.canSelect(detached), false, "detached button is not selectable")
		expect.eq(PluginHost.canSelect(btn), true, "visible mounted button is selectable")

		btn.Visible = false
		expect.eq(PluginHost.canSelect(btn), false, "invisible button is not selectable")
		btn.Visible = true

		btn.Selectable = false
		expect.eq(PluginHost.canSelect(btn), false, "non-selectable button is rejected")
		btn.Selectable = true

		btn.Interactable = false
		expect.eq(PluginHost.canSelect(btn), false, "non-interactable button is rejected")
		btn.Interactable = true

		gui.Enabled = false
		expect.eq(PluginHost.canSelect(btn), false, "disabled ScreenGui rejects selection")
		gui.Enabled = true

		btn.Position = UDim2.fromOffset(500, 500)
		Helpers.advance(0.05)
		expect.eq(PluginHost.canSelect(btn), false, "button clipped outside ClipsDescendants parent is rejected")

		expect(PluginHost.selectionChangedSignal(btn) ~= nil, "GuiBase2d button returns SelectionChanged signal")
		expect(
			PluginHost.selectionChangedSignal(gui) ~= nil,
			"ScreenGui inherits GuiBase2d and returns SelectionChanged"
		)
		const folder = Instance.new("Folder")
		expect.eq(PluginHost.selectionChangedSignal(folder), nil, "Folder is not a GuiBase2d")
		folder:Destroy()
	end)

	detached:Destroy()
	gui:Destroy()
	if not ok then
		error(err, 0)
	end
end)

test("pluginHost · isPluginGui, isDescendantOrSelf, and watchAncestry reparenting", function()
	Testing.reset()
	const dockA = makeMockPluginGui()
	const dockB = makeMockPluginGui()
	expect.eq(PluginHost.isPluginGui(nil), false)
	expect.eq(PluginHost.isPluginGui(42), false)
	expect.eq(PluginHost.isPluginGui({}), false)
	expect.eq(PluginHost.isPluginGui(dockA), true)

	const anc = { Name = "Anc" } :: any
	const desc = {
		IsDescendantOf = function(_, target: any)
			return target == anc
		end,
	} :: any
	expect.eq(PluginHost.isDescendantOrSelf(anc, anc), true)
	expect.eq(PluginHost.isDescendantOrSelf(desc, anc), true)
	expect.eq(PluginHost.isDescendantOrSelf({} :: any, anc), false)

	local host: any = dockA
	const ancestry = Helpers.fakeSignal()
	const node = {
		AncestryChanged = ancestry,
		IsA = function()
			return false
		end,
		FindFirstAncestorWhichIsA = function(_, cls: string)
			return if cls == "PluginGui" then host else nil
		end,
	}
	const stop = PluginHost.watchAncestry(node)
	expect.eq(dockA.WindowFocusReleased:listeners(), 1)
	expect.eq(ancestry:listeners(), 1)

	host = dockB
	ancestry:Fire()
	expect.eq(dockA.WindowFocusReleased:listeners(), 0)
	expect.eq(dockB.WindowFocusReleased:listeners(), 1)

	stop()
	stop()
	expect.eq(dockB.WindowFocusReleased:listeners(), 0)
	expect.eq(ancestry:listeners(), 0)
	Testing.reset()
end)
