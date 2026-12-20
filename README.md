<div align="right">
<a href="https://flux.kohl.gg"><img align="left" src="https://raw.githubusercontent.com/kohltastrophe/flux/main/.luaudocs/public/logo.svg" width="128" alt="Flux"></a>
<a href="https://flux.kohl.gg"><picture><source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/kohltastrophe/kohltastrophe/main/.github/img/link-docs-dark.svg"><img alt="Docs" src="https://raw.githubusercontent.com/kohltastrophe/kohltastrophe/main/.github/img/link-docs.svg"></picture></a>
<a href="https://github.com/kohltastrophe/flux/releases"><picture><source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/kohltastrophe/kohltastrophe/main/.github/img/link-download-dark.svg"><img alt="Download" src="https://raw.githubusercontent.com/kohltastrophe/kohltastrophe/main/.github/img/link-download.svg"></picture></a>
<a href="https://create.roblox.com/store/asset/18506925834"><picture><source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/kohltastrophe/kohltastrophe/main/.github/img/link-creator-dark.svg"><img alt="Creator Store" src="https://raw.githubusercontent.com/kohltastrophe/kohltastrophe/main/.github/img/link-creator.svg"></picture></a>
<a href="https://discord.gg/kohl"><picture><source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/kohltastrophe/kohltastrophe/main/.github/img/link-discord-dark.svg"><img alt="Discord" src="https://raw.githubusercontent.com/kohltastrophe/kohltastrophe/main/.github/img/link-discord.svg"></picture></a>
</div>
<br/>
<br/>
<br/>
<br/>

<div align="center">

# Be lazy. Do more. Go fast.

_Flux is a reactive UI library for Luau. It's strictly typed for accurate autocomplete, batches updates once per frame, and keeps syntax terse enough to read like plain Luau._

