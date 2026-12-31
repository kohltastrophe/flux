--!strict
--[[
	Compile-time checks: the barrel types every path it exports, and primitives accept reactive inputs and options.
	`fail/Barrel.luau` checks that bad input errors.
]]

const Flux = require("../../src/Flux")
const FluxPrimitives = require("../../src")

const _ns: typeof(FluxPrimitives) = FluxPrimitives
const _dat: Flux.Datatypes = Flux.Compat

const count: Flux.Node<number> = FluxPrimitives.Flux.signal(0)
const sig: Flux.Signal<number> = FluxPrimitives.Flux.signal(1)
const _sigVal: number = sig:get()
const _computed: Flux.Node<string> = FluxPrimitives.Flux.computed(function(): string
	return `{count:get()}`
end)
const _frame: Frame = FluxPrimitives.Flux.new("Frame")({ Name = _computed })
const _textBox: TextBox = Instance.new("TextBox")

-- Flux primitives re-exported through FluxPrimitives.Flux
const _slot: Flux.ClockSlot = FluxPrimitives.Flux.Clock.slot()
const _here: Flux.Here = FluxPrimitives.Flux.here()
const _otherwise: Flux.Otherwise = FluxPrimitives.Flux.otherwise
const _defaultNode: Flux.Node = FluxPrimitives.Flux.signal(1)
const _defaultSig: Flux.Signal = FluxPrimitives.Flux.signal(1 :: unknown)
const _defaultState: Flux.State = FluxPrimitives.Flux.signal(1 :: unknown)
const _taken: Flux.Children, _takenRest = FluxPrimitives.Flux.takeChildren({ _frame, Name = "Keep" }, 0)

-- Pure & Core
const _checkedProps: FluxPrimitives.ControllableProps<boolean> = { defaultValue = true }
const _checked: FluxPrimitives.Controllable<boolean> =
	FluxPrimitives.Controllable.value<<boolean>>(_checkedProps, false)
const _inferredNum: FluxPrimitives.Controllable<number> =
	FluxPrimitives.Controllable.value({ defaultValue = 0.25 }, 0.5)
const _field: boolean = FluxPrimitives.Controllable.field({ checked = Flux.signal(true) }, "checked", false).value:get()
const _defaults = FluxPrimitives.Controllable.field({ defaultChecked = true }, "checked", false)
type CommonToggleProps = {
	disabled: Flux.Reactive<boolean>?,
	label: string?,
}
type IntersectedToggleProps = CommonToggleProps & {
	checked: (Flux.Reactive<boolean> | Flux.Model<boolean>)?,
	defaultChecked: boolean?,
	onCheckedChange: ((boolean) -> ())?,
}
const _intersectedProps: IntersectedToggleProps = { defaultChecked = true, label = "Mute" }
const _intersectedField: FluxPrimitives.Controllable<boolean> =
	FluxPrimitives.Controllable.field(_intersectedProps, "checked", false)
