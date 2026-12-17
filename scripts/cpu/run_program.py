#!/usr/bin/env python3
"""Run a single .asm or .mem program on the integrated CMPS 301 processor.

Supports:
  - Assembling .asm via the repository's assembler/assembler.py into build/.
  - Loading .mem directly via verification/unit/common/mem_image_pkg.vhd.
  - Paths containing spaces.
  - Explicit ALU candidate selection (--alu logic|dsp_mult|dsp_rotate|PATH),
    compiling exactly one execute_alu source and logging its path and SHA-256.
  - Strict default requirement for rtl/top/processor.vhd (fails cleanly with
    exit code 2 if absent unless --top-source PATH is explicitly provided).
  - Checked mode (--expect FILE), observation mode (--observe), timed stimuli
    (--stim FILE), bounded non-halting demos (--allow-timeout), and optional
    interactive ModelSim GUI waveform launch (--wave).

Exit codes:
  0 = PASSED (or clean OBSERVED in --observe mode)
  1 = FAILED (assembly error, image error, compile error, or check mismatch)
  2 = USAGE / MISSING SOURCE (e.g. rtl/top/processor.vhd absent)
  3 = TIMEOUT (processor did not halt within --max-cycles or wall-clock timeout)
"""

from __future__ import annotations

import argparse
import hashlib
import os
import pathlib
import shutil
import subprocess
import sys
from typing import Dict, List, Optional, Tuple

REPO_ROOT = pathlib.Path(__file__).resolve().parents[2]
ASSEMBLER_PY = REPO_ROOT / "assembler" / "assembler.py"

ALU_PRESETS: Dict[str, pathlib.Path] = {
    "logic": REPO_ROOT / "rtl" / "execute" / "execute_alu.vhd",
    "dsp_mult": REPO_ROOT / "experiments" / "execute" / "candidates" / "execute_alu_dsp_mult.vhd",
    "dsp_rotate": REPO_ROOT / "experiments" / "execute" / "candidates" / "execute_alu_dsp_rotate.vhd",
}

DEFAULT_TOP = REPO_ROOT / "rtl" / "top" / "processor.vhd"


def sha256_of(path: pathlib.Path) -> str:
    h = hashlib.sha256()
    h.update(path.read_bytes())
    return h.hexdigest()


def resolve_alu_source(alu_arg: str) -> pathlib.Path:
    if alu_arg in ALU_PRESETS:
        p = ALU_PRESETS[alu_arg]
    else:
        p = pathlib.Path(alu_arg)
        if not p.is_absolute():
            p = (REPO_ROOT / p).resolve()
    if not p.is_file():
        raise FileNotFoundError(f"ALU source not found: {p}")
    return p


def resolve_top_source(top_arg: Optional[str]) -> Tuple[pathlib.Path, bool]:
    """Return (top_path, is_override). Fails clearly if default rtl/top/processor.vhd is absent."""
    if top_arg:
        p = pathlib.Path(top_arg)
        if not p.is_absolute():
            p = (REPO_ROOT / p).resolve()
        if not p.is_file():
            raise FileNotFoundError(f"Top source override not found: {p}")
        return p, (p.resolve() != DEFAULT_TOP.resolve())
    if not DEFAULT_TOP.is_file():
        raise FileNotFoundError(
            f"Production top '{DEFAULT_TOP.relative_to(REPO_ROOT)}' is not present yet. "
            "Pass --top-source build/processor.vhd after extracting the temporary template "
            "from docs/phases/02C/interface.md (or merge feat/007-static-system)."
        )
    return DEFAULT_TOP, False


