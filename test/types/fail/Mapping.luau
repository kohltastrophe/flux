--!strict
const Flux = require("../../../src")

const dict = Flux.signal({} :: { [string]: number })
const function empty(): boolean
	return false
end
const function render(index: () -> string, value: () -> number): string
	return `{index()}:{value()}`
end
const function key(value: number): number
	return value
end

const byKey = Flux.forKey(dict, key, render, empty)
const byIndex = Flux.forIndex(dict, function(index: string, value: () -> number)
	return `{index}:{value()}`
end, empty)
const byValue = Flux.forValue(dict, function(index: () -> string, value: number)
	return `{index()}:{value}`
end, empty)

const _key: string | boolean = byKey()[1]
const _index: string | boolean = byIndex()[1]
const _value: string | boolean = byValue()[1]
const _item: string | boolean = byKey()["row"]
const _wrongKey: number = byKey()[1] -- expect-error: fallback preserves its value type
const _wrongIndex: number = byIndex()[1] -- expect-error: fallback preserves its value type
const _wrongValue: number = byValue()[1] -- expect-error: fallback preserves its value type
const noFallback = Flux.forKey(dict, key, render)
const _missing: string = noFallback()[1] -- expect-error: dictionary keys stay strings without a fallback
