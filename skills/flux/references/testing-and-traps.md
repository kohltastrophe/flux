# Testing and Traps

Deterministic virtual-time testing (`Flux.flush`, `Flux.Clock`), runtime verification tiers (`sert` vs Studio), package setup, and the complete high-frequency trap checklist.

## Exported Clock and Compat Types

- `Flux.ClockPhase`: `"PreRender" | "RenderStepped" | "PostSimulation" | "Heartbeat"`.
- `Flux.ClockSlot`: `{ read defer, read delay, read cancel, read active, read Destroy }` (`Cleanable`). All methods use colon syntax (`slot:defer(fn)`, `slot:delay(0.1, fn)`, `slot:cancel()`, `slot:active()`, `slot:Destroy()`).
- `Flux.Datatypes`: Read-only facade exposed by `Flux.Compat` (`isRoblox`, `typeof`, `Color3`, `UDim`, `UDim2`, `Vector2`, `Vector3`, `CFrame`, `Rect`, `NumberRange`, `Font`, `TweenInfo`, `Enum`, `Content`, and sequence types).

## Deterministic Testing (`Flux.flush` and `Flux.Clock`)

- **`Flux.flush()`**: Synchronously stabilizes dirty observed `computed`s in height order and runs queued `effect`s and property bindings:
  ```luau
  const count = Flux.signal(0)
  const label = Flux.new "TextLabel" { Text = function() return `Count: {count()}` end }
  assert(label.Text == "Count: 0")
  count:set(5)
  Flux.flush()
  assert(label.Text == "Count: 5")
  ```
- **`Flux.Clock`**: Unified time source for timers, frame loops, `spring`, `tween`, and `presence`. Defaults to manual mode outside Roblox; toggle `Flux.Clock.manual(true)` inside Studio (sets `virtualNow = math.max(virtualNow, os.clock())`, not `0`):

| Function | Behavior |
|---|---|
| `Clock.manual(on: boolean)` / `Clock.isManual(): boolean` | Toggles/checks manual mode (advances `virtualNow` monotonically) |
| `Clock.step(seconds: number, frameLength?: number)` | Advances manual time in slices `<= frameLength` (default `1/60`s) |
| `Clock.drain()` / `Clock.reset()` | Runs `Clock.defer` queue to quiescence / clears manual timers and manual subscribers (preserves live `RunService` hooks) |
| `Clock.now(): number` / `Clock.wall(): number` | Monotonic seconds (`os.clock` live) / Unix epoch seconds (`GetServerTimeNow` live) |
| `Clock.delay(sec, fn, ...)` / `Clock.wait(sec?)` / `Clock.defer(fn, ...)` / `Clock.cancel(thread)` | Virtual-time `task.*` equivalents |
| `Clock.connect(phase: ClockPhase, fn): () -> ()` | Connects `fn(dt)` to `"PreRender" \| "RenderStepped" \| "PostSimulation" \| "Heartbeat"` |
| `Clock.slot(): ClockSlot` | Single-slot timer handle canceling prior work on reschedule or teardown (`:delay`/`:defer`/`:cancel`/`:active`/`:Destroy`) |

### Manual Frame Execution Order (`Clock.step`)

Each slice `dt` runs in engine order (draining `Clock.defer` between stages):
1. Advance `Clock.now()` by `dt` and resume due `Clock.delay` / `Clock.wait` threads.
2. Fire `"PreRender"` and `"RenderStepped"` listeners with `dt`.
3. Step active motions (`Flux.Motion.step(dt)`), run `Flux.flush()`, and flush `Flux.Sync`.
4. Fire `"PostSimulation"` (runs before `"Heartbeat"` live) and `"Heartbeat"` listeners with `dt`.

Wrap every test in a `Flux.scope` (or `Flux.mount`), check `Flux.getOwner() == nil` and `Flux.isTracking() == false` in teardown, and call `scope:Destroy()` + `Flux.Clock.reset()`.

## Runtime Tiers and Installation

- **Install:** Wally (`kohltastrophe/flux`), pesde (`pesde add wally#kohltastrophe/flux`), Rojo (`src/`), or `Flux.rbxm` in `ReplicatedStorage`.
- **Bare `luau`:** Pure reactive graph (`signal`, `computed`, `effect`, `listen`, `flush`, `scope`, `here`, `store`, `context`, `async`, `safe`, `pick`, `fallback`, `selector`, `Clock`, `Color.Oklab.{lighten, saturate, rotateHue, grayscale, mix}`, number/vector `spring`/`tween`). `Layout`, `Color3`, `new`/`edit`, and `Sync` fail fast via `Compat.requireRoblox` unless backed by `sert.env`.
- **Headless `sert.env` (`python3 tools/sert.py run`):** Injects Roblox datatypes, `Instance`, `PlayerGui`, and services onto `src/Compat` (`Flux.Compat` / `Flux.Datatypes`) for deterministic `new`, `edit`, `mount`, `portal`, `property`, `fromSignal`, `Layout`, `Responsive`, and `Sync` specs.
- **Studio / Open Cloud (`python3 tools/sert.py studio` / `cloud`):** Verifies live engine layout geometry, native `TextSize`, and rendering.

## High-Frequency Flux Traps

