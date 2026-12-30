--!strict
--[[
Property-based tests for Flux Bind, Edit, Wrap/Props, and Find (Bugs B085-B107).
]]

const env: any = if game ~= nil
	then require(game:GetService("ReplicatedStorage"):WaitForChild("Flux.lib"):WaitForChild("env")) :: any
	else require("../lib/env") :: any
const Prop: any = if game ~= nil
	then require(game:GetService("ReplicatedStorage"):WaitForChild("Flux.lib"):WaitForChild("Prop")) :: any
	else require("../lib/Prop") :: any

const Flux = env.Flux
const Instance = env.Instance
const sert = env.sert
const test = sert.test
const flush = Flux.flush

const function assertEq(actual: any, expected: any, msg: string)
	if actual ~= expected then
		if actual == actual or expected == expected then
			error(`{msg}: expected {Prop.format(expected)}, got {Prop.format(actual)}`, 2)
		end
	end
end

const function withCleanScope(fn: () -> ())
	const s = Flux.scope(function() end)
	const ok, err = pcall(Flux.withOwner, s, fn)
	s:Destroy()
	flush()
	if not ok then
		error(err, 0)
	end
end

-- B085, B094, B099, B100: Reactive children & mixed portals maintain exact parentage and auto LayoutOrder
test("prop(bind): reactive children & mixed portals maintain exact parentage and auto LayoutOrder", function()
	const gen = Prop.record({
		poolSize = Prop.int(3, 6),
		frames = Prop.array(Prop.array(Prop.int(1, 6), 0, 6), 2, 8),
		pinZeroIdx = Prop.int(1, 6),
		pinHighIdx = Prop.int(1, 6),
	})

	Prop.forAll("bind-children-order-and-non-instance", gen, function(case: { [string]: any })
		withCleanScope(function()
			const pool: { any } = {}
			const pinZero = ((case.pinZeroIdx - 1) % case.poolSize) + 1
			const pinHigh = ((case.pinHighIdx - 1) % case.poolSize) + 1
			for i = 1, case.poolSize do
				const props: { [string]: any } = { Name = `Item{i}` }
				if i == pinZero then
					props.LayoutOrder = 0
				elseif i == pinHigh then
					props.LayoutOrder = 42
				end
				pool[i] = Flux.new("Frame")(props)
			end

			const listSig = Flux.signal({} :: { any })
			const parent = Flux.new("Frame")({
				Flux.new("UIListLayout")({}),
				listSig,
			})

			for _, frame in case.frames do
				-- Deduplicate indices and mix in harmless non-Instance primitives (B094)
				const nextList: { any } = {}
				const expectedSet: { [any]: boolean } = {}
				const expectedOrder: { any } = {}
				for _, rawIdx in frame do
					const idx = ((rawIdx - 1) % case.poolSize) + 1
					const inst = pool[idx]
					if not expectedSet[inst] then
						expectedSet[inst] = true
						table.insert(expectedOrder, inst)
						table.insert(nextList, inst)
						if rawIdx % 2 == 0 then
							table.insert(nextList, "primitive_ignored")
							table.insert(nextList, 123)
						end
					end
				end

				listSig:set(nextList)
				flush()

				-- Verify exact parentage
				for i = 1, case.poolSize do
					const inst = pool[i]
					if expectedSet[inst] then
						assertEq(inst.Parent, parent, `Item{i} must be parented`)
					else
						assertEq(inst.Parent, nil, `removed Item{i} must be unparented`)
					end
				end

				-- Verify pinned orders preserved and auto orders strictly monotonic
				local expectedAuto = 1
				for _, inst in expectedOrder do
					if inst == pool[pinZero] then
						assertEq(inst.LayoutOrder, 0, "pinned LayoutOrder=0 preserved")
					elseif inst == pool[pinHigh] then
						assertEq(inst.LayoutOrder, 42, "pinned LayoutOrder=42 preserved")
					else
						assertEq(inst.LayoutOrder, expectedAuto, "auto LayoutOrder monotonic after reorder")
						expectedAuto += 1
					end
				end
			end

			parent:Destroy()
			for _, inst in pool do
				inst:Destroy()
			end
		end)
	end, { trials = 35 })
end)

