#!/usr/bin/env python3
"""Offline integrity, portability, API/type/schema coverage, --!strict luau-lsp, and sert.env runtime suite for flux 0.7.0."""

from __future__ import annotations

import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import unittest

sys.dont_write_bytecode = True

REPO_ROOT = Path(__file__).resolve().parent.parent
# Members that existed before or were dropped before release, so a terse list can go stale without a `Flux.` prefix.
REMOVED_MEMBERS = frozenset({"bind", "getter", "setter", "wrap", "catch"})
if str(REPO_ROOT) not in sys.path:
    sys.path.insert(0, str(REPO_ROOT))
if str(REPO_ROOT / "scripts") not in sys.path:
    sys.path.insert(0, str(REPO_ROOT / "scripts"))

import audit_flux  # noqa: E402

SHIM_PATH = REPO_ROOT / "tests" / "benchmark" / "shim.luau"

EXPECTED_REFS = {
    "performance-and-architecture.md",
    "reactivity-and-state.md",
    "sync-and-networking.md",
    "instances-and-components.md",
    "control-flow-and-lists.md",
    "motion-layout-and-ui.md",
    "packages.md",
    "testing-and-traps.md",
    "migration.md",
}

EXEC_PREAMBLE = """\
local __Shim = require("./shim")
local Instance = __Shim.Instance :: any
local Color3 = __Shim.Color3 :: any
local UDim = __Shim.UDim :: any
local UDim2 = __Shim.UDim2 :: any
local Vector2 = __Shim.Vector2 :: any
local Vector3 = __Shim.Vector3 :: any
local CFrame = __Shim.CFrame :: any
local Rect = __Shim.Rect :: any
local NumberRange = __Shim.NumberRange :: any
local Font = __Shim.Font :: any
local TweenInfo = __Shim.TweenInfo :: any
local Enum = __Shim.Enum :: any
local ColorSequence = __Shim.ColorSequence :: any
local ColorSequenceKeypoint = __Shim.ColorSequenceKeypoint :: any
local NumberSequence = __Shim.NumberSequence :: any
local NumberSequenceKeypoint = __Shim.NumberSequenceKeypoint :: any
local task = __Shim.task :: any
"""


def find_flux_repo() -> Path | None:
    env = os.environ.get("FLUX_REPO")
    if env:
        p = Path(env).expanduser()
        return p if (p / "src" / "init.luau").is_file() else None
    candidates: list[Path] = []
    if len(REPO_ROOT.parents) >= 2:
        candidates.append(REPO_ROOT.parents[1])
    candidates.append(REPO_ROOT.parent / "flux")
    for candidate in candidates:
        if (candidate / "src" / "init.luau").is_file():
            return candidate
    return None


def find_global_types(flux_repo: Path | None) -> Path | None:
    env_path = os.environ.get("ROBLOX_GLOBAL_TYPES")
    if env_path:
        p = Path(env_path).expanduser()
        if p.is_file():
            return p
    if flux_repo is not None:
        sert_types = flux_repo / ".sert" / "types" / "globalTypes.d.luau"
        if sert_types.is_file():
            return sert_types
    return None


FLUX_REPO = find_flux_repo()
GLOBAL_TYPES = find_global_types(FLUX_REPO)
SERT_SRC = (FLUX_REPO / ".sert" / "sert" / "src").resolve() if FLUX_REPO else None


def strip_fenced_code(md: str) -> str:
    return re.sub(r"```[\s\S]*?```", "", md)


def inject_exec_preamble(code: str) -> str:
    lines = code.splitlines(keepends=True)
    if lines and lines[0].lstrip().startswith("--!"):
        return lines[0] + EXEC_PREAMBLE + "".join(lines[1:])
    return EXEC_PREAMBLE + code


def parse_exported_table_fields(luau_src: str, type_name: str) -> set[str]:
    inline = re.search(rf"export type {re.escape(type_name)}\s*=\s*\{{([^\n}}]+)\}}", luau_src)
    if inline:
        body = inline.group(1)
    else:
        match = re.search(
            rf"export type {re.escape(type_name)}\s*=\s*\{{([\s\S]*?)^\}}",
            luau_src,
            flags=re.MULTILINE,
        )
        if not match:
            raise AssertionError(f"Could not find export type {type_name}")
        body = match.group(1)
    body = re.sub(r"--\[\[[\s\S]*?\]\]", "", body)
    body = re.sub(r"--[^\n]*", "", body)
    return set(re.findall(r"\b(\w+)\s*:", body))


