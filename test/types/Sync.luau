--!strict
--[[
	Compile-time checks for `Flux.Sync`: shared signals, validators, per-player `:of` / `:clear`, `:unreliable`,
	`Flux.Sync.ready`, and `Flux.Unwrap`. Lint type-checks this file; it is never run.
]]

const Flux = require("../../src")

type Node<T> = Flux.Node<T>
type Reactive<T> = Flux.Reactive<T>

const coins = Flux.Sync("Coins", 0)
const name = Flux.Sync("Name", "Kohl")
const theme = Flux.Sync("Theme", "Dark", function(_player: Player, value: unknown)
	return value == "Dark" or value == "Light"
end)
const dynamic: Flux.SyncSignal<unknown> = Flux.Sync("Dynamic")
const lookup: Flux.SyncSignal<unknown>? = Flux.Sync.get("Dynamic")
const volume: Flux.SyncSignal<number> = Flux.Sync("Volume", 5, function(_, value): (boolean?, ...number?)
	if type(value) ~= "number" or value ~= value then
		return false
	end
	return true, math.clamp(value, 0, 10)
end, "global")

const n: number = coins()
const s: string = name:get()
const t: string = theme:peek()
coins:set(5)
name:set("Kohl2")
dynamic("anything")
assert(coins() == 5 and name() == "Kohl2", "synced")

const function forPlayer(player: Player)
	const own: Flux.State<number> = coins:of(player)
	own:set(10)
	coins:clear(player)
end

const chained: Flux.SyncSignal<number> = coins:unreliable(true):validate(function(_, value)
	if type(value) ~= "number" or value ~= value then
		return false
	end
	return true, math.clamp(value, 0, 100)
end, "player")

const asNode: Node<number> = coins
const label: Reactive<string> = name
const unwrapped: Flux.Unwrap<Flux.SyncSignal<number>> = 1
const doubled = Flux.computed(function()
	return coins() * 2
end)
Flux.Sync.flush()
const ready: boolean = Flux.Sync.ready()
assert(coins:peek() == 5)
const updatedCoins: Flux.SyncSignal<number> = coins:update(function(cur: number): number
	return cur + 1
end)

const target = Flux.Sync("Target", nil :: Player?)
const currentTarget: Player? = target()
target:set(nil)

return {
	ready,
	n,
	s,
	t,
	forPlayer,
	chained,
	asNode,
	label,
	unwrapped,
	doubled,
	volume,
	updatedCoins,
	lookup,
	target,
	currentTarget,
}
