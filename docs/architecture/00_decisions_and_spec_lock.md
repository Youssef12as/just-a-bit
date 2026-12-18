# 00 — Locked Architecture Decisions & Specification Lock (Single Source of Truth)

> **Project:** CMPS 301 (Fall 2026) — 32-Bit 6-Stage Pipelined Von-Neumann RISC Processor  
> **Target Device:** Intel Cyclone V FPGA (`5CSEMA5F31C6`) — Quartus Prime Lite 16.1  
> **Status:** **FROZEN & LOCKED** — Single authoritative reference for Phase 1 Report, Draw.io schematic updates, and Phase 2 VHDL RTL (Codex).  
> **Primary PDF Reference:** `Architecture_Project_F26.pdf`

---

## 1. Purpose & Non-Negotiable Scope Rule

This document series (`00_` through `05_`) supersedes all earlier drafts (`Member1–4_*.md`, old `Opcode_and_Control_Signals.*`, and `Phase1_Report 1.docx` inconsistencies).  
**No hardware block, extra pipeline register, extra multiplexer, or conflicting bit-width may be added outside these locked decisions.**

---

## 2. Verbatim PDF Spec Verification on `LDM` Immediate Extension

We verified `Architecture_Project_F26.pdf` line-by-line regarding `LDM Rdst, Imm`:
- **Page 2 header table:** `Imm ; Immediate Value 16 bits`
- **Page 3 instruction table (exact text):**
  > `LDM Rdst, Imm | Load immediate value (16 bit) to register Rdst | R[ Rdst ] ← Imm<15:0>`

Because `Architecture_Project_F26.pdf` does **not** explicitly contain the term *"zero-extend"* or specify bits `<31:16>` (unlike explicit bit assignments elsewhere), the locked hardware decision stands unchanged:
- **`LDM` uses shared Sign-Extension (`16 -> 32`) identically to `IADD`**, eliminating `Zero_Ext` control logic and any sign/zero-extend MUX.
- **Superseded in release 012:** `LDM` zero-extends, exactly as the quoted line says (`Imm<15:0>` into a 32-bit register), and as the TA TwoOperand case expects. `IADD` keeps sign extension. See A01 in `docs/decisions/architecture_updates.md`.

---

## 3. Master Table of Locked Architectural Decisions

