--!nonstrict
local Helpers
if game ~= nil then
	Helpers =
		require(game:GetService("ReplicatedStorage"):WaitForChild("FluxPrimitives.unit"):WaitForChild("Helpers")) :: any
else
	Helpers = require("./Helpers")
end

const FluxPrimitives = Helpers.FluxPrimitives
const Compat = Helpers.Compat

const test = Helpers.test
const expect = Helpers.expect

const Format = FluxPrimitives.Format
const Duration = Format.Duration
const Number = Format.Number
const Relative = Format.Relative
const Rich = Format.Rich
const TimeOfDay = Format.TimeOfDay

const Color3 = Compat.Color3
const HOUR = 3600
const DAY = 86400

const function parsed(text: string, unit: string?): any
	const result = Duration.parse(text, unit)
	return if result ~= nil then result else "invalid"
end

test("format · durations read in units, spaced or not", function()
	expect.eq(parsed("1d2h"), DAY + 2 * HOUR)
	expect.eq(parsed("1d 2h"), DAY + 2 * HOUR)
	expect.eq(parsed("1.5 hours"), 1.5 * HOUR)
	expect.eq(parsed("90m"), 90 * 60, "m is a minute")
	expect.eq(parsed("2mo"), 60 * DAY, "mo is a month of 30 days")
	expect.eq(parsed("1y"), 365.25 * DAY)
	expect.eq(parsed("3 wks"), 21 * DAY)
	expect.eq(parsed("2hrs 5mins 10secs"), 2 * HOUR + 5 * 60 + 10)
	expect.eq(parsed("250ms"), 0.25)
	expect.eq(parsed("45"), 45, "a bare number is seconds")
	expect.eq(parsed("45", "minute"), 45 * 60, "or the unit given")
	expect.eq(parsed("1"), 1, "a bare 1 is one second, not forever")
	expect.eq(parsed("0"), Duration.SESSION)
	expect.eq(parsed("-1"), Duration.FOREVER)
	expect.eq(parsed("-30"), Duration.FOREVER, "any negative number")
	expect.eq(parsed(" Forever "), Duration.FOREVER)
	expect.eq(parsed("permanent"), Duration.FOREVER)
	expect.eq(parsed("session"), Duration.SESSION)
	expect.eq(parsed(""), "invalid")
	expect.eq(parsed("soon"), "invalid")
	expect.eq(parsed("5 fortnights"), "invalid")
	expect.eq(Duration.unit("m"), 60)
	expect.eq(Duration.unit("min"), 60)
	expect.eq(Duration.unit("mo"), 30 * DAY)
	expect.eq(Duration.unit("ms"), 0.001)
	expect.eq(Duration.unit("Days"), DAY)
	expect.eq(Duration.unit("x"), nil)
	expect.eq(Duration.seconds("week"), 7 * DAY)
end)

