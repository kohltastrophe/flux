--!strict
--[[
RichText helpers: escaping text so it renders literally, formatting `Color3` as `#RRGGBB`, and marking search matches.

```luau
Rich.escape("<b>") --> "&lt;b&gt;"
Rich.highlight("Save & quit", "sa", { color = Color3.new(1, 1, 0) })
--> "<font color=\"#FFFF00\"><b>Sa</b></font>ve &amp; quit"
```

[Open Documentation](https://flux.kohl.gg/guide/packages/primitives)
]]

--[[
Options accepted by `Rich.highlight`.

[Open Documentation](https://flux.kohl.gg/api/Rich#highlightoptions)
]]
export type HighlightOptions = {
	-- The mark's color (none: bold only).
	color: Color3?,
	-- Bold marks (`true` by default).
	bold: boolean?,
	-- Mark every match rather than only the first (`true` by default).
	all: boolean?,
}

const Rich = {}

const ENTITIES = {
	["&"] = "&amp;",
	["<"] = "&lt;",
	[">"] = "&gt;",
	['"'] = "&quot;",
	["'"] = "&apos;",
}

--[[
Escapes `&`, `<`, `>`, `"`, and `'` as RichText entities so `text` renders literally.

[Open Documentation](https://flux.kohl.gg/api/Rich#escape)
]]
function Rich.escape(text: string): string
	return (string.gsub(text, "[&<>\"']", ENTITIES))
end

const function channelByte(value: number): number
	if math.isnan(value) or value == -math.huge then
		return 0
	elseif value == math.huge then
		return 255
	end
	return math.clamp(math.round(value * 255), 0, 255)
end

--[[
Formats `color` as an uppercase `#RRGGBB` hex string, clamping out-of-range channels.

[Open Documentation](https://flux.kohl.gg/api/Rich#hex)
]]
function Rich.hex(color: Color3): string
	return string.format("#%02X%02X%02X", channelByte(color.R), channelByte(color.G), channelByte(color.B))
end

--[[
Returns `text` RichText-escaped with case-insensitive matches of `query` wrapped in `<b>` and optional `<font color>` tags.
An empty query marks nothing.

[Open Documentation](https://flux.kohl.gg/api/Rich#highlight)
]]
function Rich.highlight(text: string, query: string, options: HighlightOptions?): string
	if query == "" then
		return Rich.escape(text)
	end
	local open, close = "", ""
	if options == nil or options.bold ~= false then
		open, close = "<b>", "</b>"
	end
	if options and options.color then
		open = `<font color="{Rich.hex(options.color)}">{open}`
		close = `{close}</font>`
	end
	const all = options == nil or options.all ~= false
	const lowerText, lowerQuery = string.lower(text), string.lower(query)
	const pieces = {}
	local position = 1
	while true do
		const first, last = string.find(lowerText, lowerQuery, position, true)
		if first == nil or last == nil then
			break
		end
		table.insert(pieces, Rich.escape(string.sub(text, position, first - 1)))
		table.insert(pieces, open .. Rich.escape(string.sub(text, first, last)) .. close)
		position = last + 1
		if not all then
			break
		end
	end
	table.insert(pieces, Rich.escape(string.sub(text, position)))
	return table.concat(pieces)
end

return table.freeze(Rich)
