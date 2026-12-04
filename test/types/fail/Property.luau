--!strict
--[[
	Compile-fail checks for `Flux.property`, `_Prop`, and `__EVENT` change listeners. Lint requires a type error on
	every marked line and on no other line.
]]

const Flux = require("../../../src")

const box = Instance.new("TextBox")

const _text: Flux.Node<number> = Flux.property(box, "Text") -- expect-error: Text is a string
const _size: string = Flux.property(box, "AbsoluteSize"):get() -- expect-error: AbsoluteSize is a Vector2
const _tag: string = Flux.property(box, "#Focused"):get() -- expect-error: a tag property is boolean
Flux.edit(box)({ __EVENT = { FocusLost = function() end } }) -- expect-error: a signal is not a property listener
Flux.edit(box)({ __EVENT = { Text = function(_value: number) end } }) -- expect-error: Text changes to a string
Flux.edit(box)({ __EVENT = { Text = Flux.signal("") } }) -- expect-error: a node is not a listener
Flux.edit(box)({ _Text = function(_value: number) end }) -- expect-error: _Text listener receives a string
Flux.edit(box)({ __TAG = 123 }) -- expect-error: __TAG expects a tag, list, or map, not a number
Flux.edit(box)({ __TAG = { Active = 123 } :: { [string]: number } }) -- expect-error: __TAG map entry expects boolean/node/model
Flux.edit(box)({ BorderMode = Flux.signal(123) }) -- expect-error: Enum.BorderMode signal preserves strict enum type
const _badCallText: number = Flux(box, "Text"):get() -- expect-error: Flux(box, "Text") returns Node<string>
const _badCallArity = Flux(box, "Text", "Text") -- expect-error: Flux(...) rejects 3 arguments

return nil
