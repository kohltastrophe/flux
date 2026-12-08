--!strict
--[[
Durations in seconds, read from and written as text: `"1d2h"`, `"90m"`, `"1.5 hours"`, a bare number (seconds by
default), `0` for the session (until the server shuts down), and `-1` for forever. `parse` also takes the words
`session` and `forever`, and `compact` writes text that `parse` reads back.

```luau
Duration.parse("1d 2h") --> 93600
```

[Open Documentation](https://flux.kohl.gg/guide/packages/primitives)
]]

--[[
Named duration unit accepted by `Duration.parse` and `Duration.seconds`.

[Open Documentation](https://flux.kohl.gg/api/Duration#unit)
]]
export type Unit = "millisecond" | "second" | "minute" | "hour" | "day" | "week" | "month" | "year"

--- @ignore
type UnitDef = { seconds: number, name: Unit, short: string, aliases: { string } }

const SESSION = 0
const FOREVER = -1
const TOKEN_PATTERN = "^%s*(%d+%.?%d*)%s*(%a+)"

-- Largest first. Every unit of a second or more is a whole number of seconds.
const UNITS: { UnitDef } = {
	{ seconds = 60 * 60 * 24 * 365.25, name = "year", short = "y", aliases = { "yr" } },
	{ seconds = 60 * 60 * 24 * 30, name = "month", short = "mo", aliases = {} },
	{ seconds = 60 * 60 * 24 * 7, name = "week", short = "w", aliases = { "wk" } },
	{ seconds = 60 * 60 * 24, name = "day", short = "d", aliases = {} },
	{ seconds = 60 * 60, name = "hour", short = "h", aliases = { "hr" } },
	{ seconds = 60, name = "minute", short = "m", aliases = { "min" } },
	{ seconds = 1, name = "second", short = "s", aliases = { "sec" } },
	{ seconds = 1 / 1000, name = "millisecond", short = "ms", aliases = {} },
}
const BY_NAME: { [string]: UnitDef } = {}
const NAMES: { Unit } = {}
for _, unit in UNITS do
	BY_NAME[unit.name] = unit
	table.insert(NAMES, unit.name)
end

const SESSION_WORDS = { session = true, server = true }
const FOREVER_WORDS = { forever = true, permanent = true, perm = true, never = true }

const Duration = {
	--[[
	Sentinel duration (`0`) representing the current server session.

	[Open Documentation](https://flux.kohl.gg/api/Duration#session)
	]]
	SESSION = SESSION,
	--[[
	Sentinel duration (`-1`) representing a permanent duration.

	[Open Documentation](https://flux.kohl.gg/api/Duration#forever)
	]]
	FOREVER = FOREVER,
	--[[
	Ordered list of supported duration unit names, largest first.

	[Open Documentation](https://flux.kohl.gg/api/Duration#units)
	]]
	UNITS = table.freeze(NAMES),
}

--[[
Returns the number of seconds in a unit name or abbreviation (`"m"` is a minute, `"mo"` a month, `"ms"` a
millisecond; trailing plural `"s"` is ignored), or `nil` when unrecognized.

[Open Documentation](https://flux.kohl.gg/api/Duration#unit-1)
]]
function Duration.unit(text: string): number?
	local unit = string.lower(text)
	if unit == "" then
		return nil
	elseif unit == "m" then
		return 60
	elseif unit == "ms" or unit == "mss" then
		return 1 / 1000
	end
	if #unit > 1 and string.sub(unit, -1) == "s" then
		unit = string.sub(unit, 1, -2)
	end
	-- Exact abbreviations first, so "mo" is a month and "min" a minute.
	for _, definition in UNITS do
		if unit == definition.short then
			return definition.seconds
		end
	end
	-- Then prefixes, smallest unit first, so "mi" is a millisecond.
	for index = #UNITS, 1, -1 do
		const definition = UNITS[index]
		if string.sub(definition.name, 1, #unit) == unit then
			return definition.seconds
		end
		if table.find(definition.aliases, unit) then
			return definition.seconds
		end
	end
	return nil
end

--[[
Parses duration text into seconds, or returns `nil` for invalid text. A bare number uses `unit` (defaulting to
seconds); negative numbers or `"forever"`/`"permanent"`/`"perm"`/`"never"` return `-1`; `"session"`/`"server"` return `0`.

[Open Documentation](https://flux.kohl.gg/api/Duration#parse)
]]
function Duration.parse(text: string, unit: Unit?): number?
	const input = string.lower((string.gsub(string.gsub(text, "^%s+", ""), "%s+$", "")))
	if input == "" then
		return nil
	elseif SESSION_WORDS[input] then
		return SESSION
	elseif FOREVER_WORDS[input] then
		return FOREVER
	end
	const number = tonumber(input)
	if number ~= nil then
		if not math.isfinite(number) then
			return nil
		elseif number < 0 then
			return FOREVER
		elseif number == 0 then
			return SESSION
		end
		const scale = if unit ~= nil and BY_NAME[unit] then BY_NAME[unit].seconds else 1
		return number * scale
	end
	local pos = 1
	const len = #input
	local seconds = 0
	while pos <= len do
		const _, stop, amountStr, name = string.find(input, TOKEN_PATTERN, pos)
		if stop == nil then
			return nil
		end
		const amount = tonumber(amountStr :: string)
		const size = Duration.unit(name :: string)
		if amount == nil or size == nil then
			return nil
		end
		seconds += amount * size
		pos = stop + 1
	end
	return seconds
end

-- Splits whole seconds into unit counts, largest first, skipping empty units.
const function parts(seconds: number, smallest: number): { { count: number, unit: UnitDef } }
	const list = {}
	local remaining = math.floor(seconds + 0.5)
	for _, definition in UNITS do
		if definition.seconds < smallest then
			break
		end
		const count = math.floor(remaining / definition.seconds)
		if count > 0 then
			remaining -= count * definition.seconds
			table.insert(list, { count = count, unit = definition })
		end
	end
	return list
end

--[[
Formatting options accepted by `Duration.compact` and `Duration.long`.

[Open Documentation](https://flux.kohl.gg/api/Duration#formatoptions)
]]
export type FormatOptions = {
	-- Maximum number of units to emit, largest first (default: all non-zero units).
	units: number?,
	-- Override text for `0` (or values rounding to `0`), negative numbers, session (`0`), or forever (`math.huge` / negative when `forever` is given).
	zero: string?,
	negative: string?,
	session: string?,
	forever: string?,
}

const function formatParts(seconds: number, smallest: number, units: number?, longForm: boolean): string?
	const list = parts(seconds, smallest)
	if #list == 0 then
		return nil
	end
	const limit = units or #list
	const words = {}
	for index = 1, math.min(limit, #list) do
		const part = list[index]
		if longForm then
			const plural = if part.count == 1 then "" else "s"
			table.insert(words, `{part.count} {part.unit.name}{plural}`)
		else
			table.insert(words, `{part.count}{part.unit.short}`)
		end
	end
	return table.concat(words, if longForm then ", " else " ")
end

const function formatDuration(seconds: number, options: FormatOptions?, longForm: boolean): string
	const zeroFallback = if longForm then "0 seconds" else "0s"
	if math.isnan(seconds) then
		return zeroFallback
	elseif seconds == SESSION then
		return (options and (options.zero or options.session)) or zeroFallback
	elseif seconds == math.huge then
		return (options and options.forever) or "∞"
	elseif seconds < 0 then
		if options and options.forever ~= nil then
			return options.forever
		end
		if math.floor(-seconds + 0.5) == 0 then
			return (options and options.zero) or zeroFallback
		elseif options and options.negative ~= nil then
			return options.negative
		elseif seconds == -math.huge then
			return "-∞"
		end
		const text = formatParts(-seconds, 1, options and options.units, longForm)
		return if text ~= nil then `-{text}` else zeroFallback
	elseif math.floor(seconds + 0.5) == 0 then
		return (options and options.zero) or zeroFallback
	end
	return formatParts(seconds, 1, options and options.units, longForm) or zeroFallback
end

--[[
Formats `seconds` into compact text that `Duration.parse` can read back (`"1d 2h"`, `"45s"`, `"0s"`, or `"∞"`).
Fractional seconds round to the nearest whole second.

[Open Documentation](https://flux.kohl.gg/api/Duration#compact)
]]
function Duration.compact(seconds: number, options: FormatOptions?): string
	return formatDuration(seconds, options, false)
end

--[[
Formats `seconds` as full words (`"1 day, 2 hours"`, `"0 seconds"`, or `"∞"`).

[Open Documentation](https://flux.kohl.gg/api/Duration#long)
]]
function Duration.long(seconds: number, options: FormatOptions?): string
	return formatDuration(seconds, options, true)
end

--[[
Returns the number of seconds in one `unit` (`Duration.seconds("day")` returns `86400`).

[Open Documentation](https://flux.kohl.gg/api/Duration#seconds)
]]
function Duration.seconds(unit: Unit): number
	const definition = BY_NAME[unit]
	assert(definition, `unknown duration unit {unit}`)
	return definition.seconds
end

--[[
Formats `seconds` as a timer clock (`"1:02:03"`, `"2:03"`, `"0:03"`, or `"9d 0:00:03"`). When `pad` is `true`,
minute-only clocks keep two digits (`"02:03"`).

[Open Documentation](https://flux.kohl.gg/api/Duration#clock)
]]
function Duration.clock(seconds: number, pad: boolean?): string
	if not math.isfinite(seconds) or seconds <= 0 then
		return if pad then "00:00" else "0:00"
	end
	const total = math.floor(seconds)
	const days = math.floor(total / 86400)
	const hours = math.floor(total % 86400 / 3600)
	const minutes = math.floor(total % 3600 / 60)
	const rest = total % 60
	if days > 0 then
		return string.format("%dd %d:%02d:%02d", days, hours, minutes, rest)
	end
	if hours > 0 then
		return string.format("%d:%02d:%02d", hours, minutes, rest)
	end
	return string.format(if pad then "%02d:%02d" else "%d:%02d", minutes, rest)
end

return table.freeze(Duration)
