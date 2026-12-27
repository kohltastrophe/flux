# Sync and Networking (`Flux.Sync`)

Server-authoritative and client-validated reactive state synchronized over Roblox remotes once per frame.

## Exported Sync Types

- `Flux.SyncWriteScope`: `"player" | "global"` (target scope for validated client writes; defaults to `"player"`).
- `Flux.SyncSignal<T = unknown>`: `State<T>` with `:of(player)`, `:clear(player)`, `:validate(fn?, scope?)`, `:unreliable(enabled?)`, and `:update(fn?)`. 1-arg `Flux.Sync(key)` and `Flux.Sync.get(key)` return a read-only view distinct from the typed handle (`Node<unknown>` / `Node<unknown>?`). Write through the typed handle.
- `Flux.SyncValidator<T>`: `(player: Player, value: unknown) -> (boolean?, ...T?)`.

## Declaring and Reading Synced Signals

Call `Flux.Sync(key, initial, validate?, scope?)` in a shared module required on server and clients. Repeated calls return the same `SyncSignal<T>`: existing writes stay intact, while untouched signals apply a later `initial` and mark dirty on the server. Plain 1-arg `Flux.Sync(key)` keeps existing validators/scopes and, on the server, defers wire ID assignment until declared with `Flux.Sync(key, initial)` so it never broadcasts phantom `nil` keys before declaration. Passing `validate` replaces it and defaults `scope` to `"player"` unless `"global"` is passed. Use `Flux.Sync.get(key)` for read-only lookup without creating a signal.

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

- **Namespace rules:** `Flux.Sync` is frozen (`Flux.Sync.X = 1` throws), rejects reserved keys (`"ready"`, `"flush"`, `"get"`), and never auto-mints on `__index`. Declare via `Flux.Sync(key, ...)` or read via `Flux.Sync.get(key)`.
- **Destruction:** Shared `SyncSignal:Destroy()` throws; reset per-player overrides with `sig:of(player):Destroy()` or `sig:clear(player)`.
- **Studio Edit Mode:** When `RunService:IsEdit()` or not `IsRunning()`, `Flux.Sync` runs locally in memory with `Flux.Sync.ready()` set to `true` and no `RemoteEvent`s.

## Replication and Handshake Lifecycle

- **Frame batching:** Writes coalesce once per frame after `Flux.flush()` (`Heartbeat` on the server, `PreRender` on clients). Call `Flux.Sync.flush()` to send immediately.
- **Client handshake:** Clients request current values on join (server must declare a synced signal or access `Flux.Sync.ready` to initialize remotes). Until synced, clients read local `initial`; watch read-only **`Flux.Sync.ready: Node<boolean>`** (writes/`:set`/`:update`/`:Destroy()` throw) to gate loading UI.
- **Wire capacity:** Up to 65,536 signals (1-byte IDs for first 256, 2-byte beyond); inbound server batches cap at 256 pairs per invoke.

## Per-Player State (`:of`, `:clear`)

- **`sig:of(player: Player): State<T>`**: On server, returns/creates a per-player signal seeded from shared value (shared writes skip overridden players). On client, returns `sig` itself.
- **`sig:clear(player: Player)`**: Drops `player`'s override on server and replicates the shared value back (client no-op).
- **`PlayerRemoving` window:** Per-player signals clean up via `task.defer` after `PlayerRemoving` so handlers can still read `sig:of(player)()`; calling `:of(player)` afterward throws.

## Client Writes and Validation (`:validate`)

By default, `SyncSignal`s are **server-authoritative**: unvalidated or rejected client writes roll back.

- **`sig:validate(fn: SyncValidator<T>?, scope?: SyncWriteScope): SyncSignal<T>`**: Attaches/replaces validator (`nil` restores server-only) and returns `sig`. Validates `scope` on client too; server runs `fn`. Accepted writes default to `scope = "player"` (`sig:of(sender)`); pass `"global"` to broadcast shared writes (omitting `scope` resets to `"player"`). Routing follows `scope` strictly and never flips on `:of`/`:clear`.
- **Validator returns:** `true` accepts; `true, replacement` accepts and sanitizes (corrects sender if different); `false`/`nil` rejects and rolls back. Direct writes (`sig:set(v)` / `sig:of(player):set(v)`) inside the validator override its return value.

> [!CAUTION] Validator Rules
> Validators run synchronously on inbound remotes: **never yield** (warns and rejects). Narrow `value: unknown` via `type(value)`/`typeof(value)` and check `value == value` (`NaN`). For inline sanitizing validators on generic `Flux.Sync(...)` with mixed return arities, annotate `: (boolean?, ...T?)` (or chain `:validate(...)`).

## Unreliable Transport (`:unreliable`) and Limitations

- **`sig:unreliable(enabled?: boolean): SyncSignal<T>`**: Applies to **server->client** pushes only, sending updates over `UnreliableRemoteEvent` (`true` default; `false` reverts). Client->server writes and rollbacks always travel reliably over `RemoteEvent`. Keep payloads well below the ~900-byte MTU.
- **Direct writes and payloads:** Write via `sig:set(v)`/`:update(fn)`; clear per-player via `sig:clear(player)` or `sig:of(player):Destroy()`. Payloads must be `RemoteEvent`-serializable (no functions, metatables, or mixed keys). Roblox refuses cyclic tables and boolean keys, so Flux warns and sends the other values; call `sig:update()` (or `sig:set(t, true)`) after in-place table mutations.
