---
title: Selectors
description: O(1) keyed selection for large reactive lists in Flux.
outline: deep
sidebar_position: 13
---

# Selectors

In a 500-row list where one row is highlighted, having every row read `selectedId() == row.id` wakes all 500 bindings on every selection change. **`Flux.selector(source, equals?)`** cuts single-item selection down to **`O(1)`** so only the row losing selection and the row gaining it re-run.

```luau
type Row = { id: number, label: string }

const rows = Flux.signal({
	{ id = 1, label = "Sword" },
	{ id = 2, label = "Shield" },
	{ id = 3, label = "Potion" },
} :: { Row })

const selectedId = Flux.signal(1)
const isSelected = Flux.selector(selectedId)

const list = Flux.new "Frame" {
	Flux.list({ gap = 4 }),

	Flux.forKey(
		rows,
		function(row: Row)
			return row.id
		end,
		function(index: () -> number, row: () -> Row)
			const id = Flux.raw(row).id
			return Flux.new "TextButton" {
				LayoutOrder = index,
				Text = function()
					return row().label
				end,
				BackgroundColor3 = function()
					return if isSelected(id)
						then Color3.fromRGB(80, 140, 255)
						else Color3.fromRGB(40, 40, 45)
				end,
				Activated = function()
					selectedId:set(id)
				end,
			}
		end
	),
}
```

## Creating a Selector

Call `Flux.selector(source, equals?)` where `source` is a reactive Node, a getter function `() -> S`, or a plain value. A 1-argument `Flux.selector(selectedId)` infers `Flux.Selector<Unwrap<S>>` directly from `source`, while a 2-argument `equals` matcher infers `K` from its second parameter. Created inside a [`Flux.scope`](/guide/concepts/scopes), the selector cleans up automatically when the scope is destroyed.

## Reading a Selection

Call `isSelected(key)` (or `isSelected:get(key)`) inside a [Computed](/guide/concepts/computeds), [Effect](/guide/concepts/effects), or property binding to subscribe **only** to whether `key` matches `source`.

```luau
const active = isSelected(42) -- true when selectedId() == 42
```

Per-key boolean nodes allocate lazily when a key is read inside a reactive context and release automatically once no reaction observes that key. Calling `isSelected(key)` outside a reactive context runs a direct comparison with zero node allocation.

## Custom Matchers

Pass a custom `equals(sourceValue, key)` comparator as the second argument when selection is a predicate instead of `==`:

```luau
const range = Flux.signal({ min = 2, max = 5 })

const inRange = Flux.selector(range, function(value, key: number)
	return key >= value.min and key <= value.max
end)
```

The default `==` path updates at most **two** per-key nodes per change (`O(1)`). Keys compared by value, such as `Vector3` or `Color3`, are the exception. For those, and with a custom comparator, Flux re-tests every currently observed key on each source change (`O(observed keys)`).

## Cleaning Up

A selector created inside a [`Flux.scope`](/guide/concepts/scopes) tears down with the scope. To tear down a standalone selector manually, call `isSelected:Destroy()` (or `Flux.dispose(isSelected)`).
