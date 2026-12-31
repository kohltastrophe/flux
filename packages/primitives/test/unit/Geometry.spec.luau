--!nonstrict
local Helpers
if game ~= nil then
	Helpers =
		require(game:GetService("ReplicatedStorage"):WaitForChild("FluxPrimitives.unit"):WaitForChild("Helpers")) :: any
else
	Helpers = require("./Helpers")
end

const Flux = Helpers.Flux
const FluxPrimitives = Helpers.FluxPrimitives
const Compat = Helpers.Compat
const test = Helpers.test
const ctest = Helpers.ctest
const expect = Helpers.expect

const Geometry = FluxPrimitives.Geometry
const LayerHost = FluxPrimitives.LayerHost

test("geometry · viewport(target) resolves enclosing LayerCollector and falls back to Responsive.viewport", function()
	const prevVp = Flux.Responsive.viewport:peek()
	Flux.Responsive.viewport:set(Compat.Vector2.new(1280, 720))

	const simEnv = Helpers.sert.env.new({
		isClient = true,
		signalBehavior = "Immediate",
		datatypes = Compat,
	})
	const ok, err = pcall(function()
		const screen = simEnv.Instance.new("ScreenGui")
		screen.Parent = simEnv.LocalPlayer.PlayerGui
		const frame = simEnv.Instance.new("Frame")
		frame.Size = Compat.UDim2.fromOffset(100, 50)
		frame.Parent = screen

		const expectedScreen = screen.AbsoluteSize
		expect(expectedScreen.X > 0 and expectedScreen.Y > 0, "ScreenGui has positive AbsoluteSize")
		expect.eq(
			Geometry.viewportNow(frame :: any),
			expectedScreen,
			"viewportNow reads enclosing LayerCollector rather than child Frame size"
		)
		const vp = Geometry.viewport(frame :: any)
		expect.eq(vp:get(), expectedScreen, "viewport node resolves enclosing LayerCollector")

		frame.Parent = nil
		expect.eq(
			Geometry.viewportNow(frame :: any),
			Compat.Vector2.new(1280, 720),
			"detached viewportNow falls back to Responsive"
		)
		const detachedVp = Geometry.viewport(frame :: any)
		expect.eq(
			detachedVp:get(),
			Compat.Vector2.new(1280, 720),
			"detached viewport node falls back to Responsive.viewport"
		)

		detachedVp:Destroy()
		vp:Destroy()
		frame:Destroy()
		screen:Destroy()
	end)
	simEnv:shutdown()
	Flux.Responsive.viewport:set(prevVp)
	if not ok then
		error(err, 0)
	end
end)

ctest("geometry · measure reacts to runtime UIScale.Scale, ChildAdded/ChildRemoved, and AncestryChanged", function()
	const gui = Helpers.screen("FluxPrimitives.GeometryScaleSpec")
	const frame = Instance.new("Frame")
	frame.Size = UDim2.fromOffset(200, 100)
	frame.Parent = gui
	const scale = Instance.new("UIScale")
	scale.Scale = 2
	scale.Parent = frame
	Helpers.frames(1)

	const measured = Geometry.measure(frame)
	expect.near(measured:get().X, 200, 1, "initial measure divides scaled AbsoluteSize back to offset width")
	scale.Scale = 0.5
	Helpers.frames(1)
	expect.near(measured:get().X, 200, 1, "measure reacts to UIScale.Scale change without Geometry.sync()")

	scale.Parent = nil
	Helpers.frames(1)
	expect.near(measured:get().X, 200, 1, "measure reacts to UIScale ChildRemoved")

	measured:Destroy()
	scale:Destroy()
	gui:Destroy()
end)

test("geometry · console scale follows the safe viewport and never shrinks below one", function()
	const prevPlatform = Flux.Responsive.platform:peek()
	const prevViewport = Flux.Responsive.viewport:peek()
	const ok, err = pcall(function()
		Flux.Responsive.platform:set("console")
		for _, target in { 0.5, 1, 2, 1.35, 1.1, 1.7 } do
			Flux.Responsive.viewport:set(Compat.Vector2.new(1280 * target / 0.9, 720 * target / 0.9))
			expect.near(LayerHost.scale:get(), math.max(1, target), 0.00001, "scale follows the console safe area")
		end
	end)
	Flux.Responsive.platform:set(prevPlatform)
	Flux.Responsive.viewport:set(prevViewport)
	if not ok then
		error(err, 0)
	end
end)

