--!nonstrict
--[[
	ValueTypes: pure schema, codecs, parsers, formatters, NaN-safe equality, defaults, parts, flags, and
	`ValueTypes.CFrame` constructors.
]]

local Helpers
if game ~= nil then
	Helpers =
		require(game:GetService("ReplicatedStorage"):WaitForChild("FluxInspect.unit"):WaitForChild("Helpers")) :: any
else
	Helpers = require("./Helpers")
end

const Compat = Helpers.Compat
const FluxInspect = Helpers.FluxInspect
const ValueTypes = FluxInspect.ValueTypes

const test = Helpers.test
const ctest = Helpers.ctest
const expect = Helpers.expect

const Color3 = Compat.Color3
const CFrame = Compat.CFrame
const Enum = Compat.Enum
const Font = Compat.Font
const NumberRange = Compat.NumberRange
const Rect = Compat.Rect
const TweenInfo = Compat.TweenInfo
const UDim = Compat.UDim
const UDim2 = Compat.UDim2
const Vector2 = Compat.Vector2
const Vector3 = Compat.Vector3
const ColorSequence = Compat.ColorSequence
const NumberSequence = Compat.NumberSequence

const function same(a: unknown, b: unknown, why: string?)
	expect(ValueTypes.equal(a, b), `{why or "values differ"}: {tostring(a)} vs {tostring(b)}`)
end

test("value types · numbers format cleanly and typed text parses by kind", function()
	expect.eq(ValueTypes.format(3), "3")
	expect.eq(ValueTypes.format(-0), "0", "-0 normalizes to 0")
	expect.eq(ValueTypes.format(0.1 + 0.2), "0.3", "three places, trailing zeros gone")
	expect.eq(ValueTypes.format(-0.0004), "-0.0004", "a small number keeps three figures")
	expect.eq(ValueTypes.format(1e15), "1e+15", "huge magnitudes avoid integer overflow format")
	expect.eq(ValueTypes.format(0 / 0), "nan")
	expect.eq(ValueTypes.format(math.huge), "inf")
	expect.eq(ValueTypes.format(-math.huge), "-inf")
	expect.eq(ValueTypes.format(-0.00001), "-1e-05")
	expect.eq(ValueTypes.format(true), "true")
	expect.eq(ValueTypes.format(false), "false")
	expect.eq(ValueTypes.format(nil, { kind = "Instance" }), "None", "no reference reads None")

	const number = ValueTypes.typeFor("float")
	expect.eq(number.kind, "number")
	expect.eq(ValueTypes.typed(number), true)
	expect.eq(select(2, ValueTypes.parse(" 2.5 ", number)), 2.5)
	expect.eq(ValueTypes.parse("abc", number), false, "text that isn't a number")
	expect.eq(ValueTypes.parse("nan", number), false, "nor NaN")
	const int = ValueTypes.typeFor("int")
	expect.eq(int.integer, true)
	expect.eq(int.name, "int", "Roblox's own name stays with it")
	expect.eq(ValueTypes.parse("1.5", int), false, "an int takes whole numbers")
	expect.eq(ValueTypes.parse(tostring(2 ^ 31), int), false, "within its range")
	expect.eq(ValueTypes.parse(tostring(-(2 ^ 31) - 1), int), false, "lower bound enforced")
	expect.eq(select(2, ValueTypes.parse("-7", int)), -7)

	const bool = ValueTypes.typeFor("bool")
	expect.eq(ValueTypes.typed(bool), false)
	expect.eq(select(2, ValueTypes.parse("yes", bool)), true)
	expect.eq(select(2, ValueTypes.parse("Off", bool)), false)
	expect.eq(ValueTypes.parse("maybe", bool), false)
	const text = ValueTypes.typeFor("string", { maxLength = 4 })
	expect.eq(select(2, ValueTypes.parse(" ab ", text)), " ab ", "a string keeps its spaces")
	expect.eq(ValueTypes.parse("abcde", text), false, "and its length")

	expect.eq(ValueTypes.typeFor("OptionalCoordinateFrame").kind, "CFrame")
	expect.eq(ValueTypes.typeFor("OptionalCoordinateFrame").optional, true)
	expect.eq(ValueTypes.editable({ kind = "ProtectedString" }), false, "a script's source only reads")
	expect.eq(ValueTypes.editable({ kind = "Vector3" }), true)
end)

