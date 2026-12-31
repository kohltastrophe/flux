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
const Handles = require("./Handles")
const Input = require("./Input")
const Internal = require("./Internal")
const PluginHost = require("./PluginHost")

const Enum = Flux.Compat.Enum

--- @ignore
type function NoInfer(t: type)
	return t
end

--[[
Prop descriptor accepted by `Controllable.value`.

[Open Documentation](https://flux.kohl.gg/api/Controllable#props)
]]
export type Props<T> = {
	-- A value, node, or getter (controlled), or `Flux.model(signal)` (two-way).
	read value: (Flux.Reactive<T> | Flux.Model<T>)?,
	-- Starting value when `value` isn't set.
	read defaultValue: T?,
	-- Called with each value the control asks for.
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

const function createControllableState<T>(
	source: any,
	defaultValue: T,
	onChange: ((T) -> ())?,
	normalize: ((any) -> T)?
): (Flux.Node<T>, boolean, (T) -> ())
	const controlled = source ~= nil
	const model = Flux.modelNode(source)
	const readVal: (any) -> T = normalize or function(v: any): T
		return v
	end
	const function emit(nextValue: T)
		if onChange then
			onChange(nextValue)
		end
	end
	if model then
		const node: Flux.State<T> = model :: any
		const value: Flux.Node<T> = if normalize
			then Flux.computed(function(): T
				return normalize(node:get())
			end)
			else node
		return value,
			true,
			function(nextRaw: T)
				const nextVal = readVal(nextRaw)
				if not sameValue(value:peek(), nextVal) then
					node:set(nextVal)
					emit(nextVal)
				end
			end
	elseif controlled then
		const shown = Flux.computed(function(): T
			return readVal(Flux.read(source))
		end)
		-- The caller decides what shows, so an equal value asks for nothing.
		return shown,
			true,
			function(nextRaw: T)
				const nextVal = readVal(nextRaw)
				if onChange and not sameValue(shown:peek(), nextVal) then
					onChange(nextVal)
				end
			end
	end
	const internal = Flux.signal(defaultValue)
	return internal,
		false,
		function(nextRaw: T)
			const nextVal = readVal(nextRaw)
			if not sameValue(internal:peek(), nextVal) then
				internal:set(nextVal)
				emit(nextVal)
			end
		end
end

const function controllable<T>(props: Props<NoInfer<T>>, fallback: T): Controllable<T>
	const rawProps = props :: Props<T>
	const initial: T = if rawProps.defaultValue ~= nil then rawProps.defaultValue :: T else fallback
	const value, controlled, set = createControllableState(rawProps.value, initial, rawProps.onValueChange, nil)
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
	-- A value, node, or getter (controlled), or `Flux.model(signal)` (two-way).
	read open: (Flux.Reactive<boolean?> | Flux.Model<boolean> | Flux.Model<boolean?>)?,
	-- Starting state when `open` isn't set. Defaults to `false`.
	read defaultOpen: boolean?,
	-- Called with each state the control asks for.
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
Options accepted by `Draft.attach` and `Controllable.textBox`.

[Open Documentation](https://flux.kohl.gg/api/Controllable#draftattachoptions)
]]
export type DraftAttachOptions = {
	-- Resets the draft to its formatted value and releases focus when Escape is pressed (`true` by default).
	read resetOnEscape: boolean?,
	-- Commits the draft on blur even when Enter was not pressed (`true` by default; `false` resets on non-Enter blur).
	read commitOnBlur: boolean?,
}

--[[
Configuration options accepted by `Controllable.draft`.

[Open Documentation](https://flux.kohl.gg/api/Controllable#draftoptions)
]]
export type DraftOptions = {
	-- Formatted text representation read reactively so the field follows external value changes.
	format: Flux.Reactive<string>,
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
	Binds `textBox` to this draft (`Text`, `Focused`, `FocusLost`, Escape reset, and echo-free typing updates) and returns
	an idempotent `detach` callback.

	[Open Documentation](https://flux.kohl.gg/api/Controllable#draft)
	]]
	read attach: (textBox: TextBox, options: DraftAttachOptions?) -> () -> (),
	--[[
	Stops tracking `options.format`, detaches any bound `TextBox`es, and disposes the draft's reactive nodes.

	[Open Documentation](https://flux.kohl.gg/api/Controllable#draft)
	]]
	read Destroy: (self: unknown) -> (),
}

--[[
Single selected value, list of selected values, or `nil` when nothing is selected.

[Open Documentation](https://flux.kohl.gg/api/Controllable#listvalue)
]]
export type ListValue<T = string> = T | { T } | nil

--[[
Configuration for `Controllable.list` helpers controlling single or multi-selection, required constraints, and sort
order.

[Open Documentation](https://flux.kohl.gg/api/Controllable#listoptions)
]]
export type ListOptions<T = string> = {
	-- Hold a list of values rather than a single value.
	read multiple: boolean?,
	-- Prevent removing or toggling off the last selected value.
	read required: boolean?,
	-- Canonical value order for multi-select lists; unlisted entries sort last in their original relative order.
	read order: { T }?,
}

const EMPTY_LIST_OPTIONS: ListOptions<any> = table.freeze({}) :: ListOptions<any>

const function orderList<T>(list: { T }, canonical: { T }): { T }
	const count = #list
	if count <= 1 or #canonical == 0 then
		return table.clone(list)
	end
	const rank: { [any]: number } = {}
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
	const result = table.create(count) :: { T }
	for i = 1, count do
		result[i] = list[indices[i]]
	end
	return result
end

const compatTypeof = Flux.Compat.typeof

const function isListArray(value: unknown): boolean
	if compatTypeof(value) ~= "table" then
		return false
	end
	const tbl = value :: { [any]: any }
	if tbl[1] ~= nil then
		return true
	end
	return next(tbl) == nil
end

const listHelpers = {}

--[[
Normalizes `value` to a fresh array: clones tables, wraps a single value in a 1-element array, or returns `{}` for `nil`.

[Open Documentation](https://flux.kohl.gg/api/Controllable#of)
]]
function listHelpers.of<T>(value: ListValue<T>): { T }
	if isListArray(value) then
		return table.clone(value :: { T })
	elseif value ~= nil then
		return { value :: T }
	end
	return {}
end

--[[
Returns `true` if `value` equals `entry` or contains `entry` when `value` is a list.

[Open Documentation](https://flux.kohl.gg/api/Controllable#has)
]]
function listHelpers.has<T>(value: ListValue<NoInfer<T>>, entry: T): boolean
	if isListArray(value) then
		return table.find(value :: { T }, entry) ~= nil
	end
	return value == entry
end

--[[
Returns a new array ordered according to `canonical`, placing unlisted items last while preserving their original
relative order.

[Open Documentation](https://flux.kohl.gg/api/Controllable#order)
]]
function listHelpers.order<T>(list: { T }, canonical: { T }): { T }
	return orderList(list, canonical)
end

const function filterWithout<T>(list: { T }, entry: T): ({ T }, boolean)
	const remaining: { T } = {}
	local found = false
	for _, item in list do
		if item == entry then
			found = true
		else
			table.insert(remaining, item)
		end
	end
	return remaining, found
end

--[[
Removes all occurrences of `entry` from `current` according to `options`, returning `current` unchanged if `entry` is
absent or `options.required` blocks removing the last value.

[Open Documentation](https://flux.kohl.gg/api/Controllable#remove)
]]
function listHelpers.remove<T>(current: ListValue<NoInfer<T>>, entry: T, options: ListOptions<NoInfer<T>>?): ListValue<T>
	const opts: ListOptions<T> = (options :: any) or (EMPTY_LIST_OPTIONS :: ListOptions<T>)
	const cur = current :: ListValue<T>
	if not opts.multiple then
		if isListArray(cur) then
			const remaining, found = filterWithout(cur :: { T }, entry)
			if not found then
				return cur
			end
			if #remaining == 0 then
				return if opts.required then cur else nil
			end
			return if #remaining == 1 then remaining[1] else remaining
		end
		if cur == entry then
			return if opts.required then cur else nil
		end
		return cur
	end
	const remaining, removed = filterWithout(listHelpers.of(cur), entry)
	if not removed or (opts.required and #remaining == 0) then
		return cur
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
function listHelpers.toggle<T>(current: ListValue<NoInfer<T>>, entry: T, options: ListOptions<NoInfer<T>>?): ListValue<T>
	const opts: ListOptions<T> = (options :: any) or (EMPTY_LIST_OPTIONS :: ListOptions<T>)
	const cur = current :: ListValue<T>
	if not opts.multiple then
		if isListArray(cur) then
			const curList = cur :: { T }
			local onlyEntry = #curList > 0
			for _, item in curList do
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
		if cur == entry then
			return if opts.required then cur else nil
		end
		return entry
	end
	const list = listHelpers.of(cur)
	const remaining, found = filterWithout(list, entry)
	if found then
		if opts.required and #remaining == 0 then
			return cur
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
`fallback` when `defaultValue` is `nil`. Infers `T` automatically from `fallback`.

```luau
const volume = Controllable.value({ value = props.volume, onValueChange = props.onVolume }, 0.5)
```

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
				const flat: type? = flatten(nonNil[1])
				return flat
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

const function asBoolean(v: any): boolean
	return v == true
end

--[[
Creates an `Open` handle from `options.open`, `options.defaultOpen`, and `options.onOpenChange`, defaulting to `false`.

[Open Documentation](https://flux.kohl.gg/api/Controllable#open-1)
]]
function Controllable.open(options: OpenProps): Open
	const open, controlled, setOpen =
		createControllableState(options.open, options.defaultOpen == true, options.onOpenChange, asBoolean)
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
		return Flux.read(options.format)
	end)
	const text = Flux.signal(formatted:peek())
	const dirty = Flux.signal(false)
	const detaches: { [() -> ()]: true } = {}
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

	const function setDraft(nextText: string)
		if destroyed then
			return
		end
		if nextText ~= text:peek() or nextText ~= formatted:peek() then
			dirty:set(true)
		end
		text:set(nextText)
		if options.input then
			options.input(nextText)
		end
	end

	const function focusDraft()
		if destroyed then
			return
		end
		focused = true
	end

	const function commitDraft()
		if destroyed then
			return
		end
		focused = false
		const canonical = formatted:peek()
		local committed, changed = canonical, false
		if not dirty:peek() then
			if text:peek() ~= canonical then
				text:set(canonical)
			end
		else
			committed = text:peek()
			changed = committed ~= canonical
		end
		const keep = if options.commit then options.commit(committed, changed) else nil
		if keep ~= true then
			reset()
		end
	end

	const function attach(textBox: TextBox, attachOptions: DraftAttachOptions?): () -> ()
		local detached = false
		local boxFocused = false
		local syncingText = false
		local escaped = false
		const resetOnEscape = if attachOptions and attachOptions.resetOnEscape == false then false else true
		const commitOnBlur = if attachOptions and attachOptions.commitOnBlur == false then false else true
		const conns: { RBXScriptConnection } = {}
		local stopEscape: (() -> ())? = nil
		local stopDestroy: (() -> ())? = nil
		local syncEffect: Flux.Node<nil>? = nil

		const function clearEscapeWatch()
			if stopEscape ~= nil then
				const stop = stopEscape
				stopEscape = nil
				stop()
			end
		end

		const function writeBoxText(nextText: string)
			if detached or destroyed then
				return
			end
			const okCur, cur = Internal.readProp(textBox, "Text")
			if okCur and cur == nextText then
				return
			end
			syncingText = true
			Internal.tryWriteProp(textBox, "Text", nextText)
			syncingText = false
		end

		const function detach()
			if detached then
				return
			end
			detached = true
			detaches[detach] = nil
			clearEscapeWatch()
			Internal.disconnectList(conns)
			if syncEffect ~= nil then
				syncEffect:Destroy()
				syncEffect = nil
			end
			if stopDestroy ~= nil then
				const stop = stopDestroy
				stopDestroy = nil
				stop()
			end
		end

		if destroyed then
			return detach
		end

		writeBoxText(text:peek())
		syncEffect = Flux.withOwner(nil, function(): Flux.Node<nil>
			return Flux.effect(function()
				writeBoxText(text:get())
			end)
		end)

		const boxAny: any = textBox
		if boxAny.Focused ~= nil then
			conns[#conns + 1] = boxAny.Focused:Connect(function()
				if detached or destroyed then
					return
				end
				boxFocused = true
				escaped = false
				focusDraft()
				if resetOnEscape and stopEscape == nil and Enum ~= nil then
					stopEscape = Flux.withOwner(nil, function(): () -> ()
						return Input.onInputBegan(function(input: InputObject, _processed: boolean, source: PluginGui?)
							if
								not detached
								and boxFocused
								and source == PluginHost.of(textBox)
								and input.KeyCode == Enum.KeyCode.Escape
							then
								escaped = true
								focused = false
								reset()
								writeBoxText(text:peek())
								const releaseFn = boxAny.ReleaseFocus
								if type(releaseFn) == "function" then
									pcall(releaseFn, textBox, false)
								end
							end
						end)
					end)
				end
			end)
		end

		Internal.tryConnectProp(textBox, "Text", function()
			if detached or destroyed or syncingText then
				return
			end
			const isFocusedFn = boxAny.IsFocused
			const currentlyFocused = boxFocused
				or (type(isFocusedFn) == "function" and (isFocusedFn :: (any) -> boolean)(textBox) == true)
			if not currentlyFocused then
				return
			end
			const okCur, cur = Internal.readProp(textBox, "Text")
			if okCur and type(cur) == "string" and cur ~= text:peek() then
				setDraft(cur)
			end
		end, conns)

		if boxAny.FocusLost ~= nil then
			conns[#conns + 1] = boxAny.FocusLost:Connect(function(enterPressed: boolean?, causeInput: InputObject?)
				if detached or destroyed then
					return
				end
				boxFocused = false
				clearEscapeWatch()
				const wasEscape = escaped
					or (
						resetOnEscape
						and Enum ~= nil
						and causeInput ~= nil
						and (causeInput :: any).KeyCode == Enum.KeyCode.Escape
					)
				escaped = false
				if wasEscape then
					focused = false
					reset()
				elseif commitOnBlur or enterPressed == true then
					commitDraft()
				else
					focused = false
					reset()
				end
				writeBoxText(text:peek())
			end)
		end

		stopDestroy = Handles.onDestroying(textBox, detach)
		detaches[detach] = true
		if Flux.getOwner() ~= nil then
			Flux.cleanup(detach)
		end
		return detach
	end

	const function destroy(_self: any?)
		if destroyed then
			return
		end
		destroyed = true
		for detach in table.clone(detaches) do
			detach()
		end
		table.clear(detaches)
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
		set = setDraft,
		focus = focusDraft,
		commit = commitDraft,
		reset = reset,
		attach = attach,
		Destroy = destroy,
	})
end

--[[
Creates a `Draft` text controller and immediately attaches it to `textBox`, cleaning up on scope disposal or
`textBox.Destroying`.

[Open Documentation](https://flux.kohl.gg/api/Controllable#textbox)
]]
function Controllable.textBox(textBox: TextBox, options: DraftOptions & DraftAttachOptions): Draft
	const draft = Controllable.draft(options)
	draft.attach(textBox, options)
	return draft
end

--[[
Selection state helpers (`of`, `has`, `toggle`, `remove`, `order`) for controls that hold one value or a list of values.

[Open Documentation](https://flux.kohl.gg/api/Controllable#list)
]]
Controllable.list = table.freeze(listHelpers)

return table.freeze(Controllable)
