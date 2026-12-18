#!/usr/bin/env python3
"""D08 negative controls for the Phase 2D release (docs/phases/02D/verification.md).

    python experiments/release/mutants.py [--only NAME ...] [--list]

Each RTL mutant injects one known defect into a staged copy of the working
tree (build/mut/<name>; the sources themselves are never touched) and runs
the checks that must catch it. A mutant passes only when every one of its
commands fails AND its output contains the expected diagnostic, so a tool
failure (compile error, missing file) is not counted as a catch: a mutant
whose substitution does not apply, or that breaks compilation, is reported
as an ERROR. An unmutated staged copy runs the same commands first and must
pass them all, which shows the staging itself is sound.

Checker controls feed known-bad data to the release checks without RTL
changes: tampered branch events and committed events, a wrong expected OUT,
a missing RAM write in the expectation and a timeout.

Exit code 0 means that the control passed and every mutant and checker
control was caught as expected.
"""
from __future__ import annotations

import argparse
import json
import pathlib
import re
import shutil
import subprocess
import sys
from typing import List, Optional, Tuple

ROOT = pathlib.Path(__file__).resolve().parents[2]
STAGE_ROOT = ROOT / "build" / "mut"
STAGED_PREFIXES = ("rtl/", "scripts/", "verification/", "assembler/", "quartus/static/sources.txt")
sys.path.insert(0, str(ROOT / "scripts" / "cpu"))

import isa_ref  # noqa: E402
import run_program  # noqa: E402
import run_suite  # noqa: E402

PY = sys.executable
SUITE = "scripts/cpu/run_suite.py"
TESTS = "scripts/run_tests.py"

# Commands, run from the staged root. Every one must fail on a mutant.
D01 = [PY, TESTS, "run", "tb_fe_branch_predictor"]
DYN = [PY, SUITE, "--profile", "optimized", "--predictor", "dynamic"]
OPT_STATIC = [PY, SUITE, "--profile", "optimized", "--predictor", "static"]


def cases(cmd: List[str], *ids: str) -> List[str]:
    out = list(cmd)
    for cid in ids:
        out += ["--case", cid]
    return out


# name, file, old text, new text, [(command, expected diagnostic)], what it shows.
# old and new may be tuples of texts for a mutant that needs several edits.
MUTANTS: List[Tuple[str, str, object, object, List[Tuple[List[str], str]], str]] = [
    ("m01_table_wrap", "rtl/fetch/branch_predictor.vhd",
     """if upd_taken = '1' and entry /= "11" then""", """if upd_taken = '1' then""",
     [(D01, "CHECK FAILED"), (cases(DYN, "D04_hand"), "CHECK FAILED")],
     "a counter that wraps 11 to 00 instead of saturating"),
    ("m02_reset_10", "rtl/fetch/branch_predictor.vhd",
     """constant WEAK_NOT_TAKEN : bp_counter_t := "01";""", """constant WEAK_NOT_TAKEN : bp_counter_t := "10";""",
     [(D01, "CHECK FAILED"), (cases(DYN, "D04_hand"), "CHECK FAILED")],
     "reset to weakly taken"),
    ("m03_train_every_issue", "rtl/fetch/frontend/cpu_frontend.vhd",
     ("upd_en => bp_upd_en,", "    signal opcode_s   : opcode_t;\n  begin\n"),
     ("upd_en => upd_en_m,",
      "    signal opcode_s   : opcode_t;\n    signal upd_en_m   : std_logic;\n  begin\n"
      "    upd_en_m <= bp_upd_en or issue_s;\n"),
     [(cases(DYN, "D07_no_train"), "predictor entry")],
     "training by every issued instruction (JMP, CALL, RET, ...): only the table mirror sees it"),
    ("m04_lookup_index", "rtl/fetch/frontend/cpu_frontend.vhd",
     "lookup_idx <= id_pc_p1_r(2 downto 0) - 1;", "lookup_idx <= id_pc_p1_r(2 downto 0);",
     [(cases(DYN, "D04_pairs"), "BRANCH CHECK FAILED")],
     "lookup with P+1 instead of P"),
    ("m05_recovery_ignores_pred", "rtl/pipeline/backend/cpu_backend.vhd",
     "redirect    <= ex2_jmp or (ex2_cond and (ex2_taken xor ex2_pred));",
     "redirect    <= ex2_jmp or (ex2_cond and ex2_taken);",
     [(cases(DYN, "D04_hand"), "CHECK FAILED")],
     "recovery from the outcome alone, not outcome xor prediction"),
    ("m06_recover_to_target", "rtl/pipeline/backend/cpu_backend.vhd",
     "redirect_pc <= ex2_imm when (ex2_jmp or ex2_taken) = '1' else ex2_b_low;",
     "redirect_pc <= ex2_imm;",
     [(cases(DYN, "D04_hand"), "CHECK FAILED")],
     "a not-taken miss recovering to T instead of F"),
    ("m07_rf_sync_no_bypass", "rtl/pipeline/backend/cpu_backend.vhd",
     """sel_a_next <= "10" when fa_next = "00" and keep_a = '1' else fa_next;""",
     "sel_a_next <= fa_next;",
     [(cases(OPT_STATIC, "SORT8", "P5_stack_fwd"), "CHECK FAILED")],
     "synchronous RF without the same-edge WB capture on port A"),
    ("m08_rf_sync_no_link", "rtl/pipeline/backend/cpu_backend.vhd",
     "or id_is_imm = '1' or id_link_b = '1' else '0';", "or id_is_imm = '1' else '0';",
     [(cases(DYN, "D04_hand"), "CHECK FAILED")],
     "synchronous RF capture of B forgetting the CALL return address and F"),
    ("m09_dsp_shr_carry", "rtl/execute/execute_alu.vhd",
     "or (product(31) and take_high);", "or (product(30) and take_high);",
     [([PY, TESTS, "run", "tb_ex_execute_alu_dsp"], "CHECK FAILED"),
      (cases(OPT_STATIC, "P3_shifts"), "CHECK FAILED")],
     "a wrong SHR carry in the DSP shifter"),
]


