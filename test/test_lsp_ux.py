#!/usr/bin/env python3
"""Read-only `luau-lsp` autocomplete, hover, and solver-complexity regression check for Flux."""

from __future__ import annotations

import argparse
import json
import os
import pathlib
import re
import statistics
import subprocess
import sys
import threading
import time
from concurrent.futures import ThreadPoolExecutor

ROOT = pathlib.Path(__file__).resolve().parent.parent
DEFS = ROOT / ".sert/types/globalTypes.d.luau"
DOC_LINK = "[Open Documentation](https://flux.kohl.gg/"
# Generous for shared CI runners: 40 `Flux.new` calls take under a second locally, and took 20 s when the class-name check
# passed `keyof` the whole class map to a type function.
KEYSTROKE_LIMIT_MS = 6000
KEYSTROKE_RATIO_LIMIT = 5
# `Flux.Compat` re-exports these from the engine, which documents them itself.
ENGINE_DATATYPES = frozenset(
	f"Compat.{name}"
	for name in (
		"CFrame Color3 ColorSequence ColorSequenceKeypoint Content Enum Font NumberRange NumberSequence "
		"NumberSequenceKeypoint Rect TweenInfo UDim UDim2 Vector2 Vector3"
	).split()
)

PROBE_CODE = """--!strict
const Flux = require("../../src")
const box = Instance.new("TextBox")
const _sig = Flux.signal(0)
const dyn: string = "Frame"
const dynProp: string = "Name"

const _okNew: TextButton = Flux.new("TextButton")({
	Text = "Click",
	Size = UDim2.fromOffset(100, 40),
	Activated = function() end,
	Flux.attr("Kind", "Btn"),
})
const _okDynNew: Instance = Flux.new(dyn)({ Name = "Dyn" })
const _okProp: Flux.Node<string> = Flux.property(box, "Text")
const _okAttr: Flux.Node<unknown> = Flux.attr(box, "Health")
const _okTag: Flux.Node<boolean> = Flux.tag(box, "Active")
const _okDynProp: Flux.Node<unknown> = Flux.property(box, dynProp)
const _okFind = Flux.Find.ChildClass("TextButton")({ Text = "Hi" })
const _okCall: Flux.Node<string> = Flux(box, "Text")
const _okAction: Frame = Flux.new("Frame")({
	function(frame: Frame)
		const _bg: number = frame.BackgroundTransparency
	end,
})
const _okRef = Flux.ref(Flux.signal(nil :: Frame?))
const _okClean = Flux.clean(function() end)
const _okTypedStyle: Flux.Props<"Frame"> = { BackgroundTransparency = 1, BorderSizePixel = 0 }
const _okStyle = { BackgroundTransparency = 1, BorderSizePixel = 0 }
const _okStyleNew: Frame = Flux.new("Frame")(_okTypedStyle)
const _okNestedNew: Frame = Flux.new("Frame")({ _okStyle, table.freeze({ Name = "Frozen" }) })
const _okStyleEdit: TextBox = Flux.edit(box)({ _okStyle })
const maybe = Flux.signal(nil :: number?)
maybe:set(nil)
const _next: Flux.State<number?> = maybe:update(function(n: number?) return (n or 0) + 1 end)
const function increment(n: number): number return n + 1 end
const callback, setCallback = Flux.createSignal(increment)
setCallback(increment)
const _result: number = callback()(1)
const coins = Flux.Sync("Coins", 0)
coins:set(1)
const _updated: Flux.SyncSignal<number> = coins:update(increment)
const _okChanged = Flux.changed("Text", function(_v: string) end)
const _okStore = Flux.store({ hp = 100 })
const _okFromSig = Flux.fromSignal(box.FocusLost)
const _okPortal = Flux.portal(box, Flux.new("Frame")({}))
const _ownSchema = Flux.own({ label = Flux.prop("Hi") })
const _okSplitOwn, _okSplitRest = Flux.splitOwn({ label = "Ok" } :: Flux.Props<"Frame", typeof(_ownSchema)>, _ownSchema)
const _okForKey = Flux.forKey(
	Flux.signal({ { id = 1 } }),
	function(r) return r.id end,
	function(_i, v) return v().id end
)
const _okOn = Flux.on(_sig, function(v: number) return v end)
const makeButton = Flux.new("TextButton")
const Row = Flux.template(function(props: { order: Flux.Reactive<number>, onPick: () -> () })
	return Flux.new "TextButton" { LayoutOrder = props.order, Activated = props.onPick }
end)
const _okRow: TextButton = Row({ order = _sig, onPick = function() end })
const _okListen = Flux.listen(_sig, function(value: number, previous: number)
	const _change: number = value - previous
end)
const _first: TextButton = makeButton({ Text = "First" })
const _second: TextButton = makeButton({ Text = "Second" })

const _acNew = Flux.new("")
const _acFind = Flux.Find.ChildClass("")
const _acProp = Flux.property(box, "")
const _acTable = Flux.new("TextButton")({
\t
})
const _acReused = makeButton({
	
})
const _acEdit = Flux.edit(box)({
	
})
const _acRow = Row({
	
})
const _acList = Flux.list({
	
})
const _acTween = Flux.tween(_sig, { EasingStyle = "" })
const _acAlign = Flux.list({ align = "" })
const _acState = _sig:
const _acSpring = Flux.spring(_sig):
const _acClock = Flux.Clock.connect("", function() end)
const _acColor = Flux.Color.
const _acResult = _okNew.
"""


