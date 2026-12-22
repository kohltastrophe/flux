--!strict
--[[
	Flux entry point for FluxPrimitives. In Roblox, Flux resolves from an embedded `Core` child when packaged standalone,
	pesde `roblox_packages`, or a sibling `Flux` module (Wally `_Index`, `.pesde` sibling, or Rojo).
	Headless Luau loads `Flux` via `.luaurc`.

	Leave the Roblox branch typed as `Core`: a `typeof(require(...))` cast there turns the module into `any`, which
	`test/types/fail/Shim.luau` catches.
]]

const WAIT_TIMEOUT = 5

const function isModuleScript(inst: any): boolean
	if inst == nil then
		return false
	end
	const ok, res = pcall(function(): boolean
		return inst:IsA("ModuleScript")
	end)
	return ok and res == true
end

const function findFlux(container: any): any
	if container == nil then
		return nil
	end
	const direct = container:FindFirstChild("Flux") or container:FindFirstChild("flux")
	if isModuleScript(direct) then
		return direct
	end
	if direct == nil then
		return nil
	end
	for _, child in container:GetChildren() do
		const name = child.Name
		if (name == "Flux" or name == "flux") and isModuleScript(child) then
			return child
		end
	end
	return nil
end

const function isPesdeLayout(container: any): boolean
	local current = container
	while current ~= nil and current ~= game do
		const okName, name = pcall(function(): any
			return current.Name
		end)
		if okName and (name == ".pesde" or name == "roblox_packages") then
			return true
		end
		const okParent, nextParent = pcall(function(): any
			return current.Parent
		end)
		current = if okParent then nextParent else nil
	end
	return false
end

const function waitForFlux(containers: { any }, watchPesdeFolder: boolean): any
	for _, container in containers do
		const found = findFlux(container)
		if found ~= nil then
			return found
		end
	end
	const taskLib: any = task
	if taskLib == nil then
		return nil
	end
	const thread = coroutine.running()
	const conns: { any } = {}
	const watched: { [any]: boolean } = {}
	local resolved: any = nil
	local resumed = false
	const function disconnectAll()
		for _, conn in conns do
			conn:Disconnect()
		end
		table.clear(conns)
		table.clear(watched)
	end
	const function finish(match: any)
		if resumed then
			return
		end
		resumed = true
		resolved = match
		disconnectAll()
		taskLib.spawn(thread)
	end
	const function watchContainer(container: any, allowNestedPackages: boolean)
		if watched[container] then
			return
		end
		const sig: any = container.ChildAdded
		if sig == nil then
			return
		end
		watched[container] = true
		const conn: any = sig:Connect(function(child: any)
			if child == nil then
				return
			end
			const name = child.Name
			if (name == "Flux" or name == "flux") and isModuleScript(child) then
				finish(child)
			elseif allowNestedPackages and name == "roblox_packages" then
				const nested = findFlux(child)
				if nested ~= nil then
					finish(nested)
				else
					watchContainer(child, false)
					const nestedAfter = findFlux(child)
					if nestedAfter ~= nil then
						finish(nestedAfter)
					end
				end
			end
		end)
		table.insert(conns, conn)
	end
	for _, container in containers do
		watchContainer(container, watchPesdeFolder)
	end
	for _, container in containers do
		const found = findFlux(container)
		if found ~= nil then
			resumed = true
			disconnectAll()
			return found
		end
		if watchPesdeFolder then
			const nestedFolder = container:FindFirstChild("roblox_packages")
			if nestedFolder ~= nil then
				const nested = findFlux(nestedFolder)
				if nested ~= nil then
					resumed = true
					disconnectAll()
					return nested
				end
				watchContainer(nestedFolder, false)
				const nestedAfter = findFlux(nestedFolder)
				if nestedAfter ~= nil then
					resumed = true
					disconnectAll()
					return nestedAfter
				end
			end
		end
	end
	if #conns == 0 then
		return nil
	end
	const timer = taskLib.delay(WAIT_TIMEOUT, function()
		finish(nil)
	end)
	coroutine.yield()
	if resolved ~= nil then
		pcall(taskLib.cancel, timer)
	end
	return resolved
end

