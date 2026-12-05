--!strict
--[[
	Compile-time checks: the barrel types every path it exports, and primitives accept reactive inputs and options.
	`fail/Barrel.luau` checks that bad input errors.
]]

const Flux = require("../../src/Flux")
const FluxPrimitives = require("../../src")

const _ns: FluxPrimitives.Namespace = FluxPrimitives
const _dat: Flux.Datatypes = Flux.Compat

const count: FluxPrimitives.Node<number> = FluxPrimitives.Flux.signal(0)
const sig: FluxPrimitives.Signal<number> = FluxPrimitives.Flux.signal(1)
const _sigVal: number = sig:get()
const _computed: FluxPrimitives.Node<string> = FluxPrimitives.Flux.computed(function(): string
	return `{count:get()}`
end)
const _frame: Frame = FluxPrimitives.Flux.new("Frame")({ Name = _computed })

-- Flux 0.6.0 primitives re-exported through FluxPrimitives.Flux
const _slot: Flux.ClockSlot = FluxPrimitives.Flux.Clock.slot()
const _here: Flux.Here = FluxPrimitives.Flux.here()
const _taken: Flux.Children, _takenRest = FluxPrimitives.Flux.takeChildren({ _frame, Name = "Keep" }, 0)

-- Format
const _sec: number? = FluxPrimitives.Format.Duration.parse("1d 2h")
const _durFmt: string = FluxPrimitives.Format.Duration.compact(0, { zero = "Now", negative = "Past" })
const _hr: number? = FluxPrimitives.Format.TimeOfDay.parse("6:30 pm")
const _tod: string = FluxPrimitives.Format.TimeOfDay.format(6.5, { hour12 = true })
const _num: string = FluxPrimitives.Format.Number.commas(123456)
const _relStyle: FluxPrimitives.RelativeStyle = "short"
const _rel: string = FluxPrimitives.Format.Relative.format(100, { style = _relStyle })
const _rich: string = FluxPrimitives.Format.Rich.highlight("hello", "he", { bold = true })

-- Pure & Core
const _checked: FluxPrimitives.Controllable<boolean> = FluxPrimitives.Controllable.value({ defaultValue = true }, false)
const _open: FluxPrimitives.ControllableOpen = FluxPrimitives.Controllable.open({ open = Flux.signal(false) })
const _listVal: FluxPrimitives.ValueListValue = FluxPrimitives.ValueList.toggle({ "a" }, "b", { multiple = true })
const _day: number = FluxPrimitives.DateMath.fromParts(2026, 9, 17)
const _dayState: FluxPrimitives.DateDayState = FluxPrimitives.DateMath.stateOf("single", _day, _day)
const _draft: FluxPrimitives.Draft = FluxPrimitives.Draft.new({
	format = function(): string
		return "0"
	end,
})
const _handles: FluxPrimitives.Handles<Instance, string> = FluxPrimitives.Handles.new<<Instance, string>>()
const _cache: FluxPrimitives.LookupCache<string, number> = FluxPrimitives.LookupCache.new<<string, number>>(10)
const _fuzzy: { FluxPrimitives.FuzzyMatch<string> } = FluxPrimitives.Fuzzy.rank("a", { "abc" })
const _job: FluxPrimitives.FrameBudgetJob = FluxPrimitives.FrameBudget.run(
	function(cp: FluxPrimitives.FrameBudgetCheckpoint)
		cp()
		return true
	end
)
const _selImg: Frame = FluxPrimitives.FocusScope.blankSelectionImage()
const _userCfg: FluxPrimitives.UserLookupConfig = { ttl = 60, capacity = 128 }
FluxPrimitives.UserLookup.configure(_userCfg)
const _userInfo: FluxPrimitives.UserInfo? = FluxPrimitives.UserLookup.byId(1)
const _userByQuery: FluxPrimitives.UserInfo? = FluxPrimitives.UserLookup.byQuery("Roblox")
const _userPeek: FluxPrimitives.UserInfo? = FluxPrimitives.UserLookup.peek(1)
FluxPrimitives.UserLookup.remember(1, _userInfo)
const _userUnwatch: () -> () = FluxPrimitives.UserLookup.watch(1, function() end)
FluxPrimitives.UserLookup.invalidate(1)
FluxPrimitives.UserLookup.clear()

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
const _modalHost: Instance = FluxPrimitives.LayerHost.get(_layer, _layerOpts)
const _backdrop: Instance = FluxPrimitives.LayerHost.backdrop("modal", 1000)
const _portal: FluxPrimitives.Portal = FluxPrimitives.LayerHost.portal("popover", _frame, { base = 100 })
const _base: FluxPrimitives.Reactive<number>? = FluxPrimitives.LayerHost.provideBase(count, function()
	return FluxPrimitives.LayerHost.currentBase()
end)
const _displayOverride: FluxPrimitives.LayerDisplayOverride = { topbarHeight = 58 }
const _provideOpts: FluxPrimitives.LayerProvideOptions = { base = count, display = _displayOverride }
const _providedVal: number = FluxPrimitives.LayerHost.provide(_frame, function(): number
	return 1
end, _provideOpts)

