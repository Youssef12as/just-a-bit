# 04 — Unified Memory Arbiter (`Mem_Owner_FF`) & Interrupt / Reset FSM

> **Reference Lock:** `00_decisions_and_spec_lock.md`  
> **Hardware Model:** Single unified `4096 × 32-bit` synchronous M10K RAM (`RAM_q` appears 1 clock cycle after `RAM_Addr`/`RAM_WE`); `2-bit Mem_Owner_FF`; direct `RAM_q` as `MEM/WB.ReadPort`; single `SP` driver via EX2 SP MUX; default `MemAddr = PC`.

---

## 1. Synchronous M10K Memory Interface & `Mem_Owner_FF` Protocol

Because M10K block RAM has a **1-cycle synchronous read latency** and a **single port** shared between Fetch (`IF`) and Memory (`MEM` / `INT/RST FSM`), we use a 2-bit registered owner tag `Mem_Owner_FF` (plus no second ReadPort register, no RAM DEMUX, no PC Stall MUX, and no 2-word assembly latch):

```vhdl
type mem_owner_t is (OWNER_NONE, OWNER_FETCH, OWNER_WB_DATA, OWNER_PC_TARGET);
signal Mem_Owner_FF : mem_owner_t := OWNER_NONE;
```

### 1.1 Arbitration & Owner Assignment Rules (Per Rising Clock Edge)
In priority order (`FSM > MEM > IF`), the next cycle's RAM request (`RAM_Addr[11:0]`, `RAM_WE`, `RAM_WriteData[31:0]`) and next `Mem_Owner_FF` are selected combinationally:

| Priority | Request Source | `RAM_Addr[11:0]` | `RAM_WE` | Next `Mem_Owner_FF` | What Happens on Next Cycle (`RAM_q`) |
|:---:|:---|:---|:---:|:---|:---|
| **1** | `INT/RST FSM` Vector Read (`RST`, `HWINT_c2`, `SWINT_c2`) | `0x000` (RST) / `0x001` (HWINT) / `"00000000001"&idx` (SWINT) | `'0'` | **`OWNER_PC_TARGET`** | `Load_PC_Mem = '1'` loads `PC <= RAM_q[11:0]`. |
| **2** | `INT/RST FSM` Stack Push (`HWINT_c1`, `SWINT_c1`) | `SP[11:0]` (via EX2 SP MUX) | `'1'` | **`OWNER_NONE`** | Writes `x"00000" & PC` (`HWINT`) or `x"00000" & (header_pc+1)` (`SWINT`). |
| **3** | `MEM` Stage (`MemWrite = '1'`: `PUSH`, `STD`, `CALL`) | `EX2/MEM.SP` (stack) or `EX2/MEM.EX2Res` (`STD`) | `'1'` | **`OWNER_NONE`** | Writes `RB` or `x"00000" & next_seq_pc` (`CALL`). `IF` stalls (`PC_Write=0`). |
| **4** | `MEM` Stage Control Read (`Is_RET = '1'` or `Is_RTI = '1'`) | `EX2/MEM.SP` (`SP + 1`) | `'0'` | **`OWNER_PC_TARGET`** | `Load_PC_Mem = '1'` loads `PC <= RAM_q[11:0]` (`IF` stalled 1 cycle). |
| **5** | `MEM` Stage Data Read (`LDD`, `POP`: `MemRead='1'`, `not RET/RTI`) | `EX2/MEM.EX2Res` (`LDD`) or `EX2/MEM.SP` (`POP`) | `'0'` | **`OWNER_WB_DATA`** | `RAM_q[31:0]` feeds `WBDataSel(0)` directly in `WB` stage! (`IF` stalled 1 cycle). |
| **6 (Default)** | `IF` Instruction Fetch (`Is_HLT='0'`, no redirect/reset/stall; allows accepted Word 2 completion during `HWINT DRAIN`) | **`PC[11:0]`** | `'0'` | **`OWNER_FETCH`** | `RAM_q` delivers Word 1 (to `IF/ID`) or Word 2 `[15:0]` (directly to `ID/EX1.Imm`). |

### 1.2 Flush-Safe Default Address & Stale Fetch Reply Prevention
- **Default Memory Address:** When `MEM` has an idle instruction or `'0'` bubble (`MemRead = '0' and MemWrite = '0'` and `FSM` inactive), `Memory.Address[11:0]` defaults to **`PC[11:0]`** (`0` select = `PC` path).
- **Stale Fetch Reply Suppression:** Whenever a redirect or front-end halt occurs (**`wrong_branching = '1'`**, **`Load_PC_Mem = '1'`**, **`FSM_Reset_Flush = '1'`**, or `FSM_Hold_Front = '1'` — **except when finishing Word 2 for an already-accepted Word 1 in `IF/ID` during `HWINT DRAIN`**) in the same cycle, **`Next_Owner`** MUST be set to **`OWNER_NONE`** (unless claimed by an active `FSM` / `MEM` request) so any in-flight sequential RAM reply returning on `RAM_q` is suppressed. Furthermore, **`IF/ID` only latches `RAM_q[31:17]` when `Mem_Owner_FF = OWNER_FETCH`** (and not awaiting Word 2); otherwise (if Decode is not stalled on `load_use_stall` / `SWAP` / `IS_2WORD`), `IF/ID` injects `NOP` (`Opcode = 00000`).

