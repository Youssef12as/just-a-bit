#!/usr/bin/env python3
"""Validate one submission package with nothing but the files inside it.

    python scripts/release/validate.py PACKAGE_DIR --evidence DIR
        [--suite package|full] [--external] [--negatives] [--waves]
        [--gui] [--quartus] [--ta-cases DIR]

PACKAGE_DIR is an extracted package (or a staged copy). Every simulation runs
the package's own simulation/run.do (or a TA case script) in a fresh
`vsim -c`, from the package's simulation folder, with the package's own
assembler, testbench, RTL and Quartus
settings. Every Quartus build compiles the package's own quartus/processor.qpf
in place. Nothing from the repository is compiled or simulated.

From the repository this script only takes the tester's side: the oracle
(scripts/cpu/isa_ref.py and the verification manifests, which give the
expected results of the full suite), the trace checks of
scripts/cpu/run_suite.py (branch events replayed against the predictor model,
static and dynamic committed effects compared), the report parser and mapping
checks of quartus/static/build.py, and the Phase 2D CSVs for comparison.

Checks, each recorded as PASS or FAIL in DIR/validation.json:
  integrity   every file listed in RELEASE.json is present with its SHA-256,
              and no other file is
  privacy     no text file holds this machine's paths, user or host name
  assemble    each programs/*.asm assembled from scratch by the package
              assembler equals the shipped programs/*.mem
  programs    each package program, static and dynamic, with its own .stim
              and .expect, as a user runs it (--suite package, always run)
  full        the 28 verification programs, static and dynamic, with
              expectations written by the oracle into DIR (--suite full)
  external    scripts/release/external/ext_validation.asm, a program that is
              not in the package, against hand-derived and oracle results
  equivalence static and dynamic committed effects identical per program
  waves       simulation/check_waves.do, static and dynamic
  gui         (--gui) the GUI run: every course signal is in the wave window
  ta          (--ta-cases DIR) the five TA cases imported with the package's
              import_ta_cases.do, then each run with its own <Case>.do in both
              prediction modes: VERIFIED PASS against the package's
              expectation, plus checkpoints of this script (ta_checkpoints)
              read from the trace and the final memory
  ta_edit     (--ta-cases) a TA case edited in place and one with other
              inputs give EXPLORATORY runs with the changed results; after
              the original is restored the run is VERIFIED PASS again
  gui_ta      (--gui with --ta-cases) Memory.do in the GUI: course waves, the
              RAM in the Memory window, a screenshot
  negatives   a wrong expectation, a missing program, a broken wave path and
              a mismatched Quartus revision must each be rejected
  quartus     both revisions compiled in place; generics, mapping, .sof
  pathlen     longest path inside the package after the runs

Exit code 0 only if every check that ran passed.
"""
from __future__ import annotations

import argparse
import csv
import getpass
import hashlib
import importlib.util
import json
import os
import re
import shutil
import socket
import subprocess
import sys
import time
from dataclasses import dataclass, field
from pathlib import Path
from typing import Dict, List, Optional, Tuple

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts" / "cpu"))
import isa_ref  # noqa: E402  (oracle: never copied into a package)
import run_program  # noqa: E402
import run_suite  # noqa: E402

EXTERNAL = ROOT / "scripts" / "release" / "external"
MANIFESTS = [ROOT / "verification" / "programs" / "phase2c" / "manifest.json",
             ROOT / "verification" / "programs" / "phase2d" / "manifest.json"]
HISTORICAL = [ROOT / "experiments" / "release" / "fits.csv",
              ROOT / "experiments" / "release" / "fits_dsp_only.csv"]
HISTORICAL_PROGRAMS = {"optimized": ROOT / "experiments" / "release" / "programs.csv",
                       "dsp_only": ROOT / "experiments" / "release" / "programs_dsp_only.csv"}
PREDICTORS = ("static", "dynamic")
REVISIONS = {"static": "processor", "dynamic": "processor_dynamic"}

# The programs each package ships: (name in the package, source in this
# repository, manifest case or None, extra for cases outside the manifests).
# Expectations come from the manifest, or from isa_ref for the cases marked
# use_isa_ref and for the two cases without a manifest entry.
PACKAGE_PROGRAMS = [
    ("sort8", "verification/programs/phase2d/sort8.asm", "SORT8", None),
    ("arithmetic", "verification/programs/arithmetic.asm", None, {"in_values": []}),
    ("in_add_out", "assembler/examples/smoke.asm", None,
     {"stimulus": ["IN_CYC 0 00000005"], "in_values": [5]}),
    ("all_instructions", "verification/programs/phase2c/p1_all_29.asm", "P1_all_29", None),
    ("stack_and_forwarding", "verification/programs/phase2c/p5_stack_fwd.asm", "P5_stack_fwd", None),
    ("interrupts", "verification/programs/phase2c/p6_interrupts.asm", "P6_interrupts", None),
    ("branch_prediction", "verification/programs/phase2d/d04_hand.asm", "D04_hand", None),
]


def posix(p: Path) -> str:
    return str(p).replace("\\", "/")


