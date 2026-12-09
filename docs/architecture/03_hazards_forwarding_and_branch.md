# 03 — Forwarding Unit, Hazard Detection Unit & Branch Prediction

> **Reference Lock:** `00_decisions_and_spec_lock.md`  
> **Key Guarantees:** `R0` is a normal general-purpose register; `SWAP Step 1` blocks `EX1/EX2` forwarding on `FA`; back-end (`EX1 -> WB`) is strictly free-running; `wrong_branching = Actual_Taken XOR Decision`; ranking defaults to Static Not-Taken via VHDL generic.

---

## 1. Data Forwarding Network (`Forwarding_Unit.vhd`)

### 1.1 Forwarding Sources & Select Codes (`FA[1:0]`, `FB[1:0]`)
| Code | Source | Producer Distance | Timing Note |
|:---:|:---|:---:|:---|
| `00` | `ID/EX1.RA` / `ID/EX1.RB` | None / Distance ≥ 4 | Distance-4 solved by RF Internal WB-to-ID Bypass |
| `01` | `EX1/EX2.ALURes` | Distance = 1 (back-to-back) | **Blocked on `FA` when `ID/EX1.SwpStep = '1'`** |
| `10` | `EX2/MEM.ALURes` | Distance = 2 (1-gap) | ALU, `IN`, `LDM`, `MOV` results |
| `11` | `WB_Mux_Out` | Distance = 3 (2-gap) or post-stall `LDD`/`POP` | Selects `RAM_q` (`WBDataSel=0`) or `MEM/WB.ALURes` (`1`) |

### 1.2 Exact Locked VHDL Logic (Including `R0` & `SWAP Step 1` Protection)
> **Critical Spec Rule:** `R0` is **not** hardwired to zero. Do **not** include `Rdst /= "000"` filters anywhere in Forwarding or HDU.

```vhdl
-- Operand A Forwarding (FA):
if (EX1_EX2_RegWrite = '1' and EX1_EX2_Rdst = ID_EX1_ra and ID_EX1_SwpStep = '0') then
    FA <= "01"; -- Blocked during SWAP Step 1 so Step 0 does not overwrite Step 1's source!
elsif (EX2_MEM_RegWrite = '1' and EX2_MEM_Rdst = ID_EX1_ra) then
    FA <= "10";
elsif (MEM_WB_RegWrite = '1' and MEM_WB_Rdst = ID_EX1_ra) then
    FA <= "11";
else
    FA <= "00";
end if;

-- Operand B Forwarding (FB — also feeds STD & PUSH Store Data via EX1/EX2.RB):
if (EX1_EX2_RegWrite = '1' and EX1_EX2_Rdst = ID_EX1_rb) then
    FB <= "01";
elsif (EX2_MEM_RegWrite = '1' and EX2_MEM_Rdst = ID_EX1_rb) then
    FB <= "10";
elsif (MEM_WB_RegWrite = '1' and MEM_WB_Rdst = ID_EX1_rb) then
    FB <= "11";
else
    FB <= "00";
end if;
```

### 1.3 Register File Internal WB-to-ID Bypass (Rising-Edge Write)
The Register File writes synchronously on the rising clock edge (`RegWrite = '1'`). When a producer is in `WB` (`MEM/WB`) and a new consumer is in `ID` reading the same register (`MEM_WB_Rdst = Rsrc_i` and `MEM_WB_RegWrite = '1'`), internal combinational bypass muxes return `WB_Mux_Out` immediately on `Data1` / `Data2`, requiring zero extra stalls and no falling-edge clock domain.

---

## 2. Hazard Detection Unit (`HDU`) — Free-Running Back-End

Because stages `EX1 -> EX2 -> MEM -> WB` are **free-running**, the HDU only controls front-end advancement (`PC_Write`, `IF_ID_Write`) and control-word zeroing (`2-to-1 Flush MUXes`):
- `ID/EX1` Control Flush MUX injects `'0'` on control bits (preserving data wires).
- `EX1/EX2` and `EX2/MEM` Control Flush MUXes inject `'0'` only on control hazards / interrupts (max pipeline flush terminates at `EX2/MEM`; `MEM/WB` has synchronous `RST` reset only).
- `IF/ID` injects `NOP` (`Opcode = 00000`) when flushed.

