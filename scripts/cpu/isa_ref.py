#!/usr/bin/env python3
"""Independent golden ISA simulator and deterministic P9 program generator.

Implements the CMPS 301 32-bit ISA directly from:
  - docs/architecture/01_isa_and_control_unit.md
  - docs/decisions/architecture_updates.md (A01-A08)
  - docs/phases/02C/README.md & verification.md

Does not read or call any VHDL RTL. Used to compute independent expected
events (OUTs, MEM_WRs, final initialized registers, SP, CCR) for P9 seeded
mixed programs and cross-checks.

TA release semantics (docs/reports/012-ta-release.md):
  - Reset clears R0..R7 (and CCR); a register read before any write is 0.
  - LDM loads Imm<15:0> zero-extended (handout p.3, TA TwoOperand case).
    IADD still adds the sign-extended immediate.
"""

from __future__ import annotations

import pathlib
from dataclasses import dataclass, field
from typing import Dict, List, Optional, Tuple

MASK32 = 0xFFFFFFFF
MASK16 = 0xFFFF
MASK12 = 0xFFF

# Opcodes (5-bit, bits 31..27 of Word 1)
OPC_NOP = 0x00
OPC_HLT = 0x01
OPC_SETC = 0x02
OPC_NOT = 0x03
OPC_INC = 0x04
OPC_IN = 0x05
OPC_OUT = 0x06
OPC_MOV = 0x07
OPC_ADD = 0x08
OPC_SUB = 0x09
OPC_AND = 0x0A
OPC_CMP = 0x0B
OPC_SWAP = 0x0C
OPC_PUSH = 0x0D
OPC_POP = 0x0E
OPC_RET = 0x0F
OPC_RTI = 0x10
OPC_INT = 0x11
OPC_IADD = 0x12
OPC_LDM = 0x13
OPC_SHR = 0x14
OPC_SHL = 0x15
OPC_LDD = 0x16
OPC_STD = 0x17
OPC_JZ = 0x18
OPC_JN = 0x19
OPC_JC = 0x1A
OPC_RSVD_1B = 0x1B
OPC_JMP = 0x1C
OPC_CALL = 0x1D
OPC_RSVD_1E = 0x1E
OPC_RSVD_1F = 0x1F

TWO_WORD_OPS = {
    OPC_IADD, OPC_LDM, OPC_SHR, OPC_SHL, OPC_LDD, OPC_STD,
    OPC_JZ, OPC_JN, OPC_JC, OPC_JMP, OPC_CALL,
}


def sext16(val16: int) -> int:
    v = val16 & MASK16
    if v & 0x8000:
        return (v | 0xFFFF0000) & MASK32
    return v


def read_mem_image(path: pathlib.Path) -> List[int]:
    lines = path.read_text(encoding="ascii").splitlines()
    if len(lines) != 4096:
        raise ValueError(f"{path}: expected 4096 lines, got {len(lines)}")
    words: List[int] = []
    for idx, line in enumerate(lines, start=1):
        if len(line) != 8 or any(c not in "0123456789ABCDEF" for c in line):
            raise ValueError(f"{path}:{idx}: invalid 8-hex-digit word '{line}'")
        words.append(int(line, 16))
    return words


@dataclass
class SimResult:
    halted: bool
    steps: int
    regs: Dict[int, int]
    sp: int
    ccr_cnz: str
    outs: List[int] = field(default_factory=list)
    mem_writes: List[Tuple[int, int]] = field(default_factory=list)
    wb_writes: List[Tuple[int, int]] = field(default_factory=list)
    pushes: int = 0
    rtis: int = 0
    rets: int = 0
    redirects: int = 0
    op_counts: Dict[int, int] = field(default_factory=dict)
    # Phase 2D: every executed JZ/JN/JC in program order, as (header PC, taken).
    branches: List[Tuple[int, int]] = field(default_factory=list)


