--!strict
--!optimize 2
--[[
Polymorphic resource teardown (`clean`, `isCleanable`, `register`, `kindOf`) shared by `Graph` cleanup scopes and
`Flux.dispose`. Handles sparse numeric arrays (`{ nil, fn }`) while leaving plain non-numeric record tables untouched.

[Open Documentation](https://flux.kohl.gg/guide/concepts/scopes)
]]

const Compat = require("./Compat")
const IS_ROBLOX, compatTypeof = Compat.isRoblox, Compat.typeof

--- @within Flux
--- @private
export type CleanableAtom =
	(() -> ())
	| ((oldValue: any) -> ())
	| ((oldValue: any, destroyed: boolean) -> ())
	| thread
	| Instance
	| RBXScriptConnection
	| { read Destroy: (self: any) -> () }
	| { read destroy: (self: any) -> () }
	| { read Disconnect: (self: any) -> () }
	| { read disconnect: (self: any) -> () }

--[[
Value that `Flux.cleanup` or `Flux.dispose` can tear down: a callback, thread, `Instance`, `RBXScriptConnection`,
`:Destroy()`/`:Disconnect()` object, or dense/sparse numeric array of cleanables. Plain non-numeric record tables are
left untouched.

[Open Documentation](https://flux.kohl.gg/guide/concepts/effects#cleanup-with-flux-cleanup)
]]
export type Cleanable =
	(() -> ())
	| ((oldValue: any) -> ())
	| ((oldValue: any, destroyed: boolean) -> ())
	| thread
	| Instance
	| RBXScriptConnection
	| { read Destroy: (self: any) -> () }
	| { read destroy: (self: any) -> () }
	| { read Disconnect: (self: any) -> () }
	| { read disconnect: (self: any) -> () }
	| { read [number]: Cleanable }

--- @within Flux
--- @private
export type function CheckCleanable(t: type, allowNil: type): type
	const okNil = allowNil:is("singleton") and allowNil:value() == true
	const seen: { [type]: boolean } = {}
	const function isClean(x: type, nilOk: boolean, depth: number): boolean
		if seen[x] or depth > 12 then
			return true
		end
		if x:is("any") or x:is("never") or x:is("function") or x:is("thread") or x:is("negation") then
			return true
		elseif x:is("nil") then
			return nilOk
		elseif x:is("extern") then
			local cur: type? = x
			while cur and cur:is("extern") do
				for k in cur:properties() do
					const n = k:value()
					if n == "Destroy" or n == "Disconnect" then
						return true
					end
				end
				cur = cur:readparent()
			end
			return false
		elseif x:is("union") then
			seen[x] = true
			for _, p in x:components() do
				if not isClean(p, nilOk, depth + 1) then
					return false
				end
			end
			return true
		elseif x:is("intersection") then
			seen[x] = true
			for _, p in x:components() do
				if isClean(p, nilOk, depth + 1) then
					return true
				end
			end
			return false
		elseif x:is("table") then
			seen[x] = true
			for _, k in { "Destroy", "destroy", "Disconnect", "disconnect" } do
				const m = x:readproperty(types.singleton(k))
				if m and m:is("function") then
					return true
				end
			end
			for _ in x:properties() do
				return false
			end
			const idx = x:indexer()
			if idx then
				return idx.index:is("number") and isClean(idx.readresult, true, depth + 1)
			end
			return true
		end
		return false
	end
	if isClean(t, okNil, 0) then
		return types.unknown
	end
	return if okNil then types.optional(CleanableAtom) else CleanableAtom
end

@native
const function kindOf(value: any): string
	const kind = typeof(value)
	return if kind == "table" and not IS_ROBLOX then compatTypeof(value) else kind
end

const rawDestroy: (Instance) -> () = if IS_ROBLOX
	then (game :: { Destroy: (Instance) -> () }).Destroy
	else function(i: Instance)
		i:Destroy()
	end
const function indexKey(obj: any, key: any): any
	return obj[key]
end

const registry: { [any]: (obj: any) -> () } = setmetatable({}, { __mode = "k" })
const TEARDOWN_KEYS = { "Destroy", "destroy", "Disconnect", "disconnect" }
const cleanSeen: { [any]: boolean } = {}

const function teardownOf(obj: any): ((obj: any) -> ())?
	for _, k in TEARDOWN_KEYS do
		const fn = obj[k]
		if type(fn) == "function" then
			return fn
		end
	end
	return nil
end
const function findTeardown(obj: any, isTable: boolean): (((obj: any) -> ())?, boolean)
	if getmetatable(obj) == nil then
		return if isTable then teardownOf(obj) else nil, true
	end
	const ok, method = pcall(teardownOf, obj)
	if ok then
		return method, true
	end
	for _, k in TEARDOWN_KEYS do
		const rawFn = if isTable then rawget(obj, k) else nil
		if type(rawFn) == "function" then
			return rawFn, true
		end
		const okK, fn = pcall(indexKey, obj, k)
		if okK and type(fn) == "function" then
			return fn, true
		end
	end
	return nil, false
end
-- True when `obj` has index `[1]` or any sparse numeric key (INV-36), while still rejecting pure non-numeric dicts (B008).
const function hasNumericItem(obj: any): (boolean, boolean)
	if rawget(obj, 1) ~= nil then
		return true, true
	end
	local ok, first: any = true, nil
	if getmetatable(obj) ~= nil then
		ok, first = pcall(indexKey, obj, 1)
		if ok and first ~= nil then
			return true, true
		end
	end
	for k in next, obj do
		if type(k) == "number" then
			return true, ok
		end
	end
	return false, ok
end
const function protect(fn: (...any) -> ...any, ...: any)
	const ok, err = xpcall(fn, Compat.traceback, ...)
	if not ok then
		Compat.warn(`[Flux] cleanup error:\n{err}`)
	end
end
local clean: (obj: any) -> ()
const function cleanArray(obj: any)
	if not cleanSeen[obj] then
		cleanSeen[obj] = true
		const ok, err = pcall(function()
			for k, item in obj do
				if type(k) == "number" then
					clean(item)
				end
			end
		end)
		cleanSeen[obj] = nil
		if not ok then
			error(err, 0)
		end
	end
end
const function disposeTable(obj: any)
	const m = findTeardown(obj, true)
	if m ~= nil then
		m(obj)
	elseif hasNumericItem(obj) then
		cleanArray(obj)
	end
end
const function disconnectConn(conn: RBXScriptConnection)
	if conn.Connected then
		conn:Disconnect()
	end
end
function clean(obj: any)
	const kind = kindOf(obj)
	if kind == "function" then
		protect(obj :: () -> ())
	elseif kind == "table" then
		const mt = getmetatable(obj)
		const reg = registry[obj] or (if mt ~= nil then registry[mt] else nil)
		if reg ~= nil then
			protect(reg, obj)
		elseif mt == nil and teardownOf(obj) == nil then
			if hasNumericItem(obj) then
				cleanArray(obj)
			end
		else
			protect(disposeTable, obj)
		end
	elseif kind == "Instance" then
		const ok, err: any = (xpcall :: (...any) -> (boolean, any))(rawDestroy, Compat.traceback, obj)
		if not ok and not (IS_ROBLOX and type(err) == "string" and string.find(err, "is locked", 1, true) ~= nil) then
			Compat.warn(`[Flux] cleanup error:\n{err}`)
		end
	elseif kind == "RBXScriptConnection" then
		protect(disconnectConn, obj)
	elseif kind == "userdata" then
		const method = findTeardown(obj, false)
		if method ~= nil then
			protect(method, obj)
		end
	elseif kind == "thread" and coroutine.status(obj :: thread) == "suspended" then
		protect(Compat.task.cancel, obj :: thread)
	end
end
const function isCleanable(obj: any): boolean
	const kind = kindOf(obj)
	if kind == "table" then
		const mt = getmetatable(obj)
		if registry[obj] ~= nil or (mt ~= nil and registry[mt] ~= nil) then
			return true
		end
		const method, okM = findTeardown(obj, true)
		if method ~= nil then
			return true
		end
		const hasNum, okI = hasNumericItem(obj)
		return hasNum or (mt == nil and okM and okI and next(obj) == nil)
	elseif kind == "userdata" then
		return findTeardown(obj, false) ~= nil
	end
	return kind == "function" or kind == "Instance" or kind == "RBXScriptConnection" or kind == "thread"
end

return table.freeze({
	--- @ignore
	_internal = table.freeze({
		kindOf = kindOf,
		register = function(obj: { [any]: any }, teardown: ((obj: any) -> ())?)
			registry[obj] = teardown
		end,
		isCleanable = isCleanable,
		clean = clean,
	}),
})
