--!nonstrict
const env = if game ~= nil
	then require(game:GetService("ReplicatedStorage"):WaitForChild("Flux.lib"):WaitForChild("env")) :: any
	else require("../lib/env") :: any
const Flux, sert = env.Flux, env.sert

const test = sert.test
const expect = sert
const flush = Flux.flush
const Color3 = env.Color3
const ColorSequence = env.ColorSequence
const NumberSequence = env.NumberSequence
const Enum = env.Enum
const UDim = env.UDim
const UDim2 = env.UDim2
const Vector2 = env.Vector2

test("layout · padding (number, table, struct node)", function()
	const insets = Flux({ top = 10, bottom = 0, left = 5, right = 5 })
	local all, sided, bound
	const s = Flux.scope(function()
		all = Flux.padding(8)
		sided = Flux.padding({ x = 16, top = 4 })
		bound = Flux.padding(insets)
	end)

	expect(all:IsA("UIPadding"), "padding returns a UIPadding")
	expect(all.PaddingTop == UDim.new(0, 8), "number → offset top")
	expect(
		all.PaddingLeft == UDim.new(0, 8) and all.PaddingRight == UDim.new(0, 8) and all.PaddingBottom == UDim.new(0, 8),
		"all four sides set"
	)

	expect(sided.PaddingLeft == UDim.new(0, 16) and sided.PaddingRight == UDim.new(0, 16), "x → left/right")
	expect(sided.PaddingTop == UDim.new(0, 4), "top override")
	expect(sided.PaddingBottom == UDim.new(0, 0), "unset side stays default")

	flush()
	expect(bound.PaddingTop == UDim.new(0, 10), "struct node bound reactively")
	insets:set({ top = 20, bottom = 0, left = 5, right = 5 })
	flush()
	expect(bound.PaddingTop == UDim.new(0, 20), "struct node update tracked")

	s:Destroy()
end)

test("layout · list maps friendly strings, gap & sets SortOrder explicitly", function()
	local l, l2
	const s = Flux.scope(function()
		l = Flux.list({ gap = 12, direction = "x", align = "center" })
		-- justify is the main axis (horizontal here); raw enums go through the
		-- axis-pinned horizontalAlign/verticalAlign.
		l2 = Flux.list({ direction = "x", justify = "end", verticalAlign = Enum.VerticalAlignment.Top })
	end)

	expect(l:IsA("UIListLayout"), "list returns a UIListLayout")
	expect(l.Padding == UDim.new(0, 12), "gap → Padding offset")
	expect(l.FillDirection == Enum.FillDirection.Horizontal, "direction x → Horizontal")
	expect(l.VerticalAlignment == Enum.VerticalAlignment.Center, "align → cross-axis (vertical) center")
	expect(l.SortOrder == Enum.SortOrder.LayoutOrder, "SortOrder is LayoutOrder")

	expect(l2.HorizontalAlignment == Enum.HorizontalAlignment.Right, "justify → main-axis (horizontal) end")
	expect(l2.VerticalAlignment == Enum.VerticalAlignment.Top, "verticalAlign accepts a raw Enum")

	-- Set by the helper itself, not the per-class defaults: an engine-default UIListLayout sorts by Name.
	const wereDefaultsOn = Flux.Flags.defaults
	Flux.Flags.defaults = false
	local bare, grid
	const s2 = Flux.scope(function()
		bare = Flux.list({ direction = "y" })
		grid = Flux.grid({ cell = 32 })
	end)
	Flux.Flags.defaults = wereDefaultsOn
	expect(bare.SortOrder == Enum.SortOrder.LayoutOrder, "a list orders by LayoutOrder with the defaults off")
	expect(grid.SortOrder == Enum.SortOrder.LayoutOrder, "and so does a grid")
	s2:Destroy()

	s:Destroy()
end)

test("layout · grid and aspectRatio", function()
	local g, ar
	const s = Flux.scope(function()
		g = Flux.grid({ cell = Vector2.new(80, 80), gap = 4, fill = "y", maxCells = 3 })
		ar = Flux.aspectRatio(1.6, "scale", "height")
	end)

	expect(g:IsA("UIGridLayout"), "grid returns a UIGridLayout")
	expect(g.CellSize == UDim2.fromOffset(80, 80), "cell Vector2 → offset UDim2")
	expect(g.CellPadding == UDim2.fromOffset(4, 4), "gap number → offset UDim2")
	expect(g.FillDirection == Enum.FillDirection.Vertical, "fill y → Vertical")
	expect(g.FillDirectionMaxCells == 3, "maxCells set")

	sert.near(ar.AspectRatio, 1.6, nil, "ratio set")
	expect(ar.AspectType == Enum.AspectType.ScaleWithParentSize, "aspectType friendly string")
	expect(ar.DominantAxis == Enum.DominantAxis.Height, "dominantAxis friendly string")

	s:Destroy()
end)

test("layout · corner and stroke", function()
	const radius = Flux(4)
	local c, defaulted, st, inner
	const s = Flux.scope(function()
		c = Flux.corner(radius)
		defaulted = Flux.corner()
		st = Flux.stroke({ thickness = 2, color = Color3.new(1, 0, 0), mode = "border", joins = "miter" })
		inner = Flux.stroke({ mode = "border", position = "inner", offset = -1 })
	end)
	flush()
	expect(c:IsA("UICorner"), "corner returns a UICorner")
	expect(c.CornerRadius == UDim.new(0, 4), "reactive radius bound")
	radius:set(12)
	flush()
	expect(c.CornerRadius == UDim.new(0, 12), "reactive radius tracks")
	expect(defaulted.CornerRadius == UDim.new(0, 8), "corner() keeps the engine default")

	expect(st:IsA("UIStroke"), "stroke returns a UIStroke")
	expect(st.Thickness == 2 and st.Color == Color3.new(1, 0, 0), "stroke props set")
	expect(st.ApplyStrokeMode == Enum.ApplyStrokeMode.Border, "stroke mode friendly string")
	expect(st.LineJoinMode == Enum.LineJoinMode.Miter, "stroke joins friendly string")
	expect(st.BorderStrokePosition == Enum.BorderStrokePosition.Outer, "position left at the engine default")
	expect(inner.BorderStrokePosition == Enum.BorderStrokePosition.Inner, "stroke position friendly string")
	expect(inner.BorderOffset == UDim.new(0, -1), "stroke offset in pixels")

	const sizingMode = Flux("scaled")
	local sized
	const s3 = Flux.scope(function()
		sized = Flux.stroke({ sizing = sizingMode })
	end)
	flush()
	expect(sized.StrokeSizingMode == Enum.StrokeSizingMode.ScaledSize, "stroke sizing friendly string")
	sizingMode:set("fixed")
	flush()
	expect(sized.StrokeSizingMode == Enum.StrokeSizingMode.FixedSize, "stroke sizing tracks reactively")
	s3:Destroy()

	local sides
	const s2 = Flux.scope(function()
		sides = Flux.corner({ top = radius, bottomLeft = 2 })
	end)
	flush()
	expect(
		sides.TopLeftRadius == UDim.new(0, 12) and sides.TopRightRadius == UDim.new(0, 12),
		"a side names two corners"
	)
	expect(sides.BottomLeftRadius == UDim.new(0, 2), "a corner on its own")
	expect(sides.BottomRightRadius == UDim.new(0, 0), "an unnamed corner defaults to zero")
	radius:set(6)
	flush()
	expect(sides.TopLeftRadius == UDim.new(0, 6), "per-corner radii track")
	s2:Destroy()
	s:Destroy()
end)

test("layout · flex defaults to fill and accepts reactive modes", function()
	const mode = Flux("shrink")
	local fill, reactive
	const s = Flux.scope(function()
		fill = Flux.flex()
		reactive = Flux.flex(mode)
	end)
	flush()
	expect(fill.FlexMode == Enum.UIFlexMode.Fill, "flex() → Fill")
	expect(reactive.FlexMode == Enum.UIFlexMode.Shrink, "reactive mode bound")
	mode:set("grow")
	flush()
	expect(reactive.FlexMode == Enum.UIFlexMode.Grow, "reactive mode tracks")
	mode:set(nil) -- `mode(nil)` would be a read, not a write
	flush()
	expect(reactive.FlexMode == Enum.UIFlexMode.Fill, "a reactive nil reads as fill, like flex()")
	mode:set(Enum.UIFlexMode.Shrink)
	flush()
	expect(reactive.FlexMode == Enum.UIFlexMode.Shrink, "a reactive raw enum passes through")
	env.warnings(function() -- an unknown mode warns (once per session)
		mode:set("bogus")
		flush()
	end)
	expect(reactive.FlexMode == Enum.UIFlexMode.None, "a reactive unknown value writes the engine default")
	mode:set("grow")
	flush()
	expect(reactive.FlexMode == Enum.UIFlexMode.Grow, "and recovers once the value is valid")
	s:Destroy()
end)