const _intersectedChecked: boolean = _intersectedField.value:get()
type NestedIntersectedProps = CommonToggleProps & { defaultExpanded: boolean? } & {
	onExpandedChange: ((boolean) -> ())?,
}
const _nestedIntersectedProps: NestedIntersectedProps = { defaultExpanded = false }
const _nestedField: boolean = FluxPrimitives.Controllable.field(_nestedIntersectedProps, "expanded", false).value:get()
const _openProps: FluxPrimitives.ControllableOpenProps = { open = Flux.signal(false) }
const _open: FluxPrimitives.ControllableOpen = FluxPrimitives.Controllable.open(_openProps)
FluxPrimitives.Controllable.open({ open = Flux.model(Flux.signal(false)) })
FluxPrimitives.Controllable.open({ open = Flux.model(Flux.signal<<boolean?>>(nil)) })
const _listOpts: FluxPrimitives.ListOptions = { multiple = true }
const _listVal: FluxPrimitives.ListValue = FluxPrimitives.Controllable.list.toggle({ "a" }, "b", _listOpts)
const _listOf: { string } = FluxPrimitives.Controllable.list.of(_listVal)
const _listHas: boolean = FluxPrimitives.Controllable.list.has(_listVal, "a")
const _listOrder: { string } = FluxPrimitives.Controllable.list.order({ "b", "a" }, { "a", "b" })
const _listRem: FluxPrimitives.ListValue = FluxPrimitives.Controllable.list.remove(_listVal, "a", _listOpts)
const _numListOpts: FluxPrimitives.ListOptions<number> = { multiple = true }
const _numListVal: FluxPrimitives.ListValue<number> = FluxPrimitives.Controllable.list.toggle({ 1 }, 2, _numListOpts)
const _draftOpts: FluxPrimitives.DraftOptions = {
	format = _computed,
}
const _draftAttachOpts: FluxPrimitives.DraftAttachOptions = { resetOnEscape = true, commitOnEnter = true }
const _draft: FluxPrimitives.Draft = FluxPrimitives.Controllable.draft(_draftOpts)
const _detachDraft: () -> () = _draft.attach(_textBox, _draftAttachOpts)
const _boxDraft: FluxPrimitives.Draft = FluxPrimitives.Controllable.textBox(_textBox, {
	format = "0",
	resetOnEscape = true,
})
const _handles: FluxPrimitives.Handles<Instance, string> = FluxPrimitives.Handles.new<<Instance, string>>()
FluxPrimitives.Handles.forEach(_handles, function(_inst: Instance, _tag: string) end)
const _cache: FluxPrimitives.LookupCache<string, number> = FluxPrimitives.LookupCache.new<<string, number>>(10)
const _sharedNumber: number? = _cache.once("answer", function()
	return 42
end)
const _fetchedNumber: number? = _cache.fetch("answer", function()
	return 42
end)
const _readNumber: number? = _cache.read("answer")
const _selImg: Frame = FluxPrimitives.Focus.blankSelectionImage()

-- Input, Interact, Geometry, Pointer
const _stopBegan: () -> () = FluxPrimitives.Input.onInputBegan(
	function(_input: InputObject, _processed: boolean, _source: PluginGui?) end
)
const _stopEnded: () -> () = FluxPrimitives.Input.onInputEnded(
	function(_input: InputObject, _processed: boolean, _source: PluginGui?) end
)
const _stopSelected: () -> () = FluxPrimitives.Input.onSelectedChanged(
	function(_now: GuiObject?, _prev: GuiObject?) end
)
const _stopChatFocus: () -> () = FluxPrimitives.Input.onChatFocusChanged(function(_focused: boolean) end)
const _chatFocused: Flux.Node<boolean> = FluxPrimitives.Input.chatFocused
const _focusedBox: Flux.Node<TextBox?> = FluxPrimitives.Input.focusedTextBox
const _typing: boolean = FluxPrimitives.Input.isTyping()
const _stopWatchGui: () -> () = FluxPrimitives.Input.watchPluginGui(_frame)

const _hoverOpts: FluxPrimitives.HoverOptions = { within = true }
const _hover: Flux.Node<boolean> = FluxPrimitives.Interact.hover(_frame, _hoverOpts)
const _pressed: Flux.Node<boolean> = FluxPrimitives.Interact.press(_frame)
const _selected: Flux.Node<boolean> = FluxPrimitives.Interact.selected(_frame)
const _focused: Flux.Node<boolean> = FluxPrimitives.Interact.focused(_textBox)

const _scaleOf: number = FluxPrimitives.Geometry.scaleOf(_frame)
const _tracked: Flux.Node<Vector2> = FluxPrimitives.Geometry.track(_frame, "AbsoluteSize")
const _measured: Flux.Node<Vector2> = FluxPrimitives.Geometry.measure(_frame)
const _gViewport: Flux.Node<Vector2> = FluxPrimitives.Geometry.viewport(_frame)
const _gViewportNow: Vector2 = FluxPrimitives.Geometry.viewportNow(_frame)
const _stopSync: () -> () = FluxPrimitives.Geometry.onSync(function() end)

