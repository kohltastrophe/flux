--!strict
--!optimize 2
--[[
Perceptual `Color3` utilities in Oklab (`lighten`, `saturate`, `mix`, `rotateHue`, and WCAG `contrast`/`readable`/`ensureContrast`).

```luau
const lighter = Flux.Color.lighten(Color3.fromHex("#6750A4"), 0.1)
```

[Open Documentation](https://flux.kohl.gg/guide/motion/color)
]]

const Compat, math_max, math_clamp = require("./Compat"), math.max, math.clamp
const INV_2_4, INV_3, GAMUT_SLACK = 1 / 2.4, 1 / 3, 1e-5
local cachedColor3: any = Compat.Color3
local cachedColor3New: ((number, number, number) -> Color3)? = if cachedColor3 ~= nil then cachedColor3.new else nil

const function requireColor3(level: number): (number, number, number) -> Color3
	const c3 = Compat.Color3
	if c3 == nil then
		cachedColor3, cachedColor3New = nil, nil
		error("Flux.Color requires Roblox Color3", level)
	elseif c3 ~= cachedColor3 then
		cachedColor3, cachedColor3New = c3, (c3 :: any).new
	end
	return cachedColor3New :: (number, number, number) -> Color3
end
const function vec3(x: number, y: number, z: number): Vector3
	return if Compat.Vector3 ~= nil
		then (Compat.Vector3 :: any).new(x, y, z)
		else (vector.create(x, y, z) :: any) :: Vector3
end
const function fromLinear(c: number): number
	return if c < 0.0031308 then c * 12.92 else c ^ INV_2_4 * 1.055 - 0.055
end
const function toLinear(c: number): number
	return if c < 0.04045 then c / 12.92 else ((c + 0.055) / 1.055) ^ 2.4
end
const function cbrt(x: number): number
	return if x >= 0 then x ^ INV_3 else -((-x) ^ INV_3)
end
const function linearToOklab(R: number, G: number, B: number): (number, number, number)
	const l_, m_, s_ =
		cbrt(R * 0.4122214708 + G * 0.5363325363 + B * 0.0514459929),
		cbrt(R * 0.2119034982 + G * 0.6806995451 + B * 0.1073969566),
		cbrt(R * 0.0883024619 + G * 0.2817188376 + B * 0.6299787005)
	return l_ * 0.2104542553 + m_ * 0.7936177850 - s_ * 0.0040720468,
		l_ * 1.9779984951 - m_ * 2.4285922050 + s_ * 0.4505937099,
		l_ * 0.0259040371 + m_ * 0.7827717662 - s_ * 0.8086757660
end
const function lmsToRgb(l_: number, m_: number, s_: number): (number, number, number)
	const l, m, s = l_ * l_ * l_, m_ * m_ * m_, s_ * s_ * s_
	return 4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
		-1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
		-0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s
end
const function rgbToOklab(rgb: Color3, level: number?): (number, number, number)
	if cachedColor3 == nil or Compat.Color3 ~= cachedColor3 then
		requireColor3(level or 4)
	end
	return linearToOklab(toLinear(rgb.R), toLinear(rgb.G), toLinear(rgb.B))
end
const function saturateAB(a: number, b: number, amount: number): (number, number)
	const c = math.sqrt(a * a + b * b)
	const s = if c < 1e-6 then 1 else math_max(c + amount, 0) / c
	return a * s, b * s
end
const function rotateAB(a: number, b: number, deg: number): (number, number)
	const r = math.rad(deg)
	const cs, sn = math.cos(r), math.sin(r)
	return a * cs - b * sn, a * sn + b * cs
end
const function rawLuminance(c: Color3): number
	return math_max(
		0.2126 * toLinear(math_clamp(c.R, 0, 1))
			+ 0.7152 * toLinear(math_clamp(c.G, 0, 1))
			+ 0.0722 * toLinear(math_clamp(c.B, 0, 1)),
		0
	)
end
const function luminanceAt(c: Color3, level: number?): number
	requireColor3(level or 4)
	return rawLuminance(c)
end
const function contrastLum(la: number, lb: number): number
	const a, b = math_max(la, 0), math_max(lb, 0)
	return (math_max(a, b) + 0.05) / (math.min(a, b) + 0.05)
end

const function oklabToLinear(L: number, A: number, B: number, clamped: boolean?): (number, number, number)
	const dL, dM, dS =
		0.3963377774 * A + 0.2158037573 * B, -0.1055613458 * A - 0.0638541728 * B, -0.0894841775 * A - 1.2914855480 * B
	const r, g, b = lmsToRgb(L + dL, L + dM, L + dS)
	if clamped == false or (r >= 0 and g >= 0 and b >= 0 and r <= 1 and g <= 1 and b <= 1) then
		return r, g, b
	elseif
		r >= -GAMUT_SLACK
		and g >= -GAMUT_SLACK
		and b >= -GAMUT_SLACK
		and r <= 1 + GAMUT_SLACK
		and g <= 1 + GAMUT_SLACK
		and b <= 1 + GAMUT_SLACK
	then
		return math_clamp(r, 0, 1), math_clamp(g, 0, 1), math_clamp(b, 0, 1)
	end
	const L0 = math_clamp(L, 0, 1)
	local lo, hi = 0, 1
	for _ = 1, 12 do
		const mid = (lo + hi) * 0.5
		const mr, mg, mb = lmsToRgb(L0 + dL * mid, L0 + dM * mid, L0 + dS * mid)
		const ok = mr >= 0 and mg >= 0 and mb >= 0 and mr <= 1 and mg <= 1 and mb <= 1
		lo, hi = if ok then mid else lo, if ok then hi else mid
	end
	return lmsToRgb(L0 + dL * lo, L0 + dM * lo, L0 + dS * lo)
end
const function oklabToSRGB(L: number, A: number, B: number, clamped: boolean?): Color3
	const c3 = if Compat.Color3 == cachedColor3 and cachedColor3New ~= nil then cachedColor3New else requireColor3(4)
	const r, g, b = oklabToLinear(L, A, B, clamped)
	return if clamped ~= false
		then c3(math_clamp(fromLinear(r), 0, 1), math_clamp(fromLinear(g), 0, 1), math_clamp(fromLinear(b), 0, 1))
		else c3(fromLinear(r), fromLinear(g), fromLinear(b))
end

--[[
Linear and gamma sRGB conversion utilities under `Flux.Color.sRGB`.

[Open Documentation](https://flux.kohl.gg/guide/motion/color#working-in-oklab-directly)
]]
const sRGB = table.freeze({
	--[[
	Converts `c` from linear sRGB to gamma-encoded sRGB space.

	[Open Documentation](https://flux.kohl.gg/guide/motion/color#working-in-oklab-directly)
	]]
	fromLinear = function(c: Color3): Color3
		return requireColor3(3)(fromLinear(c.R), fromLinear(c.G), fromLinear(c.B))
	end,
	--[[
	Converts `c` from gamma-encoded sRGB to linear sRGB space.

	[Open Documentation](https://flux.kohl.gg/guide/motion/color#working-in-oklab-directly)
	]]
	toLinear = function(c: Color3): Color3
		return requireColor3(3)(toLinear(c.R), toLinear(c.G), toLinear(c.B))
	end,
})

--[[
Perceptual Oklab color-space helpers (`Vector3(L, a, b)`) under `Flux.Color.Oklab`.

[Open Documentation](https://flux.kohl.gg/guide/motion/color#working-in-oklab-directly)
]]
const Oklab = table.freeze({
	--[[
	Converts linear sRGB `c` to an Oklab `(L, a, b)` vector.

	[Open Documentation](https://flux.kohl.gg/guide/motion/color#working-in-oklab-directly)
	]]
	fromLinear = function(c: Color3): Vector3
		requireColor3(3)
		return vec3(linearToOklab(c.R, c.G, c.B))
	end,
	--[[
	Converts Oklab `(L, a, b)` vector `c` to linear sRGB. Clamps out-of-gamut chroma unless `clamped` is `false`.

	[Open Documentation](https://flux.kohl.gg/guide/motion/color#working-in-oklab-directly)
	]]
	toLinear = function(c: Vector3, clamped: boolean?): Color3
		return requireColor3(3)(oklabToLinear(c.X, c.Y, c.Z, clamped))
	end,
	--[[
	Converts sRGB `rgb` to an Oklab `(L, a, b)` vector.

	[Open Documentation](https://flux.kohl.gg/guide/motion/color#working-in-oklab-directly)
	]]
	fromRGB = function(rgb: Color3): Vector3
		return vec3(rgbToOklab(rgb))
	end,
	--[[
	Converts Oklab `(L, a, b)` vector `lab` to gamma-encoded sRGB. Clamps out-of-gamut chroma unless `clamped` is `false`.

	[Open Documentation](https://flux.kohl.gg/guide/motion/color#working-in-oklab-directly)
	]]
	toRGB = function(lab: Vector3, clamped: boolean?): Color3
		return oklabToSRGB(lab.X, lab.Y, lab.Z, clamped)
	end,
	--[[
	Raises Oklab lightness of `lab` by `amount` (negative darkens) and clamps `L` to `[0, 1]`.

	[Open Documentation](https://flux.kohl.gg/guide/motion/color#working-in-oklab-directly)
	]]
	lighten = function(lab: Vector3, amount: number): Vector3
		return vec3(math_clamp(lab.X + amount, 0, 1), lab.Y, lab.Z)
	end,
	--[[
	Raises Oklab chroma of `lab` by `amount` while preserving hue and lightness (negative desaturates).

	[Open Documentation](https://flux.kohl.gg/guide/motion/color#working-in-oklab-directly)
	]]
	saturate = function(lab: Vector3, amount: number): Vector3
		const a, b = saturateAB(lab.Y, lab.Z, amount)
		return if a == lab.Y and b == lab.Z then lab else vec3(lab.X, a, b)
	end,
	--[[
	Rotates Oklab hue of `lab` by `deg` degrees while preserving chroma and lightness.

	[Open Documentation](https://flux.kohl.gg/guide/motion/color#working-in-oklab-directly)
	]]
	rotateHue = function(lab: Vector3, deg: number): Vector3
		return vec3(lab.X, rotateAB(lab.Y, lab.Z, deg))
	end,
	--[[
	Removes all chroma from `lab` and preserves Oklab lightness.

	[Open Documentation](https://flux.kohl.gg/guide/motion/color#working-in-oklab-directly)
	]]
	grayscale = function(lab: Vector3): Vector3
		return vec3(lab.X, 0, 0)
	end,
	--[[
	Linearly interpolates between `l1` and `l2` in Oklab space by fraction `t`.

	[Open Documentation](https://flux.kohl.gg/guide/motion/color#working-in-oklab-directly)
	]]
	mix = function(l1: Vector3, l2: Vector3, t: number): Vector3
		return vec3(l1.X + (l2.X - l1.X) * t, l1.Y + (l2.Y - l1.Y) * t, l1.Z + (l2.Z - l1.Z) * t)
	end,
})

--[[
Perceptual `Color3` utilities in Oklab (`lighten`, `saturate`, `mix`, `rotateHue`, and WCAG `contrast`/`readable`/`ensureContrast`).

[Open Documentation](https://flux.kohl.gg/guide/motion/color)
]]
const Color = table.freeze({
	Oklab = Oklab,
	sRGB = sRGB,
	--[[
	Raises the perceptual lightness of `c` in Oklab space by `amount` (negative darkens).

	[Open Documentation](https://flux.kohl.gg/guide/motion/color#manipulation)
	]]
	lighten = function(c: Color3, amount: number): Color3
		const L, a, b = rgbToOklab(c)
		return oklabToSRGB(math_clamp(L + amount, 0, 1), a, b)
	end,
	--[[
	Raises the chroma of `c` in Oklab space by `amount` while preserving hue and lightness (negative desaturates).

	[Open Documentation](https://flux.kohl.gg/guide/motion/color#manipulation)
	]]
	saturate = function(c: Color3, amount: number): Color3
		const L, a, b = rgbToOklab(c)
		return oklabToSRGB(L, saturateAB(a, b, amount))
	end,
	--[[
	Rotates the hue of `c` by `deg` degrees around the Oklab color wheel while preserving chroma and lightness.

	[Open Documentation](https://flux.kohl.gg/guide/motion/color#manipulation)
	]]
	rotateHue = function(c: Color3, deg: number): Color3
		const L, a, b = rgbToOklab(c)
		return oklabToSRGB(L, rotateAB(a, b, deg))
	end,
	--[[
	Strips all chroma from `c` and returns a neutral gray with the same Oklab perceptual lightness.

	[Open Documentation](https://flux.kohl.gg/guide/motion/color#manipulation)
	]]
	grayscale = function(c: Color3): Color3
		return oklabToSRGB((rgbToOklab(c)), 0, 0)
	end,
	--[[
	Blends `a` and `b` in Oklab space by unclamped fraction `t` (`0` = `a`, `1` = `b`).

	[Open Documentation](https://flux.kohl.gg/guide/motion/color#blending)
	]]
	mix = function(a: Color3, b: Color3, t: number): Color3
		const L1, a1, b1 = rgbToOklab(a)
		const L2, a2, b2 = rgbToOklab(b)
		return oklabToSRGB(L1 + (L2 - L1) * t, a1 + (a2 - a1) * t, b1 + (b2 - b1) * t)
	end,
	--[[
	Returns the WCAG relative luminance of `c` from `0` (black) to `1` (white).

	[Open Documentation](https://flux.kohl.gg/guide/motion/color#accessibility)
	]]
	luminance = function(c: Color3): number
		return luminanceAt(c, 4)
	end,
	--[[
	Returns the WCAG contrast ratio between `a` and `b` from `1` (identical) to `21` (black on white).

	[Open Documentation](https://flux.kohl.gg/guide/motion/color#accessibility)
	]]
	contrast = function(a: Color3, b: Color3): number
		return contrastLum(luminanceAt(a, 4), luminanceAt(b, 4))
	end,
	--[[
	Returns whichever of `dark` (default black) or `light` (default white) has the higher WCAG contrast ratio against `bg`.

	[Open Documentation](https://flux.kohl.gg/guide/motion/color#accessibility)
	]]
	readable = function(bg: Color3, dark: Color3?, light: Color3?): Color3
		const c3, lBg = requireColor3(3), luminanceAt(bg)
		const d, l = dark or c3(0, 0, 0), light or c3(1, 1, 1)
		return if contrastLum(lBg, if dark ~= nil then luminanceAt(d) else 0)
				>= contrastLum(lBg, if light ~= nil then luminanceAt(l) else 1)
			then d
			else l
	end,
	--[[
	Adjusts the Oklab lightness of `color` while preserving its hue and proportional chroma until its WCAG contrast
	ratio against `background` reaches `minContrast` (default `4.5`). Preserves whether `color` is lighter or darker
	than `background` when that side can reach `minContrast`, falling back to the higher-contrast side otherwise, and
	returns `color` unchanged when already readable.

	[Open Documentation](https://flux.kohl.gg/guide/motion/color#accessibility)
	]]
	ensureContrast = function(color: Color3, background: Color3, minContrast: number?): Color3
		const c3 = requireColor3(3)
		const target = if minContrast == nil or minContrast ~= minContrast then 4.5 else math_max(minContrast, 1)
		const bgLum = rawLuminance(background)
		const colorLum = rawLuminance(color)
		if contrastLum(colorLum, bgLum) >= target then
			return color
		end
		const rawL, baseA, baseB = rgbToOklab(color, 4)
		const baseL = math_clamp(rawL, 0, 1)
		const darkReach = contrastLum(0, bgLum) >= target
		const lightReach = contrastLum(1, bgLum) >= target
		const goDark = if darkReach ~= lightReach
			then darkReach
			elseif colorLum ~= bgLum and darkReach then colorLum < bgLum
			else bgLum > 0.1791287847 -- WCAG midpoint where black & white have equal contrast
		local lo = if goDark then 0 else baseL
		local hi = if goDark then baseL else 1
		local best = if goDark then c3(0, 0, 0) else c3(1, 1, 1)
		for _ = 1, 14 do
			const mid = (lo + hi) * 0.5
			const scale = if goDark
				then if baseL > 0.01 then math.min(1, mid / baseL) else 1
				else if baseL < 0.99 then math.min(1, (1 - mid) / (1 - baseL)) else 1
			const candidate = oklabToSRGB(mid, baseA * scale, baseB * scale)
			const pass = contrastLum(rawLuminance(candidate), bgLum) >= target
			if pass then
				best = candidate
			end
			if pass == goDark then
				lo = mid
			else
				hi = mid
			end
		end
		return best
	end,
})
return table.freeze({
	Color = Color,
	--- @ignore
	_internal = table.freeze({
		rgbToOklab = rgbToOklab,
		Oklab_toRGB = oklabToSRGB,
		isHDRColor3 = function(c: Color3): boolean
			return c.R < 0 or c.G < 0 or c.B < 0 or c.R > 1 or c.G > 1 or c.B > 1
		end,
	}),
})
