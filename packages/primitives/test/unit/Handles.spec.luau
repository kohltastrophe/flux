--!nonstrict
local Helpers
if game ~= nil then
	Helpers =
		require(game:GetService("ReplicatedStorage"):WaitForChild("FluxPrimitives.unit"):WaitForChild("Helpers")) :: any
else
	Helpers = require("./Helpers")
end
const Handles = Helpers.FluxPrimitives.Handles
const ctest = Helpers.ctest
const test = Helpers.test
const expect = Helpers.sert

const function collectUntilWeakKeyDies(canary): boolean
	for _ = 1, 60 do
		local churn = table.create(20000)
		for i = 1, 20000 do
			churn[i] = { i }
		end
		churn = nil
		-- real time: the engine's garbage collector runs between resumptions, not on the suite's clock.
		task.wait()
		if next(canary) == nil then
			return true
		end
	end
	return false
end

ctest("instance handles · keeps a live instance a weak-keyed map would have dropped", function()
	const holder = Instance.new("Folder")
	holder.Parent = Helpers.stage()
	const registry = Handles.new()

	const weak = setmetatable({}, { __mode = "k" })
	const function register()
		const canary = Instance.new("TextButton")
		canary.Name = "Canary"
		canary.Parent = holder
		weak[canary] = "handle"

		const probe = Instance.new("TextButton")
		probe.Name = "Probe"
		probe.Parent = holder
		registry[probe] = "handle"
	end
	register()

	const collected = collectUntilWeakKeyDies(weak)
	expect(holder:FindFirstChild("Canary") ~= nil, "the canary is still in the tree")
	expect(collected, "the weak-keyed map dropped its live button: the hazard this guards against")

	const probe = holder:FindFirstChild("Probe")
	expect(probe ~= nil, "the probe is still in the tree")
	expect.eq(registry[probe], "handle", "and the registry still knows it")
	holder:Destroy()
end)

ctest("instance handles · forgets an instance once it is destroyed", function()
	const registry = Handles.new()
	const button = Instance.new("TextButton")
	registry[button] = "handle"
	expect.eq(registry[button], "handle")

	button:Destroy()
	expect.eq(registry[button], nil, "Destroying drops the entry")
	expect(Handles.isEmpty(registry), "and leaves nothing behind")
end)

test("instance handles · writes, overwrites, removes and iterates", function()
	const registry = Handles.new()
	const function object()
		const callbacks = {}
		return {
			Destroying = {
				Once = function(_, fn)
					callbacks[fn] = true
					return {
						Disconnect = function()
							callbacks[fn] = nil
						end,
					}
				end,
			},
			Destroy = function()
				for fn in callbacks do
					fn()
				end
			end,
		}
	end
	const first, second = object(), object()

	expect(Handles.isEmpty(registry), "a new registry is empty")
	registry[first] = "one"
	registry[second] = "two"
	registry[first] = "one again"
	expect.eq(registry[first], "one again", "a rewrite replaces the value")

	const seen = {}
	for instance, value in registry do
		seen[instance] = value
	end
	expect.eq(seen[first], "one again")
	expect.eq(seen[second], "two")

	registry[first] = nil
	expect.eq(registry[first], nil, "nil removes the entry")
	expect(not Handles.isEmpty(registry), "the other entry stays")

	Handles.clear(registry)
	expect(Handles.isEmpty(registry), "clear forgets the rest")

	const third = object()
	registry[third] = "three"
	third:Destroy()
	expect.eq(registry[third], nil, "Destroying removes mock object entry")
	expect(Handles.isEmpty(registry), "registry is empty after mock Destroy")

	first:Destroy()
	second:Destroy()
end)

test("instance handles · onDestroying isolates throwing callbacks so remaining watchers still fire", function()
	const cbs: { [() -> ()]: boolean } = {}
	const obj = {
		Destroying = {
			Once = function(_, fn: () -> ())
				cbs[fn] = true
				return {
					Disconnect = function()
						cbs[fn] = nil
					end,
				}
			end,
		},
		Destroy = function()
			for fn in table.clone(cbs) do
				fn()
			end
		end,
	}

	local secondRan = 0
	Handles.onDestroying(obj, function()
		error("boom-destroy-cb")
	end)
	Handles.onDestroying(obj, function()
		secondRan += 1
	end)

	obj:Destroy()
	expect.eq(secondRan, 1, "remaining onDestroying callback still executes after another throws")
end)

test("handles · falls back cleanly to :Connect when Destroying.Once is nil", function()
	const h = Handles.new()
	local connectCb: (() -> ())? = nil
	const connectObj: any = {
		Destroying = {
			Connect = function(_, fn)
				connectCb = fn
				return { Disconnect = function() end }
			end,
		},
	}
	h[connectObj] = "tag"
	expect.eq(h[connectObj], "tag");
	(connectCb :: () -> ())()
	expect.eq(h[connectObj], nil, "Handles falls back cleanly to :Connect when .Once is nil")
end)

