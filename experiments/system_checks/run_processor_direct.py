#!/usr/bin/env python3
"""Direct verification of the production `processor` entity (SIM_LOAD => false).

Tests a short program (default: verification/programs/phase2c/j2.asm) directly
on `entity work.processor` without any loader port by depositing the assembled
memory image into `/tb_cpu_processor_direct/dut/u_system/u_ram/ram` during
active reset in ModelSim, releasing reset, and comparing the visible external
`out_port` sequence directly against a `cpu_system(SIM_LOAD => true)` loader run.

Exit codes:
  0  PASS (direct `processor` run matches loader run exactly)
  1  FAIL (simulation error or output mismatch)
  2  USAGE / MISSING SOURCE
"""

from __future__ import annotations

import argparse
import pathlib
import re
import shutil
import subprocess
import sys

REPO_ROOT = pathlib.Path(__file__).resolve().parents[2]
sys.path.insert(0, str(REPO_ROOT / "scripts" / "cpu"))
import isa_ref  # noqa: E402
import run_program as rp  # noqa: E402


def run_direct(
    program: pathlib.Path,
    top_src: pathlib.Path,
    alu_src: pathlib.Path,
    vsim_exe: str,
    work_dir: pathlib.Path,
) -> tuple[int, list[str], list[str], str]:
    if work_dir.exists():
        shutil.rmtree(work_dir)
    work_dir.mkdir(parents=True, exist_ok=True)

    mem_path = work_dir / "program.mem"
    if program.suffix.lower() == ".asm":
        ok, msg = rp.assemble_to_mem(program, mem_path)
        if not ok:
            raise RuntimeError(f"Assembler failed:\n{msg}")
    else:
        shutil.copy2(program, mem_path)

    words = isa_ref.read_mem_image(mem_path)
    rtl_sources = rp.build_rtl_sources(alu_src, top_src)
    tb_sources = [
        REPO_ROOT / "verification" / "unit" / "common" / "tb_util_pkg.vhd",
        REPO_ROOT / "verification" / "integration" / "cpu" / "tb_cpu_processor_direct.vhd",
    ]

    ram_path = "/tb_cpu_processor_direct/dut/u_system/u_ram/ram"
    tcl_lines = [
        "onbreak {resume}",
        "vlib work",
    ]
    for src in rtl_sources:
        tcl_lines.append(
            f'if {{[catch {{vcom -quiet -93 -check_synthesis -work work {rp.tcl_quote(str(src))}}}]}} '
            f'{{ puts "DIRECT_ERR: compile {src.name}"; quit -force -code 1 }}'
        )
    for src in tb_sources:
        tcl_lines.append(
            f'if {{[catch {{vcom -quiet -2008 -work work {rp.tcl_quote(str(src))}}}]}} '
            f'{{ puts "DIRECT_ERR: compile {src.name}"; quit -force -code 1 }}'
        )

    tcl_lines += [
        "if {[catch {vsim -quiet -voptargs=+acc -t ps -onfinish stop "
        "-gTEST_NAME=tb_cpu_processor_direct -gMAX_CYCLES=200 -gRESET_CYCLES=4 "
        "-gTRACE_FILE=direct_trace.log work.tb_cpu_processor_direct} err]} "
        '{ puts "DIRECT_ERR: load $err"; quit -force -code 1 }',
        "set BreakOnAssertion 2",
        "run 1 ns",
        f'if {{[find signals {ram_path}] eq ""}} {{',
        f'    puts "DIRECT_ERR: RAM hierarchy inaccessible: {ram_path}"',
        "    quit -force -code 1",
        "}",
        f"mem load -filltype value -filldata 0 -fillradix hexadecimal {ram_path}",
    ]
    nonzero = 0
    for addr, data in enumerate(words):
        if data != 0:
            tcl_lines.append(f"force -deposit {{{ram_path}({addr})}} 16#{data:08X}")
            nonzero += 1
    tcl_lines += [
        f'puts "DIRECT_DEPOSIT: zero-filled 4096 words and deposited {nonzero} non-zero words into {ram_path} during rst=1"',
        "run 200 us",
        "if {[file isfile tb_result.txt]} {",
        "    set f [open tb_result.txt r]; set mk [string trim [read $f]]; close $f",
        '    puts "DIRECT_MARKER: $mk"',
        "    quit -force -code 0",
        "} else {",
        '    puts "DIRECT_FAIL: missing PASS marker"',
        "    quit -force -code 1",
        "}",
    ]
    do_path = work_dir / "run_direct.do"
    do_path.write_text("\n".join(tcl_lines) + "\n", encoding="ascii")

    cp = subprocess.run(
        [vsim_exe, "-c", "-do", "do run_direct.do"],
        cwd=str(work_dir),
        capture_output=True,
        text=True,
        timeout=90,
    )
    out_text = cp.stdout + "\n" + cp.stderr
    marker = work_dir / "tb_result.txt"
    passed = cp.returncode == 0 and marker.is_file() and marker.read_text(encoding="ascii").strip().startswith("PASS")

    trace_path = work_dir / "direct_trace.log"
    out_strobes: list[str] = []
    out_pins: list[str] = []
    if trace_path.is_file():
        for ln in trace_path.read_text(encoding="ascii").splitlines():
            m = re.search(r"OUT_STROBE val=([0-9A-Fa-f]+)", ln)
            if m:
                out_strobes.append(m.group(1).upper())
            m2 = re.search(r"OUT_PIN val=([0-9A-Fa-f]+)", ln)
            if m2:
                out_pins.append(m2.group(1).upper())

    return (0 if passed else 1), out_strobes, out_pins, out_text


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description="Verify production `processor` entity directly via ModelSim RAM deposit.")
    ap.add_argument("--program", default=str(REPO_ROOT / "verification" / "programs" / "phase2c" / "j2.asm"))
    ap.add_argument("--top-source", default=None)
    ap.add_argument("--alu", default="logic")
    ap.add_argument("--vsim", default=None)
    args = ap.parse_args(argv)

    try:
        top_src, is_override = rp.resolve_top_source(args.top_source)
        alu_src = rp.resolve_alu_source(args.alu)
        vsim_exe = rp.find_vsim(args.vsim)
    except FileNotFoundError as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 2

    prog = pathlib.Path(args.program).resolve()
    if not prog.is_file():
        print(f"ERROR: program not found: {prog}", file=sys.stderr)
        return 2

    work_root = REPO_ROOT / "build" / "phase2c" / "processor_direct"
    top_kind = "temporary override" if is_override else "production"
    print(f"DIRECT CHECK: program={prog}")
    print(f"  top={top_src} ({top_kind}) sha256={rp.sha256_of(top_src)}")
    print(f"  alu={alu_src} sha256={rp.sha256_of(alu_src)}")

    rc_direct, direct_strobes, direct_pins, direct_log = run_direct(
        prog, top_src, alu_src, vsim_exe, work_root / "direct"
    )
    if rc_direct != 0:
        print("DIRECT CHECK FAIL: direct processor simulation failed:")
        print(direct_log)
        return 1

    # Run identical program via cpu_system(SIM_LOAD => true) loader for side-by-side comparison
    loader_rc, loader_summary, loader_log = rp.run_single_program(
        prog,
        run_name="loader_ref_j2",
        run_dir=work_root / "loader",
        alu_source=alu_src,
        top_source=top_src,
        max_cycles=200,
        vsim_exe=vsim_exe,
    )
    if loader_rc != 0:
        print(f"DIRECT CHECK FAIL: loader reference run failed (rc={loader_rc}):\n{loader_log}")
        return 1

    loader_outs: list[str] = []
    loader_trace = work_root / "loader" / "cpu_events.log"
    for ln in loader_trace.read_text(encoding="ascii").splitlines():
        m = re.search(r"\bOUT val=([0-9A-Fa-f]+)", ln)
        if m:
            loader_outs.append(m.group(1).upper())

    print(f"  direct processor OUT strobes : {direct_strobes}")
    print(f"  direct processor OUT pin seq : {direct_pins}")
    print(f"  cpu_system loader OUT strobes: {loader_outs}")

    if direct_strobes != loader_outs:
        print("DIRECT CHECK FAIL: direct processor OUT sequence differs from cpu_system loader run!")
        return 1

    expected_pins: list[str] = []
    prev = "00000000"
    for v in loader_outs:
        if v != prev:
            expected_pins.append(v)
            prev = v
    if direct_pins != expected_pins:
        print(f"DIRECT CHECK FAIL: external out_port pin transitions {direct_pins} != expected {expected_pins}")
        return 1

    print(
        "DIRECT CHECK PASS: production `processor` (SIM_LOAD => false, RAM deposit in reset) "
        f"matches `cpu_system(SIM_LOAD => true)` exactly (outs={direct_strobes})."
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
