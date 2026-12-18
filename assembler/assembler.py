"""Two-pass command-line assembler for the CMPS 301 6-stage pipelined RISC CPU.

Encodes all 29 instructions defined in docs/architecture/01_isa_and_control_unit.md
and emits a 4096-line plain-ASCII .mem simulation image (8 uppercase hex digits per
32-bit word, address 0 on line 1, unused locations padded with 00000000).

Two number modes:
  decimal (default, unchanged): 42 and -5 are decimal, 0x2A is hexadecimal.
  hex (--hex, the TA test-case format): every number is hexadecimal, with or
      without 0x, digit-only values included (.ORG 200 is word 0x200, LDM R1,10
      loads 0x10). A line holding only a number is a data word (".ORG 0" then
      "200" puts 0x200 in M[0]). A label may not be spelled as a hex number.
"""

from __future__ import annotations

import argparse
from dataclasses import dataclass
import os
from pathlib import Path
import re
import sys
import tempfile
from typing import Dict, List, Optional, Sequence, Tuple

MEM_WORDS = 4096
MAX_WORD_ADDR = MEM_WORDS - 1

INT_IDX_MIN, INT_IDX_MAX = 0, 1
IMM16_MIN, IMM16_MAX = -32768, 65535
UIMM16_MIN, UIMM16_MAX = 0, 65535
WORD32_MIN, WORD32_MAX = -2147483648, 4294967295

RESERVED_OPCODES = frozenset({0x1B, 0x1E, 0x1F})

REGISTER_MAP: Dict[str, int] = {f"R{i}": i for i in range(8)}
DIRECTIVE_NAMES = frozenset({".ORG", ".WORD"})

_IDENT_RE = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*$")
_INT_RE = re.compile(r"^([+-]?)(?:(0[xX])([0-9a-fA-F]+)|([0-9]+))$")
_HEX_INT_RE = re.compile(r"^([+-]?)(?:0[xX])?([0-9a-fA-F]+)$")
RADIXES = ("dec", "hex")
_MEM_OPERAND_RE = re.compile(r"^([^\s()]+)\s*\(\s*([^\s()]+)\s*\)$")


class AssemblerError(Exception):
    """Raised when assembly fails with a 1-based source line number."""

    def __init__(self, line_no: int, message: str) -> None:
        self.line_no = line_no
        self.detail = message
        super().__init__(f"line {line_no}: {message}")


@dataclass(frozen=True)
class InstructionSpec:
    """Single-source-of-truth instruction encoding rule from doc 01."""

    opcode: int
    length: int
    operands: Tuple[str, ...] = ()
    rdst_from: Optional[int] = None
    rsrc1_from: Optional[int] = None
    rsrc2_from: Optional[int] = None
    has_idx: bool = False


