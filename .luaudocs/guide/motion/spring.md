---
title: Spring
description: Physics-based, interruptible spring animations in Flux.
outline: deep
sidebar_position: 1
---

# Spring

`Flux.spring(target, frequency?, damping?, initialVelocity?, reducedMotion?)` returns a reactive node driven by damped harmonic motion. When its target changes mid-flight, a spring preserves its momentum and smoothly redirects toward the new goal instead of snapping.

```luau
const xPosition = Flux.spring(0, 2, 0.8)

const ui = Flux.new "Frame" {
	Size = UDim2.fromOffset(100, 100),
	Position = function()
		return UDim2.fromOffset(xPosition(), 0)
	end,
}

-- Smoothly animate toward 200
xPosition:set(200)
```

## Basic Usage

`Flux.spring` takes up to five arguments:

1. **`target`**: The initial value (or reactive source) the spring moves toward.
2. **`frequency`** *(optional, default `1`)*: Speed in cycles per second (values `<= 0` clamp to `1e-4`). Higher values move faster.
3. **`damping`** *(optional, default `1`)*: How the spring settles (values `<= 0` clamp to `1e-4`):
   - **`1` (Critically Damped):** Approaches the target quickly and stops without overshoot.
   - **`< 1` (Underdamped):** Overshoots the target and bounces before settling.
   - **`> 1` (Overdamped):** Eases slowly into the target without bouncing.
4. **`initialVelocity`** *(optional)*: Starting velocity per second, in the target's type (read once via `Flux.raw`, not tracked reactively; silently ignored if its unwrapped type differs from `target`, whereas `:setVelocity` throws on mismatch). Omit to start at rest.
5. **`reducedMotion`** *(optional)*: Per-spring override matching `TweenConfig.reducedMotion`. Pass `false` to opt an essential spring out of global reduced motion, `true` to always snap immediately, or omit (`nil`) to follow `Flux.Flags.reducedMotion` and `Flux.Responsive.reducedMotion()`.

A spring works like a standard [Signal](/guide/concepts/signals). Read it with `spring()` or `:get()`, retarget it with `spring:set(newGoal, force?)`, call `spring:update(fn)` to derive a new goal untracked from its current **target** (not mid-flight value), and bind it directly to Instance properties. If a reactive target starts at `nil`, the spring transitions smoothly into spring stepping as soon as the target yields its first animatable value.

A reactive target sets the goal at the next flush after you create the spring, and again each time it changes. A `:set`, `:update`, or `:snap` holds until then, so `spring:snap(0)` right after creating one makes it start at `0` and animate to the target.

> [!NOTE] Automatic Reduced Motion
> When `Flux.Flags.reducedMotion` is `true` (the default) and [`Flux.Responsive.reducedMotion()`](/guide/utilities/responsive#reduced-motion) is enabled, springs snap directly to their target (including snapping in-flight springs immediately if the player toggles Reduced Motion mid-animation). Pass `false` as the fifth `reducedMotion` argument to opt an essential spring out, or set `Flux.Flags.reducedMotion = false` to opt out globally.

## Reactive Targets

Pass a [Signal](/guide/concepts/signals), [Computed](/guide/concepts/computeds), or plain function `() -> T` as `target` to retarget the spring automatically whenever its dependencies change:

```luau
const isHovering = Flux.signal(false)

const buttonSize = Flux.spring(function()
	return if isHovering() then UDim2.fromScale(1.1, 1.1) else UDim2.fromScale(1, 1)
end, 3, 0.75)

const myButton = Flux.new "TextButton" {
	Size = buttonSize,
	Text = "Hover Me",
	MouseEnter = function()
		isHovering:set(true)
	end,
	MouseLeave = function()
		isHovering:set(false)
	end,
}
```

`frequency` and `damping` also accept reactive nodes or functions, so you can retune the spring's physics on the fly.

## Velocity Control: Impulse & Set Velocity

Springs expose two methods to manipulate velocity directly without changing the target:

- **`spring:impulse(delta)`**: Adds `delta` (in units per second) to the current velocity. Multiple impulses accumulate.
- **`spring:setVelocity(velocity)`**: Replaces the current velocity outright.

Both take a value of the spring's datatype and wake a settled spring right away:

```luau
const y = Flux.spring(0, 4, 0.6)

-- Kick upward at 800 px/s, then let the spring settle back to 0
const function onHit()
	y:impulse(-800)
end

-- Cancel in-flight momentum
const function onGrab()
	y:setVelocity(0)
end
```

## Snap & Instant Placement {#snap}

When you need to reposition a spring immediately without a transition (for example, on initial open or while dragging), use `:snap()` or `:setCurrent()`:

- **`spring:snap(value?)`**: Sets both the target and current animated value to `value` (or to the spring's current target when `value` is omitted) and zeroes velocity, putting the spring at rest right away.
- **`spring:setCurrent(value)`**: Sets the current animated value to `value` while preserving the existing target and velocity, waking the spring so it animates from `value` back toward its target.

```luau
const offset = Flux.spring(0, 3, 0.85)

-- Jump directly to 100 at rest (no animation)
offset:snap(100)

-- Displace the current position to 140, then settle directly to its target later
offset:setCurrent(140)
offset:snap()
```

`:impulse()`, `:setVelocity()`, and `:setCurrent()` are spring-only (calling them on a [Tween](/guide/motion/tween) warns and does nothing) and are ignored while reduced motion is active on the spring (unless `reducedMotion = false` was passed), whereas `:snap(value?)` works on both Springs and Tweens. Calling any motion method on an already-destroyed node warns and does nothing.

## Lifecycle

When created inside a [Scope](/guide/concepts/scopes), a spring's per-frame step registration cleans up automatically when the scope is destroyed. To stop and dispose a spring early, call `spring:Destroy()`.

> [!CAUTION] A Bound Spring Is Not Owned by Its Instance
> `Flux.new` and `Flux.edit` own a getter function bound to a property (`Position = function() ... end`), whereas a spring passed straight to a property (`Position = Flux.spring(fn)`) only attaches a property binding. Created outside any owner, a spring with a reactive `target`, `frequency`, or `damping` keeps its driving Effect subscribed to those sources after the instance is destroyed. Create the spring inside a [Scope](/guide/concepts/scopes) that tears down with the instance, or pass it to `Flux.clean(...)`.

```luau
const _, button = Flux.scope(function(scope)
	return Flux.new "TextButton" {
		Size = Flux.spring(function()
			return if isHovering() then UDim2.fromScale(1.1, 1.1) else UDim2.fromScale(1, 1)
		end, 3, 0.75),
		Flux.clean(scope), -- destroying `button` destroys the scope, which owns the spring
	}
end)
```

<!--@include: ./_snippets/data-types.md-->