const _slop: number = FluxPrimitives.Pointer.SLOP
const _isPrimary: boolean = FluxPrimitives.Pointer.isPrimary(nil :: any)
const _ptrAxis: FluxPrimitives.PointerAxis = "x"
const _ptrOpts: FluxPrimitives.PointerFollowOptions = { target = _frame, axis = _ptrAxis, slop = 8 }
const _stopFollow: () -> () = FluxPrimitives.Pointer.follow(
	nil :: any,
	function(_pos: Vector2) end,
	function(_c: boolean) end,
	_ptrOpts
)

-- LayerHost
const _layer: FluxPrimitives.LayerName = "modal"
const _layerOpts: FluxPrimitives.LayerOptions = { base = count, insets = Enum.ScreenInsets.DeviceSafeInsets }
const _modalHost: Frame = FluxPrimitives.LayerHost.get(_layer, _layerOpts)
const _backdrop: Frame = FluxPrimitives.LayerHost.backdrop("modal", 1000)
const _portal: Flux.Portal = FluxPrimitives.LayerHost.portal("popover", _frame, { base = 100 })
const _base: Flux.Reactive<number>? = FluxPrimitives.LayerHost.provideBase(count, function()
	return FluxPrimitives.LayerHost.currentBase()
end)
const _provideOpts: FluxPrimitives.LayerProvideOptions = { root = _frame, base = count }
const _providedVal: number = FluxPrimitives.LayerHost.provide(_provideOpts, function(extra: number): number
	return extra
end, 1)

-- Pressable & Adjust
const _btn = Instance.new("TextButton")
const _pressCfg: FluxPrimitives.PressableConfig = {
	hitTarget = 48,
	onFeedback = function(_ev: FluxPrimitives.FeedbackEvent) end,
}
const _press: FluxPrimitives.Pressable = FluxPrimitives.Pressable.provide(
	_pressCfg,
	function(): FluxPrimitives.Pressable
		const _isCfg: boolean = FluxPrimitives.Pressable.configured()
		FluxPrimitives.Pressable.emitFeedback({ kind = "press", sound = true, haptics = false })
		const _hitMode: FluxPrimitives.HitTargetMode = "compact"
		const _targetNode: Flux.Node<number> = FluxPrimitives.Pressable.target(_btn, _hitMode)
		const _ = _targetNode
		const hitTarget: FluxPrimitives.HitAreaTarget = function(): number
			return 24
		end
		const area = FluxPrimitives.Pressable.hitArea(hitTarget, false, "auto", 44)
		const _framePress = FluxPrimitives.Pressable.new(_frame, {
			hitArea = "auto",
			onPress = function(card)
				const _bg: Color3 = card.BackgroundColor3
			end,
		})
		_framePress:Destroy()
		return FluxPrimitives.Pressable.new(_btn, {
			hitArea = area,
			syncInteractable = true,
			onPress = function() end,
		})
	end
)
const _secOpts: FluxPrimitives.SecondaryOptions = {
	onSecondary = function(_pos: Vector2) end,
	longPress = true,
}
const _stopSecondary: () -> () = FluxPrimitives.Pressable.secondary(_frame, _secOpts)
const _adjustDrag: FluxPrimitives.AdjustDrag = FluxPrimitives.Adjust.drag({
	area = _frame,
	onMove = function(_ratio: Vector2, _offset: Vector2, _screenPos: Vector2) end,
	onStart = function() end,
	onEnd = function(_canceled: boolean) end,
	onFeedback = function(_ev: FluxPrimitives.FeedbackEvent) end,
})
const _adjusting: Flux.Node<boolean> = _adjustDrag.dragging
_adjustDrag:Destroy()
FluxPrimitives.Adjust.drag({ targets = { _frame }, area = _frame, onMove = function() end, onEnd = function() end })
const _stopAdjustKeys: () -> () = FluxPrimitives.Adjust.keys(Flux.signal(true), function(_x: number, _y: number) end)
const _sliderOpts: FluxPrimitives.AdjustSliderOptions = { min = 0, max = 100, step = 5 }
const _slider: FluxPrimitives.AdjustSlider = FluxPrimitives.Adjust.slider(_frame, _sliderOpts)
const _padOpts: FluxPrimitives.AdjustPadOptions = { step = 0.05, invertY = true }
const _pad: FluxPrimitives.AdjustPad = FluxPrimitives.Adjust.pad(_frame, _padOpts)