def simulate_image(
    words: List[int],
    in_values: Optional[List[int]] = None,
    max_steps: int = 10000,
    hw_after: Optional[List[Tuple[int, int]]] = None,
) -> SimResult:
    """Execute a 4096-word image sequentially under the locked ISA spec.

    hw_after lists (pc, n): right after the n-th execution of the instruction
    at pc, a hardware interrupt is taken like INT but through M[1]: the next
    PC is pushed, the flags are saved for RTI, SP decrements. Use it for a
    program whose stimulus raises INTR.IN while that instruction issues; the
    processor then completes it and enters the ISR before its successor."""
    hw_points = {(p & MASK12, k) for p, k in (hw_after or [])}
    exec_counts: Dict[int, int] = {}
    mem = list(words)
    regs: Dict[int, int] = {}
    sp = 0xFFF
    z = 0
    n = 0
    c = 0
    sh_z = 0
    sh_n = 0
    sh_c = 0
    pc = mem[0] & MASK12
    in_seq = list(in_values or [])
    in_idx = 0

    outs: List[int] = []
    mem_writes: List[Tuple[int, int]] = []
    wb_writes: List[Tuple[int, int]] = []
    pushes = 0
    rtis = 0
    rets = 0
    redirects = 0
    op_counts: Dict[int, int] = {}
    branches: List[Tuple[int, int]] = []
    halted = False
    steps = 0

    def read_reg(r: int) -> int:
        # Reset clears every register: an unwritten register reads 0.
        return regs.get(r, 0)

    def write_reg(r: int, val: int) -> None:
        v = val & MASK32
        regs[r] = v
        wb_writes.append((r, v))

    def set_zn(val: int) -> None:
        nonlocal z, n
        v = val & MASK32
        z = 1 if v == 0 else 0
        n = 1 if (v & 0x80000000) != 0 else 0

    while steps < max_steps:
        this_pc = pc
        exec_counts[this_pc] = exec_counts.get(this_pc, 0) + 1
        w1 = mem[pc]
        op = (w1 >> 27) & 0x1F
        rd = (w1 >> 24) & 0x7
        ra = (w1 >> 21) & 0x7
        rb = (w1 >> 18) & 0x7
        idx = (w1 >> 17) & 0x1
        op_counts[op] = op_counts.get(op, 0) + 1

        imm16 = mem[(pc + 1) & MASK12] & MASK16 if op in TWO_WORD_OPS else 0
        next_pc = (pc + (2 if op in TWO_WORD_OPS else 1)) & MASK12
        steps += 1

        if op == OPC_NOP or op in (OPC_RSVD_1B, OPC_RSVD_1E, OPC_RSVD_1F):
            pc = next_pc
        elif op == OPC_HLT:
            halted = True
            break
        elif op == OPC_SETC:
            c = 1
            pc = next_pc
        elif op == OPC_NOT:
            res = (~read_reg(ra)) & MASK32
            write_reg(rd, res)
            set_zn(res)
            pc = next_pc
        elif op == OPC_INC:
            s = read_reg(ra) + 1
            res = s & MASK32
            write_reg(rd, res)
            set_zn(res)
            c = 1 if (s >> 32) & 1 else 0
            pc = next_pc
        elif op == OPC_IN:
            val = in_seq[in_idx] & MASK32 if in_idx < len(in_seq) else 0
            in_idx += 1
            write_reg(rd, val)
            pc = next_pc
        elif op == OPC_OUT:
            outs.append(read_reg(ra))
            pc = next_pc
        elif op == OPC_MOV:
            write_reg(rd, read_reg(ra))
            pc = next_pc
        elif op == OPC_ADD:
            s = read_reg(ra) + read_reg(rb)
            res = s & MASK32
            write_reg(rd, res)
            set_zn(res)
            c = 1 if (s >> 32) & 1 else 0
            pc = next_pc
        elif op == OPC_SUB:
            a_v = read_reg(ra)
            b_v = read_reg(rb)
            res = (a_v - b_v) & MASK32
            write_reg(rd, res)
            set_zn(res)
            c = 1 if a_v >= b_v else 0  # A03: unsigned no-borrow
            pc = next_pc
        elif op == OPC_AND:
            res = (read_reg(ra) & read_reg(rb)) & MASK32
            write_reg(rd, res)
            set_zn(res)
            pc = next_pc
        elif op == OPC_CMP:
            a_v = read_reg(ra)
            b_v = read_reg(rb)
            res = (a_v - b_v) & MASK32
            set_zn(res)
            c = 1 if a_v >= b_v else 0
            pc = next_pc
        elif op == OPC_SWAP:
            a_v = read_reg(ra)
            b_v = read_reg(rb)
            write_reg(rd, b_v)
            write_reg(rb, a_v)
            pc = next_pc
        elif op == OPC_PUSH:
            val = read_reg(rb)
            mem[sp] = val
            mem_writes.append((sp, val))
            sp = (sp - 1) & MASK12
            pc = next_pc
        elif op == OPC_POP:
            sp = (sp + 1) & MASK12
            write_reg(rd, mem[sp])
            pc = next_pc
        elif op == OPC_RET:
            sp = (sp + 1) & MASK12
            pc = mem[sp] & MASK12
            rets += 1
        elif op == OPC_RTI:
            sp = (sp + 1) & MASK12
            pc = mem[sp] & MASK12
            z, n, c = sh_z, sh_n, sh_c
            rtis += 1
        elif op == OPC_INT:
            mem[sp] = next_pc
            mem_writes.append((sp, next_pc))
            sp = (sp - 1) & MASK12
            sh_z, sh_n, sh_c = z, n, c
            pushes += 1
            pc = mem[2 + idx] & MASK12
        elif op == OPC_IADD:
            s = read_reg(ra) + sext16(imm16)
            res = s & MASK32
            write_reg(rd, res)
            set_zn(res)
            c = 1 if (s >> 32) & 1 else 0
            pc = next_pc
        elif op == OPC_LDM:
            write_reg(rd, imm16 & MASK16)   # zero-extended
            pc = next_pc
        elif op == OPC_SHR:
            a_v = read_reg(ra)
            if (imm16 >> 5) != 0:
                res = 0
                c = 0
            elif (imm16 & 0x1F) == 0:
                res = a_v
            else:
                cnt = imm16 & 0x1F
                c = (a_v >> (cnt - 1)) & 1
                res = (a_v >> cnt) & MASK32
            write_reg(rd, res)
            set_zn(res)
            pc = next_pc
        elif op == OPC_SHL:
            a_v = read_reg(ra)
            if (imm16 >> 5) != 0:
                res = 0
                c = 0
            elif (imm16 & 0x1F) == 0:
                res = a_v
            else:
                cnt = imm16 & 0x1F
                c = (a_v >> (32 - cnt)) & 1
                res = (a_v << cnt) & MASK32
            write_reg(rd, res)
            set_zn(res)
            pc = next_pc
        elif op == OPC_LDD:
            ea = (read_reg(ra) + (imm16 & MASK12)) & MASK12
            write_reg(rd, mem[ea])
            pc = next_pc
        elif op == OPC_STD:
            ea = (read_reg(ra) + (imm16 & MASK12)) & MASK12
            val = read_reg(rb)
            mem[ea] = val
            mem_writes.append((ea, val))
            pc = next_pc
        elif op == OPC_JZ:
            taken = (z == 1)
            z = 0
            branches.append((pc, 1 if taken else 0))
            if taken:
                pc = imm16 & MASK12
                redirects += 1
            else:
                pc = next_pc
        elif op == OPC_JN:
            taken = (n == 1)
            n = 0
            branches.append((pc, 1 if taken else 0))
            if taken:
                pc = imm16 & MASK12
                redirects += 1
            else:
                pc = next_pc
        elif op == OPC_JC:
            taken = (c == 1)
            c = 0
            branches.append((pc, 1 if taken else 0))
            if taken:
                pc = imm16 & MASK12
                redirects += 1
            else:
                pc = next_pc
        elif op == OPC_JMP:
            pc = imm16 & MASK12
            redirects += 1
        elif op == OPC_CALL:
            mem[sp] = next_pc
            mem_writes.append((sp, next_pc))
            sp = (sp - 1) & MASK12
            pc = imm16 & MASK12
            redirects += 1
        else:
            raise RuntimeError(f"Unhandled opcode 0x{op:02X}")

        if (this_pc, exec_counts[this_pc]) in hw_points and not halted:
            mem[sp] = pc
            mem_writes.append((sp, pc))
            sp = (sp - 1) & MASK12
            sh_z, sh_n, sh_c = z, n, c
            pushes += 1
            pc = mem[1] & MASK12

    return SimResult(
        halted=halted,
        steps=steps,
        regs=regs,
        sp=sp,
        ccr_cnz=f"{c}{n}{z}",
        outs=outs,
        mem_writes=mem_writes,
        wb_writes=wb_writes,
        pushes=pushes,
        rtis=rtis,
        rets=rets,
        redirects=redirects,
        op_counts=op_counts,
        branches=branches,
    )


