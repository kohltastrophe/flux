--!strict
--[[
Times relative to now: `"just now"`, `"5 minutes ago"`, `"in 2 days"`, or the short `"5m"`. Times are Unix
seconds; `now` defaults to `Flux.Clock.wall()`.

```luau
Relative.format(Flux.Clock.wall() - 90) --> "1 minute ago"
Relative.format(Flux.Clock.wall() + 7200) --> "in 2 hours"
Relative.format(Flux.Clock.wall() - 90, { style = "short" }) --> "1m"
Relative.nextChange(Flux.Clock.wall() - 90) --> seconds until the text changes
```

[Open Documentation](https://flux.kohl.gg/guide/packages/primitives)
]]

const Flux = require("../Flux")

--[[
Output style for `Relative.format`: `"long"` (`"5 minutes ago"`) or `"short"` (`"5m"`).

[Open Documentation](https://flux.kohl.gg/api/Relative#style)
]]
export type Style = "long" | "short"

--[[
Options accepted by `Relative.format` and `Relative.nextChange`.

[Open Documentation](https://flux.kohl.gg/api/Relative#options)
]]
export type Options = {
	-- The current time in Unix seconds (`Flux.Clock.wall()`).
	now: number?,
	-- `"long"` (`"5 minutes ago"`) or `"short"` (`"5m"`).
	style: Style?,
	-- Threshold in seconds under which values format as `"just now"` / `"now"` (default: `45`).
	justNow: number?,
}

--- @ignore
type Step = { limit: number, seconds: number, name: string, short: string }

const MINUTE = 60
const HOUR = 60 * MINUTE
const DAY = 24 * HOUR
const WEEK = 7 * DAY
const MONTH = 30 * DAY
const YEAR = 365 * DAY
-- How close a time reads "just now" when `options.justNow` doesn't say.
const JUST_NOW = 45

-- Each unit is used until the next one reads at least 1.
const STEPS: { Step } = {
	{ limit = HOUR, seconds = MINUTE, name = "minute", short = "m" },
	{ limit = DAY, seconds = HOUR, name = "hour", short = "h" },
	{ limit = WEEK, seconds = DAY, name = "day", short = "d" },
	{ limit = MONTH, seconds = WEEK, name = "week", short = "w" },
	{ limit = YEAR, seconds = MONTH, name = "month", short = "mo" },
	{ limit = math.huge, seconds = YEAR, name = "year", short = "y" },
}

const Relative = {}

const function now(options: Options?): number
	return if options and options.now then options.now else Flux.Clock.wall()
end

--[[
Formats a Unix timestamp `time` relative to `options.now` (or `Flux.Clock.wall()`).

[Open Documentation](https://flux.kohl.gg/api/Relative#format)
]]
function Relative.format(time: number, options: Options?): string
	const delta = time - now(options)
	if math.isnan(delta) then
		return "NaN"
	elseif delta == math.huge then
		return "∞"
	elseif delta == -math.huge then
		return "-∞"
	end
	const distance = math.abs(delta)
	const short = options ~= nil and options.style == "short"
	if distance < (options and options.justNow or JUST_NOW) then
		return if short then "now" else "just now"
	end
	for _, step in STEPS do
		if distance < step.limit then
			const count = math.max(1, math.floor(distance / step.seconds))
			if short then
				return `{count}{step.short}`
			end
			const unit = if count == 1 then step.name else `{step.name}s`
			return if delta < 0 then `{count} {unit} ago` else `in {count} {unit}`
		end
	end
	return ""
end

--[[
Returns the seconds (at least `1`) until `Relative.format` produces a different string for `time`.

[Open Documentation](https://flux.kohl.gg/api/Relative#nextchange)
]]
function Relative.nextChange(time: number, options: Options?): number
	const current = now(options)
	const distance = math.abs(time - current)
	if not math.isfinite(distance) then
		return YEAR
	end
	const justNow = options and options.justNow or JUST_NOW
	if distance < justNow then
		return math.max(1, justNow - distance)
	end
	for _, step in STEPS do
		if distance < step.limit then
			const into = distance % step.seconds
			if time <= current then
				return math.max(1, math.min(step.seconds - into, step.limit - distance))
			end
			-- A future time counts down, and reads "just now" once it is close enough.
			return math.max(1, math.min(into + 1, distance - justNow + 1))
		end
	end
	return YEAR
end

return table.freeze(Relative)
