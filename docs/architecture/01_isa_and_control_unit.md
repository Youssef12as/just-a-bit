# 01 — ISA Encoding & Locked Control Unit Specification

> **Reference Lock:** `00_decisions_and_spec_lock.md`  
> **Scope:** Complete 29 instructions + 3 reserved (`0x1B, 0x1E, 0x1F`) + `FLUSH` bubble, exact signal truth table, Quine-McCluskey minimized equations (`0` errors verified across all 32 opcodes), and synthesizable `Control_Unit.vhd`.

---

## 1. Instruction Formats & Assembler Register Mapping

### 1.1 Word 1 & Word 2 Bit Allocation
- **Word 1 (`32-bit` fetched in Cycle 1; only `[31:17]` = 15 bits stored in `IF/ID`):**
  - `[31:27]` `Opcode` (5 bits)
  - `[26:24]` `Rdst` (3 bits)
  - `[23:21]` `Rsrc1` (3 bits) — Hardwired to RF Read Port 1
  - `[20:18]` `Rsrc2` (3 bits) — Hardwired to RF Read Port 2
  - `[17]`    `idx` (1 bit) — Software `INT` index (`0` or `1` -> Vector `"00000000001" & idx` = Address `2` or `3`)
  - `[16:0]`  `Unused (0)` — Not latched into `IF/ID` (saves 17 FFs)
- **Word 2 (`32-bit` fetched in Cycle 2 for `0x12–0x1D`; `[15:0]` directly enters `ID/EX1.Imm` from `RAM_q[15:0]`):**
  - `[31:16]` `Unused (0)`
  - `[15:0]`  `Imm / Offset` (16 bits; Sign-Extended `16 -> 32` before EX1 `ALU SrcB` for `IADD/LDM`; `Imm[4:0]` shift count with `Imm[15:5] /= 0 -> 0` for `SHR/SHL`; low 12 bits `[11:0]` carried to `EX1/EX2.Imm` for `LDD/STD/Branches`)

### 1.2 Assembler-to-Hardware Field Mapping
| Assembly Syntax | `Rdst [26:24]` | `Rsrc1 [23:21]` | `Rsrc2 [20:18]` | Bit `[17]` / Datapath Notes |
|:---|:---:|:---:|:---:|:---|
| `NOT / INC / SHR / SHL Rdst` | `Rdst` | `Rdst` | `000` | `Rdst` duplicated to `Rsrc1`; **`SHR/SHL` take `Imm[15:0]` in Word 2** (`Imm[4:0]` count, `Imm[15:5]/=0 -> 0`) |
| `OUT Rsrc` | `000` | `Rsrc` | `000` | `Rsrc` on Port 1 -> `PASS_A (110)` -> `Out_Port` |
| `IN / POP / LDM Rdst` | `Rdst` | `000` | `000` | Destination only (`IN` uses `In_Port -> SrcB` via `PASS_B`; `LDM` takes `Imm[15:0]` in Word 2) |
| `MOV Rdst, Rsrc` | `Rdst` | `Rsrc` | `000` | Port 1 passed via `PASS_A (110)` |
| `CMP / SWAP Rdst, Rsrc` | `Rdst` | `Rdst` | `Rsrc` | Both ports read (`Port 1 = Rdst`, `Port 2 = Rsrc`) |
| `ADD / SUB / AND Rd, R1, R2` | `Rd` | `R1` | `R2` | Standard 3-register R-format |
| `IADD Rdst, Rsrc, Imm` | `Rdst` | `Rsrc` | `000` | `Imm` in Word 2 (Sign-Extended) |
| `LDD Rdst, off(Rsrc)` | `Rdst` | `Rsrc` | `000` | `Rsrc1` = Base -> `PASS_A (110)` -> EX2 `ADD` (`+ Imm[11:0]`) |
| `STD Rsrc1, off(Rsrc2)` | `000` | `Rsrc2` | `Rsrc1` | Hardware `Rsrc1[23:21] = Rsrc2` (Base Addr on `Ra`), `Rsrc2[20:18] = Rsrc1` (Store Data on `Rb`), `off` in Word 2 |
| `PUSH Rsrc` | `000` | `000` | `Rsrc` | Store Data on Port 2 -> `RB` -> `MEM Write Port` |
| `INT index` (`0` or `1`) | `000` | `000` | `000` | `idx = Inst[17]` (Word 1) |

