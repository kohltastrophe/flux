# Motion, Color, Layout, and Responsive

Physics springs, eased tweens, perceptual Oklab color utilities, layout modifiers (`padding`, `corner`, `stroke`, `shadow`, `list`, `grid`, `flex`, `scale`, `gradient`, constraints), and responsive/accessibility nodes. (Pointer/focus tracking lives in `flux-primitives`.)

## Motion (`Flux.spring`, `Flux.tween`, `Flux.Motion`)

Exported types: `Flux.Spring<T>`, `Flux.Tween<T>`, `Flux.TweenConfig`.

- **`Flux.spring<A>(target: A, frequency?: Reactive<number>, damping?: Reactive<number>, initialVelocity?: Reactive<Unwrap<A>>, reducedMotion?: boolean): Spring<Unwrap<A>>`**
  - `frequency` (Hz, default `1`), `damping` (`1` critical, `< 1` bounce, `> 1` overdamped; `<= 0` clamps to `1e-4`, non-finite falls back to `1`). `initialVelocity` (units per second) is read once and ignores mismatched types (`:setVelocity` throws). `reducedMotion` overrides global setting (`false` opts out, `true` snaps).
  - `Spring<T>` methods: `spring:set(goal, force?)` (retargets preserving momentum, forwards `force`, returns `goal: T`), `:update(fn?)` (passes `currentTarget` untracked, not the mid-flight value; returns `self`), `:impulse(delta)`, `:setVelocity(vel)`, `:setCurrent(val)`, `:snap(val?)` (sets target/position/`lastGoal`, zeroes velocity, returns `self`). `:impulse`, `:setVelocity`, `:setCurrent` no-op under reduced motion; on `nil`-init springs, `:setCurrent(val)` sets the first goal's start (`:snap` overrides) and non-animatable values throw.
- **`Flux.tween<A>(target: A, tweenInfo?: Reactive<TweenInfo | TweenConfig>): Tween<Unwrap<A>>`**
  - `TweenConfig`: `{ Time?: number?, EasingStyle?: (Enum.EasingStyle | string)?, EasingDirection?: (Enum.EasingDirection | string)?, RepeatCount?: number?, Reverses?: boolean?, DelayTime?: number?, reducedMotion?: boolean? }` (defaults `0.3`s `Cubic` `InOut`).
  - Redirects smoothly without repeating `DelayTime`; reverse legs mirror `TweenService` (`ease(1 - alpha)`). Supports `tween:set(goal, force?)`, `:update(fn?)` (receives target), and `:snap(val?)`.
- **Reduced motion and `nil` hydration:** If `Flux.Flags.reducedMotion` (default `true`) and `Flux.Responsive.reducedMotion()` are `true`, `spring`/`tween` snap immediately (a `Reverses` tween to its start). Opt out via `reducedMotion = false` (5th arg on `spring` or in `TweenConfig`) or `Flux.Flags.reducedMotion = false`. `nil` motions hydrate on first animatable goal.
- **Animatable types and `Flux.Motion.step(dt?)`:** `number`, `vector`, `UDim`, `UDim2`, `Vector2`, `Vector3`, `Color3` (Oklab gamut-clipped `[0, 1]`, unclipped only for HDR `< 0` or `> 1`), `ColorSequence`, `ColorSequenceKeypoint`, `NumberRange`, `NumberSequence`, `NumberSequenceKeypoint`, `CFrame`, `Rect`. Sequences snap if keypoint count changes; `dt == math.huge` snaps immediately. After a clock reset or mode switch, the first implicit step uses zero elapsed time.

> [!CAUTION] Bound Motions Are Not Owned by Instances
> Passing `Flux.spring(fn)`/`tween(fn)` to a property (`Size = motion`) only binds the property; `Destroying` does **not** stop the driver effect. Create motions in `Flux.scope`/`mount`, or pass `Flux.clean(motion)`.

## Perceptual Color (`Flux.Color`)