ctest("geometry · committed native units refresh unchanged hosts and retire with their measures", function()
	const gui = Helpers.screen("FluxPrimitives.NativeUnitSpec")
	const root = Instance.new("Frame")
	root.Size = UDim2.fromOffset(480, 320)
	root.BackgroundTransparency = 1
	root.Parent = gui
	LayerHost.root:set(root)
	const first = LayerHost.get("base") :: Frame
	const second = LayerHost.get("toast") :: Frame
	const topbar = LayerHost.get("topbar") :: Frame
	const parentUnit = Instance.new("UIScale")
	parentUnit.Parent = root
	const child = Instance.new("Frame")
	child.Size = UDim2.fromOffset(120, 80)
	child.Parent = second
	const childUnit = Instance.new("UIScale")
	childUnit.Parent = child
	const reads = { 0, 0 }
	const firstScope, firstMeasure = Flux.scope(function()
		const measured = Geometry.measure(first)
		Flux.effect(function()
			measured:get()
			reads[1] += 1
		end)
		return measured
	end)
	const secondScope, measured = Flux.scope(function()
		const size = Geometry.measure(second)
		Flux.effect(function()
			size:get()
			reads[2] += 1
		end)
		return { second = size, topbar = Geometry.measure(topbar), custom = Geometry.measure(child) }
	end)
	const function closeTo(actual: Vector2, wanted: Vector2, message: string)
		expect((actual - wanted).Magnitude < 0.1, `{message} (actual {actual}, wanted {wanted})`)
	end
	const function physical(actual: Vector2, wanted: Vector2, units: number, exact: boolean, message: string)
		if exact then
			closeTo(actual, wanted, message)
		else
			const delta = actual - wanted
			expect(
				math.abs(delta.X) <= units + 0.1 and math.abs(delta.Y) <= units + 0.1,
				`{message} within one scaled offset pixel (actual {actual}, wanted {wanted}, unit {units})`
			)
		end
	end
	-- Camera events can replace Responsive.viewport while the engine commits layout.
	const prevPlatform = Flux.Responsive.platform:peek()
	Flux.Responsive.platform:set("console")
	const setHostScale = Helpers.Testing.seam("LayerHost").setScale
	setHostScale(1)
	Helpers.frames(2)
	Geometry.sync()
	Flux.flush()
	const firstPixels, secondPixels, childPixels = first.AbsoluteSize, second.AbsoluteSize, child.AbsoluteSize
	firstMeasure:get()
	measured.second:get()
	measured.topbar:get()
	measured.custom:get()
	for _, units in { { 2, 1, 1 }, { 1, 1, 1 }, { 1.35, 0.85, 1.2 }, { 1.1, 1.25, 0.5 } } do
		parentUnit.Scale, childUnit.Scale = units[2], units[3]
		root.Size = UDim2.fromOffset(480 / units[2], 320 / units[2])
		child.Size = UDim2.fromOffset(
			childPixels.X / (units[1] * units[2] * units[3]),
			childPixels.Y / (units[1] * units[2] * units[3])
		)
		setHostScale(units[1])
		Helpers.frames(2)
		Geometry.sync()
		Flux.flush()
		const exact = units[2] == 1 and units[3] == 1
		physical(first.AbsoluteSize, firstPixels, units[2], exact, "first host retains its physical extent")
		physical(second.AbsoluteSize, secondPixels, units[2], exact, "second host retains its physical extent")
		physical(
			child.AbsoluteSize,
			childPixels,
			Geometry.scaleOf(child),
			exact,
			"the custom child retains its physical extent"
		)
		closeTo(
			firstMeasure:get(),
			first.AbsoluteSize / Geometry.scaleOf(first),
			"first local units follow its committed scale"
		)
		closeTo(
			measured.second:get(),
			second.AbsoluteSize / Geometry.scaleOf(second),
			"second host local units follow the same owned transaction"
		)
		closeTo(
			measured.custom:get(),
			child.AbsoluteSize / Geometry.scaleOf(child),
			"custom child includes its independent ancestor and own scale"
		)
		closeTo(
			measured.topbar:get(),
			topbar.AbsoluteSize / units[2],
			"topbar uses the actual parent unit without an invented host scale"
		)
	end
	firstMeasure:Destroy()
	const retiredReads, liveReads = reads[1], reads[2]
	setHostScale(1.7)
	Helpers.frames(2)
	Geometry.sync()
	Flux.flush()
	expect.eq(firstMeasure:get(), nil, "retired measurement is disposed")
	expect.eq(reads[1], retiredReads, "retired observer never executes again")
	expect(reads[2] > liveReads, "the other owned measurement remains live")
	for _ = 1, 2 do
		local calls = 0
		const probeScope, probe = Flux.scope(function()
			const size = Geometry.measure(first)
			Flux.effect(function()
				size:get()
				calls += 1
			end)
			return size
		end)
		probeScope:Destroy()
		const retiredCalls = calls
		Geometry.sync()
		Flux.flush()
		expect.eq(probe:get(), nil)
		expect.eq(calls, retiredCalls, "repeated measurement teardown retains no observer")
	end
	setHostScale(nil)
	Flux.Responsive.platform:set(prevPlatform)
	firstScope:Destroy()
	secondScope:Destroy()
	gui:Destroy()
end)

