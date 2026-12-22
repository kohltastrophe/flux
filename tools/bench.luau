--!strict
-- Headless Flux benchmark suite for `python3 tools/sert.py bench tools/bench.luau`.
-- Registers only `sert.bench` entries (no `sert.test`), keeping `sert run` untouched.

const env: any = require("../test/lib/env")

const Flux = env.Flux
const sert = env.sert
const Clock = Flux.Clock
const Color3 = env.Color3
const UDim2 = env.UDim2
const Enum = env.Enum
const bench = sert.bench
const flush = Flux.flush

-- 1. signal · read+write (hot loop)
bench("signal · read+write (hot loop)", function(b: any)
	const sig = Flux.signal(0)
	const comp = Flux.computed(function()
		return sig() + 1
	end)
	const _ = comp()

	sert.defer(function()
		comp:Destroy()
		sig:Destroy()
		flush()
	end)

	local v = 0
	local sink = 0
	b:iter(function()
		v += 1
		sig(v)
		sink = sig() + comp()
	end)
	assert(sink >= 0, "expected non-negative sink")
end)

-- 2. computed · diamond fanout
bench("computed · diamond fanout", function(b: any)
	local root: any
	local sink: any
	local observed = 0
	const scope = Flux.scope(function()
		root = Flux.signal(0)
		const mids: { any } = table.create(8)
		for i = 1, 8 do
			const offset = i
			mids[i] = Flux.computed(function()
				return root() + offset
			end)
		end
		sink = Flux.computed(function()
			local total = 0
			for i = 1, 8 do
				total += mids[i]()
			end
			return total
		end)
		Flux.effect(function()
			observed = sink()
		end)
	end)
	flush()

	sert.defer(function()
		scope:Destroy()
		flush()
	end)

	local v = 0
	b:iter(function()
		v += 1
		root:set(v)
		flush()
	end)
	assert(observed > 0, "expected diamond sink to propagate")
end)

-- 3. graph · dormant goLive+goDead churn
bench("graph · dormant goLive+goDead churn", function(b: any)
	const CHAIN_DEPTH = 6
	const root = Flux.signal(0)
	const chain: { any } = table.create(CHAIN_DEPTH)
	local prev: any = root
	for i = 1, CHAIN_DEPTH do
		const upstream = prev
		const node = Flux.computed(function()
			return upstream() + 1
		end)
		chain[i] = node
		prev = node
	end
	const tail = chain[CHAIN_DEPTH]
	const _ = tail:peek()

	sert.defer(function()
		for i = CHAIN_DEPTH, 1, -1 do
			chain[i]:Destroy()
		end
		root:Destroy()
		flush()
	end)

	local v = 0
	local observed = 0
	b:iter(function()
		v += 1
		root:set(v)
		const eff = Flux.effect(function()
			observed = tail()
		end)
		flush()
		Flux.dispose(eff)
	end)
	assert(observed > 0, "expected dormant chain activation")
end)

-- 4. edit · Flux.new Frame static+reactive props
bench("edit · Flux.new Frame static+reactive props", function(b: any)
	const sizeSignal = Flux.signal(UDim2.fromOffset(120, 40))
	const textSignal = Flux.signal("Title")
	const colorSignal = Flux.signal(Color3.fromRGB(48, 128, 224))
	const staticBg = Color3.fromRGB(24, 24, 28)
	const defaultFont = Enum.Font.SourceSans

	sert.defer(function()
		sizeSignal:Destroy()
		textSignal:Destroy()
		colorSignal:Destroy()
		flush()
		Clock.drain()
	end)

	b:iter(function()
		const frame = Flux.new("Frame")({
			Name = "Card",
			BackgroundColor3 = staticBg,
			BorderSizePixel = 0,
			Size = function()
				return sizeSignal()
			end,
		})
		const label = Flux.new("TextLabel")({
			Name = "Subtitle",
			BackgroundColor3 = function()
				return colorSignal()
			end,
			BorderSizePixel = 0,
			Font = defaultFont,
			Text = "StaticLabel",
			Size = function()
				return sizeSignal()
			end,
		})
		const dynamicLabel = Flux.new("TextLabel")({
			Name = "Title",
			BackgroundColor3 = staticBg,
			BorderSizePixel = 0,
			Font = defaultFont,
			Text = function()
				return textSignal()
			end,
			Size = function()
				return sizeSignal()
			end,
		})
		frame:Destroy()
		label:Destroy()
		dynamicLabel:Destroy()
		b:stopTimer()
		flush()
		Clock.drain()
		b:startTimer()
	end)
end)

