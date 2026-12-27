# Control Flow and Lists

Structural conditional mounting (`show`, `showKeyed`, `switch`, `presence`), reactive value selection (`pick`, `fallback`), keyed list mapping (`forKey`, `forValue`, `forIndex`) with empty fallbacks, and `O(1)` list selection (`selector`).

## Exported Control-Flow Types

- `Flux.Selector<K>`: Keyed selection handle (`selector(key)`, `selector:get(key)`, `selector:Destroy()`).
- `Flux.Otherwise`: Unique sentinel key type of `Flux.otherwise` for catch-all branches in `Flux.switch`.

## Choosing the Right Conditional

| Helper and `--!strict` Signature | Child `Scope`? | Remounts When |
|---|---|---|
| `Flux.show<S, T, F>(cond: S, truthy: (val: () -> Truthy<Unwrap<S>>) -> T, falsy?: (val: () -> Unwrap<S>) -> F)` | Yes | Truthiness flips (`Node<T?>` without `falsy`, `Node<T \| F>` with `falsy`) |
| `Flux.showKeyed<S, T, F>(src: S, truthy: (val: () -> Truthy<Unwrap<S>>) -> T, falsy?: (val: () -> Unwrap<S>) -> F)` | Yes | `src` value changes identity (`Node<T?>` or `Node<T \| F>`) |
| `Flux.switch<S>(src: S): <M>(map: M) -> Node<SwitchReturn<M, Unwrap<S>>>` | Yes | `src` switches branch key (unions branch return types; `[Flux.otherwise]` drops `?`) |
| `Flux.presence<C, T>(cond: C, child: (exiting: () -> boolean, done: () -> (), value: () -> Truthy<Unwrap<C>>) -> T): Node<T?>` | Yes | After exit animation calls `done()` |
| `Flux.pick(cond: unknown, whenTrue: A, whenFalse?: B)` | No | Never (derives a `Node` value) |
| `Flux.fallback<V, D>(value: V, default: D): Node<NonNil<Unwrap<V>> \| Unwrap<D>>` | No | Never (`nil`-only default) |

## Structural Conditionals (`show`, `showKeyed`, `switch`, `presence`)

- **`Flux.show` vs `Flux.showKeyed`:** `show` keeps its subtree alive across truthy values (`val()` reads narrowed `Truthy`); `showKeyed` tears down and rebuilds on identity change.
- **`Flux.switch` and `Flux.otherwise`:** Mounts matching branch in a child scope. `[Flux.otherwise]` stays mounted across unmatched keys and drops `?`; mixed branch classes union automatically (`Node<Frame | TextLabel>`).
- **`Flux.presence`:** Keeps the outgoing subtree alive while `exiting()` is `true` until `done()` runs; 3rd arg `value()` holds the last truthy payload. Flipping truthy before `done()` resets `exiting()` to `false` without remounting.
- **Context, ownership, and read-only outputs:** Branches inherit creation-site `Flux.context` (root-created conditionals stay isolated) and auto-destroy only `Flux.new`/scope-owned instances (not raw `Instance.new` unless registered via `Flux.cleanup`). `show`/`showKeyed`/`switch`/`presence` return read-only `Node`s whose `:set`/`:update` throw at runtime.

```luau
--!strict
const view: Flux.Node<GuiObject> = Flux.switch(profile.state)({
	pending = function()
		return Flux.new "TextLabel" { Text = "Loading..." }
	end,
	[Flux.otherwise] = function(state)
		return Flux.new "Frame" { Name = function() return `State: {state()}` end }
	end,
})

const drawer: Flux.Node<Frame?> = Flux.presence(selectedUser, function(exiting, done, user)
	Flux.effect(function()
		if exiting() then
			Flux.Clock.delay(0.2, done)
		end
	end)
	return Flux.new "Frame" {
		Flux.tag("Exiting", exiting),
		Flux.new "TextLabel" { Text = function() return user().name end },
	}
end)
```

## Value Conditionals (`pick` and `fallback`)