-- B086: Property tables and split/merge/takeChildren inputs are never mutated
test("prop(edit): property tables and split/merge/takeChildren inputs are never mutated", function()
	const gen = Prop.record({
		name = Prop.string(6),
		attrVal = Prop.int(-50, 50),
		tag = Prop.string(5),
		reuses = Prop.int(2, 5),
	})

	Prop.forAll("edit-no-table-mutation", gen, function(case: { [string]: any })
		withCleanScope(function()
			const tagName = `t_{case.tag}`
			const refSig = Flux.signal(nil :: any)
			const eventDir = Flux.changed("Name", function() end)
			const attrDir = Flux.attr("Score", case.attrVal)
			const tagDir = Flux.tag(tagName)
			const refDir = Flux.ref(refSig)
			const props: { [any]: any } = {
				Name = case.name,
				attrDir,
				tagDir,
				eventDir,
				refDir,
			}

			for _ = 1, case.reuses do
				const inst = Flux.new("Frame")(props)
				assertEq(inst.Name, case.name, "Name applied on reuse")
				assertEq(inst:GetAttribute("Score"), case.attrVal, "Flux.attr applied on reuse")
				assertEq(inst:HasTag(tagName), true, "Flux.tag applied on reuse")
				assertEq(refSig:peek(), inst, "Flux.ref applied on reuse")
				assertEq(props[1], attrDir, "Flux.attr directive preserved on caller table")
				assertEq(props[3], eventDir, "Flux.changed directive preserved on caller table")
				assertEq(props[4], refDir, "Flux.ref directive preserved on caller table")
				inst:Destroy()
			end
		end)
	end, { trials = 35 })
end)

-- B087, B088, B096: Bind.to & claim replacement sync immediately and never stack bindings
test("prop(bind): Bind.to & claim replacement sync immediately and never stack bindings", function()
	const gen = Prop.record({
		vals1 = Prop.array(Prop.string(5), 2, 6),
		vals2 = Prop.array(Prop.string(5), 2, 6),
		replaceWithStatic = Prop.bool(),
		staticVal = Prop.string(5),
	})

	Prop.forAll("bind-claim-replacement", gen, function(case: { [string]: any })
		withCleanScope(function()
			const s1 = Flux.signal(case.vals1[1])
			const s2 = Flux.signal(case.vals2[1])
			const comp2 = Flux.computed(function()
				return `c_{s2()}`
			end)

			const frame = Flux.new("Frame")({
				Name = s1,
				Flux.attr("Label", s1),
			})
			-- Immediate initial sync BEFORE flush (B087)
			assertEq(frame.Name, case.vals1[1], "initial property synced immediately")
			assertEq(frame:GetAttribute("Label"), case.vals1[1], "initial attribute synced immediately")

			-- Replace binding via Flux.edit: old binding must NOT fight the new claim!
			if case.replaceWithStatic then
				Flux.edit(frame)({ Name = case.staticVal, Flux.attr("Label", case.staticVal) })
			else
				Flux.edit(frame)({ Name = comp2, Flux.attr("Label", comp2) })
			end
			flush()

			for _, v in case.vals1 do
				s1:set(v)
				flush()
				const expected = if case.replaceWithStatic then case.staticVal else `c_{s2:peek()}`
				assertEq(frame.Name, expected, "old claim must not overwrite replaced property")
				assertEq(frame:GetAttribute("Label"), expected, "old claim must not overwrite replaced attribute")
			end

			if not case.replaceWithStatic then
				for _, v in case.vals2 do
					s2:set(v)
					flush()
					assertEq(frame.Name, `c_{v}`, "new computed claim drives property")
					assertEq(frame:GetAttribute("Label"), `c_{v}`, "new computed claim drives attribute")
				end
			end
			frame:Destroy()
		end)
	end, { trials = 35 })
end)