test("instance handles · unwatch during fireDestroy cancels later callbacks without clobbering new watcher", function()
	const cbs: { [() -> ()]: boolean } = {}
	const obj = {
		Destroying = {
			Connect = function(_, fn: () -> ())
				cbs[fn] = true
				return {
					Disconnect = function()
						cbs[fn] = nil
					end,
				}
			end,
		},
		Destroy = function()
			for fn in table.clone(cbs) do
				fn()
			end
		end,
	}

	local ran = 0
	local newWatcherRan = 0
	local unwatchA: () -> () = function() end
	local unwatchB: () -> () = function() end
	local unwatchNew: () -> () = function() end

	unwatchA = Handles.onDestroying(obj, function()
		ran += 1
		unwatchNew = Handles.onDestroying(obj, function()
			newWatcherRan += 1
		end)
		unwatchB()
	end)
	unwatchB = Handles.onDestroying(obj, function()
		ran += 1
		unwatchNew = Handles.onDestroying(obj, function()
			newWatcherRan += 1
		end)
		unwatchA()
	end)

	obj:Destroy()
	expect.eq(ran, 1, "unwatch from earlier Destroying callback removes remaining callback during fireDestroy")

	obj:Destroy()
	expect.eq(newWatcherRan, 1, "unwatching old targetWatcher does not clobber a newly registered watcher")
	unwatchNew()
end)

test(
	"instance handles · onDestroying preserves deterministic registration order past singleCb and handles removals",
	function()
		const function makeObj()
			const cbs: { [() -> ()]: boolean } = {}
			return {
				Destroying = {
					Connect = function(_, fn: () -> ())
						cbs[fn] = true
						return {
							Disconnect = function()
								cbs[fn] = nil
							end,
						}
					end,
				},
				Destroy = function()
					for fn in table.clone(cbs) do
						fn()
					end
				end,
			}
		end

		for _trial = 1, 10 do
			const obj = makeObj()
			const order: { string } = {}
			local unwatch4: () -> () = function() end
			local c2Count = 0

			const function c2()
				c2Count += 1
				table.insert(order, `c2:{c2Count}`)
				if c2Count == 1 then
					unwatch4()
				end
			end

			Handles.onDestroying(obj, function()
				table.insert(order, "c1")
			end)
			Handles.onDestroying(obj, c2)
			const unwatch3 = Handles.onDestroying(obj, function()
				table.insert(order, "c3")
			end)
			Handles.onDestroying(obj, c2)
			unwatch4 = Handles.onDestroying(obj, function()
				table.insert(order, "c4")
			end)
			Handles.onDestroying(obj, function()
				table.insert(order, "c5")
			end)

			unwatch3()
			obj:Destroy()
			expect.eq(
				order,
				{ "c1", "c2:1", "c2:2", "c5" },
				"onDestroying fires in exact registration order while honoring pre- and mid-fire removals"
			)
		end
	end
)

test("instance handles · forEach snapshots entries safely and destroyed instances do not stick", function()
	const registry = Handles.new()
	const function makeLive(id: string)
		return {
			id = id,
			Destroying = Helpers.fakeSignal(),
		}
	end
	const a = makeLive("a")
	const b = makeLive("b")
	registry[a] = 1
	registry[b] = 2

	const visited: { [string]: number } = {}
	Handles.forEach(registry, function(key: any, val: number)
		visited[key.id] = val
		registry[key] = nil
	end)
	expect.eq(visited.a, 1)
	expect.eq(visited.b, 2)
	expect.eq(Handles.isEmpty(registry), true, "mid-forEach removals empty registry cleanly")

	const simEnv = Helpers.sert.env.new({
		isClient = true,
		signalBehavior = "Immediate",
		datatypes = Helpers.Compat,
	})
	const ok, err = pcall(function()
		const dead = simEnv.Instance.new("Frame")
		dead.Parent = simEnv.LocalPlayer.PlayerGui
		dead:Destroy()

		registry[dead :: any] = "ghost"
		expect.eq(registry[dead :: any], nil, "already-destroyed Instance is not stored in Handles.new()")
		expect.eq(Handles.isEmpty(registry), true)

		local immediateDestroyed = 0
		const stop = Handles.onDestroying(dead :: any, function()
			immediateDestroyed += 1
		end)
		expect.eq(immediateDestroyed, 1, "onDestroying fires immediately for already-destroyed Instance")
		stop()
	end)
	simEnv:shutdown()
	if not ok then
		error(err, 0)
	end
end)
