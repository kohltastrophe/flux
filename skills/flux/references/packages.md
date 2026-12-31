# Packages (`FluxPrimitives` and `FluxInspect`)

Both share one `Flux` singleton (`FluxPrimitives.Flux` / `FluxInspect.Flux`). Keep modules as siblings.

- **Wally:** `Flux = "kohltastrophe/flux@0.7.0"`, `FluxPrimitives = "kohltastrophe/flux-primitives@0.7.0"`, `FluxInspect = "kohltastrophe/flux-inspect@0.7.0"`.
- **pesde:** `pesde add wally#kohltastrophe/flux`, `flux-primitives`, `flux-inspect`.
- **Conventions:** Barrels export `Flux` and package types (`Testing` internal). Import `Node`, `Reactive`, `State`, `Signal`, `Portal` from core Flux. Handles use `:Destroy()` (`Flux.Cleanable`).

## `FluxPrimitives`

### Coordinators

| Module | APIs and Traps |
|---|---|
| `LayerHost` | 11 `LayerName` tiers (`base/sticky/window/dropdown/topbar/scrim/modal/popover/toast/tooltip/drag`; `scrim`/`modal` full-bleed). `portal(layer, children)`, `get/backdrop` (`Frame`), `provide(rootOrConfig, fn, ...)`, `hostOf/provideBase/currentRoot/scopedRoot/currentBase/topbar/fullscreenBounds/viewport/LAYERS`; nodes `root/insets/reserve/margin/scale/fill` (`base` >= 3) |
| `DismissableLayer` | `new(el, { onDismiss, anchor?, outsidePress?, escape?, inside?, passThrough?, blockPointer?, focus? })` (`.active/.dismiss()/:Destroy()`; yields Escape to `Hotkeys` `priority > 0`); `of/depth/dismissTop` |
| `Overlay` | `hold(open, attach)`, `modal(open, surface, opts)`, `whenGone(elNode, fn)` (all return `() -> ()`), `float(owner, close, opts?)`, `closeFloats(over, opts?)`, `group/provideGroup/currentGroup/joinGroup/countModal/openStamp/modalOpen/foremostModal` |
| `WindowManager` | Context-scoped `.focused/.version/.clearing` (`current()`). `new/provide`; reactive `Entry` (auto-`Visible.new`/`ZIndex`, `blockPointer`); `attachDrag(id?, el, opts?) -> Drag`; `register/focus/depth/refresh/keepClear/windows/others/closeAll/overlays/ceiling/minimizeOthers/geometry/remember/configure` |
| `Focus` | `scope(root, opts?)` (`scopeOf`), `within(root, opts?)` (`withinOf`), `roving(container?, opts?)` (`rovingOf`; opt reactive `items`, hold-repeat, partial grid rows), `blankSelectionImage()` |
| `CoreGui` | `hide(req) -> () -> ()` (**`true` = hide**; opt `when`; `chat = true` toggles `TextChatService`; `resetButton: boolean \| BindableEvent`); `setResetCallback(cb?)`; frozen `state/hidden` `Node`s; `releaseAll/resync` |
| `Hotkeys` | `bind(combo, fn, opts?) -> Binding` (static/reactive `combo`; `"Mod"` -> `"Cmd"` on macOS; `when` uses `Flux.raw`; `target` scopes `PluginGui`); `entries` `Node`; `willHandle`; `parse/format/label/image/matches/list/suspend/suspended/trigger/typing/count`; `fromBinding/formatBinding/applyBinding` |
| `TouchControls` / `Ticker` | `TouchControls`: `areas/keyboard` `Node`s + `areasFor/keyboardFor/areasNow/keyboardNow/origin`. `Ticker`: `frame(fn, opts?)`, `render(fn, opts?)`, `every(s, fn, opts?)`, `active` |

### Interaction and Layout

