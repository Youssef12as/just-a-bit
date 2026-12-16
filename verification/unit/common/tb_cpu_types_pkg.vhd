-------------------------------------------------------------------------------
-- tb_cpu_types_pkg: checks the machine-wide widths and subtypes against
-- literal values taken from the handout (p. 1) and docs/architecture/00.
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;

use work.cpu_types_pkg.all;
use work.tb_util_pkg.all;

entity tb_cpu_types_pkg is
end entity tb_cpu_types_pkg;

architecture sim of tb_cpu_types_pkg is
begin

  main : process
    variable w : word_t;
    variable a : addr_t;
    variable r : reg_idx_t;
    variable i : imm_t;
  begin
    -- Constants (expected values are literals, not derived from the package).
    check_equal(DATA_WIDTH,    32,   "DATA_WIDTH");
    check_equal(MEM_DEPTH,     4096, "MEM_DEPTH");
    check_equal(ADDR_WIDTH,    12,   "ADDR_WIDTH");
    check_equal(NUM_REGS,      8,    "NUM_REGS");
    check_equal(REG_IDX_WIDTH, 3,    "REG_IDX_WIDTH");
    check_equal(IMM_WIDTH,     16,   "IMM_WIDTH");

    -- Internal consistency.
    check_equal(2**ADDR_WIDTH,    MEM_DEPTH, "2**ADDR_WIDTH = MEM_DEPTH");
    check_equal(2**REG_IDX_WIDTH, NUM_REGS,  "2**REG_IDX_WIDTH = NUM_REGS");

    -- Subtypes: width and descending (N-1 downto 0) numbering.
    check_equal(w'length, 32, "word_t'length");
    check_equal(w'left,   31, "word_t'left");
    check_equal(w'right,  0,  "word_t'right");
    check(w'ascending = false, "word_t is descending");

    check_equal(a'length, 12, "addr_t'length");
    check_equal(a'left,   11, "addr_t'left");
    check_equal(a'right,  0,  "addr_t'right");

    check_equal(r'length, 3, "reg_idx_t'length");
    check_equal(r'left,   2, "reg_idx_t'left");
    check_equal(r'right,  0, "reg_idx_t'right");

    check_equal(i'length, 16, "imm_t'length");
    check_equal(i'left,   15, "imm_t'left");
    check_equal(i'right,  0,  "imm_t'right");

    tb_pass("tb_cpu_types_pkg");
    wait;
  end process main;

end architecture sim;
