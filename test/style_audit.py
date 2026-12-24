#!/usr/bin/env python3
"""Check Luau source trees against Flux monorepo style rules (`prefer-const` is enforced via `[lint.rules]`).

Profiles:
- core (default): enforces module/export `--[[ ... ]]` docblocks, `flux.kohl.gg` URL/anchor validity, `src/init.luau`
  barrel purity, and room for more locals before a module reaches Luau's limit of 200.
- primitives: enforces core doc checks plus FluxPrimitives rules (Compat datatype imports, UIStroke ApplyStrokeMode,
  ClipsDescendants/ScrollingFrame reasons, no CanvasGroup, Flux.own schemas, layout helpers, no mixed rest keys,
  no removed legacy Flux syntax).
- inspect: enforces core doc checks plus no removed legacy Flux syntax and bare Roblox datatype global checks
  (`Flux.Compat` or `resolveGlobal`).
"""

from __future__ import annotations

import argparse
from dataclasses import dataclass
import pathlib
import re
import subprocess
import sys
import tempfile

REPO_ROOT = pathlib.Path(__file__).resolve().parent.parent
SPARE_LOCALS = 8
DOC_SOURCE_PREFIXES = ("src/", "packages/primitives/src/", "packages/inspect/src/")
DOC_URL_RE = re.compile(r"https://flux\.kohl\.gg(/[^\s\)\"\>]+)")
TRIPLE_DASH_DIRECTIVE = re.compile(r"^---\s*@(ignore|private|within|class|param|return|deprecated|tag)\b")
TRIPLE_DASH_LINE = re.compile(r"^---(?:\s|$)")
EXPORT_TYPE_DECL = re.compile(r"^export\s+type\s+(?:function\s+)?([A-Za-z_]\w*)")
TABLE_FN_DECL = re.compile(r"^function\s+([A-Za-z_]\w*)[.:]([A-Za-z_]\w*)")
LOCAL_FN_DECL = re.compile(r"^(?:local|const)\s+function\s+([A-Za-z_]\w*)")
RETURN_FREEZE_OPEN = re.compile(r"^return\s+table\.freeze\(\s*\{")
EXPORT_KV_LOCAL_RE = re.compile(r"^\s*([A-Za-z_]\w*)\s*=\s*([A-Za-z_]\w*)(?:\s*(?:::|,|\}|$))")
INLINE_EXPORT_KV_RE = re.compile(r"\b([A-Za-z_]\w*)\s*=\s*([A-Za-z_]\w*)(?=\s*(?:::|,|\}))")
IGNORED_TABLE_DECL = re.compile(r"^(?:local|const)\s+([A-Za-z_]\w*)\b")
OPEN_DOC_LINK_RE = re.compile(r"\[Open Documentation\]\(https://flux\.kohl\.gg/[^\s\)]+\)")
FORBIDDEN_BARREL_IDENTS = frozenset({"RunService", "Heartbeat", "RenderStepped", "PreRender"})
TYPE_ONLY_MODULES = frozenset(
    {
        "src/Type/init.luau",
        "src/Type/Instances.luau",
        "packages/inspect/src/ExplorerTypes.luau",
    }
)
NATIVE_ATTR_RE = re.compile(r"(?<![A-Za-z0-9_])@native(?![A-Za-z0-9_])")
NATIVE_DIRECTIVE_RE = re.compile(r"^\s*--!native\b")
OPT2_DIRECTIVE_RE = re.compile(r"^\s*--!optimize\s+2\s*$")

STROKE = re.compile(r'new "UIStroke" \{')
CLIP = re.compile(r"ClipsDescendants = true")
SCROLLER = re.compile(r'new "ScrollingFrame" \{')
CANVAS = re.compile(r"\b(?:[A-Za-z_]\w*\.)?new\s*(?:\(\s*)?(['\"])CanvasGroup\1")
LAYOUT_HELPERS = {
    "UIScale": "Flux.scale",
    "UIFlexItem": "Flux.flex",
    "UISizeConstraint": "Flux.sizeConstraint",
    "UIAspectRatioConstraint": "Flux.aspectRatio",
    "UIGridLayout": "Flux.grid",
}
RAW_LAYOUT = re.compile(
    r"(?<![\w.])(?!Instance\.)(?:[A-Za-z_]\w*\.)?new\s*(?:\(\s*)?(['\"])(" + "|".join(LAYOUT_HELPERS) + r")\1"
)
RAW_OWN_SCHEMA = re.compile(r"\b(?:local|const)\s+(?:[A-Z0-9_]+_OWN|OWN|COMMON|ASKED)\b(?:\s*:[^=\n]+)?\s*=\s*\{")
BOOL_DEFAULT_TRAP = re.compile(r"\bown\.[A-Za-z_]\w*\s+or\s+true\b")
LEGACY_DIRECTIVE = re.compile(
    r"(?<![A-Za-z0-9_])(__(?:ATTR|TAG|EVENT|REF|CLEAN)|_(?:ATTR|TAG|EVENT|REF|CLEAN)|(?:__(?:attr|tag)|_(?:attr|tag))_[A-Za-z_]\w*)\b"
)
REMOVED_CONTROL_CLEANUP = re.compile(r"\bControl\.cleanup\b")
FLUX_NEW_OPEN = re.compile(r"\bFlux\.new\s*(?:\(\s*['\"][A-Za-z0-9_]+['\"]\s*\)\s*\(\s*|\s+['\"][A-Za-z0-9_]+['\"]\s*)\{")
REST_ELEM = re.compile(r"^\s*(?:rest|[a-z]\w*Rest)\s*,?\s*$")
TOP_KEY = re.compile(r"^\s*[A-Za-z_]\w*\s*=\s*(?!=)")

