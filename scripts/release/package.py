#!/usr/bin/env python3
"""Build the submission packages CPU-Optimized, CPU-DSP-Only and CPU-Reference.

    python scripts/release/package.py [--rev REV|WORKTREE] [--out DIR]
                                      [--packages CPU-Optimized,CPU-DSP-Only,CPU-Reference]
                                      [--suite full|package]

All packages come from one source (default HEAD) of this repository. With a
revision, every production file (RTL, testbench, wave scripts, assembler,
programs, TA case files) is read with `git show REV:path`, so a package holds
the committed content with LF line endings, whatever the checkout. With
--rev WORKTREE the same files are read from the working tree, CRLF read as
LF (the blob Git would store), and RELEASE.json records the HEAD they sit on,
the SHA-256 of every source file and a fingerprint over all of them;
scripts/release/verify_source.py later checks a commit against that list.
The packages differ only in the two generics of quartus/static/build.py's
profile:

    CPU-Optimized  profile optimized  USE_SYNC_RF=true   USE_DSP_SHIFT=true
    CPU-DSP-Only   profile dsp_only   USE_SYNC_RF=false  USE_DSP_SHIFT=true
    CPU-Reference  profile reference  USE_SYNC_RF=false  USE_DSP_SHIFT=false

Each package has a Quartus project with two revisions: processor (static
not-taken prediction, the default) and processor_dynamic (2-bit predictor).
Its simulation/run.do reads the generics and the VHDL list from those .qsf
files, so the simulation is always the configuration Quartus compiles. The
TA test cases run with simulation/<Case>.do; their sources are not shipped
(cases/ holds the expectations, input streams and source hashes, and
simulation/import_ta_cases.do copies the sources in).

For each package, in DIR (default build/release/submission):
  stage/<name>/       the package tree that is zipped
  compile/<name>/     a copy of the stage in which both revisions are compiled
                      as they ship (quartus_sh --flow compile in quartus/); the
                      .sof files and report tables come back into the stage
  selfcheck/<name>/   a copy of the stage on which scripts/release/validate.py
                      runs every program (results in reports/)
  <name>.zip, SHA256SUMS.txt

Checks before zipping: every Quartus check of build.py passes for both
revisions, the self-check passes, no file holds a path, user or host name of
this machine. Exit code 0 only if every package was written.
"""
from __future__ import annotations

import argparse
import csv
import hashlib
import json
import re
import shutil
import subprocess
import sys
import time
import zipfile
from pathlib import Path
from typing import Dict, List

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
sys.path.insert(0, str(HERE))
import validate  # noqa: E402

TEMPLATE = HERE / "template"
DEFAULT_OUT = ROOT / "build" / "release" / "submission"
MARKER = ".made_by_release_package"

PACKAGES = {
    "CPU-Optimized": {
        "profile": "optimized",
        "title": "Optimized build",
        "summary": "register file in block RAM (two M10K copies) and shifter in DSP blocks",
        "rf": "Two 8 x 32 block-RAM (M10K) copies, one per read port, both written by the single write-back port.",
        "shifter": "SHL/SHR through a multiplier in DSP blocks (shift by multiplying by a power of two).",
        "reset_rf": "the registers are in block RAM, which a reset cannot clear, so eight flip-flops (one valid bit per register) are cleared instead; a register whose bit is 0 reads as 0 until its first write, which sets the bit.",
    },
    "CPU-DSP-Only": {
        "profile": "dsp_only",
        "title": "DSP-only build",
        "summary": "register file in logic (one copy, no RAM duplication) and shifter in DSP blocks",
        "rf": "256 flip-flops in logic, one copy, two combinational read ports. No block RAM is used for registers.",
        "shifter": "SHL/SHR through a multiplier in DSP blocks (shift by multiplying by a power of two).",
        "reset_rf": "the 256 register flip-flops have no reset; eight more flip-flops (one valid bit per register) are cleared by Reset instead, and a register whose bit is 0 reads as 0 until its first write, which sets the bit. This costs fewer ALMs than clearing the 256 flip-flops.",
    },
    "CPU-Reference": {
        "profile": "reference",
        "title": "Reference build",
        "summary": "register file in logic (one copy) and shifter in logic: no DSP block, no block RAM except the main memory",
        "rf": "256 flip-flops in logic, one copy, two combinational read ports. No block RAM is used for registers.",
        "shifter": "A barrel shifter in logic (five stages of multiplexers); no DSP block.",
        "reset_rf": "the 256 register flip-flops have no reset; eight more flip-flops (one valid bit per register) are cleared by Reset instead, and a register whose bit is 0 reads as 0 until its first write, which sets the bit. This costs fewer ALMs than clearing the 256 flip-flops.",
    },
}

