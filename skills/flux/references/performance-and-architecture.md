# Performance and Architecture

Engine-grounded rules for writing the fastest, lowest-allocation Flux `0.6.0+` code in `--!strict` + `--!optimize 2` Luau.

## 1. Property Binding Cost Model (`Bind.to` vs `Bind.toFn`)

For large views with many calls to the same class, reuse a typed constructor such as `const makeLabel = Flux.new "TextLabel"`. Calling `makeLabel { Text = title }` keeps property completion and can reduce editor latency. Each call builds a fresh instance. Keep the inline form for one-off controls.

`Flux.new` and `Flux.edit` dispatch reactive property values onto two distinct internal paths (`src/Bind.luau`):

| Property Value | Internal Path | Allocations & Fanout | When to Use |
|---|---|---|---|
| `Text = label` (`Node<T>`) | `Bind.to` | Direct fast-bind slot on 1st binding (signals zero-effect); **1 shared effect** across 2+ bindings | **Always** when passing an existing `signal`, `computed`, `spring`, or `tween` |
| `Text = function() return \`{n()}\` end` | `Bind.toFn` | **1 raw `syncEffect`** (no `Computed` wrapper, deduped via `lastVal == nextVal`) | **1-to-1 derived bindings** read by a single property |
| `const c = Flux.computed(...)` + `Prop = c` (2+ bindings) | `Bind.to` | **1 `computed` + 1 shared fanout effect** across all N instances | **1-to-many derived values** shared across 2+ properties or instances |
| `Text = function() return label() end` | `Bind.toFn` | **Wasteful:** adds closure + dedicated effect per instance | **Never.** Pass `Text = label` directly (`audit_flux.py` flags `F019`) |
| `Text = memoGetter` / `sigGetter` (from `createSignal`/`createMemo`) | `bindPropFnNew` / `bindRawPropSub` | `new`/`template` promote bare getters to direct prop subs (no closure re-eval); `edit`/`bind`/`attr` use direct `bindRawPropSub` (also skips `fnProbe`) | Fast 1-to-1 bindings (`new`, `edit`, `bind`, `template`); use `Flux.computed` for N-way fanout |

- **Prefer static values over redundant bindings:** Static values (`Size = UDim2.fromOffset(120, 36)`) assign once with zero effect or `Destroying` overhead when no reactive props or cleanups exist.

## 2. Zero-Wrapper Primitives (`createSignal`, `createMemo`, `createEffect`)

Use Solid-style function tuples for private high-frequency state, simulation math, and large dependency graphs. They run `@native`, skip `Node` wrapper tables and metatable `__call` dispatch, and shrink per-node memory footprint:

| Use `createSignal` / `createMemo` / `createEffect` | Use `Flux.signal` / `Flux.computed` / `Flux.effect` |
|---|---|
| Internal component state, 60 Hz HUD counters, physics/layout math, dense DAGs | Public module APIs needing `:get()`, `:peek()`, `:update()`, `:Destroy()`, `:onObserved()` |
| Passing a standalone setter to a callback, `Flux.model(get, set)`, `Flux.selector(get)`, `Flux.bind` | `Flux.listen(node, fn)`, `Flux.Sync`, public `Node` contracts |
| Reading from hot inner loops (`createSignal` / `createMemo` avoid wrapper dispatch) | Shared UI tokens bound to many instances (`Bind.to` shares 1 fanout effect across all N instances) |

- **Untracked reads on tuples:** `createSignal`/`createMemo` getters have no `:peek()`; read untracked via `Flux.raw(get)` or `Flux.untrack(get)`.

```luau
--!strict
--!optimize 2
const Flux = require(ReplicatedStorage.Flux)

const getHp, setHp = Flux.createSignal(100)
const getMaxHp, setMaxHp = Flux.createSignal(100)
const getRatio = Flux.createMemo(function(): number
	const maxHp = getMaxHp()
	return if maxHp > 0 then math.clamp(getHp() / maxHp, 0, 1) else 0
end)
-- Single-use UI binding uses Bind.toFn directly; shared color across 10 bars uses Flux.computed (Bind.to)
const hpColor = Flux.computed(function(): Color3
	return if getRatio() < 0.25 then Color3.fromRGB(230, 70, 70) else Color3.fromRGB(70, 210, 120)
end)
```

## 3. Reactive Graph Hot-Path Laws (`src/Graph.luau`)

