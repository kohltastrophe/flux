# Migrating to Flux `0.6.0`

Upgrade guide for `0.5.x -> 0.6.0`, `0.3.0`/`0.4.0 -> 0.6.0`, and `0.2.0 -> 0.6.0`. Run `python3 <skill-dir>/scripts/audit_flux.py <path>` first to catch removed APIs, legacy directive syntax, and common reactivity traps.

## Upgrading `0.5.x` -> `0.6.0`

> **Toolchain floor:** Flux `0.6.0+` requires Roblox Studio ≥ 713 / Luau ≥ 0.713 with the **New Type Solver** (`LuauSolverV2`) and StyLua ≥ 2.6 (`const` syntax).

1. **Move interaction tracking to `flux-primitives`:**
   `Flux.Interact` (`hover`, `press`, `selected`, `focused`, `pointIn`, `sunk`, `covered`) and `Flux.HoverOptions` moved out of core `Flux` into `flux-primitives`.
2. **Replace 0-arg `untrack()` / `retrack()` fences:**
   Replace imperative `Flux.untrack()` / `Flux.retrack()` fences with `Flux.untrack(function() ... end)` (`Flux.retrack` and 0-arg `untrack()` were removed).
3. **Update `Flux.Sync` write scope, validator type, and namespace lookups:**
   - Validated client writes now default to **per-player (`:of(player)`)**. Opt into shared writes via `:validate(fn, "global")` or `Flux.Sync(key, init, fn, "global")` (`Flux.SyncWriteScope`). Omitting `scope` on `:validate(fn)` resets the write scope back to `"player"`.
   - `Flux.SyncValidator<T>` now receives `value: unknown`: narrow with `type(value)` / `typeof(value)`.
   - `Flux.Sync` is frozen, rejects reserved keys (`"ready"`, `"flush"`, `"get"`), and removed `__index` auto-minting: use `Flux.Sync(key, initial?, validate?, scope?)` or read-only `Flux.Sync.get(key)`.
4. **Update reactive, motion, and ownership semantics:**
   - Root-created nodes/scopes/`bindContext` isolate from outer `Context:provide`; `Flux.listen` auto-cleans inside `Flux.scope`; `Flux.here()` errors outside an owner; `Flux.__call` returns strictly typed read-only `Node<T>`; `ComputedMT` rejects writes; `Flux.effect` takes 0 args and returns `Node<nil>`.
   - `Flux.Flags.reducedMotion = true` auto-snaps `spring`/`tween` when `Responsive.reducedMotion()` is `true` (opt out via 5th arg on `Flux.spring` or `TweenConfig.reducedMotion = false`); reverse tween legs use `ease(1 - alpha)`.
   - `Flux.presence` appends a narrowed 3rd `value()` getter; `forKey`/`forValue`/`forIndex` auto-dispose only returned `Instance`s (never plain tables/functions/signals); `Flux.merge(...)` returns a frozen shallow snapshot for flat prop records.
   - `Flux.scope` uses `Flux.Scope` (`{ read Destroy, read onDestroy }`); new helpers include `Flux.Signal<T>`, `Flux.isTracking()`, `Flux.collection`, `Flux.shadow`, `Flux.here()`, `Flux.Clock.slot()` (dot methods + `:Destroy()`), `Flux.splitOwn`, `Flux.takeChildren`, and `Flux.Compat`.
5. **Update companion packages (`FluxPrimitives` and `FluxInspect`):**
   - All companion handles (`DismissableLayer`, `Controllable.draft`, `Drag`, `Focus.{scope, within, roving}`, `Hotkeys.Binding`, `Popper.Attached`, `Pressable`, `Swipe`, `Virtualizer`, `WindowManager` instance, `ExplorerAdapter`, `PropertyAdapter`) and `Clock.slot()` standardize on `:Destroy()` (`Cleanable`).
   - Removed/moved `FluxPrimitives` barrel exports: `Compat` -> `Flux.Compat`, `Presence` -> `Flux.presence`, `Children` -> `Flux.takeChildren`, `ClockSlot` -> `Flux.Clock.slot`, `Here` -> `Flux.here`, `OverlayGroup` -> `Overlay.group`, `SelectionImage` -> `Focus.blankSelectionImage`, `FocusScope`/`FocusWithin`/`RovingFocus` -> `Focus.{scope, within, roving}`, `Secondary` -> `Pressable.secondary`, `Draft`/`ValueList` -> `Controllable.{draft, list}`; `UserLookup`, `Fuzzy`, `DateMath`, `FrameBudget`, `Variants`, `Format`, `Testing`, `LayerHost.provideDisplay`, `SurfaceFade`, `Search`, `Transient`, `PathGuard`, `Focus.pressed`, `Overlay.insetSpace`, `Hotkeys.recorder`, and `WindowManager.minimized` removed or moved internal. `FluxInspect.Testing` is also internal-only.
   - Pruned re-exports: `LayerHost.{measure, scaleOf, track, sync, onSync}` -> `Geometry.*`; `Drag.{SLOP, pointer, follow}` -> `Pointer.{SLOP, isPrimary, follow}`.
   - `CoreGui.hide({ resetButton = true })` flipped to `true` = hide; `Virtualizer.mount` splits `size` (uniform) vs `rowSize` (per-row); `WindowManager.{focused, version, clearing}` became context-scoped; `InstanceTree.search` is synchronous with `searchAsync` for yielded scans (throws if `Flux.isTracking()`).

