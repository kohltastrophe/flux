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
Flux = "kohltastrophe/flux@0.7.0"
```

Flux installs as a `shared` dependency in `Packages`, available to both client and server scripts. Map that folder into `ReplicatedStorage` in your Rojo project (`"Packages": { "$path": "Packages" }`), then use `require(ReplicatedStorage.Packages.Flux)`. The examples in these docs use `ReplicatedStorage.Flux`, the path you get from the `.rbxm` install.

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
				count:set(count() + 1)
			end,
		},
	}
end

CounterApp()
```

Press **Play** (`F5`). Clicking the button increments the counter and updates only the button's `Text` property on the next frame.

### How It Works

1. **`Flux.signal(0)`** creates a typed reactive signal (`Signal<number>`) holding `0`.
2. **`count()`** reads the current value and subscribes the `Text` binding. Calling **`count:set(count() + 1)`** writes a new value.
3. **`Text = function() ... end`** binds a getter to `Text`. It sets `"Clicks: 0"` immediately when created, then batches future updates once per frame (`PreRender`).
4. **`Activated = function() ... end`** connects the callback to `TextButton.Activated`.

You can also use the terse `Flux(...)` shorthand: `Flux(value)` creates a writable `Signal<T>`, while `Flux(fn)`, `Flux(inst, prop)`, and `Flux(signal)` create read-only `Node<T>` derivations. Reactive nodes support arithmetic and string interpolation directly.

```luau
const count = Flux(0)
Flux.new "TextButton" {
	Text = function() return `Clicks: {count}` end,
	Activated = function() count:set(count + 1) end,
}
```

See [Signals](/guide/concepts/signals) for more on `Flux.signal` and the `Flux(value)` shorthand.

## Next Steps

- [Signals](/guide/concepts/signals): Hold and update reactive state.
- [Computeds](/guide/concepts/computeds): Derive and cache values from other state.
- [Effects](/guide/concepts/effects): Run side effects on frame flushes.
- [Scopes](/guide/concepts/scopes): Group instances and reactions under a single `:Destroy()`.
- [Components](/guide/concepts/components): Build reusable UI functions and split props with `Flux.split`.
- [Creation](/guide/roblox/creation): Explore `Flux.new`, two-way `Flux.model` bindings, and directives.

## Upgrading from 0.6.0 to 0.7.0 {#upgrading-from-0-6-0}

Flux `0.7.0` replaces magic property keys with array-slot directives, standardizes handle/cleanup semantics, consolidates `FluxPrimitives` modules, and tightens `--!strict` types across core and companion packages:

