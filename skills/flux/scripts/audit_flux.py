#!/usr/bin/env python3
"""Static reviewer and migration scanner for Flux 0.6.0+ Luau codebases."""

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
    ("F002", "error", "Removed 0.2.0-0.5.x core or companion API / wrong companion constructor"),
    ("F003", "warning", "Removed prefix key (_attr_*/_tag_*/__attr_*/__tag_*) in Flux.new / Flux.edit"),
    ("F004", "error", "Assignment to frozen Flux.Sync namespace or removed __index auto-minting"),
    ("F005", "warning", "Calling :Destroy() on a shared SyncSignal (throws at runtime)"),
    ("F006", "warning", "Raw table.* or pairs/ipairs on a Flux.store proxy"),
    ("F007", "warning", "Standalone sig(nil) statement (performs a read, not a write)"),
    ("F008", "warning", "Unwrapped reactive string interpolation on a Flux.new / Flux.edit property"),
    ("F009", "warning", "Standalone discarded Flux.on(...) statement"),
    ("F010", "warning", "CoreGui.hide({ resetButton = false }) 0.5.x polarity inversion"),
    ("F011", "error", "Colon method call on Flux.ClockSlot (only :Destroy() takes self)"),
    ("F012", "warning", "Dictionary table passed as deps to Flux.on (silently never subscribes)"),
    ("F013", "warning", "Standalone discarded Flux.portal(...) statement (mounts nothing)"),
    ("F014", "warning", "Legacy .destroy() / :destroy() on ClockSlot or companion handle (use :Destroy())"),
    ("F015", "error", "Invalid Virtualizer.mount size/rowSize configuration"),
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

    def bind(self, name: str, offset: int, kinds: frozenset[str]) -> None:
        self.bindings.setdefault(name, []).append((offset, kinds))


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
    (re.compile(r"^Flux\.Sync(?:\.get)?\s*\("), frozenset({"sync", "signal", "reactive"})),
    (re.compile(r"^Flux\.signal\s*\("), frozenset({"signal", "reactive"})),
    (re.compile(r"^Flux\.store\s*\("), frozenset({"store", "reactive"})),
    (re.compile(r"^Flux\.context\s*\("), frozenset({"context"})),
    (re.compile(r"^Flux\.selector\s*\("), frozenset({"selector", "reactive"})),
    (re.compile(r"^Flux\.(?:createSignal|createMemo|getter)\s*\("), frozenset({"reactive", "getter_fn"})),
    (
        re.compile(
            r"^Flux\.(?:computed|spring|tween|property|fromSignal|safe|pick|fallback|async|collection)\s*\("
        ),
        frozenset({"reactive"}),
    ),
    (re.compile(r"^Flux\s*\("), frozenset({"reactive"})),
    (re.compile(r"^Flux\.Clock\.slot\s*\("), frozenset({"clock_slot", "destroyable"})),
    (re.compile(r"^(?:FluxPrimitives\.)?Handles\.new\s*\("), frozenset({"handles"})),
    (
        re.compile(
            r"^(?:(?:FluxPrimitives\.)?(?:DismissableLayer|Drag|Pressable|Swipe|WindowManager)\.new"
            r"|(?:FluxPrimitives\.)?(?:Focus\.(?:scope|within|roving)|Controllable\.draft|Hotkeys\.bind|Popper\.attach|Virtualizer\.mount)"
            r"|(?:FluxInspect\.)?(?:InstanceTree|InstanceProperties)\.adapter)\s*\("
        ),
        frozenset({"destroyable"}),
    ),
]


def _classify_rhs_expr(expr: str) -> frozenset[str]:
    s = expr.lstrip()
    for pat, kinds in _RHS_KIND_RULES:
        if pat.match(s):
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


