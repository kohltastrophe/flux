"""Compare Graph from the working tree and release tags using the same Luau CLI."""
import argparse
import csv
from pathlib import Path
import random
import shutil
import statistics
import subprocess
import tempfile


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--history", action="store_true", help="include all tags since v0.3.0")
    parser.add_argument("--rounds", type=int, default=11, help="number of randomized benchmark rounds (default: 11)")
    parser.add_argument("--samples", type=Path, required=True, help="fresh CSV output path (must not exist)")
    args = parser.parse_args()
    if args.rounds < 1:
        parser.error("rounds must be positive")
    tags = ["v0.5.2", "next"]
    if args.history:
        tags = ["v0.3.0", "v0.4.0", "v0.5.0", "v0.5.1", "v0.5.2", "v0.6.0", "next"]
    root = Path(__file__).resolve().parents[1]
    rng = random.Random(52)
    values = {}
    with tempfile.TemporaryDirectory() as tmp, args.samples.open("x", newline="") as stream:
        w = csv.writer(stream)
        w.writerow(["mode", "version", "workload", "round", "ns"])
        if (root / "rokit.toml").is_file():
            shutil.copy2(root / "rokit.toml", Path(tmp) / "rokit.toml")
        for tag in tags:
            dest = Path(tmp) / tag
            dest.mkdir()
            if tag == "next":
                shutil.copytree(root / "src", dest / "src")
            else:
                data = subprocess.check_output(["git", "archive", tag, "src"], cwd=root)
                subprocess.run(["tar", "-xf", "-", "-C", dest], input=data, check=True)
            shutil.copy(root / "tools" / "graph.luau", dest)
        for i in range(args.rounds):
            jobs = [(tag, mode) for tag in tags for mode in ("VM", "codegen")]
            rng.shuffle(jobs)
            for tag, mode in jobs:
                cmd = ["luau"]
                if mode == "codegen":
                    cmd.append("--codegen")
                cmd.append(Path(tmp) / tag / "graph.luau")
                lines = subprocess.check_output(cmd, cwd=Path(tmp), timeout=30, text=True).splitlines()
                if len(lines) != 26 or any("FAIL" in s for s in lines):
                    raise RuntimeError((tag, mode, lines))
                for line in lines:
                    test, ns = line.split()
                    values.setdefault((mode, test, tag), []).append(float(ns))
                    w.writerow([mode, tag, test, i + 1, ns])
            stream.flush()
    print("mode,ns/update," + ",".join(tags) + ",next vs 0.5.2 (%)")
    for mode, test in sorted({(m, t) for m, t, _ in values}):
        med = [statistics.median(values[mode, test, tag]) for tag in tags]
        delta = 100 * (med[-1] / med[tags.index("v0.5.2")] - 1)
        print(mode, test, *[round(v, 1) for v in med], round(delta, 1), sep=",")


if __name__ == "__main__":
    main()
