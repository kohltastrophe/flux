--!strict
const Flux = require("../../src")

type Node<T> = Flux.Node<T>
type Reactive<T> = Flux.Reactive<T>

const name = Flux.signal("Save")
const count = Flux.signal(1)
const tone = Flux.signal("tonal" :: "filled" | "tonal")
const tint = Flux.signal(Color3.new(1, 1, 1))

type Option = { value: string, label: Reactive<string> }
type Props = {
	label: Reactive<string>,
	hint: Reactive<string?>?,
	color: Reactive<Color3 | string>?,
	variant: Reactive<"filled" | "tonal">?,
	options: Reactive<{ Option }>?,
}
const function Button(_props: Props) end

Button({ label = name, hint = name, color = tint, variant = tone })
Button({ label = "Save", variant = "filled", options = { { value = "a", label = "A" } } })
Button({
	label = function()
		return `{count()} items`
	end,
	options = { { value = "b", label = name } },
})
Button({ label = Flux.computed(function()
	return "Computed"
end) })

const anyLabel: Reactive<string> = name
const maybeLabel: Reactive<string>? = nil
const _read: string = Flux.read(anyLabel)
const _raw: string = Flux.raw(anyLabel)
const _maybe: string? = Flux.read(maybeLabel)
const _getter: number = Flux.read(function()
	return count() + 1
end)
const _value: boolean = Flux.read(true)
const _literal: "filled" | "tonal" = Flux.read(tone)

const function doubled<A>(value: A): Node<Flux.Unwrap<A>>
	return Flux.computed(function()
		return Flux.read(value)
	end) :: any
end
const _doubled: Node<number> = doubled(count)

const _signal: Flux.State<number> = Flux.signal(5)
const _signalAlias: Flux.Signal<number> = Flux.signal(6)
const _isTrack: boolean = Flux.isTracking()
const _isReact: boolean = Flux.isReactive(_signalAlias)
const _contentNone: Content = Flux.Compat.Content.none
const _collected: Node<{ Instance }> = Flux.collection("Frame", nil)
const _signalAsNode: Node<number> = _signal
const _terseSig: Flux.State<number> = Flux(5)
const _terse: number = _terseSig:set(6)
const _terseAsNode: Node<any> = Flux(0)
const _alwaysSig: Flux.State<number> = Flux.signal(0, false)
const _alwaysComp: Node<number> = Flux.computed(function()
	return _alwaysSig()
end, false)
const _alwaysGet, _alwaysSet = Flux.createSignal(0, false)
const _alwaysMemo: () -> number = Flux.createMemo(function()
	return _alwaysGet()
end, false)
const _alwaysSafe: Node<number> = Flux.safe(function()
	return _alwaysSet(1)
end, 0, false)
const _derived: Node<string> = Flux.computed(function()
	return name() .. "!"
end)
const getCount, setCount = Flux.createSignal(10)
const _fastVal: number = setCount(getCount() + 1)
const fastMemo: () -> number = Flux.createMemo(function()
	return getCount() * 2
end)
const _memoVal: number = fastMemo()
const fastScope = Flux.scope(function()
	Flux.createEffect(function()
		const _ = fastMemo()
	end)
end)
fastScope:Destroy()
const _asyncStale = Flux.async(
	count,
	function(id: number, _prev: string?, _refetching: unknown, isStale: () -> boolean): string
		return if isStale() then "" else tostring(id)
	end
)
const _hereFn = Flux.here()
const _hereCheck: number? = _hereFn(function(): number
	return 42
end)
const _clockSlot: Flux.ClockSlot = Flux.Clock.slot()
const _singleSel: Flux.Selector<number> = Flux.selector(count)
const _selHit: boolean = _singleSel(1)

