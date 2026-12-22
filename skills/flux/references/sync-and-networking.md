# Sync and Networking (`Flux.Sync`)

Server-authoritative and client-validated reactive state synchronized over Roblox remotes once per frame.

## Exported Sync Types

- `Flux.SyncWriteScope`: `"player" | "global"` (target scope for validated client writes; defaults to `"player"`).
- `Flux.SyncSignal<T = unknown>`: `State<T>` with `:of(player)`, `:clear(player)`, `:validate(fn?, scope?)`, `:unreliable(enabled?)`, and `:update(fn?)`. 1-arg `Flux.Sync(key)` and `Flux.Sync.get(key)` return `SyncSignal<unknown>` / `SyncSignal<unknown>?`.
- `Flux.SyncValidator<T>`: `(player: Player, value: unknown) -> (boolean?, ...T?)`.
- `Flux.SyncNamespace`: Frozen `Flux.Sync` namespace (`Flux.Sync(key, initial?, validate?, scope?)`, `Flux.Sync.get(key)`, `Flux.Sync.ready`, `Flux.Sync.flush()`).

## Declaring and Reading Synced Signals

Call `Flux.Sync(key, initial?, validate?, scope?)` from a shared module required on both the server and every client. Repeated calls with the same `key` return the same `SyncSignal<T>`. They skip overwriting an already-written value, but if the signal was created untouched (via 1-arg `Flux.Sync(key)` or `nil` initial), a later `initial` is applied and marked dirty on the server. Plain `Flux.Sync(key)` lookups preserve existing validators and scopes, while passing a new `validate` replaces it and defaults `scope` to `"player"` unless `"global"` is passed. Use `Flux.Sync.get(key)` for read-only lookup without creating or announcing a signal.

```luau
-- Shared (ReplicatedStorage/State.luau)
--!strict
const Flux = require(ReplicatedStorage.Flux)

return table.freeze({
	Round = Flux.Sync("Round", "Lobby"),
	Coins = Flux.Sync("Coins", 0),
	-- Per-player client write by default (`"player"` -> `:of(player)`)
	Volume = Flux.Sync("Volume", 5, function(_player: Player, value: unknown): (boolean?, ...number?)
		if type(value) ~= "number" or value ~= value then
			return false
		end
		return true, math.clamp(value, 0, 10)
	end),
	-- Explicit `"global"` opt-in broadcasts validated client writes to all clients
	SharedVote = Flux.Sync("SharedVote", "MapA", function(_player: Player, value: unknown)
		return value == "MapA" or value == "MapB"
	end, "global"),
})
```

- **Namespace rules:** `Flux.Sync` is frozen (`Flux.Sync.X = 1` throws), rejects reserved keys (`"ready"`, `"flush"`, `"get"`), and does **not** auto-mint signals on `__index` (`Flux.Sync.Typo` is `nil` / type error). Always declare signals with `Flux.Sync(key, initial?, validate?, scope?)` or inspect with `Flux.Sync.get(key)`.
- **Destruction:** Shared `SyncSignal:Destroy()` throws. Destroy or reset per-player overrides with `sig:of(player):Destroy()` or `sig:clear(player)`.
- **Studio Edit Mode:** When `RunService:IsEdit()` is true or `RunService:IsRunning()` is false in Studio, `Flux.Sync` runs locally in memory with `Flux.Sync.ready()` set to `true` without creating `RemoteEvent`s.

## Replication and Handshake Lifecycle

- **Frame batching:** Writes coalesce and send once per frame after `Flux.flush()` (`RunService.Heartbeat`). Call `Flux.Sync.flush()` to send pending updates immediately.
- **Client handshake:** On join, clients request all current values automatically (a server script must require `Flux` to create remotes and answer the handshake). Until the snapshot arrives, clients read their local `initial`; watch **`Flux.Sync.ready: Node<boolean>`** (`true` on server and once synced on client; strictly read-only at runtime: writes, `:set`, `:update`, and `:Destroy()` throw) to gate loading UI.
- **Wire budget and capacity:** Sync supports up to 65,536 signals (1-byte IDs for the first 256, 2-byte IDs beyond) and caps inbound server batches at 256 key/value pairs per remote invoke.

## Per-Player State (`:of`, `:clear`)

- **`sig:of(player: Player): State<T>`**: On the server, creates or returns a per-player signal seeded from the current shared value; writes replicate only to `player`. Once `player` has a per-player node, shared writes to `sig` skip them. On the client, `:of(player)` returns `sig` itself so shared code stays uniform.
- **`sig:clear(player: Player)`**: Drops `player`'s override on the server and replicates the shared value back to them (no-op on the client).
- **`PlayerRemoving` window:** Per-player signals clean up via `task.defer` after `PlayerRemoving`, so `PlayerRemoving` handlers can still read `sig:of(player)()`. Calling `:of(player)` after cleanup throws.

## Client Writes and Validation (`:validate`)

By default, `SyncSignal`s are **server-authoritative**: a client write updates locally right away, then rolls back to the server value if unvalidated or rejected.

- **`sig:validate(fn: SyncValidator<T>?, scope?: SyncWriteScope): SyncSignal<T>`**: Attaches or replaces the validator (`nil` restores server-only mode) and returns `sig` for chaining. Even on the client, `:validate` checks `scope` (throwing on invalid values) and stores the fields, though only the server executes `fn`. Accepted writes default to `scope = "player"` (`sig:of(sender)`), preventing cross-player spoofing; pass `"global"` explicitly to broadcast shared writes. Omitting `scope` (or passing `nil`) resets the write scope back to `"player"`.
- **Validator return values:**
  - `true`: Accept the client's value.
  - `true, replacement`: Accept and store `replacement` (clamped/sanitized); corrects the sender if different.
  - `false` or `nil`: Reject and roll back the sender.
  - If the validator itself writes `sig(v)` or `sig:of(player)(v)`, its return value is ignored.
- **Explicit write scope:** Routing follows `scope` (`"player"` vs `"global"`) strictly and never flips implicitly when `:of(...)` or `:clear(...)` is called.

> [!CAUTION] Validator Rules
> Validators run synchronously while the server processes client remote packets: **never yield** inside a validator (yielding warns and rejects the write). `value` is typed `unknown`, so always narrow runtime `type(value)` / `typeof(value)` and check `value == value` (`NaN`) on untrusted remote payloads. Under `--!strict`, when passing a sanitizing validator inline to generic `Flux.Sync(...)` with mixed return arities, annotate `: (boolean?, ...T?)` (or chain `:validate(...)`).

## Unreliable Transport (`:unreliable`) and Limitations

- **`sig:unreliable(enabled?: boolean): SyncSignal<T>`**: Sends server-to-client changes over a shared `UnreliableRemoteEvent` (defaults `enabled = true`; pass `false` to revert to reliable). Ideal for high-frequency continuous state (timers, positions). Client writes remain reliable, and rejected unreliable client writes enqueue reliable rollbacks. Keep unreliable payloads well under the ~900-byte engine MTU per frame.
- **Direct writes and cleanup:** Call `sig(v)`, `sig:set(v)`, or `sig:update(fn)` so writes queue into the Sync frame batch. Use `sig:clear(player)` or `sig:of(player):Destroy()` instead of `sig:Destroy()` on shared signals.
- **In-place tables and payloads:** Payloads must be `RemoteEvent`-serializable (no functions, metatables, or mixed keys). After mutating a table in place, call `sig:update()` (or `sig:set(t, true)`) to replicate it.