test("format · durations written compactly read back, and in words", function()
	expect.eq(Duration.compact(DAY + 2 * HOUR), "1d 2h")
	expect.eq(Duration.compact(45), "45s")
	expect.eq(Duration.compact(90 * 60), "1h 30m")
	expect.eq(Duration.compact(400 * DAY), "1y 1mo 4d 18h", "a year is 365.25 days")
	expect.eq(Duration.compact(DAY + 2 * HOUR + 5, { units = 2 }), "1d 2h")
	expect.eq(Duration.compact(0.4), "0s")
	expect.eq(Duration.compact(-0.2), "0s")
	expect.eq(Duration.compact(0), "0s")
	expect.eq(Duration.compact(-1), "-1s")
	expect.eq(Duration.compact(-65), "-1m 5s")
	expect.eq(Duration.compact(math.huge), "∞")
	expect.eq(Duration.compact(-math.huge), "-∞")
	expect.eq(Duration.compact(-1, { forever = "Forever" }), "Forever")
	expect.eq(Duration.compact(-1, { negative = "Ago" }), "Ago")
	expect.eq(Duration.compact(0, { session = "Session" }), "Session")
	expect.eq(Duration.compact(0, { zero = "Now" }), "Now")
	for _, seconds in { 1, 59, 61, 3599, HOUR, DAY + 1, 8 * DAY, 45 * DAY, 400 * DAY, 3 * 365.25 * DAY + 7 } do
		expect.eq(parsed(Duration.compact(seconds)), seconds, `{seconds} reads back`)
	end
	expect.eq(Duration.long(DAY + 2 * HOUR), "1 day, 2 hours")
	expect.eq(Duration.long(61), "1 minute, 1 second")
	expect.eq(Duration.long(0.2), "0 seconds")
	expect.eq(Duration.long(-0.2), "0 seconds")
	expect.eq(Duration.long(0), "0 seconds")
	expect.eq(Duration.long(-1), "-1 second")
	expect.eq(Duration.long(-65), "-1 minute, 5 seconds")
	expect.eq(Duration.long(math.huge), "∞")
	expect.eq(Duration.long(-math.huge), "-∞")
	expect.eq(Duration.long(0, { session = "Session" }), "Session")
	expect.eq(Duration.long(-1, { forever = "Forever" }), "Forever")
	expect.eq(Duration.long(math.huge, { forever = "Forever" }), "Forever")
	expect.eq(Duration.long(DAY + 2 * HOUR + 3, { units = 1 }), "1 day")
	expect.eq(Duration.clock(3), "0:03")
	expect.eq(Duration.clock(123), "2:03")
	expect.eq(Duration.clock(9 * 86400 + 3), "9d 0:00:03", "a day or more counts days")
	expect.eq(Duration.clock(86399), "23:59:59")
	expect.eq(Duration.clock(123, true), "02:03")
	expect.eq(Duration.clock(3723), "1:02:03")
	expect.eq(Duration.clock(-5), "0:00")
end)

test("format · numbers with separators and short forms", function()
	expect.eq(Number.decimal(2.5, 2), "2.5")
	expect.eq(Number.decimal(3, 2), "3")
	expect.eq(Number.commas(0 / 0), "NaN")
	expect.eq(Number.commas(math.huge), "∞")
	expect.eq(Number.commas(-math.huge), "-∞")
	expect.eq(Number.abbreviate(0 / 0), "NaN")
	expect.eq(Number.abbreviate(-math.huge), "-∞")
	expect.eq(Number.commas(0), "0")
	expect.eq(Number.commas(999), "999")
	expect.eq(Number.commas(1000), "1,000")
	expect.eq(Number.commas(123456), "123,456")
	expect.eq(Number.commas(1234567), "1,234,567")
	expect.eq(Number.commas(-1234567.891, 2), "-1,234,567.89")
	expect.eq(Number.commas(1234.5, 2), "1,234.5", "trailing zeros trimmed")
	expect.eq(Number.commas(1234.4), "1,234")
	expect.eq(Number.commas(-0.2), "0", "no negative zero")
	expect.eq(Number.commas(1234567, 0, " "), "1 234 567")
	expect.eq(Number.commas(1234567, 0, "\u{202F}"), "1\u{202F}234\u{202F}567", "a separator of several bytes")
	expect.eq(Number.abbreviate(0), "0")
	expect.eq(Number.abbreviate(999), "999")
	expect.eq(Number.abbreviate(12.34), "12.3")
	expect.eq(Number.abbreviate(-12.34), "-12.3")
	expect.eq(Number.abbreviate(-0.04), "0", "no negative zero")
	expect.eq(Number.abbreviate(1000), "1K")
	expect.eq(Number.abbreviate(1234), "1.2K")
	expect.eq(Number.abbreviate(15300, 2), "15.3K")
	expect.eq(Number.abbreviate(999960), "1M", "rounding up moves to the next unit")
	expect.eq(Number.abbreviate(999.96), "1K")
	expect.eq(Number.abbreviate(1234567), "1.2M")
	expect.eq(Number.abbreviate(-2500000000), "-2.5B")
	expect.eq(Number.abbreviate(7.1e12), "7.1T")
	expect.eq(Number.abbreviate(1e30), "1000000000000Qi")
	expect.eq(Number.abbreviate(math.huge), "∞")
	expect.eq(Number.ordinal(1), "1st")
	expect.eq(Number.ordinal(2), "2nd")
	expect.eq(Number.ordinal(3), "3rd")
	expect.eq(Number.ordinal(4), "4th")
	expect.eq(Number.ordinal(11), "11th")
	expect.eq(Number.ordinal(12), "12th")
	expect.eq(Number.ordinal(13), "13th")
	expect.eq(Number.ordinal(22), "22nd")
	expect.eq(Number.ordinal(101), "101st")
	expect.eq(Number.ordinal(111), "111th")
	expect.eq(Number.percent(0.256), "26%")
	expect.eq(Number.percent(0.256, 1), "25.6%")
	expect.eq(Number.percent(1), "100%")
end)

