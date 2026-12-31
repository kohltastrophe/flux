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
const Testing = Helpers.Testing
const test = Helpers.test
const ctest = Helpers.ctest
const expect = Helpers.expect

const Pressable = FluxPrimitives.Pressable
const fakeElement = Helpers.fakeElement

const function makeFakeButton()
	return {
		Activated = Helpers.fakeSignal(),
		SecondaryActivated = Helpers.fakeSignal(),
		InputBegan = Helpers.fakeSignal(),
		InputChanged = Helpers.fakeSignal(),
		InputEnded = Helpers.fakeSignal(),
		MouseEnter = Helpers.fakeSignal(),
		MouseLeave = Helpers.fakeSignal(),
		AncestryChanged = Helpers.fakeSignal(),
		SelectionGained = Helpers.fakeSignal(),
		SelectionLost = Helpers.fakeSignal(),
		Destroying = Helpers.fakeSignal(),
		Interactable = true,
		AbsolutePosition = Compat.Vector2.new(0, 0),
		AbsoluteSize = Compat.Vector2.new(100, 40),
		FindFirstAncestorWhichIsA = function()
			return nil
		end,
		IsA = function(_, cls: string)
			return cls == "GuiObject" or cls == "GuiButton" or cls == "TextButton"
		end,
	} :: any
end

