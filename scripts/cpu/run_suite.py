#!/usr/bin/env python3
"""Run the Phase 2C end-to-end processor verification suite and ALU comparisons.

Usage (from repository root):
  python scripts/cpu/run_suite.py [--suite all|shared|extended|p9|negative]
                                  [--case ID ...]
                                  [--alu logic|dsp_mult|dsp_rotate|PATH]
                                  [--compare-alus]
                                  [--top-source PATH]
                                  [--vsim PATH]

Exit codes:
  0 = All selected cases (and negative checks / ALU comparisons) passed.
  1 = One or more cases failed or ALU variant diverged.
  2 = Usage error or missing required top source (rtl/top/processor.vhd).
"""

from __future__ import annotations

import argparse
import json
import pathlib
import shutil
import sys
from typing import Any, Dict, List, Optional, Tuple

SCRIPT_DIR = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(SCRIPT_DIR))

import isa_ref  # noqa: E402
import run_program  # noqa: E402

REPO_ROOT = run_program.REPO_ROOT
MANIFEST_PATH = REPO_ROOT / "verification" / "programs" / "phase2c" / "manifest.json"


def write_expect_from_manifest(exp: Dict[str, Any], path: pathlib.Path) -> None:
    lines: List[str] = ["# Generated from manifest.json"]
    if "outs" in exp:
        lines.append("CHECK_OUTS")
        for v in exp["outs"]:
            lines.append(f"OUT {v}")
    if "mem_writes" in exp:
        lines.append("CHECK_MEM_WRS")
        for a, d in exp["mem_writes"]:
            lines.append(f"MEM_WR {a} {d}")
    for r, val in sorted(exp.get("regs", {}).items(), key=lambda kv: int(kv[0])):
        lines.append(f"REG {r} {val}")
    if "sp" in exp:
        lines.append(f"SP {exp['sp']}")
    if "ccr" in exp:
        lines.append(f"CCR {exp['ccr']}")
    if "pushes" in exp:
        lines.append(f"PUSHES {exp['pushes']}")
    if "rtis" in exp:
        lines.append(f"RTIS {exp['rtis']}")
    if "rets" in exp:
        lines.append(f"RETS {exp['rets']}")
    if "redirects" in exp:
        lines.append(f"REDIRECTS {exp['redirects']}")
    if "min_redirects" in exp:
        lines.append(f"MIN_REDIRECTS {exp['min_redirects']}")
    if exp.get("req_load_stall"):
        lines.append("REQ_LOAD_STALL")
    if exp.get("req_w2_replay"):
        lines.append("REQ_W2_REPLAY")
    if exp.get("req_stolen_port"):
        lines.append("REQ_STOLEN_PORT")
    if "final_mem" in exp:
        a, d = exp["final_mem"]
        lines.append(f"FINAL_MEM {a} {d}")
    path.write_text("\n".join(lines) + "\n", encoding="ascii")


def build_p1_spares_mem(out_mem: pathlib.Path) -> None:
    """Build a raw 4096-word .mem image exercising reserved opcodes 0x1B, 0x1E, 0x1F."""
    words = [0] * 4096
    words[0] = 0x00000010  # reset entry = 0x010
    words[1] = 0x00000080
    words[2] = 0x00000080
    words[3] = 0x00000080

    def w1(op: int, rd: int = 0, ra: int = 0, rb: int = 0, idx: int = 0) -> int:
        return ((op & 0x1F) << 27) | ((rd & 7) << 24) | ((ra & 7) << 21) | ((rb & 7) << 18) | ((idx & 1) << 17)

    pc = 0x010
    words[pc] = w1(isa_ref.OPC_LDM, rd=1); pc += 1
    words[pc] = 0x00000019; pc += 1                 # R1 = 25 (0x19)
    words[pc] = w1(isa_ref.OPC_SETC); pc += 1       # C = 1 (must survive all 3 spares!)
    # Reserved 0x1B, 0x1E, 0x1F with non-zero rd/ra/rb/idx fields — must be 1-word inert!
    words[pc] = w1(isa_ref.OPC_RSVD_1B, rd=1, ra=1, rb=1, idx=1); pc += 1
    words[pc] = w1(isa_ref.OPC_RSVD_1E, rd=1, ra=2, rb=3, idx=1); pc += 1
    words[pc] = w1(isa_ref.OPC_RSVD_1F, rd=1, ra=4, rb=5, idx=1); pc += 1
    words[pc] = w1(isa_ref.OPC_OUT, ra=1); pc += 1
    words[pc] = w1(isa_ref.OPC_HLT); pc += 1
    words[0x080] = w1(isa_ref.OPC_RTI)

    out_mem.parent.mkdir(parents=True, exist_ok=True)
    out_mem.write_text("\n".join(f"{w:08X}" for w in words) + "\n", encoding="ascii")


