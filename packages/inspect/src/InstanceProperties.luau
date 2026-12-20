--!strict
--!optimize 2
--[[
Live instance `ExplorerTypes.PropertyAdapter`: discovers class properties via `ReflectionService`, maps them to
`ValueTypes`, reads/writes properties, attributes, and tags, and monitors active selections via a shared poll loop.

```luau
const properties = InstanceProperties.adapter({
	instance = function(id) return instances[id] end,
})
```

[Open Documentation](https://flux.kohl.gg/guide/packages/inspect)
]]

const ExplorerTypes = require("./ExplorerTypes")
const Flux = require("./Flux")
const Testing = require("./Testing")
const ValueTypes = require("./ValueTypes")

--- @ignore
type PropertyInfo = ExplorerTypes.PropertyInfo
--- @ignore
type ValueType = ValueTypes.ValueType

--[[
Property-adapter options accepted inline under `InstanceTree.Options.properties` without providing an `instance` resolver.
Default write handlers enforce `canEdit`, `locked`, `writable`, and reflected `readOnly` checks; custom write callbacks
(`set`, `setAttribute`, `renameAttribute`, `addTag`, `removeTag`) bypass those default guards.

[Open Documentation](https://flux.kohl.gg/api/InstanceProperties#treeoptions)
]]
export type TreeOptions = {
	--[[
	Custom property write handler overriding the default write path and its built-in guards.

	[Open Documentation](https://flux.kohl.gg/api/InstanceProperties#treeoptions)
	]]
	set: ((instances: { Instance }, name: string, value: ValueTypes.Value) -> (boolean, string?))?,
	--[[
	Custom attribute write handler overriding the default `SetAttribute` path and its built-in guards.

	[Open Documentation](https://flux.kohl.gg/api/InstanceProperties#treeoptions)
	]]
	setAttribute: ((instances: { Instance }, name: string, value: ValueTypes.Value) -> (boolean, string?))?,
	--[[
	Custom attribute rename handler overriding the default rename path and its built-in guards.

	[Open Documentation](https://flux.kohl.gg/api/InstanceProperties#treeoptions)
	]]
	renameAttribute: ((instances: { Instance }, from: string, to: string) -> (boolean, string?))?,
	--[[
	Custom tag addition handler overriding the default `AddTag` path and its built-in guards.

	[Open Documentation](https://flux.kohl.gg/api/InstanceProperties#treeoptions)
	]]
	addTag: ((instances: { Instance }, tag: string) -> (boolean, string?))?,
	--[[
	Custom tag removal handler overriding the default `RemoveTag` path and its built-in guards.

	[Open Documentation](https://flux.kohl.gg/api/InstanceProperties#treeoptions)
	]]
	removeTag: ((instances: { Instance }, tag: string) -> (boolean, string?))?,
	--[[
	Instance-level lock predicate returning a read-only reason string when `instance` cannot be modified.

	[Open Documentation](https://flux.kohl.gg/api/InstanceProperties#treeoptions)
	]]
	locked: ((instance: Instance) -> string?)?,
	--[[
	Per-property write predicate returning a read-only reason string when `info` cannot be written on `instance`.

	[Open Documentation](https://flux.kohl.gg/api/InstanceProperties#treeoptions)
	]]
	writable: ((instance: Instance, info: PropertyInfo) -> string?)?,
	--[[
	Security context passed to `ReflectionService:GetPropertiesOfClass` (used as part of the reflection cache key).

	[Open Documentation](https://flux.kohl.gg/api/InstanceProperties#treeoptions)
	]]
	security: unknown?,
	--[[
	Custom formatter converting a referenced `Instance` to a display label in `describe`.

	[Open Documentation](https://flux.kohl.gg/api/InstanceProperties#treeoptions)
	]]
	describe: ((instance: Instance) -> string)?,
	--[[
	Poll interval in seconds for silent properties and tags on watched instances (defaults to `1`).

	[Open Documentation](https://flux.kohl.gg/api/InstanceProperties#treeoptions)
	]]
	interval: number?,
	--[[
	Maximum number of watched instances polled simultaneously before queuing extras (defaults to `WATCH_LIMIT`).

	[Open Documentation](https://flux.kohl.gg/api/InstanceProperties#treeoptions)
	]]
	watchLimit: number?,
	--[[
	Reactive flag controlling whether default property, attribute, and tag writes are permitted.

	[Open Documentation](https://flux.kohl.gg/api/InstanceProperties#treeoptions)
	]]
	canEdit: Flux.Reactive<boolean>?,
}

--[[
Configuration table accepted by `InstanceProperties.adapter`.

[Open Documentation](https://flux.kohl.gg/api/InstanceProperties#options)
]]
export type Options = TreeOptions & {
	--[[
	Resolves an explorer `id` to its live `Instance`, or `nil` when missing or removed.

	[Open Documentation](https://flux.kohl.gg/api/InstanceProperties#options)
	]]
	instance: (id: string) -> Instance?,
}

--[[
Live instance property adapter handle returned by `InstanceProperties.adapter`.

[Open Documentation](https://flux.kohl.gg/api/InstanceProperties#adapter)
]]
export type Adapter = {
	--[[
	Returns reflected `PropertyInfo` entries for `id`, applying `locked` and `writable` guards.

	[Open Documentation](https://flux.kohl.gg/api/InstanceProperties#adapter)
	]]
	read properties: (id: string) -> { PropertyInfo },
	--[[
	Reads the current value of property `name` on `id`, returning `nil` if unreadable or missing.

	[Open Documentation](https://flux.kohl.gg/api/InstanceProperties#adapter)
	]]
	read get: (id: string, name: string) -> ValueTypes.Value,
	--[[
	Subscribes to property, attribute (`ATTRIBUTES`), and tag (`TAGS`) changes on `id`, returning an unsubscribe callback.

	[Open Documentation](https://flux.kohl.gg/api/InstanceProperties#adapter)
	]]
	read watch: (id: string, changed: (name: string?) -> ()) -> () -> (),
	--[[
	Writes `value` to property `name` across `ids`, returning `(ok, reason)`.

	[Open Documentation](https://flux.kohl.gg/api/InstanceProperties#adapter)
	]]
	read set: (ids: { string }, name: string, value: ValueTypes.Value) -> (boolean, string?),
	--[[
	Returns `(found, defaultValue)` for property `name` on `id` using a cached template instance.

	[Open Documentation](https://flux.kohl.gg/api/InstanceProperties#adapter)
	]]
	read default: (id: string, name: string) -> (boolean, ValueTypes.Value),
	--[[
	Returns a fallback display value for `name` when the stored property value is `nil`.

	[Open Documentation](https://flux.kohl.gg/api/InstanceProperties#adapter)
	]]
	read fallback: (id: string, name: string) -> ValueTypes.Value,
	--[[
	Returns a table of attributes keyed by attribute name on `id`.

	[Open Documentation](https://flux.kohl.gg/api/InstanceProperties#adapter)
	]]
	read attributes: (id: string) -> { [string]: ValueTypes.Value },
	--[[
	Sets or clears (`nil`) attribute `name` across `ids`, returning `(ok, reason)`.

	[Open Documentation](https://flux.kohl.gg/api/InstanceProperties#adapter)
	]]
	read setAttribute: (ids: { string }, name: string, value: ValueTypes.Value) -> (boolean, string?),
	--[[
	Renames attribute `from` to `to` across `ids`, returning `(ok, reason)`.

	[Open Documentation](https://flux.kohl.gg/api/InstanceProperties#adapter)
	]]
	read renameAttribute: (ids: { string }, from: string, to: string) -> (boolean, string?),
	--[[
	Returns the list of `CollectionService` tags on `id`.

	[Open Documentation](https://flux.kohl.gg/api/InstanceProperties#adapter)
	]]
	read tags: (id: string) -> { string },
	--[[
	Adds `tag` to `ids`, returning `(ok, reason)`.

	[Open Documentation](https://flux.kohl.gg/api/InstanceProperties#adapter)
	]]
	read addTag: (ids: { string }, tag: string) -> (boolean, string?),
	--[[
	Removes `tag` from `ids`, returning `(ok, reason)`.

	[Open Documentation](https://flux.kohl.gg/api/InstanceProperties#adapter)
	]]
	read removeTag: (ids: { string }, tag: string) -> (boolean, string?),
	--[[
	Resolves explorer `id` back to its underlying `Instance`, or `nil` if unmapped.

	[Open Documentation](https://flux.kohl.gg/api/InstanceProperties#adapter)
	]]
	read resolve: (id: string) -> Instance?,
	--[[
	Formats an arbitrary value or `Instance` reference into a display string.

	[Open Documentation](https://flux.kohl.gg/api/InstanceProperties#adapter)
	]]
	read describe: (value: ValueTypes.Value) -> string,
	--[[
	Returns `(displayName, className)` for `id`.

	[Open Documentation](https://flux.kohl.gg/api/InstanceProperties#adapter)
	]]
	read label: (id: string) -> (string, string?),
	--[[
	Optional custom Studio category display order overriding `ExplorerTypes.CATEGORIES`.

	[Open Documentation](https://flux.kohl.gg/api/InstanceProperties#adapter)
	]]
	read categories: { string }?,
	--[[
	Reactive flag controlling whether property, attribute, and tag edits are permitted.

	[Open Documentation](https://flux.kohl.gg/api/InstanceProperties#adapter)
	]]
	read canEdit: Flux.Reactive<boolean>?,
	--[[
	Suspends or resumes silent-property and tag polling for active watches.

	[Open Documentation](https://flux.kohl.gg/api/InstanceProperties#adapter)
	]]
	read setActive: (active: boolean) -> (),
	--[[
	Destroys the adapter's owning scope, stopping all watches, silent-property polling, and cached template instances.

	[Open Documentation](https://flux.kohl.gg/api/InstanceProperties#adapter)
	]]
	read Destroy: (self: unknown) -> (),
}

const InstanceProperties = {}

--[[
Default maximum number of simultaneously watched instances polled for silent properties and tags (`20`).

[Open Documentation](https://flux.kohl.gg/api/InstanceProperties#watch-limit)
]]
InstanceProperties.WATCH_LIMIT = 20
--[[
Read-only message attached to the `Parent` property and returned when attempting to write `Parent` directly.

[Open Documentation](https://flux.kohl.gg/api/InstanceProperties#parent)
]]
InstanceProperties.PARENT = "Parent cannot be modified from properties"

const READ_ONLY = "Property is read-only"
const NEEDS_MORE = "Insufficient security capability to write property"
const EDITING_DISABLED = "Editing is disabled"
const WRITE_GUARD_FAILED = "Write guard failed"
const NIL_SENTINEL: any = newproxy(false)

--[[
Known numeric engine bounds keyed by `"ClassName.PropertyName"` first, then universal property name.

[Open Documentation](https://flux.kohl.gg/api/InstanceProperties#ranges)
]]
InstanceProperties.RANGES = table.freeze({
	Transparency = { 0, 1 },
	BackgroundTransparency = { 0, 1 },
	TextTransparency = { 0, 1 },
	TextStrokeTransparency = { 0, 1 },
	ImageTransparency = { 0, 1 },
	ScrollBarImageTransparency = { 0, 1 },
	GroupTransparency = { 0, 1 },
	Reflectance = { 0, 1 },
	LightEmission = { 0, 1 },
	LightInfluence = { 0, 1 },
	["ParticleEmitter.TimeScale"] = { 0, 1 },
	["Camera.FieldOfView"] = { 1, 120 },
	["Sound.Volume"] = { 0, 10 },
	["SoundGroup.Volume"] = { 0, 10 },
} :: { [string]: { number } })

const RANGED_CLASSES: { [string]: true } = {
	ParticleEmitter = true,
	Camera = true,
	Sound = true,
	SoundGroup = true,
}

const ASSET_KINDS: { [string]: string } = {
	Image = "image",
	Decal = "image",
	TShirt = "image",
	Audio = "audio",
	Mesh = "mesh",
	MeshPart = "mesh",
	Animation = "animation",
	Video = "other",
}

const ENGINE_NAMES: { [string]: boolean } = {
	int = true,
	int64 = true,
	float = true,
	double = true,
	bool = true,
	ContentId = true,
	ProtectedString = true,
	OptionalCoordinateFrame = true,
}

--[[
Maps a reflected `ReflectionType` descriptor and optional `Enum.AssetType` into a `ValueTypes.ValueType`.

[Open Documentation](https://flux.kohl.gg/api/InstanceProperties#valuetype)
]]
function InstanceProperties.valueType(reflected: unknown, contentType: unknown?): ValueType
	const reflectedTbl = if type(reflected) == "table" then reflected :: { [string]: any } else nil
	const engine = if reflectedTbl ~= nil then reflectedTbl.EngineType else nil
	const scriptType = if reflectedTbl ~= nil then reflectedTbl.ScriptType else nil
	if engine == "Enum" then
		return { kind = "EnumItem", enum = (reflectedTbl :: { [string]: any }).EnumType }
	elseif engine == "RefType" then
		return { kind = "Instance", className = (reflectedTbl :: { [string]: any }).InstanceType, optional = true }
	end
	const name = if engine ~= nil and (ENGINE_NAMES[engine] or scriptType == nil) then engine else scriptType
	local extra: { [string]: any }? = nil
	if contentType ~= nil then
		const assetName = if ValueTypes.typeOf(contentType).kind == "EnumItem"
			then (contentType :: EnumItem).Name
			else tostring(contentType)
		extra = { asset = ASSET_KINDS[assetName] or "other" }
	end
	return ValueTypes.typeFor(tostring(name or reflected), extra)
end

const function callContains(capabilities: any, needed: any): boolean
	return capabilities:Contains(needed)
end

const function contains(capabilities: any, needed: any): boolean
	if needed == nil then
		return false
	end
	const ok, has = pcall(callContains, capabilities, needed)
	return ok and has
end

--[[
Engine property category names omitted from `InstanceProperties.reflect` results (`EventReplicator`, `Internal`, `Debug`, `RenderingTest`).

[Open Documentation](https://flux.kohl.gg/api/InstanceProperties#hidden-categories)
]]
InstanceProperties.HIDDEN_CATEGORIES = table.freeze({
	EventReplicator = true,
	Internal = true,
	Debug = true,
	RenderingTest = true,
} :: { [string]: boolean })

--- @ignore
type ActiveEntry = {
	waitQueueState: () -> (number, number, number),
}

const reflectCache: { [string]: { [string]: { PropertyInfo } } } = {}
const readableCache: { [string]: { [string]: { PropertyInfo } } } = {}
const reflectByNameCache: { [{ PropertyInfo }]: { [string]: PropertyInfo } } =
	setmetatable({} :: any, { __mode = "k" }) :: any

const function byPropertyName(a: PropertyInfo, b: PropertyInfo): boolean
	return a.name < b.name
end

const function getPropertyMap(list: { PropertyInfo }): { [string]: PropertyInfo }
	const cached = reflectByNameCache[list]
	if cached ~= nil then
		return cached
	end
	const map: { [string]: PropertyInfo } = {}
	for i = 1, #list do
		const item = list[i]
		map[item.name] = item
	end
	reflectByNameCache[list] = map
	return map
end
const activeAdapters: { [Adapter]: ActiveEntry } = setmetatable({} :: any, { __mode = "k" }) :: any
local mockReflectionService: any? = nil
local mockSecurity: any? = nil
local mockInstanceNew: ((string) -> any)? = nil
local lastCaps: any = nil
local lastCapsKey: string? = nil
local prevCaps: any = nil
local prevCapsKey: string? = nil
const EMPTY_PROPERTIES: { PropertyInfo } = table.freeze({}) :: { PropertyInfo }

const function readProp(instance: Instance, prop: string): any
	return (instance :: any)[prop]
end

const function readTags(instance: Instance): { string }
	return instance:GetTags()
end

const function readAttributes(instance: Instance): { [string]: any }
	return instance:GetAttributes()
end

const function readAttribute(instance: Instance, name: string): any
	return instance:GetAttribute(name)
end

const function readFullName(instance: Instance): string
	return instance:GetFullName()
end

const function isValueBaseInstance(instance: Instance): boolean
	return instance:IsA("ValueBase")
end

const function destroyRaw(obj: any)
	obj:Destroy()
end

const function safeDestroy(obj: any)
	if obj ~= nil then
		const _ok = pcall(destroyRaw, obj)
	end
end

const function securityCacheKey(caps: any): string
	if caps == nil then
		return "default"
	end
	if lastCaps ~= nil and caps == lastCaps then
		return lastCapsKey :: string
	end
	if prevCaps ~= nil and caps == prevCaps then
		const hitKey = prevCapsKey :: string
		prevCaps, prevCapsKey = lastCaps, lastCapsKey
		lastCaps, lastCapsKey = caps, hitKey
		return hitKey
	end
	const flagKind = ValueTypes.flagKind("SecurityCapabilities")
	const names = if flagKind ~= nil then flagKind.names() else {}
	local key: string
	if #names > 0 then
		const held: { string } = {}
		for _, name in names do
			if flagKind ~= nil and flagKind.holds(caps, name) then
				table.insert(held, name)
			end
		end
		key = `caps:{table.concat(held, ",")}`
	else
		key = `custom:{tostring(caps)}`
	end
	prevCaps, prevCapsKey = lastCaps, lastCapsKey
	lastCaps, lastCapsKey = caps, key
	return key
end

const function readable(list: { PropertyInfo }, sample: Instance): { PropertyInfo }
	const out: { PropertyInfo } = {}
	for _, info in list do
		if pcall(readProp, sample, info.name) then
			table.insert(out, info)
		end
	end
	return table.freeze(out)
end

--[[
Returns reflected `PropertyInfo` entries for `className` under `security`, sorted alphabetically and cached per security capability key.
When `sample` is provided, filters out properties that error when read on `sample`.

[Open Documentation](https://flux.kohl.gg/api/InstanceProperties#reflect)
]]
function InstanceProperties.reflect(className: string, security: unknown?, sample: Instance?): { PropertyInfo }
	local currentCaps: any = nil
	if security == nil or sample ~= nil then
		if (SecurityCapabilities :: any) ~= nil then
			const okCaps, current = pcall((SecurityCapabilities :: any).fromCurrent)
			currentCaps = if okCaps then current else nil
		elseif game == nil and mockSecurity ~= nil then
			currentCaps = if type(mockSecurity) == "function" then (mockSecurity :: () -> any)() else mockSecurity
		end
	end
	const caps: any = if security ~= nil then security else currentCaps
	const cacheKey = securityCacheKey(caps)
	local readableKey = cacheKey
	if sample ~= nil and security ~= nil then
		const currentKey = securityCacheKey(currentCaps)
		if currentKey ~= cacheKey then
			readableKey = `{currentKey}|{cacheKey}`
		end
	end
	local sampleClass: string? = nil
	if sample ~= nil then
		const okSampleClass, sc = pcall(readProp, sample, "ClassName")
		if okSampleClass and type(sc) == "string" then
			sampleClass = sc
		end
		if sampleClass == className then
			const byReadable = readableCache[readableKey]
			const cachedReadable = if byReadable ~= nil then byReadable[className] else nil
			if cachedReadable ~= nil then
				return cachedReadable
			end
		end
	end

	const function finishSample(list: { PropertyInfo }): { PropertyInfo }
		if sample == nil then
			return list
		end
		const filtered = readable(list, sample)
		if sampleClass == className then
			local byReadable = readableCache[readableKey]
			if byReadable == nil then
				byReadable = {}
				readableCache[readableKey] = byReadable
			end
			byReadable[className] = filtered
		end
		return filtered
	end

	local byClass = reflectCache[cacheKey]
	const cached = if byClass ~= nil then byClass[className] else nil
	if cached ~= nil then
		return finishSample(cached)
	end

	local reflectionService: any = nil
	if game ~= nil then
		const okService, foundService = pcall(function(): any
			return game:GetService("ReflectionService")
		end)
		if okService then
			reflectionService = foundService
		end
	elseif mockReflectionService ~= nil then
		reflectionService = mockReflectionService
	end
	if reflectionService == nil then
		return EMPTY_PROPERTIES
	end
	const ok, reflected = pcall(function(): { any }
		return reflectionService:GetPropertiesOfClass(
			className,
			if security ~= nil then { Security = security } else nil
		)
	end)
	if not ok or type(reflected) ~= "table" then
		return EMPTY_PROPERTIES
	end

	const out: { PropertyInfo } = {}
	const hasClassRange = RANGED_CLASSES[className] == true
	for _, property in reflected do
		const display = property.Display
		const permits = property.Permits or {}
		const name: string = property.Name
		const firstByte = string.byte(name, 1)
		if
			display == nil
			or permits.Read == nil
			or (caps ~= nil and not contains(caps, permits.Read))
			or (firstByte ~= nil and firstByte >= 97 and firstByte <= 122)
			or string.find(name, " ", 1, true) ~= nil
			or InstanceProperties.HIDDEN_CATEGORIES[display.Category] ~= nil
		then
			continue
		end
		const valueType = InstanceProperties.valueType(property.Type, property.ContentType)
		const range = (if hasClassRange then InstanceProperties.RANGES[`{className}.{name}`] else nil)
			or InstanceProperties.RANGES[name]
		if range ~= nil and valueType.kind == "number" then
			valueType.min, valueType.max = range[1], range[2]
		end
		table.freeze(valueType)
		local readOnly: string? = nil
		if name == "Parent" then
			readOnly = InstanceProperties.PARENT
		elseif permits.Write == nil or not ValueTypes.editable(valueType) then
			readOnly = READ_ONLY
		elseif caps ~= nil and not contains(caps, permits.Write) then
			readOnly = NEEDS_MORE
		end
		const deprecated = display.DeprecationMessage
		const info: PropertyInfo = {
			name = name,
			category = if type(display.Category) == "string" and display.Category ~= "" then display.Category else nil,
			type = valueType,
			readOnly = readOnly,
			deprecated = if type(deprecated) == "string"
				then (if deprecated == "" then "Deprecated" else deprecated)
				else nil,
		}
		table.insert(out, (table.freeze(info) :: any) :: PropertyInfo)
	end
	table.sort(out, byPropertyName)
	const list = table.freeze(out)
	if byClass == nil then
		byClass = {}
		reflectCache[cacheKey] = byClass
	end
	byClass[className] = list
	return finishSample(list)
end

const SILENT: { [string]: boolean } = {
	CFrame = true,
	Position = true,
	Orientation = true,
	Rotation = true,
	WorldPivot = true,
	AssemblyLinearVelocity = true,
	AssemblyAngularVelocity = true,
	WorldCFrame = true,
	WorldPosition = true,
	WorldOrientation = true,
	TimePosition = true,
	PlaybackLoudness = true,
	Health = true,
	MoveDirection = true,
	FloorMaterial = true,
	AbsolutePosition = true,
	AbsoluteSize = true,
	AbsoluteRotation = true,
}

const function sameTags(a: { string }, b: { string }): boolean
	const n = #a
	if n ~= #b then
		return false
	end
	if n == 0 then
		return true
	end
	local ordered = true
	for i = 1, n do
		if a[i] ~= b[i] then
			ordered = false
			break
		end
	end
	if ordered then
		return true
	end
	const set: { [string]: boolean } = {}
	for i = 1, n do
		set[a[i]] = true
	end
	for i = 1, n do
		if not set[b[i]] then
			return false
		end
	end
	return true
end

--- @ignore
type PollEntry = {
	id: string,
	target: Instance,
	changed: (name: string?) -> (),
	clear: () -> (),
	stop: () -> (),
	pollNames: { string },
	pollSet: { [string]: boolean },
	last: { [string]: any },
	tags: { string },
}

--[[
Creates a live `PropertyAdapter` over Instances resolved via `options.instance`. Reflects properties via
`ReflectionService` (`reflect`), wires `Changed` / `AttributeChanged` / `Destroying` listeners, polls silent
properties and tags up to `watchLimit` (default `WATCH_LIMIT = 20`) with FIFO promotion, and supports
property, attribute, and tag edits (enforcing `canEdit`, `locked`, `writable`, and reflected `readOnly` rules
on default write handlers unless overridden by custom write callbacks).

[Open Documentation](https://flux.kohl.gg/api/InstanceProperties#adapter-1)
]]
function InstanceProperties.adapter(options: Options): Adapter
	local scope: Flux.Scope
	local adapter: Adapter
	scope, adapter = Flux.scope(function(): Adapter
		const rawInterval = options.interval
		const interval = if type(rawInterval) == "number"
				and math.isfinite(rawInterval)
				and rawInterval > 0
			then rawInterval
			else 1
		const security = options.security
		local alive, active = true, true

		const function resolve(ids: { string }): ({ Instance }, { string })
			if not alive then
				return {}, {}
			end
			const out: { Instance }, matched: { string } = {}, {}
			for _, id in ids do
				const instance = if alive then options.instance(id) else nil
				if not alive then
					return {}, {}
				end
				if instance ~= nil then
					table.insert(out, instance)
					table.insert(matched, id)
				end
			end
			return out, matched
		end

		const fresh: { [string]: Instance | false } = {}
		const function freshOf(className: string): Instance?
			if not alive then
				return nil
			end
			local made = fresh[className]
			if made == nil then
				local ok = false
				local instance: any = nil
				if (Instance :: any) ~= nil then
					ok, instance = pcall(Instance.new, className :: any)
				elseif game == nil and mockInstanceNew ~= nil then
					ok, instance = pcall(mockInstanceNew, className)
				end
				const built: Instance | false = if ok and Flux.Compat.typeof(instance) == "Instance"
					then instance
					else false
				fresh[className] = built
				made = built
			end
			return made or nil
		end

		const function properties(id: string): { PropertyInfo }
			if not alive then
				return {}
			end
			const instance = options.instance(id)
			if instance == nil then
				return {}
			end
			const okClass, className = pcall(readProp, instance, "ClassName")
			if not okClass or type(className) ~= "string" then
				return {}
			end
			const list = InstanceProperties.reflect(className, security, instance)
			const rule = options.writable
			local whole: string? = nil
			if options.locked ~= nil then
				const ok, why = pcall(options.locked, instance)
				if not ok then
					whole = WRITE_GUARD_FAILED
				elseif type(why) == "string" then
					whole = why
				end
			end
			if rule == nil and whole == nil then
				return list
			end
			const out: { PropertyInfo } = {}
			for _, info in list do
				if info.readOnly == nil then
					local ok, why = true, whole
					if why == nil and rule ~= nil then
						ok, why = pcall(rule, instance, info)
					end
					const reason = if not ok then WRITE_GUARD_FAILED elseif type(why) == "string" then why else nil
					if reason ~= nil then
						const changed = table.clone(info)
						changed.readOnly = reason
						table.insert(out, changed)
						continue
					end
				end
				table.insert(out, info)
			end
			return out
		end

		const function get(id: string, name: string): ValueTypes.Value
			if not alive then
				return nil
			end
			const instance = options.instance(id)
			if instance == nil then
				return nil
			end
			const ok, value = pcall(readProp, instance, name)
			return if ok then value else nil
		end

		--- @ignore
		type QueuedWatch = {
			canceled: boolean,
			slot: number,
			promote: (() -> boolean)?,
		}
		const rawLimit = options.watchLimit
		const watchLimit = if type(rawLimit) == "number" and math.isfinite(rawLimit)
			then math.max(0, math.floor(rawLimit))
			else InstanceProperties.WATCH_LIMIT
		const polledEntries: { [PollEntry]: boolean } = {}
		local polledCount = 0
		const waitQueue: { [number]: QueuedWatch } = {}
		local waitHead = 1
		local waitTail = 0
		const pollSlot = Flux.Clock.slot()
		const watchStops: { [() -> ()]: boolean } = {}

		const function encodePoll(value: any): any
			return if value == nil then NIL_SENTINEL else value
		end

		const function decodePoll(stored: any): any
			return if stored == NIL_SENTINEL then nil else stored
		end

		local promoteNext: () -> ()
		const function evictPoll(entry: PollEntry)
			if not polledEntries[entry] then
				return
			end
			polledEntries[entry] = nil
			polledCount = math.max(0, polledCount - 1)
			entry.clear()
			promoteNext()
			if polledCount <= 0 then
				polledCount = 0
				pollSlot:cancel()
			end
		end

		const function resolveSafe(id: string): (boolean, Instance?)
			if not alive then
				return true, nil
			end
			const ok, instance = pcall(options.instance, id)
			if not ok then
				return false, nil
			end
			return true, instance
		end

		const pollScratch: { PollEntry } = {}
		local schedulePoll: () -> ()
		const function runPoll()
			if not alive or not active or polledCount <= 0 then
				return
			end
			local count = 0
			for entry in polledEntries do
				count += 1
				pollScratch[count] = entry
			end
			for i = 1, count do
				const entry = pollScratch[i]
				pollScratch[i] = nil :: any
				if not alive or not active or not polledEntries[entry] then
					continue
				end
				const okResolve, resolved = resolveSafe(entry.id)
				if not okResolve then
					continue
				end
				if resolved ~= entry.target then
					entry.stop()
					continue
				end
				const target = entry.target
				const pollNames = entry.pollNames
				for j = 1, #pollNames do
					if not alive or not active or not polledEntries[entry] then
						break
					end
					const name = pollNames[j]
					const okRead, val = pcall(readProp, target, name)
					const now = if okRead then val else nil
					const before = decodePoll(entry.last[name])
					if not ValueTypes.equal(now, before) then
						entry.last[name] = encodePoll(now)
						const _okChanged = pcall(entry.changed, name)
					end
				end
				if not alive or not active or not polledEntries[entry] then
					continue
				end
				const okTags, current = pcall(readTags, target)
				if okTags and not sameTags(current, entry.tags) then
					entry.tags = current
					const _okChanged = pcall(entry.changed, ExplorerTypes.TAGS)
				end
			end
			if alive and active and polledCount > 0 then
				schedulePoll()
			end
		end

		function schedulePoll()
			if not alive or not active or polledCount <= 0 or pollSlot:active() then
				return
			end
			pollSlot:delay(interval, runPoll)
		end

		const function setActive(value: boolean)
			if value == active or not alive then
				return
			end
			active = value
			if value then
				if polledCount > 0 then
					schedulePoll()
				end
			else
				pollSlot:cancel()
			end
		end

		const function compactWaitHead()
			while waitHead <= waitTail and waitQueue[waitHead] == nil do
				waitHead += 1
			end
			if waitHead > waitTail then
				table.clear(waitQueue)
				waitHead = 1
				waitTail = 0
			end
		end

		function promoteNext()
			while alive and polledCount < watchLimit and waitHead <= waitTail do
				const candidate: QueuedWatch? = waitQueue[waitHead]
				waitQueue[waitHead] = nil
				waitHead += 1
				if candidate ~= nil and not candidate.canceled then
					const promote = candidate.promote
					candidate.promote = nil
					if promote ~= nil then
						promote()
					end
				end
			end
			compactWaitHead()
		end

		const function watch(id: string, changed: (name: string?) -> ()): () -> ()
			if not alive then
				return function() end
			end
			const instance = options.instance(id)
			if instance == nil or not alive then
				return function() end
			end
			local pollEntry: PollEntry? = nil
			local stopped = false
			const function notify(propName: string)
				if stopped or not alive then
					return
				end
				const okResolve, current = resolveSafe(id)
				if not okResolve or current ~= instance then
					return
				end
				if pollEntry ~= nil and pollEntry.pollSet[propName] then
					pollEntry.last[propName] = encodePoll(get(id, propName))
				end
				changed(propName)
			end
			const okValueBase, isValueBase = pcall(isValueBaseInstance, instance)
			const valueObject = okValueBase and isValueBase == true
			const connections: { RBXScriptConnection } = {}
			const okChanged, changedConn = pcall(function(): RBXScriptConnection
				return instance.Changed:Connect(function(name: any)
					notify(if valueObject or type(name) ~= "string" then "Value" else name)
				end)
			end)
			if okChanged and changedConn ~= nil then
				table.insert(connections, changedConn)
			end
			const okAttr, attrConn = pcall(function(): RBXScriptConnection
				return instance.AttributeChanged:Connect(function()
					notify(ExplorerTypes.ATTRIBUTES)
				end)
			end)
			if okAttr and attrConn ~= nil then
				table.insert(connections, attrConn)
			end
			if valueObject then
				for _, propName in { "Name", "Parent", "Archivable" } do
					const okPropConn, propConn = pcall(function(): RBXScriptConnection
						return instance:GetPropertyChangedSignal(propName :: any):Connect(function()
							notify(propName)
						end)
					end)
					if okPropConn and propConn ~= nil then
						table.insert(connections, propConn)
					end
				end
			end
			if #connections == 0 and not pcall(readProp, instance, "ClassName") then
				return function() end
			end

			local queued: QueuedWatch? = nil
			const function stop()
				if stopped then
					return
				end
				stopped = true
				watchStops[stop] = nil
				if queued ~= nil then
					const entry = queued
					queued = nil
					entry.canceled = true
					entry.promote = nil
					if waitQueue[entry.slot] == entry then
						waitQueue[entry.slot] = nil
					end
					compactWaitHead()
				end
				for _, connection in connections do
					connection:Disconnect()
				end
				if pollEntry ~= nil then
					evictPoll(pollEntry)
				end
			end

			const function startPolling()
				if pollEntry ~= nil then
					return
				end
				const okClass, className = pcall(readProp, instance, "ClassName")
				const list = if okClass and type(className) == "string"
					then InstanceProperties.reflect(className, security, instance)
					else {}
				const pollNames: { string } = {}
				const pollSet: { [string]: boolean } = {}
				const last: { [string]: any } = {}
				for _, info in list do
					if SILENT[info.name] then
						table.insert(pollNames, info.name)
						pollSet[info.name] = true
						last[info.name] = encodePoll(get(id, info.name))
					end
				end
				const okTags, initialTags = pcall(readTags, instance)
				const entry: PollEntry = {
					id = id,
					target = instance,
					changed = changed,
					clear = function()
						pollEntry = nil
					end,
					stop = stop,
					pollNames = pollNames,
					pollSet = pollSet,
					last = last,
					tags = if okTags and type(initialTags) == "table" then initialTags else {},
				}
				pollEntry = entry
				polledEntries[entry] = true
				polledCount += 1
				schedulePoll()
			end

			if polledCount < watchLimit then
				startPolling()
			elseif watchLimit > 0 then
				waitTail += 1
				const slot = waitTail
				const entry: QueuedWatch = {
					canceled = false,
					slot = slot,
					promote = function(): boolean
						queued = nil
						if stopped or not alive then
							stop()
							return false
						end
						const okResolve, current = resolveSafe(id)
						if not okResolve or current ~= instance then
							stop()
							return false
						end
						startPolling()
						return true
					end,
				}
				queued = entry
				waitQueue[slot] = entry
			end

			-- Queued and signal-only watches never reach runPoll. Allow a same-tick
			-- reparent before disconnecting a detached subtree.
			const okAncestry, ancestry = pcall(readProp, instance, "AncestryChanged")
			if not stopped and okAncestry and ancestry ~= nil then
				const okAncestryConn, connection = pcall(function(): RBXScriptConnection
					return (ancestry :: any):Connect(function()
						if stopped then
							return
						end
						const okNow, current = resolveSafe(id)
						if okNow and current ~= instance then
							Flux.Clock.defer(function()
								if stopped then
									return
								end
								const okLater, later = resolveSafe(id)
								if okLater and later ~= instance then
									stop()
								end
							end)
						end
					end)
				end)
				if okAncestryConn and connection ~= nil then
					if stopped then
						connection:Disconnect()
					else
						table.insert(connections, connection)
					end
				end
			end
			const okDestroying, destroyingSignal = pcall(readProp, instance, "Destroying")
			if not stopped and okDestroying and destroyingSignal ~= nil then
				const okOnce, conn = pcall(function()
					return if type((destroyingSignal :: any).Once) == "function"
						then (destroyingSignal :: any):Once(stop)
						else (destroyingSignal :: any):Connect(stop)
				end)
				if okOnce and conn ~= nil then
					if stopped then
						conn:Disconnect()
					else
						table.insert(connections, conn)
					end
				end
			end
			if not stopped then
				watchStops[stop] = true
			end
			return stop
		end

		const function checkCanEdit(): string?
			const canEdit = options.canEdit
			if canEdit ~= nil then
				const okCanEdit, allowed = pcall(Flux.raw, canEdit)
				if not okCanEdit or not allowed then
					return EDITING_DISABLED
				end
			end
			return nil
		end

		const function checkWriteAccess(instances: { Instance }): string?
			const initialDenied = checkCanEdit()
			if initialDenied ~= nil then
				return initialDenied
			end
			const locked = options.locked
			if locked ~= nil then
				for _, instance in instances do
					const ok, why = pcall(locked, instance)
					if not ok then
						return WRITE_GUARD_FAILED
					elseif type(why) == "string" then
						return why
					end
				end
				const afterLockedDenied = checkCanEdit()
				if afterLockedDenied ~= nil then
					return afterLockedDenied
				end
			end
			return nil
		end

		const function checkPropertyWritable(instances: { Instance }, name: string): string?
			const rule = options.writable
			const byClass: { [string]: { info: PropertyInfo?, hasMetadata: boolean } } = {}
			for _, instance in instances do
				const okClass, className = pcall(readProp, instance, "ClassName")
				local info: PropertyInfo? = nil
				local hasMetadata = false
				if okClass and type(className) == "string" then
					const cached = byClass[className]
					if cached == nil then
						const list = InstanceProperties.reflect(className, security, instance)
						hasMetadata = #list > 0
						info = getPropertyMap(list)[name]
						byClass[className] = { info = info, hasMetadata = hasMetadata }
					else
						info = cached.info
						hasMetadata = cached.hasMetadata
					end
				end
				if info ~= nil and info.readOnly ~= nil then
					return info.readOnly
				elseif info == nil and hasMetadata then
					return READ_ONLY
				end
				if rule ~= nil then
					local targetInfo: PropertyInfo
					if info ~= nil then
						targetInfo = info
					else
						const okVal, val = pcall(readProp, instance, name)
						const fallbackType: ValueType = if okVal then ValueTypes.typeOf(val) else { kind = "unknown" }
						targetInfo = {
							name = name,
							type = fallbackType,
						} :: PropertyInfo
					end
					const ok, why = pcall(rule, instance, targetInfo)
					if not ok then
						return WRITE_GUARD_FAILED
					elseif type(why) == "string" then
						return why
					end
				end
			end
			return nil
		end

		-- Immediate change listeners can withdraw a target between writes, even during a rename.
		const function checkTarget(instance: Instance, id: string)
			const current = if alive then options.instance(id) else nil
			if not alive or current ~= instance then
				error(ExplorerTypes.GONE, 0)
			end
		end

		const function recheck(instance: Instance, id: string, property: string?)
			checkTarget(instance, id)
			if options.canEdit == nil and options.locked == nil and (property == nil or options.writable == nil) then
				return
			end
			const target = { instance }
			local denied = checkWriteAccess(target)
			if denied == nil and property ~= nil and options.writable ~= nil then
				denied = checkPropertyWritable(target, property)
				if denied == nil and (options.canEdit ~= nil or options.locked ~= nil) then
					denied = checkWriteAccess(target)
				end
			end
			if denied ~= nil then
				error(denied, 0)
			end
			checkTarget(instance, id)
		end

		const function each(
			instances: { Instance },
			matched: { string },
			action: (Instance, string) -> (),
			property: string?
		): (boolean, string?)
			const function write(instance: Instance, id: string)
				recheck(instance, id, property)
				action(instance, id)
			end
			local failed = 0
			local why: string? = nil
			for i, instance in instances do
				const ok, problem = pcall(write, instance, matched[i])
				if not ok then
					failed += 1
					why = why or tostring(problem)
				end
			end
			if failed == 0 then
				return true, nil
			elseif failed == #instances then
				return false, why
			end
			return false, `{failed} of {#instances} writes failed: {why}`
		end

		const function setProp(ids: { string }, name: string, value: ValueTypes.Value): (boolean, string?)
			if not alive then
				return false, ExplorerTypes.GONE
			end
			const custom = options.set
			if custom == nil then
				const initialDenied = checkCanEdit()
				if initialDenied ~= nil then
					return false, initialDenied
				end
				if not alive then
					return false, ExplorerTypes.GONE
				end
			end
			const instances, matched = resolve(ids)
			if #instances == 0 then
				return false, ExplorerTypes.GONE
			end
			if custom ~= nil then
				return custom(instances, name, value)
			end
			const accessDenied = checkWriteAccess(instances)
			if accessDenied ~= nil then
				return false, accessDenied
			end
			if string.lower(name) == "parent" then
				return false, InstanceProperties.PARENT
			end
			const propDenied = checkPropertyWritable(instances, name)
			if propDenied ~= nil then
				return false, propDenied
			end
			return each(instances, matched, function(instance: Instance)
				(instance :: any)[name] = value
			end, name)
		end

		local built: Adapter
		Flux.cleanup(function()
			if not alive then
				return
			end
			alive = false
			activeAdapters[built] = nil
			pollSlot:cancel()
			table.clear(waitQueue)
			waitHead = 1
			waitTail = 0
			for stop in table.clone(watchStops) do
				stop()
			end
			table.clear(watchStops)
			table.clear(polledEntries)
			polledCount = 0
			for _, made in fresh do
				if made then
					safeDestroy(made)
				end
			end
			table.clear(fresh)
		end)

		const function writeInstances(
			ids: { string },
			custom: ((instances: { Instance }, ...any) -> (boolean, string?))?,
			apply: (Instance, string) -> (),
			...: any
		): (boolean, string?)
			if not alive then
				return false, ExplorerTypes.GONE
			end
			if custom == nil then
				const initialDenied = checkCanEdit()
				if initialDenied ~= nil then
					return false, initialDenied
				end
				if not alive then
					return false, ExplorerTypes.GONE
				end
			end
			const instances, matched = resolve(ids)
			if #instances == 0 then
				return false, ExplorerTypes.GONE
			end
			if custom ~= nil then
				return custom(instances, ...)
			end
			const accessDenied = checkWriteAccess(instances)
			if accessDenied ~= nil then
				return false, accessDenied
			end
			return each(instances, matched, apply)
		end

		built = table.freeze({
			properties = properties,
			get = get,
			watch = watch,
			set = setProp,
			default = function(id: string, name: string): (boolean, ValueTypes.Value)
				if not alive then
					return false, nil
				end
				const instance = options.instance(id)
				if instance == nil or string.lower(name) == "parent" or name == "Name" then
					return false, nil
				end
				const okClass, className = pcall(readProp, instance, "ClassName")
				if not okClass or type(className) ~= "string" then
					return false, nil
				end
				const made = freshOf(className)
				if made == nil then
					return false, nil
				end
				const ok, value = pcall(readProp, made, name)
				return ok, if ok then value else nil
			end,
			fallback = function(id: string, name: string): ValueTypes.Value
				if name == "CustomPhysicalProperties" then
					return get(id, "CurrentPhysicalProperties")
				end
				return nil
			end,
			attributes = function(id: string): { [string]: ValueTypes.Value }
				if not alive then
					return {}
				end
				const instance = options.instance(id)
				if instance == nil then
					return {}
				end
				const ok, attrs = pcall(readAttributes, instance)
				return if ok and type(attrs) == "table" then attrs else {}
			end,
			setAttribute = function(ids: { string }, name: string, value: ValueTypes.Value): (boolean, string?)
				return writeInstances(ids, options.setAttribute :: any, function(instance: Instance)
					instance:SetAttribute(name, value :: any)
				end, name, value)
			end,
			renameAttribute = function(ids: { string }, from: string, to: string): (boolean, string?)
				if not alive then
					return false, ExplorerTypes.GONE
				end
				const custom = options.renameAttribute
				if custom == nil then
					const initialDenied = checkCanEdit()
					if initialDenied ~= nil then
						return false, initialDenied
					end
					if not alive then
						return false, ExplorerTypes.GONE
					end
				end
				const instances, matched = resolve(ids)
				if #instances == 0 then
					return false, ExplorerTypes.GONE
				end
				if custom == nil then
					const accessDenied = checkWriteAccess(instances)
					if accessDenied ~= nil then
						return false, accessDenied
					end
				end
				const nameProblem = ExplorerTypes.validateAttributeName(to)
				if nameProblem ~= nil then
					return false, nameProblem
				end
				if from == to then
					return true, nil
				end
				if custom ~= nil then
					return custom(instances, from, to)
				end
				local foundAny = false
				for _, instance in instances do
					const okFrom, fromValue = pcall(readAttribute, instance, from)
					if not okFrom then
						return false, tostring(fromValue)
					end
					if fromValue ~= nil then
						foundAny = true
					end
					const okTo, toValue = pcall(readAttribute, instance, to)
					if not okTo then
						return false, tostring(toValue)
					end
					if toValue ~= nil then
						return false, "Attribute already exists"
					end
				end
				if not foundAny then
					return false, `Attribute '{from}' does not exist`
				end
				return each(instances, matched, function(instance: Instance, id: string)
					const value = instance:GetAttribute(from)
					if value == nil then
						return
					end
					if instance:GetAttribute(to) ~= nil then
						error("Attribute already exists", 0)
					end
					instance:SetAttribute(to, value)
					recheck(instance, id)
					if
						not ValueTypes.equal(instance:GetAttribute(from), value)
						or not ValueTypes.equal(instance:GetAttribute(to), value)
					then
						error("Attribute changed during rename", 0)
					end
					instance:SetAttribute(from, nil)
				end)
			end,
			tags = function(id: string): { string }
				if not alive then
					return {}
				end
				const instance = options.instance(id)
				if instance == nil then
					return {}
				end
				const ok, list = pcall(readTags, instance)
				return if ok and type(list) == "table" then list else {}
			end,
			addTag = function(ids: { string }, tag: string): (boolean, string?)
				return writeInstances(ids, options.addTag :: any, function(instance: Instance)
					instance:AddTag(tag)
				end, tag)
			end,
			removeTag = function(ids: { string }, tag: string): (boolean, string?)
				return writeInstances(ids, options.removeTag :: any, function(instance: Instance)
					instance:RemoveTag(tag)
				end, tag)
			end,
			resolve = function(id: string): Instance?
				return if alive then options.instance(id) else nil
			end,
			describe = function(value: ValueTypes.Value): string
				if Flux.Compat.typeof(value) ~= "Instance" then
					return tostring(value)
				end
				const instance = value :: Instance
				const custom = options.describe
				if custom ~= nil then
					const ok, text = pcall(custom, instance)
					if ok and type(text) == "string" then
						return text
					end
				end
				const okName, fullName = pcall(readFullName, instance)
				return if okName and type(fullName) == "string" then fullName else "?"
			end,
			label = function(id: string): (string, string?)
				if not alive then
					return id, nil
				end
				const instance = options.instance(id)
				if instance == nil then
					return id, nil
				end
				const okName, name = pcall(readProp, instance, "Name")
				const okClass, className = pcall(readProp, instance, "ClassName")
				return if okName and type(name) == "string" then name else id,
					if okClass and type(className) == "string" then className else nil
			end,
			canEdit = options.canEdit,
			setActive = setActive,
			Destroy = function(_self: unknown)
				scope:Destroy()
			end,
		} :: Adapter)
		activeAdapters[built] = {
			waitQueueState = function(): (number, number, number)
				local entries = 0
				for _ in waitQueue do
					entries += 1
				end
				return entries, waitHead, waitTail
			end,
		}
		return built
	end)
	return adapter
end

Testing.register("InstanceProperties", {
	reset = function()
		for adapter in table.clone(activeAdapters) do
			adapter:Destroy()
		end
		table.clear(reflectCache)
		table.clear(readableCache)
		table.clear(reflectByNameCache)
		table.clear(activeAdapters)
		mockReflectionService = nil
		mockSecurity = nil
		mockInstanceNew = nil
		lastCaps = nil
		lastCapsKey = nil
		prevCaps = nil
		prevCapsKey = nil
	end,
	setEnv = function(reflectionSvc: any?, security: any?, instanceNew: ((string) -> any)?)
		mockReflectionService = reflectionSvc
		mockSecurity = security
		mockInstanceNew = instanceNew
	end,
	waitQueueState = function(adapter: Adapter): (number, number, number)
		const entry = activeAdapters[adapter]
		if entry ~= nil then
			return entry.waitQueueState()
		end
		return 0, 1, 0
	end,
})

return table.freeze(InstanceProperties)