1. **Keep dependency read order stable:** Tracked reads hit a 2-instruction `O(1)` slot fast path (`r[i] == node; curIdx = i + 2`), skipping dependency reconciliation with zero allocations.
2. **Cache repeated reads in `const` locals:** Bind `const v = sig()` once inside a `computed`, `createMemo`, or getter instead of reading `sig()` repeatedly across branches.
3. **Preserve early cutoff:** Flux stops propagation via SameValueZero (`==` plus `NaN == NaN`). Roblox value types (`number`, `string`, `boolean`, `Vector2`, `Vector3`, `UDim`, `UDim2`, `Color3`, `CFrame`) compare by value; fresh tables compare by reference unless you pass `equals(old, new)`:
   ```luau
   const gridPos = Flux.createMemo(function()
   	return { x = math.floor(rawX() / 16), y = math.floor(rawY() / 16) }
   end, function(a, b)
   	return a.x == b.x and a.y == b.y
   end)
   ```
4. **Stay dormant until observed:** Unobserved `computed`/`createMemo` nodes hold zero subscriptions; never attach idle `Flux.effect`s to keep them warm.

## 4. Zero-Churn Components, Props, and Tags (`src/Edit.luau`)

Hoist `Flux.own(...)` to module scope so `schemasWithDefaults` caches by identity instead of busting per render (`audit_flux.py` flags `F018`). Use `Flux.splitOwn(props, OWN)` for single-schema components (reserve `Flux.split` for multi-group splits or key arrays).

Forward `rest` in one `runEdit` pass: place component-owned keys at the outer level (`Flux.new "Frame" { Name = "Card", ..., rest }`) when component keys win, or wrap defaults in a cast nested table (`Flux.new "Frame" { { BackgroundTransparency = 0.2, ... } :: Flux.Props<"Frame">, rest }`) when `rest` wins. `collectNestedPlans` walks reverse numeric order, so overridden defaults never bind and `Parent` + `Destroying:Once` wire once. Reserve `Flux.edit(existing)(patch)` for already-built instances.

Prefer named boolean `Flux.tag("Active", isActive)` (or `Flux.tag { Active = isActive }`) over `Flux.pick` for boolean conditions. `bindNamedTag` toggles directly with zero per-update tables and zero extra `computed` for `Node<boolean>` (such as `Flux.presence`'s `exiting`), whereas `Flux.pick(cond, "Active")` adds a `computed` and a fresh `nextSet` diff table per toggle. Reserve `Flux.pick(val, "Tag")` for non-boolean truthiness (`User?`) or dynamic tag names.

## 5. Lists, Selection, and Large Collections

- **Capture invariant keys in `Flux.forKey`:** Read `const id = Flux.raw(row).id` once per row instead of reading `row().id` inside selection/click callbacks:
  ```luau
  const isSelected = Flux.selector(selectedId)
  Flux.forKey(rows, function(r: Row) return r.id end, function(index: () -> number, row: () -> Row)
    const id = Flux.raw(row).id
    return Flux.new "TextButton" {
        LayoutOrder = index,
        Text = function()
            const r = row()
            return `{r.name}: {r.score}`
        end,
        Flux.tag("Selected", function() return isSelected(id) end),
        Activated = function() selectedId:set(id) end,
    }
  end)
  ```
- **`Flux.template` + `Flux.bind` for large homogeneous lists:** Define static row trees once with `Flux.template "Frame" { ... }` or `Flux.template(prefab)` (`Defaults` run once), then hydrate via `Row(props?, slots?)` or `const r = Row:clone()` + `Flux.bind(r, prop, src)` (attaches straight to the row's scope cleanup list). Wrap multi-signal sync mutations in `Flux.batch(fn)` to flush once.
- **`Flux.selector(source)` is `O(1)` by default:** Supports both `Flux.signal` and `Flux.createSignal` getters; updates at most 2 keys per change (custom `equals` scans all live keys in `O(K)`).
- **Virtualize large lists:** Past ~50-100 rows in a `ScrollingFrame`, use `FluxPrimitives.Virtualizer.mount(scroller, { size = 36, ... })` (`size` is `O(1)` vs `O(N)` `rowSize`).

## 6. Stores, Motion, Sync, and Compiler Flags

- **Stores vs flat signals:** Use `Flux.store` + `Flux.Store.reconcile(proxy, snap, "id")` for nested snapshots so unchanged leaves stay silent; use `createSignal` or `signal` for 60 Hz scalars to skip proxy indirection.
- **One motion for multi-property transitions:** Drive one `0..1` `Flux.spring`/`Flux.tween` and derive properties via `Bind.toFn`/`Color.mix`. Hoist static `TweenInfo`/`TweenConfig` to module scope, keep `Flux.Flags.reducedMotion = true`, and own bound motions via `Flux.scope`/`mount` or `Flux.clean(motion)`.
- **Lean `Flux.Sync` payloads:** Split high-frequency values into `:unreliable(true)` signals well below the ~900-byte MTU, keep large static tables in separate reliable signals, and keep server-only state out of `Flux.Sync`.
- **Compiler header:** Start modules with `--!strict`, `--!optimize 2`, and `const` bindings (Studio ≥ 713 / Luau ≥ 0.713) for tighter bytecode.