test("layout · list flex distribution strings and lineAlign", function()
	local l
	const s = Flux.scope(function()
		l = Flux.list({ direction = "x", justify = "evenly", align = "stretch", wraps = true, lineAlign = "center" })
	end)
	expect(l.HorizontalFlex == Enum.UIFlexAlignment.SpaceEvenly, "justify evenly → main-axis flex")
	expect(l.VerticalFlex == Enum.UIFlexAlignment.Fill, "align stretch → cross-axis flex")
	expect(l.ItemLineAlignment == Enum.ItemLineAlignment.Center, "lineAlign → ItemLineAlignment")
	expect(l.Wraps == true, "wraps set")
	s:Destroy()
end)

test("layout · fully reactive list: direction re-routes align/justify", function()
	const dir = Flux("x")
	local l
	const s = Flux.scope(function()
		l = Flux.list({ direction = dir, align = "center", justify = "between" })
	end)
	flush()
	expect(l.FillDirection == Enum.FillDirection.Horizontal, "reactive direction bound")
	expect(l.HorizontalFlex == Enum.UIFlexAlignment.SpaceBetween, "justify → main-axis flex (horizontal)")
	expect(l.VerticalAlignment == Enum.VerticalAlignment.Center, "align → cross axis (vertical)")

	dir:set("y")
	flush()
	expect(l.FillDirection == Enum.FillDirection.Vertical, "direction tracked")
	expect(l.VerticalFlex == Enum.UIFlexAlignment.SpaceBetween, "justify follows the main-axis flip")
	expect(l.HorizontalAlignment == Enum.HorizontalAlignment.Center, "align follows the cross-axis flip")
	expect(l.HorizontalFlex == Enum.UIFlexAlignment.None, "stale main-axis flex cleared")
	expect(l.VerticalAlignment == Enum.VerticalAlignment.Top, "stale cross alignment resets to engine default")
	s:Destroy()
end)

test("layout · reactive enum props (aspectType, grid fill)", function()
	const at = Flux("fit")
	const fill = Flux("x")
	local ar, g
	const s = Flux.scope(function()
		ar = Flux.aspectRatio(1, at)
		g = Flux.grid({ fill = fill })
	end)
	flush()
	expect(ar.AspectType == Enum.AspectType.FitWithinMaxSize, "reactive aspectType bound")
	expect(g.FillDirection == Enum.FillDirection.Horizontal, "reactive grid fill bound")
	at:set("scale")
	fill:set("y")
	flush()
	expect(ar.AspectType == Enum.AspectType.ScaleWithParentSize, "reactive aspectType tracks")
	expect(g.FillDirection == Enum.FillDirection.Vertical, "reactive grid fill tracks")
	s:Destroy()
end)

test("layout · a reactive pinned override that yields nil falls through to routing", function()
	const pin = Flux.signal(nil)
	local l
	const s = Flux.scope(function()
		l = Flux.list({ direction = "x", horizontalAlign = pin, justify = "end" })
	end)
	flush()
	expect(l.HorizontalAlignment == Enum.HorizontalAlignment.Right, "nil override routes justify to the main axis")
	pin:set("center")
	flush()
	expect(l.HorizontalAlignment == Enum.HorizontalAlignment.Center, "a value pins the axis")
	pin:set(nil, true)
	flush()
	expect(l.HorizontalAlignment == Enum.HorizontalAlignment.Right, "back to nil routes again")
	s:Destroy()
end)

test("layout · padding follows a source that changes shape or starts empty", function()
	const compact = Flux(true)
	const late = Flux.signal(nil)
	local pad, lazy
	const s = Flux.scope(function()
		pad = Flux.padding(function()
			return if compact() then { top = 8 } else 4
		end)
		lazy = Flux.padding(late)
	end)
	flush()
	expect(pad.PaddingTop == UDim.new(0, 8) and pad.PaddingLeft == UDim.new(0, 0), "struct shape")
	compact:set(false)
	flush()
	expect(pad.PaddingTop == UDim.new(0, 4) and pad.PaddingLeft == UDim.new(0, 4), "length shape after the flip")
	compact:set(true)
	flush()
	expect(pad.PaddingTop == UDim.new(0, 8) and pad.PaddingLeft == UDim.new(0, 0), "struct shape again")
	expect(lazy.PaddingTop == UDim.new(0, 0), "a nil source reads as no padding")
	late:set(6)
	flush()
	expect(lazy.PaddingTop == UDim.new(0, 6), "the source filling in later binds")
	s:Destroy()
end)

test("layout · a gap function binds reactively", function()
	const inset = Flux(10)
	local l
	const s = Flux.scope(function()
		l = Flux.list({
			gap = function()
				return inset() // 2
			end,
		})
	end)
	flush()
	expect(l.Padding == UDim.new(0, 5), "gap fn → Padding")
	inset:set(30)
	flush()
	expect(l.Padding == UDim.new(0, 15), "gap fn tracks its deps")
	s:Destroy()
end)

test("layout · UDim lengths pass through untouched (scale preserved)", function()
	local pad, l
	const s = Flux.scope(function()
		pad = Flux.padding(UDim.new(0.5, 4))
		l = Flux.list({ gap = UDim.new(0.1, 0) })
	end)
	expect(pad.PaddingTop == UDim.new(0.5, 4), "padding UDim as-is")
	expect(l.Padding == UDim.new(0.1, 0), "gap UDim as-is")
	s:Destroy()
end)