| Anti-Pattern / Trap | What Happens | Fix |
|---|---|---|
| `__ATTR`, `__TAG`, `__EVENT`, `__REF`, `__CLEAN`, `_Prop`, `_attr_*`, `_tag_*` | Removed in `0.7.0`; invalid member at runtime | Use `Flux.attr`, `Flux.tag`, `Flux.changed` (`.attr`/`.tag`), `Flux.ref`, `Flux.clean` at numeric slots |
| `if count == 5` or `if count > 3` | `==` checks identity (`false`); `>` throws | Read explicitly: `if count() == 5`, `if count() > 3` |
| ``Text = `Count: {count}` `` | Evaluates once at mount; never updates | Wrap in getter: ``Text = function() return `Count: {count()}` end`` |
| Calling a node with arguments, even `nil` | Throws | Read with `node()`, write with `node:set(value)` |
| `table.insert(store.list, x)` / `pairs(store)` | Bypasses proxy; observers stay stale | Use `Flux.Store.insert`/`remove`/`move` and generalized `for` |
| `Flux.cleanup(store)` in `--!strict` | `Flux.store<T>` returns `T`, not `Cleanable` | Pass `function() Flux.Store.Destroy(store) end` |
| `props.enabled or true` | Turns explicit `false` into `true` | Use `Flux.fallback(props.enabled, true)` (or `Flux.prop(true)`) |
| `Size = Flux.tween(fn)` outside a scope | Motion driver outlives `Destroying` and leaks | Create in `Flux.scope`/`Flux.mount` or pass `Flux.clean(motion)` |
| `slot.delay(0.1, fn)` / `slot.cancel()` | Dot call omits `self` on colon method (`F011`) | Call all `ClockSlot` methods with `:`: `slot:delay`, `slot:defer`, `slot:cancel`, `slot:active`, `slot:Destroy` |
| `Flux.on({ a = sigA }, fn)` | Dict deps fail `--!strict` and never subscribe | Pass array `{ sigA, sigB }` or single dep |
| Standalone `Flux.on(...)` or `Flux.portal(...)` | Discards runner / `Portal` descriptor | Pass `Flux.on` to `effect`/`computed`; return/embed `Flux.portal` |
| `Flux.signal(nil)` passed to `Flux.ref` | Infers `State<nil>` and fails `--!strict` | Annotate: `Flux.signal(nil :: TextBox?)` |
| Mutating `Flux.merge(...)` result | Frozen table throws on write | Clone via `Flux.split(merged)` or pass into `Flux.new`/`Flux.edit` |
| `Flux.forValue` on snapshots or duplicate primitives | Rebuilds rows / collides on duplicates | Use `Flux.forKey` for records, `Flux.forIndex` for primitives |
| `row().id` inside `Flux.forKey` selection / clicks | Subscribes selection to every row update | Capture `const id = Flux.raw(row).id` once |
| `selectedId() == row.id` across `N` rows | Re-runs all `N` rows (`O(N)`) | Use `const isSelected = Flux.selector(selectedId)` (`O(1)` default `==`) |
| `Prop = function() return node() end` | Redundant closure + `Bind.toFn` effect per instance | Pass `Prop = node` directly (`Bind.to` needs no effect) |
| `Flux.own({...})` inside a component | Busts `schemasWithDefaults` cache per render | Hoist `const OWN = Flux.own({...})` to module scope |
| Unannotated `forValue`/`forKey`/`listen`/`on` callback params, or `own.sig:update(fn)` after `splitOwn` | Luau infers `unknown` (no completions, `#v` fails) | Annotate: `function(_i, item: () -> Item)`, `function(n: number)` |
| `scope: Flux.Owner` + `scope:Destroy()` | `Flux.Owner` lacks `:Destroy()` | Annotate `function(scope: Flux.Scope)` |
| `Flux.here()` outside an owner | Throws at runtime | Call inside `Flux.scope`, `Flux.mount`, or `effect` |
| `Flux.Sync.Key` or assuming global writes | `__index` removed; writes default `"player"` | Write through `Flux.Sync(key, init, fn, "global")` for shared updates. Dynamic lookups are read-only. |
| Removed `0.6.0` APIs (`Interact`, `retrack`, 0-arg `untrack()`) | Nil field errors | Move interactions to `flux-primitives`; wrap in `Flux.untrack(fn)` |
| Yielding in `computed`/`effect`/`Sync` validator | Errors at that line (rejects the write in a validator) | Use `Flux.async`, `Flux.listen`, or `Flux.untrack(function() task.spawn(...) end)` |
| Returning `function() ... end` from `effect`/`createEffect` | Ignored silently; leaks (`F025`) | Register teardown via `Flux.cleanup(fn)` |
| `s.update(fn)` or `s.set(v)` | Missing receiver (`F007`) | Use `s:update(fn)` or `s:set(v)` |
| Signal write during a memo read | Can trigger another evaluation (`F026`) | Return the derived value and move writes to event handlers |
| `Flux.createEffect` outside a scope | Warns and runs forever (`F027`) | Call inside `Flux.scope`/`Flux.mount`, or use `Flux.effect` |
| Reading, calling, or joining a prop inside a `Flux.template` builder | Throws ``no value yet`` (the builder runs once) | Place the prop directly; derive values where you call the template |
| Mutating table inside `Flux.signal` / `Sync` | `sig:set(sameTable)` skips `==` | Call `sig:update()` / `sig:set(tbl, true)`, or use `Flux.store` |