# Production files, by path in the revision -> path in the package.
TESTBENCH = {
    "verification/integration/cpu/tb_cpu_program.vhd": "simulation/tb/tb_cpu_program.vhd",
    "verification/unit/common/tb_util_pkg.vhd": "simulation/tb/tb_util_pkg.vhd",
    "verification/unit/common/mem_image_pkg.vhd": "simulation/tb/mem_image_pkg.vhd",
}
# TA test cases: expectations and input streams written for this project.
TA_CASES = ["OneOperand", "TwoOperand", "Memory", "Branch", "BranchPrediction"]
TA_DIR = "verification/ta"
SIM_TEMPLATES = ["simulation/run.do", "simulation/check_waves.do", "simulation/ta_case.do",
                 "simulation/import_ta_cases.do", "simulation/run_external.do"] + [f"simulation/{c}.do" for c in TA_CASES]
ASSEMBLER = {
    "assembler/assembler.py": "assembler/assembler.py",
    "assembler/__init__.py": "assembler/__init__.py",
    "assembler/__main__.py": "assembler/__main__.py",
}
# Wave scripts: the signal lines are kept byte for byte, the developer header
# comment is replaced by WAVE_HEADERS.
WAVES = {
    "scripts/cpu/wave_course.do": "simulation/wave.do",
    "scripts/cpu/wave_debug.do": "simulation/wave_pipeline.do",
    "scripts/cpu/wave_predict.do": "simulation/wave_predict.do",
}
WAVE_HEADERS = {
    "simulation/wave.do": [
        "# wave.do - the course waveform: CLK, Reset, Interrupt, IN.port, OUT.port,",
        "# PC, SP, Flags (C,N,Z) and R0-R7. run.do loads it in the GUI.",
        "# PC is the fetch address. R0-R7 are the values an instruction reads",
        "# (/tb_cpu_program/regs_view, a read-only view of the register file).",
    ],
    "simulation/wave_pipeline.do": [
        "# wave_pipeline.do - pipeline, stack and memory signals: issue, stalls,",
        "# redirects, interrupt sequencing, the RAM port and write-back.",
        "# run.do loads it when VIEW is all.",
    ],
    "simulation/wave_predict.do": [
        "# wave_predict.do - branch prediction: the branch in ID and its target,",
        "# the prediction, the outcome and miss in EX2, the correction and, with",
        "# dynamic prediction, the global 2-bit predictor state. run.do loads it with",
        "# dynamic prediction or when VIEW is all.",
    ],
}
REPORT_TABLES = {
    "flow.rpt": ["Flow Summary"],
    "fit.rpt": ["Fitter Resource Usage Summary", "Fitter Resource Utilization by Entity", "Fitter RAM Summary",
                "Fitter DSP Block Usage Summary"],
    "map.rpt": ["Analysis & Synthesis RAM Summary", "Analysis & Synthesis DSP Block Usage Summary"],
}


def git(*args: str, binary: bool = False):
    proc = subprocess.run(["git", *args], cwd=ROOT, capture_output=True)
    if proc.returncode:
        raise SystemExit(f"git {' '.join(args)} failed: {proc.stderr.decode(errors='replace')}")
    return proc.stdout if binary else proc.stdout.decode()


WORKTREE = "WORKTREE"
# Every source file read for the packages, path -> SHA-256 of the bytes used.
SOURCES: Dict[str, str] = {}


def show(rev: str, path: str) -> bytes:
    """A production file as of REV, or from the working tree (CRLF read as LF)."""
    if rev == WORKTREE:
        data = (ROOT / path).read_bytes().replace(b"\r\n", b"\n")
    else:
        data = git("show", f"{rev}:{path}", binary=True)
    SOURCES[path] = hashlib.sha256(data).hexdigest()
    return data


def fingerprint(files: Dict[str, str]) -> str:
    return hashlib.sha256("".join(f"{p}\0{h}\n" for p, h in sorted(files.items())).encode()).hexdigest()


def write(path: Path, data) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    if isinstance(data, str):
        data = data.encode("utf-8")
    path.write_bytes(data)


def fresh(folder: Path) -> Path:
    """Empty a folder inside build/ that this script made, or make it."""
    resolved = folder.resolve()
    if ROOT / "build" not in resolved.parents:
        raise SystemExit(f"output must be inside {ROOT / 'build'}: {folder}")
    if resolved.exists():
        if any(resolved.iterdir()) and not (resolved / MARKER).is_file():
            raise SystemExit(f"{folder} holds files this script did not make; choose another --out")
        shutil.rmtree(resolved)
    resolved.mkdir(parents=True)
    (resolved / MARKER).write_text("Made by scripts/release/package.py; the next run deletes it.\n")
    return resolved


