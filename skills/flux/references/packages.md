# Packages (`FluxPrimitives` and `FluxInspect`)

The packages share one `Flux` singleton (`FluxPrimitives.Flux` / `FluxInspect.Flux`). Keep modules as siblings.

- **Wally:** `Flux = "kohltastrophe/flux@0.7.0"`, `FluxPrimitives = "kohltastrophe/flux-primitives@0.7.0"`, `FluxInspect = "kohltastrophe/flux-inspect@0.7.0"`.
- **pesde:** `pesde add wally#kohltastrophe/flux`, `flux-primitives`, `flux-inspect`.
- **Conventions:** Barrels export `Flux` and package types (`Testing` internal). Import `Node`, `Reactive`, `State`, `Signal`, `Portal` from core Flux. Handles use `:Destroy()` (`Flux.Cleanable`).

## `FluxPrimitives`

### Coordinators

| Module | APIs and Traps |
|---|---|
| `LayerHost` | 11 `LayerName` tiers (`base/sticky/window/dropdown/topbar/scrim/modal/popover/toast/tooltip/drag`). `portal(layer, children)`, `get/backdrop` (`Frame`), `hostOf/provide/provideBase/currentRoot/scopedRoot/currentBase/topbar/fullscreenBounds/viewport/LAYERS`; nodes `root/insets/reserve/margin/scale/fill` (`base` >= 3) |
| `DismissableLayer` | `new(el, { onDismiss, outsidePress?, escape?, inside?, passThrough?, focus? })` (`.active/.dismiss()/:Destroy()`; the newest wins); `depth/dismissTop(pluginGui?)` |
| `Overlay` | `hold(exiting, attach)`, `holdModal(exiting, surface, opts)` (return `() -> ()`), `float(owner, close, { tooltip, opened }?)`, `closeFloats(over, { tooltipsOnly, opened }?)`, `group/provideGroup/currentGroup/joinGroup/countModal/openStamp/whenGone/modalOpen/foremostModal` |
| `WindowManager` | Context-scoped `.focused/.version/.clearing` (via `current()`). `new()` + `provide(mgr, fn)` isolate; `current/register/focus/depth/refresh/keepClear/windows/others/closeAll/overlays/ceiling/minimizeOthers/geometry/remember/configure` |
| `Focus` | `scope(root, { initial?, autoFocus?, restore?, trap?, contains? })` (`.focus()/.restore()/:Destroy()`), `within(root, opts?)`, `roving(container?, opts)` (`opts.items`; `withTextBox` supports `processed`), `blankSelectionImage()` |
| `CoreGui` | `hide(req) -> () -> ()` (**`true` = hide**; `chat = true` toggles `TextChatService`; releasing `resetButton` drops a custom `ResetButtonCallback`); refcounted, scope-cleaned; frozen `state/hidden` `Node`s; `releaseAll()/resync()` |
| `Hotkeys` | `bind(combo, fn, opts?) -> Binding` (`"Mod+K"` Ctrl/Meta; `when` uses `Flux.raw`; `target` scopes `PluginGui`); `parse/format/label/image/matches/list/suspend/suspended/trigger/typing/count`; `fromBinding/formatBinding/applyBinding`. Combos/`held` frozen; unknown-key check needs engine |
| `TouchControls` / `Ticker` | `TouchControls` tracks `TouchGui`/`InputBinding.UIButton`/keyboard (`areas/areasNow/keyboard/keyboardNow/origin`; hide via `CoreGui`). `Ticker` (`frame`, `render` on `PreRender`, `every` via `Clock.slot()`, `active`) |

### Interaction and Layout

