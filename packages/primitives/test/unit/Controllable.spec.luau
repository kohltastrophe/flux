--!nonstrict
local Helpers
if game ~= nil then
	Helpers =
		require(game:GetService("ReplicatedStorage"):WaitForChild("FluxPrimitives.unit"):WaitForChild("Helpers")) :: any
else
	Helpers = require("./Helpers")
end

const Flux = Helpers.Flux
const FluxPrimitives = Helpers.FluxPrimitives
const test = Helpers.test
const expect = Helpers.expect

const Controllable = FluxPrimitives.Controllable

test("controllable · owns the value unless the caller does", function()
	const changes = {}
	const function onValueChange(value)
		table.insert(changes, value)
	end

	const own = Controllable.value({ onValueChange = onValueChange }, false)
	expect.eq(own.controlled, false)
	expect.eq(own.value:get(), false, "the fallback")
	own.set(true)
	expect.eq(own.value:get(), true)
	own.set(true)
	own.update(function(current)
		return not current
	end)
	expect.eq(own.value:get(), false)
	expect.eq(changes, { true, false }, "onValueChange fires on changes only")

	const seeded = Controllable.value({ defaultValue = 3 }, 0)
	expect.eq(seeded.value:get(), 3, "defaultValue seeds the value")
	seeded.set(4)
	expect.eq(seeded.value:get(), 4)

	table.clear(changes)
	const outside = Flux.signal("a")
	const controlled = Controllable.value({ value = outside, onValueChange = onValueChange }, "")
	expect.eq(controlled.controlled, true)
	expect.eq(controlled.value:get(), "a")
	controlled.set("b")
	expect.eq(controlled.value:get(), "a", "a controlled value only asks the caller")
	expect.eq(changes, { "b" })
	outside:set("c")
	expect.eq(controlled.value:get(), "c", "and follows the caller's node")
	controlled.set("c")
	expect.eq(changes, { "b" }, "the value it already shows asks for nothing")
	const static = Controllable.value({ value = 7 }, 0)
	expect.eq(static.value:get(), 7, "a plain value is controlled too")
	static.set(8)
	expect.eq(static.value:get(), 7)
	const derived = Controllable.value({
		value = function()
			return outside:get() .. "!"
		end,
	}, "")
	expect.eq(derived.value:get(), "c!", "a function is a computed")

	table.clear(changes)
	const model = Flux.signal(1)
	const twoWay = Controllable.value({ value = Flux.model(model), onValueChange = onValueChange }, 0)
	expect.eq(twoWay.controlled, true)
	expect.eq(twoWay.value:get(), 1)
	twoWay.set(2)
	expect.eq(model:get(), 2, "a model writes back")
	twoWay.set(2)
	expect.eq(changes, { 2 })
	model:set(3)
	expect.eq(twoWay.value:get(), 3)
end)

test("controllable · fields, NaN equality, and open state (including controlled nil)", function()
	const changes = {}
	const checked = Controllable.field({
		defaultChecked = true,
		onCheckedChange = function(value)
			table.insert(changes, value)
		end,
	}, "checked", false)
	expect.eq(checked.controlled, false)
	expect.eq(checked.value:get(), true, "defaultChecked seeds it")
	checked.set(false)
	expect.eq(checked.value:get(), false)
	expect.eq(changes, { false }, "onCheckedChange hears the change")

	-- NaN-safe equality.
	local emits = 0
	const ctrl = Controllable.value({
		defaultValue = 0 / 0,
		onValueChange = function()
			emits += 1
		end,
	}, 0)
	ctrl.set(0 / 0)
	expect.eq(emits, 0, "NaN to NaN does not re-emit onValueChange")
	ctrl.set(5)
	expect.eq(emits, 1)

	-- Uncontrolled open.
	const stampChanges = {}
	const open = Controllable.open({
		onOpenChange = function(v)
			table.insert(stampChanges, v)
		end,
	})
	expect.eq(open.controlled, false)
	expect.eq(open.open:get(), false)
	open.setOpen(true)
	open.toggle()
	expect.eq(open.open:get(), false)
	open.setOpen(true)
	open.close()
	expect.eq(open.open:get(), false)
	expect.eq(stampChanges, { true, false, true, false })

	-- Controlled open with nil source value must not emit spurious onOpenChange(false) when calling close().
	const ctrlOpenChanges = {}
	const openSig = Flux.signal(nil :: boolean?)
	const ctrlOpen = Controllable.open({
		open = openSig :: any,
		onOpenChange = function(v)
			table.insert(ctrlOpenChanges, v)
		end,
	})
	expect.eq(ctrlOpen.controlled, true)
	expect.eq(ctrlOpen.open:get(), false)
	ctrlOpen.close()
	expect.eq(ctrlOpenChanges, {}, "controlled nil coerces to false and does not emit spurious onOpenChange(false)")
	ctrlOpen.setOpen(true)
	expect.eq(ctrlOpenChanges, { true })
	openSig:set(true)
	expect.eq(ctrlOpen.open:get(), true)
	ctrlOpen.toggle()
	expect.eq(ctrlOpenChanges, { true, false })
end)

