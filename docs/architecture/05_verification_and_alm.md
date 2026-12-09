# 05 — Diff Audit, Verification Checklist & Cyclone V ALM Budget

> **Reference Lock:** `00_decisions_and_spec_lock.md`  
> **Course Evaluation Target:** `Architecture_Project_F26.pdf` (12 marks Instructions + 5 marks Resource Utilization Ranking + 3 marks Hazards + 2 marks Dynamic Branch Prediction Bonus).

---

## 1. Exact Diff Checklist Against Prior Drafts (What Changed & Why)

### 1.1 Differences Inside Earlier `final/Control_Unit_Detailed_Design.docx` (Do Not Copy Conflicts)
1. **`In_Port` Stage & `WBDataSel` Width:** Earlier `.docx` moved `In_Port` to `WB` with 2-bit `WBDataSel[1:0]` and set `IN ALU_Op = '—'`. **Locked decision keeps `In_Port` in `EX1` (`Is_Input = 1`) with `ALU_Op = 111 (PASS_B)` and 1-bit `WBDataSel` (`0=ReadPort, 1=ALURes`)**.
2. **`LDM` Extension:** Earlier `.docx` added `Zero_Ext` (`ZEx`). **Locked decision removes `Zero_Ext`**; `LDM` uses shared Sign-Extend with `IADD` (verified against `Architecture_Project_F26.pdf` p. 3: only writes `Imm<15:0>`, no explicit zero-extend requirement).
3. **`SP` Control Signals (`SP_En` + `Is_Pop`):** Earlier `.docx` named the pin `Push_Pop` (`1=Push, 0=Pop`) driving 2-bit `SP_Stat`. **Locked decision standardizes `SP_En` (`0=Hold, 1=Update`) and `Is_Pop` (`0=Push at SP & SP-1, 1=Pop at SP+1`)** with single 12-bit Add/Sub and single `SP` driver.
4. **`INT` Decode Row:** Earlier `.docx` set `MW=1, SP_En=1, MDS=1` in Decode. **Locked decision sets `SP_En=0, MemWrite=0, Shadow_EN=0` in `INT`'s Decode row**, driving only `SWINT=1` to `INT/RST FSM`.
5. **Back-End Free-Running & `Mem_Owner_FF`:** Earlier `.docx` assumed stall enables on `EX1/EX2`, `EX2/MEM`, `MEM/WB` and kept `MEM/WB.ReadPort`. **Locked decision specifies free-running back-end (`EX1 -> WB`), `2-bit Mem_Owner_FF` (`NONE, FETCH, WB_DATA, PC_TARGET`), direct `RAM_q` as `MEM/WB.ReadPort`, and no Word-2 assembly latch**.
6. **RF & Shifter & EX2 Branch Comparator:** Added explicit Rising-Edge RF + Internal WB-to-ID Bypass, single bit-reversed Logical Barrel Shifter (`Imm[15:5]/=0 -> 0`, `C` held at `count=0`), and `wrong_branching = Actual_Taken XOR Decision`.

### 1.2 Mandatory Fixes for `Phase1_Report 1.docx` & Draw.io (`Figure 1` / `Figure 2`)
1. Replace `32-bit` `RDST` with `3-bit`; shrink `IF/ID.Inst` to `15-bit [31:17]`, internal addresses (`PC, SP, EX2Res, EX1/EX2.Imm`) to `12-bit`, `ID/EX1.Imm` to `16-bit`, merge `EN_ZN`, share `Is_Stack_Op = SP_En`, and remove `MEM/WB` `ReadPort` FFs (`724 FFs -> 410 FFs`); keep `MEM/WB` reset on `RST` only (no Flush MUX).
2. Fix corrupted Table 23 (`Section 3.6`): fix inverted `SP_Stat` / `push/pop` across almost every row -> replace with locked `SP_En` + `Is_Pop`; give `CALL` `JMP = 1`; separate `Is_Imm` from `IS_2WORD`; add missing `ALU_Op[2:0]` (`IN=111`, `LDD/STD=110`); separate `Is_RET` from `Is_RTI`; zero `SP_En/MW/Shadow_EN` on `INT`.
3. Fix Draw.io wiring (`Figure 1` & `Figure 2`): add `XOR` between `Actual_Taken` & `Decision`; wire `SwapStep` into `Forwarding Unit` (`FA`); fix 4-to-1 Flush MUX above ALU to 2-to-1; default `MemAddr = PC`; separate `Is_RTI` (`RTI_Pending_FF`) from `Is_RET` into `CCR` MUX; add explicit `'1'` data path for `SETC`; remove second direct `SP` driver from `FSM` and add `0x000` Reset vector + 2-cycle Push/Vector split (`FSM_Reset_Flush` vs `FSM_Hold_Front`).
4. Resolve report internal contradictions: unify `EX1/EX2/MEM/WB` control bit counts across Tables 8, 10, 11, 20, 21, 23; restore missing section `3.2`; add `ENABLE_DYNAMIC_PREDICTOR` generic toggle; add Control/HDU/FSM logic equations.

---

## 2. Critical Verification Test Matrix (Phase 2 Simulation Targets)