def sha256(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def load_build():
    spec = importlib.util.spec_from_file_location("quartus_static_build", ROOT / "quartus" / "static" / "build.py")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def manifest_cases() -> Dict[str, dict]:
    cases = {}
    for path in MANIFESTS:
        for case in json.loads(path.read_text(encoding="utf-8"))["cases"]:
            cases[case["id"]] = case
    return cases


def find_vsim() -> str:
    found = os.environ.get("VSIM") or shutil.which("vsim")
    if not found:
        raise SystemExit("vsim not found: put ModelSim on PATH or set VSIM")
    return found


# --------------------------------------------------------------------------
# Oracle: expected results, written outside the package
# --------------------------------------------------------------------------

@dataclass
class Case:
    cid: str
    program: Path
    stim: Optional[Path] = None
    expect: Optional[Path] = None
    ref_branches: Optional[List[Tuple[int, int]]] = None
    memory: Dict[int, int] = field(default_factory=dict)   # address -> final word
    max_cycles: int = 5000


def oracle(cid: str, program: Path, case: Optional[dict], extra: Optional[dict], folder: Path) -> Case:
    """Write <cid>.stim and <cid>.expect into folder from the manifest entry or
    from isa_ref, and copy the program there, so that a run reads nothing from
    this repository. The program is assembled here with this repository's
    assembler, only to feed isa_ref."""
    folder.mkdir(parents=True, exist_ok=True)
    if program.parent.resolve() != folder.resolve():
        copy = folder / f"{cid}{program.suffix.lower()}"
        shutil.copyfile(program, copy)
        program = copy
    stimulus = (case or {}).get("stimulus") or (extra or {}).get("stimulus") or []
    stim = None
    if stimulus:
        stim = folder / f"{cid}.stim"
        stim.write_text("\n".join(stimulus) + "\n", encoding="ascii")
    expect = folder / f"{cid}.expect"
    branches = None
    if case is not None and not case.get("use_isa_ref"):
        run_suite.write_expect_from_manifest(case["expected"], expect)
    else:
        if program.suffix.lower() == ".mem":
            image = program
        else:
            image = folder / f"{cid}_oracle.mem"
            ok, msg = run_program.assemble_to_mem(program, image)
            if not ok:
                raise SystemExit(f"oracle cannot assemble {program}: {msg}")
        hw = [(int(p, 16), int(k)) for p, k in (case or {}).get("ref_hw_after", [])]
        hw += [tuple(x) for x in (extra or {}).get("hw_after", [])]
        res = isa_ref.simulate_image(isa_ref.read_mem_image(image),
                                     in_values=(extra or {}).get("in_values"), hw_after=hw)
        if not res.halted:
            raise SystemExit(f"oracle: {cid} does not halt")
        isa_ref.write_expect_file(res, expect)
        branches = list(res.branches)
    max_cycles = max(5000, int((case or {}).get("max_cycles", 0)))
    return Case(cid, program, stim, expect, branches, max_cycles=max_cycles)


def full_suite(folder: Path) -> List[Case]:
    cases = []
    for cid, case in manifest_cases().items():
        if case.get("raw_spares"):
            program = folder / "p1_spares.mem"
            folder.mkdir(parents=True, exist_ok=True)
            run_suite.build_p1_spares_mem(program)
        else:
            program = ROOT / case["asm"]
        cases.append(oracle(cid, program, case, None, folder))
    return cases


def package_suite(pkg: Path, folder: Path) -> List[Case]:
    """The package's own programs with the package's own .stim and .expect.
    The oracle is consulted only for the branch list of isa_ref programs."""
    cases, manifest = [], manifest_cases()
    for name, source, cid, extra in PACKAGE_PROGRAMS:
        program = pkg / "programs" / f"{name}.asm"
        ref = oracle(f"pkg_{name}", ROOT / source, manifest.get(cid) if cid else None, extra, folder / "oracle")
        cases.append(Case(name, program, None, None, ref.ref_branches))
    return cases


def external_cases(folder: Path) -> List[Case]:
    folder.mkdir(parents=True, exist_ok=True)
    for name in ("ext_validation.asm", "ext_validation.stim", "ext_validation.expect"):
        shutil.copyfile(EXTERNAL / name, folder / name)
    program = folder / "ext_validation.asm"
    hand = Case("EXT_hand", program, folder / "ext_validation.stim", folder / "ext_validation.expect",
                memory={0x104: 0xAA, 0x120: 0xACE, 0x100: 0x11, 0x103: 0x44})
    ref = oracle("EXT_isa_ref", program, None,
                 {"stimulus": (EXTERNAL / "ext_validation.stim").read_text().split("\n")[:2],
                  "in_values": [0x30], "hw_after": [(0x0C0, 1)]}, folder)
    ref.memory = dict(hand.memory)
    return [hand, ref]


# --------------------------------------------------------------------------
# Running the package
# --------------------------------------------------------------------------

@dataclass
class Run:
    tag: str
    rc: int
    log: str
    trace: Optional[Path]
    memory: Optional[Path]
    summary: Dict[str, str]
    seconds: float


def run_do(pkg: Path, ev: Path, tag: str, program: Optional[Path], predictor: str = "static", *,
           stim: Optional[Path] = None, expect: Optional[Path] = None, observe: bool = False,
           max_cycles: Optional[int] = None, script: str = "run.do", gui: bool = False,
           after: str = "", timeout: int = 900) -> Run:
    """One fresh vsim process in pkg/simulation running `do <script> <program> <predictor>`."""
    sets = []
    if stim:
        sets.append(f"set STIM {{{posix(stim)}}}")
    if expect:
        sets.append(f"set EXPECT {{{posix(expect)}}}")
    if observe:
        sets.append("set EXPECT none")
    if max_cycles:
        sets.append(f"set MAX_CYCLES {max_cycles}")
    args = f" {{{posix(program)}}} {predictor}" if program else ""
    command = "; ".join(sets + [f"do {script}{args}"])
    if after:
        command = after.replace("@RUN@", command)
    ev.mkdir(parents=True, exist_ok=True)
    log_file = ev / f"{tag}.log"
    vsim = find_vsim()
    argv = [vsim, "-gui", "-l", str(log_file), "-do", command] if gui else [vsim, "-c", "-do", command]
    start = time.time()
    try:
        proc = subprocess.run(argv, cwd=pkg / "simulation", stdin=subprocess.DEVNULL, capture_output=True,
                              text=True, errors="replace", timeout=timeout)
        rc, log = proc.returncode, proc.stdout + proc.stderr
    except subprocess.TimeoutExpired as exc:
        rc, log = 124, f"TIMEOUT after {timeout}s\n{exc.stdout or ''}"
    if gui and log_file.is_file():
        log = log_file.read_text(errors="replace") + log
    log_file.write_text(log, encoding="utf-8")
    trace = memory = None
    summary: Dict[str, str] = {}
    out = pkg / "simulation" / "out"
    if (out / "trace.log").is_file():
        trace = ev / f"{tag}.trace.log"
        shutil.copy2(out / "trace.log", trace)
        for line in trace.read_text(errors="replace").splitlines():
            if line.startswith("SUMMARY "):
                summary = dict(kv.split("=", 1) for kv in line[8:].split() if "=" in kv)
    if (out / "final_memory.mem").is_file():
        memory = ev / f"{tag}.final_memory.mem"
        shutil.copy2(out / "final_memory.mem", memory)
    return Run(tag, rc, log, trace, memory, summary, round(time.time() - start, 1))


def profile_line(config: dict, predictor: str) -> str:
    b = lambda v: "true" if v else "false"
    return (f"PROFILE dynamic={b(predictor == 'dynamic')} sync_rf={b(config['USE_SYNC_RF'])} "
            f"dsp_shift={b(config['USE_DSP_SHIFT'])}")


def judge(run: Run, case: Case, predictor: str, config: dict) -> List[str]:
    errors = []
    if run.rc != 0 or "RUN: PASS" not in run.log:
        fail = [l for l in run.log.splitlines() if "RUN: FAIL" in l or "** Error" in l or "CHECK FAILED" in l]
        errors.append(f"exit {run.rc}: " + (" | ".join(fail[:3]) or "no RUN: PASS line"))
        return errors
    text = run.trace.read_text(errors="replace") if run.trace else ""
    if profile_line(config, predictor) not in text:
        errors.append(f"trace lacks '{profile_line(config, predictor)}'")
    if run.summary.get("halted") != "true":
        errors.append("did not halt")
    errors += run_suite.check_bp_events(run_suite.extract_bp_events(run.trace), run.summary,
                                        predictor == "dynamic", case.ref_branches)
    if case.memory:
        words = run.memory.read_text().splitlines() if run.memory else []
        if len(words) != 4096 or not all(re.fullmatch(r"[0-9A-F]{8}", w) for w in words):
            errors.append(f"final_memory.mem is not 4096 lines of 8 hex digits ({len(words)} lines)")
        else:
            for addr, want in case.memory.items():
                if int(words[addr], 16) != want:
                    errors.append(f"final memory [{addr:03X}] = {words[addr]}, expected {want:08X}")
    return errors


def run_cases(pkg: Path, ev: Path, cases: List[Case], config: dict, group: str,
              results: dict, rows: List[dict], use_files: bool = True) -> None:
    for case in cases:
        runs = {}
        for predictor in PREDICTORS:
            tag = f"{group}_{case.cid}_{predictor}"
            run = run_do(pkg, ev / group, tag, case.program, predictor,
                         stim=case.stim if use_files else None, expect=case.expect if use_files else None,
                         max_cycles=case.max_cycles if use_files else None)
            errors = judge(run, case, predictor, config)
            runs[predictor] = run
            rows.append({"group": group, "program": case.cid, "mode": predictor,
                         "result": "PASS" if not errors else "FAIL", "seconds": run.seconds,
                         "cycles": run.summary.get("halt_cycles", ""), "retired": run.summary.get("retired", ""),
                         "conditional": run.summary.get("cond", ""), "misses": run.summary.get("misses", ""),
                         "outs": run.summary.get("outs", ""), "errors": "; ".join(errors)})
            print(f"  {rows[-1]['result']}  {group:9s} {case.cid:20s} {predictor:7s} "
                  f"cycles={rows[-1]['cycles']:>5s} misses={rows[-1]['misses']:>3s} {run.seconds:5.1f}s"
                  + (f"  {errors[0][:150]}" if errors else ""), flush=True)
        equal = run_suite.check_commit_equivalence(
            "static", "dynamic", case.cid,
            run_suite.extract_committed_events(runs["static"].trace),
            run_suite.extract_committed_events(runs["dynamic"].trace),
            runs["static"].summary, runs["dynamic"].summary)
        results.setdefault("equivalence", []).append(
            {"group": group, "program": case.cid, "result": "PASS" if not equal else "FAIL", "errors": equal})


# --------------------------------------------------------------------------
# TA test cases
# --------------------------------------------------------------------------

TA_CASES = ["OneOperand", "TwoOperand", "Memory", "Branch", "BranchPrediction"]
TA_EXPECTED = {
    "OneOperand": "OUT 0000000F,FFFFFFEA; NOT R1=FFFFFFFF CNZ=010; INC R1=00000000 CNZ=101; final R1=F R2=FFFFFFEA",
    "TwoOperand": "LDM 0000FFFC,0000F322; R2 0001001E,800F0000,001E0000; CMP CNZ 010 then 101 without register write; "
                  "last SHL C=1; OUT 001E0000",
    "Memory": "writes FFF=7F5 FFE=10FE19 650=7F5 651=10FE19 7F5=10FE19 7F5=7F5; R5=7F5; SP=FFF",
    "Branch": "OUT 0000FFFF,00000080; R6=401 R7=FFFF; INC R7/INC R1 never run; SP=FFF",
    "BranchPrediction": "OUT 4 8 10 20 40 80 100 200 400 800 6 C 18 30 60 C0 180 300 301; 19 conditional branches",
}
BP_OUTS = [int(x, 16) for x in "4 8 10 20 40 80 100 200 400 800 6 C 18 30 60 C0 180 300 301".split()]


def parse_trace(text: str) -> dict:
    """The committed events of a tb_cpu_program trace, in order."""
    tr = {"outs": [], "wbs": [], "mems": [], "flags": [], "ins": [], "halted": None, "summary": {}}
    for line in text.splitlines():
        if m := re.search(r" OUT val=([0-9A-F]+)", line):
            tr["outs"].append(int(m[1], 16))
        elif m := re.search(r" WB R(\d)=([0-9A-FX]+)", line):
            tr["wbs"].append((int(m[1]), m[2]))
        elif m := re.search(r" MEM_WR addr=([0-9A-F]+) data=([0-9A-FX]+)", line):
            tr["mems"].append((int(m[1], 16), m[2]))
        elif m := re.search(r" FLAGS pc=([0-9A-F]+) op=\w+ ccr=(\S+)", line):
            tr["flags"].append((int(m[1], 16), m[2]))
        elif m := re.search(r" IN_TAKEN pc=[0-9A-F]+ val=([0-9A-F]+)", line):
            tr["ins"].append(int(m[1], 16))
        elif m := re.search(r" HALTED sp=([0-9A-F]+) ccr=(\d+)", line):
            tr["halted"] = (int(m[1], 16), m[2])
        elif line.startswith("SUMMARY "):
            tr["summary"] = dict(kv.split("=", 1) for kv in line[8:].split() if "=" in kv)
    return tr


def ta_checkpoints(case: str, tr: dict, words: Optional[List[str]]) -> List[str]:
    """Checkpoints taken from the TA comments, checked here on the trace,
    independently of the package's .expect file."""
    err: List[str] = []

    def want(cond: bool, text: str) -> None:
        if not cond:
            err.append(text)

    def last(reg: int) -> Optional[int]:
        vals = [v for r, v in tr["wbs"] if r == reg]
        return int(vals[-1], 16) if vals and "X" not in vals[-1] else None

    def writes(reg: int) -> List[str]:
        return [v for r, v in tr["wbs"] if r == reg]

    want(not any("X" in v for _, v in tr["wbs"]), "a register write holds X")
    want(tr["halted"] is not None, "no HLT")
    if tr["halted"]:
        want(tr["halted"][0] == 0xFFF, f"SP at halt {tr['halted'][0]:03X}, not FFF")
    if case == "OneOperand":
        want(tr["ins"] == [0xE, 0x10], f"IN values {tr['ins']}")
        want(tr["outs"] == [0xF, 0xFFFFFFEA], f"OUT {[f'{o:08X}' for o in tr['outs']]}")
        want(writes(1)[:2] == ["FFFFFFFF", "00000000"], f"first NOT/INC of R1 wrote {writes(1)[:2]}")
        want(tr["flags"][:2] == [(0x200, "010"), (0x202, "101")], f"flags of the first NOT/INC {tr['flags'][:2]}")
    elif case == "TwoOperand":
        want(tr["ins"] == [6, 0x20], f"IN values {tr['ins']}")
        want(writes(3)[:1] == ["0000FFFC"] and writes(4)[:1] == ["0000F322"],
             f"LDM results R3 {writes(3)[:1]} R4 {writes(4)[:1]}")
        want(writes(2) == ["00000020", "0001001E", "800F0000", "001E0000"], f"R2 writes {writes(2)}")
        cmp = [f for f in tr["flags"] if f[0] in (0x20E, 0x20F)]
        want(cmp == [(0x20E, "010"), (0x20F, "101")], f"CMP flags {cmp}")
        i = [k for k, (r, v) in enumerate(tr["wbs"]) if (r, v) == (2, "0001001E")]
        j = [k for k, (r, v) in enumerate(tr["wbs"]) if (r, v) == (6, "00000060")]
        want(bool(i and j) and j[0] == i[0] + 1, "a register write between ADD R2 and SHL R6 (CMP must not write)")
        want(tr["flags"][-1:] == [(0x216, "100")], f"flags after SHL R2,1 {tr['flags'][-1:]} (want C=1)")
        want(tr["outs"] == [0x001E0000], f"OUT {[f'{o:08X}' for o in tr['outs']]}")
    elif case == "Memory":
        want(tr["ins"] == [0x10FE19, 0x21FFFF, 0xE5F320, 0x600], f"IN values {tr['ins']}")
        want(tr["mems"] == [(0xFFF, "000007F5"), (0xFFE, "0010FE19"), (0x650, "000007F5"), (0x651, "0010FE19"),
                            (0x7F5, "0010FE19"), (0x7F5, "000007F5")], f"memory writes {tr['mems']}")
        want(last(5) == 0x7F5, f"R5 = {last(5)}")
        if words is None or len(words) != 4096:
            err.append("final memory not available")
        else:
            for a, v in ((0x650, 0x7F5), (0x651, 0x10FE19), (0x7F5, 0x7F5)):
                want(int(words[a], 16) == v, f"final M[{a:03X}] = {words[a]}")
    elif case == "Branch":
        want(tr["ins"] == [0x30, 0x50, 0x100, 0x300, 0xFFFF, 0xFFFF, 0x400], f"IN values {tr['ins']}")
        want(tr["outs"] == [0xFFFF, 0x80], f"OUT {[f'{o:08X}' for o in tr['outs']]}")
        want(last(6) == 0x401 and last(7) == 0xFFFF, f"R6 = {last(6)}, R7 = {last(7)}")
        want(writes(7) == ["0000FFFF"], f"R7 writes {writes(7)} (INC R7 must never run)")
        want(writes(1) == ["00000030", "00000080"], f"R1 writes {writes(1)} (INC R1 must never run)")
        want(writes(5)[:1] == ["00000000"], f"AND R5,R1,R5 wrote {writes(5)[:1]} (R5 = 0 after reset)")
    elif case == "BranchPrediction":
        want(tr["outs"] == BP_OUTS, f"OUT {[f'{o:X}' for o in tr['outs']]}")
        want(tr["summary"].get("cond") == "19", f"{tr['summary'].get('cond')} conditional branches, not 19")
    return err


def ta_run(pkg: Path, ev: Path, tag: str, case: str, predictor: str, extra: str = "") -> Run:
    return run_do(pkg, ev, tag, None, script=f"{case}.do", after=f"set PRED {predictor}; {extra}@RUN@")


def check_ta_import(pkg: Path, ev: Path, source: Path) -> Tuple[bool, dict]:
    run = run_do(pkg, ev / "ta", "ta_import", None, after=f"do import_ta_cases.do {{{posix(source)}}}")
    same = len(re.findall(r"IMPORT: \w+\.asm copied, identical to the verified original", run.log))
    ok = run.rc == 0 and same == len(TA_CASES)
    return ok, {"exit": run.rc, "identical_to_recorded_hash": same,
                "lines": [l for l in run.log.splitlines() if "IMPORT:" in l and "puts" not in l]}


def check_ta(pkg: Path, ev: Path, config: dict, rows: List[dict], matrix: List[dict]) -> Tuple[bool, dict]:
    """The five TA cases, both prediction modes, through their DO files."""
    detail, ok = {}, True
    stims = {}
    for case in TA_CASES:
        f = pkg / "cases" / f"{case}.stim"
        stims[case] = " ".join(f"{int(v, 16):X}" for v in re.findall(r"^IN_SEQ\s+([0-9A-Fa-f]+)", f.read_text(), re.M)) \
            if f.is_file() else "none"
    for case in TA_CASES:
        traces = {}
        for predictor in PREDICTORS:
            tag = f"ta_{case}_{predictor}"
            run = ta_run(pkg, ev / "ta", tag, case, predictor)
            errors = []
            if run.rc != 0 or "TA-CASE: VERIFIED PASS" not in run.log:
                fail = [l for l in run.log.splitlines() if "FAIL" in l or "** Error" in l or "CHECK FAILED" in l]
                errors.append(f"exit {run.rc}: " + (" | ".join(fail[:3]) or "no TA-CASE: VERIFIED PASS line"))
            text = run.trace.read_text(errors="replace") if run.trace else ""
            if profile_line(config, predictor) not in text:
                errors.append(f"trace lacks '{profile_line(config, predictor)}'")
            tr = parse_trace(text)
            words = run.memory.read_text().splitlines() if run.memory else None
            errors += ta_checkpoints(case, tr, words)
            errors += run_suite.check_bp_events(run_suite.extract_bp_events(run.trace), run.summary,
                                                predictor == "dynamic", None) if run.trace else ["no trace"]
            traces[predictor] = run
            result = "PASS" if not errors else "FAIL"
            ok = ok and not errors
            summ = run.summary
            actual = (f"OUT {' '.join(f'{o:X}' for o in tr['outs']) or '-'}; "
                      f"SP={tr['halted'][0]:03X} CNZ={tr['halted'][1]}" if tr["halted"] else "no halt")
            if case == "Memory" and words and len(words) == 4096:
                actual += f"; M[650]={int(words[0x650],16):X} M[651]={int(words[0x651],16):X} M[7F5]={int(words[0x7F5],16):X}"
            if case == "Branch":
                regs = {r: v for r, v in tr["wbs"]}
                actual += f"; R6={int(regs.get(6,'0'),16):X} R7={int(regs.get(7,'0'),16):X}"
            matrix.append({"archive": pkg.name, "profile": config["profile"], "mode": predictor, "case": case,
                           "inputs": stims[case], "expected": TA_EXPECTED[case], "actual": actual,
                           "cycles": summ.get("halt_cycles", ""), "conditional": summ.get("cond", ""),
                           "misses": summ.get("misses", ""), "result": result,
                           "evidence": posix(run.trace.relative_to(ev.parent)) if run.trace and ev.parent in run.trace.parents
                           else (posix(run.trace) if run.trace else ""), "errors": "; ".join(errors)})
            rows.append({"group": "ta", "program": case, "mode": predictor, "result": result,
                         "seconds": run.seconds, "cycles": summ.get("halt_cycles", ""),
                         "retired": summ.get("retired", ""), "conditional": summ.get("cond", ""),
                         "misses": summ.get("misses", ""), "outs": summ.get("outs", ""), "errors": "; ".join(errors)})
            print(f"  {result}  ta        {case:20s} {predictor:7s} cycles={summ.get('halt_cycles', '?'):>5s} "
                  f"misses={summ.get('misses', '?'):>3s} {run.seconds:5.1f}s" + (f"  {errors[0][:150]}" if errors else ""),
                  flush=True)
        equal = []
        if all(traces[p].trace for p in PREDICTORS):
            equal = run_suite.check_commit_equivalence(
                "static", "dynamic", case, run_suite.extract_committed_events(traces["static"].trace),
                run_suite.extract_committed_events(traces["dynamic"].trace),
                traces["static"].summary, traces["dynamic"].summary)
        detail[case] = {"static_dynamic_equivalent": not equal, "errors": equal}
        ok = ok and not equal
    return ok, detail


def check_ta_edit(pkg: Path, ev: Path) -> Tuple[bool, dict]:
    """The demonstration workflow: edit a case, rerun, restore, rerun."""
    out = ev / "ta_edit"
    src = pkg / "cases" / "OneOperand.asm"
    original = src.read_bytes()
    detail = {}

    def outs(run: Run) -> List[int]:
        return parse_trace(run.trace.read_text(errors="replace"))["outs"] if run.trace else []
    try:
        edited = original.replace(b"LDM R3, 0005", b"LDM R3, 0006")
        if edited == original:
            return False, {"error": "OneOperand.asm has no 'LDM R3, 0005' to edit"}
        src.write_bytes(edited)
        run = ta_run(pkg, out, "E1_source_edit", "OneOperand", "static")
        detail["E1 source edited in place (LDM R3, 0006): EXPLORATORY, OUT F then FFFFFFE9"] = (
            run.rc == 0 and "TA-CASE: EXPLORATORY OneOperand" in run.log and outs(run) == [0xF, 0xFFFFFFE9])
    finally:
        src.write_bytes(original)
    run = ta_run(pkg, out, "E2_input_edit", "OneOperand", "static", "set CASE_IN {F 10}; ")
    detail["E2 inputs F 10: EXPLORATORY, OUT 10 then FFFFFFEA"] = (
        run.rc == 0 and "TA-CASE: EXPLORATORY OneOperand" in run.log and outs(run) == [0x10, 0xFFFFFFEA])
    run = ta_run(pkg, out, "E3_restored", "OneOperand", "static")
    detail["E3 original restored: VERIFIED PASS, OUT F then FFFFFFEA"] = (
        run.rc == 0 and "TA-CASE: VERIFIED PASS OneOperand" in run.log and outs(run) == [0xF, 0xFFFFFFEA])
    run = ta_run(pkg, out, "N5_missing_input", "OneOperand", "static", "set CASE_IN {E}; ")
    detail["N5 one input for two IN instructions: rejected"] = (
        run.rc == 1 and "has no input value left" in run.log)
    run = ta_run(pkg, out, "N6_timeout", "Branch", "static", "set MAX_CYCLES 40; ")
    detail["N6 Branch cut at 40 cycles: rejected"] = (run.rc == 1 and "TA-CASE: FAIL" in run.log)
    return all(detail.values()), detail


GUI_SHOT = r"""param([string]$out)
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
$b = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
$bmp = New-Object System.Drawing.Bitmap $b.Width, $b.Height
$g = [System.Drawing.Graphics]::FromImage($bmp)
$g.CopyFromScreen($b.Location, [System.Drawing.Point]::Empty, $b.Size)
$bmp.Save($out, [System.Drawing.Imaging.ImageFormat]::Png)
"""


def check_gui_ta(pkg: Path, ev: Path) -> Tuple[bool, dict]:
    """Memory.do in the GUI: waves, Memory window, transcript, screenshots."""
    g = ev / "gui_ta"
    g.mkdir(parents=True, exist_ok=True)
    shot = g / "shot.ps1"
    shot.write_text(GUI_SHOT, encoding="ascii")
    layout = g / "wave_layout.do"

    # The steps go into a file: a long -do string with quotes is split by the
    # Windows command line, and vsim then takes the pieces as its own options.
    def snap(name: str) -> str:
        return (f"update\nafter 1500\nupdate\ncatch {{exec powershell -NoProfile -ExecutionPolicy Bypass "
                f"-File {{{posix(shot)}}} {{{posix(g / name)}}}}}\n")
    steps = g / "gui_steps.tcl"
    steps.write_text(
        "set PRED static\nset TA_KEEP 1\n"
        "if {[catch {do Memory.do} e]} {puts \"GUI-RUN-ERROR $e\"}\n"
        f"catch {{write format wave {{{posix(layout)}}}}}\n"
        "catch {add mem /tb_cpu_program/dut/u_ram/ram -addressradix hex -dataradix hex -wordsperline 1}\n"
        "puts \"GUI-MEMWIN [catch {view memory} e] $e\"\n"
        "catch {mem display -startaddress 1616 -endaddress 1617 /tb_cpu_program/dut/u_ram/ram} d\n"
        "puts \"GUI-MEMDISP [string map {\\n { }} $d]\"\n"
        + snap("memory_window.png") + "catch {view wave}\n" + snap("wave_window.png") + "quit -f\n",
        encoding="ascii")
    if layout.exists():
        layout.unlink()
    run = run_do(pkg, g, "gui_Memory_static", None, gui=True, after=f"source {{{posix(steps)}}}", timeout=900)
    text = layout.read_text(errors="replace") if layout.is_file() else ""
    missing = [label for label in COURSE_LABELS if f"-label {{{label}}}" not in text and f"-label {label} " not in text]
    memdisp = re.search(r"^# GUI-MEMDISP (.*)$", run.log, re.M)
    memwin = re.search(r"^# GUI-MEMWIN 0 (\S+)", run.log, re.M)
    verified = re.search(r"^# TA-CASE: VERIFIED PASS Memory", run.log, re.M) is not None
    error = re.search(r"^# GUI-RUN-ERROR", run.log, re.M) is not None
    shots = {n: (g / n).is_file() and (g / n).stat().st_size > 10000 for n in ("memory_window.png", "wave_window.png")}
    words = []
    if memdisp and ":" in memdisp[1]:
        for w in memdisp[1].split(":", 1)[1].split():
            words.append(int(w, 2) if len(w) == 32 and set(w) <= {"0", "1"} else int(w, 16))
    good = (verified and not error and text != "" and not missing and memwin is not None and
            words[:2] == [0x7F5, 0x10FE19] and all(shots.values()))
    return good, {"verified_pass": verified, "layout_saved": text != "", "missing_labels": missing,
                  "memory_window": memwin[1] if memwin else None, "mem_display_650": memdisp[1] if memdisp else None,
                  "M[650..651]": [f"{w:08X}" for w in words[:2]],
                  "screenshots": shots, "signals_in_wave_window":
                      len([l for l in text.splitlines() if l.startswith("add wave") and "-divider" not in l])}


UNSEEN = EXTERNAL / "unseen"


def check_run_external(pkg: Path, ev: Path, gui: bool = False) -> Tuple[bool, dict]:
    """simulation/run_external.do as a TA would use it for a new program: the
    programs in scripts/release/external/unseen (TA syntax, independent of the
    five TA cases) with their IN streams typed as settings, checked against
    isa_ref in both prediction modes; a wrong expectation and a missing input
    rejected; an interrupt given as a cycle; a live edit, rerun and restore;
    in the GUI the waves and the Memory window."""
    out = ev / "run_external"
    out.mkdir(parents=True, exist_ok=True)
    manifest = json.loads((UNSEEN / "unseen.json").read_text(encoding="utf-8"))
    detail: Dict[str, object] = {}

    def model(asm: Path, ins: List[str], tag: str) -> Tuple[Path, list]:
        image = out / f"{tag}_oracle.mem"
        ok, msg = run_program.assemble_to_mem(asm, image, hex_mode=True)
        if not ok:
            raise SystemExit(f"cannot assemble {asm}: {msg}")
        res = isa_ref.simulate_image(isa_ref.read_mem_image(image), in_values=[int(v, 16) for v in ins])
        expect = out / f"{tag}.expect"
        isa_ref.write_expect_file(res, expect)
        return expect, res.outs

    def ext(tag: str, asm: Path, ins: Optional[List[str]], predictor: str = "static",
            expect: Optional[Path] = None, more: str = "") -> Run:
        sets = [f"set ASM {{{posix(asm)}}}", f"set PRED {predictor}"]
        if ins:
            sets.append(f"set IN {{{' '.join(ins)}}}")
        if expect:
            sets.append(f"set EXPECT {{{posix(expect)}}}")
        return run_do(pkg, out, tag, None, after="; ".join(sets) + f"; {more}do run_external.do")

    def outs(run: Run) -> List[int]:
        return parse_trace(run.trace.read_text(errors="replace"))["outs"] if run.trace else []

    programs = {}
    for name, ins in manifest.items():
        if name.startswith("_"):
            continue
        asm = out / f"{name}.asm"
        shutil.copyfile(UNSEEN / f"{name}.asm", asm)
        expect, want = model(asm, ins, name)
        programs[name] = (asm, ins, expect, want)
        for predictor in PREDICTORS:
            run = ext(f"{name}_{predictor}", asm, ins, predictor, expect)
            detail[f"{name} {predictor}: EXTERNAL PASS against isa_ref"] = (
                run.rc == 0 and f"EXTERNAL: PASS {name}.asm ({predictor} prediction)" in run.log
                and outs(run) == want)

    asm, ins, expect, want = programs["U1_alu_flags"]
    bad = out / "U1_wrong.expect"
    text = expect.read_text(encoding="ascii")
    bad.write_text(re.sub(r"^OUT [0-9A-F]{8}$", "OUT 12345678", text, count=1, flags=re.M), encoding="ascii")
    run = ext("N1_wrong_expect", asm, ins, "static", bad)
    detail["N1 a wrong expected OUT: rejected"] = run.rc == 1 and "EXTERNAL: FAIL" in run.log
    run = ext("N2_missing_input", asm, ins[:-1], "static")
    detail["N2 one IN value too few: rejected"] = run.rc == 1 and "no input value left" in run.log

    asm5, _, _, want5 = programs["U5_soft_interrupts"]
    run = ext("H1_hw_cycle", asm5, None, "static", None, "set HW {12}; ")
    got = outs(run)
    rest = list(got)
    if 0 in rest:
        rest.remove(0)
    detail["H1 interrupt at cycle 12: handler OUT 0 added, program outputs kept"] = (
        run.rc == 0 and "EXTERNAL: DONE" in run.log and len(got) == len(want5) + 1 and rest == want5)

    edit = out / "edit" / "Live.asm"
    edit.parent.mkdir(parents=True, exist_ok=True)
    original = (UNSEEN / "U1_alu_flags.asm").read_bytes()
    edit.write_bytes(original)
    run = ext("E1_original", edit, ins, "static", expect)
    detail["E1 original: PASS"] = run.rc == 0 and "EXTERNAL: PASS" in run.log
    edited = original.replace(b"LDM R0, FFFF", b"LDM R0, 0FFF")
    edit.write_bytes(edited)
    expect2, want2 = model(edit, ins, "Live_edited")
    run = ext("E2_edited", edit, ins, "static", expect2)
    detail["E2 edited (LDM R0, 0FFF), assembled and run again: PASS, first OUT changes"] = (
        edited != original and run.rc == 0 and "EXTERNAL: PASS" in run.log and outs(run) == want2
        and want2[0] != want[0])
    run = ext("E3_observe", edit, ins, "static")
    detail["E3 edited, no expectation: DONE with the same OUT values"] = (
        run.rc == 0 and "EXTERNAL: DONE" in run.log and outs(run) == want2)
    edit.write_bytes(original)
    run = ext("E4_restored", edit, ins, "static", expect)
    detail["E4 restored: PASS"] = run.rc == 0 and "EXTERNAL: PASS" in run.log and outs(run) == want

    if gui:
        g = out / "gui"
        g.mkdir(parents=True, exist_ok=True)
        shot = g / "shot.ps1"
        shot.write_text(GUI_SHOT, encoding="ascii")
        layout = g / "wave_layout.do"

        def snap(name: str) -> str:
            return (f"update\nafter 1500\nupdate\ncatch {{exec powershell -NoProfile -ExecutionPolicy Bypass "
                    f"-File {{{posix(shot)}}} {{{posix(g / name)}}}}}\n")
        asm2, ins2, _, _ = programs["U2_memory"]
        steps = g / "gui_steps.tcl"
        steps.write_text(
            f"set ASM {{{posix(asm2)}}}\nset IN {{{' '.join(ins2)}}}\n"
            "if {[catch {do run_external.do} e]} {puts \"GUI-RUN-ERROR $e\"}\n"
            f"catch {{write format wave {{{posix(layout)}}}}}\n"
            "catch {add mem /tb_cpu_program/dut/u_ram/ram -addressradix hex -dataradix hex -wordsperline 1}\n"
            "puts \"GUI-MEMWIN [catch {view memory} e] $e\"\n"
            "catch {mem display -startaddress 255 -endaddress 255 /tb_cpu_program/dut/u_ram/ram} d\n"
            "puts \"GUI-MEMDISP [string map {\\n { }} $d]\"\n"
            + snap("external_memory_window.png") + "catch {view wave}\n" + snap("external_wave_window.png")
            + "quit -f\n", encoding="ascii")
        if layout.exists():
            layout.unlink()
        run = run_do(pkg, g, "gui_external_U2", None, gui=True, after=f"source {{{posix(steps)}}}", timeout=900)
        text = layout.read_text(errors="replace") if layout.is_file() else ""
        missing = [label for label in COURSE_LABELS
                   if f"-label {{{label}}}" not in text and f"-label {label} " not in text]
        memdisp = re.search(r"^# GUI-MEMDISP (.*)$", run.log, re.M)
        words = []
        if memdisp and ":" in memdisp[1]:
            for w in memdisp[1].split(":", 1)[1].split():
                words.append(int(w, 2) if len(w) == 32 and set(w) <= {"0", "1"} else int(w, 16))
        shots = all((g / n).is_file() and (g / n).stat().st_size > 10000
                    for n in ("external_memory_window.png", "external_wave_window.png"))
        detail["G1 GUI: U2 runs, course waves present, Memory window open, M[0FF] = DEADBEFF"] = (
            "EXTERNAL: DONE U2_memory.asm" in run.log and not re.search(r"^# GUI-RUN-ERROR", run.log, re.M)
            and text != "" and not missing and re.search(r"^# GUI-MEMWIN 0 ", run.log, re.M) is not None
            and words[:1] == [0xDEADBEFF] and shots)
    return all(bool(v) for v in detail.values()), detail


# --------------------------------------------------------------------------
# Individual checks
# --------------------------------------------------------------------------

def check_integrity(pkg: Path) -> Tuple[bool, dict]:
    release = json.loads((pkg / "RELEASE.json").read_text(encoding="utf-8"))
    listed = release["files"]
    present = {posix(p.relative_to(pkg)) for p in pkg.rglob("*") if p.is_file()} - {"RELEASE.json"}
    missing = sorted(set(listed) - present)
    extra = sorted(present - set(listed))
    changed = sorted(f for f in set(listed) & present if sha256(pkg / f) != listed[f])
    ok = not (missing or extra or changed)
    return ok, {"files": len(listed), "missing": missing, "unlisted": extra, "changed": changed}


def forbidden_strings() -> List[str]:
    names = {str(ROOT), posix(ROOT), str(Path.home()), posix(Path.home()), socket.gethostname(), getpass.getuser()}
    return sorted(n for n in names if n and len(n) >= 4)


def check_privacy(pkg: Path) -> Tuple[bool, dict]:
    hits = []
    needles = [n.lower().encode() for n in forbidden_strings()]
    for path in pkg.rglob("*"):
        if path.is_file() and path.suffix.lower() != ".sof":
            data = path.read_bytes().lower()
            hits += [f"{posix(path.relative_to(pkg))}" for n in needles if n in data]
        elif path.is_file():
            data = path.read_bytes().lower()
            hits += [f"{posix(path.relative_to(pkg))} (binary)" for n in needles if n in data]
    return not hits, {"strings_checked": len(needles), "hits": sorted(set(hits))}


def check_assemble(pkg: Path, ev: Path) -> Tuple[bool, dict]:
    """Assemble every shipped .asm from scratch with the package assembler."""
    detail, ok = {}, True
    out = ev / "assemble"
    out.mkdir(parents=True, exist_ok=True)
    python = sys.executable
    for asm in sorted((pkg / "programs").glob("*.asm")):
        target = out / f"{asm.stem}.mem"
        proc = subprocess.run([python, "-I", str(pkg / "assembler" / "assembler.py"), str(asm), "-o", str(target)],
                              capture_output=True, text=True, cwd=out)
        shipped = asm.with_suffix(".mem")
        same = proc.returncode == 0 and shipped.is_file() and \
            target.read_bytes().replace(b"\r\n", b"\n") == shipped.read_bytes().replace(b"\r\n", b"\n")
        lines = len(target.read_text().splitlines()) if target.is_file() else 0
        detail[asm.name] = {"exit": proc.returncode, "lines": lines, "equals_shipped_mem": same}
        ok = ok and same and lines == 4096
    return ok and bool(detail), detail


def check_waves(pkg: Path, ev: Path) -> Tuple[bool, dict]:
    detail, ok = {}, True
    for predictor in PREDICTORS:
        run = run_do(pkg, ev / "waves", f"check_waves_{predictor}", pkg / "programs" / "sort8.asm", predictor,
                     script="check_waves.do")
        line = next((l for l in run.log.splitlines() if l.startswith("WAVE-CHECK: ")), "")
        missing = [l for l in run.log.splitlines() if l.startswith("WAVE-CHECK MISSING")]
        good = run.rc == 0 and line.startswith("WAVE-CHECK: PASS") and not missing
        detail[predictor] = {"exit": run.rc, "verdict": line, "missing": missing,
                             "ok_lines": sum(l.startswith("WAVE-CHECK OK") for l in run.log.splitlines())}
        ok = ok and good
    return ok, detail


COURSE_LABELS = ["CLK", "Reset", "Interrupt", "IN.port", "OUT.port", "PC (fetch_pc_r)", "SP", "Flags (C,N,Z)",
                 "R0", "R1", "R2", "R3", "R4", "R5", "R6", "R7"]


def check_gui(pkg: Path, ev: Path) -> Tuple[bool, dict]:
    """Open the GUI, run the demo with every view, save the wave window layout
    and close. The layout must name every course signal."""
    (ev / "gui").mkdir(parents=True, exist_ok=True)
    layout = ev / "gui" / "wave_layout.do"
    if layout.exists():
        layout.unlink()
    # In a file, not on the command line: see check_gui_ta.
    steps = ev / "gui" / "gui_steps.tcl"
    steps.write_text("set VIEW all\nset RUN_KEEP 1\n"
                     f"do run.do {{{posix(pkg / 'programs' / 'sort8.asm')}}} dynamic\n"
                     "if {![info exists RUN_RESULT] || $RUN_RESULT ne \"PASS\"} {puts \"GUI-RUN-ERROR\"}\n"
                     f"catch {{write format wave {{{posix(layout)}}}}}\nquit -f\n", encoding="ascii")
    run = run_do(pkg, ev / "gui", "gui_sort8_dynamic", None, gui=True,
                 after=f"source {{{posix(steps)}}}", timeout=600)
    text = layout.read_text(errors="replace") if layout.is_file() else ""
    missing = [label for label in COURSE_LABELS if f"-label {{{label}}}" not in text and f"-label {label} " not in text]
    # The transcript echoes the command itself, so only an output line counts.
    error = re.search(r"^# GUI-RUN-ERROR", run.log, re.M) is not None
    passed = re.search(r"^# RUN: PASS", run.log, re.M) is not None
    signals = [l for l in text.splitlines() if l.startswith("add wave") and "-divider" not in l]
    good = passed and not error and text != "" and not missing
    return good, {"run_pass": passed, "layout_saved": text != "", "missing_labels": missing,
                  "signals_in_wave_window": len(signals)}


def check_negatives(pkg: Path, ev: Path, config: dict) -> Tuple[bool, dict]:
    """Each must be rejected with exit code 1 and a clear message."""
    neg = ev / "negatives"
    neg.mkdir(parents=True, exist_ok=True)
    detail = {}

    wrong = neg / "sort8_wrong_out.expect"
    lines = (pkg / "programs" / "sort8.expect").read_text().splitlines()
    first = next(i for i, l in enumerate(lines) if l.startswith("OUT "))
    lines[first] = "OUT 12345678"
    wrong.write_text("\n".join(lines) + "\n")
    run = run_do(pkg, neg, "N1_wrong_expect", pkg / "programs" / "sort8.asm", expect=wrong)
    detail["N1 wrong OUT value in the expectation"] = run.rc == 1 and "RUN: FAIL" in run.log

    run = run_do(pkg, neg, "N2_missing_program", pkg / "programs" / "no_such_program.asm")
    detail["N2 missing program file"] = run.rc == 1 and "program not found" in run.log

    run = run_do(pkg, neg, "N2b_wave_check_failing_run", pkg / "programs" / "sort8.asm", expect=wrong,
                 script="check_waves.do")
    detail["N2b wave check on a run that fails its expectation"] = (
        run.rc == 1 and "WAVE-CHECK: FAIL - the program run failed" in run.log and "WAVE-CHECK: PASS" not in run.log)

    copy = neg / "pkg_copy"
    if copy.exists():
        shutil.rmtree(copy)
    shutil.copytree(pkg, copy, ignore=shutil.ignore_patterns("db", "incremental_db", "output_files", "work", "out"))
    wave = copy / "simulation" / "wave.do"
    wave.write_text(wave.read_text().replace("regs_view(7)", "regs_missing(7)"))
    run = run_do(copy, neg, "N3_broken_wave_path", copy / "programs" / "sort8.asm", script="check_waves.do")
    detail["N3 broken signal path in wave.do"] = run.rc == 1 and "WAVE-CHECK MISSING" in run.log

    qsf = copy / "quartus" / "processor_dynamic.qsf"
    qsf.write_text(qsf.read_text().replace("ENABLE_DYNAMIC_PREDICTOR true", "ENABLE_DYNAMIC_PREDICTOR false"))
    run = run_do(copy, neg, "N4_revision_mismatch", copy / "programs" / "sort8.asm", "dynamic")
    detail["N4 dynamic revision without the predictor"] = run.rc == 1 and "is not dynamic prediction" in run.log
    shutil.rmtree(copy, ignore_errors=True)
    return all(detail.values()), detail


def qsf_settings(qsf: Path) -> Tuple[List[str], Dict[str, bool]]:
    text = qsf.read_text()
    files = re.findall(r"^set_global_assignment -name VHDL_FILE (\S+)$", text, re.M)
    params = {k: v == "true" for k, v in re.findall(r"^set_parameter -name (\w+) (true|false)$", text, re.M)}
    return files, params


def historical_fits() -> Dict[Tuple[str, str], dict]:
    rows = {}
    for path in HISTORICAL:
        with path.open(newline="") as fh:
            for row in csv.DictReader(fh):
                rows[(row["profile"], row["mode"])] = row
    return rows


def check_quartus(pkg: Path, ev: Path, config: dict) -> Tuple[bool, dict]:
    qb = load_build()
    qdir = pkg / "quartus"
    shipped = json.loads((pkg / "reports" / "resources.json").read_text())
    history = historical_fits()
    detail, ok = {}, True
    (ev / "quartus").mkdir(parents=True, exist_ok=True)
    for predictor in PREDICTORS:
        revision = REVISIONS[predictor]
        files, params = qsf_settings(qdir / f"{revision}.qsf")
        sof = qdir / "output_files" / f"{revision}.sof"
        shipped_sof = sha256(sof) if sof.is_file() else None
        log = ev / "quartus" / f"{revision}.log"
        started = time.time() - 2
        t0 = time.time()
        with log.open("w") as fh:
            code = subprocess.run([qb.quartus("quartus_sh"), "--flow", "compile", "processor", "-c", revision],
                                  cwd=qdir, stdout=fh, stderr=subprocess.STDOUT, stdin=subprocess.DEVNULL).returncode
        minutes = round((time.time() - t0) / 60, 1)
        if code:
            detail[revision] = {"exit": code}
            ok = False
            continue
        result, failed = qb.read_results(qdir / "output_files", files, started, params, revision=revision, log=log)
        want = {"ENABLE_DYNAMIC_PREDICTOR": predictor == "dynamic",
                "USE_SYNC_RF": config["USE_SYNC_RF"], "USE_DSP_SHIFT": config["USE_DSP_SHIFT"]}
        if params != want:
            failed.append(f"{revision}.qsf sets {params}, the package configuration is {want}")
        old = history.get((config["profile"], predictor))
        pack = shipped.get(revision, {})
        figures = {k: result[k] for k in ("alms", "registers", "dsp_blocks", "ram_blocks", "block_memory_bits", "pins",
                                          "fmax_slow_85c_mhz", "hold_slack_ns", "register_file", "latches",
                                          "version")}
        compare = {}
        for key, col in (("alms", "ALMs"), ("registers", "registers"), ("dsp_blocks", "DSPs"),
                         ("ram_blocks", "M10Ks"), ("block_memory_bits", "memory_bits")):
            compare[key] = {"rebuilt": result[key], "shipped": pack.get(key),
                            "phase2d": int(old[col]) if old else None}
        detail[revision] = {"exit": code, "minutes": minutes, "failed_checks": failed, "figures": figures,
                            "generics_processor": result.get("generics_processor"),
                            "generics_cpu_system": result.get("generics_cpu_system"),
                            "register_file_mapping": result.get("register_file_mapping"),
                            "alu_dsps": result.get("alu_dsps"), "predictor_registers": result.get("predictor_registers"),
                            "warnings": result.get("warnings"), "compare": compare,
                            "sof": {"shipped_sha256": shipped_sof, "rebuilt_sha256": sha256(sof) if sof.is_file() else None,
                                    "rebuilt_bytes": sof.stat().st_size if sof.is_file() else 0}}
        ok = ok and not failed
        print(f"  {'PASS' if not failed else 'FAIL'}  quartus   {revision:18s} ALMs={result['alms']} "
              f"registers={result['registers']} (Phase 2D {compare['alms']['phase2d']}/{compare['registers']['phase2d']}, "
              f"shipped {compare['alms']['shipped']}/{compare['registers']['shipped']}) {minutes} min"
              + (f"  {failed}" if failed else ""), flush=True)
    return ok, detail


def check_independence(pkg: Path, ev: Path) -> Tuple[bool, dict]:
    """No simulator log, Quartus log or Quartus source-file table may name a
    file of this repository: everything compiled and read came from the
    package or from the evidence folder."""
    needles = {str(ROOT).lower(), posix(ROOT).lower()}
    files = [p for p in ev.rglob("*") if p.is_file() and p.suffix in (".log", ".expect", ".stim")]
    files += list((pkg / "quartus" / "output_files").glob("*.map.rpt"))
    hits = sorted({posix(p.relative_to(ev) if ev in p.parents else p.relative_to(pkg))
                   for p in files if any(n in p.read_text(errors="replace").lower() for n in needles)})
    sources = []
    for rpt in (pkg / "quartus" / "output_files").glob("*.map.rpt"):
        sources += re.findall(r"^; \S+\.vhdl? +; yes +; User VHDL File +; (.+?) +;", rpt.read_text(errors="replace"), re.M)
    outside = sorted({s for s in sources if not posix(Path(s)).lower().startswith(posix(pkg).lower())})
    return not hits and not outside, {"files_scanned": len(files), "files_naming_the_repository": hits,
                                      "quartus_sources_read": len(sources), "quartus_sources_outside_package": outside}


def check_pathlen(pkg: Path) -> Tuple[bool, dict]:
    paths = [posix(p.relative_to(pkg)) for p in pkg.rglob("*")]
    longest = max(paths, key=len)
    name = pkg.name
    inner = len(name) + 1 + len(longest)
    return True, {"package_dir": posix(pkg), "package_dir_length": len(str(pkg)),
                  "longest_relative_path": f"{name}/{longest}", "longest_relative_length": inner,
                  "max_parent_folder_length_for_260": 259 - 1 - inner}


def compare_program_history(rows: List[dict], profile: str) -> dict:
    """Cycles and misses of the full suite against the Phase 2D program CSV."""
    path = HISTORICAL_PROGRAMS.get(profile)
    if not path or not path.is_file():
        return {"available": False}
    old = {}
    with path.open(newline="") as fh:
        for row in csv.DictReader(fh):
            old[(row["program"], row["mode"])] = row
    same, differ = 0, []
    for row in rows:
        if row["group"] != "full":
            continue
        ref = old.get((row["program"], row["mode"]))
        if ref is None:
            differ.append(f"{row['program']} {row['mode']}: not in {path.name}")
        elif (ref["cycles"], ref["conditional"], ref["misses"]) == (row["cycles"], row["conditional"], row["misses"]):
            same += 1
        else:
            differ.append(f"{row['program']} {row['mode']}: cycles/cond/misses {row['cycles']}/{row['conditional']}/"
                          f"{row['misses']}, Phase 2D {ref['cycles']}/{ref['conditional']}/{ref['misses']}")
    return {"available": True, "csv": path.name, "identical": same, "different": differ}


# --------------------------------------------------------------------------

def validate(pkg: Path, ev: Path, *, suite: str = "package", external: bool = True, negatives: bool = True,
             waves: bool = True, gui: bool = False, quartus: bool = False, historical: bool = True,
             ta_cases: Optional[Path] = None) -> dict:
    pkg = pkg.resolve()
    ev.mkdir(parents=True, exist_ok=True)
    release = json.loads((pkg / "RELEASE.json").read_text(encoding="utf-8"))
    config = {"profile": release["profile"], **release["generics"]}
    report = {"package": release["package"], "package_dir": posix(pkg), "config": config,
              "source_revision": release["source_revision"], "started": time.strftime("%Y-%m-%d %H:%M:%S"),
              "tools": tool_versions(), "checks": {}}
    checks = report["checks"]

    def record(name, outcome):
        ok, detail = outcome
        checks[name] = {"result": "PASS" if ok else "FAIL", "detail": detail}
        print(f"{'PASS' if ok else 'FAIL'}  {name}", flush=True)

    print(f"== {release['package']} at {pkg}", flush=True)
    record("integrity", check_integrity(pkg))
    record("privacy", check_privacy(pkg))
    record("assemble", check_assemble(pkg, ev))

    rows: List[dict] = []
    results: dict = {}
    run_cases(pkg, ev, package_suite(pkg, ev / "oracle"), config, "programs", results, rows, use_files=False)
    if suite == "full":
        run_cases(pkg, ev, full_suite(ev / "oracle" / "full"), config, "full", results, rows)
    if external:
        run_cases(pkg, ev, external_cases(ev / "oracle" / "external"), config, "external", results, rows)
    for group in sorted({r["group"] for r in rows}):
        mine = [r for r in rows if r["group"] == group]
        checks[group] = {"result": "PASS" if all(r["result"] == "PASS" for r in mine) else "FAIL",
                         "detail": {"runs": len(mine), "passed": sum(r["result"] == "PASS" for r in mine)}}
    eq = results.get("equivalence", [])
    checks["equivalence"] = {"result": "PASS" if eq and all(e["result"] == "PASS" for e in eq) else "FAIL",
                             "detail": {"programs": len(eq), "identical": sum(e["result"] == "PASS" for e in eq),
                                        "errors": [x for e in eq for x in e["errors"]]}}
    record("run_external", check_run_external(pkg, ev, gui))
    matrix: List[dict] = []
    if ta_cases:
        record("ta_import", check_ta_import(pkg, ev, ta_cases))
        record("ta", check_ta(pkg, ev, config, rows, matrix))
        record("ta_edit", check_ta_edit(pkg, ev))
        if gui:
            record("gui_ta", check_gui_ta(pkg, ev))
    report["ta_matrix"] = matrix
    report["runs"] = rows
    if suite == "full" and historical:
        report["phase2d_program_comparison"] = compare_program_history(rows, config["profile"])
    if waves:
        record("waves", check_waves(pkg, ev))
    if gui:
        record("gui", check_gui(pkg, ev))
    if negatives:
        record("negatives", check_negatives(pkg, ev, config))
    if quartus:
        record("quartus", check_quartus(pkg, ev, config))
    if ROOT not in pkg.parents and ROOT not in ev.resolve().parents:
        record("independence", check_independence(pkg, ev))
    record("pathlen", check_pathlen(pkg))
    report["finished"] = time.strftime("%Y-%m-%d %H:%M:%S")
    report["result"] = "PASS" if all(c["result"] == "PASS" for c in checks.values()) else "FAIL"
    (ev / "validation.json").write_text(json.dumps(report, indent=1) + "\n", encoding="utf-8")
    if matrix:
        with (ev / "ta_matrix.csv").open("w", newline="") as fh:
            writer = csv.DictWriter(fh, fieldnames=list(matrix[0].keys()))
            writer.writeheader()
            writer.writerows(matrix)
    with (ev / "runs.csv").open("w", newline="") as fh:
        writer = csv.DictWriter(fh, fieldnames=list(rows[0].keys()))
        writer.writeheader()
        writer.writerows(rows)
    print(f"RESULT {report['result']} ({release['package']})", flush=True)
    return report


def tool_versions() -> dict:
    def first(cmd):
        try:
            out = subprocess.run(cmd, capture_output=True, text=True, timeout=120, stdin=subprocess.DEVNULL)
            return next((l.strip() for l in (out.stdout + out.stderr).splitlines() if l.strip()), "unknown")
        except (OSError, subprocess.TimeoutExpired):
            return "unavailable"
    qb = load_build()
    try:
        qsh = qb.quartus("quartus_sh")
        quartus = next((l.strip() for l in subprocess.run([qsh, "--version"], capture_output=True, text=True,
                        stdin=subprocess.DEVNULL).stdout.splitlines() if l.startswith("Version")), "unknown")
    except SystemExit:
        quartus = "unavailable"
    return {"python": sys.version.split()[0], "vsim": first([find_vsim(), "-version"]), "quartus": quartus,
            "os": f"{os.name} {sys.platform}"}


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("package", type=Path)
    parser.add_argument("--evidence", type=Path, required=True)
    parser.add_argument("--suite", choices=("package", "full"), default="package")
    parser.add_argument("--no-external", action="store_true")
    parser.add_argument("--no-negatives", action="store_true")
    parser.add_argument("--no-waves", action="store_true")
    parser.add_argument("--gui", action="store_true", help="also open the ModelSim GUI once (a window appears)")
    parser.add_argument("--quartus", action="store_true", help="compile both Quartus revisions in place")
    parser.add_argument("--ta-cases", type=Path, default=None,
                        help="folder with the five original TA .asm files: import them and run every case")
    args = parser.parse_args()
    report = validate(args.package, args.evidence, suite=args.suite, external=not args.no_external,
                      negatives=not args.no_negatives, waves=not args.no_waves, gui=args.gui, quartus=args.quartus,
                      ta_cases=args.ta_cases)
    return 0 if report["result"] == "PASS" else 1


if __name__ == "__main__":
    sys.exit(main())