def run_case(
    case: Dict[str, Any],
    *,
    alu_tag: str,
    alu_path: pathlib.Path,
    top_path: pathlib.Path,
    vsim_exe: str,
    work_root: pathlib.Path,
    verbose: bool = False,
) -> Tuple[bool, Dict[str, str], str]:
    cid = case["id"]
    case_dir = work_root / alu_tag / cid
    prep_dir = work_root / "_prep" / alu_tag / cid
    if prep_dir.exists():
        shutil.rmtree(prep_dir)
    prep_dir.mkdir(parents=True, exist_ok=True)

    # Prepare input (.asm or raw spares .mem)
    if case.get("raw_spares"):
        input_path = prep_dir / "p1_spares.mem"
        build_p1_spares_mem(input_path)
    else:
        input_path = REPO_ROOT / case["asm"]

    # Prepare stimulus file
    stim_file: Optional[pathlib.Path] = None
    stim_list = case.get("stimulus", [])
    if stim_list:
        stim_file = prep_dir / f"{cid}.stim"
        stim_file.write_text("\n".join(stim_list) + "\n", encoding="ascii")

    # Prepare expectation file (either from manifest or independent isa_ref)
    expect_file = prep_dir / f"{cid}.expect"
    if case.get("use_isa_ref"):
        tmp_mem = prep_dir / f"{cid}_ref.mem"
        ok_asm, asm_msg = run_program.assemble_to_mem(input_path, tmp_mem)
        if not ok_asm:
            return False, {"status": "ASM_ERROR"}, asm_msg
        ref_res = isa_ref.simulate_image(isa_ref.read_mem_image(tmp_mem))
        if not ref_res.halted:
            return False, {"status": "REF_ERROR"}, f"ISA reference did not halt on {cid}"
        isa_ref.write_expect_file(ref_res, expect_file)
    else:
        write_expect_from_manifest(case["expected"], expect_file)

    rc, summary, log = run_program.run_single_program(
        input_path,
        run_name=f"cpu_{cid}",
        run_dir=case_dir,
        alu_source=alu_path,
        top_source=top_path,
        expect_file=expect_file,
        stim_file=stim_file,
        max_cycles=int(case.get("max_cycles", 400)),
        vsim_exe=vsim_exe,
        verbose=verbose,
    )
    return rc == 0, summary, log


def extract_canonical_events(trace_file: pathlib.Path) -> List[str]:
    """Extract architectural event lines (OUT, MEM_WR, WB, FSM_PUSH, RESTORE_RTI, HALTED, SUMMARY)."""
    if not trace_file.is_file():
        return []
    keep_tags = (" OUT ", " MEM_WR ", " WB ", " FSM_PUSH ", " RESTORE_RTI ", " REDIRECT ", " HALTED ", "SUMMARY ")
    events: List[str] = []
    for line in trace_file.read_text(encoding="utf-8", errors="replace").splitlines():
        if any(tag in line for tag in keep_tags) or line.startswith("SUMMARY "):
            events.append(line)
    return events


