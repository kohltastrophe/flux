---
title: Stores
description: Managing deeply reactive, nested tables and arrays in Flux.
outline: deep
sidebar_position: 6
---

# Stores

While a [Signal](/guide/concepts/signals) tracks a single value as a unit, **`Flux.store`** wraps a nested table in a deep proxy that tracks each read key, nested sub-table, and array length independently.

```luau
const state = Flux.store({
	player = {
		name = "Guest",
		health = 100,
		inventory = { "Sword", "Shield" },
	},
	settings = {
		volume = 0.5,
	},
})

Flux.effect(function()
	print(`Health: {state.player.health}`)
end)

state.player.health -= 10 -- The health effect runs on the next frame
state.settings.volume = 0.8 -- Does NOT wake the health effect
```

## Creating a Store

Call `Flux.store(initialTable)` with a plain Luau table. Per-key signal nodes and nested proxies allocate lazily on first access. Values that already have metatables (such as Flux nodes or class instances) stay untouched.

You can read a missing key in a computed value. For example, `Flux.computed(function() return state.player.nickname or state.player.name end)` tracks `nickname` even while it is absent. When a separate effect stops reading that key, the lazy computation keeps its cached result. Setting `state.player.nickname` invalidates the cache on the next read. The store holds the missing key's signal weakly so it can be collected when the last reader goes away.

## Arrays and Iteration

Iterating over a store (`for k, v in store.list do`) or reading `#store.list` subscribes the running computation to structural changes on that table level. To render a store array into UI children without rebuilding unchanged rows, pass `function() return store.list end` to [`Flux.forKey`](/guide/concepts/mapping#flux-forkey-keyed-by-function) or [`Flux.forValue`](/guide/concepts/mapping#flux-forvalue-keyed-by-value).

> [!CAUTION] Luau table.*, pairs, and ipairs Bypass Store Proxies
> Luau's `table.*` library (`insert`, `remove`, `concat`, `sort`, `find`, `move`, `unpack`, `clone`, `clear`), `pairs()`, and `ipairs()` bypass proxy metatables. Iterate with generalized `for k, v in store.list do`, mutate store arrays with `Flux.Store.insert(arr, [pos,] value)`, `Flux.Store.remove(arr, pos?)`, and `Flux.Store.move`, and unwrap via `Flux.Store.unwrap` before calling `table.concat` or `HttpService:JSONEncode`:

```luau
const Store = Flux.Store

Flux.effect(function()
	const count = #state.player.inventory -- subscribes to array changes
	print(`Items ({count}): {table.concat(Store.unwrap(state.player.inventory), ", ")}`)
end)

Store.insert(state.player.inventory, "Potion") -- appends and notifies
Store.move(state.player.inventory, 1, 3)       -- moves index 1 to 3 in one tracked step
const last = Store.remove(state.player.inventory)
```

Plain assignment works for swaps too. Both rows stay live, so list UI moves them instead of rebuilding them:

```luau
const quests = Flux.store({ { name = "Find the key" }, { name = "Open the gate" } })
quests[1], quests[2] = quests[2], quests[1]
```

A row you take out stays usable until the next flush. If it isn't back in a store by then, Flux destroys its proxy, even if a variable still points to it. Put a row back in the same frame, or insert a new table.

To sort or reorder a long list, pass the rows in their new order to [`Flux.Store.reconcile(rows, order)`](#reconciling-snapshots). Assigning thousands of rows one index at a time makes Flux search the list for each one.

## Reconciling Snapshots

When a fresh snapshot arrives from a `RemoteEvent` or `DataStore`, assigning the whole table would fire every key. `Flux.Store.reconcile(target, snapshot, key?)` diffs `snapshot` into `target` in place. Flux reuses unchanged nested proxies. If two paths share a table and their new values diverge, Flux separates the paths so one update cannot overwrite the other. This also applies when the snapshot includes live rows from the same store. Swapping `a` and `b` with `Flux.Store.reconcile(rows, { b, a })` keeps both rows and their subscribers. Moving a live row between keyed lists in one reconciliation also preserves its subscribers, even if you haven't read the destination list yet.

```luau
-- Only `health` changed, so `name` and `settings.volume` observers stay asleep
Flux.Store.reconcile(state, {
	player = { name = "Guest", health = 80, inventory = { "Sword", "Shield" } },
	settings = { volume = 0.5 },
})
```

For arrays of objects that reorder or insert in the middle, pass an identity field name (such as `"id"`) as the third argument so `reconcile` matches array items by key instead of position:

```luau
Flux.Store.reconcile(leaderboardStore, serverSnapshot, "userId")
```

## Unwrapping a Store

Roblox APIs like `DataStoreService:SetAsync` or `HttpService:JSONEncode` expect raw tables instead of metatable proxies. Call `Flux.Store.unwrap(store)` for an untracked, plain-table view:

```luau
const rawTable = Flux.Store.unwrap(state)
PlayerDataStore:SetAsync(tostring(userId), rawTable)
```

## Destroying a Store

A store created inside a [`Flux.scope`](/guide/concepts/scopes) tears down automatically when the scope is destroyed (or via [`Flux.dispose(store)`](/guide/concepts/scopes#disposing-by-hand-with-flux-dispose)). To tear down an unowned store manually, call `Flux.Store.Destroy(store)`:

```luau
Flux.Store.Destroy(state)
```

If two stores hold the same table, it stays live as long as the other store has already read it.

## Store vs. Signal

| | `Flux.signal(table)` | `Flux.store(table)` |
| :--- | :--- | :--- |
| **Granularity** | Whole table | Per-key and per-level |
| **Read / write syntax** | `state().health` / `state:set(newTable)` | `state.health` / `state.health = 90` |
| **Nested tables & arrays** | Not tracked individually | Lazily proxied and tracked |
| **Best for** | Small immutable records replaced as a unit | Nested state trees, player data, inventories |