# All 29 ISA instructions (opcodes 0x00..0x1D excluding reserved 0x1B, 0x1E, 0x1F).
# Register indices in rdst_from / rsrc1_from / rsrc2_from refer to the ordered list
# of register operands parsed from the instruction syntax (for LDD/STD, operand 0 is
# the leading register and operand 1 is the base register inside offset(Rbase)).
ISA_SPECS: Dict[str, InstructionSpec] = {
    # 0-operand / 1-word control & flag instructions
    "NOP": InstructionSpec(0x00, 1),
    "HLT": InstructionSpec(0x01, 1),
    "SETC": InstructionSpec(0x02, 1),
    # 1-register unary & I/O instructions (1 word)
    "NOT": InstructionSpec(0x03, 1, ("reg",), rdst_from=0, rsrc1_from=0),
    "INC": InstructionSpec(0x04, 1, ("reg",), rdst_from=0, rsrc1_from=0),
    "IN": InstructionSpec(0x05, 1, ("reg",), rdst_from=0),
    "OUT": InstructionSpec(0x06, 1, ("reg",), rsrc1_from=0),
    # 2- & 3-register ALU / data-movement instructions (1 word)
    "MOV": InstructionSpec(0x07, 1, ("reg", "reg"), rdst_from=0, rsrc1_from=1),
    "ADD": InstructionSpec(0x08, 1, ("reg", "reg", "reg"), rdst_from=0, rsrc1_from=1, rsrc2_from=2),
    "SUB": InstructionSpec(0x09, 1, ("reg", "reg", "reg"), rdst_from=0, rsrc1_from=1, rsrc2_from=2),
    "AND": InstructionSpec(0x0A, 1, ("reg", "reg", "reg"), rdst_from=0, rsrc1_from=1, rsrc2_from=2),
    "CMP": InstructionSpec(0x0B, 1, ("reg", "reg"), rdst_from=0, rsrc1_from=0, rsrc2_from=1),
    "SWAP": InstructionSpec(0x0C, 1, ("reg", "reg"), rdst_from=0, rsrc1_from=0, rsrc2_from=1),
    # Stack, subroutine return, and interrupt instructions (1 word)
    "PUSH": InstructionSpec(0x0D, 1, ("reg",), rsrc2_from=0),
    "POP": InstructionSpec(0x0E, 1, ("reg",), rdst_from=0),
    "RET": InstructionSpec(0x0F, 1),
    "RTI": InstructionSpec(0x10, 1),
    "INT": InstructionSpec(0x11, 1, ("int_idx",), has_idx=True),
    # Immediate ALU & shift instructions (2 words)
    "IADD": InstructionSpec(0x12, 2, ("reg", "reg", "imm16"), rdst_from=0, rsrc1_from=1),
    "LDM": InstructionSpec(0x13, 2, ("reg", "imm16"), rdst_from=0),
    "SHR": InstructionSpec(0x14, 2, ("reg", "uimm16"), rdst_from=0, rsrc1_from=0),
    "SHL": InstructionSpec(0x15, 2, ("reg", "uimm16"), rdst_from=0, rsrc1_from=0),
    # Memory offset instructions (2 words)
    # LDD Rdst, off(Rsrc)   -> Rdst[26:24]=Rdst, Rsrc1[23:21]=Rsrc(base), Rsrc2=000
    "LDD": InstructionSpec(0x16, 2, ("reg", "mem"), rdst_from=0, rsrc1_from=1),
    # STD Rsrc1, off(Rsrc2) -> Rdst=000, Rsrc1[23:21]=Rsrc2(base), Rsrc2[20:18]=Rsrc1(store data)
    "STD": InstructionSpec(0x17, 2, ("reg", "mem"), rsrc1_from=1, rsrc2_from=0),
    # Branch, jump, and call instructions (2 words; 0x1B, 0x1E, 0x1F remain spare/reserved)
    "JZ": InstructionSpec(0x18, 2, ("addr12",)),
    "JN": InstructionSpec(0x19, 2, ("addr12",)),
    "JC": InstructionSpec(0x1A, 2, ("addr12",)),
    "JMP": InstructionSpec(0x1C, 2, ("addr12",)),
    "CALL": InstructionSpec(0x1D, 2, ("addr12",)),
}

RESERVED_LABEL_UPPER = (
    frozenset(REGISTER_MAP.keys())
    | frozenset(ISA_SPECS.keys())
    | frozenset({"ORG", "WORD"})
)


@dataclass(frozen=True)
class _Statement:
    line_no: int
    address: int
    kind: str  # "WORD" or "INST"
    mnemonic: str
    operand_text: str


def _strip_comment(line: str) -> str:
    """Remove trailing line comment introduced by ';', '//', or '#'."""
    cut = len(line)
    for marker in (";", "//", "#"):
        idx = line.find(marker)
        if idx != -1 and idx < cut:
            cut = idx
    return line[:cut].strip()


def _try_parse_int(token: str, radix: str = "dec") -> Optional[int]:
    """Parse an integer literal, or return None.

    radix "dec": decimal digits, or hexadecimal with an explicit 0x prefix.
    radix "hex": hexadecimal digits with an optional 0x prefix.
    """
    if radix == "hex":
        hmatch = _HEX_INT_RE.match(token.strip())
        if not hmatch:
            return None
        sign_str, hex_digits = hmatch.groups()
        magnitude = int(hex_digits, 16)
        return -magnitude if sign_str == "-" else magnitude
    match = _INT_RE.match(token.strip())
    if not match:
        return None
    sign_str, hex_prefix, hex_digits, dec_digits = match.groups()
    magnitude = int(hex_digits, 16) if hex_prefix else int(dec_digits, 10)
    return -magnitude if sign_str == "-" else magnitude


