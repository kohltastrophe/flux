--!strict
--[[
Controlled, uncontrolled, and two-way state for an input in one call. A component reads `value` and calls `set`;
the caller picks the mode through its props.

```luau
local checked = Controllable.field(props, "checked", false) -- checked, defaultChecked, onCheckedChange
```

[Open Documentation](https://flux.kohl.gg/guide/packages/primitives)
]]

const Flux = require("./Flux")

--[[
Prop descriptor accepted by `Controllable.value`.

[Open Documentation](https://flux.kohl.gg/api/Controllable#props)
]]
export type Props<T> = {
	-- A value, node, or getter (controlled), or `Flux.model(signal)` (two-way).
	read value: unknown,
	read defaultValue: T?,
	read onValueChange: ((value: T) -> ())?,
}

--[[
Reactive controllable state handle returned by `Controllable.value` and `Controllable.field`.

[Open Documentation](https://flux.kohl.gg/api/Controllable#controllable-1)
]]
export type Controllable<T> = {
	--[[
	Read-only node reflecting the current resolved value.

	[Open Documentation](https://flux.kohl.gg/api/Controllable#controllable-1)
	]]
	read value: Flux.Node<T>,
	--[[
	`true` when the caller owns the state (controlled or two-way `Flux.model`).

	[Open Documentation](https://flux.kohl.gg/api/Controllable#controllable-1)
	]]
	read controlled: boolean,
	--[[
	Writes `value` (or invokes `onValueChange` when controlled) if it differs from the current value.

	[Open Documentation](https://flux.kohl.gg/api/Controllable#controllable-1)
	]]
	read set: (value: T) -> (),
	--[[
	Derives the next value from `fn(current)` untracked and passes it to `set`.

	[Open Documentation](https://flux.kohl.gg/api/Controllable#controllable-1)
	]]
	read update: (fn: (current: T) -> T) -> (),
}

const function sameValue<T>(a: T, b: T): boolean
	return a == b or (a ~= a and b ~= b)
end

const function controllable<T>(props: Props<T>, fallback: T): Controllable<T>
	const source = props.value
	const onValueChange = props.onValueChange
	local value: Flux.Node<T>
	const controlled = source ~= nil
	local set: (T) -> ()

	const model = Flux.modelNode(source)
	if model then
		const node: Flux.State<T> = model :: any
		value = node
		set = function(next: T)
			if not sameValue(node:peek(), next) then
				node:set(next)
				if onValueChange then
					onValueChange(next)
				end
			end
		end
	elseif controlled then
		value = Flux.computed(function(): T
			return Flux.read(source) :: T
		end)
		-- The caller decides what shows, so an equal value asks for nothing.
		const shown = value
		set = function(next: T)
			if onValueChange and not sameValue(shown:peek(), next) then
				onValueChange(next)
			end
		end
	else
		const initial: T = if props.defaultValue ~= nil then props.defaultValue :: T else fallback
		const internal = Flux.signal(initial)
		value = internal
		set = function(next: T)
			if not sameValue(internal:peek(), next) then
				internal:set(next)
				if onValueChange then
					onValueChange(next)
				end
			end
		end
	end

	return table.freeze({
		value = value,
		controlled = controlled,
		set = set,
		update = function(fn: (T) -> T)
			set(fn(value:peek()))
		end,
	})
end

--[[
Prop descriptor accepted by `Controllable.open`.

[Open Documentation](https://flux.kohl.gg/api/Controllable#openprops)
]]
export type OpenProps = {
	read open: unknown,
	read defaultOpen: boolean?,
	read onOpenChange: ((open: boolean) -> ())?,
}

--[[
Boolean open-state handle returned by `Controllable.open`.

[Open Documentation](https://flux.kohl.gg/api/Controllable#open)
]]
export type Open = {
	--[[
	Read-only boolean node reflecting whether the overlay is open.

	[Open Documentation](https://flux.kohl.gg/api/Controllable#open)
	]]
	read open: Flux.Node<boolean>,
	--[[
	`true` when the caller owns the open state (controlled or two-way `Flux.model`).

	[Open Documentation](https://flux.kohl.gg/api/Controllable#open)
	]]
	read controlled: boolean,
	--[[
	Sets the open state (or invokes `onOpenChange` when controlled).

	[Open Documentation](https://flux.kohl.gg/api/Controllable#open)
	]]
	read setOpen: (open: boolean) -> (),
	--[[
	Requests closing (`setOpen(false)`).

	[Open Documentation](https://flux.kohl.gg/api/Controllable#open)
	]]
	read close: () -> (),
	--[[
	Toggles the current open state (`setOpen(not open:peek())`).

	[Open Documentation](https://flux.kohl.gg/api/Controllable#open)
	]]
	read toggle: () -> (),
}

const Controllable = {}

--[[
Creates a `Controllable<T>` from `props.value`, `props.defaultValue`, and `props.onValueChange`, falling back to
`fallback` when `defaultValue` is `nil`.

[Open Documentation](https://flux.kohl.gg/api/Controllable#value)
]]
Controllable.value = controllable

--[[
Creates a `Controllable<T>` from a named prop `key` and its partners: `field(props, "checked", false)` reads
`checked`, `defaultChecked`, and `onCheckedChange`.

[Open Documentation](https://flux.kohl.gg/api/Controllable#field)
]]
function Controllable.field<P, T>(props: P, key: string, fallback: T): Controllable<T>
	const suffix = string.upper(string.sub(key, 1, 1)) .. string.sub(key, 2)
	const named = props :: any
	return controllable({
		value = named[key],
		defaultValue = named[`default{suffix}`],
		onValueChange = named[`on{suffix}Change`],
	}, fallback)
end

--[[
Creates an `Open` handle from `options.open`, `options.defaultOpen`, and `options.onOpenChange`, defaulting to `false`.

[Open Documentation](https://flux.kohl.gg/api/Controllable#open-1)
]]
function Controllable.open(options: OpenProps): Open
	const control = controllable({
		value = options.open,
		defaultValue = options.defaultOpen,
		onValueChange = options.onOpenChange,
	}, false)
	const open = Flux.computed(function(): boolean
		return control.value:get() == true
	end)
	const function setOpen(value: boolean)
		control.set(value)
	end
	return table.freeze({
		open = open,
		controlled = control.controlled,
		setOpen = setOpen,
		close = function()
			setOpen(false)
		end,
		toggle = function()
			setOpen(not open:peek())
		end,
	})
end

return table.freeze(Controllable)
