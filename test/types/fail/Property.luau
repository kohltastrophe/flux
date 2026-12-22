--!strict
--[[
	Compile-fail checks for `Flux.property`, `Flux.attr`, `Flux.tag`, `Flux.changed`, `Flux.ref`, and `Flux.clean`.
	Lint requires a type error on every marked line and on no other line.
]]

const Flux = require("../../../src")

const box = Instance.new("TextBox")

const _text: Flux.Node<number> = Flux.property(box, "Text") -- expect-error: Text is a string
const _size: string = Flux.property(box, "AbsoluteSize"):get() -- expect-error: AbsoluteSize is a Vector2
const _tag: string = Flux.tag(box, "Focused"):get() -- expect-error: Flux.tag(inst, name) returns Node<boolean>
const _badChanged = Flux.changed("Text", Flux.signal("")) -- expect-error: a node is not a listener
const _badChangedMap = Flux.changed({ Text = Flux.signal("") } :: { [string]: Flux.State<string> }) -- expect-error: a node is not a listener
const _badChangedTag = Flux.changed.tag("Focused", function(_v: number) end) -- expect-error: tag listener receives boolean
const _badTagNum = Flux.tag(123) -- expect-error: Flux.tag expects a tag name, spec, or (instance, tag)
const _badTagMap = Flux.tag({ Active = 123 } :: { [string]: number }) -- expect-error: tag map entry expects boolean/node/model
const _badTagModel = Flux.tag(Flux.model(Flux.signal(true))) -- expect-error: bare Flux.model is not a tag spec
const _badRefNum = Flux.ref(Flux.signal(0)) -- expect-error: Flux.ref expects State<Instance?>, not State<number>
const _badRefScalar = Flux.ref(123) -- expect-error: Flux.ref expects a callback or state node
const _badCleanNum = Flux.clean({ 123 }) -- expect-error: Flux.clean rejects non-Cleanable array items
const _badCleanScalar = Flux.clean(123) -- expect-error: Flux.clean rejects non-Cleanable scalars
Flux.edit(box)({ BorderMode = Flux.signal(123) }) -- expect-error: Enum.BorderMode signal preserves strict enum type
const _badCallText: number = Flux(box, "Text"):get() -- expect-error: Flux(box, "Text") returns Node<string>
const _badCallArity = Flux(box, "Text", "Text") -- expect-error: Flux(...) rejects 3 arguments

return nil
