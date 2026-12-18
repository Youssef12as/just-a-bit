"""Simulate and fit variants of the whole static processor.

    python experiments/system/compare.py list
    python experiments/system/compare.py stage VARIANT
    python experiments/system/compare.py faults
    python experiments/system/compare.py sim [VARIANT ...] [--peer REF]
    python experiments/system/compare.py fit [VARIANT ...] [--seeds 1,2,3]

A variant is the Phase 2C tree with the edits named in variants.py, for
example rf_sync+dsp_mult. Each one is staged as a complete copy under
build/experiments/system/<variant>/tree. The regression and the Quartus build
then run unchanged inside that copy, so a variant differs from its base only
by its edits.

The edits are text substitutions written against the Phase 2C sources, so the
copy comes from the pinned revision BASE (git archive), not from the working
tree: the Phase 2D production sources carry the selected deltas behind
generics and would no longer match. Replacement files (the execute
candidates) come from the same revision. --base REF picks another revision;
--base worktree copies the working tree as before Phase 2D.

stage   prints the path of the copy. Use its files for any other test.
faults  injects the defects in variants.py and checks which test fails first.
sim     runs the full regression and compares cycle traces with logic.
        --peer REF adds the program suite of another git ref.
fit     runs quartus/static/build.py and writes fit.csv.

Only build/ is written. Exit code 0 means every requested run succeeded.
"""
import argparse
import csv
import difflib
import io
import os
import re
import shutil
import statistics
import subprocess
import sys
import tarfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import variants

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / "build" / "experiments" / "system"
sys.path.insert(0, str(ROOT / "quartus" / "static"))
import build as quartus_build  # noqa: E402

# Several unlimited runs at once are very slow. Four threads give the result of
# the default build (logic, seed 1: 614 ALMs). One thread does not (619 ALMs).
THREADS = ["NUM_PARALLEL_PROCESSORS 4"]
COPIED = ["rtl", "quartus", "verification", "scripts", "assembler"]
# Phase 2C as merged (PR #9). The variant edits in variants.py match it.
BASE = "d544d508a388769ee5a3d0fb15c3a3031c12216d"
SELECTED_BASE = [BASE]   # --base sets it for every staging of this run
CANDIDATES = "experiments/execute/candidates"
PEER_PATHS = ["scripts/cpu", "verification/integration/cpu", "verification/programs/phase2c"]
DEFAULT = ["logic", "dsp_mult", "dsp_rotate", "rf_hint", "rf_mlab_hold", "rf_sync", "fwd_early",
           "rf_sync+early4", "rf_sync+dsp_mult", "rf_sync+dsp_rotate",
           "rf_sync+early4+dsp_mult", "rf_sync+early4+dsp_rotate"]
FIELDS = ["variant", "seed", "alms", "registers", "dsp_blocks", "block_memory_bits", "ram_blocks",
          "register_file", "latches", "fmax_slow_85c_mhz", "hold_slack_ns", "sources_sha256", "checks"]


def staging_path(label):
    """The only folder that staging may delete. Nothing is touched here."""
    if not re.fullmatch(r"\w+(\+\w+)*", label, re.ASCII):
        raise SystemExit(f"invalid staging folder {label!r}")
    tree = OUT / label / "tree"
    if tree.resolve() != tree:   # OUT is resolved, so only a link can differ
        raise SystemExit(f"staging folder is reached through a link: {tree}")
    return tree


def peer_files(ref):
    """The program suite of a git ref, read before anything is deleted."""
    commit = subprocess.run(["git", "rev-parse", "--verify", "--quiet", "--end-of-options", ref + "^{commit}"],
                            cwd=ROOT, stdout=subprocess.PIPE).stdout.decode().strip()
    if not commit:
        raise SystemExit(f"unknown git ref {ref!r}")
    archive = subprocess.run(["git", "archive", commit, *PEER_PATHS], cwd=ROOT, stdout=subprocess.PIPE)
    if archive.returncode:
        raise SystemExit(f"{ref} ({commit[:7]}) has no program suite")
    tar = tarfile.open(fileobj=io.BytesIO(archive.stdout))
    if not all(entry.isfile() or entry.isdir() for entry in tar):
        raise SystemExit(f"{ref} ({commit[:7]}) has links in the program suite")
    return tar


