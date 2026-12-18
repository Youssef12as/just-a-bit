#!/usr/bin/env python3
"""Validate the release ZIP files as a recipient would receive them.

    python scripts/release/check_release.py --zips DIR --work DIR [--ta-cases DIR]
                                            [--packages CPU-Optimized,CPU-DSP-Only,CPU-Reference]
                                            [--deep] [--no-gui]

For each <name>.zip in --zips (with SHA256SUMS.txt next to them):
  1. its SHA-256 must match SHA256SUMS.txt;
  2. it is extracted with Windows' own Expand-Archive (not Python) into a new
     folder "<work>/<name> extracted/", a path with spaces;
  3. scripts/release/validate.py runs on the extracted tree with everything:
     the 28 verification programs and the package programs in both prediction
     modes, the external program, waves, the GUI, negative controls, both
     Quartus revisions compiled in place, and the independence check (no file
     of this repository compiled or read). With --ta-cases, the five original
     TA sources are imported with the package's own import step and every
     case runs through its DO file in both modes, plus the live-edit workflow
     and the GUI Memory window. Evidence goes to "<work>/<name> evidence/",
     outside the package.
With --deep, each ZIP is also extracted under a long parent folder (the
longest the package README allows) and its static revision is simulated and
compiled there.

Then the extracted packages are compared file by file, pair by pair: RTL,
testbench, simulation scripts, assembler, programs and TA case files must be
identical; the .qsf files may differ only in the USE_SYNC_RF and USE_DSP_SHIFT
lines.

Writes <work>/release_validation.json and, with --ta-cases, <work>/matrix.csv
(archive, profile, mode, case, inputs, expected, actual, cycles, result,
evidence). Exit code 0 only if all of it passed.
"""
from __future__ import annotations

import argparse
import csv
import itertools
import json
import re
import shutil
import subprocess
import sys
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import validate  # noqa: E402

SHARED = ("rtl/", "simulation/", "assembler/assembler.py", "assembler/__init__.py", "assembler/__main__.py",
          "assembler/README.md", "programs/", "cases/")
GENERIC_LINES = ("set_parameter -name USE_SYNC_RF ", "set_parameter -name USE_DSP_SHIFT ")


def expand(zip_path: Path, target: Path) -> None:
    if target.exists():
        shutil.rmtree(target)
    target.mkdir(parents=True)
    ps = (f"Expand-Archive -LiteralPath '{zip_path}' -DestinationPath '{target}' -Force")
    proc = subprocess.run(["powershell", "-NoProfile", "-NonInteractive", "-Command", ps],
                          capture_output=True, text=True, stdin=subprocess.DEVNULL)
    if proc.returncode:
        raise SystemExit(f"Expand-Archive failed for {zip_path}: {proc.stderr}")


def compare_packages(a: Path, b: Path) -> dict:
    fa = json.loads((a / "RELEASE.json").read_text())["files"]
    fb = json.loads((b / "RELEASE.json").read_text())["files"]
    shared = sorted(f for f in set(fa) | set(fb) if f.startswith(SHARED))
    differ = [f for f in shared if fa.get(f) != fb.get(f)]
    qsf = {}
    for name in ("processor.qsf", "processor_dynamic.qsf"):
        la = (a / "quartus" / name).read_text().splitlines()
        lb = (b / "quartus" / name).read_text().splitlines()
        qsf[name] = sorted(set(la) ^ set(lb))
    qsf_ok = all(all(l.startswith(GENERIC_LINES) for l in d) and len(d) in (2, 4) for d in qsf.values())
    revision_same = (json.loads((a / "RELEASE.json").read_text())["source_revision"]
                     == json.loads((b / "RELEASE.json").read_text())["source_revision"])
    only = sorted(set(fa) ^ set(fb))
    return {"pair": f"{a.name} / {b.name}",
            "result": "PASS" if not differ and qsf_ok and revision_same and not only else "FAIL",
            "shared_files_compared": len(shared), "shared_files_different": differ,
            "qsf_differences": qsf, "same_source_revision": revision_same, "files_in_only_one": only}