-- LayoutReady, Popper, Coordinators
const _unregGate: () -> () = FluxPrimitives.LayoutReady.registerGate(function(): boolean
	return false
end)
const _ready: Flux.Node<boolean> = FluxPrimitives.LayoutReady.reveal(_frame, Flux.signal(true), {
	waitFor = function(): boolean
		return false
	end,
})
const _popperRect: FluxPrimitives.PopperRect = { x = 0, y = 0, width = 100, height = 40 }
const _placement: FluxPrimitives.PopperPlacement = FluxPrimitives.Popper.compute({
	anchor = _popperRect,
	size = { width = 80, height = 40 },
	viewport = { x = 0, y = 0, width = 1000, height = 600 },
})
const _attachedPopper: FluxPrimitives.Popper = FluxPrimitives.Popper.new(_frame, _frame)
const _foundPopper: FluxPrimitives.Popper? = FluxPrimitives.Popper.of(_frame)
const _anchorVis: Flux.Node<boolean> = _attachedPopper.anchorVisible
const _foremostModal: Flux.Node<GuiObject?> = FluxPrimitives.Overlay.foremostModal
const _group: FluxPrimitives.OverlayGroup = FluxPrimitives.Overlay.group()
const _stamp: number = FluxPrimitives.Overlay.openStamp()
const _goneStop: () -> () = FluxPrimitives.Overlay.whenGone(Flux.signal(nil :: Frame?), function() end)
const _modalOpts: FluxPrimitives.OverlayModalOptions = {
	close = function() end,
	group = _group,
	opened = _stamp,
	anchor = _btn,
}
FluxPrimitives.Overlay.modal(Flux.signal(true), _frame, _modalOpts)
const _floatOpts: FluxPrimitives.OverlayFloatOptions = { tooltip = true, opened = _stamp }
const _unfloat: () -> () = FluxPrimitives.Overlay.float(function(): Instance?
	return _frame
end, function() end, _floatOpts)
const _closeFloatsOpts: FluxPrimitives.OverlayCloseFloatsOptions = { tooltipsOnly = true, opened = _stamp }
FluxPrimitives.Overlay.closeFloats(_frame, _closeFloatsOpts)
FluxPrimitives.Overlay.closeFloats(_frame, { opened = _stamp })
FluxPrimitives.Overlay.closeFloats(_frame)

const _dimLayer: FluxPrimitives.DismissableLayer = FluxPrimitives.DismissableLayer.new(_frame, {
	anchor = _btn,
	onDismiss = function(_reason: FluxPrimitives.DismissReason) end,
})
const _foundLayer: FluxPrimitives.DismissableLayer? = FluxPrimitives.DismissableLayer.of(_frame)
const _roving: FluxPrimitives.RovingFocus = FluxPrimitives.Focus.roving(_frame)
const _foundRoving: FluxPrimitives.RovingFocus? = FluxPrimitives.Focus.rovingOf(_frame)
const _focusWithin: FluxPrimitives.FocusWithin = FluxPrimitives.Focus.within(_frame)
const _foundWithin: FluxPrimitives.FocusWithin? = FluxPrimitives.Focus.withinOf(_frame)
const _focusScope: FluxPrimitives.FocusScope = FluxPrimitives.Focus.scope(_frame, { restore = true })
const _foundScope: FluxPrimitives.FocusScope? = FluxPrimitives.Focus.scopeOf(_frame)