test("geometry · measure hooks Handles.onDestroying and cleans up on object Destroy or measured:Destroy()", function()
	const function makeFakeGui()
		const propSigs: { [string]: any } = {}
		return setmetatable({
			AbsoluteSize = Compat.Vector2.new(120, 60),
			Destroying = Helpers.fakeSignal(),
			AncestryChanged = Helpers.fakeSignal(),
			IsA = function(_, cls: string)
				return cls == "Frame" or cls == "GuiObject"
			end,
			GetPropertyChangedSignal = function(_, prop: string)
				if propSigs[prop] == nil then
					propSigs[prop] = Helpers.fakeSignal()
				end
				return propSigs[prop]
			end,
		}, { __type = "Instance" })
	end

	const live = makeFakeGui()
	const orphaned = makeFakeGui()
	const propOnly = makeFakeGui()

	-- Verify Geometry.measure registers its own Handles.onDestroying watcher in addition to Flux.property.
	const baseline = Flux.property(propOnly :: any, "AbsoluteSize")
	expect.eq(propOnly.Destroying:listeners(), 1)
	baseline:Destroy()
	expect.eq(propOnly.Destroying:listeners(), 0)

	-- Handles.onDestroying multiplexes Geometry.measure and Flux.property onto one Destroying listener.
	const measuredLive = Geometry.measure(live :: any)
	expect.eq(measuredLive:get(), Compat.Vector2.new(120, 60))
	expect.eq(
		live.Destroying:listeners(),
		1,
		"Geometry.measure multiplexes onto a single Handles.onDestroying listener"
	)
	measuredLive:Destroy()
	expect.eq(live.Destroying:listeners(), 0, "measured:Destroy() disconnects Destroying watchers")

	-- Firing object.Destroying cleans up watchers even if measured:Destroy() was not called yet.
	const measuredOrphan = Geometry.measure(orphaned :: any)
	expect.eq(orphaned.Destroying:listeners(), 1)
	orphaned.Destroying:Fire()
	expect.eq(orphaned.Destroying:listeners(), 0, "object.Destroying clears watchers without measured:Destroy()")
	measuredOrphan:Destroy()
end)

ctest("geometry · destroying measured object cleans up ancestor UIScale and AncestryChanged watchers", function()
	const gui = Helpers.screen("FluxPrimitives.GeometryDestroySpec")
	const parent = Instance.new("Frame")
	parent.Size = UDim2.fromOffset(300, 200)
	parent.Parent = gui
	const scale = Instance.new("UIScale")
	scale.Scale = 2
	scale.Parent = parent
	const child = Instance.new("Frame")
	child.Size = UDim2.fromOffset(100, 50)
	child.Parent = parent
	Helpers.frames(1)

	local runs = 0
	const measured = Geometry.measure(child)
	const watchScope = Flux.scope(function()
		Flux.effect(function()
			measured:get()
			runs += 1
		end)
	end)
	Flux.flush()
	expect.eq(runs, 1)

	-- Destroy child WITHOUT calling measured:Destroy(); ancestor UIScale mutations must not re-fire measured.
	child:Destroy()
	Helpers.frames(1)
	const runsAfterDestroy = runs
	scale.Scale = 0.5
	const extraScale = Instance.new("UIScale")
	extraScale.Scale = 1.5
	extraScale.Parent = parent
	Helpers.frames(1)
	Flux.flush()
	expect.eq(runs, runsAfterDestroy, "ancestor UIScale changes do not re-trigger after object:Destroy()")

	watchScope:Destroy()
	measured:Destroy()
	gui:Destroy()
end)

