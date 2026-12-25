--!strict
--[[
	Compile-fail checks for reactive values. Lint requires a type error on every marked line and on no other line, so a
	`Reactive` or `Node` that quietly widens to `any` fails lint even though a normal analysis would pass.
]]

const Flux = require("../../../src")

type Props = { label: Flux.Reactive<string>, count: Flux.Reactive<number>? }
const function Label(_props: Props) end

const name = Flux.signal("Save")
const count = Flux.signal(1)
const function five(): number
	return 5
end
const runHere = Flux.here()
const _liveOnly: number = runHere(five) -- expect-error: disposed runners return nil
const first, second = runHere(function()
	return 1, "ok"
end)
const _wrongFirst: string? = first -- expect-error: the first value is a number when live
const _missingSecond: string = second -- expect-error: disposal also omits later values
const _wrongSecond: number? = second -- expect-error: the second value is a string when live
const function toText(id: number): string
	return tostring(id)
end
const function frame(): Frame
	return Flux.new("Frame")({})
end

Label({ label = count }) -- expect-error: a number node is not a string
Label({ label = "Save", count = name }) -- expect-error: a string node is not a number
Label({ label = five }) -- expect-error: the getter returns a number
const _read: number = Flux.read(name) -- expect-error: read keeps the node's type
const _getter: string = Flux.read(five) -- expect-error: read keeps the getter's type
const _node: Flux.Node<number> = name -- expect-error: nodes are not interchangeable across types
const _context: number = Flux.context("dark"):get() -- expect-error: the context holds a string
const _spring: string = Flux.spring(count)() -- expect-error: a spring keeps its target's type
const _async: number? = Flux.async(count, toText).data() -- expect-error: data is a string
const _shown: Flux.Node<TextLabel?> = Flux.show(count, frame) -- expect-error: show keeps the branch type
Flux.cleanup(5) -- expect-error: a number cannot be cleaned up
name:set(5) -- expect-error: a signal's writes are checked
Flux.computed(five):onObserved(5) -- expect-error: a hook takes a function
const _picked = Flux.split({ label = "a", Size = 1 } :: { label: string, Size: number }, { label = true }).Size -- expect-error: Size is not in the group
const getCount, setCount = Flux.createSignal(1)
const _badFastGet: string = getCount() -- expect-error: createSignal getter returns number
setCount("not a number") -- expect-error: createSignal setter checks value type
const readOnlyNode = Flux.computed(five)
readOnlyNode:set(10) -- expect-error: computed Node<T> is read-only (no :set)
readOnlyNode(10) -- expect-error: computed Node<T> is read-only (no call-write)
count(1) -- expect-error: direct writes require :set
count(nil) -- expect-error: explicit nil is not a read
Flux.spring(0)(1) -- expect-error: motion writes require :set
const _badSelKey: boolean = Flux.selector(count)("wrong") -- expect-error: selector key matches source type
Flux.model("not a node") -- expect-error: model requires a writable node
const function badNumToStr(cur: number): string
	return tostring(cur)
end
count:update(badNumToStr) -- expect-error: functional update return must match State<T>
const function takesStr(cur: string): string
	return cur
end
const _badOn = Flux.on(count, takesStr) -- expect-error: Flux.on unwraps dependency type
type TypedSig = { Connect: (self: any, fn: (value: number) -> ()) -> () -> () }
const typedSig: TypedSig = nil :: any
const _badFromSig: Flux.Node<string?> = Flux.fromSignal(typedSig) -- expect-error: fromSignal preserves signal payload type
const mergedRo = Flux.merge({ label = "Hi" }, { count = 1 })
mergedRo.count = 2 -- expect-error: merged props table is read-only
const _badFb = Flux.forValue(function()
	return { 1 }
end, function(_i, v: number)
	return v
end, "not a fn") -- expect-error: fallback must be a function

const function _badNumToStr(_n: number): string
	return "wrong"
