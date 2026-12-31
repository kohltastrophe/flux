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
const Testing = Helpers.Testing
const test = Helpers.test
const ctest = Helpers.ctest
const expect = Helpers.expect
const settle = Helpers.settle

const LayoutReady = FluxPrimitives.LayoutReady

test("layout ready · reveal is ready once open and laid out, and closed again with it", function()
	const scope, built = Flux.scope(function()
		const open = Flux.signal(false)
		return { open = open, ready = LayoutReady.reveal(nil :: any, open) }
	end)
	expect.eq(built.ready:get(), false, "closed")
	built.open:set(true)
	Flux.flush()
	expect.eq(built.ready:get(), true, "headless, the layout is settled at once")
	built.open:set(false)
	Flux.flush()
	expect.eq(built.ready:get(), false)
	scope:Destroy()
end)

test("layout ready · registerGate and waitFor hold reveal until clear or timeout", function()
	local gatePending = true
	const unregister = LayoutReady.registerGate(function(): boolean
		return gatePending
	end)
	const waitPending = true
	const scope, built = Flux.scope(function()
		const open = Flux.signal(true)
		return {
			open = open,
			byGate = LayoutReady.reveal(nil :: any, open, { timeout = 0.5 }),
			byWait = LayoutReady.reveal(nil :: any, open, {
				timeout = 0.2,
				waitFor = function(): boolean
					return waitPending
				end,
			}),
		}
	end)
	expect.eq(built.byGate:get(), false, "blocked by global gate")
	expect.eq(built.byWait:get(), false, "blocked by waitFor")

	gatePending = false
	Helpers.advance(1 / 60)
	expect.eq(built.byGate:get(), true, "releases on next Heartbeat once gate clears")
	expect.eq(built.byWait:get(), false, "waitFor still pending")

	Helpers.advance(0.25)
	expect.eq(built.byWait:get(), true, "waitFor falls open after timeout")
	unregister()
	unregister()
	scope:Destroy()
end)

test("layout ready · Testing reset clears registered gates and stops active waits", function()
	const pending = true
	LayoutReady.registerGate(function(): boolean
		return pending
	end)
	local fired = 0
	LayoutReady.new(nil :: any, function()
		fired += 1
	end, { timeout = 0.2 })
	expect.eq(fired, 0)

	Testing.seam("LayoutReady").reset()
	Helpers.advance(0.5)
	expect.eq(fired, 0, "reset stopped active wait before timeout elapsed")

	local immediate = 0
	LayoutReady.new(nil :: any, function()
		immediate += 1
	end)
	expect.eq(immediate, 1, "reset cleared previously registered global gates")
end)

test("layout ready · registerGate refcounts duplicate callback registrations", function()
	Testing.seam("LayoutReady").reset()
	const pending = true
	const function gate(): boolean
		return pending
	end
	const unreg1 = LayoutReady.registerGate(gate)
	const unreg2 = LayoutReady.registerGate(gate)

	unreg1()
	unreg1() -- idempotent extra call must not decrement second registration
	local fired = 0
	const stop = LayoutReady.new(nil :: any, function()
		fired += 1
	end, { timeout = 0.2 })
	expect.eq(fired, 0, "second registration keeps gate active after first unregister")
	stop()

	unreg2()
	LayoutReady.new(nil :: any, function()
		fired += 1
	end)
	expect.eq(fired, 1, "gate clears once final registration unregisters")
	Testing.seam("LayoutReady").reset()
end)

ctest("layout ready · reveal closed in the frame it would show stays hidden, and shows once opened again", function()
	const gui = Helpers.screen("FluxPrimitives.RevealSpec")
	const frame = Instance.new("Frame")
	frame.Size = UDim2.fromOffset(40, 40)
	frame.Parent = gui
	const open = Flux.signal(false)
	local closing = false
	const scope, ready = Flux.scope(function()
		return LayoutReady.reveal(frame, open, {
			stable = 0,
			measure = function()
				if closing then
					closing = false
					open:set(false)
				end
			end,
		})
	end)
	closing = true
	open:set(true)
	Flux.flush()
	settle()
	settle()
	expect.eq(ready:peek(), false, "closed in the frame it would have shown, it stays hidden")
	open:set(true)
	expect(
		Helpers.advanceUntil(function(): boolean
			return ready:peek()
		end),
		"opened again, it shows"
	)
	scope:Destroy()
	gui:Destroy()
end)

ctest("layout ready · a surface that never lays out still shows after the timeout", function()
	local ready = false
	const frame = Instance.new("Frame")
	frame.Size = UDim2.fromOffset(0, 0)
	frame.Parent = Helpers.stage()
	LayoutReady.new(frame, function()
		ready = true
	end, { timeout = 0.1 })
	Helpers.advance(0.05)
	expect.eq(ready, false, "a zero-size frame never settles")
	Helpers.advanceUntil(function(): boolean
		return ready
	end, 0.5)
	expect.eq(ready, true, "the timeout shows it anyway")
	frame:Destroy()
end)

ctest("layout ready · empty AutomaticSize container settles promptly without waiting for timeout", function()
	local ready = false
	const gui = Helpers.screen("FluxPrimitives.EmptyAutoSpec")
	const frame = Instance.new("Frame")
	frame.Size = UDim2.fromOffset(0, 0)
	frame.AutomaticSize = Enum.AutomaticSize.XY
	frame.Parent = gui
	const list = Instance.new("UIListLayout")
	list.Parent = frame

	LayoutReady.new(frame, function()
		ready = true
	end, { timeout = 0.5, stable = 2 })
	Helpers.frames(4)
	expect.eq(ready, true, "empty AutomaticSize container settles after stable frames without 0.5s timeout stall")
	gui:Destroy()
end)
