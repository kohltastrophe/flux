"""Compare the working tree with tagged releases in the upstream Luau Reactivity Benchmark."""

import argparse
import json
import math
from pathlib import Path
import shutil
import statistics
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
VERSIONS = {"flux052": "v0.5.2", "flux060": "v0.6.0", "candidate": None}


def stage(benchmark, work, versions=VERSIONS):
    for directory in ("bench", "adapters", "Packages"):
        shutil.copytree(benchmark / directory, work / directory)
    for filename in ("benchmark.py", "chart.py", "assemble.py", "wally.toml", "wally.lock"):
        shutil.copy(benchmark / filename, work)
    if (ROOT / "rokit.toml").is_file():
        shutil.copy2(ROOT / "rokit.toml", work / "rokit.toml")
    shutil.copy(benchmark / ".luaurc", work / ".luaurc")
    adapter = (benchmark / "adapters/flux.luau").read_text()
    if 'require("@flux")' not in adapter:
        raise ValueError("Expected the upstream @flux adapter")
    adapter_aliases = {}
    for name, tag in versions.items():
        dest = work / name
        if tag:
            dest.mkdir()
            data = subprocess.check_output(["git", "archive", tag, "src"], cwd=ROOT)
            subprocess.run(["tar", "-xf", "-", "-C", dest], input=data, check=True)
        else:
            shutil.copytree(ROOT / "src", dest / "src")
        adapter_aliases[name] = f"../{name}/src"
        (work / "adapters" / f"{name}.luau").write_text(adapter.replace("@flux", f"@{name}"))
    (work / "adapters" / ".luaurc").write_text(json.dumps({"aliases": adapter_aliases}))


def compare(rows, versions=VERSIONS):
    times = {name: {} for name in versions}
    for row in rows:
        key = row["suite"], row["test"]
        values = times[row["framework"]]
        seconds = row["seconds"]
        if row["status"] != "ok" or not seconds or seconds <= 0 or not math.isfinite(seconds) or key in values:
            raise ValueError(f"Invalid or duplicate measurement: {row}")
        values[key] = seconds
    current = times.pop("candidate")
    if len(current) != 23 or any(values.keys() != current.keys() for values in times.values()):
        raise ValueError("Expected all 23 timed rows for each Flux version")
    for name, baseline in times.items():
        ratios = {key: current[key] / baseline[key] for key in current}
        ratio = statistics.geometric_mean(ratios.values())
        wins = sum(value < 1 for value in ratios.values())
        ties = sum(value == 1 for value in ratios.values())
        print(f"Candidate time vs {versions[name]} across 23 rows: {ratio:.4f}x ({ratio - 1:+.2%})")
        print(f"  {wins} faster, {ties} tied, {len(ratios) - wins - ties} slower")
        for (suite, test), value in sorted(ratios.items(), key=lambda item: -item[1]):
            if value > 1:
                print(f"  {suite}/{test} {value - 1:+.2%}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("benchmark", type=Path, help="assembled luau-reactivity-benchmark checkout")
    parser.add_argument("--passes", type=int, default=3, help="benchmark passes per version (default: 3)")
    parser.add_argument("--baseline", choices=[tag for tag in VERSIONS.values() if tag],
                        help="compare only with this tag (default: both releases)")
    parser.add_argument("--out", type=Path, required=True, help="fresh directory for upstream JSON files")
    args = parser.parse_args()
    if args.passes < 1 or args.out.exists():
        parser.error("Use a positive pass count and a fresh output directory")
    versions = {name: tag for name, tag in VERSIONS.items() if not tag or not args.baseline or tag == args.baseline}
    with tempfile.TemporaryDirectory() as tmp:
        work = Path(tmp)
        stage(args.benchmark.resolve(), work, versions)
        command = [sys.executable, "benchmark.py", "--filter", *versions]
        subprocess.run([*command, "--verify"], cwd=work, check=True)
        subprocess.run([*command, "--passes", str(args.passes), "--write"], cwd=work, check=True)
        args.out.mkdir(parents=True)
        for filename in ("results.json", "memory.json"):
            shutil.copy(work / "bench" / filename, args.out)
        compare(json.loads((args.out / "results.json").read_text()), versions)


if __name__ == "__main__":
    main()
