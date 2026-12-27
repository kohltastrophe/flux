--!strict
--!optimize 2
--[[
Reactive UI library for Roblox and Luau with fine-grained signals, declarative instances, layout, motion,
`Flux.Clock`, and `Flux.Sync`.

```luau
const count = Flux.signal(0)
const button = Flux.new "TextButton" {
	Text = function()
		return `Clicks: {count()}`
	end,
	Activated = function()
		count:set(count() + 1)
	end,
}
```

[Open Documentation](https://flux.kohl.gg/guide/introduction/getting-started)
]]

const Async = require("@self/Async")
const Bind = require("@self/Bind")
const ClockModule = require("@self/Clock")
const ColorModule = require("@self/Color")
const CompatModule = require("@self/Compat")
const Conditional = require("@self/Conditional")
const Edit = require("@self/Edit")
const FlagsModule = require("@self/Flags")
const Frame = require("@self/Frame")
const Graph = require("@self/Graph")
const Layout = require("@self/Layout")
const MotionModule = require("@self/Motion")
const ResponsiveModule = require("@self/Responsive")
const StoreModule = require("@self/Store")
const SyncModule = require("@self/Sync")
const Type = require("@self/Type")

Frame.init()

--[[
Read-only reactive node holding `T` (a computed or effect).

[Open Documentation](https://flux.kohl.gg/guide/concepts/signals)
]]
export type Node<T = unknown> = Graph.Node<T>
--[[
Writable signal node holding `T`.

[Open Documentation](https://flux.kohl.gg/guide/concepts/signals)
]]
export type Signal<T = unknown> = Graph.Signal<T>
--[[
Alias for `Signal<T>`: a writable signal node holding `T`.

[Open Documentation](https://flux.kohl.gg/guide/concepts/signals)
]]
export type State<T = unknown> = Graph.State<T>
--[[
Cleanup scope created by `Flux.scope`.

[Open Documentation](https://flux.kohl.gg/guide/concepts/scopes)
]]
export type Scope = Graph.Scope
--[[
Plain `T`, `Node<T>`, or `() -> T` getter function.

[Open Documentation](https://flux.kohl.gg/guide/concepts/components#_2-reading-node-or-value-props-with-flux-read)
]]
export type Reactive<T> = Graph.Reactive<T>
--[[
Extracts the underlying value type `T` from a `Node<T>`, getter `() -> T`, or plain `T`.

[Open Documentation](https://flux.kohl.gg/guide/concepts/components#strict-types)
]]
export type Unwrap<T> = Graph.Unwrap<T>
--[[
Owner handle from `Flux.getOwner`, passed to `Flux.withOwner`.

[Open Documentation](https://flux.kohl.gg/guide/concepts/scopes#capturing-the-active-scope)
]]
export type Owner = Graph.Owner
--[[
Scope-bound runner returned by `Flux.here` that executes callbacks inside the captured scope and context.

[Open Documentation](https://flux.kohl.gg/guide/concepts/scopes#capturing-the-active-scope)
]]
export type Here = Graph.Here
--[[
Unique sentinel key type of `Flux.otherwise` used for catch-all branches in `Flux.switch`.

[Open Documentation](https://flux.kohl.gg/guide/concepts/conditionals#a-catch-all-branch)
]]
export type Otherwise = Conditional.Otherwise
--[[
Value that `Flux.cleanup` or `Flux.dispose` can tear down: a callback, thread, `Instance`, `RBXScriptConnection`,
table with `Destroy`/`destroy`/`Disconnect`/`disconnect`, or dense/sparse numeric array of cleanables. Plain
non-numeric record tables are left untouched.

[Open Documentation](https://flux.kohl.gg/guide/concepts/effects#cleanup-with-flux-cleanup)
]]
export type Cleanable = Graph.Cleanable
--[[
Property table accepted by `Flux.new` / `Flux.edit` for a Roblox class name (`"Frame"`, `"GuiObject"`, `"BasePart"`,
...) or direct `Instance`/table type (`Frame`, `GuiObject`), with a component's own props from `Extra` merged in.

[Open Documentation](https://flux.kohl.gg/guide/concepts/components)
]]
export type Props<ClassName, Extra = {}> = Type.Properties<ClassName, Type.ResolveClass<ClassName>, Instance, Extra>
--[[
Property listeners for `Flux.changed`. Use `Flux.Listeners<"Frame">` to check property names and infer callback values,
including read-only properties such as `AbsoluteSize`.

[Open Documentation](https://flux.kohl.gg/guide/roblox/creation#change-listeners-flux-changed)
]]
export type Listeners<ClassName> = Type.ListenerTable<ClassName, Type.ResolveClass<ClassName>>
--[[
Merges component prop table types `Base` and `Extra` (`Extra` overrides matching keys in `Base`).

[Open Documentation](https://flux.kohl.gg/guide/concepts/components#strict-types)
]]
export type Merge<Base, Extra> = Type.MergeType<Base, Extra>
--[[
Any value a property table accepts at a numeric index (`Instance`, node, portal, directive, `Flux.Find` selection,
action callback, or nested table).

[Open Documentation](https://flux.kohl.gg/guide/roblox/creation#creating-hierarchies-children)
]]
export type Child = Type.Child
--[[
Array of `Child` entries accepted in component props or instance construction tables.

[Open Documentation](https://flux.kohl.gg/guide/concepts/components#accepting-children)
]]
export type Children = Type.Children
--[[
Members of `T` that a `Flux.split` group named by `G` receives. Required members stay required; when key names are only
known as `string` (an unannotated array), every member becomes optional.

[Open Documentation](https://flux.kohl.gg/guide/concepts/components#splitting-props-with-flux-split)
]]
export type Pick<T, G> = Edit.Pick<T, G>
--[[
Members of `T` that no `Flux.split` group claimed: properties forwarded to the root instance.

[Open Documentation](https://flux.kohl.gg/guide/concepts/components#splitting-props-with-flux-split)
]]
export type Omit<T, G> = Edit.Omit<T, G>
--[[
Portal handle returned by `Flux.portal(target, children)`.

[Open Documentation](https://flux.kohl.gg/guide/roblox/creation#portals-flux-portal)
]]
export type Portal = Type.Portal
--[[
Value accepted as `children` by `Flux.portal` (`Instance`, reactive node, nested `Portal`, reactive getter, or nested array).

[Open Documentation](https://flux.kohl.gg/guide/roblox/creation#portals-flux-portal)
]]
export type PortalChild = Type.PortalChild
--[[
Directive descriptor returned by `Flux.attr`, `Flux.tag`, `Flux.changed`, `Flux.ref`, or `Flux.clean`. Parameterized
contravariantly by host type `T` (`Flux.Directive` defaults to `Instance`; `Flux.Directive<Frame>` checks against
`Frame`).

[Open Documentation](https://flux.kohl.gg/guide/roblox/creation#directives)
]]
export type Directive<T = Instance> = Type.Directive<T>
--[[
Descriptor returned by `Flux.Find.*` selectors and embedded as a child entry in `Flux.new` or `Flux.edit` tables.

[Open Documentation](https://flux.kohl.gg/guide/roblox/hydration#instance-selectors-flux-find)
]]
export type Selection = Type.Selection
--[[
Two-way binding descriptor returned by `Flux.model(signal)` for writable properties, `Flux.attr` attributes, and
`Flux.tag` entries.

[Open Documentation](https://flux.kohl.gg/guide/roblox/creation#flux-model-two-way-binding-in-one-key)
]]
export type Model<T> = Type.Model<T>
--[[
Value accepted by a writable instance property in `Flux.new` / `Flux.edit` tables (`Reactive<T> | Model<T>`).

[Open Documentation](https://flux.kohl.gg/guide/roblox/creation#flux-model-two-way-binding-in-one-key)
]]
export type PropValue<T> = Type.PropValue<T>
--[[
Async resource returned by `Flux.async`.

[Open Documentation](https://flux.kohl.gg/guide/concepts/async)
]]
export type Async<T> = Async.Async<T>
--[[
Lifecycle state of an `Async<T>` resource (`"unresolved"`, `"pending"`, `"ready"`, `"refreshing"`, or `"errored"`).

[Open Documentation](https://flux.kohl.gg/guide/concepts/async#reading-async-state)
]]
export type AsyncState = Async.AsyncState
--[[
Dynamic-scoped context handle returned by `Flux.context`.

[Open Documentation](https://flux.kohl.gg/guide/concepts/context)
]]
export type Context<T> = Graph.Context<T>
--[[
Keyed O(1) reactive selector returned by `Flux.selector`.

[Open Documentation](https://flux.kohl.gg/guide/concepts/selectors)
]]
export type Selector<K> = Conditional.Selector<K>
--[[
Reactive spring animation node returned by `Flux.spring`.

[Open Documentation](https://flux.kohl.gg/guide/motion/spring)
]]
export type Spring<T> = MotionModule.Spring<T>
--[[
Reactive tween animation node returned by `Flux.tween`.

[Open Documentation](https://flux.kohl.gg/guide/motion/tween)
]]
export type Tween<T> = MotionModule.Tween<T>
--[[
Table configuration accepted by `Flux.tween` in place of `TweenInfo`.

[Open Documentation](https://flux.kohl.gg/guide/motion/tween#reactive-tweeninfo)
]]
export type TweenConfig = MotionModule.TweenConfig
--[[
Frame phase accepted by `Flux.Clock.connect`.

[Open Documentation](https://flux.kohl.gg/guide/tips/testing#flux-clock-api)
]]
export type ClockPhase = ClockModule.Phase
--[[
Single-slot timer handle returned by `Flux.Clock.slot()`.

[Open Documentation](https://flux.kohl.gg/guide/tips/testing#flux-clock-api)
]]
export type ClockSlot = ClockModule.Slot
--[[
Network-synchronized signal created on `Flux.Sync`.

[Open Documentation](https://flux.kohl.gg/guide/concepts/sync#creating-a-synced-signal)
]]
export type SyncSignal<T = unknown> = SyncModule.SyncSignal<T>
--[[
Target write scope for validated client writes on a `SyncSignal<T>` (`"player"` or `"global"`).

[Open Documentation](https://flux.kohl.gg/guide/concepts/sync#client-writes)
]]
export type SyncWriteScope = SyncModule.SyncWriteScope
--[[
Server-side validation callback for client writes on a `SyncSignal<T>`.

[Open Documentation](https://flux.kohl.gg/guide/concepts/sync#client-writes)
]]
export type SyncValidator<T> = SyncModule.Validator<T>
--[[
Read-only cross-runtime datatypes table exposed as `Flux.Compat`.

[Open Documentation](https://flux.kohl.gg/guide/tips/testing)
]]
export type Datatypes = CompatModule.Datatypes
--[[
Axis policy used by `Flux.Responsive.scale` and `scaleOf`.

[Open Documentation](https://flux.kohl.gg/guide/utilities/responsive#scale)
]]
export type ScaleMode = ResponsiveModule.ScaleMode
--[[
Viewport width bracket reported by `Flux.Responsive.breakpoint`.

[Open Documentation](https://flux.kohl.gg/guide/utilities/responsive#breakpoint)
]]
export type Breakpoint = ResponsiveModule.Breakpoint
--[[
Pixel width thresholds for `"phone"` and `"tablet"` breakpoints.

[Open Documentation](https://flux.kohl.gg/guide/utilities/responsive#configuration)
]]
export type Breakpoints = ResponsiveModule.Breakpoints
--[[
Global responsive defaults table exposed as `Flux.Responsive.config`.

[Open Documentation](https://flux.kohl.gg/guide/utilities/responsive#configuration)
]]
export type ResponsiveConfig = ResponsiveModule.Config
--[[
Per-call override configuration accepted by `Flux.Responsive.scaleOf` and `breakpointOf`.

[Open Documentation](https://flux.kohl.gg/guide/utilities/responsive#per-surface-overrides)
]]
export type ResponsivePartialConfig = ResponsiveModule.PartialConfig
--[[
Active player input method reported by `Flux.Responsive.input`.

[Open Documentation](https://flux.kohl.gg/guide/utilities/responsive#input)
]]
export type Input = ResponsiveModule.Input
--[[
Detected device platform reported by `Flux.Responsive.platform`.

[Open Documentation](https://flux.kohl.gg/guide/utilities/responsive#platform)
]]
export type Platform = ResponsiveModule.Platform
--[[
Player preferred text size reported by `Flux.Responsive.textSize`.

[Open Documentation](https://flux.kohl.gg/guide/utilities/responsive#text-size)
]]
export type TextSize = ResponsiveModule.TextSize
--[[
Viewport display size category reported by `Flux.Responsive.displaySize`.

[Open Documentation](https://flux.kohl.gg/guide/utilities/responsive#display-size)
]]
export type DisplaySize = ResponsiveModule.DisplaySize
--[[
Pixel or `UDim` length accepted by layout and padding helpers.

[Open Documentation](https://flux.kohl.gg/guide/utilities/layout#padding)
]]
export type Length = Layout.Length
--[[
Static or reactive `Length` accepted by layout helper properties.

[Open Documentation](https://flux.kohl.gg/guide/utilities/layout#padding)
]]
export type ReactiveLength = Layout.ReactiveLength
--[[
Static side-based inset table accepted by `Flux.padding`.

[Open Documentation](https://flux.kohl.gg/guide/utilities/layout#padding)
]]
export type Insets = Layout.Insets
--[[
Short alignment keyword (`"start"`, `"center"`, `"end"`) for layout helpers.

[Open Documentation](https://flux.kohl.gg/guide/utilities/layout#list)
]]
export type Align = Layout.Align
--[[
Extended flex alignment keyword accepted by `Flux.list`.

[Open Documentation](https://flux.kohl.gg/guide/utilities/layout#list)
]]
export type FlexAlign = Layout.FlexAlign
--[[
Line cross-axis alignment keyword for `Flux.list` and `Flux.flex`.

[Open Documentation](https://flux.kohl.gg/guide/utilities/layout#list)
]]
export type LineAlign = Layout.LineAlign
--[[
Layout axis direction (`"x"` or `"y"`) accepted by `Flux.list` and `Flux.grid`.

[Open Documentation](https://flux.kohl.gg/guide/utilities/layout#list)
]]
export type Direction = Layout.Direction
--[[
Flex sizing mode keyword accepted by `Flux.flex`.

[Open Documentation](https://flux.kohl.gg/guide/utilities/layout#flex)
]]
export type FlexMode = Layout.FlexMode
--[[
Configuration table for `Flux.flex` (`UIFlexItem`).

[Open Documentation](https://flux.kohl.gg/guide/utilities/layout#flex)
]]
export type FlexConfig = Layout.FlexConfig
--[[
Side-based static or reactive padding configuration table for `Flux.padding`.

[Open Documentation](https://flux.kohl.gg/guide/utilities/layout#padding)
]]
export type PaddingSides = Layout.PaddingSides
--[[
Corner radius configuration table for `Flux.corner`.

[Open Documentation](https://flux.kohl.gg/guide/utilities/layout#corner)
]]
export type CornerSides = Layout.CornerSides
--[[
Configuration table for `Flux.list` (`UIListLayout`).

[Open Documentation](https://flux.kohl.gg/guide/utilities/layout#list)
]]
export type ListConfig = Layout.ListConfig
--[[
Configuration table for `Flux.grid` (`UIGridLayout`).

[Open Documentation](https://flux.kohl.gg/guide/utilities/layout#grid)
]]
export type GridConfig = Layout.GridConfig
--[[
Configuration table for `Flux.stroke` (`UIStroke`).

[Open Documentation](https://flux.kohl.gg/guide/utilities/layout#stroke)
]]
export type StrokeConfig = Layout.StrokeConfig
--[[
Configuration table for `Flux.gradient` (`UIGradient`).

[Open Documentation](https://flux.kohl.gg/guide/utilities/layout#gradient)
]]
export type GradientConfig = Layout.GradientConfig
--[[
Configuration table for `Flux.sizeConstraint` (`UISizeConstraint`).

[Open Documentation](https://flux.kohl.gg/guide/utilities/layout#sizeconstraint)
]]
export type SizeConstraintConfig = Layout.SizeConstraintConfig
--[[
Configuration table for `Flux.textSizeConstraint` (`UITextSizeConstraint`).

[Open Documentation](https://flux.kohl.gg/guide/utilities/layout#textsizeconstraint)
]]
export type TextSizeConstraintConfig = Layout.TextSizeConstraintConfig
--[[
Configuration table for `Flux.shadow` (`UIShadow`).

[Open Documentation](https://flux.kohl.gg/guide/utilities/layout#shadow)
]]
export type ShadowConfig = Layout.ShadowConfig

const FluxMT = table.freeze({
	--[[
	Creates a writable [signal](https://flux.kohl.gg/guide/concepts/signals) (`Flux(value)` -> `State<T>`),
	[computed](https://flux.kohl.gg/guide/concepts/computeds) (`Flux(fn)` -> `Node<R>`),
	[instance property node](https://flux.kohl.gg/guide/concepts/signals#binding-from-an-instance-property)
	(`Flux(instance, key)`), or
	[event signal node](https://flux.kohl.gg/guide/concepts/signals#bridging-signals) (`Flux(signal, initial?)`).

	[Open Documentation](https://flux.kohl.gg/guide/concepts/signals#creating-a-signal)
	]]
	__call = Bind.call,
})

const Flux = table.freeze(setmetatable({
	Compat = CompatModule.Public,
	Clock = ClockModule.Clock,
	Color = ColorModule.Color,
	--[[
	Mutable table of per-class default properties applied by
	[`Flux.new`](https://flux.kohl.gg/guide/roblox/creation#the-flux-new-function).

	[Open Documentation](https://flux.kohl.gg/guide/roblox/defaults)
	]]
	Defaults = Edit.Defaults,
	Find = Edit.Find,
	--[[
	Process-wide behavior switches (`defaults` toggles per-class `Flux.Defaults` in `Flux.new`, and `reducedMotion`
	toggles automatic snapping of `Flux.spring` and `Flux.tween` when `Flux.Responsive.reducedMotion()` is `true`).

	[Open Documentation](https://flux.kohl.gg/guide/roblox/defaults#disabling-defaults)
	]]
	Flags = FlagsModule,
	--[[
	Advances active [`Flux.spring`](https://flux.kohl.gg/guide/motion/spring) and
	[`Flux.tween`](https://flux.kohl.gg/guide/motion/tween) nodes (`Flux.Motion`).

	[Open Documentation](https://flux.kohl.gg/guide/tips/testing#virtual-time-with-flux-clock)
	]]
	Motion = MotionModule.Motion,
	Responsive = ResponsiveModule.Responsive,
	Store = StoreModule.Store,
	--[[
	Replicated signal namespace exposed as `Flux.Sync`. Call `Flux.Sync(key, initial, validate?, scope?)` to declare a
	synced signal, `Flux.Sync(key)` or `Flux.Sync.get(key)` for a read-only view, `Flux.Sync.ready` (strictly read-only at
	runtime) for initial client sync completion, and `Flux.Sync.flush()` to send pending changes immediately.

	[Open Documentation](https://flux.kohl.gg/guide/concepts/sync)
	]]
	Sync = SyncModule.Sync,
	--[[
	Creates a writable [signal](https://flux.kohl.gg/guide/concepts/signals) holding `initial`. Uses `equals`
	(default SameValueZero, so `NaN == NaN` does not re-propagate; pass `false` to notify on every write) to skip
	unchanged writes. Signals are not owned by enclosing scopes and are garbage-collected once unreferenced.

	```luau
	const count = Flux.signal(0)
	count:set(count() + 1)
	```

	[Open Documentation](https://flux.kohl.gg/guide/concepts/signals)
	]]
	signal = Graph.signal,
	--[[
	Creates a lazily cached [computed](https://flux.kohl.gg/guide/concepts/computeds) node derived from `fn`.
	After a dependency changes, it re-evaluates in the next flush if something live reads it, and otherwise not until it
	is read. Runs `equals` (default SameValueZero, so `NaN == NaN` does not re-propagate; pass `false` to always
	propagate) untracked to keep the previous cached value and stop propagation when unchanged. Live self-cycles throw a cycle error; dormant or unobserved self-reads keep
	their cached value until observed. `fn` can't yield.

	```luau
	const total = Flux.computed(function()
		return price() * quantity()
	end)
	```

	[Open Documentation](https://flux.kohl.gg/guide/concepts/computeds)
	]]
	computed = Graph.computed,
	--[[
	Schedules `fn` to run on the next flush and re-run whenever any node it reads changes. Owned by the enclosing
	scope or stopped manually with `node:Destroy()`. `fn` can't yield: use `Flux.listen` or `Flux.async` for code that
	waits.

	```luau
	Flux.effect(function()
		print("count is", count())
	end)
	```

	[Open Documentation](https://flux.kohl.gg/guide/concepts/effects)
	]]
	effect = Graph.effect,
	--[[
	Creates a signal as a plain `(getter, setter)` pair, with no node methods (`Destroy`, `onObserved`, and so on). Uses
	SameValueZero equality (`NaN == NaN` does not re-propagate) unless `equals` is given. Meant for large graphs that
	don't touch UI. For UI, use `Flux.signal`, which binds to a property faster.

	```luau
	const count, setCount = Flux.createSignal(0)
	Flux.effect(function()
		print(count())
	end)
	setCount(count() + 1)
	```

	[Open Documentation](https://flux.kohl.gg/guide/tips/optimization#zero-wrapper-primitives)
	]]
	createSignal = Graph.createSignal,
	--[[
	Creates a computed and returns only its tracked getter function. Owned by the active scope or reaction like
	`Flux.computed`, with the same SameValueZero default equality and cycle rules. Meant for large graphs that don't
	touch UI.

	```luau
	const count, setCount = Flux.createSignal(1)
	const doubled = Flux.createMemo(function()
		return count() * 2
	end)
	```

	[Open Documentation](https://flux.kohl.gg/guide/tips/optimization#zero-wrapper-primitives)
	]]
	createMemo = Graph.createMemo,
	--[[
	Creates an effect without returning a node. Owned by the active scope or reaction like `Flux.effect`, and warns when
	created outside one because it can never be stopped.

	```luau
	const scope = Flux.scope(function()
		const count, setCount = Flux.createSignal(0)
		Flux.createEffect(function()
			print("count is", count())
		end)
		setCount(1)
	end)
	Flux.flush() -- prints "count is 1"
	scope:Destroy()
	```

	[Open Documentation](https://flux.kohl.gg/guide/tips/optimization#zero-wrapper-primitives)
	]]
	createEffect = Graph.createEffect,
	--[[
	Runs `fn` in a new owner [scope](https://flux.kohl.gg/guide/concepts/scopes) and returns `(scope, ...)` with all
	values returned by `fn`. Calling `scope:Destroy()` tears down every computed, effect, instance, and `cleanup`
	created inside `fn`. `fn` can't yield.

	```luau
	const scope, frame = Flux.scope(function()
		return Flux.new "Frame" { Parent = gui }
	end)
	scope:Destroy() -- destroys the frame and everything bound to it
	```

	[Open Documentation](https://flux.kohl.gg/guide/concepts/scopes#creating-a-scope)
	]]
	scope = Graph.scope,
	here = Graph.here,
	--[[
	Runs all queued [effects](https://flux.kohl.gg/guide/concepts/effects) immediately instead of waiting for the
	next frame.

	[Open Documentation](https://flux.kohl.gg/guide/tips/testing#deterministic-effects-with-flux-flush)
	]]
	flush = Graph.flush,
	batch = Graph.batch,
	--[[
	Registers `obj` to be disposed in LIFO (reverse registration) order via
	[`Flux.dispose`](https://flux.kohl.gg/guide/concepts/scopes#disposing-by-hand-with-flux-dispose) before the
	running reaction re-runs and when its owner is destroyed. Cleanup functions receive
	`(previousValue, isDestroyed)`.

	```luau
	Flux.effect(function()
		const connection = button.Activated:Connect(onClick)
		Flux.cleanup(connection)
	end)
	```

	[Open Documentation](https://flux.kohl.gg/guide/concepts/effects#cleanup-with-flux-cleanup)
	]]
	cleanup = Graph.cleanup,
	dispose = Graph.dispose,
	--[[
	Returns the active reactive owner, or `nil` at the root. Pass it to
	[`Flux.withOwner`](https://flux.kohl.gg/guide/concepts/scopes#capturing-the-active-scope) to attach deferred
	work to the same scope.

	[Open Documentation](https://flux.kohl.gg/guide/concepts/scopes#capturing-the-active-scope)
	]]
	getOwner = Graph.getOwner,
	--[[
	Runs `fn` with `owner` (from `Flux.getOwner`, a node, or `nil` for unowned roots) as the active owner and
	restores its captured [context](https://flux.kohl.gg/guide/concepts/context#deferred-code). If `owner` is
	already destroyed, anything created inside `fn` disposes as soon as `fn` finishes. `fn` can't yield.

	[Open Documentation](https://flux.kohl.gg/guide/concepts/scopes#capturing-the-active-scope)
	]]
	withOwner = Graph.withOwner,
	--[[
	Reads a `Reactive` value (node, getter function, or plain value) and subscribes the running reaction when the
	source is dynamic.

	```luau
	const function Label(props: { text: Flux.Reactive<string> })
		return Flux.new "TextLabel" {
			Text = function()
				return string.upper(Flux.read(props.text))
			end,
		}
	end
	```

	[Open Documentation](https://flux.kohl.gg/guide/concepts/tracking#flux-read)
	]]
	read = Graph.read,
	--[[
	Reads a `Reactive` value (node, getter function, or plain value) without subscribing the running reaction.

	[Open Documentation](https://flux.kohl.gg/guide/concepts/tracking#flux-raw)
	]]
	raw = Graph.raw,
	--[[
	Runs `fn` without dependency [tracking](https://flux.kohl.gg/guide/concepts/tracking) and returns its result.

	```luau
	Flux.effect(function()
		const id = selected() -- tracked
		const name = Flux.untrack(function()
			return names()[id]
		end) -- not tracked
	end)
	```

	[Open Documentation](https://flux.kohl.gg/guide/concepts/tracking#flux-untrack)
	]]
	untrack = Graph.untrack,
	--[[
	Returns `true` if `value` is a Flux [node](https://flux.kohl.gg/guide/concepts/signals).

	[Open Documentation](https://flux.kohl.gg/guide/concepts/tracking)
	]]
	isNode = Graph.isNode,
	--[[
	Returns `true` if `value` is a reactive source (a Flux [node](https://flux.kohl.gg/guide/concepts/signals) or a
	getter function).

	[Open Documentation](https://flux.kohl.gg/guide/concepts/tracking)
	]]
	isReactive = Graph.isReactive,
	isTracking = Graph.isTracking,
	--[[
	Wraps `fn` so a [computed](https://flux.kohl.gg/guide/concepts/computeds) or
	[effect](https://flux.kohl.gg/guide/concepts/effects) tracks only `deps` and runs `fn(input, prevInput, prevResult)`
	untracked. An effect always passes `nil` as `prevResult`. Pass `defer = true` to skip the initial run and fire only when
	`deps` change. Pass a single reactive node/getter or a numeric array `{ a, b }`.

	```luau
	Flux.effect(Flux.on(volume, function(level, previous)
		print(level, previous)
	end, true)) -- true skips the first run
	```

	[Open Documentation](https://flux.kohl.gg/guide/concepts/tracking#flux-on)
	]]
	on = Bind.on,
	listen = Bind.listen,
	context = Graph.context,
	bindContext = Graph.bindContext,
	--[[
	Creates an async resource that runs `fetcher(value, previous, refetching, isStale)` off the reactive graph whenever
	`source` changes (or once for source-free fetchers). Skips fetching while a provided `source` evaluates to `nil` or
	`false`. The fourth `isStale()` callback returns `true` once a newer fetch supersedes or destroys the resource. A race
	guard keeps only the latest fetch result in `data`, `error`, `loading`, and `state`.

	```luau
	const profile = Flux.async(userId, function(id)
		return fetchProfile(id)
	end)
	```

	[Open Documentation](https://flux.kohl.gg/guide/concepts/async#creating-an-async-node)
	]]
	async = Async.new,
	--[[
	Creates a keyed selector that tracks which key matches `source` in O(1) time (or O(observed keys) with a custom
	`equals` comparator or value-compared keys such as `Vector3`, `Color3`, or tables with `__eq`).

	```luau
	const isSelected = Flux.selector(selectedId)
	Flux.new "Frame" { Visible = function() return isSelected(item.id) end }
	```

	[Open Documentation](https://flux.kohl.gg/guide/concepts/selectors#creating-a-selector)
	]]
	selector = Conditional.selector,
	store = StoreModule.new,
	--[[
	Partitions `props` into one table per key group plus a final table holding every remaining key, leaving `props`
	untouched (returns a single shallow clone when no key group is passed). Pass a `Flux.prop()` / `Flux.own()`
	schema or an annotated key-literal array (`{ "label" | "onClick" }`) to preserve exact `Pick` and `Omit` types on a
	single group.

	```luau
	const OWN = {
		label = Flux.prop() :: Flux.Reactive<string>,
		onClick = Flux.prop() :: ((...any) -> ())?,
	}
	const own, rest = Flux.split(props, OWN)
	```

	[Open Documentation](https://flux.kohl.gg/guide/concepts/components#splitting-props-with-flux-split)
	]]
	split = Edit.split,
	--[[
	Partitions `props` into `(own, rest)` for a single `Flux.own` schema. Supports optional `props` and
	`Flux.prop(default)` defaults.

	[Open Documentation](https://flux.kohl.gg/guide/concepts/components#splitting-props-with-flux-split)
	]]
	splitOwn = Edit.splitOwn,
	--[[
	Extracts integer-keyed children into a sorted dense array and returns `(children, rest)` without mutating `props`,
	keeping non-`GuiObject` instances such as layouts and padding in `rest`. When `orderFrom` is provided, sets
	`LayoutOrder = orderFrom + index` on extracted `GuiObject`s whose `LayoutOrder` is still `0`.

	[Open Documentation](https://flux.kohl.gg/guide/concepts/components#accepting-children)
	]]
	takeChildren = Edit.takeChildren,
	--[[
	Marks a key in a component prop schema for `Flux.split`. Cast a bare call to declare the type
	(`Flux.prop() :: Flux.Reactive<string>`), or pass `default` (`Flux.prop(16)`) to fill missing or `nil` values
	automatically.

	```luau
	const OWN = Flux.own({ label = Flux.prop() :: Flux.Reactive<string>, radius = Flux.prop(8) })
	```

	[Open Documentation](https://flux.kohl.gg/guide/concepts/components#splitting-props-with-flux-split)
	]]
	prop = Edit.prop,
	--[[
	Merges 1 to 4 component prop schemas into a single frozen schema table for `Flux.Props` and `Flux.split`.

	[Open Documentation](https://flux.kohl.gg/guide/concepts/components#splitting-props-with-flux-split)
	]]
	own = Edit.own,
	--[[
	Returns a frozen shallow snapshot merging 1 to 4 prop tables left-to-right so the rightmost non-`nil` value wins per
	key. Nest `{ base, rest }` arrays or chain `Flux.edit` to combine children and directives instead.

	[Open Documentation](https://flux.kohl.gg/guide/concepts/components#merging-props-with-flux-merge)
	]]
	merge = Edit.merge,
	--[[
	Creates a [computed](https://flux.kohl.gg/guide/concepts/computeds) error boundary that evaluates `tryFn` and
	returns `fallback` (a static value or an untracked `(err, reset) -> T` function) if `tryFn` or any descendant
	effect created inside it throws. `err` is the error as thrown, and its stack trace goes to the output. Partial child
	scopes and cleanups from `tryFn` dispose before `fallback` runs.
	Recovers automatically on tracked dependency changes or when `reset()` is called asynchronously or from an event
	handler (calling `reset()` synchronously inside `fallback` warns and is ignored).

	```luau
	const view = Flux.safe(Inventory, function(err, reset)
		return Flux.new "TextButton" { Text = `Try again: {err}`, Activated = reset }
	end)
	```

	[Open Documentation](https://flux.kohl.gg/guide/tips/errors#structured-error-handling-flux-safe)
	]]
	safe = Graph.safe,
	property = Bind.property,
	collection = Bind.collection,
	--[[
	Creates a [node](https://flux.kohl.gg/guide/concepts/signals#bridging-signals) updated from the first argument of an
	[`RBXScriptSignal`](https://create.roblox.com/docs/reference/engine/datatypes/RBXScriptSignal) or signal table with
	`:Connect()` / `:connect()`. Seeds from `initial`, deduplicates equal values, and disconnects automatically when the
	node or its owning scope is destroyed.

	```luau
	const lastInput = Flux.fromSignal(UserInputService.LastInputTypeChanged, UserInputService:GetLastInputType())
	```

	[Open Documentation](https://flux.kohl.gg/guide/concepts/signals#bridging-signals)
	]]
	fromSignal = Bind.fromSignal,
	--[[
	Wraps a writable reactive [node](https://flux.kohl.gg/guide/concepts/signals) or a
	[`Flux.createSignal`](https://flux.kohl.gg/guide/tips/optimization#zero-wrapper-primitives) `(get, set)` pair for
	two-way binding on an [`Instance`](https://create.roblox.com/docs/reference/engine/classes/Instance) property,
	`Flux.attr` attribute, or `Flux.tag` entry. Updates the instance from the signal and writes changes back when the
	instance fires its changed signal.

	```luau
	const name = Flux.signal("")
	Flux.new "TextBox" { Text = Flux.model(name) }
	```

	[Open Documentation](https://flux.kohl.gg/guide/roblox/creation#flux-model-two-way-binding-in-one-key)
	]]
	model = Bind.model,
	isModel = Bind.isModel,
	--[[
	Returns the underlying node from a
	[`Flux.model`](https://flux.kohl.gg/guide/roblox/creation#flux-model-two-way-binding-in-one-key) wrapper, or `nil` if
	`v` is not a model.

	```luau
	const node = Flux.modelNode(props.value)
	if node then
		node:set(text)
	end
	```

	[Open Documentation](https://flux.kohl.gg/guide/roblox/creation#flux-model-two-way-binding-in-one-key)
	]]
	modelNode = Bind.modelNode,
	portal = Edit.portal,
	--[[
	Sets or binds [`Instance`](https://create.roblox.com/docs/reference/engine/classes/Instance) attributes inside a
	`Flux.new` or `Flux.edit` table (`Flux.attr(name, value)` or `Flux.attr({ Name = value })`, supporting static
	values, reactive nodes, getters, and `Flux.model`), or creates a reactive `Node<unknown>` mirroring an existing
	instance's attribute (`Flux.attr(instance, name)`).

	```luau
	Flux.new "Frame" { Flux.attr("Kind", "Card"), Flux.attr { Level = level } }
	const health = Flux.attr(character, "Health") -- reads one from an instance
	```

	[Open Documentation](https://flux.kohl.gg/guide/roblox/creation#attributes-flux-attr)
	]]
	attr = Edit.attr,
	--[[
	Applies or binds [`CollectionService`](https://create.roblox.com/docs/reference/engine/classes/CollectionService)
	tags inside a `Flux.new` or `Flux.edit` table (`Flux.tag("Name")`, `Flux.tag("Name", condOrModel)`,
	`Flux.tag(nodeOrFn)`, or `Flux.tag({ "Static", Active = cond })`), or creates a reactive `Node<boolean>` mirroring
	an existing instance's tag (`Flux.tag(instance, tag)`).

	```luau
	Flux.new "Frame" { Flux.tag("Card"), Flux.tag("Selected", isSelected) }
	const isEnemy = Flux.tag(character, "Enemy") -- follows one on an instance
	```

	[Open Documentation](https://flux.kohl.gg/guide/roblox/creation#tags-flux-tag)
	]]
	tag = Edit.tag,
	--[[
	Connects `GetPropertyChangedSignal` listeners inside a `Flux.new` or `Flux.edit` table (`Flux.changed(prop, fn)` or
	`Flux.changed({ Prop = fn })`). Use `Flux.changed.attr` for attribute changes and `Flux.changed.tag` for tag
	changes.

	[Open Documentation](https://flux.kohl.gg/guide/roblox/creation#change-listeners-flux-changed)
	]]
	changed = Edit.changed,
	--[[
	Captures the constructed or edited [`Instance`](https://create.roblox.com/docs/reference/engine/classes/Instance)
	synchronously after children and listeners are wired and before `Parent` is set. Accepts a writable state node
	(`Flux.signal(nil :: Frame?)`) or a callback `(instance) -> Cleanable?`.

	[Open Documentation](https://flux.kohl.gg/guide/roblox/creation#references-flux-ref)
	]]
	ref = Edit.ref,
	--[[
	Registers one or more [`Cleanable`](https://flux.kohl.gg/guide/concepts/effects#cleanup-with-flux-cleanup) values
	inside a `Flux.new` or `Flux.edit` table to be disposed when the instance is destroyed or its owning scope tears
	down.

	[Open Documentation](https://flux.kohl.gg/guide/roblox/creation#cleanup-flux-clean)
	]]
	clean = Edit.clean,
	--[[
	Mounts `component` while `condition` is truthy, or `fallback` when falsy, in its own child
	[scope](https://flux.kohl.gg/guide/concepts/scopes). Rebuilds only when truthiness flips (use
	[`Flux.showKeyed`](https://flux.kohl.gg/guide/concepts/conditionals#keyed-show) to rebuild on every identity change).
	Only `Flux.new` and scope-owned instances are destroyed automatically when branches switch, so borrowed instances
	stay intact; register raw `Instance.new` returns with `Flux.cleanup` or create them with `Flux.new`.

	```luau
	Flux.show(loggedIn, Menu, LoginButton)
	```

	[Open Documentation](https://flux.kohl.gg/guide/concepts/conditionals#showing-one-of-two-branches)
	]]
	show = Conditional.show,
	--[[
	Mounts `component` while `condition` is truthy (or `fallback` when falsy) and remounts in a fresh
	[scope](https://flux.kohl.gg/guide/concepts/scopes) whenever `condition` changes identity. Only `Flux.new` and
	scope-owned instances are destroyed automatically when branches remount, so borrowed instances stay intact; register
	raw `Instance.new` returns with `Flux.cleanup` or create them with `Flux.new`.

	```luau
	Flux.showKeyed(selectedItem, function(item)
		return Flux.new "TextLabel" { Text = item().name }
	end)
	```

	[Open Documentation](https://flux.kohl.gg/guide/concepts/conditionals#keyed-show)
	]]
	showKeyed = Conditional.showKeyed,
	switch = Conditional.switch,
	otherwise = Conditional.otherwise,
	presence = Conditional.presence,
	--[[
	Derives a [node](https://flux.kohl.gg/guide/concepts/signals) that returns `whenTrue` while `condition` is truthy and
	`whenFalse` otherwise. Reads only the active branch and creates no branch scope.

	[Open Documentation](https://flux.kohl.gg/guide/concepts/conditionals#picking-between-values)
	]]
	pick = Conditional.pick,
	fallback = Conditional.fallback,
	--[[
	Maps `list` by item identity, running `mapFn(index, value)` once per unique value and updating `index` when an item
	moves. Values must be unique (use `Flux.forIndex` for duplicate values or sparse lists). Destroys each removed entry's
	child scope and any directly returned `Instance` (including raw `Instance.new` values). When `fallback` is provided,
	mounts `fallback()` in a child [scope](https://flux.kohl.gg/guide/concepts/scopes) while `list` is empty.

	```luau
	Flux.forValue(names, function(index, name: string)
		return Flux.new "TextLabel" { Text = name, LayoutOrder = index }
	end)
	```

	[Open Documentation](https://flux.kohl.gg/guide/concepts/mapping#flux-forvalue-keyed-by-value)
	]]
	forValue = Conditional.forValue,
	--[[
	Maps `list` by key or numeric index, running `mapFn(index, item)` once per slot and updating `item` in place when the
	value changes. Clears deleted entries on rebuild, including sparse or dictionary keys. Destroys each removed entry's
	child scope and any directly returned `Instance` (including raw `Instance.new` values). When `fallback` is provided,
	mounts `fallback()` in a child [scope](https://flux.kohl.gg/guide/concepts/scopes) while `list` is empty.

	[Open Documentation](https://flux.kohl.gg/guide/concepts/mapping#flux-forindex-keyed-by-index)
	]]
	forIndex = Conditional.forIndex,
	--[[
	Maps `list` by `keyOf(item)`, running `mapFn(index, item)` once per unique key and updating both `index` and `item` in
	place when entries move or rebuild. Entries whose key is `nil` or `NaN` fall back to item identity (`NaN` warns), and
	keys must be unique. Skips `nil` items (use `Flux.forIndex` for sparse lists). Destroys each removed entry's child
	scope and any directly returned `Instance` (including raw `Instance.new` values). If `mapFn` throws mid-rebuild,
	already-created rows stay cached until the next successful update. When `fallback` is provided,
	mounts `fallback()` in a child [scope](https://flux.kohl.gg/guide/concepts/scopes) while `list` is empty.

	```luau
	Flux.forKey(items, function(item: Item) return item.id end, function(index, item: () -> Item)
		return Flux.new "TextLabel" { Text = function() return item().name end, LayoutOrder = index }
	end)
	```

	[Open Documentation](https://flux.kohl.gg/guide/concepts/mapping#flux-forkey-keyed-by-function)
	]]
	forKey = Conditional.forKey,
	spring = MotionModule.spring,
	tween = MotionModule.tween,
	padding = Layout.padding,
	corner = Layout.corner,
	stroke = Layout.stroke,
	aspectRatio = Layout.aspectRatio,
	list = Layout.list,
	grid = Layout.grid,
	flex = Layout.flex,
	scale = Layout.scale,
	gradient = Layout.gradient,
	sizeConstraint = Layout.sizeConstraint,
	textSizeConstraint = Layout.textSizeConstraint,
	shadow = Layout.shadow,
	--[[
	Runs `fn` inside a new root [scope](https://flux.kohl.gg/guide/concepts/scopes), mounts the returned UI into
	`target` (or mounts returned portals when `target` is omitted), and returns an idempotent `unmount` function. Never
	destroys `target`. `fn` can't yield.

	```luau
	const unmount = Flux.mount(App, player:WaitForChild("PlayerGui"))
	```

	[Open Documentation](https://flux.kohl.gg/guide/roblox/creation#mounting-a-root-flux-mount)
	]]
	mount = Edit.mount,
	edit = Edit.edit,
	new = Edit.new,
	template = Edit.template,
}, FluxMT))

return Flux