| Category | Test Scenario | Pass Condition |
|:---|:---|:---|
| **Data & RF** | Back-to-back ALU writing `R0`, 1-gap, 2-gap, Distance-4 WB-to-ID; **`ADD R1 -> STD R1, 0(R2)`** | Correct `FA/FB` `"01"/"10"/"11"`, RF bypass, `RB` store-data forwarded; `R0` never zeroed |
| **Load-Use** | `LDD -> ADD` (0-gap, 1-gap, 2-gap); `POP -> ADD`; `LDD -> IADD` (2-word); **`RET/RTI` before R0 read** | 2 / 1 / 0 stall cycles; `Word 2 Imm` preserved from `RAM_q`; **`RET/RTI` (`RegWrite=0`) triggers 0 load-use stalls** |
| **SWAP** | `ADD R1 -> SWAP R1, R2 -> ADD R3, R1, R2`; **`SWAP R2, R2`** (same-register swap) | Step 0 (`R1<-R2`), Step 1 (`R2<-old R1`), `FA` blocks `EX1/EX2` on Step 1; `SWAP R2, R2` preserves `R2` |
| **Shifter & Flags** | **`SHL/SHR` at `Imm = 0, 5, 31, 32, 33`**; `SETC`, `NOT`, `AND` | `Imm=0` holds `C`; `1..31` captures last bit out; **`Imm >= 32` (`32, 33`) forces `Result = 0, C = 0`**; `NOT/AND` preserve `C`; `SETC` loads `'1'` |
| **Branches** | `JZ/JN/JC` Taken & Not-Taken (Predictor ON & OFF); **repeated branch flipping Dynamic Predictor (`header_pc(2 downto 0)`)**; `JMP`; `CALL`; **successful predicted Taken before flag write** | `Taken XOR Decision` flushes only on mismatch; repeated branch updates 2-bit counter (`NT <-> T`) identically across Cycle 2 & EX2; valid `EX1` write beats `EX2` clear on same flag bit; `CALL` pushes `header_pc + 2`; `JMP/CALL` never clear flags |
| **Stack & Calls** | `PUSH/POP`, `CALL -> RET`, nested `CALL`, **`RET` followed by speculative `PUSH` on old fall-through path** | `SP` resets to `0xFFF`; `CALL` pushes `A+2`; `RET` preserves `CCR` flags; **`SP` updates once for `RET` only (`not (EX2_MEM_Is_RET or EX2_MEM_Is_RTI)` blocks younger `EX2` stack op)** |
| **Interrupts & Reset** | `INT 0/1`, `INTR.IN` during `ADD/Branch/MEM op/2-word fetch`, `RTI`, `RESET.IN` | `M[0]`/`M[1]`/`M[2+idx]` fetched cleanly; `Shadow CCR` saved & restored via `RTI_Pending_FF` on stack reply |
| **Control (`HLT`)** | **`HLT` placed immediately after an RF-writing instruction (`ADD R1 -> HLT`)** | Front-end freezes at `HLT` while `ADD R1` finishes `EX1 -> WB` and commits `R1` before execution stops |

---

## 3. Cyclone V (`5CSEMA5F31C6`) Resource Ranking Checklist

1. **M10K Compliance:** Memory module inferred cleanly as **single-port synchronous M10K** (`logical RAM capacity = 131,072 bits` for `4096 × 32` — mandatory non-zero requirement to be ranked).
2. **Static Ranking Compilation:** Compile with `ENABLE_DYNAMIC_PREDICTOR := false` under Quartus Prime Lite 16.1 default compiler settings; record final **ALMs, Registers, and Block Memory Utilization** strictly from the **Quartus Fitter report** on that Static build.
3. **Locked Area & Register Reductions (Exact Storage Counts + Qualitative ALM Impact):**
   - **Exact Pipeline Storage Bits: `410 pipeline storage bits` (`28 + 126 + 106 + 112 + 38`)** vs `724` prior bits (**`-314 bits` = `43.4%` reduction** via 12-bit addresses, 3-bit `Rdst`, 15-bit `IF/ID.Inst`, merged `EN_ZN`, shared `SP_En`/`Is_Stack_Op`, and direct `RAM_q` ReadPort).
   - **Register File (2R1W) & Forwarding Cost Reduction:** Decode 2-step `SWAP` preserves a 1-write-port Register File and keeps Forwarding MUXes at 4-to-1 instead of expanding ports/MUX widths.
   - **Single Bit-Reversed Barrel Shifter:** One 32-bit right-shifter shared by `SHR` and `SHL` avoids duplicating 32-bit barrel shifter combinational networks.
   - **12-Bit Address Arithmetic:** `PC`, `SP`, unified `SP` Add/Sub, and `EX2` Effective Address Adder all operate at 12-bit width (`mod 4096`) instead of 32-bit width.
   - **Compact Pure-Combinational Control Unit:** Minimal Quine-McCluskey equations on 5 opcode inputs map directly onto Cyclone V 6-LUTs with zero latches (exact ALMs, Registers, and Block Memory totals to be recorded from Quartus Fitter report after synthesis).
