#!/usr/bin/env python3
"""Stage a companion Roblox package (FluxPrimitives / FluxInspect) with @flux rewritten to ../Flux."""

from __future__ import annotations

import argparse
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile


def rewrite_flux_shim(text: str, label: str = "src/Flux.luau") -> str:
    """Rewrite the single require("@flux") import to require("../Flux") and guard against residual @flux tokens."""
    count = text.count('require("@flux")')
    if count != 1:
        raise RuntimeError(f'expected exactly 1 require("@flux") in {label}, found {count}')
    updated = text.replace('require("@flux")', 'require("../Flux")', 1)
    if "@flux" in updated:
        raise RuntimeError(f"residual @flux reference remained in staged {label}")
    return updated


def check_shim_parity(repo_root: Path) -> None:
    """Ensure companion Flux.luau runtime loaders stay byte-identical (excluding package name and type re-exports)."""
    shim_specs = (
        ("FluxPrimitives", repo_root / "packages" / "primitives" / "src" / "Flux.luau"),
        ("FluxInspect", repo_root / "packages" / "inspect" / "src" / "Flux.luau"),
    )
    normalized: dict[str, str] = {}
    for pkg_name, path in shim_specs:
        if not path.is_file():
            raise RuntimeError(f"missing companion shim: {path}")
        raw = path.read_text(encoding="utf-8")
        marker = "export type "
        idx = raw.find(marker)
        if idx == -1:
            raise RuntimeError(f"expected `{marker}` section in {path}")
        loader = raw[:idx]
        for required in ("WAIT_TIMEOUT", "watchPesdeFolder", "taskLib", 'FindFirstChild("roblox_packages")'):
            if required not in loader:
                raise RuntimeError(f"{path} is missing required shim guard `{required}`")
        rewrite_flux_shim(raw, str(path))
        normalized[pkg_name] = loader.replace(pkg_name, "<PKG>")

    if normalized["FluxPrimitives"] != normalized["FluxInspect"]:
        raise RuntimeError(
            "packages/primitives/src/Flux.luau and packages/inspect/src/Flux.luau runtime loaders drifted; "
            "keep their Roblox/pesde wait & fallback logic identical"
        )


def _allowed_temp_symlink_ancestors() -> set[Path]:
    """Return unresolved OS temp-dir prefixes that may legitimately be symlinks (e.g. macOS /tmp, /var, or $TMPDIR)."""
    allowed: set[Path] = set()
    candidates = [Path(tempfile.gettempdir())]
    if os.name == "posix":
        candidates.extend((Path("/tmp"), Path("/var/tmp")))
    for candidate in candidates:
        raw = Path(os.path.abspath(candidate))
        allowed.add(raw)
        allowed.update(raw.parents)
    return allowed


def stage_package(repo_root: Path, pkg_rel: str, out_dir: Path, *, smoke: bool = False) -> Path:
    pkg_dir = (repo_root / pkg_rel).resolve()
    if not pkg_dir.is_relative_to(repo_root):
        raise RuntimeError(f"package path escapes repository root: {pkg_rel}")
    for required in ("src", "default.project.json", "wally.toml", "LICENSE.md"):
        if not (pkg_dir / required).exists():
            raise RuntimeError(f"missing required path `{required}` in {pkg_rel}")
    src_flux_shim = pkg_dir / "src" / "Flux.luau"
    if not src_flux_shim.is_file():
        raise RuntimeError(f"missing src/Flux.luau shim in {pkg_rel}")
    updated_shim = rewrite_flux_shim(src_flux_shim.read_text(encoding="utf-8"), str(src_flux_shim))

    # Check the original path before resolution so symlinks into a checkout cannot slip past,
    # while still allowing standard OS temp-dir symlink ancestors (e.g. macOS /tmp -> private/tmp, /var -> private/var).
    raw_out = out_dir if out_dir.is_absolute() else Path.cwd() / out_dir
    allowed_symlink_parents = _allowed_temp_symlink_ancestors()
    if raw_out.is_symlink() or any(
        path.is_symlink() and path not in allowed_symlink_parents for path in raw_out.parents
    ):
        raise RuntimeError(f"staging output must not use a symlink: {out_dir}")
    out_dir = out_dir.resolve()
    if out_dir.is_relative_to(repo_root) or repo_root.is_relative_to(out_dir):
        raise RuntimeError(f"staging output overlaps repository: {out_dir}")
    if out_dir.exists() and (not out_dir.is_dir() or any(out_dir.iterdir())):
        raise RuntimeError(f"staging output must be a new or empty directory: {out_dir}")
    out_dir.mkdir(parents=True, exist_ok=True)

    shutil.copytree(pkg_dir / "src", out_dir / "src")
    for name in ("default.project.json", "wally.toml", "LICENSE.md", "README.md"):
        src_file = pkg_dir / name
        if src_file.is_file():
            shutil.copy2(src_file, out_dir / name)
    if (repo_root / "rokit.toml").is_file():
        # Rokit shims resolve rokit.toml from cwd when staging outside the repo.
        shutil.copy2(repo_root / "rokit.toml", out_dir / "rokit.toml")

    (out_dir / "src" / "Flux.luau").write_text(updated_shim, encoding="utf-8")

    if smoke:
        verify_staged_consumer(repo_root, out_dir, pkg_dir.name)

    return out_dir


