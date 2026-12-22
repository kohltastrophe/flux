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