class FluxSkillIntegrityTests(unittest.TestCase):
    def test_expected_files_exist(self) -> None:
        self.assertTrue((REPO_ROOT / "SKILL.md").is_file())
        self.assertTrue((REPO_ROOT / "metadata.json").is_file())
        self.assertTrue((REPO_ROOT / "agents" / "openai.yaml").is_file())
        self.assertTrue((REPO_ROOT / "README.md").is_file())
        self.assertTrue((REPO_ROOT / "LICENSE").is_file())
        self.assertTrue((REPO_ROOT / "scripts" / "audit_flux.py").is_file())
        refs = {p.name for p in (REPO_ROOT / "references").glob("*.md")}
        self.assertEqual(refs, EXPECTED_REFS)

    def test_metadata_budgets(self) -> None:
        meta = json.loads((REPO_ROOT / "metadata.json").read_text(encoding="utf-8"))
        self.assertEqual(meta["skill_name"], "flux")
        self.assertRegex(meta["version"], r"^\d+\.\d+\.\d+(?:-[0-9A-Za-z.-]+)?$")
        budgets = meta["budgets"]

        skill_md = REPO_ROOT / "SKILL.md"
        skill_text = skill_md.read_text(encoding="utf-8")
        fm_match = re.match(r"^---\n([\s\S]*?)\n---", skill_text)
        self.assertIsNotNone(fm_match, "SKILL.md missing YAML frontmatter")
        assert fm_match is not None
        ver_match = re.search(r'^\s*version:\s*"([^"]+)"\s*$', fm_match.group(1), flags=re.MULTILINE)
        self.assertIsNotNone(ver_match, "SKILL.md frontmatter missing metadata.version")
        assert ver_match is not None
        self.assertEqual(ver_match.group(1), meta["version"])
        if FLUX_REPO is not None and (FLUX_REPO / "wally.toml").is_file():
            wally_text = (FLUX_REPO / "wally.toml").read_text(encoding="utf-8")
            wally_match = re.search(r'^version\s*=\s*"([^"]+)"', wally_text, flags=re.MULTILINE)
            self.assertIsNotNone(wally_match, "wally.toml missing package version")
            assert wally_match is not None
            self.assertEqual(meta["version"], wally_match.group(1))
        skill_bytes = skill_md.read_bytes()
        skill_lines = len(skill_bytes.splitlines())
        self.assertLessEqual(
            skill_lines,
            budgets["skill_md_lines"],
            f"SKILL.md has {skill_lines} lines (budget {budgets['skill_md_lines']})",
        )
        self.assertLessEqual(
            len(skill_bytes),
            budgets["skill_md_bytes"],
            f"SKILL.md has {len(skill_bytes)}B (budget {budgets['skill_md_bytes']}B)",
        )

        refs_dir = REPO_ROOT / "references"
        total_ref_bytes = 0
        for ref in sorted(refs_dir.glob("*.md")):
            size = len(ref.read_bytes())
            self.assertLessEqual(
                size,
                budgets["reference_bytes"],
                f"{ref.name} ({size}B) exceeds reference_bytes ({budgets['reference_bytes']}B)",
            )
            total_ref_bytes += size
        self.assertLessEqual(
            total_ref_bytes,
            budgets["references_total_bytes"],
            f"Total reference bytes {total_ref_bytes}B exceeds {budgets['references_total_bytes']}B",
        )

    def test_markdown_links_and_no_orphans(self) -> None:
        link_re = re.compile(r"\[[^\]]+\]\(([^)]+)\)")
        md_files = [
            REPO_ROOT / "SKILL.md",
            REPO_ROOT / "README.md",
            *sorted((REPO_ROOT / "references").glob("*.md")),
        ]
        linked_from_skill: set[Path] = set()
        for md in md_files:
            text = strip_fenced_code(md.read_text(encoding="utf-8"))
            for raw_target in link_re.findall(text):
                target = raw_target.split("#", 1)[0].strip()
                if not target or target.startswith(
                    ("http://", "https://", "file://", "conversation://", "mailto:")
                ):
                    continue
                resolved = (md.parent / target).resolve()
                self.assertTrue(
                    resolved.exists(),
                    f"{md.name} has broken link to {raw_target} -> {resolved}",
                )
                if md.name == "SKILL.md":
                    linked_from_skill.add(resolved)

        for ref in (REPO_ROOT / "references").glob("*.md"):
            self.assertIn(
                ref.resolve(),
                linked_from_skill,
                f"Orphaned reference file not linked from SKILL.md: {ref.name}",
            )

    def test_skill_portability(self) -> None:
        forbidden = (
            "/" + "home/",
            "/" + "Users/",
            "C" + ":\\",
            "plex" + "it",
            "/lib" + "raries/",
            ".gem" + "ini/config",
        )
        for path in REPO_ROOT.rglob("*"):
            if not path.is_file():
                continue
            if any(part in {".git", "__pycache__"} for part in path.relative_to(REPO_ROOT).parts):
                continue
            if path.suffix not in {".md", ".py", ".luau", ".yaml", ".yml", ".json", ".txt"}:
                continue
            text = path.read_text(encoding="utf-8", errors="replace")
            for marker in forbidden:
                self.assertNotIn(
                    marker,
                    text,
                    f"Non-portable marker '{marker}' found in {path.relative_to(REPO_ROOT)}",
                )

    @unittest.skipUnless(
        FLUX_REPO is not None and (FLUX_REPO / "src" / "init.luau").is_file(),
        "Set FLUX_REPO to a Flux 0.7.0 checkout to verify 100% API/type coverage",
    )
    def test_complete_flux_api_and_type_coverage(self) -> None:
        assert FLUX_REPO is not None
        init_src = (FLUX_REPO / "src" / "init.luau").read_text(encoding="utf-8")
        corpus = "\n".join(
            p.read_text(encoding="utf-8")
            for p in [REPO_ROOT / "SKILL.md", *sorted((REPO_ROOT / "references").glob("*.md"))]
        )

        # 1. All exported types in src/init.luau
        exported_types = re.findall(r"^export type (\w+)", init_src, flags=re.MULTILINE)
        self.assertGreaterEqual(len(exported_types), 50)
        for type_name in exported_types:
            self.assertIsNotNone(
                re.search(rf"\b{re.escape(type_name)}\b", corpus),
                f"Exported type Flux.{type_name} is missing from skill docs",
            )

        # 2. All top-level Flux members and sub-namespace members in src/init.luau
        flux_table_src = re.sub(
            r"--\[\[[\s\S]*?\]\]",
            "",
            re.split(r"\b(?:local|const)\s+Flux\s*=", init_src, maxsplit=1)[1].split("}, FluxMT))", 1)[0],
        )
        members = re.findall(r"^\t(\w+)\s*=", flux_table_src, flags=re.MULTILINE)
        members.extend(re.findall(r"^function Flux\.(\w+)", flux_table_src, flags=re.MULTILINE))
        sub_members = re.findall(r"^\t\t(\w+)\s*=", flux_table_src, flags=re.MULTILINE)
        color_src = (FLUX_REPO / "src" / "Color.luau").read_text(encoding="utf-8")
        color_match = re.search(
            r"\b(?:local|const)\s+Color\s*=\s*table\.freeze\(\{([\s\S]*?)^\}\)",
            color_src,
            flags=re.MULTILINE,
        )
        self.assertIsNotNone(color_match, "Could not parse Color export table in src/Color.luau")
        assert color_match is not None
        color_body = re.sub(r"--\[\[[\s\S]*?\]\]", "", color_match.group(1))
        color_members = re.findall(r"^\t(\w+)\s*=", color_body, flags=re.MULTILINE)
        self.assertIn("ensureContrast", color_members)
        self.assertGreaterEqual(len(color_members), 11)
        find_members = [
            "Child",
            "ChildClass",
            "ChildIsA",
            "Descendant",
            "Ancestor",
            "AncestorClass",
            "AncestorIsA",
            "Parent",
            "Path",
            "Query",
            "QueryFirst",
        ]
        sync_members = ["ready", "flush", "get", "of", "clear", "validate", "unreliable", "update"]

        self.assertGreaterEqual(len(members), 65)
        for sym in [*members, *sub_members, *color_members, *find_members, *sync_members]:
            self.assertIsNotNone(
                re.search(rf"\b{re.escape(sym)}\b", corpus),
                f"Flux API member '{sym}' is missing from skill docs",
            )

    @unittest.skipUnless(
        FLUX_REPO is not None
        and (FLUX_REPO / "src" / "Layout.luau").is_file()
        and (FLUX_REPO / "src" / "Responsive.luau").is_file()
        and (FLUX_REPO / "src" / "Motion.luau").is_file(),
        "Set FLUX_REPO to a Flux 0.7.0 checkout to verify config schemas",
    )
    def test_docs_name_only_existing_members(self) -> None:
        assert FLUX_REPO is not None
        init_src = (FLUX_REPO / "src" / "init.luau").read_text(encoding="utf-8")
        members = set(re.findall(r"^\t(\w+) = |^export type (\w+)", init_src, flags=re.MULTILINE))
        known = {name for pair in members for name in pair if name} | {"rbxm"}
        # Migration notes name removed members on purpose.
        docs = [p for p in REPO_ROOT.rglob("*.md") if p.name != "migration.md"]
        for path in docs:
            text = path.read_text(encoding="utf-8")
            unknown = {name for name in re.findall(r"(?<![\w.@/])Flux\.(\w+)", text) if name not in known}
            # Terse API lists name members on their own: `new`/`edit`/`template`.
            unknown |= {name for name in re.findall(r"`(\w+)`", text) if name in REMOVED_MEMBERS}
            self.assertEqual(unknown, set(), f"{path.name} names Flux members that do not exist")

    def test_layout_motion_and_responsive_schemas(self) -> None:
        assert FLUX_REPO is not None
        layout_src = (FLUX_REPO / "src" / "Layout.luau").read_text(encoding="utf-8")
        responsive_src = (FLUX_REPO / "src" / "Responsive.luau").read_text(encoding="utf-8")
        motion_src = (FLUX_REPO / "src" / "Motion.luau").read_text(encoding="utf-8")
        ui_doc = (REPO_ROOT / "references" / "motion-layout-and-ui.md").read_text(encoding="utf-8")

        layout_configs = [
            "Insets",
            "PaddingSides",
            "CornerSides",
            "StrokeConfig",
            "ShadowConfig",
            "ListConfig",
            "GridConfig",
            "FlexConfig",
            "GradientConfig",
            "SizeConstraintConfig",
            "TextSizeConstraintConfig",
        ]
        for cfg_name in layout_configs:
            fields = parse_exported_table_fields(layout_src, cfg_name)
            self.assertGreater(len(fields), 0, f"No fields parsed for {cfg_name}")
            for field in fields:
                self.assertIsNotNone(
                    re.search(rf"\b{re.escape(field)}\?", ui_doc),
                    f"Field '{field}?' from {cfg_name} is missing in motion-layout-and-ui.md",
                )

        for field in parse_exported_table_fields(motion_src, "TweenConfig"):
            self.assertIsNotNone(
                re.search(rf"\b{re.escape(field)}\?", ui_doc),
                f"Field '{field}?' from TweenConfig is missing in motion-layout-and-ui.md",
            )

        for cfg_name in ("Config", "PartialConfig", "Breakpoints"):
            for field in parse_exported_table_fields(responsive_src, cfg_name):
                self.assertIsNotNone(
                    re.search(rf"\b{re.escape(field)}\b", ui_doc),
                    f"Field '{field}' from Responsive.{cfg_name} is missing in motion-layout-and-ui.md",
                )

        # Guard against previously hallucinated config keys and removed Interact docs
        self.assertNotIn("padding?", ui_doc)
        self.assertNotIn("startCorner?", ui_doc)
        self.assertNotIn("phone?: number", ui_doc)
        self.assertNotIn("Flux.Interact", ui_doc)

    @unittest.skipUnless(
        FLUX_REPO is not None
        and (FLUX_REPO / "packages" / "primitives" / "src" / "init.luau").is_file()
        and (FLUX_REPO / "packages" / "inspect" / "src" / "init.luau").is_file(),
        "Set FLUX_REPO to a Flux monorepo checkout to verify companion package barrel coverage",
    )
    def test_companion_packages_coverage(self) -> None:
        assert FLUX_REPO is not None
        pkg_doc = (REPO_ROOT / "references" / "packages.md").read_text(encoding="utf-8")

        for pkg_name, init_path, table_var, min_exports, min_types in (
            ("FluxPrimitives", FLUX_REPO / "packages" / "primitives" / "src" / "init.luau", "FluxPrimitives", 26, 80),
            ("FluxInspect", FLUX_REPO / "packages" / "inspect" / "src" / "init.luau", "FluxInspect", 5, 20),
        ):
            src = init_path.read_text(encoding="utf-8")
            m = re.search(rf"\bconst\s+{table_var}\s*=\s*table\.freeze\(\{{([\s\S]*?)^\}}\)", src, flags=re.MULTILINE)
            self.assertIsNotNone(m, f"Could not parse {table_var} export table in {init_path}")
            assert m is not None
            body = re.sub(r"--\[\[[\s\S]*?\]\]", "", m.group(1))
            exports = re.findall(r"^\t(\w+)\s*=", body, flags=re.MULTILINE)
            self.assertGreaterEqual(len(exports), min_exports, f"Unexpectedly few {pkg_name} exports: {exports}")
            for sym in exports:
                self.assertIsNotNone(
                    re.search(rf"\b{re.escape(sym)}\b", pkg_doc),
                    f"{pkg_name}.{sym} is missing from references/packages.md",
                )
            self.assertNotIn("Testing", exports, f"{pkg_name}.Testing must remain internal-only")

            exported_types = re.findall(r"^export type (\w+)", src, flags=re.MULTILINE)
            self.assertGreaterEqual(
                len(exported_types),
                min_types,
                f"Unexpectedly few {pkg_name} exported types: {exported_types}",
            )
            for type_name in exported_types:
                self.assertIsNotNone(
                    re.search(rf"\b{re.escape(type_name)}\b", pkg_doc),
                    f"{pkg_name}.{type_name} exported type is missing from references/packages.md",
                )

        # Preserve lockstep install snippets tracked by root sert.toml [release].versions
        for pat in (
            r'Flux = "kohltastrophe/flux@[^"]+"',
            r'FluxPrimitives = "kohltastrophe/flux-primitives@[^"]+"',
            r'FluxInspect = "kohltastrophe/flux-inspect@[^"]+"',
        ):
            self.assertRegex(pkg_doc, pat, f"references/packages.md missing sert release pattern: {pat}")

    @unittest.skipUnless(
        FLUX_REPO is not None
        and (FLUX_REPO / "src" / "init.luau").is_file()
        and SERT_SRC is not None
        and SERT_SRC.is_dir()
        and shutil.which("luau") is not None
        and shutil.which("luau-lsp") is not None
        and GLOBAL_TYPES is not None
        and GLOBAL_TYPES.is_file()
        and SHIM_PATH.is_file(),
        "Requires FLUX_REPO with .sert fetched, standalone luau, luau-lsp, globalTypes.d.luau, and shim.luau",
    )
    def test_strict_luau_lsp_and_runtime_verification(self) -> None:
        assert FLUX_REPO is not None and SERT_SRC is not None and GLOBAL_TYPES is not None
        strict_module = """--!strict
local Flux = require("./src")

export type ItemRecord = { id: string, price: number, qty: number }

local TOGGLE_BASE = Flux.own({
	radius = Flux.prop(8),
})
local TOGGLE_OWN = Flux.own(TOGGLE_BASE, {
	checked = Flux.prop() :: Flux.PropValue<boolean>,
})
export type ToggleProps = Flux.Props<"TextButton", typeof(TOGGLE_OWN)>

local function Toggle(props: ToggleProps): TextButton
	local own, rest = Flux.splitOwn(props, TOGGLE_OWN)
	local backing = Flux.modelNode(own.checked)
	local source: Flux.Reactive<boolean> = if backing then backing else own.checked :: Flux.Reactive<boolean>
	return Flux.new "TextButton" {
		{
			Name = "Toggle",
			Flux.tag("Checked", source),
			Flux.corner(own.radius),
			Activated = function()
				if backing then
					backing:set(not backing:peek())
				end
			end,
		} :: Flux.Props<"TextButton">,
		rest,
	}
end

local Theme = Flux.context("dark")

local function runSuite(): boolean
	local mountedRoot: Frame? = nil
	local targetGui = Flux.new "ScreenGui" {}
	local overlayGui = Flux.new "ScreenGui" {}
	local modalSignal = Flux.signal(false)

	local unmount = Flux.mount(function()
		local frame = Flux.new "Frame" {
			Name = "MountedApp",
			Flux.portal(overlayGui, {
				Flux.show(modalSignal, function()
					return Flux.new "Frame" { Name = "ModalBox" }
				end),
			}),
		}
		mountedRoot = frame
		return frame
	end, targetGui)

	local okMount = mountedRoot ~= nil and (mountedRoot :: Frame).Parent == targetGui
	modalSignal:set(true)
	Flux.flush()
	local okPortal = overlayGui:FindFirstChild("ModalBox") ~= nil
	unmount()
	Flux.flush()
	assert(okMount and okPortal and overlayGui:FindFirstChild("ModalBox") == nil and targetGui.Parent == nil)

	local _, ok = Flux.scope(function(scope: Flux.Scope)
		local compatCheck: Flux.Datatypes = Flux.Compat
		assert(compatCheck.typeof(1) == "number")
		local hereFn = Flux.here()
		local hereRan = 0
		hereFn(function()
			hereRan += 1
		end)
		assert(hereRan == 1)

		local slot: Flux.ClockSlot = Flux.Clock.slot()
		local slotRan = 0
		slot:defer(function()
			slotRan += 1
		end)
		slot:defer(function()
			slotRan += 10
		end)
		Flux.Clock.drain()
		assert(slotRan == 10 and not slot:active())
		slot:delay(0.5, function()
			slotRan += 100
		end)
		assert(slot:active())
		slot:Destroy()
		assert(not slot:active())

		-- 0-return Flux.scope overload + Flux.Flags + Flux.splitOwn + Flux.Sync.get + Flux.collection
		local zeroScope: Flux.Scope = Flux.scope(function() end)
		zeroScope:Destroy()
		assert(Flux.Flags.defaults == true and Flux.Flags.reducedMotion == true)

		local SPLIT_OWN = Flux.own({ radius = Flux.prop(6), label = Flux.prop() :: Flux.Reactive<string>? })
		local splitVals, splitRest = Flux.splitOwn({ Name = "OwnBox" } :: Flux.Props<"Frame", typeof(SPLIT_OWN)>, SPLIT_OWN)
		assert(splitVals.radius == 6 and splitRest.Name == "OwnBox")

		local wrappedChildren, wrappedRest = Flux.takeChildren({
			Name = "TakenCard",
			Flux.padding(4),
			Flux.new "TextLabel" { Text = "Child" },
		}, 10)
		assert(#wrappedChildren == 1 and wrappedRest.Name == "TakenCard")
		-- 1. Reactivity, :update(fn), computed(prev), fromSignal, typed Flux.on, listen, Store, Context, Async, recoverable safe
		local count = Flux.signal(2)
		count:update(function(n: number): number
			return n + 1
		end)
		assert(count() == 3)

		local runningSum = Flux.computed(function(prev: number?): number
			return (prev or 0) + count()
		end)
		assert(runningSum() == 3)
		count:set(2)
		assert(runningSum() == 5)

		local bonus = Flux.signal(3)
		local arrayOnSum = 0
		Flux.effect(Flux.on({ count, bonus }, function(vals: { number })
			arrayOnSum = vals[1] + vals[2]
		end, true))
		local listenedVal = 0
		local unlisten = Flux.listen(count, function(v: number)
			listenedVal = v
		end)
		Flux.flush()
		assert(arrayOnSum == 0 and listenedVal == 0)
		count:set(5)
		Flux.flush()
		assert(arrayOnSum == 8 and listenedVal == 5)
		unlisten()

		local synced = Flux.Sync("RoundScore", 10, function(_player: Player, val: unknown): (boolean?, ...number?)
			if type(val) ~= "number" or val ~= val then
				return false
			end
			return true, math.clamp(val, 0, 100)
		end, "global")
		synced:update(function(n: number): number
			return n + 5
		end)
		local view: Flux.Node<unknown>? = Flux.Sync.get("RoundScore")
		assert(synced() == 15 and Flux.Sync.ready() == true and view and view() == synced())
		Flux.Sync.flush()

		local nullable = Flux.signal("hello" :: string?)
		assert(nullable() == "hello")
		nullable:set(nil)
		assert(nullable() == nil)

		local store = Flux.store({
			items = { { id = "a", price = 10, qty = 1 } :: ItemRecord },
		})
		Flux.Store.insert(store.items, { id = "b", price = 20, qty = 2 })
		Flux.Store.move(store.items, 1, 2)
		assert(store.items[1].id == "b")
		Flux.Store.reconcile(store.items, {
			{ id = "b", price = 20, qty = 3 },
			{ id = "a", price = 10, qty = 1 },
		}, "id")
		assert(store.items[1].qty == 3)
		assert(#Flux.Store.unwrap(store.items) == 2)

		local userId = Flux.signal(nil :: number?)
		local asyncRes = Flux.async(userId, function(id, _prev, refetching)
			return `{tostring(id)}:{tostring(not not refetching)}`
		end)
		Flux.flush()
		assert(asyncRes.loading() == false and asyncRes.state() == "unresolved")
		userId:set(42)
		Flux.flush()
		assert(asyncRes.data() == "42:false" and asyncRes.state() == "ready")
		asyncRes:refetch(true)
		assert(asyncRes.data() == "42:true")
		asyncRes:mutate("manual")
		assert(asyncRes.data() == "manual")

		local failSafe = true
		local resetFn: (() -> ())? = nil
		local guarded = Flux.safe(function()
			if failSafe then
				error("boom")
			end
			return 99
		end, function(_err, reset)
			resetFn = reset
			return 42
		end)
		assert(guarded() == 42 and resetFn ~= nil)
		failSafe = false
		;(resetFn :: () -> ())()
		assert(guarded() == 99)

		local themed = Theme:provide("light", function()
			return Theme:get()
		end)
		assert(themed == "light" and Theme:get() == "dark")

		-- 2. Strict directives, merge, model, property, fromSignal, Find
		local checked = Flux.signal(false)
		local btnRef = Flux.signal(nil :: TextButton?)
		local toggleBtn = Toggle({
			checked = Flux.model(checked),
			Text = "Mute",
			Flux.ref(btnRef),
		})
		assert(btnRef() == toggleBtn)
		assert(toggleBtn:HasTag("Checked") == false)
		checked:set(true)
		Flux.flush()
		assert(toggleBtn:HasTag("Checked") == true)

		local activatedCount = Flux.fromSignal(toggleBtn.Activated, 0)
		local mergedProps = Flux.merge({ BackgroundTransparency = 0.5, LayoutOrder = 2 }, { LayoutOrder = 0 })
		local card = Flux.new "Frame" {
			Flux.attr("Role", "Card"),
			LayoutOrder = mergedProps.LayoutOrder,
			BackgroundTransparency = mergedProps.BackgroundTransparency,
			Flux.new "TextLabel" { Name = "Title", Text = "Old" },
		}
		assert(card.LayoutOrder == 0 and card.BackgroundTransparency == 0.5)
		assert(activatedCount() == 0)

		local textLog = ""
		Flux.edit(card)({
			Flux.Find.Child "Title" {
				Text = "NewTitle",
				Flux.changed("Text", function(nextText: string)
					textLog = nextText
				end),
			},
		})
		local titleLabel = card:FindFirstChild("Title") :: TextLabel
		titleLabel.Text = "FinalTitle"
		local titleProp = Flux.property(titleLabel, "Text")
		local roleAttr = Flux.attr(card, "Role")
		assert(titleProp() == "FinalTitle" and textLog == "FinalTitle" and roleAttr() == "Card")

		-- 3. Control Flow & Lists (forKey + fallback, forValue, forIndex, selector, show, switch, presence)
		local selectedId = Flux.signal("a" :: string?)
		local isSelected = Flux.selector(selectedId)
		assert(isSelected("a") == true and isSelected("b") == false)

		local keyedRows = Flux.signal({ { id = "x", price = 1, qty = 1 } } :: { ItemRecord })
		local keyedView: Flux.Node<{ TextLabel }> = Flux.forKey(keyedRows, function(r: ItemRecord)
			return r.id
		end, function(index, item: () -> ItemRecord)
			return Flux.new "TextLabel" {
				LayoutOrder = index,
				Text = function()
					return `{item().id}:{item().qty}`
				end,
			}
		end, function()
			return Flux.new "TextLabel" { Name = "EmptyState", Text = "Empty" }
		end)
		assert(#keyedView() == 1)
		keyedRows:set({})
		assert(#keyedView() == 1 and keyedView()[1].Name == "EmptyState")

		local rows: Flux.Node<{ TextButton }> = Flux.forValue(store.items, function(index, item)
			return Flux.new "TextButton" {
				LayoutOrder = index,
				Text = item.id,
				Flux.tag("Selected", function() return isSelected(item.id) end),
			}
		end)
		local tags = Flux.signal({ "x", "x" })
		local tagLabels: Flux.Node<{ TextLabel }> = Flux.forIndex(tags, function(index, tagNode)
			return Flux.new "TextLabel" {
				LayoutOrder = index,
				Text = tagNode,
			}
		end)
		assert(#rows() == 2 and #tagLabels() == 2)

		local showView: Flux.Node<TextLabel?> = Flux.show(selectedId, function(idGetter)
			return Flux.new "TextLabel" { Text = function() return `{idGetter()}` end }
		end)
		local switchView: Flux.Node<TextLabel?> = Flux.switch(selectedId)({
			a = function()
				return Flux.new "TextLabel" { Text = "A" }
			end,
			[Flux.otherwise] = function(v)
				return Flux.new "TextLabel" { Text = function() return `Other:{tostring(v())}` end }
			end,
		})
		local open = Flux.signal("panel" :: string?)
		local drawer: Flux.Node<Frame?> = Flux.presence(open, function(exiting, done, current)
			Flux.effect(function()
				if exiting() then
					Flux.Clock.delay(0.1, done)
				end
			end)
			return Flux.new "Frame" {
				Name = function() return `Drawer_{current()}` end,
				Flux.tag("Exiting", exiting),
			}
		end)
		local taggedItems = Flux.collection(".TaggedItem")
		assert(type(taggedItems()) == "table")
		Flux.flush()
		assert(showView() ~= nil and switchView() ~= nil and drawer() ~= nil)

		-- 4. Motion (Spring + Tween + TweenConfig + :snap), Color, Layout (incl. scale & flex), Interact, Responsive
		Flux.Clock.manual(true)
		local sp = Flux.spring(0, 4, 1)
		sp:set(100)
		sp:impulse(10)
		Flux.Clock.step(0.1)
		assert(sp() > 0)
		sp:snap(50)
		assert(sp() == 50)

		local twCfg: Flux.TweenConfig = { Time = 0.2, EasingStyle = "Linear", EasingDirection = "Out" }
		local tw: Flux.Tween<number> = Flux.tween(sp, twCfg)
		assert(tw() == 50)
		tw:snap(75)
		assert(tw() == 75)

		local brand = Color3.fromRGB(60, 120, 220)
		local readable = Flux.Color.readable(brand)
		assert(Flux.Color.contrast(brand, readable) >= 3)
		local lab = Flux.Color.Oklab.fromRGB(brand)
		assert(Flux.Color.Oklab.toRGB(lab) ~= nil)

		local screen = Flux.new "ScreenGui" {}
		local toolbar = Flux.new "Frame" {
			Parent = screen,
			Position = UDim2.fromOffset(0, 0),
			Size = UDim2.fromOffset(300, 60),
			Flux.scale(1),
			Flux.padding({ x = 12, top = 6, bottom = 6 }),
			Flux.corner({ topLeft = 8, bottomRight = 8, radius = 4 }),
			Flux.stroke({ thickness = 2, mode = "border", joins = "round", position = "inner", offset = 0 }),
			Flux.list({ gap = 8, direction = "x", align = "center", justify = "between", wraps = false, lineAlign = "center" }),
			Flux.gradient({ color = { brand, readable }, transparency = { 0, 0.5 }, rotation = 45, enabled = true }),
			Flux.aspectRatio(2, "fit", "width"),
			Flux.sizeConstraint({ minWidth = 100, maxWidth = 600, minHeight = 40, maxHeight = 120 }),
		}
		local gridBox = Flux.new "Frame" {
			Parent = screen,
			Flux.grid({ cell = Vector2.new(48, 48), gap = 4, fill = "x", align = "center", justify = "start", maxCells = 4 }),
		}
		local inputBox = Flux.new "TextBox" {
			Parent = toolbar,
			Position = UDim2.fromOffset(10, 10),
			Size = UDim2.fromOffset(80, 30),
			Flux.flex({ mode = "custom", grow = 2, shrink = 1, lineAlign = "center" }),
			Flux.textSizeConstraint({ min = 10, max = 24 }),
		}
		assert(gridBox ~= nil and inputBox ~= nil)

		local customVp = Flux.signal(Vector2.new(500, 800))
		local sc = Flux.Responsive.scaleOf({ viewport = customVp, mode = "width", min = 0.25, max = 2 })
		local bp = Flux.Responsive.breakpointOf({
			viewport = customVp,
			breakpoints = { phone = 600, tablet = 1024 },
		})
		assert(sc() > 0 and bp() == "phone")
		customVp:set(Vector2.new(1280, 720))
		assert(bp() == "desktop")

		scope:Destroy()
		Flux.Clock.reset()
		return true
	end)
	return ok
end

return {
	Toggle = Toggle,
	runSuite = runSuite,
}
"""
        with tempfile.TemporaryDirectory(prefix="flux_skill_strict_") as tmp_str:
            tmp_dir = Path(tmp_str)
            shutil.copytree(FLUX_REPO / "src", tmp_dir / "src")
            shutil.copytree(SERT_SRC, tmp_dir / "sert_src")
            (tmp_dir / ".luaurc").write_text('{"aliases": {"sert": "./sert_src"}}\n', encoding="utf-8")
            if (FLUX_REPO / "rokit.toml").is_file():
                shutil.copy(FLUX_REPO / "rokit.toml", tmp_dir / "rokit.toml")
            shutil.copy(SHIM_PATH, tmp_dir / "shim.luau")

            sol_path = tmp_dir / "solution.luau"
            sol_path.write_text(strict_module, encoding="utf-8")

            exec_path = tmp_dir / "solution_exec.luau"
            exec_path.write_text(inject_exec_preamble(strict_module), encoding="utf-8")

            runner_path = tmp_dir / "runner.luau"
            runner_path.write_text(
                'local Mod = require("./solution_exec")\nassert(Mod.runSuite() == true)\n',
                encoding="utf-8",
            )

            settings_path = tmp_dir / "settings.json"
            settings_path.write_text('{"luau-lsp.fflags.enableNewSolver": true}', encoding="utf-8")

            # 1. Run luau-lsp analyze under --!strict (enableNewSolver: true)
            lsp_proc = subprocess.run(
                [
                    "luau-lsp",
                    "analyze",
                    f"--settings={settings_path}",
                    f"--defs={GLOBAL_TYPES}",
                    "solution.luau",
                ],
                cwd=tmp_dir,
                capture_output=True,
                text=True,
                timeout=60,
                check=False,
            )
            lsp_lines = [
                line.strip()
                for line in (lsp_proc.stdout + "\n" + lsp_proc.stderr).splitlines()
                if line.strip() and not line.strip().startswith("[INFO]")
            ]
            self.assertEqual(
                len(lsp_lines),
                0,
                "luau-lsp analyze (--!strict) reported errors:\n" + "\n".join(lsp_lines),
            )

            # 2. Run headless luau runtime verification backed by sert.env
            luau_proc = subprocess.run(
                ["luau", "runner.luau"],
                cwd=tmp_dir,
                capture_output=True,
                text=True,
                timeout=15,
                check=False,
            )
            self.assertEqual(
                luau_proc.returncode,
                0,
                f"Headless luau strict suite failed:\nSTDOUT:\n{luau_proc.stdout}\nSTDERR:\n{luau_proc.stderr}",
            )

    @unittest.skipUnless(
        FLUX_REPO is not None
        and (FLUX_REPO / "src" / "init.luau").is_file()
        and (FLUX_REPO / "packages" / "primitives" / "src" / "init.luau").is_file()
        and (FLUX_REPO / "packages" / "inspect" / "src" / "init.luau").is_file()
        and SERT_SRC is not None
        and SERT_SRC.is_dir()
        and shutil.which("luau") is not None
        and shutil.which("luau-lsp") is not None
        and GLOBAL_TYPES is not None
        and GLOBAL_TYPES.is_file()
        and SHIM_PATH.is_file(),
        "Requires FLUX_REPO with companion packages, .sert, luau, luau-lsp, globalTypes.d.luau, and shim.luau",
    )
    def test_companion_packages_strict_and_runtime_verification(self) -> None:
        assert FLUX_REPO is not None and SERT_SRC is not None and GLOBAL_TYPES is not None
        companion_module = """--!strict
const FluxPrimitives = require("./primitives_src")
const FluxInspect = require("./inspect_src")
const Flux = FluxPrimitives.Flux

const function runSuite(): boolean
	assert(FluxInspect.Flux == Flux)
	const scope, ok = Flux.scope(function(): boolean
		const host = Flux.new "Frame" { Size = UDim2.fromOffset(200, 120) }
		const btn = Flux.new "TextButton" { Parent = host, Size = UDim2.fromOffset(80, 32), Text = "Item" }

		const drag = FluxPrimitives.Drag.new({
			size = function()
				return Vector2.new(80, 32)
			end,
			area = function()
				return Vector2.new(200, 120)
			end,
		})
		const detachDrag = drag.attach(host)
		detachDrag()
		drag:Destroy()

		const roving = FluxPrimitives.Focus.roving(host, {
			items = function(): { GuiObject }
				return { btn }
			end,
		})
		roving:Destroy()

		assert(type(FluxPrimitives.TouchControls.areas()) == "table")

		const handles = FluxPrimitives.Handles.new()
		assert(FluxPrimitives.Handles.isEmpty(handles))
		FluxPrimitives.Handles.clear(handles)

		const tree = FluxInspect.InstanceTree.adapter({ root = host })
		const searchFn = tree.search
		assert(searchFn ~= nil)
		const found = searchFn("Item")
		assert(#found >= 0)
		tree:Destroy()

		const props = FluxInspect.InstanceProperties.adapter({
			instance = function(_id: string): Instance?
				return host
			end,
		})
		props:Destroy()

		const contentVal = FluxInspect.ValueTypes.content("rbxassetid://12345")
		assert(contentVal ~= nil)
		return true
	end)
	scope:Destroy()
	Flux.Clock.reset()
	return ok
end

return {
	runSuite = runSuite,
}
"""
        with tempfile.TemporaryDirectory(prefix="flux_skill_companion_") as tmp_str:
            tmp_dir = Path(tmp_str)
            shutil.copytree(FLUX_REPO / "src", tmp_dir / "src")
            shutil.copytree(FLUX_REPO / "packages" / "primitives" / "src", tmp_dir / "primitives_src")
            shutil.copytree(FLUX_REPO / "packages" / "inspect" / "src", tmp_dir / "inspect_src")
            shutil.copytree(SERT_SRC, tmp_dir / "sert_src")
            (tmp_dir / ".luaurc").write_text(
                '{"aliases": {"sert": "./sert_src", "flux": "./src"}}\n', encoding="utf-8"
            )
            if (FLUX_REPO / "rokit.toml").is_file():
                shutil.copy(FLUX_REPO / "rokit.toml", tmp_dir / "rokit.toml")
            shutil.copy(SHIM_PATH, tmp_dir / "shim.luau")

            sol_path = tmp_dir / "companion.luau"
            sol_path.write_text(companion_module, encoding="utf-8")

            exec_path = tmp_dir / "companion_exec.luau"
            exec_path.write_text(inject_exec_preamble(companion_module), encoding="utf-8")

            runner_path = tmp_dir / "runner.luau"
            runner_path.write_text(
                'const Mod = require("./companion_exec")\nassert(Mod.runSuite() == true)\n',
                encoding="utf-8",
            )

            settings_path = tmp_dir / "settings.json"
            settings_path.write_text('{"luau-lsp.fflags.enableNewSolver": true}', encoding="utf-8")

            lsp_proc = subprocess.run(
                [
                    "luau-lsp",
                    "analyze",
                    f"--settings={settings_path}",
                    f"--defs={GLOBAL_TYPES}",
                    "companion.luau",
                ],
                cwd=tmp_dir,
                capture_output=True,
                text=True,
                timeout=60,
                check=False,
            )
            lsp_lines = [
                line.strip()
                for line in (lsp_proc.stdout + "\n" + lsp_proc.stderr).splitlines()
                if line.strip() and not line.strip().startswith("[INFO]")
            ]
            self.assertEqual(
                len(lsp_lines),
                0,
                "luau-lsp analyze (--!strict) on companion packages reported errors:\n" + "\n".join(lsp_lines),
            )

            luau_proc = subprocess.run(
                ["luau", "runner.luau"],
                cwd=tmp_dir,
                capture_output=True,
                text=True,
                timeout=15,
                check=False,
            )
            self.assertEqual(
                luau_proc.returncode,
                0,
                f"Headless luau companion suite failed:\nSTDOUT:\n{luau_proc.stdout}\nSTDERR:\n{luau_proc.stderr}",
            )


