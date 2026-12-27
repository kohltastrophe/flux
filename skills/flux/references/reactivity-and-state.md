# Reactivity and State

Reactive graph, event bridges, proxy stores, scopes, contexts, async resources, and error boundaries.

## Exported Graph and State Types

- `Flux.Node<T>`: Read-only node (`node()`, `:get()`, `:peek()`, `:onObserved(fn)`, `:onUnobserved(fn)`, `:onDestroy(fn)`, `:Destroy()`). Covariant in `T`; computeds and read-only bridges (`property`/`attr`/`tag`/`fromSignal`/`collection`/`show`/`switch`/`presence`) reject writes at runtime.
- `Flux.Signal<T>` (`Flux.State<T>` alias): Writable signal extending `Node<T>` (`node:set(val, force?)`, `node:update(fn?)`).
- `Flux.Scope`: Teardown handle from `Flux.scope` (`{ read Destroy, read onDestroy, read __fluxScope: true }`).
- `Flux.Reactive<T>`: `T | Node<T> | () -> T` (properties, `read`, `raw`, motion, conditionals).
- `Flux.Unwrap<T>`: Extracts `V` from `Node<V>`, `Signal<V>`, `Spring<V>`, `Tween<V>`, `SyncSignal<V>`, or `() -> V`; leaves plain `T` as-is and distributes over unions.
- `Flux.Owner` / `Flux.Here`: Opaque branded token (`{ read __fluxOwner: true }`, no `:Destroy()`) from `Flux.getOwner()` for `Flux.withOwner`, and captured-scope runner type from `Flux.here()`.
- `Flux.Cleanable`: Function, `Instance`, `RBXScriptConnection`, suspended `thread`, store proxy, `{ Destroy | destroy | Disconnect | disconnect }`, or dense/sparse numeric array (cycle-safe; records ignored).
- `Flux.Context<T>`, `Flux.Async<T>`, `Flux.AsyncState` (`"unresolved" | "pending" | "refreshing" | "ready" | "errored"`).

## Signals (`Flux.signal`, `Flux(v)`)

- **`Flux.signal<T>(initial: T, equals?: false | (old: T, new: T) -> boolean): State<T>`**: Typed writable signal (`--!strict`); `Flux(v)` also returns `State<T>` for plain values (and `Node<T>` for functions/bridges). Pass `equals = false` to notify on every write.

| Operation | Shorthand | Method | Behavior |
|---|---|---|---|
| Tracked read | `node()` | `node:get()` | Subscribes enclosing `computed`, `effect`, or binding |
| Untracked read | `Flux.raw(node)` | `node:peek()` | Reads current value without subscribing |
| Write value | None | `node:set(value)` | Propagates when values differ under SameValueZero (`NaN == NaN`) or `equals == false` |
| Write `nil` | None | `node:set(nil)` | Needs nullable state; any arg to `node()` throws |
| Force write | None | `node:set(value, true)` | Bypasses `==` / `equals` and notifies dependents |
| Functional update | None | `node:update(fn)` | Calls `fn(current)` untracked, writes result, returns `node` |
| Store callback | None | `node:set(fn)` | Stores function directly; use `:update(fn)` to transform |
| In-place notify | None | `node:update()` | Forces dependents to re-run after in-place table mutation |

- **Operators and equality:** Overloads `+`, `-`, `*`, `/`, `//`, `%`, `^`, unary `-`, `..`, `tostring` (tracked). Read explicitly for comparisons (`count() == 5`, `count() > 3`). Custom `equals(old, new)` runs synchronously untracked in `:set` without pre-filtering `old == new`.
- **Lifecycle:** `:onObserved`/`:onUnobserved` fire from a deferred queue on 0<->1 transitions; `:onDestroy` on a destroyed node runs `fn` immediately untracked; writes to destroyed signals no-op. Plain signals are GC'd.

## Computeds (`Flux.computed`, `Flux(fn)`)

- **`Flux.computed<T>(fn: (prev: NoInfer<T>?) -> T, equals?: false | (old: T, new: T) -> boolean): Node<T>`** (`Flux(fn)`): `fn` receives `prev: T?` (`nil` on first run). Dormant when unobserved; stabilizes by height during `Flux.flush()` before `effect`s. Live cycles error; a dormant self-read returns its cached value. A dormant cycle between computeds returns cached values when it runs and errors when only checked for changes. Default equality is SameValueZero (`NaN == NaN`); pass `false` to always propagate; custom `equals` skips initial run and runs untracked.

## Effects (`Flux.effect`), `batch`, `flush` and Cleanup

- **`Flux.effect(fn: (() -> ...unknown) | ((prev: nil) -> ...unknown)): Node<nil>`**: Frame-batched, scope-owned (`PreRender` client, `Heartbeat` server). `fn` takes 0 args (accepts `Flux.on`). Call `Flux.flush()` in tests; self-triggering effects cap at 100 reruns/flush. Yielding inside an effect or `computed` errors at that line; the rest of the flush continues.
- **`Flux.batch<R...>(fn: () -> R...) -> R...`**: Flushes once synchronously on outermost exit (nesting coalesces; forwards returns; flushes committed writes before rethrowing). `fn` can't yield (errors at that line).
- **`Flux.cleanup(obj: Cleanable)`** / **`Flux.dispose(obj: Cleanable?)`**: Registers LIFO teardown on active `effect`/`computed`/`scope` (before re-runs and on disposal), or disposes immediately untracked (errors warned).
- **Function primitives (large non-UI graphs):** `createSignal(v, eq?)` -> `(get, set)` (`set(nil)` writes directly; peek via `Flux.raw(get)`), `createMemo(fn, eq?)` -> `get`, `createEffect(fn)`. Accepted anywhere a `Reactive` is. Use `signal`/`computed` for UI, public APIs, and `Sync` ([performance-and-architecture.md](performance-and-architecture.md)).