const frame = Flux.new("Frame")({})
const _shown: Node<Frame?> = Flux.show(count, function()
	return Flux.new("Frame")({})
end)
const _either: Node<(Frame | TextLabel)?> = Flux.show(count, function()
	return Flux.new("Frame")({})
end, function()
	return Flux.new("TextLabel")({})
end)
const _presence: Node<Frame?> = Flux.presence(count, function(_visible: () -> boolean, done: () -> ())
	done()
	return Flux.new("Frame")({})
end)
const _picked: Node<number | string> = Flux.pick(count, 1, name)
const _fallback: Node<string> = Flux.fallback(maybeLabel, "Untitled")
const _mapped: Node<{ string }> = Flux.forValue(function()
	return { "a", "b" }
end, function(_index, value: string)
	return string.upper(value)
end)
const _indexed: Node<{ number }> = Flux.forIndex(Flux.signal({ 1, 2 }), function(_index, item: () -> number)
	return item() * 2
end)
type KeyedRow = { id: number, label: string }
const _keyed: Node<{ string }> = Flux.forKey(Flux.signal({ { id = 1, label = "A" } } :: { KeyedRow }), function(row)
	return row.id
end, function(index, row)
	return `{index()}:{row().label}`
end)
const spring = Flux.spring(count, 4)
const _spring: number = spring()
spring:impulse(2)
const _springOptOut: Flux.Spring<number> = Flux.spring(count, 4, 1, nil, false)
const _springReduced: Flux.Spring<number> = Flux.spring(0, nil, nil, nil, true)
const _tween: Node<number> = Flux.tween(function()
	return count() * 10
end)

const theme = Flux.context("dark")
const _theme: string = theme:get()
const _provided: number = theme:provide("light", function()
	return 1
end)
const profile = Flux.async(count, function(id: number, previous: string?): string
	return previous or tostring(id)
end)
const _data: string? = profile.data()
const once = Flux.async(function(): number
	return 1
end)
const _once: number? = once.data()
const queryAsync = Flux.async(function()
	return { region = "US", page = 1 }
end, function(query)
	return `{query.region}:{query.page}`
end)
const _queryData: string? = queryAsync.data()
const maybeUser = Flux.signal(nil :: { name: string }?)
const _shownUser: Node<Frame?> = Flux.show(maybeUser, function(user)
	const _name: string = user().name
	return Flux.new("Frame")({})
end)
const _keyedUser: Node<(TextBox | TextLabel)?> = Flux.showKeyed(maybeUser, function(user)
	const draft = Flux.signal(user().name)
	return Flux.new("TextBox")({ Text = Flux.model(draft) })
end, function(falsyUser)
	const _rawUser: { name: string }? = falsyUser()
	return Flux.new("TextLabel")({})
end)
const _pad = Flux.padding(function()
	return { x = 8, y = UDim.new(0, 4) }
end)
const selected = Flux.selector(name)
const _isSelected: boolean = selected("Save")

const model = Flux.model(name)
const _modelNode: Node<any>? = Flux.modelNode(model)
const _isModel: boolean = Flux.isModel(model)
type SplitProps = { label: string, hint: string?, Name: string }
const splitProps: SplitProps = { label = "Save", Name = "Button" }
const OWN: { "label" | "hint" } = { "label", "hint" }
const own, rest = Flux.split(splitProps, OWN)
const _own: string = own.label
const _hint: string? = own.hint
const _rest: string = rest.Name
const SCHEMA = { label = Flux.prop() :: string, hint = Flux.prop() :: string? }
const schemaOwn, schemaRest = Flux.split(splitProps, SCHEMA)
const _schemaLabel: string = schemaOwn.label
const _schemaHint: string? = schemaOwn.hint
const _schemaRest: string = schemaRest.Name
const inlineOwn = Flux.split({ label = "Inline", Name = "Btn" }, SCHEMA)
const _inlineLabel: string = inlineOwn.label
const _inlineHint: string? = inlineOwn.hint
const loose = Flux.split(splitProps, { "label" })
const _loose: string? = loose.label
const cloned: SplitProps = Flux.split(splitProps)
const _clonedLabel: string = cloned.label
const g1, g2, gRest = Flux.split(splitProps, { "label" }, { "hint" })
const _g1: string? = g1.label
const _g2: string? = g2.hint
const _gRest: string? = gRest.Name

const state: Flux.State<string> = Flux.signal("idle")
state:set("busy")
const _asNode: Node<string?> = state
Flux.dispose({ name, frame, function() end })

state:onObserved(function() end)
const hooked: Node<number> = Flux.computed(function(): number
	return 2
end)
hooked:onObserved(function() end)
hooked:onUnobserved(function() end)
assert(hooked:peek() == 2)

const a, b = Flux.withOwner(nil, function(): (number, string)
	return 1, "two"
end)
const _a: number = a
const _b: string = b

