--!nonstrict
--[[
	Test scaffolding for FluxPrimitives: the dual-runtime preamble, three test tiers, manual clock stepping, stage
	mounts, role/text finders, and stand-ins for headless runs.
]]

const IS_ROBLOX = game ~= nil

local Compat
local Flicker
local Flux
local FluxPrimitives
local Testing
local sert
if IS_ROBLOX then
	const ReplicatedStorage = game:GetService("ReplicatedStorage")
	Flux = require(ReplicatedStorage:WaitForChild("Flux")) :: any
	Flux.Clock.manual(true)
	FluxPrimitives = require(ReplicatedStorage:WaitForChild("FluxPrimitives")) :: any
	Compat = Flux.Compat
	Testing = require(ReplicatedStorage.FluxPrimitives:WaitForChild("Testing")) :: any
	Testing.enableTracking(true)
	sert = require(ReplicatedStorage:WaitForChild("sert")) :: any
	Flicker = require(ReplicatedStorage.sert:WaitForChild("roblox"):WaitForChild("Flicker")) :: any
else
	sert = require("@sert") :: any
	const fluxCompat = require("@flux/Compat") :: any
	const env = sert.env.new()
	env:bindCompat(fluxCompat)
	Flux = require("@flux") :: any
	Flux.Clock.manual(true)
	Compat = Flux.Compat
	FluxPrimitives = require("../../src") :: any
	Testing = require("../../src/Testing") :: any
	Testing.enableTracking(true)
	Flicker = require("@sert/roblox/Flicker") :: any
end

const PLAYER = IS_ROBLOX and game:GetService("Players").LocalPlayer ~= nil

const Helpers = {
	IS_ROBLOX = IS_ROBLOX,
	PLAYER = PLAYER,
	Compat = Compat,
	Flux = Flux,
	FluxPrimitives = FluxPrimitives,
	Testing = Testing,
	Clock = Flux.Clock,
	sert = sert,
	Flicker = Flicker,
	expect = sert,
	test = if IS_ROBLOX then function() end else sert.test,
	skip = sert.test.skip,
	ctest = if PLAYER then sert.test.client else sert.test.roblox,
	ptest = sert.test.client,
}

local stage: Instance? = nil
function Helpers.stage(): Instance
	if PLAYER then
		return game:GetService("Players").LocalPlayer:WaitForChild("PlayerGui")
	end
	if stage == nil or stage.Parent == nil then
		const folder = Instance.new("Folder")
		folder.Name = "FluxPrimitives.Stage"
		folder.Parent = workspace
		stage = folder
	end
	return stage :: Instance
end

local layers: ScreenGui? = nil
function Helpers.layers(): Instance?
	if PLAYER or not IS_ROBLOX then
		return nil
	end
	if layers == nil or layers.Parent == nil then
		const gui = Instance.new("ScreenGui")
		gui.Name = "FluxPrimitives.Layers"
		gui.ResetOnSpawn = false
		gui.IgnoreGuiInset = true
		gui.DisplayOrder = 100
		gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
		gui.Parent = Helpers.stage()
		layers = gui
	end
	return layers
end

const NO_RESERVE = table.freeze({ top = 0, bottom = 0, left = 0, right = 0 })
function Helpers.resetGlobals()
	const LayerHost = FluxPrimitives.LayerHost
	LayerHost.root:set(Helpers.layers())
	LayerHost.reserve:set(NO_RESERVE)
	if IS_ROBLOX then
		const GuiService = game:GetService("GuiService")
		GuiService.TouchControlsEnabled = true
		if PLAYER then
			GuiService.SelectedObject = nil
		end
	end
	Flux.flush()
end

local before: { [Instance]: boolean }? = nil
const function drawn(object: Instance): boolean
	if not object:IsA("GuiObject") or not object.Visible then
		return false
	end
	if object:IsA("TextLabel") or object:IsA("TextButton") or object:IsA("TextBox") then
		return (object :: any).Text ~= ""
	elseif object:IsA("ImageLabel") or object:IsA("ImageButton") then
		return (object :: any).Image ~= ""
	end
	return object:IsA("ViewportFrame") or object.BackgroundTransparency < 1
end

const function hostContent(host: Instance): Instance?
	for _, object in host:GetDescendants() do
		if drawn(object) and Helpers.drawnIn(object, host) then
			return object
		end
	end
	return nil
end

