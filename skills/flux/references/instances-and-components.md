# Instances and Components

Declarative `Instance` construction (`Flux.new`), hydration (`Flux.edit`), root mounting (`Flux.mount`), portals (`Flux.portal`), directives, two-way bindings, selectors (`Flux.Find`), and strict component schemas (`Flux.own`, `Flux.prop`, `Flux.split`, `Flux.splitOwn`, `Flux.takeChildren`, `Flux.merge`).

## Exported Instance and Component Types

- `Flux.Props<ClassName, Extra = {}>`: Merges sealed class properties, events, numeric children, and directives (`__ATTR`, `__TAG`, `__EVENT`, `__REF`, `__CLEAN`) with `Extra` (`Extra` wins on conflicts).
- `Flux.Merge<Base, Extra>`: Table type merge where `Extra` overrides `Base` (unwraps `DefaultProp<T>` into optional caller fields).
- `Flux.Portal` / `Flux.Selection`: Frozen handles returned by `Flux.portal(target, children)` and `Flux.Find.*`.
- `Flux.Model<T>` / `Flux.PropValue<T>`: Branded two-way binding (`Flux.model(node)`) and `Reactive<T> | Model<T>` for model-aware props.
- `Flux.DefaultProp<T>`: Schema default marker returned by `Flux.prop(default)`.
- `Flux.Child` / `Flux.Children`: `Instance | Node<unknown> | Portal | ((Instance) -> ()) | ChildTable` (numeric children reject primitives and `Model<T>`).
- `Flux.Component<P, I = Instance>`: `(props: P) -> I`.
- `Flux.Partial<T>`, `Flux.Pick<T, G>`, `Flux.Omit<T, G>`: Type projection functions backing `Flux.split`.
- `Flux.Namespace`: Exact type of the `Flux` module table (`typeof(Flux)`).

## `Flux.new`, `Flux.edit`, `Flux.mount` and `Flux.portal`

- **`Flux.new<T>(className): (Props<Resolve<T>>) -> Resolve<T>`**: Creates an `Instance` (rejects invalid literal class names; dynamic `string` -> `Instance`), applies `Flux.Defaults[className]` when `Flux.Flags.defaults == true`, wires props/events/children, and sets `Parent` **last** (scope-owned; destroys if `edit` throws).
- **`Flux.edit<T>(instance: T & Instance): (EditProperties<T>) -> T`**: Hydrates an existing `Instance` without defaults. Claims detach prior bindings on that key; scope teardown disconnects bindings without destroying `instance`.
- **`Flux.mount(fn, target?: Reactive<Instance?>): () -> ()`**: Runs `fn()` in a root scope, mounts UI into `target` (or top-level portals if omitted), and returns idempotent `unmount()` without destroying `target`.
- **`Flux.portal(target: Reactive<Instance?>, children): Portal`**: Frozen `Portal` projecting children into `target` with creator scope ownership. **Must be returned from `Flux.mount` or embedded in `Flux.new`/`Flux.edit`**. Bare function `children` wraps as `Flux.computed(fn)`; moves on target switch and unparents on `nil`/teardown without destroying `target`.

### Property Table Processing Order

1. **Static values** assign once; `nil` table entries are no-ops.
2. **Nodes and getters** (`Text = node`, ``Text = function() return `{n()}` end``) apply synchronously on mount and batch updates to the frame flush (`Parent` also accepts `Node<Instance?>` or getter).
3. **Events** (`Activated = fn`) connect via `:Connect(fn)` with active `Flux.context` preserved.
4. **Numeric array entries** process in ascending key order:
   - `Instance`s, portals, child arrays, and child nodes (`show`, `switch`, `presence`, `for*`) parent to the target. Unpinned `GuiObject`s get sequential `LayoutOrder` (`1, 2, 3, ...`), refreshing on reorder; explicit `LayoutOrder = 0` inside `Flux.new`/`Flux.edit` stays pinned at `0` (imperative `inst.LayoutOrder = 0` beforehand is not pinned).
   - Plain nested tables **flatten** in reverse numeric order (later nested tables override earlier ones, outer keys win over all nested tables, directives merge).
   - Functions `function(inst) ... end` schedule via `Flux.Clock.defer` (Context preserved) after `Parent` is set.
   - `Flux.Find.*` selectors resolve targets and apply nested `Flux.edit` tables.
5. **`__REF` runs before `Parent`**, accumulating across nested and outer tables (nested first, outer last); `Parent` assigns last.

## Directives (`--!strict`)

`Properties<T>` seals string keys in `--!strict`: typos fail, `_Prop` listeners type-check, and grouped `__*` tables handle attrs/tags (`_attr_*`/`_tag_*`/`__attr_*`/`__tag_*` work in `--!nonstrict` or cast tables):

| Directive | Purpose and Strict Type |
|---|---|
| `__ATTR = { Key = val }` | Static, `Node`, getter, or `Flux.model(node)` attributes |
| `__TAG = tagOrTable` | Bare `string`/`Node`/getter, array, or `{ Tag = boolOrModel }` map (refcounted; falsy/`nil` skipped). Prefer `{ Tag = boolNodeOrFn }` for booleans (zero per-update diff table, zero `Flux.pick` computed); reserve `Flux.pick(nullableNode, "Tag")` for non-boolean truthiness or dynamic tag names |
| `__EVENT = { Prop = fn }` | Connects `GetPropertyChangedSignal("Prop")`; `fn` gets typed `newValue` (accumulates across nested tables like `_Prop`) |
| `__EVENT = { __ATTR = { K = fn } }` | Connects `GetAttributeChangedSignal(K)`; receives `newValue` |
| `__EVENT = { __TAG = { T = fn } }` | Connects `CollectionService` tag listener for `T`; receives `hasTag: boolean` |
| `__REF = stateOrFn` | Writes instance to `State<T?>` (annotate `Flux.signal(nil :: TextBox?)`, not bare `Flux.signal(nil)`), or calls `fn(inst)` (returned `Cleanable` binds to instance) |
| `__CLEAN = cleanableOrArray` | Binds a `Cleanable` or array `{ ... }` (`scope`, `motion`) to `Destroying` / scope lifetime |