const _dragAxis: FluxPrimitives.DragAxis = "both"
const _dragRect: FluxPrimitives.DragRect = { x = 0, y = 0, width = 400, height = 300 }
const _dragBounds: FluxPrimitives.DragBounds = _dragRect
const _dragKeep: FluxPrimitives.DragKeepClear = _btn
const _drag: FluxPrimitives.Drag = FluxPrimitives.Drag.new(_frame, {
	bounds = _dragBounds,
	axis = _dragAxis,
	keepClear = { _dragKeep },
})
const _dragUdim2: Flux.Node<UDim2> = _drag.udim2
const _foundDrag: FluxPrimitives.Drag? = FluxPrimitives.Drag.of(_frame)
const _dragModelPos: Flux.State<Vector2> = Flux.signal(Vector2.zero)
const _dragModel: FluxPrimitives.Drag = FluxPrimitives.Drag.new(_frame, {
	position = Flux.model(_dragModelPos),
})
const _ = _dragModel
const _swipe: FluxPrimitives.Swipe = FluxPrimitives.Swipe.new(_frame, {
	axis = "x",
	onSwipe = function() end,
	onRelease = function(_vel: Vector2, _delta: Vector2, _swiped: boolean) end,
})
const _hotkey: FluxPrimitives.Hotkey = FluxPrimitives.Hotkeys.bind(Flux.signal("Ctrl+K"), function() end)
const _hkEntries: Flux.Node<{ FluxPrimitives.HotkeyEntry }> = FluxPrimitives.Hotkeys.entries
const _willHandle: boolean = FluxPrimitives.Hotkeys.willHandle(nil :: any, nil, 1)
const _bindingLike: FluxPrimitives.InputBindingLike = {
	KeyCode = Enum.KeyCode.K,
	PrimaryModifier = Enum.KeyCode.LeftControl,
	SecondaryModifier = Enum.KeyCode.LeftShift,
}
const _fromBind: FluxPrimitives.HotkeyCombo? = FluxPrimitives.Hotkeys.fromBinding(_bindingLike)
const _fmtBind: string? = FluxPrimitives.Hotkeys.formatBinding(_bindingLike)
const _appliedBind: boolean = FluxPrimitives.Hotkeys.applyBinding(_bindingLike, "Ctrl+Shift+K")

