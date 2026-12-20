--!strict
--!optimize 2
--[[
Instance property, attribute, tag, child, event, and two-way `model` bindings (`bind`, `property`, `collection`,
`fromSignal`, `on`, `listen`, `model`, `isModel`, `modelNode`, `portal`). Reactive child collection guards against cyclic
child tables to prevent stack overflow.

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
const isSignal, isComputed, isStale, signalGet, computedGet, syncEffect, disposeRaw, offDestroy, onDestroyLast, nodeVersion, wrapReadOnlySignal =
	gi.isSignal,
	gi.isComputed,
	gi.isStale,
	gi.signalGet,
	gi.computedGet,
	gi.syncEffect,
	gi.disposeRaw,
	gi.offDestroy,
	gi.onDestroyLast,
	gi.version,
	gi.wrapReadOnlySignal
const bindPropSub, bindRawPropSub, bindFnNew, resolveGetter, isRawSignalSetter, wrapRawSignal, rawOwner, hasNodeHooks, hooksFlag, takeFastBinds, flatArrays, isOwnedClean, PROP_BIND_TAG, WEAK_PROP_BIND_TAG, ATTR_BIND_TAG, FN_PROP_BIND_TAG, FN_ATTR_BIND_TAG, FN1_PROP_BIND_TAG, FN1_ATTR_BIND_TAG =
	gi.bindPropSub,
	gi.bindRawPropSub,
	gi.bindFnNew,
	gi.resolveGetter,
	gi.isRawSignalSetter,
	gi.wrapRawSignal,
	gi.rawOwner,
	gi.hasNodeHooks,
	gi.hooksFlag,
	gi.takeFastBinds,
	gi.flatArrays,
	gi.isOwnedClean,
	gi.propBindTag,
	gi.weakPropBindTag,
	gi.attrBindTag,
	gi.fnPropBindTag,
	gi.fnAttrBindTag,
	gi.fn1PropBindTag,
	gi.fn1AttrBindTag
const INF = math.huge
const MODEL_SYMBOL: any, PORTAL_SYMBOL: any, UNMOUNTED, NO_VALUE: any, NOOP =
	table.freeze({ type = "Model" }), table.freeze({ type = "Portal" }), table.freeze({}), nil, function() end
const EMPTY_PORTALS: { any } = table.freeze({}) :: any
--- @ignore
type Portal = Type.Portal
--- @ignore
type PortalChild = Type.PortalChild
--- @ignore
type ListenerEntry = {
	fn: ((value: any) -> ())?,
	skipVer: number?,
	prev: ListenerEntry?,
	next: ListenerEntry?,
}
--- @ignore
type ListenerList = {
	head: ListenerEntry?,
	tail: ListenerEntry?,
	count: number,
}
--- @ignore
type BindEntry = { inst: Instance?, prop: string, attr: boolean, skip: number?, idx: number? }
--- @ignore
type ChildrenState = { [string]: any }
--- @ignore
type ParentSlotList = {
	slots: { { child: Instance?, bind: ChildrenState?, offset: number? } },
	tail: number,
	dirty: boolean,
	remConn: { RBXScriptConnection? }?,
}
--- @ignore
type BindData = { [string]: any }
--- @ignore
type Claim = (() -> ()) | Graph.Node<any> | { (() -> ()) | Graph.Node<any> } | number
const WEAK_V: any, BIND_DATA_KEY: any = gi.weakV, table.freeze({})
const function wk(mode: string?): any
	return setmetatable({}, { __mode = mode or "k" })
end
const bindDataFallback: { [Graph.Node<any>]: BindData }, claims: { [Instance]: { [string]: Claim } } = wk(), wk()
const instRefs: { [Instance]: { Instance? } }, instClean: { [Instance]: { any } }, adoptedClean: { [any]: { any } } =
	wk(), wk(), wk()
const activeCleanState: { any } = setmetatable({}, WEAK_V) :: any
const orderState: { [Instance]: number | boolean }, autoOrderFloor: { [Instance]: number }, staticOrder: { [Instance]: number } =
	wk(), wk(), wk()
const parentSlots: { [Instance]: ParentSlotList }, childSlotParent: { [Instance]: Instance }, watchedParents: { [Instance]: boolean } =
	wk(), wk("kv"), wk()
const hasAutoFloors, hasFrozenBind = { v = false }, { v = false }
local bindGeneration, writeIdx, anyClaims = 0, 0, false
local mountPortal: (portal: any) -> (() -> (), (beforeClear: () -> ()) -> ())
local recentCleanLookup: ((Instance) -> { any }?)? = nil

const function getInstRef(inst: Instance): { Instance? }
	local ref = instRefs[inst]
	if ref == nil then
		ref = setmetatable({ inst }, WEAK_V) :: any
		instRefs[inst] = ref
	end
	return ref
end
const function isFastBind(v: any): boolean
	return type(v) == "table" and rawget(v, 2) == INF
end
const function disposeFast(e: any)
	const promoted: any = e.promoted
	if promoted ~= nil then
		e.promoted = nil
		(promoted :: () -> ())()
		return
	end
	if e[1] ~= nil then
		disposeRaw(e)
	end
end

const function getBindDataRaw(node: Graph.Node<any>): any
	if type(node) == "table" and not table.isfrozen(node) then
		return rawget(node :: any, BIND_DATA_KEY)
	end
	return bindDataFallback[node]
end
const function getBindData(node: Graph.Node<any>): BindData?
	const cur = getBindDataRaw(node)
	if cur == nil or isFastBind(cur) then
		return nil
	end
	return cur
end
const function setBindData(node: Graph.Node<any>, data: BindData?)
	if type(node) == "table" and not table.isfrozen(node) then
		rawset(node :: any, BIND_DATA_KEY, data)
	else
		if data ~= nil then
			hasFrozenBind.v = true
		end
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
const function weakConn(c: RBXScriptConnection): { RBXScriptConnection? }
	return setmetatable({ c }, WEAK_V) :: any
end
const function dropWeakConn(ref: { RBXScriptConnection? }?): nil
	if ref ~= nil then
		const c = ref[1]
		ref[1] = nil
		if c ~= nil then
			c:Disconnect()
		end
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
const function appendListener(list: ListenerList, entry: ListenerEntry)
	const tail = list.tail
	entry.prev, entry.next = tail, nil
	if tail ~= nil then
		tail.next = entry
	else
		list.head = entry
	end
	list.tail = entry
	list.count += 1
end
const function unlinkListener(list: ListenerList, entry: ListenerEntry)
	const prev, nextEntry = entry.prev, entry.next
	if prev ~= nil then
		prev.next = nextEntry
	elseif list.head == entry then
		list.head = nextEntry
	end
	if nextEntry ~= nil then
		nextEntry.prev = prev
	elseif list.tail == entry then
		list.tail = prev
	end
	entry.prev, entry.next = nil, nil
	list.count -= 1
end
const function swapRemoveBind(binds: { BindEntry }, entry: BindEntry)
	const idx = entry.idx
	if idx == nil then
		return
	end
	const last = #binds
	entry.idx = nil
	if idx < last then
		const moved = binds[last]
		binds[idx] = moved
		moved.idx = idx
	end
	binds[last] = nil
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
gi.setBindErrorHook(function(e: any, err: any)
	const tag = e[1]
	if tag == FN1_PROP_BIND_TAG or tag == FN1_ATTR_BIND_TAG then
		const ref = e[9]
		const inst = if type(ref) == "table" and getmetatable(ref) == WEAK_V then ref[1] else ref
		if inst ~= nil then
			warnWrite(tag == FN1_ATTR_BIND_TAG, e[10], inst, err)
		end
		return
	elseif tag == FN_PROP_BIND_TAG or tag == FN_ATTR_BIND_TAG then
		const ref = e.ref
		const inst = if type(ref) == "table" and getmetatable(ref) == WEAK_V then ref[1] else ref
		if inst ~= nil then
			warnWrite(tag == FN_ATTR_BIND_TAG, e.prop, inst, err)
		end
		return
	end
	const ref = e[8]
	const inst = if type(ref) == "table" and getmetatable(ref) == WEAK_V then ref[1] else ref
	if inst ~= nil then
		warnWrite(tag == ATTR_BIND_TAG, e[5], inst, err)
	end
end)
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
const function readProp(obj: any, key: string): any
	return obj[key]
end
const function tryMethod(obj: any, name: string, ...: any): (boolean, any)
	if obj == nil then
		return false, nil
	end
	const okFn, fn = pcall(readProp, obj, name)
	if okFn and type(fn) == "function" then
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
const function releaseInstClean(inst: Instance, prop: string, isAttr: boolean)
	local found: { any }? = instClean[inst]
	if found == nil and recentCleanLookup ~= nil then
		found = recentCleanLookup(inst)
	end
	if found == nil then
		local ad = adoptedClean[inst]
		if ad ~= nil then
			local nextAd = adoptedClean[ad]
			while nextAd ~= nil do
				ad = nextAd
				nextAd = adoptedClean[ad]
			end
			found = ad
		end
	end
	if found == nil then
		local cur: Instance? = inst.Parent
		while cur ~= nil do
			found = instClean[cur]
			if found ~= nil then
				break
			end
			if recentCleanLookup ~= nil then
				found = recentCleanLookup(cur)
				if found ~= nil then
					break
				end
			end
			cur = cur.Parent
		end
	end
	if found == nil then
		return
	end
	const list = found :: { any }
	const tag = if isAttr then ATTR_BIND_TAG else PROP_BIND_TAG
	const fnTag = if isAttr then FN_ATTR_BIND_TAG else FN_PROP_BIND_TAG
	const fn1Tag = if isAttr then FN1_ATTR_BIND_TAG else FN1_PROP_BIND_TAG
	for i = 3, #list do
		const item = list[i]
		if item and isFastBind(item) then
			const t = item[1]
			const origOrT = t or item.origTag
			if item[5] == prop and (origOrT == tag or (not isAttr and origOrT == WEAK_PROP_BIND_TAG)) then
				const ref = item[8]
				if (if type(ref) == "table" and getmetatable(ref) == WEAK_V then ref[1] else ref) == inst then
					list[i] = false
					disposeFast(item)
				end
			elseif t == fn1Tag and item[10] == prop then
				const ref = item[9]
				if (if type(ref) == "table" and getmetatable(ref) == WEAK_V then ref[1] else ref) == inst then
					list[i] = false
					disposeRaw(item)
				end
			elseif t == fnTag and item.prop == prop then
				const ref = item.ref
				if (if type(ref) == "table" and getmetatable(ref) == WEAK_V then ref[1] else ref) == inst then
					list[i] = false
					disposeRaw(item)
				end
			end
		end
	end
end
const function release(inst: Instance, prop: string, isAttr: boolean?)
	const attr = isAttr == true
	releaseInstClean(inst, prop, attr)
	const owned, key = claims[inst], claimKey(prop, attr)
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
		const pRef: { Instance? } = setmetatable({ parent }, WEAK_V) :: any
		d:Once(function()
			const p = pRef[1]
			if p == nil then
				return
			end
			watchedParents[p], staticOrder[p], orderState[p], autoOrderFloor[p] = nil, nil, nil, nil
			const l = parentSlots[p]
			if l ~= nil then
				l.remConn, parentSlots[p] = dropWeakConn(l.remConn), nil
			end
		end)
	end
end
const function armParentRem(parent: Instance, sl: ParentSlotList)
	const cr = (parent :: any).ChildRemoved
	if cr ~= nil then
		sl.dirty = false
		sl.remConn = weakConn(cr:Once(function()
			sl.dirty, sl.remConn = true, nil
		end))
	else
		sl.dirty, sl.remConn = true, nil
	end
end
const function ensureParentSlots(parent: Instance): ParentSlotList
	watchParent(parent)
	const existing = parentSlots[parent]
	if existing ~= nil then
		return existing
	end
	const created: ParentSlotList = { slots = {}, tail = (staticOrder[parent] or 0) + 1, dirty = true, remConn = nil }
	armParentRem(parent, created)
	parentSlots[parent] = created
	return created
end
@native
const function applyLayoutOrder(child: Instance, order: number): number
	const st = orderState[child]
	if st == false or (st == nil and not child:IsA("GuiObject")) then
		return order
	end
	const gui = child :: GuiObject
	const cur = gui.LayoutOrder
	if cur ~= 0 and cur ~= st then
		return order
	elseif cur ~= order then
		gui.LayoutOrder = order
	end
	orderState[child] = order
	return order + 1
end
const function applySingleOrder(child: Instance, order: number, floor: number?): (number, number)
	const st = orderState[child]
	const cur = if floor ~= nil and order < floor and st ~= false then (child :: GuiObject).LayoutOrder else -1
	const eff = if cur == 0 or st == cur then floor :: number else order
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
			if not bs.allPinned then
				for _, ch in bs.list do
					eff = if ch.Parent == parent then applyLayoutOrder(ch, eff) else eff
				end
			end
			bs.lastEndOrder, slots[w], w, order = eff, slot, w + 1, eff
		end
	end
	for i = w, #slots do
		slots[i] = nil
	end
	sl.tail = order
	if startIdx == 1 then
		if w > 1 then
			if sl.remConn == nil then
				armParentRem(parent, sl)
			else
				sl.dirty = false
			end
		end
	end
	return order
end
const function refreshParentSlots(parent: Instance)
	const sl = parentSlots[parent]
	if sl ~= nil then
		compactOrderSlots(parent, sl, 1, (staticOrder[parent] or 0) + 1, nil, nil)
		if #sl.slots == 0 then
			sl.remConn, parentSlots[parent] = dropWeakConn(sl.remConn), nil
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
	const st = orderState[child]
	if st == nil and not child:IsA("GuiObject") then
		return
	end
	watchParent(parent)
	const floor, sl = autoOrderFloor[child], parentSlots[parent]
	if sl == nil then
		const base = (staticOrder[parent] or 0) + 1
		if floor == nil then
			if st ~= false then
				const gui = child :: GuiObject
				const cur = gui.LayoutOrder
				if cur == 0 or cur == st then
					if cur ~= base then
						gui.LayoutOrder = base
					end
					orderState[child] = base
					staticOrder[parent] = base
				end
			end
			return
		end
		const eff, after = applySingleOrder(child, base, floor)
		staticOrder[parent] = if after > eff then eff else staticOrder[parent]
		return
	end
	const _, nextOrder =
		applySingleOrder(child, nextSlotOrder(parent, sl, childSlotParent[child] ~= parent, child, nil), floor)
	sl.tail, childSlotParent[child], sl.slots[#sl.slots + 1] = nextOrder, parent, { child = child, offset = floor }
end
const function placeNewChildOrder(parent: Instance, child: Instance)
	const st = orderState[child]
	if st == nil and not child:IsA("GuiObject") then
		return
	end
	const sl = parentSlots[parent]
	if sl ~= nil then
		placeChildOrder(parent, child)
		return
	end
	const floor = autoOrderFloor[child]
	const base = (staticOrder[parent] or 0) + 1
	if floor == nil then
		if st ~= false then
			const gui = child :: GuiObject
			const cur = gui.LayoutOrder
			if cur == 0 or cur == st then
				if cur ~= base then
					gui.LayoutOrder = base
				end
				orderState[child] = base
				staticOrder[parent] = base
			end
		end
		return
	end
	const eff, after = applySingleOrder(child, base, floor)
	staticOrder[parent] = if after > eff then eff else staticOrder[parent]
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
			if kindOf(child) == "Instance" then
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
			data.portalSlots = nil
		end
		return
	end
	const mounted, nOld = data.nextPortals or {}, if old ~= nil then #old else 0
	data.nextPortals = nil
	table.clear(mounted)
	local first = 1
	while first <= count and first <= nOld and old[first] and old[first].spec == portals[first] do
		mounted[first], old[first] = old[first], false
		first += 1
	end
	if first <= count then
		-- Portal keys point to the first unused mount. Numeric keys link duplicate
		-- occurrences so they are consumed in the same order they were mounted.
		const slots: { [any]: number } = data.portalSlots or {}
		for j = nOld, first, -1 do
			if not old[j] then
				continue
			end
			const spec = old[j].spec
			if slots[spec] then
				slots[j] = slots[spec]
			end
			slots[spec] = j
		end
		for i = first, count do
			const spec = portals[i]
			const j = slots[spec]
			if j then
				mounted[i], old[j], slots[spec] = old[j], false, slots[j]
			else
				mounted[i] = { spec = spec, stop = NOOP }
			end
		end
		table.clear(slots)
		data.portalSlots = slots
	end
	for j = first, nOld do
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
const function attachRange(
	list: { Instance },
	childList: { Instance },
	parent: Instance,
	oldN: number,
	prefix: number,
	startIdx: number,
	endIdx: number,
	skipUnchanged: boolean,
	layoutOrder: number,
	state: { number }?
): (boolean, number)
	local allPinned = true
	for i = startIdx, endIdx do
		const child = childList[i]
		if skipUnchanged and i <= oldN and list[i] == child then
			continue
		end
		const st = orderState[child]
		if st == false then
			-- pinned
		elseif st ~= nil then
			allPinned = false
			const gui = child :: GuiObject
			const cur = gui.LayoutOrder
			if cur == 0 or cur == st then
				if cur ~= layoutOrder then
					gui.LayoutOrder = layoutOrder
				end
				if st ~= layoutOrder then
					orderState[child] = layoutOrder
				end
				layoutOrder += 1
			end
		else
			allPinned = false
			layoutOrder = applyLayoutOrder(child, layoutOrder)
		end
		if i > prefix and list[i] ~= child then
			list[i] = child
		end
		if oldN == 0 or child.Parent ~= parent then
			if state ~= nil then
				state[1], state[2], state[3] = i, layoutOrder, if allPinned then 1 else 0
			end
			child.Parent = parent
		end
	end
	return allPinned, layoutOrder
end
@native
const function commitDom(
	bind: BindData,
	data: ChildrenState,
	parent: Instance,
	childList: { Instance },
	portalList: { any },
	isDirect: boolean?,
	flatMeta: any?
)
	const list, oldN, newN = data.list, #data.list, #childList
	local layoutOrder, prefix, removedCount = data.order or 1, 0, 0
	local oldMidEnd, newMidEnd = oldN, newN
	const skipUnchanged = oldN > 0 and data.allPinned == true
	const validPrev = flatMeta ~= nil and flatMeta.prevId ~= nil and data.lastFlatId == flatMeta.prevId
	data.lastFlatId = nil
	if oldN > 0 then
		const minN = if oldN < newN then oldN else newN
		if validPrev and skipUnchanged then
			const mp = flatMeta.matchedPrefix
			if mp ~= nil and mp <= minN then
				prefix = mp
			end
		end
		while prefix < minN and list[prefix + 1] == childList[prefix + 1] do
			prefix += 1
		end
		local suffix = 0
		const remMin = minN - prefix
		while suffix < remMin and list[oldN - suffix] == childList[newN - suffix] do
			suffix += 1
		end
		oldMidEnd, newMidEnd = oldN - suffix, newN - suffix
		if validPrev and flatMeta.pureReorder and skipUnchanged and oldN == newN then
			const sl = parentSlots[parent]
			if sl ~= nil and not sl.dirty then
				if prefix < newMidEnd then
					table.move(childList, prefix + 1, newMidEnd, prefix + 1, list)
				end
				data.lastFlatId = flatMeta.id
				syncPortals(data, portalList, #portalList)
				if not isDirect then
					table.clear(childList)
					bind.scratchChildren = childList
				end
				if #portalList > 0 then
					table.clear(portalList)
				end
				bind.scratchPortals, data.lastEndOrder = portalList, layoutOrder
				updateChildrenSlot(parent, data, layoutOrder)
				return
			end
		end
		if prefix < oldMidEnd then
			const inc: { [Instance]: true } = bind.scratchIncoming or {}
			bind.scratchIncoming = nil
			local anyIncoming = false
			for i = prefix + 1, newMidEnd do
				const c = childList[i]
				if i > oldMidEnd or list[i] ~= c then
					inc[c] = true
					anyIncoming = true
				end
			end
			for i = prefix + 1, oldMidEnd do
				const oldC = list[i]
				if
					(i > newMidEnd or oldC ~= childList[i])
					and oldC.Parent == parent
					and (not anyIncoming or inc[oldC] == nil)
				then
					removedCount += 1
					setParent(oldC, nil)
				end
			end
			if anyIncoming then
				table.clear(inc)
			end
			bind.scratchIncoming = inc
		end
		for i = newN + 1, oldN do
			list[i] = nil
		end
	end
	local allPinned = true
	if skipUnchanged and oldN == newN and removedCount == 0 and prefix == oldMidEnd then
		-- Identical list with all pinned children: nothing to update.
	else
		if skipUnchanged and oldN ~= newN and newMidEnd < newN then
			table.move(childList, newMidEnd + 1, newN, newMidEnd + 1, list)
		end
		const startIdx = if skipUnchanged then prefix + 1 else 1
		const endIdx = if skipUnchanged then newMidEnd else newN
		if startIdx <= endIdx then
			if IS_ROBLOX then
				const state: { number } = bind.scratchAttach or { startIdx, layoutOrder, 1 }
				bind.scratchAttach = nil
				state[1], state[2], state[3] = startIdx, layoutOrder, 1
				const ok, r1: any, r2: any = pcall(
					attachRange,
					list,
					childList,
					parent,
					oldN,
					prefix,
					startIdx,
					endIdx,
					skipUnchanged,
					layoutOrder,
					state
				)
				if ok then
					allPinned, layoutOrder = r1 :: boolean, r2 :: number
				else
					if not (type(r1) == "string" and string.find(r1, "is locked", 1, true) ~= nil) then
						bind.scratchAttach = state
						error(r1, 0)
					end
					const failAt = state[1]
					layoutOrder, allPinned = state[2], state[3] == 1
					for i = failAt + 1, endIdx do
						const child = childList[i]
						if skipUnchanged and i <= oldN and list[i] == child then
							continue
						end
						if orderState[child] ~= false then
							allPinned = false
							layoutOrder = applyLayoutOrder(child, layoutOrder)
						end
						if i > prefix then
							list[i] = child
						end
						if child.Parent ~= parent then
							setParent(child, parent)
						end
					end
				end
				bind.scratchAttach = state
			else
				allPinned, layoutOrder = attachRange(
					list,
					childList,
					parent,
					oldN,
					prefix,
					startIdx,
					endIdx,
					skipUnchanged,
					layoutOrder,
					nil
				)
			end
		end
	end
	data.allPinned = allPinned
	data.lastFlatId = if flatMeta ~= nil then flatMeta.id else nil
	syncPortals(data, portalList, #portalList)
	if not isDirect then
		table.clear(childList)
		bind.scratchChildren = childList
	end
	if #portalList > 0 then
		table.clear(portalList)
	end
	bind.scratchPortals, data.lastEndOrder = portalList, layoutOrder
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
	const portals: { any } = bind.scratchPortals or {}
	bind.scratchPortals = nil
	if type(value) == "table" and not isPortal(value) and not isInstance(value) then
		const meta = flatArrays[value]
		const n = #value
		if meta ~= nil and meta.len == n then
			isolate(commitDom, bind, data, parent, value, portals, true, meta)
			return
		end
		if n > 0 and kindOf(value[1]) == "Instance" then
			local flat = true
			local count = 0
			for k, child in value do
				count += 1
				if
					count > n
					or type(k) ~= "number"
					or k < 1
					or k > n
					or k ~= math.floor(k)
					or kindOf(child) ~= "Instance"
				then
					flat = false
					break
				end
			end
			if flat and count == n then
				isolate(commitDom, bind, data, parent, value, portals, true)
				return
			end
		end
		const children: { Instance } = bind.scratchChildren or {}
		bind.scratchChildren = nil
		collectChildren(value, children, portals, nil)
		isolate(commitDom, bind, data, parent, children, portals, false)
		return
	end
	const children: { Instance } = bind.scratchChildren or {}
	bind.scratchChildren = nil
	if isPortal(value) then
		portals[1] = value
	elseif isInstance(value) then
		children[1] = value
	end
	isolate(commitDom, bind, data, parent, children, portals, false)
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

const function releaseSignalEffectIfIdle<T>(node: Graph.Node<T>, data: BindData)
	const fns: ListenerList? = data.fn
	if data.pin ~= nil or (fns ~= nil and fns.count > 0) or (data.binds ~= nil and #data.binds > 0) then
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
const function writeEntry(binds: { BindEntry }, e: BindEntry, value: any, ver: number?, safe: boolean)
	const inst, sv = e.inst, e.skip
	e.skip = nil
	if inst == nil then
		swapRemoveBind(binds, e)
		return
	elseif sv ~= nil and sv == ver then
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
const function writeBatch(binds: { BindEntry }, list: { BindEntry }, n: number, value: any, ver: number?)
	for i = 1, n do
		writeIdx = i
		writeEntry(binds, list[i], value, ver, false)
	end
end
const function writeBinds<T>(node: Graph.Node<T>, data: BindData, value: any, ver: number?)
	const binds: { BindEntry }? = data.binds
	const n = if binds ~= nil then #binds else 0
	if n == 1 and binds ~= nil then
		writeEntry(binds, binds[1], value, ver, true)
		if #binds == 0 then
			releaseSignalEffectIfIdle(node, data)
		end
	elseif n > 1 and binds ~= nil then
		const list, prevIdx = table.move(binds, 1, n, 1, table.create(n) :: { BindEntry }), writeIdx
		writeIdx = 1
		const ok = pcall(writeBatch, binds, list, n, value, ver)
		const failAt = writeIdx
		writeIdx = prevIdx
		if not ok then
			for i = failAt, n do
				writeEntry(binds, list[i], value, ver, true)
			end
		end
		if #binds == 0 then
			releaseSignalEffectIfIdle(node, data)
		end
	end
end
const function cleanupChildrenBind<T>(node: Graph.Node<T>, parent: Instance?)
	const data = getBindData(node)
	const ch = if data ~= nil then data.children else nil
	if data == nil or ch == nil then
		return
	end
	ch.cleanupConnection, ch.eff = dropWeakConn(ch.cleanupConnection), dropNode(ch.eff)
	const boundParent = parent or childParent(ch)
	updateChildrenSlot(boundParent, ch, nil)
	syncPortals(ch, EMPTY_PORTALS, 0)
	if boundParent ~= nil then
		const list = ch.list
		for i = #list, 1, -1 do
			const child = list[i]
			if child and child.Parent == boundParent then
				setParent(child, nil)
			end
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
	const function runBind()
		const notify, binds: { BindEntry }?, fns: ListenerList? = data.flushed, data.binds, data.fn
		data.flushed = true
		const value, ver = nodeGet(node), nodeVersion(node)
		data.value, data.ver = value, ver
		local hasFn = fns ~= nil and fns.count > 0
		if hasFn and not notify and fns ~= nil then
			hasFn = false
			local cur: ListenerEntry? = fns.head
			while cur ~= nil do
				if cur.skipVer ~= nil and cur.skipVer ~= ver then
					hasFn = true
				elseif not hasFn and cur.skipVer == ver then
					cur.skipVer = nil
				end
				cur = cur.next
			end
		end
		const nb = if binds ~= nil then #binds else 0
		if not hasFn and nb == 1 and binds ~= nil and binds[1].inst ~= nil and binds[1].skip ~= nil then
			const sv = binds[1].skip
			binds[1].skip = nil
			if sv == ver then
				return
			end
		end
		if hasFn or nb > 0 then
			const sa, s1, s2, s3, s4, s5, s6 = suspend()
			if hasFn and fns ~= nil then
				const n = fns.count
				if n == 1 then
					const head = fns.head
					if head ~= nil then
						dispatchListener(head, value, ver)
					end
				elseif n > 1 then
					const snap = table.create(n) :: { ListenerEntry }
					local cur: ListenerEntry? = fns.head
					local i = 0
					while cur ~= nil do
						i += 1
						snap[i] = cur
						cur = cur.next
					end
					for j = 1, i do
						dispatchListener(snap[j], value, ver)
					end
				end
			end
			writeBinds(node, data, value, ver)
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
	const existing = getBindDataRaw(node)
	local promotedList: { any }? = nil
	if existing ~= nil then
		if not isFastBind(existing) then
			return existing
		elseif existing[1] ~= nil then
			promotedList = { existing }
		end
	end
	const sigFasts = takeFastBinds(node)
	if sigFasts ~= nil then
		if promotedList == nil then
			promotedList = sigFasts
		else
			for _, f in sigFasts do
				if not table.find(promotedList, f) then
					promotedList[#promotedList + 1] = f
				end
			end
		end
	end
	const data: BindData = { flushed = false }
	setBindData(node, data)
	const function onNodeDestroy()
		if getBindData(node) ~= data then
			return
		end
		data.destroyCleanup, data.eff = nil, dropNode(data.eff)
		const fns: ListenerList?, binds: { BindEntry }? = data.fn, data.binds
		if fns ~= nil then
			local cur: ListenerEntry? = fns.head
			while cur ~= nil do
				const nextEntry = cur.next
				cur.fn, cur.prev, cur.next = nil, nil, nil
				cur = nextEntry
			end
			fns.head, fns.tail, fns.count = nil, nil, 0
		end
		if binds ~= nil then
			for _, e in binds do
				e.inst, e.idx = nil, nil
			end
			table.clear(binds)
		end
		if data.children ~= nil then
			cleanupChildrenBind(node)
		end
		setBindData(node, nil)
	end
	data.destroyCleanup = onNodeDestroy
	onDestroyLast(node, onNodeDestroy)
	if promotedList ~= nil then
		const binds: { BindEntry } = {}
		const ver = nodeVersion(node)
		for _, promotedFast in promotedList do
			const ref = promotedFast[8]
			const inst = if type(ref) == "table" and getmetatable(ref) == WEAK_V then ref[1] else ref
			const origTag = promotedFast[1]
			const prop, attr, wasDirty = promotedFast[5], origTag == ATTR_BIND_TAG, promotedFast[3] == 0
			promotedFast.origTag = origTag
			disposeRaw(promotedFast)
			if inst ~= nil then
				const idx = #binds + 1
				const entry: BindEntry = setmetatable(
					{ inst = inst, prop = prop, attr = attr, skip = if wasDirty then nil else ver, idx = idx },
					WEAK_V
				) :: any
				binds[idx] = entry
				promotedFast.promoted = function()
					if entry.inst ~= nil or entry.idx ~= nil then
						entry.inst = nil
						swapRemoveBind(binds, entry)
						releaseSignalEffectIfIdle(node, data)
					end
				end
			end
		end
		if #binds > 0 then
			data.binds = binds
			data.eff = startBindEffect(node, data)
		end
	end
	return data
end

const Bind = {
	--- @ignore
	pinOrder = function(inst: Instance)
		orderState[inst], autoOrderFloor[inst] = false, nil
	end,
	--- @ignore
	setAutoOrder = function(inst: Instance, order: number)
		const st = orderState[inst]
		if st == false or (st == nil and not inst:IsA("GuiObject")) then
			return
		end
		const gui = inst :: GuiObject
		if gui.LayoutOrder ~= 0 and st ~= gui.LayoutOrder then
			return
		end
		gui.LayoutOrder = order
		if order > 0 then
			hasAutoFloors.v = true
			orderState[inst], autoOrderFloor[inst] = order, order
		else
			orderState[inst], autoOrderFloor[inst] = if order == 0 then false else nil, nil
		end
	end,
	--- @ignore
	placeChildOrder = placeChildOrder,
	--- @ignore
	placeNewChildOrder = placeNewChildOrder,
	--- @ignore
	applyLayoutOrder = applyLayoutOrder,
	--- @ignore
	setAttribute = setAttribute,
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
	--- @ignore
	disposeFast = disposeFast,
	--- @ignore
	isFastBind = isFastBind,
	--- @ignore
	instClean = instClean,
	--- @ignore
	adoptedClean = adoptedClean,
	--- @ignore
	orderState = orderState,
	--- @ignore
	staticOrder = staticOrder,
	--- @ignore
	hasAutoFloors = hasAutoFloors,
	--- @ignore
	hasFrozenBind = hasFrozenBind,
	--- @ignore
	MODEL_SYMBOL = MODEL_SYMBOL,
	--- @ignore
	BIND_DATA_KEY = BIND_DATA_KEY,
	--- @ignore
	getInstRef = getInstRef,
	--- @ignore
	setRecentCleanLookup = function(fn: ((Instance) -> { any }?)?)
		recentCleanLookup = fn
	end,
	--- @ignore
	setActiveClean = function(owner: any, inst: Instance?, clean: { any }?)
		activeCleanState[1], activeCleanState[2], activeCleanState[3] = owner, inst, clean
	end,
}

--- @ignore
type ModelFn =
	(<T>(
		node: {
			read get: (never) -> T,
			read peek: (never) -> T,
			read set: (never, T, boolean?) -> unknown,
			read __fluxProp: T,
		}
	) -> Type.Model<T>)
	& (<T>(get: () -> T, set: (value: T, force: boolean?) -> unknown) -> Type.Model<T>)

--[[
Wraps a writable reactive [node](https://flux.kohl.gg/guide/concepts/signals) or a
[`Flux.createSignal`](https://flux.kohl.gg/guide/tips/optimization#zero-wrapper-primitives) `(get, set)` pair for
two-way binding on an [`Instance`](https://create.roblox.com/docs/reference/engine/classes/Instance) property,
`Flux.attr` attribute, or `Flux.tag` entry. Updates the instance from the signal and writes changes back when the
instance fires its changed signal.

[Open Documentation](https://flux.kohl.gg/guide/roblox/creation#flux-model-two-way-binding-in-one-key)
]]
Bind.model = (
	function(nodeOrGet: any, setter: any?): any
		if type(nodeOrGet) == "function" then
			if type(setter) ~= "function" then
				error(
					`Flux.model(get, set) expects a setter function as the second argument, got {compatTypeof(setter)}`,
					2
				)
			end
			const rawNode, isSig = resolveGetter(nodeOrGet)
			if rawNode == nil or not isSig then
				error("Flux.model(get, set) expects a writable Flux.createSignal getter and setter pair", 2)
			end
			const wrapped = wrapRawSignal(rawNode)
			if isRawSignalSetter(setter) then
				return table.freeze({ MODEL_SYMBOL, wrapped })
			end
			return table.freeze({ MODEL_SYMBOL, wrapped, setter })
		end
		if not isNode(nodeOrGet) then
			error(`Flux.model expects a reactive node, got {compatTypeof(nodeOrGet)}`, 2)
		end
		const mt: any = getmetatable(nodeOrGet :: any)
		if isComputed(nodeOrGet) or (type(mt) == "table" and mt.__readOnly) then
			error("Flux.model expects a writable signal node, got a read-only node", 2)
		end
		return table.freeze({ MODEL_SYMBOL, nodeOrGet })
	end
) :: ModelFn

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
function Bind.children<T>(node: Graph.Node<T>, parent: Instance, layoutOrder: number?): (() -> (), () -> ())
	bindGeneration += 1
	const data, token = ensureBindData(node), bindGeneration
	const parentRef: { Instance? } = setmetatable({ parent }, WEAK_V) :: any
	const function disconnectBind()
		if data.children ~= nil and data.children.token == token then
			cleanupChildrenBind(node, parentRef[1])
		end
	end
	const function stopEff()
		const cur = data.children
		if cur ~= nil and cur.token == token then
			cur.cleanupConnection, cur.eff = dropWeakConn(cur.cleanupConnection), dropNode(cur.eff)
		end
	end
	const ch: ChildrenState = data.children or { list = {} }
	if data.children ~= nil then
		ch.cleanupConnection, ch.eff = dropWeakConn(ch.cleanupConnection), dropNode(ch.eff)
		const prevParent = childParent(ch)
		if prevParent ~= nil and prevParent ~= parent then
			updateChildrenSlot(prevParent, ch, nil)
			for _, child in ch.list do
				if child and child.Parent == prevParent then
					setParent(child, nil)
				end
			end
			table.clear(ch.list)
			ch.lastFlatId = nil
		end
	end
	data.children = ch
	const order = attachChildrenSlot(parent, ch, layoutOrder)
	ch.cleanupConnection, ch.offset, ch.order, ch.lastEndOrder, ch.parentRef, ch.token =
		weakConn(parent.Destroying:Once(disconnectBind)), layoutOrder, order, order, parentRef, token
	const childEff = isolate(effect, function()
		if parentRef[1] == nil then
			disconnectBind()
			return
		end
		const val = get(node)
		if parentRef[1] == nil then
			disconnectBind()
			return
		end
		applyChildren(data, val)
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
	return disconnectBind, stopEff
end

--[[
Subscribes `fn` to updates of `node` with
[`RBXScriptSignal:Connect`](https://create.roblox.com/docs/reference/engine/datatypes/RBXScriptSignal#Connect) semantics
and returns an unsubscribe function. Disconnects automatically when the owning scope tears down. Fires on each flush
after `node` changes and spawns `fn(value)` on its own thread via
[`task.spawn`](https://create.roblox.com/docs/reference/engine/libraries/task#spawn) so callbacks can yield freely.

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
	const fnData: ListenerList = data.fn or { head = nil, tail = nil, count = 0 }
	data.fn = fnData
	appendListener(fnData, entry)
	const function disconnect()
		if entry.fn ~= nil then
			entry.fn, entry.skipVer = nil, nil
			unlinkListener(fnData, entry)
			releaseSignalEffectIfIdle(node, data)
		end
	end
	addCleanup(disconnect)
	return disconnect
end

--- @ignore
function Bind.from<T>(
	node: Graph.Node<T>,
	instance: Instance,
	name: string,
	isAttribute: boolean?,
	isTag: boolean?,
	customSetter: ((value: any) -> unknown)?
)
	const attribute = isAttribute == true
	const rawNode: any, rawInst: any = node, instance
	const function applyValue(v: any)
		if customSetter ~= nil then
			customSetter(v)
		else
			rawNode:set(v)
		end
	end
	local disconnect: () -> ()
	if isTag then
		applyValue(instance:HasTag(name))
		disconnect = onTagChanged(instance, name, applyValue)
	else
		applyValue(if attribute then instance:GetAttribute(name) else rawInst[name])
		const conn = onChanged(instance, name, attribute, applyValue)
		if IS_ROBLOX and not attribute and (name == "AbsoluteSize" or name == "AbsolutePosition") then
			const rs, geoSync = Compat.getService("RunService"), makeGeoSync(instance, name, applyValue)
			local stopped, postLayout: RBXScriptConnection? = false, nil
			const function scheduleSync()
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
			end
			const ancestry = instance.AncestryChanged:Connect(scheduleSync)
			if instance:IsDescendantOf(game) then
				scheduleSync()
			end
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
	return wrapReadOnlySignal(node)
end
--[[
Creates a [node](https://flux.kohl.gg/guide/concepts/signals#bridging-signals) updated from the first argument of an
[`RBXScriptSignal`](https://create.roblox.com/docs/reference/engine/datatypes/RBXScriptSignal) or signal table with
`:Connect()` / `:connect()`. Seeds from `initial`, deduplicates equal values, and disconnects automatically when the
node or its owning scope is destroyed.

[Open Documentation](https://flux.kohl.gg/guide/concepts/signals#bridging-signals)
]]
Bind.fromSignal = fromSignal :: (<S>(
	signal: S & (RBXScriptSignal<...any> | { read Connect: unknown } | { read connect: unknown })
) -> Graph.Node<Type.SignalPayload<S>?>) & (<S, I>(
	signal: S & (RBXScriptSignal<...any> | { read Connect: unknown } | { read connect: unknown }),
	initial: I
) -> Graph.Node<Type.SignalPayload<S> | I>)

--[[
Creates a [node](https://flux.kohl.gg/guide/concepts/signals) mirroring an
[`Instance`](https://create.roblox.com/docs/reference/engine/classes/Instance) property. Disconnects automatically when
`instance`, the node, or its owning scope is destroyed.

```luau
const text = Flux.property(textBox, "Text")
const health = Flux.attr(character, "Health")
const isEnemy = Flux.tag(character, "Enemy")
```

[Open Documentation](https://flux.kohl.gg/guide/concepts/signals#binding-from-an-instance-property)
]]
function Bind.property<I, K>(
	instance: I & Instance,
	property: (K | Type.PropKeys<I> | "Name") & Type.PropertyArgument<K, Type.PropKeys<I>>
): Graph.Node<Type.PropertyType<I, K>>
	if not isInstance(instance) then
		error(`Flux.property expects an Instance, got {compatTypeof(instance)}`, 2)
	elseif type(property) ~= "string" then
		error(`Flux.property expects a property name, got {compatTypeof(property)}`, 2)
	end
	return wrapReadOnlySignal(Bind.from(signal(NO_VALUE), instance, property, false, false))
end

--- @ignore
function Bind.attrNode(instance: Instance, name: string): Graph.Node<unknown>
	if type(name) ~= "string" then
		error(`Flux.attr expects an attribute name string, got {compatTypeof(name)}`, 3)
	elseif name == "" then
		error("Flux.attr attribute name cannot be empty", 3)
	end
	return wrapReadOnlySignal(Bind.from(signal(NO_VALUE), instance, name, true, false))
end

--- @ignore
function Bind.tagNode(instance: Instance, tag: string): Graph.Node<boolean>
	if type(tag) ~= "string" then
		error(`Flux.tag expects a tag name string, got {compatTypeof(tag)}`, 3)
	elseif tag == "" then
		error("Flux.tag tag name cannot be empty", 3)
	end
	return wrapReadOnlySignal(Bind.from(signal(NO_VALUE), instance, tag, false, true))
end

--[[
Creates a reactive `Node<{ Instance }>` backed by `CollectionService:CreateCollection(query, root or game)`.
Falls back to `CollectionService` tag signals (for single `.Tag` selectors) or `(root or game):QueryDescendants(query)`
with `DescendantAdded`/`DescendantRemoving` and tag signals when `CreateCollection` is unavailable or unsupported.
Destroys the underlying collection automatically when `root`, the node, or its owning scope is destroyed.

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
			const okD, destroyFn = pcall(readProp, a, "Destroy")
			if okD and type(destroyFn) == "function" then
				const _okDestroy = pcall(destroyFn, a)
			end
		end
		for i = 1, #conns do
			dispose(conns[i])
		end
		table.clear(conns)
		table.clear(items)
		table.clear(hasInst)
	end)
	if root ~= nil and root ~= game then
		connectSig((root :: any).Destroying, stop)
	end
	const targetRoot: any, cs = if root ~= nil then root else game, Compat.getService("CollectionService")
	const okCol, created = tryMethod(cs, "CreateCollection", query, targetRoot)
	local attached = okCol and created ~= nil
	if attached and destroyed then
		const okD, destroyFn = pcall(readProp, created, "Destroy")
		if okD and type(destroyFn) == "function" then
			const _okDestroy = pcall(destroyFn, created)
		end
	elseif attached then
		const okAdded, addedVal = pcall(readProp, created, "OnAdded")
		const okRemoved, removedVal = pcall(readProp, created, "OnRemoved")
		local okAddConn, addConnect: any = false, nil
		if okAdded and addedVal ~= nil then
			okAddConn, addConnect = pcall(readProp, addedVal, "Connect")
		end
		local okRemConn, remConnect: any = false, nil
		if okRemoved and removedVal ~= nil then
			okRemConn, remConnect = pcall(readProp, removedVal, "Connect")
		end
		local wired = false
		if okAddConn and type(addConnect) == "function" and okRemConn and type(remConnect) == "function" then
			collection = created
			const okC1, c1 = pcall(addConnect, addedVal, onAdd)
			if okC1 and c1 ~= nil then
				if destroyed then
					dispose(c1)
				else
					conns[#conns + 1] = c1
				end
			end
			local okC2, c2: any = false, nil
			if okC1 and c1 ~= nil and not destroyed then
				okC2, c2 = pcall(remConnect, removedVal, onRem)
				if okC2 and c2 ~= nil then
					if destroyed then
						dispose(c2)
					else
						conns[#conns + 1] = c2
					end
				end
			end
			if okC1 and c1 ~= nil and okC2 and c2 ~= nil then
				wired = true
			elseif not destroyed then
				if okC1 and c1 ~= nil then
					removeFrom(conns, c1)
					dispose(c1)
				end
				if okC2 and c2 ~= nil then
					removeFrom(conns, c2)
					dispose(c2)
				end
			end
		else
			const okAssign = pcall(function()
				created.OnAdded = onAdd
				created.OnRemoved = onRem
			end)
			if okAssign then
				collection = created
				wired = true
			end
		end
		if wired and not destroyed then
			const okForEach, forEachFn = pcall(readProp, created, "ForEach")
			if okForEach and type(forEachFn) == "function" then
				const okE, errE = pcall(forEachFn, created, addItem)
				if not okE then
					warn(`[Flux] collection ForEach error:\n{errE}`)
				end
				if #items > 0 then
					publish()
				end
			end
		elseif not wired and not destroyed then
			collection, attached = nil, false
			const okD, destroyFn = pcall(readProp, created, "Destroy")
			if okD and type(destroyFn) == "function" then
				const _okDestroy = pcall(destroyFn, created)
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
	local hasQuery = false
	if not attached and not destroyed and targetRoot ~= nil then
		const okQFn, qFn = pcall(readProp, targetRoot, "QueryDescendants")
		hasQuery = okQFn and type(qFn) == "function"
	end
	if hasQuery then
		const canPrune = not (
			string.find(query, ":not", 1, true)
			or string.find(query, ":has", 1, true)
			or string.find(query, ":empty", 1, true)
		)
		local queryWarned = false
		const function refresh(ignoreInst: Instance?)
			if destroyed then
				return
			end
			const okQFn, qFn = pcall(readProp, targetRoot, "QueryDescendants")
			if not okQFn or type(qFn) ~= "function" then
				return
			end
			const okQ, found = isolate(pcall, qFn, targetRoot, query)
			if not okQ then
				if not queryWarned then
					queryWarned = true
					warn(`[Flux] collection QueryDescendants error for "{query}":\n{found}`)
				end
				return
			elseif type(found) ~= "table" then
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
	return wrapReadOnlySignal(node) :: Graph.Node<{ Instance }>
end

--- @ignore
function Bind.node(obj: any, second: any?): Graph.Node<any>
	if isInstance(obj) then
		if type(second) ~= "string" then
			error(`Flux(instance, property) expects a property name, got {compatTypeof(second)}`, 3)
		end
		return wrapReadOnlySignal(Bind.from(signal(NO_VALUE), obj, second, false, false))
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
) :: (<A>(self: unknown, obj: A & Type.FluxPlainValue<A>) -> Graph.State<A>) & (<A>(self: unknown, obj: A & Type.FluxNonPlainValue<A>) -> Graph.Node<Type.FluxCall1<A>>) & (<A, B>(
	self: unknown,
	obj: A & Instance,
	second: B & (Type.PropKeys<A> | "Name")
) -> Graph.Node<Type.PropertyType<A, B>>) & (<A, B>(
	self: unknown,
	obj: A & (RBXScriptSignal<...any> | { read Connect: unknown } | { read connect: unknown }),
	second: B
) -> Graph.Node<Type.SignalPayload<A> | B>)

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
untracked. Pass `defer = true` to skip the initial run and fire only when `deps` change. Pass a single reactive
node/getter or a numeric array `{ a, b }`; array dependency tables accept finite positive integer keys up to
`0x1000000` (other tables are read as a single reactive source).

[Open Documentation](https://flux.kohl.gg/guide/concepts/tracking#flux-on)
]]
Bind.on = on :: (<D, R>(
	deps: D & Type.CheckOnDeps<D>,
	fn: (input: Type.OnInput<D>, prevInput: Type.OnInput<D>?, prevResult: R?) -> ...R
) -> (prevResult: R?) -> R) & (<D, R>(
	deps: D & Type.CheckOnDeps<D>,
	fn: (input: Type.OnInput<D>, prevInput: Type.OnInput<D>?, prevResult: R?) -> ...R,
	defer: false
) -> (prevResult: R?) -> R) & (<D, R>(
	deps: D & Type.CheckOnDeps<D>,
	fn: (input: Type.OnInput<D>, prevInput: Type.OnInput<D>?, prevResult: R?) -> ...R,
	defer: boolean
) -> (prevResult: R?) -> R?)

const function reserveClaim(inst: Instance, key: string, pending: number, skipRelease: boolean?): { [string]: Claim }?
	if not skipRelease then
		const isAttr = string.byte(key, 1) == 36
		releaseInstClean(inst, if isAttr then string.sub(key, 2) else key, isAttr)
	end
	const owned: { [string]: Claim } = claims[inst] or {}
	const prev: any = owned[key]
	anyClaims = true
	claims[inst], owned[key] = owned, pending
	if not skipRelease and prev ~= nil then
		const ok, err = pcall(function()
			if type(prev) == "function" then
				(prev :: () -> ())()
			elseif type(prev) == "table" then
				for _, r in prev :: { any } do
					if type(r) == "function" then
						(r :: any)()
					else
						dispose(r)
					end
				end
			end
		end)
		if not ok then
			clearClaim(inst, key, pending)
			error(err, 0)
		end
		if claims[inst] ~= owned or owned[key] ~= pending then
			return nil
		end
	end
	return owned
end
const function bindToInit(
	node: Graph.Node<any>,
	inst: Instance,
	prop: string,
	attr: boolean,
	key: string,
	pending: number,
	skipRelease: boolean?
): number
	const owned = reserveClaim(inst, key, pending, skipRelease)
	if owned == nil then
		return 0
	end
	const initVal, initVer = raw(node), nodeVersion(node)
	if claims[inst] ~= owned or owned[key] ~= pending then
		return initVer
	end
	writeOneSafe(inst, prop, attr, initVal, false)
	return initVer
end
const function canFastBind(node: Graph.Node<any>): boolean
	if
		not (isSignal(node) or isComputed(node))
		or table.isfrozen(node :: any)
		or hasNodeHooks(node)
		or (hooksFlag.hasHooks and isComputed(node))
	then
		return false
	end
	const cur = rawget(node :: any, BIND_DATA_KEY)
	return cur == nil or (isFastBind(cur) and cur[1] == nil)
end

--- @ignore
function Bind.toNew<T>(
	node: Graph.Node<T>,
	instance: Instance,
	property: string,
	isAttribute: boolean?,
	clean: { any },
	scoped: boolean?
): boolean
	const attribute = isAttribute == true
	if isSignal(node) and not table.isfrozen(node :: any) and not hasNodeHooks(node) then
		const cur = rawget(node :: any, BIND_DATA_KEY)
		if cur == nil or (isFastBind(cur) and cur[1] == nil) then
			const initVal = rawget(node :: any, 1)[1]
			if attribute then
				setAttribute(instance, property, initVal)
			else
				(instance :: any)[property] = initVal
			end
			const e = bindPropSub(node, if scoped then instance else getInstRef(instance), property, attribute)
			if e ~= nil then
				clean[#clean + 1] = e
			end
			return true
		end
	elseif canFastBind(node) then
		const initVal, ver0 = raw(node), nodeVersion(node)
		if attribute then
			setAttribute(instance, property, initVal)
		else
			(instance :: any)[property] = initVal
		end
		-- Re-check after initial write in case a re-entrant listener replaced or attached to `node`.
		if canFastBind(node) then
			const e = bindPropSub(node, if scoped then instance else getInstRef(instance), property, attribute)
			if e ~= nil then
				rawset(node :: any, BIND_DATA_KEY, e)
				clean[#clean + 1] = e
				if nodeVersion(node) ~= ver0 then
					const latest = raw(node)
					if attribute then
						setAttribute(instance, property, latest)
					else
						(instance :: any)[property] = latest
					end
				end
			end
			return true
		end
	end
	clean[#clean + 1] = Bind.to(node, instance, property, attribute, true)
	return false
end

--- @ignore
function Bind.to<T>(
	node: Graph.Node<T>,
	instance: Instance,
	property: string,
	isAttribute: boolean?,
	skipRelease: boolean?
)
	const attribute = isAttribute == true
	if canFastBind(node) then
		bindGeneration += 1
		const pendingToken = bindGeneration
		const key = claimKey(property, attribute)
		const owned = reserveClaim(instance, key, pendingToken, skipRelease)
		if owned == nil then
			return NOOP, false
		end
		const initVal, ver0 = raw(node), nodeVersion(node)
		if claims[instance] ~= owned or owned[key] ~= pendingToken then
			return NOOP, false
		end
		writeOneSafe(instance, property, attribute, initVal, false)
		const afterOwned = claims[instance]
		if afterOwned == nil or afterOwned[key] ~= pendingToken then
			return NOOP, false
		end
		if canFastBind(node) then
			const e = bindPropSub(node, getInstRef(instance), property, attribute)
			if e == nil then
				clearClaim(instance, key, pendingToken)
				return NOOP, true
			end
			rawset(node :: any, BIND_DATA_KEY, e)
			if nodeVersion(node) ~= ver0 then
				writeOneSafe(instance, property, attribute, raw(node), true)
			end
			const unbind = commitClaim(afterOwned, instance, key, function()
				disposeFast(e)
			end)
			return unbind, true
		end
		clearClaim(instance, key, pendingToken)
	end
	bindGeneration += 1
	const data, pendingToken = ensureBindData(node), bindGeneration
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
		return NOOP, false
	end
	const binds: { BindEntry } = data.binds or {}
	const idx = #binds + 1
	const entry: BindEntry = setmetatable(
		{ inst = instance, prop = property, attr = attribute, skip = initVerOrErr :: number, idx = idx },
		WEAK_V
	) :: any
	data.binds, binds[idx] = binds, entry
	const unbind = commitClaim(afterOwned, instance, key, function()
		if entry.inst ~= nil or entry.idx ~= nil then
			entry.inst = nil
			swapRemoveBind(binds, entry)
			releaseSignalEffectIfIdle(node, data)
		end
	end)
	return unbind, true
end

--- @ignore
function Bind.toFnNew(
	fn: (prev: any) -> any,
	instance: Instance,
	property: string,
	isAttribute: boolean?,
	clean: { any },
	scoped: boolean?
): boolean
	const rawNode, isSig = resolveGetter(fn)
	if rawNode ~= nil then
		const attribute = isAttribute == true
		const initVal = if isSig then rawNode[1] else untrack(fn)
		if attribute then
			setAttribute(instance, property, initVal)
		else
			(instance :: any)[property] = initVal
		end
		const e = bindRawPropSub(rawNode, if scoped then instance else getInstRef(instance), property, attribute)
		if e ~= nil then
			clean[#clean + 1] = e
		end
		return hooksFlag.hasHooks and (not isSig or rawNode.hooks ~= nil)
	end
	const ok, effInner, hookedSrc =
		bindFnNew(fn, if scoped then instance else getInstRef(instance), property, isAttribute == true)
	if not ok then
		error(effInner, 0)
	elseif effInner ~= nil then
		clean[#clean + 1] = effInner
	end
	return hookedSrc == true
end

--- @ignore
function Bind.toFn(
	fn: (prev: any) -> any,
	instance: Instance,
	property: string,
	isAttribute: boolean?,
	skipRelease: boolean?
): () -> ()
	const rawNode, isSig = resolveGetter(fn)
	if rawNode ~= nil then
		bindGeneration += 1
		const attribute, pendingToken = isAttribute == true, bindGeneration
		const key = claimKey(property, attribute)
		const owned = reserveClaim(instance, key, pendingToken, skipRelease)
		if owned == nil then
			return NOOP
		end
		const initVal = if isSig then rawNode[1] else untrack(fn)
		if claims[instance] ~= owned or owned[key] ~= pendingToken then
			return NOOP
		end
		writeOneSafe(instance, property, attribute, initVal, false)
		const afterOwned = claims[instance]
		if afterOwned == nil or afterOwned[key] ~= pendingToken then
			return NOOP
		end
		const e = bindRawPropSub(rawNode, getInstRef(instance), property, attribute)
		if e == nil then
			clearClaim(instance, key, pendingToken)
			return NOOP
		end
		return commitClaim(afterOwned, instance, key, function()
			disposeFast(e)
		end)
	end
	bindGeneration += 1
	const attribute, pendingToken = isAttribute == true, bindGeneration
	const key = claimKey(property, attribute)
	const owned = reserveClaim(instance, key, pendingToken, skipRelease)
	if owned == nil then
		return NOOP
	end
	const instRef = getInstRef(instance)
	local hasVal, lastVal: any, committed, released = false, nil, false, false
	local effRef: any = nil
	const function runProp()
		const target = instRef[1]
		if released then
			return
		elseif target == nil then
			released, lastVal = true, nil
			const e = effRef
			effRef = nil
			disposeRaw(e)
			return
		end
		const nextVal = fn(lastVal)
		if released or (not committed and (claims[target] ~= owned or owned[key] ~= pendingToken)) then
			return
		end
		if hasVal and gi.sameValue(nextVal, lastVal) then
			return
		end
		lastVal = nextVal
		writeOneSafe(target, property, attribute, nextVal, hasVal)
		hasVal = true
	end
	const ok, effInner: any = syncEffect(runProp)
	effRef = effInner
	const afterOwned = claims[instance]
	if not ok or effInner == nil then
		released, lastVal, effRef = true, nil, nil
		clearClaim(instance, key, pendingToken)
		if not ok then
			error(effInner, 0)
		end
		return NOOP
	elseif afterOwned == nil or afterOwned[key] ~= pendingToken then
		released, lastVal, effRef = true, nil, nil
		disposeRaw(effInner)
		return NOOP
	end
	committed = true
	return commitClaim(afterOwned, instance, key, function()
		released, lastVal, effRef = true, nil, nil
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

--- @ignore
type BindApi = setmetatable<
	{
		--[[
		Reactively binds a [`Reactive`](https://flux.kohl.gg/guide/concepts/components#_2-reading-node-or-value-props-with-flux-read)
		or [`Model`](https://flux.kohl.gg/guide/roblox/creation#flux-model-two-way-binding-in-one-key) source to an
		[`Instance`](https://create.roblox.com/docs/reference/engine/classes/Instance) attribute and returns an unbind
		function. Automatically cleans up with the active [scope](https://flux.kohl.gg/guide/concepts/scopes) or when
		`instance` is destroyed.

		[Open Documentation](https://flux.kohl.gg/guide/roblox/hydration#direct-bindings-flux-bind)
		]]
		read attr: (instance: Instance, name: string, source: unknown) -> () -> (),
	},
	{
		read __call: <I, K>(
			self: unknown,
			instance: I & Instance,
			property: (K | Type.PropKeys<I> | "Name") & Type.PropertyArgument<K, Type.PropKeys<I>>,
			source: Type.PropValue<Type.PropertyType<I, K>>
		) -> () -> (),
	}
>

const bindImpl = (function(): (inst: Instance, prop: string, source: any, isAttr: boolean) -> () -> ()
	@native
	const function releaseInList(list: { any }, inst: Instance, prop: string, isAttr: boolean)
		const tag = if isAttr then ATTR_BIND_TAG else PROP_BIND_TAG
		const fnTag = if isAttr then FN_ATTR_BIND_TAG else FN_PROP_BIND_TAG
		const fn1Tag = if isAttr then FN1_ATTR_BIND_TAG else FN1_PROP_BIND_TAG
		for i = 3, #list do
			const item = list[i]
			if type(item) == "table" and item[2] == INF then
				const t = item[1]
				if t == tag then
					if item[5] == prop then
						const ref = item[8]
						if
							ref == inst
							or (isAttr and type(ref) == "table" and getmetatable(ref) == WEAK_V and ref[1] == inst)
						then
							list[i] = false
							disposeFast(item)
						end
					end
				elseif t == fn1Tag then
					if item[10] == prop then
						const ref = item[9]
						if ref == inst or (type(ref) == "table" and getmetatable(ref) == WEAK_V and ref[1] == inst) then
							list[i] = false
							disposeRaw(item)
						end
					end
				elseif t == fnTag then
					if item.prop == prop then
						const ref = item.ref
						if ref == inst or (type(ref) == "table" and getmetatable(ref) == WEAK_V and ref[1] == inst) then
							list[i] = false
							disposeRaw(item)
						end
					end
				elseif not isAttr and (t == WEAK_PROP_BIND_TAG or (t == nil and item.origTag == tag)) then
					if item[5] == prop then
						const ref = item[8]
						if (if type(ref) == "table" and getmetatable(ref) == WEAK_V then ref[1] else ref) == inst then
							list[i] = false
							disposeFast(item)
						end
					end
				end
			end
		end
	end
	const function findOwnedCleanSlow(owner: any, inst: Instance): { any }?
		local found: { any }? = instClean[inst]
		if found == nil and recentCleanLookup ~= nil then
			found = recentCleanLookup(inst)
		end
		if found == nil then
			local cur: Instance? = inst.Parent
			while cur ~= nil do
				found = instClean[cur]
				if found ~= nil then
					break
				end
				if recentCleanLookup ~= nil then
					found = recentCleanLookup(cur)
					if found ~= nil then
						break
					end
				end
				cur = cur.Parent
			end
		end
		if found ~= nil and isOwnedClean(owner, found) then
			return found
		end
		return nil
	end
	const function wrapStandaloneCleanup(inst: Instance, owner: any, unbind: () -> ()): () -> ()
		if owner ~= nil then
			cleanup(unbind)
			return unbind
		end
		local stopped = false
		local conn: RBXScriptConnection? = nil
		const function stop()
			if not stopped then
				stopped = true
				conn = dropConn(conn)
				unbind()
			end
		end
		conn = inst.Destroying:Once(stop)
		return stop
	end
	@native
	const function bindImpl(inst: Instance, prop: string, source: any, isAttr: boolean): () -> ()
		if not isInstance(inst) then
			error(`{if isAttr then "Flux.bind.attr" else "Flux.bind"} expects an Instance, got {compatTypeof(inst)}`, 3)
		elseif type(prop) ~= "string" then
			error(
				`{if isAttr then "Flux.bind.attr" else "Flux.bind"} expects {if isAttr
					then "a non-empty attribute"
					else "a property"} name string, got {compatTypeof(prop)}`,
				3
			)
		elseif isAttr and prop == "" then
			error("Flux.bind.attr expects a non-empty attribute name", 3)
		end
		if not isAttr and prop == "LayoutOrder" then
			orderState[inst], autoOrderFloor[inst] = false, nil
		end
		const owner = rawOwner()
		local clean: { any }? = nil
		if owner ~= nil then
			if activeCleanState[1] == owner then
				const acInst = activeCleanState[2]
				if inst == acInst or inst.Parent == acInst then
					clean = activeCleanState[3]
				end
			end
			if clean == nil then
				clean = findOwnedCleanSlow(owner, inst)
			end
		end
		if clean ~= nil then
			if anyClaims and claims[inst] ~= nil then
				release(inst, prop, isAttr)
			elseif #clean > 2 then
				releaseInList(clean, inst, prop, isAttr)
			end
		else
			release(inst, prop, isAttr)
		end
		const st = type(source)
		if st == "function" then
			const rawNode, isSig = resolveGetter(source)
			if rawNode ~= nil then
				if clean ~= nil then
					const initVal = if isSig then rawNode[1] else untrack(source)
					if isAttr then
						setAttribute(inst, prop, initVal)
					else
						(inst :: any)[prop] = initVal
					end
					const e = bindRawPropSub(rawNode, inst, prop, isAttr)
					if e == nil then
						return NOOP
					end
					clean[#clean + 1] = e
					return function()
						disposeFast(e)
					end
				end
				return wrapStandaloneCleanup(inst, owner, Bind.toFn(source, inst, prop, isAttr, true))
			end
			if clean ~= nil then
				const ok, effInner = bindFnNew(source, inst, prop, isAttr, true)
				if not ok then
					error(effInner, 0)
				elseif effInner == nil then
					return NOOP
				end
				clean[#clean + 1] = effInner
				return function()
					disposeRaw(effInner)
				end
			end
			return wrapStandaloneCleanup(inst, owner, Bind.toFn(source, inst, prop, isAttr, true))
		elseif Bind.isModel(source) then
			const node = (source :: any)[2]
			const customSet = (source :: any)[3]
			const unbind, claimed = Bind.to(node, inst, prop, isAttr, true)
			if not claimed then
				return NOOP
			end
			const _, disc = isolate(Bind.from, node, inst, prop, isAttr, false, customSet)
			Bind.attach(inst, prop, isAttr, disc)
			const function stopBoth()
				disc()
				unbind()
			end
			if clean ~= nil then
				clean[#clean + 1] = stopBoth
				return stopBoth
			end
			return wrapStandaloneCleanup(inst, owner, stopBoth)
		elseif isNode(source) then
			if clean ~= nil then
				if Bind.toNew(source, inst, prop, isAttr, clean, true) then
					const e = clean[#clean]
					if isFastBind(e) then
						return function()
							disposeFast(e)
						end
					end
					return NOOP
				end
				const unbind = clean[#clean]
				return if type(unbind) == "function" then unbind else NOOP
			end
			return wrapStandaloneCleanup(inst, owner, Bind.to(source, inst, prop, isAttr, true))
		else
			if isAttr then
				setAttribute(inst, prop, source)
			else
				(inst :: any)[prop] = source
			end
			return NOOP
		end
	end
	return bindImpl
end)()
const bindApi: BindApi = (
	table.freeze(setmetatable(
		{
			--[[
	Reactively binds a reactive node, `Flux.createSignal` / `Flux.createMemo` getter, derived function, `Flux.model`, or
	static value directly to an [`Instance`](https://create.roblox.com/docs/reference/engine/classes/Instance) attribute,
	returning an unbind function. Automatically attaches to the owning [scope](https://flux.kohl.gg/guide/concepts/scopes)
	(or template clone) and cleans up on `Destroying` when called outside a scope.

	[Open Documentation](https://flux.kohl.gg/guide/roblox/hydration#direct-bindings-flux-bind)
	]]
			attr = function(instance: Instance, name: string, source: unknown): () -> ()
				return bindImpl(instance, name, source, true)
			end,
		},
		table.freeze({
			__call = function(_: any, instance: Instance, property: string, source: any): () -> ()
				return bindImpl(instance, property, source, false)
			end,
		})
	)) :: any
) :: BindApi
--[[
Reactively binds a reactive node, `Flux.createSignal` / `Flux.createMemo` getter, derived function, `Flux.model`, or
static value directly to an [`Instance`](https://create.roblox.com/docs/reference/engine/classes/Instance) property with
zero props-table allocation, returning an unbind function. Use `Flux.bind.attr(instance, name, source)` for attributes.
Automatically attaches to the owning [scope](https://flux.kohl.gg/guide/concepts/scopes) (or template clone) and cleans
up on `Destroying` when called outside a scope.

[Open Documentation](https://flux.kohl.gg/guide/roblox/hydration#direct-bindings-flux-bind)
]]
Bind.bind = bindApi
--[[
Creates a portal that mounts `children` into `target` (an
[`Instance`](https://create.roblox.com/docs/reference/engine/classes/Instance), reactive node/getter, or `nil`) without
transferring ownership of `target`. A bare function passed as `children` is wrapped as a reactive `Flux.computed(fn)`
child factory (unlike `Flux.new` and `Flux.edit` tables where bare functions are imperative `fn(instance)` actions).
Mounted children are unparented when the owning scope tears down, the target changes, or the portal host is destroyed.

[Open Documentation](https://flux.kohl.gg/guide/roblox/creation#portals-flux-portal)
]]
function Bind.portal(target: Graph.Reactive<Instance?>, children: PortalChild?): Portal
	if target ~= nil and not isInstance(target) and not gi.isDynamic(target) then
		error(`Flux.portal expects an Instance, reactive target, or nil, got {compatTypeof(target)}`, 2)
	end
	return table.freeze({ PORTAL_SYMBOL, target, children, bindContext(callWithContext) :: any }) :: any
end
const function clearPortalMounted(state: { [string]: any })
	state.targetConn = dropConn(state.targetConn)
	table.clear(state.preStops)
	for _, s in state.subCleanups do
		s()
	end
	table.clear(state.subCleanups)
	const target = state.currentTarget
	state.currentTarget = nil
	if target ~= nil then
		const mounted = state.mountedInstances
		for i = #mounted, 1, -1 do
			const inst = mounted[i]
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
		const disc, stopEff = Bind.children(item, target)
		state.subCleanups[#state.subCleanups + 1] = disc
		state.preStops[#state.preStops + 1] = stopEff
	elseif type(item) == "function" then
		const cn = Graph.computed(item)
		const ok, res: any, stopEff: any = pcall(Bind.children, cn, target)
		if not ok then
			cn:Destroy()
			error(res, 0)
		end
		state.preStops[#state.preStops + 1] = stopEff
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
function mountPortal(portal: any): (() -> (), (beforeClear: () -> ()) -> ())
	const targetSpec, runInCtx: ((fn: (...any) -> ...any, ...any) -> ...any)? = portal[2], portal[4]
	const state: { [string]: any } =
		{ content = portal[3], mountedInstances = {}, subCleanups = {}, preStops = {}, stopped = false }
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
	const function stopBefore(beforeClear: () -> ())
		if not state.stopped then
			state.stopped, eff = true, dropNode(eff)
			state.targetConn = dropConn(state.targetConn)
			for _, pre in state.preStops do
				pre()
			end
			table.clear(state.preStops)
			const ok, err: any = pcall(beforeClear)
			isolate(clearPortalMounted, state)
			if not ok then
				error(err, 0)
			end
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
	return stop, stopBefore
end
--- @ignore
Bind.mountPortal = mountPortal

return table.freeze(Bind)