def make_stress_code(rows: int) -> str:
	blocks = "\n".join(
		f"""\t\tFlux.new "Frame" {{
\t\t\tName = "Row{i}",
\t\t\tSize = UDim2.fromOffset(300, 40),
\t\t\tFlux.new "TextLabel" {{ Text = label, Size = UDim2.fromScale(0.6, 1) }},
\t\t\tFlux.new "TextButton" {{ Text = "Go", Activated = function() count:set(count() + 1) end }},
\t\t}},"""
		for i in range(rows)
	)
	return f"""--!strict
const Flux = require("../../src")
const count = Flux.signal(0)
const label = Flux.signal("Hello")
const box = Instance.new("TextBox")
const echo = Instance.new("AudioEcho")

const _ui = Flux.new "ScreenGui" {{
	Name = "App",
	Flux.new "Frame" {{
		Size = UDim2.fromScale(1, 1),
{blocks}
		Flux.new "TextButton" {{
			
		}},
	}},
}}

const _edited = Flux.edit(box) {{
	
}}

const _audioNew = Flux.new "AudioEcho" {{
	
}}

const _audioEdit = Flux.edit(echo) {{
	
}}
"""


class LspClient:
	def __init__(self, extra_args: list[str] | None = None) -> None:
		self.proc = subprocess.Popen(
			["luau-lsp", "lsp", f"--definitions={DEFS}", "--flag:LuauSolverV2=true", *(extra_args or [])],
			stdin=subprocess.PIPE,
			stdout=subprocess.PIPE,
			cwd=ROOT,
		)
		self._id = 0
		self.diags: dict[str, list[dict]] = {}

	def send(self, msg: dict) -> None:
		assert self.proc.stdin is not None
		body = json.dumps(msg).encode("utf-8")
		self.proc.stdin.write(f"Content-Length: {len(body)}\r\n\r\n".encode("ascii") + body)
		self.proc.stdin.flush()

	def request(self, method: str, params: dict | None) -> dict:
		assert self.proc.stdout is not None
		self._id += 1
		req_id = self._id
		self.send({"jsonrpc": "2.0", "id": req_id, "method": method, "params": params})
		while True:
			headers: dict[str, str] = {}
			while True:
				line = self.proc.stdout.readline().decode("ascii")
				if line in ("\r\n", "\n", ""):
					break
				k, v = line.split(":", 1)
				headers[k.strip().lower()] = v.strip()
			data = json.loads(self.proc.stdout.read(int(headers["content-length"])).decode("utf-8"))
			if data.get("method") == "textDocument/publishDiagnostics":
				self.diags[data["params"]["uri"]] = data["params"]["diagnostics"]
			if data.get("id") == req_id:
				if "error" in data:
					raise RuntimeError(f"{method} failed: {data['error']}")
				return data

	def close(self) -> None:
		if self.proc.poll() is not None:
			return
		# Bound both the shutdown response and the wait for process exit.
		deadline = threading.Timer(10, self.proc.kill)
		deadline.start()
		try:
			self.request("shutdown", None)
			self.send({"jsonrpc": "2.0", "method": "exit"})
			if self.proc.wait() != 0:
				raise RuntimeError("luau-lsp failed to shut down cleanly")
		finally:
			deadline.cancel()
			if self.proc.poll() is None:
				self.proc.kill()
				self.proc.wait()


def complete_timed(client: LspClient, uri: str, line: int, col: int) -> tuple[list[dict], float]:
	t0 = time.perf_counter()
	resp = client.request(
		"textDocument/completion",
		{"textDocument": {"uri": uri}, "position": {"line": line, "character": col}},
	)
	elapsed_ms = (time.perf_counter() - t0) * 1000.0
	res = resp.get("result") or []
	return (res["items"] if isinstance(res, dict) else res), elapsed_ms


def complete(client: LspClient, uri: str, line: int, col: int) -> list[dict]:
	items, _ = complete_timed(client, uri, line, col)
	return items


def hover(client: LspClient, uri: str, line: int, col: int) -> str:
	resp = client.request("textDocument/hover", {"textDocument": {"uri": uri}, "position": {"line": line, "character": col}})
	contents = (resp.get("result") or {}).get("contents")
	return contents["value"] if isinstance(contents, dict) else str(contents or "")


