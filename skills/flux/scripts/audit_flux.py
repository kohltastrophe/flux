#!/usr/bin/env python3
"""Static reviewer and migration scanner for Flux 0.7.0 Luau codebases."""

from __future__ import annotations

import argparse
from dataclasses import asdict, dataclass, field
import json
from pathlib import Path
import re
import sys
from typing import Callable

SKIP_DIRS = {
    ".git",
    ".sert",
    "node_modules",
    "__pycache__",
    "build",
    "dist",
    "Packages",
    "DevPackages",
    "roblox_packages",
    "luau_packages",
    "lune_packages",
    "roblox_server_packages",
}

RULE_CATALOG: list[tuple[str, str, str]] = [
    ("F001", "error", "Removed table directive key (_ATTR/_TAG/_EVENT/_REF/_CLEAN or __ATTR/__TAG/__EVENT/__REF/__CLEAN)"),
    ("F002", "error", "Removed 0.2.0-0.6.0 core or companion API / wrong companion constructor"),
    ("F003", "error", "Removed prefix key (_Prop/_attr_*/_tag_*/__attr_*/__tag_*) or prefixed Flux.property/Flux() string"),
    ("F004", "error", "Assignment to frozen Flux.Sync namespace or removed __index auto-minting"),
    ("F005", "warning", "Calling :Destroy() on a shared SyncSignal (throws at runtime)"),
    ("F006", "warning", "Raw table.* or pairs/ipairs on a Flux.store proxy"),
    ("F007", "error", "Invalid node write, missing method receiver, or dynamic Sync view mutated"),
    ("F008", "warning", "Unwrapped reactive string interpolation on a Flux.new / Flux.edit property"),
    ("F009", "warning", "Standalone discarded Flux.on(...) statement"),
    ("F010", "warning", "CoreGui.hide({ resetButton = false }) 0.5.x polarity inversion"),
    ("F011", "error", "Dot call on Flux.ClockSlot method (use colon syntax slot:defer/delay/cancel/active/Destroy)"),
    ("F012", "warning", "Dictionary table passed as deps to Flux.on (silently never subscribes)"),
    ("F013", "warning", "Standalone discarded Flux.portal(...) statement (mounts nothing)"),
    ("F014", "warning", "Legacy .destroy() / :destroy() on Flux or companion handle (use :Destroy())"),
    ("F015", "error", "Invalid Virtualizer.new / Virtualizer.each size/rowSize configuration"),
    ("F016", "warning", "Raw next() or table.clear() on a Handles.new() proxy"),
    ("F017", "warning", "InstanceTree searchAsync() called directly inside a tracked computed or effect"),
    ("F018", "warning", "Flux.own() allocated inside a function body instead of hoisted to module scope"),
    ("F019", "warning", "Redundant getter wrapper `function() return node() end` on a Flux property"),
    ("F020", "error", "Direct comparison of a reactive node against a primitive literal without calling `()`"),
    ("F021", "warning", "Unannotated Flux.signal(nil) / createSignal(nil) under --!strict (infers nil)"),
    ("F022", "warning", "Direct yield inside a computed, effect, or Flux.Sync validator"),
    ("F023", "warning", "O(N) outer-signal equality check inside forKey/forValue/forIndex (use Flux.selector)"),
    ("F024", "warning", "Redundant boolean Flux.pick(..., \"Tag\") inside Flux.tag (use Flux.tag(\"Tag\", cond))"),
    ("F025", "warning", "Returning a cleanup function from Flux.effect / createEffect (ignored; use Flux.cleanup)"),
    ("F026", "warning", "Writing a signal while computing a derived value"),
    ("F027", "warning", "Module-level Flux.createEffect has no visible owner"),
]


@dataclass(frozen=True)
class Finding:
    file: str
    line: int
    column: int
    severity: str
    code: str
    message: str
    hint: str


@dataclass(frozen=True)
class InterpString:
    line: int
    column: int
    start: int
    end: int
    raw: str


@dataclass
class _LexScope:
    start: int
    end: int
    parent: _LexScope | None = None
    kind: str = "root"
    bindings: dict[str, list[tuple[int, frozenset[str]]]] = field(default_factory=dict)
    field_bindings: dict[str, list[tuple[int, dict[str, frozenset[str]]]]] = field(default_factory=dict)

    def bind(self, name: str, offset: int, kinds: frozenset[str]) -> None:
        self.bindings.setdefault(name, []).append((offset, kinds))

    def bind_fields(self, name: str, offset: int, fields: dict[str, frozenset[str]]) -> None:
        self.field_bindings.setdefault(name, []).append((offset, fields))


class _ScopedBindings:
    """Lexically scoped variable kind lookup built from masked Luau source."""

    def __init__(self, scopes: list[_LexScope]) -> None:
        self._scopes = sorted(scopes, key=lambda s: (s.end - s.start, -s.start))

    def _latest_entry_in_scope(self, scope: _LexScope, name: str, offset: int) -> tuple[int, frozenset[str]] | None:
        entries = scope.bindings.get(name)
        if not entries:
            return None
        latest: tuple[int, frozenset[str]] | None = None
        for entry in entries:
            if entry[0] <= offset:
                latest = entry
            else:
                break
        return latest

    def _latest_fields_in_scope(
        self, scope: _LexScope, name: str, offset: int
    ) -> tuple[int, dict[str, frozenset[str]]] | None:
        entries = scope.field_bindings.get(name)
        if not entries:
            return None
        latest: tuple[int, dict[str, frozenset[str]]] | None = None
        for entry in entries:
            if entry[0] <= offset:
                latest = entry
            else:
                break
        return latest

    def _innermost_scope(self, offset: int) -> _LexScope | None:
        for scope in self._scopes:
            if scope.start <= offset <= scope.end:
                return scope
        return None

    def kinds_at(self, name: str, offset: int) -> frozenset[str]:
        cur = self._innermost_scope(offset)
        while cur is not None:
            found = self._latest_entry_in_scope(cur, name, offset)
            if found is not None:
                return found[1]
            cur = cur.parent
        return frozenset()

    def field_kinds_at(self, var_name: str, field_name: str, offset: int) -> frozenset[str]:
        cur = self._innermost_scope(offset)
        while cur is not None:
            found = self._latest_fields_in_scope(cur, var_name, offset)
            if found is not None:
                return found[1].get(field_name, frozenset())
            cur = cur.parent
        return frozenset()

    def decl_offset_at(self, name: str, offset: int) -> int | None:
        cur = self._innermost_scope(offset)
        while cur is not None:
            found = self._latest_entry_in_scope(cur, name, offset)
            if found is not None:
                return found[0]
            cur = cur.parent
        return None

    def inside_function(self, offset: int) -> bool:
        cur = self._innermost_scope(offset)
        while cur is not None:
            if cur.kind == "fn":
                return True
            cur = cur.parent
        return False

    def names_with_kind(self, kind: str) -> set[str]:
        return {
            name
            for scope in self._scopes
            for name, entries in scope.bindings.items()
            if any(kind in kinds for _, kinds in entries)
        }

    def names_with_fields(self) -> set[str]:
        return {
            name
            for scope in self._scopes
            for name, entries in scope.field_bindings.items()
            if any(fields for _, fields in entries)
        }


@dataclass(frozen=True)
class _AuditContext:
    file_label: str
    raw: str
    masked: str
    interps: list[InterpString]
    is_strict: bool
    flux_ranges: list[tuple[int, int]]
    scoped: _ScopedBindings
    ignored: set[str]
    suppressed_lines: set[int]
    emit: Callable[[int, str, str, str, str], None]
    findings: list[Finding]


# --- Comment & string masking -------------------------------------------------


def _skip_long_bracket(src: str, pos: int) -> int | None:
    """If src[pos:] starts `[=*[`, return index past closing `]=*]` (or len(src))."""
    if pos >= len(src) or src[pos] != "[":
        return None
    j = pos + 1
    while j < len(src) and src[j] == "=":
        j += 1
    if j >= len(src) or src[j] != "[":
        return None
    close_tok = f"]{'=' * (j - pos - 1)}]"
    end_idx = src.find(close_tok, j + 1)
    return len(src) if end_idx == -1 else end_idx + len(close_tok)


def _scan_quoted_string(src: str, start: int) -> int:
    quote = src[start]
    j = start + 1
    n = len(src)
    while j < n:
        c = src[j]
        if c == "\\":
            j += 2
        elif c == quote:
            return j + 1
        elif c == "\n":
            return j
        else:
            j += 1
    return j


def _scan_interp_brace(src: str, open_idx: int) -> int:
    """Walk balanced `{ ... }` inside a Luau backtick string starting at `open_idx`."""
    depth = 1
    j = open_idx + 1
    n = len(src)
    while j < n and depth > 0:
        ic = src[j]
        if ic == "\\":
            j += 2
        elif ic in ('"', "'"):
            j = _scan_quoted_string(src, j)
        elif ic == "{":
            depth += 1
            j += 1
        elif ic == "}":
            depth -= 1
            j += 1
        else:
            j += 1
    return j


def _scan_backtick_string(src: str, start: int) -> tuple[int, bool]:
    j = start + 1
    n = len(src)
    has_interp = False
    while j < n:
        c = src[j]
        if c == "\\":
            j += 2
        elif c == "{":
            has_interp = True
            j = _scan_interp_brace(src, j)
        elif c == "`":
            return j + 1, has_interp
        elif c == "\n":
            return j, has_interp
        else:
            j += 1
    return j, has_interp


def _mask_chunk(out: list[str], chunk: str, keep_quotes: str = "") -> tuple[int, int]:
    """Append spaces (preserving newlines) for `chunk`; return `(newlines, last_nl_rel_end)`."""
    if keep_quotes:
        closed = len(chunk) >= 2 and chunk.endswith(keep_quotes[1])
        inner = chunk[1:-1] if closed else chunk[1:]
        out.append(keep_quotes[0])
        out.extend("\n" if ch == "\n" else " " for ch in inner)
        if closed:
            out.append(keep_quotes[1])
    else:
        out.extend("\n" if ch == "\n" else " " for ch in chunk)
    nl_count = chunk.count("\n")
    last_nl = chunk.rfind("\n")
    return nl_count, last_nl


def _detect_strict_header(src: str) -> bool:
    for raw_line in src.splitlines()[:25]:
        stripped = raw_line.strip()
        if not stripped:
            continue
        if stripped.startswith("--!strict"):
            return True
        if not stripped.startswith("--"):
            return False
    return False


def _scan_comment_end(src: str, i: int) -> int:
    if i + 2 < len(src) and src[i + 2] == "[":
        end_pos = _skip_long_bracket(src, i + 2)
        if end_pos is not None:
            return end_pos
    nl = src.find("\n", i + 2)
    return len(src) if nl == -1 else nl


def strip_luau_comments_and_strings(src: str) -> tuple[str, list[InterpString], bool]:
    """Replace comments and string interiors with spaces while preserving line numbers."""
    n = len(src)
    out: list[str] = []
    interps: list[InterpString] = []
    i = 0
    line = 1
    line_start = 0

    def advance_chunk(start: int, end: int, keep_quotes: str = "") -> int:
        nonlocal line, line_start
        nl_count, last_nl = _mask_chunk(out, src[start:end], keep_quotes)
        if nl_count:
            line += nl_count
            line_start = start + last_nl + 1
        return end

    while i < n:
        ch = src[i]
        if ch == "-" and i + 1 < n and src[i + 1] == "-":
            i = advance_chunk(i, _scan_comment_end(src, i))
        elif ch == "[" and (long_end := _skip_long_bracket(src, i)) is not None:
            i = advance_chunk(i, long_end, '""')
        elif ch in ('"', "'"):
            i = advance_chunk(i, _scan_quoted_string(src, i), ch + ch)
        elif ch == "`":
            end_pos, has_interp = _scan_backtick_string(src, i)
            if has_interp:
                interps.append(InterpString(line, i - line_start + 1, i, end_pos, src[i:end_pos]))
            i = advance_chunk(i, end_pos, "``")
        else:
            if ch == "\n":
                line += 1
                line_start = i + 1
            out.append(ch)
            i += 1

    return "".join(out), interps, _detect_strict_header(src)


# --- Delimiter & argument helpers ---------------------------------------------


def _offset_to_line_col(line_starts: list[int], offset: int) -> tuple[int, int]:
    lo, hi = 0, len(line_starts) - 1
    while lo <= hi:
        mid = (lo + hi) // 2
        if line_starts[mid] <= offset:
            lo = mid + 1
        else:
            hi = mid - 1
    line_idx = max(0, hi)
    return line_idx + 1, (offset - line_starts[line_idx]) + 1


def _compute_line_starts(src: str) -> list[int]:
    return [0, *(idx + 1 for idx, ch in enumerate(src) if ch == "\n")]


def _find_matching_delim(masked: str, open_idx: int, open_ch: str, close_ch: str) -> int | None:
    depth = 0
    for idx in range(open_idx, len(masked)):
        ch = masked[idx]
        if ch == open_ch:
            depth += 1
        elif ch == close_ch:
            depth -= 1
            if depth == 0:
                return idx
    return None


def _find_matching_paren(masked: str, open_idx: int) -> int | None:
    return _find_matching_delim(masked, open_idx, "(", ")")


def _step_delims(ch: str, depths: list[int]) -> None:
    if ch == "(":
        depths[0] += 1
    elif ch == ")":
        depths[0] = max(0, depths[0] - 1)
    elif ch == "{":
        depths[1] += 1
    elif ch == "}":
        depths[1] = max(0, depths[1] - 1)
    elif ch == "[":
        depths[2] += 1
    elif ch == "]":
        depths[2] = max(0, depths[2] - 1)


def _split_top_args(arg_str: str) -> list[str]:
    args: list[str] = []
    depths = [0, 0, 0]
    start = 0
    for i, ch in enumerate(arg_str):
        if ch == "," and depths == [0, 0, 0]:
            args.append(arg_str[start:i].strip())
            start = i + 1
        else:
            _step_delims(ch, depths)
    tail = arg_str[start:].strip()
    if tail:
        args.append(tail)
    return args


def _split_top_arg_spans(masked: str, start_off: int, end_off: int) -> list[tuple[int, int]]:
    spans: list[tuple[int, int]] = []
    depths = [0, 0, 0]
    seg_start = start_off
    for i in range(start_off, end_off):
        ch = masked[i]
        if ch == "," and depths == [0, 0, 0]:
            if masked[seg_start:i].strip():
                spans.append((seg_start, i))
            seg_start = i + 1
        else:
            _step_delims(ch, depths)
    if masked[seg_start:end_off].strip():
        spans.append((seg_start, end_off))
    return spans


def _top_level_table_entries(table_inner: str) -> list[tuple[int, str]]:
    """Return `(relative_offset, entry_text)` for each top-level comma/semicolon item."""
    entries: list[tuple[int, str]] = []
    depths = [0, 0, 0]
    start = 0

    def push(seg_start: int, seg_end: int) -> None:
        raw = table_inner[seg_start:seg_end]
        stripped = raw.strip()
        if stripped:
            entries.append((seg_start + raw.find(stripped[0]), stripped))

    for i, ch in enumerate(table_inner):
        if ch in (",", ";") and depths == [0, 0, 0]:
            push(start, i)
            start = i + 1
        else:
            _step_delims(ch, depths)
    push(start, len(table_inner))
    return entries