def copytree(src: Path, dst: Path) -> None:
    if dst.exists():
        shutil.rmtree(dst)
    shutil.copytree(src, dst)


def fill(text: str, values: Dict[str, str]) -> str:
    for key, value in values.items():
        text = text.replace(f"@@{key}@@", str(value))
    left = re.findall(r"@@[A-Z0-9_]+@@", text)
    if left:
        raise SystemExit(f"template placeholders without a value: {sorted(set(left))}")
    return text


def tb(b: bool) -> str:
    return "true" if b else "false"


# --------------------------------------------------------------------------
# Staging
# --------------------------------------------------------------------------

def qsf_text(rtl: List[str], generics: Dict[str, bool]) -> str:
    lines = ["# Quartus settings for the processor. Only the device, the top level, the",
             "# output folder, the VHDL files and the three top-level generics are set;",
             "# everything else is the Quartus default. simulation/run.do reads this file too.",
             'set_global_assignment -name FAMILY "Cyclone V"',
             "set_global_assignment -name DEVICE 5CSEMA5F31C6",
             "set_global_assignment -name TOP_LEVEL_ENTITY processor",
             "set_global_assignment -name PROJECT_OUTPUT_DIRECTORY output_files"]
    lines += [f"set_global_assignment -name VHDL_FILE ../{f}" for f in rtl]
    lines += [f"set_parameter -name {k} {tb(v)}" for k, v in generics.items()]
    return "\n".join(lines) + "\n"


def stage(name: str, spec: dict, rev: str, stage_dir: Path, qbuild) -> dict:
    profile = spec["profile"]
    rtl = show(rev, "quartus/static/sources.txt").decode().split()
    for f in rtl:
        write(stage_dir / f, show(rev, f))
    for src, dst in {**TESTBENCH, **ASSEMBLER}.items():
        write(stage_dir / dst, show(rev, src))
    for src, dst in WAVES.items():
        body = show(rev, src).decode().splitlines()
        while body and (body[0].startswith("#") or not body[0].strip()):
            body.pop(0)
        write(stage_dir / dst, "\n".join(WAVE_HEADERS[dst] + [""] + body) + "\n")
    for src in SIM_TEMPLATES:
        write(stage_dir / src, (TEMPLATE / src).read_bytes().replace(b"\r\n", b"\n"))

    # TA cases: our expectations and streams, the hashes of the TA sources.
    hashes = {}
    for line in show(rev, f"{TA_DIR}/originals.sha256").decode().splitlines():
        if line and not line.startswith("#"):
            digest, fname = line.split()
            hashes[fname] = digest
    for case in TA_CASES:
        write(stage_dir / "cases" / f"{case}.expect", show(rev, f"{TA_DIR}/{case}.expect"))
        if (case != "BranchPrediction"):
            write(stage_dir / "cases" / f"{case}.stim", show(rev, f"{TA_DIR}/{case}.stim"))
        write(stage_dir / "cases" / f"{case}.sha256", f"{hashes[case + '.asm']}  {case}.asm\n")
    write(stage_dir / "cases" / "README.md", (TEMPLATE / "cases" / "README.md").read_bytes().replace(b"\r\n", b"\n"))

    generics = {}
    for predictor, revision in validate.REVISIONS.items():
        generics[revision] = qbuild.generics(profile, predictor)
        write(stage_dir / "quartus" / f"{revision}.qsf", qsf_text(rtl, generics[revision]))
    write(stage_dir / "quartus" / "processor.qpf",
          '# Quartus project. The first revision is the one Quartus opens.\n'
          'PROJECT_REVISION = "processor"\nPROJECT_REVISION = "processor_dynamic"\n')

    manifest = validate.manifest_cases()
    oracle_dir = stage_dir.parent.parent / "oracle" / name
    programs = []
    for prog, source, cid, extra in validate.PACKAGE_PROGRAMS:
        write(stage_dir / "programs" / f"{prog}.asm", show(rev, source))
        case = validate.oracle(prog, ROOT / source, manifest.get(cid) if cid else None, extra, oracle_dir)
        origin = ("the independent ISA reference model" if (cid is None or manifest[cid].get("use_isa_ref"))
                  else "the Phase 2C verification manifest")
        lines = case.expect.read_text().splitlines()
        lines = [l for l in lines if not l.startswith("#")]
        write(stage_dir / "programs" / f"{prog}.expect",
              f"# Expected results of {prog}.asm, from {origin}.\n" + "\n".join(lines) + "\n")
        if case.stim:
            write(stage_dir / "programs" / f"{prog}.stim", case.stim.read_text())
        asm = subprocess.run([sys.executable, "-I", str(stage_dir / "assembler" / "assembler.py"),
                              str(stage_dir / "programs" / f"{prog}.asm"), "-o",
                              str(stage_dir / "programs" / f"{prog}.mem")], capture_output=True, text=True)
        if asm.returncode:
            raise SystemExit(f"package assembler failed on {prog}: {asm.stdout}{asm.stderr}")
        programs.append({"name": prog, "stim": case.stim is not None, "source": source})
    return {"rtl": rtl, "generics": generics, "programs": programs}