const updatedCount: Flux.State<number> = count:update(function(cur: number): number
	return cur + 1
end)
const updatedSet: number = count:set(12)
const _updatedSpring: Flux.Spring<number> = spring:update(function(cur: number)
	return cur + 5
end)

const button = Flux.new("TextButton")({})
const activatedNode: Node<InputObject?> = Flux.fromSignal(button.Activated)
const downNode: Node<number> = Flux.fromSignal(button.MouseButton1Down, 0)
type CustomSignal<T> = { Connect: (self: CustomSignal<T>, listener: (payload: T) -> ()) -> () -> () }
const customSignal: CustomSignal<string> = nil :: any
const customMaybe: Node<string?> = Flux.fromSignal(customSignal)
const customSeeded: Node<string> = Flux.fromSignal(customSignal, "idle")

const retriedSafe: Node<number> = Flux.safe(function()
	return count()
end, function(_err, reset)
	reset()
	return 0
end)
const staticSafe: Node<number> = Flux.safe(function()
	return count()
end, 0)

const prevMemo = Flux.computed(function(prev: number?): number
	return (prev or 0) + count()
end)

const onSingle: Node<number?> = Flux.computed(Flux.on(count, function(cur: number, prev: number?, acc: number?)
	return (acc or 0) + cur - (prev or 0)
end))
const onTuple: Node<(number | string)?> =
	Flux.computed(Flux.on({ count, name }, function(cur: { number | string }, _prev: { number | string }?)
		return cur[1]
	end))
const _onEffect = Flux.effect(Flux.on(count, function(cur: number)
	return cur + 1
end))

const tweenObj: Flux.Tween<number> = Flux.tween(count, TweenInfo.new(0.2))
const _setTween: number = tweenObj:set(10)
const _setSpring: number = spring:set(10)
const _snappedTween: Flux.Tween<number> = tweenObj:snap():snap(5)
const _snappedSpring: Flux.Spring<number> = spring:snap():snap(10)

const _flexNum: UIFlexItem = Flux.flex(1)
const _flexCustom: UIFlexItem = Flux.flex("custom")
const _flexCfg: UIFlexItem = Flux.flex({ mode = "custom", grow = 2, shrink = 1, lineAlign = "center" })
const _flexSig: UIFlexItem = Flux.flex(count)
const _flexMaybe: UIFlexItem = Flux.flex(function()
	return if count() > 0 then "grow" else nil
end)
const _cornerMaybe: UICorner = Flux.corner(function()
	return if count() > 0 then 12 else nil
end)
const _scaleDefault: UIScale = Flux.scale()
const _scaleSig: UIScale = Flux.scale(count)

const _mappedFallback: Node<{ string | number }> = Flux.forValue(function()
	return { "a", "b" }
end, function(_index, value)
	return string.upper(value)
end, function()
	return 0
end)
const _indexedFallback: Node<{ number | string }> = Flux.forIndex(
	Flux.signal({ 1, 2 }),
	function(_index, item: () -> number)
		return item() * 2
	end,
	function()
		return "empty"
	end
)
const _keyedFallback: Node<{ string | boolean }> = Flux.forKey(
	Flux.signal({ { id = 1, label = "A" } } :: { KeyedRow }),
	function(row)
		return row.id
	end,
	function(index, row)
		return `{index()}:{row().label}`
	end,
	function()
		return false
	end
)

const _compat: Flux.Datatypes = Flux.Compat
const _compatIsRoblox: boolean = Flux.Compat.isRoblox
const _compatType: string = Flux.Compat.typeof(1)
const _compatColor: Color3 = Flux.Compat.Color3.new(1, 0, 0)

const _anySignal: any = Flux.signal(false)
const optStr = Flux.signal(nil :: string?)
const _optRead: string? = optStr()
const _optWrite: string? = optStr:set("a")
const _optForce: string? = optStr:set(nil, true)
const optNum = Flux.signal(nil :: number?)
const _optNumRead: number? = optNum()
const _optNumForce: number? = optNum:set(nil, true)
const _countForce: number = count:set(5, true)
const _springForce: number = spring:set(10, true)
const _tweenForce: number = tweenObj:set(10, true)
-- A type function over the target rejects every generic one, so `spring` and `tween` don't check for animatable types.
const function _springTo<T>(goal: Flux.Reactive<T>): Flux.Spring<T>
	return Flux.spring(goal, 6)
