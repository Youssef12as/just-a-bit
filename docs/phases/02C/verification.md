# Acceptance | End-to-end programs

Use the actual assembler, frontend, backend and synchronous RAM. Initialize every register before reading it. Set M[0] explicitly, M[1] for HW, M[2] and M[3] for SW. Keep code, data and stack disjoint unless a directed boundary test intentionally overlaps them. Count writes from live enables before the edge. Observe registered results after settling. Check a bounded quiet period after halt.

## Shared J1–J5

The programs below are reproducible seeds. Directives and labels count only emitted words. Each program boots at 0x010. Initialize the unused vector entries too. J4 needs an external pulse. Do not infer it from the assembly file alone.

| ID | Required observations |
|---|---|
| J1 | M[0x104] receives 42 once. R3=42, R4=0. JZ redirects once and consumes Z. Exactly one OUT of zero, including its strobe |
| J2 | ADD produces 12. After SWAP R1=3 and R2=12. R5=15. Outputs 3,12,15 in order. No RAM write |
| J3 | CALL at 0x012 pushes 0x014 at FFF. One RET reads it back. OUT=8 once. Wrong-path PUSH and STD never write. SP returns to FFF |
| J4 | Assert HW for the SETC issue edge (next PC 013 hex). HW saves 013, RTI returns to INT 0, SW saves 014. Two writes at FFF, two RTI restores, final SP FFF. Handler INC changes C. JC takes after restore. Exactly one OUT=9 |
| J5 | R0 loads 42 from 100 hex. Dependent IADD gets immediate 1 and writes 43. OUT=43 once. Observe load stall, request replay and stolen fetch port. Count stall and fetch gaps separately |

The reference J5 had a held header with a Word 2 request at 015 hex, followed by issue with the correct immediate while RAM serviced data address 100 hex. Require actual overlap coverage. Do not force a synthetic stall count when pipeline occupancy differs.

## Extended suite owned by Antigravity

| ID | Minimum evidence |
|---|---|
| P1 | Exercise all 29 legal instructions through machine images. Record a checked effect for each, including NOP. Treat reserved 1B,1E,1F as separate safe-control tests via raw words |
| P2 | IN with stable known patterns around EX1, MOV, NOT, AND, INC overflow, ADD/SUB wrap, CMP less/equal/greater without destination write, negative LDM and IADD |
| P3 | SHL and SHR counts 0,1,31,32,33,65535 with C initially 0 and 1. Check result and Z/N/C. Example SHR 0x80000001 by 1 gives 40000000 and C=1 |
| P4 | JZ/JN/JC taken and untaken, JMP, CALL/RET, wrong-path flags, HLT, INT and store. Preserve an older write. Branch clears only the consumed flag. Test an untaken branch followed by a flag writer |
| P5 | PUSH/POP LIFO, POP consumer, negative offset wrap, independent forwarded STD base and high-bit payload, load followed by store, both RF reads bypassing WB, younger writer wins and equal-register SWAP |
| P6 | Both software indices with distinct vector targets. One-cycle HW during SWAP and redirect. HW pulse during ISR waits for RTI. RET must not restore flags. No nested software INT under A04 |
| P7 | Two identical OUTs, intervening non-OUT WB, idle and halt. Reset during live store and pending read, reboot through M[0]. Distinguish prior committed writes from reset-edge cancellations |
| P8 | Change reset vector and relocate a program. Test malformed image, invalid assembly, wrong expected output, missing/extra write and bounded infinite loop. Verify failure status and diagnostic |
| P9 | Two deterministic mixed runs with seeds 20261 and 20262, at least 100 initialized arithmetic, data or dependency operations per seed. Compare against independent expected state and events. Record coverage, progress and first mismatch |

A passing loop must check the expected event count and order, not only final memory. No golden RAM update from unvalidated DUT writes. Keep a named case for every defect found. Explain exclusions.

## Reference assembly

### J1

```asm
.word 16
.word 128
.word 144
.word 144
.org 16
LDM R2,256
LDM R5,42
STD R5,4(R2)
LDD R3,4(R2)
IADD R4,R3,-42
JZ good
OUT R5
good: OUT R4
HLT
.org 128
INC R1
RTI
.org 144
INC R1
RTI
.org 256
.word 42
```

### J2

```asm
.word 16
.word 128
.word 144
.word 144
.org 16
LDM R1,7
LDM R2,3
LDM R3,5
ADD R1,R1,R3
SWAP R1,R2
ADD R5,R1,R2
OUT R1
OUT R2
OUT R5
HLT
.org 128
INC R1
RTI
.org 144
INC R1
RTI
.org 256
.word 42
```

### J3

```asm
.word 16
.word 128
.word 144
.word 144
.org 16
LDM R1,7
CALL subr
OUT R1
HLT
subr: INC R1
RET
PUSH R1
STD R1,0(R1)
.org 128
INC R1
RTI
.org 144
INC R1
RTI
.org 256
.word 42
```

### J4

```asm
.word 16
.word 128
.word 144
.word 144
.org 16
LDM R1,7
SETC
INT 0
JC good
OUT R1
good: OUT R1
HLT
.org 128
INC R1
RTI
.org 144
INC R1
RTI
.org 256
.word 42
```

### J5

```asm
.word 16
.word 128
.word 144
.word 144
.org 16
LDM R2,256
LDD R0,0(R2)
IADD R1,R0,1
OUT R1
HLT
.org 128
INC R1
RTI
.org 144
INC R1
RTI
.org 256
.word 42
```

