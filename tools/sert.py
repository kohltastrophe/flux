#!/usr/bin/env python3
"""sert bootstrapper: verifies and runs the pinned sert release pyz from sert.toml + sert.lock (stdlib only)."""

from __future__ import annotations

import sys

if sys.version_info < (3, 11):
    print(f"sert: needs Python 3.11 or newer; this is {sys.version.split()[0]} ({sys.executable})", file=sys.stderr)
    sys.exit(2)

import hashlib
import os
from pathlib import Path
import re
import signal
import subprocess
import tomllib

REPO = "kohltastrophe/sert"
DEFAULT_VERSION = "0.4.0"
HEX64 = re.compile(r"^[0-9a-fA-F]{64}$")
_RELEASE_CACHE: dict[tuple[str, str, str], dict[str, str]] = {}


def die(msg: str) -> None:
    print(f"sert: {msg}", file=sys.stderr)
    raise SystemExit(2)


def cache_dir() -> Path:
    if env := os.environ.get("SERT_CACHE"):
        return Path(env)
    if sys.platform == "win32":
        return Path(os.environ.get("LOCALAPPDATA") or Path.home() / "AppData/Local") / "sert"
    return (Path.home() / "Library/Caches/sert") if sys.platform == "darwin" else (Path(os.environ.get("XDG_CACHE_HOME") or Path.home() / ".cache") / "sert")


cache_root = cache_dir


def find_root(argv: list[str]) -> Path:
    for i, arg in enumerate(argv):
        if arg == "--root" and i + 1 < len(argv):
            return Path(argv[i + 1]).resolve()
        if arg.startswith("--root="):
            return Path(arg.split("=", 1)[1]).resolve()
    return Path(env).resolve() if (env := os.environ.get("SERT_ROOT")) else Path(__file__).resolve().parents[1]


def load_toml(path: Path) -> dict:
    try:
        return tomllib.loads(path.read_text(encoding="utf-8-sig")) if path.is_file() else {}
    except (OSError, tomllib.TOMLDecodeError, UnicodeDecodeError) as err:
        die(f"{path}: {err}")


def parse_sums(text: str, label: str) -> dict[str, str]:
    out: dict[str, str] = {}
    for raw in text.splitlines():
        if not (line := raw.strip()) or line.startswith("#"):
            continue
        parts = line.split(None, 1)
        if len(parts) != 2 or not HEX64.fullmatch(parts[0]):
            die(f"{label}: malformed SHA256SUMS line: {raw!r}")
        out[Path(parts[1].lstrip("*").strip()).name] = parts[0].lower()
    if not out:
        die(f"{label}: empty SHA256SUMS")
    return out


def lock_sha_for_pyz(root: Path, version: str) -> str | None:
    lp = root / "sert.lock"
    if not lp.is_file():
        return None
    data = load_toml(lp)
    ver, assets = data.get("version"), data.get("assets")
    if not isinstance(ver, str) or not isinstance(assets, dict):
        die("sert.lock: invalid lockfile structure")
    for ent in assets.values():
        if not isinstance(ent, dict) or not HEX64.fullmatch(str(ent.get("sha256", ""))):
            die("sert.lock: invalid asset sha256 entry")
    if ver.strip() != version:
        return None
    pe = assets.get("sert.pyz") or assets.get(f"sert-{version}.pyz")
    return str(pe["sha256"]).lower() if isinstance(pe, dict) else None


