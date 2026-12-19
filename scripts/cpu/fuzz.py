#!/usr/bin/env python3
"""Randomized differential testing of the CPU against isa_ref.py (Phase 2D audit).

    python scripts/cpu/fuzz.py [--seeds 1-40] [--blocks 60] [--profile optimized]
                               [--predictor dynamic|static|both] [--minimize] [--generate-only]

Each seed gives one deterministic program (xorshift32, as P9). It is
assembled, run on the chosen build through run_suite.run_case and checked
there against the independent ISA model: OUT sequence, RAM writes, every
register write in order, final registers, SP, CCR, pushes, returns, halt, and
in dynamic mode every branch event replayed from the predictor. Hardware
interrupts are raised with HW_ON_ISSUE_NEXTPC at labelled points, and the model
takes them after the same instruction (ref_hw_after).

What the programs combine (one block = a few instructions; see gen_block):
  * RAW, WAW and load-use chains, a load feeding a flag producer and a branch;
  * SWAP (also of a register with itself) followed by readers of both registers;
  * PUSH/POP pairs and their users, CALL/RET, INT 0/1 with RTI;
  * forward conditional branches after one or two back-to-back flag producers,
    branch right behind branch, and skipped regions that hold STD, PUSH, OUT,
    SETC, SWAP, LDD, CALL and INT; HLT only in regions behind a branch that is
    always taken (SETC/JC or CMP Rx,Rx/JZ), so it runs only on a wrong path;
  * counted loops (exit by JZ, or backward JN) whose bodies load and store, so
    branch predictions and recoveries meet RAM port contention;
  * hardware interrupts on one- and two-word instructions, including JZ/JN/JC
    headers, each placed behind four plain instructions so no wrong path can
    issue it early;
  * flags read again without a new producer: a branch behind a branch (the
    first one clears its tested flag), and a branch right after CALL/RET or
    INT/RTI. Every RET and RTI is followed by dead flag-writing code, which
    runs only on the wrong path (added after fault injection showed that a
    squashed instruction writing the flags went unnoticed).

Registers: R0..R5 are random, R6 is the loop counter, R7 the data base 0x900.
Every program halts in the model; a program whose model run does not halt is
a generator error.

Outputs go to build/phase2c/fuzz/<session>/: the programs, run directories, fuzz.csv,
and for a failing seed its program kept as seed_<n>.asm and, with --minimize,
the smallest failing subset of its blocks as seed_<n>_min.asm.

Exit code 0: every run passed.
"""
from __future__ import annotations

import argparse
import csv
import pathlib
import re
import sys
from dataclasses import dataclass, field
from typing import Dict, List, Optional, Tuple

HERE = pathlib.Path(__file__).resolve().parent
ROOT = HERE.parents[1]
sys.path.insert(0, str(HERE))
sys.path.insert(0, str(ROOT / "assembler"))

import assembler  # noqa: E402
import isa_ref  # noqa: E402
import run_program  # noqa: E402
import run_suite  # noqa: E402

GEN = [f"R{i}" for i in range(6)]
TWO_WORD = {"IADD", "LDM", "SHR", "SHL", "LDD", "STD", "JZ", "JN", "JC", "JMP", "CALL"}
SHIFT_COUNTS = [0, 1, 2, 15, 31, 32, 33, 65535]
HW_ISR, INT0_ISR, INT1_ISR, DATA = 0x800, 0x840, 0x880, 0x900
MIN_PLAIN_BEFORE_HW = 4


class Rng:
    def __init__(self, seed: int) -> None:
        self.x = (seed * 0x9E3779B1 + 0x1234567) & 0xFFFFFFFF or 1

    def next(self) -> int:
        self.x = isa_ref._xorshift32(self.x)
        return self.x

    def below(self, n: int) -> int:
        return self.next() % n

    def pick(self, seq):
        return seq[self.below(len(seq))]

    def chance(self, pct: int) -> bool:
        return self.below(100) < pct


@dataclass
class Block:
    kind: str
    lines: List[str]
    hw: List[str] = field(default_factory=list)   # labels of interrupt points in this block


@dataclass
class Program:
    seed: int
    head: List[str]
    blocks: List[Block]
    tail: List[str]
    features: Dict[str, int]


def reg(r: Rng) -> str:
    return r.pick(GEN)


