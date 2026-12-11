# Testing and Traps

Deterministic virtual-time testing (`Flux.flush`, `Flux.Clock`), runtime verification tiers (`sert` vs Studio), package setup, and the complete high-frequency trap checklist.

## Exported Clock and Compat Types

- `Flux.ClockPhase`: `"PreRender" | "RenderStepped" | "Heartbeat"`.
- `Flux.ClockSlot`: `{ read defer, read delay, read cancel, read active, read Destroy }` (`Cleanable`). **Important calling convention:** `defer`, `delay`, `cancel`, and `active` take no `self` (call with `.`, e.g. `slot.delay(0.1, fn)`), while only `slot:Destroy()` uses `:`.
- `Flux.Datatypes`: Read-only facade exposed by `Flux.Compat` (`isRoblox`, `typeof`, `Color3`, `UDim`, `UDim2`, `Vector2`, `Vector3`, `CFrame`, `Rect`, `NumberRange`, `Font`, `TweenInfo`, `Enum`, `Content`, and sequence types).

## Deterministic Testing (`Flux.flush` and `Flux.Clock`)

- **`Flux.flush()`**: Synchronously stabilizes dirty observed `computed`s in height order and runs queued `effect`s and property bindings:
  ```luau
  const count = Flux.signal(0)
  const label = Flux.new "TextLabel" { Text = function() return `Count: {count()}` end }
  assert(label.Text == "Count: 0")
  count(5)
  Flux.flush()
  assert(label.Text == "Count: 5")
  ```
- **`Flux.Clock`**: Unified time source for timers, frame loops, `spring`, `tween`, and `presence`. Defaults to manual mode outside Roblox; toggle `Flux.Clock.manual(true)` inside Studio (initializes `virtualNow` to `math.max(virtualNow, os.clock())` for monotonicity, not `0`):

| Function | Behavior |
|---|---|
| `Clock.manual(on: boolean)` / `Clock.isManual(): boolean` | Toggles/checks manual mode (advances `virtualNow` monotonically) |
| `Clock.step(seconds: number, frameLength?: number)` | Advances manual time in slices `<= frameLength` (default `1/60`s) |
| `Clock.drain()` / `Clock.reset()` | Runs `Clock.defer` queue to quiescence / clears manual timers and manual subscribers (preserves live `RunService` hooks) |
| `Clock.now(): number` / `Clock.wall(): number` | Monotonic seconds (`os.clock` live) / Unix epoch seconds (`GetServerTimeNow` live) |
| `Clock.delay(sec, fn, ...)` / `Clock.wait(sec?)` / `Clock.defer(fn, ...)` / `Clock.cancel(thread)` | Virtual-time `task.*` equivalents |
| `Clock.connect(phase: ClockPhase, fn): () -> ()` | Connects `fn(dt)` to `"PreRender" \| "RenderStepped" \| "Heartbeat"` |
| `Clock.slot(): ClockSlot` | Creates a single-slot timer handle canceling prior pending work on reschedule or scope teardown (use `.delay`/`.defer`/`.cancel`/`.active` and `:Destroy()`) |

### Manual Frame Execution Order (`Clock.step`)

Each slice `dt` runs in engine order (draining `Clock.defer` between stages):
1. Advance `Clock.now()` by `dt` and resume due `Clock.delay` / `Clock.wait` threads.
2. Fire `"PreRender"` and `"RenderStepped"` listeners with `dt`.
3. Step active motions (`Flux.Motion.step(dt)`), run `Flux.flush()`, and flush `Flux.Sync`.
4. Fire `"Heartbeat"` listeners with `dt`.

Wrap every test in a `Flux.scope` (or `Flux.mount`), check `Flux.getOwner() == nil` and `Flux.isTracking() == false` in teardown, and call `scope:Destroy()` + `Flux.Clock.reset()`.

## Runtime Tiers and Installation

- **Install:** Wally (`kohltastrophe/flux`), pesde Roblox (`pesde add wally#kohltastrophe/flux`), Rojo (`src/`), or `Flux.rbxm` in `ReplicatedStorage`.
- **Standalone bare `luau`:** Pure reactive graph (`signal`, `computed`, `effect`, `listen`, `flush`, `scope`, `here`, `store`, `context`, `async`, `safe`, `pick`, `fallback`, `selector`, `Clock`, `Color.Oklab.{lighten, saturate, rotateHue, grayscale, mix}`, number/vector `spring`/`tween`). `Layout`, `Color3` helpers, `new`/`edit`, and `Sync` fail fast outside Roblox via `Compat.robloxStubs` unless backed by `sert.env`.
- **Headless `sert.env` (`python3 tools/sert.py run`):** Injects Roblox datatypes, `Instance`, `PlayerGui`, and services onto `src/Compat` so `new`, `edit`, `mount`, `portal`, `property`, `fromSignal`, `Layout`, `Responsive`, and `Sync` tests run deterministically in standalone `luau`. Downstream libraries can read `Flux.Compat` (`Flux.Datatypes`) directly.
- **Headless Studio / Open Cloud (`python3 tools/sert.py studio` / `cloud`):** Verifies live Roblox engine layout geometry, native `TextSize`, and rendering.

## High-Frequency Flux Traps