function Helpers.sweep(): { string }
	if not IS_ROBLOX then
		Testing.reset()
		return {}
	end
	const currentStage = Helpers.stage()
	const layerRoot = Helpers.layers()
	if before == nil then
		const known = {}
		for _, child in currentStage:GetChildren() do
			known[child] = true
		end
		for _, child in workspace:GetChildren() do
			known[child] = true
		end
		before = known
		return {}
	end
	const known = before :: { [Instance]: boolean }
	const found, extra = {}, {}
	const function hosts(container: Instance)
		for _, child in container:GetChildren() do
			const content = if FluxPrimitives.LayerHost.hostOf(child) == child then hostContent(child) else nil
			if content ~= nil then
				table.insert(found, `{content:GetFullName()} drawn in a layer`)
			end
		end
	end
	for _, child in currentStage:GetChildren() do
		if known[child] then
			continue
		elseif child == layerRoot then
			hosts(child)
			continue
		end
		local collector = false
		for _, inner in child:GetChildren() do
			collector = collector or FluxPrimitives.LayerHost.hostOf(inner) == inner
		end
		if collector then
			hosts(child)
		else
			table.insert(found, `{child.ClassName} {child.Name} left on the stage`)
		end
		table.insert(extra, child)
	end
	for _, child in workspace:GetChildren() do
		if not known[child] and child ~= currentStage then
			table.insert(found, `{child.ClassName} {child.Name} left in the workspace`)
			table.insert(extra, child)
		end
	end
	Testing.reset()
	for _, child in extra do
		child:Destroy()
	end
	Flux.flush()
	return found
end

const Clock = Flux.Clock
const RunService: RunService? = if IS_ROBLOX then game:GetService("RunService") else nil
const FRAME = 1 / 60

const function engineFrame()
	const service = RunService :: RunService
	if service:IsClient() then
		service.RenderStepped:Wait()
	else
		task.defer(coroutine.running())
		coroutine.yield()
	end
	service.Heartbeat:Wait()
end

function Helpers.advance(seconds: number, frame: number?)
	Flux.flush()
	if Clock.isManual() then
		Clock.step(seconds, frame)
	else
		Flux.Motion.step(seconds)
	end
	Flux.flush()
end

function Helpers.frames(count: number?)
	for _ = 1, count or 1 do
		Helpers.advance(FRAME)
		if IS_ROBLOX then
			engineFrame()
			Flux.flush()
		end
	end
end

function Helpers.settle(seconds: number?)
	const step = seconds or 0
	const frame = if step > FRAME then step else nil
	Helpers.advance(step, frame)
	Helpers.frames(1)
	Helpers.advance(step, frame)
end

function Helpers.advanceUntil(predicate: () -> boolean, seconds: number?): boolean
	Flux.flush()
	if predicate() then
		return true
	end
	const limit = seconds or 1
	local elapsed, rounds = 0, 0
	while elapsed < limit or (IS_ROBLOX and rounds < 10) do
		Helpers.frames(1)
		elapsed += FRAME
		const step = math.min(0.05, limit - elapsed)
		if step > 0 then
			Helpers.advance(step, math.max(step, FRAME))
			elapsed += step
		end
		rounds += 1
		if predicate() then
			return true
		end
	end
	return false
end

function Helpers.drain()
	Flux.flush()
	Clock.drain()
	Flux.flush()
	if IS_ROBLOX then
		task.wait()
		Clock.drain()
		Flux.flush()
	end
end

function Helpers.lasts(seconds: number, predicate: () -> boolean, why: string?)
	const what = why or "the condition"
	Helpers.advance(math.max(seconds - 1e-3, 0))
	sert(predicate(), `{what}: should still hold 1 ms before {seconds} s`)
	Helpers.advance(if seconds >= 1e-3 then 2e-3 else 1e-3)
	sert(not predicate(), `{what}: should have ended 1 ms after {seconds} s`)
end

function Helpers.motion(reduced: boolean)
	Flux.Responsive.reducedMotion:set(reduced)
	Flux.flush()
end

function Helpers.revealed(object: GuiObject, seconds: number?): boolean
	const function visible(): boolean
		return object.Visible
	end
	const shown = Helpers.advanceUntil(visible, 1)
	Helpers.settle(seconds)
	return shown
end

function Helpers.build(fn)
	const scope, built = Flux.scope(fn)
	Flux.flush()
	return scope, built
end