---

## 2. ALU Function Codes (`ALU_Op[2:0]`)

| `ALU_Op[2:0]` | Operation | Applicable Instructions | Locked Datapath Rule |
|:---:|:---|:---|:---|
| **`000`** | `ADD` | `ADD`, `IADD`, `INC` | `INC` sets `Is_INC = 1` (ALU Control forces `B = 0, Cin = 1`). |
| **`001`** | `SUB` | `SUB`, `CMP` | Shared adder performs `A + ~B + 1`; `CMP` keeps `RegWrite = 0`. |
| **`010`** | `AND` | `AND` | Bitwise `A AND B`; updates `Z, N` (`EN_C = 0`). |
| **`011`** | `NOT` | `NOT` | Bitwise `NOT A`; updates `Z, N` (`EN_C = 0`). |
| **`100`** | `SHR` | `SHR` | Shared Logical Barrel Shifter (`Imm[4:0]`); `Imm[15:5]/=0 -> Result=0, C=0`. |
| **`101`** | `SHL` | `SHL` | Shared Logical Barrel Shifter via bit-reversal (`Imm[4:0]`); `Imm[15:5]/=0 -> Result=0, C=0`. |
| **`110`** | `PASS_A` | `OUT`, `MOV`, `LDD`, `STD`, `SWAP` (Step 1) | Passes Forwarded `SrcA` (`LDD/STD` pass Base Addr to EX2 `ADD`). |
| **`111`** | `PASS_B` | `IN`, `LDM`, `SWAP` (Step 0) | `IN` sets `Is_Input = 1` (`SrcB = In_Port`); `LDM` sets `Is_Imm = 1` (`Sign-Ext Imm`). |

---

## 3. Master Control Signals Truth Table (Locked Version)

**Encoding Rules:**
- `'-'` = Don't-Care (synthesized safely to `'0'`).
- **Flush-Safe `SP_En` & `Is_Pop`**: `SP_En = 0` holds `SP`; `SP_En = 1, Is_Pop = 0` pushes at `SP` and updates `SP <= SP - 1`; `SP_En = 1, Is_Pop = 1` updates `SP + 1` for address & `SP <= SP + 1`.
- **`WBDataSel`**: `0 = RAM_q` (`ReadPort`), `1 = ALURes`.
- **`MemDataSel`**: `0 = EX2/MEM.RB`, `1 = EX2/MEM.next_seq_pc` (`header_pc + 2` for `CALL`). FSM separately overrides to `PC` (`HWINT`) or `header_pc + 1` (`SWINT`).
- **`INT` Decode Row (`0x11`)**: Strictly zeros `SP_En = 0`, `MemWrite = 0`, `MemRead = 0`, `Shadow_EN = 0`, asserting only `SWINT = 1` so `INT/RST FSM` handles the 2-cycle stack push + vector read without double-execution.