def open_virtual(client: LspClient, path: pathlib.Path, lines: list[str]) -> str:
	uri = path.as_uri()
	document = {"uri": uri, "languageId": "luau", "version": 1, "text": "\n".join(lines)}
	client.send({"jsonrpc": "2.0", "method": "textDocument/didOpen", "params": {"textDocument": document}})
	return uri


def start_client() -> LspClient:
	client = LspClient()
	client.request(
		"initialize",
		{
			"processId": os.getpid(),
			"rootUri": ROOT.as_uri(),
			"capabilities": {},
			"initializationOptions": {"fflags": {"enableNewSolver": True}},
		},
	)
	client.send({"jsonrpc": "2.0", "method": "initialized", "params": {}})
	return client


def undocumented_members(types_dir: pathlib.Path, source: str) -> tuple[int, list[str]]:
	"""Hover every public member of the package at `source`, and every member of its namespaces, for a docs link.

	`style_audit.py` checks that docblocks exist. This checks that the editor can find them: luau-lsp drops the docs of a
	table field that holds a cast, an overload set, or another local unless the field carries the docblock itself.
	"""
	client = start_client()
	header = ["--!strict", f"const Package = require(\"{source}\")"]
	try:
		uri = open_virtual(client, types_dir / "_lsp_members_virtual.luau", [*header, "const _ = Package."])
		members = sorted({it["label"] for it in complete(client, uri, 2, len("const _ = Package."))})
		members = [m for m in members if re.fullmatch(r"[A-Za-z]\w*", m) and m != "Flux"]
		stubs = [f"const _{i} = Package.{m}." for i, m in enumerate(members)]
		uri = open_virtual(client, types_dir / "_lsp_nested_virtual.luau", header + stubs)
		names = list(members)
		for i, member in enumerate(members):
			for item in complete(client, uri, len(header) + i, len(stubs[i])):
				# Functions, constructors, fields, variables, modules, and properties.
				if re.fullmatch(r"[A-Za-z]\w*", item["label"]) and item.get("kind") in (2, 3, 4, 5, 6, 9, 10):
					names.append(f"{member}.{item['label']}")
		probes = [f"const _{i} = Package.{name}" for i, name in enumerate(names)]
		uri = open_virtual(client, types_dir / "_lsp_hover_virtual.luau", header + probes)
		missing = [
			name
			for i, name in enumerate(names)
			if name not in ENGINE_DATATYPES
			and DOC_LINK not in hover(client, uri, len(header) + i, len(probes[i]) - 1)
		]
		return len(names), missing
	finally:
		client.close()


def pull_diagnostics(client: LspClient, uri: str) -> list[dict]:
	resp = client.request("textDocument/diagnostic", {"textDocument": {"uri": uri}})
	result = resp.get("result")
	if isinstance(result, dict) and isinstance(result.get("items"), list):
		return result["items"]
	return client.diags.get(uri, [])


def run_bench(runs: int, reuse: bool = False) -> int:
	if not DEFS.exists():
		print(f"FAIL: missing {DEFS} (run `python3 tools/sert.py fetch`)", file=sys.stderr)
		return 1

	for rows in (4, 12):
		code = make_stress_code(rows)
		if reuse:
			declarations = []
			for cls in ("Frame", "TextLabel", "TextButton"):
				constructor = f'Flux.new "{cls}"'
				declarations.append(f"const make{cls} = {constructor}")
				code = code.replace(constructor, f"make{cls}")
			code = code.replace("const _ui =", "\n".join(declarations) + "\nconst _ui =")
		lines = code.splitlines()
		button = "makeTextButton {" if reuse else 'Flux.new "TextButton" {'
		idx_btn = next(i for i, line in enumerate(lines) if line.strip() == button and not lines[i + 1].strip()) + 1
		calls = rows * 3 + 6
		client = start_client()
		try:
			uri = (ROOT / f"test/types/_lsp_bench_{rows}.luau").as_uri()
			client.send(
				{
					"jsonrpc": "2.0",
					"method": "textDocument/didOpen",
					"params": {"textDocument": {"uri": uri, "languageId": "luau", "version": 1, "text": code}},
				}
			)
			items, cold_ms = complete_timed(client, uri, idx_btn, 3)
			fields = {it["label"] for it in items if it.get("kind") in (5, 10)}
			if not {"Text", "TextColor3", "Activated", "Size"} <= fields or "AbsoluteSize" in fields:
				raise RuntimeError(f"Invalid TextButton completions in {calls}-call benchmark")
			_, warm_ms = complete_timed(client, uri, idx_btn, 3)
			prefixes = ["T", "Te", "Tex", "Text", "TextC", "TextCo", "TextCol"]
			keystroke_ms: list[float] = []
			for ver in range(2, runs + 2):
				prefix = prefixes[(ver - 2) % len(prefixes)]
				mut = list(lines)
				mut[idx_btn] = "\t\t\t" + prefix
				client.send(
					{
						"jsonrpc": "2.0",
						"method": "textDocument/didChange",
						"params": {
							"textDocument": {"uri": uri, "version": ver},
							"contentChanges": [{"text": "\n".join(mut)}],
						},
					}
				)
				edits, ms = complete_timed(client, uri, idx_btn, 3 + len(prefix))
				if not any(item["label"] == "TextColor3" for item in edits):
					raise RuntimeError(f"Lost TextColor3 completion after typing {prefix!r}")
				keystroke_ms.append(ms)
			med = statistics.median(keystroke_ms)
			print(
				f"bench ({calls:2d} prop tables, {code.count('Flux.new ')} Flux.new expressions, {len(fields)} fields): "
				f"cold={cold_ms:7.1f}ms | warm={warm_ms:5.1f}ms | "
				f"keystroke median={med:6.1f}ms min={min(keystroke_ms):5.1f}ms max={max(keystroke_ms):5.1f}ms"
			)
		finally:
			client.close()
	return 0