PRIMITIVES_DATATYPES = ("Color3", "UDim", "UDim2", "Vector2", "Vector3", "Font", "Enum", "Content")
PRIMITIVES_DATATYPE_USE = re.compile(r"(?<![\w.:])(" + "|".join(PRIMITIVES_DATATYPES) + r")\s*[.(]")
PRIMITIVES_ENGINE = re.compile(
    r'Instance\.new|\bnew "|\bnew\(|\bgame[:.]|\bworkspace\b|GetService|\bscript\b|\bFlux\.edit\b'
)

INSPECT_DATATYPES = (
    "BrickColor", "Color3", "Vector2", "Vector3", "CFrame", "UDim", "UDim2", "Rect", "Ray",
    "NumberRange", "NumberSequence", "NumberSequenceKeypoint", "ColorSequence", "ColorSequenceKeypoint",
    "Font", "Faces", "Axes", "PhysicalProperties", "Region3", "Region3int16", "Vector2int16",
    "Vector3int16", "DateTime", "SecurityCapabilities", "Content", "Path2DControlPoint",
)
INSPECT_DATATYPE_USE = re.compile(r"(?<![\w.:])(" + "|".join(INSPECT_DATATYPES) + r")\s*[.(]")
INSPECT_ENGINE = re.compile(r'Instance\.new|\bgame[:.]|GetService|\bscript\b')

_MULTI_OPS = (
    "//=", "..=", "+=", "-=", "*=", "/=", "%=", "^=",
    "...", "::", "==", "~=", "<=", ">=", "->", "//", "..",
)


@dataclass(frozen=True)
class _Tok:
    kind: str
    val: str
    line: int
    col: int



def _match_long_bracket(src: str, pos: int) -> int | None:
    if pos >= len(src) or src[pos] != "[":
        return None
    j = pos + 1
    while j < len(src) and src[j] == "=":
        j += 1
    if j >= len(src) or src[j] != "[":
        return None
    close_tok = "]" + ("=" * (j - pos - 1)) + "]"
    end_idx = src.find(close_tok, j + 1)
    return len(src) if end_idx == -1 else end_idx + len(close_tok)


def _tokenize_luau(src: str) -> list[_Tok]:
    tokens: list[_Tok] = []
    n = len(src)
    i = 0
    line = 1
    line_start = 0

    def advance_text(start: int, end: int) -> None:
        nonlocal line, line_start
        for idx in range(start, end):
            if src[idx] == "\n":
                line += 1
                line_start = idx + 1

    def lex_range(stop_at_brace: bool = False) -> None:
        nonlocal i, line, line_start
        brace_depth = 0
        while i < n:
            ch = src[i]
            if ch in " \t\r":
                i += 1
                continue
            if ch == "\n":
                line += 1
                i += 1
                line_start = i
                continue
            if stop_at_brace:
                if ch == "{":
                    brace_depth += 1
                elif ch == "}":
                    if brace_depth == 0:
                        i += 1
                        return
                    brace_depth -= 1

            if ch == "-" and i + 1 < n and src[i + 1] == "-":
                if i + 2 < n and src[i + 2] == "[":
                    end_pos = _match_long_bracket(src, i + 2)
                    if end_pos is not None:
                        advance_text(i, end_pos)
                        i = end_pos
                        continue
                nl = src.find("\n", i + 2)
                end_pos = n if nl == -1 else nl
                i = end_pos
                continue

            if ch == "[":
                end_pos = _match_long_bracket(src, i)
                if end_pos is not None:
                    tokens.append(_Tok("STR", '"', line, i - line_start + 1))
                    advance_text(i, end_pos)
                    i = end_pos
                    continue

            if ch in ('"', "'"):
                col = i - line_start + 1
                j = i + 1
                while j < n:
                    c = src[j]
                    if c == "\\":
                        j += 2
                        continue
                    if c == ch or c == "\n":
                        if c == ch:
                            j += 1
                        break
                    j += 1
                tokens.append(_Tok("STR", ch, line, col))
                advance_text(i, j)
                i = j
                continue

            if ch == "`":
                col = i - line_start + 1
                tokens.append(_Tok("STR", "`", line, col))
                i += 1
                while i < n:
                    c = src[i]
                    if c == "\\":
                        advance_text(i, min(i + 2, n))
                        i = min(i + 2, n)
                        continue
                    if c == "{":
                        l_open, c_open = line, i - line_start + 1
                        i += 1
                        tokens.append(_Tok("OP", "(", l_open, c_open))
                        lex_range(stop_at_brace=True)
                        tokens.append(_Tok("OP", ")", line, max(1, i - line_start)))
                        continue
                    if c == "`":
                        i += 1
                        break
                    if c == "\n":
                        line += 1
                        i += 1
                        line_start = i
                        break
                    i += 1
                continue

            col = i - line_start + 1

            if ch.isdigit() or (ch == "." and i + 1 < n and src[i + 1].isdigit()):
                j = i + 1
                while j < n and (src[j].isalnum() or src[j] in "._"):
                    if src[j] in "eEpP" and j + 1 < n and src[j + 1] in "+-":
                        j += 2
                        continue
                    j += 1
                tokens.append(_Tok("NUM", src[i:j], line, col))
                i = j
                continue

            if ch.isalpha() or ch == "_":
                j = i + 1
                while j < n and (src[j].isalnum() or src[j] == "_"):
                    j += 1
                tokens.append(_Tok("IDENT", src[i:j], line, col))
                i = j
                continue

            matched = None
            for op in _MULTI_OPS:
                if src.startswith(op, i):
                    matched = op
                    break
            if matched is not None:
                tokens.append(_Tok("OP", matched, line, col))
                i += len(matched)
                continue

            tokens.append(_Tok("OP", ch, line, col))
            i += 1

    lex_range(stop_at_brace=False)
    return tokens


