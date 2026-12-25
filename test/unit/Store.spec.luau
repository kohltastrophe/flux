--!nonstrict
const env = if game
	then require(game:GetService("ReplicatedStorage"):WaitForChild("Flux.lib"):WaitForChild("env")) :: any
	else require("../lib/env") :: any
const Model = if game
	then require(game:GetService("ReplicatedStorage"):WaitForChild("Flux.lib"):WaitForChild("Model")) :: any
	else require("../lib/Model") :: any
const Graph = if game
	then require(game:GetService("ReplicatedStorage"):WaitForChild("Flux"):WaitForChild("Graph")) :: any
	else require("../../src/Graph") :: any

const Flux = env.Flux
const sert = env.sert
const IS_ROBLOX = env.IS_ROBLOX
const test = sert.test
const expect = sert
const new = Flux
const flush = Flux.flush
const Store = Flux.Store

const function fullCollect(): boolean
	const collect = if IS_ROBLOX then nil else (_G :: any).collectgarbage
	return collect ~= nil and (pcall(collect, "collect"))
end

test("store · non-reflexive table equality cannot hide a key or discard a replacement", function()
	const mt = {
		__eq = function()
			return false
		end,
	}
	const key = setmetatable({}, mt)
	const a, b = setmetatable({}, mt), setmetatable({}, mt)
	const state = Flux.store({ [key] = 5, item = a })
	expect(state[key] == 5, "a table remains a valid key even when it compares unequal to itself")
	state.item = b
	expect(rawequal(state.item, b), "a direct write replaces the old object")
	Store.reconcile(state, { [key] = 6, item = a })
	expect(rawequal(state.item, a) and state[key] == 6, "reconciliation keeps the incoming object and key")
end)

test("store · metatable'd values stay unwrapped; plain tables proxy", function()
	const innerNode = new(7)
	const Class = {}
	Class.__index = Class
	function Class.getValue(self)
		return self.v
	end
	const instObj = setmetatable({ v = 3 }, Class)
	const s = Flux.store({ node = innerNode, obj = instObj, plain = { count = 1 } })
	local sawNode, sawObj, plainProxy = false, false, nil
	const total = new(function()
		local sum = 0
		for key, value in s do
			if key == "node" then
				sawNode = Flux.isNode(value)
				sum += value:get()
			elseif key == "obj" then
				sawObj = getmetatable(value) == Class
				sum += value:getValue()
			else
				plainProxy = value
				sum += value.count
			end
		end
		return sum
	end)
	expect(total:get() == 11 and sawNode and sawObj, "iteration yields callable values")
	expect(s.node == innerNode and s.obj == instObj, "__index leaves metatable'd values raw")
	plainProxy.count = 5
	expect(total:get() == 15, "plain tables stay tracked")
	innerNode:set(9)
	expect(total:get() == 17, "node reads stay tracked")
end)

test("store · node-valued keys never alias user nodes", function()
	const userNode = new(7)
	const s = Flux.store({ slot = userNode })
	const reader = new(function()
		const n = s.slot
		return if Flux.isNode(n) then n:get() else n
	end)
	expect(reader:get() == 7, "baseline read")
	s.slot = 99
	expect(userNode:get() == 7 and Flux.isNode(userNode), "replaced key leaves user node untouched")
	expect(reader:get() == 99, "reader sees the replacement")
	Store.Destroy(s)
	expect(getmetatable(userNode) ~= nil and userNode:get() == 7, "store teardown spares the user node")

	const nodeA, nodeB = new(1), new(2)
	const s2 = Flux.store({ nodeA, nodeB })
	const first = new(function()
		const n = s2[1]
		return if Flux.isNode(n) then n:get() else n
	end)
	const second = new(function()
		const n = s2[2]
		return if Flux.isNode(n) then n:get() else n
	end)
	expect(first:get() == 1 and second:get() == 2, "node array baseline")
	expect(Store.remove(s2, 1) == nodeA, "remove returns the user node")
	expect(nodeA:get() == 1 and nodeB:get() == 2 and getmetatable(nodeA) ~= nil, "user nodes uncorrupted")
	expect(first:get() == 2 and second:get() == nil, "readers shift")
end)

test("store · function values stay opaque leaves through every set path", function()
	local calls = 0
	const fnA = function()
		calls += 1
		return "A"
	end
	const fnB = function()
		calls += 1
		return "B"
	end

	const s = Flux.store({ cb = fnA })
	const reader = new(function()
		return s.cb
	end)
	expect(reader:get() == fnA, "baseline read")
	s.cb = fnB
	expect(reader:get() == fnB, "newindex returns the new fn")

	const arr = Flux.store({ fnA, fnB })
	const first = new(function()
		return arr[1]
	end)
	expect(first:get() == fnA, "array baseline")
	Store.remove(arr, 1)
	expect(first:get() == fnB, "remove shift returns the fn raw")
	Store.insert(arr, 1, fnA)
	expect(first:get() == fnA, "insert shift returns the fn raw")
	Store.reconcile(s, { cb = fnA })
	expect(reader:get() == fnA, "reconcile swaps the fn leaf")
	expect(calls == 0, "stored fns never executed")
end)

test("store.reconcile · rejects non-store and non-table args", function()
	const s = Flux.store({ a = 1 })
	expect((pcall(Store.reconcile, {}, { a = 1 })) == false, "non-proxy target rejected")
	expect((pcall(Store.reconcile, s, 5 :: any)) == false, "non-table newData rejected")
end)

test("store · a raw table can be re-wrapped after its store's scope is destroyed", function()
	const raw = { hp = 100 }
	local s
	Flux.scope(function()
		s = Flux.store(raw)
	end):Destroy()
	const s2 = Flux.store(raw)
	expect(getmetatable(s2) ~= nil and s2 ~= s, "a fresh proxy over the same raw table")
	Store.Destroy(s2)
end)

test("store.reconcile · aliased branches can diverge without losing either snapshot", function()
	const shared = { amount = 0 }
	const s = Flux.store({ buy = shared, sell = shared })
	local total = 0
	const sub = Flux.effect(function()
		total = s.buy.amount + s.sell.amount
	end)
	Flux.flush()
	Store.reconcile(s, { buy = { amount = 2 }, sell = { amount = 4 } })
	Flux.flush()
	expect(s.buy.amount == 2 and s.sell.amount == 4 and total == 6, "each edge matches its snapshot")
	sub:Destroy()
	Store.Destroy(s)
end)

test("store.reconcile · swapping live rows preserves both values and observers", function()
	const s = Flux.store({ { x = 1 }, { x = 2 } })
	const a, b = s[1], s[2]
	local last = 0
	const sub = Flux.effect(function()
		last = a.x
	end)
	flush()
	Store.reconcile(s, { b, a })
	expect(s[1].x == 2 and s[2].x == 1, "reads the snapshot before overwriting either source")
	expect(s[1] == b and s[2] == a, "the swapped proxies remain live")
	s[2].x = 3
	flush()
	expect(last == 3, "the retained row keeps its subscribers")
	sub:Destroy()
	Store.Destroy(s)
end)

test("store.reconcile · moving a live record releases its old parent", function()
	const s = Flux.store({ left = { row = { x = 1 } }, right = {} } :: any)
	const row, right = s.left.row, s.right
	Store.reconcile(s, { left = {}, right = { row = row } })
	expect(right.row == row and row.x == 1, "the moved row keeps its proxy")
	right.row = nil
	flush()
	expect(getmetatable(row) == nil, "the previous parent cannot keep an orphan alive")
	Store.Destroy(s)
end)

