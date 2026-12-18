#!/usr/bin/env python3
"""D08 negative controls for the Phase 2D release (docs/phases/02D/verification.md).

    python experiments/release/mutants.py [--only NAME ...] [--list] [--audit]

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

--audit runs the audit mutants instead (see AUDIT_MUTANTS): each against the
full program suite and ten randomized programs (scripts/cpu/fuzz.py), and
reports which detector caught it. A detector counts as CAUGHT only on positive
evidence: exit code 1, a complete run (every program or seed reported, the
final result line present and consistent) and a functional diagnostic for
every failed program or seed. Any other exit, a missing diagnostic, an
incomplete run or tool trouble is an ERROR, never a catch (classify_suite,
classify_fuzz). Exit code 0 means every mutant was caught and no detector
reported an error.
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


# Audit mutants (python experiments/release/mutants.py --audit): representative
# faults in the core pipeline, not tied to one check. Each is run against two
# independent detectors, the full program suite and randomized programs, and
# the report says which of them caught it. A fault neither catches has escaped.
AUDIT_MUTANTS: List[Tuple[str, str, str, str, str]] = [
 ("a01_fwd_priority_b", "rtl/hazards/dependency_id.vhd",
  '"10" when b_ex2 = \'1\' else\n             "11" when b_mem = \'1\' else',
  '"11" when b_mem = \'1\' else\n             "10" when b_ex2 = \'1\' else',
  "port B forwarding prefers MEM over the younger EX2 producer"),
 ("a02_no_load_stall_ex2", "rtl/hazards/dependency_id.vhd",
  "((a_ex2 or b_ex2) and ex2_load);", "'0';",
  "no load-use stall when the load is in EX2"),
 ("a03_swap_step_fwd", "rtl/hazards/dependency_id.vhd",
  "\"01\" when a_ex1 = '1' and swap_step = '0' else", "\"01\" when a_ex1 = '1' else",
  "SWAP second step forwards port A from EX1 (its own first step)"),
 ("a04_no_jn_flag_clear", "rtl/pipeline/backend/cpu_backend.vhd",
  "      if ex2_jn = '1' then ccr(1) <= '0'; end if;\n", "",
  "a taken JN does not clear N"),
 ("a05_squash_keeps_flags", "rtl/pipeline/backend/cpu_backend.vhd",
  "      if kill_ex1 = '0' then\n        if ex1_en_zn = '1' then",
  "      if true then\n        if ex1_en_zn = '1' then",
  "a squashed instruction in EX1 still writes the flags"),
 ("a06_squash_keeps_ex2", "rtl/pipeline/backend/cpu_backend.vhd",
  "        ex2_ctrl  <= EMPTY_SLOT;\n        ex2_stack <= '0';\n        ex2_jmp   <= '0';",
  "        ex2_stack <= '0';\n        ex2_jmp   <= '0';",
  "a squashed instruction moves on to EX2 and completes"),
 ("a07_no_shadow_ccr", "rtl/pipeline/backend/cpu_backend.vhd",
  "      if fsm_push = '1' then\n        shadow_ccr <= ccr;", "      if fsm_push = '1' then\n        null;",
  "interrupt entry does not save the flags for RTI"),
 ("a08_store_data_unforwarded", "rtl/pipeline/backend/cpu_backend.vhd",
  "ex2_y(DATA_WIDTH-1 downto ADDR_WIDTH) <= b_fwd(DATA_WIDTH-1 downto ADDR_WIDTH);",
  "ex2_y(DATA_WIDTH-1 downto ADDR_WIDTH) <= ex1_b(DATA_WIDTH-1 downto ADDR_WIDTH);",
  "store data taken from the ID capture, without forwarding"),
 ("a09_int_rollback", "rtl/fetch/frontend/cpu_frontend.vhd",
  "                             or id_sw_int_s = '1'\n", "",
  "hardware interrupt over a pending INT pushes the wrong resume address"),
 ("a10_push_pc_plus1", "rtl/fetch/frontend/cpu_frontend.vhd",
  "ram_wdata <= PC_PAD & std_logic_vector(fetch_pc_r);", "ram_wdata <= PC_PAD & std_logic_vector(fetch_pc_r + 1);",
  "interrupt pushes resume address + 1"),
 ("a11_pop_address", "rtl/pipeline/backend/cpu_backend.vhd",
  "(0 => ex2_ctrl.mem_read, others => '0');",
  "(others => '0');",
  "POP reads the slot at SP instead of SP+1"),
 ("a12_pred_target_lost", "rtl/fetch/frontend/cpu_frontend.vhd",
  "                elsif pred_take_s = '1' then\n                  fetch_pc_r <= pred_target_s;        -- T waits for the port\n", "",
  "predicted target forgotten when the RAM port is busy"),
 ("a13_sync_rf_b_ex2", "rtl/pipeline/backend/cpu_backend.vhd",
  "qb <= ex2_y when fb_next = \"10\" else wb_data;", "qb <= wb_data;",
  "sync RF capture on port B misses a producer in EX2"),
 ("a14_sub_carry_in", "rtl/execute/execute_alu.vhd",
  "carry_in <= is_arith and (is_inc or to_sl(alu_op = ALU_SUB));", "carry_in <= is_arith and is_inc;",
  "SUB without the +1 carry-in"),
]

ALL_CASES = ["J1", "J2", "J3", "J4", "J5", "P1_all_29", "P1_spares", "P2_alu_io", "P3_shifts",
             "P4_branches_squash", "P5_stack_fwd", "P6_interrupts", "P7_out_hold", "P7_warm_reset",
             "P7_warm_reset_load", "P8_reloc", "P9_seed_20261", "P9_seed_20262", "D04_hand", "D04_pairs",
             "D05_fetch", "D06_wrong_path", "D07_no_train", "D07_int_predict", "D08_flag_squash",
             "D09_fwd_priority", "D10_hw_control", "SORT8"]
FUZZ_RUNS = [f"{seed} dynamic" for seed in range(1, 11)]
# name, command, the programs (suite) or "<seed> <mode>" runs (fuzz) a complete run reports.
DETECTORS = [("suite", cases(DYN, *ALL_CASES), ALL_CASES),
             ("fuzz", [PY, "scripts/cpu/fuzz.py", "--seeds", "1-10", "--profile", "optimized",
                       "--predictor", "dynamic"], FUZZ_RUNS)]
DETECTOR_TIMEOUT = 7200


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
            elif rc != 1:
                verdicts.append(("ERROR", f"{' '.join(cmd[2:])}: unexpected exit code {rc}"))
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


# --- Audit detectors -------------------------------------------------------
#
# A detector's verdict is PASSED, CAUGHT or ERROR. CAUGHT needs positive
# evidence of a functional mismatch; a nonzero exit alone is never enough.

# A functional diagnostic: a failed check of the bench against the ISA model
# (CHECK FAILED, including TIMEOUT - processor did not halt), of the branch-event
# checker (BRANCH CHECK FAILED) or an assertion of the RTL's own invariants.
FUNCTIONAL = re.compile(r"CHECK FAILED|" + run_suite.RTL_ASSERTION.pattern)
# A failed run whose diagnostics include one of these did not get as far as
# testing the design: bench input, profile, image, compiler or launch trouble.
SETUP_TROUBLE = re.compile(r"CHECK FAILED: (?:tb_cpu_program:|PROFILE ERROR)|zero directives|"
                           r"the trace has no line 'PROFILE|IMAGE ERROR|CPU_RUN_ERR|LAUNCH_ERROR|"
                           r"wall-clock timeout|" + TOOL_TROUBLE.pattern)
# Says the stimulus was not exercised, not that the design misbehaved.
NOT_EVIDENCE = re.compile(r"required stimulus never fired")

SUITE_ROW = re.compile(r"^  (\S+)\s+(PASS|FAIL) \| cyc=")
SUITE_DIAG = re.compile(r"^\s+DIAG \[([^\]]+)\]: (.*)$")
SUITE_SUMMARY = re.compile(r"^SUITE SUMMARY \[[^\]]*\]: (\d+)/(\d+) passed")
SUITE_RESULT = re.compile(r"^OVERALL RESULT: (PASS|FAIL)\s*$")
FUZZ_ROW = re.compile(r"^  seed (\d+)\s+(\S+)\s+(PASS|FAIL|TOOL_ERROR)\s+steps=")
FUZZ_RESULT = re.compile(r"^FUZZ RESULT: (PASS|FAIL) \((\d+)/(\d+) runs passed\)")
FUZZ_FAILED = re.compile(r"^  FAILED seed (\d+) (\S+): (\S+)\s*$")

Verdict = Tuple[str, str]  # (PASSED | CAUGHT | ERROR, detail)


def is_evidence(line: str) -> bool:
    return bool(FUNCTIONAL.search(line)) and not SETUP_TROUBLE.search(line) and not NOT_EVIDENCE.search(line)


def _exit_trouble(rc: Optional[int], out: str) -> Optional[str]:
    """Why this exit can be neither a pass nor a catch, before reading the output."""
    if rc is None:
        return "incomplete run: no exit status"
    if rc not in (0, 1):
        return f"unexpected exit code {rc}"
    trouble = TOOL_TROUBLE.search(out)
    if trouble:
        return f"tool trouble ({trouble[0]})"
    return None


def _explain_failures(diags: dict) -> Verdict:
    """CAUGHT if every failed run has a functional diagnostic and none shows setup trouble."""
    unexplained = [k for k, lines in diags.items()
                   if any(SETUP_TROUBLE.search(l) for l in lines) or not any(is_evidence(l) for l in lines)]
    if unexplained:
        k = unexplained[0]
        why = next((l for l in diags[k] if SETUP_TROUBLE.search(l)), diags[k][0] if diags[k] else "no diagnostic")
        return "ERROR", (f"missing diagnostic: {len(unexplained)} of {len(diags)} failed without a functional "
                         f"diagnostic ({', '.join(unexplained[:4])}{' ...' if len(unexplained) > 4 else ''}; "
                         f"{k}: {why.strip()[:110]})")
    k = next(iter(diags))
    first = next(l for l in diags[k] if is_evidence(l))
    return "CAUGHT", f"{len(diags)} failed, each with a functional diagnostic; {k}: {first.strip()[:110]}"


def classify_suite(rc: Optional[int], out: str, expected: List[str]) -> Verdict:
    """Verdict of run_suite.py on the programs in expected."""
    trouble = _exit_trouble(rc, out)
    if trouble:
        return "ERROR", trouble
    lines = out.splitlines()
    rows = [m.groups() for m in map(SUITE_ROW.match, lines) if m]
    summaries = [m.groups() for m in map(SUITE_SUMMARY.match, lines) if m]
    result = [m[1] for m in map(SUITE_RESULT.match, lines) if m]
    if len(result) != 1 or len(summaries) != 1:
        return "ERROR", (f"incomplete run: {len(summaries)} SUITE SUMMARY and {len(result)} OVERALL RESULT "
                         f"lines, expected one each")
    status = dict(rows)
    if len(rows) != len(expected) or set(status) != set(expected):
        missing = [c for c in expected if c not in status]
        return "ERROR", (f"incomplete run: {len(rows)} of {len(expected)} programs reported"
                         + (f", missing {', '.join(missing[:4])}" if missing else ", unexpected or repeated rows"))
    failed = [c for c in expected if status[c] == "FAIL"]
    n_pass, n_total = int(summaries[0][0]), int(summaries[0][1])
    if n_total != len(expected) or n_pass != len(expected) - len(failed):
        return "ERROR", f"inconsistent run: SUITE SUMMARY {n_pass}/{n_total}, rows show {len(failed)} failed"
    if rc == 0:
        if result[0] == "PASS" and not failed:
            return "PASSED", f"{n_pass}/{n_total} programs passed"
        return "ERROR", f"inconsistent run: exit 0 with OVERALL RESULT {result[0]} and {len(failed)} failed"
    if result[0] != "FAIL" or not failed:
        return "ERROR", f"unexplained failure: exit 1 with OVERALL RESULT {result[0]} and no failed program"
    diags = {c: [] for c in failed}
    for m in map(SUITE_DIAG.match, lines):
        if m and m[1] in diags:
            diags[m[1]].append(m[2])
    return _explain_failures(diags)


def classify_fuzz(rc: Optional[int], out: str, expected: List[str]) -> Verdict:
    """Verdict of fuzz.py on the "<seed> <mode>" runs in expected."""
    trouble = _exit_trouble(rc, out)
    if trouble:
        return "ERROR", trouble
    status, diags, current = {}, {}, None
    results, failed_list = [], []
    keys = []
    for line in out.splitlines():
        row = FUZZ_ROW.match(line)
        if row:
            current = f"{row[1]} {row[2]}"
            keys.append(current)
            status[current] = row[3]
            diags[current] = []
        elif current and line.startswith("    "):
            diags[current].append(line)
        else:
            current = None
            m = FUZZ_RESULT.match(line)
            if m:
                results.append(m.groups())
            m = FUZZ_FAILED.match(line)
            if m:
                failed_list.append((f"{m[1]} {m[2]}", m[3]))
    if len(results) != 1:
        return "ERROR", f"incomplete run: {len(results)} FUZZ RESULT lines, expected one"
    if len(keys) != len(expected) or set(keys) != set(expected):
        missing = [k for k in expected if k not in status]
        return "ERROR", (f"incomplete run: {len(keys)} of {len(expected)} runs reported"
                         + (f", missing seed {', '.join(missing[:4])}" if missing else ", unexpected or repeated rows"))
    tool = [k for k in expected if status[k] == "TOOL_ERROR"]
    if tool:
        return "ERROR", f"tool trouble: {len(tool)} runs reported TOOL_ERROR (seed {', '.join(tool[:4])})"
    failed = [k for k in expected if status[k] == "FAIL"]
    verdict, n_pass, n_total = results[0][0], int(results[0][1]), int(results[0][2])
    if n_total != len(expected) or n_pass != len(expected) - len(failed) or \
            sorted(failed_list) != sorted((k, "FAIL") for k in failed):
        return "ERROR", f"inconsistent run: FUZZ RESULT {n_pass}/{n_total}, rows show {len(failed)} failed"
    if rc == 0:
        if verdict == "PASS" and not failed:
            return "PASSED", f"{n_pass}/{n_total} runs passed"
        return "ERROR", f"inconsistent run: exit 0 with FUZZ RESULT {verdict} and {len(failed)} failed"
    if verdict != "FAIL" or not failed:
        return "ERROR", f"unexplained failure: exit 1 with FUZZ RESULT {verdict} and no failed run"
    return _explain_failures({f"seed {k}": diags[k] for k in failed})


CLASSIFIERS = {"suite": classify_suite, "fuzz": classify_fuzz}


def classify(det: str, rc: Optional[int], out: str, expected: List[str]) -> Verdict:
    return CLASSIFIERS[det](rc, out, expected)


def mutant_state(verdicts: List[Tuple[str, str, str]]) -> str:
    """ERROR if any detector could not give an answer, else CAUGHT if one caught it, else ESCAPED."""
    states = [v for _, v, _ in verdicts]
    if "ERROR" in states:
        return "ERROR"
    return "CAUGHT" if "CAUGHT" in states else "ESCAPED"


def run_detectors(tree: pathlib.Path, name: str, logs: pathlib.Path,
                  timeout: float = DETECTOR_TIMEOUT) -> List[Tuple[str, Optional[int], str]]:
    """Run every detector in tree, in parallel: (name, exit code or None, output) each."""
    # Both detectors start together in the same copy: create their common
    # output root first, so neither sees the other create it half-way.
    (tree / "build" / "phase2c").mkdir(parents=True, exist_ok=True)
    procs = []
    for det, cmd, _ in DETECTORS:
        log = logs / f"{name}_{det}.log"
        f = log.open("w", encoding="utf-8", errors="replace")
        f.write(" ".join(cmd) + "\n\n")
        f.flush()
        try:
            proc = subprocess.Popen(cmd, cwd=tree, stdout=f, stderr=subprocess.STDOUT, text=True)
        except OSError as exc:
            f.write(f"\nLAUNCH_ERROR: {exc}\n")
            proc = None
        procs.append((det, proc, f, log))
    out = []
    for det, proc, f, log in procs:
        rc = None
        if proc is not None:
            try:
                rc = proc.wait(timeout=timeout)
            except subprocess.TimeoutExpired:
                proc.kill()
                proc.wait()
                f.write(f"\nmutants.py: no exit after {timeout} s, killed\n")
        f.close()
        out.append((det, rc, log.read_text(encoding="utf-8", errors="replace")))
    return out


def judge(tree: pathlib.Path, name: str, logs: pathlib.Path) -> List[Tuple[str, str, str]]:
    """(detector, verdict, detail) of every detector run in tree."""
    expected = {det: exp for det, _, exp in DETECTORS}
    verdicts = []
    for det, rc, out in run_detectors(tree, name, logs):
        verdict, detail = classify(det, rc, out, expected[det])
        verdicts.append((det, verdict, f"exit {rc}: {detail}" if verdict == "ERROR" else detail))
    return verdicts


def audit_controls(selected: List[str], logs: pathlib.Path) -> List[Tuple[str, str, str]]:
    """Run every audit mutant against both detectors, in parallel."""
    results: List[Tuple[str, str, str]] = []
    control = judge(stage("a00_control"), "a00_control", logs)
    bad = [f"{d}: {v} ({detail})" for d, v, detail in control if v != "PASSED"]
    results.append(("a00_control", "ERROR" if bad else "PASS",
                    "unmutated copy did not pass: " + "; ".join(bad) if bad else
                    "unmutated copy passed: " + "; ".join(f"{d}: {detail}" for d, _, detail in control)))
    if bad:
        return results
    for name, rel, old, new, what in AUDIT_MUTANTS:
        if selected and name not in selected:
            continue
        tree = stage(name)
        err = mutate(tree, rel, old, new)
        if err:
            results.append((name, "ERROR", err))
            continue
        verdicts = judge(tree, name, logs)
        results.append((name, mutant_state(verdicts),
                        f"{what}; " + "; ".join(f"{d}: {v} ({detail})" for d, v, detail in verdicts)))
    return results


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--only", action="append", default=[], help="run only these mutants (repeatable)")
    parser.add_argument("--no-checkers", action="store_true", help="skip the checker controls")
    parser.add_argument("--list", action="store_true")
    parser.add_argument("--audit", action="store_true",
                        help="run the audit mutants against the suite and the randomized programs")
    args = parser.parse_args()
    if args.list:
        for m in MUTANTS:
            print(f"{m[0]:<28} {m[1]}: {m[5]}")
        for m in AUDIT_MUTANTS:
            print(f"{m[0]:<28} {m[1]}: {m[4]} (--audit)")
        return 0
    unknown = set(args.only) - {m[0] for m in MUTANTS} - {m[0] for m in AUDIT_MUTANTS}
    if unknown:
        print(f"ERROR: unknown mutant(s) {sorted(unknown)}", file=sys.stderr)
        return 2
    STAGE_ROOT.mkdir(parents=True, exist_ok=True)
    logs = run_program.allocate_fresh_run_dir(run_program.DEDICATED_OUTPUT_ROOT / "mutants", "logs")
    if args.audit:
        results = audit_controls(args.only, logs)
        width = max(len(r[0]) for r in results)
        for name, state, detail in results:
            print(f"{name:<{width}}  {state:<7} {detail}")
        n_caught = sum(r[1] == "CAUGHT" for r in results)
        n_error = sum(r[1] == "ERROR" for r in results)
        n_escaped = sum(r[1] == "ESCAPED" for r in results)
        bad = [r for r in results if r[1] not in ("CAUGHT", "PASS")]
        print(f"LOGS: {logs}")
        print(f"AUDIT RESULT: {'PASS' if not bad else 'FAIL'} ({n_caught}/{len(results) - 1} caught, "
              f"{n_escaped} escaped, {n_error} errors)")
        return 0 if not bad else 1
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