test("value types · codecs, NaN-safe equality, format type dispatch, and defaults", function()
	expect.eq(ValueTypes.format(nil, { kind = "PhysicalProperties" }), "Default", "default physics")
	expect.eq(ValueTypes.format(nil, { kind = "Vector3" }), "", "nil is blank for a kind without a word for it")
	expect.eq(ValueTypes.format(nil), "")
	expect(string.find(ValueTypes.format({}), "^table") ~= nil, "unsupported value falls back to tostring")

	expect(ValueTypes.equal(0 / 0, 0 / 0), "two NaNs are the same number")
	expect(
		ValueTypes.equal(Vector3.new(0 / 0, 1, 2), Vector3.new(0 / 0, 1, 2)),
		"NaN components compare equal in Vector3"
	)
	expect(ValueTypes.equal(CFrame.new(0 / 0, 0, 0), CFrame.new(0 / 0, 0, 0)), "NaN components compare equal in CFrame")
	expect(ValueTypes.equal(Color3.new(0 / 0, 0, 0), Color3.new(0 / 0, 0, 0)), "NaN components compare equal in Color3")
	expect(not ValueTypes.equal(Vector3.new(0 / 0, 1, 2), Vector3.new(0, 1, 2)))
	expect(not ValueTypes.equal(1, "1"), "values of two kinds differ")
	expect(not ValueTypes.equal(1, 2))

	const narrowed = ValueTypes.typeFor("int", { min = 0, className = "Part" })
	expect.eq(narrowed.kind, "number")
	expect.eq(narrowed.min, 0, "extra wins over what the name implies")
	expect.eq(narrowed.max, 2 ^ 31 - 1, "and keeps the rest")
	expect.eq(ValueTypes.typeFor("Vector3").name, nil, "a kind's own name needs no alias")
	expect.eq(ValueTypes.typeOf(2).kind, "number")
	expect.eq(ValueTypes.typeOf(Enum.Material.Neon).kind, "EnumItem")
	expect.eq(ValueTypes.typeOf(Enum.Material.Neon).enum, Enum.Material)

	expect.eq(ValueTypes.enumOf({ kind = "EnumItem", enum = "Material" }), Enum.Material)
	expect.eq(ValueTypes.enumOf({ kind = "EnumItem", enum = "DoesNotExist" }), nil)
	expect.eq(ValueTypes.enumOf({ kind = "EnumItem", enum = Enum.Axis }), Enum.Axis)
	expect(#ValueTypes.itemsOf(Enum.Axis) > 0, "itemsOf lists enum items")
	expect.eq(ValueTypes.itemsOf(nil), {})

	expect.eq(ValueTypes.numbers("1, 2; 3"), { 1, 2, 3 })
	expect.eq(ValueTypes.numbers("1, nan"), nil)
	expect.eq(ValueTypes.exactly("1", 1), { 1 })
	expect.eq(ValueTypes.exactly("1.5", 1, { integer = true }), nil)
	expect.eq(ValueTypes.exactly("10", 1, { min = 0, max = 5 }), nil)

	-- Kinds edited with their own controls refuse text; kinds only Roblox reads cannot be edited at all.
	expect.eq(ValueTypes.parse("Arial", { kind = "Font" }), false)
	expect.eq(ValueTypes.parse("x", { kind = "Instance" }), false)
	expect.eq(ValueTypes.parse("x", { kind = "BinaryString" }), false)
	expect.eq(ValueTypes.editable({ kind = "BinaryString" }), false)
	expect.eq(ValueTypes.typed({ kind = "BinaryString" }), false)
	expect(ValueTypes.codec("Vector3") ~= nil)
	expect.eq(ValueTypes.codec("BinaryString"), nil)
	for _, kind in ValueTypes.ATTRIBUTE_KINDS do
		expect(ValueTypes.editable({ kind = kind }), `an attribute's {kind} edits`)
	end

	-- Defaults, including negative max clamping.
	expect.eq(ValueTypes.default({ kind = "boolean" }), false)
	expect.eq(ValueTypes.default({ kind = "string" }), "")
	expect.eq(ValueTypes.default({ kind = "number", min = 5 }), 5, "a number starts within its min bound")
	expect.eq(ValueTypes.default({ kind = "number", max = -5 }), -5, "a number starts within its negative max bound")
	expect.eq(ValueTypes.default({ kind = "number", min = 0.2, max = 1.8, integer = true }), 1)
	expect.eq(ValueTypes.default({ kind = "number", max = -0.2, integer = true }), -1)
	expect.eq(ValueTypes.default({ kind = "number", min = 0.2, max = 0.8, integer = true }), nil)
	expect.eq(ValueTypes.default({ kind = "ProtectedString" }), nil)
	expect.eq(ValueTypes.default({ kind = "Color3" }), Color3.new(1, 1, 1))
	expect.eq(ValueTypes.default({ kind = "Vector2" }), Vector2.zero)
	expect.eq(ValueTypes.default({ kind = "Vector3" }), Vector3.zero)
	expect.eq(ValueTypes.default({ kind = "UDim" }), UDim.new(0, 0))
	expect.eq(ValueTypes.default({ kind = "UDim2" }), UDim2.new(0, 0, 0, 0))
	expect.eq(ValueTypes.default({ kind = "Rect" }), Rect.new(0, 0, 0, 0))
	expect.eq(ValueTypes.default({ kind = "CFrame" }), CFrame.identity)
	expect.eq(ValueTypes.default({ kind = "NumberRange" }), NumberRange.new(0, 1))
	expect.eq(ValueTypes.default({ kind = "ContentId" }), "")
	expect(ValueTypes.default({ kind = "TweenInfo" }) ~= nil)
	expect(ValueTypes.default({ kind = "DateTime" }) ~= nil)
	expect(ValueTypes.default({ kind = "Font" }) ~= nil)
	expect(ValueTypes.default({ kind = "NumberSequence" }) ~= nil)
	expect(ValueTypes.default({ kind = "ColorSequence" }) ~= nil)
	expect(ValueTypes.default({ kind = "BrickColor" }) ~= nil)
	expect(ValueTypes.default({ kind = "Ray" }) ~= nil)
	expect(ValueTypes.default({ kind = "Vector2int16" }) ~= nil)
	expect(ValueTypes.default({ kind = "Vector3int16" }) ~= nil)
	expect(ValueTypes.default({ kind = "Faces" }) ~= nil)
	expect(ValueTypes.default({ kind = "Axes" }) ~= nil)
	expect.eq(ValueTypes.default({ kind = "EnumItem", enum = "Material" }), Enum.Material:GetEnumItems()[1])
end)

test("value types · headless datatype codecs, parts, flags, fonts, and asset URIs round trip", function()
	const cases = {
		{ "Vector2", Vector2.new(1, -2.5), "1, -2.5" },
		{ "Vector3", Vector3.new(1, 2, 3), "1, 2, 3" },
		{ "Vector2int16", Vector2int16.new(4, -5), "4, -5" },
		{ "Vector3int16", Vector3int16.new(1, 2, 3), "1, 2, 3" },
		{ "Color3", Color3.fromRGB(255, 128, 0), "255, 128, 0" },
		{ "BrickColor", BrickColor.new("Bright red"), "Bright red" },
		{ "UDim", UDim.new(0.5, 10), "0.5, 10" },
		{ "UDim2", UDim2.new(0.5, 10, 1, -4), "{0.5, 10}, {1, -4}" },
		{ "Rect", Rect.new(0, 1, 2, 3), "0, 1, 2, 3" },
		{ "NumberRange", NumberRange.new(1, 4), "1, 4" },
		{ "Faces", Faces.new(Enum.NormalId.Top, Enum.NormalId.Front), "Top, Front" },
		{ "Axes", Axes.new(Enum.Axis.X, Enum.Axis.Z), "X, Z" },
		{ "Ray", Ray.new(Vector3.new(0, 1, 0), Vector3.new(0, 0, -5)), "0, 1, 0; 0, 0, -5" },
		{ "Region3int16", Region3int16.new(Vector3int16.new(0, 0, 0), Vector3int16.new(4, 4, 4)), "0, 0, 0; 4, 4, 4" },
		{ "ContentId", "rbxassetid://123", "rbxassetid://123" },
		{ "Content", Compat.Content.fromUri("rbxassetid://123"), "rbxassetid://123" },
	}
	for _, case in cases do
		const kind, value, text = case[1], case[2], case[3]
		const valueType = ValueTypes.typeFor(kind)
		expect.eq(ValueTypes.format(value, valueType), text, `{kind} as text`)
		const ok, parsed = ValueTypes.parse(text, valueType)
		expect(ok, `{kind} parses: {tostring(parsed)}`)
		same(parsed, value, `{kind} round trip`)
	end

	-- Content headless support via Flux.Compat.Content.
	expect.eq(ValueTypes.editable({ kind = "Content" }), true)
	expect.eq(ValueTypes.typed({ kind = "Content" }), true)
	expect.eq(ValueTypes.content(""), Compat.Content.none)
	expect.eq(ValueTypes.default({ kind = "Content" }), Compat.Content.none)
	expect.eq(ValueTypes.format(Compat.Content.none, { kind = "Content" }), "")
	expect.eq(ValueTypes.format({ Object = { ClassName = "Decal" } } :: any, { kind = "Content" }), "Decal (in memory)")
	const okContent, parsedContent = ValueTypes.parse("99", { kind = "Content" })
	expect.eq(okContent, true)
	expect.eq((parsedContent :: any).Uri, "rbxassetid://99")
	same(ValueTypes.content("rbxassetid://99"), parsedContent, "Content URI round trip")

	-- Parts round-trip.
	for _, kind in
		{
			"Vector2",
			"Vector3",
			"Vector2int16",
			"Vector3int16",
			"UDim",
			"UDim2",
			"Rect",
			"Ray",
			"NumberRange",
			"Region3int16",
		}
	do
		const p = ValueTypes.parts(kind)
		expect(p ~= nil, `{kind} has parts`)
		local initial = ValueTypes.default({ kind = kind })
		if initial == nil and kind == "Region3int16" then
			initial = Region3int16.new(Vector3int16.new(0, 0, 0), Vector3int16.new(2, 2, 2))
		end
		const split = p.split(initial)
		expect.eq(#split, p.count)
		same(p.join(split), initial, `{kind} parts round trip`)
	end
	const r3Parts = ValueTypes.parts("Region3")
	expect(r3Parts ~= nil)
	const regionVal = Region3.new(Vector3.new(0, 0, 0), Vector3.new(2, 4, 6))
	expect.eq(ValueTypes.format(regionVal), "0, 0, 0; 2, 4, 6")
	expect.eq(#r3Parts.split(regionVal), 6)
	expect.eq(r3Parts.join({ 0, 0, 0, 2, 4, 6 }).Size, Vector3.new(2, 4, 6))

	-- FlagKind helpers.
	const facesFlags = ValueTypes.flagKind("Faces")
	expect(facesFlags ~= nil)
	const madeFaces = facesFlags.make({ "Top" })
	expect.eq(facesFlags.holds(madeFaces, "Top"), true)
	expect.eq(facesFlags.holds(madeFaces, "Bottom"), false)
	expect.eq(ValueTypes.format(Faces.new()), "None")
	expect.eq(select(2, ValueTypes.parse("none", { kind = "Faces" })), Faces.new())
	expect.eq(ValueTypes.parse("InvalidFace", { kind = "Faces" }), false)
	expect(ValueTypes.flagKind("SecurityCapabilities") ~= nil)

	-- CFrame position and 12-component parsing + optional empty.
	const turned = CFrame.new(1, 2, 3) * CFrame.Angles(0, math.rad(90), 0)
	const frame = ValueTypes.typeFor("CFrame")
	expect.eq(ValueTypes.format(turned, frame), "1, 2, 3")
	local ok, moved = ValueTypes.parse("4, 5, 6", frame, turned)
	expect(ok)
	same(moved.Position, Vector3.new(4, 5, 6), "the new position")
	expect(moved.LookVector:FuzzyEq(turned.LookVector, 1e-4), "and the old rotation")
	ok = ValueTypes.parse("1, 2", frame, turned)
	expect.eq(ok, false, "two numbers aren't a position")
	expect.eq(select(2, ValueTypes.parse("", { kind = "CFrame", optional = true })), nil)
	const ok12, frame12 = ValueTypes.parse("7, 8, 9, 1, 0, 0, 0, 1, 0, 0, 0, 1", frame)
	expect(ok12)
	same(frame12.Position, Vector3.new(7, 8, 9))

	-- Colors, sequences, enums, case-insensitive BrickColor, ContentId, PhysicalProperties, DateTime, TweenInfo, Font.
	expect.eq(ValueTypes.color("#FF8000"), Color3.fromRGB(255, 128, 0))
	expect.eq(ValueTypes.color("bad"), nil)
	same(select(2, ValueTypes.parse("#FF8000", { kind = "Color3" })), Color3.fromRGB(255, 128, 0))
	expect.eq(ValueTypes.parse("300, 0, 0", { kind = "Color3" }), false, "channels stay within 0 to 255")
	same(select(2, ValueTypes.parse("0.5", { kind = "NumberSequence" })), NumberSequence.new(0.5))
	expect.eq(ValueTypes.format(NumberSequence.new(0, 1)), "0 → 1")
	expect.eq(ValueTypes.format(NumberSequence.new(2)), "2")
	expect.eq(ValueTypes.parse("bad", { kind = "NumberSequence" }), false)
	same(select(2, ValueTypes.parse("#00FF00", { kind = "ColorSequence" })), ColorSequence.new(Color3.new(0, 1, 0)))
	expect.eq(ValueTypes.format(ColorSequence.new(Color3.new(1, 0, 0), Color3.new(0, 0, 1))), "#FF0000 → #0000FF")
	expect.eq(ValueTypes.parse("nope", { kind = "ColorSequence" }), false)

	const material = { kind = "EnumItem", enum = "Material" }
	expect.eq(select(2, ValueTypes.parse("neon", material)), Enum.Material.Neon, "by name, any case")
	expect.eq(select(2, ValueTypes.parse(tostring(Enum.Material.Glass.Value), material)), Enum.Material.Glass)
	expect.eq(ValueTypes.parse("Arial", material), false, "not an item of another enum")
	expect.eq(select(2, ValueTypes.parse("21", { kind = "BrickColor" })), BrickColor.new("Bright red"))
	expect.eq(select(2, ValueTypes.parse("bright red", { kind = "BrickColor" })), BrickColor.new("Bright red"))
	expect.eq(select(2, ValueTypes.parse("white", { kind = "BrickColor" })), BrickColor.new("White"))
	expect.eq(ValueTypes.parse("Nope", { kind = "BrickColor" }), false, "a name BrickColor doesn't know")

	expect.eq(ValueTypes.assetUri(""), "")
	expect.eq(ValueTypes.assetUri("12345"), "rbxassetid://12345")
	expect.eq(ValueTypes.assetUri("rbxasset://fonts/a.json"), "rbxasset://fonts/a.json")
	expect.eq(ValueTypes.assetUri("https://www.roblox.com/asset/?id=42"), "rbxassetid://42")
	expect.eq(ValueTypes.assetUri("https://www.roblox.com/library/678/thing"), "rbxassetid://678")
	expect.eq(ValueTypes.assetUri("rbx://"), nil, "empty rbx:// scheme rejected")
	expect.eq(ValueTypes.assetUri("rbxassetid://"), nil, "empty rbxassetid:// scheme rejected")
	expect.eq(ValueTypes.assetUri("not an asset"), nil)
	expect.eq(select(2, ValueTypes.parse("12345", { kind = "ContentId" })), "rbxassetid://12345", "an id")
	expect.eq(ValueTypes.parse("rbx://", { kind = "ContentId" }), false)
	expect.eq(ValueTypes.parse("not an asset", { kind = "ContentId" }), false)

	expect.eq(ValueTypes.format(NumberRange.new(3)), "3")
	expect.eq(select(2, ValueTypes.parse("5", { kind = "NumberRange" })), NumberRange.new(5, 5))
	expect.eq(select(2, ValueTypes.parse("9, 2", { kind = "NumberRange" })), NumberRange.new(2, 9))
	expect.eq(ValueTypes.parse("1, 2, 3", { kind = "NumberRange" }), false)

	expect.eq(select(2, ValueTypes.parse("", { kind = "PhysicalProperties", optional = true })), nil, "default physics")
	const physics = select(2, ValueTypes.parse("1, 0.3, 0.5", { kind = "PhysicalProperties" }))
	expect.eq(typeof(physics), "PhysicalProperties")
	expect.near(physics.Friction, 0.3, 1e-4)
	expect(string.find(ValueTypes.format(physics), "1, 0.3, 0.5", 1, true) ~= nil)
	const physics5 = select(2, ValueTypes.parse("1, 0.3, 0.5, 1, 2", { kind = "PhysicalProperties" }))
	expect.eq(typeof(physics5), "PhysicalProperties")
	expect.eq(ValueTypes.parse("1, 2", { kind = "PhysicalProperties" }), false)
	expect.eq(ValueTypes.physicsStart(physics), physics)
	expect.eq(typeof(ValueTypes.physicsStart(nil)), "PhysicalProperties")

	const date = select(2, ValueTypes.parse("2026-09-25 14:30:00", { kind = "DateTime" }))
	expect.eq(date:ToIsoDate(), "2026-09-25T14:30:00Z", "a date and time, in UTC")
	const multiSpaceDate = select(2, ValueTypes.parse("2025-01-02   12:30:00", { kind = "DateTime" }))
	expect.eq(multiSpaceDate:ToIsoDate(), "2025-01-02T12:30:00Z", "multi-space separator normalizes to T")
	expect.eq(select(1, ValueTypes.parse("2026-09-25", { kind = "DateTime" })), true)
	expect.eq(select(1, ValueTypes.parse("now", { kind = "DateTime" })), true)
	expect.eq(ValueTypes.parse("not-a-date", { kind = "DateTime" }), false)
	expect(string.find(ValueTypes.format(date), "2026-09-25", 1, true) ~= nil)

	const region = select(2, ValueTypes.parse("4, 4, 4; 0, 0, 0", { kind = "Region3" }))
	same(region.Size, Vector3.new(4, 4, 4), "a region's ends in either order")

	expect.eq(ValueTypes.format(TweenInfo.new(1, Enum.EasingStyle.Quad), { kind = "TweenInfo" }), "1 s, Quad, Out")
	expect.eq(
		ValueTypes.format(TweenInfo.new(2, Enum.EasingStyle.Linear, Enum.EasingDirection.In, -1, true, 0.5)),
		"2 s, Linear, In, repeats forever, reverses, after 0.5 s"
	)
	expect.eq(
		ValueTypes.format(TweenInfo.new(1, Enum.EasingStyle.Linear, Enum.EasingDirection.Out, 3)),
		"1 s, Linear, Out, repeats 3"
	)
	expect.eq(ValueTypes.parse("1", { kind = "TweenInfo" }), false, "a TweenInfo is edited in its popover")

	const boldFont = Font.new("rbxasset://fonts/families/GothamSSm.json", Enum.FontWeight.Bold, Enum.FontStyle.Italic)
	expect.eq(ValueTypes.fontName(boldFont), "GothamSSm, Bold Italic")
	expect.eq(ValueTypes.fontOf(boldFont), boldFont)
	expect.eq(typeof(ValueTypes.fontOf("not a font")), "Font")
	expect.eq(ValueTypes.format(boldFont), "GothamSSm, Bold Italic")

	-- ValueTypes.format prioritizes `valueType.kind` and gracefully falls back on mismatch.
	const fakeInst = { Name = "CustomInst" }
	expect(string.find(
		ValueTypes.format(fakeInst, nil, function()
			return "Path.CustomInst"
		end),
		"^table"
	) ~= nil)
	expect.eq(
		ValueTypes.format(fakeInst, { kind = "Instance" }, function(x: any)
			return "Path." .. x.Name
		end),
		"Path.CustomInst",
		"format honors Instance valueType with describe"
	)
	expect.eq(ValueTypes.format("12345", { kind = "ContentId" }), "12345")
	expect.eq(ValueTypes.format("123", { kind = "number" }), "123", "mismatched value falls back cleanly")

	const instCodec = ValueTypes.codec("Instance") :: any
	expect.eq(
		instCodec.format(fakeInst, function(x: any)
			return x.Name
		end),
		"CustomInst"
	)
	expect.eq(instCodec.format(fakeInst), "CustomInst")
	const brokenInst = setmetatable({}, {
		__index = function()
			error("boom")
		end,
	})
	expect.eq(instCodec.format(brokenInst), "?")
	const cidCodec = ValueTypes.codec("ContentId") :: any
	expect.eq(cidCodec.format("rbxassetid://1"), "rbxassetid://1")
end)

ctest(
	"value types · engine datatypes Content, Path2DControlPoint, BrickColor case-insensitivity, and attributes",
	function()
		const content = select(2, ValueTypes.parse("99", { kind = "Content" }))
		expect.eq(typeof(content), "Content")
		expect.eq(content.Uri, "rbxassetid://99")
		expect.eq(ValueTypes.format(content, { kind = "Content" }), "rbxassetid://99")
		expect.eq(ValueTypes.content(""), Content.none)
		expect.eq(ValueTypes.default({ kind = "Content" }), Content.none)
		expect(ValueTypes.equal(ValueTypes.content("rbxassetid://99"), content))

		const pt = Path2DControlPoint.new(UDim2.fromScale(0.5, 0.25))
		const ptParts = ValueTypes.parts("Path2DControlPoint")
		expect(ptParts ~= nil)
		expect.eq(#ptParts.split(pt), 12)
		expect.eq(ptParts.join(ptParts.split(pt)).Position, pt.Position)

		const capsFlags = ValueTypes.flagKind("SecurityCapabilities")
		expect(capsFlags ~= nil)
		expect(#capsFlags.names() > 0)
		const emptyCaps = SecurityCapabilities.new()
		expect.eq(capsFlags.holds(emptyCaps, "RunClientScript"), false)
		expect.eq(capsFlags.holds(emptyCaps, "NotACapability"), false)

		-- In Roblox engine, BrickColor.new("bright red") normally returns Medium stone grey; parser must find Bright red.
		const okBright, parsedBright = ValueTypes.parse("bright red", { kind = "BrickColor" })
		expect.eq(okBright, true)
		expect.eq((parsedBright :: BrickColor).Name, "Bright red")

		-- SecurityCapabilities codec equal, format, and parse round-trip.
		const capsA = SecurityCapabilities.new(Enum.SecurityCapability.Plugin)
		const capsB = SecurityCapabilities.new(Enum.SecurityCapability.Plugin)
		expect(ValueTypes.equal(capsA, capsB), "equal SecurityCapabilities")
		expect(not ValueTypes.equal(capsA, SecurityCapabilities.new()), "different SecurityCapabilities")
		const capsText = ValueTypes.format(capsA, { kind = "SecurityCapabilities" })
		const okCaps, parsedCaps = ValueTypes.parse(capsText, { kind = "SecurityCapabilities" })
		expect.eq(okCaps, true)
		expect(ValueTypes.equal(parsedCaps, capsA), "SecurityCapabilities round trip")

		-- 32-bit float range guard prevents Vector3(inf, 0, 0) in Roblox.
		expect.eq(ValueTypes.parse("1e39, 0, 0", { kind = "Vector3" }), false)
		expect.eq(ValueTypes.parse("1e39", ValueTypes.typeFor("float")), false)

		for _, kind in ValueTypes.ATTRIBUTE_KINDS do
			const start =
				ValueTypes.default(if kind == "EnumItem" then { kind = kind, enum = "Material" } else { kind = kind })
			expect(start ~= nil, `a new {kind} attribute starts from a value`)
			const holder = Instance.new("Folder")
			expect(pcall(holder.SetAttribute, holder, "Spec", start), `an attribute takes a {kind}`)
			holder:Destroy()
		end
	end
)

test(
	"value types · ValueTypes.CFrame.lookAt honors preferredUp, guards ±Y collinearity, zero-length, and NaN",
	function()
		const CF = ValueTypes.CFrame
		const origin = Vector3.new(3, 4, 5)

		-- +Y and -Y look vectors fall back to up = Vector3.zAxis when no preferredUp is given.
		const upLook = CF.lookAt(origin, Vector3.new(0, 10, 0))
		expect(upLook ~= nil, "+Y look vector succeeds")
		expect(CF.isFinite(upLook), "+Y CFrame has no NaN components")
		expect(upLook.Position:FuzzyEq(origin, 1e-5))
		expect(upLook.LookVector:FuzzyEq(Vector3.yAxis, 1e-5), "+Y LookVector preserved")
		expect(upLook.UpVector:FuzzyEq(Vector3.zAxis, 1e-5), "+Y falls back to UpVector = +Z")
		expect(upLook.RightVector:FuzzyEq(Vector3.xAxis, 1e-5))

		-- Caller preferredUp is consulted BEFORE ±Y collinearity fallback.
		const preferredVertical = CF.lookAt(origin, Vector3.yAxis, Vector3.xAxis)
		expect(preferredVertical ~= nil and CF.isFinite(preferredVertical))
		expect(preferredVertical.LookVector:FuzzyEq(Vector3.yAxis, 1e-5))
		expect(preferredVertical.UpVector:FuzzyEq(Vector3.xAxis, 1e-5), "preferredUp = +X honored along +Y look")

		const downLook = CF.lookAt(origin, -Vector3.yAxis)
		expect(downLook ~= nil, "-Y look vector succeeds")
		expect(CF.isFinite(downLook), "-Y CFrame has no NaN components")
		expect(downLook.LookVector:FuzzyEq(-Vector3.yAxis, 1e-5), "-Y LookVector preserved")
		expect(downLook.UpVector:FuzzyEq(Vector3.zAxis, 1e-5), "-Y falls back to UpVector = +Z")
		expect(downLook.RightVector:FuzzyEq(-Vector3.xAxis, 1e-5))

		-- Editing Look/Right/Up/Orientation on an existing CFrame handles vertical ±Y and +Z transitions cleanly.
		const base = CFrame.new(1, 2, 3)
		const vertical = CF.withLook(base, Vector3.yAxis)
		expect(vertical ~= nil and CF.isFinite(vertical))
		const forwardAgain = CF.withLook(vertical, Vector3.zAxis)
		expect(forwardAgain ~= nil and CF.isFinite(forwardAgain), "recovering from UpVector = +Z")
		expect(forwardAgain.LookVector:FuzzyEq(Vector3.zAxis, 1e-5))

		const rightEdited = CF.withRight(base, Vector3.yAxis)
		expect(rightEdited ~= nil and CF.isFinite(rightEdited))
		const upEdited = CF.withUp(base, Vector3.xAxis)
		expect(upEdited ~= nil and CF.isFinite(upEdited))
		const oriented = CF.withOrientation(base, Vector3.new(0, 90, 0))
		expect(oriented ~= nil and CF.isFinite(oriented))

		-- Zero-length and near-zero (< 1e-6) vectors are rejected.
		expect.eq(CF.lookAt(origin, Vector3.zero), nil, "zero look vector rejected")
		expect.eq(CF.lookAt(origin, Vector3.new(0, 1e-7, 0)), nil, "sub-epsilon look vector rejected")
		expect.eq(CF.withLook(base, Vector3.zero), nil)
		expect.eq(CF.withRight(base, Vector3.zero), nil)
		expect.eq(CF.withUp(base, Vector3.zero), nil)

		-- NaN and ±inf inputs are rejected across lookAt, Euler orientation, position, and text parsing.
		const nan = 0 / 0
		expect.eq(CF.lookAt(origin, Vector3.new(nan, 0, -1)), nil, "NaN look vector rejected")
		expect.eq(CF.lookAt(Vector3.new(nan, 0, 0), Vector3.zAxis), nil, "NaN origin rejected")
		expect.eq(CF.lookAt(origin, Vector3.new(math.huge, 0, 0)), nil, "infinite look vector rejected")
		expect.eq(CF.withOrientation(base, Vector3.new(nan, 0, 0)), nil, "NaN Euler angles rejected")
		expect.eq(CF.withPosition(base, Vector3.new(0, nan, 0)), nil, "NaN position rejected")

		const frameType = ValueTypes.typeFor("CFrame")
		expect.eq(ValueTypes.parse("nan, 0, 0", frameType, base), false, "NaN CFrame text rejected")
		expect.eq(
			ValueTypes.parse("0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0", frameType, base),
			false,
			"singular zero 12-component matrix rejected"
		)
		expect.eq(
			ValueTypes.parse("0, 0, 0, 1, 1, 0, 0, 0, 0, 0, 0, 1", frameType, base),
			false,
			"parallel Right/Up 12-component matrix rejected"
		)
	end
)

test(
	"value types · unavailable datatypes, pcall safety, float32 bounds, DateTime casing, and codec equality",
	function()
		-- Datatypes absent outside Roblox (Path2DControlPoint, SecurityCapabilities natively in sert; Content uses Flux.Compat.Content).
		for _, absent in { "Path2DControlPoint", "SecurityCapabilities" } do
			const vt = ValueTypes.typeFor(absent)
			expect.eq(ValueTypes.editable(vt), false, `{absent} is not editable outside Roblox`)
			expect.eq(ValueTypes.typed(vt), false, `{absent} is not typed outside Roblox`)
			const ok, reason = ValueTypes.parse("1", vt)
			expect.eq(ok, false)
			expect.eq(reason, "Datatype unavailable outside Roblox", `{absent} parse reports unavailable`)
			expect.eq(ValueTypes.default(vt), nil, `{absent} default is nil when unavailable`)
		end

		-- All Roblox datatypes (both 12 Flux.Compat types and 13 Roblox-only types) behave identically when unavailable.
		const vtSeam = Helpers.Testing.seam("ValueTypes")
		const robloxDatatypes = {
			"Axes",
			"BrickColor",
			"CFrame",
			"Color3",
			"ColorSequence",
			"Content",
			"DateTime",
			"EnumItem",
			"Faces",
			"Font",
			"NumberRange",
			"NumberSequence",
			"Path2DControlPoint",
			"PhysicalProperties",
			"Ray",
			"Rect",
			"Region3",
			"Region3int16",
			"SecurityCapabilities",
			"TweenInfo",
			"UDim",
			"UDim2",
			"Vector2",
			"Vector2int16",
			"Vector3",
			"Vector3int16",
		}
		for _, kind in robloxDatatypes do
			vtSeam.setAvailable(kind, false)
			const vt = ValueTypes.typeFor(kind)
			expect.eq(ValueTypes.editable(vt), false, `{kind} editable=false when nil`)
			expect.eq(ValueTypes.typed(vt), false, `{kind} typed=false when nil`)
			const ok, msg = ValueTypes.parse("anything", vt)
			expect.eq(ok, false)
			expect.eq(msg, "Datatype unavailable outside Roblox", `{kind} parse reason when nil`)
			expect.eq(ValueTypes.default(vt), nil, `{kind} default=nil when nil`)
		end
		Helpers.Testing.reset()
		expect.eq(ValueTypes.editable({ kind = "Vector3int16" }), true, "Testing.reset restores availability")
		expect.eq(ValueTypes.editable({ kind = "Vector3" }), true, "Testing.reset restores Vector3 availability")

		-- Fallback format (L87) and parse (L100) wrap codec calls in pcall.
		const throwingVector = setmetatable({}, {
			__type = "Vector3",
			__index = function()
				error("broken getter")
			end,
		})
		const formattedBad = ValueTypes.format(throwingVector)
		expect.eq(type(formattedBad), "string", "throwing tag-dispatched format falls back cleanly")

		const okBadText, errBadText = ValueTypes.parse(nil :: any, { kind = "Vector3" })
		expect.eq(okBadText, false, "parse catches malformed input errors cleanly")
		expect.eq(type(errBadText), "string")

		-- 32-bit float range validation across float, vectors, UDim, UDim2, Rect, Ray, Region3, CFrame, NumberRange, NumberSequence.
		const floatType = ValueTypes.typeFor("float")
		const doubleType = ValueTypes.typeFor("double")
		expect.eq(select(1, ValueTypes.parse("3.4028234663852886e38", floatType)), true)
		expect.eq(ValueTypes.parse("1e39", floatType), false, "float rejects > FLT_MAX")
		expect.eq(ValueTypes.parse("-1e39", floatType), false, "float rejects < -FLT_MAX")
		expect.eq(select(1, ValueTypes.parse("1e39", doubleType)), true, "double still accepts 1e39")

		const overflowCases = {
			{ { kind = "Vector2" }, "1e39, 0" },
			{ { kind = "Vector3" }, "1e39, 0, 0" },
			{ { kind = "CFrame" }, "1e39, 0, 0" },
			{ { kind = "UDim" }, "1e39, 0" },
			{ { kind = "UDim2" }, "{1e39, 0}, {0, 0}" },
			{ { kind = "Rect" }, "0, 0, 1e39, 0" },
			{ { kind = "Ray" }, "1e39, 0, 0; 0, 0, -1" },
			{ { kind = "Region3" }, "0, 0, 0; 1e39, 0, 0" },
			{ { kind = "NumberRange" }, "0, 1e39" },
			{ { kind = "NumberSequence" }, "1e39" },
			{ { kind = "PhysicalProperties" }, "1e39, 0.5, 0.5" },
		}
		for _, pair in overflowCases do
			const okOver = ValueTypes.parse(pair[2], pair[1])
			expect.eq(okOver, false, `{pair[1].kind} rejects 32-bit float overflow`)
		end
		expect.eq(select(1, ValueTypes.parse("3.4028234663852886e38, 0, 0", { kind = "Vector3" })), true)

		-- Case-insensitive 't'/'z' in ISO-8601 DateTime.parse.
		for _, text in { "2026-09-25t14:30:00z", "2026-09-25T14:30:00z", "2026-09-25t14:30:00", "2026-09-25 14:30:00z" } do
			const okDate, dt = ValueTypes.parse(text, { kind = "DateTime" })
			expect.eq(okDate, true, `DateTime accepts {text}`)
			expect.eq(dt:ToIsoDate(), "2026-09-25T14:30:00Z", `DateTime normalizes {text}`)
		end

		-- codec.equal for Flags, BrickColor, PhysicalProperties, DateTime, TweenInfo, NumberSequence, ColorSequence, Font.
		same(
			Faces.new(Enum.NormalId.Top, Enum.NormalId.Back),
			Faces.new(Enum.NormalId.Back, Enum.NormalId.Top),
			"Faces"
		)
		expect(not ValueTypes.equal(Faces.new(Enum.NormalId.Top), Faces.new(Enum.NormalId.Bottom)))
		same(Axes.new(Enum.Axis.X, Enum.Axis.Z), Axes.new(Enum.Axis.Z, Enum.Axis.X), "Axes")
		expect(not ValueTypes.equal(Axes.new(Enum.Axis.X), Axes.new(Enum.Axis.Y)))
		same(BrickColor.new("Bright red"), BrickColor.new(21), "BrickColor")
		expect(not ValueTypes.equal(BrickColor.new("Bright red"), BrickColor.new("White")))
		same(PhysicalProperties.new(1, 0.3, 0.5), PhysicalProperties.new(1, 0.3, 0.5), "PhysicalProperties")
		expect(not ValueTypes.equal(PhysicalProperties.new(1, 0.3, 0.5), PhysicalProperties.new(2, 0.3, 0.5)))
		same(DateTime.fromIsoDate("2026-09-25T14:30:00Z"), DateTime.fromIsoDate("2026-09-25T14:30:00Z"), "DateTime")
		expect(
			not ValueTypes.equal(
				DateTime.fromIsoDate("2026-09-25T14:30:00Z"),
				DateTime.fromIsoDate("2026-09-26T14:30:00Z")
			)
		)
		same(TweenInfo.new(1, Enum.EasingStyle.Quad), TweenInfo.new(1, Enum.EasingStyle.Quad), "TweenInfo")
		expect(not ValueTypes.equal(TweenInfo.new(1, Enum.EasingStyle.Quad), TweenInfo.new(2, Enum.EasingStyle.Quad)))
		same(NumberSequence.new(0, 1), NumberSequence.new(0, 1), "NumberSequence")
		expect(not ValueTypes.equal(NumberSequence.new(0, 1), NumberSequence.new(0)))
		same(ColorSequence.new(Color3.new(1, 0, 0)), ColorSequence.new(Color3.new(1, 0, 0)), "ColorSequence")
		expect(not ValueTypes.equal(ColorSequence.new(Color3.new(1, 0, 0)), ColorSequence.new(Color3.new(0, 1, 0))))
		same(Font.fromEnum(Enum.Font.SourceSans), Font.fromEnum(Enum.Font.SourceSans), "Font")
		expect(not ValueTypes.equal(Font.fromEnum(Enum.Font.SourceSans), Font.fromEnum(Enum.Font.Gotham)))
	end
)

test(
	"value types · Faces/Axes unknown enum names, Color3 NaN/Inf formatting, and UDim/UDim2 int32 offset bounds",
	function()
		-- Faces.make and Axes.make skip unknown enum names without inserting nil or throwing.
		const facesFlags = ValueTypes.flagKind("Faces")
		expect(facesFlags ~= nil)
		const madeFaces = facesFlags.make({ "Top", "NotAFace", "Front" })
		expect.eq(facesFlags.holds(madeFaces, "Top"), true)
		expect.eq(facesFlags.holds(madeFaces, "Front"), true)
		expect.eq(facesFlags.holds(madeFaces, "Bottom"), false)
		expect.eq(ValueTypes.format(facesFlags.make({ "NotAFace", "AlsoBogus" }), { kind = "Faces" }), "None")

		const axesFlags = ValueTypes.flagKind("Axes")
		expect(axesFlags ~= nil)
		const madeAxes = axesFlags.make({ "X", "NotAnAxis", "Z" })
		expect.eq(axesFlags.holds(madeAxes, "X"), true)
		expect.eq(axesFlags.holds(madeAxes, "Z"), true)
		expect.eq(axesFlags.holds(madeAxes, "Y"), false)
		expect.eq(ValueTypes.format(axesFlags.make({ "NotAnAxis" }), { kind = "Axes" }), "None")

		-- Color3 formatting clamps NaN / +inf / -inf cleanly instead of producing "nan" or "inf".
		const weirdColor = Color3.new(0 / 0, math.huge, -math.huge)
		expect.eq(ValueTypes.format(weirdColor, { kind = "Color3" }), "0, 255, 0")
		expect.eq(ValueTypes.format(Color3.new(-0, 1e308, -1e308), { kind = "Color3" }), "0, 255, 0")

		-- UDim and UDim2 enforce signed int32 bounds ([-2147483648, 2147483647]) on Offset while keeping float32 bounds on Scale.
		const minOffset = -2147483648
		const maxOffset = 2147483647
		const okMax, udimMax = ValueTypes.parse(`0.5, {maxOffset}`, { kind = "UDim" })
		expect.eq(okMax, true, "UDim accepts +2147483647 offset")
		expect.eq((udimMax :: UDim).Offset, maxOffset)
		const okMin, udimMin = ValueTypes.parse(`-0.25, {minOffset}`, { kind = "UDim" })
		expect.eq(okMin, true, "UDim accepts -2147483648 offset")
		expect.eq((udimMin :: UDim).Offset, minOffset)
		expect.eq(ValueTypes.parse(`0.5, {maxOffset + 1}`, { kind = "UDim" }), false, "UDim rejects +2147483648 offset")
		expect.eq(ValueTypes.parse(`0.5, {minOffset - 1}`, { kind = "UDim" }), false, "UDim rejects -2147483649 offset")
		expect.eq(ValueTypes.parse("0.5, 1e20", { kind = "UDim" }), false, "UDim rejects 1e20 offset")
		expect.eq(ValueTypes.parse("1e39, 0", { kind = "UDim" }), false, "UDim still rejects float32 overflow on Scale")

		const okU2, udim2Edge = ValueTypes.parse(`\{0.5, {minOffset}}, \{1, {maxOffset}}`, { kind = "UDim2" })
		expect.eq(okU2, true, "UDim2 accepts [-2147483648, +2147483647] offsets")
		expect.eq((udim2Edge :: UDim2).X.Offset, minOffset)
		expect.eq((udim2Edge :: UDim2).Y.Offset, maxOffset)
		expect.eq(
			ValueTypes.parse(`\{0.5, {maxOffset + 1}}, \{0, 0}`, { kind = "UDim2" }),
			false,
			"UDim2 rejects X.Offset > 2147483647"
		)
		expect.eq(
			ValueTypes.parse(`\{0.5, 0}, \{0, {minOffset - 1}}`, { kind = "UDim2" }),
			false,
			"UDim2 rejects Y.Offset < -2147483648"
		)
		expect.eq(
			ValueTypes.parse("{1e39, 0}, {0, 0}", { kind = "UDim2" }),
			false,
			"UDim2 still rejects float32 overflow on Scale"
		)

		-- parts.join clamps out-of-range offsets into signed int32 range safely.
		const udimParts = ValueTypes.parts("UDim")
		expect(udimParts ~= nil)
		expect.eq((udimParts.join({ 0.5, 1e20 }) :: UDim).Offset, maxOffset)
		expect.eq((udimParts.join({ 0.5, -1e20 }) :: UDim).Offset, minOffset)
		const udim2Parts = ValueTypes.parts("UDim2")
		expect(udim2Parts ~= nil)
		const joinedU2 = udim2Parts.join({ 0, 1e20, 1, -1e20 }) :: UDim2
		expect.eq(joinedU2.X.Offset, maxOffset)
		expect.eq(joinedU2.Y.Offset, minOffset)
	end
)

test("value types · boolean and Instance format reject mismatched runtime types for clean fallback", function()
	const boolType = ValueTypes.typeFor("bool")
	expect.eq(ValueTypes.format(true, boolType), "true")
	expect.eq(ValueTypes.format(false, boolType), "false")
	expect.eq(ValueTypes.format(42, boolType), "42", "number under boolean schema falls back to number codec")
	expect.eq(ValueTypes.format("hello", boolType), "hello", "string under boolean schema falls back to string codec")

	const instType = ValueTypes.typeFor("Instance")
	const mockDescribe = function(value: any): string
		return `Inst:{value.Name}`
	end
	expect.eq(ValueTypes.format(42, instType), "42", "number under Instance schema falls back to number codec")
	expect.eq(
		ValueTypes.format(true, instType, mockDescribe),
		"true",
		"boolean under Instance schema falls back instead of calling describe or returning '?'"
	)
	expect.eq(
		ValueTypes.format({ Name = "MockPart" }, instType),
		"MockPart",
		"table mock still formats via Instance codec"
	)
	expect.eq(
		ValueTypes.format({ Name = "MockPart" }, instType, mockDescribe),
		"Inst:MockPart",
		"table mock still uses describe callback"
	)
	const lockedMock = setmetatable({}, {
		__index = function()
			error("lacking capability")
		end,
	})
	expect.eq(ValueTypes.format(lockedMock, instType), "?", "locked Instance/table fallback still returns '?'")
end)

test("value types · PhysicalProperties AcousticAbsorption, EnumItem unavailability, and frozen FACES/AXES", function()
	-- FACES and AXES name tables are frozen.
	const facesFlags = ValueTypes.flagKind("Faces")
	const axesFlags = ValueTypes.flagKind("Axes")
	expect(facesFlags ~= nil and table.isfrozen(facesFlags.names()), "Faces.names() is frozen")
	expect(axesFlags ~= nil and table.isfrozen(axesFlags.names()), "Axes.names() is frozen")

	-- PhysicalProperties 6-component parse, format, and AcousticAbsorption equality.
	const physType = { kind = "PhysicalProperties" }
	const ok6, parsed6 = ValueTypes.parse("1, 0.3, 0.5, 1, 2, 0.75", physType)
	expect.eq(ok6, true, "PhysicalProperties accepts 6 finite numbers")
	expect.eq(typeof(parsed6), "PhysicalProperties")
	expect.eq(ValueTypes.parse("1, 0.3, 0.5, 1", physType), false, "4 numbers rejected")
	expect.eq(ValueTypes.parse("1, 0.3, 0.5, 1, 2, 0.5, 1", physType), false, "7 numbers rejected")
	expect.eq(ValueTypes.parse("1, 0.3, 0.5, 1, 2, 1e39", physType), false, "6th float32 overflow rejected")

	const function mockPhys(absorption: any)
		return setmetatable({
			Density = 1,
			Friction = 0.3,
			Elasticity = 0.5,
			FrictionWeight = 1,
			ElasticityWeight = 2,
			AcousticAbsorption = absorption,
		}, { __type = "PhysicalProperties" })
	end
	const legacyNoAbsorption = setmetatable({
		Density = 1,
		Friction = 0.3,
		Elasticity = 0.5,
		FrictionWeight = 1,
		ElasticityWeight = 2,
	}, {
		__type = "PhysicalProperties",
		__index = function(_self, key: string)
			if key == "AcousticAbsorption" then
				error("unknown property")
			end
			return nil
		end,
	})

	expect.eq(
		ValueTypes.format(mockPhys(0.75), physType),
		"1, 0.3, 0.5, 1, 2, 0.75",
		"non-zero AcousticAbsorption included in format"
	)
	expect.eq(
		ValueTypes.format(mockPhys(0), physType),
		"1, 0.3, 0.5, 1, 2",
		"zero AcousticAbsorption preserves legacy 5-number format"
	)
	expect.eq(
		ValueTypes.format(legacyNoAbsorption, physType),
		"1, 0.3, 0.5, 1, 2",
		"absent/throwing AcousticAbsorption preserves legacy 5-number format"
	)

	expect.eq(ValueTypes.equal(mockPhys(0.75), mockPhys(0.75)), true, "matching AcousticAbsorption compares equal")
	expect.eq(ValueTypes.equal(mockPhys(0.75), mockPhys(0.25)), false, "differing AcousticAbsorption compares unequal")
	expect.eq(
		ValueTypes.equal(mockPhys(0.75), mockPhys(0)),
		false,
		"non-zero vs zero AcousticAbsorption compares unequal"
	)
	expect.eq(
		ValueTypes.equal(mockPhys(0.75), legacyNoAbsorption),
		false,
		"non-zero vs absent AcousticAbsorption compares unequal"
	)
	expect.eq(
		ValueTypes.equal(mockPhys(0), legacyNoAbsorption),
		true,
		"zero vs absent AcousticAbsorption compares equal"
	)
	expect.eq(
		ValueTypes.equal(legacyNoAbsorption, legacyNoAbsorption),
		true,
		"two mocks without AcousticAbsorption compare equal"
	)
	expect.eq(ValueTypes.equal(mockPhys(0 / 0), mockPhys(0 / 0)), true, "NaN AcousticAbsorption compares equal")

	-- EnumItem availability guard when Enum is unavailable.
	const vtSeam = Helpers.Testing.seam("ValueTypes")
	vtSeam.setAvailable("EnumItem", false)
	const enumType = { kind = "EnumItem", enum = "Material" }
	expect.eq(ValueTypes.editable(enumType), false, "EnumItem is not editable when Enum is unavailable")
	expect.eq(ValueTypes.typed(enumType), false, "EnumItem is not typed when Enum is unavailable")
	const okEnum, reasonEnum = ValueTypes.parse("Neon", enumType)
	expect.eq(okEnum, false)
	expect.eq(reasonEnum, "Datatype unavailable outside Roblox")
	expect.eq(ValueTypes.default(enumType), nil, "EnumItem default is nil when Enum is unavailable")
	Helpers.Testing.reset()
	expect.eq(ValueTypes.editable(enumType), true, "Testing.reset restores EnumItem availability")
	expect.eq(
		ValueTypes.assetUri("https://create.roblox.com/store/asset/123456789?foo=bar"),
		"rbxassetid://123456789",
		"assetUri parses URLs with query string directly after numeric ID"
	)

	expect.eq(ValueTypes.number(42), "42", "ValueTypes.number formats valid number")
	const okNumErr, numErr = pcall(ValueTypes.number :: any, "bad")
	expect.eq(okNumErr, false, "ValueTypes.number errors on non-number")
	expect(
		string.find(tostring(numErr), "[FluxInspect] ValueTypes: Expected a number", 1, true) ~= nil,
		"ValueTypes.number error includes [FluxInspect] ValueTypes prefix"
	)

	-- O(N) ASCII whitespace trim handles huge padded/whitespace-only inputs cleanly without quadratic backtracking.
	const bigAsset = string.rep(" ", 25000) .. "123456" .. string.rep(" \t\r\n\v\f", 5000)
	expect.eq(ValueTypes.assetUri(bigAsset), "rbxassetid://123456", "assetUri trims large padded strings in O(N)")
	expect.eq(ValueTypes.assetUri(string.rep(" \t\r\n\v\f", 5000)), "", "assetUri returns empty for large blank input")
	const bigColor = string.rep(" ", 25000) .. "#112233" .. string.rep(" ", 25000)
	const parsedBigColor = ValueTypes.color(bigColor)
	expect(parsedBigColor ~= nil, "color trims large padded hex strings in O(N)")
	if parsedBigColor ~= nil then
		expect.eq(math.round(parsedBigColor.R * 255), 0x11)
		expect.eq(math.round(parsedBigColor.G * 255), 0x22)
		expect.eq(math.round(parsedBigColor.B * 255), 0x33)
	end
	const okBigBool, bigBool =
		ValueTypes.parse(string.rep(" ", 20000) .. "true" .. string.rep(" \t", 10000), ValueTypes.typeFor("bool"))
	expect.eq(okBigBool, true)
	expect.eq(bigBool, true)
end)

test(
	"value types · fontName O(N) scan, Content Opaque equality, int64 bounds, NaN/float defaults, and string format guard",
	function()
		-- fontName O(N) suffix scan (no quadratic ReDoS on long non-matching strings) + edge stems.
		const longNonMatching = string.rep("a", 20000)
		const start = os.clock()
		const longResult = ValueTypes.fontName({ Family = longNonMatching } :: any)
		const elapsedMs = (os.clock() - start) * 1000
		expect.eq(longResult, longNonMatching, "non-.json family passes through unchanged")
		expect(elapsedMs < 50, `fontName completed in O(N) ({elapsedMs}ms < 50ms)`)
		expect.eq(
			ValueTypes.fontName({ Family = "rbxasset://fonts/families/SourceSansPro.json" } :: any),
			"SourceSansPro"
		)
		expect.eq(ValueTypes.fontName({ Family = "CustomFont.json" } :: any), "CustomFont")
		expect.eq(ValueTypes.fontName({ Family = ".json" } :: any), ".json", "empty stem falls back to full family")
		expect.eq(
			ValueTypes.fontName({ Family = "rbxasset://fonts/.json" } :: any),
			"rbxasset://fonts/.json",
			"empty stem after slash falls back to full family"
		)

		-- Content Opaque equality returns false for distinct opaque references and checks SourceType.
		const opaqueEnum: any = if (Enum :: any) ~= nil and (Enum :: any).ContentSourceType ~= nil
			then (Enum :: any).ContentSourceType.Opaque
			else { Name = "Opaque", Value = 3 }
		const noneEnum: any = if (Enum :: any) ~= nil and (Enum :: any).ContentSourceType ~= nil
			then (Enum :: any).ContentSourceType.None
			else { Name = "None", Value = 0 }
		const uriEnum: any = if (Enum :: any) ~= nil and (Enum :: any).ContentSourceType ~= nil
			then (Enum :: any).ContentSourceType.Uri
			else { Name = "Uri", Value = 1 }
		const opaqueA = setmetatable({ SourceType = opaqueEnum, Uri = nil, Object = nil }, { __type = "Content" })
		const opaqueB = setmetatable({ SourceType = opaqueEnum, Uri = nil, Object = nil }, { __type = "Content" })
		const noneContent = setmetatable({ SourceType = noneEnum, Uri = nil, Object = nil }, { __type = "Content" })
		const uriContent = setmetatable({ SourceType = uriEnum, Uri = nil, Object = nil }, { __type = "Content" })
		expect.eq(ValueTypes.equal(opaqueA, opaqueA), true, "identical Opaque Content reference equals itself")
		expect.eq(ValueTypes.equal(opaqueA, opaqueB), false, "distinct Opaque Content references are not equal")
		expect.eq(ValueTypes.equal(noneContent, uriContent), false, "mismatched SourceType compares unequal")

		-- Int64 ±2^53 exact bound formatting in number.parse and Codecs.exactly while keeping format(1e15) == "1e+15".
		const int64Type = ValueTypes.typeFor("int64")
		expect.eq(ValueTypes.format(1e15), "1e+15", "ValueTypes.format(1e15) preserves scientific format")
		const okHigh, errHigh = ValueTypes.parse("9007199254740994", int64Type)
		expect.eq(okHigh, false)
		expect.eq(errHigh, "Value must be at most 9007199254740992", "int64 upper bound formats exactly")
		const okLow, errLow = ValueTypes.parse("-9007199254740994", int64Type)
		expect.eq(okLow, false)
		expect.eq(errLow, "Value must be at least -9007199254740992", "int64 lower bound formats exactly")
		const okMaxExact, maxExact = ValueTypes.parse("9007199254740992", int64Type)
		expect.eq(okMaxExact, true)
		expect.eq(maxExact, 2 ^ 53, "int64 max bound round-trips cleanly")
		const okMinExact, minExact = ValueTypes.parse("-9007199254740992", int64Type)
		expect.eq(okMinExact, true)
		expect.eq(minExact, -(2 ^ 53), "int64 min bound round-trips cleanly")
		const exactNums, exactErr =
			ValueTypes.exactly("9007199254740994", 1, { integer = true, min = -(2 ^ 53), max = 2 ^ 53 })
		expect.eq(exactNums, nil)
		expect.eq(exactErr, "Values must be between -9007199254740992 and 9007199254740992")

		-- NaN bounds rejected in number.parse / Codecs.exactly, and number.default guards non-finite / float32 overflow.
		const nan = 0 / 0
		const okNanMin, errNanMin = ValueTypes.parse("5", { kind = "number", min = nan })
		expect.eq(okNanMin, false)
		expect.eq(errNanMin, "Invalid numeric bounds")
		const okNanMax, errNanMax = ValueTypes.parse("5", { kind = "number", max = nan })
		expect.eq(okNanMax, false)
		expect.eq(errNanMax, "Invalid numeric bounds")
		const exactNan, errExactNan = ValueTypes.exactly("5", 1, { min = nan, max = 10 })
		expect.eq(exactNan, nil)
		expect.eq(errExactNan, "Invalid numeric bounds")
		expect.eq(ValueTypes.default({ kind = "number", min = nan }), nil, "NaN min default is nil")
		expect.eq(ValueTypes.default({ kind = "number", max = nan }), nil, "NaN max default is nil")
		expect.eq(ValueTypes.default({ kind = "number", min = math.huge }), nil, "+inf min default is nil")
		expect.eq(ValueTypes.default({ kind = "number", max = -math.huge }), nil, "-inf max default is nil")
		expect.eq(
			ValueTypes.default({ kind = "number", name = "float", min = 1e40 }),
			nil,
			"float default exceeding FLOAT32_MAX is nil"
		)
		expect.eq(
			ValueTypes.default({ kind = "number", name = "float", max = -1e40 }),
			nil,
			"negative float default exceeding FLOAT32_MAX is nil"
		)
		expect.eq(
			ValueTypes.default({ kind = "number", name = "double", min = 1e40 }),
			1e40,
			"double allows > FLOAT32_MAX"
		)

		-- String codec format rejects non-strings so direct calls error and ValueTypes.format falls back cleanly.
		const stringCodec = ValueTypes.codec("string")
		expect(stringCodec ~= nil)
		const okStrFmt, strFmtErr = pcall(function()
			return (stringCodec :: any).format(123)
		end)
		expect.eq(okStrFmt, false, "string codec format rejects non-string")
		expect(string.find(tostring(strFmtErr), "Expected a string", 1, true) ~= nil)
		expect.eq(ValueTypes.format(123, { kind = "string" }), "123", "ValueTypes.format falls back on non-string")
	end
)

test(
	"value types · Opaque Content.format avoids Content.none wipe and string.parse rejects NaN/<0 maxLength",
	function()
		const opaqueEnum: any = if (Enum :: any) ~= nil and (Enum :: any).ContentSourceType ~= nil
			then (Enum :: any).ContentSourceType.Opaque
			else { Name = "Opaque", Value = 3 }
		const noneEnum: any = if (Enum :: any) ~= nil and (Enum :: any).ContentSourceType ~= nil
			then (Enum :: any).ContentSourceType.None
			else { Name = "None", Value = 0 }

		const opaqueContent = setmetatable({ SourceType = opaqueEnum, Uri = nil, Object = nil }, { __type = "Content" })
		const noneContent = setmetatable({ SourceType = noneEnum, Uri = nil, Object = nil }, { __type = "Content" })

		const opaqueText = ValueTypes.format(opaqueContent, { kind = "Content" })
		const noneText = ValueTypes.format(noneContent, { kind = "Content" })
		expect.eq(noneText, "", "Content.none formats as empty string")
		expect.eq(opaqueText, "Opaque (in memory)", "Opaque Content formats distinctly from Content.none")
		const okReparse, reparseErr = ValueTypes.parse(opaqueText, { kind = "Content" })
		expect.eq(okReparse, false, "formatted Opaque Content does not round-trip to Content.none")
		expect.eq(reparseErr, "Expected asset id, content URI, or asset URL")

		const nan = 0 / 0
		const okNanNonEmpty, errNanNonEmpty = ValueTypes.parse("abc", { kind = "string", maxLength = nan })
		expect.eq(okNanNonEmpty, false, "string.parse rejects NaN maxLength on non-empty string")
		expect.eq(errNanNonEmpty, "Invalid string length limit")

		const okNanEmpty, errNanEmpty = ValueTypes.parse("", { kind = "string", maxLength = nan })
		expect.eq(okNanEmpty, false, "string.parse rejects NaN maxLength on empty string")
		expect.eq(errNanEmpty, "Invalid string length limit")

		const okNegLimit, errNegLimit = ValueTypes.parse("", { kind = "string", maxLength = -1 })
		expect.eq(okNegLimit, false, "string.parse rejects negative maxLength")
		expect.eq(errNegLimit, "Invalid string length limit")

		const okZeroEmpty, valZeroEmpty = ValueTypes.parse("", { kind = "string", maxLength = 0 })
		expect.eq(okZeroEmpty, true, "maxLength = 0 accepts empty string")
		expect.eq(valZeroEmpty, "")

		const okZeroNonEmpty, errZeroNonEmpty = ValueTypes.parse("a", { kind = "string", maxLength = 0 })
		expect.eq(okZeroNonEmpty, false, "maxLength = 0 rejects non-empty string")
		expect.eq(errZeroNonEmpty, "String is longer than 0 bytes")
	end
)

const function numberSequence(...: { number }): any
	const points = {}
	for _, point in { ... } do
		table.insert(points, Compat.NumberSequenceKeypoint.new(point[1], point[2], point[3] or 0))
	end
	return NumberSequence.new(points)
end

const function colorSequence(...: any): any
	const colors = { ... }
	const points = {}
	for index, color in colors do
		table.insert(points, Compat.ColorSequenceKeypoint.new((index - 1) / (#colors - 1), color))
	end
	return ColorSequence.new(points)
end

test("value types · a sequence reads as one value only when every keypoint matches", function()
	const numbers, colors = { kind = "NumberSequence" }, { kind = "ColorSequence" }
	const red, green = Color3.new(1, 0, 0), Color3.new(0, 1, 0)
	expect.eq(ValueTypes.format(numberSequence({ 0, 2 }, { 0.5, 2 }, { 1, 2 })), "2")
	expect.eq(ValueTypes.format(numberSequence({ 0, 0 }, { 0.5, 1 }, { 1, 0 })), "0 → 1 → 0")
	expect.eq(ValueTypes.format(numberSequence({ 0, 1, 0.5 }, { 1, 1 })), "1 ± 0.5 → 1", "an envelope shows")
	expect.eq(
		ValueTypes.format(numberSequence({ 0, 0.1231 }, { 1, 0.1232 })),
		"0.123 → 0.123",
		"values that only look alike stay apart"
	)
	expect.eq(ValueTypes.format(colorSequence(red, red, red)), "#FF0000")
	expect.eq(ValueTypes.format(colorSequence(red, green, red)), "#FF0000 → #00FF00 → #FF0000")

	-- Text that stands for several keypoints must not parse into a constant sequence.
	for _, value in { numberSequence({ 0, 0 }, { 0.5, 1 }, { 1, 0 }), numberSequence({ 0, 1, 0.5 }, { 1, 1, 0.5 }) } do
		expect.eq(ValueTypes.parse(ValueTypes.format(value), numbers, value), false)
	end
	const colored = colorSequence(red, green, red)
	expect.eq(ValueTypes.parse(ValueTypes.format(colored), colors, colored), false)
end)

test("value types · whole-number types show every digit up to 2^53", function()
	const int64 = ValueTypes.typeFor("int64")
	for _, value in { 1234567890123456, -1234567890123456, 1e15, 2 ^ 53, 0, -7 } do
		const text = ValueTypes.format(value, int64)
		expect.eq(select(2, ValueTypes.parse(text, int64)), value, text)
	end
	expect.eq(ValueTypes.format(1234567890123456, int64), "1234567890123456")
	expect.eq(ValueTypes.format(1e15), "1e+15", "a number with no type stays short")
end)

test("value types · numbers typed back as shown keep the current value's precision", function()
	const function near(kind: string, text: string, current: any, expected: any, options: { [string]: any }?)
		const valueType = ValueTypes.typeFor(kind, options)
		const ok, value = ValueTypes.parse(text, valueType, current)
		expect.eq(ok, true, `{kind} "{text}": {tostring(value)}`)
		expect(ValueTypes.equal(value, expected), `{kind} "{text}": {tostring(value)} vs {tostring(expected)}`)
	end
	const a, b = 1.23456, 9.87654
	near("float", "1.235", a, a)
	near("float", "1.236", a, 1.236)
	near("double", "1.23457e+15", 1234567890123456, 1234567890123456)
	near("Vector2", "5, 9.877", Vector2.new(a, b), Vector2.new(5, b))
	near("Vector3", "5, 9.877, 1.235", Vector3.new(a, b, a), Vector3.new(5, b, a))
	near("CFrame", "5, 9.877, 1.235", CFrame.new(a, b, a), CFrame.new(5, b, a))
	near("UDim", "1.235, 7", UDim.new(a, 3), UDim.new(a, 7))
	near("UDim2", "{1.235, 7}, {9.877, 0}", UDim2.new(a, 3, b, 0), UDim2.new(a, 7, b, 0))
	near("Rect", "0, 1.235, 20, 9.877", Rect.new(0, a, 10, b), Rect.new(0, a, 20, b))
	near("NumberRange", "1.235, 20", NumberRange.new(a, b), NumberRange.new(a, 20))
	near("NumberSequence", "1.235", NumberSequence.new(a), NumberSequence.new(a))

	const fine = Color3.new(0.5, 0.25, 0.1)
	near("Color3", "128, 64, 200", fine, Color3.new(0.5, 0.25, 200 / 255))
	near("Color3", "#80401A", fine, fine)
	near("ColorSequence", "#80401A", ColorSequence.new(fine), ColorSequence.new(fine))
	near("Color3", "0, 255, 0", Color3.new(0 / 0, 2, -1), Color3.new(0, 1, 0))

	-- A kept value must still satisfy the type.
	near("float", "1", 1.0001, 1, { max = 1 })
	near("double", "5", 5.0001, 5, { integer = true })
	-- A current value of another kind has nothing to keep.
	near("Vector2", "1.235, 0", Vector3.new(a, 0, 0), Vector2.new(1.235, 0))
	near("float", "1.235", nil, 1.235)
end)

test("value types · dates and physical properties typed back as shown keep their precision", function()
	const stamp = DateTime.fromUnixTimestampMillis(1500)
	const dateType = { kind = "DateTime" }
	same(select(2, ValueTypes.parse(ValueTypes.format(stamp), dateType, stamp)), stamp)
	const physics = PhysicalProperties.new(1.23456, 0.3, 0.5, 1, 1)
	const okPhysics, parsed = ValueTypes.parse(ValueTypes.format(physics), { kind = "PhysicalProperties" }, physics)
	expect.eq(okPhysics, true)
	same(parsed, physics)
end)

test("value types · unbounded floats accept infinity, and nothing accepts NaN", function()
	const huge = math.huge
	const float, double = ValueTypes.typeFor("float"), ValueTypes.typeFor("double")
	const accepted: { { any } } = {
		{ float, "inf", huge },
		{ float, " -INF ", -huge },
		{ double, "+inf", huge },
		{ { kind = "number", min = 0 }, "inf", huge },
		{ { kind = "Vector2" }, "300, inf", Vector2.new(300, huge) },
		{ { kind = "Vector3" }, "inf, -inf, 1", Vector3.new(huge, -huge, 1) },
	}
	for _, case in accepted do
		const ok, value = ValueTypes.parse(case[2], case[1])
		expect.eq(ok, true, `{case[1].kind} "{case[2]}": {tostring(value)}`)
		same(value, case[3])
		const okAgain, again = ValueTypes.parse(ValueTypes.format(value, case[1]), case[1], value)
		expect.eq(okAgain, true, "the shown text parses")
		same(again, case[3])
	end

	const rejected: { { any } } = {
		{ float, "nan" },
		{ float, "1e400" },
		{ double, "1e400" },
		{ ValueTypes.typeFor("int"), "inf" },
		{ { kind = "number", integer = true }, "inf" },
		{ { kind = "number", min = 0 }, "-inf" },
		{ { kind = "number", max = 10 }, "inf" },
		{ { kind = "Vector2" }, "nan, 0" },
		{ { kind = "Vector2" }, "1e400, 0" },
		{ { kind = "Vector3" }, "0, 0, 1e39" },
		{ { kind = "Vector2int16" }, "inf, 0" },
		{ { kind = "Color3" }, "inf, 0, 0" },
		{ { kind = "CFrame" }, "inf, 0, 0" },
		{ { kind = "UDim" }, "0, inf" },
		{ { kind = "Region3" }, "0, 0, 0; inf, 0, 0" },
		{ { kind = "NumberSequence" }, "inf" },
	}
	for _, case in rejected do
		expect.eq(ValueTypes.parse(case[2], case[1]), false, `{case[1].kind} rejects "{case[2]}"`)
	end
	expect.eq(ValueTypes.numbers("inf"), nil, "numbers stays finite")
	expect.eq(ValueTypes.exactly("inf", 1), nil, "exactly stays finite")
end)
