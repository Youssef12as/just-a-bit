#!/usr/bin/env python3
"""Run the end-to-end processor verification suite (Phase 2C and 2D programs).

Usage (from repository root):
  python scripts/cpu/run_suite.py [--suite all|shared|extended|p9|p2d|negative]
                                  [--case ID ...]
                                  [--profile reference|optimized|dsp_only]
                                  [--predictor static|dynamic|both]
                                  [--program-csv PATH]
                                  [--alu logic|dsp_mult|dsp_rotate|PATH]
                                  [--compare-alus]
                                  [--top-source PATH]
                                  [--vsim PATH]

Every program runs on cpu_system built with the chosen profile and predictor
(docs/phases/02D/optimization.md). Besides the committed-state checks of
tb_cpu_program, each run's branch events (CYC n BP pc= pred= actual= miss=)
are checked here:
  * the predictions replay exactly from eight 2-bit counters reset to 01 and
    trained by the logged outcomes (static: every prediction is 0);
  * miss = pred xor actual, and the SUMMARY counts agree with the events;
  * for programs with an ISA reference, the (pc, outcome) sequence equals the
    reference and the predictions equal isa_ref.branch_events.
With --predictor both, the static and dynamic runs of each program must also
have the same committed effects: WB, OUT, RAM writes, pushes, RTI and RET
completions, branch outcomes and the halt state, in order (cycles ignored).
--program-csv writes one row per program and predictor.

Exit codes:
  0 = All selected cases (and negative checks / ALU comparisons) passed.
  1 = One or more cases failed or ALU variant diverged.
  2 = Usage error or missing required top source (rtl/top/processor.vhd).
"""

from __future__ import annotations

import argparse
import json
import pathlib
import re
import shutil
import sys
import tempfile
from typing import Any, Dict, List, Optional, Tuple

SCRIPT_DIR = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(SCRIPT_DIR))

import isa_ref  # noqa: E402
import run_program  # noqa: E402

REPO_ROOT = run_program.REPO_ROOT
MANIFEST_PATH = REPO_ROOT / "verification" / "programs" / "phase2c" / "manifest.json"
MANIFEST_2D_PATH = REPO_ROOT / "verification" / "programs" / "phase2d" / "manifest.json"

BP_RE = re.compile(r"^CYC (\d+) BP pc=([0-9A-F]{3}) pred='([01])' actual='([01])' miss='([01])'")
# An assertion of the RTL's own invariants (rtl/**: report "cpu_<unit>: ..." severity error).
RTL_ASSERTION = re.compile(r"\*\* (?:Error|Failure): (?:cpu_frontend|cpu_backend|cpu_system): ")
# Lines of a failed run that say why it failed; shown as "DIAG [<case>]: <line>".
DIAG_LINE = re.compile(r"CHECK FAILED|IMAGE ERROR|CPU_RUN_ERR|LAUNCH_ERROR|wall-clock timeout|"
                       + RTL_ASSERTION.pattern)
COMMIT_TAGS = (" WB ", " OUT ", " MEM_WR ", " FSM_PUSH ", " RESTORE_RTI ", " MEM_RET ", " HALTED ", " BP ")
PROGRAM_CSV_COLUMNS = (
    "sha", "simulator", "profile", "mode", "program", "seed", "cycles", "retired", "conditional",
    "correct", "misses", "accuracy_pct", "CPI", "status", "trace_path",
)

CANONICAL_EVENT_TAGS = (
    " ISSUE ",
    " WB ",
    " OUT ",
    " MEM_WR ",
    " FSM_PUSH ",
    " RESTORE_RTI ",
    " MEM_RET ",
    " REDIRECT ",
    " W2_REPLAY ",
    " STOLEN_PORT ",
    " HALTED ",
)


def validate_manifest_case(case: Dict[str, Any]) -> str:
    """Validate manifest case ID and relative paths before touching any files."""
    cid = run_program.validate_safe_id(str(case.get("id", "")), "manifest case id")
    if not case.get("raw_spares"):
        asm_rel = case.get("asm")
        if not asm_rel or not isinstance(asm_rel, str):
            raise ValueError(f"Case '{cid}' missing valid 'asm' path")
        asm_p = pathlib.Path(asm_rel)
        if asm_p.is_absolute() or ".." in asm_p.parts:
            raise ValueError(f"Case '{cid}' asm path '{asm_rel}' must be a clean repo-relative path")
        resolved = (REPO_ROOT / asm_p).resolve()
        try:
            resolved.relative_to(REPO_ROOT.resolve())
        except ValueError as exc:
            raise ValueError(f"Case '{cid}' asm path '{asm_rel}' escapes repository root") from exc
        if not resolved.is_file():
            raise FileNotFoundError(f"Case '{cid}' asm source not found: {resolved}")
    return cid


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
    if "wb_writes" in exp:
        lines.append("CHECK_WBS")
        for rd, d in exp["wb_writes"]:
            lines.append(f"WB {int(rd)} {d}")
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
    if "req_w2_replay_at" in exp:
        w2_addr, w2_imm = exp["req_w2_replay_at"]
        lines.append(f"REQ_W2_REPLAY_AT {w2_addr} {w2_imm}")
    if exp.get("req_stolen_port"):
        lines.append("REQ_STOLEN_PORT")
    if "req_stolen_port_at" in exp:
        lines.append(f"REQ_STOLEN_PORT_AT {exp['req_stolen_port_at']}")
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
    backend_path: Optional[pathlib.Path] = None,
    vsim_exe: str,
    work_root: pathlib.Path,
    verbose: bool = False,
    profile: str = "reference",
    predictor: str = "static",
) -> Tuple[bool, Dict[str, str], str, Optional[List[Tuple[int, int]]]]:
    """Run one case. The last item is the ISA reference's branch list, when the
    case is checked against isa_ref (None otherwise)."""
    cid = validate_manifest_case(case)
    safe_alu_tag = run_program.validate_safe_id(alu_tag, "alu_tag")
    validated_root = run_program.validate_output_dir(work_root)

    case_dir = validated_root / safe_alu_tag / cid
    prep_dir = run_program.allocate_fresh_run_dir(validated_root / "_prep" / safe_alu_tag, f"prep_{cid}")

    # Prepare input (.asm or raw spares .mem)
    if case.get("raw_spares"):
        input_path = prep_dir / "p1_spares.mem"
        build_p1_spares_mem(input_path)
    else:
        input_path = (REPO_ROOT / case["asm"]).resolve()

    # Prepare stimulus file
    stim_file: Optional[pathlib.Path] = None
    stim_list = case.get("stimulus", [])
    if stim_list:
        stim_file = prep_dir / f"{cid}.stim"
        stim_file.write_text("\n".join(stim_list) + "\n", encoding="ascii")

    # Prepare expectation file (either from manifest or independent isa_ref)
    expect_file = prep_dir / f"{cid}.expect"
    ref_branches: Optional[List[Tuple[int, int]]] = None
    if case.get("use_isa_ref"):
        tmp_mem = prep_dir / f"{cid}_ref.mem"
        ok_asm, asm_msg = run_program.assemble_to_mem(input_path, tmp_mem)
        if not ok_asm:
            return False, {"status": "ASM_ERROR"}, asm_msg, None
        # ref_hw_after: [[pc_hex, n], ...], where the case's stimulus raises
        # INTR.IN while the n-th execution of that instruction issues.
        hw_after = [(int(p, 16), int(k)) for p, k in case.get("ref_hw_after", [])]
        ref_res = isa_ref.simulate_image(isa_ref.read_mem_image(tmp_mem), hw_after=hw_after)
        if not ref_res.halted:
            return False, {"status": "REF_ERROR"}, f"ISA reference did not halt on {cid}", None
        isa_ref.write_expect_file(ref_res, expect_file)
        ref_branches = list(ref_res.branches)
    else:
        write_expect_from_manifest(case["expected"], expect_file)

    rc, summary, log = run_program.run_single_program(
        input_path,
        run_name=f"cpu_{cid}",
        run_dir=case_dir,
        alu_source=alu_path,
        top_source=top_path,
        backend_source=backend_path,
        expect_file=expect_file,
        stim_file=stim_file,
        max_cycles=int(case.get("max_cycles", 400)),
        require_stim_fired=True,
        vsim_exe=vsim_exe,
        verbose=verbose,
        profile=profile,
        predictor=predictor,
    )
    return rc == 0, summary, log, ref_branches


