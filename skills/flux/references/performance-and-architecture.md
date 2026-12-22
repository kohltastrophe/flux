# Performance and Architecture

Engine-grounded rules for writing the fastest, lowest-allocation Flux `0.6.0+` code in `--!strict` + `--!optimize 2` Luau.

## 1. Property Binding Cost Model (`Bind.to` vs `Bind.toFn`)

`Flux.new` and `Flux.edit` dispatch reactive property values onto two distinct internal paths (`src/Bind.luau`):

| Property Value | Internal Path | Allocations & Fanout | When to Use |
|---|---|---|---|
| `Text = label` (`Node<T>`) | `Bind.to` | **1 shared effect per `Node`** across all N bound instances | **Always** when passing an existing `signal`, `computed`, `spring`, or `tween` |
| `Text = function() return \`{n()}\` end` | `Bind.toFn` | **1 raw `syncEffect`** (no `Computed` wrapper, deduped via `lastVal == nextVal`) | **1-to-1 derived bindings** read by a single property |
| `const c = Flux.computed(...)` + `Prop = c` (2+ bindings) | `Bind.to` | **1 `computed` + 1 shared fanout effect** across all N instances | **1-to-many derived values** shared across 2+ properties or instances |
| `Text = function() return label() end` | `Bind.toFn` | **Wasteful:** adds closure + dedicated effect per instance | **Never.** Pass `Text = label` directly (`audit_flux.py` flags `F019`) |
| `Text = memoGetter` (from `createMemo`) on N instances | `Bind.toFn` x N | **N separate effects** (functions hit `Bind.toFn`, not `Bind.to`) | Keep `createMemo` for 1-to-1 bindings or internal graph math; use `Flux.computed` for N-way UI fanout |

- **Prefer static values over redundant bindings:** If a value never changes after mount, pass the static value directly (`Size = UDim2.fromOffset(120, 36)`). `Flux.new` assigns static keys in a single suspended pass with zero effect or `Destroying` overhead when no reactive props or cleanups exist.

## 2. Zero-Wrapper Primitives (`createSignal`, `createMemo`, `createEffect`, `getter`, `setter`)

Use Solid-style function tuples for private high-frequency state, simulation math, and large dependency graphs. They run `@native`, skip `Node` wrapper tables and metatable `__call` dispatch, and shrink per-node memory footprint:

| Use `createSignal` / `createMemo` / `createEffect` | Use `Flux.signal` / `Flux.computed` / `Flux.effect` |
|---|---|
| Internal component state, 60 Hz HUD counters, physics/layout math, dense DAGs | Public module APIs needing `:get()`, `:peek()`, `:update()`, `:Destroy()`, `:onObserved()` |
| Clearing nullable state cleanly (`setVal(nil)` has no read/write ambiguity) | Two-way bindings (`Flux.model(sig)`), `Flux.listen(node, fn)`, `Flux.Sync` |
| Reading from hot inner loops (`Flux.getter(node)` / `Flux.setter(node)` unwrap existing nodes) | Shared UI tokens bound to many instances (`Bind.to` shares 1 fanout effect across all N instances) |

- **Untracked reads and strict `Flux.setter`:** `createSignal` and `createMemo` getters have no `:peek()`, so read them untracked with `Flux.raw(get)` or `Flux.untrack(get)`. Under New Solver, `Flux.setter(sig)` works cleanly on non-nullable `State<T>` (e.g., `State<number>`), whereas nullable `State<T?>` hits `State`'s `T & ~(nil)` `__call` overload; use `Flux.createSignal(nil :: T?)` or `sig:set(v)` for nullable state.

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

1. **Keep dependency read order stable:** Every tracked read checks a 2-instruction `O(1)` slot fast path (`r[i] == node; curIdx = i + 2`). Reading the same dependencies in consistent order skips dependency-list reconciliation and allocates zero tables.
2. **Cache repeated reads in `const` locals:** Inside a `computed`, `createMemo`, or property getter, bind `const v = sig()` once instead of calling `sig()` 3 times across branches.
3. **Preserve early cutoff:** Flux uses SameValueZero (`==` plus `NaN == NaN`) to stop downstream propagation when a `computed` returns an equal value. Roblox value types (`number`, `string`, `boolean`, `Vector2`, `Vector3`, `UDim`, `UDim2`, `Color3`, `CFrame`) compare by value automatically. Fresh tables compare by reference and break early cutoff unless you supply a custom `equals(old, new)`:
   ```luau
   const gridPos = Flux.createMemo(function()
   	return { x = math.floor(rawX() / 16), y = math.floor(rawY() / 16) }
   end, function(a, b)
   	return a.x == b.x and a.y == b.y
   end)
   ```