def code_of(lines: list[str]) -> list[str]:
    """Each line's code: line and `--[=*[...]=*]` block comments stripped while preserving strings and line numbers."""
    if not lines:
        return []
    src = "\n".join(lines)
    n = len(src)
    out: list[str] = []
    i = 0

    def scan_range(stop_at_brace: bool = False) -> None:
        nonlocal i
        brace_depth = 0
        while i < n:
            ch = src[i]
            if stop_at_brace:
                if ch == "{":
                    brace_depth += 1
                elif ch == "}":
                    if brace_depth == 0:
                        out.append(ch)
                        i += 1
                        return
                    brace_depth -= 1

            if ch == "-" and i + 1 < n and src[i + 1] == "-":
                end_pos = _match_long_bracket(src, i + 2)
                if end_pos is not None:
                    nl_count = src.count("\n", i, end_pos)
                    if nl_count:
                        out.append("\n" * nl_count)
                    elif i > 0 and src[i - 1] != "\n":
                        out.append(" ")
                    i = end_pos
                    continue
                nl = src.find("\n", i + 2)
                if nl == -1:
                    i = n
                    return
                out.append("\n")
                i = nl + 1
                continue

            if ch == "[":
                end_pos = _match_long_bracket(src, i)
                if end_pos is not None:
                    out.append(src[i:end_pos])
                    i = end_pos
                    continue

            if ch in ('"', "'"):
                start = i
                i += 1
                while i < n:
                    c = src[i]
                    if c == "\\":
                        i = min(i + 2, n)
                        continue
                    if c == ch:
                        i += 1
                        break
                    if c == "\n":
                        break
                    i += 1
                out.append(src[start:i])
                continue

            if ch == "`":
                out.append(ch)
                i += 1
                while i < n:
                    c = src[i]
                    if c == "\\":
                        end_esc = min(i + 2, n)
                        out.append(src[i:end_esc])
                        i = end_esc
                        continue
                    if c == "{":
                        out.append(c)
                        i += 1
                        scan_range(stop_at_brace=True)
                        continue
                    out.append(c)
                    i += 1
                    if c == "`" or c == "\n":
                        break
                continue

            out.append(ch)
            i += 1

    scan_range()
    return "".join(out).split("\n")


def reason(lines: list[str], index: int, tag: str) -> bool:
    for back in range(0, 4):
        if index - back < 0:
            break
        if f"-- {tag}:" in lines[index - back]:
            return True
    return False


def block(lines: list[str], index: int) -> str:
    """The instance table opening on `index`, up to its closing brace (or 40 lines)."""
    depth = 0
    out = []
    for line in lines[index : index + 40]:
        out.append(line)
        depth += line.count("{") - line.count("}")
        if depth <= 0:
            break
    return "\n".join(out)


def primitives_compat_findings(path: pathlib.Path, lines: list[str], code: list[str]) -> list[str]:
    """Engine datatypes a headless module reads as globals instead of from Flux.Compat."""
    text = "\n".join(code)
    if PRIMITIVES_ENGINE.search(text):
        return []
    bound = {
        name
        for name in PRIMITIVES_DATATYPES
        if re.search(rf"(?:local|const)\s+{name}\b[^=\n]*= (?:Flux\.)?Compat\.{name}\b", text)
    }
    seen: set[str] = set()
    found: list[str] = []
    for index, line in enumerate(code):
        bare = re.sub(r'"[^"]*"|\'[^\']*\'|`[^`]*`', "", line)
        if re.match(r"\s*(export )?type\b", bare):
            continue
        for match in PRIMITIVES_DATATYPE_USE.finditer(bare):
            name = match.group(1)
            if name not in bound and name not in seen:
                seen.add(name)
                found.append(f"{path}:{index + 1}: {name} read as a global in a headless module; take it from Flux.Compat")
    return found


def canvas_findings(path: pathlib.Path, code: list[str]) -> list[str]:
    """Literal constructors, including multiline calls and either Luau quote style."""
    source = "\n".join(code)
    return [
        f"{path}:{source.count(chr(10), 0, match.start()) + 1}: a CanvasGroup constructor; use ordinary frames"
        for match in CANVAS.finditer(source)
    ]