def extract_bp_events(trace_file: Optional[pathlib.Path]) -> List[Tuple[int, int, int, int]]:
    """(pc, pred, actual, miss) of every BP line, in order. A warm reset cycle
    in the trace is returned as (-1, 0, 0, 0) so a replay resets its counters."""
    if trace_file is None or not trace_file.is_file():
        return []
    events: List[Tuple[int, int, int, int]] = []
    for line in trace_file.read_text(encoding="utf-8", errors="replace").splitlines():
        m = BP_RE.match(line)
        if m:
            events.append((int(m.group(2), 16), int(m.group(3)), int(m.group(4)), int(m.group(5))))
        elif re.match(r"^CYC \d+ WARM_RST$", line):
            events.append((-1, 0, 0, 0))
    return events


def check_bp_events(
    events: List[Tuple[int, int, int, int]],
    summary: Dict[str, str],
    dynamic: bool,
    ref_branches: Optional[List[Tuple[int, int]]],
) -> List[str]:
    """Check logged branch events against the predictor model. Returns errors."""
    errors: List[str] = []
    table = [1] * 8
    n_cond = 0
    n_miss = 0
    observed: List[Tuple[int, int, int]] = []
    for pc, pred, actual, miss in events:
        if pc < 0:
            table = [1] * 8
            continue
        want = (1 if table[pc % 8] >= 2 else 0) if dynamic else 0
        if pred != want:
            errors.append(
                f"BP event #{n_cond} pc={pc:03X}: prediction {pred}, but the counters "
                f"replayed from the logged outcomes give {want} (entry {pc % 8} = {table[pc % 8]:02b})"
            )
            break
        if miss != (pred ^ actual):
            errors.append(f"BP event #{n_cond} pc={pc:03X}: miss={miss} but pred={pred} actual={actual}")
            break
        if dynamic:
            e = pc % 8
            table[e] = min(3, table[e] + 1) if actual else max(0, table[e] - 1)
        n_cond += 1
        n_miss += miss
        observed.append((pc, pred, actual))
    if errors:
        return errors
    for key, val in (("cond", n_cond), ("misses", n_miss), ("correct", n_cond - n_miss)):
        if summary.get(key) != str(val):
            errors.append(f"SUMMARY {key}={summary.get(key)} but the trace gives {val}")
    if ref_branches is not None:
        expected = isa_ref.branch_events(ref_branches, dynamic)
        if observed != expected:
            i = 0
            while i < min(len(observed), len(expected)) and observed[i] == expected[i]:
                i += 1

            def fmt(seq: List[Tuple[int, int, int]]) -> str:
                if i >= len(seq):
                    return "<none>"
                return f"pc={seq[i][0]:03X} pred={seq[i][1]} actual={seq[i][2]}"

            errors.append(
                f"branch events differ from the ISA reference at #{i} (RTL {len(observed)}, "
                f"reference {len(expected)}): RTL {fmt(observed)}, reference {fmt(expected)}"
            )
    return errors


def extract_committed_events(trace_file: Optional[pathlib.Path]) -> List[str]:
    """Committed effects in order, without cycle numbers or fetch-side fields."""
    if trace_file is None or not trace_file.is_file():
        return []
    out: List[str] = []
    for line in trace_file.read_text(encoding="utf-8", errors="replace").splitlines():
        if not any(tag in line for tag in COMMIT_TAGS):
            continue
        body = re.sub(r"^CYC \d+ ", "", line)
        if body.startswith("OUT "):
            body = re.sub(r" idx=\S+| fetch_pc=\S+", "", body)
        elif body.startswith("BP "):
            body = re.sub(r" pred=\S+| miss=\S+", "", body)
        out.append(body)
    return out


def check_commit_equivalence(
    a_tag: str,
    b_tag: str,
    cid: str,
    a_ev: List[str],
    b_ev: List[str],
    a_sum: Dict[str, str],
    b_sum: Dict[str, str],
) -> List[str]:
    """Same committed effects in the same order; never equal when either is empty."""
    if not a_ev or not b_ev:
        return [f"{cid}: {b_tag} vs {a_tag}: missing committed events ({len(a_ev)}, {len(b_ev)})"]
    errors: List[str] = []
    if a_ev != b_ev:
        i = 0
        while i < min(len(a_ev), len(b_ev)) and a_ev[i] == b_ev[i]:
            i += 1
        errors.append(
            f"{cid}: {b_tag} vs {a_tag}: committed effects differ at #{i}\n"
            f"      {a_tag}: {a_ev[i] if i < len(a_ev) else '<EOF>'}\n"
            f"      {b_tag}: {b_ev[i] if i < len(b_ev) else '<EOF>'}"
        )
    for key in ("halted", "wb_wr", "outs", "mem_wrs", "pushes", "rtis", "rets", "sp", "ccr", "out_port",
                "retired", "cond", "cond_taken", "uncond_redirs"):
        if a_sum.get(key) is None or a_sum.get(key) != b_sum.get(key):
            errors.append(f"{cid}: {b_tag} vs {a_tag}: SUMMARY {key} {b_sum.get(key)} != {a_sum.get(key)}")
    return errors