def slow_call_shapes() -> list[str]:
	"""Time one keystroke below 30 calls of each typed API whose arguments resolve against engine classes."""
	header = ["--!strict", 'const Flux = require("../../src")', 'const box = Instance.new("TextBox")']
	slow: list[str] = []
	client = start_client()
	try:
		for index, (label, call) in enumerate(
			{
				"Flux.property": 'Flux.property(box, "Text")',
				"Flux.edit": 'Flux.edit(box) { Text = "a" }',
				"Flux.Find.ChildClass": 'Flux.Find.ChildClass("TextLabel") { Text = "a" }',
			}.items()
		):
			lines = header + [f"const _{i} = {call}" for i in range(30)] + ["const _last = Flux."]
			uri = open_virtual(client, ROOT / f"test/types/_lsp_calls_{index}_virtual.luau", lines)
			complete(client, uri, len(lines) - 1, len(lines[-1]))
			lines[-1] += "s"
			change = {"textDocument": {"uri": uri, "version": 2}, "contentChanges": [{"text": "\n".join(lines)}]}
			client.send({"jsonrpc": "2.0", "method": "textDocument/didChange", "params": change})
			_, ms = complete_timed(client, uri, len(lines) - 1, len(lines[-1]))
			print(f"keystroke below 30 {label} calls: {ms:.1f} ms")
			if ms > KEYSTROKE_LIMIT_MS:
				slow.append(f"A keystroke below 30 {label} calls took {ms:.0f} ms (limit {KEYSTROKE_LIMIT_MS} ms)")
	finally:
		client.close()
	return slow


def slow_keystrokes() -> list[str]:
	"""Time typing in `Flux.new` and in a call to `Flux.show` against listing the members of `Flux`.

	The ratio shows the fixed cost of Flux's types on any machine. Each probe keeps its fastest sample, so a busy machine
	takes more tries instead of failing.
	"""
	probes = {
		"member": ("const _x{} = Flux.s", 0, "signal"),
		"Flux.new class name": ('const _x{} = Flux.new "T"', 1, "TextButton"),
		"Flux.show argument": ("const _x{} = Flux.show(true, Flux.s", 0, "signal"),
	}
	best = dict.fromkeys(probes, float("inf"))
	client = start_client()

	def slow() -> list[str]:
		return [name for name in probes if best[name] > KEYSTROKE_RATIO_LIMIT * best["member"]]

	try:
		uri = open_virtual(client, ROOT / "test/types/_lsp_keystroke_virtual.luau", ["--!strict"])
		version = 1
		for attempt in range(12):
			for name, (source, back, expected) in probes.items():
				version += 1
				line = source.format(version)
				text = f'--!strict\nconst Flux = require("../../src")\n{line}'
				change = {"textDocument": {"uri": uri, "version": version}, "contentChanges": [{"text": text}]}
				client.send({"jsonrpc": "2.0", "method": "textDocument/didChange", "params": change})
				items, ms = complete_timed(client, uri, 2, len(line) - back)
				if not any(item["label"].strip('"') == expected for item in items):
					return [f"{expected} is missing from completions after `{line}`"]
				if attempt > 0:
					best[name] = min(best[name], ms)
			if attempt >= 3 and not slow():
				break
	finally:
		client.close()
	ratios = {name: best[name] / best["member"] for name in probes if name != "member"}
	print("keystroke against a Flux member:", ", ".join(f"{name} {ratio:.1f}x" for name, ratio in ratios.items()))
	return [f"Typing a {name} took {ratios[name]:.1f}x a Flux member (limit {KEYSTROKE_RATIO_LIMIT}x)" for name in slow()]


def undocumented_failures(package: str, source: str) -> list[str]:
	count, missing = undocumented_members(ROOT / source / "test/types", "../../src")
	print(f"{package}: {count - len(missing)}/{count} public members documented or exempt on hover")
	return [f"{package}.{name} hover shows no documentation" for name in missing]


