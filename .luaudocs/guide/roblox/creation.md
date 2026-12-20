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
		count:set(count() + 1)
	end,
}
```

## The `Flux.new` Function

`Flux.new "ClassName"` returns a typed constructor function that accepts a properties table:

- **Static values** assign once at construction.
- **Reactive [Nodes](/guide/concepts/signals)** (`Flux.signal`, `Flux.computed`, `Flux.spring`, etc.) bind directly to the property and update on the frame flush whenever the node changes.
- **Getter functions (`() -> T`)** wrap the property in a tracked reaction that re-evaluates whenever any node read inside it changes.
- **Events** (like `Activated`, `Touched`, or `FocusLost`) connect the assigned function via `:Connect(fn)`.

If a large view repeats the same class many times, save its constructor in a local. This can speed up autocomplete by letting Luau reuse the inferred property type. Each call still creates a separate instance with the usual bindings and cleanup.

```luau
const makeButton = Flux.new "TextButton"
const save = makeButton { Text = "Save" }
const cancel = makeButton { Text = "Cancel" }
```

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
- **Configuration order and `Parent`:** `Flux.new` applies (1) class [defaults](/guide/roblox/defaults), (2) properties and `Flux.attr` / `Flux.tag` directives (including flattened nested tables, with outer and rightmost entries winning), (3) array children, `Flux.Find` selectors, and flattened nested children, (4) top-level `RBXScriptSignal` connections, (5) `Flux.changed` listeners, and (6) `Flux.ref` (`Parent` is still `nil` here) before assigning `Parent` (which also accepts reactive nodes, getters, or a model). `Flux.clean` entries register immediately so teardown still runs if a later property throws. Numeric `(instance) -> ()` init callbacks run via `Flux.Clock.defer` after `Parent` is set. On `UICorner`, combining `CornerRadius` (including `Flux.Defaults.UICorner.CornerRadius`) with individual `*Radius` properties applies `CornerRadius` only to the unset corners (static, reactive, or `Flux.model` reverse-syncing from `TopLeftRadius` or the first unset corner), across `Flux.new`, `Flux.edit`, and `Flux.template`.

## Directives {#directives}

Both `Flux.new` and [`Flux.edit`](/guide/roblox/hydration) accept directive descriptors at numeric indices. Every directive type-checks strictly on its own signature without adding non-Roblox keys to property autocomplete.

| Directive | Purpose | Example |
| :--- | :--- | :--- |
| **[`Flux.attr`](#attributes-flux-attr)** | Sets static, reactive, or [`Flux.model`](#flux-model-two-way-binding-in-one-key) Instance attributes (or reads a read-only `Node<unknown>` via `Flux.attr(inst, name)`) | `Flux.attr("Health", hp)` / `Flux.attr { Health = hp }` |
| **[`Flux.tag`](#tags-flux-tag)** | Adds/removes [`CollectionService`](https://create.roblox.com/docs/reference/engine/classes/CollectionService) tags (or reads a tag node via `Flux.tag(inst, tag)`) | `Flux.tag("Enemy")` / `Flux.tag("Active", on)` / `Flux.tag { "Enemy", Active = on }` |
| **[`Flux.changed`](#change-listeners-flux-changed)** | Connects `GetPropertyChangedSignal`, `GetAttributeChangedSignal` (`Flux.changed.attr`), or tag-changed (`Flux.changed.tag`) listeners | `Flux.changed("Text", fn)` / `Flux.changed.attr("Score", fn)` |
| **[`Flux.ref`](#references-flux-ref)** | Stores the instance in a writable state node or passes it to a synchronous setup callback | `Flux.ref(frameNode)` / `Flux.ref(function(inst) ... end)` |
| **[`Flux.clean`](#cleanup-flux-clean)** | Attaches one or more `Cleanable` items to the instance's `Destroying` and owning-scope lifetime | `Flux.clean(scope)` / `Flux.clean(conn1, conn2)` |

### Attributes (`Flux.attr`) {#attributes-flux-attr}

Pass `(name, value)` for a single attribute (passing `nil` clears it) or a `{ Name = value }` map for several. Values accept static primitives, reactive nodes, getters, and `Flux.model(node)`.

```luau
const card = Flux.new "Frame" {
	Flux.attr("Kind", "Card"),
	Flux.attr({ Level = levelNode, Status = Flux.model(statusNode) }),
}
```

### Tags (`Flux.tag`) {#tags-flux-tag}

Pass a static tag name (`Flux.tag("Enemy")`), a named boolean/reactive/model binding (`Flux.tag("Active", isActive)`), a dynamic tag-name node or getter (`Flux.tag(statusTag)`), or a table mixing array entries and named keys (`Flux.tag { "Enemy", Active = isActive, Selected = Flux.model(sel) }`). Tags are reference-counted per instance so reactive tags never clobber static sibling tags.

### Change Listeners (`Flux.changed`) {#change-listeners-flux-changed}

Connect `GetPropertyChangedSignal` listeners with `Flux.changed(prop, fn)` or `Flux.changed { Prop = fn }`. Use `Flux.changed.attr` for `GetAttributeChangedSignal` and `Flux.changed.tag` for `CollectionService` tag changes (`(present: boolean) -> ()`). Listeners fire on subsequent changes, not on initial mount, and accumulate across nested tables.

Inside `Flux.new` and `Flux.edit`, `Flux.changed` and `Flux.ref` return contravariant `Flux.Directive<T>` descriptors that check property names, callback parameter types, and ref signal types against the host class automatically. For standalone listener maps or full property-name autocomplete, annotate with `Flux.Listeners<"Frame">` (which includes read-only properties such as `AbsoluteSize`).

```luau
const style: Flux.Props<"Frame"> = { Size = UDim2.fromOffset(240, 40) }
const listeners: Flux.Listeners<"Frame"> = {
	Visible = function(visible)
		print(if visible then "shown" else "hidden")
	end,
}
const frameRef: Flux.State<Frame?> = Flux.signal(nil :: Frame?)
const panel = Flux.new "Frame" {
	style,
	Flux.changed(listeners),
	Flux.ref(frameRef),
}
```

### References (`Flux.ref`) {#references-flux-ref}

Capture the instance synchronously after children and listeners are wired and before `Parent` is set. Pass a writable signal node (`Flux.signal(nil :: Frame?)`; read-only nodes throw at runtime) or a callback `(instance) -> Cleanable?` whose returned cleanup attaches to the instance.

### Cleanup (`Flux.clean`) {#cleanup-flux-clean}

Attach one or more `Cleanable` values (`Flux.clean(scope)` or `Flux.clean(conn, helper)`) to tear down when the instance destroys or its owning scope closes. `nil` arguments are skipped cleanly.

See [Hydration: Directives](/guide/roblox/hydration#directives) for full hydration examples.

### `Flux.model`: Two-Way Binding in One Key

Use `Flux.model(node)` or `Flux.model(get, set)` (for a [`Flux.createSignal`](/guide/tips/optimization#zero-wrapper-primitives) tuple) when an input property, `Flux.attr` attribute, or named `Flux.tag` should both **read from** and **write back to** the same signal. Passing a read-only node throws at runtime.

Use the full property type for a model. For example, create `const parent = Flux.signal(nil :: Instance?)` and pass `Parent = Flux.model(parent)`. Moving the child updates the signal, and unparenting it writes `nil`. A one-way binding can still use a narrower signal.

```luau
const username = Flux.signal("")

