---
title: Getting Started
description: Install Flux and build your first reactive Roblox UI.
outline: deep
sidebar_position: 2
---

# Getting Started

Install Flux and build your first reactive UI component in Roblox.

> [!IMPORTANT] Requirements (0.6.0+)
> Flux `0.6.0+` requires **Roblox Studio ≥ 713 / Luau ≥ 0.713** with the **New Type Solver** (`LuauSolverV2`) enabled. For external editors, use `luau-lsp` (new solver enabled) and **StyLua ≥ 2.6** (`const` declarations).

## Installation

### Wally (Recommended)

Add Flux to `[dependencies]` in `wally.toml` and run `wally install`:

```toml
[dependencies]
Flux = "kohltastrophe/flux@0.6.0"
```

Flux installs as a `shared` dependency in `Packages`, available to both client and server scripts.

### pesde (Roblox)

pesde Roblox projects can install the Wally package directly:

```sh
pesde add wally#kohltastrophe/flux
```

### GitHub Releases (`.rbxm`)

1. Download the latest `Flux.rbxm` from **[GitHub Releases](https://github.com/kohltastrophe/flux/releases)**.
2. Drag `Flux.rbxm` into Roblox Studio and place the `Flux` module inside [`ReplicatedStorage`](https://create.roblox.com/docs/reference/engine/classes/ReplicatedStorage).

### File Sync (Rojo)

Copy or submodule the repository's `src/` directory into your Rojo tree and `require` it directly.

## Your First App

Create a [`LocalScript`](https://create.roblox.com/docs/reference/engine/classes/LocalScript) in [`StarterPlayerScripts`](https://create.roblox.com/docs/reference/engine/classes/StarterPlayerScripts):

```luau
--!strict
const Players = game:GetService("Players")
const ReplicatedStorage = game:GetService("ReplicatedStorage")

const Flux = require(ReplicatedStorage.Flux)
const new = Flux.new

const function CounterApp()
	const count = Flux.signal(0)

	return new "ScreenGui" {
		Name = "FluxCounterApp",
		ResetOnSpawn = false,
		Parent = Players.LocalPlayer:WaitForChild("PlayerGui"),

		new "TextButton" {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromOffset(250, 80),
			BackgroundColor3 = Color3.fromRGB(30, 30, 35),
			TextColor3 = Color3.fromRGB(255, 255, 255),
			TextSize = 24,

			Text = function()
				return `Clicks: {count()}`
			end,

			Activated = function()
				count(count() + 1)
			end,
		},
	}
end

CounterApp()
```

Press **Play** (`F5`). Clicking the button increments the counter, updating only the button's `Text` property on the next frame.

### How It Works

1. **`Flux.signal(0)`** creates a typed reactive signal (`State<number>`) holding `0`.
2. **`count()`** reads the current value and subscribes the `Text` binding. Calling **`count(count() + 1)`** writes a new value.
3. **`Text = function() ... end`** binds a getter to `Text`. It sets `"Clicks: 0"` immediately when created, then batches future updates once per frame (`PreRender`).
4. **`Activated = function() ... end`** connects the callback to `TextButton.Activated`.

You can also create a strictly typed read-only node (`Node<T>`) with `Flux(value)`, `Flux(fn)`, `Flux(inst, prop)`, or `Flux(signal)` (use `Flux.signal` for writable signals under `--!strict`). Reactive nodes support arithmetic and string interpolation directly.

```luau
const count = Flux.signal(0)
-- Inside TextButton:
Text = function() return `Clicks: {count()}` end,
Activated = function() count(count() + 1) end,
```

See [Signals](/guide/concepts/signals) for when to use writable `Flux.signal` (`Signal<number>`) versus read-only `Flux(value)` (`Node<number>`).

## Coming from 0.5 {#coming-from-0-5}

Flux `0.6.0` hardens core reactivity, replication security, and companion packages:

| `0.5.x` | `0.6.0` | Notes |
| :--- | :--- | :--- |
| `Flux.Interact` (`hover`, `press`, `selected`, `focused`, `pointIn`, `sunk`, `covered`) & `Flux.HoverOptions` | [`FluxPrimitives`](/guide/packages/primitives) | Interaction tracking and hit-testing moved out of core into `kohltastrophe/flux-primitives`. |
| `Flux(value)` typed as `State<any>` | Read-only `Node<T>` | Under `--!strict`, `Flux(value)` returns a strictly typed read-only `Node<T>` instead of `State<any>`; use [`Flux.signal(initial)`](/guide/concepts/signals#creating-a-signal) for writable signals. |
| `Flux.untrack()` / `Flux.retrack()` | [`Flux.untrack(fn)`](/guide/concepts/tracking) | `Flux.untrack` takes a callback; fence spawned threads with `Flux.untrack(function() task.spawn(...) end)`. |
| `Flux.Sync` implicit global writes, `Flux.Sync.Key`, `(player, value: T)` | Explicit `scope`, `Flux.Sync(key)` / `Flux.Sync.get(key)`, `(player, value: unknown)` | Validated client writes default to per-player (`:of(player)`); opt into shared writes with `:validate(fn, "global")` or the 4th arg on `Flux.Sync(...)`. `Flux.Sync` is frozen and no longer auto-mints on `__index`. |
| `Flux.merge(...)` | Frozen shallow snapshot | Returns a frozen shallow table snapshot left-to-right for flat prop records instead of a live forwarding proxy. |
| `Flux.Flags.defaults` only | `Flux.Flags.defaults`, `Flux.Flags.reducedMotion` | `Flags.reducedMotion = true` auto-snaps `spring`/`tween` when `Responsive.reducedMotion()` is `true` (opt out per spring via the 5th `reducedMotion = false` arg or per tween via `TweenConfig.reducedMotion = false`). |
| `Flux.listen` unowned / `Flux.here()` at root | Scope-owned `listen` / owner-guarded `here()` | `Flux.listen` auto-cleans inside `Flux.scope`; `Flux.here()` errors outside an owner; root-created nodes isolate from outer `Context:provide`. |
| Companion `.destroy()` / `CoreGui.hide({ resetButton = false })` / `Virtualizer.size(fn)` / yielding `InstanceTree.search` | `:Destroy()` (`Cleanable`), `resetButton = true` = hide, `Virtualizer.rowSize`, sync `search` + `searchAsync` | All companion handles + `Clock.slot()` standardize on `:Destroy()`; `Testing` is removed from `FluxPrimitives`'s public barrel. |

`Flux.scope` now uses the narrower [`Flux.Scope`](/guide/concepts/scopes) type (`{ Destroy, onDestroy }`, still satisfied by `Node<unknown>`), `Flux.presence` appends a narrowed 3rd `value()` getter, and `forKey`/`forValue`/`forIndex` only auto-dispose returned `Instance`s. New helpers include [`Flux.Signal<T>`](/guide/concepts/signals), [`Flux.isTracking()`](/guide/concepts/tracking), [`Flux.collection`](/guide/concepts/signals#tracking-live-collections-flux-collection), [`Flux.shadow`](/guide/utilities/layout#shadow), [`Flux.here()`](/guide/concepts/scopes#capturing-the-active-scope), [`Flux.Clock.slot()`](/guide/tips/testing#virtual-time-with-flux-clock), [`Flux.splitOwn`](/guide/concepts/components#splitting-props-with-flux-split), [`Flux.takeChildren`](/guide/concepts/components#accepting-children), and [`Flux.Compat`](/guide/tips/testing#full-engine-tests-in-ci).

## Coming from 0.3.0 / 0.4.0 {#coming-from-0-3-0}

If upgrading from `0.3.0` or `0.4.0`, apply the `0.5.x -> 0.6.0` changes above plus:

- **Directive helpers under `--!strict`:** Replace `__ATTR` / `_attr_*` with `Flux.attr`, `__TAG` / `_tag_*` with `Flux.tag`, `__EVENT` / `_Prop` / `__attr_*` / `__tag_*` with `Flux.changed` / `Flux.changed.attr` / `Flux.changed.tag`, `__REF` with `Flux.ref`, and `__CLEAN` with `Flux.clean`. Replace `Flux.property(inst, "$Attr")` / `"#Tag"` with `Flux.attr(inst, "Attr")` / `Flux.tag(inst, "Tag")`.
- **Component prop schemas:** Replace manual key arrays with `Flux.own(...)` + `Flux.prop(default?)`, `Flux.Props<"Class", typeof(OWN)>`, `Flux.split` / `Flux.splitOwn`, and `Flux.takeChildren`.
- **Root mounting, portals & keyed lists:** Adopt `Flux.mount(fn, target)`, `Flux.portal(target, children)`, and `Flux.forKey(list, keyOf, mapFn, emptyFallback?)` (all list mappers accept an empty `fallback`).
- **Defaults & motion:** `AutoButtonColor = false` is now in `Flux.Defaults`; `Flux.computed` passes `(prev)` and `Flux.safe` passes `(err, reset)`; reverse tween legs now mirror Roblox `TweenService` (`ease(1 - alpha)`).

## Coming from 0.2.0 {#coming-from-0-2-0}

If you're upgrading an existing project from `0.2.0` to `0.6.0`, update these renamed or replaced APIs:

| `0.2.0` | `0.6.0` | Notes |
| :--- | :--- | :--- |
| `_ATTR`, `_TAG`, `_EVENT`, `_REF`, `_CLEAN` | [`Flux.attr`](/guide/roblox/creation#attributes-flux-attr), [`Flux.tag`](/guide/roblox/creation#tags-flux-tag), [`Flux.changed`](/guide/roblox/creation#change-listeners-flux-changed), [`Flux.ref`](/guide/roblox/creation#references-flux-ref), [`Flux.clean`](/guide/roblox/creation#cleanup-flux-clean) | Directive helpers live at numeric slots in `Flux.new` / `Flux.edit` tables. `Flux.changed` (`.attr`, `.tag`) only accepts change callbacks; connect `RBXScriptSignal`s at the top level. |
| `Flux.event`, `Flux.onDestroy` | `Flux.changed`, `Flux.clean` | `Flux.attr`, `Flux.tag`, `Flux.changed`, `Flux.ref`, and `Flux.clean` replace legacy table directives and prefix keys (`_Prop`, `_attr_*`, `_tag_*`, `__*`). |
| `Flux.Bind.from(node, inst, prop)` / `_EVENT = { Prop = node }` | [`Flux.property(inst, prop)`](/guide/concepts/signals#binding-from-an-instance-property), `Flux.attr(inst, name)`, `Flux.tag(inst, tag)`, [`Flux.model(node)`](/guide/roblox/creation#flux-model-two-way-binding-in-one-key) | `Flux.property` (or `Flux(inst, prop)`) reads properties, `Flux.attr(inst, name)` reads attributes, and `Flux.tag(inst, tag)` reads tags. `Flux.listen(node, fn)` still subscribes to a node, firing only on updates after subscribing. |
| `Flux(fn, true)` | [`Flux.effect(fn)`](/guide/concepts/effects) | `Flux()` only constructs signals (`Flux(v)`), computeds (`Flux(fn)`), property nodes (`Flux(inst, key)`), and event signal nodes (`Flux(signal, initial?)`, bridging `RBXScriptSignal` and custom `:Connect()` / `:connect()` signals). |
| `Flux.wrap(tbl)` | [`Flux.store(tbl)`](/guide/concepts/stores) | `Wrap` was removed; use `Flux.store` for deep reactive table proxies (and [`Flux.split`](/guide/concepts/components#splitting-props-with-flux-split) to partition component props). |
| `ctx()` / `ctx(value, fn)` | [`ctx:get()` / `ctx:provide(value, fn)`](/guide/concepts/context) | `Context` is a frozen table with `:get()` and `:provide()` methods instead of `__call`. |
| `Flux.default` | [`Flux.otherwise`](/guide/concepts/conditionals#switching-between-many-branches) | Catch-all branch key in `Flux.switch`. |
| `Flux.catch(fn, handler)` | `pcall` / `xpcall` | Synchronous `Flux.catch` was removed (wrap imperative calls in [`Flux.untrack`](/guide/concepts/tracking) when needed). [`Flux.safe(tryFn, fallback, equals?)`](/guide/tips/errors) remains for reactive Computed error boundaries. |
| `Flux.clean(item)` | [`Flux.dispose(item)`](/guide/concepts/scopes) | Tears down a single `Cleanable` (pass an array `{ a, b }` for multiple items, or use `Flux.cleanup(item)` to attach to the active owner). |
| `Flux.Store.destroy(proxy)`, `selector:destroy()` | `Flux.Store.Destroy(proxy)`, `selector:Destroy()` | Teardown methods now use PascalCase `:Destroy()`. |
| `Flux.sizeConstraint(min?, max?)` | [`Flux.sizeConstraint({ min, max, ... })`](/guide/utilities/layout#sizeconstraint) | Takes a configuration table instead of two positional `Vector2` arguments. |
| `Flux.viewport`, `Flux.scale`, `Flux.breakpoint`, `Flux.safeArea` | [`Flux.Responsive.*`](/guide/utilities/responsive) | `viewport`, `scale`, and `breakpoint` moved onto `Flux.Responsive` (`scaleFor` -> `scaleOf`, `breakpointFor` -> `breakpointOf`); top-level `Flux.scale(scale?)` now creates a `UIScale` instance. `safeArea` was removed in favor of Roblox `ScreenGui.ScreenInsets`. |
| `Flux.Color.darken`, `desaturate`, `fromTemperature`, `Oklab.fromHCL` / `toHCL` | [`Flux.Color.lighten(c, -amount)`](/guide/motion/color), `saturate(c, -amount)` | Pass negative amounts to `lighten` and `saturate`; `fromTemperature` and `Oklab` HCL helpers were removed (`readable` and `rotateHue` are unchanged). |
| `Flux.strict`, `Flux.Bind.*`, `Flux.Graph.*`, `Flux.Layout.*` | Flat `Flux.*` exports | `Flux.strict` and the `Bind`, `Graph`, and `Layout` sub-namespaces were removed; their members live directly on `Flux`. |

## Next Steps

- **[Signals](/guide/concepts/signals):** Hold and update reactive state.
- **[Computeds](/guide/concepts/computeds):** Derive and cache values from other state.
- **[Effects](/guide/concepts/effects):** Run side effects on frame flushes.
- **[Scopes](/guide/concepts/scopes):** Group instances and reactions under a single `:Destroy()`.
- **[Components](/guide/concepts/components):** Build reusable UI functions and split props with `Flux.split`.
- **[Creation](/guide/roblox/creation):** Explore `Flux.new`, two-way `Flux.model` bindings, and directives.
