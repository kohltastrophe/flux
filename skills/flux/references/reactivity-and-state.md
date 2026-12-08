# Reactivity and State

Reactive graph, event bridges, proxy stores, scopes, contexts, async resources, and error boundaries.

## Exported Graph and State Types

- `Flux.Node<T>`: Read-only reactive node (`node()`, `node:get()`, `node:peek()`, `:onObserved(fn)`, `:onUnobserved(fn)`, `:onDestroy(fn)`, `:Destroy()`). Covariant in `T`; computeds reject writes at runtime.
- `Flux.State<T>` / `Flux.Signal<T>`: Writable signal extending `Node<T>` (`node(val)`, `node:set(val, force?)`, `node:update(fn?)`).
- `Flux.Scope`: Teardown handle from `Flux.scope` (`{ read Destroy, read onDestroy }`; satisfied by `Node<unknown>`).
- `Flux.Here`: Captured-scope runner `<R...>(fn: () -> R...) -> R...` returned by `Flux.here()`.
- `Flux.Reactive<T>`: `T | Node<T> | () -> T` (properties, `read`, `raw`, motion, conditionals).
- `Flux.Unwrap<T>`: Extracts `V` from `Node<V>`, `State<V>`, `Spring<V>`, `Tween<V>`, `SyncSignal<V>`, or `() -> V`; leaves plain `T` as-is and distributes over unions.
- `Flux.Owner`: Active scope/context token (`{ unknown }`) from `Flux.getOwner()` for `Flux.withOwner` (lacks `:Destroy()`).
- `Flux.Cleanable`: Function, `Instance`, `RBXScriptConnection`, suspended `thread`, store proxy, `{ Destroy | destroy | Disconnect | disconnect }`, or dense/sparse numeric array (cycle-safe; records ignored).
- `Flux.Context<T>`, `Flux.Async<T>`, `Flux.AsyncState` (`"unresolved" | "pending" | "refreshing" | "ready" | "errored"`).

## Signals (`Flux.signal`, `Flux(v)`)

- **`Flux.signal<T>(initial: T, equals?: (old: T, new: T) -> boolean): State<T>`**: Typed writable signal (`--!strict`); `Flux(v)` returns strictly typed read-only `Node<T>`.

| Operation | Shorthand | Method | Behavior |
|---|---|---|---|
| Tracked read | `node()` | `node:get()` | Subscribes enclosing `computed`, `effect`, or binding |
| Untracked read | `Flux.raw(node)` | `node:peek()` | Reads current value without subscribing |
| Write value | `node(value)` | `node:set(value)` | Propagates when values differ under SameValueZero (`NaN == NaN` stops propagation) or `equals(old, value) == false` |
| Write `nil` | `node(nil, true)` | `node:set(nil)` | **`node(nil)` is a read (`node()`)**; pass `true` or `:set(nil)` |
| Force write | `node(value, true)` | `node:set(value, true)` | Bypasses `==` / `equals` and notifies dependents |
| Functional update | None | `node:update(fn)` | Calls `fn(current)` untracked, writes result, returns `node` |
| In-place notify | None | `node:update()` | Forces dependents to re-run after mutating a table in place |

- **Operators and equality:** Overloads `+`, `-`, `*`, `/`, `//`, `%`, `^`, unary `-`, `..`, and `tostring` (tracked). Luau skips `__eq` across mixed types and `__lt`/`__le` against raw numbers: read explicitly (`count() == 5`, `count() > 3`). Custom `equals(old, new)` runs synchronously untracked in `:set`, without pre-filtering `old == new`.
- **Lifecycle:** `:onObserved`/`:onUnobserved` fire from a deferred queue on 0<->1 transitions; `:onDestroy` runs on teardown (`:onDestroy` on a destroyed node runs `fn` immediately untracked; writes to destroyed signals no-op). Plain signals are GC'd.

## Computeds (`Flux.computed`, `Flux(fn)`)

