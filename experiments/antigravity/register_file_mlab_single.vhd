-------------------------------------------------------------------------------
-- Experimental Candidate RF-3: Single 8x32 Array with MLAB Attribute
--
-- Tests whether Quartus automatically duplicates or declines MLAB inference
-- when a single array has two asynchronous read ports.
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.cpu_types_pkg.all;

entity register_file is
  port (
    clk   : in  std_logic;
    we    : in  std_logic;
    waddr : in  reg_idx_t;
    wdata : in  word_t;
    ra    : in  reg_idx_t;
    rb    : in  reg_idx_t;
    qa    : out word_t;
    qb    : out word_t
  );
end entity register_file;

architecture rtl of register_file is
  type reg_array_t is array (0 to NUM_REGS-1) of word_t;
  signal regs : reg_array_t;

  attribute ramstyle : string;
  attribute ramstyle of regs : signal is "MLAB, no_rw_check";
begin
  write_proc : process (clk)
  begin
    if rising_edge(clk) then
      if we = '1' then
        regs(to_integer(unsigned(waddr))) <= wdata;
      end if;
    end if;
  end process write_proc;

  qa <= wdata when (we = '1' and waddr = ra) else
        regs(to_integer(unsigned(ra)));

  qb <= wdata when (we = '1' and waddr = rb) else
        regs(to_integer(unsigned(rb)));
end architecture rtl;
