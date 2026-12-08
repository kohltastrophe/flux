--!strict
--[[
Numbers for people: thousands separators and short forms (`1.2K`, `3.4M`, `5B`), as currency displays, prices, and
stat cards show them.

```luau
Number.commas(1234567) --> "1,234,567"
```

[Open Documentation](https://flux.kohl.gg/guide/packages/primitives)
]]

const SUFFIXES = { "K", "M", "B", "T", "Qa", "Qi" }

const Number = {}

const function nonFinite(value: number): string?
	if math.isnan(value) then
		return "NaN"
	elseif value == math.huge then
		return "∞"
	elseif value == -math.huge then
		return "-∞"
	end
	return nil
end

const function clampPlaces(places: number?): number
	const n = places or 0
	if math.isnan(n) then
		return 0
	end
	return math.clamp(math.floor(n), 0, 99)
end

-- Rounded to `places` decimals; adding zero turns a negative zero into zero, so -0.2 reads "0" rather than "-0".
const function fixed(value: number, places: number): string
	const clamped = clampPlaces(places)
	const scale = 10 ^ clamped
	const scaled = value * scale
	if math.isfinite(scaled) then
		return string.format(`%.{clamped}f`, math.round(scaled) / scale + 0)
	end
	return string.format(`%.{clamped}f`, value + 0)
end

-- Trims trailing zeros (and a bare point) from a decimal.
const function trim(text: string): string
	if string.find(text, ".", 1, true) then
		text = string.gsub(text, "0+$", "")
		text = string.gsub(text, "%.$", "")
	end
	return text
end

--[[
Formats `value` rounded to `places` decimals (default `0`), trimming trailing zeros and any bare decimal point.
Values rounding to zero format as `"0"`, never `"-0"`.

[Open Documentation](https://flux.kohl.gg/api/Number#decimal)
]]
function Number.decimal(value: number, places: number?): string
	const special = nonFinite(value)
	if special ~= nil then
		return special
	end
	return trim(fixed(value, clampPlaces(places)))
end

--[[
Formats `value` with thousands grouping using `separator` (default `","`) and up to `decimals` trimmed decimal places.

[Open Documentation](https://flux.kohl.gg/api/Number#commas)
]]
function Number.commas(value: number, decimals: number?, separator: string?): string
	const special = nonFinite(value)
	if special ~= nil then
		return special
	end
	const places = clampPlaces(decimals)
	const text = fixed(value, places)
	const sign, whole, fraction = string.match(text, "^(%-?)(%d+)(.*)$")
	if whole == nil then
		return text
	end
	const sep = separator or ","
	const len = #whole
	local grouped: string
	if len <= 3 then
		grouped = whole
	else
		local head = len % 3
		if head == 0 then
			head = 3
		end
		const escapedSep = if string.find(sep, "%", 1, true) then (string.gsub(sep, "%%", "%%%%")) else sep
		grouped = string.sub(whole, 1, head) .. string.gsub(string.sub(whole, head + 1), "(%d%d%d)", `{escapedSep}%1`)
	end
	const tail = trim(`0{fraction}`)
	return `{sign}{grouped}{string.sub(tail, 2)}`
end

--[[
Formats `value` using compact suffixes (`K`, `M`, `B`, `T`, `Qa`, `Qi`) above `1000` with `decimals` trimmed places
(default `1`), promoting values that round up to `1000` into the next unit.

[Open Documentation](https://flux.kohl.gg/api/Number#abbreviate)
]]
function Number.abbreviate(value: number, decimals: number?): string
	const special = nonFinite(value)
	if special ~= nil then
		return special
	end
	const places = clampPlaces(if decimals == nil then 1 else decimals)
	const magnitude = math.abs(value)
	const scale = 10 ^ places
	if math.round(magnitude * scale) / scale < 1000 then
		-- `fixed` keeps the sign, and drops it from a value that rounds to zero.
		return trim(fixed(value, places))
	end
	local index = 0
	local shown = magnitude
	repeat
		index += 1
		shown = magnitude / 1000 ^ index
	until index == #SUFFIXES or math.round(shown * scale) / scale < 1000
	const sign = if value < 0 then "-" else ""
	return `{sign}{trim(fixed(shown, places))}{SUFFIXES[index]}`
end

--[[
Formats `value` as an English ordinal string (`"1st"`, `"2nd"`, `"3rd"`, `"11th"`, `"22nd"`).

[Open Documentation](https://flux.kohl.gg/api/Number#ordinal)
]]
function Number.ordinal(value: number): string
	const special = nonFinite(value)
	if special ~= nil then
		return special
	end
	const whole = math.floor(value) + 0
	const lastTwo = math.abs(whole) % 100
	const last = math.abs(whole) % 10
	const suffix = if lastTwo >= 11 and lastTwo <= 13
		then "th"
		elseif last == 1 then "st"
		elseif last == 2 then "nd"
		elseif last == 3 then "rd"
		else "th"
	return `{whole}{suffix}`
end

--[[
Formats `fraction` (`0.256`) as a percentage string (`"26%"`, or `"25.6%"` with `decimals = 1`).

[Open Documentation](https://flux.kohl.gg/api/Number#percent)
]]
function Number.percent(fraction: number, decimals: number?): string
	const special = nonFinite(fraction)
	if special ~= nil then
		return special
	end
	const places = clampPlaces(decimals)
	return `{trim(fixed(fraction * 100, places))}%`
end

return table.freeze(Number)