### 1.3 Why `RAM_q` Drives `MEM/WB.ReadPort` Directly & `RTI_Pending_FF` Timing
- In Cycle `T`: `LDD`/`POP` is in `MEM`. It places `Addr` on `RAM_Addr` and sets `Next_Owner = OWNER_WB_DATA`.
- At Clock Edge `T -> T+1`:
  - `LDD`/`POP` moves from `MEM` into `WB` (`MEM/WB` captures `WB_Ctrl`, `ALURes`, `Rdst`).
  - M10K simultaneously latches `Addr` and outputs `RAM_q = M[Addr]` throughout Cycle `T+1` (`WB` stage).
  - `WBDataSel(0)` reads `RAM_q` directly during Cycle `T+1` — **0 extra ReadPort registers, 0 extra latency cycles**.
- Similarly, when `RET`, `RTI`, or an `INT/RST` vector read launches with `Next_Owner = OWNER_PC_TARGET` in Cycle `T`:
  - If `MEM.Is_RTI = '1'`, **`RTI_Pending_FF <= '1'`** latches simultaneously.
  - On Cycle `T+1`, `Mem_Owner_FF = OWNER_PC_TARGET`, `RAM_q[11:0]` holds the exact target PC, **`Load_PC_Mem = '1'`** updates `PC <= RAM_q[11:0]` at edge `T+1 -> T+2`, and **`Restore_CCR <= RTI_Pending_FF and Load_PC_Mem`** restores `CCR <= Shadow_CCR` synchronously upon arrival of `RTI`'s matching stack pop reply (`RET` leaves `RTI_Pending_FF = '0'`, preserving `CCR`).
- When `Mem_Owner_FF = OWNER_FETCH` and `IF/ID` holds Word 1 (`IS_2WORD = '1'`), `RAM_q[15:0]` enters `ID/EX1.Imm` directly alongside `IF/ID.Inst` without an extra Word-2 assembly latch.

---

## 2. `INT / RST FSM` Architecture