# --------------------------------------------------------------------------
# Quartus
# --------------------------------------------------------------------------

def extract_table(report: str, title: str) -> str:
    lines = report.splitlines()
    for i, line in enumerate(lines):
        if re.match(r"^; " + re.escape(title) + r" +;$", line) and i > 0 and lines[i - 1].startswith("+"):
            end = i
            while end < len(lines) and lines[end].strip():
                end += 1
            return "\n".join(lines[i - 1:end])
    return f"({title}: not in this report)"


def compile_package(name: str, stage_dir: Path, compile_dir: Path, info: dict, qbuild) -> dict:
    copytree(stage_dir, compile_dir)
    qdir = compile_dir / "quartus"
    results = {}
    for predictor, revision in validate.REVISIONS.items():
        log = compile_dir.parent / f"{name}_{revision}.log"
        started = time.time() - 2
        t0 = time.time()
        print(f"  quartus {name} {revision} ...", flush=True)
        with log.open("w") as fh:
            code = subprocess.run([qbuild.quartus("quartus_sh"), "--flow", "compile", "processor", "-c", revision],
                                  cwd=qdir, stdout=fh, stderr=subprocess.STDOUT,
                                  stdin=subprocess.DEVNULL).returncode
        if code:
            raise SystemExit(f"Quartus failed for {name} {revision} (exit {code}), see {log}")
        out = qdir / "output_files"
        result, failed = qbuild.read_results(out, info["rtl"], started, info["generics"][revision],
                                             revision=revision, log=log)
        if failed:
            raise SystemExit(f"{name} {revision}: failed checks: {failed}")
        minutes = round((time.time() - t0) / 60, 1)
        print(f"  quartus {name} {revision}: ALMs={result['alms']} registers={result['registers']} "
              f"DSP={result['dsp_blocks']} RAM blocks={result['ram_blocks']} ({minutes} min), all checks PASS", flush=True)
        (stage_dir / "quartus" / "output_files").mkdir(parents=True, exist_ok=True)
        shutil.copy2(out / f"{revision}.sof", stage_dir / "quartus" / "output_files" / f"{revision}.sof")
        rdir = stage_dir / "reports" / "quartus" / revision
        rdir.mkdir(parents=True, exist_ok=True)
        for ext in ("fit.summary", "map.summary", "sta.summary"):
            write(rdir / f"{revision}.{ext}", (out / f"{revision}.{ext}").read_text(errors="replace").replace("\r\n", "\n"))
        tables = []
        for ext, titles in REPORT_TABLES.items():
            text = (out / f"{revision}.{ext}").read_text(errors="replace")
            tables += [f"From {revision}.{ext}:\n\n{extract_table(text, t)}\n" for t in titles]
        write(rdir / "report_tables.txt",
              f"Tables copied from the Quartus reports of revision {revision}\n"
              f"(the full reports are written to quartus/output_files when you compile).\n\n" + "\n".join(tables))
        keep = ("version", "device", "alms", "registers", "pins", "block_memory_bits", "ram_blocks", "dsp_blocks",
                "register_file", "latches", "fmax_slow_85c_mhz", "setup_slack_ns_default_1ghz", "hold_slack_ns",
                "generics_processor", "generics_cpu_system", "alu_dsps", "predictor_registers", "warnings")
        results[revision] = {k: result[k] for k in keep if k in result}
        # Quartus messages name files by absolute path: keep them relative to the package.
        prefixes = sorted({validate.posix(compile_dir) + "/", str(compile_dir) + "\\"}, key=len, reverse=True)
        warnings = []
        for w in result.get("warnings", []):
            for p in prefixes:
                w = re.sub(re.escape(p), "", w, flags=re.I)
            warnings.append(w)
        results[revision]["warnings"] = warnings
        results[revision]["entities"] = result["entities"]
        results[revision]["register_file_mapping"] = [
            {k: v for k, v in e.items() if k != "path"} for e in result.get("register_file_mapping", [])]
        results[revision]["checks"] = "PASS"
        results[revision]["sof_sha256"] = validate.sha256(out / f"{revision}.sof")
    return results


