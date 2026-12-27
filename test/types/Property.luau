--!strict
--[[
	Compile-time checks for `Flux.property`, `Flux.attr`, `Flux.tag`, `Flux.changed`, `Flux.ref`, and `Flux.clean`: a
	property node takes the property's type, `Flux.tag(inst, name)` gives `boolean`, `Flux.attr(inst, name)` gives
	`unknown`, and directive helpers type-check their arguments strictly. Lint type-checks this file; it is never run.
]]

const Flux = require("../../src")

const box = Instance.new("TextBox")

const text: Flux.Node<string> = Flux.property(box, "Text")
const size: Flux.Node<Vector2> = Flux.property(box, "AbsoluteSize")
const parent: Flux.Node<Instance?> = Flux.property(box, "Parent")
const borderMode: Flux.Node<Enum.BorderMode> = Flux.property(box, "BorderMode")
const selObj: Flux.Node<GuiObject?> = Flux.property(box, "SelectionImageObject")
const tagged: Flux.Node<boolean> = Flux.tag(box, "Focused")
const _name: string = Flux.property(box, "Name"):get()
const _health: unknown = Flux.attr(box, "Health"):get() -- an attribute is `unknown`
const _terse: string = Flux(box, "Text"):get()

const _attrDir: Flux.Directive = Flux.attr("Kind", "Input")
const _tagDir: Flux.Directive = Flux.tag("Focused", true)
const listeners: Flux.Listeners<"Frame"> = {
	Visible = function(visible)
		const _visible: boolean = visible
	end,
	AbsoluteSize = function(size)
		const _size: Vector2 = size
	end,
}
const _checkedListeners: Flux.Directive<Frame> = Flux.changed(listeners)
const _changedDir: Flux.Directive<TextBox> = Flux.changed("Text", function(_v: string) end)
const _cleanDir: Flux.Directive = Flux.clean(function() end)

Flux.edit(box)({
	BorderMode = Flux.signal(Enum.BorderMode.Inset),
	SelectionImageObject = Flux.signal(nil :: GuiObject?),
	Flux.attr("Kind", "Input"),
	Flux.attr({ Level = 2, Score = Flux.signal(10) }),
	Flux.tag("Static"),
	Flux.tag("Active", Flux.model(Flux.signal(true))),
	Flux.tag({
		"Static2",
		Focused = true,
		Cond = Flux.signal(false),
		Active = Flux.model(Flux.signal(true)),
	}),
	Flux.changed("Text", function(_value: string) end),
	Flux.changed({
		Text = function(_value: string) end,
		AbsoluteSize = function(_value: Vector2) end, -- read-only properties have listeners too
	}),
	Flux.changed.attr("Health", function(_value: number) end),
	Flux.changed.attr({
		Health = function(_value: number) end,
	}),
	Flux.changed.tag("Focused", function(_has: boolean) end),
	Flux.changed.tag({
		Focused = function(_has: boolean) end,
	}),
	FocusLost = function() end, -- signals connect at the top level
})

assert(text:peek() == box.Text and tagged:peek() == false and _health == nil)

const unionTarget: TextButton | TextLabel = Instance.new("TextButton")
const unionText: Flux.Node<string> = Flux.property(unionTarget, "Text")
Flux.edit(unionTarget)({
	Text = "Union",
})

const dynamicClass: string = "Frame"
const dynamicInst: Instance = Flux.new(dynamicClass)({ Name = "Dynamic" })
assert(dynamicInst.Name == "Dynamic")

const baseFrameProps: Flux.Props<"Frame"> = { Name = "Merged" }
const _mergedDirect: Frame = Flux.new("Frame")(Flux.merge(baseFrameProps, { ZIndex = 2 }))
const _mergedFrame: Frame = Flux.new("Frame")({ Flux.merge({ Name = "Merged" }, { ZIndex = 2 }) })
const _mergedFrozen: Frame = Flux.new("Frame")({ Flux.merge(table.freeze({ Name = "Frozen" }), { ZIndex = 3 }) })