# --- Token constants & RHS classification -------------------------------------


_FULL_TOK_RE = re.compile(
    r"""[A-Za-z_]\w*|\d+(?:\.\d+)?|==|~=|<=|>=|//|\.\.\.|\.\.=|\.\.|::|->|[+\-*/%^]=|[{}()\[\],;=+\-*/%^?#<>.:'"`]"""
)
_EXPR_CONT = {
    "=", "return", "(", "[", "{", ",", "and", "or", "not", "+", "-", "*", "/", "//",
    "%", "^", "..", "::", "==", "~=", "<", "<=", ">", ">=", "+=", "-=", "*=", "/=", "%=", "^=", "..=",
}
_CONT_AFTER_NL = {
    "(", "{", "[", ".", ":", "+", "-", "*", "/", "//", "%", "^", "..",
    "and", "or", "==", "~=", "<", "<=", ">", ">=", "::",
}
_STMT_STOP = {
    "local", "const", "return", "if", "for", "while", "repeat", "until", "end",
    "elseif", "else", "break", "continue",
}
_LHS_KEYWORDS = {"local", "const", "function", "return", "if", "for", "while", "do", "end", "repeat", "until"}
_IDENT_RE = re.compile(r"^[A-Za-z_]\w*$")

_RHS_KIND_RULES: list[tuple[re.Pattern[str], frozenset[str]]] = [
    (re.compile(r"^function\b"), frozenset({"callback"})),
    (re.compile(r"^Flux\.Sync(?:\.get)?\s*\("), frozenset({"sync", "signal", "node", "reactive"})),
    (re.compile(r"^Flux\.(?:signal|spring|tween)\s*\("), frozenset({"signal", "node", "reactive"})),
    (re.compile(r"^Flux\.store\s*\("), frozenset({"store", "reactive"})),
    (re.compile(r"^Flux\.context\s*\("), frozenset({"context"})),
    (re.compile(r"^Flux\.selector\s*\("), frozenset({"selector", "reactive"})),
    (re.compile(r"^Flux\.(?:createSignal|createMemo)\s*\("), frozenset({"reactive", "getter_fn"})),
    (
        re.compile(
            r"^Flux\.(?:computed|property|fromSignal|safe|pick|fallback|collection|show|showKeyed|switch|presence|forKey|forValue|forIndex|effect)\s*\("
        ),
        frozenset({"node", "reactive"}),
    ),
    (re.compile(r"^Flux\.(?:attr|tag)\s*\("), frozenset({"node", "reactive"})),
    (re.compile(r"^Flux\.async\s*\("), frozenset({"reactive", "destroyable"})),
    (re.compile(r"^Flux\.scope\s*\("), frozenset({"destroyable"})),
    (re.compile(r"^Flux\s*\("), frozenset({"node", "reactive"})),
    (re.compile(r"^Flux\.Clock\.slot\s*\("), frozenset({"clock_slot", "destroyable"})),
    (re.compile(r"^(?:FluxPrimitives\.)?Handles\.new\s*\("), frozenset({"handles"})),
    (
        re.compile(
            r"^(?:(?:FluxPrimitives\.)?(?:DismissableLayer|Drag|Popper|Pressable|Swipe|Virtualizer|WindowManager)\.new"
            r"|(?:FluxPrimitives\.)?(?:Adjust\.(?:drag|slider|pad)|Controllable\.(?:draft|textBox)|Focus\.(?:scope|within|roving)|Hotkeys\.bind|Virtualizer\.each|WindowManager\.attachDrag)"
            r"|(?:FluxInspect\.)?(?:InstanceTree|InstanceProperties)\.adapter)\s*(?:\(|[\"'])"
        ),
        frozenset({"destroyable"}),
    ),
]


def _has_trailing_of_call(s: str, pos: int) -> bool:
    while True:
        pos = _skip_ws(s, pos)
        m = re.match(r":\s*([A-Za-z_]\w*)\s*\(", s[pos:])
        if not m:
            return False
        end = _find_matching_paren(s, pos + m.end() - 1)
        if end is None:
            return False
        if m.group(1) == "of":
            return True
        pos = end + 1


def _classify_rhs_expr(expr: str, raw_expr: str | None = None) -> frozenset[str]:
    s = expr.lstrip()
    if re.match(r"^(?:\{|(?:[A-Za-z_]\w*\.)*Style\.Overlay\b)", s):
        return frozenset({"style_overlay"})
    if raw_expr is not None and re.match(r"^require\s*\(", s):
        if re.match(r"""^require\s*\(\s*['"][^'"]*Style/Overlay['"]\s*\)""", raw_expr.lstrip()):
            return frozenset({"style_overlay"})
    for pat, kinds in _RHS_KIND_RULES:
        if match := pat.match(s):
            if "sync" in kinds:
                end = _find_matching_paren(s, match.end() - 1)
                if end is not None:
                    is_view = len(_split_top_args(s[match.end():end])) == 1
                    if _has_trailing_of_call(s, end + 1):
                        return (
                            frozenset({"sync_view", "signal", "node", "reactive"})
                            if is_view
                            else frozenset({"signal", "node", "reactive"})
                        )
                    if is_view:
                        return kinds | {"sync_view"}
            elif pat.pattern == r"^Flux\.(?:attr|tag)\s*\(":
                end = _find_matching_paren(s, match.end() - 1)
                if end is not None:
                    args = _split_top_args(s[match.end():end])
                    if len(args) == 2 and args[0] and args[0][0] not in ('"', "'", "`", "{"):
                        return kinds
                return frozenset({"other"})
            elif pat.pattern == r"^Flux\s*\(":
                end = _find_matching_paren(s, match.end() - 1)
                if end is not None:
                    args = _split_top_args(s[match.end():end])
                    if len(args) == 1 and not re.match(r"^function\b", args[0]):
                        return frozenset({"signal", "node", "reactive"})
            return kinds
    return frozenset({"other"})


def _rhs_line_break_ends(masked: str, start: int, pos: int, prev_tok: str, tok: str) -> int | None:
    if pos <= start or "\n" not in masked[start:pos]:
        return None
    if prev_tok in _EXPR_CONT or prev_tok in (".", ":", "then", "else") or tok in _CONT_AFTER_NL:
        return None
    last_nl = masked.rfind("\n", start, pos)
    return last_nl if last_nl != -1 else None


_CLOSE_DELIM_IDX = {")": 0, "}": 1, "]": 2}
_CLOSE_TO_OPEN = {")": "(", "}": "{", "]": "["}


def _rhs_top_level_cut(masked: str, start: int, m: re.Match[str], prev_tok: str) -> tuple[str, int | None]:
    tok, pos = m.group(0), m.start()
    if tok == ";":
        return "stop", pos
    if tok == ",":
        return "comma", m.end()
    if tok in _STMT_STOP and prev_tok not in (".", ":") and not (tok == "if" and prev_tok in _EXPR_CONT):
        return "stop", pos
    nl_cut = _rhs_line_break_ends(masked, start, pos, prev_tok, tok)
    if nl_cut is not None:
        return "stop", nl_cut
    return "cont", None


def _extract_rhs_spans(masked: str, eq_end: int) -> list[tuple[int, int]]:
    """Split top-level comma-separated RHS spans starting at `eq_end` until statement end."""
    i = eq_end
    while i < len(masked) and masked[i].isspace():
        i += 1
    spans: list[tuple[int, int]] = []
    start = i
    depths = [0, 0, 0]
    fn_depth = 0
    prev_tok = "="

    for m in _FULL_TOK_RE.finditer(masked, i):
        tok, pos = m.group(0), m.start()
        if depths == [0, 0, 0] and fn_depth == 0:
            action, cut = _rhs_top_level_cut(masked, start, m, prev_tok)
            if action == "stop" and cut is not None:
                spans.append((start, cut))
                return spans
            if action == "comma" and cut is not None:
                spans.append((start, pos))
                start, prev_tok = cut, tok
                continue
        close_idx = _CLOSE_DELIM_IDX.get(tok)
        if close_idx is not None and depths[close_idx] == 0:
            spans.append((start, pos))
            return spans
        if tok in ("(", ")", "{", "}", "[", "]"):
            _step_delims(tok, depths)
        elif tok == "function" and prev_tok not in (".", ":"):
            fn_depth += 1
        elif tok == "end" and prev_tok not in (".", ":") and fn_depth > 0:
            fn_depth -= 1
        prev_tok = tok

    if masked[start:].strip():
        spans.append((start, len(masked)))
    return spans


# --- Type annotation & Flux.own field schema extraction -----------------------


def _strip_outer_parens(s: str) -> str:
    s = s.strip()
    while s.startswith("(") and s.endswith(")"):
        if _find_matching_paren(s, 0) == len(s) - 1:
            s = s[1:-1].strip()
        else:
            break
    return s


def _split_top_with_angles(text: str, seps: str = ",;") -> list[str]:
    parts: list[str] = []
    depths = [0, 0, 0]
    d_ang = 0
    start = 0
    i = 0
    n = len(text)
    while i < n:
        ch = text[i]
        if ch == "-" and i + 1 < n and text[i + 1] == ">":
            i += 2
            continue
        if ch == "<":
            d_ang += 1
        elif ch == ">":
            d_ang = max(0, d_ang - 1)
        elif ch in seps and depths == [0, 0, 0] and d_ang == 0:
            part = text[start:i].strip()
            if part:
                parts.append(part)
            start = i + 1
        else:
            _step_delims(ch, depths)
        i += 1
    tail = text[start:].strip()
    if tail:
        parts.append(tail)
    return parts


def _split_own_entries(text: str) -> list[str]:
    parts: list[str] = []
    depths = [0, 0, 0]
    d_ang = 0
    in_cast = False
    start = 0
    i = 0
    n = len(text)
    while i < n:
        ch = text[i]
        if ch == "-" and i + 1 < n and text[i + 1] == ">":
            i += 2
            continue
        if ch == ":" and i + 1 < n and text[i + 1] == ":" and depths == [0, 0, 0]:
            in_cast = True
            i += 2
            continue
        if in_cast and ch == "<":
            d_ang += 1
        elif in_cast and ch == ">":
            d_ang = max(0, d_ang - 1)
        elif ch in (",", ";") and depths == [0, 0, 0] and d_ang == 0:
            part = text[start:i].strip()
            if part:
                parts.append(part)
            start = i + 1
            in_cast = False
        else:
            _step_delims(ch, depths)
        i += 1
    tail = text[start:].strip()
    if tail:
        parts.append(tail)
    return parts


def _classify_flux_type_expr(type_str: str, type_direct: dict[str, frozenset[str]] | None = None) -> frozenset[str]:
    s = _strip_outer_parens(type_str)
    if not s:
        return frozenset()
    m = re.match(r"^Flux\.(State|Signal|SyncSignal|Spring|Tween|Node)\s*<", s)
    if m:
        depth = 0
        end_ang: int | None = None
        i = m.end() - 1
        while i < len(s):
            if s[i] == "-" and i + 1 < len(s) and s[i + 1] == ">":
                i += 2
                continue
            if s[i] == "<":
                depth += 1
            elif s[i] == ">":
                depth -= 1
                if depth == 0:
                    end_ang = i
                    break
            i += 1
        if end_ang is None:
            return frozenset()
        tail = s[end_ang + 1 :].strip()
        if tail and not re.fullmatch(r"\?|(?:\|\s*nil\s*)+", tail):
            return frozenset()
        if m.group(1) == "Node":
            return frozenset({"node", "reactive"})
        if m.group(1) == "SyncSignal":
            return frozenset({"sync", "signal", "node", "reactive"})
        return frozenset({"signal", "node", "reactive"})
    if type_direct:
        base = re.sub(r"(?:\?|\|\s*nil\s*)+$", "", s).strip()
        if base in type_direct:
            return type_direct[base]
    return frozenset()


def _last_top_type_cast(expr: str) -> str | None:
    depths = [0, 0, 0]
    last_pos: int | None = None
    i = 0
    n = len(expr)
    while i < n:
        ch = expr[i]
        if ch == ":" and i + 1 < n and expr[i + 1] == ":" and depths == [0, 0, 0]:
            last_pos = i + 2
            i += 2
            continue
        _step_delims(ch, depths)
        i += 1
    return expr[last_pos:].strip() if last_pos is not None else None


def _parse_own_table_fields(inner: str, type_direct: dict[str, frozenset[str]] | None = None) -> dict[str, frozenset[str]]:
    fields: dict[str, frozenset[str]] = {}
    for entry in _split_own_entries(inner):
        em = re.match(r"^([A-Za-z_]\w*)\s*=\s*([\s\S]+)$", entry)
        if not em:
            continue
        fname, rhs = em.group(1), em.group(2).strip()
        cast_type = _last_top_type_cast(rhs)
        if cast_type:
            kinds = _classify_flux_type_expr(cast_type, type_direct)
            if kinds:
                fields[fname] = kinds
                continue
        if pm := re.match(r"^Flux\.prop\s*\(", rhs):
            end_p = _find_matching_paren(rhs, pm.end() - 1)
            if end_p is not None:
                inner_arg = rhs[pm.end() : end_p].strip()
                if inner_arg:
                    rkinds = _classify_rhs_expr(inner_arg)
                    if "signal" in rkinds or "node" in rkinds:
                        fields[fname] = rkinds
    return fields


def _parse_table_type_fields(inner: str, type_direct: dict[str, frozenset[str]] | None = None) -> dict[str, frozenset[str]]:
    fields: dict[str, frozenset[str]] = {}
    for entry in _split_top_with_angles(inner, ",;"):
        em = re.match(r"^(?:(?:read|write)\s+)?([A-Za-z_]\w*)\s*:\s*([\s\S]+)$", entry)
        if not em:
            continue
        kinds = _classify_flux_type_expr(em.group(2), type_direct)
        if kinds:
            fields[em.group(1)] = kinds
    return fields


def _extract_type_rhs(masked: str, eq_end: int) -> str:
    tokens = list(_FULL_TOK_RE.finditer(masked, eq_end))
    depths = [0, 0, 0]
    d_ang = 0
    prev_tok = "="
    prev_end = eq_end
    stop_kw = {"export", "type", "local", "const", "function", "return", "if", "for", "while", "repeat", "end"}
    for tm in tokens:
        tok = tm.group(0)
        if depths == [0, 0, 0] and d_ang == 0:
            if tok == ";" or (tok in stop_kw and prev_tok != "="):
                return masked[eq_end : prev_end].strip()
            if prev_end > eq_end and "\n" in masked[prev_end : tm.start()]:
                if prev_tok not in ("=", "|", "&", "->", "(", "{", "[", "<", ",", ";") and tok not in ("|", "&", "->", "?"):
                    return masked[eq_end : prev_end].strip()
        if tok == "<":
            d_ang += 1
        elif tok == ">":
            d_ang = max(0, d_ang - 1)
        elif tok in ("(", ")", "{", "}", "[", "]"):
            _step_delims(tok, depths)
        prev_tok = tok
        prev_end = tm.end()
    return masked[eq_end:prev_end].strip()


