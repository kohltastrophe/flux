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
const _badUnknown: ButtonProps = { label = "Save", nonexistent = 1 } -- expect-error: unknown prop
type ReadOnlyHost = { read Locked: number, Name: string }
const function idNum(v: number): number
	return v
end

const _badEventKey: ButtonProps = { label = "Save", __EVENT = { Text = 123 } } -- expect-error: removed __EVENT key is an unknown prop
const _badAttrKey: ButtonProps = { label = "Save", __ATTR = { Kind = "Btn" } } -- expect-error: removed __ATTR key is an unknown prop
const _badTagKey: ButtonProps = { label = "Save", __TAG = "Active" } -- expect-error: removed __TAG key is an unknown prop
const _badTextNode = Flux.new("TextLabel")({ Text = Flux.signal(123) }) -- expect-error: Text expects string or Node<string>
const _badReadOnly: Flux.Props<ReadOnlyHost> = { Locked = 1 } -- expect-error: read-only properties are omitted from Flux.Props
const _badAbsPos: Flux.Props<"Frame"> = { AbsolutePosition = Vector2.new(1, 2) } -- expect-error: AbsolutePosition is read-only
const _badClassName: Flux.Props<"Frame"> = { ClassName = "TextLabel" } -- expect-error: ClassName is read-only
const _badInternalProp: Flux.Props<"TextBox"> = { ManualFocusRelease = true } -- expect-error: ManualFocusRelease is RobloxScriptSecurity
const _badMixedRo: Flux.Props<"WeldConstraint"> = { Active = true } -- expect-error: Active is read-only on WeldConstraint
const _badGuiObjRo: Flux.Props<"GuiObject"> = { AbsoluteSize = Vector2.zero } -- expect-error: abstract GuiObject rejects read-only AbsoluteSize
const _badDirectFrameRo: Flux.Props<Frame> = { AbsolutePosition = Vector2.zero } -- expect-error: direct Frame target rejects read-only AbsolutePosition
const _badDeferredOn: Flux.Node<number> = Flux.computed(Flux.on(Flux.signal(1), idNum, true)) -- expect-error: deferred Flux.on returns (number?) -> number?
const _badFrame: Flux.Props<"Frame"> = { BackgroundTransparency = "opaque" } -- expect-error: BackgroundTransparency is a number
const _badCleanKey: ButtonProps = { label = "Save", __CLEAN = function() end } -- expect-error: removed __CLEAN key is an unknown prop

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

const _strModel = Flux.model(Flux.signal("hello"))
const _badModelAsStr: string = _strModel -- expect-error: Model<string> is not a plain string
const _badModelMethod = _strModel:upper() -- expect-error: Model<string> does not expose string methods

const _g1 = Flux.own({ a = Flux.prop() :: number })
const _g2 = Flux.own({ b = Flux.prop() :: string })
const _g3 = Flux.own({ c = Flux.prop() :: boolean })
const _p3: { a: number, b: string, c: boolean, d: number? } = { a = 1, b = "x", c = true, d = 2 }
const _o1, _o2, _o3, _rest3 = Flux.split(_p3, _g1, _g2, _g3)
const _leakedA: number? = _rest3.a -- expect-error: SplitRest omits keys claimed by g1/g2/g3

-- Child validation, inline action class inference, and contravariant Directive<T> host checks
const _badChildNum = Flux.new("Frame")({ 123 }) -- expect-error: numbers are not valid children
const _badChildBool = Flux.new("Frame")({ true }) -- expect-error: booleans are not valid children
const _badChildStr = Flux.new("Frame")({ "hello" }) -- expect-error: strings are not valid children
const _badActionProp = Flux.new("Frame")({
	function(frame)
		const _wrong: string = frame.AbsoluteSize -- expect-error: inline action infers Frame (AbsoluteSize is Vector2)
	end,
})
const _badRefSigClass = Flux.new("Frame")({ Flux.ref(Flux.signal(nil :: TextLabel?)) }) -- expect-error: State<TextLabel?> is incompatible with Frame
const _badRefCbClass = Flux.new("Frame")({ Flux.ref(function(_l: TextLabel) end) }) -- expect-error: TextLabel ref callback is incompatible with Frame
const _badRefUnannotated = Flux.new("Frame")({
	Flux.ref(function(f) -- expect-error: AbsoluteSize on Frame is Vector2, not string
		const _wrong: string = f.AbsoluteSize
	end),
})
const _badChangedProp = Flux.new("Frame")({ Flux.changed("NotAProp", function() end) }) -- expect-error: NotAProp does not exist on Frame
const _badChangedKeyNum = Flux.new("Frame")({ Flux.changed(123, function() end) }) -- expect-error: property name must be a string
const _badChangedType = Flux.new("Frame")({ Flux.changed("AbsoluteSize", function(_v: string) end) }) -- expect-error: AbsoluteSize is Vector2, not string
const _badChangedMapProp = Flux.new("Frame")({ Flux.changed({ NotAProp = function() end }) }) -- expect-error: NotAProp does not exist on Frame
const _badChangedMapType = Flux.new("Frame")({ Flux.changed({ AbsoluteSize = function(_v: string) end }) }) -- expect-error: AbsoluteSize is Vector2, not string
const _editBox = Instance.new("TextBox")
Flux.edit(_editBox)({ Flux.changed("Text", function(_v: number) end) }) -- expect-error: TextBox.Text is string, not number
Flux.edit(_editBox)({ Flux.ref(Flux.signal(nil :: TextLabel?)) }) -- expect-error: State<TextLabel?> is incompatible with TextBox