-- Variants
const _variantsDef: FluxPrimitives.VariantsDefinition<{ size: number }, { size: { sm: { size: number } } }> = {
	base = { size = 12 },
	variants = { size = { sm = { size = 10 } } },
	defaults = { size = "sm" },
}
const _variants = FluxPrimitives.Variants.new(_variantsDef)
const _resolvedVariant = _variants({ size = "sm" })
const _literalVariants = FluxPrimitives.Variants.new({
	base = { height = 40 },
	variants = {
		variant = { filled = { height = 40 }, tonal = { height = 36 } },
		size = { sm = { height = 32 }, md = {} },
	},
	defaults = { variant = "filled", size = "md" },
})
const _variantChoice: Flux.Reactive<"filled" | "tonal"> = Flux.signal("filled" :: "filled" | "tonal")
const _literalDirect = _literalVariants({ variant = "filled", size = "sm" })
const _literalNode = _literalVariants:node({ variant = _variantChoice, size = "sm" })
const _extendedVariants = _literalVariants:extend({
	variants = {
		variant = { outlined = { height = 38 } },
		shape = { round = {} },
	},
})
const _extendedStyle = _extendedVariants({ variant = "outlined", shape = "round", size = "sm" })
const _wideVariants: FluxPrimitives.Variants<{ height: number }> = _literalVariants
const _wideExtended: FluxPrimitives.Variants<{ height: number }> = _extendedVariants

-- Pressable, Secondary & Adjust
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
		return FluxPrimitives.Pressable.new(_btn, { hitArea = area, onPress = function() end })
	end
)
const _stopSecondary: () -> () = FluxPrimitives.Secondary.attach(_frame, function(_pos: Vector2) end, {
	longPress = true,
})
const _dragging: Flux.Node<boolean>, _stopAdjustDrag: () -> () = FluxPrimitives.Adjust.drag({
	targets = { _frame },
	area = _frame,
	onMove = function(_pos: Vector2) end,
	onStart = function() end,
	onFeedback = function(_ev: FluxPrimitives.FeedbackEvent) end,
})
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

const _dimLayer: FluxPrimitives.DismissableLayer = FluxPrimitives.DismissableLayer.new(_frame, {
	onDismiss = function(_reason: FluxPrimitives.DismissReason) end,
})
const _roving: FluxPrimitives.RovingFocus = FluxPrimitives.RovingFocus.new(_frame, {
	items = function(): { any }
		return {}
	end,
})
const _focusWithin: FluxPrimitives.FocusWithin = FluxPrimitives.FocusWithin.new(_frame)
const _focusScope: FluxPrimitives.FocusScope = FluxPrimitives.FocusScope.new(_frame)
const _drag: FluxPrimitives.Drag = FluxPrimitives.Drag.new({
	size = function(): Vector2
		return Vector2.new(10, 10)
	end,
	area = function(): Vector2
		return Vector2.new(100, 100)
	end,
})
const _swipe: FluxPrimitives.Swipe = FluxPrimitives.Swipe.new(_frame, { axis = "x", onSwipe = function() end })
const _hotkey: FluxPrimitives.Hotkey = FluxPrimitives.Hotkeys.bind("Ctrl+K", function() end)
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
const _bounds: Vector2 = FluxPrimitives.TextMeasure.bounds("hi", { size = 16 })
const _vlayout: FluxPrimitives.VirtualizerLayout = FluxPrimitives.Virtualizer.layout({ count = 10, size = 20 })
const _onScreen: boolean = FluxPrimitives.Visible.now(_frame)
const _touchAreas: Flux.Node<{ FluxPrimitives.TouchArea }> = FluxPrimitives.TouchControls.areas()
const _touchOrigin: Vector2 = FluxPrimitives.TouchControls.origin()
const _touchKeyboard: Flux.Node<FluxPrimitives.TouchArea?> = FluxPrimitives.TouchControls.keyboard()
const _touchAreasNow: { FluxPrimitives.TouchArea } = FluxPrimitives.TouchControls.areasNow()
const _touchKeyboardNow: FluxPrimitives.TouchArea? = FluxPrimitives.TouchControls.keyboardNow()
const _coreRelease: () -> () = FluxPrimitives.CoreGui.hide({ chat = true })
const _tickerStop: FluxPrimitives.TickerStop = FluxPrimitives.Ticker.frame(nil, function() end)