const input = Flux.new "TextBox" {
	Size = UDim2.fromOffset(200, 40),
	Text = Flux.model(username),
}
```

`Flux.model` sets the property, attribute, or tag from `node` on mount, then listens to `GetPropertyChangedSignal`, `GetAttributeChangedSignal`, or `CollectionService` tag signals to update `node` whenever the instance changes. `CollectionService` tag signals fire while the instance is parented under `game` (`AncestryChanged` resyncs on parenting). Pass `Flux.model(node)` under a named tag (`Flux.tag("Selected", Flux.model(node))` or `Flux.tag { Selected = Flux.model(node) }`), not directly as `Flux.tag(Flux.model(node))` or in a numeric tag-name slot.

When writing a custom [component](/guide/concepts/components) that accepts a two-way bound prop, type the prop as `Flux.PropValue<T>` (`Flux.Reactive<T> | Flux.Model<T>`), because `Flux.model(node)` returns a branded `Flux.Model<T>`. Use `Flux.isModel(value)` and `Flux.modelNode(value)` at runtime to extract the underlying `Flux.State<T>?` when the caller opted into two-way binding:

```luau
const function CustomSlider(props: { value: Flux.PropValue<number> })
	const writable = Flux.modelNode(props.value)
	const source: Flux.Reactive<number> = if writable then writable else props.value :: Flux.Reactive<number>
	-- Read with `Flux.read(source)` and write back with `if writable then writable:set(newValue) end`
end
```

## Scoped Creation

When `Flux.new` runs inside a [`Flux.scope`](/guide/concepts/scopes), that scope owns the created instance and all of its bindings and destroys them when `scope:Destroy()` runs:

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

## Reusable Templates (`Flux.template`) {#reusable-templates-flux-template}

When creating many instances with identical static structure (such as list rows, inventory cards, or Studio prefabs), define the static tree once with `Flux.template` and clone it cheaply per item. Blueprints must be static; pass reactive bindings when instantiating or via `Flux.bind`.

```luau
const RowTemplate = Flux.template "Frame" {
	Size = UDim2.new(1, 0, 0, 28),
	Flux.new "TextLabel" { Name = "Title", Size = UDim2.new(1, -90, 1, 0) },
	Flux.new "TextButton" { Name = "Action", Size = UDim2.new(0, 80, 0, 22), Text = "Select" },
}

-- Declarative hydration with root props and pre-compiled named child slots:
const row = RowTemplate({
	LayoutOrder = order,
	BackgroundColor3 = rowColor,
}, {
	Title = { Text = title },
	Action = { Text = actionLabel, Activated = onSelect },
})
```

You can also snapshot a Studio-authored prefab directly with `Flux.template(prefabInstance)`. Nested slots support `"Header/Title"` relative paths and unique descendant names. `Flux.Defaults` apply once when the class template is defined, and every clone attaches to the active [Scope](/guide/concepts/scopes) for automatic disposal.

For zero-table-allocation hot loops, call `RowTemplate:clone()` and attach reactive properties directly with [`Flux.bind`](/guide/roblox/hydration#direct-bindings-flux-bind):

```luau
const row = RowTemplate:clone()
Flux.bind(row, "BackgroundColor3", rowColor)
Flux.bind(row:FindFirstChild("Title") :: TextLabel, "Text", title)
```

Call `RowTemplate:Destroy()` when a dynamically created template is no longer needed (existing clones remain alive).
