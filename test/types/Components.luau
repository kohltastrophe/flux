--!strict
--[[
	Compile-time checks for the component authoring API. `luau-lsp analyze` type-checks this file during lint; it is
	never run. A regression in Flux.Props, Children, split, scope, or cleanup surfaces here as a lint error.
]]

const Flux = require("../../src")

type ButtonProps = Flux.Props<"TextButton", {
	label: Flux.Reactive<string>,
	variant: Flux.Reactive<"filled" | "tonal">?,
	onClick: (() -> ())?,
}>

const OWN: { "label" | "variant" | "onClick" } = { "label", "variant", "onClick" }

const function Button(props: ButtonProps): TextButton
	const own, rest = Flux.split(props, OWN)
	return Flux.edit(Flux.new("TextButton")({
		Text = own.label,
		Activated = function()
			const onClick = own.onClick
			if onClick then
				onClick()
			end
		end,
	}))(rest)
end

const children: Flux.Children = {
	Button({
		label = "Save",
		variant = "tonal",
		Size = UDim2.fromOffset(120, 40),
		onClick = function() end,
	}),
	Flux.show(true, function()
		return Flux.new("Frame")({})
	end),
	function(instance: Instance)
		print(instance.Name)
	end,
}

const _panel: Frame = Flux.new("Frame")({
	Name = "Panel",
	Flux.shadow({ blurRadius = 6, mode = "text", inset = true, offset = Vector2.new(0, 2) }),
	children,
})

-- A scope body may return nothing, and a stored `() -> ()` (an unsubscribe) is a valid cleanup.
const unsubscribe: () -> () = function() end
const _scope: Flux.Scope = Flux.scope(function()
	Flux.cleanup(unsubscribe)
end)
const _hereFn = Flux.here()
const _hereOut: number? = _hereFn(function(): number
	return 1
end)
const _clockSlot: Flux.ClockSlot = Flux.Clock.slot()

const function TakeComp(props: ButtonProps): Frame
	const children, rest = Flux.takeChildren(props, 0)
	return Flux.new("Frame")({ rest, children })
end
const _taken: Frame = TakeComp({ label = "Taken" })

const stats = Flux.store({ hp = 100, name = "Hero" })
const _hp: number = stats.hp
stats.name = "Renamed"
assert(stats.name == "Renamed")

-- `typeof(Flux)` supports dependency injection and frozen parent barrels (`table.freeze`) while keeping callability.
const barrel: { read Flux: typeof(Flux) } = table.freeze({ Flux = Flux })
const _nsCall: Flux.Node<any> = barrel.Flux(0)
const _nsSync: Flux.SyncSignal<number> = barrel.Flux.Sync("Count", 0)
const _nsFrame: Frame = barrel.Flux.new("Frame")({})

type Merged = Flux.Merge<{ a: number, b: string }, { b: boolean, c: number }>
const _merged: Merged = { a = 1, b = true, c = 2 }

const SCHEMA_BASE = Flux.own({
	label = Flux.prop() :: Flux.Reactive<string>,
})
const SCHEMA_OWN = Flux.own(SCHEMA_BASE, {
	searchable = Flux.prop() :: boolean?,
	variant = Flux.prop() :: Flux.Reactive<"solid" | "tonal">?,
})
type SchemaProps = Flux.Props<"Frame", typeof(SCHEMA_OWN)>
const function SchemaComp(props: SchemaProps): Frame
	const own, rest = Flux.split(props, SCHEMA_OWN)
	const _label: Flux.Reactive<string> = own.label
	const _searchable: boolean? = own.searchable
	const _variant: Flux.Reactive<"solid" | "tonal">? = own.variant
	return Flux.edit(Flux.new("Frame")({}))(rest)
end
const _schemaInst: Frame = SchemaComp({ label = "Search", searchable = true, variant = "tonal", Name = "Box" })

-- Optional props (`Props?`) and intersection props (`A & B`) split cleanly without losing field types.
const function OptSchemaComp(props: SchemaProps?): Frame
	const own, rest = Flux.split(props, SCHEMA_OWN)
	const _optLabel: Flux.Reactive<string>? = own.label
	const _optVariant: Flux.Reactive<"solid" | "tonal">? = own.variant
	return Flux.edit(Flux.new("Frame")({}))(rest)
end
const _optInst: Frame = OptSchemaComp(nil)

type IntersectedProps = Flux.Props<"Frame"> & { label: Flux.Reactive<string>, count: number? }
const function IntersectComp(props: IntersectedProps): Frame
	const own, rest = Flux.split(props, { label = true, count = true })
	const _iLabel: Flux.Reactive<string> = own.label
	const _iCount: number? = own.count
	return Flux.edit(Flux.new("Frame")({}))(rest)
end
const interInput: IntersectedProps = ({ label = "Hi", count = 2, Name = "Inter" } :: any) :: IntersectedProps
const _interInst: Frame = IntersectComp(interInput)

const clonedOpt = Flux.split(nil :: SchemaProps?)
const _clonedName: Flux.PropValue<string>? = clonedOpt.Name