def flag_op(r: Rng) -> str:
    k = r.below(9)
    d, a, b = reg(r), reg(r), reg(r)
    return [f"CMP {a}, {b}", f"ADD {d}, {a}, {b}", f"SUB {d}, {a}, {b}", f"AND {d}, {a}, {b}",
            f"NOT {d}", f"INC {d}", f"IADD {d}, {a}, {r.below(8192) - 4096}",
            f"SHL {d}, {r.pick(SHIFT_COUNTS)}", f"SHR {d}, {r.pick(SHIFT_COUNTS)}"][k]


def plain_op(r: Rng) -> str:
    k = r.below(6)
    d, a = reg(r), reg(r)
    if k == 0:
        return f"MOV {d}, {a}"
    if k == 1:
        return f"LDM {d}, {r.below(65536) - 32768}"
    if k == 2:
        return "SETC"
    if k == 3:
        return "NOP"
    return flag_op(r)


def nonflag_op(r: Rng) -> str:
    """An instruction that leaves the flags alone."""
    return r.pick([f"MOV {reg(r)}, {reg(r)}", f"LDM {reg(r)}, {r.below(65536) - 32768}", "NOP",
                   f"OUT {reg(r)}", f"LDD {reg(r)}, {r.below(16)}(R7)"])


def dead_after_return(r: Rng) -> List[str]:
    """Code behind RET or RTI: never executed, only fetched on the wrong path."""
    return [flag_op(r), nonflag_op(r)]