test("geometry · viewport(target) reacts to AncestryChanged and disposes prior measure nodes on swap", function()
	const prevVp = Flux.Responsive.viewport:peek()
	Flux.Responsive.viewport:set(Compat.Vector2.new(1280, 720))

	const function makeCollector(size: Vector2): any
		local curSize = size
		const sizeSig = Helpers.fakeSignal()
		const col: any = {
			Destroying = Helpers.fakeSignal(),
			IsA = function(_, cls: string)
				return cls == "LayerCollector" or cls == "ScreenGui"
			end,
			GetPropertyChangedSignal = function(_, prop: string)
				return if prop == "AbsoluteSize" then sizeSig else Helpers.fakeSignal()
			end,
			_sizeSig = sizeSig,
			_setSize = function(nextSize: Vector2)
				curSize = nextSize
				sizeSig:Fire()
			end,
		}
		return setmetatable(col, {
			__type = "Instance",
			__index = function(_self: any, key: string)
				if key == "AbsoluteSize" then
					return curSize
				end
				return nil
			end,
		})
	end

	const colA = makeCollector(Compat.Vector2.new(800, 600))
	const colB = makeCollector(Compat.Vector2.new(1024, 512))
	local currentCollector: any = nil
	const ancestrySig = Helpers.fakeSignal()
	const destroyingSig = Helpers.fakeSignal()
	const target: any = {
		AncestryChanged = ancestrySig,
		Destroying = destroyingSig,
		IsA = function(_, cls: string)
			return cls == "Frame" or cls == "GuiObject"
		end,
		FindFirstAncestorWhichIsA = function(_, cls: string)
			return if cls == "LayerCollector" then currentCollector else nil
		end,
	}

	const vp = Geometry.viewport(target)
	const seen: { Vector2 } = {}
	const scope = Flux.scope(function()
		Flux.effect(function()
			table.insert(seen, vp:get())
		end)
	end)
	Flux.flush()
	expect.eq(vp:get(), Compat.Vector2.new(1280, 720), "detached target falls back to Responsive.viewport")
	expect.eq(colA._sizeSig:listeners(), 0)

	-- Attach under colA: swaps reactively to Geometry.measure(colA).
	currentCollector = colA
	ancestrySig:Fire(target, colA)
	Flux.flush()
	expect.eq(vp:get(), Compat.Vector2.new(800, 600), "attaching to LayerCollector swaps viewport reactively")
	expect.eq(colA._sizeSig:listeners(), 1, "measure subscribes to colA AbsoluteSize")

	colA._setSize(Compat.Vector2.new(840, 620))
	Flux.flush()
	expect.eq(vp:get(), Compat.Vector2.new(840, 620), "tracks live resize on active LayerCollector")

	-- Reparent to colB: swaps to colB and disposes colA measure node.
	currentCollector = colB
	ancestrySig:Fire(target, colB)
	Flux.flush()
	expect.eq(vp:get(), Compat.Vector2.new(1024, 512), "reparenting swaps to new LayerCollector")
	expect.eq(colA._sizeSig:listeners(), 0, "prior LayerCollector measure node is disposed on swap")
	expect.eq(colB._sizeSig:listeners(), 1, "new LayerCollector measure node is active")

	-- Detach back to nil: disposes colB measure node and returns to Responsive.viewport.
	currentCollector = nil
	ancestrySig:Fire(target, nil)
	Flux.flush()
	expect.eq(vp:get(), Compat.Vector2.new(1280, 720), "detaching falls back to Responsive.viewport")
	expect.eq(colB._sizeSig:listeners(), 0, "prior LayerCollector measure node is disposed on detach")

	Flux.Responsive.viewport:set(Compat.Vector2.new(1600, 900))
	Flux.flush()
	expect.eq(vp:get(), Compat.Vector2.new(1600, 900), "follows Responsive.viewport after detach")

	scope:Destroy()
	vp:Destroy()
	expect.eq(ancestrySig:listeners(), 0, "Destroy disconnects AncestryChanged")
	expect.eq(destroyingSig:listeners(), 0, "Destroy disconnects Destroying watcher")
	Flux.Responsive.viewport:set(prevVp)
end)

