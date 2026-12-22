# Monorepo Packages (`FluxPrimitives` and `FluxInspect`)

Three lockstep packages share one singleton (`Flux` / `FluxPrimitives.Flux` / `FluxInspect.Flux`). Keep installed `ModuleScript`s side by side (Wally, pesde, `.rbxm`, `dist`) so `Flux` never duplicates.

## Install

- **Wally:** `Flux = "kohltastrophe/flux@0.6.0"`, `FluxPrimitives = "kohltastrophe/flux-primitives@0.6.0"`, `FluxInspect = "kohltastrophe/flux-inspect@0.6.0"`.
- **pesde (Roblox):** `pesde add wally#kohltastrophe/flux`, `wally#kohltastrophe/flux-primitives`, `wally#kohltastrophe/flux-inspect`.

## Shared Conventions

- **Barrel exports:** `FluxPrimitives` re-exports `Flux`, core types (`Node<T>`, `Reactive<T>`, `State<T>`, `Signal<T>`, `Portal`), and module types. `FluxInspect` re-exports `Flux` and inspect types (`const Flux = FluxInspect.Flux`). `Testing` is internal.
- **Unified `:Destroy()`:** All stateful handles (`DismissableLayer`, `Controllable.draft`, `Drag`, `Focus.{scope, within, roving}`, `Hotkeys.Binding`, `Popper.Attached`, `Pressable`, `Swipe`, `Virtualizer`, `WindowManager`, `InstanceTreeAdapter`, `InstancePropertiesAdapter`) implement `Flux.Cleanable` via `:Destroy()` (never `.destroy()`/`:destroy()`).

## `FluxPrimitives` (`packages/primitives`)

### Coordinators

| Module | Key APIs and Traps |
|---|---|
| `LayerHost` | 11 `LayerName` tiers (`"base"`, `"sticky"`, `"window"`, `"dropdown"`, `"topbar"`, `"scrim"`, `"modal"`, `"popover"`, `"toast"`, `"tooltip"`, `"drag"`). `portal(layer, children)`, `get`, `backdrop`, `hostOf`, `provide`/`provideBase`, `currentRoot`/`scopedRoot`/`currentBase`, `topbar`, `fullscreenBounds` (`LayerFullscreenBounds`), `viewport`, `LAYERS`; nodes `root`, `insets`, `reserve`, `margin`, `scale`, `fill` (space `base` by ≥ 3 for `BasePlayerGui` collectors; display overrides live on internal `Testing.provideDisplay`) |
| `DismissableLayer` | `new(el, { onDismiss, outsidePress?, escape?, inside?, passThrough?, focus? })` (`.active`, `.dismiss()`, `:Destroy()`); `depth(pluginGui?)`, `dismissTop(pluginGui?)` |
| `Overlay` | `hold(exiting, attach)` (returns `nil`; `attach` returns `() -> ()`), `holdModal(exiting, surface, opts)`, `group`, `provideGroup`, `currentGroup`, `joinGroup`, `float`, `closeFloats`, `countModal`, `openStamp`, `whenGone`, `modalOpen`, `foremostModal` |
| `WindowManager` | Context-scoped `.focused`/`.version`/`.clearing` (`ManagerContext:get()`). Use `new()` + `provide(mgr, fn)` for isolation; `current`, `register`, `focus`, `depth` (reactive), `refresh`, `keepClear`, `windows`, `others`, `closeAll`, `overlays`, `ceiling`, `minimizeOthers`, `geometry`, `remember`, `configure` |
| `Focus` | Unified focus coordinator: `scope(root, { initial?, autoFocus?, restore?, trap?, contains? })` (`.focus()`, `.restore()`, `:Destroy()`), `within(root, opts?)`, `roving(container?, opts)` (required `opts.items`; `withTextBox` supports `processed = true`), `blankSelectionImage()` |
| `CoreGui` | `hide(req) -> () -> ()` uses **`true` = hide** (`chat = true` toggles `TextChatService` window/input bar; `resetButton = true` hides reset); refcounted, scope-cleaned; frozen `state`, `hidden` `Node`s; `releaseAll()`, `resync()` |
| `Hotkeys` | `bind(combo, fn, opts?) -> Binding` (`"Mod+K"` matches Ctrl/Meta; `opts.when` reads via `Flux.raw`; `opts.target` scopes to `PluginGui`); `InputBinding` bridge: `fromBinding`, `formatBinding`, `applyBinding` |
| `TouchControls` / `Ticker` | `TouchControls` tracks `TouchGui`/`InputBinding.UIButton`/keyboard bounds (`areas`, `keyboard`, `origin`; hide via `CoreGui.hide({ touchControls = true })`); `Ticker` (`frame`, `render` via `PreRender`, `every` via `Clock.slot()`, `active`) |

