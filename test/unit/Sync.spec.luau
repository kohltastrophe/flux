--!nonstrict
const env = if game ~= nil
	then require(game:GetService("ReplicatedStorage"):WaitForChild("Flux.lib"):WaitForChild("env")) :: any
	else require("../lib/env") :: any
const Flux, sert = env.Flux, env.sert

const test = sert.test
const expect = sert
const flush = Flux.flush
const SyncMod = if game ~= nil
	then require(game:GetService("ReplicatedStorage"):WaitForChild("Flux"):WaitForChild("Sync")) :: any
	else require("../../src/Sync") :: any
const create = SyncMod._internal.create

-- A loopback network: one server and `count` clients in this VM. Messages queue per direction (FIFO, like reliable
-- remotes) until `deliver` hands them over, so tests control latency and interleaving.
const function world(count: number)
	const w = { clients = {}, toServer = {}, log = {} }
	-- remote-shaped tables, like the RemoteEvent and UnreliableRemoteEvent the default instance uses
	const function serverRemote(unreliable: boolean)
		return {
			FireClient = function(_, player, ...)
				const entry = table.pack(...)
				entry.to, entry.unreliable = player, unreliable
				table.insert(w.log, entry)
				table.insert(player.inbox, table.pack(...))
			end,
			FireAllClients = function(_, ...)
				const entry = table.pack(...)
				entry.to, entry.unreliable = "all", unreliable
				table.insert(w.log, entry)
				for _, client in w.clients do
					table.insert(client.inbox, table.pack(...))
				end
			end,
		}
	end
	const server, serverInst = create(true, serverRemote(false), serverRemote(true))
	w.server, w.serverInst = server, serverInst

	function w.addClient()
		const client = { Name = `Player{#w.clients + 1}`, inbox = {} }
		client.sync, client.inst = create(false, {
			FireServer = function(_, ...)
				table.insert(w.toServer, table.pack(client, ...))
			end,
		})
		table.insert(w.clients, client)
		return client
	end
	for _ = 1, count do
		w.addClient()
	end

	function w.deliverServer(): boolean
		const message = table.remove(w.toServer, 1)
		if message then
			serverInst:receive(table.unpack(message, 1, message.n))
		end
		return message ~= nil
	end
	function w.deliverClient(client): boolean
		const message = table.remove(client.inbox, 1)
		if message then
			client.inst:receive(table.unpack(message, 1, message.n))
		end
		return message ~= nil
	end
	function w.deliver()
		local busy = true
		while busy do
			busy = w.deliverServer()
			for _, client in w.clients do
				while w.deliverClient(client) do
					busy = true
				end
			end
		end
	end
	-- one network frame: everyone flushes, then everything in flight arrives
	function w.step()
		flush()
		serverInst:flush()
		for _, client in w.clients do
			client.inst:flush()
		end
		w.deliver()
	end
	function w.settle()
		for _ = 1, 4 do
			w.step()
		end
	end
	function w.join(client)
		client.inst:start()
		w.settle()
	end
	function w.joinAll()
		for _, client in w.clients do
			client.inst:start()
		end
		w.settle()
	end
	function w.destroy()
		serverInst:destroy()
		for _, client in w.clients do
			client.inst:destroy()
		end
	end
	return w
end

test("sync · lookups share a read-only view of the typed declaration", function()
	const w = world(0)
	const a = w.server("Gold", 10)
	const view = w.server("Gold")
	expect(view ~= a and w.server.get("Gold") == view and Flux.isNode(view), "cached lookup")
	expect(not pcall(function()
		view:set("wrong")
	end), "lookup cannot write")
	expect(not pcall(function()
		view:update(function()
			return 3
		end)
	end), "lookup cannot update")
	expect(
		(Flux :: any).setter == nil and (Flux :: any).getter == nil,
		"deprecated setter/getter helpers are not exported"
	)
	expect(table.isfrozen(getmetatable(view)), "LookupMT metatable is frozen")
	expect.throws(function()
		view(99)
	end, "Flux.Sync lookups are read%-only", "lookup call-write throws read-only lookup error")
	expect(not pcall(function()
		view:Destroy()
	end), "lookup cannot destroy the signal")
	expect(not pcall(function()
		a(99)
	end), "typed calls cannot write")
	expect((w.server :: any).Gold == nil and w.server.get("Missing") == nil, "__index and .get never auto-mint signals")
	expect(a() == 10 and a:peek() == 10 and Flux.read(a) == 10, "it reads like a signal")
	expect(Flux.isNode(a), "it is a Flux node")
	const lazy = w.server("Later")
	expect(lazy() == nil, "a 1-arg signal starts nil")
	const declared = w.server("Later", 5)
	expect(lazy() == 5, "a later initial applies while nothing wrote it")
	declared:set(7)
	w.server("Later", 99)
	expect(lazy() == 7, "an initial never overwrites a written value")
	a:set(25)
	expect(view() == 25, "the view follows writes")
	const client = w.addClient()
	w.join(client)
	expect(client.sync("Gold")() == 25, "SyncSignal:set replicates to clients")
	w.destroy()
end)

