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
	FluxPrimitives.Pressable.new(button, {
		onPress = function()
			onPress()
		end,
	})
	return button
end
```

### Example: Popover {#popover}

A button that opens a panel above other UI. Pressing outside it, or Escape, closes it:

```luau
const open = Flux.signal(false)

const _unmount = Flux.mount(function()
	const button = Flux.new("TextButton")({ Text = "Menu", Size = UDim2.fromOffset(120, 36) })
	FluxPrimitives.Pressable.new(button, {
		onPress = function()
			open:set(not open:peek())
		end,
	})
	return {
		button,
		FluxPrimitives.LayerHost.portal(
			"popover",
			Flux.show(open, function()
				const panel = Flux.new("Frame")({ Size = UDim2.fromOffset(200, 120) })
				FluxPrimitives.DismissableLayer.new(panel, {
					inside = { button },
					onDismiss = function()
						open:set(false)
					end,
				})
				return panel
			end)
		),
	}
end, gui)
```

### Example: Slider {#slider}

`Adjust.drag` reports the pointer while someone drags a track, with a mouse or by touch:

```luau
const function Slider(value: Flux.State<number>): Frame -- from 0 to 1
	const track = Flux.new "Frame" {
		Size = UDim2.fromOffset(200, 16),
		Flux.new "Frame" {
			BackgroundColor3 = Color3.fromRGB(0, 120, 255),
			Size = function()
				return UDim2.fromScale(value(), 1)
			end,
		},
	}
	FluxPrimitives.Adjust.drag({
		targets = { track },
		area = track,
		onMove = function(position)
			const offset = position.X - track.AbsolutePosition.X
			value:set(math.clamp(offset / track.AbsoluteSize.X, 0, 1))
		end,
	})
	return track
end
```

## Installation

`FluxPrimitives` requires `Flux` (`0.7.0` or newer) beside it so both packages share one reactive runtime.

### Wally

```toml
[dependencies]
Flux = "kohltastrophe/flux@0.7.0"
FluxPrimitives = "kohltastrophe/flux-primitives@0.7.0"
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

Give `Virtualizer.mount` exactly one sizing option. Use `size` for uniform rows or `rowSize` for variable heights. Pass `key` to keep the view on its first row when rows above it arrive, leave, or change height. It needs a `count` that reads the list, such as `function() return #rows:get() end`, so a reorder that keeps the same length still updates. Destroy the mounted handle with `:Destroy()`.

Concurrent calls to `cache.once(key, finder)` share a result, but it is not cached until you pass it to `cache.set`. For a `FluxPrimitives.LookupCache<string, number>`, each key must be a string and each finder must return `number?`. `cache.keep(key)` pins an entry against LRU eviction, registers automatic cleanup with the active Flux scope if present, and returns an idempotent release callback. Call `cache.clear()` to drop cached values. Call the stop function returned by `cache.watch` to unsubscribe outside a scope.

## Strict field names and shortcut bindings

For `Controllable.field(props, "checked", false)`, declare at least one of `checked`, `defaultChecked`, or `onCheckedChange` in the props type. Each declared field must be compatible with the boolean fallback. Use a literal key so Luau can check the fields together. For a dynamic key, resolve the props first and pass them to `Controllable.value`.

`Hotkeys.bind` freezes `binding.combos`, each combo, and its `held` list. Destroy the binding and create another to change the shortcut. `Hotkeys.parse` rejects empty keys. Unknown key names require Roblox to validate them.

See the [`FluxPrimitives` API reference](/api/FluxPrimitives) for full module exports, options, and types.
