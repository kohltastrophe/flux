--!strict
--[[
	Compile-fail checks for the FluxPrimitives barrel. Lint requires a type error on each marked line.
]]

const FluxPrimitives = require("../../../src")
const Flux = FluxPrimitives.Flux

-- Touch a real export first so missing-key checks stay active across large barrel tables.
const _helper = FluxPrimitives.LayerHost.nonexistent -- expect-error: LayerHost has no such member
const _missing = FluxPrimitives.nonexistent -- expect-error: barrel has no such export
const _noMaterial = FluxPrimitives.Material -- expect-error: Material does not exist here
const _noTheme = FluxPrimitives.Theme -- expect-error: Theme belongs in Material, not FluxPrimitives
const _noTesting = FluxPrimitives.Testing -- expect-error: Testing is internal and not exported on the public barrel
const _noCompat = FluxPrimitives.Compat -- expect-error: Compat was removed; use Flux.Compat
const _noPresence = FluxPrimitives.Presence -- expect-error: Presence was removed
const _noFocusPressed = FluxPrimitives.Focus.pressed -- expect-error: Focus.pressed lives on Testing seam
const _noLayerHostMeasure = FluxPrimitives.LayerHost.measure -- expect-error: pruned Geometry re-export from LayerHost
const _noLayerHostDisplay = FluxPrimitives.LayerHost.provideDisplay -- expect-error: provideDisplay moved to Testing
const _noDragPointer = FluxPrimitives.Drag.pointer -- expect-error: pruned Pointer re-export from Drag

const field = FluxPrimitives.Controllable.field
field({ checked = "yes" }, "checked", false) -- expect-error: incompatible controlled value
field({ defaultChecked = 1 }, "checked", false) -- expect-error: incompatible default
field({ onCheckedChange = function(_: string) end }, "checked", false) -- expect-error: incompatible handler
FluxPrimitives.Controllable.open({ open = 1 }) -- expect-error: open expects a boolean source
FluxPrimitives.Controllable.open({ open = Flux.model(Flux.signal(1)) }) -- expect-error: open cannot write booleans to a number model
const binding = FluxPrimitives.Hotkeys.bind("A", function() end)
binding.combos[1].key = "B" -- expect-error: keys are part of the immutable binding
binding.combos[1].held[1] = "C" -- expect-error: held keys are immutable
binding.combos[1] = binding.combos[2] -- expect-error: registered combo slots are immutable

const _noChildren = FluxPrimitives.Children -- expect-error: Children moved to Flux.takeChildren
const _noClockSlot = FluxPrimitives.ClockSlot -- expect-error: ClockSlot moved to Flux.Clock.slot
const _noHere = FluxPrimitives.Here -- expect-error: Here moved to Flux.here
const _noSurfaceFade = FluxPrimitives.SurfaceFade -- expect-error: SurfaceFade moved up to Material
const _noSearch = FluxPrimitives.Search -- expect-error: Search moved up to Material
const _noTransient = FluxPrimitives.Transient -- expect-error: Transient moved up to Material
const _noOverlayGroup = FluxPrimitives.OverlayGroup -- expect-error: OverlayGroup folded into Overlay
const _noSelectionImage = FluxPrimitives.SelectionImage -- expect-error: SelectionImage folded into Focus
const _noPathGuard = FluxPrimitives.PathGuard -- expect-error: PathGuard moved up to Material
const _noInsetSpace = FluxPrimitives.Overlay.insetSpace -- expect-error: insetSpace moved up to Material
const _noHotkeyRecorder = FluxPrimitives.Hotkeys.recorder -- expect-error: Hotkeys.recorder moved up to material-tools
const _noWindowMinimized = FluxPrimitives.WindowManager.minimized -- expect-error: WindowManager has no minimized presenter

-- Deleted non-UI utilities and absorbed standalone modules
const _noUserLookup = FluxPrimitives.UserLookup -- expect-error: UserLookup was removed
const _noFuzzy = FluxPrimitives.Fuzzy -- expect-error: Fuzzy was removed
const _noDateMath = FluxPrimitives.DateMath -- expect-error: DateMath was removed
const _noFrameBudget = FluxPrimitives.FrameBudget -- expect-error: FrameBudget was removed
const _noVariants = FluxPrimitives.Variants -- expect-error: Variants was removed
const _noFormat = FluxPrimitives.Format -- expect-error: Format was removed
const _noSecondary = FluxPrimitives.Secondary -- expect-error: Secondary folded into Pressable.secondary
const _noValueList = FluxPrimitives.ValueList -- expect-error: ValueList folded into Controllable.list
FluxPrimitives.Geometry.measure(Instance.new("Frame"), "Abslt") -- expect-error: not a measurable property
const _noDraft = FluxPrimitives.Draft -- expect-error: Draft folded into Controllable.draft
const _noFocusScope = FluxPrimitives.FocusScope -- expect-error: FocusScope folded into Focus.scope
const _noFocusWithin = FluxPrimitives.FocusWithin -- expect-error: FocusWithin folded into Focus.within
const _noRovingFocus = FluxPrimitives.RovingFocus -- expect-error: RovingFocus folded into Focus.roving

