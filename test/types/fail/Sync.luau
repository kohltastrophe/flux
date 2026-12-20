--!strict
--[[
	Compile-fail checks for Flux.Sync: a synced signal keeps its value type like `Flux.signal`.
]]

const Flux = require("../../../src")

const coins = Flux.Sync("Coins", 0)
coins(1) -- expect-error: writes require :set
Flux.Sync("Coins"):set(0) -- expect-error: dynamic lookup is read-only
const view = Flux.Sync.get("Coins")
if view then
	view:set(1) -- expect-error: lookup cannot update
end
coins:set("not a number") -- expect-error: a number signal takes numbers
const _name: string = coins() -- expect-error: reads keep the value type
const _player: Flux.State<string> = coins:of((nil :: any) :: Player) -- expect-error: per-player keeps the type
coins:validate(function(_, _value)
	return true, "not a number" -- expect-error: validator replacement keeps the value type
end)
coins:validate(function(_, value)
	return true, math.clamp(value, 0, 10) -- expect-error: untrusted validator input is unknown
end)
const _missing = Flux.Sync.Typo -- expect-error: __index auto-minting was removed
coins:validate(function(_, _value)
	return true
end, "invalid") -- expect-error: write scope must be "player" or "global"
const _dynNum: Flux.SyncSignal<number> = Flux.Sync("Dynamic") -- expect-error: 1-arg Flux.Sync returns Node<unknown>
const _getNum: Flux.SyncSignal<number>? = Flux.Sync.get("Dynamic") -- expect-error: Flux.Sync.get returns Node<unknown>?
const strSync = Flux.Sync("FailStrSync", "hi")
const strSig = Flux.signal("hi")
const numComp = Flux.computed(function()
	return 1
end)
coins.of(strSync, (nil :: any) :: Player) -- expect-error: SyncSignal<number>.of rejects SyncSignal<string> receiver
coins.clear(strSync, (nil :: any) :: Player) -- expect-error: SyncSignal<number>.clear rejects SyncSignal<string> receiver
coins.set(strSync, 2) -- expect-error: SyncSignal<number>.set rejects SyncSignal<string> receiver
coins.set(strSig, 2) -- expect-error: SyncSignal<number>.set rejects State<string> receiver
coins.set(numComp, 2) -- expect-error: SyncSignal<number>.set rejects read-only computed receiver

return {}
