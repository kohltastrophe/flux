--!strict
--!optimize 2
--[[
Cross-runtime environment bridge exposing Roblox datatypes in headless Luau and the read-only `Flux.Compat` proxy.

[Open Documentation](https://flux.kohl.gg/guide/tips/testing)
]]

const ClockModule = require("./Clock")
const Clock = ClockModule.Clock
const IS_ROBLOX = game ~= nil

--- @ignore
type Task = {
	spawn: (any, ...any) -> thread,
	defer: (any, ...any) -> thread,
	delay: (number?, any, ...any) -> thread,
	wait: (number?) -> number,
	cancel: (thread) -> (),
}

--[[
Read-only cross-runtime datatypes and `isRoblox`/`typeof` helpers exposed as `Flux.Compat`.

[Open Documentation](https://flux.kohl.gg/guide/tips/testing)
]]
export type Datatypes = {
	--[[
	`true` inside Roblox, `false` in standalone Luau.

	[Open Documentation](https://flux.kohl.gg/guide/tips/testing)
	]]
	read isRoblox: boolean,
	--[[
	Returns the Roblox type name of `value`, including for the stand-in datatypes used outside Roblox.

	[Open Documentation](https://flux.kohl.gg/guide/tips/testing)
	]]
	read typeof: (value: any) -> string,
	read Color3: typeof(Color3),
	read UDim: typeof(UDim),
	read UDim2: typeof(UDim2),
	read Vector2: typeof(Vector2),
	read Vector3: typeof(Vector3),
	read CFrame: typeof(CFrame),
	read Rect: typeof(Rect),
	read NumberRange: typeof(NumberRange),
	read Font: typeof(Font),
	read TweenInfo: typeof(TweenInfo),
	read Enum: typeof(Enum),
	read ColorSequence: typeof(ColorSequence),
	read ColorSequenceKeypoint: typeof(ColorSequenceKeypoint),
	read NumberSequence: typeof(NumberSequence),
	read NumberSequenceKeypoint: typeof(NumberSequenceKeypoint),
	read Content: typeof(Content),
}

--- @ignore
type Compat = Datatypes & {
	traceback: (any, number?) -> any,
	warn: (...any) -> (),
	setWarnHook: (((string) -> ())?) -> (),
	task: Task,
	getService: (string) -> any,
	requireRoblox: (string, number?) -> (),
	services: { [string]: any },
	Instance: any,
	Public: Datatypes,
}

const rawWarn: (...any) -> () = warn or print
local warnHook: ((message: string) -> ())? = nil

const function warn(...: any)
	const hook = warnHook
	if hook then
		const parts: any = table.pack(...)
		for i = 1, parts.n do
			parts[i] = tostring(parts[i])
		end
		hook(table.concat(parts, " ", 1, parts.n))
		return
	end
	rawWarn(...)
end

ClockModule._internal.setReport(warn)

const function buildHeadlessContent(): any
	const cst: any = if Enum ~= nil then (Enum :: any).ContentSourceType else nil
	const srcNone = if cst then cst.None else table.freeze({ Name = "None", Value = 0 })
	const srcUri = if cst then cst.Uri else table.freeze({ Name = "Uri", Value = 1 })
	const srcObject = if cst then cst.Object else table.freeze({ Name = "Object", Value = 2 })
	const contentMT = table.freeze({
		__type = "Content",
		__eq = function(a: any, b: any): boolean
			return type(a) == "table"
				and type(b) == "table"
				and a.SourceType == b.SourceType
				and a.Uri == b.Uri
				and a.Object == b.Object
		end,
		__tostring = function(s: any): string
			return if s.Uri ~= nil then s.Uri elseif s.Object ~= nil then tostring(s.Object) else ""
		end,
	})
	const function make(st: any, uri: string?, obj: any?): any
		return table.freeze(setmetatable({ SourceType = st, Uri = uri, Object = obj }, contentMT))
	end
	const empty = make(srcNone, nil, nil)
	return table.freeze({
		none = empty,
		fromUri = function(uri: string): any
			return if uri == "" then empty else make(srcUri, uri, nil)
		end,
		fromAssetId = function(id: number): any
			return make(srcUri, `rbxassetid://{id}`, nil)
		end,
		fromObject = function(obj: any): any
			return if obj == nil then empty else make(srcObject, nil, obj)
		end,
	})
end

const Compat: any = {
	--- @ignore
	isRoblox = IS_ROBLOX,
	--- @ignore
	warn = warn,
	--- @ignore
	typeof = typeof,
	--- @ignore
	Instance = if IS_ROBLOX then Instance else nil,
	--- @ignore
	traceback = function(err: any, level: number?): any
		return if type(err) == "string" then debug.traceback(err, level) else err
	end,
	--- @ignore
	setWarnHook = function(hook: ((message: string) -> ())?)
		warnHook = hook
	end,
	--- @ignore
	task = table.freeze({
		--- @ignore
		spawn = ClockModule._internal.spawn,
		defer = Clock.defer,
		delay = Clock.delay,
		wait = Clock.wait,
		cancel = Clock.cancel,
	}),
	--- @ignore
	Color3 = Color3,
	--- @ignore
	UDim = UDim,
	--- @ignore
	UDim2 = UDim2,
	--- @ignore
	Vector2 = Vector2,
	--- @ignore
	Vector3 = Vector3,
	--- @ignore
	CFrame = CFrame,
	--- @ignore
	Rect = Rect,
	--- @ignore
	NumberRange = NumberRange,
	--- @ignore
	Font = Font,
	--- @ignore
	TweenInfo = TweenInfo,
	--- @ignore
	Enum = Enum,
	--- @ignore
	ColorSequence = ColorSequence,
	--- @ignore
	ColorSequenceKeypoint = ColorSequenceKeypoint,
	--- @ignore
	NumberSequence = NumberSequence,
	--- @ignore
	NumberSequenceKeypoint = NumberSequenceKeypoint,
	--- @ignore
	Content = if (Content :: any) ~= nil then Content else buildHeadlessContent(),
	--- @ignore
	services = if IS_ROBLOX
		then setmetatable({}, {
			__index = function(self: { [string]: any }, name: string): any
				const ok, service = pcall(game.GetService, game, name)
				if ok and service ~= nil then
					self[name] = service
					return service
				end
				return nil
			end,
		})
		else {} :: { [string]: any },
}

const COMPAT_KEYS = {
	"isRoblox",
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
	"Content",
}
const COMPAT_WHITELIST: { [string]: boolean } = {}
for _, key in COMPAT_KEYS do
	COMPAT_WHITELIST[key] = true
end

--[[
Read-only cross-runtime datatypes and `isRoblox`/`typeof` helpers for downstream libraries and headless specs.

[Open Documentation](https://flux.kohl.gg/guide/tips/testing)
]]
Compat.Public = table.freeze(setmetatable(
	{},
	table.freeze({
		__index = function(_: any, key: any): any
			return if COMPAT_WHITELIST[key] then Compat[key] else nil
		end,
		__newindex = function(_: any, key: any)
			error(`Flux.Compat is read-only (attempted to assign key "{tostring(key)}")`, 2)
		end,
		__iter = function(): (any, any)
			local idx = 0
			return function(): (string?, any)
				idx += 1
				const key = COMPAT_KEYS[idx]
				return key, if key ~= nil then Compat[key] else nil
			end
		end,
	})
) :: any) :: Datatypes

--- @ignore
function Compat.getService(name: string): any
	return Compat.services[name]
end
--- @ignore
function Compat.requireRoblox(name: string, level: number?)
	if Compat.Instance == nil then
		error(`{name} requires a Roblox environment`, level or 3)
	end
end

if IS_ROBLOX then
	table.freeze(Compat)
end

return Compat :: Compat