def stage(name: str) -> pathlib.Path:
    """Copy the working tree's tracked and unignored files that the checks use."""
    dest = STAGE_ROOT / name
    if dest.exists():
        if not (dest / ".made_by_mutants").is_file():
            raise SystemExit(f"{dest} exists and was not made by this script")
        shutil.rmtree(dest)
    listed = subprocess.run(["git", "ls-files", "-co", "--exclude-standard"], cwd=ROOT,
                            capture_output=True, text=True, check=True).stdout.splitlines()
    for rel in listed:
        if rel.startswith(STAGED_PREFIXES) and (ROOT / rel).is_file():
            target = dest / rel
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(ROOT / rel, target)
    (dest / ".made_by_mutants").write_text("build/mut: staged copies for experiments/release/mutants.py\n")
    return dest


def mutate(tree: pathlib.Path, rel: str, old, new) -> Optional[str]:
    path = tree / rel
    norm = path.read_bytes().decode().replace("\r\n", "\n")
    olds = old if isinstance(old, tuple) else (old,)
    news = new if isinstance(new, tuple) else (new,)
    for o, n in zip(olds, news):
        if norm.count(o) != 1:
            return f"substitution matches {norm.count(o)} times in {rel}"
        norm = norm.replace(o, n)
    path.write_bytes(norm.encode())
    return None


def run(tree: pathlib.Path, cmd: List[str], log: pathlib.Path) -> Tuple[int, str]:
    proc = subprocess.run(cmd, cwd=tree, capture_output=True, text=True, errors="replace", timeout=3600)
    out = proc.stdout + proc.stderr
    log.write_text(" ".join(cmd) + "\n\n" + out, encoding="utf-8")
    return proc.returncode, out


# Markers of a broken run rather than a caught defect.
TOOL_TROUBLE = re.compile(r"\((?:vcom|vlog)-\d+\)|CPU_RUN_ERR: compile|FAIL compile:|Traceback|LAUNCH_ERROR"
                          r"|ASM_ERROR|USAGE_ERROR")