# --------------------------------------------------------------------------
# Reports
# --------------------------------------------------------------------------

def historical(profile: str) -> Dict[str, dict]:
    rows = validate.historical_fits()
    return {validate.REVISIONS[mode]: rows[(profile, mode)] for mode in validate.PREDICTORS if (profile, mode) in rows}


def resource_report(name: str, spec: dict, res: dict) -> str:
    old = historical(spec["profile"])
    s, d = res["processor"], res["processor_dynamic"]
    rows = []
    for label, key, col in (("Logic utilization (ALMs)", "alms", "ALMs"), ("Total registers", "registers", "registers"),
                            ("Total block memory bits", "block_memory_bits", "memory_bits"),
                            ("RAM blocks (M10K)", "ram_blocks", "M10Ks"), ("DSP blocks", "dsp_blocks", "DSPs"),
                            ("Pins", "pins", None)):
        def hist(rev):
            row = old.get(rev)
            return row[col] if (row and col) else "-"
        num = lambda v: f"{int(v):,}" if str(v).isdigit() else v
        rows.append(f"| {label} | **{num(s[key])}** | {num(hist('processor'))} | {num(d[key])} | "
                    f"{num(hist('processor_dynamic'))} |")
    ents = sorted(s["entities"].items(), key=lambda kv: -kv[1]["alms"])
    ent_rows = "\n".join(f"| `{n}` | {u['alms']:.1f} | {u['registers']} |" for n, u in ents[:14])
    gen = s["generics_processor"]
    return f"""# Resource utilization: {name}

Measured by compiling this package's own Quartus project (`quartus/processor.qpf`) with
Quartus Prime {s['version']}, device {s['device']}, default settings (seed 1), no timing constraints.

| Figure | Static build (`processor`) | Phase 2D static | Dynamic build (`processor_dynamic`) | Phase 2D dynamic |
|---|---|---|---|---|
{chr(10).join(rows)}

The static build is the one that competes in the area ranking (ALMs, then registers).
"Phase 2D" columns are the figures recorded for the same configuration in the Phase 2D
release ({spec['profile']} profile, Quartus Prime Lite 20.1.1, seed 1).

## Configuration and physical mapping

| Item | Value |
|---|---|
| `USE_SYNC_RF` | `{gen.get('USE_SYNC_RF', '?').lower()}` |
| `USE_DSP_SHIFT` | `{gen.get('USE_DSP_SHIFT', '?').lower()}` |
| `ENABLE_DYNAMIC_PREDICTOR` | `false` in `processor`, `true` in `processor_dynamic` |
| Register file | {spec['rf']} |
| Program/data RAM | one 4096 x 32 RAM in 16 M10K blocks (131,072 bits) |
| DSP blocks | {s['dsp_blocks']}, all inside `execute_alu` (the shifter) |
| Branch predictor | one global 2-bit state, {d['predictor_registers']} registers in the dynamic build, none in the static build |
| Latches | {s['latches']} |

Every compile was checked by the release script: no error, exactly the listed VHDL files,
a fresh `.sof`, the 4096 x 32 RAM in M10K, no latch, 67 pins, no hold violation, the
generic values reported by synthesis at `processor` and at `cpu_system`, the register
file in 2 M10K blocks exactly when `USE_SYNC_RF` is true (otherwise in logic), DSP blocks
only in the ALU and only when `USE_DSP_SHIFT` is true, and the 16 predictor registers only
in the dynamic build. Result: **all checks PASS** for both revisions.

## Largest blocks (static build, ALMs after packing)

| Entity | ALMs | Registers |
|---|---|---|
{ent_rows}

## Timing

There is no SDC file, so the timing analyzer uses its 1 GHz default and reports
"timing requirements not met"; this is expected. Fmax (slow model, 85 C):
{s['fmax_slow_85c_mhz']} MHz static, {d['fmax_slow_85c_mhz']} MHz dynamic. Hold slack:
{s['hold_slack_ns']} ns static, {d['hold_slack_ns']} ns dynamic (no hold violation).

## Where the reports are

- `reports/quartus/processor/` and `reports/quartus/processor_dynamic/`: the summary
  files and `report_tables.txt` (Flow Summary, resource usage, per-entity utilization,
  RAM and DSP summaries) of the compiles above.
- After you compile in Quartus: `quartus/output_files/processor.fit.rpt`,
  `processor.flow.rpt` and the others, or the Compilation Report window
  (Flow Summary is the page for screenshots).
"""