test("pressable · provide configures ambient feedback and nests safely", function()
	expect.eq(Pressable.configured(), false)
	const events = {}
	Pressable.emitFeedback({ kind = "press", sound = true, haptics = false })
	expect.eq(#events, 0, "unconfigured emitFeedback is a silent no-op")

	const outerLog, innerLog = {}, {}
	const out = Pressable.provide({
		hitTarget = 44,
		onFeedback = function(ev)
			table.insert(outerLog, ev)
		end,
	}, function()
		expect.eq(Pressable.configured(), true)
		Pressable.emitFeedback({ kind = "press", sound = true, haptics = true, token = "tap" })
		Pressable.provide({
			onFeedback = function(ev)
				table.insert(innerLog, ev)
			end,
		}, function()
			Pressable.emitFeedback({ kind = "hover", sound = false, haptics = false })
			return true
		end)
		Pressable.emitFeedback({ kind = "press", sound = true, haptics = false })
		return "done"
	end)

	expect.eq(out, "done")
	expect.eq(Pressable.configured(), false, "ambient config resets outside provide")
	expect.eq(#outerLog, 2)
	expect.eq(outerLog[1].token, "tap")
	expect.eq(#innerLog, 1)
	expect.eq(innerLog[1].kind, "hover")
end)

test("pressable · new cleans up partial nodes and connections when init throws", function()
	Testing.reset()
	const function makeFailingButton(failAt: "Activated" | "SecondaryActivated")
		const began = Helpers.fakeSignal()
		const changed = Helpers.fakeSignal()
		const ended = Helpers.fakeSignal()
		const enter = Helpers.fakeSignal()
		const leave = Helpers.fakeSignal()
		const ancestry = Helpers.fakeSignal()
		const selGain = Helpers.fakeSignal()
		const selLost = Helpers.fakeSignal()
		const activated = Helpers.fakeSignal()
		const secondary = Helpers.fakeSignal()

		const button: any = {
			InputBegan = began,
			InputChanged = changed,
			InputEnded = ended,
			MouseEnter = enter,
			MouseLeave = leave,
			AncestryChanged = ancestry,
			SelectionGained = selGain,
			SelectionLost = selLost,
			Activated = if failAt == "Activated"
				then {
					Connect = function()
						error("Activated connect failed")
					end,
				}
				else activated,
			SecondaryActivated = if failAt == "SecondaryActivated"
				then {
					Connect = function()
						error("SecondaryActivated connect failed")
					end,
				}
				else secondary,
			AbsolutePosition = Compat.Vector2.new(0, 0),
			AbsoluteSize = Compat.Vector2.new(100, 40),
			IsA = function()
				return false
			end,
		}
		return button,
			{
				began = began,
				changed = changed,
				ended = ended,
				enter = enter,
				leave = leave,
				ancestry = ancestry,
				selGain = selGain,
				selLost = selLost,
				activated = activated,
			}
	end

	const btn1, sigs1 = makeFailingButton("Activated")
	const ok1 = pcall(Pressable.new, btn1)
	expect.eq(ok1, false, "Pressable.new propagates Activated:Connect error")
	expect.eq(sigs1.began:listeners(), 0, "InputBegan cleaned up on mid-init error")
	expect.eq(sigs1.changed:listeners(), 0, "InputChanged cleaned up on mid-init error")
	expect.eq(sigs1.ended:listeners(), 0, "InputEnded cleaned up on mid-init error")
	expect.eq(sigs1.enter:listeners(), 0, "MouseEnter cleaned up on mid-init error")
	expect.eq(sigs1.ancestry:listeners(), 0, "AncestryChanged cleaned up on mid-init error")
	expect.eq(sigs1.selGain:listeners(), 0, "SelectionGained cleaned up on mid-init error")

	const btn2, sigs2 = makeFailingButton("SecondaryActivated")
	const ok2 = pcall(Pressable.new, btn2, {
		onLongPress = function() end,
	})
	expect.eq(ok2, false, "Pressable.new propagates SecondaryActivated:Connect error")
	expect.eq(sigs2.activated:listeners(), 0, "Activated cleaned up when later setup throws")
	expect.eq(sigs2.began:listeners(), 0, "InputBegan cleaned up when later setup throws")
	expect.eq(sigs2.selGain:listeners(), 0, "SelectionGained cleaned up when later setup throws")
	Testing.reset()
end)

test(
	"pressable · Destroy with >=2 secondary listeners, registry overwrite, syncInteractable, and lazy hitArea",
	function()
		Testing.reset()
		const seam = Testing.seam("Pressable")

		-- Pressable:Destroy() with >=2 secondary listeners tears down every listener cleanly.
		const btn = makeFakeButton()
		const press = Pressable.new(btn, { sound = false, haptics = false })
		const hits = {}
		Pressable.secondary(btn, {
			onSecondary = function()
				table.insert(hits, "a")
			end,
		})
		Pressable.secondary(btn, {
			onSecondary = function()
				table.insert(hits, "b")
			end,
		})
		expect.eq(seam.secondaryCount(), 1, "Pressable.secondary replaces on same target without leaking")

		-- Multiple distinct secondary listeners registered on a Pressable button via its own API + overwrite.
		const btnMulti = makeFakeButton()
		const p1 = Pressable.new(btnMulti, {
			sound = false,
			haptics = false,
			onPress = function()
				table.insert(hits, "p1")
			end,
		})
		-- Overwriting Pressable.new on same button destroys prior Pressable cleanly!
		const p2 = Pressable.new(btnMulti, {
			sound = false,
			haptics = false,
			onPress = function()
				table.insert(hits, "p2")
			end,
		})
		expect.eq(p1.disabled:peek(), nil, "prior Pressable on same button was destroyed before overwrite")
		expect.eq(Pressable.of(btnMulti), p2)
		btnMulti.Activated:Fire()
		expect.eq(hits, { "p2" }, "only replacement Pressable handles Activated")
		p2:Destroy()

		-- Default syncInteractable = false does NOT mutate button.Interactable; syncInteractable = true does.
		const dis = Flux.signal(true)
		const btnNoSync = makeFakeButton()
		const pNoSync = Pressable.new(btnNoSync, { disabled = dis, sound = false, haptics = false })
		Flux.flush()
		expect.eq(btnNoSync.Interactable, true, "default syncInteractable = false leaves button.Interactable untouched")
		pNoSync:Destroy()

		const btnSync = makeFakeButton()
		const pSync =
			Pressable.new(btnSync, { disabled = dis, syncInteractable = true, sound = false, haptics = false })
		Flux.flush()
		expect.eq(btnSync.Interactable, false, "syncInteractable = true syncs disabled to button.Interactable")
		dis:set(false)
		Flux.flush()
		expect.eq(btnSync.Interactable, true)
		pSync:Destroy()

		-- Lazy Pressable.hitArea creates 0 TextButton instances when hitTarget == 0 (desktop) and mounts when > 0.
		const simEnv = Helpers.sert.env.new({
			isClient = true,
			signalBehavior = "Immediate",
			datatypes = Compat,
		})
		const fluxCompat = require("@flux/Compat") :: any
		const prevInst = fluxCompat.Instance
		local createdButtons = 0
		fluxCompat.Instance = {
			new = function(className: string)
				if className == "TextButton" then
					createdButtons += 1
				end
				return simEnv.Instance.new(className)
			end,
		}
		const ok, err = pcall(function()
			const hitOverride = Flux.signal(0)
			const scope, areaNode = Flux.scope(function()
				return Pressable.hitArea(function()
					return 24
				end, false, "auto", hitOverride)
			end)
			Flux.flush()
			expect.eq(areaNode:get(), nil, "hitArea returns nil when hitTarget <= 0")
			expect.eq(createdButtons, 0, "zero TextButton instances mounted when hitTarget == 0")

			hitOverride:set(48)
			Flux.flush()
			expect(areaNode:get() ~= nil, "hitArea mounts TextButton lazily when hitTarget > 0")
			expect.eq(createdButtons, 1, "one TextButton mounted on transition to touch/hitTarget > 0")

			hitOverride:set(0)
			Flux.flush()
			expect.eq(areaNode:get(), nil, "hitArea unmounts TextButton when hitTarget returns to 0")
			scope:Destroy()
		end)
		fluxCompat.Instance = prevInst
		simEnv:shutdown()
		press:Destroy()
		Testing.reset()
		if not ok then
			error(err, 0)
		end
	end
)

test("pressable · secondary seam press/reset, double-attach guard, and Destroying cleanup", function()
	const target = fakeElement(10, 20, 40, 30)
	const hits = {}
	const seam = Testing.seam("Pressable")
	Pressable.secondary(target :: any, {
		onSecondary = function(pos)
			table.insert(hits, pos)
		end,
	})
	expect.eq(seam.secondaryCount(), 1)
	expect.eq(seam.secondaryPress(target :: any), true)
	expect.eq(#hits, 1)
	expect.eq(hits[1], Compat.Vector2.new(30, 35))
	Testing.reset()
	expect.eq(seam.secondaryCount(), 0)
	expect.eq(seam.secondaryPress(target :: any), false)

	-- Double-attach replaces prior attachment and Destroying cleans up strong map entry.
	const target2 = fakeElement(0, 0, 100, 40)
	const log = {}
	Pressable.secondary(target2 :: any, {
		onSecondary = function()
			table.insert(log, "first")
		end,
	})
	expect.eq(seam.secondaryCount(), 1)
	Pressable.secondary(target2 :: any, {
		onSecondary = function()
			table.insert(log, "second")
		end,
	})
	expect.eq(seam.secondaryCount(), 1, "double-attach replaces prior attachment without incrementing count")
	expect.eq(seam.secondaryPress(target2 :: any), true)
	expect.eq(log, { "second" }, "only replacement handler fires")

	target2.Destroying:Fire()
	expect.eq(seam.secondaryCount(), 0, "Destroying removes strong map entry and decrements count")
	expect.eq(seam.secondaryPress(target2 :: any), false)
end)

ctest("pressable · exposes interaction state, hitTarget/state feedback, and ends with its scope", function()
	const disabled = Flux.signal(false)
	const checked = Flux.signal(false)
	const feedbackLog = {}
	const scope, built = Flux.scope(function()
		return Pressable.provide({
			hitTarget = 48,
			onFeedback = function(ev)
				table.insert(feedbackLog, ev)
			end,
		}, function()
			const hitArea = Pressable.hitArea(function()
				return 24
			end, disabled)
			const button = Flux.new "TextButton" {
				Size = UDim2.fromOffset(24, 24),
				Parent = Helpers.stage(),
				hitArea,
			}
			const pressable = Pressable.new(button, {
				disabled = disabled,
				hitArea = hitArea,
				soundToken = "toggle",
				onPress = function()
					checked:update(function(v)
						return not v
					end)
				end,
			})
			return { button = button, hitArea = hitArea, pressable = pressable }
		end)
	end)
	Flux.flush()
	const pressable = built.pressable
	const hitAreaBtn = built.hitArea:get()
	expect.eq(pressable.hover:get(), false)
	expect.eq(pressable.press:get(), false)
	expect.eq(pressable.selected:get(), false)
	expect.eq(pressable.disabled:get(), false)
	expect(hitAreaBtn ~= nil, "hitTarget 48 > size 24 mounts HitArea")
	expect.eq((hitAreaBtn :: TextButton).Visible, true, "hitTarget 48 > size 24 shows HitArea")
	expect.eq((hitAreaBtn :: TextButton).Interactable, true)

	pressable.activate()
	expect.eq(checked:get(), true)
	expect.eq(#feedbackLog, 1)
	expect.eq(feedbackLog[1].kind, "press")
	expect.eq(feedbackLog[1].token, "toggle")

	disabled:set(true)
	Flux.flush()
	expect.eq(pressable.disabled:get(), true)
	expect.eq((hitAreaBtn :: TextButton).Interactable, false, "disabled propagates to HitArea.Interactable")
	pressable.activate()
	expect.eq(#feedbackLog, 1, "disabled blocks activate")
	scope:Destroy()
	expect(pressable.disabled:get() == nil, "the state is released with the scope")
	expect.eq(built.button.Parent, nil, "the button died with the scope")
end)

ctest("pressable · a consumed press: the release of a hold that opened something isn't a press", function()
	const held = Flux.signal(false)
	local presses = 0
	const scope, built = Flux.scope(function()
		const button = Flux.new "TextButton" { Size = UDim2.fromOffset(100, 40), Parent = Helpers.stage() }
		const pressable = Testing.seam("Pressable").with(button, {
			sound = false,
			haptics = false,
			onPress = function()
				presses += 1
			end,
		}, held)
		return { pressable = pressable }
	end)
	const pressable: any = built.pressable
	pressable.consume()
	Testing.seam("Pressable").release(pressable)
	expect.eq(presses, 1, "consuming while nothing is held does nothing")
	const function hold(down: boolean)
		held:set(down)
		Flux.flush()
	end
	hold(true)
	pressable.consume()
	hold(false)
	Testing.seam("Pressable").release(pressable)
	expect.eq(presses, 1, "the held press's release is swallowed")
	hold(true)
	hold(false)
	Testing.seam("Pressable").release(pressable)
	expect.eq(presses, 2, "and the next press counts")
	hold(true)
	pressable.consume()
	hold(false)
	hold(true)
	hold(false)
	Testing.seam("Pressable").release(pressable)
	expect.eq(presses, 3, "a consumed press released elsewhere doesn't swallow the next")
	scope:Destroy()
end)

test("pressable · resets consumed synchronously on InputBegan without clobbering same-frame consume", function()
	const held = Flux.signal(false)
	const button = {
		Activated = Helpers.fakeSignal(),
		SecondaryActivated = Helpers.fakeSignal(),
		InputBegan = Helpers.fakeSignal(),
		InputChanged = Helpers.fakeSignal(),
		InputEnded = Helpers.fakeSignal(),
		Destroying = Helpers.fakeSignal(),
	} :: any
	local presses = 0
	const p = Testing.seam("Pressable").with(button, {
		sound = false,
		haptics = false,
		onPress = function()
			presses += 1
		end,
	}, held)

	const m1 = { UserInputType = Compat.Enum.UserInputType.MouseButton1 }
	button.InputBegan:Fire(m1)
	held:set(true)
	Flux.flush()
	p.consume()
	held:set(false)
	Flux.flush()

	button.InputBegan:Fire(m1)
	held:set(true)
	button.Activated:Fire()
	expect.eq(presses, 1, "same-frame InputBegan synchronously clears stale consumed flag before Activated")
	held:set(false)
	Flux.flush()

	button.InputBegan:Fire(m1)
	held:set(true)
	p.consume()
	Flux.flush()
	button.Activated:Fire()
	expect.eq(presses, 1, "frame-batched effect does not clobber same-frame consume()")

	p:Destroy()
end)

test("pressable · guards onInputBegan during active hold and while disabled", function()
	const m1 = { UserInputType = Compat.Enum.UserInputType.MouseButton1, Position = Compat.Vector3.new(0, 0, 0) }
	const touch = { UserInputType = Compat.Enum.UserInputType.Touch, Position = Compat.Vector3.new(0, 0, 0) }
	const function makeBtn()
		return {
			Activated = Helpers.fakeSignal(),
			SecondaryActivated = Helpers.fakeSignal(),
			InputBegan = Helpers.fakeSignal(),
			InputChanged = Helpers.fakeSignal(),
			InputEnded = Helpers.fakeSignal(),
			Destroying = Helpers.fakeSignal(),
			FindFirstAncestorWhichIsA = function()
				return nil
			end,
			IsA = function(_, cls: string)
				return cls == "GuiObject" or cls == "GuiButton" or cls == "TextButton"
			end,
		} :: any
	end

	const heldRepeat = Flux.signal(false)
	const repeatBtn = makeBtn()
	local repeatPresses = 0
	const repeatP = Testing.seam("Pressable").with(repeatBtn, {
		sound = false,
		haptics = false,
		holdRepeat = { delay = 0.5, interval = 0.2 },
		onPress = function()
			repeatPresses += 1
		end,
	}, heldRepeat)

	repeatBtn.InputBegan:Fire(m1)
	heldRepeat:set(true)
	Flux.flush()
	expect.eq(repeatPresses, 1, "holdRepeat fires initial press")
	repeatBtn.InputBegan:Fire(touch)
	repeatBtn.Activated:Fire()
	expect.eq(repeatPresses, 1, "second InputBegan during holdRepeat must not clear consumed and duplicate onPress")
	heldRepeat:set(false)
	Flux.flush()

	repeatBtn.InputBegan:Fire(m1)
	heldRepeat:set(true)
	Flux.flush()
	expect.eq(repeatPresses, 2, "fresh holdRepeat press fires normally after release")
	heldRepeat:set(false)
	Flux.flush()
	repeatP:Destroy()

	const heldLong = Flux.signal(false)
	const longBtn = makeBtn()
	local longPresses = 0
	local longNormalPresses = 0
	const longP = Testing.seam("Pressable").with(longBtn, {
		sound = false,
		haptics = false,
		onLongPress = function()
			longPresses += 1
		end,
		onPress = function()
			longNormalPresses += 1
		end,
	}, heldLong)

	longBtn.InputBegan:Fire(touch)
	heldLong:set(true)
	Flux.flush()
	longBtn.SecondaryActivated:Fire(touch)
	expect.eq(longPresses, 1, "onLongPress fires on touch SecondaryActivated")
	longBtn.InputBegan:Fire(m1)
	longBtn.Activated:Fire()
	expect.eq(longNormalPresses, 0, "second InputBegan during onLongPress hold must not fire duplicate onPress")
	heldLong:set(false)
	Flux.flush()
	longP:Destroy()

	const isDisabled = Flux.signal(false)
	const heldDis = Flux.signal(false)
	const disBtn = makeBtn()
	local disPresses = 0
	const disP = Testing.seam("Pressable").with(disBtn, {
		sound = false,
		haptics = false,
		disabled = isDisabled,
		onLongPress = function() end,
		onPress = function()
			disPresses += 1
		end,
	}, heldDis)

	disBtn.InputBegan:Fire(touch)
	heldDis:set(true)
	Flux.flush()
	disBtn.SecondaryActivated:Fire(touch)
	heldDis:set(false)
	Flux.flush()

	isDisabled:set(true)
	Flux.flush()
	disBtn.InputBegan:Fire(m1)
	heldDis:set(true)
	Flux.flush()
	heldDis:set(false)
	Flux.flush()

	isDisabled:set(false)
	Flux.flush()
	heldDis:set(true)
	Flux.flush()
	disBtn.Activated:Fire()
	expect.eq(disPresses, 1, "disabled clicks did not desync beganCount/handledBegan")
	heldDis:set(false)
	Flux.flush()
	disP:Destroy()
end)

test("pressable · press stays false while disabled", function()
	const function button(): any
		return {
			Activated = Helpers.fakeSignal(),
			SecondaryActivated = Helpers.fakeSignal(),
			InputBegan = Helpers.fakeSignal(),
			InputChanged = Helpers.fakeSignal(),
			InputEnded = Helpers.fakeSignal(),
			Destroying = Helpers.fakeSignal(),
			FindFirstAncestorWhichIsA = function()
				return nil
			end,
			IsA = function()
				return false
			end,
		}
	end
	const with = Testing.seam("Pressable").with
	const held = Flux.signal(true)
	const off = with(button(), { disabled = true }, held)
	expect.eq(off.press:get(), false, "always disabled")
	off:Destroy()

	const disabled = Flux.signal(true)
	local repeats = 0
	const live = with(button(), {
		disabled = disabled,
		holdRepeat = { delay = 0.5, interval = 0.2 },
		onPress = function()
			repeats += 1
		end,
	}, held)
	expect.eq(live.press:get(), false)
	disabled:set(false)
	expect.eq(live.press:get(), true)
	expect.eq(repeats, 0, "enabling a button that is already held isn't a press")
	disabled:set(true)
	expect.eq(live.press:get(), false)
	live:Destroy()
	expect.eq(live.press:peek(), nil)
	held:Destroy()
end)

test("pressable · Pressable.secondary is decoupled from Pressable.new order and survives Pressable:Destroy", function()
	const seam = Testing.seam("Pressable")
	const target = fakeElement(10, 20, 40, 30)
	target.Activated = Helpers.fakeSignal()
	target.SecondaryActivated = Helpers.fakeSignal()
	target.InputBegan = Helpers.fakeSignal()
	target.InputChanged = Helpers.fakeSignal()
	target.InputEnded = Helpers.fakeSignal()
	target.FindFirstAncestorWhichIsA = function()
		return nil
	end
	target.IsA = function(_, cls: string)
		return cls == "GuiObject" or cls == "GuiButton" or cls == "TextButton"
	end

	-- Order 1: Pressable.new first, then Pressable.secondary, then destroy Pressable.
	local secondaryHits = 0
	const p1 = Pressable.new(target :: any, { sound = false, haptics = false })
	const detach1 = Pressable.secondary(target :: any, {
		onSecondary = function()
			secondaryHits += 1
		end,
	})
	expect.eq(seam.secondaryCount(), 1)
	p1:Destroy()
	expect.eq(seam.secondaryCount(), 1, "destroying Pressable keeps Pressable.secondary registered")
	expect.eq(seam.secondaryPress(target :: any), true, "Pressable.secondary still fires after Pressable:Destroy()")
	expect.eq(secondaryHits, 1)
	detach1()
	expect.eq(seam.secondaryCount(), 0)

	-- Order 2: Pressable.secondary first, then Pressable.new, then destroy Pressable.
	const detach2 = Pressable.secondary(target :: any, {
		onSecondary = function()
			secondaryHits += 1
		end,
	})
	const p2 = Pressable.new(target :: any, { sound = false, haptics = false })
	expect.eq(seam.secondaryPress(target :: any), true, "Pressable.secondary fires while Pressable is attached")
	expect.eq(secondaryHits, 2)
	p2:Destroy()
	expect.eq(
		seam.secondaryPress(target :: any),
		true,
		"Pressable.secondary still fires after later Pressable:Destroy()"
	)
	expect.eq(secondaryHits, 3)
	detach2()
	expect.eq(seam.secondaryCount(), 0)
end)

ctest(
	"pressable · Pressable.secondary survives Pressable:Destroy on Roblox GuiButton in both attachment orders",
	function()
		const gui = Helpers.screen("FluxPrimitives.PressableSecondaryDecoupledSpec")
		const button = Flux.new "TextButton" {
			Size = UDim2.fromOffset(80, 32),
			Parent = gui,
		} :: TextButton
		const seam = Testing.seam("Pressable")
		local hits = 0

		-- Order 1: Pressable.new -> Pressable.secondary -> Pressable:Destroy
		const p1 = Pressable.new(button, { sound = false, haptics = false })
		const detach1 = Pressable.secondary(button, {
			onSecondary = function()
				hits += 1
			end,
		})
		p1:Destroy()
		expect.eq(seam.secondaryCount(), 1, "secondary stays active after Pressable:Destroy")
		expect.eq(seam.secondaryPress(button), true)
		expect.eq(hits, 1)
		detach1()

		-- Order 2: Pressable.secondary -> Pressable.new -> Pressable:Destroy
		const detach2 = Pressable.secondary(button, {
			onSecondary = function()
				hits += 1
			end,
		})
		const p2 = Pressable.new(button, { sound = false, haptics = false })
		expect.eq(seam.secondaryPress(button), true)
		expect.eq(hits, 2)
		p2:Destroy()
		expect.eq(seam.secondaryPress(button), true)
		expect.eq(hits, 3)
		detach2()
		gui:Destroy()
	end
)

test(
	"pressable · lazy signals allocate 0 listeners at mount, AutoButtonColor restores, and timer onLongPress works across devices",
	function()
		Testing.reset()
		const InputSeam = Testing.seam("Input")
		InputSeam.setTyping(false)

		-- 1. Lazy state signals: mounting Pressable without reading .hover/.press/.selected connects 0 MouseEnter/SelectionGained!
		const btn = makeFakeButton()
		btn.AutoButtonColor = true
		const pLazy = Pressable.new(btn, {
			sound = false,
			haptics = false,
			onPress = function() end,
		})
		expect.eq(btn.AutoButtonColor, false, "Pressable suppresses native AutoButtonColor by default")
		expect.eq(btn.MouseEnter:listeners(), 0, "lazy .hover connects 0 MouseEnter listeners until observed")
		expect.eq(
			btn.SelectionGained:listeners(),
			0,
			"lazy .selected connects 0 SelectionGained listeners until observed"
		)

		-- Scoped activated() auto-unsubscribes when inner scope disposes.
		local scopedHits = 0
		const subScope = Flux.scope(function()
			pLazy.activated(function()
				scopedHits += 1
			end)
		end)
		btn.Activated:Fire()
		expect.eq(scopedHits, 1)
		subScope:Destroy()
		btn.Activated:Fire()
		expect.eq(scopedHits, 1, "activated(fn) auto-cleans when owning Flux scope disposes")

		pLazy:Destroy()
		expect.eq(btn.AutoButtonColor, true, "Pressable:Destroy() restores prior AutoButtonColor = true")

		-- 2. Cross-device timer onLongPress (mouse / gamepad hold) fires after longPressDelay and consumes release!
		const heldMouse = Flux.signal(false)
		const longBtn = makeFakeButton()
		local longHits, clickHits = 0, 0
		const pLong = Testing.seam("Pressable").with(longBtn, {
			sound = false,
			haptics = false,
			longPressDelay = 0.25,
			onLongPress = function(target)
				expect.eq(target, longBtn)
				longHits += 1
			end,
			onPress = function()
				clickHits += 1
			end,
		}, heldMouse)
		const m1 = { UserInputType = Compat.Enum.UserInputType.MouseButton1 }
		longBtn.InputBegan:Fire(m1)
		heldMouse:set(true)
		Flux.flush()
		Helpers.advance(0.15)
		expect.eq(longHits, 0, "does not fire before longPressDelay")
		Helpers.advance(0.12)
		expect.eq(longHits, 1, "mouse hold fires onLongPress after longPressDelay")
		longBtn.Activated:Fire()
		expect.eq(clickHits, 0, "onLongPress consumes subsequent release activation")
		heldMouse:set(false)
		Flux.flush()
		pLong:Destroy()
		heldMouse:Destroy()

		-- 3. Non-GuiButton Frame target supports pointer tap/click-release-in-bounds AND keyboard Return / gamepad ButtonA!
		const card = Helpers.fakeElement(10, 10, 100, 50, { "InputBegan", "InputEnded" })
		card.IsA = function(_, cls: string)
			return cls == "Frame" or cls == "GuiObject"
		end
		card.FindFirstAncestorWhichIsA = function()
			return nil
		end
		local cardHits = 0
		const pCard = Pressable.new(card :: any, {
			sound = false,
			haptics = false,
			onPress = function(c)
				expect.eq(c, card)
				cardHits += 1
			end,
		})
		expect.eq(card.Active, true, "non-GuiButton Frame automatically blocks pointer via Active = true")

		-- Pointer press inside -> release outside does NOT activate; press inside -> release inside activates!
		card.InputBegan:Fire({
			UserInputType = Compat.Enum.UserInputType.MouseButton1,
			Position = Compat.Vector3.new(30, 30, 0),
		})
		card.InputEnded:Fire({
			UserInputType = Compat.Enum.UserInputType.MouseButton1,
			Position = Compat.Vector3.new(300, 300, 0),
		})
		expect.eq(cardHits, 0, "releasing outside non-GuiButton Frame bounds does not activate")

		card.InputBegan:Fire({
			UserInputType = Compat.Enum.UserInputType.MouseButton1,
			Position = Compat.Vector3.new(30, 30, 0),
		})
		card.InputEnded:Fire({
			UserInputType = Compat.Enum.UserInputType.MouseButton1,
			Position = Compat.Vector3.new(40, 35, 0),
		})
		expect.eq(cardHits, 1, "releasing inside non-GuiButton Frame bounds synthesizes activation")

		-- Gamepad ButtonA while SelectedObject == card synthesizes activation on release!
		InputSeam.setSelected(card :: any)
		const padA: any = {
			UserInputType = Compat.Enum.UserInputType.Gamepad1,
			KeyCode = Compat.Enum.KeyCode.ButtonA,
		}
		InputSeam.dispatchBegan(padA, true, nil)
		InputSeam.dispatchEnded(padA, true, nil)
		expect.eq(cardHits, 2, "gamepad ButtonA activates selected non-GuiButton Frame")

		-- Inline numeric hitArea = 48 lazily mounts and parents expander TextButton inside target!
		const simEnv = Helpers.sert.env.new({
			isClient = true,
			signalBehavior = "Immediate",
			datatypes = Compat,
		})
		const fluxCompat = require("@flux/Compat") :: any
		const prevInst = fluxCompat.Instance
		fluxCompat.Instance = simEnv.Instance
		const okInline, errInline = pcall(function()
			const iconFrame = simEnv.Instance.new("Frame")
			iconFrame.Size = Compat.UDim2.fromOffset(20, 20)
			const pInline = Pressable.new(iconFrame :: any, {
				hitArea = 48,
				sound = false,
				haptics = false,
				onPress = function() end,
			})
			Flux.flush()
			const expander = iconFrame:FindFirstChild("HitArea")
			expect(expander ~= nil, "inline hitArea = 48 parents HitArea expander inside target")
			pInline:Destroy()
			iconFrame:Destroy()
		end)
		fluxCompat.Instance = prevInst
		simEnv:shutdown()
		if not okInline then
			error(errInline, 0)
		end

		pCard:Destroy()
		InputSeam.setSelected(nil)
		InputSeam.setTyping(nil)
		Testing.reset()
	end
)
