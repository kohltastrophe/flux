# Migrating Flux (`0.2.0`-`0.6.0` -> `0.7.0`)

Run `python3 <skill-dir>/scripts/audit_flux.py <path>` for removed APIs, legacy keys and reactivity traps.

## Upgrading `0.6.0` -> `0.7.0`

1. **Core breaking runtime & API changes:**
   - **Node reads/writes:** Read with `s()`; write with `s:set(v, force?)` (even `nil`) or `s:update(fn)` (`s(v)` throws). `Flux.getter`/`Flux.setter` removed -> use `createSignal`/`createMemo` or `s()`/`s:set(v)`. Read-only nodes (`property`/`attr`/`tag`/`fromSignal`/`collection`/`show`/`switch`/`presence`) reject writes; so do `Flux.model`/`Flux.ref` given one. A non-function `equals` or validator throws.
   - **`Flux.cleanup` order (LIFO):** Cleanups now run in **reverse registration (LIFO) order** instead of FIFO before re-runs and on scope disposal.
   - **`Flux.Clock.slot()` colon methods:** All slot methods (`slot:defer`, `slot:delay`, `slot:cancel`, `slot:active`, `slot:Destroy`) now use colon syntax (dot `defer`/`delay` throw; `F011`).
   - **`Flux.attr(inst, name)` -> `Node<unknown>`:** Narrow the attribute value before use (no longer `Node<any>`). `Flux.property(inst, dynamicKey)` also returns `Node<unknown>`; use `Flux(inst, "Prop")` for known literals and `Flux.signal(inst)` to store an instance.
   - **1-arg `Flux.Sync(key)` server lookup & read-only views:** `Flux.Sync(key)` and `Flux.Sync.get(key)` return read-only views; write via `Flux.Sync(key, initial)`. On the server, 1-arg `Flux.Sync(key)` defers wire ID assignment until declared with `Flux.Sync(key, initial)` (no phantom `nil` broadcasts). `:unreliable()` applies to server->client pushes only.
   - **Generated instance types:** `src/Type/Instances.luau` filters properties/events by `Security=None` and `Capabilities` (scriptable engine APIs only).
   - **Stores, models & scopes:** Match `Flux.model` to full property types (`Instance?` for `Parent`); guard `nil` from `Flux.here()` runner; `Flux.Store.reconcile` splits shared rows when incoming values differ; `Flux.scope(fn)` forwards multi-returns `(scope, ...)`; `scope`/`mount`/`withOwner`/`here()` callbacks throw if they yield and nest ~190 deep; `Flux.store` throws on a frozen root table. `Flux.switch` compares its source by raw identity.
   - **Context is per thread:** wrap `task.spawn`/`coroutine.wrap` callbacks that read a context in `Flux.bindContext`.
   - **Async, motion & Sync:** `Flux.async(nil, fetcher)` stays idle until its source has a value; a forced write of the same value restarts a tween; rejected client writes send at most 16 rollbacks per player per frame (4 without a validator).
   - **Errors & yields:** `Flux.safe` also catches errors from effects created inside `tryFn` and logs a trace for every error it catches. A yield in an effect, `computed`, `batch`, or template builder errors at that line.
   - **Store rows:** Overwritten or removed rows are destroyed at the next flush, not at once, so `rows[1], rows[2] = rows[2], rows[1]` keeps both live.
2. **Replace magic property keys with array-slot directives:**
   - Removed `__ATTR`/`_attr_*` -> `Flux.attr(name, val)` / `Flux.attr { K = val }`; `__TAG`/`_tag_*` -> `Flux.tag(...)`; `__EVENT`/`_Prop`/`__attr_*`/`__tag_*` -> `Flux.changed` (`.attr`/`.tag`); `__REF` -> `Flux.ref(target)`; `__CLEAN` -> `Flux.clean(...cleanables)`.
   - `Flux.property(inst, prop)` / `Flux(inst, prop)` accept plain property names only (removed `$`/`_attr_`/`#`/`_tag_` prefixes) -> use `Flux.attr(inst, "Attr")` and `Flux.tag(inst, "Tag")`.
