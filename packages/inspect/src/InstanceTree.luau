--!strict
--!optimize 2
--[[
Live instance `ExplorerAdapter` over a root `Instance`. Assigns stable ids while instances stay under `root`,
attaches property and leaf-chevron listeners only on root children and actively watched branches, prunes departed
instances via `DescendantRemoving`, and optionally builds or accepts an `InstanceProperties` pane adapter.

```luau
const tree = InstanceTree.adapter({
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
	--[[
	Root `Instance` whose descendants are exposed by the explorer tree.

	[Open Documentation](https://flux.kohl.gg/api/InstanceTree#options)
	]]
	root: Instance,
	--[[
	Filter predicate deciding whether `instance` appears in the tree; all instances are included when omitted.

	[Open Documentation](https://flux.kohl.gg/api/InstanceTree#options)
	]]
	include: ((instance: Instance) -> boolean)?,
	--[[
	Predicate marking matching instances as hidden rows when passed to `ExplorerTypes.arrange`.

	[Open Documentation](https://flux.kohl.gg/api/InstanceTree#options)
	]]
	hidden: ((instance: Instance) -> boolean)?,
	--[[
	Custom sibling comparator (`true` when `a` precedes `b`), overriding default case-insensitive name sorting (with
	discovery-order tie-breaking).

	[Open Documentation](https://flux.kohl.gg/api/InstanceTree#options)
	]]
	sort: ((a: Instance, b: Instance) -> boolean)?,
	--[[
	Optional icon resolver returning a custom asset URI or icon name for `instance`.

	[Open Documentation](https://flux.kohl.gg/api/InstanceTree#options)
	]]
	icon: ((instance: Instance) -> string?)?,
	--[[
	Property names observed on watched rows via `GetPropertyChangedSignal` (defaults to `{ "Name" }`).

	[Open Documentation](https://flux.kohl.gg/api/InstanceTree#options)
	]]
	watch: { string }?,
	--[[
	Enables `search` and `searchAsync` on the adapter (defaults to `true`; set `false` to disable search).

	[Open Documentation](https://flux.kohl.gg/api/InstanceTree#options)
	]]
	search: boolean?,
	--[[
	Throttle interval in seconds for coalescing root and branch refresh callbacks (defaults to `0.2`).

	[Open Documentation](https://flux.kohl.gg/api/InstanceTree#options)
	]]
	interval: number?,
	--[[
	Whether the adapter starts active and attaches `root` listeners immediately (defaults to `true`).
	When `false`, zero engine listeners are attached until `setActive(true)` is called.
	]]
	active: boolean?,
	--[[
	Handler invoked to rename `instance` to `name`, returning `(ok, reason)`.

	[Open Documentation](https://flux.kohl.gg/api/InstanceTree#options)
	]]
	rename: ((instance: Instance, name: string) -> (boolean, string?))?,
	--[[
	Handler invoked to reparent `instances` under `parent`, returning `(ok, reason)`.

	[Open Documentation](https://flux.kohl.gg/api/InstanceTree#options)
	]]
	move: ((instances: { Instance }, parent: Instance) -> (boolean, string?))?,
	--[[
	Handler invoked to delete `instances`, returning `(ok, reason)`.

	[Open Documentation](https://flux.kohl.gg/api/InstanceTree#options)
	]]
	delete: ((instances: { Instance }) -> (boolean, string?))?,
	--[[
	Handler invoked to paste copied `instances` into `target`, returning `(ok, reason)`.

	[Open Documentation](https://flux.kohl.gg/api/InstanceTree#options)
	]]
	paste: ((instances: { Instance }, target: Instance) -> (boolean, string?))?,
	--[[
	Predicate determining which selected instances can be copied; enables `copy` on the adapter when provided.

	[Open Documentation](https://flux.kohl.gg/api/InstanceTree#options)
	]]
	copyable: ((instance: Instance) -> boolean)?,
	--[[
	Error message returned by `copy` when none of the selected instances satisfy `copyable`.

	[Open Documentation](https://flux.kohl.gg/api/InstanceTree#options)
	]]
	copyRefused: string?,
	--[[
	Reactive flag controlling whether tree mutations (`rename`, `move`, `delete`, `paste`) are permitted.
	Inherited by inline `properties` (`true` or `InstanceProperties.TreeOptions`) when `properties.canEdit` is omitted.

	[Open Documentation](https://flux.kohl.gg/api/InstanceTree#options)
	]]
	canEdit: Flux.Reactive<boolean>?,
	--[[
	Callback notified with resolved `Instance` targets whenever explorer selection changes.

	[Open Documentation](https://flux.kohl.gg/api/InstanceTree#options)
	]]
	onSelect: ((instances: { Instance }) -> ())?,
	--[[
	Creates or attaches a paired `PropertyAdapter`: pass `true` for defaults, `InstanceProperties.TreeOptions`, or a custom factory.

	[Open Documentation](https://flux.kohl.gg/api/InstanceTree#options)
	]]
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
export type Adapter = {
	--[[
	Reactive list of top-level explorer nodes beneath `root`.

	[Open Documentation](https://flux.kohl.gg/api/InstanceTree#adapter)
	]]
	read roots: Flux.Node<{ ExplorerNode }>,
	--[[
	Returns child nodes under `id` (or root children when `id == ROOT`).

	[Open Documentation](https://flux.kohl.gg/api/InstanceTree#adapter)
	]]
	read children: (id: string) -> { ExplorerNode },
	--[[
	Searches the tree synchronously for nodes matching `query` (`nil` when `options.search == false`).

	[Open Documentation](https://flux.kohl.gg/api/InstanceTree#adapter)
	]]
	read search: ((query: string) -> { ExplorerNode })?,
	--[[
	Searches the tree asynchronously for nodes matching `query`, yielding between scan slices (`nil` when `options.search == false`).

	[Open Documentation](https://flux.kohl.gg/api/InstanceTree#adapter)
	]]
	read searchAsync: ((query: string) -> { ExplorerNode })?,
	--[[
	Monotonic version node bumped when live search matches change.

	[Open Documentation](https://flux.kohl.gg/api/InstanceTree#adapter)
	]]
	read searchVersion: Flux.Node<number>,
	--[[
	Reparents `ids` under `parentId` (or `root` when `parentId == ROOT`), returning `(ok, reason)`.

	[Open Documentation](https://flux.kohl.gg/api/InstanceTree#adapter)
	]]
	read move: ((ids: { string }, parentId: string) -> (boolean, string?))?,
	--[[
	Renames node `id` to `name`, returning `(ok, reason)`.

	[Open Documentation](https://flux.kohl.gg/api/InstanceTree#adapter)
	]]
	read rename: ((id: string, name: string) -> (boolean, string?))?,
	--[[
	Deletes nodes `ids`, returning `(ok, reason)`.

	[Open Documentation](https://flux.kohl.gg/api/InstanceTree#adapter)
	]]
	read delete: ((ids: { string }) -> (boolean, string?))?,
	--[[
	Pastes `ids` into `targetId` (or `root` when `targetId == ROOT`), returning `(ok, reason)`.

	[Open Documentation](https://flux.kohl.gg/api/InstanceTree#adapter)
	]]
	read paste: ((ids: { string }, targetId: string) -> (boolean, string?))?,
	--[[
	Filters `ids` to copyable nodes, returning `(keptIds, nil)` or `(nil, reason)`.

	[Open Documentation](https://flux.kohl.gg/api/InstanceTree#adapter)
	]]
	read copy: ((ids: { string }) -> ({ string }?, string?))?,
	--[[
	Returns whether `node` should be hidden from normal sibling listings.

	[Open Documentation](https://flux.kohl.gg/api/InstanceTree#adapter)
	]]
	read hidden: ((node: ExplorerNode) -> boolean)?,
	--[[
	Comparator ordering sibling `ExplorerNode` entries.

	[Open Documentation](https://flux.kohl.gg/api/InstanceTree#adapter)
	]]
	read sort: (a: ExplorerNode, b: ExplorerNode) -> boolean,
	--[[
	Returns an optional icon identifier or asset URI for `node`.

	[Open Documentation](https://flux.kohl.gg/api/InstanceTree#adapter)
	]]
	read icon: ((node: ExplorerNode) -> string?)?,
	--[[
	Subscribes to child and watched-property updates under `id`, returning an unsubscribe callback.

	[Open Documentation](https://flux.kohl.gg/api/InstanceTree#adapter)
	]]
	read watch: (id: string, changed: () -> ()) -> () -> (),
	--[[
	Subscribes to incremental child and property deltas under `id`, returning an unsubscribe callback.
	]]
	read watchDelta: (id: string, onDelta: (delta: ExplorerTypes.TreeDelta) -> ()) -> () -> (),
	--[[
	Searches the tree with an optional match limit, slice yielding toggle, and live-collection toggle, returning `(nodes, capped)`.
	]]
	read searchPaged: ((query: string, options: ExplorerTypes.SearchOptions?) -> ({ ExplorerNode }, boolean))?,
	--[[
	Pauses or resumes live search version bumps without tearing down the active query.
	]]
	read setSearchPaused: (paused: boolean) -> (),
	--[[
	Invoked when the selected explorer node `ids` change.

	[Open Documentation](https://flux.kohl.gg/api/InstanceTree#adapter)
	]]
	read onSelect: ((ids: { string }) -> ())?,
	--[[
	Reactive flag controlling whether tree mutations are permitted.

	[Open Documentation](https://flux.kohl.gg/api/InstanceTree#adapter)
	]]
	read canEdit: Flux.Reactive<boolean>?,
	--[[
	Companion `PropertyAdapter` paired with this explorer tree, if any.

	[Open Documentation](https://flux.kohl.gg/api/InstanceTree#adapter)
	]]
	read properties: ExplorerTypes.PropertyAdapter?,
	--[[
	Returns the ancestor breadcrumb string for `id`, or `nil` for direct root children or missing ids.

	[Open Documentation](https://flux.kohl.gg/api/InstanceTree#adapter)
	]]
	read path: (id: string) -> string?,
	--[[
	Resolves an explorer `id` back to its `Instance`, or `nil` if unmapped or removed.

	[Open Documentation](https://flux.kohl.gg/api/InstanceTree#adapter)
	]]
	read instance: (id: string) -> Instance?,
	--[[
	Returns the assigned explorer id for `instance`, or `nil` if it has not been described or is not a descendant of `root`.

	[Open Documentation](https://flux.kohl.gg/api/InstanceTree#adapter)
	]]
	read id: (instance: Instance) -> string?,
	--[[
	Re-reads root children and triggers all active branch watchers immediately.

	[Open Documentation](https://flux.kohl.gg/api/InstanceTree#adapter)
	]]
	read refresh: () -> (),
	--[[
	Suspends or resumes throttled updates, live search collections, and any owned `properties` adapter polling;
	reactivating refreshes `roots` and bumps `searchVersion`.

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
Maximum number of descendant matches returned by `search` and `searchAsync` (`5000`).

[Open Documentation](https://flux.kohl.gg/api/InstanceTree#search-limit)
]]
InstanceTree.SEARCH_LIMIT = 5000

const SEARCH_SLICE = 2000
const SEARCH_TIME_BUDGET = 0.0025
const DELTA_OVERFLOW = 128
const MISS_CLASS_CAP = 64
const LOWER_CAP = 8192

--- @ignore
type ActiveEntry = {
	listenerCount: () -> number,
	rootListenerCount: () -> number,
	hasSearchCollection: () -> boolean,
	searchMatchCount: () -> number,
}

const knownClasses: { [string]: boolean } = {}
const missClasses: { [string]: boolean } = {}
local missClassCount = 0
const lowerNames: { [string]: string } = {}
local lowerCount = 0
local collectionFactory: ((query: string, root: Instance) -> any)? = nil
const activeAdapters: { [Adapter]: ActiveEntry } = setmetatable({} :: any, { __mode = "k" }) :: any

const function readProp(target: any, prop: string): any
	return target[prop]
end

const function getChildrenOf(instance: Instance): { Instance }
	return instance:GetChildren()
end

const function getDescendantsOf(instance: Instance): { Instance }
	return instance:GetDescendants()
end

const function isDescendantOfRaw(instance: Instance, ancestor: Instance): boolean
	return instance:IsDescendantOf(ancestor)
end

const function isDescendantOf(instance: Instance, ancestor: Instance): boolean
	const ok, yes = pcall(isDescendantOfRaw, instance, ancestor)
	return ok and yes == true
end

const function createCollection(cs: any, query: string, root: Instance): any
	return cs:CreateCollection(query, root)
end

const function disconnectRaw(conn: any)
	conn:Disconnect()
end

const function safeDisconnect(conn: any)
	if conn ~= nil then
		const _ok = pcall(disconnectRaw, conn)
	end
end

const function destroyRaw(obj: any)
	obj:Destroy()
end

const function safeDestroy(obj: any)
	if obj ~= nil then
		const _ok = pcall(destroyRaw, obj)
	end
end

const function connectPropChanged(instance: Instance, property: string, fn: () -> ()): RBXScriptConnection
	return instance:GetPropertyChangedSignal(property :: any):Connect(fn)
end

const function connectSignalProp(instance: Instance, signalName: string, fn: (...any) -> ()): RBXScriptConnection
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

const function trim(text: string): string
	const first = string.find(text, "%S")
	if first == nil then
		return ""
	end
	local last = #text
	while last > first do
		const b = string.byte(text, last)
		if b ~= 32 and (b < 9 or b > 13) then
			break
		end
		last -= 1
	end
	return if first == 1 and last == #text then text else string.sub(text, first, last)
end

const function isSelector(text: string): boolean
	return string.find(text, "^[%.#>%[:]") ~= nil
		or string.find(text, "[>%[%]]") ~= nil
		or string.find(text, ",", 1, true) ~= nil
		or string.find(text, "[%w_][%.#][%a_]") ~= nil
		or string.find(text, ":[%a_][%w_%-]*%(") ~= nil
end

const function walkDescendants(container: Instance, out: { Instance })
	const okChildren, children = pcall(getChildrenOf, container)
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
	const okAll, all = pcall(getDescendantsOf, container)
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
		const rawInterval = options.interval
		const interval = if type(rawInterval) == "number"
				and math.isfinite(rawInterval)
				and rawInterval > 0
			then rawInterval
			else 0.2
		const watched = options.watch or { "Name" }
		local alive, active = true, options.active ~= false
		local searchGen = 0
		local searchPaused = false
		local searchDirtyWhilePaused = false
		const watchStops: { [() -> ()]: boolean } = {}

		const ids: { [Instance]: string } = {}
		const instances: { [string]: Instance } = {}
		const order: { [Instance]: number } = {}
		const nodeCache: { [Instance]: ExplorerNode } = {}
		const nodeBranch: { [Instance]: boolean } = {}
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
					const _ok = pcall(Flux.Clock.cancel, deferred)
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

		type DeltaState = {
			full: boolean,
			forceNotify: boolean,
			count: number,
			added: { [Instance]: true },
			removed: { [Instance]: string | true },
			updated: { [Instance]: true },
		}
		type WatchRecord = {
			attach: () -> (),
			detach: () -> (),
		}

		const function newDeltaState(): DeltaState
			return {
				full = false,
				forceNotify = false,
				count = 0,
				added = {},
				removed = {},
				updated = {},
			}
		end

		const function clearDeltaState(delta: DeltaState)
			delta.full = false
			delta.forceNotify = false
			delta.count = 0
			table.clear(delta.added)
			table.clear(delta.removed)
			table.clear(delta.updated)
		end

		const function markDeltaAdded(delta: DeltaState, child: Instance)
			if delta.full then
				return
			end
			if delta.removed[child] then
				delta.removed[child] = nil
				delta.count = math.max(0, delta.count - 1)
				return
			end
			if not delta.added[child] then
				delta.added[child] = true
				delta.count += 1
				if delta.count > DELTA_OVERFLOW then
					delta.full = true
				end
			end
		end

		const function markDeltaRemoved(delta: DeltaState, child: Instance)
			if delta.full then
				return
			end
			if delta.updated[child] then
				delta.updated[child] = nil
				delta.count = math.max(0, delta.count - 1)
			end
			if delta.added[child] then
				delta.added[child] = nil
				delta.count = math.max(0, delta.count - 1)
				return
			end
			if delta.removed[child] == nil then
				const knownId = ids[child]
				delta.removed[child] = if knownId ~= nil then knownId else true
				delta.count += 1
				if delta.count > DELTA_OVERFLOW then
					delta.full = true
				end
			end
		end

		const function markDeltaUpdated(delta: DeltaState, child: Instance, force: boolean?)
			if force then
				delta.forceNotify = true
			end
			if delta.full or delta.added[child] or delta.removed[child] then
				return
			end
			if not delta.updated[child] then
				delta.updated[child] = true
				delta.count += 1
				if delta.count > DELTA_OVERFLOW then
					delta.full = true
				end
			end
		end

		const roots = Flux.signal({} :: { ExplorerNode })
		const rootDelta = newDeltaState()
		const currentRootNodes: { [Instance]: ExplorerNode } = {}
		local rootsInitialized = false
		const watchers: { [string]: { [() -> ()]: () -> () } } = {}
		const deltaWatchers: { [string]: { [(delta: ExplorerTypes.TreeDelta) -> ()]: () -> () } } = {}
		const parentDeltas: { [string]: DeltaState } = {}
		const parentFlushes: { [string]: () -> () } = {}
		const parentSchedules: { [string]: () -> () } = {}
		const parentCancels: { [string]: () -> () } = {}
		const watchedChildren: { [string]: { [Instance]: true } } = {}
		const watchFlushes: { [() -> ()]: () -> () } = {}
		const watchCancels: { [() -> ()]: () -> () } = {}
		const watchRecords: { [WatchRecord]: boolean } = {}
		const rootWatchers: { [() -> ()]: number } = {}
		const rootDeltaWatchers: { [(delta: ExplorerTypes.TreeDelta) -> ()]: number } = {}

		local describe: (instance: Instance, fromSearch: boolean?) -> ExplorerNode?
		const function rows(parent: Instance): { ExplorerNode }
			const out: { ExplorerNode } = {}
			const ok, children = pcall(getChildrenOf, parent)
			for _, child in if ok and type(children) == "table" then children else {} do
				if shows(child) then
					const node = describe(child)
					if node ~= nil then
						table.insert(out, node)
					end
				end
			end
			return out
		end

		const function rebuildRootNodes(): { ExplorerNode }
			const list = rows(root)
			table.clear(currentRootNodes)
			for _, node in list do
				const inst = instances[node.id]
				if inst ~= nil then
					currentRootNodes[inst] = node
				end
			end
			rootsInitialized = true
			return list
		end

		const function notifyRootListeners(delta: ExplorerTypes.TreeDelta)
			for cb in table.clone(rootWatchers) do
				if alive and rootWatchers[cb] then
					const _ok = pcall(cb)
				end
			end
			for cb in table.clone(rootDeltaWatchers) do
				if alive and rootDeltaWatchers[cb] then
					const _ok = pcall(cb, delta)
				end
			end
		end

		const function buildDeltaPayload(
			parentId: string,
			parentInst: Instance,
			delta: DeltaState,
			isRoot: boolean
		): (ExplorerTypes.TreeDelta?, boolean)
			if delta.full or (isRoot and not rootsInitialized) then
				clearDeltaState(delta)
				return {
					parentId = parentId,
					added = {},
					removed = {},
					updated = {},
					full = true,
				},
					true
			end
			const force = delta.forceNotify
			const added: { ExplorerNode } = {}
			const removed: { string } = {}
			const updated: { ExplorerNode } = {}
			local changed = false
			for child in delta.added do
				const okP, parent = pcall(readProp, child, "Parent")
				if okP and parent == parentInst and shows(child) then
					const node = describe(child)
					if node ~= nil then
						if isRoot then
							currentRootNodes[child] = node
						end
						table.insert(added, node)
						changed = true
					end
				end
			end
			for child, captured in delta.removed do
				const oldId = if type(captured) == "string" then captured else ids[child]
				if isRoot and currentRootNodes[child] ~= nil then
					currentRootNodes[child] = nil
					changed = true
				end
				if oldId ~= nil then
					table.insert(removed, oldId)
					changed = true
				end
			end
			for child in delta.updated do
				const okP, parent = pcall(readProp, child, "Parent")
				if okP and parent == parentInst and shows(child) then
					const prev = nodeCache[child]
					const node = describe(child)
					if node ~= nil and (node ~= prev or force) then
						if isRoot then
							currentRootNodes[child] = node
						end
						table.insert(updated, node)
						changed = true
					end
				end
			end
			clearDeltaState(delta)
			if not changed and not force then
				return nil, false
			end
			return {
				parentId = parentId,
				added = added,
				removed = removed,
				updated = updated,
				full = false,
			},
				false
		end

		const readRoots, cancelRoots, flushRoots = throttled(function()
			const payload, isFull = buildDeltaPayload(InstanceTree.ROOT, root, rootDelta, true)
			if payload == nil then
				return
			end
			if isFull then
				roots:set(rebuildRootNodes())
			else
				const nextList: { ExplorerNode } = {}
				for _, node in currentRootNodes do
					table.insert(nextList, node)
				end
				roots:set(nextList)
			end
			notifyRootListeners(payload)
		end)
		Flux.cleanup(cancelRoots)

		const function queueFullRoots()
			rootDelta.full = true
			readRoots()
		end

		const function flushRootsFull()
			rootDelta.full = true
			flushRoots()
		end

		const function scheduleParentDelta(parentId: string)
			const schedule = parentSchedules[parentId]
			if schedule ~= nil then
				schedule()
			end
		end

		const function changedAbove(instance: Instance, force: boolean?)
			if instance == root then
				queueFullRoots()
				return
			end
			const okParent, parent = pcall(readProp, instance, "Parent")
			if not okParent or parent == nil then
				return
			end
			if parent == root then
				markDeltaUpdated(rootDelta, instance, force)
				readRoots()
				return
			end
			const id = ids[parent]
			if id == nil then
				return
			end
			const delta = parentDeltas[id]
			if delta ~= nil then
				markDeltaUpdated(delta, instance, force)
				scheduleParentDelta(id)
			elseif watchers[id] ~= nil then
				for fire in watchers[id] do
					fire()
				end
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
			nodeCache[instance] = nil
			nodeBranch[instance] = nil
			currentRootNodes[instance] = nil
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
				const dset = deltaWatchers[id]
				if dset ~= nil then
					for _, stop in table.clone(dset) do
						stop()
					end
					if deltaWatchers[id] == dset then
						deltaWatchers[id] = nil
					end
				end
				parentDeltas[id] = nil
				parentFlushes[id] = nil
				parentSchedules[id] = nil
				const cancelParent = parentCancels[id]
				if cancelParent ~= nil then
					parentCancels[id] = nil
					cancelParent()
				end
				watchedChildren[id] = nil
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
			return parentId ~= nil and (watchers[parentId] ~= nil or deltaWatchers[parentId] ~= nil)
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

		const function isBranchSafe(instance: Instance): (boolean, boolean)
			return pcall(isBranch, instance)
		end

		-- Attaches property watches and lightweight leaf-chevron watches (`ChildAdded`/`ChildRemoved`) to rows under watched parents.
		const function listenInstance(instance: Instance)
			if listening[instance] ~= nil or not alive or not active then
				return
			end
			const okParent, parent = pcall(readProp, instance, "Parent")
			if not okParent or parent == nil then
				return
			end
			local parentTracked: { [Instance]: true }? = nil
			if parent ~= root then
				const parentId = ids[parent]
				if parentId == nil or (watchers[parentId] == nil and deltaWatchers[parentId] == nil) then
					return
				end
				parentTracked = watchedChildren[parentId]
			end
			const connections: { RBXScriptConnection } = {}
			const function onPropChanged()
				if alive and active then
					changedAbove(instance, true)
				end
			end
			for _, property in watched do
				const ok, conn = pcall(connectPropChanged, instance, property, onPropChanged)
				if ok and conn ~= nil then
					table.insert(connections, conn)
				end
			end
			const okAdded, addedConn = pcall(connectSignalProp, instance, "ChildAdded", function(child: Instance)
				if not alive or not active then
					return
				end
				if nodeBranch[instance] == true then
					return
				end
				if nodeBranch[instance] == nil then
					const okB, hasChild = isBranchSafe(instance)
					if not okB then
						return
					end
					nodeBranch[instance] = hasChild
					if not hasChild then
						return
					end
				elseif child ~= nil and not shows(child) then
					return
				else
					nodeBranch[instance] = true
				end
				changedAbove(instance, false)
			end)
			if okAdded and addedConn ~= nil then
				table.insert(connections, addedConn)
			end
			const okRemoved, removedConn = pcall(connectSignalProp, instance, "ChildRemoved", function()
				if not alive or not active then
					return
				end
				if nodeBranch[instance] == false then
					return
				end
				const okB, hasChild = isBranchSafe(instance)
				if not okB or hasChild then
					if okB then
						nodeBranch[instance] = true
					end
					return
				end
				nodeBranch[instance] = false
				changedAbove(instance, false)
			end)
			if okRemoved and removedConn ~= nil then
				table.insert(connections, removedConn)
			end
			listening[instance] = connections
			if parentTracked ~= nil then
				parentTracked[instance] = true
			end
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
			nodeBranch[instance] = branch
			if active then
				listenInstance(instance)
			end
			const cached = nodeCache[instance]
			if
				cached ~= nil
				and cached.id == id
				and cached.name == name
				and cached.className == className
				and cached.branch == branch
			then
				return cached
			end
			const node: ExplorerNode = { id = id :: string, name = name, className = className, branch = branch }
			nodeCache[instance] = node
			return node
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
				if instance ~= nil and isDescendantOf(instance, root) then
					table.insert(out, instance)
				end
			end
			return out
		end

		const function lookup(id: string): Instance?
			if not alive then
				return nil
			end
			const instance = instances[id]
			return if instance ~= nil and isDescendantOf(instance, root) then instance else nil
		end

		const searchVersion = Flux.signal(0)
		local searchCollection: any = nil
		const searchCollectionConns: { any } = {}
		local searchCollectionQuery: string? = nil
		const searchMatched: { [Instance]: boolean } = {}
		local searchMatchCount = 0
		local activeSearchDelta: { [Instance]: boolean }? = nil
		local activeSearchDeltaGen = 0
		local activeSearchThread: thread? = nil

		const function clearActiveSearchDelta()
			activeSearchDelta = nil
			activeSearchDeltaGen = 0
			activeSearchThread = nil
		end

		const function hasLiveSearchDelta(): boolean
			if activeSearchDelta == nil then
				return false
			end
			if activeSearchThread ~= nil and coroutine.status(activeSearchThread) == "dead" then
				clearActiveSearchDelta()
				return false
			end
			return true
		end

		const bumpSearchVersion, cancelSearchBump = throttled(function()
			searchVersion:update(function(n)
				return n + 1
			end)
		end)
		Flux.cleanup(cancelSearchBump)

		const function teardownSearchCollection()
			for _, conn in searchCollectionConns do
				safeDisconnect(conn)
			end
			table.clear(searchCollectionConns)
			const col = searchCollection
			searchCollection = nil
			searchCollectionQuery = nil
			clearActiveSearchDelta()
			cancelSearchBump()
			safeDestroy(col)
		end

		const function clearSearchCollection()
			teardownSearchCollection()
			table.clear(searchMatched)
			searchMatchCount = 0
		end

		const function attachSearchCollection(
			queryText: string,
			pendingDelta: { [Instance]: boolean }?,
			pendingGen: number?,
			pendingThread: thread?
		)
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
					ok, col = pcall(createCollection, cs, queryText, root)
				end
			end

			if ok and col ~= nil then
				const function handleAdded(instance: Instance)
					if not alive or not active or searchCollection ~= col then
						return
					end
					if hasLiveSearchDelta() then
						const currentDelta = activeSearchDelta
						if currentDelta ~= nil and shows(instance) and activeSearchDelta == currentDelta then
							currentDelta[instance] = true
						end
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
					if searchPaused then
						searchDirtyWhilePaused = true
						return
					end
					bumpSearchVersion()
				end
				const function handleRemoved(instance: Instance)
					if not alive or not active or searchCollection ~= col then
						return
					end
					if hasLiveSearchDelta() then
						const currentDelta = activeSearchDelta
						if currentDelta ~= nil then
							currentDelta[instance] = false
						end
						return
					end
					if searchMatched[instance] then
						searchMatched[instance] = nil
						searchMatchCount = math.max(0, searchMatchCount - 1)
						if searchPaused then
							searchDirtyWhilePaused = true
							return
						end
						bumpSearchVersion()
					end
				end

				const okAdded, addedSig = pcall(readProp, col, "OnAdded")
				const okRemoved, removedSig = pcall(readProp, col, "OnRemoved")
				local addedConnect: any = nil
				if okAdded and addedSig ~= nil then
					const okConnect, fn = pcall(readProp, addedSig, "Connect")
					if okConnect then
						addedConnect = fn
					end
				end
				local removedConnect: any = nil
				if okRemoved and removedSig ~= nil then
					const okConnect, fn = pcall(readProp, removedSig, "Connect")
					if okConnect then
						removedConnect = fn
					end
				end
				if type(addedConnect) == "function" and type(removedConnect) == "function" then
					searchCollection = col
					searchCollectionQuery = queryText
					if pendingDelta ~= nil then
						activeSearchDelta = pendingDelta
						activeSearchDeltaGen = pendingGen or 0
						activeSearchThread = pendingThread
					end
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
				else
					local hasForEach = false
					if type(col) ~= "userdata" then
						const okForEach, forEach = pcall(readProp, col, "ForEach")
						hasForEach = okForEach and type(forEach) == "function"
					end
					if type(col) == "userdata" or hasForEach then
						const colAny: any = col
						searchCollection = col
						searchCollectionQuery = queryText
						if pendingDelta ~= nil then
							activeSearchDelta = pendingDelta
							activeSearchDeltaGen = pendingGen or 0
							activeSearchThread = pendingThread
						end
						const okAssign = pcall(function()
							colAny.OnAdded = handleAdded
							colAny.OnRemoved = handleRemoved
						end)
						if okAssign then
							return
						end
						searchCollection = nil
						searchCollectionQuery = nil
						clearActiveSearchDelta()
					end
				end
			end
			safeDestroy(col)
		end

		local properties: ExplorerTypes.PropertyAdapter? = nil
		local ownedProperties: InstanceProperties.Adapter? = nil
		if options.properties == true then
			const created = InstanceProperties.adapter({ instance = lookup, canEdit = options.canEdit })
			ownedProperties = created
			properties = created
		elseif type(options.properties) == "function" then
			properties = (options.properties :: (instance: (id: string) -> Instance?) -> ExplorerTypes.PropertyAdapter)(
				lookup
			)
		elseif type(options.properties) == "table" then
			const propOptions = table.clone(options.properties :: any)
			propOptions.instance = lookup
			if propOptions.canEdit == nil then
				propOptions.canEdit = options.canEdit
			end
			const created = InstanceProperties.adapter(propOptions)
			ownedProperties = created
			properties = created
		end

		const function runSearch(
			query: string,
			yieldSlices: boolean,
			limitOverride: number?,
			liveOverride: boolean?
		): ({ ExplorerNode }, boolean)
			if not alive then
				return {}, false
			end
			const limit = if type(limitOverride) == "number" and limitOverride > 0
				then math.min(math.floor(limitOverride), InstanceTree.SEARCH_LIMIT)
				else InstanceTree.SEARCH_LIMIT
			const allowLive = liveOverride ~= false and not searchPaused
			searchGen += 1
			const gen = searchGen
			clearActiveSearchDelta()
			const text = trim(query)
			const out: { ExplorerNode } = {}
			if text == "" then
				evictSearchIds(nil)
				clearSearchCollection()
				return out, false
			end
			if searchCollectionQuery ~= text or not allowLive then
				clearSearchCollection()
			end
			const explicitSelector = isSelector(text)
			const selectorCandidate = explicitSelector or isClass(text)
			const function isStale(): boolean
				if alive and gen == searchGen then
					return false
				end
				if activeSearchDeltaGen == gen then
					clearActiveSearchDelta()
				end
				if not alive or not active then
					clearSearchCollection()
					if alive then
						evictSearchIds(nil)
					end
				end
				return true
			end
			local delta: { [Instance]: boolean }? = nil
			if yieldSlices and active and allowLive and selectorCandidate and searchCollection == nil then
				const pendingDelta: { [Instance]: boolean } = {}
				attachSearchCollection(text, pendingDelta, gen, coroutine.running())
				if isStale() then
					return {}, false
				end
				if searchCollection ~= nil then
					delta = pendingDelta
				else
					clearActiveSearchDelta()
				end
			elseif yieldSlices and allowLive and searchCollection ~= nil then
				delta = {}
				activeSearchDelta = delta
				activeSearchDeltaGen = gen
				activeSearchThread = coroutine.running()
			end
			const seen: { [Instance]: boolean } = {}
			const nextMatched: { [Instance]: boolean } = {}
			local nextCount = 0
			local capped = false
			const function add(instance: Instance, skipDescCheck: boolean?): boolean
				if not seen[instance] and (skipDescCheck or isDescendantOf(instance, root)) and shows(instance) then
					if #out >= limit then
						capped = true
						return true
					end
					seen[instance] = true
					const node = describe(instance, true)
					if node ~= nil then
						table.insert(out, node)
						nextMatched[instance] = true
						nextCount += 1
					end
				end
				return false
			end
			local yielded = false
			local sliceStart = os.clock()
			const function staleAfterSlice(index: number): boolean
				if yieldSlices and (index % SEARCH_SLICE == 0 or os.clock() - sliceStart >= SEARCH_TIME_BUDGET) then
					yielded = true
					Flux.Clock.wait()
					sliceStart = os.clock()
					return isStale()
				end
				return false
			end
			const function finishSearch(attachCollection: boolean): ({ ExplorerNode }, boolean)
				if isStale() then
					return {}, false
				end
				if activeSearchDeltaGen == gen then
					clearActiveSearchDelta()
				end
				if yielded or (delta ~= nil and next(delta) ~= nil) then
					-- A previous slice can contain rows removed or unmatched while the search was asleep.
					local kept = 0
					table.clear(nextMatched)
					for _, row in out do
						const instance = lookup(row.id)
						if instance ~= nil and (delta == nil or delta[instance] ~= false) then
							kept += 1
							out[kept] = row
							nextMatched[instance] = true
						end
					end
					nextCount = kept
					for i = #out, kept + 1, -1 do
						out[i] = nil :: any
					end
					-- Reconcile live matches added after the snapshot while yielding.
					if delta ~= nil then
						for instance, added in delta do
							if
								added == true
								and not nextMatched[instance]
								and isDescendantOf(instance, root)
								and shows(instance)
							then
								if nextCount >= limit then
									capped = true
									break
								end
								const node = describe(instance, true)
								if node ~= nil then
									table.insert(out, node)
									nextMatched[instance] = true
									nextCount += 1
								end
							end
						end
					end
				end
				table.clear(searchMatched)
				for instance in nextMatched do
					searchMatched[instance] = true
				end
				searchMatchCount = nextCount
				if attachCollection and allowLive and active then
					attachSearchCollection(text)
				end
				evictSearchIds(nextMatched)
				return out, capped
			end
			local selectorOk = false
			if selectorCandidate then
				const ok, found = pcall(function(): any
					return (root :: any):QueryDescendants(text)
				end)
				if isStale() then
					return {}, false
				end
				if ok then
					selectorOk = true
					if type(found) == "table" then
						for index, instance in found do
							if staleAfterSlice(index) then
								return {}, false
							end
							if add(instance, false) then
								return finishSearch(true)
							end
						end
					end
				else
					if activeSearchDeltaGen == gen then
						clearActiveSearchDelta()
					end
					delta = nil
					clearSearchCollection()
				end
				if explicitSelector and ok and #out > 0 then
					return finishSearch(true)
				end
			end
			const wanted = lowerOf(text)
			const all = getDescendants(root)
			if isStale() then
				return {}, false
			end
			for index, instance in all do
				if staleAfterSlice(index) then
					return {}, false
				end
				if seen[instance] then
					continue
				end
				const okName, name = pcall(readProp, instance, "Name")
				local matched = okName and type(name) == "string" and string.find(lowerOf(name), wanted, 1, true) ~= nil
				if not matched then
					const okClass, className = pcall(readProp, instance, "ClassName")
					matched = okClass
						and type(className) == "string"
						and string.find(lowerClassName(className), wanted, 1, true) ~= nil
				end
				if matched then
					if add(instance, true) then
						break
					end
				end
			end
			if isStale() then
				return {}, false
			end
			return finishSearch(selectorOk)
		end

		const function search(query: string): { ExplorerNode }
			const out = runSearch(query, false)
			return out
		end

		const function searchAsync(query: string): { ExplorerNode }
			if Flux.isTracking() then
				error(
					"[FluxInspect] InstanceTree.searchAsync: cannot yield inside a reactive computation (use adapter.search instead)",
					2
				)
			end
			const out = runSearch(query, true)
			return out
		end

		const function searchPaged(query: string, searchOpts: ExplorerTypes.SearchOptions?): ({ ExplorerNode }, boolean)
			const yieldSlices = if searchOpts ~= nil and searchOpts.yieldSlices ~= nil
				then searchOpts.yieldSlices
				else true
			if yieldSlices and Flux.isTracking() then
				error("[FluxInspect] InstanceTree.searchPaged: cannot yield inside a reactive computation", 2)
			end
			const limit = if searchOpts ~= nil then searchOpts.limit else nil
			const live = if searchOpts ~= nil then searchOpts.live else nil
			return runSearch(query, yieldSlices, limit, live)
		end

		const function resolveTarget(targetId: string): Instance?
			const target = if targetId == InstanceTree.ROOT then root else instances[targetId]
			if target == nil or (target ~= root and not isDescendantOf(target, root)) then
				return nil
			end
			return target
		end

		const function request(
			list: { string },
			run: (instances: { Instance }) -> (boolean, string?)
		): (boolean, string?)
			if not alive then
				return false, InstanceTree.GONE
			end
			const canEdit = options.canEdit
			if canEdit ~= nil then
				const ok, allowed = pcall(Flux.raw, canEdit)
				if not ok or not allowed then
					return false, "Editing is disabled"
				end
				if not alive then
					return false, InstanceTree.GONE
				end
			end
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
			const _okRoots = pcall(flushRootsFull)
			for id, flushParent in table.clone(parentFlushes) do
				if not alive or not active then
					return
				end
				if deltaWatchers[id] ~= nil then
					const delta = parentDeltas[id]
					if delta ~= nil then
						delta.full = true
					end
					const _okParent = pcall(flushParent)
				end
			end
			for _, set in table.clone(watchers) do
				for fire in table.clone(set) do
					if not alive or not active then
						return
					end
					if set[fire] ~= nil then
						const flushFire = watchFlushes[fire]
						if flushFire ~= nil then
							const _okWatch = pcall(flushFire)
						end
					end
				end
			end
		end

		const pendingForget: { Instance } = {}
		local forgetScheduled = false
		const function flushPendingForget()
			forgetScheduled = false
			if not alive or not active then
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
					and not isDescendantOf(descendant, root)
				then
					forget(descendant)
				end
			end
		end

		const rootConnections: { RBXScriptConnection } = {}
		local destroyingConn: RBXScriptConnection? = nil

		const function detachRootConnections()
			for i = #rootConnections, 1, -1 do
				safeDisconnect(rootConnections[i])
				rootConnections[i] = nil :: any
			end
		end

		const function attachRootConnections()
			if not alive or not active or #rootConnections > 0 then
				return
			end
			table.insert(
				rootConnections,
				root.ChildAdded:Connect(function(child: Instance)
					if not alive or not active then
						return
					end
					if shows(child) then
						listenInstance(child)
						markDeltaAdded(rootDelta, child)
						readRoots()
					end
				end)
			)
			table.insert(
				rootConnections,
				root.ChildRemoved:Connect(function(child: Instance)
					if not alive or not active then
						return
					end
					if not isWatchedRow(child) then
						unlistenInstance(child)
					end
					if currentRootNodes[child] ~= nil or ids[child] ~= nil then
						markDeltaRemoved(rootDelta, child)
						readRoots()
					end
				end)
			)
			table.insert(
				rootConnections,
				root.DescendantRemoving:Connect(function(descendant: Instance)
					if not alive or not active or (ids[descendant] == nil and listening[descendant] == nil) then
						return
					end
					table.insert(pendingForget, descendant)
					if not forgetScheduled then
						forgetScheduled = true
						Flux.Clock.defer(flushPendingForget)
					end
				end)
			)
		end

		const function ensureParentChannel(id: string, instance: Instance): (DeltaState, () -> (), () -> ())
			const existingDelta = parentDeltas[id]
			if existingDelta ~= nil then
				return existingDelta, parentSchedules[id], parentFlushes[id]
			end
			const delta = newDeltaState()
			parentDeltas[id] = delta
			const schedule, cancel, flush = throttled(function()
				const payload = buildDeltaPayload(id, instance, delta, false)
				if payload == nil then
					return
				end
				const dset = deltaWatchers[id]
				if dset ~= nil then
					for cb in table.clone(dset) do
						if alive and dset[cb] ~= nil then
							const _ok = pcall(cb, payload)
						end
					end
				end
				const wset = watchers[id]
				if wset ~= nil then
					for fire in table.clone(wset) do
						if alive and wset[fire] ~= nil then
							const _ok = pcall(fire)
						end
					end
				end
			end)
			parentSchedules[id] = schedule
			parentCancels[id] = cancel
			parentFlushes[id] = flush
			return delta, schedule, flush
		end

		const function releaseParentChannelIfEmpty(id: string)
			if watchers[id] ~= nil or deltaWatchers[id] ~= nil then
				return
			end
			parentDeltas[id] = nil
			parentSchedules[id] = nil
			parentFlushes[id] = nil
			const cancel = parentCancels[id]
			if cancel ~= nil then
				parentCancels[id] = nil
				cancel()
			end
		end

		const function watchBranch(
			id: string,
			instance: Instance,
			onLegacy: (() -> ())?,
			onDelta: ((delta: ExplorerTypes.TreeDelta) -> ())?
		): () -> ()
			const delta, scheduleDelta = ensureParentChannel(id, instance)
			local fire: (() -> ())? = nil
			local cancelFire: (() -> ())? = nil
			local flushFire: (() -> ())? = nil
			if onLegacy ~= nil then
				fire, cancelFire, flushFire = throttled(onLegacy)
			end
			local stopped = false
			local addedConn: RBXScriptConnection? = nil
			local removedConn: RBXScriptConnection? = nil

			const function detach()
				if addedConn ~= nil then
					safeDisconnect(addedConn)
					addedConn = nil
				end
				if removedConn ~= nil then
					safeDisconnect(removedConn)
					removedConn = nil
				end
				const cancelFn: any = cancelFire
				if cancelFn ~= nil then
					(cancelFn :: () -> ())()
				end
			end

			const function attach(): boolean
				if stopped or not alive or not active or addedConn ~= nil then
					return true
				end
				const okAdded, added = pcall(function(): RBXScriptConnection
					return instance.ChildAdded:Connect(function(child: Instance)
						if stopped or not alive or not active then
							return
						end
						if shows(child) then
							const currentTracked = watchedChildren[id]
							if currentTracked ~= nil then
								currentTracked[child] = true
							end
							listenInstance(child)
							markDeltaAdded(delta, child)
							scheduleDelta()
						end
					end)
				end)
				if not okAdded or added == nil then
					return false
				end
				const okRemoved, removed = pcall(function(): RBXScriptConnection
					return instance.ChildRemoved:Connect(function(child: Instance)
						if stopped or not alive or not active then
							return
						end
						const okParent, parent = pcall(readProp, child, "Parent")
						if not okParent or parent ~= instance then
							const currentTracked = watchedChildren[id]
							if currentTracked ~= nil then
								currentTracked[child] = nil
							end
						end
						if not isWatchedRow(child) then
							unlistenInstance(child)
						end
						markDeltaRemoved(delta, child)
						scheduleDelta()
					end)
				end)
				if not okRemoved or removed == nil or not alive then
					safeDisconnect(added)
					if okRemoved then
						safeDisconnect(removed)
					end
					return false
				end
				addedConn = added
				removedConn = removed
				const tracked = watchedChildren[id] or {}
				watchedChildren[id] = tracked
				const okKids, children = pcall(getChildrenOf, instance)
				for _, child in if okKids and type(children) == "table" then children else {} do
					if shows(child) then
						tracked[child] = true
						listenInstance(child)
					end
				end
				return true
			end

			const wset = if fire ~= nil then (watchers[id] or {}) else nil
			if wset ~= nil then
				watchers[id] = wset
			end
			const dset = if onDelta ~= nil then (deltaWatchers[id] or {}) else nil
			if dset ~= nil then
				deltaWatchers[id] = dset
			end
			if watchedChildren[id] == nil then
				watchedChildren[id] = {}
			end

			const record: WatchRecord = {
				attach = function()
					attach()
				end,
				detach = detach,
			}

			if active then
				if not attach() then
					stopped = true
					detach()
					if wset ~= nil and next(wset) == nil and watchers[id] == wset then
						watchers[id] = nil
					end
					if dset ~= nil and next(dset) == nil and deltaWatchers[id] == dset then
						deltaWatchers[id] = nil
					end
					if watchers[id] == nil and deltaWatchers[id] == nil then
						watchedChildren[id] = nil
						releaseParentChannelIfEmpty(id)
					end
					return function() end
				end
			end

			const function stop()
				if stopped then
					return
				end
				stopped = true
				watchStops[stop] = nil
				watchRecords[record] = nil
				detach()
				if fire ~= nil and wset ~= nil then
					watchFlushes[fire] = nil
					watchCancels[fire] = nil
					wset[fire] = nil :: any
					if next(wset) == nil and watchers[id] == wset then
						watchers[id] = nil
					end
				end
				if onDelta ~= nil and dset ~= nil then
					dset[onDelta] = nil :: any
					if next(dset) == nil and deltaWatchers[id] == dset then
						deltaWatchers[id] = nil
					end
				end
				if watchers[id] == nil and deltaWatchers[id] == nil then
					const trackedChildren = watchedChildren[id]
					watchedChildren[id] = nil
					if alive and active then
						const function releaseChild(child: Instance)
							const okParent, parent = pcall(readProp, child, "Parent")
							if okParent and parent ~= nil then
								if parent == root then
									return
								end
								const parentId = ids[parent]
								if
									parentId ~= nil and (watchers[parentId] ~= nil or deltaWatchers[parentId] ~= nil)
								then
									const parentTracked = watchedChildren[parentId]
									if parentTracked ~= nil then
										parentTracked[child] = true
									end
									return
								end
							end
							unlistenInstance(child)
						end
						if trackedChildren ~= nil then
							for child in trackedChildren do
								releaseChild(child)
							end
						end
					end
					if trackedChildren ~= nil then
						table.clear(trackedChildren)
					end
					releaseParentChannelIfEmpty(id)
				end
			end

			if fire ~= nil and flushFire ~= nil and cancelFire ~= nil and wset ~= nil then
				watchFlushes[fire] = flushFire
				watchCancels[fire] = cancelFire
				wset[fire] = stop
			end
			if onDelta ~= nil and dset ~= nil then
				dset[onDelta] = stop
			end
			watchStops[stop] = true
			watchRecords[record] = true
			return stop
		end

		const function path(id: string): string?
			const instance = lookup(id)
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
			detachRootConnections()
			safeDisconnect(destroyingConn)
			destroyingConn = nil
			for stop in table.clone(watchStops) do
				stop()
			end
			table.clear(watchStops)
			table.clear(watchRecords)
			table.clear(rootWatchers)
			table.clear(rootDeltaWatchers)
			table.clear(currentRootNodes)
			table.clear(searchIds)
			for instance in table.clone(ids) do
				forget(instance)
			end
			for instance in table.clone(listening) do
				unlistenInstance(instance)
			end
			table.clear(watchers)
			table.clear(deltaWatchers)
			table.clear(parentDeltas)
			table.clear(parentSchedules)
			table.clear(parentFlushes)
			table.clear(parentCancels)
			table.clear(watchedChildren)
			table.clear(watchFlushes)
			table.clear(watchCancels)
			const release: any = if properties ~= nil then properties.Destroy else nil
			if type(release) == "function" then
				(release :: (any) -> ())(properties)
			end
		end
		Flux.cleanup(destroy)

		built = table.freeze({
			roots = roots,
			children = function(id: string): { ExplorerNode }
				if not alive then
					return {}
				end
				const instance = if id == InstanceTree.ROOT then root else instances[id]
				return if instance ~= nil and (instance == root or isDescendantOf(instance, root))
					then rows(instance)
					else {}
			end,
			search = if options.search ~= false then search else nil,
			searchAsync = if options.search ~= false then searchAsync else nil,
			searchPaged = if options.search ~= false then searchPaged else nil,
			searchVersion = searchVersion,
			setSearchPaused = function(paused: boolean)
				if paused == searchPaused or not alive then
					return
				end
				searchPaused = paused
				if not paused and searchDirtyWhilePaused then
					searchDirtyWhilePaused = false
					bumpSearchVersion()
				end
			end,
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
					const instance = lookup(node.id)
					return instance ~= nil and (options.hidden :: (Instance) -> boolean)(instance)
				end
				else nil,
			icon = if options.icon ~= nil
				then function(node: ExplorerNode): string?
					const instance = lookup(node.id)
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
				if instance == nil or not isDescendantOf(instance, root) then
					return function() end
				end
				return watchBranch(id, instance, changed, nil)
			end,
			watchDelta = function(id: string, onDelta: (delta: ExplorerTypes.TreeDelta) -> ()): () -> ()
				if not alive then
					return function() end
				end
				if id == InstanceTree.ROOT then
					rootDeltaWatchers[onDelta] = (rootDeltaWatchers[onDelta] or 0) + 1
					local stopped = false
					const function stopRoot()
						if stopped then
							return
						end
						stopped = true
						watchStops[stopRoot] = nil
						const remaining = (rootDeltaWatchers[onDelta] or 1) - 1
						if remaining <= 0 then
							rootDeltaWatchers[onDelta] = nil
						else
							rootDeltaWatchers[onDelta] = remaining
						end
					end
					watchStops[stopRoot] = true
					return stopRoot
				end
				const instance = instances[id]
				if instance == nil or not isDescendantOf(instance, root) then
					return function() end
				end
				return watchBranch(id, instance, nil, onDelta)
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
					return request(list, function(found: { Instance }): (boolean, string?)
						const parent = resolveTarget(parentId)
						if parent == nil then
							return false, InstanceTree.GONE
						end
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
					return request(list, function(found: { Instance }): (boolean, string?)
						const target = resolveTarget(targetId)
						if target == nil then
							return false, InstanceTree.GONE
						end
						return paste(found, target)
					end)
				end
				else nil,
			copy = if copyable ~= nil
				then function(list: { string }): ({ string }?, string?)
					if not alive then
						return nil, InstanceTree.GONE
					end
					const kept: { string } = {}
					for _, id in list do
						const instance = instances[id]
						if instance == nil or not isDescendantOf(instance, root) then
							continue
						end
						const ok, yes = pcall(copyable, instance)
						if not alive then
							return nil, InstanceTree.GONE
						end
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
					if not alive then
						return
					end
					(options.onSelect :: ({ Instance }) -> ())(resolve(list))
				end
				else nil,
			canEdit = options.canEdit,
			properties = properties,
			instance = lookup,
			id = function(instance: Instance): string?
				return if alive and ids[instance] ~= nil and isDescendantOf(instance, root) then ids[instance] else nil
			end,
			refresh = refresh,
			setActive = function(value: boolean)
				if value == active or not alive then
					return
				end
				active = value
				if ownedProperties ~= nil then
					ownedProperties.setActive(value)
				end
				if value then
					attachRootConnections()
					for record in table.clone(watchRecords) do
						record.attach()
					end
					searchVersion:update(function(n)
						return n + 1
					end)
					refresh()
				else
					searchGen += 1
					detachRootConnections()
					for record in table.clone(watchRecords) do
						record.detach()
					end
					for instance in table.clone(listening) do
						unlistenInstance(instance)
					end
					cancelRoots()
					for _, cancelParent in parentCancels do
						cancelParent()
					end
					for _, cancelFire in watchCancels do
						cancelFire()
					end
					forgetScheduled = false
					table.clear(pendingForget)
					clearSearchCollection()
					evictSearchIds(nil)
				end
			end,
			Destroy = function(_self: unknown)
				scope:Destroy()
			end,
		})

		const function destroySelf()
			built:Destroy()
		end

		const okDestroying, destroyingSignal = pcall(readProp, root, "Destroying")
		if okDestroying and destroyingSignal ~= nil then
			const okOnce, conn = pcall(function()
				return if type((destroyingSignal :: any).Once) == "function"
					then (destroyingSignal :: any):Once(destroySelf)
					else (destroyingSignal :: any):Connect(destroySelf)
			end)
			if okOnce and conn ~= nil then
				destroyingConn = conn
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
			rootListenerCount = function(): number
				return #rootConnections
			end,
			hasSearchCollection = function(): boolean
				return searchCollection ~= nil
			end,
			searchMatchCount = function(): number
				return searchMatchCount
			end,
		}
		if active then
			attachRootConnections()
			roots:set(rebuildRootNodes())
		end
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
	rootListenerCount = function(adapter: Adapter): number
		const entry = activeAdapters[adapter]
		return if entry ~= nil then entry.rootListenerCount() else 0
	end,
	hasSearchCollection = function(adapter: Adapter): boolean
		const entry = activeAdapters[adapter]
		return if entry ~= nil then entry.hasSearchCollection() else false
	end,
	searchMatchCount = function(adapter: Adapter): number
		const entry = activeAdapters[adapter]
		return if entry ~= nil then entry.searchMatchCount() else 0
	end,
	setCollectionFactory = function(factory: ((query: string, root: Instance) -> any)?)
		collectionFactory = factory
	end,
})

return table.freeze(InstanceTree)