def _is_register_token(token: str) -> bool:
    return token.strip().upper() in REGISTER_MAP


def _parse_register(token: str, line_no: int) -> int:
    key = token.strip().upper()
    if key not in REGISTER_MAP:
        raise AssemblerError(line_no, f"invalid register '{token.strip()}' (expected R0..R7)")
    return REGISTER_MAP[key]


def _validate_label_name(name: str, line_no: int, radix: str = "dec") -> None:
    if not name:
        raise AssemblerError(line_no, "empty label definition before ':'")
    if not _IDENT_RE.match(name):
        raise AssemblerError(
            line_no,
            f"invalid label name '{name}' (must match [A-Za-z_][A-Za-z0-9_]*)",
        )
    if name.upper() in RESERVED_LABEL_UPPER:
        raise AssemblerError(
            line_no,
            f"label name '{name}' collides with reserved register, mnemonic, or directive",
        )
    if radix == "hex" and _try_parse_int(name, "hex") is not None:
        raise AssemblerError(
            line_no,
            f"label name '{name}' reads as a hexadecimal number in hex mode; rename it",
        )


def _split_operands(operand_text: str, expected_count: int, mnemonic: str, line_no: int) -> List[str]:
    text = operand_text.strip()
    if expected_count == 0:
        if text:
            raise AssemblerError(line_no, f"'{mnemonic}' takes no operands, got '{text}'")
        return []
    if not text:
        raise AssemblerError(
            line_no,
            f"'{mnemonic}' expects {expected_count} operand(s), got 0",
        )
    parts = [part.strip() for part in text.split(",")]
    if any(part == "" for part in parts):
        raise AssemblerError(line_no, f"malformed operand list in '{mnemonic} {text}'")
    if len(parts) != expected_count:
        raise AssemblerError(
            line_no,
            f"'{mnemonic}' expects {expected_count} operand(s), got {len(parts)}",
        )
    return parts


def _resolve_int_or_label(
    token: str,
    symbols: Dict[str, int],
    line_no: int,
    allow_label: bool,
    context: str,
    radix: str = "dec",
) -> int:
    cleaned = token.strip()
    if not cleaned:
        raise AssemblerError(line_no, f"missing {context}")
    if _is_register_token(cleaned):
        raise AssemblerError(line_no, f"expected {context}, got register '{cleaned}'")
    literal = _try_parse_int(cleaned, radix)
    if literal is not None:
        return literal
    if allow_label and _IDENT_RE.match(cleaned):
        if cleaned not in symbols:
            raise AssemblerError(line_no, f"undefined label '{cleaned}'")
        return symbols[cleaned]
    if not allow_label and _IDENT_RE.match(cleaned):
        raise AssemblerError(line_no, f"labels are not permitted for {context}: '{cleaned}'")
    raise AssemblerError(line_no, f"invalid {context} '{cleaned}'")


def _check_range(value: int, low: int, high: int, context: str, raw: str, line_no: int) -> int:
    if not (low <= value <= high):
        raise AssemblerError(
            line_no,
            f"{context} '{raw.strip()}' ({value}) out of range [{low}, {high}]",
        )
    return value


def _reserve_words(
    address: int,
    count: int,
    line_no: int,
    occupied: Dict[int, int],
    item_desc: str,
) -> None:
    if address < 0 or address > MAX_WORD_ADDR:
        raise AssemblerError(
            line_no,
            f"{item_desc} at word address {address} exceeds 4096-word RAM [0, {MAX_WORD_ADDR}]",
        )
    if count == 2 and address + 1 > MAX_WORD_ADDR:
        raise AssemblerError(
            line_no,
            f"two-word instruction '{item_desc}' at address {address} (0x{address:03X}) "
            f"crosses end of 4096-word RAM",
        )
    for offset in range(count):
        target = address + offset
        if target in occupied:
            prev_line = occupied[target]
            raise AssemblerError(
                line_no,
                f"address overlap at word {target} (0x{target:03X}); "
                f"already occupied by line {prev_line}",
            )
    for offset in range(count):
        occupied[address + offset] = line_no


