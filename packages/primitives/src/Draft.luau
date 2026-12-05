--!strict
--[[
Draft text controller for fields that edit a formatted value through text (numbers, durations, dates, hex codes).
Displays the formatted value until typed into, keeps typed text while focused, and commits on blur or Enter.

```luau
TextField.new { value = draft.text, onValueChange = draft.set, onFocus = draft.focus, onBlur = draft.commit }
```

[Open Documentation](https://flux.kohl.gg/guide/packages/primitives)
]]

const Flux = require("./Flux")

--[[
Configuration options accepted by `Draft.new`.

[Open Documentation](https://flux.kohl.gg/api/Draft#options)
]]
export type Options = {
	-- Formatted text representation read reactively so the field follows external value changes.
	format: () -> string,
	-- Called on each edit with the typed text to update the underlying value eagerly when valid.
	input: ((text: string) -> ())?,
	-- Called on blur or Enter; return `true` to keep the typed text on screen until the value changes.
	commit: ((text: string, typed: boolean) -> boolean?)?,
	-- Returns `true` while typed text still matches the underlying value (e.g. `"90m"` for `5400` seconds).
	holds: ((text: string) -> boolean)?,
}

--[[
Draft text handle returned by `Draft.new`.

[Open Documentation](https://flux.kohl.gg/api/Draft#draft-1)
]]
export type Draft = {
	--[[
	Reactive node holding the text currently displayed by the field.

	[Open Documentation](https://flux.kohl.gg/api/Draft#draft-1)
	]]
	read text: Flux.Node<string>,
	--[[
	Reactive boolean node that is `true` while `text` differs from the formatted value.

	[Open Documentation](https://flux.kohl.gg/api/Draft#draft-1)
	]]
	read editing: Flux.Node<boolean>,
	--[[
	Updates `text` to the typed string and forwards it to `options.input`.

	[Open Documentation](https://flux.kohl.gg/api/Draft#draft-1)
	]]
	read set: (text: string) -> (),
	--[[
	Marks the field as focused so external value updates do not overwrite typed text.

	[Open Documentation](https://flux.kohl.gg/api/Draft#draft-1)
	]]
	read focus: () -> (),
	--[[
	Clears focus, passes `(text, typed)` to `options.commit`, and resets `text` unless `commit` returns `true`.

	[Open Documentation](https://flux.kohl.gg/api/Draft#draft-1)
	]]
	read commit: () -> (),
	--[[
	Resets `text` back to the current formatted value.

	[Open Documentation](https://flux.kohl.gg/api/Draft#draft-1)
	]]
	read reset: () -> (),
	--[[
	Stops tracking `options.format` and disposes the draft's reactive nodes.

	[Open Documentation](https://flux.kohl.gg/api/Draft#draft-1)
	]]
	read Destroy: (self: unknown) -> (),
}

const Draft = {}

const function build(options: Options): Draft
	const formatted = Flux.computed(function(): string
		return options.format()
	end)
	const text = Flux.signal(formatted:peek())
	local focused = false
	local destroyed = false

	-- The value moved: show it, unless the field is focused or the text still says it.
	const watch = Flux.effect(function()
		const value = formatted:get()
		const current = text:peek()
		if focused or current == value then
			return
		end
		const holds = options.holds
		if holds == nil or not holds(current) then
			text:set(value)
		end
	end)

	const editing = Flux.computed(function(): boolean
		return text:get() ~= formatted:get()
	end)

	const function reset()
		if destroyed then
			return
		end
		text:set(formatted:peek())
	end

	const function destroy(_self: any?)
		if destroyed then
			return
		end
		destroyed = true
		watch:Destroy()
		editing:Destroy()
		formatted:Destroy()
		text:Destroy()
	end
	if Flux.getOwner() ~= nil then
		Flux.cleanup(destroy)
	end

	return table.freeze({
		text = text :: Flux.Node<string>,
		editing = editing,
		set = function(next: string)
			if destroyed then
				return
			end
			text:set(next)
			if options.input then
				options.input(next)
			end
		end,
		focus = function()
			if destroyed then
				return
			end
			focused = true
		end,
		commit = function()
			if destroyed then
				return
			end
			focused = false
			const current = text:peek()
			const keep = if options.commit then options.commit(current, current ~= formatted:peek()) else nil
			if keep ~= true then
				reset()
			end
		end,
		reset = reset,
		Destroy = destroy,
	})
end

--[[
Creates a `Draft` text controller bound to `options.format`, cleaning up automatically under an active scope.

[Open Documentation](https://flux.kohl.gg/api/Draft#new)
]]
Draft.new = build

return table.freeze(Draft)
