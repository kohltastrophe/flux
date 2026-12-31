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
const Overlay = FluxPrimitives.Overlay
const DismissableLayer = FluxPrimitives.DismissableLayer
const Compat = Helpers.Compat

const test = Helpers.test
const ctest = Helpers.ctest
const expect = Helpers.expect
const settle = Helpers.settle

test("overlay · positive Overlay.hold, modal counting, openStamp, whenGone cancel(), and group lifecycle", function()
	local released = 0
	const scope, openSig = Flux.scope(function()
		const open = Flux.signal(true)
		Overlay.hold(open, function()
			return function()
				released += 1
			end
		end)
		return open
	end)
	expect.eq(released, 0)
	openSig:set(false)
	Flux.flush()
	expect.eq(released, 1, "closing releases attach once")
	openSig:set(true)
	Flux.flush()
	expect.eq(released, 1, "re-opening re-attaches without extra release")
	openSig:set(false)
	Flux.flush()
	expect.eq(released, 2, "subsequent close releases re-attached handle")
	scope:Destroy()
	expect.eq(released, 2, "cleanup does not double-release")

	const firstSurface = Helpers.fakeElement(0, 0, 200, 120)
	const secondSurface = Helpers.fakeElement(0, 0, 200, 120)
	const uncount1 = Overlay.countModal(firstSurface)
	expect.eq(Overlay.modalOpen:get(), true)
	expect.eq(Overlay.foremostModal:get(), firstSurface)

	const uncount2 = Overlay.countModal(secondSurface)
	expect.eq(Overlay.foremostModal:get(), secondSurface)

	uncount2()
	uncount2()
	expect.eq(Overlay.foremostModal:get(), firstSurface)
	uncount1()
	expect.eq(Overlay.modalOpen:get(), false)
	expect.eq(Overlay.foremostModal:get(), nil)

	const s1 = Overlay.openStamp()
	const s2 = Overlay.openStamp()
	expect(s2 > s1, "openStamp increases strictly")

	local goneCalls = 0
	const elem = Flux.signal(nil :: any)
	const goneScope = Flux.scope(function()
		return Overlay.whenGone(elem, function()
			goneCalls += 1
		end)
	end)
	elem:set({ ok = true })
	Flux.flush()
	expect.eq(goneCalls, 0)
	elem:set(nil)
	Helpers.drain()
	expect.eq(goneCalls, 1, "whenGone fires once one deferred tick after element clears")
	goneScope:Destroy()

	local cancelledCalls = 0
	const cancelElem = Flux.signal("shown" :: any)
	const cancelScope = Flux.scope(function()
		return Overlay.whenGone(cancelElem, function()
			cancelledCalls += 1
		end)
	end)
	cancelElem:set(nil)
	Flux.flush()
	cancelScope:Destroy()
	Helpers.drain()
	expect.eq(cancelledCalls, 0, "destroying watch scope before drain cancels pending callback")

	const group = Overlay.group()
	const closed = {}
	expect.eq(Overlay.currentGroup(), nil)
	const leaveOutside = Overlay.joinGroup(function()
		table.insert(closed, "outside")
	end)
	const leaves = Overlay.provideGroup(group, function()
		expect.eq(Overlay.currentGroup(), group)
		const first = Overlay.joinGroup(function()
			table.insert(closed, "first")
		end)
		const second = Overlay.joinGroup(function()
			table.insert(closed, "second")
		end)
		return { first, second }
	end)
	expect.eq(group.count(), 2)
	leaveOutside()
	leaves[1]()
	leaves[1]()
	expect.eq(group.count(), 1, "idempotent leave drops only once")
	Overlay.joinGroup(function()
		error("fails to close")
	end, group)
	const third = Overlay.joinGroup(function()
		table.insert(closed, "third")
	end, group)
	const ok = pcall(group.closeAll)
	expect(ok, "failing closeAll member does not halt remaining closes")
	expect.eq(closed, { "third", "second" }, "closes newest first without leaking outside group")
	third()
	leaves[2]()
end)

