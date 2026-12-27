--!strict
--!optimize 2
--[[
	Shared internal helpers for FluxInspect (excluded from the public barrel and LuauDocs).
	All exports omit leading underscores to comply with `layer_audit.py`.
]]

const Flux = require("./Flux")

const Internal = {}

Internal.FLOAT32_MAX = 3.4028234663852886e38

function Internal.trim(text: string): string
	const first = string.find(text, "%S")
	if first == nil then
		return ""
	end
	local last = #text
	while last > first do
		const b = string.byte(text, last)
		if b ~= 32 and (b < 9 or b > 13) then
			break
		end
		last -= 1
	end
	return if first == 1 and last == #text then text else string.sub(text, first, last)
end

function Internal.readProp(target: any, prop: string): any
	return target[prop]
end

const function destroyRaw(obj: any)
	obj:Destroy()
end

function Internal.safeDestroy(obj: any)
	if obj ~= nil then
		const _ok = pcall(destroyRaw, obj)
	end
end

function Internal.connectDestroying(target: any, fn: () -> ()): any?
	const okSig, destroyingSignal = pcall(Internal.readProp, target, "Destroying")
	if not okSig or destroyingSignal == nil then
		return nil
	end
	const okConn, conn = pcall(function(): any
		return if type((destroyingSignal :: any).Once) == "function"
			then (destroyingSignal :: any):Once(fn)
			else (destroyingSignal :: any):Connect(fn)
	end)
	return if okConn then conn else nil
end

function Internal.positiveFinite(value: any, default: number): number
	return if type(value) == "number" and value > 0 and value < math.huge then value else default
end

function Internal.checkCanEdit(canEdit: Flux.Reactive<boolean>?, isAlive: () -> boolean, gone: string): string?
	if canEdit ~= nil then
		const ok, allowed = pcall(Flux.raw, canEdit)
		if not ok or not allowed then
			return "Editing is disabled"
		end
		if not isAlive() then
			return gone
		end
	end
	return nil
end

return table.freeze(Internal)