def _extract_rhs_chunk(masked: str, eq_end: int) -> list[str]:
    """Split top-level comma-separated RHS expressions starting at `eq_end` until statement end."""
    i = eq_end
    while i < len(masked) and masked[i].isspace():
        i += 1
    exprs: list[str] = []
    start = i
    depths = [0, 0, 0]
    fn_depth = 0
    prev_tok = "="

    for m in _FULL_TOK_RE.finditer(masked, i):
        tok, pos = m.group(0), m.start()
        if depths == [0, 0, 0] and fn_depth == 0:
            action, cut = _rhs_top_level_cut(masked, start, m, prev_tok)
            if action == "stop" and cut is not None:
                exprs.append(masked[start:cut].strip())
                return exprs
            if action == "comma" and cut is not None:
                exprs.append(masked[start:pos].strip())
                start, prev_tok = cut, tok
                continue
        close_idx = _CLOSE_DELIM_IDX.get(tok)
        if close_idx is not None and depths[close_idx] == 0:
            exprs.append(masked[start:pos].strip())
            return exprs
        if tok in ("(", ")", "{", "}", "[", "]"):
            _step_delims(tok, depths)
        elif tok == "function" and prev_tok not in (".", ":"):
            fn_depth += 1
        elif tok == "end" and prev_tok not in (".", ":") and fn_depth > 0:
            fn_depth -= 1
        prev_tok = tok

    tail = masked[start:].strip()
    if tail:
        exprs.append(tail)
    return exprs


# --- Lexical scope tree & expression-position analysis ------------------------


def _parse_param_names(tokens: list[re.Match[str]], open_idx: int) -> tuple[list[tuple[str, int]], int]:
    names: list[tuple[str, int]] = []
    j = open_idx + 1
    depth = 1
    expect_name = True
    while j < len(tokens) and depth > 0:
        t = tokens[j].group(0)
        if t in ("(", "{", "["):
            depth += 1
            expect_name = False
        elif t in (")", "}", "]"):
            depth -= 1
            if depth == 0:
                return names, j
        elif depth == 1:
            if t == ",":
                expect_name = True
            elif expect_name and _IDENT_RE.match(t) and t not in ("and", "or", "not"):
                names.append((t, tokens[j].start()))
                expect_name = False
            else:
                expect_name = False
        j += 1
    return names, min(j, len(tokens) - 1)


def _parse_local_lhs(tokens: list[re.Match[str]], start_idx: int) -> tuple[list[tuple[str, int]], int | None]:
    lhs_vars: list[tuple[str, int]] = []
    j = start_idx
    depths = [0, 0, 0]
    d_ang = 0
    in_type = False
    expect_var = True
    while j < len(tokens):
        jt = tokens[j].group(0)
        if in_type and depths == [0, 0, 0] and jt in ("<", ">"):
            d_ang = d_ang + 1 if jt == "<" else max(0, d_ang - 1)
        elif depths == [0, 0, 0] and d_ang == 0:
            if jt == "=":
                return lhs_vars, j
            if jt == ":":
                in_type, expect_var = True, False
            elif jt == ",":
                in_type, expect_var = False, True
            elif not in_type and _IDENT_RE.match(jt) and jt not in _LHS_KEYWORDS:
                if not expect_var:
                    return lhs_vars, None
                lhs_vars.append((jt, tokens[j].start()))
                expect_var = False
            elif not in_type:
                return lhs_vars, None
        if jt in ("(", ")", "{", "}", "[", "]"):
            _step_delims(jt, depths)
        j += 1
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


def _bind_local_decl(masked: str, tokens: list[re.Match[str]], idx: int, cur_scope: _LexScope) -> None:
    if idx + 1 < len(tokens) and tokens[idx + 1].group(0) == "function":
        if idx + 2 < len(tokens) and _IDENT_RE.match(tokens[idx + 2].group(0)):
            cur_scope.bind(tokens[idx + 2].group(0), tokens[idx + 2].start(), frozenset({"other"}))
        return
    lhs_vars, eq_idx = _parse_local_lhs(tokens, idx + 1)
    rhs_exprs = _extract_rhs_chunk(masked, tokens[eq_idx].end()) if eq_idx is not None and lhs_vars else []
    for k, (vname, voff) in enumerate(lhs_vars):
        kinds = _classify_rhs_expr(rhs_exprs[k]) if k < len(rhs_exprs) else frozenset({"other"})
        cur_scope.bind(vname, voff, kinds)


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


