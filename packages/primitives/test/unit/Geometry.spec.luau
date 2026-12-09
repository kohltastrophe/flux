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
	const prevPlatform = Flux.Responsive.platform:peek()
	const prevViewport = Flux.Responsive.viewport:peek()
	const function setHostScale(targetScale: number)
		Flux.Responsive.platform:set("console")
		Flux.Responsive.viewport:set(Vector2.new(1280 * targetScale / 0.9, 720 * targetScale / 0.9))
	end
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
	Flux.Responsive.platform:set(prevPlatform)
	Flux.Responsive.viewport:set(prevViewport)
	firstScope:Destroy()
	secondScope:Destroy()
	gui:Destroy()
end)