def git_revision() -> str:
    """HEAD commit, with +dirty when the tree differs from it (tracked changes,
    or untracked files under rtl, scripts, verification or quartus)."""
    import subprocess

    def git(*a: str) -> str:
        return subprocess.run(["git", *a], cwd=REPO_ROOT, capture_output=True, text=True,
                              check=True).stdout.strip()

    try:
        sha = git("rev-parse", "HEAD")
        dirty = git("status", "--porcelain", "--untracked-files=no")
        untracked = git("status", "--porcelain", "--", "rtl", "scripts", "verification", "quartus")
    except (OSError, subprocess.CalledProcessError):
        return "unknown"
    return sha + ("+dirty" if dirty or untracked else "")


def simulator_version(vsim_exe: str) -> str:
    import subprocess
    try:
        txt = subprocess.run([vsim_exe, "-version"], capture_output=True, text=True, timeout=60).stdout
    except (OSError, subprocess.SubprocessError):
        return "unknown"
    return " ".join(txt.split()) or "unknown"


def program_csv_row(
    sha: str,
    simulator: str,
    profile: str,
    mode: str,
    cid: str,
    ok: bool,
    summary: Dict[str, str],
    trace: Optional[pathlib.Path],
) -> Dict[str, str]:
    """cycles = halt_cycles (first active edge to the first halted cycle);
    CPI = cycles / retired; accuracy over conditional branches."""
    m = re.search(r"seed_(\d+)", cid)
    row = {k: "" for k in PROGRAM_CSV_COLUMNS}
    row.update(sha=sha, simulator=simulator, profile=profile, mode=mode, program=cid,
               seed=m.group(1) if m else "", status="PASS" if ok else "FAIL")
    if trace is not None:
        try:
            row["trace_path"] = trace.resolve().relative_to(REPO_ROOT.resolve()).as_posix()
        except ValueError:
            row["trace_path"] = str(trace)
    try:
        cycles = int(summary.get("halt_cycles", "-1"))
        retired = int(summary.get("retired", "0"))
        cond = int(summary.get("cond", "0"))
        correct = int(summary.get("correct", "0"))
        misses = int(summary.get("misses", "0"))
    except ValueError:
        return row
    row.update(cycles=str(cycles) if cycles >= 0 else "", retired=str(retired), conditional=str(cond),
               correct=str(correct), misses=str(misses),
               accuracy_pct=f"{100.0 * correct / cond:.1f}" if cond else "N/A",
               CPI=f"{cycles / retired:.3f}" if cycles > 0 and retired else "N/A")
    return row


def extract_canonical_events(trace_file: Optional[pathlib.Path]) -> List[str]:
    """Extract all per-cycle architectural & issue event lines plus SUMMARY."""
    if trace_file is None or not trace_file.is_file():
        return []
    events: List[str] = []
    for line in trace_file.read_text(encoding="utf-8", errors="replace").splitlines():
        if any(tag in line for tag in CANONICAL_EVENT_TAGS) or line.startswith("SUMMARY "):
            events.append(line)
    return events


def _extract_cycle_label(line: str) -> str:
    m = re.match(r"^CYC\s+(\d+)\b", line)
    if m:
        return f"cycle {m.group(1)}"
    m2 = re.search(r"\bcycles=(\d+)\b", line)
    if m2:
        return f"SUMMARY cycles={m2.group(1)}"
    return "unknown cycle"


def check_alu_equivalence(
    ref_tag: str,
    cmp_tag: str,
    case_ids: List[str],
    passed_by_alu: Dict[str, Dict[str, bool]],
    events_by_alu: Dict[str, Dict[str, List[str]]],
    summaries_by_alu: Dict[str, Dict[str, Dict[str, str]]],
) -> Tuple[bool, List[str]]:
    """Compare two ALU variants strictly across completed, passed cases with nonempty traces and summaries.

    Never declares two missing/empty traces or failed runs equal.
    Reports the exact first divergent event and cycle on mismatch.
    """
    errors: List[str] = []
    if not case_ids:
        return False, ["no cases selected for cross-ALU equivalence comparison"]

    for cid in case_ids:
        ref_ok = passed_by_alu.get(ref_tag, {}).get(cid, False)
        cmp_ok = passed_by_alu.get(cmp_tag, {}).get(cid, False)
        if not ref_ok or not cmp_ok:
            errors.append(
                f"{cmp_tag} vs {ref_tag} on {cid}: INCOMPLETE (passed: {ref_tag}={ref_ok}, {cmp_tag}={cmp_ok})"
            )
            continue

        ref_ev = events_by_alu.get(ref_tag, {}).get(cid, [])
        cmp_ev = events_by_alu.get(cmp_tag, {}).get(cid, [])
        if not ref_ev or not cmp_ev:
            errors.append(
                f"{cmp_tag} vs {ref_tag} on {cid}: MISSING/EMPTY TRACE "
                f"(len {ref_tag}={len(ref_ev)}, {cmp_tag}={len(cmp_ev)})"
            )
            continue

        ref_sum = summaries_by_alu.get(ref_tag, {}).get(cid, {})
        cmp_sum = summaries_by_alu.get(cmp_tag, {}).get(cid, {})
        ref_has_summary = any(ln.startswith("SUMMARY ") and "halted=true" in ln for ln in ref_ev)
        cmp_has_summary = any(ln.startswith("SUMMARY ") and "halted=true" in ln for ln in cmp_ev)
        if not ref_has_summary or not cmp_has_summary or ref_sum.get("halted") != "true" or cmp_sum.get("halted") != "true":
            errors.append(
                f"{cmp_tag} vs {ref_tag} on {cid}: MISSING HALTED SUMMARY "
                f"({ref_tag} summary={ref_has_summary}/{ref_sum.get('halted')}, "
                f"{cmp_tag} summary={cmp_has_summary}/{cmp_sum.get('halted')})"
            )
            continue

        if ref_ev != cmp_ev:
            first_idx = 0
            limit = min(len(ref_ev), len(cmp_ev))
            while first_idx < limit and ref_ev[first_idx] == cmp_ev[first_idx]:
                first_idx += 1
            ref_line = ref_ev[first_idx] if first_idx < len(ref_ev) else "<EOF>"
            cmp_line = cmp_ev[first_idx] if first_idx < len(cmp_ev) else "<EOF>"
            cyc_lbl = _extract_cycle_label(cmp_line if cmp_line != "<EOF>" else ref_line)
            errors.append(
                f"{cmp_tag} vs {ref_tag} on {cid}: DIVERGED at event #{first_idx} ({cyc_lbl})\n"
                f"      {ref_tag}: {ref_line}\n"
                f"      {cmp_tag}: {cmp_line}"
            )

    return len(errors) == 0, errors


