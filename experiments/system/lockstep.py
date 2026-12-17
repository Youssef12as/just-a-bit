"""Run a variant in lockstep with the production RTL on random programs.

    python experiments/system/lockstep.py [VARIANT ...] [--seeds 1,2,3]

The register file of the variant returns X wherever the device documentation
leaves a read during a write undefined. tb_lockstep.vhd compares every cycle
and requires each collision case for all eight registers.

Without names it runs the candidates and two unsafe ones that must fail.
"""
import argparse
import os
import re
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor

import compare
import netlist
import variants
from compare import ROOT, quartus_build

EXPECTED = {"dsp_mult": True, "dsp_rotate": True, "rf_mlab_hold": True, "rf_sync": True,
            "rf_sync+early4": True, "rf_sync+dsp_mult": True, "rf_sync+dsp_rotate": True,
            "rf_sync+early4+dsp_mult": True, "rf_sync+early4+dsp_rotate": True,
            "rf_mlab": False, "rf_sync_bare": False}


def collision_model(name):
    if "rf_mlab" in name:
        return name, variants._X_AFTER_WRITE
    if name == "rf_sync_bare":
        return variants.FAULTS["collision_rf_sync_bare"][:2]
    return name, variants._X_AT_WRITE if "rf_sync" in name else []


def check(name, seeds):
    variant, extra = collision_model(name)
    tree = compare.stage(variant, extra, folder="lockstep_" + name)
    notes = []
    for seed in seeds:
        folder = quartus_build.clean(tree.parent / f"seed{seed}", owned=True)
        (folder / "program.asm").write_text(netlist.program(seed, length=700))

        def files(paths, base):
            return " ".join("{" + os.path.relpath(base / p, folder).replace("\\", "/") + "}" for p in paths)

        (folder / "run.do").write_text(
            "onerror {quit -f -code 3}\nvlib reference\nvlib work\n"
            f"vcom -quiet -93 -work reference {files(quartus_build.sources(ROOT), ROOT)}\n"
            f"vcom -quiet -93 {files(quartus_build.sources(tree), tree)}\n"
            "vcom -quiet -2008 "
            + files(["verification/unit/common/tb_util_pkg.vhd", "verification/unit/common/mem_image_pkg.vhd",
                     "experiments/system/tb_lockstep.vhd"], ROOT)
            + "\nvsim -quiet -onfinish stop work.tb_lockstep\nset BreakOnAssertion 2\n"
              "onbreak {quit -f}\nrun 2 ms\nquit -f\n")
        with open(folder / "run.log", "w") as log:
            for command in ([sys.executable, str(tree / "assembler/assembler.py"), "program.asm", "-o", "program.mem"],
                            ["vsim", "-c", "-do", "run.do"]):
                subprocess.run(command, cwd=folder, stdout=log, stderr=subprocess.STDOUT)
        text = (folder / "run.log").read_text(errors="replace")
        result = folder / "tb_result.txt"
        if not (result.is_file() and result.read_text().strip() == "PASS tb_lockstep"):
            first = re.search(r"\*\* (?:Error|Failure|Fatal).*", text)
            # A tool error or a missing coverage case does not count as detection.
            return name, False, bool(first) and "CHECK FAILED" in first[0] and " got " in first[0], f"seed {seed}: {first[0] if first else folder / 'run.log'}"
        notes.append(f"seed {seed}: " + re.search(r"tb_lockstep: (\d+ cycles equal.*)", text)[1])
    return name, True, True, "\n       ".join(notes)


def main():
    parser = argparse.ArgumentParser(description="Lockstep of variant and production RTL.")
    parser.add_argument("names", nargs="*", metavar="VARIANT")
    parser.add_argument("--seeds", default="1,2,3", help="seeds of the random programs")
    args = parser.parse_args()
    names = list(dict.fromkeys(args.names or EXPECTED))
    for name in names:   # all names first, so that a typo stops before any work
        variants.edits(collision_model(name)[0])
    seeds = list(dict.fromkeys(int(s) for s in args.seeds.split(",")))
    bad = 0
    with ThreadPoolExecutor(6) as pool:
        for name, equal, valid, note in pool.map(lambda n: check(n, seeds), names):
            ok = valid and equal == EXPECTED.get(name, True)
            print(f"{'ok  ' if ok else 'FAIL'} {name} {'is equal' if equal else 'is rejected' if valid else 'did not run'}\n       {note}",
                  flush=True)
            bad += not ok
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
