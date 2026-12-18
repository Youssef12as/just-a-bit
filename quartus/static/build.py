"""Build the processor with Quartus, from synthesis to the .sof.

    python quartus/static/build.py [--profile reference|optimized|dsp_only]
                                   [--predictor static|dynamic]
                                   [--seed N] [--out DIR]

Creates a project for entity processor from sources.txt, runs the full compile
flow (synthesis, fitter, assembler, timing analyzer) and checks the reports.
The project holds only the device, the top level, the sources, the three
top-level generics of the chosen profile and predictor
(docs/phases/02D/optimization.md) and, for a seed other than 1, the seed.
Everything else is the Quartus default. There is no .sdc file, so timing
results are diagnostic only.

The default folder is build/quartus/<profile>_<predictor>. Written to it:
processor.qpf (open it in Quartus for the Flow Summary page), the reports,
processor.sof, flow.log and result.json.

Besides the system checks, the reports must show the build that was asked
for: the generic values at processor and at cpu_system, the register file in
block RAM exactly when USE_SYNC_RF, DSP blocks exactly when USE_DSP_SHIFT, and
the predictor's 16 table registers exactly when ENABLE_DYNAMIC_PREDICTOR.

Quartus is taken from QUARTUS_BIN, then QUARTUS_ROOTDIR, then PATH. Standard
library only. Exit code 0 means that the compile and every check passed.
"""
import argparse
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
MANIFEST = "quartus/static/sources.txt"
SIM_MANIFEST = "verification/integration/system_smoke/tests.tcl"
DEVICE = "5CSEMA5F31C6"
TOP = "processor"
MAIN_RAM_BITS = 4096 * 32
PINS = 3 + 32 + 32   # clk, rst, hwint, in_port, out_port
DEFAULT_OUT = ROOT / "build" / "quartus" / "static"
MARKER = ".made_by_quartus_static_build"

# docs/phases/02D/optimization.md. dsp_only is a documented contingency.
PROFILES = {
    "reference": {"USE_SYNC_RF": False, "USE_DSP_SHIFT": False},
    "optimized": {"USE_SYNC_RF": True, "USE_DSP_SHIFT": True},
    "dsp_only": {"USE_SYNC_RF": False, "USE_DSP_SHIFT": True},
}
PREDICTORS = ("static", "dynamic")


def generics(profile, predictor):
    """The three top-level generics for a profile and predictor, in a fixed order."""
    if profile not in PROFILES or predictor not in PREDICTORS:
        raise SystemExit(f"unknown profile or predictor: {profile} {predictor}")
    return {"ENABLE_DYNAMIC_PREDICTOR": predictor == "dynamic", **PROFILES[profile]}


def default_out(profile, predictor):
    return ROOT / "build" / "quartus" / f"{profile}_{predictor}"


def quartus(tool):
    folders = [os.environ.get("QUARTUS_BIN")]
    if os.environ.get("QUARTUS_ROOTDIR"):
        folders += [Path(os.environ["QUARTUS_ROOTDIR"]) / b for b in ("bin64", "bin")]
    for folder in filter(None, folders):
        found = shutil.which(tool, path=str(folder))
        if found:
            return found
    found = shutil.which(tool)
    if not found:
        raise SystemExit(f"{tool} not found: set QUARTUS_BIN to the Quartus bin64 folder")
    return found


def sources(tree):
    """The ordered RTL list. It must equal the list the smoke test compiles.

    Since Phase 2D the smoke test reads sources.txt itself (runner::rtl_list).
    A tree from before that keeps its own list, which must then be equal.
    """
    files = (tree / MANIFEST).read_text().split()
    text = (tree / SIM_MANIFEST).read_text()
    own = re.search(r"set sys_sources \{(.*?)\}", text, re.S)
    if own:
        simulated = [f for f in own[1].split() if f.startswith("rtl/")]
    elif "runner::rtl_list" in text:
        simulated = files
    else:
        raise SystemExit(f"{SIM_MANIFEST} has no RTL list")
    if files != simulated:
        raise SystemExit(f"{MANIFEST} and {SIM_MANIFEST} list different RTL files")
    missing = [f for f in files if not (tree / f).is_file()]
    if missing:
        raise SystemExit("missing source: " + ", ".join(missing))
    return files


