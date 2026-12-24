---
title: Signals
description: Understanding primitive reactive state in Flux.
outline: deep
sidebar_position: 1
---

# Signals

A **Signal** holds a value you can read and change. When it changes, Flux updates everything that read it.

Signals, [Computeds](/guide/concepts/computeds), and [Springs](/guide/motion/spring) are all **nodes**: values Flux can track. Code that runs again when a node it read changes (a Computed, an [Effect](/guide/concepts/effects), or a property function) is called a **reaction**.

```luau
const count = Flux.signal(0)
const name = Flux.signal("Roblox")

print(count()) --> 0
count:set(count() + 1)
print(count()) --> 1
```

## Creating a Signal

Use `Flux.signal(initial, equals?)` (or the terse shorthand `Flux(initial)`) to create a strictly typed writable `Signal<T>` (`State<T>`) node whose `:set` method checks the value type. Pass `equals = false` to notify dependents on every write.

```luau
-- Strictly typed writable Signal<T> / State<T>
const count = Flux.signal(0)
const isVisible = Flux.signal(true)

-- Terse shorthand (also typed as writable State<number>)
const score = Flux(0)
```

For large graphs that don't touch UI, `const count, setCount = Flux.createSignal(0)` returns a plain `(getter, setter)` function pair instead of a node. See [Optimization](/guide/tips/optimization#zero-wrapper-primitives).

## Reading a Signal