| Hex | Bin | Inst | `2W` | `HLT` | `CBr` | `Ra` | `Rb` | `SWP` | `SWI` | `ALU_Op` | `INC` | `Imm` | `Inp` | `ZN` | `C` | `SetC` | `JMP` | `JZ` | `JN` | `JC` | `SPEn` | `IsPop` | `MR` | `MW` | `MDS` | `RET` | `RTI` | `RW` | `WBS` | `Out` |
|:---:|:---:|:---|:---:|:---:|:---:|:---:|:---:|:---:|:---:|:---:|:---:|:---:|:---:|:---:|:---:|:---:|:---:|:---:|:---:|:---:|:---:|:---:|:---:|:---:|:---:|:---:|:---:|:---:|:---:|:---:|
| — | FLUSH | **BUBBLE** | 0 | 0 | 0 | 0 | 0 | 0 | 0 | `000` | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| `0x00` | `00000` | **NOP** | 0 | 0 | 0 | 0 | 0 | 0 | 0 | `—` | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | `—` | 0 | 0 | `—` | 0 | 0 | 0 | `—` | 0 |
| `0x01` | `00001` | **HLT** | 0 | **1** | 0 | 0 | 0 | 0 | 0 | `—` | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | `—` | 0 | 0 | `—` | 0 | 0 | 0 | `—` | 0 |
| `0x02` | `00010` | **SETC** | 0 | 0 | 0 | 0 | 0 | 0 | 0 | `—` | 0 | 0 | 0 | 0 | 0 | **1** | 0 | 0 | 0 | 0 | 0 | `—` | 0 | 0 | `—` | 0 | 0 | 0 | `—` | 0 |
| `0x03` | `00011` | **NOT** | 0 | 0 | 0 | 1 | 0 | 0 | 0 | `011` | 0 | 0 | 0 | 1 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | `—` | 0 | 0 | `—` | 0 | 0 | **1** | `1` | 0 |
| `0x04` | `00100` | **INC** | 0 | 0 | 0 | 1 | 0 | 0 | 0 | `000` | **1** | 0 | 0 | 1 | 1 | 0 | 0 | 0 | 0 | 0 | 0 | `—` | 0 | 0 | `—` | 0 | 0 | **1** | `1` | 0 |
| `0x05` | `00101` | **IN** | 0 | 0 | 0 | 0 | 0 | 0 | 0 | **`111`** | 0 | 0 | **1** | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | `—` | 0 | 0 | `—` | 0 | 0 | **1** | `1` | 0 |
| `0x06` | `00110` | **OUT** | 0 | 0 | 0 | 1 | 0 | 0 | 0 | `110` | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | `—` | 0 | 0 | `—` | 0 | 0 | 0 | `—` | **1** |
| `0x07` | `00111` | **MOV** | 0 | 0 | 0 | 1 | 0 | 0 | 0 | `110` | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | `—` | 0 | 0 | `—` | 0 | 0 | **1** | `1` | 0 |
| `0x08` | `01000` | **ADD** | 0 | 0 | 0 | 1 | 1 | 0 | 0 | `000` | 0 | 0 | 0 | 1 | 1 | 0 | 0 | 0 | 0 | 0 | 0 | `—` | 0 | 0 | `—` | 0 | 0 | **1** | `1` | 0 |
| `0x09` | `01001` | **SUB** | 0 | 0 | 0 | 1 | 1 | 0 | 0 | `001` | 0 | 0 | 0 | 1 | 1 | 0 | 0 | 0 | 0 | 0 | 0 | `—` | 0 | 0 | `—` | 0 | 0 | **1** | `1` | 0 |
| `0x0A` | `01010` | **AND** | 0 | 0 | 0 | 1 | 1 | 0 | 0 | `010` | 0 | 0 | 0 | 1 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | `—` | 0 | 0 | `—` | 0 | 0 | **1** | `1` | 0 |
| `0x0B` | `01011` | **CMP** | 0 | 0 | 0 | 1 | 1 | 0 | 0 | `001` | 0 | 0 | 0 | 1 | 1 | 0 | 0 | 0 | 0 | 0 | 0 | `—` | 0 | 0 | `—` | 0 | 0 | 0 | `—` | 0 |
| `0x0C` | `01100` | **SWAP-0** | 0 | 0 | 0 | 1 | 1 | **1** | 0 | `111` | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | `—` | 0 | 0 | `—` | 0 | 0 | **1** | `1` | 0 |
| `0x0C` | `01100` | **SWAP-1** | 0 | 0 | 0 | 1 | 1 | **1** | 0 | `110` | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | `—` | 0 | 0 | `—` | 0 | 0 | **1** | `1` | 0 |
| `0x0D` | `01101` | **PUSH** | 0 | 0 | 0 | 0 | 1 | 0 | 0 | `—` | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | **1** | **0** | 0 | **1** | `0` | 0 | 0 | 0 | `—` | 0 |
| `0x0E` | `01110` | **POP** | 0 | 0 | 0 | 0 | 0 | 0 | 0 | `—` | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | **1** | **1** | **1** | 0 | `—` | 0 | 0 | **1** | **0** | 0 |
| `0x0F` | `01111` | **RET** | 0 | 0 | 0 | 0 | 0 | 0 | 0 | `—` | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | **1** | **1** | **1** | 0 | `—` | **1** | 0 | 0 | `—` | 0 |
| `0x10` | `10000` | **RTI** | 0 | 0 | 0 | 0 | 0 | 0 | 0 | `—` | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | **1** | **1** | **1** | 0 | `—` | 0 | **1** | 0 | `—` | 0 |
| `0x11` | `10001` | **INT** | 0 | 0 | 0 | 0 | 0 | 0 | **1** | `—` | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | **0** | `—` | **0** | **0** | `—` | 0 | 0 | 0 | `—` | 0 |
| `0x12` | `10010` | **IADD** | **1** | 0 | 0 | 1 | 0 | 0 | 0 | `000` | 0 | **1** | 0 | 1 | 1 | 0 | 0 | 0 | 0 | 0 | 0 | `—` | 0 | 0 | `—` | 0 | 0 | **1** | `1` | 0 |
| `0x13` | `10011` | **LDM** | **1** | 0 | 0 | 0 | 0 | 0 | 0 | `111` | 0 | **1** | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | `—` | 0 | 0 | `—` | 0 | 0 | **1** | `1` | 0 |
| `0x14` | `10100` | **SHR** | **1** | 0 | 0 | 1 | 0 | 0 | 0 | `100` | 0 | **1** | 0 | 1 | 1 | 0 | 0 | 0 | 0 | 0 | 0 | `—` | 0 | 0 | `—` | 0 | 0 | **1** | `1` | 0 |
| `0x15` | `10101` | **SHL** | **1** | 0 | 0 | 1 | 0 | 0 | 0 | `101` | 0 | **1** | 0 | 1 | 1 | 0 | 0 | 0 | 0 | 0 | 0 | `—` | 0 | 0 | `—` | 0 | 0 | **1** | `1` | 0 |
| `0x16` | `10110` | **LDD** | **1** | 0 | 0 | 1 | 0 | 0 | 0 | **`110`** | 0 | **0** | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | `—` | **1** | 0 | `—` | 0 | 0 | **1** | **0** | 0 |
| `0x17` | `10111` | **STD** | **1** | 0 | 0 | 1 | 1 | 0 | 0 | **`110`** | 0 | **0** | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | `—` | 0 | **1** | `0` | 0 | 0 | 0 | `—` | 0 |
| `0x18` | `11000` | **JZ** | **1** | 0 | **1** | 0 | 0 | 0 | 0 | `—` | 0 | **0** | 0 | 0 | 0 | 0 | 0 | **1** | 0 | 0 | 0 | `—` | 0 | 0 | `—` | 0 | 0 | 0 | `—` | 0 |
| `0x19` | `11001` | **JN** | **1** | 0 | **1** | 0 | 0 | 0 | 0 | `—` | 0 | **0** | 0 | 0 | 0 | 0 | 0 | 0 | **1** | 0 | 0 | `—` | 0 | 0 | `—` | 0 | 0 | 0 | `—` | 0 |
| `0x1A` | `11010` | **JC** | **1** | 0 | **1** | 0 | 0 | 0 | 0 | `—` | 0 | **0** | 0 | 0 | 0 | 0 | 0 | 0 | 0 | **1** | 0 | `—` | 0 | 0 | `—` | 0 | 0 | 0 | `—` | 0 |
| `0x1B` | `11011` | *Spare* | 0 | 0 | 0 | 0 | 0 | 0 | 0 | `—` | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | `—` | 0 | 0 | `—` | 0 | 0 | 0 | `—` | 0 |
| `0x1C` | `11100` | **JMP** | **1** | 0 | 0 | 0 | 0 | 0 | 0 | `—` | 0 | **0** | 0 | 0 | 0 | 0 | **1** | 0 | 0 | 0 | 0 | `—` | 0 | 0 | `—` | 0 | 0 | 0 | `—` | 0 |
| `0x1D` | `11101` | **CALL** | **1** | 0 | 0 | 0 | 0 | 0 | 0 | `—` | 0 | **0** | 0 | 0 | 0 | 0 | **1** | 0 | 0 | 0 | **1** | **0** | 0 | **1** | **1** | 0 | 0 | 0 | `—` | 0 |
| `0x1E` | `11110` | *Spare* | 0 | 0 | 0 | 0 | 0 | 0 | 0 | `—` | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | `—` | 0 | 0 | `—` | 0 | 0 | 0 | `—` | 0 |
| `0x1F` | `11111` | *Spare* | 0 | 0 | 0 | 0 | 0 | 0 | 0 | `—` | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | `—` | 0 | 0 | `—` | 0 | 0 | 0 | `—` | 0 |