def build_rtl_sources(alu_path: pathlib.Path, top_path: pathlib.Path) -> List[pathlib.Path]:
    """Exact compile order from docs/phases/02C/interface.md, with exactly ONE execute_alu."""
    sources = [
        REPO_ROOT / "rtl" / "common" / "cpu_types_pkg.vhd",
        REPO_ROOT / "rtl" / "common" / "isa_pkg.vhd",
        REPO_ROOT / "rtl" / "decode" / "instruction_fields.vhd",
        REPO_ROOT / "rtl" / "decode" / "control_unit.vhd",
        REPO_ROOT / "rtl" / "decode" / "register_file.vhd",
        REPO_ROOT / "rtl" / "decode" / "decode_operands.vhd",
        REPO_ROOT / "rtl" / "hazards" / "dependency_id.vhd",
        REPO_ROOT / "rtl" / "execute" / "operand_select.vhd",
        alu_path,
        REPO_ROOT / "rtl" / "memory" / "effective_address.vhd",
        REPO_ROOT / "rtl" / "memory" / "stack_pointer.vhd",
        REPO_ROOT / "rtl" / "memory" / "unified_ram.vhd",
        REPO_ROOT / "rtl" / "pipeline" / "backend" / "cpu_backend.vhd",
        REPO_ROOT / "rtl" / "fetch" / "frontend" / "cpu_frontend.vhd",
        top_path,
    ]
    # Guard: ensure exactly one ALU file is compiled
    alu_hits = [s for s in sources if "execute_alu" in s.name.lower()]
    if len(alu_hits) != 1:
        raise RuntimeError(f"Expected exactly 1 execute_alu source, got {alu_hits}")
    return sources


def find_vsim(vsim_arg: Optional[str]) -> str:
    if vsim_arg:
        return vsim_arg
    env_vsim = os.environ.get("VSIM")
    if env_vsim:
        return env_vsim
    found = shutil.which("vsim")
    if found:
        return found
    raise FileNotFoundError("ModelSim 'vsim' not found on PATH (pass --vsim or set VSIM)")


def tcl_quote(s: str) -> str:
    return "{" + s.replace("\\", "/") + "}"


def assemble_to_mem(asm_path: pathlib.Path, out_mem: pathlib.Path) -> Tuple[bool, str]:
    out_mem.parent.mkdir(parents=True, exist_ok=True)
    proc = subprocess.run(
        [sys.executable, str(ASSEMBLER_PY), str(asm_path), "-o", str(out_mem)],
        capture_output=True,
        text=True,
    )
    msg = (proc.stdout + proc.stderr).strip()
    return proc.returncode == 0, msg