Call a node with no arguments (`count()`) or use `count:get()` to read its value and subscribe the running [Computed](/guide/concepts/computeds) or [Effect](/guide/concepts/effects). Use `count:peek()` (or [`Flux.raw(count)`](/guide/concepts/tracking#flux-raw)) to read without subscribing:

```luau
const count = Flux.signal(5)

print(count())      --> 5 (tracked read)
print(count:get())  --> 5 (explicit tracked read)
print(count:peek()) --> 5 (untracked read)
```

## Updating a Signal

Write with `count:set(10)`. Flux skips notifications when the new value equals the current value. By default it uses `==` and treats two `NaN` values as equal. You can also supply a [custom comparator](#custom-equality).

```luau
const count = Flux.signal(0)

count:set(5)
count:update(function(value: number)
	return value + 1
end)
print(count()) -- 6
```

| Operation | Call Shorthand | Explicit Method | Subscribes / Notifies? |
| :--- | :--- | :--- | :--- |
| **Tracked read** | `node()` | `node:get()` | Subscribes the running reaction |
| **Untracked read** | `Flux.raw(node)` | `node:peek()` | Does not subscribe |
| **Write value** | - | `node:set(value)` | Notifies if `value ~= old` |
| **Clear to `nil`** | - | `node:set(nil)` | Notifies if old value was non-`nil` (requires `State<T?>` in `--!strict`) |
| **Force write (incl. `nil`)** | - | `node:set(value, true)` | Always notifies dependents, even when unchanged |
| **Transform value** | - | `node:update(fn)` | Computes `fn(current)` untracked and writes if changed |
| **In-place update** | - | `node:update()` | Re-fires dependents without writing |

> [!NOTE] Writing nil
> Calling a node with any arguments, including `nil`, raises an error. Use `node:set(nil)` to clear nullable state or `node:set(nil, true)` to notify subscribers even if the state was already `nil`.

### Transforming or Forcing an Update

Pass an updater function `node:update(fn)` to derive the next value from the current one without subscribing an active reaction. It returns `node` for chaining. When you mutate a table in place instead, call `node:update()` with no arguments to push the same reference through the graph:

```luau
const count = Flux.signal(0)
count:update(function(current: number)
	return current + 1
end)

const items = Flux.signal({ "Sword" })
table.insert(items:peek(), "Shield")
items:update() -- re-fires dependents with the mutated table
```

## Operator Overloading

Every node overloads Luau's arithmetic (`+`, `-`, `*`, `/`, `//`, `%`, `^`, unary `-`) and concatenation (`..`) operators, reading the node with tracking automatically. It also implements `__tostring`, so `tostring(node)` and string interpolation (`` `{count}` ``) subscribe the caller too.

```luau
const count = Flux(5)

print(count * 2)    --> 10
print(count + 10)   --> 15
print(-count)       --> -5
print(count .. "x") --> "5x"
print(`{count}x`)   --> "5x"

print(count > 3)    --> error: attempt to compare number < table [!code error]
print(count == 5)   --> false (compares table identity, not value) [!code warning]
```

> [!WARNING] Comparisons Require Reading First
> `<`, `<=`, `>`, and `>=` work between two nodes, but Luau throws when only one side is a node, and `==` always compares identity. Read the node when comparing against a plain value: `count() > 3` or `count() == 5`.

## Custom Equality

Pass an `equals(old, new)` function as the second argument to `Flux.signal` (or `Flux.computed`) to customize when a write counts as unchanged. When provided, `equals(old, new)` runs directly instead of default SameValueZero equality (`old == new` with `NaN == NaN`). Passing `force = true` to `:set(value, true)` bypasses `equals`.

```luau
-- Only propagate when the position moves beyond 1e-3 studs
const position = Flux.signal(Vector3.zero, function(a: Vector3, b: Vector3)
	return a:FuzzyEq(b, 1e-3)
end)
```

## Binding to the UI

Pass a node or a getter function directly to any property in [`Flux.new`](/guide/roblox/creation) or [`Flux.edit`](/guide/roblox/hydration):

```luau
const count = Flux.signal(0)

const button = Flux.new "TextButton" {
	Size = UDim2.fromOffset(200, 50),
	Text = function()
		return `Count: {count()}`
	end,
	Activated = function()
		count:set(count() + 1)
	end,
}
```

### When a Write Fails

If Roblox rejects a bound property or attribute assignment (such as assigning the wrong type), Flux catches the failure and logs a warning with the full instance path and property name (`[Flux] failed to set property "Text" of ...`). Remaining bindings on the node still run, so one bad property never starves sibling updates.

## Binding from an Instance Property

Use `Flux.property(instance, property)` to mirror a Roblox [`Instance`](https://create.roblox.com/docs/reference/engine/classes/Instance) property into a read-only reactive `Node<PropertyType>`. For a known property name, `Flux(instance, "Name")` is shorthand; for a dynamic `string`, call `Flux.property(instance, key)` and narrow the `unknown` value. To store the instance itself, use `Flux.signal(instance)`.

Use `Flux.attr(instance, name)` to mirror an attribute into a read-only `Node<unknown>` (narrow before use). Use `Flux.tag(instance, tag)` to mirror a [`CollectionService`](https://create.roblox.com/docs/reference/engine/classes/CollectionService) tag into a read-only `Node<boolean>`.

```luau
-- Typed Node<string> mirroring TextBox.Text
const text = Flux.property(textBox, "Text")

-- Typed Node<boolean> mirroring character:HasTag("Enemy")
const isEnemy = Flux.tag(character, "Enemy")

-- Reactive Node<unknown> mirroring character:GetAttribute("Health")
const health = Flux.attr(character, "Health")

Flux.effect(function()
	print(`User typed: {text()}`)
end)
```

Read-only nodes returned by `Flux.property`, `Flux.attr`, `Flux.tag`, `Flux.fromSignal`, and `Flux.collection` reject writes (`:set` / `:update`) at runtime as well as in `--!strict` types. The underlying `GetPropertyChangedSignal`, `GetAttributeChangedSignal`, or `CollectionService` tag connections clean up automatically when `instance`, the node, or its owning [Scope](/guide/concepts/scopes) is destroyed.

### Example: Health and Coins HUD {#example-health-and-coins-hud}

A signal holds what an event tells you, and `Flux.property` follows a value that already lives on an instance:

```luau
const player = Players.LocalPlayer
const health = Flux.signal(1) -- from 0 to 1
const coins = Flux.property(player:WaitForChild("leaderstats"):WaitForChild("Coins") :: IntValue, "Value")

const function onCharacter(character: Model)
	const humanoid = character:WaitForChild("Humanoid") :: Humanoid
	const function update()
		health:set(humanoid.Health / humanoid.MaxHealth)
	end
	humanoid.HealthChanged:Connect(update)
	update()
end

player.CharacterAdded:Connect(onCharacter) -- runs again on every respawn
if player.Character then
	onCharacter(player.Character)
end

Flux.new "ScreenGui" {
	Parent = player:WaitForChild("PlayerGui"),

	Flux.new "Frame" {
		Size = function()
			return UDim2.new(health(), 0, 0, 12)
		end,
	},
	Flux.new "TextLabel" {
		Size = UDim2.fromOffset(200, 24),
		Position = UDim2.fromOffset(0, 16),
		Text = function()
			return `{coins()} coins`
		end,
	},
}
```

## Bridging Signals {#bridging-signals}

Use `Flux.fromSignal(signal, initial?)` (or the shorthand `Flux(signal, initial?)`) to turn an event source into a read-only reactive node. Both bridge [`RBXScriptSignal`](https://create.roblox.com/docs/reference/engine/datatypes/RBXScriptSignal)s as well as custom table or userdata signals exposing `:Connect()` or `:connect()` (plain tables without `:Connect()`/`:connect()` wrap as a writable `State<T>` under `Flux(table)`). Without `initial`, the node starts at `nil` (`Node<Payload?>`); pass `initial` to seed it with a non-`nil` value (`Node<Payload | Initial>`):

```luau
const lastPress = Flux.fromSignal(button.Activated)

const statusText = Flux.computed(function()
	const input = lastPress()
	return if input then `Activated via {input.UserInputType.Name}` else "Waiting..."
end)
```

The signal connection disconnects automatically when the node or its enclosing [Scope](/guide/concepts/scopes) is destroyed. Because `Flux.fromSignal` bridges the first argument through `==` deduplication, repeated identical payloads don't re-fire dependents; for multi-argument events or pulse triggers, connect with `signal:Connect(...)` and write a `Flux.signal` (using `:set(value, true)` or incrementing a counter).

## Tracking Live Collections (`Flux.collection`) {#tracking-live-collections-flux-collection}

Use `Flux.collection(query, root?)` to expose instances matching a `CollectionService:CreateCollection(query, root)` selector as a reactive `Node<{ Instance }>` (falling back to `(root or game):QueryDescendants(query)` and excluding removed container subtrees cleanly when `CreateCollection` is unavailable or unsupported on a root). The underlying collection destroys automatically when the node or its owning [Scope](/guide/concepts/scopes) tears down:

```luau
const taggedButtons = Flux.collection("TextButton.Primary", playerGui)
```

## Observer Lifecycle Hooks

Use `node:onObserved(fn)` and `node:onUnobserved(fn)` to start and stop external work (connections, polling) only while at least one [Effect](/guide/concepts/effects) transitively observes the node:

```luau
const clock = Flux.signal(os.clock())
local connection: RBXScriptConnection?

clock:onObserved(function()
	connection = RunService.Heartbeat:Connect(function()
		clock:set(os.clock())
	end)
end)

clock:onUnobserved(function()
	if connection then
		connection:Disconnect()
		connection = nil
	end
end)
```

## Destroying a Signal

Call `node:Destroy()` to sever a node from its sources and observers and run any registered `node:onDestroy(fn)` callbacks:

```luau
const count = Flux.signal(0)

count:onDestroy(function(lastValue)
	print("Destroyed with last value:", lastValue)
end)

count:Destroy()
```

Plain signals aren't owned by an enclosing [Scope](/guide/concepts/scopes). Once nothing references a signal, Luau's garbage collector reclaims it automatically. `onDestroy` on a signal fires only when you call `:Destroy()` explicitly (whereas Computeds and Effects also fire `onDestroy` when their owning Scope is destroyed).