| Module | APIs and Traps |
|---|---|
| `Pressable` | `new(target, opts)` (`onPress/onLongPress`; `holdRepeat` overrides `onLongPress`; `syncInteractable?` default `false`; sets `InputSink = Activate`; `HitTargetMode = "auto" \| "compact" \| boolean`, compact 32px, touch 48px); `secondary(target, { onSecondary, longPress?, disabled? }) -> () -> ()`; `of/provide/configured/emitFeedback/target`, lazy `hitArea` (`Node<TextButton?>`) |
| `Interact` | `hover/press/selected/focused/pointIn/sunk/covered/isViewport2D` (honors ancestor `Interactable`) |
| `Input` / `Pointer` | `Input`: `watchPluginGui/onInputBegan/onInputEnded/onWindowFocusReleased/onSelectedChanged/onChatFocusChanged/isKeyDown`, `isTyping` (ignores `TextEditable == false`), `typing/focusedTextBox/focusedTextBoxNow/chatFocused/chatFocusedNow`. `Pointer`: `SLOP = 10`, `isPrimary/follow` |
| `Drag` / `Swipe` | `Drag.new(opts)` + `drag.attach(target) -> detach` (`snap = 24`, edges `left/right/top/bottom`); `Swipe.new/of` |
| `Adjust` | `drag(opts) -> { dragging, Destroy }`; `keys(selected, onStep, opts?) -> () -> ()` |
| `Popper` | **`Popper.compute(opts)`** (not `.place`), **`Popper.attach(anchor, el, opts?)`** (lazy `.anchorVisible`), `viewport(el)`. Auto-sizing: bind `AnchorPoint = pop.anchorPoint`, `Position = pop.anchored` |
| `Geometry` / `LayoutReady` | `Geometry`: `scaleOf/track/measure` (`UIScale`), `viewport/viewportNow` (`LayerCollector`), `sync/onSync/bindScale`. `LayoutReady`: `new(el, onReady, opts?) -> () -> ()`, `reveal(el, open?, opts?) -> Node<boolean>`, `registerGate` |
| `Virtualizer` | **`Virtualizer.mount(scroller, opts)`** (not `.new`), `layout/range/scrollOffset`. Requires **either** `size` (uniform, O(1)) **or** `rowSize: (row) -> number` (O(N)); opt `maxPool`. `render(index: Node<number?>)` gets `nil` when pooled; `key` needs a `count` getter over the list; falsy `anchorPrepend` for bottom-append |
| `Visible` / `TextMeasure` | `Visible.{new, now, onScreen, clipRect, inClip, clipped, once}` (opt `root`); `TextMeasure.{bounds, guess, peek, node, width, maxWidth, clear}` (`maxWidth` takes `string \| TextMeasureEntry` arrays, merging entry `options` onto shared) |

### State, Handles, and Types

- **`Controllable`**: `value(props, fallback)`, `field(props, "checked", false)` (`checked/defaultChecked/onCheckedChange`; literal key required, else use `value`), `open(opts)` (`open/controlled/setOpen/close/toggle`; accepts `Model<boolean>`/`Model<boolean?>`, writes booleans), `draft(opts)` (`text/editing/set/focus/commit/reset/Destroy`), `list.{of, has, order, remove, toggle}`.
- **`Handles`**: `Handles.new<K, V>()` drops entries on `Destroying`. Use `isEmpty(h)/clear(h)`, not `next(h)` or `table.clear(h)` (`onDestroying`).
- **`LookupCache`**: `new(capacity?, onEvict?)` (`once(key, finder)` shares in-flight calls, never caches; `get/set/size/clear`; scope-owned `watch` and `keep(key)` (pin)).
- **Types:** Handles share their module's name (`Drag`). `AdjustDrag, AdjustDragOptions, AdjustKeyOptions, ControllableProps, ControllableOpen, ControllableOpenProps, Draft, DraftOptions, ListValue, ListOptions, CoreGuiRequest, CoreGuiSnapshot, DismissableLayerOptions, DismissReason, DismissableFocus, DragOptions, DragEdge, FocusScope, FocusScopeOptions, FocusWithin, FocusWithinOptions, RovingFocus, RovingFocusOptions, RovingOrientation, Hotkey, HotkeyOptions, HotkeyCombo, HotkeyEntry, InputBindingLike, InputCallback, SelectedCallback, FocusLostCallback, ChatFocusCallback, HoverOptions, LayerName, LayerOptions, LayerEdges, LayerProvideOptions, LayerReserve, LayerFill, LayerFullscreenBounds, LayoutReadyOptions, OverlayGroup, OverlayHoldModalOptions, OverlayFloatOptions, OverlayCloseFloatsOptions, PointerAxis, PointerFollowOptions, PopperPlacement, PopperRect, PopperSize, PopperSide, PopperAlign, PopperOptions, PopperAttachOptions, PopperAttached, PressableOptions, PressableConfig, FeedbackEvent, HitTargetMode, HitAreaTarget, SecondaryOptions, SwipeOptions, SwipeDirection, SwipeAxis, TextMeasureOptions, TextMeasureEntry, TickerStop, TouchArea, VirtualizerAlign, VirtualizerLayoutOptions, VirtualizerMountOptions, VirtualizerOptions, VirtualizerLayout, VirtualizerRange, WindowGeometry, WindowEntry, WindowClear, WindowManagerConfig, WindowManagerInstance`.

