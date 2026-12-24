--!nonstrict
-- Frame scheduler idle hysteresis, wake re-arming, and manual-mode disconnect semantics.
const env = if game ~= nil
	then require(game:GetService("ReplicatedStorage"):WaitForChild("Flux.lib"):WaitForChild("env")) :: any
	else require("../lib/env") :: any
const Flux, sert, IS_ROBLOX = env.Flux, env.sert, env.IS_ROBLOX

const test = sert.test
const expect = sert
const Clock = Flux.Clock

if not IS_ROBLOX then
	const Frame: any = require("../../src/Frame")

	const function makeFakeSignal()
		const listeners: { (number) -> () } = {}
		const state = {
			listeners = listeners,
			connects = 0,
			disconnects = 0,
			signal = nil :: any,
		}
		state.signal = {
			Connect = function(_self: any, fn: (number) -> ())
				state.connects += 1
				table.insert(listeners, fn)
				return {
					Disconnect = function()
						state.disconnects += 1
						const idx = table.find(listeners, fn)
						if idx then
							table.remove(listeners, idx)
						end
					end,
				}
			end,
		}
		return state
	end

	const function withFakeFrame(fn: (sig: any) -> ())
		const wasManual = Clock.isManual()
		const sig = makeFakeSignal()
		Clock.reset()
		Flux.flush()
		Clock.manual(false)
		Frame._internal.setSignal(sig.signal)
		const ok, err = pcall(fn, sig)
		Frame._internal.setSignal(nil)
		Clock.reset()
		Clock.manual(wasManual)
		Flux.flush()
		if not ok then
			error(err, 0)
		end
	end

	test("frame · stays connected across consecutive active frames without disconnect/reconnect churn", function()
		withFakeFrame(function(sig)
			expect(not Frame._internal.isConnected() and sig.connects == 0, "starts disconnected while idle")

			const s = Flux.signal(0)
			local seen = -1
			const e = Flux.effect(function()
				seen = s()
			end)

			expect(Frame._internal.isConnected() and sig.connects == 1, "initial pending work connects once")
			sig.listeners[1](1 / 60)
			expect(
				seen == 0 and Frame._internal.isConnected() and sig.connects == 1 and sig.disconnects == 0,
				"stays connected immediately after an active frame"
			)

			for i = 1, 5 do
				s:set(i)
				sig.listeners[1](1 / 60)
				expect(
					seen == i and Frame._internal.isConnected() and sig.connects == 1 and sig.disconnects == 0,
					`active frame {i} does not disconnect or reconnect`
				)
			end

			-- 3 idle frames (< IDLE_GRACE = 4) followed by an active write resets the grace counter
			for i = 1, 3 do
				sig.listeners[1](1 / 60)
				expect(
					Frame._internal.isConnected() and sig.disconnects == 0,
					`stays connected on idle frame {i} before grace expires`
				)
			end
			s:set(99)
			sig.listeners[1](1 / 60)
			expect(
				seen == 99 and Frame._internal.isConnected() and sig.connects == 1 and sig.disconnects == 0,
				"active frame resets idle grace counter without reconnecting"
			)

			-- Requires a full 4 consecutive idle frames again to disconnect
			for i = 1, 3 do
				sig.listeners[1](1 / 60)
				expect(Frame._internal.isConnected(), `grace reset holds through idle frame {i}`)
			end
			sig.listeners[1](1 / 60)
			expect(
				not Frame._internal.isConnected() and sig.disconnects == 1,
				"disconnects on the 4th consecutive idle frame after reset"
			)

			e:Destroy()
			s:Destroy()
		end)
	end)

	test("frame · disconnects after IDLE_GRACE idle frames, re-arms wake, and reconnects on next write", function()
		withFakeFrame(function(sig)
			const s = Flux.signal(1)
			local seen = 0
			const e = Flux.effect(function()
				seen = s()
			end)

			expect(Frame._internal.isConnected() and sig.connects == 1, "initial wake connects")
			-- Active frame flushes effect
			sig.listeners[1](1 / 60)
			expect(seen == 1 and Frame._internal.isConnected(), "flushes on active frame and remains connected")

			-- 3 idle frames keep connection alive; 4th disconnects and re-arms wake
			for i = 1, 3 do
				sig.listeners[1](1 / 60)
				expect(Frame._internal.isConnected() and #sig.listeners == 1, `idle frame {i} of 4 remains connected`)
			end
			sig.listeners[1](1 / 60)
			expect(
				not Frame._internal.isConnected() and #sig.listeners == 0 and sig.disconnects == 1,
				"4th consecutive idle frame disconnects cleanly"
			)

			-- Re-armed wake reconnects cleanly on next dirty write
			s:set(2)
			expect(
				Frame._internal.isConnected() and #sig.listeners == 1 and sig.connects == 2,
				"next dirty write wakes and reconnects Frame"
			)
			sig.listeners[1](1 / 60)
			expect(seen == 2 and Frame._internal.isConnected(), "reconnected Frame flushes write")

			-- Synchronous Flux.flush() before PreRender still honors IDLE_GRACE before disconnecting
			for _ = 1, 4 do
				sig.listeners[1](1 / 60)
			end
			expect(not Frame._internal.isConnected() and sig.disconnects == 2, "disconnected after second idle window")
			s:set(3)
			expect(Frame._internal.isConnected() and sig.connects == 3, "write reconnects Frame")
			Flux.flush()
			expect(seen == 3 and Frame._internal.isConnected(), "sync flush leaves connection alive for grace window")
			for i = 1, 3 do
				sig.listeners[1](1 / 60)
				expect(Frame._internal.isConnected(), `post-sync-flush idle frame {i} stays connected`)
			end
			sig.listeners[1](1 / 60)
			expect(
				not Frame._internal.isConnected() and sig.disconnects == 3,
				"disconnects after 4 idle frames following sync flush"
			)

			e:Destroy()
			s:Destroy()
		end)
	end)

	-- An effect that waited during a direct flush used to stop every effect once the frame loop had gone back to sleep.
	test("frame · the next frame recovers from an effect that waits during a direct flush", function()
		withFakeFrame(function(sig)
			const starts: { [string]: (source: any) -> () } = {
				["Flux.flush"] = function(source)
					source:set(1)
					Flux.flush()
				end,
				["Flux.batch"] = function(source)
					Flux.batch(function()
						source:set(1)
					end)
				end,
			}
			for name, start in starts do
				for _, isCanceled in { false, true } do
					const where = `{name}{if isCanceled then ", then canceled" else ""}`
					const source = Flux.signal(0)
					local seen = -1
					const scope = Flux.scope(function()
						Flux.effect(function()
							if source() == 1 then
								coroutine.yield()
							end
						end)
						Flux.effect(function()
							seen = source()
						end)
					end)
					Flux.flush()
					const thread = coroutine.create(start)
					coroutine.resume(thread, source)
					expect.eq(coroutine.status(thread), "suspended", `{where}: the effect is waiting`)
					if isCanceled then
						coroutine.close(thread)
					end
					source:set(2)
					const warnings = env.warnings(function()
						for _ = 1, 8 do
							const listener = sig.listeners[1]
							if listener then
								listener(1 / 60)
							end
						end
					end)
					expect.eq(seen, 2, `{where}: other effects run on the next frame`)
					expect.eq(#warnings, 1, `{where}: reports the effect once`)
					source:set(3)
					expect(Frame._internal.isConnected(), `{where}: a later write wakes the frame loop`)
					scope:Destroy()
					Flux.flush()
				end
			end
		end)
	end)

	test("frame · Flux.batch fails where it waits and later writes still wake the frame loop", function()
		withFakeFrame(function(sig)
			const source = Flux.signal(0)
			local seen = -1
			const scope = Flux.scope(function()
				Flux.effect(function()
					seen = source()
				end)
			end)
			Flux.flush()
			for _, isNested in { false, true } do
				local ok, err = true, nil :: any
				const thread = coroutine.create(function()
					ok, err = pcall(Flux.batch, function()
						source:set(source:peek() + 1)
						if isNested then
							Flux.batch(coroutine.yield :: any)
						else
							coroutine.yield()
						end
					end)
				end)
				coroutine.resume(thread)
				expect.eq(coroutine.status(thread), "dead", "the batch doesn't wait")
				expect(not ok and string.find(tostring(err), "batch can't yield", 1, true) ~= nil, "says why")
				expect.eq(seen, source:peek(), "the writes before the wait are flushed")
				while #sig.listeners > 0 do
					sig.listeners[1](1 / 60)
				end
				source:set(source:peek() + 1)
				expect(Frame._internal.isConnected(), "a later write wakes the frame loop")
				Flux.flush()
				expect.eq(seen, source:peek(), "later flushes run")
			end
			scope:Destroy()
		end)
	end)

	test("frame · Clock.manual(true) disconnects immediately without waiting for idle grace", function()
		withFakeFrame(function(sig)
			const s = Flux.signal(0)
			local seen = -1
			const e = Flux.effect(function()
				seen = s()
				if seen == 2 then
					Clock.manual(true)
				end
			end)

			expect(Frame._internal.isConnected() and sig.connects == 1, "pending effect connects Frame")
			-- Active frame leaves Frame connected in grace window
			sig.listeners[1](1 / 60)
			expect(seen == 0 and Frame._internal.isConnected(), "connected during grace window")

			-- Switching to manual mode disconnects immediately
			Clock.manual(true)
			expect(
				not Frame._internal.isConnected() and #sig.listeners == 0 and sig.disconnects == 1,
				"Clock.manual(true) disconnects immediately during grace window"
			)
			s:set(1)
			expect(not Frame._internal.isConnected(), "writes in manual mode do not reconnect Frame")
			Flux.flush()
			expect(seen == 1, "manual flush drains work")

			-- Switching to manual mode inside stepFrame also disconnects immediately
			Clock.manual(false)
			expect(not Frame._internal.isConnected(), "leaving manual mode while idle keeps Frame disconnected")
			s:set(2)
			expect(Frame._internal.isConnected() and sig.connects == 2, "dirty write reconnects after manual(false)")
			sig.listeners[1](1 / 60)
			expect(
				seen == 2 and Clock.isManual() and not Frame._internal.isConnected() and sig.disconnects == 2,
				"Clock.manual(true) inside stepFrame disconnects immediately"
			)

			e:Destroy()
			s:Destroy()
		end)
	end)
else
	test("frame · Clock.manual toggles cleanly on Roblox", function()
		const wasManual = Clock.isManual()
		Clock.manual(true)
		expect(Clock.isManual(), "Clock.manual(true) enables manual mode")
		Clock.manual(wasManual)
	end)
end