def rest_findings(path: pathlib.Path, code: list[str]) -> list[str]:
    """Top-level string keys placed beside a bare `rest` table in `Flux.new` (blocks caller overrides)."""
    source = "\n".join(code)
    found: list[str] = []
    for match in FLUX_NEW_OPEN.finditer(source):
        start_line = source.count("\n", 0, match.end() - 1)
        depth = 1
        pos = match.end()
        end = len(source)
        in_str: str | None = None
        while pos < end and depth > 0:
            ch = source[pos]
            if in_str:
                if ch == "\\":
                    pos += 2
                    continue
                if ch == in_str:
                    in_str = None
            elif ch in ('"', "'", "`"):
                in_str = ch
            elif ch == "{":
                depth += 1
            elif ch == "}":
                depth -= 1
            pos += 1
        body = source[match.end() : pos - 1]
        rel_depth = 0
        has_rest = False
        has_key = False
        rest_line = start_line + 1
        for offset, raw_line in enumerate(body.splitlines(), start=1):
            stripped = re.sub(r'"[^"]*"|\'[^\']*\'|`[^`]*`', '""', raw_line)
            if rel_depth == 0:
                if REST_ELEM.match(stripped):
                    has_rest = True
                    rest_line = start_line + offset
                elif TOP_KEY.match(stripped):
                    has_key = True
            rel_depth += stripped.count("{") - stripped.count("}")
        if has_rest and has_key:
            found.append(
                f'{path}:{rest_line}: bare rest mixed with top-level keys in Flux.new; wrap defaults in {{ {{ ... }} :: Flux.Props<"Class">, rest }}'
            )
    return found


def primitives_findings(path: pathlib.Path, lines: list[str], code_lines: list[str]) -> list[str]:
    found: list[str] = []
    found.extend(primitives_compat_findings(path, lines, code_lines))
    found.extend(canvas_findings(path, code_lines))
    found.extend(rest_findings(path, code_lines))
    for index, code in enumerate(code_lines):
        where = f"{path}:{index + 1}"
        if STROKE.search(code) and "ApplyStrokeMode" not in block(lines, index):
            found.append(f"{where}: a UIStroke without ApplyStrokeMode (contextual draws nothing on a tile)")
        if CLIP.search(code) and not reason(lines, index, "clip"):
            found.append(f"{where}: ClipsDescendants without a `-- clip:` reason (it crops rings and strokes)")
        if SCROLLER.search(code) and not reason(lines, index, "scroll"):
            found.append(f"{where}: a raw ScrollingFrame without a `-- scroll:` reason")
        bare = re.sub(r'"[^"]*"|\'[^\']*\'|`[^`]*`', '""', code)
        if RAW_OWN_SCHEMA.search(bare):
            found.append(f"{where}: raw prop schema table; wrap in Flux.own({{ ... }})")
        for match in RAW_LAYOUT.finditer(code):
            cls_name = match.group(2)
            found.append(f'{where}: raw new "{cls_name}" constructor; use {LAYOUT_HELPERS[cls_name]}')
        if BOOL_DEFAULT_TRAP.search(bare):
            found.append(f'{where}: boolean default trap ("or true" overrides false); use Flux.prop(true) or Flux.fallback')
        for match in LEGACY_DIRECTIVE.finditer(bare):
            found.append(
                f"{where}: removed legacy Flux directive {match.group(1)}; use Flux.attr/tag/changed/ref/clean"
            )
        if REMOVED_CONTROL_CLEANUP.search(bare):
            found.append(f"{where}: removed Control.cleanup; use Flux.scope with Flux.cleanup or Flux.clean")
    return found


def inspect_findings(path: pathlib.Path, code_lines: list[str]) -> list[str]:
    found: list[str] = []
    for index, code in enumerate(code_lines):
        bare = re.sub(r'"[^"]*"|\'[^\']*\'|`[^`]*`', '""', code)
        for match in LEGACY_DIRECTIVE.finditer(bare):
            found.append(
                f"{path}:{index + 1}: removed legacy Flux directive {match.group(1)}; use Flux.attr/tag/changed/ref/clean"
            )
    text = "\n".join(code_lines)
    if INSPECT_ENGINE.search(text):
        return found
    bound = {
        name
        for name in INSPECT_DATATYPES
        if re.search(rf"(?:local|const)\s+{name}\b[^=\n]*=\s*(?:(?:Flux\.)?Compat\.{name}\b|resolveGlobal\()", text)
    }
    seen: set[str] = set()
    for index, code in enumerate(code_lines):
        bare = re.sub(r'"[^"]*"|\'[^\']*\'|`[^`]*`', "", code)
        if re.match(r"\s*(export\s+)?type\b", bare):
            continue
        for match in INSPECT_DATATYPE_USE.finditer(bare):
            name = match.group(1)
            if name not in bound and name not in seen:
                seen.add(name)
                found.append(f"{path}:{index + 1}: bare datatype global `{name}`; bind via Flux.Compat or resolveGlobal")
    return found


def _load_doc_excludes() -> set[str]:
    toml_path = REPO_ROOT / "luaudocs.toml"
    if not toml_path.is_file():
        return set()
    try:
        import tomllib

        data = tomllib.loads(toml_path.read_text())
        return set(data.get("source", {}).get("exclude", ()))
    except Exception:
        return set()


def _slugify_heading(text: str) -> str:
    s = re.sub(r"\[([^\]]+)\]\([^)]*\)", r"\1", text)
    s = re.sub(r"`([^`]*)`", r"\1", s)
    s = re.sub(r"<[^>]+>", "", s)
    s = re.sub(r"\{[^{}]*\}", "", s)
    s = s.lower()
    slug = re.sub(r"[^a-z0-9]+", "-", s).strip("-")
    if slug and slug[0].isdigit():
        slug = "_" + slug
    return slug