### Interaction and Layout

| Module | Key APIs and Traps |
|---|---|
| `Pressable` | `new(target, opts)` (`onPress`, `onLongPress`, `holdRepeat` overrides `onLongPress`; `syncInteractable?` default `false`; sets `InputSink = Activate`; `HitTargetMode = "auto" \| "compact" \| boolean`, `"compact"` caps 32px, touch 48px); `secondary(target, { onSecondary, longPress?, disabled? }) -> () -> ()`; `of`, `provide`, `configured`, `emitFeedback`, `target`, lazy `hitArea` (`Node<TextButton?>`) |
| `Interact` | `hover`, `press`, `selected`, `focused`, `pointIn`, `sunk`, `covered`, `isViewport2D` (respects `Interactable == false` on self/ancestors; moved from core `Flux` in 0.6.0) |
| `Input` / `Pointer` | `Input`: `watchPluginGui`, `onInputBegan`, `onInputEnded`, `onWindowFocusReleased`, `onSelectedChanged`, `onChatFocusChanged`, `isKeyDown`, `isTyping` (ignores `TextEditable == false`), `typing`, `focusedTextBox`, `focusedTextBoxNow`, `chatFocused`, `chatFocusedNow`. `Pointer`: `SLOP = 10`, `isPrimary`, `follow` |
| `Drag` / `Swipe` | `Drag.new(opts)` + `drag.attach(target) -> detach` (`snap = 24`, edges `"left"\|"right"\|"top"\|"bottom"`); `Swipe.new`/`of` |
| `Adjust` | **`Adjust.drag(opts) -> (Node<boolean>, () -> ())`** (2-tuple); `Adjust.keys(selected, onStep, opts?) -> () -> ()` |
| `Popper` | **`Popper.compute(opts)`** (not `.place`), **`Popper.attach(anchor, el, opts?)`** (includes lazy `.anchorVisible`), `viewport(el)`. Auto-sizing surfaces: bind `AnchorPoint = pop.anchorPoint`, `Position = pop.anchored` (not `pop.position`) |
| `Geometry` / `LayoutReady` | `Geometry`: `scaleOf`, `track`, `measure` (watches `UIScale`), `viewport`/`viewportNow` (resolves enclosing `LayerCollector`), `sync`, `onSync`, `bindScale`. `LayoutReady`: `new(el, onReady, opts?) -> () -> ()`, `reveal(el, open?, opts?) -> Node<boolean>`, `registerGate` |
| `Virtualizer` | **`Virtualizer.mount(scroller, opts)`** (not `.new`), `layout`, `range`, `scrollOffset`. Requires **either** `size` (number / `Node<number>` / 0-arg `() -> number`, O(1)) **or** `rowSize: (row) -> number` (O(N)); optional `maxPool`. `render(index: Node<number?>)` receives `nil` when pooled; keep `anchorPrepend` falsy for bottom-append |
| `Visible` / `TextMeasure` | `Visible.{new, now, onScreen, clipRect, inClip, clipped, once}` (optional `root`); `TextMeasure.{bounds, guess, peek, node, width, maxWidth, clear}` (`maxWidth` accepts `{ string }` or `{ { text, options? } }`) |

### State and Handles

