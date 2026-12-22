# Control Flow and Lists

Structural conditional mounting (`show`, `showKeyed`, `switch`, `presence`), reactive value selection (`pick`, `fallback`), keyed list mapping (`forKey`, `forValue`, `forIndex`) with empty fallbacks, and $O(1)$ list selection (`selector`).

## Exported Control-Flow Types

- `Flux.Selector<K>`: Keyed selection handle (`selector(key)`, `selector:get(key)`, `selector:Destroy()`).
- `Flux.Otherwise`: Branded catch-all branch key type (`typeof(Flux.otherwise)`) for `Flux.switch`.

## Choosing the Right Conditional

| Helper and `--!strict` Signature | Child `Scope`? | Remounts When |
|---|---|---|
| `Flux.show<S, T, F>(cond: S, truthy: (val: () -> Truthy<Unwrap<S>>) -> T, falsy?: (val: () -> Unwrap<S>) -> F)` | Yes | Truthiness flips (`Node<T?>` without `falsy`, `Node<T \| F>` with `falsy`) |
| `Flux.showKeyed<S, T, F>(src: S, truthy: (val: () -> Truthy<Unwrap<S>>) -> T, falsy?: (val: () -> Unwrap<S>) -> F)` | Yes | `src` value changes identity (`Node<T?>` or `Node<T \| F>`) |
| `Flux.switch<S>(src: S): <M>(map: M) -> Node<SwitchReturn<M, Unwrap<S>>>` | Yes | `src` switches branch key (unions branch return types; `[Flux.otherwise]` drops `?`) |
| `Flux.presence<C, T>(cond: C, child: (exiting: Node<boolean>, done: () -> (), value: () -> Truthy<Unwrap<C>>) -> T): Node<T?>` | Yes | After exit animation calls `done()` |
| `Flux.pick(cond: unknown, whenTrue: A, whenFalse?: B)` | No | Never (derives a `Node` value) |
| `Flux.fallback<V, D>(value: V, default: D): Node<NonNil<Unwrap<V>> \| Unwrap<D>>` | No | Never (`nil`-only default) |

## Structural Conditionals (`show`, `showKeyed`, `switch`, `presence`)

- **`Flux.show` vs `Flux.showKeyed`:** `show` keeps its mounted subtree alive across distinct truthy values (`val()` reads the narrowed `Truthy` value). Use `showKeyed` when changing identity (e.g., switching `selectedUser`) must tear down local signals and rebuild the subtree.
- **`Flux.switch` and `Flux.otherwise`:** Mounts the matching branch in a child scope. Use `[Flux.otherwise]` (branded `Flux.Otherwise`) as the catch-all fallback (moving between two unmatched keys keeps the `otherwise` branch mounted and drops `?` from the returned `Node`). Under `--!strict`, branches returning different classes unify into a union (`Node<Frame | TextLabel>`) automatically.
- **`Flux.presence`:** Keeps the outgoing subtree alive while `exiting()` is `true` until `done()` runs; the 3rd arg `value()` returns the narrowed truthy payload (holding the last truthy value during exit). If `cond` turns truthy before `done()`, `exiting()` flips back to `false` without remounting.
- **Context inside branches:** Branch callbacks inherit the `Flux.context` active where the conditional was created (and root-created conditionals stay isolated to defaults).
- **Branch ownership:** Unlike `for*`, `show`/`showKeyed`/`switch`/`presence` only auto-destroy `Flux.new`/scope-owned instances on branch exit; borrowed raw `Instance.new` instances stay alive unless wrapped with `Flux.new` or registered via `Flux.cleanup`.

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

All three list mappers cache each rendered entry in its own child `Scope` and run callbacks **untracked**. On removal, they dispose the entry's scope and any returned `Instance` (leaving non-`Instance` return values untouched). Each mapper accepts an optional trailing **`fallback: (() -> F)?`** mounted whenever `list` is empty (`{}`) or `nil`, returning `Node<{ U | NonUnknown<F> }>`. Row and fallback callbacks inherit the creation-site `Flux.context` (root-created mappers stay isolated).

| Helper and `--!strict` Signature | Keyed By | When to Use |
|---|---|---|
| **`Flux.forKey<L, U, F>(list: L, keyOf: (item: Item<L>) -> unknown, mapFn: (index: Node<number>, item: Node<Item<L>>) -> U, fallback?: () -> F)`** | `keyOf(item)` | **Default for records/snapshots** with stable IDs (`item.id`). Reuses instances when fresh snapshot tables arrive, updating both `index` and `item` nodes |
| **`Flux.forValue<L, U, F>(list: L, mapFn: (index: Node<number>, value: Item<L>) -> U, fallback?: () -> F)`** | Item identity (`v`) | Unique object references or `Instance`s that reorder without changing identity. Bind `LayoutOrder = index` |
| **`Flux.forIndex<L, U, F>(list: L, mapFn: (index: number, item: Node<Item<L>>) -> U, fallback?: () -> F)`** | Slot index (`i`) | Arrays of primitives (`string`, `number`, `boolean`) or fixed-slot grids where duplicate values can appear |

```luau
--!strict
type Row = { id: number, name: string, score: number }
const rows = Flux.signal({ { id = 1, name = "Ada", score = 10 } } :: { Row })

const rendered = Flux.forKey(rows, function(row: Row)
	return row.id
end, function(index: Flux.Node<number>, item: Flux.Node<Row>)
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

- **Key and layout rules:** Bind `LayoutOrder = index` on `GuiObject` rows so UI layouts reorder reused instances visually. If `keyOf(item)` returns `nil`, `forKey` keys that entry by `item`; duplicate keys, `nil` items, or `NaN` warn. Never pass duplicate primitives to `forValue` (use `forIndex` instead). When calling both `item:peek()` and `item()` inside `forKey`, annotate `item: Flux.Node<Row>` so New Solver does not reduce `item` to `never`.

## $O(1)$ List Selection (`Flux.selector`)

Reading `selectedId() == row.id` inside $N$ rows wakes all $N$ rows on every change. **`Flux.selector<S, K>(source: S, equals?: (sourceVal: Unwrap<S>, key: K) -> boolean): Selector<K>`** allocates lazy per-key boolean nodes so updating `source` wakes at most 2 rows ($O(1)$ with default `==`; supplying a custom `equals` falls back to scanning all live keys in $O(K)$). `nil` keys match normally; `NaN` keys never crash table indexing and avoid `NaN -> NaN` churn, while default `==` evaluates `selector(0/0)` to `false` unless custom `equals` is supplied.

```luau
--!strict
const selectedId = Flux.signal(nil :: number?)
const isSelected = Flux.selector(selectedId) -- leave 1-arg calls unannotated

Flux.forKey(rows, function(r: Row) return r.id end, function(index, row: Flux.Node<Row>)
	const id = row:peek().id -- invariant for this keyed row; avoids re-running selection on score/name edits
	return Flux.new "TextButton" {
		LayoutOrder = index,
		Flux.tag("Selected", function() return isSelected(id) end),
		Activated = function() selectedId(id) end,
	}
end)
```

- **Strict typing note:** Calling `Flux.selector(source)` with 1 argument leaves `K` inferred from `selector(key)` call sites (or annotate `: Flux.Selector<K>` explicitly). Reading a destroyed selector throws (`isSelected:Destroy()`).