test("controllable · list handles single, multiple, required, stable order, and duplicate removal", function()
	const List = Controllable.list

	expect.eq(List.of(nil), {})
	expect.eq(List.of("a"), { "a" })
	expect.eq(List.of({ "a", "b" }), { "a", "b" })
	expect.eq(List.has({ "a", "b" }, "b"), true)
	expect.eq(List.has("a", "b"), false)

	expect.eq(List.toggle(nil, "a"), "a")
	expect.eq(List.toggle("a", "a"), nil)
	expect.eq(List.toggle("a", "a", { required = true }), "a")

	const order = { "c", "a", "b" }
	const list1 = List.toggle({ "b" }, "a", { multiple = true, order = order })
	expect.eq(list1, { "a", "b" })
	const list2 = List.toggle(list1, "c", { multiple = true, order = order })
	expect.eq(list2, { "c", "a", "b" })
	const list3 = List.toggle(list2, "a", { multiple = true, order = order })
	expect.eq(list3, { "c", "b" })

	const singleReq = { "c" }
	expect.eq(List.toggle(singleReq, "c", { multiple = true, required = true }), singleReq)

	-- Cloning, single+required on table current, and large order sorting.
	const source = { "b", "a" }
	const cloned = List.of(source)
	table.insert(cloned, "c")
	expect.eq(source, { "b", "a" }, "List.of clones input table")
	expect.eq(List.toggle({ "a" }, "a", { multiple = false, required = true }), "a")
	expect.eq(List.toggle({ "a", "a" }, "a", { multiple = false }), nil)
	expect.eq(List.toggle({ "a", "b" }, "a", { multiple = false }), "a")
	const order10 = { "o1", "o2", "o3", "o4", "o5", "o6", "o7", "o8", "o9", "o10" }
	expect.eq(List.toggle({ "o9" }, "o2", { multiple = true, order = order10 }), { "o2", "o9" })

	-- Stable sort on unlisted ties preserves original relative order.
	expect.eq(
		List.order({ "z2", "b", "z1", "a", "z0" }, { "a", "b" }),
		{ "a", "b", "z2", "z1", "z0" },
		"unlisted entries sort last in original relative order"
	)
	expect.eq(List.order({ "only" }, { "a" }), { "only" })

	-- Removing and toggling off removes ALL duplicate occurrences.
	expect.eq(List.toggle({ "a", "b", "a", "c", "a" }, "a", { multiple = true }), { "b", "c" })
	expect.eq(List.remove({ "a", "b", "a" }, "a", { multiple = true }), { "b" })
	const allDupes = { "a", "a" }
	expect.eq(List.remove(allDupes, "a", { multiple = true, required = true }), allDupes)
	expect.eq(List.remove({ "b" }, "missing", { multiple = true }), { "b" })
	expect.eq(List.remove("a", "a"), nil)
	expect.eq(List.remove("a", "a", { required = true }), "a")
	expect.eq(List.remove("a", "b"), "a")
	expect.eq(List.remove({ "a", "b" }, "a"), "b")
	expect.eq(List.remove({ "a", "b", "c" }, "a"), { "b", "c" })
	expect.eq(List.remove({ "a" }, "a"), nil)
	expect.eq(List.remove({ "a" }, "a", { required = true }), { "a" })
	expect.eq(List.remove({ "a" }, "missing"), { "a" })
end)

