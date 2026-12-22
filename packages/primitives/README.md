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

## Modules

- **Core re-export and coordinators:** `Flux` (package resolution shim for Roblox `Core` child, pesde `roblox_packages`, Wally/Rojo sibling, and standalone Luau `@flux`), `LayerHost` portals (`base` through `drag` Z-order tiers), `WindowManager`, `DismissableLayer`, `Overlay` modal and float coordination, `Focus` (`scope`, `within`, `roving`, `blankSelectionImage`), `CoreGui` (`hide({ resetButton = true })`, `TextChatService` chat hiding), `TouchControls`, `Hotkeys` (with `InputBinding` bridge helpers), and `Ticker`.
- **Interaction, pointer, and layout:** `Pressable` (with `Pressable.secondary`, lazy `hitArea`, and ambient `Pressable.provide` config), `Interact` (`hover`, `press`, `selected`, `focused`), `Input`, `Pointer`, `Drag`, `Swipe`, `Adjust`, `Popper` (with lazy `anchorVisible`), `Geometry`, `LayoutReady`, `Virtualizer` (`size` for uniform O(1) rows, `rowSize` for variable heights, `maxPool`, `VirtualizerMountOptions`), `Visible` (`new`, `now`, `onScreen`, `clipRect`, `inClip`, `clipped`, `once`), and `TextMeasure` (`bounds`, `guess`, `peek`, `node`, `width`, `maxWidth` accepting mixed `string | TextMeasureEntry` arrays with merged per-entry options, `clear`).
- **Headless state and handles:** `Controllable` (`value`, `field`, `open` accepting `Flux.Model<boolean>` and `Flux.Model<boolean?>`, `draft`, `list`), `Handles`, and `LookupCache` (with scope-owned `watch` and `keep`).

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
