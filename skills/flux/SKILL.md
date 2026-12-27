---
name: flux
description: "Flux 0.7.0+ declarative UI, high-performance reactivity, replication, FluxPrimitives, and FluxInspect for Roblox/Luau. Activate on /flux or when writing, optimizing, reviewing, debugging, migrating (0.2-0.6), or testing Luau UI with Flux (signal, computed, effect, batch, createSignal, createMemo, createEffect, store, Sync, scope, new, edit, template, mount, portal, attr/tag/changed/ref/clean, own/prop/splitOwn, show/switch/presence, forKey/selector, spring/tween, Responsive, Clock, FluxPrimitives, FluxInspect). Not for FLUX image models, InfluxDB, Redux, Fusion, Vide, or React-Lua."
license: MIT
metadata:
  version: "0.7.0"
  tags:
    - roblox
    - luau
    - flux
    - reactive-ui
---

# Flux (`0.7.0+`)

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

- **Direct `Node`, inline 1-to-1, hoist 1-to-many:** Pass `Text = label` (not `function() return label() end`) so the property subscribes with no effect of its own. Inline 1-to-1 getters (`Bind.toFn`); hoist 2+ readers to `Flux.computed`.
- **UI values & templates:** Use `Flux.signal`/`computed`/`effect` for UI (binding a node beats binding a getter). For large lists, build rows with `Flux.template(function(props: RowProps) return Flux.new "TextLabel" { Text = props.text } end)`: the builder runs once, so place props directly and never read, call, or combine them inside. Keep `createSignal`/`createMemo`/`createEffect` for large non-UI graphs. Group writes with `Flux.batch`.
- **Zero-churn components:** Hoist `Flux.own`/`TweenConfig`; use `Flux.splitOwn`; forward `rest` in one pass (`{ { ... } :: Flux.Props<"Class">, rest }` / `{ ..., rest }`); prefer `Flux.tag("Active", cond)` over boolean `Flux.pick`.
- **Graph & lists:** Keep read order consistent, cache `const v = sig()`, pass `equals` on table computeds, capture `const id = Flux.raw(row).id` in `forKey` with `O(1)` `Flux.selector`, virtualize lists far longer than the screen (`FluxPrimitives.Virtualizer.mount`).

## `--!strict` Rules (Studio ≥ 713 / Luau ≥ 0.713 / New Solver)

- Put `Flux.attr`, `Flux.tag`, `Flux.changed` (`.attr`/`.tag`), `Flux.ref`, `Flux.clean` at numeric slots. Type maps `Flux.Listeners<"Frame">`, refs `Flux.State<Frame?>`, model props `Flux.PropValue<T>`. Match full property types (`Instance?` for `Parent`). Annotate `for*`/`listen`/`on` callback params.
- `scope(fn)` returns `Scope` or `(Scope, ...)`. `getOwner()` captures context; `here()` needs an owner (runner may return nil). `listen` auto-cleans. `Clock.slot()` uses colon methods `:delay`, `:defer`, `:cancel`, `:active`, `:Destroy`.
- **`selector`, `switch`, `computed` & `effect`:** 1-arg `selector(source)` infers `Selector<Unwrap<S>>`; 2-arg `equals` infers `K`. `switch` unions branch classes and `[Flux.otherwise]` drops `?`; `computed` types `(prev: NoInfer<T>?) -> T`; `effect` returns `Node<nil>` (use `Flux.cleanup(fn)`, never return a cleanup fn).

## Top Traps & Audit

- Read `s()`; colon-write `s:set(v)` (even nil) or `s:update(fn)`; compare `s() == 5`, `s() > 3`. Skip tracking via `Flux.untrack(fn, ...)`. Dynamic keys: `Flux.property(inst, key)`.
- **Stores:** Use `Flux.Store.*` + generalized `for` (never `table.*`, `pairs`, `ipairs`). Missing keys track lazily; `reconcile` keeps moved rows. Use `Flux.fallback(val, true)`, pass `Flux.on({ a, b }, fn)` to `effect`/`computed`, embed `Flux.portal(...)`.
- **Motion & Sync:** Bound `spring`/`tween` outlives `Destroying` (use `scope`/`mount` or `Flux.clean(motion)`). Never yield in `computed`/`effect` (errors at that line; use `Flux.listen`) or `Sync` validators (`value: unknown`; writes default `"player"`, `"global"` via `SyncWriteScope`); `Sync(key)` / `Sync.get(key)` are read-only.
- **Audit:** Run `python3 scripts/audit_flux.py <path> [--json]` ([audit_flux.py](scripts/audit_flux.py), `F001`-`F027`).

## References

| Domain | Reference |
|---|---|
| `Bind.to` vs `Bind.toFn`, `createSignal`/`createMemo`, graph fast paths, single-pass props, list/motion/Sync tuning | [performance-and-architecture.md](references/performance-and-architecture.md) |
| `signal`, `computed`, `effect`, `batch`, `on`, `listen`, `fromSignal`, `collection`, `scope`, `here`, `store`, `context`, `async`, `safe` | [reactivity-and-state.md](references/reactivity-and-state.md) |
| `Sync`, `SyncSignal`, `SyncValidator`, `:of`, `:clear`, `:validate`, `:unreliable` | [sync-and-networking.md](references/sync-and-networking.md) |
| `new`, `edit`, `template`, `mount`, `portal`, `attr`/`tag`/`changed`/`ref`/`clean`, `own`/`prop`/`split`/`splitOwn`/`takeChildren`/`merge`, `model`, `property`, `Find`, `Defaults` | [instances-and-components.md](references/instances-and-components.md) |
| `show`, `showKeyed`, `switch`/`otherwise`, `presence`, `pick`, `fallback`, `forKey`/`forValue`/`forIndex`, `selector` | [control-flow-and-lists.md](references/control-flow-and-lists.md) |
| `spring`, `tween`, `TweenConfig`, `Motion.step`, `Color`, layout (`scale`, `flex`, `shadow`, ...), `Responsive` | [motion-layout-and-ui.md](references/motion-layout-and-ui.md) |
| `FluxPrimitives` (`Pressable`, `Interact`, `Focus`, `LayerHost` frames, `Virtualizer`, `Popper`, `WindowManager`, `Hotkeys`, `CoreGui`, `Controllable` models) & `FluxInspect` (`InstanceTree`, `ValueTypes`) | [packages.md](references/packages.md) |
| `Clock` (`slot`), `Compat` (`Datatypes`), `flush`, headless vs Studio tiers, traps & setup | [testing-and-traps.md](references/testing-and-traps.md) |
| Upgrading `0.6.0`, `0.5.x`, `0.3.0`/`0.4.0`, `0.2.0` -> `0.7.0` | [migration.md](references/migration.md) |
