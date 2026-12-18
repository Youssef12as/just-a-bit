#!/usr/bin/env python3
"""Run a single .asm or .mem program on the integrated CMPS 301 processor.

Supports:
  - Assembling .asm via the repository's assembler/assembler.py into build/.
  - Loading .mem directly via verification/unit/common/mem_image_pkg.vhd.
  - Paths containing spaces.
  - Explicit ALU candidate selection (--alu logic|dsp_mult|dsp_rotate|PATH),
    compiling exactly one execute_alu source and logging its path and SHA-256.
    These are the legacy 2C candidate files; they work only with USE_DSP_SHIFT
    false (profile reference).
  - Phase 2D build selection: --profile reference|optimized|dsp_only sets
    USE_SYNC_RF and USE_DSP_SHIFT, --predictor static|dynamic sets
    ENABLE_DYNAMIC_PREDICTOR. The bench reads every generic back from the
    elaborated units; the run fails unless the trace's PROFILE line matches.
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
import re
import shutil
import stat
import subprocess
import sys
import uuid
from typing import Dict, List, Optional, Tuple

REPO_ROOT = pathlib.Path(__file__).resolve().parents[2]
ASSEMBLER_PY = REPO_ROOT / "assembler" / "assembler.py"
DEDICATED_OUTPUT_ROOT = (REPO_ROOT / "build" / "phase2c").resolve()
SAFE_ID_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9_-]{0,63}$")

ALU_PRESETS: Dict[str, pathlib.Path] = {
    "logic": REPO_ROOT / "rtl" / "execute" / "execute_alu.vhd",
    "dsp_mult": REPO_ROOT / "experiments" / "execute" / "candidates" / "execute_alu_dsp_mult.vhd",
    "dsp_rotate": REPO_ROOT / "experiments" / "execute" / "candidates" / "execute_alu_dsp_rotate.vhd",
}

DEFAULT_TOP = REPO_ROOT / "rtl" / "top" / "processor.vhd"
# docs/phases/02D/optimization.md. dsp_only is the documented contingency.
PROFILES: Dict[str, Dict[str, bool]] = {
    "reference": {"USE_SYNC_RF": False, "USE_DSP_SHIFT": False},
    "optimized": {"USE_SYNC_RF": True, "USE_DSP_SHIFT": True},
    "dsp_only": {"USE_SYNC_RF": False, "USE_DSP_SHIFT": True},
}
PREDICTORS = ("static", "dynamic")


def profile_generics(profile: str, predictor: str) -> Dict[str, bool]:
    if profile not in PROFILES:
        raise ValueError(f"unknown profile {profile!r}: use {', '.join(PROFILES)}")
    if predictor not in PREDICTORS:
        raise ValueError(f"unknown predictor {predictor!r}: use {', '.join(PREDICTORS)}")
    return {**PROFILES[profile], "ENABLE_DYNAMIC_PREDICTOR": predictor == "dynamic"}


def profile_line(generics: Dict[str, bool]) -> str:
    """The PROFILE line tb_cpu_program writes for these generics."""
    b = lambda v: "true" if v else "false"
    return (f"PROFILE dynamic={b(generics['ENABLE_DYNAMIC_PREDICTOR'])} "
            f"sync_rf={b(generics['USE_SYNC_RF'])} dsp_shift={b(generics['USE_DSP_SHIFT'])}")


# The list Quartus compiles; simulation compiles the same files in this order.
RTL_LIST = REPO_ROOT / "quartus" / "static" / "sources.txt"


def _is_link_or_reparse(p: pathlib.Path) -> bool:
    """Return True if p exists as a symlink or Windows junction/reparse point."""
    try:
        st = os.lstat(p)
    except OSError:
        return False
    if stat.S_ISLNK(st.st_mode):
        return True
    attrs = getattr(st, "st_file_attributes", 0)
    reparse_flag = getattr(stat, "FILE_ATTRIBUTE_REPARSE_POINT", 0x0400)
    return bool(attrs & reparse_flag)


def validate_safe_id(value: str, label: str = "identifier") -> str:
    if not value or not SAFE_ID_RE.match(value):
        raise ValueError(
            f"Invalid {label} '{value}': must match {SAFE_ID_RE.pattern} "
            "(no path separators, dots, or traversal segments)"
        )
    return value


def validate_output_dir(
    candidate: pathlib.Path,
    *,
    root: pathlib.Path = DEDICATED_OUTPUT_ROOT,
) -> pathlib.Path:
    """Validate that candidate stays strictly inside the resolved dedicated output root.

    Rejects:
      - paths outside the resolved dedicated output root
      - the dedicated output root itself
      - explicit '..' traversal components
      - symlink or Windows junction/reparse-point escapes at any existing component
      - existing non-directory files at candidate
    Never deletes or modifies any existing file or directory.
    """
    resolved_root = root.resolve()
    if ".." in candidate.parts:
        raise ValueError(f"Output path '{candidate}' must not contain '..' traversal segments")

    raw_abs = candidate if candidate.is_absolute() else (pathlib.Path.cwd() / candidate)

    # Check resolved target stays strictly inside resolved_root
    resolved = raw_abs.resolve(strict=False)
    try:
        rel = resolved.relative_to(resolved_root)
    except ValueError as exc:
        raise ValueError(
            f"Output directory '{candidate}' resolves to '{resolved}', which is outside "
            f"the dedicated output root '{resolved_root}'"
        ) from exc

    if rel == pathlib.Path(".") or not rel.parts:
        raise ValueError(
            f"Output directory '{candidate}' cannot be the dedicated output root '{resolved_root}' itself"
        )

    # Walk raw components under root (if reachable) and resolved components to block link/junction escapes
    if _is_link_or_reparse(resolved_root):
        raise ValueError(f"Dedicated output root '{resolved_root}' must not be a symlink or junction")

    # Check raw path ancestors too so a symlink/junction inside root pointing anywhere is rejected
    try:
        raw_norm = pathlib.Path(os.path.abspath(str(raw_abs)))
        raw_rel = raw_norm.relative_to(resolved_root)
        cur = resolved_root
        for part in raw_rel.parts:
            cur = cur / part
            if _is_link_or_reparse(cur):
                raise ValueError(f"Output path component '{cur}' is a symlink or junction (rejected)")
    except ValueError as exc:
        if "symlink or junction" in str(exc):
            raise
        # raw_norm differed from resolved_root (e.g. a symlink ancestor); reject as link escape
        raise ValueError(
            f"Output directory '{candidate}' traverses a symlink or path alias outside '{resolved_root}'"
        ) from exc

    if resolved.exists() and not resolved.is_dir():
        raise ValueError(f"Output path '{resolved}' exists and is not a directory")

    return resolved


def allocate_fresh_run_dir(
    base_dir: pathlib.Path,
    prefix: str,
    *,
    root: pathlib.Path = DEDICATED_OUTPUT_ROOT,
) -> pathlib.Path:
    """Create and return a brand-new, unique owned child directory under base_dir.

    Never deletes or overwrites any caller-supplied or pre-existing directory.
    """
    safe_prefix = validate_safe_id(prefix, "run prefix")
    validated_base = validate_output_dir(base_dir, root=root)
    validated_base.mkdir(parents=True, exist_ok=True)
    # Re-check after mkdir in case of race/symlink
    if _is_link_or_reparse(validated_base):
        raise ValueError(f"Base output directory '{validated_base}' is a symlink or junction")

    pid = os.getpid()
    for _ in range(16):
        nonce = uuid.uuid4().hex[:8]
        child = validated_base / f"{safe_prefix[:3]}_{nonce}"
        try:
            child.mkdir(parents=False, exist_ok=False)
            (child / ".phase2c_owned_run").write_text(
                f"prefix={safe_prefix}\npid={pid}\n", encoding="ascii"
            )
            return child
        except FileExistsError:
            continue
    raise RuntimeError(f"Could not allocate unique fresh run directory under '{validated_base}'")


def count_directives(path: pathlib.Path) -> int:
    """Count non-empty, non-comment directive lines in an .expect or .stim file."""
    count = 0
    for raw in path.read_text(encoding="utf-8", errors="replace").splitlines():
        s = raw.strip()
        if not s or s.startswith("#") or s.startswith(";"):
            continue
        count += 1
    return count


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


def build_rtl_sources(
    alu_path: pathlib.Path,
    top_path: pathlib.Path,
    backend_path: Optional[pathlib.Path] = None,
) -> List[pathlib.Path]:
    """The compile order of quartus/static/sources.txt (the list Quartus compiles), with
    the ALU, backend and top replaced by the given files and exactly ONE execute_alu."""
    replace = {
        "rtl/execute/execute_alu.vhd": alu_path,
        "rtl/pipeline/backend/cpu_backend.vhd": backend_path,
        "rtl/top/processor.vhd": top_path,
    }
    sources = []
    for rel in RTL_LIST.read_text(encoding="ascii").split():
        given = replace.get(rel)
        sources.append(given if given is not None else REPO_ROOT / rel)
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


def assemble_to_mem(asm_path: pathlib.Path, out_mem: pathlib.Path, hex_mode: bool = False) -> Tuple[bool, str]:
    out_mem.parent.mkdir(parents=True, exist_ok=True)
    proc = subprocess.run(
        [sys.executable, str(ASSEMBLER_PY), str(asm_path), "-o", str(out_mem)] + (["--hex"] if hex_mode else []),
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
    backend_source: Optional[pathlib.Path] = None,
    expect_file: Optional[pathlib.Path] = None,
    stim_file: Optional[pathlib.Path] = None,
    max_cycles: int = 600,
    quiet_after_halt: int = 12,
    require_halt: bool = True,
    stop_on_halt: bool = True,
    require_stim_fired: Optional[bool] = None,
    vsim_exe: str = "vsim",
    wall_timeout: int = 120,
    verbose: bool = False,
    profile: str = "reference",
    predictor: str = "static",
    hex_mode: bool = False,
) -> Tuple[int, Dict[str, str], str]:
    """Validate inputs, allocate a fresh owned child run dir, assemble/compile/simulate, and return (exit_code, summary, log)."""
    # 0. Validate EVERYTHING before creating or modifying any directory!
    try:
        validate_safe_id(run_name, "run_name")
        validate_output_dir(run_dir)
    except ValueError as exc:
        return 2, {"status": "USAGE_ERROR"}, f"Invalid run output configuration: {exc}"

    try:
        generics_2d = profile_generics(profile, predictor)
    except ValueError as exc:
        return 2, {"status": "USAGE_ERROR"}, str(exc)
    if generics_2d["USE_DSP_SHIFT"] and alu_source.resolve() != ALU_PRESETS["logic"].resolve():
        return 2, {"status": "USAGE_ERROR"}, (
            f"profile {profile} uses the production DSP shifter; --alu must be logic, not {alu_source}")
    if max_cycles <= 0:
        return 2, {"status": "USAGE_ERROR"}, f"max_cycles must be > 0, got {max_cycles}"
    if quiet_after_halt < 0:
        return 2, {"status": "USAGE_ERROR"}, f"quiet_after_halt must be >= 0, got {quiet_after_halt}"
    if wall_timeout <= 0:
        return 2, {"status": "USAGE_ERROR"}, f"wall_timeout must be > 0, got {wall_timeout}"

    if not input_path.is_file():
        return 2, {"status": "USAGE_ERROR"}, f"Input program not found: {input_path}"
    ext = input_path.suffix.lower()
    if ext not in (".asm", ".mem"):
        return 2, {"status": "USAGE_ERROR"}, f"Unsupported input extension '{input_path.suffix}' (expected .asm or .mem)"

    if not alu_source.is_file():
        return 2, {"status": "USAGE_ERROR"}, f"ALU source not found: {alu_source}"
    if not top_source.is_file():
        return 2, {"status": "USAGE_ERROR"}, f"Top source not found: {top_source}"

    eff_require_stim = (expect_file is not None) if require_stim_fired is None else require_stim_fired

    if stim_file is not None:
        if not stim_file.is_file():
            return 2, {"status": "USAGE_ERROR"}, f"Stimulus file not found: {stim_file}"
        if eff_require_stim and count_directives(stim_file) == 0:
            return 1, {"status": "FAILED"}, (
                f"CHECK FAILED: stimulus file '{stim_file}' contains zero directives"
            )

    if expect_file is not None:
        if not expect_file.is_file():
            return 2, {"status": "USAGE_ERROR"}, f"Expect file not found: {expect_file}"
        if count_directives(expect_file) == 0:
            return 1, {"status": "FAILED"}, (
                f"CHECK FAILED: expectation file '{expect_file}' contains zero directives "
                "(empty expectation files cannot pass checked mode; omit --expect or pass --observe instead)"
            )

    rtl_sources = build_rtl_sources(alu_source, top_source, backend_path=backend_source)
    tb_sources = [
        REPO_ROOT / "verification" / "unit" / "common" / "tb_util_pkg.vhd",
        REPO_ROOT / "verification" / "unit" / "common" / "mem_image_pkg.vhd",
        REPO_ROOT / "verification" / "integration" / "cpu" / "tb_cpu_program.vhd",
    ]
    for src in rtl_sources + tb_sources:
        if not src.is_file():
            return 2, {"status": "USAGE_ERROR"}, f"Required VHDL source not found: {src}"

    # Allocate a brand-new owned child directory under run_dir (never erases caller-supplied directories!)
    try:
        actual_run_dir = allocate_fresh_run_dir(run_dir, run_name)
    except (ValueError, OSError, RuntimeError) as exc:
        return 2, {"status": "USAGE_ERROR"}, f"Could not prepare run directory: {exc}"

    # 1. Stage or assemble program image into actual_run_dir/program.mem
    staged_mem = actual_run_dir / "program.mem"
    if ext == ".asm":
        ok, asm_msg = assemble_to_mem(input_path, staged_mem, hex_mode)
        if not ok:
            return 1, {"status": "ASM_ERROR", "run_dir": str(actual_run_dir)}, f"Assembler failed on '{input_path}':\n{asm_msg}"
    else:
        shutil.copy2(input_path, staged_mem)

    # 2. Stage optional stim & expect files locally (avoids any Tcl space/path issues in generics)
    staged_stim = ""
    if stim_file is not None:
        shutil.copy2(stim_file, actual_run_dir / "program.stim")
        staged_stim = "program.stim"

    staged_expect = ""
    if expect_file is not None:
        shutil.copy2(expect_file, actual_run_dir / "program.expect")
        staged_expect = "program.expect"

    # Compute conservative simulation time limit: (4096 preload + max_cycles + quiet_after_halt + 100) * 10 ns
    sim_limit_ns = (4096 + max_cycles + quiet_after_halt + 100) * 10

    # 3. Write clean isolated Tcl driver inside actual_run_dir
    tcl_lines = [
        "onbreak {resume}",
        'if {[catch {vlib work} err]} { puts "CPU_RUN_ERR: vlib $err"; quit -force -code 1 }',
    ]
    for src in rtl_sources:
        tcl_lines.append(
            f"if {{[catch {{vcom -quiet -93 -check_synthesis -work work {tcl_quote(str(src))}}}]}} "
            f"{{ puts \"CPU_RUN_ERR: compile {src.name}\"; quit -force -code 1 }}"
        )
    for src in tb_sources:
        tcl_lines.append(
            f"if {{[catch {{vcom -quiet -2008 -work work {tcl_quote(str(src))}}}]}} "
            f"{{ puts \"CPU_RUN_ERR: compile {src.name}\"; quit -force -code 1 }}"
        )

    generics = [
        f"-gTEST_NAME={run_name}",
        "-gIMAGE_FILE=program.mem",
        "-gTRACE_FILE=cpu_events.log",
        f"-gMAX_CYCLES={max_cycles}",
        f"-gQUIET_AFTER_HALT={quiet_after_halt}",
        f"-gREQUIRE_HALT={'true' if require_halt else 'false'}",
        f"-gSTOP_ON_HALT={'true' if stop_on_halt else 'false'}",
        f"-gREQUIRE_STIM_FIRED={'true' if eff_require_stim else 'false'}",
    ]
    generics += [f"-g{name}={'true' if value else 'false'}" for name, value in generics_2d.items()]
    if staged_stim:
        generics.append(f"-gSTIM_FILE={staged_stim}")
    if staged_expect:
        generics.append(f"-gEXPECT_FILE={staged_expect}")
    g_str = " ".join(generics)
    tcl_lines += [
        f"if {{[catch {{vsim -quiet -t ps -voptargs=+acc -onfinish stop {g_str} work.tb_cpu_program}} err]}} "
        f"{{ puts \"CPU_RUN_ERR: load $err\"; quit -force -code 1 }}",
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
    do_file = actual_run_dir / "run.do"
    do_file.write_text("\n".join(tcl_lines) + "\n", encoding="ascii")

    try:
        proc = subprocess.run(
            [vsim_exe, "-c", "-do", "do run.do"],
            cwd=str(actual_run_dir),
            capture_output=True,
            text=True,
            timeout=wall_timeout,
        )
    except subprocess.TimeoutExpired:
        return 3, {"status": "WALL_TIMEOUT", "run_dir": str(actual_run_dir)}, f"Simulator wall-clock timeout ({wall_timeout}s) in {actual_run_dir}"
    except OSError as exc:
        err_msg = f"LAUNCH_ERROR: failed to launch simulator '{vsim_exe}' in '{actual_run_dir}': {exc}"
        return 1, {"status": "LAUNCH_ERROR", "run_dir": str(actual_run_dir)}, err_msg

    full_log = proc.stdout + ("\n" + proc.stderr if proc.stderr else "")
    (actual_run_dir / "sim.log").write_text(full_log, encoding="utf-8", errors="replace")

    if verbose:
        print(full_log)

    summary: Dict[str, str] = {
        "run_dir": str(actual_run_dir),
        "alu": str(alu_source),
        "alu_sha256": sha256_of(alu_source)[:12],
        "top": str(top_source),
        "top_sha256": sha256_of(top_source)[:12],
        "profile": profile,
        "predictor": predictor,
    }

    # Parse SUMMARY line from cpu_events.log if present
    trace_path = actual_run_dir / "cpu_events.log"
    profile_seen = False
    if trace_path.is_file():
        for line in trace_path.read_text(encoding="utf-8", errors="replace").splitlines():
            if line.startswith("PROFILE "):
                profile_seen = line.strip() == profile_line(generics_2d)
            if line.startswith("SUMMARY "):
                for kv in line[len("SUMMARY "):].split():
                    if "=" in kv:
                        k, v = kv.split("=", 1)
                        summary[k] = v

    # Determine clean exit status (NEVER let controller exit override an assertion failure!)
    tb_result_path = actual_run_dir / "tb_result.txt"
    has_pass_marker = tb_result_path.is_file() and tb_result_path.read_text(encoding="ascii").strip() == f"PASS {run_name}"

    if proc.returncode == 0 and has_pass_marker and not profile_seen:
        summary["status"] = "FAILED"
        return 1, summary, full_log + (
            f"\nCHECK FAILED: the trace has no line '{profile_line(generics_2d)}': "
            "the requested profile did not reach the DUT")
    if proc.returncode == 0 and has_pass_marker:
        if summary.get("halted") == "false":
            summary["status"] = "TIMEOUT"
            return (0 if not require_halt else 3), summary, full_log
        summary["status"] = "OBSERVED" if expect_file is None else "PASSED"
        return 0, summary, full_log

    if "TIMEOUT - processor did not halt" in full_log:
        summary["status"] = "TIMEOUT"
        return 3, summary, full_log

    launch_err_markers = (
        "CPU_RUN_ERR:",
        "(vlib-",
        "Error loading design",
        "Unable to open transcript",
        "Fatal: (vsim-",
    )
    if any(marker in full_log for marker in launch_err_markers):
        summary["status"] = "LAUNCH_ERROR"
        return 1, summary, full_log

    summary["status"] = "FAILED"
    return 1, summary, full_log


def main(argv: Optional[List[str]] = None) -> int:
    parser = argparse.ArgumentParser(description="Assemble/load and run a single .asm or .mem program on cpu_system.")
    parser.add_argument("input", help="Path to .asm or .mem program (paths with spaces supported)")
    parser.add_argument("--expect", default=None, help="Optional expectation file (.expect); omit for observation mode")
    parser.add_argument("--stim", default=None, help="Optional timed stimulus file (.stim)")
    parser.add_argument("--observe", action="store_true", help="Explicit observation mode (no expected checks)")
    parser.add_argument("--hex", action="store_true",
                        help="Assemble the .asm in TA hex mode (every number hexadecimal, bare data words)")
    parser.add_argument("--allow-timeout", action="store_true", help="Allow bounded non-halting run in observation mode")
    parser.add_argument("--max-cycles", type=int, default=600, help="Maximum active clock cycles (default: 600)")
    parser.add_argument("--quiet-cycles", type=int, default=12, help="Quiet cycles checked after HLT (default: 12)")
    parser.add_argument("--alu", default="logic", help="ALU source: logic | dsp_mult | dsp_rotate | <path>")
    parser.add_argument("--profile", choices=list(PROFILES), default="reference",
                        help="build: reference (default), optimized, dsp_only (contingency)")
    parser.add_argument("--predictor", choices=list(PREDICTORS), default="static",
                        help="branch prediction: static (default) or dynamic")
    parser.add_argument("--top-source", default=None, help="Override top VHDL file (default: rtl/top/processor.vhd)")
    parser.add_argument("--vsim", default=None, help="Path to ModelSim vsim executable")
    parser.add_argument("--timeout", type=int, default=120, help="Wall-clock timeout in seconds")
    parser.add_argument(
        "--run-dir",
        default=None,
        help="Custom parent directory strictly under build/phase2c/ (a fresh child directory is allocated per run; existing files are never erased)",
    )
    parser.add_argument("--verbose", action="store_true", help="Print full ModelSim output")
    args = parser.parse_args(argv)

    # Validate ALL CLI paths and options BEFORE touching the filesystem
    inp = pathlib.Path(args.input)
    if not inp.is_absolute():
        inp = (pathlib.Path.cwd() / inp).resolve()
    if not inp.is_file():
        print(f"ERROR: input program not found: {inp}", file=sys.stderr)
        return 2
    if inp.suffix.lower() not in (".asm", ".mem"):
        print(f"ERROR: unsupported input extension '{inp.suffix}' (expected .asm or .mem)", file=sys.stderr)
        return 2

    if args.max_cycles <= 0:
        print(f"ERROR: --max-cycles must be > 0, got {args.max_cycles}", file=sys.stderr)
        return 2
    if args.quiet_cycles < 0:
        print(f"ERROR: --quiet-cycles must be >= 0, got {args.quiet_cycles}", file=sys.stderr)
        return 2
    if args.timeout <= 0:
        print(f"ERROR: --timeout must be > 0, got {args.timeout}", file=sys.stderr)
        return 2

    expect_path: Optional[pathlib.Path] = None
    if not args.observe and args.expect:
        expect_path = pathlib.Path(args.expect)
        if not expect_path.is_absolute():
            expect_path = (pathlib.Path.cwd() / expect_path).resolve()
        if not expect_path.is_file():
            print(f"ERROR: expect file not found: {expect_path}", file=sys.stderr)
            return 2

    stim_path: Optional[pathlib.Path] = None
    if args.stim:
        stim_path = pathlib.Path(args.stim)
        if not stim_path.is_absolute():
            stim_path = (pathlib.Path.cwd() / stim_path).resolve()
        if not stim_path.is_file():
            print(f"ERROR: stimulus file not found: {stim_path}", file=sys.stderr)
            return 2

    safe_name = "".join(c if c.isalnum() or c == "_" else "_" for c in inp.stem).strip("_") or "prog"
    if not safe_name[0].isalnum():
        safe_name = "p_" + safe_name
    safe_name = safe_name[:48]
    run_name = f"prog_{safe_name}"

    raw_run_dir = pathlib.Path(args.run_dir) if args.run_dir else (DEDICATED_OUTPUT_ROOT / "single" / safe_name)
    try:
        validated_run_dir = validate_output_dir(raw_run_dir)
    except ValueError as exc:
        print(f"ERROR: invalid --run-dir: {exc}", file=sys.stderr)
        return 2

    try:
        alu_path = resolve_alu_source(args.alu)
        top_path, is_override = resolve_top_source(args.top_source)
        vsim_exe = find_vsim(args.vsim)
    except FileNotFoundError as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 2

    is_observe = args.observe or (expect_path is None)
    require_halt = not (args.observe and args.allow_timeout)
    require_stim_fired = not is_observe

    print(f"PROGRAM: {inp}")
    print(f"TOP    : {top_path} ({'TEMPORARY OVERRIDE' if is_override else 'PRODUCTION'}) sha256={sha256_of(top_path)[:12]}")
    print(f"ALU    : {alu_path} sha256={sha256_of(alu_path)[:12]}")
    print(f"BUILD  : profile={args.profile} predictor={args.predictor}")

    rc, summary, log = run_single_program(
        inp,
        run_name=run_name,
        run_dir=validated_run_dir,
        alu_source=alu_path,
        top_source=top_path,
        expect_file=expect_path,
        stim_file=stim_path,
        max_cycles=args.max_cycles,
        quiet_after_halt=args.quiet_cycles,
        require_halt=require_halt,
        require_stim_fired=require_stim_fired,
        vsim_exe=vsim_exe,
        wall_timeout=args.timeout,
        verbose=args.verbose,
        profile=args.profile,
        hex_mode=args.hex,
        predictor=args.predictor,
    )

    status = summary.get("status", "UNKNOWN")
    print(
        f"RESULT : {status} (exit={rc}) "
        f"cycles={summary.get('cycles', '?')} halted={summary.get('halted', '?')} "
        f"issues={summary.get('issues', '?')} outs={summary.get('outs', '?')} "
        f"mem_wrs={summary.get('mem_wrs', '?')} out_port=0x{summary.get('out_port', '????????')} "
        f"sp=0x{summary.get('sp', '???')} ccr={summary.get('ccr', '???')}"
    )
    print(
        f"STATS  : halt_cycles={summary.get('halt_cycles', '?')} retired={summary.get('retired', '?')} "
        f"cond={summary.get('cond', '?')} correct={summary.get('correct', '?')} "
        f"misses={summary.get('misses', '?')} trace={summary.get('run_dir', '?')}/cpu_events.log"
    )
    if rc != 0:
        for line in log.splitlines():
            if (
                "CHECK FAILED" in line
                or "IMAGE ERROR" in line
                or "CPU_RUN_ERR" in line
                or "LAUNCH_ERROR" in line
                or "Assembler failed" in line
            ):
                print(f"  DIAG: {line}", file=sys.stderr)
    return rc


if __name__ == "__main__":
    sys.exit(main())