class Gen:
    def __init__(self, seed: int, n_blocks: int) -> None:
        self.r = Rng(seed)
        self.seed = seed
        self.n_blocks = n_blocks
        self.lbl = 0
        self.hw_count = 0
        self.n_subs = 1 + self.r.below(3)
        self.f: Dict[str, int] = {}

    def label(self, stem: str) -> str:
        self.lbl += 1
        return f"{stem}{self.lbl}"

    def feat(self, name: str) -> None:
        self.f[name] = self.f.get(name, 0) + 1

    # Instructions that may sit in a region a taken branch skips.
    def skip_op(self, allow_hlt: bool) -> List[str]:
        r = self.r
        k = r.below(12)
        if allow_hlt and k == 0:
            self.feat("wrong_path_hlt")
            return ["HLT"]
        if k == 1:
            self.feat("skipped_std")
            return [f"STD {reg(r)}, {r.below(16)}(R7)"]
        if k == 2:
            self.feat("skipped_push")
            return [f"PUSH {reg(r)}"]
        if k == 3:
            self.feat("skipped_out")
            return [f"OUT {reg(r)}"]
        if k == 4:
            self.feat("skipped_setc")
            return ["SETC"]
        if k == 5:
            self.feat("skipped_swap")
            return [f"SWAP {reg(r)}, {reg(r)}"]
        if k == 6:
            return [f"LDD {reg(r)}, {r.below(16)}(R7)"]
        if k == 7:
            self.feat("skipped_int")
            return [f"INT {r.below(2)}"]
        if k == 8:
            self.feat("skipped_call")
            return [f"CALL sub{r.below(self.n_subs)}"]
        return [plain_op(r)]

    def fwd_branch(self, in_loop: bool) -> List[str]:
        r = self.r
        out: List[str] = []
        n_flags = 1 + r.below(2)
        if n_flags == 2:
            self.feat("back_to_back_flag_producers")
        for _ in range(n_flags):
            out.append(flag_op(r))
        lbl = self.label("f")
        out.append(f"{r.pick(['JZ', 'JN', 'JC'])} {lbl}")
        if r.chance(20):
            self.feat("branch_behind_branch")
            out.append(f"{r.pick(['JZ', 'JN', 'JC'])} {lbl}")
        for _ in range(1 + r.below(4)):
            out += self.skip_op(allow_hlt=False) if not in_loop else [plain_op(r)]
        out.append(f"{lbl}:")
        self.feat("forward_branch")
        return out

    def taken_branch(self) -> List[str]:
        """A branch that is always taken; its skipped region may hold HLT."""
        r = self.r
        lbl = self.label("t")
        a = reg(r)
        out = ["SETC", f"JC {lbl}"] if r.chance(50) else [f"CMP {a}, {a}", f"JZ {lbl}"]
        for _ in range(1 + r.below(4)):
            out += self.skip_op(allow_hlt=True)
        out.append(f"{lbl}:")
        self.feat("always_taken_branch")
        return out

    def load_use(self) -> List[str]:
        r = self.r
        a, d, x = reg(r), reg(r), reg(r)
        off = r.below(16)
        out = [f"STD {a}, {off}(R7)", f"LDD {d}, {off if r.chance(50) else r.below(16)}(R7)"]
        if r.chance(50):
            self.feat("load_use_then_branch")
            lbl = self.label("l")
            out += [f"ADD {d}, {d}, {x}", f"{r.pick(['JZ', 'JN', 'JC'])} {lbl}", plain_op(r), f"{lbl}:"]
        else:
            self.feat("load_use")
            out.append(r.pick([f"ADD {x}, {d}, {x}", f"OUT {d}", f"STD {d}, {r.below(16)}(R7)",
                               f"PUSH {d}", f"SWAP {d}, {x}"]))
        return out

    def swap_dep(self) -> List[str]:
        r = self.r
        a = reg(r)
        b = a if r.chance(15) else reg(r)
        self.feat("swap_then_dependent")
        out = [f"SWAP {a}, {b}"]
        out.append(r.pick([f"ADD {reg(r)}, {a}, {b}", f"OUT {a}", f"OUT {b}", f"SWAP {b}, {a}",
                           f"CMP {a}, {b}", f"STD {b}, {r.below(16)}(R7)", f"PUSH {a}"]))
        if out[-1].startswith("PUSH"):
            out.append(f"POP {reg(r)}")
        return out

    def stack(self) -> List[str]:
        r = self.r
        self.feat("push_pop")
        if r.chance(30):
            return [f"PUSH {reg(r)}", f"PUSH {reg(r)}", f"POP {reg(r)}", f"POP {(d := reg(r))}",
                    f"INC {d}"]
        out = [f"PUSH {reg(r)}"] + [plain_op(r) for _ in range(r.below(3))]
        d = reg(r)
        return out + [f"POP {d}", f"ADD {reg(r)}, {d}, {reg(r)}"]

    def raw(self) -> List[str]:
        r = self.r
        d = reg(r)
        self.feat("raw_chain")
        return [f"IADD {d}, {reg(r)}, {r.below(200) - 100}", f"ADD {reg(r)}, {d}, {d}",
                f"SUB {d}, {d}, {reg(r)}"]

    def loop(self) -> List[str]:
        r = self.r
        n = 2 + r.below(5)
        top, end = self.label("loop"), self.label("end")
        body: List[str] = []
        for _ in range(1 + r.below(3)):
            k = r.below(5)
            if k == 0:
                body += self.fwd_branch(in_loop=True)
            elif k == 1:
                off = r.below(16)
                body += [f"LDD {(d := reg(r))}, {off}(R7)", f"INC {d}", f"STD {d}, {off}(R7)"]
            elif k == 2:
                body += [f"PUSH {(a := reg(r))}", f"POP {reg(r)}"]
            elif k == 3:
                body += [f"CALL sub{r.below(self.n_subs)}"]
            else:
                body += [plain_op(r), f"INC {reg(r)}"]
        self.feat("loop")
        if r.chance(50):
            self.feat("loop_backward_jn")
            # LDM zero-extends: form the negative count with IADD.
            return ["LDM R6, 0", f"IADD R6, R6, {-n}", f"{top}:"] + body + ["INC R6", f"JN {top}"]
        self.feat("loop_exit_jz")
        return [f"LDM R6, {n}", f"{top}:"] + body + ["IADD R6, R6, -1", f"JZ {end}", f"JMP {top}", f"{end}:"]

    def flag_reuse(self) -> List[str]:
        """A second branch reads the flags the first one left (it may have cleared one)."""
        r = self.r
        l1, l2 = self.label("fr"), self.label("fr")
        self.feat("flags_read_after_branch")
        out = [flag_op(r), f"{r.pick(['JZ', 'JN', 'JC'])} {l1}"]
        out += [r.pick([flag_op(r), nonflag_op(r), "SETC"]) for _ in range(1 + r.below(2))]
        return out + [f"{l1}:", f"{r.pick(['JZ', 'JN', 'JC'])} {l2}", nonflag_op(r), f"{l2}:"]

    def call_then_branch(self) -> List[str]:
        r = self.r
        lbl = self.label("c")
        if r.chance(50):
            self.feat("flags_read_after_ret")
            mid = f"CALL sub{r.below(self.n_subs)}"
        else:
            self.feat("flags_read_after_rti")
            mid = f"INT {r.below(2)}"
        return [flag_op(r), mid, f"{r.pick(['JZ', 'JN', 'JC'])} {lbl}", nonflag_op(r), f"{lbl}:"]

    def hw_point(self) -> Block:
        """Four plain instructions, then the interrupt point on one instruction."""
        r = self.r
        lines = [plain_op(r) for _ in range(MIN_PLAIN_BEFORE_HW)]
        name = f"hw{self.hw_count}"
        self.hw_count += 1
        k = r.below(6)
        if k == 0:
            target = f"LDD {reg(r)}, {r.below(16)}(R7)"
        elif k == 1:
            target = f"STD {reg(r)}, {r.below(16)}(R7)"
        elif k == 2:
            target = f"LDM {reg(r)}, {r.below(65536) - 32768}"
        elif k == 3:
            lbl = self.label("h")
            lines.append(flag_op(r))
            lines += [f"{name}: {r.pick(['JZ', 'JN', 'JC'])} {lbl}", plain_op(r), f"{lbl}:"]
            self.feat("hw_on_branch")
            return Block("hw", lines, [name])
        else:
            target = plain_op(r)
        self.feat("hw_on_two_word" if target.split()[0] in TWO_WORD else "hw_on_one_word")
        lines.append(f"{name}: {target}")
        lines.append(r.pick([plain_op(r), f"LDM {reg(r)}, 7", f"IADD {reg(r)}, {reg(r)}, 1"]))
        return Block("hw", lines, [name])

    def gen_block(self) -> Block:
        r = self.r
        k = r.below(100)
        if k < 12:
            return Block("plain", [plain_op(r) for _ in range(1 + r.below(3))])
        if k < 21:
            return Block("raw", self.raw())
        if k < 32:
            return Block("load_use", self.load_use())
        if k < 39:
            return Block("swap", self.swap_dep())
        if k < 46:
            return Block("stack", self.stack())
        if k < 58:
            return Block("branch", self.fwd_branch(in_loop=False))
        if k < 62:
            return Block("taken", self.taken_branch())
        if k < 69:
            return Block("loop", self.loop())
        if k < 72:
            self.feat("call")
            return Block("call", [f"CALL sub{r.below(self.n_subs)}"])
        if k < 74:
            self.feat("int")
            return Block("int", [f"INT {r.below(2)}"])
        if k < 81:
            return Block("flag_reuse", self.flag_reuse())
        if k < 88:
            return Block("call_branch", self.call_then_branch())
        if k < 93 and self.hw_count < 3:
            return self.hw_point()
        return Block("out", [f"OUT {reg(r)}"])

    def program(self) -> Program:
        r = self.r
        head = [f"; scripts/cpu/fuzz.py seed={self.seed} blocks={self.n_blocks}",
                ".word 16", f".word {HW_ISR}", f".word {INT0_ISR}", f".word {INT1_ISR}", "", ".org 16",
                f"LDM R7, {DATA}", "LDM R6, 0"]
        head += [f"LDM R{i}, {r.below(65536) - 32768}" for i in range(6)]
        blocks = [self.gen_block() for _ in range(self.n_blocks)]
        tail = [f"OUT R{i}" for i in range(7)] + ["HLT", ""]
        for s in range(self.n_subs):
            tail.append(f"sub{s}:")
            for _ in range(1 + r.below(3)):
                tail += r.pick([[plain_op(r)], [f"PUSH {reg(r)}", f"POP {reg(r)}"],
                                [f"LDD {reg(r)}, {r.below(16)}(R7)"]])
            tail += ["RET"] + dead_after_return(r) + [""]
        for org, what in ((HW_ISR, "hardware"), (INT0_ISR, "INT 0"), (INT1_ISR, "INT 1")):
            tail += [f".org {org}", f"; {what} handler"] + [plain_op(r) for _ in range(1 + r.below(3))]
            tail += [f"OUT {reg(r)}"] if org == HW_ISR else []
            tail += ["RTI"] + dead_after_return(r) + [""]
        tail.append(f".org {DATA}")
        tail += [f".word 0x{r.next():08X}" for _ in range(16)]
        return Program(self.seed, head, blocks, tail, dict(self.f))


