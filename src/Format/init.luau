--!strict
--[[
Text formatting shared across UI components: durations, numbers, relative times, times of day, and RichText
helpers. Plain functions that run headless. Every `parse` returns the value, or `nil` for text that does not parse.

```luau
FluxPrimitives.Format.Duration.parse("1d 2h") --> 93600
```

[Open Documentation](https://flux.kohl.gg/guide/packages/primitives)
]]

const Duration = require("@self/Duration")
const Number = require("@self/Number")
const Relative = require("@self/Relative")
const Rich = require("@self/Rich")
const TimeOfDay = require("@self/TimeOfDay")

--[[
Formatting options accepted by `Duration.compact` and `Duration.long`.

[Open Documentation](https://flux.kohl.gg/api/Format#durationformatoptions)
]]
export type DurationFormatOptions = Duration.FormatOptions
--[[
Named duration unit accepted by `Duration.parse` and `Duration.seconds`.

[Open Documentation](https://flux.kohl.gg/api/Format#durationunit)
]]
export type DurationUnit = Duration.Unit
--[[
Highlight formatting options accepted by `Rich.highlight`.

[Open Documentation](https://flux.kohl.gg/api/Format#highlightoptions)
]]
export type HighlightOptions = Rich.HighlightOptions
--[[
Relative time formatting options accepted by `Relative.format` and `Relative.nextChange`.

[Open Documentation](https://flux.kohl.gg/api/Format#relativeoptions)
]]
export type RelativeOptions = Relative.Options
--[[
Output style for `Relative.format`: `"long"` (`"5 minutes ago"`) or `"short"` (`"5m"`).

[Open Documentation](https://flux.kohl.gg/api/Format#relativestyle)
]]
export type RelativeStyle = Relative.Style
--[[
Clock formatting options accepted by `TimeOfDay.format`.

[Open Documentation](https://flux.kohl.gg/api/Format#timeofdayoptions)
]]
export type TimeOfDayOptions = TimeOfDay.Options

const Format = {
	--[[
	Duration parser and formatter (`parse`, `compact`, `long`, `clock`, `unit`, `seconds`, `SESSION`, `FOREVER`, `UNITS`).

	[Open Documentation](https://flux.kohl.gg/api/Format#duration)
	]]
	Duration = Duration,
	--[[
	Human-readable number formatters (`commas`, `abbreviate`, `ordinal`, `percent`, `decimal`).

	[Open Documentation](https://flux.kohl.gg/api/Format#number)
	]]
	Number = Number,
	--[[
	Relative timestamp formatting (`format`, `nextChange`).

	[Open Documentation](https://flux.kohl.gg/api/Format#relative)
	]]
	Relative = Relative,
	--[[
	RichText helpers (`escape`, `hex`, `highlight`).

	[Open Documentation](https://flux.kohl.gg/api/Format#rich)
	]]
	Rich = Rich,
	--[[
	Time-of-day clock helpers (`format`, `parse`, `hour12`, `parts`, `wrap`) in `ClockTime` hours (`[0, 24)`).

	[Open Documentation](https://flux.kohl.gg/api/Format#timeofday)
	]]
	TimeOfDay = TimeOfDay,
}

return table.freeze(Format)
