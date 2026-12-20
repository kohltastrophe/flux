# Flux skill (`flux`)

Declarative UI, fine-grained reactivity, network state replication, and companion-package guidance for [Flux `0.6.0+`](https://flux.kohl.gg). Gives AI coding agents the complete `--!strict` API surface, component schema patterns, `Flux.Sync` replication rules, `FluxPrimitives` and `FluxInspect` contracts, static audit tooling, and upgrade guides for Roblox and Luau.

- **Complete `0.6.0+` API surface:** Covers reactive primitives (`signal`, `computed`, `effect`, `batch`, `watch`, `createSignal`, `createMemo`, `createEffect`, `on`, `listen`, `fromSignal`, `collection`, `scope`, `here`, `store`, `context`, `async`, `safe`), networked `Flux.Sync`, DOM construction (`new`, `edit`, `bind`, `template`, `mount`, `portal`, `attr`, `tag`, `changed`, `ref`, `clean`, `own`, `prop`, `split`, `splitOwn`, `takeChildren`, `merge`, `model`, `property`, `Find`), control flow (`show`, `switch`, `presence`, `forKey`, `forValue`, `forIndex`, `selector`), `Motion`/`Color`/layout/`Responsive`/`Clock`/`Compat`, and companion packages (`FluxPrimitives`, `FluxInspect`).
- **Strict directive helpers and runtime guardrails:** Enforces `Flux.attr`/`Flux.tag`/`Flux.changed`/`Flux.ref`/`Flux.clean` directives, prevents bound-motion ownership leaks, catches `Flux.Sync` validator and `ClockSlot` dot-call pitfalls, and keeps `Flux.Clock` testing deterministic.
- **Static audit CLI and verification suite:** Ships [`scripts/audit_flux.py`](scripts/audit_flux.py) (`F001`-`F027`, scope-aware) for fast review, performance linting, and migration scans alongside a portable `tests/` suite verifying 100% of Flux, `FluxPrimitives`, and `FluxInspect` public exports, config schemas, `--!strict` `luau-lsp analyze`, and headless `sert.env` execution.

## Structure

- [`SKILL.md`](SKILL.md): Compact (`<= 95` lines) entry point with `0.6.0+` defaults, fastest Flux rules, `--!strict` rules, top traps, static audit command, and routing table.
- [`references/performance-and-architecture.md`](references/performance-and-architecture.md): `Bind.to` vs `Bind.toFn` cost model, `createSignal`/`createMemo`/`createEffect`, graph read-order stability, early cutoff, single-pass prop forwarding, named boolean `Flux.tag`, invariant `forKey` keys, and virtualization.
- [`references/reactivity-and-state.md`](references/reactivity-and-state.md): `signal` (`:update`), `computed(prev)`, `effect`, `batch`, `watch`, `fromSignal`, `collection`, `on`, `listen`, `scope`/`here`/`withOwner`, `store`, `context`, `async`, and recoverable `safe`.
- [`references/sync-and-networking.md`](references/sync-and-networking.md): `Flux.Sync`, `SyncSignal`, `:of`/`:clear`, non-yielding untrusted-payload `:validate`, `:unreliable()`, and frame replication.
- [`references/instances-and-components.md`](references/instances-and-components.md): `new`, `edit`, `bind`, `template`, `mount`, `portal`, `attr`/`tag`/`changed`/`ref`/`clean` directives, `model`/`property`, `Find`, `Defaults`, `Flags`, and `own`/`prop`/`split`/`splitOwn`/`takeChildren`/`merge`.
- [`references/control-flow-and-lists.md`](references/control-flow-and-lists.md): `show`, `showKeyed`, `switch`/`otherwise`, `presence`, `pick`, `fallback`, `forKey`/`forValue`/`forIndex` (with empty `fallback`), and `O(1)` `selector`.
- [`references/motion-layout-and-ui.md`](references/motion-layout-and-ui.md): `spring`, `tween` (`TweenConfig`, `:snap`), `Motion.step`, `Color` (Oklab/WCAG), layout helpers (`scale`, `flex`, `shadow`, ...), and `Responsive`.
- [`references/packages.md`](references/packages.md): Complete `FluxPrimitives` and `FluxInspect` barrel signatures, constructor contracts, option keys, and runtime traps.
- [`references/testing-and-traps.md`](references/testing-and-traps.md): `Flux.flush`, `Flux.Clock` (including `Clock.slot`), `Flux.Compat`, bare `luau` vs `sert.env` vs Studio tiers, and high-frequency traps.
- [`references/migration.md`](references/migration.md): `0.6.0 -> 0.7.0`, `0.5.x`, `0.3.0`/`0.4.0`, and `0.2.0` upgrade checklists across core and companion packages.
- [`scripts/audit_flux.py`](scripts/audit_flux.py): Zero-dependency, lexically scoped Luau scanner (`F001`-`F027`) catching removed `0.2.0`-`0.6.0` APIs, sealed `--!strict` traps, node call-writes, read-only `Flux.Sync` mutations, `ClockSlot` dot calls, `Flux.on` dict traps, standalone `Flux.on`/`Flux.portal`, `CoreGui.hide`, `Virtualizer`, `Handles`, `searchAsync`, unhoisted `Flux.own`, redundant getter wrappers, direct node comparisons, unannotated `Flux.signal(nil)`/`createSignal(nil)`, tracked yields, `O(N)` list selection, redundant boolean `Flux.pick` tags, returned cleanup functions, writes in memos, and effects without a visible owner.
- [`tests/`](tests/): Portable skill verification tests (`test_flux_skill.py`) and benchmark suite (`tests/benchmark/`, tasks `T1`-`T8`, `grade.py`, and headless `shim.luau`).
- [`metadata.json`](metadata.json) and [`agents/openai.yaml`](agents/openai.yaml): Version/budget manifest and harness metadata.

## Install Links

Install from the repository with [`skills`](https://github.com/vercel-labs/skills) or symlink `skills/flux` from a local Flux checkout:

```bash
npx skills add kohltastrophe/flux
```

Or link from the Flux repository root:

```bash
ln -sfn "$(pwd)/skills/flux" ~/.agents/skills/flux
ln -sfn "$(pwd)/skills/flux" ~/.gemini/skills/flux
ln -sfn "$(pwd)/skills/flux" ~/.claude/skills/flux
ln -sfn "$(pwd)/skills/flux" ~/.codex/skills/flux
```

## Verification

From the Flux repository root (auto-detects the checkout):

```bash
python3 -m unittest discover -s skills/flux/tests -v
python3 skills/flux/tests/benchmark/grade.py --gold
python3 skills/flux/scripts/audit_flux.py path/to/luau/src
```

Pass `FLUX_REPO=/path/to/flux` when running from a standalone copy outside the Flux checkout.

## License

MIT; see [`LICENSE`](LICENSE).