def production_flag_errors() -> list[str]:
	"""Check the source and clean probes with Roblox's production FFlags, which match Studio, Zed, and VS Code."""
	failures: list[str] = []
	clean_probes = sorted(str(p) for p in (ROOT / "test/types").glob("*.luau") if not p.name.startswith("_"))
	prod_targets = ["src", "packages/primitives/src", "packages/inspect/src", *clean_probes]
	prod_cmd = [
		"luau-lsp",
		"analyze",
		f"--definitions={DEFS}",
		"--flag:LuauSolverV2=true",
		"--flag:LuauSubtypingMissingPropertiesAsNil=false",
		*prod_targets,
	]
	prod = subprocess.run(prod_cmd, cwd=ROOT, capture_output=True, text=True)
	prod_errs = [ln for ln in (prod.stdout + "\n" + prod.stderr).splitlines() if "TypeError:" in ln]
	if prod.returncode != 0 or prod_errs:
		for err in prod_errs[:10]:
			failures.append(f"Roblox-prod FFlag probe error: {err[:220]}")
		if not prod_errs:
			failures.append(f"Roblox-prod FFlag probe exited with code {prod.returncode}")
	else:
		print(f"Roblox-prod FFlag parity: src + packages + {len(clean_probes)} clean probes ok")
	return failures


def production_write_errors() -> list[str]:
	"""Require errors for read-only, CoreScript-only, and unknown props under the production FFlags."""
	failures: list[str] = []
	ro_code = (
		"--!strict\n"
		'const Flux = require("../../src")\n'
		'const box = Instance.new("TextBox")\n'
		'const _f = Flux.new("Frame")({ AbsolutePosition = Vector2.new(1, 2) })\n'
		"const _e = Flux.edit(box)({ TextBounds = Vector2.zero })\n"
		'const _w = Flux.new("WeldConstraint")({ Active = true })\n'
		'const function _Btn(_p: Flux.Props<"TextButton", { label: string }>) end\n'
		'_Btn({ label = "Save", nonexistent = 1 })\n'
		'_Btn({ label = "Save", __EVENT = { Text = 123 } })\n'
	)
	prod_client = LspClient(["--flag:LuauSubtypingMissingPropertiesAsNil=false"])
	try:
		prod_client.request(
			"initialize",
			{
				"processId": os.getpid(),
				"rootUri": ROOT.as_uri(),
				"capabilities": {},
				"initializationOptions": {"fflags": {"enableNewSolver": True}},
			},
		)
		prod_client.send({"jsonrpc": "2.0", "method": "initialized", "params": {}})
		ro_uri = (ROOT / "test/types/_lsp_ux_ro_virtual.luau").as_uri()
		prod_client.send(
			{
				"jsonrpc": "2.0",
				"method": "textDocument/didOpen",
				"params": {"textDocument": {"uri": ro_uri, "languageId": "luau", "version": 1, "text": ro_code}},
			}
		)
		ro_diags = pull_diagnostics(prod_client, ro_uri)
		ro_lines = {d["range"]["start"]["line"] + 1 for d in ro_diags if d.get("severity") == 1}
		if ro_lines != {4, 5, 6, 8, 9}:
			failures.append(
				f"Roblox-prod read-only/unknown prop check expected errors on lines {{4, 5, 6, 8, 9}}, got {sorted(ro_lines)}"
			)
		else:
			print("Roblox-prod read-only/unknown prop errors: 5/5 ok")
	finally:
		prod_client.close()
	return failures


