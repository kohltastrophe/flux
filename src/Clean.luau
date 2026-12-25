--!strict
--!optimize 2
--[[
Polymorphic resource teardown (`clean`, `isCleanable`, `register`, `kindOf`) shared by `Graph` cleanup scopes and
`Flux.dispose`. Handles sparse numeric arrays (`{ nil, fn }`) while leaving plain non-numeric record tables untouched.

[Open Documentation](https://flux.kohl.gg/guide/concepts/scopes)
]]

const Compat = require("./Compat")
const IS_ROBLOX, compatTypeof = Compat.isRoblox, Compat.typeof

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
	| { read Destroy: (self: never) -> () }
	| { read destroy: (self: never) -> () }
	| { read Disconnect: (self: never) -> () }
	| { read disconnect: (self: never) -> () }
	| { read [number]: Cleanable? }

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
const function findTeardown(obj: any, isTable: boolean): ((obj: any) -> ())?
	const mt = getmetatable(obj)
	if mt == nil then
		return if isTable then teardownOf(obj) else nil
	elseif type(mt) == "table" then
		const idx = rawget(mt, "__index")
		if idx == nil then
			return if isTable then teardownOf(obj) else nil
		elseif type(idx) == "table" and getmetatable(idx) == nil then
			return teardownOf(obj)
		end
	end
	const ok, method = pcall(teardownOf, obj)
	if ok then
		return method
	end
	for _, k in TEARDOWN_KEYS do
		const rawFn = if isTable then rawget(obj, k) else nil
		if type(rawFn) == "function" then
			return rawFn
		end
		const okK, fn = pcall(indexKey, obj, k)
		if okK and type(fn) == "function" then
			return fn
		end
	end
	return nil
end
-- True when `obj` has index `[1]` or any sparse numeric key (INV-36), while still rejecting pure non-numeric dicts (B008).
const function hasNumericItem(obj: any): boolean
	if rawget(obj, 1) ~= nil then
		return true
	elseif getmetatable(obj) ~= nil then
		const ok, first = pcall(indexKey, obj, 1)
		if ok and first ~= nil then
			return true
		end
	end
	for k in next, obj do
		if type(k) == "number" then
			return true
		end
	end
	return false
end
const function protect(fn: (...any) -> ...any, ...: any)
	const ok, err = xpcall(fn, Compat.traceback, ...)
	if not ok then
		Compat.warn(`[Flux] cleanup error:\n{err}`)
	end
end
-- Destroys `inst` unless the engine is already doing so. Its cleanups run from `Destroying`, where they can dispose the
-- scope that owns it, and a second `Destroy` there throws because `Parent` is locked.
const function destroyInstance(inst: Instance)
	const ok, err: any = (xpcall :: (...any) -> (boolean, any))(rawDestroy, Compat.traceback, inst)
	if not ok and not (IS_ROBLOX and type(err) == "string" and string.find(err, "is locked", 1, true) ~= nil) then
		Compat.warn(`[Flux] cleanup error:\n{err}`)
	end
end
local clean: (obj: any) -> ()
const function iterClean(obj: any)
	for k, item in obj do
		if type(k) == "number" then
			clean(item)
		end
	end
end
const function cleanArray(obj: any)
	if not cleanSeen[obj] then
		cleanSeen[obj] = true
		if getmetatable(obj) == nil then
			iterClean(obj)
			cleanSeen[obj] = nil
		else
			const ok, err = pcall(iterClean, obj)
			cleanSeen[obj] = nil
			if not ok then
				error(err, 0)
			end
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
		destroyInstance(obj)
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
		return findTeardown(obj, true) ~= nil or hasNumericItem(obj) or (mt == nil and next(obj) == nil)
	elseif kind == "userdata" then
		return findTeardown(obj, false) ~= nil
	end
	return kind == "function" or kind == "Instance" or kind == "RBXScriptConnection" or kind == "thread"
end

return table.freeze({
	--- @ignore
	kindOf = kindOf,
	--- @ignore
	register = function(obj: { [any]: any }, teardown: ((obj: any) -> ())?)
		registry[obj] = teardown
	end,
	--- @ignore
	isCleanable = isCleanable,
	--- @ignore
	clean = clean,
	--- @ignore
	destroyInstance = destroyInstance,
})