def base_files(ref):
    """The staged parts of a git ref, read before anything is deleted."""
    commit = subprocess.run(["git", "rev-parse", "--verify", "--quiet", "--end-of-options", ref + "^{commit}"],
                            cwd=ROOT, stdout=subprocess.PIPE).stdout.decode().strip()
    if not commit:
        raise SystemExit(f"unknown git ref {ref!r}")
    archive = subprocess.run(["git", "archive", commit, *COPIED, CANDIDATES], cwd=ROOT, stdout=subprocess.PIPE)
    if archive.returncode:
        raise SystemExit(f"git archive of {ref} ({commit[:7]}) failed")
    tar = tarfile.open(fileobj=io.BytesIO(archive.stdout))
    if not all(entry.isfile() or entry.isdir() for entry in tar):
        raise SystemExit(f"{ref} ({commit[:7]}) has links in the staged folders")
    return tar


def stage(name, extra=(), folder=None, peer=None, base=None):
    # Every check comes before the first deletion.
    base = base or SELECTED_BASE[0]
    changes = variants.edits(name) + list(extra)
    tree = staging_path(folder or name)
    suite = peer_files(peer) if peer else None
    pinned = base_files(base) if base != "worktree" else None
    if tree.exists():
        shutil.rmtree(tree)
    if pinned:
        with pinned:
            pinned.extractall(tree)
    else:
        for part in COPIED:
            shutil.copytree(ROOT / part, tree / part, ignore=shutil.ignore_patterns("__pycache__"))
    if suite:
        with suite:
            suite.extractall(tree)
    (tree.parent / "base.txt").write_text(f"{base}\n", newline="\n")
    files = [quartus_build.MANIFEST, quartus_build.SIM_MANIFEST, *quartus_build.sources(tree)]
    before = {f: (tree / f).read_bytes() for f in files}
    variants.apply(tree if pinned else ROOT, tree, changes, folder or name)
    patch = []
    for file, old in before.items():
        new = (tree / file).read_bytes()
        patch += difflib.unified_diff(old.decode().splitlines(True), new.decode().splitlines(True),
                                      f"a/{file}", f"b/{file}", n=2) if new != old else []
    (tree.parent / "variant.patch").write_text("".join(patch), newline="\n")
    return tree


def run(command, tree, log):
    env = {**os.environ, "PYTHONIOENCODING": "utf-8"}
    for name in ("CPU_TOP_OVERRIDE", "CPU_ALU_OVERRIDE"):
        env.pop(name, None)   # the staged files are the selection
    with open(tree.parent / log, "w", encoding="utf-8") as out:
        code = subprocess.run([sys.executable, *command], cwd=tree, env=env, stdout=out,
                              stderr=subprocess.STDOUT).returncode
    return code, (tree.parent / log).read_text(encoding="utf-8", errors="replace")


def traces(text):
    """Cycle-stamped events and coverage counts, the part that must not change."""
    return re.findall(r"Note: (tb_sys_\w+ cycle .*|tb_sys_\w+: halted .*|COVERAGE .*|TRACE .*)", text)


def program_traces(tree):
    """Per program: every cycle-stamped event of the peer suite and its summary."""
    found = {}
    suite = tree / "build" / "phase2c" / "suite"   # <session>/logic/<program>/<run>/cpu_events.log
    for file in suite.glob("*/logic/*/*/cpu_events.log"):
        case = file.relative_to(suite).parts[2]
        lines = file.read_text(encoding="utf-8", errors="replace").splitlines()
        found[case] = [line for line in lines if line.startswith(("CYC ", "SUMMARY "))]
    return found


def simulate(name, peer):
    tree = stage(name, peer=peer)
    command = ["scripts/run_tests.py", "all"]
    if "dsp_" in name:
        # tb_ex_alu_series looks inside the production shifter. Run all others.
        listing = run(["scripts/run_tests.py", "list"], tree, "list.log")[1]
        names = [line.split()[0] for line in listing.splitlines() if line.startswith("tb_")]
        command = ["scripts/run_tests.py", "run", *(n for n in names if n != "tb_ex_alu_series")]
    code, text = run(command, tree, "regression.log")
    summary = re.search(r"SUMMARY (.* selected)", text)
    # run_tests.py exits with 1 for a failed check and with 2 to 4 if a test did not finish.
    results = [("regression", code == 0, (summary[1] if summary else "no summary")
                + (", TOOL ERROR or timeout" if code > 1 else ""))]
    programs = {}
    suite = tree / "scripts" / "cpu" / "run_suite.py"
    if suite.is_file():
        code, report = run([str(suite), "--suite", "all"], tree, "program_suite.log")
        passed = re.search(r"SUITE SUMMARY .*: (\d+/\d+ passed)", report)
        note = passed[1] if passed else "no summary"
        failed = re.findall(r"^  (?:(?:NEG|POS) )?(\S+) +FAIL\b.*", report, re.M)
        if failed:
            note += ", failed: " + " ".join(failed)
        if not passed or "FAIL (LAUNCH/TOOL ERROR" in report or "Traceback" in report:
            note += ", TOOL ERROR"
        results.append(("program suite", code == 0, f"{note}, exit {code}"))
        programs = program_traces(tree)
    return name, results, traces(text), programs