end
const _badSpring = Flux.spring(0)
const _badSpringSet = _badSpring:set("wrong") -- expect-error: set expects number | Node<number>
const _badSpringUpdate = _badSpring:update(_badNumToStr) -- expect-error: update fn must return number | Node<number>
const _badCompatPriv = Flux.Compat.setWarnHook -- expect-error: setWarnHook is internal to Compat
const optStr = Flux.signal(nil :: string?)
optStr(123) -- expect-error: State<string?> call-write rejects number
count:set(nil) -- expect-error: State<number>:set rejects nil
Flux.signal(0)(nil, true) -- expect-error: State<number> call-write rejects nil with force
Flux.spring(0)(nil, true) -- expect-error: Spring<number> call-write rejects nil with force
Flux.tween(0)(nil, true) -- expect-error: Tween<number> call-write rejects nil with force
Flux(five):set(1) -- expect-error: Flux(fn) returns read-only Node<number>
const _badFluxCall: Flux.Node<string> = Flux(123) -- expect-error: Flux(123) returns State<number>

const boolSig = Flux.signal(true)
const v3Sig = Flux.signal(Vector3.one)
const _badOpStrAdd = name + 5 -- expect-error: cannot add string node and number
const _badOpStrAddRev = 5 + name -- expect-error: cannot add number and string node
const _badOpBoolCat = boolSig .. "!" -- expect-error: cannot concatenate boolean node and string
const _badOpBoolCatRev = "hi" .. boolSig -- expect-error: cannot concatenate string and boolean node
const _badOpV3Str = v3Sig + "nope" -- expect-error: cannot add Vector3 node and string
const _badOpV3Mod = v3Sig % 2 -- expect-error: cannot modulo Vector3 node
const _badOpUnmBool = -boolSig -- expect-error: cannot negate boolean node
const _badOpUnmStr = -name -- expect-error: cannot negate string node
const _badOpNumStr = count + "bad" -- expect-error: cannot add number node and string
const _badOpBoolCmp = boolSig < true -- expect-error: cannot compare boolean node

Flux.cleanup({ 123 }) -- expect-error: array of numbers is not Cleanable
Flux.dispose(5) -- expect-error: dispose rejects primitive number

const function badMemoReqPrev(prev: number): number
	return prev + 1
end
const function badMemoWrongPrev(_prev: string?): number
	return 1
end
const function badEffectArg(_x: number) end
const function okOne(): number
	return 1
end

const _badMemoReqPrev = Flux.computed(badMemoReqPrev) -- expect-error: prev must be optional
const _badMemoWrongPrev = Flux.computed(badMemoWrongPrev) -- expect-error: prev type must match return type
const _badEffectArg = Flux.effect(badEffectArg) -- expect-error: effect callback cannot require a non-nil argument
const _badEffectRet: Flux.Node<number> = Flux.effect(function() end) -- expect-error: effect returns Node<nil>

const _badOnMaybe: (prev: number?) -> number = Flux.on(count, okOne, count:peek() > 1) -- expect-error: a defer flag that may be true makes the result optional
const _badOnDict = Flux.on({ a = count }, okOne) -- expect-error: Flux.on rejects dictionary dependencies
const _badSwitchNoOtherwise: Flux.Node<Frame> = Flux.switch(name)({ a = frame }) -- expect-error: missing Flux.otherwise keeps return nullable

const _badStorePrim = Flux.store(5) -- expect-error: Flux.store requires a table
const _numStore = Flux.store({ 1, 2 })
Flux.Store.insert(_numStore, "bad") -- expect-error: Store.insert enforces element type

const _badFluxCallNumProp = Flux(42, "Name") -- expect-error: Flux(number, string) is rejected

const dictSig = Flux.signal({ a = 1 } :: { [string]: number })
const function badDictIdxFn(_k: number, _v: () -> number): number
	return 1
end
const function badDictValFn(_k: () -> string, _v: string): number
	return 1
end
const function badKeyOfStr(v: string): string
	return v
end
const function okKeyMap(_i: () -> number, _v: () -> number): number
	return 1
end
const _badDictForIndex = Flux.forIndex(dictSig, badDictIdxFn) -- expect-error: dictionary key is string, not number
const _badDictForValue = Flux.forValue(dictSig, badDictValFn) -- expect-error: dictionary value is number, not string
const _badListForKey = Flux.forKey(Flux.signal({ 1, 2 }), badKeyOfStr, okKeyMap) -- expect-error: forKey keyOf item is number, not string

const closedMode = Flux.signal("a" :: "a" | "b")
const function badSwitchPrim(_x: number): Frame
	return frame()
end
const function badSwitchRet(_v: () -> number): Frame
	return frame()
