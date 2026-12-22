# Instances and Components

Declarative `Instance` construction (`Flux.new`), hydration (`Flux.edit`), root mounting (`Flux.mount`), portals (`Flux.portal`), directives, two-way bindings, selectors (`Flux.Find`), and strict component schemas (`Flux.own`, `Flux.prop`, `Flux.split`, `Flux.splitOwn`, `Flux.takeChildren`, `Flux.merge`).

## Exported Instance and Component Types

- `Flux.Props<ClassName, Extra = {}>`: Merges class properties, events, and numeric children/directives with `Extra` (`Extra` wins).
- `Flux.Merge<Base, Extra>`: Merges table types (`Extra` wins; unwraps `DefaultProp<T>` to optional caller fields).
- `Flux.Portal` / `Flux.Directive` / `Flux.Selection`: Frozen descriptors from `Flux.portal`, `Flux.attr`/`tag`/`changed`/`ref`/`clean`, and `Flux.Find.*`.
- `Flux.Model<T>` / `Flux.PropValue<T>`: Two-way binding (`Flux.model(node)`) and `Reactive<T> | Model<T>`.
- `Flux.DefaultProp<T>`: Schema default marker from `Flux.prop(default)`.
- `Flux.Child` / `Flux.Children`: `Instance | Node<unknown> | Portal | Directive | ((Instance) -> ()) | ChildTable`.
- `Flux.Component<P, I = Instance>`, `Flux.Partial<T>`, `Flux.Pick<T, G>`, `Flux.Omit<T, G>`, `Flux.Namespace` (`typeof(Flux)`).

## `Flux.new`, `Flux.edit`, `Flux.mount` and `Flux.portal`

- **`Flux.new<T>(className): (Props<Resolve<T>>) -> Resolve<T>`**: Creates an `Instance` (rejects invalid literal class names; dynamic `string` -> `Instance`), applies `Flux.Defaults[className]` when `Flux.Flags.defaults == true`, wires props/events/children/directives, and sets `Parent` **last** (scope-owned; destroys on throw).
- **`Flux.edit<T>(instance: T & Instance): (EditProperties<T>) -> T`**: Hydrates an existing `Instance` without defaults. Claims detach prior bindings on that key; scope teardown disconnects bindings without destroying `instance`.
- **`Flux.mount(fn, target?: Reactive<Instance?>): () -> ()`**: Runs `fn()` in a root scope, mounts UI into `target` (or top-level portals if omitted), and returns idempotent `unmount()` without destroying `target`.
- **`Flux.portal(target: Reactive<Instance?>, children): Portal`**: Projects children into `target` with creator scope ownership (**must be returned from `Flux.mount` or embedded in `Flux.new`/`Flux.edit`**). Bare function `children` wraps as `Flux.computed(fn)`; moves on target switch and unparents on `nil`/teardown without destroying `target`.

### Property Table Processing Order

1. **Static values** assign once; `nil` entries are no-ops.
2. **Nodes and getters** (`Text = node`, ``Text = function() return `{n()}` end``) apply synchronously on mount and flush per frame (`Parent` also accepts `Node<Instance?>` or getter).
3. **Events** (`Activated = fn`) connect via `:Connect(fn)` with active `Flux.context` preserved.
4. **Numeric array entries** process in ascending key order:
   - `Instance`s, portals, child arrays, and child nodes (`show`, `switch`, `presence`, `for*`) parent with sequential `LayoutOrder` (`1, 2, ...`) on unpinned `GuiObject`s; explicit `LayoutOrder = 0` in the table stays pinned.
   - Plain nested tables **flatten** in reverse numeric order (rightmost and outer keys win; directives compose).
   - Functions `function(inst) ... end` defer via `Flux.Clock.defer` (Context preserved) after `Parent`.
   - `Flux.Find.*` selectors resolve targets and apply nested `Flux.edit` tables.
5. **`Flux.ref` runs before `Parent`** (nested first, outer last); `Parent` assigns last. `Flux.clean` registers immediately so teardown runs even on throw.

## Directives (`--!strict`)

Place directives at numeric slots in `Flux.new` / `Flux.edit` (legacy `__ATTR`/`__TAG`/`__EVENT`/`__REF`/`__CLEAN` and `_Prop`/`_attr_*`/`_tag_*` keys were removed):

