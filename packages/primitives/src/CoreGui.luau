--!strict
--!optimize 2
--[[
Shared refcounted owner for Roblox's CoreGui, topbar, chat, reset button, and touch controls. Snapshots the engine
state on the first request and restores it when the last holder releases. Off a client, counts still update without
calling core scripts.

```luau
const release = CoreGui.hide({ all = true, topbar = true, chat = true })
const hold = CoreGui.hide({ touchControls = true, when = modalOpen })
```

[Open Documentation](https://flux.kohl.gg/guide/packages/primitives)
]]

const Flux = require("./Flux")
const Testing = require("./Testing")

const Enum = Flux.Compat.Enum
const NATIVE_CLIENT = game ~= nil and game:GetService("RunService"):IsClient()

--[[
Elements requested to be hidden by `CoreGui.hide`.

[Open Documentation](https://flux.kohl.gg/api/CoreGui#request)
]]
export type Request = {
	-- Every `Enum.CoreGuiType` at once.
	all: boolean?,
	-- Named `Enum.CoreGuiType` entries to hide selectively.
	types: { Enum.CoreGuiType }?,
	-- The Roblox topbar.
	topbar: boolean?,
	-- The TextChatService chat window (`ChatWindowConfiguration.Enabled`) and input bar (`ChatInputBarConfiguration.Enabled`).
	chat: boolean?,
	-- Hides the reset button (`true` -> `SetCore("ResetButtonCallback", false)`), or binds a custom `BindableEvent` while
	-- held; releasing restores the callback configured via `CoreGui.setResetCallback` (default `true`).
	resetButton: (boolean | BindableEvent)?,
	-- Touch thumbstick and jump button (`GuiService.TouchControlsEnabled`).
	touchControls: boolean?,
	-- Optional reactive gate; acquires the hide lease while `true` and releases it while `false`.
	when: Flux.Reactive<boolean>?,
}

--[[
Immutable snapshot of CoreGui state exposed by `CoreGui.state`.

[Open Documentation](https://flux.kohl.gg/api/CoreGui#snapshot)
]]
export type Snapshot = {
	read types: { [Enum.CoreGuiType]: boolean },
	read topbar: boolean,
	read chat: boolean,
	read resetButton: boolean,
	read touchControls: boolean,
}

-- `Enum.CoreGuiType.All` is an AND mask over the others, not a type of its own, so it is never set or read.
const TYPES: { Enum.CoreGuiType } = (function(): { Enum.CoreGuiType }
	const enumType: any = if Enum ~= nil then Enum.CoreGuiType else nil
	if enumType == nil then
		return table.freeze({} :: { Enum.CoreGuiType })
	end
	const allItem = enumType.All
	const out: { Enum.CoreGuiType } = {}
	if type(enumType.GetEnumItems) == "function" then
		const ok, items = pcall(enumType.GetEnumItems, enumType)
		if ok and type(items) == "table" and #items > 0 then
			for _, item in items do
				if item ~= allItem then
					table.insert(out, item)
				end
			end
			if #out > 0 then
				return table.freeze(out)
			end
		end
	end
	for _, name in
		{
			"PlayerList",
			"Health",
			"Backpack",
			"Chat",
			"EmotesMenu",
			"SelfView",
			"Captures",
			"AvatarSwitcher",
			"ExperienceShop",
		}
	do
		const ok, item = pcall(function(): any
			return enumType[name]
		end)
		if ok and item ~= nil and item ~= allItem then
			table.insert(out, item :: Enum.CoreGuiType)
		end
	end
	return table.freeze(out)
end)()

-- SetCore can throw while the core scripts are still starting; a few frames is long enough for them to be ready.
const RETRIES = 30

const CoreGui = {}

const function nothingHidden(): Snapshot
	const types: { [Enum.CoreGuiType]: boolean } = {}
	return table.freeze({
		types = table.freeze(types),
		topbar = false,
		chat = false,
		resetButton = false,
		touchControls = false,
	})
end

const stateSignal = Flux.withOwner(nil, function(): Flux.State<Snapshot>
	return Flux.signal(nothingHidden())
end)
const hiddenSignal = Flux.withOwner(nil, function(): Flux.State<boolean>
	return Flux.signal(false)
end)

--[[
Reactive snapshot of what `CoreGui` is currently hiding (`true` means this coordinator is holding it hidden).

[Open Documentation](https://flux.kohl.gg/api/CoreGui#state)
]]
CoreGui.state = stateSignal :: Flux.Node<Snapshot>

--[[
Reactive boolean node that is `true` while any `CoreGui.hide` request is active.

[Open Documentation](https://flux.kohl.gg/api/CoreGui#hidden)
]]
CoreGui.hidden = hiddenSignal :: Flux.Node<boolean>

--- @ignore
type Held = {
	types: { [Enum.CoreGuiType]: number },
	topbar: number,
	chat: number,
	resetButton: number,
	touchControls: number,
}

local held: Held = { types = {}, topbar = 0, chat = 0, resetButton = 0, touchControls = 0 }
const customResetStack: { BindableEvent } = {}
local defaultResetCallback: boolean | BindableEvent = true
local saved: Snapshot? = nil
local savedChatWindow = true
local savedChatInputBar = true
local requests = 0
local generation = 0
local starterGuiOverride: any = nil
local guiServiceOverride: any = nil

const function isClientActive(): boolean
	return NATIVE_CLIENT or starterGuiOverride ~= nil or guiServiceOverride ~= nil
end

const function services(): (StarterGui, GuiService)
	const sg = if starterGuiOverride ~= nil
		then starterGuiOverride
		elseif game ~= nil then game:GetService("StarterGui")
		else nil
	const gs = if guiServiceOverride ~= nil
		then guiServiceOverride
		elseif game ~= nil then game:GetService("GuiService")
		else nil
	return sg :: StarterGui, gs :: GuiService
end

--[[
	Every write into the core scripts goes through here. One refused while they start is retried on later frames in its
	own thread (callers may not yield); a newer write to the same `key` supersedes a pending retry.
]]
const pending: { [any]: () -> () } = {}

const function attempt(key: any, call: () -> ())
	if not isClientActive() then
		return
	end
	pending[key] = call
	if pcall(call) then
		pending[key] = nil
		return
	end
	const taskLib: any = task
	if taskLib == nil then
		return
	end
	taskLib.spawn(function()
		for _ = 2, RETRIES do
			-- real time: retries until the engine's CoreGui accepts the call.
			taskLib.wait()
			if pending[key] ~= call then
				return
			end
			if pcall(call) then
				break
			end
		end
		if pending[key] == call then
			pending[key] = nil
		end
	end)
end

-- A core value through `GetCore`, or `fallback` while the core scripts can't answer or would yield.
const function readCore(name: string, fallback: boolean): boolean
	const StarterGui = services()
	const co = coroutine.create(function(): any
		return StarterGui:GetCore(name)
	end)
	const ok, value = coroutine.resume(co)
	if not ok then
		return fallback
	end
	if coroutine.status(co) == "suspended" then
		const taskLib: any = task
		if taskLib ~= nil and taskLib.cancel ~= nil then
			const _ok = pcall(taskLib.cancel, co)
		end
		if coroutine.status(co) == "suspended" then
			const _ok = pcall(coroutine.close, co)
		end
		return fallback
	end
	return if type(value) == "boolean" then value else fallback
end

-- Whether the touch controls are on (`GuiService.TouchControlsEnabled`), or on where it can't be read.
const function readTouchControls(): boolean
	const _, GuiService = services()
	const ok, value = pcall(function(): any
		return GuiService.TouchControlsEnabled
	end)
	return if ok and type(value) == "boolean" then value else true
end

const function readTextChatConfigs(): (ChatWindowConfiguration?, ChatInputBarConfiguration?)
	if game == nil then
		return nil, nil
	end
	const okService, textChatService = pcall(game.GetService :: any, game, "TextChatService")
	if not okService or textChatService == nil then
		return nil, nil
	end
	const okWin, win = pcall(textChatService.FindFirstChildOfClass, textChatService, "ChatWindowConfiguration")
	const okBar, bar = pcall(textChatService.FindFirstChildOfClass, textChatService, "ChatInputBarConfiguration")
	return if okWin then win :: ChatWindowConfiguration? else nil,
		if okBar then bar :: ChatInputBarConfiguration? else nil
end

const function readConfigEnabled(config: Instance?, fallback: boolean): boolean
	if config == nil then
		return fallback
	end
	const ok, value = pcall(function(): any
		return (config :: any).Enabled
	end)
	return if ok and type(value) == "boolean" then value else fallback
end

const function readTextChatState(): (boolean, boolean, boolean)
	const win, bar = readTextChatConfigs()
	if win == nil and bar == nil then
		return true, true, true
	end
	const winEnabled = readConfigEnabled(win, true)
	const barEnabled = readConfigEnabled(bar, true)
	const anyEnabled = (win ~= nil and winEnabled) or (bar ~= nil and barEnabled)
	return anyEnabled, winEnabled, barEnabled
end

--[[
	What the game (and the player) have showing, so a player who closed their chat keeps it closed after a release.
	The reset button has no getter, so it uses `defaultResetCallback ~= false`.
]]
const function readSnapshot(): (Snapshot, boolean, boolean)
	const types: { [Enum.CoreGuiType]: boolean } = {}
	-- GetCore yields forever on a server, even in a pcall.
	if not isClientActive() then
		for _, kind in TYPES do
			types[kind] = true
		end
		return table.freeze({
			types = table.freeze(types),
			topbar = true,
			chat = true,
			resetButton = defaultResetCallback ~= false,
			touchControls = true,
		}),
			true,
			true
	end
	const StarterGui = services()
	for _, kind in TYPES do
		const ok, enabled = pcall(function(): boolean
			return StarterGui:GetCoreGuiEnabled(kind)
		end)
		types[kind] = if ok then enabled else true
	end
	const chatEnabled, chatWindowEnabled, chatInputBarEnabled = readTextChatState()
	return table.freeze({
		types = table.freeze(types),
		topbar = readCore("TopbarEnabled", true),
		chat = chatEnabled,
		resetButton = defaultResetCallback ~= false,
		touchControls = readTouchControls(),
	}),
		chatWindowEnabled,
		chatInputBarEnabled
end

-- What was last written to the engine, so a change to one part doesn't write the others again. Nil until something is written.
--- @ignore
type Applied = {
	types: { [Enum.CoreGuiType]: boolean },
	topbar: boolean?,
	chat: boolean?,
	resetTarget: (boolean | BindableEvent)?,
	touchControls: boolean?,
}
local applied: Applied = { types = {} }

const function desiredResetTarget(snapshot: Snapshot): boolean | BindableEvent
	if held.resetButton > 0 then
		return false
	end
	const topCustom = customResetStack[#customResetStack]
	if topCustom ~= nil then
		return topCustom
	end
	return if snapshot.resetButton then defaultResetCallback else false
end

const function apply()
	local StarterGui: StarterGui = nil :: any
	local GuiService: GuiService = nil :: any
	if isClientActive() then
		StarterGui, GuiService = services()
	end
	const snapshot = saved
	if snapshot == nil then
		return
	end
	const shown: { [Enum.CoreGuiType]: boolean } = {}
	for _, kind in TYPES do
		const hiding = (held.types[kind] or 0) > 0
		shown[kind] = snapshot.types[kind] and not hiding
		const target = shown[kind]
		local before = applied.types[kind]
		if before == nil then
			before = snapshot.types[kind]
		end
		if target ~= before then
			attempt(kind, function()
				StarterGui:SetCoreGuiEnabled(kind, target)
			end)
		end
		applied.types[kind] = target
	end
	const topbar = snapshot.topbar and held.topbar == 0
	if topbar ~= (if applied.topbar == nil then snapshot.topbar else applied.topbar) then
		attempt("TopbarEnabled", function()
			StarterGui:SetCore("TopbarEnabled", topbar)
		end)
	end
	applied.topbar = topbar
	const chat = snapshot.chat and held.chat == 0
	if chat ~= (if applied.chat == nil then snapshot.chat else applied.chat) then
		const targetWin = if chat then savedChatWindow else false
		const targetBar = if chat then savedChatInputBar else false
		if isClientActive() then
			const currentApplied = applied
			local call: () -> ()
			call = function()
				if saved ~= snapshot or pending["TextChatService"] ~= call then
					return
				end
				const win, bar = readTextChatConfigs()
				if win == nil and bar == nil then
					error("TextChatService configs unavailable")
				end
				if saved ~= snapshot or pending["TextChatService"] ~= call then
					return
				end
				if win ~= nil then
					win.Enabled = targetWin
				end
				if bar ~= nil then
					bar.Enabled = targetBar
				end
				if applied == currentApplied then
					currentApplied.chat = chat
				end
			end
			attempt("TextChatService", call)
		else
			applied.chat = chat
		end
	else
		pending["TextChatService"] = nil
	end
	const resetTarget = desiredResetTarget(snapshot)
	const initialResetTarget: boolean | BindableEvent = if snapshot.resetButton then defaultResetCallback else false
	const prevResetTarget = if applied.resetTarget == nil then initialResetTarget else applied.resetTarget
	if resetTarget ~= prevResetTarget then
		attempt("ResetButtonCallback", function()
			StarterGui:SetCore("ResetButtonCallback", resetTarget)
		end)
	end
	applied.resetTarget = resetTarget
	const touch = snapshot.touchControls and held.touchControls == 0
	if touch ~= (if applied.touchControls == nil then snapshot.touchControls else applied.touchControls) then
		attempt("TouchControlsEnabled", function()
			GuiService.TouchControlsEnabled = touch
		end)
	end
	applied.touchControls = touch

	if requests == 0 then
		stateSignal:set(nothingHidden())
	else
		const hiddenTypes: { [Enum.CoreGuiType]: boolean } = {}
		for _, kind in TYPES do
			hiddenTypes[kind] = snapshot.types[kind] and not shown[kind]
		end
		stateSignal:set(table.freeze({
			types = table.freeze(hiddenTypes),
			topbar = snapshot.topbar and not topbar,
			chat = snapshot.chat and not chat,
			resetButton = snapshot.resetButton and held.resetButton > 0,
			touchControls = snapshot.touchControls and not touch,
		}))
	end
	hiddenSignal:set(requests > 0)
end

-- Writes the counts out after a release. Once nothing is held the snapshot is dropped, so the next request takes a
-- fresh one.
const function afterRelease()
	apply()
	if requests == 0 then
		saved = nil
		savedChatWindow = true
		savedChatInputBar = true
		applied = { types = {} }
	end
end

const function isCustomBindable(value: any): boolean
	return value ~= nil and type(value) ~= "boolean"
end

const function count(request: Request, by: number)
	if request.all then
		for _, kind in TYPES do
			held.types[kind] = (held.types[kind] or 0) + by
		end
	elseif request.types then
		for _, kind in request.types do
			if Enum ~= nil and kind == Enum.CoreGuiType.All then
				for _, each in TYPES do
					held.types[each] = (held.types[each] or 0) + by
				end
			else
				held.types[kind] = (held.types[kind] or 0) + by
			end
		end
	end
	if request.topbar then
		held.topbar += by
	end
	if request.chat then
		held.chat += by
	end
	if request.resetButton == true then
		held.resetButton += by
	elseif isCustomBindable(request.resetButton) then
		const ev = request.resetButton :: BindableEvent
		if by > 0 then
			table.insert(customResetStack, ev)
		else
			for i = #customResetStack, 1, -1 do
				if customResetStack[i] == ev then
					table.remove(customResetStack, i)
					break
				end
			end
		end
	end
	if request.touchControls then
		held.touchControls += by
	end
end

const function cloneRequest(request: Request): Request
	const rb = request.resetButton
	return {
		all = request.all == true,
		types = if request.types ~= nil then table.clone(request.types) else nil,
		topbar = request.topbar == true,
		chat = request.chat == true,
		resetButton = if isCustomBindable(rb) then rb else (rb == true),
		touchControls = request.touchControls == true,
	}
end

const function acquireImmediate(snapshot: Request): () -> ()
	if requests == 0 then
		saved, savedChatWindow, savedChatInputBar = readSnapshot()
	end
	requests += 1
	count(snapshot, 1)
	apply()

	local released = false
	const gen = generation
	return function()
		if released or gen ~= generation then
			return
		end
		released = true
		requests -= 1
		count(snapshot, -1)
		afterRelease()
	end
end

--[[
Configures the baseline `ResetButtonCallback` value (`true`, `false`, or a custom `BindableEvent`) restored when all
`CoreGui.hide` `resetButton` holds release. Also applies immediately when no `resetButton` hold is active.

[Open Documentation](https://flux.kohl.gg/api/CoreGui#setresetcallback)
]]
function CoreGui.setResetCallback(callback: (boolean | BindableEvent)?)
	const resolved: boolean | BindableEvent = if callback == nil then true else callback
	defaultResetCallback = resolved
	if requests > 0 then
		if saved ~= nil and held.resetButton == 0 and #customResetStack == 0 then
			saved = table.freeze({
				types = saved.types,
				topbar = saved.topbar,
				chat = saved.chat,
				resetButton = resolved ~= false,
				touchControls = saved.touchControls,
			})
		end
		apply()
	elseif isClientActive() then
		const StarterGui = services()
		attempt("ResetButtonCallback", function()
			StarterGui:SetCore("ResetButtonCallback", resolved)
		end)
	end
end

--[[
Hides the elements named in `request` (optionally gated by `request.when`) and returns an idempotent `release` callback.
The engine's original state is snapshotted on the first request and restored once the last request releases. A request
also releases when the active scope is destroyed.

[Open Documentation](https://flux.kohl.gg/api/CoreGui#hide)
]]
function CoreGui.hide(request: Request): () -> ()
	const snapshot = cloneRequest(request)
	const gate = request.when
	if gate == nil then
		const release = acquireImmediate(snapshot)
		if Flux.getOwner() then
			Flux.cleanup(release)
		end
		return release
	end
	local activeRelease: (() -> ())? = nil
	local stopped = false
	const function dropActive()
		const rel = activeRelease
		activeRelease = nil
		if rel ~= nil then
			rel()
		end
	end
	const watch = Flux.withOwner(nil, function(): Flux.Node<nil>
		return Flux.effect(function()
			if stopped then
				return
			end
			if Flux.read(gate) == true then
				if activeRelease == nil then
					activeRelease = Flux.untrack(function(): () -> ()
						return acquireImmediate(snapshot)
					end)
				end
			elseif activeRelease ~= nil then
				Flux.untrack(dropActive)
			end
		end)
	end)
	const function stop()
		if stopped then
			return
		end
		stopped = true
		watch:Destroy()
		dropActive()
	end
	if Flux.getOwner() then
		Flux.cleanup(stop)
	end
	return stop
end

--[[
Drops all active requests and restores the snapshotted CoreGui state immediately.

[Open Documentation](https://flux.kohl.gg/api/CoreGui#releaseall)
]]
function CoreGui.releaseAll()
	generation += 1
	table.clear(pending)
	table.clear(customResetStack)
	if requests == 0 then
		return
	end
	requests = 0
	held = { types = {}, topbar = 0, chat = 0, resetButton = 0, touchControls = 0 }
	afterRelease()
end

--[[
Re-reads the engine's current CoreGui state for any unheld elements while preserving active holds, so later
releases restore external changes.

[Open Documentation](https://flux.kohl.gg/api/CoreGui#resync)
]]
function CoreGui.resync()
	if requests == 0 then
		return
	end
	-- What the game wants is what is showing, plus whatever this owner is holding down.
	const current, currentChatWindow, currentChatInputBar = readSnapshot()
	const wanted: { [Enum.CoreGuiType]: boolean } = {}
	const previous = saved
	for _, kind in TYPES do
		if (held.types[kind] or 0) > 0 then
			wanted[kind] = if previous then previous.types[kind] else true
		else
			wanted[kind] = current.types[kind]
		end
	end
	if held.chat == 0 then
		savedChatWindow = currentChatWindow
		savedChatInputBar = currentChatInputBar
	end
	saved = table.freeze({
		types = table.freeze(wanted),
		topbar = if held.topbar > 0 then (if previous then previous.topbar else true) else current.topbar,
		chat = if held.chat > 0 then (if previous then previous.chat else true) else current.chat,
		resetButton = if held.resetButton > 0
			then (if previous then previous.resetButton else true)
			else current.resetButton,
		touchControls = if held.touchControls > 0
			then (if previous then previous.touchControls else true)
			else current.touchControls,
	})
	apply()
end

const function resetForTest()
	defaultResetCallback = true
	CoreGui.releaseAll()
	starterGuiOverride = nil
	guiServiceOverride = nil
end

Testing.register("CoreGui", {
	types = TYPES,
	setServices = function(sg: any, gs: any)
		starterGuiOverride = sg
		guiServiceOverride = gs
	end,
	pendingCall = function(key: any): (() -> ())?
		return pending[key]
	end,
	reset = resetForTest,
})

return table.freeze(CoreGui)
