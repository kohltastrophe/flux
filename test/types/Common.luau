--!strict
--[[
	Real-world common Flux usage under the Luau New Type Solver: unannotated control-flow callbacks, plain and frozen
	style tables passed directly to `Flux.new` / `Flux.edit`, component authoring with `Flux.own` union-literal props,
	directives, layout helpers, reactive bindings, and control flow. Lint type-checks this file; it is never run.
]]

const Flux = require("../../src")

-- 1. Signals, computeds, springs, tweens, and reactive bindings
const count = Flux.signal(0)
const name = Flux.signal("World")
const open = Flux.signal(true)
const color = Flux.signal(Color3.new(1, 0, 0))
const doubled = Flux.computed(function()
	return count() * 2
end)
const animAlpha = Flux.spring(function()
	return if open() then 0 else 1
end)
const animSize = Flux.tween(function()
	return if open() then UDim2.fromOffset(200, 40) else UDim2.fromOffset(100, 40)
end, { Time = 0.2 })

-- 2. Idiomatic Flux.new with string+table call syntax, mixed props, events, layout, directives, and control flow
const frameRef = Flux.signal(nil :: Frame?)
const textSig = Flux.signal("Hello")
const items = Flux.signal({ "A", "B", "C" })
const rows = Flux.signal({ { id = 1, label = "One" }, { id = 2, label = "Two" } })
const tab = Flux.signal("home" :: "home" | "settings")
const user = Flux.signal(nil :: { name: string }?)

const card = Flux.new "Frame" {
	Name = "Card",
	Size = animSize,
	BackgroundColor3 = color,
	BackgroundTransparency = animAlpha,
	Visible = open,
	AutomaticSize = Enum.AutomaticSize.Y,
	LayoutOrder = doubled,

	Flux.padding(12),
	Flux.corner(8),
	Flux.stroke({ color = color, thickness = 1 }),
	Flux.list({ direction = "y", gap = 8 }),

	Flux.attr("Role", "Card"),
	Flux.attr({ Count = count, Label = name, Active = open }),
	Flux.attr(table.freeze({ Frozen = true })),
	Flux.tag("Card"),
	Flux.tag("Open", open),
	Flux.tag({
		"Interactive",
		Selected = open,
		Active = function()
			return count() > 0
		end,
	}),
	Flux.tag(table.freeze({ "FrozenTag", On = true })),
	Flux.ref(frameRef),
	Flux.ref(function(f: Frame)
		print(f.Name)
	end),
	Flux.ref(function(f)
		print(f.Name)
	end),
	Flux.changed("AbsoluteSize", function(sz)
		print(sz)
	end),
	Flux.changed({
		Visible = function(v)
			print(v)
		end,
	}),
	Flux.changed.attr("Role", function(v)
		print(v)
	end),
	Flux.changed.tag("Card", function(has)
		const _b: boolean = has
	end),
	Flux.clean(function() end),

	Flux.new "TextLabel" {
		Text = function()
			return `Hello {name()} ({count()})`
		end,
		TextColor3 = Color3.new(1, 1, 1),
		Size = UDim2.new(1, 0, 0, 24),
	},

	Flux.new "TextBox" {
		Text = Flux.model(textSig),
		PlaceholderText = "Type here",
		FocusLost = function(enterPressed)
			if enterPressed then
				count:set(count() + 1)
			end
		end,
	},

	Flux.new "TextButton" {
		Text = "Click",
		Activated = function(input, clicks)
			const _i: InputObject = input
			const _c: number = clicks
			count:set(count() + 1)
		end,
	},

	if open() then Flux.new "Frame" { Name = "Cond" } else nil,

	-- Unannotated control-flow callbacks
	Flux.show(user, function(u)
		return Flux.new "TextLabel" {
			Text = function()
				return u().name
			end,
		}
	end),

	Flux.presence(open, function(exiting, done)
		if exiting() then
			done()
		end
		return Flux.new "Frame" {
			BackgroundTransparency = function()
				return if exiting() then 1 else 0
			end,
		}
	end),

	Flux.forIndex(items, function(idx, item)
		return Flux.new "TextLabel" {
			LayoutOrder = idx,
			Text = item,
		}
	end),

	Flux.forValue(items, function(idx, val)
		return Flux.new "TextLabel" {
			LayoutOrder = idx,
			Text = val,
		}
	end),

	Flux.forKey(rows, function(r)
		return r.id
	end, function(idx, row)
		return Flux.new "TextLabel" {
			LayoutOrder = idx,
			Text = function()
				return row().label
			end,
		}
	end),

	Flux.switch(tab) {
		home = function()
			return Flux.new "TextLabel" { Text = "Home" }
		end,
		settings = function()
			return Flux.new "TextLabel" { Text = "Settings" }
		end,
	},
}

