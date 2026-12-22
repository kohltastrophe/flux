--!strict
--[[
	Compile-fail checks for the Flux and FluxPrimitives shims. Lint requires a type error on each marked line.
]]

const Flux = require("../../../src/Flux")
const FluxPrimitives = require("../../../src")

const _fromPackage: string = Flux.signal(0) -- expect-error: the package shim keeps Flux's types
const _fromBarrel: string = FluxPrimitives.Pressable -- expect-error: the barrel keeps its types
const _badPhase: Flux.ClockPhase = "NotAPhase" -- expect-error: ClockPhase keeps its union
const _badPortal: Flux.Portal = 123 -- expect-error: Portal is not any

const _ = { _fromPackage, _fromBarrel, _badPhase, _badPortal }

return nil