`Color.*` uses perceptual **Oklab** space and returns clipped sRGB `Color3`. `Color.*`, `Color.sRGB.*`, and `Color.Oklab.{fromRGB, toRGB, fromLinear, toLinear}` need `Color3`; `Color.Oklab.{lighten, saturate, rotateHue, grayscale, mix}` run on `Vector3` in bare Luau:

| Function | Description |
|---|---|
| `Color.lighten(c, amount): Color3` | Shifts Oklab lightness (negative darkens) |
| `Color.saturate(c, amount): Color3` | Shifts Oklab chroma (negative desaturates) |
| `Color.rotateHue(c, degrees): Color3` | Rotates Oklab hue in degrees (`360` = full turn) |
| `Color.grayscale(c): Color3` | Removes chroma, keeping perceptual lightness |
| `Color.mix(a, b, t): Color3` | Blends `a` (`0`) to `b` (`1`) in Oklab (`t` unclamped) |
| `Color.luminance(c): number` | WCAG relative luminance `[0, 1]` |
| `Color.contrast(a, b): number` | WCAG contrast `[1, 21]` (`>= 4.5` body, `>= 3` large) |
| `Color.readable(bg, dark?, light?): Color3` | Picks `dark` (black) or `light` (white) with higher WCAG contrast on `bg` |
| `Color.ensureContrast(c, bg, minContrast?): Color3` | Shifts Oklab lightness (keeping hue, proportional chroma, and light/dark polarity when reachable) to reach `minContrast` (default `4.5`) on `bg`; unchanged if met |
| `Color.Oklab.{fromRGB, toRGB, fromLinear, toLinear, lighten, saturate, rotateHue, grayscale, mix}` | Direct Oklab `Vector3` (`X=L, Y=a, Z=b`) transforms (`toRGB(lab, clamped?)`, `toLinear(lab, clamped?)`) |
| `Color.sRGB.{fromLinear, toLinear}` | Converts between sRGB `Color3` and linear sRGB `Color3` |

## Layout Helpers (`Flux.*`)

Children for `Flux.new`/`edit`. Numbers become offset px (`UDim.new(0, n)`); fields accept `Reactive<T>`. Exported types: `Length`, `ReactiveLength`, `Insets`, `Align` (`"start"|"center"|"end"`), `FlexAlign` (`Align | "between"|"around"|"evenly"|"stretch"|"fill"|"none"`), `LineAlign` (`Align | "stretch"|"automatic"`), `Direction` (`"x"|"y"`), `FlexMode` (`"fill"|"grow"|"shrink"|"none"|"custom"`), `FlexConfig`, `PaddingSides`, `CornerSides`, `StrokeConfig`, `ShadowConfig`, `ListConfig`, `GridConfig`, `GradientConfig`, `SizeConstraintConfig`, `TextSizeConstraintConfig`.

