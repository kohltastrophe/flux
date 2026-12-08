--!nonstrict
const sert = require("@sert") :: any
(require("@sert/engine/datatypes") :: any).installGlobals()

const HeadlessClock = require("./src/Clock").Clock :: any
const Compat = require("./src/Compat") :: any

const engine = sert.env.new({
	isClient = true,
	isStudio = true,
	strict = true,
	host = {
		clock = HeadlessClock.now,
		spawn = Compat.task.spawn,
		defer = HeadlessClock.defer,
		delay = HeadlessClock.delay,
		wait = HeadlessClock.wait,
		cancel = Compat.task.cancel,
	},
})

for _, key in
	{
		"typeof",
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
	}
do
	Compat[key] = sert.env[key]
end
Compat.Instance = engine.Instance
Compat.services = engine.services

const function bridgeHeartbeat()
	HeadlessClock.connect("Heartbeat", function(dt: number)
		engine:step(dt)
	end)
end
bridgeHeartbeat()

-- Load Flux before flipping `Compat.isRoblox` so `Clock` stays in manual mode while `Flux.Sync` supports Studio Edit Mode.
const Flux = require("./src") :: any
Compat.isRoblox = true
const runServiceMethods = rawget(engine.services.RunService, "_methods")
if runServiceMethods then
	runServiceMethods.IsEdit = function(): boolean
		return true
	end
end

return {
	Flux = Flux,
	sert = sert,
	engine = engine,
	Compat = Compat,
	Instance = engine.Instance,
	Color3 = sert.env.Color3,
	UDim = sert.env.UDim,
	UDim2 = sert.env.UDim2,
	Vector2 = sert.env.Vector2,
	Vector3 = sert.env.Vector3,
	CFrame = sert.env.CFrame,
	Rect = sert.env.Rect,
	NumberRange = sert.env.NumberRange,
	Font = sert.env.Font,
	TweenInfo = sert.env.TweenInfo,
	Enum = sert.env.Enum,
	ColorSequence = sert.env.ColorSequence,
	ColorSequenceKeypoint = sert.env.ColorSequenceKeypoint,
	NumberSequence = sert.env.NumberSequence,
	NumberSequenceKeypoint = sert.env.NumberSequenceKeypoint,
	task = Compat.task,
	GuiService = engine.services.GuiService,
	UserInputService = engine.services.UserInputService,
	CollectionService = engine.services.CollectionService,
	RunService = engine.services.RunService,
	Players = engine.services.Players,
	bridgeHeartbeat = bridgeHeartbeat,
}
