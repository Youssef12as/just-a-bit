"""Simulate and fit every execute_alu candidate on identical terms.

    python experiments/execute/compare.py sim
    python experiments/execute/compare.py fit [--seeds 1,2,3] [--jobs 8]

sim  runs tb_ex_execute_alu and tb_ex_forwarding_pipeline with each candidate
     in place of rtl/execute/execute_alu.vhd.
fit  compiles each candidate in the two wrappers under fit/ with Quartus and
     writes build/experiments/execute/fit.csv.

Needs vsim/vcom on PATH, and QUARTUS_BIN or the default 20.1 Lite location.
Only build/ is written. Exit code 0 means every requested run succeeded.
"""
import argparse
import csv
import os
import re
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / "build" / "experiments" / "execute"
CANDIDATES = {
    "production": "rtl/execute/execute_alu.vhd",
    "parallel": "experiments/execute/candidates/execute_alu_parallel.vhd",
    "bitrev": "experiments/execute/candidates/execute_alu_bitrev.vhd",
    "dsp_rotate": "experiments/execute/candidates/execute_alu_dsp_rotate.vhd",
    "dsp_mult": "experiments/execute/candidates/execute_alu_dsp_mult.vhd",
}
PACKAGES = ["rtl/common/cpu_types_pkg.vhd", "rtl/common/isa_pkg.vhd"]
HAZARD_RTL = ["rtl/hazards/dependency_id.vhd", "rtl/execute/operand_select.vhd"]
TEST_PACKAGES = ["verification/unit/common/tb_util_pkg.vhd", "verification/unit/execute/ex_ref_pkg.vhd"]
BENCHES = {
    "tb_ex_execute_alu": ([], "verification/unit/execute/tb_ex_execute_alu.vhd"),
    "tb_ex_forwarding_pipeline": (HAZARD_RTL, "verification/unit/hazards/tb_ex_forwarding_pipeline.vhd"),
}
WRAPPERS = {"alu": [], "slice": HAZARD_RTL}
QUARTUS = Path(os.environ.get("QUARTUS_BIN", "C:/intelFPGA_lite/20.1/quartus/bin64"))
FIELDS = ["wrapper", "candidate", "seed", "alms", "registers", "dsp", "memory_bits",
          "fmax_slow_85c_mhz", "setup_slack_ns", "hold_slack_ns", "latches"]


def relative(path, folder):
    # Quartus and vcom handle relative paths where the repository path has spaces.
    return os.path.relpath(ROOT / path, folder).replace("\\", "/")


def run(cmd, folder, log):
    with open(folder / log, "w") as out:
        return subprocess.run(cmd, cwd=folder, stdout=out, stderr=subprocess.STDOUT).returncode


def simulate(name):
    folder = OUT / "sim" / name
    folder.mkdir(parents=True, exist_ok=True)
    ok = True
    for bench, (extra, source) in BENCHES.items():
        result = folder / "tb_result.txt"
        result.unlink(missing_ok=True)
        rtl = " ".join(relative(p, folder) for p in PACKAGES + extra + [CANDIDATES[name]])
        tb = " ".join(relative(p, folder) for p in TEST_PACKAGES + [source])
        script = (f"onerror {{quit -f -code 1}}; vlib {bench}; vmap work {bench}; "
                  f"vcom -quiet -93 -check_synthesis {rtl}; vcom -quiet -2008 {tb}; "
                  f"vsim -quiet -t ps -onfinish stop work.{bench}; set BreakOnAssertion 2; "
                  "onbreak {quit -f}; run 50 us; quit -f")
        run(["vsim", "-c", "-do", script], folder, bench + ".log")
        passed = result.exists() and result.read_text().strip() == "PASS " + bench
        print(f"{name:12} {bench:28} {'PASS' if passed else 'FAIL'}", flush=True)
        ok = ok and passed
    return ok


def fit(job):
    wrapper, name, seed = job
    folder = OUT / "fit" / f"{wrapper}_{name}_s{seed}"
    folder.mkdir(parents=True, exist_ok=True)
    sources = PACKAGES + WRAPPERS[wrapper] + [CANDIDATES[name], f"experiments/execute/fit/{wrapper}_top.vhd"]
    settings = ['FAMILY "Cyclone V"', "DEVICE 5CSEMA5F31C6", "TOP_LEVEL_ENTITY top", f"SEED {seed}",
                "VHDL_INPUT_VERSION VHDL_1993", "NUM_PARALLEL_PROCESSORS 1"]
    settings += [f"VHDL_FILE {relative(p, folder)}" for p in sources]
    settings += [f"SDC_FILE {relative('experiments/execute/fit/timing.sdc', folder)}"]
    (folder / "top.qpf").write_text('PROJECT_REVISION = "top"\n')
    (folder / "top.qsf").write_text("".join(f"set_global_assignment -name {s}\n" for s in settings))
    for tool in ("map", "fit", "sta"):
        if run([str(QUARTUS / f"quartus_{tool}"), "top"], folder, tool + ".log"):
            return {"wrapper": wrapper, "candidate": name, "seed": seed, "alms": f"FAILED in {tool}"}
    summary = (folder / "top.fit.summary").read_text()
    timing = (folder / "top.sta.rpt").read_text()
    synthesis = (folder / "top.map.rpt").read_text()

    def count(label):
        return re.search(re.escape(label) + r" : ([\d,]+)", summary)[1].replace(",", "")

    slack = re.search(r"^; Worst-case Slack\s*; (\S+)\s*; (\S+)", timing, re.M)
    return {
        "wrapper": wrapper, "candidate": name, "seed": seed,
        "alms": count("Logic utilization (in ALMs)"), "registers": count("Total registers"),
        "dsp": count("Total DSP Blocks"), "memory_bits": count("Total block memory bits"),
        "fmax_slow_85c_mhz": re.search(r"85C Model Fmax Summary +;\n.*\n.*\n.*\n; ([\d.]+)", timing)[1],
        "setup_slack_ns": slack[1], "hold_slack_ns": slack[2],
        "latches": len(re.findall(r"inferring latch|inferred latch", synthesis, re.I)),
    }


def main():
    parser = argparse.ArgumentParser(description="Compare execute_alu candidates.")
    parser.add_argument("action", choices=["sim", "fit"])
    parser.add_argument("--seeds", default="1,2,3")
    parser.add_argument("--jobs", type=int, default=8)
    args = parser.parse_args()
    OUT.mkdir(parents=True, exist_ok=True)
    if args.action == "sim":
        return 0 if all([simulate(name) for name in CANDIDATES]) else 1

    jobs = [(w, n, int(s)) for w in WRAPPERS for n in CANDIDATES for s in args.seeds.split(",")]
    with ThreadPoolExecutor(args.jobs) as pool, open(OUT / "fit.csv", "w", newline="") as out:
        writer = csv.DictWriter(out, FIELDS)
        writer.writeheader()
        failed = 0
        for row in pool.map(fit, jobs):
            writer.writerow(row)
            out.flush()
            print(*row.values(), flush=True)
            failed += "FAILED" in row["alms"]
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