[![CI](https://img.shields.io/github/actions/workflow/status/kohltastrophe/flux/ci.yml?style=for-the-badge)](https://github.com/kohltastrophe/flux/actions/workflows/ci.yml) [![Coverage](https://img.shields.io/endpoint?url=https://raw.githubusercontent.com/kohltastrophe/flux/badges/coverage.json&style=for-the-badge)](https://github.com/kohltastrophe/flux/actions/workflows/ci.yml) [![License](https://img.shields.io/github/license/kohltastrophe/flux?style=for-the-badge)](https://github.com/kohltastrophe/flux/blob/main/LICENSE.md) [![GitHub Release](https://img.shields.io/github/v/release/kohltastrophe/flux?style=for-the-badge)](https://github.com/kohltastrophe/flux/releases)

---

<picture><source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/kohltastrophe/flux/main/.github/img/h3-lazy-dark.svg"><img alt="Be lazy yet effective" src="https://raw.githubusercontent.com/kohltastrophe/flux/main/.github/img/h3-lazy.svg"></picture>

<picture><img src="https://raw.githubusercontent.com/kohltastrophe/flux/main/.luaudocs/public/autocomplete.min.svg" width="520" alt="Editor autocomplete for Flux: choosing the Frame class, completing the inherited Name property, and a type error on an invalid property."></picture>

</div>

Flux leans on Luau's type checker so your editor does the heavy lifting. When you declare a `TextLabel` or `Frame`, you get autocomplete for every valid property, event, and expected type.

---

<div align="center">

<picture><source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/kohltastrophe/flux/main/.github/img/h3-more-dark.svg"><img alt="Do more with less" src="https://raw.githubusercontent.com/kohltastrophe/flux/main/.github/img/h3-more.svg"></picture>

<div align="left">

```luau
const ReplicatedStorage = game:GetService("ReplicatedStorage")
const Flux = require(ReplicatedStorage.Flux)
const new = Flux.new
const playerGui = game:GetService("Players").LocalPlayer:WaitForChild("PlayerGui")

const count = Flux.signal(0)

new "ScreenGui" {
	Parent = playerGui,

	new "TextButton" {
		Size = UDim2.fromOffset(200, 50),
		Text = function() return `Clicks: {count()}` end,
		Activated = function() count:set(count() + 1) end,
	},
}
```

Call `count()` to read and `count:set(value)` to write. Use `count:update(fn)` to transform the previous value without subscribing. Nodes overload arithmetic operators, but `count == 0` compares the node itself. Read the value explicitly in comparisons like `count() == 0` and `count() < 5`.

</div>

---

<picture><source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/kohltastrophe/flux/main/.github/img/h3-fast-dark.svg"><img alt="Go fast waste nothing" src="https://raw.githubusercontent.com/kohltastrophe/flux/main/.github/img/h3-fast.svg"></picture>

<a href="https://github.com/kohltastrophe/luau-reactivity-benchmark"><img src="https://raw.githubusercontent.com/kohltastrophe/luau-reactivity-benchmark/assets/chart-small.svg" width="100%" alt="Luau reactivity benchmark"></a>

</div>

Dormant computations sleep with zero subscriptions until something observes them. Active bindings batch updates once per frame and run in dependency order. If a computed value doesn't change, downstream bindings don't re-run.

---

## Batteries Included

Flux tracks reactive state with [`signal`](https://flux.kohl.gg/guide/concepts/signals) (`Signal<T>` / `State<T>`), [`fromSignal`](https://flux.kohl.gg/guide/concepts/signals#bridging-signals), [`collection`](https://flux.kohl.gg/guide/concepts/signals#tracking-live-collections-flux-collection), [`computed`](https://flux.kohl.gg/guide/concepts/computeds), [`effect`](https://flux.kohl.gg/guide/concepts/effects), [`batch`](https://flux.kohl.gg/guide/concepts/effects#batching-updates-with-flux-batch), [`watch`](https://flux.kohl.gg/guide/concepts/effects#watching-changes-with-flux-watch), and nested [`store`](https://flux.kohl.gg/guide/concepts/stores) proxies. For hot paths, zero-wrapper [`createSignal`, `createMemo`, and `createEffect`](https://flux.kohl.gg/guide/tips/optimization#zero-wrapper-primitives) avoid node allocations. Server-authoritative and per-player signals replicate to clients through [`Flux.Sync`](https://flux.kohl.gg/guide/concepts/sync).

Build declarative instance trees with [`new`](https://flux.kohl.gg/guide/roblox/creation), [`template`](https://flux.kohl.gg/guide/roblox/creation#reusable-templates-flux-template), [`mount`](https://flux.kohl.gg/guide/roblox/creation#mounting-a-root-flux-mount), and [`portal`](https://flux.kohl.gg/guide/roblox/creation#portals-flux-portal), or attach behavior to existing instances with [`edit`](https://flux.kohl.gg/guide/roblox/hydration) and [`bind`](https://flux.kohl.gg/guide/roblox/hydration#direct-bindings-flux-bind). Array-slot directives ([`attr`](https://flux.kohl.gg/guide/roblox/creation#attributes-flux-attr), [`tag`](https://flux.kohl.gg/guide/roblox/creation#tags-flux-tag), [`changed`](https://flux.kohl.gg/guide/roblox/creation#change-listeners-flux-changed), [`ref`](https://flux.kohl.gg/guide/roblox/creation#references-flux-ref), and [`clean`](https://flux.kohl.gg/guide/roblox/creation#cleanup-flux-clean)) replace magic keys, while [`own`/`prop`/`split`/`splitOwn`/`takeChildren`/`merge`](https://flux.kohl.gg/guide/concepts/components#splitting-props-with-flux-split) compose typed component props. Wrap any tree in [`scope`](https://flux.kohl.gg/guide/concepts/scopes) to tear down its instances and reactions with one `:Destroy()` call.

Render conditional branches with [`show`](https://flux.kohl.gg/guide/concepts/conditionals) and [`switch`](https://flux.kohl.gg/guide/concepts/conditionals#switching-between-many-branches), and map dynamic lists with [`forValue`](https://flux.kohl.gg/guide/concepts/mapping), [`forKey`](https://flux.kohl.gg/guide/concepts/mapping#flux-forkey-keyed-by-function), and [`forIndex`](https://flux.kohl.gg/guide/concepts/mapping#flux-forindex-keyed-by-index). Animate any state with physics [springs](https://flux.kohl.gg/guide/motion/spring), [tweens](https://flux.kohl.gg/guide/motion/tween), or perceptual [color](https://flux.kohl.gg/guide/motion/color) helpers. Read screen [breakpoints](https://flux.kohl.gg/guide/utilities/responsive) and drop in `flex`, `scale`, and `shadow` [layout helpers](https://flux.kohl.gg/guide/utilities/layout); interaction primitives and instance inspection live in [`packages/primitives`](https://github.com/kohltastrophe/flux/tree/main/packages/primitives) and [`packages/inspect`](https://github.com/kohltastrophe/flux/tree/main/packages/inspect).

Run race-safe [`async`](https://flux.kohl.gg/guide/concepts/async) fetches, catch failures with [`safe`](https://flux.kohl.gg/guide/tips/errors), share engine datatypes (including `Content`) headlessly via `Flux.Compat`, and step a virtual [`Clock`](https://flux.kohl.gg/guide/tips/testing) in tests.

## Installation

> **Requirements (`0.6.0+`):** Roblox Studio ≥ 713 / Luau ≥ 0.713 with Luau's **New Type Solver** (`LuauSolverV2`). External tooling: `luau-lsp` (new solver enabled) and StyLua ≥ 2.6 (`const` syntax).

Install `kohltastrophe/flux` with [Wally](https://wally.run) or [pesde](https://pesde.dev) (Roblox, via Wally compatibility), or download `Flux.rbxm` from [Releases](https://github.com/kohltastrophe/flux/releases) and place the module in `ReplicatedStorage`. Rojo users can sync the `src` directory directly.

```sh
# pesde (Roblox)
pesde add wally#kohltastrophe/flux
```

Read the **[Getting Started](https://flux.kohl.gg/guide/introduction/getting-started)** guide to build your first component.

## Badge

Using Flux in your project? Add a badge to your README.

<a href="https://flux.kohl.gg"><picture><source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/kohltastrophe/flux/main/.github/img/powered-by-flux-dark.svg"><img alt="Powered by Flux" src="https://raw.githubusercontent.com/kohltastrophe/flux/main/.github/img/powered-by-flux.svg"></picture></a>&nbsp;&nbsp;<a href="https://flux.kohl.gg"><img alt="Powered by Flux" src="https://raw.githubusercontent.com/kohltastrophe/flux/main/.github/img/powered-by-flux-compact.svg"></a>

**Adaptive (light and dark)**

```html
<a href="https://flux.kohl.gg"><picture><source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/kohltastrophe/flux/main/.github/img/powered-by-flux-dark.svg"><img alt="Powered by Flux" src="https://raw.githubusercontent.com/kohltastrophe/flux/main/.github/img/powered-by-flux.svg"></picture></a>
```

**Compact (Markdown)**

```markdown
[![Powered by Flux](https://raw.githubusercontent.com/kohltastrophe/flux/main/.github/img/powered-by-flux-compact.svg)](https://flux.kohl.gg)
```

For single-theme Markdown, replace the image URL with `powered-by-flux.svg` (light) or `powered-by-flux-dark.svg` (dark).

## Acknowledgments

Flux is inspired by:

- **[Vide](https://github.com/centau/vide)**
- **[SolidJS](https://github.com/solidjs/solid)**
- **[Reactively](https://github.com/milomg/reactively)**
- **[Fusion](https://github.com/dphfox/Fusion)**

## Sponsors

Flux is free and [MIT-licensed](https://github.com/kohltastrophe/flux/blob/main/LICENSE.md). If Flux is useful to you or your team, you can support its development through [GitHub Sponsors](https://github.com/sponsors/kohltastrophe) or [Ko-fi](https://ko-fi.com/kohltastrophe).

<p align="center">
  <a href="https://github.com/sponsors/kohltastrophe"><picture><source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/kohltastrophe/kohltastrophe/badges/sponsor-github-dark.svg" /><img src="https://raw.githubusercontent.com/kohltastrophe/kohltastrophe/badges/sponsor-github-light.svg" alt="GitHub Sponsors" width="390" /></picture></a><a href="https://ko-fi.com/kohltastrophe"><picture><source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/kohltastrophe/kohltastrophe/badges/sponsor-kofi-dark.svg" /><img src="https://raw.githubusercontent.com/kohltastrophe/kohltastrophe/badges/sponsor-kofi-light.svg" alt="Ko-fi" width="390" /></picture></a>
</p>

<p align="center">
  <a href="https://kohltastrophe.github.io/kohltastrophe/sponsors.svg"><picture><source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/kohltastrophe/kohltastrophe/badges/sponsors-dark.svg" /><img src="https://raw.githubusercontent.com/kohltastrophe/kohltastrophe/badges/sponsors-light.svg" alt="Sponsors" /></picture></a>
</p>