@dataclass
class _TypeSchemas:
    own_raw: dict[str, str]
    own_fields: dict[str, dict[str, frozenset[str]]]
    type_fields: dict[str, dict[str, frozenset[str]]]
    type_direct: dict[str, frozenset[str]]

    def resolve_direct(self, type_str: str) -> frozenset[str]:
        return _classify_flux_type_expr(type_str, self.type_direct)

    def resolve_fields(self, type_str: str) -> dict[str, frozenset[str]]:
        merged: dict[str, frozenset[str]] = {}
        for term in _split_top_with_angles(type_str, "&"):
            t = _strip_outer_parens(term)
            if not t:
                continue
            if t.startswith("{") and t.endswith("}"):
                merged.update(_parse_table_type_fields(t[1:-1], self.type_direct))
            elif m := re.match(r"^Flux\.Props\s*<([\s\S]+)>$", t):
                args = _split_top_with_angles(m.group(1), ",")
                if len(args) >= 2:
                    if tm := re.match(r"^typeof\s*\(\s*([A-Za-z_]\w*)\s*\)$", args[1].strip()):
                        merged.update(self.own_fields.get(tm.group(1), {}))
            elif m := re.match(r"^typeof\s*\(\s*([A-Za-z_]\w*)\s*\)$", t):
                merged.update(self.own_fields.get(m.group(1), {}))
            elif m := re.match(r"^([A-Za-z_]\w*)(?:\s*<[\s\S]*>)?\??$", t):
                merged.update(self.type_fields.get(m.group(1), {}))
        return merged


def _build_type_schemas(masked: str) -> _TypeSchemas:
    own_raw: dict[str, str] = {}
    for m in re.finditer(r"\b(?:local|const)\s+([A-Za-z_]\w*)\s*=\s*Flux\.own\s*(\(\s*\{|\{)", masked):
        brace_idx = masked.find("{", m.start(2))
        close_brace = _find_matching_delim(masked, brace_idx, "{", "}")
        if close_brace is not None:
            own_raw[m.group(1)] = masked[brace_idx + 1 : close_brace]

    raw_aliases: dict[str, str] = {}
    for m in re.finditer(r"(?:^|[\n;])[ \t]*(?:export\s+)?type\s+([A-Za-z_]\w*)(?:\s*<[^>\n]*>)?\s*=", masked):
        raw_aliases[m.group(1)] = _extract_type_rhs(masked, m.end())

    schemas = _TypeSchemas(own_raw=own_raw, own_fields={}, type_fields={}, type_direct={})
    for _ in range(3):
        for name, rhs in raw_aliases.items():
            dkinds = schemas.resolve_direct(rhs)
            if dkinds:
                schemas.type_direct[name] = dkinds
        for name, inner in own_raw.items():
            schemas.own_fields[name] = _parse_own_table_fields(inner, schemas.type_direct)
        for name, rhs in raw_aliases.items():
            fmap = schemas.resolve_fields(rhs)
            if fmap:
                schemas.type_fields[name] = fmap
    return schemas


# --- Lexical scope tree & expression-position analysis ------------------------


def _parse_param_names(
    masked: str, tokens: list[re.Match[str]], open_idx: int
) -> tuple[list[tuple[str, int, str]], int]:
    params: list[tuple[str, int, str]] = []
    j = open_idx + 1
    depth = 1
    d_ang = 0
    in_type = False
    expect_name = True
    type_start: int | None = None

    def finish_type(end_off: int) -> None:
        nonlocal type_start
        if type_start is not None and params:
            name, off, _ = params[-1]
            params[-1] = (name, off, masked[type_start:end_off].strip())
        type_start = None

    while j < len(tokens) and depth > 0:
        t = tokens[j].group(0)
        if t in ("(", "{", "["):
            depth += 1
            expect_name = False
        elif t in (")", "}", "]"):
            depth -= 1
            if depth == 0:
                finish_type(tokens[j].start())
                return params, j
        elif depth == 1:
            if in_type and t in ("<", ">"):
                d_ang = d_ang + 1 if t == "<" else max(0, d_ang - 1)
            elif d_ang == 0:
                if t == ",":
                    finish_type(tokens[j].start())
                    in_type, expect_name = False, True
                elif t == ":" and not in_type:
                    in_type, expect_name = True, False
                    type_start = tokens[j].end()
                elif not in_type and expect_name and _IDENT_RE.match(t) and t not in ("and", "or", "not"):
                    params.append((t, tokens[j].start(), ""))
                    expect_name = False
                elif not in_type:
                    expect_name = False
        j += 1
    return params, min(j, len(tokens) - 1)


def _parse_local_lhs(
    masked: str, tokens: list[re.Match[str]], start_idx: int
) -> tuple[list[tuple[str, int, str]], int | None]:
    lhs_vars: list[tuple[str, int, str]] = []
    j = start_idx
    depths = [0, 0, 0]
    d_ang = 0
    in_type = False
    expect_var = True
    type_start: int | None = None
    prev_tok = ""
    prev_end = tokens[start_idx].start() if start_idx < len(tokens) else 0

    def finish_type(end_off: int) -> None:
        nonlocal type_start
        if type_start is not None and lhs_vars:
            name, off, _ = lhs_vars[-1]
            lhs_vars[-1] = (name, off, masked[type_start:end_off].strip())
        type_start = None

    while j < len(tokens):
        jt = tokens[j].group(0)
        if in_type and depths == [0, 0, 0] and jt in ("<", ">"):
            d_ang = d_ang + 1 if jt == "<" else max(0, d_ang - 1)
        elif depths == [0, 0, 0] and d_ang == 0:
            if jt == "=":
                finish_type(tokens[j].start())
                return lhs_vars, j
            if in_type:
                if jt == ",":
                    finish_type(tokens[j].start())
                    in_type, expect_var = False, True
                elif jt == ";" or jt in _STMT_STOP or (
                    "\n" in masked[prev_end : tokens[j].start()]
                    and prev_tok not in (":", "|", "&", "->", "(", "{", "[", "<")
                    and jt not in ("|", "&", "->", "?", "<", ">", "(", "{", "[", ".", ",")
                ):
                    finish_type(prev_end)
                    return lhs_vars, None
            else:
                if jt == ":":
                    in_type, expect_var = True, False
                    type_start = tokens[j].end()
                elif jt == ",":
                    in_type, expect_var = False, True
                elif _IDENT_RE.match(jt) and jt not in _LHS_KEYWORDS:
                    if not expect_var:
                        return lhs_vars, None
                    lhs_vars.append((jt, tokens[j].start(), ""))
                    expect_var = False
                else:
                    return lhs_vars, None
        if jt in ("(", ")", "{", "}", "[", "]"):
            _step_delims(jt, depths)
        prev_tok = jt
        prev_end = tokens[j].end()
        j += 1
    if in_type:
        finish_type(prev_end)
    return lhs_vars, None


def _skip_fn_header(tokens: list[re.Match[str]], start_idx: int) -> tuple[int, bool]:
    j = start_idx
    is_colon = False
    while j < len(tokens) and (tokens[j].group(0) in (".", ":") or _IDENT_RE.match(tokens[j].group(0))):
        if tokens[j].group(0) == ":":
            is_colon = True
        j += 1
    if j < len(tokens) and tokens[j].group(0) == "<":
        ang = 1
        j += 1
        while j < len(tokens) and ang > 0:
            ang += 1 if tokens[j].group(0) == "<" else (-1 if tokens[j].group(0) == ">" else 0)
            j += 1
    return j, is_colon


def _parse_for_vars(tokens: list[re.Match[str]], start_idx: int) -> list[tuple[str, int]]:
    out: list[tuple[str, int]] = []
    j = start_idx
    while j < len(tokens):
        jt = tokens[j].group(0)
        if jt in ("=", "in", "do"):
            break
        if jt == ":":
            j += 1
            while j < len(tokens) and tokens[j].group(0) not in (",", "=", "in", "do"):
                j += 1
            continue
        if _IDENT_RE.match(jt):
            out.append((jt, tokens[j].start()))
        j += 1
    return out


def _is_if_expr_start(prev_tok: str, stack_top: str | None) -> bool:
    in_delim = stack_top in ("(", "{", "[")
    in_branch = prev_tok in ("then", "else") and stack_top in ("if_expr_then", "if_expr_else")
    return prev_tok in _EXPR_CONT or in_delim or in_branch


def _pop_if_exprs(stack: list[tuple[str, _LexScope | None]]) -> None:
    while stack and stack[-1][0] in ("if_expr_then", "if_expr_else"):
        stack.pop()


def _lookup_scope_kinds(cur_scope: _LexScope, var_name: str) -> frozenset[str]:
    sc: _LexScope | None = cur_scope
    while sc is not None:
        entries = sc.bindings.get(var_name)
        if entries:
            return entries[-1][1]
        sc = sc.parent
    return frozenset()


def _lookup_scope_field_kinds(cur_scope: _LexScope, var_name: str, field_name: str) -> frozenset[str]:
    sc: _LexScope | None = cur_scope
    while sc is not None:
        entries = sc.field_bindings.get(var_name)
        if entries:
            return entries[-1][1].get(field_name, frozenset())
        sc = sc.parent
    return frozenset()


def _lookup_scope_fields(cur_scope: _LexScope, var_name: str) -> dict[str, frozenset[str]]:
    sc: _LexScope | None = cur_scope
    while sc is not None:
        entries = sc.field_bindings.get(var_name)
        if entries:
            return entries[-1][1]
        sc = sc.parent
    return {}


def _bind_local_decl(
    masked: str,
    tokens: list[re.Match[str]],
    idx: int,
    cur_scope: _LexScope,
    raw: str | None = None,
    schemas: _TypeSchemas | None = None,
) -> None:
    if idx + 1 < len(tokens) and tokens[idx + 1].group(0) == "function":
        if idx + 2 < len(tokens) and _IDENT_RE.match(tokens[idx + 2].group(0)):
            cur_scope.bind(tokens[idx + 2].group(0), tokens[idx + 2].start(), frozenset({"callback"}))
        return
    lhs_vars, eq_idx = _parse_local_lhs(masked, tokens, idx + 1)
    rhs_spans = _extract_rhs_spans(masked, tokens[eq_idx].end()) if eq_idx is not None and lhs_vars else []
    rhs_exprs = [masked[s:e].strip() for s, e in rhs_spans]
    for k, (vname, voff, vtype) in enumerate(lhs_vars):
        rhs = rhs_exprs[k] if k < len(rhs_exprs) else ""
        if k < len(rhs_spans):
            s, e = rhs_spans[k]
            raw_expr = raw[s:e].strip() if raw is not None else None
            kinds = _classify_rhs_expr(rhs, raw_expr)
        else:
            kinds = frozenset({"other"})
        # Only the last expression can contribute multiple return values.
        if k == len(rhs_exprs) and k > 0 and re.match(r"^\s*Flux\.createSignal\s*\(", rhs_exprs[-1]):
            kinds = frozenset({"setter"})
        if kinds == frozenset({"other"}) and rhs:
            if dm := re.fullmatch(r"([A-Za-z_]\w*)\s*\.\s*([A-Za-z_]\w*)", rhs):
                fkinds = _lookup_scope_field_kinds(cur_scope, dm.group(1), dm.group(2))
                if fkinds:
                    kinds = fkinds
            elif om := re.match(r"^([A-Za-z_]\w*)(?:\s*\.\s*([A-Za-z_]\w*))?\s*:\s*of\s*\(", rhs):
                end_p = _find_matching_paren(rhs, om.end() - 1)
                if end_p is not None and not rhs[end_p + 1 :].strip():
                    base_kinds = (
                        _lookup_scope_field_kinds(cur_scope, om.group(1), om.group(2))
                        if om.group(2)
                        else _lookup_scope_kinds(cur_scope, om.group(1))
                    )
                    if base_kinds & {"sync", "signal", "node"}:
                        kinds = (
                            frozenset({"sync_view", "signal", "node", "reactive"})
                            if "sync_view" in base_kinds
                            else frozenset({"signal", "node", "reactive"})
                        )
        if kinds == frozenset({"other"}) and vtype and schemas is not None:
            tkinds = schemas.resolve_direct(vtype)
            if tkinds:
                kinds = tkinds
        cur_scope.bind(vname, voff, kinds)

        fmap: dict[str, frozenset[str]] = {}
        if schemas is not None:
            if k == 0 and rhs:
                if sm := re.match(r"^Flux\.splitOwn\s*\(", rhs):
                    end_p = _find_matching_paren(rhs, sm.end() - 1)
                    if end_p is not None:
                        sargs = _split_top_args(rhs[sm.end() : end_p])
                        if len(sargs) >= 2:
                            schema_arg = sargs[1].strip()
                            if schema_arg in schemas.own_fields:
                                fmap = schemas.own_fields[schema_arg]
                            elif om := re.match(r"^Flux\.own\s*(\(\s*\{|\{)", schema_arg):
                                b_idx = schema_arg.find("{", om.start(1))
                                c_idx = _find_matching_delim(schema_arg, b_idx, "{", "}")
                                if c_idx is not None:
                                    fmap = _parse_own_table_fields(schema_arg[b_idx + 1 : c_idx], schemas.type_direct)
                        if not fmap and sargs and _IDENT_RE.fullmatch(sargs[0].strip()):
                            fmap = _lookup_scope_fields(cur_scope, sargs[0].strip())
                elif sm := re.match(r"^Flux\.split\s*\(", rhs):
                    end_p = _find_matching_paren(rhs, sm.end() - 1)
                    if end_p is not None:
                        sargs = _split_top_args(rhs[sm.end() : end_p])
                        if sargs and _IDENT_RE.fullmatch(sargs[0].strip()):
                            fmap = _lookup_scope_fields(cur_scope, sargs[0].strip())
            if not fmap and vtype:
                fmap = schemas.resolve_fields(vtype)
        cur_scope.bind_fields(vname, voff, fmap)


