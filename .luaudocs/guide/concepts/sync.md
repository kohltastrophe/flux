---
title: Sync
description: Sharing reactive state between the server and every client.
outline: deep
sidebar_position: 9
---

# Sync

`Flux.Sync` gives you a signal that has the same value on the server and every client. The server owns the value. When you write it on the server, Sync batches the change at the end of the frame and updates every client when the packet arrives.

```luau
-- ReplicatedStorage/GameState (ModuleScript, required by both sides)
return {
	round = Flux.Sync("Round", "Lobby"),
	coins = Flux.Sync("Coins", 0),
}
```

```luau
-- Server Script
GameState.round:set("Fighting") -- every client sees "Fighting"
GameState.coins:of(player):set(250) -- only this player sees 250
```

```luau
-- LocalScript
Flux.new "TextLabel" {
	Text = function()
		return `{GameState.round()}: {GameState.coins()} coins`
	end,
}
```

## Creating a Synced Signal

Call `Flux.Sync(key, initial, validate?, writeScope?)` from code that runs on both sides, usually a shared module. Every call with the same `key` returns the same signal, typed from `initial` like `Flux.signal`:

```luau
const round = Flux.Sync("Round", "Lobby") -- SyncSignal<string>
const view = Flux.Sync.get("Round") -- Node<unknown>?
print(view and view()) --> Lobby
```

Use the typed handle returned by `Flux.Sync(key, initial)` for writes. Dynamic lookups return a separate read-only view of the same value. `Flux.Sync(key)` returns a `Node<unknown>` and creates a local entry if needed; on the server, 1-arg `Flux.Sync(key)` defers wire ID assignment until the key is declared with `Flux.Sync(key, initial)`, so it does not broadcast phantom `nil` keys to clients before declaration. `Flux.Sync.get(key)` returns a `Node<unknown>?` and leaves missing entries alone. Compare values, not handle identity.

The namespace is frozen. `ready`, `flush`, and `get` are reserved names. A later `Flux.Sync(key, initial)` supplies the initial value if nothing has written to the entry. Clients can declare a key before the server announces it. Shared signals cannot be destroyed manually. Use `sig:clear(player)` to clear one player's override.

> [!TIP] Declare Once in a Shared Module
> Declare each synced signal once in a shared `ReplicatedStorage` module with `Flux.Sync(key, initial)` and export the typed handles. Use `Flux.Sync.get(key)` only for dynamic or debug lookups.

A synced signal is a normal `Flux.State<T>`. Read it with `sig()`, `sig:get()`, or `sig:peek()`, update it functionally with `sig:update(fn)` (returning the signal), and use it in computeds, effects, and bound properties. On the server, `coins:of(player):update(fn)` applies a functional update to a single player's override without subscribing the caller.

## How Changes Travel

Writes don't go out right away. Sync collects them and sends one batch per frame, after the reactive graph flushes. If a signal changes three times in a frame, only the last value goes out. Call `Flux.Sync.flush()` to send pending changes right now.

When a player joins, their client asks the server for every current value, so a client never has to wait for remotes with `WaitForChild`. On the server, declare a synced signal or access `Flux.Sync.ready` to initialize the remotes. Requiring Flux alone does not start Sync. Until the handshake arrives, a client reads the `initial` it passed. `Flux.Sync.ready` tells you when the handshake has arrived and is always `true` on the server. It is strictly read-only at runtime (`:set`, `:update`, call-writes, and `:Destroy()` throw).

```luau
Flux.new "Frame" {
	Visible = function()
		return not Flux.Sync.ready() -- the loading screen hides once values arrive
	end,
}
```

Each signal is sent with a 1-byte ID (2 bytes after the first 256 signals), so batches stay small. Sync supports up to 65,536 signals.

## Per-Player Values

On the server, `sig:of(player)` returns a signal holding the value that one player sees. Writing it replicates only to that player. It starts from the shared value, and the player keeps their own value until you call `sig:clear(player)`:

```luau
const coins = Flux.Sync("Coins", 0)
const loaded: { [Player]: boolean } = {}

Players.PlayerAdded:Connect(function(player)
	const saved = loadCoins(player) -- may wait on a DataStore
	if player.Parent then
		coins:of(player):set(saved)
		loaded[player] = true
	end
end)

Players.PlayerRemoving:Connect(function(player)
	if loaded[player] then -- skip players who left before their coins loaded
		loaded[player] = nil
		saveCoins(player, coins:of(player)()) -- still readable here
	end
end)
```

