--!strict
--[[
Selection state helpers for controls that hold one string or, with `multiple`, a list of strings (selects, toggle
groups, accordions, user pickers). Components manage state via `Controllable` and pass values here.

```luau
local next = ValueList.toggle(control.value:peek(), "red", { multiple = true, order = optionValues })
```

[Open Documentation](https://flux.kohl.gg/guide/packages/primitives)
]]

--[[
Single selected value, list of selected values, or `nil` when nothing is selected.

[Open Documentation](https://flux.kohl.gg/api/ValueList#value)
]]
export type Value = string | { string } | nil

--[[
Configuration for `ValueList.toggle` controlling single vs. multi-selection, required constraints, and sort order.

[Open Documentation](https://flux.kohl.gg/api/ValueList#options)
]]
export type Options = {
	-- Hold a list of values rather than a single string.
	multiple: boolean?,
	-- Prevent toggling off the last selected value.
	required: boolean?,
	-- Canonical value order for multi-select lists; unlisted entries sort last. Defaults to insertion order.
	order: { string }?,
}

const ValueList = {}

--[[
Normalizes `value` to a fresh string array: clones tables, wraps a single string in a 1-element array, or returns `{}` for `nil`.

[Open Documentation](https://flux.kohl.gg/api/ValueList#of)
]]
function ValueList.of(value: Value): { string }
	if type(value) == "table" then
		return table.clone(value)
	elseif type(value) == "string" then
		return { value }
	end
	return {}
end

--[[
Returns `true` if `value` equals `entry` or contains `entry` when `value` is a list.

[Open Documentation](https://flux.kohl.gg/api/ValueList#has)
]]
function ValueList.has(value: Value, entry: string): boolean
	if type(value) == "table" then
		return table.find(value, entry) ~= nil
	end
	return value == entry
end

--[[
Returns `current` with `entry` toggled according to `options`.
Single mode toggles between `entry` and `nil`; multi mode inserts or removes `entry` and sorts by `options.order` when
provided. Returns `current` unchanged when `options.required` blocks removing the last value, so `next ~= current`
indicates a change.

[Open Documentation](https://flux.kohl.gg/api/ValueList#toggle)
]]
function ValueList.toggle(current: Value, entry: string, options: Options?): Value
	const opts: Options = options or {}
	if not opts.multiple then
		if type(current) == "table" then
			const first = current[1]
			if opts.required then
				return entry
			elseif first == entry and #current == 1 then
				return nil
			end
			return entry
		end
		if current == entry then
			return if opts.required then current else nil
		end
		return entry
	end
	const list = ValueList.of(current)
	const at = table.find(list, entry)
	if at then
		if opts.required and #list == 1 then
			return current
		end
		table.remove(list, at)
		return list
	end
	table.insert(list, entry)
	const order = opts.order
	if order and #list > 1 then
		if #order <= 8 then
			table.sort(list, function(a: string, b: string): boolean
				return (table.find(order, a) or math.huge) < (table.find(order, b) or math.huge)
			end)
		else
			const rank: { [string]: number } = {}
			for index, value in order do
				rank[value] = index
			end
			table.sort(list, function(a: string, b: string): boolean
				return (rank[a] or math.huge) < (rank[b] or math.huge)
			end)
		end
	end
	return list
end

return table.freeze(ValueList)