def run_negative_tests(
    alu_path: pathlib.Path,
    top_path: pathlib.Path,
    vsim_exe: str,
    work_root: pathlib.Path,
) -> Tuple[bool, List[Tuple[str, bool, str]]]:
    """P8 negative tests: every bad input / expectation / timeout / extra write must exit nonzero."""
    neg_root = work_root / "negative"
    if neg_root.exists():
        shutil.rmtree(neg_root)
    neg_root.mkdir(parents=True, exist_ok=True)

    results: List[Tuple[str, bool, str]] = []

    def record(name: str, passed_neg: bool, detail: str) -> None:
        results.append((name, passed_neg, detail))
        tag = "PASS (rejected as expected)" if passed_neg else "FAIL (unexpected pass!)"
        print(f"  NEG {name:<26} {tag} | {detail}")

    # 1. Malformed .mem image (truncated + lowercase hex)
    bad_mem = neg_root / "malformed.mem"
    bad_mem.write_text("00000010\n000000ab\n", encoding="ascii")
    rc, _, log = run_program.run_single_program(
        bad_mem, run_name="neg_malformed", run_dir=neg_root / "run_malformed",
        alu_source=alu_path, top_source=top_path, vsim_exe=vsim_exe,
    )
    record("P8_malformed_mem", rc != 0 and "IMAGE ERROR" in log, f"exit={rc}")

    # 2. Invalid assembly source (unknown mnemonic)
    bad_asm = neg_root / "invalid_prog.asm"
    bad_asm.write_text(".word 16\n.org 16\nFOOBAR R1, R2\nHLT\n", encoding="ascii")
    rc, _, log = run_program.run_single_program(
        bad_asm, run_name="neg_bad_asm", run_dir=neg_root / "run_bad_asm",
        alu_source=alu_path, top_source=top_path, vsim_exe=vsim_exe,
    )
    record("P8_invalid_asm", rc != 0 and "Assembler failed" in log, f"exit={rc}")

    # 3. Wrong expected output on J1 (expects 0x00000099 instead of 0x00000000)
    bad_exp_out = neg_root / "j1_wrong_out.expect"
    bad_exp_out.write_text("CHECK_OUTS\nOUT 00000099\n", encoding="ascii")
    rc, _, log = run_program.run_single_program(
        REPO_ROOT / "verification" / "programs" / "phase2c" / "j1.asm",
        run_name="neg_wrong_out", run_dir=neg_root / "run_wrong_out",
        alu_source=alu_path, top_source=top_path, expect_file=bad_exp_out, vsim_exe=vsim_exe,
    )
    record("P8_wrong_expected_out", rc != 0 and "CHECK FAILED" in log, f"exit={rc}")

    # 4. Missing expected RAM write on J2 (expects a write that J2 never performs)
    bad_exp_miss = neg_root / "j2_missing_wr.expect"
    bad_exp_miss.write_text("CHECK_MEM_WRS\nMEM_WR 104 0000002A\n", encoding="ascii")
    rc, _, log = run_program.run_single_program(
        REPO_ROOT / "verification" / "programs" / "phase2c" / "j2.asm",
        run_name="neg_miss_wr", run_dir=neg_root / "run_miss_wr",
        alu_source=alu_path, top_source=top_path, expect_file=bad_exp_miss, vsim_exe=vsim_exe,
    )
    record("P8_missing_write", rc != 0 and "total MEM_WR count mismatch" in log, f"exit={rc}")

    # 5. Hidden extra RAM write on J1 (expect 0 writes when J1 writes M[0x104]=42)
    bad_exp_extra = neg_root / "j1_extra_wr.expect"
    bad_exp_extra.write_text("CHECK_MEM_WRS\n", encoding="ascii")
    rc, _, log = run_program.run_single_program(
        REPO_ROOT / "verification" / "programs" / "phase2c" / "j1.asm",
        run_name="neg_extra_wr", run_dir=neg_root / "run_extra_wr",
        alu_source=alu_path, top_source=top_path, expect_file=bad_exp_extra, vsim_exe=vsim_exe,
    )
    record("P8_hidden_extra_write", rc != 0 and "unexpected extra MEM_WR" in log, f"exit={rc}")

    # 6. Bounded infinite loop (must exit TIMEOUT = 3, never pass!)
    rc, summary, log = run_program.run_single_program(
        REPO_ROOT / "verification" / "programs" / "phase2c" / "p8_inf_loop.asm",
        run_name="neg_inf_loop", run_dir=neg_root / "run_inf_loop",
        alu_source=alu_path, top_source=top_path, max_cycles=80, require_halt=True, vsim_exe=vsim_exe,
    )
    record("P8_infinite_loop_timeout", rc == 3 and summary.get("status") == "TIMEOUT", f"exit={rc} status={summary.get('status')}")

    # 7. Path containing spaces (positive CLI path-handling proof under build/)
    space_dir = neg_root / "dir with spaces"
    space_dir.mkdir(parents=True, exist_ok=True)
    space_asm = space_dir / "j2 space copy.asm"
    shutil.copy2(REPO_ROOT / "verification" / "programs" / "phase2c" / "j2.asm", space_asm)
    space_exp = space_dir / "j2 space.expect"
    space_exp.write_text("CHECK_OUTS\nOUT 00000003\nOUT 0000000C\nOUT 0000000F\nCHECK_MEM_WRS\n", encoding="ascii")
    rc, summary, _ = run_program.run_single_program(
        space_asm, run_name="path_spaces_j2", run_dir=neg_root / "run_spaces",
        alu_source=alu_path, top_source=top_path, expect_file=space_exp, vsim_exe=vsim_exe,
    )
    results.append(("P8_path_with_spaces", rc == 0, f"exit={rc} status={summary.get('status')}"))
    print(f"  POS {'P8_path_with_spaces':<26} {'PASS' if rc == 0 else 'FAIL'} | exit={rc} status={summary.get('status')}")

    # 8. Missing default rtl/top/processor.vhd fails cleanly with exit code 2 when absent
    if not run_program.DEFAULT_TOP.is_file():
        try:
            run_program.resolve_top_source(None)
            record("P8_missing_prod_top", False, "unexpectedly succeeded without rtl/top/processor.vhd")
        except FileNotFoundError as exc:
            record("P8_missing_prod_top", True, str(exc)[:72] + "...")

    all_ok = all(ok for _, ok, _ in results)
    return all_ok, results


