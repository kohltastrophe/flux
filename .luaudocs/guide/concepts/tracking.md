---
title: Tracking
description: Controlling dependency tracking with read, raw, untrack, and on in Flux.
outline: deep
sidebar_position: 5
---

# Tracking

Whenever a [Computed](/guide/concepts/computeds), [Effect](/guide/concepts/effects), or property binding runs, Flux subscribes it to every node it reads. These utilities let you read values that may or may not be reactive, peek at state without subscribing, or lock a reaction to an explicit dependency list.

| Utility | Subscribes Caller? | Accepts | Typical Use |
| :--- | :--- | :--- | :--- |
| **`Flux.read(value)`** | Yes | Node, getter, or plain value | Reading `Flux.Reactive<T>` component props |
| **`Flux.raw(value)`** | No | Node, getter, or plain value | Peeking at a Node, getter, or value without tracking |
| **`Flux.untrack(fn, ...)`** | No | `(A...) -> R..., A...` | Running a block or `task.spawn` without tracking reads |
| **`Flux.on(deps, fn, defer?)`** | Declared `deps` only | Node/getter or array of them | Running `fn` untracked whenever `deps` change |
| **`Flux.isNode(value)`** | No | `unknown` | Checking whether a value is a reactive Flux `Node` |
| **`Flux.isReactive(value)`** | No | `unknown` | Checking whether a value is a reactive `Node` or getter function |
| **`Flux.isTracking()`** | - | None | Checking whether code is currently running inside a tracked reaction |

> [!CAUTION] Reactive Bodies Must Be Synchronous
> Never yield (`task.wait`, `:GetAsync()`, `:WaitForChild()`) inside a Computed or Effect body. Use [`Flux.listen`](/guide/concepts/effects#listening-for-changes) or [`Flux.async`](/guide/concepts/async) for work that waits, or put `task.spawn` inside `Flux.untrack(fn)`.

## `Flux.read`

Reads a `Flux.Reactive<T>` **with** tracking. It returns `node()` for a Node, calls `fn()` for a getter, and returns plain values unchanged. Its return type is `Flux.Unwrap<T>`:

```luau
const function StatusLabel(props: { text: Flux.Reactive<string> })
	return Flux.new "TextLabel" {
		Text = function()
			return string.upper(Flux.read(props.text))
		end,
	}
end
```

## `Flux.raw`

Reads a `Flux.Reactive<T>` **without** tracking. It returns `node:peek()` for a Node, runs a getter with tracking suspended, and returns plain values unchanged:

```luau
const health = Flux.signal(100)
const damage = Flux.signal(0)

Flux.effect(function()
	-- Re-runs when `damage` changes, but NOT when `health` changes
	print(`Took {damage()} damage at {Flux.raw(health)} HP`)
end)
```

## `Flux.untrack`

`Flux.untrack(fn, ...)` runs `fn(...)` with dependency tracking suspended and returns all of its results. It preserves the current [Scope](/guide/concepts/scopes) owner so `Flux.cleanup` still attaches to the enclosing reaction:

```luau
const selectedId = Flux.signal(1)
const namesById = Flux.signal({ "Ada", "Grace" })

Flux.effect(function()
	const id = selectedId() -- tracked
	const name = Flux.untrack(function()
		return namesById()[id] -- untracked
	end)
	print(id, name)
end)
```

Wrap `task.spawn` inside `Flux.untrack` as well so synchronous work before the thread's first yield cannot subscribe the outer Effect:

```luau
const destination = Flux.signal(Vector3.zero)

Flux.effect(function()
	const target = destination()

	Flux.untrack(function()
		task.spawn(function()
			walkTo(target)
		end)
	end)
end)
```

## `Flux.on`

`Flux.on(deps, fn, defer?)` wraps `fn` so only `deps` (a single Node/getter or an array of them) are tracked, while `fn` itself runs untracked. Two-argument `Flux.on(deps, fn)` returns `(prevResult: R?) -> R` (`Node<R>` in `Flux.computed`), and passing `defer` returns `(prevResult: R?) -> R?` (`Node<R?>`).

`fn` receives `(input, previousInput, previousResult)` with `previousInput` set to `nil` on the initial run. An effect always passes `nil` as `previousResult`. It preserves dependency types in `--!strict`. When `deps` is an array, `input` (and `previousInput` on later runs) is an array of their unwrapped values.

```luau
const trigger = Flux.signal(1)
const multiplier = Flux.signal(10)

-- Re-runs ONLY when `trigger` changes (`multiplier` is read untracked)
const total = Flux.computed(Flux.on(trigger, function(value: number, previousValue: number?)
	return value * multiplier()
end))
```

Pass `true` as the third argument (`defer`) to skip the first run and execute `fn` only on subsequent changes to `deps` (returning `nil` on the skipped initial run):

```luau
const health = Flux.signal(100)
const armor = Flux.signal(50)

Flux.effect(Flux.on({ health, armor }, function(current, previous)
	print(`Stats changed: {current[1]} HP, {current[2]} armor`)
end, true))
```

## `Flux.isTracking`

`Flux.isTracking()` returns `true` when code is running inside a live dependency-tracking pass (a Computed, Effect, or property getter) and `false` outside reactions or inside `Flux.untrack`:

```luau
const count = Flux.signal(0)

print(Flux.isTracking()) --> false

Flux.effect(function()
	const _ = count()
	print(Flux.isTracking()) --> true
	Flux.untrack(function()
		print(Flux.isTracking()) --> false
	end)
end)
```