### 2.1 Inputs & Outputs (Separated Reset vs Hold + Single `SP` Driver)
- **Inputs:** `RST` (`RESET.IN`), `HWINT` (`INTR.IN`), `SWINT` (from Control Unit `0x11`), `idx` (`IF/ID.Inst[17]`), `Mem_OP` (`EX2/MEM.MemRead or EX2/MEM.MemWrite`), `Backend_Busy` (valid non-NOP active in `EX1`, `EX2`, or `MEM`), `Front_Branch_Flush` (`wrong_branching` or `MEM.Is_RET/Is_RTI`).
- **Outputs:**
  - **`FSM_Reset_Flush`**: Active **only during `RST`** — synchronously resets/clears all pipeline stages (`IF/ID` through `MEM/WB`) and resets `SP <= x"FFF"`.
  - **`FSM_Hold_Front`**: Active during `DRAIN`, `PUSH_PC`, `VEC_READ`, `WAIT_PC` — blocks fetching **new instruction headers only** (injects `'0'` bubble into `ID/EX1` and `NOP` into `IF/ID` once empty) **without clearing `EX1`, `EX2`, or `MEM`**. During `HWINT` `DRAIN`, if `IF/ID` already holds an accepted Word 1 (`IS_2WORD = '1'`), it is allowed to complete fetching Word 2 and issue into `EX1` before the front-end freezes. If an older branch/jump/`RET`/`RTI` already inside `EX2`/`MEM` asserts a PC redirect during `DRAIN`, `PC` updates to the corrected target address and that updated `PC` is saved in `PUSH_PC`.
  - **`FSM_SP_Req`, `FSM_Is_Pop` (`'0'`)**: Feeds **EX2 `SP` MUX** (`SP <= SP - 1` during `PUSH_PC`; single driver on `SP`).
  - **`FSM_Save_CCR`**: Latches `Shadow_CCR <= CCR` during `PUSH_PC` (never in `INT`'s Decode row).
  - **`FSM_MemWrite`, `FSM_MemRead`, `FSM_MemData[31:0]`, `FSM_Addr[11:0]`, `FSM_Next_Owner`**.

### 2.2 State Transition Table (`RESET.IN`, `HWINT`, `SWINT`)

| Current State | Trigger / Condition | Control Actions | Next State |
|:---|:---|:---|:---|
| **`IDLE`** | `RST = '1'` | Assert **`FSM_Reset_Flush = '1'`** (`SP <= x"FFF"`, clear all stages `IF/ID..MEM/WB` + `RTI_Pending_FF <= '0'`). | **`VEC_READ`** (`0x000`) |
| **`IDLE`** | `HWINT = '1'` or `SWINT = '1'` | For `HWINT`: assert `FSM_Hold_Front = '1'` to block **new headers only**, letting any Word 1 already in `IF/ID` finish fetching Word 2 and issue into `EX1`. For `SWINT`: capture `idx` and `header_pc + 1` into FSM holding FFs and assert `FSM_Hold_Front = '1'`. | **`DRAIN`** |
| **`DRAIN`** | `Front_Branch_Flush` on speculative `SWINT` | Speculative `SWINT` behind taken branch/RET cancelled before firing -> return to `IDLE`. | **`IDLE`** |
| **`DRAIN`** | Older redirect during `HWINT` `DRAIN` | If an older branch/`JMP`/`CALL`/`RET`/`RTI` in `EX2`/`MEM` asserts `wrong_branching` or `Load_PC_Mem`, `PC` updates to the corrected target before freezing so `PUSH_PC` saves that updated `PC`. | **`DRAIN`** |
| **`DRAIN`** | `Backend_Busy = '0'` & `Mem_OP = '0'` | Older instructions (`EX1..MEM`) and any accepted Word-2 completion have finished/committed flags, memory ops, and redirects. Keep `FSM_Hold_Front = '1'`. | **`PUSH_PC`** |
| **`PUSH_PC`** | Active (`HWINT` or `SWINT`) | **Cycle 1 (`MW=1, MR=0`)**: `FSM_MemWrite = '1'`, **`FSM_Addr = live SP[11:0]`**, `FSM_MemData = x"00000" & PC` (`HWINT` first unexecuted PC, including any redirect target from `DRAIN`) or `x"00000" & (saved header_pc + 1)` (`SWINT`), `FSM_SP_Req = '1'` (`Is_Pop='0'` -> `SP <= SP-1` via EX2 MUX), `FSM_Save_CCR = '1'`, `Next_Owner = OWNER_NONE`. | **`VEC_READ`** |
| **`VEC_READ`** | After `RST` or `PUSH_PC` | **Cycle 2 (`MR=1, MW=0`)**: `FSM_MemWrite = '0'`, `FSM_MemRead = '1'`, `FSM_Addr = 0x000` (`RST`) / `0x001` (`HWINT`) / `"00000000001"&saved_idx` (`SWINT`), `Next_Owner = OWNER_PC_TARGET`. | **`WAIT_PC`** |
| **`WAIT_PC`** | `Mem_Owner_FF = OWNER_PC_TARGET` | `RAM_q[11:0]` delivers target vector! Assert **`Load_PC_Mem = '1'`** (`PC <= RAM_q[11:0]`, `PC_Write = '1'`), `Next_Owner = OWNER_NONE` (prevents stale fetch), release front-end next cycle. | **`IDLE`** |

### 2.3 Key Spec Verification Notes
- **`RESET.IN` (`M[0]`):** Uses `FSM_Reset_Flush`; never pushes onto stack; initializes `SP <= x"FFF"`; loads `PC` cleanly from `M[0]` via `OWNER_PC_TARGET`.
- **`INTR.IN` (`HWINT -> M[1]`):** `FSM_Hold_Front` blocks **new headers only**, letting any Word 1 in `IF/ID` complete Word 2 and allowing older `EX1..MEM` instructions to drain (and update `PC` on any older branch/`RET` redirect during `DRAIN`), so `PUSH_PC` pushes the exact post-redirect unexecuted `PC` to **live `SP`**, saves `CCR -> Shadow_CCR`, and reads `M[1]`.
- **`INT idx` (`SWINT -> M[2+idx]`):** Decode row keeps `SP_En=0, MemWrite=0, Shadow_EN=0`; FSM captures `idx` + `header_pc + 1`, waits for older `EX1..MEM` instructions via `DRAIN` (cancelling if flushed speculatively), pushes `header_pc + 1` to **live `SP`**, saves `CCR -> Shadow_CCR`, and reads `M[2+idx]`.
- **`RTI`:** Sets **`RTI_Pending_FF`** when `MEM.Is_RTI = '1'` reads `M[SP+1]` (`OWNER_PC_TARGET`), firing **`Restore_CCR = '1'`** strictly alongside `Load_PC_Mem = '1'` on return of `M[SP+1]` (`RET` leaves `RTI_Pending_FF = '0'`, preserving `CCR`).