class _ScopeWalker:
    """Tracks lexical blocks while scanning Luau tokens."""

    def __init__(self, masked: str) -> None:
        self.masked = masked
        self.root = _LexScope(0, len(masked), None)
        self.all_scopes: list[_LexScope] = [self.root]
        self.stack: list[tuple[str, _LexScope | None]] = []
        self.cur = self.root

    def push(self, kind: str, start_off: int) -> _LexScope:
        sc = _LexScope(start_off, len(self.masked), self.cur, kind=kind)
        self.all_scopes.append(sc)
        self.stack.append((kind, sc))
        self.cur = sc
        return sc

    def close(self, end_off: int) -> None:
        if not self.stack:
            return
        _kind, sc = self.stack.pop()
        if sc is not None:
            sc.end = end_off
            if sc.parent is not None:
                self.cur = sc.parent

    def top_kind(self) -> str | None:
        return self.stack[-1][0] if self.stack else None

    def _handle_if_chain(self, tok: str, tm: re.Match[str], prev_tok: str) -> None:
        if tok == "if":
            if _is_if_expr_start(prev_tok, self.top_kind()):
                self.stack.append(("if_expr_then", None))
            else:
                _pop_if_exprs(self.stack)
                self.stack.append(("if_stmt", None))
        elif tok == "then" and self.top_kind() == "if_stmt":
            self.push("if_branch", tm.end())
        elif tok == "elseif":
            while self.top_kind() == "if_expr_else":
                self.stack.pop()
            if self.top_kind() == "if_branch":
                self.close(tm.start())
        elif tok == "else":
            while self.top_kind() == "if_expr_else":
                self.stack.pop()
            if self.top_kind() == "if_expr_then":
                self.stack[-1] = ("if_expr_else", None)
            elif self.top_kind() == "if_branch":
                self.close(tm.start())
                self.push("if_branch", tm.end())

    def _handle_end(self, end_off: int) -> None:
        _pop_if_exprs(self.stack)
        if self.top_kind() == "if_branch":
            self.close(end_off)
            if self.top_kind() == "if_stmt":
                self.stack.pop()
        elif self.top_kind() in ("fn", "block", "if_stmt", "loop_hdr"):
            self.close(end_off)

    def handle_control(self, tok: str, tm: re.Match[str], prev_tok: str) -> None:
        if tok == "do":
            if self.top_kind() == "loop_hdr":
                self.stack[-1] = ("block", self.stack[-1][1])
            else:
                _pop_if_exprs(self.stack)
                self.push("block", tm.start())
        elif tok == "repeat":
            _pop_if_exprs(self.stack)
            self.push("repeat", tm.start())
        elif tok == "until":
            _pop_if_exprs(self.stack)
            if self.top_kind() == "repeat":
                self.close(tm.end())
        elif tok in ("if", "then", "elseif", "else"):
            self._handle_if_chain(tok, tm, prev_tok)
        elif tok == "end":
            self._handle_end(tm.end())
        elif tok in (";", "return", "break", "continue"):
            _pop_if_exprs(self.stack)


def _bind_function_scope(
    walker: _ScopeWalker,
    tokens: list[re.Match[str]],
    idx: int,
    tm: re.Match[str],
    schemas: _TypeSchemas | None = None,
) -> tuple[str, int] | None:
    j, is_colon = _skip_fn_header(tokens, idx + 1)
    sc = walker.push("fn", tm.start())
    if is_colon:
        sc.bind("self", tm.start(), frozenset({"other"}))
    if j < len(tokens) and tokens[j].group(0) == "(":
        params, close_j = _parse_param_names(walker.masked, tokens, j)
        for pname, poff, ptype in params:
            pkinds = schemas.resolve_direct(ptype) if (ptype and schemas is not None) else frozenset()
            sc.bind(pname, poff, pkinds or frozenset({"other"}))
            fmap = schemas.resolve_fields(ptype) if (ptype and not pkinds and schemas is not None) else {}
            sc.bind_fields(pname, poff, fmap)
        return ")", close_j + 1
    return None


def _bind_loop_scope(walker: _ScopeWalker, tokens: list[re.Match[str]], idx: int, tm: re.Match[str], tok: str) -> None:
    _pop_if_exprs(walker.stack)
    sc = walker.push("loop_hdr", tm.start())
    if tok == "for":
        for vname, voff in _parse_for_vars(tokens, idx + 1):
            sc.bind(vname, voff, frozenset({"other"}))


def _build_scoped_bindings(masked: str, raw: str | None = None) -> _ScopedBindings:
    tokens = list(_FULL_TOK_RE.finditer(masked))
    walker = _ScopeWalker(masked)
    schemas = _build_type_schemas(masked)
    i = 0
    prev_tok = ""
    while i < len(tokens):
        tm = tokens[i]
        tok = tm.group(0)
        if tok in ("(", "{", "["):
            walker.stack.append((tok, None))
        elif tok in _CLOSE_TO_OPEN:
            _pop_if_exprs(walker.stack)
            if walker.top_kind() == _CLOSE_TO_OPEN[tok]:
                walker.stack.pop()
        elif prev_tok not in (".", ":"):
            if tok in ("local", "const"):
                _pop_if_exprs(walker.stack)
                _bind_local_decl(masked, tokens, i, walker.cur, raw, schemas)
            elif tok == "function":
                jumped = _bind_function_scope(walker, tokens, i, tm, schemas)
                if jumped is not None:
                    prev_tok, i = jumped
                    continue
            elif tok in ("for", "while"):
                _bind_loop_scope(walker, tokens, i, tm, tok)
            else:
                walker.handle_control(tok, tm, prev_tok)
        prev_tok = tok
        i += 1
    return _ScopedBindings(walker.all_scopes)


def _pop_expr_tags(stack: list[str], tags: tuple[str, ...]) -> None:
    while stack and stack[-1] in tags:
        stack.pop()


def _step_expr_if_chain(stack: list[str], tok: str, prev_tok: str) -> None:
    top = stack[-1] if stack else None
    if tok == "if":
        if _is_if_expr_start(prev_tok, top):
            stack.append("if_expr_then")
        else:
            _pop_expr_tags(stack, ("if_expr_then", "if_expr_else"))
            stack.append("if_stmt")
    elif tok == "elseif":
        _pop_expr_tags(stack, ("if_expr_else",))
    elif tok == "else":
        _pop_expr_tags(stack, ("if_expr_else",))
        if stack and stack[-1] == "if_expr_then":
            stack[-1] = "if_expr_else"


def _step_expr_block(stack: list[str], tok: str) -> None:
    if tok == "function":
        stack.append("fn")
    elif tok in ("for", "while"):
        _pop_expr_tags(stack, ("if_expr_then", "if_expr_else"))
        stack.append("loop_hdr")
    elif tok == "do":
        if stack and stack[-1] == "loop_hdr":
            stack[-1] = "block"
        else:
            _pop_expr_tags(stack, ("if_expr_then", "if_expr_else"))
            stack.append("block")
    elif tok == "repeat":
        _pop_expr_tags(stack, ("if_expr_then", "if_expr_else"))
        stack.append("repeat")
    elif tok == "until":
        _pop_expr_tags(stack, ("if_expr_then", "if_expr_else"))
        if stack and stack[-1] == "repeat":
            stack.pop()


def _step_expr_stack(stack: list[str], tok: str, prev_tok: str) -> None:
    if tok in ("(", "{", "["):
        stack.append(tok)
        return
    if tok in _CLOSE_TO_OPEN:
        _pop_expr_tags(stack, ("if_expr_then", "if_expr_else"))
        if stack and stack[-1] == _CLOSE_TO_OPEN[tok]:
            stack.pop()
        return
    if prev_tok in (".", ":"):
        return
    if tok in ("if", "elseif", "else"):
        _step_expr_if_chain(stack, tok, prev_tok)
    elif tok in ("function", "for", "while", "do", "repeat", "until"):
        _step_expr_block(stack, tok)
    elif tok == "end":
        _pop_expr_tags(stack, ("if_expr_then", "if_expr_else"))
        if stack and stack[-1] in ("fn", "block", "if_stmt", "loop_hdr"):
            stack.pop()
    elif tok in (";", "local", "const", "return", "break", "continue"):
        _pop_expr_tags(stack, ("if_expr_then", "if_expr_else"))


def _is_expression_position(masked: str, call_offset: int) -> bool:
    """True when a call at `call_offset` sits in an expression position rather than a discarded statement."""
    stack: list[str] = []
    prev_tok = ""
    for tm in _FULL_TOK_RE.finditer(masked, 0, call_offset):
        tok = tm.group(0)
        _step_expr_stack(stack, tok, prev_tok)
        prev_tok = tok
    if prev_tok in _EXPR_CONT:
        return True
    if prev_tok in ("then", "else") and stack and stack[-1] in ("if_expr_then", "if_expr_else"):
        return True
    for frame in reversed(stack):
        if frame not in ("if_expr_then", "if_expr_else"):
            return frame in ("(", "{", "[")
    return False


# --- Flux.new/edit table & interpolation helpers ------------------------------


def _skip_ws(text: str, pos: int) -> int:
    while pos < len(text) and text[pos].isspace():
        pos += 1
    return pos


def _skip_first_flux_arg(masked: str, pos: int) -> int | None:
    if pos >= len(masked):
        return None
    if masked[pos] == "(":
        close_p = _find_matching_paren(masked, pos)
        return None if close_p is None else close_p + 1
    if masked[pos] in ('"', "'"):
        end_q = masked.find(masked[pos], pos + 1)
        return None if end_q == -1 else end_q + 1
    return None


def _flux_table_ranges(masked: str) -> list[tuple[int, int]]:
    """Find `{ ... }` byte ranges passed directly to `Flux.new` / `Flux.edit` (including aliases and curried constructors)."""
    ranges: list[tuple[int, int]] = []
    seen: set[tuple[int, int]] = set()
    unapplied_aliases: set[str] = set()
    partial_aliases: set[str] = set()

    decl_re = re.compile(r"\b(?:local|const)\s+([A-Za-z_]\w*)(?:\s*:[^=\n;]+)?\s*=\s*Flux\.(?:new|edit)\b")
    for m in decl_re.finditer(masked):
        name = m.group(1)
        after_head = _skip_ws(masked, m.end())
        after_arg = _skip_first_flux_arg(masked, after_head)
        if after_arg is None:
            unapplied_aliases.add(name)
        else:
            after_arg = _skip_ws(masked, after_arg)
            if after_arg >= len(masked) or masked[after_arg] not in ("{", "("):
                partial_aliases.add(name)

    if unapplied_aliases:
        chained_re = re.compile(
            r"\b(?:local|const)\s+([A-Za-z_]\w*)(?:\s*:[^=\n;]+)?\s*=\s*(?:"
            + "|".join(re.escape(a) for a in sorted(unapplied_aliases))
            + r")\b"
        )
        for m in chained_re.finditer(masked):
            after_arg = _skip_first_flux_arg(masked, _skip_ws(masked, m.end()))
            if after_arg is not None:
                after_arg = _skip_ws(masked, after_arg)
                if after_arg >= len(masked) or masked[after_arg] not in ("{", "("):
                    partial_aliases.add(m.group(1))

    def _collect_table_at(pos: int) -> None:
        pos = _skip_ws(masked, pos)
        if pos < len(masked) and masked[pos] == "(":
            pos = _skip_ws(masked, pos + 1)
        if pos < len(masked) and masked[pos] == "{":
            end_brace = _find_matching_delim(masked, pos, "{", "}")
            if end_brace is not None:
                span = (pos, end_brace)
                if span not in seen:
                    seen.add(span)
                    ranges.append(span)

    unapplied_re = re.compile(
        r"(?<![.\w:])(?:" + "|".join([r"Flux\.(?:new|edit)", *(re.escape(a) for a in sorted(unapplied_aliases))]) + r")\b"
    )
    for m in unapplied_re.finditer(masked):
        pos = _skip_first_flux_arg(masked, _skip_ws(masked, m.end()))
        if pos is not None:
            _collect_table_at(pos)

    if partial_aliases:
        partial_re = re.compile(r"(?<![.\w:])(?:" + "|".join(re.escape(a) for a in sorted(partial_aliases)) + r")\b")
        for m in partial_re.finditer(masked):
            _collect_table_at(m.end())

    ranges.sort()
    return ranges


def _inside_direct_flux_prop(
    masked: str,
    eq_offset: int,
    flux_ranges: list[tuple[int, int]],
    top_brace_only: bool = False,
    allow_nested_defaults: bool = False,
) -> bool:
    """True if offset sits inside its innermost `Flux.new` / `Flux.edit` table (not inside a callback)."""
    candidates = [(s, e) for s, e in flux_ranges if s < eq_offset < e]
    if not candidates:
        return False
    s, _e = max(candidates, key=lambda r: r[0])
    stack: list[str] = ["{"]
    brace_is_positional: list[bool] = []
    brace_depth = 0
    prev_tok = "{"
    for tm in _FULL_TOK_RE.finditer(masked, s + 1, eq_offset):
        tok = tm.group(0)
        if tok == "{":
            brace_depth += 1
            brace_is_positional.append(prev_tok in ("{", ",", ";"))
        elif tok == "}":
            brace_depth = max(0, brace_depth - 1)
            if brace_is_positional:
                brace_is_positional.pop()
        _step_expr_stack(stack, tok, prev_tok)
        prev_tok = tok
    if "fn" in stack:
        return False
    if not top_brace_only:
        return True
    if brace_depth == 0:
        return True
    return allow_nested_defaults and brace_depth == 1 and bool(brace_is_positional) and brace_is_positional[0]


def _extract_interp_exprs(raw_backtick: str) -> list[str]:
    exprs: list[str] = []
    i = 1
    while i < len(raw_backtick):
        c = raw_backtick[i]
        if c == "\\":
            i += 2
        elif c == "{":
            end_brace = _scan_interp_brace(raw_backtick, i)
            exprs.append(raw_backtick[i + 1 : end_brace - 1].strip())
            i = end_brace
        else:
            i += 1
    return exprs


def _skip_nested_function(tokens: list[re.Match[str]], start_idx: int) -> int:
    stack: list[str] = ["fn"]
    j = start_idx + 1
    pt = "function"
    while j < len(tokens) and stack:
        jt = tokens[j].group(0)
        if pt not in (".", ":"):
            if jt in ("function", "do", "repeat"):
                stack.append(jt)
            elif jt == "if":
                is_expr = pt in _EXPR_CONT or pt in ("(", "{", "[") or (
                    pt in ("then", "else") and bool(stack) and stack[-1] == "if_expr"
                )
                stack.append("if_expr" if is_expr else "if_stmt")
            elif jt in ("end", "until"):
                while stack and stack[-1] == "if_expr":
                    stack.pop()
                if stack:
                    stack.pop()
            elif jt in (";", "return", "break", "continue"):
                while stack and stack[-1] == "if_expr":
                    stack.pop()
        pt = jt
        j += 1
    return j


def _top_level_tracked_body_ranges(masked: str, body_start: int, body_end: int) -> list[tuple[int, int]]:
    """Return byte ranges in a `computed`/`effect` body executing directly under tracking."""
    excluded: list[tuple[int, int]] = []
    tokens = list(_FULL_TOK_RE.finditer(masked, body_start, body_end))
    i = 0
    prev_tok = ""
    while i < len(tokens):
        tok = tokens[i].group(0)
        if (
            tok == "spawn"
            and prev_tok == "."
            and i + 3 < len(tokens)
            and tokens[i + 1].group(0) == "("
            and tokens[i + 2].group(0) == "function"
            and tokens[i + 3].group(0) == "("
        ):
            # task.spawn runs synchronously up to its first yield while Flux.isTracking() is still true.
            param_close = _find_matching_paren(masked, tokens[i + 3].start())
            if param_close is not None and param_close <= body_end:
                while i < len(tokens) and tokens[i].start() <= param_close:
                    i += 1
                prev_tok = ")"
                continue
        if tok == "function" and prev_tok not in (".", ":"):
            next_i = _skip_nested_function(tokens, i)
            excluded.append((tokens[i].start(), tokens[next_i - 1].end()))
            i, prev_tok = next_i, "end"
            continue
        if tok in ("untrack", "defer") and prev_tok == "." and i + 1 < len(tokens) and tokens[i + 1].group(0) == "(":
            close_p = _find_matching_paren(masked, tokens[i + 1].start())
            if close_p is not None and close_p <= body_end:
                excluded.append((tokens[i + 1].start(), close_p + 1))
                while i < len(tokens) and tokens[i].start() <= close_p:
                    i += 1
                prev_tok = ")"
                continue
        prev_tok = tok
        i += 1

    ranges: list[tuple[int, int]] = []
    cur = body_start
    for ex_s, ex_e in excluded:
        if ex_s > cur:
            ranges.append((cur, ex_s))
        cur = max(cur, ex_e)
    if cur < body_end:
        ranges.append((cur, body_end))
    return ranges