def main() -> int:
	parser = argparse.ArgumentParser(description="Flux luau-lsp autocomplete, hover, solver-complexity, and latency check.")
	parser.add_argument("--bench", action="store_true", help="Run repeatable keystroke latency benchmarks")
	parser.add_argument("--reuse", action="store_true", help="Benchmark reused constructors with --bench")
	parser.add_argument("--runs", type=int, default=5, help="Keystroke samples per benchmark tier (default: 5)")
	args = parser.parse_args()
	if args.runs < 1:
		parser.error("--runs must be at least 1")
	if args.bench:
		return run_bench(args.runs, args.reuse)
	if args.reuse:
		parser.error("--reuse requires --bench")

	if not DEFS.exists():
		print(f"FAIL: missing {DEFS} (run `python3 tools/sert.py fetch`)", file=sys.stderr)
		return 1

	client = start_client()
	failures: list[str] = []
	try:
		uri = (ROOT / "test/types/_lsp_ux_virtual.luau").as_uri()
		client.send(
			{
				"jsonrpc": "2.0",
				"method": "textDocument/didOpen",
				"params": {"textDocument": {"uri": uri, "languageId": "luau", "version": 1, "text": PROBE_CODE}},
			}
		)

		lines = PROBE_CODE.splitlines()

		def pos_after(needle: str) -> tuple[int, int]:
			for idx, ln in enumerate(lines):
				found = ln.find(needle)
				if found != -1:
					return idx, found + len(needle)
			raise AssertionError(f"needle not found: {needle}")

		# 1. Flux.new("") -> >= 300 creatable classes
		ln, col = pos_after('Flux.new("')
		new_labels = {it["label"] for it in complete(client, uri, ln, col)}
		print(f"Flux.new: {len(new_labels)} class completions")
		if len(new_labels) < 300 or not {"Frame", "TextButton", "CanvasGroup", "ScreenGui"} <= new_labels:
			failures.append(f"Flux.new expected >=300 classes incl. Frame/TextButton, got {len(new_labels)}")

		# 2. Flux.Find.ChildClass("") -> >= 300 editable classes
		ln, col = pos_after('ChildClass("')
		find_labels = {it["label"] for it in complete(client, uri, ln, col)}
		print(f"Flux.Find.ChildClass: {len(find_labels)} class completions")
		if len(find_labels) < 300 or not {"Frame", "TextButton", "GuiObject", "BasePart"} <= find_labels:
			failures.append(f"Flux.Find.ChildClass expected >=300 editable classes, got {len(find_labels)}")

		# 3. Flux.property(box, "") -> >= 65 readable TextBox properties, zero methods/signals/CoreScript-unreadable props
		ln, col = pos_after('Flux.property(box, "')
		prop_labels = {it["label"] for it in complete(client, uri, ln, col)}
		print(f"Flux.property(box): {len(prop_labels)} property completions")
		bad_prop_leaks = prop_labels & {
			"Destroy",
			"destroy",
			"Clone",
			"clone",
			"Changed",
			"Focused",
			"FocusLost",
			"ManualFocusRelease",
			"OverlayNativeInput",
			"SelectionRect2D",
			"ClippedRect",
			"SourceAssetId",
			"UniqueId",
		}
		if (
			len(prop_labels) < 65
			or not {"Text", "Name", "AbsolutePosition", "AbsoluteSize", "TextBounds", "ClassName", "Visible", "TextColor3"}
			<= prop_labels
		):
			failures.append(f"Flux.property expected >=65 readable TextBox props, got {len(prop_labels)}")
		if bad_prop_leaks:
			failures.append(f"Flux.property leaked methods/signals/unreadable props: {sorted(bad_prop_leaks)}")

		# 4. Flux.new("TextButton")({ ... }) and Flux.edit(box)({ ... }) property completions
		for label, marker, expected in [
			(
				"Flux.new TextButton props",
				'_acTable = Flux.new("TextButton")({',
				{"Text", "Size", "Active", "Activated"},
			),
			(
				"Reused TextButton constructor",
				"_acReused = makeButton({",
				{"Text", "Size", "Active", "Activated"},
			),
			(
				"Flux.edit TextBox props",
				"_acEdit = Flux.edit(box)({",
				{"Text", "Name", "PlaceholderText", "FocusLost"},
			),
		]:
			idx = next(i for i, l in enumerate(lines) if marker in l) + 1
			items = complete(client, uri, idx, 1)
			fields = {it["label"] for it in items if it.get("kind") in (5, 10)}
			leaked = fields & {
				"destroy",
				"clone",
				"remove",
				"findFirstChild",
				"isA",
				"isDescendantOf",
				"getChildren",
				"_Text",
				"_Name",
				"_destroy",
				"_clone",
				"_remove",
				"_TweenPosition",
				"_TweenSize",
				"_TweenSizeAndPosition",
				"_Destroy",
				"_Clone",
				"__ATTR",
				"__TAG",
				"__EVENT",
				"__REF",
				"__CLEAN",
				"AbsolutePosition",
				"AbsoluteSize",
				"AbsoluteRotation",
				"ClassName",
				"TextBounds",
				"TextFits",
				"GuiState",
				"ContentText",
				"SourceAssetId",
				"UniqueId",
				"ManualFocusRelease",
				"OverlayNativeInput",
				"SelectionRect2D",
				"ClippedRect",
			}
			missing = expected - fields
			print(f"{label}: {len(fields)} fields, {len(leaked)} leaked non-writable/methods/prefixes")
			if missing:
				failures.append(f"{label} missing expected fields: {sorted(missing)}")
			if leaked:
				failures.append(f"{label} leaked non-writable props, methods, or legacy keys: {sorted(leaked)}")

		# 4a. Component props, helper configs, string options, and node methods
		for label, marker, next_line, expected in [
			("Template row props", "_acRow = Row({", True, {"order", "onPick"}),
			("Flux.list config", "_acList = Flux.list({", True, {"gap", "direction", "align", "justify", "wraps"}),
			("TweenConfig.EasingStyle", 'EasingStyle = "', False, {"Linear", "Quad", "Cubic", "Elastic"}),
			("Flux.list align", 'align = "', False, {"start", "center", "end", "stretch"}),
			("Signal methods", "_acState = _sig:", False, {"get", "set", "update", "peek", "onObserved", "Destroy"}),
			("Spring methods", "_acSpring = Flux.spring(_sig):", False, {"impulse", "setVelocity", "snap", "Destroy"}),
		]:
			ln, col = pos_after(marker)
			labels = {it["label"] for it in complete(client, uri, *((ln + 1, 1) if next_line else (ln, col)))}
			if not expected <= labels:
				failures.append(f"{label} missing completions: {sorted(expected - labels)}")

		# 4b. Returned instance from Flux.new still exposes all readable and writable properties
		ln, col = pos_after("_okNew.")
		result_labels = {it["label"] for it in complete(client, uri, ln, col)}
		print(f"Flux.new result (TextButton): {len(result_labels)} member completions")
		if not {"AbsolutePosition", "AbsoluteSize", "ClassName", "TextBounds", "Size", "Text"} <= result_labels:
			failures.append("Flux.new result missing readable/writable TextButton members")

		# 4c. Flux.Clock.connect("") and Flux.Color. completions
		ln, col = pos_after('Flux.Clock.connect("')
		clock_labels = {it["label"] for it in complete(client, uri, ln, col)}
		print(f"Flux.Clock.connect: {sorted(clock_labels)}")
		if not {"PreRender", "RenderStepped", "PostSimulation", "Heartbeat"} <= clock_labels:
			failures.append(f"Flux.Clock.connect missing expected phases, got {sorted(clock_labels)}")

		ln, col = pos_after("Flux.Color.")
		color_labels = {it["label"] for it in complete(client, uri, ln, col)}
		print(f"Flux.Color: {len(color_labels)} member completions")
		if not {"ensureContrast", "contrast", "readable", "mix"} <= color_labels:
			failures.append(f"Flux.Color missing expected members, got {sorted(color_labels)}")

		# 5. Hovering a call site shows the docblock and no internal helper types.
		for hover_label, needle, forbidden_terms in [
			("Flux.new", "_okNew: TextButton = Flux.", ("ValidateClassName", "ExactKeys", "PropertiesTable")),
			("Flux.edit", "_acEdit = Flux.", ("ValidateClassName", "ExactKeys", "PropertiesTable")),
			("Flux.ref", "_okRef = Flux.", ("RefState", "CheckRef", "RefInstance")),
			("Flux.clean", "_okClean = Flux.", ("CheckCleanable",)),
			("Flux.property", "_okProp: Flux.Node<string> = Flux.", ("CheckPropKey",)),
			("State.set", "maybe:", ()),
			("SyncSignal.set", "coins:", ()),
			("Flux.changed", "_okChanged = Flux.", ()),
			("Flux.attr", "_okAttr: Flux.Node<unknown> = Flux.", ("Node<any>", "__fluxProp: any")),
			("Flux.store", "_okStore = Flux.", ()),
			("Flux.fromSignal", "_okFromSig = Flux.", ()),
			("Flux.portal", "_okPortal = Flux.", ()),
			("Flux.splitOwn", "_okSplitOwn, _okSplitRest = Flux.", ("pickWhere",)),
			("Flux.forKey", "_okForKey = Flux.", ()),
			("Flux.on", "_okOn = Flux.", ()),
			("Flux.listen", "_okListen = Flux.", ()),
		]:
			ln, col = pos_after(needle)
			hover_txt = hover(client, uri, ln, col)
			if DOC_LINK not in hover_txt:
				failures.append(f"{hover_label} call-site hover shows no documentation: {hover_txt[:200]!r}")
			for bad_term in (*forbidden_terms, "Namespace."):
				if bad_term in hover_txt:
					failures.append(f"{hover_label} hover contains forbidden term {bad_term!r}: {hover_txt[:200]}")

		# 6. Pull diagnostics on the valid probe lines (before _acNew): zero complexity or type errors.
		ac_start_line = pos_after("_acNew =")[0]
		probe_diags = pull_diagnostics(client, uri)
		valid_diags = [
			d
			for d in probe_diags
			if d["range"]["start"]["line"] < ac_start_line or "too complex" in d["message"].lower()
		]
		for d in valid_diags:
			failures.append(f"Unexpected diagnostic L{d['range']['start']['line'] + 1}: {d['message'][:200]}")

		# Require a local, readable diagnostic for each invalid write.
		err_code = """--!strict
const Flux = require("../../src")
const _bad = Flux.new "Frame" { Size = "wrong" }
const count = Flux.signal(0)
count:set("wrong")
const _get, write = Flux.createSignal(nil :: number?)
write("wrong")
const memo = Flux.createMemo(function() return count() end)
const _badRead: string = memo()
"""
		err_uri = (ROOT / "test/types/_lsp_err_virtual.luau").as_uri()
		client.send(
			{
				"jsonrpc": "2.0",
				"method": "textDocument/didOpen",
				"params": {"textDocument": {"uri": err_uri, "languageId": "luau", "version": 1, "text": err_code}},
			}
		)
		err_diags = pull_diagnostics(client, err_uri)
		error_lines = {d["range"]["start"]["line"] + 1 for d in err_diags if d.get("severity") == 1}
		if error_lines != {3, 5, 7, 9}:
			failures.append(f"Expected invalid property and reactive values on lines 3, 5, 7, 9, got {sorted(error_lines)}")
		for diag in err_diags:
			msg = diag["message"]
			if "*CYCLE*" in msg or "too complex" in msg.lower() or len(msg) > 350:
				failures.append(f"Unreadable diagnostic ({len(msg)} chars): {msg[:220]}")

		# 7. 40+ call nested stress probe: verify zero "too complex" errors, UI + non-UI completions, and print timing
		stress_code = make_stress_code(12)
		stress_lines = stress_code.splitlines()
		stress_uri = (ROOT / "test/types/_lsp_stress_virtual.luau").as_uri()
		client.send(
			{
				"jsonrpc": "2.0",
				"method": "textDocument/didOpen",
				"params": {"textDocument": {"uri": stress_uri, "languageId": "luau", "version": 1, "text": stress_code}},
			}
		)
		stress_checks = [
			("stress TextButton new", 'Flux.new "TextButton" {', 3, {"Text", "Size", "Activated"}),
			("stress TextBox edit", "Flux.edit(box) {", 1, {"Text", "PlaceholderText", "FocusLost"}),
			("stress AudioEcho new", 'Flux.new "AudioEcho" {', 1, {"WetLevel", "DryLevel"}),
			("stress AudioEcho edit", "Flux.edit(echo) {", 1, {"WetLevel", "DryLevel"}),
		]
		for s_label, s_marker, s_col, s_expect in stress_checks:
			s_idx = next(i for i, l in enumerate(stress_lines) if s_marker in l and stress_lines[i + 1].strip() == "") + 1
			s_items, s_ms = complete_timed(client, stress_uri, s_idx, s_col)
			s_fields = {it["label"] for it in s_items if it.get("kind") in (5, 10)}
			s_missing = s_expect - s_fields
			print(f"{s_label}: {len(s_fields)} fields ({s_ms:.1f} ms)")
			if s_missing:
				failures.append(f"{s_label} missing expected fields: {sorted(s_missing)}")

		# Pull diagnostics on the valid 40+ call stress file: must have zero diagnostics of any kind
		for d in pull_diagnostics(client, stress_uri):
			failures.append(f"Stress probe diagnostic L{d['range']['start']['line'] + 1}: {d['message'][:200]}")

		# Simulate one keystroke edit in the 40-call stress file and verify zero complexity errors
		btn_idx = (
			next(
				i
				for i, l in enumerate(stress_lines)
				if 'Flux.new "TextButton" {' in l and stress_lines[i + 1].strip() == ""
			)
			+ 1
		)
		mut = list(stress_lines)
		mut[btn_idx] = "\t\t\tTex"
		client.send(
			{
				"jsonrpc": "2.0",
				"method": "textDocument/didChange",
				"params": {
					"textDocument": {"uri": stress_uri, "version": 2},
					"contentChanges": [{"text": "\n".join(mut)}],
				},
			}
		)
		_, ks_ms = complete_timed(client, stress_uri, btn_idx, 6)
		print(f"stress 42-call keystroke: {ks_ms:.1f} ms")
		if ks_ms > KEYSTROKE_LIMIT_MS:
			failures.append(f"A keystroke below 40 Flux.new calls took {ks_ms:.0f} ms (limit {KEYSTROKE_LIMIT_MS} ms)")
		for d in pull_diagnostics(client, stress_uri):
			if "too complex" in d["message"].lower() or d["range"]["start"]["line"] not in (btn_idx - 1, btn_idx):
				failures.append(
					f"Stress probe keystroke diagnostic L{d['range']['start']['line'] + 1}: {d['message'][:200]}"
				)

	finally:
		client.close()

	failures += slow_call_shapes()
	failures += slow_keystrokes()
	# Nothing below is timed, so these can share the CPU.
	with ThreadPoolExecutor(max_workers=4) as pool:
		checks = [
			pool.submit(production_flag_errors),
			pool.submit(undocumented_failures, "FluxPrimitives", "packages/primitives"),
			pool.submit(undocumented_failures, "FluxInspect", "packages/inspect"),
			pool.submit(undocumented_failures, "Flux", "."),
			pool.submit(production_write_errors),
		]
		for check in checks:
			failures += check.result()

	if failures:
		for f in failures:
			print(f"FAIL: {f}", file=sys.stderr)
		return 1
	print("lsp_ux: ok")
	return 0


if __name__ == "__main__":
	raise SystemExit(main())
