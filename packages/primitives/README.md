# FluxPrimitives

Headless UI primitives and shared Roblox coordinators for [Flux](https://github.com/kohltastrophe/flux) (`0.7.0`+) in `--!strict` Luau.

Use it directly to build custom game HUDs and Studio plugins without design-system styling, or pair it with a higher-level UI library so dialogs, menus, windows, hotkeys, and touch-safe layers coordinate globally. Release mounted handles with `:Destroy()` and clear a lookup cache with `cache.clear()`.

## Quick Start

```luau
--!strict
const Players = game:GetService("Players")
const ReplicatedStorage = game:GetService("ReplicatedStorage")

const FluxPrimitives = require(ReplicatedStorage.FluxPrimitives)
const Flux = FluxPrimitives.Flux

const gui = Players.LocalPlayer:WaitForChild("PlayerGui"):WaitForChild("ScreenGui")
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

## Modules

- **Core re-export and coordinators:** `Flux` (package resolution shim for Roblox `Core` child, pesde `roblox_packages`, Wally/Rojo sibling, and standalone Luau `@flux`), `LayerHost` portals (`base` through `drag` Z-order tiers, full-bleed `scrim` and `modal`), `WindowManager` (reactive `Entry` fields, auto-`ZIndex`, `attachDrag`), `DismissableLayer` (`anchor` exclusion, pointer-blocking default, `Hotkeys` Escape priority, `.of`), `Overlay` (`hold(open, attach)`, `modal(open, surface, opts)`, `whenGone`, float/group coordination), `Focus` (`scope`, `within`, `roving` with optional reactive `items` and hold-repeat, `blankSelectionImage`, `.scopeOf`/`.withinOf`/`.rovingOf`), `CoreGui` (`hide({ resetButton = true, when = ... })`, `setResetCallback`, `TextChatService` chat hiding), `TouchControls` (reactive `areas`/`keyboard` nodes + `areasFor`/`keyboardFor`), `Hotkeys` (reactive `combo`, `entries` node, `willHandle`, `InputBinding` bridge helpers), and `Ticker` (anchor-optional `frame(fn, opts?)`, `render(fn, opts?)`, `every(interval, fn, opts?)`).
- **Interaction, pointer, and layout:** `Pressable` (supports any `GuiObject`, inline `hitArea = "auto" | "compact" | number`, cross-device `onLongPress`, `Pressable.secondary`, and ambient `Pressable.provide` config), `Interact` (`hover`, `press`, `selected`, `focused`), `Input`, `Pointer` (`UIScale`-aware `SLOP`), `Drag` (`Drag.new(element, opts?)`, auto-bound `Position`/`udim2`, box-edge `snap`, `.of`), `Swipe` (mouse enabled by default, `UIScale`-normalized deltas), `Adjust` (`slider`, `pad`, `drag` passing `(ratio, offset, screenPos)`, `keys` with hold-repeat), `Popper` (`Popper.new`, `Popper.compute`, `.of`, lazy `anchorVisible`), `Geometry`, `LayoutReady`, `Virtualizer` (`Virtualizer.new`, `Virtualizer.each`, `.of`, non-nil pooled `index`, `size` for uniform O(1) rows or `rowSize` for variable heights), `Visible` (`new`, `now`, `onScreen`, `clipRect`, `inClip`, `clipped`, `once`), and `TextMeasure` (`bounds`, `guess`, `peek`, `node`, `width`, `maxWidth`, `from`, `Enum.Font` support, `clear`).
- **Headless state and handles:** `Controllable` (zero-turbofish `value`, `field`, `open`, `draft` with `attach(textBox)` & `textBox`, generic `list<T>`), `Handles` (`new`, `isEmpty`, `forEach`, `clear`, `onDestroying`), and `LookupCache` (`get`, `read`, `set`, `fetch`, `once`, scope-owned `watch` and `keep`).

See the [`FluxPrimitives` API reference](https://flux.kohl.gg/api/FluxPrimitives) for full module exports, options, and types.

## Installation

FluxPrimitives requires `Flux` (`0.7.0` or newer) beside it:

- **Wally:** Add `FluxPrimitives = "kohltastrophe/flux-primitives@0.7.0"` and `Flux = "kohltastrophe/flux@0.7.0"` to `wally.toml`.
- **pesde (Roblox):** Install the Wally packages directly:
  ```sh
  pesde add wally#kohltastrophe/flux
  pesde add wally#kohltastrophe/flux-primitives
  ```
- **Rojo, `dist-primitives`, or `.rbxm`:** Download `FluxPrimitives.rbxm` beside `Flux.rbxm` from [Releases](https://github.com/kohltastrophe/flux/releases), or pull the `dist-primitives` branch into your Rojo tree under the same parent as `Flux` (such as `ReplicatedStorage`).

## Development

Run commands from the `flux` repository root:

| Task | Command |
| :--- | :--- |
| Fetch pinned sert toolkit and engine types | `python3 tools/sert.py --root packages/primitives fetch` |
| Run lint, type checks, and audits | `python3 tools/sert.py --root packages/primitives lint` |
| Run headless unit specs | `python3 tools/sert.py --root packages/primitives run` |
| Check headless line coverage | `python3 tools/sert.py --root packages/primitives run --coverage && python3 tools/sert.py --root packages/primitives coverage --min 90` |
| Run Studio UI suite | `python3 tools/sert.py --root packages/primitives studio --suite ui` |
| Stage and build `.rbxm` package | `rm -rf /tmp/flux-primitives-stage && python3 .github/scripts/stage_roblox_pkg.py --package packages/primitives --out /tmp/flux-primitives-stage --smoke && rojo build /tmp/flux-primitives-stage/default.project.json --output FluxPrimitives.rbxm` |

## License

MIT. See [LICENSE.md](https://github.com/kohltastrophe/flux/blob/main/packages/primitives/LICENSE.md).
