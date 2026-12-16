-------------------------------------------------------------------------------
-- synth_wrap_frontend
--
-- Registered Cyclone V (5CSEMA5F31C6) synthesis/fitter wrapper for standalone
-- cpu_frontend measurement (NO external unified_ram / 0 M10Ks).
-- All inputs and outputs are registered so internal ALMs, registers, and
-- clock-to-clock timing are measured cleanly without pin-delay distortion.
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;

use work.cpu_types_pkg.all;
use work.isa_pkg.all;

entity synth_wrap_frontend is
  port (
    clk               : in  std_logic;
    rst_i             : in  std_logic;
    hwint_i           : in  std_logic;
    ram_q_i           : in  word_t;
    two_word_i        : in  std_logic;
    is_swap_i         : in  std_logic;
    is_halt_i         : in  std_logic;
    sw_int_i          : in  std_logic;
    load_stall_i      : in  std_logic;
    branch_redirect_i : in  std_logic;
    branch_pc_i       : in  addr_t;
    mem_read_i        : in  std_logic;
    mem_write_i       : in  std_logic;
    mem_addr_i        : in  addr_t;
    mem_wdata_i       : in  word_t;
    mem_ret_i         : in  std_logic;
    mem_rti_i         : in  std_logic;
    backend_empty_i   : in  std_logic;
    sp_addr_i         : in  addr_t;
    -- Registered outputs
    ram_addr_o        : out addr_t;
    ram_we_o          : out std_logic;
    ram_wdata_o       : out word_t;
    halted_o          : out std_logic;
    id_valid_o        : out std_logic;
    id_header_o       : out header_t;
    id_imm_o          : out imm_t;
    id_next_pc_o      : out addr_t;
    swap_step_o       : out std_logic;
    issue_o           : out std_logic;
    fsm_push_o        : out std_logic;
    restore_rti_o     : out std_logic;
    wb_read_valid_o   : out std_logic
  );
end entity synth_wrap_frontend;

architecture rtl of synth_wrap_frontend is
  signal rst_r             : std_logic;
  signal hwint_r           : std_logic;
  signal ram_q_r           : word_t;
  signal two_word_r        : std_logic;
  signal is_swap_r         : std_logic;
  signal is_halt_r         : std_logic;
  signal sw_int_r          : std_logic;
  signal load_stall_r      : std_logic;
  signal branch_redirect_r : std_logic;
  signal branch_pc_r       : addr_t;
  signal mem_read_r        : std_logic;
  signal mem_write_r       : std_logic;
  signal mem_addr_r        : addr_t;
  signal mem_wdata_r       : word_t;
  signal mem_ret_r         : std_logic;
  signal mem_rti_r         : std_logic;
  signal backend_empty_r   : std_logic;
  signal sp_addr_r         : addr_t;

  signal ram_addr_w        : addr_t;
  signal ram_we_w          : std_logic;
  signal ram_wdata_w       : word_t;
  signal halted_w          : std_logic;
  signal id_valid_w        : std_logic;
  signal id_header_w       : header_t;
  signal id_imm_w          : imm_t;
  signal id_next_pc_w      : addr_t;
  signal swap_step_w       : std_logic;
  signal issue_w           : std_logic;
  signal fsm_push_w        : std_logic;
  signal restore_rti_w     : std_logic;
  signal wb_read_valid_w   : std_logic;
begin

  in_reg : process (clk)
  begin
    if rising_edge(clk) then
      rst_r             <= rst_i;
      hwint_r           <= hwint_i;
      ram_q_r           <= ram_q_i;
      two_word_r        <= two_word_i;
      is_swap_r         <= is_swap_i;
      is_halt_r         <= is_halt_i;
      sw_int_r          <= sw_int_i;
      load_stall_r      <= load_stall_i;
      branch_redirect_r <= branch_redirect_i;
      branch_pc_r       <= branch_pc_i;
      mem_read_r        <= mem_read_i;
      mem_write_r       <= mem_write_i;
      mem_addr_r        <= mem_addr_i;
      mem_wdata_r       <= mem_wdata_i;
      mem_ret_r         <= mem_ret_i;
      mem_rti_r         <= mem_rti_i;
      backend_empty_r   <= backend_empty_i;
      sp_addr_r         <= sp_addr_i;
    end if;
  end process in_reg;

  u_fe : entity work.cpu_frontend
    port map (
      clk             => clk,
      rst             => rst_r,
      hwint           => hwint_r,
      ram_q           => ram_q_r,
      ram_addr        => ram_addr_w,
      ram_we          => ram_we_w,
      ram_wdata       => ram_wdata_w,
      halted          => halted_w,
      id_valid        => id_valid_w,
      id_header       => id_header_w,
      id_imm          => id_imm_w,
      id_next_pc      => id_next_pc_w,
      swap_step       => swap_step_w,
      issue           => issue_w,
      fsm_push        => fsm_push_w,
      restore_rti     => restore_rti_w,
      wb_read_valid   => wb_read_valid_w,
      two_word        => two_word_r,
      is_swap         => is_swap_r,
      is_halt         => is_halt_r,
      sw_int          => sw_int_r,
      load_stall      => load_stall_r,
      branch_redirect => branch_redirect_r,
      branch_pc       => branch_pc_r,
      mem_read        => mem_read_r,
      mem_write       => mem_write_r,
      mem_addr        => mem_addr_r,
      mem_wdata       => mem_wdata_r,
      mem_ret         => mem_ret_r,
      mem_rti         => mem_rti_r,
      backend_empty   => backend_empty_r,
      sp_addr         => sp_addr_r
    );

  out_reg : process (clk)
  begin
    if rising_edge(clk) then
      ram_addr_o      <= ram_addr_w;
      ram_we_o        <= ram_we_w;
      ram_wdata_o     <= ram_wdata_w;
      halted_o        <= halted_w;
      id_valid_o      <= id_valid_w;
      id_header_o     <= id_header_w;
      id_imm_o        <= id_imm_w;
      id_next_pc_o    <= id_next_pc_w;
      swap_step_o     <= swap_step_w;
      issue_o         <= issue_w;
      fsm_push_o      <= fsm_push_w;
      restore_rti_o   <= restore_rti_w;
      wb_read_valid_o <= wb_read_valid_w;
    end if;
  end process out_reg;

end architecture rtl;