def inject(name):
    variant, extra, test, message = variants.FAULTS[name]
    tree = stage(variant, extra, folder="fault_" + name)
    code, text = run(["scripts/run_tests.py", "run", *test.split()], tree, "test.log")
    first = re.search(r"# \*\* Error: (.*)", text)
    first = first[1] if first else "no error"
    if message is None:
        return name, code == 0, test, "passes as expected" if code == 0 else first
    # A compile error or a timeout does not count as detection.
    return name, code == 1 and "FAIL stopped" in text and message in first, test, first


def fit(job):
    name, seed = job
    variants.edits(name)
    folder = OUT / name / f"seed{seed}"
    result, failed = quartus_build.build(staging_path(name), folder, seed, THREADS, owned=True)
    row = {key: result.get(key) for key in FIELDS}
    return {**row, "variant": name, "seed": seed, "checks": "; ".join(failed) or "OK"}


def main():
    parser = argparse.ArgumentParser(description="Compare variants of the static processor.")
    parser.add_argument("action", choices=["list", "stage", "faults", "sim", "fit"])
    parser.add_argument("names", nargs="*", metavar="VARIANT")
    parser.add_argument("--seeds", default="1")
    parser.add_argument("--jobs", type=int, default=5)
    parser.add_argument("--peer", metavar="REF", help="git ref that holds the program suite")
    parser.add_argument("--base", metavar="REF", default=BASE,
                        help="revision the variants are staged from (default: Phase 2C, " + BASE[:7]
                             + "); 'worktree' copies the working tree")
    args = parser.parse_args()
    SELECTED_BASE[0] = args.base
    names = list(dict.fromkeys(args.names or (variants.FAULTS if args.action == "faults" else DEFAULT)))
    for name in names:   # all names first, so that a typo stops before any work
        if args.action != "faults":
            variants.edits(name)
        elif name not in variants.FAULTS:
            raise SystemExit(f"unknown fault {name!r}: use " + ", ".join(variants.FAULTS))

    if args.action == "list":
        print(*variants.VARIANTS, sep="\n")
        return 0
    if args.action == "stage":
        for name in names:
            print(stage(name, peer=args.peer))
        return 0

    bad = 0
    with ThreadPoolExecutor(args.jobs) as pool:
        if args.action == "faults":
            for name, ok, test, note in pool.map(inject, names):
                print(f"{'ok  ' if ok else 'FAIL'} {name:26} {test:18} {note}", flush=True)
                bad += not ok
            return 1 if bad else 0

        if args.action == "sim":
            names = ["logic"] + [n for n in names if n != "logic"]
            reference = reference_programs = None
            for name, results, trace, programs in pool.map(lambda n: simulate(n, args.peer), names):
                reference = reference or trace
                reference_programs = reference_programs or programs
                results.append(("cycle trace", bool(trace) and trace == reference,
                                f"{len(trace)} lines, {'same as' if trace == reference else 'DIFFERS from'} logic"))
                if any(step == "program suite" for step, _, _ in results):
                    events = sum(map(len, programs.values()))
                    same = programs == reference_programs and all(programs.values())
                    results.append(("program trace", bool(programs) and same,
                                    f"{len(programs)} programs, {events} events, "
                                    f"{'same as' if same else 'DIFFERS from'} logic"))
                for step, ok, note in results:
                    print(f"{name:22} {step:14} {'PASS' if ok else 'FAILED'}  {note}", flush=True)
                    bad += not ok
            return 1 if bad else 0

        for name in names:
            stage(name)
        seeds = list(dict.fromkeys(int(s) for s in args.seeds.split(",")))
        rows = []
        with open(OUT / "fit.csv", "w", newline="") as out:
            writer = csv.DictWriter(out, FIELDS)
            writer.writeheader()
            print(*FIELDS[:-2], "checks", sep=" | ", flush=True)
            for row in pool.map(fit, [(n, s) for s in seeds for n in names]):
                writer.writerow(row)
                out.flush()
                rows.append(row)
                print(*(row[f] for f in FIELDS[:-2]), row["checks"], sep=" | ", flush=True)
                bad += row["checks"] != "OK"
    print("\nvariant | ALMs median (min-max) | registers median (min-max)")
    for name in names:
        good = [r for r in rows if r["variant"] == name and r["alms"] is not None]
        if good:
            cells = [(statistics.median(v), min(v), max(v))
                     for v in ([r[k] for r in good] for k in ("alms", "registers"))]
            print(name, *(f"{m:g} ({low}-{high})" for m, low, high in cells), sep=" | ")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