# --- Diagnostic rule tables & modular checks ----------------------------------


F002_PATTERNS: list[tuple[re.Pattern[str], str, str]] = [
    (
        re.compile(r"\b(?:Flux\.(?:Component|Partial|DefaultProp|SyncNamespace)|Flux(?:Primitives|Inspect)?\.Namespace)\b"),
        "Removed Flux type alias",
        "Infer the type locally or use typeof(module) for a namespace.",
    ),
    (
        re.compile(r"\bFluxPrimitives\.(?:Node|Reactive|State|Signal|Portal)\b"),
        "Removed FluxPrimitives core type alias",
        "Import the type from Flux.",
    ),
    (
        re.compile(
            r"\bFlux\.(?:event|onDestroy|wrap|props|catch|strict|default|uiScale|forValues|forKeys|safeArea|pointIn|sunk|viewport|breakpoint)\b"
        ),
        "Removed 0.2.0 Flux helper API",
        "Replace with 0.7.0 equivalents (see references/migration.md).",
    ),
    (
        re.compile(r"\bFlux\.(?:Layout|Bind|Graph)\.[A-Za-z_]\w*"),
        "Removed 0.2.0 sub-namespace (Flux.Layout / Bind / Graph)",
        "Use flat Flux.* exports (e.g., Flux.padding, Flux.property, Flux.signal).",
    ),
    (
        re.compile(r"\bFlux\.Interact\b(?:\.[A-Za-z_]\w*)?"),
        "Removed 0.6.0 Flux.Interact API",
        "Interaction tracking and hit-testing moved out of Flux core into flux-primitives.",
    ),
    (
        re.compile(r"\bFlux\.HoverOptions\b"),
        "Removed 0.6.0 Flux.HoverOptions type",
        "Interact types moved out of Flux core into flux-primitives (`Interact.HoverOptions`).",
    ),
    (
        re.compile(r"\bFlux\.(?:getter|setter)\b"),
        "Removed 0.7.0 Flux.getter / Flux.setter API",
        "Read with node() and write with node:set(v), or use Flux.createSignal / Flux.createMemo for a getter and setter pair.",
    ),
    (
        re.compile(r"\bFlux\.retrack\b"),
        "Removed 0.6.0 Flux.retrack API",
        "Use callback-scoped Flux.untrack(function() ... end).",
    ),
    (
        re.compile(r"\bFlux\.untrack\s*\(\s*\)"),
        "Removed 0.6.0 imperative 0-arg Flux.untrack()",
        "Pass a callback instead: `Flux.untrack(function() ... end)`.",
    ),
    (
        re.compile(r"\bFlux\.Color\.(?:darken|desaturate|contrastText|spin|fromTemperature)\b"),
        "Removed 0.2.0 Flux.Color method",
        "Use Color.lighten(c, -amt), Color.saturate(c, -amt), Color.readable, or Color.rotateHue.",
    ),
    (
        re.compile(r"\bFlux\.Responsive\.(?:scaleFor|breakpointFor)\b"),
        "Removed Flux.Responsive helper",
        "Use Flux.Responsive.scaleOf or Flux.Responsive.breakpointOf.",
    ),
    (
        re.compile(r"\bFlux\.Color\.Oklab\.(?:fromHCL|toHCL|fromTemperature|darken|desaturate)\b"),
        "Removed 0.2.0 Flux.Color.Oklab method",
        "Use Color.Oklab.lighten(lab, -amt), saturate(lab, -amt), or rotateHue.",
    ),
    (
        re.compile(r"\bFlux\.Store\.destroy\b"),
        "Removed 0.2.0 Flux.Store.destroy()",
        "Use PascalCase Flux.Store.Destroy(proxy).",
    ),
    (
        re.compile(
            r"\bFluxPrimitives\.(?:Testing|Compat|Presence|Children|ClockSlot|Here|SelectionImage|SurfaceFade|Search|Transient|PathGuard|UserLookup|Fuzzy|DateMath|FrameBudget|Variants|Format|Secondary|ValueList)\b"
        ),
        "Removed/internal FluxPrimitives barrel export",
        "Use core `Flux.{Compat, presence, takeChildren, Clock.slot, here}`, `Overlay.group`, `Focus.{scope, within, roving, blankSelectionImage}`, `Pressable.secondary`, or `Controllable.{draft, list}` (see references/migration.md).",
    ),
    (
        re.compile(r"\bFluxPrimitives\.(?:OverlayGroup|Draft|FocusScope|FocusWithin|RovingFocus)\s*[.(:]"),
        "Removed FluxPrimitives module export",
        "Use `Overlay.group`, `Controllable.draft`, or `Focus.{scope, within, roving}` (`OverlayGroup`, `Draft`, `FocusScope`, `FocusWithin`, and `RovingFocus` remain exported only as types).",
    ),
    (
        re.compile(r"\bFluxInspect\.Testing\b"),
        "Internal-only FluxInspect.Testing export",
        "`Testing` is internal-only and not exported on the `FluxInspect` barrel.",
    ),
    (
        re.compile(r"\b(?:FluxPrimitives\.)?LayerHost\.(?:measure|scaleOf|track|sync|onSync)\b"),
        "Pruned 0.6.0 LayerHost geometry re-export",
        "Use `FluxPrimitives.Geometry.*` directly.",
    ),
    (
        re.compile(r"\b(?:FluxPrimitives\.)?Drag\.(?:SLOP|pointer|follow)\b"),
        "Pruned 0.6.0 Drag pointer re-export",
        "Use `FluxPrimitives.Pointer.{SLOP, isPrimary, follow}` directly.",
    ),
    (
        re.compile(
            r"\bFluxPrimitives\.(?:HotkeysOptions|HoverServices|LayerDisplayOverride|ValueListValue|ValueListOptions"
            r"|DateRange|DateValue|DateMode|DateDayState|DateParts|HighlightOptions|RelativeStyle"
            r"|DurationFormatOptions|DurationUnit|RelativeOptions|TimeOfDayOptions"
            r"|FrameBudgetCheckpoint|FrameBudgetJob|FrameBudgetOptions"
            r"|FuzzyTier|FuzzyMatch|FuzzyOptions"
            r"|UserInfo|UserLookupConfig|UserLookupBackend"
            r"|VariantStyle|VariantCompound|VariantSelection|VariantsDefinition)\b"
        ),
        "Removed/renamed 0.7.0 FluxPrimitives type export",
        "Use `FluxPrimitives.HotkeyOptions` or `FluxPrimitives.ListValue` / `ListOptions`, or remove pruned utility types (see references/migration.md).",
    ),
    (
        re.compile(r"\b(?:FluxPrimitives\.)?Drag\.FollowOptions\b"),
        "Removed 0.7.0 Drag pointer type export",
        "Use `FluxPrimitives.PointerFollowOptions` / `Pointer.FollowOptions` instead.",
    ),
    (
        re.compile(r"\b(?:FluxPrimitives\.)?Interact\.Services\b"),
        "Removed 0.7.0 Interact.Services type export",
        "Remove `Interact.Services` (service injection moved internal in 0.7.0; see references/migration.md).",
    ),
    (
        re.compile(
            r"\b(?:FluxPrimitives\.)?(?:FocusWithin\.pressed|Focus\.pressed|LayerHost\.(?:provideDisplay|currentDisplay|currentDisplaySource)|Hotkeys\.recorder|WindowManager\.minimized)\b"
        ),
        "Removed/internal FluxPrimitives member",
        "See references/migration.md for companion package migration details.",
    ),
    (
        re.compile(r"\b(?:FluxPrimitives\.)?Virtualizer\.mount\s*\("),
        "Renamed Virtualizer.mount() constructor",
        "Use `Virtualizer.new(scroller, options)` or `Virtualizer.each(scroller, items, options)`.",
    ),
    (
        re.compile(r"\b(?:FluxPrimitives\.)?Secondary\.on\s*\("),
        "Nonexistent Secondary.on() method",
        "Use `Pressable.secondary(target, { onSecondary = ... })`.",
    ),
    (
        re.compile(r"\b(?:FluxPrimitives\.)?Popper\.(?:place|attach)\s*\("),
        "Removed/nonexistent Popper method",
        "Use `Popper.compute(options)` or `Popper.new(anchor, element, options?)`.",
    ),
    (
        re.compile(r"\b(?:FluxPrimitives\.)?Overlay\.holdModal\s*\("),
        "Renamed Overlay.holdModal() helper",
        "Use `Overlay.modal(open, surface, options)` (positive `open` polarity).",
    ),
]


def _alt_pattern(names: set[str]) -> str:
    return "|".join(re.escape(v) for v in sorted(names))


_DIRECTIVE_REPLACEMENTS = {
    "ATTR": "Flux.attr(name, value) / Flux.attr({ ... })",
    "TAG": "Flux.tag(name, cond?) / Flux.tag({ ... })",
    "EVENT": "Flux.changed / Flux.changed.attr / Flux.changed.tag",
    "REF": "Flux.ref(target)",
    "CLEAN": "Flux.clean(...cleanables)",
}
_BRACKET_STR_KEY_RE = re.compile(r"(?:[{,;])\s*\[\s*(\"[^\"]*\"|'[^']*'|`[^`]*`)\s*\]\s*=(?!=)")
_LONG_BRACKET_LIT_RE = re.compile(r"^\[(=*)\[([\s\S]*)\]\1\]$")
_F001_DIRECTIVE_RE = re.compile(r"^(__?(ATTR|TAG|EVENT|REF|CLEAN))$")
_F003_PREFIX_KEY_RE = re.compile(r"^(?:__|_)attr_.+|^(?:__|_)tag_.+")
_F003_LISTENER_KEY_RE = re.compile(r"^_[A-Z][A-Za-z0-9_]*$")


def _decode_raw_string_literal(raw_lit: str) -> str | None:
    if len(raw_lit) >= 2 and raw_lit[0] in ('"', "'") and raw_lit[-1] == raw_lit[0]:
        if "\\" in raw_lit:
            return None
        return raw_lit[1:-1]
    if len(raw_lit) >= 2 and raw_lit[0] == "`" and raw_lit[-1] == "`":
        if "{" in raw_lit or "\\" in raw_lit:
            return None
        return raw_lit[1:-1]
    if m := _LONG_BRACKET_LIT_RE.match(raw_lit):
        val = m.group(2)
        return val[1:] if val.startswith("\n") else val
    return None


def _iter_flux_bracket_keys(ctx: _AuditContext) -> list[tuple[int, str]]:
    out: list[tuple[int, str]] = []
    for m in _BRACKET_STR_KEY_RE.finditer(ctx.masked):
        bracket_off = ctx.masked.find("[", m.start())
        if not _inside_direct_flux_prop(
            ctx.masked, bracket_off, ctx.flux_ranges, top_brace_only=True, allow_nested_defaults=True
        ):
            continue
        key = _decode_raw_string_literal(ctx.raw[m.start(1) : m.end(1)])
        if key is not None:
            out.append((m.start(1), key))
    return out


def _check_f001_f002(ctx: _AuditContext) -> None:
    for m in re.finditer(r"(?<![.\w:])(__?(ATTR|TAG|EVENT|REF|CLEAN))\s*=(?!=)", ctx.masked):
        key = m.group(1)
        kind = m.group(2)
        key_offset = m.start() + m.group(0).find(key)
        line_before = ctx.masked[ctx.masked.rfind("\n", 0, key_offset) + 1 : key_offset]
        if not re.search(r"\b(?:export\s+type|type|local|const)\b[^=\n;{(]*$", line_before):
            ctx.emit(
                key_offset,
                "error",
                "F001",
                f"Removed table directive key `{key}`",
                f"Replace with `{_DIRECTIVE_REPLACEMENTS[kind]}` at a numeric slot.",
            )

    for key_offset, key in _iter_flux_bracket_keys(ctx):
        if dm := _F001_DIRECTIVE_RE.match(key):
            kind = dm.group(2)
            ctx.emit(
                key_offset,
                "error",
                "F001",
                f"Removed table directive key `{key}`",
                f"Replace with `{_DIRECTIVE_REPLACEMENTS[kind]}` at a numeric slot.",
            )

    for pat, msg, hint in F002_PATTERNS:
        for m in pat.finditer(ctx.masked):
            ctx.emit(m.start(), "error", "F002", f"{msg}: `{m.group(0)}`", hint)

    for m in re.finditer(r"\b(?:(FluxPrimitives)\.)?(Overlay)\.insetSpace\b", ctx.masked):
        if m.group(1) or "style_overlay" not in ctx.scoped.kinds_at(m.group(2), m.start(2)):
            ctx.emit(
                m.start(),
                "error",
                "F002",
                f"Removed/internal FluxPrimitives member: `{m.group(0)}`",
                "See references/migration.md for companion package migration details.",
            )

    for kind, meth, msg_tpl, hint_tpl in (
        ("context", "consume", "Removed 0.2.0 Context:consume() call: `{full}`", "Use `ctx:get()`."),
        ("selector", "destroy", "Removed lowercase `{var}:destroy()` call", "Use PascalCase `{var}:Destroy()`."),
    ):
        names = ctx.scoped.names_with_kind(kind)
        if names:
            for m in re.finditer(rf"(?<![.\w:])({_alt_pattern(names)})\s*:\s*{meth}\s*\(", ctx.masked):
                if kind in ctx.scoped.kinds_at(m.group(1), m.start(1)):
                    ctx.emit(
                        m.start(),
                        "error",
                        "F002",
                        msg_tpl.format(full=m.group(0), var=m.group(1)),
                        hint_tpl.format(var=m.group(1)),
                    )

    for m in re.finditer(r"\bFlux\s*\(", ctx.masked):
        close_idx = _find_matching_paren(ctx.masked, m.end() - 1)
        if close_idx is not None:
            args = _split_top_args(ctx.masked[m.end() : close_idx])
            if len(args) == 2 and args[0].startswith("function") and args[1] == "true":
                ctx.emit(m.start(), "error", "F002", "Legacy 0.2.0 effect syntax `Flux(fn, true)`", "Replace with `Flux.effect(fn)`.")


_F001_KEYS = {"_ATTR", "_TAG", "_EVENT", "_REF", "_CLEAN"}
_PREFIX_PROP_ARG_RE = re.compile(r'^(?:"([^"]*)"|\'([^\']*)\'|`([^`{}]*)`)$')


def _emit_f003_prefix_key(ctx: _AuditContext, key_offset: int, key: str) -> None:
    if key.startswith("__attr_"):
        repl = "Flux.changed.attr(name, fn)"
    elif key.startswith("__tag_"):
        repl = "Flux.changed.tag(tag, fn)"
    elif key.startswith("_attr_"):
        repl = "Flux.attr(name, val)"
    else:
        repl = "Flux.tag(name, cond)"
    ctx.emit(
        key_offset,
        "error",
        "F003",
        f"Removed prefix key `{key}` in Flux.new / Flux.edit",
        f"Replace with `{repl}` at a numeric slot.",
    )


