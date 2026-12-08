---
title: FluxPrimitives
description: Headless UI primitives, global coordinators, and text formatters for Flux.
outline: deep
sidebar_position: 1
---

# FluxPrimitives

`FluxPrimitives` (`kohltastrophe/flux-primitives`) provides headless interaction primitives, shared layer and focus coordinators, input handlers, and text formatters built on Flux. Because core `Flux` stays minimal, interaction state and UI coordination live here.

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
Flux = "kohltastrophe/flux@0.5.2"
FluxPrimitives = "kohltastrophe/flux-primitives@0.5.2"
```

### pesde (Roblox)

```sh
pesde add wally#kohltastrophe/flux
pesde add wally#kohltastrophe/flux-primitives
```

### `.rbxm` and `dist-primitives`

Download `FluxPrimitives.rbxm` alongside `Flux.rbxm` from **[GitHub Releases](https://github.com/kohltastrophe/flux/releases)** and place both under the same parent (`ReplicatedStorage`), or vendor the `dist-primitives` branch in Rojo.

## Module Overview

- **Core re-export:** `Flux` (shared reactive singleton and exported core types).
- **Layer & window coordination:** `LayerHost` portals (`base` through `drag` Z-order tiers), `DismissableLayer`, `Overlay` modal stacks, `WindowManager`, `FocusScope`, `CoreGui` (`hide({ resetButton = true })`), `TouchControls`, `Hotkeys`, `Secondary`, `Ticker`, and `UserLookup`.
- **Interaction & layout:** `Pressable` (with ambient `Pressable.provide`), `Interact` (`hover`, `press`, `selected`, `focused`), `Input`, `Pointer`, `Drag`, `Swipe`, `Adjust`, `FocusWithin`, `RovingFocus`, `Popper`, `Geometry`, `LayoutReady`, `Virtualizer` (`size` for uniform O(1) height, `rowSize` for variable per-row height), `Visible`, and `TextMeasure`.
- **Headless state & formatters:** `Controllable`, `Variants`, `Draft`, `DateMath`, `Fuzzy`, `Handles`, `LookupCache`, `FrameBudget`, `ValueList`, and `Format` (`Duration`, `Number`, `Relative`, `Rich`, `TimeOfDay`). Every stateful handle exposes `:Destroy()` (`Flux.Cleanable`).

See the [`FluxPrimitives` API reference](/api/FluxPrimitives) for full module exports, options, and types.