def verify_staged_consumer(repo_root: Path, staged_dir: Path, pkg_name: str) -> None:
    """Verify the staged package's require("../Flux") shim resolves against a sibling Flux tree in bare Luau."""
    with tempfile.TemporaryDirectory(prefix=f"flux-stage-smoke-{pkg_name}-") as tmp:
        root = Path(tmp)
        shutil.copytree(repo_root / "src", root / "Flux")
        shutil.copytree(staged_dir / "src", root / pkg_name)
        if (repo_root / "rokit.toml").is_file():
            # Rokit shims resolve rokit.toml from cwd when running luau outside the repo.
            shutil.copy2(repo_root / "rokit.toml", root / "rokit.toml")
        probe = root / "smoke.luau"
        if pkg_name == "inspect":
            probe.write_text(
                'const Inspect = require("./inspect")\n'
                'assert(type(Inspect.ValueTypes) == "table", "staged FluxInspect ValueTypes loaded")\n'
                'assert(Inspect.ValueTypes.editable({ kind = "number" }) == true)\n'
                'assert(Inspect.ValueTypes.editable({ kind = "Vector3" }) == false)\n'
                'print("staged inspect smoke ok")\n',
                encoding="utf-8",
            )
        else:
            # Verify the Flux shim itself resolves ../Flux cleanly in standalone Luau (FluxPrimitives UI modules require Roblox).
            probe.write_text(
                f'const Flux = require("./{pkg_name}/Flux")\n'
                'const s = Flux.signal(1)\n'
                's:set(2)\n'
                'assert(s:peek() == 2, "staged Flux shim resolved sibling ../Flux")\n'
                f'print("staged {pkg_name} shim smoke ok")\n',
                encoding="utf-8",
            )
        try:
            proc = subprocess.run(
                ["luau", str(probe)],
                cwd=root,
                stdin=subprocess.DEVNULL,
                stdout=subprocess.PIPE,
                stderr=subprocess.STDOUT,
                text=True,
                timeout=30,
            )
        except subprocess.TimeoutExpired as exc:
            partial = exc.stdout or ""
            if isinstance(partial, bytes):
                partial = partial.decode("utf-8", errors="replace")
            if partial:
                print(partial, end="" if partial.endswith("\n") else "\n")
            raise RuntimeError(f"staged consumer smoke check timed out after 30s for {pkg_name}") from exc
        if proc.stdout:
            print(proc.stdout, end="" if proc.stdout.endswith("\n") else "\n")
        if proc.returncode != 0:
            raise RuntimeError(f"staged consumer smoke check failed for {pkg_name} (exit {proc.returncode})")


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--package", help="Package path relative to repo root (e.g. packages/primitives)")
    parser.add_argument("--out", type=Path, help="New or empty staging directory outside the repository")
    parser.add_argument("--smoke", action="store_true", help="Run a bare-Luau sibling ../Flux require smoke check")
    parser.add_argument(
        "--rewrite-shim",
        action="store_true",
        help="Read src/Flux.luau from stdin and write the @flux -> ../Flux rewritten shim to stdout",
    )
    parser.add_argument(
        "--check-shim-parity",
        action="store_true",
        help="Verify companion Flux.luau runtime loaders match across packages/primitives and packages/inspect",
    )
    args = parser.parse_args(argv)

    repo_root = Path(__file__).resolve().parents[2]
    if args.rewrite_shim:
        sys.stdout.write(rewrite_flux_shim(sys.stdin.read(), "stdin(src/Flux.luau)"))
        return 0
    if args.check_shim_parity:
        check_shim_parity(repo_root)
        print("companion Flux.luau shim parity ok")
        return 0
    if not args.package or args.out is None:
        parser.error("--package and --out are required unless --rewrite-shim or --check-shim-parity is passed")

    stage_package(repo_root, args.package, args.out, smoke=args.smoke)
    print(f"staged {args.package} -> {args.out}")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except Exception as exc:
        print(f"error: {exc}", file=sys.stderr)
        raise SystemExit(1)
