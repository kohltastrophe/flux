--!strict
--[[
	Compile-time checks: modules requiring the Flux shim keep Flux's core types. `luau-lsp analyze` type-checks
	this file during lint; it is never run. `fail/Shim.luau` checks the other direction, that a shim never
	becomes `any`.
]]

const Flux = require("../../src/Flux")

const count: Flux.State<number> = Flux.signal(0)
const label: Flux.Reactive<string> = function()
	return `Count: {count:get()}`
end
const _node: Flux.Node<number> = count
const _nodeDefault: Flux.Node = count
const _signal: Flux.Signal<number> = count
const _signalDefault: Flux.Signal = Flux.signal("ok" :: unknown)
const _stateDefault: Flux.State = _signalDefault
const _compat: Flux.Datatypes = Flux.Compat
const _color: Color3 = Flux.Compat.Color3.new()
const _phase: Flux.ClockPhase = "Heartbeat"
const _slot: Flux.ClockSlot = Flux.Clock.slot()
_slot:defer(function() end)
_slot:delay(0.1, function() end)
const _slotActive: boolean = _slot:active()
_slot:cancel()
_slot:Destroy()
const _scope: Flux.Scope, _out = Flux.scope(function(): number
	const _here: Flux.Here = Flux.here()
	const _otherwise: Flux.Otherwise = Flux.otherwise
	Flux.cleanup(function() end)
	return if _here ~= nil and _otherwise ~= nil then 1 else 0
end)
const _model: Flux.Model<string> = Flux.model(Flux.signal("hi"))
const _propVal: Flux.PropValue<string> = _model
const _keep = {
	label :: any,
	_node,
	_nodeDefault,
	_signal,
	_signalDefault,
	_stateDefault,
	_compat,
	_color,
	_phase,
	_slot,
	_slotActive,
	_scope,
	_out,
	_propVal,
}
const _ = _keep

return nil