const _winMgr: FluxPrimitives.WindowManagerInstance = FluxPrimitives.WindowManager.new()
const _winCfg: FluxPrimitives.WindowManagerConfig = {
	load = function(_id: string): FluxPrimitives.WindowGeometry?
		return nil
	end,
	save = function(_id: string, _g: FluxPrimitives.WindowGeometry) end,
}
const _curMgr: FluxPrimitives.WindowManagerInstance = FluxPrimitives.WindowManager.provide(
	_winMgr,
	function(): FluxPrimitives.WindowManagerInstance
		FluxPrimitives.WindowManager.configure(_winCfg)
		return FluxPrimitives.WindowManager.current()
	end
)
const _winDragOpts: FluxPrimitives.WindowDragOptions = { snap = 16 }
const _winDrag: FluxPrimitives.Drag = FluxPrimitives.WindowManager.attachDrag("main", _frame, _winDragOpts)
const _ceiling: number = FluxPrimitives.WindowManager.ceiling()
const _winFocused: Flux.Node<unknown> = FluxPrimitives.WindowManager.focused
const _winVersion: Flux.Node<number> = FluxPrimitives.WindowManager.version
const _winClearing: Flux.Node<{ FluxPrimitives.WindowClear }> = FluxPrimitives.WindowManager.clearing
const _bounds: Vector2 = FluxPrimitives.TextMeasure.bounds("hi", { size = 16, font = Enum.Font.Gotham })
const _fromLabelOpts: FluxPrimitives.TextMeasureOptions = FluxPrimitives.TextMeasure.from(_textBox)
const _tmEntries: { FluxPrimitives.TextMeasureEntry } = {
	{ text = "One", options = { size = 14 } },
	{ text = "Two" },
}
const _maxWEntries: Flux.Node<number> = FluxPrimitives.TextMeasure.maxWidth(_tmEntries)
const _scroller = Instance.new("ScrollingFrame")
const _vlayout: FluxPrimitives.VirtualizerLayout = FluxPrimitives.Virtualizer.layout({ count = 10, size = 20 })
const _virtMounted: FluxPrimitives.Virtualizer = FluxPrimitives.Virtualizer.new(_scroller, {
	count = 10,
	size = 20,
	maxPool = 32,
	render = function(_index: Flux.Node<number>): GuiObject
		return _frame
	end,
})
const _virtEachOpts: FluxPrimitives.VirtualizerEachOptions<{ id: string }> = {
	size = 28,
	key = function(item)
		return item.id
	end,
	render = function(item, index)
		const _id: string = item:peek().id
		const _i: number = index:peek()
		return _frame
	end,
}
const _virtEach: FluxPrimitives.Virtualizer =
	FluxPrimitives.Virtualizer.each(_scroller, Flux.signal({ { id = "a" } }), _virtEachOpts)
const _foundVirt: FluxPrimitives.Virtualizer? = FluxPrimitives.Virtualizer.of(_scroller)
const _onScreen: boolean = FluxPrimitives.Visible.now(_frame)
const _clipMin: Vector2?, _clipMax: Vector2? = FluxPrimitives.Visible.clipRect(_frame)
const _inClip: boolean = FluxPrimitives.Visible.inClip(_frame, Vector2.new(5, 5))
const _clipped: Flux.Node<boolean> = FluxPrimitives.Visible.clipped(_frame)
const _touchAreas: Flux.Node<{ FluxPrimitives.TouchArea }> = FluxPrimitives.TouchControls.areas
const _touchAreasFor: Flux.Node<{ FluxPrimitives.TouchArea }> = FluxPrimitives.TouchControls.areasFor(_frame)
const _touchOrigin: Vector2 = FluxPrimitives.TouchControls.origin()
const _touchKeyboard: Flux.Node<FluxPrimitives.TouchArea?> = FluxPrimitives.TouchControls.keyboard
const _touchKeyboardFor: Flux.Node<FluxPrimitives.TouchArea?> = FluxPrimitives.TouchControls.keyboardFor(_frame)
const _touchAreasNow: { FluxPrimitives.TouchArea } = FluxPrimitives.TouchControls.areasNow()
const _touchKeyboardNow: FluxPrimitives.TouchArea? = FluxPrimitives.TouchControls.keyboardNow()
const _coreRelease: () -> () = FluxPrimitives.CoreGui.hide({ chat = true, when = Flux.signal(true) })
FluxPrimitives.CoreGui.setResetCallback(Instance.new("BindableEvent"))
const _tickerOpts: FluxPrimitives.TickerOptions = { anchor = _frame, active = Flux.signal(true) }
const _tickerStop: FluxPrimitives.TickerStop = FluxPrimitives.Ticker.frame(function() end, _tickerOpts)

