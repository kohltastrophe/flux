#!/usr/bin/env python3
"""Offline integrity, portability, API/type/schema coverage, --!strict luau-lsp, and sert.env runtime suite for flux 0.6.0."""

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
            if any(part in {".git", "__pycache__"} for part in path.parts):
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
        "Set FLUX_REPO to a Flux 0.6.0 checkout to verify 100% API/type coverage",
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
        color_members = [
            "lighten",
            "saturate",
            "rotateHue",
            "grayscale",
            "mix",
            "luminance",
            "contrast",
            "readable",
            "Oklab",
            "sRGB",
        ]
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
        "Set FLUX_REPO to a Flux 0.6.0 checkout to verify config schemas",
    )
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

        for pkg_name, init_path, table_var, min_exports in (
            ("FluxPrimitives", FLUX_REPO / "packages" / "primitives" / "src" / "init.luau", "FluxPrimitives", 35),
            ("FluxInspect", FLUX_REPO / "packages" / "inspect" / "src" / "init.luau", "FluxInspect", 5),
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
			__TAG = { Checked = source },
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
	modalSignal(true)
	Flux.flush()
	local okPortal = overlayGui:FindFirstChild("ModalBox") ~= nil
	unmount()
	Flux.flush()
	assert(okMount and okPortal and overlayGui:FindFirstChild("ModalBox") == nil and targetGui.Parent == nil)

	local _, ok = Flux.scope(function(scope: Flux.Scope)
		local compatCheck: Flux.Datatypes = Flux.Compat
		assert(compatCheck.typeof(1) == "number")
		local hereFn: Flux.Here = Flux.here()
		local hereRan = 0
		hereFn(function()
			hereRan += 1
		end)
		assert(hereRan == 1)

		local slot: Flux.ClockSlot = Flux.Clock.slot()
		local slotRan = 0
		slot.defer(function()
			slotRan += 1
		end)
		slot.defer(function()
			slotRan += 10
		end)
		Flux.Clock.drain()
		assert(slotRan == 10 and not slot.active())
		slot.delay(0.5, function()
			slotRan += 100
		end)
		assert(slot.active())
		slot:Destroy()
		assert(not slot.active())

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
		count(2)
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
		count(5)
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
		assert(synced() == 15 and Flux.Sync.ready() == true and Flux.Sync.get("RoundScore") == synced)
		Flux.Sync.flush()

		local nullable = Flux.signal("hello" :: string?)
		assert(nullable(nil) == "hello")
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
		userId(42)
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
			__REF = btnRef,
		})
		assert(btnRef() == toggleBtn)
		assert(toggleBtn:HasTag("Checked") == false)
		checked(true)
		Flux.flush()
		assert(toggleBtn:HasTag("Checked") == true)

		local activatedCount = Flux.fromSignal(toggleBtn.Activated, 0)
		local mergedProps = Flux.merge({ BackgroundTransparency = 0.5, LayoutOrder = 2 }, { LayoutOrder = 0 })
		local card = Flux.new "Frame" {
			__ATTR = { Role = "Card" },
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
				__EVENT = {
					Text = function(nextText: string)
						textLog = nextText
					end,
				},
			},
		})
		local titleLabel = card:FindFirstChild("Title") :: TextLabel
		titleLabel.Text = "FinalTitle"
		local titleProp = Flux.property(titleLabel, "Text")
		local roleAttr = Flux.property(card, "$Role")
		assert(titleProp() == "FinalTitle" and textLog == "FinalTitle" and roleAttr() == "Card")

		-- 3. Control Flow & Lists (forKey + fallback, forValue, forIndex, selector, show, switch, presence)
		local selectedId = Flux.signal("a" :: string?)
		local isSelected = Flux.selector(selectedId)
		assert(isSelected("a") == true and isSelected("b") == false)

		local keyedRows = Flux.signal({ { id = "x", price = 1, qty = 1 } } :: { ItemRecord })
		local keyedView: Flux.Node<{ TextLabel }> = Flux.forKey(keyedRows, function(r: ItemRecord)
			return r.id
		end, function(index, item: Flux.Node<ItemRecord>)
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
		keyedRows({})
		assert(#keyedView() == 1 and keyedView()[1].Name == "EmptyState")

		local rows: Flux.Node<{ TextButton }> = Flux.forValue(store.items, function(index, item)
			return Flux.new "TextButton" {
				LayoutOrder = index,
				Text = item.id,
				__TAG = { Flux.pick(function() return isSelected(item.id) end, "Selected") },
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
				__TAG = { Flux.pick(exiting, "Exiting") },
			}
		end)
		local taggedItems = Flux.collection(".TaggedItem")
		assert(type(taggedItems()) == "table")
		Flux.flush()
		assert(showView() ~= nil and switchView() ~= nil and drawer() ~= nil)

		-- 4. Motion (Spring + Tween + TweenConfig + :snap), Color, Layout (incl. scale & flex), Interact, Responsive
		Flux.Clock.manual(true)
		local sp = Flux.spring(0, 4, 1)
		sp(100)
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
		customVp(Vector2.new(1280, 720))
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
                timeout=15,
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

		const roving = FluxPrimitives.RovingFocus.new(host, {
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
                timeout=15,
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
Flux.createEffect(function() local _ = fastMemo() end)
local getCount = Flux.getter(count)
local setCount = Flux.setter(count)
setCount(getCount())
local nullable = Flux.signal("ok" :: string?)
assert(nullable(nil) == "ok")
nullable:set(nil)
local store = Flux.store({ items = { { id = 1, name = "A" } } })
Flux.Store.insert(store.items, { id = 2, name = "B" })
local coins = Flux.Sync("Coins", 0)
coins:set(5)
Flux.setter(coins)(6)
local rows = Flux.forKey(store.items, function(r) return r.id end, function(idx, item)
\treturn Flux.new "TextLabel" {
\t\tName = `Task_{item().id}`,
\t\tTitle = `Hello {user.name}`,
\t\tLayoutOrder = idx,
\t\t__ATTR = { Role = "Row", _PrivAttr = true },
\t\t__TAG = { Active = function() return count() > 0 end },
\t\t_Text = function() end,
\t\t__EVENT = { Text = function() end },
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
const count = Flux.signal(0)
count:set(nil)
const store = Flux.store({ items = { "a" } })
Flux.Store.insert(store.items, "b")
const coins = Flux.Sync("Coins", 0)
coins:set(5)
Flux.setter(coins)(6)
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

            # --list-rules --json lists all diagnostic rules F001..F025
            rules_proc = subprocess.run(
                [sys.executable, str(REPO_ROOT / "scripts" / "audit_flux.py"), "--list-rules", "--json"],
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertEqual(rules_proc.returncode, 0)
            rules_payload = json.loads(rules_proc.stdout)
            rule_codes = [r["code"] for r in rules_payload]
            self.assertEqual(rule_codes, [f"F{n:03d}" for n in range(1, 26)])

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
		slot:cancel()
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
slot:delay(0.1, function() end)
slot:cancel()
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
slot.delay(0.1, function() end)
slot.defer(function() end)
slot.cancel()
const _act = slot.active()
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
            "Clean companion/Flux 0.6.0 usage must not emit F002 or F011-F017",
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
const getCount = Flux.getter(count)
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
		__TAG = { Flux.pick(function() return count() > 0 end, "Active") },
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
		__TAG = { Selected = function() return selectedId() == row:peek().id end },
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
		__TAG = {
			Active = function() return count() > 0 end,
			Flux.pick(nullableUser, "HasUser"),
			Flux.pick(function() return count() > 0 end, "Pos", "Zero"),
		},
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
		__TAG = { Selected = function() return isSelected(id) end },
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
		__TAG = { Flux.pick(function() return num() > 0 end, "Active") },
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
		__TAG = { Flux.pick(function() return (not disabled()) and user() end, "Ready") },
	}
end)

return list
"""
        self.assertEqual(
            audit_flux.audit_source("edge_clean.luau", edge_clean),
            [],
            "Non-Sync :validate, literal comparisons/event handlers in forKey, and truthy non-bool Flux.pick must stay clean",
        )


if __name__ == "__main__":
    unittest.main()
