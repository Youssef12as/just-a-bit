# 02 — Datapath Functional Blocks & Pipeline Register Bit Maps

> **Reference Lock:** `00_decisions_and_spec_lock.md`  
> **Pipeline Style:** Free-running back-end (`EX1 -> WB`); control-only bubble injection on flushes; 12-bit internal address buses (`4096` words); `3-bit` register specifiers; direct `RAM_q` as `MEM/WB.ReadPort`.

---

## 1. Functional Blocks Specification

### 1.1 Fetch Stage (`IF`)
- **`PC` (12-bit Register):** Reset initializes `PC` via `M[0]` read through `INT/RST FSM`. Updated on rising clock edge when `PC_Write = '1'`.
- **Sequential Adder (12-bit):** Computes `PC + 1` (modulo 4096, wraps cleanly at `0xFFF`).
- **Branch Prediction Unit (2-bit Dynamic Predictor or Static OFF):**
  - Controlled by top-level generic `ENABLE_DYNAMIC_PREDICTOR : boolean`.
  - When `false` (Ranking baseline): `Decision = '0'` always (Static Not-Taken).
  - When `true` (Bonus): Operates on Cycle 2 of conditional branches (`JZ/JN/JC`) using Word 1 held in `IF/ID` and target `RAM_q[11:0]` arriving on the RAM output bus. Outputs 1-bit `Decision` and redirects `PC` to `RAM_q[11:0]` if `Decision = '1'`.
- **Correction & Redirect MUX Chain:** Selects next `PC` in strict priority:
  1. `Load_PC_Mem` (`RAM_q[11:0]`, for `RET`, `RTI`, `SWINT`, `HWINT`, `RST`)
  2. `wrong_branching` (`Actual_Taken XOR Decision` from EX2: selects `Alt_PC` = `Old next_seq_pc` if falsely taken, or `Old Imm[11:0]` if falsely not-taken / `JMP` / `CALL`)
  3. `Decision` (Predicted `Taken` in Cycle 2 -> `RAM_q[11:0]`)
  4. Default `PC + 1` *(Notice: No PC Stall MUX needed — `PC_Write = '0'` naturally holds `PC`!)*.

### 1.2 Decode Stage (`ID`) & Register File
- **Register File (`8 × 32-bit`):**
  - 2 Combinational Read Ports: `ReadAddr1 = IF/ID.Inst[23:21] (Rsrc1)`, `ReadAddr2 = IF/ID.Inst[20:18] (Rsrc2)`.
  - 1 Synchronous **Rising-Edge** Write Port: `WriteAddr = MEM/WB.Rdst (3b)`, `WriteData = WB_Mux_Out (32b)`, `WE = MEM/WB.RegWrite`.
  - **Internal WB-to-ID Bypass:** When `WE = '1'` and `WriteAddr = ReadAddr_i`, the corresponding read port forwards `WriteData` combinationally (instead of falling-edge clocking). **`R0` is treated identically to `R1–R7`** (never hardwired to 0).
- **`SwapStep` FSM & Destination MUX (`1-bit` FF):**
  - `SwpStep` (`0` default): For `SWAP (0x0C)`:
    - Cycle 0 (`SwpStep = 0`): Holds `PC`/`IF/ID` 1 cycle, selects `Rdst_to_ID_EX1 = IF/ID.Rd[26:24]`, sets `ALU_Op = 111 (PASS_B)`. Toggles `SwpStep <= '1'`.
    - Cycle 1 (`SwpStep = 1`): Releases `IF/ID`, selects `Rdst_to_ID_EX1 = IF/ID.Rb[20:18]`, sets `ALU_Op = 110 (PASS_A)`, latches `ID/EX1.SwpStep <= '1'` (blocks `EX1/EX2` match on `ForwardA`). Returns `SwpStep <= '0'`.
  - **Fixed Schematic Requirement:** `Register File.Write Register` is strictly wired from **`MEM/WB.Rdst`**, NOT from `SwpStep` MUX output (which feeds `ID/EX1.Rdst` input).

### 1.3 Execute-1 Stage (`EX1`)
- **Forwarding MUXes (`FA[1:0]`, `FB[1:0]` — 32-bit 4-to-1):**
  - `00 = ID/EX1.RA/RB`, `01 = EX1/EX2.ALURes`, `10 = EX2/MEM.ALURes`, `11 = WB_Mux_Out`.
- **Shared Sign-Extender (`16 -> 32`):** Sign-extends `ID/EX1.Imm[15:0]` to 32 bits (`Imm[15]` replicated to `[31:16]`) for both `IADD` and `LDM` (zero extra control signals).
- **`ALU SrcB` Selection Chain:**
  1. `Is_Imm` MUX (`0 = Forwarded RB`, `1 = SignExt_Imm`)
  2. `Is_Input` MUX (`0 = Is_Imm output`, `1 = IN.PORT[31:0]`)
