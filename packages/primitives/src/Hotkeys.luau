--!strict
--!optimize 2
--[[
Keyboard and gamepad shortcuts scoped to the screens and components that register them. A binding fires only while its
`when` condition holds and never while the player is typing unless opted in; when active bindings share a combo, the
highest `priority` (then the newest binding) wins.

```luau
Hotkeys.bind("Ctrl+K", openPalette, { description = "Search commands", group = "General" })
```

[Open Documentation](https://flux.kohl.gg/guide/packages/primitives)
]]

const Flux = require("./Flux")
const Handles = require("./Handles")
const Input = require("./Input")
const Internal = require("./Internal")
const LayerHost = require("./LayerHost")
const PluginHost = require("./PluginHost")
const Testing = require("./Testing")

const Enum = Flux.Compat.Enum
const UNKNOWN_KEY: any = if Enum ~= nil and Enum.KeyCode ~= nil then (Enum.KeyCode :: any).Unknown else nil

--[[
Parsed key combination returned by `Hotkeys.parse` and stored on `Binding.combos`.

[Open Documentation](https://flux.kohl.gg/api/Hotkeys#combo)
]]
export type Combo = {
	--[[
	Trigger key name (`Enum.KeyCode` name).

	[Open Documentation](https://flux.kohl.gg/api/Hotkeys#combo)
	]]
	read key: string,
	--[[
	Non-modifier keys that must already be held when `key` is pressed.

	[Open Documentation](https://flux.kohl.gg/api/Hotkeys#combo)
	]]
	read held: { read [number]: string },
	--[[
	Requires Ctrl (`LeftControl` / `RightControl`).

	[Open Documentation](https://flux.kohl.gg/api/Hotkeys#combo)
	]]
	read ctrl: boolean,
	--[[
	Requires Shift (`LeftShift` / `RightShift`).

	[Open Documentation](https://flux.kohl.gg/api/Hotkeys#combo)
	]]
	read shift: boolean,
	--[[
	Requires Alt (`LeftAlt` / `RightAlt`).

	[Open Documentation](https://flux.kohl.gg/api/Hotkeys#combo)
	]]
	read alt: boolean,
	--[[
	Requires Meta / Command / Super.

	[Open Documentation](https://flux.kohl.gg/api/Hotkeys#combo)
	]]
	read meta: boolean,
	--[[
	Matches either Ctrl or Meta.

	[Open Documentation](https://flux.kohl.gg/api/Hotkeys#combo)
	]]
	read mod: boolean,
}

--[[
Configuration passed to `Hotkeys.bind`.

[Open Documentation](https://flux.kohl.gg/api/Hotkeys#options)
]]
export type Options = {
	--[[
	Reactive condition that must evaluate to `true` for the binding to fire.

	[Open Documentation](https://flux.kohl.gg/api/Hotkeys#options)
	]]
	when: Flux.Reactive<boolean>?,
	--[[
	Resolution priority over competing active bindings for the same combo (default `0`; newest wins ties).

	[Open Documentation](https://flux.kohl.gg/api/Hotkeys#options)
	]]
	priority: number?,
	--[[
	Allows the binding to fire even when `gameProcessedEvent` is `true`.

	[Open Documentation](https://flux.kohl.gg/api/Hotkeys#options)
	]]
	processed: boolean?,
	--[[
	Allows the binding to fire while a text box or chat input is focused.

	[Open Documentation](https://flux.kohl.gg/api/Hotkeys#options)
	]]
	typing: boolean?,
	--[[
	Human-readable description included by `Hotkeys.list()` for shortcuts sheets.

	[Open Documentation](https://flux.kohl.gg/api/Hotkeys#options)
	]]
	description: string?,
	--[[
	Optional section group label used when sorting `Hotkeys.list()` entries.

	[Open Documentation](https://flux.kohl.gg/api/Hotkeys#options)
	]]
	group: string?,
	--[[
	Optional `GuiObject` scoping matching to its `PluginGui` host (or the main viewport) while mounted; auto-destroys the
	binding on `target.Destroying`.

	[Open Documentation](https://flux.kohl.gg/api/Hotkeys#options)
	]]
	target: GuiObject?,
}

--[[
Registered shortcut handle returned by `Hotkeys.bind`.

[Open Documentation](https://flux.kohl.gg/api/Hotkeys#binding)
]]
export type Binding = {
	--[[
	Parsed combos registered for this binding.

	[Open Documentation](https://flux.kohl.gg/api/Hotkeys#binding)
	]]
	read combos: { read [number]: Combo },
	--[[
	Unregisters the binding and tears down any associated watchers.

	[Open Documentation](https://flux.kohl.gg/api/Hotkeys#binding)
	]]
	read Destroy: (self: unknown) -> (),
}

--[[
Described shortcut entry returned by `Hotkeys.list()`.

[Open Documentation](https://flux.kohl.gg/api/Hotkeys#entry)
]]
export type Entry = {
	--[[
	Display label formatted by `Hotkeys.label` (for example, `"Ctrl+Shift+O"` or `"Y"`).

	[Open Documentation](https://flux.kohl.gg/api/Hotkeys#entry)
	]]
	label: string,
	--[[
	Canonical combo string formatted by `Hotkeys.format` (for example, `"Ctrl+Shift+O"` or `"ButtonY"`).

	[Open Documentation](https://flux.kohl.gg/api/Hotkeys#entry)
	]]
	combo: string,
	--[[
	Shortcut description provided in `Options.description`.

	[Open Documentation](https://flux.kohl.gg/api/Hotkeys#entry)
	]]
	description: string,
	--[[
	Optional group label provided in `Options.group`.

	[Open Documentation](https://flux.kohl.gg/api/Hotkeys#entry)
	]]
	group: string?,
	--[[
	Whether the binding's `when` condition currently holds.

	[Open Documentation](https://flux.kohl.gg/api/Hotkeys#entry)
	]]
	active: boolean,
}

--[[
Roblox `InputBinding` instance or compatible table accepted by `Hotkeys.fromBinding`, `Hotkeys.formatBinding`, and
`Hotkeys.applyBinding`.

[Open Documentation](https://flux.kohl.gg/api/Hotkeys#inputbindinglike)
]]
export type InputBindingLike = InputBinding | {
	read KeyCode: Enum.KeyCode | EnumItem,
	read PrimaryModifier: (Enum.KeyCode | EnumItem)?,
	read SecondaryModifier: (Enum.KeyCode | EnumItem)?,
}

--- @ignore
type Record = {
	combos: { Combo },
	callback: (input: InputObject?) -> (),
	options: Options,
	when: Flux.Reactive<boolean>?,
	order: number,
	index: number,
	keyIndices: { [string]: number },
	destroy: (_self: any?) -> (),
}

const MODIFIERS: { [string]: string } = {
	ctrl = "ctrl",
	control = "ctrl",
	shift = "shift",
	alt = "alt",
	option = "alt",
	meta = "meta",
	cmd = "meta",
	command = "meta",
	win = "meta",
	mod = "mod",
}

const ALIASES: { [string]: string } = {
	esc = "Escape",
	escape = "Escape",
	enter = "Return",
	["return"] = "Return",
	del = "Delete",
	delete = "Delete",
	backspace = "Backspace",
	space = "Space",
	tab = "Tab",
	up = "Up",
	down = "Down",
	left = "Left",
	right = "Right",
	home = "Home",
	["end"] = "End",
	pageup = "PageUp",
	pagedown = "PageDown",
	insert = "Insert",
	["0"] = "Zero",
	["1"] = "One",
	["2"] = "Two",
	["3"] = "Three",
	["4"] = "Four",
	["5"] = "Five",
	["6"] = "Six",
	["7"] = "Seven",
	["8"] = "Eight",
	["9"] = "Nine",
	["'"] = "Quote",
	["/"] = "Slash",
	["\\"] = "BackSlash",
	["`"] = "Backquote",
	[","] = "Comma",
	["."] = "Period",
	[";"] = "Semicolon",
	["-"] = "Minus",
	["="] = "Equals",
	["["] = "LeftBracket",
	["]"] = "RightBracket",
	plus = "Plus",
}

const LABELS: { [string]: string } = {
	Return = "Enter",
	Escape = "Esc",
	Delete = "Del",
	PageUp = "PgUp",
	PageDown = "PgDn",
	Zero = "0",
	One = "1",
	Two = "2",
	Three = "3",
	Four = "4",
	Five = "5",
	Six = "6",
	Seven = "7",
	Eight = "8",
	Nine = "9",
	Quote = "'",
	Slash = "/",
	BackSlash = "\\",
	Backquote = "`",
	Comma = ",",
	Period = ".",
	Semicolon = ";",
	Minus = "-",
	Equals = "=",
	LeftBracket = "[",
	RightBracket = "]",
	Plus = "+",
	ButtonA = "A",
	ButtonB = "B",
	ButtonX = "X",
	ButtonY = "Y",
	ButtonL1 = "LB",
	ButtonR1 = "RB",
	ButtonL2 = "LT",
	ButtonR2 = "RT",
	ButtonL3 = "LS",
	ButtonR3 = "RS",
	ButtonStart = "Menu",
	ButtonSelect = "View",
	DPadUp = "D-pad Up",
	DPadDown = "D-pad Down",
	DPadLeft = "D-pad Left",
	DPadRight = "D-pad Right",
	LeftShift = "Left Shift",
	RightShift = "Right Shift",
	LeftControl = "Left Ctrl",
	RightControl = "Right Ctrl",
	LeftAlt = "Left Alt",
	RightAlt = "Right Alt",
}

-- The modifier a modifier key sets itself, which a combo for that key ignores.
const SELF_MODIFIERS: { [string]: string } = {
	LeftControl = "ctrl",
	RightControl = "ctrl",
	LeftShift = "shift",
	RightShift = "shift",
	LeftAlt = "alt",
	RightAlt = "alt",
	LeftMeta = "meta",
	RightMeta = "meta",
	LeftSuper = "meta",
	RightSuper = "meta",
}

const IS_ROBLOX = game ~= nil

const Hotkeys = {}

local keyNames: { [string]: string }? = nil
const HEADLESS_KEYS: { [string]: string } = {
	f1 = "F1",
	f2 = "F2",
	f3 = "F3",
	f4 = "F4",
	f5 = "F5",
	f6 = "F6",
	f7 = "F7",
	f8 = "F8",
	f9 = "F9",
	f10 = "F10",
	f11 = "F11",
	f12 = "F12",
}
for name in LABELS do
	HEADLESS_KEYS[string.lower(name)] = name
end
for name in SELF_MODIFIERS do
	HEADLESS_KEYS[string.lower(name)] = name
end

const function keyNameOf(part: string, errorLevel: number): string
	const lower = string.lower(part)
	const alias = ALIASES[lower]
	if alias then
		return alias
	elseif #part == 1 and string.match(part, "%a") then
		return string.upper(part)
	elseif not IS_ROBLOX then
		return HEADLESS_KEYS[lower] or (string.upper(string.sub(part, 1, 1)) .. string.sub(part, 2))
	end
	const names: { [string]: string } = keyNames or {}
	if keyNames == nil then
		for _, item in Enum.KeyCode:GetEnumItems() do
			names[string.lower(item.Name)] = item.Name
		end
		keyNames = names
	end
	return names[lower] or error(`[FluxPrimitives] Hotkeys: unknown key "{part}"`, errorLevel)
end

const function trimAscii(text: string): string
	const first = string.find(text, "%S")
	if first == nil then
		return ""
	end
	local last = #text
	while last > first do
		const b = string.byte(text, last)
		if b ~= 32 and (b < 9 or b > 13) then
			break
		end
		last -= 1
	end
	if first == 1 and last == #text then
		return text
	end
	return string.sub(text, first, last)
end

const function parseCombo(combo: string, errorLevel: number): Combo
	const parts = string.split(combo, "+")
	if #parts > 1 and parts[#parts] == "" and parts[#parts - 1] == "" then
		table.remove(parts)
		parts[#parts] = "Plus"
	end
	const result =
		{ key = "", held = {} :: { string }, ctrl = false, shift = false, alt = false, meta = false, mod = false }
	for index, raw in parts do
		const part = trimAscii(raw)
		if part == "" then
			error(`[FluxPrimitives] Hotkeys: empty key in combo "{combo}"`, errorLevel)
		end
		const modifier = MODIFIERS[string.lower(part)]
		if index < #parts and modifier ~= nil then
			const flags: any = result
			flags[modifier] = true
		elseif index < #parts then
			table.insert(result.held, keyNameOf(part, errorLevel + 1))
		else
			result.key = keyNameOf(part, errorLevel + 1)
		end
	end
	table.freeze(result.held)
	return table.freeze(result)
end

const function hasKeyboardModifiers(combo: Combo): boolean
	return combo.ctrl or combo.shift or combo.alt or combo.meta or combo.mod
end

--[[
Parses a combo string such as `"Ctrl+Shift+K"` or `"ButtonL1+ButtonA"` into a `Combo` record.
Empty keys raise an error. Roblox also rejects unknown key names.

[Open Documentation](https://flux.kohl.gg/api/Hotkeys#parse)
]]
function Hotkeys.parse(combo: string): Combo
	const parsed = parseCombo(combo, 3)
	return parsed
end

local macOverride: boolean? = nil
local detectedMac: boolean? = nil

const function isMac(): boolean
	if macOverride ~= nil then
		return macOverride
	end
	if not IS_ROBLOX then
		return false
	end
	if detectedMac == nil then
		local mac = false
		const uis = Internal.getService("UserInputService")
		if uis ~= nil and Enum ~= nil and (Enum :: any).Platform ~= nil then
			const okPlat, plat = pcall(uis.GetPlatform, uis)
			if okPlat and plat ~= nil and plat ~= (Enum :: any).Platform.None then
				const isOsx = plat == (Enum :: any).Platform.OSX
				detectedMac = isOsx
				return isOsx
			end
		end
		const rs = Internal.getService("RunService")
		const guiService = Internal.getService("GuiService")
		if
			uis ~= nil
			and guiService ~= nil
			and rs ~= nil
			and (rs:IsClient() or rs:IsStudio())
			and uis.KeyboardEnabled
			and uis.MouseEnabled
			and not uis.TouchEnabled
			and not uis.VREnabled
		then
			const okTenFoot, tenFoot = pcall(guiService.IsTenFootInterface, guiService)
			if not (okTenFoot and tenFoot == true) then
				const okWin, isWin = Internal.readProp(guiService, "IsWindows")
				mac = okWin and isWin == false
			end
		end
		detectedMac = mac
	end
	return detectedMac :: boolean
end

const function formatCombo(combo: Combo, human: boolean): string
	const parts: { string } = {}
	if human then
		const mac = combo.mod and isMac()
		if combo.ctrl or (combo.mod and not mac) then
			table.insert(parts, "Ctrl")
		end
		if mac then
			table.insert(parts, "Cmd")
		end
	else
		if combo.ctrl then
			table.insert(parts, "Ctrl")
		end
		if combo.mod then
			table.insert(parts, "Mod")
		end
	end
	if combo.alt then
		table.insert(parts, "Alt")
	end
	if combo.shift then
		table.insert(parts, "Shift")
	end
	if combo.meta then
		table.insert(parts, "Meta")
	end
	for _, held in combo.held do
		table.insert(parts, if human then LABELS[held] or held else held)
	end
	table.insert(parts, if human then LABELS[combo.key] or combo.key else combo.key)
	return table.concat(parts, "+")
end

--[[
Formats a combo string or `Combo` into a human-readable shortcut label (for example, `"Ctrl+Shift+K"` or `"LB+A"`).

[Open Documentation](https://flux.kohl.gg/api/Hotkeys#label)
]]
function Hotkeys.label(combo: string | Combo): string
	return formatCombo(if type(combo) == "string" then parseCombo(combo, 3) else combo, true)
end

--[[
Formats a `Combo` into its canonical string form (`"Mod+Shift+K"`, `"ButtonL1+ButtonA"`) suitable for `Hotkeys.parse`
and deduplication keys.

[Open Documentation](https://flux.kohl.gg/api/Hotkeys#format)
]]
function Hotkeys.format(combo: Combo): string
	return formatCombo(combo, false)
end

const function keyCodesEnum(): any
	return if Enum ~= nil then Enum.KeyCode else nil
end

const function lookupKeyCode(keyCodes: any, name: string): EnumItem?
	if keyCodes == nil then
		return nil
	end
	const ok, item = Internal.readProp(keyCodes, name)
	if not ok or Flux.Compat.typeof(item) ~= "EnumItem" then
		return nil
	end
	return item
end

const function isEmptyKeyName(name: string): boolean
	return name == "Unknown" or name == "None" or name == ""
end

const function readBindingKey(binding: any, field: string): EnumItem?
	const ok, value = Internal.readProp(binding, field)
	if not ok or Flux.Compat.typeof(value) ~= "EnumItem" then
		return nil
	end
	const enumType = (value :: any).EnumType
	if enumType ~= nil and tostring(enumType) ~= "KeyCode" then
		return nil
	end
	if isEmptyKeyName(value.Name) then
		return nil
	end
	return value
end

--[[
Reads a Roblox `InputBinding` (or compatible table) into a `Combo` record, returning `nil` when unbound or invalid.

[Open Documentation](https://flux.kohl.gg/api/Hotkeys#frombinding)
]]
function Hotkeys.fromBinding(binding: InputBindingLike?): Combo?
	if binding == nil then
		return nil
	end
	const keyCode = readBindingKey(binding, "KeyCode")
	if keyCode == nil then
		return nil
	end
	local ctrl, alt, shift, meta = false, false, false, false
	const held: { string } = {}
	for _, field in { "PrimaryModifier", "SecondaryModifier" } do
		const modifier = readBindingKey(binding, field)
		if modifier ~= nil then
			const name = modifier.Name
			const flag = SELF_MODIFIERS[name]
			if flag == "ctrl" then
				ctrl = true
			elseif flag == "alt" then
				alt = true
			elseif flag == "shift" then
				shift = true
			elseif flag == "meta" then
				meta = true
			else
				table.insert(held, name)
			end
		end
	end
	table.freeze(held)
	return table.freeze({
		key = keyCode.Name,
		held = held,
		ctrl = ctrl,
		shift = shift,
		alt = alt,
		meta = meta,
		mod = false,
	})
end

--[[
Formats a Roblox `InputBinding` (or compatible table) into a canonical `Hotkeys` combo string (for example,
`"Ctrl+Shift+K"` or `"ButtonL1+ButtonA"`), or `nil` when unbound.

[Open Documentation](https://flux.kohl.gg/api/Hotkeys#formatbinding)
]]
function Hotkeys.formatBinding(binding: InputBindingLike?): string?
	const combo = Hotkeys.fromBinding(binding)
	if combo == nil then
		return nil
	end
	const formatted = Hotkeys.format(combo)
	return if formatted ~= "" then formatted else nil
end

--[[
Writes a `Hotkeys` combo string or `Combo` onto a Roblox `InputBinding` (`KeyCode`, `PrimaryModifier`,
`SecondaryModifier`), or clears all three to `Enum.KeyCode.Unknown` when `combo` is `nil` or empty. Returns `false`
without mutating `binding` if `combo` is malformed, uses an invalid key, or requires more than two modifiers.

[Open Documentation](https://flux.kohl.gg/api/Hotkeys#applybinding)
]]
function Hotkeys.applyBinding(binding: InputBindingLike?, combo: (string | Combo)?): boolean
	if binding == nil then
		return false
	end
	const keyCodes = keyCodesEnum()
	const unknownKey = lookupKeyCode(keyCodes, "Unknown") or lookupKeyCode(keyCodes, "None")
	local parsed: Combo
	const function writeBinding(key: EnumItem?, primary: EnumItem?, secondary: EnumItem?): boolean
		const ok = pcall(function()
			const target: any = binding
			target.KeyCode = key
			target.PrimaryModifier = primary
			target.SecondaryModifier = secondary
		end)
		return ok
	end
	if combo == nil then
		return writeBinding(unknownKey, unknownKey, unknownKey)
	elseif type(combo) == "string" then
		const trimmed = trimAscii(combo)
		if trimmed == "" then
			return writeBinding(unknownKey, unknownKey, unknownKey)
		end
		const okParse, result = pcall(Hotkeys.parse, trimmed)
		if not okParse then
			return false
		end
		parsed = result
	elseif type(combo) == "table" then
		if type(combo.key) ~= "string" or combo.key == "" then
			return false
		end
		parsed = combo
	else
		return false
	end
	const keyCode = lookupKeyCode(keyCodes, parsed.key)
	if keyCode == nil or keyCode == unknownKey or keyCode.Name == "Unknown" or keyCode.Name == "None" then
		return false
	end
	const modifierNames: { string } = {}
	if parsed.ctrl or parsed.mod then
		table.insert(modifierNames, "LeftControl")
	end
	if parsed.alt then
		table.insert(modifierNames, "LeftAlt")
	end
	if parsed.shift then
		table.insert(modifierNames, "LeftShift")
	end
	if parsed.meta then
		table.insert(modifierNames, "LeftMeta")
	end
	if type(parsed.held) == "table" then
		for _, name in parsed.held do
			table.insert(modifierNames, name)
		end
	end
	if #modifierNames > 2 then
		return false
	end
	const modifiers: { EnumItem } = {}
	for _, name in modifierNames do
		const modKey = lookupKeyCode(keyCodes, name)
		if modKey == nil or modKey == unknownKey or isEmptyKeyName(modKey.Name) then
			return false
		end
		table.insert(modifiers, modKey)
	end
	return writeBinding(keyCode, modifiers[1] or unknownKey, modifiers[2] or unknownKey)
end

--[[
Returns Roblox's controller button icon asset URI for `keyName`, or `nil` if unavailable or off-Roblox.

[Open Documentation](https://flux.kohl.gg/api/Hotkeys#image)
]]
function Hotkeys.image(keyName: string): string?
	if not IS_ROBLOX then
		return nil
	end
	const ok, image = pcall(function(): string
		return game:GetService("UserInputService"):GetImageForKeyCode((Enum.KeyCode :: any)[keyName])
	end)
	return if ok and image ~= "" then image else nil
end

const records: { Record } = {}
const recordsByKey: { [string]: { Record } } = {}
local suspended = 0
local order = 0
local inputStop: (() -> ())? = nil
local rootWatch: Flux.Node<nil>? = nil
local globalRootStop: (() -> ())? = nil
const testDown: { [string]: boolean } = {}

const isGamepadInput = Internal.isGamepadInput

const KEYBOARD_INPUT = if Enum ~= nil and Enum.UserInputType ~= nil then Enum.UserInputType.Keyboard else nil
const MOD_CTRL = if Enum ~= nil and Enum.ModifierKey ~= nil then Enum.ModifierKey.Ctrl else nil
const MOD_SHIFT = if Enum ~= nil and Enum.ModifierKey ~= nil then Enum.ModifierKey.Shift else nil
const MOD_ALT = if Enum ~= nil and Enum.ModifierKey ~= nil then Enum.ModifierKey.Alt else nil
const MOD_META = if Enum ~= nil and Enum.ModifierKey ~= nil then Enum.ModifierKey.Meta else nil

const function keyNameOfInput(input: any): (string?, boolean)
	if input == nil or input.UserInputType == nil then
		return nil, false
	end
	local gamepad = false
	if input.UserInputType ~= KEYBOARD_INPUT then
		if not isGamepadInput(input) then
			return nil, false
		end
		gamepad = true
	end
	const keyCode = input.KeyCode
	if keyCode == nil or keyCode == UNKNOWN_KEY then
		return nil, false
	end
	const name = keyCode.Name
	return if name ~= nil then name else nil, gamepad
end

const function modifiersOfInput(input: any): (boolean, boolean, boolean, boolean)
	const isModDown: any = if input ~= nil then input.IsModifierKeyDown else nil
	if type(isModDown) == "function" then
		const check = isModDown :: (any, any) -> boolean
		return check(input, MOD_CTRL), check(input, MOD_SHIFT), check(input, MOD_ALT), check(input, MOD_META)
	end
	return false, false, false, false
end

const function enumKeyCode(name: string): any
	return lookupKeyCode(keyCodesEnum(), name)
end

const function isHeldDown(input: any, name: string, source: PluginGui?, gamepad: boolean): boolean
	if testDown[name] then
		return true
	end
	const keyCode = enumKeyCode(name)
	if keyCode == nil then
		return false
	end
	if source ~= nil then
		return Input.isKeyDown(keyCode, source)
	end
	if IS_ROBLOX and gamepad then
		const uis = game:GetService("UserInputService")
		const ok, down = pcall(uis.IsGamepadButtonDown, uis, input.UserInputType, keyCode)
		return ok and down == true
	end
	return Input.isKeyDown(keyCode, nil)
end

const entriesRev = Flux.withOwner(nil, function(): Flux.State<number>
	return Flux.signal(0)
end)

const function bumpEntries()
	entriesRev:set(entriesRev:peek() + 1)
end

const function holds(record: Record): boolean
	const when = record.when
	return when == nil or Flux.raw(when) == true
end

const function heldDownMatches(combo: Combo, input: any, source: PluginGui?, gamepad: boolean): boolean
	for _, held in combo.held do
		if not isHeldDown(input, held, source, gamepad) then
			return false
		end
	end
	return true
end

const function modifiersMatch(
	combo: Combo,
	own: string?,
	ctrl: boolean,
	shift: boolean,
	alt: boolean,
	meta: boolean
): boolean
	if combo.mod then
		if not (ctrl or meta) then
			return false
		end
		ctrl, meta = combo.ctrl, combo.meta
	end
	return (own == "ctrl" or ctrl == combo.ctrl)
		and (own == "shift" or shift == combo.shift)
		and (own == "alt" or alt == combo.alt)
		and (own == "meta" or meta == combo.meta)
end

const function unmounted(target: GuiObject): boolean
	return game ~= nil and typeof(target) == "Instance" and not target:IsDescendantOf(game)
end

const function outranks(record: Record, other: Record): boolean
	const mine, theirs = record.options.priority or 0, other.options.priority or 0
	return mine > theirs or (mine == theirs and record.order > other.order)
end

const dispatchScratch: { Record } = {}
local dispatchScratchBusy = false

const function selectBest(
	snapshot: { Record },
	bucketLen: number,
	keyName: string,
	gamepad: boolean,
	own: string?,
	input: any,
	processed: boolean,
	source: PluginGui?
): Record?
	local modsReady = gamepad
	local ctrl, shift, alt, meta = false, false, false, false
	local typing: boolean? = nil
	local best: Record? = nil
	for idx = 1, bucketLen do
		const record = snapshot[idx]
		if record.index == 0 then
			continue
		end
		const target = record.options.target
		if target ~= nil and (unmounted(target) or PluginHost.of(target) ~= source) then
			continue
		end
		if processed and not record.options.processed then
			-- Roblox marks every key as handled while a TextBox has focus, so `typing` has to accept those too.
			if not record.options.typing then
				continue
			end
			if typing == nil then
				typing = Input.isTyping()
			end
			if not typing then
				continue
			end
		end
		if best ~= nil and best.index ~= 0 and not outranks(record, best) then
			continue
		end
		local matched = false
		const combos = record.combos
		for ci = 1, #combos do
			const combo = combos[ci]
			if combo.key ~= keyName or (#combo.held > 0 and not heldDownMatches(combo, input, source, gamepad)) then
				continue
			end
			if gamepad then
				if hasKeyboardModifiers(combo) then
					continue
				end
				matched = true
				break
			end
			if not modsReady then
				modsReady = true
				ctrl, shift, alt, meta = modifiersOfInput(input)
			end
			if modifiersMatch(combo, own, ctrl, shift, alt, meta) then
				matched = true
				break
			end
		end
		if not matched then
			continue
		end
		if not record.options.typing then
			if typing == nil then
				typing = Input.isTyping()
			end
			if typing then
				continue
			end
		end
		if holds(record) and record.index ~= 0 then
			best = record
		end
	end
	return best
end

local menuOpenOverride: boolean? = nil

const function dispatch(input: any, processed: boolean, source: PluginGui?)
	if suspended > 0 then
		return
	end
	const keyName, gamepad = keyNameOfInput(input)
	if keyName == nil then
		return
	end
	const bucket = recordsByKey[keyName]
	if bucket == nil then
		return
	end
	const bucketLen = #bucket
	if bucketLen == 0 then
		return
	end
	const menuOpen = if menuOpenOverride ~= nil
		then menuOpenOverride
		else IS_ROBLOX and game:GetService("GuiService").MenuIsOpen
	if source == nil and menuOpen then
		return
	end
	const own = SELF_MODIFIERS[keyName]
	local snapshot: { Record }
	local usingScratch = false
	if bucketLen == 1 then
		snapshot = bucket
	elseif not dispatchScratchBusy then
		dispatchScratchBusy = true
		usingScratch = true
		table.move(bucket, 1, bucketLen, 1, dispatchScratch)
		snapshot = dispatchScratch
	else
		snapshot = table.clone(bucket)
	end
	local best: Record?
	if usingScratch then
		const ok, result = pcall(selectBest, snapshot, bucketLen, keyName, gamepad, own, input, processed, source)
		table.clear(dispatchScratch)
		dispatchScratchBusy = false
		if not ok then
			error(result, 0)
		end
		best = result
	else
		best = selectBest(snapshot, bucketLen, keyName, gamepad, own, input, processed, source)
	end
	if best ~= nil and best.index ~= 0 then
		(best.callback :: (InputObject) -> ())(input)
	end
end

--[[
Returns `true` if `Hotkeys` is not suspended and has at least one currently active registered binding matching `input`
(for `source`, respecting `when` and `typing`) whose `priority >= (minPriority or 1)`.

[Open Documentation](https://flux.kohl.gg/api/Hotkeys#willhandle)
]]
function Hotkeys.willHandle(input: InputObject, source: PluginGui?, minPriority: number?): boolean
	if suspended > 0 then
		return false
	end
	const keyName, gamepad = keyNameOfInput(input)
	if keyName == nil then
		return false
	end
	const bucket = recordsByKey[keyName]
	if bucket == nil or #bucket == 0 then
		return false
	end
	const menuOpen = if menuOpenOverride ~= nil
		then menuOpenOverride
		else IS_ROBLOX and game:GetService("GuiService").MenuIsOpen
	if source == nil and menuOpen then
		return false
	end
	const threshold = if minPriority ~= nil then minPriority else 1
	const own = SELF_MODIFIERS[keyName]
	const snapshot = if #bucket == 1 then bucket else table.clone(bucket)
	local modsReady = gamepad
	local ctrl, shift, alt, meta = false, false, false, false
	local typing: boolean? = nil
	for idx = 1, #snapshot do
		const record = snapshot[idx]
		if record.index == 0 or (record.options.priority or 0) < threshold then
			continue
		end
		const target = record.options.target
		if target ~= nil and (unmounted(target) or PluginHost.of(target) ~= source) then
			continue
		end
		local matched = false
		const combos = record.combos
		for ci = 1, #combos do
			const combo = combos[ci]
			if combo.key ~= keyName or (#combo.held > 0 and not heldDownMatches(combo, input, source, gamepad)) then
				continue
			end
			if gamepad then
				if hasKeyboardModifiers(combo) then
					continue
				end
				matched = true
				break
			end
			if not modsReady then
				modsReady = true
				ctrl, shift, alt, meta = modifiersOfInput(input)
			end
			if modifiersMatch(combo, own, ctrl, shift, alt, meta) then
				matched = true
				break
			end
		end
		if not matched then
			continue
		end
		if not record.options.typing then
			if typing == nil then
				typing = Input.isTyping()
			end
			if typing then
				continue
			end
		end
		if holds(record) and record.index ~= 0 then
			return true
		end
	end
	return false
end

const watchPluginTarget = PluginHost.watchAncestry

const function listen()
	if inputStop == nil then
		inputStop = Flux.withOwner(nil, function(): () -> ()
			return Input.onInputBegan(dispatch)
		end)
	end
	if rootWatch == nil then
		rootWatch = Flux.withOwner(nil, function(): Flux.Node<nil>
			return Flux.effect(function()
				const nextRoot = LayerHost.root:get()
				if globalRootStop ~= nil then
					globalRootStop()
					globalRootStop = nil
				end
				if nextRoot ~= nil then
					globalRootStop = watchPluginTarget(nextRoot)
				end
			end)
		end)
	end
end

const function unlisten()
	if #records > 0 then
		return
	end
	if inputStop ~= nil then
		const stop = inputStop
		inputStop = nil
		stop()
	end
	if rootWatch ~= nil then
		rootWatch:Destroy()
		rootWatch = nil
	end
	if globalRootStop ~= nil then
		const stop = globalRootStop
		globalRootStop = nil
		stop()
	end
end

const function unindexRecordKeys(record: Record)
	for key, bucketIndex in record.keyIndices do
		const bucket = recordsByKey[key]
		if bucket ~= nil then
			const bucketLast = #bucket
			if bucketIndex ~= bucketLast then
				const moved = bucket[bucketLast]
				bucket[bucketIndex] = moved
				moved.keyIndices[key] = bucketIndex
			end
			bucket[bucketLast] = nil :: any
			if bucketLast == 1 then
				recordsByKey[key] = nil
			end
		end
	end
	table.clear(record.keyIndices)
end

const function indexRecordKeys(record: Record)
	const keyIndices = record.keyIndices
	for _, item in record.combos do
		const key = item.key
		if key ~= "" and keyIndices[key] == nil then
			const bucket = recordsByKey[key]
			if bucket == nil then
				recordsByKey[key] = { record }
				keyIndices[key] = 1
			else
				const bucketIndex = #bucket + 1
				bucket[bucketIndex] = record
				keyIndices[key] = bucketIndex
			end
		end
	end
end

const function swapRemoveRecord(record: Record)
	const index = record.index
	if index == 0 then
		return
	end
	record.index = 0
	const lastIndex = #records
	if index ~= lastIndex then
		const last = records[lastIndex]
		records[index] = last
		last.index = index
	end
	records[lastIndex] = nil :: any
	unindexRecordKeys(record)
end

const function parseComboList(raw: string | { string }, errorLevel: number): { Combo }
	const combos: { Combo } = {}
	if type(raw) == "table" then
		for _, text in raw do
			table.insert(combos, parseCombo(text, errorLevel + 1))
		end
	else
		table.insert(combos, parseCombo(raw, errorLevel + 1))
	end
	return table.freeze(combos)
end

const function sameCombos(a: { Combo }, b: { Combo }): boolean
	if #a ~= #b then
		return false
	end
	for i = 1, #a do
		const ca, cb = a[i], b[i]
		if
			ca.key ~= cb.key
			or ca.ctrl ~= cb.ctrl
			or ca.shift ~= cb.shift
			or ca.alt ~= cb.alt
			or ca.meta ~= cb.meta
			or ca.mod ~= cb.mod
			or #ca.held ~= #cb.held
		then
			return false
		end
		for j = 1, #ca.held do
			if ca.held[j] ~= cb.held[j] then
				return false
			end
		end
	end
	return true
end

--[[
Binds one or more combo strings (or a reactive source of combo string(s)) to `callback`, returning a `Binding` handle
(also cleaned up with the caller's scope or when `options.target` is destroyed). Among active bindings whose `when`
holds, the highest `priority` (then newest) wins.

[Open Documentation](https://flux.kohl.gg/api/Hotkeys#bind)
]]
function Hotkeys.bind(
	combo: Flux.Reactive<string | { string }>,
	callback: ((input: InputObject?) -> ()) | (() -> ()),
	options: Options?
): Binding
	const reactiveCombo = Flux.isReactive(combo)
	local combos: { Combo }
	local comboSource: Flux.Reactive<string | { string }>? = nil
	local lastComboText: string? = nil
	if reactiveCombo then
		const boundSource: Flux.Reactive<string | { string }> = if type(combo) == "function"
			then Flux.bindContext(combo :: () -> string | { string })
			else combo
		comboSource = boundSource
		local initialRaw: string | { string } = ""
		Flux.untrack(function()
			initialRaw = Flux.read(boundSource)
		end)
		lastComboText = if type(initialRaw) == "string" then initialRaw else nil
		combos = parseComboList(initialRaw, 3)
	else
		combos = parseComboList(combo :: string | { string }, 3)
	end

	order += 1
	const opts: Options = options or {}
	const whenSource: Flux.Reactive<boolean>? = if type(opts.when) == "function"
		then Flux.bindContext(opts.when :: () -> boolean)
		else opts.when
	const boundRoot: any = if opts.target ~= nil then opts.target else LayerHost.scopedRoot()
	local watchStop: (() -> ())? = if boundRoot ~= nil then watchPluginTarget(boundRoot) else nil
	local stopDestroying: (() -> ())? = nil
	local comboWatch: Flux.Node<nil>? = nil

	local destroyed = false
	local record: Record
	const function destroy(_self: any?)
		if destroyed then
			return
		end
		destroyed = true
		if comboWatch ~= nil then
			comboWatch:Destroy()
			comboWatch = nil
		end
		if stopDestroying ~= nil then
			stopDestroying()
			stopDestroying = nil
		end
		if watchStop ~= nil then
			watchStop()
			watchStop = nil
		end
		swapRemoveRecord(record)
		if opts.description ~= nil then
			bumpEntries()
		end
		unlisten()
	end

	if opts.target ~= nil then
		stopDestroying = Handles.onDestroying(opts.target, destroy)
	end

	const keyIndices: { [string]: number } = {}
	const recordIndex = #records + 1
	record = {
		combos = combos,
		callback = Flux.bindContext(callback),
		options = opts,
		when = whenSource,
		order = order,
		index = recordIndex,
		keyIndices = keyIndices,
		destroy = destroy,
	}
	records[recordIndex] = record
	indexRecordKeys(record)

	if comboSource ~= nil then
		const activeSource = comboSource
		comboWatch = Flux.withOwner(nil, function(): Flux.Node<nil>
			return Flux.effect(function()
				const nextRaw = Flux.read(activeSource)
				if destroyed or record.index == 0 then
					return
				end
				if type(nextRaw) == "string" and nextRaw == lastComboText then
					return
				end
				lastComboText = if type(nextRaw) == "string" then nextRaw else nil
				const nextCombos = parseComboList(nextRaw, 2)
				if not sameCombos(record.combos, nextCombos) then
					unindexRecordKeys(record)
					record.combos = nextCombos
					indexRecordKeys(record)
					if opts.description ~= nil then
						bumpEntries()
					end
				end
			end)
		end)
	end

	if opts.description ~= nil then
		bumpEntries()
	end
	listen()

	if Flux.getOwner() ~= nil then
		Flux.cleanup(destroy)
	end
	if comboWatch == nil then
		return table.freeze({ combos = combos, Destroy = destroy })
	end
	return table.freeze(setmetatable({ Destroy = destroy }, {
		__index = function(_, key: string): any
			if key == "combos" then
				return record.combos
			end
			return nil
		end,
	})) :: any
end

const function comboMatchesTrigger(bound: Combo, wanted: Combo, wantedKey: string): boolean
	if Hotkeys.format(bound) == wantedKey then
		return true
	end
	if bound.mod and not wanted.mod and (wanted.ctrl or wanted.meta) and not (wanted.ctrl and wanted.meta) then
		if bound.key ~= wanted.key or bound.shift ~= wanted.shift or bound.alt ~= wanted.alt then
			return false
		end
		if #bound.held ~= #wanted.held then
			return false
		end
		for i = 1, #bound.held do
			if bound.held[i] ~= wanted.held[i] then
				return false
			end
		end
		return true
	end
	return false
end

--[[
Triggers the highest-priority active binding matching `combo`, returning `true` if one fired. Skips the typing and
processed-input checks, but not `when` or a `target` outside the game.

[Open Documentation](https://flux.kohl.gg/api/Hotkeys#trigger)
]]
function Hotkeys.trigger(combo: string): boolean
	if suspended > 0 or #records == 0 then
		return false
	end
	const wanted = parseCombo(combo, 3)
	const bucket = recordsByKey[wanted.key]
	if bucket == nil then
		return false
	end
	const wantedKey = Hotkeys.format(wanted)
	local found: Record? = nil
	for _, record in table.clone(bucket) do
		const target = record.options.target
		if record.index == 0 or (target ~= nil and unmounted(target)) then
			continue
		end
		if found ~= nil and found.index ~= 0 and not outranks(record, found) then
			continue
		end
		local matched = false
		for _, bound in record.combos do
			if comboMatchesTrigger(bound, wanted, wantedKey) then
				matched = true
				break
			end
		end
		if matched and holds(record) and record.index ~= 0 then
			found = record
		end
	end
	if found ~= nil and found.index ~= 0 then
		found.callback(nil)
		return true
	end
	return false
end

--[[
Suspends all hotkey dispatching until the returned resume callback runs (supports nested suspension; each resume
decrements the count once and cleans up with the caller's scope if present).

[Open Documentation](https://flux.kohl.gg/api/Hotkeys#suspend)
]]
function Hotkeys.suspend(): () -> ()
	suspended += 1
	local resumed = false
	const function resume()
		if not resumed then
			resumed = true
			suspended -= 1
		end
	end
	if Flux.getOwner() ~= nil then
		Flux.cleanup(resume)
	end
	return resume
end

--[[
Returns `true` while one or more `Hotkeys.suspend()` leases are active.

[Open Documentation](https://flux.kohl.gg/api/Hotkeys#suspended)
]]
function Hotkeys.suspended(): boolean
	return suspended > 0
end

const function buildEntries(trackWhen: boolean): { Entry }
	const byCombo: { [string]: Record } = {}
	const combos: { [string]: Combo } = {}
	const activeByRecord: { [Record]: boolean } = {}
	const sourceRecords: { Record } = if trackWhen and #records > 1 then table.clone(records) else records
	for _, record in sourceRecords do
		if record.index ~= 0 and record.options.description ~= nil then
			const when: Flux.Reactive<boolean>? = record.when
			const isActive = if when == nil
				then true
				elseif trackWhen then Flux.read(when) == true
				else Flux.raw(when) == true
			if record.index == 0 then
				continue
			end
			activeByRecord[record] = isActive
			for _, combo in record.combos do
				const key = Hotkeys.format(combo)
				const current = byCombo[key]
				const currentActive = if current ~= nil then activeByRecord[current] == true else false
				const better = current == nil
					or (if isActive ~= currentActive then isActive else outranks(record, current))
				if better then
					byCombo[key] = record
					combos[key] = combo
				end
			end
		end
	end
	const list: { Entry } = {}
	for key, record in byCombo do
		const combo = combos[key]
		table.insert(list, {
			label = Hotkeys.label(combo),
			combo = key,
			description = record.options.description :: string,
			group = record.options.group,
			active = activeByRecord[record] == true,
		})
	end
	table.sort(list, function(a: Entry, b: Entry): boolean
		if (a.group or "") ~= (b.group or "") then
			return (a.group or "") < (b.group or "")
		end
		if a.label ~= b.label then
			return a.label < b.label
		end
		return a.combo < b.combo
	end)
	return list
end

const function sameEntries(a: { Entry }, b: { Entry }): boolean
	if #a ~= #b then
		return false
	end
	for i = 1, #a do
		const ea, eb = a[i], b[i]
		if
			ea.combo ~= eb.combo
			or ea.label ~= eb.label
			or ea.description ~= eb.description
			or ea.group ~= eb.group
			or ea.active ~= eb.active
		then
			return false
		end
	end
	return true
end

--[[
Returns described bindings deduplicated by canonical `Hotkeys.format` combo, sorted by `group`, `label`, and `combo`.

[Open Documentation](https://flux.kohl.gg/api/Hotkeys#list)
]]
function Hotkeys.list(): { Entry }
	return buildEntries(false)
end

--[[
Read-only reactive node mirroring `Hotkeys.list()`, updating lazily when described bindings are added, removed,
rebound, or their `when` conditions change.

[Open Documentation](https://flux.kohl.gg/api/Hotkeys#entries)
]]
Hotkeys.entries = Flux.withOwner(nil, function(): Flux.Node<{ Entry }>
	return Flux.computed(function(): { Entry }
		entriesRev:get()
		return buildEntries(true)
	end, sameEntries)
end) :: Flux.Node<{ Entry }>

--[[
Returns `true` if `input` matches `combo` (either a combo string or parsed `Combo`).

[Open Documentation](https://flux.kohl.gg/api/Hotkeys#matches)
]]
function Hotkeys.matches(combo: string | Combo, input: unknown): boolean
	const keyName, gamepad = keyNameOfInput(input)
	if keyName == nil then
		return false
	end
	const parsed = if type(combo) == "string" then parseCombo(combo, 3) else combo
	if parsed.key ~= keyName or not heldDownMatches(parsed, input, nil, gamepad) then
		return false
	end
	if gamepad then
		return not hasKeyboardModifiers(parsed)
	end
	const ctrl, shift, alt, meta = modifiersOfInput(input)
	return modifiersMatch(parsed, SELF_MODIFIERS[keyName], ctrl, shift, alt, meta)
end

--[[
Returns `true` while an editable `TextBox` (`TextEditable ~= false`, excluding read-only boxes) or `TextChatService`
chat input bar has keyboard focus (delegates to `Input.isTyping()`).

[Open Documentation](https://flux.kohl.gg/api/Hotkeys#typing)
]]
function Hotkeys.typing(): boolean
	return Input.isTyping()
end

--[[
Returns the total number of currently registered hotkey bindings.

[Open Documentation](https://flux.kohl.gg/api/Hotkeys#count)
]]
function Hotkeys.count(): number
	return #records
end

const function reset()
	for _, record in table.clone(records) do
		record.destroy()
	end
	table.clear(records)
	table.clear(recordsByKey)
	table.clear(testDown)
	suspended = 0
	order = 0
	menuOpenOverride = nil
	macOverride = nil
	bumpEntries()
	unlisten()
end

Testing.register("Hotkeys", {
	reset = reset,
	setDown = function(name: string, down: boolean?)
		testDown[name] = if down then true else nil
	end,
	setMenuOpen = function(value: boolean?)
		menuOpenOverride = value
	end,
	setMac = function(value: boolean?)
		macOverride = value
		bumpEntries()
	end,
})

return table.freeze(Hotkeys)
