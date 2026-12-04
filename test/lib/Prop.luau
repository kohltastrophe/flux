--!strict
--[[
Deterministic, zero-dependency property-based testing library for Flux.
Provides seeded xorshift32 PRNG, composable generators (primitives, NaN/Inf,
sparse arrays, nested & cyclic tables, DAGs, cyclic graphs, state-machine
action sequences), delta-debugging shrinking, and seed/counterexample reporting.
]]

export type Rng = {
	state: number,
	nextU32: (self: Rng) -> number,
	nextFloat: (self: Rng) -> number,
	int: (self: Rng, lo: number, hi: number) -> number,
	float: (self: Rng, lo: number, hi: number) -> number,
	bool: (self: Rng, prob: number?) -> boolean,
	pick: <T>(self: Rng, items: { T }) -> T,
	shuffle: <T>(self: Rng, items: { T }) -> { T },
	fork: (self: Rng) -> Rng,
}

export type Gen<T> = {
	sample: (rng: Rng, size: number) -> T,
	shrink: ((value: T) -> { T })?,
}

export type CheckOptions = {
	seed: number?,
	trials: number?,
	maxSize: number?,
	maxShrinks: number?,
}

export type SparseArray<T> = {
	n: number,
	items: { [number]: T },
}

export type DagSpec = {
	sources: number,
	nodes: { { op: string, deps: { number }, cond: number?, k: number } },
}

export type GraphSpec = {
	nodeCount: number,
	edges: { { number } },
}

const sert: any = if game ~= nil
	then require(game:GetService("ReplicatedStorage"):WaitForChild("sert")) :: any
	else require("@sert") :: any

const Prop = {}

-- PRNG (xorshift32) ---------------------------------------------------------------------------------------------------

const function normalizeSeed(seed: number): number
	local s = bit32.band(math.floor(seed), 0xFFFFFFFF)
	if s == 0 then
		s = 0x9E3779B9
	end
	return s
end

const function hashString(text: string): number
	local h = 0x811C9DC5
	for i = 1, #text do
		h = bit32.bxor(h, string.byte(text, i))
		h = bit32.band(h * 16777619, 0xFFFFFFFF)
	end
	return normalizeSeed(h)
end

const RngMT = {}
RngMT.__index = RngMT

function RngMT.nextU32(self: Rng): number
	local x = self.state
	x = bit32.bxor(x, bit32.lshift(x, 13))
	x = bit32.bxor(x, bit32.rshift(x, 17))
	x = bit32.bxor(x, bit32.lshift(x, 5))
	x = bit32.band(x, 0xFFFFFFFF)
	if x == 0 then
		x = 0x9E3779B9
	end
	self.state = x
	return x
end

function RngMT.nextFloat(self: Rng): number
	return self:nextU32() / 4294967296
end

function RngMT.int(self: Rng, lo: number, hi: number): number
	if lo >= hi then
		return lo
	end
	const span = hi - lo + 1
	return lo + (self:nextU32() % span)
end

function RngMT.float(self: Rng, lo: number, hi: number): number
	if lo >= hi then
		return lo
	end
	return lo + self:nextFloat() * (hi - lo)
end

function RngMT.bool(self: Rng, prob: number?): boolean
	return self:nextFloat() < (prob or 0.5)
end

