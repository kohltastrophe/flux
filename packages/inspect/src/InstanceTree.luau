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

const ExplorerTypes = require("./ExplorerTypes")
const Flux = require("./Flux")
const InstanceProperties = require("./InstanceProperties")
const Internal = require("./Internal")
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
	Runs when an instance is added and when a watched property of its row changes. An excluded instance has no
	listeners, so a change that would include it shows up on the next read or `refresh()`.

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

	[Open Documentation](https://flux.kohl.gg/api/InstanceTree#options)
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
	Searches the tree synchronously for nodes matching `query`, returning `(nodes, capped)`. Missing at runtime when
	`options.search` is `false`.

	[Open Documentation](https://flux.kohl.gg/api/InstanceTree#adapter)
	]]
	read search: (query: string, options: ExplorerTypes.SearchOptions?) -> ({ ExplorerNode }, boolean),
	--[[
	Searches the tree for nodes matching `query`, yielding every 2,000 rows or 2.5 ms, and returns `(nodes, capped)`. A newer
	search makes this one return `({}, false)`. Throws inside an effect or computed, which can't yield. Missing at runtime
	when `options.search` is `false`.

	[Open Documentation](https://flux.kohl.gg/api/InstanceTree#adapter)
	]]
	read searchAsync: (query: string, options: ExplorerTypes.SearchOptions?) -> ({ ExplorerNode }, boolean),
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

	[Open Documentation](https://flux.kohl.gg/api/InstanceTree#adapter)
	]]
	read watchDelta: (id: string, onDelta: (delta: ExplorerTypes.TreeDelta) -> ()) -> () -> (),
	--[[
	Pauses or resumes live search version bumps without tearing down the active query. Resuming bumps `searchVersion`
	once if the matches changed, or if a search ran, during the pause.

	[Open Documentation](https://flux.kohl.gg/api/InstanceTree#adapter)
	]]
	read setSearchPaused: (paused: boolean) -> (),
	--[[
	Records `ids` as the selection and passes their instances to `options.onSelect`. Selected ids found only by a search
	stay valid after the search is cleared, so their property watches keep running.

	[Open Documentation](https://flux.kohl.gg/api/InstanceTree#adapter)
	]]
	read onSelect: (ids: { string }) -> (),
	--[[
	Reactive flag controlling whether tree mutations are permitted.

	[Open Documentation](https://flux.kohl.gg/api/InstanceTree#adapter)
	]]
	read canEdit: Flux.Reactive<boolean>?,
	--[[
	Property adapter paired with this tree, or `nil` when `options.properties` was omitted. A custom factory's result is
	passed through as is, so any optional `PropertyAdapter` method it leaves out is `nil` here.

	[Open Documentation](https://flux.kohl.gg/api/InstanceTree#adapter)
	]]
	read properties: InstanceProperties.Adapter?,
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

const readProp = Internal.readProp
const safeDestroy = Internal.safeDestroy
const trim = Internal.trim

const function getChildrenOf(instance: Instance): { Instance }
	return instance:GetChildren()
end

const function readNameAndClass(instance: Instance): (string, string)
	return instance.Name, instance.ClassName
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

type DeltaState = {
	full: boolean,
	forceNotify: boolean,
	count: number,
	added: { [Instance]: true },
	removed: { [string]: Instance },
	updated: { [Instance]: true },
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

const function bumpDeltaCount(delta: DeltaState)
	delta.count += 1
	if delta.count > DELTA_OVERFLOW then
		delta.full = true
	end
end

const function markDeltaAdded(delta: DeltaState, child: Instance, id: string?)
	if delta.full or delta.added[child] then
		return
	end
	if id ~= nil and delta.removed[id] ~= nil then
		-- Watchers still have this row, but it may have changed while it was detached and nothing listened.
		delta.removed[id] = nil
		delta.updated[child] = true
		return
	end
	delta.added[child] = true
	bumpDeltaCount(delta)
end

const function markDeltaRemoved(delta: DeltaState, child: Instance, id: string?)
	if delta.full then
		return
	end
	if delta.updated[child] then
		delta.updated[child] = nil
		delta.count = math.max(0, delta.count - 1)
	end
	if id == nil then
		-- Nothing has read this child, so its add and its remove cancel out.
		if delta.added[child] then
			delta.added[child] = nil
			delta.count = math.max(0, delta.count - 1)
		end
		return
	end
	if delta.removed[id] == nil then
		delta.removed[id] = child
		bumpDeltaCount(delta)
	end
end

const function markDeltaUpdated(delta: DeltaState, child: Instance, force: boolean?)
	if force then
		delta.forceNotify = true
	end
	if delta.full or delta.added[child] then
		return
	end
	if not delta.updated[child] then
		delta.updated[child] = true
		bumpDeltaCount(delta)
	end
end

const function createThrottled(isRunning: () -> boolean, interval: number, fn: () -> ()): (() -> (), () -> (), () -> ())
	local pending, last = false, -math.huge
	local deferred: thread? = nil
	const function run()
		deferred = nil
		pending = false
		if isRunning() then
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
		if isRunning() then
			last = Flux.Clock.now()
			fn()
		end
	end
	return function()
		if pending or not isRunning() then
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

const function buildPath(instance: Instance, root: Instance): string?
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
		const interval = Internal.positiveFinite(options.interval, 0.2)
		const watched = options.watch or { "Name" }
		local alive, active = true, options.active ~= false
		local searchGen = 0
		local searchPaused = false
		local searchDirtyWhilePaused = false
		const watchStops: { [() -> ()]: boolean } = {}
		const function isRunning(): boolean
			return alive and active
		end
		const function throttled(fn: () -> ()): (() -> (), () -> (), () -> ())
			return createThrottled(isRunning, interval, fn)
		end

		const ids: { [Instance]: string } = {}
		const instances: { [string]: Instance } = {}
		const order: { [Instance]: number } = {}
		const nodeCache: { [Instance]: ExplorerNode } = {}
		const nodeBranch: { [Instance]: boolean } = {}
		const searchIds: { [Instance]: boolean } = {}
		const selected: { [Instance]: boolean } = {}
		const listening: { [Instance]: { RBXScriptConnection } } = {}
		local count = 0

		const function shows(instance: Instance): boolean
			if include == nil then
				return true
			end
			const ok, yes = pcall(include, instance)
			return ok and yes == true
		end

		type ParentChannel = {
			instance: Instance,
			delta: DeltaState,
			schedule: () -> (),
			cancel: () -> (),
			flush: () -> (),
			watchers: { [() -> ()]: () -> () },
			deltas: { [() -> ()]: (delta: ExplorerTypes.TreeDelta) -> () },
			children: { [Instance]: true },
			addedConn: RBXScriptConnection?,
			removedConn: RBXScriptConnection?,
		}

		const roots = Flux.signal({} :: { ExplorerNode })
		const rootDelta = newDeltaState()
		const currentRootNodes: { [Instance]: ExplorerNode } = {}
		local rootsInitialized = false
		const channels: { [string]: ParentChannel } = {}
		const watchFlushes: { [() -> ()]: () -> () } = {}
		const watchCancels: { [() -> ()]: () -> () } = {}
		-- Keyed by each registration's stop function, so one callback can watch more than once.
		const rootWatchers: { [() -> ()]: () -> () } = {}
		const rootDeltaWatchers: { [() -> ()]: (delta: ExplorerTypes.TreeDelta) -> () } = {}

		local describe: (instance: Instance, fromSearch: boolean?) -> ExplorerNode?
		local forget: (instance: Instance) -> ()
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
			for stop, changed in table.clone(rootWatchers) do
				if alive and rootWatchers[stop] ~= nil then
					const _ok = pcall(changed)
				end
			end
			for stop, onDelta in table.clone(rootDeltaWatchers) do
				if alive and rootDeltaWatchers[stop] ~= nil then
					const _ok = pcall(onDelta, delta)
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
			-- Removals go first: a child that came back with a new id is both removed and added.
			for id, child in delta.removed do
				if isRoot then
					currentRootNodes[child] = nil
				end
				table.insert(removed, id)
				changed = true
			end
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
			for child in delta.updated do
				const okP, parent = pcall(readProp, child, "Parent")
				if not okP or parent ~= parentInst then
					continue
				end
				if not shows(child) then
					const id = ids[child]
					if id ~= nil then
						table.insert(removed, id)
						changed = true
					end
					-- Drops the listeners too, so a later rename can't update a row that watchers no longer have.
					forget(child)
					continue
				end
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
			const channel = if id ~= nil then channels[id] else nil
			if channel ~= nil then
				markDeltaUpdated(channel.delta, instance, force)
				channel.schedule()
			end
		end

		const function unlistenInstance(instance: Instance)
			nodeBranch[instance] = nil
			const connections = listening[instance]
			if connections == nil then
				return
			end
			listening[instance] = nil
			for _, connection in connections do
				connection:Disconnect()
			end
		end

		function forget(instance: Instance)
			unlistenInstance(instance)
			searchIds[instance] = nil
			selected[instance] = nil
			nodeCache[instance] = nil
			currentRootNodes[instance] = nil
			const id = ids[instance]
			if id ~= nil then
				ids[instance] = nil
				instances[id] = nil
				const channel = channels[id]
				if channel ~= nil then
					channels[id] = nil
					safeDisconnect(channel.addedConn)
					channel.addedConn = nil
					safeDisconnect(channel.removedConn)
					channel.removedConn = nil
					channel.cancel()
					for _, stop in table.clone(channel.watchers) do
						stop()
					end
					for stop in table.clone(channel.deltas) do
						stop()
					end
				end
			end
			order[instance] = nil
		end

		const function watchedParentId(instance: Instance): (string?, boolean)
			const okParent, parent = pcall(readProp, instance, "Parent")
			if not okParent or parent == nil then
				return nil, false
			elseif parent == root then
				return nil, true
			end
			const parentId = ids[parent]
			return if parentId ~= nil and channels[parentId] ~= nil then parentId else nil, false
		end

		const function isWatchedRow(instance: Instance): boolean
			const parentId, isRootChild = watchedParentId(instance)
			return isRootChild or parentId ~= nil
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

		-- With `include`, telling whether a row still has a child to show means walking its children. Waiting for the
		-- deferred step does that once for a cleared folder instead of once per child.
		const lostChild: { [Instance]: true } = {}
		const function recheckBranches()
			const batch = table.clone(lostChild)
			table.clear(lostChild)
			for instance in batch do
				if not alive or not active then
					return
				end
				if listening[instance] == nil then
					continue
				end
				const ok, hasChild = isBranchSafe(instance)
				if ok then
					nodeBranch[instance] = hasChild
					if not hasChild then
						changedAbove(instance, false)
					end
				end
			end
		end

		-- Attaches property watches and lightweight leaf-chevron watches (`ChildAdded`/`ChildRemoved`) to rows under watched parents.
		const function listenInstance(instance: Instance)
			if listening[instance] ~= nil or not alive or not active then
				return
			end
			const parentId, isRootChild = watchedParentId(instance)
			local parentTracked: { [Instance]: true }? = nil
			if not isRootChild then
				if parentId == nil then
					return
				end
				parentTracked = channels[parentId].children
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
				if next(lostChild) == nil then
					Flux.Clock.defer(recheckBranches)
				end
				lostChild[instance] = true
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
				if selected[instance] or (keep ~= nil and keep[instance]) then
					continue
				end
				const id = ids[instance]
				if id == nil then
					searchIds[instance] = nil
				elseif not isWatchedRow(instance) and channels[id] == nil and listening[instance] == nil then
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
		local searchCollectionQuery: string? = nil
		const searchMatched: { [Instance]: boolean } = {}
		local searchMatchCount = 0
		local searchLimit = InstanceTree.SEARCH_LIMIT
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
					if searchMatched[instance] or not shows(instance) or searchMatchCount >= searchLimit then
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

				searchCollection = col
				searchCollectionQuery = queryText
				if pendingDelta ~= nil then
					activeSearchDelta = pendingDelta
					activeSearchDeltaGen = pendingGen or 0
					activeSearchThread = pendingThread
				end
				const okAssign = pcall(function()
					col.OnAdded = handleAdded
					col.OnRemoved = handleRemoved
				end)
				if not okAssign then
					teardownSearchCollection()
				end
			end
		end

		local properties: ExplorerTypes.PropertyAdapter? = nil
		local ownedProperties: InstanceProperties.Adapter? = nil
		if options.properties == true or type(options.properties) == "table" then
			const propOptions = if options.properties == true then {} else table.clone(options.properties :: any)
			propOptions.instance = lookup
			if propOptions.canEdit == nil then
				propOptions.canEdit = options.canEdit
			end
			const created = InstanceProperties.adapter(propOptions)
			created.setActive(active)
			ownedProperties = created
			properties = created
		elseif type(options.properties) == "function" then
			properties = (options.properties :: (instance: (id: string) -> Instance?) -> ExplorerTypes.PropertyAdapter)(
				lookup
			)
		end

		const function runSearch(
			query: string,
			yieldSlices: boolean,
			searchOpts: ExplorerTypes.SearchOptions?
		): ({ ExplorerNode }, boolean)
			if not alive then
				return {}, false
			end
			const limitOverride = if searchOpts ~= nil then searchOpts.limit else nil
			const limit = if type(limitOverride) == "number" and limitOverride > 0
				then math.min(math.floor(limitOverride), InstanceTree.SEARCH_LIMIT)
				else InstanceTree.SEARCH_LIMIT
			const wantsLive = searchOpts == nil or searchOpts.live ~= false
			const allowLive = wantsLive and not searchPaused
			searchDirtyWhilePaused = false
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
				searchLimit = limit
				if attachCollection and wantsLive and active then
					if searchPaused then
						searchDirtyWhilePaused = searchCollection == nil
					else
						attachSearchCollection(text)
					end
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
				local ok, name, className = pcall(readNameAndClass, instance)
				if not ok then
					ok, name = pcall(readProp, instance, "Name")
					className = nil
				end
				const matched = ok
					and (
						string.find(lowerOf(name), wanted, 1, true) ~= nil
						or (className ~= nil and string.find(lowerOf(className), wanted, 1, true) ~= nil)
					)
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

		const function search(query: string, searchOpts: ExplorerTypes.SearchOptions?): ({ ExplorerNode }, boolean)
			return runSearch(query, false, searchOpts)
		end

		const function searchAsync(query: string, searchOpts: ExplorerTypes.SearchOptions?): ({ ExplorerNode }, boolean)
			if Flux.isTracking() then
				error(
					"[FluxInspect] InstanceTree.searchAsync: cannot yield inside a reactive computation (use adapter.search instead)",
					2
				)
			end
			return runSearch(query, true, searchOpts)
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
			const denied = Internal.checkCanEdit(options.canEdit, function()
				return alive
			end, InstanceTree.GONE)
			if denied ~= nil then
				return false, denied
			end
			const found = resolve(list)
			if #found == 0 then
				return false, InstanceTree.GONE
			end
			return run(found)
		end

		const rename, move, delete, paste = options.rename, options.move, options.delete, options.paste
		const copyable = options.copyable
		const customSort, onSelect = options.sort, options.onSelect

		const function refresh()
			if not alive or not active then
				return
			end
			const _okRoots = pcall(flushRootsFull)
			for _, channel in table.clone(channels) do
				if not alive or not active then
					return
				end
				if next(channel.deltas) ~= nil then
					channel.delta.full = true
					const _okParent = pcall(channel.flush)
				end
				for fire in table.clone(channel.watchers) do
					if not alive or not active then
						return
					end
					if channel.watchers[fire] ~= nil then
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
				connectSignalProp(root, "ChildAdded", function(child: Instance)
					if not alive or not active then
						return
					end
					if shows(child) then
						listenInstance(child)
						markDeltaAdded(rootDelta, child, ids[child])
						readRoots()
					end
				end)
			)
			table.insert(
				rootConnections,
				connectSignalProp(root, "ChildRemoved", function(child: Instance)
					if not alive or not active then
						return
					end
					if not isWatchedRow(child) then
						unlistenInstance(child)
					end
					if ids[child] ~= nil or rootDelta.added[child] then
						markDeltaRemoved(rootDelta, child, ids[child])
						readRoots()
					end
				end)
			)
			table.insert(
				rootConnections,
				connectSignalProp(root, "DescendantRemoving", function(descendant: Instance)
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

		const function detachChannel(channel: ParentChannel)
			safeDisconnect(channel.addedConn)
			channel.addedConn = nil
			safeDisconnect(channel.removedConn)
			channel.removedConn = nil
			channel.cancel()
		end

		const function attachChannel(channel: ParentChannel): boolean
			if not alive or not active or channel.addedConn ~= nil then
				return true
			end
			const instance, delta = channel.instance, channel.delta
			const okAdded, added = pcall(connectSignalProp, instance, "ChildAdded", function(child: Instance)
				if not alive or not active or channel.addedConn == nil then
					return
				end
				if shows(child) then
					channel.children[child] = true
					listenInstance(child)
					markDeltaAdded(delta, child, ids[child])
					channel.schedule()
				end
			end)
			if not okAdded or added == nil then
				return false
			end
			const okRemoved, removed = pcall(connectSignalProp, instance, "ChildRemoved", function(child: Instance)
				if not alive or not active or channel.removedConn == nil then
					return
				end
				const okParent, parent = pcall(readProp, child, "Parent")
				if not okParent or parent ~= instance then
					channel.children[child] = nil
				end
				if not isWatchedRow(child) then
					unlistenInstance(child)
				end
				markDeltaRemoved(delta, child, ids[child])
				channel.schedule()
			end)
			if not okRemoved or removed == nil or not alive then
				safeDisconnect(added)
				if okRemoved then
					safeDisconnect(removed)
				end
				return false
			end
			channel.addedConn = added
			channel.removedConn = removed
			const okKids, children = pcall(getChildrenOf, instance)
			for _, child in if okKids and type(children) == "table" then children else {} do
				if shows(child) then
					channel.children[child] = true
					listenInstance(child)
				end
			end
			return true
		end

		const function ensureParentChannel(id: string, instance: Instance): ParentChannel
			const existing = channels[id]
			if existing ~= nil then
				return existing
			end
			const delta = newDeltaState()
			local channel: ParentChannel
			const schedule, cancel, flush = throttled(function()
				const payload = buildDeltaPayload(id, instance, delta, false)
				if payload == nil then
					return
				end
				for stop, onDelta in table.clone(channel.deltas) do
					if alive and channel.deltas[stop] ~= nil then
						const _ok = pcall(onDelta, payload)
					end
				end
				for fire in table.clone(channel.watchers) do
					if alive and channel.watchers[fire] ~= nil then
						const _ok = pcall(fire)
					end
				end
			end)
			const builtChannel: ParentChannel = {
				instance = instance,
				delta = delta,
				schedule = schedule,
				cancel = cancel,
				flush = flush,
				watchers = {},
				deltas = {},
				children = {},
				addedConn = nil,
				removedConn = nil,
			}
			channel = builtChannel
			channels[id] = builtChannel
			return builtChannel
		end

		const function releaseChannelIfEmpty(id: string, channel: ParentChannel)
			if next(channel.watchers) ~= nil or next(channel.deltas) ~= nil then
				return
			end
			if channels[id] == channel then
				channels[id] = nil
			end
			detachChannel(channel)
			if alive and active then
				for child in channel.children do
					const parentId, isRootChild = watchedParentId(child)
					if isRootChild then
						continue
					elseif parentId ~= nil then
						channels[parentId].children[child] = true
					else
						unlistenInstance(child)
					end
				end
			end
			table.clear(channel.children)
		end

		const function watchBranch(
			id: string,
			instance: Instance,
			onLegacy: (() -> ())?,
			onDelta: ((delta: ExplorerTypes.TreeDelta) -> ())?
		): () -> ()
			const channel = ensureParentChannel(id, instance)
			local fire: (() -> ())? = nil
			local cancelFire: (() -> ())? = nil
			local flushFire: (() -> ())? = nil
			if onLegacy ~= nil then
				fire, cancelFire, flushFire = throttled(onLegacy)
			end
			local stopped = false

			const function stop()
				if stopped then
					return
				end
				stopped = true
				watchStops[stop] = nil
				if fire ~= nil then
					watchFlushes[fire] = nil
					watchCancels[fire] = nil
					channel.watchers[fire] = nil :: any
				end
				const cancelFn: any = cancelFire
				if cancelFn ~= nil then
					(cancelFn :: () -> ())()
				end
				if onDelta ~= nil then
					channel.deltas[stop] = nil :: any
				end
				releaseChannelIfEmpty(id, channel)
			end

			if fire ~= nil and flushFire ~= nil and cancelFire ~= nil then
				watchFlushes[fire] = flushFire
				watchCancels[fire] = cancelFire
				channel.watchers[fire] = stop
			end
			if onDelta ~= nil then
				channel.deltas[stop] = onDelta
			end
			if active and not attachChannel(channel) then
				stop()
				return function() end
			end
			watchStops[stop] = true
			return stop
		end

		const function path(id: string): string?
			const instance = lookup(id)
			return if instance ~= nil then buildPath(instance, root) else nil
		end

		const function watchRoot(registry: { [() -> ()]: any }, callback: any): () -> ()
			const function stopRoot()
				watchStops[stopRoot] = nil
				registry[stopRoot] = nil
			end
			registry[stopRoot] = callback
			watchStops[stopRoot] = true
			return stopRoot
		end

		const function watchEntry(
			id: string,
			onLegacy: (() -> ())?,
			onDelta: ((delta: ExplorerTypes.TreeDelta) -> ())?
		): () -> ()
			if not alive then
				return function() end
			elseif id == InstanceTree.ROOT then
				return if onDelta ~= nil
					then watchRoot(rootDeltaWatchers, onDelta)
					else watchRoot(rootWatchers, onLegacy)
			end
			const instance = lookup(id)
			return if instance ~= nil then watchBranch(id, instance, onLegacy, onDelta) else function() end
		end

		const function targetRequest(
			list: { string },
			targetId: string,
			op: (instances: { Instance }, target: Instance) -> (boolean, string?)
		): (boolean, string?)
			return request(list, function(found: { Instance }): (boolean, string?)
				const target = resolveTarget(targetId)
				if target == nil then
					return false, InstanceTree.GONE
				end
				return op(found, target)
			end)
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
			table.clear(channels)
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
				const instance = resolveTarget(id)
				return if instance ~= nil then rows(instance) else {}
			end,
			search = (if options.search ~= false then search else nil) :: typeof(search),
			searchAsync = (if options.search ~= false then searchAsync else nil) :: typeof(searchAsync),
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
				return watchEntry(id, changed, nil)
			end,
			watchDelta = function(id: string, onDelta: (delta: ExplorerTypes.TreeDelta) -> ()): () -> ()
				return watchEntry(id, nil, onDelta)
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
					return targetRequest(list, parentId, move)
				end
				else nil,
			delete = if delete ~= nil
				then function(list: { string }): (boolean, string?)
					return request(list, delete)
				end
				else nil,
			paste = if paste ~= nil
				then function(list: { string }, targetId: string): (boolean, string?)
					return targetRequest(list, targetId, paste)
				end
				else nil,
			copy = if copyable ~= nil
				then function(list: { string }): ({ string }?, string?)
					if not alive then
						return nil, InstanceTree.GONE
					end
					const kept: { string } = {}
					for _, id in list do
						const instance = lookup(id)
						if instance == nil then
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
			onSelect = function(list: { string })
				if not alive then
					return
				end
				const picked = resolve(list)
				table.clear(selected)
				for _, instance in picked do
					selected[instance] = true
				end
				if onSelect ~= nil then
					onSelect(picked)
				end
			end,
			canEdit = options.canEdit,
			properties = properties :: InstanceProperties.Adapter?,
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
					-- `DescendantRemoving` was off during the pause, so drop whatever left.
					for instance in table.clone(ids) do
						if not isDescendantOf(instance, root) then
							forget(instance)
						end
					end
					attachRootConnections()
					for _, channel in table.clone(channels) do
						attachChannel(channel)
					end
					searchVersion:update(function(n)
						return n + 1
					end)
					refresh()
				else
					searchGen += 1
					detachRootConnections()
					for _, channel in table.clone(channels) do
						detachChannel(channel)
						clearDeltaState(channel.delta)
						table.clear(channel.children)
					end
					for instance in table.clone(listening) do
						unlistenInstance(instance)
					end
					cancelRoots()
					clearDeltaState(rootDelta)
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

		destroyingConn = Internal.connectDestroying(root, function()
			built:Destroy()
		end)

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
