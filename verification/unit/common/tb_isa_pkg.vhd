-------------------------------------------------------------------------------
-- tb_isa_pkg: checks isa_pkg against values written out independently here.
--
--   * header field positions (word and header numbering) and their tiling;
--   * all 32 opcode values: 29 instructions plus reserved 0x1B, 0x1E, 0x1F,
--     each opcode used exactly once;
--   * the eight ALU function codes;
--   * whole header words assembled from the package constants, compared with
--     words encoded by hand from docs/architecture/01 section 1.
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.cpu_types_pkg.all;
use work.isa_pkg.all;
use work.tb_util_pkg.all;

entity tb_isa_pkg is
end entity tb_isa_pkg;

architecture sim of tb_isa_pkg is

  type opcode_list_t is array (natural range <>) of opcode_t;
  type alu_list_t    is array (natural range <>) of alu_op_t;

  -- The 29 instructions, in docs/architecture/01 table order.
  constant INSTRUCTIONS : opcode_list_t(0 to 28) := (
    OPC_NOP,  OPC_HLT,  OPC_SETC, OPC_NOT,  OPC_INC,  OPC_IN,   OPC_OUT,
    OPC_MOV,  OPC_ADD,  OPC_SUB,  OPC_AND,  OPC_CMP,  OPC_SWAP, OPC_PUSH,
    OPC_POP,  OPC_RET,  OPC_RTI,  OPC_INT,  OPC_IADD, OPC_LDM,  OPC_SHR,
    OPC_SHL,  OPC_LDD,  OPC_STD,  OPC_JZ,   OPC_JN,   OPC_JC,   OPC_JMP,
    OPC_CALL);

  constant RESERVED : opcode_list_t(0 to 2) := (OPC_RSVD_1B, OPC_RSVD_1E, OPC_RSVD_1F);

  constant ALU_CODES : alu_list_t(0 to 7) := (
    ALU_ADD, ALU_SUB, ALU_AND, ALU_NOT, ALU_SHR, ALU_SHL, ALU_PASS_A, ALU_PASS_B);

  -- Assembles a header word from the package's field positions.
  function header_word(op  : opcode_t;
                       rd  : natural;
                       rs1 : natural;
                       rs2 : natural;
                       idx : std_logic) return word_t is
    variable w : word_t := (others => '0');
  begin
    w(WORD_OPCODE_HI downto WORD_OPCODE_LO) := op;
    w(WORD_RDST_HI   downto WORD_RDST_LO)   := std_logic_vector(to_unsigned(rd,  REG_IDX_WIDTH));
    w(WORD_RSRC1_HI  downto WORD_RSRC1_LO)  := std_logic_vector(to_unsigned(rs1, REG_IDX_WIDTH));
    w(WORD_RSRC2_HI  downto WORD_RSRC2_LO)  := std_logic_vector(to_unsigned(rs2, REG_IDX_WIDTH));
    w(WORD_IDX_BIT)                         := idx;
    return w;
  end function;

  procedure check_opcode(actual : opcode_t; expected_hex : natural; name : string) is
  begin
    check_equal(to_integer(unsigned(actual)), expected_hex, "opcode " & name);
  end procedure;