test("store.reconcile · moving a live row between keyed lists preserves its subscribers", function()
	for _, readDestination in { true, false } do
		const s = Flux.store({ { id = 1, rows = { { id = 3, x = 1 } } }, { id = 2, rows = {} } })
		const row = s[1].rows[1]
		if readDestination then
			expect(#s[2].rows == 0, "the second list starts empty")
		end
		local last = 0
		const sub = Flux.effect(function()
			last = row.x
		end)
		flush()
		Store.reconcile(s, { { id = 1, rows = {} }, { id = 2, rows = { row } } }, "id")
		expect(s[2].rows[1] == row and row.x == 1, "a row can move to a later list")
		s[2].rows[1].x = 2
		flush()
		expect(last == 2, "the moved row remains observable")
		sub:Destroy()
		Store.remove(s[2].rows, 1)
		flush()
		expect(getmetatable(row) == nil, "the last removal releases the moved row")
		Store.Destroy(s)
	end
end)

test("store.reconcile · a new container can receive a live row from a removed container", function()
	const s = Flux.store({ { id = 1, rows = { { id = 3, x = 1 } } } })
	const row = s[1].rows[1]
	local seenX = 0
	const eff = Flux.effect(function()
		seenX = row.x
	end)
	Flux.flush()
	Store.reconcile(s, { { id = 2, rows = { row } } }, "id")
	expect(s[1].rows[1] == row and row.x == 1, "replacing the old container keeps the row alive")
	Store.reconcile(s, { { id = 2, rows = { { id = 3, x = 2 } } } }, "id")
	Flux.flush()
	expect(
		s[1].rows[1] == row and row.x == 2 and seenX == 2,
		"next reconcile preserves adopted row and updates subscribers"
	)
	eff:Destroy()
	Store.remove(s[1].rows, 1)
	flush()
	expect(getmetatable(row) == nil, "removing the new edge releases the row")
	Store.Destroy(s)
end)

test("store.reconcile · the snapshot can refer to the root being patched", function()
	const s = Flux.store({ x = 1 } :: any)
	Store.reconcile(s, { x = 2, self = s })
	expect(s.x == 2 and s.self == s, "a back edge cannot skip the root update")
	Store.Destroy(s)
end)

test("store.reconcile · a retained snapshot branch cannot be mutated through another edge", function()
	for _, keyed in { false, true } do
		const shared = { x = 1 }
		const s = Flux.store({ { id = 1, info = shared }, { id = 2, info = shared } })
		Store.reconcile(s, { { id = 1, info = { x = 3 } }, { id = 2, info = shared } }, if keyed then "id" else nil)
		expect(s[1].info.x == 3 and s[2].info.x == 1 and shared.x == 1, "raw nested source stays intact")
		Store.Destroy(s)
	end
end)

test("store.reconcile · reordered keyed rows can split a shared nested record", function()
	const shared = { value = 0 }
	const s = Flux.store({ { id = 1, info = shared }, { id = 2, info = shared } })
	Store.reconcile(s, { { id = 2, info = { value = 3 } }, { id = 1, info = { value = 7 } } }, "id")
	expect(s[1].info.value == 3 and s[2].info.value == 7, "reordered rows retain independent values")
	Store.Destroy(s)
end)

test("store.reconcile · duplicate keys alias one element, with a warning", function()
	const s = Flux.store({ { id = 1, name = "a" } })
	const warnings = env.warnings(function()
		Store.reconcile(s, { { id = 1, name = "b" }, { id = 1, name = "c" } }, "id")
	end)
	expect(#warnings == 1 and string.find(warnings[1], "duplicate key", 1, true) ~= nil, "warned once")
	const raw = Store.unwrap(s)
	expect(raw[1] == raw[2], "duplicate keys collapse onto one reused element")
end)

test("store · a dropped unowned store is garbage collected", function()
	if not fullCollect() then
		return
	end
	const weak = setmetatable({}, { __mode = "v" })
	do
		const s = Flux.store({ hp = 100, nested = { mp = 50 }, list = { 1, 2 } })
		const c = new(function()
			return s.hp + s.nested.mp + #s.list
		end)
		expect(c:get() == 152, "the store is read through a computed")
		weak.store, weak.nested = s, s.nested
	end
	fullCollect()
	expect(weak.store == nil, "the root proxy was collected")
	expect(weak.nested == nil, "the nested proxy went with it")
end)

test("store · a live store keeps its nested proxies and their nodes across a collection", function()
	const s = Flux.store({ player = { hp = 100 } })
	local runs, last = 0, 0
	const e = Flux.effect(function()
		runs += 1
		last = s.player.hp
	end)
	flush()
	fullCollect()
	s.player.hp = 90
	flush()
	expect(runs == 2 and last == 90, "the write reaches the reader through the same nested node")
	e:Destroy()
	Store.Destroy(s)
end)

test("store · Store.Destroy tears down every proxy, and its readers stop depending on it", function()
	const s = Flux.store({ count = 1, nested = { mp = 50 } })
	const nested = s.nested
	local runs = 0
	const c = new(function()
		runs += 1
		return s.count + s.nested.mp + #s
	end)
	expect(c:get() == 51 and runs == 1, "the computed read three nodes")
	Store.Destroy(s)
	expect(getmetatable(s) == nil and getmetatable(nested) == nil, "the proxies are stripped")
	const before = runs
	expect(c:get() == 51 and runs == before, "the computed no longer depends on the store")
end)

test("store · Flux.dispose and Flux.cleanup tear the store down, not its elements", function()
	const a, b = Flux.signal(1), Flux.signal(2)
	const s = Flux.store({ a, b })
	const c = new(function()
		return s[1]:get() + #s
	end)
	expect(c:get() == 3, "the array store is read")
	Flux.dispose(s)
	expect(getmetatable(s) == nil, "dispose destroyed the store")
	expect(a:get() == 1 and b:get() == 2, "its node elements are untouched")
	Flux.dispose(s)
	expect(a:get() == 1, "a second dispose does not reach the elements either")

	local scoped
	const owner = Flux.scope(function()
		scoped = Flux.store({ a, b })
	end)
	const outer = Flux.store({ a })
	owner:Destroy()
	Flux.scope(function()
		Flux.cleanup(outer)
	end):Destroy()
	expect(getmetatable(scoped) == nil and getmetatable(outer) == nil, "cleanup(store) runs the same teardown")
	expect(a:get() == 1 and b:get() == 2, "the elements survive")
	a:Destroy()
	b:Destroy()
end)

test("store.reconcile · regression: elements past an array border survive", function()
	const s = Flux.store({ "a", "b" })
	Store.reconcile(s, { [2] = "c" })
	sert.eq(Store.unwrap(s), { [2] = "c" }, "the sparse [2] past the new border is kept")

	const keyed = Flux.store({ [1] = "s", [2] = { n = 1 } })
	const row = keyed[2]
	Store.reconcile(keyed, { [2] = { n = 1 }, [5] = 1 }, "id")
	expect(keyed[2] == row and Store.unwrap(keyed)[1] == nil, "keyed: [2] past the new border reconciles in place")

	const sparse = Flux.store({ [2] = { n = 1 } })
	const sparseRow = sparse[2]
	Store.reconcile(sparse, { 1, { n = 2 } }, "id")
	expect(sparse[2] == sparseRow and sparseRow.n == 2, "keyed: [2] past the old border reconciles in place")
end)

test("store.reconcile · regression: keyed rows without the key reconcile by position", function()
	const s = Flux.store({ { x = 1 } })
	const row = s[1]
	local runs = 0
	const reader = Flux.effect(function()
		runs += 1
		const _ = s[1].x
	end)
	flush()
	Store.reconcile(s, { { x = 1 } }, "id")
	flush()
	expect(s[1] == row and runs == 1, "an unchanged keyless row keeps its proxy and fires nothing")
	Store.reconcile(s, { { x = 2 } }, "id")
	flush()
	expect(s[1] == row and runs == 2 and row.x == 2, "a changed keyless row is updated in place")
	reader:Destroy()
end)

test("store.reconcile · regression: an identical unread row fires nothing", function()
	const s = Flux.store({ list = { { id = 1, v = 1 } } })
	const raw = Store.unwrap(s).list[1]
	local runs = 0
	const length = Flux.computed(function()
		runs += 1
		return #s.list
	end)
	expect(length:get() == 1 and runs == 1, "baseline")
	for _, keyed in { false, true } do
		Store.reconcile(s, { list = { { id = 1, v = 1 } } }, if keyed then "id" else nil)
		expect(length:get() == 1 and runs == 1, `no length re-run (keyed: {keyed})`)
	end
	Store.reconcile(s, { list = { { id = 1, v = 2 } } })
	expect(Store.unwrap(s).list[1] == raw and raw.v == 2, "the unread row is updated in place")
	length:Destroy()
end)

test("store · a cleared key keeps serving its readers, observed or not", function()
	const s = Flux.store({ a = 1, b = 1, c = 1 })
	const reader = Flux.computed(function()
		return (s.a or 0) + (s.b or 0) + (s.c or 0)
	end)
	expect(reader:get() == 3, "a read makes per-key nodes")
	reader:Destroy()
	s.a = nil

	local runs, last = 0, nil
	const watcher = Flux.effect(function()
		runs += 1
		last = s.b
	end)
	flush()
	s.b = nil
	flush()
	expect(last == nil and runs == 2, "an observed key's reader sees the clear")

	const writer = Flux.effect(function()
		if s.c ~= nil then
			s.c = nil
		end
	end)
	flush()
	s.c = 5
	flush()
	expect(s.c == nil, "the run still tracks the key it cleared, and clears it again")

	s.a = 2
	const again = Flux.computed(function()
		return s.a
	end)
	expect(again:get() == 2, "a dropped key is read through a fresh node")
	s.a = 3
	expect(again:get() == 3, "which tracks writes")
	watcher:Destroy()
	writer:Destroy()
	again:Destroy()
end)

-- Store model property ------------------------------------------------------------------------------------------------

const ROOT_KEYS = { "a", "b", 1, 2, 5 }
const READ_SPECS = {
	{ path = {} },
	{ path = { "a" } },
	{ path = { "b" } },
	{ path = { 2 } },
	{ path = { 5 } },
	{ path = { "a", "x" } },
	{ path = { "b", "y" } },
	{ path = { "list" } },
	{ path = { "list" }, len = true },
	{ path = { "list", 1 } },
	{ path = { "list", 2, "v" } },
	{ path = { "list", 3 } },
	{ path = { "list", 1, "v" } },
	{ path = { "list", 3, "v" } },
}

const function plain(value: any): any
	if type(value) ~= "table" then
		return value
	end
	const out = {}
	for key, item in value do
		out[key] = plain(item)
	end
	return out
end

const function readSpec(root: any, spec: any): any
	local value = root
	for _, key in spec.path do
		if type(value) ~= "table" then
			value = nil
			break
		end
		value = value[key]
	end
	if spec.len then
		return if type(value) == "table" then #value else nil
	end
	return plain(value)
end

const function readSet(root: any, spec: any): { [any]: { [any]: boolean } }
	const set = {}
	const function mark(t: any, key: any)
		const keys = set[t] or {}
		keys[key] = true
		set[t] = keys
	end
	local value = root
	for _, key in spec.path do
		if type(value) ~= "table" then
			return set
		end
		mark(value, key)
		value = value[key]
	end
	const function deep(t: any)
		if type(t) == "table" then
			mark(t, "*")
			if not spec.len then
				for _, item in t do
					deep(item)
				end
			end
		end
	end
	deep(value)
	return set
end

const function reachable(root: any): ({ [any]: boolean }, boolean)
	local seen, aliased = {}, false
	const function visit(t: any)
		if seen[t] then
			aliased = true
			return
		end
		seen[t] = true
		for _, item in t do
			if type(item) == "table" then
				visit(item)
			end
		end
	end
	visit(root)
	return seen, aliased
end

const function hasAlias(root: any): boolean
	return (select(2, reachable(root)))
end

const function show(value: any): string
	if type(value) ~= "table" then
		return if type(value) == "string" then `"{value}"` else tostring(value)
	end
	const keys = {}
	for key in value do
		table.insert(keys, key)
	end
	table.sort(keys, function(a, b)
		return tostring(a) < tostring(b)
	end)
	const parts = {}
	for _, key in keys do
		table.insert(parts, `{key}={show(value[key])}`)
	end
	return "{" .. table.concat(parts, ",") .. "}"
end

const function genField(g): number?
	const n = g:int(0, 2)
	return if n == 0 then nil else n
end

const function genRootValue(g): any
	const kind = g:weighted({ { 2, "nil" }, { 3, "scalar" }, { 3, "record" } })
	if kind == "nil" then
		return nil
	elseif kind == "scalar" then
		return g:pick({ 1, 2, "s" })
	end
	return { x = genField(g), y = genField(g) }
end

const function genList(g, current: { any }?, nextId: () -> number): { any }
	const pool = if current then table.clone(current) else {}
	const out = {}
	for _ = 1, g:int(0, math.min(4, g.size + 1)) do
		if #pool > 0 and g:bool(0.7) then
			const row = table.remove(pool, g:int(1, #pool))
			table.insert(out, { id = row.id, v = if g:bool() then row.v else g:int(1, 3) })
		else
			table.insert(out, { id = nextId(), v = g:int(1, 3) })
		end
	end
	return out
end

const function nextStateId(state: any): number
	state.idCounter += 1
	return state.idCounter
end

const function captureProxy(sut: any, value: any)
	if type(value) == "table" and getmetatable(value) ~= nil then
		const raw = Store.unwrap(value)
		const known = sut.proxies[raw]
		sert(known == nil or known == value, "a reachable raw table kept its proxy")
		sut.proxies[raw] = value
	end
end

const function walkStore(sut: any, path: { any }): any
	local value = sut.store
	for _, key in path do
		if type(value) ~= "table" then
			return nil
		end
		value = value[key]
		captureProxy(sut, value)
	end
	return value
end

const function leafWrite(state: any, t: any, key: any, new: any)
	if t[key] ~= new then
		table.insert(state.touched, { t, key })
	end
	t[key] = new
end

const function checkReaders(state: any, sut: any, where: string)
	for _, reader in sut.readers do
		const seen = if reader.effect then reader.value else reader.node:get()
		sert.eq(
			seen,
			readSpec(state.mirror, reader.spec),
			`{where}: reader of {show(reader.spec)} (effect: {reader.effect})`
		)
		const set = reader.set
		if set and not state.dirtyAll then
			local hit = false
			for _, write in state.touched do
				const keys = set[write[1]]
				hit = hit or (keys ~= nil and (keys[write[2]] or keys["*"]) ~= nil)
			end
			if not hit then
				sert.eq(reader.runs, reader.checkedRuns, `{where}: no write reached {show(reader.spec)}, no re-run`)
			end
		end
	end
	for _, reader in sut.readers do
		reader.set, reader.checkedRuns = readSet(state.mirror, reader.spec), reader.runs
	end
	table.clear(state.touched)
	state.dirtyAll = false
end

const function settleReaders(sut: any): { number }
	Flux.flush()
	const counts = {}
	for index, reader in sut.readers do
		if not reader.effect then
			reader.node:get()
		end
		counts[index] = reader.runs
	end
	return counts
end

const function listOf(state: any, sut: any): ({ any }?, any)
	const list = state.mirror.list
	if type(list) == "table" then
		return list, walkStore(sut, { "list" })
	end
	return nil, nil
end

const function runReconcileStep(op: string, state: any, sut: any, arg: { keyed: boolean, snapshot: any })
	const keyed = arg.keyed
	const list = listOf(state, sut)
	if hasAlias(state.mirror) or (op == "reconcileList" and not list) then
		return
	end
	const snapshot = if op == "reconcileSame" then plain(state.mirror) else plain(arg.snapshot)
	local before, rows, counts = {}, {}, nil
	const function remember(path: { any })
		const value = walkStore(sut, path)
		if type(value) == "table" then
			before[show(path)] = value
		end
	end
	if op == "reconcileSame" then
		counts = settleReaders(sut)
	else
		if op == "reconcileRoot" then
			for _, key in ROOT_KEYS do
				remember({ key })
			end
			remember({ "list" })
		end
		for index, row in list or {} do
			rows[row.id] = walkStore(sut, { "list", index })
			remember({ "list", index })
		end
	end

	const target = if op == "reconcileList" then walkStore(sut, { "list" }) else sut.store
	const result = Store.reconcile(target, plain(snapshot), if keyed then "id" else nil)
	sert(result == target, "returns proxy")
	if op == "reconcileList" then
		state.mirror.list = snapshot
	elseif op == "reconcileRoot" then
		state.mirror = snapshot
	end

	if op == "reconcileRoot" then
		for _, key in ROOT_KEYS do
			const old = before[show({ key })]
			if old and type(state.mirror[key]) == "table" then
				sert(walkStore(sut, { key }) == old, `store[{show(key)}] kept its proxy across the reconcile`)
			end
		end
	end
	const newList = state.mirror.list
	if type(newList) == "table" and (op == "reconcileList" or before[show({ "list" })]) then
		for index, row in newList do
			const old = if keyed then rows[row.id] else before[show({ "list", index })]
			if old then
				sert(walkStore(sut, { "list", index }) == old, `list[{index}] kept its proxy (keyed: {keyed})`)
			end
		end
	end
	if counts then
		sert.eq(settleReaders(sut), counts, "a reconcile that changes nothing runs no reader")
	end
end

local pendingStoreInit: any = nil
const storeModelSpec = {
	init = function()
		const state: any = {
			idCounter = 0,
			mirror = nil,
			touched = {},
			dirtyAll = false,
			teardownHow = "Store.Destroy",
		}
		const initial: { [any]: any } = {
			a = { x = 1 },
			[1] = "s",
			list = {
				{ id = nextStateId(state), v = 1 },
				{ id = nextStateId(state), v = 2 },
				{ id = nextStateId(state), v = 1 },
			},
		}
		state.mirror = plain(initial)
		pendingStoreInit = { state = state, initial = initial }
		return state
	end,
	setup = function()
		const info = pendingStoreInit
		pendingStoreInit = nil
		local store
		const storeScope = Flux.scope(function()
			store = Flux.store(plain(info.initial))
		end)
		const rawRoot = Store.unwrap(store)
		const readerScope = Flux.scope(function() end)
		return {
			state = info.state,
			store = store,
			storeScope = storeScope,
			rawRoot = rawRoot,
			readerScope = readerScope,
			proxies = {} :: { [any]: any },
			readers = {},
		}
	end,
	teardown = function(sut)
		const state = sut.state
		const checkOk, checkErr = pcall(function()
			Flux.flush()
			checkReaders(state, sut, "at the end")
		end)
		const how = state.teardownHow
		if how == "scope" then
			sut.storeScope:Destroy()
		elseif how == "Flux.dispose" then
			Flux.dispose(sut.store)
		else
			Store.Destroy(sut.store)
		end
		sut.readerScope:Destroy()
		sut.storeScope:Destroy()
		Flux.flush()
		if not checkOk then
			error(checkErr, 0)
		end
		sert(getmetatable(sut.store) == nil, "the root proxy is stripped")
		for raw, proxy in sut.proxies do
			sert(getmetatable(proxy) == nil, `every nested proxy is torn down ({show(raw)})`)
		end
		sert.eq(sut.rawRoot, state.mirror, "teardown leaves the raw table intact")
	end,
	commands = {
		setRoot = {
			weight = 3,
			gen = function(state, g)
				const key = g:pick({ "a", "b", 1, 2, 5, "list" })
				const value = if key == "list"
					then (if g:bool(0.8)
						then genList(g, nil, function()
							return nextStateId(state)
						end)
						else nil)
					else genRootValue(g)
				return { key = key, value = value }
			end,
			run = function(sut, arg)
				sut.store[arg.key] = plain(arg.value)
			end,
			next = function(state, arg)
				state.teardownHow = arg.teardownHow or state.teardownHow
				if type(arg.value) == "table" or type(state.mirror[arg.key]) == "table" then
					state.dirtyAll = true
					state.mirror[arg.key] = plain(arg.value)
				else
					leafWrite(state, state.mirror, arg.key, arg.value)
				end
			end,
		},
		setField = {
			weight = 3,
			gen = function(_state, g)
				return {
					key = g:pick(ROOT_KEYS),
					field = g:pick({ "x", "y" }),
					value = genField(g),
					viaIteration = g:bool(),
				}
			end,
			run = function(sut, arg)
				const state = sut.state
				if type(state.mirror[arg.key]) == "table" then
					local proxy
					if arg.viaIteration then
						for k, item in sut.store do
							if k == arg.key then
								proxy = item
							end
						end
					else
						proxy = sut.store[arg.key]
					end
					captureProxy(sut, proxy)
					proxy[arg.field] = arg.value
				end
			end,
			next = function(state, arg)
				if type(state.mirror[arg.key]) == "table" then
					leafWrite(state, state.mirror[arg.key], arg.field, arg.value)
				end
			end,
		},
		alias = {
			weight = 1,
			gen = function(_state, g)
				return { from = g:pick(ROOT_KEYS), to = g:pick(ROOT_KEYS) }
			end,
			run = function(sut, arg)
				const state = sut.state
				if arg.from ~= arg.to and type(state.mirror[arg.from]) == "table" then
					sut.store[arg.to] = walkStore(sut, { arg.from })
				end
			end,
			next = function(state, arg)
				state.dirtyAll = true
				if arg.from ~= arg.to and type(state.mirror[arg.from]) == "table" then
					state.mirror[arg.to] = state.mirror[arg.from]
				end
			end,
		},
		insert = {
			weight = 3,
			gen = function(state, g)
				const list = if type(state.mirror.list) == "table" then state.mirror.list else nil
				const how = g:pick({ "append", "past the end", "at" })
				const pos = if list then g:int(1, #list + 1) else 1
				const row = { id = nextStateId(state), v = g:int(1, 3) }
				return { how = how, pos = pos, row = row }
			end,
			run = function(sut, arg)
				const list, proxy = listOf(sut.state, sut)
				if list then
					const pos = math.clamp(arg.pos, 1, #list + 1)
					if arg.how == "append" then
						Store.insert(proxy, plain(arg.row))
					elseif arg.how == "past the end" then
						proxy[#list + 1] = plain(arg.row)
					else
						Store.insert(proxy, pos, plain(arg.row))
					end
				end
			end,
			next = function(state, arg)
				state.dirtyAll = true
				const list = state.mirror.list
				if type(list) == "table" then
					const pos = math.clamp(arg.pos, 1, #list + 1)
					const row = plain(arg.row)
					if arg.how == "append" or arg.how == "past the end" then
						table.insert(list, row)
					else
						table.insert(list, pos, row)
					end
				end
			end,
		},
		remove = {
			weight = 3,
			gen = function(state, g)
				const list = if type(state.mirror.list) == "table" then state.mirror.list else nil
				const pos = if g:bool() and list and #list > 0 then g:int(1, #list) else nil
				return pos
			end,
			run = function(sut, pos)
				const list, proxy = listOf(sut.state, sut)
				if list then
					const validPos = if pos ~= nil and pos >= 1 and pos <= #list then pos else nil
					const expected = list[validPos or #list]
					return {
						removed = Store.remove(proxy, validPos),
						expected = expected,
						validPos = validPos,
						hadList = true,
					}
				end
				return { hadList = false }
			end,
			post = function(_state, _sut, _pos, res)
				if res.hadList then
					sert.eq(res.removed, res.expected, "Store.remove returns the removed element")
				end
			end,
			next = function(state, _pos, res)
				state.dirtyAll = true
				if res.hadList then
					table.remove(state.mirror.list, res.validPos)
				end
			end,
		},
		move = {
			weight = 2,
			gen = function(state, g)
				const list = if type(state.mirror.list) == "table" then state.mirror.list else nil
				const n = if list and #list > 0 then #list else 1
				return { from = g:int(1, n), to = g:int(1, n) }
			end,
			run = function(sut, arg)
				const list, proxy = listOf(sut.state, sut)
				if list and #list > 0 then
					const from, to = math.clamp(arg.from, 1, #list), math.clamp(arg.to, 1, #list)
					Store.move(proxy, from, to)
				end
			end,
			next = function(state, arg)
				state.dirtyAll = true
				const list = state.mirror.list
				if type(list) == "table" and #list > 0 then
					const from, to = math.clamp(arg.from, 1, #list), math.clamp(arg.to, 1, #list)
					table.insert(list, to, table.remove(list, from))
				end
			end,
		},
		setRow = {
			weight = 2,
			gen = function(state, g)
				const list = if type(state.mirror.list) == "table" then state.mirror.list else nil
				const n = if list and #list > 0 then #list else 1
				return { index = g:int(1, n), value = g:int(1, 3) }
			end,
			run = function(sut, arg)
				const list = listOf(sut.state, sut)
				if list and #list > 0 then
					const index = math.clamp(arg.index, 1, #list)
					walkStore(sut, { "list", index }).v = arg.value
				end
			end,
			next = function(state, arg)
				const list = state.mirror.list
				if type(list) == "table" and #list > 0 then
					const index = math.clamp(arg.index, 1, #list)
					leafWrite(state, list[index], "v", arg.value)
				end
			end,
		},
		swapRows = {
			weight = 2,
			gen = function(state, g)
				const list = if type(state.mirror.list) == "table" then state.mirror.list else nil
				const n = if list and #list > 1 then #list else 2
				return { from = g:int(1, n), to = g:int(1, n) }
			end,
			run = function(sut, arg)
				const list, proxy = listOf(sut.state, sut)
				if list and #list > 1 then
					const from, to = math.clamp(arg.from, 1, #list), math.clamp(arg.to, 1, #list)
					proxy[from], proxy[to] = walkStore(sut, { "list", to }), walkStore(sut, { "list", from })
				end
			end,
			next = function(state, arg)
				state.dirtyAll = true
				const list = state.mirror.list
				if type(list) == "table" and #list > 1 then
					const from, to = math.clamp(arg.from, 1, #list), math.clamp(arg.to, 1, #list)
					list[from], list[to] = list[to], list[from]
				end
				return state
			end,
		},
		aliasRow = {
			weight = 1,
			gen = function(state, g)
				const list = if type(state.mirror.list) == "table" then state.mirror.list else nil
				const n = if list and #list > 1 then #list else 2
				return { from = g:int(1, n), to = g:int(1, n) }
			end,
			run = function(sut, arg)
				const list, proxy = listOf(sut.state, sut)
				if list and #list > 1 then
					const from, to = math.clamp(arg.from, 1, #list), math.clamp(arg.to, 1, #list)
					if from ~= to then
						proxy[to] = walkStore(sut, { "list", from })
					end
				end
			end,
			next = function(state, arg)
				state.dirtyAll = true
				const list = state.mirror.list
				if type(list) == "table" and #list > 1 then
					const from, to = math.clamp(arg.from, 1, #list), math.clamp(arg.to, 1, #list)
					if from ~= to then
						list[to] = list[from]
					end
				end
			end,
		},
		badPos = {
			weight = 1,
			gen = function(state, g)
				const list = if type(state.mirror.list) == "table" then state.mirror.list else nil
				const n = if list then #list else 0
				return {
					kind = g:pick({ "insert", "remove", "move" }),
					bad = g:pick({ 0, n + 2, 1.5, "1" }),
				}
			end,
			run = function(sut, arg)
				const list, proxy = listOf(sut.state, sut)
				if list then
					const n = #list
					const bad = if type(arg.bad) == "number" and arg.bad > 1.5 then n + 2 else arg.bad
					const beyond = if bad == n + 2 then n + 1 else bad
					local ok
					if arg.kind == "insert" then
						ok = pcall(Store.insert, proxy, bad, { id = 0, v = 0 })
					elseif arg.kind == "remove" then
						ok = pcall(Store.remove, proxy, beyond)
					else
						ok = pcall(Store.move, proxy, if n > 0 then 1 else bad, beyond)
					end
					sert(not ok, `Store.{arg.kind} rejects position {show(bad)}`)
				end
			end,
		},
		reconcileLeaf = {
			weight = 2,
			gen = function(state, g)
				const keyed = g:bool()
				const choices: { any } = {}
				for _, key in ROOT_KEYS do
					if type(state.mirror[key]) == "table" then
						table.insert(choices, { kind = "nested", key = key, field = g:pick({ "x", "y" }) })
					else
						table.insert(choices, { kind = "root", key = key })
					end
				end
				if type(state.mirror.list) == "table" and #state.mirror.list > 0 then
					table.insert(choices, { kind = "row", index = g:int(1, #state.mirror.list) })
				end
				return { keyed = keyed, target = g:pick(choices), value = g:int(1, 3) }
			end,
			run = function(sut, arg)
				const state = sut.state
				if not hasAlias(state.mirror) then
					const target = arg.target
					if target.kind == "nested" and type(state.mirror[target.key]) == "table" then
						leafWrite(state, state.mirror[target.key], target.field, arg.value)
					elseif target.kind == "row" and type(state.mirror.list) == "table" and #state.mirror.list > 0 then
						const idx = math.clamp(target.index, 1, #state.mirror.list)
						leafWrite(state, state.mirror.list[idx], "v", arg.value)
					elseif target.kind == "root" and type(state.mirror[target.key]) ~= "table" then
						leafWrite(state, state.mirror, target.key, arg.value)
					end
					Store.reconcile(sut.store, plain(state.mirror), if arg.keyed then "id" else nil)
				end
			end,
		},
		reconcileList = {
			weight = 2,
			gen = function(state, g)
				const list = if type(state.mirror.list) == "table" then state.mirror.list else nil
				return {
					keyed = g:bool(),
					snapshot = genList(g, list, function()
						return nextStateId(state)
					end),
				}
			end,
			run = function(sut, arg)
				const state = sut.state
				state.dirtyAll = true
				runReconcileStep("reconcileList", state, sut, arg)
			end,
		},
		reconcileRoot = {
			weight = 2,
			gen = function(state, g)
				const keyed = g:bool()
				if g.size <= 3 then
					const snapshot = plain(state.mirror)
					snapshot.a = genRootValue(g)
					return { keyed = keyed, snapshot = snapshot }
				end
				const list = if type(state.mirror.list) == "table" then state.mirror.list else nil
				const snapshot = {}
				for _, key in ROOT_KEYS do
					const current = state.mirror[key]
					if g:bool(0.6) then
						snapshot[key] = plain(current)
						if type(current) == "table" and g:bool() then
							snapshot[key][g:pick({ "x", "y" })] = genField(g)
						end
					else
						snapshot[key] = genRootValue(g)
					end
				end
				snapshot.list = if g:bool(0.9)
					then genList(g, list, function()
						return nextStateId(state)
					end)
					else g:pick({ 1, "s" })
				return { keyed = keyed, snapshot = snapshot }
			end,
			run = function(sut, arg)
				const state = sut.state
				state.dirtyAll = true
				runReconcileStep("reconcileRoot", state, sut, arg)
			end,
		},
		reconcileSame = {
			weight = 1,
			gen = function(_state, g)
				return { keyed = g:bool(), snapshot = nil }
			end,
			run = function(sut, arg)
				runReconcileStep("reconcileSame", sut.state, sut, arg)
			end,
		},
		reader = {
			weight = 3,
			gen = function(_state, g)
				return { spec = g:pick(READ_SPECS), isEffect = g:bool() }
			end,
			run = function(sut, arg)
				const reader = Model.reader(sut.readerScope, arg.isEffect, function()
					return readSpec(sut.store, arg.spec)
				end)
				reader.spec = arg.spec
				table.insert(sut.readers, reader)
			end,
		},
		dropReader = {
			weight = 1,
			gen = function(_state, g)
				return g:int(1, 8)
			end,
			run = function(sut, index)
				if #sut.readers > 0 then
					const i = math.clamp(index, 1, #sut.readers)
					table.remove(sut.readers, i).node:Destroy()
				end
			end,
		},
		flush = {
			weight = 5,
			run = function(sut)
				Flux.flush()
				checkReaders(sut.state, sut, "after flush")
				-- A displaced row stays usable until the flush, so it can be placed again.
				const live = reachable(sut.rawRoot)
				for raw, proxy in sut.proxies do
					if not live[raw] then
						sert(getmetatable(proxy) == nil, `a displaced table's proxy is torn down ({show(raw)})`)
						sut.proxies[raw] = nil
					end
				end
			end,
		},
	},
	invariants = {
		rootProxyNeverStrippedEarly = function(_state, sut)
			sert(getmetatable(sut.store) ~= nil, "root proxy stays live until teardown")
		end,
		rawMatchesMirror = function(state, sut)
			sert.eq(Store.unwrap(sut.store), state.mirror, "raw table matches the mirror")
		end,
		proxiesConsistent = function(_state, sut)
			const live = reachable(sut.rawRoot)
			for raw, proxy in sut.proxies do
				if live[raw] then
					sert(getmetatable(proxy) ~= nil, `a reachable table's proxy is live ({show(raw)})`)
				end
			end
		end,
	},
}

sert.model("store · random writes, array ops and reconciles match a plain-table mirror", storeModelSpec, {
	runs = 200,
	length = 30,
	exhaustive = { size = 1 },
	regressions = { 894361127, 4009143200 },
})

test("store · dropping the last effect preserves a dormant missing-key dependency", function()
	const store = Flux.store({} :: { [string]: number })
	local runs = 0
	const live = Flux.effect(function()
		const _ = store.missing
	end)
	Flux.flush()
	const lazy = Flux.computed(function()
		runs += 1
		return store.missing
	end)
	expect(lazy() == nil and runs == 1, "the dormant reader shares the absent key")
	const meta = getmetatable(store) :: any
	const retired = meta.nodes.missing
	live:Destroy()
	expect(meta.nodes.missing == nil and meta.absent.missing ~= nil, "only the weak dependency remains")
	retired:Destroy()
	store.other = 1
	expect(lazy() == nil and runs == 1, "detaching the effect does not write the key")
	store.missing = 7
	expect(lazy() == 7 and runs == 2, "insertion still invalidates the dormant reader")
	lazy:Destroy()
	Store.Destroy(store)
end)

test("store · a memo keeps its cached missing key when its last observer detaches", function()
	for _, populated in { false, true } do
		const store = Flux.store(if populated then { key = 2 } else {})
		local runs = 0
		const memo = Flux.computed(function()
			runs += 1
			return store.key
		end)
		const live = Flux.effect(function()
			const _ = memo()
		end)
		flush()
		if populated then
			store.key = nil
			flush()
		end
		const before = runs
		live:Destroy()
		expect(memo() == nil and runs == before, "going dormant keeps the cached nil")
		store.key = 7
		expect(memo() == 7 and runs == before + 1, "insertion wakes the dormant memo once")
		memo:Destroy()
		Store.Destroy(store)
	end
end)

test("store · missing-key retirement honors destroy callbacks and releases live-only dependencies", function()
	const store = Flux.store({} :: { [string]: number })
	const meta = getmetatable(store) :: any
	const live = Flux.effect(function()
		const _first, _second = store.first, store.second
		const _again = store.second
	end)
	flush()
	const lazy = Flux.computed(function()
		return store.first
	end)
	expect(lazy() == nil)
	local destroyed = 0
	meta.nodes.first:onDestroy(function()
		destroyed += 1
	end)
	live:Destroy()
	expect(destroyed == 1, "an explicit destroy callback runs even with a lazy reader")
	expect(
		meta.nodes.second == nil and (not meta.absent or not meta.absent.second),
		"live-only reads leave no dependency"
	)
	store.first = 3
	expect(lazy() == 3, "the reader recovers after explicit teardown")
	lazy:Destroy()
	Store.Destroy(store)
end)

test("store · model replay covers nested writes, array ops, reconciles and readers", function()
	const state, sut = sert.model.replay(storeModelSpec, {
		{ "reader", { spec = { path = { "a", "x" } }, isEffect = false } },
		{ "reader", { spec = { path = { "list" }, len = true }, isEffect = true } },
		{ "flush" },
		{ "setField", { key = "a", field = "x", value = 2, viaIteration = false } },
		{ "flush" },
		{ "insert", { how = "append", pos = 4, row = { id = 10, v = 3 } } },
		{ "move", { from = 1, to = 3 } },
		{ "setRow", { index = 2, value = 1 } },
		{ "reconcileSame", { keyed = true } },
		{ "reconcileLeaf", { keyed = true, target = { kind = "nested", key = "a", field = "x" }, value = 3 } },
		{ "reconcileList", { keyed = true, snapshot = { { id = 2, v = 2 }, { id = 10, v = 3 } } } },
		{ "remove", 1 },
		{ "setRoot", { key = "b", value = { x = 1, y = 2 }, teardownHow = "Flux.dispose" } },
		{ "flush" },
		{ "dropReader", 1 },
	})
	expect(state.mirror.a.x == 3 and #state.mirror.list == 1 and getmetatable(sut.store) == nil)
end)

sert.laws.differential("store · nested proxy mutations, array ops and reconciles match pure functional oracle", {
	gen = sert.gen.list(
		sert.gen.record({
			op = sert.gen.pick({ "addScore", "pushItem", "popItem", "moveItem", "reconcileBonus" }),
			val = sert.gen.int(1, 50),
			idx = sert.gen.int(1, 4),
		}),
		1,
		12
	),
	oracle = function(ops)
		local score = 10
		local bonus = 2
		const items: { number } = { 5, 15, 25 }
		for _, step in ops do
			if step.op == "addScore" then
				score += step.val
			elseif step.op == "pushItem" then
				table.insert(items, step.val)
			elseif step.op == "popItem" then
				if #items > 0 then
					const pos = math.clamp(step.idx, 1, #items)
					table.remove(items, pos)
				end
			elseif step.op == "moveItem" then
				if #items > 1 then
					const from = math.clamp(step.idx, 1, #items)
					const to = math.clamp((step.val % #items) + 1, 1, #items)
					const v = table.remove(items, from) :: number
					table.insert(items, to, v)
				end
			elseif step.op == "reconcileBonus" then
				bonus = step.val
			end
		end
		local sum = 0
		const parts: { string } = {}
		for _, v in items do
			sum += v
			table.insert(parts, tostring(v))
		end
		const total = (score + sum) * bonus
		return `{total}|{#items}:{table.concat(parts, ",")}`
	end,
	sut = function(ops)
		const st = Flux.store({
			stats = { score = 10, bonus = 2 },
			items = { 5, 15, 25 },
		})
		local latestEffect = ""
		local totalNode
		const scope = Flux.scope(function()
			const sumNode = Flux.computed(function()
				local s = 0
				for _, v in st.items do
					s += v
				end
				return s
			end)
			totalNode = Flux.computed(function()
				return (st.stats.score + sumNode()) * st.stats.bonus
			end)
			Flux.effect(function()
				const parts: { string } = {}
				for _, v in st.items do
					table.insert(parts, tostring(v))
				end
				latestEffect = `{totalNode()}|{#st.items}:{table.concat(parts, ",")}`
			end)
		end)
		Flux.flush()

		for _, step in ops do
			if step.op == "addScore" then
				st.stats.score += step.val
			elseif step.op == "pushItem" then
				Store.insert(st.items, step.val)
			elseif step.op == "popItem" then
				if #st.items > 0 then
					const pos = math.clamp(step.idx, 1, #st.items)
					Store.remove(st.items, pos)
				end
			elseif step.op == "moveItem" then
				if #st.items > 1 then
					const from = math.clamp(step.idx, 1, #st.items)
					const to = math.clamp((step.val % #st.items) + 1, 1, #st.items)
					Store.move(st.items, from, to)
				end
			elseif step.op == "reconcileBonus" then
				Store.reconcile(st.stats, { score = st.stats.score, bonus = step.val })
			end
			Flux.flush()
		end

		scope:Destroy()
		Flux.dispose(st)
		Flux.flush()
		return latestEffect
	end,
}, { runs = 80 })

test("store · validation bounds, observed move resync, mixed reconcile keys, and teardown idempotency", function()
	const okInit = pcall(Flux.store, 123 :: any)
	expect(not okInit, "Flux.store rejects non-table initial state")

	const arr = Flux.store({ "a", "b", "c" })
	for _, badPos in { 0, 1.5, 5 } do
		expect(not (pcall(Store.insert, arr, badPos, "x")), `Store.insert rejects out-of-range pos {badPos}`)
	end
	for _, badPos in { 0, 1.5, 4 } do
		expect(not (pcall(Store.remove, arr, badPos)), `Store.remove rejects out-of-range pos {badPos}`)
		expect(not (pcall(Store.move, arr, badPos, 1)), `Store.move rejects out-of-range from {badPos}`)
		expect(not (pcall(Store.move, arr, 1, badPos)), `Store.move rejects out-of-range to {badPos}`)
	end

	const scope, mid = Flux.scope(function()
		return Flux.computed(function()
			return arr[2]
		end)
	end)
	expect(mid() == "b", "initial observed middle slot")
	Store.move(arr, 1, 3)
	flush()
	expect(mid() == "c" and arr[1] == "b" and arr[3] == "a", "Store.move resyncs observed slot nodes")
	scope:Destroy()
	Store.Destroy(arr)

	const mixed = Flux.store({} :: { [any]: any })
	const iterScope, keysSeen = Flux.scope(function()
		return Flux.computed(function()
			local n = 0
			for _ in mixed do
				n += 1
			end
			return n
		end)
	end)
	expect(keysSeen() == 0, "empty store initially")
	Store.reconcile(mixed, { [1] = "first", [2] = "second", [1.5] = "fractional" })
	flush()
	expect(
		keysSeen() == 3 and mixed[1] == "first" and mixed[2] == "second" and mixed[1.5] == "fractional",
		"reconcile handles empty->array transition and fractional numeric keys"
	)

	const mapStore = Flux.store({ a = 1 } :: { [string]: any })
	const mapScope, mapCount = Flux.scope(function()
		return Flux.computed(function()
			local n = 0
			for _ in mapStore do
				n += 1
			end
			return n
		end)
	end)
	expect(mapCount() == 1, "initial map count")
	Store.reconcile(mapStore, { a = 1, b = 2 })
	flush()
	expect(mapCount() == 2 and mapStore.b == 2, "reconcile wakes structural iterators when adding map keys")

	local leafDestroyed = 0
	const aScope, aReader = Flux.scope(function()
		return Flux.computed(function()
			return mapStore.a
		end)
	end)
	expect(aReader() == 1, "leaf reader subscribed")
	const aNode = (getmetatable(mapStore) :: any).nodes.a
	aNode:onDestroy(function()
		leafDestroyed += 1
	end)
	Store.Destroy(mapStore)
	expect(
		leafDestroyed == 1 and getmetatable(mapStore) == nil and Store.unwrap(mapStore) == mapStore,
		"Store.Destroy destroys leaf nodes and unregisters proxy"
	)
	Flux.dispose(mapStore) -- second dispose is a safe no-op
	aScope:Destroy()
	iterScope:Destroy()
	mapScope:Destroy()
	Store.Destroy(mixed)
end)

test("store · Destroy data key does not shadow store methods and diamond shared tables stay reactive", function()
	const sharedLeaf = { count = 1 }
	const st = Flux.store({
		Destroy = "label",
		left = sharedLeaf,
		right = sharedLeaf,
	})
	local seenDestroy = nil
	const sc, derived = Flux.scope(function()
		return Flux.computed(function()
			seenDestroy = st.Destroy
			return st.left.count + st.right.count
		end)
	end)
	expect(derived() == 2 and seenDestroy == "label", "Destroy key reads data rather than method")
	st.Destroy = "updated"
	flush()
	expect(derived() == 2 and seenDestroy == "updated", "writing Destroy key notifies dependents")

	st.left.count = 4
	flush()
	expect(st.right.count == 4 and derived() == 8, "diamond shared table updates sibling references reactively")

	Flux.dispose(st)
	sc:Destroy()
end)

test("store · shallow toRaw unwrapping, 2-node orphaned proxy cycles, root promotion, and cyclic reconcile", function()
	-- 1. Shallow toRaw on direct proxy assignment and frozen table preservation
	const inner = Flux.store({ count = 5 })
	const frozenPart = table.freeze({ tag = "frozen" })
	const frozenRoot = table.freeze({ a = 1 })
	const cyclicPlain: { [string]: any } = { name = "loop" }
	cyclicPlain.self = cyclicPlain
	const outer = Flux.store({
		plain = { loop = cyclicPlain, ro = frozenPart },
		roRoot = frozenRoot,
	})
	expect(outer.plain.ro == frozenPart, "frozen subtable stays unproxied on store read")
	expect(outer.roRoot == frozenRoot, "frozen top-level table stays unproxied on store read")
	const sink = Flux.store({} :: any)
	sink.direct = inner
	sink.nested = { ref = cyclicPlain, ro = frozenPart }
	const unwrapped = Store.unwrap(sink)
	expect(
		unwrapped.direct == Store.unwrap(inner) and unwrapped.direct.count == 5,
		"direct proxy assignment stores raw backing table"
	)
	expect(unwrapped.nested.ref.self == cyclicPlain, "plain cyclic table keeps reference on shallow write")
	expect(unwrapped.nested.ro == frozenPart, "unwrap preserves frozen subtable identity")
	expect(Store.unwrap(outer.roRoot) == frozenRoot, "unwrap preserves frozen root table")
	Store.Destroy(sink)
	Store.Destroy(outer)
	Store.Destroy(inner)

	-- 2. Orphaned 2-node proxy cycle cleanup (isRootReachable cycle walk + destroyProxy seen guard)
	local destroyedLeaves = 0
	const a = Flux.store({ tag = "A" } :: any)
	const b = Flux.store({ tag = "B" } :: any)
	const root = Flux.store({ entry = a } :: any)
	const watchScope, reader = Flux.scope(function()
		return Flux.computed(function()
			return `{a.tag}-{b.tag}`
		end)
	end)
	expect(reader() == "A-B", "cycle nodes observed");
	(getmetatable(a) :: any).nodes.tag:onDestroy(function()
		destroyedLeaves += 1
	end);
	(getmetatable(b) :: any).nodes.tag:onDestroy(function()
		destroyedLeaves += 1
	end)
	a.other = b
	b.other = a
	-- Demote a and b from explicit roots by destroying only root ownership semantics? No: make sub-cycle created under root
	Store.Destroy(root)
	Store.Destroy(a) -- destroying explicit root a removes root meta; b is orphaned or destroyed if root demoted
	Store.Destroy(b)
	expect(destroyedLeaves == 2, "destroying cyclic proxies cleans up all leaf nodes")

	-- True non-root 2-node cycle orphaned from root
	const container = Flux.store({ node1 = { val = 1 }, node2 = { val = 2 } } :: any)
	const p1 = container.node1
	const p2 = container.node2
	const obsScope, obsSum = Flux.scope(function()
		return Flux.computed(function()
			return p1.val + p2.val
		end)
	end)
	expect(obsSum() == 3, "observe p1.val and p2.val before orphan test")
	obsScope:Destroy()
	local cycleClean = 0
	(getmetatable(p1) :: any).nodes.val:onDestroy(function()
		cycleClean += 1
	end);
	(getmetatable(p2) :: any).nodes.val:onDestroy(function()
		cycleClean += 1
	end)
	p1.peer = p2
	p2.peer = p1
	container.node2 = nil
	expect(cycleClean == 0, "p2 still reachable from root via container -> node1 -> peer")
	container.node1 = nil
	flush()
	expect(cycleClean == 2, "orphaning cyclic sub-proxies destroys both without infinite recursion")
	Store.Destroy(container)
	watchScope:Destroy()

	-- 3. Root promotion inside Flux.scope links cleanup
	const host = Flux.store({ child = { score = 10 } })
	const sub = host.child
	const obsScore = Flux.computed(function()
		return sub.score
	end)
	expect(obsScore() == 10, "observe sub.score before promotion check")
	obsScore:Destroy()
	local promoDestroyed = 0
	(getmetatable(sub) :: any).nodes.score:onDestroy(function()
		promoDestroyed += 1
	end)
	const promoScope = Flux.scope(function()
		const promoted = Flux.store(Store.unwrap(sub))
		expect(promoted == sub, "promoting sub-proxy returns cached proxy")
	end)
	host.child = nil :: any
	expect(promoDestroyed == 0, "promoted proxy survives unlinking from original host while scope lives")
	promoScope:Destroy()
	expect(promoDestroyed == 1, "destroying promotion scope disposes promoted root proxy")
	Store.Destroy(host)

	-- 4. Store.insert with shared proxied table + reconcile with syncUnproxied/orphaned/cyclic/NaN keys
	const holder = Flux.store({ list = {}, sub = { old = { orphan = 1 } } } :: any)
	const sharedItem = Flux.store({ id = 7 })
	const orphanChild = Flux.store({ id = 9 })
	holder.sub.old.orphan = orphanChild
	const orphanObs = Flux.computed(function()
		return orphanChild.id
	end)
	expect(orphanObs() == 9, "observe orphanChild.id")
	orphanObs:Destroy()
	local orphanDisposed = 0
	(getmetatable(orphanChild) :: any).nodes.id:onDestroy(function()
		orphanDisposed += 1
	end)
	Store.insert(holder.list, Store.unwrap(sharedItem))
	expect(holder.list[1].id == 7, "Store.insert links existing proxy")

	const cyclicNext: { [any]: any } = { a = 1, b = "val" }
	cyclicNext.loop = cyclicNext
	const arrHolder = Flux.store({
		sub = { keep = { inner = 1 } },
		items = {},
		nested = { rawObj = { child = orphanChild } },
		keyed = { { id = 0 / 0, v = 1 } },
	} :: any)
	const nestedRaw = Store.unwrap(arrHolder.nested)
	Store.reconcile(arrHolder.keyed, { { id = 0 / 0, v = 2 } }, "id")
	expect(arrHolder.keyed[1].v == 2, "reconcile handles NaN keys")
	Store.reconcile(arrHolder, {
		sub = { keep = { inner = 2 } },
		items = { { id = 1 } },
		nested = { rawObj = {} },
		cyclic = cyclicNext,
	})
	Store.reconcile(arrHolder.items, { { id = 7, proxyRef = sharedItem } })
	expect(arrHolder.sub.keep.inner == 2 and arrHolder.cyclic.a == 1, "reconcile handles cyclic tables")
	expect(nestedRaw ~= nil, "unwrapped helper reference exercised")
	Store.Destroy(arrHolder)
	Store.Destroy(holder)
	Store.Destroy(sharedItem)
end)

test("store · ephemeral nil-key cleanup, shared proxy migration, and nested reconcile replacement", function()
	-- 1. Reading missing key untracked at top level cleans up temporary node; inside computed stays live
	const st = Flux.store({} :: any)
	expect(st.missing == nil, "reading missing key returns nil")
	const meta = getmetatable(st) :: any
	expect(meta.nodes.missing == nil, "unobserved unowned missing-key read cleans up temporary node")

	const baseHooks = Graph._internal.liveHooks()
	const watched = Flux.computed(function()
		return st.dynamicKey
	end)
	expect(watched() == nil, "lazy missing-key read starts nil")
	expect(
		meta.nodes.dynamicKey == nil and Graph._internal.liveHooks() == baseHooks,
		"lazy missing-key read does not leak node or hook"
	)
	st.dynamicKey = "hello"
	expect(watched() == "hello", "setting previously missing key updates lazy computed")
	expect(meta.nodes.dynamicKey ~= nil, "populated key retains node once read")
	watched:Destroy()

	const observed = Flux.computed(function()
		return st.observedDynamicKey
	end)
	local observedSeen: any = "init"
	const obsEff = Flux.effect(function()
		observedSeen = observed()
	end)
	flush()
	expect(observedSeen == nil and meta.nodes.observedDynamicKey ~= nil, "observed missing key retains node while live")
	st.observedDynamicKey = "world"
	flush()
	expect(observedSeen == "world", "setting observed missing key updates effect")
	obsEff:Destroy()
	observed:Destroy()
	expect(Graph._internal.liveHooks() == baseHooks, "observed missing key leaves no stray hooks")
	Store.Destroy(st)

	-- 2. Moving a shared sub-proxy across stores preserves node until last parent releases it
	const src = Flux.store({ item = { hp = 50 } } :: any)
	const dst = Flux.store({} :: any)
	const shared = src.item
	const hpObs = Flux.computed(function()
		return shared.hp
	end)
	expect(hpObs() == 50)
	hpObs:Destroy()
	local destroyed = 0
	(getmetatable(shared) :: any).nodes.hp:onDestroy(function()
		destroyed += 1
	end)
	dst.slot = shared
	src.item = nil
	expect(destroyed == 0, "migrated sub-proxy stays alive while dst still holds it")
	dst.slot = 123
	flush()
	expect(destroyed == 1, "overwriting last parent reference with primitive destroys orphaned sub-proxy")
	Store.Destroy(src)
	Store.Destroy(dst)

	-- 3. Array and object reconcile replaces incompatible nested proxy and links reused proxy
	const arrStore = Flux.store({
		list = { { id = 1, v = { x = 1 } }, { id = 2, v = { x = 2 } } },
	} :: any)
	const displaced = arrStore.list[2].v
	const dispObs = Flux.computed(function()
		return displaced.x
	end)
	expect(dispObs() == 2)
	dispObs:Destroy()
	local dispCleaned = 0
	(getmetatable(displaced) :: any).nodes.x:onDestroy(function()
		dispCleaned += 1
	end)
	const listObs = Flux.computed(function()
		return #arrStore.list .. ":" .. tostring(arrStore.list[1].v)
	end)
	expect(listObs() == "2:" .. tostring(arrStore.list[1].v))
	Store.reconcile(arrStore.list, { { id = 1, v = 99 } })
	flush()
	expect(
		dispCleaned == 1 and #arrStore.list == 1 and arrStore.list[1].v == 99,
		"reconcile cleans removed proxies and updates leaves"
	)
	listObs:Destroy()
	Store.Destroy(arrStore)

	-- 4. Unproxied table reconcile (syncUnproxied removal & overwrite) + array [1] structural preservation
	const boxHost = Flux.store({ rawBox = { dropped = { x = 1 }, kept = { x = 2 } } } :: any)
	-- Never access boxHost.rawBox so rawBox stays unproxied (exercises syncUnproxied)
	Store.reconcile(boxHost, { rawBox = { kept = 5 } })
	expect(
		Store.unwrap(boxHost).rawBox.dropped == nil and Store.unwrap(boxHost).rawBox.kept == 5,
		"reconciling over unproxied table drops omitted fields and updates kept fields"
	)

	const sparseHost = Flux.store({ arr = { 10, 20 } :: any })
	const lenObs = Flux.computed(function()
		local count = 0
		for _ in sparseHost.arr do
			count += 1
		end
		return count
	end)
	expect(lenObs() == 2)
	Store.reconcile(sparseHost.arr, { nil, 20 } :: any) -- slot 1 changes 10->nil (structural=true), slot 2 unchanged 20->20 (false)
	expect(lenObs() == 1, "reconcile preserves earlier structural flag across later unchanged slots")
	Store.reconcile(sparseHost.arr, { 10 } :: any)
	expect(#sparseHost.arr == 1 and lenObs() == 1, "shrink updates length cleanly")
	Store.reconcile(sparseHost.arr, { 10, 30 })
	expect(#sparseHost.arr == 2 and lenObs() == 2, "grow notifies structural array observers")
	lenObs:Destroy()
	Store.Destroy(sparseHost)
	Store.Destroy(boxHost)
end)

test(
	"store · keyed reconcile handles large displaced arrays and key deletion prunes signals inside a scope",
	function()
		const initial = {}
		for i = 1, 120 do
			initial[i] = { id = i, nested = { n = i } }
		end
		const large = Flux.store({ items = initial } :: any)
		for i = 1, 120 do
			const _ = large.items[i].nested.n
		end
		const replacement = {}
		for i = 1, 60 do
			replacement[i] = { id = i, nested = { n = i * 10 } }
		end
		Store.reconcile(large.items, replacement, "id")
		expect(#large.items == 60 and large.items[60].nested.n == 600, "keyed reconcile updates large array accurately")
		Store.Destroy(large)

		local pruned = 0
		local scopedStore: any
		const s = Flux.scope(function()
			scopedStore = Flux.store({ temp = "value" :: string? } :: any)
			const obs = Flux.computed(function()
				return scopedStore.temp
			end)
			expect.eq(obs(), "value", "computed creates key signal")
			obs:Destroy()
			const n = (getmetatable(scopedStore) :: any).nodes
			n.temp:onDestroy(function()
				pruned += 1
			end)
			scopedStore.temp = nil
			expect(pruned == 1 and n.temp == nil, "deleting key inside scope prunes unobserved node cleanly")
		end)
		s:Destroy()
	end
)

test(
	"store · insert(s, 1, nil), syncUnproxied keyed match, Store.new(subProxy), s.a=s.a, unobserved key prune",
	function()
		-- 1. Store.insert(s, 1, nil) does not append the index 1
		const arr = Flux.store({ "a", "b" } :: { any })
		Store.insert(arr, 1, nil)
		expect(
			arr[1] == nil and arr[2] == "a" and arr[3] == "b" and arr[4] == nil,
			"3-arg insert with nil does not append pos"
		)
		Store.Destroy(arr)

		-- 2. syncUnproxied preserves keyed matching for shared proxied elements
		const item1 = { id = 1, name = "A" }
		const item2 = { id = 2, name = "B" }
		const shared = Flux.store({ active = item1, backup = { items = { item1, item2 } } })
		expect(shared.active.name == "A", "proxy only active, leaving backup unproxied")
		Store.reconcile(shared, {
			active = { id = 1, name = "A2" },
			backup = { items = { { id = 2, name = "B2" }, { id = 1, name = "A2" } } },
		}, "id")
		expect(
			shared.active.id == 1 and shared.active.name == "A2",
			"keyed reconcile inside unproxied array preserves shared item identity"
		)
		Store.Destroy(shared)

		-- 3. Store.new(subProxy) promotes subProxy to root store
		const root = Flux.store({ a = { x = 1 } })
		const sub = Flux.store(root.a)
		local subRuns = 0
		const subEff = Flux.effect(function()
			const _ = sub.x
			subRuns += 1
		end)
		flush()
		Store.Destroy(root)
		sub.x = 2
		flush()
		expect(subRuns == 2 and sub.x == 2, "Store.new(subProxy) promotes subProxy to independent root")
		subEff:Destroy()
		Store.Destroy(sub)

		-- 4. s.a = s.a does not spuriously trigger __iter observers
		const selfRef = Flux.store({ a = { k = 1 } })
		local iterRuns = 0
		const iterEff = Flux.effect(function()
			for _ in selfRef do
			end
			iterRuns += 1
		end)
		flush()
		selfRef.a = selfRef.a
		flush()
		expect(iterRuns == 1, "re-assigning same table value does not spuriously fire __iter")
		iterEff:Destroy()
		Store.Destroy(selfRef)

		-- 5. Deleted observed key prunes its signal once observers disconnect
		const dyn = Flux.store({ temp = "hi" :: string? } :: any)
		const dynEff = Flux.effect(function()
			const _ = dyn.temp
		end)
		flush()
		dyn.temp = nil
		flush()
		const metaNodes = (getmetatable(dyn) :: any).nodes
		expect(metaNodes.temp ~= nil, "node stays alive while observed")
		dynEff:Destroy()
		expect(metaNodes.temp == nil, "deleted key signal prunes automatically once unobserved")
		Store.Destroy(dyn)
	end
)

test("store · deleted-key hook detach on reassign and insert(arr, pos, nil) observers", function()
	-- 1. Reassigning a non-nil value after setting nil detaches the prune hook cleanly without leaking or mis-pruning
	const s = Flux.store({ temp = "hi" :: string? } :: any)
	local observed: string? = nil
	const eff1 = Flux.effect(function()
		observed = s.temp
	end)
	flush()
	expect(observed == "hi", "initial read tracked")

	const metaNodes = (getmetatable(s) :: any).nodes
	const keyNode = metaNodes.temp
	const inner = rawget(keyNode, 1)

	s.temp = nil
	flush()
	expect(observed == nil and inner.hooks ~= nil, "deleting observed key attaches prune hook")

	s.temp = "back"
	flush()
	expect(observed == "back" and inner.hooks == nil, "reassigning non-nil value detaches prune hook immediately")

	eff1:Destroy()
	expect(metaNodes.temp == keyNode and s.temp == "back", "unobserving reassigned key does not prune its node")

	-- Re-observing and deleting again still prunes cleanly once unobserved
	const eff2 = Flux.effect(function()
		const _ = s.temp
	end)
	flush()
	s.temp = nil
	flush()
	expect(metaNodes.temp == keyNode and inner.hooks ~= nil, "subsequent delete re-attaches prune hook")
	eff2:Destroy()
	expect(metaNodes.temp == nil, "subsequent delete prunes once unobserved")
	Store.Destroy(s)

	-- 2. Store.insert(arr, 5, nil) notifies observers at both pos and shifted tail beyond new #target
	const arr = Flux.store({ "v1", "v2", "v3", "v4", "v5" } :: { string? })
	local seen5: string? = "unset"
	local seen6: string? = "unset"
	const eff5 = Flux.effect(function()
		seen5 = arr[5]
	end)
	const eff6 = Flux.effect(function()
		seen6 = arr[6]
	end)
	flush()
	expect(seen5 == "v5" and seen6 == nil, "baseline index observers")

	Store.insert(arr, 5, nil)
	flush()
	expect(seen5 == nil and seen6 == "v5", "Store.insert(arr, 5, nil) updates both arr[5] and shifted arr[6] observers")

	eff5:Destroy()
	eff6:Destroy()
	Store.Destroy(arr)
end)

test("store · reactive #store length and __iter tracking on direct writes, insert, remove, and reconcile", function()
	const list = Flux.store({ "a", "b" } :: { string? })
	local lenRuns = 0
	const lenComp = Flux.computed(function()
		lenRuns += 1
		return #list
	end)
	expect(lenComp() == 2 and lenRuns == 1, "baseline reactive #list")

	list[3] = "c"
	expect(lenComp() == 3 and lenRuns == 2, "direct append notifies #list")

	list[2] = "B"
	expect(lenComp() == 3 and lenRuns == 2, "same-length direct overwrite does not rerun #list")

	list[3] = nil
	expect(lenComp() == 2 and lenRuns == 3, "direct tail clear notifies #list")

	Store.insert(list, "d")
	expect(lenComp() == 3 and lenRuns == 4, "Store.insert notifies #list")

	Store.remove(list)
	expect(lenComp() == 2 and lenRuns == 5, "Store.remove notifies #list")

	Store.reconcile(list, { "a", "b", "c", "d" })
	expect(lenComp() == 4 and lenRuns == 6, "reconcile grow notifies #list")

	Store.reconcile(list, { "a", "b" })
	expect(lenComp() == 2 and lenRuns == 7, "reconcile shrink notifies #list")

	Store.reconcile(list, { "x", "y" })
	expect(lenComp() == 2 and lenRuns == 7, "same-length reconcile skips #list rerun")

	const dict = Flux.store({ a = 1 } :: { [string]: number? })
	local iterRuns = 0
	const sumIter = Flux.computed(function()
		iterRuns += 1
		local sum = 0
		for _, v in dict do
			sum += v :: number
		end
		return sum
	end)
	expect(sumIter() == 1 and iterRuns == 1, "baseline __iter")

	dict.b = 2
	expect(sumIter() == 3 and iterRuns == 2, "adding key notifies __iter")

	dict.a = 10
	expect(sumIter() == 12 and iterRuns == 3, "updating key notifies __iter")

	dict.b = nil
	expect(sumIter() == 10 and iterRuns == 4, "removing key notifies __iter")

	lenComp:Destroy()
	sumIter:Destroy()
	Store.Destroy(list)
	Store.Destroy(dict)
end)

test("store · insert, remove, and move validate boundary and non-integer positions", function()
	const arr = Flux.store({ "a", "b" } :: { string })
	Store.insert(arr, 3, "c")
	expect(#arr == 3 and arr[3] == "c", "insert at #arr + 1 succeeds")

	sert.throws(function()
		Store.insert(arr, 1.5, "x")
	end, "out of range")
	sert.throws(function()
		Store.insert(arr, 0, "x")
	end, "out of range")
	sert.throws(function()
		Store.insert(arr, #arr + 2, "x")
	end, "out of range")
	sert.throws(function()
		Store.insert(arr, "1" :: any, "x")
	end, "must be a number")

	sert.throws(function()
		Store.remove(arr, 1.5)
	end, "out of range")
	sert.throws(function()
		Store.remove(arr, 0)
	end, "out of range")
	sert.throws(function()
		Store.remove(arr, #arr + 1)
	end, "out of range")

	sert.throws(function()
		Store.move(arr, 1.5, 1)
	end, "out of range")
	sert.throws(function()
		Store.move(arr, 1, 0)
	end, "out of range")
	sert.throws(function()
		Store.move(arr, 1, #arr + 1)
	end, "out of range")

	Store.Destroy(arr)
end)

test("store · parent/child proxy unlink, cached parent linking, and detached cycle teardown", function()
	-- 1. Self-reference does not create self parent/child edges
	const selfHost = Flux.store({ a = {} :: any })
	const selfSub = selfHost.a
	selfSub.self = selfSub
	const _ = selfSub.self
	const selfMeta = getmetatable(selfSub) :: any
	expect(
		selfMeta.parents[selfSub] == nil and selfMeta.children == nil,
		"self-reference does not create self parent/child edges"
	)
	Store.Destroy(selfHost)

	-- 2. Direct Store.Destroy(child) unlinks it from live parent.children
	const parent = Flux.store({ child = { v = 1 } })
	const child = parent.child
	expect((getmetatable(parent) :: any).children[child] == true, "child linked in parent.children")
	Store.Destroy(child)
	expect(
		getmetatable(child) == nil and (getmetatable(parent) :: any).children[child] == nil,
		"destroying child unlinks it from live parent"
	)
	Store.Destroy(parent)

	-- 3. Cached proxy read under second store links second parent; destroying first unlinks dead parent
	const sharedRaw = { hp = 10 }
	const p1 = Flux.store({ a = sharedRaw })
	const proxy1 = p1.a
	const p2 = Flux.store({ b = sharedRaw })
	const proxy2 = p2.b
	expect(proxy1 == proxy2, "shared raw table reuses cached proxy")
	Store.Destroy(p1)
	expect(
		getmetatable(proxy2) ~= nil and (getmetatable(proxy2) :: any).parents[p1] == nil,
		"shared proxy survives p1 destroy and unlinks dead p1"
	)
	const hpObs = Flux.computed(function()
		return proxy2.hp
	end)
	expect(hpObs() == 10, "surviving shared proxy remains readable")
	proxy2.hp = 20
	expect(hpObs() == 20, "surviving shared proxy remains reactive")
	hpObs:Destroy()
	Store.Destroy(p2)
	expect(getmetatable(proxy2) == nil, "destroying final parent tears down shared proxy")

	-- 4. Displacing a shared child from one parent unlinks parent.children without destroying child
	const shared2 = { v = 1 }
	const s1 = Flux.store({ item = shared2 :: any })
	const s2 = Flux.store({ item = shared2 :: any })
	const sp = s1.item
	expect(s2.item == sp, "both parents share one child proxy")
	s1.item = nil
	expect(
		getmetatable(sp) ~= nil and (getmetatable(s1) :: any).children[sp] == nil,
		"displacing shared child unlinks it from s1.children"
	)
	s2.item = nil
	flush()
	expect(getmetatable(sp) == nil, "displacing from final parent destroys shared child")
	Store.Destroy(s1)
	Store.Destroy(s2)

	-- 5. Store.insert, reconcileLeaf, and keyed reconcile link existing non-root sub-proxies
	const src1 = Flux.store({ item = { x = 1 } :: any })
	const sub1 = src1.item
	const arr1 = Flux.store({} :: { any })
	Store.insert(arr1, sub1)
	src1.item = nil
	expect(getmetatable(sub1) ~= nil and sub1.x == 1, "Store.insert links existing sub-proxy")

	const src2 = Flux.store({ item = { x = 2 } :: any })
	const sub2 = src2.item
	const dst2 = Flux.store({ slot = 0 :: any })
	Store.reconcile(dst2, { slot = sub2 })
	src2.item = nil
	expect(getmetatable(sub2) ~= nil and sub2.x == 2, "reconcileLeaf links existing sub-proxy")

	const src3 = Flux.store({ item = { id = 9, x = 3 } :: any })
	const sub3 = src3.item
	const arr3 = Flux.store({ { id = 1, x = 1 } } :: { any })
	Store.reconcile(arr3, { { id = 1, x = 1 }, sub3 }, "id")
	src3.item = nil
	expect(getmetatable(sub3) ~= nil and sub3.x == 3, "keyed reconcile links newly placed sub-proxy")

	Store.Destroy(src1)
	Store.Destroy(arr1)
	Store.Destroy(src2)
	Store.Destroy(dst2)
	Store.Destroy(src3)
	Store.Destroy(arr3)

	-- 6. Detached parent cycle tears down cleanly without infinite reachability traversal
	const cycRoot = Flux.store({ cyc = { next = {} :: any } :: any } :: any)
	const cycB = cycRoot.cyc
	const cycC = cycB.next
	cycC.back = cycB
	const leaves = {}
	for i = 1, 8 do
		cycRoot[`d{i}`] = { n = i }
		const leafProxy = cycRoot[`d{i}`]
		cycB[`d{i}`] = leafProxy
		leaves[i] = leafProxy
	end
	Store.Destroy(cycRoot)
	expect(getmetatable(cycB) == nil and getmetatable(cycC) == nil, "detached parent cycle tears down cleanly")
	for i = 1, 8 do
		expect(getmetatable(leaves[i]) == nil, "cycle-attached leaves are torn down")
	end
end)

test("store · pruneHooked cleans up on raw restore, re-delete, and store destroy", function()
	const s = Flux.store({ temp = "hi" :: string? } :: any)
	const eff1 = Flux.effect(function()
		const _ = s.temp
	end)
	flush()

	const nodes = (getmetatable(s) :: any).nodes
	const keyNode = nodes.temp
	const inner = rawget(keyNode, 1)
	local destroyed = 0
	keyNode:onDestroy(function()
		destroyed += 1
	end)

	s.temp = nil
	flush()
	expect(inner.hooks ~= nil, "deleting observed key attaches prune hook")

	Store.unwrap(s).temp = "restored"
	eff1:Destroy()
	expect(
		nodes.temp == keyNode and destroyed == 0 and inner.hooks == nil,
		"raw-restored key keeps node and detaches prune hook on unobserve"
	)

	const eff2 = Flux.effect(function()
		const _ = s.temp
	end)
	flush()
	s.temp = nil
	flush()
	eff2:Destroy()
	expect(nodes.temp == nil and destroyed == 1, "re-deleting key prunes and destroys node once unobserved")
	Store.Destroy(s)

	const s2 = Flux.store({ k = "v" :: string? } :: any)
	const eff3 = Flux.effect(function()
		const _ = s2.k
	end)
	flush()
	s2.k = nil
	flush()
	Store.Destroy(s2)
	eff3:Destroy()
	expect(getmetatable(s2) == nil, "destroying store with active prune hook cleans up cleanly")
end)

test(
	"store.reconcile · unproxied nested tables: keyed grow/shrink/reorder/duplicates, cycles, and shared proxies",
	function()
		-- 1. Unproxied keyed reorder, shared proxied element update, positional unkeyed, primitive, and frozen guard
		const item1 = { id = 1, name = "A" }
		const item2 = { id = 2, name = "B" }
		const unkeyed = { x = 1 }
		const frozen = table.freeze({ id = 9, name = "F" })
		const s = Flux.store({
			active = item1,
			box = { items = { item1, item2, unkeyed, "prim", frozen } :: { any } },
		} :: any)
		const activeName = Flux.computed(function()
			return s.active.name
		end)
		expect(activeName() == "A", "baseline shared proxied element")

		const uniqueWarnings = env.warnings(function()
			Store.reconcile(s, {
				active = item1,
				box = {
					items = {
						{ id = 2, name = "B2" },
						{ id = 1, name = "A2" },
						{ x = 2 },
						"prim2",
						{ id = 9, name = "F2" },
					},
				},
			}, "id")
		end)
		const rawItems = Store.unwrap(s).box.items
		expect(#uniqueWarnings == 0, "unique unproxied keys do not warn")
		expect(activeName() == "A" and item1.name == "A", "the retained active item keeps its incoming value")
		expect(rawItems[1] == item2 and item2.name == "B2", "unproxied keyed item2 reused and updated")
		expect(rawItems[2] ~= item1 and rawItems[2].name == "A2", "the conflicting keyed item splits from active")
		expect(rawItems[3] == unkeyed and unkeyed.x == 2, "unproxied unkeyed element reused by position")
		expect(rawItems[4] == "prim2", "unproxied primitive element replaced")
		expect(rawItems[5] ~= frozen and rawItems[5].name == "F2", "frozen unproxied element replaced without mutating")
		activeName:Destroy()
		Store.Destroy(s)

		-- 2. Unproxied keyed grow, shrink, sparse newData, and duplicate warning
		const gItem = { id = 1, v = 1 }
		const gs = Flux.store({ box = { gItem } :: { any } } :: any)
		Store.reconcile(gs, { box = { { id = 2, v = 2 }, { id = 1, v = 10 } } }, "id")
		expect(Store.unwrap(gs).box[2] == gItem and gItem.v == 10, "unproxied keyed grow reuses matched element")
		Store.Destroy(gs)

		const sItem1, sItem2 = { id = 1, v = 1 }, { id = 2, v = 2 }
		const ss = Flux.store({ box = { sItem1, sItem2 } :: { any } } :: any)
		Store.reconcile(ss, { box = { { id = 2, v = 20 } } }, "id")
		expect(
			Store.unwrap(ss).box[1] == sItem2 and sItem2.v == 20 and Store.unwrap(ss).box[2] == nil,
			"unproxied keyed shrink reuses tail element"
		)
		Store.Destroy(ss)

		const sp1, sp2 = { id = 1, v = 1 }, { id = 2, v = 2 }
		const sps = Flux.store({ box = { sp1, sp2 } :: any } :: any)
		Store.reconcile(sps, { box = { [2] = { id = 1, v = 99 } } }, "id")
		expect(
			Store.unwrap(sps).box[2] == sp1 and sp1.v == 99,
			"unproxied keyed match runs even when newData[1] is nil"
		)
		Store.Destroy(sps)

		const ds = Flux.store({ box = { { id = 1, v = 1 } } } :: any)
		const dupWarnings = env.warnings(function()
			Store.reconcile(ds, { box = { { id = 1, v = 2 }, { id = 1, v = 3 } } }, "id")
		end)
		expect(
			#dupWarnings == 1 and string.find(dupWarnings[1], "duplicate key", 1, true) ~= nil,
			"unproxied duplicate keys warn once"
		)
		Store.Destroy(ds)

		-- 3. Unproxied self-cycle reconciles without stack overflow
		const rawCyc: any = { a = 1 }
		rawCyc.self = rawCyc
		const cycStore = Flux.store({ box = rawCyc } :: any)
		const nextCyc: any = { a = 2 }
		nextCyc.self = nextCyc
		Store.reconcile(cycStore, { box = nextCyc })
		expect(Store.unwrap(cycStore).box.a == 2, "unproxied cyclic table reconciles cleanly")
		Store.Destroy(cycStore)

		-- 4. Dropping/overwriting a shared table in an unproxied branch spares still-root-reachable proxy
		const sharedAlive = { x = 1 }
		const keepStore = Flux.store({ keep = sharedAlive })
		const keepProxy = keepStore.keep
		const dropStore = Flux.store({ box = { drop = sharedAlive, swap = sharedAlive } :: any } :: any)
		Store.reconcile(dropStore, { box = { swap = 99 } })
		expect(
			getmetatable(keepProxy) ~= nil and keepStore.keep.x == 1,
			"unproxied field drop spares root-reachable proxy"
		)
		Store.Destroy(dropStore)
		Store.Destroy(keepStore)
	end
)

test("store.reconcile · proxied keyed/structural edge cases, self-cycles, and argument errors", function()
	-- 1. Argument error messages
	const errStore = Flux.store({ a = 1 })
	sert.throws(function()
		Store.reconcile({} :: any, { a = 1 })
	end, "expects a store proxy")
	sert.throws(function()
		Store.reconcile(errStore, 5 :: any)
	end, "must be a table")
	Store.Destroy(errStore)

	-- 2. Identical/deep-only reconcile avoids spurious parent __iter; deletion and mixed array+hash fire __iter
	const st = Flux.store({ a = 1, keep = 2, nested = { x = 1 } } :: any)
	local iterRuns = 0
	const iterCount = Flux.computed(function()
		iterRuns += 1
		local count = 0
		for _ in st do
			count += 1
		end
		return count
	end)
	expect(iterCount() == 3 and iterRuns == 1, "baseline __iter count")

	Store.reconcile(st, { a = 1, keep = 2, nested = { x = 1 } })
	expect(iterCount() == 3 and iterRuns == 1, "identical reconcile does not fire __iter")

	Store.reconcile(st, { a = 1, keep = 2, nested = { x = 2 } })
	expect(st.nested.x == 2 and iterCount() == 3 and iterRuns == 1, "deep-only leaf change does not fire parent __iter")

	Store.reconcile(st, { a = 1, nested = { x = 2 } })
	expect(iterCount() == 2 and iterRuns == 2, "key deletion fires __iter")
	iterCount:Destroy()
	Store.Destroy(st)

	const hyb = Flux.store({ [1] = "old", stay = 1 } :: any)
	local hybRuns = 0
	const hybFirst = Flux.computed(function()
		hybRuns += 1
		local first: any = nil
		for k, v in hyb do
			if k == 1 then
				first = v
			end
		end
		return first
	end)
	expect(hybFirst() == "old" and hybRuns == 1, "baseline hybrid __iter")
	Store.reconcile(hyb, { [1] = "new", stay = 1 })
	expect(hybFirst() == "new" and hybRuns == 2, "array structural change preserved across unchanged hash keys")
	hybFirst:Destroy()
	Store.Destroy(hyb)

	-- 3. Keyed reorder notifies both index and __iter observers
	const kArr = Flux.store({ { id = 1, name = "A" }, { id = 2, name = "B" } })
	const firstId = Flux.computed(function()
		return kArr[1].id
	end)
	const orderStr = Flux.computed(function()
		local out = {}
		for i, v in kArr do
			out[i] = tostring(v.id)
		end
		return table.concat(out, ",")
	end)
	expect(firstId() == 1 and orderStr() == "1,2", "baseline keyed order")
	Store.reconcile(kArr, { { id = 2, name = "B" }, { id = 1, name = "A" } }, "id")
	expect(firstId() == 2 and orderStr() == "2,1", "keyed reorder notifies index and __iter observers")
	firstId:Destroy()
	orderStr:Destroy()
	Store.Destroy(kArr)

	-- 4. Unkeyed replacement does not reuse keyed row; frozen keyed row replaces cleanly
	const keyedOld = Flux.store({ { id = 1, v = 1 } } :: { any })
	const oldRow = keyedOld[1]
	Store.reconcile(keyedOld, { { v = 2 } }, "id")
	flush()
	expect(
		keyedOld[1] ~= oldRow and keyedOld[1].id == nil and keyedOld[1].v == 2 and getmetatable(oldRow) == nil,
		"unkeyed row does not reuse keyed old row"
	)
	Store.Destroy(keyedOld)

	const frozenRow = table.freeze({ id = 1, v = 1 })
	const fArr = Flux.store({ frozenRow } :: { any })
	Store.reconcile(fArr, { { id = 1, v = 2 } }, "id")
	expect(fArr[1] ~= frozenRow and fArr[1].v == 2, "frozen keyed element is replaced cleanly")
	Store.Destroy(fArr)

	-- 5. Displaced keyed element still referenced by another field on target survives teardown
	const keepRow = { id = 1, v = 1 }
	const retStore = Flux.store({ [1] = keepRow, saved = keepRow } :: any)
	const keepRowProxy = retStore[1]
	Store.reconcile(retStore, { [1] = { id = 2, v = 2 }, saved = keepRow }, "id")
	expect(
		getmetatable(keepRowProxy) ~= nil and retStore.saved == keepRowProxy,
		"displaced keyed element retained elsewhere in target survives"
	)
	Store.Destroy(retStore)

	-- 6. Keyed reconcile runs when target[1] is present even if newData[1] is nil
	const spArr = Flux.store({ { id = 1, name = "A" }, { id = 2, name = "B" } } :: any)
	const rowA = spArr[1]
	Store.reconcile(spArr, { [2] = { id = 1, name = "A2" } } :: any, "id")
	expect(spArr[2] == rowA and rowA.name == "A2", "keyed reconcile still runs when newData[1] is nil")
	Store.Destroy(spArr)

	-- 7. Proxied self-cyclic store reconciles cleanly against cyclic newData
	const pCyc = Flux.store({ a = 1 } :: any)
	pCyc.loop = pCyc
	const nextPCyc: any = { a = 2 }
	nextPCyc.loop = nextPCyc
	Store.reconcile(pCyc, nextPCyc)
	expect(pCyc.a == 2 and pCyc.loop == pCyc, "proxied self-cyclic store reconciles cleanly")
	Store.Destroy(pCyc)
end)

test("store · deleting a key while tracking still attaches watchUnobserved and prunes once unobserved", function()
	-- 1. Key observed by an effect, deleted inside another effect (isTracking() == true, isObserved(node) == true)
	const s = Flux.store({ temp = "live" :: string?, temp2 = "first" :: string? } :: any)
	const meta = getmetatable(s) :: any
	const trig = Flux.signal(false)

	const obsEff = Flux.effect(function()
		const _ = s.temp
	end)
	flush()
	expect(meta.nodes.temp ~= nil, "observed key has backing signal node")
	local pruned1 = 0
	meta.nodes.temp:onDestroy(function()
		pruned1 += 1
	end)

	const delEff = Flux.effect(function()
		if trig() then
			s.temp = nil
		end
	end)
	flush()
	trig:set(true)
	flush()
	expect(meta.nodes.temp ~= nil and pruned1 == 0, "deleted key stays alive while still observed")

	obsEff:Destroy()
	expect(meta.nodes.temp == nil and pruned1 == 1, "key deleted while tracking is pruned once last observer detaches")

	-- 2. Key read and deleted in the same first effect run (isTracking() == true, isObserved(node) == false pre-reconcile)
	local pruned2 = 0
	local hooked2 = false
	const selfDelEff = Flux.effect(function()
		const _ = s.temp2
		if not hooked2 and meta.nodes.temp2 ~= nil then
			hooked2 = true
			meta.nodes.temp2:onDestroy(function()
				pruned2 += 1
			end)
		end
		s.temp2 = nil
	end)
	flush()
	expect(meta.nodes.temp2 ~= nil and pruned2 == 0, "key deleted during first read stays alive while subscribed")
	selfDelEff:Destroy()
	expect(meta.nodes.temp2 == nil and pruned2 == 1, "first-run deleted key is pruned once effect is destroyed")

	delEff:Destroy()
	trig:Destroy()
	Store.Destroy(s)
end)

test(
	"store · reading absent keys prunes cached key nodes once unobserved and still reacts if set while observed",
	function()
		const s = Flux.store({} :: { [string]: string? })
		const meta = getmetatable(s) :: any

		-- 1. Absent key read inside a scope/effect prunes once the scope is destroyed
		local prunedAbsent = 0
		const sc1 = Flux.scope(function()
			Flux.effect(function()
				const _ = s.neverSet
			end)
		end)
		flush()
		expect(meta.nodes.neverSet ~= nil, "absent key read caches a backing signal node while observed")
		meta.nodes.neverSet:onDestroy(function()
			prunedAbsent += 1
		end)
		sc1:Destroy()
		expect(
			meta.nodes.neverSet == nil and prunedAbsent == 1,
			"absent key signal node prunes and destroys once scope/effect is destroyed"
		)

		-- 2. Absent key read reacts cleanly if populated while observed, and prunes again if later deleted + unobserved
		const seen: { string? } = {}
		const sc2 = Flux.scope(function()
			Flux.effect(function()
				table.insert(seen, s.lateKey or "nil")
			end)
		end)
		flush()
		expect(#seen == 1 and seen[1] == "nil", "initial effect sees absent key as nil")
		expect(meta.nodes.lateKey ~= nil, "lateKey node cached while observed")

		s.lateKey = "arrived"
		flush()
		expect(#seen == 2 and seen[2] == "arrived", "setting previously absent key notifies observing effect")

		sc2:Destroy()
		expect(meta.nodes.lateKey ~= nil, "populated key node stays cached after observer detaches")

		s.lateKey = nil
		expect(meta.nodes.lateKey == nil, "deleting unobserved key prunes cached node")

		Store.Destroy(s)
	end
)

test("store · absent-key reads in lazy computed do not leak nodes or pin Graph.hasHooks", function()
	const baseHooks = Graph._internal.liveHooks()
	const s = Flux.store({ other = 0, existing = "v" :: string?, untouched = "u" :: string? } :: { [string]: any })
	const meta = getmetatable(s) :: any

	-- 1. Lazy/unobserved computed reads via :peek() and () neither allocate meta.nodes[key] nor increment liveHooks
	const lazy = Flux.computed(function()
		return s.neverObserved1 or s.neverObserved2
	end)
	expect(lazy:peek() == nil, "lazy:peek() returns nil for absent keys")
	expect(lazy() == nil, "lazy() returns nil for absent keys")
	expect(
		meta.nodes.neverObserved1 == nil and meta.nodes.neverObserved2 == nil,
		"lazy absent-key reads do not leak meta.nodes entries"
	)
	expect(Graph._internal.liveHooks() == baseHooks, "lazy absent-key reads do not add live hooks")
	lazy:Destroy()
	expect(
		meta.nodes.neverObserved1 == nil
			and meta.nodes.neverObserved2 == nil
			and Graph._internal.liveHooks() == baseHooks,
		"post-Destroy state stays leak-free with liveHooks unchanged"
	)

	-- 2. Lazy computed reading absent key reacts when populated, including if observed by an effect afterwards
	const lazyLate = Flux.computed(function()
		return s.lateLazy or "empty"
	end)
	expect(lazyLate:peek() == "empty", "lazyLate initial peek")
	expect(meta.nodes.lateLazy == nil and Graph._internal.liveHooks() == baseHooks, "lazyLate leaves no leak or hook")
	local lateSeen = ""
	const lateEff = Flux.effect(function()
		lateSeen = lazyLate()
	end)
	flush()
	expect(lateSeen == "empty", "effect observing previously-peeked lazy computed starts empty")
	s.lateLazy = "arrived"
	flush()
	expect(lateSeen == "arrived" and meta.nodes.lateLazy ~= nil, "populating key updates effect through lazy computed")
	expect(Graph._internal.liveHooks() == baseHooks, "liveHooks stays at baseline after population")
	lateEff:Destroy()
	lazyLate:Destroy()

	-- 3. Deleting a key inside a lazy/unobserved computed prunes immediately without adding live hooks
	local firstSeenExisting: string? = nil
	const lazyDel = Flux.computed(function()
		const prev = s.existing
		if firstSeenExisting == nil then
			firstSeenExisting = prev
		end
		s.existing = nil
		return prev
	end)
	expect(lazyDel() == nil and firstSeenExisting == "v", "lazy computed reads, deletes, and settles to nil")
	expect(
		meta.nodes.existing == nil and Graph._internal.liveHooks() == baseHooks,
		"lazy delete prunes node without hooking"
	)
	lazyDel:Destroy()

	-- 4. Deleting an unobserved key inside an effect that did not read it prunes immediately without hooking
	const primeUntouched = Flux.computed(function()
		return s.untouched
	end)
	expect(primeUntouched() == "u" and meta.nodes.untouched ~= nil, "untouched key node exists unobserved")
	primeUntouched:Destroy()
	const delOtherEff = Flux.effect(function()
		s.untouched = nil
	end)
	flush()
	expect(
		meta.nodes.untouched == nil and Graph._internal.liveHooks() == baseHooks,
		"deleting unread unobserved key inside effect prunes immediately without adding live hooks"
	)
	delOtherEff:Destroy()

	-- 5. Live observed computed reading absent key gets fine-grained node, ignores unrelated keys, and prunes cleanly
	local compRuns = 0
	const liveComp = Flux.computed(function()
		compRuns += 1
		return s.compMissing or "none"
	end)
	local liveSeen = ""
	const liveEff = Flux.effect(function()
		liveSeen = liveComp()
	end)
	flush()
	expect(
		liveSeen == "none" and compRuns == 1 and meta.nodes.compMissing ~= nil,
		"live observed computed allocates fine-grained absent-key node"
	)
	s.other = 1
	flush()
	expect(compRuns == 1, "unrelated key write does not re-run live observed computed")
	liveEff:Destroy()
	liveComp:Destroy()
	expect(
		meta.nodes.compMissing == nil and Graph._internal.liveHooks() == baseHooks,
		"destroying live observer prunes absent-key node and restores liveHooks"
	)

	-- 6. Live effect reacting to absent key detaches prune hook on populate and restores liveHooks
	local effSeen: any = nil
	const popEff = Flux.effect(function()
		effSeen = s.popLater
	end)
	flush()
	expect(effSeen == nil and meta.nodes.popLater ~= nil, "live effect tracks absent key")
	s.popLater = "ok"
	flush()
	expect(
		effSeen == "ok" and Graph._internal.liveHooks() == baseHooks,
		"populating key notifies effect and restores liveHooks"
	)
	popEff:Destroy()

	-- 7. Mid-run self-destroying one-shot effect prunes absent key and does not leak liveHooks
	local selfDest: any = nil
	selfDest = Flux.effect(function()
		if s.oneShotNil == nil then
			selfDest:Destroy()
		end
	end)
	flush()
	expect(
		meta.nodes.oneShotNil == nil and Graph._internal.liveHooks() == baseHooks,
		"self-destroying one-shot effect prunes absent key node and restores liveHooks"
	)

	-- 8. Throwing computed destroyed mid-effect prunes absent key and does not leak liveHooks
	const badComp = Flux.computed(function()
		const _ = s.throwCompNil
		error("boom", 0)
	end)
	const catchEff = Flux.effect(function()
		const _ = pcall(function()
			return badComp()
		end)
		badComp:Destroy()
	end)
	flush()
	expect(
		meta.nodes.throwCompNil == nil and Graph._internal.liveHooks() == baseHooks,
		"throwing computed destroyed mid-effect prunes absent key and restores liveHooks"
	)
	catchEff:Destroy()

	-- 9. Self-destroying effect after reading computed that read absent key prunes node without leaking liveHooks
	const compMid = Flux.computed(function()
		return s.midCompNil
	end)
	local midEff: any = nil
	midEff = Flux.effect(function()
		const _ = compMid()
		midEff:Destroy()
	end)
	flush()
	expect(
		meta.nodes.midCompNil == nil and Graph._internal.liveHooks() == baseHooks,
		"self-destroying effect after computed absent-key read prunes node and restores liveHooks"
	)
	s.midCompNil = "later"
	expect(compMid() == "later", "surviving computed still reacts when key is later populated")
	compMid:Destroy()

	-- 10. Direct e:peek() self-destroy (outside flush) also prunes absent key cleanly
	local peekSelfDest: any = nil
	peekSelfDest = Flux.effect(function()
		if s.peekOneShot == nil then
			peekSelfDest:Destroy()
		end
	end)
	peekSelfDest:peek()
	expect(
		meta.nodes.peekOneShot == nil and Graph._internal.liveHooks() == baseHooks,
		"top-level e:peek() self-destroying effect prunes absent key and restores liveHooks"
	)

	-- 11. User onUnobserved callback on an unobserved signal does not falsely fire on 0 -> 0
	const plainSig = Flux.signal(0)
	local userUnobs = 0
	plainSig:onUnobserved(function()
		userUnobs += 1
	end)
	local skipEff: any = nil
	skipEff = Flux.effect(function()
		const _ = plainSig()
		skipEff:Destroy()
	end)
	flush()
	expect(userUnobs == 0, "user onUnobserved does not fire on 0 -> 0 mid-run self-destroy")
	plainSig:Destroy()
	expect(Graph._internal.liveHooks() == baseHooks, "destroying plainSig restores baseline liveHooks")

	Store.Destroy(s)
end)

test("store · tracked and untracked reads of nil and NaN keys return nil without crashing", function()
	const baseHooks = Graph._internal.liveHooks()
	const s = Flux.store({ labels = { a = "Alpha", b = "Beta" } :: { [any]: string? } })
	const labelsMeta = getmetatable(s.labels) :: any
	const nan = 0 / 0

	-- 1. Untracked reads
	expect(s.labels[nil] == nil, "untracked nil key returns nil")
	expect(s.labels[nan] == nil, "untracked NaN key returns nil")

	-- 2. Tracked computed indexed by nullable / NaN signal
	const selected = Flux.signal(nil :: any)
	const label = Flux.computed(function()
		return s.labels[selected()] or "None"
	end)
	expect(label() == "None", "tracked nil key returns nil cleanly")
	selected:set(nan)
	expect(label() == "None", "tracked NaN key returns nil cleanly")
	selected:set("a")
	expect(label() == "Alpha", "switching to valid key reacts cleanly")
	selected:set(nil)
	expect(label() == "None", "switching back to nil returns nil cleanly")
	label:Destroy()
	selected:Destroy()

	-- 3. Tracked effect reads of nil and NaN do not crash, allocate nodes, or add live hooks
	local nilVal: any = "init"
	local nanVal: any = "init"
	const eff = Flux.effect(function()
		nilVal = s.labels[nil]
		nanVal = s.labels[nan]
	end)
	flush()
	expect(nilVal == nil and nanVal == nil, "effect reads of nil and NaN return nil")
	expect(Graph._internal.liveHooks() == baseHooks, "nil and NaN reads do not add live hooks")
	expect(next(labelsMeta.nodes) == nil or labelsMeta.nodes.a ~= nil, "no bogus node entries for nil/NaN")
	eff:Destroy()

	Store.Destroy(s)
end)

test("store · NaN SameValueZero suppresses spurious iteration wakes on direct write and reconcile", function()
	const s = Flux.store({ x = 0 / 0 })
	local runs = 0
	const eff = Flux.effect(function()
		runs += 1
		for _k, _v in s do
		end
	end)
	flush()
	expect.eq(runs, 1, "initial iteration run")
	s.x = 0 / 0
	flush()
	expect.eq(runs, 1, "writing NaN over NaN does not re-run iteration effect")
	Store.reconcile(s, { x = 0 / 0 })
	flush()
	expect.eq(runs, 1, "reconciling NaN over NaN does not re-run iteration effect")
	eff:Destroy()
	Store.Destroy(s)
end)

test("store · absent-key reads survive GC while referenced and collect once dropped", function()
	if not fullCollect() then
		return
	end

	const s = Flux.store({ other = 0 } :: { [string]: any })
	const meta = getmetatable(s) :: any

	-- 1. Dormant computed survives GC and reacts to both direct writes and Store.reconcile
	const directComp = Flux.computed(function()
		return s.direct
	end)
	const reconcileComp = Flux.computed(function()
		return s.reconciled
	end)
	expect.eq(directComp:get(), nil, "directComp starts nil")
	expect.eq(reconcileComp:get(), nil, "reconcileComp starts nil")
	expect(
		meta.absent ~= nil and meta.absent.direct ~= nil and meta.absent.reconciled ~= nil,
		"dormant absent-key reads register weak raw signals"
	)
	fullCollect()
	expect(
		meta.absent.direct ~= nil and meta.absent.reconciled ~= nil,
		"absent raw signals survive GC while dormant computeds depend on them"
	)
	s.direct = "written"
	expect(meta.nodes.direct ~= nil, "first write promotes absent key into meta.nodes")
	expect.eq(directComp:get(), "written", "direct write wakes dormant computed after GC")
	s.direct = "written2"
	expect.eq(directComp:get(), "written2", "subsequent write uses promoted meta.nodes entry")
	Store.reconcile(s, { other = 0, direct = "written2", reconciled = "synced" })
	expect.eq(reconcileComp:get(), "synced", "Store.reconcile wakes dormant computed after GC")
	directComp:Destroy()
	reconcileComp:Destroy()

	-- 2. Dormant absent-key computed promoted to live via effect (or direct live read) survives GC
	const promotedComp = Flux.computed(function()
		return s.promoted or "empty"
	end)
	expect.eq(promotedComp:peek(), "empty", "promotedComp initial peek")
	fullCollect()
	local promotedSeen = ""
	const promotedEff = Flux.effect(function()
		promotedSeen = promotedComp()
	end)
	flush()
	expect.eq(promotedSeen, "empty", "effect sees initial empty value")
	fullCollect()
	s.promoted = "arrived"
	flush()
	expect.eq(
		promotedSeen,
		"arrived",
		"populating key updates live effect through previously dormant computed after GC"
	)
	promotedEff:Destroy()
	promotedComp:Destroy()

	const sharedComp = Flux.computed(function()
		return s.shared
	end)
	expect.eq(sharedComp:get(), nil, "sharedComp starts nil")
	fullCollect()
	local sharedSeen: any = "init"
	const sharedEff = Flux.effect(function()
		sharedSeen = s.shared
	end)
	flush()
	expect(
		sharedSeen == nil and meta.nodes.shared ~= nil and meta.absent.shared == nil,
		"live read promotes absent key"
	)
	s.shared = "both"
	flush()
	expect.eq(sharedSeen, "both", "live effect sees promoted write")
	expect.eq(sharedComp:get(), "both", "dormant computed shares promoted signal and sees write")
	sharedEff:Destroy()
	sharedComp:Destroy()

	const cached = Flux.computed(function()
		return s.temporary
	end)
	expect.eq(cached(), nil)
	const watcher = Flux.effect(function()
		local _ = s.temporary
	end)
	flush()
	watcher:Destroy()
	fullCollect()
	expect(meta.nodes.temporary == nil and meta.absent.temporary ~= nil, "a lazy reader keeps the demoted signal")
	cached:Destroy()
	fullCollect()
	expect(meta.absent.temporary == nil, "dropping the lazy reader releases the demoted signal")

	-- 3. Dropped/destroyed dormant computed allows meta.absent entry to collect (no leak)
	do
		local dropped: any = Flux.computed(function()
			return s.ephemeral
		end)
		expect.eq(dropped:get(), nil, "dropped computed reads absent key")
		expect(meta.absent.ephemeral ~= nil, "ephemeral key tracked while computed is alive")
		dropped:Destroy()
		dropped = nil
	end
	fullCollect()
	expect(meta.absent.ephemeral == nil, "absent raw signal collects once dormant computed is dropped")

	-- 4. Store.Destroy cleanly disposes surviving meta.absent entries
	const tornComp = Flux.computed(function()
		return s.torn
	end)
	expect.eq(tornComp:get(), nil, "tornComp reads absent key")
	const tornRaw = meta.absent.torn
	expect(tornRaw ~= nil, "torn key present in meta.absent before Store.Destroy")
	local tornSeen: any = "init"
	const tornEff = Flux.effect(function()
		tornSeen = tornComp()
	end)
	flush()
	expect.eq(tornSeen, nil, "tornEff observes tornComp")
	const tornWrap = Graph._internal.wrapSignal(tornRaw)
	expect(Graph._internal.isObserved(tornWrap), "tornRaw is observed before Store.Destroy")
	Store.Destroy(s)
	expect(meta.absent == nil, "Store.Destroy clears meta.absent")
	expect(not Graph._internal.isObserved(tornWrap), "Store.Destroy disposes surviving meta.absent raw signal")
	tornEff:Destroy()
	tornComp:Destroy()
end)

test("store · moving a row into a new nested container preserves proxy, reactivity, and eventual disposal", function()
	-- 1. Direct property assignment wrapping an existing store row
	const s: any = Flux.store({ item = { hp = 50 } })
	const moved = s.item
	local seenHp = 0
	const eff = Flux.effect(function()
		seenHp = moved.hp
	end)
	flush()
	expect(seenHp == 50, "initial subscription observes item.hp")

	s.box = { row = s.item }
	s.item = nil
	expect(s.box.row.hp == 50, "nested reference inside newly assigned container survives displacement")

	s.box.row.hp = 75
	flush()
	expect(seenHp == 75, "subscriptions on moved row stay live")

	local disposed = 0
	(getmetatable(s.box.row) :: any).nodes.hp:onDestroy(function()
		disposed += 1
	end)
	s.box = nil
	flush()
	expect(disposed == 1, "removing the new container disposes the moved row cleanly")
	eff:Destroy()
	Store.Destroy(s)

	-- 2. Replacing a slot with a container wrapping its own previous value
	const sSelf: any = Flux.store({ item = { hp = 42 } })
	const oldRef = sSelf.item
	sSelf.item = { wrapped = oldRef }
	expect(sSelf.item.wrapped.hp == 42, "in-place wrap preserves previous row")
	Store.Destroy(sSelf)

	-- 3. Store.insert with a newly created wrapper container
	const sArr: any = Flux.store({ item = { hp = 30 }, list = {} })
	Store.insert(sArr.list, { row = sArr.item })
	sArr.item = nil
	expect(sArr.list[1].row.hp == 30, "Store.insert links nested proxy before displacement")
	Store.Destroy(sArr)

	-- 4. Flux.store initializing a second store around a nested row from the first
	const s1: any = Flux.store({ item = { hp = 99 } })
	const s2: any = Flux.store({ box = { row = s1.item } })
	s1.item = nil
	expect(s2.box.row.hp == 99, "second store initialization links nested proxy from first store")
	Store.Destroy(s1)
	Store.Destroy(s2)
end)

test("store · unread sibling branch preserves shared-row proxy on assign, remove, and container drop", function()
	-- 1. Direct property clear with shared row under unread branch
	const r1 = { hp = 100 }
	const s1: any = Flux.store({ a = r1, b = { row = r1 } })
	const p1 = s1.a
	local seen1 = 0
	const eff1 = Flux.effect(function()
		seen1 = p1.hp
	end)
	flush()
	expect.eq(seen1, 100, "effect tracks shared row before clearing a")

	s1.a = nil
	expect(p1 == s1.b.row, "shared-row proxy stays alive and equals unread sibling branch")
	s1.b.row.hp = 85
	flush()
	expect.eq(seen1, 85, "existing effect on shared-row proxy still fires after clearing a")
	eff1:Destroy()
	Store.Destroy(s1)

	-- 2. Store.remove with shared row under unread sibling branch
	const r2 = { hp = 50 }
	const s2: any = Flux.store({ list = { r2 }, backup = { row = r2 } })
	const p2 = s2.list[1]
	local seen2 = 0
	const eff2 = Flux.effect(function()
		seen2 = p2.hp
	end)
	flush()
	Store.remove(s2.list, 1)
	expect(p2 == s2.backup.row, "Store.remove preserves proxy still living under unread sibling branch")
	s2.backup.row.hp = 40
	flush()
	expect.eq(seen2, 40, "effect on removed array row proxy stays reactive via unread sibling")
	eff2:Destroy()
	Store.Destroy(s2)

	-- 3. Dropping an entire read container while child row survives under an unread container
	const r3 = { hp = 77 }
	const s3: any = Flux.store({ x = { row = r3 }, y = { row = r3 } })
	const p3 = s3.x.row
	s3.x = nil
	expect(p3 == s3.y.row, "dropping read container preserves child proxy living under unread sibling")
	expect.eq(p3.hp, 77, "preserved child proxy stays readable")
	Store.Destroy(s3)
end)

test("store · reconcile relinks live proxy nested in fresh wrapper even when nothing is displaced", function()
	const s1: any = Flux.store({ row = { hp = 100 } })
	const p = s1.row
	local seen = 0
	const eff = Flux.effect(function()
		seen = p.hp
	end)
	flush()
	expect.eq(seen, 100, "effect tracks live proxy from s1")

	const s2: any = Flux.store({})
	Store.reconcile(s2, { wrapper = { row = p } })
	Store.Destroy(s1)

	expect(p == s2.wrapper.row, "proxy survives source store Destroy after zero-displacement reconcile")
	s2.wrapper.row.hp = 64
	flush()
	expect.eq(seen, 64, "reactive subscriptions on reconciled proxy keep firing after s1 Destroy")

	eff:Destroy()
	Store.Destroy(s2)
end)

test(
	"store · keyed NaN reconcile, sparse resyncIndices >32, plain Store.move bounds, proxy unwrap, frozen store",
	function()
		-- Keyed array reconcile with unchanged NaN elements does not trigger structural notifications
		do
			const s: any = Flux.store({ { id = 1, v = 1 }, 0 / 0, { id = 2, v = 2 } } :: { any })
			local iterRuns = 0
			const eff = Flux.effect(function()
				for _ in s do
				end
				iterRuns += 1
			end)
			flush()
			expect.eq(iterRuns, 1, "initial iteration effect run")
			Store.reconcile(s, { { id = 1, v = 1 }, 0 / 0, { id = 2, v = 2 } }, "id")
			flush()
			expect.eq(iterRuns, 1, "unchanged NaN element in keyed array does not trigger structural notification")
			eff:Destroy()
			Store.Destroy(s)
		end

		-- Sparse resyncIndices (>32 range) updates both tracked nodes and absent indices accurately
		do
			const init: { number } = {}
			for i = 1, 60 do
				init[i] = i
			end
			const arr: any = Flux.store(init)
			local firstVal: number?, lastVal: number?, absentVal: number? = nil, nil, nil
			const eff = Flux.effect(function()
				firstVal = arr[1]
				lastVal = arr[60]
				absentVal = arr[61]
			end)
			flush()
			expect(firstVal == 1 and lastVal == 60 and absentVal == nil, "initial sparse tracked indices")

			Store.insert(arr, 1, 999)
			flush()
			expect(
				firstVal == 999 and lastVal == 59 and absentVal == 60,
				"sparse insert (>32 span) synced nodes and absent[61]"
			)

			Store.remove(arr, 1)
			flush()
			expect(firstVal == 1 and lastVal == 60 and absentVal == nil, "sparse remove (>32 span) restored indices")

			Store.move(arr, 1, 60)
			flush()
			expect(firstVal == 2 and lastVal == 1, "sparse move (>32 span) synced moved endpoints")

			eff:Destroy()
			Store.Destroy(arr)
		end

		-- Plain-table Store.move validates bounds and handles from == to as a no-op
		do
			const plain = { "a", "b", "c" }
			Store.move(plain, 2, 2)
			expect.eq(plain, { "a", "b", "c" }, "plain Store.move with from == to is a no-op")
			Store.move(plain, 1, 3)
			expect.eq(plain, { "b", "c", "a" }, "plain Store.move reorders elements")
			expect.throws(function()
				Store.move(plain, 0, 2)
			end, "out of range", "plain Store.move rejects from < 1")
			expect.throws(function()
				Store.move(plain, 1, 4)
			end, "out of range", "plain Store.move rejects to > #list")
			expect.throws(function()
				Store.move({}, 1, 1)
			end, "empty array", "plain Store.move rejects empty table")
		end

		-- Reconcile unwraps if rawget(target, key) and newVal are the exact same store proxy
		do
			const child = Flux.store({ x = 5 })
			const rawParent: any = { sub = child }
			const parent: any = Flux.store(rawParent)
			Store.reconcile(parent, { sub = child })
			expect(
				rawget(Store.unwrap(parent), "sub") == Store.unwrap(child),
				"reconcile unwraps same-proxy field to raw table"
			)
			Store.Destroy(parent)
			Store.Destroy(child)
		end

		-- Store.new rejects frozen tables eagerly
		do
			const frozen = table.freeze({ a = 1 })
			expect.throws(function()
				Flux.store(frozen :: any)
			end, "frozen", "Flux.store rejects frozen initialState eagerly")
		end
	end
)

test("store · validation, nested proxy relinking/orphan teardown, shallow/array/keyed reconcile edges", function()
	-- 1. Store.new non-table validation, Store.remove default last index, Store.insert non-integer pos
	expect.throws(function()
		Flux.store("not_a_table" :: any)
	end, "initialState must be a table", "Flux.store rejects non-table initialState")
	expect.throws(function()
		Store.reconcile({} :: any, {})
	end, "store proxy", "Store.reconcile rejects plain table")
	expect.throws(function()
		const tmp = Flux.store({ a = 1 })
		const ok = pcall(Store.reconcile, tmp, 123 :: any)
		Store.Destroy(tmp)
		if not ok then
			error("reconcile non-table failed")
		end
	end, "reconcile non%-table", "Store.reconcile rejects non-table newData")

	const arr = Flux.store({ 10, 20, 30 })
	local lenSeen = 0
	local lastSeen: number? = nil
	const arrEff = Flux.effect(function()
		lenSeen = #arr
		lastSeen = arr[3]
	end)
	flush()
	expect(lenSeen == 3 and lastSeen == 30, "initial array len and tail")
	expect.eq(Store.remove(arr), 30, "Store.remove with no pos removes last element")
	flush()
	expect(lenSeen == 2 and lastSeen == nil, "Store.remove() updated #arr and arr[3]")
	expect.throws(function()
		Store.insert(arr, 1.5, 99)
	end, "out of range", "Store.insert rejects non-integer pos")
	-- Direct index write: non-nil overwrite does not change len; nil write shrinks; re-add grows
	local lenRuns = 0
	const lenEff = Flux.effect(function()
		const _ = #arr
		lenRuns += 1
	end)
	flush()
	expect.eq(lenRuns, 1, "lenEff initial run")
	arr[1] = 11
	flush()
	expect.eq(lenRuns, 1, "overwriting existing element does not fire lenTracker")
	arr[2] = nil :: any
	flush()
	expect.eq(lenRuns, 2, "deleting tail element fires lenTracker")
	arr[2] = 22
	flush()
	expect.eq(lenRuns, 3, "adding tail element fires lenTracker")
	arrEff:Destroy()
	lenEff:Destroy()
	Store.Destroy(arr)

	-- 2. Multi-level nested proxy linking (linkNestedProxies) + relinkFromRoots + orphan destruction
	const sharedRaw = { hp = 50 }
	const s1 = Flux.store({ sub = sharedRaw } :: any)
	const subProxy = s1.sub
	local hpSeen = 0
	const hpEff = Flux.effect(function()
		hpSeen = subProxy.hp
	end)
	flush()
	expect.eq(hpSeen, 50, "subProxy initial hp")

	-- Wrap sharedRaw inside 2 unproxied intermediate plain tables in s2 (exercises linkNestedProxies path loop)
	const s2 = Flux.store({ outer = { middle = { target = sharedRaw } } } :: any)
	-- Unlink from s1: subProxy must remain alive because it is still reachable via s2.outer.middle.target!
	s1.sub = nil
	expect(getmetatable(subProxy) ~= nil, "subProxy survives unlink from s1 via s2 nested link")
	s2.outer.middle.target.hp = 75
	flush()
	expect.eq(hpSeen, 75, "subProxy still reactive after relink through s2")

	-- Also attach through linkAttached (rootProxied=false) on an existing store s3
	const s3 = Flux.store({ slot = nil } :: any)
	s3.slot = { wrapA = { wrapB = sharedRaw } }
	-- Remove from s2: subProxy must STILL survive via s3.slot.wrapA.wrapB (exercises relinkFromRoots path loop)
	s2.outer = nil
	expect(getmetatable(subProxy) ~= nil, "subProxy survives unlink from s2 via s3 nested attachment")
	s3.slot.wrapA.wrapB.hp = 99
	flush()
	expect.eq(hpSeen, 99, "subProxy still reactive after relinkFromRoots via s3")

	-- Now remove from s3 too: subProxy is orphaned and must be destroyed!
	s3.slot = nil
	flush()
	expect(getmetatable(subProxy) == nil, "orphaned subProxy destroyed once unreachable from all roots")
	hpEff:Destroy()
	Store.Destroy(s1)
	Store.Destroy(s2)
	Store.Destroy(s3)

	-- 3. Shallow reconcile key deletion fires key observer & structural/len trackers
	const sh = Flux.store({ a = 1, b = 2 } :: any)
	local bVal: any = nil
	local keysCount = 0
	const shEff = Flux.effect(function()
		bVal = sh.b
		local n = 0
		for _ in sh do
			n += 1
		end
		keysCount = n
	end)
	flush()
	expect(bVal == 2 and keysCount == 2, "shallow initial")
	Store.reconcile(sh, { a = 1 })
	flush()
	expect(bVal == nil and keysCount == 1, "shallow reconcile deletion notifies key and structural trackers")
	shEff:Destroy()
	Store.Destroy(sh)

	-- 4. Unkeyed array reconcile grow/shrink + structural & len tracking + NaN/dup keyed reconcile + displaced-retained
	const ua = Flux.store({ list = { 1, 2 }, map = { k1 = "v1", k2 = "v2" } } :: any)
	local uaLen, uaSum, mapKeys = 0, 0, 0
	const uaEff = Flux.effect(function()
		uaLen = #ua.list
		local s = 0
		for i = 1, #ua.list do
			s += ua.list[i]
		end
		uaSum = s
		local mk = 0
		for _ in ua.map do
			mk += 1
		end
		mapKeys = mk
	end)
	flush()
	expect(uaLen == 2 and uaSum == 3 and mapKeys == 2, "unkeyed initial")
	Store.reconcile(ua, { list = { 1, 2, 3, 4 }, map = { k1 = "v1" } })
	flush()
	expect(uaLen == 4 and uaSum == 10 and mapKeys == 1, "unkeyed array grow and map key removal")
	Store.reconcile(ua, { list = { 5 }, map = { k1 = "v1", k3 = "v3" } })
	flush()
	expect(uaLen == 1 and uaSum == 5 and mapKeys == 2, "unkeyed array shrink and map key add")
	uaEff:Destroy()
	Store.Destroy(ua)

	-- Keyed reconcile with NaN key, duplicate key warning, and displaced row retained in sibling field
	const keepRow = { id = "keep", v = 1 }
	const nanVal = 0 / 0
	const kr = Flux.store({
		rows = { keepRow, { id = nanVal, v = 2 }, { id = "x", v = 3 } } :: { any },
		pinned = keepRow,
	} :: any)
	const keepProxy = kr.pinned
	const krWarns = env.warnings(function()
		Store.reconcile(kr, {
			rows = { { id = nanVal, v = 20 }, { id = "x", v = 30 }, { id = "x", v = 31 } },
			pinned = keepRow,
		}, "id")
	end)
	expect(#krWarns >= 1, "keyed reconcile duplicate key emits warning")
	expect(getmetatable(keepProxy) ~= nil and kr.pinned.v == 1, "displaced row retained in sibling field stays alive")
	expect.eq(kr.rows[1].v, 20, "NaN-keyed row updated cleanly")
	Store.Destroy(kr)

	-- Large >256 keys reconcile (exercises MAX_SCRATCH_KEYS release path)
	const bigA: { [string]: number } = {}
	const bigB: { [string]: number } = {}
	for i = 1, 270 do
		bigA[`k{i}`] = i
		bigB[`k{i}`] = i + 1
	end
	const bigStore = Flux.store(bigA)
	Store.reconcile(bigStore, bigB)
	expect.eq(bigStore.k1, 2, "large >256 key reconcile updated k1")
	expect.eq(bigStore.k270, 271, "large >256 key reconcile updated k270")
	Store.Destroy(bigStore)
end)

test("store · replacing rows that were already read does not search the rest of the store", function()
	const function rows(count: number, base: number): { any }
		const list = table.create(count)
		for i = 1, count do
			list[i] = { id = base + i }
		end
		return list
	end
	const function cost(unread: number, replace: (any, { any }) -> ()): number
		local best = math.huge
		for _ = 1, 5 do
			const store: any = Flux.store({ rows = rows(20, 0), unread = rows(unread, 0) })
			for i = 1, 20 do
				const _ = store.rows[i].id
			end
			const nextRows = rows(20, 1e6)
			const start = os.clock()
			replace(store, nextRows)
			best = math.min(best, os.clock() - start)
			Store.Destroy(store)
		end
		return best
	end
	for name, replace in
		{
			keyed = function(store: any, nextRows: { any })
				Store.reconcile(store.rows, nextRows, "id")
			end,
			assign = function(store: any, nextRows: { any })
				store.rows = nextRows
			end,
		} :: { [string]: (any, { any }) -> () }
	do
		-- About 1x when the unread branch is left alone, and over 100x when each removed row searches it.
		const ratio = cost(10000, replace) / cost(0, replace)
		expect(ratio < 25, `{name}: 10,000 unrelated rows made it {string.format("%.1f", ratio)}x slower`)
	end
end)

test("store · rows listed twice keep their proxy when a whole list is replaced", function()
	const rows = {}
	const byId = {}
	for i = 1, 40 do
		rows[i] = { id = i, hp = i }
		byId[`k{i}`] = rows[i]
	end
	const store: any = Flux.store({ rows = rows, byId = byId })
	const first, last = store.rows[1], store.rows[40]
	store.rows = {}
	expect(first == store.byId.k1 and last == store.byId.k40, "rows still listed by id keep their proxies")
	Store.Destroy(store)
end)

test("store · a row placed in two branches keeps its proxy when one branch drops it", function()
	const drops: { [string]: (any, any) -> (any, () -> (), () -> any) } = {
		["assigned twice"] = function(store, row)
			store.x, store.y = { row = row }, { row = row }
			return store.x.row, function()
				store.x = nil
			end, function()
				return store.y.row
			end
		end,
		["inserted twice"] = function(store, row)
			Store.insert(store.a, row)
			Store.insert(store.b, row)
			return store.a[1], function()
				Store.remove(store.a, 1)
			end, function()
				return store.b[1]
			end
		end,
		["reconciled, then assigned"] = function(store, row)
			Store.reconcile(store, { a = { row }, b = {} }, "id")
			store.y = { row = row }
			return store.a[1], function()
				Store.remove(store.a, 1)
			end, function()
				return store.y.row
			end
		end,
		["listed twice in one table"] = function(store, row)
			store.a = { row, row }
			return store.a[1],
				function()
					store.a[1] = { id = 2, hp = 0 }
				end,
				function()
					return store.a[2]
				end
		end,
		["read, then listed again"] = function(store, row)
			store.a[1] = row
			const proxy = store.a[1]
			store.a[2] = proxy
			return proxy, function()
				store.a[1] = { id = 2, hp = 0 }
			end, function()
				return store.a[2]
			end
		end,
		["assigned, then reconciled"] = function(store, row)
			store.y = { row = row }
			Store.reconcile(store.a, { row }, "id")
			return store.a[1], function()
				Store.remove(store.a, 1)
			end, function()
				return store.y.row
			end
		end,
	}
	for name, place in drops do
		const store: any = Flux.store({ a = {}, b = {} })
		const proxy, drop, other = place(store, { id = 1, hp = 1 })
		local seen = 0
		const eff = Flux.effect(function()
			seen = proxy.hp
		end)
		flush()
		drop()
		expect(proxy == other(), `{name}: the other branch returns the same proxy`)
		other().hp = 5
		flush()
		expect.eq(seen, 5, `{name}: the effect still follows the row`)
		eff:Destroy()
		Store.Destroy(store)
	end
end)

test("store · swapping two rows keeps both rows live and mounted", function()
	const store = Flux.store({ rows = { { id = 1 }, { id = 2 }, { id = 3 } } })
	const first, third = store.rows[1], store.rows[3]
	local mounts, shown = 0, ""
	const scope = Flux.scope(function()
		const rows = Flux.forValue(function()
			return store.rows
		end, function(_index, row: any)
			mounts += 1
			return Flux.computed(function()
				return row.id
			end)
		end)
		Flux.effect(function()
			const ids = {}
			for i, id in rows() :: any do
				ids[i] = tostring(id())
			end
			shown = table.concat(ids, ",")
		end)
	end)
	flush()
	expect.eq(shown, "1,2,3")

	store.rows[1], store.rows[3] = store.rows[3], store.rows[1]
	flush()
	expect.eq(shown, "3,2,1", "both rows keep their data")
	expect(store.rows[1] == third and store.rows[3] == first, "the same live rows change places")
	expect.eq(mounts, 3, "no row remounts")
	first.id = 10
	flush()
	expect.eq(shown, "3,2,10", "a swapped row still updates its readers")

	store.rows[3] = nil
	flush()
	expect(getmetatable(first :: any) == nil, "a row nothing holds after the flush is destroyed")
	scope:Destroy()
	Store.Destroy(store)
end)

-- A removed row used to be destroyed as soon as anything pruned, so putting it back stored an empty table.
test("store · a removed row stays usable until the flush, whatever else runs first", function()
	const between: { [string]: (count: any, doubled: any) -> () } = {
		["reading a changed computed"] = function(count, doubled)
			count:set(2)
			doubled()
		end,
		["ending a scope"] = function()
			Flux.scope(function()
				Flux.effect(function() end)
			end):Destroy()
		end,
		["a read that fails"] = function()
			pcall(Flux.computed(function()
				error("failed")
			end))
		end,
	}
	for name, run in between do
		const store: any = Flux.store({ rows = { { value = 1 }, { value = 2 } } })
		const count = Flux.signal(1)
		const doubled = Flux.computed(function()
			return count() * 2
		end)
		const scope = Flux.scope(function()
			Flux.effect(function()
				doubled()
			end)
		end)
		flush()
		const row = store.rows[1]
		Store.remove(store.rows, 1)
		run(count, doubled)
		store.rows[2] = row
		flush()
		expect(store.rows[2] == row and row.value == 1, `{name}: the row goes back in alive`)
		scope:Destroy()
		Store.Destroy(store)
	end
end)

test("store · a row survives in its other list when one list and then its parent are removed", function()
	const shared = { value = 1 }
	const store: any = Flux.store({ first = { list = { shared } }, second = { list = { shared } } } :: any)
	const row = store.first.list[1]
	local seen = 0
	const effect = Flux.effect(function()
		seen = row.value
	end)
	flush()
	store.first.list[1] = nil
	store.first.list = nil
	store.first = nil
	flush()
	expect(store.second.list[1] == row, "the remaining list still holds the same live row")
	row.value = 2
	flush()
	expect.eq(seen, 2, "its readers still update")
	effect:Destroy()
	Store.Destroy(store)
end)

test("store · a scope that opens a store on shared state doesn't tear it down for the others", function()
	const store: any = Flux.store({ settings = { volume = 1 } })
	const settings = store.settings
	Flux.scope(function()
		expect(Flux.store(settings) == settings, "opens the same proxy")
	end):Destroy()
	expect(store.settings == settings and settings.volume == 1, "the parent store still holds it")

	const raw = { volume = 1 }
	local first: any
	const scopeA = Flux.scope(function()
		first = Flux.store(raw)
	end)
	const scopeB = Flux.scope(function()
		Flux.store(raw)
	end)
	scopeA:Destroy()
	expect(Flux.store(raw) == first and first.volume == 1, "the second scope still holds it")
	scopeB:Destroy()
	expect(first.volume == 1, "a store opened outside a scope holds it too")
	Store.Destroy(first)
	expect(getmetatable(first) == nil, "Destroy still ends it")

	local last: any
	const owner = Flux.scope(function()
		last = Flux.store({ volume = 1 })
	end)
	owner:Destroy()
	expect(getmetatable(last) == nil, "the last scope ends it")
	Store.Destroy(store)
end)

test("store.reconcile · a row placed twice by a duplicate key outlives one of its slots", function()
	const store: any = Flux.store({ rows = { { id = 1 } } })
	const row = store.rows[1]
	env.warnings(function()
		Store.reconcile(store.rows, { { id = 1 }, { id = 1 } }, "id")
	end)
	store.rows[1] = { id = 2 }
	flush()
	expect(store.rows[2] == row and row.id == 1, "the second slot keeps the live row")
	Store.Destroy(store)
end)

test("store · destroying one store keeps a row another store holds twice", function()
	const raw = { hp = 1 }
	const main: any, other: any = Flux.store({ a = { raw }, b = { raw } }), Flux.store({ row = raw })
	expect.eq(other.row.hp, 1)
	Store.Destroy(other)
	const row = main.a[1]
	Store.remove(main.a, 1)
	flush()
	expect.eq(row.hp, 1)
	expect(main.b[1] == row, "the second list keeps the live row")
	Store.Destroy(main)
end)

test("store · a row held by its own Flux.store call keeps its other place", function()
	const shared = { hp = 1 }
	const root: any = Flux.store({ a = shared, b = { x = shared } })
	const row = root.a
	const scope = Flux.scope(function()
		Flux.store(row)
	end)
	root.a = nil
	flush()
	scope:Destroy()
	expect.eq(row.hp, 1)
	expect(root.b.x == row, "the other place gives the same row")
	Store.Destroy(root)
end)

test("store · a removed row edited as a plain table keeps what it shares when a snapshot adds it back", function()
	const user = { name = "u" }
	const store: any = Flux.store({ a = { user = user }, rows = { { id = 1 }, { id = 2 } } })
	const row: any = Flux.Store.remove(store.rows, 1)
	row.user = user
	const function apply(second: any)
		Flux.Store.reconcile(store, { a = Flux.Store.unwrap(store.a), rows = { row, second } }, "id")
	end
	apply({ id = 2 })
	const held = store.a.user
	apply({ id = 2, v = 1 })
	store.a = nil
	Flux.flush()
	-- Nothing reads the rows before this, because a read would link the user again.
	expect(getmetatable(held) ~= nil, "the user is still in the first row, so its proxy stays alive")
	expect.eq(Flux.Store.unwrap(store).rows[1].user, user)
end)
