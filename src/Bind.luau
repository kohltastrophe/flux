--!strict
--!optimize 2
--[[
Instance property, attribute, tag, child, event, and two-way `model` bindings (`property`, `collection`,
`fromSignal`, `on`, `listen`, `model`, `isModel`, `modelNode`, `portal`).

[Open Documentation](https://flux.kohl.gg/guide/roblox/creation)
]]

const Clean, Compat, Graph = require("./Clean"), require("./Compat"), require("./Graph")
const Type = require("./Type")
const compatTask, IS_ROBLOX, compatTypeof, warn, gi =
	Compat.task, Compat.isRoblox, Compat.typeof, Compat.warn, Graph._internal
const bindContext, cleanup, dispose, effect, getOwner, signal, raw, read, untrack, isNode =
	Graph.bindContext,
	Graph.cleanup,
	Clean.clean,
	Graph.effect,
	Graph.getOwner,
	Graph.signal,
	Graph.raw,
	Graph.read,
	Graph.untrack,
	Graph.isNode
const get, nodePeek, isolate, suspend, restore, kindOf, new =
	gi.Node.get, gi.Node.peek, gi.isolate, gi.suspend, gi.restore, gi.kindOf, gi.new
const isSignal, isComputed, isStale, signalGet, computedGet, syncEffect, disposeRaw, offDestroy, onInternalDestroyLast, offInternalDestroy, versionOf, wrapReadOnlySignal =
	gi.isSignal,
	gi.isComputed,
	gi.isStale,
	gi.signalGet,
	gi.computedGet,
	gi.syncEffect,
	gi.disposeRaw,
	gi.offDestroy,
	gi.onInternalDestroyLast,
	gi.offInternalDestroy,
	gi.versionOf,
	gi.wrapReadOnlySignal
const bindRawPropSub, bindSignalProp, resolveGetter, isRawSignalSetter, wrapSignal, hasNodeHooks, hooksFlag, takeFastBinds, flatArrays, selfRemoved =
	gi.bindRawPropSub,
	gi.bindSignalProp,
	gi.resolveGetter,
	gi.isRawSignalSetter,
	gi.wrapSignal,
	gi.hasNodeHooks,
	gi.hooksFlag,
	gi.takeFastBinds,
	gi.flatArrays,
	gi.selfRemoved
const PROP_BIND_TAG, FN_BIND_TAG = -1, -2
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
	fn: ((value: any, previous: any) -> ())?,
	last: any,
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
type Claim = (() -> ()) | { (() -> ()) | Graph.Node<any> } | number
const WEAK_V: any, BIND_DATA_KEY: any = gi.weakV, table.freeze({})
const function nodeVersion(node: any): number
	return versionOf(rawget(node, 1))
end
const function wk(mode: string?): any
	return setmetatable({}, { __mode = mode or "k" })
end
const bindDataFallback: { [Graph.Node<any>]: BindData }, claims: { [Instance]: { [string]: Claim } } = wk(), wk()
const instRefs: { [Instance]: { Instance? } }, instClean: { [Instance]: { any } } = wk(), wk()
const orderState: { [Instance]: number | boolean }, autoOrderFloor: { [Instance]: number }, staticOrder: { [Instance]: number } =
	wk(), wk(), wk()
const parentSlots: { [Instance]: ParentSlotList }, childSlotParent: { [Instance]: Instance }, watchedParents: { [Instance]: boolean } =
	wk(), wk("kv"), wk()
const layoutParents: { [Instance]: boolean }, parentBindCount: { [Instance]: number }, noOrderBinds: { [Instance]: { ChildrenState } } =
	wk(), wk(), wk()
-- The list that placed a child last, kept only under parents with several. A list that drops a child leaves it in place
-- when another one took it over in the same flush.
const childOwner: { [Instance]: ChildrenState } = wk("kv")
const hasFrozenBind, hasAutoFloor = { v = false }, { v = false }
local bindGeneration, writeIdx = 0, 0
local mountPortal: (portal: any) -> (() -> (), (beforeClear: () -> ()) -> ())
local enableLayoutParent: (parent: Instance) -> ()

const function isLayoutObject(inst: any): boolean
	const fn: any = inst.IsA
	return type(fn) == "function" and (fn :: (any, string) -> boolean)(inst, "UILayout") == true
end
const function markLayoutParent(parent: Instance)
	layoutParents[parent] = true
end
const function parentHasLayout(parent: Instance): boolean
	if layoutParents[parent] then
		return true
	end
	const find: any = (parent :: any).FindFirstChildWhichIsA
	if type(find) == "function" and (find :: (any, string) -> Instance?)(parent, "UILayout") ~= nil then
		if noOrderBinds[parent] ~= nil then
			enableLayoutParent(parent)
		else
			layoutParents[parent] = true
		end
		return true
	end
	return false
end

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
const function warnWrite(isAttr: boolean, prop: string, inst: Instance, err: any)
	warn(`[Flux] failed to set {if isAttr then "attribute" else "property"} "{prop}" of {inst:GetFullName()}: {err}`)
end
const function resolveInst(ref: any): any
	return if type(ref) == "table" and getmetatable(ref) == WEAK_V then ref[1] else ref
end
gi.setBindErrorHook(function(e: any, err: any)
	if e[1] == FN_BIND_TAG then
		const compact = e.fn == nil
		const inst = resolveInst(if compact then e[8] else e.ref)
		if inst ~= nil then
			warnWrite(e.attr == true, if compact then e[9] else e.prop, inst, err)
		end
		return
	end
	const inst = resolveInst(e[7])
	if inst ~= nil then
		warnWrite(e[9] == true, e[8], inst, err)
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
	const previous = e.last
	e.skipVer, e.last = nil, value
	if fn ~= nil and (sv == nil or ver ~= sv) then
		compatTask.spawn(fn, value, previous)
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
const function releaseFastBindInList(list: { any }, inst: Instance, prop: string, isAttr: boolean)
	for i = 3, #list do
		const item = list[i]
		if type(item) == "table" and rawget(item, 2) == INF then
			const t = item[1]
			if t == PROP_BIND_TAG or (t == nil and item.origTag == PROP_BIND_TAG) then
				if item[8] == prop and (item[9] == true) == isAttr and resolveInst(item[7]) == inst then
					list[i] = false
					disposeFast(item)
				end
			elseif t == FN_BIND_TAG then
				const compact = item.fn == nil
				if
					(if compact then item[9] else item.prop) == prop
					and (item.attr == true) == isAttr
					and resolveInst(if compact then item[8] else item.ref) == inst
				then
					list[i] = false
					disposeRaw(item)
				end
			end
		end
	end
end
-- `inst`'s own binding list, or its nearest ancestor's, because a template keeps its children's bindings in the root's
-- list. An unrelated ancestor can own it, so callers still match on `inst`.
const function findBindList(inst: Instance): { any } | false
	local cur: Instance? = inst
	while cur ~= nil do
		const list = instClean[cur]
		if list ~= nil then
			return list
		end
		cur = cur.Parent
	end
	return false
end
const function undoClaim(claim: any)
	if type(claim) == "function" then
		(claim :: () -> ())()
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
const function release(inst: Instance, prop: string, isAttr: boolean, list: { any } | false)
	if list then
		releaseFastBindInList(list, inst, prop, isAttr)
	end
	const owned, key = claims[inst], claimKey(prop, isAttr)
	const claim = owned and owned[key]
	if owned == nil or claim == nil then
		return
	end
	owned[key] = nil
	claims[inst] = if next(owned) == nil then nil else owned
	undoClaim(claim)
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
			watchedParents[p], staticOrder[p], orderState[p], autoOrderFloor[p], layoutParents[p], parentBindCount[p], noOrderBinds[p] =
				nil, nil, nil, nil, nil, nil, nil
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
		local conn: RBXScriptConnection? = nil
		conn = cr:Connect(function(child: Instance?)
			if child ~= nil and selfRemoved[child] == parent then
				selfRemoved[child] = nil
				const slots = sl.slots
				if #slots == 1 then
					const bs = slots[1].bind
					if bs ~= nil and bs.allPinned then
						return
					end
				end
			end
			sl.dirty = true
			if conn ~= nil then
				conn:Disconnect()
				conn = nil
			end
			sl.remConn = nil
		end)
		sl.remConn = if not sl.dirty and conn ~= nil then weakConn(conn) else nil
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
	skipBind: ChildrenState?,
	verifiedBind: ChildrenState?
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
			elseif sl.dirty and bs ~= verifiedBind then
				-- This clears `dirty` for every list here, so one that lost a child has to check its own next time.
				for _, ch in bs.list do
					if ch.Parent ~= parent then
						bs.allPinned = false
						break
					end
				end
			end
			slots[w], w, order = slot, w + 1, eff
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
const function refreshParentSlots(parent: Instance, verifiedBind: ChildrenState?)
	const sl = parentSlots[parent]
	if sl ~= nil then
		compactOrderSlots(parent, sl, 1, (staticOrder[parent] or 0) + 1, nil, nil, verifiedBind)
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
const function addNoOrderBind(parent: Instance, ch: ChildrenState)
	watchParent(parent)
	local list = noOrderBinds[parent]
	if list == nil then
		list = { ch }
		noOrderBinds[parent] = list
	elseif table.find(list, ch) == nil then
		list[#list + 1] = ch
	end
end
const function removeNoOrderBind(parent: Instance?, ch: ChildrenState)
	const list = if parent ~= nil then noOrderBinds[parent] else nil
	if list ~= nil then
		const idx = table.find(list, ch)
		if idx ~= nil then
			table.remove(list, idx)
			if #list == 0 then
				noOrderBinds[parent :: Instance] = nil
			end
		end
	end
end
const function placeChildOrder(parent: Instance, child: Instance, isNew: boolean?)
	if isLayoutObject(child) then
		if isNew then
			layoutParents[parent] = true
		else
			enableLayoutParent(parent)
		end
		return
	end
	const floor = if hasAutoFloor.v then autoOrderFloor[child] else nil
	if floor == nil and parentSlots[parent] == nil and not parentHasLayout(parent) then
		return
	end
	const st = orderState[child]
	if st == nil and not child:IsA("GuiObject") then
		return
	end
	const sl = parentSlots[parent]
	if sl == nil then
		if not isNew then
			watchParent(parent)
		end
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
	watchParent(parent)
	const _, nextOrder =
		applySingleOrder(child, nextSlotOrder(parent, sl, childSlotParent[child] ~= parent, child, nil), floor)
	sl.tail, childSlotParent[child], sl.slots[#sl.slots + 1] = nextOrder, parent, { child = child, offset = floor }
end
const function promoteBindSlot(parent: Instance, bs: ChildrenState)
	bs.noOrder = nil
	bs.allPinned = false
	const order = attachChildrenSlot(parent, bs, nil)
	bs.order = order
	local cur = order
	local allPinned = true
	for _, item in bs.list do
		if item.Parent == parent then
			if orderState[item] ~= false then
				allPinned = false
				cur = applyLayoutOrder(item, cur)
			end
		end
	end
	bs.allPinned = allPinned
	const sl = parentSlots[parent]
	if sl ~= nil then
		sl.tail = cur
	end
end
enableLayoutParent = function(parent: Instance)
	if layoutParents[parent] then
		return
	end
	layoutParents[parent] = true
	const pending = noOrderBinds[parent]
	noOrderBinds[parent] = nil
	local ownerOf: { [Instance]: ChildrenState }? = nil
	local promoted: { [ChildrenState]: boolean }? = nil
	if pending ~= nil then
		const map: { [Instance]: ChildrenState } = {}
		for _, bs in pending do
			if childParent(bs) == parent then
				for _, ch in bs.list do
					if ch.Parent == parent then
						map[ch] = bs
					end
				end
			end
		end
		ownerOf, promoted = map, {}
	end
	const getCh: any = (parent :: any).GetChildren
	if type(getCh) == "function" then
		for _, ch in (getCh :: (any) -> { Instance })(parent) do
			if isLayoutObject(ch) then
				continue
			end
			const bs = if ownerOf ~= nil then ownerOf[ch] else nil
			if bs ~= nil then
				if not (promoted :: { [ChildrenState]: boolean })[bs] then
					(promoted :: { [ChildrenState]: boolean })[bs] = true
					promoteBindSlot(parent, bs)
				end
			else
				placeChildOrder(parent, ch, false)
			end
		end
	end
	if pending ~= nil then
		const prom = promoted :: { [ChildrenState]: boolean }
		for _, bs in pending do
			if not prom[bs] and childParent(bs) == parent and bs.noOrder then
				prom[bs] = true
				promoteBindSlot(parent, bs)
			end
		end
	end
end
const function placeNewChildrenOrder(
	parent: Instance,
	props: { [any]: any },
	childKeys: { number }?,
	count: number,
	floorOnly: boolean?
)
	local base = 0
	const checkFloor = hasAutoFloor.v
	for i = 1, count do
		const child: Instance = props[if childKeys ~= nil then childKeys[i] else i] :: any
		const floor = if checkFloor then autoOrderFloor[child] else nil
		if floorOnly and floor == nil then
			continue
		end
		const st = orderState[child]
		if st == false or (st == nil and not child:IsA("GuiObject")) then
			continue
		end
		const nextO = base + 1
		if floor == nil then
			const gui = child :: GuiObject
			const cur = gui.LayoutOrder
			if cur == 0 or cur == st then
				if cur ~= nextO then
					gui.LayoutOrder = nextO
				end
				orderState[child] = nextO
				base = nextO
			end
		else
			const eff, after = applySingleOrder(child, nextO, floor)
			if after > eff then
				base = eff
			end
		end
	end
	if base ~= 0 then
		staticOrder[parent] = base
	end
end
const function updateChildrenSlot(parent: Instance?, bindState: ChildrenState, endOrder: number?, verified: boolean?)
	const sl = if parent ~= nil then parentSlots[parent] else nil
	if sl == nil then
		return
	elseif endOrder ~= nil and sl.dirty then
		refreshParentSlots(parent :: Instance, if verified then bindState else nil)
		return
	end
	const slots, n = sl.slots, #sl.slots
	if endOrder ~= nil and n > 0 and slots[n].bind == bindState then
		sl.tail = endOrder
		return
	end
	for i = n, 1, -1 do
		if slots[i].bind == bindState then
			if endOrder == nil then
				table.remove(slots, i)
				if i < n or n == 1 then
					refreshParentSlots(parent :: Instance)
				elseif not sl.dirty then
					sl.tail = bindState.order
				end
			else
				compactOrderSlots(parent :: Instance, sl, i + 1, endOrder, nil, nil)
			end
			return
		end
	end
end

const function collectChildren(value: any, into: { Instance }, portals: { any }, seen: { [any]: true }?): { Instance }
	if isInstance(value) then
		into[#into + 1] = value
	elseif isNode(value) then
		collectChildren(get(value), into, portals, seen)
	elseif isPortal(value) then
		portals[#portals + 1] = value
	elseif type(value) == "table" and not (seen ~= nil and seen[value]) then
		local nextSeen, n, pN = seen, #into, #portals
		for _, child in value do
			if kindOf(child) == "Instance" then
				n += 1
				into[n] = child
			elseif type(child) == "table" and rawget(child, 1) == PORTAL_SYMBOL then
				pN += 1
				portals[pN] = child
			else
				nextSeen = nextSeen or {}
				(nextSeen :: { [any]: true })[value] = true
				collectChildren(child, into, portals, nextSeen)
				n, pN = #into, #portals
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
	local hasNew = false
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
				mounted[i], hasNew = { spec = spec, stop = NOOP }, true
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
	if hasNew then
		for i = first, count do
			const m = mounted[i]
			if m.stop == NOOP then
				m.stop = isolate(mountPortal, m.spec)
			end
		end
	end
end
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
	state: { number }?,
	noOrder: boolean?
): (boolean, number)
	if noOrder then
		if oldN == 0 then
			for i = startIdx, endIdx do
				const child = childList[i]
				list[i] = child
				if state ~= nil then
					state[1], state[2], state[3] = i, layoutOrder, 0
				end
				if selfRemoved[child] ~= nil then
					selfRemoved[child] = nil
				end
				child.Parent = parent
				if not layoutParents[parent] and isLayoutObject(child) then
					enableLayoutParent(parent)
				end
			end
			return false, layoutOrder
		end
		for i = startIdx, endIdx do
			const child = childList[i]
			if skipUnchanged and i <= oldN and list[i] == child then
				continue
			end
			if i > prefix and list[i] ~= child then
				list[i] = child
			end
			if child.Parent ~= parent then
				if state ~= nil then
					state[1], state[2], state[3] = i, layoutOrder, 0
				end
				if selfRemoved[child] ~= nil then
					selfRemoved[child] = nil
				end
				child.Parent = parent
				if not layoutParents[parent] and isLayoutObject(child) then
					enableLayoutParent(parent)
				end
			end
		end
		return false, layoutOrder
	end
	local allPinned = true
	if oldN == 0 then
		for i = startIdx, endIdx do
			const child = childList[i]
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
			list[i] = child
			if state ~= nil then
				state[1], state[2], state[3] = i, layoutOrder, if allPinned then 1 else 0
			end
			if selfRemoved[child] ~= nil then
				selfRemoved[child] = nil
			end
			child.Parent = parent
			if not layoutParents[parent] and isLayoutObject(child) then
				enableLayoutParent(parent)
			end
		end
		return allPinned, layoutOrder
	end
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
		if child.Parent ~= parent then
			if state ~= nil then
				state[1], state[2], state[3] = i, layoutOrder, if allPinned then 1 else 0
			end
			if selfRemoved[child] ~= nil then
				selfRemoved[child] = nil
			end
			child.Parent = parent
			if not layoutParents[parent] and isLayoutObject(child) then
				enableLayoutParent(parent)
			end
		end
	end
	return allPinned, layoutOrder
end
const function dropChild(child: Instance, data: ChildrenState)
	const owner = childOwner[child]
	if owner == nil or owner == data or childParent(owner) ~= child.Parent or table.find(owner.list, child) == nil then
		const p = child.Parent
		if p ~= nil then
			const sl = parentSlots[p]
			if sl ~= nil and not sl.dirty and sl.remConn ~= nil and #sl.slots == 1 then
				const bs = sl.slots[1].bind
				if bs == data and data.allPinned then
					selfRemoved[child] = p
				end
			end
		end
		setParent(child, nil)
	end
end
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
	if data.noOrder and parentHasLayout(parent) then
		removeNoOrderBind(parent, data)
		data.noOrder = nil
		data.allPinned = false
		data.order = attachChildrenSlot(parent, data, nil)
	end
	const noOrder = data.noOrder == true
	local layoutOrder, prefix, removedCount = data.order or 1, 0, 0
	local oldMidEnd, newMidEnd = oldN, newN
	local skipUnchanged = oldN > 0 and data.allPinned == true
	const validPrev = flatMeta ~= nil and flatMeta.prevId ~= nil and data.lastFlatId == flatMeta.prevId
	data.lastFlatId = nil
	const siblings = parentSlots[parent]
	-- A child left the parent, and it can be one this list keeps.
	skipUnchanged = skipUnchanged and not noOrder and siblings ~= nil and not siblings.dirty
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
		if
			validPrev
			and skipUnchanged
			and (
				(flatMeta.pureReorder and oldN == newN)
				or (flatMeta.allRemovedGone and flatMeta.noAdded and newN <= oldN)
			)
		then
			const sl = parentSlots[parent]
			if noOrder or (sl ~= nil and not sl.dirty) then
				if oldN == newN then
					if prefix < newMidEnd then
						table.move(childList, prefix + 1, newMidEnd, prefix + 1, list)
					end
				else
					if prefix < newN then
						table.move(childList, prefix + 1, newN, prefix + 1, list)
					end
					for i = newN + 1, oldN do
						list[i] = nil
					end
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
				bind.scratchPortals = portalList
				updateChildrenSlot(parent, data, layoutOrder)
				return
			end
		end
		if prefix < oldMidEnd and not (validPrev and flatMeta.allRemovedGone) then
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
					dropChild(oldC, data)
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
	-- An error while attaching leaves a partial list, so the next commit has to check every child.
	data.allPinned = false
	local allPinned = true
	local verifiedAll = false
	if skipUnchanged and oldN == newN and removedCount == 0 and prefix == oldMidEnd then
		-- Identical list with all pinned children: nothing to update.
	else
		if skipUnchanged and oldN ~= newN and newMidEnd < newN then
			table.move(childList, newMidEnd + 1, newN, newMidEnd + 1, list)
		end
		-- A list can name one child twice, and taking out one of them unparents the other too. Mapped lists can't.
		skipUnchanged = skipUnchanged and (removedCount == 0 or validPrev)
		const startIdx = if skipUnchanged then prefix + 1 else 1
		const endIdx = if skipUnchanged then newMidEnd else newN
		if (siblings ~= nil and #siblings.slots > 1) or (parentBindCount[parent] or 0) > 1 then
			for i = prefix + 1, endIdx do
				childOwner[childList[i]] = data
			end
		end
		if startIdx <= endIdx then
			verifiedAll = startIdx == 1 and endIdx == newN
			local targetList = list
			if oldN == 0 and newN > 4 then
				targetList = table.create(newN) :: { Instance }
				data.list = targetList
			end
			if IS_ROBLOX then
				const state: { number } = bind.scratchAttach or { startIdx, layoutOrder, 1 }
				bind.scratchAttach = nil
				state[1], state[2], state[3] = startIdx, layoutOrder, 1
				const ok, r1: any, r2: any = pcall(
					attachRange,
					targetList,
					childList,
					parent,
					oldN,
					prefix,
					startIdx,
					endIdx,
					skipUnchanged,
					layoutOrder,
					state,
					noOrder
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
						if skipUnchanged and i <= oldN and targetList[i] == child then
							continue
						end
						if not noOrder and orderState[child] ~= false then
							allPinned = false
							layoutOrder = applyLayoutOrder(child, layoutOrder)
						end
						if i > prefix then
							targetList[i] = child
						end
						if child.Parent ~= parent then
							if selfRemoved[child] ~= nil then
								selfRemoved[child] = nil
							end
							setParent(child, parent)
							if not layoutParents[parent] and isLayoutObject(child) then
								enableLayoutParent(parent)
							end
						end
					end
				end
				bind.scratchAttach = state
			else
				allPinned, layoutOrder = attachRange(
					targetList,
					childList,
					parent,
					oldN,
					prefix,
					startIdx,
					endIdx,
					skipUnchanged,
					layoutOrder,
					nil,
					noOrder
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
	bind.scratchPortals = portalList
	if noOrder and not data.noOrder then
		refreshParentSlots(parent, data)
	else
		updateChildrenSlot(parent, data, layoutOrder, verifiedAll)
	end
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
	data.eff, data.flushed = dropNode(data.eff), false
	if getBindData(node) == data and data.children == nil then
		const fn = data.destroyCleanup
		setBindData(node, nil)
		data.destroyCleanup = nil
		if fn ~= nil then
			offInternalDestroy(node, fn)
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
	if ch.counted and boundParent ~= nil then
		const cnt = (parentBindCount[boundParent] or 1) - 1
		parentBindCount[boundParent] = if cnt > 0 then cnt else nil
		ch.counted = nil
	end
	removeNoOrderBind(boundParent, ch)
	updateChildrenSlot(boundParent, ch, nil)
	syncPortals(ch, EMPTY_PORTALS, 0)
	if boundParent ~= nil then
		const inner = rawget(node :: any, 1)
		if not (ch.lastFlatId ~= nil and inner ~= nil and inner.rowsDestroyed) then
			const list = ch.list
			for i = #list, 1, -1 do
				const child = list[i]
				if child and child.Parent == boundParent then
					dropChild(child, ch)
				end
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
	const existing = getBindData(node)
	if existing ~= nil then
		return existing
	end
	const promotedList = takeFastBinds(node)
	-- Lists the fields a listener needs, so adding them later doesn't make the table grow.
	const data: BindData = { flushed = false, eff = nil, fn = nil, destroyCleanup = nil }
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
	onInternalDestroyLast(node, onNodeDestroy)
	if promotedList ~= nil then
		const binds: { BindEntry } = {}
		const ver = nodeVersion(node)
		for _, promotedFast in promotedList do
			const ref = promotedFast[7]
			const inst = if type(ref) == "table" and getmetatable(ref) == WEAK_V then ref[1] else ref
			const origTag = promotedFast[1]
			const prop, attr, wasDirty = promotedFast[8], promotedFast[9] == true, promotedFast[3] == 0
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
			hasAutoFloor.v = true
			orderState[inst], autoOrderFloor[inst] = order, order
		else
			orderState[inst], autoOrderFloor[inst] = if order == 0 then false else nil, nil
		end
	end,
	--- @ignore
	placeChildOrder = placeChildOrder,
	--- @ignore
	placeNewChildrenOrder = placeNewChildrenOrder,
	--- @ignore
	applyLayoutOrder = applyLayoutOrder,
	--- @ignore
	isLayoutObject = isLayoutObject,
	--- @ignore
	markLayoutParent = markLayoutParent,
	--- @ignore
	enableLayoutParent = enableLayoutParent,
	--- @ignore
	autoOrderFloor = autoOrderFloor,
	--- @ignore
	hasAutoFloor = hasAutoFloor,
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
	findBindList = findBindList,
	--- @ignore
	isPortal = isPortal,
	--- @ignore
	disposeFast = disposeFast,
	--- @ignore
	isFastBind = isFastBind,
	--- @ignore
	instClean = instClean,
	--- @ignore
	orderState = orderState,
	--- @ignore
	hasFrozenBind = hasFrozenBind,
	--- @ignore
	MODEL_SYMBOL = MODEL_SYMBOL,
	--- @ignore
	BIND_DATA_KEY = BIND_DATA_KEY,
	--- @ignore
	getInstRef = getInstRef,
}

-- Takes the result of `Type.OnInput` once. Writing the type function out twice would run it twice per call.
--- @ignore
type OnFn<I, R> = (input: I, prevInput: I?, prevResult: R?) -> ...R
-- Optional when `defer` may be true, because the first run then returns the previous result.
--- @ignore
type function OnResult(result: type, defer: type): type
	const runsAtOnce = defer:is("nil") or (defer:is("singleton") and defer:value() == false)
	return if runsAtOnce then result else types.optional(result)
end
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

```luau
const name = Flux.signal("")
Flux.new "TextBox" { Text = Flux.model(name) }
```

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
			const wrapped = wrapSignal(rawNode)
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
			updateChildrenSlot(parentRef[1], cur, nil)
		end
	end
	const ch: ChildrenState = data.children or { list = {} }
	local prevParent: Instance? = nil
	if data.children ~= nil then
		ch.cleanupConnection, ch.eff = dropWeakConn(ch.cleanupConnection), dropNode(ch.eff)
		prevParent = childParent(ch)
		if prevParent ~= nil and prevParent ~= parent then
			if ch.counted then
				const cnt = (parentBindCount[prevParent] or 1) - 1
				parentBindCount[prevParent] = if cnt > 0 then cnt else nil
				ch.counted = nil
			end
			removeNoOrderBind(prevParent, ch)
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
	if not ch.counted then
		parentBindCount[parent] = (parentBindCount[parent] or 0) + 1
		ch.counted = true
	end
	const useOrder = layoutOrder ~= nil or parentHasLayout(parent)
	if prevParent == parent then
		if useOrder then
			removeNoOrderBind(parent, ch)
		else
			updateChildrenSlot(parent, ch, nil)
		end
	end
	const order = if useOrder then attachChildrenSlot(parent, ch, layoutOrder) else nil
	ch.noOrder = if useOrder then nil else true
	if not useOrder then
		addNoOrderBind(parent, ch)
	end
	ch.cleanupConnection, ch.order, ch.parentRef, ch.token =
		weakConn(parent.Destroying:Once(disconnectBind)), order, parentRef, token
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
Calls `fn(value, previous)` on each flush after `source` (a node or getter function) changes, and returns a function
that disconnects it. Skips the current value, like
[`RBXScriptSignal:Connect`](https://create.roblox.com/docs/reference/engine/datatypes/RBXScriptSignal#Connect), and
disconnects when the owning scope is destroyed. Each call runs on its own thread via
[`task.spawn`](https://create.roblox.com/docs/reference/engine/libraries/task#spawn), so `fn` can yield.

```luau
const disconnect = Flux.listen(volume, function(level, previous)
	print(`Volume: {previous} -> {level}`)
end)
```

[Open Documentation](https://flux.kohl.gg/guide/concepts/effects#listening-for-changes)
]]
function Bind.listen<S>(source: S, fn: (value: Graph.Unwrap<S>, previous: Graph.Unwrap<S>) -> ()): () -> ()
	if type(fn) ~= "function" then
		error(`Flux.listen expects a function, got {compatTypeof(fn)}`, 2)
	elseif type(source) == "function" then
		const derived: any = Graph.computed(source :: any)
		const stop = Bind.listen(derived, fn :: any)
		return function()
			stop()
			derived:Destroy()
		end
	elseif not isNode(source) then
		error(`Flux.listen expects a reactive node or getter function, got {compatTypeof(source)}`, 2)
	end
	const node: any = source
	const data = ensureBindData(node)
	const eff = data.eff or startBindEffect(node, data)
	data.eff = eff
	-- Lists every field, so the table never grows.
	const entry: ListenerEntry = {
		fn = if hooksFlag.hasContexts then (bindContext :: any)(fn) else fn :: any,
		last = nil,
		skipVer = nil,
		prev = nil,
		next = nil,
	}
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
	entry.last = raw(node)
	const fnData: ListenerList = data.fn or { head = nil, tail = nil, count = 0 }
	data.fn = fnData
	appendListener(fnData, entry)
	const function disconnect()
		if entry.fn ~= nil then
			entry.fn, entry.skipVer, entry.last = nil, nil, nil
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
			const ok, c = isolate(pcall, readProp, obj, k)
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

```luau
const lastInput = Flux.fromSignal(UserInputService.LastInputTypeChanged, UserInputService:GetLastInputType())
```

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
	property: (K | Type.PropKeys<I> | "Name") & Type.CheckProperty<I, K>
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
		const live = collection
		destroyed, collection = true, nil
		tryMethod(live, "Destroy")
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
	local attached = false
	if okCol and created ~= nil then
		collection = created
		attached = pcall(function()
			created.OnAdded = onAdd
			created.OnRemoved = onRem
		end)
		if attached and not destroyed then
			const seeded, seedErr = tryMethod(created, "ForEach", addItem)
			if not seeded and seedErr ~= nil then
				warn(`[Flux] collection ForEach error:\n{seedErr}`)
			end
			if #items > 0 then
				publish()
			end
		else
			collection = nil
			tryMethod(created, "Destroy")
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
	obj: A & (Instance | RBXScriptSignal<...any> | { read Connect: unknown } | { read connect: unknown }),
	second: B & (Type.CallKey<A> | "Name")
) -> Graph.Node<Type.CallValue<A, B>>)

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
untracked. An effect always passes `nil` as `prevResult`. Pass `defer = true` to skip the initial run and fire only when
`deps` change. Pass a single reactive node/getter or a numeric array `{ a, b }`.

```luau
Flux.effect(Flux.on(volume, function(level, previous)
	print(level, previous)
end, true)) -- true skips the first run
```

[Open Documentation](https://flux.kohl.gg/guide/concepts/tracking#flux-on)
]]
Bind.on =
	on :: (<D, R>(deps: D & Type.CheckOnDeps<D>, fn: OnFn<Type.OnInput<D>, R>) -> (prevResult: R?) -> R) & (<D, R, F>(
		deps: D & Type.CheckOnDeps<D>,
		fn: OnFn<Type.OnInput<D>, R>,
		defer: F & (true | false | nil)
	) -> (prevResult: R?) -> OnResult<R, F>)

const function reserveClaim(inst: Instance, key: string, pending: number, skipRelease: boolean?): { [string]: Claim }?
	if not skipRelease then
		const isAttr = string.byte(key, 1) == 36
		const list = findBindList(inst)
		if list then
			releaseFastBindInList(list, inst, if isAttr then string.sub(key, 2) else key, isAttr)
		end
	end
	const owned: { [string]: Claim } = claims[inst] or {}
	const prev: any = owned[key]
	claims[inst], owned[key] = owned, pending
	if not skipRelease and prev ~= nil then
		const ok, err = pcall(undoClaim, prev)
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
	const computed = isComputed(node)
	return (computed or isSignal(node))
		and not table.isfrozen(node :: any)
		and not hasNodeHooks(node)
		and not (computed and hooksFlag.hasHooks)
		and rawget(node :: any, BIND_DATA_KEY) == nil
end

const function bindFastClaimed(
	node: Graph.Node<any>?,
	rawNode: any,
	instance: Instance,
	property: string,
	attribute: boolean,
	skipRelease: boolean?,
	isSig: boolean,
	sigVal: any,
	fn: any
): (boolean, () -> (), boolean)
	bindGeneration += 1
	const pendingToken = bindGeneration
	const key = claimKey(property, attribute)
	const owned = reserveClaim(instance, key, pendingToken, skipRelease)
	if owned == nil then
		return true, NOOP, false
	end
	const initVal = if node ~= nil then raw(node) elseif isSig then sigVal else untrack(fn)
	const ver0 = versionOf(rawNode)
	if claims[instance] ~= owned or owned[key] ~= pendingToken then
		return true, NOOP, false
	end
	writeOneSafe(instance, property, attribute, initVal, false)
	const afterOwned = claims[instance]
	if afterOwned == nil or afterOwned[key] ~= pendingToken then
		return true, NOOP, false
	end
	if node == nil or canFastBind(node) then
		const e = bindRawPropSub(rawNode, getInstRef(instance), property, attribute)
		if e == nil then
			clearClaim(instance, key, pendingToken)
			return true, NOOP, true
		end
		if versionOf(rawNode) ~= ver0 then
			writeOneSafe(instance, property, attribute, if node ~= nil then raw(node) else untrack(fn), true)
		end
		return true, commitClaim(afterOwned, instance, key, function()
			disposeFast(e)
		end), true
	end
	clearClaim(instance, key, pendingToken)
	return false, NOOP, false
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
	if isSignal(node) and not table.isfrozen(node :: any) then
		if rawget(node :: any, BIND_DATA_KEY) == nil then
			const e, handled =
				bindSignalProp(node, instance, if scoped then instance else getInstRef(instance), property, attribute)
			if handled then
				if e ~= nil then
					clean[#clean + 1] = e
				end
				return true
			end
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
			const e = bindRawPropSub(
				rawget(node :: any, 1),
				if scoped then instance else getInstRef(instance),
				property,
				attribute
			)
			if e ~= nil then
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
		const done, unbind, claimed =
			bindFastClaimed(node, rawget(node :: any, 1), instance, property, attribute, skipRelease, false, nil, nil)
		if done then
			return unbind, claimed
		end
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
function Bind.toFn(
	fn: (prev: any) -> any,
	instance: Instance,
	property: string,
	isAttribute: boolean?,
	skipRelease: boolean?
): () -> ()
	const rawNode, isSig, sigVal = resolveGetter(fn)
	if rawNode ~= nil then
		const _, unbind =
			bindFastClaimed(nil, rawNode, instance, property, isAttribute == true, skipRelease, isSig, sigVal, fn)
		return unbind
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
		if hasVal then
			writeOneSafe(target, property, attribute, nextVal, true)
		end
		hasVal = true
	end
	const ok, effInner: any = syncEffect(runProp)
	effRef = effInner
	local okWrite, err = ok, effInner
	if hasVal then
		-- The first write waits until the effect listens to its sources, since a listener can change one right away.
		okWrite, err = (pcall :: any)(writeOneSafe, instance, property, attribute, lastVal, false)
	end
	const afterOwned = claims[instance]
	if not okWrite or effInner == nil then
		released, lastVal, effRef = true, nil, nil
		clearClaim(instance, key, pendingToken)
		if ok and effInner ~= nil then
			disposeRaw(effInner)
		end
		if not okWrite then
			error(err, 0)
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
const function mountPortalItem(state: { [string]: any }, target: Instance, item: any, seen: { [any]: boolean? }?)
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
		const visited: { [any]: boolean? } = seen or {}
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