| Directive | Purpose and Strict Type |
|---|---|
| `Flux.attr(name, val)` / `Flux.attr { K = val }` | Static, `Node`, getter, `Flux.model(node)`, or `nil` (clears) attributes; `Flux.attr(inst, name)` reads `Node<any>` |
| `Flux.tag(name)` / `Flux.tag(name, cond)` / `Flux.tag(spec)` | Static tag, named bool/`Node`/getter/`Flux.model`, dynamic source, or `{ "A", B = cond }` (refcounted; falsy skipped); `Flux.tag(inst, tag)` reads `Node<boolean>`. Prefer `Flux.tag("Active", boolNodeOrFn)` over boolean `Flux.pick` |
| `Flux.changed(prop, fn)` / `Flux.changed { P = fn }` | `GetPropertyChangedSignal(prop)` listener (`newValue`); accumulates across nested tables |
| `Flux.changed.attr(name, fn)` / `{ K = fn }` | `GetAttributeChangedSignal(name)` listener (`newValue`) |
| `Flux.changed.tag(tag, fn)` / `{ T = fn }` | `CollectionService` tag listener (`present: boolean`) |
| `Flux.ref(stateOrFn)` | Writes instance to `State<T?>` (`Flux.signal(nil :: TextBox?)`), or calls `fn(inst)` (returned `Cleanable` attaches) |
| `Flux.clean(...cleanables)` | Variadic; binds `Cleanable`s (`scope`, `motion`, `conn`, arrays; skips `nil`) to `Destroying` / scope |

```luau
--!strict
const inputRef = Flux.signal(nil :: TextBox?)
const query = Flux.signal("")
const box = Flux.new "TextBox" {
	Text = Flux.model(query),
	Flux.attr("Category", "Search"),
	Flux.tag("HasQuery", function() return #query() > 0 end),
	Flux.changed("Text", function(newText: string) print(newText) end),
	Flux.ref(inputRef),
}
```

## Two-Way Binding (`Flux.model`) and Followers (`Flux.property`, `Flux.attr`, `Flux.tag`)

- **`Flux.model<T>(node: { read get, read peek, read set }): Model<T>`**: Two-way binds a writable node to a property (`Text = Flux.model(node)`), `Flux.attr`, or named `Flux.tag` entry (pushes initial value; throws on non-Node; rejects plain `T` positions).
- **Model-aware components:** Accept `Flux.PropValue<T>`, check `Flux.isModel(val)` or unwrap via `Flux.modelNode(val)` (`State<T>?`), read `Flux.read(backing or prop)`, and write back to `backing`.
- **`Flux.property(instance, prop)`** (or `Flux(instance, prop)`): Strictly checked read-only `Node<PropertyType>` tracking an instance property (rejects unknown literal property names on `instance`).
- **`Flux.attr(instance, name)` / `Flux.tag(instance, tag)`**: Read-only `Node<any>` tracking an attribute and `Node<boolean>` tracking a `CollectionService` tag.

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
			Flux.tag(Flux.pick(isChecked, "Checked")),
			Activated = function() if backing then backing:set(not backing:peek()) end end,
			Flux.corner(own.radius),
		} :: Flux.Props<"TextButton">,
		rest,
	}
end
```

- **`Flux.prop(default?)`, `Flux.own(...)` and `Flux.splitOwn(props, OWN)`:** Hoist `Flux.own(...)` to module scope so `schemasWithDefaults` caches by identity. `Flux.prop()` declares a typed slot; `Flux.prop(default)` makes it optional in `Flux.Props` and non-`nil` in `own`. Unfrozen plain tables deep-clone per split; create signals inside the component body so metatable'd defaults aren't shared. `Flux.own(...)` freezes up to 4 merged schemas; `Flux.splitOwn` is the fast single-schema `Flux.split`.
- **Single-pass `rest` forwarding:** Pass `{ { ...defaults } :: Flux.Props<"Class">, rest }` so `rest` overrides defaults in one `runEdit` pass (never binding overridden defaults), or `{ LockedProp = ..., rest }` when component keys should win. Use `Flux.edit(existing)(patch)` for hydrating or patching already-built instances.
- **`Flux.takeChildren(props, orderFrom?)`:** Extracts integer-keyed `GuiObject`s, child nodes, portals, and homogeneous child arrays into `Children`, keeping modifiers, directives (`Flux.attr`/`tag`/`changed`/`ref`/`clean`), empty `{}`, mixed arrays, `Find.*`, actions, and prop tables in `rest`. `orderFrom` monotonically numbers static and reactive children.
- **`Flux.merge(a, b?, c?, d?)`:** Returns a **frozen** shallow snapshot merging up to 4 flat prop records (rightmost non-`nil` wins per key, overwriting integer keys) without reading nodes. Mutating throws (`Flux.split` clones mutably); nest `{ defaults, props }` or chain `Flux.edit(base)(rest)` to combine children/directives.
- **Scoped components:** Wrap internal `effect`s, `Clock` handles, or bound motions in `const _, root = Flux.scope(function(scope: Flux.Scope) ... end)` and attach `Flux.clean(scope)` on `root`.
