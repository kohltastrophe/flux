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
const _draftOpts: FluxPrimitives.DraftOptions = {
	format = function(): string
		return "0"
	end,
}
const _draft: FluxPrimitives.Draft = FluxPrimitives.Controllable.draft(_draftOpts)
const _handles: FluxPrimitives.Handles<Instance, string> = FluxPrimitives.Handles.new<<Instance, string>>()
const _cache: FluxPrimitives.LookupCache<string, number> = FluxPrimitives.LookupCache.new<<string, number>>(10)
const _sharedNumber: number? = _cache.once("answer", function()
	return 42
end)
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
const _focused: Flux.Node<boolean> = FluxPrimitives.Interact.focused(Instance.new("TextBox"))

const _scaleOf: number = FluxPrimitives.Geometry.scaleOf(_frame)
const _tracked: Flux.Node<Vector2> = FluxPrimitives.Geometry.track(_frame, "AbsoluteSize")
const _measured: Flux.Node<Vector2> = FluxPrimitives.Geometry.measure(_frame)
const _gViewport: Flux.Node<Vector2> = FluxPrimitives.Geometry.viewport(_frame)
const _gViewportNow: Vector2 = FluxPrimitives.Geometry.viewportNow(_frame)
const _stopSync: () -> () = FluxPrimitives.Geometry.onSync(function() end)

const _slop: number = FluxPrimitives.Pointer.SLOP
const _isPrimary: boolean = FluxPrimitives.Pointer.isPrimary(nil :: any)
const _ptrAxis: FluxPrimitives.PointerAxis = "x"
const _ptrOpts: FluxPrimitives.PointerFollowOptions = { target = _frame, axis = _ptrAxis }
const _stopFollow: () -> () = FluxPrimitives.Pointer.follow(
	nil :: any,
	function(_pos: Vector2) end,
	function(_c: boolean) end,
	_ptrOpts
)

-- LayerHost (greenfield options)
const _layer: FluxPrimitives.LayerName = "modal"
const _layerOpts: FluxPrimitives.LayerOptions = { base = count, insets = Enum.ScreenInsets.DeviceSafeInsets }
const _modalHost: Frame = FluxPrimitives.LayerHost.get(_layer, _layerOpts)
const _backdrop: Frame = FluxPrimitives.LayerHost.backdrop("modal", 1000)
const _portal: Flux.Portal = FluxPrimitives.LayerHost.portal("popover", _frame, { base = 100 })
const _base: Flux.Reactive<number>? = FluxPrimitives.LayerHost.provideBase(count, function()
	return FluxPrimitives.LayerHost.currentBase()
end)
const _provideOpts: FluxPrimitives.LayerProvideOptions = { base = count }
const _providedVal: number = FluxPrimitives.LayerHost.provide(_frame, function(): number
	return 1
end, _provideOpts)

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
	targets = { _frame },
	area = _frame,
	onMove = function(_pos: Vector2) end,
	onStart = function() end,
	onEnd = function(_canceled: boolean) end,
	onFeedback = function(_ev: FluxPrimitives.FeedbackEvent) end,
})
const _adjusting: Flux.Node<boolean> = _adjustDrag.dragging
_adjustDrag:Destroy()
FluxPrimitives.Adjust.drag({ targets = { _frame }, area = _frame, onMove = function() end, onEnd = function() end })
const _stopAdjustKeys: () -> () = FluxPrimitives.Adjust.keys(Flux.signal(true), function(_x: number, _y: number) end)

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
const _attachedPopper: FluxPrimitives.PopperAttached = FluxPrimitives.Popper.attach(_frame, _frame)
const _anchorVis: Flux.Node<boolean> = _attachedPopper.anchorVisible
const _foremostModal: Flux.Node<GuiObject?> = FluxPrimitives.Overlay.foremostModal
const _group: FluxPrimitives.OverlayGroup = FluxPrimitives.Overlay.group()
const _stamp: number = FluxPrimitives.Overlay.openStamp()
const _goneWatch: Flux.Node<nil> = FluxPrimitives.Overlay.whenGone(Flux.signal(nil :: Frame?), function() end)
const _holdModalOpts: FluxPrimitives.OverlayHoldModalOptions = {
	close = function() end,
	group = _group,
	opened = _stamp,
}
FluxPrimitives.Overlay.holdModal(Flux.signal(false), _frame, _holdModalOpts)
const _floatOpts: FluxPrimitives.OverlayFloatOptions = { tooltip = true, opened = _stamp }
const _unfloat: () -> () = FluxPrimitives.Overlay.float(function(): Instance?
	return _frame
end, function() end, _floatOpts)
const _closeFloatsOpts: FluxPrimitives.OverlayCloseFloatsOptions = { tooltipsOnly = true, opened = _stamp }
FluxPrimitives.Overlay.closeFloats(_frame, _closeFloatsOpts)
FluxPrimitives.Overlay.closeFloats(_frame, { opened = _stamp })
FluxPrimitives.Overlay.closeFloats(_frame)