3. **Core type changes & additions:**
   - Canonical `Flux.Signal<T>` (`State<T>` alias); `Flux.Here` and `Flux.Otherwise` remain exported; added branded handles (`Flux.Owner`) and `Flux.PortalChild`. Removed `Component`, `Partial`, `DefaultProp`, `SyncNamespace`, `*.Namespace` (`typeof(module)`), and `FluxPrimitives.{Node, Reactive, State, Signal, Portal}` (import from `Flux`).
   - Added `batch`, `template`, `listen` getter sources and `previous`, `model(get, set)`; `Flux.shadow` defaults to `ShowBehindParent = false`; `for*`/`presence` reactive params typed `() -> T`; `Flux.new`/`edit` accept plain/frozen style tables and `() -> ()` handlers; `TweenConfig` easing takes literal names (cast `string`). `Flux.Props` fields are read-only: override with `{ Name = "Card", props }` or copy via `Flux.split(props)`.
4. **`FluxPrimitives` & `FluxInspect` changes:**
   - Removed modules/types: `DateMath`, `Format`, `FrameBudget`, `Fuzzy`, `UserLookup`, `Variants`, `LayerHost.{provideDisplay, currentDisplay, currentDisplaySource}`, `LayerDisplayOverride`, `Drag.{Axis, FollowOptions}`, `Interact.Services`, `HoverServices`.
   - Consolidated/renamed: `FocusScope`/`FocusWithin`/`RovingFocus` -> `Focus.{scope, within, roving}` (type aliases kept); `Secondary` -> `Pressable.secondary`; `Draft`/`ValueList` -> `Controllable.{draft, list}` (`ListValue`/`ListOptions`); `DragAxis` -> `PointerAxis`; `HotkeysOptions` -> `HotkeyOptions`.
   - `Adjust.drag` returns a `{ dragging, Destroy }` handle (`AdjustDrag`), not `(dragging, stop)`; `onEnd` receives `canceled`.
   - Tightenings: `Controllable.field` requires literal keys; `Hotkeys.bind` freezes `combos`/`held`; `Virtualizer.mount` requires `size` OR `rowSize`; `LookupCache.once` uses cache key/value types & `keep` auto-cleans in active scope; `Geometry.measure` takes 4 literal names; the unused `hitTarget` option of `Pressable.new` is gone (use `provide`, `target`, or `hitArea`).
   - `LayerHost` errors while `PlayerGui` is missing inside a scope, during tracking, or on a thread that can't yield (use `LayerHost.portal` or set `LayerHost.root` first); `LayerHost.provide` lost `display`. `Overlay.float(owner, close, { tooltip, opened })` and `Overlay.closeFloats(over, { tooltipsOnly, opened })` take options. `Virtualizer.range` skips a row ending at the offset and is empty over padding or a gap.
   - **`FluxInspect`:** Concrete `InstanceTree.Adapter` makes `children`/`search`/`searchAsync`/`searchVersion`/`sort`/`watch`/`onSelect`/`path` non-optional; `ValueTypes.parse` keeps `current`'s hidden precision and takes `inf`; `ValueTypes.Value` replaces `: any` across `ExplorerTypes`/`InstanceProperties`; live `canEdit`/root/locked permission checks enforced across `renameAttribute`, `move`, and `paste`; `ExplorerAdapter`/`PropertyAdapter` widen `Destroy` to `((self: any) -> ())?`.

## Upgrading `0.5.x` -> `0.6.0`

> **Toolchain floor:** Flux `0.6.0+` requires Studio ≥ 713 / Luau ≥ 0.713 (New Type Solver) and StyLua ≥ 2.6 (`const`).

