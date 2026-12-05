#!/usr/bin/env python3
"""Check FluxPrimitives' layer order: a module only requires modules in its own tier or a lower one.

Tiers, lowest first:

    Base (Flux, Testing)
    < Pure (Fuzzy, LookupCache, ValueList, DateMath, Variants, Format/)
    < Core (Handles, Visible, Controllable, Draft, FrameBudget, Ticker, FocusScope, CoreGui, TextMeasure,
            Geometry, Input, PluginHost, UserLookup, Interact, LayoutReady, Pointer)
    < Host (LayerHost)
    < Input (Drag, Swipe, Pressable, Secondary, Adjust, FocusWithin, RovingFocus, Hotkeys, TouchControls,
             Popper, Virtualizer)
    < Coordinators (DismissableLayer, Overlay, WindowManager)
    < Barrel (init.luau)

It also flags private cross-module access: `X._name` where `X` is a module another file required. Any violation fails.

Usage: layer_audit.py
"""

import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
SRC = ROOT / "src"

TIERS = [
    ("Barrel", ["init.luau"]),
    ("Base", ["Flux.luau", "Testing.luau"]),
    ("Pure", ["Fuzzy.luau", "LookupCache.luau", "ValueList.luau", "DateMath.luau", "Variants.luau", "Format/"]),
    (
        "Core",
        [
            "Handles.luau",
            "Visible.luau",
            "Controllable.luau",
            "Draft.luau",
            "FrameBudget.luau",
            "Ticker.luau",
            "FocusScope.luau",
            "CoreGui.luau",
            "TextMeasure.luau",
            "Geometry.luau",
            "Input.luau",
            "PluginHost.luau",
            "UserLookup.luau",
            "InteractHit.luau",
            "Interact.luau",
            "LayoutReady.luau",
            "Pointer.luau",
        ],
    ),
    ("Host", ["LayerHost.luau"]),
    (
        "Input",
        [
            "Drag.luau",
            "Swipe.luau",
            "Pressable.luau",
            "Secondary.luau",
            "Adjust.luau",
            "FocusWithin.luau",
            "RovingFocus.luau",
            "Hotkeys.luau",
            "TouchControls.luau",
            "Popper.luau",
            "Virtualizer.luau",
        ],
    ),
    ("Coordinators", ["DismissableLayer.luau", "Overlay.luau", "WindowManager.luau"]),
]

RANK = {name: index for index, (name, _) in enumerate(TIERS[1:])}
RANK["Barrel"] = len(TIERS)

REQUIRE = re.compile(r'require\(\s*"([^"]+)"\s*\)')
BOUND = re.compile(r'^\s*(?:local|const)\s+([A-Za-z_]\w*)\s*(?::[^=]*)?=\s*require\(\s*"([^"]+)"\s*\)', re.M)
PRIVATE = re.compile(r"(?<![\w.])\(?\s*([A-Za-z_]\w*)((?:\.[A-Za-z]\w*)*)\s*(?:::\s*any\s*\))?\._([A-Za-z]\w*)")


def tier_of(rel: str) -> str:
    for name, prefixes in TIERS:
        for prefix in prefixes:
            if rel == prefix or (prefix.endswith("/") and rel.startswith(prefix)):
                return name
    raise SystemExit(f"layer_audit: {rel} has no tier; add it to TIERS")


def resolve(source: pathlib.Path, spec: str) -> pathlib.Path | None:
    """The file a Luau string require names, or None when it leaves src (an alias like @flux)."""
    is_init = source.name == "init.luau"
    if spec.startswith("@self/"):
        if not is_init:
            return None
        base, rest = source.parent, spec[len("@self/") :]
    elif spec.startswith("./") or spec.startswith("../"):
        base, rest = (source.parent.parent if is_init else source.parent), spec
    else:
        return None
    target = (base / rest).resolve()
    for candidate in (target.with_name(target.name + ".luau"), target / "init.luau"):
        if candidate.is_file():
            return candidate
    raise SystemExit(f"layer_audit: {source.relative_to(SRC)} requires {spec!r}, which doesn't resolve")


def strip_comments(text: str) -> str:
    """The source with comments blanked (newlines kept, so line numbers hold)."""
    text = re.sub(r"--\[(=*)\[.*?\]\1\]", lambda m: re.sub(r"[^\n]", " ", m.group(0)), text, flags=re.S)
    return re.sub(r"--[^\n]*", "", text)


def violations() -> list[str]:
    """Every upward edge and private cross-module access, one line each."""
    found = []
    for path in sorted(SRC.rglob("*.luau")):
        rel = path.relative_to(SRC).as_posix()
        own = tier_of(rel)
        text = strip_comments(path.read_text())
        line_of = lambda offset: text.count("\n", 0, offset) + 1  # noqa: E731
        for match in REQUIRE.finditer(text):
            target = resolve(path, match.group(1))
            if target is None or not target.is_relative_to(SRC):
                continue
            to = target.relative_to(SRC).as_posix()
            other = tier_of(to)
            if RANK[other] > RANK[own]:
                found.append(f"{rel}:{line_of(match.start())} requires {to} ({own} < {other})")
        required = {name: spec for name, spec in BOUND.findall(text)}
        for match in PRIVATE.finditer(text):
            name, path_rest, member = match.groups()
            if name not in required:
                continue
            found.append(f"{rel}:{line_of(match.start())} reads private {name}{path_rest}._{member}")
    return found


def main() -> int:
    found = violations()
    for line in found:
        print(f"error: {line}", file=sys.stderr)
    print(f"layer_audit: {len(found)} violations")
    return 1 if found else 0


if __name__ == "__main__":
    sys.exit(main())
