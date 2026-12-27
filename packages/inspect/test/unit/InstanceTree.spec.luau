--!nonstrict
--[[
	InstanceTree: explorer adapter over live instances. Rows, strict-weak sorting, filters, icons, branch and root
	watches, leaf chevron tracking, DescendantRemoving pruning, search without shadowing, integrated properties,
	pausing, and destroy cleanup.
]]

local Helpers
if game ~= nil then
	Helpers =
		require(game:GetService("ReplicatedStorage"):WaitForChild("FluxInspect.unit"):WaitForChild("Helpers")) :: any
else
	Helpers = require("./Helpers")
end

const FluxInspect = Helpers.FluxInspect
const ExplorerTypes = FluxInspect.ExplorerTypes
const InstanceTree = FluxInspect.InstanceTree
const InstanceProperties = FluxInspect.InstanceProperties
const test = Helpers.test
const ctest = Helpers.ctest
const expect = Helpers.expect
const settle = Helpers.settle
const advance = Helpers.advance
const advanceUntil = Helpers.advanceUntil

-- `searchAsync` sleeps when a slice runs long, even on a small tree if the machine is busy. Run it on its own thread so
-- the manual clock can keep moving.
const function searchAsync(tree: any, query: string, options: any?): ({ any }, boolean)
	local result: any, err: string? = nil, nil
	const thread = coroutine.create(function()
		const ok, hits, capped = pcall(tree.searchAsync, query, options)
		if ok then
			result = { hits, capped }
		else
			err = tostring(hits)
		end
	end)
	assert(coroutine.resume(thread))
	expect(
		advanceUntil(function(): boolean
			return result ~= nil or err ~= nil
		end, 60),
		"searchAsync finishes"
	)
	if err ~= nil then
		error(err, 2)
	end
	return result[1], result[2]
end

-- Steps the clock until a search on its own thread returns, for the same reason.
const function finishes(thread: thread, message: string?)
	expect(
		advanceUntil(function(): boolean
			return coroutine.status(thread) == "dead"
		end, 60),
		message or "the search finishes"
	)
end

-- A folder in the stage: two models (one holding a part) and a camera, and a loose script.
const function stage()
	const root = Instance.new("Folder")
	root.Name = "SpecTree"
	const function make(className: string, name: string, parent: Instance): Instance
		const made = Instance.new(className)
		made.Name = name
		made.Parent = parent
		return made
	end
	const zebra = make("Model", "zebra", root)
	const alpha = make("Model", "Alpha", root)
	const crate = make("Part", "Crate", alpha)
	const camera = make("Camera", "Watcher", root)
	const script = make("Script", "Loose", root)
	root.Parent = if Helpers.PLAYER then Helpers.stage() else game:GetService("ServerStorage")
	Helpers.sert.defer(function()
		root:Destroy()
	end)
	return { root = root, zebra = zebra, alpha = alpha, crate = crate, camera = camera, script = script }
end

const function names(tree, list): { string }
	const out = {}
	const sorted = table.clone(list)
	table.sort(sorted, tree.sort)
	for _, node in sorted do
		table.insert(out, node.name)
	end
	return out
end

-- Stands in for `CollectionService:CreateCollection` and returns every collection made. As in Roblox, callbacks are
-- assigned once each, and assigning `OnAdded` calls it for every member.
const function fakeCollections(members: { any }?): { any }
	const created: { any } = {}
	Helpers.Testing.seam("InstanceTree").setCollectionFactory(function(query: string, target: Instance)
		const callbacks: { [string]: (any) -> () } = {}
		const col = setmetatable({
			query = query,
			root = target,
			destroyed = false,
			Destroy = function(self: any)
				self.destroyed = true
			end,
			fireAdded = function(instance: any)
				callbacks.OnAdded(instance)
			end,
			fireRemoved = function(instance: any)
				callbacks.OnRemoved(instance)
			end,
		}, {
			__newindex = function(_self: any, name: string, callback: (any) -> ())
				assert(callbacks[name] == nil, `{name} is already assigned`)
				callbacks[name] = callback
				if name == "OnAdded" then
					for _, member in members or {} do
						callback(member)
					end
				end
			end,
		})
		table.insert(created, col)
		return col
	end)
	return created
end

const function guarded(staged, tree, body: () -> ())
	const ok, message = pcall(body)
	tree:Destroy()
	staged.root:Destroy()
	if not ok then
		error(message)
	end
end