def run_single_program(
    input_path: pathlib.Path,
    *,
    run_name: str,
    run_dir: pathlib.Path,
    alu_source: pathlib.Path,
    top_source: pathlib.Path,
    expect_file: Optional[pathlib.Path] = None,
    stim_file: Optional[pathlib.Path] = None,
    max_cycles: int = 600,
    quiet_after_halt: int = 12,
    require_halt: bool = True,
    stop_on_halt: bool = True,
    vsim_exe: str = "vsim",
    wall_timeout: int = 120,
    verbose: bool = False,
) -> Tuple[int, Dict[str, str], str]:
    """Assemble (if .asm), compile RTL+bench in isolated run_dir, simulate, and return (exit_code, summary, log)."""
    if run_dir.exists():
        shutil.rmtree(run_dir)
    run_dir.mkdir(parents=True, exist_ok=True)

    # 1. Stage or assemble program image into run_dir/program.mem
    staged_mem = run_dir / "program.mem"
    if input_path.suffix.lower() == ".asm":
        ok, asm_msg = assemble_to_mem(input_path, staged_mem)
        if not ok:
            return 1, {"status": "ASM_ERROR"}, f"Assembler failed on '{input_path}':\n{asm_msg}"
    elif input_path.suffix.lower() == ".mem":
        shutil.copy2(input_path, staged_mem)
    else:
        return 2, {"status": "USAGE_ERROR"}, f"Unsupported input extension '{input_path.suffix}' (expected .asm or .mem)"

    # 2. Stage optional stim & expect files locally (avoids any Tcl space/path issues in generics)
    staged_stim = ""
    if stim_file is not None:
        if not stim_file.is_file():
            return 2, {"status": "USAGE_ERROR"}, f"Stimulus file not found: {stim_file}"
        shutil.copy2(stim_file, run_dir / "program.stim")
        staged_stim = "program.stim"

    staged_expect = ""
    if expect_file is not None:
        if not expect_file.is_file():
            return 2, {"status": "USAGE_ERROR"}, f"Expect file not found: {expect_file}"
        shutil.copy2(expect_file, run_dir / "program.expect")
        staged_expect = "program.expect"

    rtl_sources = build_rtl_sources(alu_source, top_source)
    tb_sources = [
        REPO_ROOT / "verification" / "unit" / "common" / "tb_util_pkg.vhd",
        REPO_ROOT / "verification" / "unit" / "common" / "mem_image_pkg.vhd",
        REPO_ROOT / "verification" / "integration" / "cpu" / "tb_cpu_program.vhd",
    ]

    # Compute conservative simulation time limit: (4096 preload + max_cycles + 50) * 10 ns
    sim_limit_ns = (4096 + max_cycles + 100) * 10

    # 3. Write clean isolated Tcl driver inside run_dir
    tcl_lines = [
        "onbreak {resume}",
        "vlib work",
    ]
    for src in rtl_sources:
        tcl_lines.append(f"if {{[catch {{vcom -quiet -93 -check_synthesis -work work {tcl_quote(str(src))}}}]}} {{ puts \"CPU_RUN_ERR: compile {src.name}\"; quit -force -code 1 }}")
    for src in tb_sources:
        tcl_lines.append(f"if {{[catch {{vcom -quiet -2008 -work work {tcl_quote(str(src))}}}]}} {{ puts \"CPU_RUN_ERR: compile {src.name}\"; quit -force -code 1 }}")

    generics = [
        f"-gTEST_NAME={run_name}",
        "-gIMAGE_FILE=program.mem",
        "-gTRACE_FILE=cpu_events.log",
        f"-gMAX_CYCLES={max_cycles}",
        f"-gQUIET_AFTER_HALT={quiet_after_halt}",
        f"-gREQUIRE_HALT={'true' if require_halt else 'false'}",
        f"-gSTOP_ON_HALT={'true' if stop_on_halt else 'false'}",
    ]
    if staged_stim:
        generics.append(f"-gSTIM_FILE={staged_stim}")
    if staged_expect:
        generics.append(f"-gEXPECT_FILE={staged_expect}")
    g_str = " ".join(generics)
    tcl_lines += [
        f"if {{[catch {{vsim -quiet -t ps -voptargs=+acc -onfinish stop {g_str} work.tb_cpu_program}} err]}} {{ puts \"CPU_RUN_ERR: load $err\"; quit -force -code 1 }}",
        "set BreakOnAssertion 2",
        f"run {sim_limit_ns} ns",
        "set st [runStatus -full]",
        "if {[file isfile tb_result.txt]} {",
        "  set f [open tb_result.txt r]; set mk [string trim [read $f]]; close $f",
        "  puts \"CPU_RUN_MARKER: $mk\"",
        "  quit -force -code 0",
        "} else {",
        "  puts \"CPU_RUN_FAIL: status=$st\"",
        "  quit -force -code 1",
        "}",
    ]
    do_file = run_dir / "run.do"
    do_file.write_text("\n".join(tcl_lines) + "\n", encoding="ascii")

    try:
        proc = subprocess.run(
            [vsim_exe, "-c", "-do", "do run.do"],
            cwd=str(run_dir),
            capture_output=True,
            text=True,
            timeout=wall_timeout,
        )
    except subprocess.TimeoutExpired:
        return 3, {"status": "WALL_TIMEOUT"}, f"Simulator wall-clock timeout ({wall_timeout}s) in {run_dir}"

    full_log = proc.stdout + ("\n" + proc.stderr if proc.stderr else "")
    (run_dir / "sim.log").write_text(full_log, encoding="utf-8", errors="replace")

    if verbose:
        print(full_log)

    summary: Dict[str, str] = {
        "alu": str(alu_source),
        "alu_sha256": sha256_of(alu_source)[:12],
        "top": str(top_source),
        "top_sha256": sha256_of(top_source)[:12],
    }

    # Parse SUMMARY line from cpu_events.log if present
    trace_path = run_dir / "cpu_events.log"
    if trace_path.is_file():
        for line in trace_path.read_text(encoding="utf-8", errors="replace").splitlines():
            if line.startswith("SUMMARY "):
                for kv in line[len("SUMMARY "):].split():
                    if "=" in kv:
                        k, v = kv.split("=", 1)
                        summary[k] = v

    # Determine clean exit status (NEVER let controller exit override an assertion failure!)
    tb_result_path = run_dir / "tb_result.txt"
    has_pass_marker = tb_result_path.is_file() and tb_result_path.read_text(encoding="ascii").strip() == f"PASS {run_name}"

    if proc.returncode == 0 and has_pass_marker:
        if summary.get("halted") == "false":
            summary["status"] = "TIMEOUT"
            return (0 if not require_halt else 3), summary, full_log
        summary["status"] = "OBSERVED" if expect_file is None else "PASSED"
        return 0, summary, full_log

    if "TIMEOUT - processor did not halt" in full_log:
        summary["status"] = "TIMEOUT"
        return 3, summary, full_log

    summary["status"] = "FAILED"
    return 1, summary, full_log