When a player has their own value, writing the shared value no longer reaches them. Per-player signals are dropped right after the player leaves, so `PlayerRemoving` handlers can still read them. After that, calling `:of` for that player errors. On a client, `:of` returns the signal itself and `:clear` does nothing, so shared code can call both.

## Client Writes

Synced signals are server-only by default. If a client writes one, the write shows locally right away and then rolls back to the server's value. To let clients write a signal, give it a validator. The validator runs on the server for each client write:

```luau
const theme = Flux.Sync("Theme", "Dark", function(player, value)
	return value == "Dark" or value == "Light"
end)

-- Client
theme:set("Light") -- shows right away, rolled back if the server rejects it
```

Return `true` to accept the value, or `false` (or nothing) to reject it. Return `true, other` to store a different value, such as a clamped number. The sender is corrected whenever the stored value differs from what they sent:

```luau
const volume = Flux.Sync("Volume", 5):validate(function(player, value)
	if type(value) ~= "number" or value ~= value then
		return false
	end
	return true, math.clamp(value, 0, 10)
end)
```

An accepted client write updates the sender's per-player override (`sig:of(player)`) by default (`writeScope = "player"`). To let validated clients update the shared value for all players, pass `"global"` (`Flux.SyncWriteScope`) explicitly as the second argument to `:validate(fn, "global")` or the fourth argument to `Flux.Sync(key, initial, fn, "global")`. A validator can also write the signal itself (`sig:set(v)` or `sig:of(player):set(v)`). In that case its return value is ignored.

Call `sig:validate(fn, writeScope?)` at any time to attach or replace a validator, or pass `nil` to make the signal server-only again. Omitting `writeScope` (or passing `nil`) resets the write scope to `"player"`, so opt into `"global"` explicitly whenever you replace a validator. Clients validate the `writeScope` argument too (so typos fail loudly on both sides) without running `fn`, so you can call `:validate` in shared code.

> [!CAUTION] Validators Must Not Yield
> A validator runs while the server processes a client's message, so it can't wait on a `DataStore` call or `task.wait`. If a validator yields, Sync warns once for that signal and rejects the write. `Flux.SyncValidator<T>` types `value` as `unknown` because network payloads are untrusted: always validate `type(value)` / `typeof(value)` and guard against `NaN` (`value == value`) before accepting or clamping.

A client's optimistic value wins until the server has answered that write. A stale correction never overwrites a newer write from the same client.

## Unreliable Signals

`sig:unreliable()` applies to **server-to-client** pushes only, sending updates over an `UnreliableRemoteEvent`. Use it for values that change every frame, like positions or timers, where a dropped update is replaced by the next one:

```luau
const timer = Flux.Sync("Timer", 0):unreliable()
```

Unreliable messages can drop or arrive out of order, and the last value in a burst may never arrive. Server `:unreliable()` updates in the same frame batch into `UnreliableRemoteEvent` packets chunked to at most 32 pairs and ~800 estimated bytes per packet (keeping under the engine's ~900-1,000 byte ceiling). Keep unreliable payloads small, and pass `false` to switch back. Client-to-server writes and server rollbacks always travel reliably over `RemoteEvent`.

## Limitations

- Sync replicates values, not events. Use a `RemoteEvent` for one-off actions like "play this sound".
- In Studio Edit Mode (`RunService:IsEdit()` or `RunService:IsStudio() and not RunService:IsRunning()`), Sync runs local-only in memory with `Flux.Sync.ready()` set to `true`, skipping `RemoteEvent` creation and `WaitForChild`.
- Server inbound batch processing handles at most 256 pairs per remote packet and coalesces duplicate signal IDs within a packet (preserving trailing `nil` clears).
- When the server rejects client writes, it corrects at most 16 of them per player per frame, or 4 for signals without a validator.
- Values must be serializable over a `RemoteEvent` (plain values or tables with string or array keys, without functions or metatables). When Roblox refuses one, such as a table that contains itself, Sync warns with its key and sends everything else.
- A table changed in place isn't seen as a change. Write a new table, or call `sig:update()` (or `sig:set(value, true)`) to replicate an in-place change.
