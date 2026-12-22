--!nonstrict
--[[
	Dual-runtime test scaffolding for FluxInspect: turns on Flux's manual clock, exposes `test` / `ctest` / `ptest` /
	`expect`, and resets `Testing`, `Flux.Clock`, and reactive scopes in `afterEach`.
]]

const IS_ROBLOX = game ~= nil

local Compat
local Flux
local FluxInspect
local Testing
local sert
if IS_ROBLOX then
	const ReplicatedStorage = game:GetService("ReplicatedStorage")
	Flux = require(ReplicatedStorage:WaitForChild("Flux")) :: any
	Flux.Clock.manual(true)
	FluxInspect = require(ReplicatedStorage:WaitForChild("FluxInspect")) :: any
	Compat = Flux.Compat
	Testing = require(ReplicatedStorage:WaitForChild("FluxInspect"):WaitForChild("Testing")) :: any
	sert = require(ReplicatedStorage:WaitForChild("sert")) :: any
else
	sert = require("@sert") :: any
	const fluxCompat = require("@flux/Compat") :: any
	const env = sert.env.new()
	env:bindCompat(fluxCompat)
	Flux = require("@flux") :: any
	Flux.Clock.manual(true)
	Testing = require("../../src/Testing") :: any
	Testing.register("Globals", env)
	FluxInspect = require("../../src") :: any
	Compat = Flux.Compat
end

const PLAYER = IS_ROBLOX and game:GetService("Players").LocalPlayer ~= nil

const Helpers = {
	IS_ROBLOX = IS_ROBLOX,
	PLAYER = PLAYER,
	Compat = Compat,
	Flux = Flux,
	FluxInspect = FluxInspect,
	Testing = Testing,
	Clock = Flux.Clock,
	sert = sert,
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
		folder.Name = "FluxInspect.Stage"
		folder.Parent = workspace
		stage = folder
	end
	return stage :: Instance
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

const hooks = {
	afterEach = function()
		Testing.reset()
		Flux.Clock.reset()
		Flux.flush()
		const left = {}
		if Flux.getOwner() ~= nil then
			table.insert(left, "leaked active Flux owner scope")
		end
		if Flux.isTracking() then
			table.insert(left, "leaked active Flux reactive context")
		end
		if #left > 0 then
			error(`left behind: {table.concat(left, "; ")}`, 0)
		end
	end,
}
Helpers.hooks = hooks
sert.setup(hooks)

return Helpers