const _dimLayer: FluxPrimitives.DismissableLayer = FluxPrimitives.DismissableLayer.new(_frame, {
	onDismiss = function(_reason: FluxPrimitives.DismissReason) end,
})
const _roving: FluxPrimitives.RovingFocus = FluxPrimitives.Focus.roving(_frame, {
	items = function(): { any }
		return {}
	end,
})
const _focusWithin: FluxPrimitives.FocusWithin = FluxPrimitives.Focus.within(_frame)
const _focusScope: FluxPrimitives.FocusScope = FluxPrimitives.Focus.scope(_frame, { restore = true })
const _drag: FluxPrimitives.Drag = FluxPrimitives.Drag.new({
	size = function(): Vector2
		return Vector2.new(10, 10)
	end,
	area = function(): Vector2
		return Vector2.new(100, 100)
	end,
})
const _dragModelPos: Flux.State<Vector2> = Flux.signal(Vector2.zero)
const _dragModel: FluxPrimitives.Drag = FluxPrimitives.Drag.new({
	size = function(): Vector2
		return Vector2.new(10, 10)
	end,
	area = function(): Vector2
		return Vector2.new(100, 100)
	end,
	position = Flux.model(_dragModelPos),
})
const _ = _dragModel
const _swipe: FluxPrimitives.Swipe = FluxPrimitives.Swipe.new(_frame, { axis = "x", onSwipe = function() end })
const _hotkey: FluxPrimitives.Hotkey = FluxPrimitives.Hotkeys.bind("Ctrl+K", function() end)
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
const _ceiling: number = FluxPrimitives.WindowManager.ceiling()
const _winFocused: Flux.Node<unknown> = FluxPrimitives.WindowManager.focused
const _winVersion: Flux.Node<number> = FluxPrimitives.WindowManager.version
const _winClearing: Flux.Node<{ FluxPrimitives.WindowClear }> = FluxPrimitives.WindowManager.clearing
const _bounds: Vector2 = FluxPrimitives.TextMeasure.bounds("hi", { size = 16 })
const _tmEntries: { FluxPrimitives.TextMeasureEntry } = {
	{ text = "One", options = { size = 14 } },
	{ text = "Two" },
}
const _maxWEntries: Flux.Node<number> = FluxPrimitives.TextMeasure.maxWidth(_tmEntries)
const _scroller = Instance.new("ScrollingFrame")
const _vlayout: FluxPrimitives.VirtualizerLayout = FluxPrimitives.Virtualizer.layout({ count = 10, size = 20 })
const _virtMounted: FluxPrimitives.Virtualizer = FluxPrimitives.Virtualizer.mount(_scroller, {
	count = 10,
	size = 20,
	maxPool = 32,
	render = function(_index: Flux.Node<number?>): GuiObject
		return _frame
	end,
})
const _onScreen: boolean = FluxPrimitives.Visible.now(_frame)
const _clipMin: Vector2?, _clipMax: Vector2? = FluxPrimitives.Visible.clipRect(_frame)
const _inClip: boolean = FluxPrimitives.Visible.inClip(_frame, Vector2.new(5, 5))
const _clipped: Flux.Node<boolean> = FluxPrimitives.Visible.clipped(_frame)
const _touchAreas: Flux.Node<{ FluxPrimitives.TouchArea }> = FluxPrimitives.TouchControls.areas()
const _touchOrigin: Vector2 = FluxPrimitives.TouchControls.origin()
const _touchKeyboard: Flux.Node<FluxPrimitives.TouchArea?> = FluxPrimitives.TouchControls.keyboard()
const _touchAreasNow: { FluxPrimitives.TouchArea } = FluxPrimitives.TouchControls.areasNow()
const _touchKeyboardNow: FluxPrimitives.TouchArea? = FluxPrimitives.TouchControls.keyboardNow()
const _coreRelease: () -> () = FluxPrimitives.CoreGui.hide({ chat = true })
const _tickerStop: FluxPrimitives.TickerStop = FluxPrimitives.Ticker.frame(nil, function() end)

