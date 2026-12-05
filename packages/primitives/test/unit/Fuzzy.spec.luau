--!nonstrict
local Helpers
if game ~= nil then
	Helpers =
		require(game:GetService("ReplicatedStorage"):WaitForChild("FluxPrimitives.unit"):WaitForChild("Helpers")) :: any
else
	Helpers = require("./Helpers")
end

const FluxPrimitives = Helpers.FluxPrimitives

const test = Helpers.test
const ctest = Helpers.ctest
const expect = Helpers.expect

const Fuzzy = FluxPrimitives.Fuzzy

-- The matched names, in order.
const function texts(matches): { string }
	const list = {}
	for _, match in matches do
		table.insert(list, match.text)
	end
	return list
end

test("fuzzy · edit distance, with an early stop", function()
	expect.eq(Fuzzy.distance("kitten", "sitting"), 3)
	expect.eq(Fuzzy.distance("sitting", "kitten"), 3, "either way round")
	expect.eq(Fuzzy.distance("flaw", "lawn"), 2)
	expect.eq(Fuzzy.distance("abc", "abc"), 0)
	expect.eq(Fuzzy.distance("", "abc"), 3)
	expect.eq(Fuzzy.distance("abc", ""), 3)
	expect.eq(Fuzzy.distance("Kick", "kick"), 1, "case counts")
	expect.eq(Fuzzy.distance("kitten", "sitting", 1), 2, "past the limit: the limit plus one")
	expect.eq(Fuzzy.distance("a", "abcdef", 2), 3, "the lengths alone rule it out")
	expect.eq(Fuzzy.distance("kitten", "sitting", 3), 3, "at the limit: the distance")
end)

test("fuzzy · one name: exact, prefix, contains or nothing, ignoring case", function()
	expect.eq({ Fuzzy.match("BAN", "ban") }, { "exact", 1, 3 })
	expect.eq({ Fuzzy.match("ba", "Bans") }, { "prefix", 1, 2 })
	expect.eq({ Fuzzy.match("ban", "Unban") }, { "contains", 3, 5 })
	expect.eq({ Fuzzy.match("x", "ban") }, {})
	expect.eq({ Fuzzy.match("", "ban") }, { "all" })
	expect.eq({ Fuzzy.match("a.b", "xa.b") }, { "contains", 2, 4 }, "the query is plain text, not a pattern")
end)

test("fuzzy · ranks exact, prefix, contains, then the closest", function()
	const items = { "kick", "unban", "ban", "bans", "Bar", "banana" }
	const ranked = Fuzzy.rank("ba", items)
	expect.eq(texts(ranked), { "ban", "Bar", "bans", "banana", "unban" }, "shorter names first within a tier")
	expect.eq(ranked[1].tier, "prefix")
	expect.eq(ranked[1].index, 3, "the input position")
	expect.eq(ranked[1].item, "ban")
	expect.eq({ ranked[5].tier, ranked[5].start, ranked[5].finish }, { "contains", 3, 4 })

	expect.eq(
		texts(Fuzzy.rank("BAN", items)),
		{ "ban", "bans", "banana", "unban", "Bar" },
		"an exact match leads, and a near miss trails"
	)
	expect.eq(Fuzzy.rank("BAN", items)[1].tier, "exact")
	expect.eq(
		texts(Fuzzy.rank("ba", items, { order = "input" })),
		{ "ban", "bans", "Bar", "banana", "unban" },
		"input order within a tier"
	)
	expect.eq(texts(Fuzzy.rank("an", { "unban", "banana", "an apple" })), { "an apple", "banana", "unban" })
	expect.eq(
		texts(Fuzzy.rank("na", { "canna", "banana", "nab" })),
		{ "nab", "banana", "canna" },
		"an earlier match ranks first among contains"
	)
	expect.eq(texts(Fuzzy.rank("ba", items, { limit = 2 })), { "ban", "Bar" })
	expect.eq(Fuzzy.rank("ba", items, { limit = 0 }), {})
	expect.eq(Fuzzy.filter("ba", items, { limit = 3 }), { "ban", "Bar", "bans" })
end)