const _leakedOpenProps: FluxPrimitives.OpenProps = nil :: any -- expect-error: bare OpenProps alias is not exported
const _leakedSearchProps: FluxPrimitives.SearchProps = nil :: any -- expect-error: *Props aliases are not exported
const _noPopperAttached: FluxPrimitives.PopperAttached = nil :: any -- expect-error: PopperAttached renamed to Popper
const _noHotkeysOptions: FluxPrimitives.HotkeysOptions = nil :: any -- expect-error: renamed to HotkeyOptions
const _noVirtMount = FluxPrimitives.Virtualizer.mount -- expect-error: Virtualizer.mount renamed to Virtualizer.new
const _noPopAttach = FluxPrimitives.Popper.attach -- expect-error: Popper.attach renamed to Popper.new
const _noHoldModal = FluxPrimitives.Overlay.holdModal -- expect-error: Overlay.holdModal renamed to Overlay.modal

const _badLayerName = FluxPrimitives.LayerHost.get("notALayer") -- expect-error: unknown LayerName
const _badLayerOpts = FluxPrimitives.LayerHost.get("window", "bad") -- expect-error: options is Options?
const _badLayerInsets = FluxPrimitives.LayerHost.get("window", { insets = "topbar" }) -- expect-error: insets is Enum.ScreenInsets

const _badProvide = FluxPrimitives.Pressable.provide({ hitTarget = "big" }, function() end) -- expect-error: hitTarget is Reactive<number>
const _badFeedbackKind = FluxPrimitives.Pressable.emitFeedback({ kind = "bounce", sound = true, haptics = false }) -- expect-error: kind is "press" | "hover"

const _badGate = FluxPrimitives.LayoutReady.registerGate("pending") -- expect-error: gate is () -> boolean
const _badSecondary = FluxPrimitives.Pressable.secondary(Instance.new("Frame"), {
	onSecondary = function() end,
	longPress = 0.5, -- expect-error: longPress is boolean?
})
const _badPointer = FluxPrimitives.Pointer.follow(nil :: any, function() end, nil, { axis = "z" }) -- expect-error: axis is PointerAxis

const _badAdjust = FluxPrimitives.Adjust.drag({
	targets = {},
	area = Instance.new("Frame"),
	onMove = function() end,
	onStart = 123, -- expect-error: onStart is () -> ()
})
const _noAdjustTuple: () -> () =
	FluxPrimitives.Adjust.drag({ targets = {}, area = Instance.new("Frame"), onMove = function() end }) -- expect-error: drag returns a handle, not a node and a stop function

const _badFwOpts: FluxPrimitives.FocusWithinOptions = { except = Instance.new("Frame") } -- expect-error: except is { GuiObject }?
const _badFsOpts: FluxPrimitives.FocusScopeOptions = { trap = "yes" } -- expect-error: trap is boolean?
const _badPopOpts: FluxPrimitives.PopperOptions = { side = "diagonal" } -- expect-error: side is PopperSide?
const _badTrackProp: number = FluxPrimitives.Geometry.track(Instance.new("Frame"), "Name"):get() -- expect-error: Frame.Name is string, not number
const cache = FluxPrimitives.LookupCache.new<<string, number>>()
const function findNumber()
	return 42
end
const function findString()
	return "wrong"
end
cache.once(nil, findNumber) -- expect-error: slots must be strings
cache.once("answer", findString) -- expect-error: concurrent callers share a number result
const function render()
	return Instance.new("Frame")
end
const function height(row: number)
	return 20 + row
end
const _both: FluxPrimitives.VirtualizerOptions = { count = 10, size = 20, rowSize = height, render = render } -- expect-error: choose one sizing mode
const _neither: FluxPrimitives.VirtualizerOptions = { count = 10, render = render } -- expect-error: choose a sizing mode
const _rowTypes: FluxPrimitives.VirtualizerOptions = {
	count = 10,
	rowSize = function(row)
		const _badRow: string = row -- expect-error: row is a number
		return 20
	end,
	render = function(index)
		const _badIndex: string = index() -- expect-error: index reads number
		return Instance.new("Frame")
	end,
}
const _badMaxPool: FluxPrimitives.VirtualizerOptions = {
	count = 10,
	size = 20,
	maxPool = "many", -- expect-error: maxPool is number?
	render = function()
		return Instance.new("Frame")
	end,
}

const _ = {
	_helper,
	_missing,
	_noMaterial,
	_noTheme,
	_noTesting,
	_noCompat,
	_noPresence,
	_noFocusPressed,
	_noLayerHostMeasure,
	_noLayerHostDisplay,
	_noDragPointer,
	_noChildren,
	_noClockSlot,
	_noHere,
	_noSurfaceFade,
	_noSearch,
	_noTransient,
	_noOverlayGroup,
	_noSelectionImage,
	_noPathGuard,
	_noInsetSpace,
	_noHotkeyRecorder,
	_noWindowMinimized,
	_noUserLookup,
	_noFuzzy,
	_noDateMath,
	_noFrameBudget,
	_noVariants,
	_noFormat,
	_noSecondary,
	_noValueList,
	_noDraft,
	_noFocusScope,
	_noFocusWithin,
	_noRovingFocus,
	_leakedOpenProps,
	_leakedSearchProps,
	_noPopperAttached,
	_noHotkeysOptions,
	_noVirtMount,
	_noPopAttach,
	_noHoldModal,
	_badLayerName,
	_badLayerOpts,
	_badLayerInsets,
	_badProvide,
	_badFeedbackKind,
	_badGate,
	_badSecondary,
	_badPointer,
	_badAdjust,
	_badFwOpts,
	_badFsOpts,
	_badPopOpts,
	_badTrackProp,
	_badMaxPool,
}

return nil