-- Exported option & helper type checks
const _dimOpts: FluxPrimitives.DismissableLayerOptions = {
	onDismiss = function() end,
	focus = { ready = Flux.signal(true) },
}
const _rovingOpts: FluxPrimitives.RovingFocusOptions = {
	items = Flux.signal({ _frame :: GuiObject }),
}
const _fwOpts: FluxPrimitives.FocusWithinOptions = { except = { _frame } }
const _fsOpts: FluxPrimitives.FocusScopeOptions = { autoFocus = true, trap = true }
const _dragOpts: FluxPrimitives.DragOptions = {
	bounds = "parent",
	snap = 24,
}
const _swipeOpts: FluxPrimitives.SwipeOptions = { axis = "x", onSwipe = function() end }
const _hkOpts: FluxPrimitives.HotkeyOptions = { description = "Open" }
const _popSize: FluxPrimitives.PopperSize = { width = 100, height = 40 }
const _popComputeOpts: FluxPrimitives.PopperComputeOptions = {
	anchor = { x = 0, y = 0, width = 10, height = 10 },
	size = _popSize,
	viewport = { x = 0, y = 0, width = 800, height = 600 },
}
const _popOpts: FluxPrimitives.PopperOptions = { side = "bottom", align = "start", blockPointer = true }
const _vLayoutOpts: FluxPrimitives.VirtualizerLayoutOptions = { count = 10, size = 20 }
const _vOpts: FluxPrimitives.VirtualizerOptions = {
	count = 10,
	size = function(): number
		return 20
	end,
	maxPool = 24,
	render = function(_index: Flux.Node<number>): GuiObject
		return _frame
	end,
}
const _vVarOpts: FluxPrimitives.VirtualizerOptions = {
	count = 10,
	rowSize = function(row)
		return 20 + row
	end,
	render = function(index)
		const _current: number = index()
		return _frame
	end,
}
const _vEachMountOpts: FluxPrimitives.VirtualizerEachMountOptions<string, number, nil> = {
	size = 24,
	rowSize = nil,
	render = function(_item: Flux.Node<string>, _index: Flux.Node<number>): GuiObject
		return _frame
	end,
}
const _cleanHandles: { Flux.Cleanable } = {
	_draft,
	_boxDraft,
	_press,
	_slider,
	_pad,
	_attachedPopper,
	_dimLayer,
	_roving,
	_focusWithin,
	_focusScope,
	_drag,
	_winDrag,
	_swipe,
	_hotkey,
	_winMgr,
	_virtMounted,
	_virtEach,
}
_draft:Destroy()
_boxDraft:Destroy()
_press:Destroy()
_slider:Destroy()
_pad:Destroy()
_attachedPopper:Destroy()
_dimLayer:Destroy()
_roving:Destroy()
_focusWithin:Destroy()
_focusScope:Destroy()
_drag:Destroy()
_winDrag:Destroy()
_swipe:Destroy()
_hotkey:Destroy()
_winMgr:Destroy()
_virtMounted:Destroy()
_virtEach:Destroy()
FluxPrimitives.Overlay.hold(Flux.signal(true), function()
	return function() end
end)

const _typingNode: Flux.Node<boolean> = FluxPrimitives.Input.typing
const _chatNow: boolean = FluxPrimitives.Input.chatFocusedNow()
const _maxW: Flux.Node<number> = FluxPrimitives.TextMeasure.maxWidth({ "One", "Two" }, { size = 14 })
const _maxWMixed: Flux.Node<number> = FluxPrimitives.TextMeasure.maxWidth(
	{ "One", { text = "<b>Two</b>", options = { rich = true } } },
	{ size = 14 }
)
const _virtMountOpts: FluxPrimitives.VirtualizerMountOptions<number, nil> = {
	count = 10,
	size = 32,
	rowSize = nil,
	render = function()
		return Instance.new("Frame")
	end,
}
const _visOnceStop: () -> () = FluxPrimitives.Visible.once(Instance.new("Frame"), function() end)
const _coreState: Flux.Node<FluxPrimitives.CoreGuiSnapshot> = FluxPrimitives.CoreGui.state
const _coreHidden: Flux.Node<boolean> = FluxPrimitives.CoreGui.hidden

