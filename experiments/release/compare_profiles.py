#!/usr/bin/env python3
"""Compare two program CSVs from run_suite.py, row by row (Phase 2D addendum).

    python experiments/release/compare_profiles.py A.csv B.csv

Rows are matched on (program, mode), so both runs use the same program and
stimulus. Every row of A must have a match in B; extra rows of B are only
counted. For each pair:

  * both rows must have status PASS (each run was already checked against the
    ISA model by run_suite.py);
  * the committed effects in the two traces (run_suite.extract_committed_events:
    WB, OUT, RAM writes, pushes, returns, RTI restores, halt, branch outcomes,
    no cycle numbers) must be identical and not empty;
  * retired and conditional must be equal.

Cycles, misses and the full branch events (with the predictions) are
compared too and reported, but a difference there is a timing result, not a
failure.

Exit code 0: every program of A has a matching row in B and every pair passes.
"""
from __future__ import annotations

import argparse
import csv
import pathlib
import re
import sys
from typing import Dict, List, Tuple

ROOT = pathlib.Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts" / "cpu"))
import run_suite  # noqa: E402


def load(path: pathlib.Path) -> Dict[Tuple[str, str], Dict[str, str]]:
    with path.open(newline="", encoding="utf-8") as f:
        return {(r["program"], r["mode"]): r for r in csv.DictReader(f)}


def trace(row: Dict[str, str]) -> pathlib.Path:
    p = pathlib.Path(row["trace_path"])
    return p if p.is_absolute() else ROOT / p


def bp_events(path: pathlib.Path) -> List[str]:
    if not path.is_file():
        return []
    return [re.sub(r"^CYC \d+ ", "", line) for line in path.read_text(encoding="utf-8", errors="replace")
            .splitlines() if " BP " in line]


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("a", type=pathlib.Path)
    ap.add_argument("b", type=pathlib.Path)
    args = ap.parse_args()
    a, b = load(args.a), load(args.b)
    a_profiles = {r["profile"] for r in a.values()}
    b_profiles = {r["profile"] for r in b.values()}
    tag_a, tag_b = "/".join(sorted(a_profiles)), "/".join(sorted(b_profiles))
    print(f"A: {args.a} ({tag_a}, {len(a)} rows)")
    print(f"B: {args.b} ({tag_b}, {len(b)} rows)")

    errors: List[str] = []
    for key in sorted(set(a) - set(b)):
        errors.append(f"{key[0]} {key[1]}: in A but not in B")
    extra = len(set(b) - set(a))
    if extra:
        print(f"B has {extra} rows without a match in A (not compared)")

    same_cycles = same_bp = 0
    pairs = sorted(set(a) & set(b), key=lambda k: (k[1], k[0]))
    print(f"{'program':20} {'mode':8} {'events':>6} {'cyc A':>6} {'cyc B':>6} {'miss A':>6} {'miss B':>6}  result")
    for key in pairs:
        ra, rb = a[key], b[key]
        bad: List[str] = []
        if ra["status"] != "PASS" or rb["status"] != "PASS":
            bad.append(f"status {ra['status']}/{rb['status']}")
        ev_a, ev_b = (run_suite.extract_committed_events(trace(r)) for r in (ra, rb))
        if not ev_a or not ev_b:
            bad.append(f"missing committed events ({len(ev_a)}, {len(ev_b)})")
        elif ev_a != ev_b:
            i = next(i for i in range(min(len(ev_a), len(ev_b)) + 1)
                     if i == min(len(ev_a), len(ev_b)) or ev_a[i] != ev_b[i])
            bad.append(f"committed effects differ at #{i}: A {ev_a[i] if i < len(ev_a) else '<EOF>'} | "
                       f"B {ev_b[i] if i < len(ev_b) else '<EOF>'}")
        for col in ("retired", "conditional"):
            if ra[col] != rb[col]:
                bad.append(f"{col} {ra[col]} != {rb[col]}")
        same_cycles += ra["cycles"] == rb["cycles"]
        same_bp += bp_events(trace(ra)) == bp_events(trace(rb))
        result = "same committed effects" if not bad else "DIFFERENT"
        print(f"{key[0]:20} {key[1]:8} {len(ev_a):>6} {ra['cycles']:>6} {rb['cycles']:>6} "
              f"{ra['misses']:>6} {rb['misses']:>6}  {result}")
        errors += [f"{key[0]} {key[1]}: {m}" for m in bad]

    print(f"cycles equal: {same_cycles}/{len(pairs)}; branch events with predictions equal: {same_bp}/{len(pairs)}")
    for e in errors:
        print(f"ERROR {e}")
    ok = not errors and bool(pairs)
    print(f"PROFILE COMPARISON: {'PASS' if ok else 'FAIL'} ({len(pairs)} pairs, {tag_b} vs {tag_a})")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