function RngMT.pick<T>(self: Rng, items: { T }): T
	assert(#items > 0, "Prop.Rng:pick requires a non-empty array")
	return items[self:int(1, #items)]
end

function RngMT.shuffle<T>(self: Rng, items: { T }): { T }
	const copy = table.clone(items)
	for i = #copy, 2, -1 do
		const j = self:int(1, i)
		copy[i], copy[j] = copy[j], copy[i]
	end
	return copy
end

function RngMT.fork(self: Rng): Rng
	return Prop.rng(bit32.bxor(self:nextU32(), 0xA5A5A5A5))
end

function Prop.rng(seed: number): Rng
	return setmetatable({ state = normalizeSeed(seed) }, RngMT) :: any
end

-- Cycle-safe Formatter ------------------------------------------------------------------------------------------------

const function formatValue(value: any, seen: { [any]: number }, depth: number): string
	const kind = type(value)
	if kind == "nil" then
		return "nil"
	elseif kind == "boolean" then
		return if value then "true" else "false"
	elseif kind == "number" then
		if value ~= value then
			return "NaN"
		elseif value == math.huge then
			return "inf"
		elseif value == -math.huge then
			return "-inf"
		end
		return tostring(value)
	elseif kind == "string" then
		return string.format("%q", value)
	elseif kind ~= "table" then
		return tostring(value)
	end
	if seen[value] ~= nil then
		return `<cycle#{seen[value]}>`
	end
	if depth > 5 then
		return "{...}"
	end
	local id = 0
	for _ in seen do
		id += 1
	end
	id += 1
	seen[value] = id

	const parts: { string } = {}
	local n = 0
	local maxIdx = 0
	local count = 0
	for k in value do
		count += 1
		if type(k) == "number" and k >= 1 and k == math.floor(k) and k > maxIdx then
			maxIdx = k
		end
	end
	if count > 0 and maxIdx == count then
		for i = 1, math.min(count, 24) do
			n += 1
			parts[n] = formatValue(value[i], seen, depth + 1)
		end
		if count > 24 then
			n += 1
			parts[n] = `...({count - 24} more)`
		end
	else
		local keys: { any } = {}
		for k in value do
			table.insert(keys, k)
		end
		table.sort(keys, function(a: any, b: any): boolean
			return tostring(a) < tostring(b)
		end)
		for i = 1, math.min(#keys, 24) do
			const k = keys[i]
			const kStr = if type(k) == "string" then k else `[{formatValue(k, seen, depth + 1)}]`
			n += 1
			parts[n] = `{kStr}={formatValue(value[k], seen, depth + 1)}`
		end
		if #keys > 24 then
			n += 1
			parts[n] = `...({#keys - 24} more)`
		end
	end
	seen[value] = nil
	return `\{ {table.concat(parts, ", ")} \}`
end

function Prop.format(value: any): string
	return formatValue(value, {}, 0)
end

-- Primitive Generators ------------------------------------------------------------------------------------------------

function Prop.constant<T>(value: T): Gen<T>
	return {
		sample = function(_rng: Rng, _size: number): T
			return value
		end,
	}
end

function Prop.bool(prob: number?): Gen<boolean>
	return {
		sample = function(rng: Rng, _size: number): boolean
			return rng:bool(prob)
		end,
		shrink = function(v: boolean): { boolean }
			return if v then { false } else {}
		end,
	}
end

const function shrinkInt(v: number, lo: number, hi: number): { number }
	const target = math.clamp(0, lo, hi)
	if v == target then
		return {}
	end
	const out: { number } = { target }
	local diff = v - target
	while math.abs(diff) > 1 do
		diff = if diff > 0 then math.floor(diff / 2) else math.ceil(diff / 2)
		const cand = target + diff
		if cand >= lo and cand <= hi and cand ~= v and cand ~= target then
			table.insert(out, cand)
		end
	end
	const step = if v > target then v - 1 else v + 1
	if step >= lo and step <= hi and step ~= target then
		table.insert(out, step)
	end
	return out
end

function Prop.int(lo: number, hi: number): Gen<number>
	return {
		sample = function(rng: Rng, _size: number): number
			return rng:int(lo, hi)
		end,
		shrink = function(v: number): { number }
			return shrinkInt(v, lo, hi)
		end,
	}
end

function Prop.nat(maxVal: number?): Gen<number>
	const cap = maxVal or 20
	return {
		sample = function(rng: Rng, size: number): number
			const hi = math.min(cap, math.max(0, size))
			return rng:int(0, hi)
		end,
		shrink = function(v: number): { number }
			return shrinkInt(v, 0, cap)
		end,
	}
end

function Prop.float(lo: number, hi: number): Gen<number>
	return {
		sample = function(rng: Rng, _size: number): number
			const roll = rng:int(1, 20)
			if roll == 1 then
				return lo
			elseif roll == 2 then
				return hi
			elseif roll == 3 and lo <= 0 and hi >= 0 then
				return 0
			end
			return rng:float(lo, hi)
		end,
		shrink = function(v: number): { number }
			if v ~= v then
				return { math.clamp(0, lo, hi) }
			end
			const target = math.clamp(0, lo, hi)
			if math.abs(v - target) < 1e-9 then
				return {}
			end
			const out: { number } = { target }
			const rounded = math.round(v)
			if rounded >= lo and rounded <= hi and rounded ~= v and rounded ~= target then
				table.insert(out, rounded)
			end
			const mid = target + (v - target) * 0.5
			if math.abs(mid - v) > 1e-6 then
				table.insert(out, mid)
			end
			return out
		end,
	}
end

function Prop.weirdNumber(): Gen<number>
	const specials: { number } = {
		0,
		-0,
		1,
		-1,
		0.5,
		-0.5,
		1e-9,
		-1e-9,
		1e6,
		-1e6,
		math.huge,
		-math.huge,
		0 / 0,
	}
	return {
		sample = function(rng: Rng, _size: number): number
			if rng:bool(0.45) then
				return rng:pick(specials)
			end
			return rng:float(-1000, 1000)
		end,
		shrink = function(v: number): { number }
			if v == 0 then
				return {}
			end
			if v ~= v or v == math.huge or v == -math.huge then
				return { 0, 1 }
			end
			const out: { number } = { 0 }
			const rounded = math.round(v)
			if rounded ~= v and rounded ~= 0 then
				table.insert(out, rounded)
			end
			const half = v * 0.5
			if math.abs(half) < math.abs(v) and half ~= 0 and half ~= rounded then
				table.insert(out, half)
			end
			return out
		end,
	}
end

const DEFAULT_ALPHABET = "abcdefghijklmnopqrstuvwxyz0123456789_"

function Prop.string(maxLen: number?, alphabet: string?): Gen<string>
	const cap = maxLen or 12
	const chars = alphabet or DEFAULT_ALPHABET
	const charLen = #chars
	return {
		sample = function(rng: Rng, size: number): string
			const len = rng:int(0, math.min(cap, math.max(1, size)))
			if len == 0 then
				return ""
			end
			const buf = table.create(len)
			for i = 1, len do
				const idx = rng:int(1, charLen)
				buf[i] = string.sub(chars, idx, idx)
			end
			return table.concat(buf)
		end,
		shrink = function(s: string): { string }
			const n = #s
			if n == 0 then
				return {}
			end
			const out: { string } = { "" }
			if n > 1 then
				const half = math.floor(n / 2)
				table.insert(out, string.sub(s, 1, half))
				table.insert(out, string.sub(s, half + 1))
				table.insert(out, string.sub(s, 1, n - 1))
			end
			return out
		end,
	}
end

-- Combinators ---------------------------------------------------------------------------------------------------------

function Prop.elements<T>(values: { T }): Gen<T>
	assert(#values > 0, "Prop.elements requires at least one value")
	return {
		sample = function(rng: Rng, _size: number): T
			return rng:pick(values)
		end,
		shrink = function(v: T): { T }
			if v == values[1] then
				return {}
			end
			return { values[1] }
		end,
	}
end

function Prop.oneOf<T>(gens: { Gen<T> }): Gen<T>
	assert(#gens > 0, "Prop.oneOf requires at least one generator")
	return {
		sample = function(rng: Rng, size: number): T
			return rng:pick(gens).sample(rng, size)
		end,
	}
end

function Prop.optional<T>(gen: Gen<T>, nilProb: number?): Gen<T?>
	const p = nilProb or 0.25
	return {
		sample = function(rng: Rng, size: number): T?
			if rng:bool(p) then
				return nil
			end
			return gen.sample(rng, size)
		end,
		shrink = function(v: T?): { T? }
			if v == nil then
				return {}
			end
			const out: { T? } = {}
			if gen.shrink then
				for _, cand in gen.shrink(v) do
					table.insert(out, cand)
				end
			end
			return out
		end,
	}
end

function Prop.map<A, B>(gen: Gen<A>, fn: (A) -> B): Gen<B>
	return {
		sample = function(rng: Rng, size: number): B
			return fn(gen.sample(rng, size))
		end,
	}
end

const function shrinkArray<T>(arr: { T }, elemShrink: ((T) -> { T })?, minLen: number): { { T } }
	const n = #arr
	const out: { { T } } = {}
	if n > minLen then
		if minLen == 0 and n > 0 then
			const empty: { T } = {}
			table.insert(out, empty)
		end
		if n - minLen >= 2 then
			const half = math.max(minLen, math.floor(n / 2))
			const left: { T } = table.create(half)
			for i = 1, half do
				left[i] = arr[i]
			end
			table.insert(out, left)
			if n - half >= minLen then
				const right: { T } = table.create(n - half)
				for i = half + 1, n do
					right[i - half] = arr[i]
				end
				table.insert(out, right)
			end
		end
		for i = n, 1, -1 do
			const dropped = table.clone(arr)
			table.remove(dropped, i)
			table.insert(out, dropped)
		end
	end
	if elemShrink ~= nil then
		for i = 1, n do
			for _, cand in elemShrink(arr[i]) do
				const mutated = table.clone(arr)
				mutated[i] = cand
				table.insert(out, mutated)
			end
		end
	end
	return out
end

function Prop.array<T>(gen: Gen<T>, minLen: number?, maxLen: number?): Gen<{ T }>
	const lo = minLen or 0
	const hi = maxLen or 16
	return {
		sample = function(rng: Rng, size: number): { T }
			const cap = math.max(lo, math.min(hi, size))
			const len = rng:int(lo, cap)
			const arr = table.create(len)
			for i = 1, len do
				arr[i] = gen.sample(rng, size)
			end
			return arr
		end,
		shrink = function(arr: { T }): { { T } }
			return shrinkArray(arr, gen.shrink, lo)
		end,
	}
end

function Prop.sparseArray<T>(gen: Gen<T>, maxLen: number?, nilProb: number?): Gen<SparseArray<T>>
	const cap = maxLen or 12
	const p = nilProb or 0.3
	return {
		sample = function(rng: Rng, size: number): SparseArray<T>
			const len = rng:int(0, math.min(cap, math.max(1, size)))
			const items: { [number]: T } = {}
			for i = 1, len do
				if not rng:bool(p) then
					items[i] = gen.sample(rng, size)
				end
			end
			return { n = len, items = items }
		end,
		shrink = function(sa: SparseArray<T>): { SparseArray<T> }
			if sa.n == 0 then
				return {}
			end
			const out: { SparseArray<T> } = { { n = 0, items = {} } }
			if sa.n > 1 then
				const half = math.floor(sa.n / 2)
				const sub: { [number]: T } = {}
				for i = 1, half do
					sub[i] = sa.items[i]
				end
				table.insert(out, { n = half, items = sub })
			end
			const trimmed: { [number]: T } = {}
			for i = 1, sa.n - 1 do
				trimmed[i] = sa.items[i]
			end
			table.insert(out, { n = sa.n - 1, items = trimmed })
			return out
		end,
	}
end

function Prop.record(fields: { [string]: Gen<any> }): Gen<{ [string]: any }>
	const keys: { string } = {}
	for k in fields do
		table.insert(keys, k)
	end
	table.sort(keys)
	return {
		sample = function(rng: Rng, size: number): { [string]: any }
			const out: { [string]: any } = {}
			for _, k in keys do
				out[k] = fields[k].sample(rng, size)
			end
			return out
		end,
		shrink = function(rec: { [string]: any }): { { [string]: any } }
			const out: { { [string]: any } } = {}
			for _, k in keys do
				const shrinker = fields[k].shrink
				if shrinker ~= nil then
					for _, cand in shrinker(rec[k]) do
						const copy = table.clone(rec)
						copy[k] = cand
						table.insert(out, copy)
					end
				end
			end
			return out
		end,
	}
end

function Prop.actions<A>(actionGen: Gen<A>, minSteps: number?, maxSteps: number?): Gen<{ A }>
	return Prop.array(actionGen, minSteps or 1, maxSteps or 25)
end

-- Structured Data Generators (Nested Tables, Cyclic Tables, DAGs, Graphs) ---------------------------------------------

const function sampleNested(rng: Rng, depth: number, maxWidth: number): any
	if depth <= 0 or rng:bool(0.35) then
		const kind = rng:int(1, 4)
		if kind == 1 then
			return rng:int(-50, 50)
		elseif kind == 2 then
			return `s{rng:int(0, 9)}`
		elseif kind == 3 then
			return rng:bool()
		end
		return rng:float(-10, 10)
	end
	const t: { [any]: any } = {}
	const width = rng:int(0, maxWidth)
	if rng:bool(0.5) then
		for i = 1, width do
			t[i] = sampleNested(rng, depth - 1, maxWidth)
		end
	else
		const keys = { "a", "b", "c", "d", "k1", "k2", "list" }
		for _ = 1, width do
			t[rng:pick(keys)] = sampleNested(rng, depth - 1, maxWidth)
		end
	end
	return t
end

function Prop.nestedTable(maxDepth: number?, maxWidth: number?): Gen<{ [any]: any }>
	const d = maxDepth or 3
	const w = maxWidth or 4
	return {
		sample = function(rng: Rng, _size: number): { [any]: any }
			const root: { [any]: any } = {}
			const count = rng:int(1, w)
			const keys = { "a", "b", "c", "list", "nested", "x" }
			for _ = 1, count do
				root[rng:pick(keys)] = sampleNested(rng, d - 1, w)
			end
			return root
		end,
	}
end

function Prop.cyclicTable(maxNodes: number?): Gen<{ [any]: any }>
	const cap = maxNodes or 5
	return {
		sample = function(rng: Rng, _size: number): { [any]: any }
			const n = rng:int(1, cap)
			const nodes: { { [any]: any } } = {}
			for i = 1, n do
				nodes[i] = { id = i, val = rng:int(-10, 10) }
			end
			-- Guarantee at least one cycle (self-cycle if n == 1, ring + extra edges if n > 1)
			for i = 1, n do
				nodes[i].next = nodes[(i % n) + 1]
			end
			if n >= 2 and rng:bool(0.5) then
				nodes[1].shared = nodes[n]
				nodes[2].shared = nodes[n]
			end
			return nodes[1]
		end,
	}
end

function Prop.dag(minSources: number?, maxSources: number?, maxComputeds: number?): Gen<DagSpec>
	const loS = minSources or 2
	const hiS = maxSources or 5
	const hiC = maxComputeds or 10
	const ops = { "sum", "mul", "xor", "branch", "const" }
	return {
		sample = function(rng: Rng, size: number): DagSpec
			const sources = rng:int(loS, hiS)
			const cCount = rng:int(1, math.min(hiC, math.max(2, size)))
			const nodes: { { op: string, deps: { number }, cond: number?, k: number } } = {}
			for i = 1, cCount do
				const avail = sources + i - 1
				const op = rng:pick(ops)
				const arity = if op == "const" then 0 elseif op == "branch" then 2 else rng:int(1, math.min(3, avail))
				const deps: { number } = {}
				for d = 1, arity do
					deps[d] = rng:int(1, avail)
				end
				const cond = if op == "branch" then rng:int(1, avail) else nil
				nodes[i] = { op = op, deps = deps, cond = cond, k = rng:int(-5, 5) }
			end
			return { sources = sources, nodes = nodes }
		end,
		shrink = function(spec: DagSpec): { DagSpec }
			const out: { DagSpec } = {}
			if #spec.nodes > 1 then
				const shorter = table.clone(spec.nodes)
				table.remove(shorter)
				table.insert(out, { sources = spec.sources, nodes = shorter })
			end
			return out
		end,
	}
end

function Prop.graph(minNodes: number?, maxNodes: number?, edgeProb: number?): Gen<GraphSpec>
	const lo = minNodes or 2
	const hi = maxNodes or 6
	const prob = edgeProb or 0.45
	return {
		sample = function(rng: Rng, _size: number): GraphSpec
			const n = rng:int(lo, hi)
			const edges: { { number } } = {}
			for i = 1, n do
				const list: { number } = {}
				for j = 1, n do
					if rng:bool(prob) then
						table.insert(list, j)
					end
				end
				edges[i] = list
			end
			return { nodeCount = n, edges = edges }
		end,
	}
end

-- Property Runner + Shrinking -----------------------------------------------------------------------------------------

const function runPredicate<T>(predicate: (T) -> (), value: T): (boolean, string)
	const ok, err = pcall(predicate, value)
	if ok then
		return true, ""
	end
	return false, tostring(err)
end

function Prop.forAll<T>(name: string, gen: Gen<T>, predicate: (T) -> (), opts: CheckOptions?)
	const baseSeed = normalizeSeed(if opts and opts.seed ~= nil then opts.seed else hashString(name))
	const trials = if opts and opts.trials ~= nil then opts.trials else 40
	const maxSize = if opts and opts.maxSize ~= nil then opts.maxSize else 20
	const maxShrinks = if opts and opts.maxShrinks ~= nil then opts.maxShrinks else 120

	const master = Prop.rng(baseSeed)
	local passed = 0
	for trial = 1, trials do
		const trialSeed = master:nextU32()
		const trialRng = Prop.rng(trialSeed)
		const size = math.max(1, math.min(maxSize, math.ceil((trial / math.max(1, trials)) * maxSize)))
		const sampleVal = gen.sample(trialRng, size)
		const ok, err = runPredicate(predicate, sampleVal)
		if not ok then
			local bestVal = sampleVal
			local bestErr = err
			local shrinks = 0
			const shrinkFn = gen.shrink
			if shrinkFn ~= nil then
				local improved = true
				while improved and shrinks < maxShrinks do
					improved = false
					const candidates = shrinkFn(bestVal)
					for _, cand in candidates do
						shrinks += 1
						const cOk, cErr = runPredicate(predicate, cand)
						if not cOk then
							bestVal = cand
							bestErr = cErr
							improved = true
							break
						end
						if shrinks >= maxShrinks then
							break
						end
					end
				end
			end
			error(
				`[Prop FAIL] {name}\n`
					.. `  seed: base={baseSeed} trial={trial}/{trials} trialSeed={trialSeed}\n`
					.. `  shrinks: {shrinks}\n`
					.. `  counterexample: {Prop.format(bestVal)}\n`
					.. `  error: {bestErr}`,
				2
			)
		end
		passed += 1
	end
	sert.eq(passed, trials, `[Prop] {name} passed all trials`)
end

return table.freeze(Prop)