function Helpers.screen(name: string?, options: { ignoreInset: boolean? }?): ScreenGui
	const gui = Instance.new("ScreenGui")
	gui.Name = name or "FluxPrimitives.Spec"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = options ~= nil and options.ignoreInset == true
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.Parent = Helpers.stage()
	return gui
end

const mounted: { () -> () } = {}

function Helpers.unmountAll(): { string }
	const problems = {}
	while #mounted > 0 do
		const done = table.remove(mounted) :: () -> ()
		const ok, problem = pcall(done)
		if not ok then
			table.insert(problems, `a mount's done failed: {problem}`)
		end
	end
	return problems
end

function Helpers.mount(fn, options)
	options = options or {}
	const function reset()
		if options.reset ~= false then
			Testing.seam("LayerHost").reset()
			Testing.seam("WindowManager").reset()
		end
	end
	reset()
	const gui = Helpers.screen(options.name, options)
	local target: Instance = gui
	if options.area then
		const area = Instance.new("Frame")
		area.Name = "Area"
		area.Size = UDim2.fromOffset(options.area.X, options.area.Y)
		area.BackgroundTransparency = 1
		area.Parent = gui
		target = area
		FluxPrimitives.LayerHost.root:set(area)
	end
	const scope, built = Flux.scope(function()
		if options.base ~= nil then
			return FluxPrimitives.LayerHost.provideBase(options.base, function()
				return fn(target)
			end)
		end
		return fn(target)
	end)
	local finished = false
	const function done()
		if finished then
			return
		end
		finished = true
		const index = table.find(mounted, done)
		if index then
			table.remove(mounted, index)
		end
		scope:Destroy()
		if options.reset ~= false or options.area then
			FluxPrimitives.LayerHost.root:set(Helpers.layers())
		end
		reset()
		gui:Destroy()
		Flux.flush()
	end
	table.insert(mounted, done)
	Helpers.settle(options.settle)
	return { built = built, scope = scope, gui = gui, target = target, done = done }
end

function Helpers.press(instance: Instance, seconds: number?)
	const pressable = FluxPrimitives.Pressable.of(instance)
	sert(pressable ~= nil, `no pressable on {instance:GetFullName()}`)
	pressable.activate()
	Helpers.settle(seconds)
end

function Helpers.sameColor(a: Color3, b: Color3): boolean
	return math.abs(a.R - b.R) < 1 / 255 and math.abs(a.G - b.G) < 1 / 255 and math.abs(a.B - b.B) < 1 / 255
end

function Helpers.nearColor(actual: Color3, expected: Color3, tolerance: number?, why: string?)
	const within = tolerance or 1 / 255
	const apart =
		math.max(math.abs(actual.R - expected.R), math.abs(actual.G - expected.G), math.abs(actual.B - expected.B))
	sert(apart <= within, `{why or "colours differ"}: expected {expected}, got {actual} (within {within})`)
end

function Helpers.holderIn(gui: ScreenGui, width: number): Frame
	const holder = Instance.new("Frame")
	holder.Name = "Holder"
	holder.Position = UDim2.fromOffset(40, 40)
	holder.Size = UDim2.fromOffset(width, 0)
	holder.AutomaticSize = Enum.AutomaticSize.Y
	holder.BackgroundTransparency = 1
	holder.Parent = gui
	return holder
end

function Helpers.disabled(button: Instance): boolean
	return FluxPrimitives.Pressable.of(button).disabled:get()
end

export type Role = "button" | "textbox" | "text" | "image"

const function contentOf(object: Instance): string?
	if object:IsA("TextLabel") or object:IsA("TextButton") or object:IsA("TextBox") then
		const text = (object :: any).ContentText
		return if text ~= nil and text ~= "" then text else (object :: any).Text
	end
	return nil
end

const function everything(root: Instance): { Instance }
	const list = root:GetDescendants()
	table.insert(list, 1, root)
	return list
end

function Helpers.nameOf(object: Instance): string
	const own = contentOf(object)
	if own ~= nil and own ~= "" then
		return own
	elseif object:IsA("TextBox") then
		return object.PlaceholderText
	elseif object:IsA("ImageLabel") or object:IsA("ImageButton") then
		return object.Image
	end
	const parts = {}
	for _, child in object:GetDescendants() do
		const text = if child:IsA("TextLabel") then contentOf(child) else nil
		if text ~= nil and text ~= "" then
			table.insert(parts, text)
		end
	end
	return table.concat(parts, " ")