| Anti-Pattern / Trap | What Happens | Fix |
|---|---|---|
| `__ATTR`, `__TAG`, `__EVENT`, `__REF`, `__CLEAN`, `_Prop`, `_attr_*`, `_tag_*` | Removed; throws invalid member at runtime | Use `Flux.attr`, `Flux.tag`, `Flux.changed` (`.attr`/`.tag`), `Flux.ref`, `Flux.clean` at numeric slots |
| `if count == 5` or `if count > 3` | `==` compares table identity (`false`); `>` throws | Read explicitly: `if count() == 5` and `if count() > 3` |
| ``Text = `Count: {count}` `` | Evaluates string once at mount; never updates | Wrap in getter: ``Text = function() return `Count: {count()}` end`` |
| `node(nil)` to clear a signal | Indistinguishable from `node()`; performs a **read** | Call `node:set(nil)` or `node(nil, true)` |
| `table.insert(store.list, x)` / `pairs(store)` | Bypasses store proxy; observers and `#store.list` stay stale | Use `Flux.Store.insert`/`remove`/`move` and generalized `for` |
| `Flux.cleanup(store)` in `--!strict` | `Flux.store<T>` returns `T`, not `Cleanable` | Pass `function() Flux.Store.Destroy(store) end` |
| `props.enabled or true` | Turns explicit `false` into `true` | Use `Flux.fallback(props.enabled, true)` (or `Flux.prop(true)`) |
| `Size = Flux.tween(fn)` outside a scope | Motion driver effect outlives `instance.Destroying` and leaks | Create inside `Flux.scope`/`Flux.mount` or add `Flux.clean(motion)` |
| `slot:delay(0.1, fn)` / `slot:cancel()` | Colon shifts `self` into arg 1; fails `--!strict` and breaks at runtime | Call `slot.delay(...)`, `slot.defer(...)`, `slot.cancel()`, `slot.active()`; only `slot:Destroy()` uses `:` |
| `Flux.on({ a = sigA }, fn)` | Dictionary deps are rejected under `--!strict` and silently never subscribe at runtime | Pass an array `{ sigA, sigB }` or single dep |
| Standalone `Flux.on(...)` or `Flux.portal(...)` | Discards runner / `Portal` descriptor; never subscribes or mounts | Pass `Flux.on` to `effect`/`computed`; return or embed `Flux.portal` |
| `Flux.signal(nil)` passed to `Flux.ref` | Infers `State<nil>` and fails `--!strict` | Annotate explicitly: `Flux.signal(nil :: TextBox?)` |
| Mutating `Flux.merge(...)` result | `Flux.merge` returns a frozen table; mutating throws at runtime | Clone via `Flux.split(merged)` or pass into `Flux.new`/`Flux.edit` |
| `Flux.forValue` on snapshot tables or duplicate primitives | Rebuilds rows on snapshot swap / collides on duplicates | Use `Flux.forKey(list, keyOf, fn)` for records and `Flux.forIndex` for primitives |
| `row().id` inside `Flux.forKey` selection / click handlers | Subscribes selection to every row payload update | Capture invariant `const id = row:peek().id` once in the mapper (annotate `row: Flux.Node<Row>`) |
| `selectedId() == row.id` across $N$ rows | Re-runs all $N$ rows on every change ($O(N)$) | Use `const isSelected = Flux.selector(selectedId)` ($O(1)$ for plain keys; overloaded equality or custom `equals` is $O(K)$) |
| `Prop = function() return node() end` | Creates a redundant closure + `Bind.toFn` effect per instance | Pass `Prop = node` directly (`Bind.to` shares 1 fanout effect across all N instances) |
| `Flux.own({...})` inside a component function | Allocates, freezes, and busts the `schemasWithDefaults` cache per render | Hoist `const OWN = Flux.own({...})` to module scope |
| `node:update(function(n) ... end)` unannotated in `--!strict` | Fails New Solver inference (`Consider placing annotations on n`) | Annotate parameter or return type: `node:update(function(n: number) return n + 1 end)` |
| `scope: Flux.Owner` + `scope:Destroy()` | `Flux.Owner` (`{ unknown }`) lacks `:Destroy()` in `--!strict` | Annotate `function(scope: Flux.Scope)` (or `Flux.Node<unknown>`) |
| `Flux.here()` called outside a reactive owner | Throws at runtime (no owner to attach cleanups to) | Call `Flux.here()` inside `Flux.scope`, `Flux.mount`, or an `effect` |
| `Flux.Sync.Key` or assuming global client writes | `__index` auto-minting removed; validated writes default to `"player"` | Call `Flux.Sync(key, init?, fn?, "global")` or `Flux.Sync.get(key)`; narrow `value: unknown` |
| Removed `0.6.0` APIs (`Interact`, `retrack`, 0-arg `untrack()`) | Nil field errors at runtime | Move interactions to `flux-primitives`; wrap fences in `Flux.untrack(fn)` |
| Yielding in `computed`/`effect`/`Sync` validator | Corrupts tracking frame or rejects `Sync` remote writes | Use `Flux.async`, `Flux.listen`, or wrap `task.spawn` inside `Flux.untrack(fn)` |
| Returning `function() ... end` from `effect`/`createEffect` | Ignored silently; resource leaks (`F025`) | Register teardown via `Flux.cleanup(function() ... end)` inside the effect |
| Calling `Flux.createEffect` outside a scope | Warns and runs forever (no handle returned) | Call inside `Flux.scope`/`Flux.mount`, or use `Flux.effect` when unowned |
| Mutating table inside `Flux.signal` / `Sync` | `sig(sameTable)` skips equality (`==`) | Call `sig:update()` / `sig(tbl, true)`, or use `Flux.store` |
