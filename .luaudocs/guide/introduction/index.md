---
title: Overview
description: An introduction to the Flux library for Roblox and Luau.
outline: deep
sidebar_position: 1
---

# Overview

Flux is a reactive UI library for Luau. State updates batch once per frame, and only the [`Instance`](https://create.roblox.com/docs/reference/engine/classes/Instance) properties that actually change get touched.

```luau
const count = Flux.signal(0)
const stats = Flux.store({ kills = 0, deaths = 0 })

const function CounterButton()
	return Flux.new "TextButton" {
		Size = UDim2.fromOffset(200, 50),
		BackgroundColor3 = Color3.fromRGB(0, 120, 255),
		Text = function()
			return `Clicks: {count()} | K/D: {stats.kills}/{stats.deaths}`
		end,
		Activated = function()
			count:set(count() + 1)
			stats.kills += 1
		end,
	}
end
```

## Core Principles

### 1. Lazy & Frame-Batched

Dormant computations sleep with zero subscriptions until something observes them. When bound to the UI or an [Effect](/guide/concepts/effects), updates batch once per frame (`RunService.PreRender` on the client, `Heartbeat` on the server) and run in dependency order before effects fire. If a computed value produces the same result, downstream bindings don't wake up.

### 2. Direct Property Updates

Flux doesn't build or diff a virtual DOM tree. State changes flow straight to the property bindings that read them. When a player's health changes, only the health bar's [`Size`](https://create.roblox.com/docs/reference/engine/classes/GuiObject#Size) updates.

### 3. Run-Once Components

Components in Flux are plain Luau functions that **run once** to create [`Instances`](https://create.roblox.com/docs/reference/engine/classes/Instance) and attach reactive bindings. After mounting, the component function never runs again. Only the individual property bindings re-run when their dependencies change.

### 4. Strictly Typed UI

[`Flux.new`](/guide/roblox/creation) and [`Flux.edit`](/guide/roblox/hydration) build and wire up Roblox instances in one table with `--!strict` autocomplete for properties, events, and children under Luau's New Type Solver (`LuauSolverV2`). Reactive nodes also overload `__call` and arithmetic or string operators (`count + 1`, `` `Clicks: {count}` ``), so expressions stay short.

## Batteries Included

Flux tracks reactive state with [`Flux.signal`](/guide/concepts/signals), [`Flux.fromSignal`](/guide/concepts/signals#bridging-signals), [`Flux.collection`](/guide/concepts/signals#tracking-live-collections-flux-collection), [`Flux.computed`](/guide/concepts/computeds), [`Flux.effect`](/guide/concepts/effects), [`Flux.batch`](/guide/concepts/effects#batching-updates-with-flux-batch), [`Flux.watch`](/guide/concepts/effects#watching-changes-with-flux-watch), and nested [`Flux.store`](/guide/concepts/stores) proxies. For hot paths, zero-wrapper [`createSignal`, `createMemo`, and `createEffect`](/guide/tips/optimization#zero-wrapper-primitives) avoid node allocations. Server-authoritative and per-player signals replicate to clients through [`Flux.Sync`](/guide/concepts/sync).

Build declarative instance trees with [`Flux.new`](/guide/roblox/creation), [`Flux.template`](/guide/roblox/creation#reusable-templates-flux-template), [`Flux.mount`](/guide/roblox/creation#mounting-a-root-flux-mount), and [`Flux.portal`](/guide/roblox/creation#portals-flux-portal), or attach behavior to existing instances with [`Flux.edit`](/guide/roblox/hydration) and [`Flux.bind`](/guide/roblox/hydration#direct-bindings-flux-bind). Array-slot directives ([`attr`](/guide/roblox/creation#attributes-flux-attr), [`tag`](/guide/roblox/creation#tags-flux-tag), [`changed`](/guide/roblox/creation#change-listeners-flux-changed), [`ref`](/guide/roblox/creation#references-flux-ref), and [`clean`](/guide/roblox/creation#cleanup-flux-clean)) replace magic keys, while [`own`/`prop`/`split`/`splitOwn`/`takeChildren`/`merge`](/guide/concepts/components#splitting-props-with-flux-split) compose typed component props. Wrap any tree in [`Flux.scope`](/guide/concepts/scopes) to tear down its instances and reactions with one `:Destroy()` call.

Render conditional branches with [`Flux.show`](/guide/concepts/conditionals) and [`Flux.switch`](/guide/concepts/conditionals#switching-between-many-branches), and map dynamic lists with [`Flux.forValue`](/guide/concepts/mapping), [`Flux.forKey`](/guide/concepts/mapping#flux-forkey-keyed-by-function), and [`Flux.forIndex`](/guide/concepts/mapping#flux-forindex-keyed-by-index). Animate any state with physics [springs](/guide/motion/spring), [tweens](/guide/motion/tween), or perceptual [color](/guide/motion/color) helpers. Read screen [breakpoints](/guide/utilities/responsive) and drop in `flex`, `scale`, and `shadow` [layout constraints](/guide/utilities/layout); interaction primitives and instance inspection live in [`FluxPrimitives`](/guide/packages/primitives) and [`FluxInspect`](/guide/packages/inspect).

Run race-safe [`Flux.async`](/guide/concepts/async) fetches, catch failures with [`Flux.safe`](/guide/tips/errors), share engine datatypes headlessly via [`Flux.Compat`](/guide/tips/testing#full-engine-tests-in-ci), and step a virtual [`Flux.Clock`](/guide/tips/testing) in tests.

See **[Getting Started](/guide/introduction/getting-started)** to install Flux and build your first component.
