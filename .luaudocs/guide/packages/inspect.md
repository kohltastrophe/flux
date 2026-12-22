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
	const props = tree.properties :: FluxInspect.PropertyAdapter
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
- **`ExplorerTypes`:** Contracts (`ExplorerNode`, `ExplorerAdapter`, `PropertyInfo`, `PropertyAdapter`), sentinels (`ROOT`, `ATTRIBUTES`, `TAGS`, `GONE`), sorting (`arrange`), multi-selection intersection (`merge`), Studio category grouping (`group`), and `validateAttributeName`.
- **`InstanceTree`:** Live `ExplorerAdapter` (`:Destroy()`) over a Roblox `Instance` root using `CollectionService:CreateCollection` for active searches, with synchronous `search(query)` and frame-sliced `searchAsync(query)`, plus automatic `Destroying` cleanup.
- **`InstanceProperties`:** `ReflectionService`-backed `PropertyAdapter` (`:Destroy()`) with security-isolated caching, capped polling (`WATCH_LIMIT = 20`) with automatic slot eviction, attribute/tag edits, `Parent` write protection, default write enforcement of `locked`, `writable`, and `canEdit` (bypassed when custom write handlers are provided), and standalone Luau guards.
- **`Flux`:** Package resolution shim re-exporting the shared `Flux` singleton and core types (`Datatypes`, `Node`, `Reactive`, `Signal`, `State`, `Scope`, `Owner`, `Cleanable`, `ClockPhase`, `ClockSlot`, `Namespace`).

See the [`FluxInspect` API reference](/api/FluxInspect) for full module exports, options, and types.
