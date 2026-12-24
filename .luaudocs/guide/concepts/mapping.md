---
title: Mapping
description: Efficiently rendering and updating dynamic lists in Flux.
outline: deep
sidebar_position: 12
---

# Mapping

Mapping over a reactive array inside a plain Computed or property binding rebuilds every Instance whenever a single item changes. **`Flux.forValue`**, **`Flux.forKey`**, and **`Flux.forIndex`** cache mapped elements in per-item child [Scopes](/guide/concepts/scopes) and update only the entries that changed.

| Helper | Keyed By | Mapper Signature | Best For |
| :--- | :--- | :--- | :--- |
| **`Flux.forValue(list, fn, fallback?)`** | Item identity (`value`) | `(index: () -> number, value: T)` | Unique object references or instances that reorder, insert, or remove |
| **`Flux.forKey(list, keyOf, fn, fallback?)`** | `keyOf(item)` | `(index: () -> number, item: () -> T)` | Immutable records or snapshots keyed by a stable ID (`item.id`, `userId`) |
| **`Flux.forIndex(list, fn, fallback?)`** | Array index (`number`) | `(index: number, item: () -> T)` | Primitive values (strings, numbers) or fixed-slot lists |

Place the returned node at a numeric index inside [`Flux.new`](/guide/roblox/creation) or [`Flux.edit`](/guide/roblox/hydration) to bind its results as children.

## `Flux.forValue` (Keyed by Value)

`Flux.forValue` caches each mapped subtree by its **item value**. When an array is sorted or an item shifts position, its Instance stays mounted and its `index` node updates in place:

```luau
const players = Flux.signal({
	{ id = 1, name = "Kohl" },
	{ id = 2, name = "Geed" },
})

const list = Flux.new "Frame" {
	Flux.list({ gap = 4 }),

	Flux.forValue(players, function(index, player)
		return Flux.new "TextLabel" {
			Text = player.name,
			LayoutOrder = index, -- updates reactively when the item moves
			Size = UDim2.new(1, 0, 0, 30),
		}
	end),
}
```

Values in `forValue` must be **unique** (duplicate values share one entry). Bind `LayoutOrder = index` on the returned `GuiObject` so Roblox's layout container reorders existing instances visually when their array position changes.

## `Flux.forKey` (Keyed by Function)

When a server snapshot or immutable update replaces `{ id = 1, score = 10 }` with a fresh `{ id = 1, score = 20 }` table, `forValue` sees a new table reference and rebuilds that row. `Flux.forKey(list, keyOf, fn)` keys each entry by `keyOf(item)` instead. It keeps the row's Instance mounted and updates both `index` (`() -> number`) and `item` (`() -> T`) in place:

```luau
type Entry = { userId: number, name: string, score: number }

const leaderboard = Flux.signal({
	{ userId = 101, name = "Kohl", score = 40 },
	{ userId = 202, name = "Geed", score = 35 },
} :: { Entry })

const board = Flux.new "Frame" {
	Flux.list({ gap = 4 }),

	Flux.forKey(
		leaderboard,
		function(entry: Entry)
			return entry.userId
		end,
		function(index: () -> number, entry: () -> Entry)
			return Flux.new "TextLabel" {
				LayoutOrder = index,
				Size = UDim2.new(1, 0, 0, 30),
				Text = function()
					const current = entry()
					return `#{index()} {current.name}: {current.score}`
				end,
			}
		end
	),
}
```

For a scrolling list, such as a shop, put it in a `ScrollingFrame` with `CanvasSize = UDim2.new()` and `AutomaticCanvasSize = Enum.AutomaticSize.Y`. Past about 50 to 100 rows, use [`FluxPrimitives.Virtualizer`](/guide/packages/primitives), which only creates the rows on screen.

Keys returned by `keyOf` must be unique across the list. If `keyOf(item)` returns `nil`, Flux falls back to keying that entry by `item` itself.

## `Flux.forIndex` (Keyed by Index)

`Flux.forIndex` caches each mapped subtree by its **numeric slot**. When the item at index `1` changes, the Instance at slot `1` stays mounted and its `item` node updates.

```luau
const tags = Flux.signal({ "Admin", "VIP", "Tester" })

const tagList = Flux.new "Frame" {
	Flux.list({ gap = 4 }),

	Flux.forIndex(tags, function(index, tag)
		return Flux.new "TextLabel" {
			Name = `Slot_{index}`,
			Text = tag, -- () -> string: updates in place when tags()[index] changes
			Size = UDim2.new(1, 0, 0, 30),
		}
	end),
}
```

All three mappers run their callback untracked once per entry and destroy that entry's child scope plus any returned `Instance` (including raw `Instance.new` values returned directly) when the item, key, or slot leaves the array. Non-Instance values or plain tables returned by `fn` are never auto-disposed. For `O(1)` single-item selection across a mapped list, pair mapping with [`Flux.selector`](/guide/concepts/selectors).

## Empty-List Fallback

Pass an optional trailing `fallback` function (`() -> F`) to render placeholder content whenever `list` is an empty table (`{}`) or `nil`:

```luau
const items = Flux.signal({} :: { string })

const container = Flux.new "Frame" {
	Flux.list({ gap = 4 }),

	Flux.forIndex(items, function(_index, item)
		return Flux.new "TextLabel" { Text = item }
	end, function()
		return Flux.new "TextLabel" { Text = "Nothing here yet." }
	end),
}
```

The fallback occupies index `1`, even when the input uses string keys.

`fallback` runs untracked inside its own child [Scope](/guide/concepts/scopes) when `list` becomes empty or `nil` and stays cached across repeated empty updates. As soon as items arrive, Flux disposes the fallback scope automatically and swaps in the mapped elements.