-- 3. Reusable style tables: typed Flux.Props<"Class"> passed directly, or plain/frozen/reactive tables nested in { ... }
const typedStyle: Flux.Props<"Frame"> = {
	BackgroundColor3 = Color3.new(0.1, 0.1, 0.1),
	BorderSizePixel = 0,
}
const plainStyle = {
	BackgroundColor3 = Color3.new(0.1, 0.1, 0.1),
	BorderSizePixel = 0,
}
const frozenStyle = table.freeze({
	BackgroundColor3 = Color3.new(0.2, 0.2, 0.2),
	BorderSizePixel = 0,
})
const reactiveStyle = {
	Text = name,
	Visible = open,
}
const _fromTyped = Flux.new "Frame"(typedStyle)
const _editTyped = Flux.edit(card)(typedStyle)
const _fromMerged = Flux.new "Frame"(Flux.merge(typedStyle, { Name = "MergedCard" }))
const _fromPlain = Flux.new "Frame" { plainStyle, Size = UDim2.fromOffset(80, 32) }
const _fromFrozen = Flux.new "Frame" { frozenStyle }
const _fromReactive = Flux.new "TextLabel" { reactiveStyle }
const _editPlain = Flux.edit(card) { plainStyle, frozenStyle }

-- 4. Component authoring with Flux.own defaults, split, splitOwn, takeChildren, union-literal props, and children
const BUTTON_BASE = Flux.own({
	label = Flux.prop() :: Flux.Reactive<string>,
	onClick = Flux.prop() :: (() -> ())?,
})
const BUTTON_OWN = Flux.own(BUTTON_BASE, {
	variant = Flux.prop("primary" :: "primary" | "ghost"),
	size = Flux.prop("md" :: "sm" | "md" | "lg"),
})

const function Button(props: Flux.Props<"TextButton", typeof(BUTTON_OWN)>): TextButton
	const own, rest = Flux.split(props, BUTTON_OWN)
	const _v: "primary" | "ghost" = own.variant
	const _s: "sm" | "md" | "lg" = own.size
	return Flux.new "TextButton" {
		Text = own.label,
		Activated = function()
			if own.onClick then
				own.onClick()
			end
		end,
		Flux.attr("Variant", own.variant),
		rest,
	}
end

const _btn1 = Button({
	label = "Save",
	variant = "ghost",
	size = "lg",
	Size = UDim2.fromOffset(120, 36),
	Flux.corner(6),
	Flux.tag("Primary"),
})

const BADGE_OWN = Flux.own({
	gap = Flux.prop(8),
	text = Flux.prop("New"),
})
const function Badge(props: Flux.Props<"Frame", typeof(BADGE_OWN)>?): Frame
	const own, rest = Flux.splitOwn(props, BADGE_OWN)
	const _g: number = own.gap
	const _t: string = own.text
	return Flux.new "Frame" {
		Flux.list({ direction = "x", gap = own.gap }),
		Flux.new "TextLabel" { Text = own.text },
		rest,
	}
end
const _badge1 = Badge()
const _badge2 = Badge({ gap = 4, text = "Beta", Name = "Badge" })

const function Panel(props: Flux.Props<"Frame", { title: Flux.Reactive<string> }>): Frame
	const own, rest = Flux.split(props, { "title" } :: { "title" })
	const kids, frameRest = Flux.takeChildren(rest)
	return Flux.new "Frame" {
		frameRest,
		Flux.new "TextLabel" { Text = own.title },
		Flux.new "Frame" { Name = "Body", kids },
	}
end

const _panel = Panel({
	title = "Inspector",
	Size = UDim2.fromOffset(300, 400),
	Flux.new "TextLabel" { Text = "Child 1" },
})

-- 5. Hydrating with Flux.edit, Flux.Find, abstract/direct Flux.Props, and read-only instance reads
const _absPos: Vector2 = card.AbsolutePosition
const _absProp: Flux.Node<Vector2> = Flux.property(card, "AbsolutePosition")
const _clsName: string = card.ClassName
const _mixedWritableFrame = Flux.new "Frame" { Active = true, Size = UDim2.fromOffset(10, 10) }

type GuiProps = Flux.Props<"GuiObject", { label: string }>
type PartProps = Flux.Props<"BasePart">
type DirectFrameProps = Flux.Props<Frame>
type CustomHostProps = Flux.Props<{ read Locked: number, Name: string }>
const _guiProps: GuiProps = { label = "ok", Size = UDim2.fromOffset(100, 40), Visible = open }
const _partProps: PartProps = { CFrame = CFrame.identity, Anchored = true }
const _directFrame: DirectFrameProps = { Size = UDim2.fromOffset(50, 50), Active = true }
const _customHost: CustomHostProps = { Name = "ok" }

const _hydrated = Flux.edit(card) {
	Name = "HydratedCard",
	Flux.attr("Hydrated", true),
	Flux.tag("Hydrated"),
	Flux.Find.Child("Body") { Visible = open },
	Flux.Find.ChildClass("TextButton") { Text = "Updated" },
}

-- 6. createSignal, createMemo, store, context, Sync, and mount
const getCount, setCount = Flux.createSignal(0)
const memoDouble = Flux.createMemo(function()
	return getCount() * 2
end)
setCount(1)
const _memoLabel = Flux.new "TextLabel" { LayoutOrder = memoDouble }
const state = Flux.store({ hp = 100 })
state.hp = 90
const Theme = Flux.context({ bg = Color3.new(0, 0, 0) })
const _bg: Color3 = Theme:get().bg
const synced = Flux.Sync("common_score", 0)
const _sc: number = synced()
const unmount = Flux.mount(function()
	return Flux.new "ScreenGui" { Name = "App" }
end)
unmount()