def _check_f003_f004(ctx: _AuditContext) -> None:
    for m in re.finditer(r"(?:^|[,{\s;])((?:__|_)attr_[A-Za-z_]\w*|(?:__|_)tag_[A-Za-z_]\w*)\s*=(?!=)", ctx.masked):
        key = m.group(1)
        key_offset = m.start() + m.group(0).find(key)
        if _inside_direct_flux_prop(
            ctx.masked, key_offset, ctx.flux_ranges, top_brace_only=True, allow_nested_defaults=True
        ):
            _emit_f003_prefix_key(ctx, key_offset, key)

    for m in re.finditer(r"(?:^|[,{\s;])(_[A-Z][A-Za-z0-9_]*)\s*=(?!=)", ctx.masked):
        key = m.group(1)
        if key in _F001_KEYS:
            continue
        key_offset = m.start() + m.group(0).find(key)
        if _inside_direct_flux_prop(
            ctx.masked, key_offset, ctx.flux_ranges, top_brace_only=True, allow_nested_defaults=True
        ):
            prop_name = key[1:]
            ctx.emit(
                key_offset,
                "error",
                "F003",
                f"Removed change-listener prefix key `{key}` in Flux.new / Flux.edit",
                f'Replace with `Flux.changed("{prop_name}", fn)` at a numeric slot.',
            )

    for key_offset, key in _iter_flux_bracket_keys(ctx):
        if _F003_PREFIX_KEY_RE.match(key):
            _emit_f003_prefix_key(ctx, key_offset, key)
        elif key not in _F001_KEYS and _F003_LISTENER_KEY_RE.match(key):
            prop_name = key[1:]
            ctx.emit(
                key_offset,
                "error",
                "F003",
                f"Removed change-listener prefix key `{key}` in Flux.new / Flux.edit",
                f'Replace with `Flux.changed("{prop_name}", fn)` at a numeric slot.',
            )

    for m in re.finditer(r"(?<![.\w:])Flux(?:\.property)?\s*\(", ctx.masked):
        open_idx = m.end() - 1
        close_idx = _find_matching_paren(ctx.masked, open_idx)
        if close_idx is None:
            continue
        arg_spans = _split_top_arg_spans(ctx.masked, open_idx + 1, close_idx)
        if len(arg_spans) != 2:
            continue
        a1_start, a1_end = arg_spans[1]
        masked_slice = ctx.masked[a1_start:a1_end]
        stripped_masked = masked_slice.strip()
        if not re.fullmatch(r'"\s*"|\'\s*\'|`\s*`', stripped_masked):
            continue
        lead_ws = len(masked_slice) - len(masked_slice.lstrip())
        lit_start = a1_start + lead_ws
        lit_end = lit_start + len(stripped_masked)
        lit_m = _PREFIX_PROP_ARG_RE.match(ctx.raw[lit_start:lit_end])
        if lit_m is None:
            continue
        lit = next(g for g in lit_m.groups() if g is not None)
        if lit.startswith("$") and len(lit) > 1:
            repl = f'Flux.attr(inst, "{lit[1:]}")'
        elif lit.startswith("_attr_") and len(lit) > 6:
            repl = f'Flux.attr(inst, "{lit[6:]}")'
        elif lit.startswith("#") and len(lit) > 1:
            repl = f'Flux.tag(inst, "{lit[1:]}")'
        elif lit.startswith("_tag_") and len(lit) > 5:
            repl = f'Flux.tag(inst, "{lit[5:]}")'
        else:
            continue
        call_name = "Flux.property" if ".property" in m.group(0) else "Flux"
        ctx.emit(
            m.start(),
            "error",
            "F003",
            f'Removed prefix string `"{lit}"` in `{call_name}(inst, ...)`',
            f"Replace with `{repl}`.",
        )

    for m in re.finditer(r"(?<![.\w:])Flux\.Sync\.([A-Za-z_]\w*)(\s*=(?!=))?", ctx.masked):
        key = m.group(1)
        if m.group(2) is not None:
            ctx.emit(
                m.start(),
                "error",
                "F004",
                f"Direct assignment to read-only `Flux.Sync.{key}` throws at runtime",
                f'Declare with `const sig = Flux.Sync("{key}", initial)`.',
            )
        elif key not in ("ready", "flush", "get"):
            ctx.emit(
                m.start(),
                "error",
                "F004",
                f"Removed 0.6.0 `Flux.Sync.{key}` auto-minting index lookup",
                f'Use `Flux.Sync("{key}", initial)` for writes or `Flux.Sync.get("{key}")` for read-only lookup.',
            )


def _check_f005_to_f007(ctx: _AuditContext) -> None:
    sync_names = ctx.scoped.names_with_kind("sync")
    if sync_names:
        for m in re.finditer(rf"(?<![.\w:])({_alt_pattern(sync_names)})\s*:\s*Destroy\s*\(", ctx.masked):
            kinds = ctx.scoped.kinds_at(m.group(1), m.start(1))
            if "sync_view" in kinds:
                ctx.emit(
                    m.start(),
                    "warning",
                    "F007",
                    f"Dynamic Sync lookups are read-only; `{m.group(1)}:Destroy()` throws at runtime",
                    "Write or clear through the typed handle from `Flux.Sync(key, initial)`.",
                )
            elif "sync" in kinds:
                ctx.emit(
                    m.start(),
                    "warning",
                    "F005",
                    f"Calling `{m.group(1)}:Destroy()` on a shared `SyncSignal` throws at runtime",
                    f"Use `{m.group(1)}:clear(player)` or `{m.group(1)}:of(player):Destroy()` instead.",
                )

    store_names = ctx.scoped.names_with_kind("store")
    if store_names:
        s_alt = _alt_pattern(store_names)
        for m in re.finditer(rf"\btable\.(insert|remove|clear|sort)\s*\(\s*((?:{s_alt})(?:\.[A-Za-z_]\w*)*)\b", ctx.masked):
            if "store" in ctx.scoped.kinds_at(m.group(2).split(".", 1)[0], m.start(2)):
                meth = m.group(1)
                hint = (
                    f"Use `Flux.Store.{meth}({m.group(2)}, ...)`."
                    if meth in ("insert", "remove")
                    else f"Use `Flux.Store.reconcile(...)` or `Flux.Store.remove` instead of `table.{meth}` on a store proxy."
                )
                ctx.emit(
                    m.start(),
                    "warning",
                    "F006",
                    f"`table.{meth}({m.group(2)}, ...)` bypasses `Flux.store` reactivity",
                    hint,
                )
        for m in re.finditer(rf"(?<![.\w:])(i?pairs)\s*\(\s*((?:{s_alt})(?:\.[A-Za-z_]\w*)*)\s*\)", ctx.masked):
            if "store" in ctx.scoped.kinds_at(m.group(2).split(".", 1)[0], m.start(2)):
                ctx.emit(
                    m.start(),
                    "warning",
                    "F006",
                    f"`{m.group(1)}({m.group(2)})` bypasses `Flux.store` proxy iteration",
                    f"Use generalized iteration `for k, v in {m.group(2)} do` instead.",
                )

    node_write = re.compile(r"\s*(?:\((?=\s*[^\s)])|:\s*(set|update|validate|clear|unreliable|of)\s*\()")

    dot_write = re.compile(r"\s*\.\s*(set|update)\s*\(")

    def check_write(start: int, end: int, kinds: frozenset[str]) -> None:
        dot = dot_write.match(ctx.masked, end)
        if dot:
            if "sync_view" in kinds:
                ctx.emit(
                    start,
                    "error",
                    "F007",
                    "Dynamic Sync lookups are read-only",
                    "Write through the typed handle from `Flux.Sync(key, initial)`.",
                )
                return
            if "signal" not in kinds:
                ctx.emit(
                    start,
                    "error",
                    "F007",
                    f"Read-only node has no .{dot.group(1)}() method",
                    "Read-only nodes accept zero-argument reads `node()` only.",
                )
                return
            close = _find_matching_paren(ctx.masked, dot.end() - 1)
            if close is None:
                return
            args = _split_top_args(ctx.masked[dot.end():close])
            # A dot call may supply self explicitly, even through multiple returns.
            first = args[0] if args else ""
            callback = _IDENT_RE.fullmatch(first) and "callback" in ctx.scoped.kinds_at(first, start)
            is_unpack = bool(re.match(r"^(?:table\.)?unpack\s*\(", first))
            single_value = len(args) == 1 and first != "..." and not is_unpack
            literal = re.fullmatch(r"nil|true|false|-?\d+(?:\.\d+)?|\" *\"|' *'", first)
            if not args or callback or literal or re.match(r"function\b", first) or (dot.group(1) == "set" and single_value):
                ctx.emit(
                    start,
                    "error",
                    "F007",
                    f"Missing signal receiver for .{dot.group(1)}()",
                    "Call the method with a colon. Use :set(value) or :update(fn).",
                )
            return
        write = node_write.match(ctx.masked, end)
        if not write:
            return
        if "sync_view" in kinds:
            ctx.emit(
                start,
                "error",
                "F007",
                "Dynamic Sync lookups are read-only",
                "Write through the typed handle from `Flux.Sync(key, initial)`.",
            )
        elif write.group(1) == "of" and "sync" in kinds:
            close = _find_matching_paren(ctx.masked, write.end() - 1)
            if close is not None:
                check_write(start, close + 1, frozenset({"signal", "node"}))
        elif not write.group(1):
            hint = (
                "Use `:set(value, force?)` for writes or `:update(fn)` for transforms."
                if "signal" in kinds
                else "Read-only nodes accept zero-argument reads `node()` only."
            )
            ctx.emit(
                start,
                "error",
                "F007",
                "Node calls accept no arguments",
                hint,
            )
        elif write.group(1) in ("set", "update") and "signal" not in kinds:
            ctx.emit(
                start,
                "error",
                "F007",
                f"Read-only node cannot be written with `:{write.group(1)}()`",
                "Use a writable `Flux.signal(initial)` or `Flux(value)` for mutable state.",
            )

    node_names = ctx.scoped.names_with_kind("node") | ctx.scoped.names_with_kind("signal")
    if node_names:
        for m in re.finditer(rf"(?<![.\w:])({_alt_pattern(node_names)})\b", ctx.masked):
            kinds = ctx.scoped.kinds_at(m.group(1), m.start())
            if "signal" in kinds or "node" in kinds:
                check_write(m.start(), m.end(), kinds)
    field_owners = ctx.scoped.names_with_fields()
    if field_owners:
        for m in re.finditer(rf"(?<![.\w:])({_alt_pattern(field_owners)})\s*\.\s*([A-Za-z_]\w*)\b", ctx.masked):
            fkinds = ctx.scoped.field_kinds_at(m.group(1), m.group(2), m.start())
            if "signal" in fkinds or "node" in fkinds:
                check_write(m.start(), m.end(), fkinds)
    for m in re.finditer(r"(?<![.\w:])Flux\.Sync(?:\.get)?\s*\(", ctx.masked):
        close = _find_matching_paren(ctx.masked, m.end() - 1)
        if close is not None:
            check_write(m.start(), close + 1, _classify_rhs_expr(ctx.masked[m.start():close + 1]))


def _strip_untracked_reads(expr: str) -> str:
    cleaned = re.sub(r"\b[A-Za-z_]\w*\s*:\s*peek\s*\(\s*\)", "", expr)
    while (rm := re.search(r"\bFlux\.raw\s*\(", cleaned)) is not None:
        end_p = _find_matching_paren(cleaned, rm.end() - 1)
        if end_p is None:
            break
        cleaned = cleaned[: rm.start()] + cleaned[end_p + 1 :]
    return cleaned


def _check_f008(ctx: _AuditContext) -> None:
    reactive_names = ctx.scoped.names_with_kind("reactive")
    if not (ctx.interps and reactive_names) or "F008" in ctx.ignored:
        return
    for interp in ctx.interps:
        if interp.line in ctx.suppressed_lines:
            continue
        window_start = max(0, interp.start - 80)
        prop_m = re.search(r"(?:^|[,{\s;])([A-Z]\w*)\s*=\s*$", ctx.masked[window_start : interp.start])
        if not prop_m or not _inside_direct_flux_prop(ctx.masked, window_start + prop_m.start(1), ctx.flux_ranges):
            continue
        for expr in _extract_interp_exprs(interp.raw):
            idents = set(re.findall(r"(?<![.\w:])([A-Za-z_]\w*)\b", _strip_untracked_reads(expr)))
            if any("reactive" in ctx.scoped.kinds_at(ident, interp.start) for ident in idents & reactive_names):
                ctx.findings.append(
                    Finding(
                        ctx.file_label,
                        interp.line,
                        interp.column,
                        "warning",
                        "F008",
                        f"Unwrapped reactive interpolation on property `{prop_m.group(1)}` evaluates once at mount",
                        f"Wrap in a getter: `{prop_m.group(1)} = function() return {interp.raw} end`.",
                    )
                )
                break


def _check_f009_f013(ctx: _AuditContext) -> None:
    for call_name, code, message, hint in (
        (
            r"Flux\.on",
            "F009",
            "Standalone `Flux.on(...)` discards its returned runner closure without subscribing",
            "Pass directly to `Flux.effect(Flux.on(...))` or `Flux.computed(Flux.on(...))`.",
        ),
        (
            r"Flux\.portal",
            "F013",
            "Standalone `Flux.portal(...)` discards its returned `Portal` descriptor without mounting",
            "Return it from `Flux.mount` or place it inside a `Flux.new` / `Flux.edit` children table.",
        ),
    ):
        for m in re.finditer(rf"(?:^|[;\n]|\b(?:then|do|else)\b)\s*({call_name}\s*\()", ctx.masked):
            if not _is_expression_position(ctx.masked, m.start(1)):
                ctx.emit(m.start(1), "warning", code, message, hint)


def _check_f010(ctx: _AuditContext) -> None:
    for m in re.finditer(r"\bCoreGui\.hide\s*(\(\s*\{|\{)", ctx.masked):
        brace_idx = ctx.masked.find("{", m.start(1))
        close_idx = _find_matching_delim(ctx.masked, brace_idx, "{", "}") if brace_idx != -1 else None
        if close_idx is None:
            continue
        inner = ctx.masked[brace_idx + 1 : close_idx]
        for rb in re.finditer(r"(?:^|[,;\s])(resetButton\s*=\s*false\b)", inner):
            prefix = inner[: rb.start(1)]
            if prefix.count("{") == prefix.count("}") and prefix.count("(") == prefix.count(")"):
                ctx.emit(
                    brace_idx + 1 + rb.start(1),
                    "warning",
                    "F010",
                    "`CoreGui.hide({ resetButton = false })` no longer hides the reset button in 0.6.0 (`true` = hide)",
                    "Pass `resetButton = true` to hide the reset button, or omit `resetButton` to leave it unchanged.",
                )


