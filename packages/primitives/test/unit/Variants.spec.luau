--!nonstrict
local Helpers
if game ~= nil then
	Helpers =
		require(game:GetService("ReplicatedStorage"):WaitForChild("FluxPrimitives.unit"):WaitForChild("Helpers")) :: any
else
	Helpers = require("./Helpers")
end

const Flux = Helpers.Flux
const Variants = Helpers.FluxPrimitives.Variants

const test = Helpers.test
const expect = Helpers.expect

const BUTTON = {
	base = { height = 40, radius = "md", container = "primary" },
	variants = {
		variant = {
			filled = { container = "primary", content = "onPrimary" },
			tonal = { container = "secondaryContainer", content = "onSecondaryContainer" },
			text = { container = false, content = "primary" },
		},
		size = {
			sm = { height = 32 },
			md = {},
			lg = { height = 48 },
		},
	},
	compound = {
		{ variant = "filled", size = "lg", style = { radius = "lg" } },
		{ variant = { "filled", "tonal" }, size = "sm", style = { radius = "sm" } },
	},
	defaults = { variant = "filled", size = "md" },
}

test("variants · merge base, axes, compounds and defaults", function()
	const button = Variants.new(BUTTON)
	expect.eq(button.axes, { "size", "variant" }, "axes are alphabetical unless ordered")
	expect.eq(button:options("variant"), { "filled", "text", "tonal" })
	expect.eq(button:options("nope"), {})

	expect.eq(button(), { height = 40, radius = "md", container = "primary", content = "onPrimary" }, "defaults")
	expect.eq(button({ variant = "tonal" }).container, "secondaryContainer")
	expect.eq(button({ variant = "text" }).container, false, "false is a value, not an omission")
	expect.eq(button({ size = "lg" }).radius, "lg", "a compound matched on the default variant")
	expect.eq(button({ variant = "tonal", size = "lg" }).radius, "md", "no compound for tonal + lg")
	expect.eq(button({ variant = "tonal", size = "sm" }).radius, "sm", "a compound may list several values")
	expect.eq(button({ variant = "text", size = "sm" }).radius, "md")
	expect.eq(button:resolve({ variant = "tonal", unrelated = true }).content, "onSecondaryContainer")
	expect.throws(function()
		button({ variant = "ghost" })
	end, 'unknown variant "ghost"')
end)

test("variants · read reactive selections and follow them in a node", function()
	const button = Variants.new(BUTTON)
	const variant = Flux.signal("filled")
	const size = function()
		return "lg"
	end
	const style = button:node({ variant = variant, size = size })
	expect.eq(style:get().radius, "lg")
	expect.eq(style:get().height, 48)
	variant:set("tonal")
	expect.eq(style:get().radius, "md", "the node recomputes when a selection changes")
	expect.eq(style:get().container, "secondaryContainer")
	style:Destroy()
end)

test("variants · order axes and extend without touching the original", function()
	const ordered = Variants.new({
		variants = {
			a = { one = { key = "a" } },
			b = { one = { key = "b" } },
		},
		defaults = { a = "one", b = "one" },
		order = { "b", "a" },
	})
	expect.eq(ordered.axes, { "b", "a" })
	expect.eq(ordered().key, "a", "the last axis in the order wins")

	const button = Variants.new(BUTTON)
	const extended = button:extend({
		base = { height = 36 },
		variants = {
			variant = { ghost = { container = false, content = "onSurface" }, filled = { container = "tertiary" } },
			shape = { round = { radius = "full" } },
		},
		compound = { { variant = "ghost", size = "sm", style = { height = 24 } } },
		defaults = { variant = "ghost" },
	})
	expect.eq(extended.axes, { "shape", "size", "variant" })
	expect.eq(extended().container, false, "the new default")
	expect.eq(extended().height, 36, "base keys are replaced")
	expect.eq(extended({ variant = "filled" }).container, "tertiary", "an existing value is replaced")
	expect.eq(extended({ variant = "filled" }).content, "onPrimary", "and its other keys stay")
	expect.eq(extended({ variant = "tonal" }).content, "onSecondaryContainer", "untouched values stay")
	expect.eq(extended({ variant = "ghost", size = "sm" }).height, 24, "new compounds apply")
	expect.eq(extended({ variant = "filled", size = "lg" }).radius, "lg", "old compounds stay")
	expect.eq(extended({ shape = "round" }).radius, "full")
	expect.eq(button().container, "primary", "the original is unchanged")
	expect.eq(button:options("variant"), { "filled", "text", "tonal" })
end)

