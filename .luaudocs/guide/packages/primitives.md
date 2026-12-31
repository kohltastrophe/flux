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
					anchor = button,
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

`Adjust.slider` connects pointer drag, keyboard arrows, Home/End, PageUp/PageDown, and gamepad stepping to a track in one call:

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
	FluxPrimitives.Adjust.slider(track, {
		value = Flux.model(value),
		step = 0.05,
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
- **Layer, focus & window coordination:** `LayerHost` portals (`base` through `drag` Z-order tiers, full-bleed `scrim` and `modal`), `DismissableLayer` (`anchor` exclusion, `.of`), `Overlay` (`hold(open, attach)`, `modal(open, surface, opts)`, `whenGone`), `WindowManager` (reactive `Entry` fields, auto-`ZIndex`, `attachDrag`), `Focus` (`scope`, `within`, `roving`, `blankSelectionImage`, `.scopeOf`/`.withinOf`/`.rovingOf`), `CoreGui` (`hide({ resetButton = true, when = ... })`, `setResetCallback`, `TextChatService`), `TouchControls` (`areas`/`keyboard` nodes + `areasFor`/`keyboardFor`), `Hotkeys` (reactive `combo`, `entries` node, `InputBinding` helpers), and `Ticker` (`frame(fn, opts?)`, `render(fn, opts?)`, `every(interval, fn, opts?)`).
- **Interaction & layout:** `Pressable` (any `GuiObject`, inline `hitArea = "auto" | "compact" | number`, `onLongPress`, `Pressable.secondary`, and ambient `Pressable.provide`), `Interact` (`hover`, `press`, `selected`, `focused`), `Input`, `Pointer`, `Drag` (`Drag.new(element, opts?)`, auto-bound `Position`/`udim2`, `.of`), `Swipe`, `Adjust` (`slider`, `pad`, `drag`, `keys`), `Popper` (`Popper.new`, `Popper.compute`, `.of`, lazy `anchorVisible`), `Geometry`, `LayoutReady`, `Virtualizer` (`Virtualizer.new`, `Virtualizer.each`, `.of`, `size` for uniform O(1) height or `rowSize` for variable per-row height, `maxPool`), `Visible` (`new`, `now`, `onScreen`, `clipRect`, `inClip`, `clipped`, `once`), and `TextMeasure` (`from`, `Enum.Font`, `maxWidth` with mixed `string | TextMeasureEntry` arrays).
- **Headless state & handles:** `Controllable` (`value`, `field`, `open`, `draft` with `attach(textBox)` & `textBox`, generic `list<T>`), `Handles` (`new`, `isEmpty`, `forEach`, `clear`, `onDestroying`), and `LookupCache` (`get`, `read`, `set`, `fetch`, `once`, `watch`, `keep`).

Give `Virtualizer.new` or `Virtualizer.each` exactly one sizing option: `size` for uniform rows or `rowSize` for variable heights. Pooled rows keep their last valid `number` in `index: Flux.Node<number>` while hidden so row bindings need no `nil` checks. Pass `key` to keep the view anchored when rows above it arrive, leave, or change height. Destroy the mounted handle with `:Destroy()`.

`cache.fetch(key, finder)` returns a cached hit immediately or deduplicates concurrent misses and caches a non-nil result, whereas `cache.once(key, finder)` deduplicates concurrent calls without caching. `cache.read(key)` subscribes the active `Flux.computed` or `Flux.effect` to updates on `key` and pins it while observed. `cache.keep(key)` pins an entry against LRU eviction and auto-cleans with the active Flux scope.

## Strict field names and shortcut bindings

For `Controllable.field(props, "checked", false)`, declare at least one of `checked`, `defaultChecked`, or `onCheckedChange` in the props type. Each declared field must be compatible with the boolean fallback. Use a literal key so Luau can check the fields together. For a dynamic key, resolve the props first and pass them to `Controllable.value`.

`Hotkeys.bind(combo, callback, options?)` accepts a static or reactive `combo` (`string | { string }` or `Flux.Reactive`), re-indexing live as a shortcut signal changes and updating `Hotkeys.entries` for live shortcut sheets. Each active `binding.combos` snapshot and its `held` list are frozen. `Hotkeys.parse` rejects empty keys; unknown key names require Roblox to validate them.

See the [`FluxPrimitives` API reference](/api/FluxPrimitives) for full module exports, options, and types.