end

function Helpers.isTouchTarget(object: Instance): boolean
	return object:IsA("GuiButton") and object.Name == "HitArea"
end

function Helpers.is(object: Instance, role: Role): boolean
	if role == "button" then
		return (object:IsA("GuiButton") and not Helpers.isTouchTarget(object))
			or FluxPrimitives.Pressable.of(object) ~= nil
	elseif role == "textbox" then
		return object:IsA("TextBox")
	elseif role == "text" then
		return object:IsA("TextLabel")
	else
		return object:IsA("ImageLabel") or object:IsA("ImageButton")
	end
end

function Helpers.allByText(root: Instance, text: string): { GuiObject }
	const found = {}
	for _, object in everything(root) do
		if contentOf(object) == text then
			table.insert(found, object :: GuiObject)
		end
	end
	return found
end

function Helpers.byText(root: Instance, text: string): GuiObject?
	return Helpers.allByText(root, text)[1]
end

function Helpers.allByRole(root: Instance, role: Role, name: string?): { GuiObject }
	const found = {}
	for _, object in everything(root) do
		if object:IsA("GuiObject") and Helpers.is(object, role) and (name == nil or Helpers.nameOf(object) == name) then
			table.insert(found, object)
		end
	end
	return found
end

function Helpers.byRole(root: Instance, role: Role, name: string?): GuiObject?
	return Helpers.allByRole(root, role, name)[1]
end

function Helpers.button(root: Instance, text: string): GuiObject?
	return Helpers.byRole(root, "button", text)
end

function Helpers.textbox(root: Instance, name: string?): TextBox?
	return Helpers.byRole(root, "textbox", name) :: TextBox?
end

const function buttonFrom(object: Instance?, stop: Instance?): GuiObject?
	while object ~= nil and object ~= stop do
		if object:IsA("GuiObject") and Helpers.is(object, "button") then
			return object :: GuiObject
		end
		object = object.Parent
	end
	return nil
end

function Helpers.buttonWith(root: Instance, text: string): GuiObject?
	for _, label in Helpers.allByText(root, text) do
		const button = buttonFrom(label, root.Parent)
		if button then
			return button
		end
	end
	return nil
end

function Helpers.buttons(root: Instance, laidOut: boolean?): { GuiObject }
	const list = Helpers.allByRole(root, "button")
	if laidOut then
		table.sort(list, function(a, b)
			return a.LayoutOrder < b.LayoutOrder
		end)
	end
	return list
end

function Helpers.shown(object: Instance?): boolean
	local current = object
	while current ~= nil do
		if current:IsA("GuiObject") and not current.Visible then
			return false
		elseif current:IsA("LayerCollector") then
			return current.Enabled
		end
		current = current.Parent
	end
	return false
end

function Helpers.visibleText(root: Instance, text: string): GuiObject?
	for _, object in Helpers.allByText(root, text) do
		if Helpers.shown(object) then
			return object
		end
	end
	return nil
end

function Helpers.drawnIn(object: Instance, root: Instance, within: boolean?): boolean
	local current: Instance? = object
	const stop = if within then root else root.Parent
	while current ~= nil and current ~= stop do
		if current:IsA("GuiObject") and not current.Visible then
			return false
		end
		current = current.Parent
	end
	return true
end

function Helpers.buttonAround(object: Instance): GuiObject?
	return buttonFrom(object.Parent)
end

function Helpers.shownTexts(root: Instance, except: Instance?): { string }
	const list = {}
	for _, object in everything(root) do
		const text = contentOf(object)
		if
			text ~= nil
			and text ~= ""
			and Helpers.shown(object)
			and (except == nil or not (object == except or object:IsDescendantOf(except)))
		then
			table.insert(list, text)
		end
	end
	table.sort(list)
	return list
end

function Helpers.focusRing(object: Instance): UIStroke?
	for _, child in everything(object) do
		if child.Name == "FocusRing" and child:IsA("UIStroke") and child.Enabled then
			return child
		end
	end
	return nil
end

function Helpers.touchTargets(root: Instance): { GuiObject }
	const found = {}
	for _, object in everything(root) do
		if object:IsA("GuiButton") and object.Name == "HitArea" and Helpers.drawnIn(object, root) then
			table.insert(found, object)
		end
	end
	return found
end