- **`Flux.computed<T>(fn: (prev: NoInfer<T>?) -> T, equals?: (old: T, new: T) -> boolean): Node<T>`** (`Flux(fn)`): `fn` receives prior value (`T?`, `nil` on first run). Dormant when unobserved; stabilizes topologically during `Flux.flush()` before `effect`s. Live self-cycles error; a dormant computed reading itself returns its cached value. Default equality uses SameValueZero (`NaN == NaN` stops propagation); custom `equals(old, new)` skips initial run and runs untracked (use shallow equality for fresh tables).

## Effects (`Flux.effect`), Flushing (`Flux.flush`) and Cleanup

- **`Flux.effect(fn: (() -> ...unknown) | ((prev: nil) -> ...unknown)): Node<nil>`**: Frame-batched, scope-owned observer (`PreRender` client, `Heartbeat` server). `fn` gets 0 args (accepts `Flux.on` runners). Call `Flux.flush()` in tests; self-triggering effects cap at 100 reruns per flush.
- **`Flux.cleanup(obj: Cleanable)`** / **`Flux.dispose(obj: Cleanable?)`**: Registers teardown on active `effect`/`computed`/`scope` (runs before re-runs and on disposal), or disposes immediately untracked (errors isolated via `warn`).
- **Zero-wrapper hot paths:** `createSignal(v, eq?)` -> `(get, set)` (`set(nil)` writes `nil` directly; peek via `Flux.raw(get)`), `createMemo(fn, eq?)` -> `get`, `createEffect(fn)`, `getter(node)`, `setter(node)`. Use for internal/high-frequency state and math; keep `signal`/`computed` (`Node`) for public APIs, `model`, `listen`, `Sync`, and 1-to-many UI bindings (`Bind.to` shares 1 fanout effect across N instances; see [performance-and-architecture.md](performance-and-architecture.md)).

## Tracking Control and Event Bridges

| Function | Subscribes? | Behavior |
|---|---|---|
| `Flux.read(v: Reactive<T>): Unwrap<T>` | Yes | Calls `v()` if `Node` or function, otherwise returns `v` |
| `Flux.raw(v: Reactive<T>): Unwrap<T>` | No | Calls `v:peek()` if `Node`, runs getter untracked, or returns `v` |
| `Flux.untrack(fn)` | No | Runs `fn` untracked while keeping active `Scope` ownership (e.g., around `task.spawn`) |
| `Flux.on(deps, fn, defer?)` | `deps` only | Returns `(prevResult: R?) -> R` (or `-> R?` when `defer = true`) for `effect`/`computed` (`prevResult` is `nil` in `effect`). Tracks one dep or array `{ a, b }` (dicts fail `--!strict`; mixed arrays widen to `{ A \| B }`). Runs `fn(input, prevInput, prevResult)` untracked (`defer` skips 1st run) |
| `Flux.listen(node, fn): () -> ()` | `node` (scope) | Change-only subscription (`task.spawn`, safe to yield); auto-cleans in `scope`, skips pre-subscribe dirty changes without flushing DOM, returns idempotent `disconnect` |
| `Flux.fromSignal(sig, initial?)` | Signal/event | Bridges `RBXScriptSignal` or `{ Connect \| connect }` (1st arg only) to a deduplicated read-only `Node` (scope-owned; also `Flux(sig, initial?)`) |
| `Flux.collection(query, root?)` | Collection | Tracks selector `query` under `root` (`game` default) via `CollectionService:CreateCollection` (`GetTagged` fast path for rootless `.Tag`, else `QueryDescendants`), publishing cloned arrays. Scope-owned |
| `Flux.isNode(v)` / `Flux.isReactive(v)` / `Flux.isTracking()` | No | Checks `Node`, `Node`/function, or active tracked reaction |

## Scopes and Ownership (`scope`, `here`, `getOwner`, `withOwner`)