def _check_f011_f014(ctx: _AuditContext) -> None:
    specs = (
        (
            "clock_slot",
            r"\s*\.\s*(defer|delay|cancel|active|Destroy)\s*\(",
            "error",
            "F011",
            "`{v}.{m}(...)` omits `self` on a colon-called `ClockSlot` method",
            "Use colon syntax `{v}:{m}(...)`.",
        ),
        (
            "destroyable",
            r"\s*([.:])\s*destroy\s*\(",
            "warning",
            "F014",
            "Legacy `{v}{m}destroy()` on a Flux handle",
            "Use PascalCase `{v}:Destroy()` (`Flux.Cleanable`).",
        ),
    )
    for kind, suffix_pat, severity, code, msg_tpl, hint_tpl in specs:
        names = ctx.scoped.names_with_kind(kind)
        if not names:
            continue
        for m in re.finditer(rf"(?<![.\w:])({_alt_pattern(names)}){suffix_pat}", ctx.masked):
            if kind in ctx.scoped.kinds_at(m.group(1), m.start(1)):
                ctx.emit(
                    m.start(),
                    severity,
                    code,
                    msg_tpl.format(v=m.group(1), m=m.group(2)),
                    hint_tpl.format(v=m.group(1), m=m.group(2)),
                )


def _check_f016(ctx: _AuditContext) -> None:
    handles_names = ctx.scoped.names_with_kind("handles")
    if not handles_names:
        return
    h_alt = _alt_pattern(handles_names)
    for pat, msg_tpl, hint_tpl in (
        (rf"(?<![.\w:])next\s*\(\s*({h_alt})\s*\)", "`next({v})` sees an empty proxy table on `Handles.new()`", "Use `Handles.isEmpty({v})` instead."),
        (rf"\btable\.clear\s*\(\s*({h_alt})\s*\)", "`table.clear({v})` bypasses `Handles.new()` proxy cleanup", "Use `Handles.clear({v})` instead."),
    ):
        for m in re.finditer(pat, ctx.masked):
            if "handles" in ctx.scoped.kinds_at(m.group(1), m.start(1)):
                ctx.emit(m.start(), "warning", "F016", msg_tpl.format(v=m.group(1)), hint_tpl.format(v=m.group(1)))


def _has_dict_table_key(table_body: str) -> bool:
    for _rel, entry in _top_level_table_entries(table_body):
        if re.match(r"^[A-Za-z_]\w*\s*=(?!=)", entry):
            return True
        if re.match(r"^\[[^\]]+\]\s*=(?!=)", entry) and not re.match(r"^\[\s*\d+\s*\]\s*=", entry):
            return True
    return False


def _check_f012(ctx: _AuditContext) -> None:
    for m in re.finditer(r"(?<![.\w:])Flux\.on\s*\(", ctx.masked):
        close_p = _find_matching_paren(ctx.masked, m.end() - 1)
        if close_p is None:
            continue
        args = _split_top_args(ctx.masked[m.end() : close_p])
        if not args or not (args[0].startswith("{") and args[0].endswith("}")) or not _has_dict_table_key(args[0][1:-1]):
            continue
        if len(args) >= 2 and (fn_m := re.match(r"^function\s*\(\s*([A-Za-z_]\w*)", args[1])) is not None:
            if re.search(rf"\b{re.escape(fn_m.group(1))}\.[A-Za-z_]\w*\s*:\s*(?:get|peek)\s*\(", args[1]):
                continue
        ctx.emit(
            m.start(),
            "warning",
            "F012",
            "`Flux.on({ key = dep, ... }, fn)` does not subscribe to dictionary keys",
            "Pass a single dependency or an integer-keyed array `{ sigA, sigB }`.",
        )


def _check_f015(ctx: _AuditContext) -> None:
    for m in re.finditer(r"\b(?:FluxPrimitives\.)?Virtualizer\.(new|each)\s*\(", ctx.masked):
        method = m.group(1)
        opts_idx = 2 if method == "each" else 1
        close_p = _find_matching_paren(ctx.masked, m.end() - 1)
        if close_p is None:
            continue
        args = _split_top_args(ctx.masked[m.end() : close_p])
        if len(args) <= opts_idx or not (args[opts_idx].startswith("{") and args[opts_idx].endswith("}")):
            continue
        opts_arg = args[opts_idx]
        opts_pos = ctx.masked.find(opts_arg, m.end(), close_p)
        base = m.start() if opts_pos == -1 else opts_pos + 1
        size_entry: tuple[int, str] | None = None
        row_entry: tuple[int, str] | None = None
        for rel, entry in _top_level_table_entries(opts_arg[1:-1]):
            if re.match(r"^size\s*=(?!=)", entry):
                size_entry = (base + rel, entry)
            elif re.match(r"^rowSize\s*=(?!=)", entry):
                row_entry = (base + rel, entry)
        if size_entry is not None and row_entry is not None:
            ctx.emit(
                row_entry[0],
                "error",
                "F015",
                f"`Virtualizer.{method}` cannot specify both `size` and `rowSize`",
                "Pass `size` for O(1) uniform row height OR `rowSize` for O(N) per-row height.",
            )
        elif size_entry is not None:
            fn_m = re.match(r"^function\s*\(([^)]*)\)", size_entry[1].split("=", 1)[1].strip())
            if fn_m and fn_m.group(1).strip():
                ctx.emit(
                    size_entry[0],
                    "error",
                    "F015",
                    f"`Virtualizer.{method}` `size` callback takes 0 arguments (uniform height); per-row callbacks throw",
                    "Move `function(row) ... end` to `rowSize = ...`.",
                )


def _check_f017(ctx: _AuditContext) -> None:
    for m in re.finditer(r"(?<![.\w:])Flux(?:\.(?:computed|effect|createMemo|createEffect))?\s*\(", ctx.masked):
        close_p = _find_matching_paren(ctx.masked, m.end() - 1)
        if close_p is None:
            continue
        fn_m = re.match(r"\s*function\s*\(", ctx.masked[m.end() : close_p])
        if not fn_m:
            continue
        param_close = _find_matching_paren(ctx.masked, m.end() + fn_m.end() - 1)
        if param_close is None or param_close >= close_p:
            continue
        for r_start, r_end in _top_level_tracked_body_ranges(ctx.masked, param_close + 1, close_p):
            for sa in re.finditer(r"\.searchAsync\s*\(", ctx.masked[r_start:r_end]):
                ctx.emit(
                    r_start + sa.start(),
                    "warning",
                    "F017",
                    "`InstanceTree.searchAsync()` throws inside a tracked `computed` or `effect`",
                    "Use synchronous `.search(query)` inside reactive computations, or run `.searchAsync` in `Flux.untrack(function() task.spawn(...) end)` or `task.defer`.",
                )


def _is_reactive_value_var(ctx: _AuditContext, name: str, offset: int) -> bool:
    kinds = ctx.scoped.kinds_at(name, offset)
    return "reactive" in kinds and "store" not in kinds and "selector" not in kinds


def _check_f018_to_f021(ctx: _AuditContext) -> None:
    # F018: Flux.own(...) inside a function body
    for m in re.finditer(r"(?<![.\w:])Flux\.own\s*\(", ctx.masked):
        if ctx.scoped.inside_function(m.start()):
            ctx.emit(
                m.start(),
                "warning",
                "F018",
                "`Flux.own(...)` allocated inside a function body busts schema caching on every call",
                "Hoist `const OWN = Flux.own({ ... })` to module scope.",
            )

    reactive_names = ctx.scoped.names_with_kind("reactive")
    if reactive_names:
        r_alt = _alt_pattern(reactive_names)
        # F019: Pointless getter wrapping a bare reactive node on a Flux property
        wrap_re = re.compile(
            rf"(?:^|[,{{\s;])([A-Z]\w*)\s*=\s*function\s*\(\s*\)(?:\s*:\s*[^)\n]+)?\s+return\s+({r_alt})(?:\s*\(\s*\)|\s*:\s*get\s*\(\s*\))\s+end\b"
        )
        for m in wrap_re.finditer(ctx.masked):
            prop_off = m.start(1)
            var_name = m.group(2)
            if _inside_direct_flux_prop(
                ctx.masked, prop_off, ctx.flux_ranges, top_brace_only=True, allow_nested_defaults=True
            ) and _is_reactive_value_var(ctx, var_name, m.start(2)):
                kinds = ctx.scoped.kinds_at(var_name, m.start(2))
                hint = (
                    f"Pass `{m.group(1)} = {var_name}` directly to skip the extra wrapper closure."
                    if "getter_fn" in kinds
                    else f"Pass `{m.group(1)} = {var_name}` directly (`Bind.to` subscribes without an effect)."
                )
                ctx.emit(
                    prop_off,
                    "warning",
                    "F019",
                    f"Redundant getter wrapper on `{m.group(1)}` creates an extra closure and `Bind.toFn` effect",
                    hint,
                )

        # F020: Direct reactive node comparison against a primitive literal
        lit_pat = r"""(?:-?\d+(?:\.\d+)?|"[^"]*"|'[^']*'|`[^`]*`|\btrue\b|\bfalse\b)"""
        cmp_op = r"(?:==|~=|<=|>=|<|>)"
        for pat, var_grp in (
            (rf"(?<![.\w:])({r_alt})\s*({cmp_op})\s*({lit_pat})(?![\w(])", 1),
            (rf"(?<![.\w:])({lit_pat})\s*({cmp_op})\s*({r_alt})(?![\w(:.\[\]])", 3),
        ):
            for m in re.finditer(pat, ctx.masked):
                var_name = m.group(var_grp)
                var_off = m.start(var_grp)
                if _is_reactive_value_var(ctx, var_name, var_off):
                    ctx.emit(
                        m.start(),
                        "error",
                        "F020",
                        f"Comparing reactive node `{var_name}` directly with `{m.group(2)}` compares the node instead of its value",
                        f"Read the value first: `{var_name}() {m.group(2)} ...`.",
                    )

    # F021: Unannotated Flux.signal(nil) / Flux.createSignal(nil) under --!strict
    if ctx.is_strict:
        for m in re.finditer(r"(?<![.\w:])Flux\.(signal|createSignal)\s*\(\s*nil\s*\)", ctx.masked):
            kind_fn = m.group(1)
            line_start = ctx.masked.rfind("\n", 0, m.start()) + 1
            before = ctx.masked[line_start : m.start()]
            # Allow explicit LHS type annotation such as `const ref: Flux.State<Frame?> = Flux.signal(nil)`
            if re.search(r"\b(?:local|const)\s+[A-Za-z_]\w*\s*:\s*[^=\n]+=\s*$", before):
                continue
            if kind_fn == "createSignal" and re.search(
                r"\b(?:local|const)\s+[A-Za-z_]\w*(?:\s*:\s*[^,=\n]+)?\s*,\s*[A-Za-z_]\w*\s*:\s*[^=\n]+=\s*$",
                before,
            ):
                continue
            ctx.emit(
                m.start(),
                "warning",
                "F021",
                f"Unannotated `Flux.{kind_fn}(nil)` infers a `nil`-only type under `--!strict`",
                f"Cast the initial value explicitly, e.g. `Flux.{kind_fn}(nil :: TextBox?)`.",
            )


def _iter_fn_arg_body(masked: str, open_paren: int, arg_index: int) -> tuple[int, int] | None:
    """Return `(body_start, body_end)` for the `arg_index`-th 0-based `function(...) ... end` arg."""
    close_p = _find_matching_paren(masked, open_paren)
    if close_p is None:
        return None
    inner = masked[open_paren + 1 : close_p]
    depths = [0, 0, 0]
    cur_idx = 0
    seg_start = 0
    seg_end = len(inner)
    for i, ch in enumerate(inner):
        if ch == "," and depths == [0, 0, 0]:
            if cur_idx == arg_index:
                seg_end = i
                break
            cur_idx += 1
            seg_start = i + 1
        else:
            _step_delims(ch, depths)
    if cur_idx != arg_index:
        return None
    abs_start = open_paren + 1 + seg_start
    abs_end = open_paren + 1 + seg_end
    fn_m = re.match(r"\s*function\s*\(", masked[abs_start:abs_end])
    if not fn_m:
        return None
    param_close = _find_matching_paren(masked, abs_start + fn_m.end() - 1)
    if param_close is None or param_close >= abs_end:
        return None
    return param_close + 1, abs_end


_EVENT_HANDLER_KEYS = frozenset({
    "Activated",
    "MouseButton1Click",
    "MouseButton2Click",
    "MouseButton1Down",
    "MouseButton1Up",
    "MouseButton2Down",
    "MouseButton2Up",
    "MouseEnter",
    "MouseLeave",
    "MouseMoved",
    "MouseWheelForward",
    "MouseWheelBackward",
    "InputBegan",
    "InputEnded",
    "InputChanged",
    "FocusLost",
    "Focused",
    "SelectionGained",
    "SelectionLost",
    "TouchTap",
    "TouchLongPress",
    "Changed",
    "ChildAdded",
    "ChildRemoved",
    "Destroying",
    "AncestryChanged",
    "onPress",
    "onLongPress",
    "onClick",
    "onDismiss",
    "onChange",
    "onSecondary",
    "onStart",
    "onEnd",
    "onStep",
})


_UNTRACKED_CALLBACK_CALL_RE = re.compile(
    r"(?<![.\w:])Flux\.(?:changed(?:\.(?:attr|tag))?|ref|listen)\s*([({])"
)


def _inside_event_callback(masked: str, m_start: int, offset: int) -> bool:
    """True if `offset` sits inside a callback assigned to a known untracked event key or listener call within `[m_start, offset]`."""
    call_ranges: list[tuple[int, int]] = []
    for cm in _UNTRACKED_CALLBACK_CALL_RE.finditer(masked, m_start, offset):
        open_ch = cm.group(1)
        close_ch = ")" if open_ch == "(" else "}"
        open_idx = cm.end() - 1
        close_idx = _find_matching_delim(masked, open_idx, open_ch, close_ch)
        if close_idx is not None and close_idx >= offset:
            call_ranges.append((open_idx, close_idx))

    tokens = list(_FULL_TOK_RE.finditer(masked, m_start, offset))
    fn_stack: list[bool] = []
    block_stack: list[str] = []
    prev_tok = ""
    i = 0
    while i < len(tokens):
        tok = tokens[i].group(0)
        if prev_tok not in (".", ":"):
            if tok == "function":
                fn_pos = tokens[i].start()
                is_event = (
                    (i >= 2 and tokens[i - 1].group(0) == "=" and tokens[i - 2].group(0) in _EVENT_HANDLER_KEYS)
                    or any(start < fn_pos < end for start, end in call_ranges)
                )
                fn_stack.append(is_event)
                block_stack.append("fn")
            elif tok in ("do", "repeat"):
                block_stack.append(tok)
            elif tok == "if" and prev_tok not in _EXPR_CONT and prev_tok not in ("(", "{", "[", "then", "else"):
                block_stack.append("if")
            elif tok in ("end", "until") and block_stack:
                closed = block_stack.pop()
                if closed == "fn" and fn_stack:
                    fn_stack.pop()
        prev_tok = tok
        i += 1
    return any(fn_stack)