if game ~= nil then
	const core = (script :: any):FindFirstChild("Core")
	if core ~= nil then
		return (require :: any)(core) :: Core
	end
	const scriptParent: any = (script :: any).Parent
	const parent: any = if scriptParent ~= nil then scriptParent.Parent else nil
	const robloxPackages: any = if parent ~= nil then parent:FindFirstChild("roblox_packages") else nil
	const nestedParent: any = if parent ~= nil then parent.Parent else nil
	const pesde = isPesdeLayout(parent)
	local found = findFlux(parent) or findFlux(robloxPackages) or findFlux(nestedParent)
	if found == nil then
		if parent == nil then
			error("FluxPrimitives: unable to locate Flux (no Core child and script.Parent.Parent is nil)", 2)
		end
		const waitTargets: { any } = { parent }
		if pesde and robloxPackages ~= nil then
			table.insert(waitTargets, 1, robloxPackages)
		end
		if nestedParent ~= nil and nestedParent ~= game then
			table.insert(waitTargets, nestedParent)
		end
		found = waitForFlux(waitTargets, pesde and robloxPackages == nil)
		if found == nil then
			error("FluxPrimitives: unable to locate Flux module within parent containers", 2)
		end
	end
	return (require :: any)(found) :: Core
end

const Flux = require("@flux")
type Core = typeof(Flux)

export type Datatypes = Flux.Datatypes
export type Node<T> = Flux.Node<T>
export type Reactive<T> = Flux.Reactive<T>
export type Model<T> = Flux.Model<T>
export type PropValue<T> = Flux.PropValue<T>
export type Otherwise = Flux.Otherwise
export type State<T> = Flux.State<T>
export type Signal<T> = Flux.Signal<T>
export type Unwrap<T> = Flux.Unwrap<T>
export type Owner = Flux.Owner
export type Cleanable = Flux.Cleanable
export type Spring<T> = Flux.Spring<T>
export type Tween<T> = Flux.Tween<T>
export type TweenConfig = Flux.TweenConfig
export type ClockPhase = Flux.ClockPhase
export type Async<T> = Flux.Async<T>
export type AsyncState = Flux.AsyncState
export type Context<T> = Flux.Context<T>
export type Selector<K> = Flux.Selector<K>
export type SyncSignal<T = unknown> = Flux.SyncSignal<T>
export type SyncWriteScope = Flux.SyncWriteScope
export type SyncValidator<T> = Flux.SyncValidator<T>
export type SyncNamespace = Flux.SyncNamespace
export type Scope = Flux.Scope
export type Here = Flux.Here
export type ClockSlot = Flux.ClockSlot
export type ScaleMode = Flux.ScaleMode
export type Breakpoint = Flux.Breakpoint
export type Breakpoints = Flux.Breakpoints
export type ResponsiveConfig = Flux.ResponsiveConfig
export type ResponsivePartialConfig = Flux.ResponsivePartialConfig
export type Input = Flux.Input
export type Platform = Flux.Platform
export type TextSize = Flux.TextSize
export type DisplaySize = Flux.DisplaySize
export type Length = Flux.Length
export type ReactiveLength = Flux.ReactiveLength
export type Insets = Flux.Insets
export type Align = Flux.Align
export type FlexAlign = Flux.FlexAlign
export type LineAlign = Flux.LineAlign
export type Direction = Flux.Direction
export type FlexMode = Flux.FlexMode
export type FlexConfig = Flux.FlexConfig
export type PaddingSides = Flux.PaddingSides
export type CornerSides = Flux.CornerSides
export type StrokeConfig = Flux.StrokeConfig
export type ListConfig = Flux.ListConfig
export type GridConfig = Flux.GridConfig
export type GradientConfig = Flux.GradientConfig
export type SizeConstraintConfig = Flux.SizeConstraintConfig
export type TextSizeConstraintConfig = Flux.TextSizeConstraintConfig
export type ShadowConfig = Flux.ShadowConfig
export type Props<ClassName, Extra = {}> = Flux.Props<ClassName, Extra>
export type Merge<Base, Extra> = Flux.Merge<Base, Extra>
export type Child = Flux.Child
export type Children = Flux.Children
export type Component<P, I = Instance> = Flux.Component<P, I>
export type Partial<T> = Flux.Partial<T>
export type Pick<T, G> = Flux.Pick<T, G>
export type Omit<T, G> = Flux.Omit<T, G>
export type Portal = Flux.Portal
export type Directive = Flux.Directive
export type DefaultProp<T> = Flux.DefaultProp<T>

-- Exact type of the `Flux` module table (`typeof(Flux)`), including its `__call` metatable.
export type Namespace = Flux.Namespace

return Flux