def _extract_md_anchors(md_path: pathlib.Path) -> set[str]:
    anchors: set[str] = set()
    counts: dict[str, int] = {}
    in_fence = False
    for line in md_path.read_text(encoding="utf-8", errors="replace").splitlines():
        stripped = line.strip()
        if stripped.startswith("```") or stripped.startswith("~~~"):
            in_fence = not in_fence
            continue
        if in_fence:
            continue
        m = re.match(r"^#{1,6}\s+(.+?)\s*#*\s*$", line)
        if not m:
            continue
        raw = m.group(1)
        custom = re.search(r"\s*\{#([A-Za-z0-9_-]+)\}\s*$", raw)
        slug = custom.group(1) if custom else _slugify_heading(raw)
        if not slug:
            continue
        seen = counts.get(slug, 0)
        counts[slug] = seen + 1
        anchors.add(slug if seen == 0 else f"{slug}-{seen}")
    return anchors


_LLMS_CODE_ENTRY_RE = re.compile(r"^- \[`([^`]+)`\]\([^)]+\)")
_LLMS_TYPE_RE = re.compile(r"^type\s+(?:function\s+)?([A-Za-z_][A-Za-z0-9_]*)")
_LLMS_PATH_RE = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*(?:\.[A-Za-z_][A-Za-z0-9_]*)*$")
_LLMS_MEMBER_RE = re.compile(
    r"^([A-Za-z_][A-Za-z0-9_]*(?:\.[A-Za-z_][A-Za-z0-9_]*)*)([.:])([A-Za-z_][A-Za-z0-9_]*)(.*)$"
)


def _mint_heading_anchors(headings: list[str]) -> set[str]:
    anchors: set[str] = set()
    counts: dict[str, int] = {}
    for heading in headings:
        slug = _slugify_heading(heading)
        if not slug:
            continue
        seen = counts.get(slug, 0)
        counts[slug] = seen + 1
        anchors.add(slug if seen == 0 else f"{slug}-{seen}")
    return anchors


def _extract_llms_section_anchors(mod: str, entries: list[str]) -> set[str]:
    member_owners: set[str] = set()
    for sig in entries:
        if _LLMS_TYPE_RE.match(sig):
            continue
        m_mem = _LLMS_MEMBER_RE.match(sig)
        if m_mem:
            member_owners.add(m_mem.group(1))

    headings: list[str] = [mod]
    seen_sections: set[str] = set()
    in_nested = False
    for sig in entries:
        m_type = _LLMS_TYPE_RE.match(sig)
        if m_type:
            if "Types" not in seen_sections:
                headings.append("Types")
                seen_sections.add("Types")
            headings.append(m_type.group(1))
            continue
        if _LLMS_PATH_RE.match(sig) and ("." not in sig or sig in member_owners):
            headings.append(sig.rsplit(".", 1)[-1])
            in_nested = True
            continue
        m_mem = _LLMS_MEMBER_RE.match(sig)
        if not m_mem:
            continue
        sep, name, rest = m_mem.group(2), m_mem.group(3), m_mem.group(4)
        if not in_nested:
            is_fn = rest.startswith("(") or rest.startswith("<")
            if name.startswith("__"):
                section = "Metamethods"
            elif sep == ":":
                section = "Methods"
            elif is_fn:
                section = "Functions"
            else:
                section = "Properties"
            if section not in seen_sections:
                headings.append(section)
                seen_sections.add(section)
        headings.append(name)
    return _mint_heading_anchors(headings)


def _extract_llms_api_anchors(llms_path: pathlib.Path) -> dict[str, set[str]]:
    if not llms_path.is_file():
        return {}
    routes: dict[str, set[str]] = {}
    cur_mod: str | None = None
    entries: list[str] = []
    for line in llms_path.read_text(encoding="utf-8", errors="replace").splitlines():
        if line.startswith("## "):
            if cur_mod is not None:
                routes[f"/api/{cur_mod}"] = _extract_llms_section_anchors(cur_mod, entries)
            title = line[3:].strip()
            cur_mod = None if title == "Guides" else title.rsplit(".", 1)[-1]
            entries = []
        elif cur_mod is not None:
            m = _LLMS_CODE_ENTRY_RE.match(line)
            if m:
                entries.append(m.group(1).strip())
    if cur_mod is not None:
        routes[f"/api/{cur_mod}"] = _extract_llms_section_anchors(cur_mod, entries)
    return routes


def _extract_luau_api_anchors(mod: str, luau_path: pathlib.Path) -> set[str]:
    """Fallback anchor extractor for modules not indexed in llms.txt."""
    lines = luau_path.read_text(encoding="utf-8", errors="replace").splitlines()
    types: list[str] = []
    funcs: list[str] = []
    methods: list[str] = []
    for i, line in enumerate(lines):
        if i > 0 and re.match(r"^\s*---\s*@(ignore|private)\b", lines[i - 1]):
            continue
        m_type = re.match(r"^\s*export\s+type\s+(?:function\s+)?([A-Za-z_][A-Za-z0-9_]*)\b", line)
        if m_type:
            types.append(m_type.group(1))
            continue
        m_fn = re.match(r"^\s*function\s+[A-Za-z_][A-Za-z0-9_]*([.:])([A-Za-z_][A-Za-z0-9_]*)\b", line)
        if m_fn:
            (methods if m_fn.group(1) == ":" else funcs).append(m_fn.group(2))
    headings: list[str] = [mod]
    if types:
        headings.extend(["Types", *types])
    if funcs:
        headings.extend(["Functions", *funcs])
    if methods:
        headings.extend(["Methods", *methods])
    return _mint_heading_anchors(headings)


