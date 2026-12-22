---
name: flux
description: "Flux 0.6.0+ declarative UI, high-performance reactivity, replication, FluxPrimitives, and FluxInspect for Roblox/Luau. Activate on /flux or when writing, optimizing, reviewing, debugging, migrating (0.2-0.5 to 0.6.x), or testing Luau UI with Flux (signal, computed, effect, createSignal, createMemo, createEffect, getter, setter, store, Sync, scope, new, edit, mount, portal, attr/tag/changed/ref/clean, own/prop/splitOwn, show/switch/presence, forKey/selector, spring/tween, Responsive, Clock, FluxPrimitives, FluxInspect). Not for FLUX image models, InfluxDB, Redux, Fusion, Vide, or React-Lua."
license: MIT
metadata:
  version: "0.6.0"
  tags:
    - roblox
    - luau
    - flux
    - reactive-ui
---

# Flux (`0.6.0+`)

Fine-grained `--!strict` reactive UI and state replication for Roblox/Luau. Components run **once**; dormant `computed`s hold zero subscriptions and stabilize by height before frame-batched `effect`s, UI flush (`PreRender`/`Heartbeat`), and `Flux.Sync`.

## Default Style (`--!strict` + `--!optimize 2`)

```luau
--!strict
--!optimize 2
const Flux = require(ReplicatedStorage.Flux)

const OWN = Flux.own({
	label = Flux.prop() :: Flux.Reactive<string>,
	count = Flux.prop() :: Flux.Signal<number>,
	radius = Flux.prop(8),
})
export type Props = Flux.Props<"TextButton", typeof(OWN)>

const function Counter(props: Props): TextButton
	const own, rest = Flux.splitOwn(props, OWN)
	return Flux.new "TextButton" {
		{
			Flux.attr("Kind", "Counter"),
			Flux.tag("Active", function() return own.count() > 0 end),
			Text = function() return `{Flux.read(own.label)}: {own.count()}` end,
			Activated = function() own.count:update(function(n: number) return n + 1 end) end,
			Flux.corner(own.radius),
		} :: Flux.Props<"TextButton">,
		rest,
	}
end

const unmount = Flux.mount(function()
	return Counter({ label = "Clicks", count = Flux.signal(0) })
end, playerGui)
```

## Fastest Flux Rules

- **Bind `Node` directly; inline 1-to-1 getters; hoist 1-to-many:** Pass `Text = label` (never `function() return label() end`) so `Bind.to` shares **1 fanout effect** across N instances. Inline single-use getters (`Bind.toFn`, zero `Computed` wrapper); hoist 2+ readers into one `Flux.computed`.
- **Zero-wrapper hot paths:** Use `createSignal`/`createMemo`/`createEffect` (`getter`/`setter`) for private hot state and math (`@native`, no wrapper/`__call`, `set(nil)` writes directly; peek via `Flux.raw(get)`; call `createEffect` inside a scope). Keep `signal`/`computed` (`Node`) for public APIs, `model`, `listen`, `Sync`, and N-way UI fanout.
- **Zero-churn components & tags:** Hoist `Flux.own(...)` and static `TweenConfig` to module scope; use `Flux.splitOwn`; forward `rest` in one pass (`{ { ... } :: Flux.Props<"Class">, rest }`, or `{ ..., rest }` when component keys win); use `Flux.tag("Active", boolNodeOrFn)` over boolean `Flux.pick`.
- **Graph & list speed:** Keep read order consistent, cache `const v = sig()` locally, pass `equals` on table computeds, capture invariant `const id = row:peek().id` in `forKey` (`row: Flux.Node<Row>`) with `O(1)` `Flux.selector(selectedId)`, and use `FluxPrimitives.Virtualizer.mount` (`size`) past ~50–100 rows.

## `--!strict` Rules (Studio ≥ 713 / Luau ≥ 0.713 / New Solver)

