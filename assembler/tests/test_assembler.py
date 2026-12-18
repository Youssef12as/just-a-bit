"""Independent expected-word and error-handling tests for the CMPS 301 assembler.

Expected machine words in this suite are hand-derived directly from
docs/architecture/01_isa_and_control_unit.md without calling production encoding
helpers or reading production opcode tables.
"""

from __future__ import annotations

import io
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import textwrap
import unittest
from contextlib import redirect_stderr

REPO_ROOT = Path(__file__).resolve().parents[2]
if str(REPO_ROOT) not in sys.path:
    sys.path.insert(0, str(REPO_ROOT))

from assembler.assembler import (
    AssemblerError,
    assemble_file,
    assemble_text,
    format_mem_image,
    main,
)

SMOKE_ASM = REPO_ROOT / "assembler" / "examples" / "smoke.asm"
SHOWCASE_ASM = REPO_ROOT / "assembler" / "examples" / "isa_showcase.asm"
HEX_LINE_RE = re.compile(r"^[0-9A-F]{8}$")


def _assemble_hex_lines(source: str) -> list[str]:
    words = assemble_text(source)
    text = format_mem_image(words)
    assert text.endswith("\n")
    return text[:-1].split("\n")


class TestSharedImageAndSmoke(unittest.TestCase):
    """Verify the shared 4096-line .mem contract and the four compatibility words."""

    def test_smoke_example_exact_image_and_four_sample_words(self) -> None:
        with tempfile.TemporaryDirectory() as tmpdir:
            out_mem = Path(tmpdir) / "smoke.mem"
            assemble_file(SMOKE_ASM, out_mem)
            raw = out_mem.read_bytes()

        # Plain ASCII, LF-separated, 4096 lines of 8 uppercase hex chars (+1 newline each = 9 bytes/line)
        self.assertEqual(len(raw), 4096 * 9)
        lines = raw.decode("ascii").splitlines()
        self.assertEqual(len(lines), 4096)
        for addr, line in enumerate(lines):
            self.assertRegex(line, HEX_LINE_RE, f"bad format at address {addr}")

        self.assertEqual(lines[0], "00000004")
        self.assertEqual(lines[1:4], ["00000000", "00000000", "00000000"])
        self.assertEqual(
            lines[4:8],
            [
                "29000000",  # IN R1
                "42240000",  # ADD R2, R1, R1
                "30400000",  # OUT R2
                "08000000",  # HLT
            ],
        )
        self.assertTrue(all(word == "00000000" for word in lines[8:]))

    def test_no_implicit_reset_vector_or_address_shift(self) -> None:
        lines = _assemble_hex_lines("IN R1\nHLT\n")
        self.assertEqual(lines[0], "29000000")
        self.assertEqual(lines[1], "08000000")
        self.assertTrue(all(word == "00000000" for word in lines[2:]))

    def test_crlf_whitespace_comments_and_case_insensitivity(self) -> None:
        src = (
            "  ; leading comment\r\n"
            "\t.ORG   0x0\t// C-style comment\r\n"
            "\t.WoRd  Start_Here   # hash comment\r\n"
            "  .org 4\r\n"
            "Start_Here:\r\n"
            "\tin\tr1\r\n"
            "\tAdD   r2 , R1 , r1\r\n"
            "\tout  R2\r\n"
            "\thlt\r\n"
        )
        lines = _assemble_hex_lines(src)
        self.assertEqual(lines[0], "00000004")
        self.assertEqual(lines[4:8], ["29000000", "42240000", "30400000", "08000000"])

    def test_showcase_example_assembles_cleanly(self) -> None:
        with tempfile.TemporaryDirectory() as tmpdir:
            out_mem = Path(tmpdir) / "isa_showcase.mem"
            words = assemble_file(SHOWCASE_ASM, out_mem)
            self.assertEqual(len(words), 4096)
            self.assertTrue(out_mem.is_file())


