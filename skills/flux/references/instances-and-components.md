# Instances and Components

Declarative `Instance` construction (`Flux.new`), hydration (`Flux.edit`), root mounting (`Flux.mount`), portals (`Flux.portal`), directives, two-way bindings, selectors (`Flux.Find`), and strict component schemas (`Flux.own`, `Flux.prop`, `Flux.split`, `Flux.splitOwn`, `Flux.takeChildren`, `Flux.merge`).

## Exported Instance and Component Types

- `Flux.Props<ClassName, Extra = {}>`: Merges writable class properties, events, and children/directives for any class name (`"Frame"`, `"GuiObject"`, `"BasePart"`) or `Instance`/table type with `Extra` (`Extra` wins). `Flux.Listeners<ClassName>` types `Flux.changed` maps (including read-only props).
- `Flux.Merge<Base, Extra>`: Merges table types (`Extra` wins; `Flux.prop` defaults become optional).
- `Flux.Portal` / `Flux.Template<T = Instance>` / `Flux.Directive<T = Instance>` / `Flux.Selection`: Descriptors from `Flux.portal`, `Flux.template`, `Flux.attr`/`tag`/`changed`/`ref`/`clean` (contravariant in `T`), and `Flux.Find.*`.
- `Flux.Model<T>` / `Flux.PropValue<T>`: Two-way binding (`Flux.model`) and `Reactive<T> | Model<T>`.
- `Flux.Child` / `Flux.Children` / `Flux.PortalChild`: Numeric children (`Instance | Node<unknown> | Portal | Directive | Selection | ((Instance) -> ()) | ChildTable`); `PortalChild` accepts `Instance | Node<unknown> | Portal | (() -> unknown)` arrays.
- `Flux.Pick<T, G>`, `Flux.Omit<T, G>`: Projection helpers used by `Flux.split` / `Flux.splitOwn`.

## `Flux.new`, `Flux.edit`, `Flux.bind`, `Flux.template`, `Flux.mount` and `Flux.portal`

- **`Flux.new<T>(className): (Props<Resolve<T>>) -> Resolve<T>`**: Creates `Instance` (rejects invalid literal class names; dynamic `string` -> `Instance`), applies `Flux.Defaults[className]` when `Flux.Flags.defaults == true`, wires props/events/children/directives, sets `Parent` **last** (scope-owned; destroys on throw).
- **`Flux.edit<T>(instance: T & Instance): (Flux.Props<T>) -> T`**: Hydrates existing `Instance` without defaults. Claims detach prior bindings per key; scope teardown disconnects bindings without destroying `instance`.
- **`Flux.bind(inst, prop, src)` / `Flux.bind.attr(inst, name, src): () -> ()`**: Zero-table reactive binding for a `Node`, `createSignal`/`createMemo` getter, derived function, `Flux.model`, or static value. Attaches to owned scope/template cleanup or `Destroying`; overwrites prior bindings on that key.
- **`Flux.template "Class" { ... }` / `Flux.template(prefab): Template<T>`**: Pre-builds a static prototype once (`Defaults` applied once, pre-compiled slot paths). Call `Tpl(rootProps?, slotProps?)` to hydrate, `Tpl:clone()` for zero-table scope-owned cloning with `Flux.bind`, or `Tpl:Destroy()` to free the prototype.
- **`Flux.mount(fn, target?: Reactive<Instance?>): () -> ()`**: Runs `fn()` in a root scope, mounts UI into `target` (or portals if omitted), returns idempotent `unmount()` without destroying `target`.
- **`Flux.portal(target: Reactive<Instance?>, children): Portal`**: Projects children into `target` under creator scope (must be returned from `Flux.mount` or embedded in `Flux.new`/`Flux.edit`). Bare function `children` wraps as `Flux.computed(fn)`; moves on target switch and unparents on `nil`/teardown without destroying `target`.

### Property Table Processing Order

1. **Static values** assign once (`nil` is a no-op).
2. **Nodes and getters** (`Text = node`, ``Text = function() return `{n()}` end``) apply synchronously on mount and flush per frame (`Parent` also accepts `Node<Instance?>`/getter).
3. **Events** (`Activated = fn`) connect via `:Connect(fn)` with active `Flux.context` preserved.
4. **Numeric entries** run in ascending order: `Instance`s, portals, arrays, and child nodes (`show`, `switch`, `presence`, `for*`) auto-assign `LayoutOrder` (`1, 2, ...`) on unpinned `GuiObject`s (explicit `0` stays pinned); nested tables flatten right-to-left (outer/rightmost wins; directives compose); `function(inst)` defers via `Clock.defer` after `Parent`; `Flux.Find.*` runs nested `Flux.edit`.
5. **`Flux.ref` runs before `Parent`** (nested first, outer last); `Parent` assigns last. `Flux.clean` registers immediately. On `UICorner`, `CornerRadius` (incl. `Defaults`) expands to unset `*Radius` corners; omitting `*Radius` in `edit` resets all 4 and releases their bindings.

## Directives (`--!strict`)

Place directives at numeric slots in `Flux.new` / `Flux.edit` (legacy `__ATTR`/`__TAG`/`__EVENT`/`__REF`/`__CLEAN` and `_Prop`/`_attr_*`/`_tag_*` keys were removed):

