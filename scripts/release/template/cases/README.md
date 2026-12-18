# TA test cases

This folder holds what the five TA test cases need besides their source files:

| File | What it is |
|---|---|
| `<Case>.expect` | the expected results, derived by hand from the comments in the TA source and the ISA of the handout: every OUT value, every register write in order, every memory write, the flags after every flag-writing instruction, the final registers, SP and flags |
| `<Case>.stim` | the IN.port stream, one `IN_SEQ <hex>` line per IN instruction, in program order |
| `<Case>.sha256` | the SHA-256 of the original TA source (line endings ignored) |

The sources themselves (`OneOperand.asm`, `TwoOperand.asm`, `Memory.asm`, `Branch.asm`,
`BranchPrediction.asm`) are course material and are **not** shipped. Copy them here once,
from ModelSim in the `simulation` folder:

```tcl
do import_ta_cases.do {C:/path/to/TestCases}
```

or with Explorer. Then run a case from `simulation`: `do OneOperand.do`, and so on
(see the package README, section "TA test cases").

## Inputs (hexadecimal, in the order the IN instructions execute)

| Case | IN stream | Checked results (abridged) |
|---|---|---|
| OneOperand | E, 10 | NOT R1 = FFFFFFFF (N=1), INC R1 = 0 (Z=1, C=1); OUT 0000000F, FFFFFFEA |
| TwoOperand | 6, 20 | LDM gives 0000FFFC and 0000F322; R2 = 0001001E; CMP flags N=1 then Z=1 with no register write; SHL 0F gives 800F0000, SHL 1 gives 001E0000 with C=1; OUT 001E0000 |
| Memory | 10FE19, 21FFFF, E5F320, 600 | M[650] = 7F5, M[651] = 10FE19, M[7F5] = 10FE19 then 7F5, R5 = 7F5, SP back to FFF |
| Branch | 30, 50, 100, 300, FFFF, FFFF, 400 | OUT FFFF (INT 0) then 80 (INT 1); R6 = 401, R7 = FFFF; no skipped instruction executes |
| BranchPrediction | none | OUT 4 8 10 20 40 80 100 200 400 800 6 C 18 30 60 C0 180 300 301; 19 conditional branches |

The IN stream is presented on IN.port by the testbench: each value stays on the port until
an IN instruction reads it in EX1, so stalls, bubbles, mispredicted paths and edits to the
program do not shift it. An IN with no value left stops the run with an error.

All registers and the flags are 0 after reset (the cases read R1, R5, R7 and R0 before
writing them). LDM loads its 16-bit immediate zero-extended; IADD adds it sign-extended.