def _build_link_index(excludes: set[str], use_dist: bool = False) -> dict[str, set[str] | None]:
    dist = REPO_ROOT / ".luaudocs" / ".vitepress" / "dist"
    if use_dist and dist.is_dir():
        routes: dict[str, set[str] | None] = {}
        for html_path in dist.rglob("*.html"):
            rel = "/" + html_path.relative_to(dist).as_posix()
            if rel.endswith("/index.html"):
                rel = rel[: -len("/index.html")] or "/"
            elif rel.endswith(".html"):
                rel = rel[: -len(".html")]
            routes[rel] = set(re.findall(r'\bid="([^"]+)"', html_path.read_text()))
        return routes

    routes = {"/": set(), "/api": set()}
    guide_root = REPO_ROOT / ".luaudocs" / "guide"
    if guide_root.is_dir():
        for md_path in guide_root.rglob("*.md"):
            rel_parts = md_path.relative_to(guide_root).parts
            if any(part.startswith("_") for part in rel_parts):
                continue
            rel = "/guide/" + md_path.relative_to(guide_root).as_posix()[: -len(".md")]
            if rel.endswith("/index"):
                rel = rel[: -len("/index")]
            routes[rel] = _extract_md_anchors(md_path)
    llms_anchors = _extract_llms_api_anchors(REPO_ROOT / "llms.txt")
    root_names = {
        "src": "Flux",
        "packages/primitives/src": "FluxPrimitives",
        "packages/inspect/src": "FluxInspect",
    }
    for prefix, root_name in root_names.items():
        base = REPO_ROOT / prefix
        if not base.is_dir():
            continue
        for luau_path in base.rglob("*.luau"):
            repo_rel = luau_path.relative_to(REPO_ROOT).as_posix()
            if repo_rel in excludes:
                continue
            rel_sub = luau_path.relative_to(base)
            if rel_sub.as_posix() == "init.luau":
                mod = root_name
            elif rel_sub.name == "init.luau":
                mod = rel_sub.parent.name
            else:
                mod = rel_sub.stem
            route = f"/api/{mod}"
            routes[route] = llms_anchors[route] if route in llms_anchors else _extract_luau_api_anchors(mod, luau_path)
    return routes


def _repo_rel(path: pathlib.Path) -> str:
    try:
        return path.resolve().relative_to(REPO_ROOT).as_posix()
    except ValueError:
        return path.as_posix()


def _has_doc_or_skip(lines: list[str], line_idx: int) -> tuple[bool, bool]:
    k = line_idx - 1
    has_skip_tag = False
    has_doc = False
    while k >= 0:
        s = lines[k].strip()
        if s.startswith("---"):
            if re.match(r"^---\s*@(ignore|private)\b", s):
                has_skip_tag = True
            k -= 1
        elif s.endswith("]]"):
            blk = [lines[k]]
            if not s.startswith("--[["):
                k -= 1
                while k >= 0:
                    blk.append(lines[k])
                    if lines[k].strip().startswith("--[["):
                        break
                    k -= 1
            if OPEN_DOC_LINK_RE.search("\n".join(reversed(blk))):
                has_doc = True
            break
        elif s.startswith("--"):
            k -= 1
        else:
            break
    return has_doc, has_skip_tag


