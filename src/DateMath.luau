--!strict
--[[
Pure Gregorian calendar arithmetic in UTC Unix seconds. Headless-safe with zero engine globals.

[Open Documentation](https://flux.kohl.gg/guide/packages/primitives)
]]

--[[
Inclusive UTC day timestamp endpoints `{ from, to }` representing a selected date range.

[Open Documentation](https://flux.kohl.gg/api/DateMath#range)
]]
export type Range = { from: number?, to: number? }
--[[
Selected calendar value: a single UTC timestamp or a `Range` table.

[Open Documentation](https://flux.kohl.gg/api/DateMath#value)
]]
export type Value = number | Range
--[[
Calendar selection mode (`"single"` or `"range"`).

[Open Documentation](https://flux.kohl.gg/api/DateMath#mode)
]]
export type Mode = "single" | "range"
--[[
Visual selection role of a calendar day cell (`"none"`, `"start"`, `"end"`, `"single"`, or `"inside"`).

[Open Documentation](https://flux.kohl.gg/api/DateMath#daystate)
]]
export type DayState = "none" | "start" | "end" | "single" | "inside"
--[[
Decomposed UTC calendar fields: `year`, `month` (`1..12`), `day` (`1..31`), `wday` (`1..7`, Sunday = `1`), and `yday` (`1..366`).

[Open Documentation](https://flux.kohl.gg/api/DateMath#parts)
]]
export type Parts = { year: number, month: number, day: number, wday: number, yday: number }

const DAY = 86400
const WEEKS = 6
const COLUMNS = 7
const GRID_CELLS = WEEKS * COLUMNS

const MONTH_LENGTHS = table.freeze({ 31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31 })

const DateMath = {
	--[[
	Seconds in one UTC day (`86400`).

	[Open Documentation](https://flux.kohl.gg/api/DateMath#day)
	]]
	DAY = DAY,
	--[[
	Number of week rows rendered in a standard calendar month grid (`6`).

	[Open Documentation](https://flux.kohl.gg/api/DateMath#weeks)
	]]
	WEEKS = WEEKS,
	--[[
	Number of weekday columns in a calendar grid (`7`).

	[Open Documentation](https://flux.kohl.gg/api/DateMath#columns)
	]]
	COLUMNS = COLUMNS,
	--[[
	Total day cells in a calendar month grid (`WEEKS * COLUMNS = 42`).

	[Open Documentation](https://flux.kohl.gg/api/DateMath#grid-cells)
	]]
	GRID_CELLS = GRID_CELLS,
}

-- Howard Hinnant's civil-to-days algorithm: days since 1970-01-01 UTC.
const function daysFromCivil(year: number, month: number, day: number): number
	const y = if month <= 2 then year - 1 else year
	const era = math.floor(y / 400)
	const yoe = y - era * 400
	const m = if month > 2 then month - 3 else month + 9
	const doy = math.floor((153 * m + 2) / 5) + day - 1
	const doe = yoe * 365 + math.floor(yoe / 4) - math.floor(yoe / 100) + doy
	return era * 146097 + doe - 719468
end

-- Inverse civil-from-days algorithm: UTC year, month, and day from days since 1970-01-01.
const function civilFromDays(z: number): (number, number, number)
	const shifted = z + 719468
	const era = math.floor(shifted / 146097)
	const doe = shifted - era * 146097
	const yoe = math.floor((doe - math.floor(doe / 1460) + math.floor(doe / 36524) - math.floor(doe / 146096)) / 365)
	const y = yoe + era * 400
	const doy = doe - (365 * yoe + math.floor(yoe / 4) - math.floor(yoe / 100))
	const mp = math.floor((5 * doy + 2) / 153)
	const day = doy - math.floor((153 * mp + 2) / 5) + 1
	const month = if mp < 10 then mp + 3 else mp - 9
	const year = if month <= 2 then y + 1 else y
	return year, month, day
end

const function finite(value: number): boolean
	return math.isfinite(value)
end

--[[
Returns `true` when Gregorian `year` is a leap year.

[Open Documentation](https://flux.kohl.gg/api/DateMath#isleapyear)
]]
function DateMath.isLeapYear(year: number): boolean
	if not finite(year) then
		return false
	end
	const y = math.floor(year)
	return y % 4 == 0 and (y % 100 ~= 0 or y % 400 == 0)
end

--[[
Returns the number of days in `month` (`1..12`) for `year`, accounting for leap-year February.

[Open Documentation](https://flux.kohl.gg/api/DateMath#daysin)
]]
function DateMath.daysIn(year: number, month: number): number
	if not finite(month) then
		return MONTH_LENGTHS[1]
	end
	const m = math.clamp(math.floor(month), 1, 12)
	if m == 2 and finite(year) and DateMath.isLeapYear(math.floor(year)) then
		return 29
	end
	return MONTH_LENGTHS[m]
end

--[[
Converts `(year, month, day)` to UTC midnight Unix seconds, clamping `month` and `day` into valid bounds (`0` if non-finite).

[Open Documentation](https://flux.kohl.gg/api/DateMath#fromparts)
]]
function DateMath.fromParts(year: number, month: number, day: number): number
	if not finite(year) or not finite(month) or not finite(day) then
		return 0
	end
	const y = math.floor(year)
	const m = math.clamp(math.floor(month), 1, 12)
	const d = math.clamp(math.floor(day), 1, DateMath.daysIn(y, m))
	return daysFromCivil(y, m, d) * DAY
end

--[[
Truncates `time` down to UTC midnight (`0` if non-finite).

[Open Documentation](https://flux.kohl.gg/api/DateMath#day-1)
]]
function DateMath.day(time: number): number
	if not finite(time) then
		return 0
	end
	return math.floor(time / DAY) * DAY
end

--[[
Decomposes UTC Unix timestamp `time` into `{ year, month, day, wday, yday }`.

[Open Documentation](https://flux.kohl.gg/api/DateMath#parts-1)
]]
function DateMath.parts(time: number): Parts
	const z = if finite(time) then math.floor(time / DAY) else 0
	const year, month, day = civilFromDays(z)
	const wday = (z + 4) % 7 + 1
	const yday = z - daysFromCivil(year, 1, 1) + 1
	return {
		year = year,
		month = month,
		day = day,
		wday = wday,
		yday = yday,
	}
end

--[[
Returns the 1-based weekday (`1` = Sunday .. `7` = Saturday) of the first day of `(year, month)`.

[Open Documentation](https://flux.kohl.gg/api/DateMath#weekdayoffirst)
]]
function DateMath.weekdayOfFirst(year: number, month: number): number
	if not finite(year) or not finite(month) then
		return 5
	end
	const z = daysFromCivil(math.floor(year), math.clamp(math.floor(month), 1, 12), 1)
	return (z + 4) % 7 + 1
end

--[[
Returns the UTC midnight timestamp of the first day of the month containing `time`.

[Open Documentation](https://flux.kohl.gg/api/DateMath#month)
]]
function DateMath.month(time: number): number
	const p = DateMath.parts(time)
	return daysFromCivil(p.year, p.month, 1) * DAY
end

--[[
Shifts `time` by `delta` whole months, clamping the day of month to the target month's length.

[Open Documentation](https://flux.kohl.gg/api/DateMath#addmonths)
]]
function DateMath.addMonths(time: number, delta: number): number
	if not finite(delta) then
		return DateMath.day(time)
	end
	const p = DateMath.parts(time)
	const totalMonths = (p.month - 1) + math.floor(delta)
	const year = p.year + math.floor(totalMonths / 12)
	const month = totalMonths % 12 + 1
	const day = math.min(p.day, DateMath.daysIn(year, month))
	return daysFromCivil(year, month, day) * DAY
end

--[[
Replaces the year and month of `time` with `(year, month)`, clamping the day of month to the target month's length.

[Open Documentation](https://flux.kohl.gg/api/DateMath#setyearmonth)
]]
function DateMath.setYearMonth(time: number, year: number, month: number): number
	if not finite(year) or not finite(month) then
		return DateMath.day(time)
	end
	const p = DateMath.parts(time)
	const y = math.floor(year)
	const m = math.clamp(math.floor(month), 1, 12)
	const day = math.min(p.day, DateMath.daysIn(y, m))
	return daysFromCivil(y, m, day) * DAY
end

--[[
Clamps `time` (at day precision) between optional `min` and `max` timestamps.

[Open Documentation](https://flux.kohl.gg/api/DateMath#clamp)
]]
function DateMath.clamp(time: number, min: number?, max: number?): number
	local current = DateMath.day(time)
	if min ~= nil then
		const low = DateMath.day(min)
		if current < low then
			current = low
		end
	end
	if max ~= nil then
		const high = DateMath.day(max)
		if current > high then
			current = high
		end
	end
	return current
end

--[[
Returns the 7 weekday indices (`1..7`, Sunday = `1`) ordered starting from `weekStart` (default `1`).

[Open Documentation](https://flux.kohl.gg/api/DateMath#columns-1)
]]
function DateMath.columns(weekStart: number?): { number }
	const start = if weekStart ~= nil and finite(weekStart) then math.clamp(math.floor(weekStart), 1, 7) else 1
	const out: { number } = table.create(COLUMNS, 0)
	for index = 0, COLUMNS - 1 do
		out[index + 1] = (start - 1 + index) % 7 + 1
	end
	return out
end

--[[
Returns the 42 UTC midnight day timestamps forming a 6-week calendar grid for the month containing `month`.

[Open Documentation](https://flux.kohl.gg/api/DateMath#days)
]]
function DateMath.days(month: number, weekStart: number?): { number }
	const p = DateMath.parts(month)
	const firstZ = daysFromCivil(p.year, p.month, 1)
	const firstWday = (firstZ + 4) % 7 + 1
	const start = if weekStart ~= nil and finite(weekStart) then math.clamp(math.floor(weekStart), 1, 7) else 1
	const offset = (firstWday - start) % 7
	const out: { number } = table.create(GRID_CELLS, 0)
	for index = 0, GRID_CELLS - 1 do
		out[index + 1] = (firstZ + index - offset) * DAY
	end
	return out
end

--[[
Formats `day` as an ISO-8601 date identifier (`"YYYY-MM-DD"`).

[Open Documentation](https://flux.kohl.gg/api/DateMath#id)
]]
function DateMath.id(day: number): string
	const p = DateMath.parts(day)
	return string.format("%04d-%02d-%02d", p.year, p.month, p.day)
end

--[[
Returns `true` when finite timestamps `a` and `b` fall on the same UTC day.

[Open Documentation](https://flux.kohl.gg/api/DateMath#same)
]]
function DateMath.same(a: number?, b: number?): boolean
	if a == nil or b == nil or not finite(a) or not finite(b) then
		return false
	end
	return DateMath.day(a) == DateMath.day(b)
end

--[[
Returns `true` when `day` falls in the same UTC year and month as `month`.

[Open Documentation](https://flux.kohl.gg/api/DateMath#inmonth)
]]
function DateMath.inMonth(day: number, month: number): boolean
	if not finite(day) or not finite(month) then
		return false
	end
	const one, two = DateMath.parts(day), DateMath.parts(month)
	return one.year == two.year and one.month == two.month
end

--[[
Returns a normalized `Range` copy with `from <= to` when both endpoints are present.

[Open Documentation](https://flux.kohl.gg/api/DateMath#order)
]]
function DateMath.order(range: Range?): Range
	const value: Range = range or {}
	const from: number?, to: number? = value.from, value.to
	if from ~= nil and to ~= nil and to < from then
		return { from = to, to = from }
	end
	return { from = from, to = to }
end

--[[
Returns `true` when `day` lies inclusively within `range` at day precision.

[Open Documentation](https://flux.kohl.gg/api/DateMath#within)
]]
function DateMath.within(day: number, range: Range?): boolean
	if not finite(day) then
		return false
	end
	const ordered = DateMath.order(range)
	const from, to = ordered.from, ordered.to
	if from == nil or to == nil or not finite(from) or not finite(to) then
		return false
	end
	const target = DateMath.day(day)
	return target >= DateMath.day(from) and target <= DateMath.day(to)
end

--[[
Advances an interactive range selection by picking `day`: starts a fresh `{ from = day }` when empty or already
completed, or completes `{ from, to }` ordered chronologically.

[Open Documentation](https://flux.kohl.gg/api/DateMath#pick)
]]
function DateMath.pick(range: Range?, day: number): Range
	const current: Range = range or {}
	const picked = DateMath.day(day)
	if current.from == nil or current.to ~= nil then
		return { from = picked, to = nil }
	end
	return DateMath.order({ from = current.from, to = picked })
end

--[[
Computes the `DayState` (`"none"`, `"start"`, `"end"`, `"single"`, or `"inside"`) of `day` for `mode` and `value`.

[Open Documentation](https://flux.kohl.gg/api/DateMath#stateof)
]]
function DateMath.stateOf(mode: Mode, day: number, value: Value?): DayState
	if not finite(day) then
		return "none"
	end
	if mode == "range" then
		const raw = if type(value) == "table" then value :: Range else nil
		local from: number? = if raw ~= nil then raw.from else nil
		local to: number? = if raw ~= nil then raw.to else nil
		if from ~= nil and to ~= nil and to < from then
			from, to = to, from
		end
		const target = DateMath.day(day)
		const validFrom = from ~= nil and finite(from)
		const validTo = to ~= nil and finite(to)
		const sameFrom = validFrom and target == DateMath.day(from :: number)
		const sameTo = validTo and target == DateMath.day(to :: number)
		if sameFrom and sameTo then
			return "single"
		elseif sameFrom then
			return if validTo then "start" else "single"
		elseif sameTo then
			return "end"
		elseif
			validFrom
			and validTo
			and target >= DateMath.day(from :: number)
			and target <= DateMath.day(to :: number)
		then
			return "inside"
		end
		return "none"
	end
	return if type(value) == "number" and DateMath.same(day, value) then "single" else "none"
end

return table.freeze(DateMath)
