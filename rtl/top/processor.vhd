-------------------------------------------------------------------------------
-- cpu_system and processor: the static six-stage CPU with its unified RAM
--
-- cpu_system connects cpu_frontend, cpu_backend and one unified_ram, and holds
-- OUT.PORT. processor is the synthesis top: the same system without the loader.
--
--   * The frontend is the only master of the RAM port. The single registered
--     RAM output feeds both halves directly; nobody registers it again.
--   * raw_out is the value passing through WB, valid only while out_we = '1'.
--     The next instruction replaces it one cycle later, so the port needs the
--     register below. Reset clears the port (team default, not in the handout).
--   * SIM_LOAD adds a preload path in front of the RAM for testbenches. Hold
--     rst high while preload is high. In processor the path is constant-off.
--   * Three more generics choose the build (docs/phases/02D/interface.md).
--     Their defaults give the 2C processor. processor passes its own values to
--     cpu_system, which passes them to the units:
--       ENABLE_DYNAMIC_PREDICTOR  2-bit predictor for JZ/JN/JC (bonus build)
--       USE_SYNC_RF               register file read at the ID/EX1 edge
--       USE_DSP_SHIFT             shifter built from a multiplier
--   * Trace probes for testbenches, sampled just before a rising edge:
--     bp_valid, bp_pred, bp_actual, bp_miss and bp_pc describe the live
--     conditional branch resolving in EX2. Together with issue, id_header,
--     id_next_pc, branch_redirect and branch_pc they are plain internal
--     signals; no pin and no register is added for them. bp_pc is simulation
--     only: it follows each issue for two cycles, as the branch moves to EX2.
--
-- Contracts: docs/phases/02C/interface.md, docs/phases/02D/interface.md.
-- VHDL-93, no vendor primitives.
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.cpu_types_pkg.all;
use work.isa_pkg.all;
entity cpu_system is
  generic (
    SIM_LOAD                 : boolean := false;
    ENABLE_DYNAMIC_PREDICTOR : boolean := false;
    USE_SYNC_RF              : boolean := false;
    USE_DSP_SHIFT            : boolean := false
  );
  port (
    clk, rst, hwint : in std_logic;
    in_port : in word_t;
    out_port : out word_t;
    preload : in std_logic;
    pa : in addr_t;
    pd : in word_t
  );
end entity;
architecture rtl of cpu_system is
  signal ma : addr_t;
  signal md : word_t;
  signal mw : std_logic;
  signal raw_out : word_t;
  signal ram_q : word_t;
  signal ram_addr : addr_t;
  signal ram_we : std_logic;
  signal ram_wdata : word_t;
  signal halted : std_logic;
  signal id_valid : std_logic;
  signal id_header : header_t;
  signal id_imm : imm_t;
  signal id_next_pc : addr_t;
  signal swap_step : std_logic;
  signal issue : std_logic;
  signal fsm_push : std_logic;
  signal restore_rti : std_logic;
  signal wb_read_valid : std_logic;
  signal two_word : std_logic;
  signal is_swap : std_logic;
  signal is_halt : std_logic;
  signal sw_int : std_logic;
  signal load_stall : std_logic;
  signal branch_redirect : std_logic;
  signal branch_pc : addr_t;
  signal mem_read : std_logic;
  signal mem_write : std_logic;
  signal mem_addr : addr_t;
  signal mem_wdata : word_t;
  signal mem_ret : std_logic;
  signal mem_rti : std_logic;
  signal backend_empty : std_logic;
  signal sp_addr : addr_t;
  signal out_we : std_logic;
  signal id_pred : std_logic;
  signal bp_valid : std_logic;
  signal bp_pred : std_logic;
  signal bp_actual : std_logic;
  signal bp_miss : std_logic;
  signal bp_idx : std_logic_vector(2 downto 0);
  -- synthesis translate_off
  signal bp_pc : addr_t := (others => '0');
  signal issue_pc_ex1 : addr_t := (others => '0');
  -- synthesis translate_on
