--!strict
--[[
Property-based tests for Flux Sync (Bugs B071-B084).
]]

const env: any = if game ~= nil
	then require(game:GetService("ReplicatedStorage"):WaitForChild("Flux.lib"):WaitForChild("env")) :: any
	else require("../lib/env") :: any
const SyncMod: any = if game ~= nil
	then require(game:GetService("ReplicatedStorage"):WaitForChild("Flux"):WaitForChild("Sync")) :: any
	else require("../../src/Sync") :: any
const Prop: any = if game ~= nil
	then require(game:GetService("ReplicatedStorage"):WaitForChild("Flux.lib"):WaitForChild("Prop")) :: any
	else require("../lib/Prop") :: any

const Flux = env.Flux
const sert = env.sert
const test = sert.test
const flush = Flux.flush
const createSync = SyncMod._internal.create

const function assertEq(actual: any, expected: any, msg: string)
	if actual ~= expected then
		if actual == actual or expected == expected then
			error(`{msg}: expected {Prop.format(expected)}, got {Prop.format(actual)}`, 2)
		end
	end
end

type LoopbackWorld = {
	server: any,
	serverInst: any,
	clients: { any },
	toServer: { any },
	log: { any },
	addClient: () -> any,
	dropPlayer: (client: any) -> (),
	deliver: () -> (),
	step: () -> (),
	settle: () -> (),
	joinAll: () -> (),
	destroy: () -> (),
}

const function makeWorld(count: number, dropUnreliable: boolean?): LoopbackWorld
	const w: any = { clients = {}, toServer = {}, log = {} }
	const function serverRemote(unreliable: boolean)
		return {
			FireClient = function(_: any, player: any, ...: any)
				const entry: any = table.pack(...)
				entry.to, entry.unreliable = player, unreliable
				table.insert(w.log, entry)
				if not (unreliable and dropUnreliable) then
					table.insert(player.inbox, table.pack(...))
				end
			end,
			FireAllClients = function(_: any, ...: any)
				const entry: any = table.pack(...)
				entry.to, entry.unreliable = "all", unreliable
				table.insert(w.log, entry)
				if not (unreliable and dropUnreliable) then
					for _, client in w.clients do
						table.insert(client.inbox, table.pack(...))
					end
				end
			end,
		}
	end
	const server, serverInst = createSync(true, serverRemote(false), serverRemote(true))
	w.server, w.serverInst = server, serverInst

	function w.addClient()
		const client: any = { Name = `Player{#w.clients + 1}`, inbox = {} }
		client.sync, client.inst = createSync(false, {
			FireServer = function(_: any, ...: any)
				table.insert(w.toServer, table.pack(client, ...))
			end,
		})
		table.insert(w.clients, client)
		return client
	end
	for _ = 1, count do
		w.addClient()
	end

	function w.dropPlayer(client: any)
		const idx = table.find(w.clients, client)
		if idx ~= nil then
			table.remove(w.clients, idx)
		end
		serverInst:playerRemoving(client)
	end

	function w.deliver()
		local busy = true
		while busy do
			busy = false
			const msg = table.remove(w.toServer, 1)
			if msg ~= nil then
				busy = true
				serverInst:receive(table.unpack(msg, 1, msg.n))
			end
			for _, client in w.clients do
				while #client.inbox > 0 do
					busy = true
					const cmsg = table.remove(client.inbox, 1)
					client.inst:receive(table.unpack(cmsg, 1, cmsg.n))
				end
			end
		end
	end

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
		flush()
	end

	return w
end