### 2.1 Load-Use Hazard (`LDD` and `POP`)
A Load-Use hazard occurs when an instruction in `ID` reads a register (`Uses_Ra` on `Rsrc1` or `Uses_Rb` on `Rsrc2`) being loaded by `LDD` or `POP` (`MemRead = '1' and RegWrite = '1'`) in `ID/EX1` or `EX1/EX2`. Requiring `RegWrite = '1'` prevents `RET` and `RTI` (`MemRead = '1'`, `Rdst = "000"`, `RegWrite = '0'`) from causing spurious stalls on `R0`:
```vhdl
-- Stage-1 Load-Use (LDD/POP in EX1; causes Stall Cycle 1):
lu_ex1 <= '1' when ID_EX1_MemRead = '1' and ID_EX1_RegWrite = '1' and (
              (Uses_Ra = '1' and ID_EX1_Rdst = IF_ID_Rsrc1) or
              (Uses_Rb = '1' and ID_EX1_Rdst = IF_ID_Rsrc2)
          ) else '0';

-- Stage-2 Load-Use (LDD/POP in EX2; causes Stall Cycle 2 — or 1 cycle for 1-gap):
lu_ex2 <= '1' when EX1_EX2_MemRead = '1' and EX1_EX2_RegWrite = '1' and (
              (Uses_Ra = '1' and EX1_EX2_Rdst = IF_ID_Rsrc1) or
              (Uses_Rb = '1' and EX1_EX2_Rdst = IF_ID_Rsrc2)
          ) else '0';

load_use_stall <= lu_ex1 or lu_ex2;
```
**Cycle Counts Verified:**
- Back-to-back (`LDD` followed by `ADD`): stalls **2 cycles** -> `LDD` enters `WB` (`RAM_q` valid) as `ADD` enters `EX1` -> `WB_Mux_Out` forwarded via `"11"`.
- 1-instruction gap: stalls **1 cycle** (`lu_ex2`).
- 2-instruction gap: **0 stalls** (`LDD` is in `MEM` while consumer is in `ID`; next cycle `RAM_q` is ready for `"11"` forwarding).

### 2.2 `SWAP` Decode Micro-Op (`IS_SWP`)
When `SWAP` is in `ID` and `SwpStep = '0'`:
- Asserts Decode stall (`PC_Write = '0'`, `IF_ID_Write = '0'`) for **1 cycle** to emit Step 0 (`ALUCtrl = 111`, `Rdst = Rd[26:24]`).
- If `load_use_stall = '1'` simultaneously on `SWAP` (`Uses_Ra = '1'` and `Uses_Rb = '1'`), Load-Use stall completes **before** Step 0 advances, so `SwpStep` stays `0` until dependencies clear.

### 2.3 Two-Word Instruction Fetch & Load-Use Interaction (No Assembly Latch)
When `IF/ID` holds Word 1 of a 2-word instruction (`IS_2WORD = '1'`):
1. No extra Assembly Latch exists: Word 1 remains held in `IF/ID` (`IF_ID_Write = '0'`) until Word 2 arrives from M10K (`Mem_Owner_FF = OWNER_FETCH`) AND `load_use_stall = '0'`.
2. While waiting for Word 2 (`word2_pending = '1'`), a `'0'` control bubble enters `ID/EX1`.
3. On the cycle Word 2 is valid on `RAM_q[15:0]` and `ID` is ready (`load_use_stall = '0'`), Word 1 controls + `RAM_q[15:0]` (`ID/EX1.Imm`) + updated `header_pc + 2` (`next_seq_pc`) latch together into `ID/EX1`.
4. **Corner case (`LDD -> IADD`):** If `load_use_stall = '1'` holds `IADD` in `ID` during Word 2 arrival, `ID` does not advance past `header_pc + 1`, so Fetch re-issues `header_pc + 1` until `load_use_stall` clears and `ID` latches Word 1 + Word 2 together.

---

## 3. Control Hazards & Branch Prediction

