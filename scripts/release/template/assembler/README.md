# Assembler

`assembler.py` turns a course assembly program into a memory image for the processor.
It needs Python 3.8 or later and nothing else.

```
python assembler/assembler.py programs/sort8.asm -o sort8.mem
python assembler/assembler.py --hex cases/Memory.asm -o Memory.mem     (TA syntax: all numbers hex)
```

`simulation/run.do` calls it for you when you give it an `.asm` file (with `--hex` after
`set HEX 1`, and always for the TA case scripts). If there is an error, it
prints `file:line: error: reason` and writes no output file.

## The output (.mem)

A text file of exactly 4096 lines. Line 1 is the word at address 0, line 4096 the word at
address 0xFFF. Each line is one 32-bit word as 8 upper-case hex digits. Addresses that the
program does not use hold `00000000`.

## Program layout

The processor starts at the address stored in memory word 0. Words 1 to 3 hold the
interrupt handler addresses. The assembler adds nothing by itself, so a program places
them with `.org` and `.word`:

```asm
.org 0
.word main        ; M[0]: start address after reset
.word hw_isr      ; M[1]: hardware interrupt (INTR.IN) handler
.word isr0        ; M[2]: INT 0 handler
.word isr1        ; M[3]: INT 1 handler

.org 0x10
main:
    LDM  R1, 5
    OUT  R1
    HLT
```

## Syntax

- One instruction per line. Mnemonics, register names and directives are not case-sensitive.
- Comments start with `;`, `//` or `#`.
- Labels: a name followed by `:`, alone on a line or before an instruction. Labels are
  case-sensitive and may be used before they are defined.
- `.org address` continues at that word address (0 to 4095). Two sections must not overlap.
- `.word value` puts one 32-bit value (a number or a label) at the current address.
- Numbers: decimal (`42`, `-5`) or hexadecimal with `0x` (`0x2A`, `-0x10`). A value that does
  not fit is an error, never silently cut.
- **TA syntax (`--hex`)**: every number is hexadecimal, with or without `0x` (`LDM R3, FFFC`,
  `.ORG 200`), and a line holding only a number is a data word (the reset vector `200` after
  `.ORG 0`). A label that reads as a hex number (`ADD:`, `BEEF:`) is then an error. The TA
  case scripts and `set HEX 1` in `run.do` use this mode.

## Instructions

| Instruction | Operation | Words |
|---|---|---|
| `NOP` | nothing | 1 |
| `HLT` | stop fetching | 1 |
| `SETC` | C = 1 | 1 |
| `NOT Rd` | Rd = NOT Rd | 1 |
| `INC Rd` | Rd = Rd + 1 | 1 |
| `OUT Rs` | OUT.port = Rs | 1 |
| `IN Rd` | Rd = IN.port | 1 |
| `MOV Rd, Rs` | Rd = Rs | 1 |
| `SWAP Rd, Rs` | exchange Rd and Rs | 1 |
| `ADD Rd, Ra, Rb` | Rd = Ra + Rb | 1 |
| `SUB Rd, Ra, Rb` | Rd = Ra - Rb | 1 |
| `AND Rd, Ra, Rb` | Rd = Ra AND Rb | 1 |
| `CMP Ra, Rb` | flags of Ra - Rb | 1 |
| `IADD Rd, Rs, imm` | Rd = Rs + imm (imm sign-extended from 16 bits) | 2 |
| `LDM Rd, imm` | Rd = imm (zero-extended: `LDM R1, 0xFFFF` gives 0000FFFF) | 2 |
| `SHL Rd, n` / `SHR Rd, n` | shift Rd left / right by n (n of 32 or more gives 0) | 2 |
| `LDD Rd, off(Rs)` | Rd = M[Rs + off] | 2 |
| `STD Rs, off(Rb)` | M[Rb + off] = Rs | 2 |
| `PUSH Rs` / `POP Rd` | stack push / pop (SP starts at 0xFFF) | 1 |
| `JZ label` / `JN label` / `JC label` | jump if Z / N / C is set (the tested flag is cleared when the jump is taken) | 2 |
| `JMP label` | jump | 2 |
| `CALL label` / `RET` | call a subroutine / return | 2 / 1 |
| `INT 0` / `INT 1` | software interrupt through M[2] / M[3] | 1 |
| `RTI` | return from an interrupt, flags restored | 1 |

Memory addresses are 12 bits: `LDD` and `STD` use the low 12 bits of `Rs + off`, wrapping
at 4096. For `SUB` and `CMP`, C = 1 means no borrow (the first operand is not smaller,
unsigned).
