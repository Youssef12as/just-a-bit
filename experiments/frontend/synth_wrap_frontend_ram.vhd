-------------------------------------------------------------------------------
-- synth_wrap_frontend_ram
--
-- Registered Cyclone V (5CSEMA5F31C6) synthesis/fitter wrapper integrating
-- cpu_frontend with the real unmodified unified_ram (16 M10Ks = 131,072 bits),
-- instruction_fields, and Control_Unit. Measures realistic closed-loop RAM +
-- decoder + frontend fitting and M10K inference.
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;

use work.cpu_types_pkg.all;
use work.isa_pkg.all;

entity synth_wrap_frontend_ram is
  port (
    clk               : in  std_logic;
    rst_i             : in  std_logic;
    hwint_i           : in  std_logic;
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
    halted_o          : out std_logic;
    id_valid_o        : out std_logic;
    id_header_o       : out header_t;
    id_imm_o          : out imm_t;
    id_next_pc_o      : out addr_t;
    swap_step_o       : out std_logic;
    issue_o           : out std_logic;
    fsm_push_o        : out std_logic;
    restore_rti_o     : out std_logic;
    wb_read_valid_o   : out std_logic;
    ram_q_o           : out word_t
  );
end entity synth_wrap_frontend_ram;

architecture rtl of synth_wrap_frontend_ram is
  signal rst_r             : std_logic;
  signal hwint_r           : std_logic;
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
  signal ram_q_w           : word_t;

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

  signal dec_opcode_w      : opcode_t;
  signal two_word_w        : std_logic;
  signal is_swap_w         : std_logic;
  signal is_halt_w         : std_logic;
  signal sw_int_w          : std_logic;
begin

  in_reg : process (clk)
  begin
    if rising_edge(clk) then
      rst_r             <= rst_i;
      hwint_r           <= hwint_i;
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

  u_ram : entity work.unified_ram
    port map (
      clk   => clk,
      we    => ram_we_w,
      addr  => ram_addr_w,
      wdata => ram_wdata_w,
      q     => ram_q_w
    );

  u_fields : entity work.instruction_fields
    port map (
      header => id_header_w,
      opcode => dec_opcode_w,
      rd     => open,
      ra     => open,
      rb     => open,
      idx    => open
    );

  u_ctrl : entity work.Control_Unit
    port map (
      Opcode      => dec_opcode_w,
      SwpStep     => swap_step_w,
      IS_2WORD    => two_word_w,
      Is_HLT      => is_halt_w,
      Is_Cond_Br  => open,
      Uses_Ra     => open,
      Uses_Rb     => open,
      IS_SWP      => is_swap_w,
      SWINT       => sw_int_w,
      ALU_Op      => open,
      Is_INC      => open,
      Is_Imm      => open,
      Is_Input    => open,
      EN_ZN       => open,
      EN_C        => open,
      SetC        => open,
      JMP         => open,
      Br_JZ       => open,
      Br_JN       => open,
      Br_JC       => open,
      Is_Pop      => open,
      MemRead     => open,
      MemWrite    => open,
      Is_Stack_Op => open,
      MemDataSel  => open,
      Is_RET      => open,
      Is_RTI      => open,
      RegWrite    => open,
      WBDataSel   => open,
      Out_EN      => open
    );

  u_fe : entity work.cpu_frontend
    port map (
      clk             => clk,
      rst             => rst_r,
      hwint           => hwint_r,
      ram_q           => ram_q_w,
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
      two_word        => two_word_w,
      is_swap         => is_swap_w,
      is_halt         => is_halt_w,
      sw_int          => sw_int_w,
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
      ram_q_o         <= ram_q_w;
    end if;
  end process out_reg;

end architecture rtl;