def run_negative_tests(
    alu_path: pathlib.Path,
    top_path: pathlib.Path,
    vsim_exe: str,
    work_root: pathlib.Path,
) -> Tuple[bool, List[Tuple[str, bool, str]]]:
    """P8 + PR8 review negative & regression tests: every bad input / checker gap must fail."""
    neg_root = run_program.allocate_fresh_run_dir(work_root, "negative")
    results: List[Tuple[str, bool, str]] = []

    def record(
        name: str,
        passed_neg: bool,
        detail: str,
        kind: str = "NEG",
        *,
        status: str = "",
        rc: Optional[int] = None,
    ) -> None:
        results.append((name, passed_neg, detail))
        if kind == "NEG":
            if passed_neg:
                tag = "PASS (rejected as expected)"
            elif status == "LAUNCH_ERROR":
                tag = "FAIL (LAUNCH/TOOL ERROR!)"
            elif rc == 0:
                tag = "FAIL (unexpected pass!)"
            else:
                tag = "FAIL (wrong failure reason!)"
        else:
            if passed_neg:
                tag = "PASS"
            elif status == "LAUNCH_ERROR":
                tag = "FAIL (LAUNCH/TOOL ERROR!)"
            else:
                tag = "FAIL"
        print(f"  {kind} {name:<30} {tag} | {detail}")

    def is_clean_reject(rc: int, summary: Dict[str, str], log: str, *required_substrings: str) -> bool:
        if rc == 0 or summary.get("status") == "LAUNCH_ERROR":
            return False
        return all(sub in log for sub in required_substrings)

    j1_asm = REPO_ROOT / "verification" / "programs" / "phase2c" / "j1.asm"
    j2_asm = REPO_ROOT / "verification" / "programs" / "phase2c" / "j2.asm"

    # 1. Malformed .mem image (truncated + lowercase hex)
    bad_mem = neg_root / "malformed.mem"
    bad_mem.write_text("00000010\n000000ab\n", encoding="ascii")
    rc, summary, log = run_program.run_single_program(
        bad_mem, run_name="neg_malformed", run_dir=neg_root / "r_mal",
        alu_source=alu_path, top_source=top_path, vsim_exe=vsim_exe,
    )
    record("P8_malformed_mem", is_clean_reject(rc, summary, log, "IMAGE ERROR"), f"exit={rc} status={summary.get('status')}", status=summary.get("status", ""), rc=rc)

    # 2. Invalid assembly source (unknown mnemonic)
    bad_asm = neg_root / "invalid_prog.asm"
    bad_asm.write_text(".word 16\n.org 16\nFOOBAR R1, R2\nHLT\n", encoding="ascii")
    rc, summary, log = run_program.run_single_program(
        bad_asm, run_name="neg_bad_asm", run_dir=neg_root / "r_asm",
        alu_source=alu_path, top_source=top_path, vsim_exe=vsim_exe,
    )
    record("P8_invalid_asm", is_clean_reject(rc, summary, log, "Assembler failed"), f"exit={rc} status={summary.get('status')}", status=summary.get("status", ""), rc=rc)

    # 3. Wrong expected output on J1
    bad_exp_out = neg_root / "j1_wrong_out.expect"
    bad_exp_out.write_text("CHECK_OUTS\nOUT 00000099\n", encoding="ascii")
    rc, summary, log = run_program.run_single_program(
        j1_asm, run_name="neg_wrong_out", run_dir=neg_root / "r_out",
        alu_source=alu_path, top_source=top_path, expect_file=bad_exp_out, vsim_exe=vsim_exe,
    )
    record("P8_wrong_expected_out", is_clean_reject(rc, summary, log, "CHECK FAILED:", "OUT #0"), f"exit={rc} status={summary.get('status')}", status=summary.get("status", ""), rc=rc)

    # 4. Missing expected RAM write on J2
    bad_exp_miss = neg_root / "j2_missing_wr.expect"
    bad_exp_miss.write_text("CHECK_MEM_WRS\nMEM_WR 104 0000002A\n", encoding="ascii")
    rc, summary, log = run_program.run_single_program(
        j2_asm, run_name="neg_miss_wr", run_dir=neg_root / "r_mwr",
        alu_source=alu_path, top_source=top_path, expect_file=bad_exp_miss, vsim_exe=vsim_exe,
    )
    record("P8_missing_write", is_clean_reject(rc, summary, log, "total MEM_WR count mismatch"), f"exit={rc} status={summary.get('status')}", status=summary.get("status", ""), rc=rc)

    # 5. Hidden extra RAM write on J1
    bad_exp_extra = neg_root / "j1_extra_wr.expect"
    bad_exp_extra.write_text("CHECK_MEM_WRS\n", encoding="ascii")
    rc, summary, log = run_program.run_single_program(
        j1_asm, run_name="neg_extra_wr", run_dir=neg_root / "r_xwr",
        alu_source=alu_path, top_source=top_path, expect_file=bad_exp_extra, vsim_exe=vsim_exe,
    )
    record("P8_hidden_extra_write", is_clean_reject(rc, summary, log, "unexpected extra MEM_WR"), f"exit={rc} status={summary.get('status')}", status=summary.get("status", ""), rc=rc)

    # 6. Bounded infinite loop (must exit TIMEOUT = 3)
    rc, summary, _ = run_program.run_single_program(
        REPO_ROOT / "verification" / "programs" / "phase2c" / "p8_inf_loop.asm",
        run_name="neg_inf_loop", run_dir=neg_root / "r_inf",
        alu_source=alu_path, top_source=top_path, max_cycles=80, require_halt=True, vsim_exe=vsim_exe,
    )
    record("P8_infinite_loop_timeout", rc == 3 and summary.get("status") == "TIMEOUT", f"exit={rc} status={summary.get('status')}", status=summary.get("status", ""), rc=rc)

    # 7. Path containing spaces (positive)
    space_dir = neg_root / "dir with spaces"
    space_dir.mkdir(parents=True, exist_ok=True)
    space_asm = space_dir / "j2 space copy.asm"
    shutil.copy2(j2_asm, space_asm)
    space_exp = space_dir / "j2 space.expect"
    space_exp.write_text("CHECK_OUTS\nOUT 00000003\nOUT 0000000C\nOUT 0000000F\nCHECK_MEM_WRS\n", encoding="ascii")
    rc, summary, _ = run_program.run_single_program(
        space_asm, run_name="path_spaces_j2", run_dir=neg_root / "r_spc",
        alu_source=alu_path, top_source=top_path, expect_file=space_exp, vsim_exe=vsim_exe,
    )
    record("P8_path_with_spaces", rc == 0 and summary.get("status") == "PASSED", f"exit={rc} status={summary.get('status')}", kind="POS", status=summary.get("status", ""), rc=rc)

    # 8. Missing default rtl/top/processor.vhd fails cleanly with exit code 2 when absent
    if not run_program.DEFAULT_TOP.is_file():
        try:
            run_program.resolve_top_source(None)
            record("P8_missing_prod_top", False, "unexpectedly succeeded without rtl/top/processor.vhd", rc=0)
        except FileNotFoundError as exc:
            record("P8_missing_prod_top", True, str(exc)[:68] + "...", rc=2)

    # 9. Finding 1: --run-dir outside dedicated output root rejected AND existing marker survives!
    ext_tmp = pathlib.Path(tempfile.mkdtemp(prefix="p2c_guard_"))
    try:
        ext_marker = ext_tmp / "keep_me.txt"
        ext_marker.write_text("DO_NOT_DELETE\n", encoding="ascii")
        rc_out = run_program.main([
            str(j2_asm), "--observe", "--top-source", str(top_path),
            "--run-dir", str(ext_tmp),
        ])
        survived = ext_marker.is_file() and ext_marker.read_text(encoding="ascii") == "DO_NOT_DELETE\n"
        record("F1_rundir_outside_root", rc_out == 2 and survived, f"exit={rc_out} marker_intact={survived}", rc=rc_out)
    finally:
        shutil.rmtree(ext_tmp, ignore_errors=True)

    # 10. Finding 1: --run-dir equal to root itself & traversal rejected
    rc_root = run_program.main([
        str(j2_asm), "--observe", "--top-source", str(top_path),
        "--run-dir", str(run_program.DEDICATED_OUTPUT_ROOT),
    ])
    rc_trav = run_program.main([
        str(j2_asm), "--observe", "--top-source", str(top_path),
        "--run-dir", str(run_program.DEDICATED_OUTPUT_ROOT / ".." / "escape_dir"),
    ])
    record("F1_rundir_root_and_traversal", rc_root == 2 and rc_trav == 2, f"root_exit={rc_root} trav_exit={rc_trav}", rc=min(rc_root, rc_trav))

    # 11. Finding 1: existing directory inside output root with marker survives BOTH invalid and valid runs!
    keep_dir = neg_root / "caller_dir"
    keep_dir.mkdir(parents=True, exist_ok=True)
    keep_marker = keep_dir / "caller_marker.txt"
    keep_marker.write_text("CALLER_FILE\n", encoding="ascii")
    rc_inv = run_program.main([
        str(neg_root / "does_not_exist.asm"), "--observe", "--top-source", str(top_path),
        "--run-dir", str(keep_dir),
    ])
    intact_after_inv = keep_marker.is_file() and keep_marker.read_text(encoding="ascii") == "CALLER_FILE\n"
    rc_val = run_program.main([
        str(j2_asm), "--observe", "--top-source", str(top_path),
        "--run-dir", str(keep_dir),
    ])
    intact_after_val = keep_marker.is_file() and keep_marker.read_text(encoding="ascii") == "CALLER_FILE\n"
    record(
        "F1_caller_dir_marker_preserved",
        rc_inv == 2 and intact_after_inv and rc_val == 0 and intact_after_val,
        f"inv_exit={rc_inv} val_exit={rc_val} intact={intact_after_inv and intact_after_val}",
        kind="POS",
    )

    # 12. Finding 3: WB sequence negative tests (extra, missing, reordered, overwritten intermediate) + 0-WB positive
    wb_extra = neg_root / "j2_wb_extra.expect"
    wb_extra.write_text(
        "CHECK_WBS\nWB 1 00000007\nWB 2 00000003\nWB 3 00000005\nWB 1 0000000C\nWB 1 00000003\nWB 2 0000000C\n",
        encoding="ascii",
    )
    rc, summary, log = run_program.run_single_program(
        j2_asm, run_name="neg_wb_extra", run_dir=neg_root / "r_wbe",
        alu_source=alu_path, top_source=top_path, expect_file=wb_extra, vsim_exe=vsim_exe,
    )
    record("F3_wb_extra_rejected", is_clean_reject(rc, summary, log, "unexpected extra WB #6"), f"exit={rc} status={summary.get('status')}", status=summary.get("status", ""), rc=rc)

    wb_miss = neg_root / "j2_wb_miss.expect"
    wb_miss.write_text(
        "CHECK_WBS\nWB 1 00000007\nWB 2 00000003\nWB 3 00000005\nWB 1 0000000C\n"
        "WB 1 00000003\nWB 2 0000000C\nWB 5 0000000F\nWB 6 00000001\n",
        encoding="ascii",
    )
    rc, summary, log = run_program.run_single_program(
        j2_asm, run_name="neg_wb_miss", run_dir=neg_root / "r_wbm",
        alu_source=alu_path, top_source=top_path, expect_file=wb_miss, vsim_exe=vsim_exe,
    )
    record("F3_wb_missing_rejected", is_clean_reject(rc, summary, log, "total WB count mismatch"), f"exit={rc} status={summary.get('status')}", status=summary.get("status", ""), rc=rc)

    wb_reord = neg_root / "j2_wb_reord.expect"
    wb_reord.write_text(
        "CHECK_WBS\nWB 2 00000003\nWB 1 00000007\nWB 3 00000005\nWB 1 0000000C\n"
        "WB 1 00000003\nWB 2 0000000C\nWB 5 0000000F\n",
        encoding="ascii",
    )
    rc, summary, log = run_program.run_single_program(
        j2_asm, run_name="neg_wb_reord", run_dir=neg_root / "r_wbr",
        alu_source=alu_path, top_source=top_path, expect_file=wb_reord, vsim_exe=vsim_exe,
    )
    record("F3_wb_reordered_rejected", is_clean_reject(rc, summary, log, "WB #0 mismatch"), f"exit={rc} status={summary.get('status')}", status=summary.get("status", ""), rc=rc)

    wb_overwr = neg_root / "j2_wb_overwr.expect"
    wb_overwr.write_text(
        "CHECK_WBS\nWB 1 00000099\nWB 2 00000003\nWB 3 00000005\nWB 1 0000000C\n"
        "WB 1 00000003\nWB 2 0000000C\nWB 5 0000000F\nREG 1 00000003\n",
        encoding="ascii",
    )
    rc, summary, log = run_program.run_single_program(
        j2_asm, run_name="neg_wb_overwr", run_dir=neg_root / "r_wbo",
        alu_source=alu_path, top_source=top_path, expect_file=wb_overwr, vsim_exe=vsim_exe,
    )
    record("F3_wb_overwritten_rejected", is_clean_reject(rc, summary, log, "WB #0 mismatch"), f"exit={rc} status={summary.get('status')}", status=summary.get("status", ""), rc=rc)

    # Positive 0-WB program test (exact length 0)
    zero_wb_asm = neg_root / "zero_wb.asm"
    zero_wb_asm.write_text(".word 16\n.org 16\nNOP\nSETC\nHLT\n", encoding="ascii")
    zero_wb_exp = neg_root / "zero_wb.expect"
    zero_wb_exp.write_text("CHECK_WBS\nCHECK_OUTS\nCHECK_MEM_WRS\nCCR 100\n", encoding="ascii")
    rc, summary, _ = run_program.run_single_program(
        zero_wb_asm, run_name="pos_zero_wb", run_dir=neg_root / "r_wb0",
        alu_source=alu_path, top_source=top_path, expect_file=zero_wb_exp, vsim_exe=vsim_exe,
    )
    record("F3_zero_wb_exact_pass", rc == 0 and summary.get("wb_wr") == "0", f"exit={rc} wb_wr={summary.get('wb_wr')}", kind="POS", status=summary.get("status", ""), rc=rc)

    # 13. Finding 4: Incomplete halt quiet window (J2 MAX_CYCLES=22, QUIET_AFTER_HALT=12) MUST FAIL!
    j2_min_exp = neg_root / "j2_min.expect"
    j2_min_exp.write_text("CHECK_OUTS\nOUT 00000003\nOUT 0000000C\nOUT 0000000F\n", encoding="ascii")
    rc, summary, log = run_program.run_single_program(
        j2_asm, run_name="neg_short_quiet", run_dir=neg_root / "r_sqt",
        alu_source=alu_path, top_source=top_path, expect_file=j2_min_exp,
        max_cycles=22, quiet_after_halt=12, require_halt=True, vsim_exe=vsim_exe,
    )
    record("F4_short_halt_quiet_rejected", is_clean_reject(rc, summary, log, "INCOMPLETE HALT QUIET WINDOW"), f"exit={rc} status={summary.get('status')}", status=summary.get("status", ""), rc=rc)

    # 14. Finding 4: Required stimulus never fires (J2 + HW_ON_REDIRECT 555) MUST FAIL!
    missing_stim = neg_root / "missing.stim"
    missing_stim.write_text("HW_ON_REDIRECT 555\n", encoding="ascii")
    rc, summary, log = run_program.run_single_program(
        j2_asm, run_name="neg_unfired_stim", run_dir=neg_root / "r_ust",
        alu_source=alu_path, top_source=top_path, expect_file=j2_min_exp,
        stim_file=missing_stim, require_stim_fired=True, vsim_exe=vsim_exe,
    )
    record("F4_unfired_stim_rejected", is_clean_reject(rc, summary, log, "required stimulus never fired", "HW_ON_REDIRECT 555"), f"exit={rc} status={summary.get('status')}", status=summary.get("status", ""), rc=rc)

    # 15. Finding 4: Empty expectation file MUST FAIL in checked mode!
    empty_exp = neg_root / "empty.expect"
    empty_exp.write_text("# comment only\n\n", encoding="ascii")
    rc, summary, log = run_program.run_single_program(
        j2_asm, run_name="neg_empty_expect", run_dir=neg_root / "r_emp",
        alu_source=alu_path, top_source=top_path, expect_file=empty_exp, vsim_exe=vsim_exe,
    )
    record("F4_empty_expect_rejected", is_clean_reject(rc, summary, log, "zero directives"), f"exit={rc} status={summary.get('status')}", status=summary.get("status", ""), rc=rc)

    # 16. Finding 5: idle.asm + idle.expect MUST FAIL REQ_STOLEN_PORT (fetch_want_s='0' when HLT in ID)!
    idle_asm = neg_root / "idle.asm"
    idle_asm.write_text(".word 16\n.org 16\nLDM R1,256\nLDD R2,0(R1)\nHLT\n.org 256\n.word 42\n", encoding="ascii")
    idle_exp = neg_root / "idle.expect"
    idle_exp.write_text("REG 2 0000002A\nREQ_STOLEN_PORT\n", encoding="ascii")
    rc, summary, log = run_program.run_single_program(
        idle_asm, run_name="neg_idle_stolen_port", run_dir=neg_root / "r_idl",
        alu_source=alu_path, top_source=top_path, expect_file=idle_exp, vsim_exe=vsim_exe,
    )
    record(
        "F5_idle_stolen_port_rejected",
        is_clean_reject(rc, summary, log, "expected stolen fetch port > 0") and summary.get("stolen_port") == "0",
        f"exit={rc} status={summary.get('status')} stolen_port={summary.get('stolen_port')}",
        status=summary.get("status", ""),
        rc=rc,
    )

    # 17. Finding 5: Equivalence checker MUST reject missing/empty traces AND report divergent ISSUE cycle!
    eq_empty_ok, eq_empty_errs = check_alu_equivalence(
        "logic", "dsp_mult", ["J1"],
        {"logic": {"J1": True}, "dsp_mult": {"J1": True}},
        {"logic": {"J1": []}, "dsp_mult": {"J1": []}},
        {"logic": {"J1": {}}, "dsp_mult": {"J1": {}}},
    )
    eq_div_ok, eq_div_errs = check_alu_equivalence(
        "logic", "dsp_mult", ["J1"],
        {"logic": {"J1": True}, "dsp_mult": {"J1": True}},
        {
            "logic": {"J1": ["CYC 4 ISSUE next_pc=012", "SUMMARY cycles=10 halted=true"]},
            "dsp_mult": {"J1": ["CYC 5 ISSUE next_pc=012", "SUMMARY cycles=10 halted=true"]},
        },
        {
            "logic": {"J1": {"halted": "true"}},
            "dsp_mult": {"J1": {"halted": "true"}},
        },
    )
    eq_ok = (not eq_empty_ok) and (not eq_div_ok) and any("cycle 5" in e for e in eq_div_errs)
    record("F5_equiv_guard_missing_div", eq_ok, f"empty_rejected={not eq_empty_ok} div_rejected={not eq_div_ok}")

    # 18. Nested-path Windows MAX_PATH regression (mirrors staged experiments/system/<variant>/tree with spaces)
    nested_base = neg_root / "nested exp with spaces" / "rf_sync+early4+dsp_mult" / "tree"
    j2_full_exp = neg_root / "j2_full_nested.expect"
    j2_full_exp.write_text(
        "CHECK_OUTS\nOUT 00000003\nOUT 0000000C\nOUT 0000000F\n"
        "CHECK_WBS\nWB 1 00000007\nWB 2 00000003\nWB 3 00000005\nWB 1 0000000C\n"
        "WB 1 00000003\nWB 2 0000000C\nWB 5 0000000F\n",
        encoding="ascii",
    )
    rc_np, sum_np, _ = run_program.run_single_program(
        j2_asm, run_name="nested_pos_j2_long_prefix", run_dir=nested_base / "p",
        alu_source=alu_path, top_source=top_path, expect_file=j2_full_exp, vsim_exe=vsim_exe,
    )
    alloc_dir = pathlib.Path(sum_np.get("run_dir", "")) if sum_np.get("run_dir") else None
    marker_ok = False
    short_ok = False
    if alloc_dir and alloc_dir.is_dir():
        short_ok = len(alloc_dir.name) <= 12
        mk_file = alloc_dir / ".phase2c_owned_run"
        if mk_file.is_file():
            marker_ok = "prefix=nested_pos_j2_long_prefix" in mk_file.read_text(encoding="ascii")

    rc_nn, sum_nn, log_nn = run_program.run_single_program(
        j2_asm, run_name="nested_neg_j2_long_prefix", run_dir=nested_base / "n",
        alu_source=alu_path, top_source=top_path, expect_file=bad_exp_out, vsim_exe=vsim_exe,
    )
    neg_nested_ok = is_clean_reject(rc_nn, sum_nn, log_nn, "CHECK FAILED:", "OUT #0")
    nested_ok = (rc_np == 0 and sum_np.get("status") == "PASSED" and short_ok and marker_ok and neg_nested_ok)
    record(
        "F6_nested_path_regression",
        nested_ok,
        f"pos={sum_np.get('status')} neg={sum_nn.get('status')} short={short_ok} marker={marker_ok} len={len(str(alloc_dir)) if alloc_dir else 0}",
        kind="POS",
        status=sum_np.get("status", "") if sum_np.get("status") == "LAUNCH_ERROR" else sum_nn.get("status", ""),
        rc=rc_np,
    )

    # 19. Launch-error classification check (bad vsim executable must report LAUNCH_ERROR, never FAILED/PASS)
    rc_le, sum_le, log_le = run_program.run_single_program(
        j2_asm, run_name="neg_launch_err", run_dir=neg_root / "r_lch",
        alu_source=alu_path, top_source=top_path, expect_file=j2_min_exp,
        vsim_exe=str(neg_root / "no_such_vsim_exe"),
    )
    record(
        "F6_launch_error_distinct",
        rc_le != 0 and sum_le.get("status") == "LAUNCH_ERROR" and "LAUNCH_ERROR:" in log_le,
        f"exit={rc_le} status={sum_le.get('status')}",
        kind="POS",
    )

    all_ok = all(ok for _, ok, _ in results)
    return all_ok, results