test("fuzzy · an empty query keeps every item in order", function()
	const ranked = Fuzzy.rank("", { "bbb", "a", "cc" })
	expect.eq(texts(ranked), { "bbb", "a", "cc" }, "not shortest first")
	expect.eq(ranked[2].tier, "all")
	expect.eq(ranked[2].start, nil)
	expect.eq(Fuzzy.filter("", { "bbb", "a" }, { limit = 1 }), { "bbb" })
end)

test("fuzzy · aliases and names from tables", function()
	const commands = {
		{ name = "kick", aliases = { "boot", "remove" } },
		{ name = "ban", aliases = { "exile" } },
		{ name = "unban", aliases = {} },
	}
	const function names(command)
		return { command.name, table.unpack(command.aliases) }
	end
	const ranked = Fuzzy.rank("boo", commands, { text = names })
	expect.eq(#ranked, 1)
	expect.eq(ranked[1].item, commands[1])
	expect.eq(ranked[1].text, "boot", "the alias that matched")
	expect.eq(ranked[1].tier, "prefix")
	expect.eq(texts(Fuzzy.rank("ban", commands, { text = names })), { "ban", "unban" })
	expect.eq(Fuzzy.rank("move", commands, { text = names })[1].text, "remove")
	expect.eq(texts(Fuzzy.rank("e", commands, { text = names })), { "exile", "remove" }, "an item takes its best alias")

	const labelled = { { label = "Moderation" }, { Name = "Members" }, { text = "Messages" }, { name = "mute" } }
	expect.eq(texts(Fuzzy.rank("m", labelled)), { "mute", "Members", "Messages", "Moderation" })
	expect.eq(Fuzzy.filter("memb", labelled), { labelled[2] })
	expect.eq(texts(Fuzzy.rank("4", { 42, 7, 14 })), { "42", "14" }, "anything else by tostring")
end)

test("fuzzy · similar items for a typo, within a distance", function()
	const best = Fuzzy.best("kik", { "unban", "kick", "kill" })
	expect.eq(best.item, "kick")
	expect.eq(best.tier, "similar")
	expect.eq(best.distance, 1)
	expect.eq(best.start, nil)
	expect.eq(texts(Fuzzy.rank("kik", { "unban", "kick", "kill" })), { "kick" }, "one similar item by default")
	expect.eq(texts(Fuzzy.rank("kik", { "unban", "kill", "kick" }, { similar = 2 })), { "kill", "kick" })
	expect.eq(Fuzzy.rank("kik", { "kick" }, { similar = 0 }), {})
	expect.eq(Fuzzy.rank("kik", { "kick" }, { maxDistance = 0 }), {})
	expect.eq(Fuzzy.rank("zzz", { "kick", "kill" }), {}, "nothing close")
	expect.eq(
		texts(Fuzzy.rank("zzz", { "kick", "zap" }, { maxDistance = math.huge, order = "input" })),
		{ "zap" },
		"with no limit on the distance, the closest always turns up"
	)
	expect.eq(
		texts(Fuzzy.rank("teleprot", { "teleport", "tp", "kill" })),
		{ "teleport" },
		"a longer query allows two edits"
	)
	expect.eq(texts(Fuzzy.rank("ki", { "kill", "skid", "kx" })), { "kill", "skid" }, "none for two letters")
	const close = Fuzzy.rank("ki", { "kill", "skid", "kx" }, { maxDistance = 1 })
	expect.eq(texts(close), { "kill", "skid", "kx" }, "similar items come last")
	expect.eq(close[3].tier, "similar")
	expect.eq(texts(Fuzzy.rank("e", { "exile", "remove", "unban" })), { "exile", "remove" })
	expect.eq(Fuzzy.best("zzz", { "kick" }), nil)
	expect.eq(Fuzzy.best("pl", { "players", "place" }).item, "place", "the shorter name")
end)

test("fuzzy · ranks thousands of names quickly", function()
	const names = {}
	for index = 1, 5000 do
		names[index] = `player_{index}_{string.rep("x", index % 7)}`
	end
	const started = os.clock()
	const ranked = Fuzzy.rank("player_42", names)
	const elapsed = os.clock() - started
	expect.eq(ranked[1].text, "player_42_")
	expect.eq(ranked[1].tier, "prefix")
	expect.eq(#Fuzzy.rank("layer_4999", names, { similar = 0 }), 1)
	expect.eq(elapsed < 0.25, true, `took {elapsed} s`)
end)

ctest("fuzzy · instances and enum items match on their names", function()
	const folder = Instance.new("Folder")
	folder.Name = "Weapons"
	const model = Instance.new("Model")
	model.Name = "Sword"
	const ranked = Fuzzy.rank("wea", { model, folder })
	expect.eq(#ranked, 1)
	expect.eq(ranked[1].item, folder)
	const keys = Fuzzy.filter("leftsh", Enum.KeyCode:GetEnumItems())
	expect.eq(keys[1], Enum.KeyCode.LeftShift)
	folder:Destroy()
	model:Destroy()
end)

test("fuzzy · whole-name Levenshtein keeps the closest typo without a cutoff", function()
	const options = { maxDistance = math.huge, prefixDistance = false }
	expect.eq(Fuzzy.best("spped", { "spectate", "speed" }, options).item, "speed")
	expect.eq(Fuzzy.best("cmnads", { "commands", "settings" }, options).item, "commands")
	expect.eq(Fuzzy.best("ki", { "ban", "kick" }, options).tier, "prefix")
	expect.eq(Fuzzy.best("k", { "ban", "speed" }, options).item, "ban")
	expect.eq(
		Fuzzy.filter("leftsh", { Helpers.Compat.Enum.KeyCode.LeftShift }),
		{ Helpers.Compat.Enum.KeyCode.LeftShift }
	)
end)

test("fuzzy · UTF-8 codepoints, NaN limits, and O(N) best selection", function()
	-- Multi-byte UTF-8 letters count by Unicode codepoint rather than raw byte length.
	expect.eq(Fuzzy.distance("café", "cafe"), 1)
	const utf8Rank = Fuzzy.rank("naïve", { "naive", "naivete", "other" }, { maxDistance = 1 })
	expect.eq(texts(utf8Rank), { "naive" })

	const prefixMatches = Fuzzy.rank("ca", { "café", "card" })
	expect.eq(prefixMatches[1].start, 1)
	expect.eq(prefixMatches[1].finish, 2)

	-- NaN limit returns empty; NaN maxDistance falls back safely without similar matches.
	expect.eq(Fuzzy.rank("a", { "b", "a" }, { limit = 0 / 0 }), {})
	expect.eq(Fuzzy.best("a", { "b", "a" }, { limit = 0 / 0 }), nil)
	expect.eq(texts(Fuzzy.rank("a", { "b", "a" }, { maxDistance = 0 / 0 })), { "a" })
	expect.eq(Fuzzy.best("a", { "a", "b" }, { limit = 0 }), nil)
	expect.eq(Fuzzy.best("", { "a", "b" }).tier, "all")
	expect.eq(Fuzzy.best("ki", { "ban", "unban", "skip", "kick", "kit" }).item, "kit")
	expect.eq(Fuzzy.best("zzz", { "kick", "banana" }, { maxDistance = 2 }), nil)

	const aliasItems = {
		{ aliases = { "alpha", "first", "aardvark" } },
		{ aliases = {} },
		{ aliases = { "remove", "rm", "delete" } },
	}
	const aliasText = function(entry: { aliases: { string } })
		return entry.aliases
	end
	expect.eq(Fuzzy.best("", aliasItems, { text = aliasText }).text, "alpha")
	expect.eq(Fuzzy.best("rm", aliasItems, { text = aliasText }).item, aliasItems[3])
	expect.eq(Fuzzy.best("remov", aliasItems, { text = aliasText }).text, "remove")
	expect.eq(Fuzzy.best("firs", aliasItems, { text = aliasText, similar = 0 / 0, maxDistance = 0 / 0 }).text, "first")
	expect.eq(#Fuzzy.rank("", aliasItems, { text = aliasText }), 2)
	expect.eq(#Fuzzy.rank("alph", aliasItems, { text = aliasText, similar = 0 }), 1)
	expect.eq(Fuzzy.rank("kik", { "kick" }, { similar = 0 / 0 }), {})
end)

test("fuzzy · throwing options.text and re-entrant rank/best never corrupt Myers peqScratch", function()
	-- Fractional similar floors identically in rank and best.
	expect.eq(Fuzzy.rank("kik", { "kick" }, { similar = 0.5 }), {})
	expect.eq(Fuzzy.best("kik", { "kick" }, { similar = 0.5 }), nil)

	-- Throwing textFn in Fuzzy.rank must clean peqScratch before re-throwing.
	const okRank = pcall(function()
		Fuzzy.rank("alpha", { "beta", "boom" }, {
			maxDistance = 1,
			text = function(item: string)
				if item == "boom" then
					error("text failed")
				end
				return item
			end,
		})
	end)
	expect.eq(okRank, false, "throwing textFn propagates from rank")
	const afterRank = Fuzzy.rank("zzzz", { "alpha", "zzzzx" }, { maxDistance = 1 })
	expect.eq(texts(afterRank), { "zzzzx" }, "subsequent rank is uncorrupted by stale peq bits")

	-- Throwing textFn in Fuzzy.best must also clean peqScratch before re-throwing.
	const okBest = pcall(function()
		Fuzzy.best("alpha", { "beta", "boom" }, {
			maxDistance = 1,
			text = function(item: string)
				if item == "boom" then
					error("best text failed")
				end
				return item
			end,
		})
	end)
	expect.eq(okBest, false, "throwing textFn propagates from best")
	const afterBest = Fuzzy.best("zzzz", { "alpha", "zzzzx" }, { maxDistance = 1 })
	expect(afterBest ~= nil and afterBest.text == "zzzzx", "subsequent best is uncorrupted by stale peq bits")

	-- Re-entrant Fuzzy.rank and Fuzzy.best inside options.text must keep outer and inner distances isolated.
	local innerRankTexts: { string } = {}
	local innerBestText: string? = nil
	const outerRank = Fuzzy.rank("alpha", { "alpxa", "zzzzz" }, {
		maxDistance = 1,
		text = function(item: string)
			if item == "alpxa" then
				innerRankTexts = texts(Fuzzy.rank("zzzz", { "alpha", "zzzzx" }, { maxDistance = 1 }))
				const b = Fuzzy.best("zzzz", { "alpha", "zzzzx" }, { maxDistance = 1 })
				innerBestText = if b ~= nil then b.text else nil
			end
			return item
		end,
	})
	expect.eq(innerRankTexts, { "zzzzx" }, "re-entrant rank sees clean peq table")
	expect.eq(innerBestText, "zzzzx", "re-entrant best sees clean peq table")
	expect.eq(texts(outerRank), { "alpxa" }, "outer rank stays uncorrupted after re-entrant calls")

	const outerBest = Fuzzy.best("alpha", { "alpxa", "zzzzz" }, {
		maxDistance = 1,
		text = function(item: string)
			if item == "alpxa" then
				const inner = Fuzzy.best("zzzz", { "alpha", "zzzzx" }, { maxDistance = 1 })
				expect(inner ~= nil and inner.text == "zzzzx", "nested best inside best is isolated")
			end
			return item
		end,
	})
	expect(outerBest ~= nil and outerBest.text == "alpxa", "outer best stays uncorrupted after re-entrant call")
end)
