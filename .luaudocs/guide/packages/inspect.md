---
title: FluxInspect
description: Roblox Instance reflection, explorer adapters, and value codecs for Flux.
outline: deep
sidebar_position: 2
---

# FluxInspect

`FluxInspect` (`kohltastrophe/flux-inspect`) supplies reactive `Instance` reflection, explorer and property adapters, and value codecs built on Flux with zero UI dependencies, so server tools and Studio plugins can use it directly.

```luau
--!strict
const ReplicatedStorage = game:GetService("ReplicatedStorage")
const FluxInspect = require(ReplicatedStorage.FluxInspect)

const tree = FluxInspect.InstanceTree.adapter({
	root = workspace,
	properties = true,
})

const roots = tree.roots:peek()
if roots[1] then
	const props = assert(tree.properties)
	for _, info in props.properties(roots[1].id) do
		print(info.name, FluxInspect.ValueTypes.format(props.get(roots[1].id, info.name), info.type))
	end
end

tree:Destroy()
```

## Installation

`FluxInspect` requires `Flux` (`0.6.0` or newer) beside it.

### Wally

```toml
[dependencies]
Flux = "kohltastrophe/flux@0.6.0"
FluxInspect = "kohltastrophe/flux-inspect@0.6.0"
```

### pesde (Roblox)

```sh
pesde add wally#kohltastrophe/flux
pesde add wally#kohltastrophe/flux-inspect
```

### `.rbxm` and `dist-inspect`

Download `FluxInspect.rbxm` alongside `Flux.rbxm` from **[GitHub Releases](https://github.com/kohltastrophe/flux/releases)** and place both under the same parent (`ReplicatedStorage`), or vendor the `dist-inspect` branch in Rojo.

## Modules

- **`ValueTypes`:** Typed schemas (`ValueType`), parsers and formatters, defaults, NaN-safe equality, component `parts`, bitmask `flagKind`, and orthonormal `ValueTypes.CFrame` helpers.
- **`ExplorerTypes`:** Contracts (`ExplorerNode`, `ExplorerAdapter`, `PropertyInfo`, `PropertyAdapter` typed with `ValueTypes.Value` and `Destroy: ((self: any) -> ())?`), sentinels (`ROOT`, `ATTRIBUTES`, `TAGS`, `GONE`), sorting (`arrange`), multi-selection intersection (`merge`), Studio category grouping (`group`), and `validateAttributeName`.
- **`InstanceTree`:** Live `ExplorerAdapter` (`:Destroy()`; concrete `InstanceTree.Adapter` makes `children`, `search`, `searchAsync`, `searchVersion`, `sort`, `watch`, `watchDelta`, `setSearchPaused`, `onSelect`, and `path` non-optional) over a Roblox `Instance` root using `CollectionService:CreateCollection` for active searches, with synchronous `search(query, options?)` and frame-sliced `searchAsync(query, options?)` (both accepting `SearchOptions` `{ limit?, live? }` and returning `(nodes, capped)`), optional `options.active`, live permission and root-containment checks across `rename`, `move`, `delete`, and `paste`, plus automatic `Destroying` cleanup.
- **`InstanceProperties`:** `ReflectionService`-backed `PropertyAdapter` (`:Destroy()`, typed with `ValueTypes.Value`) with security-isolated caching, capped polling (`WATCH_LIMIT = 20`) with FIFO queue promotion and `Destroying` cleanup, attribute/tag edits, `Parent` write protection, live permission enforcement (`canEdit`, `locked`, `writable`, `readOnly`) across `set`, `setAttribute`, `renameAttribute`, `addTag`, and `removeTag` (bypassed when custom write handlers are provided), and standalone Luau guards.
- **`Flux`:** Package resolution shim re-exporting the shared `Flux` runtime singleton. Import core types (`Node`, `Reactive`, `State`, `Signal`, `Scope`, `Cleanable`, and so on) directly from core `Flux`.

Inline `options.properties` (`true` or options table) inherits `options.canEdit` by default (pass an explicit `canEdit` inside `options.properties` to override it), uses the tree's instance lookup, and pauses/resumes polling when `tree.setActive` toggles. Default writes recheck the target when earlier changes fire listeners. If a later target leaves the tree, the batch can fail after earlier writes have succeeded.

The tree adapter resolves IDs only for instances under its root. Moving an instance outside that root invalidates its ID for edits. A frame-sliced search filters out instances that left the tree while the search was suspended.

Pass the current value as the third argument of `ValueTypes.parse(text, valueType, current)` when text comes from an edit box. Formatted text shows about three decimals, so `parse` keeps the exact value of every part that still reads the same. Float numbers, `Vector2`, and `Vector3` accept `inf` and `-inf` unless `min` or `max` rules them out. `parse` always rejects NaN.

Give `tree.onSelect(ids)` the selected ids whenever the selection changes. A row found only by a search loses its id once the search is cleared, unless it's selected.

See the [`FluxInspect` API reference](/api/FluxInspect) for full module exports, options, and types.