def identity(tree, files):
    """SHA-256 of each source with LF line endings, and one over all of them."""
    each = {f: hashlib.sha256((tree / f).read_bytes().replace(b"\r\n", b"\n")).hexdigest() for f in files}
    return each, hashlib.sha256("".join(f"{h}  {f}\n" for f, h in each.items()).encode()).hexdigest()


def git(*args):
    run = subprocess.run(["git", *args], cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
    return run.stdout.decode().strip() if run.returncode == 0 else "unknown"


def clean(out, owned=False):
    """Empty an output folder. All checks come before the first deletion.

    owned is for the fixed folders of these scripts. They must not be reached
    through a link. Any other folder is emptied only if an earlier build made it.
    """
    resolved = out.resolve()
    if ROOT / "build" not in resolved.parents:
        raise SystemExit(f"output folder must be inside {ROOT / 'build'}: {out}")
    if owned and resolved != out:
        raise SystemExit(f"output folder is reached through a link: {out}")
    if resolved.exists():
        if not resolved.is_dir():
            raise SystemExit(f"output folder is a file: {out}")
        if not owned and not (resolved / MARKER).is_file() and any(resolved.iterdir()):
            raise SystemExit(f"{out} holds files that this script did not create. Choose a new folder")
        shutil.rmtree(resolved)
    resolved.mkdir(parents=True)
    (resolved / MARKER).write_text("The next build into this folder deletes its content.\n")
    return resolved


def create_project(tree, files, out, seed=1, extra=(), params=None):
    settings = ['FAMILY "Cyclone V"', f"DEVICE {DEVICE}", f"TOP_LEVEL_ENTITY {TOP}"]
    if seed != 1:
        settings.append(f"SEED {seed}")
    # Relative paths, because the repository path may contain spaces.
    settings += ["VHDL_FILE " + os.path.relpath(tree / f, out).replace("\\", "/") for f in files]
    (out / f"{TOP}.qpf").write_text(f'PROJECT_REVISION = "{TOP}"\n')
    (out / f"{TOP}.qsf").write_text(
        "".join(f"set_global_assignment -name {s}\n" for s in settings + list(extra))
        + "".join(f"set_parameter -name {k} {'true' if v else 'false'}\n" for k, v in (params or {}).items()))


def parameter_settings(synthesis, instance):
    """Generic values (upper case) that synthesis reports for an instance."""
    title = re.escape(f"Parameter Settings for User Entity Instance: {instance}")
    found = re.search(r"^; " + title + r" +;\n(.*?)\n\n", synthesis, re.S | re.M)
    rows = [line for line in (found[1].splitlines() if found else []) if line.startswith(";")]
    cells = [[c.strip() for c in row.strip("; ").split(";")] for row in rows]
    return {c[0].upper(): c[1].upper() for c in cells[1:] if len(c) >= 2}


def table(report, title):
    """Rows of a report table as lists of cells."""
    found = re.search(r"^; " + re.escape(title) + r" +;\n(.*?)\n\n", report, re.S | re.M)
    rows = [line for line in (found[1].splitlines() if found else []) if line.startswith(";")]
    return [[cell.strip() for cell in row.strip("; ").split(";")] for row in rows]


def read_results(out, files, started, params=None, revision=TOP, log=None):
    """Figures from the reports, and the list of failed checks.

    out holds the reports of the revision (default: the project of this
    script); log is the compile output (default: out/flow.log)."""
    summary = (out / f"{revision}.fit.summary").read_text()
    fit = (out / f"{revision}.fit.rpt").read_text(errors="replace")
    synthesis = (out / f"{revision}.map.rpt").read_text(errors="replace")
    timing = (out / f"{revision}.sta.rpt").read_text(errors="replace")
    log = Path(log or out / "flow.log").read_text(errors="replace")
    sof = out / f"{revision}.sof"

    def figure(label):
        return int(re.search(re.escape(label) + r" : ([\d,]+)", summary)[1].replace(",", ""))

    ram = {row[0]: row for row in table(synthesis, "Analysis & Synthesis RAM Summary")[1:]}
    main = [row for name, row in ram.items() if "unified_ram:u_ram" in name]
    rf = [row for name, row in ram.items() if "register_file:u_rf" in name]
    entities = {}
    by_entity = {}   # entity name -> list of instance figures
    head, *rows = table(fit, "Fitter Resource Utilization by Entity")
    for row in rows:
        cell = dict(zip(head, row))
        use = {"alms": float(row[1].split()[0]),
               "registers": int(row[head.index("Dedicated Logic Registers")].split()[0])}
        entities[row[0].strip("|")] = use
        by_entity.setdefault(cell.get("Entity Name", ""), []).append({
            **use, "m10ks": int(cell.get("M10Ks", "0").split()[0]),
            "dsps": int(cell.get("DSP Blocks", "0").split()[0]),
            "memory_bits": int(cell.get("Block Memory Bits", "0").split()[0]),
            "path": cell.get("Full Hierarchy Name", "")})
    compiled = re.findall(r"^; (\S+\.vhdl?) +; yes +; User VHDL File", synthesis, re.M)
    fmax = re.search(r"85C Model Fmax Summary +;\n.*\n.*\n.*\n; ([\d.]+)", timing)
    slack = re.search(r"^; Worst-case Slack\s*; (\S+)\s*; (\S+)", timing, re.M)
    warnings = sorted(set(re.findall(r"^\s*((?:Critical )?Warning \(\d+\): .*)", log, re.M)))

    result = {
        "version": re.search(r"Quartus Prime Version : (.*)", summary)[1],
        "device": re.search(r"Device : (.*)", summary)[1],
        "alms": figure("Logic utilization (in ALMs)"),
        "registers": figure("Total registers"),
        "pins": figure("Total pins"),
        "block_memory_bits": figure("Total block memory bits"),
        "ram_blocks": figure("Total RAM Blocks"),
        "dsp_blocks": figure("Total DSP Blocks"),
        "register_file": f"{rf[0][1]}, {sum(int(r[7]) for r in rf)} bits" if rf else "logic",
        "latches": len(re.findall(r"inferr(?:ing|ed) latch", synthesis, re.I)),
        "fmax_slow_85c_mhz": float(fmax[1]) if fmax else None,
        "setup_slack_ns_default_1ghz": slack[1] if slack else None,
        "hold_slack_ns": float(slack[2]) if slack else None,
        "entities": entities,
        "warnings": warnings,
    }
    checks = {
        "Quartus finished without errors": "Error (" not in log,
        "the compiled files are exactly the manifest":
            [Path(f).name for f in compiled] == [Path(f).name for f in files],
        "fresh programming file": sof.is_file() and sof.stat().st_mtime >= started,
        "the 4096 x 32 RAM is in M10K blocks":
            len(main) == 1 and main[0][1] == "M10K block" and int(main[0][7]) == MAIN_RAM_BITS,
        "no latch": result["latches"] == 0,
        "only the processor pins": result["pins"] == PINS,
        "no hold violation": result["hold_slack_ns"] is not None and result["hold_slack_ns"] >= 0,
    }
    if params is not None:
        top = parameter_settings(synthesis, "Top-level Entity: |processor")
        system = parameter_settings(synthesis, "cpu_system:u_system")
        want = {k: "TRUE" if v else "FALSE" for k, v in params.items()}
        rf_use = by_entity.get("register_file", [])
        alu_use = by_entity.get("execute_alu", [])
        bp = by_entity.get("branch_predictor", [])
        result["generics_processor"] = top
        result["generics_cpu_system"] = system
        # The synchronous RF is two simple-dual-port copies of the 8 x 32 array
        # (one per read port, both written by the WB port): 2 M10Ks, 512 bits.
        result["register_file_mapping"] = rf_use
        result["alu_dsps"] = sum(e["dsps"] for e in alu_use)
        result["predictor_registers"] = sum(e["registers"] for e in bp)
        rf_m10k = sum(e["m10ks"] for e in rf_use)
        rf_bits = sum(e["memory_bits"] for e in rf_use)
        checks.update({
            "processor has the asked generics": all(top.get(k) == v for k, v in want.items()),
            "cpu_system received the same generics": all(system.get(k) == v for k, v in want.items()),
            "register file in 2 M10Ks (512 bits) exactly when USE_SYNC_RF, else in logic":
                len(rf_use) == 1 and ((rf_m10k == 2 and rf_bits == 512 and len(rf) == 2)
                                      if params["USE_SYNC_RF"] else (rf_m10k == 0 and rf_bits == 0 and not rf)),
            "DSP blocks exactly when USE_DSP_SHIFT, all in the ALU":
                (result["dsp_blocks"] > 0) == params["USE_DSP_SHIFT"]
                and result["alu_dsps"] == result["dsp_blocks"],
            "predictor table (16 registers) exactly when dynamic":
                (len(bp) == 1 and bp[0]["registers"] == 16) if params["ENABLE_DYNAMIC_PREDICTOR"] else not bp,
        })
    return result, [name for name, ok in checks.items() if not ok]


def build(tree=ROOT, out=DEFAULT_OUT, seed=1, extra=(), owned=False, profile=None, predictor="static"):
    """Compile the sources in tree. Returns (result, failed checks).

    With profile None (trees from before Phase 2D, experiments) no generic is
    set or checked; otherwise the profile's generics are set and checked."""
    files = sources(tree)
    params = generics(profile, predictor) if profile is not None else None
    out = clean(out, owned)
    create_project(tree, files, out, seed, extra, params)
    started = time.time() - 2   # file systems may round the time stamp down
    command = [quartus("quartus_sh"), "--flow", "compile", TOP]
    with open(out / "flow.log", "w") as log:
        code = subprocess.run(command, cwd=out, stdout=log, stderr=subprocess.STDOUT).returncode
    if code:
        return {"seed": seed, "alms": None}, [f"Quartus exit code {code}, see {out / 'flow.log'}"]
    each, combined = identity(tree, files)
    result, failed = read_results(out, files, started, params)
    settings = " ".join(f"{k}={'true' if v else 'false'}" for k, v in (params or {}).items())
    result = {"profile": profile, "predictor": predictor if profile is not None else None,
              "settings": settings or "none (legacy tree)",
              "seed": seed, "revision": git("rev-parse", "HEAD"),
              "uncommitted": git("status", "--porcelain", "--", "rtl", "quartus").splitlines(),
              "sources_sha256": combined, **result, "failed_checks": failed, "sources": each}
    (out / "result.json").write_text(json.dumps(result, indent=1) + "\n")
    return result, failed


def main():
    parser = argparse.ArgumentParser(description="Compile the processor with Quartus.")
    parser.add_argument("--profile", choices=sorted(PROFILES), default="reference")
    parser.add_argument("--predictor", choices=PREDICTORS, default="static")
    parser.add_argument("--seed", type=int, default=1)
    parser.add_argument("--out", type=Path, default=None,
                        help="new folder inside build/, or one made by an earlier build, which is replaced "
                             "(default build/quartus/<profile>_<predictor>)")
    args = parser.parse_args()
    fixed = default_out(args.profile, args.predictor)
    if args.out is None:
        args.out = fixed
    result, failed = build(out=args.out, seed=args.seed, owned=args.out == fixed,
                           profile=args.profile, predictor=args.predictor)
    for key, value in result.items():
        if key == "entities":
            for name, use in value.items():
                print(f"    {use['alms']:7.1f} ALMs {use['registers']:5d} registers  {name}")
        elif key == "warnings":
            print("warnings:", *value, sep="\n    ")
        elif key != "sources":
            print(f"{key}: {value}")
    print(f"project: {args.out.resolve() / (TOP + '.qpf')}")
    print("RESULT", "FAILED: " + "; ".join(failed) if failed else "OK")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