end
const optSpring: Flux.Spring<number?> = Flux.spring(0 :: number?)
const _optSpringRead: number? = optSpring()
const _optSpringWrite: number? = optSpring:set(1)
const _optSpringForce: number? = optSpring:set(nil, true)
const prevFast: () -> number = Flux.createMemo(function(prev: number?): number
	return (prev or 0) + 1
end)

const _showNonNil: Node<string | number> = Flux.show(count, function(v)
	return tostring(v())
end, function()
	return 0
end)
const _presVal: Node<string?> = Flux.presence(Flux.signal("hi" :: string?), function(_exiting, _done, val)
	const s: string = val()
	return s
end)
const _forKeyGeneric: Node<{ string }> = Flux.forKey(Flux.signal({ { id = "a" } }), function(item)
	return item.id
end, function(_idx, item)
	return item().id
end)

-- Strict Operators<T>, NoInfer union memo, Node<nil> effect, generic Here, switch + Otherwise, Store, Async, Cleanable
const v3Sig = Flux.signal(Vector3.one)
const cfSig = Flux.signal(CFrame.identity)
const litStrSig = Flux.signal("a" :: "a" | "b")
const _opAddNum: number = count + 1
const _opAddNumRev: number = 1 + count
const _opAddV3: Vector3 = v3Sig + Vector3.one
const _opMulV3: Vector3 = v3Sig * 2
const _opMulV3Rev: Vector3 = 2 * v3Sig
const _opMulCfV3: Vector3 = cfSig * Vector3.one
const _opMulCfCf: CFrame = cfSig * CFrame.identity
const _opCatStr: string = name .. "!"
const _opCatLit: string = litStrSig .. "!"
const _opUnmNum: number = -count
const _opUnmV3: Vector3 = -v3Sig
const _opModNum: number = count % 2
const _opCmpNum: boolean = count < count
const _opCmpStr: boolean = name <= name

const _unionMemo: Node<number | string> = Flux.computed(function(prev: (number | string)?): number | string
	if prev ~= nil then
		return prev
	end
	return if count() > 0 then 1 else "zero"
end)
const _effNode: Node<nil> = Flux.effect(function()
	local _ = count()
end)
const _hereScope = Flux.here()
const _hereNum: number?, _hereStr: string? = _hereScope(function(): (number, string)
	return 1, "ok"
end)
const _first, _second, _third, _fourth, _tail = _hereScope(function()
	return 1, "ok", true, Vector2.zero, 5
end)
if _first and _second and _third and _fourth and type(_tail) == "number" then
	const _sum: number = _first + #_second + _fourth.X + _tail
end
_hereScope(function() end)
const _switchExhaustive: Node<Frame | TextLabel> = Flux.switch(litStrSig)({
	a = function(): Frame
		return Flux.new("Frame")({})
	end,
	[Flux.otherwise] = function(): TextLabel
		return Flux.new("TextLabel")({})
	end,
})
const _otherKey = Flux.otherwise
const _numStore = Flux.store({ 1, 2, 3 })
Flux.Store.insert(_numStore, 4)
const _removedNum: number? = Flux.Store.remove(_numStore, 1)
Flux.Store.move(_numStore, 1, 2)
const _unwrappedStore: { number } = Flux.Store.unwrap(_numStore)
Flux.Store.reconcile(_numStore, { 10, 20 })
Flux.Store.Destroy(_numStore)
const _asyncHandle = Flux.async(count, function(n: number): string
	return tostring(n)
end)
_asyncHandle:refetch("manual")
const _customClean: Flux.Cleanable = {
	Destroy = function(_self: unknown) end,
}
Flux.cleanup(_customClean)
Flux.dispose({ _customClean, function() end })

-- Custom signal via Flux(...) call shorthand
const _callCustomMaybe: Node<string?> = Flux(customSignal)
const _callCustomSeeded: Node<string> = Flux(customSignal, "idle")
type CustomNumSig = { connect: (self: any, fn: (v: number) -> ()) -> () -> () }
const customNumSig: CustomNumSig = nil :: any
const _callCustomNum: Node<number> = Flux(customNumSig, 0)

-- Async Truthy narrowing
const optUserId = Flux.signal(nil :: string?)
const _asyncNarrowOpt = Flux.async(optUserId, function(id: string): number
	return #id
end)
const falseOrStr = Flux.signal(false :: false | string)
const _asyncNarrowFalse = Flux.async(falseOrStr, function(s: string): number
	return #s
end)

