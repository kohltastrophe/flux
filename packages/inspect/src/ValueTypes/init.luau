--!strict
--!optimize 2
--[[
Pure Roblox value schema, codecs, parsers, formatters, equality, defaults, parts, flag sets, and `CFrame` helpers.

```luau
const valueType = ValueTypes.typeFor("float")
```

[Open Documentation](https://flux.kohl.gg/guide/packages/inspect)
]]

const CFrameHelpers = require("@self/CFrame")
const Codecs = require("@self/Codecs")

--[[
Opaque value accepted and returned by `ValueTypes` formatters, parsers, defaults, and equality checks.

[Open Documentation](https://flux.kohl.gg/api/ValueTypes#value)
]]
export type Value = unknown
--[[
Asset kind hint (`"image"`, `"audio"`, `"mesh"`, `"animation"`, or `"other"`) attached to asset-backed `ValueType` entries.

[Open Documentation](https://flux.kohl.gg/api/ValueTypes#assetkind)
]]
export type AssetKind = "image" | "audio" | "mesh" | "animation" | "other"
--[[
Numeric validation constraints (`integer`, `min`, `max`) shared by number codecs and `Parts<T>` descriptors.

[Open Documentation](https://flux.kohl.gg/api/ValueTypes#bounds)
]]
export type Bounds = { read integer: boolean?, read min: number?, read max: number? }
--[[
Optional schema metadata (enum reference, class constraint, asset kind, numeric bounds, and string/nullability hints) on a `ValueType`.

[Open Documentation](https://flux.kohl.gg/api/ValueTypes#valuetypeoptions)
]]
export type ValueTypeOptions = {
	--[[
	Enum reference or enum name restricting an `EnumItem` value.

	[Open Documentation](https://flux.kohl.gg/api/ValueTypes#valuetypeoptions)
	]]
	enum: (Enum | string)?,
	--[[
	Required Roblox class name for an `Instance` reference value.

	[Open Documentation](https://flux.kohl.gg/api/ValueTypes#valuetypeoptions)
	]]
	className: string?,
	--[[
	Asset category hint (`"image"`, `"audio"`, `"mesh"`, `"animation"`, or `"other"`) for content properties.

	[Open Documentation](https://flux.kohl.gg/api/ValueTypes#valuetypeoptions)
	]]
	asset: AssetKind?,
	--[[
	Whether numeric parsing requires whole integers.

	[Open Documentation](https://flux.kohl.gg/api/ValueTypes#valuetypeoptions)
	]]
	integer: boolean?,
	--[[
	Inclusive lower bound enforced during numeric parsing.

	[Open Documentation](https://flux.kohl.gg/api/ValueTypes#valuetypeoptions)
	]]
	min: number?,
	--[[
	Inclusive upper bound enforced during numeric parsing.

	[Open Documentation](https://flux.kohl.gg/api/ValueTypes#valuetypeoptions)
	]]
	max: number?,
	--[[
	Suggested increment step for numeric sliders or spinboxes.

	[Open Documentation](https://flux.kohl.gg/api/ValueTypes#valuetypeoptions)
	]]
	step: number?,
	--[[
	Whether string inputs should allow multiple lines.

	[Open Documentation](https://flux.kohl.gg/api/ValueTypes#valuetypeoptions)
	]]
	multiline: boolean?,
	--[[
	Longest string `parse` accepts, in bytes. A character outside ASCII takes 2 to 4 bytes.

	[Open Documentation](https://flux.kohl.gg/api/ValueTypes#valuetypeoptions)
	]]
	maxLength: number?,
	--[[
	Whether empty input or `nil` is accepted (for example `OptionalCoordinateFrame` or `Instance`).

	[Open Documentation](https://flux.kohl.gg/api/ValueTypes#valuetypeoptions)
	]]
	optional: boolean?,
	--[[
	Original engine or alias type name preserved when `typeFor` normalizes an alias (such as `"int"` or `"float"`).

	[Open Documentation](https://flux.kohl.gg/api/ValueTypes#valuetypeoptions)
	]]
	name: string?,
}
--[[
Schema descriptor for a Roblox datatype or primitive (`kind` plus optional constraints from `ValueTypeOptions`).

[Open Documentation](https://flux.kohl.gg/api/ValueTypes#valuetype)
]]
export type ValueType = {
	kind: string,
} & ValueTypeOptions
--[[
Formatting, text parsing, default construction, and equality contract for a single `ValueType` kind `T`.

[Open Documentation](https://flux.kohl.gg/api/ValueTypes#codec)
]]
export type Codec<T> = {
	--[[
	Formats `value` as display text, optionally using `describe` for referenced `Instance` values.

	[Open Documentation](https://flux.kohl.gg/api/ValueTypes#codec)
	]]
	format: (value: T, describe: ((instance: Instance) -> string)?) -> string,
	--[[
	Display label returned by `ValueTypes.format` when `value` is `nil` (for example `"None"` or `"Default"`).

	[Open Documentation](https://flux.kohl.gg/api/ValueTypes#codec)
	]]
	none: string?,
	--[[
	Parses typed `text` into `(true, value)` or `(false, reason)`, taking what the text leaves out from `current`.

	[Open Documentation](https://flux.kohl.gg/api/ValueTypes#codec)
	]]
	parse: ((text: string, valueType: ValueType, current: Value) -> (boolean, (T | string)?))?,
	--[[
	Whether the datatype supports direct typed text editing in property inputs.

	[Open Documentation](https://flux.kohl.gg/api/ValueTypes#codec)
	]]
	typed: boolean?,
	--[[
	Returns a default starting value for `valueType`, or `nil` if none applies.

	[Open Documentation](https://flux.kohl.gg/api/ValueTypes#codec)
	]]
	default: ((valueType: ValueType) -> T?)?,
	--[[
	Custom equality predicate (for `NaN`-safe numeric comparisons, `Content`, or composite datatypes).

	[Open Documentation](https://flux.kohl.gg/api/ValueTypes#codec)
	]]
	equal: ((a: T, b: T) -> boolean)?,
}
--[[
Component splitter and joiner for multi-number datatypes (such as `Vector3`, `UDim2`, `Rect`, `Ray`, `Region3`).

[Open Documentation](https://flux.kohl.gg/api/ValueTypes#parts)
]]
export type Parts<T> = {
	--[[
	Number of numeric components returned by `split` and expected by `join`.

	[Open Documentation](https://flux.kohl.gg/api/ValueTypes#parts)
	]]
	count: number,
	--[[
	Numeric range and integer constraints enforced across components.

	[Open Documentation](https://flux.kohl.gg/api/ValueTypes#parts)
	]]
	bounds: Bounds?,
	--[[
	Extracts the numeric components of `value` in order.

	[Open Documentation](https://flux.kohl.gg/api/ValueTypes#parts)
	]]
	split: (value: T) -> { number },
	--[[
	Reconstructs a `T` from `parts` in the order produced by `split`.

	[Open Documentation](https://flux.kohl.gg/api/ValueTypes#parts)
	]]
	join: (parts: { number }) -> T,
}
--[[
Bitmask and flag-set inspection and construction contract for `Faces`, `Axes`, and `SecurityCapabilities`.

[Open Documentation](https://flux.kohl.gg/api/ValueTypes#flags)
]]
export type Flags<T> = {
	--[[
	Returns the ordered list of flag names supported by `T`.

	[Open Documentation](https://flux.kohl.gg/api/ValueTypes#flags)
	]]
	names: () -> { string },
	--[[
	Returns whether `value` has the named flag set.

	[Open Documentation](https://flux.kohl.gg/api/ValueTypes#flags)
	]]
	holds: (value: T, name: string) -> boolean,
	--[[
	Constructs a `T` value with only `names` enabled.

	[Open Documentation](https://flux.kohl.gg/api/ValueTypes#flags)
	]]
	make: (names: { string }) -> T,
}

const CODECS = Codecs.codecs
const PARTS = Codecs.parts
const FLAGS = Codecs.flags

const ATTRIBUTE_KINDS: { string } = table.freeze({
	"string",
	"boolean",
	"number",
	"UDim",
	"UDim2",
	"BrickColor",
	"Color3",
	"Vector2",
	"Vector3",
	"CFrame",
	"NumberSequence",
	"ColorSequence",
	"NumberRange",
	"Rect",
	"Font",
	"EnumItem",
	"TweenInfo",
})

const ValueTypes = {
	--[[
	Orthonormal `CFrame` construction, axis replacement, and finiteness helpers.

	[Open Documentation](https://flux.kohl.gg/api/ValueTypes#cframe)
	]]
	CFrame = CFrameHelpers,
	--[[
	Ordered list of Roblox datatype kind names supported for Instance attributes.

	[Open Documentation](https://flux.kohl.gg/api/ValueTypes#attribute-kinds)
	]]
	ATTRIBUTE_KINDS = ATTRIBUTE_KINDS,
}

--[[
Parses `text` for exactly `count` finite numbers matching optional `bounds`, returning `(numbers, nil)` or `(nil, reason)`.

[Open Documentation](https://flux.kohl.gg/api/ValueTypes#exactly)
]]
function ValueTypes.exactly(text: string, count: number, bounds: Bounds?): ({ number }?, string?)
	return Codecs.exactly(text, count, bounds)
end

--[[
Builds a `ValueType` from a Roblox engine or script type name (`"float"`, `"int"`, `"bool"`, `"Vector3"`, `"Content"`) with optional overrides.

[Open Documentation](https://flux.kohl.gg/api/ValueTypes#typefor)
]]
function ValueTypes.typeFor(name: string, extra: ValueTypeOptions?): ValueType
	return Codecs.typeFor(name, extra)
end

--[[
Infers a `ValueType` from a runtime value (`typeof`, attaching `enum` for `EnumItem`).

[Open Documentation](https://flux.kohl.gg/api/ValueTypes#typeof)
]]
function ValueTypes.typeOf(value: Value): ValueType
	return Codecs.typeOf(value)
end

--[[
Resolves an `EnumItem` `ValueType`'s `Enum` from either an `Enum` reference or its string name, returning `nil` if unknown.

[Open Documentation](https://flux.kohl.gg/api/ValueTypes#enumof)
]]
function ValueTypes.enumOf(valueType: ValueType): Enum?
	return Codecs.enumOf(valueType)
end

--[[
Returns all `EnumItem` entries of `enum`, or `{}` when `enum` is `nil` or invalid.

[Open Documentation](https://flux.kohl.gg/api/ValueTypes#itemsof)
]]
function ValueTypes.itemsOf(enum: Enum?): { EnumItem }
	return Codecs.itemsOf(enum)
end

--[[
Formats a number cleanly, handling `0`/`-0`, `nan`/`inf`/`-inf`, `>= 1e15` scientific notation, small magnitudes (`< 0.001`), and integers.
Errors when `value` is not a number.

[Open Documentation](https://flux.kohl.gg/api/ValueTypes#number)
]]
function ValueTypes.number(value: number): string
	if type(value) ~= "number" then
		error("[FluxInspect] ValueTypes: Expected a number", 2)
	end
	return Codecs.number(value)
end

--[[
Parses all finite numbers from `text` separated by commas, whitespace, brackets, or semicolons; returns `nil` if any token is non-numeric or non-finite.

[Open Documentation](https://flux.kohl.gg/api/ValueTypes#numbers)
]]
function ValueTypes.numbers(text: string): { number }?
	return Codecs.numbers(text)
end

--[[
Parses a `#RRGGBB` hex string or three `0..255` RGB channels into a `Color3`, returning `nil` on invalid input.

[Open Documentation](https://flux.kohl.gg/api/ValueTypes#color)
]]
function ValueTypes.color(text: string): Color3?
	return Codecs.color(text)
end

--[[
Formats a `Font` into a readable `"Family, Weight Style"` label, omitting `"Regular"` weight and `"Normal"` style.

[Open Documentation](https://flux.kohl.gg/api/ValueTypes#fontname)
]]
function ValueTypes.fontName(font: Font): string
	return Codecs.fontName(font)
end

--[[
Coerces `value` to a `Font`, falling back to `Enum.Font.SourceSans` when `value` is not a `Font`.
Errors outside Roblox when `Font` or `Enum` is unavailable.

[Open Documentation](https://flux.kohl.gg/api/ValueTypes#fontof)
]]
function ValueTypes.fontOf(value: Value): Font
	return Codecs.fontOf(value)
end

--[[
Normalizes numeric asset ids, `rbx*://` URIs, or Roblox catalog URLs into a content URI (`""` for blank input), returning `nil` if unrecognized.

[Open Documentation](https://flux.kohl.gg/api/ValueTypes#asseturi)
]]
function ValueTypes.assetUri(text: string): string?
	return Codecs.assetUri(text)
end

--[[
Converts a normalized URI string to a `Content` (`Content.none` when empty), falling back to `Flux.Compat.Content` in standalone Luau.

[Open Documentation](https://flux.kohl.gg/api/ValueTypes#content)
]]
function ValueTypes.content(uri: string): Content
	return Codecs.content(uri)
end

--[[
Returns `start` when it is already a `PhysicalProperties` value, or default `Plastic` `PhysicalProperties`.
Errors outside Roblox when `PhysicalProperties` is unavailable.

[Open Documentation](https://flux.kohl.gg/api/ValueTypes#physicsstart)
]]
function ValueTypes.physicsStart(start: Value): PhysicalProperties
	return Codecs.physicsStart(start)
end

--[[
Returns the registered codec for `kind`, or `nil` for read-only engine kinds (`ProtectedString`, `BinaryString`, etc.).

[Open Documentation](https://flux.kohl.gg/api/ValueTypes#codec-1)
]]
function ValueTypes.codec(kind: string): Codec<Value>?
	return CODECS[kind]
end

--[[
Returns component part splitters and joiners for multi-number kinds (`Vector3`, `UDim2`, `Rect`, etc.), or `nil`.

[Open Documentation](https://flux.kohl.gg/api/ValueTypes#parts-1)
]]
function ValueTypes.parts(kind: string): Parts<Value>?
	return PARTS[kind]
end

--[[
Returns flag metadata (`names`, `holds`, `make`) for bitmask and set kinds (`Faces`, `Axes`, `SecurityCapabilities`), or `nil`.

[Open Documentation](https://flux.kohl.gg/api/ValueTypes#flagkind)
]]
function ValueTypes.flagKind(kind: string): Flags<Value>?
	return FLAGS[kind]
end

--[[
Returns whether `valueType.kind` has both a registered codec and runtime constructor support in the current environment.

[Open Documentation](https://flux.kohl.gg/api/ValueTypes#editable)
]]
function ValueTypes.editable(valueType: ValueType): boolean
	return CODECS[valueType.kind] ~= nil and Codecs.isAvailable(valueType.kind)
end

--[[
Returns whether `valueType.kind` supports direct typed text input editing in the current environment.

[Open Documentation](https://flux.kohl.gg/api/ValueTypes#typed)
]]
function ValueTypes.typed(valueType: ValueType): boolean
	const codec = CODECS[valueType.kind]
	return codec ~= nil and codec.typed == true and Codecs.isAvailable(valueType.kind)
end

--[[
Formats `value` using `valueType.kind`'s codec when compatible, falling back to its runtime tag codec or `tostring`.
Whole-number types such as `int64` show every digit up to 2^53.
For `nil`, returns `codec.none` when defined or `""`.

[Open Documentation](https://flux.kohl.gg/api/ValueTypes#format)
]]
function ValueTypes.format(value: Value, valueType: ValueType?, describe: ((instance: Instance) -> string)?): string
	if value == nil then
		const codec = CODECS[if valueType ~= nil then valueType.kind else "nil"]
		return if codec ~= nil and codec.none ~= nil then codec.none else ""
	end
	if valueType ~= nil then
		if valueType.integer and type(value) == "number" then
			return Codecs.exact(value)
		end
		const preferred = CODECS[valueType.kind]
		if preferred ~= nil then
			const ok, text = pcall(preferred.format, value, describe)
			if ok and type(text) == "string" then
				return text
			end
		end
	end
	const tag = Codecs.typeTag(value)
	const codec = CODECS[tag]
	if codec ~= nil then
		const ok, text = pcall(codec.format, value, describe)
		if ok and type(text) == "string" then
			return text
		end
	end
	const ok, text = pcall(tostring, value)
	return if ok then text else tag
end

--[[
Parses typed `text` into a value of `valueType`. `current` fills in what the text leaves out: `CFrame` rotation, and
the full precision of any number, color channel, or date typed back the way `format` shows it.
Float numbers, `Vector2`, and `Vector3` accept `inf` and `-inf` where no bound rules them out. NaN is always rejected.
Returns `(true, value)` on success or `(false, reason)` on failure.

[Open Documentation](https://flux.kohl.gg/api/ValueTypes#parse)
]]
function ValueTypes.parse(text: string, valueType: ValueType, current: Value): (boolean, (Value | string)?)
	if not Codecs.isAvailable(valueType.kind) then
		return false, "Datatype unavailable outside Roblox"
	end
	const codec = CODECS[valueType.kind]
	const parse = if codec ~= nil then codec.parse else nil
	if parse == nil then
		return false, "Value cannot be parsed from text"
	end
	const ok, parsed, value = pcall(parse, text, valueType, current)
	if not ok then
		return false, tostring(parsed)
	end
	return parsed == true, value
end

--[[
Returns a starting value for a newly created attribute or optional property, or `nil` when unavailable or unsupported.

[Open Documentation](https://flux.kohl.gg/api/ValueTypes#default)
]]
function ValueTypes.default(valueType: ValueType): Value
	if not Codecs.isAvailable(valueType.kind) then
		return nil
	end
	const codec = CODECS[valueType.kind]
	const start = if codec ~= nil then codec.default else nil
	if start == nil then
		return nil
	end
	const ok, value = pcall(start, valueType)
	return if ok then value else nil
end

--[[
Returns whether `a` and `b` match, including `NaN` self-equality and `Content` URI/Object equality via registered codecs.

[Open Documentation](https://flux.kohl.gg/api/ValueTypes#equal)
]]
function ValueTypes.equal(a: Value, b: Value): boolean
	if a == b then
		return true
	end
	const kind = Codecs.typeTag(a)
	if kind ~= Codecs.typeTag(b) then
		return false
	end
	const codec = CODECS[kind]
	const same = if codec ~= nil then codec.equal else nil
	return same ~= nil and same(a, b)
end

return table.freeze(ValueTypes)