def render(p: Program, keep: Optional[List[int]] = None) -> Tuple[str, List[str]]:
    blocks = [b for i, b in enumerate(p.blocks) if keep is None or i in keep]
    lines = list(p.head)
    hw: List[str] = []
    for b in blocks:
        lines += b.lines
        hw += b.hw
    return "\n".join(lines + p.tail) + "\n", hw


def hw_stimulus(src: str, hw: List[str]) -> Tuple[List[str], List[List]]:
    symbols, _ = assembler._pass1(src)
    stim, after = [], []
    for name in hw:
        line = next(l for l in src.splitlines() if l.startswith(f"{name}:"))
        mnem = line.split(":", 1)[1].split()[0].upper()
        pc = symbols[name]
        stim.append(f"HW_ON_ISSUE_NEXTPC {pc + (2 if mnem in TWO_WORD else 1):03X}")
        after.append([f"{pc:03X}", 1])
    return stim, after


def make_case(src: str, hw: List[str], asm_path: pathlib.Path, cid: str) -> Dict:
    asm_path.parent.mkdir(parents=True, exist_ok=True)
    asm_path.write_text(src, encoding="ascii")
    stim, after = hw_stimulus(src, hw)
    mem = asm_path.with_suffix(".mem")
    ok, msg = run_program.assemble_to_mem(asm_path, mem)
    if not ok:
        raise RuntimeError(f"{cid}: assembler: {msg}")
    res = isa_ref.simulate_image(isa_ref.read_mem_image(mem), hw_after=[(int(a, 16), n) for a, n in after])
    if not res.halted:
        raise RuntimeError(f"{cid}: generator error, the ISA model does not halt")
    return {"id": cid, "asm": asm_path.relative_to(ROOT).as_posix(), "use_isa_ref": True,
            "stimulus": stim, "ref_hw_after": after, "max_cycles": res.steps * 12 + 400,
            "_steps": res.steps}