| Module | APIs and Traps |
|---|---|
| `Pressable` | `new(target, opts?)` (any `GuiObject`; `onPress/onLongPress`; `holdRepeat` overrides `onLongPress`; `hitArea = "auto" \| "compact" \| number` or `Pressable.hitArea`); `secondary(target, opts) -> () -> ()`; `of/provide/configured/emitFeedback/target/hitArea` |
| `Interact` | `hover/press/selected/focused/pointIn/sunk/covered/isViewport2D` |
| `Input` / `Pointer` | `Input`: `watchPluginGui/onInputBegan/onInputEnded/onWindowFocusReleased/onSelectedChanged/onChatFocusChanged/isKeyDown/isTyping/selectedObjectNow`, `typing/focusedTextBox/focusedTextBoxNow/chatFocused/chatFocusedNow`. `Pointer`: `SLOP = 10` (`UIScale`-scaled), `isPrimary/follow` (`slop?`) |
| `Drag` / `Swipe` | `Drag.new(el, opts?)` (`Drag.of(el)`; `bounds = "parent" \| "viewport" \| GuiBase2d \| DragRect \| false`, `snap = false` default, `Pointer.SLOP`, auto-binds `Position = drag.udim2`); `Swipe.new/of` (`allowMouse = true` default, `UIScale`-normalized, `onRelease(vel, delta, swiped)`) |
| `Adjust` | `slider(track, opts?) -> AdjustSlider`; `pad(area, opts?) -> AdjustPad`; `drag(opts) -> AdjustDrag` (`onMove(ratio, offset, pos)`); `keys(selected, onStep, opts?) -> () -> ()` (hold-repeat + Home/End/PageUp/PageDown) |
| `Popper` | **`Popper.compute(opts)`** (not `.place`), **`Popper.new(anchor, el, opts?)`** (`Popper.of(el)`, lazy `.anchorVisible`, `blockPointer = true` default), `viewport(el)`. Auto-sizing: `AnchorPoint = pop.anchorPoint`, `Position = pop.anchored` |
| `Geometry` / `LayoutReady` | `Geometry`: `scaleOf/track/measure` (`UIScale`), `viewport/viewportNow` (unscaled), `sync/onSync/bindScale`. `LayoutReady`: `new(el, onReady, opts?)`, `reveal(el, open?, opts?) -> Node<boolean>`, `registerGate` |
| `Virtualizer` | **`Virtualizer.new(scroller, opts)`** & **`Virtualizer.each(scroller, items, opts)`** (`Virtualizer.of`), `layout/range/scrollOffset`. Requires **either** `size` (O(1)) **or** `rowSize`; opt `maxPool`. Pooled `index: Node<number>` (and `each` `item: Node<T>`) keep last value while hidden |
| `Visible` / `TextMeasure` | `Visible.{new, now, onScreen, clipRect, inClip, clipped, once}`; `TextMeasure.{bounds, guess, peek, node, width, maxWidth, from, clear}` (`font: Font \| Enum.Font`, `rich` `<br>`/entity guess, `string \| TextMeasureEntry` `maxWidth`) |

### State, Handles, and Types

- **`Controllable`**: `value(props, fallback)`, `field(props, "checked", false)` (literal key), `open(opts)`, `draft(opts)` (`.attach(tb, opts?)`) & `textBox(tb, opts)`, generic `list.{of, has, order, remove, toggle}`.
- **`Handles`**: `Handles.new<K, V>()` drops entries on `Destroying`. Use `isEmpty/forEach/clear`, not `next`/`table.clear` (`onDestroying`).
- **`LookupCache`**: `new(capacity?, onEvict?)` (`fetch` caches; `once` shares in-flight; `read` tracks & pins in `computed`/`effect`; `get/set/size/clear/watch/keep`).
- **Types:** `AdjustDrag, AdjustDragOptions, AdjustKeyOptions, AdjustSlider, AdjustSliderOptions, AdjustPad, AdjustPadOptions, Controllable, ControllableProps, ControllableOpen, ControllableOpenProps, Draft, DraftOptions, DraftAttachOptions, ListValue, ListOptions, CoreGuiRequest, CoreGuiSnapshot, DismissableLayer, DismissableLayerOptions, DismissReason, DismissableFocus, Drag, DragOptions, DragEdge, DragAxis, DragRect, DragBounds, DragKeepClear, FocusScope, FocusScopeOptions, FocusWithin, FocusWithinOptions, RovingFocus, RovingFocusOptions, RovingOrientation, Handles, Hotkey, HotkeyOptions, HotkeyCombo, HotkeyEntry, InputBindingLike, InputCallback, SelectedCallback, FocusLostCallback, ChatFocusCallback, HoverOptions, LayerName, LayerOptions, LayerEdges, LayerProvideOptions, LayerReserve, LayerFill, LayerFullscreenBounds, LayoutReadyOptions, LookupCache, OverlayGroup, OverlayModalOptions, OverlayFloatOptions, OverlayCloseFloatsOptions, PointerAxis, PointerFollowOptions, Popper, PopperOptions, PopperComputeOptions, PopperPlacement, PopperRect, PopperSize, PopperSide, PopperAlign, Pressable, PressableOptions, PressableConfig, FeedbackEvent, HitTargetMode, HitAreaTarget, SecondaryOptions, Swipe, SwipeOptions, SwipeDirection, SwipeAxis, TextMeasureOptions, TextMeasureEntry, TickerStop, TickerOptions, TouchArea, Virtualizer, VirtualizerAlign, VirtualizerLayoutOptions, VirtualizerMountOptions, VirtualizerOptions, VirtualizerEachMountOptions, VirtualizerEachOptions, VirtualizerLayout, VirtualizerRange, WindowGeometry, WindowEntry, WindowDragOptions, WindowClear, WindowManagerConfig, WindowManagerInstance`.

