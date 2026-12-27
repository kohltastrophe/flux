---
title: Context
description: Passing dependencies down a component tree with dynamically scoped values.
outline: deep
sidebar_position: 7
---

# Context

`Flux.context(default)` passes shared values (themes, services, or active user state) down a [component](/guide/concepts/components) tree without threading props through every intermediate function.

```luau
const ThemeContext = Flux.context({
	background = Color3.fromRGB(20, 20, 24),
	text = Color3.fromRGB(235, 235, 235),
	accent = Color3.fromRGB(120, 170, 255),
})

const function ThemedButton(label: string)
	const theme = ThemeContext:get()
	return Flux.new "TextButton" {
		BackgroundColor3 = theme.accent,
		TextColor3 = theme.text,
		Text = label,
	}
end

const button = ThemeContext:provide({
	background = Color3.fromRGB(40, 20, 60),
	text = Color3.fromRGB(255, 235, 245),
	accent = Color3.fromRGB(255, 120, 200),
}, function()
	return ThemedButton("Play")
end)
```

## Creating a Context

Call `Flux.context(default)` with a fallback value returned whenever no `provide` is active. The returned `Context<T>` handle is frozen (`table.freeze`). The context value itself can be a plain table, a primitive, a [Signal](/guide/concepts/signals), or a [Store](/guide/concepts/stores).

## Providing and Reading

- **`context:provide(value, fn)`** runs `fn` with this context set to `value`, restores the previous value when `fn` returns (or throws), and returns `fn()`'s return value.
- **`context:get()`** returns the value from the innermost active `provide`, or `context.default` if none is active.

Every [Computed](/guide/concepts/computeds), [Effect](/guide/concepts/effects), [Scope](/guide/concepts/scopes), conditional or list branch (`show`, `showKeyed`, `switch`, `presence`, `forKey`, `forValue`, `forIndex`), inline property getter, and event handler created inside `provide` **remembers the context values active where it was created**. Later re-runs and [`Flux.withOwner`](/guide/concepts/scopes#capturing-the-active-scope) calls keep reading that value. A pre-existing `Computed` or branch created outside `provide` keeps the context from its own creation site.

```luau
const Theme = Flux.context("dark")
const count = Flux.signal(0)

const label = Theme:provide("light", function()
	return Flux.new "TextLabel" {
		-- Re-runs when `count` changes and still reads `"light"`
		Text = function()
			return `[{Theme:get()}] Clicks: {count()}`
		end,
	}
end)
```

## Reactive State in Context

A context slot itself isn't a reactive node. Calling `provide` sets which value a subtree receives when it mounts. When the provided value needs to change over time, pass a [Signal](/guide/concepts/signals) or [Store](/guide/concepts/stores) as the context value:

```luau
const AccentContext = Flux.context(Flux.signal(Color3.fromRGB(120, 170, 255)))

const function ActionButton()
	const accent = AccentContext:get() -- Node<Color3>
	return Flux.new "TextButton" {
		BackgroundColor3 = accent, -- bound reactively
		Text = "Confirm",
	}
end
```

## Deferred Code

Computeds, Effects, Scopes, and event handlers declared inside `Flux.new` or `Flux.edit` capture the active context automatically.

When you register a callback **outside** Flux (such as a manual `RBXScriptSignal:Connect`, a `task.delay` timer, or a callback handed to a third-party module), wrap it with `Flux.bindContext(fn)`. Each handler keeps the context it captured, even when two handlers yield and resume in a different order. Use [`Flux.withOwner`](/guide/concepts/scopes#capturing-the-active-scope) for synchronous work that needs a specific owner. If you wrap a callback at root with no active `provide`, it isolates `fn` to context defaults even when called inside another `provide`.

```luau
const onDelayedOpen = Flux.bindContext(function()
	-- Reads the ThemeContext value that was active when `onDelayedOpen` was created
	const theme = ThemeContext:get()
	openDialogWithTheme(theme)
end)

task.delay(2, onDelayedOpen)
```
