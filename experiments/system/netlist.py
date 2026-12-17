"""Simulate the post-fit netlist of processor against the RTL.

    python experiments/system/netlist.py [VARIANT ...] [--seed N]

Writes a random program, puts it into the RAM initialization, fits entity
processor, exports the netlist with quartus_eda and runs tb_netlist.vhd. The
initialization attribute is the only edit besides the variant.

Cyclone V has functional netlists only, without delays. The Intel cell model
also returns the new data on an MLAB read during a write. It therefore cannot
reject rf_mlab: see the collision cases in compare.py faults for that.
"""
import argparse
import random
import re
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor

import compare
from compare import OUT, ROOT, quartus_build

RAM_EDIT = ("rtl/memory/unified_ram.vhd", "begin\n  ram_proc",
            '  attribute ram_init_file : string;\n'
            '  attribute ram_init_file of ram : signal is "program.mif";\nbegin\n  ram_proc')


def program(seed, length=420):
    """Random code that halts. Every register is written before it is read."""
    r = random.Random(seed)
    reg = lambda: f"R{r.randrange(8)}"
    lines = [".word main", ".word hardware", ".word soft0", ".word soft1",
             ".org 16", "main:"]
    for i in range(8):
        lines += [f"LDM R{i},{r.randrange(65536)}", f"SHL R{i},{r.randrange(8, 17)}",
                  f"IADD R{i},R{i},{r.randrange(65536)}", f"OUT R{i}"]
    # Every register written in WB while ID reads it: on port A, on B and on both.
    for i in range(8):
        a, b = (i + 1) % 8, (i + 2) % 8
        for left, right in ((i, a), (a, i), (i, i)):
            lines += [f"ADD R{i},R{i},R{b}", "NOP", "NOP", "NOP", f"SUB R{b},R{left},R{right}", f"OUT R{b}"]
        # CMP carries R{i} as destination but must not write it.
        lines += [f"CMP R{i},R{a}", "NOP", "NOP", "NOP", f"SUB R{b},R{i},R{i}", f"OUT R{b}"]
    for k in range(length):
        kind = r.randrange(16)
        if kind < 5:
            lines.append(f"{r.choice(['ADD', 'SUB', 'AND'])} {reg()},{reg()},{reg()}")
        elif kind < 7:
            lines.append(f"{r.choice(['NOT', 'INC', 'IN'])} {reg()}")
        elif kind < 9:
            count = r.choice([0, 1, 31, 32, 33, 65535, r.randrange(32), r.randrange(32)])
            lines.append(f"{r.choice(['SHL', 'SHR'])} {reg()},{count}")
        elif kind == 9:
            lines.append(f"{r.choice(['MOV', 'SWAP', 'CMP'])} {reg()},{reg()}")
        elif kind == 10:
            lines.append(f"IADD {reg()},{reg()},{r.randrange(-32768, 32768)}")
        elif kind == 11:
            base = reg()
            lines += [f"LDM {base},{0xA000 + r.randrange(0xA00, 0xC00)}", f"STD {reg()},{r.randrange(-64, 64)}({base})",
                      f"LDD {reg()},{r.randrange(-64, 64)}({base})"]
        elif kind == 12:
            lines += [f"PUSH {reg()}", r.choice(["NOP", f"INC {reg()}"]), f"POP {reg()}"]
        elif kind == 13:
            lines += [r.choice(["SETC", f"CMP {reg()},{reg()}"]),
                      f"{r.choice(['JZ', 'JN', 'JC', 'JMP'])} skip{k}", f"OUT {reg()}", f"INC {reg()}", f"skip{k}:"]
        elif kind == 14:
            lines.append(f"CALL {r.choice(['sub0', 'sub1'])}")
        else:
            lines.append(r.choice(["INT 0", "INT 1", "NOP", "SETC"]))
        if r.randrange(4):
            lines.append(f"OUT {reg()}")
    lines += ["HLT", "sub0: INC R3", "RET", "sub1: SWAP R1,R2", "OUT R1", "RET",
              "hardware: INC R7", "OUT R7", "RTI", "soft0: NOT R6", "RTI", "soft1: ADD R5,R5,R6", "OUT R5", "RTI"]
    lines.append(".org 0x980")   # the data that LDD and STD reach
    lines += [f".word {r.getrandbits(32)}" for _ in range(0x980, 0xC80)]
    return "\n".join(lines) + "\n"