ctest("instance tree · a root's children as rows, sorted by name, filtered, with their own icons", function()
	const staged = stage()
	const tree = InstanceTree.adapter({
		root = staged.root,
		include = function(instance: Instance): boolean
			return not instance:IsA("Script")
		end,
		hidden = function(instance: Instance): boolean
			return instance:IsA("Camera")
		end,
		icon = function(instance: Instance): string?
			return if instance.Name == "Alpha" then "star" else nil
		end,
	})
	guarded(staged, tree, function()
		const roots = tree.roots:peek()
		expect.eq(names(tree, roots), { "Alpha", "Watcher", "zebra" }, "by name, ignoring case; no script")
		const alpha = tree.id(staged.alpha)
		expect(alpha ~= nil, "a read row has an id")
		expect.eq(tree.instance(alpha), staged.alpha, "and the id finds it again")
		expect.eq(tree.id(staged.crate), nil, "a row not read yet has none")
		for _, node in roots do
			if node.name == "Alpha" then
				expect.eq(node.branch, true, "a model holding a part opens")
				expect.eq(node.className, "Model")
				expect.eq(tree.icon(node), "star", "the host's icon")
			elseif node.name == "zebra" then
				expect.eq(node.branch, false)
				expect.eq(tree.icon(node), nil, "the class's own without one")
			else
				expect.eq(tree.hidden(node), true, "hidden until Show hidden")
			end
		end
		const kids = tree.children(alpha)
		expect.eq(#kids, 1)
		expect.eq(kids[1].name, "Crate")
		expect.eq(tree.path(kids[1].id), "Alpha")
		expect.eq(tree.rename, nil, "no hook, no rename")
		expect.eq(tree.copy, nil, "Copy keeps everything without `copyable`")

		-- Leaf chevron watch: adding a child into collapsed `zebra` updates `roots` with `branch = true`.
		const badgePart = Instance.new("Part")
		badgePart.Name = "LeafChild"
		badgePart.Parent = staged.zebra
		expect(
			advanceUntil(function(): boolean
				for _, node in tree.roots:peek() do
					if node.name == "zebra" and node.branch == true then
						return true
					end
				end
				return false
			end),
			"collapsed root child gains branch chevron when child added"
		)
	end)
end)

ctest("instance tree · an open branch hears children come and go and its rows renamed", function()
	const staged = stage()
	const tree = InstanceTree.adapter({ root = staged.root, interval = 0.05 })
	guarded(staged, tree, function()
		const alpha = tree.id(staged.alpha)
		tree.children(alpha)
		local told = 0
		const stop = tree.watch(alpha, function()
			told += 1
		end)
		const extra = Instance.new("Part")
		extra.Name = "Barrel"
		extra.Parent = staged.alpha
		expect(
			advanceUntil(function(): boolean
				return told >= 1
			end),
			"a child added is news"
		)
		const before = told
		staged.crate.Name = "Box"
		expect(
			advanceUntil(function(): boolean
				return told > before
			end),
			"a row renamed is news to its branch"
		)
		const childNames = {}
		for _, node in tree.children(alpha) do
			table.insert(childNames, node.name)
		end
		table.sort(childNames)
		expect.eq(childNames, { "Barrel", "Box" })

		staged.zebra.Name = "Yak"
		expect(
			advanceUntil(function(): boolean
				for _, node in tree.roots:peek() do
					if node.name == "Yak" then
						return true
					end
				end
				return false
			end),
			"a root renamed reads the roots again"
		)

		tree.setActive(false)
		const paused = told
		extra:Destroy()
		advance(0.15)
		expect.eq(told, paused, "paused, nothing is told")
		const version = tree.searchVersion:peek()
		tree.setActive(true)
		expect(
			advanceUntil(function(): boolean
				return told > paused
			end),
			"going on reads the open branches again"
		)
		expect.eq(tree.searchVersion:peek(), version + 1, "and an open search runs again")
		stop()
		staged.alpha:ClearAllChildren()
		const stopped = told
		advance(0.15)
		expect.eq(told, stopped, "a stopped watch hears nothing")
	end)
end)

ctest("instance tree · search without exact shadowing, host requests, and safe sort", function()
	const staged = stage()
	const crateHolder = Instance.new("Folder")
	crateHolder.Name = "CrateHolder"
	crateHolder.Parent = staged.alpha
	const partHolder = Instance.new("Folder")
	partHolder.Name = "PartHolder"
	partHolder.Parent = staged.alpha

	const calls = {}
	local selected = {}
	const tree = InstanceTree.adapter({
		root = staged.root,
		onSelect = function(instances: { Instance })
			selected = instances
		end,
		rename = function(instance: Instance, name: string)
			table.insert(calls, { "rename", instance, name })
			return true
		end,
		move = function(instances: { Instance }, parent: Instance)
			table.insert(calls, { "move", instances[1], parent })
			return false, "Not there."
		end,
		delete = function(instances: { Instance })
			table.insert(calls, { "delete", #instances })
			return true
		end,
		paste = function(instances: { Instance }, target: Instance)
			table.insert(calls, { "paste", instances[1], target })
			return true
		end,
		copyable = function(instance: Instance): boolean
			return not instance:IsA("Camera")
		end,
		copyRefused = "Cameras stay.",
	})
	guarded(staged, tree, function()
		-- Partial-name search returns both exact-name and suffix-name matches without shadowing.
		const crateHits = tree.search("Crate")
		expect.eq(#crateHits, 2, "search('Crate') finds both Crate and CrateHolder")
		const partHits = tree.search("Part")
		expect(#partHits >= 2, "search('Part') finds Part instances AND Folder 'PartHolder'")
		local foundPartHolder = false
		for _, node in partHits do
			if node.name == "PartHolder" then
				foundPartHolder = true
			end
		end
		expect(foundPartHolder, "class name query does not shadow partial name match 'PartHolder'")

		expect.eq(#tree.search("Model"), 2, "a class name matches Model instances")
		expect.eq(#tree.search("   "), 0)

		-- Explicit selector syntax works directly.
		expect.eq(#tree.search("#Crate"), 1, "explicit #Name selector matches exact name")

		-- Strict-weak sort remains safe even when missing node ids mix with live ones.
		const mixed = {
			{ id = "missing1", name = "Beta", className = "Folder" },
			{ id = tree.id(staged.zebra), name = "zebra", className = "Model" },
			{ id = "missing2", name = "alpha", className = "Folder" },
			{ id = tree.id(staged.alpha), name = "Alpha", className = "Model" },
		}
		const okSort = pcall(table.sort, mixed, tree.sort)
		expect(okSort, "sort maintains strict weak ordering across mixed missing/live nodes")
		expect.eq(mixed[1].name, "Alpha")
		expect.eq(mixed[2].name, "zebra")
		expect.eq(mixed[3].name, "alpha")
		expect.eq(mixed[4].name, "Beta")

		const crate = tree.id(staged.crate)
		const alpha, zebra, camera = tree.id(staged.alpha), tree.id(staged.zebra), tree.id(staged.camera)
		tree.onSelect({ crate })
		expect.eq(selected, { staged.crate }, "onSelect resolves ids to instances")

		expect.eq({ tree.rename(alpha, "Beta") }, { true })
		expect.eq(calls[1][2], staged.alpha)
		expect.eq(calls[1][3], "Beta")
		expect.eq({ tree.move({ crate }, zebra) }, { false, "Not there." }, "the host's refusal comes back")
		expect.eq(calls[2][3], staged.zebra)
		expect.eq({ tree.delete({ alpha, zebra }) }, { true })
		expect.eq(calls[3][2], 2)
		expect.eq({ tree.paste({ crate }, zebra) }, { true })
		expect.eq(calls[4][2], staged.crate)

		local kept, why = tree.copy({ alpha, camera })
		expect.eq(kept, { alpha }, "Copy keeps what may be copied")
		kept, why = tree.copy({ camera })
		expect.eq(kept, nil)
		expect.eq(why, "Cameras stay.")

		staged.zebra.Parent = nil
		expect.eq({ tree.delete({ zebra }) }, { false, InstanceTree.GONE }, "what left the root is gone")
		expect.eq(#calls, 4, "and the host is never asked")
		-- Deferred DescendantRemoving prunes departed instances from `instance(id)` quickly (no 20s wait).
		settle()
		expect.eq(tree.instance(zebra), nil, "DescendantRemoving prunes departed id")
		expect.eq(tree.id(staged.zebra), nil)
	end)
end)

ctest("instance tree · scopes branch listeners strictly and supports properties = true + watch(ROOT)", function()
	const staged = stage()
	const nested = Instance.new("Folder")
	nested.Name = "Vault"
	nested.Parent = staged.alpha
	const relic = Instance.new("Part")
	relic.Name = "Relic"
	relic.Parent = nested

	const seam = Helpers.Testing.seam("InstanceTree")
	const tree = InstanceTree.adapter({
		root = staged.root,
		interval = 0.05,
		properties = true,
	})
	guarded(staged, tree, function()
		expect.eq((tree :: any).clearSearch, nil, "clearSearch removed from adapter")
		expect(tree.properties ~= nil, "properties = true builds default InstanceProperties adapter")
		expect.eq(tree.properties.get(tree.id(staged.alpha), "Name"), "Alpha")

		const baseline = seam.listenerCount(tree)
		-- 4 root children x 3 connections (Name + ChildAdded + ChildRemoved).
		expect.eq(baseline, 12, "only root children hold listeners before any branch opens")

		-- Search attaches zero off-branch listeners.
		const hits = tree.search("Relic")
		expect.eq(#hits, 1)
		expect.eq(seam.listenerCount(tree), baseline, "search never leaks off-branch listeners")
		expect.eq(tree.instance(hits[1].id), relic, "descendant id lookup remains valid while under root")

		-- Opening and closing a branch watch attaches and prunes its direct children's listeners only.
		const alphaId = tree.id(staged.alpha)
		tree.children(alphaId :: string)
		const stopWatch = tree.watch(alphaId :: string, function() end)
		-- Alpha has 2 direct children (Crate + Vault) -> +6 connections, not Relic.
		expect.eq(seam.listenerCount(tree), baseline + 6, "open branch watches its direct children only, not Relic")
		stopWatch()
		expect.eq(seam.listenerCount(tree), baseline, "closing branch prunes its children's listeners")

		-- Real watch(ROOT) fires on root changes and disconnects cleanly on stop/destroy.
		local rootFired = 0
		const stopRootWatch = tree.watch(ExplorerTypes.ROOT, function()
			rootFired += 1
		end)
		const rootChild = Instance.new("Folder")
		rootChild.Name = "AddedToRoot"
		rootChild.Parent = staged.root
		expect(
			advanceUntil(function(): boolean
				return rootFired >= 1
			end),
			"watch(ROOT) fires when root children change"
		)
		const afterFirst = rootFired
		stopRootWatch()
		rootChild.Name = "RenamedAfterStop"
		settle(0.1)
		expect.eq(rootFired, afterFirst, "stopped ROOT watch stops firing")

		-- Re-watch ROOT + watch property, then verify tree:Destroy() tears down both cleanly.
		local rootFired2 = 0
		local propFired = 0
		tree.watch(ExplorerTypes.ROOT, function()
			rootFired2 += 1
		end)
		const crateId = hits[1].id
		tree.properties.watch(crateId, function()
			propFired += 1
		end)

		tree:Destroy()
		expect.eq(seam.listenerCount(tree), 0, "Destroy clears all tree listeners")

		const late = Instance.new("Folder")
		late.Name = "AfterDestroy"
		late.Parent = staged.root
		relic.Name = "RenamedAfterDestroy"
		settle(0.15)
		expect.eq(rootFired2, 0, "destroyed tree adapter stops firing ROOT watches")
		expect.eq(propFired, 0, "tree:Destroy tears down nested properties = true watches")
	end)
end)

ctest("instance tree · InstanceTree.ROOT targets root in move and paste", function()
	const staged = stage()
	local pastedTarget: Instance? = nil
	local movedTarget: Instance? = nil
	const tree = InstanceTree.adapter({
		root = staged.root,
		move = function(items: { Instance }, parent: Instance): (boolean, string?)
			movedTarget = parent
			for _, item in items do
				item.Parent = parent
			end
			return true, nil
		end,
		paste = function(_items: { Instance }, target: Instance): (boolean, string?)
			pastedTarget = target
			return true, nil
		end,
		properties = function(lookUp: (id: string) -> Instance?)
			return InstanceProperties.adapter({ instance = lookUp })
		end,
	})
	guarded(staged, tree, function()
		const rootRows = tree.children(InstanceTree.ROOT)
		expect(#rootRows >= 4, "children(InstanceTree.ROOT) lists the staged root's children")

		const alphaId = tree.id(staged.alpha)
		expect(alphaId ~= nil, "root child has adapter id")
		tree.children(alphaId :: string)
		const crateId = tree.id(staged.crate)
		expect(crateId ~= nil, "nested child has adapter id")

		const moveFn = tree.move :: (list: { string }, parentId: string) -> (boolean, string?)
		expect.eq(moveFn({ crateId :: string }, InstanceTree.ROOT), true, "move to InstanceTree.ROOT succeeds")
		expect.eq(movedTarget, staged.root, "move resolves InstanceTree.ROOT to the staged root")
		expect.eq(staged.crate.Parent, staged.root, "move reparented crate onto the staged root")

		const pasteFn = tree.paste :: (list: { string }, targetId: string) -> (boolean, string?)
		expect.eq(pasteFn({ crateId :: string }, InstanceTree.ROOT), true, "paste to InstanceTree.ROOT succeeds")
		expect.eq(pastedTarget, staged.root, "paste resolves InstanceTree.ROOT to the staged root")
	end)
end)

test("instance tree · inline properties only write to live descendants during a batch", function()
	const env = Helpers.sert.env.new({ signalBehavior = "Immediate" })
	const root = env.Instance.new("Folder")
	const a, b, outside = env.Instance.new("Folder"), env.Instance.new("Folder"), env.Instance.new("Folder")
	a.Parent, b.Parent = root, root
	const options = {
		instance = function()
			return outside
		end,
	}
	const tree = InstanceTree.adapter({ root = root, properties = options })
	const aId, bId = tree.id(a), tree.id(b)
	expect.eq(tree.properties.resolve(aId), a)
	expect.eq(options.instance(), outside, "the standalone resolver stays intact")
	a.AttributeChanged:Once(function()
		b.Parent = nil
	end)
	const ok, why = tree.properties.setAttribute({ aId, bId }, "Mark", true)
	expect.eq(a:GetAttribute("Mark"), true)
	expect.eq(b:GetAttribute("Mark"), nil)
	expect.eq(outside:GetAttribute("Mark"), nil)
	expect.eq(ok, false)
	expect.eq(why, `1 of 2 writes failed: {InstanceTree.GONE}`)
	tree:Destroy()
	root:Destroy()
	b:Destroy()
	outside:Destroy()
	env:destroy()
end)

test("instance tree · guards mutations and signal-only watches when a subtree leaves the root", function()
	for _, limit in { 0, 1 } do
		const env = Helpers.sert.env.new({ signalBehavior = "Immediate" })
		const root = env.Instance.new("Folder")
		const branch = env.Instance.new("Folder")
		branch.Parent = root
		const item = env.Instance.new("Folder")
		item.Parent = branch
		local editable = false
		const tree = InstanceTree.adapter({
			root = root,
			properties = { watchLimit = limit },
			canEdit = function()
				return editable
			end,
			rename = function(instance, name)
				instance.Name = name
				return true
			end,
		})
		const branchId = tree.id(branch)
		const id = tree.children(branchId)[1].id
		expect.eq(tree.rename(id, "Blocked"), false)
		expect.eq(item.Name, "Folder")
		editable = true
		expect.eq(tree.rename(id, "Allowed"), true)
		tree.properties.watch(branchId, function() end)
		local calls = 0
		tree.properties.watch(id, function()
			calls += 1
		end)
		branch.Parent = nil
		expect.eq(tree.instance(id), nil)
		expect.eq(tree.id(item), nil)
		expect.eq(tree.properties.setAttribute({ id }, "Outside", true), false)
		expect.eq(item:GetAttribute("Outside"), nil)
		item.Name = "Detached"
		Helpers.advance(0.5)
		item:SetAttribute("Changed", true)
		item.Name = "Forgotten"
		expect.eq(calls, 0)
		tree:Destroy()
		branch:Destroy()
		root:Destroy()
		env:destroy()
	end
end)

test(
	"instance tree · headless root.Destroying, deep changedAbove isolation, search eviction/fallback, and Clock.wait yield",
	function()
		const env = Helpers.sert.env.new({ signalBehavior = "Immediate" })
		const seam = Helpers.Testing.seam("InstanceTree")
		const root = env.Instance.new("Folder")
		root.Name = "HeadlessRoot"
		root.Parent = env.workspace

		const alpha = env.Instance.new("Model")
		alpha.Name = "Alpha"
		alpha.Parent = root
		const nested = env.Instance.new("Folder")
		nested.Name = "Nested"
		nested.Parent = alpha
		const deep = env.Instance.new("Part")
		deep.Name = "DeepTarget"
		deep.Parent = nested
		const zone = env.Instance.new("Folder")
		zone.Name = "[Zone]"
		zone.Parent = nested

		const tree = InstanceTree.adapter({
			root = root,
			interval = 0.05,
			properties = true,
		})
		expect.eq(type(tree.Destroy), "function", "tree.Destroy is non-optional")
		expect.eq((tree :: any).destroy, nil, "legacy .destroy removed")

		-- Deep descendant edits only fire immediate branch watcher, never root rebuilds / watch(ROOT).
		local rootWatched = 0
		const stopRoot = tree.watch(ExplorerTypes.ROOT, function()
			rootWatched += 1
		end)
		const rootsRef = tree.roots:peek()
		const alphaId = tree.id(alpha)
		expect(alphaId ~= nil)
		tree.children(alphaId :: string)
		const nestedId = tree.id(nested)
		expect(nestedId ~= nil)
		tree.children(nestedId :: string)
		local nestedWatched = 0
		const stopNested = tree.watch(nestedId :: string, function()
			nestedWatched += 1
		end)

		deep.Name = "DeepRenamed"
		Helpers.advance(0.1)
		expect.eq(nestedWatched >= 1, true, "immediate watched branch hears deep rename")
		expect.eq(rootWatched, 0, "deep rename does not cascade to watch(ROOT)")
		expect.eq(tree.roots:peek(), rootsRef, "roots signal keeps exact identity across deep rename")
		stopNested()
		stopRoot()

		-- Literal bracket name "[Zone]" falls back to substring search cleanly; search-only IDs evict on next/empty search.
		const zoneHits = tree.search("[Zone]")
		expect.eq(#zoneHits, 1, "literal [Zone] found by substring fallback")
		const zoneId = zoneHits[1].id
		expect.eq(tree.instance(zoneId), zone, "search hit resolves immediately after search")

		const tempPart = env.Instance.new("Part")
		tempPart.Name = "UnwatchedSearchTarget"
		tempPart.Parent = nested
		const tempHits = tree.search("UnwatchedSearchTarget")
		expect.eq(#tempHits, 1)
		const tempId = tempHits[1].id
		expect.eq(tree.instance(tempId), tempPart)

		-- Clearing search evicts unpinned search-discovered IDs while navigated/root IDs remain.
		expect.eq(tree.search(""), {})
		expect.eq(tree.instance(tempId), nil, "unwatched search ID evicted on search clear")
		expect.eq(tree.id(tempPart), nil)
		expect.eq(tree.instance(alphaId :: string), alpha, "root child ID stays intact")
		expect.eq(tree.instance(zoneId), zone, "navigated child ID stays intact")

		-- Valid selectors Part.Tag, Part#Name, and :not(...) work via QueryDescendants in headless sert too.
		deep:AddTag("TaggedPart")
		expect.eq(#tree.search("Part.TaggedPart"), 1, "Part.Tag selector matches")
		expect.eq(#tree.search("Part#DeepRenamed"), 1, "Part#Name selector matches")
		expect.eq(#tree.search("Part:not(.TaggedPart)"), 1, ":not() selector excludes TaggedPart")

		-- Large tree (> 2000 descendants): `search` stays strictly synchronous (safe inside Flux.computed/effect),
		-- while `searchAsync` yields cleanly via Flux.Clock.wait() inside a coroutine and throws when Flux.isTracking().
		const Flux = Helpers.Flux
		const bulkFolder = env.Instance.new("Folder")
		bulkFolder.Name = "Bulk"
		bulkFolder.Parent = root
		for i = 1, 2100 do
			const item = env.Instance.new("Folder")
			item.Name = if i == 2050 then "NeedleItem" else "Filler"
			item.Parent = bulkFolder
		end

		const syncHits = tree.search("NeedleItem")
		expect.eq(#syncHits, 1, "search completes synchronously even past 2000 descendants")

		local effectHits = nil
		const syncScope = Flux.scope(function()
			const q = Flux.signal("NeedleItem")
			const derived = Flux.computed(function()
				return tree.search(q())
			end)
			expect.eq(#derived(), 1, "search runs synchronously inside Flux.computed past 2000 descendants")
			Flux.effect(function()
				effectHits = tree.search(q())
			end)
			Flux.flush()
			expect(effectHits ~= nil and #effectHits == 1, "search runs synchronously inside Flux.effect")

			-- searchAsync rejects calls inside Flux.computed and Flux.effect (Flux.isTracking() == true).
			local compErr: any = nil
			const badComp = Flux.computed(function()
				const ok, err = pcall(tree.searchAsync, "NeedleItem")
				compErr = err
				return ok
			end)
			expect.eq(badComp(), false, "searchAsync throws inside Flux.computed")
			expect(
				string.find(tostring(compErr), "[FluxInspect] InstanceTree.searchAsync:", 1, true) ~= nil
					and string.find(tostring(compErr), "reactive computation", 1, true) ~= nil,
				"searchAsync error explains reactive computation restriction with prefix"
			)

			local effOk = true
			local effErr: any = nil
			Flux.effect(function()
				effOk, effErr = pcall(tree.searchAsync, "NeedleItem")
			end)
			Flux.flush()
			expect.eq(effOk, false, "searchAsync throws inside Flux.effect")
			expect(string.find(tostring(effErr), "reactive computation", 1, true) ~= nil)
		end)
		syncScope:Destroy()

		local asyncHits = nil
		const searchThread = coroutine.create(function()
			asyncHits = tree.searchAsync("NeedleItem")
		end)
		const okAsync, errAsync = coroutine.resume(searchThread)
		expect.eq(okAsync, true, tostring(errAsync))
		expect.eq(
			coroutine.status(searchThread),
			"suspended",
			"searchAsync yields at SEARCH_SLICE via Flux.Clock.wait()"
		)
		-- A busy machine spends the search's time budget sooner, so it can yield more often than once per slice.
		Helpers.advanceUntil(function()
			return asyncHits ~= nil
		end)
		expect(asyncHits ~= nil and #asyncHits == 1, "large-tree searchAsync completes after Flux.Clock.wait() step")

		-- Superseding an in-flight yielded searchAsync cancels the older search cleanly.
		local cancelledHits: any = { sentinel = true }
		const cancelThread = coroutine.create(function()
			cancelledHits = tree.searchAsync("NeedleItem")
		end)
		const okCancel, errCancel = coroutine.resume(cancelThread)
		expect.eq(okCancel, true, tostring(errCancel))
		expect.eq(tree.search(""), {})
		Helpers.advanceUntil(function()
			return cancelledHits.sentinel == nil
		end)
		expect.eq(cancelledHits, {}, "superseded searchAsync returns empty and does not leak results")

		-- Both an emitted row and a later snapshot candidate can leave during a yield.
		const children = bulkFolder:GetChildren()
		local selectorHits = nil
		const selectorThread = coroutine.create(function()
			selectorHits = tree.searchAsync("#Filler")
		end)
		assert(coroutine.resume(selectorThread))
		expect.eq(coroutine.status(selectorThread), "suspended")
		children[1].Parent = nil
		children[2100].Parent = nil
		Helpers.advanceUntil(function()
			return selectorHits ~= nil
		end)
		expect.eq(#selectorHits, 2097)
		expect.eq(tree.id(children[1]), nil)
		expect.eq(tree.id(children[2100]), nil)
		children[1]:Destroy()
		children[2100]:Destroy()

		-- root.Destroying:Once(destroy) cleans tree listeners and nested properties watches automatically.
		local propFired = 0
		tree.properties.watch(alphaId :: string, function()
			propFired += 1
		end)
		expect(seam.listenerCount(tree) > 0)
		root:Destroy()
		expect.eq(seam.listenerCount(tree), 0, "root.Destroying disconnects all tree listeners")
		alpha.Name = "AfterRootDestroy"
		Helpers.advance(0.1)
		expect.eq(propFired, 0, "root.Destroying tears down nested properties watches")

		env:destroy()
	end
)

ctest("instance tree · Studio root.Destroying, deep changedAbove isolation, selectors, and search eviction", function()
	const staged = stage()
	const nested = Instance.new("Folder")
	nested.Name = "Vault"
	nested.Parent = staged.alpha
	const relic = Instance.new("Part")
	relic.Name = "Relic"
	relic:AddTag("SpecRelic")
	relic.Parent = nested
	const literal = Instance.new("Folder")
	literal.Name = "[Zone]"
	literal.Parent = nested

	const seam = Helpers.Testing.seam("InstanceTree")
	const tree = InstanceTree.adapter({
		root = staged.root,
		interval = 0.05,
		properties = true,
	})
	guarded(staged, tree, function()
		expect.eq(type(tree.Destroy), "function")

		-- Valid selectors Part.Tag, Part#Name, :not(...) and literal [Zone] fallback.
		expect.eq(#tree.search("Part.SpecRelic"), 1, "Part.Tag selector matches tagged Part")
		expect.eq(#tree.search("Part#Relic"), 1, "Part#Name selector matches named Part")
		expect.eq(#tree.search("Part:not(.SpecRelic)"), 1, ":not() selector excludes SpecRelic")
		expect.eq(#tree.search("[Zone]"), 1, "literal [Zone] falls back when QueryDescendants yields nothing")

		-- Search eviction removes unpinned search-discovered IDs when search clears.
		const hiddenPart = Instance.new("Part")
		hiddenPart.Name = "EphemeralSearchPart"
		hiddenPart.Parent = literal
		const hits = tree.search("EphemeralSearchPart")
		expect.eq(#hits, 1)
		const ephId = hits[1].id
		expect.eq(tree.instance(ephId), hiddenPart)
		expect.eq(tree.search(""), {})
		expect.eq(tree.instance(ephId), nil, "unwatched search ID evicted on clear")

		-- Deep descendant edit does not trigger watch(ROOT).
		const alphaId = tree.id(staged.alpha) :: string
		tree.children(alphaId)
		const nestedId = tree.id(nested) :: string
		tree.children(nestedId)
		local rootWatched, nestedWatched = 0, 0
		const stopRoot = tree.watch(ExplorerTypes.ROOT, function()
			rootWatched += 1
		end)
		const stopNested = tree.watch(nestedId, function()
			nestedWatched += 1
		end)
		relic.Name = "RelicRenamed"
		expect(
			advanceUntil(function(): boolean
				return nestedWatched >= 1
			end),
			"deep branch watch fires"
		)
		expect.eq(rootWatched, 0, "deep rename does not fire watch(ROOT)")
		stopNested()
		stopRoot()

		-- Destroying root auto-cleans tree listeners.
		local propFired = 0
		tree.properties.watch(alphaId, function()
			propFired += 1
		end)
		staged.root:Destroy()
		expect.eq(seam.listenerCount(tree), 0, "root.Destroying disconnects all listeners")
		staged.alpha.Name = "AfterRootDestroy"
		settle(0.1)
		expect.eq(propFired, 0, "root.Destroying stops nested properties watches")
	end)
end)

test("instance tree · live search collection seam handles OnAdded, OnRemoved, limits, and teardown", function()
	const env = Helpers.sert.env.new({ signalBehavior = "Immediate" })
	const seam = Helpers.Testing.seam("InstanceTree")
	const root = env.Instance.new("Folder")
	root.Name = "LiveSearchRoot"
	root.Parent = env.workspace

	const existing = env.Instance.new("Part")
	existing.Name = "ExistingLive"
	existing:AddTag("LiveSearchTag")
	existing.Parent = root

	const hiddenScript = env.Instance.new("Script")
	hiddenScript.Name = "IgnoredScript"
	hiddenScript:AddTag("LiveSearchTag")
	hiddenScript.Parent = root

	const created = fakeCollections()

	const tree = InstanceTree.adapter({
		root = root,
		interval = 0.05,
		include = function(instance: Instance): boolean
			return not instance:IsA("Script")
		end,
	})

	expect.eq(seam.hasSearchCollection(tree), false, "no live collection before selector search")

	-- First selector search populates synchronously and attaches live collection.
	const hits = tree.search("Part.LiveSearchTag")
	expect.eq(#hits, 1)
	expect.eq(hits[1].name, "ExistingLive")
	expect.eq(#created, 1)
	expect.eq(created[1].query, "Part.LiveSearchTag")
	expect.eq(created[1].root, root)
	expect.eq(seam.hasSearchCollection(tree), true)

	const col = created[1]
	const v0 = tree.searchVersion:peek()

	-- Pre-existing match OnAdded echo and filtered-out instance OnAdded do not bump searchVersion.
	col.fireAdded(existing)
	col.fireAdded(hiddenScript)
	Helpers.advance(0.1)
	expect.eq(tree.searchVersion:peek(), v0, "echo and filtered OnAdded are suppressed")

	-- Newly added matching instance bumps searchVersion once.
	const addedPart = env.Instance.new("Part")
	addedPart.Name = "AddedLive"
	addedPart:AddTag("LiveSearchTag")
	addedPart.Parent = root
	col.fireAdded(addedPart)
	Helpers.advance(0.1)
	expect.eq(tree.searchVersion:peek(), v0 + 1, "new match OnAdded bumps searchVersion")

	-- Re-running the same selector query reuses the existing collection without recreating it.
	const refreshed = tree.search("Part.LiveSearchTag")
	expect.eq(#refreshed, 2)
	expect.eq(#created, 1, "same query reuses active search collection")
	expect.eq(col.destroyed, false)

	const v1 = tree.searchVersion:peek()
	col.fireAdded(existing)
	col.fireAdded(addedPart)
	Helpers.advance(0.1)
	expect.eq(tree.searchVersion:peek(), v1, "re-search repopulates searchMatched to prevent echoes")

	-- OnRemoved bumps only for matched instances.
	col.fireRemoved(hiddenScript)
	Helpers.advance(0.1)
	expect.eq(tree.searchVersion:peek(), v1, "unmatched OnRemoved does not bump")

	addedPart.Parent = nil
	col.fireRemoved(addedPart)
	Helpers.advance(0.1)
	expect.eq(tree.searchVersion:peek(), v1 + 1, "matched OnRemoved bumps searchVersion")
	expect.eq(#tree.search("Part.LiveSearchTag"), 1)

	-- SEARCH_LIMIT caps tracked OnAdded notifications.
	const function notScript(): boolean
		return false
	end
	const vLimitBase = tree.searchVersion:peek()
	for i = 2, InstanceTree.SEARCH_LIMIT do
		col.fireAdded({ IsA = notScript, id = i } :: any)
	end
	Helpers.advance(0.1)
	const vAtLimit = tree.searchVersion:peek()
	expect(vAtLimit > vLimitBase, "OnAdded up to SEARCH_LIMIT notifies")
	col.fireAdded({ IsA = notScript, id = "overLimit" } :: any)
	Helpers.advance(0.1)
	expect.eq(tree.searchVersion:peek(), vAtLimit, "OnAdded beyond SEARCH_LIMIT is ignored")

	-- Teardown on query change to substring, search(""), setActive(false), and destroy().
	tree.search("ExistingLive")
	expect.eq(seam.hasSearchCollection(tree), false, "non-selector query clears live collection")
	expect.eq(col.destroyed, true)

	tree.search("Part.LiveSearchTag")
	expect.eq(#created, 2)
	expect.eq(seam.hasSearchCollection(tree), true)
	expect.eq(tree.search(""), {})
	expect.eq(seam.hasSearchCollection(tree), false, "empty search clears live collection")
	expect.eq(created[2].destroyed, true)

	tree.search("Part.LiveSearchTag")
	expect.eq(#created, 3)
	tree.setActive(false)
	expect.eq(seam.hasSearchCollection(tree), false, "setActive(false) clears live collection")
	expect.eq(created[3].destroyed, true)
	tree.setActive(true)

	tree.search("Part.LiveSearchTag")
	expect.eq(#created, 4)
	expect.eq(seam.hasSearchCollection(tree), true)
	tree:Destroy()
	expect.eq(seam.hasSearchCollection(tree), false, "Destroy() clears live collection")
	expect.eq(created[4].destroyed, true)

	env:destroy()
end)

ctest("instance tree · live CollectionService:CreateCollection watches selector searches in Studio", function()
	const staged = stage()
	const seam = Helpers.Testing.seam("InstanceTree")
	const liveA = Instance.new("Part")
	liveA.Name = "LiveA"
	liveA:AddTag("LiveSearchTag")
	liveA.Parent = staged.alpha

	const tree = InstanceTree.adapter({
		root = staged.root,
		interval = 0.05,
	})
	guarded(staged, tree, function()
		const hits = tree.search("Part.LiveSearchTag")
		expect.eq(#hits, 1)
		expect.eq(hits[1].name, "LiveA")
		expect.eq(seam.hasSearchCollection(tree), true, "selector search attaches live collection")

		-- Wait across engine frames: Studio's initial async OnAdded echo for LiveA must not bump searchVersion.
		const v0 = tree.searchVersion:peek()
		settle(0.1)
		expect.eq(tree.searchVersion:peek(), v0, "initial async OnAdded does not echo")

		-- Adding a matching Part bumps searchVersion and re-search reflects it.
		const liveB = Instance.new("Part")
		liveB.Name = "LiveB"
		liveB:AddTag("LiveSearchTag")
		liveB.Parent = staged.alpha
		expect(
			advanceUntil(function(): boolean
				return tree.searchVersion:peek() > v0
			end),
			"live add bumps searchVersion"
		)
		const addedHits = tree.search("Part.LiveSearchTag")
		expect.eq(#addedHits, 2, "re-search returns both live matches")

		-- Removing tag bumps searchVersion and re-search drops it.
		const v1 = tree.searchVersion:peek()
		liveA:RemoveTag("LiveSearchTag")
		expect(
			advanceUntil(function(): boolean
				return tree.searchVersion:peek() > v1
			end),
			"tag removal bumps searchVersion"
		)
		const afterUntag = tree.search("Part.LiveSearchTag")
		expect.eq(#afterUntag, 1)
		expect.eq(afterUntag[1].name, "LiveB")

		-- Destroying matching instance bumps searchVersion and re-search clears it.
		const v2 = tree.searchVersion:peek()
		liveB:Destroy()
		expect(
			advanceUntil(function(): boolean
				return tree.searchVersion:peek() > v2
			end),
			"destroy bumps searchVersion"
		)
		expect.eq(#tree.search("Part.LiveSearchTag"), 0)

		-- `OnAdded` replays every member, and those past a search's limit must not ask for another search.
		for i = 1, 5 do
			const extra = Instance.new("Part")
			extra.Name = `Extra{i}`
			extra:AddTag("LiveSearchTag")
			extra.Parent = staged.alpha
		end
		tree.search("")
		settle(0.2)
		const limited, capped = tree.search("Part.LiveSearchTag", { limit = 2 })
		expect.eq(#limited, 2)
		expect.eq(capped, true)
		const v3 = tree.searchVersion:peek()
		settle(0.2)
		expect.eq(tree.searchVersion:peek(), v3, "members past the limit don't bump searchVersion")

		-- Teardown via search(""), setActive(false), and destroy().
		expect.eq(tree.search(""), {})
		expect.eq(seam.hasSearchCollection(tree), false, "search('') tears down live collection")

		tree.search("Part.LiveSearchTag")
		expect.eq(seam.hasSearchCollection(tree), true)
		tree.setActive(false)
		expect.eq(seam.hasSearchCollection(tree), false, "setActive(false) tears down live collection")

		tree.setActive(true)
		tree.search("Part.LiveSearchTag")
		expect.eq(seam.hasSearchCollection(tree), true)
		tree:Destroy()
		expect.eq(seam.hasSearchCollection(tree), false, "Destroy() tears down live collection")
	end)
end)

ctest(
	"instance tree · cold searchAsync suppresses real CreateCollection echoes and root = game survives RobloxLocked",
	function()
		const staged = stage()
		const seam = Helpers.Testing.seam("InstanceTree")
		const coldA = Instance.new("Part")
		coldA.Name = "ColdA"
		coldA:AddTag("ColdAsyncTag")
		coldA.Parent = staged.alpha

		const tree = InstanceTree.adapter({
			root = staged.root,
			interval = 0.05,
		})
		guarded(staged, tree, function()
			const v0 = tree.searchVersion:peek()
			const hits = searchAsync(tree, "Part.ColdAsyncTag")
			expect.eq(#hits, 1)
			expect.eq(hits[1].name, "ColdA")
			expect.eq(seam.hasSearchCollection(tree), true, "cold searchAsync attaches live collection")

			settle(0.1)
			expect.eq(tree.searchVersion:peek(), v0, "cold searchAsync does not spuriously bump searchVersion")

			const coldB = Instance.new("Part")
			coldB.Name = "ColdB"
			coldB:AddTag("ColdAsyncTag")
			coldB.Parent = staged.alpha
			expect(
				advanceUntil(function(): boolean
					return tree.searchVersion:peek() > v0
				end),
				"live add after cold searchAsync bumps searchVersion"
			)
			const afterAdd = searchAsync(tree, "Part.ColdAsyncTag")
			expect.eq(#afterAdd, 2, "re-searchAsync returns both matches")
		end)

		-- Traversing root = game encounters RobloxLocked services (CoreGui, etc.) without crashing.
		const gameTree = InstanceTree.adapter({
			root = game,
			interval = 0.05,
		})
		const okGame, gameErr = pcall(function()
			const topRows = gameTree.roots:peek()
			expect(#topRows > 0, "root = game lists accessible services")
			const rootChildren = gameTree.children(InstanceTree.ROOT)
			expect(#rootChildren > 0, "children(ROOT) succeeds on root = game")
			const wsHits = gameTree.search("Workspace")
			local sawWorkspace = false
			for _, node in wsHits do
				if node.name == "Workspace" then
					sawWorkspace = true
					break
				end
			end
			expect.eq(
				sawWorkspace,
				true,
				"search on root = game finds Workspace without crashing on RobloxLocked services"
			)
			const lightingHits = searchAsync(gameTree, "Lighting")
			local sawLighting = false
			for _, node in lightingHits do
				if node.name == "Lighting" then
					sawLighting = true
					break
				end
			end
			expect.eq(
				sawLighting,
				true,
				"searchAsync on root = game finds Lighting without crashing on RobloxLocked services"
			)
		end)
		gameTree:Destroy()
		if not okGame then
			error(gameErr)
		end
	end
)

test("instance tree · reparenting preserves listeners and stop survives locked child Parent reads", function()
	const env = Helpers.sert.env.new({ signalBehavior = "Immediate" })
	const root = env.Instance.new("Folder")
	root.Name = "ReparentRoot"
	root.Parent = env.workspace

	const branchA = env.Instance.new("Folder")
	branchA.Name = "BranchA"
	branchA.Parent = root
	const branchB = env.Instance.new("Folder")
	branchB.Name = "BranchB"
	branchB.Parent = root
	const mover = env.Instance.new("Part")
	mover.Name = "Mover"
	mover.Parent = branchA

	const tree = InstanceTree.adapter({
		root = root,
		interval = 0.05,
	})

	tree.children(ExplorerTypes.ROOT)
	const aId = tree.id(branchA) :: string
	const bId = tree.id(branchB) :: string
	tree.children(aId)
	tree.children(bId)

	local aEvents, bEvents = 0, 0
	const stopA = tree.watch(aId, function()
		aEvents += 1
	end)
	const stopB = tree.watch(bId, function()
		bEvents += 1
	end)

	mover.Parent = branchB
	Helpers.advance(0.1)
	const bBeforeRename = bEvents
	mover.Name = "MoverRenamed"
	Helpers.advance(0.1)
	expect(bEvents > bBeforeRename, "reparenting into another watched branch preserves child listeners")

	-- Stopping a watched branch must survive a RobloxLocked-like child whose Parent throws,
	-- and still disconnect ChildAdded/ChildRemoved on that branch.
	const signalConns: { { connected: boolean } } = {}
	const function makeSig()
		return {
			Connect = function()
				const rec = { connected = true }
				table.insert(signalConns, rec)
				return {
					Disconnect = function()
						rec.connected = false
					end,
				}
			end,
			Once = function()
				return { Disconnect = function() end }
			end,
		}
	end
	const lockedChild = setmetatable({
		Name = "LockedChild",
		ClassName = "CoreScript",
		Destroying = makeSig(),
	}, {
		__index = function(_self, key: string)
			if key == "Parent" then
				error("The current thread cannot access 'LockedChild' (lacking capability)")
			end
			return nil
		end,
	})
	const mockBranch: any = {
		Name = "LockedBranch",
		ClassName = "Folder",
		ChildAdded = makeSig(),
		ChildRemoved = makeSig(),
		DescendantRemoving = makeSig(),
		Destroying = makeSig(),
		GetChildren = function()
			return { lockedChild }
		end,
		FindFirstChildWhichIsA = function()
			return lockedChild
		end,
		IsDescendantOf = function(self: any, anc: any)
			return anc == self or anc.Name == "MockRoot"
		end,
		GetPropertyChangedSignal = makeSig,
	}
	const mockRoot: any = {
		Name = "MockRoot",
		ClassName = "Folder",
		ChildAdded = makeSig(),
		ChildRemoved = makeSig(),
		DescendantRemoving = makeSig(),
		Destroying = makeSig(),
		GetChildren = function()
			return { mockBranch }
		end,
		IsDescendantOf = function(_self: any, anc: any)
			return anc == _self
		end,
	}
	mockBranch.Parent = mockRoot
	const mockTree = InstanceTree.adapter({ root = mockRoot, interval = 0.05 })
	mockTree.children(ExplorerTypes.ROOT)
	const mockBranchId = mockTree.id(mockBranch) :: string
	const beforeWatchConns = #signalConns
	const stopMock = mockTree.watch(mockBranchId, function() end)
	expect(#signalConns >= beforeWatchConns + 2, "watch attached ChildAdded and ChildRemoved connections")
	const watchStart = beforeWatchConns + 1
	const watchEnd = #signalConns
	expect.eq(pcall(stopMock), true, "stop() survives Parent access error on locked child")
	for i = watchStart, watchEnd do
		expect.eq(signalConns[i].connected, false, "ChildAdded/ChildRemoved still disconnected after locked child")
	end
	mockTree:Destroy()
	mockTree:Destroy() -- idempotent

	-- Flux.cleanup / Flux.dispose integration and custom properties adapter :Destroy(self) forwarding.
	const Flux = Helpers.Flux
	local customDestroyedSelf: any = nil
	local customPropAdapter: any = nil
	const scopedTree = InstanceTree.adapter({
		root = root,
		search = false,
		properties = function()
			customPropAdapter = {
				properties = function()
					return {}
				end,
				get = function()
					return nil
				end,
				Destroy = function(self: any)
					customDestroyedSelf = self
				end,
			}
			return customPropAdapter
		end,
	})
	expect.eq(scopedTree.search, nil, "search = false disables search")
	expect.eq(scopedTree.searchAsync, nil, "search = false disables searchAsync")
	const scope = Flux.scope(function()
		Flux.cleanup(scopedTree)
	end)
	scope:Destroy()
	expect.eq(customDestroyedSelf, customPropAdapter, "tree:Destroy() invokes custom properties:Destroy() with self")
	scopedTree:Destroy() -- idempotent

	const disposedTree = InstanceTree.adapter({ root = root })
	Flux.dispose(disposedTree)
	disposedTree:Destroy() -- idempotent

	stopA()
	stopB()
	tree:Destroy()
	env:destroy()
end)

test(
	"instance tree · search preserves unexpanded ids across refinements and evicts dropped or cleared matches",
	function()
		const env = Helpers.sert.env.new({ signalBehavior = "Immediate" })
		const root = env.Instance.new("Folder")
		root.Name = "SearchRoot"
		root.Parent = env.workspace

		const branch = env.Instance.new("Folder")
		branch.Name = "HiddenBranch"
		branch.Parent = root

		const alphaOne = env.Instance.new("Part")
		alphaOne.Name = "AlphaOne"
		alphaOne.Parent = branch

		const alphaTwo = env.Instance.new("Part")
		alphaTwo.Name = "AlphaTwo"
		alphaTwo.Parent = branch

		const tree = InstanceTree.adapter({ root = root, interval = 0.05 })

		-- Unexpanded children start without ids.
		expect.eq(tree.id(alphaOne), nil)
		expect.eq(tree.id(alphaTwo), nil)

		const broad = tree.search("Alpha")
		expect.eq(#broad, 2, "broad search finds both unexpanded parts")
		const idOne = tree.id(alphaOne)
		const idTwo = tree.id(alphaTwo)
		expect(idOne ~= nil and idTwo ~= nil, "search assigns ids to matched unexpanded descendants")

		-- Refining the query preserves matching ids and evicts dropped ones.
		const narrowed = tree.search("AlphaOne")
		expect.eq(#narrowed, 1)
		expect.eq(narrowed[1].id, idOne, "refining search keeps stable id for surviving match")
		expect.eq(tree.id(alphaOne), idOne)
		expect.eq(tree.id(alphaTwo), nil, "dropped search-only match is evicted")

		-- Kept match stays tracked as a search id and is evicted when later dropped or cleared.
		const switched = tree.search("AlphaTwo")
		expect.eq(#switched, 1)
		expect.eq(tree.id(alphaOne), nil, "kept search id is evicted once no longer matched")
		expect(tree.id(alphaTwo) ~= nil, "new match gets an id")

		expect.eq(#tree.search(""), 0)
		expect.eq(tree.id(alphaTwo), nil, "clearing search evicts remaining search-only ids")

		-- Aborted searchAsync must not evict ids from the superseding search.
		const bulk = env.Instance.new("Folder")
		bulk.Name = "Bulk"
		bulk.Parent = root
		for i = 1, 2050 do
			const filler = env.Instance.new("Folder")
			filler.Name = `Filler_{i}`
			filler.Parent = bulk
		end

		local asyncResult: { any }? = nil
		const co = coroutine.create(function()
			asyncResult = tree.searchAsync("Alpha")
		end)
		const okStart, startErr = coroutine.resume(co)
		expect(okStart, tostring(startErr))
		expect.eq(coroutine.status(co), "suspended", "searchAsync yields mid-scan over large tree")

		-- Superseding search discovers AlphaOne while the earlier searchAsync is suspended.
		const winning = tree.search("AlphaOne")
		expect.eq(#winning, 1)
		const winningId = winning[1].id
		expect.eq(tree.id(alphaOne), winningId)

		-- Resuming the aborted searchAsync returns empty and leaves winningId intact.
		Helpers.advance(0.05)
		expect.eq(asyncResult, {}, "superseded searchAsync returns empty")
		expect.eq(tree.id(alphaOne), winningId, "aborted searchAsync does not evict ids")

		tree:Destroy()
		env:destroy()
	end
)

test("instance tree · DescendantRemoving cleans un-IDd watched listeners and tears down forgotten watchers", function()
	const env = Helpers.sert.env.new({ signalBehavior = "Immediate" })
	const seam = Helpers.Testing.seam("InstanceTree")
	const root = env.Instance.new("Folder")
	root.Name = "WatchRoot"
	root.Parent = env.workspace

	const branch = env.Instance.new("Folder")
	branch.Name = "WatchedBranch"
	branch.Parent = root

	const unseenChild = env.Instance.new("Part")
	unseenChild.Name = "UnseenChild"
	unseenChild.Parent = branch

	const tree = InstanceTree.adapter({ root = root, interval = 0.05 })
	const branchId = tree.id(branch) :: string
	expect(branchId ~= nil)
	expect.eq(tree.id(unseenChild), nil, "child not yet described has no id")

	const beforeWatchListeners = seam.listenerCount(tree)
	local watchFires = 0
	const stopWatch = tree.watch(branchId, function()
		watchFires += 1
	end)
	expect(
		seam.listenerCount(tree) > beforeWatchListeners,
		"watch attaches listeners to unseen children before describe()"
	)

	-- Removing the watched branch from root cleans up both branch watchers and unseenChild listeners.
	branch.Parent = nil
	Helpers.advance(0.05)
	expect.eq(tree.id(branch), nil, "removed branch id is forgotten")
	expect.eq(seam.listenerCount(tree), 0, "DescendantRemoving cleans listening[unseenChild] even without an id")

	-- Mutating the detached branch must not fire the torn-down watcher.
	const firesAfterRemove = watchFires
	const lateChild = env.Instance.new("Part")
	lateChild.Name = "LateChild"
	lateChild.Parent = branch
	unseenChild.Name = "RenamedAfterDetach"
	Helpers.advance(0.1)
	expect.eq(watchFires, firesAfterRemove, "forget() tore down active watchers on departed branch")

	stopWatch() -- idempotent after forget teardown
	tree:Destroy()
	env:destroy()
end)

test("instance tree · isSelector dispatches comma unions and hyphenated pseudo-classes", function()
	const seam = Helpers.Testing.seam("InstanceTree")
	const function makeSig()
		return {
			Connect = function()
				return { Disconnect = function() end }
			end,
			Once = function()
				return { Disconnect = function() end }
			end,
		}
	end

	local mockRoot: any = nil
	const function makeMock(name: string, className: string): any
		return {
			Name = name,
			ClassName = className,
			Parent = mockRoot,
			ChildAdded = makeSig(),
			ChildRemoved = makeSig(),
			DescendantRemoving = makeSig(),
			Destroying = makeSig(),
			GetChildren = function()
				return {}
			end,
			GetDescendants = function()
				return {}
			end,
			FindFirstChildWhichIsA = function()
				return nil
			end,
			IsDescendantOf = function(_self: any, anc: any)
				return anc == mockRoot
			end,
			GetPropertyChangedSignal = makeSig,
		}
	end

	const queriedSelectors: { string } = {}
	const collectionQueries: { string } = {}
	const children: { any } = {}
	mockRoot = {
		Name = "SelectorRoot",
		ClassName = "Folder",
		ChildAdded = makeSig(),
		ChildRemoved = makeSig(),
		DescendantRemoving = makeSig(),
		Destroying = makeSig(),
		GetChildren = function()
			return table.clone(children)
		end,
		GetDescendants = function()
			return table.clone(children)
		end,
		IsDescendantOf = function(self: any, anc: any)
			return anc == self
		end,
		QueryDescendants = function(_self: any, selector: string)
			table.insert(queriedSelectors, selector)
			if selector == "Part, MeshPart" then
				return { children[1], children[2] }
			elseif selector == "BasePart:in-radius(10, Part)" or selector == "BasePart:in-radius(10)" then
				return { children[1] }
			end
			error("invalid selector")
		end,
	}

	const part = makeMock("Brick", "Part")
	const mesh = makeMock("Hull", "MeshPart")
	const literal = makeMock("Alpha, Beta", "Folder")
	table.insert(children, part)
	table.insert(children, mesh)
	table.insert(children, literal)

	seam.setCollectionFactory(function(query: string)
		table.insert(collectionQueries, query)
		return { Destroy = function() end }
	end)

	const tree = InstanceTree.adapter({ root = mockRoot, interval = 0.05 })

	const unionHits = tree.search("Part, MeshPart")
	expect.eq(#unionHits, 2, "comma union selector dispatches to QueryDescendants and returns both classes")
	expect.eq(queriedSelectors[1], "Part, MeshPart")
	expect.eq(collectionQueries[1], "Part, MeshPart")

	const pseudoWithComma = tree.search("BasePart:in-radius(10, Part)")
	expect.eq(#pseudoWithComma, 1, "hyphenated pseudo-class with comma dispatches to QueryDescendants")
	expect.eq(pseudoWithComma[1].name, "Brick")
	expect.eq(queriedSelectors[2], "BasePart:in-radius(10, Part)")
	expect.eq(collectionQueries[2], "BasePart:in-radius(10, Part)")

	const pseudoNoComma = tree.search("BasePart:in-radius(10)")
	expect.eq(#pseudoNoComma, 1, "hyphenated pseudo-class without comma still matches isSelector")
	expect.eq(pseudoNoComma[1].name, "Brick")
	expect.eq(queriedSelectors[3], "BasePart:in-radius(10)")
	expect.eq(collectionQueries[3], "BasePart:in-radius(10)")

	-- Literal name containing a comma falls back cleanly to substring search when QueryDescendants errors.
	const fallbackHits = tree.search("Alpha, Beta")
	expect.eq(#fallbackHits, 1, "comma literal name falls back to substring search when selector errors")
	expect.eq(fallbackHits[1].name, "Alpha, Beta")

	tree:Destroy()
end)

test(
	"instance tree · listenInstance survives locked/throwing signal attachment and refresh() flushes immediately",
	function()
		const env = Helpers.sert.env.new({ signalBehavior = "Immediate" })
		const root = env.Instance.new("Folder")
		root.Name = "Root"
		root.Parent = env.workspace

		const branch = env.Instance.new("Folder")
		branch.Name = "Branch"
		branch.Parent = root

		const leaf = env.Instance.new("Part")
		leaf.Name = "Leaf"
		leaf.Parent = branch

		-- Verify refresh() flushes immediately even inside a long throttle interval, cancelling pending timers.
		const tree = InstanceTree.adapter({ root = root, interval = 10 })
		const branchId = tree.id(branch) :: string
		expect.eq(#tree.roots:peek(), 1)

		local watchFires = 0
		const stopWatch = tree.watch(branchId, function()
			watchFires += 1
		end)

		-- First child/branch edits run on defer (establishing last = now), subsequent edits are throttled for 10s.
		const firstAdded = env.Instance.new("Folder")
		firstAdded.Name = "First"
		firstAdded.Parent = root
		leaf.Name = "LeafWarm"
		Helpers.advance(0.05)
		expect.eq(#tree.roots:peek(), 2)
		expect.eq(watchFires, 1)

		const secondAdded = env.Instance.new("Folder")
		secondAdded.Name = "Second"
		secondAdded.Parent = root
		leaf.Name = "LeafUpdated"
		Helpers.advance(0.1)
		expect.eq(#tree.roots:peek(), 2, "regular event stays throttled during 10s cooldown")
		expect.eq(watchFires, 1, "branch watch stays throttled during 10s cooldown")

		-- refresh() flushes both roots and branch watchers immediately and cancels the pending timer.
		tree.refresh()
		expect.eq(#tree.roots:peek(), 3, "refresh() updates roots immediately despite active throttle")
		expect.eq(watchFires, 2, "refresh() triggers active branch watchers immediately")

		-- Regular events right after refresh() respect the new throttle timestamp, and cancelled pending timers do not double-fire.
		const thirdAdded = env.Instance.new("Folder")
		thirdAdded.Name = "Third"
		thirdAdded.Parent = root
		Helpers.advance(5)
		expect.eq(#tree.roots:peek(), 3, "post-refresh regular event remains throttled during cooldown")
		expect.eq(watchFires, 2, "cancelled pending timer does not double-fire after refresh()")
		Helpers.advance(5.1)
		expect.eq(#tree.roots:peek(), 4, "post-refresh regular event fires after interval")

		stopWatch()
		tree:Destroy()
		env:destroy()

		-- listenInstance survives RobloxLocked-like __index failures and throwing :Connect on signals.
		const function makeSig()
			return {
				Connect = function()
					return { Disconnect = function() end }
				end,
				Once = function()
					return { Disconnect = function() end }
				end,
			}
		end

		local mockRoot: any = nil
		const lockedChild = setmetatable({
			Name = "LockedChild",
			ClassName = "Part",
			IsDescendantOf = function(_self: any, anc: any)
				return anc == mockRoot
			end,
			GetChildren = function()
				return {}
			end,
			FindFirstChildWhichIsA = function()
				return nil
			end,
		}, {
			__index = function(_self, key: string)
				if key == "Parent" then
					return mockRoot
				end
				error(`The current thread cannot access locked signal {key}`)
			end,
		})
		const throwingConnectChild = {
			Name = "ThrowingConnect",
			ClassName = "Part",
			GetPropertyChangedSignal = function()
				return {
					Connect = function()
						error("signal Connect failed")
					end,
				}
			end,
			ChildAdded = {
				Connect = function()
					error("ChildAdded Connect failed")
				end,
			},
			ChildRemoved = {
				Connect = function()
					error("ChildRemoved Connect failed")
				end,
			},
			IsDescendantOf = function(_self: any, anc: any)
				return anc == mockRoot
			end,
			GetChildren = function()
				return {}
			end,
			FindFirstChildWhichIsA = function()
				return nil
			end,
		}
		throwingConnectChild.Parent = nil :: any

		mockRoot = {
			Name = "MockRoot",
			ClassName = "Folder",
			ChildAdded = makeSig(),
			ChildRemoved = makeSig(),
			DescendantRemoving = makeSig(),
			Destroying = makeSig(),
			GetChildren = function()
				return { lockedChild, throwingConnectChild }
			end,
			GetDescendants = function()
				return { lockedChild, throwingConnectChild }
			end,
			IsDescendantOf = function(self: any, anc: any)
				return anc == self
			end,
		}
		throwingConnectChild.Parent = mockRoot

		local childAddedCb: ((any) -> ())? = nil
		mockRoot.ChildAdded = {
			Connect = function(_self: any, fn: (any) -> ())
				childAddedCb = fn
				return { Disconnect = function() end }
			end,
		}

		const okAdapter, lockedTree = pcall(InstanceTree.adapter, { root = mockRoot, interval = 0.05 })
		expect.eq(okAdapter, true, "adapter tolerates locked/throwing child signals")
		if okAdapter and lockedTree ~= nil then
			expect.eq(#lockedTree.roots:peek(), 2)
			if childAddedCb ~= nil then
				const okFire = pcall(childAddedCb, lockedChild)
				expect.eq(okFire, true, "ChildAdded listenInstance survives locked child")
			end
			lockedTree:Destroy()
		end
	end
)

test("instance tree · re-entrant DescendantRemoving during flushPendingForget forgets all departed nodes", function()
	const makeSig = function()
		const list: { (any) -> () } = {}
		return {
			Connect = function(_self: any, fn: (any) -> ())
				table.insert(list, fn)
				return {
					Disconnect = function()
						const idx = table.find(list, fn)
						if idx ~= nil then
							table.remove(list, idx)
						end
					end,
				}
			end,
			Fire = function(_self: any, ...: any)
				for _, fn in table.clone(list) do
					fn(...)
				end
			end,
		}
	end

	local mockRoot: any
	local childC: any
	local reentrantFired = false
	const descRemoving = makeSig()

	const function makeNode(name: string, triggerReentrantOnDisconnect: boolean): any
		local insideRoot = true
		const node: any = {
			Name = name,
			ClassName = "Folder",
			ChildAdded = makeSig(),
			ChildRemoved = makeSig(),
			Destroying = makeSig(),
			GetChildren = function()
				return {}
			end,
			GetDescendants = function()
				return {}
			end,
			FindFirstChildWhichIsA = function()
				return nil
			end,
			IsDescendantOf = function(_self: any, anc: any)
				return insideRoot and anc == mockRoot
			end,
			GetPropertyChangedSignal = function(_self: any, _prop: string)
				return {
					Connect = function(_s: any, _fn: any)
						return {
							Disconnect = function()
								if triggerReentrantOnDisconnect and not reentrantFired then
									reentrantFired = true
									childC._detach()
									descRemoving:Fire(childC)
								end
							end,
						}
					end,
				}
			end,
			_detach = function()
				insideRoot = false
			end,
		}
		return node
	end

	const childA = makeNode("ChildA", true)
	const childB = makeNode("ChildB", false)
	childC = makeNode("ChildC", false)

	mockRoot = {
		Name = "ReentrantRoot",
		ClassName = "Folder",
		ChildAdded = makeSig(),
		ChildRemoved = makeSig(),
		DescendantRemoving = descRemoving,
		Destroying = makeSig(),
		GetChildren = function()
			return { childA, childB, childC }
		end,
		GetDescendants = function()
			return { childA, childB, childC }
		end,
		IsDescendantOf = function(self: any, anc: any)
			return anc == self
		end,
	}
	childA.Parent = mockRoot
	childB.Parent = mockRoot
	childC.Parent = mockRoot

	const tree = InstanceTree.adapter({ root = mockRoot, interval = 0.05 })
	expect.eq(#tree.roots:peek(), 3)
	expect(tree.id(childA) ~= nil)
	expect(tree.id(childB) ~= nil)
	expect(tree.id(childC) ~= nil)

	-- Queue childA and childB; forgetting childA fires re-entrant DescendantRemoving(childC).
	childA._detach()
	childB._detach()
	descRemoving:Fire(childA)
	descRemoving:Fire(childB)

	Helpers.advance(0.05)
	Helpers.advance(0.05)

	expect.eq(reentrantFired, true, "re-entrant DescendantRemoving fired during flushPendingForget")
	expect.eq(tree.id(childA), nil, "childA forgotten")
	expect.eq(tree.id(childB), nil, "childB forgotten without sparse-array skip")
	expect.eq(tree.id(childC), nil, "re-entrantly queued childC forgotten on next flush")

	tree:Destroy()
end)

test("InstanceTree · abandoned adapter collects without ephemeron leak in activeAdapters", function()
	const collect = if game ~= nil then nil else (_G :: any).collectgarbage
	if type(collect) ~= "function" then
		return
	end
	const weak: { [number]: any } = setmetatable({}, { __mode = "v" }) :: any
	do
		const function makeSig()
			return {
				Connect = function(_self: any, _fn: any)
					return { Disconnect = function() end }
				end,
				Once = function(_self: any, _fn: any)
					return { Disconnect = function() end }
				end,
			}
		end
		const root: any = {
			Name = "GcRoot",
			ClassName = "Folder",
			ChildAdded = makeSig(),
			ChildRemoved = makeSig(),
			DescendantRemoving = makeSig(),
			Destroying = makeSig(),
			GetChildren = function()
				return {}
			end,
			GetDescendants = function()
				return {}
			end,
			IsDescendantOf = function(self: any, anc: any)
				return anc == self
			end,
		}
		const tree = InstanceTree.adapter({ root = root, interval = 0.05 })
		weak[1] = tree
		weak[2] = root
	end
	collect("collect")
	collect("collect")
	expect.eq(weak[1], nil, "abandoned InstanceTree adapter must be garbage collected")
	expect.eq(weak[2], nil, "abandoned InstanceTree mock root must be garbage collected")
end)

test("instance tree · frozen handle, refcounted root watchers, and post-destroy search guard", function()
	const function makeSig()
		return {
			Connect = function(_self: any, _fn: any)
				return { Disconnect = function() end }
			end,
			Once = function(_self: any, _fn: any)
				return { Disconnect = function() end }
			end,
		}
	end
	const folder: any = {
		Name = "Branch",
		ClassName = "Folder",
		ChildAdded = makeSig(),
		ChildRemoved = makeSig(),
		GetChildren = function()
			return {}
		end,
		IsDescendantOf = function(self: any, anc: any)
			return anc == self.Parent
		end,
	}
	const root: any = {
		Name = "Root",
		ClassName = "Folder",
		ChildAdded = makeSig(),
		ChildRemoved = makeSig(),
		DescendantRemoving = makeSig(),
		Destroying = makeSig(),
		GetChildren = function()
			return { folder }
		end,
		GetDescendants = function()
			return { folder }
		end,
		IsDescendantOf = function(self: any, anc: any)
			return anc == self
		end,
	}
	folder.Parent = root

	const tree = InstanceTree.adapter({ root = root })
	expect.eq(table.isfrozen(tree), true, "InstanceTree adapter handle is frozen")

	local rootHits = 0
	const function onRoot()
		rootHits += 1
	end
	const stopA = tree.watch(InstanceTree.ROOT, onRoot)
	const stopB = tree.watch(InstanceTree.ROOT, onRoot)
	stopA()
	tree.refresh()
	expect.eq(rootHits, 1, "stopping first duplicate root watcher keeps second active")
	stopB()

	tree:Destroy()
	const afterDestroy = (tree.search :: any)("Branch")
	expect.eq(#afterDestroy, 0, "post-Destroy search returns empty without repopulating internal maps")
	expect.eq(tree.id(folder), nil)
end)

test(
	"instance tree · post-destroy children(InstanceTree.ROOT) returns empty without repopulating internal maps",
	function()
		const env = Helpers.sert.env.new({ signalBehavior = "Immediate" })
		const root = env.Instance.new("Folder")
		root.Name = "Root"
		root.Parent = env.workspace

		const child = env.Instance.new("Folder")
		child.Name = "Branch"
		child.Parent = root

		const tree = InstanceTree.adapter({ root = root, interval = 0.05 })
		const beforeId = tree.id(child)
		expect(beforeId ~= nil, "root child has an id before destroy")
		expect.eq(#tree.children(InstanceTree.ROOT), 1)

		tree:Destroy()
		expect.eq(tree.id(child), nil, "Destroy() clears ids map")
		expect.eq(tree.instance(beforeId :: string), nil, "Destroy() clears instances map")

		const afterChildren = tree.children(InstanceTree.ROOT)
		expect.eq(#afterChildren, 0, "post-Destroy children(ROOT) returns empty table")
		expect.eq(tree.id(child), nil, "post-Destroy children(ROOT) must not repopulate ids")
		expect.eq(tree.instance(beforeId :: string), nil, "post-Destroy children(ROOT) must not repopulate instances")

		env:destroy()
	end
)

test("instance tree · searchAsync cancelled via setActive(false) evicts slice-1 matches", function()
	const env = Helpers.sert.env.new({ signalBehavior = "Immediate" })
	const root = env.Instance.new("Folder")
	root.Name = "SearchCancelRoot"
	root.Parent = env.workspace

	const bulkFolder = env.Instance.new("Folder")
	bulkFolder.Name = "Bulk"
	bulkFolder.Parent = root

	local earlyNeedle: any = nil
	for i = 1, 2100 do
		const item = env.Instance.new("Folder")
		if i == 1 then
			item.Name = "EarlyNeedle"
			earlyNeedle = item
		else
			item.Name = "Filler"
		end
		item.Parent = bulkFolder
	end

	const tree = InstanceTree.adapter({ root = root, interval = 0.05 })
	expect.eq(tree.id(earlyNeedle), nil, "unexpanded descendant has no id before searchAsync")

	local cancelledHits: any = { sentinel = true }
	const searchThread = coroutine.create(function()
		cancelledHits = (tree.searchAsync :: any)("EarlyNeedle")
	end)
	const okStart, errStart = coroutine.resume(searchThread)
	expect.eq(okStart, true, tostring(errStart))
	-- A busy machine can use up the time budget before the first match.
	while tree.id(earlyNeedle) == nil and coroutine.status(searchThread) == "suspended" do
		Helpers.advance(0)
	end
	expect.eq(coroutine.status(searchThread), "suspended", "searchAsync yields after slice 1")

	const slice1Id = tree.id(earlyNeedle)
	expect(slice1Id ~= nil, "slice-1 match registers a search id before yielding")
	expect.eq(tree.instance(slice1Id :: string), earlyNeedle)

	tree.setActive(false)
	Helpers.advance(0.05)

	expect.eq(coroutine.status(searchThread), "dead", "cancelled searchAsync resumes and exits cleanly")
	expect.eq(cancelledHits, {}, "setActive(false) cancels in-flight searchAsync with empty results")
	expect.eq(tree.id(earlyNeedle), nil, "cancelled searchAsync evicts slice-1 match from ids")
	expect.eq(tree.instance(slice1Id :: string), nil, "cancelled searchAsync evicts slice-1 match from instances")

	tree:Destroy()
	env:destroy()
end)

test("instance tree · same-tick reparent + unwatch under Deferred signals leaks zero listeners", function()
	const seam = Helpers.Testing.seam("InstanceTree")
	const env = Helpers.sert.env.new({ signalBehavior = "Deferred" })
	const root = env.Instance.new("Folder")
	root.Name = "DeferredWatchRoot"
	root.Parent = env.workspace

	const branchA = env.Instance.new("Folder")
	branchA.Name = "BranchA"
	branchA.Parent = root
	const branchB = env.Instance.new("Folder")
	branchB.Name = "BranchB"
	branchB.Parent = root
	const unwatched = env.Instance.new("Folder")
	unwatched.Name = "Unwatched"
	unwatched.Parent = root

	const childA = env.Instance.new("Part")
	childA.Name = "ChildA"
	childA.Parent = branchA

	const tree = InstanceTree.adapter({
		root = root,
		interval = 0.05,
	})
	const baseline = seam.listenerCount(tree)
	expect(baseline > 0, "root children have baseline listeners")

	const aId = tree.id(branchA) :: string
	const bId = tree.id(branchB) :: string
	const stopA1 = tree.watch(aId, function() end)
	const stopA2 = tree.watch(aId, function() end)
	const withOneChild = seam.listenerCount(tree)
	expect(withOneChild > baseline, "watching branchA attaches listeners to childA")

	-- Child added after watch starts is also tracked via ChildAdded once Deferred signals flush.
	const childAdded = env.Instance.new("Part")
	childAdded.Name = "ChildAddedLater"
	childAdded.Parent = branchA
	env:flush()
	Helpers.advance(0.05)
	const withTwoChildren = seam.listenerCount(tree)
	expect(withTwoChildren > withOneChild, "ChildAdded attaches listeners to childAdded")

	local removedFiredBeforeStop = false
	const probeRemoved = branchA.ChildRemoved:Connect(function()
		removedFiredBeforeStop = true
	end)

	-- Same-tick reparent to an unwatched folder inside root (so DescendantRemoving never fires)
	-- followed by stopping all watchers on branchA BEFORE Deferred ChildRemoved fires.
	childA.Parent = unwatched
	childAdded.Parent = unwatched
	expect.eq(removedFiredBeforeStop, false, "Deferred ChildRemoved has not fired yet before unwatch")
	stopA1()
	stopA2()
	probeRemoved:Disconnect()

	expect.eq(
		seam.listenerCount(tree),
		baseline,
		"stopping last watcher immediately unlistens children reparented before Deferred ChildRemoved"
	)
	env:flush()
	Helpers.advance(0.1)
	expect.eq(
		seam.listenerCount(tree),
		baseline,
		"listener count stays at baseline after deferred flush with children still inside root"
	)

	-- Same-tick handoff across two watched branches (branchA -> branchB -> unwatched) + stopping both.
	childA.Parent = branchA
	env:flush()
	Helpers.advance(0.05)
	const stopA3 = tree.watch(aId, function() end)
	const stopB = tree.watch(bId, function() end)
	expect(seam.listenerCount(tree) > baseline, "re-watching branchA listens to childA again")

	childA.Parent = branchB
	stopA3()
	expect(seam.listenerCount(tree) > baseline, "handoff to watched branchB keeps childA listened")
	childA.Parent = unwatched
	stopB()
	expect.eq(
		seam.listenerCount(tree),
		baseline,
		"stopping branchB cleans up childA handed off before Deferred ChildAdded/ChildRemoved fired"
	)

	-- Clearing remaining root children reaches exact listenerCount == 0.
	branchA.Parent = nil
	branchB.Parent = nil
	unwatched.Parent = nil
	env:flush()
	Helpers.advance(0.1)
	expect.eq(seam.listenerCount(tree), 0, "listenerCount reaches 0 with zero leaked listeners")

	tree:Destroy()
	env:destroy()
end)

test(
	"instance tree · concurrent handleAdded/handleRemoved during yielded searchAsync keeps exact searchMatchCount and preserves new matches",
	function()
		const seam = Helpers.Testing.seam("InstanceTree")
		const env = Helpers.sert.env.new({ signalBehavior = "Immediate" })
		const root = env.Instance.new("Folder")
		root.Name = "AsyncLiveSearchRoot"
		root.Parent = env.workspace

		const keepA = env.Instance.new("Part")
		keepA.Name = "KeepA"
		keepA:AddTag("LiveAsyncTag")
		keepA.Parent = root

		const dropB = env.Instance.new("Part")
		dropB.Name = "DropB"
		dropB:AddTag("LiveAsyncTag")
		dropB.Parent = root

		-- 2005 filtered-out tagged parts force searchAsync to yield across SEARCH_SLICE (2000) without hitting SEARCH_LIMIT.
		const skipFolder = env.Instance.new("Folder")
		skipFolder.Name = "SkipHolder"
		skipFolder.Parent = root
		for i = 1, 2005 do
			const skipped = env.Instance.new("Part")
			skipped.Name = "Skip"
			skipped:AddTag("LiveAsyncTag")
			skipped.Parent = skipFolder
		end

		const slice2C = env.Instance.new("Part")
		slice2C.Name = "Slice2C"
		slice2C:AddTag("LiveAsyncTag")
		slice2C.Parent = root

		const created = fakeCollections()

		const tree = InstanceTree.adapter({
			root = root,
			interval = 0.05,
			include = function(instance: Instance): boolean
				return instance.Name ~= "Skip"
			end,
		})

		const ok, err = pcall(function()
			-- Initial sync search attaches the live searchCollection for this selector query.
			const initial = tree.search("Part.LiveAsyncTag")
			expect.eq(names(tree, initial), { "DropB", "KeepA", "Slice2C" })
			expect.eq(seam.hasSearchCollection(tree), true)
			expect.eq(seam.searchMatchCount(tree), 3, "initial searchMatchCount is 3")
			expect.eq(#created, 1)
			const col = created[1]

			-- Start chunked searchAsync for the same query while the live collection is active.
			local asyncHits: any = nil
			const searchThread = coroutine.create(function()
				asyncHits = (tree.searchAsync :: any)("Part.LiveAsyncTag")
			end)
			const okStart, errStart = coroutine.resume(searchThread)
			expect.eq(okStart, true, tostring(errStart))
			expect.eq(coroutine.status(searchThread), "suspended", "searchAsync yields mid-query")

			-- While yielded:
			-- 1) Add a brand-new matching Part (absent from the QueryDescendants snapshot).
			const addedDuringYield = env.Instance.new("Part")
			addedDuringYield.Name = "AddedDuringYield"
			addedDuringYield:AddTag("LiveAsyncTag")
			addedDuringYield.Parent = root
			col.fireAdded(addedDuringYield)

			-- 2) Remove tag from dropB (still a descendant of root, already collected in slice 1).
			dropB:RemoveTag("LiveAsyncTag")
			col.fireRemoved(dropB)

			-- 3) Fire an OnAdded for slice2C before slice 2 visits it (must not double-count).
			col.fireAdded(slice2C)

			-- 4) Add and then remove a transient match during the same yield (must not survive).
			const transient = env.Instance.new("Part")
			transient.Name = "Transient"
			transient:AddTag("LiveAsyncTag")
			transient.Parent = root
			col.fireAdded(transient)
			transient:RemoveTag("LiveAsyncTag")
			col.fireRemoved(transient)

			-- Resume searchAsync and wait for completion.
			finishes(searchThread, "searchAsync completes after yield")
			expect.eq(
				names(tree, asyncHits),
				{ "AddedDuringYield", "KeepA", "Slice2C" },
				"returned hits preserve newly added match, keep slice2C once, and drop untagged/transient rows"
			)
			expect.eq(seam.searchMatchCount(tree), 3, "searchMatchCount matches exact surviving match count")
			expect(tree.id(addedDuringYield) ~= nil, "newly added match keeps a valid search id")

			-- Flush any throttled version bump from the yield, then verify searchMatched accurately tracks the final set.
			Helpers.advance(0.1)
			const vAfter = tree.searchVersion:peek()
			col.fireAdded(keepA)
			col.fireAdded(slice2C)
			col.fireAdded(addedDuringYield)
			col.fireRemoved(dropB)
			Helpers.advance(0.1)
			expect.eq(tree.searchVersion:peek(), vAfter, "echoes for committed matches and dropped row do not bump")
			expect.eq(seam.searchMatchCount(tree), 3, "searchMatchCount stays exact after echoes")

			-- Removing the newly added match decrements searchMatchCount and bumps searchVersion.
			col.fireRemoved(addedDuringYield)
			Helpers.advance(0.1)
			expect.eq(seam.searchMatchCount(tree), 2, "removing newly added match decrements searchMatchCount to 2")
			expect(tree.searchVersion:peek() > vAfter, "removing newly added match bumps searchVersion")

			-- A cancelled searchAsync (superseded by sync search) must not corrupt the newer search's searchMatchCount.
			const staleThread = coroutine.create(function()
				return (tree.searchAsync :: any)("Part.LiveAsyncTag")
			end)
			const okStale, errStale = coroutine.resume(staleThread)
			expect.eq(okStale, true, tostring(errStale))
			expect.eq(coroutine.status(staleThread), "suspended")

			const freshHits = tree.search("Part.LiveAsyncTag")
			expect.eq(#freshHits, 3)
			expect.eq(seam.searchMatchCount(tree), 3)

			finishes(staleThread)
			expect.eq(seam.searchMatchCount(tree), 3, "cancelled searchAsync leaves newer searchMatchCount untouched")
		end)

		seam.setCollectionFactory(nil)
		tree:Destroy()
		env:destroy()
		if not ok then
			error(err)
		end
	end
)

test("instance tree · inline properties inherits options.canEdit unless overridden", function()
	const env = Helpers.sert.env.new({ signalBehavior = "Immediate" })
	const root = env.Instance.new("Folder")
	root.Name = "CanEditRoot"
	root.Parent = env.workspace

	const part = env.Instance.new("Part")
	part.Name = "Target"
	part.Parent = root

	const treeEdit = Helpers.Flux.signal(false)
	const treeTrue = InstanceTree.adapter({
		root = root,
		canEdit = treeEdit,
		properties = true,
	})
	const propsTrue = treeTrue.properties :: any
	const targetId = treeTrue.id(part) :: string
	expect.eq(propsTrue.canEdit, treeEdit, "properties = true inherits options.canEdit")
	expect.eq({ propsTrue.set({ targetId }, "Name", "Blocked") }, { false, "Editing is disabled" })
	expect.eq(part.Name, "Target")
	treeEdit:set(true)
	expect.eq({ propsTrue.set({ targetId }, "Name", "RenamedA") }, { true })
	expect.eq(part.Name, "RenamedA")
	treeTrue:Destroy()

	treeEdit:set(false)
	const treeTable = InstanceTree.adapter({
		root = root,
		canEdit = treeEdit,
		properties = { interval = 0.25 },
	})
	const propsTable = treeTable.properties :: any
	const targetId2 = treeTable.id(part) :: string
	expect.eq(propsTable.canEdit, treeEdit, "properties table inherits options.canEdit when omitted")
	expect.eq({ propsTable.set({ targetId2 }, "Name", "Blocked2") }, { false, "Editing is disabled" })
	treeTable:Destroy()

	const overrideEdit = Helpers.Flux.signal(true)
	const treeOverride = InstanceTree.adapter({
		root = root,
		canEdit = treeEdit,
		properties = { canEdit = overrideEdit },
	})
	const propsOverride = treeOverride.properties :: any
	const targetId3 = treeOverride.id(part) :: string
	expect.eq(propsOverride.canEdit, overrideEdit, "explicit properties.canEdit takes precedence")
	expect.eq({ propsOverride.set({ targetId3 }, "Name", "RenamedB") }, { true })
	expect.eq(part.Name, "RenamedB")
	treeOverride:Destroy()

	treeEdit:set(true)
	const treeFalse = InstanceTree.adapter({
		root = root,
		canEdit = treeEdit,
		properties = { canEdit = false },
	})
	const propsFalse = treeFalse.properties :: any
	const targetId4 = treeFalse.id(part) :: string
	expect.eq(propsFalse.canEdit, false, "explicit properties.canEdit = false is not overwritten by options.canEdit")
	expect.eq({ propsFalse.set({ targetId4 }, "Name", "BlockedFalse") }, { false, "Editing is disabled" })
	expect.eq(part.Name, "RenamedB")
	treeFalse:Destroy()

	env:destroy()
end)

test("instance tree · setActive pauses and resumes owned properties polling", function()
	const env = Helpers.sert.env.new({ signalBehavior = "Immediate" })
	const root = env.Instance.new("Folder")
	root.Name = "ActivePollRoot"
	root.Parent = env.workspace

	const partA = env.Instance.new("Part")
	partA.Name = "PartA"
	partA.Parent = root
	const partB = env.Instance.new("Part")
	partB.Name = "PartB"
	partB.Parent = root

	const tree = InstanceTree.adapter({
		root = root,
		interval = 0.05,
		properties = { interval = 0.05 },
	})
	const props = tree.properties :: any
	const idA = tree.id(partA) :: string
	const idB = tree.id(partB) :: string

	const eventsA: { string } = {}
	const stopA = props.watch(idA, function(name: string?)
		table.insert(eventsA, name or "")
	end)

	partA:AddTag("BeforePause")
	Helpers.advance(0.06)
	expect.eq(eventsA, { ExplorerTypes.TAGS }, "active owned properties adapter polls silent tag changes")

	tree.setActive(false)
	partA:AddTag("DuringPause")
	const eventsB: { string } = {}
	const stopB = props.watch(idB, function(name: string?)
		table.insert(eventsB, name or "")
	end)
	partB:AddTag("AddedWhilePaused")
	Helpers.advance(0.3)
	expect.eq(#eventsA, 1, "setActive(false) stops polling existing watches on owned properties adapter")
	expect.eq(#eventsB, 0, "watches registered while paused do not poll until reactivated")

	tree.setActive(true)
	Helpers.advance(0.06)
	expect.eq(#eventsA, 2, "setActive(true) resumes polling for existing watches")
	expect.eq(eventsA[2], ExplorerTypes.TAGS)
	expect.eq(eventsB, { ExplorerTypes.TAGS }, "setActive(true) resumes polling for watches added while paused")

	stopA()
	stopB()
	tree:Destroy()

	-- Custom unowned property adapter without setActive works cleanly across tree.setActive toggles.
	const customTree = InstanceTree.adapter({
		root = root,
		properties = function()
			return {
				properties = function()
					return {}
				end,
				get = function()
					return nil
				end,
			}
		end,
	})
	customTree.setActive(false)
	customTree.setActive(true)
	customTree:Destroy()
	env:destroy()
end)

test(
	"instance tree · cold searchAsync tracks live adds and removals across yield slices and cleans up on error",
	function()
		const seam = Helpers.Testing.seam("InstanceTree")
		const env = Helpers.sert.env.new({ signalBehavior = "Immediate" })
		const root = env.Instance.new("Folder")
		root.Name = "ColdAsyncRoot"
		root.Parent = env.workspace

		const keepA = env.Instance.new("Part")
		keepA.Name = "KeepA"
		keepA:AddTag("ColdTag")
		keepA.Parent = root

		const dropB = env.Instance.new("Part")
		dropB.Name = "DropB"
		dropB:AddTag("ColdTag")
		dropB.Parent = root

		const fillerFolder = env.Instance.new("Folder")
		fillerFolder.Name = "Filler"
		fillerFolder.Parent = root
		for i = 1, 2005 do
			const skip = env.Instance.new("Part")
			skip.Name = "Skip"
			skip:AddTag("ColdTag")
			skip.Parent = fillerFolder
		end

		const slice2C = env.Instance.new("Part")
		slice2C.Name = "Slice2C"
		slice2C:AddTag("ColdTag")
		slice2C.Parent = root

		const created = fakeCollections()

		const tree = InstanceTree.adapter({
			root = root,
			interval = 0.05,
			include = function(instance: Instance): boolean
				return instance.Name ~= "Skip"
			end,
		})

		const ok, err = pcall(function()
			-- Cold searchAsync: no prior search has attached a searchCollection yet.
			expect.eq(seam.hasSearchCollection(tree), false, "starts cold without searchCollection")
			local asyncHits: any = nil
			const searchThread = coroutine.create(function()
				asyncHits = (tree.searchAsync :: any)("Part.ColdTag")
			end)
			const okStart, errStart = coroutine.resume(searchThread)
			expect.eq(okStart, true, tostring(errStart))
			expect.eq(coroutine.status(searchThread), "suspended", "cold searchAsync yields after slice 1")
			expect.eq(
				seam.hasSearchCollection(tree),
				true,
				"cold searchAsync attaches searchCollection before yielding"
			)
			expect.eq(#created, 1)
			const col = created[1]

			const addedDuringYield = env.Instance.new("Part")
			addedDuringYield.Name = "AddedCold"
			addedDuringYield:AddTag("ColdTag")
			addedDuringYield.Parent = root
			col.fireAdded(addedDuringYield)

			dropB:RemoveTag("ColdTag")
			col.fireRemoved(dropB)

			finishes(searchThread)
			expect.eq(
				names(tree, asyncHits),
				{ "AddedCold", "KeepA", "Slice2C" },
				"cold searchAsync reconciles live additions and removals across yield slices"
			)
			expect.eq(seam.searchMatchCount(tree), 3)
		end)

		seam.setCollectionFactory(nil)
		tree:Destroy()

		-- Error path: QueryDescendants throwing clears the preemptively attached searchCollection.
		if ok then
			const failed = fakeCollections()
			const makeSig = function()
				return {
					Connect = function()
						return { Disconnect = function() end }
					end,
					Once = function()
						return { Disconnect = function() end }
					end,
				}
			end
			const fakeChild: any = {
				Name = ".BadSelectorMatch",
				ClassName = "Folder",
				GetChildren = function()
					return {}
				end,
				FindFirstChildWhichIsA = function()
					return nil
				end,
				IsDescendantOf = function(self: any, anc: any)
					return anc == self.Parent
				end,
			}
			const fakeRoot: any = {
				Name = "ErrRoot",
				ClassName = "Folder",
				ChildAdded = makeSig(),
				ChildRemoved = makeSig(),
				DescendantRemoving = makeSig(),
				Destroying = makeSig(),
				GetChildren = function()
					return { fakeChild }
				end,
				GetDescendants = function()
					return { fakeChild }
				end,
				QueryDescendants = function()
					error("invalid selector")
				end,
				IsDescendantOf = function(self: any, anc: any)
					return anc == self
				end,
			}
			fakeChild.Parent = fakeRoot
			const errTree = InstanceTree.adapter({ root = fakeRoot })
			const fallbackHits = searchAsync(errTree, ".BadSelectorMatch")
			expect.eq(#fallbackHits, 1, "falls back to descendant name scan when QueryDescendants errors")
			expect.eq(
				failed[1].destroyed,
				true,
				"clears preemptively attached searchCollection on QueryDescendants error"
			)
			expect.eq(seam.hasSearchCollection(errTree), false)
			errTree:Destroy()
			seam.setCollectionFactory(nil)
		end

		env:destroy()
		if not ok then
			error(err)
		end
	end
)

test("instance tree · linear-time search trim and guarded watch ChildAdded/ChildRemoved Connect", function()
	const makeSig = function()
		return {
			Connect = function()
				return { Disconnect = function() end }
			end,
			Once = function()
				return { Disconnect = function() end }
			end,
		}
	end
	local addedDisconnected = false
	const badAdded: any = {
		Name = "BadAdded",
		ClassName = "Folder",
		ChildAdded = {
			Connect = function()
				error("ChildAdded denied")
			end,
		},
		ChildRemoved = makeSig(),
		GetChildren = function()
			return {}
		end,
		FindFirstChildWhichIsA = function()
			return nil
		end,
		IsDescendantOf = function(self: any, anc: any)
			return anc == self.Parent
		end,
	}
	const badRemoved: any = {
		Name = "BadRemoved",
		ClassName = "Folder",
		ChildAdded = {
			Connect = function()
				return {
					Disconnect = function()
						addedDisconnected = true
					end,
				}
			end,
		},
		ChildRemoved = {
			Connect = function()
				error("ChildRemoved denied")
			end,
		},
		GetChildren = function()
			return {}
		end,
		FindFirstChildWhichIsA = function()
			return nil
		end,
		IsDescendantOf = function(self: any, anc: any)
			return anc == self.Parent
		end,
	}
	const root: any = {
		Name = "TrimAndGuardRoot",
		ClassName = "Folder",
		ChildAdded = makeSig(),
		ChildRemoved = makeSig(),
		DescendantRemoving = makeSig(),
		Destroying = makeSig(),
		GetChildren = function()
			return { badAdded, badRemoved }
		end,
		GetDescendants = function()
			return { badAdded, badRemoved }
		end,
		IsDescendantOf = function(self: any, anc: any)
			return anc == self
		end,
	}
	badAdded.Parent = root
	badRemoved.Parent = root

	const tree = InstanceTree.adapter({ root = root })

	const padded = string.rep(" ", 20000) .. "BadAdded" .. string.rep(" \t\r\n", 5000)
	const hits = (tree.search :: any)(padded)
	expect.eq(#hits, 1, "O(N) trim strips large leading/trailing ASCII whitespace")
	expect.eq(hits[1].name, "BadAdded")
	const blanks = (tree.search :: any)(string.rep(" \t\r\n\v\f", 5000))
	expect.eq(#blanks, 0, "O(N) trim returns empty for all-whitespace query")

	const idBadAdded = tree.id(badAdded) :: string
	const idBadRemoved = tree.id(badRemoved) :: string
	const stop1 = tree.watch(idBadAdded, function() end)
	const stop2 = tree.watch(idBadRemoved, function() end)
	expect.eq(addedDisconnected, true, "rolls back ChildAdded connection when ChildRemoved:Connect fails")
	stop1()
	stop2()

	tree:Destroy()
end)

test(
	"instance tree · move/paste check canEdit before target existence + TOCTOU, post-Destroy request guard, setActive(false) timer cancel, and interval guard",
	function()
		const env = Helpers.sert.env.new({ signalBehavior = "Immediate" })
		const root = env.Instance.new("Folder")
		root.Name = "GuardRoot"
		root.Parent = env.workspace

		const folderA = env.Instance.new("Folder")
		folderA.Name = "FolderA"
		folderA.Parent = root

		const folderB = env.Instance.new("Folder")
		folderB.Name = "FolderB"
		folderB.Parent = root

		const item = env.Instance.new("Part")
		item.Name = "Item"
		item.Parent = folderA

		-- Move/paste check alive and canEdit before resolving parent/target, avoiding leaks and TOCTOU.
		local allowEdit = false
		local canEditCalls = 0
		local unparentOnCheck: Instance? = nil
		local moveCalls = 0
		local pasteCalls = 0
		const tree = InstanceTree.adapter({
			root = root,
			interval = 10,
			canEdit = function(): boolean
				canEditCalls += 1
				if unparentOnCheck ~= nil then
					unparentOnCheck.Parent = nil
					unparentOnCheck = nil
				end
				return allowEdit
			end,
			rename = function(): (boolean, string?)
				return true, nil
			end,
			move = function(): (boolean, string?)
				moveCalls += 1
				return true, nil
			end,
			delete = function(): (boolean, string?)
				return true, nil
			end,
			paste = function(): (boolean, string?)
				pasteCalls += 1
				return true, nil
			end,
		})

		const folderAId = tree.id(folderA) :: string
		const folderBId = tree.id(folderB) :: string
		const kidsA = tree.children(folderAId)
		const itemId = kidsA[1].id

		-- With canEdit == false, missing target returns "Editing is disabled", never leaking target existence via GONE.
		const okMoveDenied, errMoveDenied = (tree.move :: any)({ itemId }, "nonexistent-target")
		expect.eq(okMoveDenied, false)
		expect.eq(errMoveDenied, "Editing is disabled", "move checks canEdit before target lookup")
		const okPasteDenied, errPasteDenied = (tree.paste :: any)({ itemId }, "nonexistent-target")
		expect.eq(okPasteDenied, false)
		expect.eq(errPasteDenied, "Editing is disabled", "paste checks canEdit before target lookup")

		-- Reactive canEdit() that unparents target while returning true cannot cause TOCTOU.
		allowEdit = true
		unparentOnCheck = folderB
		const okMoveToctou, errMoveToctou = (tree.move :: any)({ itemId }, folderBId)
		expect.eq(okMoveToctou, false)
		expect.eq(errMoveToctou, InstanceTree.GONE, "move re-validates target after canEdit()")
		expect.eq(moveCalls, 0, "move handler never receives unparented target")

		folderB.Parent = root
		Helpers.advance(0.05)
		const refreshedBId = tree.id(folderB) :: string
		unparentOnCheck = folderB
		const okPasteToctou, errPasteToctou = (tree.paste :: any)({ itemId }, refreshedBId)
		expect.eq(okPasteToctou, false)
		expect.eq(errPasteToctou, InstanceTree.GONE, "paste re-validates target after canEdit()")
		expect.eq(pasteCalls, 0, "paste handler never receives unparented target")

		-- setActive(false) cancels pending throttled readRoots and branch fire timers.
		local branchFires = 0
		const stopWatch = tree.watch(folderAId, function()
			branchFires += 1
		end)
		-- Trigger initial unthrottled defer to establish last = now.
		const warmChild = env.Instance.new("Part")
		warmChild.Name = "Warm"
		warmChild.Parent = root
		item.Name = "ItemWarm"
		Helpers.advance(0.05)
		expect.eq(branchFires, 1)
		const rootsAfterWarm = #tree.roots:peek()

		-- Trigger throttled root and branch updates (queued behind 10s interval), then deactivate.
		const throttledChild = env.Instance.new("Part")
		throttledChild.Name = "Throttled"
		throttledChild.Parent = root
		item.Name = "ItemThrottled"
		tree.setActive(false)
		Helpers.advance(15)
		expect.eq(#tree.roots:peek(), rootsAfterWarm, "setActive(false) cancels pending throttled readRoots timer")
		expect.eq(branchFires, 1, "setActive(false) cancels pending throttled branch fire timer")
		tree.setActive(true)
		expect.eq(#tree.roots:peek(), rootsAfterWarm + 1, "setActive(true) refreshes roots immediately")
		expect.eq(branchFires, 2, "setActive(true) refreshes active branch watchers")
		stopWatch()

		-- Post-Destroy() request() returns GONE without calling reactive options.canEdit.
		tree:Destroy()
		const callsBeforeDestroy = canEditCalls
		const okRenameDead, errRenameDead = (tree.rename :: any)(itemId, "NewName")
		const okMoveDead, errMoveDead = (tree.move :: any)({ itemId }, InstanceTree.ROOT)
		const okDeleteDead, errDeleteDead = (tree.delete :: any)({ itemId })
		const okPasteDead, errPasteDead = (tree.paste :: any)({ itemId }, InstanceTree.ROOT)
		expect.eq(okRenameDead, false)
		expect.eq(errRenameDead, InstanceTree.GONE)
		expect.eq(okMoveDead, false)
		expect.eq(errMoveDead, InstanceTree.GONE)
		expect.eq(okDeleteDead, false)
		expect.eq(errDeleteDead, InstanceTree.GONE)
		expect.eq(okPasteDead, false)
		expect.eq(errPasteDead, InstanceTree.GONE)
		expect.eq(canEditCalls, callsBeforeDestroy, "post-Destroy() requests never invoke options.canEdit")

		-- Invalid options.interval (0, -1, NaN, inf) falls back to default 0.2s throttle.
		for _, badInterval in { 0, -1, 0 / 0, math.huge } do
			const badTree = InstanceTree.adapter({ root = root, interval = badInterval })
			const initialCount = #badTree.roots:peek()
			const p1 = env.Instance.new("Part")
			p1.Name = `Warm_{tostring(badInterval)}`
			p1.Parent = root
			Helpers.advance(0.05)
			expect.eq(#badTree.roots:peek(), initialCount + 1)

			const p2 = env.Instance.new("Part")
			p2.Name = `Delayed_{tostring(badInterval)}`
			p2.Parent = root
			Helpers.advance(0.1)
			expect.eq(
				#badTree.roots:peek(),
				initialCount + 1,
				`interval {tostring(badInterval)} throttles for default 0.2s`
			)
			Helpers.advance(0.15)
			expect.eq(
				#badTree.roots:peek(),
				initialCount + 2,
				`interval {tostring(badInterval)} flushes after 0.2s default`
			)
			badTree:Destroy()
		end

		env:destroy()
	end
)

test(
	"instance tree · RobloxLocked __index/IsDescendantOf guards, cold searchAsync echo suppression + dead thread cleanup, post-Destroy copy/onSelect, and throwing watchers",
	function()
		const env = Helpers.sert.env.new({ signalBehavior = "Immediate" })
		const seam = Helpers.Testing.seam("InstanceTree")

		-- 1) RobloxLocked-style proxy whose __index throws for GetChildren/GetDescendants/IsDescendantOf/Disconnect/Destroy.
		const function makeLockedProxy(label: string): any
			return setmetatable({}, {
				__index = function(_self, key: string)
					error(`The current thread cannot access '{label}.{key}' (lacking capability Plugin)`)
				end,
			})
		end

		const lockedChild = makeLockedProxy("LockedChild")
		const goodChild = env.Instance.new("Part")
		goodChild.Name = "GoodSibling"

		const function makeMockSignal()
			const listeners: { (...any) -> () } = {}
			return {
				Connect = function(_self, fn: (...any) -> ())
					table.insert(listeners, fn)
					return {
						Disconnect = function()
							const idx = table.find(listeners, fn)
							if idx ~= nil then
								table.remove(listeners, idx)
							end
						end,
					}
				end,
				Fire = function(_self, ...: any)
					for _, fn in table.clone(listeners) do
						fn(...)
					end
				end,
			}
		end

		-- Root whose GetDescendants throws (forcing walkDescendants fallback) and contains a RobloxLocked child.
		local lockGoodAfterDescribe = false
		local lockGoodDisconnect = false
		const goodAdded = makeMockSignal()
		const goodRemoved = makeMockSignal()
		const lockedAwareTarget: any = setmetatable({
			Name = "FlakyTarget",
			ClassName = "Folder",
			Parent = nil,
		}, {
			__index = function(self, key: string)
				if lockGoodAfterDescribe then
					error(`RobloxLocked access to {key}`)
				end
				if key == "GetChildren" then
					return function()
						return { lockedChild }
					end
				elseif key == "FindFirstChildWhichIsA" then
					return function()
						return nil
					end
				elseif key == "IsDescendantOf" then
					return function(_s, anc)
						return anc == self.Parent
					end
				elseif key == "ChildAdded" then
					return {
						Connect = function(_s, fn)
							const conn = goodAdded:Connect(fn)
							return setmetatable({}, {
								__index = function(_c, k: string)
									if lockGoodDisconnect and k == "Disconnect" then
										error("Disconnect locked")
									end
									return (conn :: any)[k]
								end,
							})
						end,
					}
				elseif key == "ChildRemoved" then
					if lockGoodDisconnect then
						error("ChildRemoved locked")
					end
					return goodRemoved
				elseif key == "GetPropertyChangedSignal" then
					return function()
						return makeMockSignal()
					end
				end
				return nil
			end,
		})

		const customRootAdded = makeMockSignal()
		const customRootRemoved = makeMockSignal()
		const customRootDescRemoving = makeMockSignal()
		const customRoot: any = {
			Name = "CustomRoot",
			ClassName = "Folder",
			ChildAdded = customRootAdded,
			ChildRemoved = customRootRemoved,
			DescendantRemoving = customRootDescRemoving,
			GetChildren = function()
				return { lockedChild, lockedAwareTarget }
			end,
			GetDescendants = function()
				error("GetDescendants blocked by RobloxLocked descendant")
			end,
		}
		lockedAwareTarget.Parent = customRoot

		local selectCalls = 0
		local copyableCalls = 0
		const lockedTree = InstanceTree.adapter({
			root = customRoot,
			interval = 0.05,
			copyable = function(): boolean
				copyableCalls += 1
				return true
			end,
			onSelect = function()
				selectCalls += 1
			end,
			delete = function(): (boolean, string?)
				return true, nil
			end,
			move = function(): (boolean, string?)
				return true, nil
			end,
		})

		const initialRows = lockedTree.roots:peek()
		expect.eq(#initialRows, 1, "locked child is skipped while accessible sibling is described")
		expect.eq(initialRows[1].name, "FlakyTarget")
		const flakyId = initialRows[1].id

		-- search walks descendants via getChildrenOf fallback without crashing on lockedChild.
		const searchHits = (lockedTree.search :: any)("FlakyTarget")
		expect.eq(#searchHits, 1)
		expect.eq(searchHits[1].id, flakyId)

		-- Teardown inside watch when ChildRemoved fails and added.Disconnect throws on __index does not crash.
		lockGoodDisconnect = true
		const stopFailedWatch = lockedTree.watch(flakyId, function() end)
		stopFailedWatch()
		lockGoodDisconnect = false

		-- attachSearchCollection survives a collection that rejects its callbacks and throws on :Destroy().
		seam.setCollectionFactory(function()
			return setmetatable({}, {
				__newindex = function()
					error("Collection.OnAdded locked")
				end,
				__index = function(_self, key: string)
					if key == "Destroy" then
						error("Collection.Destroy locked")
					end
					return nil
				end,
			})
		end)
		const badColHits = (lockedTree.search :: any)(".BadCol")
		expect.eq(type(badColHits), "table")
		expect.eq(seam.hasSearchCollection(lockedTree), false)
		seam.setCollectionFactory(nil)

		-- Once lockedAwareTarget starts throwing on __index (including IsDescendantOf & GetChildren), every method survives.
		lockGoodAfterDescribe = true
		expect.eq(lockedTree.instance(flakyId), nil)
		expect.eq(lockedTree.id(lockedAwareTarget), nil)
		expect.eq(lockedTree.children(flakyId), {})
		const stopLockedWatch = lockedTree.watch(flakyId, function() end)
		stopLockedWatch()
		const okLockedDel, errLockedDel = (lockedTree.delete :: any)({ flakyId })
		expect.eq(okLockedDel, false)
		expect.eq(errLockedDel, InstanceTree.GONE)
		const okLockedMove, errLockedMove = (lockedTree.move :: any)({ flakyId }, flakyId)
		expect.eq(okLockedMove, false)
		expect.eq(errLockedMove, InstanceTree.GONE)
		const lockedCopy, _lockedCopyErr = (lockedTree.copy :: any)({ flakyId })
		expect.eq(lockedCopy, nil);
		(lockedTree.onSelect :: any)({ flakyId })
		expect.eq(selectCalls, 1)
		-- DescendantRemoving flushPendingForget survives throwing IsDescendantOf and forgets the locked instance.
		customRootDescRemoving:Fire(lockedAwareTarget)
		Helpers.advance(0.05)
		expect.eq(lockedTree.instance(flakyId), nil)
		lockedTree:Destroy()

		-- 2) Post-Destroy onSelect and copy guards (including self-destroying copyable).
		const postRoot = env.Instance.new("Folder")
		postRoot.Name = "PostDestroyRoot"
		postRoot.Parent = env.workspace
		const postPart = env.Instance.new("Part")
		postPart.Name = "PostPart"
		postPart.Parent = postRoot

		local postSelectCount = 0
		local postCopyCount = 0
		const postTree = InstanceTree.adapter({
			root = postRoot,
			interval = 0.05,
			copyable = function(): boolean
				postCopyCount += 1
				return true
			end,
			onSelect = function()
				postSelectCount += 1
			end,
		})
		const postId = postTree.id(postPart) :: string
		const okCopyAlive, copyErrAlive = (postTree.copy :: any)({ postId })
		expect.eq(okCopyAlive, { postId })
		expect.eq(copyErrAlive, nil);
		(postTree.onSelect :: any)({ postId })
		expect.eq(postSelectCount, 1)

		postTree:Destroy()
		const copyBeforeDead = postCopyCount
		const selectBeforeDead = postSelectCount
		const deadCopy, deadCopyErr = (postTree.copy :: any)({ postId })
		expect.eq(deadCopy, nil, "post-Destroy copy returns nil")
		expect.eq(deadCopyErr, InstanceTree.GONE, "post-Destroy copy returns GONE")
		expect.eq(postCopyCount, copyBeforeDead, "post-Destroy copy does not invoke copyable");
		(postTree.onSelect :: any)({ postId })
		expect.eq(postSelectCount, selectBeforeDead, "post-Destroy onSelect does not invoke callback")

		-- copyable destroying the adapter mid-call returns (nil, GONE).
		local selfDestroyTree: any = nil
		selfDestroyTree = InstanceTree.adapter({
			root = postRoot,
			copyable = function(): boolean
				selfDestroyTree:Destroy()
				return true
			end,
		})
		const selfDestroyCopy, selfDestroyCopyErr = (selfDestroyTree.copy :: any)({ selfDestroyTree.id(postPart) })
		expect.eq(selfDestroyCopy, nil)
		expect.eq(selfDestroyCopyErr, InstanceTree.GONE)

		-- 3) Throwing root & branch watchers cannot abort sibling watchers, refresh(), or setActive(true).
		const watchRoot = env.Instance.new("Folder")
		watchRoot.Name = "ThrowWatchRoot"
		watchRoot.Parent = env.workspace
		const watchBranch = env.Instance.new("Folder")
		watchBranch.Name = "Branch"
		watchBranch.Parent = watchRoot

		const watchTree = InstanceTree.adapter({
			root = watchRoot,
			interval = 0.05,
		})
		const branchId = watchTree.id(watchBranch) :: string
		local rootGoodCalls = 0
		local branchGoodCalls = 0
		const stopBadRoot = watchTree.watch(InstanceTree.ROOT, function()
			error("root watcher boom")
		end)
		const stopGoodRoot = watchTree.watch(InstanceTree.ROOT, function()
			rootGoodCalls += 1
		end)
		const stopBadBranch = watchTree.watch(branchId, function()
			error("branch watcher boom")
		end)
		const stopGoodBranch = watchTree.watch(branchId, function()
			branchGoodCalls += 1
		end)

		const extraChild = env.Instance.new("Part")
		extraChild.Name = "ExtraChild"
		extraChild.Parent = watchRoot
		Helpers.advance(0.1)
		expect(rootGoodCalls >= 1, "sibling root watcher still runs when another root watcher throws")

		const rootBeforeRefresh = rootGoodCalls
		const branchBeforeRefresh = branchGoodCalls
		const okRefresh, refreshErr = pcall(watchTree.refresh)
		expect.eq(okRefresh, true, `refresh() survives throwing watchers: {tostring(refreshErr)}`)
		expect.eq(rootGoodCalls, rootBeforeRefresh + 1, "refresh() notifies sibling root watcher")
		expect.eq(branchGoodCalls, branchBeforeRefresh + 1, "refresh() notifies sibling branch watcher")

		watchTree.setActive(false)
		const okReactivate, reactivateErr = pcall(watchTree.setActive, true)
		expect.eq(okReactivate, true, `setActive(true) survives throwing watchers: {tostring(reactivateErr)}`)
		expect.eq(rootGoodCalls, rootBeforeRefresh + 2, "setActive(true) notifies sibling root watcher")
		expect.eq(branchGoodCalls, branchBeforeRefresh + 2, "setActive(true) notifies sibling branch watcher")

		stopBadRoot()
		stopGoodRoot()
		stopBadBranch()
		stopGoodBranch()
		watchTree:Destroy()

		-- 4) Cold searchAsync echo suppression (sync Connect echoes + mid-yield echoes) and dead thread cleanup.
		const asyncRoot = env.Instance.new("Folder")
		asyncRoot.Name = "ColdAsyncRoot"
		asyncRoot.Parent = env.workspace

		const coldMatches: { Instance } = {}
		for i = 1, 2005 do
			const p = env.Instance.new("Part")
			p.Name = `P{i}`
			p:AddTag("ColdEchoTag")
			p.Parent = asyncRoot
			table.insert(coldMatches, p)
		end

		const createdCols = fakeCollections({ coldMatches[1] })

		const asyncTree = InstanceTree.adapter({
			root = asyncRoot,
			interval = 0.05,
		})
		const okAsync, asyncErr = pcall(function()
			const v0 = asyncTree.searchVersion:peek()
			local hits: any = nil
			const co = coroutine.create(function()
				hits = (asyncTree.searchAsync :: any)("Part.ColdEchoTag")
			end)
			const okRes, resErr = coroutine.resume(co)
			expect.eq(okRes, true, tostring(resErr))
			expect.eq(coroutine.status(co), "suspended", "cold searchAsync yields after 2000 slice")
			expect.eq(#createdCols, 1)
			const col = createdCols[1]

			-- Fire mid-yield echoes for existing matches (both slice-1 and slice-2) + a live add + a live remove.
			col.fireAdded(coldMatches[2])
			col.fireAdded(coldMatches[2005])
			const addedLive = env.Instance.new("Part")
			addedLive.Name = "AddedLive"
			addedLive:AddTag("ColdEchoTag")
			addedLive.Parent = asyncRoot
			col.fireAdded(addedLive)
			coldMatches[3]:RemoveTag("ColdEchoTag")
			col.fireRemoved(coldMatches[3])

			finishes(co, "cold searchAsync finishes")
			expect.eq(#hits, 2005, "2005 initial - 1 removed + 1 added = 2005")
			Helpers.advance(0.1)
			expect.eq(
				asyncTree.searchVersion:peek(),
				v0,
				"cold searchAsync suppresses spurious searchVersion bumps during Connect and yield"
			)

			-- Post-completion live add bumps searchVersion.
			const postLive = env.Instance.new("Part")
			postLive.Name = "PostLive"
			postLive:AddTag("ColdEchoTag")
			postLive.Parent = asyncRoot
			col.fireAdded(postLive)
			Helpers.advance(0.1)
			expect(asyncTree.searchVersion:peek() > v0, "live add after searchAsync bumps searchVersion")

			-- Cancelled searchAsync thread (coroutine.close while yielded) cleans up activeSearchDelta on next event.
			const cancelCo = coroutine.create(function()
				return (asyncTree.searchAsync :: any)("Part.ColdEchoTag")
			end)
			const okCancelStart, cancelStartErr = coroutine.resume(cancelCo)
			expect.eq(okCancelStart, true, tostring(cancelStartErr))
			expect.eq(coroutine.status(cancelCo), "suspended", "second searchAsync yields")
			const okClose, closeErr = coroutine.close(cancelCo)
			expect.eq(okClose, true, tostring(closeErr))
			expect.eq(coroutine.status(cancelCo), "dead", "coroutine.close marks activeSearchThread dead")

			const vBeforeDeadEvent = asyncTree.searchVersion:peek()
			const afterCancelAdd = env.Instance.new("Part")
			afterCancelAdd.Name = "AfterCancelAdd"
			afterCancelAdd:AddTag("ColdEchoTag")
			afterCancelAdd.Parent = asyncRoot
			col.fireAdded(afterCancelAdd)
			Helpers.advance(0.1)
			expect(
				asyncTree.searchVersion:peek() > vBeforeDeadEvent,
				"handleAdded clears dead activeSearchThread delta and resumes searchVersion bumps"
			)

			-- Also verify handleRemoved clears dead activeSearchThread delta and bumps searchVersion.
			const cancelCo2 = coroutine.create(function()
				return (asyncTree.searchAsync :: any)("Part.ColdEchoTag")
			end)
			const okCancel2, cancel2Err = coroutine.resume(cancelCo2)
			expect.eq(okCancel2, true, tostring(cancel2Err))
			expect.eq(coroutine.status(cancelCo2), "suspended")
			coroutine.close(cancelCo2)
			expect.eq(coroutine.status(cancelCo2), "dead")

			const vBeforeDeadRemove = asyncTree.searchVersion:peek()
			col.fireRemoved(afterCancelAdd)
			Helpers.advance(0.1)
			expect(
				asyncTree.searchVersion:peek() > vBeforeDeadRemove,
				"handleRemoved clears dead activeSearchThread delta and resumes searchVersion bumps"
			)
		end)

		seam.setCollectionFactory(nil)
		asyncTree:Destroy()
		goodChild:Destroy()
		env:destroy()
		if not okAsync then
			error(asyncErr)
		end
	end
)

test("instance tree · active = false attaches zero listeners and resumes cleanly on setActive(true)", function()
	const seam = Helpers.Testing.seam("InstanceTree")
	const env = Helpers.sert.env.new({ signalBehavior = "Immediate" })
	const function mk(className: string, name: string, parent: any?): any
		const inst = env.Instance.new(className)
		inst.Name = name
		inst.Parent = parent
		return inst
	end
	const root = mk("Folder", "Root", nil)
	const alpha = mk("Folder", "Alpha", root)
	const tree = InstanceTree.adapter({
		root = root,
		active = false,
		interval = 0.05,
	})
	expect.eq(seam.listenerCount(tree), 0, "inactive adapter attaches zero child listeners")
	expect.eq(seam.rootListenerCount(tree), 0, "inactive adapter attaches zero root listeners")
	expect.eq(#tree.roots:peek(), 0, "inactive adapter skips eager root scan")

	const beta = mk("Part", "Beta", root)
	Helpers.advance(0.1)
	expect.eq(seam.listenerCount(tree), 0, "ChildAdded while inactive attaches zero child listeners")
	expect.eq(seam.rootListenerCount(tree), 0, "ChildAdded while inactive attaches zero root listeners")
	expect.eq(#tree.roots:peek(), 0, "roots stay empty while inactive")

	tree.setActive(true)
	expect(#tree.roots:peek() == 2, "setActive(true) populates roots")
	expect(seam.listenerCount(tree) > 0, "setActive(true) attaches child listeners")
	expect(seam.rootListenerCount(tree) > 0, "setActive(true) attaches root listeners")

	tree.setActive(false)
	expect.eq(seam.listenerCount(tree), 0, "setActive(false) disconnects all child listeners")
	expect.eq(seam.rootListenerCount(tree), 0, "setActive(false) disconnects all root listeners")

	const gamma = mk("Part", "Gamma", root)
	beta:Destroy()
	Helpers.advance(0.1)
	expect.eq(seam.listenerCount(tree), 0, "mutations while paused stay detached")

	tree.setActive(true)
	const names: { [string]: boolean } = {}
	for _, node in tree.roots:peek() do
		names[node.name] = true
	end
	expect.eq(names.Alpha, true, "Alpha present after resume")
	expect.eq(names.Gamma, true, "Gamma present after resume")
	expect.eq(names.Beta, nil, "destroyed Beta gone after resume")

	gamma:Destroy()
	alpha:Destroy()
	tree:Destroy()
	root:Destroy()
	env:destroy()
end)

test("instance tree · watchDelta emits targeted changes and ignores grandchild churn on existing branches", function()
	const env = Helpers.sert.env.new({ signalBehavior = "Immediate" })
	const function mk(className: string, name: string, parent: any?): any
		const inst = env.Instance.new(className)
		inst.Name = name
		inst.Parent = parent
		return inst
	end
	const root = mk("Folder", "Root", nil)
	const container = mk("Folder", "Container", root)
	const leaf = mk("Part", "Leaf", container)
	const branch = mk("Folder", "Branch", container)
	const baseChild = mk("Part", "BaseChild", branch)

	const tree = InstanceTree.adapter({
		root = root,
		interval = 0.05,
	})
	const rootList = tree.roots:peek()
	const containerId = tree.id(container) :: string
	const initialKids = tree.children(containerId)
	const leafNode0 = if initialKids[1].name == "Leaf" then initialKids[1] else initialKids[2]
	const branchNode0 = if initialKids[1].name == "Branch" then initialKids[1] else initialKids[2]
	expect.eq(leafNode0.branch, false, "Leaf starts non-branch")
	expect.eq(branchNode0.branch, true, "Branch starts branch")

	const deltas: { any } = {}
	const stopDelta = tree.watchDelta(containerId, function(delta: any)
		table.insert(deltas, delta)
	end)

	-- Grandchild churn on an already-branch node emits zero deltas.
	const transient = mk("Part", "Transient", branch)
	Helpers.advance(0.15)
	transient:Destroy()
	Helpers.advance(0.15)
	expect.eq(#deltas, 0, "grandchild churn on branch == true emits zero deltas")

	-- First child on a leaf flips branch -> true with an updated delta.
	const subLeaf = mk("Part", "SubLeaf", leaf)
	Helpers.advance(0.15)
	expect.eq(#deltas, 1, "first child on leaf emits one delta")
	expect.eq(#deltas[1].updated, 1, "delta carries updated leaf node")
	expect.eq(deltas[1].updated[1].branch, true, "leaf flipped to branch == true")

	-- Removing that sole child flips branch -> false.
	subLeaf:Destroy()
	Helpers.advance(0.15)
	expect.eq(#deltas, 2, "removing sole child emits second delta")
	expect.eq(deltas[2].updated[1].branch, false, "leaf flipped back to branch == false")

	-- Unchanged siblings keep stable node table identity.
	const afterKids = tree.children(containerId)
	const branchNode1 = if afterKids[1].name == "Branch" then afterKids[1] else afterKids[2]
	expect.eq(branchNode1, branchNode0, "unchanged sibling reuses exact ExplorerNode table")

	-- Added and removed direct children appear in delta.added and delta.removed.
	const extra = mk("Part", "Extra", container)
	Helpers.advance(0.15)
	expect.eq(#deltas, 3, "direct child add emits delta")
	expect.eq(#deltas[3].added, 1, "delta.added contains Extra")
	expect.eq(deltas[3].added[1].name, "Extra", "added node name matches")

	extra:Destroy()
	Helpers.advance(0.15)
	expect.eq(#deltas, 4, "direct child remove emits delta")
	expect.eq(#deltas[4].removed, 1, "delta.removed contains Extra id")

	expect.eq(#rootList, 1, "root snapshot unaffected")
	stopDelta()
	baseChild:Destroy()
	branch:Destroy()
	leaf:Destroy()
	container:Destroy()
	tree:Destroy()
	root:Destroy()
	env:destroy()
end)

test("instance tree · search enforces limit + capped flag and setSearchPaused defers live bumps", function()
	const seam = Helpers.Testing.seam("InstanceTree")
	const env = Helpers.sert.env.new()
	const root = env.Instance.new("Folder")
	root.Name = "Root"
	for i = 1, 25 do
		const part = env.Instance.new("Part")
		part.Name = `Crate_{i}`
		part.Parent = root
	end
	const tree = InstanceTree.adapter({
		root = root,
		interval = 0.05,
	})
	const cappedHits, wasCapped = tree.search("Crate", { limit = 10, live = false })
	expect.eq(#cappedHits, 10, "search respects requested limit")
	expect.eq(wasCapped, true, "search reports capped = true when extra matches exist")

	const allHits, allCapped = tree.search("Crate", { limit = 50, live = false })
	expect.eq(#allHits, 25, "search returns all matches when under limit")
	expect.eq(allCapped, false, "search reports capped = false when not truncated")

	const asyncHits, asyncCapped = searchAsync(tree, "Crate", { limit = 10, live = false })
	expect.eq(#asyncHits, 10, "searchAsync respects requested limit")
	expect.eq(asyncCapped, true, "searchAsync reports capped = true when extra matches exist")

	-- setSearchPaused defers live collection bumps until unpaused.
	local fakeCol: any = nil
	seam.setCollectionFactory(function()
		fakeCol = {
			OnAdded = nil,
			OnRemoved = nil,
			Destroy = function() end,
		}
		return fakeCol
	end)
	tree.setSearchPaused(true)
	const v0 = tree.searchVersion:peek()
	const liveHits, _ = tree.search("Part", { limit = 50, live = true })
	expect.eq(#liveHits, 25, "search still returns matches while paused")
	expect.eq(seam.hasSearchCollection(tree), false, "search skips live collection when paused")
	tree.setSearchPaused(false)
	expect.eq(tree.searchVersion:peek(), v0, "no deferred bump when nothing mutated")
	seam.setCollectionFactory(nil)

	tree:Destroy()
	root:Destroy()
	env:destroy()
end)

-- A tree over a root holding one folder, on immediate signals.
const function deltaStage(options: { [string]: any }?)
	const env = Helpers.sert.env.new({ signalBehavior = "Immediate" })
	const function mk(className: string, name: string, parent: any?): any
		const inst = env.Instance.new(className)
		inst.Name = name
		inst.Parent = parent
		return inst
	end
	const root = mk("Folder", "Root", env.workspace)
	const folder = mk("Folder", "Folder", root)
	const spec: { [string]: any } = { root = root, interval = 0.2 }
	for key, value in options or {} :: { [string]: any } do
		spec[key] = value
	end
	const tree = InstanceTree.adapter(spec :: any)
	Helpers.sert.defer(function()
		tree:Destroy()
		env:destroy()
	end)
	return { env = env, mk = mk, root = root, folder = folder, tree = tree, folderId = tree.id(folder) :: string }
end

-- Applies deltas to a list of rows the way a view does: removed, then added, then updated.
const function mirror(tree: any, id: string)
	const rows: { [string]: string } = {}
	for _, node in tree.children(id) do
		rows[node.id] = node.name
	end
	const deltas: { any } = {}
	const stop = tree.watchDelta(id, function(delta: any)
		table.insert(deltas, delta)
		for _, removedId in delta.removed do
			rows[removedId] = nil
		end
		for _, node in delta.added do
			rows[node.id] = node.name
		end
		for _, node in delta.updated do
			expect(rows[node.id] ~= nil, "an update names a row the view has")
			rows[node.id] = node.name
		end
	end)
	return { rows = rows, deltas = deltas, stop = stop }
end

-- Fails unless `rows` lists exactly the live children of `id`.
const function matches(tree: any, id: string, rows: { [string]: string }, message: string)
	const live: { [string]: string } = {}
	for _, node in tree.children(id) do
		live[node.id] = node.name
	end
	expect.eq(rows, live, message)
end

const function rootRows(tree: any): { [string]: string }
	const rows: { [string]: string } = {}
	for _, node in tree.roots:peek() do
		rows[node.id] = node.name
	end
	return rows
end

test("instance tree · a child detached and re-attached within one throttle window keeps a live row", function()
	const s = deltaStage()
	const tree = s.tree
	const child = s.mk("Part", "Child", s.folder)
	const view = mirror(tree, s.folderId)

	-- A flush starts the throttle window, and the deferred cleanup then drops the detached child's id.
	const top = s.mk("Part", "Top", s.root)
	child.Name = "Warm"
	Helpers.advance(0.01)
	const oldId, oldTopId = tree.id(child) :: string, tree.id(top) :: string
	child.Parent = nil
	top.Parent = nil
	Helpers.advance(0.01)
	child.Parent = s.folder
	top.Parent = s.root
	Helpers.advance(0.5)
	expect.eq(tree.instance(oldId), nil, "the first id is gone")
	matches(tree, s.folderId, view.rows, "the branch swaps the dead id for the new one")
	expect.eq(tree.instance(oldTopId), nil)
	matches(tree, InstanceTree.ROOT, rootRows(tree), "and so do the roots")

	-- In a single step the id survives, but a rename while detached had no listener to hear it.
	const id = tree.id(child)
	child.Parent = nil
	child.Name = "Renamed"
	child.Parent = s.folder
	top.Parent = nil
	top.Name = "TopRenamed"
	top.Parent = s.root
	Helpers.advance(0.5)
	expect.eq(tree.id(child), id, "the id survives")
	matches(tree, s.folderId, view.rows, "the branch hears the new name")
	matches(tree, InstanceTree.ROOT, rootRows(tree), "and so do the roots")
	view.stop()
end)

test("instance tree · a child read by a consumer before its add is flushed still leaves the view", function()
	const s = deltaStage()
	const tree = s.tree
	const view = mirror(tree, s.folderId)
	const child = s.mk("Part", "Brief", s.folder)
	for _, node in tree.children(s.folderId) do
		view.rows[node.id] = node.name
	end
	child.Parent = nil
	Helpers.advance(0.5)
	expect.eq(view.rows, {}, "the removal is sent")

	-- Added, found by a search, and moved out and back: the view never had the row, so it needs an add.
	const found = s.mk("Part", "Found", s.folder)
	expect.eq(#tree.search("Found", { live = false }), 1)
	found.Parent = nil
	found.Parent = s.folder
	Helpers.advance(0.5)
	matches(tree, s.folderId, view.rows, "the add survives the round trip")

	-- A child nothing has read cancels out.
	const before = #view.deltas
	const unseen = s.mk("Part", "Unseen", s.folder)
	unseen.Parent = nil
	Helpers.advance(0.5)
	expect.eq(#view.deltas, before, "an unread add and remove send nothing")
	view.stop()
end)

test("instance tree · a rename that include rejects removes the row", function()
	const s = deltaStage({
		include = function(instance: Instance): boolean
			return instance.Name ~= "Hidden"
		end,
	})
	const tree = s.tree
	const child = s.mk("Part", "Child", s.folder)
	const top = s.mk("Part", "Top", s.root)
	Helpers.advance(0.5)
	const view = mirror(tree, s.folderId)
	child.Name = "Hidden"
	top.Name = "Hidden"
	Helpers.advance(0.5)
	expect.eq(view.rows, {}, "the branch drops the row")
	matches(tree, InstanceTree.ROOT, rootRows(tree), "the roots drop the row")

	child.Name = "Shown"
	top.Name = "Shown"
	tree.refresh()
	Helpers.advance(0.5)
	matches(tree, InstanceTree.ROOT, rootRows(tree), "refresh() finds rows that include accepts again")
	expect.eq(view.deltas[#view.deltas].full, true, "refresh() asks the branch to read again")
	view.stop()
end)

ctest("instance tree · a child that leaves and returns keeps a live row under the engine's signals", function()
	const staged = stage()
	const tree = InstanceTree.adapter({ root = staged.root, interval = 0.05 })
	guarded(staged, tree, function()
		const id = tree.id(staged.alpha) :: string
		const view = mirror(tree, id)
		const rounds = {
			function() end,
			function()
				settle(0.1)
			end,
		}
		for index, between in rounds do
			staged.crate.Parent = nil
			between()
			staged.crate.Name = `Crate{index}`
			staged.crate.Parent = staged.alpha
			settle(0.1)
			settle(0.1)
			matches(tree, id, view.rows, `round {index}`)
		end
		view.stop()
	end)
end)

test("instance tree · instances that leave are released, even while paused", function()
	const collect = (_G :: any).collectgarbage
	const s = deltaStage()
	const tree = s.tree
	const weak: { [number]: any } = setmetatable({}, { __mode = "v" }) :: any
	const stop = tree.watch(s.folderId, function() end)
	const kept = s.mk("Part", "Kept", s.folder)
	do
		const child = s.mk("Part", "Child", s.folder)
		const top = s.mk("Part", "Top", s.root)
		const early = s.mk("Part", "Early", s.folder)
		Helpers.advance(0.5)
		tree.children(s.folderId)
		early.Parent = nil
		tree.setActive(false)
		child.Parent = nil
		top.Parent = nil
		weak[1], weak[2], weak[3] = child, top, early
	end
	const keptId = tree.id(kept)
	tree.setActive(true)
	Helpers.advance(0.5)
	collect("collect")
	collect("collect")
	expect.eq(weak[1], nil, "a watched child that left is released")
	expect.eq(weak[2], nil, "a root child that left is released")
	expect.eq(weak[3], nil, "a child that left just before the pause is released")
	expect.eq(tree.id(kept), keptId, "an instance that stayed keeps its id")

	-- Nothing has read this child, so it has a listener and no id.
	const function addAndRemove()
		const child = s.mk("Folder", "Unread", s.folder)
		s.mk("Part", "Inner", child)
		child.Parent = nil
		weak[1] = child
	end
	addAndRemove()
	Helpers.advance(0.5)
	collect("collect")
	collect("collect")
	expect.eq(weak[1], nil, "an unread child that left is released")
	stop()
end)

test("instance tree · active = false starts inline properties paused", function()
	const s = deltaStage({ active = false, properties = { interval = 0.05 } })
	const props = s.tree.properties
	const id = s.tree.children(InstanceTree.ROOT)[1].id
	const heard: { string } = {}
	const stop = props.watch(id, function(name: string?)
		table.insert(heard, name or "")
	end)
	s.folder:AddTag("Tagged")
	Helpers.advance(0.5)
	expect.eq(heard, {}, "no polling while the tree is inactive")
	s.tree.setActive(true)
	Helpers.advance(0.5)
	expect.eq(heard, { ExplorerTypes.TAGS }, "polling starts with the tree")
	stop()
end)

test("instance tree · one callback can watch the same rows twice", function()
	const s = deltaStage()
	const places = { { s.folderId, s.folder }, { InstanceTree.ROOT, s.root } } :: { { any } }
	for _, place in places do
		const id, parent = place[1], place[2]
		for _, method in { "watch", "watchDelta" } do
			const watch, label = (s.tree :: any)[method], `{method} on {parent.Name}`
			local heard = 0
			const function changed()
				heard += 1
			end
			const stopA, stopB = watch(id, changed), watch(id, changed)
			s.mk("Part", "One", parent)
			Helpers.advance(0.5)
			expect.eq(heard, 2, `{label}: each registration hears the change`)
			stopA()
			stopA()
			s.mk("Part", "Two", parent)
			Helpers.advance(0.5)
			expect.eq(heard, 3, `{label}: stopping one leaves the other`)
			stopB()
			s.mk("Part", "Three", parent)
			Helpers.advance(0.5)
			expect.eq(heard, 3, `{label}: both stopped`)
		end
	end
end)

test("instance tree · a search limit caps the matches that bump searchVersion", function()
	const s = deltaStage()
	const tree = s.tree
	for i = 1, 8 do
		s.mk("Part", `Part{i}`, s.folder):AddTag("Hit")
	end
	const created = fakeCollections(s.folder:GetChildren())
	const before = tree.searchVersion:peek()
	const hits, capped = tree.search(".Hit", { limit = 3 })
	expect.eq(#hits, 3)
	expect.eq(capped, true)
	Helpers.advance(0.5)
	expect.eq(tree.searchVersion:peek(), before, "members past the limit aren't news")
	created[1].fireAdded(s.mk("Part", "Late", s.folder))
	Helpers.advance(0.5)
	expect.eq(tree.searchVersion:peek(), before, "nor is a new match the capped list can't show")

	const listed = tree.instance(hits[1].id)
	created[1].fireRemoved(listed)
	Helpers.advance(0.5)
	expect.eq(tree.searchVersion:peek(), before + 1, "losing a listed match is")
end)

test("instance tree · a search made while paused goes live once unpaused", function()
	const s = deltaStage()
	const tree = s.tree
	const seam = Helpers.Testing.seam("InstanceTree")
	s.mk("Part", "Match", s.folder):AddTag("Hit")
	fakeCollections()
	const before = tree.searchVersion:peek()
	tree.setSearchPaused(true)
	tree.search(".Hit")
	expect.eq(seam.hasSearchCollection(tree), false, "nothing attaches while paused")
	tree.setSearchPaused(false)
	Helpers.advance(0.5)
	expect.eq(tree.searchVersion:peek(), before + 1, "unpausing asks for the search again")
	tree.search(".Hit")
	expect.eq(seam.hasSearchCollection(tree), true)

	-- A search that would never have attached has nothing to catch up on.
	for _, query in { "Mat", "" } do
		tree.setSearchPaused(true)
		tree.search(".Hit")
		tree.search(query)
		tree.setSearchPaused(false)
		Helpers.advance(0.5)
		expect.eq(tree.searchVersion:peek(), before + 1, `"{query}" doesn't bump`)
	end
	tree.setSearchPaused(true)
	tree.search(".Hit", { live = false })
	tree.setSearchPaused(false)
	Helpers.advance(0.5)
	expect.eq(tree.searchVersion:peek(), before + 1, "live = false doesn't bump")
end)

test("instance tree · a selected search result keeps its id when the search clears", function()
	const s = deltaStage()
	const tree = s.tree
	const picked = s.mk("Part", "PickMe", s.folder)
	const other = s.mk("Part", "PickOther", s.folder)
	tree.search("Pick")
	const id = tree.id(picked) :: string
	expect(tree.id(other) ~= nil)
	tree.onSelect({ id })
	tree.search("")
	expect.eq(tree.id(picked), id, "the selected id survives")
	expect.eq(tree.id(other), nil, "the rest are evicted")

	tree.onSelect({})
	tree.search("")
	expect.eq(tree.id(picked), nil, "a deselected id goes with the next search")
end)

test("instance tree · clearing a folder checks its remaining children once", function()
	local checks = 0
	const s = deltaStage({
		include = function(instance: Instance): boolean
			checks += 1
			return instance.Name ~= "Skip"
		end,
	})
	for _ = 1, 100 do
		s.mk("Part", "Skip", s.folder)
	end
	const shown = s.mk("Part", "Shown", s.folder)
	Helpers.advance(0.5)
	expect.eq(s.tree.roots:peek()[1].branch, true)

	checks = 0
	for _, child in s.folder:GetChildren() do
		if child ~= shown then
			child.Parent = nil
		end
	end
	Helpers.advance(0.5)
	expect(checks < 300, `{checks} include calls for 100 removals`)
	expect.eq(s.tree.roots:peek()[1].branch, true, "a shown child is left")
	shown.Parent = nil
	Helpers.advance(0.5)
	expect.eq(s.tree.roots:peek()[1].branch, false, "none are left")
end)
