--!strict
--!optimize 2
--[[
Network-synchronized signals shared between the server and clients. Writes batch once per frame over a single
`RemoteEvent` (or `UnreliableRemoteEvent`), and clients sync automatically on join.

```luau
-- Shared
const round = Flux.Sync("Round", "Lobby")
const coins = Flux.Sync("Coins", 0)
const theme = Flux.Sync("Theme", "Dark", function(_player, value)
	return value == "Dark" or value == "Light" -- clients write their own per-player value by default
end)

-- Server
round:set("Fighting") -- every client
coins:of(player):set(250) -- only that player

-- Client
Flux.new "TextLabel" {
	Text = function()
		return `{round()}: {coins()} coins`
	end,
}
theme:set("Light") -- optimistic; rolled back if the server rejects it
```

[Open Documentation](https://flux.kohl.gg/guide/concepts/sync)
]]

const Compat, Graph = require("./Compat"), require("./Graph")
const Instance, compatTask, compatTypeof, warn = Compat.Instance, Compat.task, Compat.typeof, Compat.warn
const SignalMT: any = Graph._internal.SignalMT
const rawGet, rawSet, rawDestroy, registerClean =
	SignalMT.get, Graph._internal.rawSet, Graph._internal.rawDestroy, Graph._internal.register
const cachedPlayers = if Compat.isRoblox then Compat.getService("Players") else nil

--[[
Target write scope for validated client writes on a `SyncSignal<T>`: `"player"` (default, writes to `:of(player)`) or
`"global"` (writes to the shared signal and replicates to every client).

[Open Documentation](https://flux.kohl.gg/guide/concepts/sync#client-writes)
]]
export type SyncWriteScope = "player" | "global"
--[[
Validates an untrusted client write on the server (`fn(player, value)`). `value` is typed `unknown` so validators
narrow untrusted payloads before storing. Return `true` to accept (`true, replacement` to store `replacement`), or
`false`/`nil` to reject without yielding.

[Open Documentation](https://flux.kohl.gg/guide/concepts/sync#client-writes)
]]
export type Validator<T> = (player: Player, value: unknown) -> (boolean?, ...T?)
--- @ignore
type NodeSelf = { read __fluxNode: true }
--- @ignore
type SyncStateSelf<T> = { read __fluxState: true, read __fluxProp: T }
--- @ignore
type SyncSelf<T> = { read __fluxNode: true, read __fluxSync: true, read __fluxProp: T }

--[[
Signal synchronized between the server and clients. Server writes replicate to all clients, and client writes run
through a server-side validator.

[Open Documentation](https://flux.kohl.gg/guide/concepts/sync#creating-a-synced-signal)
]]
export type SyncSignal<T = unknown> = setmetatable<
	{
		--[[
	Reads the signal's current value without subscribing the caller.

	[Open Documentation](https://flux.kohl.gg/guide/concepts/signals#reading-a-signal)
	]]
		read peek: (self: NodeSelf) -> T,
		--[[
	Reads the signal's current value (`node()` does the same) and subscribes the active reaction.

	[Open Documentation](https://flux.kohl.gg/guide/concepts/signals#reading-a-signal)
	]]
		read get: (self: NodeSelf) -> T,
		--[[
	Writes `value` and schedules replication when changed. Pass `force = true` to notify dependents anyway.

	[Open Documentation](https://flux.kohl.gg/guide/concepts/signals#updating-a-signal)
	]]
		read set: (self: SyncStateSelf<T>, value: T, force: boolean?) -> T,
		--[[
	Notifies dependents without changing the value, or updates it untracked via `fn(current)` when `fn` is provided.

	[Open Documentation](https://flux.kohl.gg/guide/concepts/signals#transforming-or-forcing-an-update)
	]]
		read update: (self: SyncStateSelf<T>, fn: ((current: T) -> T)?) -> SyncSignal<T>,
		--[[
	Throws on root `SyncSignal` handles (they cannot be destroyed directly). Use `:clear(player)` to clear a player's
	override, or call `:Destroy()` on a per-player `:of(player)` handle.

	[Open Documentation](https://flux.kohl.gg/guide/concepts/sync#per-player-values)
	]]
		read Destroy: (self: NodeSelf) -> (),
		--[[
	Registers `fn` to run with the signal's last value when destroyed. Root signals cannot be destroyed directly;
	`onDestroy` fires on per-player `:of(player)` handles.

	[Open Documentation](https://flux.kohl.gg/guide/concepts/signals#destroying-a-signal)
	]]
		read onDestroy: (self: NodeSelf, fn: (oldValue: T) -> ()) -> (),
		--- @ignore
		read __fluxNode: true,
		--- @ignore
		read __fluxState: true,
		--- @ignore
		read __fluxSync: true,
		--- @ignore
		read __fluxProp: T,
		--- @ignore
		read __fluxWrite: nil,
		--[[
	Returns a per-player signal on the server whose writes replicate only to `player` (returns `self` on the client).

	[Open Documentation](https://flux.kohl.gg/guide/concepts/sync#per-player-values)
	]]
		read of: (self: SyncSelf<T>, player: Player) -> Graph.State<T>,
		--[[
	Clears `player`'s per-player override on the server so they see the shared value again.

	[Open Documentation](https://flux.kohl.gg/guide/concepts/sync#per-player-values)
	]]
		read clear: (self: SyncSelf<T>, player: Player) -> (),
		--[[
	Sets the server-side validator that permits client writes (`nil` makes the signal server-only). Accepted writes
	target `self:of(player)` by default (`"player"`); pass `"global"` to broadcast accepted client writes to all
	clients.

	[Open Documentation](https://flux.kohl.gg/guide/concepts/sync#client-writes)
	]]
		read validate: (self: SyncSelf<T>, fn: Validator<T>?, scope: SyncWriteScope?) -> SyncSignal<T>,
		--[[
	Configures this signal to replicate server-to-client updates over an `UnreliableRemoteEvent` instead of a reliable
	`RemoteEvent` (`enabled` defaults to `true`). Client writes and rollbacks always stay reliable.

	[Open Documentation](https://flux.kohl.gg/guide/concepts/sync#unreliable-signals)
	]]
		read unreliable: (self: SyncSelf<T>, enabled: boolean?) -> SyncSignal<T>,
	},
	Graph.StateOperators<T>
>
--[[
Replicated signal namespace exposed as `Flux.Sync`. Call `Flux.Sync(key, initial, validate?, scope?)` to declare a
writable signal and keep that typed handle for writes. `Flux.Sync(key)` returns a read-only view, creating a pending
signal if needed. `Flux.Sync.get(key)` only looks up existing signals. Read `Flux.Sync.ready` for initial sync
completion and call `Flux.Sync.flush()` to send pending updates.

[Open Documentation](https://flux.kohl.gg/guide/concepts/sync)
]]
export type SyncNamespace = setmetatable<
	{
		--[[
		Sends all pending synced changes immediately instead of waiting for the end of the frame.

		[Open Documentation](https://flux.kohl.gg/guide/concepts/sync#how-changes-travel)
		]]
		read flush: () -> (),
		--[[
		Returns a read-only view of an already-declared synced signal for `key`, or `nil` if none exists (never creates or
		announces a signal).

		[Open Documentation](https://flux.kohl.gg/guide/concepts/sync#creating-a-synced-signal)
		]]
		read get: (key: string) -> Graph.Node<unknown>?,
		--[[
		Read-only node that is `true` on the server and turns `true` on the client once the initial sync arrives.
		Strictly read-only at runtime (`:set`, `:update`, `:Destroy`, and call-writes throw).

		[Open Documentation](https://flux.kohl.gg/guide/concepts/sync#creating-a-synced-signal)
		]]
		read ready: Graph.Node<boolean>,
	},
	{
		read __call: (<T>(
			self: unknown,
			key: string,
			initial: T,
			validate: Validator<T>?,
			scope: SyncWriteScope?
		) -> SyncSignal<T>) & ((self: unknown, key: string) -> Graph.Node<unknown>),
	}
>
type Synced = { [string]: any }
type Sync = { [string]: any }
const MAX_BATCH_PAIRS, MAX_UNRELIABLE_BYTES, MAX_UNRELIABLE_PAIRS, MAX_ROLLBACKS_PER_FRAME, MAX_UNVALIDATED_ROLLBACKS, VALIDATOR_DONE: any =
	256, 800, 32, 16, 4, table.freeze({})
const instances: { [Sync]: true }, reliableBuf: { any }, unreliableBuf: { any }, scopedBuf: { Synced } = {}, {}, {}, {}
local default: Sync?, dirtyCount, wakeHook: (() -> ())?, validatorRunner: thread? = nil, 0, nil, nil
local ensureServerRemotes: (sync: Sync) -> (any, any)

const function newSignal(initial: any, mt: any): any
	return setmetatable(Graph.signal(initial) :: any, mt)
end
const function isReservedKey(key: string): boolean
	return key == "ready" or key == "flush" or key == "get"
end
const sameValue = Graph._internal.sameValue
const function checkWriteScope(scope: any, level: number): SyncWriteScope?
	if scope ~= nil and scope ~= "player" and scope ~= "global" then
		error(`Flux.Sync: write scope must be "player" or "global", got {tostring(scope)}`, level)
	end
	return scope
end
@native
const function markDirty(sync: Sync)
	if not sync._dirty and not sync.localOnly then
		sync._dirty, dirtyCount = true, dirtyCount + 1
		if dirtyCount == 1 and wakeHook ~= nil then
			wakeHook()
		end
	end
end
@native
const function clearDirty(sync: Sync)
	if sync._dirty then
		sync._dirty, dirtyCount = false, dirtyCount - 1
	end
end
@native
const function pushEntry(rn: number, un: number, entry: Synced, value: any): (number, number)
	if entry._unreliable then
		unreliableBuf[un + 1], unreliableBuf[un + 2] = entry._id, value
		return rn, un + 2
	end
	reliableBuf[rn + 1], reliableBuf[rn + 2] = entry._id, value
	return rn + 2, un
end
@native
const function nodeValue(sig: any): any
	const inner = rawget(sig, 1)
	return if inner ~= nil then inner[1] else nil
end
@native
const function valueFor(entry: Synced, player: any): any
	const own = entry._own
	return nodeValue(if own ~= nil then own[player] or entry else entry)
end
@native
const function markPlayer(sync: Sync, entry: Synced, player: any, mapKey: string)
	if sync.localOnly then
		return
	end
	const map = sync[mapKey]
	const dirty = map[player] or {}
	map[player], dirty[entry], sync.dirtyPlayers[player] = dirty, true, true
	markDirty(sync)
end
const function readyReadOnly()
	error("Flux.Sync.ready is read-only", 2)
end
@native
const function written(sync: Sync, entry: Synced, player: any?)
	if not sync.isServer then
		sync.outDirty[entry] = true
		if sync.joined then
			markDirty(sync)
		end
		return
	elseif sync.validating == entry and (player == nil or player == sync.validatingPlayer) then
		sync.wrote = true
	end
	if sync.localOnly then
		return
	elseif player == nil then
		sync.globalDirty[entry] = true
		markDirty(sync)
	else
		markPlayer(sync, entry, player, "playerDirty")
	end
end
const function drop(entry: Synced, player: any): boolean
	const own = entry._own
	const mine = own and own[player]
	if own == nil or mine == nil then
		return false
	end
	own[player], entry._ownCount, mine._owner = nil, entry._ownCount - 1, nil
	entry._own = if entry._ownCount == 0 then nil else own
	rawDestroy(mine)
	return true
end

const ReadyMT: any = table.clone(SignalMT)
ReadyMT.__index, ReadyMT.__readOnly, ReadyMT.set, ReadyMT.update = ReadyMT, true, readyReadOnly, readyReadOnly
ReadyMT.__call = function(self: any, ...: any): any
	if select("#", ...) == 0 then
		return rawGet(self)
	end
	error("Flux.Sync.ready is read-only", 2)
end
ReadyMT.Destroy = function()
	error("Flux.Sync.ready cannot be destroyed directly", 2)
end
table.freeze(ReadyMT)
const function update(self: any, fn: ((any) -> any)?): any
	if fn == nil then
		self:set(nodeValue(self), true)
	elseif type(fn) ~= "function" then
		error(`Flux.Sync: SyncSignal:update expects a function or nil, got {compatTypeof(fn)}`, 2)
	else
		const cur = self:peek()
		self:set(if Graph.isTracking()
			then Graph.untrack(function()
				return fn(cur)
			end)
			else fn(cur))
	end
	return self
end
@native
const function setSynced(self: Synced, value: any, force: boolean?): any
	if rawget(self :: any, 1) == nil then
		return rawSet(self, value, force)
	end
	const old, player = nodeValue(self), self._player
	const owner: Synced? = if player ~= nil then self._owner else self
	rawSet(self, value, force)
	if owner ~= nil then
		const sync = owner._sync
		if sync.isServer and sync.validating == owner and (player == nil or player == sync.validatingPlayer) then
			sync.wrote = true
		end
		owner._touched = if player == nil then true else owner._touched
		if force or not sameValue(old, value) then
			written(sync, owner, player)
		end
	end
	return value
end

--- @ignore
const SyncMT: any = table.clone(SignalMT)
--- @ignore
const PlayerMT: any = table.clone(SignalMT)
SyncMT.__index, SyncMT.update, SyncMT.set = SyncMT, update, setSynced
PlayerMT.__index, PlayerMT.update, PlayerMT.set = PlayerMT, update, setSynced
function SyncMT.Destroy()
	error("Flux.Sync: synced signals cannot be destroyed directly", 2)
end
@native
function SyncMT.of(self: Synced, player: any): any
	const sync = self._sync
	if not sync.isServer then
		return self
	elseif player == nil then
		error("Flux.Sync: SyncSignal:of expects a Player, got nil", 2)
	end
	const own = self._own
	if own and own[player] then
		return own[player]
	elseif sync.gone[player] then
		error(`Flux.Sync: {player} has left; "{self._key}" no longer has a per-player value`, 2)
	elseif Compat.isRoblox and sync == default and not sync.localOnly then
		const players = Compat.getService("Players")
		if
			compatTypeof(player) ~= "Instance"
			or not (player :: Instance):IsA("Player")
			or (players ~= nil and not (player :: Instance):IsDescendantOf(players))
		then
			error(`Flux.Sync: {tostring(player)} is not an active Player for "{self._key}"`, 2)
		end
	end
	const node: Synced, map = newSignal(nodeValue(self), PlayerMT), own or {}
	node._owner, node._player, self._own, map[player], self._ownCount = self, player, map, node, self._ownCount + 1
	if sync.globalDirty[self] then
		markPlayer(sync, self, player, "playerDirty")
	end
	return node
end
function SyncMT.clear(self: Synced, player: any)
	const sync = self._sync
	if sync.isServer and sync.validating == self and player == sync.validatingPlayer then
		sync.wrote = true
	end
	if drop(self, player) then
		written(sync, self, player)
	end
end
function PlayerMT.Destroy(self: Synced)
	if self._owner then
		SyncMT.clear(self._owner, self._player)
	else
		rawDestroy(self)
	end
end
function SyncMT.validate(self: Synced, fn: Validator<any>?, scope: SyncWriteScope?): any
	if fn ~= nil and type(fn) ~= "function" then
		error(`Flux.Sync: validator must be a function or nil, got {compatTypeof(fn)}`, 2)
	end
	self._validator, self._writeScope = fn, checkWriteScope(scope, 3) or "player"
	return self
end
function SyncMT.unreliable(self: Synced, enabled: boolean?): any
	self._unreliable = enabled ~= false
	return self
end
table.freeze(SyncMT)
table.freeze(PlayerMT)
registerClean(PlayerMT, PlayerMT.Destroy)

const function assignServerId(sync: Sync, entry: Synced)
	if not sync.isServer or entry._id ~= nil then
		return
	end
	const n = sync.count
	const id = if n < 256
		then string.char(n)
		elseif n < 65536 then string.pack("<I2", n)
		else error("Flux.Sync: more than 65536 synced signals", 4)
	entry._id, sync.count, sync.byId[id] = id, n + 1, entry
	if not sync.localOnly and next(sync.received) ~= nil then
		sync.announce[#sync.announce + 1] = entry
		markDirty(sync)
	end
end
const function createEntry(sync: Sync, key: string, initial: any, deferId: boolean?): Synced
	const entry: Synced = newSignal(initial, SyncMT)
	entry._sync, entry._key, entry._id, entry._writeScope, entry._unreliable, entry._touched, entry._ownCount, entry._lastSent =
		sync, key, nil, "player", false, initial ~= nil, 0, 0
	sync.signals[key] = entry
	if sync.isServer and not deferId then
		assignServerId(sync, entry)
	end
	return entry
end
const function signal(
	sync: Sync,
	key: string,
	initial: any,
	validate: Validator<any>?,
	scope: SyncWriteScope?,
	isLookup: boolean?
): Synced
	if type(key) ~= "string" then
		error(`Flux.Sync: key must be a string, got {compatTypeof(key)}`, 3)
	elseif isReservedKey(key) then
		error(`Flux.Sync: "{key}" is a reserved namespace key`, 3)
	elseif validate ~= nil and type(validate) ~= "function" then
		error(`Flux.Sync: validator must be a function or nil, got {compatTypeof(validate)}`, 3)
	end
	const checkedScope = checkWriteScope(scope, 4)
	local entry = sync.signals[key]
	if entry == nil then
		entry = createEntry(sync, key, initial, isLookup)
	elseif initial ~= nil and not entry._touched then
		entry._touched = true
		rawSet(entry, initial)
		if sync.isServer and not sync.localOnly and entry._id ~= nil then
			sync.globalDirty[entry] = true
			markDirty(sync)
		end
	end
	if not isLookup and sync.isServer and entry._id == nil then
		assignServerId(sync, entry)
	end
	if validate then
		entry._validator, entry._writeScope = validate, checkedScope or "player"
	elseif checkedScope ~= nil then
		entry._writeScope = checkedScope
	end
	return entry
end
@native
const function applyRemote(sync: Sync, entry: Synced?, value: any)
	if entry ~= nil and not sync.outDirty[entry] and not sync.pendingLink[entry] and entry._lastSent <= sync.acked then
		entry._touched = true
		rawSet(entry, value)
	end
end
const function link(sync: Sync, links: any, handshake: boolean)
	if type(links) ~= "table" then
		return
	end
	for id, data in links do
		if type(id) ~= "string" or type(data) ~= "table" or type(data[1]) ~= "string" or isReservedKey(data[1]) then
			continue
		end
		const entry = sync.signals[data[1]] or createEntry(sync, data[1], nil)
		entry._id, sync.byId[id] = id, entry
		if sync.pendingLink[entry] then
			sync.pendingLink[entry], sync.outDirty[entry] = nil, true
			if sync.joined then
				markDirty(sync)
			end
		else
			applyRemote(sync, entry, data[2])
		end
	end
	if handshake and not sync.joined then
		sync.joined = true
		if next(sync.outDirty) ~= nil then
			markDirty(sync)
		end
		rawSet(sync.ready, true)
	end
end
const function validatorLoop()
	local fn: Validator<any>, player: any, value: any = coroutine.yield()
	while true do
		fn, player, value = coroutine.yield(VALIDATOR_DONE, fn(player, value))
	end
end
const function unpackResume(ok: boolean, tag: any, ...: any): (boolean, boolean, number, any, any)
	if not ok then
		return false, false, 0, tag, nil
	elseif tag ~= VALIDATOR_DONE then
		return true, true, 0, nil, nil
	end
	const a, r = ...
	return true, false, select("#", ...), a, r
end
const function isPlayerActive(sync: Sync, player: any): boolean
	if sync.gone[player] or sync.received[player] == nil then
		return false
	elseif Compat.isRoblox and sync == default and not sync.localOnly then
		return compatTypeof(player) == "Instance"
			and (cachedPlayers == nil or (player :: Instance):IsDescendantOf(cachedPlayers))
	end
	return true
end
const function runValidator(
	sync: Sync,
	entry: Synced,
	validator: Validator<any>,
	player: any,
	value: any
): (boolean, any)
	local thread = validatorRunner
	validatorRunner = nil
	if thread == nil then
		thread = coroutine.create(validatorLoop)
		coroutine.resume(thread :: thread)
	end
	sync.validating, sync.validatingPlayer, sync.wrote = entry, player, false
	const ok, yielded, count, accepted, replacement =
		unpackResume(coroutine.resume(thread :: thread, validator, player, value))
	sync.validating, sync.validatingPlayer = nil, nil
	if yielded then
		const okCancel = pcall(compatTask.cancel, thread :: thread)
		if not okCancel or coroutine.status(thread :: thread) == "suspended" then
			coroutine.close(thread :: thread)
		end
		if not entry._yieldWarned then
			entry._yieldWarned = true
			warn(
				`[Flux] Sync validator for "{entry._key}" yielded; validators must not yield, so the write is rejected`
			)
		end
		return false, nil
	elseif not ok then
		const okMsg, msg = pcall(tostring, accepted)
		const errText = if okMsg and type(msg) == "string" then msg else "<error>"
		warn(`[Flux] Sync validator for "{entry._key}" errored: {errText}`)
		return false, nil
	end
	validatorRunner = validatorRunner or thread
	if not accepted or sync.wrote then
		return false, nil
	end
	return true, if count >= 2 then replacement else value
end
const function canQueueRollback(sync: Sync, entry: Synced, player: any): boolean
	const pd, rb = sync.playerDirty[player], sync.rollbackDirty[player]
	if (pd ~= nil and pd[entry]) or (rb ~= nil and rb[entry]) then
		return true
	end
	if entry._validator == nil then
		const unval = sync.unvalRollbackCount[player] or 0
		if unval >= MAX_UNVALIDATED_ROLLBACKS then
			return false
		end
		const total = sync.rollbackCount[player] or 0
		if total >= MAX_ROLLBACKS_PER_FRAME then
			return false
		end
		sync.unvalRollbackCount[player], sync.rollbackCount[player] = unval + 1, total + 1
		return true
	end
	const total = sync.rollbackCount[player] or 0
	if total >= MAX_ROLLBACKS_PER_FRAME then
		return false
	end
	sync.rollbackCount[player] = total + 1
	return true
end
const function applyServer(sync: Sync, entry: Synced, player: any, value: any)
	local accepted, wrote = false, false
	if entry._validator then
		const accept, stored = runValidator(sync, entry, entry._validator, player, value)
		wrote = sync.wrote
		if not isPlayerActive(sync, player) then
			return
		elseif accept then
			accepted = true
			(if entry._writeScope == "global" then entry else SyncMT.of(entry, player)):set(stored)
		end
	end
	if not isPlayerActive(sync, player) then
		return
	elseif not sameValue(valueFor(entry, player), value) then
		const isRejected = not accepted and not wrote
		if isRejected and not canQueueRollback(sync, entry, player) then
			return
		end
		if entry._unreliable then
			markPlayer(sync, entry, player, "rollbackDirty")
		elseif not ((accepted or wrote) and entry._ownCount == 0 and sync.globalDirty[entry]) then
			written(sync, entry, player)
		end
	else
		const pd, rb = sync.playerDirty[player], sync.rollbackDirty[player]
		if pd then
			pd[entry] = nil
		end
		if rb then
			rb[entry] = nil
		end
	end
end
const function copyPrefix16(
	dst: { any },
	offset: number,
	a1: any,
	a2: any,
	a3: any,
	a4: any,
	a5: any,
	a6: any,
	a7: any,
	a8: any,
	a9: any,
	a10: any,
	a11: any,
	a12: any,
	a13: any,
	a14: any,
	a15: any,
	a16: any
)
	dst[offset + 1], dst[offset + 2], dst[offset + 3], dst[offset + 4] = a1, a2, a3, a4
	dst[offset + 5], dst[offset + 6], dst[offset + 7], dst[offset + 8] = a5, a6, a7, a8
	dst[offset + 9], dst[offset + 10], dst[offset + 11], dst[offset + 12] = a9, a10, a11, a12
	dst[offset + 13], dst[offset + 14], dst[offset + 15], dst[offset + 16] = a13, a14, a15, a16
end
const function packCapped(limit: number, ...: any): { any }
	const dst = table.create(limit)
	for i = 2, limit, 16 do
		copyPrefix16(dst, i - 1, select(i, ...))
	end
	return dst
end
@native
const function receive(sync: Sync, ...: any)
	const n, byId = select("#", ...), sync.byId
	if sync.isServer then
		const player = ...
		if n == 1 then
			if sync.received[player] or sync.gone[player] then
				return
			end
			sync.received[player], sync.playerDirty[player], sync.rollbackDirty[player], sync.dirtyPlayers[player], sync.rollbackCount[player], sync.unvalRollbackCount[player] =
				0, nil, nil, nil, nil, nil
			const links = {}
			for key, entry in sync.signals do
				if entry._id ~= nil then
					links[entry._id] = { key, valueFor(entry, player) }
				end
			end
			sync.reliable:FireClient(player, links, true)
			return
		end
		const received = sync.received[player]
		if received == nil or not isPlayerActive(sync, player) then
			return
		end
		sync.received[player], sync.ackDirty[player], sync.dirtyPlayers[player] = received + 1, true, true
		markDirty(sync)
		if n <= 3 then
			const id, val = select(2, ...)
			const entry = if type(id) == "string" then byId[id] else nil
			if entry then
				applyServer(sync, entry, player, val)
			end
			return
		end
		const maxArg = 1 + MAX_BATCH_PAIRS * 2
		const lastArg = if n > maxArg then maxArg else n
		const args = if n > maxArg then packCapped(maxArg, ...) else { ... }
		const seenIndex: { [string]: number }, entries: { Synced }, values: { any } = {}, {}, {}
		local uniqueCount = 0
		for i = 2, lastArg, 2 do
			const id, val = args[i], args[i + 1]
			const entry = if type(id) == "string" then byId[id] else nil
			if entry then
				const slot = seenIndex[id]
				if slot ~= nil then
					values[slot] = val
				else
					uniqueCount += 1
					seenIndex[id], entries[uniqueCount], values[uniqueCount] = uniqueCount, entry, val
				end
			end
		end
		for i = 1, uniqueCount do
			if not isPlayerActive(sync, player) then
				break
			end
			applyServer(sync, entries[i], player, values[i])
		end
		return
	elseif n == 0 then
		return
	end
	const first, second = ...
	if type(first) == "table" then
		link(sync, first, second == true)
		return
	end
	const start = if type(first) == "number" then 2 else 1
	sync.acked = if start == 2 then math.max(sync.acked, first) else sync.acked
	if n < start then
		return
	elseif n <= start + 1 then
		const id, val = select(start, ...)
		applyRemote(sync, if type(id) == "string" then byId[id] else nil, val)
		return
	end
	const args = { ... }
	for i = start, n, 2 do
		applyRemote(sync, if type(args[i]) == "string" then byId[args[i]] else nil, args[i + 1])
	end
end
@native
const function fireClientChunked(remote: any, player: any, buf: { any }, n: number, ack: number?, maxPairs: number)
	const chunkSpan = maxPairs * 2
	if ack ~= nil then
		if n <= 1 + chunkSpan then
			remote:FireClient(player, table.unpack(buf, 1, n))
			return
		end
		local i = 2
		while i <= n do
			const stop = math.min(i + chunkSpan - 1, n)
			remote:FireClient(player, ack, table.unpack(buf, i, stop))
			i = stop + 1
		end
	else
		local i = 1
		while i <= n do
			const stop = math.min(i + chunkSpan - 1, n)
			remote:FireClient(player, table.unpack(buf, i, stop))
			i = stop + 1
		end
	end
end
const function estimateBytes(val: any, depth: number, budget: number): number
	const t = type(val)
	if t == "nil" or t == "boolean" then
		return 2
	elseif t == "number" then
		return 9
	elseif t == "string" then
		return 3 + #(val :: string)
	elseif t == "buffer" then
		return 3 + buffer.len(val :: buffer)
	elseif t == "vector" then
		return 13
	elseif t == "table" then
		if depth >= 8 then
			return budget + 1
		end
		local total = 4
		for k, v in val do
			total += estimateBytes(k, depth + 1, budget - total)
			if total > budget then
				return total
			end
			total += estimateBytes(v, depth + 1, budget - total)
			if total > budget then
				return total
			end
		end
		return total
	end
	const tn = compatTypeof(val)
	if tn == "Vector3" or tn == "Color3" then
		return 13
	elseif tn == "Vector2" or tn == "UDim" then
		return 9
	elseif tn == "UDim2" or tn == "Rect" then
		return 17
	elseif tn == "CFrame" then
		return 29
	end
	return 16
end
const function fireUnreliableChunked(remote: any, player: any?, buf: { any }, n: number)
	const maxSpan = MAX_UNRELIABLE_PAIRS * 2
	local startIdx, chunkBytes = 1, 16
	for i = 1, n, 2 do
		const pairBytes = 3 + #(buf[i] :: string) + estimateBytes(buf[i + 1], 0, MAX_UNRELIABLE_BYTES)
		if i > startIdx and (chunkBytes + pairBytes > MAX_UNRELIABLE_BYTES or (i - startIdx) >= maxSpan) then
			if player ~= nil then
				remote:FireClient(player, table.unpack(buf, startIdx, i - 1))
			else
				remote:FireAllClients(table.unpack(buf, startIdx, i - 1))
			end
			startIdx, chunkBytes = i, 16 + pairBytes
		else
			chunkBytes += pairBytes
		end
	end
	if startIdx <= n then
		if player ~= nil then
			remote:FireClient(player, table.unpack(buf, startIdx, n))
		else
			remote:FireAllClients(table.unpack(buf, startIdx, n))
		end
	end
end
@native
const function fireAllChunked(remote: any, buf: { any }, n: number, maxPairs: number)
	const chunkSpan = maxPairs * 2
	local i = 1
	while i <= n do
		const stop = math.min(i + chunkSpan - 1, n)
		remote:FireAllClients(table.unpack(buf, i, stop))
		i = stop + 1
	end
end
@native
const function flushPlayer(sync: Sync, player: any, ack: number, sn: number, reliable: any, unreliable: any)
	sync.rollbackCount[player], sync.unvalRollbackCount[player] = nil, nil
	const dirty, rollback, ackDirty = sync.playerDirty[player], sync.rollbackDirty[player], sync.ackDirty
	const hasDirty, hasRollback = dirty ~= nil and next(dirty) ~= nil, rollback ~= nil and next(rollback) ~= nil
	if sn == 0 and not hasDirty and not hasRollback and not ackDirty[player] then
		return
	end
	reliableBuf[1] = ack
	local rn, un = 1, 0
	if hasRollback and rollback ~= nil then
		for entry in rollback do
			reliableBuf[rn + 1], reliableBuf[rn + 2], rn = entry._id, valueFor(entry, player), rn + 2
			if dirty then
				dirty[entry] = nil
			end
		end
	end
	if hasDirty and dirty ~= nil then
		for entry in dirty do
			rn, un = pushEntry(rn, un, entry, valueFor(entry, player))
		end
	end
	for i = 1, sn do
		const entry = scopedBuf[i]
		if
			(entry._own == nil or entry._own[player] == nil)
			and not (dirty ~= nil and dirty[entry])
			and not (hasRollback and rollback ~= nil and rollback[entry])
		then
			rn, un = pushEntry(rn, un, entry, nodeValue(entry))
		end
	end
	if hasRollback and rollback ~= nil then
		table.clear(rollback)
	end
	if hasDirty and dirty ~= nil then
		table.clear(dirty)
	end
	const sendRel = rn > 1 or ackDirty[player]
	if sendRel then
		ackDirty[player] = nil
		fireClientChunked(reliable, player, reliableBuf, rn, ack, MAX_BATCH_PAIRS)
	end
	if un > 0 then
		fireUnreliableChunked(unreliable, player, unreliableBuf, un)
	end
end
@native
const function flushAnnounced(sync: Sync, rel: any)
	const received, globalDirty, playerDirty, announce =
		sync.received, sync.globalDirty, sync.playerDirty, sync.announce
	local anyScoped = false
	for _, e in announce do
		globalDirty[e], anyScoped = nil, anyScoped or e._ownCount > 0
	end
	if next(received) ~= nil and anyScoped then
		for player in received do
			const d, links = playerDirty[player], {}
			for _, e in announce do
				links[e._id] = { e._key, valueFor(e, player) }
				if d then
					d[e] = nil
				end
			end
			rel:FireClient(player, links)
		end
	elseif next(received) ~= nil then
		const links = {}
		for _, e in announce do
			links[e._id] = { e._key, nodeValue(e) }
			for _, d in playerDirty do
				d[e] = nil
			end
		end
		rel:FireAllClients(links)
	end
	table.clear(announce)
end
@native
const function flushServer(sync: Sync)
	if not sync._dirty then
		return
	end
	local rel, unrel = sync.reliable, sync.unreliable or sync.reliable
	if sync == default then
		rel, unrel = ensureServerRemotes(sync)
	end
	const received, globalDirty = sync.received, sync.globalDirty
	if #sync.announce > 0 then
		flushAnnounced(sync, rel)
	end
	local sn, hasUnscoped = 0, false
	for e in globalDirty do
		if e._ownCount > 0 then
			sn += 1
			scopedBuf[sn] = e
		else
			hasUnscoped = true
		end
	end
	const dirtyPlayers = sync.dirtyPlayers
	if sn > 0 or next(dirtyPlayers) ~= nil then
		for player in if sn > 0 then received else dirtyPlayers do
			if received[player] ~= nil then
				flushPlayer(sync, player, received[player], sn, rel, unrel)
			end
		end
		table.clear(dirtyPlayers)
	end
	if hasUnscoped and next(received) ~= nil then
		local rn, un = 0, 0
		for e in globalDirty do
			if e._ownCount == 0 then
				rn, un = pushEntry(rn, un, e, nodeValue(e))
			end
		end
		table.clear(globalDirty)
		table.clear(scopedBuf)
		clearDirty(sync)
		if rn > 0 then
			fireAllChunked(rel, reliableBuf, rn, MAX_BATCH_PAIRS)
		end
		if un > 0 then
			fireUnreliableChunked(unrel, nil, unreliableBuf, un)
		end
		table.clear(reliableBuf)
		table.clear(unreliableBuf)
		return
	end
	table.clear(globalDirty)
	table.clear(reliableBuf)
	table.clear(unreliableBuf)
	table.clear(scopedBuf)
	clearDirty(sync)
end
const function sendClientChunk(sync: Sync, stamp: number, n: number)
	sync.sent = stamp
	sync.reliable:FireServer(table.unpack(reliableBuf, 1, n))
	table.clear(reliableBuf)
end
const function onEvent(...: any)
	receive(default :: Sync, ...)
end
const function findOrCreate(container: Instance, name: string, class: "RemoteEvent" | "UnreliableRemoteEvent"): any
	const r = container:FindFirstChild(name) or Instance.new(class)
	r.Name, r.Parent = name, container
	return r
end
-- Share the graph slot without exposing the declaration's write methods.
const LookupMT: any = table.clone(SignalMT)
const function readOnlyLookup()
	error("Flux.Sync lookups are read-only. Write through the typed declaration", 2)
end
LookupMT.__index, LookupMT.__readOnly, LookupMT.set, LookupMT.update, LookupMT.Destroy =
	LookupMT, true, readOnlyLookup, readOnlyLookup, readOnlyLookup
LookupMT.__call = function(self: any, ...: any): any
	if select("#", ...) == 0 then
		return rawGet(self)
	end
	error("Flux.Sync lookups are read-only. Write through the typed declaration", 2)
end
table.freeze(LookupMT)
const function readOnlyView(entry: any): any
	if not entry._view then
		entry._view = table.freeze(setmetatable({ rawget(entry, 1) }, LookupMT))
	end
	return entry._view
end
const function getKey(sync: Sync?, key: string): any
	if type(key) ~= "string" then
		error(`Flux.Sync.get: key must be a string, got {compatTypeof(key)}`, 3)
	end
	const entry = if sync then sync.signals[key] else nil
	return if entry then readOnlyView(entry) else nil
end
@native
const function flushClient(sync: Sync)
	const outDirty = sync.outDirty
	if not sync._dirty or not sync.joined or next(outDirty) == nil then
		if not sync.joined or next(outDirty) == nil then
			clearDirty(sync)
		end
		return
	end
	const limit = MAX_BATCH_PAIRS * 2
	local stamp, n = sync.sent, 0
	for entry in outDirty do
		outDirty[entry] = nil
		const id = entry._id
		if id then
			stamp = if n == 0 then stamp + 1 else stamp
			reliableBuf[n + 1], reliableBuf[n + 2], n, entry._lastSent = id, nodeValue(entry), n + 2, stamp
			if n >= limit then
				sendClientChunk(sync, stamp, n)
				n = 0
			end
		else
			sync.pendingLink[entry] = true
		end
	end
	if n > 0 then
		sendClientChunk(sync, stamp, n)
	end
	if next(outDirty) == nil then
		clearDirty(sync)
	end
end
const function flush(sync: Sync)
	if sync.isServer then
		flushServer(sync)
	else
		flushClient(sync)
	end
end
const function stepAll()
	if dirtyCount > 0 then
		for sync in instances do
			flush(sync)
		end
	end
end
const function playerRemoving(sync: Sync, player: any)
	sync.gone[player] = true
	for _, e in sync.signals do
		drop(e, player)
	end
	sync.received[player], sync.ackDirty[player], sync.dirtyPlayers[player], sync.playerDirty[player], sync.rollbackDirty[player], sync.rollbackCount[player], sync.unvalRollbackCount[player] =
		nil, nil, nil, nil, nil, nil, nil
end
const InstanceMT = table.freeze({
	__index = table.freeze({
		signal = signal,
		flush = flush,
		receive = receive,
		playerRemoving = playerRemoving,
		start = function(sync: Sync)
			if not sync.isServer then
				sync.reliable:FireServer()
			end
		end,
		destroy = function(sync: Sync)
			clearDirty(sync)
			instances[sync] = nil
			for _, c in sync.connections do
				c:Disconnect()
			end
			table.clear(sync.connections)
			default = if default == sync then nil else default
			rawDestroy(sync.ready)
		end,
	}),
})
const function newSync(isServer: boolean, reliable: any, unreliable: any, localOnly: boolean?): Sync
	const s: any = setmetatable({}, InstanceMT)
	s.isServer, s.reliable, s.unreliable, s.signals, s.byId, s.ready, s.connections =
		isServer, reliable, unreliable, {}, {}, newSignal(isServer, ReadyMT), {}
	s.count, s.received, s.gone, s.ackDirty, s.dirtyPlayers, s.playerDirty, s.rollbackDirty, s.rollbackCount, s.unvalRollbackCount =
		0, {}, setmetatable({}, { __mode = "k" }), {}, {}, {}, {}, {}, {}
	s.globalDirty, s.announce, s.wrote, s.localOnly, s.joined, s.sent, s.acked, s.outDirty, s.pendingLink, s._dirty =
		{}, {}, false, if localOnly then true else nil, false, 0, 0, {}, {}, false
	instances[s] = true
	return s
end
const function waitForRemote(sync: Sync, container: Instance, name: string): any
	local warned = false
	while default == sync do
		const remote = container:WaitForChild(name, 10)
		if remote ~= nil then
			return remote
		elseif not warned then
			warned = true
			warn(`[Flux] Sync timed out waiting for "{name}"; retrying while connected`)
		end
	end
	return nil
end
const function connectClient(sync: Sync, container: Instance)
	const ev = waitForRemote(sync, container, "SyncEvent") :: RemoteEvent?
	const uev = if ev and default == sync
		then waitForRemote(sync, container, "SyncUnreliable") :: UnreliableRemoteEvent?
		else nil
	if not ev or default ~= sync then
		return
	end
	sync.reliable, sync.connections[1] = ev, ev.OnClientEvent:Connect(onEvent)
	sync.connections[2] = if uev then uev.OnClientEvent:Connect(onEvent) else nil
	ev:FireServer()
end
function ensureServerRemotes(sync: Sync): (any, any)
	if sync.reliable == nil or sync.reliable.Parent ~= script then
		if sync.connections[1] then
			sync.connections[1]:Disconnect()
		end
		const r = findOrCreate(script, "SyncEvent", "RemoteEvent")
		sync.reliable, sync.connections[1] = r, r.OnServerEvent:Connect(onEvent)
	end
	if sync.unreliable == nil or sync.unreliable.Parent ~= script then
		sync.unreliable = findOrCreate(script, "SyncUnreliable", "UnreliableRemoteEvent")
	end
	return sync.reliable, sync.unreliable or sync.reliable
end
const function getDefault(): Sync
	if default then
		if default.isServer and not default.localOnly then
			ensureServerRemotes(default)
		end
		return default
	end
	const rs, players = Compat.getService("RunService"), Compat.getService("Players")
	if not Compat.isRoblox or not rs or not players then
		error("Flux.Sync requires a Roblox environment", 3)
	end
	const okE, isEdit = pcall(rs.IsEdit, rs)
	if (okE and isEdit == true) or (rs:IsStudio() and not rs:IsRunning()) then
		const s = newSync(true, nil, nil, true)
		default = s
		return s
	elseif rs:IsServer() then
		const ev, uev =
			findOrCreate(script, "SyncEvent", "RemoteEvent"),
			findOrCreate(script, "SyncUnreliable", "UnreliableRemoteEvent")
		const s = newSync(true, ev, uev)
		default, s.connections[1], s.connections[2] =
			s, ev.OnServerEvent:Connect(onEvent), players.PlayerRemoving:Connect(function(player: Player)
				compatTask.defer(playerRemoving, s, player)
			end)
		return s
	end
	const s = newSync(false, nil, nil)
	default = s
	compatTask.spawn(connectClient, s, script)
	return s
end

const NamespaceMT = table.freeze({
	__index = function(ns: any, key: any): any
		return if key == "ready" then (rawget(ns, "_sync") or getDefault()).ready else nil
	end,
	__call = function(ns: any, key: string, ...: any): any
		const isLookup = select("#", ...) == 0
		const initial, validate, scope = ...
		const entry = signal(rawget(ns, "_sync") or getDefault(), key, initial, validate, scope, isLookup)
		return if isLookup then readOnlyView(entry) else entry
	end,
	__newindex = function(_ns: any, key: any)
		error(`Flux.Sync is read-only (attempted to assign key "{tostring(key)}")`, 2)
	end,
})
const function makeNamespace(sync: Sync?): any
	return table.freeze(setmetatable({
		_sync = sync,
		--[[
		Sends all pending synced changes immediately instead of waiting for the end of the frame.

		[Open Documentation](https://flux.kohl.gg/guide/concepts/sync#how-changes-travel)
		]]
		flush = function()
			const target = sync or default
			if target then
				flush(target)
			end
		end,
		--[[
		Returns a read-only view of an already-declared synced signal for `key`, or `nil` if none exists (never creates
		or announces a signal).

		[Open Documentation](https://flux.kohl.gg/guide/concepts/sync#creating-a-synced-signal)
		]]
		get = function(key: string): any
			return getKey(sync or default, key)
		end,
	}, NamespaceMT))
end
const SyncModule = {}
--[[
Replicated signal namespace exposed as `Flux.Sync`. Call `Flux.Sync(key, initial, validate?, scope?)` to declare a
synced signal, `Flux.Sync(key)` or `Flux.Sync.get(key)` for a read-only view, `Flux.Sync.ready` (strictly read-only at
runtime) for initial client sync completion, and `Flux.Sync.flush()` to send pending changes immediately.

[Open Documentation](https://flux.kohl.gg/guide/concepts/sync)
]]
SyncModule.Sync = (
	table.freeze(setmetatable({
		--- @ignore
		_sync = nil :: Sync?,
		--[[
	Sends all pending synced changes immediately instead of waiting for the end of the frame.

	[Open Documentation](https://flux.kohl.gg/guide/concepts/sync#how-changes-travel)
	]]
		flush = function()
			if default then
				flush(default)
			end
		end,
		--[[
	Returns a read-only view of an already-declared synced signal for `key`, or `nil` if none exists (never creates
	or announces a signal).

	[Open Documentation](https://flux.kohl.gg/guide/concepts/sync#creating-a-synced-signal)
	]]
		get = function(key: string): any
			return getKey(default, key)
		end,
	}, NamespaceMT)) :: any
) :: SyncNamespace
--- @ignore
SyncModule._internal = table.freeze({
	flushAll = stepAll,
	create = function(isServer: boolean, reliable: any, unreliable: any?): (SyncNamespace, any)
		const sync = newSync(isServer, reliable, unreliable)
		return makeNamespace(sync), sync
	end,
	hasPending = function(): boolean
		return dirtyCount > 0
	end,
	setWake = function(fn: (() -> ())?)
		wakeHook = fn
	end,
})

table.freeze(SyncModule)
return SyncModule