test("sync · ids pack into 1 byte below 256 and 2 bytes after", function()
	const w = world(0)
	local first, last
	for i = 0, 300 do
		w.server(`k{i}`, i)
	end
	const client = w.addClient()
	w.join(client)
	for id, data in w.log[1][1] do
		if data[1] == "k0" then
			first = id
		elseif data[1] == "k300" then
			last = id
		end
	end
	expect(#first == 1 and #last == 2, `ids are {#first} and {#last} bytes`)
	expect(client.sync("k300")() == 300, "the handshake carries every value")
	w.destroy()
end)

test("sync · join syncs current values; client signals made early fill in", function()
	const w = world(1)
	const client = w.clients[1]
	const early = client.sync("Round", "Waiting")
	expect(early() == "Waiting", "a client signal reads its default before joining")
	w.server("Round", "Lobby")
	w.server("Nil", nil)
	w.joinAll()
	expect(early() == "Lobby", "the handshake replaces the default")
	expect(client.sync("Round", "ignored") == early and early() == "Lobby", "a late initial does not clobber")
	w.destroy()
end)

test("sync · server writes coalesce into one batch per frame and reach every client", function()
	const w = world(2)
	const round = w.server("Round", "Lobby")
	const hp = w.server("HP", 100)
	w.joinAll()
	table.clear(w.log)
	round:set("Starting")
	round:set("Fighting")
	hp:set(50)
	hp:set(40)
	w.step()
	expect(#w.log == 1 and w.log[1].to == "all", `one broadcast, got {#w.log}`)
	expect(w.log[1].n == 4, "two ids and two values")
	for _, client in w.clients do
		expect(client.sync("Round")() == "Fighting" and client.sync("HP")() == 40, "each client has the last values")
	end
	table.clear(w.log)
	w.step()
	expect(#w.log == 0, "an idle frame sends nothing")
	w.destroy()
end)

test("sync · nil writes replicate", function()
	const w = world(1)
	const target = w.server("Target", "a")
	w.joinAll()
	target:set(nil)
	w.step()
	expect(w.clients[1].sync("Target")() == nil, "the client sees nil")
	w.destroy()
end)

test("sync · a table changed in place replicates with :update()", function()
	const w = world(1)
	const items = w.server("Items", { "Sword" })
	w.joinAll()
	table.clear(w.log)
	table.insert(items:peek(), "Shield")
	items:update()
	w.step()
	-- the loopback hands the client the same table, so check that it was sent
	expect(#w.log == 1 and w.log[1][2] == items:peek(), "the mutated table is sent")
	w.destroy()
end)

test("sync · new keys created after join are announced", function()
	const w = world(1)
	w.joinAll()
	const client = w.clients[1]
	const waiting = client.sync("Later")
	w.server("Later", 3)
	w.step()
	expect(waiting() == 3, "the client signal links and takes the value")
	w.destroy()
end)

test("sync · reactive on the client: computeds and effects follow remote updates", function()
	const w = world(1)
	const score = w.server("Score", 1)
	w.joinAll()
	const local_ = w.clients[1].sync("Score")
	const doubled = Flux.computed(function()
		return local_() * 2
	end)
	const seen = {}
	const e = Flux.effect(function()
		table.insert(seen, doubled())
	end)
	flush()
	score:set(5)
	w.step()
	flush()
	expect(seen[#seen] == 10 and #seen == 2, `effect saw {table.concat(seen, ",")}`)
	e:Destroy()
	w.destroy()
end)

test("sync · per-player values reach only their player; clear falls back", function()
	const w = world(2)
	const coins = w.server("Coins", 0)
	w.joinAll()
	const a, b = w.clients[1], w.clients[2]
	const aCoins, bCoins = a.sync("Coins", nil), b.sync("Coins", nil)
	const mine = coins:of(a)
	expect(coins:of(a) == mine and mine() == 0, "one node per player, seeded from the shared value")
	mine:set(250)
	w.step()
	expect(aCoins() == 250 and bCoins() == 0, "only player 1 sees 250")
	coins:set(10)
	w.step()
	expect(aCoins() == 250 and bCoins() == 10, "a shared write skips players with their own value")
	coins:clear(a)
	w.step()
	expect(aCoins() == 10, "clearing falls back to the shared value")
	expect(aCoins:of(a) == aCoins, "on a client :of is the signal itself")
	aCoins:clear(a)
	expect(aCoins() == 10, "on a client :clear does nothing")
	w.destroy()
end)

test("sync · a per-player value made after a shared write in the same frame reaches its player", function()
	const w = world(2)
	const coins = w.server("Coins", 0)
	w.joinAll()
	const a, b = w.clients[1], w.clients[2]
	coins:set(10)
	const mine = coins:of(a) -- seeded with 10, which a has not been sent yet
	coins:set(20)
	w.step()
	expect(mine() == 10 and a.sync("Coins")() == 10, `player 1 sees its own 10, got {a.sync("Coins")()}`)
	expect(b.sync("Coins")() == 20, "player 2 sees the shared value")
	w.destroy()
end)

test("sync · per-player state joins correctly and is dropped on leave", function()
	const w = world(1)
	const coins = w.server("Coins", 0)
	const client = w.clients[1]
	const own = coins:of(client)
	own:set(42)
	w.join(client)
	expect(client.sync("Coins")() == 42, "the handshake uses the player's own value")
	w.serverInst:playerRemoving(client)
	expect(own() == nil, "the per-player node is destroyed")
	const ok, err = pcall(coins.of, coins, client)
	expect(not ok and string.find(err, "left", 1, true) ~= nil, "a player who left has no per-player value")
	client.inst:start()
	w.settle()
	expect(next(w.serverInst.received) == nil, "a hello from a player who left is ignored")
	w.destroy()
end)

test("sync · ready is true on the server and turns true on a client after the handshake", function()
	const w = world(1)
	const client = w.clients[1]
	expect(w.server.ready() == true, "the server is always ready")
	expect(client.sync.ready() == false, "a client waits for the handshake")
	const seen = {}
	const e = Flux.effect(function()
		table.insert(seen, client.sync.ready())
	end)
	flush()
	w.joinAll()
	flush()
	expect(client.sync.ready() == true and #seen == 2, "the handshake flips ready once")
	e:Destroy()
	w.destroy()
end)

test("sync · server-only by default: client writes roll back", function()
	const w = world(1)
	const gold = w.server("Gold", 100)
	w.joinAll()
	const mine = w.clients[1].sync("Gold", nil)
	mine:set(999999)
	expect(mine() == 999999, "the write is optimistic")
	w.settle()
	expect(gold() == 100 and mine() == 100, "the server ignores it and corrects the client")
	w.destroy()
end)

test("sync · validator accepts, rejects and sanitizes (global opt-in)", function()
	const w = world(2)
	const volume = w.server("Volume", 5, function(_, value)
		if type(value) ~= "number" then
			return false
		end
		return true, math.clamp(value, 0, 10)
	end, "global")
	w.joinAll()
	const a, b = w.clients[1], w.clients[2]
	a.sync("Volume", nil):set(7)
	w.settle()
	expect(volume() == 7 and b.sync("Volume")() == 7, "accepted writes go shared when scope is global")
	a.sync("Volume", nil):set("loud")
	w.settle()
	expect(volume() == 7 and a.sync("Volume")() == 7, "a rejected write rolls back")
	a.sync("Volume", nil):set(50)
	w.settle()
	expect(
		volume() == 10 and a.sync("Volume")() == 10 and b.sync("Volume")() == 10,
		"a sanitized write corrects the sender"
	)
	w.destroy()
end)

test("sync · accepted writes default to per-player without leaking globally and do not echo", function()
	const w = world(2)
	const theme = w.server("Theme", "Dark", function(_, value)
		return value == "Dark" or value == "Light"
	end)
	w.joinAll()
	const a, b = w.clients[1], w.clients[2]
	table.clear(w.log)
	a.sync("Theme", nil):set("Light")
	w.settle()
	expect(theme:of(a)() == "Light" and theme() == "Dark", "stored on the sender's own value even with no prior :of")
	expect(b.sync("Theme")() == "Dark", "other players are unaffected")
	for _, entry in w.log do
		if entry.to == a then
			expect(entry.n == 1, "the sender only gets an ack, not its value back")
		end
	end
	w.destroy()
end)

test("sync · validators may write the signal directly", function()
	const w = world(1)
	local name
	name = w.server("Name", "", function(player, value)
		name:of(player):set(`[{player.Name}] {value}`)
		return false
	end)
	local clamped
	clamped = w.server("Clamped", 10, function(_, value)
		if type(value) ~= "number" then
			return false
		end
		clamped:set(math.clamp(value, 0, 10))
		return true
	end, "global")
	local perPlayerClamp
	perPlayerClamp = w.server("PerPlayerClamp", 10, function(player, value)
		if type(value) ~= "number" then
			return false
		end
		perPlayerClamp:of(player):set(math.clamp(value, 0, 10))
		return true
	end)
	local clearedNoOp
	clearedNoOp = w.server("ClearedNoOp", 10, function(player, _value)
		clearedNoOp:clear(player)
		return true
	end)
	w.joinAll()
	const client = w.clients[1]
	perPlayerClamp:of(client):set(10)
	w.settle()
	const mine = client.sync("Name", nil)
	mine:set("hi")
	client.sync("Clamped", nil):set(50)
	client.sync("PerPlayerClamp", nil):set(50)
	client.sync("ClearedNoOp", nil):set(99)
	w.settle()
	expect(mine() == "[Player1] hi", `the client sees the server's value, got {mine()}`)
	expect(
		clamped() == 10 and client.sync("Clamped")() == 10,
		`direct no-op clamp overrides return true, got server={clamped()} client={client.sync("Clamped")()}`
	)
	expect(
		perPlayerClamp:of(client)() == 10 and client.sync("PerPlayerClamp")() == 10,
		`direct per-player no-op clamp overrides return true, got server={perPlayerClamp:of(client)()} client={client.sync(
			"PerPlayerClamp"
		)()}`
	)
	expect(
		clearedNoOp() == 10 and client.sync("ClearedNoOp")() == 10,
		`direct no-op :clear(player) suppresses fallback write, got server={clearedNoOp()} client={client.sync(
			"ClearedNoOp"
		)()}`
	)
	w.destroy()
end)

test("sync · a validator error warns and rolls back", function()
	const w = world(1)
	const value = w.server("V", 1, function()
		error("boom")
	end)
	w.joinAll()
	const messages = env.warnings(function()
		w.clients[1].sync("V", nil):set(2)
		w.settle()
	end)
	expect(value() == 1 and w.clients[1].sync("V")() == 1, "rolled back")
	expect(#messages == 1 and string.find(messages[1], "boom", 1, true) ~= nil, "warned once")
	w.destroy()
end)

test("sync · a validator that yields rejects the write and warns once", function()
	const w = world(1)
	const value = w.server("V", 1, function()
		coroutine.yield()
		return true
	end)
	w.joinAll()
	const mine = w.clients[1].sync("V", nil)
	const messages = env.warnings(function()
		mine:set(2)
		w.settle()
		mine:set(3)
		w.settle()
	end)
	expect(value() == 1 and mine() == 1, "both writes rolled back")
	expect(#messages == 1 and string.find(messages[1], "yield", 1, true) ~= nil, "warned once")
	w.destroy()
end)

test("sync · writes before joining are sent once linked", function()
	const w = world(1)
	const ready = w.server("Ready", false, function()
		return true
	end, "global")
	const client = w.clients[1]
	client.sync("Ready", nil):set(true)
	w.join(client)
	expect(ready() == true and client.sync("Ready")() == true, "the queued write reached the server")
	w.destroy()
end)

test("sync · a stale rollback never clobbers a newer accepted write", function()
	const w = world(1)
	const n = w.server("N", 0, function(_, value)
		return value ~= 1
	end)
	w.joinAll()
	const client = w.clients[1]
	const mine = client.sync("N", nil)
	mine:set(1) -- will be rejected
	client.inst:flush()
	mine:set(2) -- will be accepted, with no echo
	client.inst:flush()
	w.deliverServer() -- server rejects 1
	w.serverInst:flush() -- correction (0) heads to the client
	w.deliverServer() -- server accepts 2
	w.serverInst:flush()
	w.deliver()
	expect(n:of(client)() == 2 and mine() == 2, `server {n:of(client)()}, client {mine()}`)
	w.destroy()
end)

test("sync · unreliable signals use the unreliable transport", function()
	const w = world(1)
	const pos = w.server("Pos", 0):unreliable()
	w.joinAll()
	table.clear(w.log)
	pos:set(5)
	w.step()
	expect(#w.log == 1 and w.log[1].unreliable == true, "sent unreliably")
	expect(w.clients[1].sync("Pos")() == 5, "and applied")
	pos:unreliable(false)
	table.clear(w.log)
	pos:set(6)
	w.step()
	expect(w.log[1].unreliable == false, "switched back to reliable")
	w.destroy()
end)

test("sync · the Flux frame flushes Sync instances", function()
	const w = world(1)
	const value = w.server("Frame", 0)
	w.joinAll()
	value:set(9)
	w.server.flush()
	expect(#w.clients[1].inbox == 1, "a namespace's flush sends now")
	w.clients[1].inbox = {}
	value:set(10)
	const arrived = env.frames(function()
		w.deliver()
		return w.clients[1].sync("Frame")() == 10
	end, 10)
	expect(arrived, "the frame step flushed the server")
	w.destroy()
end)

test("sync · untrusted messages are ignored", function()
	const w = world(1)
	const value = w.server("Safe", 1, function()
		return true
	end)
	w.joinAll()
	const client = w.clients[1]
	w.serverInst:receive(client, {}, 1, "\255\255", 2, nil, 3)
	w.serverInst:receive({ Name = "Stranger" }, "\0", 5)
	expect(value() == 1, "bad ids and players that never joined change nothing")
	w.destroy()
end)

const function validateSyncV(_, v): (boolean, number?)
	if type(v) ~= "number" or v % 5 == 0 then
		return false
	end
	return true, math.min(v, 39)
end

const function validServerInt(g: any): number
	local v = g:int(1, 38)
	if v % 5 == 0 then
		v += 1
	end
	return v
end

const FluxSyncSpec = sert.sim.spec({
	name = "FluxSync",
	init = function()
		return {
			v = 1,
			other = "a",
			hasOwn = false,
			own = {},
			expectedOverrides = {},
		}
	end,
	project = function(sut: any)
		const own = {}
		const rawOwn = sut.value._own
		if rawOwn ~= nil then
			for idx, client in sut.players do
				const node = rawOwn[client]
				if node ~= nil then
					own[idx] = node:peek()
				end
			end
		end
		return {
			v = sut.value:peek(),
			other = sut.other:peek(),
			hasOwn = rawOwn ~= nil,
			own = own,
			expectedOverrides = table.clone(sut.expectedOverrides),
		}
	end,
	commands = {
		serverWriteV = {
			args = { 1, 2, 6, 14, 28, 39 },
			next = function(state, val)
				state.expectedOverrides = table.clone(state.own)
				state.v = val
			end,
		},
		serverWritePlayerV = {
			args = {
				{ player = 1, value = 2 },
				{ player = 2, value = 7 },
				{ player = 3, value = 19 },
			},
			next = function(state, arg)
				state.hasOwn = true
				state.own[arg.player] = arg.value
				state.expectedOverrides[arg.player] = arg.value
			end,
		},
		serverClearPlayerV = {
			args = { 1, 2, 3 },
			next = function(state, idx)
				state.own[idx] = nil
				state.expectedOverrides[idx] = nil
			end,
		},
		clientWriteV = {
			args = {
				{ player = 1, value = 5 },
				{ player = 1, value = 12 },
				{ player = 2, value = 45 },
			},
			next = function() end,
		},
		serverWriteOther = {
			args = { "a", "b", "c" },
			next = function(state, val)
				state.other = val
			end,
		},
		touchPlayerV = {
			args = { 1, 2, 3 },
			next = function(state, idx)
				state.hasOwn = true
				if state.own[idx] == nil then
					state.own[idx] = state.v
				end
				state.expectedOverrides[idx] = state.own[idx]
			end,
		},
		flushServer = {
			next = function() end,
		},
		flushClient = {
			args = { 1, 2, 3 },
			next = function() end,
		},
		deliverServer = {
			args = {
				{ joined = false, hasValue = false, player = 1, value = 0 },
				{ joined = true, hasValue = true, player = 1, value = 5 },
				{ joined = true, hasValue = true, player = 1, value = 12 },
				{ joined = true, hasValue = true, player = 2, value = 45 },
			},
			next = function(state, arg, result)
				const packet = if result ~= nil then result else arg
				if packet ~= nil and packet.joined and packet.hasValue then
					const ok, sanitized = validateSyncV(nil, packet.value)
					if ok and sanitized ~= nil then
						if state.hasOwn then
							state.own[packet.player] = sanitized
							state.expectedOverrides[packet.player] = sanitized
						else
							state.v = sanitized
						end
					end
				end
			end,
		},
		deliverClient = {
			args = { 1, 2, 3 },
			next = function() end,
		},
	},
	invariants = {
		neverUnvalidatedServerValue = function(state)
			sert(state.v % 5 ~= 0 and state.v <= 40, "server V never holds unvalidated value")
			for _, v in state.own do
				sert(v % 5 ~= 0 and v <= 40, "per-player override never holds unvalidated value")
			end
		end,
		sharedWriteNeverClobbersOverride = function(state)
			for idx, expected in state.expectedOverrides do
				sert.eq(state.own[idx], expected, `shared write never clobbers player {idx} override`)
			end
		end,
		authoritativeStateValid = function(state, sut)
			sert(state.v >= 1 and state.v <= 39 and state.v % 5 ~= 0, "server V stays sanitized")
			sert(state.other == "a" or state.other == "b" or state.other == "c", "server Other stays valid")
			if sut ~= nil then
				sert.eq(sut.value:peek(), state.v, "sut.value matches spec state.v")
				sert.eq(sut.other:peek(), state.other, "sut.other matches spec state.other")
			end
		end,
	},
})

test("sync · pure state specification holds", function()
	sert.sim.check(FluxSyncSpec, {
		maxStates = 200,
		maxDepth = 6,
	})
end)

const syncModelSpec = {
	init = function()
		return {
			pub = 1,
			map = { a = 1, b = 1 },
			priv = { [1] = nil :: number?, [2] = nil :: number?, [3] = nil :: number? },
			privHistory = { [1] = { [0] = true }, [2] = { [0] = true }, [3] = { [0] = true } },
			aim = 0,
			joined = { [1] = true, [2] = true, [3] = false },
			pendingAllowed = { [1] = false, [2] = false, [3] = false },
			lastRejected = { [1] = nil :: number?, [2] = nil :: number?, [3] = nil :: number? },
			converged = false,
		}
	end,
	setup = function()
		const simWorld = sert.sim.new({ mode = "manual", faults = "none" })
		const srv = simWorld:server()
		const srvEnv = srv:env()
		const c1 = srv:client(101)
		const c2 = srv:client(102)
		const c3 = srv:client(103)

		const srvRep = srvEnv.game:GetService("ReplicatedStorage")
		const srvReliable = srvEnv.Instance.new("RemoteEvent", srvRep)
		srvReliable.Name = "SyncEvent"
		const srvUnreliable = srvEnv.Instance.new("UnreliableRemoteEvent", srvRep)
		srvUnreliable.Name = "SyncUnreliable"

		const serverSync, serverInst = create(true, srvReliable, srvUnreliable)
		srvReliable.OnServerEvent:Connect(function(player, ...)
			serverInst:receive(player, ...)
		end)
		srvEnv.game:GetService("Players").PlayerRemoving:Connect(function(player)
			serverInst:playerRemoving(player)
		end)

		const pub = serverSync("Public", 1, validateSyncV, "global")
		const map = serverSync("Map", { a = 1, b = 1 })
		const priv = serverSync("Private", 0)
		const aim = serverSync("Aim", 0):unreliable()

		const srvPlayers = srvEnv.game:GetService("Players")
		const peers = {}
		for idx, simClient in { c1, c2, c3 } do
			const cEnv = simClient:env()
			const rep = cEnv.game:GetService("ReplicatedStorage")
			const rel = rep:FindFirstChild("SyncEvent")
			const unrel = rep:FindFirstChild("SyncUnreliable")
			const cSync, cInst = create(false, rel, unrel)
			rel.OnClientEvent:Connect(function(...)
				cInst:receive(...)
			end)
			unrel.OnClientEvent:Connect(function(...)
				cInst:receive(...)
			end)
			const userId = 100 + idx
			const srvPlayer = srvPlayers:GetPlayerByUserId(userId)
			peers[idx] = {
				idx = idx,
				userId = userId,
				simClient = simClient,
				srvPlayer = srvPlayer,
				sync = cSync,
				inst = cInst,
				pub = cSync("Public", 0),
				map = cSync("Map", { a = 0, b = 0 }),
				priv = cSync("Private", 0),
				aim = cSync("Aim", 0),
			}
		end

		peers[1].inst:start()
		peers[2].inst:start()
		simWorld:step()

		return {
			simWorld = simWorld,
			srv = srv,
			serverSync = serverSync,
			serverInst = serverInst,
			pub = pub,
			map = map,
			priv = priv,
			aim = aim,
			peers = peers,
		}
	end,
	teardown = function(sut)
		sut.serverInst:destroy()
		for _, peer in sut.peers do
			peer.inst:destroy()
		end
	end,
	commands = {
		ServerSetPublic = {
			gen = function(_state, g)
				return {
					pub = validServerInt(g),
					aim = g:int(1, 50),
				}
			end,
			run = function(sut, arg)
				sut.pub:set(arg.pub)
				sut.aim:set(arg.aim)
			end,
			next = function(state, arg)
				state.pub = arg.pub
				state.aim = arg.aim
				state.converged = false
			end,
		},
		ServerUpdateMap = {
			gen = function(_state, g)
				return {
					key = g:pick({ "a", "b" }),
					val = g:int(1, 30),
				}
			end,
			run = function(sut, arg)
				const cur = sut.map:peek()
				cur[arg.key] = arg.val
				sut.map:update()
			end,
			next = function(state, arg)
				state.map[arg.key] = arg.val
				state.converged = false
			end,
		},
		ServerSetPrivate = {
			gen = function(_state, g)
				const peer = g:int(1, 3)
				return {
					peer = peer,
					clear = g:bool(0.25),
					val = peer * 100 + g:int(1, 30),
				}
			end,
			run = function(sut, arg)
				const srvPlayer = sut.peers[arg.peer].srvPlayer
				if arg.clear then
					sut.priv:clear(srvPlayer)
				else
					sut.priv:of(srvPlayer):set(arg.val)
				end
			end,
			next = function(state, arg)
				state.priv[arg.peer] = if arg.clear then nil else arg.val
				if not arg.clear then
					state.privHistory[arg.peer][arg.val] = true
				end
				state.converged = false
			end,
		},
		ClientPatchAllowed = {
			gen = function(_state, g)
				return {
					peer = g:int(1, 3),
					val = validServerInt(g) + g:pick({ 0, 20 }),
				}
			end,
			run = function(sut, arg)
				sut.peers[arg.peer].pub:set(arg.val)
			end,
			next = function(state, arg)
				const peer = arg.peer
				if state.joined[peer] then
					state.pendingAllowed[peer] = true
				end
				state.lastRejected[peer] = nil
				state.converged = false
			end,
		},
		ClientPatchRejected = {
			gen = function(_state, g)
				return {
					peer = g:int(1, 3),
					val = g:int(1, 10) * 5,
				}
			end,
			run = function(sut, arg)
				sut.peers[arg.peer].pub:set(arg.val)
			end,
			next = function(state, arg)
				const peer = arg.peer
				state.lastRejected[peer] = arg.val
				state.converged = false
			end,
		},
		FlushFrame = {
			gen = function(_state, g)
				return g:pick({ "step", "settle" })
			end,
			run = function(sut, mode)
				if mode == "settle" then
					sut.simWorld.faults.drop = 0
				end
				sut.serverInst:flush()
				for _, peer in sut.peers do
					peer.inst:flush()
				end
				if mode == "settle" then
					for _, peer in sut.peers do
						if not peer.inst.joined then
							peer.inst:start()
						end
					end
					for _ = 1, 4 do
						sut.serverInst:flush()
						for _, peer in sut.peers do
							peer.inst:flush()
						end
						sut.simWorld:step()
					end
				end
				return sut.pub:peek()
			end,
			next = function(state, mode, pubVal)
				if mode == "settle" then
					for idx = 1, 3 do
						state.joined[idx] = true
						state.pendingAllowed[idx] = false
					end
					if pubVal ~= nil then
						state.pub = pubVal
					end
					state.converged = true
				else
					state.converged = false
				end
			end,
		},
		DeliverOrDropPacket = {
			gen = function(_state, g)
				return {
					dropUnreliable = g:bool(0.5),
					advance = g:bool(0.75),
				}
			end,
			run = function(sut, arg)
				sut.simWorld.faults.drop = if arg.dropUnreliable then 1 else 0
				if arg.advance then
					sut.simWorld:step()
				else
					sut.simWorld.scheduler:drain()
				end
				return sut.pub:peek()
			end,
			next = function(state, _, pubVal)
				if pubVal ~= nil then
					state.pub = pubVal
				end
				state.converged = false
			end,
		},
		JoinLateClient = {
			run = function(sut)
				const peer = sut.peers[3]
				if not peer.inst.joined then
					peer.inst:start()
					sut.simWorld:step()
					sut.serverInst:flush()
					sut.simWorld:step()
				end
				return sut.pub:peek()
			end,
			next = function(state, _, pubVal)
				state.joined[3] = true
				if pubVal ~= nil then
					state.pub = pubVal
				end
				state.converged = false
			end,
		},
	},
	invariants = {
		convergesAfterSettle = function(state, sut)
			if not state.converged then
				return
			end
			for idx, peer in sut.peers do
				sert(peer.inst.joined, `peer {idx} joined on settle`)
				const expectedPriv = state.priv[idx] or 0
				sert.eq(peer.pub:peek(), sut.pub:peek(), `peer {idx} Public converged to server`)
				sert.eq(peer.priv:peek(), expectedPriv, `peer {idx} Private converged to server`)
				const m = peer.map:peek()
				const sm = sut.map:peek()
				sert.eq(m.a, sm.a, `peer {idx} Map.a converged`)
				sert.eq(m.b, sm.b, `peer {idx} Map.b converged`)
				const rejected = state.lastRejected[idx]
				if rejected ~= nil then
					sert.ne(peer.pub:peek(), rejected, `rejected client patch reverted on peer {idx}`)
				end
			end
		end,
		serverAuthoritativeNeverCorrupted = function(_, sut)
			const v = sut.pub:peek()
			sert(type(v) == "number" and v >= 1 and v <= 39 and v % 5 ~= 0, "server Public stays valid and sanitized")
		end,
		privateStateIsolated = function(state, sut)
			for idx, peer in sut.peers do
				const srvVal = sut.priv:of(peer.srvPlayer):peek()
				const expected = state.priv[idx] or 0
				sert.eq(srvVal, expected, `server Private:of(p{idx}) matches model`)
				const clientVal = peer.priv:peek()
				sert(
					state.privHistory[idx][clientVal] == true,
					`client {idx} never observes another peer's Private value`
				)
			end
		end,
	},
}

sert.model("sync · random writes and delivery orders converge to the server's values", syncModelSpec, {
	runs = 120,
	length = 30,
})

test("sync · replicates across sert.sim server and client peers over RemoteEvents", function()
	const simWorld = sert.sim.new({ mode = "random", faults = "light", seed = 0x51A0 })
	const srv = simWorld:server()
	const srvEnv = srv:env()
	const c1 = srv:client(101)
	const c2 = srv:client(102)
	const c1Env = c1:env()
	const c2Env = c2:env()

	const srvRep = srvEnv.game:GetService("ReplicatedStorage")
	const srvReliable = srvEnv.Instance.new("RemoteEvent", srvRep)
	srvReliable.Name = "SyncEvent"
	const srvUnreliable = srvEnv.Instance.new("UnreliableRemoteEvent", srvRep)
	srvUnreliable.Name = "SyncUnreliable"

	const serverSync, serverInst = create(true, srvReliable, srvUnreliable)
	srvReliable.OnServerEvent:Connect(function(player, ...)
		serverInst:receive(player, ...)
	end)
	srvEnv.game:GetService("Players").PlayerRemoving:Connect(function(player)
		serverInst:playerRemoving(player)
	end)

	const score = serverSync("Score", 10)
	const bid = serverSync("Bid", 1, function(_, v)
		if type(v) ~= "number" or v < 0 then
			return false
		end
		return true, math.min(v, 100)
	end, "global")
	const aim = serverSync("Aim", 0):unreliable()

	const function bindClient(cEnv: any)
		const rep = cEnv.game:GetService("ReplicatedStorage")
		const rel = rep:FindFirstChild("SyncEvent")
		const unrel = rep:FindFirstChild("SyncUnreliable")
		const cSync, cInst = create(false, rel, unrel)
		rel.OnClientEvent:Connect(function(...)
			cInst:receive(...)
		end)
		unrel.OnClientEvent:Connect(function(...)
			cInst:receive(...)
		end)
		return cSync, cInst
	end

	const c1Sync, c1Inst = bindClient(c1Env)
	const c2Sync, c2Inst = bindClient(c2Env)
	const c1Score = c1Sync("Score", 0)
	const c2Score = c2Sync("Score", 0)
	const c1Bid = c1Sync("Bid", 0)
	const c2Bid = c2Sync("Bid", 0)
	const c1Aim = c1Sync("Aim", 0)

	local sendAim = false
	simWorld:onFrame(function()
		if sendAim then
			aim:set(42)
			aim:update()
		end
		serverInst:flush()
		c1Inst:flush()
		c2Inst:flush()
	end)

	-- 1. Handshake & initial state sync
	c1Inst:start()
	c2Inst:start()
	simWorld:runUntil(function()
		return c1Inst.joined and c2Inst.joined and c1Score() == 10 and c2Score() == 10
	end, 2)
	expect.eq(c1Score(), 10, "client 1 received initial Score on handshake")
	expect.eq(c2Score(), 10, "client 2 received initial Score on handshake")

	-- 2. Server broadcast & per-player :of(player) override
	const p1OnServer = srvEnv.game:GetService("Players"):GetPlayerByUserId(101)
	score:set(25)
	score:of(p1OnServer):set(99)
	simWorld:runUntil(function()
		return c1Score() == 99 and c2Score() == 25
	end, 2)
	expect.eq(c1Score(), 99, "client 1 receives per-player override")
	expect.eq(c2Score(), 25, "client 2 receives shared broadcast")

	-- 3. Client-to-server validated write (clamped to 100) and rejected write (< 0)
	c1Bid:set(250)
	simWorld:runUntil(function()
		return bid() == 100 and c2Bid() == 100
	end, 2)
	expect.eq(bid(), 100, "server clamps client 1 bid to 100")
	expect.eq(c2Bid(), 100, "client 2 receives sanitized bid")

	c2Bid:set(-50)
	simWorld:run(0.5)
	expect.eq(bid(), 100, "negative client write is rejected by server validator")

	-- 4. Unreliable sync updates
	sendAim = true
	simWorld:runUntil(function()
		return c1Aim() == 42
	end, 2)
	sendAim = false
	expect.eq(c1Aim(), 42, "unreliable sync value arrives at client 1")

	serverInst:destroy()
	c1Inst:destroy()
	c2Inst:destroy()
end)

sert.test.roblox("sync · the default instance creates its remotes on the server without yielding", function()
	const RunService = game:GetService("RunService")
	if not RunService:IsServer() then
		return
	end
	const key = env.fresh("SyncSpecDefault")
	const signal = Flux.Sync(key, 1)
	expect(signal() == 1, "created synchronously")
	const module = game:GetService("ReplicatedStorage").Flux.Sync
	expect(module:FindFirstChild("SyncEvent") and module.SyncEvent:IsA("RemoteEvent"), "SyncEvent exists")
	expect(
		module:FindFirstChild("SyncUnreliable") and module.SyncUnreliable:IsA("UnreliableRemoteEvent"),
		"SyncUnreliable exists"
	)
	signal:set(2)
	Flux.Sync.flush()
	expect(Flux.Sync.get(key)() == signal(), "Sync.get finds it")
	expect((Flux.Sync :: any)[key] == nil, "direct indexing does not auto-mint")
end)

test("sync · functional update computes untracked, skips no-op writes, and supports player signals", function()
	const w = world(1)
	const c1 = w.clients[1]
	const bonus = Flux.signal(5)
	const serverScore = w.server("Score", 10)
	const clientScore = c1.sync("Score")
	w.joinAll()

	local readCount = 0
	const eff = Flux.effect(function()
		serverScore:update(function(cur)
			readCount += 1
			return cur + bonus()
		end)
	end)
	w.settle()
	expect.eq(clientScore(), 15, "functional update replicates new score")

	-- changing bonus must not re-run eff since fn ran untracked
	bonus:set(100)
	w.settle()
	expect.eq(readCount, 1, "Sync:update runs fn untracked")

	-- returning current value is a clean no-op without dirtying remotes
	const logBefore = #w.log
	expect.eq(
		serverScore:update(function(cur)
			return cur
		end),
		serverScore,
		"Sync:update returns self"
	)
	w.settle()
	expect.eq(#w.log, logBefore, "identical Sync:update skips batch replication")

	-- per-player PlayerMT also supports functional update
	const own = serverScore:of(c1)
	expect.eq(
		own:update(function(cur)
			return cur + 10
		end),
		own,
		"PlayerMT:update returns self"
	)
	w.settle()
	expect.eq(clientScore(), 25, "per-player functional update replicates to target player")

	sert.throws(function()
		serverScore:update("bad" :: any)
	end, "expects a function or nil")

	eff:Destroy()
	bonus:Destroy()
	w.destroy()
end)

test(
	"sync · validator returning true, nil clears nullable signal while return true preserves incoming value",
	function()
		const w = world(1)
		const c1 = w.clients[1]
		const nullable = w.server("Nullable", "init" :: string?, function(_, value)
			if value == "clear" then
				return true, nil
			end
			return false
		end, "global")
		const keep = w.server("Keep", "init", function(_, _value)
			return true
		end, "global")
		const cNullable = c1.sync("Nullable", nil)
		const cKeep = c1.sync("Keep", nil)
		w.joinAll()

		cNullable:set("clear")
		cKeep:set("accepted")
		w.settle()

		expect.eq(nullable(), nil, "returning true, nil clears nullable signal on server")
		expect.eq(cNullable(), nil, "returning true, nil replicates nil to client")
		expect.eq(keep(), "accepted", "returning true without second return accepts client value")
		expect.eq(cKeep(), "accepted", "returning true keeps accepted value on client")
		w.destroy()
	end
)

sert.test.roblox("sync · sweeping remotes under ReplicatedStorage recreates them without orphaning signals", function()
	const RunService = game:GetService("RunService")
	if not RunService:IsServer() then
		return
	end
	const key1 = env.fresh("SweepResilient1")
	const key2 = env.fresh("SweepResilient2")
	const sig1 = Flux.Sync(key1, 10)
	Flux.Sync.flush()

	const syncFolder = game:GetService("ReplicatedStorage").Flux.Sync
	const rel = syncFolder:FindFirstChild("SyncEvent")
	const unrel = syncFolder:FindFirstChild("SyncUnreliable")
	expect(rel ~= nil and unrel ~= nil, "initial server remotes exist under Flux.Sync")
	if rel then
		rel:Destroy()
	end
	if unrel then
		unrel:Destroy()
	end
	expect(
		syncFolder:FindFirstChild("SyncEvent") == nil and syncFolder:FindFirstChild("SyncUnreliable") == nil,
		"remotes removed cleanly by sweep simulation"
	)

	sig1:set(25)
	Flux.Sync.flush()
	expect(
		sig1() == 25 and Flux.Sync.get(key1)() == sig1(),
		"pre-existing default Sync signal remains alive after sweep"
	)
	expect(
		syncFolder:FindFirstChild("SyncEvent") ~= nil and syncFolder:FindFirstChild("SyncUnreliable") ~= nil,
		"flushServer recreates destroyed remotes under ReplicatedStorage"
	)

	const rel2 = syncFolder:FindFirstChild("SyncEvent")
	if rel2 then
		rel2:Destroy()
	end
	const sig2 = Flux.Sync(key2, 99)
	Flux.Sync.flush()
	expect(sig2() == 99 and Flux.Sync.get(key2)() == sig2(), "newly created signal works after partial remote sweep")
	expect(syncFolder:FindFirstChild("SyncEvent") ~= nil, "getDefault recreates missing remote cleanly")
end)

test(
	"sync · SyncMT/PlayerMT Destroy, read-only namespace, validator scoping, 256-pair cap, and duplicate-nil coalescing",
	function()
		const w = world(2)
		const gold = w.server("Gold", 10)
		const other = w.server("Other", "init")
		const c1, c2 = w.clients[1], w.clients[2]
		w.joinAll()

		-- 1. SyncMT.Destroy errors on shared synced signal; namespace __newindex rejects direct assignment
		const okDestroyShared = pcall(function()
			gold:Destroy()
		end)
		expect(not okDestroyShared, "calling :Destroy() on shared Sync signal errors")

		const okAssignNs = pcall(function()
			(w.server :: any).Illegal = 123
		end)
		expect(not okAssignNs, "Sync namespace rejects direct field writes")

		-- 2. PlayerMT.Destroy delegates to clear(player) and reverts override to shared value
		const p1Gold = gold:of(c1)
		p1Gold:set(999)
		w.step()
		expect(c1.sync("Gold")() == 999 and c2.sync("Gold")() == 10, "per-player override replicated")
		p1Gold:Destroy()
		w.step()
		expect(c1.sync("Gold")() == 10, "PlayerMT:Destroy clears override and replicates fallback to shared value")

		-- Writing a disposed PlayerMT signal after player left throws / does not crash or leak
		const p2Gold = gold:of(c2)
		p2Gold:set(55)
		w.serverInst:playerRemoving(c2) -- leave while p2Gold was dirty before step() clears playerDirty
		w.step()
		const okWriteDead, _ = pcall(function()
			p2Gold:set(77)
		end)
		expect(not okWriteDead or p2Gold() == nil, "disposed per-player signal is torn down cleanly")

		-- 3. Validator mutating another player's :of(other) does not swallow sending player's validator return
		const valSig = w.server("Validated", 0, function(player, val)
			if player == c1 and type(val) == "number" then
				other:of(c1):set("side-effect")
				return true, math.clamp(val, 0, 100)
			end
			return false
		end, "global")
		w.settle()
		c1.sync("Validated", nil):set(500)
		w.settle()
		expect(
			valSig() == 100 and c1.sync("Validated")() == 100 and c1.sync("Other")() == "side-effect",
			"validator return still commits when validator writes another signal"
		)

		-- 4. MAX_BATCH_PAIRS = 256 cap + duplicate-ID coalescing including nil payload
		const keys = {}
		for i = 1, 260 do
			keys[i] = w.server(`cap{i}`, 0, function(_p, v)
				return true, v
			end, "global")
		end
		local sigValidatorCalls = 0
		const dupKey = w.server("DupNil", "start", function(_p, v)
			sigValidatorCalls += 1
			return true, v
		end, "global")
		table.clear(w.log)
		const lateClient = w.addClient()
		w.join(lateClient)
		local dupId: any = nil
		for id, meta in w.log[1][1] do
			if meta[1] == "DupNil" then
				dupId = id
				break
			end
		end
		expect(dupId ~= nil, "resolved signal ID for DupNil")

		const capIds: { string } = {}
		for id, meta in w.log[1][1] do
			const idx = string.match(meta[1], "^cap(%d+)$")
			if idx then
				capIds[tonumber(idx) :: number] = id
			end
		end
		const oversized = table.create(520)
		for i = 1, 260 do
			oversized[i * 2 - 1] = capIds[i]
			oversized[i * 2] = 9
		end
		w.serverInst:receive(c1, table.unpack(oversized, 1, 520))
		w.settle()
		local acceptedCap = 0
		for i = 1, 260 do
			if keys[i]() == 9 then
				acceptedCap += 1
			end
		end
		expect(acceptedCap == 256, `MAX_BATCH_PAIRS caps single packet at 256 pairs, got {acceptedCap}`)

		w.serverInst:receive(c1, dupId, "first", dupId, nil)
		w.settle()
		expect(
			dupKey() == nil and sigValidatorCalls == 1,
			"duplicate-ID pair coalesces to final nil value and runs validator once"
		)

		-- 5. announce with 0 clients does not send broadcasts
		const w0 = world(0)
		table.clear(w0.log)
		const s0 = w0.server("Lonely", 5)
		s0:set(10)
		w0.step()
		expect(#w0.log == 0, "0 connected clients emits no remote packets")
		w0.destroy()
		w.destroy()
	end
)

test(
	"sync · client leave with pending playerDirty, client :of/:clear/:update/:validate no-ops, and client packet handling",
	function()
		const w = world(2)
		const gold = w.server("Gold", 0, function(_, v)
			return true, v
		end)
		const c1, c2 = w.clients[1], w.clients[2]
		w.joinAll()

		-- 1. Server writes per-player dirty override and player leaves BEFORE w.step() (cleans playerDirty)
		gold:of(c2):set(777)
		w.serverInst:playerRemoving(c2)
		w.step()
		expect(c1.sync("Gold")() == 0, "c2 leaving before flush cleans dirty entry without corrupting c1")

		-- 2. Client-side helpers (:validate, :update, :unreliable, :clear)
		gold:of(c1):set(0)
		w.settle()
		const c1Gold = c1.sync("Gold", nil)
		c1Gold:validate(function()
			return false
		end)
		c1Gold:unreliable(true)
		c1Gold:clear(c1)
		c1Gold:update(function(v)
			return (v :: number) + 5
		end)
		w.settle()
		expect(
			gold:of(c1)() == 5 and c1Gold() == 5 and gold() == 0,
			"client :update replicates per-player override while active and ignores server-only config methods"
		)

		const lateScoped = w.server("LateScoped", 1)
		const p1Late = lateScoped:of(c1)
		p1Late:set(42)
		w.step()
		expect(
			c1.sync("LateScoped")() == 42,
			"late-announced signal with per-player override sends per-player announce"
		)

		-- 3. Disposed per-player signals after player leave stay nil on write attempts
		w.serverInst:playerRemoving(c1)
		pcall(function()
			p1Late:set(99)
		end)
		expect(p1Late() == nil, "writes to disposed per-player Sync signal after leave do not revive value")
		w.destroy()
	end
)

test(
	"sync · unreliable rollback packet, validator clamp/cross-write, validator error recovery, and leaving with rollbackDirty",
	function()
		const w = world(2)
		const c1, c2 = w.clients[1], w.clients[2]
		local allow = true
		local shouldThrow = false
		const crossSignal = w.server("Cross", 0)
		const fastPos = w.server("FastPos", 10, function(_player, val)
			if shouldThrow then
				error("validator crash")
			end
			if not allow or type(val) ~= "number" then
				return false
			end
			crossSignal:of(c2):set(val + 1)
			return true, math.min(val, 100)
		end, "global"):unreliable(true)
		w.joinAll()

		-- 1. Valid client write clamped & updates crossSignal for c2
		c1.sync("FastPos", nil):set(250)
		w.settle()
		expect(
			fastPos() == 100 and crossSignal:of(c2)() == 251,
			"validator clamps accepted value and supports cross-player write"
		)

		-- 2. Rejected unreliable write emits reliable rollback packet directly to offending client
		allow = false
		table.clear(w.log)
		c1.sync("FastPos", nil):set(999)
		w.settle()
		local sawReliableRollback = false
		for _, entry in w.log do
			if entry.unreliable == false and entry.to == c1 then
				sawReliableRollback = true
				break
			end
		end
		expect(
			sawReliableRollback and fastPos() == 100 and c1.sync("FastPos")() == 100,
			"rejected unreliable client update rolls back reliably to server value"
		)

		-- 3. Validator error clears validating state so subsequent valid client writes work
		shouldThrow = true
		c1.sync("FastPos", nil):set(5)
		flush()
		c1.inst:flush()
		pcall(function()
			w.deliverServer()
		end)
		shouldThrow = false
		allow = true
		c1.sync("FastPos", nil):set(42)
		w.settle()
		expect(fastPos() == 42, "validator error clears validating state cleanly for later updates")

		-- 4. Leaving with pending rollbackDirty cleans rollbackDirty cleanly & destroying synced signal directly errors
		allow = false
		c2.sync("FastPos", nil):set(888)
		flush()
		c2.inst:flush()
		w.deliverServer()
		w.serverInst:playerRemoving(c2) -- leaves BEFORE w.serverInst:flush() drains rollbackDirty[c2]
		w.step()
		expect(c1.sync("FastPos")() == 42, "leaving before rollback flush cleans rollbackDirty without error")

		const okDestroy = pcall(function()
			fastPos:Destroy()
		end)
		expect(not okDestroy, "direct Destroy on synced signal raises explicit error")
		w.destroy()
	end
)

test("sync · drop clears _own map without flipping write scope and flushClient chunks > 256 pairs", function()
	const w = world(2)
	const c1, c2 = w.clients[1], w.clients[2]
	const owned = w.server("Owned", 0, function()
		return true
	end)
	w.joinAll()

	owned:of(c1):set(77)
	w.settle()
	expect((owned :: any)._own ~= nil and (owned :: any)._ownCount == 1, "_own populated for 1 player")
	w.serverInst:playerRemoving(c1)
	expect((owned :: any)._own == nil and (owned :: any)._ownCount == 0, "dropping last player clears _own to nil")
	c2.sync("Owned", nil):set(99)
	w.settle()
	expect(
		owned() == 0 and owned:of(c2)() == 99,
		"even after _own resets to nil, per-player validated signal still writes to :of(player) instead of global"
	)

	const w2 = world(1)
	const c2Client = w2.clients[1]
	const bulk = {}
	for i = 1, 300 do
		bulk[i] = w2.server(`Bulk{i}`, 0, function()
			return true
		end, "global")
	end
	w2.joinAll()
	table.clear(w2.toServer)
	for i = 1, 300 do
		c2Client.sync(`Bulk{i}`, nil):set(i * 2)
	end
	flush()
	c2Client.inst:flush()
	const packets = #w2.toServer
	for _, entry in w2.toServer do
		expect(entry.n - 1 <= 512, "each client packet contains at most 256 pairs")
	end
	expect(packets >= 2, `300 dirty client updates chunk into >= 2 packets, got {packets}`)
	w2.settle()
	expect(bulk[1]() == 2 and bulk[300]() == 600, "all 300 chunked client writes applied on server")

	w.destroy()
	w2.destroy()
end)

test(
	"sync · 0.6.0 hardening: frozen namespace, reserved keys, NaN dedup, unregistered-key no busy loop, invalid scope",
	function()
		const w = world(1)
		const c1 = w.clients[1]

		-- Frozen namespace cannot clobber flush/get
		expect(table.isfrozen(Flux.Sync), "Flux.Sync namespace is frozen")
		expect(table.isfrozen(w.server), "test Sync namespace is frozen")
		sert.throws(function()
			(w.server :: any).flush = "clobbered"
		end)
		sert.throws(function()
			w.server("ready", 1)
		end, "reserved")
		sert.throws(function()
			w.server("flush", 1)
		end, "reserved")
		sert.throws(function()
			w.server("get", 1)
		end, "reserved")
		sert.throws(function()
			w.server("BadScope", 1, function()
				return true
			end, "everyone" :: any)
		end, "write scope")

		-- NaN does not re-broadcast or rollback-echo
		const nanSig = w.server("Num", 0 / 0, function(_, v)
			return type(v) == "number"
		end, "global")
		w.joinAll()
		table.clear(w.log)
		nanSig:set(0 / 0)
		w.step()
		expect(#w.log == 0, "identical NaN write does not rebroadcast")

		-- Unregistered client key clears outDirty (no Frame busy loop) and flushes once server announces it
		const lateClientSig = c1.sync("LateServerKey", 0)
		lateClientSig:set(42)
		c1.inst:flush()
		expect(not SyncMod._internal.hasPending(), "unregistered client write does not trap Frame in busy loop")
		const lateSrvSig = w.server("LateServerKey", 0, function(_, v)
			return type(v) == "number"
		end)
		w.settle()
		expect(lateSrvSig:of(c1)() == 42 and lateClientSig() == 42, "parked write delivers once server announces key")

		w.destroy()
	end
)

test("sync · onEvent survives adversarial client payloads", function()
	const w = world(1)
	const score = w.server("Score", 10, function(_player, v)
		return type(v) == "number" and v == v and v >= 0 and v <= 100
	end)
	const c1 = w.clients[1]
	w.joinAll()
	const stranger = { Name = "Stranger", inbox = {} }
	local toggle = false

	sert.roblox.fuzzRemote("sync · onEvent adversarial payloads", function(player, ...)
		w.serverInst:receive(player, ...)
	end, {
		runs = 100,
		maxArgs = 8,
		makePlayer = function()
			toggle = not toggle
			return if toggle then c1 else stranger
		end,
		checkState = function()
			w.serverInst:flush()
			table.clear(w.log)
			table.clear(c1.inbox)
			table.clear(stranger.inbox)
			const cur = score:peek()
			expect(
				type(cur) == "number" and cur == cur and cur >= 0 and cur <= 100,
				"score invariant holds under adversarial onEvent payloads"
			)
		end,
	})

	w.destroy()
end)

test("sync · kicked player during validator (accept, reject, multi-key) and multi-pair dedup", function()
	-- 1. Validator kicks player while accepting (player-scoped and global-scoped)
	do
		const w = world(2)
		const c1, c2 = w.clients[1], w.clients[2]
		const scoped = w.server("Scoped", 0, function(player, val)
			w.serverInst:playerRemoving(player)
			return true, val
		end)
		const globalSig = w.server("Global", 0, function(player, val)
			w.serverInst:playerRemoving(player)
			return true, val
		end, "global")
		w.joinAll()

		c1.sync("Scoped", nil):set(42)
		c2.sync("Global", nil):set(77)
		flush()
		c1.inst:flush()
		c2.inst:flush()
		w.deliverServer()
		w.step()
		expect(
			scoped() == 0
				and globalSig() == 0
				and w.serverInst.playerDirty[c1] == nil
				and w.serverInst.rollbackDirty[c1] == nil
				and w.serverInst.playerDirty[c2] == nil
				and w.serverInst.rollbackDirty[c2] == nil,
			"accepting validator that kicks player bails before :of/global write and dirty-map updates"
		)
		w.destroy()
	end

	-- 2. Validator kicks player while rejecting (reliable and unreliable) without leaking playerDirty/rollbackDirty
	do
		const w = world(2)
		const c1, c2 = w.clients[1], w.clients[2]
		const rel = w.server("Rel", 1, function(player, _val)
			w.serverInst:playerRemoving(player)
			return false
		end)
		const unrel = w.server("Unrel", 1, function(player, _val)
			w.serverInst:playerRemoving(player)
			return false
		end):unreliable(true)
		w.joinAll()

		c1.sync("Rel", nil):set(99)
		c2.sync("Unrel", nil):set(99)
		flush()
		c1.inst:flush()
		c2.inst:flush()
		w.deliverServer()
		w.step()
		expect(
			rel() == 1
				and unrel() == 1
				and w.serverInst.playerDirty[c1] == nil
				and w.serverInst.rollbackDirty[c1] == nil
				and w.serverInst.playerDirty[c2] == nil
				and w.serverInst.rollbackDirty[c2] == nil,
			"rejecting validator that kicks player does not repopulate playerDirty or rollbackDirty"
		)
		w.destroy()
	end

	-- 3. Multi-key batch: kicking player in first key's validator stops remaining keys in batch
	do
		const w = world(1)
		const c1 = w.clients[1]
		local secondCalled = false
		const first = w.server("First", 0, function(player, val)
			w.serverInst:playerRemoving(player)
			return true, val
		end, "global")
		const second = w.server("Second", 0, function(_player, val)
			secondCalled = true
			return true, val
		end, "global")
		w.joinAll()

		w.serverInst:receive(c1, (first :: any)._id, 10, (second :: any)._id, 20)
		w.step()
		expect(
			not secondCalled
				and first() == 0
				and second() == 0
				and w.serverInst.playerDirty[c1] == nil
				and w.serverInst.rollbackDirty[c1] == nil,
			"kicking player on key 1 of multi-key batch aborts remaining keys cleanly"
		)
		w.destroy()
	end

	-- 4. Multi-pair batch uses O(N) table unpack with last-write-wins dedup
	do
		const w = world(1)
		const c1 = w.clients[1]
		const keys = {}
		local calls = 0
		for i = 1, 20 do
			keys[i] = w.server(`K{i}`, 0, function(_player, v)
				calls += 1
				return type(v) == "number", v
			end, "global")
		end
		w.joinAll()

		const payload = {}
		for i = 1, 20 do
			table.insert(payload, (keys[i] :: any)._id)
			table.insert(payload, i)
		end
		-- duplicate overwrites in same batch
		for i = 1, 20 do
			table.insert(payload, (keys[i] :: any)._id)
			table.insert(payload, i * 10)
		end
		w.serverInst:receive(c1, table.unpack(payload))
		w.step()
		expect(
			calls == 20 and keys[1]() == 10 and keys[20]() == 200,
			"multi-pair batch deduplicates to last value per key in O(N)"
		)
		w.destroy()
	end
end)

test("sync · dirty tracking, hasPending, flushAll, wakeHook, and headless default guards", function()
	SyncMod._internal.flushAll()
	expect(not SyncMod._internal.hasPending(), "idle Sync starts not pending")

	const w1 = world(1)
	const sig1 = w1.server("DirtyA", 0)
	w1.joinAll()
	expect(not SyncMod._internal.hasPending(), "joined world starts clean")

	sig1:set(1)
	expect(SyncMod._internal.hasPending(), "server write marks Sync pending")

	w1.serverInst:flush()
	w1.deliver()
	expect(
		not SyncMod._internal.hasPending() and w1.clients[1].sync("DirtyA")() == 1,
		"flushing clears pending dirty state and replicates"
	)

	sig1:set(2)
	expect(SyncMod._internal.hasPending(), "second write after flush marks dirty again")
	SyncMod._internal.flushAll()
	w1.deliver()
	expect(
		not SyncMod._internal.hasPending() and w1.clients[1].sync("DirtyA")() == 2,
		"flushAll drains second write cleanly"
	)

	if not env.IS_ROBLOX then
		const w2 = world(1)
		const sig2 = w2.server("DirtyB", 0)
		w2.joinAll()
		local wakes = 0
		SyncMod._internal.setWake(function()
			wakes += 1
		end)

		sig1:set(3)
		expect(wakes == 1, "first dirty Sync instance triggers wakeHook")
		sig2:set(3)
		expect(wakes == 1, "second concurrent dirty instance does not re-trigger wakeHook")

		SyncMod._internal.flushAll()
		w1.deliver()
		w2.deliver()
		SyncMod._internal.setWake(nil)

		sig1:set(4)
		expect(wakes == 1, "clearing wakeHook stops notifications without error")
		SyncMod._internal.flushAll()
		w1.deliver()
		w2.destroy()

		sert.throws(function()
			return Flux.Sync.ready
		end, "requires a Roblox environment")
		sert.throws(function()
			return Flux.Sync("NoRoblox", 1)
		end, "requires a Roblox environment")
	end

	w1.destroy()
end)

test("sync · set/update returns, :clear edge cases, stale handle Destroy, :validate, and touched semantics", function()
	const w = world(2)
	const c1, c2 = w.clients[1], w.clients[2]
	const val = w.server("Val", 10)
	const plain = w.server("Plain", 5)
	const cfg = w.server("Cfg", 0)
	const lateSrv = w.server("LateInit")
	const remoteNil = w.server("RemoteNil", nil)
	w.joinAll()

	-- 1. set, __call, and update() return values on shared and per-player signals
	expect(val:set(11) == 11 and val:set(12) == 12, "SyncSignal:set returns written value")
	expect(val:update() == val, "SyncSignal:update() returns self")
	const p1 = val:of(c1)
	expect(p1:set(21) == 21 and p1:set(22) == 22, "PlayerSignal:set returns written value")
	expect(p1:update() == p1, "PlayerSignal:update() returns self")
	w.settle()

	-- 2. :clear edge cases and stale per-player handle Destroy
	table.clear(w.log)
	plain:clear(c1)
	w.step()
	expect(#w.log == 0, "clearing player with no override sends nothing")

	const oldOwn = plain:of(c1)
	oldOwn:set(50)
	w.settle()
	table.clear(w.log)
	plain:clear(c2)
	w.step()
	expect(#w.log == 0 and plain:of(c1)() == 50, "clearing non-overridden player leaves another override intact")

	plain:clear(c1)
	w.settle()
	const newOwn = plain:of(c1)
	newOwn:set(75)
	w.settle()
	oldOwn:Destroy()
	w.settle()
	expect(
		plain:of(c1) == newOwn and newOwn() == 75 and c1.sync("Plain")() == 75,
		"destroying stale per-player handle does not clear newer override"
	)

	-- 3. :validate(fn, scope?) chaining, safe default "player" reset on omitted scope, and nil disable
	expect(cfg:validate(function(_, v)
		return type(v) == "number"
	end, "global") == cfg, ":validate returns self")
	c1.sync("Cfg", nil):set(5)
	w.settle()
	expect(cfg() == 5 and c2.sync("Cfg")() == 5, ":validate enables global writes")

	-- Plain lookup Flux.Sync("Cfg") preserves existing global scope
	w.server("Cfg")
	c1.sync("Cfg", nil):set(8)
	w.settle()
	expect(cfg() == 8 and c2.sync("Cfg")() == 8, "plain Flux.Sync(key) lookup preserves global scope")

	-- Omitting scope on :validate(fn) resets to safe "player" default
	cfg:validate(function(_, v)
		return type(v) == "number" and v > 0
	end)
	c1.sync("Cfg", nil):set(10)
	w.settle()
	expect(
		cfg() == 8 and cfg:of(c1)() == 10 and c2.sync("Cfg")() == 8,
		":validate(fn) without scope resets write scope to player"
	)

	-- Re-enabling after :validate(nil) also defaults safely to "player"
	cfg:validate(function(_, v)
		return type(v) == "number"
	end, "global")
	cfg:validate(nil)
	c1.sync("Cfg", nil):set(20)
	w.settle()
	expect(cfg:of(c1)() == 10 and c1.sync("Cfg")() == 10, ":validate(nil) disables client writes")
	cfg:clear(c1)
	w.settle()

	cfg:validate(function(_, v)
		return type(v) == "number"
	end)
	c1.sync("Cfg", nil):set(25)
	w.settle()
	expect(
		cfg() == 8 and cfg:of(c1)() == 25 and c2.sync("Cfg")() == 8,
		"re-attaching validator without scope after :validate(nil) stays per-player"
	)

	-- Repeated Flux.Sync(key, nil, fn) replacing validator without scope resets to "player"
	cfg:validate(function(_, v)
		return type(v) == "number"
	end, "global")
	cfg:clear(c1)
	w.settle()
	w.server("Cfg", nil, function(_, v)
		return type(v) == "number"
	end)
	c1.sync("Cfg", nil):set(30)
	w.settle()
	expect(
		cfg() == 8 and cfg:of(c1)() == 30 and c2.sync("Cfg")() == 8,
		"Flux.Sync(key, nil, fn) without scope resets write scope to player"
	)

	-- 4. _touched semantics across initial, direct write, late server/client initial, and remote nil
	const hasInit = w.server("HasInit", 10)
	w.server("HasInit", 20)
	expect(hasInit() == 10, "non-nil initial marks signal touched")

	const fresh = w.server("FreshTouched", nil)
	fresh:set(7)
	w.server("FreshTouched", 99)
	expect(fresh() == 7, "direct write marks signal touched against later initial")

	w.server("LateInit", 5)
	w.step()
	expect(c1.sync("LateInit")() == 5, "late server initial replicates to joined clients")
	w.server("LateInit", 99)
	expect(lateSrv() == 5, "late initial marks signal touched")

	w.settle()
	c1.sync("ClientOnlyLate")
	c1.sync("ClientOnlyLate", 5)
	expect(not SyncMod._internal.hasPending(), "client late initial does not mark Sync dirty")

	expect(remoteNil() == nil and c1.sync("RemoteNil", "fallback")() == nil, "remote nil marks client entry touched")
	w.destroy()
end)

test("sync · validator side effects, yielding thread closure, and rollback/dedup branches", function()
	-- 1. Cross-signal writes/clears inside validator do not suppress accepted return value
	do
		const w = world(2)
		const c1, c2 = w.clients[1], w.clients[2]
		const sideGlobal = w.server("SideGlobal", 0)
		const sideClear = w.server("SideClear", 0)
		local mainSig: any
		mainSig = w.server("Main", 0, function(player, v)
			if type(v) ~= "number" then
				return false
			end
			sideGlobal:set(v * 2)
			sideClear:clear(player)
			mainSig:clear(c2)
			return true, v
		end, "global")
		w.joinAll()

		sideClear:of(c1):set(5)
		mainSig:of(c2):set(7)
		w.settle()
		c1.sync("Main", nil):set(11)
		w.settle()
		expect(
			mainSig() == 11 and sideGlobal() == 22 and sideClear:of(c1)() == 0,
			"cross-signal write/clear in validator does not suppress accepted return"
		)
		w.destroy()
	end

	-- 2. Yielding validator coroutine is closed to dead
	do
		const w = world(1)
		const c1 = w.clients[1]
		local yieldedThread: thread? = nil
		w.server("Yields", 1, function()
			yieldedThread = coroutine.running()
			coroutine.yield()
			return true
		end)
		w.joinAll()
		env.warnings(function()
			c1.sync("Yields", nil):set(2)
			w.settle()
		end)
		expect(
			yieldedThread ~= nil and coroutine.status(yieldedThread :: thread) == "dead",
			"yielding validator thread is closed"
		)
		w.destroy()
	end

	-- 3. Unreliable rollback travels reliably with value payload, and matching value clears rollbackDirty
	do
		const w = world(1)
		const c1 = w.clients[1]
		const fast = w.server("Fast", 10, function()
			return false
		end, "global"):unreliable(true)
		w.joinAll()

		table.clear(w.log)
		c1.sync("Fast", nil):set(99)
		w.settle()
		local sawReliablePayload = false
		local sawUnreliable = false
		for _, entry in w.log do
			if entry.unreliable then
				sawUnreliable = true
			elseif entry.to == c1 and entry.n >= 3 and entry[3] == 10 then
				sawReliablePayload = true
			end
		end
		expect(
			sawReliablePayload and not sawUnreliable and c1.sync("Fast")() == 10,
			"rejected unreliable write rolls back with value over reliable remote only"
		)

		c1.sync("Fast", nil):set(88)
		flush()
		c1.inst:flush()
		w.deliverServer()
		c1.sync("Fast", nil):set(10)
		flush()
		c1.inst:flush()
		w.deliverServer()
		table.clear(w.log)
		w.serverInst:flush()
		w.deliver()
		expect(
			#w.log == 1 and w.log[1].to == c1 and w.log[1].n == 1 and fast() == 10,
			"matching client value clears pending rollbackDirty before flush"
		)
		w.destroy()
	end

	-- 4. applyServer rollback/echo suppression branches across global clamp, overrides, player clamp, and globalDirty
	do
		const w = world(2)
		const c1, c2 = w.clients[1], w.clients[2]
		const gClamp = w.server("GClamp", 0, function(_, v)
			return type(v) == "number", math.min(v :: number, 10)
		end, "global")
		const pClamp = w.server("PClamp", 0, function(_, v)
			return type(v) == "number", math.min(v :: number, 10)
		end, "player")
		const rej = w.server("Rej", 0, function()
			return false
		end, "global")
		w.joinAll()

		table.clear(w.log)
		c1.sync("GClamp", nil):set(50)
		flush()
		c1.inst:flush()
		w.deliverServer()
		w.serverInst:flush()
		w.deliver()
		expect(
			#w.log == 2
				and w.log[1].to == c1
				and w.log[1].n == 1
				and w.log[2].to == "all"
				and c1.sync("GClamp")() == 10
				and c2.sync("GClamp")() == 10,
			"unscoped clamped global write uses broadcast without duplicating per-player payload"
		)

		gClamp:of(c1):set(5)
		w.settle()
		c1.sync("GClamp", nil):set(99)
		w.settle()
		expect(
			gClamp() == 10 and c1.sync("GClamp")() == 5,
			"clamped global write still rolls overridden caller back to own value"
		)

		pClamp:of(c1):set(10)
		w.settle()
		c1.sync("PClamp", nil):set(50)
		w.settle()
		expect(
			pClamp:of(c1)() == 10 and c1.sync("PClamp")() == 10,
			"player-scoped clamp to unchanged value still rolls client back"
		)

		rej:of(c1):set(5)
		w.settle()
		rej:set(1)
		c1.sync("Rej", nil):set(99)
		flush()
		c1.inst:flush()
		w.deliverServer()
		w.settle()
		expect(
			rej() == 1 and c1.sync("Rej")() == 5 and c2.sync("Rej")() == 1,
			"rejected write during globalDirty still rolls overridden player back"
		)
		w.destroy()
	end
end)

test("sync · link/announce/flush/unreliable/chunking/playerRemoving edge cases", function()
	-- 1. Malformed link entries are skipped cleanly
	do
		const w = world(1)
		const c1 = w.clients[1]
		c1.inst:receive({ [123] = { "BadId", 1 }, badVal = "not-a-table", ok = { "GoodKey", 42 } }, true)
		expect(c1.sync.get("BadId") == nil and c1.sync.get("GoodKey")() == 42, "malformed link entries skipped cleanly")
		w.destroy()
	end

	-- 2. pendingLink clears after link so subsequent server updates apply
	do
		const w = world(1)
		const c1 = w.clients[1]
		w.joinAll()
		const cLate = c1.sync("ParkedKey", 0)
		cLate:set(42)
		c1.inst:flush()
		const sLate = w.server("ParkedKey", 0, function(_, v)
			return type(v) == "number"
		end)
		w.settle()
		expect(cLate() == 42 and sLate:of(c1)() == 42, "parked write delivers on announce")
		sLate:of(c1):set(99)
		w.settle()
		expect(cLate() == 99, "future server updates apply after pendingLink clears")
		w.destroy()
	end

	-- 3. Announce dedup (unscoped & scoped), per-player unreliable delivery, and ackDirty clearing
	do
		const w = world(2)
		const c1, c2 = w.clients[1], w.clients[2]
		w.joinAll()

		table.clear(w.log)
		const a1 = w.server("AnnUnscoped", 1)
		a1:of(c1):set(2)
		a1:clear(c1)
		w.step()
		expect(
			#w.log == 1 and w.log[1].to == "all" and c1.sync("AnnUnscoped")() == 1,
			"unscoped announce clears redundant playerDirty"
		)

		table.clear(w.log)
		const a2 = w.server("AnnScoped", 1)
		a2:of(c1):set(2)
		a2:set(10)
		w.step()
		expect(
			#w.log == 2 and c1.sync("AnnScoped")() == 2 and c2.sync("AnnScoped")() == 10,
			"scoped announce sends once per player without duplicate follow-up packets"
		)

		const uOwn = w.server("UnrelOwn", 0):unreliable(true)
		w.settle()
		table.clear(w.log)
		uOwn:of(c1):set(42)
		w.step()
		expect(
			c1.sync("UnrelOwn")() == 42 and #w.log == 1 and w.log[1].unreliable == true and w.log[1].to == c1,
			"per-player unreliable write delivers over unreliable FireClient"
		)

		const ackSig = w.server("AckSig", 0, function()
			return true
		end, "global")
		w.settle()
		c1.sync("AckSig", nil):set(1)
		w.settle()
		table.clear(w.log)
		ackSig:of(c2):set(5)
		w.step()
		expect(#w.log == 1 and w.log[1].to == c2, "cleared ackDirty does not send spurious ACK on next frame")
		w.destroy()
	end

	-- 4. Server created without a separate unreliable remote falls back to reliable remote
	do
		const toClient: { any } = {}
		const toServer: { any } = {}
		local clientInst: any
		const player = { Name = "FallbackPlayer" }
		const srvNs, srvInst = create(true, {
			FireClient = function(_, _p, ...)
				table.insert(toClient, table.pack(...))
			end,
			FireAllClients = function(_, ...)
				table.insert(toClient, table.pack(...))
			end,
		}, nil)
		const cliNs, cliInst = create(false, {
			FireServer = function(_, ...)
				table.insert(toServer, table.pack(player, ...))
			end,
		})
		clientInst = cliInst
		const uSig = srvNs("FallbackUnrel", 1):unreliable(true)
		clientInst:start()
		while #toServer > 0 do
			const msg = table.remove(toServer, 1)
			srvInst:receive(table.unpack(msg, 1, msg.n))
		end
		while #toClient > 0 do
			const msg = table.remove(toClient, 1)
			clientInst:receive(table.unpack(msg, 1, msg.n))
		end
		uSig:set(7)
		srvInst:flush()
		while #toClient > 0 do
			const msg = table.remove(toClient, 1)
			clientInst:receive(table.unpack(msg, 1, msg.n))
		end
		expect(cliNs("FallbackUnrel")() == 7, "unreliable signal falls back to reliable remote when unreliable is nil")
		srvInst:destroy()
		clientInst:destroy()
	end

	-- 5. Exact 256-pair flush updates sent stamp and 257 pairs chunk into exactly 2 packets
	do
		const w = world(1)
		const c1 = w.clients[1]
		for i = 1, 256 do
			w.server(`P{i}`, 0, function()
				return true
			end, "global")
		end
		const extra = w.server("Extra", 0, function()
			return true
		end, "global")
		w.joinAll()

		table.clear(w.toServer)
		for i = 1, 256 do
			c1.sync(`P{i}`, nil):set(i)
		end
		flush()
		c1.inst:flush()
		expect(
			#w.toServer == 1 and (c1.inst :: any).sent == 1,
			"exact 256-pair flush sends 1 packet and advances sent stamp"
		)

		c1.sync("Extra", nil):set(99)
		flush()
		c1.inst:flush()
		w.deliverServer()
		extra:set(5)
		w.serverInst:flush()
		w.deliver()
		expect(c1.sync("Extra")() == 99, "stale broadcast after 256-pair ack does not overwrite newer client write")
		w.settle()
		expect(extra() == 99 and c1.sync("Extra")() == 99, "second client packet applies cleanly")

		table.clear(w.toServer)
		for i = 1, 256 do
			c1.sync(`P{i}`, nil):set(i + 1)
		end
		c1.sync("Extra", nil):set(100)
		flush()
		c1.inst:flush()
		expect(#w.toServer == 2, "257 dirty client updates chunk into exactly 2 packets")
		w.settle()
		w.destroy()
	end

	-- 6. playerRemoving clears pre-populated ackDirty, playerDirty, and rollbackDirty
	do
		const w = world(1)
		const c1 = w.clients[1]
		const relSig = w.server("LeaveRel", 0, function()
			return true
		end)
		w.server("LeaveUnrel", 0, function()
			return false
		end):unreliable(true)
		w.joinAll()

		relSig:of(c1):set(5)
		c1.sync("LeaveUnrel", nil):set(99)
		flush()
		c1.inst:flush()
		w.deliverServer()
		expect(
			w.serverInst.ackDirty[c1] == true
				and w.serverInst.playerDirty[c1] ~= nil
				and w.serverInst.rollbackDirty[c1] ~= nil,
			"all three per-player dirty maps populated before leave"
		)
		w.serverInst:playerRemoving(c1)
		expect(
			w.serverInst.ackDirty[c1] == nil
				and w.serverInst.playerDirty[c1] == nil
				and w.serverInst.rollbackDirty[c1] == nil,
			"playerRemoving clears ackDirty, playerDirty, and rollbackDirty"
		)
		w.destroy()
	end
end)

test("sync · pre-handshake client writes do not spin dirty flag and wake once handshake completes", function()
	const w = world(1)
	const c1 = w.clients[1]
	const serverVal = w.server("PreJoin", 0, function()
		return true
	end, "global")
	w.serverInst:flush()
	expect(not SyncMod._internal.hasPending(), "baseline Sync dirtyCount is 0")

	local wakes = 0
	SyncMod._internal.setWake(function()
		wakes += 1
	end)
	const ok, err = pcall(function()
		const clientVal = c1.sync("PreJoin", 0)
		clientVal:set(42)
		expect(not (c1.inst :: any)._dirty, "pre-handshake client write does not mark sync dirty")
		expect(not SyncMod._internal.hasPending(), "pre-handshake client write keeps global dirtyCount at 0")
		expect(wakes == 0, "pre-handshake client write does not fire wakeHook")

		c1.inst:flush()
		expect(not (c1.inst :: any)._dirty and #w.toServer == 0, "pre-handshake flush stays clean and sends nothing")

		c1.inst:start()
		w.deliver()
		expect((c1.inst :: any).joined == true, "handshake marks client joined")
		expect((c1.inst :: any)._dirty == true, "handshake marks client dirty when outDirty is non-empty")
		expect(SyncMod._internal.hasPending(), "handshake increments dirtyCount for queued pre-join writes")
		expect(wakes >= 1, `handshake fires wakeHook for queued pre-join writes, got {wakes}`)

		w.settle()
		expect(serverVal() == 42 and clientVal() == 42, "pre-handshake client write replicates after handshake")
		expect(not (c1.inst :: any)._dirty and not SyncMod._internal.hasPending(), "dirty state clears after flush")
	end)
	SyncMod._internal.setWake(nil)
	w.destroy()
	if not ok then
		error(err, 0)
	end
end)

test("sync · ready signal rejects direct Destroy", function()
	const w = world(1)
	const c1 = w.clients[1]
	const ok, err = pcall(function()
		(c1.sync.ready :: any):Destroy()
	end)
	w.destroy()
	expect(
		not ok and string.find(tostring(err), "cannot be destroyed directly", 1, true) ~= nil,
		`expected ready:Destroy() error, got {err}`
	)
end)

test(
	"sync · server chunks large reliable/unreliable bursts without wedging and read-only :of skips redundant send",
	function()
		const w = world(1)
		const c1 = w.clients[1]

		-- Read-only :of(player) on a clean signal should not fire a redundant packet
		const cleanSig = w.server("CleanSig", 7)
		w.joinAll()
		const beforeReads = #w.log
		const perPlayer = cleanSig:of(c1)
		expect.eq(perPlayer(), 7, "read-only :of reads shared initial value")
		w.step()
		expect.eq(#w.log, beforeReads, "read-only :of on clean signal sends zero redundant packets")

		-- Large server burst (> 256 pairs) chunks cleanly without unpack overflow or wedging
		const sigs = {}
		for i = 1, 300 do
			sigs[i] = w.server(`Bulk{i}`, 0)
		end
		w.step()
		for i = 1, 300 do
			sigs[i]:set(i)
		end
		w.step()
		expect.eq(c1.sync("Bulk1")(), 1, "first bulk signal synced")
		expect.eq(c1.sync("Bulk300")(), 300, "last bulk signal synced across chunks")

		-- Unreliable burst (> 32 pairs) chunks into smaller unreliable packets
		const unrelSigs = {}
		for i = 1, 40 do
			unrelSigs[i] = w.server(`Unrel{i}`, 0):unreliable()
		end
		w.step()
		const beforeUnrel = #w.log
		for i = 1, 40 do
			unrelSigs[i]:set(i * 2)
		end
		w.step()
		expect.eq(c1.sync("Unrel40")(), 80, "chunked unreliable signals arrive intact")
		expect(#w.log >= beforeUnrel + 2, "40 unreliable updates split across multiple packets")

		-- Borrowed signal mutators / Destroy must respect read-only Sync lookups
		const lookup = c1.sync("Bulk1")
		const donor = Flux.signal("x")
		expect.throws(function()
			(donor.set :: any)(lookup, 999)
		end, "read%-only", "borrowed signal.set throws on read-only Sync lookup")
		expect.throws(function()
			(donor.update :: any)(lookup)
		end, "read%-only", "borrowed signal.update throws on read-only Sync lookup")
		expect.throws(function()
			(donor.Destroy :: any)(lookup)
		end, "read%-only", "borrowed signal.Destroy throws on read-only Sync lookup")
		expect.eq(lookup(), 1, "read-only Sync lookup value stays intact after rejected borrowed calls")
		donor:Destroy()

		w.destroy()
	end
)

test("sync · server receive handles single-pair fast path and multi-pair deduplicated batches", function()
	const w = world(0)
	const a = w.server("A", 0):validate(function(_p, v)
		return type(v) == "number"
	end)
	const b = w.server("B", "init"):validate(function(_p, v)
		return type(v) == "string"
	end)
	const c = w.server("C", false):validate(function(_p, v)
		return type(v) == "boolean"
	end)
	const client = w.addClient()
	w.join(client)

	-- Single-pair server receive (n <= 3 zero-alloc fast path)
	const ca = client.sync("A", 0)
	const cb = client.sync("B", "init")
	const cc = client.sync("C", false)
	ca:set(42)
	w.step()
	expect.eq(a:of(client)(), 42, "single-pair client write applies via server fast path")
	expect.eq(ca(), 42, "single-pair client write stays acknowledged")

	-- Multi-pair server receive (n > 3 packed path)
	ca:set(7)
	cb:set("hello")
	cc:set(true)
	w.step()
	expect.eq(a:of(client)(), 7, "multi-pair batch updates first signal")
	expect.eq(b:of(client)(), "hello", "multi-pair batch updates second signal")
	expect.eq(cc(), true, "multi-pair batch updates third signal")
	expect.eq(c:of(client)(), true, "multi-pair batch applies third signal on server")

	-- Raw multi-pair packet with duplicate id (last value wins) and unknown id ignored
	const idA, idB = (a :: any)._id, (b :: any)._id
	w.serverInst:receive(client, idA, 100, "unknown_id", 999, idB, "first", idA, 200, idB, "last")
	w.step()
	expect.eq(a:of(client)(), 200, "duplicate id in multi-pair batch applies last value")
	expect.eq(b:of(client)(), "last", "second duplicate id in multi-pair batch applies last value")

	w.destroy()
end)

test("sync · validator error with throwing __tostring does not abort multi-entry batch", function()
	const w = world(1)
	const badErr = setmetatable({}, {
		__tostring = function()
			error("validator-tostring-boom")
		end,
	})
	const a = w.server("BadErr", 1, function()
		error(badErr)
	end, "global")
	const b = w.server("GoodSig", "init", function(_p, v)
		return true, v
	end, "global")
	w.joinAll()

	const c1 = w.clients[1]
	const ca = c1.sync("BadErr", nil)
	const cb = c1.sync("GoodSig", nil)
	const idA, idB = (a :: any)._id, (b :: any)._id

	const warnings = env.warnings(function()
		w.serverInst:receive(c1, idA, 99, idB, "applied")
		w.settle()
	end)
	expect.eq(a(), 1, "throwing validator rolls back first signal")
	expect.eq(ca(), 1, "client rolls back first signal cleanly")
	expect.eq(b(), "applied", "second entry in same batch still applies after throwing __tostring")
	expect.eq(cb(), "applied", "client receives second entry cleanly")
	expect.eq(#warnings, 1, "warns once with fallback string")
	expect(string.find(warnings[1], "<error>", 1, true) ~= nil, "warning uses fallback string")

	w.destroy()
end)

test(
	"sync · unreliable byte-budget chunking, single-entry fallback, rollback throttling, no dup global, and 1-arg lookup",
	function()
		const w = world(2)
		const c1, c2 = w.clients[1], w.clients[2]

		-- 1. Serialized byte budget splits medium unreliable strings well below 900B, with single-entry fallback
		const unrelSigs = {}
		for i = 1, 10 do
			unrelSigs[i] = w.server(`UnrelStr{i}`, ""):unreliable(true)
		end
		const bigUnrel = w.server("UnrelBig", ""):unreliable(true)
		const tblUnrel = w.server("UnrelTbl", {} :: any):unreliable(true)
		w.joinAll()
		w.settle()

		const logBefore = #w.log
		const payload200 = string.rep("x", 200)
		for i = 1, 10 do
			unrelSigs[i]:set(payload200)
		end
		bigUnrel:set(string.rep("B", 1100))
		tblUnrel:set({ a = string.rep("t", 150), b = { c = 123, d = true } })
		w.settle()

		local unrelPackets = 0
		for i = logBefore + 1, #w.log do
			if w.log[i].unreliable then
				unrelPackets += 1
			end
		end
		expect(
			unrelPackets >= 4,
			`10x200B + 1100B + table unreliable burst splits into >=4 byte-budgeted packets (got {unrelPackets})`
		)
		expect.eq(c1.sync("UnrelStr10")(), payload200, "chunked unreliable string delivered intact")
		expect.eq(c1.sync("UnrelBig")(), string.rep("B", 1100), "oversized single-entry fallback delivered intact")
		expect.eq((c1.sync("UnrelTbl")() :: any).b.c, 123, "table unreliable payload delivered intact")

		-- 2. Rate-limit rejected-write rollbacks per player per frame
		const authSigs = {}
		const valSigs = {}
		for i = 1, 30 do
			authSigs[i] = w.server(`Auth{i}`, i)
			valSigs[i] = w.server(`Val{i}`, i, function()
				return false
			end)
		end
		w.settle()

		const spamArgs: { any } = { c1 }
		for i = 1, 30 do
			spamArgs[#spamArgs + 1] = (authSigs[i] :: any)._id
			spamArgs[#spamArgs + 1] = 999
		end
		const beforeAuthSpam = #w.log
		w.serverInst:receive(table.unpack(spamArgs))
		w.step()
		local authRollbackPairs = 0
		for i = beforeAuthSpam + 1, #w.log do
			if w.log[i].to == c1 and not w.log[i].unreliable then
				-- first arg is ack, remaining are (id, val) pairs
				authRollbackPairs += math.floor((w.log[i].n - 1) / 2)
			end
		end
		expect(authRollbackPairs <= 4, `unvalidated rollback spam capped to <=4 pairs/frame (got {authRollbackPairs})`)

		-- Next frame: validated rejections capped to <= 16 pairs/frame
		const valSpam: { any } = { c1 }
		for i = 1, 30 do
			valSpam[#valSpam + 1] = (valSigs[i] :: any)._id
			valSpam[#valSpam + 1] = 888
		end
		const beforeValSpam = #w.log
		w.serverInst:receive(table.unpack(valSpam))
		w.step()
		local valRollbackPairs = 0
		for i = beforeValSpam + 1, #w.log do
			if w.log[i].to == c1 and not w.log[i].unreliable then
				valRollbackPairs += math.floor((w.log[i].n - 1) / 2)
			end
		end
		expect(
			valRollbackPairs > 4 and valRollbackPairs <= 16,
			`validated rollback spam capped to <=16 pairs/frame (got {valRollbackPairs})`
		)

		-- 3. Validator directly writing a global signal sends NO duplicate per-player FireClient
		local directGlobal: any = nil
		directGlobal = w.server("DirectGlobal", 0, function(_p, v)
			if type(v) == "number" then
				directGlobal:set(math.clamp(v, 0, 10))
			end
			return true
		end, "global")
		w.settle()
		const beforeDirect = #w.log
		w.serverInst:receive(c1, (directGlobal :: any)._id, 50)
		w.settle()
		local directClientPairs, directAllPackets = 0, 0
		for i = beforeDirect + 1, #w.log do
			const pkt = w.log[i]
			if pkt.to == "all" then
				directAllPackets += 1
			elseif pkt.to == c1 then
				directClientPairs += math.floor((pkt.n - 1) / 2)
			end
		end
		expect.eq(directAllPackets, 1, "direct global write broadcasts once via FireAllClients")
		expect.eq(directClientPairs, 0, "direct global write sends zero duplicate per-player value pairs")
		expect.eq(c1.sync("DirectGlobal")(), 10, "writing client receives clamped global value")
		expect.eq(c2.sync("DirectGlobal")(), 10, "other client receives clamped global value")

		-- 4. 1-arg server Flux.Sync(key) does NOT announce a phantom nil key until declared
		const beforePhantom = #w.log
		const phantomView = w.server("PhantomKey")
		expect(phantomView() == nil, "1-arg server lookup starts nil locally")
		w.settle()
		expect.eq(#w.log, beforePhantom, "1-arg server lookup sends zero announce packets to connected clients")
		const c3 = w.addClient()
		w.join(c3)
		expect(c3.sync.get("PhantomKey") == nil, "new client handshake excludes undeclared 1-arg server lookup")
		const declared = w.server("PhantomKey", 77)
		w.settle()
		expect.eq(phantomView(), 77, "prior 1-arg view updates once declared")
		expect.eq(c1.sync("PhantomKey")(), 77, "connected client receives signal once declared")
		expect.eq(c3.sync("PhantomKey")(), 77, "newly joined client receives signal once declared")

		-- 5. PlayerMT registered with Flux.dispose & normalized SyncSignal:update error prefix
		const p1Handle = declared:of(c1)
		p1Handle:set(123)
		w.settle()
		expect.eq(c1.sync("PhantomKey")(), 123, "per-player override active")
		Flux.dispose(p1Handle)
		w.settle()
		expect.eq(c1.sync("PhantomKey")(), 77, "Flux.dispose cleans PlayerMT per-player override")
		expect.throws(function()
			(declared :: any):update(123)
		end, "Flux%.Sync: SyncSignal:update", "SyncSignal:update error uses Flux.Sync prefix")

		w.destroy()
	end
)

test("sync · flushPlayer avoids unreliable scoped double-send on rollback and validates validators eagerly", function()
	const w = world(2)
	const c1, c2 = w.clients[1], w.clients[2]

	-- 1. Unreliable scoped signal with simultaneous rollback + global change sends ONCE reliably (no unreliable duplicate)
	const scopedUnrel = w.server("ScopedUnrel", 0, function()
		return false
	end):unreliable(true)
	scopedUnrel:of(c2):set(100)
	w.joinAll()
	w.settle()

	const logBefore = #w.log
	-- Same tick: c1 triggers a rejected write (queued in rollbackDirty) AND global value updates (goes to scopedBuf)
	w.serverInst:receive(c1, (scopedUnrel :: any)._id, 999)
	scopedUnrel:set(42)
	w.step()

	local c1RelPairs, c1UnrelPackets = 0, 0
	for i = logBefore + 1, #w.log do
		const pkt = w.log[i]
		if pkt.to == c1 then
			if pkt.unreliable then
				c1UnrelPackets += 1
			else
				c1RelPairs += math.floor((pkt.n - 1) / 2)
			end
		end
	end
	expect.eq(c1RelPairs, 1, "c1 receives exactly one reliable rollback pair")
	expect.eq(c1UnrelPackets, 0, "c1 receives zero duplicate unreliable packets from scopedBuf")
	w.settle()
	expect.eq(c1.sync("ScopedUnrel")(), 42, "c1 converges to new global value")
	expect.eq(c2.sync("ScopedUnrel")(), 100, "c2 retains per-player override")

	-- 2. Eager validator type validation in Sync.signal and SyncSignal:validate
	expect.throws(function()
		w.server("BadValidatorStr", 0, "not-a-function" :: any)
	end, "validator must be a function or nil", "Sync.signal rejects string validator eagerly")
	expect(w.server.get("BadValidatorStr") == nil, "rejected Sync.signal does not leak signal entry")
	expect.throws(function()
		w.server("BadValidatorFalse", 0, false :: any)
	end, "validator must be a function or nil", "Sync.signal rejects boolean validator eagerly")

	local calls = 0
	const validSig = w.server("ValidSig", 1, function(_p: any, v: unknown)
		calls += 1
		return type(v) == "number"
	end)
	expect.throws(function()
		(validSig :: any):validate(123)
	end, "validator must be a function or nil", "SyncSignal:validate rejects non-function eagerly")
	w.settle()
	w.serverInst:receive(c1, (validSig :: any)._id, 7)
	w.settle()
	expect.eq(calls, 1, "existing validator stays intact after rejected :validate() call")
	expect.eq(validSig:of(c1)(), 7, "existing validator still accepts valid writes")
	validSig:validate(nil)

	-- 3. Yielding validator rejects write, warns once, and closes yielded runner cleanly
	const yieldSig = w.server("YieldVal", 5, function()
		coroutine.yield()
		return true
	end)
	w.settle()
	const warned = env.warnings(function()
		w.serverInst:receive(c1, (yieldSig :: any)._id, 99)
		w.settle()
	end)
	expect.eq(#warned, 1, "yielding validator warns once")
	expect(string.find(warned[1], "yielded", 1, true) ~= nil, "warning explains validator yielded")
	expect.eq(c1.sync("YieldVal")(), 5, "yielding validator write is rejected and rolled back")

	w.destroy()
end)

-- Remotes throw on a value they can't send, as Roblox does for a table that contains itself.
const function refusing(w: any)
	const function check(...: any)
		const function walk(value: any, active: any)
			if type(value) == "table" then
				if active[value] then
					error("tables cannot be cyclic", 0)
				end
				active[value] = true
				for _, item in value do
					walk(item, active)
				end
				active[value] = nil
			end
		end
		for i = 1, select("#", ...) do
			walk((select(i, ...)), {})
		end
	end
	const remotes = { w.serverInst.reliable, w.serverInst.unreliable }
	for _, client in w.clients do
		table.insert(remotes, client.inst.reliable)
	end
	for _, remote in remotes do
		for method, fire in table.clone(remote) do
			remote[method] = function(self, ...)
				-- The player in front isn't part of the message.
				if method == "FireClient" then
					check(select(2, ...))
				else
					check(...)
				end
				return fire(self, ...)
			end
		end
	end
end
const function cyclic(): any
	const value: any = {}
	value.self = value
	return value
end

test("sync · a value the server can't send holds back nothing else", function()
	const w = world(1)
	const client = w.clients[1]
	const warnings = env.warnings(function()
		refusing(w)
		const before, bad = w.server("before", 1), w.server("bad", cyclic())
		client.inst:start()
		w.deliver()
		expect(client.sync("before")() == 1 and client.sync("bad")() == nil, "joining works without the bad value")
		expect(client.inst.ready(), "the client is ready")

		const later = w.server("later", 2)
		const alsoBad = w.server("alsoBad", cyclic())
		w.step()
		expect(client.sync("later")() == 2 and client.sync("alsoBad")() == nil, "announced signals arrive")

		before:set(10)
		alsoBad:set(cyclic())
		later:set(20)
		w.step()
		expect(client.sync("before")() == 10 and client.sync("later")() == 20, "a shared batch arrives")

		before:of(client):set(11)
		bad:of(client):set(cyclic())
		later:of(client):set(21)
		w.step()
		expect(client.sync("before")() == 11 and client.sync("later")() == 21, "a player's batch arrives")

		bad:of(client):set("fixed")
		alsoBad:set("fixed")
		w.step()
		expect(client.sync("bad")() == "fixed" and client.sync("alsoBad")() == "fixed", "a fixed value arrives")
	end)
	w.destroy()
	expect(#warnings >= 4 and string.find(warnings[1], '"bad"', 1, true) ~= nil, "each names its key")
end)

test("sync · a value a client can't send holds back nothing else, then follows the server again", function()
	const w = world(1)
	const client = w.clients[1]
	const function accept(): boolean
		return true
	end
	const a, b = w.server("a", 0, accept, "global"), w.server("b", 0, accept, "global")
	client.inst:start()
	w.deliver()
	const warnings = env.warnings(function()
		refusing(w)
		const ca, cb = client.sync("a", 0), client.sync("b", 0)
		ca:set(1)
		cb:set(cyclic())
		w.step()
		w.step()
		expect(a() == 1 and b() == 0, "the good value arrives")
		ca:set(2)
		w.step()
		w.step()
		b:set(5)
		a:set(6)
		w.step()
		w.step()
		expect(cb() == 5 and ca() == 6, "both follow the server")
	end)
	w.destroy()
	expect(#warnings == 1 and string.find(warnings[1], '"b"', 1, true) ~= nil, "it names the key")
end)

test("sync · a write that reaches the server before its signal is announced still rolls back", function()
	const w = world(2)
	const early, late = w.clients[1], w.clients[2]
	early.inst:start()
	w.deliver()
	const round = w.server("round", "lobby") -- its announcement to `early` waits for the next flush
	late.inst:start()
	w.deliver()
	const copy = late.sync("round", "lobby")
	copy:set("hacked")
	late.inst:flush()
	w.deliver()
	for _ = 1, 3 do
		w.step()
	end
	expect.eq({ round(), copy(), early.sync("round")() }, { "lobby", "lobby", "lobby" }, "no side keeps the write")
	w.destroy()
end)

test("sync · a leaving player's values are all dropped when their cleanup declares signals", function()
	const w = world(0)
	local kept = 0
	for trial = 1, 40 do
		const client = w.addClient()
		w.serverInst:receive(client)
		const signals = {}
		for i = 1, 6 do
			const signal = w.server(`signal {trial} {i}`, 0)
			signal:of(client):set(i)
			signal:of(client):onDestroy(function()
				for k = 1, 9 do
					w.server(`extra {trial} {i} {k}`, 0)
				end
			end)
			signals[i] = signal
		end
		w.serverInst:playerRemoving(client)
		for _, signal in signals do
			kept += signal._ownCount
		end
	end
	w.destroy()
	expect.eq(kept, 0, "no value is left behind")
end)

test.roblox("sync · unreliable packets count every keypoint of a sequence", function()
	const w = world(1)
	const client = w.clients[1]
	client.inst:start()
	w.deliver()
	const keypoints = {}
	for i = 0, 9 do
		keypoints[i + 1] = NumberSequenceKeypoint.new(i / 9, 0)
	end
	const signals = {}
	for i = 1, 20 do
		signals[i] = w.server(`fade {i}`, false):unreliable()
	end
	w.step()
	table.clear(w.log)
	for _, signal in signals do
		signal:set(NumberSequence.new(keypoints))
	end
	w.serverInst:flush()
	local pairsSent = 0
	for _, entry in w.log do
		const count = entry.n // 2
		pairsSent += count
		expect(entry.unreliable and count <= 7, "at most seven 124-byte values fit in one packet")
	end
	w.destroy()
	expect.eq(pairsSent, 20, "every value is sent")
end)
