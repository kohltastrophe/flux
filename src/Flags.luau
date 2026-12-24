--!strict
--!optimize 2
--[[
Process-wide behavior flags exposed as `Flux.Flags`.

[Open Documentation](https://flux.kohl.gg/guide/roblox/defaults#disabling-defaults)
]]

--[[
Process-wide behavior switches (`Flux.Flags`). `defaults` toggles per-class defaults in `Flux.new`, and `reducedMotion`
toggles automatic snapping of `Flux.spring` and `Flux.tween` when `Flux.Responsive.reducedMotion()` is `true`.

[Open Documentation](https://flux.kohl.gg/guide/roblox/defaults#disabling-defaults)
]]
const Flags = {
	--[[
	Controls whether [`Flux.new`](https://flux.kohl.gg/guide/roblox/creation#the-flux-new-function) applies the
	per-class [`Flux.Defaults`](https://flux.kohl.gg/guide/roblox/defaults) table to new instances (`true` by default).

	[Open Documentation](https://flux.kohl.gg/guide/roblox/defaults#disabling-defaults)
	]]
	defaults = true,
	--[[
	Controls whether [`Flux.spring`](https://flux.kohl.gg/guide/motion/spring) and
	[`Flux.tween`](https://flux.kohl.gg/guide/motion/tween) snap directly to their target when
	[`Flux.Responsive.reducedMotion`](https://flux.kohl.gg/guide/utilities/responsive#reduced-motion) is `true`. A tween
	with `Reverses` snaps to its start value. `true` by default.

	[Open Documentation](https://flux.kohl.gg/guide/utilities/responsive#reduced-motion)
	]]
	reducedMotion = true,
}

return Flags