def main(argv: Optional[List[str]] = None) -> int:
    parser = argparse.ArgumentParser(description="Assemble/load and run a single .asm or .mem program on cpu_system.")
    parser.add_argument("input", help="Path to .asm or .mem program (paths with spaces supported)")
    parser.add_argument("--expect", default=None, help="Optional expectation file (.expect); omit for observation mode")
    parser.add_argument("--stim", default=None, help="Optional timed stimulus file (.stim)")
    parser.add_argument("--observe", action="store_true", help="Explicit observation mode (no expected checks)")
    parser.add_argument("--allow-timeout", action="store_true", help="Allow bounded non-halting run in observation mode")
    parser.add_argument("--max-cycles", type=int, default=600, help="Maximum active clock cycles (default: 600)")
    parser.add_argument("--quiet-cycles", type=int, default=12, help="Quiet cycles checked after HLT (default: 12)")
    parser.add_argument("--alu", default="logic", help="ALU source: logic | dsp_mult | dsp_rotate | <path>")
    parser.add_argument("--top-source", default=None, help="Override top VHDL file (default: rtl/top/processor.vhd)")
    parser.add_argument("--vsim", default=None, help="Path to ModelSim vsim executable")
    parser.add_argument("--timeout", type=int, default=120, help="Wall-clock timeout in seconds")
    parser.add_argument("--run-dir", default=None, help="Custom work directory under build/")
    parser.add_argument("--verbose", action="store_true", help="Print full ModelSim output")
    args = parser.parse_args(argv)

    inp = pathlib.Path(args.input)
    if not inp.is_absolute():
        inp = (pathlib.Path.cwd() / inp).resolve()
    if not inp.is_file():
        print(f"ERROR: input program not found: {inp}", file=sys.stderr)
        return 2

    try:
        alu_path = resolve_alu_source(args.alu)
        top_path, is_override = resolve_top_source(args.top_source)
        vsim_exe = find_vsim(args.vsim)
    except FileNotFoundError as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 2

    expect_path = None if args.observe or not args.expect else pathlib.Path(args.expect).resolve()
    stim_path = None if not args.stim else pathlib.Path(args.stim).resolve()
    require_halt = not (args.observe and args.allow_timeout)

    safe_name = "".join(c if c.isalnum() or c == "_" else "_" for c in inp.stem) or "prog"
    run_name = f"prog_{safe_name}"
    run_dir = pathlib.Path(args.run_dir) if args.run_dir else (REPO_ROOT / "build" / "phase2c" / "single" / safe_name)

    print(f"PROGRAM: {inp}")
    print(f"TOP    : {top_path} ({'TEMPORARY OVERRIDE' if is_override else 'PRODUCTION'}) sha256={sha256_of(top_path)[:12]}")
    print(f"ALU    : {alu_path} sha256={sha256_of(alu_path)[:12]}")

    rc, summary, log = run_single_program(
        inp,
        run_name=run_name,
        run_dir=run_dir,
        alu_source=alu_path,
        top_source=top_path,
        expect_file=expect_path,
        stim_file=stim_path,
        max_cycles=args.max_cycles,
        quiet_after_halt=args.quiet_cycles,
        require_halt=require_halt,
        vsim_exe=vsim_exe,
        wall_timeout=args.timeout,
        verbose=args.verbose,
    )

    status = summary.get("status", "UNKNOWN")
    print(
        f"RESULT : {status} (exit={rc}) "
        f"cycles={summary.get('cycles', '?')} halted={summary.get('halted', '?')} "
        f"issues={summary.get('issues', '?')} outs={summary.get('outs', '?')} "
        f"mem_wrs={summary.get('mem_wrs', '?')} out_port=0x{summary.get('out_port', '????????')} "
        f"sp=0x{summary.get('sp', '???')} ccr={summary.get('ccr', '???')}"
    )
    if rc != 0:
        for line in log.splitlines():
            if "CHECK FAILED" in line or "IMAGE ERROR" in line or "CPU_RUN_ERR" in line or "Assembler failed" in line:
                print(f"  DIAG: {line}", file=sys.stderr)
    return rc


if __name__ == "__main__":
    sys.exit(main())