def _pass1(source: str, radix: str = "dec") -> Tuple[Dict[str, int], List[_Statement]]:
    """Collect symbol addresses, validate layout/overlaps, and record statements."""
    symbols: Dict[str, int] = {}
    symbol_lines: Dict[str, int] = {}
    occupied: Dict[int, int] = {}
    statements: List[_Statement] = []
    pc = 0

    for line_no, raw_line in enumerate(source.splitlines(), start=1):
        cleaned = _strip_comment(raw_line)
        if not cleaned:
            continue

        # Extract one or more leading 'label:' definitions on this line.
        rest = cleaned
        had_label_on_line = False
        while ":" in rest:
            label_part, after_colon = rest.split(":", 1)
            # A valid label prefix cannot contain whitespace or parentheses/commas;
            # any ':' would have to belong to a label definition at the start.
            label_candidate = label_part.strip()
            _validate_label_name(label_candidate, line_no, radix)
            if pc < 0 or pc > MAX_WORD_ADDR:
                raise AssemblerError(
                    line_no,
                    f"label '{label_candidate}' defined at out-of-range word address {pc}",
                )
            if label_candidate in symbols:
                raise AssemblerError(
                    line_no,
                    f"duplicate label '{label_candidate}' "
                    f"(previously defined on line {symbol_lines[label_candidate]})",
                )
            symbols[label_candidate] = pc
            symbol_lines[label_candidate] = line_no
            had_label_on_line = True
            rest = after_colon.strip()

        if not rest:
            continue

        parts = rest.split(None, 1)
        head = parts[0]
        operand_text = parts[1].strip() if len(parts) > 1 else ""
        head_upper = head.upper()

        if head_upper.startswith("."):
            if head_upper not in DIRECTIVE_NAMES:
                raise AssemblerError(line_no, f"unknown directive '{head}'")
            if head_upper == ".ORG":
                if had_label_on_line:
                    raise AssemblerError(
                        line_no,
                        "labels are not allowed on '.org' lines; place the label after '.org'",
                    )
                args = _split_operands(operand_text, 1, ".org", line_no)
                new_pc = _resolve_int_or_label(
                    args[0],
                    symbols={},
                    line_no=line_no,
                    allow_label=False,
                    context=".org word address",
                    radix=radix,
                )
                _check_range(new_pc, 0, MAX_WORD_ADDR, ".org word address", args[0], line_no)
                pc = new_pc
            elif head_upper == ".WORD":
                _split_operands(operand_text, 1, ".word", line_no)
                _reserve_words(pc, 1, line_no, occupied, ".word")
                statements.append(_Statement(line_no, pc, "WORD", ".WORD", operand_text))
                pc += 1
            continue

        if (radix == "hex" and head_upper not in ISA_SPECS and not operand_text
                and _try_parse_int(head, "hex") is not None):
            # Hex mode: a line holding only a number is one data word.
            _reserve_words(pc, 1, line_no, occupied, "data word")
            statements.append(_Statement(line_no, pc, "WORD", ".WORD", head))
            pc += 1
            continue

        if head_upper not in ISA_SPECS:
            raise AssemblerError(line_no, f"unknown mnemonic '{head}'")

        spec = ISA_SPECS[head_upper]
        _reserve_words(pc, spec.length, line_no, occupied, head_upper)
        statements.append(_Statement(line_no, pc, "INST", head_upper, operand_text))
        pc += spec.length

    return symbols, statements