-- B071, B072, B075, B079: Validator accept/reject/sanitize/nil-replacement and write scopes
test("prop(sync): validator accept/reject/sanitize/nil-replacement and write scopes hold", function()
	const gen = Prop.record({
		mode = Prop.elements({ "acceptRaw", "acceptNil", "sanitize", "reject", "directWrite", "otherPlayerWrite" }),
		scope = Prop.elements({ "player", "global" }),
		initVal = Prop.int(0, 50),
		clientVal = Prop.int(51, 100),
		sanitizedVal = Prop.int(101, 150),
	})

	Prop.forAll("sync-validator-semantics", gen, function(case: { [string]: any })
		const w = makeWorld(2)
		const ok, err = pcall(function()
			const p1, p2 = w.clients[1], w.clients[2]
			const sNode = w.server("Score", case.initVal)
			const c1 = p1.sync("Score", case.initVal)
			const c2 = p2.sync("Score", case.initVal)

			sNode:validate(function(player: any, val: any): (boolean, any)
				if case.mode == "acceptRaw" then
					return true
				elseif case.mode == "acceptNil" then
					return true, nil
				elseif case.mode == "sanitize" then
					return true, case.sanitizedVal
				elseif case.mode == "reject" then
					return false
				elseif case.mode == "directWrite" then
					sNode:of(player):set(case.sanitizedVal)
					return true, -999 -- must NOT overwrite validator's direct write
				else
					-- Writing a DIFFERENT player's override must NOT suppress accepting `player`'s write!
					sNode:of(p2):set(case.sanitizedVal)
					return true
				end
			end, case.scope)

			w.joinAll()

			c1:set(case.clientVal)
			w.settle()

			if case.mode == "acceptRaw" then
				assertEq(c1:peek(), case.clientVal, "acceptRaw keeps client value")
				if case.scope == "global" then
					assertEq(c2:peek(), case.clientVal, "global scope broadcasts to p2")
					assertEq(sNode:peek(), case.clientVal, "global scope writes root")
				else
					assertEq(c2:peek(), case.initVal, "player scope does not leak to p2")
					assertEq(sNode:of(p1):peek(), case.clientVal, "player scope writes :of(p1)")
				end
			elseif case.mode == "acceptNil" then
				assertEq(c1:peek(), nil, "validator returning (true, nil) explicitly stores nil")
				if case.scope == "global" then
					assertEq(c2:peek(), nil, "global nil propagates to p2")
				else
					assertEq(c2:peek(), case.initVal, "player nil stays isolated from p2")
				end
			elseif case.mode == "sanitize" then
				assertEq(c1:peek(), case.sanitizedVal, "sanitized replacement applied and echoed")
			elseif case.mode == "reject" then
				assertEq(c1:peek(), case.initVal, "rejected write rolls back to server value")
				assertEq(c2:peek(), case.initVal, "p2 unaffected on reject")
			elseif case.mode == "directWrite" then
				assertEq(c1:peek(), case.sanitizedVal, "validator direct write wins over return value")
			elseif case.mode == "otherPlayerWrite" then
				assertEq(c1:peek(), case.clientVal, "other-player write did not clobber validating player")
				assertEq(c2:peek(), case.sanitizedVal, "other-player override propagated to p2")
			end
		end)
		w.destroy()
		if not ok then
			error(err, 0)
		end
	end, { trials = 45 })
end)