def fetch_bytes(url: str, repo: str, tag: str, asset_name: str) -> bytes:
    import http.client, json, ssl, urllib.error, urllib.parse, urllib.request

    class _DropAuth(urllib.request.HTTPRedirectHandler):
        def redirect_request(self, req, fp, code, msg, headers, newurl):
            r = super().redirect_request(req, fp, code, msg, headers, newurl)
            if r and urllib.parse.urlparse(req.full_url).netloc != urllib.parse.urlparse(newurl).netloc:
                r.headers.pop("Authorization", None); r.unredirected_hdrs.pop("Authorization", None)
            return r

    def _read_exact(resp) -> bytes:
        data = resp.read()
        cl = resp.headers.get("Content-Length") if getattr(resp, "headers", None) else None
        if cl and cl.isdigit() and len(data) < int(cl):
            raise http.client.IncompleteRead(data, int(cl) - len(data))
        return data

    token, host, api_base = os.environ.get("GITHUB_TOKEN", "").strip(), urllib.parse.urlparse(url).netloc.lower(), os.environ.get("SERT_GITHUB_API_URL", "").strip().rstrip("/")
    opener = urllib.request.build_opener(_DropAuth)
    try:
        if token and (host == "github.com" or bool(api_base)):
            base = api_base or "https://api.github.com"
            key = (base, repo, tag)
            if key not in _RELEASE_CACHE:
                with opener.open(urllib.request.Request(f"{base}/repos/{repo}/releases/tags/{tag}", headers={"User-Agent": "sert-stub", "Accept": "application/vnd.github+json", "Authorization": f"Bearer {token}"}), timeout=60) as resp:
                    payload = json.loads(_read_exact(resp).decode("utf-8"))
                _RELEASE_CACHE[key] = {str(a["name"]): str(a["url"]) for a in payload.get("assets", ()) if isinstance(a, dict) and a.get("name") and a.get("url")}
            if not (asset_url := _RELEASE_CACHE[key].get(asset_name)):
                die(f"asset {asset_name!r} not found in release {repo}@{tag}")
            req = urllib.request.Request(asset_url, headers={"User-Agent": "sert-stub", "Accept": "application/octet-stream", "Authorization": f"Bearer {token}"})
        else:
            req = urllib.request.Request(url, headers={"User-Agent": "sert-stub", **({"Authorization": f"Bearer {token}"} if token and host in ("github.com", "api.github.com") else {})})
        with opener.open(req, timeout=120) as resp:
            return _read_exact(resp)
    except (OSError, ValueError, urllib.error.URLError, http.client.HTTPException) as err:
        hint = (
            " (check system CA certificates / SSL_CERT_FILE or corporate proxy settings)" if isinstance(err, urllib.error.URLError) and isinstance(err.reason, ssl.SSLError)
            else (" (check [sert].version / [sert].repo, or set GITHUB_TOKEN for private repos)" if isinstance(err, urllib.error.HTTPError) and err.code in (401, 403, 404) and "github" in url.lower()
            else (" (check network / HTTPS_PROXY, or pass --offline if cached)" if isinstance(err, urllib.error.URLError) else ""))
        )
        die(f"download failed ({url}): {repr(err) if isinstance(err, http.client.IncompleteRead) else err}{hint}")


def ensure_verified_pyz(root: Path, repo: str, version: str, offline: bool) -> Path:
    cli_dir, name, tag = cache_dir() / "cli", f"sert-{version}.pyz", f"v{version}"
    pyz, sums_file, locked_sha = cli_dir / name, cli_dir / f"sert-{version}.SHA256SUMS", lock_sha_for_pyz(root, version)
    base = os.environ.get("SERT_GITHUB_URL", "https://github.com").rstrip("/")
    sums_url, pyz_url = f"{base}/{repo}/releases/download/{tag}/SHA256SUMS", f"{base}/{repo}/releases/download/{tag}/{name}"
    if pyz.is_file():
        actual = hashlib.sha256(pyz.read_bytes()).hexdigest()
        expected = locked_sha or (parse_sums(sums_file.read_text(encoding="utf-8"), str(sums_file)).get(name) if sums_file.is_file() else None)
        if expected is None:
            if offline:
                die(f"cannot verify cached {name} in --offline mode without sert.lock or cached SHA256SUMS")
            sb = fetch_bytes(sums_url, repo, tag, "SHA256SUMS")
            if expected := parse_sums(sb.decode("utf-8", errors="replace"), sums_url).get(name):
                sums_file.write_bytes(sb)
        if not expected or actual != expected:
            die(f"SHA-256 verification failed for {name}: expected {expected}, got {actual}")
        return pyz
    if offline:
        die(f"{name} is not cached and --offline was passed")
    import tempfile
    cli_dir.mkdir(parents=True, exist_ok=True)
    sb = fetch_bytes(sums_url, repo, tag, "SHA256SUMS")
    if not (expected := parse_sums(sb.decode("utf-8", errors="replace"), sums_url).get(name)):
        die(f"SHA256SUMS for {tag} has no entry for {name}")
    if locked_sha and locked_sha != expected:
        die(f"SHA-256 mismatch between sert.lock ({locked_sha}) and SHA256SUMS ({expected}) for {name}")
    print(f"sert: downloading {name}", file=sys.stderr)
    data = fetch_bytes(pyz_url, repo, tag, name)
    if (actual := hashlib.sha256(data).hexdigest()) != expected:
        die(f"SHA-256 verification failed for {name}: expected {expected}, got {actual}")
    tmp = tempfile.NamedTemporaryFile(dir=cli_dir, prefix=f".{name}.", delete=False)
    try:
        tmp.write(data); tmp.close(); os.chmod(tmp.name, 0o755); os.replace(tmp.name, pyz); sums_file.write_bytes(sb)
    except BaseException:
        if os.path.exists(tmp.name):
            os.unlink(tmp.name)
        raise
    return pyz