class TestAll29InstructionsIndependent(unittest.TestCase):
    """Independent hand-computed hex checks for all 29 mnemonics and tricky field mappings."""

    def test_every_one_word_instruction(self) -> None:
        # 18 one-word instructions (INT tested with both index 0 and index 1 -> 19 words)
        program = textwrap.dedent(
            """\
            NOP
            HLT
            SETC
            NOT R5
            INC R3
            IN R1
            OUT R2
            MOV R4, R7
            ADD R2, R1, R1
            SUB R6, R5, R4
            AND R3, R2, R1
            CMP R5, R2
            SWAP R3, R6
            PUSH R7
            POP R7
            RET
            RTI
            INT 0
            INT 1
            """
        )
        expected = [
            "00000000",  # 00: NOP  (op=00000)
            "08000000",  # 01: HLT  (op=00001)
            "10000000",  # 02: SETC (op=00010)
            "1DA00000",  # 03: NOT R5 (op=00011, rd=101, r1=101, r2=000)
            "23600000",  # 04: INC R3 (op=00100, rd=011, r1=011, r2=000)
            "29000000",  # 05: IN R1  (op=00101, rd=001, r1=000, r2=000)
            "30400000",  # 06: OUT R2 (op=00110, rd=000, r1=010, r2=000)
            "3CE00000",  # 07: MOV R4, R7 (op=00111, rd=100, r1=111, r2=000)
            "42240000",  # 08: ADD R2, R1, R1 (op=01000, rd=010, r1=001, r2=001)
            "4EB00000",  # 09: SUB R6, R5, R4 (op=01001, rd=110, r1=101, r2=100)
            "53440000",  # 0A: AND R3, R2, R1 (op=01010, rd=011, r1=010, r2=001)
            "5DA80000",  # 0B: CMP R5, R2  (op=01011, rd=101, r1=101, r2=010)
            "63780000",  # 0C: SWAP R3, R6 (op=01100, rd=011, r1=011, r2=110) - 1 word!
            "681C0000",  # 0D: PUSH R7 (op=01101, rd=000, r1=000, r2=111) - Port 2!
            "77000000",  # 0E: POP R7  (op=01110, rd=111, r1=000, r2=000)
            "78000000",  # 0F: RET  (op=01111)
            "80000000",  # 10: RTI  (op=10000)
            "88000000",  # 11: INT 0 (op=10001, idx[17]=0)
            "88020000",  # 12: INT 1 (op=10001, idx[17]=1)
        ]
        lines = _assemble_hex_lines(program)
        self.assertEqual(lines[: len(expected)], expected)
        self.assertTrue(all(w == "00000000" for w in lines[len(expected) :]))

        # Unused bits [16:0] of every Word 1 must be 0, and no reserved opcodes may appear.
        for hex_word in expected:
            val = int(hex_word, 16)
            self.assertEqual(val & 0x0001FFFF, 0)
            self.assertNotIn((val >> 27) & 0x1F, {0x1B, 0x1E, 0x1F})

    def test_every_two_word_instruction(self) -> None:
        # 11 two-word instructions -> 22 consecutive words
        program = textwrap.dedent(
            """\
            IADD R4, R2, -5
            LDM R6, 0x1234
            SHR R5, 32
            SHL R3, 5
            LDD R1, -4(R7)
            STD R2, 16(R5)
            JZ 0x100
            JN 0x200
            JC 0x300
            JMP 0x400
            CALL 0x500
            """
        )
        expected = [
            # IADD R4, R2, -5 (op=10010, rd=100, r1=010, r2=000)
            "94400000",
            "0000FFFB",
            # LDM R6, 0x1234 (op=10011, rd=110, r1=000, r2=000)
            "9E000000",
            "00001234",
            # SHR R5, 32 (op=10100, rd=101, r1=101, r2=000; mirrored Rdst)
            "A5A00000",
            "00000020",
            # SHL R3, 5 (op=10101, rd=011, r1=011, r2=000; mirrored Rdst)
            "AB600000",
            "00000005",
            # LDD R1, -4(R7) (op=10110, rd=001, r1=111(base), r2=000)
            "B1E00000",
            "0000FFFC",
            # STD R2, 16(R5) (op=10111, rd=000, r1=101(base), r2=010(store data))
            "B8A80000",
            "00000010",
            # JZ 0x100 (op=11000)
            "C0000000",
            "00000100",
            # JN 0x200 (op=11001)
            "C8000000",
            "00000200",
            # JC 0x300 (op=11010)
            "D0000000",
            "00000300",
            # JMP 0x400 (op=11100)
            "E0000000",
            "00000400",
            # CALL 0x500 (op=11101)
            "E8000000",
            "00000500",
        ]
        lines = _assemble_hex_lines(program)
        self.assertEqual(lines[: len(expected)], expected)
        self.assertTrue(all(w == "00000000" for w in lines[len(expected) :]))

        # Check Word 1 unused [16:0]=0, Word 2 unused [31:16]=0, and no reserved opcodes.
        for i in range(0, len(expected), 2):
            w1 = int(expected[i], 16)
            w2 = int(expected[i + 1], 16)
            self.assertEqual(w1 & 0x0001FFFF, 0)
            self.assertEqual(w2 & 0xFFFF0000, 0)
            self.assertNotIn((w1 >> 27) & 0x1F, {0x1B, 0x1E, 0x1F})

    def test_r0_and_r7_register_extremes(self) -> None:
        program = textwrap.dedent(
            """\
            NOT R0
            NOT R7
            IN R0
            IN R7
            OUT R0
            OUT R7
            PUSH R0
            PUSH R7
            ADD R0, R7, R0
            ADD R7, R0, R7
            ADD R7, R7, R7
            STD R7, 0(R0)
            STD R0, 0(R7)
            """
        )
        expected = [
            "18000000",  # NOT R0
            "1FE00000",  # NOT R7
            "28000000",  # IN R0
            "2F000000",  # IN R7
            "30000000",  # OUT R0
            "30E00000",  # OUT R7
            "68000000",  # PUSH R0
            "681C0000",  # PUSH R7
            "40E00000",  # ADD R0, R7, R0
            "471C0000",  # ADD R7, R0, R7
            "47FC0000",  # ADD R7, R7, R7
            "B81C0000",  # STD R7, 0(R0): base R0->[23:21]=000, data R7->[20:18]=111
            "00000000",
            "B8E00000",  # STD R0, 0(R7): base R7->[23:21]=111, data R0->[20:18]=000
            "00000000",
        ]
        lines = _assemble_hex_lines(program)
        self.assertEqual(lines[: len(expected)], expected)


