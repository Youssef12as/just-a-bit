-------------------------------------------------------------------------------
-- isa_pkg
--
-- Instruction encoding constants: header field positions, opcodes and ALU
-- function codes. Constants and subtypes only: no decoder, no control logic.
--
-- Source of truth: docs/architecture/01_isa_and_control_unit.md
--   section 1.1 (word layout), section 2 (ALU_Op), section 3 (opcode table).
--
-- Written in VHDL-93 so Quartus Prime Lite 16.1 accepts it with default
-- settings. Every constant is initialised with a literal (not deferred), so
-- the constants are locally static and may be used as case choices.
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;

package isa_pkg is

  -----------------------------------------------------------------------------
  -- Instruction word 1 (the header word), bit positions in the 32-bit word:
  --
  --   31      27 26   24 23   21 20   18  17   16             0
  --  +----------+-------+-------+-------+-----+----------------+
  --  |  opcode  | Rdst  | Rsrc1 | Rsrc2 | idx |  unused (0)    |
  --  +----------+-------+-------+-------+-----+----------------+
  --
  -- Only bits 31..17 (15 bits) are significant; they form header_t.
  -- Header numbering is word numbering minus WORD_HEADER_LO (17):
  --   header_t(i) = word(i + 17), i.e. header_t = word(31 downto 17).
  -----------------------------------------------------------------------------
  constant OPCODE_WIDTH   : positive := 5;
  constant HEADER_WIDTH   : positive := 15;

  subtype opcode_t is std_logic_vector(OPCODE_WIDTH-1 downto 0);
  subtype header_t is std_logic_vector(HEADER_WIDTH-1 downto 0);

  -- Word numbering: positions inside the 32-bit header word.
  constant WORD_HEADER_HI : natural := 31;
  constant WORD_HEADER_LO : natural := 17;
  constant WORD_OPCODE_HI : natural := 31;
  constant WORD_OPCODE_LO : natural := 27;
  constant WORD_RDST_HI   : natural := 26;
  constant WORD_RDST_LO   : natural := 24;
  constant WORD_RSRC1_HI  : natural := 23;
  constant WORD_RSRC1_LO  : natural := 21;
  constant WORD_RSRC2_HI  : natural := 20;
  constant WORD_RSRC2_LO  : natural := 18;
  constant WORD_IDX_BIT   : natural := 17;  -- INT index (0 or 1)

  -- Header numbering: positions inside header_t (14 downto 0).
  constant HDR_OPCODE_HI  : natural := 14;
  constant HDR_OPCODE_LO  : natural := 10;
  constant HDR_RDST_HI    : natural := 9;
  constant HDR_RDST_LO    : natural := 7;
  constant HDR_RSRC1_HI   : natural := 6;
  constant HDR_RSRC1_LO   : natural := 4;
  constant HDR_RSRC2_HI   : natural := 3;
  constant HDR_RSRC2_LO   : natural := 1;
  constant HDR_IDX_BIT    : natural := 0;

  -- Instruction word 2 (two-word opcodes 0x12..0x1D only): bits 31..16 are 0,
  -- bits 15..0 hold the 16-bit immediate / offset / target.
  constant WORD_IMM_HI    : natural := 15;
  constant WORD_IMM_LO    : natural := 0;

  -----------------------------------------------------------------------------
  -- Opcodes: 29 instructions, one opcode each (SWAP included), and three
  -- reserved codes (0x1B, 0x1E, 0x1F). Hex value in the trailing comment.
  -----------------------------------------------------------------------------
  -- One-word instructions
  constant OPC_NOP     : opcode_t := "00000";  -- 0x00
  constant OPC_HLT     : opcode_t := "00001";  -- 0x01
  constant OPC_SETC    : opcode_t := "00010";  -- 0x02
  constant OPC_NOT     : opcode_t := "00011";  -- 0x03
  constant OPC_INC     : opcode_t := "00100";  -- 0x04
  constant OPC_IN      : opcode_t := "00101";  -- 0x05
  constant OPC_OUT     : opcode_t := "00110";  -- 0x06
  constant OPC_MOV     : opcode_t := "00111";  -- 0x07
  constant OPC_ADD     : opcode_t := "01000";  -- 0x08
  constant OPC_SUB     : opcode_t := "01001";  -- 0x09
  constant OPC_AND     : opcode_t := "01010";  -- 0x0A
  constant OPC_CMP     : opcode_t := "01011";  -- 0x0B
  constant OPC_SWAP    : opcode_t := "01100";  -- 0x0C
  constant OPC_PUSH    : opcode_t := "01101";  -- 0x0D
  constant OPC_POP     : opcode_t := "01110";  -- 0x0E
  constant OPC_RET     : opcode_t := "01111";  -- 0x0F
  constant OPC_RTI     : opcode_t := "10000";  -- 0x10
  constant OPC_INT     : opcode_t := "10001";  -- 0x11
  -- Two-word instructions (word 2 carries the 16-bit immediate)
  constant OPC_IADD    : opcode_t := "10010";  -- 0x12
  constant OPC_LDM     : opcode_t := "10011";  -- 0x13
  constant OPC_SHR     : opcode_t := "10100";  -- 0x14
  constant OPC_SHL     : opcode_t := "10101";  -- 0x15
  constant OPC_LDD     : opcode_t := "10110";  -- 0x16
  constant OPC_STD     : opcode_t := "10111";  -- 0x17
  constant OPC_JZ      : opcode_t := "11000";  -- 0x18
  constant OPC_JN      : opcode_t := "11001";  -- 0x19
  constant OPC_JC      : opcode_t := "11010";  -- 0x1A
  constant OPC_JMP     : opcode_t := "11100";  -- 0x1C
  constant OPC_CALL    : opcode_t := "11101";  -- 0x1D
  -- Reserved: no instruction ("Spare" rows in docs/architecture/01 section 3)
  constant OPC_RSVD_1B : opcode_t := "11011";  -- 0x1B
  constant OPC_RSVD_1E : opcode_t := "11110";  -- 0x1E
  constant OPC_RSVD_1F : opcode_t := "11111";  -- 0x1F

  -----------------------------------------------------------------------------
  -- ALU function codes (ALU_Op[2:0]), docs/architecture/01 section 2.
  -----------------------------------------------------------------------------
  constant ALU_OP_WIDTH : positive := 3;

  subtype alu_op_t is std_logic_vector(ALU_OP_WIDTH-1 downto 0);

  constant ALU_ADD    : alu_op_t := "000";  -- ADD, IADD, INC
  constant ALU_SUB    : alu_op_t := "001";  -- SUB, CMP
  constant ALU_AND    : alu_op_t := "010";  -- AND
  constant ALU_NOT    : alu_op_t := "011";  -- NOT
  constant ALU_SHR    : alu_op_t := "100";  -- SHR
  constant ALU_SHL    : alu_op_t := "101";  -- SHL
  constant ALU_PASS_A : alu_op_t := "110";  -- OUT, MOV, LDD, STD, SWAP step 1
  constant ALU_PASS_B : alu_op_t := "111";  -- IN, LDM, SWAP step 0

end package isa_pkg;
