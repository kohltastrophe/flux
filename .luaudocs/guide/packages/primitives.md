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

- **Core re-export:** `Flux` (shared reactive singleton and exported core types).
- **Layer, focus & window coordination:** `LayerHost` portals (`base` through `drag` Z-order tiers), `DismissableLayer`, `Overlay` modal stacks, `WindowManager`, `Focus` (`scope`, `within`, `roving`, `blankSelectionImage`), `CoreGui` (`hide({ resetButton = true })`, `TextChatService`), `TouchControls`, `Hotkeys` (with `InputBinding` helpers), and `Ticker`.
- **Interaction & layout:** `Pressable` (with `Pressable.secondary`, lazy `hitArea`, and ambient `Pressable.provide`), `Interact` (`hover`, `press`, `selected`, `focused`), `Input`, `Pointer`, `Drag`, `Swipe`, `Adjust`, `Popper` (with lazy `anchorVisible`), `Geometry`, `LayoutReady`, `Virtualizer` (`size` for uniform O(1) height, `rowSize` for variable per-row height, `maxPool`), `Visible` (`new`, `now`, `onScreen`, `clipRect`, `inClip`, `clipped`, `once`), and `TextMeasure` (`maxWidth` with string or `{ text, options }` entries).
- **Headless state & handles:** `Controllable` (`value`, `field`, `open`, `draft`, `list`), `Handles`, and `LookupCache`. Every stateful handle exposes `:Destroy()` (`Flux.Cleanable`).

See the [`FluxPrimitives` API reference](/api/FluxPrimitives) for full module exports, options, and types.