- **`Controllable`**: `value(props, fallback)`, `field(props, "checked", false)` (`checked`/`defaultChecked`/`onCheckedChange`), `open(opts)` (`{ open, controlled, setOpen, close, toggle }`), `draft(opts)` (`{ text, editing, set, focus, commit, reset, Destroy }`), and `list.{of, has, order, remove, toggle}`. Supports `Flux.model`.
- **`Handles`**: `Handles.new<K, V>()` returns an instance-keyed proxy dropping entries on `Destroying`. Never call `next(h)` or `table.clear(h)`; use `isEmpty(h)` / `clear(h)` (`onDestroying`).
- **`LookupCache`**: `LookupCache.new(capacity, onEvict?)` deduplicated async LRU cache (`watch` auto-cleans inside an active owner scope).

```luau
--!strict
const FluxPrimitives = require(ReplicatedStorage.FluxPrimitives)
const Flux = FluxPrimitives.Flux
const open = Flux.signal(false)

Flux.mount(function()
	const btn = Flux.new "TextButton" { Size = UDim2.fromOffset(120, 36), Text = "Menu" }
	FluxPrimitives.Pressable.new(btn, { onPress = function() open:set(not open:peek()) end })
	return { btn, FluxPrimitives.LayerHost.portal("popover", Flux.show(open, function()
		const panel = Flux.new "Frame" { Size = UDim2.fromOffset(200, 120) }
		FluxPrimitives.DismissableLayer.new(panel, { inside = { btn }, onDismiss = function() open:set(false) end })
		return panel
	end)) }
end, playerGui)
```

## `FluxInspect` (`packages/inspect`)

Zero-UI `Instance` reflection, explorer/property adapters, and value codecs for plugins, servers, and Luau.

| Module | Exports and Traps |
|---|---|
| `Flux` | Shared `Flux.Namespace` singleton (`const Flux = FluxInspect.Flux`) |
| `InstanceTree` | `adapter({ root, properties?, ... })` reactive `ExplorerAdapter` (`Destroying`-cleaned; `:Destroy()`); `ROOT`, `GONE`, `SEARCH_LIMIT = 5000`. `search(q)` is sync; `searchAsync(q)` yields every 2000 descendants (**throws if `Flux.isTracking()`**). Methods: `roots`, `children`, `searchVersion`, `path`, `sort`, `hidden`, `icon`, `watch`, `rename`, `move`, `delete`, `paste`, `copy`, `onSelect`, `canEdit`, `properties`, `instance`, `id`, `refresh`, `setActive` |
| `InstanceProperties` | `adapter(opts)` `ReflectionService` `PropertyAdapter` (`:Destroy()`), `reflect`, `valueType`, `PARENT`, `RANGES`, `HIDDEN_CATEGORIES`. Mutations (`set`, `setAttribute`, `renameAttribute`, `addTag`, `removeTag`) take **`ids: { string }`** -> `(boolean, string?)`; `Parent` returns `(false, InstanceProperties.PARENT)`; default writes enforce `locked`/`writable`/`canEdit` (custom handlers bypass). Silent props/tags poll `WATCH_LIMIT = 20` FIFO slots |
| `ValueTypes` | `parse(text, vt, cur?)`, `format`, `default`, `equal`, `parts`, `flagKind`, `typeFor`, `typeOf`, `codec`, `editable`, `typed`, `enumOf`, `itemsOf`, `exactly`, `numbers`, `number`, `color`, `fontName`, `fontOf`, `assetUri`, `content`, `physicsStart`, `ATTRIBUTE_KINDS`, `CFrame.{isFinite, lookAt, withPosition, withOrientation, withLook, withRight, withUp, orthonormalize}`. Bare Luau safe: `parse`/`default`/`editable`/`typed`/`format`/`color`/`content`; `physicsStart`, `fontOf(nonFont)` throw |
| `ExplorerTypes` | `ExplorerNode`, `ExplorerAdapter`, `ExplorerAdapterBase`, `PropertyInfo`, `PropertyAdapter`, `PropertyAdapterBase`, `ArrangeOptions`, `PropertySectionGroup`, `AttributeNameStrings`, sentinels (`ROOT`, `ATTRIBUTES`, `TAGS`, `GONE`), `NAME_LIMIT = 100`, `arrange`, `merge`, `group` (40 `CATEGORIES`), `validateAttributeName` |