-- Regression checks: ReactiveLength, Insets -> padding, frozen layout configs, ListConfig enum align/justify, mount void, attr empty map
const _lenSig: Flux.Signal<Flux.Length> = Flux.signal(8 :: Flux.Length)
const _reactiveLen: Flux.ReactiveLength = _lenSig
const _insets: Flux.Insets = { top = 4, bottom = UDim.new(0, 8), x = 12 }
const _padFromInsets = Flux.padding(_insets)
const _frozenListCfg: Flux.ListConfig = table.freeze({
	direction = "y" :: Flux.Direction,
	gap = _lenSig,
	align = Enum.HorizontalAlignment.Center,
	justify = Enum.UIFlexAlignment.SpaceBetween,
} :: Flux.ListConfig)
const _frozenList = Flux.list(_frozenListCfg)
const _strokeOffset = Flux.stroke({ color = color, thickness = 1, offset = _lenSig })
const _emptyAttr = Flux.attr({})
const _voidMount: () -> () = Flux.mount(function() end)

-- 7. batch, listen, bind, template, and 2-arg model(get, set)
const _batchNum, _batchStr = Flux.batch(function(): (number, string)
	setCount(2)
	return 1, "ok"
end)
const _stopGetter: () -> () = Flux.listen(getCount, function(value: number, previous: number)
	const _n: number, _p: number = value, previous
end)
_stopGetter()
const _stopNode: () -> () = Flux.listen(Flux.signal("a"), function(value, previous)
	const _n: string, _p: string = value, previous
end)
_stopNode()
const _Row = Flux.template(function(props: { order: Flux.Reactive<number>, title: string?, onPick: (() -> ())? })
	return Flux.new "TextButton" {
		LayoutOrder = props.order,
		Activated = props.onPick,
		Flux.new "TextLabel" { Text = props.title },
	}
end)
const _rowInst: TextButton = _Row({ order = Flux.signal(1), title = "Hi" })
const _rowMin: TextButton = _Row({ order = 1, onPick = function() end })

-- 8. Event handlers typed `() -> ()`, as component props usually declare them
type _HandlerProps = Flux.Props<"TextButton", { onSelect: () -> () }>
const function _HandlerButton(props: _HandlerProps): TextButton
	const activated = props.Activated
	return Flux.new "TextButton" {
		MouseEnter = props.onSelect,
		-- `Flux.Props` keeps the exact handler type, so a wrapper can still call it.
		Activated = function(input, count)
			if activated then
				activated(input, count + 1)
			end
		end,
	}
end
const function _renamed(props: _HandlerProps): TextButton
	const copy = Flux.split(props)
	copy.Name = "Renamed"
	copy.onSelect = function() end
	return Flux.new "TextButton" { Name = copy.Name, MouseEnter = copy.onSelect }
end
const _handlerEdit: TextButton = Flux.edit(_rowMin) { Activated = (function() end) :: () -> () }
const _handlerFind = Flux.Find.ChildClass "TextButton" { Activated = (function() end) :: () -> () }
const _tagSource = Flux.signal("Idle")
const _tagNames = Flux.tag({
	_tagSource,
	function(): string?
		return nil
	end,
	Active = true,
})
const function _tagProp(checked: Flux.PropValue<boolean>?, active: Flux.Reactive<boolean>): Flux.Directive
	const _named = Flux.tag({ Checked = checked, Active = active })
	return Flux.tag("Checked", checked)
end
const _easingName: Flux.TweenConfig = { EasingStyle = "Quad", EasingDirection = "Out" }
const _easingEnum: Flux.TweenConfig = { EasingStyle = Enum.EasingStyle.Quad }

const _strGet, _strSet = Flux.createSignal("hi")
const _pairModel: Flux.Model<string> = Flux.model(_strGet, _strSet)
const _modelBox = Flux.new "TextBox" { Text = _pairModel }
const _selFromTuple: Flux.Selector<number> = Flux.selector(getCount)
const _selHit: boolean = _selFromTuple(1)

return {
	card,
	_absPos,
	_absProp,
	_clsName,
	_mixedWritableFrame,
	_guiProps,
	_partProps,
	_directFrame,
	_customHost,
	_fromTyped,
	_editTyped,
	_fromMerged,
	_fromPlain,
	_fromFrozen,
	_fromReactive,
	_editPlain,
	_btn1,
	_badge1,
	_badge2,
	_panel,
	_hydrated,
	_memoLabel,
	_bg,
	_sc,
	_reactiveLen,
	_padFromInsets,
	_frozenList,
	_strokeOffset,
	_emptyAttr,
	_voidMount,
	_batchNum,
	_batchStr,
	_rowInst,
	_rowMin,
	_HandlerButton,
	_renamed,
	_handlerEdit,
	_handlerFind,
	_tagNames,
	_tagProp,
	_easingName,
	_easingEnum,
	_modelBox,
	_selHit,
}