```luau
--!strict
const P = require(ReplicatedStorage.FluxPrimitives)
const Flux, open = P.Flux, P.Flux.signal(false)
Flux.mount(function()
	const btn = Flux.new "TextButton" { Text = "Menu" }
	P.Pressable.new(btn, { onPress = function() open:set(not open:peek()) end })
	return { btn, P.LayerHost.portal("popover", Flux.show(open, function()
		const panel = Flux.new "Frame" {}
		P.DismissableLayer.new(panel, { inside = { btn }, onDismiss = function() open:set(false) end })
		return panel
	end)) }
end, playerGui)
```

## `FluxInspect`

`Instance` reflection, adapters, and codecs.

| Module | Exports and Traps |
|---|---|
| `InstanceTree` | `adapter({ root, properties?, canEdit?, active?, ... })` (`:Destroy()`, `Destroying`-cleaned); out-of-root IDs read-only. `canEdit` + root guards cover `rename/move/delete/paste` and default onto inline `properties` (custom factories/handlers bypass); `setActive(false)` pauses polling. `ROOT/GONE`, `SEARCH_LIMIT = 5000`. `search(q, opts?)` sync; `searchAsync(q, opts?)` yields every 2000 rows or 2.5 ms (**throws if `isTracking()`**); both take `SearchOptions` (`{ limit?, live? }`) -> `(nodes, capped)`. `onSelect(ids)` keeps searched ids valid. Required: `roots/children/searchVersion/path/sort/watch/watchDelta/setSearchPaused/instance/id/refresh/setActive`; optional: `hidden/icon/rename/move/delete/paste/copy/canEdit/properties` |
| `InstanceProperties` | `adapter(opts)` `ReflectionService` (`:Destroy()`, `ValueTypes.Value`), `reflect/valueType/PARENT/RANGES/HIDDEN_CATEGORIES`. Mutations (`set/setAttribute/renameAttribute/addTag/removeTag`) take `ids: { string }` -> `(boolean, string?)`; `Parent` -> `(false, PARENT)`; defaults enforce `locked/writable/canEdit`. Polls `WATCH_LIMIT = 20` FIFO |
| `ValueTypes` | `parse(text, vt, cur?)` (`cur` keeps hidden precision; floats take `inf`), `format/default/equal/parts/flagKind/typeFor/typeOf/codec/editable/typed/enumOf/itemsOf/exactly/numbers/number/color/fontName/fontOf/assetUri/content/physicsStart/ATTRIBUTE_KINDS`, `CFrame.{isFinite, lookAt, withPosition, withOrientation, withLook, withRight, withUp, orthonormalize}`. Luau: `parse/default/editable/typed/format/color`, `content` via `Compat.Content`; `physicsStart`/`fontOf` need Roblox |
| `ExplorerTypes` | Sentinels (`ROOT/ATTRIBUTES/TAGS/GONE`), `NAME_LIMIT = 100`, `arrange/merge/group` (40 `CATEGORIES`), `validateAttributeName`. Uses `ValueTypes.Value` and `Destroy: ((self: any) -> ())?` |

**Types:** `Value, AssetKind, Bounds, ValueTypeOptions, ValueType, Codec, Parts, Flags, ExplorerNode, TreeDelta, SearchOptions, ExplorerAdapterBase, ExplorerAdapter, ArrangeOptions, PropertyInfo, PropertyAdapterBase, PropertyAdapter, PropertySectionGroup, AttributeNameStrings, InstanceTreeOptions, InstanceTreeAdapter, InstancePropertiesTreeOptions, InstancePropertiesOptions, InstancePropertiesAdapter`.