function Helpers.reach(button: GuiObject): (Vector2, Vector2)
	local low, high = button.AbsolutePosition, button.AbsolutePosition + button.AbsoluteSize
	for _, part in Helpers.touchTargets(button) do
		if part.AbsoluteSize.X > 0 and part.AbsoluteSize.Y > 0 then
			low = low:Min(part.AbsolutePosition)
			high = high:Max(part.AbsolutePosition + part.AbsoluteSize)
		end
	end
	return low, high
end

function Helpers.catcher(root: Instance): GuiObject?
	for _, object in everything(root) do
		if object:IsA("GuiObject") and object.Name == "DismissCatcher" then
			return object
		end
	end
	return nil
end

function Helpers.textMatching(root: Instance, pattern: string): GuiObject?
	for _, object in everything(root) do
		const text = contentOf(object)
		if text ~= nil and string.find(text, pattern) ~= nil and Helpers.shown(object) then
			return object :: GuiObject
		end
	end
	return nil
end

function Helpers.pressText(root: Instance, text: string, seconds: number?)
	const button = Helpers.buttonWith(root, text)
	sert(button ~= nil, `no button reading "{text}" under {root:GetFullName()}`)
	Helpers.press(button :: GuiObject, seconds)
end

export type FakeSignal = {
	Connect: (self: FakeSignal, fn: (...any) -> ()) -> { Disconnect: () -> () },
	Once: (self: FakeSignal, fn: (...any) -> ()) -> { Disconnect: () -> () },
	Fire: (self: FakeSignal, ...any) -> (),
	listeners: (self: FakeSignal) -> number,
}
function Helpers.fakeSignal(): FakeSignal
	const slots: { { fn: ((...any) -> ())? } } = {}
	const fake = {} :: any
	const function connect(fn: (...any) -> (), once: boolean)
		const slot: { fn: ((...any) -> ())? } = {}
		slot.fn = if once
			then function(...)
				slot.fn = nil
				fn(...)
			end
			else fn
		table.insert(slots, slot)
		return {
			Disconnect = function()
				slot.fn = nil
			end,
		}
	end
	function fake:Connect(fn)
		return connect(fn, false)
	end
	function fake:Once(fn)
		return connect(fn, true)
	end
	function fake:Fire(...)
		for _, slot in table.clone(slots) do
			const fn = slot.fn
			if fn then
				fn(...)
			end
		end
	end
	function fake:listeners(): number
		local count = 0
		for _, slot in slots do
			if slot.fn then
				count += 1
			end
		end
		return count
	end
	return fake
end

function Helpers.fakeElement(x: number?, y: number?, width: number?, height: number?, signals: { string }?): any
	const element = {
		AbsolutePosition = { X = x or 0, Y = y or 0 },
		AbsoluteSize = { X = width or 100, Y = height or 100 },
		Destroying = Helpers.fakeSignal(),
	} :: { [string]: any }
	for _, name in signals or {} do
		element[name] = Helpers.fakeSignal()
	end
	return element
end

const hooks = {
	beforeEach = function()
		Testing.enableTracking(true)
		Flux.Flags.defaults = false
		Flux.Responsive.reducedMotion:set(true)
		Flux.Responsive.displaySize:set("Medium")
		Flux.Responsive.platform:set("pc")
		Flux.Responsive.input:set("keyboard")
		Flux.Responsive.textSize:set("Medium")
		Flux.Responsive.preferredTransparency:set(1)
		Helpers.resetGlobals()
	end,

	afterEach = function()
		Testing.enableTracking(true)
		Flux.Flags.defaults = true
		Flux.Responsive.reducedMotion:set(false)
		if Helpers.PLAYER then
			const focused = game:GetService("UserInputService"):GetFocusedTextBox()
			if focused then
				focused:ReleaseFocus()
			end
		end
		const problems = Helpers.unmountAll()
		const left = Helpers.sweep()
		Flux.Clock.reset()
		if Flux.getOwner() ~= nil then
			table.insert(left, "leaked active Flux owner scope")
		end
		if Flux.isTracking() then
			table.insert(left, "leaked active Flux reactive context")
		end
		table.move(problems, 1, #problems, #left + 1, left)
		if #left > 0 then
			error(`left behind: {table.concat(left, "; ")}`, 0)
		end
	end,
}
Helpers.hooks = hooks
sert.setup(hooks)
if IS_ROBLOX then
	Helpers.sweep()
end

return Helpers
