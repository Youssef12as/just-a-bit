# Arithmetic Test Program — Expected Results

## Memory Layout
- `0x000`: Reset vector (`0x00000010` -> `start`)
- `0x001`–`0x003`: Interrupt vectors (untouched)
- `0x010`–`0x01D`: Program body

## Execution Trace

Initial state after reset: `Z = 0, N = 0, C = 0`. Two-word instructions (`LDM`, `IADD`) occupy two consecutive word addresses.

| Addr | Size | Instruction | Updated Register & Value | Z | N | C | Expected Output |
| :--- | :---: | :--- | :--- | :---: | :---: | :---: | :--- |
| `0x010` | 2W | `LDM R1, 10` | `R1 = 0x0000000A` (10) | 0 | 0 | 0 | — |
| `0x012` | 2W | `LDM R2, 3` | `R2 = 0x00000003` (3) | 0 | 0 | 0 | — |
| `0x014` | 1W | `ADD R3, R1, R2` | `R3 = 0x0000000D` (13) | 0 | 0 | 0 | — |
| `0x015` | 1W | `INC R3` | `R3 = 0x0000000E` (14) | 0 | 0 | 0 | — |
| `0x016` | 1W | `SUB R4, R3, R1` | `R4 = 0x00000004` (4) | 0 | 0 | 1 | — |
| `0x017` | 2W | `IADD R5, R4, -6` | `R5 = 0xFFFFFFFE` (-2) | 0 | 1 | 0 | — |
| `0x019` | 2W | `IADD R6, R5, 2` | `R6 = 0x00000000` (0) | 1 | 0 | 1 | — |
| `0x01B` | 1W | `ADD R7, R6, R4` | `R7 = 0x00000004` (4) | 0 | 0 | 0 | — |
| `0x01C` | 1W | `OUT R7` | — | 0 | 0 | 0 | `OUT.PORT = 0x00000004` |
| `0x01D` | 1W | `HLT` | — (CPU halted) | 0 | 0 | 0 | `OUT.PORT = 0x00000004` |

## Notes on Flag Behavior
- `LDM`, `OUT`, and `HLT` do not modify `Z`, `N`, or `C`.
- `SUB R4, R3, R1` (`14 - 10`) sets `C = 1` under the Phase 1 no-borrow carry convention (`A + ~B + 1` carry-out).
- `IADD R5, R4, -6` sign-extends `-6` (`0xFFFA`) to `0xFFFFFFFA`; `0x00000004 + 0xFFFFFFFA = 0xFFFFFFFE` (`N = 1`, `C = 0`).
- `IADD R6, R5, 2` computes `0xFFFFFFFE + 0x00000002 = 0x100000000`, setting `Z = 1` and `C = 1`.