const function _checkUnionAndSubclass(unionProps: Flux.Props<Frame | TextLabel>, btnProps: Flux.Props<TextButton>)
	const _bg: Flux.PropValue<Color3>? = unionProps.BackgroundColor3
	const _text: Flux.PropValue<string>? = btnProps.Text
	return _bg, _text
end

const NULLABLE_OWN = {
	tag = Flux.prop(nil :: string?),
	opt = Flux.prop() :: Flux.Reactive<number>?,
}
const nullableOwn, nullableRest =
	Flux.split({ Name = "N", tag = "abc" } :: Flux.Props<"Frame", typeof(NULLABLE_OWN)>, NULLABLE_OWN)
const _tagVal: string? = nullableOwn.tag
const _optVal: Flux.Reactive<number>? = nullableOwn.opt
const _restName: Flux.PropValue<string>? = nullableRest.Name

const _onComputed: Flux.Node<number> = Flux.computed(Flux.on(Flux.signal(1), function(v: number): number
	return v + 1
end))
const _refFrameSignal = Flux.signal(nil :: Frame?)
const _refInstanceSignal = Flux.signal(nil :: Instance?)
const _withTypedRefs = Flux.new("Frame")({
	Flux.ref(_refFrameSignal),
	LayoutOrder = _onComputed,
})
const _withInstanceRef = Flux.new("Frame")({ Flux.ref(_refInstanceSignal) })
const _withCallbackRef = Flux.new("Frame")({
	Flux.ref(function(frame: Frame)
		const _ = frame.BackgroundTransparency
	end),
})
const _tweenCfg: Flux.TweenConfig = { Time = 0.25, DelayTime = 0.1 }
const _phase: Flux.ClockPhase = "RenderStepped"
const _scaleMode: Flux.ScaleMode = "width"
const _bps: Flux.Breakpoints = { phone = 600, tablet = 900 }
const _respCfg: Flux.ResponsiveConfig = {
	reference = Vector2.new(1920, 1080),
	mode = "min",
	min = 0.75,
	max = 1.5,
	breakpoints = _bps,
}
const function _configureResponsive()
	const config = Flux.Responsive.config
	config.reference, config.mode, config.min, config.max, config.breakpoints = nil, nil, nil, nil, nil
	config.breakpoints = { phone = 480 }
	config.breakpoints = _bps
	config.breakpoints.tablet = 900
	const _phone: number = config.breakpoints.phone
	const _mode: Flux.ScaleMode = config.mode
end
const _respPartial: Flux.ResponsivePartialConfig = { mode = "width", min = 0.5 }

const _layoutList: { Instance } = {}
table.insert(_layoutList, Flux.gradient({}))
table.insert(_layoutList, Flux.stroke({}))
const _hoverCheckFrame = Flux.new("Frame")({
	NextSelectionLeft = Flux.computed(function(): GuiObject?
		return nil
	end),
})

type RoleName =
	"primary"
	| "onPrimary"
	| "primaryContainer"
	| "onPrimaryContainer"
	| "secondary"
	| "onSecondary"
	| "secondaryContainer"
	| "onSecondaryContainer"
	| "tertiary"
	| "onTertiary"
	| "surface"
	| "onSurface"
	| "surfaceVariant"
	| "onSurfaceVariant"
	| "outline"
	| "outlineVariant"
	| "error"
	| "onError"

const SPLIT_OWN = Flux.own({
	role = Flux.prop("surface" :: Flux.Reactive<RoleName>),
	color = Flux.prop() :: Flux.Reactive<RoleName | Color3>?,
	variant = Flux.prop() :: Flux.Reactive<"small" | "medium" | "large" | "center">?,
	disabled = Flux.prop(false :: Flux.Reactive<boolean>),
})
const function _SplitUnionComp(props: Flux.Props<"Frame", typeof(SPLIT_OWN)>): Frame
	const own, rest = Flux.split(props, SPLIT_OWN)
	return Flux.new("Frame")({
		rest,
		{ Name = own.role },
	})
end

