---
title: Scopes
description: Managing lifecycles and cleaning up reactive state in Flux.
outline: deep
sidebar_position: 4
---

# Scopes

A **Scope** owns every reactive computation, UI instance, and cleanup created inside it so you can tear them all down with a single `scope:Destroy()`.

```luau
const scope, label = Flux.scope(function()
	const name = Flux.signal("Guest")

	Flux.effect(function()
		print(`Hello, {name()}`)
	end)

	return Flux.new "TextLabel" {
		Text = function()
			return `Welcome, {name()}`
		end,
		Parent = playerGui,
	}
end)

-- Tears down the Effect and destroys `label`:
scope:Destroy()
```

## Creating a Scope

`Flux.scope(fn)` runs `fn(scope)` inside a new owner scope and returns `(scope, result)`. You use the same `Flux.signal`, `Flux.computed`, `Flux.effect`, and `Flux.new` calls inside a scope as outside. Ownership attaches automatically.

`Flux.scope` combines a reactive root (like SolidJS's `createRoot`) with a resource cleanup container (like Roblox's Maid or Trove patterns).

## What a Scope Owns

Everything created while a scope is active that holds a subscription or resource attaches to that scope automatically:

- **Computeds and Effects** (`Flux.computed`, `Flux.effect`, `Flux(fn)`)
- **Instances and bindings** from [`Flux.new`](/guide/roblox/creation) (destroying the created `Instance`), plus bindings and listeners attached by [`Flux.edit`](/guide/roblox/hydration), [`Flux.property`](/guide/concepts/signals#binding-from-an-instance-property), [`Flux.fromSignal`](/guide/concepts/signals#bridging-signals), [`Flux.collection`](/guide/concepts/signals#tracking-live-collections-flux-collection), and [`Flux.listen`](/guide/concepts/effects#bridging-to-external-systems) (which disconnect without destroying the target `Instance`)
- **State helpers:** [Stores](/guide/concepts/stores), [Async](/guide/concepts/async) tasks, [Selectors](/guide/concepts/selectors), [Mapping](/guide/concepts/mapping) (`forValue`, `forKey`, `forIndex`), and [Conditionals](/guide/concepts/conditionals) (`show`, `showKeyed`, `switch`, `presence`)
- **Timers & motion nodes:** [`Flux.Clock.slot`](/guide/tips/testing#virtual-time-with-flux-clock) handles, [`Flux.spring`](/guide/motion/spring), and [`Flux.tween`](/guide/motion/tween)
- **Custom teardown items** registered with [`Flux.cleanup`](/guide/concepts/effects#cleanup-with-flux-cleanup)

Plain signals (`Flux.signal(v)`, `Flux(v)`) hold no upstream subscriptions or external resources, so scopes don't own them. Luau's garbage collector reclaims them once nothing references them.

## Nesting Scopes

Calling `Flux.scope` inside another scope creates a **child scope**. Destroying the parent destroys all remaining children, while destroying a child early unlinks it cleanly from the parent:

```luau
const session = Flux.scope(function()
	const modal, modalFrame = Flux.scope(function()
		return Flux.new "Frame" { Name = "Modal", Parent = playerGui }
	end)

	-- Close only `modalFrame` and its bindings while keeping `session` alive:
	modal:Destroy()
end)

-- Later, tear down the entire session and any remaining child scopes:
session:Destroy()
```

## Capturing the Active Scope

When creating reactions or cleanups inside an asynchronous callback (`task.delay`, a promise, or a remote callback), capture the active owner with `Flux.getOwner()` and restore it with `Flux.withOwner(owner, fn)` (which returns `fn`'s results; capture any inputs via closure):

```luau
const owner = Flux.getOwner()

task.delay(1, function()
	Flux.withOwner(owner, function()
		const toast = Flux.new "TextLabel" { Text = "Saved!", Parent = playerGui }
		Flux.cleanup(toast)
	end)
end)
```

- `Flux.withOwner(owner, fn)` restores both ownership and any [Context](/guide/concepts/context) values active where `owner` was created, without enabling dependency tracking.
- Pass `nil` as `owner` to create unowned root reactions from inside an existing scope.
- If `owner` was **already destroyed** before `withOwner` runs (for example, a late timer callback firing after a modal closed), `withOwner` disposes everything created inside `fn` as soon as `fn` returns.
- `Flux.here()` creates an empty child `Scope` under the active owner and returns a `Flux.Here` closure `(fn) -> ...`. It requires an active owner (`Flux.scope`, `Flux.mount`, etc.) and throws if called at root without one so deferred UI or subscriptions can't leak silently. Calling that closure runs `fn` inside the captured scope and context while alive, then becomes a silent no-op once destroyed.

## Disposing by Hand with `Flux.dispose`

`Flux.dispose(obj)` runs the same teardown engine right away on any `Cleanable`. It accepts a 0-arg function `() -> ()`, `Instance`, `RBXScriptConnection`, suspended `thread`, `Flux.store` proxy, or any table or userdata with a `Destroy`/`destroy`/`Disconnect`/`disconnect` method. Under `--!strict`, `Flux.store` returns a plain table `T`, so call `Flux.Store.Destroy(store)` directly (or pass `function() Flux.Store.Destroy(store) end` to `Flux.cleanup`). `Flux.dispose` also cleans both dense and sparse numeric arrays (such as `{ nil, fn }`) with cycle protection while leaving plain non-numeric record tables untouched.

```luau
const connections = {
	part.Touched:Connect(onTouched),
	part.Destroying:Connect(onGone),
}

Flux.dispose(connections) -- disconnects both immediately
```

`Flux.dispose` runs [untracked](/guide/concepts/tracking) and isolates errors via `warn` so one failing cleanup never aborts the rest. Use `Flux.dispose` to tear something down right now, and `Flux.cleanup` to attach teardown to the active owner.

## Connecting a Scope to an Instance Lifetime

When a component returns a root `Instance` that callers may `:Destroy()` directly, pass the scope to the `__CLEAN` directive. Destroying either the `Instance` or the `scope` then tears down the whole unit once.

```luau
const function Toast(message: string): Frame
	const _, frame = Flux.scope(function(scope)
		const opacity = Flux.tween(0, TweenInfo.new(0.25))

		return Flux.new "Frame" {
			BackgroundTransparency = opacity,
			Size = UDim2.fromOffset(300, 60),
			__CLEAN = scope,

			Flux.new "TextLabel" { Text = message },
		}
	end)

	return frame
end
```

The instance owns getter functions bound to its properties, but not a [spring](/guide/motion/spring#lifecycle) or [tween](/guide/motion/tween#lifecycle) node bound to one. Without the scope on `__CLEAN`, `opacity` would outlive `frame`.