test("controllable · draft P0 untouched focus->external->blur, typing, holds, commit, reset, and destroy", function()
	const backing = Flux.signal(10)
	const inputs = {}
	const commits = {}

	const scope, draft = Flux.scope(function()
		return Controllable.draft({
			format = function()
				return `{backing:get()}px`
			end,
			input = function(text)
				table.insert(inputs, text)
				const num = tonumber(text)
				if num ~= nil then
					backing:set(num)
				end
			end,
			commit = function(text, typed)
				table.insert(commits, { text = text, typed = typed })
				if text == "keep" then
					return true
				end
				return false
			end,
			holds = function(text)
				return tonumber(text) == backing:get()
			end,
		})
	end)
	Flux.flush()

	expect.eq(draft.text:get(), "10px")
	expect.eq(draft.editing:get(), false)

	-- P0 regression: focus -> external update -> blur without typing follows external value,
	-- never sets editing = true, and never commits stale text!
	draft.focus()
	expect.eq(draft.editing:get(), false, "focus alone does not mark editing")
	backing:set(42)
	Flux.flush()
	expect.eq(draft.text:get(), "42px", "untouched focused draft tracks external updates")
	expect.eq(draft.editing:get(), false, "untouched focused draft never sets editing = true")
	draft.commit()
	Flux.flush()
	expect.eq(commits, { { text = "42px", typed = false } }, "commit receives updated external text with typed = false")
	expect.eq(draft.text:get(), "42px")
	expect.eq(draft.editing:get(), false)

	-- Typing marks dirty & editing, blocks external overwrite while focused, and syncs on commit.
	draft.focus()
	draft.set("99")
	Flux.flush()
	expect.eq(draft.text:get(), "99", "holds preserves typed equivalent text while focused")
	expect.eq(backing:get(), 99, "input updated backing")
	expect.eq(draft.editing:get(), true)

	draft.set("bad")
	Flux.flush()
	expect.eq(draft.text:get(), "bad")
	expect.eq(draft.editing:get(), true)
	backing:set(77)
	Flux.flush()
	expect.eq(draft.text:get(), "bad", "dirty focused field resists external overwrite")

	-- Commit returning true keeps typed text on screen until reset or external change.
	draft.set("keep")
	draft.commit()
	Flux.flush()
	expect.eq(draft.text:get(), "keep", "commit returning true keeps typed text")

	-- Reset restores formatted value and clears editing.
	draft.reset()
	Flux.flush()
	expect.eq(draft.text:get(), "77px")
	expect.eq(draft.editing:get(), false)

	-- Commit returning false snaps back to formatted value.
	draft.focus()
	draft.set("temp")
	draft.commit()
	Flux.flush()
	expect.eq(draft.text:get(), "77px")
	expect.eq(draft.editing:get(), false)

	-- Unfocused external update syncs cleanly; Destroy disposes reactive nodes.
	backing:set(100)
	Flux.flush()
	expect.eq(draft.text:get(), "100px")

	scope:Destroy()
	expect.eq(draft.text:peek(), nil, "Destroy disposes draft.text")
	expect.eq(draft.editing:peek(), nil, "Destroy disposes draft.editing")
	-- Post-destroy methods are safe no-ops.
	draft.focus()
	draft.set("after")
	draft.commit()
	draft.reset()
	draft:Destroy()
end)

test("controllable · draft without commit/holds handles unfocused set and list.toggle edge cases", function()
	const val = Flux.signal("init")
	const simple = Controllable.draft({
		format = function()
			return val:get()
		end,
	})
	Flux.flush()
	simple.set("typed")
	expect.eq(simple.text:get(), "typed")
	expect.eq(simple.editing:get(), true)
	simple.commit()
	Flux.flush()
	expect.eq(simple.text:get(), "init")
	expect.eq(simple.editing:get(), false)
	simple:Destroy()

	-- Multiple toggle without order appends directly.
	expect.eq(Controllable.list.toggle({ "a" }, "b", { multiple = true }), { "a", "b" })
end)

test("controllable · open supports Flux.model two-way binding and deduplicates onOpenChange", function()
	const backing = Flux.signal(false)
	const changes: { boolean } = {}
	const scope, state = Flux.scope(function()
		return Controllable.open({
			open = Flux.model(backing),
			onOpenChange = function(nextOpen: boolean)
				table.insert(changes, nextOpen)
			end,
		})
	end)
	expect.eq(state.open:get(), false, "reads initial model value")

	state.setOpen(true)
	expect.eq(backing:get(), true, "setOpen(true) writes through Flux.model signal")
	expect.eq(state.open:get(), true)
	expect.eq(changes, { true }, "onOpenChange fires once on change")

	state.setOpen(true)
	expect.eq(changes, { true }, "redundant setOpen(true) does not re-fire onOpenChange")

	backing:set(false)
	expect.eq(state.open:get(), false, "external model signal update reflects in open node")

	state.setOpen(true)
	state.setOpen(false)
	expect.eq(backing:get(), false)
	expect.eq(changes, { true, true, false }, "tracks open/close transitions through model")

	scope:Destroy()
	backing:Destroy()
end)
