--!strict
--[[
Type-level machinery for property tables and component props (`Props`, `Listeners`, `Child`, `Children`, `Portal`,
`PortalChild`, `Selection`, `Directive`, `Model`, `PropValue`).

[Open Documentation](https://flux.kohl.gg/guide/concepts/components#strict-types)
]]

const Graph = require("./Graph")
const Instances = require("@self/Instances")

-- Every file that uses one of these type functions pays to convert the aliases below again on each editor keystroke, so
-- they must stay strings. An alias of `Instance` alone costs several times more than everything else here.
--- @ignore
type NonWritable = Instances.NonWritable
--- @ignore
type Unreadable = Instances.Unreadable
--- @ignore
type NonProperty = Instances.NonProperty
--- @ignore
type Callbacks = Instances.Callbacks
--- @ignore
type ScopedMembers = Instances.ScopedMembers
--- @ignore
type ClassScopes = Instances.ClassScopes

--- @within Flux
--- @private
export type Map<T> = { [T]: any }

--[[
Handle returned by `Flux.portal(target, children)` that mounts UI into `target` and unmounts it on owning-scope cleanup
or portal removal.

[Open Documentation](https://flux.kohl.gg/guide/roblox/creation#portals-flux-portal)
]]
export type Portal = setmetatable<{ read __fluxPortal: true }, {}>

--[[
Result type returned by `Flux.Find` selectors when placed as children inside `Flux.new` or `Flux.edit`.

[Open Documentation](https://flux.kohl.gg/guide/roblox/hydration#instance-selectors-flux-find)
]]
export type Selection = setmetatable<{ read __fluxSelection: true }, {}>

--- @ignore
type function singletonString(t: type): string?
	const v = if t:is("singleton") then t:value() else nil
	return if type(v) == "string" then v else nil
end
--- @ignore
type function hasComponent(t: type, pred: (type) -> boolean): boolean
	if t:is("union") then
		for _, part in flattenUnion(t) do
			if hasComponent(part, pred) then
				return true
			end
		end
		return false
	elseif t:is("intersection") then
		for _, part in t:components() do
			if hasComponent(part, pred) then
				return true
			end
		end
		return false
	end
	return pred(t)
end
-- The names listed under `key` in one of the lists from `Instances`.
--- @ignore
type function listedNames(list: type, key: string): { string }
	const text = list:value() :: string
	const _, finish = string.find(text, `\n{key}=`, 1, true)
	return if finish then string.split(string.match(text, "^[^\n]*", finish + 1) :: string, ",") else {}
end
--- @ignore
type function classPotential(x: type): type?
	if x:is("nil") or x:is("never") then
		return types.never
	elseif x:is("union") then
		const parts: { type } = {}
		local anyExtern = false
		for _, p in flattenUnion(x) do
			const sub = classPotential(p)
			if sub ~= nil then
				anyExtern = true
				if not sub:is("never") and not table.find(parts, sub) then
					table.insert(parts, sub)
				end
			end
		end
		return if anyExtern then combineList(parts, false) else nil
	elseif x:is("intersection") then
		for _, p in x:components() do
			const sub = classPotential(p)
			if sub ~= nil then
				return sub
			end
		end
		return nil
	elseif x:is("extern") then
		if tostring(x) == "Instance" then
			return types.string
		end
		const parts: { type } = {}
		for _, name in listedNames(ClassScopes, tostring(x)) do
			table.insert(parts, types.singleton(name))
		end
		return combineList(parts, false)
	end
	return nil
end
--- @ignore
type function classDirectiveToken(t: type): type
	const tok = types.newtable()
	tok:setreadproperty(types.singleton("__fluxDirective"), types.singleton(true))
	tok:setreadproperty(types.singleton("__fluxClass"), classPotential(t) or types.string)
	return tok
end
--- @ignore
type function directiveToken(t: type): type
	const tok = types.newtable()
	tok:setreadproperty(types.singleton("__fluxDirective"), types.singleton(true))
	if t:is("never") then
		tok:setreadproperty(types.singleton("__fluxClass"), types.never)
		return tok
	end
	const pot = classPotential(t)
	if pot ~= nil then
		tok:setreadproperty(types.singleton("__fluxClass"), pot)
		return tok
	end
	if t:is("table") then
		const negs: { type } = {}
		const seen: { [string]: boolean } = {}
		for k in t:properties() do
			const name = singletonString(k)
			if name == nil then
				continue
			end
			for _, class in listedNames(ScopedMembers, name) do
				if not seen[class] then
					seen[class] = true
					table.insert(negs, types.negationof(types.singleton(class)))
				end
			end
		end
		tok:setreadproperty(
			types.singleton("__fluxClass"),
			if #negs == 0 then types.string else combineList(negs, true)
		)
		return tok
	end
	tok:setreadproperty(types.singleton("__fluxClass"), types.string)
	return tok
end

--[[
Directive descriptor returned by `Flux.attr`, `Flux.tag`, `Flux.changed`, `Flux.ref`, or `Flux.clean` for placement in
a `Flux.new` or `Flux.edit` table. Parameterized contravariantly by host type `T` (`Flux.Directive` defaults to
`Instance`, matching any host; `Flux.Directive<Frame>` checks compatibility against `Frame`).

[Open Documentation](https://flux.kohl.gg/guide/roblox/creation#directives)
]]
export type Directive<T = Instance> = (host: T, __fluxDirective: directiveToken<T>) -> ()

--[[
Two-way binding descriptor returned by `Flux.model(signal)` for writable properties, `Flux.attr` attributes, and
`Flux.tag` entries. Pass it to a property table entry or directive; unwrap it with `Flux.modelNode`.

[Open Documentation](https://flux.kohl.gg/guide/roblox/creation#flux-model-two-way-binding-in-one-key)
]]
export type Model<T> = setmetatable<{ read __fluxModel: T, read __fluxProp: T, read __fluxWrite: (T) -> () }, {}>

--- @ignore
export type PropSource<T> = setmetatable<{ read __fluxProp: T, read __fluxWrite: ((T) -> ())? }, {}>

--[[
Value accepted by a writable instance property in `Flux.new` / `Flux.edit` tables: either a `Reactive<T>` value or a
two-way `Model<T>` binding.

[Open Documentation](https://flux.kohl.gg/guide/roblox/creation#flux-model-two-way-binding-in-one-key)
]]
export type PropValue<T> = T | (() -> T) | PropSource<T>

--- @within Flux
--- @private
export type function ModelValue(t: type): type
	const modelKey, propKey = types.singleton("__fluxModel"), types.singleton("__fluxProp")
	const function extract(arm: type): type?
		return if arm:is("table") then arm:readproperty(modelKey) or arm:readproperty(propKey) else nil
	end
	const direct = extract(t)
	if direct then
		return direct
	elseif t:is("union") then
		const parts: { type } = {}
		for _, arm in flattenUnion(t) do
			const m = extract(arm)
			if m and not table.find(parts, m) then
				table.insert(parts, m)
			end
		end
		if #parts > 0 then
			return unionOrSingle(parts, types.unknown)
		end
	end
	return types.unknown
end

--[[
Component schema marker returned by `Flux.prop(default)` that makes the key optional in `Flux.Props` and non-nil in
`Flux.split`.

[Open Documentation](https://flux.kohl.gg/guide/concepts/components#splitting-props-with-flux-split)

@within Flux
@private
]]
export type DefaultProp<T> = { read __fluxDefault: T }

--[[
Anything a property table accepts at a numeric index: a child Instance, a node yielding children, a portal, a
directive (`Flux.attr`, `Flux.tag`, `Flux.changed`, `Flux.ref`, `Flux.clean`), a `Flux.Find` selection, an init action
run with the instance, or a nested child array flattened into its parent.

[Open Documentation](https://flux.kohl.gg/guide/roblox/creation#creating-hierarchies-children)
]]
export type Child =
	Instance
	| Graph.Node<unknown>
	| Portal
	| Directive<never>
	| Selection
	| ((instance: Instance) -> ())
	| { read [number]: Child? }

--[[
Array of `Child` entries accepted in component props or instance construction tables.

[Open Documentation](https://flux.kohl.gg/guide/concepts/components#accepting-children)
]]
export type Children = { read [number]: Child? }

--[[
Value accepted as `children` by `Flux.portal`: an `Instance`, reactive node, nested `Portal`, reactive getter `() -> unknown`,
or nested array of portal children. Excludes `Directive`, `Selection`, and `(Instance) -> ()` actions, which only apply to
`Flux.new` and `Flux.edit` tables.

[Open Documentation](https://flux.kohl.gg/guide/roblox/creation#portals-flux-portal)
]]
export type PortalChild = Instance | Graph.Node<unknown> | Portal | (() -> unknown) | { read [number]: PortalChild? }

--- @ignore
type function isAbsent(g: type): boolean
	return g:is("nil") or g:is("never") or g:is("unknown")
end
--- @ignore
type function propOf(p: any): type?
	return p.read or p.write
end
--- @ignore
type function canBeNil(src: type): boolean
	return src:is("nil") or (src:is("union") and select(2, splitUnion(src)))
end
--- @ignore
type function unionOrSingle(parts: { type }, empty: type): type
	return if #parts == 0 then empty elseif #parts == 1 then parts[1] else types.unionof(table.unpack(parts))
end

--- @ignore
type function readProp(t: type, key: type, name: string): type?
	if t:is("table") then
		return t:readproperty(key)
	elseif t:is("extern") then
		for k, prop in t:properties() do
			if k:value() == name then
				return prop.read
			end
		end
	end
	return nil
end
--- @ignore
type function isFunctionType(t: type): boolean
	if t:is("function") then
		return true
	elseif t:is("intersection") then
		for _, part in t:components() do
			if not isFunctionType(part) then
				return false
			end
		end
		return true
	end
	return false
end
--- @ignore
type function fnReturn(fn: type): type
	const h = fn:returns().head
	return if h and h[1] then h[1] else types.singleton(nil)
end
--- @ignore
type function nodeValue(t: type): type?
	const g = if t:is("table") then t:readproperty(types.singleton("get")) else nil
	return if g and g:is("function") and t:readproperty(types.singleton("peek")) then fnReturn(g) else nil
end
--- @ignore
type function combineList(list: { type }, intersect: boolean): type
	const unique: { type } = {}
	const function add(t: type)
		if not intersect and t:is("never") then
			return
		elseif not intersect and t:is("union") then
			for _, part in t:components() do
				add(part)
			end
		elseif not table.find(unique, t) then
			table.insert(unique, t)
		end
	end
	for _, t in list do
		add(t)
	end
	if #unique <= 1 then
		return unique[1] or types.never
	end
	return if intersect then types.intersectionof(table.unpack(unique)) else types.unionof(table.unpack(unique))
end
--- @ignore
type function flattenUnion(src: type): { type }
	const out: { type } = {}
	const function collect(t: type)
		if t:is("union") then
			for _, part in t:components() do
				collect(part)
			end
		elseif not t:is("never") and not table.find(out, t) then
			table.insert(out, t)
		end
	end
	collect(src)
	return out
end
--- @ignore
type function splitUnion(src: type): ({ type }, boolean)
	const nonNil: { type } = {}
	local hasNil = false
	for _, part in flattenUnion(src) do
		if part:is("nil") then
			hasNil = true
		else
			table.insert(nonNil, part)
		end
	end
	return nonNil, hasNil
end
--- @ignore
type function unwrapDefault(src: type): type?
	const defaultKey = types.singleton("__fluxDefault")
	if src:is("table") then
		return src:readproperty(defaultKey)
	elseif src:is("union") then
		const parts: { type } = {}
		local found, hasNil = false, false
		for _, part in flattenUnion(src) do
			if part:is("nil") then
				hasNil = true
			else
				const inner = if part:is("table") then part:readproperty(defaultKey) else nil
				found = found or inner ~= nil
				table.insert(parts, inner or part)
			end
		end
		if found and #parts > 0 then
			if hasNil then
				table.insert(parts, types.singleton(nil))
			end
			return unionOrSingle(parts, types.never)
		end
	end
	return nil
end
--- @ignore
type function flattenTable(source: type, keepIndexer: boolean): (type?, boolean, boolean)
	if source:is("nil") then
		return nil, true, false
	elseif source:is("union") then
		const nonNil, hasNil = splitUnion(source)
		if #nonNil == 1 then
			const inner, innerNil, complex = flattenTable(nonNil[1], keepIndexer)
			return inner, hasNil or innerNil, complex
		end
		return nil, hasNil, #nonNil > 1
	elseif not source:is("intersection") then
		return if source:is("table") then source else nil, false, false
	end
	const merged = types.newtable()
	local hasTable = false
	const function collect(ps: type)
		if ps:is("intersection") then
			for _, part in ps:components() do
				collect(part)
			end
		elseif ps:is("union") then
			const inner, _, complex = flattenTable(ps, keepIndexer)
			if inner and not complex then
				collect(inner)
			end
		elseif ps:is("table") then
			hasTable = true
			for key, prop in ps:properties() do
				const v = propOf(prop)
				if v then
					merged:setproperty(key, v)
				end
			end
			const idx = if keepIndexer then ps:indexer() else nil
			if idx then
				merged:setindexer(idx.index, idx.readresult)
			end
		end
	end
	collect(source)
	return if hasTable then merged else nil, false, false
end
--- @ignore
type function isSchemaType(src: type): boolean
	if src:is("intersection") or src:is("union") then
		for _, part in src:components() do
			if not part:is("nil") and not isSchemaType(part) then
				return false
			end
		end
		return true
	end
	return src:is("table") and src:indexer() == nil
end
--- @ignore
type function applyDefaultType(propType: type, def: type, wasOpt: boolean): type
	const nonNil = NonNil(propType)
	return if nonNil:is("never")
		then def
		elseif canBeNil(def) then (if wasOpt then types.optional(nonNil) else propType)
		else nonNil
end
-- Shared table-type merger for Merge (MODE_MERGE), MergeOwn (MODE_OWN), MergeTables (MODE_TABLES), and Properties (MODE_PROPS).
--- @ignore
type function setMergedProp(t: type, key: type, val: type, isOpt: boolean, mode: number)
	const MODE_MERGE, MODE_OWN, MODE_PROPS = 0, 1, 3
	if mode == MODE_OWN then
		t:setreadproperty(key, val)
	elseif mode == MODE_MERGE or mode == MODE_PROPS then
		const def = unwrapDefault(val)
		const propType = if def or isOpt then types.optional(def or val) else val
		if mode == MODE_PROPS then
			t:setreadproperty(key, propType)
		else
			t:setproperty(key, propType)
		end
	else
		const prev = t:readproperty(key)
		t:setreadproperty(
			key,
			if prev == nil
				then (if isOpt then types.optional(val) else val)
				elseif not isOpt and not canBeNil(val) then val
				else combineList({ prev, NonNil(val) }, false)
		)
	end
end
--- @ignore
type function mergeUnionBranches(target: type, nonNil: { type }, bOpt: boolean, mode: number)
	const MODE_TABLES = 2
	const branches: { type }, keyByName: { [any]: type } = {}, {}
	for _, part in nonNil do
		const b = types.newtable()
		mergeIntoTarget(b, part, false, mode)
		table.insert(branches, b)
		for key in b:properties() do
			const name = key:value()
			if name ~= nil and keyByName[name] == nil then
				keyByName[name] = key
			end
		end
	end
	for _, key in keyByName do
		const parts: { type } = {}
		local allOk = true
		for _, b in branches do
			const v = b:readproperty(key)
			if v == nil then
				allOk = false
			else
				allOk = allOk and not (mode == MODE_TABLES and canBeNil(v))
				table.insert(parts, if mode == MODE_TABLES then NonNil(v) else v)
			end
		end
		if #parts > 0 then
			setMergedProp(target, key, combineList(parts, false), bOpt or not allOk, mode)
		end
	end
	local ik: type?, iv: type?, allIdx = nil, nil, true
	for _, b in branches do
		const idx = b:indexer()
		if idx == nil then
			allIdx = false
		elseif mode == MODE_TABLES then
			ik = if ik then combineList({ ik, idx.index }, false) else idx.index
			iv = if iv then combineList({ iv, idx.readresult }, false) else idx.readresult
		else
			target:setindexer(idx.index, idx.readresult)
		end
	end
	if mode == MODE_TABLES and ik ~= nil and iv ~= nil then
		target:setindexer(ik, if bOpt or not allIdx then types.optional(iv) else iv)
	end
end
--- @ignore
type function mergeIntoTarget(target: type, source: type, opt: boolean, mode: number)
	const MODE_OWN, MODE_TABLES = 1, 2
	if source:is("intersection") then
		for _, part in source:components() do
			mergeIntoTarget(target, part, opt, mode)
		end
	elseif source:is("union") then
		const nonNil, hasNil = splitUnion(source)
		if mode == MODE_OWN then
			for _, part in nonNil do
				mergeIntoTarget(target, part, false, MODE_OWN)
			end
		elseif #nonNil == 1 then
			mergeIntoTarget(target, nonNil[1], opt or hasNil, mode)
		elseif #nonNil > 1 then
			mergeUnionBranches(target, nonNil, opt or hasNil, mode)
		end
	elseif source:is("table") then
		for key, prop in source:properties() do
			const v = propOf(prop)
			if v then
				setMergedProp(target, key, v, opt, mode)
			end
		end
		const idx = source:indexer()
		if idx then
			const cur = if mode == MODE_TABLES then target:indexer() else nil
			const iv = if mode == MODE_TABLES and opt then types.optional(idx.readresult) else idx.readresult
			target:setindexer(
				if cur then combineList({ cur.index, idx.index }, false) else idx.index,
				if cur then combineList({ cur.readresult, iv }, false) else iv
			)
		end
	end
end

--- @ignore
type function buildProperties(instance: type?, root: type, noArgHandler: type?)
	const connectKey = types.singleton("Connect")
	const propKey = types.singleton("__fluxProp")
	const emptyMt = types.newtable()
	const refType = instance or root
	const dirFn = types.newfunction({ head = { refType, classDirectiveToken(refType) } }, {})
	const childTable = types.intersectionof(types.newtable(), types.negationof(types.string))
	const childLeaf =
		types.optional(types.unionof(root, dirFn, types.newfunction({ head = { refType } }, {}), childTable))
	const result = types.newtable(nil, { index = types.number, readresult = childLeaf, writeresult = childLeaf })
	const instanceCache: { [string]: boolean } = {}
	const function isInstanceClass(t: type): boolean
		if not t:is("extern") then
			return false
		end
		const name = tostring(t)
		const cached = instanceCache[name]
		if cached ~= nil then
			return cached
		end
		const found = isInstance(t)
		instanceCache[name] = found
		return found
	end
	const function isMethod(readType: type?): boolean
		return readType ~= nil and isFunctionType(readType)
	end
	const externSignals: { [string]: { isSignal: boolean, listener: type? } } = {}
	const function probeSignal(readType: type?): (boolean, type?)
		if readType == nil then
			return false, nil
		end
		const name = if readType:is("extern") then tostring(readType) else nil
		const cached = if name ~= nil then externSignals[name] else nil
		if cached ~= nil then
			return cached.isSignal, cached.listener
		end
		const conn = readProp(readType, connectKey, "Connect")
		const p = if conn and conn:is("function") then conn:parameters().head else nil
		const listener = if p and p[2] then p[2] else nil
		if name ~= nil then
			const isSignal = conn ~= nil
			externSignals[name] = { isSignal = isSignal, listener = listener }
			return isSignal, listener
		end
		return listener ~= nil, listener
	end
	const propValCache: { [string]: type } = {}
	const function propValOf(wt: type): type
		const name = if wt:is("extern")
			then tostring(wt)
			elseif wt:is("string") or wt:is("number") or wt:is("boolean") then wt.tag
			else nil
		const cached = if name ~= nil then propValCache[name] else nil
		if cached ~= nil then
			return cached
		end
		const p = types.newtable()
		p:setreadproperty(propKey, wt)
		-- Only models accept writes. A narrow signal cannot mirror every value of a wider property.
		p:setreadproperty(types.singleton("__fluxWrite"), types.optional(types.newfunction({ head = { wt } }, {})))
		p:setmetatable(emptyMt)
		const out = types.optional(types.unionof(wt, types.newfunction({}, { head = { wt } }), p))
		if name ~= nil then
			propValCache[name] = out
		end
		return out
	end
	const function eventOf(sigFn: type): type
		return types.optional(if noArgHandler then types.unionof(sigFn, noArgHandler) else sigFn)
	end
	if instance ~= nil and instance:is("extern") then
		const seen: { [string]: boolean } = {}
		local class: type? = instance
		while class and class:is("extern") do
			const className = tostring(class)
			const callbacks, nonWritable = listedNames(Callbacks, className), listedNames(NonWritable, className)
			for i, v in class:properties() do
				const name = singletonString(i)
				if name == nil or seen[name] then
					continue
				end
				if isMethod(v.read) then
					if table.find(callbacks, name) then
						seen[name] = true
						if v.write ~= nil then
							result:setreadproperty(i, types.optional(v.write))
						end
					end
					continue
				end
				seen[name] = true
				if table.find(nonWritable, name) then
					continue
				end
				const isSig, sigFn = probeSignal(v.read)
				if isSig then
					if sigFn ~= nil then
						result:setreadproperty(i, eventOf(sigFn))
					end
					continue
				end
				if v.write ~= nil then
					const wt = if isInstanceClass(v.write) then types.optional(v.write) else v.write
					result:setreadproperty(i, propValOf(wt))
				end
			end
			class = class:readparent()
		end
	else
		type MemberInfo = { key: type, signal: type?, callback: type?, read: type?, write: type? }
		const function collectBranch(root: type?): { [string]: MemberInfo }
			const merged: { [string]: MemberInfo } = {}
			const function walk(comp: type?)
				if comp and comp:is("intersection") then
					for _, part in comp:components() do
						walk(part)
					end
					return
				end
				const seen: { [string]: boolean } = {}
				local class: type? = comp
				while class and (class:is("extern") or class:is("table")) do
					const isExt = class:is("extern")
					const className = if isExt then tostring(class) else ""
					const callbacks, nonWritable =
						listedNames(Callbacks, className), listedNames(NonWritable, className)
					for i, v in class:properties() do
						const name = singletonString(i)
						const prev = if name ~= nil then merged[name] else nil
						if name == nil or seen[name] or (prev ~= nil and class ~= comp) then
							continue
						end
						if isExt and isMethod(v.read) then
							if table.find(callbacks, name) then
								seen[name] = true
								if v.write ~= nil then
									const info: MemberInfo = { key = i, callback = v.write }
									merged[name] = if prev == nil
										then info
										else {
											key = prev.key,
											signal = prev.signal,
											callback = info.callback or prev.callback,
											read = prev.read,
											write = prev.write,
										}
								end
							end
							continue
						end
						seen[name] = true
						if table.find(nonWritable, name) then
							continue
						end
						const isSig, sigFn = probeSignal(v.read)
						const info: MemberInfo = if isSig
							then { key = i, signal = sigFn }
							else { key = i, read = v.read, write = v.write }
						merged[name] = if prev == nil
							then info
							else {
								key = prev.key,
								signal = info.signal or prev.signal,
								callback = prev.callback,
								read = info.read or prev.read,
								write = info.write or prev.write,
							}
					end
					class = if isExt then class:readparent() else nil
				end
			end
			walk(root)
			return merged
		end
		const function emitMember(info: MemberInfo)
			if info.callback then
				result:setreadproperty(info.key, types.optional(info.callback))
				return
			end
			if info.signal then
				result:setreadproperty(info.key, eventOf(info.signal))
				return
			end
			if info.write then
				const wt = if isInstanceClass(info.write) then types.optional(info.write) else info.write
				result:setreadproperty(info.key, propValOf(wt))
			end
		end
		const branchMaps: { { [string]: MemberInfo } } = {}
		for _, part in if instance then flattenUnion(instance) else {} do
			if not part:is("nil") then
				const branch: { [string]: MemberInfo } = collectBranch(part)
				table.insert(branchMaps, branch)
			end
		end
		if #branchMaps == 1 then
			for _, info in branchMaps[1] do
				emitMember(info)
			end
		elseif #branchMaps > 1 then
			for propName, firstInfo in branchMaps[1] do
				local allPresent, allSig, allCb, allWrite =
					true, firstInfo.signal ~= nil, firstInfo.callback ~= nil, firstInfo.write ~= nil
				const sigs, cbs, reads, writes = {}, {}, {}, {}
				for _, map in branchMaps do
					const m = map[propName]
					if m == nil then
						allPresent = false
						break
					end
					allSig = allSig and m.signal ~= nil
					allCb = allCb and m.callback ~= nil
					allWrite = allWrite and m.write ~= nil
					if m.signal then
						table.insert(sigs, m.signal)
					end
					if m.callback then
						table.insert(cbs, m.callback)
					end
					if m.read then
						table.insert(reads, m.read)
					end
					if m.write then
						const wt = if isInstanceClass(m.write) then types.optional(m.write) else m.write
						table.insert(writes, wt)
					end
				end
				if allPresent and allCb and #cbs > 0 then
					emitMember({ key = firstInfo.key, callback = combineList(cbs, true) })
				elseif allPresent and allSig and #sigs > 0 then
					emitMember({ key = firstInfo.key, signal = combineList(sigs, true) })
				elseif allPresent and not allSig and not allCb then
					emitMember({
						key = firstInfo.key,
						read = if #reads == #branchMaps then combineList(reads, false) else nil,
						write = if allWrite and #writes > 0 then combineList(writes, true) else nil,
					})
				end
			end
		end
	end
	return result
end
--- @within Flux
--- @private
export type function Properties(target: type, resolved: type, root: type, extra: type)
	const MODE_PROPS = 3
	const result = buildProperties(pickTarget(target, resolved), root, nil)
	mergeIntoTarget(result, extra, false, MODE_PROPS)
	return result
end
--[[
`Properties` for a constructor call, which also takes event handlers typed `() -> ()`. `Flux.Props` keeps the exact
handler type, because a component that calls `props.Activated(input, count)` can't call a union of two function types.
]]
--- @within Flux
--- @private
export type function ConstructorProperties(instance: type?, root: type)
	return buildProperties(instance, root, types.newfunction({}, {}))
end

--- @ignore
type function resolveWalk(src: type, onLeaf: (type) -> type?, strictUnion: boolean): type
	const function walk(t: type): type?
		if t:is("any") or t:is("unknown") then
			return types.unknown
		elseif t:is("nil") then
			return nil
		elseif t:is("union") then
			const parts: { type } = {}
			for _, part in flattenUnion(t) do
				if not part:is("nil") then
					const f = walk(part)
					if strictUnion and (f == nil or f:is("unknown")) then
						return types.unknown
					elseif f ~= nil and not table.find(parts, f) then
						table.insert(parts, f)
					end
				end
			end
			return if #parts == 0 then nil else combineList(parts, false)
		elseif t:is("intersection") then
			for _, part in t:components() do
				if part:is("any") or part:is("unknown") then
					continue
				end
				const f = walk(part)
				if f ~= nil then
					return f
				end
			end
			return nil
		end
		local cur: type? = t
		while cur and (cur:is("extern") or cur:is("table")) do
			const found = onLeaf(cur)
			if found ~= nil then
				return found
			end
			cur = if cur:is("extern") then cur:readparent() else nil
		end
		return nil
	end
	return walk(src) or types.unknown
end
--- @within Flux
--- @private
export type function PropertyType(instance: type, key: type)
	const connectKey = types.singleton("Connect")
	const function lookupOne(k: type): type
		const name = singletonString(k)
		if name == nil then
			return types.unknown
		end
		return resolveWalk(instance, function(cur)
			const v = readProp(cur, k, name)
			return if v == nil then nil elseif readProp(v, connectKey, "Connect") ~= nil then types.unknown else v
		end, true)
	end
	if key:is("union") then
		const parts: { type } = {}
		for _, part in flattenUnion(key) do
			const t = lookupOne(part)
			if t:is("unknown") then
				return types.unknown
			end
			table.insert(parts, t)
		end
		return combineList(parts, false)
	end
	return lookupOne(key)
end
--- @within Flux
--- @private
export type Creatable = Instances.Creatable
--- @within Flux
--- @private
export type Editable = Instances.Editable
--- @ignore
type function isStringClassKey(t: type): boolean
	if t:is("singleton") then
		return singletonString(t) ~= nil
	elseif t:is("union") then
		const parts = flattenUnion(t)
		if #parts == 0 then
			return false
		end
		for _, part in parts do
			if not isStringClassKey(part) then
				return false
			end
		end
		return true
	end
	return false
end
--- @ignore
type function asClassKey(target: type): type
	if not isStringClassKey(target) then
		return types.singleton("Instance")
	end
	return if target:is("union") then combineList(flattenUnion(target), false) else target
end
--- @ignore
type function pickTarget(target: type, resolved: type): type
	return if target:is("string") or isStringClassKey(target) then resolved else target
end
--- @within Flux
--- @private
export type ResolveClass<T> = index<Editable, asClassKey<T>>
--- @ignore
type function filterUnion(t: type, dropFalse: boolean): type
	const function drop(p: type): boolean
		return p:is("nil") or (dropFalse and p:is("singleton") and p:value() == false)
	end
	if drop(t) then
		return types.never
	elseif not t:is("union") then
		return t
	end
	const parts: { type } = {}
	for _, part in flattenUnion(t) do
		if not drop(part) then
			table.insert(parts, part)
		end
	end
	return unionOrSingle(parts, types.never)
end
--- @ignore
type function mergeAll(list: { type }, mode: number): type
	const result = types.newtable()
	for _, s in list do
		mergeIntoTarget(result, s, false, mode)
	end
	return result
end
--- @within Flux
--- @private
export type function MergeType(base: type, extra: type)
	const MODE_MERGE = 0
	return mergeAll({ base, extra }, MODE_MERGE)
end
--- @within Flux
--- @private
export type function MergeOwn(a: type, b: type, c: type, d: type): type
	const MODE_OWN = 1
	return mergeAll({ a, b, c, d }, MODE_OWN)
end
--- @within Flux
--- @private
export type function MergeTables(a: type, b: type, c: type, d: type): type
	const MODE_TABLES = 2
	return mergeAll({ a, b, c, d }, MODE_TABLES)
end
--- @within Flux
--- @private
export type function NonNil(t: type): type
	return filterUnion(t, false)
end
--- @within Flux
--- @private
export type function Truthy(t: type): type
	return filterUnion(t, true)
end
--- @within Flux
--- @private
export type function CloneProps(t: type): type
	return if t:is("nil") then types.newtable() else copyFields(t, canBeNil(t))
end

-- The type of a fresh copy of `t`, whose fields can be written even where the original's are read-only.
--- @ignore
type function copyFields(t: type, isOptional: boolean): type
	if t:is("nil") then
		return t
	elseif t:is("union") then
		const parts: { type } = {}
		for _, part in t:components() do
			if not part:is("nil") then
				table.insert(parts, copyFields(part, isOptional))
			end
		end
		return unionOrSingle(parts, types.newtable())
	end
	const flat = if t:is("intersection") then flattenTable(t, true) elseif t:is("table") then t else nil
	if flat == nil then
		return t
	end
	const result = types.newtable()
	for key, prop in flat:properties() do
		const v = propOf(prop)
		if v then
			result:setproperty(key, if isOptional then types.optional(v) else v)
		end
	end
	const idx = flat:indexer()
	if idx then
		result:setindexer(idx.index, idx.readresult)
	end
	return result
end
--- @ignore
type function groupKeys(group: type): type
	const keys = types.newtable()
	if group:is("nil") then
		return keys
	elseif group:is("union") or group:is("intersection") then
		for _, part in group:components() do
			const pk = groupKeys(part)
			if pk:is("string") then
				return pk
			end
			for key, prop in pk:properties() do
				keys:setproperty(key, propOf(prop) or key)
			end
		end
		return keys
	elseif not group:is("table") then
		return types.string
	end
	const idx = group:indexer()
	if idx then
		const r = idx.readresult
		for _, part in flattenUnion(r) do
			if singletonString(part) ~= nil then
				keys:setproperty(part, part)
			elseif not (part:is("singleton") and part:value() == true) then
				return types.string
			end
		end
	end
	for key, prop in group:properties() do
		keys:setproperty(key, propOf(prop) or key)
	end
	return keys
end
--- @ignore
type function fillSchema(out: type, keys: type, excluded: type?, wasOpt: boolean, applyExisting: boolean)
	for key, prop in keys:properties() do
		if excluded == nil or excluded:readproperty(key) == nil then
			const pt = propOf(prop)
			const def = if pt then unwrapDefault(pt) else nil
			const cur = out:readproperty(key)
			if applyExisting then
				if def then
					out:setproperty(key, if cur then applyDefaultType(cur, def, false) else def)
				end
			elseif cur == nil and pt then
				out:setproperty(key, def or (if wasOpt then types.optional(pt) else pt))
			end
		end
	end
end
--- @ignore
type function pickWhere(t: type, group: type, prior: type, inGroup: type): type
	const wantAll, schemaGroup = inGroup:is("singleton") and inGroup:value() == false, isSchemaType(group)
	const flat, wasOpt = flattenTable(t, true)
	if flat == nil then
		if t:is("union") and not t:is("nil") then
			const parts, sKeys = {}, if wasOpt and not wantAll and schemaGroup then groupKeys(group) else nil
			for _, part in flattenUnion(t) do
				if not part:is("nil") then
					const sub = pickWhere(part, group, prior, inGroup)
					const entry = if wasOpt then copyFields(sub, true) else sub
					if sKeys and not sKeys:is("string") and entry:is("table") then
						fillSchema(entry, sKeys, nil, false, true)
					end
					table.insert(parts, entry)
				end
			end
			if #parts > 0 then
				return unionOrSingle(parts, types.never)
			end
		end
		if wantAll and t:is("nil") then
			return types.newtable()
		elseif not t:is("any") and not wantAll and schemaGroup then
			const keys = groupKeys(group)
			if keys:is("string") then
				return group
			end
			const out = types.newtable()
			fillSchema(out, keys, nil, wasOpt, false)
			return out
		end
		return t
	elseif not wantAll and group:is("nil") then
		return copyFields(flat, true)
	end
	const wanted, excluded = groupKeys(group), groupKeys(prior)
	if wanted:is("string") or excluded:is("string") then
		return copyFields(flat, true)
	end
	const result = types.newtable()
	for key, prop in flat:properties() do
		const vt, sp = propOf(prop), wanted:readproperty(key)
		local out = if wasOpt and vt then types.optional(vt) else vt
		if not wantAll and schemaGroup and sp and vt then
			const def = unwrapDefault(sp)
			if def then
				out = applyDefaultType(vt, def, wasOpt)
			end
		end
		if out and excluded:readproperty(key) == nil and (sp ~= nil) ~= wantAll then
			result:setproperty(key, out)
		end
	end
	if not wantAll and schemaGroup then
		fillSchema(result, wanted, excluded, true, false)
	end
	const idx = flat:indexer()
	if idx and wantAll then
		result:setindexer(idx.index, idx.readresult)
	end
	return result
end

--- @ignore
export type function Pick(t: type, g: type): type
	return pickWhere(t, g, types.singleton(nil), types.singleton(true))
end
--- @ignore
export type function Omit(t: type, g: type): type
	return pickWhere(t, types.singleton(nil), g, types.singleton(false))
end
--- @within Flux
--- @private
export type function SignalPayload(sig: type): type
	if isInstance(sig) then
		return types.unknown
	end
	const cKey, lKey = types.singleton("Connect"), types.singleton("connect")
	return resolveWalk(sig, function(cur)
		const conn = readProp(cur, cKey, "Connect") or readProp(cur, lKey, "connect")
		const p = if conn and conn:is("function") then conn:parameters().head else nil
		const l = if p
				and p[2]
				and p[2]:is("function")
			then p[2]
			elseif p and p[1] and p[1]:is("function") then p[1]
			else nil
		if l then
			const cb = l:parameters()
			return if cb.head and cb.head[1] ~= nil
				then cb.head[1]
				elseif cb.tail == nil then types.singleton(nil)
				else types.any
		end
		return nil
	end, false)
end
--- @within Flux
--- @private
export type function OnInput(deps: type): type
	const function resolve(t: type, allowArr: boolean): type
		if t:is("any") or t:is("unknown") then
			return types.any
		elseif t:is("union") then
			const parts: { type } = {}
			for _, part in t:components() do
				const resolved: type = resolve(part, allowArr)
				table.insert(parts, resolved)
			end
			return combineList(parts, false)
		elseif t:is("intersection") then
			for _, part in t:components() do
				const f = nodeValue(part)
				if f then
					return f
				end
			end
		elseif t:is("function") then
			return fnReturn(t)
		elseif t:is("table") then
			const f = nodeValue(t)
			if f then
				return f
			end
			const idx = if allowArr then t:indexer() else nil
			if idx and idx.index:is("number") and idx.readresult then
				const elem = resolve(idx.readresult, false)
				return types.newtable(nil, { index = types.number, readresult = elem, writeresult = elem })
			end
		end
		return t
	end
	return resolve(deps, true)
end
--- @ignore
type function splitAt(t: type, g: type, prior: type): type
	return if isAbsent(g)
		then pickWhere(t, types.singleton(nil), prior, types.singleton(false))
		else pickWhere(t, g, prior, types.singleton(true))
end
--- @within Flux
--- @private
export type function SplitFirst(t: type, g1: type): type
	return if isAbsent(g1) then CloneProps(t) else pickWhere(t, g1, types.singleton(nil), types.singleton(true))
end
--- @within Flux
--- @private
export type function SplitSecond(t: type, g1: type, g2: type): type
	return if isAbsent(g1) then types.singleton(nil) else splitAt(t, g2, g1)
end
--- @within Flux
--- @private
export type function SplitThird(t: type, g1: type, g2: type, g3: type): type
	return if isAbsent(g1) or isAbsent(g2) then types.singleton(nil) else splitAt(t, g3, types.unionof(g1, g2))
end
--- @within Flux
--- @private
export type function SplitRest(t: type, g1: type, g2: type, g3: type): type
	return if isAbsent(g1)
			or isAbsent(g2)
			or isAbsent(g3)
		then types.singleton(nil)
		else pickWhere(t, types.singleton(nil), types.unionof(g1, g2, g3), types.singleton(false))
end
-- Every readable property of `src` that isn't a method or signal, with its value type. The second result is true when
-- `src` accepts any string key. A type object never equals the next one for the same class, so the cache uses names.
--- @ignore
type function readableProps(src: type): ({ [string]: { key: type, value: type } }, boolean)
	const connectKey = types.singleton("Connect")
	const externSignals: { [string]: boolean } = {}
	const function isSignal(t: type): boolean
		if not t:is("extern") then
			return readProp(t, connectKey, "Connect") ~= nil
		end
		const name = tostring(t)
		if externSignals[name] == nil then
			externSignals[name] = readProp(t, connectKey, "Connect") ~= nil
		end
		return externSignals[name]
	end
	type Props = { [string]: { key: type, value: type } }
	local isOpen = false
	const function collect(t: type): Props
		local props: Props = {}
		if t:is("any") or t:is("unknown") then
			isOpen = true
		elseif t:is("intersection") then
			for _, part in t:components() do
				const partProps: Props = collect(part)
				for name, prop in partProps do
					props[name] = props[name] or prop
				end
			end
		elseif t:is("union") then
			local first = true
			for _, part in flattenUnion(t) do
				if part:is("nil") then
					continue
				end
				const partProps: Props = collect(part)
				if first then
					first, props = false, partProps
					continue
				end
				for name, prop in props do
					const other = partProps[name]
					props[name] = if other
						then { key = prop.key, value = combineList({ prop.value, other.value }, false) }
						else nil
				end
			end
		end
		local class: type? = t
		const seen: { [string]: boolean } = {}
		while class and (class:is("extern") or class:is("table")) do
			const isExtern = class:is("extern")
			const unreadable = if isExtern then listedNames(Unreadable, tostring(class)) else {}
			const idx = if isExtern then nil else class:indexer()
			isOpen = isOpen or (idx ~= nil and idx.index:issubtypeof(types.string))
			for k, v in class:properties() do
				const name = singletonString(k)
				if name == nil or seen[name] or v.read == nil then
					continue
				elseif (isExtern and isFunctionType(v.read)) or isSignal(v.read) then
					continue
				end
				seen[name] = true
				if not table.find(unreadable, name) then
					props[name] = { key = k, value = v.read }
				end
			end
			class = if isExtern then class:readparent() else nil
		end
		return props
	end
	return collect(src), isOpen
end
--- @within Flux
--- @private
export type function PropKeys(instance: type): type
	const props, isOpen = readableProps(instance)
	const keys: { type } = {}
	for _, prop in props do
		table.insert(keys, prop.key)
	end
	return unionOrSingle(keys, if isOpen then types.string else types.never)
end
--- @within Flux
--- @private
export type function ListenerTable(target: type, resolved: type)
	const map = types.newtable(nil, { index = types.never, readresult = types.never, writeresult = types.never })
	for _, prop in readableProps(pickTarget(target, resolved)) do
		map:setreadproperty(prop.key, types.optional(types.newfunction({ head = { prop.value } }, {})))
	end
	return map
end
--- @within Flux
--- @private
export type function FluxCall1(obj: type): type
	if obj:is("any") then
		return types.any
	elseif hasConnect(obj) then
		return types.optional(SignalPayload(obj))
	end
	const function unwrap(t: type): type
		if t:is("union") then
			const parts: { type } = {}
			for _, p in t:components() do
				const unwrapped: type = unwrap(p)
				table.insert(parts, unwrapped)
			end
			return combineList(parts, false)
		elseif t:is("intersection") then
			for _, p in t:components() do
				const f = nodeValue(p)
				if f then
					return f
				end
			end
			return t
		end
		return if t:is("function") then fnReturn(t) else (nodeValue(t) or t)
	end
	return unwrap(obj)
end
--- @ignore
type function hasConnect(t: type): boolean
	if isInstance(t) then
		return false
	end
	const cKey, lKey = types.singleton("Connect"), types.singleton("connect")
	const hasSig = resolveWalk(t, function(cur)
		const conn = readProp(cur, cKey, "Connect") or readProp(cur, lKey, "connect")
		return if conn ~= nil then types.boolean else nil
	end, false)
	return hasSig:is("boolean")
end
--- @ignore
type function isInstance(t: type): boolean
	if t:is("extern") then
		local cur: type? = t
		while cur and cur:is("extern") do
			if tostring(cur) == "Instance" then
				return true
			end
			cur = cur:readparent()
		end
	elseif t:is("union") then
		for _, p in t:components() do
			if not p:is("nil") and not isInstance(p) then
				return false
			end
		end
		return true
	end
	return false
end
--- @within Flux
--- @private
export type function FluxPlainValue(obj: type): type
	if obj:is("any") or obj:is("unknown") then
		return types.never
	end
	const hasNonPlain = hasComponent(obj, function(t: type): boolean
		return t:is("function") or isInstance(t) or hasConnect(t) or nodeValue(t) ~= nil
	end)
	return if hasNonPlain then types.never else types.unknown
end
--- @within Flux
--- @private
export type function FluxNonPlainValue(obj: type): type
	if isInstance(obj) then
		return types.never
	elseif obj:is("any") or obj:is("unknown") then
		return types.unknown
	end
	const hasCallable = hasComponent(obj, function(t: type): boolean
		return t:is("function") or hasConnect(t) or nodeValue(t) ~= nil
	end)
	return if hasCallable then types.unknown else types.never
end
--- @within Flux
--- @private
export type function PlainTable(obj: type): type
	const brands = {
		"__fluxScope",
		"__fluxContext",
		"__fluxAsync",
		"__fluxSlot",
		"__fluxSelector",
		"__fluxPortal",
		"__fluxSelection",
		"__fluxOwner",
		"__fluxOtherwise",
		"__fluxProp",
		"__fluxState",
		"__fluxSync",
		"__fluxSpring",
		"__fluxTween",
		"__fluxModel",
	}
	const function isRejectedTable(t: type): boolean
		if not t:is("table") then
			return false
		elseif t:metatable() ~= nil then
			return true
		end
		for _, brand in brands do
			if t:readproperty(types.singleton(brand)) ~= nil then
				return true
			end
		end
		local hasProp, hasWritable = false, false
		for _, prop in t:properties() do
			hasProp = true
			if prop.write ~= nil then
				hasWritable = true
				break
			end
		end
		if hasProp and not hasWritable then
			return true
		end
		const idx = t:indexer()
		if idx ~= nil and idx.readresult ~= nil and idx.writeresult == nil then
			return true
		end
		return false
	end
	return if hasComponent(obj, isRejectedTable) then types.never else types.unknown
end
--- @ignore
type function firstParamOf(fn: type?): type
	if fn and fn:is("union") then
		for _, part in flattenUnion(fn) do
			if part:is("function") then
				fn = part
				break
			end
		end
	end
	const head = if fn and fn:is("function") then fn:parameters().head else nil
	return if head and head[1] then head[1] else types.unknown
end
--- @ignore
type function isInstanceNonProp(name: string): boolean
	return listedNames(NonProperty, name)[1] ~= nil
end
--- @within Flux
--- @private
export type function ChangedPropHost(key: type, listener: type)
	if not key:issubtypeof(types.string) then
		return types.never
	end
	const host = types.newtable()
	if key:is("singleton") then
		const name = singletonString(key)
		if name == nil or isInstanceNonProp(name) then
			return types.never
		end
		host:setreadproperty(key, firstParamOf(listener))
	end
	return host
end
--- @within Flux
--- @private
export type function ChangedMapHost(listeners: type)
	const host = types.newtable()
	if listeners:is("table") then
		for k, prop in listeners:properties() do
			const name = singletonString(k)
			if name ~= nil and isInstanceNonProp(name) then
				return types.never
			end
			host:setreadproperty(k, firstParamOf(prop.read))
		end
	end
	return host
end
--- @within Flux
--- @private
export type function CheckOnDeps(deps: type): type
	if deps:is("table") then
		if deps:readproperty(types.singleton("get")) and deps:readproperty(types.singleton("peek")) then
			return types.unknown
		end
		for _ in deps:properties() do
			return types.never
		end
		const idx = deps:indexer()
		if idx and not idx.index:is("number") then
			return types.never
		end
	elseif deps:is("union") then
		for _, part in deps:components() do
			if CheckOnDeps(part):is("never") then
				return types.never
			end
		end
	end
	return types.unknown
end
-- Looks the key up directly. Testing it against `PropKeys<I>` instead costs several times more per call in the editor.
--- @within Flux
--- @private
export type function CheckProperty(instance: type, key: type): type
	if key:is("string") or instance:is("any") or instance:is("unknown") then
		return types.unknown
	end
	const found = PropertyType(instance, key)
	if found:is("unknown") or isFunctionType(found) then
		return types.never
	end
	for _, part in flattenUnion(key) do
		const name = singletonString(part)
		local class: type? = instance
		while name ~= nil and class and class:is("extern") do
			if table.find(listedNames(Unreadable, tostring(class)), name) then
				return types.never
			end
			class = class:readparent()
		end
	end
	return types.unknown
end
-- What the second argument of `Flux(...)` may be: a property name for an instance, or any value for a signal.
--- @within Flux
--- @private
export type function CallKey(target: type): type
	return if isInstance(target) then PropKeys(target) else types.unknown
end
-- What the node of `Flux(...)` holds. A signal gives its payload, or the initial value before it first fires.
--- @within Flux
--- @private
export type function CallValue(target: type, second: type): type
	if not hasConnect(target) then
		return PropertyType(target, second)
	end
	const initial = if second:issubtypeof(types.string)
		then types.string
		elseif second:issubtypeof(types.boolean) then types.boolean
		else second
	return combineList({ SignalPayload(target), initial }, false)
end

return nil