def verification_report(name: str, spec: dict, report: dict, quartus_results: dict) -> str:
    checks = report["checks"]
    rows = report["runs"]

    def line(check, text):
        c = checks.get(check)
        return f"| {text} | {c['result'] if c else 'UNRUN'} |"

    def count(group):
        mine = [r for r in rows if r["group"] == group]
        return f"{sum(r['result'] == 'PASS' for r in mine)}/{len(mine)}"
    prog_rows = "\n".join(
        f"| `{r['program']}` | {r['mode']} | {r['result']} | {r['cycles']} | {r['conditional']} | {r['misses']} |"
        for r in rows if r["group"] == "programs")
    hist = report.get("phase2d_program_comparison", {})
    hist_line = (f"Same timing as Phase 2D: in {hist.get('identical')} of the {count('full').split('/')[1]} "
                 f"runs of the 28 verification programs, the cycles to HLT, the conditional branches and the "
                 f"mispredictions equal the Phase 2D record (`{hist.get('csv')}`). Differences: "
                 f"{'; '.join(hist.get('different', [])) or 'none'}." if hist.get("available") else "")
    ta_rows = report.get("ta_matrix", [])
    ta_table = ("\n## TA test cases\n\n| Case | Prediction | Inputs (hex) | Result | Cycles to HLT | Mispredictions | Results |\n"
                "|---|---|---|---|---|---|---|\n" +
                "\n".join(f"| {r['case']} | {r['mode']} | {r['inputs'] or '-'} | {r['result']} | {r['cycles']} | "
                          f"{r['misses']} | {r['actual']} |" for r in ta_rows) +
                "\n\nThe TA sources are not part of the package: import them with "
                "`simulation/import_ta_cases.do` (README section 1).\n") if ta_rows else ""
    eq = checks["equivalence"]["detail"]
    tools = report["tools"]
    return f"""# Verification summary: {name}

Configuration: `USE_SYNC_RF={tb(spec['generics']['USE_SYNC_RF'])}`, `USE_DSP_SHIFT={tb(spec['generics']['USE_DSP_SHIFT'])}`;
static prediction (`processor`) and 2-bit dynamic prediction (`processor_dynamic`).

Every simulation below was run with this package's own `simulation/run.do`, assembler,
testbench and VHDL, on a clean copy of the package, before it was zipped. Each run
starts a fresh ModelSim process that compiles a new `work` library.

Tools: {tools['vsim']}; {tools['quartus']}; Python {tools['python']}.
Source revision: `{report['source_revision']}`.

| Check | Result |
|---|---|
| Package programs, static and dynamic, against their `.expect` files ({count('programs')} runs) | {checks['programs']['result']} |
| All 28 verification programs of the project, static and dynamic ({count('full')} runs) | {checks.get('full', {}).get('result', 'UNRUN')} |
| A program that is not in the package, hand-derived and model-derived results ({count('external')} runs) | {checks.get('external', {}).get('result', 'UNRUN')} |
| Static and dynamic prediction give the same committed results ({eq['identical']}/{eq['programs']} programs) | {checks['equivalence']['result']} |
{line('waves', 'Every waveform signal of wave.do (16), wave_pipeline.do and wave_predict.do exists, static and dynamic')}
{line('negatives', 'Wrong expectation, missing program, broken wave path and mismatched revision are rejected')}
{line('assemble', 'Each program assembled from scratch equals its shipped .mem file')}
{line('ta', 'TA test cases: the five original sources imported, each run through its DO file, static and dynamic, against cases/*.expect and independent checkpoints (' + count('ta') + ' runs)')}
{line('ta_edit', 'TA demonstration: source edited and inputs changed give EXPLORATORY runs with the new results; restored gives VERIFIED PASS; missing input and timeout rejected')}
| Quartus: both revisions compiled, generics and mapping checked (see resource_utilization.md) | {'PASS' if all(r['checks'] == 'PASS' for r in quartus_results.values()) else 'FAIL'} |

What a checked run compares, through the testbench: every OUT value in order, every
committed RAM write, every register write in order, the final R0-R7, SP and flags, the
number of pushes, RET and RTI, and the halt; the run also fails if the processor does not
receive the configuration of the Quartus revision. In dynamic runs, every branch
prediction is replayed against a model of the 2-bit counters.

{hist_line}

## Package programs

| Program | Prediction | Result | Cycles to HLT | Conditional branches | Mispredictions |
|---|---|---|---|---|---|
{prog_rows}
{ta_table}
The full list of runs is in `verification_runs.csv`.

## Not verified here

- Quartus Prime 16.1.0.196, the course grading version, was not available: all compiles
  used Quartus Prime Lite 20.1.1. The project files contain nothing version-specific.
- No board was programmed. The `.sof` has no pin assignments and starts with an empty
  program RAM (programs are loaded in simulation only).
"""


