--!strict
--!optimize 2
--[[
Layout instance helpers with reactive arguments: `padding`, `corner`, `stroke`, `list`, `grid`, `flex`, `scale`,
`gradient`, `aspectRatio`, `sizeConstraint`, `textSizeConstraint`, and `shadow`. Each helper is exported directly on `Flux`.

```luau
Flux.new "Frame" { Flux.list { gap = 8, align = "center" }, Flux.corner(12) }
```

[Open Documentation](https://flux.kohl.gg/guide/utilities/layout)
]]

const Compat = require("./Compat")
const Edit = require("./Edit")
const Graph = require("./Graph")

const construct: (className: string, props: Props) -> any = Edit._internal.construct
const cleanDir, refDir = Edit.clean, Edit.ref
const typeof, warn = Compat.typeof, Compat.warn
const computed, effect, isDynamic, isNode, new, isolate, nodePeek =
	Graph.computed,
	Graph.effect,
	Graph._internal.isDynamic,
	Graph.isNode,
	Graph._internal.new,
	Graph._internal.isolate,
	Graph._internal.Node.peek
const read: (source: any) -> any = Graph.read

--- @ignore
type Props = { [any]: any }
--- @ignore
type EnumMap = { [string]: EnumItem }
--- @ignore
type Reactive<T> = Graph.Reactive<T>

--[[
Pixel or `UDim` length accepted by layout and padding helpers (`number` resolves as pixel offset).

[Open Documentation](https://flux.kohl.gg/guide/utilities/layout#padding)
]]
export type Length = number | UDim

--[[
Static or reactive `Length` accepted by layout helper properties.

[Open Documentation](https://flux.kohl.gg/guide/utilities/layout#padding)
]]
export type ReactiveLength = Reactive<Length>

--[[
Static side-based inset table accepted by `Flux.padding`.

[Open Documentation](https://flux.kohl.gg/guide/utilities/layout#padding)
]]
export type Insets = {
	read top: Length?,
	read bottom: Length?,
	read left: Length?,
	read right: Length?,
	-- Left and right, unless `left` or `right` is set.
	read x: Length?,
	-- Top and bottom, unless `top` or `bottom` is set.
	read y: Length?,
}

--[[
Short alignment keyword (`"start"`, `"center"`, or `"end"`) accepted by `Flux.list`, `Flux.grid`, and `Flux.flex`.

[Open Documentation](https://flux.kohl.gg/guide/utilities/layout#list)
]]
export type Align = "start" | "center" | "end"

--[[
Extended flex alignment keyword accepted by `Flux.list`.

[Open Documentation](https://flux.kohl.gg/guide/utilities/layout#list)
]]
export type FlexAlign = Align | "between" | "around" | "evenly" | "stretch" | "fill" | "none"

--[[
Line cross-axis alignment keyword accepted by `Flux.list` and `Flux.flex`.

[Open Documentation](https://flux.kohl.gg/guide/utilities/layout#list)
]]
export type LineAlign = Align | "stretch" | "automatic"

--[[
Layout axis direction (`"x"` or `"y"`) accepted by `Flux.list` and `Flux.grid`.

[Open Documentation](https://flux.kohl.gg/guide/utilities/layout#list)
]]
export type Direction = "x" | "y"

--[[
Flex sizing mode keyword accepted by `Flux.flex`.

[Open Documentation](https://flux.kohl.gg/guide/utilities/layout#flex)
]]
export type FlexMode = "fill" | "grow" | "shrink" | "none" | "custom"

--[[
Configuration table for `Flux.flex` (`UIFlexItem`).

[Open Documentation](https://flux.kohl.gg/guide/utilities/layout#flex)
]]
export type FlexConfig = {
	-- Defaults to "custom" when `grow` or `shrink` is set, otherwise "fill".
	read mode: Reactive<FlexMode | Enum.UIFlexMode>?,
	-- Share of the free space to take. Defaults to 0.
	read grow: Reactive<number>?,
	-- Share of the overflow to give up. Defaults to 0.
	read shrink: Reactive<number>?,
	-- Overrides the list's `lineAlign` for this item. Defaults to "automatic".
	read lineAlign: Reactive<LineAlign | Enum.ItemLineAlignment>?,
}

--[[
Side-based static or reactive padding configuration table for `Flux.padding` (`UIPadding`).

[Open Documentation](https://flux.kohl.gg/guide/utilities/layout#padding)
]]
export type PaddingSides = {
	read top: ReactiveLength?,
	read bottom: ReactiveLength?,
	read left: ReactiveLength?,
	read right: ReactiveLength?,
	-- Left and right, unless `left` or `right` is set.
	read x: ReactiveLength?,
	-- Top and bottom, unless `top` or `bottom` is set.
	read y: ReactiveLength?,
}

--[[
Configuration table for `Flux.list` (`UIListLayout`).

[Open Documentation](https://flux.kohl.gg/guide/utilities/layout#list)
]]
export type ListConfig = {
	-- Space between children. Defaults to 0.
	read gap: ReactiveLength?,
	-- Defaults to "y".
	read direction: Reactive<Direction | Enum.FillDirection>?,
	-- Alignment across `direction`.
	read align: Reactive<FlexAlign | Enum.HorizontalAlignment | Enum.VerticalAlignment | Enum.UIFlexAlignment>?,
	-- Alignment or spacing along `direction`.
	read justify: Reactive<FlexAlign | Enum.HorizontalAlignment | Enum.VerticalAlignment | Enum.UIFlexAlignment>?,
	-- Sets the horizontal axis whatever the `direction`, over `align` and `justify`.
	read horizontalAlign: Reactive<FlexAlign | Enum.HorizontalAlignment | Enum.UIFlexAlignment>?,
	-- Sets the vertical axis whatever the `direction`, over `align` and `justify`.
	read verticalAlign: Reactive<FlexAlign | Enum.VerticalAlignment | Enum.UIFlexAlignment>?,
	-- Alignment of children within a line. Defaults to "automatic".
	read lineAlign: Reactive<LineAlign | Enum.ItemLineAlignment>?,
	-- Starts a new line when children don't fit.
	read wraps: Reactive<boolean>?,
}

--[[
Configuration table for `Flux.grid` (`UIGridLayout`).

[Open Documentation](https://flux.kohl.gg/guide/utilities/layout#grid)
]]
export type GridConfig = {
	-- A number is a square cell in pixels. Defaults to 100.
	read cell: Reactive<number | Vector2 | UDim2>?,
	-- Space between cells. Defaults to 5 pixels.
	read gap: Reactive<number | Vector2 | UDim2>?,
	-- Direction cells fill first. Defaults to "x".
	read fill: Reactive<Direction | Enum.FillDirection>?,
	-- Alignment across `fill`.
	read align: Reactive<Align | Enum.HorizontalAlignment | Enum.VerticalAlignment>?,
	-- Alignment along `fill`.
	read justify: Reactive<Align | Enum.HorizontalAlignment | Enum.VerticalAlignment>?,
	-- Cells per line before a new one starts. Defaults to 0 (no limit).
	read maxCells: Reactive<number>?,
}

--[[
Configuration table for `Flux.stroke` (`UIStroke`).

[Open Documentation](https://flux.kohl.gg/guide/utilities/layout#stroke)
]]
export type StrokeConfig = {
	read thickness: Reactive<number>?,
	read color: Reactive<Color3>?,
	read transparency: Reactive<number>?,
	-- "contextual" (the default) outlines the text of a text object. "border" always outlines the box.
	read mode: Reactive<"contextual" | "border" | Enum.ApplyStrokeMode>?,
	-- Corner shape. Defaults to "round".
	read joins: Reactive<"round" | "bevel" | "miter" | Enum.LineJoinMode>?,
	-- Side of the edge the stroke sits on. Defaults to "outer".
	read position: Reactive<"inner" | "center" | "outer" | Enum.BorderStrokePosition>?,
	-- Distance from the edge. Defaults to 0.
	read offset: ReactiveLength?,
	-- Whether `thickness` is in pixels ("fixed", the default) or relative to the parent ("scaled").
	read sizing: Reactive<"fixed" | "scaled" | Enum.StrokeSizingMode>?,
	read enabled: Reactive<boolean>?,
	read zIndex: Reactive<number>?,
}

--[[
Corner radius configuration table for `Flux.corner` (`UICorner`), accepting uniform or per-corner overrides.

[Open Documentation](https://flux.kohl.gg/guide/utilities/layout#corner)
]]
export type CornerSides = {
	-- Any corner the other keys leave out. Defaults to 0 (`Flux.corner()` without a table rounds by 8 pixels).
	-- A single corner wins over `top` and `bottom`, which win over `left` and `right`.
	read radius: ReactiveLength?,
	read topLeft: ReactiveLength?,
	read topRight: ReactiveLength?,
	read bottomLeft: ReactiveLength?,
	read bottomRight: ReactiveLength?,
	read top: ReactiveLength?,
	read bottom: ReactiveLength?,
	read left: ReactiveLength?,
	read right: ReactiveLength?,
}

--[[
Configuration table for `Flux.gradient` (`UIGradient`).

[Open Documentation](https://flux.kohl.gg/guide/utilities/layout#gradient)
]]
export type GradientConfig = {
	-- One color, stops spread evenly from 0 to 1, or keypoints.
	read color: Reactive<Color3 | ColorSequence | { Color3 } | { ColorSequenceKeypoint }>?,
	-- One value, stops spread evenly from 0 to 1, or keypoints.
	read transparency: Reactive<number | NumberSequence | { number } | { NumberSequenceKeypoint }>?,
	-- Degrees clockwise.
	read rotation: Reactive<number>?,
	-- Shifts the gradient, as a fraction of the parent's size.
	read offset: Reactive<Vector2>?,
	read enabled: Reactive<boolean>?,
	-- Defaults to "linear".
	read type: Reactive<"linear" | "radial" | "conical" | "elliptical" | Enum.GradientType>?,
	-- Stretches the gradient (above 1) or shrinks it (below 1). Defaults to 1.
	read scale: Reactive<number>?,
	-- What to draw past the ends. Defaults to "clamp".
	read tileMode: Reactive<"clamp" | "repeat" | "mirror" | Enum.GradientTileMode>?,
}

--[[
Configuration table for `Flux.sizeConstraint` (`UISizeConstraint`).

[Open Documentation](https://flux.kohl.gg/guide/utilities/layout#sizeconstraint)
]]
export type SizeConstraintConfig = {
	read min: Reactive<Vector2>?,
	read max: Reactive<Vector2>?,
	-- Wins over `min.X`.
	read minWidth: Reactive<number>?,
	-- Wins over `min.Y`.
	read minHeight: Reactive<number>?,
	-- Wins over `max.X`.
	read maxWidth: Reactive<number>?,
	-- Wins over `max.Y`.
	read maxHeight: Reactive<number>?,
}

--[[
Configuration table for `Flux.textSizeConstraint` (`UITextSizeConstraint`).

[Open Documentation](https://flux.kohl.gg/guide/utilities/layout#textsizeconstraint)
]]
export type TextSizeConstraintConfig = { read min: Reactive<number>?, read max: Reactive<number>? }

--[[
Configuration table for `Flux.shadow` (`UIShadow`). `showBehindParent` defaults to `false` (overriding Roblox's
default `true`).

[Open Documentation](https://flux.kohl.gg/guide/utilities/layout#shadow)
]]
export type ShadowConfig = {
	read blurRadius: ReactiveLength?,
	read color: Reactive<Color3>?,
	read transparency: Reactive<number>?,
	-- A number or `Vector2` is in pixels.
	read offset: Reactive<number | Vector2 | UDim2>?,
	-- Grows the shadow on each side. A number or `Vector2` is in pixels.
	read spread: Reactive<number | Vector2 | UDim2>?,
	-- Shadow of the box ("shape", the default) or its text ("text").
	read mode: Reactive<"shape" | "text" | Enum.ApplyShadowMode>?,
	-- Draws the shadow inside the box.
	read inset: Reactive<boolean>?,
	-- Draws the shadow under a see-through parent. Defaults to false.
	read showBehindParent: Reactive<boolean>?,
	read zIndex: Reactive<number>?,
	read enabled: Reactive<boolean>?,
}

const EMPTY: any = table.freeze({})
const warnedEnums: { [string]: boolean }, FLEX_ITEMS: { [EnumItem]: true }, E: { [string]: EnumMap } = {}, {}, {}
const ENUM_SPECS: { [string]: string } = {
	dir = "FillDirection:x=Horizontal,y=Vertical",
	hAlign = "HorizontalAlignment:start=Left,center=Center,end=Right",
	vAlign = "VerticalAlignment:start=Top,center=Center,end=Bottom",
	flexAlign = "UIFlexAlignment:none=None,fill=Fill,stretch=Fill,between=SpaceBetween,around=SpaceAround,evenly=SpaceEvenly",
	lineAlign = "ItemLineAlignment:automatic=Automatic,start=Start,center=Center,end=End,stretch=Stretch",
	flexMode = "UIFlexMode:fill=Fill,grow=Grow,shrink=Shrink,none=None,custom=Custom",
	aspectType = "AspectType:fit=FitWithinMaxSize,scale=ScaleWithParentSize",
	domAxis = "DominantAxis:width=Width,height=Height",
	strokeMode = "ApplyStrokeMode:contextual=Contextual,border=Border",
	lineJoin = "LineJoinMode:round=Round,bevel=Bevel,miter=Miter",
	strokePos = "BorderStrokePosition:inner=Inner,center=Center,outer=Outer",
	strokeSize = "StrokeSizingMode:fixed=FixedSize,scaled=ScaledSize",
	gradType = "GradientType:linear=Linear,radial=Radial,conical=Conical,elliptical=Elliptical",
	gradTile = "GradientTileMode:clamp=Clamp,repeat=Repeat,mirror=Mirror",
	shadowMode = "ApplyShadowMode:shape=Shape,text=Text",
}
local cachedEnum: any = false
local ZERO_UDIM: any, ZERO_UDIM2: any, DEF_CORNER: any, DEF_CELL: any, DEF_CELL_PAD: any, SORT_ORDER: any

const function ensureEnv(caller: string)
	Compat.requireRoblox(caller, 4)
	const enumLib: any = Compat.Enum
	if cachedEnum == enumLib then
		return
	end
	cachedEnum = enumLib
	ZERO_UDIM, ZERO_UDIM2, DEF_CORNER = Compat.UDim.new(), Compat.UDim2.new(), Compat.UDim.new(0, 8)
	DEF_CELL, DEF_CELL_PAD, SORT_ORDER =
		Compat.UDim2.fromOffset(100, 100), Compat.UDim2.fromOffset(5, 5), enumLib.SortOrder.LayoutOrder
	for key, spec in ENUM_SPECS do
		const grpName, entries = string.match(spec, "^([^:]+):(.+)$")
		const grp, map: EnumMap = if grpName then enumLib[grpName] else nil, {}
		if grp ~= nil and entries ~= nil then
			for alias, member in string.gmatch(entries, "([^=,]+)=([^=,]+)") do
				map[alias] = grp[member]
			end
		end
		E[key] = map
	end
	table.clear(FLEX_ITEMS)
	for _, item in E.flexAlign do
		FLEX_ITEMS[item] = true
	end
end
const function resolveEnum(map: EnumMap, value: any, label: string): any
	if value == nil or type(value) ~= "string" then
		return value
	end
	const mapped = map[value]
	if mapped == nil and not warnedEnums[`{label}:{value}`] then
		warnedEnums[`{label}:{value}`] = true
		warn(`[Flux] unknown {label} "{value}"; falling back to default`)
	end
	return mapped
end
const function enumProp(map: EnumMap, value: any, label: string, default: EnumItem?): any
	if value == nil or default == nil then
		return nil
	elseif isDynamic(value) then
		return function()
			return resolveEnum(map, read(value), label) or default
		end
	end
	return resolveEnum(map, value, label) or default
end
const function toUDim(v: any): UDim
	return if type(v) == "number" then (if v == 0 and ZERO_UDIM then ZERO_UDIM else Compat.UDim.new(0, v)) else v
end
const function toFlexAlign(v: any): EnumItem?
	return if type(v) == "string" then E.flexAlign[v] elseif FLEX_ITEMS[v] then v else nil
end
const function isCfgTable(v: any): boolean
	return type(v) == "table" and typeof(v) ~= "EnumItem"
end
const function toUDim2(v: any): UDim2
	const k = typeof(v)
	if k == "Vector2" then
		return if v.X == 0 and v.Y == 0 and ZERO_UDIM2 then ZERO_UDIM2 else Compat.UDim2.fromOffset(v.X, v.Y)
	elseif k == "number" then
		return if v == 0 and ZERO_UDIM2 then ZERO_UDIM2 else Compat.UDim2.fromOffset(v, v)
	end
	return v
end
const function mapProp(value: any, default: any, convert: ((any) -> any)?): any
	if value == nil then
		return nil
	elseif isDynamic(value) then
		return function()
			const v = read(value)
			return if v == nil and default ~= nil then default elseif convert then convert(v) else v
		end
	end
	return if convert then convert(value) else value
end
const function evalUDim(a: any, b: any, c: any, d: any): UDim
	const v1 = read(a)
	const v2 = if v1 ~= nil then v1 else read(b)
	const v3 = if v2 ~= nil then v2 else read(c)
	const v4 = if v3 ~= nil then v3 else read(d)
	return toUDim(if v4 == nil then 0 else v4)
end
const function firstUDim(a: any, b: any, c: any, d: any): any
	if isDynamic(a) or isDynamic(b) or isDynamic(c) or isDynamic(d) then
		return function()
			return evalUDim(a, b, c, d)
		end
	end
	return evalUDim(a, b, c, d)
end
const function isCornerSidesTable(v: any): boolean
	return type(v) == "table" and not isNode(v) and v.Offset == nil
end
const function memoDynamic(value: any): (any, boolean)
	const isFn = type(value) == "function"
	return if isFn then new(value) else value, isFn
end
const function toSequence(v: any, seqT: string, leafT: string, kpT: string, kpLib: any, seqLib: any, empty: any): any
	const k = typeof(v)
	if k == seqT then
		return v
	elseif k == leafT then
		return seqLib.new(v)
	elseif k == "table" and #v > 0 then
		const n = #v
		if typeof(v[1]) == kpT then
			return if n == 1 then seqLib.new(v[1].Value) else seqLib.new(v)
		elseif n == 1 then
			return seqLib.new(v[1])
		end
		const kps = table.create(n)
		for i = 1, n do
			kps[i] = kpLib.new((i - 1) / (n - 1), v[i])
		end
		return seqLib.new(kps)
	end
	return seqLib.new(empty)
end
const function evalPair(vec: any, x: any, y: any, fb: number): Vector2
	const base, w, h = read(vec), read(x), read(y)
	return Compat.Vector2.new(
		if w ~= nil then w elseif base ~= nil then base.X else fb,
		if h ~= nil then h elseif base ~= nil then base.Y else fb
	)
end
const function axisPair(vec: any, x: any, y: any, fb: number): any
	if vec == nil and x == nil and y == nil then
		return nil
	end
	if isDynamic(vec) or isDynamic(x) or isDynamic(y) then
		return function()
			return evalPair(vec, x, y, fb)
		end
	end
	return evalPair(vec, x, y, fb)
end
const function readAlign(
	dir: any,
	align: any,
	justify: any,
	axis: Direction,
	pinned: any?,
	label: string?
): (any, string)
	if pinned ~= nil then
		const ov = read(pinned)
		if ov ~= nil then
			return ov, label :: string
		end
	end
	const isMain = (axis == "x") == (read(dir) == E.dir.x)
	return if isMain then read(justify) else read(align), if isMain then "justify" else "align"
end
const function axisAlign(
	dir: any,
	align: any,
	justify: any,
	axis: Direction,
	map: EnumMap,
	pinned: any?,
	label: string?,
	allowFlex: boolean
): (any, any)
	if pinned == nil and align == nil and justify == nil then
		return nil, nil
	end
	local reactive: boolean?
	if pinned ~= nil then
		reactive = isDynamic(pinned)
	elseif isDynamic(dir) then
		reactive = true
	else
		const a = if (axis == "x") == (dir == E.dir.x) then justify else align
		if a ~= nil then
			reactive = isDynamic(a)
		end
	end
	if reactive == nil then
		return nil, nil
	end
	if reactive then
		return function()
			const v, src = readAlign(dir, align, justify, axis, pinned, label)
			return if allowFlex and toFlexAlign(v) ~= nil then map.start else resolveEnum(map, v, src) or map.start
		end,
			if allowFlex
				then function()
					return toFlexAlign((readAlign(dir, align, justify, axis, pinned, label))) or E.flexAlign.none
				end
				else nil
	end
	const v, src = readAlign(dir, align, justify, axis, pinned, label)
	const flex = if allowFlex then toFlexAlign(v) else nil
	if flex ~= nil then
		return map.start, flex
	elseif not allowFlex and v == nil then
		return nil, nil
	end
	return resolveEnum(map, v, src) or (if allowFlex then nil else map.start), nil
end
const function bindDirection(raw: any, label: string, fb: EnumItem, props: Props): any
	if isDynamic(raw) then
		const node = computed(function(): EnumItem
			return resolveEnum(E.dir, read(raw), label) or fb
		end)
		props[1], props.FillDirection = cleanDir(node), node
		return node
	elseif raw ~= nil then
		const r = resolveEnum(E.dir, raw, label)
		props.FillDirection = if label == "fill" then (r or fb) else r
		return props.FillDirection
	end
	return if label == "fill" then fb else nil
end

const PADDING_SIDES: { [string]: { string } } = {
	PaddingTop = { "top", "y" },
	PaddingBottom = { "bottom", "y" },
	PaddingLeft = { "left", "x" },
	PaddingRight = { "right", "x" },
}

const Layout = {}

--[[
Creates a [`UIPadding`](https://create.roblox.com/docs/reference/engine/classes/UIPadding) from a single length, a
`{ top, bottom, left, right, x, y }` table, or a reactive source. Plain numbers resolve as pixel offsets.

[Open Documentation](https://flux.kohl.gg/guide/utilities/layout#padding)
]]
function Layout.padding(value: Reactive<Length | PaddingSides>): UIPadding
	ensureEnv("Flux.padding")
	const props: Props = {}
	if isDynamic(value) then
		const src: any, owns = memoDynamic(value)
		for prop, pair in PADDING_SIDES do
			const field, axis = pair[1], pair[2]
			props[prop] = function()
				const v = read(src)
				if typeof(v) == "table" then
					return evalUDim(v[field], v[axis], nil, nil)
				end
				return if v == nil then ZERO_UDIM else toUDim(v)
			end
		end
		if owns then
			props[1] = cleanDir(src)
		end
	elseif typeof(value) == "table" then
		const s: any = value
		for prop, pair in PADDING_SIDES do
			if s[pair[1]] ~= nil or s[pair[2]] ~= nil then
				props[prop] = firstUDim(s[pair[1]], s[pair[2]], nil, nil)
			end
		end
	else
		const side = toUDim(value)
		props.PaddingTop, props.PaddingBottom, props.PaddingLeft, props.PaddingRight = side, side, side, side
	end
	return construct("UIPadding", props)
end
--[[
Creates a [`UICorner`](https://create.roblox.com/docs/reference/engine/classes/UICorner) from an offset pixel radius, a
[`UDim`](https://create.roblox.com/docs/reference/engine/datatypes/UDim), a per-corner
`{ topLeft, topRight, bottomLeft, bottomRight, top, bottom, left, right, radius }` table, or a reactive source.

[Open Documentation](https://flux.kohl.gg/guide/utilities/layout#corner)
]]
function Layout.corner(radius: Reactive<(Length | CornerSides)?>): UICorner
	ensureEnv("Flux.corner")
	const r: any = radius
	if isDynamic(radius) then
		const src: any, isFn = memoDynamic(radius)
		const props: Props = {
			refDir(function(inst: any)
				const eff = isolate(effect, function()
					const v = read(src)
					if isCornerSidesTable(v) then
						inst.TopLeftRadius = evalUDim(v.topLeft, v.top, v.left, v.radius)
						inst.TopRightRadius = evalUDim(v.topRight, v.top, v.right, v.radius)
						inst.BottomLeftRadius = evalUDim(v.bottomLeft, v.bottom, v.left, v.radius)
						inst.BottomRightRadius = evalUDim(v.bottomRight, v.bottom, v.right, v.radius)
					else
						inst.CornerRadius = if v == nil then DEF_CORNER else toUDim(v)
					end
				end)
				const ok, err = (pcall :: (any, any) -> (boolean, any))(nodePeek, eff)
				if not ok then
					eff:Destroy()
					error(err, 0)
				end
				return eff
			end),
		}
		if isFn then
			props[2] = cleanDir(src)
		end
		return construct("UICorner", props)
	elseif isCornerSidesTable(radius) then
		return construct("UICorner", {
			TopLeftRadius = firstUDim(r.topLeft, r.top, r.left, r.radius),
			TopRightRadius = firstUDim(r.topRight, r.top, r.right, r.radius),
			BottomLeftRadius = firstUDim(r.bottomLeft, r.bottom, r.left, r.radius),
			BottomRightRadius = firstUDim(r.bottomRight, r.bottom, r.right, r.radius),
		})
	end
	return construct("UICorner", { CornerRadius = mapProp(radius, DEF_CORNER, toUDim) })
end
--[[
Creates a [`UIStroke`](https://create.roblox.com/docs/reference/engine/classes/UIStroke) with static or reactive
`thickness`, `color`, `transparency`, `mode`, `joins`, `position`, `offset`, `sizing`, `enabled`, and `zIndex`.

[Open Documentation](https://flux.kohl.gg/guide/utilities/layout#stroke)
]]
function Layout.stroke(config: StrokeConfig?): UIStroke
	ensureEnv("Flux.stroke")
	const c: StrokeConfig = config or EMPTY
	return construct("UIStroke", {
		Thickness = c.thickness,
		Color = c.color,
		Transparency = c.transparency,
		BorderOffset = mapProp(c.offset, ZERO_UDIM, toUDim),
		ApplyStrokeMode = enumProp(E.strokeMode, c.mode, "strokeMode", E.strokeMode.contextual),
		LineJoinMode = enumProp(E.lineJoin, c.joins, "lineJoin", E.lineJoin.round),
		BorderStrokePosition = enumProp(E.strokePos, c.position, "strokePosition", E.strokePos.outer),
		StrokeSizingMode = enumProp(E.strokeSize, c.sizing, "strokeSizing", E.strokeSize.fixed),
		Enabled = c.enabled,
		ZIndex = c.zIndex,
	})
end
--[[
Creates a [`UIAspectRatioConstraint`](https://create.roblox.com/docs/reference/engine/classes/UIAspectRatioConstraint)
with `ratio`, `aspectType` (`"fit"` or `"scale"`), and `dominantAxis` (`"width"` or `"height"`).

[Open Documentation](https://flux.kohl.gg/guide/utilities/layout#aspectratio)
]]
function Layout.aspectRatio(
	ratio: Reactive<number>,
	aspectType: Reactive<"fit" | "scale" | Enum.AspectType>?,
	dominantAxis: Reactive<"width" | "height" | Enum.DominantAxis>?
): UIAspectRatioConstraint
	ensureEnv("Flux.aspectRatio")
	return construct("UIAspectRatioConstraint", {
		AspectRatio = ratio,
		AspectType = enumProp(E.aspectType, aspectType, "aspectType", E.aspectType.fit),
		DominantAxis = enumProp(E.domAxis, dominantAxis, "dominantAxis", E.domAxis.width),
	})
end
--[[
Creates a [`UIListLayout`](https://create.roblox.com/docs/reference/engine/classes/UIListLayout) with
`SortOrder = LayoutOrder` and flexbox-style `gap`, `direction`, `align` (cross-axis), `justify` (main-axis),
`horizontalAlign`, `verticalAlign`, `lineAlign`, and `wraps` options.

[Open Documentation](https://flux.kohl.gg/guide/utilities/layout#list)
]]
function Layout.list(config: ListConfig?): UIListLayout
	ensureEnv("Flux.list")
	const c: ListConfig = config or EMPTY
	const props: Props = {
		SortOrder = SORT_ORDER,
		Padding = mapProp(c.gap, ZERO_UDIM, toUDim),
		Wraps = if isDynamic(c.wraps)
			then function()
				return read(c.wraps) == true
			end
			else c.wraps,
		ItemLineAlignment = enumProp(E.lineAlign, c.lineAlign, "lineAlign", E.lineAlign.automatic),
	}
	const dir = bindDirection(c.direction, "direction", E.dir.y, props)
	props.HorizontalAlignment, props.HorizontalFlex =
		axisAlign(dir, c.align, c.justify, "x", E.hAlign, c.horizontalAlign, "horizontalAlign", true)
	props.VerticalAlignment, props.VerticalFlex =
		axisAlign(dir, c.align, c.justify, "y", E.vAlign, c.verticalAlign, "verticalAlign", true)
	return construct("UIListLayout", props)
end
--[[
Creates a [`UIGridLayout`](https://create.roblox.com/docs/reference/engine/classes/UIGridLayout) with
`SortOrder = LayoutOrder` and `cell`, `gap`, `fill`, `align`, `justify`, and `maxCells` options.
Routes `justify` along the `fill` axis and `align` across it (matching `Flux.list`), and reroutes automatically when
`fill` is reactive.

[Open Documentation](https://flux.kohl.gg/guide/utilities/layout#grid)
]]
function Layout.grid(config: GridConfig?): UIGridLayout
	ensureEnv("Flux.grid")
	const c: GridConfig = config or EMPTY
	const props: Props = {
		SortOrder = SORT_ORDER,
		CellSize = mapProp(c.cell, DEF_CELL, toUDim2),
		CellPadding = mapProp(c.gap, DEF_CELL_PAD, toUDim2),
		FillDirectionMaxCells = mapProp(c.maxCells, 0),
	}
	const fill = bindDirection(c.fill, "fill", E.dir.x, props)
	props.HorizontalAlignment = axisAlign(fill, c.align, c.justify, "x", E.hAlign, nil, nil, false)
	props.VerticalAlignment = axisAlign(fill, c.align, c.justify, "y", E.vAlign, nil, nil, false)
	return construct("UIGridLayout", props)
end
--[[
Creates a [`UIFlexItem`](https://create.roblox.com/docs/reference/engine/classes/UIFlexItem) from `nil` (`"fill"`), a
numeric `GrowRatio` (`Custom` mode), a preset `"fill"`, `"grow"`, `"shrink"`, `"none"`, or `"custom"` keyword, or a
`{ mode?, grow?, shrink?, lineAlign? }` table.

[Open Documentation](https://flux.kohl.gg/guide/utilities/layout#flex)
]]
function Layout.flex(config: Reactive<(FlexConfig | number | FlexMode | Enum.UIFlexMode)?>): UIFlexItem
	ensureEnv("Flux.flex")
	const fm, ila = E.flexMode, E.lineAlign
	if config == nil then
		return construct("UIFlexItem", { FlexMode = fm.fill })
	elseif type(config) == "number" then
		return construct("UIFlexItem", { FlexMode = fm.custom, GrowRatio = config })
	elseif isDynamic(config) then
		const src, isFn = memoDynamic(config)
		return construct("UIFlexItem", {
			if isFn then cleanDir(src) else nil,
			FlexMode = function()
				const v = read(src)
				if type(v) == "number" then
					return fm.custom
				elseif isCfgTable(v) then
					const mode = read(v.mode)
					const r = if mode ~= nil then resolveEnum(fm, mode, "flexMode") else nil
					return r or (if v.grow ~= nil or v.shrink ~= nil then fm.custom else fm.fill)
				end
				return if v == nil then fm.fill else resolveEnum(fm, v, "flexMode") or fm.none
			end,
			GrowRatio = function()
				const v = read(src)
				return if type(v) == "number" then v elseif isCfgTable(v) then read(v.grow) or 0 else 0
			end,
			ShrinkRatio = function()
				const v = read(src)
				return if isCfgTable(v) then read(v.shrink) or 0 else 0
			end,
			ItemLineAlignment = function()
				const v = read(src)
				return if isCfgTable(v)
					then resolveEnum(ila, read(v.lineAlign), "lineAlign") or ila.automatic
					else ila.automatic
			end,
		})
	elseif isCfgTable(config) then
		const c: FlexConfig = config :: any
		const defMode = if c.grow ~= nil or c.shrink ~= nil then fm.custom else fm.fill
		return construct("UIFlexItem", {
			FlexMode = if c.mode == nil then defMode else enumProp(fm, c.mode, "flexMode", defMode),
			GrowRatio = mapProp(c.grow, 0),
			ShrinkRatio = mapProp(c.shrink, 0),
			ItemLineAlignment = enumProp(ila, c.lineAlign, "lineAlign", ila.automatic),
		})
	end
	return construct("UIFlexItem", { FlexMode = resolveEnum(fm, config, "flexMode") })
end
--[[
Creates a [`UIScale`](https://create.roblox.com/docs/reference/engine/classes/UIScale) with `Scale` (`1` by default).

[Open Documentation](https://flux.kohl.gg/guide/utilities/layout#scale)
]]
function Layout.scale(scale: Reactive<number>?): UIScale
	ensureEnv("Flux.scale")
	return construct("UIScale", { Scale = if scale == nil then 1 else scale })
end
--[[
Creates a [`UIGradient`](https://create.roblox.com/docs/reference/engine/classes/UIGradient) from single values,
evenly spaced stop arrays, or sequences for `color` and `transparency`.

[Open Documentation](https://flux.kohl.gg/guide/utilities/layout#gradient)
]]
function Layout.gradient(config: GradientConfig?): UIGradient
	ensureEnv("Flux.gradient")
	const c: GradientConfig = config or EMPTY
	return construct("UIGradient", {
		Color = mapProp(c.color, nil, function(v)
			return toSequence(
				v,
				"ColorSequence",
				"Color3",
				"ColorSequenceKeypoint",
				Compat.ColorSequenceKeypoint,
				Compat.ColorSequence,
				Compat.Color3.new(1, 1, 1)
			)
		end),
		Transparency = mapProp(c.transparency, nil, function(v)
			return toSequence(
				v,
				"NumberSequence",
				"number",
				"NumberSequenceKeypoint",
				Compat.NumberSequenceKeypoint,
				Compat.NumberSequence,
				0
			)
		end),
		Rotation = c.rotation,
		Offset = c.offset,
		Enabled = c.enabled,
		Scale = c.scale,
		Type = enumProp(E.gradType, c.type, "gradientType", E.gradType.linear),
		TileMode = enumProp(E.gradTile, c.tileMode, "gradientTileMode", E.gradTile.clamp),
	})
end
--[[
Creates a [`UISizeConstraint`](https://create.roblox.com/docs/reference/engine/classes/UISizeConstraint) from
`min`/`max` bounds or per-axis `minWidth`, `minHeight`, `maxWidth`, and `maxHeight` overrides.

[Open Documentation](https://flux.kohl.gg/guide/utilities/layout#sizeconstraint)
]]
function Layout.sizeConstraint(config: SizeConstraintConfig?): UISizeConstraint
	ensureEnv("Flux.sizeConstraint")
	const c: SizeConstraintConfig = config or EMPTY
	return construct("UISizeConstraint", {
		MinSize = axisPair(c.min, c.minWidth, c.minHeight, 0),
		MaxSize = axisPair(c.max, c.maxWidth, c.maxHeight, math.huge),
	})
end
--[[
Creates a [`UITextSizeConstraint`](https://create.roblox.com/docs/reference/engine/classes/UITextSizeConstraint)
bounding text size between `min` and `max` pixels.

[Open Documentation](https://flux.kohl.gg/guide/utilities/layout#textsizeconstraint)
]]
function Layout.textSizeConstraint(config: TextSizeConstraintConfig?): UITextSizeConstraint
	ensureEnv("Flux.textSizeConstraint")
	const c: TextSizeConstraintConfig = config or EMPTY
	return construct("UITextSizeConstraint", { MinTextSize = c.min, MaxTextSize = c.max })
end
--[[
Creates a [`UIShadow`](https://create.roblox.com/docs/reference/engine/classes/UIShadow) with static or reactive
`blurRadius`, `color`, `transparency`, `offset`, `spread`, `mode` (`"shape"` or `"text"`), `inset`,
`showBehindParent` (defaults to `false`, overriding Roblox's default `true`), `zIndex`, and `enabled`.

[Open Documentation](https://flux.kohl.gg/guide/utilities/layout#shadow)
]]
function Layout.shadow(config: ShadowConfig?): UIShadow
	ensureEnv("Flux.shadow")
	const c: ShadowConfig = config or EMPTY
	return construct("UIShadow", {
		BlurRadius = mapProp(c.blurRadius, ZERO_UDIM, toUDim),
		Color = c.color,
		Transparency = c.transparency,
		Offset = mapProp(c.offset, ZERO_UDIM2, toUDim2),
		Spread = mapProp(c.spread, ZERO_UDIM2, toUDim2),
		Mode = enumProp(E.shadowMode, c.mode, "shadowMode", E.shadowMode.shape),
		Inset = c.inset,
		ShowBehindParent = if c.showBehindParent ~= nil then c.showBehindParent else false,
		ZIndex = c.zIndex,
		Enabled = c.enabled,
	})
end

return table.freeze(Layout)