-- B073, B078: Random multi-client server/client mutations converge to exact per-player model
test("prop(sync): random multi-client server/client mutations converge to exact per-player model", function()
	const opGen = Prop.record({
		kind = Prop.elements({ "serverGlobal", "serverPlayer", "clearPlayer", "clientWrite", "lateJoin" }),
		key = Prop.elements({ "hp", "gold", "zone" }),
		playerIdx = Prop.int(1, 2),
		val = Prop.optional(Prop.int(-50, 50), 0.15),
	})
	const gen = Prop.actions(opGen, 4, 18)

	Prop.forAll("sync-multi-client-model", gen, function(ops: { { [string]: any } })
		const w = makeWorld(2)
		const ok, err = pcall(function()
			const keys = { "hp", "gold", "zone" }
			const sNodes: { [string]: any } = {}
			const globalModel: { [string]: any } = {}
			const ownModel: { [string]: { [any]: { has: boolean, val: any } } } = {}

			for _, k in keys do
				globalModel[k] = 0
				ownModel[k] = {}
				sNodes[k] = w.server(k, 0):validate(function(_p: any, v: any): (boolean, any)
					-- Accept positive numbers per-player, reject negative/nil
					if type(v) == "number" and v >= 0 then
						return true
					end
					return false
				end)
			end

			for _, client in w.clients do
				for _, k in keys do
					client.sync(k, 0)
				end
			end
			w.joinAll()

			const function expectedFor(k: string, player: any): any
				const entry = ownModel[k][player]
				if entry ~= nil and entry.has then
					return entry.val
				end
				return globalModel[k]
			end

			local lateJoined = false
			for _, op in ops do
				const k = op.key
				const client = w.clients[((op.playerIdx - 1) % #w.clients) + 1]
				if op.kind == "serverGlobal" then
					sNodes[k]:set(op.val)
					globalModel[k] = op.val
				elseif op.kind == "serverPlayer" then
					sNodes[k]:of(client):set(op.val)
					ownModel[k][client] = { has = true, val = op.val }
				elseif op.kind == "clearPlayer" then
					sNodes[k]:clear(client)
					ownModel[k][client] = nil
				elseif op.kind == "clientWrite" then
					client.sync(k, nil):set(op.val)
					if type(op.val) == "number" and op.val >= 0 then
						ownModel[k][client] = { has = true, val = op.val }
					end
				elseif op.kind == "lateJoin" and not lateJoined then
					lateJoined = true
					const newcomer = w.addClient()
					for _, keyName in keys do
						newcomer.sync(keyName, -1)
					end
					newcomer.inst:start()
				end
				w.settle()

				for _, c in w.clients do
					for _, keyName in keys do
						assertEq(
							c.sync(keyName):peek(),
							expectedFor(keyName, c),
							`client {c.Name} key "{keyName}" matches authoritative model`
						)
					end
				end
			end
		end)
		w.destroy()
		if not ok then
			error(err, 0)
		end
	end, { trials = 35 })
end)

-- B074: Rejected/sanitized writes always roll back reliably even on unreliable signals
test("prop(sync): rejected/sanitized writes always roll back reliably even on unreliable signals", function()
	const gen = Prop.record({
		initVal = Prop.int(0, 50),
		attempts = Prop.array(Prop.int(-50, 100), 2, 8),
		sanitize = Prop.bool(),
	})

	Prop.forAll("sync-unreliable-rollback", gen, function(case: { [string]: any })
		-- Drop ALL unreliable server->client traffic to prove rollback rides on reliable channel!
		const w = makeWorld(1, true)
		const ok, err = pcall(function()
			const p1 = w.clients[1]
			const sSig = w.server("Pos", case.initVal)
				:unreliable(true)
				:validate(function(_p: any, v: any): (boolean, any)
					if type(v) == "number" and v >= 0 and v <= 50 then
						return true
					elseif case.sanitize and type(v) == "number" then
						return true, math.clamp(v, 0, 50)
					end
					return false
				end)
			const cSig = p1.sync("Pos", case.initVal)
			w.joinAll()

			local expected = case.initVal
			for _, attempt in case.attempts do
				cSig:set(attempt)
				w.settle()
				if attempt >= 0 and attempt <= 50 then
					expected = attempt
				elseif case.sanitize then
					expected = math.clamp(attempt, 0, 50)
				end
				assertEq(
					cSig:peek(),
					expected,
					"unreliable signal rollback/sanitization arrived reliably despite dropped unreliable traffic"
				)
				assertEq(sSig:of(p1):peek(), expected, "server authoritative value matches")
			end
		end)
		w.destroy()
		if not ok then
			error(err, 0)
		end
	end, { trials = 40 })
end)

-- B076, B083, B084: Namespace/signal guards, player :of/:clear/Destroy, and kicked-player mid-validator safety
test(
	"prop(sync): namespace/signal guards, player :of/:clear/Destroy, and kicked-player mid-validator safety",
	function()
		const gen = Prop.record({
			key = Prop.string(6),
			initVal = Prop.int(0, 50),
			kickOnAccept = Prop.bool(),
			badScope = Prop.elements({ "team", "all", "", "PLAYERS" }),
		})

		Prop.forAll("sync-guards-and-kick", gen, function(case: { [string]: any })
			const w = makeWorld(2)
			const ok, err = pcall(function()
				const p1 = w.clients[1]
				const safeKey = `k_{case.key}`
				const s1 = w.server(safeKey, case.initVal)
				assertEq(w.server(safeKey)(), s1(), "lookup sees the declaration")
				assertEq(w.server.get(safeKey), w.server(safeKey), "lookups reuse one view")

				-- Root synced signal cannot be destroyed directly
				assertEq(
					pcall(function()
						s1:Destroy()
					end),
					false,
					"SyncSignal:Destroy must error"
				)

				-- Invalid write scope must error
				assertEq(
					pcall(function()
						s1:validate(function()
							return true
						end, case.badScope)
					end),
					false,
					"invalid write scope rejected"
				)

				-- Player override Destroy clears only that player's override
				const p1View = s1:of(p1)
				p1View:set(case.initVal + 10)
				p1View:Destroy()
				assertEq(s1:of(p1):peek(), case.initVal, "PlayerSignal:Destroy clears override back to global")

				-- Yielding validator must be closed & rejected cleanly
				const sYield = w.server("YieldKey", case.initVal):validate(function()
					coroutine.yield()
					return true
				end)
				const cYield = p1.sync("YieldKey", case.initVal)

				-- Kicked player mid-validator (both accept and reject paths) must not crash or revive player
				const sKick = w.server("KickKey", case.initVal):validate(function(pl: any, _v: any): boolean
					w.dropPlayer(pl)
					return case.kickOnAccept
				end)
				const cKick = p1.sync("KickKey", case.initVal)
				w.joinAll()

				env.warnings(function()
					cYield:set(case.initVal + 5)
					w.settle()
				end)
				assertEq(cYield:peek(), case.initVal, "yielding validator rejected and rolled back")
				assertEq(sYield:peek(), case.initVal, "yielding validator left server unchanged")

				cKick:set(case.initVal + 7)
				w.settle()
				-- Server must remain clean and not crash on subsequent flush
				sKick:set(case.initVal + 8)
				w.settle()
			end)
			w.destroy()
			if not ok then
				error(err, 0)
			end
		end, { trials = 35 })
	end
)

-- B077, B080: Adversarial client payloads, duplicate IDs, and >256 chunking survive safely
test("prop(sync): adversarial client payloads, duplicate IDs, and >256 chunking survive safely", function()
	const gen = Prop.record({
		keyCount = Prop.int(260, 290),
		dupCount = Prop.int(2, 10),
		finalVal = Prop.int(1, 500),
		junkPayload = Prop.oneOf({ Prop.int(-10, 10) :: any, Prop.string(5) :: any, Prop.bool() :: any }),
	})

	Prop.forAll("sync-adversarial-and-chunking", gen, function(case: { [string]: any })
		const w = makeWorld(1)
		const ok, err = pcall(function()
			const p1 = w.clients[1]
			const sTarget = w.server("Target", 0)
			local valCalls = 0
			sTarget:validate(function(_p: any, v: any): boolean
				valCalls += 1
				return type(v) == "number"
			end)
			const cTarget = p1.sync("Target", 0)

			-- Register >256 keys to exercise chunking (> MAX_BATCH_PAIRS = 256)
			for i = 1, case.keyCount do
				const k = `bulk_{i}`
				w.server(k, 0):validate(function()
					return true
				end)
				p1.sync(k, 0)
			end
			w.joinAll()

			-- 1. Adversarial malformed payloads must never crash server
			w.serverInst:receive(p1, case.junkPayload)
			w.serverInst:receive(p1, 999, "nonexistent_id", 123, 456, {})

			-- 2. Duplicate IDs in a single client batch deduplicate to the last value (1 validator call!)
			const targetId = sTarget._id
			const args: { any } = { p1 }
			for d = 1, case.dupCount do
				table.insert(args, targetId)
				table.insert(args, if d == case.dupCount then case.finalVal else d)
			end
			valCalls = 0
			w.serverInst:receive(table.unpack(args))
			w.settle()
			assertEq(valCalls, 1, "duplicate IDs in single batch run validator exactly once")
			assertEq(sTarget:of(p1):peek(), case.finalVal, "deduplicated batch keeps last value")
			-- Accepted client writes do NOT echo back to the sending client (no redundant echo)
			assertEq(cTarget:peek(), 0, "accepted raw batch did not spuriously echo back to sender")

			-- 3. Flushing >256 dirty client keys chunks cleanly so ALL arrive
			for i = 1, case.keyCount do
				p1.sync(`bulk_{i}`, nil):set(i)
			end
			w.settle()
			assertEq(w.server("bulk_1", nil):of(p1):peek(), 1, "chunked key 1 arrived")
			assertEq(w.server(`bulk_{case.keyCount}`, nil):of(p1):peek(), case.keyCount, "chunked last key arrived")
		end)
		w.destroy()
		if not ok then
			error(err, 0)
		end
	end, { trials = 8 })
end)

-- B081, B082: NaN values deduplicate and pre-handshake client writes wake on join without spinning
test("prop(sync): NaN values deduplicate and pre-handshake client writes wake on join without spinning", function()
	const gen = Prop.record({
		preVal = Prop.int(1, 100),
		nanWrites = Prop.int(2, 6),
		postVal = Prop.int(101, 200),
	})

	Prop.forAll("sync-nan-and-prehandshake", gen, function(case: { [string]: any })
		const w = makeWorld(1)
		const ok, err = pcall(function()
			const p1 = w.clients[1]
			const sPre = w.server("Pre", 0):validate(function()
				return true
			end)
			const cPre = p1.sync("Pre", 0)
			const sNan = w.server("Nan", 0):validate(function()
				return true
			end)
			const cNan = p1.sync("Nan", 0)

			-- Pre-handshake client write BEFORE join must not spin dirty flag
			cPre:set(case.preVal)
			w.step()
			assertEq(w.toServer[1], nil, "pre-handshake client does not send before start()")

			-- Now complete handshake; pre-handshake write MUST wake and reach server!
			p1.inst:start()
			w.settle()
			assertEq(sPre:of(p1):peek(), case.preVal, "pre-handshake client write flushed after handshake")

			-- Repeated NaN writes must deduplicate and settle with zero infinite echo
			for _ = 1, case.nanWrites do
				sNan:set(0 / 0)
				w.step()
			end
			const logBefore = #w.log
			w.settle()
			assertEq(#w.log, logBefore, "NaN settled with zero spin traffic")
			assert(cNan:peek() ~= cNan:peek(), "client holds NaN")

			-- Recover from NaN to finite value
			sNan:set(case.postVal)
			w.settle()
			assertEq(cNan:peek(), case.postVal, "recovered from NaN to finite value")
		end)
		w.destroy()
		if not ok then
			error(err, 0)
		end
	end, { trials = 30 })
end)

-- INV-31: Sync.ready rejects runtime mutation attempts across server and client
test("prop(sync): Sync.ready rejects runtime mutation attempts across server and client", function()
	const gen = Prop.record({
		isServer = Prop.bool(),
		badVal = Prop.oneOf({
			Prop.bool() :: any,
			Prop.int(-10, 10) :: any,
			Prop.string(4) :: any,
			Prop.constant(nil) :: any,
		}),
		useSetMethod = Prop.bool(),
	})

	Prop.forAll("sync-inv31-ready-readonly", gen, function(case: { [string]: any })
		const noopRemote = {
			FireClient = function() end,
			FireAllClients = function() end,
			FireServer = function() end,
		}
		const ns, inst = createSync(case.isServer, noopRemote, noopRemote)
		const ok, err = pcall(function()
			const expected = case.isServer
			assertEq(ns.ready(), expected, "initial Sync.ready value matches role")
			const okWrite = pcall(function()
				if case.useSetMethod then
					(ns.ready :: any):set(case.badVal)
				else
					(ns.ready :: any)(case.badVal, true)
				end
			end)
			assertEq(okWrite, false, "Sync.ready must reject runtime mutation")
			assertEq(ns.ready(), expected, "Sync.ready value unchanged after rejected write")
		end)
		inst:destroy()
		flush()
		if not ok then
			error(err, 0)
		end
	end, { trials = 40 })
end)
