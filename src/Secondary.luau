--!strict
--[[
Secondary interaction handler for right-click (`MouseButton2`), touch long-press, and gamepad `ButtonX` while selected.
On `Pressable` targets, touch long-press consumes the active press; non-`GuiButton` targets listen without a
click-sinking proxy button.

```luau
local stop = Secondary.attach(row, function(position)
	menu.openAt(position)
end)
```

[Open Documentation](https://flux.kohl.gg/guide/packages/primitives)
]]

const Flux = require("./Flux")
const Handles = require("./Handles")
const Input = require("./Input")
const Interact = require("./Interact")
const PluginHost = require("./PluginHost")
const Pressable = require("./Pressable")
const Testing = require("./Testing")

const Enum = Flux.Compat.Enum
const Vector2 = Flux.Compat.Vector2

--[[
Configuration for `Secondary.attach`.

[Open Documentation](https://flux.kohl.gg/api/Secondary#options)
]]
export type Options = {
	-- Whether touch long-press fires the secondary action (`true` by default).
	longPress: boolean?,
	-- Reactive disabled gate suppressing secondary triggers while `true`.
	disabled: Flux.Reactive<boolean>?,
}

const IS_ROBLOX = game ~= nil

--- @ignore
type Entry = {
	handler: () -> (),
	detach: () -> (),
	stopDestroying: () -> (),
}

const entries: { [GuiObject]: Entry } = {}
const activeDetaches: { [() -> ()]: true } = {}
local count = 0
local inputStop: (() -> ())? = nil

const function listen()
	if inputStop ~= nil then
		return
	end
	inputStop = Flux.withOwner(nil, function(): () -> ()
		return Input.onInputBegan(function(input: InputObject, _processed: boolean, source: PluginGui?)
			if input.KeyCode ~= Enum.KeyCode.ButtonX then
				return
			end
			if IS_ROBLOX and source == nil and game:GetService("GuiService").MenuIsOpen then
				return
			end
			const selected = if IS_ROBLOX then game:GetService("GuiService").SelectedObject else nil
			if selected == nil or PluginHost.of(selected) ~= source then
				return
			end
			const entry = entries[selected]
			if entry ~= nil then
				entry.handler()
			end
		end)
	end)
end

const function unlisten()
	if inputStop ~= nil then
		const stop = inputStop
		inputStop = nil
		stop()
	end
end

const Secondary = {}

--[[
Attaches secondary-action listeners (right-click, touch long-press, and gamepad `ButtonX` when selected) to `target`
and invokes `onSecondary(position)` when triggered. Returns an idempotent detach function registered with `Destroying`
and the active Flux scope.

[Open Documentation](https://flux.kohl.gg/api/Secondary#attach)
]]
function Secondary.attach(target: GuiObject, onSecondary: (position: Vector2) -> (), options: Options?): () -> ()
	const existing = entries[target]
	if existing ~= nil then
		existing.detach()
	end
	const opts: Options = options or {}
	const run = Flux.bindContext(onSecondary)
	const function fire(position: Vector2)
		if Flux.read(opts.disabled) ~= true then
			run(position)
		end
	end
	const function middle()
		const position = target.AbsolutePosition
		const size = target.AbsoluteSize
		fire(Vector2.new(position.X + size.X / 2, position.Y + size.Y / 2))
	end

	const connections: { any } = {}
	local detached = false
	local nativeStop: () -> () = function() end
	local stopPlugin: () -> () = function() end

	if IS_ROBLOX then
		const function activated(input: InputObject)
			const touch = input.UserInputType == Enum.UserInputType.Touch
			if detached or Flux.read(opts.disabled) == true or (touch and opts.longPress == false) then
				return
			end
			if input.KeyCode == Enum.KeyCode.ButtonX then
				return
			end
			if touch then
				const held = Pressable.of(target)
				if held then
					held.consume()
				end
			end
			fire(Vector2.new(input.Position.X, input.Position.Y))
		end

		const pressable = Pressable.of(target)
		const accepted = if pressable then pressable.secondaryActivated(activated) else nil
		if accepted then
			nativeStop = accepted
		elseif target:IsA("GuiButton") then
			table.insert(connections, target.SecondaryActivated:Connect(activated))
		else
			table.insert(
				connections,
				target.InputBegan:Connect(function(input: InputObject)
					if detached or Flux.read(opts.disabled) == true then
						return
					end
					if input.UserInputType == Enum.UserInputType.MouseButton2 then
						const pos = input.Position
						if not Interact.covered(pos.X, pos.Y, target, input) then
							fire(Vector2.new(pos.X, pos.Y))
						end
					end
				end)
			)
			if opts.longPress ~= false then
				table.insert(
					connections,
					target.TouchLongPress:Connect(function(positions: { Vector2 }, state: Enum.UserInputState)
						if detached or Flux.read(opts.disabled) == true or state ~= Enum.UserInputState.Begin then
							return
						end
						const pos = positions[1]
						if pos ~= nil and not Interact.covered(pos.X, pos.Y, target) then
							fire(pos)
						end
					end)
				)
			end
		end

		const syncPlugin, stop = PluginHost.watch(target)
		stopPlugin = stop
		if (target :: any).AncestryChanged ~= nil then
			connections[#connections + 1] = target.AncestryChanged:Connect(syncPlugin)
		end
	end

	local entry: Entry
	const function detach()
		if detached then
			return
		end
		detached = true
		activeDetaches[detach] = nil
		nativeStop()
		stopPlugin()
		for _, each in connections do
			each:Disconnect()
		end
		table.clear(connections)
		if entries[target] == entry then
			entries[target] = nil
			entry.stopDestroying()
			count -= 1
			if count == 0 then
				unlisten()
			end
		end
	end
	entry = {
		handler = middle,
		detach = detach,
		stopDestroying = Handles.onDestroying(target, detach),
	}
	entries[target] = entry
	count += 1
	listen()
	if Testing.isTracking() then
		activeDetaches[detach] = true
	end
	if Flux.getOwner() then
		Flux.cleanup(detach)
	end
	return detach
end

const function reset()
	for detach in table.clone(activeDetaches) do
		detach()
	end
	table.clear(activeDetaches)
	for _, entry in table.clone(entries) do
		entry.detach()
	end
	table.clear(entries)
	count = 0
	unlisten()
end

Testing.register("Secondary", {
	reset = reset,
	count = function(): number
		return count
	end,
	tracked = function(): number
		local n = 0
		for _ in activeDetaches do
			n += 1
		end
		return n
	end,
	press = function(target: GuiObject): boolean
		const entry = entries[target]
		if entry == nil then
			return false
		end
		entry.handler()
		return true
	end,
})

return table.freeze(Secondary)
