--!strict
--!optimize 2
--[[
Controlled, uncontrolled, and two-way state for inputs, overlays, formatted draft fields, and single/multi-value
selections. A component reads `value` and calls `set`; the caller picks the mode through its props.

```luau
const checked = Controllable.field(props, "checked", false) -- checked, defaultChecked, onCheckedChange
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
	read value: (Flux.Reactive<T> | Flux.Model<T>)?,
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
	return a == b or (type(a) == "number" and a ~= a and type(b) == "number" and b ~= b)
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
	read open: (Flux.Reactive<boolean?> | Flux.Model<boolean> | Flux.Model<boolean?>)?,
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

--[[
Configuration options accepted by `Controllable.draft`.

[Open Documentation](https://flux.kohl.gg/api/Controllable#draftoptions)
]]
export type DraftOptions = {
	-- Formatted text representation read reactively so the field follows external value changes.
	format: () -> string,
	-- Called on each edit with the typed text to update the underlying value eagerly when valid.
	input: ((text: string) -> ())?,
	-- Called on blur or Enter; return `true` to keep the typed text on screen until the value changes.
	commit: ((text: string, typed: boolean) -> boolean?)?,
	-- Returns `true` while typed text still matches the underlying value (e.g. `"90m"` for `5400` seconds).
	holds: ((text: string) -> boolean)?,
}

--[[
Draft text handle returned by `Controllable.draft`.

[Open Documentation](https://flux.kohl.gg/api/Controllable#draft)
]]
export type Draft = {
	--[[
	Reactive node holding the text currently displayed by the field.

	[Open Documentation](https://flux.kohl.gg/api/Controllable#draft)
	]]
	read text: Flux.Node<string>,
	--[[
	Reactive boolean node that is `true` while user-typed `text` differs from the formatted value.

	[Open Documentation](https://flux.kohl.gg/api/Controllable#draft)
	]]
	read editing: Flux.Node<boolean>,
	--[[
	Updates `text` to the typed string and forwards it to `options.input`.

	[Open Documentation](https://flux.kohl.gg/api/Controllable#draft)
	]]
	read set: (text: string) -> (),
	--[[
	Marks the field as focused so external value updates do not overwrite typed text.

	[Open Documentation](https://flux.kohl.gg/api/Controllable#draft)
	]]
	read focus: () -> (),
	--[[
	Clears focus, passes `(text, typed)` to `options.commit`, and resets `text` unless `commit` returns `true`.

	[Open Documentation](https://flux.kohl.gg/api/Controllable#draft)
	]]
	read commit: () -> (),
	--[[
	Resets `text` back to the current formatted value and clears the dirty flag.

	[Open Documentation](https://flux.kohl.gg/api/Controllable#draft)
	]]
	read reset: () -> (),
	--[[
	Stops tracking `options.format` and disposes the draft's reactive nodes.

	[Open Documentation](https://flux.kohl.gg/api/Controllable#draft)
	]]
	read Destroy: (self: unknown) -> (),
}

--[[
Single selected value, list of selected values, or `nil` when nothing is selected.

[Open Documentation](https://flux.kohl.gg/api/Controllable#listvalue)
]]
export type ListValue = string | { string } | nil

--[[
Configuration for `Controllable.list` helpers controlling single or multi-selection, required constraints, and sort
order.

[Open Documentation](https://flux.kohl.gg/api/Controllable#listoptions)
]]
export type ListOptions = {
	-- Hold a list of values rather than a single string.
	read multiple: boolean?,
	-- Prevent removing or toggling off the last selected value.
	read required: boolean?,
	-- Canonical value order for multi-select lists; unlisted entries sort last in their original relative order.
	read order: { string }?,
}

const EMPTY_LIST_OPTIONS: ListOptions = table.freeze({}) :: ListOptions

const function orderList(list: { string }, canonical: { string }): { string }
	const count = #list
	if count <= 1 or #canonical == 0 then
		return table.clone(list)
	end
	const rank: { [string]: number } = {}
	for index, value in canonical do
		if rank[value] == nil then
			rank[value] = index
		end
	end
	const indices = table.create(count) :: { number }
	for i = 1, count do
		indices[i] = i
	end
	table.sort(indices, function(i: number, j: number): boolean
		const ra = rank[list[i]] or math.huge
		const rb = rank[list[j]] or math.huge
		if ra ~= rb then
			return ra < rb
		end
		return i < j
	end)
	const result = table.create(count) :: { string }
	for i = 1, count do
		result[i] = list[indices[i]]
	end
	return result
end

const listHelpers = {}

--[[
Normalizes `value` to a fresh string array: clones tables, wraps a single string in a 1-element array, or returns `{}`
for `nil`.

[Open Documentation](https://flux.kohl.gg/api/Controllable#of)
]]
function listHelpers.of(value: ListValue): { string }
	if type(value) == "table" then
		return table.clone(value)
	elseif type(value) == "string" then
		return { value }
	end
	return {}
end

--[[
Returns `true` if `value` equals `entry` or contains `entry` when `value` is a list.

[Open Documentation](https://flux.kohl.gg/api/Controllable#has)
]]
function listHelpers.has(value: ListValue, entry: string): boolean
	if type(value) == "table" then
		return table.find(value, entry) ~= nil
	end
	return value == entry
end

--[[
Returns a new string array ordered according to `canonical`, placing unlisted items last while preserving their original
relative order.

[Open Documentation](https://flux.kohl.gg/api/Controllable#order)
]]
function listHelpers.order(list: { string }, canonical: { string }): { string }
	return orderList(list, canonical)
end

--[[
Removes all occurrences of `entry` from `current` according to `options`, returning `current` unchanged if `entry` is
absent or `options.required` blocks removing the last value.

[Open Documentation](https://flux.kohl.gg/api/Controllable#remove)
]]
function listHelpers.remove(current: ListValue, entry: string, options: ListOptions?): ListValue
	const opts: ListOptions = options or EMPTY_LIST_OPTIONS
	if not opts.multiple then
		if type(current) == "table" then
			const remaining: { string } = {}
			local found = false
			for _, item in current do
				if item == entry then
					found = true
				else
					table.insert(remaining, item)
				end
			end
			if not found then
				return current
			end
			if #remaining == 0 then
				return if opts.required then current else nil
			end
			return if #remaining == 1 then remaining[1] else remaining
		end
		if current == entry then
			return if opts.required then current else nil
		end
		return current
	end
	const list = listHelpers.of(current)
	const remaining: { string } = {}
	local removed = false
	for _, item in list do
		if item == entry then
			removed = true
		else
			table.insert(remaining, item)
		end
	end
	if not removed then
		return current
	end
	if opts.required and #remaining == 0 then
		return current
	end
	return remaining
end

--[[
Returns `current` with `entry` toggled according to `options`.
Single mode toggles between `entry` and `nil`; multi mode inserts `entry` (stably ordered by `options.order` when
provided) or removes all occurrences of `entry`. Returns `current` unchanged when `options.required` blocks removing the
last value, so `next ~= current` indicates a change.

[Open Documentation](https://flux.kohl.gg/api/Controllable#toggle)
]]
function listHelpers.toggle(current: ListValue, entry: string, options: ListOptions?): ListValue
	const opts: ListOptions = options or EMPTY_LIST_OPTIONS
	if not opts.multiple then
		if type(current) == "table" then
			local onlyEntry = #current > 0
			for _, item in current do
				if item ~= entry then
					onlyEntry = false
					break
				end
			end
			if opts.required then
				return entry
			elseif onlyEntry then
				return nil
			end
			return entry
		end
		if current == entry then
			return if opts.required then current else nil
		end
		return entry
	end
	const list = listHelpers.of(current)
	const remaining: { string } = {}
	local found = false
	for _, item in list do
		if item == entry then
			found = true
		else
			table.insert(remaining, item)
		end
	end
	if found then
		if opts.required and #remaining == 0 then
			return current
		end
		return remaining
	end
	table.insert(list, entry)
	const canonical = opts.order
	if canonical and #list > 1 then
		return orderList(list, canonical)
	end
	return list
end

const Controllable = {}

--[[
Creates a `Controllable<T>` from `props.value`, `props.defaultValue`, and `props.onValueChange`, falling back to
`fallback` when `defaultValue` is `nil`.

[Open Documentation](https://flux.kohl.gg/api/Controllable#value)
]]
Controllable.value = controllable

-- Use keyof to preserve the literal argument and complete only compatible fields.
--- @ignore
type function FieldKeys(props: type, source: type, default: type, callback: type)
	const keys = types.newtable()
	const function flatten(src: type): type?
		if src:is("nil") then
			return nil
		elseif src:is("union") then
			const nonNil: { type } = {}
			for _, part in src:components() do
				if not part:is("nil") then
					table.insert(nonNil, part)
				end
			end
			if #nonNil == 1 then
				return flatten(nonNil[1])
			end
			return nil
		elseif not src:is("intersection") then
			return if src:is("table") then src else nil
		end
		const merged = types.newtable()
		local hasTable = false
		const function collect(ps: type)
			if ps:is("intersection") then
				for _, part in ps:components() do
					collect(part)
				end
			elseif ps:is("union") then
				const inner = flatten(ps)
				if inner then
					collect(inner)
				end
			elseif ps:is("table") then
				hasTable = true
				for key, prop in ps:properties() do
					const v = prop.read or prop.write
					if v then
						merged:setproperty(key, v)
					end
				end
			end
		end
		collect(src)
		return if hasTable then merged else nil
	end
	const flat = flatten(props)
	if flat == nil or not flat:is("table") then
		return keys
	end
	const function accepts(name: string, expected: type): boolean
		const actual = flat:readproperty(types.singleton(name))
		return actual == nil or actual:issubtypeof(expected)
	end
	const function add(key: string)
		const suffix = string.upper(string.sub(key, 1, 1)) .. string.sub(key, 2)
		if
			accepts(key, source)
			and accepts("default" .. suffix, default)
			and accepts("on" .. suffix .. "Change", callback)
		then
			keys:setreadproperty(types.singleton(key), source)
		end
	end
	for prop in flat:properties() do
		const name = prop:value() :: string
		add(name)
		const suffix = string.match(name, "^default(%u.*)$") or string.match(name, "^on(%u.*)Change$")
		if suffix then
			add(string.lower(string.sub(suffix, 1, 1)) .. string.sub(suffix, 2))
		end
	end
	return keys
end

--[[
Creates a `Controllable<T>` from a named prop `key` and its partners: `field(props, "checked", false)` reads
`checked`, `defaultChecked`, and `onCheckedChange`. Declare at least one of the three in the props type.
For a dynamic key, pass the resolved properties to `Controllable.value`.

[Open Documentation](https://flux.kohl.gg/api/Controllable#field)
]]
function Controllable.field<P, T>(
	props: P,
	field: keyof<FieldKeys<P, (Flux.Reactive<T> | Flux.Model<T>)?, T?, ((T) -> ())?>>,
	fallback: T
): Controllable<T>
	const key = field :: string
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
	const source = options.open
	const onOpenChange = options.onOpenChange
	const controlled = source ~= nil
	local open: Flux.Node<boolean>
	local setOpen: (boolean) -> ()

	const model = Flux.modelNode(source)
	if model then
		const node: Flux.State<boolean> = model :: any
		const shown = Flux.computed(function(): boolean
			return node:get() == true
		end)
		open = shown
		setOpen = function(value: boolean)
			const nextBool = value == true
			if shown:peek() ~= nextBool then
				node:set(nextBool)
				if onOpenChange then
					onOpenChange(nextBool)
				end
			end
		end
	elseif controlled then
		const shown = Flux.computed(function(): boolean
			return Flux.read(source) == true
		end)
		open = shown
		setOpen = function(value: boolean)
			const nextBool = value == true
			if onOpenChange and shown:peek() ~= nextBool then
				onOpenChange(nextBool)
			end
		end
	else
		const internal = Flux.signal(options.defaultOpen == true)
		open = internal
		setOpen = function(value: boolean)
			const nextBool = value == true
			if internal:peek() ~= nextBool then
				internal:set(nextBool)
				if onOpenChange then
					onOpenChange(nextBool)
				end
			end
		end
	end

	return table.freeze({
		open = open,
		controlled = controlled,
		setOpen = setOpen,
		close = function()
			setOpen(false)
		end,
		toggle = function()
			setOpen(not open:peek())
		end,
	})
end

--[[
Creates a `Draft` text controller bound to `options.format`, cleaning up automatically under an active scope.
Displays the formatted value until typed into, preserves user-typed edits while focused, and commits on blur or Enter
without mistaking external value updates on an untouched focused field for user edits.

[Open Documentation](https://flux.kohl.gg/api/Controllable#draft-1)
]]
function Controllable.draft(options: DraftOptions): Draft
	const formatted = Flux.computed(function(): string
		return options.format()
	end)
	const text = Flux.signal(formatted:peek())
	const dirty = Flux.signal(false)
	local focused = false
	local destroyed = false

	-- The value moved: show it, unless the field is focused with user edits or the text still represents it.
	const watch = Flux.effect(function()
		const value = formatted:get()
		if focused and dirty:peek() then
			return
		end
		const current = text:peek()
		if current == value then
			if not focused and dirty:peek() then
				dirty:set(false)
			end
			return
		end
		const holds = options.holds
		if holds == nil or not holds(current) then
			dirty:set(false)
			text:set(value)
		end
	end)

	const editing = Flux.computed(function(): boolean
		return dirty:get() and text:get() ~= formatted:get()
	end)

	const function reset()
		if destroyed then
			return
		end
		dirty:set(false)
		text:set(formatted:peek())
	end

	const function destroy(_self: any?)
		if destroyed then
			return
		end
		destroyed = true
		watch:Destroy()
		editing:Destroy()
		formatted:Destroy()
		dirty:Destroy()
		text:Destroy()
	end
	if Flux.getOwner() ~= nil then
		Flux.cleanup(destroy)
	end

	return table.freeze({
		text = text :: Flux.Node<string>,
		editing = editing,
		set = function(next: string)
			if destroyed then
				return
			end
			if next ~= text:peek() or next ~= formatted:peek() then
				dirty:set(true)
			end
			text:set(next)
			if options.input then
				options.input(next)
			end
		end,
		focus = function()
			if destroyed then
				return
			end
			focused = true
		end,
		commit = function()
			if destroyed then
				return
			end
			focused = false
			const canonical = formatted:peek()
			if not dirty:peek() then
				if text:peek() ~= canonical then
					text:set(canonical)
				end
				const keep = if options.commit then options.commit(canonical, false) else nil
				if keep ~= true then
					reset()
				end
				return
			end
			const current = text:peek()
			const keep = if options.commit then options.commit(current, current ~= canonical) else nil
			if keep ~= true then
				reset()
			end
		end,
		reset = reset,
		Destroy = destroy,
	})
end

--[[
Selection state helpers (`of`, `has`, `toggle`, `remove`, `order`) for controls that hold one string or a list of
strings.

[Open Documentation](https://flux.kohl.gg/api/Controllable#list)
]]
Controllable.list = table.freeze(listHelpers)

return table.freeze(Controllable)