*(Note: `Is_Stack_Op = SP_En` is shared in `MEM_Ctrl` and tapped by EX2 SP logic. `EN_ZN` is a single merged 1-bit flag-enable for `Z` and `N`.)*

---

## 4. Quine-McCluskey Minimized Boolean Equations (Safe on All 32 Opcodes)

### 4.1 Shared Pre-Decoder Terms
```text
is_spare   = (OP4 · OP3 · ~OP2 · OP1 · OP0) + (OP4 · OP3 · OP2 · OP1)
is_cond_br = OP4 · OP3 · ~OP2 · ~(OP1 · OP0)            -- JZ (11000), JN (11001), JC (11010)
is_uncond  = OP4 · OP3 · OP2 · ~OP1                     -- JMP (11100), CALL (11101)
is_swp     = ~OP4 · OP3 · OP2 · ~OP1 · ~OP0             -- SWAP (01100)
sp_en_s    = (OP3 · OP2 · ~OP1 · OP0) + (~OP4 · OP3 · OP2 · OP1) + (OP4 · ~OP3 · ~OP2 · ~OP1 · ~OP0)
```

### 4.2 Control Unit Output Equations
| Signal | Exact Minimized Boolean Equation (`+` = OR, `·` = AND, `~` = NOT) |
|:---|:---|
| `IS_2WORD` | `OP4 · (OP3 + OP2 + OP1) · ~is_spare` *(strictly excludes `0x1B, 0x1E, 0x1F`)* |
| `Is_HLT` | `~OP4 · ~OP3 · ~OP2 · ~OP1 · OP0` |
| `Is_Cond_Br` | `is_cond_br` |
| `Uses_Ra` | `(~OP3·OP2·OP1) + (~OP4·OP3·~OP2) + (OP4·~OP3·OP2) + (~OP4·~OP2·OP1·OP0) + (~OP4·OP2·~OP1·~OP0) + (OP4·~OP3·OP1·~OP0)` |
| `Uses_Rb` | `(~OP4 · OP3 · (~OP2 + (OP2 · ~OP1))) + (OP4 · ~OP3 · OP2 · OP1 · OP0)` |
| `IS_SWP` | `is_swp` |
| `SWINT` | `OP4 · ~OP3 · ~OP2 · ~OP1 · OP0` |
| `ALU_Op[2]` | `(OP2 · OP0) + (OP2 · OP1) + (OP3 · OP2) + (OP4 · OP0) + (OP4 · ~OP1)` |
| `ALU_Op[1]` | `(OP2 · OP1) + (OP3 · OP2) + (OP3 · OP1 · ~OP0) + (~OP4 · ~OP3 · OP0) + (OP4 · ~OP2 · OP0)` |
| `ALU_Op[0]` | `(~OP1 · OP0) + (~OP2 · OP0) + (is_swp · ~SwpStep)` |
| `Is_INC` | `~OP4 · ~OP3 · OP2 · ~OP1 · ~OP0` |
| `Is_Imm` | `OP4 · ~OP3 · ((~OP2 · OP1) + (OP2 · ~OP1))` |
| `Is_Input` | `~OP4 · ~OP3 · OP2 · ~OP1 · OP0` |
| `EN_ZN` | `(~OP4·OP3·~OP2) + (~OP3·OP2·~OP1·~OP0) + (~OP4·~OP2·OP1·OP0) + (OP4·~OP3·OP2·~OP1) + (OP4·~OP3·~OP2·OP1·~OP0)` |
| `EN_C` | `(~OP3·OP2·~OP1·~OP0) + (~OP4·OP3·~OP2·(OP0 + ~OP1)) + (OP4·~OP3·OP2·~OP1) + (OP4·~OP3·~OP2·OP1·~OP0)` |
| `SetC` | `~OP4 · ~OP3 · ~OP2 · OP1 · ~OP0` |
| `JMP` | `is_uncond` |
| `Br_JZ / JN / JC` | `is_cond_br · ~OP1 · ~OP0` / `is_cond_br · ~OP1 · OP0` / `is_cond_br · OP1 · ~OP0` |
| `SP_En` / `Is_Stack_Op` | `sp_en_s` |
| `Is_Pop` | `sp_en_s · (OP1 + ~OP3)` *(gated with `SP_En` so `'0'` on non-stack/flush)* |
| `MemRead` | `(~OP4 · OP3 · OP2 · OP1) + (OP4 · ~OP3 · ~OP2 · ~OP1 · ~OP0) + (OP4 · ~OP3 · OP2 · OP1 · ~OP0)` |
| `MemWrite` | `(OP3 · OP2 · ~OP1 · OP0) + (OP4 · ~OP3 · OP2 · OP1 · OP0)` |
| `MemDataSel` | `MemWrite · (OP4 · ~OP1)` *(`1` for `CALL`, `0` for `PUSH`/`STD`)* |
| `Is_RET` | `~OP4 · OP3 · OP2 · OP1 · OP0` |
| `Is_RTI` | `OP4 · ~OP3 · ~OP2 · ~OP1 · ~OP0` |
| `RegWrite` | `(~OP3·OP2·~OP1) + (~OP4·OP3·~OP0) + (~OP4·~OP3·OP1·OP0) + (~OP4·OP3·~OP2·~OP1) + (OP4·~OP3·OP1·~OP0) + (OP4·~OP3·~OP2·OP1)` |
| `WBDataSel` | `~(OP2 · OP1 · ~OP0)` *(`0 = ReadPort` on `POP/LDD`, `1 = ALURes` otherwise)* |
| `Out_EN` | `~OP4 · ~OP3 · OP2 · OP1 · ~OP0` |