def deep_test(zip_path: Path, work: Path, name: str, ev: Path) -> dict:
    """Extract under the longest parent folder the README allows and simulate
    and compile the static revision there."""
    readme = None
    with __import__("zipfile").ZipFile(zip_path) as zf:
        readme = zf.read(f"{name}/README.md").decode()
    limit = int(re.search(r"under (\d+)\s+characters", readme)[1])
    base = work / "deep path test"
    pad = limit - len(str(base)) - 1
    if pad < 1:
        return {"result": "UNRUN", "reason": f"work folder already longer than the limit {limit}"}
    parent = base / ("d" * pad)
    expand(zip_path, parent)
    pkg = parent / name
    run = validate.run_do(pkg, ev, "deep_sort8_static", pkg / "programs" / "sort8.asm", "static")
    sim_ok = run.rc == 0 and "RUN: PASS" in run.log
    qdir = pkg / "quartus"
    log = ev / "deep_quartus.log"
    with log.open("w") as fh:
        code = subprocess.run([validate.load_build().quartus("quartus_sh"), "--flow", "compile", "processor", "-c",
                               "processor"], cwd=qdir, stdout=fh, stderr=subprocess.STDOUT,
                              stdin=subprocess.DEVNULL).returncode
    longest = max((str(p) for p in parent.rglob("*")), key=len)
    out = {"parent_folder_length": len(str(parent)), "readme_limit": limit, "simulation": "PASS" if sim_ok else "FAIL",
           "quartus_exit": code, "sof": (qdir / "output_files" / "processor.sof").is_file(),
           "longest_full_path_length": len(longest)}
    out["result"] = "PASS" if sim_ok and code == 0 and out["sof"] and len(longest) <= 259 else "FAIL"
    shutil.rmtree(base, ignore_errors=True)
    return out


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--zips", type=Path, required=True)
    parser.add_argument("--work", type=Path, required=True)
    parser.add_argument("--packages", default="CPU-Optimized,CPU-DSP-Only,CPU-Reference")
    parser.add_argument("--ta-cases", type=Path, default=None,
                        help="folder with the five original TA test-case sources (not shipped in the packages)")
    parser.add_argument("--deep", action="store_true")
    parser.add_argument("--no-gui", action="store_true")
    args = parser.parse_args()
    work = args.work.resolve()
    if validate.ROOT in work.parents or work == validate.ROOT:
        raise SystemExit("--work must be outside the repository, so that the independence check means something")
    work.mkdir(parents=True, exist_ok=True)
    sums = dict(reversed(l.split("  ", 1)) for l in (args.zips / "SHA256SUMS.txt").read_text().splitlines() if l)
    summary = {"started": time.strftime("%Y-%m-%d %H:%M:%S"), "work": validate.posix(work), "packages": {}}
    extracted = {}
    matrix = []
    for name in [n.strip() for n in args.packages.split(",") if n.strip()]:
        zip_path = (args.zips / f"{name}.zip").resolve()
        digest = validate.sha256(zip_path)
        entry = {"zip": zip_path.name, "bytes": zip_path.stat().st_size, "sha256": digest,
                 "sha256_matches_SHA256SUMS": sums.get(zip_path.name) == digest}
        target = work / f"{name} extracted"
        expand(zip_path, target)
        pkg = target / name
        extracted[name] = pkg
        ev = work / f"{name} evidence"
        if ev.exists():
            shutil.rmtree(ev)
        report = validate.validate(pkg, ev, suite="full", gui=not args.no_gui, quartus=True,
                                   ta_cases=args.ta_cases.resolve() if args.ta_cases else None)
        matrix += report.get("ta_matrix", [])
        entry["validation"] = {k: v["result"] for k, v in report["checks"].items()}
        entry["result"] = report["result"] if entry["sha256_matches_SHA256SUMS"] else "FAIL"
        if args.deep:
            entry["deep_path"] = deep_test(zip_path, work, name, ev)
            print(f"{entry['deep_path']['result']}  deep path {entry['deep_path']}", flush=True)
            if entry["deep_path"]["result"] == "FAIL":
                entry["result"] = "FAIL"
        summary["packages"][name] = entry
    pairs = [compare_packages(a, b) for a, b in itertools.combinations(extracted.values(), 2)]
    if pairs:
        summary["cross_package"] = {"result": "PASS" if all(p["result"] == "PASS" for p in pairs) else "FAIL",
                                    "pairs": pairs}
        for pair in pairs:
            print(f"{pair['result']}  cross-package comparison {pair['pair']}", flush=True)
    if matrix:
        with (work / "matrix.csv").open("w", newline="", encoding="utf-8") as fh:
            writer = csv.DictWriter(fh, fieldnames=list(matrix[0].keys()))
            writer.writeheader()
            writer.writerows(matrix)
        summary["ta_matrix"] = {"rows": len(matrix), "pass": sum(r["result"] == "PASS" for r in matrix),
                                "csv": "matrix.csv"}
        print(f"TA matrix: {summary['ta_matrix']['pass']}/{len(matrix)} PASS", flush=True)
    summary["finished"] = time.strftime("%Y-%m-%d %H:%M:%S")
    results = [p["result"] for p in summary["packages"].values()] + [summary.get("cross_package", {}).get("result", "PASS")]
    summary["result"] = "PASS" if all(r == "PASS" for r in results) else "FAIL"
    (work / "release_validation.json").write_text(json.dumps(summary, indent=1) + "\n")
    print(f"RESULT {summary['result']}", flush=True)
    return 0 if summary["result"] == "PASS" else 1


if __name__ == "__main__":
    sys.exit(main())