-- Exported option & helper type checks
const _dimOpts: FluxPrimitives.DismissableLayerOptions = {
	onDismiss = function() end,
	focus = { ready = Flux.signal(true) },
}
const _rovingOpts: FluxPrimitives.RovingFocusOptions = {
	items = function(): { any }
		return {}
	end,
}
const _fwOpts: FluxPrimitives.FocusWithinOptions = { except = { _frame } }
const _fsOpts: FluxPrimitives.FocusScopeOptions = { autoFocus = true, trap = true }
const _dragOpts: FluxPrimitives.DragOptions = {
	size = function(): Vector2
		return Vector2.zero
	end,
	area = function(): Vector2
		return Vector2.new(100, 100)
	end,
}
const _swipeOpts: FluxPrimitives.SwipeOptions = { axis = "x", onSwipe = function() end }
const _hkOpts: FluxPrimitives.HotkeyOptions = { description = "Open" }
const _popSize: FluxPrimitives.PopperSize = { width = 100, height = 40 }
const _popOpts: FluxPrimitives.PopperOptions = {
	anchor = { x = 0, y = 0, width = 10, height = 10 },
	size = _popSize,
	viewport = { x = 0, y = 0, width = 800, height = 600 },
}
const _popAttachOpts: FluxPrimitives.PopperAttachOptions = { side = "bottom", align = "start" }
const _vLayoutOpts: FluxPrimitives.VirtualizerLayoutOptions = { count = 10, size = 20 }
const _vOpts: FluxPrimitives.VirtualizerOptions = {
	count = 10,
	size = function(): number
		return 20
	end,
	maxPool = 24,
	render = function(_index: Flux.Node<number?>): GuiObject
		return _frame
	end,
}
const _vVarOpts: FluxPrimitives.VirtualizerOptions = {
	count = 10,
	rowSize = function(row)
		return 20 + row
	end,
	render = function(index)
		const _current: number? = index()
		return _frame
	end,
}
const _cleanHandles: { Flux.Cleanable } = {
	_draft,
	_press,
	_attachedPopper,
	_dimLayer,
	_roving,
	_focusWithin,
	_focusScope,
	_drag,
	_swipe,
	_hotkey,
	_winMgr,
	_virtMounted,
}
_draft:Destroy()
_press:Destroy()
_attachedPopper:Destroy()
_dimLayer:Destroy()
_roving:Destroy()
_focusWithin:Destroy()
_focusScope:Destroy()
_drag:Destroy()
_swipe:Destroy()
_hotkey:Destroy()
_winMgr:Destroy()
_virtMounted:Destroy()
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
	_taken,
	_takenRest,
	_checked,
	_open,
	_listVal,
	_listOf,
	_listHas,
	_listOrder,
	_listRem,
	_draft,
	_handles,
	_cache,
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
	_unregGate,
	_ready,
	_placement,
	_attachedPopper,
	_anchorVis,
	_foremostModal,
	_group,
	_stamp,
	_goneWatch,
	_dimLayer,
	_roving,
	_focusWithin,
	_focusScope,
	_drag,
	_swipe,
	_hotkey,
	_fromBind,
	_fmtBind,
	_appliedBind,
	_curMgr,
	_ceiling,
	_bounds,
	_maxWEntries,
	_vlayout,
	_virtMounted,
	_onScreen,
	_clipMin,
	_clipMax,
	_inClip,
	_clipped,
	_touchAreas,
	_touchOrigin,
	_touchKeyboard,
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
	_popOpts,
	_popAttachOpts,
	_vLayoutOpts,
	_vOpts,
	_vVarOpts,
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
	const options: FluxPrimitives.PressableOptions = {}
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
	FluxPrimitives.LayerHost.provide(button, close, { base = 2 })
	const _canvas: Flux.Node<Vector2> = FluxPrimitives.Geometry.measure(button, "AbsoluteCanvasSize")
end

return nil
