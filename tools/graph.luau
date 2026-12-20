--!optimize 2
-- Run with compare_graph.py. Load the graph directly so 0.5.0 does not require Roblox.
local graph = require("./src/Graph")
local flush = graph.flush
local function time(label, n, work)
	work(500)
	collectgarbage("collect")
	local t = os.clock()
	work(n)
	print(label, (os.clock() - t) * 1e9 / n)
end
local function test(kind, fast)
	local n = if kind == "bare"
		then 200000
		elseif kind == "read" or kind == "unrelated" then 50000
		elseif kind == "chain" or kind == "fan" then 2500
		elseif kind == "reorder" then 500
		elseif kind == "altheight" then 2000
		elseif kind == "teardown-batched" then 200
		else 10000
	local run
	local scope = graph.scope(function()
		local get, set, memo, effect
		if fast then
			get, set = graph.createSignal(0)
			memo, effect = graph.createMemo, graph.createEffect
		else
			local s = graph.signal(0)
			get = s
			memo, effect = graph.computed, graph.effect
		end
		local sum, calls = 0, 0
		local function track(x)
			sum += x
			calls += 1
		end
		local mult, offset, expectedCalls = 1, 0, 1
		if kind == "bare" then
			run = function(count)
				local acc = 0
				for i = 1, count do
					if fast then
						set(i)
					else
						get:set(i)
					end
					acc += get()
				end
				assert(acc == count * (count + 1) / 2)
			end
			return
		elseif kind == "unrelated" then
			local other = graph.signal(7)
			local comp = memo(function()
				return other() + 1
			end)
			run = function(count)
				local acc = 0
				for i = 1, count do
					if fast then
						set(i)
					else
						get:set(i)
					end
					acc += comp()
				end
				assert(acc == count * 8)
			end
			return
		elseif kind == "batch" then
			effect(function()
				track(get())
			end)
			flush()
			run = function(count)
				sum, calls = 0, 0
				for i = 1, count do
					for j = 1, 16 do
						if fast then
							set(i * 16 + j)
						else
							get:set(i * 16 + j)
						end
					end
					flush()
				end
				assert(calls == count and sum == 8 * count * (count + 3))
			end
			return
		elseif kind == "read" then
			local one = memo(function()
				return get() + 1
			end)
			run = function(count)
				local acc = 0
				for i = 1, count do
					if fast then
						set(i)
					else
						get:set(i)
					end
					acc += get() + one()
				end
				assert(acc == count * (count + 2))
			end
			return
		elseif kind == "diamond" then
			local a = {}
			for j = 1, 8 do
				local k = j
				a[j] = memo(function()
					return get() + k
				end)
			end
			local sink = memo(function()
				local v = 0
				for j = 1, 8 do
					v += a[j]()
				end
				return v
			end)
			effect(function()
				track(sink())
			end)
			mult, offset = 8, 36
		elseif kind == "chain" then
			local prev = get
			for j = 1, 40 do
				local up = prev
				prev = memo(function()
					return up() + 1
				end)
			end
			effect(function()
				track(prev())
			end)
			offset = 40
		elseif kind == "fan" then
			for j = 1, 32 do
				effect(function()
					track(get())
				end)
			end
			mult, expectedCalls = 32, 32
		elseif kind == "cutoff" then
			local same = memo(function()
				return get() % 2
			end)
			effect(function()
				track(same())
			end)
			flush()
			run = function(count)
				sum, calls = 0, 0
				for i = 1, count do
					if fast then
						set(i * 2)
					else
						get:set(i * 2)
					end
					flush()
				end
				assert(calls == 0, "equal output propagated")
				if fast then
					set(1)
				else
					get:set(1)
				end
				flush()
				assert(sum == 1 and calls == 1, "lost change")
				if fast then
					set(0)
				else
					get:set(0)
				end
				flush()
			end
			return
		elseif kind == "reorder" then
			local sources, size = {}, 256
			for j = 1, size do
				if fast then
					sources[j] = graph.createSignal(j)
				else
					sources[j] = graph.signal(j)
				end
			end
			local total = memo(function()
				local v = get()
				if v % 2 == 0 then
					for j = 1, size do
						v += sources[j]()
					end
				else
					for j = size, 1, -1 do
						v += sources[j]()
					end
				end
				return v
			end)
			effect(function()
				track(total())
			end)
			offset = size * (size + 1) / 2
		elseif kind == "switch" then
			local a, b = graph.signal(2), graph.signal(4)
			local branch = memo(function()
				return if get() % 2 == 1 then a() else b()
			end)
			effect(function()
				track(branch())
			end)
			mult, offset = 0, 3
		elseif kind == "switch-leaf" then
			local a, b = graph.signal(2), graph.signal(4)
			local ma = memo(function()
				return a() * 2
			end)
			local mb = memo(function()
				return b() * 2
			end)
			local branch = memo(function()
				return if get() % 2 == 1 then ma() else mb()
			end)
			effect(function()
				track(branch())
			end)
			mult, offset = 0, 6
		elseif kind == "altheight" then
			local a, b
			a = memo(function()
				return if get() % 2 == 0 then get() else b() + 1
			end)
			b = memo(function()
				return if get() % 2 == 0 then a() + 1 else get()
			end)
			local sink = memo(function()
				return if get() % 2 == 0 then b() else a()
			end)
			local witness = memo(function()
				return get() + 1
			end)
			effect(function()
				track(sink() + witness())
			end)
			mult, offset = 2, 2
		elseif kind == "teardown-batched" then
			run = function(count)
				sum, calls = 0, 0
				for i = 1, count do
					local inner = graph.scope(function()
						local comps = table.create(64)
						for j = 1, 64 do
							comps[j] = memo(function()
								return get() + j
							end)
						end
						for j = 1, 64 do
							local c = comps[j]
							effect(function()
								track(c())
							end)
						end
					end)
					flush()
					inner:Destroy()
				end
				assert(calls == 64 * count and sum == 2080 * count, "wrong output " .. calls .. " " .. sum)
				local before = calls
				if fast then
					set(1)
				else
					get:set(1)
				end
				flush()
				assert(calls == before, "disposed effects still subscribed " .. (calls - before))
				if fast then
					set(0)
				else
					get:set(0)
				end
				flush()
			end
			return
		end
		flush()
		run = function(count)
			sum, calls = 0, 0
			for i = 1, count do
				if fast then
					set(i)
				else
					get:set(i)
				end
				flush()
			end
			assert(
				calls == expectedCalls * count and sum == mult * count * (count + 1) / 2 + offset * count,
				"wrong output " .. calls .. " " .. sum
			)
		end
	end)
	time((if fast then "tuple-" else "node-") .. kind, n, run)
	scope:Destroy()
	flush()
end
for _, fast in { false, true } do
	for _, kind in
		{
			"bare",
			"unrelated",
			"batch",
			"read",
			"diamond",
			"chain",
			"fan",
			"cutoff",
			"switch",
			"switch-leaf",
			"altheight",
			"teardown-batched",
			"reorder",
		}
	do
		local ok, why = pcall(test, kind, fast)
		if not ok then
			print("FAIL", kind, fast, why)
		end
	end
end