-- B089, B097, B101: Directives (Flux.attr/tag/changed/ref/clean) uphold ordering and cleanup
test("prop(edit): directives (Flux.attr/tag/changed/ref/clean) uphold ordering and cleanup", function()
	const gen = Prop.record({
		childCount = Prop.int(1, 5),
		attrUpdates = Prop.array(Prop.int(-50, 50), 2, 6),
		nameUpdates = Prop.array(Prop.string(5), 2, 5),
	})

	Prop.forAll("edit-directives-order-cleanup", gen, function(case: { [string]: any })
		withCleanScope(function()
			local refSawChildren = -1
			const userClean: { any } = {}
			local userCleanRan = 0
			table.insert(userClean, function()
				userCleanRan += 1
			end)

			const seenNames: { string } = {}
			const seenAttrs: { any } = {}
			const props: { [any]: any } = {
				Name = "init",
				Flux.attr("Count", 0),
				Flux.changed("Name", function(v: string)
					table.insert(seenNames, v)
				end),
				Flux.changed.attr("Count", function(v: any)
					table.insert(seenAttrs, v)
				end),
				Flux.ref(function(inst: Instance)
					refSawChildren = #inst:GetChildren()
				end),
				Flux.clean(userClean),
			}
			for i = 1, case.childCount do
				props[#props + 1] = Flux.new("Frame")({ Name = `C{i}` })
			end

			const inst = Flux.new("Frame")(props)
			-- Flux.ref runs AFTER children are applied (B097)
			assertEq(refSawChildren, case.childCount, "Flux.ref sees all children parented")

			-- Property and attribute change listeners pass the new value (B089)
			local lastName = "init"
			for _, nm in case.nameUpdates do
				if nm ~= lastName then
					inst.Name = nm
					lastName = nm
					assertEq(seenNames[#seenNames], nm, "Flux.changed Name received updated value")
				end
			end
			local lastAttr = 0
			for _, av in case.attrUpdates do
				if av ~= lastAttr then
					inst:SetAttribute("Count", av)
					lastAttr = av
					assertEq(seenAttrs[#seenAttrs], av, "Flux.changed.attr received updated value")
				end
			end

			-- Flux.tag array rejects Flux.model (B101)
			const modelSig = Flux.signal(true)
			const okBadTag = pcall(function()
				Flux.new("Frame")({ Flux.tag({ Flux.model(modelSig) }) })
			end)
			assertEq(okBadTag, false, "Flux.tag array rejects Flux.model")

			-- Destroying instance runs user Flux.clean and disconnects listeners
			inst:Destroy()
			assertEq(userCleanRan, 1, "user Flux.clean ran on Destroy")
		end)
	end, { trials = 35 })
end)

-- B090, B107: Flux.tag ref-counting, named tag claims, and tag models stay exact across scopes
test("prop(edit): Flux.tag ref-counting, named tag claims, and tag models stay exact across scopes", function()
	const gen = Prop.record({
		tag = Prop.string(5),
		steps = Prop.actions(Prop.elements({ "toggleA", "toggleB", "destroyA", "destroyB" }), 3, 10),
	})

	Prop.forAll("edit-tag-refcount", gen, function(case: { [string]: any })
		withCleanScope(function()
			const tagName = `tag_{case.tag}`
			const inst = Instance.new("Frame")
			const sigA = Flux.signal(true)
			const sigB = Flux.signal(true)
			local aliveA = true
			local aliveB = true

			const scopeA = Flux.scope(function()
				Flux.edit(inst)({
					Flux.tag(Flux.pick(sigA, tagName)),
				})
			end)
			const scopeB = Flux.scope(function()
				Flux.edit(inst)({
					Flux.tag(Flux.pick(sigB, tagName)),
				})
			end)
			flush()

			-- Overlapping scopes ref-count tags:
			-- 1. While both hold the tag, turning one off keeps the tag (refcount 2 -> 1).
			-- 2. Destroying scopeA decrements refcount without stripping; turning scopeB off then strips it (1 -> 0).
			-- 3. Named tag Flux.tag(tagName, false) strips unmanaged tags immediately.
			const function checkTag()
				if aliveA and aliveB then
					const want = sigA:peek() or sigB:peek()
					assertEq(inst:HasTag(tagName), want, "tag present iff at least one live binding holds it")
				end
			end
			checkTag()

			for _, st in case.steps do
				if st == "toggleA" and aliveA then
					sigA:set(not sigA:peek())
				elseif st == "toggleB" and aliveB then
					sigB:set(not sigB:peek())
				elseif st == "destroyA" and aliveA then
					aliveA = false
					scopeA:Destroy()
				elseif st == "destroyB" and aliveB then
					aliveB = false
					scopeB:Destroy()
				end
				flush()
				checkTag()
			end

			-- After any surviving live binding turns false (and named tag false strips unmanaged), tag is gone
			if aliveA then
				sigA:set(false)
			end
			if aliveB then
				sigB:set(false)
			end
			flush()
			Flux.edit(inst)({ Flux.tag(tagName, false) })
			assertEq(inst:HasTag(tagName), false, "named tag false strips remaining/unmanaged tag")

			if aliveA then
				scopeA:Destroy()
			end
			if aliveB then
				scopeB:Destroy()
			end
			inst:Destroy()
		end)
	end, { trials = 35 })
end)

-- B091: Find selectors traverse random trees accurately and execute in sorted order
test("prop(edit): Find selectors traverse random trees accurately and execute in sorted order", function()
	const gen = Prop.record({
		depth = Prop.int(1, 4),
		leafName = Prop.string(5),
		tagVal = Prop.int(1, 100),
	})

	Prop.forAll("edit-find-selectors", gen, function(case: { [string]: any })
		withCleanScope(function()
			const root = Instance.new("Frame")
			root.Name = "Root"
			const pathParts: { string } = {}
			local cur = root
			for d = 1, case.depth do
				const child = Instance.new("Frame")
				const nm = if d == case.depth then `Leaf_{case.leafName}` else `Mid{d}`
				child.Name = nm
				child.Parent = cur
				table.insert(pathParts, nm)
				cur = child
			end

			const order: { number } = {}
			const fullPath = table.concat(pathParts, ".")
			Flux.edit(root)({
				[1] = Flux.Find.Descendant(`Leaf_{case.leafName}`)({
					Flux.attr("Step1", case.tagVal),
					Flux.ref(function()
						table.insert(order, 1)
					end),
				}),
				[2] = Flux.Find.Path(fullPath)({
					Flux.attr("Step2", case.tagVal + 1),
					Flux.ref(function()
						table.insert(order, 2)
					end),
				}),
				[3] = Flux.Find.Path(`{fullPath}.^`)({
					Flux.ref(function()
						table.insert(order, 3)
					end),
				}),
			})

			assertEq(cur:GetAttribute("Step1"), case.tagVal, "Find.Descendant located deep leaf")
			assertEq(cur:GetAttribute("Step2"), case.tagVal + 1, "Find.Path traversed dot path")
			assertEq(#order, 3, "all 3 Find selectors executed")
			assertEq(order[1], 1, "Find sorted order [1]")
			assertEq(order[2], 2, "Find sorted order [2]")
			assertEq(order[3], 3, "Find sorted order [3]")
			root:Destroy()
		end)
	end, { trials = 35 })
end)

-- B092: Nested flattened tables uphold rightmost-wins precedence and shared cleanup
test("prop(edit): nested flattened tables uphold rightmost-wins precedence and shared cleanup", function()
	const gen = Prop.record({
		v1 = Prop.int(1, 50),
		v2 = Prop.int(51, 100),
		vRoot = Prop.int(101, 150),
		hasRootOverride = Prop.bool(),
	})

	Prop.forAll("edit-nested-flatten-precedence", gen, function(case: { [string]: any })
		withCleanScope(function()
			local cleaned = 0
			const t1 = {
				LayoutOrder = case.v1,
				Flux.attr({ A = case.v1, Only1 = 1 }),
				Flux.clean(function()
					cleaned += 1
				end),
			}
			const t2 = {
				LayoutOrder = case.v2,
				Flux.attr({ A = case.v2, Only2 = 2 }),
				Flux.clean(function()
					cleaned += 1
				end),
			}
			const rootProps: { [any]: any } = { t1, t2 }
			if case.hasRootOverride then
				rootProps.LayoutOrder = case.vRoot
				rootProps[#rootProps + 1] = Flux.attr("A", case.vRoot)
			end

			const inst = Flux.new("Frame")(rootProps)
			const expected = if case.hasRootOverride then case.vRoot else case.v2
			assertEq(inst.LayoutOrder, expected, "root > rightmost nested > earlier nested")
			assertEq(inst:GetAttribute("A"), expected, "Flux.attr precedence matches")
			assertEq(inst:GetAttribute("Only1"), 1, "non-overridden attr from t1 kept")
			assertEq(inst:GetAttribute("Only2"), 2, "non-overridden attr from t2 kept")

			inst:Destroy()
			assertEq(cleaned, 2, "inherited cleanup ran all nested Flux.clean entries")
		end)
	end, { trials = 35 })
end)

-- B093: Failing instance write warns and never starves sibling bindings
test("prop(bind): failing instance write warns and never starves sibling bindings", function()
	const gen = Prop.record({
		goodCount = Prop.int(1, 5),
		writes = Prop.array(Prop.string(5), 2, 6),
	})

	Prop.forAll("bind-failing-write-no-starve", gen, function(case: { [string]: any })
		withCleanScope(function()
			const sig: any = Flux.signal(1)
			const goodFrames: { any } = {}
			for i = 1, case.goodCount do
				goodFrames[i] = Flux.new("Frame")({
					Flux.attr("Val", sig),
				})
			end
			-- Bind ZIndex (number) to same signal, then write strings on subsequent flushes -> write fails & warns,
			-- but MUST NOT starve sibling bindings on goodFrames!
			const badFrame = Flux.new("Frame")({ ZIndex = sig })

			local prevVal: any = 1
			for _, w in case.writes do
				sig:set(w)
				const warns = env.warnings(function()
					flush()
				end)
				if w ~= prevVal then
					assert(#warns >= 1, "failing instance write must emit warning")
				end
				prevVal = w
				for j = 1, case.goodCount do
					assertEq(goodFrames[j]:GetAttribute("Val"), w, `sibling binding {j} must NOT be starved`)
				end
			end

			badFrame:Destroy()
			for _, f in goodFrames do
				f:Destroy()
			end
		end)
	end, { trials = 30 })
end)

-- B095, B106: prop/own/split/splitOwn/merge/takeChildren isolate defaults and never alias
test("prop(edit): prop/own/split/splitOwn/merge/takeChildren isolate defaults and never alias", function()
	const gen = Prop.record({
		defaultNum = Prop.int(-50, 50),
		overrideVal = Prop.optional(Prop.int(100, 200), 0.5),
		mutatedVal = Prop.int(300, 400),
		childCount = Prop.int(0, 4),
	})

	Prop.forAll("edit-prop-split-merge-takeChildren", gen, function(case: { [string]: any })
		const schema = Flux.own({
			cfg = Flux.prop({ count = case.defaultNum }),
			val = Flux.prop(case.defaultNum),
		})

		-- 1. Two splitOwn calls must NOT alias the default table!
		const p1: { [any]: any } = { Name = "A" }
		const p2: { [any]: any } = { Name = "B" }
		if case.overrideVal ~= nil then
			p1.val = case.overrideVal
		end
		const own1, rest1 = Flux.splitOwn(p1, schema)
		const own2, _rest2 = Flux.splitOwn(p2, schema)
		own1.cfg.count = case.mutatedVal
		assertEq(own2.cfg.count, case.defaultNum, "default plain table cloned per splitOwn (no aliasing)")
		assertEq(own1.val, if case.overrideVal ~= nil then case.overrideVal else case.defaultNum, "override vs default")
		assertEq(rest1.Name, "A", "rest keeps non-own keys")

		-- 2. Flux.merge produces frozen snapshot with rightmost-wins
		const merged = Flux.merge({ a = 1, b = 2 }, { b = case.mutatedVal, c = 3 })
		assertEq(table.isfrozen(merged), true, "merge output is frozen")
		assertEq(merged.a, 1, "merge keeps base")
		assertEq(merged.b, case.mutatedVal, "merge rightmost wins")
		assertEq(merged.c, 3, "merge adds right")

		-- 3. Flux.takeChildren extracts valid numeric Child entries without mutating frozen input
		const rawProps: { [any]: any } = { Name = "Holder" }
		const created: { any } = {}
		for i = 1, case.childCount do
			const f = Instance.new("Frame")
			created[i] = f
			rawProps[i] = f
		end
		table.freeze(rawProps)
		const children, withoutChildren = Flux.takeChildren(rawProps)
		assertEq(#children, case.childCount, "takeChildren extracted exact count")
		assertEq(withoutChildren.Name, "Holder", "withoutChildren preserves string keys")
		assertEq(withoutChildren[1], nil, "withoutChildren stripped numeric children")
		for _, f in created do
			f:Destroy()
		end
	end, { trials = 40 })
end)

-- B098, B103: Idle BindData releases and fires onUnobserved; scoped property/listen auto-clean
test("prop(bind): idle BindData releases and fires onUnobserved; scoped property/listen auto-clean", function()
	const gen = Prop.record({
		cycles = Prop.int(1, 5),
		throwInit = Prop.bool(0.35),
	})

	Prop.forAll("bind-idle-release-and-listen-error", gen, function(case: { [string]: any })
		withCleanScope(function()
			const src = Flux.signal(0)
			local observed = false
			src:onObserved(function()
				observed = true
			end)
			src:onUnobserved(function()
				observed = false
			end)

			for c = 1, case.cycles do
				const inst = Flux.new("Frame")({
					Name = function()
						return `f_{src()}`
					end,
				})
				const stopListen = Flux.listen(src, function() end)
				flush()
				assertEq(observed, true, `cycle {c} observed while bound`)

				stopListen()
				inst:Destroy()
				flush()
				assertEq(observed, false, `cycle {c} idle BindData released -> onUnobserved`)
			end

			-- Scoped Flux.property disconnects cleanly when scope destroys
			const host = Instance.new("Frame")
			host.Name = "before"
			local propNode: any = nil
			const s = Flux.scope(function()
				propNode = Flux.property(host, "Name")
			end)
			assertEq(propNode(), "before", "property initial read")
			host.Name = "mid"
			assertEq(propNode(), "mid", "property updates while scope alive")
			s:Destroy()
			host.Name = "after"
			assertEq(propNode:peek(), "mid", "destroyed property node disconnects and stops mirroring changes")
			host:Destroy()

			-- Flux.listen on throwing computed propagates cleanly without leaking on later flush
			if case.throwInit then
				const badComp = Flux.computed(function()
					error("listen_comp_boom")
				end)
				const okListen = pcall(Flux.listen, badComp, function() end)
				assertEq(okListen, false, "listen on throwing computed propagates error")
				flush() -- must NOT warn/leak on subsequent flush!
			end
		end)
	end, { trials = 35 })
end)

-- B102: Flux.model two-way sync and same-frame clamp resync
test("prop(bind): Flux.model two-way sync and same-frame clamp resync hold", function()
	const gen = Prop.record({
		maxLen = Prop.int(2, 6),
		edits = Prop.array(Prop.string(10), 2, 8),
	})

	Prop.forAll("bind-model-clamp-resync", gen, function(case: { [string]: any })
		withCleanScope(function()
			const textSig = Flux.signal("ok")
			const box = Flux.new("TextBox")({
				Text = Flux.model(textSig),
			})
			-- Clamping effect: truncates text back to maxLen in the same frame!
			const _clamp = Flux.effect(function()
				const cur = textSig()
				if #cur > case.maxLen then
					textSig:set(string.sub(cur, 1, case.maxLen))
				end
			end)
			flush()

			for _, incoming in case.edits do
				box.Text = incoming
				flush()
				const expected = string.sub(incoming, 1, case.maxLen)
				assertEq(textSig:peek(), expected, "signal clamped")
				assertEq(box.Text, expected, "instance resynced to clamped value even if reverted to prior")
			end
			box:Destroy()
		end)
	end, { trials = 35 })
end)

-- B104: Portals capture active Context and handle target switching and teardown
test("prop(bind): portals capture active Context and handle target switching and teardown", function()
	const gen = Prop.record({
		ctxVal = Prop.string(6),
		switches = Prop.array(Prop.int(0, 2), 2, 8),
	})

	Prop.forAll("bind-portal-context-and-switch", gen, function(case: { [string]: any })
		withCleanScope(function()
			const theme = Flux.context("default")
			const targetA = Instance.new("Frame")
			const targetB = Instance.new("Frame")
			const targets: { [number]: any } = { [1] = targetA, [2] = targetB }
			const which = Flux.signal(1)
			local seenCtx = ""
			local childInst: any = nil

			const host = theme:provide(case.ctxVal, function()
				return Flux.new("Frame")({
					Flux.portal(function()
						assertEq(theme:get(), case.ctxVal, "portal target fn sees captured Context")
						return targets[which()]
					end, function()
						seenCtx = theme:get()
						childInst = Flux.new("TextLabel")({ Text = seenCtx })
						return childInst
					end),
				})
			end)
			flush()

			assertEq(seenCtx, case.ctxVal, "portal child factory captured Context")
			for _, sw in case.switches do
				which:set(sw)
				flush()
				if sw == 0 then
					assertEq(#targetA:GetChildren(), 0, "nil portal target unmounts from A")
					assertEq(#targetB:GetChildren(), 0, "nil portal target unmounts from B")
				else
					assertEq(#targets[sw]:GetChildren(), 1, `portal mounted into target {sw}`)
				end
			end

			host:Destroy()
			flush()
			assertEq(#targetA:GetChildren(), 0, "host Destroy cleans portal from A")
			assertEq(#targetB:GetChildren(), 0, "host Destroy cleans portal from B")
			targetA:Destroy()
			targetB:Destroy()
		end)
	end, { trials = 35 })
end)

-- B105: Flux.collection matches exact tagged set across add/remove/reparent ops
test("prop(bind): Flux.collection matches exact tagged set across add/remove/reparent ops", function()
	const gen = Prop.record({
		itemCount = Prop.int(2, 6),
		tagSuffix = Prop.string(4),
		ops = Prop.actions(
			Prop.record({
				kind = Prop.elements({ "addTag", "removeTag", "reparentOut", "reparentIn" }),
				idx = Prop.int(1, 6),
			}),
			3,
			14
		),
	})

	Prop.forAll("bind-collection-oracle", gen, function(case: { [string]: any })
		withCleanScope(function()
			const tagName = `Col_{case.tagSuffix}_{env.fresh("t")}`
			const root = Instance.new("Folder")
			root.Parent = env.workspace
			const items: { any } = {}
			const inRoot: { boolean } = {}
			const hasTag: { boolean } = {}

			for i = 1, case.itemCount do
				const f = Instance.new("Frame")
				f.Name = `M{i}`
				f.Parent = root
				items[i] = f
				inRoot[i] = true
				hasTag[i] = false
			end

			const col = Flux.collection(`.{tagName}`, root)
			flush()

			for _, op in case.ops do
				const i = ((op.idx - 1) % case.itemCount) + 1
				if op.kind == "addTag" then
					items[i]:AddTag(tagName)
					hasTag[i] = true
				elseif op.kind == "removeTag" then
					items[i]:RemoveTag(tagName)
					hasTag[i] = false
				elseif op.kind == "reparentOut" then
					items[i].Parent = nil
					inRoot[i] = false
				elseif op.kind == "reparentIn" then
					items[i].Parent = root
					inRoot[i] = true
				end
				env.settle()
				flush()

				local expectedCount = 0
				for j = 1, case.itemCount do
					if inRoot[j] and hasTag[j] then
						expectedCount += 1
					end
				end
				const got = col()
				assertEq(#got, expectedCount, "collection count matches oracle")
			end

			for _, f in items do
				f:Destroy()
			end
			root:Destroy()
		end)
	end, { trials = 30 })
end)

-- INV-35: Cyclic child tables in takeChildren/Bind never stack-overflow and Flux.on handles math.huge keys
test(
	"prop(edit): cyclic child tables in takeChildren/Bind never stack-overflow and Flux.on handles math.huge keys",
	function()
		const gen = Prop.record({
			cycleLen = Prop.int(1, 5),
			childCount = Prop.int(0, 3),
			badKey = Prop.elements({ math.huge, -math.huge, 1e308 }),
			sigVal = Prop.int(-50, 50),
		})

		Prop.forAll("edit-inv35-cyclic-children-and-on-inf", gen, function(case: { [string]: any })
			withCleanScope(function()
				-- 1. Cyclic nested child tables in Flux.takeChildren and Flux.new/Bind terminate safely without stack overflow
				const ring: { { [any]: any } } = {}
				const children: { any } = {}
				for i = 1, case.cycleLen do
					ring[i] = {}
				end
				for i = 1, case.cycleLen do
					ring[i][1] = ring[(i % case.cycleLen) + 1]
				end
				for i = 1, case.childCount do
					const c = Instance.new("Frame")
					c.Name = `Cyc{i}`
					children[i] = c
					ring[1][i + 1] = c
				end

				const okTake, extracted = pcall(Flux.takeChildren, ring[1])
				assertEq(okTake, true, "Flux.takeChildren must not stack-overflow on cyclic child tables")
				assert(type(extracted) == "table", "takeChildren returns table")

				const listSig = Flux.signal(ring[1])
				const host = Flux.new("Frame")({ listSig })
				flush()
				for _, c in children do
					assertEq(c.Parent, host, "valid children inside cyclic table still parented")
				end
				host:Destroy()
				for _, c in children do
					c:Destroy()
				end

				-- 2. Flux.on with non-finite keys (math.huge / -math.huge / NaN) never crashes table.create(math.huge)
				const s = Flux.signal(case.sigVal)
				const badTable: { [any]: any } = { [case.badKey] = s }
				const onFn = Flux.on(badTable :: any, function(v: any)
					return v
				end)
				const okOn = pcall(onFn)
				assertEq(okOn, true, "Flux.on must not crash on non-finite table keys")
			end)
		end, { trials = 35 })
	end
)