def rtl_controls(selected: List[str], logs: pathlib.Path) -> List[Tuple[str, str, str]]:
    results: List[Tuple[str, str, str]] = []
    commands = []
    for m in MUTANTS:
        if not selected or m[0] in selected:
            for cmd, _ in m[4]:
                if cmd not in commands:
                    commands.append(cmd)
    if not commands:
        return results
    # Control: the unmutated copy must pass every command used below.
    tree = stage("m00_control")
    ok = True
    for k, cmd in enumerate(commands):
        rc, _ = run(tree, cmd, logs / f"m00_control_{k}.log")
        if rc != 0:
            ok = False
            results.append(("m00_control", "ERROR", f"unmutated copy failed: {' '.join(cmd[1:])}"))
    if ok:
        results.append(("m00_control", "PASS", f"unmutated copy passed all {len(commands)} commands"))
    for name, rel, old, new, checks, what in MUTANTS:
        if selected and name not in selected:
            continue
        tree = stage(name)
        err = mutate(tree, rel, old, new)
        if err:
            results.append((name, "ERROR", err))
            continue
        verdicts = []
        for k, (cmd, diag) in enumerate(checks):
            rc, out = run(tree, cmd, logs / f"{name}_{k}.log")
            trouble = TOOL_TROUBLE.search(out)
            if rc == 0:
                verdicts.append(("MISSED", f"{' '.join(cmd[2:])} passed"))
            elif trouble:
                verdicts.append(("ERROR", f"{' '.join(cmd[2:])}: tool trouble ({trouble[0]})"))
            elif diag not in out:
                verdicts.append(("ERROR", f"{' '.join(cmd[2:])} failed without '{diag}'"))
            else:
                verdicts.append(("CAUGHT", f"{' '.join(cmd[2:])}: '{diag}'"))
        state = "PASS" if all(v == "CAUGHT" for v, _ in verdicts) else (
            "MISSED" if any(v == "MISSED" for v, _ in verdicts) else "ERROR")
        results.append((name, state, f"{what}; " + "; ".join(f"{v} {d}" for v, d in verdicts)))
    return results