-- Class name singleton validation (Flux.new, Flux.Find.*Class, Flux.Props, Flux.Listeners)
const _badNewTypo = Flux.new("Fram") -- expect-error: typo class name rejected in Flux.new
const _badNewAbstract = Flux.new("GuiObject") -- expect-error: abstract NotCreatable class rejected in Flux.new
const _badNewService = Flux.new("Players") -- expect-error: Service class rejected in Flux.new
const _badFindClass = Flux.Find.ChildClass("NotAClass") -- expect-error: unknown class name rejected in Flux.Find.ChildClass
const _BadRow = Flux.template(function(props: { title: string })
	return Flux.new "TextLabel" { Text = props.title }
end)
_BadRow({ title = 5 }) -- expect-error: a row checks its props
const _badHandlerParam = Flux.new "TextButton" { Activated = function(_input: string) end } -- expect-error: Activated passes an InputObject
const _badTagName = Flux.tag({ Flux.signal(5) }) -- expect-error: listed tags are names
const _badTagValue = Flux.tag("Active", "yes") -- expect-error: a tag's value is a boolean
const function _writesProps(props: Flux.Props<"Frame">)
	props.Name = "Card" -- expect-error: props are read-only; copy them with Flux.split first
end
const _badEasing: Flux.TweenConfig = { EasingStyle = "Quadratic" } -- expect-error: unknown easing style
const _badPropsClass: Flux.Props<"NotAClass"> = {} -- expect-error: unknown class name rejected in Flux.Props
const _badListenersClass: Flux.Listeners<"NotAClass"> = {} -- expect-error: unknown class name rejected in Flux.Listeners

-- Flux.changed rejects methods, signals, and unreadable properties (including subclass & class-scoped entries)
const _badChangedDestroy = Flux.new("Frame")({ Flux.changed("Destroy", function() end) }) -- expect-error: Destroy is a method, not a property
const _badChangedSignal = Flux.new("Frame")({ Flux.changed("Changed", function() end) }) -- expect-error: Changed is an RBXScriptSignal
const _badChangedUnreadable = Flux.new("Frame")({ Flux.changed("SourceAssetId", function() end) }) -- expect-error: SourceAssetId is unreadable
const _badChangedMapDestroy = Flux.new("Frame")({ Flux.changed({ Destroy = function() end }) }) -- expect-error: map rejects Instance methods
const _badChangedMapUnreadable = Flux.new("Frame")({ Flux.changed({ SourceAssetId = function() end }) }) -- expect-error: map rejects unreadable properties
const _badChangedActivated = Flux.new("TextButton")({ Flux.changed("Activated", function() end) }) -- expect-error: Activated is a subclass event, not a property
const _badChangedInputBegan = Flux.new("Frame")({ Flux.changed("InputBegan", function() end) }) -- expect-error: InputBegan is a subclass event, not a property
const _badChangedTweenPos = Flux.new("Frame")({ Flux.changed("TweenPosition", function() end) }) -- expect-error: TweenPosition is a subclass method, not a property
const _badChangedCapture = Flux.new("TextBox")({ Flux.changed("CaptureFocus", function() end) }) -- expect-error: CaptureFocus is a subclass method, not a property
const _badChangedIsFocused = Flux.new("TextBox")({ Flux.changed("IsFocused", function() end) }) -- expect-error: IsFocused is a method on TextBox
const _badChangedLoaded = Flux.new("Sound")({ Flux.changed("Loaded", function() end) }) -- expect-error: Loaded is an event on Sound
const _badChangedPluginVis = Flux.new("PluginAction")({ Flux.changed("Visible", function(_v: boolean) end) }) -- expect-error: Visible is unreadable on PluginAction
const _frameOrPlugin: Frame | PluginAction = Instance.new("Frame")
Flux.edit(_frameOrPlugin)({ Flux.changed("Visible", function(_v: boolean) end) }) -- expect-error: Visible is unreadable on union arm PluginAction
const _badChangedMapActivated = Flux.new("TextButton")({ Flux.changed({ Activated = function() end }) }) -- expect-error: map rejects subclass events
const _badChangedMapPluginVis = Flux.new("PluginAction")({ Flux.changed({ Visible = function(_v: boolean) end }) }) -- expect-error: map rejects class-scoped unreadable properties

-- Invalid props and listeners on class-name unions
const _badUnionClassProp: Flux.Props<"Frame" | "TextLabel"> = { Text = "Hi" } -- expect-error: Text is not shared by Frame and TextLabel
const _badUnionClassType: Flux.Props<"Frame" | "TextLabel"> = { BackgroundTransparency = "opaque" } -- expect-error: BackgroundTransparency expects number on Frame | TextLabel
const _badUnionClassRo: Flux.Props<"Frame" | "TextLabel"> = { AbsoluteSize = Vector2.zero } -- expect-error: AbsoluteSize is read-only on Frame | TextLabel
const _badUnionClassListener: Flux.Listeners<"Frame" | "TextLabel"> = { Text = function(_v: string) end } -- expect-error: Text is not shared by Frame and TextLabel

return nil
