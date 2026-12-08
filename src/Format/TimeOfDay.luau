--!strict
--[[
Time-of-day formatting and parsing in hours from `0` to `24` with fractional minutes, matching `Lighting.ClockTime`.

```luau
TimeOfDay.format(6.5, { hour12 = true }) --> "6:30 AM"
```

[Open Documentation](https://flux.kohl.gg/guide/packages/primitives)
]]

--[[
Options accepted by `TimeOfDay.format`.

[Open Documentation](https://flux.kohl.gg/api/TimeOfDay#options)
]]
export type Options = {
	-- Twelve-hour clock (`"6:30 AM"`) or 24-hour (`"06:30"`); defaults to `TimeOfDay.hour12()`.
	hour12: boolean?,
	-- Include seconds (`"6:30:15 AM"`).
	seconds: boolean?,
	-- Format `12:00` as `"Noon"` and `0:00` as `"Midnight"`.
	words: boolean?,
}

-- Locales whose people read the clock in twelve hours (the rest use 24).
const TWELVE: { [string]: boolean } = {
	["en-us"] = true,
	["en-ca"] = true,
	["en-au"] = true,
	["en-nz"] = true,
	["en-ph"] = true,
	["en-in"] = true,
}

const EMPTY_OPTIONS: Options = table.freeze({}) :: any
const LOCALE_CACHE_LIMIT = 64

local localizationService: any = nil
local localizationChecked = false
local localeSignalConnected = false
local cachedSystemHour12: boolean? = nil
const hour12ByLocale: { [string]: boolean } = {}
local hour12CacheCount = 0

const TimeOfDay = {}

const function getLocalizationService(): any
	return game:GetService("LocalizationService")
end

const function readRobloxLocaleId(service: any): string
	return service.RobloxLocaleId
end

const function computeHour12(id: string): boolean
	return TWELVE[string.lower(id)] == true
end

--[[
Wraps `hours` into the half-open day range `[0, 24)` (`0` for non-finite numbers).

[Open Documentation](https://flux.kohl.gg/api/TimeOfDay#wrap)
]]
function TimeOfDay.wrap(hours: number): number
	if not math.isfinite(hours) then
		return 0
	end
	const wrapped = hours % 24
	return if wrapped >= 24 then 0 else wrapped
end

--[[
Reports whether `locale` (or the player's `LocalizationService.RobloxLocaleId` when omitted) uses a 12-hour clock.
Returns `true` headlessly when no locale is given.

[Open Documentation](https://flux.kohl.gg/api/TimeOfDay#hour12)
]]
function TimeOfDay.hour12(locale: string?): boolean
	if locale ~= nil then
		const cached = hour12ByLocale[locale]
		if cached ~= nil then
			return cached
		end
		const result = computeHour12(locale)
		if hour12CacheCount < LOCALE_CACHE_LIMIT then
			hour12ByLocale[locale] = result
			hour12CacheCount += 1
		end
		return result
	end
	if game == nil then
		return true
	end
	if cachedSystemHour12 ~= nil then
		return cachedSystemHour12
	end
	if not localizationChecked then
		localizationChecked = true
		const okSvc, svc = pcall(getLocalizationService)
		if okSvc and svc ~= nil then
			localizationService = svc
			const okSig = pcall(function()
				svc:GetPropertyChangedSignal("RobloxLocaleId"):Connect(function()
					cachedSystemHour12 = nil
				end)
			end)
			localeSignalConnected = okSig
		end
	end
	if localizationService == nil then
		return true
	end
	const okId, found = pcall(readRobloxLocaleId, localizationService)
	const result = if okId and found ~= nil then computeHour12(found) else true
	if localeSignalConnected then
		cachedSystemHour12 = result
	end
	return result
end

--[[
Returns `(hour, minute, second)` rounded to the nearest second (when `seconds` is `true`) or minute and wrapped into
`[0, 24)`.

[Open Documentation](https://flux.kohl.gg/api/TimeOfDay#parts)
]]
function TimeOfDay.parts(hours: number, seconds: boolean?): (number, number, number)
	const unit = if seconds then 1 else 60
	const total = math.round(TimeOfDay.wrap(hours) * 3600 / unit) * unit % 86400
	return total // 3600, total % 3600 // 60, total % 60
end

--[[
Formats `hours` as a clock string (`"6:30 AM"`, `"06:30"`, or `"Noon"`/`"Midnight"` when `options.words` is enabled).

[Open Documentation](https://flux.kohl.gg/api/TimeOfDay#format)
]]
function TimeOfDay.format(hours: number, options: Options?): string
	const opts: Options = options or EMPTY_OPTIONS
	const twelve = if opts.hour12 ~= nil then opts.hour12 else TimeOfDay.hour12()
	const hour, minute, second = TimeOfDay.parts(hours, opts.seconds)
	if opts.words and minute == 0 and second == 0 and (hour == 0 or hour == 12) then
		return if hour == 12 then "Noon" else "Midnight"
	end
	const tail = if opts.seconds then string.format(":%02d", second) else ""
	if twelve then
		const shown = if hour % 12 == 0 then 12 else hour % 12
		return string.format("%d:%02d%s %s", shown, minute, tail, if hour < 12 then "AM" else "PM")
	end
	return string.format("%02d:%02d%s", hour, minute, tail)
end

--[[
Parses time-of-day text into fractional hours in `[0, 24)`, or returns `nil` when invalid.

[Open Documentation](https://flux.kohl.gg/api/TimeOfDay#parse)
]]
function TimeOfDay.parse(text: string): number?
	const lowered: string = string.lower(string.match(text, "^%s*(.-)%s*$") or "")
	if lowered == "noon" then
		return 12
	elseif lowered == "midnight" then
		return 0
	end
	local body: string = lowered
	local suffix: string? = nil
	const suffixStart, _, marker = string.find(lowered, "([ap])%.?m?%.?$")
	if suffixStart ~= nil and marker ~= nil then
		const prefix = string.sub(lowered, 1, suffixStart - 1)
		body = string.gsub(prefix, "%s+$", "")
		suffix = marker
	end
	if body == "" then
		return nil
	end
	local hour: number?, minute: number?, second: number? = nil, nil, 0
	if string.match(body, "^%d+%.%d*$") or string.match(body, "^%.%d+$") then
		const decimal = tonumber(body)
		if decimal == nil then
			return nil
		end
		hour, minute = math.floor(decimal), (decimal % 1) * 60
	elseif string.match(body, "^%d%d%d%d?$") then
		-- "630" and "1830": the last two digits are the minutes.
		const split = #body - 2
		hour, minute = tonumber(string.sub(body, 1, split)), tonumber(string.sub(body, split + 1))
	else
		local h, m, s = string.match(body, "^(%d%d?):(%d%d):(%d%d)$")
		if h == nil then
			h, m = string.match(body, "^(%d%d?):(%d%d)$")
		end
		if h == nil then
			h = string.match(body, "^(%d%d?)$")
		end
		if h == nil then
			return nil
		end
		hour, minute, second = tonumber(h), tonumber(m or "0"), tonumber(s or "0")
	end
	if hour == nil or minute == nil or second == nil or minute >= 60 or second >= 60 then
		return nil
	end
	local hours, minutes, seconds = hour :: number, minute :: number, second :: number
	if suffix ~= nil then
		if hours < 1 or hours > 12 then
			return nil
		end
		hours = hours % 12 + (if suffix == "p" then 12 else 0)
	elseif hours > 24 or (hours == 24 and (minutes > 0 or seconds > 0)) then
		return nil
	end
	return TimeOfDay.wrap(hours + minutes / 60 + seconds / 3600)
end

return table.freeze(TimeOfDay)