- **32-Bit ALU & Shared Logical Barrel Shifter:**
  - `ADD/SUB`: Shared 32-bit adder (`Is_INC` forces `B = x"00000000", Cin = '1'`; `SUB/CMP` inverts `B` with `Cin = '1'`).
  - **Shared 32-bit Logical Barrel Shifter (`SHR/SHL`):** Uses one 32-bit logical right-shifter with pre/post wire bit-reversal for `SHL`. Reads low 5 bits `Imm[4:0]` (`0..31`):
    - If `Imm[15:5] /= "00000000000"` (`count >= 32`): logical result is **`x"00000000"`** and **`C = '0'`** (`Z = '1', N = '0'`).
    - If `Imm[15:5] = "00000000000"` and `Imm[4:0] = "00000"` (`count = 0`): operand passes unchanged and **`C` is preserved** (held).
    - If `Imm[15:5] = "00000000000"` and `Imm[4:0] = 1..31`: shifts logically by `count`, and **`C` captures the last bit shifted out**.
  - **`PASS_A` / `PASS_B`**: Zero-overhead pass-through (`OUT/MOV/LDD/STD/SWAP-1` and `IN/LDM/SWAP-0`).
- **`CCR[2:0]` (`Z=CCR(0), N=CCR(1), C=CCR(2)`) & `Shadow_CCR[2:0]`:**
  - Per-bit priority into `CCR` (guarantees correct behavior when Dynamic Prediction succeeds with `wrong_branching = '0'`):
    1. **`Restore_CCR`** (`RTI_Pending_FF = '1'` and `Load_PC_Mem = '1'` on `RTI` stack pop reply): loads `CCR <= Shadow_CCR`.
    2. **Valid `EX1` Flag Write** (`not EX1_Flushed`: `SetC`, `EN_ZN`, `EN_C`): any bit written by the younger valid instruction in `EX1` overrides an older `EX2 Branch Clear` on that same bit.
    3. **`EX2` Branch Clear** (`Clear_Z`, `Clear_N`, `Clear_C` from taken `JZ/JN/JC` in EX2): clears the tested bit `k` (`<= '0'`) **only if `EX1` is flushed OR `EX1` does not write bit `k`**.
  - Inside `CCR`: `SetC = '1'` explicitly routes constant **`'1'`** to `CCR(2)` without touching `Z` or `N`.
  - `Shadow_CCR <= CCR` triggers only on `FSM_Save_CCR = '1'` asserted by `INT/RST FSM` during `PUSH_PC`.

### 1.4 Execute-2 Stage (`EX2`)
- **Effective Address Adder (12-bit):** `EX2Res[11:0] = EX1/EX2.ALURes[11:0] + EX1/EX2.Imm[11:0]` (computes `R[Rs1] + offset` for `LDD` and `STD`).
- **12-Bit `SP` Unit (Single Register Driver, Flush-Safe):**
  - Register `SP[11:0]` resets to **`x"FFF"` (`4095`)**.
  - Controlled by `SP_En` (`EX1/EX2.MEM_Ctrl.Is_Stack_Op and not (EX2_MEM_Is_RET or EX2_MEM_Is_RTI)`) and `Is_Pop` (`EX1/EX2.EX2_Ctrl.Is_Pop`), or overridden cleanly by `INT/RST FSM` (`FSM_SP_Req`, `FSM_Is_Pop = '0'`) entering the **same MUX** — single driver on `SP`! Gating with `not (EX2_MEM_Is_RET or EX2_MEM_Is_RTI)` blocks any flushed younger speculative `PUSH/POP/CALL` in `EX2` when `RET/RTI` is in `MEM`.
  - Shared single 12-bit Add/Sub: computes `SP + 1` when `Is_Pop = '1'`, `SP - 1` when `Is_Pop = '0'`.
  - Address output to `EX2/MEM.SP`: `SP + 1` when `Is_Pop = '1'` (Pop pre-increment), `SP` when `Is_Pop = '0'` (Push post-decrement).
  - Register next state: updated when `(EX1/EX2.MEM_Ctrl.Is_Stack_Op = '1' and EX2_MEM_Is_RET = '0' and EX2_MEM_Is_RTI = '0')` or `FSM_SP_Req = '1'`, held otherwise.
