--!strict
--[[
	Compile-fail checks for `Flux.property`, `Flux.attr`, `Flux.tag`, `Flux.changed`, `Flux.ref`, and `Flux.clean`.
	Lint requires a type error on every marked line and on no other line.
]]

const Flux = require("../../../src")

const box = Instance.new("TextBox")
const dynProp: string = "Name"

-- Flux.property: strict return types and unknown return for dynamic strings
const _text: Flux.Node<number> = Flux.property(box, "Text") -- expect-error: Text is a string
const _size: string = Flux.property(box, "AbsoluteSize"):get() -- expect-error: AbsoluteSize is a Vector2
const _badDynProp: Flux.Node<number> = Flux.property(box, dynProp) -- expect-error: dynamic string key returns Node<unknown>, not Node<any>

-- Flux.attr: reject invalid scalar inputs
const _badAttrScalar = Flux.attr(123) -- expect-error: Flux.attr expects (name, value), map, or (instance, name)
const _badAttrSignal = Flux.attr(Flux.signal(1)) -- expect-error: Flux.attr rejects Signal as attr map
const _badAttrModel = Flux.attr(Flux.model(Flux.signal(1))) -- expect-error: Flux.attr rejects Model as attr map
const _badAttrDir = Flux.attr(Flux.attr("Kind", "Btn")) -- expect-error: Flux.attr rejects Directive as attr map
const _badPortalDir = Flux.portal(box, Flux.attr("Kind", "Btn")) -- expect-error: Flux.portal rejects Directive children

-- Flux.tag: return type and invalid scalar / model value checks
const _tag: string = Flux.tag(box, "Focused"):get() -- expect-error: Flux.tag(inst, name) returns Node<boolean>
const _badTagNum = Flux.tag(123) -- expect-error: Flux.tag expects a tag name, spec, or (instance, tag)
const _badTagModelNum = Flux.tag("Active", Flux.model(Flux.signal(123))) -- expect-error: named tag model expects boolean signal

-- Flux.changed: listener validation
const _badChanged = Flux.changed("Text", Flux.signal("")) -- expect-error: a node is not a listener
const _badChangedTag = Flux.changed.tag("Focused", function(_v: number) end) -- expect-error: tag listener receives boolean

-- Flux.ref & opaque Directive
const _badRefScalar = Flux.ref(123) -- expect-error: Flux.ref expects a callback or state node
const _wrongCallback: Flux.Listeners<"Frame"> = {
	Visible = function(_value: string) end, -- expect-error: Visible passes a boolean
}
const _wrongStyle: Flux.Props<"Frame"> = {
	Size = "wrong", -- expect-error: style uses the target class
}
const _wrongRef: Flux.State<Frame?> = Flux.signal(nil :: TextBox?) -- expect-error: ref type must match
const _badRefNumber = Flux.ref(Flux.signal(123)) -- expect-error: a ref stores an Instance
const _badListener = Flux.changed({ Visible = 5 }) -- expect-error: property listeners are functions
const _badAttrListener = Flux.changed.attr({ Level = 5 }) -- expect-error: attribute listeners are functions
const _badTagListener = Flux.changed.tag({ Active = 5 }) -- expect-error: tag listeners are functions
const _badTagValue = Flux.tag({ Active = 5 }) -- expect-error: named tags take booleans or bindings
const _forgedDir: Flux.Directive = { __fluxDirective = true } -- expect-error: plain table cannot forge opaque Directive

-- Inline property getter & property value type checking
const _badInlineGetter = Flux.new("TextLabel")({
	Text = function()
		return 123 -- expect-error: inline Text getter must return string, not number
	end,
})
const _badSize = Flux.new("Frame")({ Size = "not a UDim2" }) -- expect-error: Size expects UDim2
Flux.edit(box)({ BorderMode = Flux.signal(123) }) -- expect-error: Enum.BorderMode signal preserves strict enum type

-- Flux.clean
const _badCleanNum = Flux.clean({ 123 }) -- expect-error: Flux.clean rejects non-Cleanable array items
const _badCleanScalar = Flux.clean(123) -- expect-error: Flux.clean rejects non-Cleanable scalars

-- Child strictness
const _plainRec: { foo: number } = { foo = 1 }
const _badChildTypeRecord: Flux.Child = _plainRec -- expect-error: arbitrary record table is not a Child
const _badChildTypeArr: Flux.Child = { 123 } -- expect-error: numeric array of numbers is not a Child
const _badChildTypeModel: Flux.Child = Flux.model(Flux.signal("x")) -- expect-error: Model is not a Child
const _badChildTypeScope: Flux.Child = Flux.scope(function() end) -- expect-error: Scope is not a Child
const _badChildTypeSlot: Flux.Child = Flux.Clock.slot() -- expect-error: ClockSlot is not a Child

-- Flux(...) call overloads
const _badInstance = Flux(box) -- expect-error: an instance requires a property name
const _badInstanceKey = Flux(box, "NotAProperty") -- expect-error: the shorthand requires a known property
const _badProperty = Flux(box, 3) -- expect-error: property names must be strings
const _badPropertyKey = Flux.property(box, 3) -- expect-error: property names must be strings
const _missingKey = Flux.property(box, "NotAProperty") -- expect-error: reject unknown literal keys
const _eventKey = Flux.property(box, "FocusLost") -- expect-error: an event is not a property
const _methodKey = Flux.property(box, "Destroy") -- expect-error: a method is not a property
const _badParent = Flux.new("Frame")({ Parent = Flux.model(Flux.signal(box)) }) -- expect-error: parent writes may include nil
const _badMirror: Flux.PropValue<Instance?> = Flux.model(Flux.signal(box)) -- expect-error: model cannot accept broader values
const _badCallText: number = Flux(box, "Text"):get() -- expect-error: Flux(box, "Text") returns Node<string>
const _badCallArity = Flux(box, "Text", "Text") -- expect-error: Flux(...) rejects 3 arguments
const _badAttrAssign: number = Flux.attr(box, "Health"):get() -- expect-error: Flux.attr(inst, name) returns Node<unknown>, not any
const _badPortalSel = Flux.portal(box, Flux.Find.Child("A")({})) -- expect-error: Flux.portal rejects Find Selection
const _badPortalAction = Flux.portal(box, function(_inst: Instance) end) -- expect-error: Flux.portal rejects (Instance) -> () action

-- Union instance targets only expose properties shared by every arm
const unionInst: TextButton | Frame = Instance.new("TextButton")
const _badUnionProp = Flux.property(unionInst, "Text") -- expect-error: Text does not exist on Frame arm of TextButton | Frame
const _badUnionCall = Flux(unionInst, "Text") -- expect-error: Text does not exist on Frame arm of TextButton | Frame
const _badUnionListener: Flux.Listeners<TextButton | Frame> = {
	Text = function(_v: string) end, -- expect-error: Text does not exist on Frame arm of TextButton | Frame
}

Flux.Responsive.config.mode = "widest" -- expect-error: not a scale mode
Flux.Responsive.config.breakpoints = { phone = "wide" } -- expect-error: a threshold is a number

return nil