test("overlay · closeFloats respects tooltipsOnly and open stamps", function()
	const owner = Helpers.fakeElement(0, 0, 100, 100)
	const other = Helpers.fakeElement(0, 0, 100, 100)
	function other:IsDescendantOf()
		return false
	end
	function owner:IsDescendantOf(target)
		return target == owner
	end
	const log = {}
	local stopTip1: () -> ()
	local stopMenu: () -> ()
	local stopTip2: () -> ()
	stopTip1 = Overlay.float(function()
		return other
	end, function()
		table.insert(log, "tip1")
		stopTip1()
	end, { tooltip = true, opened = 10 })
	stopMenu = Overlay.float(function()
		return other
	end, function()
		table.insert(log, "menu")
		stopMenu()
	end, { opened = 15 })
	stopTip2 = Overlay.float(function()
		return other
	end, function()
		table.insert(log, "tip2")
		stopTip2()
	end, { tooltip = true, opened = 25 })

	Overlay.closeFloats(owner :: any, { tooltipsOnly = true, opened = 20 })
	expect.eq(log, { "tip1" }, "tooltipsOnly=true leaves non-tooltips and newer stamps open")

	Overlay.closeFloats(owner :: any, { opened = 20 })
	expect.eq(log, { "tip1", "menu" }, "non-tooltip <= stamp closes; newer stamp stays")

	stopTip1()
	stopMenu()
	stopTip2()

	Helpers.Testing.seam("Overlay").reset()
	expect.eq(Overlay.modalOpen:get(), false)
end)

ctest("overlay · closeFloats keeps floats owned by over itself or its descendants", function()
	const closed = { false, false, false, false }
	const built = Helpers.mount(function(gui)
		const ownerFrame = Flux.new "Frame" { Name = "Owner", Parent = gui, Size = UDim2.fromOffset(80, 80) }
		const childFrame = Flux.new "Frame" { Name = "Child", Parent = ownerFrame, Size = UDim2.fromOffset(40, 40) }
		const siblingFrame = Flux.new "Frame" { Name = "Sibling", Parent = gui, Size = UDim2.fromOffset(80, 80) }
		return { owner = ownerFrame, child = childFrame, sibling = siblingFrame }
	end).built

	const stopExact = Overlay.float(function()
		return built.owner
	end, function()
		closed[1] = true
	end)
	const stopChild = Overlay.float(function()
		return built.child
	end, function()
		closed[2] = true
	end)
	Overlay.float(function()
		return built.sibling
	end, function()
		closed[3] = true
	end)
	Overlay.float(function()
		return nil
	end, function()
		closed[4] = true
	end)

	Overlay.closeFloats(built.owner)
	expect.eq(closed[1], false, "float whose owner equals over stays open")
	expect.eq(closed[2], false, "float whose owner is a descendant of over stays open")
	expect.eq(closed[3], true, "float owned by an unrelated sibling closes")
	expect.eq(closed[4], true, "float with nil owner closes")

	stopExact()
	stopChild()
end)

ctest("overlay · modal stacks DismissableLayer, counts modal, joins Overlay group, and dismisses", function()
	const m = Helpers.mount(function(gui)
		const isOpen = Flux.signal(true)
		const surface = Flux.new "Frame" {
			Name = "DialogCard",
			Size = UDim2.fromOffset(220, 140),
			Parent = gui,
		} :: Frame
		const group = Overlay.group()
		local closed = 0
		Overlay.modal(isOpen, surface, {
			group = group,
			close = function()
				closed += 1
				isOpen:set(false)
			end,
		})
		return {
			isOpen = isOpen,
			surface = surface,
			group = group,
			getClosed = function()
				return closed
			end,
		}
	end)
	const built = m.built
	expect.eq(Overlay.modalOpen:get(), true)
	expect.eq(Overlay.foremostModal:get(), built.surface)
	expect.eq(built.group.count(), 1)
	expect(Helpers.catcher(m.gui) ~= nil, "non-passthrough catcher active")

	expect.eq(DismissableLayer.dismissTop(), true)
	settle()
	expect.eq(built.getClosed(), 1)
	expect.eq(Overlay.modalOpen:get(), false)
	expect.eq(Helpers.catcher(m.gui), nil)
	expect.eq(built.group.count(), 0)
end)