type LargeRole =
	"r01"
	| "r02"
	| "r03"
	| "r04"
	| "r05"
	| "r06"
	| "r07"
	| "r08"
	| "r09"
	| "r10"
	| "r11"
	| "r12"
	| "r13"
	| "r14"
	| "r15"
	| "r16"
	| "r17"
	| "r18"
	| "r19"
	| "r20"
	| "r21"
	| "r22"
	| "r23"
	| "r24"
	| "r25"
	| "r26"
	| "r27"
	| "r28"
	| "r29"
	| "r30"
	| "r31"
	| "r32"
	| "r33"
	| "r34"
	| "r35"
	| "r36"
	| "r37"
	| "r38"
	| "r39"
	| "r40"
	| "r41"
	| "r42"
	| "r43"
	| "r44"
	| "r45"
	| "r46"
	| "r47"
	| "r48"
	| "r49"
	| "r50"
	| "r51"
	| "r52"
	| "r53"
	| "r54"
	| "r55"
	| "r56"
	| "r57"
	| "r58"
	| "r59"
	| "r60"
	| "r61"
	| "r62"
	| "r63"
	| "r64"
	| "r65"
	| "r66"
	| "r67"
	| "r68"
	| "r69"
	| "r70"
	| "r71"
	| "r72"
	| "r73"
	| "r74"
	| "r75"
	| "r76"
	| "r77"
	| "r78"
	| "r79"

const LARGE_CHILD_OWN = Flux.own({
	color = Flux.prop() :: Flux.Reactive<LargeRole | Color3>?,
})
const function _LargeChild(props: Flux.Props<"Frame", typeof(LARGE_CHILD_OWN)>): Frame
	const own, rest = Flux.split(props, LARGE_CHILD_OWN)
	return Flux.new("Frame")({ rest, { Name = own.color and "c" or "d" } })
end

const LARGE_OWN = Flux.own({
	color = Flux.prop() :: Flux.Reactive<LargeRole | Color3>?,
	size = Flux.prop() :: number?,
})
const function _SplitLargeUnionComp(props: Flux.Props<"Frame", typeof(LARGE_OWN)>): Frame
	const own, rest = Flux.split(props, LARGE_OWN)
	const _s: number = own.size or 18
	const _r: Flux.PropValue<string>? = rest.Name
	return Flux.new("Frame")({
		rest,
		_LargeChild({ color = own.color or "r01" :: LargeRole }),
		{ Size = UDim2.fromOffset(_s, _s) },
	})
end

const _singleCleanFrame = Flux.new("Frame")({ Flux.clean(function() end) })
const _cleanConn = box.Changed:Connect(function() end)
const _cleanArrayFrame = Flux.new("Frame")({
	Flux.clean(function() end, _cleanConn, { function() end }),
})
const _condFlag: boolean = true
const _nestedKids: { Frame } = { Flux.new("Frame")({}) }
const _stylePreset = { Name = "Preset" }
const _richChildrenFrame = Flux.new("Frame")({
	if _condFlag then Flux.new("Frame")({}) else nil,
	_nestedKids,
	_stylePreset,
	table.freeze({ Flux.new("Frame")({}) }),
	Flux.Find.Child("Title")({ Text = "Hi" }),
	table.freeze({ Name = "FrozenNested" }),
	{ Name = "InlineNested" },
	Flux.merge({ Name = "A" }, { ZIndex = 2 }),
	function(inst: Instance)
		const _ = inst.Name
	end,
	function(frame: Frame)
		const _ = frame.BackgroundTransparency
	end,
})
const _partialBp = Flux.Responsive.breakpointOf({ breakpoints = { phone = 500 } })
const SPLIT_OWN_DEF = Flux.own({
	gap = Flux.prop(8),
	label = Flux.prop() :: Flux.Reactive<string>,
})
const function _SplitOwnOptional(props: Flux.Props<"Frame", typeof(SPLIT_OWN_DEF)>?): Frame
	const own, rest = Flux.splitOwn(props, SPLIT_OWN_DEF)
	const _g: number = own.gap
	const _l: Flux.Reactive<string>? = own.label
	return Flux.new("Frame")(rest)
end

