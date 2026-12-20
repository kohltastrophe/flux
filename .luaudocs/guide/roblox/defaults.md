---
title: Defaults
description: The default property overrides Flux applies to newly created instances.
outline: deep
sidebar_position: 3
---

# Defaults

`Flux.new` applies default property overrides right after creating an [`Instance`](https://create.roblox.com/docs/reference/engine/classes/Instance) and before applying your properties table. Parts start anchored in `SmoothPlastic`, GUI objects have `BorderSizePixel = 0`, buttons disable `AutoButtonColor`, and layouts sort by `LayoutOrder`.

Your own properties always override these defaults, and [`Flux.edit`](/guide/roblox/hydration) never applies defaults to existing instances.

## Default Overrides

| Class | Overrides Applied by `Flux.new` |
| :--- | :--- |
| **`Part`** | `Anchored = true`, `Material = Enum.Material.SmoothPlastic`, `Size = Vector3.new(1, 1, 1)` |
| **`ScreenGui`**, **`BillboardGui`** | `ResetOnSpawn = false`, `ZIndexBehavior = Enum.ZIndexBehavior.Sibling` |
| **`SurfaceGui`** | `ResetOnSpawn = false`, `ZIndexBehavior = Enum.ZIndexBehavior.Sibling`, `PixelsPerStud = 50`, `SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud` |
| **`Frame`**, **`ImageLabel`**, **`VideoFrame`**, **`ViewportFrame`** | `BackgroundColor3 = Color3.new(1, 1, 1)`, `BorderColor3 = Color3.new(0, 0, 0)`, `BorderSizePixel = 0` |
| **`ScrollingFrame`** | Same as `Frame` + `ScrollBarImageColor3 = Color3.new(0, 0, 0)` |
| **`ImageButton`** | Same as `Frame` + `AutoButtonColor = false` |
| **`TextLabel`** | Same as `Frame` + `Font = Enum.Font.SourceSans`, `Text = ""`, `TextColor3 = Color3.new(0, 0, 0)` |
| **`TextBox`** | Same as `TextLabel` + `ClearTextOnFocus = false` |
| **`TextButton`** | Same as `TextLabel` + `AutoButtonColor = false` |
| **`UIListLayout`**, **`UIGridLayout`**, **`UITableLayout`**, **`UIPageLayout`** | `SortOrder = Enum.SortOrder.LayoutOrder` |

Supplying `FontFace` skips applying the default `Font`, and supplying `Font` skips `FontFace` if customized in `Flux.Defaults`. The authoritative table lives in [`src/Edit.luau`](https://github.com/kohltastrophe/flux/blob/main/src/Edit.luau).

## Disabling Defaults & Feature Flags {#disabling-defaults}

`Flux.Flags` exposes global runtime feature flags (configure at startup before mounting UI):

```luau
Flux.Flags.defaults = false       -- disable Flux.Defaults class overrides globally
Flux.Flags.reducedMotion = false  -- disable automatic spring/tween snapping under Responsive.reducedMotion
```

Setting `Flux.Flags.defaults = false` disables all property overrides in `Flux.Defaults` (including `AutoButtonColor = false` on `TextButton` and `ImageButton`), so new instances keep pure Roblox engine defaults. `Flux.Flags.reducedMotion` defaults to `true` so [`Flux.spring`](/guide/motion/spring) and [`Flux.tween`](/guide/motion/tween) snap to their goal whenever [`Flux.Responsive.reducedMotion()`](/guide/utilities/responsive#reduced-motion) is enabled (individual springs can opt out via their 5th `reducedMotion = false` argument, and tweens via `TweenConfig.reducedMotion = false`).

## Customizing Defaults

`Flux.Defaults` is a mutable table keyed by class name. Edit existing entries or add new class defaults at startup:

```luau
Flux.Defaults.TextLabel.Font = Enum.Font.GothamMedium
Flux.Defaults.UICorner = { CornerRadius = UDim.new(0, 8) }

-- Remove a single default override or clear an entire class:
Flux.Defaults.Part.Anchored = nil
Flux.Defaults.Part = nil
```
