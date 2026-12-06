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
				string.find(tostring(compErr), "reactive computation", 1, true) ~= nil,
				"searchAsync error explains reactive computation restriction"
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
		Helpers.advance(0.05)
		expect(asyncHits ~= nil and #asyncHits == 1, "large-tree searchAsync completes after Flux.Clock.wait() step")

		-- Superseding an in-flight yielded searchAsync cancels the older search cleanly.
		local cancelledHits: any = { sentinel = true }
		const cancelThread = coroutine.create(function()
			cancelledHits = tree.searchAsync("NeedleItem")
		end)
		const okCancel, errCancel = coroutine.resume(cancelThread)
		expect.eq(okCancel, true, tostring(errCancel))
		expect.eq(tree.search(""), {})
		Helpers.advance(0.05)
		expect.eq(cancelledHits, {}, "superseded searchAsync returns empty and does not leak results")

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

	const created = {}
	seam.setCollectionFactory(function(query: string, target: Instance)
		const addedListeners: { (Instance) -> () } = {}
		const removedListeners: { (Instance) -> () } = {}
		const col = {
			query = query,
			root = target,
			destroyed = false,
			OnAdded = {
				Connect = function(_self, fn: (Instance) -> ())
					table.insert(addedListeners, fn)
					return {
						Disconnect = function() end,
					}
				end,
			},
			OnRemoved = {
				Connect = function(_self, fn: (Instance) -> ())
					table.insert(removedListeners, fn)
					return {
						Disconnect = function() end,
					}
				end,
			},
			Destroy = function(self)
				self.destroyed = true
			end,
			fireAdded = function(inst: Instance)
				for _, fn in table.clone(addedListeners) do
					fn(inst)
				end
			end,
			fireRemoved = function(inst: Instance)
				for _, fn in table.clone(removedListeners) do
					fn(inst)
				end
			end,
		}
		table.insert(created, col)
		return col
	end)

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
		return {
			OnAdded = makeSig(),
			OnRemoved = makeSig(),
			Destroy = function() end,
		}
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