-- Dynamic class names, strict Find class selectors, Flux.attr/tag reads, Flux(...) overloads, Model/PropValue, and children
const dynClass: string = "Frame"
const _dynInst: Instance = Flux.new(dynClass)({ Name = "Dyn" })
const _findChildClass = Flux.Find.ChildClass("TextButton")({ Text = "Go" })
const _findChildIsA = Flux.Find.ChildIsA("GuiObject")({ Visible = true })
const _findAncClass = Flux.Find.AncestorClass("ScreenGui")({ Enabled = true })
const _findAncIsA = Flux.Find.AncestorIsA("BasePart")({ Anchored = true })
const _findDynClass = Flux.Find.ChildClass(dynClass)({ Name = "DynFound" })
const dynProp: string = "Name"
const _attrNode: Flux.Node<unknown> = Flux.attr(box, "Title")
const _tagNode: Flux.Node<boolean> = Flux.tag(box, "Hot")
const _dynPropNode: Flux.Node<unknown> = Flux.property(box, dynProp)
const anyValue: any = box
const _anyPropNode: Flux.Node<unknown> = Flux.property(anyValue, "Name")
const _fluxAnyProp: Flux.Node<unknown> = Flux(anyValue, "Name")
const _fluxAnyInitial = Flux(anyValue, 5)
const _fluxAnyKey: Flux.Node<unknown> = Flux(box, anyValue)
const _fluxInitial: Flux.Node<boolean | string> = Flux(box.FocusLost, "none")
const _anyClass: Instance = Flux.new(anyValue)({ Name = "Any" })
const _fluxNum: Flux.Node<number> = Flux(42)
const _fluxFn: Flux.Node<string> = Flux(function()
	return "hi"
end)
const _fluxText: Flux.Node<string> = Flux(box, "Text")
const _fluxEvent: Flux.Node<string> = Flux(box.Changed, "initial")
const _parent = Flux.signal(nil :: Instance?)
Flux.new("Frame")({ Parent = Flux.model(_parent) })
Flux.new("Frame")({ Parent = Flux.signal(box) })
const _strSig = Flux.signal("hello")
const _boolSig = Flux.signal(true)
const _strModel: Flux.Model<string> = Flux.model(_strSig)
const _modelNode: Flux.State<string>? = Flux.modelNode(_strModel)
const _propValStatic: Flux.PropValue<string> = "static"
const _propValModel: Flux.PropValue<string> = _strModel
const _frozenNested = table.freeze({ Name = "FrozenChild" })
const _modelBox = Flux.new("TextBox")({
	Text = _strModel,
	Flux.tag("Active", Flux.model(_boolSig)),
	Flux.new("Frame")({}),
	function(inst: TextBox)
		inst.Name = "Actioned"
	end,
	_frozenNested,
	{ { Flux.new("Folder")({}) }, Flux.new("Frame")({}) },
	Flux.portal(Flux.new("Folder")({}), Flux.new("Frame")({})),
	Flux.Find.ChildClass("Frame")({ Name = "FoundChild" }),
	Flux.padding({ x = 12, top = 8, bottom = 8 }),
})

const _postSimDisconnect: () -> () = Flux.Clock.connect("PostSimulation", function(_dt: number) end)
const _contrastDefault: Color3 = Flux.Color.ensureContrast(Color3.new(0.5, 0.5, 0.5), Color3.new(1, 1, 1))
const _contrastTarget: Color3 = Flux.Color.ensureContrast(Color3.new(0.5, 0.5, 0.5), Color3.new(1, 1, 1), 7)
const _shadowStatic: UIShadow = Flux.shadow({ showBehindParent = true, blurRadius = 8 })
const _shadowReactive: UIShadow = Flux.shadow({ showBehindParent = Flux.signal(false) })

