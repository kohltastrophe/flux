--!strict
--[[
Keeps gamepad selection inside a container while open: focuses the first selectable descendant (or `initial`) when a
gamepad is active, traps navigation inside the container by default, and restores the prior selection on teardown.
Also provides `blankSelectionImage()` for custom focus rings.

```luau
local scope = FocusScope.new(dialog, { initial = confirmButton })
FocusScope.new(window, { trap = false }) -- enters inside first, but allows navigation to leave
```

[Open Documentation](https://flux.kohl.gg/guide/packages/primitives)
]]

const Flux = require("./Flux")
const Handles = require("./Handles")
const PluginHost = require("./PluginHost")
const Testing = require("./Testing")
const Visible = require("./Visible")

const Enum = Flux.Compat.Enum
const UDim2 = Flux.Compat.UDim2

--[[
Configuration options accepted by `FocusScope.new`.

[Open Documentation](https://flux.kohl.gg/api/FocusScope#options)
]]
export type Options = {
	initial: GuiObject?,
	autoFocus: boolean?,
	restore: boolean?,
	trap: boolean?,
	contains: ((object: GuiObject) -> boolean)?,
}

--[[
Focus scope handle returned by `FocusScope.new`.

[Open Documentation](https://flux.kohl.gg/api/FocusScope#scope)
]]
export type Scope = {
	--[[
	Moves `GuiService.SelectedObject` to `options.initial` or the first selectable descendant inside the container,
	waiting for mount/visibility if needed.

	[Open Documentation](https://flux.kohl.gg/api/FocusScope#scope)
	]]
	read focus: () -> (),
	--[[
	Restores the container's `SelectionGroup` and directional behaviors, and restores the prior `SelectedObject`.

	[Open Documentation](https://flux.kohl.gg/api/FocusScope#scope)
	]]
	read Destroy: (self: unknown) -> (),
}

const function noop(_self: any?) end

local blankFrame: Frame? = nil
const activeScopes: { [() -> ()]: true } = {}

const function blankSelectionImage(): Frame
	const existing = blankFrame
	if existing ~= nil then
		const ok = pcall(function()
			existing.Parent = existing.Parent
		end)
		if ok then
			return existing
		end
		blankFrame = nil
	end
	const created = Flux.withOwner(nil, function(): Frame
		return Flux.new "Frame" {
			Name = "FluxPrimitives.NoSelectionImage",
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			Size = UDim2.fromScale(1, 1),
		} :: Frame
	end)
	if game ~= nil then
		created.Destroying:Once(function()
			if blankFrame == created then
				blankFrame = nil
			end
		end)
	end
	blankFrame = created
	return created
end

const canSelect = PluginHost.canSelect
const canSelectHost = PluginHost.canSelectHost

const function selectable(object: GuiObject, root: Instance?): boolean
	if root ~= nil and object ~= root and not object:IsDescendantOf(root) then
		return false
	end
	return canSelect(object)
end

const function firstSelectable(container: GuiObject): GuiObject?
	if not (Visible.now(container) and canSelectHost(container)) then
		return nil
	end
	local best: GuiObject? = nil
	local bestOrder = math.huge
	local hidden: GuiObject? = nil
	local hiddenOrder = math.huge
	for _, descendant in container:GetDescendants() do
		if descendant:IsA("GuiObject") and selectable(descendant, container) then
			const order = descendant.LayoutOrder
			if Visible.onScreen(descendant, container) then
				if order < bestOrder then
					best, bestOrder = descendant, order
				end
			elseif order < hiddenOrder then
				hidden, hiddenOrder = descendant, order
			end
		end
	end
	return best or hidden
end

const BEHAVIORS = { "SelectionBehaviorUp", "SelectionBehaviorDown", "SelectionBehaviorLeft", "SelectionBehaviorRight" }

const function focusScope(container: GuiObject, options: Options?): Scope
	if game == nil then
		return table.freeze({ focus = noop, Destroy = noop })
	end
	const opts: Options = options or {}
	const GuiService = game:GetService("GuiService")
	const previous = GuiService.SelectedObject

	const wasGroup = container.SelectionGroup
	container.SelectionGroup = true
	const directions = container :: any
	const wasBehavior: { [string]: Enum.SelectionBehavior } = {}
	if opts.trap ~= false then
		for _, property in BEHAVIORS do
			wasBehavior[property] = directions[property]
			directions[property] = Enum.SelectionBehavior.Stop
		end
	end

	const selects = game:GetService("RunService"):IsClient()
	local destroyed = false
	local mounting: RBXScriptConnection? = nil
	const layoutConns: { RBXScriptConnection } = {}
	local visNode: Flux.Node<boolean>? = nil
	local visUnlisten: (() -> ())? = nil
	local pendingFocus = false
	const function clearLayout()
		for _, conn in layoutConns do
			conn:Disconnect()
		end
		table.clear(layoutConns)
	end
	const function releaseMounting()
		clearLayout()
		if mounting then
			mounting:Disconnect()
			mounting = nil
		end
		if visUnlisten then
			visUnlisten()
			visUnlisten = nil
		end
		if visNode then
			visNode:Destroy()
			visNode = nil
		end
	end

	const function isMounted(object: Instance): boolean
		return Visible.now(object) and canSelectHost(object)
	end

	const function inScope(object: GuiObject): boolean
		if object == container or object:IsDescendantOf(container) then
			return true
		end
		return opts.contains ~= nil and opts.contains(object)
	end

	local ensureMounting: () -> ()
	local watchLayout: () -> ()
	const function focus()
		if destroyed or not selects then
			return
		end
		if not isMounted(container) then
			pendingFocus = true
			ensureMounting()
			return
		end
		const initial = opts.initial
		const target = if initial ~= nil
				and inScope(initial)
				and canSelect(initial)
			then initial
			else firstSelectable(container)
		if target == nil then
			-- Defer until sliding/expanding overlays or newly added controls enter selectable bounds.
			pendingFocus = true
			ensureMounting()
			watchLayout()
			return
		end
		pendingFocus = false
		releaseMounting()
		GuiService.SelectedObject = target
	end
	const function retryFocus()
		if not pendingFocus or destroyed then
			return
		end
		const selected = GuiService.SelectedObject
		if selected ~= nil and inScope(selected) then
			pendingFocus = false
			releaseMounting()
			return
		end
		focus()
	end
	watchLayout = function()
		if #layoutConns > 0 or destroyed or not selects then
			return
		end
		table.insert(layoutConns, container:GetPropertyChangedSignal("AbsolutePosition"):Connect(retryFocus))
		table.insert(layoutConns, container:GetPropertyChangedSignal("AbsoluteSize"):Connect(retryFocus))
		table.insert(layoutConns, container.DescendantAdded:Connect(retryFocus))
		local current: Instance? = container.Parent
		while current ~= nil and not current:IsA("LayerCollector") do
			if current:IsA("GuiObject") and (current.ClipsDescendants or current:IsA("CanvasGroup")) then
				table.insert(layoutConns, current:GetPropertyChangedSignal("AbsolutePosition"):Connect(retryFocus))
				table.insert(layoutConns, current:GetPropertyChangedSignal("AbsoluteSize"):Connect(retryFocus))
			end
			current = current.Parent
		end
	end
	ensureMounting = function()
		if mounting ~= nil or destroyed or not selects or (isMounted(container) and not pendingFocus) then
			return
		end
		const function checkMount()
			if pendingFocus then
				clearLayout()
				focus()
			elseif isMounted(container) then
				releaseMounting()
			end
		end
		mounting = container.AncestryChanged:Connect(checkMount)
		Flux.withOwner(nil, function()
			const node = Visible.new(container)
			visNode = node
			visUnlisten = Flux.listen(node, function(shown: boolean)
				if shown then
					checkMount()
				end
			end)
		end)
	end
	ensureMounting()

	if opts.autoFocus == true or (opts.autoFocus == nil and Flux.Responsive.input:peek() == "gamepad") then
		focus()
	end

	local stopDestroying: (() -> ())? = nil
	const function destroy(_self: any?)
		if destroyed then
			return
		end
		destroyed = true
		activeScopes[destroy] = nil
		pendingFocus = false
		releaseMounting()
		if stopDestroying then
			const stop = stopDestroying
			stopDestroying = nil
			stop()
		end
		pcall(function()
			container.SelectionGroup = wasGroup
			for property, behavior in wasBehavior do
				directions[property] = behavior
			end
		end)
		if opts.restore ~= false and selects then
			const selected = GuiService.SelectedObject
			const inputKind = Flux.Responsive.input:peek()
			if selected ~= nil then
				if inScope(selected) then
					if inputKind == "touch" then
						GuiService.SelectedObject = nil
					else
						GuiService.SelectedObject = if previous and selectable(previous) then previous else nil
					end
				end
			elseif inputKind == "gamepad" then
				GuiService.SelectedObject = if previous and selectable(previous) then previous else nil
			end
		end
	end

	if Testing.isTracking() then
		activeScopes[destroy] = true
	end
	stopDestroying = Handles.onDestroying(container, destroy)
	if Flux.getOwner() then
		Flux.cleanup(destroy)
	end

	return table.freeze({ focus = focus, Destroy = destroy })
end

const function reset()
	for destroy in table.clone(activeScopes) do
		destroy()
	end
	table.clear(activeScopes)
	if blankFrame ~= nil then
		blankFrame:Destroy()
		blankFrame = nil
	end
end

Testing.register("FocusScope", {
	reset = reset,
	tracked = function(): number
		local n = 0
		for _ in activeScopes do
			n += 1
		end
		return n
	end,
})

return table.freeze({
	--[[
	Creates a `FocusScope` managing `SelectionGroup` and `GuiService.SelectedObject` for `container`.

	[Open Documentation](https://flux.kohl.gg/api/FocusScope#new)
	]]
	new = focusScope,
	--[[
	Returns a shared transparent `Frame` suitable for `GuiObject.SelectionImageObject` when drawing custom focus rings.

	[Open Documentation](https://flux.kohl.gg/api/FocusScope#blankselectionimage)
	]]
	blankSelectionImage = blankSelectionImage,
})