```luau
--!strict
const inputRef = Flux.signal(nil :: TextBox?)
const query = Flux.signal("")
const box = Flux.new "TextBox" {
	Text = Flux.model(query),
	__ATTR = { Category = "Search" },
	__TAG = { HasQuery = function() return #query() > 0 end },
	__EVENT = { Text = function(newText) print(newText) end },
	__REF = inputRef,
}
```

## Two-Way Binding (`Flux.model`) and Followers (`Flux.property`)

- **`Flux.model<T>(node: { read get, read peek, read set }): Model<T>`**: Two-way binds a writable node to a property (`Text = Flux.model(node)`), `__ATTR`, or `__TAG` map entry (pushes initial value; throws on non-Node; rejects plain `T` positions).
- **Model-aware components:** Accept `Flux.PropValue<T>`, check `Flux.isModel(val)` or unwrap via `Flux.modelNode(val)` (`State<T>?`), read `Flux.read(backing or prop)`, and write back to `backing`.
- **`Flux.property(instance, key)`** (or `Flux(instance, key)`): Strictly checked read-only `Node` tracking `"PropName"`, `"$Attr"`/`"_attr_Attr"` (`Node<any>`), or `"#Tag"`/`"_tag_Tag"` (`Node<boolean>`); rejects unknown literal property names on `instance`.

## Hydration Selectors (`Flux.Find`), `Defaults` and `Flags`

Place `Flux.Find.*` at numeric indices inside `Flux.edit(root) { ... }`:
`Child`, `ChildClass` (typed), `ChildIsA` (typed), `Descendant`, `Ancestor`, `AncestorClass` (typed), `AncestorIsA` (typed), `Parent()`, `Path "A.B.^.C"`, `Query "sel"`, `QueryFirst "sel"`.

`Flux.Defaults` sets `Part` anchored, `ScreenGui`/`BillboardGui`/`SurfaceGui` `ResetOnSpawn = false`/`Sibling`, `GuiObject` `BorderSizePixel = 0`, `TextButton`/`ImageButton` `AutoButtonColor = false`, `TextBox` `ClearTextOnFocus = false`, and `UI*Layout` `SortOrder = LayoutOrder`. Passing `FontFace` suppresses default `Font`, and `Font` suppresses `FontFace`. `Flux.Flags.defaults = false` disables all defaults; `Flux.Flags.reducedMotion = true` (default) auto-snaps `spring`/`tween` when `Responsive.reducedMotion()` is `true`.

## Components, Schemas and Merging (`own`, `prop`, `split`, `splitOwn`, `takeChildren`, `merge`)

```luau
--!strict
const BASE_OWN = Flux.own({ radius = Flux.prop(8), disabled = Flux.prop(false) })
const BUTTON_OWN = Flux.own(BASE_OWN, {
	label = Flux.prop() :: Flux.Reactive<string>,
	checked = Flux.prop() :: Flux.PropValue<boolean>?,
})
export type ButtonProps = Flux.Props<"TextButton", typeof(BUTTON_OWN)>

const function ToggleButton(props: ButtonProps): TextButton
	const own, rest = Flux.splitOwn(props, BUTTON_OWN)
	const backing = Flux.modelNode(own.checked)
	const isChecked = backing or own.checked
	return Flux.new "TextButton" {
		{
			Text = own.label,
			__TAG = { Flux.pick(isChecked, "Checked") },
			Activated = function() if backing then backing:set(not backing:peek()) end end,
			Flux.corner(own.radius),
		} :: Flux.Props<"TextButton">,
		rest,
	}
end
```

- **`Flux.prop(default?)`, `Flux.own(...)` and `Flux.splitOwn(props, OWN)`:** Hoist `Flux.own(...)` to module scope so `schemasWithDefaults` caches by identity. `Flux.prop()` declares a typed slot; `Flux.prop(default)` makes it optional in `Flux.Props` and non-`nil` in `own`. Unfrozen plain tables deep-clone per split; create signals inside the component body so metatable'd defaults aren't shared. `Flux.own(...)` freezes up to 4 merged schemas; `Flux.splitOwn` is the fast single-schema `Flux.split`.
- **Single-pass `rest` forwarding:** Pass `{ { ...defaults } :: Flux.Props<"Class">, rest }` so `rest` overrides defaults in one `runEdit` pass (never binding overridden defaults), or `{ LockedProp = ..., rest }` when component keys should win. Use `Flux.edit(existing)(patch)` for hydrating or patching already-built instances.
- **`Flux.takeChildren(props, orderFrom?)`:** Extracts integer-keyed `GuiObject`s, child nodes, portals, and homogeneous child arrays into `Children`, keeping modifiers, empty `{}`, mixed arrays, `Find.*`, actions, and prop tables in `rest`. `orderFrom` monotonically numbers static and reactive children.
- **`Flux.merge(a, b?, c?, d?)`:** Returns a **frozen** shallow snapshot merging up to 4 flat prop records (rightmost non-`nil` wins per key, overwriting integer keys) without reading nodes. Mutating throws (`Flux.split` clones mutably); nest `{ defaults, props }` or chain `Flux.edit(base)(rest)` to combine children/directives.
- **Scoped components:** Wrap internal `effect`s, `Clock` handles, or bound motions in `const _, root = Flux.scope(function(scope: Flux.Scope) ... end)` and attach `__CLEAN = scope` on `root`.