test("geometry · onSync refcounts duplicate callback registrations", function()
	local calls = 0
	const function cb()
		calls += 1
	end
	const stop1 = Geometry.onSync(cb)
	const stop2 = Geometry.onSync(cb)

	Geometry.sync()
	expect.eq(calls, 1, "callback runs once per sync while refcounted")

	stop1()
	stop1() -- idempotent extra call must not remove second registration
	Geometry.sync()
	expect.eq(calls, 2, "second registration stays active after first unregister")

	stop2()
	Geometry.sync()
	expect.eq(calls, 2, "callback stops firing once final registration unregisters")
end)

test("geometry · sync updates Geometry.track and Geometry.measure nodes and keeps track read-only", function()
	local curSize = Compat.Vector2.new(120, 60)
	const sizeSig = Helpers.fakeSignal()
	const destroyingSig = Helpers.fakeSignal()
	const fake = setmetatable({
		Destroying = destroyingSig,
		AncestryChanged = Helpers.fakeSignal(),
		IsA = function(_, cls: string)
			return cls == "Frame" or cls == "GuiObject"
		end,
		GetPropertyChangedSignal = function(_, prop: string)
			return if prop == "AbsoluteSize" then sizeSig else Helpers.fakeSignal()
		end,
	}, {
		__type = "Instance",
		__index = function(_self: any, key: string)
			if key == "AbsoluteSize" then
				return curSize
			end
			return nil
		end,
	})

	-- Confirm Flux.property itself is read-only (why Geometry.sync cannot write to Flux.property directly).
	const rawProp = Flux.property(fake :: any, "AbsoluteSize")
	const okRawWrite = pcall((rawProp :: any).set, rawProp, Compat.Vector2.new(1, 1))
	expect.eq(okRawWrite, false, "Flux.property node rejects :set()")
	rawProp:Destroy()

	const tracked = Geometry.track(fake :: any, "AbsoluteSize")
	const measured = Geometry.measure(fake :: any)
	expect.eq(tracked:get(), Compat.Vector2.new(120, 60))
	expect.eq(measured:get(), Compat.Vector2.new(120, 60))

	-- Exposed Geometry.track node remains read-only to callers.
	const okTrackWrite = pcall((tracked :: any).set, tracked, Compat.Vector2.new(999, 999))
	expect.eq(okTrackWrite, false, "Geometry.track exposes a read-only node")

	const seenTrack: { Vector2 } = {}
	const seenMeasure: { Vector2 } = {}
	const watchScope = Flux.scope(function()
		Flux.effect(function()
			table.insert(seenTrack, tracked:get())
		end)
		Flux.effect(function()
			table.insert(seenMeasure, measured:get())
		end)
	end)
	Flux.flush()
	expect.eq(#seenTrack, 1)
	expect.eq(#seenMeasure, 1)

	-- Mutate AbsoluteSize silently (no GetPropertyChangedSignal) and verify Geometry.sync() updates both nodes.
	curSize = Compat.Vector2.new(240, 140)
	Geometry.sync()
	Flux.flush()
	expect.eq(tracked:get(), Compat.Vector2.new(240, 140), "Geometry.sync updates Geometry.track")
	expect.eq(measured:get(), Compat.Vector2.new(240, 140), "Geometry.sync updates Geometry.measure")
	expect.eq(#seenTrack, 2, "Geometry.sync triggers Geometry.track observers")
	expect.eq(#seenMeasure, 2, "Geometry.sync triggers Geometry.measure observers")

	-- GetPropertyChangedSignal continues to push updates without Geometry.sync().
	curSize = Compat.Vector2.new(300, 180)
	sizeSig:Fire()
	Flux.flush()
	expect.eq(tracked:get(), Compat.Vector2.new(300, 180), "GetPropertyChangedSignal updates Geometry.track")
	expect.eq(measured:get(), Compat.Vector2.new(300, 180), "GetPropertyChangedSignal updates Geometry.measure")

	-- Scope disposal cleans up Geometry.track listeners and removes from Geometry.sync().
	const scopedTrackScope, scopedTrack = Flux.scope(function()
		return Geometry.track(fake :: any, "AbsoluteSize")
	end)
	expect.eq(sizeSig:listeners(), 3)
	scopedTrackScope:Destroy()
	expect.eq(sizeSig:listeners(), 2, "scope disposal disconnects Geometry.track GetPropertyChangedSignal")
	expect.eq(scopedTrack:peek(), nil)

	-- Firing object.Destroying detaches listeners and stops Geometry.sync() updates while preserving last value.
	destroyingSig:Fire()
	expect.eq(sizeSig:listeners(), 0, "Destroying disconnects tracked property listeners")
	expect.eq(destroyingSig:listeners(), 0, "Destroying clears Destroying listeners")
	curSize = Compat.Vector2.new(500, 500)
	Geometry.sync()
	Flux.flush()
	expect.eq(tracked:get(), Compat.Vector2.new(300, 180), "Geometry.sync ignores destroyed instances")

	watchScope:Destroy()
	tracked:Destroy()
	measured:Destroy()
end)

ctest("geometry · sync refreshes tracked and measured real Instances on Roblox", function()
	const gui = Helpers.screen("FluxPrimitives.GeometrySyncSpec")
	const frame = Instance.new("Frame")
	frame.Size = UDim2.fromOffset(100, 50)
	frame.Parent = gui
	Helpers.frames(1)

	const tracked = Geometry.track(frame, "AbsoluteSize")
	const measured = Geometry.measure(frame)
	expect.near(tracked:get().X, 100, 1)
	expect.near(measured:get().X, 100, 1)

	frame.Size = UDim2.fromOffset(220, 90)
	Helpers.frames(1)
	Geometry.sync()
	Flux.flush()
	expect.near(tracked:get().X, 220, 1, "Geometry.track reflects updated real Instance size after Geometry.sync")
	expect.near(measured:get().X, 220, 1, "Geometry.measure reflects updated real Instance size after Geometry.sync")

	tracked:Destroy()
	measured:Destroy()
	gui:Destroy()
end)

test("geometry · scaleOf and viewportNow include UIScale on LayerCollector and multiply sibling UIScales", function()
	const simEnv = Helpers.sert.env.new({
		isClient = true,
		signalBehavior = "Immediate",
		datatypes = Compat,
	})
	const ok, err = pcall(function()
		const screen = simEnv.Instance.new("ScreenGui")
		screen.Parent = simEnv.LocalPlayer.PlayerGui
		const rootScale = simEnv.Instance.new("UIScale")
		rootScale.Scale = 2
		rootScale.Parent = screen

		const container = simEnv.Instance.new("Frame")
		container.Parent = screen
		const s1 = simEnv.Instance.new("UIScale")
		s1.Scale = 1.5
		s1.Parent = container
		const s2 = simEnv.Instance.new("UIScale")
		s2.Scale = 0.5
		s2.Parent = container

		const leaf = simEnv.Instance.new("Frame")
		leaf.Parent = container

		-- Product: 2 (on ScreenGui) * 1.5 * 0.5 (siblings on container) = 1.5
		expect.near(Geometry.scaleOf(leaf :: any), 1.5, 1e-6, "scaleOf includes ScreenGui UIScale and sibling UIScales")
		expect.near(Geometry.scaleOf(screen :: any), 2, 1e-6, "scaleOf on LayerCollector reads direct UIScale children")

		const rawScreen = screen.AbsoluteSize
		const unscaledVp = Geometry.viewportNow(leaf :: any)
		expect.near(
			unscaledVp.X,
			rawScreen.X / 2,
			0.01,
			"viewportNow divides LayerCollector AbsoluteSize by its UIScale"
		)
		expect.near(unscaledVp.Y, rawScreen.Y / 2, 0.01)

		screen:Destroy()
	end)
	simEnv:shutdown()
	if not ok then
		error(err, 0)
	end
end)