def doc_findings(
    path: pathlib.Path,
    lines: list[str],
    repo_rel: str,
    excludes: set[str],
    link_routes: dict[str, set[str] | None],
) -> list[str]:
    if not repo_rel.startswith(DOC_SOURCE_PREFIXES) or repo_rel in excludes:
        return []
    hits: list[str] = []

    idx = 0
    while idx < len(lines) and (lines[idx].strip() == "" or lines[idx].lstrip().startswith("--!")):
        idx += 1
    if idx >= len(lines) or not lines[idx].lstrip().startswith("--[["):
        hits.append(f"{path}:{idx + 1 if idx < len(lines) else 1}: missing leading `--[[ ... ]]` module doc block")
    else:
        end = idx
        while end < len(lines) and "]]" not in lines[end]:
            end += 1
        header = "\n".join(lines[idx : end + 1])
        if not OPEN_DOC_LINK_RE.search(header):
            hits.append(f"{path}:{idx + 1}: module doc block missing `[Open Documentation](https://flux.kohl.gg/...)` link")

    code_lines = code_of(lines)
    ignored_tables: set[str] = set()
    local_fn_docs: dict[str, tuple[bool, bool]] = {}
    in_block = False
    freeze_depth = 0
    for i, line in enumerate(lines):
        stripped = line.strip()
        if in_block:
            if "]]" in line:
                in_block = False
        elif stripped.startswith("--[["):
            if "]]" not in stripped[4:]:
                in_block = True
        else:
            if TRIPLE_DASH_LINE.match(line) and not TRIPLE_DASH_DIRECTIVE.match(line) and stripped != "---":
                hits.append(f"{path}:{i + 1}: use `--[[ ... ]]` for public doc comments instead of `---`")

            if i > 0 and TRIPLE_DASH_DIRECTIVE.match(lines[i - 1]) and re.match(r"^---\s*@(ignore|private)\b", lines[i - 1]):
                m_tbl = IGNORED_TABLE_DECL.match(line)
                if m_tbl:
                    ignored_tables.add(m_tbl.group(1))

            m_local_fn = LOCAL_FN_DECL.match(line)
            if m_local_fn:
                local_fn_docs[m_local_fn.group(1)] = _has_doc_or_skip(lines, i)

            m_exp = EXPORT_TYPE_DECL.match(line)
            m_fn = TABLE_FN_DECL.match(line)
            if m_exp or (m_fn and m_fn.group(1) not in ignored_tables):
                has_doc, has_skip_tag = _has_doc_or_skip(lines, i)
                if not has_skip_tag and not has_doc:
                    target_name = m_exp.group(1) if m_exp else f"{m_fn.group(1)}.{m_fn.group(2)}"
                    hits.append(
                        f"{path}:{i + 1}: `{target_name}` missing `--[[ ... ]]` doc block with `[Open Documentation]`"
                    )

            code = code_lines[i]
            if freeze_depth == 0:
                m_open = RETURN_FREEZE_OPEN.match(code)
                if m_open:
                    tail = code[m_open.end() - 1 :]
                    delta = tail.count("{") - tail.count("}")
                    if delta == 0:
                        for m_kv in INLINE_EXPORT_KV_RE.finditer(tail):
                            key, val = m_kv.group(1), m_kv.group(2)
                            if key.startswith("_") or val not in local_fn_docs:
                                continue
                            fn_doc, fn_skip = local_fn_docs[val]
                            entry_doc, entry_skip = _has_doc_or_skip(lines, i)
                            if not (fn_skip or entry_skip or fn_doc or entry_doc):
                                hits.append(
                                    f"{path}:{i + 1}: exported `{key}` missing `--[[ ... ]]` doc block with `[Open Documentation]`"
                                )
                    else:
                        freeze_depth = delta
            else:
                if freeze_depth == 1:
                    m_kv = EXPORT_KV_LOCAL_RE.match(code)
                    if m_kv:
                        key, val = m_kv.group(1), m_kv.group(2)
                        if not key.startswith("_") and val in local_fn_docs:
                            fn_doc, fn_skip = local_fn_docs[val]
                            entry_doc, entry_skip = _has_doc_or_skip(lines, i)
                            if not (fn_skip or entry_skip or fn_doc or entry_doc):
                                hits.append(
                                    f"{path}:{i + 1}: exported `{key}` missing `--[[ ... ]]` doc block with `[Open Documentation]`"
                                )
                freeze_depth = max(0, freeze_depth + code.count("{") - code.count("}"))

        for match in DOC_URL_RE.finditer(line):
            path_part = match.group(1)
            route, _, frag = path_part.partition("#")
            if route not in link_routes:
                hits.append(f"{path}:{i + 1}: broken doc link route `{path_part}`")
            elif frag:
                anchors = link_routes[route]
                if anchors is not None and frag not in anchors:
                    hits.append(f"{path}:{i + 1}: broken doc link anchor `{path_part}`")

    return hits


def runtime_mode_findings(
    path: pathlib.Path,
    lines: list[str],
    code_lines: list[str],
    repo_rel: str,
) -> list[str]:
    hits: list[str] = []
    for i, line in enumerate(lines):
        if NATIVE_DIRECTIVE_RE.match(line):
            hits.append(f"{path}:{i + 1}: forbidden `--!native` directive (Flux targets `-O2` only)")
        if NATIVE_ATTR_RE.search(code_lines[i]):
            hits.append(f"{path}:{i + 1}: forbidden `@native` attribute (Flux targets `-O2` only)")
    if repo_rel.startswith(DOC_SOURCE_PREFIXES) and repo_rel not in TYPE_ONLY_MODULES:
        has_opt2 = False
        for line in lines:
            stripped = line.strip()
            if stripped == "":
                continue
            if not stripped.startswith("--!"):
                break
            if OPT2_DIRECTIVE_RE.match(line):
                has_opt2 = True
                break
        if not has_opt2:
            hits.append(f"{path}:1: runtime module missing leading `--!optimize 2` directive")
    return hits


def barrel_findings(path: pathlib.Path, tokens: list[_Tok], repo_rel: str) -> list[str]:
    if repo_rel != "src/init.luau":
        return []
    hits: list[str] = []
    for idx, tok in enumerate(tokens):
        if tok.kind == "IDENT" and tok.val == "function":
            is_flux_call = (
                idx >= 2 and tokens[idx - 1].val == "=" and tokens[idx - 2].val == "__call"
            )
            if not is_flux_call:
                hits.append(f"{path}:{tok.line}: src/init.luau must remain a pure barrel (no runtime function definitions)")
        elif tok.kind == "IDENT" and tok.val in FORBIDDEN_BARREL_IDENTS:
            hits.append(f"{path}:{tok.line}: src/init.luau must not reference `{tok.val}` directly (keep in Frame.luau)")
    return hits


DOCBLOCK = r"--\[\[\n(?:(?!\]\]).)*?\]\]\n"


