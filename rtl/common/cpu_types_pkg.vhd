-------------------------------------------------------------------------------
-- cpu_types_pkg
--
-- Machine-wide widths and the matching subtypes for the CMPS 301 six-stage
-- processor. Constants and subtypes only: no logic, no records, no RAM types.
--
-- Sources:
--   Architecture_Project_F26.pdf p. 1  (32-bit registers and data bus,
--                                       4096 x 32-bit memory, R0..R7)
--   docs/architecture/00 L02, L03      (12-bit internal addresses,
--                                       3-bit register specifiers)
--   docs/architecture/01 section 1.1   (16-bit immediate / offset)
--
-- Written in VHDL-93 so Quartus Prime Lite 16.1 accepts it with default
-- settings.
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;

package cpu_types_pkg is

  -- Data path: registers, ALU operands, memory words, IN/OUT ports.
  constant DATA_WIDTH    : positive := 32;

  -- Unified program/data memory: 4096 words, addressed internally by 12 bits.
  constant MEM_DEPTH     : positive := 4096;
  constant ADDR_WIDTH    : positive := 12;   -- 2**ADDR_WIDTH = MEM_DEPTH

  -- General-purpose register file R0..R7 (R0 is an ordinary writable register).
  constant NUM_REGS      : positive := 8;
  constant REG_IDX_WIDTH : positive := 3;    -- 2**REG_IDX_WIDTH = NUM_REGS

  -- Immediate / offset field carried by the second word of 2-word instructions.
  constant IMM_WIDTH     : positive := 16;

  subtype word_t    is std_logic_vector(DATA_WIDTH-1 downto 0);
  subtype addr_t    is std_logic_vector(ADDR_WIDTH-1 downto 0);
  subtype reg_idx_t is std_logic_vector(REG_IDX_WIDTH-1 downto 0);
  subtype imm_t     is std_logic_vector(IMM_WIDTH-1 downto 0);

  -- Dynamic branch predictor table (rtl/fetch/branch_predictor.vhd): eight
  -- 2-bit counters. Declared here so benches can read the whole table.
  subtype bp_counter_t is std_logic_vector(1 downto 0);
  type bp_table_t is array (0 to 7) of bp_counter_t;

  -- Register file storage (rtl/decode/register_file.vhd), R0..R7. Declared
  -- here so benches can read the whole bank.
  type reg_file_t is array (0 to NUM_REGS-1) of word_t;

end package cpu_types_pkg;
