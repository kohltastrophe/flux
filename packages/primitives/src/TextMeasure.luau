--!strict
--!optimize 2
--[[
Cached text measurement via `TextService:GetTextBoundsAsync` with character-width estimation before the async result lands.

```luau
const width = TextMeasure.width("Ctrl+Shift+K", { font = Enum.Font.Gotham, size = 14 })
```

[Open Documentation](https://flux.kohl.gg/guide/packages/primitives)
]]

const Flux = require("./Flux")
const Internal = require("./Internal")
const LookupCache = require("./LookupCache")
const Testing = require("./Testing")

const Font = Flux.Compat.Font
const Vector2 = Flux.Compat.Vector2

--[[
Measurement options controlling font face, text size, wrap width, and rich-text parsing.

[Open Documentation](https://flux.kohl.gg/api/TextMeasure#options)
]]
export type Options = {
	-- Font face (or `Enum.Font`) to measure with; defaults to the engine's default `GetTextBoundsParams.Font`.
	read font: (Font | Enum.Font)?,
	-- Text size in pixels (clamped to 1..100 for `TextService`); defaults to `14`.
	read size: number?,
	-- Maximum line width before wrapping; measures as a single unwrapped line when omitted.
	read width: number?,
	-- Whether `text` contains Roblox rich-text markup tags.
	read rich: boolean?,
}

--[[
Per-item text and optional measurement options accepted by `TextMeasure.maxWidth`.

[Open Documentation](https://flux.kohl.gg/api/TextMeasure#entry)
]]
export type Entry = {
	-- Text string to measure.
	read text: string,
	-- Optional measurement options for this item, overriding the shared `options` passed to `TextMeasure.maxWidth`.
	read options: Options?,
}

const IS_ROBLOX = game ~= nil
const DEFAULT_SIZE = 14
-- A guess before the measurement lands: most faces sit near this share of the text size per character.
const GUESS_RATIO = 0.55
const RETRY_DELAYS = { 0.5, 1.5 }
const MAX_KEY_RETRIES = 2
const CAPACITY = 512
const MAX_PARAMS_POOL = 16
const EMPTY_OPTIONS: Options = table.freeze({} :: Options)
local warnedFallback = false

const TextMeasure = {}

const cache: LookupCache.Cache<string, Vector2> = LookupCache.new<<string, Vector2>>(CAPACITY)
const clearEpoch = Flux.withOwner(nil, function(): Flux.State<number>
	return Flux.signal(0)
end)
const paramsPool: { GetTextBoundsParams } = {}
local defaultFont: Font? = nil
local poolGeneration = 0
local measureOverride: ((text: string, options: Options?) -> Vector2?)? = nil
local paramsFactoryOverride: (() -> any)? = nil

const function spawnAsync(fn: (...any) -> ...any, ...: any)
	if (task :: any) ~= nil and (task :: any).spawn ~= nil then
		task.spawn(fn, ...)
	else
		fn(...)
	end
end

const function resolveFont(raw: (Font | Enum.Font)?): Font?
	if raw == nil then
		return nil
	end
	const rawAny: any = raw
	if rawAny.Family ~= nil then
		return raw :: Font
	end
	if Font ~= nil and type((Font :: any).fromEnum) == "function" then
		const ok, converted = pcall((Font :: any).fromEnum, raw)
		if ok and converted ~= nil then
			return converted
		end
	end
	return nil
end

const function normalizeSize(raw: number?): number
	if raw ~= nil and math.isfinite(raw) and raw > 0 then
		return math.clamp(math.round(raw), 1, 100)
	end
	return DEFAULT_SIZE
end

const function widthKeyOf(width: number?): any
	if width == nil or math.isnan(width) or width < 0 or width >= math.huge then
		return "inf"
	end
	return if width == 0 then 0 else width
end

const function fontFaceKey(raw: (Font | Enum.Font)?): string
	const font = resolveFont(raw)
	if font ~= nil then
		return `{font.Family}|{font.Weight.Name}|{font.Style.Name}`
	elseif raw ~= nil then
		const rawAny: any = raw
		return if type(rawAny.Name) == "string" then `enum:{rawAny.Name}` else tostring(raw)
	end
	return "default"
end

const function keyOf(text: string, options: Options?, textSize: any): string
	const opts: Options = options or EMPTY_OPTIONS
	-- TextService applies this preference itself. It belongs in the key, not in a second size multiplier.
	return `{textSize}|{fontFaceKey(opts.font)}|{normalizeSize(opts.size)}|{widthKeyOf(opts.width)}|{opts.rich == true}|{text}`
end

const ENTITIES: { [string]: string } = {
	["&amp;"] = "&",
	["&lt;"] = "<",
	["&gt;"] = ">",
	["&quot;"] = '"',
	["&apos;"] = "'",
	["&#39;"] = "'",
}

const function decodeEntities(text: string): string
	if string.find(text, "&", 1, true) == nil then
		return text
	end
	const decoded = string.gsub(text, "&[#%w]+;", function(entity: string): string
		return ENTITIES[string.lower(entity)] or entity
	end)
	return decoded
end

const function isBreakTag(inner: string): boolean
	const trimmed = string.match(string.lower(inner), "^%s*(.-)%s*$") or ""
	return trimmed == "br" or trimmed == "br/" or string.match(trimmed, "^br%s*/$") ~= nil
end

const function stripRichTags(text: string): string
	const firstLt = string.find(text, "<", 1, true)
	if firstLt == nil then
		return decodeEntities(text)
	end
	const out: { string } = {}
	local pos = 1
	local lt: number? = firstLt
	while lt ~= nil do
		const gt = string.find(text, ">", lt + 1, true)
		if gt == nil then
			table.insert(out, string.sub(text, pos))
			return decodeEntities(table.concat(out))
		end
		if lt > pos then
			table.insert(out, string.sub(text, pos, lt - 1))
		end
		if isBreakTag(string.sub(text, lt + 1, gt - 1)) then
			table.insert(out, "\n")
		end
		pos = gt + 1
		lt = string.find(text, "<", pos, true)
	end
	if pos <= #text then
		table.insert(out, string.sub(text, pos))
	end
	return decodeEntities(table.concat(out))
end

--[[
Extracts `TextMeasure.Options` (`font`, `size`, `rich`, and wrapped `width`) from an existing `TextLabel`, `TextButton`,
or `TextBox`, merging optional `overrides` on top.

[Open Documentation](https://flux.kohl.gg/api/TextMeasure#from)
]]
function TextMeasure.from(textObject: GuiObject, overrides: Options?): Options
	const okFace, fontFace = Internal.readProp(textObject, "FontFace")
	const okFont, enumFont = Internal.readProp(textObject, "Font")
	const okSize, textSize = Internal.readProp(textObject, "TextSize")
	const okRich, richText = Internal.readProp(textObject, "RichText")
	const okWrap, wrapped = Internal.readProp(textObject, "TextWrapped")
	const okAbs, absSize = Internal.readProp(textObject, "AbsoluteSize")
	local inferredWidth: number? = nil
	if okWrap and wrapped == true and okAbs and absSize ~= nil and absSize.X > 0 then
		inferredWidth = absSize.X
	end
	const baseFont: (Font | Enum.Font)? = if okFace and fontFace ~= nil
		then fontFace
		elseif okFont and enumFont ~= nil then enumFont
		else nil
	const base: Options = {
		font = baseFont,
		size = if okSize and type(textSize) == "number" then textSize else nil,
		width = inferredWidth,
		rich = if okRich and type(richText) == "boolean" then richText else nil,
	}
	if overrides == nil then
		return base
	end
	return {
		font = if overrides.font ~= nil then overrides.font else base.font,
		size = if overrides.size ~= nil then overrides.size else base.size,
		width = if overrides.width ~= nil then overrides.width else base.width,
		rich = if overrides.rich ~= nil then overrides.rich else base.rich,
	}
end

--[[
Estimates `text` bounds synchronously from UTF-8 character count and `options.size` (wrapping at `options.width`) before
engine measurement completes.

[Open Documentation](https://flux.kohl.gg/api/TextMeasure#guess)
]]
function TextMeasure.guess(text: string, options: Options?): Vector2
	if text == "" then
		return Vector2.zero
	end
	const opts: Options = options or EMPTY_OPTIONS
	const plain = if opts.rich == true then stripRichTags(text) else text
	if plain == "" then
		return Vector2.zero
	end
	const size = normalizeSize(opts.size)
	const limit = opts.width
	const hasLimit = limit ~= nil and limit > 0
	const firstNl = string.find(plain, "\n", 1, true)
	if firstNl == nil then
		const width = (utf8.len(plain) or #plain) * size * GUESS_RATIO
		if hasLimit and width > (limit :: number) then
			return Vector2.new(limit :: number, math.ceil(width / (limit :: number)) * size)
		end
		return Vector2.new(width, size)
	end
	const textLen = #plain
	local widest, lines = 0, 0
	local pos = 1
	local nl: number? = firstNl
	while true do
		const lineEnd = if nl ~= nil then nl - 1 else textLen
		local charCount = 0
		if lineEnd >= pos then
			const n = utf8.len(plain, pos, lineEnd)
			charCount = if n ~= nil then n else (lineEnd - pos + 1)
		end
		local width = charCount * size * GUESS_RATIO
		if hasLimit and width > (limit :: number) then
			lines += math.ceil(width / (limit :: number))
			width = limit :: number
		else
			lines += 1
		end
		if width > widest then
			widest = width
		end
		if nl == nil then
			break
		end
		pos = nl + 1
		nl = string.find(plain, "\n", pos, true)
	end
	return Vector2.new(widest, lines * size)
end

--[[
Returns the cached `Vector2` bounds for `text` and `options` if already measured, or `nil` on cache miss.

[Open Documentation](https://flux.kohl.gg/api/TextMeasure#peek)
]]
function TextMeasure.peek(text: string, options: Options?): Vector2?
	return cache.get(keyOf(text, options, Flux.Responsive.textSize:peek()))
end

const function createBoundsParams(): GetTextBoundsParams
	if paramsFactoryOverride ~= nil then
		return paramsFactoryOverride()
	end
	return Instance.new("GetTextBoundsParams")
end

const function readBoundsFont(params: GetTextBoundsParams): Font
	return params.Font
end

const function resetBoundsParams(params: GetTextBoundsParams)
	params.Text = ""
	if defaultFont ~= nil then
		params.Font = defaultFont
	end
end

const function acquireParams(): (GetTextBoundsParams?, any)
	const poolCount = #paramsPool
	if poolCount > 0 then
		const params = paramsPool[poolCount]
		paramsPool[poolCount] = nil
		return params, nil
	end
	const ok, created = pcall(createBoundsParams)
	const createdVal: any = created
	if not ok or createdVal == nil then
		return nil, created
	end
	const params = createdVal :: GetTextBoundsParams
	if defaultFont == nil then
		const okFont, font = pcall(readBoundsFont, params)
		if okFont then
			defaultFont = font
		end
	end
	return params, nil
end

const function releaseParams(params: GetTextBoundsParams, generation: number)
	if generation == poolGeneration and #paramsPool < MAX_PARAMS_POOL then
		if pcall(resetBoundsParams, params) then
			table.insert(paramsPool, params)
			return
		end
	end
	Internal.safeDestroy(params)
end

const function warnMeasureFallback(err: any)
	if IS_ROBLOX and not warnedFallback then
		warnedFallback = true
		warn(`[FluxPrimitives] TextService:GetTextBoundsAsync failed; falling back to TextMeasure.guess: {err}`)
	end
end

const function configureBoundsParams(params: GetTextBoundsParams, text: string, opts: Options): TextService
	params.Text = text
	params.Size = normalizeSize(opts.size)
	const rawWidth = opts.width
	params.Width = if rawWidth ~= nil and not math.isnan(rawWidth) and rawWidth >= 0 then rawWidth else math.huge
	params.RichText = opts.rich == true
	const resolvedFont = resolveFont(opts.font)
	if resolvedFont ~= nil then
		params.Font = resolvedFont
	elseif defaultFont ~= nil then
		params.Font = defaultFont
	end
	return game:GetService("TextService")
end

const function measureNow(text: string, options: Options?): Vector2?
	const opts: Options = options or EMPTY_OPTIONS
	const params, createErr = acquireParams()
	if params == nil then
		warnMeasureFallback(createErr)
		return nil
	end
	const generation = poolGeneration
	const okSetup, serviceOrErr = pcall(configureBoundsParams, params, text, opts)
	if not okSetup or serviceOrErr == nil then
		Internal.safeDestroy(params)
		warnMeasureFallback(serviceOrErr)
		return nil
	end
	const TextService = serviceOrErr :: TextService
	local attempt = 0
	while true do
		const ok, bounds = pcall(TextService.GetTextBoundsAsync, TextService, params)
		if ok then
			releaseParams(params, generation)
			return bounds
		end
		attempt += 1
		const waitSeconds = RETRY_DELAYS[attempt]
		if waitSeconds == nil then
			Internal.safeDestroy(params)
			warnMeasureFallback(bounds)
			return nil
		end
		-- real time: backs off from the engine's text service, which answers on its own clock.
		if (task :: any) ~= nil and (task :: any).wait ~= nil then
			task.wait(waitSeconds)
		else
			Flux.Clock.wait(waitSeconds)
		end
	end
end

const function normalizeOverrideOptions(options: Options?): Options?
	if options == nil or options.font == nil then
		return options
	end
	const resolved = resolveFont(options.font)
	if resolved == nil or (resolved :: unknown) == (options.font :: unknown) then
		return options
	end
	return {
		font = resolved,
		size = options.size,
		width = options.width,
		rich = options.rich,
	}
end

const function boundsForKey(
	text: string,
	options: Options?,
	key: string,
	onFallback: ((fallback: Vector2) -> ())?
): Vector2
	local currentKey = key
	const normalizedOpts = normalizeOverrideOptions(options)
	for _ = 0, MAX_KEY_RETRIES do
		const known = cache.get(currentKey)
		if known ~= nil then
			return known
		elseif (not IS_ROBLOX and measureOverride == nil and paramsFactoryOverride == nil) or text == "" then
			const guessed = TextMeasure.guess(text, options)
			cache.set(currentKey, guessed)
			return guessed
		end
		const result = cache.once(currentKey, function(): Vector2?
			const generation = poolGeneration
			const bounds = if measureOverride ~= nil
				then measureOverride(text, normalizedOpts)
				else measureNow(text, normalizedOpts)
			if bounds == nil then
				return nil
			end
			-- The engine preference changed while its yielding measurement ran. Never publish it under the old key.
			if keyOf(text, options, Flux.Responsive.textSize:peek()) ~= currentKey then
				return nil
			end
			if generation == poolGeneration then
				cache.set(currentKey, bounds)
			end
			return bounds
		end)
		if result ~= nil then
			return result
		end
		const nextKey = keyOf(text, options, Flux.Responsive.textSize:peek())
		if nextKey == currentKey then
			break
		end
		currentKey = nextKey
	end
	const guessed = TextMeasure.guess(text, options)
	if onFallback ~= nil then
		onFallback(guessed)
	end
	return guessed
end

--[[
Returns the measured `Vector2` size of `text` via `TextService:GetTextBoundsAsync` and caches the result.
Yields on the first cache miss for a key in Roblox; returns `TextMeasure.guess` headless or if `TextService` fails after retries.

[Open Documentation](https://flux.kohl.gg/api/TextMeasure#bounds)
]]
function TextMeasure.bounds(text: string, options: Options?): Vector2
	const key = keyOf(text, options, Flux.Responsive.textSize:peek())
	return boundsForKey(text, options, key)
end

--[[
Creates a reactive `Flux.Node<Vector2>` holding the size of `text`, re-measuring whenever `text`, `options`, or
`Flux.Responsive.textSize` changes. Starts with the cached size or `TextMeasure.guess`, and retains the prior measured
size during subsequent re-measurements to avoid layout flicker on changing text.

[Open Documentation](https://flux.kohl.gg/api/TextMeasure#node)
]]
function TextMeasure.node(text: Flux.Reactive<string>, options: Flux.Reactive<Options>?): Flux.Node<Vector2>
	const revision = Flux.withOwner(nil, function(): Flux.State<number>
		return Flux.signal(0)
	end)
	local last: Vector2? = nil
	local watchedKey: string? = nil
	local stopWatch: (() -> ())? = nil
	local destroyed = false
	local lastFallbackKey: string? = nil
	local lastFallbackBounds: Vector2? = nil
	local requestId = 0
	local seenEpoch = clearEpoch:peek()

	const function bump()
		if not destroyed then
			revision:update(function(n: number): number
				return n + 1
			end)
		end
	end

	const function stopWaiting()
		watchedKey = nil
		if stopWatch ~= nil then
			const stop = stopWatch
			stopWatch = nil
			stop()
		end
	end

	const node = Flux.computed(function(): Vector2
		revision:get()
		const epoch = clearEpoch:get()
		if epoch ~= seenEpoch then
			seenEpoch = epoch
			last = nil
			lastFallbackKey = nil
			lastFallbackBounds = nil
		end
		const value = Flux.read(text) or ""
		const opts = Flux.read(options)
		const key = keyOf(value, opts, Flux.Responsive.textSize:get())
		const known = cache.read(key)
		if known ~= nil then
			last = known
			lastFallbackKey = nil
			lastFallbackBounds = nil
			return known
		end
		if lastFallbackKey == key and lastFallbackBounds ~= nil then
			return lastFallbackBounds
		end
		if last ~= nil and (value == "" or last.X > 0 or last.Y > 0) then
			return last
		end
		return TextMeasure.guess(value, opts)
	end)

	const watcher = Flux.effect(function()
		if destroyed then
			return
		end
		clearEpoch:get()
		const value = Flux.read(text) or ""
		const opts = Flux.read(options)
		const key = keyOf(value, opts, Flux.Responsive.textSize:get())
		if watchedKey ~= key then
			stopWaiting()
			watchedKey = key
			stopWatch = Flux.withOwner(nil, function(): () -> ()
				return cache.watch(key, bump)
			end)
		end
		if cache.get(key) == nil then
			requestId += 1
			const myId = requestId
			spawnAsync(function()
				if destroyed or requestId ~= myId then
					return
				end
				boundsForKey(value, opts, key, function(fallback: Vector2)
					if not destroyed and requestId == myId and watchedKey == key then
						last = nil
						lastFallbackKey = key
						lastFallbackBounds = fallback
						bump()
					end
				end)
			end)
		end
	end)

	node:onDestroy(function()
		destroyed = true
		requestId += 1
		watcher:Destroy()
		stopWaiting()
		revision:Destroy()
	end)
	return node
end

--[[
Creates a reactive `Flux.Node<number>` tracking only the measured pixel width (`X`) of `text`; see `TextMeasure.node`.

[Open Documentation](https://flux.kohl.gg/api/TextMeasure#width)
]]
function TextMeasure.width(text: Flux.Reactive<string>, options: Flux.Reactive<Options>?): Flux.Node<number>
	const bounds = TextMeasure.node(text, options)
	const width = Flux.computed(function(): number
		return bounds:get().X
	end)
	width:onDestroy(function()
		bounds:Destroy()
	end)
	return width
end

const function mergeOptions(base: Options?, override: Options?): Options?
	if override == nil then
		return base
	end
	if base == nil then
		return override
	end
	return {
		font = if override.font ~= nil then override.font else base.font,
		size = if override.size ~= nil then override.size else base.size,
		width = if override.width ~= nil then override.width else base.width,
		rich = if override.rich ~= nil then override.rich else base.rich,
	}
end

--[[
Creates a reactive `Flux.Node<number>` tracking the widest measured pixel width (`X`) across `items` (returns `0` when
empty). Items may be strings (measured with the shared `options`) or `Entry` records with per-item `options`. Shares
one watcher and cache subscription set across the whole list instead of creating a node per item.

[Open Documentation](https://flux.kohl.gg/api/TextMeasure#maxwidth)
]]
function TextMeasure.maxWidth(
	items: Flux.Reactive<{ read [number]: string | Entry }>,
	options: Flux.Reactive<Options>?
): Flux.Node<number>
	const revision = Flux.signal(0)
	local destroyed = false
	local requestId = 0
	const watched: { [string]: () -> () } = {}

	const function bump()
		if not destroyed then
			revision:update(function(n: number): number
				return n + 1
			end)
		end
	end

	const function clearWatches()
		for k, stop in watched do
			watched[k] = nil
			stop()
		end
	end

	type ResolvedEntry = { text: string, key: string, options: Options? }
	const entriesNode = Flux.withOwner(nil, function(): Flux.Node<{ ResolvedEntry }>
		return Flux.computed(function(): { ResolvedEntry }
			const list = Flux.read(items) :: { any }?
			const sharedOpts: Options? = if options ~= nil then Flux.read(options) else nil
			const pref = Flux.Responsive.textSize:get()
			const out: { ResolvedEntry } = {}
			if list == nil then
				return out
			end
			const seen: { [string]: boolean } = {}
			for _, item in list do
				local text: string
				local itemOpts: Options?
				if type(item) == "string" then
					text = item
					itemOpts = sharedOpts
				else
					text = item.text
					itemOpts = mergeOptions(sharedOpts, item.options)
				end
				const key = keyOf(text, itemOpts, pref)
				if not seen[key] then
					seen[key] = true
					table.insert(out, { text = text, key = key, options = itemOpts })
				end
			end
			return out
		end)
	end)

	const node = Flux.computed(function(): number
		revision:get()
		clearEpoch:get()
		const entries = entriesNode:get()
		local widest = 0
		for _, entry in entries do
			const known = cache.get(entry.key)
			const w = if known ~= nil then known.X else TextMeasure.guess(entry.text, entry.options).X
			if w > widest then
				widest = w
			end
		end
		return widest
	end)

	const watcher = Flux.effect(function()
		if destroyed then
			return
		end
		clearEpoch:get()
		const entries = entriesNode:get()
		const nextKeys: { [string]: boolean } = {}
		const missing: { ResolvedEntry } = {}
		for _, entry in entries do
			nextKeys[entry.key] = true
			if watched[entry.key] == nil then
				watched[entry.key] = Flux.withOwner(nil, function(): () -> ()
					return cache.watch(entry.key, bump)
				end)
			end
			if cache.get(entry.key) == nil then
				table.insert(missing, entry)
			end
		end
		for key, stop in watched do
			if not nextKeys[key] then
				watched[key] = nil
				stop()
			end
		end
		if #missing > 0 then
			requestId += 1
			const myId = requestId
			for _, entry in missing do
				spawnAsync(function()
					if destroyed or requestId ~= myId then
						return
					end
					boundsForKey(entry.text, entry.options, entry.key)
				end)
			end
		end
	end)

	node:onDestroy(function()
		destroyed = true
		requestId += 1
		watcher:Destroy()
		entriesNode:Destroy()
		clearWatches()
		revision:Destroy()
	end)
	return node
end

--[[
Clears all cached text measurements and destroys pooled `GetTextBoundsParams` instances.

[Open Documentation](https://flux.kohl.gg/api/TextMeasure#clear)
]]
function TextMeasure.clear()
	warnedFallback = false
	poolGeneration += 1
	for i = #paramsPool, 1, -1 do
		Internal.safeDestroy(paramsPool[i])
		paramsPool[i] = nil
	end
	cache.clear()
	clearEpoch:update(function(n: number): number
		return n + 1
	end)
end

Testing.register("TextMeasure", {
	reset = function()
		measureOverride = nil
		paramsFactoryOverride = nil
		TextMeasure.clear()
	end,
	setMeasure = function(fn: ((text: string, options: Options?) -> Vector2?)?)
		measureOverride = fn
	end,
	setParamsFactory = function(fn: (() -> any)?)
		paramsFactoryOverride = fn
	end,
})

return table.freeze(TextMeasure)