### 3.1 EX2 Branch Resolution & Misprediction Comparator
In `EX2`:
```vhdl
is_valid_br     <= EX1_EX2_JMP or EX1_EX2_Br_JZ or EX1_EX2_Br_JN or EX1_EX2_Br_JC;
Actual_Taken    <= EX1_EX2_JMP
                   or (EX1_EX2_Br_JZ and CCR(0))
                   or (EX1_EX2_Br_JN and CCR(1))
                   or (EX1_EX2_Br_JC and CCR(2));

wrong_branching <= is_valid_br and (Actual_Taken xor EX1_EX2_Decision);
Correction_Sel  <= not EX1_EX2_Decision; -- 0 = Old next_seq_pc (falsely taken); 1 = Old Imm (falsely not-taken / JMP / CALL)
```
- **Flag Clear Feedback (`EX2 -> CCR`):** Only conditional branches clear flags (`Clear_Z = Br_JZ and CCR(0)`, `Clear_N = Br_JN and CCR(1)`, `Clear_C = Br_JC and CCR(2)`). `JMP` and `CALL` never touch `CCR`.
- **`SP` Update Protection Behind `RET/RTI`:** Because `RET/RTI` triggers its flush from `MEM` (`EX2/MEM`) while a younger speculative instruction sits in `EX2` (`EX1/EX2`), the `EX2` SP update enable is gated by `not (EX2_MEM_Is_RET or EX2_MEM_Is_RTI)` (`SP_En_Eff <= (EX1_EX2_MEM_Ctrl_Is_Stack_Op and not (EX2_MEM_Is_RET or EX2_MEM_Is_RTI)) or FSM_SP_Req`). A younger `PUSH/POP/CALL` behind `RET/RTI` cannot corrupt `SP`.

### 3.2 Unified Flush Priority Table
| Priority | Source Stage & Condition | Registers Flushed | PC Redirect Target |
|:---:|:---|:---|:---|
| **1 (Highest)** | `INT/RST FSM`: **`RST`** (`FSM_Reset_Flush = '1'`) | **Full Reset Flush:** `IF/ID` (NOP), `ID/EX1`, `EX1/EX2`, `EX2/MEM`, `MEM/WB` (sync `RST`); `SP <= 0xFFF`, `RTI_Pending_FF <= '0'` | `M[0]` via `Load_PC_Mem` |
| **2** | `INT/RST FSM`: **`HWINT` / `SWINT`** (`FSM_Hold_Front = '1'`) | `IF/ID` (NOP) & `ID/EX1` (`0` bubble) while **draining `EX1..MEM`** (no flush of older `EX1..MEM` instructions), then `PUSH_PC` & Vector Read | `M[1]` (`HWINT`) / `M[2+idx]` (`SWINT`) via `Load_PC_Mem` |
| **3** | `MEM`: `Is_RET = '1'` or `Is_RTI = '1'` | `IF/ID` (NOP), `ID/EX1`, `EX1/EX2`, **`EX2/MEM`** (4 younger slots) + **`SP` gated on `EX2`** | `RAM_q[11:0]` (`M[SP+1]`) via `Load_PC_Mem` next cycle |
| **4** | `EX2`: `wrong_branching = '1'` | `IF/ID` (NOP), `ID/EX1`, `EX1/EX2` (3 younger slots; keeps `CALL` in `EX2/MEM`) | `EX1/EX2.Imm[11:0]` (`Correction_Sel=1`) or `EX1/EX2.next_seq_pc` (`0`) |
| **5 (Lowest)** | `IF/ID` Cycle 2 Dynamic `Decision = '1'` | `IF/ID` (Word 2 slot cleared to NOP on retirement) | `RAM_q[11:0]` (Branch target in Cycle 2 without BTB) |

### 3.3 Static Default vs 2-Bit Dynamic Predictor (Generic Toggle)
- Wrapped behind generic `ENABLE_DYNAMIC_PREDICTOR : boolean := false`:
  - **`false` (Static Not-Taken — Ranking Compilation):** `Decision <= '0'`. Not-taken branches incur `0` penalty; taken `JZ/JN/JC` resolve via `wrong_branching = '1'` (`1 xor 0`) with 3 flushed cycles (`Old Imm`).
  - **`true` (2-Bit Dynamic Bonus):** `8 × 2-bit` saturating counters (`00 Strongly NT`, `01 Weakly NT`, `10 Weakly T`, `11 Strongly T`). Both Cycle 2 lookup and EX2 update index strictly by **`header_pc(2 downto 0)`** **with zero extra Flip-Flops**:
    - **Cycle 2 Lookup Index:** `IF_ID_next_seq_pc(2 downto 0) - 1` (`= header_pc(2 downto 0)`) — evaluated **only in Cycle 2** when `IF/ID` holds `Opcode = 110xx` and `RAM_q[11:0]` supplies target `Imm` (**zero BTB required**).
    - **EX2 Update Index:** `EX1_EX2_next_seq_pc(2 downto 0) - 2` (`= header_pc(2 downto 0)`) — updated upon branch resolution using `Actual_Taken`.
    - `JMP`, `CALL`, `RET`, `RTI`, `INT` are **never** predicted (`Decision = 0`).
