-------------------------------------------------------------------------------
-- register_file
--
-- Eight writable 32-bit general-purpose registers (R0..R7; R0 is writable)
-- with one rising-edge synchronous write port.
--
-- SYNC_READ = false (default, the reference build):
--   Two asynchronous (combinational) read ports qa and qb with independent
--   same-cycle WB-to-ID bypass. Synthesis keeps the array in flip-flops: one
--   bank, two read multiplexers. qa_reg and qb_reg are constant zero.
-- SYNC_READ = true (the optimized build):
--   qa_reg and qb_reg are the array words at ra and rb, read at the rising
--   edge. A write at that same edge is not visible to them: they return the
--   old word. The caller supplies that bypass (cpu_backend early capture).
--   There is no combinational read of the array, so Quartus can place it in
--   block RAM: one copy per read port, both written with the same write.
--   qa and qb are constant zero.
--
-- No bulk reset is present per Phase 2A assumption A08; integration holds
-- we = '0' during reset.
--
-- Interface contract: docs/interfaces/component_interfaces.md
-- Design decisions:   docs/decisions/architecture_updates.md (A08),
--                     docs/phases/02D/interface.md (USE_SYNC_RF)
--
-- Written in portable synthesizable VHDL-93.
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.cpu_types_pkg.all;

entity register_file is
  generic (
    SYNC_READ : boolean := false
  );
  port (
    clk    : in  std_logic;
    we     : in  std_logic;
    waddr  : in  reg_idx_t;
    wdata  : in  word_t;
    ra     : in  reg_idx_t;
    rb     : in  reg_idx_t;
    qa     : out word_t;
    qb     : out word_t;
    qa_reg : out word_t;
    qb_reg : out word_t
  );
end entity register_file;

architecture rtl of register_file is
  type reg_array_t is array (0 to NUM_REGS-1) of word_t;
  signal regs : reg_array_t;
begin
  write_proc : process (clk)
  begin
    if rising_edge(clk) then
      if we = '1' then
        regs(to_integer(unsigned(waddr))) <= wdata;
      end if;
    end if;
  end process write_proc;

  g_async : if not SYNC_READ generate
    -- Independent combinational reads with same-cycle write-through bypass.
    qa <= wdata when (we = '1' and waddr = ra) else
          regs(to_integer(unsigned(ra)));

    qb <= wdata when (we = '1' and waddr = rb) else
          regs(to_integer(unsigned(rb)));

    qa_reg <= (others => '0');
    qb_reg <= (others => '0');
  end generate g_async;

  g_sync : if SYNC_READ generate
    -- Registered reads of the array only, no reset and no enable.
    read_proc : process (clk)
    begin
      if rising_edge(clk) then
        qa_reg <= regs(to_integer(unsigned(ra)));
        qb_reg <= regs(to_integer(unsigned(rb)));
      end if;
    end process read_proc;

    qa <= (others => '0');
    qb <= (others => '0');
  end generate g_sync;
end architecture rtl;
