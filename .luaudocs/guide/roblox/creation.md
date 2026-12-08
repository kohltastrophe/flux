---
title: Creation
description: Declaratively building dynamic Roblox UIs and structures with Flux.
outline: deep
sidebar_position: 1
---

# Creation

`Flux.new` builds Roblox [`Instance`](https://create.roblox.com/docs/reference/engine/classes/Instance) hierarchies in one declarative block. It applies per-class [defaults](/guide/roblox/defaults) and wires up reactive bindings, events, children, and directives.

```luau
const count = Flux.signal(0)

const button = Flux.new "TextButton" {
	Name = "CounterButton",
	Size = UDim2.fromOffset(200, 50),
	BackgroundColor3 = Color3.fromRGB(0, 120, 255),
	Text = function()
		return `Clicks: {count()}`
	end,
	Activated = function()
		count(count() + 1)
	end,
}
```

## The `Flux.new` Function

`Flux.new "ClassName"` returns a typed constructor function that accepts a properties table:

- **Static values** assign once at construction.
- **Reactive [Nodes](/guide/concepts/signals)** (`Flux.signal`, `Flux.computed`, `Flux.spring`, etc.) bind directly to the property and update on the frame flush whenever the node changes.
- **Getter functions (`() -> T`)** wrap the property in a tracked reaction that re-evaluates whenever any node read inside it changes.
- **Events** (like `Activated`, `Touched`, or `FocusLost`) connect the assigned function via `:Connect(fn)`.

> [!IMPORTANT] Wrap Interpolated Expressions in a Function
> Passing `Text = count` binds the node directly, whereas ``Text = `Clicks: {count}` `` evaluates the string **once** at construction time. Wrap string interpolations and comparisons in a getter function so reads happen inside a tracked context:
> ```luau
> -- Evaluated once at construction:
> Text = `Clicks: {count}`,
>
> -- Re-runs whenever `count` changes:
> Text = function() return `Clicks: {count()}` end,
> ```

## Creating Hierarchies (Children)

Place child instances (or nested arrays, [`Flux.show`](/guide/concepts/conditionals), [`Flux.forValue`](/guide/concepts/mapping), or [`Flux.forKey`](/guide/concepts/mapping#flux-forkey-keyed-by-function) nodes) at **numeric indices** inside the properties table:

```luau
const actionButtons = { SaveButton, LoadButton, QuitButton }

const panel = Flux.new "Frame" {
	Name = "Menu",
	Size = UDim2.fromScale(0.5, 0.5),

	Flux.list({ gap = 6 }),
	Flux.new "TextLabel" { Text = "Main Menu" },
	actionButtons, -- arrays flatten into children in place
}
```

- **Automatic `LayoutOrder`:** Unpinned [`GuiObject`](https://create.roblox.com/docs/reference/engine/classes/GuiObject) children and reactive child-node slots get numbered sequentially (`1, 2, 3, ...`) in array order, skipping non-`GuiObject` modifiers like `UICorner` or `UIListLayout`. Any explicit `LayoutOrder` in the child's table (including `LayoutOrder = 0`) stays pinned at that value.
- **Configuration order and `Parent`:** `Flux.new` applies (1) class [defaults](/guide/roblox/defaults), (2) properties, `_attr_*` / `_tag_*`, and `__ATTR` / `__TAG` (including flattened nested tables), (3) array children, `Find` selectors, and flattened nested children, (4) top-level `RBXScriptSignal` connections, (5) `_Prop` / `__attr_*` / `__tag_*` change listeners and `__EVENT`, and (6) `__REF` (`Parent` is still `nil` here) before assigning `Parent` (which also accepts reactive nodes or getters). Numeric `(instance) -> ()` init callbacks run via `Flux.Clock.defer` after `Parent` is set.

## Prefix Keys and Directives {#directives}

Both `Flux.new` and [`Flux.edit`](/guide/roblox/hydration) accept bare `_`-prefixed identifier keys right on the properties table alongside grouped `__` directive tables (double-prefixed so they sort at the top of autocomplete above single-`_` property change listeners):

| Prefix / Directive | Purpose | Example |
| :--- | :--- | :--- |
| **`_attr_Name`** / **`__ATTR`** | Sets static, reactive, or [`Flux.model`](#flux-model-two-way-binding-in-one-key) Instance attributes | `_attr_Health = healthNode` / `__ATTR = { Health = healthNode }` |
| **`_tag_Name`** / **`__TAG`** | Adds/removes [`CollectionService`](https://create.roblox.com/docs/reference/engine/classes/CollectionService) tags from booleans (`_tag_*` or `{ Tag = boolOrModel }`), tag names, or arrays (non-string entries in reactive arrays are skipped) | `_tag_Active = isActive` / `__TAG = { "Enemy", Active = isActive }` |
| **`_Prop`** / **`__EVENT`** | Connects typed `GetPropertyChangedSignal("Prop")`, `GetAttributeChangedSignal` (`__attr_*` / `__EVENT.__ATTR`), or tag-changed (`__tag_*` / `__EVENT.__TAG`) listeners receiving the new value (both `_Prop` and `__EVENT` accept nested handler tables) | `_Text = fn` / `__EVENT = { Text = fn }` |
| **`__REF`** | Stores the created instance in a Node or passes it to a setup callback | `__REF = frameNode` |
| **`__CLEAN`** | Attaches one `Cleanable` or an array of cleanup items to the instance's `Destroying` lifetime | `__CLEAN = scope` / `__CLEAN = { conn }` |

Property tables are sealed under `--!strict`, so Luau checks regular properties and `_Prop` listeners strictly (`Nmae = "Hi"` and wrong `_Prop` callback types fail lint). Use grouped `__ATTR`, `__TAG`, and `__EVENT` tables in `--!strict` files so attribute and tag entries type-check cleanly; `_attr_*`, `_tag_*`, `__attr_*`, and `__tag_*` prefix keys work in `--!nonstrict` files or cast tables.

See [Hydration: Prefix Keys & Special Directives](/guide/roblox/hydration#prefix-keys-special-directives) for full examples of each directive.

### `Flux.model`: Two-Way Binding in One Key

When an input property (such as `TextBox.Text`), an attribute (`__ATTR`), or a tag (`__TAG = { Selected = ... }`) should both **read from** and **write back to** the same signal node, wrap the node in `Flux.model(node)`.

```luau
const username = Flux.signal("")

const input = Flux.new "TextBox" {
	Size = UDim2.fromOffset(200, 40),
	Text = Flux.model(username),
}
```

`Flux.model` sets the property, attribute, or tag from `node` on mount, then listens to `GetPropertyChangedSignal`, `GetAttributeChangedSignal`, or `CollectionService` tag signals to update `node` whenever the instance changes. `CollectionService` tag signals fire while the instance is parented under `game` (`AncestryChanged` resyncs on parenting), and pass `Flux.model(node)` under a named tag key (`__TAG = { Selected = Flux.model(node) }`), not directly as `__TAG = Flux.model(node)` or in a numeric tag-name slot.

When writing a custom [component](/guide/concepts/components) that accepts a two-way bound prop, type the prop as `Flux.PropValue<T>` (`Flux.Reactive<T> | Flux.Model<T>`), because `Flux.model(node)` returns a branded `Flux.Model<T>`. Use `Flux.isModel(value)` and `Flux.modelNode(value)` at runtime to extract the underlying `Flux.State<T>?` when the caller opted into two-way binding:

```luau
const function CustomSlider(props: { value: Flux.PropValue<number> })
	const writable = Flux.modelNode(props.value)
	const source: Flux.Reactive<number> = if writable then writable else props.value :: Flux.Reactive<number>
	-- Read with `Flux.read(source)` and write back with `if writable then writable(newValue) end`
end
```

## Scoped Creation

When `Flux.new` runs inside a [`Flux.scope`](/guide/concepts/scopes), that scope owns the created instance and all of its bindings, destroying them when `scope:Destroy()` runs:

```luau
const scope, banner = Flux.scope(function()
	return Flux.new "TextLabel" {
		Text = "Round starting...",
		Parent = playerGui,
	}
end)

scope:Destroy() -- destroys `banner` and all bindings
```

## Mounting a Root (`Flux.mount`) {#mounting-a-root-flux-mount}

Use `Flux.mount(fn, target?)` to mount a top-level component tree inside its own root [Scope](/guide/concepts/scopes). `target` accepts a static `Instance`, a `Flux.Reactive<Instance?>` node or getter, or `nil`. It returns an idempotent `unmount` function.

```luau
const unmount = Flux.mount(function()
	return Flux.new "TextLabel" {
		Text = "HUD Ready",
		Size = UDim2.fromOffset(200, 40),
	}
end, playerGui)

-- Later (when leaving the screen or shutting down a plugin):
unmount()
```

Unlike setting `Parent = target` directly, `Flux.mount` never destroys `target` when `unmount()` runs; it destroys the mounted children, reactive nodes, and child scopes while leaving `target` intact. When `target` is static, external `target.Destroying` tears down the mounted root automatically; when `target` is reactive (`Node<Instance?>` or `() -> Instance?`), switching `target` moves mounted children to the new container and stops watching the previous one (`nil` unparents them). When you omit `target`, any top-level instances returned by `fn` stay attached via their own `Parent` properties, and any returned [`Flux.portal`](#portals-flux-portal) handles mount into their targets.

## Portals (`Flux.portal`) {#portals-flux-portal}

Use `Flux.portal(target, children)` to project tooltips, modals, or HUD overlays into an external `Instance` such as a top-level `ScreenGui`. The portal keeps its reactive lifetime attached to the component or scope that created it instead of transferring ownership to `target`.

```luau
const showModal = Flux.signal(false)

const settingsRow = Flux.new "Frame" {
	Flux.show(showModal, function()
		return Flux.portal(overlayGui, {
			Flux.new "Frame" { Name = "ConfirmDialog", Size = UDim2.fromOffset(320, 180) },
		})
	end),
}
```

`target` accepts a static `Instance` or a `Flux.Reactive<Instance?>` node or getter (dynamic targets mount synchronously on creation). `children` accepts instances, arrays, reactive nodes, or reactive factory functions. A bare function passed as `children` wraps as `Flux.computed(fn)`, unlike `Flux.new`/`Flux.edit` tables where bare functions are imperative `fn(instance)` actions. Switching `target` moves mounted children into the new container cleanly without destroying `target`. When the portal host or enclosing scope tears down (or when `target` resolves to `nil`), mounted children are unparented automatically.