| Helper and Return Class | Exact `--!strict` Config Fields / Arguments |
|---|---|
| `Flux.padding(v): UIPadding` | `Reactive<Length \| PaddingSides>` (`Length`, `PaddingSides`: **`{ top?, bottom?, left?, right?, x?, y? }`**, `Node`, or getter) |
| `Flux.corner(v?): UICorner` | `Reactive<Length \| CornerSides>?` (`nil` defaults `8` px; reactive or static `CornerSides`: **`{ radius?, topLeft?, topRight?, bottomLeft?, bottomRight?, top?, bottom?, left?, right? }`**, omitted corners fall back to `radius` or `0`) |
| `Flux.stroke(cfg?): UIStroke` | `StrokeConfig`: **`{ thickness?, color?, transparency?, mode?: "contextual"\|"border", joins?: "round"\|"bevel"\|"miter", position?: "inner"\|"center"\|"outer", offset?: number\|UDim, sizing?: "fixed"\|"scaled", enabled?, zIndex? }`** |
| `Flux.shadow(cfg?): UIShadow` | `ShadowConfig`: **`{ blurRadius?, color?, transparency?, offset?, spread?, mode?: "shape"\|"text"\|Enum.ApplyShadowMode, inset?, showBehindParent?, zIndex?, enabled? }`** (`showBehindParent` defaults `false`) |
| `Flux.list(cfg?): UIListLayout` | `ListConfig`: **`{ gap?, direction?: "x"\|"y", align?: FlexAlign, justify?: FlexAlign, horizontalAlign?, verticalAlign?, lineAlign?: LineAlign, wraps?: boolean }`** |
| `Flux.grid(cfg?): UIGridLayout` | `GridConfig`: **`{ cell?: number\|Vector2\|UDim2, gap?: number\|Vector2\|UDim2, fill?: "x"\|"y", align?: Align, justify?: Align, maxCells?: number }`** |
| `Flux.flex(cfg?): UIFlexItem` | `nil` (`"fill"`), `number` (`Custom` `GrowRatio`), `FlexMode` / `Enum.UIFlexMode`, or `FlexConfig`: **`{ mode?, grow?, shrink?, lineAlign? }`** (omitting `mode` with `grow`/`shrink` defaults `"custom"`) |
| `Flux.scale(scale?): UIScale` | `Reactive<number>?` (`Scale`, defaults to `1`) |
| `Flux.gradient(cfg?): UIGradient` | `GradientConfig`: **`{ color?: Color3\|ColorSequence\|{Color3}\|{ColorSequenceKeypoint}, transparency?: number\|NumberSequence\|{number}\|{NumberSequenceKeypoint}, rotation?, offset?, enabled?, type?: "linear"\|"radial"\|"conical"\|"elliptical", scale?, tileMode?: "clamp"\|"repeat"\|"mirror" }`** |
| `Flux.aspectRatio(ratio, aspectType?, dominantAxis?)` | `UIAspectRatioConstraint`: `ratio: Reactive<number>`, `aspectType?: "fit"\|"scale"`, `dominantAxis?: "width"\|"height"` |
| `Flux.sizeConstraint(cfg?): UISizeConstraint` | `SizeConstraintConfig`: **`{ min?, max?, minWidth?, minHeight?, maxWidth?, maxHeight? }`** |
| `Flux.textSizeConstraint(cfg?): UITextSizeConstraint` | `TextSizeConstraintConfig`: **`{ min?, max? }`** |

## Responsive and Accessibility (`Flux.Responsive`)

Exported types: `ScaleMode` (`"min"|"width"|"height"|"max"`), `Breakpoint` (`"phone"|"tablet"|"desktop"`), `Breakpoints` (`{ phone: number, tablet: number }`), `ResponsiveConfig`, `ResponsivePartialConfig`, `Platform` (`"console"|"mobile"|"pc"|"vr"`), `DisplaySize` (`"Small"|"Medium"|"Large"`), `Input` (`"keyboard"|"touch"|"gamepad"`), `TextSize` (`"Medium"|"Large"|"Larger"|"Largest"`).

- **Shared nodes:** `viewport` (writable `State<Vector2>` via `:set(size)`, `1920x1080` off-client), plus read-only `Node`s `scale`, `breakpoint`, `displaySize`, `platform` (`GuiService:IsTenFootInterface()` takes console priority), `input` (tracks `UserInputService.PreferredInput`, falling back to `LastInputType` incl. `MicroGamepad` -> `"gamepad"`), `textSize`, `reducedMotion`, `preferredTransparency`. A read outside a computed or effect refreshes from services without connecting; once one reads a node, it stays connected.
- **Per-surface overrides and config:** `Responsive.scaleOf(cfg?: ResponsivePartialConfig): Node<number>` and `Responsive.breakpointOf(cfg?: ResponsivePartialConfig): Node<Breakpoint>`. `ResponsivePartialConfig` fields: **`{ reference?, mode?, min?, max?, breakpoints?: { phone: number?, tablet: number? }?, viewport?: Reactive<Vector2>? }`** (`ResponsiveConfig` omits `viewport?`, and writing `nil` to a field restores its default). Omitted `phone`/`tablet` inherit `Responsive.config.breakpoints` (falling back to `600`/`1024`); `min`/`max = nil` in `scaleOf` inherit `Responsive.config` (bounds must be finite; `math.huge` throws).