test("variants · 0-axis, 1-axis, 4-axis, 5-axis trie, hot/warm rotation, and structural node equality", function()
	const zeroAxis = Variants.new({ base = { x = 1, y = 2 } })
	expect.eq(zeroAxis(), { x = 1, y = 2 })
	expect.eq(zeroAxis().y, 2, "0-axis hits single cache")

	const oneAxis = Variants.new({
		variants = {
			size = {},
		},
	})
	for i = 1, 130 do
		oneAxis.definition.variants.size["s" .. i] = { w = i }
	end
	expect.eq(oneAxis({ size = "s1" }).w, 1)
	for i = 2, 130 do
		oneAxis({ size = "s" .. i })
	end
	expect.eq(oneAxis({ size = "s1" }).w, 1, "fixed-arity warm cache hit promotes back to hot")
	expect.eq(oneAxis({ size = nil }), {}, "nil axis without default")

	const fourAxis = Variants.new({
		variants = {
			a = { x = { a = 1 } },
			b = { y = { b = 2 } },
			c = { z = { c = 3 } },
			d = { w = { d = 4 } },
		},
		defaults = { a = "x", b = "y", c = "z", d = "w" },
	})
	expect.eq(fourAxis(), { a = 1, b = 2, c = 3, d = 4 })
	expect.eq(fourAxis().d, 4, "4-axis fixed cache hit")

	const fiveVariants: { [string]: { [string]: any } } = {
		a = {},
		b = { y = { b = 2 } },
		c = { z = { c = 3 } },
		d = { w = { d = 4 } },
		e = { q = { e = 5 } },
	}
	for i = 1, 130 do
		fiveVariants.a["k" .. i] = { a = i }
	end
	const fiveAxis = Variants.new({
		variants = fiveVariants,
		compound = { { b = "y", e = "q", style = { combo = true } } },
		defaults = { a = "k1", b = "y", c = "z", d = "w", e = "q" },
	})
	expect.eq(fiveAxis().combo, true, "5-axis trie resolves base, variants, and compound")
	expect.eq(fiveAxis().e, 5, "5-axis trie hot hit")
	for i = 2, 130 do
		fiveAxis({ a = "k" .. i })
	end
	expect.eq(fiveAxis({ a = "k1" }).a, 1, "5-axis trie warm hit promotes back to hot")
	expect.eq(fiveAxis({ b = "y", a = "k1" }).combo, true)

	const noDefaultsFive = Variants.new({
		variants = {
			a = { x = { a = 1 } },
			b = { y = { b = 2 } },
			c = { z = { c = 3 } },
			d = { w = { d = 4 } },
			e = { q = { e = 5 } },
		},
	})
	expect.eq(noDefaultsFive(), {})
	expect.eq(noDefaultsFive({ b = nil, c = nil }), {})
	expect.throws(function()
		fiveAxis({ a = "missing" })
	end, 'unknown a "missing"')
	expect.throws(function()
		fiveAxis({ a = 0 / 0 })
	end, 'unknown a "nan"')

	const sig = Flux.signal("sameA")
	const extra = Flux.signal("none")
	const eqTable = Variants.new({
		base = { x = 1 },
		variants = {
			kind = {
				sameA = { y = 2 },
				sameB = { y = 2 },
			},
			extra = {
				none = {},
				withZ = { z = 3 },
			},
		},
		defaults = { kind = "sameA", extra = "none" },
	})
	const styleNode = eqTable:node({ kind = sig, extra = extra })
	const initialStyle = styleNode:get()
	sig:set("sameB")
	expect.eq(styleNode:get(), initialStyle, "structurally equal style keeps previous table identity")
	extra:set("withZ")
	expect.eq(styleNode:get().z, 3, "different key count triggers update")
	styleNode:Destroy()
end)
