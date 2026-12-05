--!nonstrict
local Helpers
if game ~= nil then
	Helpers =
		require(game:GetService("ReplicatedStorage"):WaitForChild("FluxPrimitives.unit"):WaitForChild("Helpers")) :: any
else
	Helpers = require("./Helpers")
end

const DateMath = Helpers.FluxPrimitives.DateMath
const test = Helpers.test
const expect = Helpers.expect

const DAY = DateMath.DAY
const TODAY = DateMath.fromParts(2026, 9, 17)

test("date math · pure Gregorian leap years, clamping, month jumps and range states", function()
	expect.eq(DateMath.isLeapYear(1900), false, "century years not divisible by 400 are common years")
	expect.eq(DateMath.isLeapYear(2000), true, "400-year centuries are leap years")
	expect.eq(DateMath.isLeapYear(2026), false)
	expect.eq(DateMath.isLeapYear(2028), true)
	expect.eq(DateMath.daysIn(1900, 2), 28)
	expect.eq(DateMath.daysIn(2000, 2), 29)
	expect.eq(DateMath.daysIn(2026, 4), 30)
	expect.eq(DateMath.fromParts(2026, 9, 17), TODAY)
	expect.eq(DateMath.weekdayOfFirst(2026, 9), 3, "1 September 2026 is a Tuesday")

	const parts = DateMath.parts(TODAY)
	expect.eq(parts.year, 2026)
	expect.eq(parts.month, 9)
	expect.eq(parts.day, 17)
	expect.eq(parts.wday, 5)
	expect.eq(DateMath.day(TODAY + 43210), TODAY)
	expect.eq(DateMath.id(DateMath.month(TODAY)), "2026-09-01")
	expect.eq(DateMath.same(TODAY, TODAY + 1234), true)
	expect.eq(DateMath.same(TODAY, nil), false)
	expect.eq(DateMath.inMonth(TODAY, DateMath.fromParts(2026, 9, 1)), true)
	expect.eq(DateMath.inMonth(TODAY, DateMath.fromParts(2026, 10, 1)), false)

	const leapDay = DateMath.fromParts(2028, 2, 29)
	expect.eq(DateMath.id(DateMath.setYearMonth(leapDay, 2026, 2)), "2026-02-28", "year jump clamps Feb 29")
	expect.eq(DateMath.id(DateMath.addMonths(DateMath.fromParts(2026, 1, 31), 1)), "2026-02-28")
	expect.eq(DateMath.id(DateMath.addMonths(DateMath.fromParts(2026, 12, 15), 2)), "2027-02-15")
	expect.eq(DateMath.clamp(TODAY - 5 * DAY, TODAY - DAY, TODAY + DAY), TODAY - DAY)
	expect.eq(DateMath.clamp(TODAY + 5 * DAY, TODAY - DAY, TODAY + DAY), TODAY + DAY)

	expect.eq(DateMath.columns(), { 1, 2, 3, 4, 5, 6, 7 })
	expect.eq(DateMath.columns(2), { 2, 3, 4, 5, 6, 7, 1 })
	const grid = DateMath.days(TODAY, 1)
	expect.eq(#grid, DateMath.GRID_CELLS)
	expect.eq(DateMath.id(grid[1]), "2026-08-30")

	const ordered = DateMath.order({ from = TODAY + 4 * DAY, to = TODAY })
	expect.eq(ordered, { from = TODAY, to = TODAY + 4 * DAY })
	expect.eq(DateMath.within(TODAY + 2 * DAY, ordered), true)
	expect.eq(DateMath.within(TODAY - DAY, ordered), false)
	expect.eq(DateMath.within(TODAY, { from = TODAY, to = nil }), false)

	const firstPick = DateMath.pick(nil, TODAY + 4 * DAY)
	expect.eq(firstPick, { from = TODAY + 4 * DAY, to = nil })
	expect.eq(DateMath.pick(firstPick, TODAY), { from = TODAY, to = TODAY + 4 * DAY })
	expect.eq(DateMath.pick(ordered, TODAY + 6 * DAY), { from = TODAY + 6 * DAY, to = nil })

	const range = { from = TODAY, to = TODAY + 4 * DAY }
	expect.eq(DateMath.stateOf("single", TODAY, TODAY), "single")
	expect.eq(DateMath.stateOf("single", TODAY + DAY, TODAY), "none")
	expect.eq(DateMath.stateOf("range", TODAY, { from = TODAY, to = TODAY }), "single")
	expect.eq(DateMath.stateOf("range", TODAY, { from = TODAY, to = nil }), "single")
	expect.eq(DateMath.stateOf("range", TODAY, range), "start")
	expect.eq(DateMath.stateOf("range", TODAY + 2 * DAY, range), "inside")
	expect.eq(DateMath.stateOf("range", TODAY + 4 * DAY, range), "end")
	expect.eq(DateMath.stateOf("range", TODAY + 6 * DAY, range), "none")
end)

test("date math · NaN, infinity, and empty inputs guard cleanly", function()
	expect.eq(DateMath.isLeapYear(0 / 0), false)
	expect.eq(DateMath.isLeapYear(math.huge), false)
	expect.eq(DateMath.daysIn(0 / 0, 2), 28)
	expect.eq(DateMath.daysIn(2026, 0 / 0), 31)
	expect.eq(DateMath.daysIn(2026, 13), 31)
	expect.eq(DateMath.weekdayOfFirst(0 / 0, 1), 5)
	expect.eq(DateMath.fromParts(0 / 0, 9, 17), 0)
	expect.eq(DateMath.parts(0 / 0).year, 1970)
	expect.eq(DateMath.parts(math.huge).month, 1)
	expect.eq(DateMath.id(0 / 0), "1970-01-01")
	expect.eq(DateMath.columns(0 / 0), { 1, 2, 3, 4, 5, 6, 7 })
	expect.eq(DateMath.clamp(0 / 0, TODAY, TODAY + DAY), TODAY)
	expect.eq(DateMath.clamp(TODAY, 0 / 0, TODAY + DAY), TODAY)
	expect.eq(DateMath.stateOf("range", TODAY, nil), "none")
	expect.eq(DateMath.stateOf("single", TODAY, nil), "none")
	expect.eq(DateMath.addMonths(TODAY, 0 / 0), TODAY)
	expect.eq(DateMath.addMonths(TODAY, math.huge), TODAY)
	expect.eq(DateMath.setYearMonth(TODAY, 0 / 0, 6), TODAY)
	expect.eq(DateMath.setYearMonth(TODAY, 2026, math.huge), TODAY)
end)
