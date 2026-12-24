---
title: Computeds
description: Caching and deriving reactive state in Flux.
outline: deep
sidebar_position: 2
---

# Computeds

A **Computed** derives a cached reactive value from other reactive nodes, recomputing only when its dependencies change. Keep the computation synchronous. Use [`Flux.async`](/guide/concepts/async) to load data and read the result in a computed.

```luau
const price = Flux.signal(25)
const quantity = Flux.signal(3)

const total = Flux.computed(function()
	return price() * quantity()
end)

print(total()) --> 75
```

## Creating a Computed

Use `Flux.computed(fn, equals?)` or the shorthand `Flux(fn)` to create a strictly typed `Node<T>`:

```luau
const count = Flux.signal(5)

-- Explicitly typed Node<number>
const doubled = Flux.computed(function()
	return count() * 2
end)

-- Terse shorthand (typed as Node<number>)
const tripled = Flux(function()
	return count() * 3
end)
```

Pass an optional `equals(old, new)` comparator (or `false` to always propagate) as the second argument to stop downstream updates when a recomputed result hasn't logically changed (see [Custom Equality](/guide/concepts/signals#custom-equality)). `equals` skips the initial evaluation and runs untracked; when `equals(old, new)` returns `true` on later runs, the Computed keeps its previous cached value `old` (matching `Flux.signal`) so downstream observers stay asleep. Computeds are strictly read-only at runtime (`computed:set(...)` or `computed(value)` throws).

For large graphs that don't touch UI, `const get = Flux.createMemo(fn, equals?)` returns a plain getter function instead of a node. See [Optimization](/guide/tips/optimization#zero-wrapper-primitives).

## How Computeds Evaluate

A Computed changes how it evaluates based on whether an [Effect](/guide/concepts/effects) or UI binding is watching it:

1. **Dormant when unobserved:** While no Effect or UI binding depends on a Computed, it holds zero upstream subscriptions and doesn't run until you read `computed()`. Once read, it caches the result and only recalculates on a future read if an upstream source changed.
2. **Stabilized in order when observed:** While watched by an Effect or UI property, the Computed subscribes to its sources. When a signal changes, Flux updates dirty observed Computeds in **dependency height order** (shallowest to deepest) during the frame flush before any Effect runs. No node runs twice in the same flush or sees a half-updated state.
3. **Early cutoff:** If a Computed produces the same value (`==` with SameValueZero `NaN == NaN`, or a custom `equals`), propagation stops there and downstream Computeds and UI bindings don't re-run.
4. **Error isolation:** Reading a throwing Computed on demand re-throws the error to the caller (wrap fallible derivations in [`Flux.safe`](/guide/tips/errors)). During an observed frame flush, a throwing Computed enters an errored state, and any Effect reading it catches the failure and logs `[Flux] suppressed effect error:` so sibling reactions keep running until an upstream change heals the Computed.
5. **Cycle handling:** Live self-cycles and circular dependencies between Computeds throw a cycle error. When a dormant, unobserved Computed reads itself, it returns its cached value until something observes it. When dormant Computeds depend on each other, a read that runs them gets a cached value where the cycle closes, and a read that only checks them for changes throws the cycle error.

```luau
const count = Flux.signal(1)

const isEven = Flux.computed(function()
	return count() % 2 == 0
end)

-- Dormant until first read:
print(isEven()) --> false
print(isEven()) --> false (cached, body does not re-run)

count:set(3)
-- 3 is still odd. When `isEven` re-evaluates, its value stays `false`,
-- so any UI binding watching `isEven` is skipped.
```

## Reading the Previous Value

`Flux.computed(fn, equals?)` passes the previous cached result (`nil` on the first run) directly to `fn`, so accumulators, high-water marks, and deltas need no external mutable upvalue:

```luau
const score = Flux.signal(0)

const highScore = Flux.computed(function(previous: number?): number
	return math.max(previous or 0, score())
end)

score:set(40)
print(highScore()) --> 40
score:set(15)
print(highScore()) --> 40
score:set(90)
print(highScore()) --> 90
```

Zero-parameter callbacks still infer `T` in `--!strict` without extra annotations. Annotate `previous` when folding with it so `--!strict` checks both branches cleanly.

## Binding to the UI

Pass a Computed directly to any property in [`Flux.new`](/guide/roblox/creation) or [`Flux.edit`](/guide/roblox/hydration):

```luau
const items = Flux.signal({ "Sword", "Shield", "Potion" })

const summary = Flux.computed(function()
	return `Inventory ({#items()}): {table.concat(items(), ", ")}`
end)

const label = Flux.new "TextLabel" {
	Size = UDim2.fromOffset(300, 50),
	Text = summary,
}
```

## Inline Getters and Shared Computeds

Passing an inline function (`Text = function() ... end`) to `Flux.new` or `Flux.edit` runs the getter directly in the property binding effect. Choose between them based on **reuse**:

- **Inline function (`Property = function() ... end`):** Best when a derived value feeds a **single** property.
- **Explicit Computed (`Flux.computed`):** Best when the **same** derived value feeds **multiple** properties or downstream computations, so the calculation runs once and cuts off early when unchanged.

```luau
const health = Flux.signal(50)

-- Shared across two properties: computed once per change
const lowHealthColor = Flux.computed(function()
	return if health() < 20 then Color3.fromRGB(255, 60, 60) else Color3.fromRGB(255, 255, 255)
end)

const bar = Flux.new "Frame" { BackgroundColor3 = lowHealthColor }
const label = Flux.new "TextLabel" { TextColor3 = lowHealthColor }
```
