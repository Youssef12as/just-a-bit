-------------------------------------------------------------------------------
-- Registered synthesis wrapper for all 7 Phase 2A decode & memory components
--
-- Exercises instruction_fields, Control_Unit, register_file, decode_operands,
-- unified_ram, effective_address, and stack_pointer together on Cyclone V
-- 5CSEMA5F31C6 with registered boundaries.
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;

use work.cpu_types_pkg.all;
use work.isa_pkg.all;

entity synth_wrap_decode_mem is
  port (
    clk           : in  std_logic;
    rst_i         : in  std_logic;
    header_i      : in  header_t;
    swp_step_i    : in  std_logic;
    imm16_i       : in  imm_t;
    next_seq_pc_i : in  addr_t;
    wb_we_i       : in  std_logic;
    wb_waddr_i    : in  reg_idx_t;
    wb_wdata_i    : in  word_t;
    fsm_push_i    : in  std_logic;
    kill_ex2_i    : in  std_logic;
    use_ea_i      : in  std_logic;
    -- Registered outputs
    qa_o          : out word_t;
    b_seed_o      : out word_t;
    dst_o         : out reg_idx_t;
    imm12_o       : out addr_t;
    ctrl_o        : out std_logic_vector(29 downto 0);
    sp_o          : out addr_t;
    ea_o          : out addr_t;
    ram_q_o       : out word_t
  );
end entity synth_wrap_decode_mem;

architecture rtl of synth_wrap_decode_mem is
  signal rst_r         : std_logic;
  signal header_r      : header_t;
  signal swp_step_r    : std_logic;
  signal imm16_r       : imm_t;
  signal next_seq_pc_r : addr_t;
  signal wb_we_r       : std_logic;
  signal wb_waddr_r    : reg_idx_t;
  signal wb_wdata_r    : word_t;
  signal fsm_push_r    : std_logic;
  signal kill_ex2_r    : std_logic;
  signal use_ea_r      : std_logic;

  signal opcode_w      : opcode_t;
  signal rd_w, ra_w, rb_w : reg_idx_t;
  signal idx_w         : std_logic;

  signal ctrl_w        : std_logic_vector(29 downto 0);
  signal is_swp_w      : std_logic;
  signal is_imm_w      : std_logic;
  signal jmp_w         : std_logic;
  signal is_pop_w      : std_logic;
  signal mem_write_w   : std_logic;
  signal is_stack_op_w : std_logic;
  signal is_call_w     : std_logic;

  signal qa_w, qb_w    : word_t;
  signal dst_w         : reg_idx_t;
  signal b_seed_w      : word_t;
  signal imm12_w       : addr_t;

  signal sp_w          : addr_t;
  signal stack_addr_w  : addr_t;
  signal ea_w          : addr_t;

  signal ram_addr_r    : addr_t;
  signal ram_we_r      : std_logic;
  signal ram_wdata_r   : word_t;
  signal ram_q_w       : word_t;
