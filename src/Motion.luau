--!strict
--!optimize 2
--[[
Spring and tween animations (`spring`, `tween`) stepped once per frame.

```luau
const width = Flux.spring(function() return if open() then 300 else 0 end)
```

[Open Documentation](https://flux.kohl.gg/guide/motion/spring)
]]

const ClockModule, ColorModule, Compat, Flags, Graph, Responsive =
	require("./Clock"),
	require("./Color"),
	require("./Compat"),
	require("./Flags"),
	require("./Graph"),
	require("./Responsive").Responsive
const Enum, typeof, warn = Compat.Enum, Compat.typeof, Compat.warn
const rgbToOklab, Oklab_toRGB, isHDRColor3 =
	ColorModule._internal.rgbToOklab, ColorModule._internal.Oklab_toRGB, ColorModule._internal.isHDRColor3
const clock, effect, isNode, isTracking, raw, read, untrack, gi =
	ClockModule.Clock.now,
	Graph.effect,
	Graph.isNode,
	Graph.isTracking,
	Graph.raw,
	Graph.read,
	Graph.untrack,
	Graph._internal
const isolate, isDynamic, resolveGetter, graphRegister, rawOwner, commitInstClean, SignalMT: any =
	gi.isolate, gi.isDynamic, gi.resolveGetter, gi.register, gi.rawOwner, gi.commitInstClean, gi.SignalMT
const setNode = gi.rawSet

--- @ignore
type Reactive<T> = Graph.Reactive<T>
--- @ignore
type Unwrap<T> = Graph.Unwrap<T>
--- @ignore
type NodeSelf = { read __fluxNode: true }
--- @ignore
type SpringSelf<T> = { read __fluxSpring: true, read __fluxProp: T }
--- @ignore
type TweenSelf<T> = { read __fluxTween: true, read __fluxProp: T }
--- @ignore
type NodeLike<T> = { read __fluxNode: true, read __fluxProp: T }
--[[
Reactive spring animation node created by `Flux.spring`.

[Open Documentation](https://flux.kohl.gg/guide/motion/spring)
]]
export type Spring<T> = setmetatable<
	{
		--[[
	Reads the spring's current animated value without subscribing the caller.

	[Open Documentation](https://flux.kohl.gg/guide/concepts/signals#reading-a-signal)
	]]
		read peek: (self: NodeSelf) -> T,
		--[[
	Reads the spring's current animated value (`spring()` does the same) and subscribes the running reaction.

	[Open Documentation](https://flux.kohl.gg/guide/concepts/signals#reading-a-signal)
	]]
		read get: (self: NodeSelf) -> T,
		--[[
	Retargets the spring toward `value` from its current position.

	[Open Documentation](https://flux.kohl.gg/guide/motion/spring#reactive-targets)
	]]
		read set: (self: SpringSelf<T>, value: T | NodeLike<T>, force: boolean?) -> T,
		--[[
	Retargets the spring relative to its current target by calling `fn(target)` untracked. When `fn` is omitted, notifies
	dependents of the current value.

	[Open Documentation](https://flux.kohl.gg/guide/concepts/signals#transforming-or-forcing-an-update)
	]]
		read update: (self: SpringSelf<T>, fn: ((current: T) -> T | NodeLike<T>)?) -> Spring<T>,
		--[[
	Stops the spring and destroys the underlying reactive node.

	[Open Documentation](https://flux.kohl.gg/guide/motion/spring#lifecycle)
	]]
		read Destroy: (self: NodeSelf) -> (),
		--[[
	Registers `fn` to run with the spring's last value when destroyed.

	[Open Documentation](https://flux.kohl.gg/guide/motion/spring#lifecycle)
	]]
		read onDestroy: (self: NodeSelf, fn: (oldValue: T) -> ()) -> (),
		--[[
	Adds `delta` (per second) to the spring's current velocity without changing its target. Ignored while reduced motion
	is active.

	[Open Documentation](https://flux.kohl.gg/guide/motion/spring#velocity-control-impulse-set-velocity)
	]]
		read impulse: (self: SpringSelf<T>, delta: T | NodeLike<T>) -> (),
		--[[
	Replaces the spring's velocity (per second) without changing its target. Ignored while reduced motion is active.

	[Open Documentation](https://flux.kohl.gg/guide/motion/spring#velocity-control-impulse-set-velocity)
	]]
		read setVelocity: (self: SpringSelf<T>, velocity: T | NodeLike<T>) -> (),
		--[[
	Sets the spring's current animated value immediately without altering its target or velocity. Ignored while reduced
	motion is active.

	[Open Documentation](https://flux.kohl.gg/guide/motion/spring#snap)
	]]
		read setCurrent: (self: SpringSelf<T>, value: T | NodeLike<T>) -> (),
		--[[
	Jumps both the target and current value to `value` (or the current target when omitted) and zeroes velocity.

	[Open Documentation](https://flux.kohl.gg/guide/motion/spring#snap)
	]]
		read snap: (self: SpringSelf<T>, value: (T | NodeLike<T>)?) -> Spring<T>,
		--- @ignore
		read __fluxNode: true,
		--- @ignore
		read __fluxSpring: true,
		--- @ignore
		read __fluxProp: T,
		--- @ignore
		read __fluxWrite: nil,
	},
	Graph.Operators<T>
>

--[[
Reactive tween animation node created by `Flux.tween`.

[Open Documentation](https://flux.kohl.gg/guide/motion/tween)
]]
export type Tween<T> = setmetatable<
	{
		--[[
	Reads the tween's current animated value without subscribing the caller.

	[Open Documentation](https://flux.kohl.gg/guide/concepts/signals#reading-a-signal)
	]]
		read peek: (self: NodeSelf) -> T,
		--[[
	Reads the tween's current animated value (`tween()` does the same) and subscribes the running reaction.

	[Open Documentation](https://flux.kohl.gg/guide/concepts/signals#reading-a-signal)
	]]
		read get: (self: NodeSelf) -> T,
		--[[
	Retargets the tween toward `value` from its current position.

	[Open Documentation](https://flux.kohl.gg/guide/motion/tween#reactive-targets)
	]]
		read set: (self: TweenSelf<T>, value: T | NodeLike<T>, force: boolean?) -> T,
		--[[
	Retargets the tween relative to its current target by calling `fn(target)` untracked. When `fn` is omitted, notifies
	dependents of the current value.

	[Open Documentation](https://flux.kohl.gg/guide/concepts/signals#transforming-or-forcing-an-update)
	]]
		read update: (self: TweenSelf<T>, fn: ((current: T) -> T | NodeLike<T>)?) -> Tween<T>,
		--[[
	Stops the tween and destroys the underlying reactive node.

	[Open Documentation](https://flux.kohl.gg/guide/motion/tween#lifecycle)
	]]
		read Destroy: (self: NodeSelf) -> (),
		--[[
	Registers `fn` to run with the tween's last value when destroyed.

	[Open Documentation](https://flux.kohl.gg/guide/motion/tween#lifecycle)
	]]
		read onDestroy: (self: NodeSelf, fn: (oldValue: T) -> ()) -> (),
		--[[
	Jumps both the target and current value to `value` (or the current target when omitted) and stops the tween.

	[Open Documentation](https://flux.kohl.gg/guide/motion/tween#snap)
	]]
		read snap: (self: TweenSelf<T>, value: (T | NodeLike<T>)?) -> Tween<T>,
		--- @ignore
		read __fluxNode: true,
		--- @ignore
		read __fluxTween: true,
		--- @ignore
		read __fluxProp: T,
		--- @ignore
		read __fluxWrite: nil,
	},
	Graph.Operators<T>
>

--- @ignore
type EasingStyleName =
	"Linear"
	| "Sine"
	| "Quad"
	| "Cubic"
	| "Quart"
	| "Quint"
	| "Exponential"
	| "Circular"
	| "Back"
	| "Bounce"
	| "Elastic"
--[[
Table configuration accepted by `Flux.tween` in place of a Roblox `TweenInfo` (also works outside Roblox).
Non-finite (`math.huge` or `NaN`) and negative `DelayTime` values are sanitized to `0`.

[Open Documentation](https://flux.kohl.gg/guide/motion/tween#reactive-tweeninfo)
]]
export type TweenConfig = {
	-- Seconds per run. Defaults to 0.3, also for NaN and infinity. Negative values count as 0.
	read Time: number?,
	-- Defaults to "Cubic".
	read EasingStyle: (EasingStyleName | Enum.EasingStyle)?,
	-- Defaults to "InOut".
	read EasingDirection: ("In" | "Out" | "InOut" | Enum.EasingDirection)?,
	-- Extra runs after the first. -1 repeats forever.
	read RepeatCount: number?,
	-- Plays each run back to the start value. Under reduced motion the tween stays at its start value.
	read Reverses: boolean?,
	-- Seconds to wait before starting.
	read DelayTime: number?,
	-- Overrides `Flux.Flags.reducedMotion` for this tween.
	read reducedMotion: boolean?,
}
--- @ignore
type Curve = (alpha: number) -> number
--- @ignore
type Motion = {
	type: number,
	kind: number,
	count: number,
	node: any,
	typeString: string,
	unpack: (t: { number }, m: Motion?) -> any,
	target: { number },
	value: { number },
	reducedMotion: boolean?,
	lastGoal: any,
	-- Color3 only: whether the current, target, and start values leave the display range.
	hdr: boolean?,
	targetHdr: boolean?,
	startHdr: boolean?,
	-- Last published components, so an unchanged value isn't published again.
	q1: number?,
	q2: number?,
	q3: number?,
	q4: number?,
}
--- @ignore
type EngineSpring = Motion & { vel: { number }, frequency: number, damping: number }
--- @ignore
type NormalizedInfo = {
	read Time: number,
	read EasingStyle: any,
	read EasingDirection: any,
	read RepeatCount: number,
	read Reverses: boolean,
	read DelayTime: number,
	read reducedMotion: boolean?,
}
--- @ignore
type EngineTween = Motion & {
	start: { number },
	info: NormalizedInfo,
	ease: Curve,
	elapsed: number,
	repeatsLeft: number,
	reversing: boolean,
}
--- @ignore
type PendingSpec = {
	kind: number,
	frequency: Reactive<number>?,
	damping: Reactive<number>?,
	initialVelocity: unknown,
	reducedMotion: boolean?,
	tweenInfo: Reactive<TweenInfo | TweenConfig>?,
	-- Set by `:setCurrent` before the first animatable value arrives.
	current: any,
}

const round, math_max, math_abs, math_clamp, sin, cos, sqrt, exp, pi =
	math.round, math.max, math.abs, math.clamp, math.sin, math.cos, math.sqrt, math.exp, math.pi
const UDim_new: any, UDim2_new: any, Vector2_new: any, Vector3_new: any =
	if Compat.UDim then Compat.UDim.new else nil,
	if Compat.UDim2 then Compat.UDim2.new else nil,
	if Compat.Vector2 then Compat.Vector2.new else nil,
	if Compat.Vector3 then Compat.Vector3.new else nil
const KIND_OTHER, KIND_NUMBER, KIND_UDIM2, KIND_COLOR3, KIND_VECTOR, KIND_VECTOR2, KIND_VECTOR3, KIND_UDIM, KIND_CFRAME =
	0, 1, 2, 3, 4, 5, 6, 7, 8
const TYPE_KIND: { [string]: number } =
	{ number = 1, UDim2 = 2, Color3 = 3, vector = 4, Vector2 = 5, Vector3 = 6, UDim = 7, CFrame = 8 }
const seqScratch: { any } = {}
const function alignQuat(ref: { number }, arr: { number })
	if ref[4] * arr[4] + ref[5] * arr[5] + ref[6] * arr[6] + ref[7] * arr[7] < 0 then
		arr[4], arr[5], arr[6], arr[7] = -arr[4], -arr[5], -arr[6], -arr[7]
	end
end
-- Writes the rate of change of the quaternion `q` while it turns by half the angular velocity `h`.
const function packSpin(t: { number }, hx: number, hy: number, hz: number, q: { number })
	const qx, qy, qz, qw = q[4], q[5], q[6], q[7]
	t[4], t[5], t[6], t[7] =
		hx * qw + hy * qz - hz * qy,
		-hx * qz + hy * qw + hz * qx,
		hx * qy - hy * qx + hz * qw,
		-hx * qx - hy * qy - hz * qz
end
const function packCFrameVelocity(t: { number }, v: CFrame, cur: { number })
	table.clear(t)
	const axis, angle = v:ToAxisAngle()
	const half = if angle < 1e-6 then 0 else 0.5 * angle
	t[1], t[2], t[3] = v.X, v.Y, v.Z
	packSpin(t, axis.X * half, axis.Y * half, axis.Z * half, cur)
end
-- Keeps the same turning speed when a rotation jumps from `from` to `to`.
const function moveSpin(vel: { number }, from: { number }, to: { number })
	const x, y, z, w, vx, vy, vz, vw = from[4], from[5], from[6], from[7], vel[4], vel[5], vel[6], vel[7]
	const size = x * x + y * y + z * z + w * w
	if size > 0 then
		packSpin(
			vel,
			(vx * w - vw * x - vy * z + vz * y) / size,
			(vy * w - vw * y + vx * z - vz * x) / size,
			(vz * w - vw * z - vx * y + vy * x) / size,
			to
		)
	end
end
const function unpackSeq(t: { number }, stride: number, isColor: boolean): any
	const n = #t // stride
	table.clear(seqScratch)
	local prev = 0
	for i = 1, n do
		const b = (i - 1) * stride
		prev = if i == 1 then 0 elseif i == n then 1 else math_clamp(t[b + 1], prev, 1)
		seqScratch[i] = if isColor
			then (Compat.ColorSequenceKeypoint :: any).new(prev, Oklab_toRGB(t[b + 2], t[b + 3], t[b + 4], true))
			else (Compat.NumberSequenceKeypoint :: any).new(prev, t[b + 2], math_max(t[b + 3], 0))
	end
	const res = if isColor
		then (Compat.ColorSequence :: any).new(seqScratch)
		else (Compat.NumberSequence :: any).new(seqScratch)
	table.clear(seqScratch)
	return res
end
const function pack(t: { number }, v: any, ts: string): { number }
	table.clear(t)
	if ts == "number" then
		t[1] = v
	elseif ts == "UDim2" then
		t[1], t[2], t[3], t[4] = v.X.Scale, v.X.Offset, v.Y.Scale, v.Y.Offset
	elseif ts == "Color3" then
		t[1], t[2], t[3] = rgbToOklab(v)
	elseif ts == "Vector2" then
		t[1], t[2] = v.X, v.Y
	elseif ts == "Vector3" then
		t[1], t[2], t[3] = v.X, v.Y, v.Z
	elseif ts == "vector" then
		t[1], t[2], t[3] = v.x, v.y, v.z
	elseif ts == "UDim" then
		t[1], t[2] = v.Scale, v.Offset
	elseif ts == "CFrame" then
		const axis, angle = v:ToAxisAngle()
		const s = if angle < 1e-6 then 0 else sin(angle * 0.5)
		t[1], t[2], t[3], t[4], t[5], t[6], t[7] =
			v.X, v.Y, v.Z, axis.X * s, axis.Y * s, axis.Z * s, if angle < 1e-6 then 1 else cos(angle * 0.5)
	elseif ts == "Rect" then
		t[1], t[2], t[3], t[4] = v.Min.X, v.Min.Y, v.Max.X, v.Max.Y
	elseif ts == "NumberRange" then
		t[1], t[2] = v.Min, v.Max
	elseif ts == "ColorSequence" then
		for i, k in v.Keypoints do
			const b = (i - 1) * 4
			t[b + 1], t[b + 2], t[b + 3], t[b + 4] = k.Time, rgbToOklab(k.Value)
		end
	elseif ts == "ColorSequenceKeypoint" then
		t[1], t[2], t[3], t[4] = v.Time, rgbToOklab(v.Value)
	elseif ts == "NumberSequence" then
		for i, k in v.Keypoints do
			const b = (i - 1) * 3
			t[b + 1], t[b + 2], t[b + 3] = k.Time, k.Value, k.Envelope
		end
	elseif ts == "NumberSequenceKeypoint" then
		t[1], t[2], t[3] = v.Time, v.Value, v.Envelope
	end
	return t
end
const function unpackTyped(ts: string, t: { number }, m: Motion?): any
	if ts == "number" then
		return t[1]
	elseif ts == "UDim2" then
		return UDim2_new(t[1], round(t[2]), t[3], round(t[4]))
	elseif ts == "Color3" then
		return Oklab_toRGB(t[1], t[2], t[3], not (m ~= nil and m.hdr == true))
	elseif ts == "Vector2" then
		return Vector2_new(t[1], t[2])
	elseif ts == "Vector3" then
		return Vector3_new(t[1], t[2], t[3])
	elseif ts == "vector" then
		return vector.create(t[1], t[2], t[3])
	elseif ts == "UDim" then
		return UDim_new(t[1], round(t[2]))
	elseif ts == "CFrame" then
		const qx, qy, qz, qw = t[4], t[5], t[6], t[7]
		const len, cfNew: any = sqrt(qx * qx + qy * qy + qz * qz + qw * qw), (Compat.CFrame :: any).new
		return if len < 1e-6
			then cfNew(t[1], t[2], t[3])
			else cfNew(t[1], t[2], t[3], qx / len, qy / len, qz / len, qw / len)
	elseif ts == "Rect" then
		return (Compat.Rect :: any).new(t[1], t[2], t[3], t[4])
	elseif ts == "NumberRange" then
		return (Compat.NumberRange :: any).new(t[1], math_max(t[1], t[2]))
	elseif ts == "ColorSequence" then
		return unpackSeq(t, 4, true)
	elseif ts == "ColorSequenceKeypoint" then
		return (Compat.ColorSequenceKeypoint :: any).new(math_clamp(t[1], 0, 1), Oklab_toRGB(t[2], t[3], t[4], true))
	elseif ts == "NumberSequence" then
		return unpackSeq(t, 3, false)
	end
	return (Compat.NumberSequenceKeypoint :: any).new(math_clamp(t[1], 0, 1), t[2], math_max(t[3], 0))
end

const unpackers: { [string]: ({ number }, Motion?) -> any } = {}
const function getUnpacker(ts: string): ({ number }, Motion?) -> any
	local fn = unpackers[ts]
	if fn == nil then
		fn = function(t: { number }, m: Motion?): any
			return unpackTyped(ts, t, m)
		end
		unpackers[ts] = fn
	end
	return fn
end
const BACK = 1.70158
const function bounceOut(t: number): number
	const d = if t < 1 / 2.75
		then 0
		elseif t < 2 / 2.75 then 1.5 / 2.75
		elseif t < 2.5 / 2.75 then 2.25 / 2.75
		else 2.625 / 2.75
	const o = if t < 1 / 2.75 then 0 elseif t < 2 / 2.75 then 0.75 elseif t < 2.5 / 2.75 then 0.9375 else 0.984375
	const u = t - d
	return 7.5625 * u * u + o
end
const function evalEaseIn(id: number, t: number): number
	if id == 1 then
		return t
	elseif id == 4 then
		return t * t * t
	elseif id == 3 then
		return t * t
	elseif id == 2 then
		return 1 - cos(t * pi * 0.5)
	elseif id == 5 then
		const t2 = t * t
		return t2 * t2
	elseif id == 6 then
		const t2 = t * t
		return t2 * t2 * t
	elseif id == 7 then
		return if t == 0 then 0 else 2 ^ (10 * t - 10)
	elseif id == 8 then
		return 1 - sqrt(1 - t * t)
	elseif id == 9 then
		return t * t * ((BACK + 1) * t - BACK)
	elseif id == 10 then
		return 1 - bounceOut(1 - t)
	end
	return if t == 0 or t == 1 then t else 2 ^ (-10 * (1 - t)) * cos(6.5 * pi * (1 - t))
end
const styles: { [any]: { [any]: Curve } } = {}
const easingDirection: any, easingStyle: any =
	if Enum then Enum.EasingDirection else nil, if Enum then Enum.EasingStyle else nil
for id, name in
	{ "Linear", "Sine", "Quad", "Cubic", "Quart", "Quint", "Exponential", "Circular", "Back", "Bounce", "Elastic" }
do
	const easeIn: Curve = function(t)
		return evalEaseIn(id, t)
	end
	const easeOut: Curve = if id == 1
		then easeIn
		elseif id == 10 then bounceOut
		else function(t)
			return 1 - evalEaseIn(id, 1 - t)
		end
	const easeInOut: Curve = if id == 1
		then easeIn
		else function(t)
			return if t < 0.5 then evalEaseIn(id, 2 * t) * 0.5 else (1 + easeOut(2 * t - 1)) * 0.5
		end
	const byDir: { [any]: Curve } = { In = easeIn, Out = easeOut, InOut = easeInOut }
	if easingDirection then
		byDir[easingDirection.In], byDir[easingDirection.Out], byDir[easingDirection.InOut], styles[easingStyle[name]] =
			easeIn, easeOut, easeInOut, byDir
	end
	styles[name] = byDir
end
const function getName(x: any): any
	return x.Name
end
const function itemKey(item: any): any
	const t = type(item)
	if t == "userdata" or t == "table" then
		const ok, n = pcall(getName, item)
		return if ok then n else nil
	end
	return if t == "string" then item else nil
end
const function resolveCurve(style: any, direction: any, level: number?): Curve
	const byDir = styles[style] or styles[itemKey(style)]
	if byDir == nil then
		error(`Flux.Motion: Unknown EasingStyle {tostring(style)}`, level or 2)
	end
	const curve = byDir[direction] or byDir[itemKey(direction)]
	if curve == nil then
		error(`Flux.Motion: Unknown EasingDirection {tostring(direction)}`, level or 2)
	end
	return curve
end
--- @ignore
const Easing = table.freeze({
	curve = function(style: any, direction: any): Curve
		return resolveCurve(style, direction, 3)
	end,
	get = function(alpha: number, style: any, direction: any): number
		return resolveCurve(style, direction, 3)(math_clamp(alpha, 0, 1))
	end,
})

const TYPE_TWEEN, TYPE_SPRING, EPSILON, TIME_EPSILON = 1, 2, 1e-4, 1e-9
const activeSprings: { EngineSpring }, spNode: { any }, spVal: { { number } }, spTar: { { number } }, spVel: { { number } } =
	{}, {}, {}, {}, {}
const spFreq: { number }, spDamp: { number }, spKind: { number }, spCnt: { number } = {}, {}, {}, {}
const activeSpringIdx: { [EngineSpring]: number }, activeTweens: { EngineTween }, twNode: { any }, activeTweenIdx: { [EngineTween]: number } =
	{}, {}, {}, {}
const snapBuf, tempArray = { 0, 0, 0, 0, 0, 0, 0 }, { 0, 0, 0, 0, 0, 0, 0 }
local activeSpringN, lastClock: number?, wakeHook: (() -> ())?, rmWatcher: Graph.Node<any>?, rmFresh =
	0, nil, nil, nil, false
local snapAllReducedMotion: () -> ()

-- The first implicit step after a reset cannot use a sample from the old clock.
ClockModule._internal.setResetTimeHook(function()
	lastClock = nil
end)

const function copyArr(dst: { number }, src: { number }, n: number)
	table.clear(dst)
	table.move(src, 1, n, 1, dst)
end
const function isReducedMotion(override: boolean?): boolean
	if override ~= nil or not Flags.reducedMotion then
		return override == true
	end
	const node = Responsive.reducedMotion
	if rmFresh then
		return SignalMT.peek(node) == true
	end
	-- An unobserved node asks the engine on every peek. Once anything moves, one answer lasts: the watcher tracks changes.
	rmFresh = rmWatcher ~= nil
	return node:peek() == true
end
const function releaseRmWatcherIfIdle()
	if rmWatcher ~= nil and activeSpringN == 0 and #activeTweens == 0 then
		const w = rmWatcher
		rmWatcher, rmFresh = nil, false
		w:Destroy()
	end
end
const function sanitizeNum(v: any, minVal: number, fb: number): number
	return if type(v) == "number" and v == v and math_abs(v) ~= math.huge then math_max(v, minVal) else fb
end
const function onActivate(first: boolean)
	if not first then
		return
	end
	rmWatcher = rmWatcher
		or isolate(effect, function()
			if Responsive.reducedMotion() and Flags.reducedMotion then
				snapAllReducedMotion()
			end
		end)
	if wakeHook ~= nil then
		wakeHook()
	end
end
const function activateSpring(s: EngineSpring, node: any?)
	if activeSpringIdx[s] ~= nil then
		return
	end
	activeSpringN += 1
	const i = activeSpringN
	activeSprings[i], activeSpringIdx[s], spNode[i], spVal[i], spTar[i], spVel[i], spFreq[i], spDamp[i], spKind[i], spCnt[i] =
		s, i, if node ~= nil then node else s.node, s.value, s.target, s.vel, s.frequency, s.damping, s.kind, s.count
	onActivate(activeSpringN == 1 and #activeTweens == 0)
end
const function deactivateSpring(s: EngineSpring)
	const idx = activeSpringIdx[s]
	if idx == nil then
		return
	end
	const n = activeSpringN
	activeSpringN = n - 1
	if idx < n then
		const last = activeSprings[n]
		activeSprings[idx], activeSpringIdx[last] = last, idx
		spNode[idx], spVal[idx], spTar[idx], spVel[idx], spFreq[idx], spDamp[idx], spKind[idx], spCnt[idx] =
			spNode[n], spVal[n], spTar[n], spVel[n], spFreq[n], spDamp[n], spKind[n], spCnt[n]
	end
	activeSprings[n], spNode[n], spVal[n], spTar[n], spVel[n], activeSpringIdx[s] =
		nil :: any, nil, nil :: any, nil :: any, nil :: any, nil
	releaseRmWatcherIfIdle()
end
const function activateTween(tw: EngineTween, node: any?)
	if activeTweenIdx[tw] ~= nil then
		return
	end
	const idx = #activeTweens + 1
	activeTweens[idx], twNode[idx], activeTweenIdx[tw] = tw, if node ~= nil then node else tw.node, idx
	onActivate(idx == 1 and activeSpringN == 0)
end
const function deactivateTween(tw: EngineTween)
	const idx = activeTweenIdx[tw]
	if idx == nil then
		return
	end
	const n = #activeTweens
	if idx < n then
		const last = activeTweens[n]
		activeTweens[idx], twNode[idx], activeTweenIdx[last] = last, twNode[n], idx
	end
	activeTweens[n], twNode[n], activeTweenIdx[tw] = nil :: any, nil, nil
	releaseRmWatcherIfIdle()
end

const DEFAULT_NORMALIZED_INFO: NormalizedInfo = table.freeze({
	Time = 0.3,
	EasingStyle = if Enum ~= nil then Enum.EasingStyle.Cubic else "Cubic",
	EasingDirection = if Enum ~= nil then Enum.EasingDirection.InOut else "InOut",
	RepeatCount = 0,
	Reverses = false,
	DelayTime = 0,
	reducedMotion = nil,
})
const TI_KEYS = { "Time", "EasingStyle", "EasingDirection", "RepeatCount", "Reverses", "DelayTime", "reducedMotion" }
const function sameTweenInfo(a: any, b: any): boolean
	if a == b then
		return true
	end
	for _, k in TI_KEYS do
		if a[k] ~= b[k] then
			return false
		end
	end
	return true
end
const function setMotionVelocity(sp: EngineSpring, arr: { number }, add: boolean, node: any?)
	if #arr ~= sp.count then
		return
	end
	const vel = sp.vel
	for i = 1, sp.count do
		vel[i] = if add then vel[i] + arr[i] else arr[i]
	end
	activateSpring(sp, node)
end
--- @ignore
const Engine: any = {
	DEFAULT_TWEEN_INFO = DEFAULT_NORMALIZED_INFO,
	isActive = function(m: Motion): boolean
		return activeSpringIdx[m :: EngineSpring] ~= nil or activeTweenIdx[m :: EngineTween] ~= nil
	end,
	hasActive = function(): boolean
		return activeSpringN > 0 or #activeTweens > 0
	end,
	setWake = function(fn: (() -> ())?)
		wakeHook = fn
	end,
	destroy = function(m: Motion)
		deactivateSpring(m :: EngineSpring)
		deactivateTween(m :: EngineTween)
		table.clear(m :: any)
	end,
}
const function newBase(kindType: number, count: number, ts: string, node: any): Motion
	return {
		type = kindType,
		kind = TYPE_KIND[ts] or KIND_OTHER,
		count = count,
		node = node,
		typeString = ts,
		unpack = getUnpacker(ts),
		target = table.create(count, 0),
		value = table.create(count, 0),
		-- A ninth field doubles the table's room, so the fields each kind adds next don't make it grow.
		lastGoal = nil,
	}
end
const function normalizeTweenInfo(info: any): NormalizedInfo
	if info == nil then
		return DEFAULT_NORMALIZED_INFO
	end
	const rc = info.RepeatCount
	return {
		Time = sanitizeNum(info.Time, 0, DEFAULT_NORMALIZED_INFO.Time),
		EasingStyle = info.EasingStyle or DEFAULT_NORMALIZED_INFO.EasingStyle,
		EasingDirection = info.EasingDirection or DEFAULT_NORMALIZED_INFO.EasingDirection,
		RepeatCount = if type(rc) ~= "number" or rc ~= rc then 0 elseif rc < 0 then -1 else math.floor(rc),
		Reverses = info.Reverses == true,
		DelayTime = sanitizeNum(info.DelayTime, 0, 0),
		reducedMotion = if type(info) == "table" then info.reducedMotion else nil,
	}
end
function Engine.setupSpring(s: EngineSpring, freq: number?, damp: number?, activate: boolean?, node: any?)
	s.frequency, s.damping = sanitizeNum(freq, EPSILON, 1), sanitizeNum(damp, EPSILON, 1)
	const idx = activeSpringIdx[s]
	if idx ~= nil then
		spFreq[idx], spDamp[idx] = s.frequency, s.damping
	elseif activate ~= false then
		activateSpring(s, node)
	end
end
const function packVelocityOrValue(dst: { number }, val: any, ts: string, spValue: { number }?)
	if ts == "CFrame" and spValue ~= nil then
		packCFrameVelocity(dst, val, spValue)
	else
		pack(dst, val, ts)
	end
end
function Engine.setupTween(
	tw: EngineTween,
	tweenInfo: (TweenInfo | TweenConfig)?,
	activate: boolean?,
	node: any?,
	level: number?,
	preNormalized: boolean?
)
	const info = if preNormalized then tweenInfo :: any else normalizeTweenInfo(tweenInfo)
	const dly = info.DelayTime
	tw.info, tw.ease, tw.elapsed, tw.repeatsLeft, tw.reversing, tw.reducedMotion =
		info,
		resolveCurve(info.EasingStyle, info.EasingDirection, level or 3),
		-dly,
		info.RepeatCount,
		false,
		info.reducedMotion
	if activate ~= false then
		table.move(tw.value, 1, #tw.value, 1, tw.start)
		tw.startHdr = tw.kind == KIND_COLOR3 and tw.hdr == true and isHDRColor3(tw.unpack(tw.start, tw))
		activateTween(tw, node)
	end
end
function Engine.newSpring(
	count: number,
	ts: string,
	node: any,
	freq: number?,
	damp: number?,
	rm: boolean?
): EngineSpring
	const s = newBase(TYPE_SPRING, count, ts, node) :: EngineSpring
	s.vel, s.reducedMotion = table.create(count, 0), rm
	Engine.setupSpring(s, freq, damp, false)
	return s
end
function Engine.newTween(
	count: number,
	ts: string,
	node: any,
	tweenInfo: (TweenInfo | TweenConfig)?,
	level: number?
): EngineTween
	const tw = newBase(TYPE_TWEEN, count, ts, node) :: EngineTween
	tw.start = table.create(count, 0)
	Engine.setupTween(tw, tweenInfo, false, nil, if level ~= nil then level + 1 else 4)
	return tw
end
function Engine.snap(m: Motion, arr: { number })
	const n = #arr
	copyArr(m.target, arr, n)
	copyArr(m.value, arr, n)
	m.count = n
	if m.q1 ~= nil then
		m.q1, m.q2, m.q3, m.q4 = nil, nil, nil, nil
	end
	if m.type == TYPE_TWEEN then
		const tw = m :: EngineTween
		copyArr(tw.start, arr, n)
		tw.reversing, tw.repeatsLeft, tw.elapsed = false, 0, 0
		if tw.kind == KIND_COLOR3 then
			tw.startHdr = tw.hdr
		end
		deactivateTween(tw)
	else
		const sp = m :: EngineSpring
		table.clear(sp.vel)
		for i = 1, n do
			sp.vel[i] = 0
		end
		deactivateSpring(sp)
	end
end

const function snapMotionToTarget(m: Motion, arr: { number }?, force: boolean?, direct: boolean?, node: any?)
	local src = arr
	if not direct and m.type == TYPE_TWEEN and (m :: EngineTween).info.Reverses then
		copyArr(snapBuf, (m :: EngineTween).start, m.count)
		if m.kind == KIND_COLOR3 then
			m.targetHdr, m.hdr = m.startHdr == true, m.startHdr == true
		end
		src = snapBuf
	else
		if src == nil then
			copyArr(snapBuf, m.target, m.count)
			src = snapBuf
		end
		if m.kind == KIND_COLOR3 and m.targetHdr ~= nil then
			m.hdr = m.targetHdr
		end
	end
	Engine.snap(m, src :: { number })
	setNode(if node ~= nil then node else m.node, m.unpack(m.value, m), force)
end
function Engine.setTarget(m: Motion, arr: { number }, force: boolean?, node: any?)
	const n = #arr
	if n ~= m.count or isReducedMotion(m.reducedMotion) then
		snapMotionToTarget(m, arr, force, n ~= m.count, node)
		return
	elseif m.kind == KIND_CFRAME then
		alignQuat(m.value, arr)
	end
	const target, value = m.target, m.value
	local changed = false
	for i = 1, n do
		const goal, current = arr[i], value[i]
		if target[i] ~= goal then
			changed, target[i] = true, goal
		end
		-- Nothing finite lies between NaN or infinity and the goal, so start at the goal. Either one minus itself is NaN.
		if current - current ~= 0 then
			value[i] = goal
		end
	end
	if not changed and not force then
		return
	elseif m.type == TYPE_TWEEN then
		const tw = m :: EngineTween
		const wasActive = activeTweenIdx[tw] ~= nil
		table.move(value, 1, n, 1, tw.start)
		if tw.kind == KIND_COLOR3 and (wasActive or tw.startHdr == nil) then
			tw.startHdr = tw.hdr == true and isHDRColor3(tw.unpack(tw.start, tw))
		end
		const dly = if wasActive then 0 else tw.info.DelayTime
		tw.elapsed, tw.repeatsLeft, tw.reversing = -dly, tw.info.RepeatCount, false
		activateTween(tw, node)
	else
		activateSpring(m :: EngineSpring, node)
	end
end
const function completeTween(tw: EngineTween, reverses: boolean)
	deactivateTween(tw)
	const src = if reverses then tw.start else tw.target
	table.move(src, 1, #src, 1, tw.value)
	-- At rest the start and the target agree, so turning on Reverses later has no old start to return to.
	table.move(src, 1, #src, 1, if reverses then tw.target else tw.start)
	if tw.kind == KIND_COLOR3 then
		const h = if reverses then tw.startHdr == true else tw.targetHdr == true
		tw.startHdr, tw.targetHdr, tw.hdr = h, h, h
	end
end
const function lerpTween(tw: EngineTween, t: number): boolean
	const value, target, startArr = tw.value, tw.target, tw.start
	for i = 1, tw.count do
		const from, goal = startArr[i], target[i]
		const span = goal - from
		-- Nothing lies between a finite value and NaN or infinity, so jump like a spring does.
		value[i] = if span - span == 0 then from + span * t else goal
	end
	return true
end
const function stepTween(tw: EngineTween, dt: number): boolean
	local elapsed = tw.elapsed + dt
	tw.elapsed = elapsed
	if elapsed < -TIME_EPSILON then
		return false
	end
	const tInfo = tw.info
	const duration, delay, reverses = tInfo.Time, tInfo.DelayTime, tInfo.Reverses
	const endSrc = if reverses then tw.start else tw.target
	if not (elapsed < math.huge) then
		if tw.repeatsLeft >= 0 then
			completeTween(tw, reverses)
		else
			tw.elapsed = 0
			table.move(endSrc, 1, #endSrc, 1, tw.value)
		end
		return true
	elseif duration <= 0 and delay <= 0 then
		if tw.repeatsLeft >= 0 then
			completeTween(tw, reverses)
			return true
		end
		tw.elapsed = 0
		const alpha = if reverses and tw.reversing then 0 else 1
		tw.reversing = if reverses then not tw.reversing else tw.reversing
		return lerpTween(tw, alpha)
	end
	local alpha: number
	if duration > 0 and elapsed < duration - TIME_EPSILON then
		tw.reversing = false
		alpha = elapsed / duration
	else
		const cycleActive = if duration > 0 then duration * (if reverses then 2 else 1) else 0
		const cycleStride = cycleActive + delay
		if tw.repeatsLeft >= 0 and elapsed >= tw.repeatsLeft * cycleStride + cycleActive - TIME_EPSILON then
			completeTween(tw, reverses)
			return true
		end
		local full = if elapsed >= cycleStride - TIME_EPSILON
			then math.floor((elapsed + TIME_EPSILON) / cycleStride)
			else 0
		if full > 0 then
			if tw.repeatsLeft >= 0 then
				full = math.min(full, tw.repeatsLeft)
				tw.repeatsLeft -= full
			end
			elapsed -= full * cycleStride
			tw.elapsed = elapsed
		end
		if duration <= 0 then
			if full == 0 and elapsed - dt >= -TIME_EPSILON then
				return false
			end
			table.move(endSrc, 1, #endSrc, 1, tw.value)
			return true
		elseif elapsed < duration - TIME_EPSILON then
			tw.reversing = false
			alpha = math_max(elapsed / duration, 0)
		elseif reverses and elapsed < cycleActive - TIME_EPSILON then
			tw.reversing = true
			alpha = math_max((elapsed - duration) / duration, 0)
		else
			tw.repeatsLeft = if tw.repeatsLeft >= 0 then tw.repeatsLeft - 1 else tw.repeatsLeft
			tw.reversing, tw.elapsed = false, elapsed - cycleStride
			table.move(endSrc, 1, #endSrc, 1, tw.value)
			return true
		end
	end
	return lerpTween(tw, tw.ease(math_clamp(if tw.reversing then 1 - alpha else alpha, 0, 1)))
end
const function snapList(src: { any }, nodes: { any }, n: number, idxMap: { [any]: number })
	if n > 0 then
		const list = table.move(src, 1, n, 1, table.create(n))
		const nodeList = table.move(nodes, 1, n, 1, table.create(n))
		for i = 1, n do
			if idxMap[list[i]] ~= nil and list[i].reducedMotion ~= false then
				snapMotionToTarget(list[i], nil, nil, nil, nodeList[i])
			end
		end
	end
end
function snapAllReducedMotion()
	snapList(activeSprings, spNode, activeSpringN, activeSpringIdx)
	snapList(activeTweens, twNode, #activeTweens, activeTweenIdx)
end

const function emitMotionValue(m: Motion, kind: number, v: { number }, node: any)
	if kind == KIND_NUMBER then
		setNode(node, v[1])
	elseif kind == KIND_UDIM2 then
		const a, b, c, d = v[1], round(v[2]), v[3], round(v[4])
		if m.q1 ~= a or m.q2 ~= b or m.q3 ~= c or m.q4 ~= d then
			const diff = m.q1 ~= nil
			m.q1, m.q2, m.q3, m.q4 = a, b, c, d
			setNode(node, UDim2_new(a, b, c, d), diff)
		end
	elseif kind == KIND_COLOR3 then
		const col = Oklab_toRGB(v[1], v[2], v[3], m.hdr ~= true)
		const r, g, b = col.R, col.G, col.B
		if m.q1 ~= r or m.q2 ~= g or m.q3 ~= b then
			const diff = m.q1 ~= nil
			m.q1, m.q2, m.q3 = r, g, b
			setNode(node, col, diff)
		end
	elseif kind == KIND_VECTOR then
		setNode(node, vector.create(v[1], v[2], v[3]))
	elseif kind == KIND_VECTOR2 or kind == KIND_UDIM then
		const a, b = v[1], if kind == KIND_UDIM then round(v[2]) else v[2]
		if m.q1 ~= a or m.q2 ~= b then
			const diff = m.q1 ~= nil
			m.q1, m.q2 = a, b
			setNode(node, if kind == KIND_UDIM then UDim_new(a, b) else Vector2_new(a, b), diff)
		end
	elseif kind == KIND_VECTOR3 then
		const a, b, c = v[1], v[2], v[3]
		if m.q1 ~= a or m.q2 ~= b or m.q3 ~= c then
			const diff = m.q1 ~= nil
			m.q1, m.q2, m.q3 = a, b, c
			setNode(node, Vector3_new(a, b, c), diff)
		end
	else
		setNode(node, m.unpack(v, m))
	end
end
const function springMatrix(f: number, d: number, dt: number): (number, number, number, number)
	const w = math.tau * f
	if d <= 1 then
		const drDt = w * d * dt
		if not (drDt < 745) then
			return 0, 0, 0, 0
		elseif d == 1 then
			const e = exp(-drDt)
			return (1 + drDt) * e, dt * e, -w * drDt * e, (1 - drDt) * e
		end
		const wd, e = w * sqrt(1 - d * d), exp(-drDt)
		const phase = wd * dt
		if not (phase < 1e15) then
			return 0, 0, 0, 0
		end
		const eCos, eSinInvWd = e * cos(phase), e * sin(phase) / wd
		return eCos + (w * d) * eSinInvWd, eSinInvWd, -(w * w) * eSinInvWd, eCos - (w * d) * eSinInvWd
	end
	const dPlusS = d + (if d > 1e8 then d else sqrt(d * d - 1))
	if not (dPlusS < math.huge) then
		return 1, 0, 0, 0
	end
	const r1, r2 = -w / dPlusS, -w * dPlusS
	const r1Dt = r1 * dt
	if not (r1Dt > -745) then
		return 0, 0, 0, 0
	end
	const e1, r2Dt, invDP = exp(r1Dt), r2 * dt, 1 / dPlusS
	const e2, ratio = if r2Dt > -745 then exp(r2Dt) else 0, invDP * invDP
	const invDen = 1 / (1 - ratio)
	return (e1 - ratio * e2) * invDen,
		if r2 > -1e300 then (e2 - e1) / (r2 * (1 - ratio)) else 0,
		r1 * (e1 - e2) * invDen,
		(e2 - ratio * e1) * invDen
end
const function stepActiveSprings(dt: number)
	const n = activeSpringN
	if n == 0 then
		return
	end
	const globalRM, finiteDt = Flags.reducedMotion and Responsive.reducedMotion:peek() == true, dt < math.huge
	local cachedF, cachedD, m00, m01, m10, m11 = -1, -1, 0, 0, 0, 0
	for i = n, 1, -1 do
		const motion = activeSprings[i]
		const rm = motion.reducedMotion
		if if rm ~= nil then rm else globalRM then
			snapMotionToTarget(motion, nil, nil, nil, spNode[i])
			continue
		end
		const count, kind, node, target, value, mVel = spCnt[i], spKind[i], spNode[i], spTar[i], spVal[i], spVel[i]
		local isSleeping = true
		if finiteDt then
			const f, d = spFreq[i], spDamp[i]
			if f ~= cachedF or d ~= cachedD then
				cachedF, cachedD = f, d
				m00, m01, m10, m11 = springMatrix(f, d, dt)
			end
			for c = 1, count do
				const tar, vel = target[c], mVel[c]
				const disp = value[c] - tar
				if disp - disp ~= 0 then
					-- Nothing lies between a finite value and NaN or infinity.
					value[c], mVel[c] = tar, 0
				elseif math_abs(disp) > EPSILON or math_abs(vel) > EPSILON then
					isSleeping, value[c], mVel[c] = false, tar + m00 * disp + m01 * vel, m10 * disp + m11 * vel
				end
			end
		end
		if isSleeping then
			table.move(target, 1, count, 1, value)
			for c = 1, count do
				mVel[c] = 0
			end
			if kind == KIND_COLOR3 then
				motion.hdr = motion.targetHdr == true
			end
			deactivateSpring(motion)
		end
		emitMotionValue(motion, kind, value, node)
	end
end
function Engine.step(dt: number?)
	const time, prevClock = clock(), lastClock
	const rawDt = if dt ~= nil then dt elseif prevClock ~= nil and time >= prevClock then (time - prevClock) else 0
	const stepDt = if type(rawDt) == "number" and rawDt == rawDt and rawDt > 0 then rawDt else 0
	lastClock = time
	stepActiveSprings(stepDt)
	const n = #activeTweens
	if n > 0 then
		const globalRM = Flags.reducedMotion and Responsive.reducedMotion:peek() == true
		for i = n, 1, -1 do
			const m, node = activeTweens[i], twNode[i]
			const rm = m.reducedMotion
			if if rm ~= nil then rm else globalRM then
				snapMotionToTarget(m, nil, nil, nil, node)
			elseif stepTween(m, stepDt) then
				emitMotionValue(m, m.kind, m.value, node)
			end
		end
	end
end

const NodeToMotion: { [Graph.Node<any>]: Motion }, PendingMotion: { [Graph.Node<any>]: PendingSpec } =
	setmetatable({}, { __mode = "k" }), setmetatable({}, { __mode = "k" })
local initMotion: (any, any, string, PendingSpec, boolean, boolean?, number?) -> Motion

const function packSpring(self: Graph.Node<any>, method: string, value: any, level: number): (EngineSpring?, any)
	const sp = NodeToMotion[self]
	if sp == nil or sp.type ~= TYPE_SPRING then
		const p = PendingMotion[self]
		warn(
			if sp ~= nil or (p ~= nil and p.kind ~= TYPE_SPRING)
				then `[Flux] :{method}() is only valid on a spring; ignoring`
				elseif p == nil then `[Flux] :{method}() called on a destroyed motion node; ignoring`
				else `[Flux] :{method}() called on a nil-initialized spring before an animatable value arrived; ignoring`
		)
		return nil, nil
	end
	const val = raw(value)
	const ts = typeof(val)
	if ts ~= sp.typeString then
		error(
			`Flux.spring: {if method == "impulse"
				then `Cannot impulse a {sp.typeString} spring with`
				elseif method == "setVelocity" then `Cannot set velocity of a {sp.typeString} spring to`
				else `Cannot set a {sp.typeString} spring's current value to`} a {ts} value`,
			level
		)
	else
		packVelocityOrValue(tempArray, val, ts, if method ~= "setCurrent" then sp.value else nil)
	end
	return sp :: EngineSpring, val
end
const function syncColorHdr(m: Motion, goal: any, includeCurrent: boolean)
	const g = isHDRColor3(goal)
	m.targetHdr, m.hdr = g, g or (includeCurrent and m.hdr == true and isHDRColor3(m.unpack(m.value, m)))
end
const function applyGoal(node: any, m: Motion, goal: any, force: boolean?)
	m.lastGoal = goal
	if m.kind == KIND_COLOR3 then
		syncColorHdr(m, goal, true)
	end
	Engine.setTarget(m, pack(tempArray, goal, m.typeString), force, node)
end
const function velOp(self: any, method: string, v: any, add: boolean)
	const sp = packSpring(self, method, v, 4)
	if sp ~= nil and not isReducedMotion(sp.reducedMotion) then
		setMotionVelocity(sp, tempArray, add, self)
	end
end
const function attachEffect(stateNode: Graph.Node<any>, fn: () -> ())
	const eff = effect(fn)
	stateNode:onDestroy(function()
		eff:Destroy()
	end)
end
const function handlePendingGoal(self: any, goal: any, force: boolean?, clearCurrent: boolean): boolean
	const pending = PendingMotion[self]
	if pending == nil then
		return false
	end
	pending.current = if clearCurrent then nil else pending.current
	if goal ~= nil then
		const ts = typeof(goal)
		if #pack(tempArray, goal, ts) == 0 then
			error(`Flux.Motion: Cannot animate a {ts} value`, 3)
		end
		PendingMotion[self] = nil
		initMotion(self, goal, ts, pending, true, force, 5)
	else
		setNode(self, goal, force)
	end
	return true
end
--- @ignore
const MotionStateMetatable: { [string]: any } = table.clone(SignalMT)
MotionStateMetatable.__index = MotionStateMetatable

--[[
Retargets the animation toward `value` from its current position. If `value` is a node, it is read once.

[Open Documentation](https://flux.kohl.gg/guide/motion/spring#reactive-targets)
]]
function MotionStateMetatable.set(self: any, value: any, force: boolean?): any
	const m, goal = NodeToMotion[self], raw(value)
	if m == nil then
		if not handlePendingGoal(self, goal, force, false) then
			warn("[Flux] :set() called on a destroyed motion node; ignoring")
		end
		return goal
	elseif typeof(goal) ~= m.typeString then
		error(`Flux.Motion: Cannot retarget a {m.typeString} motion with a {typeof(goal)} value`, 2)
	end
	applyGoal(self, m, goal, force)
	return goal
end

--[[
Retargets the animation relative to its current target (not its mid-flight value) by calling `fn(target)` untracked.
When `fn` is omitted, notifies dependents of the current value.

[Open Documentation](https://flux.kohl.gg/guide/concepts/signals#transforming-or-forcing-an-update)
]]
function MotionStateMetatable.update<N>(self: N, fn: ((current: any) -> any)?): N
	if fn == nil then
		setNode(self, (self :: any):peek(), true)
		return self
	elseif type(fn) ~= "function" then
		error(`Flux.Motion: node:update expects a function or nil, got {typeof(fn)}`, 2)
	end
	const m = NodeToMotion[self]
	if m == nil and PendingMotion[self] == nil then
		warn("[Flux] :update() called on a destroyed motion node; ignoring")
		return self
	end
	const cur = if m ~= nil then m.unpack(m.target, m) else (self :: any):peek()
	MotionStateMetatable.set(
		self,
		if isTracking()
			then untrack(function()
				return fn(cur)
			end)
			else fn(cur)
	)
	return self
end

--[[
Adds `delta` (per second) to a spring's current velocity without changing its goal. Spring nodes only; ignored while
reduced motion is active.

[Open Documentation](https://flux.kohl.gg/guide/motion/spring#velocity-control-impulse-set-velocity)
]]
function MotionStateMetatable.impulse<T>(self: Graph.Node<T>, delta: T)
	velOp(self, "impulse", delta, true)
end

--[[
Replaces a spring's current velocity with `velocity` (per second) without changing its goal. Spring nodes only; ignored
while reduced motion is active.

[Open Documentation](https://flux.kohl.gg/guide/motion/spring#velocity-control-impulse-set-velocity)
]]
function MotionStateMetatable.setVelocity<T>(self: Graph.Node<T>, velocity: T)
	velOp(self, "setVelocity", velocity, false)
end

--[[
Sets a spring's current animated value immediately without changing its target or velocity. Spring nodes only; ignored
while reduced motion is active.

[Open Documentation](https://flux.kohl.gg/guide/motion/spring#snap)
]]
function MotionStateMetatable.setCurrent<T>(self: Graph.Node<T>, value: T)
	const p = if NodeToMotion[self] == nil then PendingMotion[self] else nil
	if p ~= nil then
		if p.kind ~= TYPE_SPRING then
			warn("[Flux] :setCurrent() is only valid on a spring; ignoring")
			return
		end
		const val = raw(value)
		if val ~= nil and #pack(tempArray, val, typeof(val)) == 0 then
			error(`Flux.Motion: Cannot animate a {typeof(val)} value`, 2)
		end
		p.current = val
		setNode(self, val)
		return
	end
	const sp, val = packSpring(self, "setCurrent", value, 3)
	if sp == nil or isReducedMotion(sp.reducedMotion) then
		return
	elseif #tempArray ~= sp.count then
		table.move(sp.target, 1, sp.count, 1, sp.value)
		setNode(self, val)
		activateSpring(sp, self)
		return
	elseif sp.kind == KIND_COLOR3 and isHDRColor3(val) then
		sp.hdr = true
	elseif sp.kind == KIND_CFRAME then
		alignQuat(sp.target, tempArray)
		moveSpin(sp.vel, sp.value, tempArray)
	end
	sp.q1, sp.q2, sp.q3, sp.q4 = nil, nil, nil, nil
	table.move(tempArray, 1, sp.count, 1, sp.value)
	setNode(self, sp.unpack(sp.value, sp))
	activateSpring(sp, self)
end
--[[
Jumps both the target and current value to `value` (or the current target when omitted), stops active motion, and
resets velocity or repeat state.

[Open Documentation](https://flux.kohl.gg/guide/motion/spring#snap)
]]
function MotionStateMetatable.snap<T>(self: any, value: T?): any
	const m = NodeToMotion[self]
	if m == nil then
		if PendingMotion[self] == nil then
			warn("[Flux] :snap() called on a destroyed motion node; ignoring")
		elseif value ~= nil then
			handlePendingGoal(self, raw(value), false, true)
		end
		return self
	end
	local snappedGoal: any = nil
	if value == nil then
		copyArr(tempArray, m.target, m.count)
		if m.kind == KIND_COLOR3 then
			const h = if m.targetHdr ~= nil then m.targetHdr else isHDRColor3(m.unpack(m.target, m))
			m.targetHdr, m.hdr = h, h
		end
	else
		const goal = raw(value)
		const ts = typeof(goal)
		if ts ~= m.typeString then
			error(
				`Flux.Motion: Cannot snap a {m.typeString} {if m.type == TYPE_TWEEN then "tween" else "spring"} to a {ts} value`,
				2
			)
		elseif m.kind == KIND_COLOR3 then
			syncColorHdr(m, goal, false)
		end
		snappedGoal = goal
		pack(tempArray, goal, ts)
	end
	Engine.snap(m, tempArray)
	const unpacked = m.unpack(m.value, m)
	m.lastGoal = if snappedGoal ~= nil then snappedGoal else unpacked
	setNode(self, unpacked)
	return self
end

const function attachConfigEffects(stateNode: Graph.Node<any>, m: Motion, spec: PendingSpec, initA: any, initB: any)
	if m.type == TYPE_SPRING and (isDynamic(spec.frequency) or isDynamic(spec.damping)) then
		local lastF, lastD = initA, initB
		attachEffect(stateNode, function()
			const f, d = read(spec.frequency), read(spec.damping)
			if f ~= lastF or d ~= lastD then
				lastF, lastD = f, d
				Engine.setupSpring(m, f, d, activeSpringIdx[m :: EngineSpring] ~= nil, stateNode)
			end
		end)
	elseif m.type == TYPE_TWEEN and isDynamic(spec.tweenInfo) then
		const tw = m :: EngineTween
		local lastRaw = initA
		attachEffect(stateNode, function()
			const rawInfo = read(spec.tweenInfo)
			if rawInfo == lastRaw and type(rawInfo) ~= "table" then
				return
			end
			lastRaw = rawInfo
			const norm = normalizeTweenInfo(rawInfo)
			if not sameTweenInfo(tw.info, norm) then
				const wasActive = activeTweenIdx[tw] ~= nil
				Engine.setupTween(tw, norm, wasActive, stateNode, nil, true)
				if wasActive and isReducedMotion(tw.reducedMotion) then
					snapMotionToTarget(tw, nil, nil, nil, stateNode)
				elseif wasActive then
					tw.elapsed = 0
				end
			end
		end)
	end
end
function initMotion(
	stateNode: any,
	goal: any,
	ts: string,
	spec: PendingSpec,
	publish: boolean,
	force: boolean?,
	level: number?
): Motion
	const isSpring = spec.kind == TYPE_SPRING
	const initA, initB =
		raw(if isSpring then spec.frequency else spec.tweenInfo), if isSpring then raw(spec.damping) else nil
	const goalArr = pack(tempArray, goal, ts)
	const m = if isSpring
		then Engine.newSpring(#goalArr, ts, nil, initA, initB, spec.reducedMotion)
		else Engine.newTween(#goalArr, ts, nil, initA, if level ~= nil then level + 1 else 5)
	m.lastGoal, NodeToMotion[stateNode] = goal, m
	if ts == "Color3" then
		syncColorHdr(m, goal, false)
		m.startHdr = if not isSpring then m.hdr else m.startHdr
	end
	stateNode:onDestroy(function()
		NodeToMotion[stateNode] = nil
		Engine.destroy(m)
	end)
	const cur = if isSpring then spec.current else nil
	if cur ~= nil and typeof(cur) == ts and not isReducedMotion(m.reducedMotion) then
		Engine.snap(m, pack(tempArray, cur, ts))
		m.hdr = ts == "Color3" and isHDRColor3(cur)
		setNode(stateNode, cur, force)
		applyGoal(stateNode, m, goal, force)
	else
		Engine.snap(m, tempArray)
		if publish then
			setNode(stateNode, goal, force)
		end
	end
	if isSpring and spec.initialVelocity ~= nil and not isReducedMotion(m.reducedMotion) then
		const iv: any = raw(spec.initialVelocity)
		if typeof(iv) == ts then
			packVelocityOrValue(tempArray, iv, ts, m.value)
			setMotionVelocity(m, tempArray, false, stateNode)
		end
	end
	if publish then
		isolate(attachConfigEffects, stateNode, m, spec, initA, initB)
	else
		attachConfigEffects(stateNode, m, spec, initA, initB)
	end
	return m
end
const function createMotion(target: any, spec: PendingSpec): any
	const initialVal = raw(target)
	const ts = typeof(initialVal)
	const stateNode: any = setmetatable(Graph.signal(initialVal), MotionStateMetatable)
	if #pack(tempArray, initialVal, ts) == 0 then
		if ts ~= "nil" then
			error(`Flux.Motion: Cannot animate a {ts} value`, 3)
		end
		warn("[Flux] Animating a nil value; following the goal until an animatable value arrives")
		PendingMotion[stateNode] = spec
		stateNode:onDestroy(function()
			PendingMotion[stateNode] = nil
		end)
	else
		initMotion(stateNode, initialVal, ts, spec, false, nil, 5)
	end
	const owner = rawOwner()
	if owner ~= nil then
		commitInstClean(owner, stateNode, false)
	end
	if isDynamic(target) then
		const targetIsSingle = isNode(target)
			or (type(target) == "function" and select(2, resolveGetter(target)) == true)
		local seenFirst = false
		local prevGoal: any = nil
		attachEffect(stateNode, function()
			const goal: any, m = read(target), NodeToMotion[stateNode]
			const forcedSame = seenFirst and targetIsSingle and goal == prevGoal
			prevGoal = goal
			if m == nil then
				const skip = not seenFirst and goal == nil
				seenFirst = true
				if not skip then
					handlePendingGoal(stateNode, goal, false, false)
				end
				return
			elseif not seenFirst then
				seenFirst = true
				if goal == m.lastGoal then
					return
				end
			elseif spec.kind == TYPE_TWEEN and goal == m.lastGoal and not forcedSame then
				return
			end
			if typeof(goal) == m.typeString then
				applyGoal(stateNode, m, goal)
			end
		end)
	end
	return stateNode
end

const MotionModule = {
	--- @ignore
	Easing = Easing,
	--- @ignore
	Engine = Engine,
	--- @ignore
	NodeToMotion = NodeToMotion,
	--[[
	Advances active [`Flux.spring`](https://flux.kohl.gg/guide/motion/spring) and
	[`Flux.tween`](https://flux.kohl.gg/guide/motion/tween) nodes (`Flux.Motion`).

	[Open Documentation](https://flux.kohl.gg/guide/tips/testing#virtual-time-with-flux-clock)
	]]
	Motion = table.freeze({
		--[[
		Advances every active [spring](https://flux.kohl.gg/guide/motion/spring) and
		[tween](https://flux.kohl.gg/guide/motion/tween) by `dt` seconds (or the elapsed time since the previous step).
		Runs every frame in Roblox, so call this yourself only in tests (`Flux.Motion.step(1 / 60)`).

		[Open Documentation](https://flux.kohl.gg/guide/tips/testing#virtual-time-with-flux-clock)
		]]
		step = Engine.step,
	}),
	--- @ignore
	_internal = table.freeze({ hasActive = Engine.hasActive, setWake = Engine.setWake }),
}

--[[
Creates a [node](https://flux.kohl.gg/guide/concepts/signals) that springs toward `target` and keeps its velocity when
`target` changes. `frequency` is in Hz and `damping` is a ratio (below `1` overshoots). Both default to `1` and may be
reactive. Stays stable at any frame rate. `initialVelocity` is in units of `target` per second, is read once when the
spring gets its first value, and is ignored under reduced motion. Pass `reducedMotion = false` to opt out of
`Flags.reducedMotion` and `Responsive.reducedMotion`, or `true` to snap retargets immediately.

```luau
const size = Flux.spring(function() return if open() then 300 else 0 end, 4)
```

[Open Documentation](https://flux.kohl.gg/guide/motion/spring#basic-usage)
]]
function MotionModule.spring<A>(
	target: A,
	frequency: Reactive<number>?,
	damping: Reactive<number>?,
	initialVelocity: Reactive<Unwrap<A>>?,
	reducedMotion: boolean?
): Spring<Unwrap<A>>
	return createMotion(target, {
		kind = TYPE_SPRING,
		frequency = frequency,
		damping = damping,
		initialVelocity = initialVelocity,
		reducedMotion = reducedMotion,
	})
end

--[[
Creates a [node](https://flux.kohl.gg/guide/concepts/signals) that eases toward `target` over a
[`TweenInfo`](https://create.roblox.com/docs/reference/engine/datatypes/TweenInfo) or `TweenConfig` curve (defaulting
to `0.3`s `Cubic` `InOut`). `DelayTime` (with non-finite or negative values sanitized to `0`) applies when starting from
rest or between repeats; retargeting an active tween restarts immediately without waiting for `DelayTime`. Under reduced
motion a retarget snaps to the target, or to the start value with `Reverses`. Set `reducedMotion` in `TweenConfig` to
`false` to opt out of `Flags.reducedMotion` and `Responsive.reducedMotion`, or to `true` to always snap.

```luau
const fade = Flux.tween(function() return if open() then 0 else 1 end, { Time = 0.2, EasingStyle = "Quad" })
```

[Open Documentation](https://flux.kohl.gg/guide/motion/tween#basic-usage)
]]
function MotionModule.tween<A>(target: A, tweenInfo: Reactive<TweenInfo | TweenConfig>?): Tween<Unwrap<A>>
	return createMotion(target, { kind = TYPE_TWEEN, tweenInfo = tweenInfo })
end
graphRegister(MotionStateMetatable, Graph._internal.Node.Destroy)
table.freeze(MotionStateMetatable)
return table.freeze(MotionModule)