BP_RESET = 0b01   # weak not taken


def bp_next(state: int, taken: int) -> int:
    """The global 2-bit predictor of the course slide (Dynamic Branch Prediction).

    11 strong taken, 10 weak taken, 01 weak not taken, 00 strong not taken.
    Taken: 00 -> 01, every other state -> 11. Not taken: 11 -> 10, every
    other state -> 00. It predicts taken in 11 and 10.
    """
    if taken:
        return 0b01 if state == 0b00 else 0b11
    return 0b10 if state == 0b11 else 0b00


def branch_events(branches: List[Tuple[int, int]], dynamic: bool) -> List[Tuple[int, int, int]]:
    """Expected (pc, pred, actual) of each conditional branch.

    Static predicts not taken. Dynamic: one global 2-bit predictor (bp_next),
    reset to 01, shared by every JZ, JN and JC whatever its address. Each
    branch trains it before the next one looks up. That is exact for the
    hardware: the only older branch not yet trained at a lookup is one
    resolving in that same cycle, and either it was mispredicted (the younger
    branch does not issue then) or its correct outcome leaves the prediction
    bit unchanged (rtl/fetch/branch_predictor.vhd).
    """
    state = BP_RESET
    events = []
    for pc, taken in branches:
        pred = (state >> 1) if dynamic else 0
        events.append((pc, pred, taken))
        state = bp_next(state, taken)
    return events


