--!nonstrict
const env = if game ~= nil
	then require(game:GetService("ReplicatedStorage"):WaitForChild("Flux.lib"):WaitForChild("env")) :: any
	else require("../lib/env") :: any
const ColorModule = if env.IS_ROBLOX
	then require((game :: any).ReplicatedStorage.Flux.Color) :: any
	else require("../../src/Color") :: any

const Flux, sert = env.Flux, env.sert
const Color = Flux.Color
const Color3 = env.Color3
const test = sert.test
const expect = sert

test("color · ensureContrast scales chroma proportionally for goDark, goLight, and extreme baseL", function()
	-- 1. goDark with saturated mid-lightness accent on white background (baseL > 0.01)
	const white = Color3.new(1, 1, 1)
	const black = Color3.new(0, 0, 0)
	const midPurple = Color3.new(0.65, 0.45, 0.85)
	const darkRes = Color.ensureContrast(midPurple, white, 4.5)
	expect(Color.contrast(darkRes, white) >= 4.5, "goDark result reaches 4.5 contrast against white")
	const origLab = Color.Oklab.fromRGB(midPurple)
	const darkLab = Color.Oklab.fromRGB(darkRes)
	const origC = math.sqrt(origLab.Y * origLab.Y + origLab.Z * origLab.Z)
	const darkC = math.sqrt(darkLab.Y * darkLab.Y + darkLab.Z * darkLab.Z)
	-- Proportional scaling: darkC should be smaller than origC (scaled by mid / baseL), not amplified (> origC)
	expect(darkC < origC and darkC > 0.03, `goDark scales chroma proportionally: origC={origC}, darkC={darkC}`)

	-- 2. goLight with saturated dark accent on black background (baseL < 0.99)
	const darkBlue = Color3.new(0.12, 0.16, 0.35)
	const lightRes = Color.ensureContrast(darkBlue, black, 4.5)
	expect(Color.contrast(lightRes, black) >= 4.5, "goLight result reaches 4.5 contrast against black")
	const origBlueLab = Color.Oklab.fromRGB(darkBlue)
	const lightLab = Color.Oklab.fromRGB(lightRes)
	const origBlueC = math.sqrt(origBlueLab.Y * origBlueLab.Y + origBlueLab.Z * origBlueLab.Z)
	const lightC = math.sqrt(lightLab.Y * lightLab.Y + lightLab.Z * lightLab.Z)
	expect(
		lightC < origBlueC and lightC > 0.01,
		`goLight scales chroma proportionally: origC={origBlueC}, lightC={lightC}`
	)

	-- 3. Extreme baseL <= 0.01 going dark/light and baseL >= 0.99 going light/dark
	const nearBlack = Color3.new(0.0001, 0.0001, 0.0001)
	const liftedBlack = Color.ensureContrast(nearBlack, black, 4.5)
	expect(Color.contrast(liftedBlack, black) >= 4.5, "near-black lifted on black reaches 4.5")
	const nearWhite = Color3.new(0.9999, 0.9999, 0.9999)
	const darkenedWhite = Color.ensureContrast(nearWhite, white, 4.5)
	expect(Color.contrast(darkenedWhite, white) >= 4.5, "near-white darkened on white reaches 4.5")

	-- 4. Exact boundary: darkReach == target and lightReach == target
	const midGray = Color3.new(0.5, 0.5, 0.5)
	const exactBlackRatio = Color.contrast(black, midGray)
	const exactWhiteRatio = Color.contrast(white, midGray)
	const reachDark = Color.ensureContrast(midGray, midGray, exactBlackRatio)
	expect(Color.contrast(reachDark, midGray) >= exactBlackRatio - 1e-3, "exact black contrast target met")
	const reachLight = Color.ensureContrast(Color3.new(0.55, 0.55, 0.55), midGray, exactWhiteRatio)
	expect(Color.contrast(reachLight, midGray) >= exactWhiteRatio - 1e-3, "exact white contrast target met")
end)

test("color · readable custom dark/light, isHDRColor3 per-channel bounds, and Oklab gamut edges", function()
	-- 1. readable with custom dark & light colors
	const bg = Color3.new(0.85, 0.85, 0.85)
	const customDark = Color3.new(0.1, 0.1, 0.2)
	const customLight = Color3.new(0.95, 0.95, 1)
	expect.eq(Color.readable(bg, customDark, customLight), customDark, "readable picks custom dark on light bg")
	const darkBg = Color3.new(0.1, 0.1, 0.1)
	expect.eq(Color.readable(darkBg, customDark, customLight), customLight, "readable picks custom light on dark bg")

	-- 2. isHDRColor3 checks all 6 channel bounds independently
	const isHDR = ColorModule._internal.isHDRColor3
	expect.eq(isHDR(Color3.new(0, 0, 0)), false, "black is in-gamut")
	expect.eq(isHDR(Color3.new(1, 1, 1)), false, "white is in-gamut")
	expect.eq(isHDR(Color3.new(-0.01, 0.5, 0.5)), true, "negative R is HDR")
	expect.eq(isHDR(Color3.new(0.5, -0.01, 0.5)), true, "negative G is HDR")
	expect.eq(isHDR(Color3.new(0.5, 0.5, -0.01)), true, "negative B is HDR")
	expect.eq(isHDR(Color3.new(1.01, 0.5, 0.5)), true, "R > 1 is HDR")
	expect.eq(isHDR(Color3.new(0.5, 1.01, 0.5)), true, "G > 1 is HDR")
	expect.eq(isHDR(Color3.new(0.5, 0.5, 1.01)), true, "B > 1 is HDR")

	-- 3. Oklab boundary values: pure channels, cbrt(0), clamped vs unclamped out-of-gamut
	const pureRed = Color3.new(1, 0, 0)
	const redLab = Color.Oklab.fromRGB(pureRed)
	const redBack = Color.Oklab.toRGB(redLab)
	expect(
		math.abs(redBack.R - 1) < 1e-4 and math.abs(redBack.G) < 1e-4 and math.abs(redBack.B) < 1e-4,
		"pure red roundtrips"
	)

	const outLab = Vector3.new(0.7, 0.35, 0.25)
	const clampedOut = Color.Oklab.toRGB(outLab)
	expect(not isHDR(clampedOut), "clamped Oklab.toRGB stays inside [0, 1]")
	const unclampedOut = Color.Oklab.toRGB(outLab, false)
	expect(isHDR(unclampedOut), "unclamped Oklab.toRGB preserves out-of-gamut channels")
end)