def _encode_instruction(stmt: _Statement, symbols: Dict[str, int], radix: str = "dec") -> List[int]:
    spec = ISA_SPECS[stmt.mnemonic]
    if spec.opcode in RESERVED_OPCODES or not (0 <= spec.opcode <= 0x1F):
        raise AssemblerError(stmt.line_no, f"internal error: illegal opcode 0x{spec.opcode:02X}")

    raw_operands = _split_operands(
        stmt.operand_text,
        len(spec.operands),
        stmt.mnemonic,
        stmt.line_no,
    )

    regs: List[int] = []
    idx_bit = 0
    word2: Optional[int] = None

    for raw_op, kind in zip(raw_operands, spec.operands):
        if kind == "reg":
            regs.append(_parse_register(raw_op, stmt.line_no))
        elif kind == "int_idx":
            val = _resolve_int_or_label(
                raw_op,
                symbols,
                stmt.line_no,
                allow_label=False,
                context="INT index",
                radix=radix,
            )
            idx_bit = _check_range(val, INT_IDX_MIN, INT_IDX_MAX, "INT index", raw_op, stmt.line_no)
        elif kind == "imm16":
            val = _resolve_int_or_label(
                raw_op,
                symbols,
                stmt.line_no,
                allow_label=True,
                context=f"{stmt.mnemonic} 16-bit immediate",
                radix=radix,
            )
            _check_range(
                val,
                IMM16_MIN,
                IMM16_MAX,
                f"{stmt.mnemonic} 16-bit immediate",
                raw_op,
                stmt.line_no,
            )
            word2 = val & 0xFFFF
        elif kind == "uimm16":
            val = _resolve_int_or_label(
                raw_op,
                symbols,
                stmt.line_no,
                allow_label=False,
                context=f"{stmt.mnemonic} unsigned 16-bit shift immediate",
                radix=radix,
            )
            _check_range(
                val,
                UIMM16_MIN,
                UIMM16_MAX,
                f"{stmt.mnemonic} unsigned 16-bit shift immediate",
                raw_op,
                stmt.line_no,
            )
            word2 = val & 0xFFFF
        elif kind == "addr12":
            val = _resolve_int_or_label(
                raw_op,
                symbols,
                stmt.line_no,
                allow_label=True,
                context=f"{stmt.mnemonic} target word address",
                radix=radix,
            )
            _check_range(
                val,
                0,
                MAX_WORD_ADDR,
                f"{stmt.mnemonic} target word address",
                raw_op,
                stmt.line_no,
            )
            word2 = val & 0xFFFF
        elif kind == "mem":
            mem_match = _MEM_OPERAND_RE.match(raw_op)
            if not mem_match:
                raise AssemblerError(
                    stmt.line_no,
                    f"malformed memory operand '{raw_op}' (expected offset(Rsrc))",
                )
            offset_raw, base_reg_raw = mem_match.groups()
            off_val = _resolve_int_or_label(
                offset_raw,
                symbols,
                stmt.line_no,
                allow_label=True,
                context=f"{stmt.mnemonic} 16-bit offset",
                radix=radix,
            )
            _check_range(
                off_val,
                IMM16_MIN,
                IMM16_MAX,
                f"{stmt.mnemonic} 16-bit offset",
                offset_raw,
                stmt.line_no,
            )
            regs.append(_parse_register(base_reg_raw, stmt.line_no))
            word2 = off_val & 0xFFFF
        else:
            raise AssemblerError(stmt.line_no, f"internal error: unhandled operand kind '{kind}'")

    rdst = regs[spec.rdst_from] if spec.rdst_from is not None else 0
    rsrc1 = regs[spec.rsrc1_from] if spec.rsrc1_from is not None else 0
    rsrc2 = regs[spec.rsrc2_from] if spec.rsrc2_from is not None else 0
    idx = idx_bit if spec.has_idx else 0

    word1 = (
        ((spec.opcode & 0x1F) << 27)
        | ((rdst & 0x7) << 24)
        | ((rsrc1 & 0x7) << 21)
        | ((rsrc2 & 0x7) << 18)
        | ((idx & 0x1) << 17)
    )

    if spec.length == 1:
        return [word1]
    assert word2 is not None
    return [word1, word2]


def _pass2(statements: Sequence[_Statement], symbols: Dict[str, int], radix: str = "dec") -> List[int]:
    """Encode all statements into a 4096-word memory array padded with zeros."""
    memory = [0] * MEM_WORDS
    for stmt in statements:
        if stmt.kind == "WORD":
            args = _split_operands(stmt.operand_text, 1, ".word", stmt.line_no)
            val = _resolve_int_or_label(
                args[0],
                symbols,
                stmt.line_no,
                allow_label=True,
                context=".word value",
                radix=radix,
            )
            _check_range(val, WORD32_MIN, WORD32_MAX, ".word 32-bit value", args[0], stmt.line_no)
            memory[stmt.address] = val & 0xFFFFFFFF
        else:
            encoded = _encode_instruction(stmt, symbols, radix)
            for offset, word in enumerate(encoded):
                memory[stmt.address + offset] = word & 0xFFFFFFFF
    return memory


def _check_radix(radix: str) -> str:
    if radix not in RADIXES:
        raise ValueError(f"unknown number mode {radix!r}: use 'dec' or 'hex'")
    return radix