| Directive | Purpose and Strict Type |
|---|---|
| `Flux.attr(name, val)` / `Flux.attr { K = val }` | Static, `Node`, getter, `Flux.model(node)`, or `nil` (clears) attributes; `Flux.attr(inst, name)` reads read-only `Node<unknown>` |
| `Flux.tag(name)` / `Flux.tag(name, cond)` / `Flux.tag(spec)` | Static tag, named bool/`Node`/getter/`Flux.model`, dynamic source, or `{ "A", B = cond }` (refcounted; named falsy strips unmanaged tags); `Flux.tag(inst, tag)` reads read-only `Node<boolean>`. Prefer `Flux.tag("Active", boolNodeOrFn)` over boolean `Flux.pick` |
| `Flux.changed(prop, fn)` / `Flux.changed { P = fn }` (checks host props/types automatically; annotate standalone maps with `Flux.Listeners<"Frame">`) | `GetPropertyChangedSignal(prop)` listener (`newValue`); accumulates across nested tables |
| `Flux.changed.attr(name, fn)` / `{ K = fn }` | `GetAttributeChangedSignal(name)` listener (`newValue`) |
| `Flux.changed.tag(tag, fn)` / `{ T = fn }` | `CollectionService` tag listener (`present: boolean`) |
| `Flux.ref(stateOrFn)` | Writes instance to writable `Signal<T?>` (`Flux.signal(nil :: TextBox?)`; rejects read-only nodes), or calls `fn(inst)` (returned `Cleanable` attaches) |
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

- **`Flux.model<T>(node)` / `Flux.model<T>(get, set): Model<T>`**: Two-way binds a writable signal or `createSignal` `(get, setOrCustom)` pair to a property (`Text = Flux.model(node)`), `Flux.attr`, or named `Flux.tag` entry (throws on read-only nodes). Match full property type (`Instance?` for `Parent`). Latest binding writes back.
- **Model-aware components:** Accept `Flux.PropValue<T>`, check `Flux.isModel(val)` or unwrap via `Flux.modelNode(val)` (`State<T>?`), read `Flux.read(backing or prop)`, write back to `backing`.
- Use `Flux(instance, "Text")` for known keys; `Flux.property(instance, prop)` returns read-only `Node<unknown>` for dynamic strings; `Flux.attr(inst, name)` / `Flux.tag(inst, tag)` return read-only `Node<unknown>` / `Node<boolean>`.

## Hydration Selectors (`Flux.Find`), `Defaults` and `Flags`

Place `Flux.Find.*` at numeric indices inside `Flux.edit(root) { ... }`: `Child`, `ChildClass` (typed), `ChildIsA` (typed), `Descendant`, `Ancestor`, `AncestorClass` (typed), `AncestorIsA` (typed), `Parent()`, `Path "A.B.^.C"`, `Query "sel"`, `QueryFirst "sel"`.

`Flux.Defaults` anchors `Part`, sets `ScreenGui`/`BillboardGui`/`SurfaceGui` `ResetOnSpawn = false`/`Sibling`, `GuiObject` `BorderSizePixel = 0`, buttons `AutoButtonColor = false`, `TextBox` `ClearTextOnFocus = false`, and `UI*Layout` `SortOrder = LayoutOrder` (`FontFace` suppresses `Font` and vice versa). `Flux.Flags.defaults = false` disables defaults; `Flux.Flags.reducedMotion = true` auto-snaps `spring`/`tween`.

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
			Flux.tag("Checked", isChecked),
			Activated = function() if backing then backing:set(not backing:peek()) end end,
			Flux.corner(own.radius),
		} :: Flux.Props<"TextButton">,
		rest,
	}
end
```

- **`Flux.prop(default?)`, `Flux.own(...)`, `Flux.splitOwn(props, OWN)`:** Hoist `Flux.own` to module scope (`schemasWithDefaults` caches by identity). `Flux.prop(default)` makes keys optional in `Flux.Props` and non-`nil` in `own` (plain tables deep-clone; create signals in the body). `Flux.own` freezes up to 4 schemas; `Flux.splitOwn` is the single-schema `--!strict` overload.
- **Single-pass `rest` forwarding:** Use `{ { ...defaults } :: Flux.Props<"Class">, rest }` so `rest` overrides defaults in one pass, or `{ LockedProp = ..., rest }` when component keys win. Use `Flux.edit(existing)(patch)` for existing instances.
- **`Flux.takeChildren(props, orderFrom?)`:** Extracts integer-keyed `GuiObject`s, child nodes, portals, and homogeneous child arrays into `Children` and leaves modifiers, directives, empty `{}`, mixed arrays, `Find.*`, actions, and prop tables in `rest`.
- **`Flux.merge(a, b?, c?, d?)`:** Returns a frozen shallow snapshot of up to 4 flat prop records (rightmost non-`nil` wins) without reading nodes. Nest `{ defaults, props }` or chain `Flux.edit` to combine children/directives.
- **Scoped components:** Wrap internal `effect`s, `Clock` handles, or bound motions in `const _, root = Flux.scope(function(scope: Flux.Scope) ... end)` and attach `Flux.clean(scope)` on `root`.