- **Branch Decision Unit (BDU):**
  - `Actual_Taken <= JMP or (Br_JZ and CCR(0)) or (Br_JN and CCR(1)) or (Br_JC and CCR(2))`
  - `wrong_branching <= Actual_Taken xor EX1/EX2.Decision` (only asserted when the branch instruction is actually valid, i.e., `JMP or Br_JZ or Br_JN or Br_JC = '1'`).
  - `Clear_Z <= Br_JZ and CCR(0)`; `Clear_N <= Br_JN and CCR(1)`; `Clear_C <= Br_JC and CCR(2)`. *(Notice `Br_JZ/JN/JC` already exclude `JMP/CALL` by `~OP2`, guaranteeing zero flag corruption.)*

### 1.5 Memory (`MEM`) & Write-Back (`WB`) Stages
- **Unified RAM (`4096 × 32-bit` M10K Synchronous Single-Port):** `Memory.Address[11:0]` defaults to **`PC`** when neither `MemRead`, `MemWrite`, nor `INT/RST FSM` claims the bus.
- **`Write port` (`MemDataSel`):** `0 = EX2/MEM.RB (32b)`, `1 = x"00000" & EX2/MEM.next_seq_pc[11:0]` (`CALL` `header_pc+2`), with FSM muxing `x"00000" & (PC or header_pc+1)` on `HWINT/SWINT`.
- **`MEM/WB.ReadPort`:** Directly driven by synchronous `RAM_q[31:0]` (no duplicate ReadPort register!).
- **`WBDataSel` (1-bit):** `0 = RAM_q (ReadPort)`, `1 = MEM/WB.ALURes`.
- **`Out_Port` (32-bit):** Captures `MEM/WB.ALURes` in `WB` only when `MEM/WB.Out_EN = '1'` (non-speculative).

---

## 2. Complete Pipeline Register Bit-Width Inventory (**410 Pipeline Storage Bits Total vs 724 Prior**)

### 2.1 Summary Comparison
| Pipeline Register | Locked Width (Bits) | Prior Report Width | Savings | Primary Savings Reason |
|:---|---:|---:|---:|:---|
| **`IF / ID`** | **28** | 65 | **-37 bits** | `Inst[31:17]` (15b), `12b` `next_seq_pc`, `1b` `Decision` |
| **`ID / EX1`** | **126** | 179 | **-53 bits** | `3b` `Rdst` (-29b), `12b` `next_seq_pc` (-20b), merged `EN_ZN`, shared `Is_Stack_Op` |
| **`EX1 / EX2`** | **106** | 180 | **-74 bits** | `3b` `Rdst`, `12b` `next_seq_pc`, `12b` `Imm`, direct `CCR` read, `15b` Ctrl |
| **`EX2 / MEM`** | **112** | 201 | **-89 bits** | `3b` `Rdst`, `12b` `PC/SP/EX2Res`, `9b` Ctrl |
| **`MEM / WB`** | **38** | 99 | **-61 bits** | `3b` `Rdst`, direct `RAM_q` (`ReadPort` 0 bits!), sync `RST` only |
| **Total Pipeline Storage Bits** | **410 bits** | **724 bits** | **-314 bits** | **43.4% Pipeline Storage Reduction** |

### 2.2 Detailed Bit Maps

#### `IF / ID` — **28 bits (`[27:0]`)** *(Write-enable `IF_ID_Write`, synchronous `Flush -> NOP`)*
| Bits | Width | Field | Description |
|:---|---:|:---|:---|
| `[27:16]` | 12 | `next_seq_pc` | `PC + 1` captured when Word 1 enters `IF/ID` (`header_pc + 1`); held while waiting for Word 2 (`IF_ID_Write = '0'`) |
| `[15:1]` | 15 | `Inst[31:17]` | Active Word 1 slice (`Opcode[14:10]`, `Rdst[9:7]`, `Rsrc1[6:4]`, `Rsrc2[3:1]`, `idx[0]`) |
| `[0]` | 1 | `Decision` | Branch prediction bit (`0` in Static mode) |

