--!strict
--[[
	Compile-fail checks for component props. Lint requires a type error on every marked line and on no other line, so a
	props type that quietly accepts these calls fails lint even though a normal analysis would pass.
]]

const Flux = require("../../../src")

type ButtonProps = Flux.Props<"TextButton", {
	label: Flux.Reactive<string>,
	variant: Flux.Reactive<"filled" | "tonal">?,
}>

const function Button(_props: ButtonProps): TextButton
	return Flux.new("TextButton")({})
end

Button({ label = 5 }) -- expect-error: label is not a string
Button({ label = "Save", variant = "ghost" }) -- expect-error: variant is not one of the options
Button({ label = "Save", Size = "big" }) -- expect-error: Size is not a UDim2
Button({ variant = "tonal" }) -- expect-error: label is required
Button({ label = "Save", nonexistent = 1 }) -- expect-error: unknown prop
type ReadOnlyHost = { read Locked: number, Name: string }
const function idNum(v: number): number
	return v
end

Button({ label = "Save", __EVENT = { Text = 123 } }) -- expect-error: __EVENT change listener must be a function
const _badRef = Flux.new("Frame")({ __REF = 123 }) -- expect-error: __REF expects a callback or state node
const _badRefClass = Flux.new("Frame")({ __REF = Flux.signal(nil :: TextLabel?) }) -- expect-error: State<TextLabel?> is incompatible with Frame
const _badTextNode = Flux.new("TextLabel")({ Text = Flux.signal(123) }) -- expect-error: Text expects string or Node<string>
const _badReadOnly: Flux.Props<ReadOnlyHost> = { Locked = 1 } -- expect-error: read-only properties map to nil
const _badDeferredOn: Flux.Node<number> = Flux.computed(Flux.on(Flux.signal(1), idNum, true)) -- expect-error: deferred Flux.on returns (number?) -> number?
const _badFrame: Flux.Props<"Frame"> = { BackgroundTransparency = "opaque" } -- expect-error: BackgroundTransparency is a number
const _badCleanNum = Flux.new("Frame")({ __CLEAN = { 123 } }) -- expect-error: __CLEAN rejects non-Cleanable array items

-- Own props given as an intersection merge like a single table: every part's members are checked.
type FieldProps = Flux.Props<"Frame", { label: string } & { help: string? }>
const _field: FieldProps = { label = "Name", help = 5 } -- expect-error: help is not a string
const _missing: FieldProps = { help = "Shown under the field" } -- expect-error: label is required

const DEFAULT_OWN = Flux.own({ label = Flux.prop("ok") })
const function DefaultOwnComp(props: Flux.Props<"Frame", typeof(DEFAULT_OWN)>): Frame
	const own, rest = Flux.split(props, DEFAULT_OWN)
	const _badLabel: number = own.label -- expect-error: unwrapped DefaultProp<string> is a string
	const _badSize = own.Size -- expect-error: Size is not in DEFAULT_OWN
	return Flux.new("Frame")(rest)
end
const _okDefaultOwn = DefaultOwnComp({})
const _badDefaultOwn = DefaultOwnComp({ label = 123 }) -- expect-error: label expects string

const FAST_OWN = Flux.own({ title = Flux.prop() :: string? })
const function FastOwnComp(props: Flux.Props<"Frame", typeof(FAST_OWN)>): Frame
	const own, rest = Flux.split(props, FAST_OWN)
	const _badTitle: number = own.title -- expect-error: title is string?
	const _badFastSize = own.Size -- expect-error: Size is not in FAST_OWN
	return Flux.new("Frame")(rest)
end
const _badFastOwn = FastOwnComp({ title = 123 }) -- expect-error: title expects string?

const SPLIT_OWN_SCHEMA = Flux.own({ title = Flux.prop() :: Flux.Reactive<string> })
const function SplitOwnFailComp(props: Flux.Props<"Frame", typeof(SPLIT_OWN_SCHEMA)>): Frame
	const own, rest = Flux.splitOwn(props, SPLIT_OWN_SCHEMA)
	const _badSplitOwnTitle: number = own.title -- expect-error: title is Flux.Reactive<string>, not number
	const _badSplitOwnSize = own.Size -- expect-error: Size is not in SPLIT_OWN_SCHEMA
	return Flux.new("Frame")(rest)
end
const _badSplitOwnInput = SplitOwnFailComp({ title = 123 }) -- expect-error: title expects Flux.Reactive<string>

const SPLIT_OWN_OPT_SCHEMA = Flux.own({ gap = Flux.prop(8), title = Flux.prop() :: string })
const function SplitOwnOptFailComp(props: Flux.Props<"Frame", typeof(SPLIT_OWN_OPT_SCHEMA)>?): Frame
	const own, rest = Flux.splitOwn(props, SPLIT_OWN_OPT_SCHEMA)
	const _badGap: string = own.gap -- expect-error: DefaultProp<number> unwraps to number
	const _badTitle: string = own.title -- expect-error: optional props makes non-defaulted key optional
	return Flux.new("Frame")(rest)
end

const _badChildNum = Flux.new("Frame")({ 123 }) -- expect-error: numbers are not valid children
const _badChildBool = Flux.new("Frame")({ true }) -- expect-error: booleans are not valid children
const _badChildStr = Flux.new("Frame")({ "hello" }) -- expect-error: strings are not valid children
const _badChildColor = Flux.new("Frame")({ Color3.new() }) -- expect-error: Color3 is not a valid child
const _badChildUDim2 = Flux.new("Frame")({ UDim2.new() }) -- expect-error: UDim2 is not a valid child
const _badChildVec3 = Flux.new("Frame")({ Vector3.zero }) -- expect-error: Vector3 is not a valid child
const _strModel = Flux.model(Flux.signal("hello"))
const _badChildModel = Flux.new("Frame")({ _strModel }) -- expect-error: Model<T> is not a valid child
const _badModelAsStr: string = _strModel -- expect-error: Model<string> is not a plain string
const _badModelMethod = _strModel:upper() -- expect-error: Model<string> does not expose string methods

const _g1 = Flux.own({ a = Flux.prop() :: number })
const _g2 = Flux.own({ b = Flux.prop() :: string })
const _g3 = Flux.own({ c = Flux.prop() :: boolean })
const _p3: { a: number, b: string, c: boolean, d: number? } = { a = 1, b = "x", c = true, d = 2 }
const _o1, _o2, _o3, _rest3 = Flux.split(_p3, _g1, _g2, _g3)
const _leakedA: number? = _rest3.a -- expect-error: SplitRest omits keys claimed by g1/g2/g3

return nil