-- Frozen directive maps, narrowed tag atoms, attr nil clear, inferred actions, and contravariant Directive<T>
const _inferredActionFrame: Frame = Flux.new("Frame")({
	function(frame)
		const _f: Frame = frame
		const _bg: number = frame.BackgroundTransparency
	end,
	Flux.ref(Flux.signal(nil :: GuiObject?)),
	Flux.ref(function(frame)
		const _sz: Vector2 = frame.AbsoluteSize
	end),
	Flux.changed("AbsoluteSize", function(sz)
		const _x: number = sz.X
	end),
	Flux.changed({
		AbsoluteSize = function(sz)
			const _y: number = sz.Y
		end,
	}),
	Flux.attr("Cleared", nil),
	Flux.attr(table.freeze({ Level = 2 })),
	Flux.tag(table.freeze({ Active = true })),
	Flux.tag(table.freeze({ "StaticFrozen" })),
	Flux.tag(Flux.signal("DynamicTag")),
	Flux.tag(Flux.signal({ "A", "B" })),
	Flux.tag(function(): string?
		return nil
	end),
	Flux.changed(table.freeze({ Name = function(_v: string) end })),
	Flux.changed.attr(table.freeze({ Level = function(_v: number) end })),
	Flux.changed.tag(table.freeze({ Active = function(_has: boolean) end })),
	Flux.changed.tag({
		Active = function(has)
			const _b: boolean = has
		end,
	}),
})
const _frameDirTyped: Flux.Directive<Frame> = Flux.ref(Flux.signal(nil :: Frame?))
const _labelDirTyped: Flux.Directive<TextLabel> = Flux.ref(Flux.signal(nil :: TextLabel?))
const _frameFromInstDir: Flux.Directive = Flux.ref(Flux.signal(nil :: Instance?))
const _labelWithRef: TextLabel = Flux.new("TextLabel")({ _labelDirTyped })
const _childWithSel: Flux.Child = Flux.Find.Child("Title")({ Text = "Hi" })

-- Inline unannotated property getters top-level and inside forKey / show / switch / presence
type InlineRow = { id: number, name: string }
const _inlineGetterCount = Flux.signal(1)
const _inlineGetterList = Flux.signal({ { id = 1, name = "A" } } :: { InlineRow })
const _inlineGetterTab = Flux.signal("a" :: "a" | "b")
const _inlineGetterOpen = Flux.signal(true)
const _inlineGetterTop: TextLabel = Flux.new("TextLabel")({
	Name = function()
		return `Top{_inlineGetterCount()}`
	end,
	Text = function()
		return "hi"
	end,
})
Flux.edit(box)({
	Text = function()
		return `Edited{_inlineGetterCount()}`
	end,
})
const _inlineGetterControlFlow: Frame = Flux.new("Frame")({
	Flux.forKey(_inlineGetterList, function(item: InlineRow)
		return item.id
	end, function(_id, row: () -> InlineRow)
		return Flux.new("TextLabel")({
			Name = function()
				return `Row{row().id}`
			end,
			Text = function()
				return row().name
			end,
		})
	end),
	Flux.show(_inlineGetterOpen, function()
		return Flux.new("TextLabel")({
			Text = function()
				return `Open{_inlineGetterCount()}`
			end,
		})
	end),
	Flux.switch(_inlineGetterTab)({
		a = function()
			return Flux.new("TextLabel")({
				Text = function()
					return "tab-a"
				end,
			})
		end,
		[Flux.otherwise] = function()
			return Flux.new("TextLabel")({
				Text = function()
					return "tab-other"
				end,
			})
		end,
	}),
	Flux.presence(_inlineGetterOpen, function()
		return Flux.new("TextLabel")({
			Text = function()
				return "present"
			end,
		})
	end),
})

-- Narrowed optional State<TextBox?> from Flux.split passed to Flux.ref
const SPLIT_REF_OWN = Flux.own({
	inputRef = Flux.prop() :: Flux.State<TextBox?>?,
})
const function _SplitRefComp(props: Flux.Props<"Frame", typeof(SPLIT_REF_OWN)>): Frame
	const own, rest = Flux.split(props, SPLIT_REF_OWN)
	return Flux.new("Frame")({
		Flux.new("TextBox")({
			if own.inputRef then Flux.ref(own.inputRef) else nil,
		}),
		rest,
	})
end