- **`Flux.pick(condition, whenTrue, whenFalse?)`**: Lazy reactive ternary reading only the active branch (all arguments may be plain values, `Node`s, or getters). Useful inside `Flux.tag` for non-boolean truthiness: `Flux.tag(Flux.pick(user, "SignedIn"))` produces `"SignedIn"` or `nil`.
- **`Flux.fallback(value, default)`**: Returns `value` whenever non-`nil` (preserving `false`), falling back to `default` only when `value` is `nil`. Always prefer `Flux.fallback(props.enabled, true)` over `props.enabled or true` for optional boolean props.

## Keyed List Mapping (`forKey`, `forValue`, `forIndex`)

All three list mappers cache each rendered entry in its own child `Scope` and run callbacks **untracked**. On removal, they dispose the entry's scope and any returned `Instance` (including raw `Instance.new` values returned directly; leaving non-`Instance` values untouched). Each mapper accepts an optional trailing **`fallback: (() -> F)?`** mounted whenever `list` is empty (`{}`) or `nil`, with the fallback at index `1` even for string-keyed input. Row and fallback callbacks inherit the creation-site `Flux.context` (root-created mappers stay isolated).

| Helper and `--!strict` Signature | Keyed By | When to Use |
|---|---|---|
| **`Flux.forKey<L, U, F>(list: L, keyOf: (item: Item<L>) -> unknown, mapFn: (index: () -> number, item: () -> Item<L>) -> U, fallback?: () -> F)`** | `keyOf(item)` | **Default for records/snapshots** with stable IDs (`item.id`). Reuses instances when fresh snapshot tables arrive, updating both `index` and `item` nodes (`index` returns `number` for arrays or `K` for dicts) |
| **`Flux.forValue<L, U, F>(list: L, mapFn: (index: () -> Key<L>, value: Item<L>) -> U, fallback?: () -> F)`** | Item identity (`v`) | Unique object references or `Instance`s that reorder without changing identity. Bind `LayoutOrder = index` |
| **`Flux.forIndex<L, U, F>(list: L, mapFn: (index: Key<L>, item: () -> Item<L>) -> U, fallback?: () -> F)`** | Slot index (`i`) | Arrays of primitives (`string`, `number`, `boolean`), fixed-slot grids, or dict keys (`K`) where duplicate values can appear |

```luau
--!strict
type Row = { id: number, name: string, score: number }
const rows = Flux.signal({ { id = 1, name = "Ada", score = 10 } } :: { Row })

const rendered = Flux.forKey(rows, function(row: Row)
	return row.id
end, function(index: () -> number, item: () -> Row)
	return Flux.new "TextButton" {
		LayoutOrder = index,
		Text = function()
			const r = item()
			return `#{index()} {r.name}: {r.score}`
		end,
	}
end, function()
	return Flux.new "TextLabel" { Text = "No players yet" }
end)
```

- **Key and layout rules:** Bind `LayoutOrder = index` so UI layouts reorder reused instances. `nil` keys fall back to `item`; duplicate keys, `nil` items, or `NaN` warn. Use `forIndex` (never `forValue`) for duplicate primitives. Read invariant fields untracked via `Flux.raw(item)`.

## `O(1)` List Selection (`Flux.selector`)

**`Flux.selector<S, K>(source: S, equals?: (sourceVal: Unwrap<S>, key: K) -> boolean): Selector<K>`** allocates lazy per-key boolean nodes so changes wake at most 2 rows (`O(1)` default `==`; custom `equals` scans all live keys in `O(K)`). `nil` keys match normally; `NaN` keys never crash and avoid `NaN -> NaN` churn (default `==` evaluates `selector(0/0)` to `false`).

```luau
--!strict
const selectedId = Flux.signal(nil :: number?)
const isSelected = Flux.selector(selectedId)

Flux.forKey(rows, function(r: Row) return r.id end, function(index: () -> number, row: () -> Row)
	const id = Flux.raw(row).id -- invariant for this keyed row; avoids re-running selection on score/name edits
	return Flux.new "TextButton" {
		LayoutOrder = index,
		Flux.tag("Selected", function() return isSelected(id) end),
		Activated = function() selectedId:set(id) end,
	}
end)
```

- **Strict typing note:** 1-arg `Flux.selector(source)` infers `Selector<Unwrap<S>>` directly from `source`, while 2-arg `Flux.selector(source, equals)` infers `K` from `equals`. Reading a destroyed selector throws (`isSelected:Destroy()`).
