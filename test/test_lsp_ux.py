#!/usr/bin/env python3
"""Read-only `luau-lsp` autocomplete, hover, and solver-complexity regression check for Flux."""

from __future__ import annotations

import argparse
import json
import os
import pathlib
import statistics
import subprocess
import sys
import time

ROOT = pathlib.Path(__file__).resolve().parent.parent
DEFS = ROOT / ".sert/types/globalTypes.d.luau"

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

const _acNew = Flux.new("")
const _acFind = Flux.Find.ChildClass("")
const _acProp = Flux.property(box, "")
const _acTable = Flux.new("TextButton")({
	
})
const _acEdit = Flux.edit(box)({
	
})
"""


def make_stress_code(rows: int) -> str:
	blocks = "\n".join(
		f"""\t\tFlux.new "Frame" {{
\t\t\tName = "Row{i}",
\t\t\tSize = UDim2.fromOffset(300, 40),
\t\t\tFlux.new "TextLabel" {{ Text = label, Size = UDim2.fromScale(0.6, 1) }},
\t\t\tFlux.new "TextButton" {{ Text = "Go", Activated = function() count(count() + 1) end }},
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
	def __init__(self) -> None:
		self.proc = subprocess.Popen(
			["luau-lsp", "lsp", f"--definitions={DEFS}", "--flag:LuauSolverV2=true"],
			stdin=subprocess.PIPE,
			stdout=subprocess.PIPE,
			stderr=subprocess.PIPE,
			cwd=ROOT,
		)
		self._id = 0
		self.diags: dict[str, list[dict]] = {}

	def send(self, msg: dict) -> None:
		assert self.proc.stdin is not None
		body = json.dumps(msg).encode("utf-8")
		self.proc.stdin.write(f"Content-Length: {len(body)}\r\n\r\n".encode("ascii") + body)
		self.proc.stdin.flush()

	def request(self, method: str, params: dict) -> dict:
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
				return data

	def close(self) -> None:
		self.proc.terminate()
		try:
			self.proc.wait(timeout=5)
		except subprocess.TimeoutExpired:
			self.proc.kill()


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


def run_bench(runs: int) -> int:
	if not DEFS.exists():
		print(f"FAIL: missing {DEFS} (run `python3 tools/sert.py fetch`)", file=sys.stderr)
		return 1

	for rows in (4, 12):
		code = make_stress_code(rows)
		lines = code.splitlines()
		idx_btn = next(i for i, l in enumerate(lines) if 'Flux.new "TextButton" {' in l and lines[i + 1].strip() == "") + 1
		calls = rows * 3 + 6
		client = LspClient()
		try:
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
			_, warm_ms = complete_timed(client, uri, idx_btn, 3)
			prefixes = ["T", "Te", "Tex", "Text", "TextC", "TextCo", "TextCol"][: max(1, runs)]
			keystroke_ms: list[float] = []
			for ver, prefix in enumerate(prefixes, start=2):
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
				_, ms = complete_timed(client, uri, idx_btn, 3 + len(prefix))
				keystroke_ms.append(ms)
			med = statistics.median(keystroke_ms)
			print(
				f"bench ({calls:2d} calls, {len(fields)} fields): "
				f"cold={cold_ms:7.1f}ms | warm={warm_ms:5.1f}ms | "
				f"keystroke median={med:6.1f}ms min={min(keystroke_ms):5.1f}ms max={max(keystroke_ms):5.1f}ms"
			)
		finally:
			client.close()
	return 0


def main() -> int:
	parser = argparse.ArgumentParser(description="Flux luau-lsp autocomplete, hover, and latency check.")
	parser.add_argument("--bench", action="store_true", help="Run repeatable keystroke latency benchmarks")
	parser.add_argument("--runs", type=int, default=5, help="Keystroke samples per benchmark tier (default: 5)")
	args = parser.parse_args()
	if args.bench:
		return run_bench(args.runs)

	if not DEFS.exists():
		print(f"FAIL: missing {DEFS} (run `python3 tools/sert.py fetch`)", file=sys.stderr)
		return 1

	client = LspClient()
	failures: list[str] = []
	try:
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

		# 3. Flux.property(box, "") -> >= 80 real TextBox properties, zero methods/signals
		ln, col = pos_after('Flux.property(box, "')
		prop_labels = {it["label"] for it in complete(client, uri, ln, col)}
		print(f"Flux.property(box): {len(prop_labels)} property completions")
		bad_prop_leaks = prop_labels & {"Destroy", "destroy", "Clone", "clone", "Changed", "Focused", "FocusLost"}
		if len(prop_labels) < 80 or not {"Text", "Name", "AbsoluteSize", "Visible", "TextColor3"} <= prop_labels:
			failures.append(f"Flux.property expected >=80 TextBox props, got {len(prop_labels)}")
		if bad_prop_leaks:
			failures.append(f"Flux.property leaked methods/signals: {sorted(bad_prop_leaks)}")

		# 4. Flux.new("TextButton")({ ... }) and Flux.edit(box)({ ... }) property completions
		for label, marker, expected in [
			(
				"Flux.new TextButton props",
				'_acTable = Flux.new("TextButton")({',
				{"Text", "Size", "Activated"},
			),
			(
				"Flux.edit TextBox props",
				"_acEdit = Flux.edit(box)({",
				{"Text", "PlaceholderText", "FocusLost"},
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
			}
			missing = expected - fields
			print(f"{label}: {len(fields)} fields, {len(leaked)} leaked methods/prefixes")
			if missing:
				failures.append(f"{label} missing expected fields: {sorted(missing)}")
			if leaked:
				failures.append(f"{label} leaked methods or _Prop keys: {sorted(leaked)}")

		# 5. Hover on Flux.new and Flux.edit should be concise and readable
		for hover_label, needle in [
			("Flux.new", "_okNew: TextButton = Flux."),
			("Flux.edit", "_acEdit = Flux."),
		]:
			ln, col = pos_after(needle)
			hover_resp = client.request(
				"textDocument/hover",
				{"textDocument": {"uri": uri}, "position": {"line": ln, "character": col}},
			)
			hover_contents = (hover_resp.get("result") or {}).get("contents")
			hover_txt = hover_contents["value"] if isinstance(hover_contents, dict) else str(hover_contents)
			if not hover_contents or not hover_txt.strip():
				failures.append(f"{hover_label} hover did not return documentation")
			elif "ValidateClassName" in hover_txt or '"Frame"' in hover_txt:
				failures.append(f"{hover_label} hover still contains legacy hack: {hover_txt[:200]}")

		# 6. Check diagnostics on the valid probe lines (lines 1..21) — zero complexity errors or type errors!
		valid_diags = [
			d
			for d in client.diags.get(uri, [])
			if d["range"]["start"]["line"] < 21 or "too complex" in d["message"].lower()
		]
		for d in valid_diags:
			failures.append(f"Unexpected diagnostic L{d['range']['start']['line'] + 1}: {d['message'][:200]}")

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
		for d in client.diags.get(stress_uri, []):
			if "too complex" in d["message"].lower():
				failures.append(f"Stress probe complexity error L{d['range']['start']['line'] + 1}: {d['message'][:200]}")

	finally:
		client.close()

	if failures:
		for f in failures:
			print(f"FAIL: {f}", file=sys.stderr)
		return 1
	print("lsp_ux: ok")
	return 0


if __name__ == "__main__":
	raise SystemExit(main())