test("layout · unknown friendly strings warn and leave engine defaults", function()
	local l, fx, ar, s
	const direction = env.fresh("diagonal")
	const warned = env.warnings(function()
		s = Flux.scope(function()
			l = Flux.list({ direction = direction })
			fx = Flux.flex("bogus")
			ar = Flux.aspectRatio(2, "cover", "depth")
		end)
	end)
	-- Each unknown string warns once per session (and a Studio --repeat reruns the session's suite): a fresh one warns.
	expect.eq(warned[1], `[Flux] unknown direction "{direction}"; falling back to default`)
	expect(l.FillDirection == Enum.FillDirection.Vertical, "bad direction → engine default (Vertical)")
	expect(fx.FlexMode == Enum.UIFlexMode.None, "bad flex mode → engine default (None)")
	expect(ar.AspectType == Enum.AspectType.FitWithinMaxSize, "bad aspectType → engine default")
	expect(ar.DominantAxis == Enum.DominantAxis.Width, "bad dominantAxis → engine default")
	s:Destroy()
end)

test("layout · an instance built inside a scope is destroyed with the scope", function()
	-- The shared constructor now registers an owner onDestroy (like Flux.new), so a layout
	-- instance built in a scope is torn down with it, not only via its parent's cascade.
	-- (Destroying fires deferred, so assert the synchronous signal: a destroyed instance's
	-- Parent is locked and re-parenting it errors.)
	local pad
	const s = Flux.scope(function()
		pad = Flux.padding(8)
	end)
	expect(pad:IsA("UIPadding"), "instance created inside the scope")
	s:Destroy()
	expect(not pcall(function()
		pad.Parent = env.Instance.new("Folder")
	end), "Parent locked (destroyed) on scope teardown")
end)

test("layout · gradient converts colors and transparencies", function()
	const stops = Flux({ Color3.new(1, 0, 0), Color3.new(0, 0, 1) })
	local solid, ramp, passthrough
	const s = Flux.scope(function()
		solid = Flux.gradient({ color = Color3.new(1, 0, 0), transparency = 0.5, rotation = 90 })
		ramp = Flux.gradient({
			color = stops,
			transparency = { 0, 0.5, 1 },
			offset = Vector2.new(0.1, 0),
			enabled = false,
		})
		passthrough = Flux.gradient({ color = ColorSequence.new(Color3.new(0, 1, 0)) })
	end)
	flush()

	expect(solid:IsA("UIGradient"), "gradient returns a UIGradient")
	expect(solid.Color == ColorSequence.new(Color3.new(1, 0, 0)), "a Color3 becomes a solid sequence")
	expect(solid.Transparency == NumberSequence.new(0.5) and solid.Rotation == 90, "number transparency and rotation")

	const colors = ramp.Color.Keypoints
	expect(#colors == 2 and colors[2].Time == 1 and colors[2].Value == Color3.new(0, 0, 1), "color stops spread evenly")
	const alphas = ramp.Transparency.Keypoints
	expect(#alphas == 3 and alphas[2].Time == 0.5 and alphas[3].Value == 1, "number stops spread evenly")
	expect(ramp.Offset == Vector2.new(0.1, 0) and ramp.Enabled == false, "offset and enabled map through")
	expect(passthrough.Color == ColorSequence.new(Color3.new(0, 1, 0)), "a ColorSequence passes through")

	stops:set({ Color3.new(0, 1, 0), Color3.new(1, 1, 1), Color3.new(0, 0, 0) })
	flush()
	expect(#ramp.Color.Keypoints == 3, "a reactive stop array re-spreads")

	const gradType = Flux("conical")
	const tileMode = Flux("repeat")
	const radialGrad = Flux.gradient({
		type = gradType,
		scale = 0.75,
		tileMode = tileMode,
	})
	flush()
	expect(radialGrad.Type == Enum.GradientType.Conical, "gradient type conical maps through")
	expect(radialGrad.Scale == 0.75, "gradient scale maps through")
	expect(radialGrad.TileMode == Enum.GradientTileMode.Repeat, "gradient tileMode repeat maps through")
	gradType:set("radial")
	tileMode:set("mirror")
	flush()
	expect(radialGrad.Type == Enum.GradientType.Radial, "gradient type tracks reactively")
	expect(radialGrad.TileMode == Enum.GradientTileMode.Mirror, "gradient tileMode tracks reactively")
	s:Destroy()
end)

test("layout · sizeConstraint and textSizeConstraint", function()
	const maxWidth = Flux(256)
	local capped, boxed, free, text
	const s = Flux.scope(function()
		capped = Flux.sizeConstraint({ maxWidth = maxWidth })
		boxed = Flux.sizeConstraint({ min = Vector2.new(10, 20), max = Vector2.new(300, 200), minHeight = 40 })
		free = Flux.sizeConstraint()
		text = Flux.textSizeConstraint({ max = 24 })
	end)
	flush()

	expect(capped.MaxSize == Vector2.new(256, math.huge), "a width cap leaves the height unconstrained")
	expect(capped.MinSize == Vector2.zero, "and the minimum untouched")
	expect(boxed.MinSize == Vector2.new(10, 40), "a per-axis minimum wins over the vector component")
	expect(boxed.MaxSize == Vector2.new(300, 200), "a whole max vector applies")
	expect(free.MaxSize == Vector2.new(math.huge, math.huge), "sizeConstraint() keeps the engine defaults")
	expect(text:IsA("UITextSizeConstraint") and text.MaxTextSize == 24 and text.MinTextSize == 1, "text size capped")

	maxWidth:set(512)
	flush()
	expect(capped.MaxSize.X == 512, "a reactive width cap tracks")
	s:Destroy()
end)

test("layout · reactive padding supports x and y axis shorthands", function()
	const insets = Flux.signal({ x = 12, y = 8 } :: any)
	local pad
	const s = Flux.scope(function()
		pad = Flux.padding(insets)
	end)
	flush()
	expect(
		pad.PaddingLeft == UDim.new(0, 12)
			and pad.PaddingRight == UDim.new(0, 12)
			and pad.PaddingTop == UDim.new(0, 8)
			and pad.PaddingBottom == UDim.new(0, 8),
		"reactive padding table resolves x and y shorthands"
	)
	insets:set({ x = 20, top = 4, y = 10 })
	flush()
	expect(
		pad.PaddingLeft == UDim.new(0, 20) and pad.PaddingTop == UDim.new(0, 4) and pad.PaddingBottom == UDim.new(0, 10),
		"explicit side overrides axis shorthand on reactive update"
	)
	s:Destroy()
end)

test("layout · sert.roblox.Layout geometry, visibility, clipping and settle on Flux layout tree", function()
	const RobloxLayout = sert.roblox.Layout
	const width = Flux(180)
	const gap = Flux(8)
	local screen, panel, rowA, rowB, listConstraint, padConstraint
	const s = Flux.scope(function()
		rowA = Flux.new("Frame")({
			Name = "RowA",
			LayoutOrder = 1,
			Position = UDim2.fromOffset(0, 0),
			Size = function()
				return UDim2.fromOffset(width(), 32)
			end,
		})
		rowB = Flux.new("Frame")({
			Name = "RowB",
			LayoutOrder = 2,
			Position = UDim2.fromOffset(0, 40),
			Size = UDim2.fromOffset(260, 32),
		})
		listConstraint = Flux.list({ direction = "y", gap = gap })
		padConstraint = Flux.padding(12)
		panel = Flux.new("Frame")({
			Name = "Panel",
			ClipsDescendants = true,
			Position = UDim2.fromOffset(20, 30),
			Size = UDim2.fromOffset(200, 120),
			padConstraint,
			listConstraint,
			rowA,
			rowB,
		})
		screen = Flux.new("ScreenGui")({
			Enabled = true,
			panel,
		})
	end)
	flush()

	const frames = RobloxLayout.settle(panel, {
		maxFrames = 10,
		stableFrames = 2,
	})
	expect(frames <= 10, "Flux layout tree settles within frame budget")
	expect.eq(RobloxLayout.geometry.visible(panel), true, "panel is visible under enabled ScreenGui")
	expect.eq(RobloxLayout.geometry.visible(rowA), true, "rowA is visible inside panel")

	const rA = RobloxLayout.geometry.rect(rowA)
	expect.eq(rA.w, 180, "rowA initial width matches reactive signal")
	expect.eq(rA.h, 32, "rowA height matches UDim2")
	expect.eq(rA.x == 32 and rA.y == 42 and rA.w == 180 and rA.h == 32, true, "rect matches padded offset and size")

	width:set(140)
	gap:set(16)
	flush()
	expect.eq(RobloxLayout.geometry.rect(rowA).w, 140, "rowA width updates reactively")
	expect.eq(listConstraint.Padding, UDim.new(0, 16), "list gap updates reactively")
	expect.eq(RobloxLayout.geometry.rect(rowB).y, 42 + 32 + 16, "rowB Y position reflects updated list gap")

	RobloxLayout.within(rowA, panel)
	sert.throws(function()
		RobloxLayout.within(rowB, panel)
	end)

	screen.Enabled = false
	expect.eq(RobloxLayout.geometry.visible(rowA), false, "disabling ancestor ScreenGui hides descendant")

	s:Destroy()
	screen:Destroy()
end)

sert.roblox.Layout.matrix(
	"layout · vstack and hstack with padding, flex, sizeConstraint and aspectRatio",
	function(container, preset)
		const viewport = preset.size
		const hostParent, cleanHost = env.mountUi(container, viewport)
		const cardW = math.min(viewport.X - 24, 480)
		const cardH = math.min(viewport.Y - 24, 320)
		local root: Frame
		const scope = Flux.scope(function()
			root = Flux.new("Frame")({
				Name = "Card",
				Parent = hostParent,
				Position = UDim2.fromOffset(12, 12),
				Size = UDim2.fromOffset(cardW, cardH),
				Flux.padding(12),
				Flux.sizeConstraint({ min = Vector2.new(200, 160), max = Vector2.new(600, 480) }),
				Flux.list({ direction = "y", gap = 8 }),
				Flux.new("Frame")({
					Name = "Header",
					LayoutOrder = 1,
					Size = UDim2.new(1, 0, 0, 32),
					Flux.list({ direction = "x", gap = 8, align = "center" }),
					Flux.new("Frame")({
						Name = "Icon",
						LayoutOrder = 1,
						Size = UDim2.fromOffset(28, 28),
						Flux.aspectRatio(1, "fit", "height"),
					}),
					Flux.new("TextLabel")({
						Name = "Title",
						LayoutOrder = 2,
						Size = UDim2.fromOffset(120, 24),
						Text = "Inventory",
						TextSize = 14,
						TextScaled = true,
					}),
					Flux.new("Frame")({
						Name = "Spacer",
						LayoutOrder = 3,
						Size = UDim2.fromOffset(16, 8),
						Flux.flex("fill"),
					}),
					Flux.new("TextLabel")({
						Name = "Badge",
						LayoutOrder = 4,
						Size = UDim2.fromOffset(48, 22),
						Text = "PRO",
						TextSize = 12,
						TextScaled = true,
					}),
				}),
				Flux.new("Frame")({
					Name = "BodyRow1",
					LayoutOrder = 2,
					Size = UDim2.new(1, 0, 0, 36),
					Flux.padding({ x = 8, y = 4 }),
					Flux.new("TextLabel")({
						Name = "Label1",
						Size = UDim2.fromScale(1, 1),
						Text = "Primary slot configured",
						TextSize = 14,
						TextScaled = true,
					}),
				}),
				Flux.new("Frame")({
					Name = "BodyRow2",
					LayoutOrder = 3,
					Size = UDim2.new(1, 0, 0, 36),
					Flux.padding({ x = 8, y = 4 }),
					Flux.new("TextLabel")({
						Name = "Label2",
						Size = UDim2.fromScale(1, 1),
						Text = "Secondary slot ready",
						TextSize = 14,
						TextScaled = true,
					}),
				}),
			})
		end)
		flush()
		return {
			root = root,
			cleanup = function()
				scope:Destroy()
				root:Destroy()
				cleanHost()
				flush()
			end,
		}
	end,
	{
		audit = { textOverflow = not env.IS_ROBLOX },
		check = function(root)
			const RobloxLayout = sert.roblox.Layout
			RobloxLayout.fitsParent(root :: GuiObject)
			const header = root:FindFirstChild("Header") :: Frame
			const row1 = root:FindFirstChild("BodyRow1") :: Frame
			const row2 = root:FindFirstChild("BodyRow2") :: Frame
			const icon = header:FindFirstChild("Icon") :: Frame
			const title = header:FindFirstChild("Title") :: TextLabel
			const spacer = header:FindFirstChild("Spacer") :: Frame
			const badge = header:FindFirstChild("Badge") :: TextLabel

			RobloxLayout.aligned({ header, row1, row2 }, "left")
			env.expectSpacing({ header, row1, row2 }, "Y", 8)
			RobloxLayout.aligned({ icon, title, spacer, badge }, "centerY")
			env.expectSpacing({ icon, title, spacer, badge }, "X", 8)
			sert.near(icon.AbsoluteSize.X / icon.AbsoluteSize.Y, 1, 0.05, "icon maintains 1:1 aspect ratio")
			RobloxLayout.within(icon, header)
			RobloxLayout.visible(title)
		end,
	}
)

local lastGridState: {
	gapSig: any,
	cellSig: any,
	gridInst: UIGridLayout,
} = nil :: any

sert.roblox.Layout.matrix(
	"layout · grid and scrolling frame with AutomaticCanvasSize and reactive gap",
	function(container, preset)
		const viewport = preset.size
		const hostParent, cleanHost = env.mountUi(container, viewport)
		const gapSig = Flux.signal(6)
		const cellSig = Flux.signal(Vector2.new(72, 44))
		local scroll: ScrollingFrame
		local gridInst: UIGridLayout
		const scope = Flux.scope(function()
			gridInst = Flux.grid({ cell = cellSig, gap = gapSig, fill = "x" })
			const cells: { any } = {
				Name = "GridScroll",
				Parent = hostParent,
				Position = UDim2.fromOffset(10, 10),
				Size = UDim2.fromOffset(math.min(viewport.X - 20, 420), math.min(viewport.Y - 20, 260)),
				CanvasSize = UDim2.fromScale(0, 0),
				AutomaticCanvasSize = Enum.AutomaticSize.Y,
				ScrollingDirection = Enum.ScrollingDirection.Y,
				ClipsDescendants = true,
				Flux.padding(8),
				gridInst,
			}
			for i = 1, 8 do
				table.insert(
					cells,
					Flux.new("Frame")({
						Name = `Cell_{i}`,
						LayoutOrder = i,
						Flux.new("TextLabel")({
							Name = "Caption",
							Size = UDim2.fromScale(1, 1),
							Text = `Item {i}`,
							TextSize = 12,
							TextScaled = true,
						}),
					})
				)
			end
			scroll = Flux.new("ScrollingFrame")(cells)
		end)
		flush()
		lastGridState = {
			gapSig = gapSig,
			cellSig = cellSig,
			gridInst = gridInst,
		}
		return {
			root = scroll,
			cleanup = function()
				scope:Destroy()
				scroll:Destroy()
				cleanHost()
				flush()
			end,
		}
	end,
	{
		audit = { textOverflow = not env.IS_ROBLOX },
		check = function(root, vp)
			const RobloxLayout = sert.roblox.Layout
			const checkText = not env.IS_ROBLOX
			RobloxLayout.fitsParent(root :: GuiObject)
			const gridInst = lastGridState.gridInst
			expect(gridInst.AbsoluteContentSize.Y > 0, "UIGridLayout computes non-zero AbsoluteContentSize.Y")
			if not env.IS_ROBLOX or (root :: ScrollingFrame).AbsoluteCanvasSize.Y > 0 then
				expect(
					(root :: ScrollingFrame).AbsoluteCanvasSize.Y >= gridInst.AbsoluteContentSize.Y + 16 - 0.5,
					"AutomaticCanvasSize.Y expands to fit UIGridLayout content plus padding"
				)
			end

			const gapSig = lastGridState.gapSig
			const cellSig = lastGridState.cellSig
			gapSig:set(10)
			cellSig:set(Vector2.new(80, 52))
			flush()
			RobloxLayout.audit(root, { viewport = vp.size, textOverflow = checkText })
		end,
	}
)

test("layout · AutomaticSize, UIScale, TextBounds and RobloxLayout.audit checks", function()
	const RobloxLayout = sert.roblox.Layout
	local screen, rootFrame, badge, autoBox, scaledPanel, scaledChild
	const labelText = Flux.signal("Ready")
	const scaleFactor = Flux.signal(1)
	const s = Flux.scope(function()
		badge = Flux.new("TextLabel")({
			Name = "Badge",
			LayoutOrder = 1,
			Size = UDim2.fromOffset(120, 24),
			Text = labelText,
			TextSize = 14,
			TextWrapped = true,
		})
		autoBox = Flux.new("Frame")({
			Name = "AutoBox",
			Position = UDim2.fromOffset(16, 16),
			Size = UDim2.fromOffset(0, 0),
			AutomaticSize = Enum.AutomaticSize.XY,
			Flux.padding(8),
			Flux.list({ direction = "y", gap = 6 }),
			badge,
			Flux.new("Frame")({
				Name = "Swatch",
				LayoutOrder = 2,
				Size = UDim2.fromOffset(120, 20),
			}),
		})
		scaledChild = Flux.new("Frame")({
			Name = "ScaledChild",
			Size = UDim2.fromScale(0.5, 0.4),
		})
		scaledPanel = Flux.new("Frame")({
			Name = "ScaledPanel",
			Position = UDim2.fromOffset(200, 16),
			Size = UDim2.fromOffset(160, 100),
			Flux.new("UIScale")({
				Scale = scaleFactor,
			}),
			scaledChild,
		})
		rootFrame = Flux.new("Frame")({
			Name = "RootSurface",
			Size = UDim2.fromOffset(800, 600),
			autoBox,
			scaledPanel,
		})
		screen = Flux.new("ScreenGui")({
			Name = "AutoSizeGui",
			rootFrame,
		})
	end)
	flush()

	-- AutoBox has padding 8 on each side (16 total) + children (width 120, heights 24 + 6 + 20 = 50) -> 136 x 66
	sert.near(autoBox.AbsoluteSize.X, 136, 1, "AutomaticSize.XY computes width from children + padding")
	sert.near(autoBox.AbsoluteSize.Y, 66, 1, "AutomaticSize.XY computes height from UIListLayout + padding")
	const hasTextMetrics = not env.IS_ROBLOX or badge.TextBounds.X > 0
	if hasTextMetrics then
		expect.eq(badge.TextFits, true, "short text fits inside 120x24 TextLabel")
		expect(badge.TextBounds.X > 0 and badge.TextBounds.Y > 0, "TextBounds are non-zero for non-empty text")
		RobloxLayout.noTextOverflow(autoBox)
	end

	RobloxLayout.noOverlap(autoBox)
	RobloxLayout.fitsParent(badge)
	RobloxLayout.fitsViewport(autoBox, { viewport = Vector2.new(800, 600) })
	RobloxLayout.audit(rootFrame, {
		viewport = Vector2.new(800, 600),
		textOverflow = hasTextMetrics,
	})

	scaleFactor:set(0.5)
	flush()
	sert.near(scaledPanel.AbsoluteSize.X, 80, 1, "UIScale scales container AbsoluteSize.X")
	sert.near(scaledPanel.AbsoluteSize.Y, 50, 1, "UIScale scales container AbsoluteSize.Y")
	sert.near(scaledChild.AbsoluteSize.X, 40, 1, "UIScale propagates to descendant AbsoluteSize.X")
	sert.near(scaledChild.AbsoluteSize.Y, 20, 1, "UIScale propagates to descendant AbsoluteSize.Y")

	s:Destroy()
	screen:Destroy()
	flush()
end)

const ctest = sert.test.client
ctest("layout · sert.roblox.Layout.settle, geometry and Flicker.steady verify non-flickering list layout", function()
	const RobloxLayout = sert.roblox.Layout
	const Flicker = sert.roblox.Flicker
	const gap = Flux(8)
	local gui, container, first, second, third
	const s = Flux.scope(function()
		first = Flux.new("Frame")({
			Name = "First",
			LayoutOrder = 1,
			Size = UDim2.fromOffset(120, 28),
		})
		second = Flux.new("Frame")({
			Name = "Second",
			LayoutOrder = 2,
			Size = UDim2.fromOffset(120, 28),
			Flux.flex("fill"),
		})
		third = Flux.new("Frame")({
			Name = "Third",
			LayoutOrder = 3,
			Size = UDim2.fromOffset(120, 28),
		})
		container = Flux.new("Frame")({
			Name = "Container",
			Position = UDim2.fromOffset(24, 24),
			Size = UDim2.fromOffset(200, 180),
			Flux.padding(10),
			Flux.list({ direction = "y", gap = gap, align = "center" }),
			third,
			first,
			second,
		})
		const player = game:GetService("Players").LocalPlayer
		gui = Flux.new("ScreenGui")({
			Parent = if player then player:WaitForChild("PlayerGui") else workspace,
			DisplayOrder = 1000,
			container,
		})
	end)
	flush()

	expect(RobloxLayout.settle(container) <= 30, "Studio UIListLayout + UIPadding settles")
	expect.eq(RobloxLayout.geometry.visible(first), true, "first item is visible")
	expect.eq(RobloxLayout.geometry.visible(second), true, "second item is visible")
	expect.eq(RobloxLayout.geometry.visible(third), true, "third item is visible")

	const r1 = RobloxLayout.geometry.rect(first)
	const r2 = RobloxLayout.geometry.rect(second)
	const r3 = RobloxLayout.geometry.rect(third)
	expect(r1.y < r2.y and r2.y < r3.y and r1.w == 120, "children lay out in LayoutOrder vertically")

	gap:set(14)
	flush()
	Flicker.steady(second, { stableFrames = 2 })

	s:Destroy()
	gui:Destroy()
end)

test("layout · flex accepts nil, number, preset, config, or reactive node; scale creates UIScale", function()
	const mode = Flux.signal(2 :: any)
	const fill = Flux.signal(true)
	const scaleVal = Flux.signal(1.25)

	local flexDefault, flexNum, flexCustom, flexCfg, flexGrowCfg, flexSig, flexFn
	local scaleDefault, scaleNum, scaleDyn
	const s = Flux.scope(function()
		flexDefault = Flux.flex()
		flexNum = Flux.flex(2)
		flexCustom = Flux.flex("custom")
		flexCfg = Flux.flex({ grow = 3, shrink = 0.5, lineAlign = "center" })
		flexGrowCfg = Flux.flex({ mode = "grow", shrink = 0 })
		flexSig = Flux.flex(mode)
		flexFn = Flux.flex(function()
			return if fill() then 4 else "none"
		end)

		scaleDefault = Flux.scale()
		scaleNum = Flux.scale(1.5)
		scaleDyn = Flux.scale(scaleVal)
	end)

	expect(flexDefault:IsA("UIFlexItem") and flexDefault.FlexMode == Enum.UIFlexMode.Fill, "flex() defaults to Fill")
	expect(
		flexNum.FlexMode == Enum.UIFlexMode.Custom and flexNum.GrowRatio == 2,
		"flex(number) enables Custom + GrowRatio"
	)
	expect(flexCustom.FlexMode == Enum.UIFlexMode.Custom, 'flex("custom") maps to UIFlexMode.Custom')
	expect(
		flexCfg.FlexMode == Enum.UIFlexMode.Custom
			and flexCfg.GrowRatio == 3
			and flexCfg.ShrinkRatio == 0.5
			and flexCfg.ItemLineAlignment == Enum.ItemLineAlignment.Center,
		"flex(config) applies grow/shrink/lineAlign and defaults mode to Custom"
	)
	expect(
		flexGrowCfg.FlexMode == Enum.UIFlexMode.Grow and flexGrowCfg.ShrinkRatio == 0,
		"flex(config) honors explicit mode alongside shrink"
	)

	expect(
		flexSig.FlexMode == Enum.UIFlexMode.Custom and flexSig.GrowRatio == 2,
		"reactive flex initializes from number"
	)
	mode:set("shrink")
	flush()
	expect(
		flexSig.FlexMode == Enum.UIFlexMode.Shrink and flexSig.GrowRatio == 0,
		"reactive flex switches from number to preset string and resets GrowRatio"
	)
	mode:set(nil)
	flush()
	expect(flexSig.FlexMode == Enum.UIFlexMode.Fill, "reactive flex falls back to Fill on nil")

	expect(flexFn.FlexMode == Enum.UIFlexMode.Custom and flexFn.GrowRatio == 4, "function flex initializes")
	fill:set(false)
	flush()
	expect(flexFn.FlexMode == Enum.UIFlexMode.None and flexFn.GrowRatio == 0, "function flex updates")

	expect(scaleDefault:IsA("UIScale") and scaleDefault.Scale == 1, "scale() defaults to 1")
	expect(scaleNum.Scale == 1.5, "scale(number) sets static Scale")
	expect(scaleDyn.Scale == 1.25, "scale(node) binds initial Scale")
	scaleVal:set(2)
	flush()
	expect(scaleDyn.Scale == 2, "scale(node) updates reactively")

	flexSig:Destroy()
	mode:set(5)
	flush()
	expect(mode:peek() == 5, "destroying UIFlexItem does not destroy the user's signal")

	s:Destroy()
end)

test("layout · flex resolves unknown mode in static or reactive config with grow to Custom", function()
	const staticBad = env.fresh("bogusFlexStatic")
	const dynBad = env.fresh("bogusFlexDyn")
	const modeSig = Flux.signal(dynBad :: any)
	const noGrowSig = Flux.signal(env.fresh("bogusFlexNoGrow") :: any)

	local fxStatic, fxDyn, fxNoGrow, sc
	const warned = env.warnings(function()
		sc = Flux.scope(function()
			fxStatic = Flux.flex({ mode = staticBad, grow = 2 })
			fxDyn = Flux.flex({ mode = modeSig, grow = 2 })
			fxNoGrow = Flux.flex({ mode = noGrowSig })
		end)
		flush()
	end)

	expect(#warned >= 3, `unknown flex mode warns for static and reactive configs (got {#warned})`)
	expect(
		fxStatic.FlexMode == Enum.UIFlexMode.Custom and fxStatic.GrowRatio == 2,
		"static flex config with unknown mode and grow falls back to UIFlexMode.Custom"
	)
	expect(
		fxDyn.FlexMode == Enum.UIFlexMode.Custom and fxDyn.GrowRatio == 2,
		"reactive flex config with unknown mode and grow falls back to UIFlexMode.Custom"
	)
	expect(fxNoGrow.FlexMode == Enum.UIFlexMode.Fill, "reactive flex config without grow falls back to UIFlexMode.Fill")

	sc:Destroy()
	modeSig:Destroy()
	noGrowSig:Destroy()
end)

test("layout · reactive FlexConfig, nil reactive fallbacks, and sequence keypoint passthrough", function()
	const ColorSequenceKeypoint = env.Compat.ColorSequenceKeypoint
	const NumberSequenceKeypoint = env.Compat.NumberSequenceKeypoint

	const modeSig = Flux.signal("custom" :: any)
	const growSig = Flux.signal(3 :: any)
	const shrinkSig = Flux.signal(1 :: any)
	const cornerSig = Flux.signal(12 :: any)
	const gapSig = Flux.signal(10 :: any)
	const gridGapSig = Flux.signal(Vector2.new(8, 8) :: any)

	local flexItem, cornerInst, listInst, gridInst, gradInst
	const s = Flux.scope(function()
		flexItem = Flux.flex({ mode = modeSig, grow = growSig, shrink = shrinkSig })
		cornerInst = Flux.corner(cornerSig)
		listInst = Flux.list({ gap = gapSig })
		gridInst = Flux.grid({ gap = gridGapSig })
		gradInst = Flux.gradient({
			color = {
				ColorSequenceKeypoint.new(0, Color3.new(1, 0, 0)),
				ColorSequenceKeypoint.new(1, Color3.new(0, 0, 1)),
			},
			transparency = {
				NumberSequenceKeypoint.new(0, 0),
				NumberSequenceKeypoint.new(1, 0.5),
			},
		})
	end)
	flush()

	expect(flexItem.FlexMode == Enum.UIFlexMode.Custom and flexItem.GrowRatio == 3, "reactive FlexConfig initializes")
	modeSig:set("fill")
	growSig:set(0)
	shrinkSig:set(0)
	flush()
	expect(flexItem.FlexMode == Enum.UIFlexMode.Fill, "reactive FlexConfig mode updates")

	cornerSig:set(nil)
	gapSig:set(nil)
	gridGapSig:set(nil)
	flush()
	expect(cornerInst.CornerRadius == UDim.new(0, 8), "reactive corner falls back to UDim(0, 8) on nil")
	expect(listInst.Padding == UDim.new(), "reactive list gap falls back to zero UDim on nil")
	expect(gridInst.CellPadding == UDim2.fromOffset(5, 5), "reactive grid gap falls back to (5,5) on nil")

	expect(
		#gradInst.Color.Keypoints == 2 and gradInst.Color.Keypoints[1].Value == Color3.new(1, 0, 0),
		"gradient keeps ColorSequenceKeypoint array"
	)
	expect(
		#gradInst.Transparency.Keypoints == 2 and gradInst.Transparency.Keypoints[2].Value == 0.5,
		"gradient keeps NumberSequenceKeypoint array"
	)

	s:Destroy()
	modeSig:Destroy()
	growSig:Destroy()
	shrinkSig:Destroy()
	cornerSig:Destroy()
	gapSig:Destroy()
	gridGapSig:Destroy()
end)

test(
	"layout · grid Q6 axis routing, corner fallbacks, stroke offset nil reset, and dynamic flex/gradient paths",
	function()
		-- 1. Q6: Layout.grid routes justify to fill axis and align to cross axis (static + reactive)
		const gx = Flux.grid({
			fill = "x",
			justify = "end",
			align = "start",
		})
		expect(
			gx.HorizontalAlignment == Enum.HorizontalAlignment.Right
				and gx.VerticalAlignment == Enum.VerticalAlignment.Top,
			"grid fill='x' maps justify->HorizontalAlignment and align->VerticalAlignment"
		)

		const gy = Flux.grid({
			fill = "y",
			justify = "end",
			align = "start",
		})
		expect(
			gy.HorizontalAlignment == Enum.HorizontalAlignment.Left
				and gy.VerticalAlignment == Enum.VerticalAlignment.Bottom,
			"grid fill='y' maps justify->VerticalAlignment and align->HorizontalAlignment"
		)

		const fillSig = Flux.signal("x" :: any)
		const alignSig = Flux.signal("start" :: any)
		const justifySig = Flux.signal("end" :: any)
		const maxSig = Flux.signal(3 :: any)
		const wrapsSig = Flux.signal(true)
		const offsetSig = Flux.signal(6 :: any)
		const vCorner = Flux.signal(nil :: any)
		const hCorner = Flux.signal(10 :: any)
		const rCorner = Flux.signal(nil :: any)
		const flexSrc = Flux.signal({
			mode = "not-a-mode",
			grow = 2,
			shrink = 0.5,
			lineAlign = "end",
		} :: any)

		local dynGrid, dynList, dynStroke, dynFlex, gradOneKp
		local cornerParent: any = nil
		const sc = Flux.scope(function()
			dynGrid = Flux.grid({
				fill = fillSig,
				align = alignSig,
				justify = justifySig,
				maxCells = maxSig,
			})
			dynList = Flux.list({
				wraps = wrapsSig,
			})
			dynStroke = Flux.stroke({
				offset = offsetSig,
			})
			dynFlex = Flux.flex(flexSrc)
			gradOneKp = Flux.gradient({
				color = { env.Compat.ColorSequenceKeypoint.new(0, Color3.new(1, 0, 0)) },
			})
			cornerParent = Flux.new("Frame")({
				Flux.corner({
					vertical = vCorner,
					horizontal = hCorner,
					radius = rCorner,
				}),
			})
		end)
		flush()
		expect(
			dynGrid.HorizontalAlignment == Enum.HorizontalAlignment.Right
				and dynGrid.VerticalAlignment == Enum.VerticalAlignment.Top
				and dynGrid.FillDirectionMaxCells == 3,
			"reactive grid initial fill='x' alignment and maxCells"
		)
		expect(dynList.Wraps == true, "reactive list wraps")
		expect(dynStroke.BorderOffset == UDim.new(0, 6), "initial stroke offset")
		expect(gradOneKp:IsA("UIGradient"), "single keypoint ColorSequence works")
		expect(
			dynFlex.FlexMode == Enum.UIFlexMode.Custom and dynFlex.GrowRatio == 2,
			"reactive flex falls back to custom on unknown mode with grow"
		)

		-- Flip reactive fill -> "y", clear align/justify/maxCells/wraps/offset to nil, flip corner fallbacks & flex nil ratios
		fillSig:set("y")
		alignSig:set("end")
		justifySig:set("start")
		maxSig:set(nil)
		wrapsSig:set(false)
		offsetSig:set(nil)
		vCorner:set(14)
		hCorner:set(nil)
		rCorner:set(5)
		flexSrc:set({ mode = nil, grow = nil, shrink = nil, lineAlign = "start" })
		flush()
		expect(
			dynGrid.HorizontalAlignment == Enum.HorizontalAlignment.Right
				and dynGrid.VerticalAlignment == Enum.VerticalAlignment.Top
				and dynGrid.FillDirectionMaxCells == 0,
			"reactive grid fill='y' swaps align/justify axes and resets nil maxCells to 0"
		)
		expect(dynList.Wraps == false, "reactive list wraps updates to false")
		expect(dynStroke.BorderOffset == UDim.new(0, 0), "reactive stroke nil offset resets to 0")
		expect(
			dynFlex.FlexMode == Enum.UIFlexMode.Fill and dynFlex.GrowRatio == 0,
			"reactive flex resets nil grow/shrink to Fill/0"
		)

		fillSig:set(nil)
		alignSig:set(nil)
		justifySig:set(nil)
		vCorner:set(nil)
		rCorner:set(nil)
		flush()
		expect(
			dynGrid.FillDirection == Enum.FillDirection.Horizontal
				and dynGrid.HorizontalAlignment == Enum.HorizontalAlignment.Left
				and dynGrid.VerticalAlignment == Enum.VerticalAlignment.Top,
			"nil fill/align/justify reset to defaults"
		)

		sc:Destroy()
		if cornerParent then
			cornerParent:Destroy()
		end
		dynGrid:Destroy()
		dynList:Destroy()
		dynStroke:Destroy()
		dynFlex:Destroy()
		gradOneKp:Destroy()
		fillSig:Destroy()
		alignSig:Destroy()
		justifySig:Destroy()
		maxSig:Destroy()
		wrapsSig:Destroy()
		offsetSig:Destroy()
		vCorner:Destroy()
		hCorner:Destroy()
		rCorner:Destroy()
		flexSrc:Destroy()
	end
)

test(
	"layout · padding bottom, corner horizontal fallthrough, grid invalid/empty fill, and dynamic flex shapes",
	function()
		-- 1. Padding bottom + y shorthand
		const pad = Flux.padding({ bottom = 12, y = 4 })
		expect(
			pad.PaddingBottom == UDim.new(0, 12) and pad.PaddingTop == UDim.new(0, 4),
			"padding resolves explicit bottom and y axis fallback"
		)
		pad:Destroy()

		-- 2. Reactive corner side fallthrough: topLeft -> top -> horizontal -> radius -> 8
		const tl = Flux.signal(20 :: any)
		const vert = Flux.signal(16 :: any)
		const horiz = Flux.signal(12 :: any)
		const rad = Flux.signal(4 :: any)
		const corner = Flux.corner({ topLeft = tl, top = vert, left = horiz, radius = rad })
		const radius = Flux.property(corner, "TopLeftRadius")
		expect(radius:get() == UDim.new(0, 20), "corner uses specific corner first")
		tl:set(nil)
		vert:set(nil)
		flush()
		expect(radius:get() == UDim.new(0, 12), "corner falls through nil vertical to horizontal")
		horiz:set(nil)
		flush()
		expect(radius:get() == UDim.new(0, 4), "corner falls through nil horizontal to radius")
		rad:set(nil)
		flush()
		expect(radius:get() == UDim.new(0, 0), "corner falls back to default 0 when all nil")
		radius:Destroy()
		corner:Destroy()
		tl:Destroy()
		vert:Destroy()
		horiz:Destroy()
		rad:Destroy()

		-- 3. Grid empty config, invalid fill fallback, and reactive fill cleanup with scope
		const emptyGrid = Flux.grid({})
		expect(emptyGrid.FillDirection == Enum.FillDirection.Horizontal, "empty grid uses defaults")
		emptyGrid:Destroy()

		const fillWarned = env.warnings(function()
			const badGrid = Flux.grid({ fill = "diagonal" :: any, align = "center" })
			expect(
				badGrid.FillDirection == Enum.FillDirection.Horizontal
					and badGrid.VerticalAlignment == Enum.VerticalAlignment.Center,
				"invalid grid fill falls back to horizontal"
			)
			badGrid:Destroy()
		end)
		expect(#fillWarned == 1, "unknown grid fill warns once")

		local scopedGrid: any = nil
		local fillReads = 0
		const sigFill = Flux.signal("y")
		const gridScope = Flux.scope(function()
			scopedGrid = Flux.grid({
				fill = function()
					fillReads += 1
					return sigFill:get()
				end,
				justify = "end",
			})
		end)
		flush()
		expect(
			fillReads >= 1 and scopedGrid.VerticalAlignment == Enum.VerticalAlignment.Bottom,
			"reactive fill routes axis"
		)
		const beforeDestroy = fillReads
		gridScope:Destroy()
		sigFill:set("x")
		flush()
		expect(fillReads == beforeDestroy, "destroying grid cleans internal fill computed")
		sigFill:Destroy()

		-- 4. Dynamic flex switching across mode, shrink, lineAlign, EnumItem, and number
		const flexCfg = Flux.signal({ mode = "grow", shrink = 3, lineAlign = "end" } :: any)
		const flex = Flux.flex(flexCfg)
		flush()
		expect(
			flex.FlexMode == Enum.UIFlexMode.Grow
				and flex.ShrinkRatio == 3
				and flex.ItemLineAlignment == Enum.ItemLineAlignment.End,
			"reactive flex config sets mode, shrink, and lineAlign"
		)
		flexCfg:set({ shrink = 0.5, lineAlign = "stretch" })
		flush()
		expect(
			flex.FlexMode == Enum.UIFlexMode.Custom
				and flex.GrowRatio == 0
				and flex.ShrinkRatio == 0.5
				and flex.ItemLineAlignment == Enum.ItemLineAlignment.Stretch,
			"reactive flex with shrink defaults to Custom mode"
		)
		flexCfg:set(Enum.UIFlexMode.Shrink)
		flush()
		expect(
			flex.FlexMode == Enum.UIFlexMode.Shrink and flex.ShrinkRatio == 0,
			"reactive flex accepts EnumItem and resets ShrinkRatio"
		)
		flexCfg:set(2.5)
		flush()
		expect(
			flex.FlexMode == Enum.UIFlexMode.Custom and flex.GrowRatio == 2.5,
			"reactive flex switches cleanly to numeric weight"
		)
		flex:Destroy()
		flexCfg:Destroy()
	end
)

test("Flux.shadow creates and binds UIShadow shape/text/inset options", function()
	const sh = Flux.shadow({
		blurRadius = 6,
		color = Color3.new(0, 0, 0),
		transparency = 0.25,
		offset = Vector2.new(1, 3),
		spread = 2,
		mode = "text",
		inset = true,
		showBehindParent = false,
		zIndex = 2,
		enabled = true,
	})
	expect(sh:IsA("UIShadow"), "Flux.shadow creates a UIShadow")
	expect.eq(sh.BlurRadius, UDim.new(0, 6), "shadow blurRadius number converts to UDim")
	expect.eq(sh.Offset, UDim2.fromOffset(1, 3), "shadow offset Vector2 converts to UDim2")
	expect.eq(sh.Spread, UDim2.fromOffset(2, 2), "shadow spread number converts to UDim2")
	expect.eq(sh.Transparency, 0.25, "shadow transparency applied")
	expect.eq(sh.Inset, true, "shadow inset applied")
	expect.eq(sh.ShowBehindParent, false, "shadow showBehindParent applied")
	expect.eq(sh.ZIndex, 2, "shadow zIndex applied")
	expect.eq(sh.Enabled, true, "shadow enabled applied")
	if (Enum :: any).ApplyShadowMode ~= nil then
		expect.eq(sh.Mode, (Enum :: any).ApplyShadowMode.Text, "shadow mode='text' resolves Enum.ApplyShadowMode.Text")
	end
	sh:Destroy()

	const blurSig = Flux.signal(2)
	const modeSig = Flux.signal("shape" :: "shape" | "text")
	const reactiveShadow = Flux.shadow({
		blurRadius = blurSig,
		mode = modeSig,
	})
	expect.eq(reactiveShadow.BlurRadius, UDim.new(0, 2), "reactive blur initializes")
	blurSig:set(10)
	modeSig:set("text")
	flush()
	expect.eq(reactiveShadow.BlurRadius, UDim.new(0, 10), "reactive blur updates")
	if (Enum :: any).ApplyShadowMode ~= nil then
		expect.eq(reactiveShadow.Mode, (Enum :: any).ApplyShadowMode.Text, "reactive mode updates")
	end

	-- Default empty config
	const defaultShadow = Flux.shadow()
	expect.eq(defaultShadow.BlurRadius, UDim.new(0, 0), "default shadow blurRadius is 0")
	expect.eq(defaultShadow.Offset, UDim2.new(), "default shadow offset is 0")
	expect.eq(defaultShadow.ShowBehindParent, false, "default shadow ShowBehindParent is false")
	defaultShadow:Destroy()
	const behindShadow = Flux.shadow({ showBehindParent = true })
	expect.eq(behindShadow.ShowBehindParent, true, "explicit showBehindParent = true is honored")
	behindShadow:Destroy()
	reactiveShadow:Destroy()
	blurSig:Destroy()
	modeSig:Destroy()
end)

test(
	"layout · nil-config defaults, reactive nil fallbacks, static corner precedence, gradient arrays, and y-only sizeConstraint",
	function()
		-- 1. Calling config-based helpers with nil config uses EMPTY defaults safely
		const nilStroke = Flux.stroke()
		const nilList = Flux.list()
		const nilGrid = Flux.grid()
		const nilGrad = Flux.gradient()
		const nilSize = Flux.sizeConstraint()
		const nilTextSize = Flux.textSizeConstraint()
		const nilShadow = Flux.shadow()
		expect(nilStroke:IsA("UIStroke"), "stroke() with nil config creates UIStroke")
		expect(
			nilList:IsA("UIListLayout") and nilList.SortOrder == Enum.SortOrder.LayoutOrder,
			"list() with nil config creates UIListLayout sorted by LayoutOrder"
		)
		expect(
			nilGrid:IsA("UIGridLayout") and nilGrid.SortOrder == Enum.SortOrder.LayoutOrder,
			"grid() with nil config creates UIGridLayout sorted by LayoutOrder"
		)
		expect(nilGrad:IsA("UIGradient"), "gradient() with nil config creates UIGradient")
		expect(nilSize:IsA("UISizeConstraint"), "sizeConstraint() with nil config creates UISizeConstraint")
		expect(
			nilTextSize:IsA("UITextSizeConstraint"),
			"textSizeConstraint() with nil config creates UITextSizeConstraint"
		)
		expect(nilShadow:IsA("UIShadow"), "shadow() with nil config creates UIShadow")
		nilStroke:Destroy()
		nilList:Destroy()
		nilGrid:Destroy()
		nilGrad:Destroy()
		nilSize:Destroy()
		nilTextSize:Destroy()
		nilShadow:Destroy()

		-- 2. Reactive props transitioning from non-nil to nil restore exact default constants
		const gapSig = Flux.signal(12 :: any)
		const padSig = Flux.signal(10 :: any)
		const offSig = Flux.signal(Vector2.new(4, 5) :: any)
		const radSig = Flux.signal(16 :: any)
		const cellSig = Flux.signal(40 :: any)
		const gridGapSig = Flux.signal(12 :: any)

		const rList = Flux.list({ gap = gapSig })
		const rPad = Flux.padding(padSig)
		const rShadow = Flux.shadow({ offset = offSig })
		const rCorner = Flux.corner(radSig)
		const rGrid = Flux.grid({ cell = cellSig, gap = gridGapSig })
		flush()

		expect.eq(rList.Padding, UDim.new(0, 12), "reactive list gap initializes")
		expect.eq(rPad.PaddingTop, UDim.new(0, 10), "reactive padding initializes")
		expect.eq(rShadow.Offset, UDim2.fromOffset(4, 5), "reactive shadow offset initializes")
		expect.eq(rCorner.CornerRadius, UDim.new(0, 16), "reactive corner radius initializes")
		expect.eq(rGrid.CellSize, UDim2.fromOffset(40, 40), "reactive grid cell initializes")
		expect.eq(rGrid.CellPadding, UDim2.fromOffset(12, 12), "reactive grid gap initializes")

		gapSig:set(nil)
		padSig:set(nil)
		offSig:set(nil)
		radSig:set(nil)
		cellSig:set(nil)
		gridGapSig:set(nil)
		flush()

		expect.eq(rList.Padding, UDim.new(0, 0), "reactive list gap resets to ZERO_UDIM on nil")
		expect.eq(rPad.PaddingTop, UDim.new(0, 0), "reactive padding resets to ZERO_UDIM on nil")
		expect.eq(rShadow.Offset, UDim2.new(0, 0, 0, 0), "reactive shadow offset resets to ZERO_UDIM2 on nil")
		expect.eq(rCorner.CornerRadius, UDim.new(0, 8), "reactive corner radius resets to DEFAULT_CORNER on nil")
		expect.eq(rGrid.CellSize, UDim2.fromOffset(100, 100), "reactive grid cell resets to DEFAULT_CELL_SIZE on nil")
		expect.eq(rGrid.CellPadding, UDim2.fromOffset(5, 5), "reactive grid gap resets to DEFAULT_CELL_PADDING on nil")

		rList:Destroy()
		rPad:Destroy()
		rShadow:Destroy()
		rCorner:Destroy()
		rGrid:Destroy()
		gapSig:Destroy()
		padSig:Destroy()
		offSig:Destroy()
		radSig:Destroy()
		cellSig:Destroy()
		gridGapSig:Destroy()

		-- 3. Static per-corner precedence: corner -> vertical -> horizontal -> radius
		const staticCorner = Flux.corner({ top = 12, left = 6, radius = 4 })
		expect.eq(staticCorner.TopLeftRadius, UDim.new(0, 12), "static vertical wins over horizontal and radius")
		expect.eq(staticCorner.TopRightRadius, UDim.new(0, 12), "static vertical applies to both top corners")
		expect.eq(staticCorner.BottomLeftRadius, UDim.new(0, 6), "static horizontal wins over radius")
		expect.eq(staticCorner.BottomRightRadius, UDim.new(0, 4), "static radius applies as fallback")
		staticCorner:Destroy()

		const explicitCorner = Flux.corner({ topLeft = 20, top = 12, left = 6, radius = 4 })
		expect.eq(explicitCorner.TopLeftRadius, UDim.new(0, 20), "static explicit corner wins over side/radius")
		explicitCorner:Destroy()

		-- 4. Gradient single-stop arrays and empty-table fallbacks
		const singleGrad = Flux.gradient({
			color = { Color3.new(1, 0, 0) },
			transparency = { 0.5 },
		})
		expect.eq(
			singleGrad.Color.Keypoints[1].Value,
			Color3.new(1, 0, 0),
			"single-element color array builds sequence"
		)
		sert.near(
			singleGrad.Transparency.Keypoints[1].Value,
			0.5,
			1e-4,
			"single-element transparency array builds sequence"
		)
		singleGrad:Destroy()

		const emptyGrad = Flux.gradient({
			color = {},
			transparency = {},
		})
		expect(
			#emptyGrad.Color.Keypoints >= 2 and emptyGrad.Color.Keypoints[1].Value == Color3.new(1, 1, 1),
			"empty color table falls back to solid white ColorSequence"
		)
		expect(
			#emptyGrad.Transparency.Keypoints >= 2 and emptyGrad.Transparency.Keypoints[1].Value == 0,
			"empty transparency table falls back to 0 NumberSequence"
		)
		emptyGrad:Destroy()

		-- 5. sizeConstraint with only y bounds (minHeight / maxHeight)
		const yBounds = Flux.sizeConstraint({ minHeight = 50, maxHeight = 200 })
		expect.eq(yBounds.MinSize, Vector2.new(0, 50), "minHeight-only sets MinSize with x fallback 0")
		expect.eq(yBounds.MaxSize, Vector2.new(math.huge, 200), "maxHeight-only sets MaxSize with x fallback math.huge")
		yBounds:Destroy()
	end
)

test(
	"layout · list flex EnumItems, pinned-only alignment, reactive nil fallbacks, and Flux.clean ownership",
	function()
		-- 1. Raw Enum.UIFlexAlignment values route to HorizontalFlex/VerticalFlex
		const staticFlex = Flux.list({
			direction = "x",
			justify = Enum.UIFlexAlignment.SpaceBetween,
		})
		expect.eq(
			staticFlex.HorizontalFlex,
			Enum.UIFlexAlignment.SpaceBetween,
			"raw Enum.UIFlexAlignment routes to HorizontalFlex"
		)
		expect.eq(
			staticFlex.HorizontalAlignment,
			Enum.HorizontalAlignment.Left,
			"flex justify keeps HorizontalAlignment at start"
		)
		staticFlex:Destroy()

		const flexSig = Flux.signal(Enum.UIFlexAlignment.SpaceEvenly :: any)
		const reactiveFlex = Flux.list({ direction = "x", justify = flexSig })
		flush()
		expect.eq(
			reactiveFlex.HorizontalFlex,
			Enum.UIFlexAlignment.SpaceEvenly,
			"reactive raw Enum.UIFlexAlignment routes to HorizontalFlex"
		)
		expect.eq(
			reactiveFlex.HorizontalAlignment,
			Enum.HorizontalAlignment.Left,
			"reactive flex alignment keeps start alignment"
		)
		flexSig:set("end")
		flush()
		expect.eq(
			reactiveFlex.HorizontalFlex,
			Enum.UIFlexAlignment.None,
			"switching away from flex clears HorizontalFlex"
		)
		expect.eq(reactiveFlex.HorizontalAlignment, Enum.HorizontalAlignment.Right, "switching to 'end' sets Right")
		reactiveFlex:Destroy()
		flexSig:Destroy()

		-- 2. Pinned-only horizontalAlign/verticalAlign without align or justify
		const pinnedOnly = Flux.list({ horizontalAlign = "center", verticalAlign = "end" })
		expect.eq(
			pinnedOnly.HorizontalAlignment,
			Enum.HorizontalAlignment.Center,
			"pinned-only horizontalAlign applies"
		)
		expect.eq(pinnedOnly.VerticalAlignment, Enum.VerticalAlignment.Bottom, "pinned-only verticalAlign applies")
		pinnedOnly:Destroy()

		-- 3. Reactive list justify and direction nil fallbacks
		const dirSig = Flux.signal("x" :: any)
		const justSig = Flux.signal("end" :: any)
		const fallList = Flux.list({ direction = dirSig, justify = justSig })
		flush()
		expect.eq(fallList.FillDirection, Enum.FillDirection.Horizontal, "reactive list direction starts horizontal")
		expect.eq(fallList.HorizontalAlignment, Enum.HorizontalAlignment.Right, "reactive list justify starts Right")
		justSig:set(nil)
		flush()
		expect.eq(
			fallList.HorizontalAlignment,
			Enum.HorizontalAlignment.Left,
			"reactive list justify nil falls back to map.start"
		)
		dirSig:set(nil)
		flush()
		expect.eq(
			fallList.FillDirection,
			Enum.FillDirection.Vertical,
			"reactive list direction nil falls back to Vertical"
		)
		fallList:Destroy()
		dirSig:Destroy()
		justSig:Destroy()

		-- 4. Caller-owned signal passed to Flux.padding is NOT destroyed when UIPadding is destroyed
		const ownedPadSig = Flux.signal(8)
		const ownedPad = Flux.padding(ownedPadSig)
		flush()
		expect.eq(ownedPad.PaddingTop, UDim.new(0, 8), "signal-backed padding applies")
		ownedPad:Destroy()
		expect.eq(ownedPadSig:get(), 8, "destroying padding leaves caller-owned signal intact")
		ownedPadSig:set(16)
		expect.eq(ownedPadSig:get(), 16, "caller-owned signal remains writable after padding destroy")
		ownedPadSig:Destroy()

		-- 5. Function-backed padding cleans its internal computed via Flux.clean on scope teardown
		local scopedPad: any = nil
		local padReads = 0
		const padSrc = Flux.signal(6)
		const padScope = Flux.scope(function()
			scopedPad = Flux.padding(function()
				padReads += 1
				return padSrc:get()
			end)
		end)
		flush()
		expect(padReads >= 1 and scopedPad.PaddingTop == UDim.new(0, 6), "function-backed padding tracks source")
		const padReadsBefore = padReads
		padScope:Destroy()
		padSrc:set(14)
		flush()
		expect.eq(padReads, padReadsBefore, "destroying padding scope cleans internal source computed")
		scopedPad:Destroy()
		padSrc:Destroy()

		-- 6. Function-backed list direction cleans its internal computed via Flux.clean on scope teardown
		local scopedList: any = nil
		local dirReads = 0
		const dirSrc = Flux.signal("x")
		const listScope = Flux.scope(function()
			scopedList = Flux.list({
				direction = function()
					dirReads += 1
					return dirSrc:get()
				end,
				justify = "end",
			})
		end)
		flush()
		expect(
			dirReads >= 1 and scopedList.HorizontalAlignment == Enum.HorizontalAlignment.Right,
			"function-backed list direction routes axis"
		)
		const dirReadsBefore = dirReads
		listScope:Destroy()
		dirSrc:set("y")
		flush()
		expect.eq(dirReads, dirReadsBefore, "destroying list scope cleans internal direction computed")
		scopedList:Destroy()
		dirSrc:Destroy()
	end
)

test("layout · flex defaults to Custom for nested reactive ratios in either config form", function()
	const grow = Flux.signal(nil :: number?)
	const cfg = { grow = grow }
	const source = Flux.signal(cfg)
	local direct, wrapped
	const scope = Flux.scope(function()
		direct = Flux.flex(cfg)
		wrapped = Flux.flex(source)
	end)
	flush()
	expect.eq(direct.FlexMode, Enum.UIFlexMode.Custom, "direct config defaults to Custom")
	expect.eq(wrapped.FlexMode, direct.FlexMode, "reactive wrapper does not change config semantics")
	expect.eq(wrapped.GrowRatio, 0, "nil ratio uses zero")
	grow:set(2)
	flush()
	expect.eq(wrapped.FlexMode, Enum.UIFlexMode.Custom, "mode remains Custom")
	expect.eq(wrapped.GrowRatio, 2, "ratio updates")
	grow:set(nil)
	flush()
	expect.eq(wrapped.FlexMode, Enum.UIFlexMode.Custom, "mode remains Custom when ratio is unset")
	expect.eq(wrapped.GrowRatio, 0, "ratio returns to zero")
	scope:Destroy()
	source:Destroy()
	grow:Destroy()
end)

test("layout · reactive Flux.corner(CornerSides), Flux.stroke enabled/zIndex, and toSequence numeric loop", function()
	-- 1. Reactive CornerSides signal + nested reactive side + switching to scalar length
	const innerTop = Flux.signal(10)
	const cornerSrc = Flux.signal({ top = innerTop, bottomLeft = 4 } :: any)
	local c: UICorner
	const s = Flux.scope(function()
		c = Flux.corner(cornerSrc)
	end)
	flush()
	expect(
		c.TopLeftRadius == UDim.new(0, 10) and c.TopRightRadius == UDim.new(0, 10),
		"reactive CornerSides sets top corners"
	)
	expect(
		c.BottomLeftRadius == UDim.new(0, 4) and c.BottomRightRadius == UDim.new(0, 0),
		"reactive CornerSides sets bottom corners"
	)

	innerTop:set(16)
	flush()
	expect(
		c.TopLeftRadius == UDim.new(0, 16) and c.TopRightRadius == UDim.new(0, 16),
		"nested reactive field inside CornerSides tracks"
	)

	cornerSrc:set(24)
	flush()
	expect(c.CornerRadius == UDim.new(0, 24), "reactive corner switches cleanly to scalar CornerRadius")

	cornerSrc:set(nil)
	flush()
	expect(c.CornerRadius == UDim.new(0, 8), "reactive corner nil resets to default radius")

	-- Function-backed reactive CornerSides cleans up internal computed with scope
	const fnCorner = Flux.corner(function()
		return { radius = innerTop() }
	end)
	flush()
	expect(fnCorner.TopLeftRadius == UDim.new(0, 16), "getter-backed CornerSides applies radius")
	fnCorner:Destroy()

	-- 2. Flux.stroke enabled and zIndex (static and reactive)
	const enSig = Flux.signal(false)
	const zSig = Flux.signal(5)
	const st = Flux.stroke({ enabled = enSig, zIndex = zSig, thickness = 2 })
	flush()
	expect(st.Enabled == false and st.ZIndex == 5, "stroke sets reactive enabled and zIndex")
	enSig:set(true)
	zSig:set(9)
	flush()
	expect(st.Enabled == true and st.ZIndex == 9, "stroke enabled and zIndex update reactively")
	st:Destroy()

	-- 3. toSequence iterates 1..n cleanly even with extra non-numeric keys
	const mixedColors: any = { Color3.new(1, 0, 0), Color3.new(0, 0, 1), extra = "ignored" }
	const grad = Flux.gradient({ color = mixedColors })
	expect.eq(#grad.Color.Keypoints, 2, "toSequence builds keypoints from 1..n ignoring non-numeric keys")
	grad:Destroy()

	s:Destroy()
	innerTop:Destroy()
	cornerSrc:Destroy()
	enSig:Destroy()
	zSig:Destroy()
end)