## Upgrading `0.3.0` / `0.4.0` -> `0.6.0`

1. **Replace table directives & prefix keys with directive helpers:** `__ATTR` / `_attr_*` -> `Flux.attr(name, val)` or `Flux.attr { ... }`; `__TAG` / `_tag_*` -> `Flux.tag(name, cond?)` or `Flux.tag { ... }`; `__EVENT` / `_Prop` / `__attr_*` / `__tag_*` -> `Flux.changed`, `Flux.changed.attr`, `Flux.changed.tag`; `__REF` -> `Flux.ref(target)`; `__CLEAN` -> `Flux.clean(...cleanables)`. Replace `Flux.property(inst, "$Attr")` / `"#Tag"` with `Flux.attr(inst, "Attr")` / `Flux.tag(inst, "Tag")`.
2. **Adopt `Flux.own` + `Flux.prop(default?)` schemas:** Replace manual key arrays + `Flux.fallback(own.b, default)` with `Flux.own(...)`, `Flux.Props<"Class", typeof(OWN)>`, `Flux.split` / `Flux.splitOwn`, and `Flux.takeChildren`.
3. **Adopt `Flux.mount`, `Flux.portal`, `Flux.forKey`, `Flux.shadow`, `Flux.collection`, and `Flux.isTracking`:** Replace root-scope `Parent` wiring with `Flux.mount`, overlays with `Flux.portal`, and snapshot lists with `Flux.forKey(list, keyOf, fn, emptyFallback?)`.
4. **Check `Flux.Flags.defaults`, motion ownership, and `computed(prev)`:** `AutoButtonColor = false` sits in `Flux.Defaults`; wrap bound motions in `Flux.scope`/`Flux.mount` or `Flux.clean(motion)`; `Flux.computed` passes `prev`; `Flux.safe` passes `(err, reset)`. Also apply the `0.5.x -> 0.6.0` items above.

## Upgrading `0.2.0` -> `0.6.0`

| `0.2.0` (Removed / Old) | `0.6.0` Replacement | Notes |
|---|---|---|
| `_ATTR`, `_TAG`, `_EVENT`, `_REF`, `_CLEAN` / `__*` | `Flux.attr`, `Flux.tag`, `Flux.changed` (`.attr`, `.tag`), `Flux.ref`, `Flux.clean` | Array-slot directive helpers; `Flux.tag("Name", cond)` or `Flux.tag { Name = cond }` for boolean toggles |
| `Flux.event`, `Flux.onDestroy` | `Flux.changed`, `Flux.clean` | `Flux.changed` connects change listeners; connect `RBXScriptSignal`s at top level |
| `_EVENT = { Prop = node }` | `Flux.property(inst, prop)`, `Flux.attr(inst, name)`, `Flux.tag(inst, tag)`, or `Flux.model(node)` | Passing a `Node` to `Flux.changed` throws |
| `Flux(fn, true)` | `Flux.effect(fn)` | `Flux()` builds signals, computeds, `property` nodes, and `fromSignal` nodes |
| `Flux.wrap(tbl)` | `Flux.store(tbl)` or per-field `Flux.signal` | Deep proxy with `Flux.Store.*` helpers |
| `Flux.props(defaults, overrides)` | `Flux.own` + `Flux.prop(default?)` + `Flux.split` / `Flux.splitOwn` / `Flux.merge` | Typed `Flux.Props<Class, typeof(OWN)>` |
| `Flux.default`, `Flux.clean(scope)` | `Flux.otherwise`, `scope:Destroy()` / `Flux.dispose(obj)` | `Flux.scope` returns `Scope` or `(Scope, T)` |
| `Flux.catch(fn, handler)` | `pcall` / `xpcall` (or `Flux.safe(tryFn, fallback, equals?)`) | Synchronous `Flux.catch` removed |
| `Flux.forValues` / `Flux.forKeys` | `Flux.forValue` / `Flux.forKey` / `Flux.forIndex` | All three accept optional trailing empty `fallback` |
| `selector:destroy()`, `Flux.Store.destroy(p)` | `selector:Destroy()`, `Flux.Store.Destroy(p)` | PascalCase `:Destroy()` |
| `ctx()` / `ctx(value, fn)` / `ctx:consume()` | `ctx:get()` / `ctx:provide(value, fn)` | Context has no `__call` or `:consume()` |
| `Flux.viewport`, `scale`, `breakpoint`, `safeArea` | `Flux.Responsive.*` (`viewport`, `scale`, `breakpoint`, ...) | `safeArea` (`SafeAreaInsets`) removed |
| `Flux.pointIn`, `Flux.sunk`, `Interact.*`, `exclusive()` | `flux-primitives` / `Flux.signal` + `Flux.selector` | Interactions moved out of core |
| `Flux.Color.darken`, `desaturate`, `contrastText`, `spin`, `Oklab.{fromHCL, toHCL, fromTemperature, darken, desaturate}` | `Color.lighten(c, -amt)`, `saturate(c, -amt)`, `readable`, `rotateHue` | Negative amounts on `lighten`/`saturate` |
| `Flux.strict(on?)`, `Flux.uiScale`, `Flux.Layout.*` / `Bind.*` / `Graph.*` | Flat `Flux.*` exports (`Flux.scale`, `Flux.padding`, ...) | Sub-namespaces flattened onto `Flux` |