def _exec_child(cmd: list[str], env: dict[str, str]) -> int:
    proc = subprocess.Popen(cmd, env=env)
    if hasattr(signal, "SIGTERM"):
        signal.signal(signal.SIGTERM, lambda s, _f: proc.poll() is None and proc.terminate())
    try:
        rc = proc.wait()
    except KeyboardInterrupt:
        try:
            proc.wait(timeout=5)
        except subprocess.TimeoutExpired:
            proc.kill()
        rc = proc.returncode if proc.returncode is not None else 130
    return 128 + (-rc) if rc < 0 else rc


def _run_checkout(checkout: Path, argv: list[str], env: dict[str, str]) -> int:
    py_dir = checkout / "python"
    if not (py_dir / "sert" / "__main__.py").is_file():
        die(f"sert checkout not found at {checkout}")
    return _exec_child([sys.executable, "-P", "-m", "sert", *argv], {**env, "PYTHONPATH": str(py_dir) + (os.pathsep + p if (p := env.get("PYTHONPATH")) else "")})


def _first_command(argv: list[str]) -> str | None:
    skip = False
    for a in argv:
        if skip:
            skip = False
        elif a == "--root":
            skip = True
        elif not a.startswith("-"):
            return a
    return None


def main() -> int:
    argv, root, py_name = sys.argv[1:], find_root(sys.argv[1:]), ("python3" if os.name != "nt" else "python")
    env = {**os.environ, "SERT_ROOT": str(root), "SERT_PYTHON": os.environ.get("SERT_PYTHON") or py_name}
    if source := os.environ.get("SERT_SOURCE"):
        return _run_checkout(Path(os.path.expanduser(source)).resolve(), argv, env)
    shared, local = load_toml(root / "sert.toml"), load_toml(root / "sert.local.toml")
    if os.environ.get("CI", "").strip().lower() not in ("1", "true", "yes"):
        ov = {**(shared.get("override") or {}), **(local.get("override") or {})}
        if isinstance(ov, dict) and ov.get("sert"):
            return _run_checkout((root / os.path.expanduser(str(ov["sert"]))).resolve(), argv, env)
    cfg = {**(shared.get("sert") or {}), **(local.get("sert") or {})}
    if not (version := str(cfg.get("version", "")).strip()):
        if (root / "python" / "sert" / "__main__.py").is_file():
            return _run_checkout(root, argv, env)
        if _first_command(argv) == "init":
            version = DEFAULT_VERSION
        elif not (root / "sert.toml").is_file():
            die(f"no sert.toml found in {root} (run `{py_name} tools/sert.py init --fetch` to create one, or set SERT_SOURCE)")
        else:
            die(f'missing [sert].version in {root / "sert.toml"} (add `[sert]` with `version = "{DEFAULT_VERSION}"` or set SERT_SOURCE)')
    repo = str(cfg.get("repo") or REPO).strip()
    offline = "--offline" in argv or os.environ.get("SERT_OFFLINE", "").strip().lower() in ("1", "true", "yes")
    return _exec_child([sys.executable, "-P", str(ensure_verified_pyz(root, repo, version, offline=offline)), *argv], env)


if __name__ == "__main__":
    raise SystemExit(main())