-- 5. bind · single-target write+flush
bench("bind · single-target write+flush", function(b: any)
	const sizeA = UDim2.fromOffset(100, 40)
	const sizeB = UDim2.fromOffset(160, 64)
	const sizeSig = Flux.signal(sizeA)
	const alphaSig = Flux.signal(0.1)
	const frame = Flux.new("Frame")({
		Size = sizeSig,
		BackgroundTransparency = alphaSig,
	})
	flush()

	sert.defer(function()
		frame:Destroy()
		sizeSig:Destroy()
		alphaSig:Destroy()
		flush()
		Clock.drain()
	end)

	local flipped = false
	b:iter(function()
		flipped = not flipped
		const nextSize = if flipped then sizeB else sizeA
		const nextAlpha = if flipped then 0.5 else 0.1
		-- Normal changed writes
		sizeSig:set(nextSize)
		alphaSig:set(nextAlpha)
		flush()
		-- Unchanged forced writes
		sizeSig:set(nextSize, true)
		alphaSig:set(nextAlpha, true)
		flush()
	end)
end)

-- 6. conditional · forKey 200 items (noop + update + reorder)
bench("conditional · forKey 200 items (noop + update + reorder)", function(b: any)
	const ITEM_COUNT = 200
	type RowItem = { id: number, label: string }

	const itemsForward: { RowItem } = {}
	const itemsNoop: { RowItem } = {}
	const itemsOneUpdate: { RowItem } = {}
	const itemsReversed: { RowItem } = {}
	for i = 1, ITEM_COUNT do
		const row: RowItem = { id = i, label = `Row {i}` }
		itemsForward[i] = row
		itemsNoop[i] = row
		itemsOneUpdate[i] = row
	end
	for i = 1, ITEM_COUNT do
		itemsReversed[i] = itemsForward[ITEM_COUNT - i + 1]
	end
	itemsOneUpdate[100] = { id = 100, label = "Row 100 Updated" }

	const listSig = Flux.signal(itemsForward)
	const mapped = Flux.forKey(listSig, function(item: RowItem): number
		return item.id
	end, function(index: any, item: any)
		return Flux.new("Frame")({
			Name = function()
				return item().label
			end,
			LayoutOrder = index,
		})
	end)
	const container = Flux.new("Frame")({
		Name = "ForKeyContainer",
		mapped,
	})
	flush()

	sert.defer(function()
		container:Destroy()
		mapped:Destroy()
		listSig:Destroy()
		flush()
		Clock.drain()
	end)

	b:iter(function()
		-- (a) noop array update
		listSig:set(itemsNoop)
		flush()
		-- (b) 1-item update
		listSig:set(itemsOneUpdate)
		flush()
		-- (c) reverse/reorder + restore order
		listSig:set(itemsReversed)
		flush()
		listSig:set(itemsForward)
		flush()
	end)
end)

-- Companion diagnostic helper for #7: counts #store.list observer wakeups on scalar overwrites.
const function checkStoreLenWakeups(iterations: number): (number, number)
	const st = Flux.store({
		list = { 10, 20, 30, 40, 50, 60, 70, 80, tag = 0 } :: { [any]: any },
	})
	local runs = 0
	local lenSeen = 0
	const lenNode = Flux.computed(function()
		runs += 1
		return #st.list
	end)
	const eff = Flux.effect(function()
		lenSeen = lenNode()
	end)
	flush()
	const baseRuns = runs
	for i = 1, iterations do
		st.list[1] = 10 + i
		st.list.tag = i
		flush()
	end
	const wakeups = runs - baseRuns
	eff:Destroy()
	lenNode:Destroy()
	Flux.Store.Destroy(st)
	flush()
	return wakeups, lenSeen
