#!/usr/bin/env python3
"""Release fits (docs/phases/02D/optimization.md) and the fit CSV.

    python experiments/release/fits.py [--builds reference:static,optimized:static,optimized:dynamic]
                                       [--seeds 1] [--collect] [--csv build/release/fits.csv]

Runs quartus/static/build.py for each profile:predictor and seed, one after
the other, into build/quartus/<profile>_<predictor> (seed 1) or
build/quartus/<profile>_<predictor>_seed<N>, then writes one CSV row per
build. --collect only reads the result.json files of earlier builds.

Only the build without the predictor competes for the area ranking (ALMs,
then registers). Quartus Prime Lite 20.1 results are development data; the
official 16.1.0.196 run is still pending.

Exit code 0 means every build ran and passed all of build.py's checks.
"""
from __future__ import annotations

import argparse
import csv
import json
import pathlib
import sys

ROOT = pathlib.Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "quartus" / "static"))
import build as quartus_build  # noqa: E402

COLUMNS = ("sha", "tool_build", "device", "profile", "mode", "seed", "settings", "ALMs", "registers",
           "DSPs", "M10Ks", "memory_bits", "slack_ns", "Fmax_MHz", "sof", "status", "report_path")
DEFAULT_BUILDS = "reference:static,optimized:static,optimized:dynamic"


def folder(profile: str, predictor: str, seed: int) -> pathlib.Path:
    base = quartus_build.default_out(profile, predictor)
    return base if seed == 1 else base.with_name(f"{base.name}_seed{seed}")


def rel(path: pathlib.Path) -> str:
    try:
        return path.resolve().relative_to(ROOT).as_posix()
    except ValueError:
        return str(path)


def row(profile: str, predictor: str, seed: int, out: pathlib.Path) -> dict:
    r = {k: "" for k in COLUMNS}
    r.update(profile=profile, mode=predictor, seed=str(seed), report_path=rel(out / "processor.fit.rpt"))
    result_file = out / "result.json"
    if not result_file.is_file():
        r["status"] = "UNRUN"
        return r
    res = json.loads(result_file.read_text(encoding="utf-8"))
    failed = res.get("failed_checks", ["no result"])
    sha = res.get("revision", "unknown")
    if res.get("uncommitted"):
        sha += "+dirty"
    sof = out / "processor.sof"
    r.update(
        sha=sha,
        tool_build=res.get("version", ""),
        device=res.get("device", ""),
        settings=res.get("settings", ""),
        ALMs=str(res.get("alms", "")),
        registers=str(res.get("registers", "")),
        DSPs=str(res.get("dsp_blocks", "")),
        M10Ks=str(res.get("ram_blocks", "")),
        memory_bits=str(res.get("block_memory_bits", "")),
        slack_ns=str(res.get("setup_slack_ns_default_1ghz", "")),
        Fmax_MHz=str(res.get("fmax_slow_85c_mhz", "")),
        sof=rel(sof) if sof.is_file() else "",
        status="PASS" if not failed else "FAIL: " + "; ".join(failed),
    )
    return r


def main() -> int:
    parser = argparse.ArgumentParser(description="Run the release fits and write the fit CSV.")
    parser.add_argument("--builds", default=DEFAULT_BUILDS, help="profile:predictor list")
    parser.add_argument("--seeds", default="1")
    parser.add_argument("--collect", action="store_true", help="only read earlier results")
    parser.add_argument("--csv", type=pathlib.Path, default=ROOT / "build" / "release" / "fits.csv")
    args = parser.parse_args()
    jobs = []
    for item in args.builds.split(","):
        profile, _, predictor = item.partition(":")
        quartus_build.generics(profile, predictor)   # stops on a typo before any work
        for seed in dict.fromkeys(int(s) for s in args.seeds.split(",")):
            jobs.append((profile, predictor, seed))
    csv_path = args.csv.resolve()
    if ROOT / "build" not in csv_path.parents:
        raise SystemExit(f"--csv must be inside {ROOT / 'build'}")
    rows = []
    for profile, predictor, seed in jobs:
        out = folder(profile, predictor, seed)
        if not args.collect:
            print(f"BUILD {profile} {predictor} seed {seed} -> {rel(out)}", flush=True)
            _, failed = quartus_build.build(out=out, seed=seed, owned=True, profile=profile, predictor=predictor)
            print(f"  {'OK' if not failed else 'FAILED: ' + '; '.join(failed)}", flush=True)
        rows.append(row(profile, predictor, seed, out))
    csv_path.parent.mkdir(parents=True, exist_ok=True)
    with csv_path.open("w", newline="", encoding="utf-8") as fh:
        writer = csv.DictWriter(fh, fieldnames=list(COLUMNS))
        writer.writeheader()
        writer.writerows(rows)
    for r in rows:
        print(" | ".join(r[k] for k in ("profile", "mode", "seed", "ALMs", "registers", "DSPs", "M10Ks",
                                         "memory_bits", "Fmax_MHz", "status")))
    print(f"FIT CSV: {csv_path}")
    return 0 if all(r["status"] == "PASS" for r in rows) else 1


if __name__ == "__main__":
    sys.exit(main())
