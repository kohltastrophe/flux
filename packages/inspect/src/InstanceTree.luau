--!strict
--!optimize 2
--[[
Live instance `ExplorerAdapter` over a root `Instance`. Assigns stable ids while instances stay under `root`,
attaches property and leaf-chevron listeners only on root children and actively watched branches, prunes departed
instances via `DescendantRemoving`, and optionally builds or accepts an `InstanceProperties` pane adapter.

```luau
local tree = InstanceTree.adapter({
	root = workspace,
	properties = true,
})
```

[Open Documentation](https://flux.kohl.gg/guide/packages/inspect)
]]

const lowerClassCache: { [string]: string } = {}

const function lowerClassName(className: string): string
	const cached = lowerClassCache[className]
	if cached ~= nil then
		return cached
	end
	const lowered = string.lower(className)
	lowerClassCache[className] = lowered
	return lowered
end

const ExplorerTypes = require("./ExplorerTypes")
const Flux = require("./Flux")
const InstanceProperties = require("./InstanceProperties")
const Testing = require("./Testing")

--- @ignore
type ExplorerNode = ExplorerTypes.ExplorerNode

--[[
Configuration table accepted by `InstanceTree.adapter`.

[Open Documentation](https://flux.kohl.gg/api/InstanceTree#options)
]]
export type Options = {
	root: Instance,
	include: ((instance: Instance) -> boolean)?,
	hidden: ((instance: Instance) -> boolean)?,
	sort: ((a: Instance, b: Instance) -> boolean)?,
	icon: ((instance: Instance) -> string?)?,
	watch: { string }?,
	search: boolean?,
	interval: number?,
	rename: ((instance: Instance, name: string) -> (boolean, string?))?,
	move: ((instances: { Instance }, parent: Instance) -> (boolean, string?))?,
	delete: ((instances: { Instance }) -> (boolean, string?))?,
	paste: ((instances: { Instance }, target: Instance) -> (boolean, string?))?,
	copyable: ((instance: Instance) -> boolean)?,
	copyRefused: string?,
	canEdit: Flux.Reactive<boolean>?,
	onSelect: ((instances: { Instance }) -> ())?,
	properties: (
		boolean
		| InstanceProperties.TreeOptions
		| ((instance: (id: string) -> Instance?) -> ExplorerTypes.PropertyAdapter)
	)?,
}

--[[
Live instance explorer adapter handle returned by `InstanceTree.adapter`.

[Open Documentation](https://flux.kohl.gg/api/InstanceTree#adapter)
]]
export type Adapter = ExplorerTypes.ExplorerAdapterBase & {
	--[[
	Resolves an explorer `id` back to its `Instance`, or `nil` if unmapped or removed.

	[Open Documentation](https://flux.kohl.gg/api/InstanceTree#adapter)
	]]
	read instance: (id: string) -> Instance?,
	--[[
	Returns the assigned explorer id for `instance`, or `nil` if it has not been described.

	[Open Documentation](https://flux.kohl.gg/api/InstanceTree#adapter)
	]]
	read id: (instance: Instance) -> string?,
	--[[
	Re-reads root children and triggers all active branch watchers immediately.

	[Open Documentation](https://flux.kohl.gg/api/InstanceTree#adapter)
	]]
	read refresh: () -> (),
	--[[
	Suspends or resumes throttled updates and live search collections; reactivating refreshes `roots` and bumps `searchVersion`.

	[Open Documentation](https://flux.kohl.gg/api/InstanceTree#adapter)
	]]
	read setActive: (active: boolean) -> (),
	--[[
	Destroys the adapter's owning scope, disconnecting all listeners, canceling timers, and destroying any owned `properties` adapter.

	[Open Documentation](https://flux.kohl.gg/api/InstanceTree#adapter)
	]]
	read Destroy: (self: unknown) -> (),
}

const InstanceTree = {}

--[[
Standard error message returned when operating on an Instance that no longer exists under `root` (`ExplorerTypes.GONE`).

[Open Documentation](https://flux.kohl.gg/api/InstanceTree#gone)
]]
InstanceTree.GONE = ExplorerTypes.GONE
--[[
Sentinel branch id targeting the explorer tree root itself (`ExplorerTypes.ROOT`).

[Open Documentation](https://flux.kohl.gg/api/InstanceTree#root)
]]
InstanceTree.ROOT = ExplorerTypes.ROOT
--[[
Maximum number of descendant matches returned by `search` (`5000`).

[Open Documentation](https://flux.kohl.gg/api/InstanceTree#search-limit)
]]
InstanceTree.SEARCH_LIMIT = 5000

const SEARCH_SLICE = 2000
const MISS_CLASS_CAP = 64
const LOWER_CAP = 8192

--- @ignore
type ActiveEntry = {
	listenerCount: () -> number,
	hasSearchCollection: () -> boolean,
}

const knownClasses: { [string]: boolean } = {}
const missClasses: { [string]: boolean } = {}
local missClassCount = 0
const lowerNames: { [string]: string } = {}
local lowerCount = 0
local collectionFactory: ((query: string, root: Instance) -> any)? = nil
const activeAdapters: { [Adapter]: ActiveEntry } = setmetatable({} :: any, { __mode = "k" }) :: any

const function readProp(instance: Instance, prop: string): any
	return (instance :: any)[prop]
end

const function connectPropChanged(instance: Instance, property: string, fn: () -> ()): RBXScriptConnection
	return instance:GetPropertyChangedSignal(property :: any):Connect(fn)
end

const function connectSignalProp(instance: Instance, signalName: string, fn: () -> ()): RBXScriptConnection
	return ((instance :: any)[signalName]):Connect(fn)
end

const function lowerOf(text: string): string
	const cached = lowerNames[text]
	if cached ~= nil then
		return cached
	end
	if lowerCount >= LOWER_CAP then
		table.clear(lowerNames)
		lowerCount = 0
	end
	const lowered = string.lower(text)
	lowerNames[text] = lowered
	lowerCount += 1
	return lowered
end

const function isClass(text: string): boolean
	if knownClasses[text] then
		return true
	end
	if missClasses[text] or game == nil then
		return false
	end
	const ok, class = pcall(function(): any
		return (game:GetService("ReflectionService") :: any):GetClass(text)
	end)
	if ok and class ~= nil then
		knownClasses[text] = true
		return true
	end
	if missClassCount >= MISS_CLASS_CAP then
		table.clear(missClasses)
		missClassCount = 0
	end
	missClasses[text] = true
	missClassCount += 1
	return false
end

const function isSelector(text: string): boolean
	return string.find(text, "^[%.#>%[:]") ~= nil
		or string.find(text, "[>%[%]]") ~= nil
		or string.find(text, ",", 1, true) ~= nil
		or string.find(text, "[%w_][%.#][%a_]") ~= nil
		or string.find(text, ":[%a_][%w_%-]*%(") ~= nil
end

const function walkDescendants(container: Instance, out: { Instance })
	const okChildren, children = pcall(container.GetChildren, container)
	if not okChildren or type(children) ~= "table" then
		return
	end
	for _, child in children do
		const okName = pcall(readProp, child, "Name")
		if okName then
			table.insert(out, child)
			walkDescendants(child, out)
		end
	end
end

const function getDescendants(container: Instance): { Instance }
	const okAll, all = pcall(container.GetDescendants, container)
	if okAll and type(all) == "table" then
		return all
	end
	const out: { Instance } = {}
	walkDescendants(container, out)
	return out
end

--[[
Creates a live `ExplorerAdapter` over `options.root`. Assigns stable ids while instances stay descendants of `root`,
attaches property and `ChildAdded`/`ChildRemoved` listeners only on root children and actively watched branches,
cleans up removed descendants on `DescendantRemoving`, and backs active class/selector searches with
`CollectionService:CreateCollection` when available (synchronous `search` plus chunked `searchAsync` capped at
`SEARCH_LIMIT`).

[Open Documentation](https://flux.kohl.gg/api/InstanceTree#adapter-1)
]]
function InstanceTree.adapter(options: Options): Adapter
	local scope: Flux.Scope
	local adapter: Adapter
	scope, adapter = Flux.scope(function(): Adapter
		const root = options.root
		const include = options.include
		const interval = options.interval or 0.2
		const watched = options.watch or { "Name" }
		local alive, active = true, true
		local searchGen = 0
		const watchStops: { [() -> ()]: boolean } = {}

		const ids: { [Instance]: string } = {}
		const instances: { [string]: Instance } = {}
		const order: { [Instance]: number } = {}
		const searchIds: { [Instance]: boolean } = {}
		const listening: { [Instance]: { RBXScriptConnection } } = {}
		local count = 0

		const function shows(instance: Instance): boolean
			if include == nil then
				return true
			end
			const ok, yes = pcall(include, instance)
			return ok and yes == true
		end

		const function throttled(fn: () -> ()): (() -> (), () -> (), () -> ())
			local pending, last = false, -math.huge
			local deferred: thread? = nil
			const function run()
				deferred = nil
				pending = false
				if alive and active then
					last = Flux.Clock.now()
					fn()
				end
			end
			const function cancel()
				if deferred ~= nil and deferred ~= coroutine.running() then
					pcall(Flux.Clock.cancel, deferred)
				end
				deferred = nil
				pending = false
			end
			const function flushNow()
				cancel()
				if alive and active then
					last = Flux.Clock.now()
					fn()
				end
			end
			return function()
				if pending or not alive or not active then
					return
				end
				pending = true
				const wait = last + interval - Flux.Clock.now()
				if wait > 0 then
					deferred = Flux.Clock.delay(wait, run)
				else
					deferred = Flux.Clock.defer(run)
				end
			end,
				cancel,
				flushNow
		end

		const roots = Flux.signal({} :: { ExplorerNode })
		const watchers: { [string]: { [() -> ()]: () -> () } } = {}
		const watchFlushes: { [() -> ()]: () -> () } = {}
		const rootWatchers: { [() -> ()]: number } = {}

		local describe: (instance: Instance, fromSearch: boolean?) -> ExplorerNode?
		const function rows(parent: Instance): { ExplorerNode }
			const out: { ExplorerNode } = {}
			const ok, children = pcall(parent.GetChildren, parent)
			for _, child in if ok then children else {} do
				if shows(child) then
					const node = describe(child)
					if node ~= nil then
						table.insert(out, node)
					end
				end
			end
			return out
		end

		const readRoots, cancelRoots, flushRoots = throttled(function()
			roots:set(rows(root))
			for cb in table.clone(rootWatchers) do
				if alive and rootWatchers[cb] then
					cb()
				end
			end
		end)
		Flux.cleanup(cancelRoots)

		const function changedAbove(instance: Instance)
			if instance == root then
				readRoots()
				return
			end
			const okParent, parent = pcall(readProp, instance, "Parent")
			if not okParent or parent == nil then
				return
			end
			if parent == root then
				readRoots()
				return
			end
			const id = ids[parent]
			if id == nil then
				return
			end
			const set = watchers[id]
			if set == nil then
				return
			end
			for fire in set do
				fire()
			end
		end

		const function unlistenInstance(instance: Instance)
			const connections = listening[instance]
			if connections == nil then
				return
			end
			listening[instance] = nil
			for _, connection in connections do
				connection:Disconnect()
			end
		end

		const function forget(instance: Instance)
			unlistenInstance(instance)
			searchIds[instance] = nil
			const id = ids[instance]
			if id ~= nil then
				ids[instance] = nil
				instances[id] = nil
				const set = watchers[id]
				if set ~= nil then
					for _, stop in table.clone(set) do
						stop()
					end
					if watchers[id] == set then
						watchers[id] = nil
					end
				end
			end
			order[instance] = nil
		end

		const function isWatchedRow(instance: Instance): boolean
			const okParent, parent = pcall(readProp, instance, "Parent")
			if not okParent or parent == nil then
				return false
			elseif parent == root then
				return true
			end
			const parentId = ids[parent]
			return parentId ~= nil and watchers[parentId] ~= nil
		end

		-- Attaches property watches and leaf chevron watches (`ChildAdded`/`ChildRemoved`) to rows under watched parents.
		const function listenInstance(instance: Instance)
			if listening[instance] ~= nil or not alive or not isWatchedRow(instance) then
				return
			end
			const connections: { RBXScriptConnection } = {}
			const function onChanged()
				changedAbove(instance)
			end
			for _, property in watched do
				const ok, conn = pcall(connectPropChanged, instance, property, onChanged)
				if ok and conn ~= nil then
					table.insert(connections, conn)
				end
			end
			const okAdded, addedConn = pcall(connectSignalProp, instance, "ChildAdded", onChanged)
			if okAdded and addedConn ~= nil then
				table.insert(connections, addedConn)
			end
			const okRemoved, removedConn = pcall(connectSignalProp, instance, "ChildRemoved", onChanged)
			if okRemoved and removedConn ~= nil then
				table.insert(connections, removedConn)
			end
			listening[instance] = connections
		end

		const function isBranch(instance: Instance): boolean
			if include == nil then
				return instance:FindFirstChildWhichIsA("Instance") ~= nil
			end
			for _, child in instance:GetChildren() do
				if shows(child) then
					return true
				end
			end
			return false
		end

		const function readDescribe(instance: Instance): (string, string, boolean)
			return instance.Name, instance.ClassName, isBranch(instance)
		end

		function describe(instance: Instance, fromSearch: boolean?): ExplorerNode?
			const ok, name, className, branch = pcall(readDescribe, instance)
			if not ok then
				return nil
			end
			local id = ids[instance]
			if id == nil then
				count += 1
				id = `i{count}`
				ids[instance] = id
				instances[id] = instance
				order[instance] = count
				if fromSearch == true then
					searchIds[instance] = true
				end
			elseif fromSearch ~= true then
				searchIds[instance] = nil
			end
			listenInstance(instance)
			return { id = id :: string, name = name, className = className, branch = branch }
		end

		const function evictSearchIds(keep: { [Instance]: boolean }?)
			if next(searchIds) == nil then
				return
			end
			for instance in table.clone(searchIds) do
				if keep ~= nil and keep[instance] then
					continue
				end
				const id = ids[instance]
				if id == nil then
					searchIds[instance] = nil
				elseif not isWatchedRow(instance) and watchers[id] == nil and listening[instance] == nil then
					forget(instance)
				end
			end
		end

		const function resolve(list: { string }): { Instance }
			const out: { Instance } = {}
			for _, id in list do
				const instance = instances[id]
				if instance ~= nil and instance:IsDescendantOf(root) then
					table.insert(out, instance)
				end
			end
			return out
		end

		const function lookup(id: string): Instance?
			return instances[id]
		end

		const searchVersion = Flux.signal(0)
		local searchCollection: any = nil
		const searchCollectionConns: { any } = {}
		local searchCollectionQuery: string? = nil
		const searchMatched: { [Instance]: boolean } = {}
		local searchMatchCount = 0

		const bumpSearchVersion, cancelSearchBump = throttled(function()
			searchVersion:update(function(n)
				return n + 1
			end)
		end)
		Flux.cleanup(cancelSearchBump)

		const function teardownSearchCollection()
			for _, conn in searchCollectionConns do
				pcall(function()
					(conn :: any):Disconnect()
				end)
			end
			table.clear(searchCollectionConns)
			const col = searchCollection
			searchCollection = nil
			searchCollectionQuery = nil
			cancelSearchBump()
			if col ~= nil then
				pcall(function()
					(col :: any):Destroy()
				end)
			end
		end

		const function clearSearchCollection()
			teardownSearchCollection()
			table.clear(searchMatched)
			searchMatchCount = 0
		end

		const function attachSearchCollection(queryText: string)
			if not alive or not active then
				return
			end
			if searchCollectionQuery == queryText and searchCollection ~= nil then
				return
			end
			teardownSearchCollection()

			local ok = false
			local col: any = nil
			if collectionFactory ~= nil then
				ok, col = pcall(collectionFactory, queryText, root)
			elseif game ~= nil then
				const okService, cs = pcall(game.GetService, game, "CollectionService")
				if okService and cs ~= nil then
					ok, col = pcall((cs :: any).CreateCollection, cs, queryText, root)
				end
			end

			if ok and col ~= nil then
				const function handleAdded(instance: Instance)
					if not alive or not active or searchCollection ~= col then
						return
					end
					if
						searchMatched[instance]
						or not shows(instance)
						or searchMatchCount >= InstanceTree.SEARCH_LIMIT
					then
						return
					end
					searchMatched[instance] = true
					searchMatchCount += 1
					bumpSearchVersion()
				end
				const function handleRemoved(instance: Instance)
					if not alive or not active or searchCollection ~= col then
						return
					end
					if searchMatched[instance] then
						searchMatched[instance] = nil
						searchMatchCount = math.max(0, searchMatchCount - 1)
						bumpSearchVersion()
					end
				end

				const okAdded, addedSig = pcall(readProp, col, "OnAdded")
				const okRemoved, removedSig = pcall(readProp, col, "OnRemoved")
				const addedConnect = if okAdded and addedSig ~= nil then (addedSig :: any).Connect else nil
				const removedConnect = if okRemoved and removedSig ~= nil then (removedSig :: any).Connect else nil
				if type(addedConnect) == "function" and type(removedConnect) == "function" then
					searchCollection = col
					searchCollectionQuery = queryText
					const okConnAdded, connAdded = pcall(addedConnect, addedSig, handleAdded)
					if okConnAdded and connAdded ~= nil then
						table.insert(searchCollectionConns, connAdded)
					end
					const okConnRemoved, connRemoved = pcall(removedConnect, removedSig, handleRemoved)
					if okConnRemoved and connRemoved ~= nil then
						table.insert(searchCollectionConns, connRemoved)
					end
					if not okConnAdded or connAdded == nil or not okConnRemoved or connRemoved == nil then
						clearSearchCollection()
					end
					return
				elseif type(col) == "userdata" or type((col :: any).ForEach) == "function" then
					const colAny: any = col
					const okAssign = pcall(function()
						colAny.OnAdded = handleAdded
						colAny.OnRemoved = handleRemoved
					end)
					if okAssign then
						searchCollection = col
						searchCollectionQuery = queryText
						return
					end
				end
			end
			if col ~= nil then
				pcall(function()
					(col :: any):Destroy()
				end)
			end
		end

		local properties: ExplorerTypes.PropertyAdapter? = nil
		if options.properties == true then
			properties = InstanceProperties.adapter({ instance = lookup })
		elseif type(options.properties) == "function" then
			properties = (options.properties :: (instance: (id: string) -> Instance?) -> ExplorerTypes.PropertyAdapter)(
				lookup
			)
		elseif type(options.properties) == "table" then
			const propOptions = table.clone(options.properties :: any)
			if propOptions.instance == nil then
				propOptions.instance = lookup
			end
			properties = InstanceProperties.adapter(propOptions)
		end

		const function runSearch(query: string, yieldSlices: boolean): { ExplorerNode }
			if not alive then
				return {}
			end
			searchGen += 1
			const gen = searchGen
			const text = string.match(query, "^%s*(.-)%s*$") :: string
			const out: { ExplorerNode } = {}
			if text == "" then
				evictSearchIds(nil)
				clearSearchCollection()
				return out
			end
			if searchCollectionQuery ~= text then
				clearSearchCollection()
			end
			table.clear(searchMatched)
			searchMatchCount = 0
			const seen: { [Instance]: boolean } = {}
			const function add(instance: Instance): boolean
				if not seen[instance] and shows(instance) then
					seen[instance] = true
					const node = describe(instance, true)
					if node ~= nil then
						table.insert(out, node)
						searchMatched[instance] = true
						searchMatchCount += 1
					end
				end
				return #out >= InstanceTree.SEARCH_LIMIT
			end
			const function isStale(): boolean
				if alive and gen == searchGen then
					return false
				end
				if not alive or not active then
					clearSearchCollection()
				end
				return true
			end
			const function finishSearch(attachCollection: boolean): { ExplorerNode }
				if attachCollection and active then
					attachSearchCollection(text)
				end
				evictSearchIds(seen)
				return out
			end
			const explicitSelector = isSelector(text)
			local selectorOk = false
			if explicitSelector or isClass(text) then
				const ok, found = pcall(function(): any
					return (root :: any):QueryDescendants(text)
				end)
				if isStale() then
					return {}
				end
				if ok then
					selectorOk = true
					if type(found) == "table" then
						for _, instance in found do
							if add(instance) then
								return finishSearch(true)
							end
						end
					end
				end
				if explicitSelector and ok and #out > 0 then
					return finishSearch(true)
				end
			end
			const wanted = string.lower(text)
			const all = getDescendants(root)
			if isStale() then
				return {}
			end
			for index, instance in all do
				if yieldSlices and index % SEARCH_SLICE == 0 then
					-- Yield a frame between scan slices to avoid frame drops on large trees.
					Flux.Clock.wait()
					if isStale() then
						return {}
					end
				end
				if seen[instance] then
					continue
				end
				const okName, name = pcall(readProp, instance, "Name")
				local matched = okName
					and type(name) == "string"
					and string.find(string.lower(name), wanted, 1, true) ~= nil
				if not matched then
					const okClass, className = pcall(readProp, instance, "ClassName")
					matched = okClass
						and type(className) == "string"
						and string.find(lowerClassName(className), wanted, 1, true) ~= nil
				end
				if matched then
					if add(instance) then
						break
					end
				end
			end
			if isStale() then
				return {}
			end
			return finishSearch(selectorOk)
		end

		const function search(query: string): { ExplorerNode }
			return runSearch(query, false)
		end

		const function searchAsync(query: string): { ExplorerNode }
			if Flux.isTracking() then
				error(
					"InstanceTree.searchAsync cannot yield inside a reactive computation (use adapter.search instead)",
					2
				)
			end
			return runSearch(query, true)
		end

		const function request(
			list: { string },
			run: (instances: { Instance }) -> (boolean, string?)
		): (boolean, string?)
			const found = resolve(list)
			if #found == 0 then
				return false, InstanceTree.GONE
			end
			return run(found)
		end

		const rename, move, delete, paste = options.rename, options.move, options.delete, options.paste
		const copyable = options.copyable
		const customSort = options.sort

		const function refresh()
			if not alive or not active then
				return
			end
			flushRoots()
			for _, set in table.clone(watchers) do
				for fire in table.clone(set) do
					if not alive or not active then
						return
					end
					if set[fire] ~= nil then
						const flushFire = watchFlushes[fire]
						if flushFire ~= nil then
							flushFire()
						end
					end
				end
			end
		end

		const pendingForget: { Instance } = {}
		local forgetScheduled = false
		const function flushPendingForget()
			forgetScheduled = false
			if not alive then
				table.clear(pendingForget)
				return
			end
			const batch = table.clone(pendingForget)
			table.clear(pendingForget)
			for i = 1, #batch do
				const descendant = batch[i]
				if
					alive
					and (ids[descendant] ~= nil or listening[descendant] ~= nil)
					and not descendant:IsDescendantOf(root)
				then
					forget(descendant)
				end
			end
		end

		const connections = {
			root.ChildAdded:Connect(function(child: Instance)
				if shows(child) then
					listenInstance(child)
				end
				readRoots()
			end),
			root.ChildRemoved:Connect(function(child: Instance)
				if not isWatchedRow(child) then
					unlistenInstance(child)
				end
				readRoots()
			end),
			root.DescendantRemoving:Connect(function(descendant: Instance)
				if not alive or (ids[descendant] == nil and listening[descendant] == nil) then
					return
				end
				table.insert(pendingForget, descendant)
				if not forgetScheduled then
					forgetScheduled = true
					Flux.Clock.defer(flushPendingForget)
				end
			end),
		}

		const function path(id: string): string?
			const instance = instances[id]
			if instance == nil then
				return nil
			end
			const chain: { string } = {}
			local depth = 0
			local ok, parent: Instance? = pcall(readProp, instance, "Parent")
			if not ok then
				return nil
			end
			while parent ~= nil and parent ~= root do
				const okName, name = pcall(readProp, parent, "Name")
				if not okName or type(name) ~= "string" then
					return nil
				end
				depth += 1
				chain[depth] = name
				const okParent, nextParent: Instance? = pcall(readProp, parent, "Parent")
				if not okParent then
					return nil
				end
				parent = nextParent
			end
			if parent ~= root or depth == 0 then
				return nil
			end
			local lo, hi = 1, depth
			while lo < hi do
				chain[lo], chain[hi] = chain[hi], chain[lo]
				lo += 1
				hi -= 1
			end
			return table.concat(chain, " › ")
		end

		local built: Adapter
		const function destroy()
			if not alive then
				return
			end
			alive = false
			forgetScheduled = false
			table.clear(pendingForget)
			searchGen += 1
			clearSearchCollection()
			activeAdapters[built] = nil
			for _, connection in connections do
				connection:Disconnect()
			end
			for stop in table.clone(watchStops) do
				stop()
			end
			table.clear(watchStops)
			table.clear(rootWatchers)
			table.clear(searchIds)
			for instance in table.clone(ids) do
				forget(instance)
			end
			for instance in table.clone(listening) do
				unlistenInstance(instance)
			end
			table.clear(watchers)
			table.clear(watchFlushes)
			const release: any = if properties ~= nil then properties.Destroy else nil
			if type(release) == "function" then
				(release :: (any) -> ())(properties)
			end
		end
		Flux.cleanup(destroy)

		built = table.freeze({
			roots = roots,
			children = function(id: string): { ExplorerNode }
				const instance = if id == InstanceTree.ROOT then root else instances[id]
				return if instance ~= nil and (instance == root or instance:IsDescendantOf(root))
					then rows(instance)
					else {}
			end,
			search = if options.search ~= false then search else nil,
			searchAsync = if options.search ~= false then searchAsync else nil,
			searchVersion = searchVersion,
			path = path,
			sort = function(a: ExplorerNode, b: ExplorerNode): boolean
				const left, right = instances[a.id], instances[b.id]
				if (left == nil) ~= (right == nil) then
					return left ~= nil
				end
				if customSort ~= nil and left ~= nil and right ~= nil then
					return customSort(left, right)
				end
				const leftName, rightName = lowerOf(a.name), lowerOf(b.name)
				if leftName ~= rightName then
					return leftName < rightName
				end
				const leftOrder = if left ~= nil then (order[left] or math.huge) else math.huge
				const rightOrder = if right ~= nil then (order[right] or math.huge) else math.huge
				if leftOrder ~= rightOrder then
					return leftOrder < rightOrder
				end
				return a.id < b.id
			end,
			hidden = if options.hidden ~= nil
				then function(node: ExplorerNode): boolean
					const instance = instances[node.id]
					return instance ~= nil and (options.hidden :: (Instance) -> boolean)(instance)
				end
				else nil,
			icon = if options.icon ~= nil
				then function(node: ExplorerNode): string?
					const instance = instances[node.id]
					return if instance ~= nil then (options.icon :: (Instance) -> string?)(instance) else nil
				end
				else nil,
			watch = function(id: string, changed: () -> ()): () -> ()
				if not alive then
					return function() end
				end
				if id == InstanceTree.ROOT then
					rootWatchers[changed] = (rootWatchers[changed] or 0) + 1
					local stopped = false
					const function stopRoot()
						if stopped then
							return
						end
						stopped = true
						watchStops[stopRoot] = nil
						const remaining = (rootWatchers[changed] or 1) - 1
						if remaining <= 0 then
							rootWatchers[changed] = nil
						else
							rootWatchers[changed] = remaining
						end
					end
					watchStops[stopRoot] = true
					return stopRoot
				end
				const instance = instances[id]
				if instance == nil or not instance:IsDescendantOf(root) then
					return function() end
				end
				const set = watchers[id] or {}
				watchers[id] = set
				const okKids, children = pcall(instance.GetChildren, instance)
				for _, child in if okKids then children else {} do
					if shows(child) then
						listenInstance(child)
					end
				end
				const fire, cancelFire, flushFire = throttled(changed)
				const added = instance.ChildAdded:Connect(function(child: Instance)
					if shows(child) then
						listenInstance(child)
					end
					fire()
				end)
				const removed = instance.ChildRemoved:Connect(function(child: Instance)
					if not isWatchedRow(child) then
						unlistenInstance(child)
					end
					fire()
				end)
				local stopped = false
				const function stop()
					if stopped then
						return
					end
					stopped = true
					watchStops[stop] = nil
					cancelFire()
					watchFlushes[fire] = nil
					set[fire] = nil
					if next(set) == nil and watchers[id] == set then
						watchers[id] = nil
						if alive then
							const okCurrent, currentChildren = pcall(instance.GetChildren, instance)
							for _, child in if okCurrent then currentChildren else {} do
								if not isWatchedRow(child) then
									unlistenInstance(child)
								end
							end
						end
					end
					added:Disconnect()
					removed:Disconnect()
				end
				watchFlushes[fire] = flushFire
				set[fire] = stop
				watchStops[stop] = true
				return stop
			end,
			rename = if rename ~= nil
				then function(id: string, name: string): (boolean, string?)
					return request({ id }, function(found: { Instance }): (boolean, string?)
						return rename(found[1], name)
					end)
				end
				else nil,
			move = if move ~= nil
				then function(list: { string }, parentId: string): (boolean, string?)
					const parent = if parentId == InstanceTree.ROOT then root else instances[parentId]
					if parent == nil or (parent ~= root and not parent:IsDescendantOf(root)) then
						return false, InstanceTree.GONE
					end
					return request(list, function(found: { Instance }): (boolean, string?)
						return move(found, parent)
					end)
				end
				else nil,
			delete = if delete ~= nil
				then function(list: { string }): (boolean, string?)
					return request(list, delete)
				end
				else nil,
			paste = if paste ~= nil
				then function(list: { string }, targetId: string): (boolean, string?)
					const target = if targetId == InstanceTree.ROOT then root else instances[targetId]
					if target == nil or (target ~= root and not target:IsDescendantOf(root)) then
						return false, InstanceTree.GONE
					end
					return request(list, function(found: { Instance }): (boolean, string?)
						return paste(found, target)
					end)
				end
				else nil,
			copy = if copyable ~= nil
				then function(list: { string }): ({ string }?, string?)
					const kept: { string } = {}
					for _, id in list do
						const instance = instances[id]
						if instance == nil or not instance:IsDescendantOf(root) then
							continue
						end
						const ok, yes = pcall(copyable, instance)
						if ok and yes == true then
							table.insert(kept, id)
						end
					end
					if #kept == 0 then
						return nil, options.copyRefused or "Selection cannot be copied"
					end
					return kept, nil
				end
				else nil,
			onSelect = if options.onSelect ~= nil
				then function(list: { string })
					(options.onSelect :: ({ Instance }) -> ())(resolve(list))
				end
				else nil,
			canEdit = options.canEdit,
			properties = properties,
			instance = lookup,
			id = function(instance: Instance): string?
				return ids[instance]
			end,
			refresh = refresh,
			setActive = function(value: boolean)
				if value == active or not alive then
					return
				end
				active = value
				if value then
					searchVersion:update(function(n)
						return n + 1
					end)
					refresh()
				else
					searchGen += 1
					clearSearchCollection()
				end
			end,
			Destroy = function(_self: any)
				scope:Destroy()
			end,
		})

		const function destroySelf()
			built:Destroy()
		end

		const okDestroying, destroyingSignal = pcall(readProp, root, "Destroying")
		if okDestroying and destroyingSignal ~= nil then
			const hasOnce = type((destroyingSignal :: any).Once) == "function"
			const okOnce, conn = pcall(function()
				return if hasOnce
					then (destroyingSignal :: any):Once(destroySelf)
					else (destroyingSignal :: any):Connect(destroySelf)
			end)
			if okOnce and conn ~= nil then
				table.insert(connections, conn)
			end
		end

		activeAdapters[built] = {
			listenerCount = function(): number
				local total = 0
				for _, list in listening do
					total += #list
				end
				return total
			end,
			hasSearchCollection = function(): boolean
				return searchCollection ~= nil
			end,
		}
		roots:set(rows(root))
		return built
	end)
	return adapter
end

Testing.register("InstanceTree", {
	reset = function()
		collectionFactory = nil
		for adapter in table.clone(activeAdapters) do
			adapter:Destroy()
		end
		table.clear(activeAdapters)
		table.clear(knownClasses)
		table.clear(missClasses)
		missClassCount = 0
		table.clear(lowerNames)
		lowerCount = 0
	end,
	listenerCount = function(adapter: Adapter): number
		const entry = activeAdapters[adapter]
		return if entry ~= nil then entry.listenerCount() else 0
	end,
	hasSearchCollection = function(adapter: Adapter): boolean
		const entry = activeAdapters[adapter]
		return if entry ~= nil then entry.hasSearchCollection() else false
	end,
	setCollectionFactory = function(factory: ((query: string, root: Instance) -> any)?)
		collectionFactory = factory
	end,
})

return table.freeze(InstanceTree)
