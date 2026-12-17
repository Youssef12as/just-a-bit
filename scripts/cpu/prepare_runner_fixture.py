#!/usr/bin/env python3
"""Generate runner working-directory fixtures (program.mem, program.expect, program.stim)
for registered tb_cpu_* tests in verification/integration/cpu/tests.tcl.

Called automatically by the `-setup` hook of `runner::test` inside each test's
clean working directory so `python scripts/run_tests.py list` and `all` work
from a fresh checkout with zero prior manual steps.
"""

from __future__ import annotations

import json
import pathlib
import sys

SCRIPT_DIR = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(SCRIPT_DIR))

import isa_ref  # noqa: E402
import run_program  # noqa: E402
import run_suite  # noqa: E402


def main(argv: list[str]) -> int:
    if len(argv) != 3:
        print("Usage: prepare_runner_fixture.py <CASE_ID> <OUT_DIR>", file=sys.stderr)
        return 2
    case_id = argv[1]
    out_dir = pathlib.Path(argv[2]).resolve()
    out_dir.mkdir(parents=True, exist_ok=True)

    manifest = json.loads(run_suite.MANIFEST_PATH.read_text(encoding="ascii"))
    matches = [c for c in manifest["cases"] if c["id"] == case_id]
    if not matches:
        print(f"ERROR: unknown case '{case_id}' in {run_suite.MANIFEST_PATH}", file=sys.stderr)
        return 2
    case = matches[0]

    mem_out = out_dir / "program.mem"
    if case.get("raw_spares"):
        run_suite.build_p1_spares_mem(mem_out)
    else:
        asm_path = run_program.REPO_ROOT / case["asm"]
        ok, msg = run_program.assemble_to_mem(asm_path, mem_out)
        if not ok:
            print(f"ERROR: assembler failed for {case_id}: {msg}", file=sys.stderr)
            return 1

    stim_list = case.get("stimulus", [])
    if stim_list:
        (out_dir / "program.stim").write_text("\n".join(stim_list) + "\n", encoding="ascii")

    exp_out = out_dir / "program.expect"
    if case.get("use_isa_ref"):
        ref_res = isa_ref.simulate_image(isa_ref.read_mem_image(mem_out))
        isa_ref.write_expect_file(ref_res, exp_out)
    elif "expected" in case:
        run_suite.write_expect_from_manifest(case["expected"], exp_out)

    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