def _module_docblock(source: str, member: str) -> str | None:
    """Return the dedented docblock on `member`, whether it sits on a table field, a function, or a local."""
    for target in (rf"{member} = ", rf"(?:const |local )?function (?:\w+\.)?{member}\b", rf"(?:const |local |\w+\.){member}\b"):
        found = list(re.finditer(rf"^(\t*)({DOCBLOCK})(?=\1{target})", source, re.M | re.S))
        if found:
            indent, block = found[-1].groups()
            return "\n".join(line.removeprefix(indent) for line in block.split("\n"))
    return None


def mirror_findings(barrel: pathlib.Path, fix: bool) -> list[str]:
    """Check that docblocks on `src/init.luau` fields match the module they re-export, or rewrite them with `fix`.

    luau-lsp drops the docs of a table field that holds a cast, an overload set, or another local, so those members repeat
    their module docblock on the barrel field. `test_lsp_ux.py` reports members that need one.
    """
    text = barrel.read_text(encoding="utf-8")
    modules = dict(re.findall(r'^const (\w+) = require\("@self/(\w+)"\)', text, re.M))
    hits: list[str] = []

    def check(match: re.Match[str]) -> str:
        block, field, owner, member = match.groups()
        if owner not in modules:
            return match[0]
        expected = _module_docblock((barrel.parent / f"{modules[owner]}.luau").read_text(encoding="utf-8"), member)
        if expected is None:
            return match[0]
        mirrored = "".join(f"\t{line}\n" if line else "\n" for line in expected.rstrip("\n").split("\n"))
        if mirrored != block and not fix:
            line_no = text.count("\n", 0, match.start()) + 1
            hits.append(f"{barrel}:{line_no}: `{field}` docs differ from {modules[owner]}.{member} (run with --fix)")
        return mirrored + match[0][len(block) :]

    synced = re.sub(rf"(^\t{DOCBLOCK})\t(\w+) = (\w+)\.(\w+),$", check, text, flags=re.M | re.S)
    if fix and synced != text:
        barrel.write_text(synced, encoding="utf-8")
    return hits


def local_limit_findings(path: pathlib.Path, text: str, repo_rel: str) -> list[str]:
    """Compile the module with extra locals on top, since vendoring and test tools wrap modules in a few of their own."""
    names = [f"spare_{i}" for i in range(SPARE_LOCALS)]
    probe = f"if ... == nil then return end\nlocal {', '.join(names)} = ...\nfunction _G.keep() return {', '.join(names)} end\n"
    with tempfile.TemporaryDirectory() as tmp:
        module = pathlib.Path(tmp) / "module.luau"
        module.write_text(probe + text)
        run = subprocess.run(["luau", "-O2", str(module)], capture_output=True, text=True, timeout=60, check=False)
    if "exceeded limit" in run.stdout + run.stderr:
        return [
            f"{repo_rel}:1: [local_limit] fewer than {SPARE_LOCALS} locals left before Luau's limit of 200;"
            " move locals into the block that uses them"
        ]
    return []


def global_function_findings(path: pathlib.Path, code: list[str]) -> list[str]:
    """Find `function name()` without `const`, `local`, or an earlier declaration. Luau makes it a global without a warning,
    so two copies of the module in one runtime would share it."""
    hits: list[str] = []
    declared: set[str] = set()
    for i, line in enumerate(code):
        if m := re.match(r"\s*(?:local|const) (?!function\b)([^=]+)", line):
            declared.update(re.findall(r"\w+", m[1]))
        elif (m := re.match(r"\s*function (\w+)\s*[(<]", line)) and m[1] not in declared:
            hits.append(f"{path}:{i + 1}: `function {m[1]}` creates a global; write `const function`")
    return hits


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument(
        "--profile",
        choices=("core", "primitives", "inspect"),
        default="core",
        help="audit rule profile to apply (default: core)",
    )
    parser.add_argument("--dist", action="store_true", help="validate links against built .luaudocs/.vitepress/dist HTML")
    parser.add_argument("--fix", action="store_true", help="copy module docblocks onto their mirrored src/init.luau fields")
    parser.add_argument("dirs", nargs="*", help="source directories to audit (default: src)")
    args = parser.parse_args(argv[1:])

    excludes = _load_doc_excludes()
    link_routes = _build_link_index(excludes, use_dist=args.dist)

    hits: list[str] = []
    for directory in args.dirs or ["src"]:
        root = pathlib.Path(directory)
        for path in sorted(root.rglob("*.luau")):
            raw_text = path.read_text()
            repo_rel = _repo_rel(path)
            lines = raw_text.splitlines()
            code_lines = code_of(lines)
            hits.extend(runtime_mode_findings(path, lines, code_lines, repo_rel))
            hits.extend(doc_findings(path, lines, repo_rel, excludes, link_routes))
            hits.extend(local_limit_findings(path, raw_text, repo_rel))
            hits.extend(global_function_findings(path, code_lines))
            if repo_rel == "src/init.luau":
                tokens = _tokenize_luau(raw_text)
                hits.extend(barrel_findings(path, tokens, repo_rel))
                hits.extend(mirror_findings(path, args.fix))
            if args.profile == "core":
                continue
            if args.profile == "primitives":
                hits.extend(primitives_findings(path, lines, code_lines))
            elif args.profile == "inspect":
                hits.extend(inspect_findings(path, code_lines))

    for hit in hits:
        print(hit)
    print(f"style_audit: {len(hits)} findings")
    return 1 if hits else 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