#### `ID / EX1` — **126 bits (`[125:0]`)** *(Free-running clock; 2-to-1 Flush MUX injects `0` on **Control bits only**)*
| Bits | Width | Field | Description |
|:---|---:|:---|:---|
| `[125:116]` | 10 | `EX1_Ctrl` | `ALU_Op[2:0]`, `Is_INC`, `Is_Imm`, `Is_Input`, `EN_ZN`, `EN_C`, `SetC`, `SwpStep` |
| `[115:110]` | 6 | `EX2_Ctrl` | `JMP`, `Br_JZ`, `Br_JN`, `Br_JC`, `Is_Pop`, `Decision` *(shares `MEM_Ctrl.Is_Stack_Op` as `SP_En`)* |
| `[109:104]` | 6 | `MEM_Ctrl` | `MemRead`, `MemWrite`, `Is_Stack_Op` *(= `SP_En`)*, `MemDataSel`, `Is_RET`, `Is_RTI` |
| `[103:101]` | 3 | `WB_Ctrl` | `RegWrite`, `WBDataSel`, `Out_EN` |
| `[100:69]` | 32 | `RA` | Register File Port 1 data |
| `[68:37]` | 32 | `RB` | Register File Port 2 data |
| `[36:21]` | 16 | `Imm` | Immediate/Offset (`RAM_q[15:0]` at Word 2 retirement) |
| `[20:9]` | 12 | `next_seq_pc` | `IF/ID.next_seq_pc` for 1-word ops (`header_pc+1`), or **`IF/ID.next_seq_pc + 1` (= live Word-2 fetch `PC + 1` = `header_pc + 2`)** computed combinationally on Word 2 retirement because `IF/ID` is held (`IF_ID_Write='0'`) |
| `[8:6]` | 3 | `Rdst` | Destination tag (`SwpStep` MUX output) |
| `[5:3]` | 3 | `ra` (`Rsrc1`) | Source 1 index for Forwarding Unit |
| `[2:0]` | 3 | `rb` (`Rsrc2`) | Source 2 index for Forwarding Unit |

#### `EX1 / EX2` — **106 bits (`[105:0]`)** *(Free-running clock; 2-to-1 Flush MUX injects `0` on **Control bits only**)*
| Bits | Width | Field | Description |
|:---|---:|:---|:---|
| `[105:100]` | 6 | `EX2_Ctrl` | `JMP`, `Br_JZ`, `Br_JN`, `Br_JC`, `Is_Pop`, `Decision` *(reads `MEM_Ctrl.Is_Stack_Op` as `SP_En`)* |
| `[99:94]` | 6 | `MEM_Ctrl` | `MemRead`, `MemWrite`, `Is_Stack_Op`, `MemDataSel`, `Is_RET`, `Is_RTI` |
| `[93:91]` | 3 | `WB_Ctrl` | `RegWrite`, `WBDataSel`, `Out_EN` |
| `[90:59]` | 32 | `ALURes` | ALU result (`EX1/EX2.ALURes`, or `RA` Base Addr for `LDD/STD`) |
| `[58:27]` | 32 | `RB` | Forwarded Operand B (`Store Data` for `STD/PUSH`) |
| `[26:15]` | 12 | `Imm` | Truncated target/offset `ID/EX1.Imm[11:0]` |
| `[14:3]` | 12 | `next_seq_pc` | Branch/CALL recovery or return PC (`header_pc + 2`) |
| `[2:0]` | 3 | `Rdst` | Destination tag *(live `CCR[2:0]` sits in dedicated `CCR` FF block between EX1 and EX2)* |

#### `EX2 / MEM` — **112 bits (`[111:0]`)** *(Free-running clock; 2-to-1 Flush MUX injects `0` on **Control bits only**)*
| Bits | Width | Field | Description |
|:---|---:|:---|:---|
| `[111:106]` | 6 | `MEM_Ctrl` | `MemRead`, `MemWrite`, `Is_Stack_Op`, `MemDataSel`, `Is_RET`, `Is_RTI` |
| `[105:103]` | 3 | `WB_Ctrl` | `RegWrite`, `WBDataSel`, `Out_EN` |
| `[102:71]` | 32 | `ALURes` | ALU result (forwarded `EX2/MEM.ALURes`) |
| `[70:39]` | 32 | `RB` | Store data (`PUSH` / `STD`) |
| `[38:27]` | 12 | `EX2Res` | Effective memory address `ALURes[11:0] + Imm[11:0]` (`LDD` / `STD`) |
| `[26:15]` | 12 | `SP` | Effective stack access address (`SP` for push, `SP+1` for pop) |
| `[14:3]` | 12 | `next_seq_pc` | `CALL` return address (`header_pc + 2`) |
| `[2:0]` | 3 | `Rdst` | Destination tag |

#### `MEM / WB` — **38 bits (`[37:0]`)** *(Free-running clock; **synchronous reset on `RST` only — no Flush MUX**; max pipeline flush terminates at `EX2/MEM`)*
| Bits | Width | Field | Description |
|:---|---:|:---|:---|
| `[37:35]` | 3 | `WB_Ctrl` | `RegWrite`, `WBDataSel`, `Out_EN` |
| `[34:3]` | 32 | `ALURes` | ALU / `In_Port` / `Imm` result |
| `[2:0]` | 3 | `Rdst` | Destination tag to `RF.Write Register` & `Forwarding Unit` |
| *(Direct wire)* | *(0 FFs)* | *`ReadPort`* | **Synchronous `RAM_q[31:0]` routed directly to `WBDataSel(0)`** (`Mem_Owner_FF = OWNER_WB_DATA`). |
