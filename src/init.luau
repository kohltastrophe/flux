--!strict
--[[
FluxPrimitives: headless UI primitives, shared Roblox coordinators, and formatters for Flux.

```luau
local press = FluxPrimitives.Pressable.new(button, { onPress = save })
```

[Open Documentation](https://flux.kohl.gg/guide/packages/primitives)
]]

const Adjust = require("@self/Adjust")
const Controllable = require("@self/Controllable")
const CoreGui = require("@self/CoreGui")
const DateMath = require("@self/DateMath")
const DismissableLayer = require("@self/DismissableLayer")
const Draft = require("@self/Draft")
const Drag = require("@self/Drag")
const Flux = require("@self/Flux")
const FocusScope = require("@self/FocusScope")
const FocusWithin = require("@self/FocusWithin")
const Format = require("@self/Format")
const FrameBudget = require("@self/FrameBudget")
const Fuzzy = require("@self/Fuzzy")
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
const RovingFocus = require("@self/RovingFocus")
const Secondary = require("@self/Secondary")
const Swipe = require("@self/Swipe")
const TextMeasure = require("@self/TextMeasure")
const Ticker = require("@self/Ticker")
const TouchControls = require("@self/TouchControls")
const UserLookup = require("@self/UserLookup")
const ValueList = require("@self/ValueList")
const Variants = require("@self/Variants")
const Virtualizer = require("@self/Virtualizer")
const Visible = require("@self/Visible")
const WindowManager = require("@self/WindowManager")

--[[
Read-only Flux reactive node holding a `T`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#node)
]]
export type Node<T> = Flux.Node<T>
--[[
Plain `T`, `Node<T>`, or `() -> T` getter function accepted by reactive options.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#reactive)
]]
export type Reactive<T> = Flux.Reactive<T>
--[[
Writable Flux signal node holding a `T`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#state)
]]
export type State<T> = Flux.State<T>
--[[
Alias for `State<T>`: a writable Flux signal node holding a `T`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#signal)
]]
export type Signal<T> = Flux.Signal<T>
--[[
Portal handle returned by `Flux.portal`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#portal)
]]
export type Portal = Flux.Portal
--[[
Highlight formatting options accepted by `Format.Rich.highlight`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#highlightoptions)
]]
export type HighlightOptions = Format.HighlightOptions
--[[
Output style for `Format.Relative.format` (`"long"` or `"short"`).

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#relativestyle)
]]
export type RelativeStyle = Format.RelativeStyle
--[[
Formatting options accepted by `Format.Duration.compact` and `Format.Duration.long`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#durationformatoptions)
]]
export type DurationFormatOptions = Format.DurationFormatOptions
--[[
Named duration unit accepted by `Format.Duration.parse` and `Format.Duration.seconds`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#durationunit)
]]
export type DurationUnit = Format.DurationUnit
--[[
Options accepted by `Format.Relative.format` and `Format.Relative.nextChange`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#relativeoptions)
]]
export type RelativeOptions = Format.RelativeOptions
--[[
Clock formatting options accepted by `Format.TimeOfDay.format`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#timeofdayoptions)
]]
export type TimeOfDayOptions = Format.TimeOfDayOptions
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
Reactive controllable state handle returned by `Controllable.value` and `Controllable.field`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#controllable)
]]
export type Controllable<T> = Controllable.Controllable<T>
--[[
Boolean open-state handle returned by `Controllable.open`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#controllableopen)
]]
export type ControllableOpen = Controllable.Open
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
Inclusive UTC day endpoints `{ from, to }` for `DateMath` range helpers.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#daterange)
]]
export type DateRange = DateMath.Range
--[[
Calendar selection value (`number | DateRange`) accepted by `DateMath.stateOf`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#datevalue)
]]
export type DateValue = DateMath.Value
--[[
Calendar selection mode (`"single" | "range"`) accepted by `DateMath.stateOf`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#datemode)
]]
export type DateMode = DateMath.Mode
--[[
Day cell selection role returned by `DateMath.stateOf`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#datedaystate)
]]
export type DateDayState = DateMath.DayState
--[[
Decomposed UTC calendar fields returned by `DateMath.parts`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#dateparts)
]]
export type DateParts = DateMath.Parts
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
Draft text controller handle returned by `Draft.new`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#draft)
]]
export type Draft = Draft.Draft
--[[
Options accepted by `Draft.new`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#draftoptions)
]]
export type DraftOptions = Draft.Options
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
Axis constraint type re-exported from `Drag.Axis`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#dragaxis)
]]
export type DragAxis = Drag.Axis
--[[
Focus scope handle returned by `FocusScope.new`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#focusscope)
]]
export type FocusScope = FocusScope.Scope
--[[
Options accepted by `FocusScope.new`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#focusscopeoptions)
]]
export type FocusScopeOptions = FocusScope.Options
--[[
Region focus handle returned by `FocusWithin.new`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#focuswithin)
]]
export type FocusWithin = FocusWithin.FocusWithin
--[[
Options accepted by `FocusWithin.new`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#focuswithinoptions)
]]
export type FocusWithinOptions = FocusWithin.Options
--[[
Yield checkpoint callback passed to `FrameBudget.run` worker functions.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#framebudgetcheckpoint)
]]
export type FrameBudgetCheckpoint = FrameBudget.Checkpoint
--[[
Running job handle returned by `FrameBudget.run`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#framebudgetjob)
]]
export type FrameBudgetJob = FrameBudget.Job
--[[
Options accepted by `FrameBudget.run`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#framebudgetoptions)
]]
export type FrameBudgetOptions = FrameBudget.Options
--[[
Match quality tier returned by `Fuzzy.match` and `Fuzzy.rank`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#fuzzytier)
]]
export type FuzzyTier = Fuzzy.Tier
--[[
Ranked match record returned by `Fuzzy.rank` and `Fuzzy.best`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#fuzzymatch)
]]
export type FuzzyMatch<T> = Fuzzy.Match<T>
--[[
Options accepted by `Fuzzy.rank`, `Fuzzy.filter`, and `Fuzzy.best`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#fuzzyoptions)
]]
export type FuzzyOptions<T = unknown> = Fuzzy.Options<T>
--[[
Instance-keyed weak handle registry returned by `Handles.new`.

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

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#hotkeysoptions)
]]
export type HotkeysOptions = Hotkeys.Options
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
Display metric override table accepted by `LayerHost.provide`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#layerdisplayoverride)
]]
export type LayerDisplayOverride = LayerHost.DisplayOverride
--[[
Provider options accepted by `LayerHost.provide`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#layerprovideoptions)
]]
export type LayerProvideOptions = LayerHost.ProvideOptions
--[[
Reserved screen inset margins `{ top, bottom, left, right }` computed by `LayerHost`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#layerreserve)
]]
export type LayerReserve = LayerHost.Reserve
--[[
Full-layer fill frame geometry `{ position, size, inset }` computed by `LayerHost`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#layerfill)
]]
export type LayerFill = LayerHost.Fill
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
Options accepted by `Overlay.holdModal`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#overlayholdmodaloptions)
]]
export type OverlayHoldModalOptions = Overlay.HoldModalOptions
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
Computed floating element placement `{ x, y, side, align, arrow }` returned by `Popper`.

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
Stateless positioning options accepted by `Popper.compute`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#popperoptions)
]]
export type PopperOptions = Popper.Options
--[[
Reactive positioning options accepted by `Popper.attach`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#popperattachoptions)
]]
export type PopperAttachOptions = Popper.AttachOptions
--[[
Reactive placement handle returned by `Popper.attach`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#popperattached)
]]
export type PopperAttached = Popper.Attached
--[[
Button interaction handle returned by `Pressable.new`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#pressable)
]]
export type Pressable = Pressable.Pressable
--[[
Options accepted by `Pressable.new`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#pressableoptions)
]]
export type PressableOptions = Pressable.Options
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
Roving-focus controller handle returned by `RovingFocus.new`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#rovingfocus)
]]
export type RovingFocus = RovingFocus.RovingFocus
--[[
Options accepted by `RovingFocus.new`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#rovingfocusoptions)
]]
export type RovingFocusOptions = RovingFocus.Options
--[[
Keyboard navigation orientation (`"vertical" | "horizontal" | "both"`) accepted by `RovingFocus.new`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#rovingorientation)
]]
export type RovingOrientation = RovingFocus.Orientation
--[[
Options accepted by `Secondary.attach`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#secondaryoptions)
]]
export type SecondaryOptions = Secondary.Options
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
Disconnect callback returned by `Ticker.frame`, `Ticker.render`, and `Ticker.every`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#tickerstop)
]]
export type TickerStop = Ticker.Stop
--[[
Screen-pixel bounding rectangle `{ left, top, right, bottom }` exposed by `TouchControls`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#toucharea)
]]
export type TouchArea = TouchControls.Area
--[[
Cached Roblox player identity record `{ userId, name, displayName, verified }` returned by `UserLookup`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#userinfo)
]]
export type UserInfo = UserLookup.UserInfo
--[[
Cache configuration `{ ttl, capacity }` accepted by `UserLookup.configure`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#userlookupconfig)
]]
export type UserLookupConfig = UserLookup.Config
--[[
Custom player-lookup backend table accepted by `UserLookup.setBackend`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#userlookupbackend)
]]
export type UserLookupBackend = UserLookup.Backend
--[[
Single or multi-selection value (`string | { string } | nil`) manipulated by `ValueList`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#valuelistvalue)
]]
export type ValueListValue = ValueList.Value
--[[
Selection rules accepted by `ValueList` helpers.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#valuelistoptions)
]]
export type ValueListOptions = ValueList.Options
--[[
Style map `{ [string]: any }` accepted by `Variants.new`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#variantstyle)
]]
export type VariantStyle = Variants.Style
--[[
Compound variant rule entry accepted in `Variants.Definition.compound`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#variantcompound)
]]
export type VariantCompound = Variants.Compound
--[[
Selection table type derived from a `Variants` axis map `A`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#variantselection)
]]
export type VariantSelection<A> = Variants.Selection<A>
--[[
Callable variant table returned by `Variants.new`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#variants)
]]
export type Variants<S = Variants.Style, Sel = any> = Variants.Variants<S, Sel>
--[[
Variant schema definition accepted by `Variants.new`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#variantsdefinition)
]]
export type VariantsDefinition<S = Variants.Style, A = { [string]: { [string]: Variants.Style } }> =
	Variants.Definition<S, A>
