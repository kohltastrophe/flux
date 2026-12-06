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
const _signal: Flux.Signal<number> = count
const _compat: Flux.Datatypes = Flux.Compat
const _color: Color3 = Flux.Compat.Color3.new()
const _phase: Flux.ClockPhase = "Heartbeat"
const _slot: Flux.ClockSlot = Flux.Clock.slot()
const _scope: Flux.Scope, _out = Flux.scope(function(): number
	Flux.cleanup(function() end)
	return 1
end)
const _model: Flux.Model<string> = Flux.model(Flux.signal("hi"))
const _propVal: Flux.PropValue<string> = _model
const _other: Flux.Otherwise = Flux.otherwise
const _keep = { label :: any, _node, _signal, _compat, _color, _phase, _slot, _scope, _out, _propVal, _other }
const _ = _keep

return nil