def _bind_function_scope(walker: _ScopeWalker, tokens: list[re.Match[str]], idx: int, tm: re.Match[str]) -> tuple[str, int] | None:
    j, is_colon = _skip_fn_header(tokens, idx + 1)
    sc = walker.push("fn", tm.start())
    if is_colon:
        sc.bind("self", tm.start(), frozenset({"other"}))
    if j < len(tokens) and tokens[j].group(0) == "(":
        pnames, close_j = _parse_param_names(tokens, j)
        for pname, poff in pnames:
            sc.bind(pname, poff, frozenset({"other"}))
        return ")", close_j + 1
    return None


def _bind_loop_scope(walker: _ScopeWalker, tokens: list[re.Match[str]], idx: int, tm: re.Match[str], tok: str) -> None:
    _pop_if_exprs(walker.stack)
    sc = walker.push("loop_hdr", tm.start())
    if tok == "for":
        for vname, voff in _parse_for_vars(tokens, idx + 1):
            sc.bind(vname, voff, frozenset({"other"}))


def _build_scoped_bindings(masked: str) -> _ScopedBindings:
    tokens = list(_FULL_TOK_RE.finditer(masked))
    walker = _ScopeWalker(masked)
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
                _bind_local_decl(masked, tokens, i, walker.cur)
            elif tok == "function":
                jumped = _bind_function_scope(walker, tokens, i, tm)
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
    """Find `{ ... }` byte ranges passed directly to `Flux.new` / `Flux.edit` (including aliases)."""
    ranges: list[tuple[int, int]] = []
    aliases = sorted(set(re.findall(r"\b(?:local|const)\s+([A-Za-z_]\w*)\s*=\s*Flux\.(?:new|edit)\b", masked)))
    head_re = re.compile(r"(?<![.\w:])(?:" + "|".join([r"Flux\.(?:new|edit)", *(re.escape(a) for a in aliases)]) + r")\b")
    for m in head_re.finditer(masked):
        pos = _skip_first_flux_arg(masked, _skip_ws(masked, m.end()))
        if pos is None:
            continue
        pos = _skip_ws(masked, pos)
        if pos < len(masked) and masked[pos] == "(":
            pos = _skip_ws(masked, pos + 1)
        if pos < len(masked) and masked[pos] == "{":
            end_brace = _find_matching_delim(masked, pos, "{", "}")
            if end_brace is not None:
                ranges.append((pos, end_brace))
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
        re.compile(
            r"\bFlux\.(?:event|onDestroy|wrap|props|catch|strict|default|uiScale|forValues|forKeys|safeArea|pointIn|sunk|viewport)\b"
        ),
        "Removed 0.2.0 Flux helper API",
        "Replace with 0.6.0 equivalents (see references/migration.md).",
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
            r"\bFluxPrimitives\.(?:Testing|Compat|Presence|Children|ClockSlot|Here|SelectionImage|SurfaceFade|Search|Transient|PathGuard|UserLookup|Fuzzy|DateMath|FrameBudget|Variants|Format|Secondary|ValueList|Draft|FocusScope|FocusWithin|RovingFocus)\b"
        ),
        "Removed/internal 0.6.0 FluxPrimitives barrel export",
        "Use core `Flux.{Compat, presence, takeChildren, Clock.slot, here}`, `Overlay.group`, `Focus.{scope, within, roving, blankSelectionImage}`, `Pressable.secondary`, or `Controllable.{draft, list}` (see references/migration.md).",
    ),
    (
        re.compile(r"\bFluxPrimitives\.OverlayGroup\s*[.(:]"),
        "Removed 0.6.0 FluxPrimitives.OverlayGroup module export",
        "Use `FluxPrimitives.Overlay.group(...)` (`FluxPrimitives.OverlayGroup` remains exported only as a type).",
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
            r"\b(?:FluxPrimitives\.)?(?:FocusWithin\.pressed|Focus\.pressed|LayerHost\.provideDisplay|Overlay\.insetSpace|Hotkeys\.recorder|WindowManager\.minimized)\b"
        ),
        "Removed/internal 0.6.0 FluxPrimitives member",
        "See references/migration.md for 0.6.0 companion package changes.",
    ),
    (
        re.compile(r"\b(?:FluxPrimitives\.)?Virtualizer\.new\s*\("),
        "Nonexistent Virtualizer.new() constructor",
        "Use `Virtualizer.mount(scroller, options)`.",
    ),
    (
        re.compile(r"\b(?:FluxPrimitives\.)?Secondary\.on\s*\("),
        "Nonexistent Secondary.on() method",
        "Use `Pressable.secondary(target, { onSecondary = ... })`.",
    ),
    (
        re.compile(r"\b(?:FluxPrimitives\.)?Popper\.place\s*\("),
        "Nonexistent Popper.place() method",
        "Use `Popper.compute(options)` or `Popper.attach(anchor, element, options?)`.",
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

    for pat, msg, hint in F002_PATTERNS:
        for m in pat.finditer(ctx.masked):
            ctx.emit(m.start(), "error", "F002", f"{msg}: `{m.group(0)}`", hint)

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


def _check_f003_f004(ctx: _AuditContext) -> None:
    for m in re.finditer(r"(?:^|[,{\s;])((?:__|_)attr_[A-Za-z_]\w*|(?:__|_)tag_[A-Za-z_]\w*)\s*=(?!=)", ctx.masked):
        key = m.group(1)
        key_offset = m.start() + m.group(0).find(key)
        if _inside_direct_flux_prop(
            ctx.masked, key_offset, ctx.flux_ranges, top_brace_only=True, allow_nested_defaults=True
        ):
            if key.startswith("__attr_"):
                repl = "Flux.changed.attr(name, fn)"
            elif key.startswith("__tag_"):
                repl = "Flux.changed.tag(tag, fn)"
            elif "attr_" in key:
                repl = "Flux.attr(name, val)"
            else:
                repl = "Flux.tag(name, cond)"
            ctx.emit(
                key_offset,
                "warning",
                "F003",
                f"Removed prefix key `{key}` in Flux.new / Flux.edit",
                f"Replace with `{repl}` at a numeric slot.",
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
                f'Use `Flux.Sync("{key}", initial?)` to declare/get or `Flux.Sync.get("{key}")` for read-only lookup.',
            )


def _check_f005_to_f007(ctx: _AuditContext) -> None:
    sync_names = ctx.scoped.names_with_kind("sync")
    if sync_names:
        for m in re.finditer(rf"(?<![.\w:])({_alt_pattern(sync_names)})\s*:\s*Destroy\s*\(", ctx.masked):
            if "sync" in ctx.scoped.kinds_at(m.group(1), m.start(1)):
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

    signal_names = ctx.scoped.names_with_kind("signal")
    if signal_names:
        pat = rf"(?:^|[;\n]|\b(?:then|do|else)\b|\))\s*({_alt_pattern(signal_names)})\s*\(\s*nil\s*\)\s*(?:$|;|\n|\bend\b)"
        for m in re.finditer(pat, ctx.masked):
            if "signal" in ctx.scoped.kinds_at(m.group(1), m.start(1)):
                ctx.emit(
                    m.start(1),
                    "warning",
                    "F007",
                    f"`{m.group(1)}(nil)` performs a read, not a write",
                    f"Call `{m.group(1)}:set(nil)` or `{m.group(1)}(nil, true)` to write `nil`.",
                )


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
            r"\s*:\s*(defer|delay|cancel|active)\s*\(",
            "error",
            "F011",
            "`{v}:{m}(...)` passes `self` to a dot-called `ClockSlot` method",
            "Use dot syntax `{v}.{m}(...)` (only `{v}:Destroy()` uses `:`).",
        ),
        (
            "destroyable",
            r"\s*([.:])\s*destroy\s*\(",
            "warning",
            "F014",
            "Legacy `{v}{m}destroy()` on a 0.6.0 handle",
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
    for m in re.finditer(r"\b(?:FluxPrimitives\.)?Virtualizer\.mount\s*\(", ctx.masked):
        close_p = _find_matching_paren(ctx.masked, m.end() - 1)
        if close_p is None:
            continue
        args = _split_top_args(ctx.masked[m.end() : close_p])
        if len(args) < 2 or not (args[1].startswith("{") and args[1].endswith("}")):
            continue
        opts_pos = ctx.masked.find(args[1], m.end(), close_p)
        base = m.start() if opts_pos == -1 else opts_pos + 1
        size_entry: tuple[int, str] | None = None
        row_entry: tuple[int, str] | None = None
        for rel, entry in _top_level_table_entries(args[1][1:-1]):
            if re.match(r"^size\s*=(?!=)", entry):
                size_entry = (base + rel, entry)
            elif re.match(r"^rowSize\s*=(?!=)", entry):
                row_entry = (base + rel, entry)
        if size_entry is not None and row_entry is not None:
            ctx.emit(
                row_entry[0],
                "error",
                "F015",
                "`Virtualizer.mount` cannot specify both `size` and `rowSize`",
                "Pass `size` for O(1) uniform row height OR `rowSize` for O(N) per-row height.",
            )
        elif size_entry is not None:
            fn_m = re.match(r"^function\s*\(([^)]*)\)", size_entry[1].split("=", 1)[1].strip())
            if fn_m and fn_m.group(1).strip():
                ctx.emit(
                    size_entry[0],
                    "error",
                    "F015",
                    "`Virtualizer.mount` `size` callback takes 0 arguments (uniform height); per-row callbacks throw",
                    "Move `function(row) ... end` to `rowSize = ...`.",
                )


def _check_f017(ctx: _AuditContext) -> None:
    for m in re.finditer(r"(?<![.\w:])Flux\.(?:computed|effect|createMemo|createEffect)\s*\(", ctx.masked):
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
                    else f"Pass `{m.group(1)} = {var_name}` directly (`Bind.to` shares one fanout effect across instances)."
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
})