| ID | Subsystem | Locked Architectural Decision | Hardware Impact / Rationale |
|:---:|:---|:---|:---|
| **L01** | **Pipeline Stages & Execution** | 6 stages: `IF -> ID -> EX1 -> EX2 -> MEM -> WB`. **Free-running back-end (`EX1 -> WB`)** — no back-end stall enables. | Stalls occur only in `IF` / `IF/ID` while injecting control-only `'0'` bubbles into `ID/EX1` (and `EX1/EX2`, `EX2/MEM` on flushes). **Maximum flush reaches `EX2/MEM`; `MEM/WB` uses synchronous reset on `RST` only (no Flush MUX).** |
| **L02** | **Internal Address Widths** | `PC`, `next_seq_pc`, `SP`, `EX2Res`, `EX1/EX2.Imm` = **12 bits** (modulo 4096 words, `4096 × 32` M10K RAM). `ID/EX1.Imm` = **16 bits**. | Reduces address register and adder widths versus 32-bit buses. Zero-extend 12→32 with constant `'0'` wires (`x"00000" & addr12`) **only** at `MemDataSel`; slice `RAM_q[11:0]` for PC redirects. |
| **L03** | **Register Field Width** | `Rdst`, `Rsrc1`, `Rsrc2` = **3 bits** across all pipeline registers (`R0`–`R7`). | Fixes the `32-bit RDST` bloat bug; saves **116 FFs** across 4 pipeline registers (`29 × 4`). |
| **L04** | **`IF/ID` Instruction Slice** | `IF/ID.Inst` stores only active **15 bits `[31:17]`** (`Opcode[31:27]`, `Rdst[26:24]`, `Rsrc1[23:21]`, `Rsrc2[20:18]`, `idx[17]`). | Bits `[16:0]` of Word 1 are unused zeros; saves **17 FFs**. |
| **L05** | **Synchronous M10K Protocol** | Single-port synchronous M10K (`RAM_q` valid 1 cycle after address). Managed by **`2-bit Mem_Owner_FF`** (`NONE`, `FETCH`, `WB_DATA`, `PC_TARGET`), `PC_Write`, `IF_ID_Write`, `Load_PC_Mem`. | **Direct `RAM_q` as `MEM/WB.ReadPort`** (no second ReadPort register), **no RAM DEMUX**, **no PC Stall MUX**, and **no 2-word assembly latch** (hold Word 1 in `IF/ID` and latch Word 1 + `RAM_q[15:0]` together into `ID/EX1` on Word 2 arrival). |
| **L06** | **Default Memory Address** | Default (`0` / Flush-Safe) value on `Memory.Address` MUX chain is **`PC`**. | Any flushed `'0'` or non-memory instruction in `MEM` automatically leaves `Memory.Address = PC` for instruction fetching. |
| **L07** | **Stack Pointer Control** | Flush-safe **2-bit control**: `SP_En` (`0 = Hold`, `1 = Update`) and `Is_Pop` (`0 = Push` using `SP`, updating `SP <= SP - 1`; `1 = Pop` using `SP + 1`, updating `SP <= SP + 1`). Single 12-bit Add/Sub and **single `SP` register driver**. | All-zeros flush (`SP_En=0`) safely holds `SP`. `INT/RST FSM` stack decrement enters through this **exact same EX2 `SP` MUX**, eliminating dual drivers. |
| **L08** | **`In_Port` & `WBDataSel`** | Keep `In_Port` in **EX1** (`Is_Input` MUX on `ALU SrcB`) with **`ALU_Op = PASS_B (111)`**. `WBDataSel` remains **1-bit** (`0 = ReadPort`, `1 = ALURes`). | Preserves zero-stall forwarding for `IN -> consumer` without expanding `WBDataSel` to a 3-to-1 MUX. |
| **L09** | **`LDM` Extension** | ~~Shared Sign-Extend with `IADD`~~ **Release 012: LDM zero-extends, IADD sign-extends** (one gate on the extension bits, `imm_signed`). | Handout `R[Rdst] ← Imm<15:0>` and the TA TwoOperand case (see Section 2 note, A01). |
| **L10** | **`ALU_Op` Fixes** | `IN -> 111 (PASS_B)`, `LDD/STD -> 110 (PASS_A)`, `INC -> 000 (ADD) + Is_INC`, `LDM -> 111 (PASS_B)`, `SWAP -> 111 (Step 0) / 110 (Step 1)`. | Fixes broken `IN` and `LDD/STD` address generation (`EX2 ADD = ALURes[11:0] + Imm[11:0]`). |
| **L11** | **`IS_2WORD` vs `Is_Imm`** | `IS_2WORD` covers all 11 two-word opcodes (`0x12–0x1D`, HDU/Fetch). `Is_Imm` covers ONLY ALU immediate ops (`IADD, LDM, SHR, SHL`). | Fixes `Table 23` conflation where branches and `LDD/STD` wrongly asserted `Is_Imm = 1`. |
| **L12** | **Branches, `CALL`, `HDU` & `ALU` Flush** | `CALL` asserts `JMP = 1` (jumps to `Imm`) and pushes `header_pc + 2`. EX2 comparator computes `wrong_branching = Actual_Taken XOR Decision`. Flush MUX above EX1 ALU is `2-to-1` (control bundle vs `'0'`). | Fixes non-jumping `CALL`, prevents flushing correctly predicted taken branches, and fixes 4-to-1 Flush MUX schematic bug. |
| **L13** | **`Is_RET` vs `Is_RTI` & `CCR`** | Separate `Is_RTI` from `Is_RET`. `Shadow CCR -> CCR` restore fires **only on `RTI` when `RTI_Pending_FF = '1'` coincides with `Load_PC_Mem = '1'`** (stack pop arrival). `RET` preserves `CCR`. `RET`/`RTI` flush younger stages **up through `EX2/MEM`**. `SETC` has explicit `'1'` data path into `CCR(2)`. | Fixes `RET` corrupting flags and speculative `RTI` flag corruption; guarantees `Restore_CCR` synchronizes cleanly with the M10K stack reply. |
| **L14** | **`INT/RST FSM` & `INT` Decode** | Software `INT` decode row sets **`SP_En = 0, MemWrite = 0, MemRead = 0, Shadow_EN = 0`**, asserting only `SWINT = 1`. `INT/RST FSM` separates Cycle 1 Stack Push (`MW=1, SP-1, Save CCR`) from Cycle 2 Vector Read (`MR=1`: `M[0]` RST no push, `M[1]` HWINT, `M[2+idx]` SWINT). | Prevents double stack push, vector overwrite (`M[1]/M[idx+2]`), and missed Reset vector `0x000`. |
| **L15** | **`SWAP` Micro-Op** | 2-step Decode micro-op (`SwpStep 0 -> 1`). `SwpStep` MUX selects `ID/EX1.Rdst` (`0=Rd[26:24]`, `1=Rb[20:18]`); `SwpStep = 1` carried in `ID/EX1` **blocks `EX1/EX2` ('01') forwarding on `FA`**. | Prevents `SWAP Step 0` from overwriting `SWAP Step 1`'s source operand. |
| **L16** | **Register File & `R0`** | Rising-edge synchronous write + **Internal WB-to-ID Bypass** when `WriteAddr == ReadAddr and WE = '1'`. `R0` is a **normal GPR** (included in Forwarding & HDU). | Replaces falling-edge RF clocking; keeps `R0` writable and forwardable without distortion. |
| **L17** | **Shared Barrel Shifter** | Single 32-bit **Logical Barrel Shifter** shared by `SHR`/`SHL` via bit-reversal. Reads `Imm[4:0]`; if `Imm[15:5] /= 0`, **`Result = 0` and `C = 0`**; if `Imm[15:5] = 0` and `count = 0`, **`C` is preserved**; for `count = 1..31`, `C` takes the last bit shifted out. | Replaces dual shifters with one bit-reversed barrel shifter and explicit deterministic carry handling across all 16-bit immediate shift counts. |
| **L18** | **Branch Prediction Generic** | Default compilation (`ENABLE_DYNAMIC_PREDICTOR = false`) enforces **Static Not-Taken** (`Decision = 0`) for ranking; `true` enables 2-bit Dynamic Predictor (`JZ/JN/JC` only, Cycle 2 Fetch target calculation from `RAM_q[11:0]`). | Complies strictly with PDF ranking requirement (`5 marks` static + `2 marks` bonus). |