def checker_controls(logs: pathlib.Path) -> List[Tuple[str, str, str]]:
    """Known-bad data fed to the release checks. Each must be rejected."""
    results: List[Tuple[str, str, str]] = []
    vsim = run_program.find_vsim(None)
    work = run_program.allocate_fresh_run_dir(run_program.DEDICATED_OUTPUT_ROOT / "mutants", "checkers")
    case = next(c for c in json.loads(run_suite.MANIFEST_2D_PATH.read_text())["cases"]
                if c["id"] == "D04_hand")
    ok, summary, log, ref = run_suite.run_case(
        case, alu_tag="logic", alu_path=run_program.resolve_alu_source("logic"),
        top_path=run_program.resolve_top_source(None)[0], vsim_exe=vsim, work_root=work,
        profile="optimized", predictor="dynamic")
    trace = pathlib.Path(summary.get("run_dir", "")) / "cpu_events.log"
    if not ok or not trace.is_file():
        return [("c00_positive_run", "ERROR", "the unmodified D04_hand run failed")]
    events = run_suite.extract_bp_events(trace)
    base_errors = run_suite.check_bp_events(events, summary, True, ref)
    results.append(("c00_positive_run", "PASS" if not base_errors else "ERROR",
                    "D04_hand optimized dynamic passes the branch checks" if not base_errors else base_errors[0]))
    real = [i for i, e in enumerate(events) if e[0] >= 0]

    def expect_reject(name: str, evs, summ, dyn=True, ref_b=ref, what=""):
        errs = run_suite.check_bp_events(evs, summ, dyn, ref_b)
        results.append((name, "PASS" if errs else "MISSED", f"{what}: {errs[0] if errs else 'accepted'}"))

    k = real[3]
    flipped = list(events)
    pc, pred, act, miss = flipped[k]
    flipped[k] = (pc, 1 - pred, act, 1 - miss)
    expect_reject("c01_flipped_prediction", flipped, summary, what="one prediction flipped (with its miss)")
    dropped = [e for i, e in enumerate(events) if i != real[2]]
    expect_reject("c02_missing_event", dropped, summary, what="one branch event missing")
    outcome = list(events)
    pc, pred, act, miss = outcome[real[0]]
    outcome[real[0]] = (pc, pred, 1 - act, 1 - miss)
    expect_reject("c03_wrong_outcome", outcome, summary, what="one outcome flipped")
    moved = list(events)
    pc, pred, act, miss = moved[real[1]]
    moved[real[1]] = ((pc + 8) % 4096, pred, act, miss)
    expect_reject("c04_wrong_branch_pc", moved, summary, what="one branch at an aliased address")
    expect_reject("c05_static_model_on_dynamic", events, summary, dyn=False,
                  what="dynamic events checked as a static build")
    bad_sum = dict(summary, misses=str(int(summary["misses"]) - 1))
    expect_reject("c06_summary_count", events, bad_sum, what="SUMMARY misses off by one")

    commits = run_suite.extract_committed_events(trace)
    altered = list(commits)
    j = next(i for i, e in enumerate(altered) if e.startswith("OUT "))
    altered[j] = altered[j].replace("val=", "val=F")[:len(altered[j])]
    errs = run_suite.check_commit_equivalence("a", "b", "D04_hand", commits, altered, summary, summary)
    results.append(("c07_commit_out_differs", "PASS" if errs else "MISSED", errs[0] if errs else "accepted"))
    errs = run_suite.check_commit_equivalence("a", "b", "D04_hand", commits, [], summary, summary)
    results.append(("c08_commit_missing_trace", "PASS" if errs else "MISSED", errs[0] if errs else "accepted"))

    # Wrong expectations through the real program bench, optimized dynamic.
    asm = ROOT / case["asm"]
    mem = work / "d04_hand.mem"
    ok_asm, msg = run_program.assemble_to_mem(asm, mem)
    if not ok_asm:
        return results + [("c09_wrong_out", "ERROR", msg)]
    res = isa_ref.simulate_image(isa_ref.read_mem_image(mem))
    good = work / "good.expect"
    isa_ref.write_expect_file(res, good)
    lines = good.read_text(encoding="ascii").splitlines()
    i_out = next(i for i, ln in enumerate(lines) if ln.startswith("OUT "))
    i_wr = next(i for i, ln in enumerate(lines) if ln.startswith("MEM_WR "))
    variants = {
        "c09_wrong_out": lines[:i_out] + ["OUT 00000BAD"] + lines[i_out + 1:],
        "c10_missing_ram_write": lines[:i_wr] + lines[i_wr + 1:],
    }
    for name, content in variants.items():
        exp = work / f"{name}.expect"
        exp.write_text("\n".join(content) + "\n", encoding="ascii")
        rc, summ, out = run_program.run_single_program(
            asm, run_name=name, run_dir=work / name, alu_source=run_program.resolve_alu_source("logic"),
            top_source=run_program.resolve_top_source(None)[0], expect_file=exp, max_cycles=600,
            vsim_exe=vsim, profile="optimized", predictor="dynamic")
        (logs / f"{name}.log").write_text(out, encoding="utf-8")
        caught = rc != 0 and summ.get("status") == "FAILED" and "CHECK FAILED" in out
        results.append((name, "PASS" if caught else "MISSED", f"exit={rc} status={summ.get('status')}"))
    rc, summ, out = run_program.run_single_program(
        asm, run_name="c11_timeout", run_dir=work / "c11_timeout",
        alu_source=run_program.resolve_alu_source("logic"), top_source=run_program.resolve_top_source(None)[0],
        expect_file=good, max_cycles=60, vsim_exe=vsim, profile="optimized", predictor="dynamic")
    (logs / "c11_timeout.log").write_text(out, encoding="utf-8")
    caught = rc != 0 and summ.get("status") == "TIMEOUT"
    results.append(("c11_timeout", "PASS" if caught else "MISSED", f"exit={rc} status={summ.get('status')}"))
    row = run_suite.program_csv_row("x", "x", "optimized", "dynamic", "c11", rc == 0, summ, None)
    results.append(("c12_csv_marks_failure", "PASS" if row["status"] == "FAIL" else "MISSED",
                    f"CSV status {row['status']} for the timed-out run"))
    return results


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--only", action="append", default=[], help="run only these mutants (repeatable)")
    parser.add_argument("--no-checkers", action="store_true", help="skip the checker controls")
    parser.add_argument("--list", action="store_true")
    args = parser.parse_args()
    if args.list:
        for m in MUTANTS:
            print(f"{m[0]:<28} {m[1]}: {m[5]}")
        return 0
    unknown = set(args.only) - {m[0] for m in MUTANTS}
    if unknown:
        print(f"ERROR: unknown mutant(s) {sorted(unknown)}", file=sys.stderr)
        return 2
    STAGE_ROOT.mkdir(parents=True, exist_ok=True)
    logs = run_program.allocate_fresh_run_dir(run_program.DEDICATED_OUTPUT_ROOT / "mutants", "logs")
    results = rtl_controls(args.only, logs)
    if not args.no_checkers and not args.only:
        results += checker_controls(logs)
    width = max(len(r[0]) for r in results) if results else 10
    for name, state, detail in results:
        print(f"{name:<{width}}  {state:<6} {detail}")
    bad = [r for r in results if r[1] != "PASS"]
    print(f"LOGS: {logs}")
    print(f"MUTANTS RESULT: {'PASS' if not bad else 'FAIL'} ({len(results) - len(bad)}/{len(results)})")
    return 0 if not bad else 1


if __name__ == "__main__":
    sys.exit(main())