const DEFAULT_BASE = Flux.own({
	gap = Flux.prop(8),
})
const DEFAULT_OWN = Flux.own(DEFAULT_BASE, {
	size = Flux.prop(16),
	label = Flux.prop() :: Flux.Reactive<string>,
})
type DefaultProps = Flux.Props<"Frame", typeof(DEFAULT_OWN)>
const function DefaultComp(props: DefaultProps): Frame
	const own, rest = Flux.split(props, DEFAULT_OWN)
	const _gap: number = own.gap
	const _size: number = own.size
	const _label: Flux.Reactive<string> = own.label
	const merged = Flux.merge(rest, { Name = "DefaultFrame" })
	return Flux.new("Frame")({
		Name = merged.Name,
		Parent = merged.Parent,
		Flux.portal(Flux.new("Folder")({}), {
			Flux.new("TextLabel")({ Text = "Portaled" }),
		}),
	})
end
const _defaultInst: Frame = DefaultComp({ label = "Hi" })
const _defaultWithOpt: Frame = DefaultComp({ label = "Hi", size = 24, gap = 4 })

const function OptDefaultComp(props: DefaultProps?): Frame
	const own, _rest = Flux.split(props, DEFAULT_OWN)
	const _gap: number = own.gap
	const _size: number = own.size
	return Flux.new("Frame")({})
end
const _optDefaultInst: Frame = OptDefaultComp(nil)

const narrowedMerge = Flux.merge({ size = nil :: number?, label = "a" }, { size = 12 })
const _narrowedSize: number = narrowedMerge.size
const _narrowedLabel: string = narrowedMerge.label

type BranchConfig = { gap: number, shared: string } | { gap: string, shared: number }
const branchBase = ({ gap = 4, shared = "a" }) :: BranchConfig
const branchOverride = Flux.merge(branchBase, { shared = true })
const _branchShared: boolean = branchOverride.shared
const _branchGap: number | string = branchOverride.gap

const _unmountRoot: () -> () = Flux.mount(function()
	return Flux.new("Frame")({})
end, nil :: Instance?)

const reactiveTarget = Flux.signal(nil :: Instance?)
const _unmountReactive: () -> () = Flux.mount(function()
	return Flux.new("Frame")({})
end, reactiveTarget)

const function SplitOwnSchemaComp(props: SchemaProps): Frame
	const own, rest = Flux.splitOwn(props, SCHEMA_OWN)
	const _fastLabel: Flux.Reactive<string> = own.label
	const _fastSearchable: boolean? = own.searchable
	const _fastVariant: Flux.Reactive<"solid" | "tonal">? = own.variant
	return Flux.edit(Flux.new("Frame")({}))(rest)
end
const _splitOwnInst: Frame = SplitOwnSchemaComp({ label = "Fast", variant = "tonal" })

const _sel: Flux.Selection = Flux.Find.Child("Label")({ Text = "Found" })
const _untrackedSum: number = Flux.untrack(function(a: number, b: number): number
	return a + b
end, 2, 3)

-- Flux.merge assigns cleanly to read-only Flux.Props while Flux.Merge stays mutable.
const mergedMutable: Merged = { a = 1, b = true, c = 2 }
mergedMutable.a = 3
const baseProps: Flux.Props<"Frame"> = { BackgroundTransparency = 1 }
const _mergedProps: Flux.Props<"Frame"> = Flux.merge(baseProps, { ZIndex = 2 })
const baseButtonProps: ButtonProps = { label = "Save" }
const _mergedButtonProps: ButtonProps = Flux.merge(baseButtonProps, { variant = "tonal" :: "tonal", ZIndex = 3 })
const _mergedButtonInst: TextButton = Button(_mergedButtonProps)
const function _ForwardMerged(props: SchemaProps): Frame
	const own, rest = Flux.splitOwn(props, SCHEMA_OWN)
	const forwarded: Flux.Props<"Frame"> = Flux.merge(rest, { ZIndex = 2 })
	return Flux.new("Frame")({ forwarded, Name = own.label })
end

-- Class-name unions resolve cleanly for Flux.Props and Flux.Listeners.
type SharedUiProps = Flux.Props<"Frame" | "TextLabel">
const _sharedUiProps: SharedUiProps = { Name = "Shared", Visible = true, BackgroundTransparency = 0.5 }
type NestedUiProps = Flux.Props<("Frame" | "TextLabel") | "GuiObject">
const _nestedUiProps: NestedUiProps = { Name = "Nested", ZIndex = 1 }
type SharedUiListeners = Flux.Listeners<"Frame" | "TextLabel">
const _sharedUiListeners: SharedUiListeners = {
	Visible = function(v)
		const _b: boolean = v
	end,
	AbsoluteSize = function(sz)
		const _v: Vector2 = sz
	end,
}

local _ = {
	_sel,
	_untrackedSum,
	mergedMutable,
	_mergedProps,
	_mergedButtonInst,
	_ForwardMerged,
	_sharedUiProps,
	_nestedUiProps,
	_sharedUiListeners,
}

return nil