class TestLabelsAddressesAndBoundaries(unittest.TestCase):
    """Test forward/backward labels across mixed 1W/2W instructions and numeric bounds."""

    def test_mixed_length_label_resolution_and_non_monotonic_org(self) -> None:
        program = textwrap.dedent(
            """\
            .org 0x010
            entry:
                LDM R1, -1          ; addr 0x010..0x011 (2 words)
                SWAP R1, R2         ; addr 0x012        (1 word)
            loop_top:
                IADD R1, R1, 1      ; addr 0x013..0x014 (2 words)
                INT 1               ; addr 0x015        (1 word)
                JZ done_label       ; addr 0x016..0x017 (2 words) -> forward ref 0x01A
                JMP loop_top        ; addr 0x018..0x019 (2 words) -> backward ref 0x013
            done_label:
            alias_done: HLT         ; addr 0x01A        (1 word)

            ; Place vector table afterwards using backward .org
            .org 0
                .word entry
                .word alias_done
            """
        )
        lines = _assemble_hex_lines(program)
        self.assertEqual(lines[0], "00000010")
        self.assertEqual(lines[1], "0000001A")
        self.assertEqual(
            lines[0x010:0x01B],
            [
                "99000000",
                "0000FFFF",  # LDM R1, -1
                "61280000",  # SWAP R1, R2 (op=01100, rd=001, r1=001, r2=010)
                "91200000",
                "00000001",  # IADD R1, R1, 1
                "88020000",  # INT 1
                "C0000000",
                "0000001A",  # JZ done_label (0x01A)
                "E0000000",
                "00000013",  # JMP loop_top (0x013)
                "08000000",  # HLT
            ],
        )

    def test_handout_spacing_and_labels_in_ldm_and_ldd_offsets(self) -> None:
        program = textwrap.dedent(
            """\
            first:second:IADD R3, R1 ,0x000A
            LDM R2, table_word
            LDD R4, table_word ( R0 )
            HLT
            .org 0x020
            table_word: .word 0xCAFEBABE
            """
        )
        lines = _assemble_hex_lines(program)
        self.assertEqual(
            lines[0:7],
            [
                "93200000",
                "0000000A",  # IADD R3, R1 ,0x000A
                "9A000000",
                "00000020",  # LDM R2, table_word
                "B4000000",
                "00000020",  # LDD R4, table_word ( R0 )
                "08000000",  # HLT
            ],
        )
        self.assertEqual(lines[0x020], "CAFEBABE")

    def test_immediate_shift_address_and_word_boundaries(self) -> None:
        program = textwrap.dedent(
            """\
            IADD R0, R0, -32768
            IADD R0, R0, 32767
            LDM R1, -0x8000
            LDM R1, 0xFFFF
            LDD R2, -32768(R3)
            STD R2, 65535(R3)
            SHR R4, 0
            SHR R4, 31
            SHR R4, 32
            SHL R4, 33
            SHL R4, 0xFFFF
            JMP 0
            CALL 4095
            .word -2147483648
            .word -1
            .word 0xFFFFFFFF
            .org 4095
            HLT
            """
        )
        lines = _assemble_hex_lines(program)
        self.assertEqual(lines[0:2], ["90000000", "00008000"])
        self.assertEqual(lines[2:4], ["90000000", "00007FFF"])
        self.assertEqual(lines[4:6], ["99000000", "00008000"])
        self.assertEqual(lines[6:8], ["99000000", "0000FFFF"])
        self.assertEqual(lines[8:10], ["B2600000", "00008000"])
        self.assertEqual(lines[10:12], ["B8680000", "0000FFFF"])
        self.assertEqual(lines[12:14], ["A4800000", "00000000"])
        self.assertEqual(lines[14:16], ["A4800000", "0000001F"])
        self.assertEqual(lines[16:18], ["A4800000", "00000020"])
        self.assertEqual(lines[18:20], ["AC800000", "00000021"])
        self.assertEqual(lines[20:22], ["AC800000", "0000FFFF"])
        self.assertEqual(lines[22:24], ["E0000000", "00000000"])
        self.assertEqual(lines[24:26], ["E8000000", "00000FFF"])
        self.assertEqual(lines[26:29], ["80000000", "FFFFFFFF", "FFFFFFFF"])
        self.assertEqual(lines[4095], "08000000")


