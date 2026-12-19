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
-- Reset (synchronous, rst = '1' at a rising edge): every register reads 0
-- afterwards, at power-up and on every later reset alike. The TA test cases
-- read registers before writing them and expect 0 (TwoOperand: "R7 = 0 after
-- reset"); the handout asks to reset all components. This replaces Phase 2A
-- assumption A08 (no register reset).
--   SYNC_READ = false: the bank is 256 flip-flops without a reset. An 8-bit
--     valid mask (8 more flip-flops) is cleared by reset and set by each
--     write; qa and qb read 0 for a register whose bit is '0', unless the WB
--     write of that same edge supplies it (the bypass). Clearing the 256
--     flip-flops themselves cost about 30 ALMs in Quartus 20.1: their reset
--     blocks the 7-input read multiplexers (docs/reports/013-reference-area.md).
--     The ramstyle attribute keeps the bank in logic, never block RAM or MLAB.
--   SYNC_READ = true: the array stays block RAM and is not cleared. An 8-bit
--     valid mask is cleared by reset and set by each write; va and vb are
--     valid(ra) and valid(rb) before the edge. The caller replaces the array
--     read of an invalid register by 0 (cpu_backend), unless the WB write of
--     that same edge or a younger producer supplies the value.
--   In both builds the caller holds we = '0' during reset.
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
    rst    : in  std_logic := '0';
    we     : in  std_logic;
    waddr  : in  reg_idx_t;
    wdata  : in  word_t;
    ra     : in  reg_idx_t;
    rb     : in  reg_idx_t;
    qa     : out word_t;
    qb     : out word_t;
    qa_reg : out word_t;
    qb_reg : out word_t;
    va     : out std_logic;   -- SYNC_READ: valid(ra); '1' otherwise
    vb     : out std_logic    -- SYNC_READ: valid(rb); '1' otherwise
  );
end entity register_file;

architecture rtl of register_file is
  -- SYNC_READ = false: the bank must stay flip-flops, never block RAM or MLAB
  -- (it has no reset, so Quartus could otherwise map it to memory).
  function rf_style(sync : boolean) return string is
  begin
    if sync then
      return "M10K";
    end if;
    return "logic";
  end function;

  signal regs : reg_file_t;
  attribute ramstyle : string;
  attribute ramstyle of regs : signal is rf_style(SYNC_READ);

  -- v(idx) as a mux of comparisons: an undefined idx (before the first reset
  -- in simulation) gives '0' without a to_integer warning.
  function pick(v : std_logic_vector(NUM_REGS-1 downto 0); idx : reg_idx_t) return std_logic is
  begin
    for i in 0 to NUM_REGS-1 loop
      if idx = std_logic_vector(to_unsigned(i, REG_IDX_WIDTH)) then
        return v(i);
      end if;
    end loop;
    return '0';
  end function;
begin
  g_async : if not SYNC_READ generate
    signal valid : std_logic_vector(NUM_REGS-1 downto 0);
  begin
    -- Flip-flop bank: one write port, no reset (the valid mask clears).
    write_proc : process (clk)
    begin
      if rising_edge(clk) then
        if we = '1' then
          regs(to_integer(unsigned(waddr))) <= wdata;
        end if;
      end if;
    end process write_proc;

    valid_proc : process (clk)
    begin
      if rising_edge(clk) then
        if rst = '1' then
          valid <= (others => '0');
        elsif we = '1' then
          valid(to_integer(unsigned(waddr))) <= '1';
        end if;
      end if;
    end process valid_proc;

    -- Independent combinational reads with same-cycle write-through bypass;
    -- a register not written since reset reads 0.
    qa <= wdata when (we = '1' and waddr = ra) else
          regs(to_integer(unsigned(ra))) when pick(valid, ra) = '1' else (others => '0');

    qb <= wdata when (we = '1' and waddr = rb) else
          regs(to_integer(unsigned(rb))) when pick(valid, rb) = '1' else (others => '0');

    qa_reg <= (others => '0');
    qb_reg <= (others => '0');
    va     <= '1';
    vb     <= '1';
  end generate g_async;

  g_sync : if SYNC_READ generate
    signal valid : std_logic_vector(NUM_REGS-1 downto 0);
  begin
    -- The array: one write port, no reset, so that it maps to block RAM.
    write_proc : process (clk)
    begin
      if rising_edge(clk) then
        if we = '1' then
          regs(to_integer(unsigned(waddr))) <= wdata;
        end if;
      end if;
    end process write_proc;

    -- Valid mask: cleared by reset, set by a write.
    valid_proc : process (clk)
    begin
      if rising_edge(clk) then
        if rst = '1' then
          valid <= (others => '0');
        elsif we = '1' then
          valid(to_integer(unsigned(waddr))) <= '1';
        end if;
      end if;
    end process valid_proc;

    va <= pick(valid, ra);
    vb <= pick(valid, rb);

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
