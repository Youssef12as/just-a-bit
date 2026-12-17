"""Build the static processor with Quartus, from synthesis to the .sof.

    python quartus/static/build.py [--seed N] [--out build/quartus/static]

Creates a project for entity processor from sources.txt, runs the full compile
flow (synthesis, fitter, assembler, timing analyzer) and checks the reports.
The project holds only the device, the top level, the sources and, for a seed
other than 1, the seed. Everything else is the Quartus default. There is no
.sdc file, so timing results are diagnostic only.

Written to the output folder: processor.qpf (open it in Quartus for the Flow
Summary page), the reports, processor.sof, flow.log and result.json.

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
    """The ordered RTL list. It must equal the list the smoke test compiles."""
    files = (tree / MANIFEST).read_text().split()
    text = (tree / SIM_MANIFEST).read_text()
    simulated = [f for f in re.search(r"set sys_sources \{(.*?)\}", text, re.S)[1].split()
                 if f.startswith("rtl/")]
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


def create_project(tree, files, out, seed=1, extra=()):
    settings = ['FAMILY "Cyclone V"', f"DEVICE {DEVICE}", f"TOP_LEVEL_ENTITY {TOP}"]
    if seed != 1:
        settings.append(f"SEED {seed}")
    # Relative paths, because the repository path may contain spaces.
    settings += ["VHDL_FILE " + os.path.relpath(tree / f, out).replace("\\", "/") for f in files]
    (out / f"{TOP}.qpf").write_text(f'PROJECT_REVISION = "{TOP}"\n')
    (out / f"{TOP}.qsf").write_text(
        "".join(f"set_global_assignment -name {s}\n" for s in settings + list(extra)))


def table(report, title):
    """Rows of a report table as lists of cells."""
    found = re.search(r"^; " + re.escape(title) + r" +;\n(.*?)\n\n", report, re.S | re.M)
    rows = [line for line in (found[1].splitlines() if found else []) if line.startswith(";")]
    return [[cell.strip() for cell in row.strip("; ").split(";")] for row in rows]


def read_results(out, files, started):
    """Figures from the reports, and the list of failed checks."""
    summary = (out / f"{TOP}.fit.summary").read_text()
    fit = (out / f"{TOP}.fit.rpt").read_text(errors="replace")
    synthesis = (out / f"{TOP}.map.rpt").read_text(errors="replace")
    timing = (out / f"{TOP}.sta.rpt").read_text(errors="replace")
    log = (out / "flow.log").read_text(errors="replace")
    sof = out / f"{TOP}.sof"

    def figure(label):
        return int(re.search(re.escape(label) + r" : ([\d,]+)", summary)[1].replace(",", ""))

    ram = {row[0]: row for row in table(synthesis, "Analysis & Synthesis RAM Summary")[1:]}
    main = [row for name, row in ram.items() if "unified_ram:u_ram" in name]
    rf = [row for name, row in ram.items() if "register_file:u_rf" in name]
    entities = {}
    head, *rows = table(fit, "Fitter Resource Utilization by Entity")
    for row in rows:
        entities[row[0].strip("|")] = {
            "alms": float(row[1].split()[0]),
            "registers": int(row[head.index("Dedicated Logic Registers")].split()[0])}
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
    return result, [name for name, ok in checks.items() if not ok]


def build(tree=ROOT, out=DEFAULT_OUT, seed=1, extra=(), owned=False):
    """Compile the sources in tree. Returns (result, failed checks)."""
    files = sources(tree)
    out = clean(out, owned)
    create_project(tree, files, out, seed, extra)
    started = time.time() - 2   # file systems may round the time stamp down
    command = [quartus("quartus_sh"), "--flow", "compile", TOP]
    with open(out / "flow.log", "w") as log:
        code = subprocess.run(command, cwd=out, stdout=log, stderr=subprocess.STDOUT).returncode
    if code:
        return {"seed": seed, "alms": None}, [f"Quartus exit code {code}, see {out / 'flow.log'}"]
    each, combined = identity(tree, files)
    result, failed = read_results(out, files, started)
    result = {"seed": seed, "revision": git("rev-parse", "HEAD"),
              "uncommitted": git("status", "--porcelain", "--", "rtl", "quartus").splitlines(),
              "sources_sha256": combined, **result, "failed_checks": failed, "sources": each}
    (out / "result.json").write_text(json.dumps(result, indent=1) + "\n")
    return result, failed


def main():
    parser = argparse.ArgumentParser(description="Compile the static processor with Quartus.")
    parser.add_argument("--seed", type=int, default=1)
    parser.add_argument("--out", type=Path, default=DEFAULT_OUT,
                        help="new folder inside build/, or one made by an earlier build, which is replaced")
    args = parser.parse_args()
    result, failed = build(out=args.out, seed=args.seed, owned=args.out == DEFAULT_OUT)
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
