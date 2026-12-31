# Migrating Flux (`0.2.0`-`0.6.0` -> `0.7.0`)

Run `python3 <skill-dir>/scripts/audit_flux.py <path>` for removed APIs, legacy keys and reactivity traps.

## Upgrading `0.6.0` -> `0.7.0`

1. **Core breaking runtime & API changes:**
   - **Node reads/writes:** Read with `s()`; write with `s:set(v, force?)` (incl. `nil`) or `s:update(fn)` (`s(v)` throws). `Flux.getter`/`setter` removed -> `createSignal`/`createMemo` or `s()`/`s:set(v)`. Read-only nodes (`property`/`attr`/`tag`/`fromSignal`/`collection`/`show`/`switch`/`presence`) reject writes, as do `model`/`ref`. Non-function `equals`/validator throws.
   - **`Flux.cleanup` order (LIFO):** Cleanups run in reverse registration (LIFO) order before re-runs and on disposal.
   - **`Flux.Clock.slot()` colon methods:** `slot:defer`/`:delay`/`:cancel`/`:active`/`:Destroy` use colon syntax (dot `defer`/`delay` throw; `F011`).
   - **`Flux.attr(inst, name)` -> `Node<unknown>`:** Narrow before use (no longer `Node<any>`). `Flux.property(inst, dynamicKey)` also returns `Node<unknown>`; use `Flux(inst, "Prop")` for known literals and `Flux.signal(inst)` to store an instance.
   - **1-arg `Flux.Sync(key)` & read-only views:** `Flux.Sync(key)` and `Sync.get(key)` return read-only views; write via `Sync(key, initial)`. On server, 1-arg `Sync(key)` defers wire ID until declared (no phantom `nil` broadcasts). `:unreliable()` is server->client only.
   - **Generated instance types:** `src/Type/Instances.luau` filters properties/events by `Security=None` and `Capabilities` (scriptable APIs only).
   - **Stores, models & scopes:** Match `Flux.model` to full property types (`Instance?` for `Parent`); guard `nil` from `Flux.here()` runner; `Store.reconcile` splits shared rows when incoming values differ; `scope(fn)` forwards `(scope, ...)`; `scope`/`mount`/`withOwner`/`here()` throw on yield and nest ~190 deep; `store` throws on frozen root tables; `switch` compares by raw identity.
   - **Context is per thread:** wrap `task.spawn`/`coroutine.wrap` callbacks reading context in `Flux.bindContext`.
   - **Async, motion & Sync:** `async(nil, fetcher)` stays idle until source has a value; forced same-value write restarts a tween; rejected client writes send <=16 rollbacks/player/frame (4 without validator).
   - **Errors, yields & UI:** `safe` catches errors from effects inside `tryFn` and logs traces. Yields in effects, `computed`, `batch`, or template builders error there. Overwritten/removed store rows destroy at next flush, so swaps keep both live. Auto-`LayoutOrder` requires a `UILayout` parent (or `takeChildren(..., orderFrom)`); `Defaults` drops GUI `BorderColor3`; nested `Flux.new` children rely on `parent:Destroy()` while bindings stay scope-cleaned.
2. **Replace magic property keys with array-slot directives:**
   - Removed `__ATTR`/`_attr_*` -> `Flux.attr(name, val)` / `Flux.attr { K = val }`; `__TAG`/`_tag_*` -> `Flux.tag(...)`; `__EVENT`/`_Prop`/`__attr_*`/`__tag_*` -> `Flux.changed` (`.attr`/`.tag`); `__REF` -> `Flux.ref(target)`; `__CLEAN` -> `Flux.clean(...)`.
   - `Flux.property(inst, prop)` / `Flux(inst, prop)` take plain property names only (removed `$`/`_attr_`/`#`/`_tag_`) -> use `Flux.attr(inst, "Attr")` and `Flux.tag(inst, "Tag")`.
3. **Core type changes & additions:**
   - Canonical `Flux.Signal<T>` (`State<T>` alias); `Flux.Here`/`Otherwise` stay exported; added `Flux.Owner` and `Flux.PortalChild`. Removed `Component`, `Partial`, `DefaultProp`, `SyncNamespace`, `*.Namespace` (`typeof(module)`), and `FluxPrimitives.{Node, Reactive, State, Signal, Portal}` (import from `Flux`).
   - Added `batch`, `template`, `listen` getter sources, `previous`, `model(get, set)`; `Flux.shadow` defaults `ShowBehindParent = false`; `for*`/`presence` reactive params typed `() -> T`; `Flux.new`/`edit` accept plain/frozen style tables and `() -> ()` handlers; `TweenConfig` easing takes literal names (cast `string`). `Flux.Props` fields are read-only: override with `{ Name = "Card", props }` or copy via `Flux.split(props)`.
4. **`FluxPrimitives` & `FluxInspect` changes:**
   - Removed: `DateMath`, `Format`, `FrameBudget`, `Fuzzy`, `UserLookup`, `Variants`, `LayerHost.{provideDisplay, currentDisplay, currentDisplaySource}`, `LayerDisplayOverride`, `Drag.FollowOptions`, `Interact.Services`, `HoverServices`, `Popper.{Attached, AttachOptions}`, `OverlayHoldModalOptions`.
   - Constructors & signatures: `Drag.new(el, opts?)` (element-first, `snap = false`, `Pointer.SLOP`, auto-binds `Position`/`.udim2`, `.of`; `DragAxis` `"x"|"y"|"both"`, `PointerAxis` `"x"|"y"`); `Virtualizer.mount` -> `Virtualizer.new` + `Virtualizer.each` + `.of` (`size` OR `rowSize`; pooled `index: Node<number>`); `Popper.attach` -> `Popper.new` + `.of` (`PopperOptions` vs `PopperComputeOptions`); `Overlay.hold(open, attach)` & `Overlay.modal(open, surface, opts)` use positive `open` (`whenGone` -> `() -> ()`); `Ticker.{frame, render}(fn, opts?)` & `every(s, fn, opts?)`; `LayerHost.provide(rootOrConfig, fn, ...)`; `TouchControls.{areas, keyboard}` are `Node`s (`areasFor`/`keyboardFor`); `Swipe` defaults `allowMouse = true`, `onRelease(vel, delta, swiped)`.
   - Consolidated: `Focus.{scope, within, roving}` (`.scopeOf`/`.withinOf`/`.rovingOf`); `Pressable.secondary` & inline `hitArea`; `Controllable.{draft, textBox, list}` (`ListValue<T>`/`ListOptions<T>`); `HotkeysOptions` -> `HotkeyOptions` (reactive `combo`, `entries`, `willHandle`); `Adjust.{slider, pad}` & `Adjust.drag` handle (`onMove(ratio, offset, pos)`, `onEnd(canceled)`).
   - Tightenings: `Controllable.field` literal keys; `LookupCache.{fetch, read, once, keep}`; `Geometry.measure` 4 literals; `LayerHost` errors if `PlayerGui` missing while tracking/non-yieldable; `Overlay.{float, closeFloats}` option tables; `Virtualizer.range` skips end-touching/gap offsets.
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