def run(case: Dict, profile: str, predictor: str, work_root: pathlib.Path, vsim: str
        ) -> Tuple[bool, Dict[str, str], str]:
    ok, summary, log, ref_branches = run_suite.run_case(
        case, alu_tag="logic", alu_path=run_program.resolve_alu_source("logic"),
        top_path=run_program.DEFAULT_TOP,
        vsim_exe=vsim, work_root=work_root, profile=profile, predictor=predictor)
    if ok:
        trace = pathlib.Path(summary.get("run_dir", "")) / "cpu_events.log"
        errors = run_suite.check_bp_events(run_suite.extract_bp_events(trace), summary,
                                           predictor == "dynamic", ref_branches)
        if errors:
            ok = False
            log += "\nBRANCH CHECK FAILED: " + "; ".join(errors)
    return ok, summary, log


TOOL_TROUBLE = re.compile(r"\((?:vcom|vlog)-\d+\)|CPU_RUN_ERR: compile|FAIL compile:|Traceback|LAUNCH_ERROR")


def minimize(p: Program, profile: str, predictor: str, out: pathlib.Path, vsim: str) -> List[int]:
    """Greedy chunk removal: keep a removal while the run still fails (not by tool trouble)."""
    keep = list(range(len(p.blocks)))
    trial = 0

    def fails(subset: List[int]) -> bool:
        nonlocal trial
        trial += 1
        src, hw = render(p, subset)
        try:
            case = make_case(src, hw, out / f"min_{trial}.asm", f"min{p.seed}_{trial}")
        except (RuntimeError, KeyError):
            return False
        ok, _, log = run(case, profile, predictor, out / "runs", vsim)
        return not ok and not TOOL_TROUBLE.search(log)

    chunk = max(1, len(keep) // 2)
    while chunk >= 1:
        i = 0
        while i < len(keep):
            cand = keep[:i] + keep[i + chunk:]
            if cand and fails(cand):
                keep = cand
            else:
                i += chunk
        chunk //= 2
    return keep


def parse_seeds(text: str) -> List[int]:
    seeds: List[int] = []
    for part in text.split(","):
        a, _, b = part.partition("-")
        seeds += list(range(int(a), int(b or a) + 1))
    return seeds


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--seeds", default="1-40")
    ap.add_argument("--blocks", type=int, default=60)
    ap.add_argument("--profile", choices=sorted(run_program.PROFILES), default="optimized")
    ap.add_argument("--predictor", choices=["static", "dynamic", "both"], default="dynamic")
    ap.add_argument("--minimize", action="store_true", help="shrink each failing program")
    ap.add_argument("--generate-only", action="store_true", help="write the programs and model results only")
    ap.add_argument("--vsim", default=None)
    args = ap.parse_args()

    session = run_program.allocate_fresh_run_dir(run_program.DEDICATED_OUTPUT_ROOT / "fuzz", "session")
    vsim = "" if args.generate_only else run_program.find_vsim(args.vsim)
    preds = ["static", "dynamic"] if args.predictor == "both" else [args.predictor]
    print(f"SESSION   : {session}")
    print(f"REVISION  : {run_suite.git_revision()}")
    print(f"BUILD     : profile={args.profile} predictor={','.join(preds)} blocks={args.blocks}")
    rows: List[Dict[str, str]] = []
    totals: Dict[str, int] = {}
    failures: List[str] = []
    for seed in parse_seeds(args.seeds):
        p = Gen(seed, args.blocks).program()
        for k, v in p.features.items():
            totals[k] = totals.get(k, 0) + v
        src, hw = render(p)
        case = make_case(src, hw, session / f"seed_{seed}" / "fuzz.asm", f"fuzz_{seed}")
        if args.generate_only:
            print(f"  seed {seed:<5} model steps={case['_steps']:<5} hw={len(hw)}")
            continue
        for pred in preds:
            ok, s, log = run(case, args.profile, pred, session / "runs", vsim)
            status = "PASS" if ok else ("TOOL_ERROR" if TOOL_TROUBLE.search(log) else "FAIL")
            rows.append({"seed": str(seed), "profile": args.profile, "mode": pred, "status": status,
                         "model_steps": str(case["_steps"]), "cycles": s.get("halt_cycles", ""),
                         "retired": s.get("retired", ""), "conditional": s.get("cond", ""),
                         "misses": s.get("misses", ""), "hw_interrupts": str(len(hw)),
                         "load_stalls": s.get("load_stalls", ""), "run_dir": s.get("run_dir", "")})
            print(f"  seed {seed:<5} {pred:<8} {status:<10} steps={case['_steps']:<5} "
                  f"cyc={s.get('halt_cycles', '?'):<5} cond={s.get('cond', '?'):<4} "
                  f"miss={s.get('misses', '?'):<4} hw={len(hw)} stalls={s.get('load_stalls', '?')}")
            if not ok:
                failures.append(f"seed {seed} {pred}: {status}")
                keep_dir = session / "failures"
                keep_dir.mkdir(exist_ok=True)
                (keep_dir / f"seed_{seed}.asm").write_text(src, encoding="ascii")
                (keep_dir / f"seed_{seed}_{pred}.log").write_text(log, encoding="utf-8")
                print("    " + "\n    ".join(l for l in log.splitlines() if "FAIL" in l or "ERROR" in l
                                            or "mismatch" in l.lower()
                                            or run_suite.RTL_ASSERTION.search(l))[:2000])
                if args.minimize and status == "FAIL":
                    keep = minimize(p, args.profile, pred, keep_dir / f"min_{seed}", vsim)
                    msrc, _ = render(p, keep)
                    (keep_dir / f"seed_{seed}_min.asm").write_text(msrc, encoding="ascii")
                    print(f"    minimized to {len(keep)} of {len(p.blocks)} blocks: "
                          f"{keep_dir / f'seed_{seed}_min.asm'}")
    print("FEATURES  : " + ", ".join(f"{k}={v}" for k, v in sorted(totals.items())))
    if rows:
        with (session / "fuzz.csv").open("w", newline="") as f:
            w = csv.DictWriter(f, fieldnames=list(rows[0]))
            w.writeheader()
            w.writerows(rows)
        print(f"CSV       : {session / 'fuzz.csv'}")
    n_pass = sum(r["status"] == "PASS" for r in rows)
    print(f"FUZZ RESULT: {'PASS' if rows and not failures else ('GENERATED' if args.generate_only else 'FAIL')} "
          f"({n_pass}/{len(rows)} runs passed)")
    for f_ in failures:
        print(f"  FAILED {f_}")
    return 0 if (args.generate_only or (rows and not failures)) else 1


if __name__ == "__main__":
    sys.exit(main())
