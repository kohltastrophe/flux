--!nonstrict
const env = if game ~= nil
	then require(game:GetService("ReplicatedStorage"):WaitForChild("Flux.lib"):WaitForChild("env")) :: any
	else require("../lib/env") :: any
const Flux, sert, IS_ROBLOX = env.Flux, env.sert, env.IS_ROBLOX

const test = sert.test
const expect = sert
const Responsive = Flux.Responsive
const Vector2 = env.Vector2

-- Derivation math is tested through the factories with a private viewport source,
-- the same seam container queries use: a Vector2 node stands in for a surface.
test("responsive · scaleOf fits the tighter axis by default, honors mode and clamps", function()
	const bogus = env.fresh("wat")
	const cases = {
		{ Vector2.new(1920, 1080), {}, 1 },
		{ Vector2.new(960, 540), {}, 0.5 },
		{ Vector2.new(800, 600), {}, 800 / 1920 }, -- the tighter (width) axis
		{ Vector2.new(3840, 2160), {}, 2 }, -- above the reference, unclamped
		{ Vector2.new(960, 1080), { mode = "width" }, 0.5 },
		{ Vector2.new(1920, 540), { mode = "height" }, 0.5 },
		{ Vector2.new(800, 1080), { mode = "max" }, 1 }, -- the looser axis
		{ Vector2.new(384, 216), { min = 0.5 }, 0.5 },
		{ Vector2.new(3840, 2160), { max = 1.5 }, 1.5 },
		{ Vector2.new(960, 540), { mode = bogus }, 0.5 },
		{ Vector2.new(960, 540), { mode = bogus }, 0.5 },
	}
	const warned = env.warnings(function()
		for _, case in cases do
			const options = table.clone(case[2]) :: any
			options.viewport = Flux(case[1])
			const s = Responsive.scaleOf(options)
			sert.near(s:get(), case[3], nil, `{case[1].X}x{case[1].Y} with {next(case[2])}: got {s:get()}`)
			s:Destroy()
		end
	end)
	expect.eq(#warned, 1, "unknown scale mode warns once per mode")
	expect.eq(warned[1], `[Flux] unknown scale mode "{bogus}"; falling back to "min"`, "the unknown mode warns")
end)

test("responsive · breakpointOf thresholds", function()
	const vp = Flux(Vector2.new(599, 1080))
	const b = Responsive.breakpointOf({ viewport = vp })
	expect(b:get() == "phone", "< 600 → phone")
	vp:set(Vector2.new(600, 1080))
	expect(b:get() == "tablet", "600 boundary → tablet")
	vp:set(Vector2.new(1023, 1080))
	expect(b:get() == "tablet", "< 1024 → tablet")
	vp:set(Vector2.new(1024, 1080))
	expect(b:get() == "desktop", "1024 boundary → desktop")
	b:Destroy()

	const custom = Responsive.breakpointOf({
		viewport = Flux(Vector2.new(700, 0)),
		breakpoints = { phone = 800, tablet = 1600 },
	})
	expect(custom:get() == "phone", "custom thresholds")
	custom:Destroy()
end)

test("responsive · scale & breakpoint nodes start at the reference and react to viewport writes", function()
	sert.near(Flux.Responsive.scale:get(), 1, nil, "default scale at reference is 1.0")
	expect(Responsive.breakpoint:get() == "desktop", "default breakpoint is desktop")
	-- The viewport node is the write seam.
	Flux.Responsive.viewport:set(Vector2.new(800, 600))
	sert.near(Flux.Responsive.scale:get(), 800 / 1920, nil, "scale recomputes from viewport (pull-based)")
	expect(Responsive.breakpoint:get() == "tablet", "800 wide → tablet")
	Flux.Responsive.viewport:set(Vector2.new(500, 900))
	expect(Responsive.breakpoint:get() == "phone", "500 wide → phone")
end)

test("responsive · client signals only accept explicit writes", function()
	const viewport = Responsive.viewport
	const before = viewport()
	expect(not pcall(function()
		viewport(Vector2.new(2, 3))
	end), "calling a client signal with a value must fail")
	expect(not pcall(function()
		viewport(nil, true)
	end), "a forced call is not a read")
	expect(viewport() == before, "rejected writes leave the viewport alone")
	if env.engine then
		const size = Vector2.new(831, 567)
		env.engine:setViewport(size)
		expect(viewport() == size, "calling an unobserved viewport refreshes the current camera size")
	end
end)

test("responsive · scaleOf / breakpointOf escape hatches use merged config", function()
	Flux.Responsive.viewport:set(Vector2.new(1280, 720))
	const s = Responsive.scaleOf({ mode = "width" })
	sert.near(s:get(), 1280 / 1920, nil, "scaleOf overrides mode")
	const b = Responsive.breakpointOf({ breakpoints = { phone = 400, tablet = 800 } })
	expect(b:get() == "desktop", "breakpointOf overrides thresholds (1280 ≥ 800)")
	s:Destroy()
	b:Destroy()
end)

test("responsive · scaleOf/breakpointOf take a reference and a function viewport source", function()
	-- e.g. a plugin dock: Flux(dock, "AbsoluteSize"); here a plain node stands in for the surface size.
	const container = Flux(Vector2.new(400, 300))
	const s = Responsive.scaleOf({ viewport = container, reference = Vector2.new(800, 600) })
	const fn = Responsive.breakpointOf({
		viewport = function()
			return Vector2.new(container().X / 2, 0)
		end,
	})
	sert.near(s:get(), 0.5, nil, "scale derives against the given reference")
	expect(fn:get() == "phone", "a function source works too")
	container:set(Vector2.new(1600, 1200))
	sert.near(s:get(), 2, nil, "and both track the source")
	expect(fn:get() == "tablet", "and both track the source (function)")
	s:Destroy()
	fn:Destroy()
end)

test("responsive · platform and display size resolve to known classes", function()
	const platform = Responsive.platform:get()
	expect(
		platform == "pc" or platform == "mobile" or platform == "console" or platform == "vr",
		"platform is a known device class"
	)
	const display = Responsive.displaySize:get()
	expect(display == "Small" or display == "Medium" or display == "Large", "displaySize is a known size")
	if not IS_ROBLOX then
		expect(platform == "pc", "headless defaults to pc")
		expect(display == "Medium", "headless displays are Medium")
	end
end)

test("responsive · input and accessibility nodes hold known values", function()
	const mode = Responsive.input:get()
	expect(mode == "keyboard" or mode == "touch" or mode == "gamepad", "input is a known mode")
	const size = Responsive.textSize:get()
	expect(size == "Medium" or size == "Large" or size == "Larger" or size == "Largest", "textSize is a known size")
	expect(type(Responsive.reducedMotion:get()) == "boolean", "reducedMotion is a boolean")
	const transparency = Responsive.preferredTransparency:get()
	expect(
		type(transparency) == "number" and transparency >= 0 and transparency <= 1,
		"preferredTransparency is within [0, 1]"
	)
	if not IS_ROBLOX then
		expect(mode == "keyboard", "headless input matches the pc platform")
		expect(
			size == "Medium" and Responsive.reducedMotion:get() == false and transparency == 1,
			"headless preferences are the engine defaults"
		)
	end
end)

test("responsive · input modes map every gamepad slot, and sensors leave the mode alone", function()
	const inputFor = (if IS_ROBLOX
		then require((game :: any).ReplicatedStorage.Flux.Responsive) :: any
		else require("../../src/Responsive") :: any)._internal.inputFor
	expect(
		inputFor("Gamepad1") == "gamepad"
			and inputFor("Gamepad8") == "gamepad"
			and inputFor("MicroGamepad") == "gamepad",
		"every gamepad slot including MicroGamepad"
	)
	expect(inputFor("Accelerometer") == nil and inputFor("Focus") == nil, "sensors and focus leave the mode alone")
end)

-- Headless only: the sert.env engine's services are writable, so a spec can play the player changing a setting.
const engineTest = if env.engine ~= nil then test else sert.test.skip
engineTest("responsive · the live nodes follow the engine's services", function()
	const services = env.Compat.services
	const Enum = env.Enum
	const GuiService, UserInputService = services.GuiService, services.UserInputService
	const obsScope = Flux.scope(function()
		Flux.effect(function()
			Responsive.viewport()
			Responsive.textSize()
			Responsive.reducedMotion()
			Responsive.preferredTransparency()
			Responsive.input()
			Responsive.platform()
		end)
	end)
	Flux.flush()

	GuiService.PreferredTextSize = Enum.PreferredTextSize.Larger
	GuiService.ReducedMotionEnabled = true
	GuiService.PreferredTransparency = 0.5
	UserInputService.PreferredInput = Enum.PreferredInput.Gamepad
	UserInputService.KeyboardEnabled = false
	env.settle()
	const seen = {
		Responsive.textSize:get(),
		Responsive.reducedMotion:get(),
		Responsive.preferredTransparency:get(),
		Responsive.input:get(),
		Responsive.platform:get(),
	}
	GuiService.PreferredTextSize = Enum.PreferredTextSize.Medium
	GuiService.ReducedMotionEnabled = false
	GuiService.PreferredTransparency = 1
	UserInputService.PreferredInput = Enum.PreferredInput.KeyboardAndMouse
	UserInputService.KeyboardEnabled = true
	env.settle()
	expect.eq(seen[1], "Larger", "textSize follows PreferredTextSize")
	expect.eq(seen[2], true, "reducedMotion follows ReducedMotionEnabled")
	expect.eq(seen[3], 0.5, "preferredTransparency follows PreferredTransparency")
	expect.eq(seen[4], "gamepad", "input follows PreferredInput")
	expect.eq(seen[5], "mobile", "platform re-derives without a keyboard")
	expect.eq(Responsive.platform:get(), "pc", "and back")

	const oldCam = env.workspace.CurrentCamera
	const altCam = env.Instance.new("Camera")
	rawset(altCam._props, "ViewportSize", Vector2.new(1280, 720))
	env.workspace.CurrentCamera = altCam
	env.settle()
	expect.eq(Responsive.viewport:get(), Vector2.new(1280, 720), "CurrentCamera swap updates viewport immediately")
	rawset(oldCam._props, "ViewportSize", Vector2.new(640, 480))
	oldCam:GetPropertyChangedSignal("ViewportSize"):Fire()
	env.settle()
	expect.eq(Responsive.viewport:get(), Vector2.new(1280, 720), "previous camera signal was disconnected")
	env.workspace.CurrentCamera = nil :: any
	env.settle()
	rawset(altCam._props, "ViewportSize", Vector2.new(800, 600))
	altCam:GetPropertyChangedSignal("ViewportSize"):Fire()
	env.settle()
	expect.eq(Responsive.viewport:get(), Vector2.new(1280, 720), "nil CurrentCamera disconnects active camera")
	rawset(oldCam._props, "ViewportSize", Vector2.new(1920, 1080))
	env.workspace.CurrentCamera = oldCam
	env.settle()
	obsScope:Destroy()
	altCam:Destroy()
end)

sert.roblox.Layout.matrix(
	"responsive · adaptive layout across Phone, Tablet, Desktop, and Console viewports",
	function(container, preset)
		const viewport = preset.size
		const UDim2 = env.UDim2
		const Enum = env.Enum
		const hostParent, cleanHost = env.mountUi(container, viewport)
		Responsive.viewport:set(viewport)
		Flux.flush()

		local root: Frame
		const scope = Flux.scope(function()
			const cols = Flux.computed(function()
				const bp = Responsive.breakpoint()
				return if bp == "phone" then 1 elseif bp == "tablet" then 2 else 3
			end)
			const pad = Flux.computed(function()
				return if Responsive.breakpoint() == "phone" then 8 else 16
			end)
			const cellW = Flux.computed(function()
				const bp = Responsive.breakpoint()
				const avail = math.min(viewport.X - 24, 960) - (if bp == "phone" then 16 else 32)
				const n = cols()
				return math.floor((avail - (n - 1) * 8) / n)
			end)
			const cellSize = Flux.computed(function()
				return Vector2.new(math.max(80, cellW()), 44)
			end)

			root = Flux.new("Frame")({
				Name = "ResponsiveShell",
				Parent = hostParent,
				Position = UDim2.fromOffset(12, 12),
				Size = UDim2.fromOffset(math.min(viewport.X - 24, 960), math.min(viewport.Y - 24, 540)),
				Flux.padding(pad),
				Flux.list({ direction = "y", gap = 10 }),
				Flux.new("Frame")({
					Name = "TopBar",
					LayoutOrder = 1,
					Size = UDim2.new(1, 0, 0, 36),
					Flux.list({ direction = "x", gap = 8, align = "center" }),
					Flux.new("TextLabel")({
						Name = "ModeBadge",
						LayoutOrder = 1,
						Size = UDim2.fromOffset(120, 28),
						Text = function()
							return `BP:{Responsive.breakpoint()}`
						end,
						TextSize = 14,
						TextScaled = true,
					}),
					Flux.switch(Responsive.breakpoint)({
						phone = function()
							return Flux.new("TextLabel")({
								Name = "NavCompact",
								LayoutOrder = 2,
								Size = UDim2.fromOffset(96, 28),
								Text = "Menu",
								TextSize = 14,
								TextScaled = true,
							})
						end,
						tablet = function()
							return Flux.new("TextLabel")({
								Name = "NavMedium",
								LayoutOrder = 2,
								Size = UDim2.fromOffset(160, 28),
								Text = "Home · Shop",
								TextSize = 14,
								TextScaled = true,
							})
						end,
						desktop = function()
							return Flux.new("TextLabel")({
								Name = "NavFull",
								LayoutOrder = 2,
								Size = UDim2.fromOffset(220, 28),
								Text = "Home · Shop · Guild · Ranks",
								TextSize = 14,
								TextScaled = true,
							})
						end,
					}),
				}),
				Flux.new("ScrollingFrame")({
					Name = "CardGrid",
					LayoutOrder = 2,
					Size = UDim2.new(1, 0, 0, 180),
					CanvasSize = UDim2.fromScale(0, 0),
					AutomaticCanvasSize = Enum.AutomaticSize.Y,
					ScrollingDirection = Enum.ScrollingDirection.Y,
					ClipsDescendants = true,
					Flux.grid({ cell = cellSize, gap = 8, fill = "x" }),
					Flux.new("Frame")({
						Name = "Card1",
						LayoutOrder = 1,
						Flux.new("TextLabel")({
							Size = UDim2.fromScale(1, 1),
							Text = "Slot 1",
							TextSize = 12,
							TextScaled = true,
						}),
					}),
					Flux.new("Frame")({
						Name = "Card2",
						LayoutOrder = 2,
						Flux.new("TextLabel")({
							Size = UDim2.fromScale(1, 1),
							Text = "Slot 2",
							TextSize = 12,
							TextScaled = true,
						}),
					}),
					Flux.new("Frame")({
						Name = "Card3",
						LayoutOrder = 3,
						Flux.new("TextLabel")({
							Size = UDim2.fromScale(1, 1),
							Text = "Slot 3",
							TextSize = 12,
							TextScaled = true,
						}),
					}),
				}),
			})
		end)
		Flux.flush()
		return {
			root = root,
			cleanup = function()
				scope:Destroy()
				root:Destroy()
				cleanHost()
				Responsive.viewport:set(Vector2.new(1920, 1080))
				Flux.flush()
			end,
		}
	end,
	{
		audit = { textOverflow = not env.IS_ROBLOX },
		check = function(root, vp)
			const RobloxLayout = sert.roblox.Layout
			RobloxLayout.fitsParent(root :: GuiObject)

			const expectedBp = if vp.size.X < 600 then "phone" elseif vp.size.X < 1024 then "tablet" else "desktop"
			expect.eq(Responsive.breakpoint:get(), expectedBp, `breakpoint at {vp.name} ({vp.size.X}x{vp.size.Y})`)

			const topBar = root:FindFirstChild("TopBar") :: Frame
			const badge = topBar:FindFirstChild("ModeBadge") :: TextLabel
			expect.eq(badge.Text, `BP:{expectedBp}`, "ModeBadge text reflects active breakpoint")

			const hasCompact = topBar:FindFirstChild("NavCompact") ~= nil
			const hasMedium = topBar:FindFirstChild("NavMedium") ~= nil
			const hasFull = topBar:FindFirstChild("NavFull") ~= nil
			expect.eq(hasCompact, expectedBp == "phone", "NavCompact mounted iff phone")
			expect.eq(hasMedium, expectedBp == "tablet", "NavMedium mounted iff tablet")
			expect.eq(hasFull, expectedBp == "desktop", "NavFull mounted iff desktop")
		end,
	}
)

engineTest(
	"responsive · env:setViewport relayouts live ScreenGui across Phone, Tablet, Desktop, and Console",
	function()
		const RobloxLayout = sert.roblox.Layout
		const UDim2 = env.UDim2
		local screen: ScreenGui
		local panel: Frame
		const scope = Flux.scope(function()
			panel = Flux.new("Frame")({
				Name = "AdaptivePanel",
				Size = UDim2.fromScale(1, 1),
				Flux.padding(12),
				Flux.list({
					direction = function()
						return if Responsive.breakpoint() == "phone" then "y" else "x"
					end,
					gap = 10,
				}),
				Flux.new("Frame")({
					Name = "PaneA",
					LayoutOrder = 1,
					Size = UDim2.fromOffset(150, 80),
				}),
				Flux.new("Frame")({
					Name = "PaneB",
					LayoutOrder = 2,
					Size = UDim2.fromOffset(150, 80),
				}),
			})
			screen = Flux.new("ScreenGui")({
				Name = "ViewportGui",
				IgnoreGuiInset = true,
				Parent = env.Compat.services.Players.LocalPlayer.PlayerGui,
				panel,
			})
		end)
		Flux.flush()

		const viewports = {
			{ name = "Phone", size = Vector2.new(390, 844), bp = "phone", axis = "Y" },
			{ name = "Tablet", size = Vector2.new(820, 1180), bp = "tablet", axis = "X" },
			{ name = "Desktop", size = Vector2.new(1920, 1080), bp = "desktop", axis = "X" },
			{ name = "Console", size = Vector2.new(1920, 1080), bp = "desktop", axis = "X" },
		}
		for _, vp in viewports do
			env.engine:setViewport(vp.size)
			Responsive.viewport:set(vp.size)
			Flux.flush()
			expect.eq(Responsive.breakpoint:get(), vp.bp, `breakpoint matches {vp.name}`)
			expect.eq(screen.AbsoluteSize, vp.size, `ScreenGui AbsoluteSize matches {vp.name} viewport`)
			RobloxLayout.audit(panel, { viewport = vp.size })
			RobloxLayout.fitsParent(panel)
			const paneA = panel:FindFirstChild("PaneA") :: Frame
			const paneB = panel:FindFirstChild("PaneB") :: Frame
			env.expectSpacing({ paneA, paneB }, vp.axis :: any, 10)
		end

		scope:Destroy()
		screen:Destroy()
		env.engine:setViewport(Vector2.new(1920, 1080))
		Responsive.viewport:set(Vector2.new(1920, 1080))
		Flux.flush()
	end
)

test("responsive · scaleOf/breakpointOf edge inputs and platform/input service combinations", function()
	-- Edge inputs: zero/negative reference, nil viewport reactive source, min > max
	const nilVp = Flux(nil :: any)
	const sNil = Responsive.scaleOf({ viewport = nilVp, reference = Vector2.new(0, 0) })
	expect(type(sNil:get()) == "number" and sNil:get() >= 0, "nil viewport and zero reference degrade safely")
	const bNil = Responsive.breakpointOf({ viewport = nilVp })
	expect(
		bNil:get() == "phone" or bNil:get() == "tablet" or bNil:get() == "desktop",
		"nil viewport picks a valid breakpoint"
	)
	sNil:Destroy()
	bNil:Destroy()

	const clamped = Responsive.scaleOf({
		viewport = Flux(Vector2.new(1920, 1080)),
		min = 0.8,
		max = 0.5,
	})
	expect(type(clamped:get()) == "number", "inverted min/max bounds remain numeric")
	clamped:Destroy()

	const inputFor = (if IS_ROBLOX
		then require((game :: any).ReplicatedStorage.Flux.Responsive) :: any
		else require("../../src/Responsive") :: any)._internal.inputFor
	expect(inputFor("MouseMovement") == "keyboard" and inputFor("Touch") == "touch", "pointer & touch map accurately")

	if not IS_ROBLOX and env.engine ~= nil then
		const services = env.Compat.services
		const Enum = env.Enum
		const UserInputService = services.UserInputService
		const VRService = services.VRService
		const obsScope = Flux.scope(function()
			Flux.effect(function()
				Responsive.platform()
				Responsive.input()
				Responsive.displaySize()
			end)
		end)
		Flux.flush()

		-- Console / VR / Touch combinations
		UserInputService.KeyboardEnabled = false
		UserInputService.MouseEnabled = false
		UserInputService.TouchEnabled = true
		UserInputService.GamepadEnabled = false
		env.settle()
		expect.eq(Responsive.platform:get(), "mobile", "touch without keyboard resolves mobile")

		UserInputService.TouchEnabled = false
		UserInputService.GamepadEnabled = true
		env.settle()
		expect.eq(Responsive.platform:get(), "console", "gamepad without keyboard/touch/mouse resolves console")

		rawset(VRService, "_replicating", true)
		VRService.VREnabled = true
		env.settle()
		expect.eq(Responsive.platform:get(), "vr", "VR enabled resolves vr platform")

		rawset(VRService, "_replicating", true)
		VRService.VREnabled = false
		UserInputService.GamepadEnabled = false
		UserInputService.KeyboardEnabled = true
		UserInputService.MouseEnabled = true
		UserInputService.PreferredInput = Enum.PreferredInput.Touch
		env.settle()
		expect.eq(Responsive.input:get(), "touch", "PreferredInput.Touch sets touch input")
		UserInputService.PreferredInput = Enum.PreferredInput.KeyboardAndMouse
		env.settle()
		expect.eq(Responsive.platform:get(), "pc", "platform restores to pc")
		obsScope:Destroy()
	end
end)

test("responsive · config mutations reactively invalidate scale and breakpoint nodes", function()
	local seenScale, seenBp = 0, ""
	const s = Flux.scope(function()
		Flux.effect(function()
			seenScale = Responsive.scale()
			seenBp = Responsive.breakpoint()
		end)
	end)
	Flux.flush()
	sert.near(seenScale, 1, nil, "initial scale 1 at 1920x1080")
	expect.eq(seenBp, "desktop", "initial breakpoint desktop")

	Responsive.config.reference = Vector2.new(960, 540)
	Responsive.config.breakpoints.tablet = 2500
	Flux.flush()
	sert.near(seenScale, 2, nil, "scale recomputes reactively when config.reference mutates")
	expect.eq(seenBp, "tablet", "breakpoint recomputes reactively when config.breakpoints mutates")
	s:Destroy()
end)

engineTest(
	"responsive · lazy service listeners skip background connections while unobserved and refresh on read",
	function()
		const cam = env.workspace.CurrentCamera
		rawset(cam._props, "ViewportSize", Vector2.new(1000, 600))
		cam:GetPropertyChangedSignal("ViewportSize"):Fire()
		env.settle()
		expect.eq(
			Responsive.viewport:peek(),
			Vector2.new(1000, 600),
			"unobserved viewport:peek() refreshes fresh from CurrentCamera"
		)

		local seenVp = Responsive.viewport:peek()
		const obs = Flux.effect(function()
			seenVp = Responsive.viewport()
		end)
		Flux.flush()
		expect.eq(seenVp, Vector2.new(1000, 600), "observed effect receives live ViewportSize")
		rawset(cam._props, "ViewportSize", Vector2.new(1280, 720))
		cam:GetPropertyChangedSignal("ViewportSize"):Fire()
		env.settle()
		Flux.flush()
		expect.eq(seenVp, Vector2.new(1280, 720), "observed effect updates reactively on camera change")
		obs:Destroy()

		rawset(cam._props, "ViewportSize", Vector2.new(1920, 1080))
		cam:GetPropertyChangedSignal("ViewportSize"):Fire()
		env.settle()
		Flux.flush()
		expect.eq(seenVp, Vector2.new(1280, 720), "onUnobserved disconnects camera listener so dead effect stops")
		expect.eq(Responsive.viewport:peek(), Vector2.new(1920, 1080), "subsequent unobserved peek reads latest camera")
	end
)

engineTest("responsive · onObserved preserves programmatic overrides when engine state did not change", function()
	Responsive.platform:set("vr")
	Responsive.input:set("gamepad")
	const obs = Flux.effect(function()
		Responsive.platform()
		Responsive.input()
	end)
	Flux.flush()
	expect.eq(Responsive.platform:peek(), "vr", "onObserved preserves programmatic platform override")
	expect.eq(Responsive.input:peek(), "gamepad", "onObserved preserves programmatic input override")
	obs:Destroy()
	Responsive.platform:set("pc")
	Responsive.input:set("keyboard")
end)

test("responsive · config.mode restores the default on nil", function()
	const viewport = Flux.signal(Vector2.new(1920, 540))
	const scale = Responsive.scaleOf({ viewport = viewport, reference = Vector2.new(1920, 1080) })
	Responsive.config.mode = "width"
	const wide = scale:get()
	const warnings = env.warnings(function()
		Responsive.config.mode = nil :: any
		Flux.flush()
		expect.eq(scale:get(), 0.5, "the default mode follows the smaller axis")
	end)
	const mode = Responsive.config.mode
	Responsive.config.mode = "min"
	scale:Destroy()
	viewport:Destroy()
	expect.eq({ wide, mode, #warnings }, { 1, "min", 0 }, "nil reads back as the default without a warning")
end)

test(
	"responsive · config.breakpoints merges partial tables, restores on nil, and rejects non-finite values",
	function()
		const savedRef = Responsive.config.reference
		Responsive.config.breakpoints = nil :: any
		expect.eq(Responsive.config.breakpoints.phone, 600, "nil breakpoints restores default phone")
		expect.eq(Responsive.config.breakpoints.tablet, 1024, "nil breakpoints restores default tablet")

		Responsive.config.breakpoints = { phone = 480 } :: any
		expect.eq(Responsive.config.breakpoints.phone, 480, "partial breakpoints updates phone")
		expect.eq(Responsive.config.breakpoints.tablet, 1024, "partial breakpoints preserves default tablet")

		const vp = Flux.signal(Vector2.new(700, 1080))
		const bp = Responsive.breakpointOf({ viewport = vp })
		expect.eq(bp:get(), "tablet", "partial global breakpoints evaluates tablet cleanly")

		Responsive.config.breakpoints.tablet = nil :: any
		expect.eq(Responsive.config.breakpoints.tablet, 1024, "nil tablet field restores default 1024")

		const partialLocal = Responsive.breakpointOf({
			viewport = Flux.signal(Vector2.new(800, 600)),
			breakpoints = { phone = 500 },
		})
		expect.eq(partialLocal:get(), "tablet", "partial per-surface breakpoints falls back to default tablet")
		partialLocal:Destroy()
		bp:Destroy()
		vp:Destroy()

		for _, badVal in { 0 / 0, math.huge, -math.huge, "bad" :: any } do
			expect(not pcall(function()
				Responsive.config.breakpoints = { phone = badVal, tablet = 1024 }
			end), `rejects invalid breakpoints.phone ({badVal})`)
			expect(not pcall(function()
				Responsive.config.breakpoints.tablet = badVal
			end), `rejects invalid breakpoints.tablet ({badVal})`)
			expect(not pcall(function()
				Responsive.config.min = badVal
			end), `rejects invalid config.min ({badVal})`)
		end
		expect(not pcall(function()
			Responsive.config.reference = Vector2.new(0 / 0, 1080)
		end), "rejects non-finite config.reference")

		Responsive.config.breakpoints = nil :: any
		Responsive.config.reference = savedRef
		Responsive.config.min = nil
		Responsive.config.max = nil
	end
)

test("responsive · PartialConfig validation and IsTenFootInterface platform priority", function()
	expect(not pcall(function()
		Responsive.scaleOf({ min = 0 / 0 })
	end), "scaleOf rejects NaN min")
	expect(not pcall(function()
		Responsive.scaleOf({ max = math.huge })
	end), "scaleOf rejects Inf max")
	expect(not pcall(function()
		Responsive.scaleOf({ reference = Vector2.new(0 / 0, 1080) })
	end), "scaleOf rejects NaN reference")
	expect(not pcall(function()
		Responsive.breakpointOf({ breakpoints = { phone = 0 / 0, tablet = 1024 } })
	end), "breakpointOf rejects NaN breakpoints")

	if not env.IS_ROBLOX then
		const services = env.Compat.services
		const GuiService, UserInputService = services.GuiService, services.UserInputService
		const prevTenFoot = rawget(GuiService, "IsTenFootInterface")
		const prevKb, prevMouse = UserInputService.KeyboardEnabled, UserInputService.MouseEnabled
		UserInputService.KeyboardEnabled = true
		UserInputService.MouseEnabled = true
		rawset(GuiService, "IsTenFootInterface", function()
			return true
		end)
		expect.eq(
			Responsive.platform:peek(),
			"console",
			"IsTenFootInterface takes console priority even with keyboard + mouse attached"
		)
		rawset(GuiService, "IsTenFootInterface", prevTenFoot)
		UserInputService.KeyboardEnabled = prevKb
		UserInputService.MouseEnabled = prevMouse
		expect.eq(Responsive.platform:peek(), "pc", "platform restores to pc after ten-foot flag clears")
	end
end)

engineTest(
	"responsive · unobserved viewport refreshes through Flux.read, Flux.raw, scale:peek, and breakpoint:peek",
	function()
		const cam = env.workspace.CurrentCamera
		rawset(cam._props, "ViewportSize", Vector2.new(960, 540))
		sert.near(Responsive.scale:peek(), 0.5, nil, "unobserved scale:peek() refreshes from CurrentCamera")
		expect.eq(Responsive.breakpoint:peek(), "tablet", "unobserved breakpoint:peek() refreshes from CurrentCamera")

		rawset(cam._props, "ViewportSize", Vector2.new(480, 800))
		expect.eq(
			Flux.read(Responsive.viewport),
			Vector2.new(480, 800),
			"Flux.read(Responsive.viewport) refreshes unobserved viewport"
		)
		expect.eq(Responsive.breakpoint:peek(), "phone", "breakpoint:peek() reflects phone width after read refresh")

		rawset(cam._props, "ViewportSize", Vector2.new(1280, 720))
		expect.eq(
			Flux.raw(Responsive.viewport),
			Vector2.new(1280, 720),
			"Flux.raw(Responsive.viewport) refreshes unobserved viewport"
		)
		sert.near(Responsive.scale:peek(), 1280 / 1920, nil, "scale:peek() reflects refreshed 1280x720 viewport")

		rawset(cam._props, "ViewportSize", Vector2.new(1920, 1080))
		expect.eq(Responsive.viewport:peek(), Vector2.new(1920, 1080), "restored viewport refreshes back to 1920x1080")
	end
)

engineTest("responsive · Flux.listen on lazy viewport does not fire spuriously for unobserved prior resize", function()
	const cam = env.workspace.CurrentCamera
	rawset(cam._props, "ViewportSize", Vector2.new(800, 600))

	const seen: { Vector2 } = {}
	const disconnect = Flux.listen(Responsive.viewport, function(size)
		table.insert(seen, size)
	end)
	Flux.flush()
	env.settle()
	expect.eq(#seen, 0, "listen does not fire spuriously for viewport resize that occurred while unobserved")
	expect.eq(Responsive.viewport:peek(), Vector2.new(800, 600), "viewport synced to latest camera size upon listen")

	rawset(cam._props, "ViewportSize", Vector2.new(1024, 768))
	cam:GetPropertyChangedSignal("ViewportSize"):Fire()
	Flux.flush()
	env.settle()
	expect.eq(#seen, 1, "listen fires for subsequent live viewport resize")
	expect.eq(seen[1], Vector2.new(1024, 768), "listener receives live resized viewport")

	disconnect()
end)

test("responsive · breakpointOf partial overrides inherit reactive Responsive.config.breakpoints updates", function()
	const vp = Flux.signal(Vector2.new(850, 600))
	const bpPhoneOnly = Responsive.breakpointOf({
		viewport = vp,
		breakpoints = { phone = 500 },
	})
	const bpTabletOnly = Responsive.breakpointOf({
		viewport = vp,
		breakpoints = { tablet = 900 },
	})

	expect.eq(bpPhoneOnly:get(), "tablet", "850px with phone=500 and default tablet=1024 is tablet")
	expect.eq(bpTabletOnly:get(), "tablet", "850px with default phone=600 and tablet=900 is tablet")

	Responsive.config.breakpoints.tablet = 800
	expect.eq(
		bpPhoneOnly:get(),
		"desktop",
		"breakpointOf({ breakpoints = { phone = 500 } }) inherits reactive config.breakpoints.tablet update"
	)
	expect.eq(bpTabletOnly:get(), "tablet", "explicit tablet override stays 900")

	vp:set(Vector2.new(550, 600))
	expect.eq(bpPhoneOnly:get(), "tablet", "explicit phone=500 override still applies at 550px")
	expect.eq(bpTabletOnly:get(), "phone", "550px with default config phone=600 is phone")

	Responsive.config.breakpoints.phone = 520
	expect.eq(
		bpTabletOnly:get(),
		"tablet",
		"breakpointOf({ breakpoints = { tablet = 900 } }) inherits reactive config.breakpoints.phone update"
	)

	bpPhoneOnly:Destroy()
	bpTabletOnly:Destroy()
	vp:Destroy()
end)

engineTest("responsive · a computed nothing observes follows the engine", function()
	const width = Flux.computed(function()
		return Responsive.viewport().X
	end)
	const function resize(size: Vector2)
		env.engine:setViewport(size)
		env.engine.camera:GetPropertyChangedSignal("ViewportSize"):Fire()
	end
	for _, size in { 960, 480, 1440 } do
		resize(Vector2.new(size, size * 9 / 16))
		expect.eq(width:peek(), size)
		expect.eq(Responsive.scale:peek(), size / 1920)
		expect.eq(
			Responsive.breakpoint:peek(),
			if size < 600 then "phone" elseif size < 1024 then "tablet" else "desktop"
		)
	end
	width:Destroy()
	resize(Vector2.new(1920, 1080))
end)