- **Directives, refs & models:** Place `Flux.attr`, `Flux.tag`, `Flux.changed` (`.attr`/`.tag`), `Flux.ref`, and `Flux.clean` at numeric slots (legacy `__*` and `_Prop`/`_attr_*`/`_tag_*` keys removed); annotate `Flux.signal(nil :: TextBox?)` for refs, use `Flux.PropValue<T>`, and annotate `node:update(function(n: T) ... end)`.
- **Scopes & handles:** `scope(fn)` returns `Scope` or `(Scope, T)`; `here()` requires an owner; `listen` auto-cleans; `Clock.slot()` uses `.` (`.delay`, `.defer`, `.cancel`, `.active`) + `:Destroy()`.
- **`selector`, `switch`, `computed` & `effect`:** Leave `selector(source)` unannotated to infer `K` (or `: Flux.Selector<K>`). `switch` unions mixed branch classes and `[Flux.otherwise]` drops `?`; `computed` types `(prev: NoInfer<T>?) -> T`; `effect` returns `Node<nil>` (register teardown via `Flux.cleanup(fn)`, never return a cleanup function).

## Top Traps & Audit

- **Reads, strings & `untrack`:** Write `node() == 5`, `node() > 3`, `function() return \`{node()}\` end`; `node(nil)` reads (`node:set(nil)` / `node(nil, true)` writes); fence untracked work in `Flux.untrack(fn, ...)`.
- **Stores, booleans & descriptors:** Mutate/iterate stores via `Flux.Store.*` and generalized `for` (never `table.*`/`pairs`/`ipairs`); use `Flux.fallback(val, true)` over `val or true`; pass array `Flux.on({ a, b }, fn)` to `effect`/`computed`; return/embed `Flux.portal(...)`.
- **Motion & Sync:** Bound `spring`/`tween` outlives `Destroying` (use `scope`/`mount` or `Flux.clean(motion)`). Never yield in `computed`/`effect`/`Sync` validators (`value: unknown`; writes default `"player"`, `"global"` via `SyncWriteScope`); use `Sync(key)` / `Sync.get(key)`.
- **Audit:** Run `python3 scripts/audit_flux.py <path> [--json]` ([audit_flux.py](scripts/audit_flux.py), `F001`–`F025`).

## References

| Domain | Reference |
|---|---|
| `Bind.to` vs `Bind.toFn`, `createSignal`/`createMemo`, graph fast paths, single-pass props, list/motion/Sync tuning | [performance-and-architecture.md](references/performance-and-architecture.md) |
| `signal`, `computed`, `effect`, `on`, `listen`, `fromSignal`, `collection`, `scope`, `here`, `store`, `context`, `async`, `safe` | [reactivity-and-state.md](references/reactivity-and-state.md) |
| `Sync`, `SyncSignal`, `SyncValidator`, `:of`, `:clear`, `:validate`, `:unreliable` | [sync-and-networking.md](references/sync-and-networking.md) |
| `new`, `edit`, `mount`, `portal`, `attr`/`tag`/`changed`/`ref`/`clean`, `own`/`prop`/`split`/`splitOwn`/`takeChildren`/`merge`, `model`, `property`, `Find`, `Defaults` | [instances-and-components.md](references/instances-and-components.md) |
| `show`, `showKeyed`, `switch`/`otherwise`, `presence`, `pick`, `fallback`, `forKey`/`forValue`/`forIndex`, `selector` | [control-flow-and-lists.md](references/control-flow-and-lists.md) |
| `spring`, `tween`, `TweenConfig`, `Motion.step`, `Color`, layout (`scale`, `flex`, `shadow`, ...), `Responsive` | [motion-layout-and-ui.md](references/motion-layout-and-ui.md) |
| `FluxPrimitives` (`Pressable`, `Interact`, `Focus`, `LayerHost`, `Virtualizer`, `Popper`, `WindowManager`, `Hotkeys`, `CoreGui`, `Controllable`) & `FluxInspect` (`InstanceTree`, `ValueTypes`) | [packages.md](references/packages.md) |
| `Clock` (`slot`), `Compat` (`Datatypes`), `flush`, headless vs Studio tiers, traps & setup | [testing-and-traps.md](references/testing-and-traps.md) |
| Upgrading `0.5.x`, `0.3.0`/`0.4.0`, and `0.2.0` -> `0.6.0` | [migration.md](references/migration.md) |