1. **Interactions moved:** `Flux.Interact` and `Flux.HoverOptions` moved to `flux-primitives`.
2. **Tracking:** Replace 0-arg `Flux.untrack()` / `Flux.retrack()` with callback-scoped `Flux.untrack(function() ... end)`.
3. **`Flux.Sync`:** Validated client writes default to `"player"` (`:of(player)`); pass `"global"` (`SyncWriteScope`) for shared writes. `SyncValidator<T>` receives `value: unknown`. `Flux.Sync` is frozen and removed `__index` auto-minting (`ready`/`flush`/`get` reserved).
4. **Reactivity & motion:** `computed` nodes are read-only; root nodes/scopes/`bindContext` isolate from outer `Context:provide`; `listen` auto-cleans in `scope`; `here()` requires an owner; `Flags.reducedMotion = true` auto-snaps `spring`/`tween`; reverse tweens use `ease(1 - alpha)`; `presence` adds 3rd `value()` getter; `merge(...)` returns a frozen shallow snapshot; `Flux.scope` uses `Flux.Scope`; `for*` rows no longer call `Destroy` on results that aren't instances (use `Flux.cleanup`).
5. **Companions:** Handles standardize on `:Destroy()`. Removed/moved `FluxPrimitives` exports: `Compat`/`Presence`/`Children`/`ClockSlot`/`Here` -> core `Flux`; `OverlayGroup` -> `Overlay.group`; `SelectionImage` -> `Focus.blankSelectionImage`; `LayerHost.{measure, scaleOf, track, sync, onSync}` -> `Geometry.*`; `Drag.{SLOP, pointer, follow}` -> `Pointer.*`; `Testing`/`SurfaceFade`/`Search`/`Transient`/`PathGuard`/`FocusWithin.pressed`/`Overlay.insetSpace`/`Hotkeys.recorder`/`WindowManager.minimized` removed/internal (`FluxInspect.Testing` internal). `CoreGui.hide({ resetButton = true })` (`true` = hide); `WindowManager` state is context-scoped; `InstanceTree.search` sync + `searchAsync`.

## Upgrading `0.3.0` / `0.4.0` -> `0.7.0`

Apply `0.6.0 -> 0.7.0` and `0.5.x -> 0.6.0` above, plus adopt `Flux.own`/`prop`/`splitOwn`/`takeChildren`, `Flux.mount`/`portal`/`forKey`, `Flux.Defaults.AutoButtonColor = false`, `computed(prev)`, `safe(fn, (err, reset))`, and scope-owned motions (`Flux.clean(motion)`).

## Upgrading `0.2.0` -> `0.7.0`

| `0.2.0` (Removed) | `0.7.0` Replacement | Notes |
|---|---|---|
| `_ATTR`, `_TAG`, `_EVENT`, `_REF`, `_CLEAN` / `__*` | `Flux.attr`, `Flux.tag`, `Flux.changed` (`.attr`, `.tag`), `Flux.ref`, `Flux.clean` | Array-slot directives |
| `Flux.event`, `Flux.onDestroy`, `_EVENT = { P = node }` | `Flux.changed`, `Flux.clean`, `Flux.property`/`attr`/`tag`/`model` | Connect `RBXScriptSignal`s at top level |
| `Flux(fn, true)` / `Flux.wrap(tbl)` | `Flux.effect(fn)` / `Flux.store(tbl)` | Deep proxy + `Flux.Store.*` |
| `Flux.props`, `Flux.default`, `Flux.clean(scope)` | `Flux.own`/`prop`/`splitOwn`/`merge`, `Flux.otherwise`, `scope:Destroy()`/`dispose` | Typed `Flux.Props<Class, typeof(OWN)>` |
| `Flux.catch`, `forValues`/`forKeys` | `pcall` / `Flux.safe`, `forValue`/`forKey`/`forIndex` | Optional trailing empty `fallback` |
| `selector:destroy()`, `Store.destroy`, `ctx:consume()` | `selector:Destroy()`, `Store.Destroy`, `ctx:get()`/`ctx:provide` | PascalCase `:Destroy()` |
| `Flux.viewport`/`scale`/`breakpoint`/`safeArea`, `pointIn`/`sunk`/`Interact` | `Flux.Responsive.*`, `flux-primitives` | `safeArea` removed; `Flux.scale` builds `UIScale` |
| `Color.darken`/`desaturate`/`contrastText`/`spin`, `Oklab.*HCL` | `Color.lighten(c, -a)`/`saturate(c, -a)`/`readable`/`rotateHue` | Negative amounts on `lighten`/`saturate` |
| `Flux.strict`, `Flux.uiScale`, `Flux.Layout`/`Bind`/`Graph.*` | Flat `Flux.*` exports | Sub-namespaces removed |
