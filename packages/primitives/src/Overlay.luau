--!strict
--!optimize 2
--[[
Global overlay coordinator: tracks open modal surfaces and overlay groups, hides `CoreGui` touch controls while modals
are open, tracks open floats so modals or newer floats can dismiss older ones, and retires transient exit watches.

```luau
Overlay.modal(isOpen, dialogSurface, {
	close = function() isOpen:set(false) end,
	anchor = openButton,
})
```

[Open Documentation](https://flux.kohl.gg/guide/packages/primitives)
]]

const CoreGui = require("./CoreGui")
const DismissableLayer = require("./DismissableLayer")
const Flux = require("./Flux")
const Testing = require("./Testing")

const rawWarn: (string) -> () = (warn :: any) or print
local warnFn: (string) -> () = rawWarn

--[[
Handle returned by `Overlay.group()` for coordinating and dismissing a set of related overlays together.

[Open Documentation](https://flux.kohl.gg/api/Overlay#group)
]]
export type Group = {
	--[[
	Invokes each grouped overlay's close callback, newest first.

	[Open Documentation](https://flux.kohl.gg/api/Overlay#group)
	]]
	read closeAll: () -> (),
	--[[
	Returns the number of overlays currently registered in the group.

	[Open Documentation](https://flux.kohl.gg/api/Overlay#group)
	]]
	read count: () -> number,
}

--[[
Configuration passed to `Overlay.modal`.

[Open Documentation](https://flux.kohl.gg/api/Overlay#modaloptions)
]]
export type ModalOptions = {
	--[[
	Callback invoked on outside press, Escape, gamepad B, or `group.closeAll()` (receives the dismiss reason or
	`"group"`).

	[Open Documentation](https://flux.kohl.gg/api/Overlay#modaloptions)
	]]
	close: ((reason: (DismissableLayer.Reason | "group")?) -> ())?,
	--[[
	Alias for `close` matching `DismissableLayer.Options.onDismiss` (invoked on outside press, Escape, or gamepad B).

	[Open Documentation](https://flux.kohl.gg/api/Overlay#modaloptions)
	]]
	onDismiss: ((reason: DismissableLayer.Reason) -> ())?,
	--[[
	Whether Escape, gamepad B, and outside clicks may dismiss the modal (`true` by default; may be reactive). When
	`false`, the modal still holds its place on the layer stack.

	[Open Documentation](https://flux.kohl.gg/api/Overlay#modaloptions)
	]]
	dismissable: Flux.Reactive<boolean>?,
	--[[
	Whether an outside pointer press dismisses the modal (`true` by default; may be reactive).

	[Open Documentation](https://flux.kohl.gg/api/Overlay#modaloptions)
	]]
	outsidePress: Flux.Reactive<boolean>?,
	--[[
	Escape and gamepad B policy (`true` by default, `"gamepad"` for gamepad B only, or `false`; may be reactive).

	[Open Documentation](https://flux.kohl.gg/api/Overlay#modaloptions)
	]]
	escape: Flux.Reactive<boolean | "gamepad">?,
	--[[
	Extra `GuiObject` region(s) treated as inside the modal surface for outside-press checks.

	[Open Documentation](https://flux.kohl.gg/api/Overlay#modaloptions)
	]]
	inside: (GuiObject | { GuiObject })?,
	--[[
	Trigger/anchor `GuiObject`(s) excluded from outside-press dismissal.

	[Open Documentation](https://flux.kohl.gg/api/Overlay#modaloptions)
	]]
	anchor: (GuiObject | { GuiObject })?,
	--[[
	Whether outside pointer events pass through (`false` by default for modals, mounting a `DismissCatcher`; may be
	reactive).

	[Open Documentation](https://flux.kohl.gg/api/Overlay#modaloptions)
	]]
	passThrough: Flux.Reactive<boolean>?,
	--[[
	Sets `surface.Active = true` while open so clicks do not leak through (`true` by default).

	[Open Documentation](https://flux.kohl.gg/api/Overlay#modaloptions)
	]]
	blockPointer: boolean?,
	--[[
	Gamepad `Focus.scope` configuration (`true` / `{ ready = options.ready }` by default; pass `false` to disable or a
	`DismissableLayer.Focus` descriptor).

	[Open Documentation](https://flux.kohl.gg/api/Overlay#modaloptions)
	]]
	focus: (boolean | DismissableLayer.Focus)?,
	--[[
	Group to join while open (defaults to `Overlay.currentGroup()`).

	[Open Documentation](https://flux.kohl.gg/api/Overlay#modaloptions)
	]]
	group: Group?,
	--[[
	Open stamp (`Overlay.openStamp()`); closes only floats opened before this stamp.

	[Open Documentation](https://flux.kohl.gg/api/Overlay#modaloptions)
	]]
	opened: number?,
	--[[
	Shorthand reactive gate controlling when gamepad focus enters the modal surface.

	[Open Documentation](https://flux.kohl.gg/api/Overlay#modaloptions)
	]]
	ready: Flux.Reactive<boolean>?,
}

--[[
Options accepted by `Overlay.float`.

[Open Documentation](https://flux.kohl.gg/api/Overlay#floatoptions)
]]
export type FloatOptions = {
	-- Marks the float as a tooltip, which `Overlay.closeFloats` can close on its own (`false` by default).
	tooltip: boolean?,
	-- Open stamp (`Overlay.openStamp()`), taken when the float registers by default.
	opened: number?,
}

--[[
Options accepted by `Overlay.closeFloats`.

[Open Documentation](https://flux.kohl.gg/api/Overlay#closefloatsoptions)
]]
export type CloseFloatsOptions = {
	-- Closes only floats registered with `tooltip = true` (`false` by default).
	tooltipsOnly: boolean?,
	-- Open stamp (`Overlay.openStamp()`): floats opened after it stay open.
	opened: number?,
}

--- @ignore
type Member = { close: () -> () }
--- @ignore
type Float = { owner: () -> Instance?, close: () -> (), tooltip: boolean, opened: number }

const Overlay = {}

const groupContext = Flux.context(nil :: Group?)
const groupMembers: { [Group]: { Member } } = setmetatable({}, { __mode = "k" }) :: any

const modalSurfaces = Flux.withOwner(nil, function(): Flux.State<{ GuiObject }>
	return Flux.signal({} :: { GuiObject })
end)
--[[
Read-only boolean node that is `true` while at least one modal surface is open.

[Open Documentation](https://flux.kohl.gg/api/Overlay#modalopen)
]]
Overlay.modalOpen = Flux.withOwner(nil, function(): Flux.Node<boolean>
	return Flux.computed(function(): boolean
		return #modalSurfaces:get() > 0
	end)
end) :: Flux.Node<boolean>

--[[
Read-only node holding the topmost currently open modal `GuiObject`, or `nil` when none are open.

[Open Documentation](https://flux.kohl.gg/api/Overlay#foremostmodal)
]]
Overlay.foremostModal = Flux.withOwner(nil, function(): Flux.Node<GuiObject?>
	return Flux.computed(function(): GuiObject?
		const surfaces = modalSurfaces:get()
		return surfaces[#surfaces]
	end)
end) :: Flux.Node<GuiObject?>

const floats: { Float } = {}
const modalReleases: { () -> () } = {}
local opens = 0

--[[
Returns a monotonically increasing open stamp so same-frame overlays close older floats without dismissing newer ones.

[Open Documentation](https://flux.kohl.gg/api/Overlay#openstamp)
]]
function Overlay.openStamp(): number
	opens += 1
	return opens
end

--[[
Creates an overlay `Group` whose registered members close together newest-first when `closeAll()` runs.

[Open Documentation](https://flux.kohl.gg/api/Overlay#group-1)
]]
function Overlay.group(): Group
	const list: { Member } = {}
	const group: Group = table.freeze({
		closeAll = function()
			const open = table.clone(list)
			for index = #open, 1, -1 do
				const ok, problem = pcall(open[index].close)
				if not ok then
					warnFn(`[FluxPrimitives] Overlay couldn't close a grouped overlay: {problem}`)
				end
			end
		end,
		count = function(): number
			return #list
		end,
	})
	groupMembers[group] = list
	return group
end

--[[
Sets `group` as the active overlay group context for the duration of `fn()`.

[Open Documentation](https://flux.kohl.gg/api/Overlay#providegroup)
]]
function Overlay.provideGroup<R>(group: Group, fn: () -> R): R
	return groupContext:provide(group, fn)
end

--[[
Returns the active overlay `Group` from `Overlay.provideGroup`, or `nil` when none is provided.

[Open Documentation](https://flux.kohl.gg/api/Overlay#currentgroup)
]]
function Overlay.currentGroup(): Group?
	return groupContext:get()
end

--[[
Registers `close` in `group` (defaulting to `Overlay.currentGroup()`) and returns a leave callback (also cleaned up
with the caller's scope if present).

[Open Documentation](https://flux.kohl.gg/api/Overlay#joingroup)
]]
function Overlay.joinGroup(close: () -> (), group: Group?): () -> ()
	const target = group or groupContext:get()
	const list = if target ~= nil then groupMembers[target] else nil
	if list == nil then
		return function() end
	end
	const member: Member = { close = close }
	table.insert(list, member)
	local joined = true
	const function leave()
		if not joined then
			return
		end
		joined = false
		const index = table.find(list, member)
		if index ~= nil then
			table.remove(list, index)
		end
	end
	if Flux.getOwner() ~= nil then
		Flux.cleanup(leave)
	end
	return leave
end

--[[
Runs `fn` once, deferred by one frame, after `element` has held a non-nil value and returned to `nil`. Returns an
idempotent cancel callback (also cleaned up with the caller's scope if present).

[Open Documentation](https://flux.kohl.gg/api/Overlay#whengone)
]]
function Overlay.whenGone<T>(element: Flux.Node<T>, fn: () -> ()): () -> ()
	const runFn = Flux.bindContext(fn)
	const slot = Flux.withOwner(nil, Flux.Clock.slot)
	local shown = false
	local fired = false
	local ended = false
	local watch: Flux.Node<nil>? = nil

	const function cancel()
		if ended then
			return
		end
		ended = true
		slot:cancel()
		if watch ~= nil then
			const w = watch
			watch = nil
			w:Destroy()
		end
	end

	watch = Flux.withOwner(nil, function(): Flux.Node<nil>
		return Flux.effect(function()
			if ended then
				return
			end
			if element:get() ~= nil then
				shown = true
				fired = false
				slot:cancel()
			elseif shown and not fired then
				fired = true
				slot:defer(function()
					if ended or element:peek() ~= nil then
						fired = false
						return
					end
					cancel()
					runFn()
				end)
			end
		end)
	end)

	if Flux.getOwner() ~= nil then
		Flux.cleanup(cancel)
	end
	return cancel
end

--[[
Registers `surface` as an open modal until the returned release callback runs (hiding Roblox's CoreGui touch controls
while any modal is counted). Also releases when the active scope is destroyed.

[Open Documentation](https://flux.kohl.gg/api/Overlay#countmodal)
]]
function Overlay.countModal(surface: GuiObject): () -> ()
	const surfaces = table.clone(modalSurfaces:peek())
	table.insert(surfaces, surface)
	modalSurfaces:set(surfaces)
	const holdTouch = Flux.withOwner(nil, function(): () -> ()
		return CoreGui.hide({ touchControls = true })
	end)
	local counted = true
	const function release()
		if counted then
			counted = false
			const remaining = table.clone(modalSurfaces:peek())
			const index = table.find(remaining, surface)
			if index then
				table.remove(remaining, index)
			end
			modalSurfaces:set(remaining)
			holdTouch()
		end
	end
	if Flux.getOwner() ~= nil then
		Flux.cleanup(release)
	end
	return release
end

--[[
Keeps `attach()` active whenever `open` evaluates to `true`, invoking its returned release callback when `open` turns
`false` or the owning scope disposes. Re-attaches automatically if `open` turns `true` again before disposal.

[Open Documentation](https://flux.kohl.gg/api/Overlay#hold)
]]
function Overlay.hold(open: Flux.Reactive<boolean>, attach: () -> () -> ()): () -> ()
	const boundAttach = Flux.bindContext(attach)
	local release: (() -> ())? = nil
	local watch: Flux.Node<nil>? = nil
	local disposed = false
	const function detach()
		const pending = release
		release = nil
		if pending then
			pending()
		end
	end
	const function runAttach(): () -> ()
		local innerRelease: (() -> ())? = nil
		local scope: Flux.Scope? = nil
		local freed = false
		const function releaseAll()
			if freed then
				return
			end
			freed = true
			const pending = innerRelease
			innerRelease = nil
			if pending then
				pending()
			end
			const owned = scope
			scope = nil
			if owned then
				owned:Destroy()
			end
		end
		const created = Flux.withOwner(nil, function(): Flux.Scope
			return Flux.scope(function()
				innerRelease = boundAttach()
			end)
		end)
		scope = created
		if freed then
			scope = nil
			created:Destroy()
		end
		return releaseAll
	end
	const function sync()
		if disposed then
			return
		end
		if Flux.read(open) ~= true then
			detach()
		elseif release == nil then
			const nextRelease = Flux.untrack(runAttach)
			if disposed or Flux.raw(open) ~= true then
				nextRelease()
			else
				release = nextRelease
			end
		end
	end
	const function finish()
		if disposed then
			return
		end
		disposed = true
		if watch ~= nil then
			const w = watch
			watch = nil
			Flux.dispose(w)
		end
		detach()
	end
	if Flux.raw(open) == true then
		const nextRelease = Flux.untrack(runAttach)
		if disposed or Flux.raw(open) ~= true then
			nextRelease()
		else
			release = nextRelease
		end
	end
	watch = Flux.withOwner(nil, function(): Flux.Node<nil>
		return Flux.effect(sync)
	end)
	if disposed and watch ~= nil then
		const w = watch
		watch = nil
		Flux.dispose(w)
	end
	if Flux.getOwner() ~= nil then
		Flux.cleanup(finish)
	end
	return finish
end

--[[
Registers an open float with an `owner()` lookup and a `close` callback, and returns an unregister callback that also runs
with the caller's scope if there is one.

[Open Documentation](https://flux.kohl.gg/api/Overlay#float)
]]
function Overlay.float(owner: () -> Instance?, close: () -> (), options: FloatOptions?): () -> ()
	const opts: FloatOptions = options or {}
	const entry: Float = {
		owner = owner,
		close = close,
		tooltip = opts.tooltip == true,
		opened = opts.opened or Overlay.openStamp(),
	}
	table.insert(floats, entry)
	local active = true
	const function unfloat()
		if not active then
			return
		end
		active = false
		const index = table.find(floats, entry)
		if index ~= nil then
			table.remove(floats, index)
		end
	end
	if Flux.getOwner() ~= nil then
		Flux.cleanup(unfloat)
	end
	return unfloat
end

--[[
Closes open floats whose owner is `nil` or outside `over`.

[Open Documentation](https://flux.kohl.gg/api/Overlay#closefloats)
]]
function Overlay.closeFloats(over: GuiObject, options: CloseFloatsOptions?)
	const opts: CloseFloatsOptions = options or {}
	const tooltipsOnly, opened = opts.tooltipsOnly, opts.opened
	for _, entry in table.clone(floats) do
		if table.find(floats, entry) == nil then
			continue
		end
		if tooltipsOnly and not entry.tooltip then
			continue
		end
		if opened and entry.opened > opened then
			continue
		end
		const owner = entry.owner()
		const descendant = owner ~= nil
			and type((owner :: any).IsDescendantOf) == "function"
			and owner:IsDescendantOf(over)
		if owner == nil or not (owner == over or descendant) then
			const ok, problem = pcall(entry.close)
			if not ok then
				warnFn(`[FluxPrimitives] Overlay couldn't close a floating overlay: {problem}`)
			end
		end
	end
end

const function resolveFocusOption(
	focusOpt: (boolean | DismissableLayer.Focus)?,
	ready: Flux.Reactive<boolean>?
): (boolean | DismissableLayer.Focus)?
	if focusOpt == false then
		return false
	end
	if type(focusOpt) == "table" then
		if focusOpt.ready == nil and ready ~= nil then
			const merged = table.clone(focusOpt)
			merged.ready = ready
			return merged
		end
		return focusOpt
	end
	return { ready = ready }
end

--[[
Coordinates a modal `surface` while `open` is `true`: closes older floats, pushes a `DismissableLayer` with focus
management and outside-click/Escape handling, joins the active or provided `Overlay.Group`, and increments
`Overlay.countModal`.

[Open Documentation](https://flux.kohl.gg/api/Overlay#modal)
]]
function Overlay.modal(open: Flux.Reactive<boolean>, surface: GuiObject, options: ModalOptions): () -> ()
	const closeFn = options.close
	const onDismissFn = options.onDismiss
	const rawDismissable = options.dismissable
	const rawOutside = options.outsidePress
	const rawEscape = options.escape
	const rawPassThrough = options.passThrough
	const focusOpt = resolveFocusOption(options.focus, options.ready)

	const function canDismiss(): boolean
		return rawDismissable == nil or Flux.read(rawDismissable) ~= false
	end

	const outsideOpt: Flux.Reactive<boolean> = if Flux.isReactive(rawDismissable) or Flux.isReactive(rawOutside)
		then function(): boolean
			return canDismiss() and (rawOutside == nil or Flux.read(rawOutside) ~= false)
		end
		else (rawDismissable ~= false and rawOutside ~= false)

	const escapeOpt: Flux.Reactive<boolean | "gamepad"> = if Flux.isReactive(rawDismissable)
			or Flux.isReactive(rawEscape)
		then function(): boolean | "gamepad"
			if not canDismiss() then
				return false
			end
			const e = if rawEscape ~= nil then Flux.read(rawEscape) else true
			return if e == nil then true else e
		end
		else if rawDismissable == false
			then false
			elseif rawEscape ~= nil then rawEscape :: boolean | "gamepad"
			else true

	const passThroughOpt: Flux.Reactive<boolean> = if rawPassThrough ~= nil then rawPassThrough else false

	const function dismissWithReason(reason: DismissableLayer.Reason)
		if not Flux.untrack(canDismiss) then
			return
		end
		if onDismissFn ~= nil then
			onDismissFn(reason)
		end
		if closeFn ~= nil then
			closeFn(reason)
		end
	end

	const function closeFromGroup()
		if closeFn ~= nil then
			closeFn("group")
		elseif onDismissFn ~= nil then
			onDismissFn("escape")
		end
	end

	return Overlay.hold(open, function(): () -> ()
		Overlay.closeFloats(surface, { opened = options.opened })
		const layer = DismissableLayer.new(surface, {
			onDismiss = dismissWithReason,
			outsidePress = outsideOpt,
			escape = escapeOpt,
			inside = options.inside,
			anchor = options.anchor,
			passThrough = passThroughOpt,
			blockPointer = options.blockPointer,
			focus = focusOpt,
		})
		const leave = Overlay.joinGroup(closeFromGroup, options.group)
		const uncount = Overlay.countModal(surface)
		const function release()
			const idx = table.find(modalReleases, release)
			if idx ~= nil then
				table.remove(modalReleases, idx)
			end
			uncount()
			leave()
			layer:Destroy()
		end
		table.insert(modalReleases, release)
		return release
	end)
end

Testing.register("Overlay", {
	setWarn = function(fn: ((string) -> ())?)
		warnFn = fn or rawWarn
	end,
	reset = function()
		warnFn = rawWarn
		for _, release in table.clone(modalReleases) do
			release()
		end
		table.clear(modalReleases)
		modalSurfaces:set({})
		table.clear(floats)
		opens = 0
	end,
})

return table.freeze(Overlay)
