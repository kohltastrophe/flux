--!strict
--!optimize 2
--[[
FluxPrimitives: headless UI primitives and shared Roblox coordinators for Flux.

```luau
const press = FluxPrimitives.Pressable.new(button, { onPress = save })
```

[Open Documentation](https://flux.kohl.gg/guide/packages/primitives)
]]

const Adjust = require("@self/Adjust")
const Controllable = require("@self/Controllable")
const CoreGui = require("@self/CoreGui")
const DismissableLayer = require("@self/DismissableLayer")
const Drag = require("@self/Drag")
const Flux = require("@self/Flux")
const Focus = require("@self/Focus")
const Geometry = require("@self/Geometry")
const Handles = require("@self/Handles")
const Hotkeys = require("@self/Hotkeys")
const Input = require("@self/Input")
const Interact = require("@self/Interact")
const LayerHost = require("@self/LayerHost")
const LayoutReady = require("@self/LayoutReady")
const LookupCache = require("@self/LookupCache")
const Overlay = require("@self/Overlay")
const Pointer = require("@self/Pointer")
const Popper = require("@self/Popper")
const Pressable = require("@self/Pressable")
const Swipe = require("@self/Swipe")
const TextMeasure = require("@self/TextMeasure")
const Ticker = require("@self/Ticker")
const TouchControls = require("@self/TouchControls")
const Virtualizer = require("@self/Virtualizer")
const Visible = require("@self/Visible")
const WindowManager = require("@self/WindowManager")

--[[
Drag handle returned by `Adjust.drag`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#adjustdrag)
]]
export type AdjustDrag = Adjust.Drag
--[[
Pointer drag options accepted by `Adjust.drag`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#adjustdragoptions)
]]
export type AdjustDragOptions = Adjust.DragOptions
--[[
Keyboard/gamepad step options accepted by `Adjust.keys`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#adjustkeyoptions)
]]
export type AdjustKeyOptions = Adjust.KeyOptions
--[[
1D slider controller handle returned by `Adjust.slider`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#adjustslider)
]]
export type AdjustSlider = Adjust.Slider
--[[
Options accepted by `Adjust.slider`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#adjustslideroptions)
]]
export type AdjustSliderOptions = Adjust.SliderOptions
--[[
2D value-pad controller handle returned by `Adjust.pad`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#adjustpad)
]]
export type AdjustPad = Adjust.Pad
--[[
Options accepted by `Adjust.pad`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#adjustpadoptions)
]]
export type AdjustPadOptions = Adjust.PadOptions
--[[
Reactive controllable state handle returned by `Controllable.value` and `Controllable.field`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#controllable)
]]
export type Controllable<T> = Controllable.Controllable<T>
--[[
Prop descriptor accepted by `Controllable.value`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#controllableprops)
]]
export type ControllableProps<T> = Controllable.Props<T>
--[[
Boolean open-state handle returned by `Controllable.open`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#controllableopen)
]]
export type ControllableOpen = Controllable.Open
--[[
Prop descriptor accepted by `Controllable.open`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#controllableopenprops)
]]
export type ControllableOpenProps = Controllable.OpenProps
--[[
Draft text controller handle returned by `Controllable.draft` and `Controllable.textBox`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#draft)
]]
export type Draft = Controllable.Draft
--[[
Options accepted by `Controllable.draft`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#draftoptions)
]]
export type DraftOptions = Controllable.DraftOptions
--[[
`TextBox` attachment options accepted by `Draft.attach` and `Controllable.textBox`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#draftattachoptions)
]]
export type DraftAttachOptions = Controllable.DraftAttachOptions
--[[
Single or multi-selection value (`T | { T } | nil`) manipulated by `Controllable.list`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#listvalue)
]]
export type ListValue<T = string> = Controllable.ListValue<T>
--[[
Selection rules accepted by `Controllable.list` helpers.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#listoptions)
]]
export type ListOptions<T = string> = Controllable.ListOptions<T>
--[[
CoreGui hide request descriptor accepted by `CoreGui.hide`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#coreguirequest)
]]
export type CoreGuiRequest = CoreGui.Request
--[[
Immutable snapshot of hidden CoreGui elements exposed by `CoreGui.state`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#coreguisnapshot)
]]
export type CoreGuiSnapshot = CoreGui.Snapshot
--[[
Layer handle returned by `DismissableLayer.new`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#dismissablelayer)
]]
export type DismissableLayer = DismissableLayer.Layer
--[[
Options accepted by `DismissableLayer.new`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#dismissablelayeroptions)
]]
export type DismissableLayerOptions = DismissableLayer.Options
--[[
Trigger reason (`"outside" | "escape"`) passed to `DismissableLayerOptions.onDismiss`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#dismissreason)
]]
export type DismissReason = DismissableLayer.Reason
--[[
Focus configuration accepted by `DismissableLayer.new`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#dismissablefocus)
]]
export type DismissableFocus = DismissableLayer.Focus
--[[
Drag controller handle returned by `Drag.new`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#drag)
]]
export type Drag = Drag.Drag
--[[
Options accepted by `Drag.new`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#dragoptions)
]]
export type DragOptions = Drag.Options
--[[
Screen edge (`"left" | "right" | "top" | "bottom"`) a dragged element parks against.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#dragedge)
]]
export type DragEdge = Drag.Edge
--[[
Axis constraint (`"x" | "y" | "both"`) accepted by `Drag.new`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#dragaxis)
]]
export type DragAxis = Drag.Axis
--[[
Explicit parent-local clamping rectangle `{ x, y, width, height }` accepted by `Drag.new`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#dragrect)
]]
export type DragRect = Drag.Rect
--[[
Clamping boundary descriptor (`"parent" | "viewport" | GuiBase2d | DragRect | false`) accepted by `Drag.new`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#dragbounds)
]]
export type DragBounds = Drag.Bounds
--[[
Keep-clear region (`GuiObject` or `{ object?, position, size, visible? }`) avoided on settle by `Drag.new`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#dragkeepclear)
]]
export type DragKeepClear = Drag.KeepClear
--[[
Focus scope handle returned by `Focus.scope`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#focusscope)
]]
export type FocusScope = Focus.ScopeHandle
--[[
Options accepted by `Focus.scope`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#focusscopeoptions)
]]
export type FocusScopeOptions = Focus.ScopeOptions
--[[
Region focus handle returned by `Focus.within`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#focuswithin)
]]
export type FocusWithin = Focus.WithinHandle
--[[
Options accepted by `Focus.within`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#focuswithinoptions)
]]
export type FocusWithinOptions = Focus.WithinOptions
--[[
Roving-focus controller handle returned by `Focus.roving`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#rovingfocus)
]]
export type RovingFocus = Focus.RovingHandle
--[[
Options accepted by `Focus.roving`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#rovingfocusoptions)
]]
export type RovingFocusOptions = Focus.RovingOptions
--[[
Keyboard navigation orientation (`"vertical" | "horizontal" | "both"`) accepted by `Focus.roving`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#rovingorientation)
]]
export type RovingOrientation = Focus.RovingOrientation
--[[
Instance-keyed handle registry returned by `Handles.new`, automatically dropping entries on `Destroying`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#handles)
]]
export type Handles<K, V> = Handles.Handles<K, V>
--[[
Registered shortcut handle returned by `Hotkeys.bind`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#hotkey)
]]
export type Hotkey = Hotkeys.Binding
--[[
Options accepted by `Hotkeys.bind`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#hotkeyoptions)
]]
export type HotkeyOptions = Hotkeys.Options
--[[
Parsed key-combination descriptor from `Hotkeys.parse`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#hotkeycombo)
]]
export type HotkeyCombo = Hotkeys.Combo
--[[
Registered shortcut entry exposed by `Hotkeys` introspection.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#hotkeyentry)
]]
export type HotkeyEntry = Hotkeys.Entry
--[[
Roblox `InputBinding` or structural binding table accepted by `Hotkeys.fromBinding`, `formatBinding`, and `applyBinding`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#inputbindinglike)
]]
export type InputBindingLike = Hotkeys.InputBindingLike
--[[
Callback signature accepted by `Input.onInputBegan` and related listeners.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#inputcallback)
]]
export type InputCallback = Input.InputCallback
--[[
Callback signature accepted by `Input.onSelectedChanged`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#selectedcallback)
]]
export type SelectedCallback = Input.SelectedCallback
--[[
Callback signature accepted by `Input.onWindowFocusReleased`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#focuslostcallback)
]]
export type FocusLostCallback = Input.FocusLostCallback
--[[
Callback signature accepted by `Input.onChatFocusChanged`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#chatfocuscallback)
]]
export type ChatFocusCallback = Input.ChatFocusCallback
--[[
Hover behavior options accepted by `Interact.hover`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#hoveroptions)
]]
export type HoverOptions = Interact.HoverOptions
--[[
Named overlay layer tier (`"base"` through `"drag"`) managed by `LayerHost`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#layername)
]]
export type LayerName = LayerHost.LayerName
--[[
Host layer options accepted by `LayerHost`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#layeroptions)
]]
export type LayerOptions = LayerHost.Options
--[[
Viewport edge inset record `{ left, top, right, bottom }` used by `LayerHost`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#layeredges)
]]
export type LayerEdges = LayerHost.Edges
--[[
Provider options accepted by `LayerHost.provide`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#layerprovideoptions)
]]
export type LayerProvideOptions = LayerHost.ProvideOptions
--[[
Reserved screen inset margins `{ top, bottom, left, right }` passed to `LayerHost.reserve`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#layerreserve)
]]
export type LayerReserve = LayerHost.Reserve
--[[
Full-layer fill frame geometry `{ position, size, inset }` computed by `LayerHost`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#layerfill)
]]
export type LayerFill = LayerHost.Fill
--[[
Topbar-aware fullscreen viewport bounds returned by `LayerHost.fullscreenBounds`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#layerfullscreenbounds)
]]
export type LayerFullscreenBounds = LayerHost.FullscreenBounds
--[[
Options accepted by `LayoutReady.reveal`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#layoutreadyoptions)
]]
export type LayoutReadyOptions = LayoutReady.Options
--[[
Shared reactive lookup cache handle returned by `LookupCache.new`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#lookupcache)
]]
export type LookupCache<K, V> = LookupCache.Cache<K, V>
--[[
Overlay group handle returned by `Overlay.group`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#overlaygroup)
]]
export type OverlayGroup = Overlay.Group
--[[
Options accepted by `Overlay.modal`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#overlaymodaloptions)
]]
export type OverlayModalOptions = Overlay.ModalOptions
--[[
Options accepted by `Overlay.float`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#overlayfloatoptions)
]]
export type OverlayFloatOptions = Overlay.FloatOptions
--[[
Options accepted by `Overlay.closeFloats`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#overlayclosefloatsoptions)
]]
export type OverlayCloseFloatsOptions = Overlay.CloseFloatsOptions
--[[
Axis constraint (`"x" | "y"`) accepted by `Pointer.follow`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#pointeraxis)
]]
export type PointerAxis = Pointer.Axis
--[[
Options accepted by `Pointer.follow`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#pointerfollowoptions)
]]
export type PointerFollowOptions = Pointer.FollowOptions
--[[
Reactive floating placement handle returned by `Popper.new`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#popper)
]]
export type Popper = Popper.Popper
--[[
Reactive positioning options accepted by `Popper.new`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#popperoptions)
]]
export type PopperOptions = Popper.Options
--[[
Stateless positioning options accepted by `Popper.compute`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#poppercomputeoptions)
]]
export type PopperComputeOptions = Popper.ComputeOptions
--[[
Computed floating element placement `{ x, y, side, align, arrow, fits }` returned by `Popper`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#popperplacement)
]]
export type PopperPlacement = Popper.Placement
--[[
2D rectangle `{ x, y, width, height }` used by `Popper`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#popperrect)
]]
export type PopperRect = Popper.Rect
--[[
2D size `{ width, height }` used by `Popper`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#poppersize)
]]
export type PopperSize = Popper.Size
--[[
Anchor side (`"top" | "bottom" | "left" | "right"`) accepted by `Popper`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#popperside)
]]
export type PopperSide = Popper.Side
--[[
Alignment along the anchor side (`"start" | "center" | "end"`) accepted by `Popper`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#popperalign)
]]
export type PopperAlign = Popper.Align
--[[
Button interaction handle returned by `Pressable.new`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#pressable)
]]
export type Pressable = Pressable.Pressable
--[[
Options accepted by `Pressable.new`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#pressableoptions)
]]
export type PressableOptions<T = GuiObject> = Pressable.Options<T>
--[[
Ambient configuration table accepted by `Pressable.provide`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#pressableconfig)
]]
export type PressableConfig = Pressable.Config
--[[
Sound/haptic feedback event passed to `onFeedback` callbacks.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#feedbackevent)
]]
export type FeedbackEvent = Pressable.FeedbackEvent
--[[
Hit-area dimension descriptor accepted by `Pressable` hit-target helpers.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#hitareatarget)
]]
export type HitAreaTarget = Pressable.HitAreaTarget
--[[
Hit-target padding mode (`"auto" | "compact" | boolean`) accepted by `Pressable`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#hittargetmode)
]]
export type HitTargetMode = Pressable.HitTargetMode
--[[
Options accepted by `Pressable.secondary`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#secondaryoptions)
]]
export type SecondaryOptions = Pressable.SecondaryOptions
--[[
Swipe recognizer handle returned by `Swipe.new`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#swipe)
]]
export type Swipe = Swipe.Swipe
--[[
Options accepted by `Swipe.new`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#swipeoptions)
]]
export type SwipeOptions = Swipe.Options
--[[
Detected swipe direction (`"left" | "right" | "up" | "down"`).

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#swipedirection)
]]
export type SwipeDirection = Swipe.Direction
--[[
Allowed swipe axes (`"x" | "y" | "both"`) accepted by `Swipe.new`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#swipeaxis)
]]
export type SwipeAxis = Swipe.Axis
--[[
Text measurement options accepted by `TextMeasure`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#textmeasureoptions)
]]
export type TextMeasureOptions = TextMeasure.Options
--[[
Per-item text and optional typography override accepted by `TextMeasure.maxWidth`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#textmeasureentry)
]]
export type TextMeasureEntry = TextMeasure.Entry
--[[
Disconnect callback returned by `Ticker.frame`, `Ticker.render`, and `Ticker.every`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#tickerstop)
]]
export type TickerStop = Ticker.Stop
--[[
Anchor and activity options accepted by `Ticker.frame`, `Ticker.render`, and `Ticker.every`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#tickeroptions)
]]
export type TickerOptions = Ticker.Options
--[[
Screen-pixel bounding rectangle `{ left, top, right, bottom }` exposed by `TouchControls`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#toucharea)
]]
export type TouchArea = TouchControls.Area
--[[
Virtualized list/grid handle returned by `Virtualizer.new` and `Virtualizer.each`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#virtualizer)
]]
export type Virtualizer = Virtualizer.Virtualizer
--[[
Scroll alignment target (`"start" | "center" | "end" | "nearest"`) accepted by `Virtualizer` scroll helpers.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#virtualizeralign)
]]
export type VirtualizerAlign = Virtualizer.Align
--[[
Stateless layout calculation options accepted by `Virtualizer.layout`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#virtualizerlayoutoptions)
]]
export type VirtualizerLayoutOptions = Virtualizer.LayoutOptions
--[[
Shared configuration shape parameterized by uniform `Size` or variable `RowSize` for `VirtualizerOptions`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#virtualizermountoptions)
]]
export type VirtualizerMountOptions<Size, RowSize> = Virtualizer.MountOptions<Size, RowSize>
--[[
Reactive virtualizer options accepted by `Virtualizer.new`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#virtualizeroptions)
]]
export type VirtualizerOptions = Virtualizer.Options
--[[
Shared configuration shape parameterized by item `T`, uniform `Size`, or variable `RowSize` for `VirtualizerEachOptions`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#virtualizereachmountoptions)
]]
export type VirtualizerEachMountOptions<T, Size, RowSize> = Virtualizer.EachMountOptions<T, Size, RowSize>
--[[
Reactive item-list virtualizer options accepted by `Virtualizer.each`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#virtualizereachoptions)
]]
export type VirtualizerEachOptions<T> = Virtualizer.EachOptions<T>
--[[
Computed list/grid layout metrics returned by `Virtualizer.layout`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#virtualizerlayout)
]]
export type VirtualizerLayout = Virtualizer.Layout
--[[
1-based inclusive index span `{ first, last }` of materialized items in `Virtualizer`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#virtualizerrange)
]]
export type VirtualizerRange = Virtualizer.Range
--[[
Persisted window position, size, and maximized state record used by `WindowManager`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#windowgeometry)
]]
export type WindowGeometry = WindowManager.Geometry
--[[
Registered window descriptor accepted by `WindowManager.register`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#windowentry)
]]
export type WindowEntry = WindowManager.Entry
--[[
Window drag attachment options accepted by `WindowManager.attachDrag`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#windowdragoptions)
]]
export type WindowDragOptions = WindowManager.DragOptions
--[[
Keep-clear region record exposed by `WindowManager.clearing`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#windowclear)
]]
export type WindowClear = WindowManager.Clear
--[[
Geometry persistence configuration accepted by `WindowManager.configure`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#windowmanagerconfig)
]]
export type WindowManagerConfig = WindowManager.Config
--[[
Window coordinator instance type returned by `WindowManager.new`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#windowmanagerinstance)
]]
export type WindowManagerInstance = WindowManager.Manager

const FluxPrimitives = table.freeze({
	--[[
	Shared `Flux` reactive core singleton re-exported for downstream primitives and apps.

	[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#flux)
	]]
	Flux = Flux,
	--[[
	Pointer drag, 1D `slider`, 2D `pad`, and keyboard/gamepad step handlers for continuous value controls.

	[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#adjust)
	]]
	Adjust = Adjust,
	--[[
	Controlled, uncontrolled, open-state, draft-text, `TextBox`, and selection-list state helpers for component props.

	[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#controllable-1)
	]]
	Controllable = Controllable,
	--[[
	Refcounted owner for Roblox CoreGui, topbar, chat, reset button, and touch controls.

	[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#coregui)
	]]
	CoreGui = CoreGui,
	--[[
	Per-surface dismissal stack for menus, popovers, drawers, and dialogs.

	[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#dismissablelayer-1)
	]]
	DismissableLayer = DismissableLayer,
	--[[
	Element-first bounded pointer drag controller with `UIScale`-aware coordinates and box-edge snapping.

	[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#drag-1)
	]]
	Drag = Drag,
	--[[
	Gamepad focus scoping (`scope`), region focus tracking (`within`), and roving focus (`roving`).

	[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#focus)
	]]
	Focus = Focus,
	--[[
	Scaled UI geometry measurement and synchronous refresh coordinator.

	[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#geometry)
	]]
	Geometry = Geometry,
	--[[
	Instance-keyed handle registry for component `.of(instance)` lookups, automatically dropping entries on `Destroying`.

	[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#handles-1)
	]]
	Handles = Handles,
	--[[
	Scoped keyboard and gamepad shortcut registry with reactive combos, live `entries`, priority, and `InputBinding` bridge helpers.

	[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#hotkeys)
	]]
	Hotkeys = Hotkeys,
	--[[
	Shared Roblox and `PluginGui` input multiplexer with deduplication.

	[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#input)
	]]
	Input = Input,
	--[[
	Reactive hover, press, selection, and focus nodes plus 2D GUI hit tests.

	[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#interact)
	]]
	Interact = Interact,
	--[[
	Z-ordered `ScreenGui` layer hosts and safe-area geometry helpers.

	[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#layerhost)
	]]
	LayerHost = LayerHost,
	--[[
	First-frame layout settle gate to prevent unstyled or mispositioned paint frames.

	[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#layoutready)
	]]
	LayoutReady = LayoutReady,
	--[[
	Shared deduplicated reactive cache for synchronous and asynchronous lookups.

	[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#lookupcache-1)
	]]
	LookupCache = LookupCache,
	--[[
	Global modal stack, float coordination, and overlay group lifecycle manager.

	[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#overlay)
	]]
	Overlay = Overlay,
	--[[
	Low-level mouse and touch gesture follower with scroll-lock coordination.

	[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#pointer)
	]]
	Pointer = Pointer,
	--[[
	Anchor-relative floating placement solver with flip, shift, and arrow positioning.

	[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#popper-1)
	]]
	Popper = Popper,
	--[[
	Unified button press, hover, disabled, long-press, repeat, secondary action, and feedback behavior.

	[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#pressable-1)
	]]
	Pressable = Pressable,
	--[[
	Directional touch and pointer swipe gesture recognizer.

	[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#swipe-1)
	]]
	Swipe = Swipe,
	--[[
	Cached `TextService:GetTextBoundsAsync` text measurement helpers.

	[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#textmeasure)
	]]
	TextMeasure = TextMeasure,
	--[[
	Shared frame-heartbeat coordinator for continuous animations and timers.

	[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#ticker)
	]]
	Ticker = Ticker,
	--[[
	Reactive screen-space rectangles for Roblox touch controls and on-screen keyboard.

	[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#touchcontrols)
	]]
	TouchControls = TouchControls,
	--[[
	Virtualized scrolling list and grid layout solver and pooled `ScrollingFrame` mounter.

	[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#virtualizer-1)
	]]
	Virtualizer = Virtualizer,
	--[[
	Reactive on-screen, clip-aware, and ancestry visibility tracker for `GuiObject` hierarchies.

	[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#visible)
	]]
	Visible = Visible,
	--[[
	Window stacking, focus, geometry persistence, and keep-clear region coordinator.

	[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#windowmanager)
	]]
	WindowManager = WindowManager,
})

return FluxPrimitives