def write_runs_csv(path: Path, rows: List[dict]) -> None:
    with path.open("w", newline="", encoding="utf-8") as fh:
        writer = csv.DictWriter(fh, fieldnames=["group", "program", "mode", "result", "cycles", "retired",
                                                 "conditional", "misses", "outs"], extrasaction="ignore")
        writer.writeheader()
        writer.writerows(rows)


def readme(name: str, spec: dict, info: dict, res: dict, longest) -> str:
    """longest: the longest path that compiling and simulating create, as
    '<name>/...'. Windows MAX_PATH is 260 including the final NUL, and the
    parent folder is followed by one separator."""
    s, d = res["processor"], res["processor_dynamic"]
    g = info["generics"]["processor"]
    others = [n for n in PACKAGES if n != name]
    values = {
        "NAME": name, "TITLE": spec["title"], "SUMMARY": spec["summary"], "RF": spec["rf"],
        "SHIFTER": spec["shifter"], "RESET_RF": spec["reset_rf"],
        "USE_SYNC_RF": tb(g["USE_SYNC_RF"]), "USE_DSP_SHIFT": tb(g["USE_DSP_SHIFT"]),
        "ALMS": s["alms"], "REGS": s["registers"], "DSP": s["dsp_blocks"], "M10K": s["ram_blocks"],
        "BITS": f"{s['block_memory_bits']:,}", "DALMS": d["alms"], "DREGS": d["registers"],
        "QVERSION": s["version"],
        "OTHERS": "\n".join(f"- `{n}`: {PACKAGES[n]['summary']}." for n in others),
        "LONGEST": len(longest) if longest else "?",
        "MAXPARENT": (259 - 1 - len(longest)) if longest else "?",
    }
    return fill((TEMPLATE / "README.md").read_text(encoding="utf-8"), values)


# --------------------------------------------------------------------------

def file_list(folder: Path) -> Dict[str, str]:
    return {validate.posix(p.relative_to(folder)): validate.sha256(p)
            for p in sorted(folder.rglob("*")) if p.is_file() and p.name not in ("RELEASE.json", MARKER)}


def make_zip(folder: Path, name: str, target: Path, stamp: tuple) -> None:
    with zipfile.ZipFile(target, "w", zipfile.ZIP_DEFLATED, compresslevel=9) as zf:
        for path in sorted(folder.rglob("*")):
            if not path.is_file() or path.name == MARKER:
                continue
            info = zipfile.ZipInfo(f"{name}/{validate.posix(path.relative_to(folder))}", date_time=stamp)
            info.compress_type = zipfile.ZIP_DEFLATED
            info.external_attr = 0o644 << 16
            zf.writestr(info, path.read_bytes(), compresslevel=9)