def check(job):
    name, seed = job
    tree = compare.stage(name, [RAM_EDIT], folder=f"netlist_{name}")
    folder = quartus_build.clean(tree.parent / "netlist", owned=True)
    (folder / "program.asm").write_text(program(seed))
    steps = [("assemble", [sys.executable, str(tree / "assembler/assembler.py"), "program.asm", "-o", "program.mem"])]

    def step(title, command):
        with open(folder / f"{title}.log", "w") as log:
            return subprocess.run(command, cwd=folder, stdout=log, stderr=subprocess.STDOUT).returncode == 0

    if not step(*steps[0]):
        return name, False, "assembler failed"
    words = (folder / "program.mem").read_text().split()
    (folder / "program.mif").write_text(
        "DEPTH = 4096;\nWIDTH = 32;\nADDRESS_RADIX = HEX;\nDATA_RADIX = HEX;\nCONTENT BEGIN\n"
        + "".join(f"{a:X} : {w};\n" for a, w in enumerate(words)) + "END;\n")
    files = quartus_build.sources(tree)
    quartus_build.create_project(tree, files, folder, extra=compare.THREADS)
    tool = quartus_build.quartus
    for title, command in (
            ("map", [tool("quartus_map"), "processor"]), ("fit", [tool("quartus_fit"), "processor"]),
            ("eda", [tool("quartus_eda"), "processor", "--simulation", "--tool=modelsim_oem", "--format=vhdl"])):
        if not step(title, command):
            return name, False, f"quartus {title} failed"
    netlist = next(folder.rglob("processor.vho")).relative_to(folder).as_posix()
    summary = (folder / "processor.fit.summary").read_text()
    area = re.search(r"in ALMs\) : (\d+)", summary)[1] + " ALMs"

    rel = lambda paths, base: " ".join("{" + p + "}" for p in (
        compare.os.path.relpath(base / f, folder).replace("\\", "/") for f in paths))
    bench = ["verification/unit/common/tb_util_pkg.vhd", "verification/unit/common/mem_image_pkg.vhd"]
    (folder / "run.do").write_text(
        "onerror {quit -f -code 3}\nvlib netlist\nvlib work\n"
        f"vcom -quiet -93 -work netlist {{{netlist}}}\n"
        f"vcom -quiet -93 {rel(files, tree)}\nvcom -quiet -2008 {rel(bench, tree)} "
        f"{rel(['experiments/system/tb_netlist.vhd'], ROOT)}\n"
        "vsim -quiet -t ps -onfinish stop work.tb_netlist\nset BreakOnAssertion 2\n"
        "onbreak {quit -f}\nrun 500 us\nquit -f\n")
    step("sim", ["vsim", "-c", "-do", "run.do"])
    result = folder / "tb_result.txt"
    passed = result.is_file() and result.read_text().strip() == "PASS tb_netlist"
    log = (folder / "sim.log").read_text(errors="replace")
    note = re.search(r"tb_netlist: (.*)" if passed else r"\*\* (?:Error|Fatal|Failure).*", log)
    return name, passed, f"{area}, {note[0] if note else 'see ' + str(folder / 'sim.log')}"


def main():
    parser = argparse.ArgumentParser(description="Post-fit netlist simulation.")
    parser.add_argument("names", nargs="*", metavar="VARIANT")
    parser.add_argument("--seed", type=int, default=20263, help="seed of the random program")
    args = parser.parse_args()
    names = list(dict.fromkeys(args.names or ["logic", "rf_sync"]))
    for name in names:   # all names first, so that a typo stops before any work
        compare.variants.edits(name)
    bad = 0
    with ThreadPoolExecutor(4) as pool:
        for name, ok, note in pool.map(check, [(n, args.seed) for n in names]):
            print(f"{'PASS  ' if ok else 'FAILED'} {name:22} {note}", flush=True)
            bad += not ok
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
