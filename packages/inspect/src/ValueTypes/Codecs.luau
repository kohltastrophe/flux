--!strict
--!optimize 2
--[[
Roblox datatype schema types, codecs, parsers, formatters, part splitters, flag sets, equality, and defaults.

[Open Documentation](https://flux.kohl.gg/guide/packages/inspect)
]]

const CFrameHelpers = require("./CFrame")
const Flux = require("../Flux")
const Testing = require("../Testing")

const CFrame = Flux.Compat.CFrame
const Color3 = Flux.Compat.Color3
const ColorSequence = Flux.Compat.ColorSequence
const Enum = Flux.Compat.Enum
const Font = Flux.Compat.Font
const NumberRange = Flux.Compat.NumberRange
const NumberSequence = Flux.Compat.NumberSequence
const Rect = Flux.Compat.Rect
const TweenInfo = Flux.Compat.TweenInfo
const UDim = Flux.Compat.UDim
const UDim2 = Flux.Compat.UDim2
const Vector2 = Flux.Compat.Vector2
const Vector3 = Flux.Compat.Vector3

const function resolveGlobal<T>(name: string, fallback: T): T
	const compat: any = Flux.Compat
	if compat[name] ~= nil then
		return compat[name] :: T
	end
	if game == nil and Testing.has("Globals") then
		const seam = Testing.seam("Globals")
		if seam[name] ~= nil then
			return seam[name] :: T
		end
	end
	return fallback
end

const Axes = resolveGlobal("Axes", Axes)
const BrickColor = resolveGlobal("BrickColor", BrickColor)
const Content = resolveGlobal("Content", Content)
const DateTime = resolveGlobal("DateTime", DateTime)
const Faces = resolveGlobal("Faces", Faces)
const Path2DControlPoint = resolveGlobal("Path2DControlPoint", Path2DControlPoint)
const PhysicalProperties = resolveGlobal("PhysicalProperties", PhysicalProperties)
const Ray = resolveGlobal("Ray", Ray)
const Region3 = resolveGlobal("Region3", Region3)
const Region3int16 = resolveGlobal("Region3int16", Region3int16)
const SecurityCapabilities = resolveGlobal("SecurityCapabilities", SecurityCapabilities)
const Vector2int16 = resolveGlobal("Vector2int16", Vector2int16)
const Vector3int16 = resolveGlobal("Vector3int16", Vector3int16)

--[[
Opaque value accepted and returned by codec formatters, parsers, defaults, and equality checks.
]]
export type Value = unknown
--[[
Asset kind hint (`"image"`, `"audio"`, `"mesh"`, `"animation"`, or `"other"`) attached to asset-backed `ValueType` entries.
]]
export type AssetKind = "image" | "audio" | "mesh" | "animation" | "other"

--[[
Optional schema metadata (enum reference, class constraint, asset kind, numeric bounds, and string/nullability hints) on a `ValueType`.
]]
export type ValueTypeOptions = {
	--[[
	Enum reference or enum name restricting an `EnumItem` value.
	]]
	enum: (Enum | string)?,
	--[[
	Required Roblox class name for an `Instance` reference value.
	]]
	className: string?,
	--[[
	Asset category hint (`"image"`, `"audio"`, `"mesh"`, `"animation"`, or `"other"`) for content properties.
	]]
	asset: AssetKind?,
	--[[
	Whether numeric parsing requires whole integers.
	]]
	integer: boolean?,
	--[[
	Inclusive lower bound enforced during numeric parsing.
	]]
	min: number?,
	--[[
	Inclusive upper bound enforced during numeric parsing.
	]]
	max: number?,
	--[[
	Suggested increment step for numeric sliders or spinboxes.
	]]
	step: number?,
	--[[
	Whether string inputs should allow multiple lines.
	]]
	multiline: boolean?,
	--[[
	Maximum allowed character length enforced during string parsing.
	]]
	maxLength: number?,
	--[[
	Whether empty input or `nil` is accepted (for example `OptionalCoordinateFrame` or `Instance`).
	]]
	optional: boolean?,
	--[[
	Original engine or alias type name preserved when `typeFor` normalizes an alias (such as `"int"` or `"float"`).
	]]
	name: string?,
}

--[[
Schema descriptor for a Roblox datatype or primitive (`kind` plus optional constraints from `ValueTypeOptions`).
]]
export type ValueType = {
	kind: string,
} & ValueTypeOptions

--[[
Formatting, text parsing, default construction, and equality contract for a single `ValueType` kind `T`.
]]
export type Codec<T> = {
	--[[
	Formats `value` as display text, optionally using `describe` for referenced `Instance` values.
	]]
	format: (value: T, describe: ((instance: Instance) -> string)?) -> string,
	--[[
	Display label returned by `ValueTypes.format` when `value` is `nil` (for example `"None"` or `"Default"`).
	]]
	none: string?,
	--[[
	Parses typed `text` into `(true, value)` or `(false, reason)`, using `current` when preserving partial fields.
	]]
	parse: ((text: string, valueType: ValueType, current: Value) -> (boolean, (T | string)?))?,
	--[[
	Whether the datatype supports direct typed text editing in property inputs.
	]]
	typed: boolean?,
	--[[
	Returns a default starting value for `valueType`, or `nil` if none applies.
	]]
	default: ((valueType: ValueType) -> T?)?,
	--[[
	Custom equality predicate (for `NaN`-safe numeric comparisons, `Content`, or composite datatypes).
	]]
	equal: ((a: T, b: T) -> boolean)?,
}

--[[
Numeric validation constraints (`integer`, `min`, `max`) shared by number codecs and `Parts<T>` descriptors.
]]
export type Bounds = { read integer: boolean?, read min: number?, read max: number? }

--[[
Component splitter and joiner for multi-number datatypes (such as `Vector3`, `UDim2`, `Rect`, `Ray`, `Region3`).
]]
export type Parts<T> = {
	--[[
	Number of numeric components returned by `split` and expected by `join`.
	]]
	count: number,
	--[[
	Numeric range and integer constraints enforced across components.
	]]
	bounds: Bounds?,
	--[[
	Extracts the numeric components of `value` in order.
	]]
	split: (value: T) -> { number },
	--[[
	Reconstructs a `T` from `parts` in the order produced by `split`.
	]]
	join: (parts: { number }) -> T,
}

--- @ignore
type Numeric<T> = Parts<T> & {
	format: ((value: T) -> string)?,
	parse: (((text: string, valueType: ValueType) -> (boolean, (T | string)?)) | false)?,
	default: (() -> T)?,
}

--[[
Bitmask and flag-set inspection and construction contract for `Faces`, `Axes`, and `SecurityCapabilities`.
]]
export type Flags<T> = {
	--[[
	Returns the ordered list of flag names supported by `T`.
	]]
	names: () -> { string },
	--[[
	Returns whether `value` has the named flag set.
	]]
	holds: (value: T, name: string) -> boolean,
	--[[
	Constructs a `T` value with only `names` enabled.
	]]
	make: (names: { string }) -> T,
}

const INT16 = 32768
const INT32 = 2 ^ 31
const INT32_MAX = INT32 - 1
const INT53 = 2 ^ 53
const FLOAT32_MAX = 3.4028234663852886e38
const INT16_BOUNDS: Bounds = table.freeze({ integer = true, min = -INT16, max = INT16 - 1 })
const FLOAT32_BOUNDS: Bounds = table.freeze({ min = -FLOAT32_MAX, max = FLOAT32_MAX } :: Bounds)
const OPAQUE_CONTENT_SOURCE: any = (function(): any
	if (Enum :: any) == nil then
		return nil
	end
	const ok, opaque = pcall(function(): any
		return (Enum :: any).ContentSourceType.Opaque
	end)
	return if ok then opaque else nil
end)()

const DEFAULT_AVAILABLE: { [string]: boolean } = table.freeze({
	Axes = (Axes :: any) ~= nil and (Enum :: any) ~= nil,
	BrickColor = (BrickColor :: any) ~= nil,
	CFrame = (CFrame :: any) ~= nil and (Vector3 :: any) ~= nil,
	Color3 = (Color3 :: any) ~= nil,
	ColorSequence = (ColorSequence :: any) ~= nil and (Color3 :: any) ~= nil,
	Content = (Content :: any) ~= nil,
	DateTime = (DateTime :: any) ~= nil,
	EnumItem = (Enum :: any) ~= nil,
	Faces = (Faces :: any) ~= nil and (Enum :: any) ~= nil,
	Font = (Font :: any) ~= nil and (Enum :: any) ~= nil,
	NumberRange = (NumberRange :: any) ~= nil,
	NumberSequence = (NumberSequence :: any) ~= nil,
	Path2DControlPoint = (Path2DControlPoint :: any) ~= nil and (UDim2 :: any) ~= nil,
	PhysicalProperties = (PhysicalProperties :: any) ~= nil and (Enum :: any) ~= nil,
	Ray = (Ray :: any) ~= nil and (Vector3 :: any) ~= nil,
	Rect = (Rect :: any) ~= nil,
	Region3 = (Region3 :: any) ~= nil and (Vector3 :: any) ~= nil,
	Region3int16 = (Region3int16 :: any) ~= nil and (Vector3int16 :: any) ~= nil,
	SecurityCapabilities = (SecurityCapabilities :: any) ~= nil and (Enum :: any) ~= nil,
	TweenInfo = (TweenInfo :: any) ~= nil,
	UDim = (UDim :: any) ~= nil,
	UDim2 = (UDim2 :: any) ~= nil,
	Vector2 = (Vector2 :: any) ~= nil,
	Vector2int16 = (Vector2int16 :: any) ~= nil,
	Vector3 = (Vector3 :: any) ~= nil,
	Vector3int16 = (Vector3int16 :: any) ~= nil,
} :: { [string]: boolean })
const availableOverrides: { [string]: boolean } = {}

const ALIASES: { [string]: ValueType } = {
	bool = { kind = "boolean" },
	boolean = { kind = "boolean" },
	string = { kind = "string" },
	int = { kind = "number", integer = true, min = -INT32, max = INT32 - 1 },
	int64 = { kind = "number", integer = true, min = -INT53, max = INT53 },
	float = { kind = "number" },
	double = { kind = "number" },
	number = { kind = "number" },
	OptionalCoordinateFrame = { kind = "CFrame", optional = true },
	Object = { kind = "Instance", optional = true },
	Instance = { kind = "Instance", optional = true },
	Enum = { kind = "EnumItem" },
	EnumItem = { kind = "EnumItem" },
}

const function trim(text: string): string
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
	return if first == 1 and last == #text then text else string.sub(text, first, last)
end

const function sameNumber(a: number, b: number): boolean
	return a == b or (math.isnan(a) and math.isnan(b))
end

const function sameColor3(a: Color3, b: Color3): boolean
	return sameNumber(a.R, b.R) and sameNumber(a.G, b.G) and sameNumber(a.B, b.B)
end

const function withinFloat32(values: { number }): boolean
	for _, value in values do
		if math.abs(value) > FLOAT32_MAX then
			return false
		end
	end
	return true
end

const Codecs = {}

--[[
Returns whether Roblox datatype constructors for `kind` are available in the current runtime (honoring test overrides).
]]
function Codecs.isAvailable(kind: string): boolean
	const override = availableOverrides[kind]
	if override ~= nil then
		return override
	end
	const flag = DEFAULT_AVAILABLE[kind]
	return flag == nil or flag == true
end

--[[
Returns the runtime datatype tag of `value` via `Flux.Compat.typeof`.
]]
function Codecs.typeTag(value: Value): string
	return Flux.Compat.typeof(value)
end

--[[
Builds a `ValueType` from a Roblox engine or script type name (`"float"`, `"int"`, `"bool"`, `"Vector3"`, `"Content"`),
applying any overrides in `extra` and preserving alias `name` when normalized.
]]
function Codecs.typeFor(name: string, extra: ValueTypeOptions?): ValueType
	const base = ALIASES[name]
	const out: ValueType = if base ~= nil then table.clone(base) else { kind = name }
	if base ~= nil and name ~= out.kind then
		out.name = name
	end
	if extra ~= nil then
		for key, value in extra :: { [string]: unknown } do
			(out :: any)[key] = value
		end
	end
	return out
end

const function readEnum(name: string): Enum?
	return (Enum :: any)[name]
end

const function callGetEnumItems(enum: Enum): { EnumItem }
	return enum:GetEnumItems()
end

--[[
Infers a `ValueType` from a runtime value (`typeTag`, attaching `enum` for `EnumItem`).
]]
function Codecs.typeOf(value: Value): ValueType
	const tag = Codecs.typeTag(value)
	if tag == "EnumItem" then
		return { kind = "EnumItem", enum = (value :: EnumItem).EnumType }
	end
	return { kind = tag }
end

--[[
Resolves an `EnumItem` `ValueType`'s `Enum` from an `Enum` reference or string name, returning `nil` if unknown.
]]
function Codecs.enumOf(valueType: ValueType): Enum?
	const enum = valueType.enum
	if type(enum) == "string" then
		const ok, found = pcall(readEnum, enum)
		return if ok then found else nil
	end
	return enum
end

--[[
Returns an `Enum`'s items via `GetEnumItems()`, or `{}` when `enum` is `nil` or invalid.
]]
function Codecs.itemsOf(enum: Enum?): { EnumItem }
	if enum == nil then
		return {}
	end
	const ok, items = pcall(callGetEnumItems, enum)
	return if ok then items else {}
end

--[[
Formats a number cleanly, handling `0`/`-0`, `nan`/`inf`/`-inf`, `>= 1e15` scientific notation, small magnitudes (`< 0.001`),
and integers. Errors when `value` is not a number.
]]
@native
function Codecs.number(value: number): string
	if type(value) ~= "number" then
		error("[FluxInspect] ValueTypes: Expected a number", 2)
	end
	if value == 0 then
		return "0"
	elseif math.isnan(value) then
		return "nan"
	elseif value == math.huge then
		return "inf"
	elseif value == -math.huge then
		return "-inf"
	elseif math.abs(value) >= 1e15 then
		return string.format("%.6g", value)
	elseif math.abs(value) < 0.001 then
		return string.format("%.3g", value)
	elseif value == math.floor(value) then
		return string.format("%d", value)
	end
	const text = string.format("%.3f", value)
	local last = #text
	while last > 1 and string.byte(text, last) == 48 do
		last -= 1
	end
	if last > 1 and string.byte(text, last) == 46 then
		last -= 1
	end
	return if last == #text then text else string.sub(text, 1, last)
end

const function formatList(values: { number }): string
	const out = table.create(#values)
	for index, value in values do
		out[index] = Codecs.number(value)
	end
	return table.concat(out, ", ")
end

const function formatVector3(value: Vector3 | Vector3int16): string
	return `{Codecs.number(value.X)}, {Codecs.number(value.Y)}, {Codecs.number(value.Z)}`
end

const function formatUDim2(value: UDim2): string
	const x = value.X
	const y = value.Y
	return `\{{Codecs.number(x.Scale)}, {Codecs.number(x.Offset)}}, \{{Codecs.number(y.Scale)}, {Codecs.number(y.Offset)}}`
end

const function vector3Parts(value: Vector3 | Vector3int16): { number }
	return { value.X, value.Y, value.Z }
end

--[[
Parses finite numbers from `text` separated by commas, whitespace, brackets, or semicolons.
Returns `nil` if any token fails `tonumber` or is non-finite.
]]
function Codecs.numbers(text: string): { number }?
	const out: { number } = {}
	for token in string.gmatch(text, "[^,%s{}%[%]();]+") do
		const value = tonumber(token)
		if value == nil or not math.isfinite(value) then
			return nil
		end
		table.insert(out, value)
	end
	return out
end

const function formatBound(bound: number): string
	if math.isfinite(bound) and bound == math.floor(bound) and math.abs(bound) <= INT53 then
		return if bound == 0 then "0" else string.format("%d", bound)
	end
	return Codecs.number(bound)
end

--[[
Parses `text` for exactly `count` finite numbers satisfying optional `options` (`integer`, `min`, `max`),
returning `(numbers, nil)` or `(nil, reason)`.
]]
function Codecs.exactly(text: string, count: number, options: Bounds?): ({ number }?, string?)
	const found = Codecs.numbers(text)
	if found == nil or #found ~= count then
		return nil, `Expected {count} finite number{if count == 1 then "" else "s"}`
	end
	const opts: Bounds = options or {}
	const low: number = opts.min or -math.huge
	const high: number = opts.max or math.huge
	if math.isnan(low) or math.isnan(high) then
		return nil, "Invalid numeric bounds"
	end
	for _, value in found do
		if opts.integer == true and value ~= math.floor(value) then
			return nil, "Expected whole numbers"
		end
		if value < low or value > high then
			return nil, `Values must be between {formatBound(low)} and {formatBound(high)}`
		end
	end
	return found, nil
end

--[[
Parses a `#RRGGBB` hex string or three `0..255` RGB channels into a `Color3`, returning `nil` on invalid input.
]]
function Codecs.color(text: string): Color3?
	if (Color3 :: any) == nil then
		return nil
	end
	const hex = string.match(trim(text), "^#?(%x%x%x%x%x%x)$")
	if hex ~= nil then
		return Color3.fromRGB(
			tonumber(string.sub(hex, 1, 2), 16) :: number,
			tonumber(string.sub(hex, 3, 4), 16) :: number,
			tonumber(string.sub(hex, 5, 6), 16) :: number
		)
	end
	const channels = Codecs.exactly(text, 3, { min = 0, max = 255 })
	return if channels ~= nil then Color3.fromRGB(channels[1], channels[2], channels[3]) else nil
end

--[[
Formats a `Font` into a readable `"Family, Weight Style"` label, omitting `"Regular"` weight and `"Normal"` style.
]]
function Codecs.fontName(font: Font): string
	const family = tostring(font.Family)
	local name = family
	const len = #family
	if len > 5 and string.sub(family, len - 4) == ".json" then
		const endIndex = len - 5
		local slash = endIndex
		while slash >= 1 and string.byte(family, slash) ~= 47 do
			slash -= 1
		end
		if slash < endIndex then
			name = string.sub(family, slash + 1, endIndex)
		end
	end
	const weight: EnumItem? = font.Weight
	const style: EnumItem? = font.Style
	const extra: { string } = {}
	const weightName = if weight ~= nil then weight.Name else "Regular"
	const styleName = if style ~= nil then style.Name else "Normal"
	if weightName ~= "Regular" then
		table.insert(extra, weightName)
	end
	if styleName ~= "Normal" then
		table.insert(extra, styleName)
	end
	return if #extra > 0 then `{name}, {table.concat(extra, " ")}` else name
end

--[[
Coerces `value` to a `Font`, falling back to `Enum.Font.SourceSans` when `value` is not a `Font`.
Errors outside Roblox when `Font` or `Enum` is unavailable.
]]
function Codecs.fontOf(value: Value): Font
	if Codecs.typeTag(value) == "Font" then
		return value :: Font
	end
	if (Font :: any) == nil or (Enum :: any) == nil then
		error("[FluxInspect] ValueTypes: Datatype unavailable outside Roblox", 3)
	end
	return Font.fromEnum(Enum.Font.SourceSans)
end

--[[
Normalizes digits, `rbx*://` URIs, or Roblox catalog URLs into a content URI (`""` for blank input), or `nil` if invalid.
]]
function Codecs.assetUri(text: string): string?
	const clean = trim(text)
	if clean == "" then
		return ""
	elseif string.match(clean, "^%d+$") then
		return `rbxassetid://{clean}`
	elseif string.match(clean, "^rbx%a*://.+") then
		return clean
	end
	const id = string.match(clean, "[?&]id=(%d+)")
		or string.match(clean, "/(%d+)[/?#]")
		or string.match(clean, "/(%d+)$")
	return if id ~= nil then `rbxassetid://{id}` else nil
end

--[[
Converts a normalized URI string to a `Content` (`Content.none` when empty), falling back to `Flux.Compat.Content` in standalone Luau.
]]
function Codecs.content(uri: string): Content
	if (Content :: any) == nil then
		error("[FluxInspect] ValueTypes: Datatype unavailable outside Roblox", 3)
	end
	return if uri == "" then Content.none else Content.fromUri(uri)
end

--[[
Returns `start` when it is already a `PhysicalProperties` value, or default `Plastic` `PhysicalProperties`.
Errors outside Roblox when `PhysicalProperties` is unavailable.
]]
function Codecs.physicsStart(start: Value): PhysicalProperties
	if Codecs.typeTag(start) == "PhysicalProperties" then
		return start :: PhysicalProperties
	end
	if (PhysicalProperties :: any) == nil then
		error("[FluxInspect] ValueTypes: Datatype unavailable outside Roblox", 3)
	end
	return PhysicalProperties.new(Enum.Material.Plastic)
end

const codecs: { [string]: Codec<Value> } = {}
const parts: { [string]: Parts<Value> } = {}
const flags: { [string]: Flags<Value> } = {}

const function registerCodec<T>(kind: string, codec: Codec<T>)
	codecs[kind] = codec :: any
end

const function numbersParse<T>(count: number, bounds: Bounds?, make: (found: { number }) -> T)
	return function(text: string): (boolean, (T | string)?)
		const found, why = Codecs.exactly(text, count, bounds)
		if found == nil then
			return false, why
		end
		return true, make(found)
	end
end

const function registerNumeric<T>(kind: string, shape: Numeric<T>)
	parts[kind] = shape :: any
	const customFormat, customParse, customDefault = shape.format, shape.parse, shape.default
	const typedParse = if customParse then customParse else numbersParse(shape.count, shape.bounds, shape.join)
	registerCodec(kind, {
		format = function(value: T): string
			return if customFormat then customFormat(value) else formatList(shape.split(value))
		end,
		typed = customParse ~= false,
		parse = if customParse == false
			then nil
			else function(text: string, valueType: ValueType): (boolean, (T | string)?)
				return typedParse(text, valueType)
			end,
		default = if customDefault
			then function(): T
				return customDefault()
			end
			else nil,
		equal = function(a: T, b: T): boolean
			const pa, pb = shape.split(a), shape.split(b)
			for index = 1, #pa do
				if not sameNumber(pa[index], pb[index]) then
					return false
				end
			end
			return true
		end,
	})
end

const function namedFlags(text: string, names: { string }): ({ string }?, string?)
	const picked: { string } = {}
	const clean = trim(text)
	if clean == "" or string.lower(clean) == "none" then
		return picked, nil
	end
	for token in string.gmatch(clean, "[^,%s]+") do
		local found: string? = nil
		for _, name in names do
			if string.lower(name) == string.lower(token) then
				found = name
				break
			end
		end
		if found == nil then
			return nil, `Unknown flag '{token}'`
		end
		table.insert(picked, found)
	end
	return picked, nil
end

const function registerFlags<T>(kind: string, def: Flags<T>)
	flags[kind] = def :: any
	registerCodec(kind, {
		format = function(value: T): string
			const held = {}
			for _, name in def.names() do
				if def.holds(value, name) then
					table.insert(held, name)
				end
			end
			return if #held == 0 then "None" else table.concat(held, ", ")
		end,
		typed = true,
		parse = function(text: string): (boolean, (T | string)?)
			const picked, why = namedFlags(text, def.names())
			if picked == nil then
				return false, why
			end
			return true, def.make(picked)
		end,
		default = function(): T
			return def.make({})
		end,
		equal = function(a: T, b: T): boolean
			for _, name in def.names() do
				if def.holds(a, name) ~= def.holds(b, name) then
					return false
				end
			end
			return true
		end,
	})
end

-- Scalars and flag sets --------------------------------------------------------------------------------------------

registerCodec("boolean", {
	format = function(value: boolean): string
		if type(value) ~= "boolean" then
			error("[FluxInspect] ValueTypes: Expected a boolean", 2)
		end
		return if value then "true" else "false"
	end,
	parse = function(text: string): (boolean, (boolean | string)?)
		const lower = string.lower(trim(text))
		if lower == "true" or lower == "yes" or lower == "on" or lower == "1" then
			return true, true
		elseif lower == "false" or lower == "no" or lower == "off" or lower == "0" then
			return true, false
		end
		return false, "Expected boolean value"
	end,
	default = function(): boolean
		return false
	end,
})

registerCodec("string", {
	format = function(value: string): string
		if type(value) ~= "string" then
			error("[FluxInspect] ValueTypes: Expected a string", 2)
		end
		return value
	end,
	typed = true,
	parse = function(text: string, valueType: ValueType): (boolean, (string | string)?)
		const limit = valueType.maxLength
		if limit ~= nil then
			if math.isnan(limit) or limit < 0 then
				return false, "Invalid string length limit"
			elseif #text > limit then
				return false, `String exceeds {limit} character limit`
			end
		end
		return true, text
	end,
	default = function(): string
		return ""
	end,
})

registerCodec("number", {
	format = Codecs.number,
	typed = true,
	parse = function(text: string, valueType: ValueType): (boolean, (number | string)?)
		const value = tonumber(trim(text))
		if value == nil or not math.isfinite(value) then
			return false, "Expected a finite number"
		elseif valueType.integer and value ~= math.floor(value) then
			return false, "Expected a whole number"
		elseif valueType.name == "float" and math.abs(value) > FLOAT32_MAX then
			return false, "Value exceeds 32-bit float range"
		elseif
			(valueType.min ~= nil and math.isnan(valueType.min))
			or (valueType.max ~= nil and math.isnan(valueType.max))
		then
			return false, "Invalid numeric bounds"
		elseif valueType.min ~= nil and value < valueType.min then
			return false, `Value must be at least {formatBound(valueType.min)}`
		elseif valueType.max ~= nil and value > valueType.max then
			return false, `Value must be at most {formatBound(valueType.max)}`
		end
		return true, value
	end,
	default = function(valueType: ValueType): number?
		if
			(valueType.min ~= nil and math.isnan(valueType.min))
			or (valueType.max ~= nil and math.isnan(valueType.max))
		then
			return nil
		end
		local value = 0
		if valueType.min ~= nil and value < valueType.min then
			value = if valueType.integer then math.ceil(valueType.min) else valueType.min
		end
		if valueType.max ~= nil and value > valueType.max then
			value = if valueType.integer then math.floor(valueType.max) else valueType.max
		end
		if
			not math.isfinite(value)
			or (valueType.min ~= nil and value < valueType.min)
			or (valueType.name == "float" and math.abs(value) > FLOAT32_MAX)
		then
			return nil
		end
		return value
	end,
	equal = sameNumber,
})

registerCodec("EnumItem", {
	format = function(value: EnumItem): string
		return value.Name
	end,
	parse = function(text: string, valueType: ValueType): (boolean, (EnumItem | string)?)
		const wanted = string.lower(trim(text))
		const number = tonumber(wanted)
		for _, item in Codecs.itemsOf(Codecs.enumOf(valueType)) do
			if string.lower(item.Name) == wanted or item.Value == number then
				return true, item
			end
		end
		return false, "Unknown enum item"
	end,
	default = function(valueType: ValueType): EnumItem?
		return Codecs.itemsOf(Codecs.enumOf(valueType))[1]
	end,
})

const function itemsNamed(enum: Enum, names: { string }): { any }
	const items: { any } = {}
	const fromName: ((any, string) -> any)? = (enum :: any).FromName
	if fromName == nil then
		return items
	end
	for _, name in names do
		if type(name) ~= "string" then
			continue
		end
		const ok, item = pcall(fromName, enum, name)
		if ok and item ~= nil then
			table.insert(items, item)
		end
	end
	return items
end

local cachedCapNames: { string }? = nil
local cachedCapByName: { [string]: any }? = nil

const function ensureCapabilities(): ({ string }, { [string]: any })
	if cachedCapNames ~= nil and cachedCapByName ~= nil then
		return cachedCapNames, cachedCapByName
	end
	const ok, items = pcall(function(): { Enum.SecurityCapability }
		return Enum.SecurityCapability:GetEnumItems()
	end)
	const names: { string } = {}
	const byName: { [string]: any } = {}
	if ok and type(items) == "table" then
		for _, item in items do
			table.insert(names, item.Name)
			byName[item.Name] = item
		end
	end
	table.sort(names)
	table.freeze(names)
	table.freeze(byName)
	cachedCapNames = names
	cachedCapByName = byName
	return names, byName
end

const function capabilityNames(): { string }
	const names = ensureCapabilities()
	return names
end

const function capabilityContains(value: any, capability: any): boolean
	return value:Contains(capability) == true
end

const FACES = table.freeze({ "Right", "Top", "Back", "Left", "Bottom", "Front" })
const AXES = table.freeze({ "X", "Y", "Z" })

registerFlags("Faces", {
	names = function(): { string }
		return FACES
	end,
	holds = function(value: Faces, name: string): boolean
		return (value :: any)[name] == true
	end,
	make = function(names: { string }): Faces
		return Faces.new(table.unpack(itemsNamed(Enum.NormalId, names)))
	end,
})

registerFlags("Axes", {
	names = function(): { string }
		return AXES
	end,
	holds = function(value: Axes, name: string): boolean
		return (value :: any)[name] == true
	end,
	make = function(names: { string }): Axes
		return Axes.new(table.unpack(itemsNamed(Enum.Axis, names)))
	end,
})

registerFlags("SecurityCapabilities", {
	names = capabilityNames,
	holds = function(value: SecurityCapabilities, name: string): boolean
		const _, byName = ensureCapabilities()
		const capability = byName[name]
		if capability == nil then
			return false
		end
		const ok, contains = pcall(capabilityContains, value, capability)
		return ok and contains == true
	end,
	make = function(names: { string }): SecurityCapabilities
		const _, byName = ensureCapabilities()
		const items: { any } = {}
		for _, name in names do
			const cap = byName[name]
			if cap ~= nil then
				table.insert(items, cap)
			end
		end
		return SecurityCapabilities.new(table.unpack(items))
	end,
})

-- Spatial and coordinates ------------------------------------------------------------------------------------------

registerNumeric("Vector2", {
	count = 2,
	bounds = FLOAT32_BOUNDS,
	split = function(value: Vector2): { number }
		return { value.X, value.Y }
	end,
	join = function(n: { number }): Vector2
		return Vector2.new(n[1], n[2])
	end,
	default = function(): Vector2
		return Vector2.zero
	end,
})

registerNumeric("Vector3", {
	count = 3,
	bounds = FLOAT32_BOUNDS,
	split = vector3Parts,
	join = function(n: { number }): Vector3
		return Vector3.new(n[1], n[2], n[3])
	end,
	default = function(): Vector3
		return Vector3.zero
	end,
})

registerNumeric("Vector2int16", {
	count = 2,
	bounds = INT16_BOUNDS,
	split = function(value: Vector2int16): { number }
		return { value.X, value.Y }
	end,
	join = function(n: { number }): Vector2int16
		return Vector2int16.new(n[1], n[2])
	end,
	default = function(): Vector2int16
		return Vector2int16.new(0, 0)
	end,
})

registerNumeric("Vector3int16", {
	count = 3,
	bounds = INT16_BOUNDS,
	split = vector3Parts,
	join = function(n: { number }): Vector3int16
		return Vector3int16.new(n[1], n[2], n[3])
	end,
	default = function(): Vector3int16
		return Vector3int16.new(0, 0, 0)
	end,
})

registerCodec("CFrame", {
	format = function(value: CFrame): string
		return formatVector3(value.Position)
	end,
	typed = true,
	parse = function(text: string, valueType: ValueType, current: Value): (boolean, (CFrame | string)?)
		if trim(text) == "" and valueType.optional then
			return true, nil
		end
		const found = Codecs.numbers(text)
		if found ~= nil and (#found == 3 or #found == 12) and not withinFloat32(found) then
			return false, "Values exceed 32-bit float range"
		end
		if found ~= nil and #found == 3 then
			const base = if Codecs.typeTag(current) == "CFrame" and CFrameHelpers.isFinite(current :: CFrame)
				then current :: CFrame
				else CFrame.identity
			const nextFrame = CFrameHelpers.withPosition(base, Vector3.new(found[1], found[2], found[3]))
			if nextFrame == nil then
				return false, "Expected finite position coordinates"
			end
			return true, nextFrame
		elseif found ~= nil and #found == 12 then
			const pos = Vector3.new(found[1], found[2], found[3])
			const right = Vector3.new(found[4], found[7], found[10])
			const up = Vector3.new(found[5], found[8], found[11])
			const nextFrame = CFrameHelpers.orthonormalize(pos, right, up)
			if nextFrame == nil then
				return false, "Basis vectors must be non-zero and non-parallel"
			end
			return true, nextFrame
		end
		return false, "Expected 3 position values or 12 matrix components"
	end,
	default = function(): CFrame
		return CFrame.identity
	end,
	equal = function(a: CFrame, b: CFrame): boolean
		const ca = { a:GetComponents() }
		const cb = { b:GetComponents() }
		for index = 1, 12 do
			if not sameNumber(ca[index], cb[index]) then
				return false
			end
		end
		return true
	end,
})

const function clampOffset(value: number): number
	return math.clamp(math.round(value), -INT32, INT32_MAX)
end

const function withinInt32Offset(value: number): boolean
	return value >= -INT32 and value <= INT32_MAX
end

registerNumeric("UDim", {
	count = 2,
	bounds = FLOAT32_BOUNDS,
	split = function(value: UDim): { number }
		return { value.Scale, value.Offset }
	end,
	join = function(n: { number }): UDim
		return UDim.new(n[1], clampOffset(n[2]))
	end,
	parse = function(text: string): (boolean, (UDim | string)?)
		const found, why = Codecs.exactly(text, 2, FLOAT32_BOUNDS)
		if found == nil then
			return false, why
		elseif not withinInt32Offset(found[2]) then
			return false, `Offset must be between {-INT32} and {INT32_MAX}`
		end
		return true, UDim.new(found[1], math.round(found[2]))
	end,
	default = function(): UDim
		return UDim.new(0, 0)
	end,
})

registerNumeric("UDim2", {
	count = 4,
	bounds = FLOAT32_BOUNDS,
	format = formatUDim2,
	split = function(value: UDim2): { number }
		return { value.X.Scale, value.X.Offset, value.Y.Scale, value.Y.Offset }
	end,
	join = function(n: { number }): UDim2
		return UDim2.new(n[1], clampOffset(n[2]), n[3], clampOffset(n[4]))
	end,
	parse = function(text: string): (boolean, (UDim2 | string)?)
		const found, why = Codecs.exactly(text, 4, FLOAT32_BOUNDS)
		if found == nil then
			return false, why
		elseif not withinInt32Offset(found[2]) or not withinInt32Offset(found[4]) then
			return false, `Offset must be between {-INT32} and {INT32_MAX}`
		end
		return true, UDim2.new(found[1], math.round(found[2]), found[3], math.round(found[4]))
	end,
	default = function(): UDim2
		return UDim2.new(0, 0, 0, 0)
	end,
})

registerNumeric("Rect", {
	count = 4,
	bounds = FLOAT32_BOUNDS,
	split = function(value: Rect): { number }
		return { value.Min.X, value.Min.Y, value.Max.X, value.Max.Y }
	end,
	join = function(n: { number }): Rect
		return Rect.new(n[1], n[2], n[3], n[4])
	end,
	default = function(): Rect
		return Rect.new(0, 0, 0, 0)
	end,
})

registerNumeric("Path2DControlPoint", {
	count = 12,
	bounds = FLOAT32_BOUNDS,
	format = function(value: Path2DControlPoint): string
		return formatUDim2(value.Position)
	end,
	split = function(value: Path2DControlPoint): { number }
		const out = {}
		for _, part in { value.Position, value.LeftTangent, value.RightTangent } do
			table.insert(out, part.X.Scale)
			table.insert(out, part.X.Offset)
			table.insert(out, part.Y.Scale)
			table.insert(out, part.Y.Offset)
		end
		return out
	end,
	join = function(n: { number }): Path2DControlPoint
		const function at(first: number): UDim2
			return UDim2.new(n[first], clampOffset(n[first + 1]), n[first + 2], clampOffset(n[first + 3]))
		end
		return Path2DControlPoint.new(at(1), at(5), at(9))
	end,
	parse = false,
})

registerNumeric("Ray", {
	count = 6,
	bounds = FLOAT32_BOUNDS,
	split = function(value: Ray): { number }
		const o, d = value.Origin, value.Direction
		return { o.X, o.Y, o.Z, d.X, d.Y, d.Z }
	end,
	join = function(n: { number }): Ray
		return Ray.new(Vector3.new(n[1], n[2], n[3]), Vector3.new(n[4], n[5], n[6]))
	end,
	format = function(value: Ray): string
		return `{formatVector3(value.Origin)}; {formatVector3(value.Direction)}`
	end,
	default = function(): Ray
		return Ray.new(Vector3.zero, Vector3.new(0, 0, -1))
	end,
})

registerNumeric("Region3", {
	count = 6,
	bounds = FLOAT32_BOUNDS,
	format = function(value: Region3): string
		const center, size = value.CFrame.Position, value.Size
		return `{formatVector3(center - size / 2)}; {formatVector3(center + size / 2)}`
	end,
	split = function(value: Region3): { number }
		const center, size = value.CFrame.Position, value.Size
		const low, high = center - size / 2, center + size / 2
		return { low.X, low.Y, low.Z, high.X, high.Y, high.Z }
	end,
	join = function(n: { number }): Region3
		const a, b = Vector3.new(n[1], n[2], n[3]), Vector3.new(n[4], n[5], n[6])
		return Region3.new(a:Min(b), a:Max(b))
	end,
})

registerNumeric("Region3int16", {
	count = 6,
	bounds = INT16_BOUNDS,
	format = function(value: Region3int16): string
		return `{formatVector3(value.Min)}; {formatVector3(value.Max)}`
	end,
	split = function(value: Region3int16): { number }
		const low, high = value.Min, value.Max
		return { low.X, low.Y, low.Z, high.X, high.Y, high.Z }
	end,
	join = function(n: { number }): Region3int16
		const low = Vector3int16.new(math.min(n[1], n[4]), math.min(n[2], n[5]), math.min(n[3], n[6]))
		const high = Vector3int16.new(math.max(n[1], n[4]), math.max(n[2], n[5]), math.max(n[3], n[6]))
		return Region3int16.new(low, high)
	end,
})

-- Colors -----------------------------------------------------------------------------------------------------------

const function byte(channel: number): number
	if channel ~= channel or channel <= 0 then
		return 0
	elseif channel >= 1 then
		return 255
	end
	return math.clamp(math.round(channel * 255), 0, 255)
end

registerCodec("Color3", {
	format = function(value: Color3): string
		return `{byte(value.R)}, {byte(value.G)}, {byte(value.B)}`
	end,
	typed = true,
	parse = function(text: string): (boolean, (Color3 | string)?)
		const color = Codecs.color(text)
		if color == nil then
			return false, "Expected #RRGGBB or three numbers from 0 to 255"
		end
		return true, color
	end,
	default = function(): Color3
		return Color3.new(1, 1, 1)
	end,
	equal = sameColor3,
})

local brickByLower: { [string]: BrickColor }? = nil
const function brickLookup(): { [string]: BrickColor }
	if brickByLower ~= nil then
		return brickByLower
	end
	if (BrickColor :: any) == nil then
		return {}
	end
	const map: { [string]: BrickColor } = {}
	for index = 0, 127 do
		const ok, bc = pcall(BrickColor.palette, index)
		if ok and bc ~= nil then
			map[string.lower(bc.Name)] = bc
		end
	end
	for num = 1, 1032 do
		const ok, bc = pcall(BrickColor.new, num)
		if ok and bc ~= nil and bc.Number == num then
			const key = string.lower(bc.Name)
			if map[key] == nil then
				map[key] = bc
			end
		end
	end
	brickByLower = map
	return map
end

registerCodec("BrickColor", {
	format = function(value: BrickColor): string
		return value.Name
	end,
	typed = true,
	parse = function(text: string): (boolean, (BrickColor | string)?)
		const clean = trim(text)
		const number = tonumber(clean)
		if number ~= nil then
			const ok, brick = pcall(BrickColor.new, number)
			if ok and brick.Number == number then
				return true, brick
			end
			return false, "Unknown BrickColor number"
		end
		const lower = string.lower(clean)
		const ok, brick = pcall(BrickColor.new :: (name: string) -> BrickColor, clean)
		if ok and string.lower(brick.Name) == lower then
			return true, brick
		end
		const fallback = brickLookup()[lower]
		if fallback ~= nil then
			return true, fallback
		end
		return false, "Unknown BrickColor name"
	end,
	default = function(): BrickColor
		return BrickColor.new("Medium stone grey")
	end,
	equal = function(a: BrickColor, b: BrickColor): boolean
		return a.Number == b.Number and a.Name == b.Name
	end,
})

-- Ranges, physics, dates, and TweenInfo ----------------------------------------------------------------------------

registerNumeric("NumberRange", {
	count = 2,
	bounds = FLOAT32_BOUNDS,
	format = function(value: NumberRange): string
		return if value.Min == value.Max then Codecs.number(value.Min) else formatList({ value.Min, value.Max })
	end,
	split = function(value: NumberRange): { number }
		return { value.Min, value.Max }
	end,
	join = function(n: { number }): NumberRange
		return NumberRange.new(math.min(n[1], n[2]), math.max(n[1], n[2]))
	end,
	parse = function(text: string): (boolean, (NumberRange | string)?)
		const found = Codecs.numbers(text)
		if found ~= nil and (#found == 1 or #found == 2) then
			if not withinFloat32(found) then
				return false, "Values exceed 32-bit float range"
			end
			return true,
				if #found == 1
					then NumberRange.new(found[1])
					else NumberRange.new(math.min(found[1], found[2]), math.max(found[1], found[2]))
		end
		return false, "Expected 1 or 2 finite numbers"
	end,
	default = function(): NumberRange
		return NumberRange.new(0, 1)
	end,
})

const function readAcousticAbsorption(value: PhysicalProperties): number?
	const ok, absorption = pcall(function(): any
		return (value :: any).AcousticAbsorption
	end)
	return if ok and type(absorption) == "number" then absorption else nil
end

registerCodec("PhysicalProperties", {
	format = function(value: PhysicalProperties): string
		const values = {
			value.Density,
			value.Friction,
			value.Elasticity,
			value.FrictionWeight,
			value.ElasticityWeight,
		}
		const absorption = readAcousticAbsorption(value)
		if absorption ~= nil and absorption ~= 0 then
			table.insert(values, absorption)
		end
		return formatList(values)
	end,
	none = "Default",
	parse = function(text: string): (boolean, (PhysicalProperties | string)?)
		const lower = string.lower(trim(text))
		if lower == "" or lower == "default" then
			return true, nil
		end
		const f = Codecs.numbers(text)
		if f == nil or (#f ~= 3 and #f ~= 5 and #f ~= 6) then
			return false, "Expected 3, 5, or 6 physical property numbers"
		end
		if not withinFloat32(f) then
			return false, "PhysicalProperties values are out of range"
		end
		const nums = f
		local ok, physics = pcall(function(): PhysicalProperties
			if #nums == 3 then
				return PhysicalProperties.new(nums[1], nums[2], nums[3])
			elseif #nums == 6 then
				return (PhysicalProperties.new :: any)(nums[1], nums[2], nums[3], nums[4], nums[5], nums[6])
			end
			return PhysicalProperties.new(nums[1], nums[2], nums[3], nums[4], nums[5])
		end)
		if not ok and #nums == 6 and string.find(string.lower(tostring(physics)), "argument", 1, true) ~= nil then
			ok, physics = pcall(function(): PhysicalProperties
				return PhysicalProperties.new(nums[1], nums[2], nums[3], nums[4], nums[5])
			end)
		end
		if not ok then
			return false, "PhysicalProperties values are out of range"
		end
		return true, physics
	end,
	equal = function(a: PhysicalProperties, b: PhysicalProperties): boolean
		const aa = readAcousticAbsorption(a)
		const ab = readAcousticAbsorption(b)
		return sameNumber(a.Density, b.Density)
			and sameNumber(a.Friction, b.Friction)
			and sameNumber(a.Elasticity, b.Elasticity)
			and sameNumber(a.FrictionWeight, b.FrictionWeight)
			and sameNumber(a.ElasticityWeight, b.ElasticityWeight)
			and (if aa ~= nil or ab ~= nil then sameNumber(aa or 0, ab or 0) else true)
	end,
})

registerCodec("DateTime", {
	format = function(value: DateTime): string
		return value:ToIsoDate()
	end,
	typed = true,
	parse = function(text: string): (boolean, (DateTime | string)?)
		const clean = trim(text)
		if string.lower(clean) == "now" then
			return true, DateTime.fromUnixTimestampMillis(math.floor(Flux.Clock.wall() * 1000))
		end
		local iso = string.gsub(clean, "%s+", "T", 1)
		iso = string.gsub(iso, "(%d)[tT](%d)", "%1T%2", 1)
		iso = string.gsub(iso, "[zZ]$", "Z")
		if not string.find(iso, "T", 1, true) then
			iso ..= "T00:00:00"
		end
		if not string.find(iso, "Z$") and not string.find(iso, "[+-]%d%d:?%d%d$") then
			iso ..= "Z"
		end
		const ok, date = pcall(DateTime.fromIsoDate, iso)
		if ok and date ~= nil then
			return true, date
		end
		return false, "Expected ISO date/time or 'now'"
	end,
	default = function(): DateTime
		return DateTime.fromUnixTimestampMillis(math.floor(Flux.Clock.wall() * 1000))
	end,
	equal = function(a: DateTime, b: DateTime): boolean
		return a.UnixTimestampMillis == b.UnixTimestampMillis
	end,
})

registerCodec("TweenInfo", {
	format = function(value: TweenInfo): string
		const out = { `{Codecs.number(value.Time)} s`, value.EasingStyle.Name, value.EasingDirection.Name }
		if value.RepeatCount ~= 0 then
			table.insert(out, if value.RepeatCount < 0 then "repeats forever" else `repeats {value.RepeatCount}`)
		end
		if value.Reverses then
			table.insert(out, "reverses")
		end
		if value.DelayTime > 0 then
			table.insert(out, `after {Codecs.number(value.DelayTime)} s`)
		end
		return table.concat(out, ", ")
	end,
	default = function(): TweenInfo
		return TweenInfo.new(1)
	end,
	equal = function(a: TweenInfo, b: TweenInfo): boolean
		return sameNumber(a.Time, b.Time)
			and a.EasingStyle == b.EasingStyle
			and a.EasingDirection == b.EasingDirection
			and sameNumber(a.RepeatCount, b.RepeatCount)
			and a.Reverses == b.Reverses
			and sameNumber(a.DelayTime, b.DelayTime)
	end,
})

-- Sequences --------------------------------------------------------------------------------------------------------

const function ends(first: string, last: string): string
	return if first == last then first else `{first} → {last}`
end

registerCodec("NumberSequence", {
	format = function(value: NumberSequence): string
		const points = value.Keypoints
		return ends(Codecs.number(points[1].Value), Codecs.number(points[#points].Value))
	end,
	typed = true,
	parse = function(text: string): (boolean, (NumberSequence | string)?)
		const value = tonumber(trim(text))
		if value == nil or not math.isfinite(value) then
			return false, "Expected a finite number"
		elseif math.abs(value) > FLOAT32_MAX then
			return false, "Value exceeds 32-bit float range"
		end
		return true, NumberSequence.new(value)
	end,
	default = function(): NumberSequence
		return NumberSequence.new(0)
	end,
	equal = function(a: NumberSequence, b: NumberSequence): boolean
		const ka, kb = a.Keypoints, b.Keypoints
		if #ka ~= #kb then
			return false
		end
		for index = 1, #ka do
			const pa, pb = ka[index], kb[index]
			if
				not (
					sameNumber(pa.Time, pb.Time)
					and sameNumber(pa.Value, pb.Value)
					and sameNumber(pa.Envelope, pb.Envelope)
				)
			then
				return false
			end
		end
		return true
	end,
})

registerCodec("ColorSequence", {
	format = function(value: ColorSequence): string
		const points = value.Keypoints
		const function hex(color: Color3): string
			return "#" .. string.upper(color:ToHex())
		end
		return ends(hex(points[1].Value), hex(points[#points].Value))
	end,
	typed = true,
	parse = function(text: string): (boolean, (ColorSequence | string)?)
		const color = Codecs.color(text)
		if color == nil then
			return false, "Expected #RRGGBB or three numbers from 0 to 255"
		end
		return true, ColorSequence.new(color)
	end,
	default = function(): ColorSequence
		return ColorSequence.new(Color3.new(1, 1, 1))
	end,
	equal = function(a: ColorSequence, b: ColorSequence): boolean
		const ka, kb = a.Keypoints, b.Keypoints
		if #ka ~= #kb then
			return false
		end
		for index = 1, #ka do
			const pa, pb = ka[index], kb[index]
			if not (sameNumber(pa.Time, pb.Time) and sameColor3(pa.Value, pb.Value)) then
				return false
			end
		end
		return true
	end,
})

-- References, fonts, and content -----------------------------------------------------------------------------------

const function assetParse<T>(make: (uri: string) -> T)
	return function(text: string): (boolean, (T | string)?)
		const uri = Codecs.assetUri(text)
		if uri == nil then
			return false, "Expected asset id, content URI, or asset URL"
		end
		return true, make(uri)
	end
end

registerCodec("Font", {
	format = Codecs.fontName,
	default = function(): Font
		return Font.fromEnum(Enum.Font.SourceSans)
	end,
	equal = function(a: Font, b: Font): boolean
		return a.Family == b.Family and a.Weight == b.Weight and a.Style == b.Style
	end,
})

registerCodec("ContentId", {
	format = function(value: string): string
		if type(value) ~= "string" then
			error("[FluxInspect] ValueTypes: Expected content URI string", 2)
		end
		return value
	end,
	typed = true,
	parse = assetParse(function(uri: string): string
		return uri
	end),
	default = function(): string
		return ""
	end,
})

const function isOpaqueSource(src: any): boolean
	if src == nil then
		return false
	end
	if OPAQUE_CONTENT_SOURCE ~= nil and src == OPAQUE_CONTENT_SOURCE then
		return true
	end
	return (type(src) == "table" or Codecs.typeTag(src) == "EnumItem") and src.Name == "Opaque"
end

const function isOpaqueContent(value: Content): boolean
	return isOpaqueSource((value :: any).SourceType)
end

registerCodec("Content", {
	format = function(value: Content): string
		const uri = value.Uri
		if uri ~= nil then
			return uri
		end
		const object = value.Object
		if object ~= nil then
			return `{object.ClassName} (in memory)`
		end
		return if isOpaqueContent(value) then "Opaque (in memory)" else ""
	end,
	typed = true,
	parse = assetParse(Codecs.content),
	default = function(): Content
		return Content.none
	end,
	equal = function(a: Content, b: Content): boolean
		const aSrc: any = (a :: any).SourceType
		const bSrc: any = (b :: any).SourceType
		if aSrc ~= bSrc then
			return false
		end
		if isOpaqueSource(aSrc) then
			return false
		end
		return a.Uri == b.Uri and a.Object == b.Object
	end,
})

registerCodec("Instance", {
	format = function(value: Instance, describe: ((instance: Instance) -> string)?): string
		if Codecs.typeTag(value) ~= "Instance" and type(value) ~= "table" then
			error("[FluxInspect] ValueTypes: Expected an Instance", 2)
		end
		if describe ~= nil then
			const ok, text = pcall(describe, value)
			if ok and type(text) == "string" then
				return text
			end
		end
		const ok, name = pcall(function(): string
			return value.Name
		end)
		return if ok then name else "?"
	end,
	none = "None",
})

--[[
Frozen map of datatype kind names to registered `Codec<Value>` descriptors.
]]
Codecs.codecs = table.freeze(codecs)
--[[
Frozen map of multi-number datatype kind names (`Vector2`, `Vector3`, `UDim`, `UDim2`, `Rect`, `Ray`, `Region3`, etc.) to `Parts<Value>` descriptors.
]]
Codecs.parts = table.freeze(parts)
--[[
Frozen map of bitmask and flag-set datatype kind names (`Faces`, `Axes`, `SecurityCapabilities`) to `Flags<Value>` descriptors.
]]
Codecs.flags = table.freeze(flags)

Testing.register("ValueTypes", {
	reset = function()
		brickByLower = nil
		cachedCapNames = nil
		cachedCapByName = nil
		table.clear(availableOverrides)
	end,
	setAvailable = function(kind: string, available: boolean?)
		availableOverrides[kind] = available
	end,
})

return table.freeze(Codecs)