end
const _badSwitchKey = Flux.switch(closedMode)({ c = frame }) -- expect-error: 'c' is not in 'a' | 'b'
const _badSwitchParamPrim = Flux.switch(closedMode)({ a = badSwitchPrim }) -- expect-error: switch branch receives getter () -> key, not number
const _badSwitchParamRet = Flux.switch(closedMode)({ a = badSwitchRet }) -- expect-error: switch branch getter returns 'a', not number

const function incNum(x: number): number
	return x + 1
end
const function allowAll(): boolean
	return true
end
const numSig = Flux.signal(1)
const strSig = Flux.signal("text")
strSig.set(numSig, "wrong") -- expect-error: borrowed setter rejects mismatched signal receiver
numSig.update(incNum) -- expect-error: dot-call update rejects function as self
_badSpring.update(incNum) -- expect-error: dot-call spring.update rejects function as self
_badSpring.snap(5) -- expect-error: dot-call spring.snap rejects number as self
const badTween = Flux.tween(0)
badTween.update(incNum) -- expect-error: dot-call tween.update rejects function as self
badTween.snap(5) -- expect-error: dot-call tween.snap rejects number as self
const badAsync = Flux.async(count, toText)
badAsync.refetch("manual") -- expect-error: dot-call async.refetch rejects string as self
const badCtx = Flux.context("dark")
badCtx.get("bad") -- expect-error: dot-call context.get rejects wrong receiver
const badScope = Flux.scope(function() end)
badScope.Destroy("bad") -- expect-error: dot-call scope.Destroy rejects wrong receiver
const badSync = Flux.Sync("FailProbe", 0)
badSync.validate(allowAll) -- expect-error: dot-call SyncSignal.validate rejects function as self
const fakeNode = {
	get = function(_: any)
		return 1
	end,
	peek = function(_: any)
		return 1
	end,
	set = function(_: never, _: number, _: boolean?)
		return 1
	end,
}
Flux.model(fakeNode) -- expect-error: Flux.model rejects plain tables without __fluxProp
Flux.store(numSig) -- expect-error: Flux.store rejects Flux signal nodes
const _forgedOwner: Flux.Owner = { 1 } -- expect-error: plain table cannot forge branded Owner
const _badOpMulBool = 2 * boolSig -- expect-error: cannot multiply number and boolean node

-- Cross-handle / cross-T branded receiver checks and PlainTable store hardening
const numSpring = Flux.spring(0)
const vecSpring = Flux.spring(Vector2.zero)
numSpring.set(vecSpring, 1) -- expect-error: Spring<number>.set rejects Spring<Vector2> receiver
numSpring.impulse(vecSpring, 1) -- expect-error: Spring<number>.impulse rejects Spring<Vector2> receiver
numSpring.snap(vecSpring, 1) -- expect-error: Spring<number>.snap rejects Spring<Vector2> receiver
const numTween = Flux.tween(0)
const vecTween = Flux.tween(Vector2.zero)
numTween.set(vecTween, 1) -- expect-error: Tween<number>.set rejects Tween<Vector2> receiver
numTween.snap(vecTween, 1) -- expect-error: Tween<number>.snap rejects Tween<Vector2> receiver
const numSel = Flux.selector(numSig)
const strSel = Flux.selector(strSig)
numSel.get(strSel, 1) -- expect-error: Selector<number>.get rejects Selector<string> receiver
const clockSlot = Flux.Clock.slot()
clockSlot.delay(1, function() end) -- expect-error: ClockSlot:delay requires colon call
Flux.store(badScope) -- expect-error: Flux.store rejects Flux Scope handle
Flux.store(badCtx) -- expect-error: Flux.store rejects Flux Context handle
Flux.store(clockSlot) -- expect-error: Flux.store rejects ClockSlot handle
Flux.store(table.freeze({ a = 1 })) -- expect-error: Flux.store rejects frozen tables
Flux.store(setmetatable({ a = 1 }, {})) -- expect-error: Flux.store rejects metatabled tables
type NestedStoreUnion = { hp: number } | Flux.Scope | { mp: number }
const nestedStoreVal: NestedStoreUnion = { hp = 100 }
Flux.store(nestedStoreVal) -- expect-error: Flux.store rejects nested unions containing Flux.Scope

return nil