const _ = {
	_ns,
	_dat,
	_slot,
	_here,
	_otherwise,
	_defaultNode,
	_defaultSig,
	_defaultState,
	_taken,
	_takenRest,
	_checked,
	_inferredNum,
	_field,
	_defaults,
	_intersectedChecked,
	_nestedField,
	_open,
	_listVal,
	_listOf,
	_listHas,
	_listOrder,
	_listRem,
	_numListVal,
	_draft,
	_detachDraft,
	_boxDraft,
	_handles,
	_cache,
	_sharedNumber,
	_fetchedNumber,
	_readNumber,
	_selImg,
	_sigVal,
	_stopBegan,
	_stopEnded,
	_stopSelected,
	_stopChatFocus,
	_chatFocused,
	_focusedBox,
	_typing,
	_stopWatchGui,
	_hover,
	_pressed,
	_selected,
	_focused,
	_scaleOf,
	_tracked,
	_measured,
	_gViewport,
	_gViewportNow,
	_stopSync,
	_slop,
	_isPrimary,
	_ptrOpts,
	_stopFollow,
	_modalHost,
	_backdrop,
	_portal,
	_base,
	_provideOpts,
	_providedVal,
	_press,
	_stopSecondary,
	_adjusting,
	_stopAdjustKeys,
	_slider,
	_pad,
	_unregGate,
	_ready,
	_placement,
	_attachedPopper,
	_foundPopper,
	_anchorVis,
	_foremostModal,
	_group,
	_stamp,
	_goneStop,
	_unfloat,
	_dimLayer,
	_foundLayer,
	_roving,
	_foundRoving,
	_focusWithin,
	_foundWithin,
	_focusScope,
	_foundScope,
	_drag,
	_dragUdim2,
	_foundDrag,
	_swipe,
	_hotkey,
	_hkEntries,
	_willHandle,
	_fromBind,
	_fmtBind,
	_appliedBind,
	_curMgr,
	_winDrag,
	_ceiling,
	_bounds,
	_fromLabelOpts,
	_maxWEntries,
	_vlayout,
	_virtMounted,
	_virtEach,
	_foundVirt,
	_onScreen,
	_clipMin,
	_clipMax,
	_inClip,
	_clipped,
	_touchAreas,
	_touchAreasFor,
	_touchOrigin,
	_touchKeyboard,
	_touchKeyboardFor,
	_touchAreasNow,
	_touchKeyboardNow,
	_coreRelease,
	_tickerStop,
	_dimOpts,
	_rovingOpts,
	_fwOpts,
	_fsOpts,
	_dragOpts,
	_swipeOpts,
	_hkOpts,
	_secOpts,
	_popSize,
	_popComputeOpts,
	_popOpts,
	_vLayoutOpts,
	_vOpts,
	_vVarOpts,
	_vEachMountOpts,
	_cleanHandles,
	_typingNode,
	_chatNow,
	_maxW,
	_maxWMixed,
	_virtMountOpts,
	_visOnceStop,
	_coreState,
	_coreHidden,
	_winFocused,
	_winVersion,
	_winClearing,
}

-- Inline callbacks infer their argument, and a wrapper can call the one it was given.
const function _callbacks(button: GuiButton, close: () -> ())
	const options: FluxPrimitives.PressableOptions<GuiButton> = {}
	FluxPrimitives.Pressable.new(button, {
		onPress = function(pressed)
			const _auto: boolean = pressed.AutoButtonColor
			if options.onPress then
				options.onPress(pressed)
			end
		end,
	})
	FluxPrimitives.DismissableLayer.new(button, {
		onDismiss = function(reason)
			const _reason: "outside" | "escape" = reason
		end,
	})
	FluxPrimitives.Hotkeys.bind("Ctrl+K", close)
	FluxPrimitives.LayerHost.provide({ root = button, base = 2 }, close)
	const _canvas: Flux.Node<Vector2> = FluxPrimitives.Geometry.measure(button, "AbsoluteCanvasSize")
end

return nil