def main(argv: Optional[List[str]] = None) -> int:
    parser = argparse.ArgumentParser(description="Run Phase 2C end-to-end processor verification suite.")
    parser.add_argument("--suite", choices=["all", "shared", "extended", "p9", "negative"], default="all")
    parser.add_argument("--case", action="append", default=[], help="Specific case ID(s) to run (repeatable)")
    parser.add_argument("--alu", default="logic", help="ALU source: logic | dsp_mult | dsp_rotate | <path>")
    parser.add_argument("--compare-alus", action="store_true",
                        help="Run identical selected suite on logic, dsp_mult, and dsp_rotate and diff all events")
    parser.add_argument("--top-source", default=None, help="Override top VHDL file (default: rtl/top/processor.vhd)")
    parser.add_argument("--vsim", default=None, help="Path to ModelSim vsim executable")
    parser.add_argument("--verbose", action="store_true")
    args = parser.parse_args(argv)

    try:
        top_path, is_override = run_program.resolve_top_source(args.top_source)
        vsim_exe = run_program.find_vsim(args.vsim)
    except FileNotFoundError as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 2

    manifest = json.loads(MANIFEST_PATH.read_text(encoding="utf-8"))
    all_cases: List[Dict[str, Any]] = manifest["cases"]

    if args.case:
        wanted = set(args.case)
        selected = [c for c in all_cases if c["id"] in wanted]
        missing = wanted - {c["id"] for c in selected}
        if missing:
            print(f"ERROR: unknown case ID(s): {sorted(missing)}", file=sys.stderr)
            return 2
        run_neg = False
    elif args.suite == "negative":
        selected = []
        run_neg = True
    elif args.suite == "all":
        selected = all_cases
        run_neg = True
    else:
        selected = [c for c in all_cases if c["suite"] == args.suite]
        run_neg = False

    work_root = REPO_ROOT / "build" / "phase2c" / "suite"
    print(f"TOP SOURCE: {top_path} ({'TEMPORARY OVERRIDE' if is_override else 'PRODUCTION'}) sha256={run_program.sha256_of(top_path)[:12]}")

    if args.compare_alus:
        alu_list = [("logic", run_program.resolve_alu_source("logic")),
                    ("dsp_mult", run_program.resolve_alu_source("dsp_mult")),
                    ("dsp_rotate", run_program.resolve_alu_source("dsp_rotate"))]
    else:
        alu_p = run_program.resolve_alu_source(args.alu)
        alu_tag = args.alu if args.alu in run_program.ALU_PRESETS else alu_p.stem
        alu_list = [(alu_tag, alu_p)]

    overall_ok = True
    events_by_alu: Dict[str, Dict[str, List[str]]] = {}
    cycles_by_alu: Dict[str, Dict[str, str]] = {}

    for alu_tag, alu_path in alu_list:
        print("=" * 72)
        print(f"ALU VARIANT: {alu_tag} -> {alu_path} (sha256={run_program.sha256_of(alu_path)[:12]})")
        print("=" * 72)
        events_by_alu[alu_tag] = {}
        cycles_by_alu[alu_tag] = {}

        passed_cnt = 0
        failed_ids: List[str] = []
        for case in selected:
            cid = case["id"]
            ok, summary, log = run_case(
                case,
                alu_tag=alu_tag,
                alu_path=alu_path,
                top_path=top_path,
                vsim_exe=vsim_exe,
                work_root=work_root,
                verbose=args.verbose,
            )
            trace_file = work_root / alu_tag / cid / "cpu_events.log"
            events_by_alu[alu_tag][cid] = extract_canonical_events(trace_file)
            cycles_by_alu[alu_tag][cid] = summary.get("cycles", "?")
            status = "PASS" if ok else "FAIL"
            print(
                f"  {cid:<20} {status:<4} | cyc={summary.get('cycles','?'):<4} "
                f"iss={summary.get('issues','?'):<4} out={summary.get('outs','?'):<3} "
                f"wr={summary.get('mem_wrs','?'):<3} stl={summary.get('load_stalls','?'):<3} "
                f"gap={summary.get('fetch_gaps','?'):<4} sp={summary.get('sp','???')} ccr={summary.get('ccr','???')}"
            )
            if ok:
                passed_cnt += 1
            else:
                overall_ok = False
                failed_ids.append(cid)
                for line in log.splitlines():
                    if "CHECK FAILED" in line or "IMAGE ERROR" in line or "CPU_RUN_ERR" in line:
                        print(f"    DIAG: {line}", file=sys.stderr)

        print(f"SUITE SUMMARY [{alu_tag}]: {passed_cnt}/{len(selected)} passed" +
              (f" (FAILED: {', '.join(failed_ids)})" if failed_ids else ""))

    if args.compare_alus and len(selected) > 0:
        print("=" * 72)
        print("CROSS-ALU EQUIVALENCE CHECK (dsp_mult & dsp_rotate vs logic)")
        print("=" * 72)
        ref_tag = "logic"
        for cmp_tag in ("dsp_mult", "dsp_rotate"):
            diffs = 0
            for case in selected:
                cid = case["id"]
                if events_by_alu[cmp_tag][cid] != events_by_alu[ref_tag][cid]:
                    diffs += 1
                    overall_ok = False
                    print(f"  MISMATCH {cmp_tag} vs {ref_tag} on {cid}!", file=sys.stderr)
            if diffs == 0:
                print(f"  {cmp_tag:<12} == {ref_tag}: 100% identical checked event sequences and cycle counts across all {len(selected)} programs!")

    if run_neg:
        print("=" * 72)
        print("P8 NEGATIVE & PATH-HANDLING CHECKS (logic ALU)")
        print("=" * 72)
        neg_ok, _ = run_negative_tests(alu_list[0][1], top_path, vsim_exe, work_root)
        if not neg_ok:
            overall_ok = False

    print("=" * 72)
    print(f"OVERALL RESULT: {'PASS' if overall_ok else 'FAIL'}")
    return 0 if overall_ok else 1


if __name__ == "__main__":
    sys.exit(main())