-- Exported option & helper type checks
const _durUnit: FluxPrimitives.DurationUnit = "second"
const _durOpts: FluxPrimitives.DurationFormatOptions = { units = 2 }
const _relOpts: FluxPrimitives.RelativeOptions = { style = "short" }
const _todOpts: FluxPrimitives.TimeOfDayOptions = { hour12 = true, words = true }
const _fuzzyOpts: FluxPrimitives.FuzzyOptions<string> = { limit = 5, maxDistance = 2 }
const _fuzzyOptsAny: FluxPrimitives.FuzzyOptions = { limit = 3 }
const _fbOpts: FluxPrimitives.FrameBudgetOptions = { budget = 0.004 }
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
const _hkOpts: FluxPrimitives.HotkeysOptions = { description = "Open" }
const _secOpts: FluxPrimitives.SecondaryOptions = { longPress = true }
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
	render = function(_index: Flux.Node<number?>): GuiObject
		return _frame
	end,
}
const _vVarOpts: FluxPrimitives.VirtualizerOptions = {
	count = 10,
	rowSize = function(row: number): number
		return 20 + row
	end,
	render = function(_index: Flux.Node<number?>): GuiObject
		return _frame
	end,
}
const _cleanHandles: { Flux.Cleanable } = {
	_draft,
	_job,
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
}
_draft:Destroy()
_job:Destroy()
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
const _varStyle: FluxPrimitives.VariantStyle = { TextColor3 = Color3.new(1, 1, 1) }
const _extStyled = FluxPrimitives.Variants
	.new({
		base = { height = 40 },
		variants = { variant = { filled = { height = 44 }, tonal = { height = 42 } } },
	})
	:extend({
		variants = { size = { sm = { height = 32 } } },
	})
const _extSelection = _extStyled({ variant = "filled", size = "sm" })
FluxPrimitives.Overlay.hold(Flux.signal(true), function()
	return function() end
end)

const _ = {
	_dat,
	_slot,
	_here,
	_taken,
	_takenRest,
	_sec,
	_durFmt,
	_hr,
	_tod,
	_num,
	_rel,
	_rich,
	_checked,
	_open,
	_listVal,
	_dayState,
	_draft,
	_handles,
	_cache,
	_fuzzy,
	_job,
	_selImg,
	_sigVal,
	_userInfo,
	_userByQuery,
	_userPeek,
	_userUnwatch,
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
	_variants,
	_resolvedVariant,
	_literalVariants,
	_literalDirect,
	_literalNode,
	_extendedVariants,
	_extendedStyle,
	_wideVariants,
	_wideExtended,
	_press,
	_stopSecondary,
	_dragging,
	_stopAdjustDrag,
	_stopAdjustKeys,
	_unregGate,
	_ready,
	_placement,
	_attachedPopper,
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
	_curMgr,
	_ceiling,
	_bounds,
	_vlayout,
	_onScreen,
	_touchAreas,
	_touchOrigin,
	_touchKeyboard,
	_touchAreasNow,
	_touchKeyboardNow,
	_coreRelease,
	_tickerStop,
	_durUnit,
	_durOpts,
	_relOpts,
	_todOpts,
	_fuzzyOpts,
	_fuzzyOptsAny,
	_fbOpts,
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
	_varStyle,
	_extSelection,
}

const _typingNode: Flux.Node<boolean> = FluxPrimitives.Input.typing
const _chatNow: boolean = FluxPrimitives.Input.chatFocusedNow()
const _maxW: Flux.Node<number> = FluxPrimitives.TextMeasure.maxWidth({ "One", "Two" }, { size = 14 })
const _batchUsers: { [number]: FluxPrimitives.UserInfo } = FluxPrimitives.UserLookup.byIds({ 1, 2 })
const _visOnceStop: () -> () = FluxPrimitives.Visible.once(Instance.new("Frame"), function() end)
const _coreState: Flux.Node<FluxPrimitives.CoreGuiSnapshot> = FluxPrimitives.CoreGui.state
const _coreHidden: Flux.Node<boolean> = FluxPrimitives.CoreGui.hidden
const _lookupBackend: FluxPrimitives.UserLookupBackend = {}
const _varCompound: FluxPrimitives.VariantCompound = {}
local _ =
	{ _typingNode, _chatNow, _maxW, _batchUsers, _visOnceStop, _coreState, _coreHidden, _lookupBackend, _varCompound }

return nil