- **`Flux.scope(fn) -> Scope` / `Flux.scope<T>(fn: (Scope) -> T) -> (Scope, T)`**: Returns `Scope`, or `(Scope, T)` if `fn` returns a value (`Node<unknown>` satisfies `Scope`). Owns `computed`, `effect`, `listen`, `new`/`edit`/`property`/`fromSignal`/`collection`, `store`, `async`, `selector`, `for*`, `show*`/`switch`/`presence`, `Clock.slot`, `spring`/`tween`, and `cleanup`.
- **`Flux.here(): Here`**: Must run inside an active owner (errors at root); returns a closure running `fn` inside that owner and context while alive (no-op once disposed).
- **`Flux.getOwner(): Owner?` and `Flux.withOwner(owner: Owner?, fn)`**: Restores ownership/Context across async callbacks (`nil` runs at root); dead owners dispose new resources immediately.

## Deep Stores (`Flux.store`, `Flux.Store`)

- **`Flux.store<T>(initialTable: T): T`**: Deep proxy tracking per-key reads, nested plain unfrozen tables (metatable'd/frozen stay unproxied), generalized `for`, and `#store`. Never use `table.*`, `pairs`, or `ipairs` on proxies. Setting a key to `nil` prunes its signal node (immediately if unobserved, lazily once observers drop).
- **Mutations and lifecycle:** `Flux.Store.insert(proxy, posOrVal, val?)`, `Store.remove(proxy, pos?)`, `Store.move(proxy, from, to)`, `Store.reconcile(proxy, snapshot, key?)` (matches arrays by `key`, falling back to index when `item[key]` is `nil`), `Store.unwrap(proxy)`, `Store.Destroy(proxy)` (DAG/cycle-safe). Under `--!strict`, pass `function() Flux.Store.Destroy(s) end` to `Flux.cleanup` (`store<T>` returns `T`).

## Context, Async and Recoverable `Flux.safe`

- **`Flux.context(defaultValue: T): Context<T>`**: Frozen handle (`Ctx:get()`, `Ctx:provide(value, fn)`, `Flux.bindContext(fn)`). Root nodes, scopes, conditionals/lists, and `bindContext` stay isolated from outer `provide`; items created inside `provide` keep that creation context across re-runs and `withOwner`.
- **`Flux.async`**: `Flux.async(source, fetcher, initial?)` (gated off only on `nil`/`false`, not `0`/`""`) or `Flux.async(fetcher, initial?)`. Runs `fetcher(value, prev, refetching)` isolated, discarding stale fetches. Exposes `.data`, `.loading`, `.error: Node<string?>`, `.state`, `:refetch(payload?)`, `:mutate(val)`, `:Destroy()`. Gated off: `.data` stays, `.state` is `"ready"`/`"unresolved"`, `:refetch()` is a no-op.
- **`Flux.safe(tryFn, fallback, equals?)`**: Computed error boundary returning `tryFn()` or `fallback` (`T` or untracked `(err: unknown, reset: () -> ()) -> T`; `nil` if destroyed). `reset()` is deferred/event-only (warns sync in `fallback`). Wrap function `T` as `function() return fallbackFn end`.

```luau
--!strict
const Theme = Flux.context("dark")
const _, ctrl = Flux.scope(function(scope: Flux.Scope)
	const state = Flux.store({ items = { { id = "a", qty = 1 } } })
	const userId = Flux.signal(101 :: number?)
	Flux.Store.insert(state.items, { id = "b", qty = 2 })
	Flux.Store.reconcile(state.items, { { id = "b", qty = 5 }, { id = "a", qty = 1 } }, "id")
	const profile = Flux.async(userId, function(id, _prev, refetching)
		return { id = id, name = `User_{id}`, refreshed = not not refetching }
	end)
	const ratio = Flux.safe(function() return 100 / #state.items end, function(_err, _reset) return 0 end)
	return { scope = scope, state = state, profile = profile, ratio = ratio, theme = Theme:get() }
end)
```
