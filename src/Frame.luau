--!strict
--!optimize 2
--[[ @ignore
Frame scheduler wiring connecting `RunService` (`PreRender` on client, `Heartbeat` on server), `Clock` manual-mode
hooks, and lazy wakeups for `Graph`, `Motion`, and `Sync`.

Ordering note: on a live Roblox client `PreRender` fires before `PostSimulation`/`Heartbeat`, whereas on a live Roblox
server `Heartbeat` fires after `PostSimulation`. In manual `Clock.step` mode, `Clock` runs the Flux frame step right
after `PreRender`/`RenderStepped` and before `PostSimulation`/`Heartbeat` (matching client frame ordering).
]]

const ClockModule = require("./Clock")
const Compat = require("./Compat")
const Graph = require("./Graph")
const MotionModule = require("./Motion")
const Sync = require("./Sync")

const isManual, stepMotion = ClockModule.Clock.isManual, MotionModule.Motion.step
const hasActiveMotion, flushGraph = MotionModule._internal.hasActive, Graph._internal.flushFrame
const syncStep, hasPendingSync, hasPendingGraph =
	Sync._internal.flushAll, Sync._internal.hasPending, Graph._internal.hasPending

const IDLE_GRACE = 4
const runService: any = if Compat.isRoblox then Compat.getService("RunService") else nil
local frameSignal: any = if runService ~= nil
	then (if runService:IsClient() then runService.PreRender else runService.Heartbeat)
	else nil
local frameConnection: RBXScriptConnection?, initialized, idleFrames = nil, false, 0
local wakeFrame: () -> ()

const function hasPending(): boolean
	return hasActiveMotion() or hasPendingGraph() or hasPendingSync()
end
const function stepFrame(dt: number)
	if hasActiveMotion() then
		stepMotion(dt)
	end
	flushGraph()
	if hasPendingSync() then
		syncStep()
	end
end
const function disconnectFrame()
	idleFrames = 0
	if frameConnection ~= nil then
		frameConnection:Disconnect()
		frameConnection = nil
	end
end
const function armWake(enabled: boolean)
	const h: (() -> ())? = if enabled then wakeFrame else nil
	Graph._internal.setWake(h)
	MotionModule._internal.setWake(h)
	Sync._internal.setWake(h)
end

const function onFrame(dt: number)
	if isManual() then
		disconnectFrame()
		return
	end
	const m, g, s = hasActiveMotion(), hasPendingGraph(), hasPendingSync()
	if m or g or s then
		if m then
			stepMotion(dt)
		end
		if m or g then
			flushGraph()
		end
		if s or hasPendingSync() then
			syncStep()
		end
		if isManual() then
			disconnectFrame()
			return
		end
		idleFrames = 0
	else
		idleFrames += 1
		if idleFrames >= IDLE_GRACE then
			disconnectFrame()
			armWake(true)
		end
	end
end
function wakeFrame()
	if frameConnection == nil and frameSignal ~= nil and not isManual() then
		idleFrames = 0
		armWake(false)
		frameConnection = frameSignal:Connect(onFrame)
	end
end
const function syncScheduler()
	if frameSignal == nil or isManual() then
		disconnectFrame()
		armWake(false)
	elseif hasPending() then
		wakeFrame()
	elseif frameConnection == nil then
		armWake(true)
	end
end
const function init()
	if not initialized then
		initialized = true
		ClockModule._internal.setManualHook(syncScheduler)
		syncScheduler()
		ClockModule._internal.setFrame(stepFrame)
	end
end
const function bindFrameSignal(sig: any)
	disconnectFrame()
	armWake(false)
	frameSignal = sig
	syncScheduler()
end

return table.freeze({
	--- @ignore
	init = init,
	--- @ignore
	_internal = table.freeze({
		setSignal = bindFrameSignal,
		isConnected = function(): boolean
			return frameConnection ~= nil
		end,
	}),
})