const _unionKey: "Text" | "Name" = "Text"
const _unionPropNode: Flux.Node<string> = Flux.property(box, _unionKey)
const _cornerSidesSig = Flux.signal({ top = 8, bottom = 0 } :: Flux.CornerSides)
const _reactiveCorner: UICorner = Flux.corner(_cornerSidesSig)
const _strokeEnabled: UIStroke = Flux.stroke({ enabled = Flux.signal(true), zIndex = 2 })
const _frozenChildren: Flux.Children = table.freeze({
	if _condFlag then Flux.new("Frame")({}) else nil,
	Flux.new("TextLabel")({}),
})

-- Scriptable Roblox callbacks, union Instance? Adornee normalization, scoped Flux.changed, and direct handle cleanups
const _remoteFn: RemoteFunction = Flux.new("RemoteFunction")({
	OnServerInvoke = function(_player: Player, ...: any): ...any
		return true
	end,
})
const _bindableFn: BindableFunction = Flux.new("BindableFunction")({
	OnInvoke = function(...: any): ...any
		return 42
	end,
})
const _adornTarget: SelectionBox | BillboardGui = Instance.new("SelectionBox")
const _adornNil = Flux.edit(_adornTarget)({ Adornee = nil })
const _adornSig = Flux.edit(_adornTarget)({ Adornee = Flux.signal(nil :: Instance?) })
const _frameChangedVis: Frame = Flux.new("Frame")({
	Flux.changed("Visible", function(v: boolean)
		const _b: boolean = v
	end),
})
const _screenChangedEn: ScreenGui = Flux.new("ScreenGui")({
	Flux.changed("Enabled", function(v: boolean)
		const _b: boolean = v
	end),
})
const function _chatChangedFocused(chatBar: ChatInputBarConfiguration)
	return Flux.edit(chatBar)({
		Flux.changed("IsFocused", function(v: boolean)
			const _b: boolean = v
		end),
	})
end
const _anyInst: Instance = Instance.new("Folder")
const _instChangedName = Flux.edit(_anyInst)({
	Flux.changed("Name", function(v: string)
		const _s: string = v
	end),
})
const _cleanHandlesFrame: Frame = Flux.new("Frame")({
	Flux.clean(Flux.spring(0)),
	Flux.clean(Flux.tween(0)),
	Flux.clean(Flux.Clock.slot()),
	Flux.clean(Flux.scope(function() end)),
	Flux.clean(Flux.signal(0)),
})

return {
	text,
	size,
	parent,
	borderMode,
	selObj,
	tagged,
	_attrDir,
	_tagDir,
	_changedDir,
	_cleanDir,
	unionText,
	_mergedFrame,
	_mergedFrozen,
	_checkUnionAndSubclass,
	_tagVal,
	_optVal,
	_restName,
	_withTypedRefs,
	_withInstanceRef,
	_withCallbackRef,
	_onComputed,
	_tweenCfg,
	_phase,
	_scaleMode,
	_bps,
	_respCfg,
	_configureResponsive,
	_respPartial,
	_layoutList,
	_hoverCheckFrame,
	_SplitUnionComp,
	_SplitLargeUnionComp,
	_singleCleanFrame,
	_partialBp,
	_SplitOwnOptional,
	_dynInst,
	_findChildClass,
	_findChildIsA,
	_findAncClass,
	_findAncIsA,
	_findDynClass,
	_attrNode,
	_tagNode,
	_dynPropNode,
	_fluxNum,
	_fluxFn,
	_fluxText,
	_modelNode,
	_propValStatic,
	_propValModel,
	_modelBox,
	_postSimDisconnect,
	_contrastDefault,
	_contrastTarget,
	_shadowStatic,
	_shadowReactive,
	_inferredActionFrame,
	_frameDirTyped,
	_frameFromInstDir,
	_labelWithRef,
	_childWithSel,
	_inlineGetterTop,
	_inlineGetterControlFlow,
	_SplitRefComp,
	_unionPropNode,
	_reactiveCorner,
	_strokeEnabled,
	_frozenChildren,
	_remoteFn,
	_bindableFn,
	_adornNil,
	_adornSig,
	_frameChangedVis,
	_screenChangedEn,
	_chatChangedFocused,
	_instChangedName,
	_cleanHandlesFrame,
}