--[[
Virtualized list/grid handle returned by `Virtualizer.mount`.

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
Reactive virtualizer options accepted by `Virtualizer.mount`.

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#virtualizeroptions)
]]
export type VirtualizerOptions = Virtualizer.Options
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
	Headless text formatting utilities (`Duration`, `Number`, `Relative`, `Rich`, `TimeOfDay`).

	[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#format)
	]]
	Format = Format,
	--[[
	Pointer drag and keyboard/gamepad step handlers for continuous value controls.

	[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#adjust)
	]]
	Adjust = Adjust,
	--[[
	Controlled, uncontrolled, and two-way reactive state helper for component props.

	[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#controllable-1)
	]]
	Controllable = Controllable,
	--[[
	Refcounted owner for Roblox CoreGui, topbar, chat, reset button, and touch controls.

	[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#coregui)
	]]
	CoreGui = CoreGui,
	--[[
	Pure UTC Gregorian calendar arithmetic and calendar grid helpers.

	[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#datemath)
	]]
	DateMath = DateMath,
	--[[
	Per-surface dismissal stack for menus, popovers, drawers, and dialogs.

	[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#dismissablelayer-1)
	]]
	DismissableLayer = DismissableLayer,
	--[[
	Draft text state controller for formatted input fields.

	[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#draft-1)
	]]
	Draft = Draft,
	--[[
	Bounded pointer drag controller with screen-edge snapping.

	[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#drag-1)
	]]
	Drag = Drag,
	--[[
	Gamepad selection scoping, navigation trapping, and selection restoration.

	[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#focusscope-1)
	]]
	FocusScope = FocusScope,
	--[[
	Keyboard and gamepad region focus tracking.

	[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#focuswithin-1)
	]]
	FocusWithin = FocusWithin,
	--[[
	Time-sliced coroutine scheduler for spreading heavy work across frames.

	[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#framebudget)
	]]
	FrameBudget = FrameBudget,
	--[[
	Case-insensitive fuzzy matching, ranking, and Levenshtein edit distance.

	[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#fuzzy)
	]]
	Fuzzy = Fuzzy,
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
	Scoped keyboard and gamepad shortcut registry with priority and typing guards.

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
	Shared deduplicated reactive cache for asynchronous lookups.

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

	[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#popper)
	]]
	Popper = Popper,
	--[[
	Unified button press, hover, disabled, long-press, repeat, and feedback behavior.

	[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#pressable-1)
	]]
	Pressable = Pressable,
	--[[
	Keyboard and gamepad roving focus with wrapping and typeahead navigation.

	[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#rovingfocus-1)
	]]
	RovingFocus = RovingFocus,
	--[[
	Secondary action handler for right-click, touch long-press, and gamepad X.

	[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#secondary)
	]]
	Secondary = Secondary,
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
	Cached Roblox user account lookup by `UserId` or username.

	[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#userlookup)
	]]
	UserLookup = UserLookup,
	--[[
	Single- and multi-value selection state helpers.

	[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#valuelist)
	]]
	ValueList = ValueList,
	--[[
	Composable style variant resolver with defaults and compound rules.

	[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#variants-1)
	]]
	Variants = Variants,
	--[[
	Virtualized scrolling list and grid range/offset calculator.

	[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#virtualizer-1)
	]]
	Virtualizer = Virtualizer,
	--[[
	Reactive on-screen and ancestry visibility tracker for `GuiObject` hierarchies.

	[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#visible)
	]]
	Visible = Visible,
	--[[
	Window stacking, focus, geometry persistence, and keep-clear region coordinator.

	[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#windowmanager)
	]]
	WindowManager = WindowManager,
})

--[[
Exact type of the `FluxPrimitives` module namespace (`typeof(FluxPrimitives)`).

[Open Documentation](https://flux.kohl.gg/api/FluxPrimitives#namespace)
]]
export type Namespace = typeof(FluxPrimitives)

return FluxPrimitives