begin

  main : process
    variable seen      : integer_vector(0 to 31) := (others => 0);
    variable alu_seen  : integer_vector(0 to 7)  := (others => 0);
    variable covered   : integer_vector(0 to HEADER_WIDTH-1) := (others => 0);
    variable op        : opcode_t;
    variable hdr       : header_t;
    variable w         : word_t;

    procedure mark_field(hi, lo : natural) is
    begin
      for b in lo to hi loop
        covered(b) := covered(b) + 1;
      end loop;
    end procedure;
  begin
    ---------------------------------------------------------------------------
    -- Widths
    ---------------------------------------------------------------------------
    check_equal(OPCODE_WIDTH, 5,  "OPCODE_WIDTH");
    check_equal(HEADER_WIDTH, 15, "HEADER_WIDTH");
    check_equal(ALU_OP_WIDTH, 3,  "ALU_OP_WIDTH");
    check_equal(op'length,  5,  "opcode_t'length");
    check_equal(op'left,    4,  "opcode_t'left");
    check_equal(op'right,   0,  "opcode_t'right");
    check_equal(hdr'length, 15, "header_t'length");
    check_equal(hdr'left,   14, "header_t'left");
    check_equal(hdr'right,  0,  "header_t'right");
    check_equal(ALU_PASS_A'length, 3, "alu_op_t'length");

    ---------------------------------------------------------------------------
    -- Field positions, word numbering (docs/architecture/01 section 1.1)
    ---------------------------------------------------------------------------
    check_equal(WORD_HEADER_HI, 31, "WORD_HEADER_HI");
    check_equal(WORD_HEADER_LO, 17, "WORD_HEADER_LO");
    check_equal(WORD_OPCODE_HI, 31, "WORD_OPCODE_HI");
    check_equal(WORD_OPCODE_LO, 27, "WORD_OPCODE_LO");
    check_equal(WORD_RDST_HI,   26, "WORD_RDST_HI");
    check_equal(WORD_RDST_LO,   24, "WORD_RDST_LO");
    check_equal(WORD_RSRC1_HI,  23, "WORD_RSRC1_HI");
    check_equal(WORD_RSRC1_LO,  21, "WORD_RSRC1_LO");
    check_equal(WORD_RSRC2_HI,  20, "WORD_RSRC2_HI");
    check_equal(WORD_RSRC2_LO,  18, "WORD_RSRC2_LO");
    check_equal(WORD_IDX_BIT,   17, "WORD_IDX_BIT");
    check_equal(WORD_IMM_HI,    15, "WORD_IMM_HI");
    check_equal(WORD_IMM_LO,    0,  "WORD_IMM_LO");

    -- Field positions, header numbering (docs/architecture/02 IF/ID map)
    check_equal(HDR_OPCODE_HI, 14, "HDR_OPCODE_HI");
    check_equal(HDR_OPCODE_LO, 10, "HDR_OPCODE_LO");
    check_equal(HDR_RDST_HI,   9,  "HDR_RDST_HI");
    check_equal(HDR_RDST_LO,   7,  "HDR_RDST_LO");
    check_equal(HDR_RSRC1_HI,  6,  "HDR_RSRC1_HI");
    check_equal(HDR_RSRC1_LO,  4,  "HDR_RSRC1_LO");
    check_equal(HDR_RSRC2_HI,  3,  "HDR_RSRC2_HI");
    check_equal(HDR_RSRC2_LO,  1,  "HDR_RSRC2_LO");
    check_equal(HDR_IDX_BIT,   0,  "HDR_IDX_BIT");

    -- The two numberings agree: header bit i is word bit i + WORD_HEADER_LO.
    check_equal(WORD_HEADER_HI - WORD_HEADER_LO + 1, HEADER_WIDTH, "header span = HEADER_WIDTH");
    check_equal(WORD_HEADER_HI, DATA_WIDTH - 1, "header ends at the word's MSB");
    check_equal(HDR_OPCODE_HI + WORD_HEADER_LO, WORD_OPCODE_HI, "opcode hi: header vs word");
    check_equal(HDR_OPCODE_LO + WORD_HEADER_LO, WORD_OPCODE_LO, "opcode lo: header vs word");
    check_equal(HDR_RDST_HI   + WORD_HEADER_LO, WORD_RDST_HI,   "Rdst hi: header vs word");
    check_equal(HDR_RDST_LO   + WORD_HEADER_LO, WORD_RDST_LO,   "Rdst lo: header vs word");
    check_equal(HDR_RSRC1_HI  + WORD_HEADER_LO, WORD_RSRC1_HI,  "Rsrc1 hi: header vs word");
    check_equal(HDR_RSRC1_LO  + WORD_HEADER_LO, WORD_RSRC1_LO,  "Rsrc1 lo: header vs word");
    check_equal(HDR_RSRC2_HI  + WORD_HEADER_LO, WORD_RSRC2_HI,  "Rsrc2 hi: header vs word");
    check_equal(HDR_RSRC2_LO  + WORD_HEADER_LO, WORD_RSRC2_LO,  "Rsrc2 lo: header vs word");
    check_equal(HDR_IDX_BIT   + WORD_HEADER_LO, WORD_IDX_BIT,   "idx: header vs word");

    -- Field widths match the shared widths.
    check_equal(HDR_OPCODE_HI - HDR_OPCODE_LO + 1, OPCODE_WIDTH,  "opcode field width");
    check_equal(HDR_RDST_HI   - HDR_RDST_LO   + 1, REG_IDX_WIDTH, "Rdst field width");
    check_equal(HDR_RSRC1_HI  - HDR_RSRC1_LO  + 1, REG_IDX_WIDTH, "Rsrc1 field width");
    check_equal(HDR_RSRC2_HI  - HDR_RSRC2_LO  + 1, REG_IDX_WIDTH, "Rsrc2 field width");
    check_equal(WORD_IMM_HI   - WORD_IMM_LO   + 1, IMM_WIDTH,     "immediate field width");

    -- The header fields tile header_t exactly once, with no gaps.
    mark_field(HDR_OPCODE_HI, HDR_OPCODE_LO);
    mark_field(HDR_RDST_HI,   HDR_RDST_LO);
    mark_field(HDR_RSRC1_HI,  HDR_RSRC1_LO);
    mark_field(HDR_RSRC2_HI,  HDR_RSRC2_LO);
    mark_field(HDR_IDX_BIT,   HDR_IDX_BIT);
    for b in covered'range loop
      check_equal(covered(b), 1, "header bit " & integer'image(b) & " owned by exactly one field");
    end loop;

    ---------------------------------------------------------------------------
    -- Opcode values (docs/architecture/01 section 3), written as hex integers
    ---------------------------------------------------------------------------
    check_opcode(OPC_NOP,  16#00#, "NOP");
    check_opcode(OPC_HLT,  16#01#, "HLT");
    check_opcode(OPC_SETC, 16#02#, "SETC");
    check_opcode(OPC_NOT,  16#03#, "NOT");
    check_opcode(OPC_INC,  16#04#, "INC");
    check_opcode(OPC_IN,   16#05#, "IN");
    check_opcode(OPC_OUT,  16#06#, "OUT");
    check_opcode(OPC_MOV,  16#07#, "MOV");
    check_opcode(OPC_ADD,  16#08#, "ADD");
    check_opcode(OPC_SUB,  16#09#, "SUB");
    check_opcode(OPC_AND,  16#0A#, "AND");
    check_opcode(OPC_CMP,  16#0B#, "CMP");
    check_opcode(OPC_SWAP, 16#0C#, "SWAP");
    check_opcode(OPC_PUSH, 16#0D#, "PUSH");
    check_opcode(OPC_POP,  16#0E#, "POP");
    check_opcode(OPC_RET,  16#0F#, "RET");
    check_opcode(OPC_RTI,  16#10#, "RTI");
    check_opcode(OPC_INT,  16#11#, "INT");
    check_opcode(OPC_IADD, 16#12#, "IADD");
    check_opcode(OPC_LDM,  16#13#, "LDM");
    check_opcode(OPC_SHR,  16#14#, "SHR");
    check_opcode(OPC_SHL,  16#15#, "SHL");
    check_opcode(OPC_LDD,  16#16#, "LDD");
    check_opcode(OPC_STD,  16#17#, "STD");
    check_opcode(OPC_JZ,   16#18#, "JZ");
    check_opcode(OPC_JN,   16#19#, "JN");
    check_opcode(OPC_JC,   16#1A#, "JC");
    check_opcode(OPC_JMP,  16#1C#, "JMP");
    check_opcode(OPC_CALL, 16#1D#, "CALL");
    -- Reserved codes
    check_opcode(OPC_RSVD_1B, 16#1B#, "reserved 1B");
    check_opcode(OPC_RSVD_1E, 16#1E#, "reserved 1E");
    check_opcode(OPC_RSVD_1F, 16#1F#, "reserved 1F");

    -- Uniqueness: 29 instructions + 3 reserved = 32 codes, each used once,
    -- so the 5-bit opcode space is covered with no aliasing.
    check_equal(INSTRUCTIONS'length, 29, "instruction count");
    check_equal(RESERVED'length,     3,  "reserved code count");
    for k in INSTRUCTIONS'range loop
      seen(to_integer(unsigned(INSTRUCTIONS(k)))) := seen(to_integer(unsigned(INSTRUCTIONS(k)))) + 1;
    end loop;
    for k in RESERVED'range loop
      seen(to_integer(unsigned(RESERVED(k)))) := seen(to_integer(unsigned(RESERVED(k)))) + 1;
    end loop;
    for code in seen'range loop
      check_equal(seen(code), 1, "uses of opcode " & integer'image(code));
    end loop;

    ---------------------------------------------------------------------------
    -- ALU function codes (docs/architecture/01 section 2)
    ---------------------------------------------------------------------------
    check_equal(ALU_ADD,    "000", "ALU_ADD");
    check_equal(ALU_SUB,    "001", "ALU_SUB");
    check_equal(ALU_AND,    "010", "ALU_AND");
    check_equal(ALU_NOT,    "011", "ALU_NOT");
    check_equal(ALU_SHR,    "100", "ALU_SHR");
    check_equal(ALU_SHL,    "101", "ALU_SHL");
    check_equal(ALU_PASS_A, "110", "ALU_PASS_A");
    check_equal(ALU_PASS_B, "111", "ALU_PASS_B");
    for k in ALU_CODES'range loop
      alu_seen(to_integer(unsigned(ALU_CODES(k)))) := alu_seen(to_integer(unsigned(ALU_CODES(k)))) + 1;
    end loop;
    for code in alu_seen'range loop
      check_equal(alu_seen(code), 1, "uses of ALU code " & integer'image(code));
    end loop;

    ---------------------------------------------------------------------------
    -- Whole words: package constants vs hand-encoded literals
    ---------------------------------------------------------------------------
    -- Shared compatibility example (field mapping per docs/architecture/01 1.2)
    check_equal(header_word(OPC_IN,  1, 0, 0, '0'), x"29000000", "IN R1");
    check_equal(header_word(OPC_ADD, 2, 1, 1, '0'), x"42240000", "ADD R2, R1, R1");
    check_equal(header_word(OPC_OUT, 0, 2, 0, '0'), x"30400000", "OUT R2");
    check_equal(header_word(OPC_HLT, 0, 0, 0, '0'), x"08000000", "HLT");
    -- Distinct register fields, so swapped field positions cannot cancel out.
    check_equal(header_word(OPC_ADD, 7, 6, 5, '0'), x"47D40000", "ADD R7, R6, R5");
    -- INT 1: idx is word bit 17.
    check_equal(header_word(OPC_INT, 0, 0, 0, '1'), x"88020000", "INT 1");

    -- Header slice of ADD R7, R6, R5 (word bits 31..17), in header numbering.
    w   := x"47D40000";
    hdr := w(WORD_HEADER_HI downto WORD_HEADER_LO);
    check_equal(hdr, "010001111101010", "header_t of ADD R7, R6, R5");
    check_equal(hdr(HDR_OPCODE_HI downto HDR_OPCODE_LO), "01000", "header opcode field");
    check_equal(hdr(HDR_RDST_HI   downto HDR_RDST_LO),   "111",   "header Rdst field");
    check_equal(hdr(HDR_RSRC1_HI  downto HDR_RSRC1_LO),  "110",   "header Rsrc1 field");
    check_equal(hdr(HDR_RSRC2_HI  downto HDR_RSRC2_LO),  "101",   "header Rsrc2 field");
    check(hdr(HDR_IDX_BIT) = '0', "header idx bit of ADD");

    w   := x"88020000";
    hdr := w(WORD_HEADER_HI downto WORD_HEADER_LO);
    check(hdr(HDR_IDX_BIT) = '1', "header idx bit of INT 1");
    check_equal(hdr(HDR_OPCODE_HI downto HDR_OPCODE_LO), "10001", "header opcode of INT 1");

    -- All header bits set: nothing may leak into bits 16..0.
    check_equal(header_word(OPC_CALL, 7, 7, 7, '1'), x"EFFE0000",
                "CALL with all register fields and idx set");

    tb_pass("tb_isa_pkg");
    wait;
  end process main;

end architecture sim;