def _iter_flux_on_fn_body(masked: str, open_paren: int) -> tuple[int, int] | None:
    """If arg 0 of `Flux.effect(...)` / `Flux.computed(...)` is `Flux.on(deps, fn)`, return `fn`'s body span."""
    close_p = _find_matching_paren(masked, open_paren)
    if close_p is None:
        return None
    arg0 = masked[open_paren + 1 : close_p]
    on_m = re.match(r"\s*Flux\.on\s*\(", arg0)
    if not on_m:
        return None
    return _iter_fn_arg_body(masked, open_paren + 1 + on_m.end() - 1, 1)


def _check_f022_to_f027(ctx: _AuditContext) -> None:
    # F022: Direct yield inside computed/effect/createMemo/createEffect or Flux.Sync validator
    yield_re = re.compile(r"(?:\btask\.wait|\bFlux\.Clock\.wait|\bcoroutine\.yield|:\s*Wait|(?<![.\w:])wait)\s*\(")
    sync_bodies: list[tuple[int, int, str]] = []
    effect_bodies: list[tuple[int, int, str]] = []
    for m in re.finditer(r"(?<![.\w:])Flux(?:\.(computed|effect|createMemo|createEffect|batch))?\s*\(", ctx.masked):
        fn_name = m.group(1)
        if fn_name == "createEffect" and not ctx.scoped.inside_function(m.start()):
            ctx.emit(
                m.start(),
                "warning",
                "F027",
                "Module-level Flux.createEffect has no visible owner and returns no disposal handle",
                "Create it inside Flux.scope and destroy the scope when the work ends.",
            )
        span = _iter_fn_arg_body(ctx.masked, m.end() - 1, 0)
        if span is None and fn_name in (None, "computed", "effect"):
            span = _iter_flux_on_fn_body(ctx.masked, m.end() - 1)
        if span is not None:
            owner_label = "`Flux(fn)`" if fn_name is None else f"`Flux.{fn_name}`"
            sync_bodies.append((span[0], span[1], owner_label))
            if fn_name in ("effect", "createEffect"):
                effect_bodies.append((span[0], span[1], owner_label))

    sync_names = ctx.scoped.names_with_kind("sync")
    for m in re.finditer(r":\s*validate\s*\(", ctx.masked):
        prefix = ctx.masked[max(0, m.start() - 120) : m.start()].rstrip()
        is_sync_recv = bool(re.search(r"Flux\.Sync(?:\.get)?\s*\([^)]*\)\s*(?::\s*\w+\s*\([^)]*\)\s*)*$", prefix))
        if not is_sync_recv and sync_names:
            ident_m = re.search(r"([A-Za-z_]\w*)\s*$", prefix)
            if ident_m and ident_m.group(1) in sync_names:
                is_sync_recv = "sync" in ctx.scoped.kinds_at(ident_m.group(1), m.start() - len(ident_m.group(0)))
        if not is_sync_recv:
            continue
        span = _iter_fn_arg_body(ctx.masked, m.end() - 1, 0)
        if span is not None:
            sync_bodies.append((span[0], span[1], "`Flux.Sync` validator"))
    for m in re.finditer(r"(?<![.\w:])Flux\.Sync\s*\(", ctx.masked):
        span = _iter_fn_arg_body(ctx.masked, m.end() - 1, 2)
        if span is not None:
            sync_bodies.append((span[0], span[1], "`Flux.Sync` validator"))
    signal_write = re.compile(r"(?<![.\w:])([A-Za-z_]\w*)\s*(:\s*(?:set|update)\s*)?\(")
    field_owners = ctx.scoped.names_with_fields()
    field_write = (
        re.compile(rf"(?<![.\w:])({_alt_pattern(field_owners)})\s*\.\s*([A-Za-z_]\w*)\s*:\s*(?:set|update)\s*\(")
        if field_owners
        else None
    )
    for b_start, b_end, owner_label in sync_bodies:
        for r_start, r_end in _top_level_tracked_body_ranges(ctx.masked, b_start, b_end):
            if owner_label in ("`Flux.computed`", "`Flux.createMemo`", "`Flux(fn)`"):
                for write in signal_write.finditer(ctx.masked, r_start, r_end):
                    kind = "signal" if write.group(2) else "setter"
                    if kind in ctx.scoped.kinds_at(write.group(1), write.start()):
                        ctx.emit(
                            write.start(),
                            "warning",
                            "F026",
                            f"Writing {write.group(1)} inside {owner_label} can trigger another evaluation",
                            "Return the derived value. Move side effects to an event handler or an owned effect.",
                        )
                if field_write is not None:
                    for fw in field_write.finditer(ctx.masked, r_start, r_end):
                        if "signal" in ctx.scoped.field_kinds_at(fw.group(1), fw.group(2), fw.start()):
                            ctx.emit(
                                fw.start(),
                                "warning",
                                "F026",
                                f"Writing {fw.group(1)}.{fw.group(2)} inside {owner_label} can trigger another evaluation",
                                "Return the derived value. Move side effects to an event handler or an owned effect.",
                            )
            for ym in yield_re.finditer(ctx.masked[r_start:r_end]):
                ctx.emit(
                    r_start + ym.start(),
                    "warning",
                    "F022",
                    f"A yield inside {owner_label} errors at that line, or rejects the write in a Sync validator",
                    "Use `Flux.async`, `Flux.listen`, or run async work inside `Flux.untrack(function() task.spawn(...) end)`.",
                )

    # F025: Returning a cleanup function from Flux.effect / Flux.createEffect (silently ignored)
    ret_tail_re = re.compile(r"\breturn\s*$")
    for b_start, b_end, owner_label in effect_bodies:
        for r_start, r_end in _top_level_tracked_body_ranges(ctx.masked, b_start, b_end):
            tail_m = ret_tail_re.search(ctx.masked[r_start:r_end])
            if tail_m and re.match(r"function\s*\(", ctx.masked[r_end:b_end]):
                ctx.emit(
                    r_start + tail_m.start(),
                    "warning",
                    "F025",
                    f"Returning a function from {owner_label} does not register cleanup and silently leaks",
                    "Register teardown via `Flux.cleanup(function() ... end)` inside the effect instead.",
                )

    # F023: O(N) outer-signal equality comparison inside Flux.forKey / forValue / forIndex mapper
    reactive_names = ctx.scoped.names_with_kind("reactive")
    if reactive_names:
        r_alt = _alt_pattern(reactive_names)
        sel_re = re.compile(
            rf"(?<![.\w:])({r_alt})\s*\(\s*\)\s*(==|~=)\s*([^\s,;)\]]+)|([^\s,;(\[]+)\s*(==|~=)\s*({r_alt})\s*\(\s*\)"
        )
        num_lit_re = re.compile(r"^-?\d+(?:\.\d+)?$")
        for m in re.finditer(r"(?<![.\w:])Flux\.(forKey|forValue|forIndex)\s*\(", ctx.masked):
            mapper_arg = 2 if m.group(1) == "forKey" else 1
            span = _iter_fn_arg_body(ctx.masked, m.end() - 1, mapper_arg)
            if span is None:
                continue
            m_start, m_end = span
            for cm in sel_re.finditer(ctx.masked, m_start, m_end):
                var_name = cm.group(1) or cm.group(6)
                var_off = cm.start(1) if cm.group(1) else cm.start(6)
                other = (cm.group(3) or cm.group(4) or "").strip()
                if (
                    other in ("nil", "true", "false")
                    or other.startswith(('"', "'", "`"))
                    or other.endswith(('"', "'", "`"))
                    or num_lit_re.match(other)
                ):
                    continue
                if _inside_event_callback(ctx.masked, m_start, cm.start()):
                    continue
                if not _is_reactive_value_var(ctx, var_name, var_off):
                    continue
                decl_off = ctx.scoped.decl_offset_at(var_name, var_off)
                if decl_off is not None and decl_off < m_start:
                    ctx.emit(
                        cm.start(),
                        "warning",
                        "F023",
                        f"`{var_name}() {cm.group(2) or cm.group(5)} ...` inside `Flux.{m.group(1)}` wakes all N rows on every change (O(N))",
                        f"Hoist `const isSelected = Flux.selector({var_name})` outside `Flux.{m.group(1)}` for O(1) selection.",
                    )

    # F024: Redundant 2-arg boolean Flux.pick(function() return <bool cmp> end, "Tag") inside Flux.tag(...)
    bool_fn_re = re.compile(r"^function\s*\(\s*\)(?:\s*:\s*boolean)?\s+return\b([\s\S]+?)\bend$")
    cmp_expr_re = re.compile(r"(?:==|~=|<=|>=|<|>)")
    pure_not_re = re.compile(r"^\s*not\b")
    logic_comb_re = re.compile(r"\b(?:and|or)\b")
    lit_tag_re = re.compile(r"""^["']([A-Za-z_][A-Za-z0-9_]*)["']$""")
    pick_re = re.compile(r"(?<![.\w:])Flux\.pick\s*\(")
    for tm in re.finditer(r"(?<![.\w:])Flux\.tag\s*([({])", ctx.masked):
        open_ch = tm.group(1)
        close_ch = ")" if open_ch == "(" else "}"
        open_idx = tm.end() - 1
        close_idx = _find_matching_delim(ctx.masked, open_idx, open_ch, close_ch)
        if close_idx is None or not _inside_direct_flux_prop(
            ctx.masked, tm.start(), ctx.flux_ranges, top_brace_only=True, allow_nested_defaults=True
        ):
            continue
        for pm in pick_re.finditer(ctx.masked, open_idx + 1, close_idx):
            p_close = _find_matching_paren(ctx.masked, pm.end() - 1)
            if p_close is None or p_close > close_idx:
                continue
            arg_spans = _split_top_arg_spans(ctx.masked, pm.end(), p_close)
            if len(arg_spans) != 2:
                continue
            arg0_masked = ctx.masked[arg_spans[0][0] : arg_spans[0][1]].strip()
            arg0_raw = ctx.raw[arg_spans[0][0] : arg_spans[0][1]].strip()
            arg1_raw = ctx.raw[arg_spans[1][0] : arg_spans[1][1]].strip()
            tag_m = lit_tag_re.match(arg1_raw)
            fn_m = bool_fn_re.match(arg0_masked)
            if tag_m and fn_m:
                body_expr = fn_m.group(1)
                is_bool_expr = bool(cmp_expr_re.search(body_expr)) or (
                    bool(pure_not_re.match(body_expr)) and not logic_comb_re.search(body_expr)
                )
                if not is_bool_expr:
                    continue
                tag_name = tag_m.group(1)
                ctx.emit(
                    pm.start(),
                    "warning",
                    "F024",
                    f"`Flux.pick(..., \"{tag_name}\")` inside `Flux.tag` allocates an extra computed and per-update tag-set diff table",
                    f'Use a named boolean directive `Flux.tag("{tag_name}", {arg0_raw})` instead.',
                )


def audit_source(file_label: str, src: str, ignore: set[str] | None = None) -> list[Finding]:
    ignored = ignore or set()
    masked, interps, is_strict = strip_luau_comments_and_strings(src)
    line_starts = _compute_line_starts(src)
    findings: list[Finding] = []
    suppressed_lines = {
        idx
        for idx, raw_line in enumerate(src.splitlines(), start=1)
        if re.search(r"--\s*(?:expect-error|flux-audit-ignore)\b", raw_line)
    }

    def emit(offset: int, severity: str, code: str, message: str, hint: str) -> None:
        if code in ignored:
            return
        ln, col = _offset_to_line_col(line_starts, offset)
        if ln not in suppressed_lines:
            findings.append(Finding(file_label, ln, col, severity, code, message, hint))

    ctx = _AuditContext(
        file_label=file_label,
        raw=src,
        masked=masked,
        interps=interps,
        is_strict=is_strict,
        flux_ranges=_flux_table_ranges(masked),
        scoped=_build_scoped_bindings(masked, src),
        ignored=ignored,
        suppressed_lines=suppressed_lines,
        emit=emit,
        findings=findings,
    )
    for check in (
        _check_f001_f002,
        _check_f003_f004,
        _check_f005_to_f007,
        _check_f008,
        _check_f009_f013,
        _check_f010,
        _check_f011_f014,
        _check_f012,
        _check_f015,
        _check_f016,
        _check_f017,
        _check_f018_to_f021,
        _check_f022_to_f027,
    ):
        check(ctx)

    findings.sort(key=lambda f: (f.line, f.column, f.code))
    return findings


def collect_luau_files(targets: list[Path]) -> tuple[list[Path], list[Path]]:
    files: list[Path] = []
    missing: list[Path] = []
    for target in targets:
        if target.is_file():
            files.append(target)
        elif target.is_dir():
            for path in sorted(target.rglob("*.luau")):
                if not any(part in SKIP_DIRS for part in path.relative_to(target).parts):
                    files.append(path)
        else:
            missing.append(target)
    return files, missing


def _print_rule_catalog(as_json: bool) -> None:
    if as_json:
        print(json.dumps([{"code": c, "severity": s, "description": d} for c, s, d in RULE_CATALOG], indent=2))
        return
    for code, sev, desc in RULE_CATALOG:
        print(f"{code} [{sev:7s}] {desc}")


def _emit_audit_output(files: list[Path], findings: list[Finding], error_count: int, warning_count: int, as_json: bool) -> None:
    if as_json:
        print(
            json.dumps(
                {
                    "files_scanned": len(files),
                    "errors": error_count,
                    "warnings": warning_count,
                    "findings": [asdict(f) for f in findings],
                },
                indent=2,
            )
        )
        return
    for f in findings:
        print(f"{f.file}:{f.line}:{f.column}: {f.severity}[{f.code}] {f.message} -> {f.hint}")
    print(f"Scanned {len(files)} file(s): {error_count} error(s), {warning_count} warning(s).")


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Static audit and migration scanner for Flux 0.7.0 Luau files")
    parser.add_argument("paths", nargs="*", type=Path, help="Luau files or directories to scan")
    parser.add_argument("--json", action="store_true", help="Emit JSON output")
    parser.add_argument("--list-rules", action="store_true", help="Print all diagnostic rule codes and exit")
    parser.add_argument("--ignore", default="", help="Comma-separated diagnostic codes to skip (e.g. F007,F008)")
    parser.add_argument(
        "--fail-on",
        choices=("error", "warning", "never"),
        default="error",
        help="Minimum severity causing a non-zero exit code (default: error)",
    )
    args = parser.parse_args(argv)

    if args.list_rules:
        _print_rule_catalog(args.json)
        return 0
    if not args.paths:
        parser.error("the following arguments are required: paths (unless --list-rules is passed)")

    ignore = {c.strip() for c in args.ignore.split(",") if c.strip()}
    files, missing = collect_luau_files(args.paths)
    if missing:
        for p in missing:
            print(f"error: path not found: {p}", file=sys.stderr)
        return 2

    all_findings: list[Finding] = []
    for fpath in files:
        all_findings.extend(audit_source(str(fpath), fpath.read_text(encoding="utf-8", errors="replace"), ignore=ignore))

    error_count = sum(1 for f in all_findings if f.severity == "error")
    warning_count = sum(1 for f in all_findings if f.severity == "warning")
    _emit_audit_output(files, all_findings, error_count, warning_count, args.json)

    if args.fail_on == "warning" and (error_count + warning_count) > 0:
        return 1
    if args.fail_on == "error" and error_count > 0:
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