begin
  cpu_frontend_i:entity work.cpu_frontend
  generic map(ENABLE_DYNAMIC_PREDICTOR => ENABLE_DYNAMIC_PREDICTOR)
  port map(
    clk => clk,
    rst => rst,
    hwint => hwint,
    ram_q => ram_q,
    ram_addr => ram_addr,
    ram_we => ram_we,
    ram_wdata => ram_wdata,
    halted => halted,
    id_valid => id_valid,
    id_header => id_header,
    id_imm => id_imm,
    id_next_pc => id_next_pc,
    swap_step => swap_step,
    issue => issue,
    fsm_push => fsm_push,
    restore_rti => restore_rti,
    wb_read_valid => wb_read_valid,
    two_word => two_word,
    is_swap => is_swap,
    is_halt => is_halt,
    sw_int => sw_int,
    load_stall => load_stall,
    branch_redirect => branch_redirect,
    branch_pc => branch_pc,
    mem_read => mem_read,
    mem_write => mem_write,
    mem_addr => mem_addr,
    mem_wdata => mem_wdata,
    mem_ret => mem_ret,
    mem_rti => mem_rti,
    backend_empty => backend_empty,
    sp_addr => sp_addr,
    id_pred => id_pred,
    bp_upd_en => bp_valid,
    bp_upd_idx => bp_idx,
    bp_upd_taken => bp_actual);
  cpu_backend_i:entity work.cpu_backend
  generic map(
    ENABLE_DYNAMIC_PREDICTOR => ENABLE_DYNAMIC_PREDICTOR,
    USE_SYNC_RF => USE_SYNC_RF,
    USE_DSP_SHIFT => USE_DSP_SHIFT)
  port map(
    clk => clk,
    rst => rst,
    in_port => in_port,
    ram_q => ram_q,
    out_port => raw_out,
    out_we => out_we,
    id_valid => id_valid,
    id_header => id_header,
    id_imm => id_imm,
    id_next_pc => id_next_pc,
    swap_step => swap_step,
    issue => issue,
    fsm_push => fsm_push,
    restore_rti => restore_rti,
    wb_read_valid => wb_read_valid,
    two_word => two_word,
    is_swap => is_swap,
    is_halt => is_halt,
    sw_int => sw_int,
    load_stall => load_stall,
    branch_redirect => branch_redirect,
    branch_pc => branch_pc,
    mem_read => mem_read,
    mem_write => mem_write,
    mem_addr => mem_addr,
    mem_wdata => mem_wdata,
    mem_ret => mem_ret,
    mem_rti => mem_rti,
    backend_empty => backend_empty,
    sp_addr => sp_addr,
    id_pred => id_pred,
    bp_valid => bp_valid,
    bp_pred => bp_pred,
    bp_actual => bp_actual,
    bp_miss => bp_miss,
    bp_idx => bp_idx);

  -- synthesis translate_off
  -- Header address of the instruction now in EX2. A conditional branch has
  -- two words, so P = id_next_pc - 2 when it issues. The backend never stalls,
  -- so the instruction in EX2 is the one that issued two edges ago.
  bp_track : process(clk)
  begin
    if rising_edge(clk) then
      issue_pc_ex1 <= std_logic_vector(unsigned(id_next_pc) - 2);
      bp_pc <= issue_pc_ex1;
    end if;
  end process;

  bp_check : process(clk)
  begin
    if rising_edge(clk) then
      if rst='0' and bp_valid='1' and ENABLE_DYNAMIC_PREDICTOR then
        assert bp_idx = bp_pc(2 downto 0)
          report "cpu_system: table index of the branch in EX2 is not its P mod 8" severity error;
      end if;
    end if;
  end process;
  -- synthesis translate_on

  ma <= pa when SIM_LOAD and preload='1' else ram_addr;
  md <= pd when SIM_LOAD and preload='1' else ram_wdata;
  mw <= '1' when SIM_LOAD and preload='1' else ram_we;
  u_ram : entity work.unified_ram
    port map(clk => clk, we => mw, addr => ma, wdata => md, q => ram_q);

  process(clk)
  begin
    if rising_edge(clk) then
      if rst='1' then
        out_port <= (others => '0');
      elsif out_we='1' then
        out_port <= raw_out;
      end if;
    end if;
  end process;
end architecture;

library ieee;
use ieee.std_logic_1164.all;
use work.cpu_types_pkg.all;
use work.isa_pkg.all;
entity processor is
  generic (
    ENABLE_DYNAMIC_PREDICTOR : boolean := false;
    USE_SYNC_RF              : boolean := false;
    USE_DSP_SHIFT            : boolean := false
  );
  port (
    clk, rst, hwint : in std_logic;
    in_port : in word_t;
    out_port : out word_t
  );
end entity;
architecture rtl of processor is
begin
  u_system : entity work.cpu_system
    generic map(
      SIM_LOAD                 => false,
      ENABLE_DYNAMIC_PREDICTOR => ENABLE_DYNAMIC_PREDICTOR,
      USE_SYNC_RF              => USE_SYNC_RF,
      USE_DSP_SHIFT            => USE_DSP_SHIFT)
    port map(clk => clk, rst => rst, hwint => hwint, in_port => in_port,
             out_port => out_port, preload => '0',
             pa => (others => '0'), pd => (others => '0'));
end architecture;