def _inside_event_callback(masked: str, m_start: int, offset: int) -> bool:
    """True if `offset` sits inside a callback assigned to a known untracked event key within `[m_start, offset]`."""
    tokens = list(_FULL_TOK_RE.finditer(masked, m_start, offset))
    fn_stack: list[bool] = []
    block_stack: list[str] = []
    prev_tok = ""
    i = 0
    while i < len(tokens):
        tok = tokens[i].group(0)
        if prev_tok not in (".", ":"):
            if tok == "function":
                is_event = i >= 2 and tokens[i - 1].group(0) == "=" and tokens[i - 2].group(0) in _EVENT_HANDLER_KEYS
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


def _check_f022_to_f025(ctx: _AuditContext) -> None:
    # F022: Direct yield inside computed/effect/createMemo/createEffect or Flux.Sync validator
    yield_re = re.compile(r"(?:\btask\.wait|\bFlux\.Clock\.wait|\bcoroutine\.yield|:\s*Wait|(?<![.\w:])wait)\s*\(")
    sync_bodies: list[tuple[int, int, str]] = []
    effect_bodies: list[tuple[int, int, str]] = []
    for m in re.finditer(r"(?<![.\w:])Flux\.(computed|effect|createMemo|createEffect)\s*\(", ctx.masked):
        fn_name = m.group(1)
        span = _iter_fn_arg_body(ctx.masked, m.end() - 1, 0)
        if span is None and fn_name in ("computed", "effect"):
            span = _iter_flux_on_fn_body(ctx.masked, m.end() - 1)
        if span is not None:
            sync_bodies.append((span[0], span[1], f"`Flux.{fn_name}`"))
            if fn_name in ("effect", "createEffect"):
                effect_bodies.append((span[0], span[1], f"`Flux.{fn_name}`"))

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
    for b_start, b_end, owner_label in sync_bodies:
        for r_start, r_end in _top_level_tracked_body_ranges(ctx.masked, b_start, b_end):
            for ym in yield_re.finditer(ctx.masked[r_start:r_end]):
                ctx.emit(
                    r_start + ym.start(),
                    "warning",
                    "F022",
                    f"Direct yield inside {owner_label} corrupts reactive tracking or rejects Sync remote writes",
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
        scoped=_build_scoped_bindings(masked),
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
        _check_f022_to_f025,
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
                if not any(part in SKIP_DIRS for part in path.parts):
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
    parser = argparse.ArgumentParser(description="Static audit and migration scanner for Flux 0.6.0+ Luau files")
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
