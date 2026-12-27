---
title: Error Handling
description: Managing errors and isolating failures across the reactive graph in Flux.
outline: deep
sidebar_position: 2
---

# Error Handling

Unhandled errors inside reactive computations or async tasks can interrupt UI updates when left uncontained. Flux provides [`Flux.safe`](#structured-error-handling-flux-safe) for reactive error boundaries, built-in error containment in [`Flux.async`](#asynchronous-errors) and [Effects](#reactive-graph-errors), and isolated teardown via [Scopes](#scope-safety).

## Structured Error Handling (`Flux.safe`) {#structured-error-handling-flux-safe}

`Flux.safe(tryFn, fallback, equals?)` wraps a computation in a self-healing reactive error boundary. It returns a [Computed](/guide/concepts/computeds) node that evaluates `tryFn`. If `tryFn` or any descendant effect created inside it throws, it returns `fallback` (or calls `fallback(err, reset)` whenever `type(fallback) == "function"`):

```luau
const HttpService = game:GetService("HttpService")
const rawJson = Flux.signal('{"malformed JSON')
local retry: (() -> ())? = nil

const parsed = Flux.safe(function(): { ok: boolean }?
	return HttpService:JSONDecode(rawJson())
end, function(err: unknown, reset: () -> ()): { ok: boolean }?
	warn("JSON parse failed:", err)
	retry = reset
	return nil
end)

print(parsed()) -- nil (after warning)

-- Self-healing: fixing `rawJson` automatically re-evaluates `parsed`,
-- or call `retry()` later to attempt `tryFn` again manually
rawJson:set('{"ok": true}')
const result = parsed()
print(result and result.ok) -- true
```

The fallback receives the error as it was thrown, ready to show or check, and the full stack trace goes to the output.

Any reactive dependencies read before `tryFn` threw remain tracked, so updating `rawJson` re-runs `parsed` and recovers cleanly. When `tryFn` throws, Flux disposes any partial child scopes, effects, and cleanups created before the failure immediately prior to invoking `fallback`. Calling `reset()` forces `tryFn` to re-run even when no tracked signal changed (such as retrying a time-dependent or external check), while calling `reset` after `parsed` heals or is destroyed does nothing. Call `reset()` only from events or deferred tasks; calling it synchronously inside `fallback` logs a warning. The `fallback` handler itself runs **untracked** under the `safe` node's owner so fallback logging or recovery reads don't subscribe the computation to unintended dependencies.

## Asynchronous Errors

[`Flux.async`](/guide/concepts/async) runs its task inside `pcall` automatically. If the task throws, `.error` captures the error string and `.loading` settles to `false` without crashing the thread:

```luau
const Players = game:GetService("Players")
const userId = Flux.signal(123)

const profile = Flux.async(userId, function(id)
	return Players:GetNameFromUserIdAsync(id)
end)

const statusLabel = Flux.new "TextLabel" {
	Text = function()
		if profile.error() then
			return `Error: {profile.error()}`
		end
		return profile.data() or "Loading..."
	end,
}
```

## Reactive Graph Errors

Flux isolates failures across the graph so one broken node never corrupts the rest of the frame:

- **Computeds:** If an unprotected Computed throws, whoever reads it gets the error, and each later read runs it again. When a dependency read before the error changes, the Computed re-evaluates and heals if the new run succeeds.
- **Effects:** If an [Effect](/guide/concepts/effects) throws during a flush, Flux logs a warning (`[Flux] suppressed effect error:`) and continues flushing all remaining queued effects. If a cleanup registered with `Flux.cleanup` throws, Flux warns and finishes running the remaining cleanups.
- **Yields:** Effects and computeds [can't yield](/guide/concepts/effects#effects-cant-yield). One that does fails like any other error, and the rest of the flush continues.
- **Runaway Loop Protection:** If a self-triggering Effect runs `100` times in a single flush (re-queuing itself on the 100th run), Flux warns and disposes that offending Effect so the frame never hangs. `Flux.safe` also stops with a warning after `100` tries in a single flush, usually because a fallback writes what its boundary reads. A boundary's first effect error in a flush is still caught, however many boundaries fail. Only boundaries that fail again use up the tries, and so do boundaries created after an error in that flush.

## Scope Safety

Calling `:Destroy()` on a [Scope](/guide/concepts/scopes) (or passing items to [`Flux.dispose`](/guide/concepts/scopes#disposing-by-hand-with-flux-dispose)) isolates cleanup errors. Even if one cleanup callback throws, Flux logs a warning and finishes tearing down every remaining instance, connection, and child scope.