## Tracking Control and Event Bridges

| Function | Subscribes? | Behavior |
|---|---|---|
| `Flux.read(v: Reactive<T>): Unwrap<T>` | Yes | Calls `v()` if `Node` or function, otherwise returns `v` |
| `Flux.raw(v: Reactive<T>): Unwrap<T>` | No | Calls `v:peek()` if `Node`, runs getter untracked, or returns `v` |
| `Flux.untrack(fn, ...)` | No | Runs `fn(...)` untracked while keeping active `Scope` ownership (e.g., around `task.spawn`) |
| `Flux.on(deps, fn, defer?)` | `deps` only | Returns `(prevResult: R?) -> R` (`R?` if `defer = true`) for `effect`/`computed`. Tracks one dep or array `{ a, b }` (dicts fail `--!strict`). Runs `fn(input, prevInput, prevResult)` untracked (`prevResult` is `nil` in effects; `defer` skips 1st run) |
| `Flux.listen(source, fn): () -> ()` | `source` (scope) | Runs `fn(value, previous)` on later changes of a node or getter, each call on its own `task.spawn` thread (yield-safe, untracked). Auto-cleans in `scope`; returns `disconnect` |
| `Flux.fromSignal(sig, initial?)` | Signal/event | Bridges `RBXScriptSignal` or `{ Connect \| connect }` (1st arg) to deduplicated read-only `Node` (scope-owned; also `Flux(sig, initial?)`) |
| `Flux.collection(query, root?)` | Collection | Tracks selector `query` under `root` (`game` default) via `CollectionService:CreateCollection` (else tag signals for a single `.Tag`, else `QueryDescendants`), publishing cloned arrays (scope-owned) |
| `Flux.isNode(v)` / `Flux.isReactive(v)` / `Flux.isTracking()` | No | Checks `Node`, `Node`/function, or active tracked reaction |

## Scopes and Ownership (`scope`, `here`, `getOwner`, `withOwner`)

- **`Flux.scope<R...>(fn: (Scope) -> R...) -> (Scope, R...)`**: Returns `Scope` (0 returns) or `(Scope, ...)` forwarding all values from `fn`. Owns `computed`, `effect`, `listen`, `new`/`edit`/`template`/`property`/`fromSignal`/`collection`, `store`, `async`, `selector`, `for*`, `show*`/`switch`/`presence`, `Clock.slot`, `spring`/`tween`, and `cleanup` (LIFO).
- **`Flux.here()`** requires an active owner (throws at root); runner calls `fn` in captured context or returns `nil` after disposal.
- `Flux.getOwner(): Owner?` captures context; `Flux.withOwner(owner: Owner?, fn)` restores it (releasing new resources on dead owners; `nil` runs at root).

## Deep Stores (`Flux.store`, `Flux.Store`)

- **`Flux.store<T>(initialTable: T): T`**: Deep proxy tracking per-key reads, nested plain unfrozen tables, generalized `for`, and `#store`. Never use `table.*`, `pairs`, or `ipairs`. Missing keys drop live wrappers when unobserved while keeping lazy cache invalidation.
- **Mutations and lifecycle:** `Flux.Store.{insert, remove, move, reconcile, unwrap, Destroy}` (`reconcile(proxy, snapshot, key?)` matches arrays by `key`, falls back to index for nil keys, splits aliases, and preserves live subscribers across keyed lists; `Destroy` is cycle-safe; under `--!strict`, wrap `Flux.Store.Destroy(s)` in a closure for `Flux.cleanup`).

## Context, Async and Recoverable `Flux.safe`

Keep scope setup and graph computations synchronous; use event handlers or async fetchers for yielding work.

- **`Flux.context(defaultValue: T): Context<T>`**: Frozen (`Ctx:get()`, `Ctx:provide(value, fn)`, `Flux.bindContext(fn)`). Root nodes, scopes, conditionals/lists, and `bindContext` isolate from outer `provide`; items retain creation context across re-runs and `withOwner`.
- **`Flux.async`**: `Flux.async(source, fetcher, initial?)` (gated off on `nil`/`false`) or `Flux.async(fetcher, initial?)`. Runs `fetcher(value, prev, refetching, isStale)` isolated, discarding stale fetches. Exposes `.data`, `.loading`, `.error: Node<string?>`, `.state`, `:refetch(payload?)`, `:mutate(val)`, `:Destroy()`.
- **`Flux.safe<T, F>(tryFn: () -> T, fallback: F | ((err: unknown, reset: () -> ()) -> F), equals?) -> Node<T | F>`**: Computed error boundary catching `tryFn` and descendant effect errors (`fallback` untracked; `reset()` deferred/event-only; catches each boundary's first effect error, then gives up after 100 tries in one flush; wrap function `F` in `function() return fn end`).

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