def source_record(rev: str, head: str) -> dict:
    """Where the production files came from, with the hash of each one."""
    fp = fingerprint(SOURCES)
    if rev == WORKTREE:
        dirty = git("status", "--porcelain").strip().splitlines()
        return {"kind": "worktree", "head": head, "fingerprint": fp, "files": dict(sorted(SOURCES.items())),
                "label": f"worktree on {head[:12]} (source fingerprint {fp[:16]})",
                "uncommitted_paths": len(dirty)}
    return {"kind": "commit", "commit": rev, "fingerprint": fp, "files": dict(sorted(SOURCES.items())),
            "label": rev}


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--rev", default="HEAD", help="source revision for every production file")
    parser.add_argument("--out", type=Path, default=DEFAULT_OUT)
    parser.add_argument("--packages", default=",".join(PACKAGES))
    parser.add_argument("--suite", choices=("full", "package"), default="full",
                        help="programs for the self-check: full = the 28 verification programs too")
    parser.add_argument("--ta-cases", type=Path, default=None,
                        help="folder with the five original TA sources: the self-check imports them into its "
                             "copy (never into the package) and runs every case")
    args = parser.parse_args()

    head = git("rev-parse", "HEAD").strip()
    rev = WORKTREE if args.rev.upper() == WORKTREE else git("rev-parse", args.rev).strip()
    tools = {validate.posix(p.relative_to(ROOT)): validate.sha256(p)
             for p in sorted(HERE.rglob("*")) if p.is_file() and "__pycache__" not in p.parts}
    tools["quartus/static/build.py"] = validate.sha256(ROOT / "quartus" / "static" / "build.py")
    tools_committed = not git("status", "--porcelain", "--", "scripts/release", "quartus/static/build.py").strip()
    qbuild = validate.load_build()
    out = fresh(args.out)
    stamp = time.localtime(int(git("show", "-s", "--format=%ct", head if rev == WORKTREE else rev).strip()))[:6]
    sums = []
    for name in [n.strip() for n in args.packages.split(",") if n.strip()]:
        spec = dict(PACKAGES[name])
        spec["generics"] = qbuild.PROFILES[spec["profile"]]
        print(f"== {name} ({spec['profile']}) from {rev}", flush=True)
        stage_dir = out / "stage" / name
        stage_dir.mkdir(parents=True)
        info = stage(name, spec, rev, stage_dir, qbuild)
        source = source_record(rev, head)
        res = compile_package(name, stage_dir, out / "compile" / name, info, qbuild)
        write(stage_dir / "reports" / "resources.json", json.dumps(res, indent=1) + "\n")
        write(stage_dir / "reports" / "resource_utilization.md", resource_report(name, spec, res))
        write(stage_dir / "README.md", readme(name, spec, info, res, None))
        write(stage_dir / "assembler" / "README.md", (TEMPLATE / "assembler" / "README.md").read_bytes())
        early = validate.check_privacy(stage_dir)[1]["hits"]
        if early:
            raise SystemExit(f"{name}: machine-specific strings in {early}")

        # Self-check on a clean copy, then the summary goes into the stage.
        release = {"package": name, "profile": spec["profile"],
                   "generics": {k: v for k, v in spec["generics"].items()},
                   "source_revision": source["label"], "source": source, "files": {}}
        write(stage_dir / "RELEASE.json", json.dumps(release, indent=1) + "\n")
        check_dir = out / "selfcheck" / name
        copytree(stage_dir, check_dir)
        release["files"] = file_list(check_dir)
        write(check_dir / "RELEASE.json", json.dumps(release, indent=1) + "\n")
        report = validate.validate(check_dir, out / "selfcheck_evidence" / name, suite=args.suite,
                                   ta_cases=args.ta_cases.resolve() if args.ta_cases else None)
        if report["result"] != "PASS":
            raise SystemExit(f"{name}: self-check FAILED, see {out / 'selfcheck_evidence' / name}")
        write(stage_dir / "reports" / "verification_summary.md", verification_report(name, spec, report, res))
        write_runs_csv(stage_dir / "reports" / "verification_runs.csv", report["runs"])
        # The longest path a compile or a simulation creates, counted from the package folder.
        longest = max((f"{name}/{validate.posix(p.relative_to(d))}" for d in (out / "compile" / name, check_dir)
                       for p in d.rglob("*")), key=len)
        write(stage_dir / "README.md", readme(name, spec, info, res, longest))

        release.update({
            "description": f"{spec['title']}: {spec['summary']}",
            "revisions": {"processor": "static not-taken prediction (default)",
                          "processor_dynamic": "2-bit dynamic branch prediction"},
            "built": time.strftime("%Y-%m-%d"),
            "tools": report["tools"],
            "packaging_tools": tools, "packaging_tools_committed": tools_committed,
            "resources": {rv: {k: res[rv][k] for k in ("alms", "registers", "dsp_blocks", "ram_blocks",
                                                        "block_memory_bits")} for rv in res},
        })
        release["files"] = file_list(stage_dir)
        write(stage_dir / "RELEASE.json", json.dumps(release, indent=1) + "\n")
        hits = validate.check_privacy(stage_dir)[1]["hits"]
        if hits:
            raise SystemExit(f"{name}: machine-specific strings in {hits}")
        target = out / f"{name}.zip"
        make_zip(stage_dir, name, target, stamp)
        digest = validate.sha256(target)
        sums.append(f"{digest}  {target.name}")
        print(f"   {target} {target.stat().st_size} bytes sha256 {digest}", flush=True)
    # LF line endings, so that `sha256sum -c SHA256SUMS.txt` accepts the file.
    (out / "SHA256SUMS.txt").write_bytes(("\n".join(sums) + "\n").encode("ascii"))
    print("RESULT OK")
    return 0


if __name__ == "__main__":
    sys.exit(main())
