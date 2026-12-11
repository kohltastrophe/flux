--!nonstrict
--[[
	ExplorerTypes, category grouping, property intersection, attribute validation, barrel surface, Testing seam
	registry, and Flux.Compat datatype checks.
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
const ExplorerTypes = FluxInspect.ExplorerTypes
const Testing = Helpers.Testing
const expect = Helpers.expect
const test = Helpers.test

const function ids(list): { string }
	const result = {}
	for _, entry in list do
		table.insert(result, entry.id)
	end
	return result
end

const function info(name: string, kind: string, extra: { [string]: any }?)
	const made = { name = name, category = "Data", type = { kind = kind } }
	for key, value in extra or {} do
		made[key] = value
	end
	return made
end

test("explorer types · sentinels and sibling arrange", function()
	expect.eq(ExplorerTypes.ROOT, "\0root")
	expect.eq(ExplorerTypes.ATTRIBUTES, "\0attributes")
	expect.eq(ExplorerTypes.TAGS, "\0tags")
	expect.eq(ExplorerTypes.GONE, "Instance no longer exists")

	const list = {
		{ id = "W.Camera", name = "Camera", className = "Camera" },
		{ id = "W.Map", name = "Map", className = "Model" },
		{ id = "W.Base", name = "Base", className = "Part" },
		{ id = "W.Assets", name = "Assets", className = "Folder" },
	}
	expect.eq(ids(ExplorerTypes.arrange(list)), { "W.Camera", "W.Map", "W.Base", "W.Assets" }, "the adapter's order")
	const byName = function(a, b)
		return a.name < b.name
	end
	const hidden = function(node)
		return node.className == "Camera"
	end
	expect.eq(
		ids(ExplorerTypes.arrange(list, { sort = byName, hidden = hidden })),
		{ "W.Assets", "W.Base", "W.Map" },
		"sorted, the camera kept out of sight"
	)
	expect.eq(
		ids(ExplorerTypes.arrange(list, { sort = byName, hidden = hidden, showHidden = true })),
		{ "W.Assets", "W.Base", "W.Camera", "W.Map" },
		"and shown when asked"
	)
	const broken = function()
		error("no order", 0)
	end
	expect.eq(#ExplorerTypes.arrange(list, { sort = broken, hidden = broken }), 4, "a check that errors keeps it all")

	-- The input is never reordered or handed back, and a sort that fails halfway leaves the given order.
	local compared = 0
	const failsLate = function(a, b)
		compared += 1
		if compared > 1 then
			error("lost count", 0)
		end
		return a.name < b.name
	end
	for _, options in { { sort = failsLate }, { sort = failsLate, hidden = hidden }, { sort = byName }, {} } do
		compared = 0
		const out = ExplorerTypes.arrange(list, options)
		expect(out ~= list, "a new list")
		expect.eq(ids(list), { "W.Camera", "W.Map", "W.Base", "W.Assets" }, "the input keeps its order")
		if options.sort == failsLate then
			const kept = if options.hidden then { "W.Map", "W.Base", "W.Assets" } else ids(list)
			expect.eq(ids(out), kept, "a failed sort keeps the given order")
		end
	end
end)

test("explorer types · merge intersects shared properties, enum forms, classNames, and numeric bounds", function()
	expect.eq(ExplorerTypes.merge({}), {})

	const single = { info("Name", "string") }
	expect.eq(ExplorerTypes.merge({ single, single }), single, "duplicate lists deduplicate")
	expect(rawequal(ExplorerTypes.merge({ single }), single), "returns the original singleton")

	const firstRange = { kind = "number", min = 0, max = 10 }
	const firstOpacity = info("Opacity", "number", { type = firstRange })
	const merged = ExplorerTypes.merge({
		{
			info("Name", "string"),
			info("Size", "Vector3"),
			info("Shape", "EnumItem", { type = { kind = "EnumItem", enum = "PartType" } }),
			info("Material", "EnumItem", { type = { kind = "EnumItem", enum = "Material" } }),
			info("Target", "Instance", { type = { kind = "Instance", className = "Part" } }),
			firstOpacity,
			info("Disjoint", "number", { type = { kind = "number", min = 0, max = 4 } }),
			info("Deprecated", "boolean"),
			info("OnlyFirst", "number"),
		},
		{
			info("Name", "string"),
			info("Size", "Vector3", { readOnly = "Not here." }),
			info("Shape", "EnumItem", { type = { kind = "EnumItem", enum = "Material" } }),
			info("Material", "EnumItem", { type = { kind = "EnumItem", enum = Compat.Enum.Material } }),
			info("Target", "Instance", { type = { kind = "Instance", className = "Model" } }),
			info("Opacity", "number", { type = { kind = "number", min = 2, max = 8, integer = true } }),
			info("Disjoint", "number", { type = { kind = "number", min = 5, max = 10 } }),
			info("Deprecated", "boolean", { deprecated = "Use NewProp" }),
		},
	})
	expect.eq(#merged, 5, "compatible Name, Size, Material, Opacity, Deprecated survive; mismatched/disjoint drop")
	expect.eq(merged[1].name, "Name")
	expect.eq(merged[2].readOnly, "Not here.", "what one cannot write, none can")
	expect.eq(merged[3].name, "Material", "string enum and Enum object match via ValueTypes.enumOf")
	expect.eq(merged[4].name, "Opacity")
	expect.eq(merged[4].type.min, 2)
	expect.eq(merged[4].type.max, 8)
	expect.eq(merged[4].type.integer, true)
	expect.eq(firstRange.min, 0, "merge clones input type before intersecting bounds")
	expect.eq(firstRange.max, 10)
	expect.eq(firstRange.integer, nil)
	expect.eq(merged[5].deprecated, "Use NewProp", "what one deprecates hides with them")

	const integers = info("Count", "number", { type = { kind = "number", integer = true } })
	const narrow = info("Count", "number", { type = { kind = "number", min = 0.2, max = 0.8 } })
	expect.eq(ExplorerTypes.merge({ { integers }, { narrow } }), {})
	const one = info("Count", "number", { type = { kind = "number", min = 0.2, max = 1.8 } })
	const valid = ExplorerTypes.merge({ { one }, { integers } })
	expect.eq(valid[1].type.min, 1)
	expect.eq(valid[1].type.max, 1)
end)

test("explorer types · merge intersects and preserves optional, asset, maxLength, step, and multiline", function()
	const leftOpt = { kind = "Instance", className = "Part", optional = true }
	const rightNonOpt = { kind = "Instance", className = "Part" }
	const leftImg = { kind = "ContentId", asset = "image" }
	const rightAudio = { kind = "ContentId", asset = "audio" }
	const leftText = { kind = "string", maxLength = 20, multiline = true }
	const rightText = { kind = "string", maxLength = 8 }
	const leftStep = { kind = "number", step = 0.5 }
	const rightStep = { kind = "number", step = 1 }

	const mergedAB = ExplorerTypes.merge({
		{
			info("RefSame", "Instance", { type = { kind = "Instance", className = "Part", optional = true } }),
			info("RefMismatch", "Instance", { type = leftOpt }),
			info("RefFalse", "Instance", { type = { kind = "Instance", className = "Part", optional = true } }),
			info("ImgSame", "ContentId", { type = { kind = "ContentId", asset = "image" } }),
			info("ImgMismatch", "ContentId", { type = leftImg }),
			info("ImgOnlyFirst", "ContentId", { type = { kind = "ContentId", asset = "image" } }),
			info("TextA", "string", { type = leftText }),
			info("TextMultiSame", "string", { type = { kind = "string", multiline = true } }),
			info("TextMultiFalse", "string", { type = { kind = "string", multiline = true } }),
			info("StepSame", "number", { type = { kind = "number", step = 0.25 } }),
			info("StepMismatch", "number", { type = leftStep }),
			info("StepOnlyFirst", "number", { type = { kind = "number", step = 0.5 } }),
		},
		{
			info("RefSame", "Instance", { type = { kind = "Instance", className = "Part", optional = true } }),
			info("RefMismatch", "Instance", { type = rightNonOpt }),
			info("RefFalse", "Instance", { type = { kind = "Instance", className = "Part", optional = false } }),
			info("ImgSame", "ContentId", { type = { kind = "ContentId", asset = "image" } }),
			info("ImgMismatch", "ContentId", { type = rightAudio }),
			info("ImgOnlyFirst", "ContentId", { type = { kind = "ContentId" } }),
			info("TextA", "string", { type = rightText }),
			info("TextMultiSame", "string", { type = { kind = "string", multiline = true } }),
			info("TextMultiFalse", "string", { type = { kind = "string", multiline = false } }),
			info("StepSame", "number", { type = { kind = "number", step = 0.25 } }),
			info("StepMismatch", "number", { type = rightStep }),
			info("StepOnlyFirst", "number", { type = { kind = "number" } }),
		},
	})

	const byName = {}
	for _, entry in mergedAB do
		byName[entry.name] = entry
	end

	expect.eq(byName.RefSame.type.optional, true)
	expect.eq(byName.RefMismatch.type.optional, nil, "mismatched optional drops rather than inheriting first")
	expect.eq(byName.RefFalse.type.optional, false, "explicit optional = false propagates")
	expect.eq(byName.ImgSame.type.asset, "image")
	expect.eq(byName.ImgMismatch.type.asset, nil, "mismatched asset kinds clear")
	expect.eq(byName.ImgOnlyFirst.type.asset, nil, "single-sided asset clears")
	expect.eq(byName.TextA.type.maxLength, 8, "strictest maxLength wins")
	expect.eq(byName.TextA.type.multiline, nil, "single-sided multiline clears")
	expect.eq(byName.TextMultiSame.type.multiline, true)
	expect.eq(byName.TextMultiFalse.type.multiline, false)
	expect.eq(byName.StepSame.type.step, 0.25)
	expect.eq(byName.StepMismatch.type.step, nil, "mismatched step clears")
	expect.eq(byName.StepOnlyFirst.type.step, nil, "single-sided step clears")

	-- Reverse order preserves the same maxLength without mutating inputs.
	const mergedBA = ExplorerTypes.merge({
		{ info("TextB", "string", { type = { kind = "string" } }) },
		{ info("TextB", "string", { type = { kind = "string", maxLength = 12 } }) },
	})
	expect.eq(mergedBA[1].type.maxLength, 12, "maxLength from later selection is enforced")
	expect.eq(leftOpt.optional, true, "input type tables stay unmutated")
	expect.eq(leftImg.asset, "image")
	expect.eq(leftText.maxLength, 20)
	expect.eq(leftText.multiline, true)
	expect.eq(leftStep.step, 0.5)
end)

test("explorer types · group orders sections by Studio CATEGORIES or custom order", function()
	expect(table.find(ExplorerTypes.CATEGORIES, "Appearance") ~= nil)
	expect(table.find(ExplorerTypes.CATEGORIES, "Data") ~= nil)

	const loose = info("Loose", "string")
	loose.category = nil
	const sections = ExplorerTypes.group({
		info("Custom", "string", { category = "Zeta" }),
		info("Anchored", "boolean", { category = "Behavior" }),
		info("Color", "Color3", { category = "Appearance" }),
		info("Name", "string", { category = "Data" }),
		loose,
		info("Extra", "string", { category = "Alpha" }),
	})
	const order = {}
	for _, section in sections do
		table.insert(order, section.category)
	end
	expect.eq(
		order,
		{ "Appearance", "Data", "Behavior", "Other", "Zeta", "Alpha" },
		"Studio's categories first (nil falls back to Other), then unknown categories in first-seen order"
	)
	expect.eq(sections[1].items[1].name, "Color")
	expect.eq(sections[4].items[1].name, "Loose")

	const custom = ExplorerTypes.group({
		info("A", "string", { category = "Second" }),
		info("B", "string", { category = "First" }),
	}, { "First", "Second" })
	expect.eq(custom[1].category, "First")
	expect.eq(custom[2].category, "Second")
end)

test("explorer types · validateAttributeName enforces Roblox naming rules and custom messages", function()
	expect.eq(ExplorerTypes.NAME_LIMIT, 100)
	expect.eq(ExplorerTypes.validateAttributeName("Speed_2.A-1/x"), nil)
	expect(ExplorerTypes.validateAttributeName("") ~= nil, "empty rejected")
	expect(ExplorerTypes.validateAttributeName("has space") ~= nil, "spaces rejected")
	expect(ExplorerTypes.validateAttributeName("RBXThing") ~= nil, "RBX prefix rejected")
	expect(ExplorerTypes.validateAttributeName(string.rep("a", 101)) ~= nil, "at most 100")

	const customStrings = {
		nameEmpty = "Empty!",
		tooLong = function(limit: number): string
			return `Max {limit}`
		end,
		nameCharacters = "Bad chars!",
		nameReserved = "Reserved!",
	}
	expect.eq(ExplorerTypes.validateAttributeName("", customStrings), "Empty!")
	expect.eq(ExplorerTypes.validateAttributeName(string.rep("a", 101), customStrings), "Max 100")
	expect.eq(ExplorerTypes.validateAttributeName("bad name", customStrings), "Bad chars!")
	expect.eq(ExplorerTypes.validateAttributeName("RBXFoo", customStrings), "Reserved!")
end)

test("flux inspect · barrel, Flux.Compat datatypes, and Testing seam registry", function()
	expect(FluxInspect.Flux ~= nil)
	expect(FluxInspect.Flux.Compat == Compat)
	expect.eq((FluxInspect :: any).Testing, nil, "Testing is internal to test suites")
	expect.eq((FluxInspect :: any).PropertySections, nil, "PropertySections merged into ExplorerTypes")
	expect(FluxInspect.ValueTypes ~= nil)
	expect(FluxInspect.ExplorerTypes ~= nil)
	expect(FluxInspect.InstanceTree ~= nil)
	expect(FluxInspect.InstanceProperties ~= nil)

	for _, name in
		{
			"Color3",
			"UDim",
			"UDim2",
			"Vector2",
			"Vector3",
			"CFrame",
			"Rect",
			"NumberRange",
			"Font",
			"TweenInfo",
			"Enum",
			"ColorSequence",
			"ColorSequenceKeypoint",
			"NumberSequence",
			"NumberSequenceKeypoint",
		}
	do
		expect(Compat[name] ~= nil, `Compat exposes {name}`)
	end

	const order = {}
	Testing.register("SpecFirst", {
		reset = function()
			table.insert(order, "first")
		end,
		ping = function()
			return "ok"
		end,
	})
	Testing.register("SpecSecond", {
		reset = function()
			table.insert(order, "second")
		end,
	})
	expect.eq(Testing.has("SpecFirst"), true)
	expect.eq(Testing.has("SpecMissing"), false)
	expect.eq(Testing.seam("SpecFirst").ping(), "ok")
	expect.throws(function()
		Testing.seam("SpecMissing")
	end)
	Testing.reset()
	expect.eq(order, { "second", "first" }, "resets run in reverse registration order")
end)

test("explorer types · merge intersects numeric type.name independent of selection order", function()
	const doubleType = { kind = "number", name = "double" }
	const floatType = { kind = "number", name = "float" }
	const intType = { kind = "number", name = "int", integer = true }
	const int64Type = { kind = "number", name = "int64", integer = true }

	const mergedDF = ExplorerTypes.merge({
		{ info("Speed", "number", { type = doubleType }) },
		{ info("Speed", "number", { type = floatType }) },
	})
	const mergedFD = ExplorerTypes.merge({
		{ info("Speed", "number", { type = floatType }) },
		{ info("Speed", "number", { type = doubleType }) },
	})
	expect.eq(mergedDF[1].type.name, "float", "double + float tightens to float")
	expect.eq(mergedFD[1].type.name, "float", "float + double stays float")
	expect.eq(doubleType.name, "double", "input double ValueType is not mutated")
	expect.eq(
		FluxInspect.ValueTypes.parse("1e39", mergedDF[1].type),
		false,
		"merged double+float enforces 32-bit float range"
	)
	expect.eq(
		FluxInspect.ValueTypes.parse("1e39", mergedFD[1].type),
		false,
		"merged float+double enforces 32-bit float range"
	)

	const mergedDD = ExplorerTypes.merge({
		{ info("Precise", "number", { type = doubleType }) },
		{ info("Precise", "number", { type = { kind = "number", name = "double" } }) },
	})
	expect.eq(mergedDD[1].type.name, "double", "matching double preserves name")
	expect.eq(FluxInspect.ValueTypes.parse("1e39", mergedDD[1].type), true, "double+double allows values > float32 max")

	const mergedIntDiff = ExplorerTypes.merge({
		{ info("Id", "number", { type = intType }) },
		{ info("Id", "number", { type = int64Type }) },
	})
	expect.eq(mergedIntDiff[1].type.name, nil, "differing non-float numeric names clear type.name")
	expect.eq(mergedIntDiff[1].type.integer, true)

	const mergedIntFloat = ExplorerTypes.merge({
		{ info("Mixed", "number", { type = intType }) },
		{ info("Mixed", "number", { type = floatType }) },
	})
	const mergedFloatInt = ExplorerTypes.merge({
		{ info("Mixed", "number", { type = floatType }) },
		{ info("Mixed", "number", { type = intType }) },
	})
	expect.eq(mergedIntFloat[1].type.name, nil, "int + float clears name instead of producing integer+float")
	expect.eq(mergedIntFloat[1].type.integer, true, "int + float preserves integer constraint")
	expect.eq(mergedFloatInt[1].type.name, nil, "float + int clears name symmetrically")
	expect.eq(mergedFloatInt[1].type.integer, true, "float + int preserves integer constraint")
	expect.eq(
		FluxInspect.ValueTypes.parse("1e39", mergedIntFloat[1].type),
		false,
		"merged int+float still enforces float32 bounds"
	)
end)

test("explorer types · merge rejects NaN numeric and maxLength bounds commutatively", function()
	const nan = 0 / 0

	const nanMinProp = { name = "Speed", type = { kind = "number", min = nan, max = 10 } }
	const validNumProp = { name = "Speed", type = { kind = "number", min = 0, max = 10 } }
	expect.eq(ExplorerTypes.merge({ { nanMinProp }, { validNumProp } }), {}, "NaN min first rejects property")
	expect.eq(ExplorerTypes.merge({ { validNumProp }, { nanMinProp } }), {}, "NaN min second rejects property")

	const nanMaxProp = { name = "Speed", type = { kind = "number", min = 0, max = nan } }
	expect.eq(ExplorerTypes.merge({ { nanMaxProp }, { validNumProp } }), {}, "NaN max first rejects property")
	expect.eq(ExplorerTypes.merge({ { validNumProp }, { nanMaxProp } }), {}, "NaN max second rejects property")

	const nanMinOnly = { name = "Speed", type = { kind = "number", min = nan } }
	const unboundedNum = { name = "Speed", type = { kind = "number" } }
	expect.eq(ExplorerTypes.merge({ { nanMinOnly }, { unboundedNum } }), {}, "NaN min vs unbounded rejects (A, B)")
	expect.eq(ExplorerTypes.merge({ { unboundedNum }, { nanMinOnly } }), {}, "NaN min vs unbounded rejects (B, A)")

	const nanMaxLen = { name = "Title", type = { kind = "string", maxLength = nan } }
	const validStr = { name = "Title", type = { kind = "string", maxLength = 20 } }
	const unboundedStr = { name = "Title", type = { kind = "string" } }
	expect.eq(ExplorerTypes.merge({ { nanMaxLen }, { validStr } }), {}, "NaN maxLength rejects (A, B)")
	expect.eq(ExplorerTypes.merge({ { validStr }, { nanMaxLen } }), {}, "NaN maxLength rejects (B, A)")
	expect.eq(ExplorerTypes.merge({ { nanMaxLen }, { unboundedStr } }), {}, "NaN maxLength vs nil rejects (A, B)")
	expect.eq(ExplorerTypes.merge({ { unboundedStr }, { nanMaxLen } }), {}, "NaN maxLength vs nil rejects (B, A)")

	const shorterStr = { name = "Title", type = { kind = "string", maxLength = 10 } }
	const mergedAB = ExplorerTypes.merge({ { shorterStr }, { validStr } })
	const mergedBA = ExplorerTypes.merge({ { validStr }, { shorterStr } })
	expect.eq(#mergedAB, 1)
	expect.eq(#mergedBA, 1)
	expect.eq(mergedAB[1].type.maxLength, 10, "valid maxLength keeps tighter bound (A, B)")
	expect.eq(mergedBA[1].type.maxLength, 10, "valid maxLength keeps tighter bound (B, A)")
end)