-- forKey / forIndex / forValue with dictionary tables and nullable lists
const dictSig = Flux.signal({ a = 1, b = 2 } :: { [string]: number })
const _dictForIndex: Node<{ [string]: number }> = Flux.forIndex(dictSig, function(k: string, item: () -> number)
	return #k + item()
end)
const _dictForValue: Node<{ [string]: string }> = Flux.forValue(dictSig, function(k: () -> string, v: number)
	return `{k()}:{v}`
end)
const _dictForKey: Node<{ [string]: string }> = Flux.forKey(dictSig, function(v: number)
	return v
end, function(k, item)
	return `{k()}:{item()}`
end)
const nullableListSig = Flux.signal(nil :: { string }?)
const _nullListForIndex: Node<{ number }> = Flux.forIndex(nullableListSig, function(i: number, item: () -> string)
	return i + #item()
end)
const _nullListForValue: Node<{ string }> = Flux.forValue(nullableListSig, function(_i, v: string)
	return string.upper(v)
end)
const _nullListForKey: Node<{ string }> = Flux.forKey(nullableListSig, function(v: string)
	return v
end, function(i, item)
	return `{i()}:{item()}`
end)

-- switch closed-union exhaustiveness, extern subtype key, and valid branch getter param
const modeSig = Flux.signal("a" :: "a" | "b")
const _switchClosedUnion: Node<Frame | TextLabel> = Flux.switch(modeSig)({
	a = function(v: () -> "a"): Frame
		const _k: string = v()
		return Flux.new("Frame")({})
	end,
	b = function(v: () -> "a" | "b"): TextLabel
		const _k: "a" | "b" = v()
		return Flux.new("TextLabel")({})
	end,
})
const _switchInferredParam: Node<string> = Flux.switch(modeSig)({
	a = function(v)
		print(v())
		return "a"
	end,
	b = function()
		return "b"
	end,
})
const _switchReturnsParam: Node<unknown> = Flux.switch(modeSig)({
	a = function(v)
		return v()
	end,
	b = function(v)
		return v()
	end,
})
const _syncAsState: Flux.State<number> = Flux.Sync("TypeSyncState", 0)
const enumItemSig = Flux.signal(Enum.KeyCode.A :: EnumItem)
const _switchExternSub: Node<number?> = Flux.switch(enumItemSig)({
	[Enum.KeyCode.A] = function(): number
		return 1
	end,
})

-- Regression checks: default Node/State/Signal generics, OpMul scalar LHS, safe<T, F>, async NoInfer previous
const _defaultNode: Flux.Node = count
const _defaultState: Flux.State = Flux.signal(nil :: unknown)
const _defaultSignal: Flux.Signal = Flux.signal(nil :: unknown)
const _v2Sig = Flux.signal(Vector2.one)
const _vecSig = Flux.signal(vector.one)
const _opMulScalarV3: Vector3 = 2 * Flux.signal(Vector3.one)
const _opMulNodeV3: Vector3 = count * Flux.signal(Vector3.one)
const _opMulScalarV2: Vector2 = 2 * _v2Sig
const _opMulNodeV2: Vector2 = count * _v2Sig
const _opMulScalarVec: vector = 2 * _vecSig
const _opMulNodeVec: vector = count * _vecSig
const _safeUnionStatic: Flux.Node<number | string> = Flux.safe(function()
	return count()
end, "fallback")
const _safeUnionFn: Flux.Node<number | string> = Flux.safe(function()
	return count()
end, function(_err, _reset)
	return "fallback"
end)
const _asyncNoInfer: Flux.Async<number> = Flux.async(count, function(n: number, prev)
	const _p: number? = prev
	return n + 1
end)
const _hereType: Flux.Here = Flux.here()
const _otherType: Flux.Otherwise = Flux.otherwise
const _boolSwitchSig = Flux.signal(true)
const _boolSwitchExhaustive: Node<string> = Flux.switch(_boolSwitchSig)({
	[true] = function(): string
		return "yes"
	end,
	[false] = function(): string
		return "no"
	end,
})
const maybeDefer: boolean = count:peek() > 1
const addRun = function(v: number, _prev: number?, last: number?): number
	return v + (last or 0)