```luau
--!strict
const P = require(ReplicatedStorage.FluxPrimitives)
const Flux, open = P.Flux, P.Flux.signal(false)
Flux.mount(function()
	const btn = Flux.new "TextButton" { Text = "Menu" }
	P.Pressable.new(btn, { onPress = function() open:set(not open:peek()) end })
	return { btn, P.LayerHost.portal("popover", Flux.show(open, function()
		const panel = Flux.new "Frame" {}
		P.DismissableLayer.new(panel, { anchor = btn, onDismiss = function() open:set(false) end })
		return panel
	end)) }
end, playerGui)
```

## `FluxInspect`

| Module | Exports and Traps |
|---|---|
| `InstanceTree` | `adapter({ root, properties?, canEdit?, active?, ... })` (`:Destroy()`, `Destroying`-cleaned); out-of-root IDs read-only. `canEdit` + root guards cover `rename/move/delete/paste` and default onto inline `properties`; `setActive(false)` pauses polling. `ROOT/GONE`, `SEARCH_LIMIT = 5000`. `search(q, opts?)` sync; `searchAsync(q, opts?)` yields (**throws if `isTracking()`**); `SearchOptions` -> `(nodes, capped)`. `onSelect(ids)` keeps searched ids valid. Required: `roots/children/searchVersion/path/sort/watch/watchDelta/setSearchPaused/instance/id/refresh/setActive`; opt: `hidden/icon/rename/move/delete/paste/copy/canEdit/properties` |
| `InstanceProperties` | `adapter(opts)` `ReflectionService` (`:Destroy()`, `ValueTypes.Value`), `reflect/valueType/PARENT/RANGES/HIDDEN_CATEGORIES`. Mutations (`set/setAttribute/renameAttribute/addTag/removeTag`) take `ids: { string }` -> `(boolean, string?)`; `Parent` -> `(false, PARENT)`. Polls `WATCH_LIMIT = 20` FIFO |
| `ValueTypes` | `parse(text, vt, cur?)` (`cur` keeps precision; floats take `inf`), `format/default/equal/parts/flagKind/typeFor/typeOf/codec/editable/typed/enumOf/itemsOf/exactly/numbers/number/color/fontName/fontOf/assetUri/content/physicsStart/ATTRIBUTE_KINDS`, `CFrame.{isFinite, lookAt, withPosition, withOrientation, withLook, withRight, withUp, orthonormalize}` |
| `ExplorerTypes` | `ROOT/ATTRIBUTES/TAGS/GONE`, `NAME_LIMIT = 100`, `arrange/merge/group` (40 `CATEGORIES`), `validateAttributeName`, `ValueTypes.Value`, `Destroy: ((self: any) -> ())?` |

**Types:** `Value, AssetKind, Bounds, ValueTypeOptions, ValueType, Codec, Parts, Flags, ExplorerNode, TreeDelta, SearchOptions, ExplorerAdapterBase, ExplorerAdapter, ArrangeOptions, PropertyInfo, PropertyAdapterBase, PropertyAdapter, PropertySectionGroup, AttributeNameStrings, InstanceTreeOptions, InstanceTreeAdapter, InstancePropertiesTreeOptions, InstancePropertiesOptions, InstancePropertiesAdapter`.