test("overlay · reactive open getters, initially-closed skip, mock closeFloats, and owner auto-cleanup", function()
	Helpers.Testing.reset()
	const closedStart = Flux.signal(false)
	local attached = 0
	const holdScope = Flux.scope(function()
		Overlay.hold(closedStart, function()
			attached += 1
			return function() end
		end)
	end)
	expect.eq(attached, 0, "initially-closed hold skips attach")
	holdScope:Destroy()

	const flag = Flux.signal(true)
	local released = 0
	const getterScope = Flux.scope(function()
		Overlay.hold(function()
			return flag:get()
		end, function()
			attached += 1
			return function()
				released += 1
			end
		end)
	end)
	expect.eq(attached, 1)
	flag:set(false)
	Flux.flush()
	expect.eq(released, 1, "reactive getter open -> false triggers release once")
	getterScope:Destroy()
	expect.eq(released, 1)

	-- Owner auto-cleanup on float, countModal, and joinGroup.
	const group = Overlay.group()
	const surface = Helpers.fakeElement(0, 0, 100, 100)
	local closed = 0
	const scoped = Flux.scope(function()
		Overlay.countModal(surface)
		Overlay.float(function()
			return surface :: any
		end, function()
			closed += 1
		end)
		Overlay.joinGroup(function()
			closed += 1
		end, group)
	end)
	expect.eq(Overlay.modalOpen:get(), true)
	expect.eq(group.count(), 1)
	scoped:Destroy()
	expect.eq(Overlay.modalOpen:get(), false, "scope teardown releases countModal")
	expect.eq(group.count(), 0, "scope teardown removes group entry")
	group.closeAll()
	Overlay.closeFloats(nil)
	expect.eq(closed, 0, "auto-cleaned float and group entry do not fire after scope teardown")

	-- closeFloats tolerates mock owners lacking IsDescendantOf and closed float handles.
	const mockOver: any = {}
	local floatClosed = 0
	Overlay.float(function()
		return mockOver
	end, function()
		floatClosed += 1
	end)
	Overlay.closeFloats(mockOver)
	expect.eq(floatClosed, 0, "identical mock owner stays open")
	Overlay.closeFloats({} :: any)
	expect.eq(floatClosed, 1, "distinct mock owner without IsDescendantOf closes")
end)

