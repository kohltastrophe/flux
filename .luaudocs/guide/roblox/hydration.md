---
title: Hydration
description: Attaching reactive state and behavior to existing Roblox instances in Flux.
outline: deep
sidebar_position: 2
---

# Hydration

When you build UI layouts visually in Roblox Studio, **`Flux.edit(instance) { ... }`** hydrates existing [`Instances`](https://create.roblox.com/docs/reference/engine/classes/Instance) with reactive property bindings, event listeners, children, and deep selectors.

```luau
const count = Flux.signal(0)
const existingButton = hudFrame:WaitForChild("CounterButton") :: TextButton

Flux.edit(existingButton) {
	BackgroundColor3 = Color3.fromRGB(45, 45, 50),
	Text = function()
		return `Count: {count()}`
	end,
	Activated = function()
		count:set(count() + 1)
	end,
}
```

## The `Flux.edit` Function

`Flux.edit(instance)` returns a function that applies a properties table to `instance` and returns `instance`. Unlike `Flux.new`, `Flux.edit` never applies class [defaults](/guide/roblox/defaults). It only touches the properties, events, and children you specify. On `UICorner`, combining `CornerRadius` with individual `*Radius` properties applies `CornerRadius` only to the unset corners (both initially and on reactive updates); passing `CornerRadius` without any `*Radius` keys resets all four corners and releases any existing bindings on them.

- All bindings and event connections clean up automatically when `instance.Destroying` fires.
- If you call `Flux.edit` inside a [`Flux.scope`](/guide/concepts/scopes), that scope also owns the bindings and disconnects them when `scope:Destroy()` runs (without destroying `instance` itself).

## Direct Bindings (`Flux.bind`) {#direct-bindings-flux-bind}

Use `Flux.bind(instance, property, source)` and `Flux.bind.attr(instance, name, source)` to wire a single reactive property or attribute without allocating a props table. `source` accepts a `Flux.signal` / `Flux.computed`, a `Flux.createSignal` / `Flux.createMemo` getter, a derived `() -> T` function, a `Flux.model`, or a static value. Both functions return an idempotent `unbind()` callback and clean up automatically with the active [Scope](/guide/concepts/scopes) (or on `instance.Destroying` when called outside a scope):

```luau
const title, setTitle = Flux.createSignal("Ready")
const unbind = Flux.bind(statusLabel, "Text", title)
Flux.bind.attr(statusLabel, "State", title)
```

Paired with [`Template:clone()`](/guide/roblox/creation#reusable-templates-flux-template), `Flux.bind` attaches directly to the cloned root's cleanup list with zero extra wrapper tables.

## Directives {#directives}

Both `Flux.edit` and [`Flux.new`](/guide/roblox/creation) accept array-slot directive helpers (`Flux.attr`, `Flux.tag`, `Flux.changed`, `Flux.ref`, and `Flux.clean`). Each helper type-checks its arguments directly under `--!strict` while keeping property tables pure Roblox properties and events.

### `Flux.attr` (Attributes)

Pass `(name, value)` or a `{ Name = value }` map to assign static values, reactive nodes, getters, or [`Flux.model`](/guide/roblox/creation#flux-model-two-way-binding-in-one-key) two-way bindings to Roblox instance attributes:

```luau
Flux.edit(character) {
	Flux.attr("Class", "Warrior"),
	Flux.attr({
		IsStunned = false,
		Health = healthNode,
		Mana = Flux.model(manaNode),
	}),
}
```

Pass `Flux.attr("Name", nil)` to clear an attribute. To read an existing attribute as a read-only `Node<unknown>`, call `Flux.attr(character, "Health")` and narrow the value before use.

### `Flux.tag` (`CollectionService` Tags)

Pass a tag string, a `(name, boolOrNodeOrModel)` pair, a reactive tag-name source, or a table combining array entries and named keys:

```luau
const statusTag = Flux.signal("Idle")
const isBoss = Flux.signal(true)
const lowHealthTag = function(): string?
	return if healthNode() < 25 then "LowHealth" else nil
end

Flux.edit(npcModel) {
	Flux.tag("Enemy"),
	Flux.tag("Boss", isBoss),
	Flux.tag({
		statusTag,
		lowHealthTag,
	}),
}
```

Tags are reference-counted per instance so reactive tags never clobber static sibling tags. Setting `Flux.tag("Name", false)` or `Flux.tag { Name = false }` (or a falsy node/getter) strips an unmanaged pre-existing tag on that instance. To read an existing tag as a reactive `Node<boolean>`, call `Flux.tag(npcModel, "Enemy")`.

### `Flux.changed` (Change Listeners)

Use `Flux.changed`, `Flux.changed.attr`, and `Flux.changed.tag` (either `(name, fn)` or `{ Name = fn }`) to connect `GetPropertyChangedSignal`, `GetAttributeChangedSignal`, or [`CollectionService`](https://create.roblox.com/docs/reference/engine/classes/CollectionService) tag-changed listeners called with the new value on **subsequent changes** (not on mount):

```luau
Flux.edit(existingTextBox) {
	Flux.changed("Text", function(newText: string)
		print("Text changed to:", newText)
	end),
	Flux.changed({
		BackgroundColor3 = function(color: Color3)
			print("Color changed:", color)
		end,
	}),
	Flux.changed.attr("Score", function(score)
		print("Score changed:", score)
	end),
	Flux.changed.tag("Highlighted", function(hasTag: boolean)
		print("Highlighted tag:", hasTag)
	end),
}
```

`Flux.changed` only accepts change callbacks; passing a `Node` or `RBXScriptSignal` throws an error. Connect `RBXScriptSignal` events (`Activated`, `FocusLost`, etc.) directly at the top level of the table. To two-way bind a property, attribute, or tag to a writable signal node, use [`Flux.model(node)`](/guide/roblox/creation#flux-model-two-way-binding-in-one-key) (`Text = Flux.model(textNode)`, `Flux.attr("Score", Flux.model(scoreNode))`, or `Flux.tag("Selected", Flux.model(selectedNode))`). To follow an instance property, attribute, or tag as a read-only node (writes throw at runtime), use [`Flux.property(instance, prop)`](/guide/concepts/signals#binding-from-an-instance-property), `Flux.attr(instance, name)` (`Node<unknown>`), or `Flux.tag(instance, tag)` (`Node<boolean>`).

### `Flux.ref` (Instance Reference)

Capture the target instance into a writable signal node (read-only nodes throw at runtime) or pass it to a synchronous callback (runs after children and listeners are wired, before `Parent` is set). Passing a signal node writes the instance on mount and leaves the node's value untouched on destroy. If a `Flux.ref` callback returns a `Cleanable` (a connection, function, instance, or array), Flux ties that cleanup to the instance's lifetime:

```luau
const frameRef = Flux.signal(nil :: Frame?)

Flux.edit(existingFrame) {
	Flux.ref(frameRef),
}
```

### `Flux.clean` (Lifecycle Cleanup)

Attach one or more `Cleanable` items (connections, instances, functions, scopes, or arrays) to run when the instance is destroyed or when the enclosing `Flux.scope` tears down:

```luau
Flux.edit(existingFrame) {
	Flux.clean(
		RunService.PreRender:Connect(onFrame),
		function()
			print("Frame cleaned up")
		end
	),
}
```

## Array Elements (Children, Directives & Deferred Actions)

Elements at numeric indices inside `Flux.edit` (or `Flux.new`) run in order:
1. **Directives** (`Flux.attr`, `Flux.tag`, `Flux.changed`, `Flux.ref`, `Flux.clean`) apply attributes and tags (outer and rightmost entries win), wire change listeners, capture refs, and attach cleanups.
2. **`Instance`s, arrays, or child-binding nodes** (`Flux.show`, `Flux.switch`, `Flux.forValue`, `Flux.forKey`, `Flux.forIndex`) are parented to the target instance with automatic sequential `LayoutOrder` for unpinned `GuiObject`s.
3. **Nested property or directive tables** flatten into the enclosing `Flux.edit` / `Flux.new` table (outer and rightmost keys win when both set the same property, attribute, or named tag, while `Flux.changed`, `Flux.ref`, and `Flux.clean` accumulate).
4. **Functions** `(instance) -> ()` schedule via `Flux.Clock.defer` to run with the target instance after `Parent` is set.
5. **`Flux.Find` selectors** locate related instances and apply nested `Flux.edit` tables to them.

## Instance Selectors (`Flux.Find`)

When hydrating a Studio hierarchy, place `Flux.Find` selectors at numeric indices to target children, descendants, or ancestors inline without separate `FindFirstChild` boilerplate:

```luau
const Find = Flux.Find
const isMuted = Flux.signal(false)

Flux.edit(settingsMenu) {
	Visible = true,

	Find.Child "CloseButton" {
		Activated = function()
			settingsMenu.Visible = false
		end,
	},

	Find.Descendant "MuteToggle" {
		BackgroundColor3 = Flux.pick(isMuted, Color3.new(1, 0.3, 0.3), Color3.new(0.2, 0.8, 0.4)),
		Activated = function()
			isMuted:set(not isMuted())
		end,
	},

	Find.Path "Header.Title" {
		Text = "Audio Settings",
	},

	Find.QueryFirst "UIListLayout" {
		Padding = UDim.new(0, 10),
	},
}
```

### Available Selectors

| Selector | Resolves Via |
| :--- | :--- |
| **`Find.Child(name)`** | `instance:FindFirstChild(name)` |
| **`Find.ChildClass(className)`** | `instance:FindFirstChildOfClass(className)` |
| **`Find.ChildIsA(className)`** | `instance:FindFirstChildWhichIsA(className)` |
| **`Find.Descendant(name)`** | `instance:FindFirstChild(name, true)` |
| **`Find.Ancestor(name)`** | `instance:FindFirstAncestor(name)` |
| **`Find.AncestorClass(className)`** | `instance:FindFirstAncestorOfClass(className)` |
| **`Find.AncestorIsA(className)`** | `instance:FindFirstAncestorWhichIsA(className)` |
| **`Find.Parent()`** | `instance.Parent` |
| **`Find.Path(path)`** | Walks `.`-separated child names (`^` or `Parent` climbs up one level) |
| **`Find.Query(selector)`** | `instance:QueryDescendants(selector)` (applies to all matches) |
| **`Find.QueryFirst(selector)`** | `instance:QueryDescendants(selector)[1]` |

Class-typed selectors (`ChildClass`, `ChildIsA`, `AncestorClass`, `AncestorIsA`) preserve strict `Flux.Props<ClassName>` checking on their property table, while name, path, and query selectors accept any property table. When a single-target selector resolves to `nil`, Flux logs a warning (`Find.Query` silently skips when `0` descendants match).