begin
  in_reg : process (clk)
  begin
    if rising_edge(clk) then
      rst_r         <= rst_i;
      header_r      <= header_i;
      swp_step_r    <= swp_step_i;
      imm16_r       <= imm16_i;
      next_seq_pc_r <= next_seq_pc_i;
      wb_we_r       <= wb_we_i;
      wb_waddr_r    <= wb_waddr_i;
      wb_wdata_r    <= wb_wdata_i;
      fsm_push_r    <= fsm_push_i;
      kill_ex2_r    <= kill_ex2_i;
      use_ea_r      <= use_ea_i;
    end if;
  end process in_reg;

  u_fields : entity work.instruction_fields
    port map (
      header => header_r,
      opcode => opcode_w,
      rd     => rd_w,
      ra     => ra_w,
      rb     => rb_w,
      idx    => idx_w
    );

  u_ctrl : entity work.Control_Unit
    port map (
      Opcode      => opcode_w,
      SwpStep     => swp_step_r,
      IS_2WORD    => ctrl_w(29),
      Is_HLT      => ctrl_w(28),
      Is_Cond_Br  => ctrl_w(27),
      Uses_Ra     => ctrl_w(26),
      Uses_Rb     => ctrl_w(25),
      IS_SWP      => is_swp_w,
      SWINT       => ctrl_w(23),
      ALU_Op      => ctrl_w(22 downto 20),
      Is_INC      => ctrl_w(19),
      Is_Imm      => is_imm_w,
      Is_Input    => ctrl_w(17),
      EN_ZN       => ctrl_w(16),
      EN_C        => ctrl_w(15),
      SetC        => ctrl_w(14),
      JMP         => jmp_w,
      Br_JZ       => ctrl_w(12),
      Br_JN       => ctrl_w(11),
      Br_JC       => ctrl_w(10),
      Is_Pop      => is_pop_w,
      MemRead     => ctrl_w(8),
      MemWrite    => mem_write_w,
      Is_Stack_Op => is_stack_op_w,
      MemDataSel  => ctrl_w(5),
      Is_RET      => ctrl_w(4),
      Is_RTI      => ctrl_w(3),
      RegWrite    => ctrl_w(2),
      WBDataSel   => ctrl_w(1),
      Out_EN      => ctrl_w(0)
    );

  ctrl_w(24) <= is_swp_w;
  ctrl_w(18) <= is_imm_w;
  ctrl_w(13) <= jmp_w;
  ctrl_w(9)  <= is_pop_w;
  ctrl_w(7)  <= mem_write_w;
  ctrl_w(6)  <= is_stack_op_w;

  is_call_w <= jmp_w and mem_write_w and is_stack_op_w;

  u_rf : entity work.register_file
    port map (
      clk   => clk,
      we    => wb_we_r,
      waddr => wb_waddr_r,
      wdata => wb_wdata_r,
      ra    => ra_w,
      rb    => rb_w,
      qa    => qa_w,
      qb    => qb_w
    );

  u_ops : entity work.decode_operands
    port map (
      rd          => rd_w,
      rb          => rb_w,
      qb          => qb_w,
      imm16       => imm16_r,
      next_seq_pc => next_seq_pc_r,
      is_swp      => is_swp_w,
      swp_step    => swp_step_r,
      is_imm      => is_imm_w,
      is_call     => is_call_w,
      dst         => dst_w,
      b_seed      => b_seed_w,
      imm12       => imm12_w
    );

  u_ea : entity work.effective_address
    port map (
      base     => qa_w,
      offset12 => imm12_w,
      ea       => ea_w
    );

  u_sp : entity work.stack_pointer
    port map (
      clk        => clk,
      rst        => rst_r,
      sp_en      => is_stack_op_w,
      is_pop     => is_pop_w,
      fsm_push   => fsm_push_r,
      kill_ex2   => kill_ex2_r,
      sp         => sp_w,
      stack_addr => stack_addr_w
    );

  -- Pipeline boundary before unified_ram
  mem_pipe : process (clk)
  begin
    if rising_edge(clk) then
      if use_ea_r = '1' then
        ram_addr_r <= ea_w;
      else
        ram_addr_r <= stack_addr_w;
      end if;
      ram_we_r    <= (not rst_r) and (fsm_push_r or (mem_write_w and (not kill_ex2_r)));
      ram_wdata_r <= b_seed_w;
    end if;
  end process mem_pipe;

  u_ram : entity work.unified_ram
    port map (
      clk   => clk,
      we    => ram_we_r,
      addr  => ram_addr_r,
      wdata => ram_wdata_r,
      q     => ram_q_w
    );

  out_reg : process (clk)
  begin
    if rising_edge(clk) then
      qa_o    <= qa_w;
      b_seed_o <= b_seed_w;
      dst_o   <= dst_w;
      imm12_o <= imm12_w;
      ctrl_o  <= ctrl_w xor ((29 downto 1 => '0') & idx_w);
      sp_o    <= sp_w;
      ea_o    <= ea_w;
      ram_q_o <= ram_q_w xor qa_w;
    end if;
  end process out_reg;
end architecture rtl;
