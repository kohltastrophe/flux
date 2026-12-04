#!/usr/bin/env python3
"""Read-only `luau-lsp` autocomplete, hover, and solver-complexity regression check for Flux."""

from __future__ import annotations

import json
import os
import pathlib
import subprocess
import sys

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
	__ATTR = { Kind = "Btn" },
})
const _okDynNew: Instance = Flux.new(dyn)({ Name = "Dyn" })
const _okProp: Flux.Node<string> = Flux.property(box, "Text")
const _okAttr: Flux.Node<unknown> = Flux.property(box, "$Health")
const _okTag: Flux.Node<boolean> = Flux.property(box, "#Active")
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


def complete(client: LspClient, uri: str, line: int, col: int) -> list[dict]:
	resp = client.request(
		"textDocument/completion",
		{"textDocument": {"uri": uri}, "position": {"line": line, "character": col}},
	)
	res = resp.get("result") or []
	return res["items"] if isinstance(res, dict) else res


def main() -> int:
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
			("Flux.new TextButton props", '_acTable = Flux.new("TextButton")({', {"Text", "Size", "Activated", "__ATTR", "__EVENT", "__TAG", "__REF", "__CLEAN", "_Text"}),
			("Flux.edit TextBox props", "_acEdit = Flux.edit(box)({", {"Text", "PlaceholderText", "FocusLost", "__ATTR", "__EVENT", "_Text"}),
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
				"_destroy",
				"_clone",
				"_remove",
				"_TweenPosition",
				"_TweenSize",
				"_TweenSizeAndPosition",
				"_Destroy",
				"_Clone",
			}
			missing = expected - fields
			print(f"{label}: {len(fields)} fields, {len(leaked)} leaked methods")
			if missing:
				failures.append(f"{label} missing expected fields: {sorted(missing)}")
			if leaked:
				failures.append(f"{label} leaked Instance methods: {sorted(leaked)}")

		# 5. Hover on Flux.new should be concise and readable (no ValidateClassName / "Frame" hack)
		ln, col = pos_after("_okNew: TextButton = Flux.")
		hover_resp = client.request(
			"textDocument/hover",
			{"textDocument": {"uri": uri}, "position": {"line": ln, "character": col}},
		)
		hover_contents = (hover_resp.get("result") or {}).get("contents")
		hover_txt = hover_contents["value"] if isinstance(hover_contents, dict) else str(hover_contents)
		if "ValidateClassName" in hover_txt or '"Frame"' in hover_txt:
			failures.append(f"Flux.new hover still contains legacy ValidateClassName/Frame hack: {hover_txt[:200]}")

		# 6. Check diagnostics on the valid probe lines (lines 1..21) — zero complexity errors or type errors!
		valid_diags = [
			d
			for d in client.diags.get(uri, [])
			if d["range"]["start"]["line"] < 21 or "too complex" in d["message"].lower()
		]
		for d in valid_diags:
			failures.append(f"Unexpected diagnostic L{d['range']['start']['line'] + 1}: {d['message'][:200]}")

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
