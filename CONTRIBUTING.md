# Contributing to Flux

This guide covers developing Flux itself, including the reactive runtime, test suites, documentation site, and release process. If you are using Flux in a game, read the [Getting Started guide](.luaudocs/guide/introduction/getting-started.md) instead.

Bug reports and pull requests are welcome. Open an issue first for anything larger than a bug fix. For smaller changes, open a pull request with the checks below passing.

## Setup

- [Rokit](https://github.com/rojo-rbx/rokit): Run `rokit install` to install the tools pinned in `rokit.toml` (Luau, Rojo, StyLua, luau-lsp, and Wally).
- Python 3.11 or newer: Run `python3 tools/sert.py fetch` to populate `.sert/` with the pinned [sert](https://github.com/kohltastrophe/sert) test toolkit and engine definitions locked in `sert.lock`. `.luaurc` aliases `@sert` to `.sert/sert/src`, so run this before running the headless test suite or language server.
- Node 22 or newer for the [LuauDocs](https://github.com/kohltastrophe/luaudocs) documentation site and `llms.txt` generation.

## Layout

```text
src/                     the Flux package (Rojo root, --!strict Luau)
  init.luau              pure re-export barrel + Flux() callable facade (FluxMT)
  Frame.luau             RunService / Clock frame loop and wake arming (Frame.init)
  Graph.luau             reactive graph (signal, computed, effect, createSignal, createMemo, createEffect, scope, here, batch, watch, and flush)
  Store.luau             deep reactive proxy tables and array helpers (Flux.Store)
  Conditional.luau       reactive control flow (show, showKeyed, switch, presence, pick, fallback), list mapping, and selector
  Bind.luau              direct and two-way Instance bindings (bind, model, isModel, modelNode), property, collection, fromSignal, on, listen, and portal
  Edit.luau              declarative new, edit, template, mount, directives (attr, tag, changed, ref, clean), Find, Defaults, and prop helpers (own, prop, split, splitOwn, takeChildren, merge)
  Flags.luau             global runtime switches (`Flags.defaults`, `Flags.reducedMotion`)
  Motion.luau            physics springs, parametric tweens, and Motion.step
  Color.luau             perceptual Oklab color utilities and WCAG contrast helpers (Flux.Color)
  Context.luau           dynamically scoped context values (context, bindContext)
  Clean.luau             cleanup target classification and disposal helpers used by Graph (cleanup and dispose live in Graph.luau)
  Safe.luau              recoverable reactive error boundary (safe)
  Async.luau             cancellable reactive tasks (async)
  Sync.luau              server-to-client and per-player state replication (Flux.Sync)
  Layout.luau            terse UI layout and constraint builders
  Responsive.luau        viewport size tracking, accessibility nodes, and breakpoint helpers
  Clock.luau             frame scheduler, Clock.slot, and deterministic manual clock for tests
  Compat.luau            Roblox datatype, Instance, and task fallbacks + read-only Flux.Compat facade
  Type/
    init.luau            public and internal Luau type definitions
    Instances.luau       generated Creatable and Editable class maps (updated weekly by update-instances.yml)
test/
  setup.luau             shared test setup installing per-test reset and leak-check hooks
  default.project.json   Rojo project for Studio and Open Cloud test places
  unit/
    *.spec.luau          per-module unit and model-based test suites
  property/
    *.prop.spec.luau     7 --!strict property suites covering historical regressions and formal invariants (BindEdit, ClockAsyncLayoutResponsive, Conditional, Graph, Motion, Store, Sync)
  lib/
    Prop.luau            deterministic PRNG, generators, and shrinking harness
    env.luau             test harness bridging Flux.Clock, Compat, and sert.env
    GraphModel.luau      stateful reference model for Graph property tests
    Model.luau           shared model-testing helpers
  types/                 compile-time type probes (positive cases and negative cases in fail/)
  standalone.luau        bare-Luau compatibility smoke suite (no sert mocks)
  style_audit.py         monorepo static style and doc-comment audit script
  test_lsp_ux.py         luau-lsp autocomplete, hover, and solver-complexity checks
.luaudocs/               documentation site guides, landing page, and static assets
skills/flux/             shipped AI skill, references, static auditor, and skill test/benchmark suite
tools/
  bench.luau             microbenchmarks for the reactive core
  graph.luau             standalone Graph benchmark workloads run by compare_graph.py
  compare_graph.py       compares Graph throughput across the working tree and release tags
  compare_reactivity.py  runs the upstream Luau Reactivity Benchmark across working tree and tags
  sert.py                bootstrap wrapper for the pinned sert version in sert.toml
sert.lock                cryptographic lockfile for the pinned sert release
packages/
  primitives/            FluxPrimitives (`kohltastrophe/flux-primitives`, headless UI & coordinators)
    src/, test/, tools/bench.luau, default.project.json, wally.toml, sert.toml, README.md, LICENSE.md
  inspect/               FluxInspect (`kohltastrophe/flux-inspect`, reflection, explorer & value codecs)
    src/, test/, default.project.json, wally.toml, sert.toml, README.md, LICENSE.md
```

Use `--root packages/primitives` or `--root packages/inspect` with `python3 tools/sert.py` to fetch toolkits, lint, run coverage, or run Studio suites for the companion packages.

`src/Type/Instances.luau` is generated from the Roblox API dump by `.github/scripts/generate_instances.py` and updated automatically by `.github/workflows/update-instances.yml`. Do not edit it by hand; run `python3 .github/scripts/generate_instances.py` to refresh it locally.

## Tests

CI runs static checks, unit tests, line coverage, and mutation testing in fastest-first order.

```sh
npx --yes luaudocs@0.6.2 check                       # verify API docs, links, and root llms.txt
python3 -m unittest discover -s skills/flux/tests -v # verify skills/flux API, type, schema, and --!strict checks
python3 skills/flux/tests/benchmark/grade.py --gold  # verify Flux skill gold solutions (T1-T8)
PYTHONDONTWRITEBYTECODE=1 python3 skills/flux/scripts/audit_flux.py --fail-on warning test/types
PYTHONDONTWRITEBYTECODE=1 python3 skills/flux/scripts/audit_flux.py --fail-on warning packages/primitives/src
PYTHONDONTWRITEBYTECODE=1 python3 skills/flux/scripts/audit_flux.py --fail-on warning packages/inspect/src
luau test/standalone.luau                            # pure-Luau compatibility checks without sert mocks
luau --codegen test/standalone.luau                  # same standalone checks with native codegen
luau packages/inspect/test/standalone.luau           # pure-Luau FluxInspect compatibility checks
luau --codegen packages/inspect/test/standalone.luau # same FluxInspect checks with native codegen
python3 .github/scripts/stage_roblox_pkg.py --check-shim-parity # verify companion Flux.luau shims stay identical
python3 -m unittest discover -s .github/scripts -v   # verify release staging and API-dump generator scripts
python3 tools/sert.py lint                           # luau-lsp (new solver), test/types probes, stylua --check, style_audit
python3 test/test_lsp_ux.py                          # inference, completion, hover, and solver complexity
python3 test/test_lsp_ux.py --bench --runs 5         # optional local typing latency comparison
python3 test/test_lsp_ux.py --bench --runs 5 --reuse # same UI with shared constructors
python3 tools/sert.py --root packages/primitives lint # includes packages/primitives/test/layer_audit.py
python3 tools/sert.py --root packages/inspect lint    # includes packages/inspect/test/layer_audit.py
python3 tools/sert.py run                            # headless test suite on standalone luau
python3 tools/sert.py run --codegen                  # headless test suite with --codegen enabled
python3 tools/sert.py run -a "Graph"                 # filter tests by name or tag (e.g. -a "@file=Graph")
python3 tools/sert.py run --coverage                 # run suite and write coverage.out
python3 tools/sert.py coverage --min 90              # enforce >= 90% line coverage across src/
python3 tools/sert.py coverage --diff --min 90       # enforce >= 90% line coverage across changed src/ lines
python3 tools/sert.py audit --no-run                 # audit zero-assertion and trivial tests
python3 tools/sert.py mutate --no-coverage-run --min 80  # enforce >= 80% mutation score across src/
```

`sert lint` checks `src` and `test` under the new Luau type solver and verifies that every file in `test/types/` passes while every file in `test/types/fail/` fails. It also checks formatting with `stylua --check` and verifies `tools/sert.py` against the shipped bootstrap stub. Run `stylua src test` to format code locally.

Place new unit spec files under `test/unit/<Name>.spec.luau` and property suites under `test/property/<Name>.prop.spec.luau` (using `test/lib/Prop.luau`). `[test].specs` and `sert mutate` discover and route both directories automatically.

### Graph throughput

Run the same workloads on the working tree and the release tags since 0.3.0. Choose a fresh CSV path for each run.

```sh
python3 tools/compare_graph.py --history --rounds 11 --samples /tmp/flux-samples.csv
```

Omit `--history` for a focused comparison with v0.5.2. Use these workloads to diagnose individual paths in the interpreter and codegen.

For the overall score, point the following command at an assembled [Luau Reactivity Benchmark](https://github.com/kohltastrophe/luau-reactivity-benchmark) checkout. Keep other CPU-heavy jobs idle and choose a fresh output directory.

```sh
python3 tools/compare_reactivity.py ../luau-reactivity-benchmark --out /tmp/flux-reactivity
```

The runner checks the working tree, v0.5.2, and v0.6.0 with the same Flux adapter in a temporary directory. It rotates the order over three passes and keeps the fastest time per row, following the upstream runner. Compare the geometric mean of all 23 timed rows. A candidate time ratio below 1.0 beats the corresponding tag. Inspect individual rows and memory separately, and repeat close results before claiming a speedup.

### Test harness and leak checks

`test/lib/env.luau` lets the same spec files run in both standalone Luau and Roblox:

- **Headless (`luau`):** `env.luau` constructs a `sert.env` mock engine wired to `Flux.Clock` (manual clock) and `src/Compat.luau`, injects `sert.env` datatypes into `Compat`, and bridges the mock engine's `RunService` step to `Flux.Clock`'s `Heartbeat` connection before requiring `src/init.luau`. `sert.test` specs run against this deterministic clock, while `sert.test.roblox` and `sert.test.client` specs (which require real Roblox `Instance` layout or engine services) skip in standalone `luau`.
- **Roblox (Studio and Open Cloud):** `env.luau` requires the mounted `ReplicatedStorage.Flux` and `ReplicatedStorage.sert` modules directly and steps frames with `RunService.Heartbeat:Wait()`. `sert.test` and `sert.test.roblox` specs run in both lanes, and `sert.test.client` specs run in Studio play mode.

Effects and UI bindings are frame-batched, so tests advance time with `Flux.flush()`, `env.frame(dt)`, or `env.settle()`. Tests that expect warning output capture it with `env.warnings(fn)`.

After every test, the `afterEach` hook installed by `test/setup.luau` (via `env.installHooks()`) resets `Flux.Defaults`, `Flux.Flags.defaults`, `Flux.Flags.reducedMotion`, `Flux.Responsive.config`, and `Flux.Responsive.reducedMotion`. It also restores the `1920x1080` viewport, resets `Flux.Clock`, and calls `env.idle(Flux)` to verify no reactive owner or active tracking context leaked (`Flux.context` leak checks are opt-in via `expectOpts.contexts`).

## Roblox Lane

Run the full suite (including `sert.test.roblox` and `sert.test.client` specs) in Roblox Studio or via the Open Cloud Luau Execution API.

```sh
python3 tools/sert.py studio    # run test/default.project.json in a fresh headless Studio session
python3 tools/sert.py --root packages/primitives studio
python3 tools/sert.py --root packages/inspect studio
python3 tools/sert.py cloud     # build the test place and run [cloud].specs on Open Cloud
```

`cloud` builds `test/default.project.json` with Rojo and executes `test/**/*.spec.luau` against the place configured by `ROBLOX_API_KEY`, `ROBLOX_UNIVERSE_ID`, and `ROBLOX_PLACE_ID` (or `ROBLOX_TEST_UNIVERSE_ID` and `ROBLOX_TEST_PLACE_ID` in CI). Pass `--dry-run` to validate the place build offline, or `studio --check` to validate the Studio config without launching Studio.

> **Pre-release Studio gate:** Open Cloud executes server-side only and skips client `sert.test.client` (`ptest`) specs in core `Flux` and `FluxPrimitives`. Always run `python3 tools/sert.py studio` across root, `packages/primitives`, and `packages/inspect` before tagging a release to verify all `rtest` (`sert.test.roblox`) and `ptest` specs pass with zero skips.

## Docs

The documentation site in `.luaudocs/` is built with [LuauDocs](https://github.com/kohltastrophe/luaudocs) from the doc comments in `src/`, `packages/primitives/src/`, and `packages/inspect/src/` and the Markdown guides in `.luaudocs/guide/`:

- Use `--[[ ... ]]` block doc comments ending with `[Open Documentation](https://flux.kohl.gg/...)` on every public module header, `export type`, namespace, handle method, and exported function; reserve `---` strictly for LuauDocs directives (`--- @ignore`, `--- @private`, `--- @class`, `--- @within`).
- Expose cross-module private helpers through frozen `_internal` tables tagged `--- @ignore` (excluded from public barrels in `init.luau`), and keep `src/init.luau` as a pure re-export barrel plus callable `FluxMT.__call`.
- `test/style_audit.py` (invoked by `sert lint` across `src/`, `packages/primitives/src/`, and `packages/inspect/src/`) enforces documentation coverage, `flux.kohl.gg` URL/anchor validity, and `src/init.luau` barrel purity.

```sh
npx --yes luaudocs@0.6.2 dev     # start local VitePress dev server with live reload
npx --yes luaudocs@0.6.2 build   # build static site into .luaudocs/.vitepress/dist
npx --yes luaudocs@0.6.2 check   # verify API extraction, links, and llms.txt freshness
npx --yes luaudocs@0.6.2 llms    # regenerate the root llms.txt file
```

Any change to public API doc comments across those source trees or guide pages in `.luaudocs/guide/` can change the generated `llms.txt` at the repository root. CI verifies docs and `llms.txt` freshness on every push and pull request with `npx --yes luaudocs@0.6.2 check`, so run `npx --yes luaudocs@0.6.2 llms` locally before committing doc changes.

## Releasing

The `prepare` and `release` jobs in [`.github/workflows/ci.yml`](.github/workflows/ci.yml) use [`kohltastrophe/release`](https://github.com/kohltastrophe/release) to maintain an automated release pull request on `main` from Conventional Commits. Driven by root `sert.toml` `[release].versions`, it bumps lockstep versions across root `flux`, `packages/primitives`, and `packages/inspect` (including companion `wally.toml` `[dependencies].Flux` and `packages/{primitives,inspect}/README.md`), documentation guides, and the `skills/flux/` manifests and references listed in `sert.toml`. Merging that pull request tags `v<version>`, waits for CI on that commit, and builds `Flux.rbxm`, `Flux-Model.rbxm`, `FluxPrimitives.rbxm`, `FluxInspect.rbxm`, and the three Wally package zips. It then creates the GitHub release, updates the `dist`, `dist-primitives`, and `dist-inspect` branches, and publishes to Wally and the Roblox Creator Store.

> **Publishing risk:** A GitHub prerelease still publishes to Wally (while `dist*` branches and the live Creator Store model skip prereleases and older-than-latest stable tags, and Wally skips already-published versions on reruns). Keep candidate verification local (or use workflow `dry_run`) until you intend to publish.

1. **Pre-release Studio gate.** Run `python3 tools/sert.py studio` across root, `packages/primitives`, and `packages/inspect` to verify every `rtest` and client `ptest` spec passes.
2. **Dry run.** Trigger the **CI** workflow manually from the Actions tab on `main` with `dry_run` enabled. This validates version sync across manifests, stages companion packages via [`.github/scripts/stage_roblox_pkg.py`](.github/scripts/stage_roblox_pkg.py), builds `Flux.rbxm`, `Flux-Model.rbxm`, `FluxPrimitives.rbxm`, `FluxInspect.rbxm`, and the three Wally package zips, enforces the 2 MiB Wally registry limit, and uploads the `release` artifact with `SHA256SUMS` without publishing.
3. **Release.** Merge the automated `chore: release <version>` pull request (or push a release commit to `main`). Versions with a hyphen suffix (like `-rc.1`) publish as GitHub prereleases.
4. **Dist branches and registries.** After creating the GitHub release, the workflow commits the released trees (`default.project.json`, `LICENSE.md`, and `src/`, with rewritten `src/Flux.luau` shims on the companion branches) onto the `dist`, `dist-primitives`, and `dist-inspect` branches for consumers that vendor via Git subtree or submodule (latest stable release only), then publishes to Wally and, for the latest stable release, the Creator Store using the `release` environment secrets:
   - `WALLY_AUTH_TOKEN`: token for the `kohltastrophe` Wally scope.
   - `MODEL_TOKEN`: Roblox Open Cloud API key with write access to asset `18506925834`.

### Version pins

Update pinned tools intentionally:

- `rokit.toml`: Luau, Rojo, StyLua, luau-lsp, and Wally.
- `sert.toml` and `sert.lock`: `[sert]` `version` and its locked release checksums (`python3 tools/sert.py fetch`).
- GitHub workflows: `CompeyDev/setup-rokit` and third-party actions in `.github/workflows/`.
