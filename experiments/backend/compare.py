"""Simulate and fit cpu_backend alternatives on identical terms.

    python experiments/backend/compare.py sim
    python experiments/backend/compare.py fit [--seeds 1,2,3] [--only a,b] [--jobs 6]

Each alternative is the production file plus the text edits below; an edit that
no longer matches stops the script. sim runs the three backend suites. fit
compiles fit/backend_top.vhd with Quartus and writes
build/experiments/backend/fit.csv.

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
OUT = ROOT / "build" / "experiments" / "backend"
PRODUCTION = "rtl/pipeline/backend/cpu_backend.vhd"
QUARTUS = Path(os.environ.get("QUARTUS_BIN", "C:/intelFPGA_lite/20.1/quartus/bin64"))
SUITES = [("directed", 20260), ("random", 20261), ("random", 20262)]
FIELDS = ["candidate", "seed", "alms", "registers", "dsp", "memory_bits", "ram_blocks", "mlab_alms",
          "fmax_slow_85c_mhz", "setup_slack_ns", "hold_slack_ns", "latches"]

# name: [(old text, new text), ...]
CANDIDATES = {
    "production": [],
    # Explicit kill gates in EX2 for a return in MEM.
    "gated_return": [
        ("  redirect   <= ex2_jmp or (ex2_jz and ccr(0)) or (ex2_jn and ccr(1)) or (ex2_jc and ccr(2));",
         "  redirect   <= not mem_return and (ex2_jmp or (ex2_jz and ccr(0)) or (ex2_jn and ccr(1)) or (ex2_jc and ccr(2)));"),
        ("if ex2_jz = '1' then ccr", "if ex2_jz = '1' and mem_return = '0' then ccr"),
        ("if ex2_jn = '1' then ccr", "if ex2_jn = '1' and mem_return = '0' then ccr"),
        ("if ex2_jc = '1' then ccr", "if ex2_jc = '1' and mem_return = '0' then ccr"),
        ("kill_ex2 => '0'", "kill_ex2 => mem_return"),
        ("      if rst = '1' then\n        mem_ctrl", "      if rst = '1' or mem_return = '1' then\n        mem_ctrl"),
    ],
    # Own 12-bit address register in MEM; the ALU result passes untouched.
    "separate_address": [
        ("  signal mem_b_low                        : addr_t;", "  signal mem_b_low, mem_a : addr_t;"),
        ("      mem_y(ADDR_WIDTH-1 downto 0)          <= ex2_ea;",
         "      mem_y(ADDR_WIDTH-1 downto 0) <= ex2_y(ADDR_WIDTH-1 downto 0);\n      mem_a <= ex2_ea;"),
        ("  mem_addr  <= mem_y(ADDR_WIDTH-1 downto 0);", "  mem_addr  <= mem_a;"),
        ("      if is_2word_i = '0' or id_is_imm = '1' then\n        ex1_imm <= (others => '0');\n      end if;\n", ""),
    ],
    # WB select from a registered load bit instead of wb_read_valid.
    "wb_load_bit": [
        ("  signal wb_live, wb_reg_write, wb_out_en :", "  signal wb_sel : std_logic;\n  signal wb_live, wb_reg_write, wb_out_en :"),
        ("      wb_live      <= mem_ctrl.live;", "      wb_live      <= mem_ctrl.live;\n      wb_sel <= mem_ctrl.mem_read;"),
        ("ram_q when wb_read_valid = '1' else wb_y", "ram_q when wb_sel = '1' else wb_y"),
    ],
    # stack_addr from stack_pointer, selected after the address adder.
    "stack_mux": [
        ("  signal ex2_ea, sp                       : addr_t;", "  signal ex2_ea, sp, stack_addr : addr_t;"),
        ("sp when ex2_stack = '1' else\n                                              ex2_y(", "ex2_y("),
        ("ex2_imm when ex2_stack = '0' else (0 => ex2_ctrl.mem_read, others => '0');", "ex2_imm;"),
        ("stack_addr => open", "stack_addr => stack_addr"),
        ("      mem_b_low <= ex2_b_low;",
         "      if ex2_stack = '1' then\n        mem_y(ADDR_WIDTH-1 downto 0) <= stack_addr;\n      end if;\n"
         "      mem_b_low <= ex2_b_low;"),
    ],
    # All 32 payload bits in registers of their own.
    "full_payload": [
        ("  signal mem_y                            : word_t;", "  signal mem_y, ex2_b, mem_b : word_t;"),
        ("      if ex1_ctrl.mem_write = '1' then\n"
         "        ex2_y(DATA_WIDTH-1 downto ADDR_WIDTH) <= b_fwd(DATA_WIDTH-1 downto ADDR_WIDTH);\n      end if;\n",
         "      ex2_b <= b_fwd;\n"),
        ("      mem_b_low <= ex2_b_low;", "      mem_b <= ex2_b;"),
        ("  mem_wdata <= mem_y(DATA_WIDTH-1 downto ADDR_WIDTH) & mem_b_low;", "  mem_wdata <= mem_b;"),
    ],
}
# The first working version: both of the above.
CANDIDATES["stack_mux_full_payload"] = [
    (old, new) for old, new in CANDIDATES["stack_mux"] if "mem_b_low" not in old
] + CANDIDATES["full_payload"][:2] + [
    ("      mem_b_low <= ex2_b_low;",
     "      if ex2_stack = '1' then\n        mem_y(ADDR_WIDTH-1 downto 0) <= stack_addr;\n      end if;\n"
     "      mem_b <= ex2_b;"),
    CANDIDATES["full_payload"][3],
]


def relative(path, folder):
    # Quartus and vcom handle relative paths where the repository path has spaces.
    return os.path.relpath(ROOT / path, folder).replace("\\", "/")


def sources():
    text = (ROOT / "verification/unit/backend/tests.tcl").read_text()
    files = re.search(r"set be_sources \{(.*?)\}", text, re.S)[1].split()
    return [f for f in files if f.startswith("rtl/")], [f for f in files if not f.startswith("rtl/")]


def write_candidate(name, folder):
    folder.mkdir(parents=True, exist_ok=True)
    text = (ROOT / PRODUCTION).read_text()
    for old, new in CANDIDATES[name]:
        if text.count(old) != 1:
            raise SystemExit(f"{name}: edit does not match production exactly once: {old.strip()[:70]}")
        text = text.replace(old, new)
    (folder / "cpu_backend.vhd").write_text(text)
    return ["cpu_backend.vhd" if f == PRODUCTION else relative(f, folder) for f in sources()[0]]


def run(cmd, folder, log):
    with open(folder / log, "w") as out:
        return subprocess.run(cmd, cwd=folder, stdout=out, stderr=subprocess.STDOUT).returncode


def simulate(name):
    folder = OUT / "sim" / name
    rtl = write_candidate(name, folder)
    bench = [relative(f, folder) for f in sources()[1]]
    (folder / "compile.do").write_text(
        f"onerror {{quit -f -code 3}}\nvlib work\nvcom -quiet -93 -check_synthesis {' '.join(rtl)}\n"
        f"vcom -quiet -2008 {' '.join(bench)}\nquit -f\n")
    if run(["vsim", "-c", "-do", "compile.do"], folder, "compile.log"):
        return name, ["compile FAILED"]
    results = []
    for suite, seed in SUITES:
        result = folder / "tb_result.txt"
        result.unlink(missing_ok=True)
        test = f"{suite}_{seed}"
        run(["vsim", "-c", "-do", f"vsim -quiet -t ps -onfinish stop -gTEST={test} -gSUITE={suite} "
             f"-gSEED={seed} work.tb_be_backend; set BreakOnAssertion 2; onbreak {{quit -f}}; run 5 ms; quit -f"],
            folder, test + ".log")
        passed = result.exists() and result.read_text().strip() == "PASS " + test
        results.append(test + (" PASS" if passed else " FAILED"))
    return name, results


def fit(job):
    name, seed = job
    folder = OUT / "fit" / f"{name}_s{seed}"
    files = write_candidate(name, folder) + [relative("experiments/backend/fit/backend_top.vhd", folder)]
    settings = ['FAMILY "Cyclone V"', "DEVICE 5CSEMA5F31C6", "TOP_LEVEL_ENTITY top", f"SEED {seed}",
                "VHDL_INPUT_VERSION VHDL_1993", "NUM_PARALLEL_PROCESSORS 1"]
    settings += [f"VHDL_FILE {f}" for f in files]
    settings += [f"SDC_FILE {relative('experiments/backend/fit/timing.sdc', folder)}"]
    (folder / "top.qpf").write_text('PROJECT_REVISION = "top"\n')
    (folder / "top.qsf").write_text("".join(f"set_global_assignment -name {s}\n" for s in settings))
    for tool in ("map", "fit", "sta"):
        if run([str(QUARTUS / f"quartus_{tool}"), "top"], folder, tool + ".log"):
            return {"candidate": name, "seed": seed, "alms": f"FAILED in {tool}"}
    summary = (folder / "top.fit.summary").read_text()
    report = (folder / "top.fit.rpt").read_text()
    timing = (folder / "top.sta.rpt").read_text()
    synthesis = (folder / "top.map.rpt").read_text()

    def count(label):
        return re.search(re.escape(label) + r" : ([\d,]+)", summary)[1].replace(",", "")

    slack = re.search(r"^; Worst-case Slack\s*; (\S+)\s*; (\S+)", timing, re.M)
    mlab = re.search(r"ALMs used for memory[^;]*;\s*([\d,]+)", report)
    return {
        "candidate": name, "seed": seed,
        "alms": count("Logic utilization (in ALMs)"), "registers": count("Total registers"),
        "dsp": count("Total DSP Blocks"), "memory_bits": count("Total block memory bits"),
        "ram_blocks": count("Total RAM Blocks"), "mlab_alms": mlab[1] if mlab else "?",
        "fmax_slow_85c_mhz": re.search(r"85C Model Fmax Summary +;\n.*\n.*\n.*\n; ([\d.]+)", timing)[1],
        "setup_slack_ns": slack[1], "hold_slack_ns": slack[2],
        "latches": len(re.findall(r"inferring latch|inferred latch", synthesis, re.I)),
    }


def main():
    parser = argparse.ArgumentParser(description="Compare cpu_backend alternatives.")
    parser.add_argument("action", choices=["sim", "fit"])
    parser.add_argument("--seeds", default="1,2,3")
    parser.add_argument("--only", default=",".join(CANDIDATES))
    parser.add_argument("--jobs", type=int, default=6)
    args = parser.parse_args()
    names = args.only.split(",")
    OUT.mkdir(parents=True, exist_ok=True)
    failed = 0
    with ThreadPoolExecutor(args.jobs) as pool:
        if args.action == "sim":
            for name, results in pool.map(simulate, names):
                print(f"{name:18}", *results, sep="  ", flush=True)
                failed += any("FAILED" in r for r in results)
            return 1 if failed else 0
        with open(OUT / "fit.csv", "w", newline="") as out:
            writer = csv.DictWriter(out, FIELDS)
            writer.writeheader()
            print(*FIELDS)
            for row in pool.map(fit, [(n, int(s)) for s in args.seeds.split(",") for n in names]):
                writer.writerow(row)
                out.flush()
                print(*row.values(), flush=True)
                failed += "FAILED" in row["alms"]
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