test(
	"Overlay.modal coordinates float closing, anchor/onDismiss forwarding, reactive dismissable, and modal counting",
	function()
		Helpers.Testing.reset()
		const InputSeam = Helpers.Testing.seam("Input")
		const isOpen = Flux.signal(true)
		const dismissable = Flux.signal(false)
		const group = Overlay.group()
		local floatClosed = 0
		const reasons: { string } = {}
		const surface = Helpers.fakeElement(100, 100, 200, 120)
		surface.IsDescendantOf = function()
			return false
		end
		const anchor = Helpers.fakeElement(100, 50, 80, 40)

		const stopFloat = Overlay.float(function()
			return {} :: any
		end, function()
			floatClosed += 1
		end)
		const scoped = Flux.scope(function()
			Overlay.modal(isOpen, surface :: any, {
				close = function(reason)
					table.insert(reasons, `close:{reason or "nil"}`)
				end,
				onDismiss = function(reason)
					table.insert(reasons, `dismiss:{reason}`)
				end,
				anchor = anchor :: any,
				group = group,
				dismissable = dismissable,
				focus = false,
			})
		end)
		Flux.flush()
		expect.eq(floatClosed, 1, "Overlay.modal closes open floats on mount")
		expect.eq(Overlay.modalOpen:get(), true, "Overlay.modal increments modal count while open")
		expect.eq(group.count(), 1, "Overlay.modal joins provided overlay group")

		-- While dismissable is false, outside press and Escape are suppressed.
		InputSeam.dispatchBegan(
			{
				UserInputType = Compat.Enum.UserInputType.MouseButton1,
				Position = { X = 500, Y = 500 },
			} :: any,
			false,
			nil
		)
		expect.eq(reasons, {}, "reactive dismissable=false blocks outside press")

		-- Turning dismissable=true enables dismissal, while pressing anchor is excluded!
		dismissable:set(true)
		Flux.flush()
		InputSeam.dispatchBegan(
			{
				UserInputType = Compat.Enum.UserInputType.MouseButton1,
				Position = { X = 120, Y = 65 },
			} :: any,
			false,
			nil
		)
		expect.eq(reasons, {}, "anchor excluded from outside press in Overlay.modal")

		InputSeam.dispatchBegan(
			{
				UserInputType = Compat.Enum.UserInputType.MouseButton1,
				Position = { X = 500, Y = 500 },
			} :: any,
			false,
			nil
		)
		expect.eq(
			reasons,
			{ "dismiss:outside", "close:outside" },
			"outside press forwards reason to onDismiss and close"
		)

		group.closeAll()
		expect.eq(reasons[#reasons], "close:group", "group.closeAll invokes close('group')")

		isOpen:set(false)
		Flux.flush()
		expect.eq(Overlay.modalOpen:get(), false, "Overlay.modal releases modal count when open turns false")
		expect.eq(group.count(), 0, "Overlay.modal leaves group when open turns false")

		scoped:Destroy()
		stopFloat()
		Helpers.Testing.reset()
	end
)

test("overlay · hold does not track open in caller scope and whenGone cancel() stops same-frame remount", function()
	const isOpen = Flux.signal(true)
	local outerRuns = 0
	local released = 0
	const scope = Flux.scope(function()
		Flux.effect(function()
			outerRuns += 1
			Overlay.hold(isOpen, function()
				return function()
					released += 1
				end
			end)
		end)
	end)
	Flux.flush()
	expect.eq(outerRuns, 1)
	isOpen:set(false)
	Flux.flush()
	expect.eq(outerRuns, 1, "Overlay.hold must not subscribe outer reaction to open")
	expect.eq(released, 1, "Overlay.hold releases once on close")
	scope:Destroy()

	const el = Flux.signal("mounted" :: string?)
	local goneCalls = 0
	const cancel = Overlay.whenGone(el, function()
		goneCalls += 1
	end)
	expect.eq(type(cancel), "function", "Overlay.whenGone returns a cancel callback")
	Flux.flush()
	el:set(nil)
	Flux.flush()
	el:set("remounted")
	Flux.flush()
	Helpers.Clock.drain()
	expect.eq(goneCalls, 0, "whenGone does not fire when element remounts before deferred callback")
	cancel()
	cancel()
end)

test("overlay · module singletons survive when Overlay is exercised inside a disposed Flux.scope", function()
	const surface = Helpers.fakeElement(0, 0, 100, 100)
	const s1 = Flux.scope(function()
		const release = Overlay.countModal(surface)
		expect.eq(Overlay.modalOpen:get(), true)
		expect.eq(Overlay.foremostModal:get(), surface)
		release()
	end)
	s1:Destroy()

	const r2 = Overlay.countModal(surface)
	expect.eq(Overlay.modalOpen:get(), true, "Overlay.modalOpen survives outer scope disposal")
	expect.eq(Overlay.foremostModal:get(), surface, "Overlay.foremostModal survives outer scope disposal")
	r2()
	expect.eq(Overlay.modalOpen:get(), false)
	expect.eq(Overlay.foremostModal:get(), nil)
end)

test("overlay · whenGone fires once after element clears and cancels on teardown", function()
	local cleaned = 0
	const elem = Flux.signal(nil :: any)
	const caller = Flux.scope(function()
		Overlay.whenGone(elem, function()
			cleaned += 1
		end)
	end)
	expect.eq(cleaned, 0)
	elem:set({ ok = true })
	Flux.flush()
	expect.eq(cleaned, 0, "kept while element is non-nil")
	elem:set(nil)
	Helpers.drain()
	expect.eq(cleaned, 1, "fired one deferred tick after element returned to nil")
	elem:set({ ok = true })
	Flux.flush()
	elem:set(nil)
	Helpers.drain()
	expect.eq(cleaned, 1, "fires only once")
	caller:Destroy()

	const lateElem = Flux.signal("shown" :: any)
	local firedLate = 0
	const lateCancel = Overlay.whenGone(lateElem, function()
		firedLate += 1
	end)
	lateElem:set(nil)
	Flux.flush()
	lateCancel()
	Helpers.drain()
	expect.eq(firedLate, 0, "explicit cancel() stops pending deferred callback")
end)

test("overlay group · what opened inside it joins, and closing it closes them, newest first", function()
	const group = Overlay.group()
	const closed = {}
	expect.eq(Overlay.currentGroup(), nil, "no group outside a provide")
	const leaveNone = Overlay.joinGroup(function()
		table.insert(closed, "outside")
	end)
	const leaves = Overlay.provideGroup(group, function()
		expect.eq(Overlay.currentGroup(), group, "the group inside it")
		const first = Overlay.joinGroup(function()
			table.insert(closed, "first")
		end)
		const second = Overlay.joinGroup(function()
			table.insert(closed, "second")
		end)
		return { first, second }
	end)
	expect.eq(group.count(), 2, "two joined")
	leaveNone()
	leaves[1]()
	leaves[1]()
	expect.eq(group.count(), 1, "one left (twice is once)")
	Overlay.joinGroup(function()
		error("this one fails to close")
	end, group)
	const third = Overlay.joinGroup(function()
		table.insert(closed, "third")
	end, group)
	const ok = pcall(group.closeAll)
	expect(ok, "a failing close doesn't stop the rest")
	expect.eq(closed, { "third", "second" }, "newest first, and nothing outside the group")
	third()
	leaves[2]()
end)

test("overlay · closeFloats and group.closeAll warn instead of swallowing failing close callbacks", function()
	const overlaySeam = Helpers.Testing.seam("Overlay")
	const warned: { string } = {}
	overlaySeam.setWarn(function(message: string)
		table.insert(warned, message)
	end)
	const ok, err = pcall(function()
		local siblingClosed = 0
		const stopBad = Overlay.float(function()
			return {} :: any
		end, function()
			error("boom-float-close", 0)
		end)
		const stopGood = Overlay.float(function()
			return {} :: any
		end, function()
			siblingClosed += 1
		end)
		Overlay.closeFloats(nil)
		expect.eq(siblingClosed, 1, "sibling float still closes after throwing float")
		expect.eq(#warned, 1, "closeFloats emits one warning for throwing close callback")
		expect(string.find(warned[1] or "", "boom-float-close", 1, true) ~= nil, "warning includes thrown error")
		stopBad()
		stopGood()

		const group = Overlay.group()
		const leaveBad = Overlay.joinGroup(function()
			error("boom-group-close", 0)
		end, group)
		group.closeAll()
		expect.eq(#warned, 2, "group.closeAll emits warning for throwing close callback")
		expect(string.find(warned[2] or "", "boom-group-close", 1, true) ~= nil, "group warning includes thrown error")
		leaveBad()
	end)
	overlaySeam.setWarn(nil)
	if not ok then
		error(err, 0)
	end
end)

test("Overlay.hold preserves active Flux.context and Overlay.provideGroup membership", function()
	const Theme = Flux.context("default")
	const group = Overlay.group()
	const isOpen = Flux.signal(true)
	local seenTheme = ""
	local closed = false
	const scope = Flux.scope(function()
		Theme:provide("dark", function()
			Overlay.provideGroup(group, function()
				Overlay.hold(isOpen, function()
					seenTheme = Theme:get()
					return Overlay.joinGroup(function()
						closed = true
					end)
				end)
			end)
		end)
	end)
	expect.eq(seenTheme, "dark", "Overlay.hold preserves enclosing Flux.context")
	expect.eq(group.count(), 1, "Overlay.hold preserves Overlay.provideGroup context for joinGroup")
	group.closeAll()
	expect.eq(closed, true, "group.closeAll invokes entry registered inside Overlay.hold")
	scope:Destroy()
	isOpen:Destroy()
end)
