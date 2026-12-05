--!strict
--[[
	Compile-time checks: modules requiring the Flux shim and `Flux.Compat` keep full types.
	`luau-lsp analyze` type-checks this file during lint; it is never run.
]]

const Flux = require("../../src/Flux")

const count: Flux.Node<number> = Flux.signal(0)
const label: Flux.Reactive<string> = function()
	return `Count: {count:get()}`
end
const _props: Flux.Props<"TextLabel", { tone: "muted"? }> = { Text = label, tone = "muted" }
const _children: Flux.Children = { Flux.new("Frame")({}) }
const _compat: Flux.Datatypes = Flux.Compat
const _color: Color3 = Flux.Compat.Color3.new()
const _syncScope: Flux.SyncWriteScope = "player"
const _model: Flux.Model<string> = Flux.model(Flux.signal("hi"))
const _propVal: Flux.PropValue<string> = _model
const _other: Flux.Otherwise = Flux.otherwise

const _ = { _props, _children, _compat, _color, _syncScope, _propVal, _other }

return nil