class TestErrorHandlingAndAtomicity(unittest.TestCase):
    """Verify line-numbered errors, nonzero CLI exit codes, and no partial image output."""

    def _assert_error_at_line(self, source: str, expected_line: int, substr: str) -> None:
        with self.assertRaises(AssemblerError) as ctx:
            assemble_text(source)
        self.assertEqual(ctx.exception.line_no, expected_line)
        self.assertIn(substr.lower(), str(ctx.exception).lower())

    def test_unknown_mnemonic_and_directive(self) -> None:
        self._assert_error_at_line("NOP\nFOOBAR R1\n", 2, "unknown mnemonic")
        self._assert_error_at_line("NOP\nSPARE 0\n", 2, "unknown mnemonic")
        self._assert_error_at_line(".byte 1\n", 1, "unknown directive")

    def test_malformed_operands(self) -> None:
        self._assert_error_at_line("NOP R1\n", 1, "no operands")
        self._assert_error_at_line("IN\n", 1, "expects 1 operand")
        self._assert_error_at_line("ADD R1, R2\n", 1, "expects 3 operand")
        self._assert_error_at_line("ADD R1, R2, R3,\n", 1, "malformed operand")
        self._assert_error_at_line("LDD R1, (R2)\n", 1, "malformed memory operand")
        self._assert_error_at_line("STD R1, 4()\n", 1, "malformed memory operand")
        self._assert_error_at_line("STD R1, 4 R2\n", 1, "malformed memory operand")
        self._assert_error_at_line("LDM R1, R2\n", 1, "got register")
        self._assert_error_at_line("JMP R3\n", 1, "got register")
        self._assert_error_at_line("LDM R1, 0x1G\n", 1, "invalid")

    def test_invalid_registers(self) -> None:
        self._assert_error_at_line("NOP\nIN R8\n", 2, "invalid register")
        self._assert_error_at_line("OUT R-1\n", 1, "invalid register")
        self._assert_error_at_line("INC R00\n", 1, "invalid register")
        self._assert_error_at_line("PUSH SP\n", 1, "invalid register")
        self._assert_error_at_line("LDD R1, 0(R9)\n", 1, "invalid register")

    def test_bad_int_indices(self) -> None:
        self._assert_error_at_line("INT -1\n", 1, "out of range")
        self._assert_error_at_line("NOP\nINT 2\n", 2, "out of range")
        self._assert_error_at_line("INT R0\n", 1, "got register")
        self._assert_error_at_line("lbl:\nINT lbl\n", 2, "labels are not permitted")

    def test_duplicate_undefined_and_invalid_labels(self) -> None:
        self._assert_error_at_line("dup: NOP\nHLT\ndup: RET\n", 3, "duplicate label")
        self._assert_error_at_line("NOP\nJMP nowhere\n", 2, "undefined label")
        self._assert_error_at_line(".word missing_sym\n", 1, "undefined label")
        self._assert_error_at_line("R1: NOP\n", 1, "collides with reserved")
        self._assert_error_at_line("ADD: NOP\n", 1, "collides with reserved")
        self._assert_error_at_line("123bad: NOP\n", 1, "invalid label")
        self._assert_error_at_line(": NOP\n", 1, "empty label")
        self._assert_error_at_line("bad: .org 4\n", 1, "not allowed on '.org'")

    def test_address_overlaps(self) -> None:
        # Direct 1-word overlap
        self._assert_error_at_line(".org 4\nNOP\n.org 4\nHLT\n", 4, "overlap")
        # 1-word instruction colliding with Word 2 of an earlier 2-word instruction
        self._assert_error_at_line(".org 10\nLDM R1, 5\n.org 11\nNOP\n", 4, "overlap")
        # Word 2 of a 2-word instruction colliding with an earlier word at address 11
        self._assert_error_at_line(".org 11\nNOP\n.org 10\nLDM R1, 5\n", 4, "overlap")

    def test_field_overflow_and_out_of_range(self) -> None:
        self._assert_error_at_line("IADD R1, R2, -32769\n", 1, "out of range")
        self._assert_error_at_line("IADD R1, R2, 65536\n", 1, "out of range")
        self._assert_error_at_line("LDM R1, 0x10000\n", 1, "out of range")
        self._assert_error_at_line("LDD R1, -32769(R2)\n", 1, "out of range")
        self._assert_error_at_line("STD R1, 0x10000(R2)\n", 1, "out of range")
        self._assert_error_at_line("SHL R1, -1\n", 1, "out of range")
        self._assert_error_at_line("SHR R1, 65536\n", 1, "out of range")
        self._assert_error_at_line("JMP -1\n", 1, "out of range")
        self._assert_error_at_line("CALL 4096\n", 1, "out of range")
        self._assert_error_at_line(".org -1\n", 1, "out of range")
        self._assert_error_at_line(".org 4096\n", 1, "out of range")
        self._assert_error_at_line(".word 0x100000000\n", 1, "out of range")
        self._assert_error_at_line(".word -2147483649\n", 1, "out of range")

    def test_two_word_instruction_crossing_end_of_ram_and_past_end(self) -> None:
        self._assert_error_at_line(
            ".org 4095\nLDM R1, 1\n",
            2,
            "crosses end of 4096-word ram",
        )
        self._assert_error_at_line(
            ".org 4095\nNOP\nHLT\n",
            3,
            "exceeds 4096-word ram",
        )

    def test_cli_failure_returns_nonzero_reports_line_and_leaves_no_partial_file(self) -> None:
        with tempfile.TemporaryDirectory() as tmpdir:
            tmp = Path(tmpdir)
            bad_asm = tmp / "invalid.asm"
            out_mem = tmp / "out" / "bad.mem"
            bad_asm.write_text("NOP\nIN R1\nADD R9, R1, R1\nHLT\n", encoding="utf-8")

            err_buf = io.StringIO()
            with redirect_stderr(err_buf):
                rc = main([str(bad_asm), "-o", str(out_mem)])

            self.assertNotEqual(rc, 0)
            self.assertIn(":3: error:", err_buf.getvalue())
            self.assertFalse(out_mem.exists())

            # Also verify standalone script invocation as a subprocess
            proc = subprocess.run(
                [
                    sys.executable,
                    str(REPO_ROOT / "assembler" / "assembler.py"),
                    str(bad_asm),
                    "-o",
                    str(out_mem),
                ],
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertNotEqual(proc.returncode, 0)
            self.assertIn(":3: error:", proc.stderr)
            self.assertFalse(out_mem.exists())

    def test_rejects_same_input_and_output_file_across_relative_and_absolute_paths(self) -> None:
        original_source = ".org 0\n.word start\n.org 4\nstart: IN R1\nHLT\n"

        with tempfile.TemporaryDirectory() as tmpdir:
            tmp = Path(tmpdir)
            sub = tmp / "nested"
            sub.mkdir()
            src_file = tmp / "program.asm"
            src_file.write_text(original_source, encoding="utf-8")

            # 1. Direct assemble_file() call with identical path
            with self.assertRaises(ValueError) as ctx:
                assemble_file(src_file, src_file)
            self.assertIn("same file", str(ctx.exception).lower())
            self.assertEqual(src_file.read_text(encoding="utf-8"), original_source)

            # 2. Equivalent relative vs absolute paths (including '..' traversal)
            prev_cwd = Path.cwd()
            try:
                os.chdir(sub)
                rel_in = Path("..") / "program.asm"
                rel_dot_out = Path(".") / ".." / "program.asm"

                with self.assertRaises(ValueError):
                    assemble_file(rel_in, src_file.resolve())
                self.assertEqual(src_file.read_text(encoding="utf-8"), original_source)

                err_buf = io.StringIO()
                with redirect_stderr(err_buf):
                    rc = main([str(rel_in), "-o", str(rel_dot_out)])
                self.assertNotEqual(rc, 0)
                self.assertIn("same file", err_buf.getvalue().lower())
                self.assertEqual(src_file.read_text(encoding="utf-8"), original_source)
            finally:
                os.chdir(prev_cwd)

            # 3. Exact CLI invocation from review: `python -m assembler program.asm -o program.asm`
            env = os.environ.copy()
            env["PYTHONPATH"] = str(REPO_ROOT) + (
                os.pathsep + env["PYTHONPATH"] if env.get("PYTHONPATH") else ""
            )
            for cli_args in (
                ["program.asm", "-o", "program.asm"],
                ["program.asm", "program.asm"],
                ["./program.asm", "-o", str(src_file.resolve())],
            ):
                proc = subprocess.run(
                    [sys.executable, "-m", "assembler", *cli_args],
                    cwd=str(tmp),
                    env=env,
                    capture_output=True,
                    text=True,
                    check=False,
                )
                self.assertNotEqual(proc.returncode, 0)
                self.assertIn("error:", proc.stderr.lower())
                self.assertIn("same file", proc.stderr.lower())
                self.assertEqual(src_file.read_text(encoding="utf-8"), original_source)

            # 4. Hardlink alias pointing to the same underlying file (if supported by OS/FS)
            hardlink_path = tmp / "alias_program.asm"
            try:
                os.link(src_file, hardlink_path)
            except OSError:
                hardlink_path = None

            if hardlink_path is not None:
                with self.assertRaises(ValueError):
                    assemble_file(src_file, hardlink_path)
                self.assertEqual(src_file.read_text(encoding="utf-8"), original_source)


class TestHexMode(unittest.TestCase):
    """TA format (--hex): every number is hexadecimal; bare numbers are data words.

    Expected words are hand-derived from doc 01: word 1 = opcode<<27 | Rdst<<24 |
    Rsrc1<<21 | Rsrc2<<18 | idx<<17, word 2 = the 16-bit field.
    """

    TA_STYLE = textwrap.dedent("""\
        # all numbers in hex format
        # this is a commented line

        .ORG 0  #this is the reset address
        200

        .ORG 1  #hardware interrupt vector
        0C00
        .ORG 2
        800
        .ORG 3  #INT1
        0A00

        .ORG 200
        LDM R3, FFFC
        IADD R5,R3,2     #two words
        SHL  R2,0F
        LDD R3, 51(R0)
        STD R2, 50(R0)
        loop:
        JZ  30
        JMP loop
        INT 1
        .ORG 800
        RTI
        """)

    def _hex(self, source: str) -> list[int]:
        return assemble_text(source, "hex")

    def test_reset_and_interrupt_vectors_are_hex_data_words(self) -> None:
        mem = self._hex(self.TA_STYLE)
        self.assertEqual(mem[0], 0x200)
        self.assertEqual(mem[1], 0xC00)
        self.assertEqual(mem[2], 0x800)
        self.assertEqual(mem[3], 0xA00)
        self.assertEqual(mem[0x800], 0x10 << 27)  # RTI at hex .ORG 800

    def test_every_number_kind_is_hex_including_digit_only_values(self) -> None:
        mem = self._hex(self.TA_STYLE)
        # LDM R3, FFFC at 0x200
        self.assertEqual(mem[0x200], (0x13 << 27) | (3 << 24))
        self.assertEqual(mem[0x201], 0xFFFC)
        # IADD R5,R3,2: immediate 2
        self.assertEqual(mem[0x202], (0x12 << 27) | (5 << 24) | (3 << 21))
        self.assertEqual(mem[0x203], 0x0002)
        # SHL R2,0F: count 15
        self.assertEqual(mem[0x204], (0x15 << 27) | (2 << 24) | (2 << 21))
        self.assertEqual(mem[0x205], 0x000F)
        # LDD R3, 51(R0): offset 0x51, not 51 decimal
        self.assertEqual(mem[0x206], (0x16 << 27) | (3 << 24) | (0 << 21))
        self.assertEqual(mem[0x207], 0x0051)
        # STD R2, 50(R0): base R0 in Rsrc1, data R2 in Rsrc2
        self.assertEqual(mem[0x208], (0x17 << 27) | (0 << 21) | (2 << 18))
        self.assertEqual(mem[0x209], 0x0050)
        # JZ 30: target 0x030; label loop still resolves
        self.assertEqual(mem[0x20A], 0x18 << 27)
        self.assertEqual(mem[0x20B], 0x0030)
        self.assertEqual(mem[0x20C], 0x1C << 27)
        self.assertEqual(mem[0x20D], 0x020A)
        self.assertEqual(mem[0x20E], (0x11 << 27) | (1 << 17))

    def test_same_digits_differ_between_modes(self) -> None:
        dec = assemble_text(".org 10\nLDM R1, 10\n.word 20\n")
        hexm = self._hex(".org 10\nLDM R1, 10\n.word 20\n")
        self.assertEqual(dec[10 + 1], 10)
        self.assertEqual(dec[12], 20)
        self.assertEqual(hexm[0x10 + 1], 0x10)
        self.assertEqual(hexm[0x12], 0x20)
        self.assertEqual(sum(1 for w in dec if w), 3)
        self.assertEqual(sum(1 for w in hexm if w), 3)

    def test_negative_values_and_explicit_prefix(self) -> None:
        mem = self._hex("IADD R1,R1,-1\nLDM R2,-10\n.word -1\n0x7F\nLDD R3,-2(R4)\n")
        self.assertEqual(mem[1], 0xFFFF)
        self.assertEqual(mem[3], 0xFFF0)          # -0x10
        self.assertEqual(mem[4], 0xFFFFFFFF)
        self.assertEqual(mem[5], 0x7F)
        self.assertEqual(mem[7], 0xFFFE)

    def test_ranges_are_checked_on_the_hex_value(self) -> None:
        with self.assertRaises(AssemblerError):
            self._hex("LDM R1, 10000\n")              # 0x10000 > 0xFFFF
        with self.assertRaises(AssemblerError):
            self._hex(".ORG 1000\n")                  # 0x1000 > 0xFFF
        with self.assertRaises(AssemblerError):
            self._hex("JMP 1000\n")
        with self.assertRaises(AssemblerError):
            self._hex("INT 2\n")
        self.assertEqual(self._hex(".ORG FFF\n1\n")[0xFFF], 1)

    def test_decimal_mode_is_unchanged(self) -> None:
        # Bare numbers are still errors and digit-only values are decimal.
        with self.assertRaises(AssemblerError) as ctx:
            assemble_text(".org 0\n200\n")
        self.assertIn("unknown mnemonic", str(ctx.exception))
        self.assertEqual(assemble_text("LDM R1, 0x10\n")[1], 0x10)
        with self.assertRaises(AssemblerError):
            assemble_text("LDM R1, FFFC\n")
        with self.assertRaises(ValueError):
            assemble_text("NOP\n", "octal")

    def test_labels_that_read_as_hex_are_rejected(self) -> None:
        with self.assertRaises(AssemblerError) as ctx:
            self._hex("BEEF:\nNOP\n")
        self.assertIn("hexadecimal", str(ctx.exception))
        # Accepted in decimal mode, where BEEF is not a number.
        self.assertEqual(assemble_text("BEEF:\nJMP BEEF\n")[1], 0)
        self.assertEqual(self._hex("main:\nJMP main\n")[1], 0)

    def test_mnemonic_spelled_with_hex_letters_stays_an_instruction(self) -> None:
        mem = self._hex("ADD R1,R2,R3\n")
        self.assertEqual(mem[0], (0x08 << 27) | (1 << 24) | (2 << 21) | (3 << 18))

    def test_cli_hex_flag(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            src = Path(tmp) / "ta case.asm"
            out = Path(tmp) / "out.mem"
            src.write_text(self.TA_STYLE, encoding="utf-8")
            err = io.StringIO()
            with redirect_stderr(err):
                self.assertEqual(main([str(src), "-o", str(out)]), 1)
            self.assertFalse(out.exists())
            self.assertEqual(main([str(src), "-o", str(out), "--hex"]), 0)
            lines = out.read_text(encoding="ascii").splitlines()
            self.assertEqual(len(lines), 4096)
            self.assertEqual(lines[0], "00000200")


if __name__ == "__main__":
    unittest.main()
