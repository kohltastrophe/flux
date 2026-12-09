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
		count(count() + 1)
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
export type Node<T> = Graph.Node<T>
--[[
Writable signal node holding `T`.

[Open Documentation](https://flux.kohl.gg/guide/concepts/signals)
]]
export type State<T> = Graph.State<T>
--[[
Alias for `State<T>`: a writable signal node holding `T`.

[Open Documentation](https://flux.kohl.gg/guide/concepts/signals)
]]
export type Signal<T> = Graph.State<T>
--[[
Cleanup scope created by `Flux.scope`.

[Open Documentation](https://flux.kohl.gg/guide/concepts/scopes)
]]
export type Scope = Graph.Scope
--[[
Captured scope runner returned by `Flux.here()`.

[Open Documentation](https://flux.kohl.gg/guide/concepts/scopes#capturing-the-active-scope)
]]
export type Here = Graph.Here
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
Value that `Flux.cleanup` or `Flux.dispose` can tear down.

[Open Documentation](https://flux.kohl.gg/guide/concepts/effects#cleanup-with-flux-cleanup)
]]
export type Cleanable = Graph.Cleanable
--[[
Property table accepted by `Flux.new(className)` (typed properties, events, directives, and numeric children), with a
component's own props from `Extra` merged in.

[Open Documentation](https://flux.kohl.gg/guide/concepts/components)
]]
export type Props<ClassName, Extra = {}> = Type.Merge<Type.Properties<Type.Resolve<ClassName>>, Extra>
--[[
Merges component prop table types `Base` and `Extra` (`Extra` overrides matching keys in `Base`).

[Open Documentation](https://flux.kohl.gg/guide/concepts/components#strict-types)
]]
export type Merge<Base, Extra> = Type.Merge<Base, Extra>
--[[
Any value a property table accepts at a numeric index (`Instance`, node, portal, directive, action callback, or nested
table).

[Open Documentation](https://flux.kohl.gg/guide/roblox/creation#creating-hierarchies-children)
]]
export type Child = Type.Child
--[[
Array of `Child` entries accepted in component props or instance construction tables.

[Open Documentation](https://flux.kohl.gg/guide/concepts/components#accepting-children)
]]
export type Children = Type.Children
--[[
Component function that builds an instance from its props.

[Open Documentation](https://flux.kohl.gg/guide/concepts/components)
]]
export type Component<P, I = Instance> = (props: P) -> I
--[[
`T` with every property optional.

[Open Documentation](https://flux.kohl.gg/guide/concepts/components#strict-types)
]]
export type Partial<T> = Edit.Partial<T>
--[[
Subset of properties from `T` extracted into a `Flux.split` group `G`.

[Open Documentation](https://flux.kohl.gg/guide/concepts/components#splitting-props-with-flux-split)
]]
export type Pick<T, G> = Edit.Pick<T, G>
--[[
Remaining properties of `T` not claimed by `Flux.split` group `G`.

[Open Documentation](https://flux.kohl.gg/guide/concepts/components#splitting-props-with-flux-split)
]]
export type Omit<T, G> = Edit.Omit<T, G>
--[[
Portal handle returned by `Flux.portal(target, children)`.

[Open Documentation](https://flux.kohl.gg/guide/roblox/creation#portals-flux-portal)
]]
export type Portal = Type.Portal
--[[
Directive descriptor returned by `Flux.attr`, `Flux.tag`, `Flux.changed`, `Flux.ref`, or `Flux.clean`.

[Open Documentation](https://flux.kohl.gg/guide/roblox/creation#directives)
]]
export type Directive = Type.Directive
--[[
Descriptor returned by `Flux.Find.*` selectors and embedded as a child entry in `Flux.new` or `Flux.edit` tables.

[Open Documentation](https://flux.kohl.gg/guide/roblox/hydration#instance-selectors-flux-find)
]]
export type Selection = Edit.Selection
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
Unique sentinel key type of `Flux.otherwise` used for catch-all branches in `Flux.switch`.

[Open Documentation](https://flux.kohl.gg/guide/concepts/conditionals#a-catch-all-branch)
]]
export type Otherwise = Conditional.Otherwise
--[[
Schema marker returned by `Flux.prop(default)` for optional defaulted component props.

[Open Documentation](https://flux.kohl.gg/guide/concepts/components#splitting-props-with-flux-split)
]]
export type DefaultProp<T> = Type.DefaultProp<T>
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
Namespace type of `Flux.Sync`.

[Open Documentation](https://flux.kohl.gg/guide/concepts/sync)
]]
export type SyncNamespace = SyncModule.SyncNamespace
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
Most recent input modality reported by `Flux.Responsive.input`.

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
	Creates a [signal](https://flux.kohl.gg/guide/concepts/signals) (`Flux(value)`),
	[computed](https://flux.kohl.gg/guide/concepts/computeds) (`Flux(fn)`),
	[instance property node](https://flux.kohl.gg/guide/concepts/signals#binding-from-an-instance-property)
	(`Flux(instance, key)`), or
	[event signal node](https://flux.kohl.gg/guide/concepts/signals#bridging-signals) (`Flux(signal, initial?)`).
	Returns a strictly typed read-only `Node<T>` under `--!strict`; use `Flux.signal(initial)` when you need a writable
	signal.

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
	Flags = FlagsModule,
	Motion = MotionModule.Motion,
	Responsive = ResponsiveModule.Responsive,
	Store = StoreModule.Store,
	--[[
	Network-synchronized signals replicated from the server to clients once per frame. Call `Flux.Sync(key, initial?)` to
	create or look up a synced signal, `Flux.Sync.get(key)` to look up without creating, `Flux.Sync.ready` to wait for
	initial client sync completion, and `Flux.Sync.flush()` to send pending changes immediately.

	[Open Documentation](https://flux.kohl.gg/guide/concepts/sync)
	]]
	Sync = SyncModule.Sync,
	signal = Graph.signal,
	computed = Graph.computed,
	effect = Graph.effect,
	getter = Graph.getter,
	setter = Graph.setter,
	createSignal = Graph.createSignal,
	createMemo = Graph.createMemo,
	createEffect = Graph.createEffect,
	scope = Graph.scope,
	here = Graph.here,
	flush = Graph.flush,
	cleanup = Graph.cleanup,
	dispose = Graph.dispose,
	getOwner = Graph.getOwner,
	withOwner = Graph.withOwner,
	read = Graph.read,
	raw = Graph.raw,
	untrack = Graph.untrack,
	isNode = Graph.isNode,
	isReactive = Graph.isReactive,
	isTracking = Graph.isTracking,
	on = Bind.on,
	listen = Bind.listen,
	context = Graph.context,
	bindContext = Graph.bindContext,
	async = Async.new,
	selector = Conditional.selector,
	store = StoreModule.new,
	split = Edit.split,
	splitOwn = Edit.splitOwn,
	takeChildren = Edit.takeChildren,
	prop = Edit.prop,
	own = Edit.own,
	merge = Edit.merge,
	safe = Graph.safe,
	property = Bind.property,
	collection = Bind.collection,
	fromSignal = Bind.fromSignal,
	model = Bind.model,
	isModel = Bind.isModel,
	modelNode = Bind.modelNode,
	portal = Edit.portal,
	attr = Edit.attr,
	tag = Edit.tag,
	changed = Edit.changed,
	ref = Edit.ref,
	clean = Edit.clean,
	show = Conditional.show,
	showKeyed = Conditional.showKeyed,
	switch = Conditional.switch,
	otherwise = Conditional.otherwise,
	presence = Conditional.presence,
	pick = Conditional.pick,
	fallback = Conditional.fallback,
	forValue = Conditional.forValue,
	forIndex = Conditional.forIndex,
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
	mount = Edit.mount,
	edit = Edit.edit,
	new = Edit.new,
}, FluxMT))

--[[
Exact type of the `Flux` module table (`typeof(Flux)`), including its `__call` metatable.

[Open Documentation](https://flux.kohl.gg/guide/introduction/getting-started)
]]
export type Namespace = typeof(Flux)

return Flux