4. **Stay dormant until observed:** Unobserved `computed` and `createMemo` nodes hold zero upstream subscriptions. Never attach idle `Flux.effect`s just to "keep a computed warm."

## 4. Zero-Churn Components, Props, and Tags (`src/Edit.luau`)

Hoist `Flux.own(...)` schemas to module scope so `schemasWithDefaults` caches by table identity instead of allocating and busting the cache on every render (`audit_flux.py` flags `F018`). Split single-schema components with `Flux.splitOwn(props, OWN)` for a single pass with exact `--!strict` types and `Flux.prop(default)` defaults, reserving `Flux.split` for multi-group splits or key-literal arrays.

Forward `rest` in a single `runEdit` pass whenever possible. Put component-owned keys at the outer level (`Flux.new "Frame" { Name = "Card", ..., rest }`) when component keys should win. Wrap defaults inside a strictly cast nested table (`Flux.new "Frame" { { BackgroundTransparency = 0.2, ... } :: Flux.Props<"Frame">, rest }`) when caller `rest` should override defaults: `collectNestedPlans` walks reverse numeric order, so overridden default bindings are never created or released and `Parent` plus `Destroying:Once` wire only once. Reserve `Flux.edit(existing)(patch)` for hydrating or patching already-built instances.

Prefer named boolean `Flux.tag("Active", isActive)` (or `Flux.tag { Active = isActive }`) entries over `Flux.pick` whenever the condition is boolean. `bindNamedTag` toggles a boolean directly with zero per-update table allocations and zero extra `computed` when `isActive` is a `Node<boolean>` (such as `exiting` from `Flux.presence`), whereas `Flux.pick(cond, "Active")` creates a `computed` and allocates a fresh `nextSet = {}` diff table on every toggle. Reserve `Flux.pick(val, "Tag")` for non-boolean truthy values (`User?`) or dynamic tag-name selection.

## 5. Lists, Selection, and Large Collections

- **Capture invariant keys inside `Flux.forKey`:** Because `keyOf(item)` is constant for a row's lifetime, read `const id = row:peek().id` once inside the mapper (annotate `row: Flux.Node<Row>` in `--!strict` New Solver when mixing `:peek()` and `row()`). Never read `row().id` inside selection tags or `Activated` callbacks, or every row field update wakes selection logic:
  ```luau
  const isSelected = Flux.selector(selectedId)
  Flux.forKey(rows, function(r: Row) return r.id end, function(index, row: Flux.Node<Row>)
  	const id = row:peek().id
  	return Flux.new "TextButton" {
  		LayoutOrder = index,
  		Text = function()
  			const r = row()
  			return `{r.name}: {r.score}`
  		end,
  		Flux.tag("Selected", function() return isSelected(id) end),
  		Activated = function() selectedId(id) end,
  	}
  end)
  ```
- **Default `Flux.selector(source)` is `O(1)`; custom `equals` is `O(K)`:** Without `equals`, `selector` updates at most 2 keys per change. Passing a custom `equals` scans every live key on every change; use it only when `==` cannot match.
- **Virtualize large scrollable lists:** Beyond ~50–100 rows in a `ScrollingFrame`, switch from `forKey` to `FluxPrimitives.Virtualizer.mount(scroller, { size = 36, ... })`. Uniform `size` is `O(1)` vs `O(N)` `rowSize`.

## 6. Stores, Motion, Sync, and Compiler Flags

- **Stores vs flat signals:** Use `Flux.store` + `Flux.Store.reconcile(proxy, snap, "id")` for nested snapshots and structured records so unchanged leaf fields stay silent. For hot 60 Hz scalars (timers, camera/pointer offsets, spring drivers), use `createSignal` or `signal` to skip proxy metatable indirection.
- **Drive multi-property animations from one motion:** Instead of creating 4 parallel `spring`s per button (background, border, scale, text), animate **one** `0..1` `Flux.spring` (or `Flux.tween`) and derive properties with `Bind.toFn` or `Color.mix`. Hoist static `TweenInfo`/`TweenConfig` tables to module scope, keep `Flux.Flags.reducedMotion = true`, and always create bound motions inside `Flux.scope`/`mount` or attach `Flux.clean(motion)`.
- **Keep `Flux.Sync` lean on the wire:** Split high-frequency values into separate `:unreliable(true)` signals well below the ~900-byte MTU, keep large rarely-changing tables in separate reliable signals, and never put server-only state in `Flux.Sync`.
- **Compiler header:** Start Flux modules with `--!strict` and `--!optimize 2`, and use `const` for immutable bindings (Roblox Studio ≥ 713 / Luau ≥ 0.713) so Luau inlines constants and generates tighter bytecode.