def assemble_text(source: str, radix: str = "dec") -> List[int]:
    """Assemble assembly source text into a list of 4096 32-bit unsigned integers.

    radix "dec" (default) keeps the original decimal syntax; "hex" reads every
    number as hexadecimal and accepts bare data words (the TA test-case format).
    """
    _check_radix(radix)
    symbols, statements = _pass1(source, radix)
    return _pass2(statements, symbols, radix)


def format_mem_image(words: Sequence[int]) -> str:
    """Format a 4096-word array as plain ASCII .mem lines (8 uppercase hex digits each)."""
    if len(words) != MEM_WORDS:
        raise ValueError(f"expected {MEM_WORDS} words, got {len(words)}")
    return "\n".join(f"{word & 0xFFFFFFFF:08X}" for word in words) + "\n"


def _paths_refer_to_same_file(in_path: Path, out_path: Path) -> bool:
    """Return True if in_path and out_path resolve to the same filesystem entry."""
    in_real = os.path.normcase(os.path.realpath(in_path))
    out_real = os.path.normcase(os.path.realpath(out_path))
    if in_real == out_real:
        return True
    if in_path.exists() and out_path.exists():
        try:
            return os.path.samefile(in_path, out_path)
        except OSError:
            return False
    return False


def assemble_file(input_path: Path | str, output_path: Path | str, radix: str = "dec") -> List[int]:
    """Assemble input_path and atomically write the 4096-line .mem image to output_path."""
    in_path = Path(input_path)
    out_path = Path(output_path)

    if _paths_refer_to_same_file(in_path, out_path):
        raise ValueError(
            f"input and output paths must not refer to the same file: '{out_path}'"
        )

    source = in_path.read_text(encoding="utf-8")
    words = assemble_text(source, radix)
    image_text = format_mem_image(words)

    out_path.parent.mkdir(parents=True, exist_ok=True)
    tmp_fd, tmp_name = tempfile.mkstemp(
        prefix=".tmp_mem_",
        suffix=".mem",
        dir=str(out_path.parent),
        text=True,
    )
    try:
        with os.fdopen(tmp_fd, "w", encoding="ascii", newline="\n") as handle:
            handle.write(image_text)
        os.replace(tmp_name, out_path)
    except Exception:
        if os.path.exists(tmp_name):
            os.unlink(tmp_name)
        raise

    return words


def _build_arg_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        prog="assembler.py",
        description=(
            "Two-pass assembler for the CMPS 301 6-stage pipelined processor "
            "(emits a 4096-line plain-ASCII .mem simulation image)."
        ),
    )
    parser.add_argument("input", help="Path to input assembly source file (.asm)")
    parser.add_argument(
        "output_pos",
        nargs="?",
        metavar="output",
        help="Optional positional output .mem file path (or use -o/--output)",
    )
    parser.add_argument(
        "-o",
        "--output",
        dest="output_opt",
        help="Path to output .mem image file (e.g., build/smoke.mem)",
    )
    parser.add_argument(
        "--hex",
        action="store_true",
        help=(
            "TA format: every number is hexadecimal (with or without 0x), including "
            ".ORG, data words, branch targets, offsets and immediates; a line holding "
            "only a number is a data word. Without --hex numbers are decimal unless "
            "written 0x..."
        ),
    )
    return parser


def main(argv: Optional[Sequence[str]] = None) -> int:
    parser = _build_arg_parser()
    args = parser.parse_args(argv)

    if args.output_pos and args.output_opt:
        print("error: specify output path either positionally or with -o/--output, not both", file=sys.stderr)
        return 2
    output_target = args.output_opt or args.output_pos
    if not output_target:
        print("error: missing output .mem path (use -o <path> or provide output argument)", file=sys.stderr)
        return 2

    in_path = Path(args.input)
    if not in_path.is_file():
        print(f"error: input file not found: {in_path}", file=sys.stderr)
        return 1

    try:
        assemble_file(in_path, Path(output_target), "hex" if args.hex else "dec")
    except AssemblerError as err:
        print(f"{in_path}:{err.line_no}: error: {err.detail}", file=sys.stderr)
        return 1
    except (OSError, ValueError) as err:
        print(f"error: {err}", file=sys.stderr)
        return 1

    return 0


if __name__ == "__main__":
    sys.exit(main())