class TestAuditFluxScript(unittest.TestCase):
    def test_detects_all_rules(self) -> None:
        bad_code = """\
--!strict
local Flux = require(ReplicatedStorage.Flux)
local theme = Flux.context("dark")
local count = Flux.signal(0)
local store = Flux.store({ items = { "a" } })
local coins = Flux.Sync("Coins", 0)
Flux.Sync.Gold = 10
count(nil)
local inlineClear = function() count(nil) end
Flux.untrack()
Flux.retrack()
coins:Destroy()
local hovered = Flux.Interact.hover(Instance.new("TextButton"))
type LegacyOpts = Flux.HoverOptions
table.insert(store.items, "b")
local legacyCtx = theme:consume()
local legacyEff = Flux(function() end, true)
local wrapped = Flux.wrap(store)
local el = Flux.new "TextLabel" {
\t_ATTR = { A = 1 },
\t_attr_Role = "Row",
\tText = `Coins: {coins}`,
}
return { el, hovered, legacyCtx, legacyEff, wrapped, inlineClear }
"""
        findings = audit_flux.audit_source("bad.luau", bad_code)
        codes = {f.code for f in findings}
        for expected in ("F001", "F002", "F003", "F004", "F005", "F006", "F007", "F008"):
            self.assertIn(expected, codes, f"Expected diagnostic {expected} in {findings}")
        messages = "\n".join(f.message for f in findings)
        self.assertIn("Flux.Interact", messages)
        self.assertIn("Flux.HoverOptions", messages)
        self.assertIn("Flux.retrack", messages)
        self.assertIn("Flux.untrack()", messages)
        self.assertIn("SyncSignal", messages)
        self.assertEqual(sum(1 for f in findings if f.code == "F007"), 2)

    def test_explicit_node_writes_and_read_only_sync_lookups(self) -> None:
        source = """
local count = Flux.signal(0)
local spring = Flux.spring(0)
local tween = Flux.tween(0)
local name = Flux.Sync("Name", "")
local lookup = Flux.Sync("Name")
local maybe = Flux.Sync.get("Name")
local value = count(count() + 1)
spring(1, true)
tween(nil)
name("test")
lookup:set(1)
if maybe then maybe:update() end
Flux.Sync("Name"):set("test")
Flux.Sync.get("Name"):update()
name:of(player)("value")
name:of(player):set("ok")
Flux.Sync("Name", ""):set("ok")
local _ = count( -- comment
)
count:set(2)
name:set("ok")
local _read, callback = Flux.createSignal(0)
callback(3)
local matches = Flux.selector(count)
matches(1)
local function shadow(count)
    count(1)
end
type Removed = Flux.SyncNamespace
type OldNode = FluxPrimitives.Node<number>
local _oldGet = Flux.getter(count)
local _oldSet = Flux.setter(count)
"""
        findings = audit_flux.audit_source("writes.luau", source)
        self.assertEqual([f.line for f in findings if f.code == "F007"], list(range(8, 17)))
        self.assertEqual(sum(f.code == "F002" for f in findings), 4)

    def test_receiver_ownership_and_derivation_boundaries(self) -> None:
        source = """const count = Flux.signal(0)
count.update(function(n) return n + 1 end)
count.set(3)
Flux.createEffect(function() count:set(1) end)
const subtotal = Flux.createMemo(function()
    count:set(2)
    return count()
end)
const other = Flux.computed(function()
    count:update()
    return function() count:set(0) end
end)
Flux.scope(function()
    Flux.createEffect(function() count:set(3) end)
end)
count.update(count)
count.set(count, 2)
local function unrelated(count)
    count.update(function() end)
    return Flux.computed(function() count:set(1) end)
end
local function increment(n) return n + 1 end
count.update(increment)
count:update(increment)
count.set(table.unpack(args))
local transform = function(n) return n end
count.update(transform)
"""
        findings = audit_flux.audit_source("ownership.luau", source)
        self.assertEqual(
            sorted((f.line, f.code) for f in findings),
            [(2, "F007"), (3, "F007"), (4, "F027"), (6, "F026"), (10, "F026"), (23, "F007"), (27, "F007")],
        )

    def test_derivation_writes_through_closures(self) -> None:
        source = """const value = Flux.signal(0)
const read, write = Flux.createSignal(0)
const derived = Flux.createMemo(function()
    write(read() + 1)
    return value()
end)
const getOnly, other = Flux.createSignal(1), print
Flux.computed(function() other(getOnly()) end)
value.set(1, 2)
"""
        findings = audit_flux.audit_source("closures.luau", source)
        self.assertEqual(sorted((f.line, f.code) for f in findings), [(4, "F026"), (9, "F007")])

    def test_no_false_positives_on_clean_strict_or_comments(self) -> None:
        clean_code = """\
--!strict
-- Legacy docs note: _ATTR = {}, Flux.wrap(x), _attr_Role = "x", Flux.Sync.X = 1
local Flux = require(ReplicatedStorage.Flux)
local msg = "_tag_Active = true and Flux.catch(a, b)"
type _ATTR = "__ATTR"
local _ATTR = "shadow"
local _TAG = "tagShadow"
local count = Flux.signal(0)
local name = Flux.signal("Ada")
local user = { name = "Ada" }
local budget = { consume = function(_self, n: number) return n end }
local _used = budget:consume(5)
local fastGet, fastSet = Flux.createSignal(0)
local fastMemo = Flux.createMemo(function() return fastGet() * 2 end)
local root = Flux.scope(function()
    Flux.createEffect(function() local _ = fastMemo() end)
end)
root:Destroy()
local nullable = Flux.signal("ok" :: string?)
assert(nullable() == "ok")
nullable:set(nil)
local store = Flux.store({ items = { { id = 1, name = "A" } } })
Flux.Store.insert(store.items, { id = 2, name = "B" })
local coins = Flux.Sync("Coins", 0)
coins:set(5)
local rows = Flux.forKey(store.items, function(r) return r.id end, function(idx, item)
\treturn Flux.new "TextLabel" {
\t\tName = `Task_{item().id}`,
\t\tTitle = `Hello {user.name}`,
\t\tLayoutOrder = idx,
\t\tFlux.attr({ Role = "Row", _PrivAttr = true }),
\t\tFlux.tag("Active", function() return count() > 0 end),
\t\tFlux.changed("Text", function() end),
\t\tText = function() return `Coins: {coins()}` end,
\t}
end)
return { rows, fastSet, name, _used }
"""
        findings = audit_flux.audit_source("clean.luau", clean_code)
        self.assertEqual(findings, [], f"Unexpected findings on clean code: {findings}")

    def test_const_declarations_supported(self) -> None:
        bad_const = """\
--!strict
const Flux = require(ReplicatedStorage.Flux)
const count = Flux.signal(0)
const store = Flux.store({ items = { "a" } })
const coins = Flux.Sync("Coins", 0)
count(nil)
table.insert(store.items, "b")
coins:Destroy()
const el = Flux.new "TextLabel" {
\tText = `Coins: {coins}`,
}
return { el }
"""
        findings = audit_flux.audit_source("bad_const.luau", bad_const)
        codes = {f.code for f in findings}
        for expected in ("F005", "F006", "F007", "F008"):
            self.assertIn(expected, codes, f"Expected diagnostic {expected} on const declarations in {findings}")

        clean_const = """\
--!strict
const Flux = require(ReplicatedStorage.Flux)
const _ATTR = "shadow"
const _attr_Role = "shadow"
const count = Flux.signal(0 :: number?)
count:set(nil)
const store = Flux.store({ items = { "a" } })
Flux.Store.insert(store.items, "b")
const coins = Flux.Sync("Coins", 0)
coins:set(5)
return { _ATTR, _attr_Role, count, store, coins }
"""
        self.assertEqual(audit_flux.audit_source("clean_const.luau", clean_const), [])

    def test_hardened_audit_rules(self) -> None:
        # Multiline declarations do not misassign signal_vars; :peek() / Flux.raw() skip F008
        clean_hardened = """\
--!strict
const Flux = require(ReplicatedStorage.Flux)
const a = 1
const sig = Flux.signal("ok")
const el = Flux.new "TextLabel" {
\tText = `{sig:peek()} {Flux.raw(sig)}`,
}
return { a, el }
"""
        self.assertEqual(audit_flux.audit_source("clean_hardened.luau", clean_hardened), [])

        # Nested Flux.edit(Flux.new(...))(...), aliased new, createSignal, Flux.Sync.Typo, selector:destroy(), standalone Flux.on
        bad_hardened = """\
--!strict
const Flux = require(ReplicatedStorage.Flux)
const new = Flux.new
const getN, _setN = Flux.createSignal(1)
const sel = Flux.selector(Flux.signal(1))
const badSync = Flux.Sync.Typo
const _temp = Flux.Color.fromTemperature(6500)
const _sc = Flux.Responsive.scaleFor(100, 100)
sel:destroy()
Flux.on(Flux.signal(1), function() end)
const nested = Flux.edit(Flux.new("Frame")({}))({ _attr_Bad = 1 })
const aliased = new "TextLabel" { Text = `{getN()}` }
return { badSync, _temp, _sc, nested, aliased }
"""
        findings = audit_flux.audit_source("bad_hardened.luau", bad_hardened)
        codes = {f.code for f in findings}
        for expected in ("F002", "F003", "F004", "F008", "F009"):
            self.assertIn(expected, codes, f"Expected {expected} in {findings}")

    def test_f009_multiline_expressions_and_statements(self) -> None:
        clean_multiline = """\
--!strict
const Flux = require(ReplicatedStorage.Flux)
const count = Flux.signal(0)
const flag = true

Flux.effect(
\tFlux.on(count, function(v)
\t\tprint(v)
\tend)
)

const doubled = Flux.computed(
\tFlux.on(count, function(v)
\t\treturn v * 2
\tend)
)

const function makeRunner()
\treturn
\t\tFlux.on(count, function(v)
\t\t\tprint(v)
\t\tend)
end

const assigned =
\tFlux.on(count, function(v)
\t\tprint(v)
\tend)

const runners = {
\tFlux.on(count, function(v)
\t\tprint(v)
\tend),
}

const picked = if flag then
\tFlux.on(count, function(v)
\t\tprint(v)
\tend)
else
\tFlux.on(count, function(v)
\t\tprint(v + 1)
\tend)

const chained = flag and
\tFlux.on(count, function(v)
\t\tprint(v)
\tend)

return { doubled, makeRunner, assigned, runners, picked, chained }
"""
        self.assertEqual(
            audit_flux.audit_source("clean_f009.luau", clean_multiline),
            [],
            "Multiline Flux.on expressions must not emit F009",
        )

        bad_statements = """\
--!strict
const Flux = require(ReplicatedStorage.Flux)
const count = Flux.signal(0)
const flag = true
Flux.on(count, function(v) print(v) end)
local x = 1; Flux.on(count, function(v) print(v) end)
local s = "ok"
Flux.on(count, function(v) print(v) end)
if flag then
\tlocal chosen = if flag then 1 else 2
\tFlux.on(count, function(v) print(v) end)
else
\tFlux.on(count, function(v) print(v) end)
end
for _ = 1, 2 do
\tFlux.on(count, function(v) print(v) end)
end
Flux.effect(function()
\tFlux.on(count, function(v) print(v) end)
end)
return { x, s }
"""
        findings = audit_flux.audit_source("bad_f009.luau", bad_statements)
        f009_lines = [f.line for f in findings if f.code == "F009"]
        self.assertEqual(
            f009_lines,
            [5, 6, 8, 11, 13, 16, 19],
            f"Expected 7 standalone F009 findings, got {findings}",
        )

    def test_f010_coregui_hide_reset_button_false(self) -> None:
        bad_src = """\
--!strict
const CoreGui = require(ReplicatedStorage.FluxPrimitives).CoreGui
CoreGui.hide({ resetButton = false })
CoreGui.hide {
\tchat = true,
\tresetButton = false,
}
FluxPrimitives.CoreGui.hide({ resetButton = false })
"""
        findings = audit_flux.audit_source("bad_f010.luau", bad_src)
        f010_lines = [f.line for f in findings if f.code == "F010"]
        self.assertEqual(f010_lines, [3, 6, 8], f"Expected 3 F010 findings, got {findings}")

        clean_src = """\
--!strict
const CoreGui = require(ReplicatedStorage.FluxPrimitives).CoreGui
CoreGui.hide({ resetButton = true })
CoreGui.hide({ chat = true })
-- CoreGui.hide({ resetButton = false })
const resetButtonFlag = false
CoreGui.hide({ resetButton = resetButtonFlag })
"""
        self.assertEqual(
            audit_flux.audit_source("clean_f010.luau", clean_src),
            [],
            "Valid CoreGui.hide usage must not emit F010",
        )

    def test_cli_json_and_exit_codes(self) -> None:
        with tempfile.TemporaryDirectory(prefix="flux_audit_cli_") as tmp_str:
            tmp_dir = Path(tmp_str)
            target = tmp_dir / "sample.luau"
            target.write_text('--!strict\nlocal f = Flux.new "Frame" { _ATTR = { X = 1 } }\n', encoding="utf-8")
            proc = subprocess.run(
                [sys.executable, str(REPO_ROOT / "scripts" / "audit_flux.py"), str(target), "--json"],
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertEqual(proc.returncode, 1)
            payload = json.loads(proc.stdout)
            self.assertEqual(payload["errors"], 1)
            self.assertEqual(payload["findings"][0]["code"], "F001")

            # --list-rules --json lists every diagnostic rule.
            rules_proc = subprocess.run(
                [sys.executable, str(REPO_ROOT / "scripts" / "audit_flux.py"), "--list-rules", "--json"],
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertEqual(rules_proc.returncode, 0)
            rules_payload = json.loads(rules_proc.stdout)
            rule_codes = [r["code"] for r in rules_payload]
            self.assertEqual(rule_codes, [f"F{n:03d}" for n in range(1, 28)])

            # Missing path returns exit code 2 with stderr error
            miss_proc = subprocess.run(
                [sys.executable, str(REPO_ROOT / "scripts" / "audit_flux.py"), str(tmp_dir / "nope.luau")],
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertEqual(miss_proc.returncode, 2)
            self.assertIn("path not found", miss_proc.stderr)

    def test_lexical_scoping_and_shadowing(self) -> None:
        clean_scoped = """\
--!strict
const Flux = require(ReplicatedStorage.Flux)

const function testStore()
	const list = Flux.store({ 1, 2 })
	Flux.Store.insert(list, 3)
end

const function testPlainMirror()
	const list = { 1, 2 }
	table.insert(list, 3)
	table.remove(list, 1)
end

const outerSig = Flux.signal(0)
const function shadowParam(outerSig: (any) -> ())
	outerSig(nil)
end

const function shadowLocal()
	const x = Flux.signal(0)
	const x = { 1 }
	table.insert(x, 2)
	const lbl = Flux.new "TextLabel" { Text = `plain {x[1]}` }
	return lbl
end

return { testStore, testPlainMirror, outerSig, shadowParam, shadowLocal }
"""
        self.assertEqual(
            audit_flux.audit_source("scoped_clean.luau", clean_scoped),
            [],
            "Sibling blocks and shadowed locals/params must not leak Flux variable kinds",
        )

        nested_capture = """\
--!strict
const Flux = require(ReplicatedStorage.Flux)
const function outer()
	const state = Flux.store({ items = { 1 } })
	const sig = Flux.signal(1 :: number?)
	const slot = Flux.Clock.slot()
	const function inner()
		table.insert(state.items, 2)
		sig(nil)
		slot.cancel()
	end
	return inner
end
return outer
"""
        findings = audit_flux.audit_source("nested_capture.luau", nested_capture)
        self.assertEqual({f.code for f in findings}, {"F006", "F007", "F011"})

    def test_companion_f002_and_rules_f011_to_f017(self) -> None:
        bad_src = """\
--!strict
const Flux = require(ReplicatedStorage.Flux)
const FluxPrimitives = require(ReplicatedStorage.FluxPrimitives)
const FluxInspect = require(ReplicatedStorage.FluxInspect)

const _t1 = FluxPrimitives.Testing
const _t2 = FluxPrimitives.Compat
const _t3 = FluxPrimitives.OverlayGroup.new()
const _t4 = FluxInspect.Testing
const _t5 = LayerHost.measure(frame)
const _t6 = Drag.SLOP
const _t7 = FocusWithin.pressed
const _t8 = Virtualizer.new(scroller, {})
const _t9 = Secondary.on(btn, function() end)
const _t10 = Popper.place({})

const slot = Flux.Clock.slot()
slot.delay(0.1, function() end)
slot.cancel()
slot:destroy()

const s1 = Flux.signal(1)
const s2 = Flux.signal(2)
Flux.effect(Flux.on({ a = s1, b = s2 }, function(v)
	print(v.a, v.b)
end))

Flux.portal(overlay, { Flux.new "Frame" {} })

const press = FluxPrimitives.Pressable.new(btn, {})
press:destroy()
const tree = FluxInspect.InstanceTree.adapter({ root = game })
tree.destroy()

const v1 = FluxPrimitives.Virtualizer.mount(scroller, {
	size = 32,
	rowSize = function(_row) return 32 end,
})
const v2 = FluxPrimitives.Virtualizer.mount(scroller, {
	size = function(row) return row * 10 end,
})

const h: FluxPrimitives.Handles<string, () -> ()> = FluxPrimitives.Handles.new()
const _empty = next(h)
table.clear(h)

const _badSearch = Flux.computed(function()
	return tree.searchAsync("Frame")
end)
Flux.effect(function()
	tree.searchAsync("Frame")
	task.spawn(function()
		tree.searchAsync("Frame")
	end)
end)
return { _t1, _t2, _t3, _t4, _t5, _t6, _t7, _t8, _t9, _t10, v1, v2, _empty, _badSearch }
"""
        findings = audit_flux.audit_source("bad_f011_f017.luau", bad_src)
        codes = {f.code for f in findings}
        for expected in ("F002", "F011", "F012", "F013", "F014", "F015", "F016", "F017"):
            self.assertIn(expected, codes, f"Expected {expected} in {findings}")
        self.assertEqual(sum(1 for f in findings if f.code == "F002"), 10)
        self.assertEqual(sum(1 for f in findings if f.code == "F011"), 2)
        self.assertEqual(sum(1 for f in findings if f.code == "F014"), 3)
        self.assertEqual(sum(1 for f in findings if f.code == "F015"), 2)
        self.assertEqual(sum(1 for f in findings if f.code == "F016"), 2)
        self.assertEqual(sum(1 for f in findings if f.code == "F017"), 3)

        clean_src = """\
--!strict
const Flux = require(ReplicatedStorage.Flux)
const FluxPrimitives = require(ReplicatedStorage.FluxPrimitives)
const FluxInspect = require(ReplicatedStorage.FluxInspect)

const _grp: FluxPrimitives.OverlayGroup = FluxPrimitives.Overlay.group()
const slot = Flux.Clock.slot()
slot:delay(0.1, function() end)
slot:defer(function() end)
slot:cancel()
const _act = slot:active()
slot:Destroy()

const s1 = Flux.signal(1)
const s2 = Flux.signal(2)
Flux.effect(Flux.on({ s1, s2 }, function(vals)
	print(vals[1], vals[2])
end))
const _rawDictOn = Flux.on({ a = s1 }, function(m)
	return m.a:get()
end)

const unmount = Flux.mount(function()
	return Flux.portal(overlay, { Flux.new "Frame" {} })
end)

const press = FluxPrimitives.Pressable.new(btn, {})
press:Destroy()
const tree = FluxInspect.InstanceTree.adapter({ root = game })
tree:Destroy()

const v1 = FluxPrimitives.Virtualizer.mount(scroller, {
	size = function() return 32 end,
})
const v2 = FluxPrimitives.Virtualizer.mount(scroller, {
	rowSize = function(row) return row * 10 end,
})

const h = FluxPrimitives.Handles.new()
const _empty = FluxPrimitives.Handles.isEmpty(h)
FluxPrimitives.Handles.clear(h)
const plain = { a = 1 }
const _plainEmpty = next(plain)
table.clear(plain)

const _okSearch = Flux.computed(function()
	return tree.search("Frame")
end)
Flux.effect(function()
	Flux.untrack(function()
		task.spawn(function()
			tree.searchAsync("Frame")
		end)
	end)
	task.defer(function()
		tree.searchAsync("Frame")
	end)
end)
return { _grp, _act, _rawDictOn, unmount, v1, v2, _empty, _plainEmpty, _okSearch }
"""
        self.assertEqual(
            audit_flux.audit_source("clean_f011_f017.luau", clean_src),
            [],
            "Clean companion/Flux 0.7.0 usage must not emit F002 or F011-F017",
        )

    def test_f003_and_f008_after_nested_if_expr_and_keyword_members(self) -> None:
        nested_if_src = """\
--!strict
const Flux = require(ReplicatedStorage.Flux)
const count = Flux.signal(0)
const label = Flux.new "TextLabel" {
	[Flux.OnEvent "Activated"] = function()
		const picked = if a then if b then 1 else 2 else 3
		const prop = range.if
		stream:end()
		const insideCfg = { _attr_Inner = true, Label = `Inside {count()}` }
		return picked, prop, insideCfg
	end,
	_attr_Role = "badge",
	Name = `Count: {count()}`,
}
const edited = Flux.edit(label) {
	[Flux.OnEvent "MouseEnter"] = function()
		const val = if x then if y then "a" elseif z then "b" else "c" else "d"
		const field = obj.if
		obj:end()
		return val, field
	end,
	_tag_Selected = true,
	Text = `Edit: {count()}`,
}
return { label, edited }
"""
        findings = audit_flux.audit_source("nested_if_callback.luau", nested_if_src)
        f003_lines = [f.line for f in findings if f.code == "F003"]
        f008_lines = [f.line for f in findings if f.code == "F008"]
        self.assertEqual(
            {f.code for f in findings},
            {"F003", "F008"},
            f"Expected only F003 and F008 findings, got: {findings}",
        )
        self.assertEqual(f003_lines, [12, 22], f"Expected F003 on direct props only, got: {findings}")
        self.assertEqual(f008_lines, [13, 23], f"Expected F008 on direct props only, got: {findings}")

    def test_rules_f018_to_f024_and_expanded_f006(self) -> None:
        bad_src = """\
--!strict
const Flux = require(ReplicatedStorage.Flux)

const count = Flux.signal(0)
const label = Flux.signal("hi")
const getCount = Flux.createMemo(function() return count() end)
const unannotated = Flux.signal(nil)
const store = Flux.store({ items = { "a", "b" } })
const selectedId = Flux.signal(1 :: number?)
const rows = Flux.signal({ { id = 1, name = "A" } })

table.clear(store.items)
table.sort(store.items)
for _, v in pairs(store) do
	print(v)
end
for _, v in ipairs(store.items) do
	print(v)
end

const function BadCard(props: any)
	const OWN = Flux.own({ title = Flux.prop("x") })
	if count == 5 or 3 < getCount then
		print("bad")
	end
	return Flux.new "TextLabel" {
		Text = function() return label() end,
		Name = function() return count:get() end,
		Flux.tag(Flux.pick(function() return count() > 0 end, "Active")),
		OWN,
	}
end

const badComp = Flux.computed(function()
	task.wait(0.1)
	return count()
end)

const badSync = Flux.Sync("Vol", 1):validate(function(_p, v)
	Flux.Clock.wait(0.1)
	return type(v) == "number"
end)

const badList = Flux.forKey(rows, function(r) return r.id end, function(idx, row)
	return Flux.new "TextButton" {
		LayoutOrder = idx,
		Flux.tag("Selected", function() return selectedId() == row:peek().id end),
	}
end)

return { unannotated, BadCard, badComp, badSync, badList }
"""
        findings = audit_flux.audit_source("bad_perf_rules.luau", bad_src)
        codes = {f.code for f in findings}
        for expected in ("F006", "F018", "F019", "F020", "F021", "F022", "F023", "F024"):
            self.assertIn(expected, codes, f"Expected {expected} in {findings}")
        self.assertEqual(sum(1 for f in findings if f.code == "F006"), 4)
        self.assertEqual(sum(1 for f in findings if f.code == "F018"), 1)
        self.assertEqual(sum(1 for f in findings if f.code == "F019"), 2)
        self.assertEqual(sum(1 for f in findings if f.code == "F020"), 2)
        self.assertEqual(sum(1 for f in findings if f.code == "F021"), 1)
        self.assertEqual(sum(1 for f in findings if f.code == "F022"), 2)
        self.assertEqual(sum(1 for f in findings if f.code == "F023"), 1)
        self.assertEqual(sum(1 for f in findings if f.code == "F024"), 1)

        clean_src = """\
--!strict
const Flux = require(ReplicatedStorage.Flux)

const OWN = Flux.own({ title = Flux.prop("x") })
const count = Flux.signal(0)
const label = Flux.signal("hi")
const nullableUser = Flux.signal(nil :: { id: number }?)
const typedNil: Flux.State<Frame?> = Flux.signal(nil)
const selectedId = Flux.signal(nil :: number?)
const isSelected = Flux.selector(selectedId)
const rows = Flux.signal({ { id = 1, name = "A" } })

const function GoodCard(props: any)
	if count() == 5 and nullableUser ~= nil and count == count then
		print("ok")
	end
	return Flux.new "TextLabel" {
		Text = label,
		Name = function() return `{count()}` end,
		Flux.tag({
			Active = function() return count() > 0 end,
			Flux.pick(nullableUser, "HasUser"),
			Flux.pick(function() return count() > 0 end, "Pos", "Zero"),
		}),
		OWN,
	}
end

Flux.effect(function()
	Flux.untrack(function()
		task.spawn(function()
			task.wait(0.1)
		end)
	end)
end)

const goodList = Flux.forKey(rows, function(r) return r.id end, function(idx, row)
	const id = row:peek().id
	const ok = selectedId() ~= nil
	return Flux.new "TextButton" {
		LayoutOrder = idx,
		Visible = ok,
		Flux.tag("Selected", function() return isSelected(id) end),
	}
end)

return { typedNil, GoodCard, goodList }
"""
        self.assertEqual(
            audit_flux.audit_source("clean_perf_rules.luau", clean_src),
            [],
            "Clean strict fast-path Flux code must not trigger F006 or F018-F025",
        )

    def test_audit_hardening_edge_cases_and_f025(self) -> None:
        edge_bad = """\
--!strict
const Flux = require(ReplicatedStorage.Flux)

const status = Flux.signal("idle")
const num = Flux.signal(0)
const getX, setX = Flux.createSignal(nil)
const label = Flux.signal("hi")
const syncSig = Flux.Sync("Mode", "a")
syncSig:validate(function(_p, v)
	coroutine.yield()
	return type(v) == "string"
end)

if status == "idle" or num == -1 then
	print("bad cmp")
end

const card = Flux.new "TextButton" {
	{
		_attr_Role = "btn",
		Text = function() return label() end,
		Flux.tag(Flux.pick(function() return num() > 0 end, "Active")),
	} :: Flux.Props<"TextButton">,
}

Flux.effect(Flux.on(num, function()
	local sig: any = nil
	sig:Wait()
	return function()
		print("leaked")
	end
end))

Flux.createEffect(function()
	return function()
		print("leaked2")
	end
end)

return { getX, setX, card }
"""
        findings = audit_flux.audit_source("edge_bad.luau", edge_bad)
        codes = [f.code for f in findings]
        self.assertIn("F003", codes, f"F003 must catch _attr_* inside nested defaults table: {findings}")
        self.assertIn("F019", codes, f"F019 must catch wrapper inside nested defaults table: {findings}")
        self.assertEqual(codes.count("F020"), 2, f"F020 must catch non-empty strings & negative numbers: {findings}")
        self.assertIn("F021", codes, f"F021 must catch unannotated createSignal(nil): {findings}")
        self.assertEqual(codes.count("F022"), 2, f"F022 must catch coroutine.yield and :Wait() in Flux.on: {findings}")
        self.assertIn("F024", codes, f"F024 must catch boolean Flux.pick inside nested defaults table: {findings}")
        self.assertEqual(codes.count("F025"), 2, f"F025 must catch returned cleanup functions in effect/createEffect: {findings}")

        edge_clean = """\
--!strict
const Flux = require(ReplicatedStorage.Flux)

const form = { validate = function(_self: any, fn: () -> ()) return fn end }
form:validate(function()
	task.wait(0.1)
end)

const mode = Flux.signal("compact")
const selectedId = Flux.signal(1 :: number?)
const disabled = Flux.signal(false)
const user = Flux.signal(nil :: { name: string }?)
const rows = Flux.signal({ { id = 1 } })

const list = Flux.forKey(rows, function(r) return r.id end, function(_idx, row)
	const id = row:peek().id
	return Flux.new "TextButton" {
		Visible = function() return mode() == "compact" end,
		Activated = function()
			if selectedId() == id then
				selectedId:set(nil)
			end
		end,
		Flux.tag(Flux.pick(function() return (not disabled()) and user() end, "Ready")),
	}
end)

return list
"""
        self.assertEqual(
            audit_flux.audit_source("edge_clean.luau", edge_clean),
            [],
            "Non-Sync :validate, literal comparisons/event handlers in forKey, and truthy non-bool Flux.pick must stay clean",
        )

    def test_f002_type_only_exports_and_f003_error_severity_regressions(self) -> None:
        clean_src = """\
--!strict
const Flux = require(ReplicatedStorage.Flux)
const FluxPrimitives = require(ReplicatedStorage.FluxPrimitives)

type MyDraft = FluxPrimitives.Draft
type MyScope = FluxPrimitives.FocusScope
type MyWithin = FluxPrimitives.FocusWithin
type MyRoving = FluxPrimitives.RovingFocus

const function acceptHandles(
	_a: FluxPrimitives.Draft,
	_b: FluxPrimitives.FocusScope,
	_c: FluxPrimitives.FocusWithin,
	_d: FluxPrimitives.RovingFocus
)
end

const privateTable = {
	_Text = function(_t: string) end,
	_Score = 10,
}

const btn = Flux.new "TextButton" {
	Text = "OK",
	Flux.attr({ _PrivAttr = true }),
	Flux.changed("Text", function(_t) end),
}
const textNode = Flux.property(btn, "Text")
const callTextNode = Flux(btn, "Text")

return { acceptHandles, privateTable, textNode, callTextNode }
"""
        self.assertEqual(
            audit_flux.audit_source("clean_f002_f003.luau", clean_src),
            [],
            "Type-only FluxPrimitives exports, private tables, and plain Flux.property/Flux() must stay clean",
        )

        bad_src = """\
--!strict
const Flux = require(ReplicatedStorage.Flux)
const FluxPrimitives = require(ReplicatedStorage.FluxPrimitives)

const badScope = FluxPrimitives.FocusScope.new(frame, {})
const badDraft = FluxPrimitives.Draft.new(val)

const label = Flux.new "TextLabel" {
	_Text = function(_t) end,
}
const edited = Flux.edit(label) {
	_Visible = function(_v) end,
}
const a1 = Flux.property(btn, "$Score")
const a2 = Flux.property(btn, "#Active")
const a3 = Flux(btn, "_attr_Score")
const a4 = Flux(btn, "_tag_Active")

return { badScope, badDraft, label, edited, a1, a2, a3, a4 }
"""
        findings = audit_flux.audit_source("bad_f002_f003.luau", bad_src)
        f002 = [f for f in findings if f.code == "F002"]
        f003 = [f for f in findings if f.code == "F003"]
        self.assertEqual(len(f002), 2, f"Expected 2 F002 runtime-access findings, got: {findings}")
        self.assertTrue(all(f.severity == "error" for f in f002), f"F002 must be error severity: {f002}")
        self.assertEqual(len(f003), 6, f"Expected 6 F003 findings (_Text, _Visible, 4 prefixed calls), got: {findings}")
        self.assertTrue(all(f.severity == "error" for f in f003), f"F003 must be error severity: {f003}")
        hints = "\n".join(f.hint for f in f003)
        self.assertIn('Flux.changed("Text", fn)', hints)
        self.assertIn('Flux.changed("Visible", fn)', hints)
        self.assertIn('Flux.attr(inst, "Score")', hints)
        self.assertIn('Flux.tag(inst, "Active")', hints)

    def test_bracketed_string_literal_keys_f001_and_f003(self) -> None:
        clean_src = """\
--!strict
const Flux = require(ReplicatedStorage.Flux)

const plainTable = {
	["__ATTR"] = { Score = 1 },
	['_TAG'] = { "Enemy" },
	["_attr_Score"] = 1,
	['__attr_Score'] = function(_v) end,
	["_tag_Active"] = true,
	['__tag_Active'] = function(_v) end,
	["_Visible"] = function(_v) end,
}

const frame = Flux.new "Frame" {
	["Name"] = "Card",
	['ZIndex'] = 2,
	Flux.attr({ ["_Visible"] = true, ["__ATTR"] = 1 }),
}

const edited = Flux.edit(frame) {
	["Name"] = "Updated",
	['LayoutOrder'] = 3,
}

return { plainTable, frame, edited }
"""
        self.assertEqual(
            audit_flux.audit_source("clean_bracket_keys.luau", clean_src),
            [],
            "Regular tables outside Flux.new/edit and valid non-legacy bracket keys must stay clean",
        )

        bad_src = """\
--!strict
const Flux = require(ReplicatedStorage.Flux)
const refSig = Flux.signal(nil :: Frame?)
const noop = function(_v: any) end

const frame = Flux.new "Frame" {
	["__ATTR"] = { Score = 1 },
	['_TAG'] = { "Enemy" },
	["__EVENT"] = { Visible = noop },
	['_REF'] = refSig,
	["__CLEAN"] = { noop },
	["_attr_Score"] = 1,
	['__attr_Score'] = noop,
	["_tag_Active"] = true,
	['__tag_Active'] = noop,
	["_Visible"] = noop,
}

const edited = Flux.edit(frame) {
	['__ATTR'] = { Score = 2 },
	["__TAG"] = { "Boss" },
	['_attr_Health'] = 100,
	["__tag_Boss"] = noop,
	['_Visible'] = noop,
}

return { frame, edited }
"""
        findings = audit_flux.audit_source("bad_bracket_keys.luau", bad_src)
        f001 = [f for f in findings if f.code == "F001"]
        f003 = [f for f in findings if f.code == "F003"]
        self.assertEqual(len(f001), 7, f"Expected 7 bracketed F001 findings, got: {findings}")
        self.assertTrue(all(f.severity == "error" for f in f001), f"F001 must be error severity: {f001}")
        self.assertEqual(len(f003), 8, f"Expected 8 bracketed F003 findings, got: {findings}")
        self.assertTrue(all(f.severity == "error" for f in f003), f"F003 must be error severity: {f003}")
        hints = "\n".join(f.hint for f in f003)
        self.assertIn("Flux.attr(name, val)", hints)
        self.assertIn("Flux.changed.attr(name, fn)", hints)
        self.assertIn("Flux.tag(name, cond)", hints)
        self.assertIn("Flux.changed.tag(tag, fn)", hints)
        self.assertIn('Flux.changed("Visible", fn)', hints)

    def test_f007_terse_signals_readonly_nodes_and_typed_fields(self) -> None:
        clean_src = """\
--!strict
const Flux = require(ReplicatedStorage.Flux)

const terse = Flux(0)
const _r0 = terse()
terse:set(1)
terse:update(function(n: number) return n + 1 end)

const c1 = Flux(function() return terse() * 2 end)
const c2 = Flux.computed(function() return terse() + 1 end)
const p1 = Flux.property(frame, "Name")
const fs = Flux.fromSignal(btn.Activated, 0)
const sf = Flux.safe(function() return terse() end, 0)
const pk = Flux.pick(cond, "a", "b")
const fb = Flux.fallback(opt, 0)
const cl = Flux.collection("Enemy")
const sel = Flux.selector(terse)
const _reads = { c1(), c2(), p1(), fs(), sf(), pk(), fb(), cl(), sel(1) }

const OWN = Flux.own({
	count = Flux.prop() :: Flux.Signal<number>,
	label = Flux.prop() :: Flux.Node<string>,
	title = Flux.prop() :: Flux.Reactive<string>,
})
export type CounterProps = Flux.Props<"TextButton", typeof(OWN)>

const function InlineCounter(props: { count: Flux.State<number>, label: Flux.Node<string> })
	props.count:set(props.count() + 1)
	return props.label()
end

const function SplitCounter(props: CounterProps)
	const own, _rest = Flux.splitOwn(props, OWN)
	own.count:set(own.count() + 1)
	return own.label()
end

const function Shadowed()
	const own = { count = function(n: number) return n end }
	return own.count(42)
end

return { _r0, _reads, InlineCounter, SplitCounter, Shadowed }
"""
        self.assertEqual(
            audit_flux.audit_source("clean_f007_extended.luau", clean_src),
            [],
            "Zero-arg reads, colon writes, Flux.selector(key), and shadowed tables must stay clean",
        )

        bad_src = """\
--!strict
const Flux = require(ReplicatedStorage.Flux)

const terse = Flux(0)
terse(1)
terse.set(2)

const fnNode = Flux(function() return terse() end)
const propCall = Flux(frame, "Visible")
const comp = Flux.computed(function() return terse() end)
const prop = Flux.property(frame, "Name")
const fromSig = Flux.fromSignal(btn.Activated)
const safeNode = Flux.safe(function() return 1 end, 0)
const pickNode = Flux.pick(cond, 1, 2)
const fbNode = Flux.fallback(opt, 0)
const collNode = Flux.collection("Enemy")

fnNode(1)
propCall(true)
comp(2)
prop("x")
fromSig(1)
safeNode(3)
pickNode(4)
fbNode(5)
collNode({})

const OWN = Flux.own({
	count = Flux.prop() :: Flux.Signal<number>,
	label = Flux.prop() :: Flux.Node<string>,
})
export type CounterProps = Flux.Props<"TextButton", typeof(OWN)>

const function InlineCounter(props: { count: Flux.State<number>, label: Flux.Node<string> })
	props.count(props.count() + 1)
	props.label("nope")
end

const function SplitCounter(props: CounterProps)
	const own, _rest = Flux.splitOwn(props, OWN)
	own.count(5)
	own.label("nope")
	props.count(6)
end

const function DirectParam(count: Flux.State<number>)
	count(count() + 1)
end

return { InlineCounter, SplitCounter, DirectParam }
"""
        findings = audit_flux.audit_source("bad_f007_extended.luau", bad_src)
        f007 = [f for f in findings if f.code == "F007"]
        self.assertEqual(
            len(f007),
            17,
            f"Expected 17 F007 findings (2 terse + 9 read-only nodes + 2 inline props + 3 own/Props + 1 direct param), got: {findings}",
        )
        self.assertTrue(all(f.severity == "error" for f in f007), f"F007 must be error severity: {f007}")

    def test_hoisted_and_reused_flux_constructors(self) -> None:
        clean_src = """\
--!strict
const Flux = require(ReplicatedStorage.Flux)
const count = Flux.signal(0)
const makeLabel = Flux.new "TextLabel"
const patch = Flux.edit(box)
const built = Flux.new "Frame" { Name = "Ok" }
makeLabel {
	Text = function() return `Count: {count()}` end,
	Flux.attr("Role", "Title"),
}
patch({ Visible = true })
return { built }
"""
        self.assertEqual(
            audit_flux.audit_source("clean_hoisted.luau", clean_src),
            [],
            "Clean hoisted/reused constructors must produce zero findings",
        )

        bad_src = """\
--!strict
const Flux = require(ReplicatedStorage.Flux)
const count = Flux.signal(0)
const makeLabel = Flux.new "TextLabel"
const patch = Flux.edit(box)
const new = Flux.new
const makeBtn = new "TextButton"

makeLabel {
	__ATTR = { Role = "Title" },
	Text = `Count: {count}`,
	Visible = function() return count() end,
}
patch {
	_Text = onText,
}
patch({
	__REF = ref,
	Text = `Patch: {count}`,
})
makeBtn {
	__CLEAN = conn,
}
"""
        findings = audit_flux.audit_source("bad_hoisted.luau", bad_src)
        codes = sorted((f.line, f.code) for f in findings)
        self.assertEqual(
            codes,
            [
                (10, "F001"),
                (11, "F008"),
                (12, "F019"),
                (15, "F003"),
                (18, "F001"),
                (19, "F008"),
                (22, "F001"),
            ],
            f"Expected table-body rules to fire on hoisted/reused constructors, got: {findings}",
        )

    def test_attr_tag_readers_and_sync_of_tracking(self) -> None:
        clean_src = """\
--!strict
const Flux = require(ReplicatedStorage.Flux)
const health = Flux.attr(inst, "Health")
const active = Flux.tag(inst, "Active")
const attrDir = Flux.attr("Health", 100)
const tagDir = Flux.tag("Active", active)
const coins = Flux.Sync("Coins", 0)
const playerCoins = coins:of(player)
const inlineCoins = Flux.Sync("XP", 0):of(player)

const _a = health() == 100
const _b = active() == true
playerCoins:set(10)
playerCoins:Destroy()
inlineCoins:set(20)
inlineCoins:Destroy()
return { attrDir, tagDir, _a, _b }
"""
        self.assertEqual(
            audit_flux.audit_source("clean_readers_sync_of.luau", clean_src),
            [],
            "Clean 2-arg attr/tag readers, directives, and :of(player) sub-signals must stay clean",
        )

        bad_src = """\
--!strict
const Flux = require(ReplicatedStorage.Flux)
const health = Flux.attr(inst, "Health")
const active = Flux.tag(inst, "Active")
const coins = Flux.Sync("Coins", 0)
const playerCoins = coins:of(player)
const inlineCoins = Flux.Sync("XP", 0):of(player)
const view = Flux.Sync("Coins")
const viewPlayer = view:of(player)

const _c1 = health == 100
const _c2 = active == true
health:set(50)
active(false)
playerCoins(5)
inlineCoins(6)
const _c3 = playerCoins == 5
viewPlayer:set(1)
const _ui = Flux.new "TextLabel" {
	Text = `HP {health} / Coins {playerCoins}`,
}
const _derived = Flux(function()
	playerCoins:set(9)
	return inlineCoins()
end)
return { _c1, _c2, _c3, _ui, _derived }
"""
        findings = audit_flux.audit_source("bad_readers_sync_of.luau", bad_src)
        codes = sorted((f.line, f.code) for f in findings)
        self.assertEqual(
            codes,
            [
                (9, "F007"),
                (11, "F020"),
                (12, "F020"),
                (13, "F007"),
                (14, "F007"),
                (15, "F007"),
                (16, "F007"),
                (17, "F020"),
                (18, "F007"),
                (20, "F008"),
                (23, "F026"),
            ],
            f"Expected F007/F008/F020/F026 on attr/tag readers and :of(player), got: {findings}",
        )

    def test_terse_flux_computed_derivation_checks(self) -> None:
        clean_src = """\
--!strict
const Flux = require(ReplicatedStorage.Flux)
const count = Flux(0)
const name = Flux(inst, "Name")
const fnFactory = Flux(function()
	return function()
		count:set(1)
	end
end)
return { count, name, fnFactory }
"""
        self.assertEqual(
            audit_flux.audit_source("clean_terse_computed.luau", clean_src),
            [],
            "Clean Flux(value), Flux(inst, prop), and nested callbacks in Flux(fn) must stay clean",
        )

        bad_src = """\
--!strict
const Flux = require(ReplicatedStorage.Flux)
const count = Flux(0)
const derived = Flux(function()
	count:set(1)
	task.wait(0.1)
	return tree.searchAsync("Part")
end)
const onDerived = Flux(Flux.on(count, function()
	count:set(2)
	return 0
end))
return { derived, onDerived }
"""
        findings = audit_flux.audit_source("bad_terse_computed.luau", bad_src)
        codes = sorted((f.line, f.code) for f in findings)
        self.assertEqual(
            codes,
            [(5, "F026"), (6, "F022"), (7, "F017"), (10, "F026")],
            f"Expected F026/F022/F017 on Flux(function() ... end), got: {findings}",
        )

    def test_f002_breaking_070_primitives_types(self) -> None:
        clean_src = """\
--!strict
const FluxPrimitives = require(ReplicatedStorage.FluxPrimitives)
const Pointer = FluxPrimitives.Pointer
export type Axis = FluxPrimitives.PointerAxis
export type Axis2 = Pointer.Axis
export type Opts = FluxPrimitives.HotkeyOptions
export type Lv = FluxPrimitives.ListValue<string>
export type Lo = FluxPrimitives.ListOptions<string>
return {}
"""
        self.assertEqual(
            audit_flux.audit_source("clean_primitives_types.luau", clean_src),
            [],
            "0.7.0 FluxPrimitives replacement types must stay clean",
        )

        bad_src = """\
--!strict
export type A = FluxPrimitives.DragAxis
export type B = FluxPrimitives.HotkeysOptions
export type C = FluxPrimitives.LayerDisplayOverride
export type D = FluxPrimitives.ValueListValue<string>
export type E = FluxPrimitives.ValueListOptions<string>
export type F = Drag.Axis
export type G = FluxPrimitives.Drag.Axis
"""
        findings = audit_flux.audit_source("bad_primitives_types.luau", bad_src)
        codes = sorted((f.line, f.code) for f in findings)
        self.assertEqual(
            codes,
            [(2, "F002"), (3, "F002"), (4, "F002"), (5, "F002"), (6, "F002"), (7, "F002"), (8, "F002")],
            f"Expected F002 on all 0.7.0 breaking FluxPrimitives types, got: {findings}",
        )

    def test_070_audit_rules_updates(self) -> None:
        # 1. Restored Flux.Here & Flux.Otherwise, colon ClockSlot, F023 exemptions, Spring/Tween, scope/async :Destroy()
        clean_src = """\
--!strict
const Flux = require(ReplicatedStorage.Flux)
const FluxPrimitives = require(ReplicatedStorage.FluxPrimitives)

export type Runner = Flux.Here
export type FallbackKey = Flux.Otherwise
export type FollowOpts = FluxPrimitives.PointerFollowOptions

const slot = Flux.Clock.slot()
slot:defer(function() end)
slot:delay(0.1, function() end)
slot:cancel()
const _a = slot:active()
slot:Destroy()

const scope, _val = Flux.scope(function()
	return 1
end)
scope:Destroy()
const res = Flux.async(Flux.signal(1), function(n) return n end)
res:Destroy()

const function anim(sp: Flux.Spring<number>, tw: Flux.Tween<number>)
	sp:set(1)
	tw:set(2)
	return sp() + tw()
end

const selectedId = Flux.signal(1 :: number?)
const rows = Flux.signal({ { id = 1 } })
const list = Flux.forKey(rows, function(r) return r.id end, function(_idx, row)
	const id = row:peek().id
	const _un = Flux.listen(selectedId, function()
		if selectedId() == id then print("hit") end
	end)
	return Flux.new "TextButton" {
		Flux.changed("Text", function() if selectedId() == id then print("c") end end),
		Flux.changed { Text = function() if selectedId() == id then print("cm") end end },
		Flux.changed.attr("Role", function() if selectedId() == id then print("ca") end end),
		Flux.changed.tag("Sel", function() if selectedId() == id then print("ct") end end),
		Flux.ref(function(_inst) if selectedId() == id then print("r") end end),
		onSecondary = function() if selectedId() == id then print("s") end end,
		onStart = function() if selectedId() == id then print("st") end end,
		onEnd = function() if selectedId() == id then print("e") end end,
		onStep = function() if selectedId() == id then print("sp") end end,
	}
end)

return { _a, anim, list }
"""
        self.assertEqual(
            audit_flux.audit_source("clean_070_updates.luau", clean_src),
            [],
            "Restored types, colon ClockSlot, F023 listener exemptions, and Spring/Tween valid usage must stay clean",
        )

        # 2. Dot ClockSlot (F011), 25 removed FluxPrimitives types + Drag.FollowOptions + Interact.Services + LayerHost.currentDisplay* (F002),
        #    Sync.get().set() & count.set(fnCall()) (F007), own.count:set in computed (F026), Spring/Tween annotations,
        #    backtick F003, scope/async :destroy() (F014)
        bad_src = """\
--!strict
const Flux = require(ReplicatedStorage.Flux)
const FluxPrimitives = require(ReplicatedStorage.FluxPrimitives)

const slot = Flux.Clock.slot()
slot.defer(function() end)
slot.delay(0.1, function() end)
slot.cancel()
const _act = slot.active()
slot.Destroy()

export type T1 = FluxPrimitives.DateRange
export type T2 = FluxPrimitives.DateValue
export type T3 = FluxPrimitives.DateMode
export type T4 = FluxPrimitives.DateDayState
export type T5 = FluxPrimitives.DateParts
export type T6 = FluxPrimitives.HighlightOptions
export type T7 = FluxPrimitives.RelativeStyle
export type T8 = FluxPrimitives.DurationFormatOptions
export type T9 = FluxPrimitives.DurationUnit
export type T10 = FluxPrimitives.RelativeOptions
export type T11 = FluxPrimitives.TimeOfDayOptions
export type T12 = FluxPrimitives.FrameBudgetCheckpoint
export type T13 = FluxPrimitives.FrameBudgetJob
export type T14 = FluxPrimitives.FrameBudgetOptions
export type T15 = FluxPrimitives.FuzzyTier
export type T16 = FluxPrimitives.FuzzyMatch
export type T17 = FluxPrimitives.FuzzyOptions
export type T18 = FluxPrimitives.UserInfo
export type T19 = FluxPrimitives.UserLookupConfig
export type T20 = FluxPrimitives.UserLookupBackend
export type T21 = FluxPrimitives.VariantStyle
export type T22 = FluxPrimitives.VariantCompound
export type T23 = FluxPrimitives.VariantSelection
export type T24 = FluxPrimitives.VariantsDefinition
export type T25 = Drag.FollowOptions
export type T26 = FluxPrimitives.Drag.FollowOptions
export type T27 = FluxPrimitives.HoverServices
export type T28 = Interact.Services
export type T29 = FluxPrimitives.Interact.Services
const _d1 = LayerHost.currentDisplay()
const _d2 = FluxPrimitives.LayerHost.currentDisplaySource()

const count = Flux.signal(0)
count.set(nextVal())
Flux.Sync.get("Coins").set(5)
const view = Flux.Sync("Coins")
view.set(10)

const OWN = Flux.own({ count = Flux.prop() :: Flux.Signal<number> })
export type MyProps = Flux.Props<"Frame", typeof(OWN)>
const function BadComp(props: MyProps, sp: Flux.Spring<number>, tw: Flux.Tween<number>)
	const own, _rest = Flux.splitOwn(props, OWN)
	const _c = Flux.computed(function()
		own.count:set(1)
		sp:set(2)
		return tw()
	end)
	tw(3)
	return _c
end

const _b1 = Flux.property(btn, `$Score`)
const _b2 = Flux(btn, `#Active`)
const _b3 = Flux(btn, `_attr_Score`)
const _b4 = Flux.property(btn, `_tag_Active`)

const sc, _v = Flux.scope(function() return 1 end)
sc:destroy()
const res = Flux.async(count, function(n) return n end)
res:destroy()

return { _act, _d1, _d2, BadComp, _b1, _b2, _b3, _b4 }
"""
        findings = audit_flux.audit_source("bad_070_updates.luau", bad_src)
        by_code: dict[str, list[audit_flux.Finding]] = {}
        for f in findings:
            by_code.setdefault(f.code, []).append(f)

        self.assertEqual(len(by_code.get("F011", [])), 5, f"Expected 5 F011 dot ClockSlot findings, got: {findings}")
        self.assertEqual(
            len(by_code.get("F002", [])),
            31,
            f"Expected 31 F002 findings (25 types + 2 Drag.FollowOptions + 2 Interact.Services + 2 currentDisplay*), got: {by_code.get('F002')}",
        )
        self.assertEqual(len(by_code.get("F003", [])), 4, f"Expected 4 backtick F003 findings, got: {by_code.get('F003')}")
        self.assertEqual(len(by_code.get("F014", [])), 2, f"Expected 2 F014 findings (scope + async), got: {by_code.get('F014')}")
        self.assertEqual(len(by_code.get("F026", [])), 2, f"Expected 2 F026 findings (own.count + sp), got: {by_code.get('F026')}")

        f007 = by_code.get("F007", [])
        self.assertEqual(len(f007), 4, f"Expected 4 F007 findings (nextVal, Sync.get, view, tw(3)), got: {f007}")
        sync_msgs = [f.message for f in f007 if "Sync" in f.message]
        self.assertEqual(len(sync_msgs), 2, f"Sync view dot-writes must report read-only Sync view error: {f007}")
        self.assertTrue(any("Missing signal receiver" in f.message for f in f007), f"count.set(nextVal()) must report missing receiver: {f007}")

    def test_collect_luau_files_ignores_ancestor_skip_dirs(self) -> None:
        with tempfile.TemporaryDirectory(prefix="flux_skip_dirs_") as tmp_str:
            target = Path(tmp_str) / "build" / "project"
            kept_file = target / "src" / "main.luau"
            nested_skipped = target / "build" / "generated.luau"
            kept_file.parent.mkdir(parents=True)
            nested_skipped.parent.mkdir(parents=True)

            bad_code = '--!strict\nconst f = Flux.new "Frame" { _ATTR = { X = 1 } }\nreturn f\n'
            kept_file.write_text(bad_code, encoding="utf-8")
            nested_skipped.write_text(bad_code, encoding="utf-8")

            files, missing = audit_flux.collect_luau_files([target])
            self.assertEqual(missing, [])
            self.assertEqual(files, [kept_file])

            proc = subprocess.run(
                [sys.executable, str(REPO_ROOT / "scripts" / "audit_flux.py"), str(target), "--json"],
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertEqual(proc.returncode, 1)
            payload = json.loads(proc.stdout)
            self.assertEqual(payload["files_scanned"], 1)
            self.assertEqual(payload["errors"], 1)
            self.assertEqual(len(payload["findings"]), 1)
            self.assertEqual(Path(payload["findings"][0]["file"]).resolve(), kept_file.resolve())

    def test_audit_flux_070_sync_view_template_and_yields(self) -> None:
        sample = """--!strict
local Flux = require("./src")
local bp = Flux.breakpoint()
local view = Flux.Sync("Coins")
view:Destroy()
local ro = Flux.show(view, function()
	return Flux.new "Frame" {}
end)
ro:set(nil)
local tpl = Flux.template "Frame" { _ATTR = { X = 1 } }
tpl:destroy()
Flux.batch(function()
	task.wait(0.1)
end)
Flux.watch(view, function(_next, _prev)
	task.wait(0.1)
end)
return bp
"""
        findings = audit_flux.audit_source("sample.luau", sample)
        by_code: dict[str, list[audit_flux.Finding]] = {}
        for f in findings:
            by_code.setdefault(f.code, []).append(f)

        self.assertTrue(
            any("Flux.breakpoint" in f.message for f in by_code.get("F002", [])),
            f"Expected F002 for Flux.breakpoint, got: {by_code.get('F002')}",
        )
        self.assertEqual(by_code.get("F005", []), [], f"sync_view:Destroy() must not emit F005: {by_code.get('F005')}")
        f007 = by_code.get("F007", [])
        self.assertTrue(
            any("read-only" in f.message and "Sync" in f.message for f in f007),
            f"sync_view:Destroy() must emit F007 read-only Sync diagnostic: {f007}",
        )
        self.assertTrue(
            any("ro" in f.message for f in f007),
            f"Flux.show node write must emit F007: {f007}",
        )
        self.assertTrue(
            any("_ATTR" in f.message for f in by_code.get("F001", [])),
            f"Flux.template table must be audited for F001: {by_code.get('F001')}",
        )
        self.assertTrue(
            any("destroy" in f.message for f in by_code.get("F014", [])),
            f"Flux.template :destroy() must emit F014: {by_code.get('F014')}",
        )
        f022 = by_code.get("F022", [])
        self.assertTrue(any("Flux.batch" in f.message for f in f022), f"Expected F022 for Flux.batch yield: {f022}")
        self.assertTrue(any("Flux.watch" in f.message for f in f022), f"Expected F022 for Flux.watch yield: {f022}")


if __name__ == "__main__":
    unittest.main()
