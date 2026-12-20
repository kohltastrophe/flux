---
title: Effects
description: Managing side effects and frame-batched execution in Flux.
outline: deep
sidebar_position: 3
---

# Effects

While [Signals](/guide/concepts/signals) and [Computeds](/guide/concepts/computeds) hold and derive state, **Effects** run side effects (logging, audio, network calls, or imperative instance updates) in response to state changes. Keep effect callbacks synchronous. For work that yields, use [`Flux.async`](/guide/concepts/async) or `Flux.listen`.

```luau
const count = Flux.signal(0)

Flux.effect(function()
	print(`The current count is: {count()}`)
end)

count:set(1) -- Queues the effect to run on the next frame flush
```

## Creating an Effect

Call `Flux.effect(fn)` to schedule a reactive observer. It runs on the next flush, subscribes to every reactive node read during its execution, and re-runs whenever any of those dependencies change. It returns a `Node` handle so you can stop it early with `effectNode:Destroy()` (and tears down automatically with its enclosing [Scope](/guide/concepts/scopes)). When you don't need a handle, `Flux.createEffect(fn)` attaches the same observer to the active Scope without allocating a wrapper node (see [Optimization](/guide/tips/optimization#zero-wrapper-primitives)).

## Frame Batching and Flushing {#heartbeat-deferral-and-flushing}

In game loops, mutating state dozens of times in a single frame would waste work if side effects fired synchronously on every write. Flux **batches Effects to the frame** (`RunService.PreRender` on the client, `RunService.Heartbeat` on the server):

1. All dirty observed [Computeds](/guide/concepts/computeds) stabilize in dependency height order first.
2. Queued Effects run once with the final settled state.

```luau
const count = Flux.signal(0)

Flux.effect(function()
	print(`Effect ran! Count is {count()}`)
end)

-- Mutate multiple times in the same frame:
count:set(1)
count:set(2)
count:set(3)

-- On the next frame flush, prints once:
-- > "Effect ran! Count is 3"
```

In tests (or when you need synchronous execution), call [`Flux.flush()`](/guide/tips/testing#deterministic-effects-with-flux-flush) or step [`Flux.Clock`](/guide/tips/testing) to drain pending effects right away.

If an Effect writes to a signal that it also read during the same run, Flux re-queues it. If a single Effect runs **100 times** in one flush (re-triggering itself on the 100th run), Flux warns with its `source:line` and disposes the Effect automatically so it can't freeze the client.

## Cleanup with `Flux.cleanup`

Register resources inside an Effect (or Computed/Scope) with `Flux.cleanup(cleanable)`. Inside an Effect, registered cleanups run in **LIFO (reverse registration) order** **right before the next re-run** and **when the Effect is destroyed**:

```luau
const selectedPart = Flux.signal(nil :: BasePart?)

Flux.effect(function()
	const part = selectedPart()
	if not part then
		return
	end

	const highlight = Instance.new("SelectionBox")
	highlight.Adornee = part
	highlight.Parent = workspace

	-- Destroy the highlight before the next run or when the effect is disposed
	Flux.cleanup(highlight)
end)
```

`Flux.cleanup` accepts any `Cleanable`:
- A **function** `() -> ()` or `(oldValue, destroyed) -> ()` (`oldValue` is the previous return value in a Computed and `nil` in an Effect or Scope)
- An **`Instance`** (destroyed via `:Destroy()`)
- An **`RBXScriptConnection`** (disconnected)
- A suspended **`thread`** (canceled via `task.cancel`)
- A **`Flux.store` proxy** (torn down via internal registration; under `--!strict`, `Flux.store` returns a plain table `T`, so register `Flux.cleanup(function() Flux.Store.Destroy(store) end)` or call `Flux.Store.Destroy(store)` directly)
- Any **table or userdata** with a `:Destroy()`, `:destroy()`, `:Disconnect()`, or `:disconnect()` method (including Flux nodes, scopes, selectors, and async tasks)
- An **array** of cleanables

## Effects vs. Computeds

| | `Flux.computed(fn)` | `Flux.effect(fn)` |
| :--- | :--- | :--- |
| **Purpose** | Derive a new value from state | Synchronize state with an external system |
| **Return value** | Cached and read via `node()` | Ignored |
| **Purity** | Must be pure (no side effects) | Built for side effects and resource setup |
| **When it runs** | On demand when unobserved, or before effects on flush when observed | Once per frame flush after upstream computeds settle |

## Bridging to External Systems

When an Effect should react **only** to specific nodes while reading other state without subscribing (or skip its initial run until the first change), wrap the callback in [`Flux.on(deps, fn, defer?)`](/guide/concepts/tracking#flux-on):

```luau
const volume = Flux.signal(0.5)

-- `defer = true` skips the initial flush and fires only when `volume` changes
Flux.effect(Flux.on(volume, function(level, previousLevel)
	SoundService.AmbientReverb = if level > 0.8 then Enum.ReverbType.ConcertHall else Enum.ReverbType.NoReverb
end, true))
```

When an external imperative system needs [`RBXScriptSignal:Connect`](https://create.roblox.com/docs/reference/engine/datatypes/RBXScriptSignal#Connect) semantics, pass a `Node` to `Flux.listen(node, fn)`. It fires during the frame flush only on updates after subscribing, running on its own [`task.spawn`](https://create.roblox.com/docs/reference/engine/libraries/task#spawn) thread so callbacks can yield freely. When called inside an active [Scope](/guide/concepts/scopes), `Flux.listen` registers its `disconnect` function for automatic cleanup when the scope is destroyed (and you can still call `disconnect()` early or at root):

```luau
const disconnect = Flux.listen(volume, function(level)
	SoundService.AmbientReverb = if level > 0.8 then Enum.ReverbType.ConcertHall else Enum.ReverbType.NoReverb
end)

-- Later, when no longer needed:
disconnect()
```

## Batching Updates with `Flux.batch`

Wrap multiple synchronous signal writes in `Flux.batch(fn)` to run them atomically and flush all affected computeds, effects, and bindings once when the outermost batch exits (forwarding any return values from `fn`). Nested `Flux.batch` calls coalesce until the outermost batch completes, and errors inside `fn` still restore frame scheduling and flush committed writes before rethrowing:

```luau
const first, setFirst = Flux.createSignal("Ada")
const last, setLast = Flux.createSignal("Lovelace")

Flux.batch(function()
	setFirst("Grace")
	setLast("Hopper")
end) -- Dependent effects and UI bindings flush synchronously once here
```

## Watching Changes with `Flux.watch`

Use `Flux.watch(source, fn, opts?)` to observe changes to a signal, computed, `Flux.createSignal` / `Flux.createMemo` getter, or getter function. `fn(nextValue, prevValue)` runs untracked so reading other signals inside the callback never creates accidental subscriptions. By default `watch` skips the initial value and fires only on subsequent changes; pass `{ immediate = true }` to also invoke `fn(initialValue, nil)` on the first flush. It cleans up automatically with the active [Scope](/guide/concepts/scopes) and returns a `stop()` function:

```luau
const stop = Flux.watch(volume, function(nextLevel, prevLevel)
	print(`Volume changed from {tostring(prevLevel)} to {nextLevel}`)
end)

-- Later:
stop()
```