---

## 4. Canonical Signal Naming Dictionary

All 6 documents, Draw.io schematic labels, `Phase1_Report`, and VHDL entities use these exact names:

| Domain | Canonical Signal Names | Width |
|:---|:---|---:|
| **Fetch / Memory Owner** | `Mem_Owner_FF` (`OWNER_NONE`, `OWNER_FETCH`, `OWNER_WB_DATA`, `OWNER_PC_TARGET`), `PC_Write`, `IF_ID_Write`, `Load_PC_Mem`, `RAM_Addr[11:0]`, `RAM_WE`, `RAM_q[31:0]` | 2b / 1b / 12b / 32b |
| **Control Unit -> HDU/FSM** | `IS_2WORD`, `Is_HLT`, `Is_Cond_Br`, `Uses_Ra`, `Uses_Rb`, `IS_SWP`, `SWINT`, `SwpStep` | 1b each |
| **EX1 Control Bundle** | `ALU_Op[2:0]`, `Is_INC`, `Is_Imm`, `Is_Input`, `EN_ZN`, `EN_C`, `SetC`, `SwpStep` *(merged 1b `EN_ZN`)* | 10b |
| **EX2 Control Bundle** | `JMP`, `Br_JZ`, `Br_JN`, `Br_JC`, `Is_Pop`, `Decision` *(shares `MEM_Ctrl.Is_Stack_Op` as `SP_En`)* | 6b |
| **MEM Control Bundle** | `MemRead`, `MemWrite`, `Is_Stack_Op` *(= `SP_En`)*, `MemDataSel`, `Is_RET`, `Is_RTI` | 6b |
| **WB Control Bundle** | `RegWrite`, `WBDataSel` (`0=ReadPort, 1=ALURes`), `Out_EN` | 3b |
| **Hazard / Branch / FSM** | `FA[1:0]`, `FB[1:0]`, `Actual_Taken`, `wrong_branching`, `Correction_Sel`, `Clear_Z/N/C`, `FSM_Save_CCR`, `Restore_CCR`, `RTI_Pending_FF`, `FSM_Reset_Flush`, `FSM_Hold_Front`, `FSM_SP_Req`, `Mem_OP` | 2b / 1b |

---

## 5. Companion Document Index

1. **`01_isa_and_control_unit.md`** — Instruction formats, Assembler mapping, ALU codes, Complete Locked Control Signals Truth Table (`0x00–0x1F` + `FLUSH`), verified Boolean equations, and `Control_Unit.vhd` reference.
2. **`02_datapath_and_pipeline_registers.md`** — 6-stage hardware datapath details, RF, ALU + Barrel Shifter, CCR/Shadow CCR, 12-bit SP/EX2 Adder, and exact bit-slice tables for all 5 pipeline registers (`28 + 126 + 106 + 112 + 38 = 410` pipeline storage bits vs `724` prior).
3. **`03_hazards_forwarding_and_branch.md`** — Forwarding Unit (`SWAP Step 1` & `R0`), HDU (`Load-Use`, `2-Word`, `SWAP`), flush-priority tree, and Static/2-bit Dynamic Branch Prediction logic.
4. **`04_memory_arbiter_and_interrupts.md`** — `Mem_Owner_FF` synchronous RAM timing diagrams, `MemAddr` PC-default chain, `INT/RST FSM` state machine, and cycle-accurate `RESET`, `HWINT`, `SWINT`, `CALL`, `RET`, `RTI` traces.
5. **`05_verification_and_alm.md`** — Complete diff list against `Control_Unit_Detailed_Design.docx` and `Phase1_Report 1.docx`, ModelSim corner-case verification suite, and Cyclone V FF/M10K ranking budget.