---

## 5. Synthesizable VHDL Reference (`Control_Unit.vhd`)

```vhdl
library IEEE;
use IEEE.STD_LOGIC_1164.ALL;

entity Control_Unit is
  port (
    Opcode      : in  std_logic_vector(4 downto 0); -- IF/ID.Inst[31:27]
    SwpStep     : in  std_logic;                    -- From 1-bit Decode Swap FSM (0=Step0, 1=Step1); also latched into ID/EX1
    -- Local IF / ID / HDU / FSM
    IS_2WORD    : out std_logic;
    Is_HLT      : out std_logic;
    Is_Cond_Br  : out std_logic;
    Uses_Ra     : out std_logic;
    Uses_Rb     : out std_logic;
    IS_SWP      : out std_logic;
    SWINT       : out std_logic;
    -- EX1 Bundle (9 bits here + SwpStep input = 10 bits latched in ID/EX1.EX1_Ctrl)
    ALU_Op      : out std_logic_vector(2 downto 0);
    Is_INC      : out std_logic;
    Is_Imm      : out std_logic;
    Is_Input    : out std_logic;
    EN_ZN       : out std_logic;
    EN_C        : out std_logic;
    SetC        : out std_logic;
    -- EX2 Bundle (5 bits here + Decision from Fetch/IF_ID = 6 bits latched in EX2_Ctrl; uses MEM.Is_Stack_Op as SP_En)
    JMP         : out std_logic;
    Br_JZ       : out std_logic;
    Br_JN       : out std_logic;
    Br_JC       : out std_logic;
    Is_Pop      : out std_logic; -- 0 = Push (SP, SP-1), 1 = Pop (SP+1, SP+1)
    -- MEM Bundle (6 bits latched in MEM_Ctrl; Is_Stack_Op also serves as EX2 SP_En)
    MemRead     : out std_logic;
    MemWrite    : out std_logic;
    Is_Stack_Op : out std_logic;
    MemDataSel  : out std_logic; -- 0 = RB, 1 = next_seq_pc (CALL)
    Is_RET      : out std_logic;
    Is_RTI      : out std_logic;
    -- WB Bundle (3 bits)
    RegWrite    : out std_logic;
    WBDataSel   : out std_logic; -- 0 = RAM_q (ReadPort), 1 = ALURes
    Out_EN      : out std_logic
  );
end entity Control_Unit;

architecture Behavioral of Control_Unit is
  signal o4, o3, o2, o1, o0 : std_logic;
  signal is_spare, cond_br_s, uncond_s, swp_s, sp_en_s, mw_s : std_logic;
begin
  o4 <= Opcode(4); o3 <= Opcode(3); o2 <= Opcode(2); o1 <= Opcode(1); o0 <= Opcode(0);

  is_spare  <= (o4 and o3 and (not o2) and o1 and o0) or (o4 and o3 and o2 and o1);
  cond_br_s <= o4 and o3 and (not o2) and (not (o1 and o0));
  uncond_s  <= o4 and o3 and o2 and (not o1);
  swp_s     <= (not o4) and o3 and o2 and (not o1) and (not o0);
  sp_en_s   <= (o3 and o2 and (not o1) and o0)
               or ((not o4) and o3 and o2 and o1)
               or (o4 and (not o3) and (not o2) and (not o1) and (not o0));
  mw_s      <= (o3 and o2 and (not o1) and o0) or (o4 and (not o3) and o2 and o1 and o0);

  -- Local
  IS_2WORD   <= o4 and (o3 or o2 or o1) and (not is_spare);
  Is_HLT     <= (not o4) and (not o3) and (not o2) and (not o1) and o0;
  Is_Cond_Br <= cond_br_s;
  Uses_Ra    <= ((not o3) and o2 and o1) or ((not o4) and o3 and (not o2)) or (o4 and (not o3) and o2)
                or ((not o4) and (not o2) and o1 and o0) or ((not o4) and o2 and (not o1) and (not o0))
                or (o4 and (not o3) and o1 and (not o0));
  Uses_Rb    <= ((not o4) and o3 and ((not o2) or (o2 and (not o1)))) or (o4 and (not o3) and o2 and o1 and o0);
  IS_SWP     <= swp_s;
  SWINT      <= o4 and (not o3) and (not o2) and (not o1) and o0;

  -- EX1 (note: Decode wrapper packs SwpStep alongside these 9 bits into 10-bit ID/EX1.EX1_Ctrl)
  ALU_Op(2)  <= (o2 and o0) or (o2 and o1) or (o3 and o2) or (o4 and o0) or (o4 and (not o1));
  ALU_Op(1)  <= (o2 and o1) or (o3 and o2) or (o3 and o1 and (not o0))
                or ((not o4) and (not o3) and o0) or (o4 and (not o2) and o0);
  ALU_Op(0)  <= ((not o1) and o0) or ((not o2) and o0) or (swp_s and (not SwpStep));
  Is_INC     <= (not o4) and (not o3) and o2 and (not o1) and (not o0);
  Is_Imm     <= o4 and (not o3) and (((not o2) and o1) or (o2 and (not o1)));
  Is_Input   <= (not o4) and (not o3) and o2 and (not o1) and o0;
  EN_ZN      <= ((not o4) and o3 and (not o2)) or ((not o3) and o2 and (not o1) and (not o0))
                or ((not o4) and (not o2) and o1 and o0) or (o4 and (not o3) and o2 and (not o1))
                or (o4 and (not o3) and (not o2) and o1 and (not o0));
  EN_C       <= ((not o3) and o2 and (not o1) and (not o0)) or ((not o4) and o3 and (not o2) and (o0 or (not o1)))
                or (o4 and (not o3) and o2 and (not o1)) or (o4 and (not o3) and (not o2) and o1 and (not o0));
  SetC       <= (not o4) and (not o3) and (not o2) and o1 and (not o0);

  -- EX2
  JMP        <= uncond_s;
  Br_JZ      <= cond_br_s and (not o1) and (not o0);
  Br_JN      <= cond_br_s and (not o1) and o0;
  Br_JC      <= cond_br_s and o1 and (not o0);
  Is_Pop     <= sp_en_s and (o1 or (not o3));

  -- MEM
  MemRead     <= ((not o4) and o3 and o2 and o1)
                 or (o4 and (not o3) and (not o2) and (not o1) and (not o0))
                 or (o4 and (not o3) and o2 and o1 and (not o0));
  MemWrite    <= mw_s;
  Is_Stack_Op <= sp_en_s;
  MemDataSel  <= mw_s and (o4 and (not o1));
  Is_RET      <= (not o4) and o3 and o2 and o1 and o0;
  Is_RTI      <= o4 and (not o3) and (not o2) and (not o1) and (not o0);

  -- WB
  RegWrite   <= ((not o3) and o2 and (not o1)) or ((not o4) and o3 and (not o0))
                or ((not o4) and (not o3) and o1 and o0) or ((not o4) and o3 and (not o2) and (not o1))
                or (o4 and (not o3) and o1 and (not o0)) or (o4 and (not o3) and (not o2) and o1);
  WBDataSel  <= not (o2 and o1 and (not o0));
  Out_EN     <= (not o4) and (not o3) and o2 and o1 and (not o0);
end architecture Behavioral;
```
