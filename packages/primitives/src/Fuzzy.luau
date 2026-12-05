--!strict
--!optimize 2
--[[
Search ranking for search fields, command bars, and "did you mean" suggestions: ranks items across `exact`, `prefix`,
`contains`, and bounded-edit-distance `similar` tiers, ignoring case and supporting aliases and highlight spans.

```luau
Fuzzy.rank("ba", { "kick", "unban", "ban", "bans" })
```

[Open Documentation](https://flux.kohl.gg/guide/packages/primitives)
]]

--[[
Match quality tier ordered from strongest (`"exact"`) to fallback (`"all"` for empty queries).

[Open Documentation](https://flux.kohl.gg/api/Fuzzy#tier)
]]
export type Tier = "exact" | "prefix" | "contains" | "similar" | "all"

--[[
Ranked match record returned by `Fuzzy.rank` and `Fuzzy.best`.

[Open Documentation](https://flux.kohl.gg/api/Fuzzy#match)
]]
export type Match<T> = {
	item: T,
	-- The name or alias that matched.
	text: string,
	tier: Tier,
	-- 1-based inclusive span of `query` within `text`, or `nil` for similar matches and empty queries.
	start: number?,
	finish: number?,
	-- Edit distance for `"similar"` matches.
	distance: number?,
	-- 1-based position of `item` in the input array.
	index: number,
}

--[[
Configuration options accepted by `Fuzzy.rank`, `Fuzzy.filter`, and `Fuzzy.best`.

[Open Documentation](https://flux.kohl.gg/api/Fuzzy#options)
]]
export type Options<T> = {
	-- Extracts one string or a list of aliases for each item.
	text: ((item: T) -> string | { string })?,
	-- Maximum number of `"similar"` fallback items to include (default: `1`; `0` disables fuzzy fallback).
	similar: number?,
	maxDistance: number?,
	-- Compare full strings only when `false` instead of checking query-length prefixes.
	prefixDistance: boolean?,
	-- Maximum number of matches to return.
	limit: number?,
	-- Tie-breaking order within a tier: `"best"` (default) or `"input"`.
	order: ("best" | "input")?,
}

const RANKS: { [Tier]: number } = { exact = 1, prefix = 2, contains = 3, similar = 4, all = 5 }
const DEFAULT_KEYS = { "name", "Name", "label", "text" }

const scratchRow: { number } = {}
const scratchLong: { number } = {}
const scratchShort: { number } = {}
const peqScratch: { number } = table.create(256, 0)
const queryBytesScratch: { number } = {}
local peqBusy = false

const Fuzzy = {}

@native
const function defaultText(item: any): string
	if type(item) == "string" then
		return item
	end
	const kind = typeof(item)
	if kind == "Instance" or kind == "EnumItem" then
		return item.Name
	elseif type(item) == "table" then
		for i = 1, 4 do
			const value = item[DEFAULT_KEYS[i]]
			if type(value) == "string" then
				return value
			end
		end
	end
	return tostring(item)
end

@native
const function codepointsInto(text: string, out: { number }): number
	local count = 0
	for _, code in utf8.codes(text) do
		count += 1
		out[count] = code
	end
	return count
end

@native
const function codepointLength(text: string): (number, boolean)
	const count = utf8.len(text)
	if count ~= nil then
		return count, true
	end
	return #text, false
end

@native
const function codepointPrefix(text: string, count: number, isUtf8: boolean): string
	if count <= 0 then
		return ""
	elseif not isUtf8 then
		return string.sub(text, 1, count)
	end
	const nextByte = utf8.offset(text, count + 1)
	return if nextByte ~= nil then string.sub(text, 1, nextByte - 1) else text
end

@native
const function myersDistanceAscii(
	peq: { number },
	text: string,
	n: number,
	m: number,
	highBit: number,
	limit: number,
	prefixDistance: boolean
): number
	-- Fast lower-bound reject on leading ASCII bytes: if bytes 1..i are all < 128, they are exact
	-- Unicode codepoints; if > limit of them are absent from ASCII lowerQuery, both prefix and
	-- full-string edit distance must exceed limit regardless of any trailing UTF-8 bytes.
	const checkLen = if n < m then n else m
	local misses = 0
	for i = 1, checkLen do
		const b = string.byte(text, i)
		if b >= 128 then
			return -1
		end
		if peq[b] == 0 then
			misses += 1
			if misses > limit then
				return limit + 1
			end
		end
	end
	if n > checkLen then
		for i = checkLen + 1, n do
			if string.byte(text, i) >= 128 then
				return -1
			end
		end
	end
	if n < m then
		if m - n > limit then
			return limit + 1
		end
	elseif not prefixDistance and n - m > limit then
		return limit + 1
	end

	const scanLen = if n <= m then n elseif n - m <= limit then n else m
	local pv = 0xFFFFFFFF
	local mv = 0
	local score = m
	local prefixScore = limit + 1
	for i = 1, scanLen do
		const eq = peq[string.byte(text, i)]
		const xv = bit32.bor(eq, mv)
		const xh = bit32.bor(bit32.bxor(bit32.band(eq, pv) + pv, pv), eq)
		local ph = bit32.bor(mv, bit32.bnot(bit32.bor(xh, pv)))
		local mh = bit32.band(pv, xh)
		if bit32.btest(ph, highBit) then
			score += 1
		elseif bit32.btest(mh, highBit) then
			score -= 1
		end
		ph = bit32.bor(bit32.lshift(ph, 1), 1)
		mh = bit32.lshift(mh, 1)
		pv = bit32.bor(mh, bit32.bnot(bit32.bor(xv, ph)))
		mv = bit32.band(ph, xv)
		if prefixDistance and i == m then
			prefixScore = score
		end
	end
	if prefixDistance and n > m then
		if scanLen == m then
			return prefixScore
		end
		return if prefixScore < score then prefixScore else score
	end
	return score
end

--[[
Computes the case-sensitive Levenshtein edit distance between `a` and `b` (over Unicode codepoints for valid UTF-8,
falling back to bytes otherwise). With `max`, stops early and returns `max + 1` once exceeded.

[Open Documentation](https://flux.kohl.gg/api/Fuzzy#distance)
]]
@native
function Fuzzy.distance(a: string, b: string, max: number?): number
	const limit = if max == nil then math.huge elseif math.isnan(max) then 0 else max
	const aCount, aUtf8 = codepointLength(a)
	const bCount, bUtf8 = codepointLength(b)
	local longStr, shortStr = a, b
	local longLength, shortLength = aCount, bCount
	local longAscii = aUtf8 and aCount == #a
	local shortAscii = bUtf8 and bCount == #b
	if longLength < shortLength then
		longStr, shortStr = shortStr, longStr
		longLength, shortLength = shortLength, longLength
		longAscii, shortAscii = shortAscii, longAscii
	end
	if longLength - shortLength > limit then
		return limit + 1
	elseif shortLength == 0 then
		return longLength
	end

	const useBytes = not (aUtf8 and bUtf8) or (longAscii and shortAscii)
	if not useBytes then
		longLength = codepointsInto(longStr, scratchLong)
		shortLength = codepointsInto(shortStr, scratchShort)
	end

	const row = scratchRow
	const band = if limit < shortLength then limit else shortLength
	for column = 0, shortLength do
		row[column + 1] = column
	end
	for line = 1, longLength do
		const colStart = if line - band > 1 then line - band else 1
		const colEnd = if line + band < shortLength then line + band else shortLength
		local diagonal = if colStart == 1 then row[1] else row[colStart]
		if colStart == 1 then
			row[1] = line
		else
			row[colStart] = limit + 1
		end
		local lowest = if colStart == 1 then line else limit + 1
		const target = if useBytes then string.byte(longStr, line) else scratchLong[line]
		for column = colStart, colEnd do
			const above = if column == colEnd and line > 1 and colEnd < shortLength then limit + 1 else row[column + 1]
			const other = if useBytes then string.byte(shortStr, column) else scratchShort[column]
			const cost = if other == target then 0 else 1
			const left = row[column] + 1
			const up = above + 1
			const diag = diagonal + cost
			local value = if up < left then up else left
			if diag < value then
				value = diag
			end
			row[column + 1] = value
			diagonal = above
			if value < lowest then
				lowest = value
			end
		end
		if lowest > limit then
			return limit + 1
		end
	end
	return row[shortLength + 1]
end

@native
const function matchPrelowered(lowerQuery: string, text: string, lowerText: string): (Tier?, number?, number?)
	if lowerQuery == "" then
		return "all", nil, nil
	end
	if lowerText == lowerQuery then
		return "exact", 1, #text
	end
	const start, finish = string.find(lowerText, lowerQuery, 1, true)
	if start == nil then
		return nil, nil, nil
	end
	return if start == 1 then "prefix" else "contains", start, finish
end

--[[
Matches `query` against `text` case-insensitively and returns `(tier, start, finish)` for `"exact"`, `"prefix"`,
`"contains"`, or `"all"` (empty query), or `nil` when `query` does not appear in `text`.

[Open Documentation](https://flux.kohl.gg/api/Fuzzy#match-1)
]]
function Fuzzy.match(query: string, text: string): (Tier?, number?, number?)
	if query == "" then
		return "all", nil, nil
	end
	return matchPrelowered(string.lower(query), text, string.lower(text))
end

-- Whether match `a` goes before match `b`.
@native
const function before<T>(a: Match<T>, b: Match<T>, best: boolean): boolean
	if a.tier ~= b.tier then
		return RANKS[a.tier] < RANKS[b.tier]
	elseif a.tier == "all" then
		return a.index < b.index
	end
	if a.distance ~= b.distance and a.distance ~= nil and b.distance ~= nil then
		return a.distance < b.distance
	end
	if best then
		const aStart, bStart = a.start or 0, b.start or 0
		if aStart ~= bStart then
			return aStart < bStart
		end
		if #a.text ~= #b.text then
			return #a.text < #b.text
		end
	end
	return a.index < b.index
end

@native
const function beforeBest(a: Match<any>, b: Match<any>): boolean
	if a.tier ~= b.tier then
		return RANKS[a.tier] < RANKS[b.tier]
	elseif a.tier == "all" then
		return a.index < b.index
	end
	const ad, bd = a.distance, b.distance
	if ad ~= bd and ad ~= nil and bd ~= nil then
		return ad < bd
	end
	const aStart, bStart = a.start or 0, b.start or 0
	if aStart ~= bStart then
		return aStart < bStart
	end
	if #a.text ~= #b.text then
		return #a.text < #b.text
	end
	return a.index < b.index
end

@native
const function beforeInput(a: Match<any>, b: Match<any>): boolean
	if a.tier ~= b.tier then
		return RANKS[a.tier] < RANKS[b.tier]
	elseif a.tier == "all" then
		return a.index < b.index
	end
	const ad, bd = a.distance, b.distance
	if ad ~= bd and ad ~= nil and bd ~= nil then
		return ad < bd
	end
	return a.index < b.index
end

@native
const function defaultMaxDistance(queryLen: number): number
	return if queryLen <= 2 then 0 elseif queryLen <= 4 then 1 elseif queryLen <= 8 then 2 else 3
end

@native
const function computeDistance(
	lowerName: string,
	lowerQuery: string,
	queryLen: number,
	maxDistance: number,
	prefixDistance: boolean,
	peq: { number }?,
	highBit: number
): number
	if peq ~= nil then
		const fast = myersDistanceAscii(peq, lowerName, #lowerName, queryLen, highBit, maxDistance, prefixDistance)
		if fast >= 0 then
			return fast
		end
	end
	local distance = Fuzzy.distance(lowerName, lowerQuery, maxDistance)
	if prefixDistance then
		const nameLen, isUtf8 = codepointLength(lowerName)
		if nameLen > queryLen then
			const prefix = codepointPrefix(lowerName, queryLen, isUtf8)
			const prefDist = Fuzzy.distance(prefix, lowerQuery, maxDistance)
			if prefDist < distance then
				distance = prefDist
			end
		end
	end
	return distance
end

@native
const function insertCloseCandidate<T>(
	close: { Match<T> },
	similar: number,
	best: boolean,
	item: T,
	text: string,
	dist: number,
	index: number
): number
	const count = #close
	if count >= similar then
		const worst = close[similar]
		const worstDist = worst.distance :: number
		if dist > worstDist then
			return if best then worstDist else worstDist - 1
		elseif dist == worstDist then
			if not best then
				return worstDist - 1
			end
			const tLen = #text
			const wLen = #worst.text
			if tLen > wLen or (tLen == wLen and index >= worst.index) then
				return worstDist
			end
		end
	end
	const entry: Match<T> = {
		item = item,
		text = text,
		tier = "similar",
		distance = dist,
		index = index,
	}
	local pos = if count < similar then count + 1 else similar
	while pos > 1 do
		const prev = close[pos - 1]
		const prevDist = prev.distance :: number
		local goesBefore = false
		if dist ~= prevDist then
			goesBefore = dist < prevDist
		elseif best then
			const tLen, pLen = #text, #prev.text
			if tLen ~= pLen then
				goesBefore = tLen < pLen
			else
				goesBefore = index < prev.index
			end
		else
			goesBefore = index < prev.index
		end
		if goesBefore then
			close[pos] = prev
			pos -= 1
		else
			break
		end
	end
	close[pos] = entry
	if #close >= similar then
		const tailDist = close[similar].distance :: number
		return if best then tailDist else tailDist - 1
	end
	return math.huge
end

@native
const function acquireMyersPeq(lowerQuery: string, queryLen: number): ({ number }, boolean)
	local peq: { number }
	local borrowed: boolean
	if not peqBusy then
		peqBusy = true
		peq = peqScratch
		borrowed = true
		for i = 1, queryLen do
			const b = string.byte(lowerQuery, i)
			queryBytesScratch[i] = b
			peq[b] = bit32.bor(peq[b], bit32.lshift(1, i - 1))
		end
	else
		peq = table.create(256, 0)
		borrowed = false
		for i = 1, queryLen do
			const b = string.byte(lowerQuery, i)
			peq[b] = bit32.bor(peq[b], bit32.lshift(1, i - 1))
		end
	end
	return peq, borrowed
end

@native
const function releaseMyersPeq(queryLen: number, borrowed: boolean)
	if borrowed then
		for i = 1, queryLen do
			peqScratch[queryBytesScratch[i]] = 0
		end
		peqBusy = false
	end
end

@native
const function prepareSearch<T>(
	query: string,
	options: Options<T>?
): (
	boolean,
	number?,
	boolean,
	string,
	((T) -> string | { string })?,
	number,
	number,
	number,
	boolean,
	{ number }?,
	number,
	boolean
)
	const limit = if options ~= nil then options.limit else nil
	if limit ~= nil and (math.isnan(limit) or limit <= 0) then
		return false, nil, true, "", nil, 0, 0, -1, true, nil, 0, false
	end
	const bestOrder = if options ~= nil then options.order ~= "input" else true
	const lowerQuery = string.lower(query)
	const textFn = if options ~= nil then options.text else nil
	if lowerQuery == "" then
		return true, limit, bestOrder, lowerQuery, textFn, 0, 0, -1, true, nil, 0, false
	end

	local similar = if options ~= nil and options.similar ~= nil then options.similar else 1
	if math.isnan(similar) then
		similar = 0
	else
		similar = math.floor(similar)
	end
	local queryLen = 0
	local effectiveMax = -1
	local prefixDistance = true
	local peq: { number }? = nil
	local highBit = 0
	local borrowedPeq = false
	if similar > 0 then
		local queryUtf8: boolean
		queryLen, queryUtf8 = codepointLength(lowerQuery)
		const rawMaxDistance = if options ~= nil and options.maxDistance ~= nil
			then options.maxDistance
			else defaultMaxDistance(queryLen)
		effectiveMax = if math.isnan(rawMaxDistance) then 0 else rawMaxDistance
		prefixDistance = if options ~= nil then options.prefixDistance ~= false else true
		if effectiveMax >= 0 and queryUtf8 and queryLen == #lowerQuery and queryLen >= 1 and queryLen <= 32 then
			highBit = bit32.lshift(1, queryLen - 1)
			peq, borrowedPeq = acquireMyersPeq(lowerQuery, queryLen)
		end
	end
	return true,
		limit,
		bestOrder,
		lowerQuery,
		textFn,
		similar,
		queryLen,
		effectiveMax,
		prefixDistance,
		peq,
		highBit,
		borrowedPeq
end

@native
const function scanNameList<T>(
	namesList: { string },
	item: T,
	index: number,
	lowerQuery: string,
	bestOrder: boolean,
	wantSimilar: boolean,
	queryLen: number,
	effectiveMax: number,
	prefixDistance: boolean,
	peq: { number }?,
	highBit: number
): (Match<T>?, string?, number)
	local found: Match<T>? = nil
	local nearest = effectiveMax + 1
	local nearestName: string? = nil
	for idx = 1, #namesList do
		const name = namesList[idx]
		const lowerName = string.lower(name)
		const tier, start, finish = matchPrelowered(lowerQuery, name, lowerName)
		if tier ~= nil then
			const candidate: Match<T> = {
				item = item,
				text = name,
				tier = tier :: Tier,
				start = start,
				finish = finish,
				index = index,
			}
			if found == nil or before(candidate, found, bestOrder) then
				found = candidate
			end
		elseif wantSimilar and found == nil and effectiveMax >= 0 then
			const cap = if nearest - 1 < effectiveMax then nearest - 1 else effectiveMax
			if cap >= 0 then
				const dist = computeDistance(lowerName, lowerQuery, queryLen, cap, prefixDistance, peq, highBit)
				if dist < nearest then
					nearest = dist
					nearestName = name
				end
			end
		end
	end
	return found, nearestName, nearest
end

@native
const function rankScan<T>(
	items: { T },
	itemCount: number,
	lowerQuery: string,
	textFn: ((T) -> string | { string })?,
	best: boolean,
	similar: number,
	queryLen: number,
	initialMax: number,
	prefixDistance: boolean,
	peq: { number }?,
	highBit: number,
	matches: { Match<T> },
	close: { Match<T> }?
): number
	const collectSimilar = similar > 0
	local effectiveMax = initialMax
	local mCount = 0
	for index = 1, itemCount do
		const item = items[index]
		const rawNames: any = if textFn ~= nil
			then textFn(item)
			elseif type(item) == "string" then item
			else defaultText(item)
		if type(rawNames) ~= "table" then
			const name = rawNames :: string
			const lowerName = string.lower(name)
			const tier, start, finish = matchPrelowered(lowerQuery, name, lowerName)
			if tier ~= nil then
				mCount += 1
				matches[mCount] = {
					item = item,
					text = name,
					tier = tier :: Tier,
					start = start,
					finish = finish,
					index = index,
				}
			elseif collectSimilar and effectiveMax >= 0 then
				const dist =
					computeDistance(lowerName, lowerQuery, queryLen, effectiveMax, prefixDistance, peq, highBit)
				if dist <= effectiveMax then
					const nextCap = insertCloseCandidate(close :: { Match<T> }, similar, best, item, name, dist, index)
					if nextCap < effectiveMax then
						effectiveMax = nextCap
					end
				end
			end
		else
			const found, nearestName, nearest = scanNameList(
				rawNames :: { string },
				item,
				index,
				lowerQuery,
				best,
				collectSimilar,
				queryLen,
				effectiveMax,
				prefixDistance,
				peq,
				highBit
			)
			if found ~= nil then
				mCount += 1
				matches[mCount] = found
			elseif collectSimilar and nearestName ~= nil and nearest <= effectiveMax then
				const nextCap =
					insertCloseCandidate(close :: { Match<T> }, similar, best, item, nearestName, nearest, index)
				if nextCap < effectiveMax then
					effectiveMax = nextCap
				end
			end
		end
	end
	return mCount
end

@native
const function bestScan<T>(
	items: { T },
	itemCount: number,
	lowerQuery: string,
	textFn: ((T) -> string | { string })?,
	bestOrder: boolean,
	collectSimilar: boolean,
	queryLen: number,
	initialMax: number,
	prefixDistance: boolean,
	peq: { number }?,
	highBit: number
): Match<T>?
	local effectiveMax = initialMax
	local bestMatch: Match<T>? = nil
	local bestSimilar: Match<T>? = nil
	for index = 1, itemCount do
		const item = items[index]
		const rawNames: any = if textFn ~= nil
			then textFn(item)
			elseif type(item) == "string" then item
			else defaultText(item)
		local found: Match<T>? = nil
		if type(rawNames) ~= "table" then
			const name = rawNames :: string
			const lowerName = string.lower(name)
			const tier, start, finish = matchPrelowered(lowerQuery, name, lowerName)
			if tier ~= nil then
				found = {
					item = item,
					text = name,
					tier = tier :: Tier,
					start = start,
					finish = finish,
					index = index,
				}
			elseif collectSimilar and bestMatch == nil and effectiveMax >= 0 then
				const dist =
					computeDistance(lowerName, lowerQuery, queryLen, effectiveMax, prefixDistance, peq, highBit)
				if dist <= effectiveMax then
					const candidate: Match<T> = {
						item = item,
						text = name,
						tier = "similar",
						distance = dist,
						index = index,
					}
					if bestSimilar == nil or before(candidate, bestSimilar :: Match<T>, bestOrder) then
						bestSimilar = candidate
						effectiveMax = if bestOrder then dist else dist - 1
					end
				end
			end
		else
			local nearestName: string? = nil
			local nearest = effectiveMax + 1
			found, nearestName, nearest = scanNameList(
				rawNames :: { string },
				item,
				index,
				lowerQuery,
				bestOrder,
				collectSimilar and bestMatch == nil,
				queryLen,
				effectiveMax,
				prefixDistance,
				peq,
				highBit
			)
			if found == nil and bestMatch == nil and nearestName ~= nil and nearest <= effectiveMax then
				const candidate: Match<T> = {
					item = item,
					text = nearestName,
					tier = "similar",
					distance = nearest,
					index = index,
				}
				if bestSimilar == nil or before(candidate, bestSimilar :: Match<T>, bestOrder) then
					bestSimilar = candidate
					effectiveMax = if bestOrder then nearest else nearest - 1
				end
			end
		end
		if found ~= nil then
			const foundMatch = found :: Match<T>
			if bestMatch == nil or before(foundMatch, bestMatch :: Match<T>, bestOrder) then
				bestMatch = foundMatch
			end
		end
	end
	return if bestMatch ~= nil then bestMatch else bestSimilar
end

--[[
Ranks items matching `query` from best tier to worst, appending closest `"similar"` fallbacks within `maxDistance`.

[Open Documentation](https://flux.kohl.gg/api/Fuzzy#rank)
]]
@native
function Fuzzy.rank<T>(query: string, items: { T }, options: Options<T>?): { Match<T> }
	const valid, limit, best, lowerQuery, textFn, similar, queryLen, effectiveMax, prefixDistance, peq, highBit, borrowedPeq =
		prepareSearch(query, options)
	if not valid then
		return {}
	end
	const matches: { Match<T> } = {}
	const itemCount = #items

	if lowerQuery == "" then
		local mCount = 0
		for index = 1, itemCount do
			const item = items[index]
			const rawNames: any = if textFn ~= nil
				then textFn(item)
				elseif type(item) == "string" then item
				else defaultText(item)
			if type(rawNames) ~= "table" then
				mCount += 1
				matches[mCount] = { item = item, text = rawNames :: string, tier = "all", index = index }
			else
				const namesList = rawNames :: { string }
				if #namesList > 0 then
					mCount += 1
					matches[mCount] = { item = item, text = namesList[1], tier = "all", index = index }
				end
			end
		end
		if limit ~= nil and mCount > limit then
			const cap = math.floor(limit)
			for position = mCount, math.max(cap, 0) + 1, -1 do
				matches[position] = nil
			end
		end
		return matches
	end

	const close: { Match<T> }? = if similar > 0 then {} else nil
	local mCount: number
	if borrowedPeq then
		const ok, result = pcall(
			rankScan :: any,
			items,
			itemCount,
			lowerQuery,
			textFn,
			best,
			similar,
			queryLen,
			effectiveMax,
			prefixDistance,
			peq,
			highBit,
			matches,
			close
		)
		releaseMyersPeq(queryLen, true)
		if not ok then
			error(result, 0)
		end
		mCount = result :: number
	else
		mCount = rankScan(
			items,
			itemCount,
			lowerQuery,
			textFn,
			best,
			similar,
			queryLen,
			effectiveMax,
			prefixDistance,
			peq,
			highBit,
			matches,
			close
		)
	end

	if close ~= nil then
		const closeList = close :: { Match<T> }
		for position = 1, #closeList do
			mCount += 1
			matches[mCount] = closeList[position]
		end
	end

	if mCount > 1 then
		table.sort(matches, if best then beforeBest else beforeInput)
	end
	if limit ~= nil and mCount > limit then
		const cap = math.floor(limit)
		for position = mCount, math.max(cap, 0) + 1, -1 do
			matches[position] = nil
		end
	end
	return matches
end

--[[
Returns the matching items from `Fuzzy.rank(query, items, options)` in ranked order.

[Open Documentation](https://flux.kohl.gg/api/Fuzzy#filter)
]]
function Fuzzy.filter<T>(query: string, items: { T }, options: Options<T>?): { T }
	const kept: { T } = {}
	for _, match in Fuzzy.rank(query, items, options) do
		table.insert(kept, match.item)
	end
	return kept
end

--[[
Returns the single highest-ranked `Match<T>` for `query`, or `nil` when nothing matches.

[Open Documentation](https://flux.kohl.gg/api/Fuzzy#best)
]]
@native
function Fuzzy.best<T>(query: string, items: { T }, options: Options<T>?): Match<T>?
	const valid, _limit, bestOrder, lowerQuery, textFn, similar, queryLen, effectiveMax, prefixDistance, peq, highBit, borrowedPeq =
		prepareSearch(query, options)
	if not valid then
		return nil
	end
	const itemCount = #items

	if lowerQuery == "" then
		for index = 1, itemCount do
			const item = items[index]
			const rawNames: any = if textFn ~= nil
				then textFn(item)
				elseif type(item) == "string" then item
				else defaultText(item)
			if type(rawNames) ~= "table" then
				return { item = item, text = rawNames :: string, tier = "all", index = index }
			end
			const namesList = rawNames :: { string }
			if #namesList > 0 then
				return { item = item, text = namesList[1], tier = "all", index = index }
			end
		end
		return nil
	end

	const collectSimilar = similar > 0
	if borrowedPeq then
		const ok, result = pcall(
			bestScan :: any,
			items,
			itemCount,
			lowerQuery,
			textFn,
			bestOrder,
			collectSimilar,
			queryLen,
			effectiveMax,
			prefixDistance,
			peq,
			highBit
		)
		releaseMyersPeq(queryLen, true)
		if not ok then
			error(result, 0)
		end
		return result :: Match<T>?
	end
	return bestScan(
		items,
		itemCount,
		lowerQuery,
		textFn,
		bestOrder,
		collectSimilar,
		queryLen,
		effectiveMax,
		prefixDistance,
		peq,
		highBit
	)
end

return table.freeze(Fuzzy)
