---
title: Components
description: Building reusable, strictly typed UI components in Flux.
outline: deep
sidebar_position: 10
---

# Components

In Flux, **components are plain Luau functions** that run **once** to construct Roblox [`Instances`](https://create.roblox.com/docs/reference/engine/classes/Instance) and wire up reactive bindings.

```luau
type ButtonProps = {
	text: Flux.Reactive<string>,
	onClick: (() -> ())?,
}

const function PrimaryButton(props: ButtonProps): TextButton
	return Flux.new "TextButton" {
		Size = UDim2.fromOffset(200, 50),
		BackgroundColor3 = Color3.fromRGB(0, 120, 255),
		Text = props.text,
		Activated = function()
			if props.onClick then
				props.onClick()
			end
		end,
	}
end
```

When state changes, `PrimaryButton` itself doesn't re-run. Only the bound `Text` property updates.

## Consuming Components

Call component functions directly inside a `Flux.new` hierarchy:

```luau
const count = Flux.signal(0)

const screen = Flux.new "Frame" {
	Size = UDim2.fromScale(1, 1),

	PrimaryButton({
		text = function()
			return `Count: {count()}`
		end,
		onClick = function()
			count:set(count() + 1)
		end,
	}),
}
```

## Handling Props (Static vs. Reactive)

Callers may pass a static value (`"Submit"`), a reactive [Node](/guide/concepts/signals), or a getter function (`() -> string`). Annotate flexible component props with `Flux.Reactive<T>` (which accepts `T | Node<T> | () -> T`).

### 1. Passing Props Directly to Instance Properties

`Flux.new` and `Flux.edit` accept static values, nodes, and getters natively, so you can pass a `Flux.Reactive<T>` prop straight to an Instance property:

```luau
const function StatusLabel(props: { status: Flux.Reactive<string> })
	return Flux.new "TextLabel" {
		Text = props.status, -- static strings assign once, nodes and getters bind reactively
	}
end
```

### 2. Reading Node-or-Value Props with `Flux.read`

When you need to transform a `Flux.Reactive<T>` prop inside a computation, call [`Flux.read(value)`](/guide/concepts/tracking#flux-read). It reads a node or getter with tracking, or returns a plain value as-is:

```luau
const function StatusLabel(props: { status: Flux.Reactive<string> })
	return Flux.new "TextLabel" {
		Text = function()
			return `Status: {string.upper(Flux.read(props.status))}`
		end,
	}
end
```

Use `Flux.isNode(value)` when you explicitly need to check whether a value is a Flux node.

## Splitting Props with `Flux.split`

Reusable components often accept both **component-specific props** (like `label` or `accent`) and **pass-through Instance properties** (like `Size`, `Position`, `LayoutOrder`, or children) in one table.

Declare your component's own prop schema once at module scope with `Flux.own(...)` and `Flux.prop()`, derive the full prop table type with `Flux.Props<ClassName, typeof(OWN)>`, and separate them at runtime with `Flux.splitOwn(props, OWN)`:

```luau
const OWN = Flux.own({
	label = Flux.prop() :: Flux.Reactive<string>,
	accent = Flux.prop() :: Flux.Reactive<Color3>?,
	padding = Flux.prop(8), -- optional for callers, always `number` inside the component
})

type BadgeProps = Flux.Props<"TextLabel", typeof(OWN)>

const function Badge(props: BadgeProps): TextLabel
	const own, rest = Flux.splitOwn(props, OWN)

	return Flux.new "TextLabel" {
		{
			Text = function()
				return `[ {Flux.read(own.label)} ]`
			end,
			TextColor3 = Flux.fallback(own.accent, Color3.fromRGB(120, 170, 255)),
			Flux.padding(own.padding),
		} :: Flux.Props<"TextLabel">,
		rest,
	}
end
```

- **Single source of truth:** `Flux.prop()` marks the key in `OWN`, while the type cast beside it gives `typeof(OWN)` and `own` (`Flux.Pick<BadgeProps, typeof(OWN)>`) their exact `--!strict` property types (keeping required props required). Pass a default value (`Flux.prop(default)`) to make a key optional in `Flux.Props` while guaranteeing a non-`nil` `default` value inside `own` whenever callers omit it or pass `nil` (plain unfrozen table defaults without metatables are deep-cloned on each `Flux.split` call so mutations don't leak across component instances). Annotated key-literal arrays like `const OWN: { "label" | "accent" } = { "label", "accent" }` and schemas preserve exact `Pick` and `Omit` types for up to 3 groups (4 or more groups, or unannotated key arrays, widen to optional fields).
- **Pass-through forwarding:** `rest` is typed as `Flux.Omit<BadgeProps, typeof(OWN)>` and holds every remaining property, event, numeric child, and `Flux.attr` / `Flux.tag` / `Flux.changed` / `Flux.ref` / `Flux.clean` directive without mutating `props`. Use `Flux.splitOwn(props, OWN)` as the single-schema `--!strict` overload (sharing `Flux.split`'s single-pass runtime path with optional `props`, exact types, and `Flux.prop(default)` defaults without multi-group overload complexity), and use `Flux.split` for multiple groups or key-literal arrays.
- **Composing schemas with `Flux.own`:** Freeze a standalone schema or merge several shared schemas into one with `Flux.own(...)`:

```luau
const BASE_OWN = Flux.own({
	gap = Flux.prop(8),
	label = Flux.prop() :: Flux.Reactive<string>,
})

const SEARCH_OWN = Flux.own(BASE_OWN, {
	placeholder = Flux.prop() :: Flux.Reactive<string>?,
})

type SearchBoxProps = Flux.Props<"TextBox", typeof(SEARCH_OWN)>
```

## Merging Props with `Flux.merge` {#merging-props-with-flux-merge}

Use `Flux.merge(...)` to create a frozen shallow snapshot across 1 to 4 tables. Keys merge left-to-right, and the rightmost non-`nil` value wins.

```luau
const function Card(props: Flux.Props<"Frame">?)
	const resolved = Flux.merge({
		BackgroundColor3 = Color3.fromRGB(28, 30, 38),
		Size = UDim2.fromOffset(320, 180),
	}, props)

	return Flux.new "Frame"(resolved)
end
```

`Flux.merge` copies each table's keys shallowly without invoking reactive getters, nodes, or event callbacks, then freezes the resulting snapshot. Because merging is shallow per key, rightmost numeric children and directives replace earlier ones at the same numeric index; wrap `{ base, rest }` as nested arrays at numeric indices or chain `Flux.edit(base)(rest)` when defaults and caller additions should accumulate. In `--!strict`, a non-optional key on any of the 1 to 4 merged tables narrows away optionality from earlier tables (distinct from `Flux.Merge<Base, Extra>`, where `Extra` overwrites matching keys on `Base`). Call `Flux.split(resolved)` if you need a mutable shallow copy.

## Accepting Children

Arrays placed at a numeric index inside `Flux.new` or `Flux.edit` flatten into children automatically, preserving sequential `LayoutOrder` whenever the parent has a `UILayout` (or via `Flux.takeChildren(..., orderFrom)`).

```luau
const function Panel(props: { title: Flux.Reactive<string>, children: Flux.Children? })
	return Flux.new "Frame" {
		Size = UDim2.fromOffset(400, 300),
		Flux.list({ gap = 8 }),

		Flux.new "TextLabel" { Text = props.title },
		props.children, -- flattened in place
	}
end
```

Wrapper components often strip numeric `GuiObject` children before forwarding `rest` (`const children, rest = Flux.takeChildren(props, orderFrom?)`). `Flux.takeChildren` pulls integer-keyed `GuiObject`, `Portal`, reactive child node, and nested-child entries into a sorted dense array. Non-`GuiObject` instances (such as `UIPadding`, `UICorner`, or `UIListLayout`), directives (`Flux.attr`, `Flux.tag`, `Flux.changed`, `Flux.ref`, `Flux.clean`), `Flux.Find` selectors, action functions, and plain prop tables stay in `rest`. Passing `orderFrom` assigns monotonic `LayoutOrder` starting at `orderFrom + 1` across both static `GuiObject`s (whose `LayoutOrder` is still `0`) and reactive child-node outputs (`Flux.show`, `Flux.forKey`, etc.).

## Component Scopes and Lifecycles

When you call a component inside a parent [`Flux.scope`](/guide/concepts/scopes), everything it creates attaches to that parent scope automatically.

When a standalone component creates internal Effects or resources whose lifetime should follow its own root `Instance`, wrap its body in `Flux.scope` and pass the scope to `Flux.clean(scope)`:

```luau
const function TimerLabel(): TextLabel
	const _, label = Flux.scope(function(scope)
		const elapsed = Flux.signal(0)

		Flux.cleanup(Flux.Clock.connect("Heartbeat", function(dt)
			elapsed:set(elapsed() + dt)
		end))

		return Flux.new "TextLabel" {
			Text = function()
				return string.format("%.1fs", elapsed())
			end,
			Flux.clean(scope),
		}
	end)

	return label
end
```

## `--!strict` Types

Flux exports its core reactive and component types directly on the `Flux` module:

| Type | Meaning |
| :--- | :--- |
| **`Flux.Signal<T>` / `Flux.State<T>`** | Writable [Signal](/guide/concepts/signals) or [SyncSignal](/guide/concepts/sync) node (`:set` is checked against `T`; `State<T>` aliases `Signal<T>`) |
| **`Flux.Node<T>`** | Read/lifecycle reactive node (Signals, Computeds, Effects, Springs, Tweens) |
| **`Flux.Scope`** | Scope handle returned by [`Flux.scope`](/guide/concepts/scopes) (`Destroy` and `onDestroy`) |
| **`Flux.Reactive<T>`** | `T \| Flux.Node<T> \| () -> T` (static value, node, or getter) |
| **`Flux.PropValue<T>`** | `Flux.Reactive<T> \| Flux.Model<T>` for two-way model-aware component props |
| **`Flux.Model<T>`** | Branded two-way binding returned by [`Flux.model(node)`](/guide/roblox/creation#flux-model-two-way-binding-in-one-key) |
| **`Flux.Unwrap<T>`** | Extracts `V` from `Node<V>`, `State<V>`, `Spring<V>`, `Tween<V>`, `SyncSignal<V>`, or `() -> V` (leaves plain `T` as-is) |
| **`Flux.Props<ClassName, Extra?>`** | Writable property and event table for an editable class name (`"Frame"`, `"GuiObject"`, `"BasePart"`, …) or direct `Instance`/table type, merged with `Extra` (`Extra` wins) |
| **`Flux.Listeners<ClassName>`** | Property change listener map accepted by [`Flux.changed`](/guide/roblox/creation#change-listeners-flux-changed), including read-only properties |
| **`Flux.Merge<Base, Extra>`** | Table merge where fields in `Extra` replace matching keys on `Base` |
| **`Flux.Pick<T, K>` / `Flux.Omit<T, K>`** | Table projection helpers used by [`Flux.split`](#splitting-props-with-flux-split) |
| **`Flux.Portal` / `Flux.PortalChild`** | Portal handle returned by [`Flux.portal`](/guide/roblox/creation#portals-flux-portal) and valid portal child values |
| **`Flux.Directive<T?>`** | Declarative directive token returned by `Flux.attr`, `Flux.tag`, `Flux.changed`, `Flux.ref`, and `Flux.clean` |
| **`Flux.Selection`** | Hydration selector descriptor returned by [`Flux.Find.*`](/guide/roblox/hydration#instance-selectors-flux-find) |
| **`Flux.Child` / `Flux.Children`** | Single child item, portal, directive, or nested array accepted at numeric indices in `Flux.new` / `Flux.edit` |
| **`Flux.Cleanable`** | Any value accepted by [`Flux.cleanup`](/guide/concepts/effects#cleanup-with-flux-cleanup) and [`Flux.dispose`](/guide/concepts/scopes#disposing-by-hand-with-flux-dispose) |
| **`Flux.Owner`** | Active scope/context handle returned by [`Flux.getOwner()`](/guide/concepts/scopes#capturing-the-active-scope) |
| **`Flux.ClockSlot`** | Single-slot timer handle returned by [`Flux.Clock.slot()`](/guide/tips/testing#virtual-time-with-flux-clock) |
| **`Flux.Datatypes`** | Cross-runtime Roblox datatype facade exposed on [`Flux.Compat`](/guide/tips/testing#full-engine-tests-in-ci) |

Luau can't work out callback parameters for functions that accept any type, such as `Flux.forValue`, `Flux.forKey`, `Flux.listen`, and `Flux.on`. Wrong uses are still reported, but the editor shows the parameter as `unknown` and offers no completions until you give it a type:

```luau
type Item = { id: number, name: string }

const rows = Flux.forKey(items, function(item: Item)
	return item.id
end, function(_index, item: () -> Item)
	return Flux.new "TextLabel" { Text = function() return item().name end }
end)
```

See the [`Flux` API reference](/api/Flux) for the full list of exported types (including motion, async, context, selector, sync, layout config, and responsive types).
