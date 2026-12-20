--!strict
--!optimize 2
--[[
Orthonormal `CFrame` construction, axis replacement, and finiteness helpers (`ValueTypes.CFrame`).

[Open Documentation](https://flux.kohl.gg/guide/packages/inspect)
]]

const Flux = require("../Flux")

const CFrame = Flux.Compat.CFrame
const Vector3 = Flux.Compat.Vector3

const UNAVAILABLE = "[FluxInspect] ValueTypes: Datatype unavailable outside Roblox"
const EPSILON = 1e-6
const COLLINEAR = 0.9999
const X_AXIS = vector.create(1, 0, 0)
const Y_AXIS = vector.create(0, 1, 0)
const Z_AXIS = vector.create(0, 0, 1)

@native
const function vecOf(value: Vector3): vector
	return vector.create(value.X, value.Y, value.Z)
end

@native
const function toVector3(value: vector): Vector3
	return Vector3.new(value.x, value.y, value.z)
end

@native
const function isFiniteVec(value: vector): boolean
	return math.isfinite(value.x) and math.isfinite(value.y) and math.isfinite(value.z)
end

@native
const function unitOf(value: vector): vector?
	if not isFiniteVec(value) then
		return nil
	end
	const magnitude = vector.magnitude(value)
	if not math.isfinite(magnitude) or magnitude < EPSILON then
		return nil
	end
	return value / magnitude
end

@native
const function pickHint(primary: vector, preferred: vector?, fallbackA: vector, fallbackB: vector): vector
	const prefUnit = if preferred ~= nil then unitOf(preferred) else nil
	if prefUnit ~= nil and math.abs(vector.dot(primary, prefUnit)) <= COLLINEAR then
		return prefUnit
	elseif math.abs(vector.dot(primary, fallbackA)) <= COLLINEAR then
		return fallbackA
	end
	return fallbackB
end

const CFrameHelpers = {}

--[[
Returns whether all twelve matrix components of `frame` are finite (neither `NaN` nor `±inf`).

[Open Documentation](https://flux.kohl.gg/api/CFrame#isfinite)
]]
@native
function CFrameHelpers.isFinite(frame: CFrame): boolean
	if (CFrame :: any) == nil or (Vector3 :: any) == nil then
		error(UNAVAILABLE, 2)
	end
	const c1, c2, c3, c4, c5, c6, c7, c8, c9, c10, c11, c12 = frame:GetComponents()
	return math.isfinite(c1)
		and math.isfinite(c2)
		and math.isfinite(c3)
		and math.isfinite(c4)
		and math.isfinite(c5)
		and math.isfinite(c6)
		and math.isfinite(c7)
		and math.isfinite(c8)
		and math.isfinite(c9)
		and math.isfinite(c10)
		and math.isfinite(c11)
		and math.isfinite(c12)
end

@native
const function fromOrtho(position: vector, right: vector, up: vector, back: vector): CFrame?
	const frame = CFrame.fromMatrix(toVector3(position), toVector3(right), toVector3(up), toVector3(back))
	return if CFrameHelpers.isFinite(frame) then frame else nil
end

--[[
Builds an orthonormal `CFrame` at `at` looking along `direction`. Checks `preferredUp` before falling back to `+Y`
or `+Z` when `direction` is collinear (`|dot| > 0.9999`), and returns `nil` for `NaN`, infinities, or near-zero vectors (`< 1e-6`).

[Open Documentation](https://flux.kohl.gg/api/CFrame#lookat)
]]
@native
function CFrameHelpers.lookAt(at: Vector3, direction: Vector3, preferredUp: Vector3?): CFrame?
	if (CFrame :: any) == nil or (Vector3 :: any) == nil then
		error(UNAVAILABLE, 2)
	end
	const atVec = vecOf(at)
	if not isFiniteVec(atVec) then
		return nil
	end
	const unit = unitOf(vecOf(direction))
	if unit == nil then
		return nil
	end
	const prefVec = if preferredUp ~= nil then vecOf(preferredUp) else nil
	const hint = pickHint(unit, prefVec, Y_AXIS, Z_AXIS)
	const right = unitOf(vector.cross(unit, hint))
	if right == nil then
		return nil
	end
	const trueUp = unitOf(vector.cross(right, unit))
	if trueUp == nil then
		return nil
	end
	return fromOrtho(atVec, right, trueUp, -unit)
end

--[[
Returns a `CFrame` with `position` and `current`'s rotation (falling back to `CFrame.identity` if `current` is non-finite).
Returns `nil` when `position` or the resulting frame is non-finite.

[Open Documentation](https://flux.kohl.gg/api/CFrame#withposition)
]]
@native
function CFrameHelpers.withPosition(current: CFrame, position: Vector3): CFrame?
	if (CFrame :: any) == nil or (Vector3 :: any) == nil then
		error(UNAVAILABLE, 2)
	end
	if not isFiniteVec(vecOf(position)) then
		return nil
	end
	const rotation = if CFrameHelpers.isFinite(current) then current - current.Position else CFrame.identity
	const frame = CFrame.new(position) * rotation
	return if CFrameHelpers.isFinite(frame) then frame else nil
end

--[[
Returns a `CFrame` keeping `current`'s finite position (defaulting to `Vector3.zero`) with YXZ Euler orientation in `degrees`.
Returns `nil` when `degrees` or the resulting frame is non-finite.

[Open Documentation](https://flux.kohl.gg/api/CFrame#withorientation)
]]
@native
function CFrameHelpers.withOrientation(current: CFrame, degrees: Vector3): CFrame?
	if (CFrame :: any) == nil or (Vector3 :: any) == nil then
		error(UNAVAILABLE, 2)
	end
	if not isFiniteVec(vecOf(degrees)) then
		return nil
	end
	const origin = if isFiniteVec(vecOf(current.Position)) then current.Position else Vector3.zero
	const frame = CFrame.new(origin)
		* CFrame.fromOrientation(math.rad(degrees.X), math.rad(degrees.Y), math.rad(degrees.Z))
	return if CFrameHelpers.isFinite(frame) then frame else nil
end

--[[
Reorients `current` to look along `look` while preserving its finite position (`Vector3.zero` otherwise) and hinting with `current.UpVector`.
Returns `nil` when `look` is non-finite or near-zero.

[Open Documentation](https://flux.kohl.gg/api/CFrame#withlook)
]]
@native
function CFrameHelpers.withLook(current: CFrame, look: Vector3): CFrame?
	if (CFrame :: any) == nil or (Vector3 :: any) == nil then
		error(UNAVAILABLE, 2)
	end
	const origin = if isFiniteVec(vecOf(current.Position)) then current.Position else Vector3.zero
	return CFrameHelpers.lookAt(origin, look, current.UpVector)
end

@native
const function withAxis(current: CFrame, axis: Vector3, isUp: boolean): CFrame?
	const unit = unitOf(vecOf(axis))
	if unit == nil then
		return nil
	end
	const hint = vecOf(if isUp then current.RightVector else current.UpVector)
	const fallback = if isUp then X_AXIS else Y_AXIS
	const other = pickHint(unit, hint, fallback, Z_AXIS)
	const back = unitOf(if isUp then vector.cross(other, unit) else vector.cross(unit, other))
	if back == nil then
		return nil
	end
	const ortho = unitOf(if isUp then vector.cross(unit, back) else vector.cross(back, unit))
	if ortho == nil then
		return nil
	end
	const pos = vecOf(current.Position)
	const origin = if isFiniteVec(pos) then pos else vector.zero
	return if isUp then fromOrtho(origin, ortho, unit, back) else fromOrtho(origin, unit, ortho, back)
end

--[[
Builds an orthonormal `CFrame` keeping `current`'s finite position (`Vector3.zero` otherwise) with its `+X` axis aligned to `right`,
using `current.UpVector` (`+Y` / `+Z` fallback) to resolve the remaining axes. Returns `nil` when `right` is non-finite or near-zero.

[Open Documentation](https://flux.kohl.gg/api/CFrame#withright)
]]
@native
function CFrameHelpers.withRight(current: CFrame, right: Vector3): CFrame?
	if (CFrame :: any) == nil or (Vector3 :: any) == nil then
		error(UNAVAILABLE, 2)
	end
	return withAxis(current, right, false)
end

--[[
Builds an orthonormal `CFrame` keeping `current`'s finite position (`Vector3.zero` otherwise) with its `+Y` axis aligned to `up`,
using `current.RightVector` (`+X` / `+Z` fallback) to resolve the remaining axes. Returns `nil` when `up` is non-finite or near-zero.

[Open Documentation](https://flux.kohl.gg/api/CFrame#withup)
]]
@native
function CFrameHelpers.withUp(current: CFrame, up: Vector3): CFrame?
	if (CFrame :: any) == nil or (Vector3 :: any) == nil then
		error(UNAVAILABLE, 2)
	end
	return withAxis(current, up, true)
end

--[[
Constructs an orthonormal `CFrame` at `position` from `right` and an orthogonalized `up` hint via cross products.
Returns `nil` when any vector is non-finite or near-zero (`< 1e-6`), or when `right` and `up` are collinear (`|dot| > 0.9999`).

[Open Documentation](https://flux.kohl.gg/api/CFrame#orthonormalize)
]]
@native
function CFrameHelpers.orthonormalize(position: Vector3, right: Vector3, up: Vector3): CFrame?
	if (CFrame :: any) == nil or (Vector3 :: any) == nil then
		error(UNAVAILABLE, 2)
	end
	const posVec = vecOf(position)
	if not isFiniteVec(posVec) then
		return nil
	end
	const rUnit = unitOf(vecOf(right))
	const uUnit = unitOf(vecOf(up))
	if rUnit == nil or uUnit == nil or math.abs(vector.dot(rUnit, uUnit)) > COLLINEAR then
		return nil
	end
	const back = unitOf(vector.cross(rUnit, uUnit))
	if back == nil then
		return nil
	end
	const trueUp = unitOf(vector.cross(back, rUnit))
	if trueUp == nil then
		return nil
	end
	return fromOrtho(posVec, rUnit, trueUp, back)
end

return table.freeze(CFrameHelpers)