test("format · relative times, and when their text next changes", function()
	const now = 1_000_000
	const function rel(offset: number, style: string?)
		return Relative.format(now + offset, { now = now, style = style })
	end
	expect.eq(rel(0), "just now")
	expect.eq(rel(-44), "just now")
	expect.eq(rel(-44, "short"), "now")
	expect.eq(rel(-50), "1 minute ago")
	expect.eq(rel(-150), "2 minutes ago")
	expect.eq(rel(-150, "short"), "2m")
	expect.eq(rel(-HOUR), "1 hour ago")
	expect.eq(rel(7200), "in 2 hours")
	expect.eq(rel(-3 * DAY), "3 days ago")
	expect.eq(rel(-8 * DAY), "1 week ago")
	expect.eq(rel(-40 * DAY), "1 month ago")
	expect.eq(rel(-400 * DAY), "1 year ago")
	expect.eq(rel(-400 * DAY, "short"), "1y")
	const function nextChange(offset: number)
		return Relative.nextChange(now + offset, { now = now })
	end
	expect.eq(nextChange(-10), 35, "just now lasts 45 seconds")
	expect.eq(nextChange(-150), 30, "the next whole minute")
	expect.eq(nextChange(-(HOUR - 5)), 5, "the switch to hours")
	expect.eq(nextChange(150), 31, "a future time counts down")
	expect.eq(nextChange(50), 6, "and becomes just now")
	-- Stepping by nextChange never skips a change of text.
	local offset = -30
	for _ = 1, 40 do
		const before = rel(offset)
		const wait = nextChange(offset)
		expect.eq(rel(offset + -(wait - 1)) == before or wait == 1, true, `no change inside the wait at {offset}`)
		offset -= wait
	end
end)

test("format · time of day wraps, formats, detects 12h locales, and parses inputs", function()
	expect.eq(TimeOfDay.wrap(-1), 23)
	expect.eq(TimeOfDay.wrap(25.5), 1.5)
	expect.eq(TimeOfDay.wrap(0 / 0), 0)
	expect.eq(TimeOfDay.wrap(math.huge), 0)
	expect.eq(TimeOfDay.hour12(), true)
	expect.eq(TimeOfDay.hour12("en-US"), true)
	expect.eq(TimeOfDay.hour12("en-US"), true)
	expect.eq(TimeOfDay.hour12("fr-FR"), false)
	expect.eq(TimeOfDay.hour12("fr-FR"), false)
	expect.eq({ TimeOfDay.parts(6.5) }, { 6, 30, 0 })
	expect.eq({ TimeOfDay.parts(6.5041667, true) }, { 6, 30, 15 })
	expect.eq(TimeOfDay.format(6.5, { hour12 = true }), "6:30 AM")
	expect.eq(TimeOfDay.format(18.5, { hour12 = false }), "18:30")
	expect.eq(TimeOfDay.format(14.5041667, { hour12 = true, seconds = true }), "2:30:15 PM")
	expect.eq(TimeOfDay.format(12, { words = true }), "Noon")
	expect.eq(TimeOfDay.format(0, { words = true }), "Midnight")

	expect.eq(TimeOfDay.parse("12.5 pm"), 12.5)
	expect.eq(TimeOfDay.parse("6.25am"), 6.25)
	expect.eq(TimeOfDay.parse("13.5 pm"), nil)
	expect.eq(TimeOfDay.parse("0.5 am"), nil)
	expect.eq(TimeOfDay.parse("630"), 6.5)
	expect.eq(TimeOfDay.parse("1830"), 18.5)
	expect.eq(TimeOfDay.parse("14:30:15"), 14 + 30 / 60 + 15 / 3600)
	expect.eq(TimeOfDay.parse("24:00"), 0)
	expect.eq(TimeOfDay.parse("24:01"), nil)
	expect.eq(TimeOfDay.parse(""), nil)
	expect.eq(TimeOfDay.parse("."), nil)
	expect.eq(TimeOfDay.parse("12:60"), nil)
	expect.eq(TimeOfDay.parse("abc"), nil)
end)