def _xorshift32(x: int) -> int:
    x &= MASK32
    if x == 0:
        x = 0xA5A55A5A
    x ^= (x << 13) & MASK32
    x ^= (x >> 17) & MASK32
    x ^= (x << 5) & MASK32
    return x & MASK32


def generate_p9_asm(seed: int, num_ops: int = 128) -> str:
    """Generate a deterministic self-contained P9 mixed assembly program.

    Initializes R0..R7 explicitly, exercises >= num_ops mixed arithmetic,
    logical, shift (including 0, 1, 31, 32, 33, 65535), load/store, stack
    PUSH/POP, SWAP, CALL/RET, INT 0/1, conditional branches, and RAW/WAW/load-
    use dependencies, outputting periodic checksums and halting cleanly.
    """
    rng = seed & MASK32
    lines: List[str] = [
        f"; Deterministic P9 mixed program (seed={seed}, ops={num_ops})",
        ".word 16",
        ".word 1600",
        ".word 1632",
        ".word 1664",
        "",
        ".org 16",
    ]

    # Reserve R7 as data base pointer (0x500 = 1280) so LDD/STD stay in 0x500..0x51F
    lines.append("LDM R7, 1280")
    for r in range(7):
        rng = _xorshift32(rng)
        imm = (rng & 0xFFFF) - 32768  # assembler range; LDM zero-extends the 16-bit pattern
        lines.append(f"LDM R{r}, {imm}")

    shift_counts = [0, 1, 5, 15, 31, 32, 33, 65535]
    lbl_id = 0
    stack_depth = 0

    for i in range(num_ops):
        rng = _xorshift32(rng)
        kind = rng % 18
        rd = (rng >> 8) % 7      # keep R7 = data base
        ra = (rng >> 11) % 7
        rb = (rng >> 14) % 7
        imm_s = ((rng >> 16) & 0x1FFF) - 4096
        off = (rng >> 20) % 16

        if kind == 0:
            lines.append(f"ADD R{rd}, R{ra}, R{rb}")
        elif kind == 1:
            lines.append(f"SUB R{rd}, R{ra}, R{rb}")
        elif kind == 2:
            lines.append(f"AND R{rd}, R{ra}, R{rb}")
        elif kind == 3:
            lines.append(f"NOT R{rd}")
        elif kind == 4:
            lines.append(f"INC R{rd}")
        elif kind == 5:
            lines.append(f"MOV R{rd}, R{ra}")
        elif kind == 6:
            lines.append(f"IADD R{rd}, R{ra}, {imm_s}")
        elif kind == 7:
            lines.append(f"SWAP R{rd}, R{rb}")
        elif kind == 8:
            cnt = shift_counts[(rng >> 24) % len(shift_counts)]
            lines.append(f"SHL R{rd}, {cnt}")
        elif kind == 9:
            cnt = shift_counts[(rng >> 24) % len(shift_counts)]
            lines.append(f"SHR R{rd}, {cnt}")
        elif kind == 10:
            lines.append(f"STD R{rb}, {off}(R7)")
            lines.append(f"LDD R{rd}, {off}(R7)")
            lines.append(f"ADD R{rd}, R{rd}, R{ra}")  # load-use dependency!
        elif kind == 11:
            lines.append(f"PUSH R{rb}")
            stack_depth += 1
        elif kind == 12 and stack_depth > 0:
            lines.append(f"POP R{rd}")
            lines.append(f"IADD R{rd}, R{rd}, 3")     # pop-use dependency!
            stack_depth -= 1
        elif kind == 13:
            lines.append(f"CMP R{ra}, R{rb}")
            lbl = f"p9_br_{lbl_id}"
            lbl_id += 1
            br_op = ["JZ", "JN", "JC"][(rng >> 26) % 3]
            lines.append(f"{br_op} {lbl}")
            lines.append(f"INC R{rd}")
            lines.append(f"{lbl}: ADD R{rd}, R{rd}, R{ra}")
        elif kind == 14:
            lines.append("SETC")
            lines.append(f"SHR R{rd}, 0")  # carry-hold check
        elif kind == 15:
            lines.append("CALL p9_sub")
        elif kind == 16 and (i % 19 == 0):
            idx = (rng >> 28) & 1
            lines.append(f"INT {idx}")
        else:
            lines.append(f"LDM R{rd}, {imm_s}")

        if (i + 1) % 24 == 0:
            lines.append(f"OUT R{rd}")

    # Balance any remaining pushes so SP returns cleanly to 0xFFF
    while stack_depth > 0:
        lines.append("POP R6")
        stack_depth -= 1

    # Output final registers R0..R6 and halt
    for r in range(7):
        lines.append(f"OUT R{r}")
    lines.append("HLT")

    # Subroutine and interrupt handlers at safe high addresses
    lines += [
        "",
        "p9_sub:",
        "INC R0",
        "ADD R0, R0, R1",
        "RET",
        "",
        ".org 1600",
        "INC R2",
        "RTI",
        "",
        ".org 1632",
        "IADD R3, R3, 5",
        "RTI",
        "",
        ".org 1664",
        "IADD R4, R4, -3",
        "RTI",
        "",
        ".org 1280",
    ]
    for d in range(16):
        rng = _xorshift32(rng)
        lines.append(f".word 0x{rng:08X}")

    return "\n".join(lines) + "\n"


def write_expect_file(res: SimResult, path: pathlib.Path) -> None:
    """Emit a tb_cpu_program.vhd EXPECT_FILE from an independent SimResult."""
    lines: List[str] = [
        "# Auto-generated by scripts/cpu/isa_ref.py (independent ISA golden reference)",
        "CHECK_OUTS",
    ]
    for v in res.outs:
        lines.append(f"OUT {v:08X}")
    lines.append("CHECK_MEM_WRS")
    for a, d in res.mem_writes:
        lines.append(f"MEM_WR {a:03X} {d:08X}")
    lines.append("CHECK_WBS")
    for rd, d in res.wb_writes:
        lines.append(f"WB {rd} {d:08X}")
    for r in sorted(res.regs.keys()):
        lines.append(f"REG {r} {res.regs[r]:08X}")
    lines.append(f"SP {res.sp:03X}")
    lines.append(f"CCR {res.ccr_cnz}")
    lines.append(f"PUSHES {res.pushes}")
    lines.append(f"RTIS {res.rtis}")
    lines.append(f"RETS {res.rets}")
    lines.append(f"REDIRECTS {res.redirects}")
    path.write_text("\n".join(lines) + "\n", encoding="ascii")