end

-- 7. store · scalar overwrite with #proxy observer
bench("store · scalar overwrite with #proxy observer", function(b: any)
	const wakeups, diagLen = checkStoreLenWakeups(8)
	assert(diagLen == 8, `expected #store.list == 8, got {diagLen}`)
	print(string.format("[diag] store · #store.list wakeups across 8x2 scalar overwrites: %d", wakeups))

	const store = Flux.store({
		list = { 10, 20, 30, 40, 50, 60, 70, 80, tag = 0 } :: { [any]: any },
	})
	local observedLen = 0
	const lenObs = Flux.computed(function()
		return #store.list
	end)
	const lenEff = Flux.effect(function()
		observedLen = lenObs()
	end)
	flush()

	sert.defer(function()
		lenEff:Destroy()
		lenObs:Destroy()
		Flux.Store.Destroy(store)
		flush()
	end)

	local v = 0
	b:iter(function()
		v += 1
		store.list[1] = v
		store.list.tag = v
		flush()
	end)
	assert(observedLen == 8, `expected #store.list == 8, got {observedLen}`)
end)

-- 8. selector · read while unrelated computed dirty
bench("selector · read while unrelated computed dirty", function(b: any)
	const unrelatedSig = Flux.signal(0)
	const unrelatedComp = Flux.computed(function()
		return unrelatedSig() * 2
	end)
	const unrelatedEff = Flux.effect(function()
		const _ = unrelatedComp()
	end)

	const activeKey = Flux.signal("k")
	const sel = Flux.selector(activeKey)
	const observedSel = Flux.computed(function()
		return sel("k")
	end)
	const observedEff = Flux.effect(function()
		const _ = observedSel()
	end)
	flush()

	-- Leave unrelatedComp dirty so Graph's heapMin ~= INF during selector reads.
	unrelatedSig:set(1)

	sert.defer(function()
		observedEff:Destroy()
		observedSel:Destroy()
		sel:Destroy()
		activeKey:Destroy()
		unrelatedEff:Destroy()
		unrelatedComp:Destroy()
		unrelatedSig:Destroy()
		flush()
	end)

	local hits = 0
	b:iter(function()
		if sel("k") then
			hits += 1
		end
		if sel("other") then
			hits += 1
		end
	end)
	assert(hits > 0, "expected selector hits on 'k'")
end)

-- 9. motion · spring step (50 active springs)
bench("motion · spring step (50 active springs)", function(b: any)
	const SPRING_COUNT = 50
	const springs: { any } = table.create(SPRING_COUNT)
	const goalsA: { any } = table.create(SPRING_COUNT)
	const goalsB: { any } = table.create(SPRING_COUNT)

	const scope = Flux.scope(function()
		for i = 1, SPRING_COUNT do
			const kind = i % 3
			if kind == 0 then
				goalsA[i] = 0
				goalsB[i] = 100
				springs[i] = Flux.spring(0, 2, 0.7)
			elseif kind == 1 then
				goalsA[i] = UDim2.fromOffset(0, 0)
				goalsB[i] = UDim2.fromOffset(200, 80)
				springs[i] = Flux.spring(goalsA[i], 2, 0.7)
			else
				goalsA[i] = Color3.fromRGB(20, 40, 80)
				goalsB[i] = Color3.fromRGB(220, 140, 60)
				springs[i] = Flux.spring(goalsA[i], 2, 0.7)
			end
			springs[i]:set(goalsB[i])
		end
	end)
	flush()

	sert.defer(function()
		scope:Destroy()
		flush()
		env.reset()
	end)

	local stepCount = 0
	local flip = true
	b:iter(function()
		Clock.step(1 / 60)
		stepCount += 1
		if stepCount == 20 then
			b:stopTimer()
			stepCount = 0
			flip = not flip
			const targets = if flip then goalsB else goalsA
			for i = 1, SPRING_COUNT do
				springs[i]:set(targets[i])
			end
			b:startTimer()
		end
	end)
end)

return true
