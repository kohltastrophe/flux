--!nonstrict
--[[
	InstanceProperties: ReflectionService property discovery, ValueType mapping, class-qualified RANGES
	(Sound.Volume vs AudioFader.Volume), unpoisoned reflect cache, reads/writes, ValueBase and SILENT deduped
	watches, and destroy cleanup.
]]

local Helpers
if game ~= nil then
	Helpers =
		require(game:GetService("ReplicatedStorage"):WaitForChild("FluxInspect.unit"):WaitForChild("Helpers")) :: any
else
	Helpers = require("./Helpers")
end

const Compat = Helpers.Compat
const FluxInspect = Helpers.FluxInspect
const ExplorerTypes = FluxInspect.ExplorerTypes
const InstanceProperties = FluxInspect.InstanceProperties
const ValueTypes = FluxInspect.ValueTypes
const Enum = Compat.Enum
const ctest = Helpers.ctest
const expect = Helpers.expect
const settle = Helpers.settle
const advance = Helpers.advance
const test = Helpers.test
const advanceUntil = Helpers.advanceUntil

test("instance properties · valueType maps ReflectionType and ContentType", function()
	expect.eq(InstanceProperties.valueType({ EngineType = "Enum", EnumType = "Material" }), {
		kind = "EnumItem",
		enum = "Material",
	})
	expect.eq(InstanceProperties.valueType({ EngineType = "RefType", InstanceType = "BasePart" }), {
		kind = "Instance",
		className = "BasePart",
		optional = true,
	})
	const intType = InstanceProperties.valueType({ EngineType = "int", ScriptType = "number" })
	expect.eq(intType.kind, "number")
	expect.eq(intType.integer, true)
	expect.eq(
		InstanceProperties.valueType({ EngineType = "ContentId", ScriptType = "string" }, Enum.AssetType.Audio).asset,
		"audio"
	)
	expect.eq(
		InstanceProperties.valueType({ EngineType = "Content", ScriptType = "Content" }, Enum.AssetType.Image).asset,
		"image"
	)
	expect.eq(InstanceProperties.valueType({ EngineType = "ContentId" }, "MeshPart").asset, "mesh")
	expect.eq(InstanceProperties.valueType({ EngineType = "ContentId" }, "Animation").asset, "animation")
	expect.eq(InstanceProperties.valueType({ EngineType = "ContentId" }, "Video").asset, "other")

	-- Safe no-op reflect when ReflectionService / game is unavailable headless.
	expect.eq(InstanceProperties.reflect("Part"), {})
end)