def main(argv: Optional[List[str]] = None) -> int:
    parser = argparse.ArgumentParser(description="Run the end-to-end processor verification suite.")
    parser.add_argument("--suite", choices=["all", "shared", "extended", "p9", "p2d", "negative"], default="all")
    parser.add_argument("--case", action="append", default=[], help="Specific case ID(s) to run (repeatable)")
    parser.add_argument("--profile", choices=sorted(run_program.PROFILES), default="reference",
                        help="build profile (docs/phases/02D/optimization.md); default reference")
    parser.add_argument("--predictor", choices=["static", "dynamic", "both"], default="static",
                        help="branch prediction; both also compares committed effects; default static")
    parser.add_argument("--program-csv", default=None,
                        help="write one row per program and predictor to this CSV (under build/)")
    parser.add_argument("--alu", default="logic", help="ALU source: logic | dsp_mult | dsp_rotate | <path>")
    parser.add_argument(
        "--compare-alus",
        action="store_true",
        help="Run identical selected suite on logic, dsp_mult, and dsp_rotate and diff all per-cycle events "
             "(reference profile, static prediction only)",
    )
    parser.add_argument("--top-source", default=None, help="Override top VHDL file (default: rtl/top/processor.vhd)")
    parser.add_argument("--vsim", default=None, help="Path to ModelSim vsim executable")
    parser.add_argument("--verbose", action="store_true")
    args = parser.parse_args(argv)

    if args.compare_alus and (args.profile != "reference" or args.predictor != "static"):
        print("ERROR: --compare-alus compares the legacy ALU candidates and needs --profile reference "
              "--predictor static", file=sys.stderr)
        return 2

    csv_path: Optional[pathlib.Path] = None
    if args.program_csv:
        csv_path = pathlib.Path(args.program_csv).resolve()
        try:
            csv_path.relative_to((REPO_ROOT / "build").resolve())
        except ValueError:
            print(f"ERROR: --program-csv must be under build/: {csv_path}", file=sys.stderr)
            return 2

    try:
        top_path, is_override = run_program.resolve_top_source(args.top_source)
        vsim_exe = run_program.find_vsim(args.vsim)
    except FileNotFoundError as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 2

    all_cases: List[Dict[str, Any]] = []
    for mpath in (MANIFEST_PATH, MANIFEST_2D_PATH):
        all_cases.extend(json.loads(mpath.read_text(encoding="utf-8"))["cases"])
    ids = [c.get("id") for c in all_cases]
    if len(ids) != len(set(ids)):
        print("ERROR: duplicate case IDs across manifests", file=sys.stderr)
        return 2

    # Validate every manifest case identifier & source path upfront before creating directories
    try:
        for c in all_cases:
            validate_manifest_case(c)
    except (ValueError, FileNotFoundError) as exc:
        print(f"ERROR: invalid manifest entry: {exc}", file=sys.stderr)
        return 2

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

    # Variants: (tag, alu_path, profile, predictor)
    variants: List[Tuple[str, pathlib.Path, str, str]] = []
    if args.compare_alus:
        for name in ("logic", "dsp_mult", "dsp_rotate"):
            variants.append((name, run_program.resolve_alu_source(name), "reference", "static"))
    else:
        alu_p = run_program.resolve_alu_source(args.alu)
        raw_tag = args.alu if args.alu in run_program.ALU_PRESETS else alu_p.stem
        alu_tag = run_program.validate_safe_id(raw_tag, "alu_tag")
        preds = ["static", "dynamic"] if args.predictor == "both" else [args.predictor]
        for pred in preds:
            tag = f"{args.profile}_{pred}" + ("" if alu_tag == "logic" else f"_{alu_tag}")
            variants.append((tag, alu_p, args.profile, pred))

    work_root = run_program.allocate_fresh_run_dir(
        run_program.DEDICATED_OUTPUT_ROOT / "suite", "session"
    )
    sha = git_revision()
    simulator = simulator_version(vsim_exe)
    print(f"TOP SOURCE: {top_path} ({'TEMPORARY OVERRIDE' if is_override else 'PRODUCTION'}) sha256={run_program.sha256_of(top_path)[:12]}")
    print(f"WORK ROOT : {work_root}")
    print(f"REVISION  : {sha}")
    print(f"SIMULATOR : {simulator}")

    overall_ok = True
    passed_by_alu: Dict[str, Dict[str, bool]] = {}
    events_by_alu: Dict[str, Dict[str, List[str]]] = {}
    summaries_by_alu: Dict[str, Dict[str, Dict[str, str]]] = {}
    commits_by_tag: Dict[str, Dict[str, List[str]]] = {}
    csv_rows: List[Dict[str, str]] = []

    for alu_tag, alu_path, profile, predictor in variants:
        print("=" * 76)
        print(f"VARIANT: {alu_tag}  profile={profile} predictor={predictor}  "
              f"ALU {alu_path.name} (sha256={run_program.sha256_of(alu_path)[:12]})")
        print("=" * 76)
        passed_by_alu[alu_tag] = {}
        events_by_alu[alu_tag] = {}
        summaries_by_alu[alu_tag] = {}
        commits_by_tag[alu_tag] = {}

        passed_cnt = 0
        failed_ids: List[str] = []
        for case in selected:
            cid = case["id"]
            ok, summary, log, ref_branches = run_case(
                case,
                alu_tag=alu_tag,
                alu_path=alu_path,
                top_path=top_path,
                vsim_exe=vsim_exe,
                work_root=work_root,
                verbose=args.verbose,
                profile=profile,
                predictor=predictor,
            )
            run_dir_str = summary.get("run_dir", "")
            trace_file = (pathlib.Path(run_dir_str) / "cpu_events.log") if run_dir_str else None
            bp_errors: List[str] = []
            if ok:
                bp_errors = check_bp_events(extract_bp_events(trace_file), summary, predictor == "dynamic",
                                            ref_branches)
                ok = not bp_errors
            passed_by_alu[alu_tag][cid] = ok
            events_by_alu[alu_tag][cid] = extract_canonical_events(trace_file)
            commits_by_tag[alu_tag][cid] = extract_committed_events(trace_file)
            summaries_by_alu[alu_tag][cid] = summary
            csv_rows.append(program_csv_row(sha, simulator, profile, predictor, cid, ok, summary, trace_file))
            status = "PASS" if ok else "FAIL"
            print(
                f"  {cid:<20} {status:<4} | cyc={summary.get('cycles','?'):<4} "
                f"iss={summary.get('issues','?'):<4} wb={summary.get('wb_wr','?'):<4} "
                f"out={summary.get('outs','?'):<3} wr={summary.get('mem_wrs','?'):<3} "
                f"stl={summary.get('load_stalls','?'):<3} gap={summary.get('fetch_gaps','?'):<4} "
                f"sp={summary.get('sp','???')} ccr={summary.get('ccr','???')} "
                f"cond={summary.get('cond','?')} miss={summary.get('misses','?')}"
            )
            if ok:
                passed_cnt += 1
            else:
                overall_ok = False
                failed_ids.append(cid)
                diag = [f"BRANCH CHECK FAILED: {err}" for err in bp_errors]
                diag += [line for line in log.splitlines() if DIAG_LINE.search(line)]
                for line in diag or [f"no diagnostic (status={summary.get('status', '?')})"]:
                    print(f"    DIAG [{cid}]: {line}", file=sys.stderr)

        print(
            f"SUITE SUMMARY [{alu_tag}]: {passed_cnt}/{len(selected)} passed"
            + (f" (FAILED: {', '.join(failed_ids)})" if failed_ids else "")
        )

    if args.compare_alus and len(selected) > 0:
        print("=" * 76)
        print("CROSS-ALU EQUIVALENCE CHECK (dsp_mult & dsp_rotate vs logic)")
        print("=" * 76)
        ref_tag = "logic"
        selected_ids = [c["id"] for c in selected]
        for cmp_tag in ("dsp_mult", "dsp_rotate"):
            eq_ok, eq_errors = check_alu_equivalence(
                ref_tag, cmp_tag, selected_ids, passed_by_alu, events_by_alu, summaries_by_alu
            )
            if eq_ok:
                print(
                    f"  {cmp_tag:<12} == {ref_tag}: 100% identical per-cycle ISSUE, WB, OUT, MEM_WR, "
                    f"control/interrupt events and SUMMARY across all {len(selected_ids)} completed passed programs!"
                )
            else:
                overall_ok = False
                for err in eq_errors:
                    print(f"  MISMATCH: {err}", file=sys.stderr)

    if args.predictor == "both" and not args.compare_alus and len(selected) > 0:
        a_tag, b_tag = variants[0][0], variants[1][0]
        print("=" * 76)
        print(f"STATIC vs DYNAMIC COMMITTED-EFFECT CHECK ({b_tag} vs {a_tag})")
        print("=" * 76)
        n_same = 0
        for case in selected:
            cid = case["id"]
            if not (passed_by_alu[a_tag].get(cid) and passed_by_alu[b_tag].get(cid)):
                overall_ok = False
                print(f"  MISMATCH: {cid}: not compared, a run failed", file=sys.stderr)
                continue
            errs = check_commit_equivalence(
                a_tag, b_tag, cid, commits_by_tag[a_tag][cid], commits_by_tag[b_tag][cid],
                summaries_by_alu[a_tag][cid], summaries_by_alu[b_tag][cid],
            )
            if errs:
                overall_ok = False
                for err in errs:
                    print(f"  MISMATCH: {err}", file=sys.stderr)
            else:
                n_same += 1
                print(f"  {cid:<20} same committed effects ({len(commits_by_tag[a_tag][cid])} events)")
        print(f"COMMIT EQUIVALENCE: {n_same}/{len(selected)} programs identical")

    if csv_path is not None:
        import csv
        csv_path.parent.mkdir(parents=True, exist_ok=True)
        with csv_path.open("w", newline="", encoding="utf-8") as fh:
            wr = csv.DictWriter(fh, fieldnames=list(PROGRAM_CSV_COLUMNS))
            wr.writeheader()
            wr.writerows(csv_rows)
        print(f"PROGRAM CSV: {csv_path} ({len(csv_rows)} rows)")

    if run_neg:
        print("=" * 76)
        print("P8 + PR8 REVIEW NEGATIVE & REGRESSION CHECKS (logic ALU)")
        print("=" * 76)
        neg_ok, _ = run_negative_tests(variants[0][1], top_path, vsim_exe, work_root)
        if not neg_ok:
            overall_ok = False

    print("=" * 76)
    print(f"OVERALL RESULT: {'PASS' if overall_ok else 'FAIL'}")
    return 0 if overall_ok else 1


if __name__ == "__main__":
    sys.exit(main())
