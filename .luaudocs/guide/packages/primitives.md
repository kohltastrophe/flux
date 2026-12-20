---
title: FluxPrimitives
description: Headless UI primitives and global coordinators for Flux.
outline: deep
sidebar_position: 1
---

# FluxPrimitives

`FluxPrimitives` (`kohltastrophe/flux-primitives`) provides headless interaction primitives, shared layer and focus coordinators, and input handlers built on Flux. Because core `Flux` stays minimal, interaction state and UI coordination live here.

```luau
--!strict
const ReplicatedStorage = game:GetService("ReplicatedStorage")
const FluxPrimitives = require(ReplicatedStorage.FluxPrimitives)
const Flux = FluxPrimitives.Flux

const function ActionButton(label: string, onPress: () -> ()): TextButton
	const button = Flux.new "TextButton" {
		Size = UDim2.fromOffset(140, 40),
		Text = label,
	}
	FluxPrimitives.Pressable.new(button, { onPress = onPress })
	return button
end
```

## Installation

`FluxPrimitives` requires `Flux` (`0.6.0` or newer) beside it so both packages share one reactive runtime.

### Wally

```toml
[dependencies]
Flux = "kohltastrophe/flux@0.6.0"
FluxPrimitives = "kohltastrophe/flux-primitives@0.6.0"
```

### pesde (Roblox)

```sh
pesde add wally#kohltastrophe/flux
pesde add wally#kohltastrophe/flux-primitives
```

### `.rbxm` and `dist-primitives`

Download `FluxPrimitives.rbxm` alongside `Flux.rbxm` from **[GitHub Releases](https://github.com/kohltastrophe/flux/releases)** and place both under the same parent (`ReplicatedStorage`), or vendor the `dist-primitives` branch in Rojo.

## Module Overview

- **Core re-export:** `Flux` (shared reactive singleton). Import `Node`, `Reactive`, `State`, `Signal`, and `Portal` from core Flux.
- **Layer, focus & window coordination:** `LayerHost` portals (`base` through `drag` Z-order tiers), `DismissableLayer`, `Overlay` modal stacks, `WindowManager`, `Focus` (`scope`, `within`, `roving`, `blankSelectionImage`), `CoreGui` (`hide({ resetButton = true })`, `TextChatService`), `TouchControls`, `Hotkeys` (with `InputBinding` helpers), and `Ticker`.
- **Interaction & layout:** `Pressable` (with `Pressable.secondary`, lazy `hitArea`, and ambient `Pressable.provide`), `Interact` (`hover`, `press`, `selected`, `focused`), `Input`, `Pointer`, `Drag`, `Swipe`, `Adjust`, `Popper` (with lazy `anchorVisible`), `Geometry`, `LayoutReady`, `Virtualizer` (`size` for uniform O(1) height, `rowSize` for variable per-row height, `maxPool`, `VirtualizerMountOptions`), `Visible` (`new`, `now`, `onScreen`, `clipRect`, `inClip`, `clipped`, `once`), and `TextMeasure` (`maxWidth` with mixed `string | TextMeasureEntry` arrays that merge per-entry `options` field-by-field onto shared `options`).
- **Headless state & handles:** `Controllable` (`value`, `field`, `open` accepting `Flux.Model<boolean>` and `Flux.Model<boolean?>`, `draft`, `list`), `Handles`, and `LookupCache`.

Give `Virtualizer.mount` exactly one sizing option. Use `size` for uniform rows or `rowSize` for variable heights. Destroy the mounted handle with `:Destroy()`.

Concurrent calls to `cache.once(key, finder)` share a result. For a `FluxPrimitives.LookupCache<string, number>`, each key must be a string and each finder must return `number?`. `cache.keep(key)` pins an entry against LRU eviction, registers automatic cleanup with the active Flux scope if present, and returns an idempotent release callback. Call `cache.clear()` to drop cached values. Call the stop function returned by `cache.watch` to unsubscribe outside a scope.

## Strict field names and shortcut bindings

For `Controllable.field(props, "checked", false)`, declare at least one of `checked`, `defaultChecked`, or `onCheckedChange` in the props type. Each declared field must be compatible with the boolean fallback. Use a literal key so Luau can check the fields together. For a dynamic key, resolve the props first and pass them to `Controllable.value`.

`Hotkeys.bind` freezes `binding.combos`, each combo, and its `held` list. Destroy the binding and create another to change the shortcut. `Hotkeys.parse` rejects empty keys. Unknown key names require Roblox to validate them.

See the [`FluxPrimitives` API reference](/api/FluxPrimitives) for full module exports, options, and types.
