--!strict
--!optimize 2
--[[
Instance property, attribute, tag, child, event, and two-way `model` bindings (`property`, `collection`, `fromSignal`,
`on`, `listen`, `model`, `isModel`, `modelNode`, `portal`). Reactive child collection guards against cyclic child
tables to prevent stack overflow.

[Open Documentation](https://flux.kohl.gg/guide/roblox/creation)
]]

const Clean, Compat, Graph = require("./Clean"), require("./Compat"), require("./Graph")
const Type = require("./Type")
const compatTask, IS_ROBLOX, compatTypeof, warn, gi =
	Compat.task, Compat.isRoblox, Compat.typeof, Compat.warn, Graph._internal
const bindContext, cleanup, dispose, effect, getOwner, signal, raw, read, untrack, isNode =
	Graph.bindContext,
	Graph.cleanup,
	Clean._internal.clean,
	Graph.effect,
	Graph.getOwner,
	Graph.signal,
	Graph.raw,
	Graph.read,
	Graph.untrack,
	Graph.isNode
const get, nodePeek, isolate, suspend, restore, kindOf, new =
	gi.Node.get, gi.Node.peek, gi.isolate, gi.suspend, gi.restore, gi.kindOf, gi.new
const isSignal, isComputed, isStale, signalGet, computedGet, syncEffect, disposeRaw, offDestroy, nodeVersion =
	gi.isSignal,
	gi.isComputed,
	gi.isStale,
	gi.signalGet,
	gi.computedGet,
	gi.syncEffect,
	gi.disposeRaw,
	gi.offDestroy,
	gi.version
const MODEL_SYMBOL: any, PORTAL_SYMBOL: any, UNMOUNTED, NO_VALUE: any, NOOP =
	table.freeze({ type = "Model" }), table.freeze({ type = "Portal" }), table.freeze({}), nil, function() end
const EMPTY_PORTALS: { any } = table.freeze({}) :: any
--- @ignore
export type Portal = Type.Portal
--- @ignore
type ListenerEntry = { fn: ((value: any) -> ())?, skipVer: number? }
--- @ignore
type BindEntry = { inst: Instance?, prop: string, attr: boolean, skip: number? }
--- @ignore
type ChildrenState = { [string]: any }
--- @ignore
type ParentSlotList = {
	slots: { { child: Instance?, bind: ChildrenState?, offset: number? } },
	tail: number,
	dirty: boolean,
	remConn: RBXScriptConnection?,
}
--- @ignore
type BindData = { [string]: any }
--- @ignore
type Claim = (() -> ()) | Graph.Node<any> | { (() -> ()) | Graph.Node<any> } | number
const WEAK_V: any, BIND_DATA_KEY: any = table.freeze({ __mode = "v" }), table.freeze({})
const function wk(mode: string?): any
	return setmetatable({}, { __mode = mode or "k" })
end
const bindDataFallback: { [Graph.Node<any>]: BindData }, claims: { [Instance]: { [string]: Claim } } = wk(), wk()
const pinnedOrder: { [Instance]: boolean }, autoOrder: { [Instance]: number }, autoOrderFloor: { [Instance]: number }, staticOrder: { [Instance]: number } =
	wk(), wk(), wk(), wk()
const parentSlots: { [Instance]: ParentSlotList }, childSlotParent: { [Instance]: Instance }, watchedParents: { [Instance]: boolean } =
	wk(), wk("kv"), wk()
local bindGeneration, writeIdx = 0, 0
local mountPortal: (portal: any) -> () -> ()

const function getBindData(node: Graph.Node<any>): BindData?
	if type(node) == "table" and not table.isfrozen(node) then
		return rawget(node :: any, BIND_DATA_KEY)
	end
	return bindDataFallback[node]
end
const function setBindData(node: Graph.Node<any>, data: BindData?)
	if type(node) == "table" and not table.isfrozen(node) then
		rawset(node :: any, BIND_DATA_KEY, data)
	else
		bindDataFallback[node] = data :: any
	end
end
const function childParent(ch: ChildrenState): Instance?
	const ref = ch.parentRef
	return if ref ~= nil then ref[1] else nil
end

const function dropConn(c: RBXScriptConnection?): nil
	if c ~= nil then
		c:Disconnect()
	end
	return nil
end
const function dropNode(n: any): nil
	if n ~= nil then
		n:Destroy()
	end
	return nil
end
const function addCleanup(fn: () -> ())
	if getOwner() ~= nil then
		cleanup(fn)
	end
end
const function removeFrom(list: { any }, item: any)
	const idx = table.find(list, item)
	if idx ~= nil then
		table.remove(list, idx)
	end
end
const function isInstance(v: any): boolean
	return kindOf(v) == "Instance"
end
const function isPortal(v: unknown): boolean
	return type(v) == "table" and rawget(v :: any, 1) == PORTAL_SYMBOL
end
const function setAttribute(inst: Instance, attr: string, v: any)
	inst:SetAttribute(attr, v)
end
const function setProperty(inst: Instance, prop: string, v: any)
	(inst :: any)[prop] = v
end
const function getProp(obj: any, key: string): any
	return obj[key]
end
const function warnWrite(isAttr: boolean, prop: string, inst: Instance, err: any)
	warn(`[Flux] failed to set {if isAttr then "attribute" else "property"} "{prop}" of {inst:GetFullName()}: {err}`)
end
const function claimKey(prop: string, isAttr: boolean?): string
	return if isAttr then "$" .. prop else prop
end
const function clearClaim(inst: Instance, key: string, expected: any, matchFirst: boolean?)
	const cur = claims[inst]
	const e = cur and cur[key]
	if cur ~= nil and (e == expected or (matchFirst and type(e) == "table" and (e :: { any })[1] == expected)) then
		cur[key] = nil
		claims[inst] = if next(cur) == nil then nil else cur
	end
end
const function setParent(child: Instance, parent: Instance?): boolean
	if not IS_ROBLOX then
		child.Parent = parent
		return true
	end
	const ok, err: any = pcall(setProperty, child, "Parent", parent)
	if not ok and not (type(err) == "string" and string.find(err, "is locked", 1, true) ~= nil) then
		error(err, 0)
	end
	return ok
end
const function tryMethod(obj: any, name: string, ...: any): (boolean, any)
	const fn = if obj ~= nil then obj[name] else nil
	if type(fn) == "function" then
		return isolate(pcall, fn, obj, ...)
	end
	return false, nil
end
const function isDescendantSafe(inst: Instance, ancestor: any): boolean
	const ok, res = tryMethod(inst, "IsDescendantOf", ancestor)
	return ok and res == true
end
const function callWithContext(fn: (...any) -> ...any, ...: any): ...any
	return fn(...)
end
const function dispatchListener(e: ListenerEntry, value: any, ver: number?)
	const fn, sv = e.fn, e.skipVer
	e.skipVer = nil
	if fn ~= nil and (sv == nil or ver ~= sv) then
		compatTask.spawn(fn, value)
	end
end
const function writeOneSafe(inst: Instance, prop: string, isAttr: boolean, val: any, warnOnErr: boolean)
	const sa, s1, s2, s3, s4, s5, s6 = suspend()
	const ok, err: any = (pcall :: any)(if isAttr then setAttribute else setProperty, inst, prop, val)
	restore(sa, s1, s2, s3, s4, s5, s6)
	if not ok and warnOnErr then
		warnWrite(isAttr, prop, inst, err)
	elseif not ok then
		error(err, 0)
	end
end
const function commitClaim(
	afterOwned: { [string]: Claim },
	instance: Instance,
	key: string,
	onUnbind: () -> ()
): () -> ()
	afterOwned[key] = onUnbind
	return function()
		clearClaim(instance, key, onUnbind, true)
		onUnbind()
	end
end
const function release(inst: Instance, prop: string, isAttr: boolean?)
	const owned, key = claims[inst], claimKey(prop, isAttr)
	const claim = owned and owned[key]
	if owned == nil or claim == nil then
		return
	end
	owned[key] = nil
	claims[inst] = if next(owned) == nil then nil else owned
	if type(claim) == "function" then
		claim()
	elseif type(claim) == "table" then
		for _, r in claim :: { any } do
			if type(r) == "function" then
				(r :: any)()
			else
				dispose(r)
			end
		end
	end
end

const function watchParent(parent: Instance)
	const d = if watchedParents[parent] == nil then (parent :: any).Destroying else nil
	if d ~= nil then
		watchedParents[parent] = true
		d:Once(function()
			watchedParents[parent], staticOrder[parent], pinnedOrder[parent], autoOrder[parent], autoOrderFloor[parent] =
				nil, nil, nil, nil, nil
			const l = parentSlots[parent]
			if l ~= nil then
				l.remConn, parentSlots[parent] = dropConn(l.remConn), nil
			end
		end)
	end
end
const function ensureParentSlots(parent: Instance): ParentSlotList
	watchParent(parent)
	const existing = parentSlots[parent]
	if existing ~= nil then
		return existing
	end
	const cr = (parent :: any).ChildRemoved
	const created: ParentSlotList =
		{ slots = {}, tail = (staticOrder[parent] or 0) + 1, dirty = cr == nil, remConn = nil }
	created.remConn = if cr ~= nil
		then cr:Connect(function()
			created.dirty = true
		end)
		else nil
	parentSlots[parent] = created
	return created
end
@native
const function applyLayoutOrder(child: Instance, order: number): number
	const prevAuto = autoOrder[child]
	if pinnedOrder[child] or (prevAuto == nil and not child:IsA("GuiObject")) then
		return order
	end
	const gui = child :: GuiObject
	const cur = gui.LayoutOrder
	if cur ~= 0 and cur ~= prevAuto then
		return order
	elseif cur ~= order then
		gui.LayoutOrder = order
	end
	autoOrder[child] = order
	return order + 1
end
const function applySingleOrder(child: Instance, order: number, floor: number?): (number, number)
	const cur = if floor ~= nil
			and order < floor
			and not pinnedOrder[child]
		then (child :: GuiObject).LayoutOrder
		else -1
	const eff = if cur == 0 or autoOrder[child] == cur then floor :: number else order
	return eff, applyLayoutOrder(child, eff)
end
const function compactOrderSlots(
	parent: Instance,
	sl: ParentSlotList,
	startIdx: number,
	startOrder: number,
	skipChild: Instance?,
	skipBind: ChildrenState?
): number
	const slots = sl.slots
	local w, order = startIdx, startOrder
	for r = startIdx, #slots do
		const slot = slots[r]
		const c, bs = slot.child, slot.bind
		if c ~= nil and c ~= skipChild and c.Parent == parent then
			const _, no = applySingleOrder(c, order, slot.offset)
			slots[w], w, order = slot, w + 1, no
		elseif bs ~= nil and bs ~= skipBind and childParent(bs) == parent then
			local eff = if slot.offset ~= nil and order < slot.offset then slot.offset else order
			bs.order = eff
			for _, ch in bs.list do
				eff = if ch.Parent == parent then applyLayoutOrder(ch, eff) else eff
			end
			bs.lastEndOrder, slots[w], w, order = eff, slot, w + 1, eff
		end
	end
	for i = w, #slots do
		slots[i] = nil
	end
	sl.tail, sl.dirty = order, if startIdx == 1 and sl.remConn ~= nil then false else sl.dirty
	return order
end
const function refreshParentSlots(parent: Instance)
	const sl = parentSlots[parent]
	if sl ~= nil then
		compactOrderSlots(parent, sl, 1, (staticOrder[parent] or 0) + 1, nil, nil)
		if #sl.slots == 0 then
			sl.remConn, parentSlots[parent] = dropConn(sl.remConn), nil
		end
	end
end
const function nextSlotOrder(
	parent: Instance,
	sl: ParentSlotList,
	isNew: boolean,
	skipC: Instance?,
	skipB: ChildrenState?
): number
	return if not sl.dirty and isNew
		then sl.tail
		else compactOrderSlots(parent, sl, 1, (staticOrder[parent] or 0) + 1, skipC, skipB)
end
const function attachChildrenSlot(parent: Instance, bindState: ChildrenState, offset: number?): number
	const sl = ensureParentSlots(parent)
	const base = nextSlotOrder(parent, sl, childParent(bindState) ~= parent, nil, bindState)
	const order = if offset ~= nil and base < offset then offset else base
	sl.tail, sl.slots[#sl.slots + 1] = order, { bind = bindState, offset = offset }
	return order
end
const function placeChildOrder(parent: Instance, child: Instance)
	if autoOrder[child] == nil and not child:IsA("GuiObject") then
		return
	end
	watchParent(parent)
	const floor, sl = autoOrderFloor[child], parentSlots[parent]
	if sl == nil then
		const eff, after = applySingleOrder(child, (staticOrder[parent] or 0) + 1, floor)
		staticOrder[parent] = if after > eff then eff else staticOrder[parent]
		return
	end
	const _, nextOrder =
		applySingleOrder(child, nextSlotOrder(parent, sl, childSlotParent[child] ~= parent, child, nil), floor)
	sl.tail, childSlotParent[child], sl.slots[#sl.slots + 1] = nextOrder, parent, { child = child, offset = floor }
end
const function updateChildrenSlot(parent: Instance?, bindState: ChildrenState, endOrder: number?)
	const sl = if parent ~= nil then parentSlots[parent] else nil
	if sl == nil then
		return
	elseif endOrder ~= nil and sl.dirty then
		refreshParentSlots(parent :: Instance)
		return
	end
	const slots, n = sl.slots, #sl.slots
	if endOrder ~= nil and n > 0 and slots[n].bind == bindState then
		sl.tail = endOrder
		return
	end
	for i = 1, n do
		if slots[i].bind == bindState then
			if endOrder == nil then
				table.remove(slots, i)
				refreshParentSlots(parent :: Instance)
			elseif slots[i + 1] ~= nil then
				compactOrderSlots(parent :: Instance, sl, i + 1, endOrder, nil, nil)
			else
				sl.tail = endOrder
			end
			return
		end
	end
end

@native
const function collectChildren(value: any, into: { Instance }, portals: { any }, seen: { [any]: true }?): { Instance }
	if isInstance(value) then
		into[#into + 1] = value
	elseif isNode(value) then
		collectChildren(get(value), into, portals, seen)
	elseif isPortal(value) then
		portals[#portals + 1] = value
	elseif type(value) == "table" and not (seen ~= nil and seen[value]) then
		local nextSeen, n = seen, #into
		for _, child in value do
			if isInstance(child) then
				n += 1
				into[n] = child
			else
				nextSeen = nextSeen or {}
				(nextSeen :: { [any]: true })[value] = true
				collectChildren(child, into, portals, nextSeen)
				n = #into
			end
		end
	end
	return into
end
const function syncPortals(data: any, portals: { any }, count: number)
	const old = data.portals
	if count == 0 then
		for i = 1, if old ~= nil then #old else 0 do
			old[i].stop()
		end
		if old ~= nil then
			table.clear(old)
		end
		return
	end
	const mounted, nOld = data.nextPortals or {}, if old ~= nil then #old else 0
	data.nextPortals = nil
	table.clear(mounted)
	for i = 1, count do
		local matched: any = nil
		for j = 1, nOld do
			if old[j] and old[j].spec == portals[i] then
				matched, old[j] = old[j], false
				break
			end
		end
		mounted[i] = matched or { spec = portals[i], stop = NOOP }
	end
	for j = 1, nOld do
		if old[j] then
			old[j].stop()
		end
	end
	if old ~= nil then
		table.clear(old)
	end
	data.portals, data.nextPortals = mounted, old
	for i = 1, count do
		mounted[i].stop = if mounted[i].stop == NOOP then isolate(mountPortal, mounted[i].spec) else mounted[i].stop
	end
end
@native
const function commitDom(
	bind: BindData,
	data: ChildrenState,
	parent: Instance,
	childList: { Instance },
	portalList: { any }
)
	const list, oldN, newN = data.list, #data.list, #childList
	local layoutOrder, prefix = data.order or 1, 0
	if oldN > 0 then
		const minN = if oldN < newN then oldN else newN
		while prefix < minN and list[prefix + 1] == childList[prefix + 1] do
			prefix += 1
		end
		local suffix = 0
		const remMin = minN - prefix
		while suffix < remMin and list[oldN - suffix] == childList[newN - suffix] do
			suffix += 1
		end
		const oldMidEnd, newMidEnd = oldN - suffix, newN - suffix
		if prefix < oldMidEnd then
			const inc: { [Instance]: true } = bind.scratchIncoming or {}
			bind.scratchIncoming = nil
			for i = prefix + 1, newMidEnd do
				inc[childList[i]] = true
			end
			for i = prefix + 1, oldMidEnd do
				if list[i].Parent == parent and inc[list[i]] == nil then
					setParent(list[i], nil)
				end
			end
			table.clear(inc)
			bind.scratchIncoming = inc
		end
		for i = newN + 1, oldN do
			list[i] = nil
		end
	end
	for i = 1, newN do
		const child = childList[i]
		layoutOrder = applyLayoutOrder(child, layoutOrder)
		if i > prefix then
			list[i] = child
		end
		if child.Parent ~= parent then
			setParent(child, parent)
		end
	end
	syncPortals(data, portalList, #portalList)
	table.clear(childList)
	table.clear(portalList)
	bind.scratchChildren, bind.scratchPortals, data.lastEndOrder = childList, portalList, layoutOrder
	updateChildrenSlot(parent, data, layoutOrder)
end
const function applyChildren(bind: BindData, value: any)
	const data = bind.children
	const parent = if data ~= nil then childParent(data) else nil
	if data == nil or parent == nil then
		return
	end
	while isNode(value) do
		value = get(value)
	end
	const children: { Instance }, portals: { any } = bind.scratchChildren or {}, bind.scratchPortals or {}
	bind.scratchChildren, bind.scratchPortals = nil, nil
	if isPortal(value) then
		portals[1] = value
	elseif isInstance(value) then
		children[1] = value
	elseif type(value) == "table" then
		collectChildren(value, children, portals, nil)
	end
	isolate(commitDom, bind, data, parent, children, portals)
end

const function resolveKey(name: string, isAttr: boolean?): (string, boolean, boolean)
	if isAttr ~= nil then
		return name, isAttr, false
	end
	const b = string.byte(name)
	const isUA, isUT = b == 95 and string.sub(name, 1, 6) == "_attr_", b == 95 and string.sub(name, 1, 5) == "_tag_"
	const pfxLen = if b == 36 or b == 35 then 1 elseif isUA then 6 elseif isUT then 5 else 0
	if pfxLen == 0 then
		return name, false, false
	end
	const sub, isA = string.sub(name, pfxLen + 1), b == 36 or isUA
	if sub == "" then
		const label = if b == 36
			then 'attribute name after "$"'
			elseif b == 35 then 'tag name after "#"'
			elseif isUA then 'attribute name after "_attr_"'
			else 'tag name after "_tag_"'
		error(`{label} cannot be empty`, 4)
	end
	return sub, isA, not isA
end
const function onTagChanged(instance: Instance, tag: string, fn: (boolean) -> ()): () -> ()
	const cs = Compat.getService("CollectionService")
	if cs == nil then
		return NOOP
	end
	local last = instance:HasTag(tag)
	const function check(inst: Instance)
		const cur = if inst == instance then instance:HasTag(tag) else last
		if cur ~= last then
			last = cur
			fn(cur)
		end
	end
	const conns: { RBXScriptConnection } = {
		cs:GetInstanceAddedSignal(tag):Connect(check),
		cs:GetInstanceRemovedSignal(tag):Connect(check),
		instance.AncestryChanged:Connect(function()
			check(instance)
		end),
	}
	const function disconnect()
		for _, c in conns do
			c:Disconnect()
		end
	end
	conns[4] = instance.Destroying:Connect(disconnect)
	return disconnect
end
const function makeGeoSync(instance: Instance, name: string, fn: (any) -> ()): () -> ()
	const rawInst: any = instance
	local active = false
	return function()
		if active or not instance:IsDescendantOf(game) then
			return
		end
		active = true
		const ok, err: any = pcall(fn, rawInst[name])
		active = false
		if not ok then
			error(err, 0)
		end
	end
end
const function onChanged(instance: Instance, name: string, isAttr: boolean?, fn: (any) -> ()): RBXScriptConnection
	if isAttr then
		return instance:GetAttributeChangedSignal(name):Connect(function()
			fn(instance:GetAttribute(name))
		end)
	elseif IS_ROBLOX and (name == "AbsoluteSize" or name == "AbsolutePosition") then
		return instance:GetPropertyChangedSignal(name):Connect(makeGeoSync(instance, name, fn))
	end
	const rawInst: any = instance
	return instance:GetPropertyChangedSignal(name):Connect(function()
		fn(rawInst[name])
	end)
end

const function writeEntry(e: BindEntry, value: any, ver: number?, safe: boolean)
	const inst, sv = e.inst, e.skip
	e.skip = nil
	if inst == nil or (sv ~= nil and sv == ver) then
		return
	end
	const fn: any = if e.attr then setAttribute else setProperty
	if not safe then
		fn(inst, e.prop, value)
		return
	end
	const ok, err = pcall(fn, inst, e.prop, value)
	if not ok then
		warnWrite(e.attr, e.prop, inst, err)
	end
end
const function writeBatch(list: { BindEntry }, n: number, value: any, ver: number?)
	for i = 1, n do
		writeIdx = i
		writeEntry(list[i], value, ver, false)
	end
end
const function writeBinds(data: BindData, value: any, ver: number?)
	const binds: { BindEntry }? = data.binds
	const n = if binds ~= nil then #binds else 0
	if n == 1 and binds ~= nil then
		writeEntry(binds[1], value, ver, true)
	elseif n > 1 and binds ~= nil then
		const list, prevIdx = table.move(binds, 1, n, 1, table.create(n) :: { BindEntry }), writeIdx
		writeIdx = 1
		const ok = pcall(writeBatch, list, n, value, ver)
		const failAt = writeIdx
		writeIdx = prevIdx
		if not ok then
			for i = failAt, n do
				writeEntry(list[i], value, ver, true)
			end
		end
	end
end

const function releaseSignalEffectIfIdle<T>(node: Graph.Node<T>, data: BindData)
	if data.pin ~= nil or (data.fn ~= nil and #data.fn > 0) or (data.binds ~= nil and #data.binds > 0) then
		return
	end
	data.eff, data.flushed, data.value = dropNode(data.eff), false, nil
	if getBindData(node) == data and data.children == nil then
		const fn = data.destroyCleanup
		setBindData(node, nil)
		data.destroyCleanup = nil
		if fn ~= nil then
			offDestroy(node, fn)
		end
	end
end
const function cleanupChildrenBind<T>(node: Graph.Node<T>, parent: Instance?)
	const data = getBindData(node)
	const ch = if data ~= nil then data.children else nil
	if data == nil or ch == nil then
		return
	end
	ch.cleanupConnection, ch.eff = dropConn(ch.cleanupConnection), dropNode(ch.eff)
	updateChildrenSlot(parent or childParent(ch), ch, nil)
	syncPortals(ch, EMPTY_PORTALS, 0)
	for _, child in ch.list do
		if child and child.Parent ~= nil and (parent == nil or child.Parent == parent) then
			setParent(child, nil)
		end
	end
	table.clear(ch.list)
	table.clear(ch)
	data.children = nil
	releaseSignalEffectIfIdle(node, data)
end
const function startBindEffect(node: Graph.Node<any>, data: BindData): Graph.Node<any>
	data.flushed = false
	const nodeGet: (any) -> any = if isSignal(node) then signalGet elseif isComputed(node) then computedGet else read
	@native
	const function runBind()
		const notify, binds: { BindEntry }?, fns: { ListenerEntry }? = data.flushed, data.binds, data.fn
		data.flushed = true
		const value, ver = nodeGet(node), nodeVersion(node)
		data.value, data.ver = value, ver
		local hasFn = fns ~= nil and #fns > 0
		if hasFn and not notify then
			hasFn = false
			for _, e in fns :: { ListenerEntry } do
				if e.skipVer ~= nil and e.skipVer ~= ver then
					hasFn = true
				elseif not hasFn and e.skipVer == ver then
					e.skipVer = nil
				end
			end
		end
		const nb = if binds ~= nil then #binds else 0
		if not hasFn and nb == 1 and binds ~= nil and binds[1].skip ~= nil then
			const sv = binds[1].skip
			binds[1].skip = nil
			if sv == ver then
				return
			end
		end
		if hasFn or nb > 0 then
			const sa, s1, s2, s3, s4, s5, s6 = suspend()
			if hasFn and fns ~= nil then
				const n = #fns
				if n == 1 then
					dispatchListener(fns[1], value, ver)
				else
					for _, e in table.move(fns, 1, n, 1, table.create(n) :: { ListenerEntry }) do
						dispatchListener(e, value, ver)
					end
				end
			end
			writeBinds(data, value, ver)
			restore(sa, s1, s2, s3, s4, s5, s6)
		end
	end
	return isolate(effect, runBind)
end
const function bindDestroy(node: Graph.Node<any>, disconnect: () -> ()): () -> ()
	local done, destroyingNode = false, false
	local disconnectOnce: () -> ()
	const function onNodeDestroy()
		destroyingNode = true
		disconnectOnce()
	end
	function disconnectOnce()
		if done then
			return
		end
		done = true
		if not destroyingNode then
			offDestroy(node, onNodeDestroy)
		end
		disconnect()
	end
	node:onDestroy(onNodeDestroy)
	return disconnectOnce
end
const function ensureBindData<T>(node: Graph.Node<T>): BindData
	const existing = getBindData(node)
	if existing ~= nil then
		return existing
	end
	const data: BindData = { flushed = false }
	setBindData(node, data)
	const function onNodeDestroy()
		if getBindData(node) ~= data then
			return
		end
		data.destroyCleanup, data.eff = nil, dropNode(data.eff)
		const fns: { ListenerEntry }?, binds: { BindEntry }? = data.fn, data.binds
		if fns ~= nil then
			for _, e in fns do
				e.fn = nil
			end
			table.clear(fns)
		end
		if binds ~= nil then
			for _, e in binds do
				e.inst = nil
			end
			table.clear(binds)
		end
		if data.children ~= nil then
			cleanupChildrenBind(node)
		end
		setBindData(node, nil)
	end
	data.destroyCleanup = onNodeDestroy
	node:onDestroy(onNodeDestroy)
	return data
end

const Bind = {
	--- @ignore
	pinOrder = function(inst: Instance)
		pinnedOrder[inst], autoOrder[inst], autoOrderFloor[inst] = true, nil, nil
	end,
	--- @ignore
	setAutoOrder = function(inst: Instance, order: number)
		if not inst:IsA("GuiObject") or pinnedOrder[inst] then
			return
		end
		const gui = inst :: GuiObject
		if gui.LayoutOrder ~= 0 and autoOrder[inst] ~= gui.LayoutOrder then
			return
		end
		gui.LayoutOrder = order
		pinnedOrder[inst] = if order == 0 then true else pinnedOrder[inst]
		autoOrder[inst], autoOrderFloor[inst] = if order > 0 then order else nil, if order > 0 then order else nil
	end,
	--- @ignore
	placeChildOrder = placeChildOrder,
	--- @ignore
	applyLayoutOrder = applyLayoutOrder,
	--- @ignore
	setAttribute = setAttribute,
	--- @ignore
	setProperty = setProperty,
	--- @ignore
	onChanged = onChanged,
	--- @ignore
	onTagChanged = onTagChanged,
	--- @ignore
	syncPortals = syncPortals,
	--- @ignore
	bindDestroy = bindDestroy,
	--- @ignore
	release = release,
	--- @ignore
	isPortal = isPortal,
}

--[[
Wraps a writable reactive [node](https://flux.kohl.gg/guide/concepts/signals) for two-way binding on an
[`Instance`](https://create.roblox.com/docs/reference/engine/classes/Instance) property, `__ATTR` attribute, or `__TAG`
entry. Updates the instance from `node` and writes changes back to `node` when the instance fires its changed signal.

[Open Documentation](https://flux.kohl.gg/guide/roblox/creation#flux-model-two-way-binding-in-one-key)
]]
function Bind.model<T>(node: {
	read get: (unknown) -> T,
	read peek: (unknown) -> T,
	read set: (unknown, T, boolean?) -> unknown,
}): Type.Model<T>
	if not isNode(node) then
		error("Flux.model expects a reactive node", 2)
	end
	return table.freeze({ MODEL_SYMBOL, node }) :: any
end

--[[
Returns `true` when `v` is a [`Flux.model`](https://flux.kohl.gg/guide/roblox/creation#flux-model-two-way-binding-in-one-key)
wrapper.

[Open Documentation](https://flux.kohl.gg/guide/roblox/creation#flux-model-two-way-binding-in-one-key)
]]
function Bind.isModel(v: unknown): boolean
	return type(v) == "table" and rawget(v :: any, 1) == MODEL_SYMBOL
end

--[[
Returns the underlying node from a
[`Flux.model`](https://flux.kohl.gg/guide/roblox/creation#flux-model-two-way-binding-in-one-key) wrapper, or `nil` if
`v` is not a model.

```luau
const node = Flux.modelNode(props.value)
if node then
	node:set(text)
end
```

[Open Documentation](https://flux.kohl.gg/guide/roblox/creation#flux-model-two-way-binding-in-one-key)
]]
Bind.modelNode = (
	function(v: unknown): Graph.State<unknown>?
		return if Bind.isModel(v) then (v :: any)[2] else nil
	end
) :: <T>(v: T) -> Graph.State<Type.ModelValue<T>>?

--- @ignore
function Bind.children<T>(node: Graph.Node<T>, parent: Instance, layoutOrder: number?): () -> ()
	bindGeneration += 1
	const data, token = ensureBindData(node), bindGeneration
	const parentRef: { Instance? } = setmetatable({ parent }, WEAK_V) :: any
	const function disconnectBind()
		if data.children ~= nil and data.children.token == token then
			cleanupChildrenBind(node, parentRef[1])
		end
	end
	const ch: ChildrenState = data.children or { list = {} }
	if data.children ~= nil then
		ch.cleanupConnection, ch.eff = dropConn(ch.cleanupConnection), dropNode(ch.eff)
		const prevParent = childParent(ch)
		if prevParent ~= nil and prevParent ~= parent then
			updateChildrenSlot(prevParent, ch, nil)
			for _, child in ch.list do
				if child and child.Parent == prevParent then
					setParent(child, nil)
				end
			end
			table.clear(ch.list)
		end
	end
	data.children = ch
	const order = attachChildrenSlot(parent, ch, layoutOrder)
	ch.cleanupConnection, ch.offset, ch.order, ch.lastEndOrder, ch.parentRef, ch.token =
		parent.Destroying:Once(disconnectBind), layoutOrder, order, order, parentRef, token
	const childEff = isolate(effect, function()
		applyChildren(data, get(node))
	end)
	ch.eff = childEff
	const ok, err: any = pcall(nodePeek, childEff)
	if not ok then
		if data.children == ch and ch.token == token then
			cleanupChildrenBind(node, parent)
		else
			childEff:Destroy()
		end
		error(err, 0)
	end
	return disconnectBind
end

--[[
Subscribes `fn` to updates of `node` with
[`RBXScriptSignal:Connect`](https://create.roblox.com/docs/reference/engine/datatypes/RBXScriptSignal#Connect) semantics
and returns an unsubscribe function. Fires on each flush after `node` changes and spawns `fn(value)` on its own thread
via [`task.spawn`](https://create.roblox.com/docs/reference/engine/libraries/task#spawn) so callbacks can yield freely.

[Open Documentation](https://flux.kohl.gg/guide/concepts/effects#bridging-to-external-systems)
]]
function Bind.listen<T>(node: Graph.Node<T>, fn: (value: T) -> ()): () -> ()
	if not isNode(node) then
		error(`Flux.listen expects a reactive node, got {compatTypeof(node)}`, 2)
	elseif type(fn) ~= "function" then
		error(`Flux.listen expects a function, got {compatTypeof(fn)}`, 2)
	end
	const data = ensureBindData(node)
	const eff = data.eff or startBindEffect(node, data)
	data.eff = eff
	const entry: ListenerEntry = { fn = fn }
	local ok: boolean, err: any
	if not data.flushed and not (data.binds ~= nil and #data.binds > 0) then
		ok, err = pcall(nodePeek, eff)
	else
		ok, err = pcall(raw, node)
		entry.skipVer = if ok and (not data.flushed or isStale(eff)) then nodeVersion(node) else nil
	end
	if not ok then
		releaseSignalEffectIfIdle(node, data)
		error(err, 0)
	elseif getBindData(node) ~= data then
		return NOOP
	end
	const fnData = data.fn or {}
	data.fn, fnData[#fnData + 1] = fnData, entry
	const function disconnect()
		if entry.fn ~= nil then
			entry.fn, entry.skipVer = nil, nil
			removeFrom(fnData, entry)
			releaseSignalEffectIfIdle(node, data)
		end
	end
	addCleanup(disconnect)
	return disconnect
end

--- @ignore
function Bind.from<T>(node: Graph.Node<T>, instance: Instance, property: string, isAttribute: boolean?)
	const name, attribute, isTag = resolveKey(property, isAttribute)
	const rawNode: any, rawInst: any = node, instance
	const function applyValue(v: any)
		rawNode:set(v)
	end
	local disconnect: () -> ()
	if isTag then
		rawNode:set(instance:HasTag(name))
		disconnect = onTagChanged(instance, name, applyValue)
	else
		rawNode:set(if attribute then instance:GetAttribute(name) else rawInst[name])
		const conn = onChanged(instance, name, attribute, applyValue)
		if IS_ROBLOX and not attribute and (name == "AbsoluteSize" or name == "AbsolutePosition") then
			const rs, geoSync = Compat.getService("RunService"), makeGeoSync(instance, name, applyValue)
			local stopped, postLayout: RBXScriptConnection? = false, nil
			const ancestry = instance.AncestryChanged:Connect(function()
				postLayout = dropConn(postLayout)
				if stopped or not instance:IsDescendantOf(game) then
					return
				end
				geoSync()
				postLayout = if not stopped
						and postLayout == nil
						and rs ~= nil
					then rs.Heartbeat:Once(function()
						postLayout = nil
						if not stopped then
							geoSync()
						end
					end)
					else postLayout
			end)
			disconnect = function()
				stopped, postLayout = true, dropConn(postLayout)
				conn:Disconnect()
				ancestry:Disconnect()
			end
		else
			disconnect = function()
				conn:Disconnect()
			end
		end
	end
	local destroyConn: RBXScriptConnection? = nil
	const stop = bindDestroy(node, function()
		destroyConn = dropConn(destroyConn)
		disconnect()
	end)
	destroyConn = instance.Destroying:Once(stop)
	addCleanup(stop)
	return node, stop
end

const function getSignalConnector(obj: any): ((any, (any) -> ()) -> any)?
	const t = type(obj)
	if isNode(obj) or isInstance(obj) or (t ~= "table" and t ~= "userdata") then
		return nil
	elseif kindOf(obj) == "RBXScriptSignal" then
		return obj.Connect
	end
	const plain = t == "table" and getmetatable(obj) == nil
	for _, k in { "Connect", "connect" } do
		if plain then
			const c = rawget(obj, k)
			if type(c) == "function" then
				return c
			end
		else
			const ok, c = isolate(pcall, getProp, obj, k)
			if ok and type(c) == "function" then
				return c
			end
		end
	end
	return nil
end
const function fromSignal(sig: any, initial: any): Graph.Node<any>
	const connect = getSignalConnector(sig)
	if connect == nil then
		error(`Flux.fromSignal expects an RBXScriptSignal or signal with :Connect(), got {compatTypeof(sig)}`, 2)
	end
	const node = signal(initial)
	local destroyed, conn: any = false, nil
	const stop = bindDestroy(node, function()
		const a = conn
		destroyed, conn = true, nil
		if a ~= nil then
			dispose(a)
		end
	end)
	const ok, connected = isolate(pcall, connect, sig, function(v: any)
		if not destroyed then
			node:set(v)
		end
	end)
	if not ok then
		node:Destroy()
		error(connected, 0)
	elseif destroyed then
		dispose(connected)
	else
		conn = connected
		addCleanup(stop)
	end
	return node
end
--[[
Creates a [node](https://flux.kohl.gg/guide/concepts/signals#bridging-signals) updated from the first argument of an
[`RBXScriptSignal`](https://create.roblox.com/docs/reference/engine/datatypes/RBXScriptSignal) or signal table with
`:Connect()` / `:connect()`. Seeds from `initial`, deduplicates equal values, and disconnects automatically when the
node or its owning scope is destroyed.

[Open Documentation](https://flux.kohl.gg/guide/concepts/signals#bridging-signals)
]]
Bind.fromSignal = fromSignal :: (<S>(
	signal: S & (RBXScriptSignal | { read Connect: unknown } | { read connect: unknown })
) -> Graph.Node<Type.SignalPayload<S>?>) & (<S, I>(
	signal: S & (RBXScriptSignal | { read Connect: unknown } | { read connect: unknown }),
	initial: I
) -> Graph.Node<Type.SignalPayload<S> | I>)

--[[
Creates a [node](https://flux.kohl.gg/guide/concepts/signals) mirroring an
[`Instance`](https://create.roblox.com/docs/reference/engine/classes/Instance) property, an attribute (`$Name` or
`_attr_Name`), or a [`CollectionService`](https://create.roblox.com/docs/reference/engine/classes/CollectionService)
tag (`#Tag` or `_tag_Tag`). Disconnects automatically when `instance`, the node, or its owning scope is destroyed.

```luau
const text = Flux.property(textBox, "Text")
const health = Flux.property(character, "$Health")
const isEnemy = Flux.property(character, "#Enemy")
```

[Open Documentation](https://flux.kohl.gg/guide/concepts/signals#binding-from-an-instance-property)
]]
function Bind.property<I, K>(
	instance: I & Instance,
	property: K | Type.PropKeys<I> | "Name"
): Graph.Node<Type.PropertyType<I, K>>
	if not isInstance(instance) then
		error(`Flux.property expects an Instance, got {compatTypeof(instance)}`, 2)
	elseif type(property) ~= "string" then
		error(
			`Flux.property expects a property, "$Attribute" / "_attr_Attribute", or "#Tag" / "_tag_Tag" name, got {compatTypeof(
				property
			)}`,
			2
		)
	end
	return (Bind.from(signal(NO_VALUE), instance, property))
end

--[[
Creates a reactive `Node<{ Instance }>` backed by `CollectionService:CreateCollection(query, root or game)`.
Falls back to `CollectionService` tag signals (for single `.Tag` selectors) or `(root or game):QueryDescendants(query)`
with `DescendantAdded`/`DescendantRemoving` and tag signals when `CreateCollection` is unavailable or unsupported.
Destroys the underlying collection automatically when the node or its owning scope is destroyed.

[Open Documentation](https://flux.kohl.gg/guide/concepts/signals#tracking-live-collections-flux-collection)
]]
function Bind.collection(query: string, root: Instance?): Graph.Node<{ Instance }>
	if type(query) ~= "string" then
		error(`Flux.collection expects a query string, got {compatTypeof(query)}`, 2)
	elseif root ~= nil and not isInstance(root) then
		error(`Flux.collection expects an Instance root or nil, got {compatTypeof(root)}`, 2)
	end
	const node, conns: { any } = signal({} :: { Instance }), {}
	local items: { Instance }, hasInst: { [Instance]: true }, destroyed, collection: any = {}, {}, false, nil
	const function connectSig(sig: any, cb: (...any) -> ())
		const c = if not destroyed
				and sig ~= nil
				and type(sig.Connect) == "function"
			then (sig :: any):Connect(cb)
			else nil
		if c ~= nil and destroyed then
			dispose(c)
		elseif c ~= nil then
			conns[#conns + 1] = c
		end
	end
	const function publish()
		if not destroyed then
			node:set(table.clone(items), true)
		end
	end
	const function addItem(inst: Instance): boolean
		if hasInst[inst] then
			return false
		end
		hasInst[inst], items[#items + 1] = true, inst
		return true
	end
	const function onAdd(inst: Instance)
		if not destroyed and addItem(inst) then
			publish()
		end
	end
	const function onRem(inst: Instance)
		if not destroyed and hasInst[inst] then
			hasInst[inst] = nil
			removeFrom(items, inst)
			publish()
		end
	end
	const function pruneRemoved(rem: Instance)
		if destroyed or #items == 0 then
			return
		end
		local w = 0
		for i = 1, #items do
			const it = items[i]
			if it == rem or isDescendantSafe(it, rem) then
				hasInst[it] = nil
			else
				w += 1
				items[w] = it
			end
		end
		if w < #items then
			for i = w + 1, #items do
				items[i] = nil
			end
			publish()
		end
	end
	const stop = bindDestroy(node, function()
		const a = collection
		destroyed, collection = true, nil
		if a ~= nil then
			const _okDestroy = pcall(a.Destroy, a)
		end
		for i = 1, #conns do
			dispose(conns[i])
		end
		table.clear(conns)
	end)
	const targetRoot: any, cs = if root ~= nil then root else game, Compat.getService("CollectionService")
	const okCol, created = tryMethod(cs, "CreateCollection", query, targetRoot)
	local attached = okCol and created ~= nil
	if attached and destroyed then
		const _okDestroy = pcall(created.Destroy, created)
	elseif attached then
		collection, created.OnAdded, created.OnRemoved = created, onAdd, onRem
		if type(created.ForEach) == "function" then
			const okE, errE = pcall(created.ForEach, created, addItem)
			if not okE then
				warn(`[Flux] collection ForEach error:\n{errE}`)
			end
			if #items > 0 then
				publish()
			end
		end
	end
	if not attached and not destroyed and cs ~= nil and string.match(query, "^%.[%w_%-]+$") ~= nil then
		const tag = string.sub(query, 2)
		const okT, tagged = tryMethod(cs, "GetTagged", tag)
		const okA, addedSig = tryMethod(cs, "GetInstanceAddedSignal", tag)
		const okR, removedSig = tryMethod(cs, "GetInstanceRemovedSignal", tag)
		if
			okT
			and type(tagged) == "table"
			and okA
			and okR
			and addedSig
			and removedSig
			and type(addedSig.Connect) == "function"
			and type(removedSig.Connect) == "function"
		then
			attached = true
			for _, inst in tagged do
				if root == nil or isDescendantSafe(inst, root) then
					addItem(inst)
				end
			end
			if #items > 0 then
				publish()
			end
			connectSig(addedSig, function(inst: Instance)
				if root == nil or isDescendantSafe(inst, root) then
					onAdd(inst)
				end
			end)
			connectSig(removedSig, onRem)
			if root ~= nil then
				connectSig((root :: any).DescendantAdded, function(inst: Instance)
					if destroyed then
						return
					end
					const okH, h = tryMethod(inst, "HasTag", tag)
					if if okH then h == true else select(2, tryMethod(cs, "HasTag", inst, tag)) == true then
						onAdd(inst)
					end
				end)
				connectSig((root :: any).DescendantRemoving, pruneRemoved)
			end
		end
	end
	if not attached and not destroyed and targetRoot ~= nil and type(targetRoot.QueryDescendants) == "function" then
		const canPrune = not (
			string.find(query, ":not", 1, true)
			or string.find(query, ":has", 1, true)
			or string.find(query, ":empty", 1, true)
		)
		const function refresh(ignoreInst: Instance?)
			if destroyed then
				return
			end
			const okQ, found = tryMethod(targetRoot, "QueryDescendants", query)
			if not okQ or type(found) ~= "table" then
				return
			end
			const nextItems: { Instance }, nextSet: { [Instance]: true } = {}, {}
			for _, inst in found do
				if
					(ignoreInst == nil or (inst ~= ignoreInst and not isDescendantSafe(inst, ignoreInst)))
					and not nextSet[inst]
				then
					nextSet[inst], nextItems[#nextItems + 1] = true, inst
				end
			end
			local changed = #nextItems ~= #items
			for i = 1, if changed then 0 else #nextItems do
				if items[i] ~= nextItems[i] then
					changed = true
					break
				end
			end
			if changed then
				items, hasInst = nextItems, nextSet
				publish()
			end
		end
		refresh(nil)
		connectSig(targetRoot.DescendantAdded, function()
			refresh(nil)
		end)
		local deferPending = false
		const function deferredRefresh()
			deferPending = false
			refresh(nil)
		end
		connectSig(targetRoot.DescendantRemoving, function(inst: Instance)
			if destroyed then
				return
			elseif canPrune then
				pruneRemoved(inst)
			else
				refresh(inst)
				if not destroyed and not deferPending then
					deferPending = true
					compatTask.defer(deferredRefresh)
				end
			end
		end)
		if not destroyed and cs ~= nil then
			const seenTags: { [string]: boolean } = {}
			const function onTag(inst: Instance)
				if not destroyed and isDescendantSafe(inst, targetRoot) then
					refresh(nil)
				end
			end
			for tag in string.gmatch(query, "%.([%w_%-]+)") do
				if not seenTags[tag] then
					seenTags[tag] = true
					const okA, aSig = tryMethod(cs, "GetInstanceAddedSignal", tag)
					const okR, rSig = tryMethod(cs, "GetInstanceRemovedSignal", tag)
					connectSig(if okA then aSig else nil, onTag)
					connectSig(if okR then rSig else nil, onTag)
				end
			end
		end
	end
	addCleanup(stop)
	return node :: Graph.Node<{ Instance }>
end

--- @ignore
function Bind.node(obj: any, second: any?): Graph.Node<any>
	if isInstance(obj) then
		if type(second) ~= "string" then
			error(
				`Flux(instance, property) expects a property, "$Attribute", or "#Tag" name, got {compatTypeof(second)}`,
				3
			)
		end
		return (Bind.from(signal(NO_VALUE), obj, second))
	elseif getSignalConnector(obj) ~= nil then
		return (Bind.fromSignal :: any)(obj, second)
	elseif second ~= nil then
		error(
			"Flux(value) takes a single argument; only an Instance takes a property name (or a signal an initial value)",
			3
		)
	end
	return new(obj)
end

--- @ignore
Bind.call = (
	function(_: unknown, obj: any, second: any?): Graph.Node<any>
		return Bind.node(obj, second)
	end
) :: (<A>(self: unknown, obj: A) -> Graph.Node<Type.FluxCall1<A>>) & (<A, B>(
	self: unknown,
	obj: A & (Instance | RBXScriptSignal | { read Connect: unknown } | { read connect: unknown }),
	second: B | Type.PropKeys<A> | "Name"
) -> Graph.Node<Type.FluxCallReturn<A, B>>)

--- @ignore
type OnFn =
	(<D, R>(
		deps: D & Type.CheckOnDeps<D>,
		fn: (input: Type.OnInput<D>, prevInput: Type.OnInput<D>?, prevResult: R?) -> ...R
	) -> (prevResult: R?) -> R)
	& (<D, R>(
		deps: D & Type.CheckOnDeps<D>,
		fn: (input: Type.OnInput<D>, prevInput: Type.OnInput<D>?, prevResult: R?) -> ...R,
		defer: boolean
	) -> (prevResult: R?) -> R?)
const function on<D, R>(
	deps: D,
	fn: (input: Type.OnInput<D>, prevInput: Type.OnInput<D>?, prevResult: R?) -> R,
	defer: boolean?
): (prevResult: R?) -> R?
	const rawDeps: any, rawFn: (any, any, any) -> any = deps, fn
	local isArray, count = type(rawDeps) == "table" and not isNode(rawDeps) and getmetatable(rawDeps) == nil, 0
	if isArray then
		for k in rawDeps do
			if type(k) == "number" and k >= 1 and k <= 0x1000000 and k == math.floor(k) then
				count = if k > count then k else count
			else
				isArray = false
				break
			end
		end
	end
	local prevInput: any, curInput: any, curPrevResult: any = nil, nil, nil
	const function runOnFn(): R
		const i, p = curInput, curPrevResult
		curInput, curPrevResult = nil, nil
		return rawFn(i, prevInput, p)
	end
	return function(prevResult: R?): R?
		local input
		if isArray then
			input = table.create(count)
			for i = 1, count do
				input[i] = read(rawDeps[i])
			end
		else
			input = read(rawDeps)
		end
		if defer then
			defer, prevInput = false, input
			return prevResult
		end
		curInput, curPrevResult = input, prevResult
		const res = untrack(runOnFn)
		prevInput = input
		return res
	end
end
--[[
Wraps `fn` so a [computed](https://flux.kohl.gg/guide/concepts/computeds) or
[effect](https://flux.kohl.gg/guide/concepts/effects) tracks only `deps` and runs `fn(input, prevInput, prevResult)`
untracked. Pass `defer = true` to skip the initial run and fire only when `deps` change. Under `--!strict`, `deps`
accepts a single reactive node/getter or a numeric array `{ a, b }` and rejects dictionary tables. At runtime, array
dependency tables accept only finite positive integer keys up to `0x1000000` (rejecting non-finite keys such as
`math.huge`); other tables are read as a single reactive source.

[Open Documentation](https://flux.kohl.gg/guide/concepts/tracking#flux-on)
]]
Bind.on = on :: OnFn

const function bindToInit(
	node: Graph.Node<any>,
	inst: Instance,
	prop: string,
	attr: boolean,
	key: string,
	pending: number,
	skipRelease: boolean?
): number
	if not skipRelease then
		release(inst, prop, attr)
	end
	const initVal, initVer, owned = raw(node), nodeVersion(node), claims[inst] or {}
	claims[inst], owned[key] = owned, pending
	writeOneSafe(inst, prop, attr, initVal, false)
	return initVer
end
--- @ignore
function Bind.to<T>(
	node: Graph.Node<T>,
	instance: Instance,
	property: string,
	isAttribute: boolean?,
	skipRelease: boolean?
)
	bindGeneration += 1
	const data, attribute, pendingToken = ensureBindData(node), isAttribute == true, bindGeneration
	const key = claimKey(property, attribute)
	data.eff, data.pin = data.eff or startBindEffect(node, data), (data.pin or 0) + 1
	const ok, initVerOrErr: any = pcall(bindToInit, node, instance, property, attribute, key, pendingToken, skipRelease)
	const pin = (data.pin or 1) - 1
	data.pin = if pin > 0 then pin else nil
	const afterOwned = claims[instance]
	if not ok or getBindData(node) ~= data or afterOwned == nil or afterOwned[key] ~= pendingToken then
		clearClaim(instance, key, pendingToken)
		releaseSignalEffectIfIdle(node, data)
		if not ok then
			error(initVerOrErr, 0)
		end
		return NOOP
	end
	const binds: { BindEntry } = data.binds or {}
	const entry: BindEntry = setmetatable(
		{ inst = instance, prop = property, attr = attribute, skip = initVerOrErr :: number },
		WEAK_V
	) :: any
	data.binds, binds[#binds + 1] = binds, entry
	return commitClaim(afterOwned, instance, key, function()
		if entry.inst ~= nil then
			entry.inst = nil
			removeFrom(binds, entry)
			releaseSignalEffectIfIdle(node, data)
		end
	end)
end

--- @ignore
function Bind.toFn(
	fn: (prev: any) -> any,
	instance: Instance,
	property: string,
	isAttribute: boolean?,
	skipRelease: boolean?
): () -> ()
	bindGeneration += 1
	const attribute, pendingToken = isAttribute == true, bindGeneration
	const key = claimKey(property, attribute)
	if not skipRelease then
		release(instance, property, attribute)
	end
	const owned = claims[instance] or {}
	claims[instance], owned[key] = owned, pendingToken
	const instRef: { Instance? } = setmetatable({ instance }, WEAK_V) :: any
	local hasVal, lastVal: any = false, nil
	@native
	const function runProp()
		const target = instRef[1]
		if target == nil then
			return
		end
		const nextVal = fn(lastVal)
		if hasVal and (nextVal == lastVal or (nextVal ~= nextVal and lastVal ~= lastVal)) then
			return
		end
		lastVal = nextVal
		writeOneSafe(target, property, attribute, nextVal, hasVal)
		hasVal = true
	end
	const ok, effInner: any = syncEffect(runProp)
	const afterOwned = claims[instance]
	if not ok or effInner == nil then
		clearClaim(instance, key, pendingToken)
		if not ok then
			error(effInner, 0)
		end
		return NOOP
	elseif afterOwned == nil or afterOwned[key] ~= pendingToken then
		disposeRaw(effInner)
		return NOOP
	end
	return commitClaim(afterOwned, instance, key, function()
		disposeRaw(effInner)
	end)
end

--- @ignore
function Bind.attach(instance: Instance, property: string, isAttribute: boolean?, releaser: any)
	const owned, key = claims[instance], claimKey(property, isAttribute)
	const claim = owned and owned[key]
	if type(claim) == "function" then
		owned[key] = { claim, releaser }
	elseif claim then
		table.insert(claim :: { any }, releaser)
	end
end
--[[
Creates a portal that mounts `children` into `target` (static
[`Instance`](https://create.roblox.com/docs/reference/engine/classes/Instance) or reactive target node) without
transferring ownership of `target`. A bare function passed as `children` is wrapped as a reactive `Flux.computed(fn)`
child factory (unlike `Flux.new` and `Flux.edit` tables where bare functions are imperative `fn(instance)` actions).
Mounted children are unparented when the owning scope tears down, the target changes, or the portal host is destroyed.

[Open Documentation](https://flux.kohl.gg/guide/roblox/creation#portals-flux-portal)
]]
function Bind.portal(
	target: Graph.Reactive<Instance?>,
	children: Type.Child | Type.Children | (() -> unknown) | nil
): Portal
	if target ~= nil and not isInstance(target) and not gi.isDynamic(target) then
		error(`Flux.portal expects an Instance, reactive target, or nil, got {compatTypeof(target)}`, 2)
	end
	return table.freeze({ PORTAL_SYMBOL, target, children, bindContext(callWithContext) :: any }) :: any
end
const function clearPortalMounted(state: { [string]: any })
	state.targetConn = dropConn(state.targetConn)
	for _, s in state.subCleanups do
		s()
	end
	table.clear(state.subCleanups)
	const target = state.currentTarget
	state.currentTarget = nil
	if target ~= nil then
		for _, inst in state.mountedInstances do
			if inst.Parent == target then
				setParent(inst, nil)
			end
		end
		refreshParentSlots(target)
	end
	table.clear(state.mountedInstances)
end
const function mountPortalItem(state: { [string]: any }, target: Instance, item: any, seen: { [any]: boolean }?)
	if isInstance(item) then
		ensureParentSlots(target)
		placeChildOrder(target, item)
		if setParent(item, target) then
			state.mountedInstances[#state.mountedInstances + 1] = item
		end
	elseif isNode(item) then
		state.subCleanups[#state.subCleanups + 1] = Bind.children(item, target)
	elseif type(item) == "function" then
		const cn = Graph.computed(item)
		const ok, res: any = pcall(Bind.children, cn, target)
		if not ok then
			cn:Destroy()
			error(res, 0)
		end
		state.subCleanups[#state.subCleanups + 1] = function()
			res()
			cn:Destroy()
		end
	elseif isPortal(item) then
		state.subCleanups[#state.subCleanups + 1] = mountPortal(item)
	elseif type(item) == "table" and not (seen and seen[item]) then
		const visited = seen or {}
		visited[item] = true
		for _, sub in item do
			mountPortalItem(state, target, sub, visited)
		end
		visited[item] = nil
	end
end
const function mountPortalTarget(state: { [string]: any }, target: any)
	clearPortalMounted(state)
	if state.stopped or target == nil then
		return
	elseif not isInstance(target) then
		error(`Flux.portal target must resolve to an Instance or nil, got {compatTypeof(target)}`, 2)
	end
	state.currentTarget, state.targetConn = target, (target :: Instance).Destroying:Once(state.clearFn)
	const ok, err: any = pcall(mountPortalItem, state, target, state.content)
	if not ok then
		clearPortalMounted(state)
		error(err, 0)
	end
end
--- @ignore
function mountPortal(portal: any): () -> ()
	const targetSpec, runInCtx: ((fn: (...any) -> ...any, ...any) -> ...any)? = portal[2], portal[4]
	const state: { [string]: any } = { content = portal[3], mountedInstances = {}, subCleanups = {}, stopped = false }
	state.clearFn = function()
		clearPortalMounted(state)
	end
	local eff: any = nil
	const function stop()
		if not state.stopped then
			state.stopped, eff = true, dropNode(eff)
			isolate(clearPortalMounted, state)
		end
	end
	const function runCtx(fn: (...any) -> ...any, ...: any): any
		return if runInCtx ~= nil then isolate(runInCtx, fn, ...) else isolate(fn, ...)
	end
	if gi.isDynamic(targetSpec) then
		local mountedTarget: any = UNMOUNTED
		eff = runCtx(effect, function()
			const nextT = read(targetSpec)
			if nextT ~= mountedTarget then
				mountedTarget = nextT
				isolate(mountPortalTarget, state, nextT)
			end
		end)
		const ok, err: any = pcall(nodePeek, eff)
		if not ok then
			warn(`[Flux] {err}`)
		end
	else
		runCtx(mountPortalTarget, state, targetSpec)
	end
	addCleanup(stop)
	return stop
end
--- @ignore
Bind.mountPortal = mountPortal

return table.freeze(Bind)
