-------------------------------------------------------------------------------
-- Experimental Candidate RF-2: Duplicated 8x32 MLAB Register File
--
-- Keeps identical entity name and ports to rtl/decode/register_file.vhd so it
-- can be drop-in tested with tb_dm_register_file and synth_wrap_rf.
--
-- Duplicates the 8x32 storage into two single-write / single-async-read arrays
-- tagged with Quartus ramstyle = "MLAB, no_rw_check" so Cyclone V Fitter can
-- map each read port to MLAB LUTRAM while preserving:
--   * Rising-edge synchronous write (both banks written identically on we='1')
--   * Asynchronous (combinational) reads on qa and qb (0 read-cycle penalty)
--   * Independent same-cycle WB-to-ID bypass on qa and qb
--   * Writable R0 and no bulk reset
--
-- Written in portable VHDL-93 (unknown attributes are ignored by simulators).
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

  signal regs_a : reg_array_t;
  signal regs_b : reg_array_t;

  attribute ramstyle : string;
  attribute ramstyle of regs_a : signal is "MLAB, no_rw_check";
  attribute ramstyle of regs_b : signal is "MLAB, no_rw_check";
begin
  write_proc : process (clk)
  begin
    if rising_edge(clk) then
      if we = '1' then
        regs_a(to_integer(unsigned(waddr))) <= wdata;
        regs_b(to_integer(unsigned(waddr))) <= wdata;
      end if;
    end if;
  end process write_proc;

  qa <= wdata when (we = '1' and waddr = ra) else
        regs_a(to_integer(unsigned(ra)));

  qb <= wdata when (we = '1' and waddr = rb) else
        regs_b(to_integer(unsigned(rb)));
end architecture rtl;