end
const _onDeferNil: (prev: number?) -> number = Flux.on(count, addRun, nil)
const _onDeferTrue: (prev: number?) -> number? = Flux.on(count, addRun, true)
const _onDeferUnknown: (prev: number?) -> number? = Flux.on(count, addRun, maybeDefer)
const _onDeferFalse: (prev: number?) -> number = Flux.on(count, function(v: number): number
	return v + 1
end, false)
const _frozenTweenCfg: Flux.TweenConfig = table.freeze({
	Time = 0.25,
	EasingStyle = nil,
	EasingDirection = nil,
	RepeatCount = nil,
	Reverses = nil,
	DelayTime = 0.1,
	reducedMotion = nil,
})
const _frozenRespCfg: Flux.ResponsivePartialConfig = table.freeze({
	reference = nil,
	mode = nil,
	min = nil,
	max = nil,
	breakpoints = table.freeze({ phone = 500, tablet = 900 }),
	viewport = nil,
})

-- Nested unions flatten recursively through Truthy/NonNil in show, switch, and fallback
type MaybeTextOrFalse = string | false
const nestedCond = Flux.signal(nil :: MaybeTextOrFalse?)
const _nestedShow: Node<string?> = Flux.show(nestedCond, function(v)
	const _s: string = v()
	return _s
end)
type NestedInner = string | number
const nestedOpt = Flux.signal(nil :: NestedInner?)
const _nestedFallback: Node<string | number> = Flux.fallback(nestedOpt, "none")
type ModePair = "a" | "b"
const nestedMode = Flux.signal("a" :: ModePair | "c")
const _nestedSwitch: Node<Frame | TextLabel> = Flux.switch(nestedMode)({
	a = function(): Frame
		return Flux.new("Frame")({})
	end,
	b = function(): TextLabel
		return Flux.new("TextLabel")({})
	end,
	c = function(): Frame
		return Flux.new("Frame")({})
	end,
})

return {
	_fastVal,
	_defaultNode,
	_defaultState,
	_defaultSignal,
	_opMulScalarV3,
	_opMulNodeV3,
	_opMulScalarV2,
	_opMulNodeV2,
	_opMulScalarVec,
	_opMulNodeVec,
	_safeUnionStatic,
	_safeUnionFn,
	_asyncNoInfer,
	_memoVal,
	_terse,
	_alwaysComp,
	_alwaysMemo,
	_alwaysSafe,
	_asyncStale,
	prevFast,
	updatedCount,
	updatedSet,
	_updatedSpring,
	activatedNode,
	downNode,
	customMaybe,
	customSeeded,
	retriedSafe,
	staticSafe,
	prevMemo,
	onSingle,
	onTuple,
	_onEffect,
	_setTween,
	_setSpring,
	_snappedTween,
	_snappedSpring,
	_flexNum,
	_flexCustom,
	_flexCfg,
	_flexSig,
	_scaleDefault,
	_scaleSig,
	_signalAlias,
	_isTrack,
	_isReact,
	_contentNone,
	_collected,
	_mappedFallback,
	_indexedFallback,
	_keyedFallback,
	_compat :: any,
	_compatIsRoblox,
	_compatType,
	_compatColor,
	_showNonNil,
	_presVal,
	_forKeyGeneric,
	_opAddNum,
	_opAddNumRev,
	_opAddV3,
	_opMulV3,
	_opMulV3Rev,
	_opMulCfV3,
	_opMulCfCf,
	_opCatStr,
	_opCatLit,
	_opUnmNum,
	_opUnmV3,
	_opModNum,
	_opCmpNum,
	_opCmpStr,
	_unionMemo,
	_effNode,
	_hereNum,
	_hereStr,
	_switchExhaustive,
	_otherKey,
	_removedNum,
	_unwrappedStore,
	_callCustomMaybe,
	_callCustomSeeded,
	_callCustomNum,
	_asyncNarrowOpt,
	_asyncNarrowFalse,
	_dictForIndex,
	_dictForValue,
	_dictForKey,
	_nullListForIndex,
	_nullListForValue,
	_nullListForKey,
	_switchClosedUnion,
	_switchExternSub,
	_syncAsState,
	_hereType,
	_otherType,
	_boolSwitchExhaustive,
	_onDeferFalse,
	_frozenTweenCfg,
	_frozenRespCfg,
	_springTo,
	_nestedShow,
	_nestedFallback,
	_nestedSwitch,
}