test("instance properties · headless reflect security isolation and readableCache", function()
	const env = Helpers.sert.env.new({ signalBehavior = "Immediate" })
	const seam = Helpers.Testing.seam("InstanceProperties")
	const capItems = Enum.SecurityCapability:GetEnumItems()
	const capBasic = capItems[1]
	const capPlugin = Enum.SecurityCapability.Plugin
	const function makeCap(allowPlugin: boolean)
		return {
			Contains = function(_self, needed)
				if needed == capBasic then
					return true
				end
				return allowPlugin and needed == capPlugin
			end,
		}
	end

	local getPropsCalls = 0
	const mockService = {
		GetPropertiesOfClass = function(_self, className: string)
			getPropsCalls += 1
			if className ~= "Part" then
				return {}
			end
			return {
				{
					Name = "Name",
					Display = { Category = "Data" },
					Permits = { Read = capBasic, Write = capBasic },
					Type = { EngineType = "string", ScriptType = "string" },
				},
				{
					Name = "SecretPluginProp",
					Display = { Category = "Data" },
					Permits = { Read = capPlugin, Write = capPlugin },
					Type = { EngineType = "string", ScriptType = "string" },
				},
			}
		end,
	}

	local currentSec = makeCap(false)
	seam.setEnv(mockService, function()
		return currentSec
	end)

	const part = env.Instance.new("Part")
	const listUser = InstanceProperties.reflect("Part")
	expect.eq(#listUser, 1, "client security only sees Name")
	expect.eq(listUser[1].name, "Name")
	expect.eq(getPropsCalls, 1)

	-- Distinct security instance with identical capabilities hits the same canonical key.
	expect.eq(InstanceProperties.reflect("Part", makeCap(false)), listUser)
	expect.eq(getPropsCalls, 1, "canonical security key avoids duplicate ReflectionService call")

	-- Higher privilege context does not read poisoned lower-privilege cache (and vice versa).
	currentSec = makeCap(true)
	const listPlugin = InstanceProperties.reflect("Part")
	expect.eq(#listPlugin, 2, "plugin security sees both Name and SecretPluginProp without cache poisoning")
	expect.eq(getPropsCalls, 2)
	currentSec = makeCap(false)
	expect.eq(InstanceProperties.reflect("Part"), listUser, "client security still sees only Name")

	-- Same-ClassName sample caches filtered readable properties per (cacheKey, className).
	local readCount = 0
	const sample1 = setmetatable({}, {
		__index = function(_self, key: string)
			if key == "ClassName" then
				return "Part"
			end
			readCount += 1
			return if key == "Name" then "Sample1" else error("unreadable")
		end,
	})
	const sample2 = setmetatable({}, {
		__index = function(_self, key: string)
			if key == "ClassName" then
				return "Part"
			end
			readCount += 1
			return if key == "Name" then "Sample2" else error("unreadable")
		end,
	})
	currentSec = makeCap(true)
	const filtered1 = InstanceProperties.reflect("Part", nil, sample1 :: any)
	expect.eq(#filtered1, 1, "unreadable SecretPluginProp filtered out on sample1")
	expect.eq(readCount, 2, "sample1 probes each reflected property once")
	const filtered2 = InstanceProperties.reflect("Part", nil, sample2 :: any)
	expect.eq(filtered2, filtered1, "second Part sample hits cached readable list")
	expect.eq(readCount, 2, "cached readable list skips property pcalls on second sample")

	-- Mismatched sample ClassName still filters without overwriting the Part readable cache.
	const folder = env.Instance.new("Folder")
	const folderFiltered = InstanceProperties.reflect("Part", nil, folder)
	expect.eq(#folderFiltered, 1)
	expect.eq(InstanceProperties.reflect("Part", nil, sample2 :: any), filtered1)
	expect.eq(#InstanceProperties.reflect("Part", nil, part), 1)
	env:destroy()
end)

test(
	"instance properties · headless watchLimit FIFO promotion, Destroying cleanup, Parent reject, renameAttribute, describe",
	function()
		const env = Helpers.sert.env.new({ signalBehavior = "Immediate" })
		const root = env.Instance.new("Folder")
		root.Name = "PropsRoot"
		root.Parent = env.workspace

		const function makePart(name: string)
			const p = env.Instance.new("Part")
			p.Name = name
			p.Parent = root
			return p
		end
		const p1, p2, p3, p4 = makePart("P1"), makePart("P2"), makePart("P3"), makePart("P4")
		const byId: { [string]: any } = { p1 = p1, p2 = p2, p3 = p3, p4 = p4 }

		local customCalls = 0
		const adapter = InstanceProperties.adapter({
			instance = function(id: string)
				return byId[id]
			end,
			interval = 0.05,
			watchLimit = 2,
			describe = function()
				error("boom")
			end,
		})

		-- watchLimit FIFO queue promotion + Destroying cleanup.
		const events = { p1 = {}, p2 = {}, p3 = {}, p4 = {} }
		const function listen(key: string)
			return adapter.watch(key, function(name)
				table.insert(events[key], name)
			end)
		end
		const stop1 = listen("p1")
		const stop2 = listen("p2")
		const stop3 = listen("p3")
		const stop4 = listen("p4")

		-- p1 and p2 poll tags; p3 and p4 wait in FIFO queue.
		p1:AddTag("T1")
		p2:AddTag("T2")
		p3:AddTag("T3")
		p4:AddTag("T4")
		Helpers.advance(0.1)
		expect(table.find(events.p1, ExplorerTypes.TAGS) ~= nil, "p1 polled")
		expect(table.find(events.p2, ExplorerTypes.TAGS) ~= nil, "p2 polled")
		expect.eq(#events.p3, 0, "p3 waits behind watchLimit")
		expect.eq(#events.p4, 0, "p4 waits behind watchLimit")

		-- Destroying p1 triggers Destroying:Once(stop) and promotes p3 (oldest waiter) ahead of p4.
		p1:Destroy()
		p3:AddTag("T3Next")
		p4:AddTag("T4Next")
		Helpers.advance(0.1)
		expect(table.find(events.p3, ExplorerTypes.TAGS) ~= nil, "p3 promoted in FIFO order after p1 destroyed")
		expect.eq(#events.p4, 0, "p4 remains queued while p2 and p3 hold the 2 slots")

		-- Destroyed p1 emits no further callbacks even if mutated directly.
		const p1Before = #events.p1
		p1.Name = "Ghost"
		p1:SetAttribute("AfterDestroy", true)
		Helpers.advance(0.1)
		expect.eq(#events.p1, p1Before, "destroyed instance watch disconnected by Destroying:Once")

		-- Stopping p2 promotes p4.
		stop2()
		p4:AddTag("T4Promoted")
		Helpers.advance(0.1)
		expect(table.find(events.p4, ExplorerTypes.TAGS) ~= nil, "p4 promoted after stop2")

		-- Enqueueing a new watcher while waitHead > 1 must not lose live queued watchers.
		const p5 = makePart("P5")
		byId.p5 = p5
		events.p5 = {}
		const p6 = makePart("P6")
		byId.p6 = p6
		events.p6 = {}
		const p7 = makePart("P7")
		byId.p7 = p7
		events.p7 = {}
		const p8 = makePart("P8")
		byId.p8 = p8
		events.p8 = {}
		const stop5 = listen("p5")
		const stop6 = listen("p6")
		stop3()
		const stop7 = listen("p7")
		const stop8 = listen("p8")
		stop4()
		stop5()
		stop6()
		p7:AddTag("T7")
		p8:AddTag("T8")
		Helpers.advance(0.1)
		expect(table.find(events.p7, ExplorerTypes.TAGS) ~= nil, "p7 promoted after queue advanced with waitHead > 1")
		expect(table.find(events.p8, ExplorerTypes.TAGS) ~= nil, "p8 promoted after queue advanced with waitHead > 1")

		stop1()
		stop7()
		stop8()

		-- Reject setting Parent on default setProp.
		const otherRoot = env.Instance.new("Folder")
		otherRoot.Parent = env.workspace
		const okParent, whyParent = adapter.set({ "p2" }, "Parent", otherRoot)
		expect.eq(okParent, false)
		expect.eq(whyParent, InstanceProperties.PARENT)
		expect.eq(p2.Parent, root, "Parent unchanged after rejection")

		-- Custom options.set still receives Parent if host overrides it.
		const customAdapter = InstanceProperties.adapter({
			instance = function(id: string)
				return byId[id]
			end,
			set = function()
				customCalls += 1
				return true
			end,
		})
		expect.eq({ customAdapter.set({ "p2" }, "Parent", otherRoot) }, { true })
		expect.eq(customCalls, 1)
		customAdapter:Destroy()

		-- renameAttribute validates `to`, rejects collisions, and rejects missing `from`.
		p2:SetAttribute("Speed", 10)
		p2:SetAttribute("Existing", 99)
		expect.eq(
			select(1, adapter.renameAttribute({ "p2" }, "Speed", "bad name")),
			false,
			"invalid attribute name rejected"
		)
		expect.eq(select(1, adapter.renameAttribute({ "p2" }, "Speed", "RBXReserved")), false, "RBX prefix rejected")
		const okDup, whyDup = adapter.renameAttribute({ "p2" }, "Speed", "Existing")
		expect.eq(okDup, false)
		expect.eq(whyDup, "Attribute already exists")
		expect.eq(p2:GetAttribute("Speed"), 10, "collision leaves source intact")
		expect.eq(p2:GetAttribute("Existing"), 99, "collision leaves destination intact")
		const okMissing, whyMissing = adapter.renameAttribute({ "p2" }, "NoSuchAttr", "Renamed")
		expect.eq(okMissing, false)
		expect(type(whyMissing) == "string", "missing source returns error reason")

		-- options.describe wrapped in pcall falls back to GetFullName.
		expect(string.find(adapter.describe(p2), "P2", 1, true) ~= nil, "throwing describe falls back to GetFullName")

		adapter:Destroy()
		adapter:Destroy() -- idempotent
		env:destroy()
	end
)

test(
	"instance properties · unparented watched instances evict poll slots, :Destroy() works with Flux.cleanup/dispose, and default() survives nil Instance",
	function()
		const env = Helpers.sert.env.new({ signalBehavior = "Immediate" })
		const Flux = Helpers.Flux
		const InstanceTree = FluxInspect.InstanceTree
		const root = env.Instance.new("Folder")
		root.Name = "EvictRoot"
		root.Parent = env.workspace

		const function makePart(name: string)
			const p = env.Instance.new("Part")
			p.Name = name
			p.Parent = root
			return p
		end
		const p1, p2, p3 = makePart("P1"), makePart("P2"), makePart("P3")
		const byId: { [string]: any } = { p1 = p1, p2 = p2, p3 = p3 }

		const adapter = InstanceProperties.adapter({
			instance = function(id: string)
				return byId[id]
			end,
			interval = 0.05,
			watchLimit = 1,
		})

		const events = { p1 = {}, p2 = {}, p3 = {} }
		const stop1 = adapter.watch("p1", function(name)
			table.insert(events.p1, name)
		end)
		const stop2 = adapter.watch("p2", function(name)
			table.insert(events.p2, name)
		end)
		const stop3 = adapter.watch("p3", function(name)
			table.insert(events.p3, name)
		end)

		p1:AddTag("T1")
		p2:AddTag("T2")
		Helpers.advance(0.1)
		expect(table.find(events.p1, ExplorerTypes.TAGS) ~= nil, "p1 holds the single poll slot")
		expect.eq(#events.p2, 0, "p2 queued behind p1")

		-- Unparent / remove p1 from options.instance WITHOUT calling stop1() or p1:Destroy().
		byId.p1 = nil
		Helpers.advance(0.1)
		-- Poll evicts p1's slot and promotes p2; subsequent tag change on p2 is detected.
		p2:AddTag("T2AfterPromote")
		Helpers.advance(0.1)
		expect(table.find(events.p2, ExplorerTypes.TAGS) ~= nil, "evicting missing p1 promotes queued p2")
		expect.eq(#events.p3, 0, "p3 stays queued behind promoted p2")

		-- Evicting p2 promotes p3; evicting p3 leaves zero active polls cleanly.
		byId.p2 = nil
		Helpers.advance(0.1)
		p3:AddTag("T3AfterPromote")
		Helpers.advance(0.1)
		expect(table.find(events.p3, ExplorerTypes.TAGS) ~= nil, "evicting missing p2 promotes queued p3")
		byId.p3 = nil
		Helpers.advance(0.1)

		-- Stopping already-evicted watches is idempotent.
		stop1()
		stop2()
		stop3()

		-- Integrated InstanceTree + InstanceProperties: Parent = nil prunes id and evicts poll slot.
		const t1, t2 = makePart("T1"), makePart("T2")
		const tree = InstanceTree.adapter({
			root = root,
			interval = 0.05,
			properties = {
				interval = 0.05,
				watchLimit = 1,
			},
		})
		const t1Id = tree.id(t1) :: string
		const t2Id = tree.id(t2) :: string
		const treeEvents = { t1 = {}, t2 = {} }
		const stopT1 = tree.properties.watch(t1Id, function(name)
			table.insert(treeEvents.t1, name)
		end)
		const stopT2 = tree.properties.watch(t2Id, function(name)
			table.insert(treeEvents.t2, name)
		end)
		t1:AddTag("A")
		t2:AddTag("B")
		Helpers.advance(0.1)
		expect(table.find(treeEvents.t1, ExplorerTypes.TAGS) ~= nil, "tree t1 polled first")
		expect.eq(#treeEvents.t2, 0, "tree t2 queued behind watchLimit=1")

		-- Unparenting t1 triggers DescendantRemoving -> forget(t1) -> options.instance(t1Id) == nil -> poll evicts slot.
		t1.Parent = nil
		Helpers.advance(0.1)
		expect.eq(tree.instance(t1Id), nil, "DescendantRemoving forgot unparented t1")
		Helpers.advance(0.1)
		t2:AddTag("B2")
		Helpers.advance(0.1)
		expect(table.find(treeEvents.t2, ExplorerTypes.TAGS) ~= nil, "unparenting t1 frees poll slot for t2")
		stopT1()
		stopT2()
		tree:Destroy()

		-- default() returns (false, nil) cleanly when Instance is unavailable in headless mode.
		const hasDef, defVal = adapter.default("missing", "Transparency")
		expect.eq(hasDef, false)
		expect.eq(defVal, nil)
		byId.p2 = p2
		const hasDef2, defVal2 = adapter.default("p2", "Transparency")
		expect.eq(hasDef2, false, "headless default returns false without crashing when global Instance is nil")
		expect.eq(defVal2, nil)

		-- Direct Flux.cleanup and Flux.dispose integration via :Destroy().
		local firedAfterScope = 0
		const scopedAdapter = InstanceProperties.adapter({
			instance = function(id: string)
				return byId[id]
			end,
		})
		const scope = Flux.scope(function()
			Flux.cleanup(scopedAdapter)
		end)
		scopedAdapter.watch("p2", function()
			firedAfterScope += 1
		end)
		scope:Destroy()
		p2.Name = "ChangedAfterScope"
		Helpers.advance(0.1)
		expect.eq(firedAfterScope, 0, "Flux.cleanup(propsAdapter) calls :Destroy() on scope teardown")
		scopedAdapter:Destroy() -- idempotent

		local firedAfterDispose = 0
		const disposedAdapter = InstanceProperties.adapter({
			instance = function(id: string)
				return byId[id]
			end,
		})
		disposedAdapter.watch("p2", function()
			firedAfterDispose += 1
		end)
		Flux.dispose(disposedAdapter)
		p2.Name = "ChangedAfterDispose"
		Helpers.advance(0.1)
		expect.eq(firedAfterDispose, 0, "Flux.dispose(propsAdapter) calls :Destroy()")
		disposedAdapter:Destroy() -- idempotent

		adapter:Destroy()
		env:destroy()
	end
)

ctest(
	"instance properties · reflect maps class properties, class-qualified ranges, and never poisons cache",
	function()
		const list = InstanceProperties.reflect("Part")
		expect.eq(InstanceProperties.reflect("Part"), list, "read once per class")
		const byName = {}
		const categories = {}
		for _, property in list do
			byName[property.name] = property
			categories[property.category or "Other"] = true
		end
		expect.eq(byName.Anchored.type.kind, "boolean")
		expect.eq(byName.Transparency.type.kind, "number")
		expect.eq(byName.Color.type.kind, "Color3")
		expect.eq(byName.Size.type.kind, "Vector3")
		expect.eq(byName.CFrame.type.kind, "CFrame")
		expect.eq(byName.Material.type.kind, "EnumItem")
		expect.eq(byName.Material.type.enum, "Material")
		expect.eq(byName.Parent.readOnly, InstanceProperties.PARENT, "moving is the explorer's drag")
		expect.eq(byName.Anchored.readOnly, nil, "a game script writes Anchored")
		expect(categories.Appearance and categories.Data and categories.Behavior, "Studio's categories")

		-- Sample filtering never mutates or poisons the shared class cache.
		const filtered = InstanceProperties.reflect("Part", nil, Instance.new("Folder"))
		expect(#filtered < #list, "Folder sample filters out Part-only members")
		expect.eq(InstanceProperties.reflect("Part"), list, "shared Part class cache remains intact")

		const weld = {}
		for _, property in InstanceProperties.reflect("Weld") do
			weld[property.name] = property
		end
		expect.eq(weld.Part0.type.kind, "Instance")
		expect.eq(weld.Part0.type.className, "BasePart", "a reference names its class")

		const sound = {}
		for _, property in InstanceProperties.reflect("Sound") do
			sound[property.name] = property
		end
		expect.eq(sound.SoundId.type.asset, "audio", "an asset id knows what it points at")
		expect.eq(sound.Volume.type.min, 0, "Sound.Volume clamps at [0, 10]")
		expect.eq(sound.Volume.type.max, 10)

		-- AudioFader.Volume (in dB) is NOT falsely clamped to Sound.Volume's [0, 10].
		const audioFaderProps = InstanceProperties.reflect("AudioFader")
		if #audioFaderProps > 0 then
			const fader = {}
			for _, property in audioFaderProps do
				fader[property.name] = property
			end
			if fader.Volume ~= nil then
				expect.eq(fader.Volume.type.min, nil, "AudioFader.Volume does not inherit Sound.Volume min=0")
				const okNeg, parsedNeg = ValueTypes.parse("-12", fader.Volume.type)
				expect.eq(okNeg, true, "AudioFader.Volume accepts negative dB")
				expect.eq(parsedNeg, -12)
			end
		end

		-- Failed/unknown class reflection is not cached.
		expect.eq(InstanceProperties.reflect("NonExistentFakeClass_Spec"), {})
	end
)

ctest(
	"instance properties · adapter reads, set/setAttribute options, ValueBase watches, and SILENT deduped polling",
	function()
		const folder = Instance.new("Folder")
		folder.Name = "SpecPropsFolder"
		const part = Instance.new("Part")
		part.Name = "SpecPart"
		part.Transparency = 0.25
		part.Parent = folder
		const numVal = Instance.new("NumberValue")
		numVal.Name = "SpecNum"
		numVal.Value = 3
		numVal.Parent = folder
		folder.Parent = if Helpers.PLAYER then Helpers.stage() else game:GetService("ServerStorage")
		Helpers.sert.defer(function()
			folder:Destroy()
		end)

		const byId: { [string]: Instance } = { part = part, num = numVal }
		const adapter = InstanceProperties.adapter({
			instance = function(id: string): Instance?
				return byId[id]
			end,
			interval = 0.05,
			writable = function(_inst: Instance, info): string?
				return if info.name == "CastShadow" then "Locked in spec." else nil
			end,
		})

		const ok, err = pcall(function()
			const props = adapter.properties("part")
			local castShadow = nil
			for _, info in props do
				if info.name == "CastShadow" then
					castShadow = info
					break
				end
			end
			expect(castShadow ~= nil and castShadow.readOnly == "Locked in spec.", "writable rule marks readOnly")

			expect.eq(adapter.get("part", "Name"), "SpecPart")
			expect.eq(adapter.label("part"), "SpecPart")
			expect.eq(select(2, adapter.label("part")), "Part")
			expect.eq(adapter.resolve("part"), part)
			expect(string.find(adapter.describe(part), "SpecPart", 1, true) ~= nil)

			expect.eq({ adapter.set({ "part" }, "Transparency", 0.5) }, { true })
			expect.near(part.Transparency, 0.5, 1e-4)
			const hasDefault, defVal = adapter.default("part", "Transparency")
			expect.eq(hasDefault, true)
			expect.eq(defVal, 0)
			expect.eq(adapter.default("part", "Name"), false)

			expect(adapter.fallback("part", "CustomPhysicalProperties") ~= nil)
			expect.eq(adapter.fallback("part", "Name"), nil)

			-- Attributes.
			expect.eq({ adapter.setAttribute({ "part" }, "Speed", 10) }, { true })
			expect.eq(adapter.attributes("part").Speed, 10)
			expect.eq({ adapter.renameAttribute({ "part" }, "Speed", "Pace") }, { true })
			expect.eq(adapter.attributes("part").Speed, nil)
			expect.eq(adapter.attributes("part").Pace, 10)
			expect.eq(select(1, adapter.renameAttribute({ "part" }, "Pace", "bad name")), false)
			expect.eq(select(1, adapter.renameAttribute({ "part" }, "MissingAttr", "ValidAttr")), false)
			expect.eq({ adapter.set({ "part" }, "Parent", folder) }, { false, InstanceProperties.PARENT })
			part:SetAttribute("Taken", 42)
			expect.eq({ adapter.renameAttribute({ "part" }, "Pace", "Taken") }, { false, "Attribute already exists" })
			expect.eq(part:GetAttribute("Pace"), 10)
			expect.eq(part:GetAttribute("Taken"), 42)

			-- Tags + ValueBase + SILENT deduped watch polling.
			const events: { string? } = {}
			const stopPart = adapter.watch("part", function(name)
				table.insert(events, name)
			end)
			const valEvents: { string? } = {}
			const stopVal = adapter.watch("num", function(name)
				table.insert(valEvents, name)
			end)

			expect.eq({ adapter.addTag({ "part" }, "Tagged") }, { true })
			expect.eq(adapter.tags("part"), { "Tagged" })
			expect(
				advanceUntil(function(): boolean
					return table.find(events, ExplorerTypes.TAGS) ~= nil
				end, 0.5),
				"shared poll notifies on tag change"
			)
			expect.eq({ adapter.removeTag({ "part" }, "Tagged") }, { true })
			expect.eq(adapter.tags("part"), {})

			part:SetAttribute("Other", true)
			expect(
				advanceUntil(function(): boolean
					return table.find(events, ExplorerTypes.ATTRIBUTES) ~= nil
				end, 0.5),
				"AttributeChanged notifies with ATTRIBUTES sentinel"
			)

			-- Updating a SILENT property via script fires Changed once; poll must not double-trigger it.
			table.clear(events)
			part.Position = Compat.Vector3.new(10, 5, -2)
			expect(
				advanceUntil(function(): boolean
					return table.find(events, "Position") ~= nil
				end, 0.3),
				"Position notifies via Changed"
			)
			local posCount = 0
			for _, name in events do
				if name == "Position" then
					posCount += 1
				end
			end
			advance(0.15)
			local posCountAfterPoll = 0
			for _, name in events do
				if name == "Position" then
					posCountAfterPoll += 1
				end
			end
			expect.eq(posCountAfterPoll, posCount, "SILENT property does not duplicate-trigger on subsequent poll tick")

			-- ValueBase watches Value, Name, and Archivable.
			numVal.Value = 9
			numVal.Name = "RenamedNum"
			numVal.Archivable = false
			expect(
				advanceUntil(function(): boolean
					return table.find(valEvents, "Value") ~= nil
						and table.find(valEvents, "Name") ~= nil
						and table.find(valEvents, "Archivable") ~= nil
				end, 0.5),
				"ValueBase Changed + GetPropertyChangedSignal notify on Value, Name, and Archivable"
			)

			stopPart()
			stopVal()

			-- Custom `set` and `setAttribute` hooks.
			const hookCalls = {}
			const customAdapter = InstanceProperties.adapter({
				instance = function(id: string): Instance?
					return byId[id]
				end,
				set = function(targets: { Instance }, prop: string, value: any): (boolean, string?)
					table.insert(hookCalls, { "set", #targets, prop, value })
					return true
				end,
				setAttribute = function(targets: { Instance }, attr: string, value: any): (boolean, string?)
					table.insert(hookCalls, { "setAttribute", #targets, attr, value })
					return true
				end,
			})
			expect.eq({ customAdapter.set({ "part" }, "Transparency", 0.1) }, { true })
			expect.eq({ customAdapter.setAttribute({ "part" }, "Custom", 77) }, { true })
			expect.eq(#hookCalls, 2)
			expect.eq(hookCalls[1][1], "set")
			expect.eq(hookCalls[2][1], "setAttribute")
			customAdapter:Destroy()

			-- Missing ids answer GONE.
			expect.eq({ adapter.set({ "missing" }, "Name", "X") }, { false, ExplorerTypes.GONE })
			expect.eq({ adapter.setAttribute({ "missing" }, "A", 1) }, { false, ExplorerTypes.GONE })
			expect.eq({ adapter.renameAttribute({ "missing" }, "A", "B") }, { false, ExplorerTypes.GONE })
			expect.eq({ adapter.addTag({ "missing" }, "T") }, { false, ExplorerTypes.GONE })
			expect.eq({ adapter.removeTag({ "missing" }, "T") }, { false, ExplorerTypes.GONE })
		end)

		adapter:Destroy()
		folder:Destroy()
		if not ok then
			error(err)
		end
	end
)

ctest("instance properties · adapter:Destroy() disconnects active watch listeners", function()
	const folder = Instance.new("Folder")
	folder.Name = "WatchFolder"
	const part = Instance.new("Part")
	part.Name = "WatchedPart"
	part.Parent = folder
	folder.Parent = if Helpers.PLAYER then Helpers.stage() else game:GetService("ServerStorage")
	Helpers.sert.defer(function()
		folder:Destroy()
	end)

	const byId: { [string]: Instance } = { part = part }
	const adapter = InstanceProperties.adapter({
		instance = function(id: string): Instance?
			return byId[id]
		end,
	})

	local fired = 0
	adapter.watch("part", function()
		fired += 1
	end)

	part.Name = "BeforeDestroy"
	settle(0.1)
	expect(fired >= 1, "active watch notifies on property change before destroy")

	const atDestroy = fired
	adapter:Destroy()
	part.Name = "AfterDestroy"
	part:SetAttribute("AfterTag", true)
	settle(0.15)
	expect.eq(fired, atDestroy, "destroyed adapter no longer delivers watch callbacks")
	folder:Destroy()
end)

ctest("instance properties · watchLimit FIFO promotion, Destroying cleanup, and describe pcall in Studio", function()
	const folder = Instance.new("Folder")
	folder.Name = "LimitFolder"
	const p1, p2, p3 = Instance.new("Part"), Instance.new("Part"), Instance.new("Part")
	p1.Name, p2.Name, p3.Name = "P1", "P2", "P3"
	p1.Parent, p2.Parent, p3.Parent = folder, folder, folder
	folder.Parent = if Helpers.PLAYER then Helpers.stage() else game:GetService("ServerStorage")
	Helpers.sert.defer(function()
		folder:Destroy()
	end)

	const byId: { [string]: Instance } = { p1 = p1, p2 = p2, p3 = p3 }
	const adapter = InstanceProperties.adapter({
		instance = function(id: string): Instance?
			return byId[id]
		end,
		interval = 0.05,
		watchLimit = 1,
		describe = function()
			error("describe failed")
		end,
	})

	const ok, err = pcall(function()
		expect(string.find(adapter.describe(p1), "P1", 1, true) ~= nil, "describe pcall fallback works in Studio")

		local p1Tags, p2Tags, p3Tags = 0, 0, 0
		const stop1 = adapter.watch("p1", function(name)
			if name == ExplorerTypes.TAGS then
				p1Tags += 1
			end
		end)
		const stop2 = adapter.watch("p2", function(name)
			if name == ExplorerTypes.TAGS then
				p2Tags += 1
			end
		end)
		const stop3 = adapter.watch("p3", function(name)
			if name == ExplorerTypes.TAGS then
				p3Tags += 1
			end
		end)

		p1:AddTag("A")
		p2:AddTag("B")
		p3:AddTag("C")
		expect(
			advanceUntil(function(): boolean
				return p1Tags >= 1
			end, 0.5),
			"first watcher polls"
		)
		expect.eq(p2Tags, 0, "p2 queued behind limit=1")
		expect.eq(p3Tags, 0, "p3 queued behind limit=1")

		p1:Destroy()
		p2:AddTag("B2")
		expect(
			advanceUntil(function(): boolean
				return p2Tags >= 1
			end, 0.5),
			"destroying p1 promotes p2 in FIFO order"
		)
		expect.eq(p3Tags, 0, "p3 stays queued behind p2")

		stop1()
		stop2()
		stop3()
	end)
	adapter:Destroy()
	folder:Destroy()
	if not ok then
		error(err)
	end
end)

test("instance properties · poll loop survives throwing watcher callbacks on polled properties and tags", function()
	const env = Helpers.sert.env.new({ signalBehavior = "Immediate" })
	const seam = Helpers.Testing.seam("InstanceProperties")
	const capBasic = Enum.SecurityCapability:GetEnumItems()[1]
	const mockSec = {
		Contains = function(_self, needed)
			return needed == capBasic
		end,
	}
	seam.setEnv({
		GetPropertiesOfClass = function(_self, className: string)
			if className ~= "Part" then
				return {}
			end
			return {
				{
					Name = "CFrame",
					Display = { Category = "Data" },
					Permits = { Read = capBasic, Write = capBasic },
					Type = { EngineType = "CoordinateFrame", ScriptType = "CFrame" },
				},
			}
		end,
	}, function()
		return mockSec
	end)

	const root = env.Instance.new("Folder")
	root.Parent = env.workspace
	const function makeNoopSignal()
		return {
			Connect = function()
				return {
					Disconnect = function() end,
				}
			end,
		}
	end
	const p1Tags = {}
	const p1 = {
		Name = "Thrower",
		ClassName = "Part",
		CFrame = Compat.CFrame.new(0, 0, 0),
		Changed = makeNoopSignal(),
		AttributeChanged = makeNoopSignal(),
		Destroying = makeNoopSignal(),
		IsA = function(_self, className: string)
			return className == "Part" or className == "BasePart" or className == "Instance"
		end,
		GetTags = function()
			return table.clone(p1Tags)
		end,
	}
	const p2 = env.Instance.new("Part")
	p2.Name = "Survivor"
	p2.Parent = root
	const byId: { [string]: any } = { p1 = p1, p2 = p2 }

	const adapter = InstanceProperties.adapter({
		instance = function(id: string)
			return byId[id]
		end,
		interval = 0.05,
	})

	const throwNames: { string? } = {}
	const p2Events: { string? } = {}
	const stop1 = adapter.watch("p1", function(name)
		table.insert(throwNames, name)
		error("watcher callback boom")
	end)
	const stop2 = adapter.watch("p2", function(name)
		table.insert(p2Events, name)
	end)

	-- Trigger both a silent polled property (CFrame) and tag change on p1, plus tag change on p2.
	p1.CFrame = Compat.CFrame.new(1, 2, 3)
	table.insert(p1Tags, "BadTag")
	p2:AddTag("GoodTag1")
	Helpers.advance(0.1)
	expect(table.find(throwNames, "CFrame") ~= nil, "throwing watcher invoked for polled silent property")
	expect(table.find(throwNames, ExplorerTypes.TAGS) ~= nil, "throwing watcher invoked for polled tags")
	expect.eq(p2Events, { ExplorerTypes.TAGS }, "healthy watcher still receives notification in the same poll tick")

	-- Next poll tick still fires because schedulePoll() re-armed despite errors.
	p2:AddTag("GoodTag2")
	Helpers.advance(0.1)
	expect.eq(
		p2Events,
		{ ExplorerTypes.TAGS, ExplorerTypes.TAGS },
		"shared poll loop stays alive across subsequent ticks"
	)

	stop1()
	stop2()
	adapter:Destroy()
	env:destroy()
end)

test("instance properties · watchLimit == 0 never enqueues and stop() immediately clears queued slots", function()
	const env = Helpers.sert.env.new({ signalBehavior = "Immediate" })
	const seam = Helpers.Testing.seam("InstanceProperties")
	const root = env.Instance.new("Folder")
	root.Parent = env.workspace

	const function makePart(name: string)
		const p = env.Instance.new("Part")
		p.Name = name
		p.Parent = root
		return p
	end
	const p1, p2, p3 = makePart("Q1"), makePart("Q2"), makePart("Q3")
	const byId: { [string]: any } = { p1 = p1, p2 = p2, p3 = p3 }

	-- watchLimit == 0 must not enqueue into waitQueue at all.
	const zeroAdapter = InstanceProperties.adapter({
		instance = function(id: string)
			return byId[id]
		end,
		interval = 0.05,
		watchLimit = 0,
	})
	const zStop1 = zeroAdapter.watch("p1", function() end)
	const zStop2 = zeroAdapter.watch("p2", function() end)
	const zEntries, zHead, zTail = seam.waitQueueState(zeroAdapter)
	expect.eq(zEntries, 0, "watchLimit == 0 enqueues zero entries")
	expect.eq(zHead, 1)
	expect.eq(zTail, 0)
	zStop1()
	zStop2()
	zeroAdapter:Destroy()

	-- watchLimit == 1: stop() immediately clears waitQueue slot and compacts waitHead.
	const limited = InstanceProperties.adapter({
		instance = function(id: string)
			return byId[id]
		end,
		interval = 0.05,
		watchLimit = 1,
	})
	const p3Events: { string? } = {}
	const stop1 = limited.watch("p1", function() end)
	const stop2 = limited.watch("p2", function() end)
	const stop3 = limited.watch("p3", function(name)
		table.insert(p3Events, name)
	end)
	local entries, head, tail = seam.waitQueueState(limited)
	expect.eq(entries, 2, "p2 and p3 queued behind p1")
	expect.eq(head, 1)
	expect.eq(tail, 2)

	-- Stopping head waiter (p2) clears its slot and advances waitHead immediately.
	stop2()
	entries, head, tail = seam.waitQueueState(limited)
	expect.eq(entries, 1, "cancelled head waiter removed from waitQueue immediately")
	expect.eq(head, 2, "waitHead advances past cleared head slot")
	expect.eq(tail, 2)

	-- Stopping active p1 promotes p3 and resets the empty queue.
	stop1()
	entries, head, tail = seam.waitQueueState(limited)
	expect.eq(entries, 0)
	expect.eq(head, 1)
	expect.eq(tail, 0)
	p3:AddTag("LiveAfterHeadCancel")
	Helpers.advance(0.1)
	expect.eq(p3Events, { ExplorerTypes.TAGS }, "p3 promoted after p2 cancelled and p1 stopped")

	-- Cancelling tail waiter before head waiter clears tail immediately, then cancelling head resets queue.
	const stop1b = limited.watch("p1", function() end)
	const stop2b = limited.watch("p2", function() end)
	entries, head, tail = seam.waitQueueState(limited)
	expect.eq(entries, 2)
	stop2b()
	entries, head, tail = seam.waitQueueState(limited)
	expect.eq(entries, 1, "cancelled tail waiter removed from waitQueue immediately")
	expect.eq(head, 1)
	stop1b()
	entries, head, tail = seam.waitQueueState(limited)
	expect.eq(entries, 0, "queue cleared once remaining head waiter is stopped")
	expect.eq(head, 1)
	expect.eq(tail, 0)

	stop3()
	limited:Destroy()
	env:destroy()
end)

test("instance properties · readableCache isolates caller runtime privilege from explicit security filter", function()
	const seam = Helpers.Testing.seam("InstanceProperties")
	const capItems = Enum.SecurityCapability:GetEnumItems()
	const capBasic = capItems[1]
	const capPlugin = Enum.SecurityCapability.Plugin
	const function makeCap(allowPlugin: boolean)
		return {
			Contains = function(_self, needed)
				if needed == capBasic then
					return true
				end
				return allowPlugin and needed == capPlugin
			end,
		}
	end

	const mockService = {
		GetPropertiesOfClass = function(_self, className: string)
			if className ~= "Part" then
				return {}
			end
			return {
				{
					Name = "Name",
					Display = { Category = "Data" },
					Permits = { Read = capBasic, Write = capBasic },
					Type = { EngineType = "string", ScriptType = "string" },
				},
				{
					Name = "RuntimeGuardedProp",
					Display = { Category = "Data" },
					Permits = { Read = capBasic, Write = capBasic },
					Type = { EngineType = "string", ScriptType = "string" },
				},
				{
					Name = "SecretPluginProp",
					Display = { Category = "Data" },
					Permits = { Read = capPlugin, Write = capPlugin },
					Type = { EngineType = "string", ScriptType = "string" },
				},
			}
		end,
	}

	local callerHasPlugin = false
	local currentSec = makeCap(false)
	seam.setEnv(mockService, function()
		return currentSec
	end)

	local probeCount = 0
	const sample = setmetatable({}, {
		__index = function(_self, key: string)
			if key == "ClassName" then
				return "Part"
			end
			probeCount += 1
			if key == "Name" then
				return "SamplePart"
			elseif key == "SecretPluginProp" or key == "RuntimeGuardedProp" then
				if not callerHasPlugin then
					error("lacking capability")
				end
				return "Allowed"
			end
			error("unknown prop")
		end,
	})

	-- Lower-privilege caller reflects with broader explicit security + sample: only Name is readable.
	const lowWithBroad = InstanceProperties.reflect("Part", makeCap(true), sample :: any)
	expect.eq(#lowWithBroad, 1, "lower-privilege caller filters out unreadable properties even with broader security")
	expect.eq(lowWithBroad[1].name, "Name")

	-- Higher-privilege caller reflecting with security = nil + sample must NOT see poisoned lower-privilege cache.
	callerHasPlugin = true
	currentSec = makeCap(true)
	const highDefault = InstanceProperties.reflect("Part", nil, sample :: any)
	expect.eq(#highDefault, 3, "higher-privilege caller preserves all readable properties without cache poisoning")

	-- Reverse direction: higher-privilege caller with narrower explicit security + sample must not poison lower-privilege caller.
	const highWithNarrow = InstanceProperties.reflect("Part", makeCap(false), sample :: any)
	expect.eq(#highWithNarrow, 2, "higher-privilege caller with narrow security sees Name and RuntimeGuardedProp")

	callerHasPlugin = false
	currentSec = makeCap(false)
	const lowDefault = InstanceProperties.reflect("Part", nil, sample :: any)
	expect.eq(#lowDefault, 1, "lower-privilege caller is not poisoned by higher-privilege narrow-security entry")
	expect.eq(lowDefault[1].name, "Name")

	-- Subsequent identical call hits readableCache without re-probing.
	const probesBeforeHit = probeCount
	expect.eq(InstanceProperties.reflect("Part", nil, sample :: any), lowDefault)
	expect.eq(probeCount, probesBeforeHit, "same runtime privilege hits readableCache")
end)

test("instance properties · stale-target watch eviction disconnects signals on poll and queue promotion", function()
	const env = Helpers.sert.env.new({ signalBehavior = "Immediate" })
	const root = env.Instance.new("Folder")
	root.Parent = env.workspace

	const function makePart(name: string)
		const p = env.Instance.new("Part")
		p.Name = name
		p.Parent = root
		return p
	end
	const p1, p2, p3 = makePart("P1"), makePart("P2"), makePart("P3")
	const byId: { [string]: any } = { p1 = p1, p2 = p2, p3 = p3 }

	const adapter = InstanceProperties.adapter({
		instance = function(id: string)
			return byId[id]
		end,
		interval = 0.05,
		watchLimit = 1,
	})

	const events = { p1 = {}, p2 = {}, p3 = {} }
	const stop1 = adapter.watch("p1", function(name)
		table.insert(events.p1, name)
	end)
	const stop2 = adapter.watch("p2", function(name)
		table.insert(events.p2, name)
	end)
	const stop3 = adapter.watch("p3", function(name)
		table.insert(events.p3, name)
	end)

	-- Sanity check: Changed and AttributeChanged fire while watched.
	p1.Name = "P1Before"
	p1:SetAttribute("A", 1)
	p2.Name = "P2Before"
	p2:SetAttribute("B", 2)
	expect(table.find(events.p1, "Name") ~= nil and table.find(events.p1, ExplorerTypes.ATTRIBUTES) ~= nil)
	expect(table.find(events.p2, "Name") ~= nil and table.find(events.p2, ExplorerTypes.ATTRIBUTES) ~= nil)

	-- Remove both active polled p1 and queued p2 without calling stop1()/stop2().
	byId.p1 = nil
	byId.p2 = nil
	Helpers.advance(0.1)

	-- Both poll-evicted p1 and promotion-evicted p2 must have disconnected Changed and AttributeChanged.
	const p1AfterEvict = #events.p1
	const p2AfterEvict = #events.p2
	p1.Name = "P1Leaked"
	p1:SetAttribute("A", 99)
	p2.Name = "P2Leaked"
	p2:SetAttribute("B", 99)
	Helpers.advance(0.1)
	expect.eq(#events.p1, p1AfterEvict, "poll-evicted watch disconnects Changed and AttributeChanged")
	expect.eq(#events.p2, p2AfterEvict, "queue-promotion-evicted watch disconnects Changed and AttributeChanged")

	-- Healthy p3 was promoted cleanly past stale p2.
	p3:AddTag("PromotedP3")
	Helpers.advance(0.1)
	expect(table.find(events.p3, ExplorerTypes.TAGS) ~= nil, "p3 promoted past stale queued p2")

	stop1()
	stop2()
	stop3()
	adapter:Destroy()
	env:destroy()
end)

test("instance properties · watch degrades gracefully on locked or throwing mock Instance", function()
	const env = Helpers.sert.env.new({ signalBehavior = "Immediate" })
	const seam = Helpers.Testing.seam("InstanceProperties")
	const root = env.Instance.new("Folder")
	root.Parent = env.workspace

	const locked = setmetatable({}, {
		__index = function()
			error("The current thread cannot access locked instance")
		end,
	})
	const attrListeners: { () -> () } = {}
	const partial = setmetatable({
		AttributeChanged = {
			Connect = function(_self, fn: () -> ())
				table.insert(attrListeners, fn)
				return {
					Disconnect = function()
						const idx = table.find(attrListeners, fn)
						if idx ~= nil then
							table.remove(attrListeners, idx)
						end
					end,
				}
			end,
		},
	}, {
		__index = function()
			error("lacking capability")
		end,
	})
	const healthy = env.Instance.new("Part")
	healthy.Name = "Healthy"
	healthy.Parent = root
	const byId: { [string]: any } = { locked = locked, partial = partial, healthy = healthy }

	const adapter = InstanceProperties.adapter({
		instance = function(id: string)
			return byId[id]
		end,
		interval = 0.05,
		watchLimit = 1,
	})

	-- Fully locked mock does not throw and does not claim the single poll slot or waitQueue.
	const okLocked, stopLocked = pcall(adapter.watch, "locked", function() end)
	expect.eq(okLocked, true, "watch survives fully locked/throwing Instance")
	expect.eq(type(stopLocked), "function")
	expect.eq(pcall(stopLocked), true, "no-op unsubscribe is callable")

	const healthyEvents: { string? } = {}
	const stopHealthy = adapter.watch("healthy", function(name)
		table.insert(healthyEvents, name)
	end)
	const queueEntries = seam.waitQueueState(adapter)
	expect.eq(queueEntries, 0, "locked instance did not occupy poll slot or waitQueue")
	healthy:AddTag("LiveAfterLocked")
	Helpers.advance(0.1)
	expect.eq(healthyEvents, { ExplorerTypes.TAGS }, "healthy watcher receives the single poll slot")

	-- Partially accessible mock still connects working signals and disconnects on stop.
	const partialEvents: { string? } = {}
	const okPartial, stopPartial = pcall(adapter.watch, "partial", function(name)
		table.insert(partialEvents, name)
	end)
	expect.eq(okPartial, true, "watch survives partial IsA/Changed failure")
	expect.eq(#attrListeners, 1)
	attrListeners[1]()
	expect.eq(partialEvents, { ExplorerTypes.ATTRIBUTES })
	stopPartial()
	expect.eq(#attrListeners, 0, "stop disconnects partially connected signals")

	stopHealthy()
	adapter:Destroy()
	env:destroy()
end)

test(
	"instance properties · default writes enforce canEdit, locked, writable, and readOnly while custom handlers bypass",
	function()
		const env = Helpers.sert.env.new({ signalBehavior = "Immediate" })
		const Flux = Helpers.Flux
		const seam = Helpers.Testing.seam("InstanceProperties")
		const capBasic = Enum.SecurityCapability:GetEnumItems()[1]
		const mockSec = {
			Contains = function(_self, needed)
				return needed == capBasic
			end,
		}
		seam.setEnv({
			GetPropertiesOfClass = function(_self, className: string)
				if className ~= "Part" then
					return {}
				end
				return {
					{
						Name = "Name",
						Display = { Category = "Data" },
						Permits = { Read = capBasic, Write = capBasic },
						Type = { EngineType = "string", ScriptType = "string" },
					},
					{
						Name = "CastShadow",
						Display = { Category = "Appearance" },
						Permits = { Read = capBasic, Write = capBasic },
						Type = { EngineType = "bool", ScriptType = "boolean" },
					},
					{
						Name = "ClassName",
						Display = { Category = "Data" },
						Permits = { Read = capBasic, Write = nil },
						Type = { EngineType = "string", ScriptType = "string" },
					},
				}
			end,
		}, function()
			return mockSec
		end)

		const root = env.Instance.new("Folder")
		root.Parent = env.workspace
		const p1 = env.Instance.new("Part")
		p1.Name = "P1"
		p1:SetAttribute("Score", 10)
		p1:AddTag("Initial")
		p1.Parent = root
		const p2 = env.Instance.new("Part")
		p2.Name = "P2"
		p2:SetAttribute("Score", 20)
		p2:AddTag("Initial")
		p2.Parent = root
		const byId: { [string]: any } = { p1 = p1, p2 = p2 }

		const canEdit = Flux.signal(false)
		const adapter = InstanceProperties.adapter({
			instance = function(id: string)
				return byId[id]
			end,
			canEdit = canEdit,
			locked = function(instance: Instance): string?
				return if instance == p2 then "Locked by host" else nil
			end,
			writable = function(_instance: Instance, info): string?
				return if info.name == "CastShadow" then "CastShadow locked" else nil
			end,
		})

		-- canEdit == false blocks all 5 default write handlers and reads untracked.
		local computedRuns = 0
		const trackScope = Flux.scope(function()
			const derived = Flux.computed(function()
				computedRuns += 1
				return select(1, adapter.set({ "p1" }, "Name", "Blocked"))
			end)
			expect.eq(derived(), false)
			expect.eq(computedRuns, 1)
			canEdit:set(true)
			expect.eq(derived(), false, "canEdit read inside default set is untracked")
			expect.eq(computedRuns, 1)
		end)
		trackScope:Destroy()

		canEdit:set(false)
		expect.eq({ adapter.set({ "p1" }, "Name", "No") }, { false, "Editing is disabled" })
		expect.eq({ adapter.setAttribute({ "p1" }, "Score", 99) }, { false, "Editing is disabled" })
		expect.eq({ adapter.renameAttribute({ "p1" }, "Score", "Points") }, { false, "Editing is disabled" })
		expect.eq({ adapter.addTag({ "p1" }, "BlockedTag") }, { false, "Editing is disabled" })
		expect.eq({ adapter.removeTag({ "p1" }, "Initial") }, { false, "Editing is disabled" })
		expect.eq(p1.Name, "P1")
		expect.eq(p1:GetAttribute("Score"), 10)
		expect.eq(p1:GetTags(), { "Initial" })

		-- Once canEdit == true, locked checks remain atomic across multi-target batches.
		canEdit:set(true)
		expect.eq({ adapter.set({ "p1", "p2" }, "Name", "Batch") }, { false, "Locked by host" })
		expect.eq({ adapter.setAttribute({ "p1", "p2" }, "Score", 99) }, { false, "Locked by host" })
		expect.eq({ adapter.renameAttribute({ "p1", "p2" }, "Score", "Points") }, { false, "Locked by host" })
		expect.eq({ adapter.addTag({ "p1", "p2" }, "BatchTag") }, { false, "Locked by host" })
		expect.eq({ adapter.removeTag({ "p1", "p2" }, "Initial") }, { false, "Locked by host" })
		expect.eq(p1.Name, "P1", "atomic lock rejection leaves unlocked p1 unchanged")
		expect.eq(p1:GetAttribute("Score"), 10)
		expect.eq(p1:GetTags(), { "Initial" })

		-- writable rule and reflected readOnly block default set.
		expect.eq({ adapter.set({ "p1" }, "CastShadow", false) }, { false, "CastShadow locked" })
		expect.eq({ adapter.set({ "p1" }, "ClassName", "Folder") }, { false, "Property is read-only" })

		-- Unlocked writable edits succeed when canEdit == true.
		expect.eq({ adapter.set({ "p1" }, "Name", "P1Updated") }, { true })
		expect.eq(p1.Name, "P1Updated")
		expect.eq({ adapter.setAttribute({ "p1" }, "Score", 42) }, { true })
		expect.eq(p1:GetAttribute("Score"), 42)
		expect.eq({ adapter.renameAttribute({ "p1" }, "Score", "Points") }, { true })
		expect.eq(p1:GetAttribute("Points"), 42)
		expect.eq({ adapter.addTag({ "p1" }, "Added") }, { true })
		expect.eq({ adapter.removeTag({ "p1" }, "Initial") }, { true })
		expect.eq(p1:GetTags(), { "Added" })

		-- Headless fallback without ReflectionService still enforces options.writable.
		seam.setEnv(nil, nil)
		expect.eq({ adapter.set({ "p1" }, "CastShadow", false) }, { false, "CastShadow locked" })

		-- Custom write handlers bypass default canEdit, locked, and writable guards.
		const customCalls: { string } = {}
		const customAdapter = InstanceProperties.adapter({
			instance = function(id: string)
				return byId[id]
			end,
			canEdit = false,
			locked = function()
				return "Always locked"
			end,
			writable = function()
				return "Always blocked"
			end,
			set = function()
				table.insert(customCalls, "set")
				return true
			end,
			setAttribute = function()
				table.insert(customCalls, "setAttribute")
				return true
			end,
			renameAttribute = function()
				table.insert(customCalls, "renameAttribute")
				return true
			end,
			addTag = function()
				table.insert(customCalls, "addTag")
				return true
			end,
			removeTag = function()
				table.insert(customCalls, "removeTag")
				return true
			end,
		})
		expect.eq({ customAdapter.set({ "p2" }, "Name", "Custom") }, { true })
		expect.eq({ customAdapter.setAttribute({ "p2" }, "Score", 50) }, { true })
		expect.eq({ customAdapter.renameAttribute({ "p2" }, "Score", "CustomScore") }, { true })
		expect.eq({ customAdapter.addTag({ "p2" }, "CustomTag") }, { true })
		expect.eq({ customAdapter.removeTag({ "p2" }, "Initial") }, { true })
		expect.eq(customCalls, { "set", "setAttribute", "renameAttribute", "addTag", "removeTag" })

		customAdapter:Destroy()
		adapter:Destroy()
		env:destroy()
	end
)

test(
	"instance properties · batch set memoizes reflect by className and securityCacheKey caches by value equality",
	function()
		const env = Helpers.sert.env.new({ signalBehavior = "Immediate" })
		const seam = Helpers.Testing.seam("InstanceProperties")
		const capBasic = Enum.SecurityCapability:GetEnumItems()[1]
		local containsCalls = 0
		local securityCalls = 0
		const capMeta = {
			__eq = function(a: any, b: any): boolean
				return a.level == b.level
			end,
		}
		const function makeValueCap(level: number)
			return setmetatable({
				level = level,
				Contains = function(_self, needed)
					containsCalls += 1
					return needed == capBasic
				end,
			}, capMeta)
		end

		local getPropsCalls = 0
		seam.setEnv({
			GetPropertiesOfClass = function(_self, className: string)
				getPropsCalls += 1
				if className ~= "Part" then
					return {}
				end
				return {
					{
						Name = "Name",
						Display = { Category = "Data" },
						Permits = { Read = capBasic, Write = capBasic },
						Type = { EngineType = "string", ScriptType = "string" },
					},
				}
			end,
		}, function()
			securityCalls += 1
			return makeValueCap(1)
		end)

		-- Fresh value-equal capability userdata/tables hit securityCacheKey via == without re-scanning Contains.
		InstanceProperties.reflect("Part")
		const containsAfterFirst = containsCalls
		expect(containsAfterFirst > 0, "first reflect scans capabilities")
		InstanceProperties.reflect("Folder")
		expect.eq(containsCalls, containsAfterFirst, "fresh == capability skips Contains rescan on cache miss")
		expect.eq(getPropsCalls, 2)

		-- Batch set across 50 Parts calls reflect() / mockSecurity() only once for all 50 instances.
		const ids: { string } = {}
		const byId: { [string]: Instance } = {}
		for i = 1, 50 do
			const part = env.Instance.new("Part")
			part.Name = `Part{i}`
			const id = `p{i}`
			byId[id] = part
			table.insert(ids, id)
		end
		const adapter = InstanceProperties.adapter({
			instance = function(id: string)
				return byId[id]
			end,
		})
		const securityBeforeBatch = securityCalls
		const ok, err = adapter.set(ids, "Name", "Updated")
		expect.eq(ok, true, err)
		expect.eq(securityCalls - securityBeforeBatch, 1, "50-Part batch set invokes reflect/security once")
		expect.eq(byId.p1.Name, "Updated")
		expect.eq(byId.p50.Name, "Updated")

		adapter:Destroy()
		env:destroy()
	end
)

test(
	"instance properties · throwing locked/writable fail closed, RobloxLocked wrappers protect, and watch disconnects synchronous stop",
	function()
		const env = Helpers.sert.env.new({ signalBehavior = "Immediate" })
		const seam = Helpers.Testing.seam("InstanceProperties")
		const capBasic = Enum.SecurityCapability:GetEnumItems()[1]
		const mockSec = {
			Contains = function(_self, needed)
				return needed == capBasic
			end,
		}
		seam.setEnv({
			GetPropertiesOfClass = function(_self, className: string)
				if className ~= "Part" then
					return {}
				end
				return {
					{
						Name = "Name",
						Display = { Category = "Data" },
						Permits = { Read = capBasic, Write = capBasic },
						Type = { EngineType = "string", ScriptType = "string" },
					},
					{
						Name = "CastShadow",
						Display = { Category = "Appearance" },
						Permits = { Read = capBasic, Write = capBasic },
						Type = { EngineType = "bool", ScriptType = "boolean" },
					},
				}
			end,
		}, function()
			return mockSec
		end)

		const part = env.Instance.new("Part")
		part.Name = "SafeName"
		part:SetAttribute("Score", 5)
		part:AddTag("Keep")
		const lockedMock = setmetatable({}, {
			__type = "Instance",
			__index = function(_self, key: string)
				error(`The current thread cannot access 'Mock' (lacking capability) on {key}`)
			end,
		})
		local syncConnDisconnected = false
		const syncStopTarget = {
			ClassName = "Part",
			Name = "SyncStop",
			Parent = env.workspace,
			IsA = function()
				return false
			end,
			GetTags = function()
				return {}
			end,
			Changed = {
				Connect = function()
					return { Disconnect = function() end }
				end,
			},
			AttributeChanged = {
				Connect = function()
					return { Disconnect = function() end }
				end,
			},
			Destroying = {
				Once = function(_self, cb: () -> ())
					cb()
					return {
						Disconnect = function()
							syncConnDisconnected = true
						end,
					}
				end,
			},
		}
		const byId: { [string]: any } = {
			p1 = part,
			locked = lockedMock,
			syncStop = syncStopTarget,
		}

		-- Throwing locked guard fails closed across properties, set, attributes, and tags.
		const lockedThrows = InstanceProperties.adapter({
			instance = function(id: string)
				return byId[id]
			end,
			locked = function()
				error("locked callback boom")
			end,
		})
		const lockedProps = lockedThrows.properties("p1")
		expect.eq(#lockedProps, 2)
		expect.eq(lockedProps[1].readOnly, "Write guard failed")
		expect.eq(lockedProps[2].readOnly, "Write guard failed")
		expect.eq({ lockedThrows.set({ "p1" }, "Name", "Blocked") }, { false, "Write guard failed" })
		expect.eq({ lockedThrows.setAttribute({ "p1" }, "Score", 99) }, { false, "Write guard failed" })
		expect.eq({ lockedThrows.renameAttribute({ "p1" }, "Score", "Next") }, { false, "Write guard failed" })
		expect.eq({ lockedThrows.addTag({ "p1" }, "Blocked") }, { false, "Write guard failed" })
		expect.eq({ lockedThrows.removeTag({ "p1" }, "Keep") }, { false, "Write guard failed" })
		expect.eq(part.Name, "SafeName")
		expect.eq(part:GetAttribute("Score"), 5)
		expect.eq(part:GetTags(), { "Keep" })

		-- Throwing writable guard fails closed in properties and set (with and without ReflectionService).
		const writableThrows = InstanceProperties.adapter({
			instance = function(id: string)
				return byId[id]
			end,
			writable = function(_instance, info)
				if info.name == "CastShadow" then
					error("writable callback boom")
				end
				return nil
			end,
		})
		const writableProps = writableThrows.properties("p1")
		expect.eq(writableProps[1].name, "CastShadow")
		expect.eq(writableProps[1].readOnly, "Write guard failed")
		expect.eq(writableProps[2].name, "Name")
		expect.eq(writableProps[2].readOnly, nil)
		expect.eq({ writableThrows.set({ "p1" }, "CastShadow", false) }, { false, "Write guard failed" })
		seam.setEnv(nil, nil)
		expect.eq({ writableThrows.set({ "p1" }, "CastShadow", false) }, { false, "Write guard failed" })

		-- RobloxLocked-safe wrappers prevent __index crashes before pcall in attributes, renameAttribute, and describe.
		expect.eq(writableThrows.attributes("locked"), {})
		const okRename, renameErr = writableThrows.renameAttribute({ "locked" }, "From", "To")
		expect.eq(okRename, false)
		expect(type(renameErr) == "string", "renameAttribute returns error string on locked instance")
		expect.eq(writableThrows.describe(lockedMock :: any), "?")

		-- watch() disconnects Destroying connection if stop() fires synchronously during attachment.
		const stopSync = writableThrows.watch("syncStop", function() end)
		expect.eq(syncConnDisconnected, true, "synchronous stop() during Destroying attach disconnects connection")
		stopSync()

		lockedThrows:Destroy()
		writableThrows:Destroy()
		env:destroy()
	end
)

test(
	"instance properties · blocks lowercase parent and unreflected aliases when ReflectionService knows the class",
	function()
		const mockInst = {
			Name = "Brick",
			ClassName = "HardenedPart",
			Parent = "Root",
			Anchored = false,
			anchored = false,
		}
		const propsSeam = Helpers.Testing.seam("InstanceProperties")
		propsSeam.setEnv({
			GetPropertiesOfClass = function(_self, className: string)
				if className == "HardenedPart" then
					return {
						{
							Name = "Name",
							Type = { EngineType = "string" },
							Display = { Category = "Data" },
							Permits = { Read = true, Write = true },
						},
						{
							Name = "Anchored",
							Type = { EngineType = "bool" },
							Display = { Category = "Part" },
							Permits = { Read = true, Write = true },
						},
					}
				end
				return {}
			end,
		})
		const adapter = InstanceProperties.adapter({
			instance = function(id: string)
				return if id == "p1" then mockInst :: any else nil
			end,
		})
		expect.eq(table.isfrozen(adapter), true, "InstanceProperties adapter handle is frozen")

		const okParent, whyParent = adapter.set({ "p1" }, "parent", nil)
		expect.eq(okParent, false)
		expect.eq(whyParent, InstanceProperties.PARENT, "lowercase parent write is blocked by PARENT guard")

		const okAlias, whyAlias = adapter.set({ "p1" }, "anchored", true)
		expect.eq(okAlias, false, "unreflected lowercase alias is rejected when ReflectionService knows className")
		expect.eq(whyAlias, "Property is read-only")
		expect.eq(mockInst.anchored, false)

		const okReflected = adapter.set({ "p1" }, "Anchored", true)
		expect.eq(okReflected, true, "reflected writable property succeeds")
		expect.eq(mockInst.Anchored, true)

		adapter:Destroy()
		Helpers.Testing.reset()
	end
)
