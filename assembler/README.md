# CMPS 301 Python Assembler

Two-pass command-line assembler for the 32-bit, 6-stage pipelined processor (`docs/architecture/01_isa_and_control_unit.md`). Built with the Python 3 standard library only.

## Usage (from repository root)

Assemble the day-one smoke program into ignored `build/smoke.mem`:

```bash
python assembler/assembler.py assembler/examples/smoke.asm -o build/smoke.mem
```

Positional output path and module execution are also supported:

```bash
python assembler/assembler.py assembler/examples/isa_showcase.asm build/isa_showcase.mem
python -m assembler assembler/examples/smoke.asm -o build/smoke.mem
```

Run the independent unit test suite from the repository root:

```bash
python -m unittest discover -s assembler/tests -p "test_*.py" -v
```

## Output `.mem` Format

- Plain ASCII text file with **4096 lines** (`\n` line endings).
- Line `1` corresponds to word address `0`; line `4096` corresponds to word address `4095` (`0xFFF`).
- Each line holds **8 uppercase hexadecimal digits** (`32` bits) with no `0x` prefix, address, spaces, or comments.
- Unpopulated addresses default to `00000000`.
- The assembler does **not** inject an implicit reset vector or shift user code; place `M[0]` (and interrupt vectors `M[1..3]` when used) explicitly with `.org` and `.word`.
- Output writes are atomic: if any syntax, symbol, overlap, or range error occurs, assembly exits nonzero with `file:line: error: ...` on `stderr` and writes no partial `.mem` file.

## Assembly Syntax & Directives

- **Case-insensitivity**: Instruction mnemonics, register names (`R0`–`R7`), and directives (`.org`, `.word`) are case-insensitive.
- **Labels**: Identifiers matching `[A-Za-z_][A-Za-z0-9_]*` (case-sensitive; cannot reuse register, mnemonic, or directive names) followed by `:`. Standalone label lines, inline `label: INST`, multiple labels, and forward/backward references are supported. Do not place a label on the same line before `.org`; put the label after `.org`.
- **Comments & Line Endings**: Accepts `LF` or `CRLF` input; strips line comments starting with `;`, `//`, or `#`.
- **Directives**:
  - `.org <addr>` — Sets the current word location counter (`0` to `4095`). Overlapping emitted words across sections are rejected.
  - `.word <value_or_label>` — Emits one 32-bit word at the current word address and advances the location counter by `1`.

## Numeric & Field Conventions

Integer literals accept optional `+`/`-` signs with decimal digits (`42`, `-5`) or explicit `0x`/`0X` hexadecimal prefixes (`0x0004`, `0xFFFF`, `-0x10`). Out-of-range values are rejected rather than truncated:

| Operand Kind | Instructions / Directives | Accepted Values | Encoded Placement |
| --- | --- | --- | --- |
| Register (`R0`–`R7`) | Register operands | `R0`..`R7` (case-insensitive) | Word 1 `[26:24]`, `[23:21]`, `[20:18]` per `01` |
| Software `INT` index | `INT index` | Integer literal `0` or `1` | Word 1 bit `[17]` (`idx`) |
| Word address | `.org`, `JZ`, `JN`, `JC`, `JMP`, `CALL` | Label or integer `0..4095` (`0x000..0xFFF`) | Word 2 `[15:0]` (`[31:16] = 0`) |
| Unsigned 16-bit shift | `SHR`, `SHL` | Integer literal `0..65535` (`0x0000..0xFFFF`) | Word 2 `[15:0]` (`[31:16] = 0`) |
| 16-bit immediate / offset | `IADD`, `LDM`, `LDD`, `STD` | Label or integer `-32768..65535` (`-0x8000..0xFFFF`) | Word 2 `[15:0]` two's-complement / bit pattern (`[31:16] = 0`) |
| 32-bit data word | `.word` | Label or integer `-2147483648..4294967295` (`-0x80000000..0xFFFFFFFF`) | Full 32-bit memory word |

> **Hardware note**: Per `docs/architecture/00_decisions_and_spec_lock.md`, both `IADD` and `LDM` sign-extend `Imm[15:0]` to 32 bits in hardware (so `32768..65535` / `0x8000..0xFFFF` sign-extend as `-32768..-1`), `SHR`/`SHL` yield `Result = 0, C = 0` when `Imm >= 32` (`Imm[15:5] /= 0`), and `LDD`/`STD` add `offset[11:0]` modulo `4096` to `R[base][11:0]`.
>
> **Adapting to TA test files**: Integer literal parsing (`_INT_RE`, `_try_parse_int`) and range bounds (`IMM16_MIN/MAX`, `UIMM16_MIN/MAX`, `WORD32_MIN/MAX`) are centralized at the top of `assembler/assembler.py` if later TA programs introduce unprefixed hex literals or alternate directive aliases.
