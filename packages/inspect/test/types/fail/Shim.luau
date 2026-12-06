--!strict
--[[
	Compile-fail checks for the Flux shim. A shim whose module type collapses to `any` switches off type checking in
	every module that requires it, yet still passes a normal analysis. Lint requires a type error on each marked line.
]]

const Flux = require("../../../src/Flux")

const _fromPackage: string = Flux.signal(0) -- expect-error: the package shim keeps Flux's types
const _badPhase: Flux.ClockPhase = "NotAPhase" -- expect-error: ClockPhase keeps its union
const _badReadOnlySet = (Flux.signal(0) :: Flux.Node<number>):set(1) -- expect-error: Node<T> is read-only
const _badRemovedType: Flux.Portal = 123 -- expect-error: pruned UI types are not exported

return nil
