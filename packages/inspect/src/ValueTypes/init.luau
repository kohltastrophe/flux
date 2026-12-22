--!strict
--[[
Pure Roblox value schema, codecs, parsers, formatters, equality, defaults, parts, flag sets, and `CFrame` helpers.

```luau
local valueType = ValueTypes.typeFor("float")
```

[Open Documentation](https://flux.kohl.gg/guide/packages/inspect)
]]

const CFrameHelpers = require("@self/CFrame")
const Codecs = require("@self/Codecs")

--[[
Opaque value accepted and returned by `ValueTypes` formatters, parsers, defaults, and equality checks.

[Open Documentation](https://flux.kohl.gg/api/ValueTypes#value)
]]
export type Value = Codecs.Value
--[[
Asset kind hint (`"image"`, `"audio"`, `"mesh"`, `"animation"`, or `"other"`) attached to asset-backed `ValueType` entries.

[Open Documentation](https://flux.kohl.gg/api/ValueTypes#assetkind)
]]
export type AssetKind = Codecs.AssetKind
--[[
Numeric validation constraints (`integer`, `min`, `max`) shared by number codecs and `Parts<T>` descriptors.

[Open Documentation](https://flux.kohl.gg/api/ValueTypes#bounds)
]]
export type Bounds = Codecs.Bounds
--[[
Optional schema metadata (enum reference, class constraint, asset kind, numeric bounds, and string/nullability hints) on a `ValueType`.

[Open Documentation](https://flux.kohl.gg/api/ValueTypes#valuetypeoptions)
]]
export type ValueTypeOptions = Codecs.ValueTypeOptions
--[[
Schema descriptor for a Roblox datatype or primitive (`kind` plus optional constraints from `ValueTypeOptions`).

[Open Documentation](https://flux.kohl.gg/api/ValueTypes#valuetype)
]]
export type ValueType = Codecs.ValueType
--[[
Formatting, text parsing, default construction, and equality contract for a single `ValueType` kind `T`.

[Open Documentation](https://flux.kohl.gg/api/ValueTypes#codec)
]]
export type Codec<T> = Codecs.Codec<T>
--[[
Component splitter and joiner for multi-number datatypes (`Vector3`, `UDim2`, `Rect`, `Ray`, `Region3`).

[Open Documentation](https://flux.kohl.gg/api/ValueTypes#parts)
]]
export type Parts<T> = Codecs.Parts<T>
--[[
Bitmask and flag-set inspection and construction contract for `Faces`, `Axes`, and `SecurityCapabilities`.

[Open Documentation](https://flux.kohl.gg/api/ValueTypes#flags)
]]
export type Flags<T> = Codecs.Flags<T>

const CODECS = Codecs.codecs
const PARTS = Codecs.parts
const FLAGS = Codecs.flags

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
	ATTRIBUTE_KINDS = Codecs.ATTRIBUTE_KINDS,
	--[[
	Parses `text` for exactly `count` finite numbers matching optional `bounds`, returning `(numbers, nil)` or `(nil, reason)`.

	[Open Documentation](https://flux.kohl.gg/api/ValueTypes#exactly)
	]]
	exactly = Codecs.exactly,
	--[[
	Builds a `ValueType` from a Roblox engine or script type name (`"float"`, `"int"`, `"bool"`, `"Vector3"`, `"Content"`) with optional overrides.

	[Open Documentation](https://flux.kohl.gg/api/ValueTypes#typefor)
	]]
	typeFor = Codecs.typeFor,
	--[[
	Infers a `ValueType` from a runtime value (`typeof`, attaching `enum` for `EnumItem`).

	[Open Documentation](https://flux.kohl.gg/api/ValueTypes#typeof)
	]]
	typeOf = Codecs.typeOf,
	--[[
	Resolves an `EnumItem` `ValueType`'s `Enum` from either an `Enum` reference or its string name, returning `nil` if unknown.

	[Open Documentation](https://flux.kohl.gg/api/ValueTypes#enumof)
	]]
	enumOf = Codecs.enumOf,
	--[[
	Returns all `EnumItem` entries of `enum`, or `{}` when `enum` is `nil` or invalid.

	[Open Documentation](https://flux.kohl.gg/api/ValueTypes#itemsof)
	]]
	itemsOf = Codecs.itemsOf,
	--[[
	Formats a number cleanly, handling `0`/`-0`, `nan`/`inf`/`-inf`, `>= 1e15` scientific notation, small magnitudes (`< 0.001`), and integers.

	[Open Documentation](https://flux.kohl.gg/api/ValueTypes#number)
	]]
	number = Codecs.number,
	--[[
	Parses all finite numbers from `text` separated by commas, whitespace, brackets, or semicolons; returns `nil` if any token is non-numeric or non-finite.

	[Open Documentation](https://flux.kohl.gg/api/ValueTypes#numbers)
	]]
	numbers = Codecs.numbers,
	--[[
	Parses a `#RRGGBB` hex string or three `0..255` RGB channels into a `Color3`, returning `nil` on invalid input.

	[Open Documentation](https://flux.kohl.gg/api/ValueTypes#color)
	]]
	color = Codecs.color,
	--[[
	Formats a `Font` into a readable `"Family, Weight Style"` label, omitting `"Regular"` weight and `"Normal"` style.

	[Open Documentation](https://flux.kohl.gg/api/ValueTypes#fontname)
	]]
	fontName = Codecs.fontName,
	--[[
	Coerces `value` to a `Font`, falling back to `Enum.Font.SourceSans` when `value` is not a `Font`.

	[Open Documentation](https://flux.kohl.gg/api/ValueTypes#fontof)
	]]
	fontOf = Codecs.fontOf,
	--[[
	Normalizes numeric asset ids, `rbx*://` URIs, or Roblox catalog URLs into a content URI (`""` for blank input), returning `nil` if unrecognized.

	[Open Documentation](https://flux.kohl.gg/api/ValueTypes#asseturi)
	]]
	assetUri = Codecs.assetUri,
	--[[
	Converts a normalized URI string to a `Content` (`Content.none` when empty). Errors outside Roblox if `Content` is unavailable.

	[Open Documentation](https://flux.kohl.gg/api/ValueTypes#content)
	]]
	content = Codecs.content,
	--[[
	Returns `start` when it is already a `PhysicalProperties` instance, or default `Plastic` `PhysicalProperties`. Errors outside Roblox if unavailable.

	[Open Documentation](https://flux.kohl.gg/api/ValueTypes#physicsstart)
	]]
	physicsStart = Codecs.physicsStart,
}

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
For `nil`, returns `codec.none` when defined or `""`.

[Open Documentation](https://flux.kohl.gg/api/ValueTypes#format)
]]
function ValueTypes.format(value: Value, valueType: ValueType?, describe: ((instance: Instance) -> string)?): string
	if value == nil then
		const codec = CODECS[if valueType ~= nil then valueType.kind else "nil"]
		return if codec ~= nil and codec.none ~= nil then codec.none else ""
	end
	if valueType ~= nil then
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
Parses typed `text` into a value of `valueType`, using `current` when preserving partial fields such as `CFrame` rotation.
Returns `(true, value)` on success or `(false, reason)` on failure.

[Open Documentation](https://flux.kohl.gg/api/ValueTypes#parse)
]]
function ValueTypes.parse(text: string, valueType: ValueType, current: Value?): (boolean, (Value | string)?)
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