test("format · rich text escapes and marks search matches", function()
	expect.eq(Rich.escape([[<b>"Tom" & 'Jerry'</b>]]), "&lt;b&gt;&quot;Tom&quot; &amp; &apos;Jerry&apos;&lt;/b&gt;")
	expect.eq(Rich.highlight("Kohl's Admin", ""), "Kohl&apos;s Admin")
	expect.eq(Rich.highlight("Kohl's Admin", "AD"), "Kohl&apos;s <b>Ad</b>min")
	expect.eq(Rich.highlight("banana", "an"), "b<b>an</b><b>an</b>a")
	expect.eq(Rich.highlight("banana", "an", { all = false }), "b<b>an</b>ana")
	expect.eq(
		Rich.highlight("a<b", "<", { color = Color3.new(1, 0.5, 0), bold = false }),
		'a<font color="#FF8000">&lt;</font>b'
	)
	expect.eq(Rich.highlight("x%y", "%"), "x<b>%</b>y", "the query is plain text")
	expect.eq(Rich.hex(Color3.fromRGB(18, 52, 86)), "#123456")
	expect.eq(Rich.hex(Color3.new(0 / 0, math.huge, -math.huge)), "#00FF00")
end)

test("format · edge cases across Duration, Number, Relative, and TimeOfDay", function()
	expect.eq(Duration.unit(""), nil)
	expect.eq(Duration.parse("inf"), nil)
	expect.eq(Duration.parse("nan"), nil)
	expect.eq(Duration.parse("-0"), 0)
	expect.eq(Duration.compact(0 / 0), "0s")
	expect.eq(Duration.compact(-0.2, { zero = "Now" }), "Now")
	expect.eq(Duration.compact(0.2, { zero = "Now" }), "Now")
	expect.eq(Duration.clock(0 / 0), "0:00")
	expect.eq(Duration.clock(math.huge), "0:00")
	expect.eq(Duration.clock(-math.huge), "0:00")

	expect.eq(Number.decimal(0 / 0), "NaN")
	expect.eq(Number.decimal(math.huge), "∞")
	expect.eq(Number.decimal(-math.huge), "-∞")
	expect.eq(Number.commas(0 / 0), "NaN")
	expect.eq(Number.commas(1234567, 0 / 0, "·"), "1·234·567")
	expect.eq(Number.commas(1234.5, 2, "%"), "1%234.5")
	expect.eq(Number.abbreviate(-math.huge), "-∞")
	expect.eq(Number.ordinal(0 / 0), "NaN")
	expect.eq(Number.percent(math.huge), "∞")
	expect.eq(Number.decimal(1.4, -5), "1")
	expect.eq(type(Number.decimal(1.5, 999)), "string")
	expect.eq(Number.decimal(1e300, 999):sub(1, 1), "1")

	expect.eq(Relative.format(0 / 0, { now = 100 }), "NaN")
	expect.eq(Relative.format(math.huge, { now = 100 }), "∞")
	expect.eq(Relative.format(-math.huge, { now = 100 }), "-∞")
	expect.eq(Relative.nextChange(0 / 0, { now = 100 }), 365 * DAY)
	expect.eq(Relative.nextChange(math.huge, { now = 100 }), 365 * DAY)

	expect.eq(TimeOfDay.parse("Noon"), 12)
	expect.eq(TimeOfDay.parse("Midnight"), 0)
	expect.eq(TimeOfDay.parse("noon"), 12)
	expect.eq(TimeOfDay.parse("."), nil)
	expect.eq(TimeOfDay.parse("9:30 pm"), 21.5)
	expect.eq(
		TimeOfDay.parse("1" .. string.rep(" ", 4000) .. "x"),
		nil,
		"long whitespace input stays linear (no ReDoS)"
	)
end)