| `0.6.0` | `0.7.0` | Notes |
| :--- | :--- | :--- |
| `s(v)`, `s(v, true)` | `s:set(v)`, `s:set(v, true)` | Signals, motions, and synced signals accept only zero-argument reads. Use `s:set(nil)` to clear nullable state and `s:update(fn)` for functional writes. Read-only nodes (`property`, `attr`, `tag`, `fromSignal`, `collection`, `show`, `switch`, `presence`) reject writes at runtime; `Flux.model` and `Flux.ref` also reject read-only nodes. |
| `s(nil)` to read | `s()` | Passing any argument now raises an error. |
| `Flux.cleanup` FIFO order | **LIFO (reverse registration) order** | Cleanups inside `effect`, `computed`, and `scope` now tear down in reverse registration order before re-runs and on disposal. |
| `slot.defer` / `.delay` / `.cancel` / `.active` | `slot:defer` / `:delay` / `:cancel` / `:active` / `:Destroy` | All `Flux.Clock.slot()` methods now use colon syntax. Dot calls to `defer` and `delay` throw. |
| `Flux.attr(inst, name)` as `Node<any>` | `Node<unknown>` | Narrow the attribute value before use. `Flux.property(inst, dynamicString)` also returns `Node<unknown>`. |
| 1-arg `Flux.Sync(key)` server broadcast / writes via `Flux.Sync(key)` or `Flux.Sync.get(key)` | Export the typed handle from `Flux.Sync(key, initial)` | Dynamic lookups return separate read-only views (only `get` returns `nil` for a missing key). On the server, 1-arg `Flux.Sync(key)` defers wire ID assignment until declared with `Flux.Sync(key, initial)` so it does not broadcast phantom `nil` keys. `:unreliable()` applies to server-to-client pushes only. |
| Broad generated instance props/events | `Security=None` & `Capabilities` filtered | `src/Type/Instances.luau` now filters generated properties and events to scriptable engine APIs. |
| `Flux.getter(s)`, `Flux.setter(s)` | `Flux.createSignal` / `Flux.createMemo` or `s()` / `s:set(v)` | Removed from core `Flux`. Use `createSignal` for getter/setter tuples or call `s()` and `s:set(v)` directly. |
| `Namespace`, `Flux.SyncNamespace` | `typeof(module)`, `typeof(Flux.Sync)` | Applies to core and both companion packages. |
| `Component`, `Partial`, `DefaultProp` type aliases | Infer from usage or declare the shape locally | `Flux.Here`, `Flux.Otherwise`, and canonical `Flux.Signal<T>` (`State<T>` alias) remain exported; added branded handles (`Flux.Owner`) and `Flux.PortalChild`. |
| `FluxPrimitives.Node`, `Reactive`, `State`, `Signal`, `Portal` | Use the corresponding types from `Flux` | The package still exports `Flux`. |
| `__ATTR`, `_attr_*` | [`Flux.attr`](/guide/roblox/creation#attributes-flux-attr) | Place `Flux.attr(name, value)` or `Flux.attr { K = value }` at a numeric slot in `Flux.new` / `Flux.edit`. |
| `__TAG`, `_tag_*` | [`Flux.tag`](/guide/roblox/creation#tags-flux-tag) | Place `Flux.tag(name)`, `Flux.tag(name, cond)`, or `Flux.tag { T = cond }` at a numeric slot. |
| `__EVENT`, `_Prop`, `__attr_*`, `__tag_*` | [`Flux.changed`](/guide/roblox/creation#change-listeners-flux-changed) | Use `Flux.changed(prop, fn)`, `Flux.changed.attr(name, fn)`, and `Flux.changed.tag(tag, fn)` at numeric slots. |
| `__REF`, `__CLEAN` | [`Flux.ref`](/guide/roblox/creation#references-flux-ref), [`Flux.clean`](/guide/roblox/creation#cleanup-flux-clean) | Place `Flux.ref(target)` and variadic `Flux.clean(...cleanables)` at numeric slots. |
| `Flux.property(inst, "$Attr")` / `"_attr_Attr"` / `"#Tag"` / `"_tag_Tag"` | `Flux.attr(inst, "Attr")`, `Flux.tag(inst, "Tag")` | `Flux.property` and `Flux(inst, prop)` now accept plain property names only. |
| `FluxPrimitives.{FocusScope, FocusWithin, RovingFocus}` | `FluxPrimitives.Focus.{scope, within, roving}` | Consolidated into `Focus` (`FocusScope`, `FocusWithin`, and `RovingFocus` type aliases remain exported). |
| Dynamic `Controllable.field` keys | `Controllable.value` | `field` checks literal keys against their props, defaults, and callbacks. `Controllable.open` accepts `Flux.Model<boolean>` and `Flux.Model<boolean?>` (writing booleans only). |
| Mutating `binding.combos` | Rebind the shortcut | `Hotkeys.bind` freezes combos and nested `held` arrays. |
| `FluxPrimitives.Secondary` | `FluxPrimitives.Pressable.secondary` | Folded into `Pressable` (`SecondaryOptions` type remains exported). |
| `FluxPrimitives.{Draft, ValueList}` | `FluxPrimitives.Controllable.{draft, list}` | `Draft` and `DraftOptions` remain exported; `ValueListValue` / `ValueListOptions` are now `ListValue` / `ListOptions`. |
| `FluxPrimitives.{DateMath, Format, FrameBudget, Fuzzy, UserLookup, Variants}` | Removed | Non-UI utility modules and their exported types were removed from `FluxPrimitives`. |
| `LayerHost.{provideDisplay, currentDisplay, currentDisplaySource}` / `LayerDisplayOverride` | Internal `Testing.*` | Display overrides moved internal; `LayerHost.fullscreenBounds` (`LayerFullscreenBounds`) was added. |
| `FluxPrimitives.DragAxis` / `Drag.{Axis, FollowOptions}` | `FluxPrimitives.PointerAxis` / `PointerFollowOptions` | Consolidated onto `Pointer.Axis` / `Pointer.FollowOptions`. Removed `Interact.Services` and `HoverServices`. |
| `FluxPrimitives.HotkeysOptions` | `FluxPrimitives.HotkeyOptions` | Singularized to match `Hotkey`, `HotkeyCombo`, and `HotkeyEntry`. |

Additional `0.7.0` changes and `--!strict` type tightenings:

- **Core behavior, scopes & UI:** `Flux.scope(fn)` forwards multi-returns `(scope, ...)`. Use `Flux(instance, "Name")` for a known property and `Flux.property(instance, key)` for a dynamic string; use `Flux.signal(instance)` to hold the instance itself. Check results from the runner returned by `Flux.here()` (a disposed scope skips the callback and returns `nil`; strict Luau makes the first four results optional and types later results as `unknown`). Give two-way `Flux.model` bindings the full property type (`Instance?` for `Parent`). `Flux.Store.reconcile` splits shared rows when incoming values differ, even if a snapshot reuses live rows. The callback of `Flux.scope`, `Flux.mount`, `Flux.withOwner`, or the `Flux.here()` runner now throws if it yields, so load data before entering the scope. Those callbacks also nest only about 190 levels deep. `Flux.store` throws on a frozen root table. Automatic sequential `LayoutOrder` now applies only when the parent has a `UILayout` (or via `Flux.takeChildren(..., orderFrom)`), `Flux.Defaults` no longer overrides `BorderColor3` on GUI classes, and nested `Flux.new` children rely on `parent:Destroy()` while their bindings stay scope-cleaned (so manually reparented nested children survive scope disposal).
- **Errors, yields & store rows:** `Flux.safe` also catches errors from effects created inside `tryFn`, and prints a stack trace for every error it catches. An effect or computed that yields now fails with an error at that line; before, it silently stopped every later update. A store row you overwrite or remove is destroyed at the next flush, so `rows[1], rows[2] = rows[2], rows[1]` keeps both rows.
- **Core additions & defaults:** Added `Flux.batch(fn)` and [`Flux.template`](/guide/roblox/creation#reusable-templates-flux-template), which turns a component into a fast way to make many copies. `Flux.listen` also accepts getter functions and passes the previous value. `Flux.model(get, set)` binds a `createSignal` pair, and `equals = false` notifies on every write. `Flux.Clock` adds the `"PostSimulation"` `ClockPhase` (runs before `"Heartbeat"`), `Flux.Color.ensureContrast(c, bg, minContrast?)` shifts Oklab lightness to hit a target WCAG contrast ratio (default `4.5`), `Flux.corner` accepts reactive `CornerSides`, `StrokeConfig` adds `enabled` and `zIndex`, and `Flux.shadow` defaults `ShowBehindParent` to `false`. `Flux.forIndex`, `Flux.forValue`, `Flux.forKey`, and `Flux.presence` type reactive callback parameters as `() -> T` (matching `Flux.show`); `Flux.new` and `Flux.edit` accept plain and frozen style tables directly. `Flux.new` and `Flux.Find` class selectors reject unknown class names in strict mode, and `Flux.property` rejects names that are not readable properties. `TweenConfig` accepts only real easing names, so cast a variable typed `string`. Event handlers may be typed `() -> ()`. `Flux.Props` fields are read-only in strict mode, so a component can no longer write `props.Name = "Card"`. Pass the override beside the props (`Flux.new "Frame" { Name = "Card", props }`), or copy them first with `Flux.split(props)`.
- **`FluxPrimitives` updates:** Supply exactly one of `size` or `rowSize` to `Virtualizer.mount` (added `maxPool` and `VirtualizerMountOptions`). `LookupCache.once` uses the cache's key and value types, and `LookupCache.keep` registers automatic cleanup with the active Flux scope. `TextMeasure.maxWidth` accepts mixed `string | TextMeasureEntry` arrays and merges per-entry `options` field-by-field onto shared `options`. `Geometry.measure` accepts only the four `Absolute*Size` properties it can measure. Also added `Hotkeys` `InputBinding` bridge helpers (`fromBinding`, `formatBinding`, `applyBinding`), `CoreGui.hide({ chat = true })`, `Popper.attach` lazy `anchorVisible`, `Visible` clip helpers (`clipRect`, `inClip`, `clipped`, `once`), and `Pressable` lazy `hitArea` + ambient `Pressable.provide`. `Pressable.new` no longer accepts `hitTarget`, which it ignored; set it with `Pressable.provide`, `Pressable.target`, or `Pressable.hitArea`.
- **`FluxInspect` tightenings:** Concrete `InstanceTree.Adapter` makes `children`, `search`, `searchAsync`, `searchVersion`, `sort`, `watch`, `onSelect`, and `path` non-optional; `ValueTypes.parse` keeps the current value's exact numbers where the text still reads the same, and accepts `inf` for unbounded floats; `ValueTypes.Value` replaces `: any` across `ExplorerTypes` and `InstanceProperties`; live permission enforcement (`canEdit`, root containment, `locked`, `writable`, `readOnly`) applies across `renameAttribute`, `move`, and `paste`; `ExplorerAdapter` and `PropertyAdapter` widen `Destroy` to `((self: any) -> ())?`.

## Coming from 0.5 {#coming-from-0-5}

Flux `0.6.0` hardens core reactivity, replication security, and companion packages:

| `0.5.x` | `0.6.0` | Notes |
| :--- | :--- | :--- |
| `Flux.Interact` (`hover`, `press`, `selected`, `focused`, `pointIn`, `sunk`, `covered`) & `Flux.HoverOptions` | [`FluxPrimitives`](/guide/packages/primitives) | Interaction tracking and hit-testing moved out of core into `kohltastrophe/flux-primitives`. |
| `Flux(value)` typed as `State<any>` | Strictly typed `Node<T>` (`0.6.0`) / `State<T>` (`0.7.0`) | In `0.6.0`, `Flux(...)` tightened from `State<any>` to read-only `Node<T>`. In `0.7.0`, `Flux(value)` was restored as a strictly typed writable `State<T>`, while `Flux(fn)`, `Flux(inst, prop)`, and `Flux(signal)` remain read-only `Node<T>`. |
| `Flux.untrack()` / `Flux.retrack()` | [`Flux.untrack(fn)`](/guide/concepts/tracking) | `Flux.untrack` takes a callback; fence spawned threads with `Flux.untrack(function() task.spawn(...) end)`. |
| `Flux.Sync` implicit global writes, `Flux.Sync.Key`, `(player, value: T)` | Explicit `scope`, `Flux.Sync(key)` / `Flux.Sync.get(key)`, `(player, value: unknown)` | Validated client writes default to per-player (`:of(player)`); opt into shared writes with `:validate(fn, "global")` or the 4th arg on `Flux.Sync(...)`. `Flux.Sync` is frozen and no longer auto-mints on `__index`. |
| `Flux.merge(...)` | Frozen shallow snapshot | Returns a frozen shallow table snapshot left-to-right for flat prop records instead of a live forwarding proxy. |
| `Flux.Flags.defaults` only | `Flux.Flags.defaults`, `Flux.Flags.reducedMotion` | `Flags.reducedMotion = true` auto-snaps `spring`/`tween` when `Responsive.reducedMotion()` is `true` (opt out per spring via the 5th `reducedMotion = false` arg or per tween via `TweenConfig.reducedMotion = false`). |
| `Flux.listen` unowned / `Flux.here()` at root | Scope-owned `listen` / owner-guarded `here()` | `Flux.listen` auto-cleans inside `Flux.scope`; `Flux.here()` errors outside an owner; root-created nodes isolate from outer `Context:provide`. |
| Companion `.destroy()` / `CoreGui.hide({ resetButton = false })` / `Virtualizer.size(fn)` / yielding `InstanceTree.search` | `:Destroy()` (`Cleanable`), `resetButton = true` = hide, `Virtualizer.rowSize`, sync `search` + `searchAsync` | All companion handles + `Clock.slot()` standardize on `:Destroy()`; `Testing` is removed from `FluxPrimitives`'s public barrel. |

`Flux.scope` now uses the narrower [`Flux.Scope`](/guide/concepts/scopes) type (`{ Destroy, onDestroy }`, still satisfied by `Node<unknown>`), `Flux.presence` appends a narrowed 3rd `value()` getter, and `forKey`/`forValue`/`forIndex` only auto-dispose returned `Instance`s. New helpers include [`Flux.Signal<T>`](/guide/concepts/signals), [`Flux.isTracking()`](/guide/concepts/tracking), [`Flux.collection`](/guide/concepts/signals#tracking-live-collections-flux-collection), [`Flux.shadow`](/guide/utilities/layout#shadow), [`Flux.here()`](/guide/concepts/scopes#capturing-the-active-scope), [`Flux.Clock.slot()`](/guide/tips/testing#virtual-time-with-flux-clock), [`Flux.splitOwn`](/guide/concepts/components#splitting-props-with-flux-split), [`Flux.takeChildren`](/guide/concepts/components#accepting-children), and [`Flux.Compat`](/guide/tips/testing#full-engine-tests-in-ci).

## Coming from 0.3.0 / 0.4.0 {#coming-from-0-3-0}

If upgrading from `0.3.0` or `0.4.0`, apply the `0.6.0 -> 0.7.0` and `0.5.x -> 0.6.0` changes above plus:

- **Component prop schemas:** Replace manual key arrays with `Flux.own(...)` + `Flux.prop(default?)`, `Flux.Props<"Class", typeof(OWN)>`, `Flux.split` / `Flux.splitOwn`, and `Flux.takeChildren`.
- **Root mounting, portals & keyed lists:** Adopt `Flux.mount(fn, target)`, `Flux.portal(target, children)`, and `Flux.forKey(list, keyOf, mapFn, emptyFallback?)` (all list mappers accept an empty `fallback`).
- **Defaults & motion:** `AutoButtonColor = false` is now in `Flux.Defaults`; `Flux.computed` passes `(prev)` and `Flux.safe` passes `(err, reset)`; reverse tween legs now mirror Roblox `TweenService` (`ease(1 - alpha)`).

## Coming from 0.2.0 {#coming-from-0-2-0}

If you're upgrading an existing project from `0.2.0` to `0.7.0`, update these renamed or replaced APIs:

| `0.2.0` | `0.7.0` | Notes |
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
