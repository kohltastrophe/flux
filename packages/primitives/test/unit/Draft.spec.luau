--!nonstrict
local Helpers
if game ~= nil then
	Helpers =
		require(game:GetService("ReplicatedStorage"):WaitForChild("FluxPrimitives.unit"):WaitForChild("Helpers")) :: any
else
	Helpers = require("./Helpers")
end

const Flux = Helpers.Flux
const Draft = Helpers.FluxPrimitives.Draft

const test = Helpers.test
const expect = Helpers.expect

test("draft · formats value, tracks dirty editing, holds focus and commits or resets", function()
	const scope, state = Flux.scope(function()
		const value = Flux.signal(60)
		const inputs = {}
		const commits = {}
		local keepOnInvalid = false
		const draft = Draft.new({
			format = function(): string
				return `{value:get()}s`
			end,
			input = function(text: string)
				table.insert(inputs, text)
				const parsed = tonumber((string.match(text, "^(%d+)s?$")))
				if parsed then
					value:set(parsed)
				end
			end,
			commit = function(text: string, typed: boolean): boolean?
				table.insert(commits, { text = text, typed = typed })
				if keepOnInvalid and text == "bad" then
					return true
				end
				return nil
			end,
			holds = function(text: string): boolean
				return text == "1m" and value:peek() == 60
			end,
		})
		return {
			value = value,
			inputs = inputs,
			commits = commits,
			draft = draft,
			setKeep = function(v: boolean)
				keepOnInvalid = v
			end,
		}
	end)

	const draft = state.draft
	expect.eq(draft.text:get(), "60s")
	expect.eq(draft.editing:get(), false, "clean initially")

	state.value:set(90)
	Flux.flush()
	expect.eq(draft.text:get(), "90s")
	expect.eq(draft.editing:get(), false)

	draft.focus()
	draft.set("120")
	Flux.flush()
	expect.eq(state.inputs, { "120" })
	expect.eq(state.value:get(), 120)
	expect.eq(draft.text:get(), "120")
	expect.eq(draft.editing:get(), true, "dirty while typed text differs from canonical format")

	state.value:set(45)
	Flux.flush()
	expect.eq(draft.text:get(), "120", "focus holds typed text across external updates")

	draft.commit()
	Flux.flush()
	expect.eq(state.commits[1], { text = "120", typed = true })
	expect.eq(draft.text:get(), "45s")
	expect.eq(draft.editing:get(), false)
	draft.set("75")
	Flux.flush()
	expect.eq(draft.text:get(), "75s", "unfocused edit snaps to canonical format")

	state.setKeep(true)
	draft.focus()
	draft.set("bad")
	draft.commit()
	Flux.flush()
	expect.eq(draft.text:get(), "bad", "kept invalid text after commit returned true")
	expect.eq(draft.editing:get(), true)
	draft.reset()
	expect.eq(draft.text:get(), "75s", "reset restores formatted value")
	expect.eq(draft.editing:get(), false)

	draft.set("bad")
	Flux.flush()
	expect.eq(draft.text:get(), "bad", "unfocused edit keeps text until commit, reset, or value change")
	expect.eq(draft.editing:get(), true)

	state.value:set(60)
	Flux.flush()
	expect.eq(draft.text:get(), "60s", "value change replaces unfocused dirty text with canonical format")
	expect.eq(draft.editing:get(), false)
	draft.set("1m")
	Flux.flush()
	expect.eq(draft.text:get(), "1m", "holds keeps equivalent user text when unfocused")

	draft.reset()
	draft.commit()
	expect.eq(state.commits[#state.commits], { text = "60s", typed = false })

	draft:Destroy()
	draft:Destroy()
	state.value:set(120)
	Flux.flush()
	expect.eq(draft.text:peek(), nil, "Destroy disposes text signal")
	expect.eq(draft.editing:peek(), nil, "Destroy disposes editing node")

	scope:Destroy()
end)
