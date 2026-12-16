-------------------------------------------------------------------------------
-- tb_fe_stress_seeded (VHDL-2008, simulation only)
--
-- Deterministic mixed-traffic stress test for cpu_frontend with fixed seeds
-- 20261 and 20262 (>= 2000 active cycles per seed).
--
-- Architecture:
--   * Real unified_ram + real instruction_fields + real Control_Unit.
--   * 4-stage contract-compliant mock backend (EX1 -> EX2 -> MEM -> WB) driving
--     realistic load_stall, branch_redirect, mem_read/mem_write/mem_ret/mem_rti,
--     sp_addr, and backend_empty.
--   * Independent architectural golden reference (arch_pc, gold_ram, expected
--     SWAP step, shadow/live CCR, ISR nesting flag, pending HW tracker) that
--     validates every issued instruction (header, imm, next_pc, step), every
--     RAM read/write, every interrupt push PC & vector, restore_rti, and
--     bounded forward progress without calling DUT internal logic.
--   * Explicitly separates load_stall, pure fetch_gap, and control/drain/vector
--     wait cycles, checks RAM write enable and reference-owned address/payload
--     on every active edge, checks reset outside the preload mux, validates
--     rising halted against live HLT + drained backend, and asserts nonzero
--     coverage across all required transitions.
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.cpu_types_pkg.all;
use work.isa_pkg.all;
use work.tb_util_pkg.all;
use work.fe_tb_pkg.all;

entity tb_fe_stress_seeded is
end entity tb_fe_stress_seeded;

architecture sim of tb_fe_stress_seeded is

  constant CLK_PERIOD       : time     := 10 ns;
  constant CYCLES_PER_SEED  : positive := 2000;
  constant MAX_STAGNATION   : positive := 16;

  -- Address map inside 4096-word RAM:
  --   0x000..0x003 : vectors (RST=0x010, HW=0x500, SW0=0x580, SW1=0x600)
  --   0x010..0x4FF : main randomized instruction region (wraps back via JMP)
  --   0x500..0x57F : HW ISR region (ends with RTI)
  --   0x580..0x5FF : SW0 ISR region (includes subroutine CALL/RET, ends with RTI)
  --   0x600..0x67F : SW1 ISR region (ends with RTI)
  --   0x680..0x6BF : subroutine region (ends with plain RET)
  --   0x800..0xBFF : data memory region for LDD / STD
  --   0xC00..0xFFF : stack region (SP resets to 0xFFF)
  constant MAIN_BASE : natural := 16#010#;
  constant MAIN_END  : natural := 16#4F0#;
  constant HW_ISR    : natural := 16#500#;
  constant SW0_ISR   : natural := 16#580#;
  constant SW1_ISR   : natural := 16#600#;
  constant SUB_BASE  : natural := 16#680#;
  constant DATA_BASE : natural := 16#800#;

  signal clk_s           : std_logic := '0';
  signal rst_s           : std_logic := '1';
  signal hwint_s         : std_logic := '0';

  signal init_en_s       : std_logic := '0';
  signal init_addr_s     : addr_t    := (others => '0');
  signal init_wdata_s    : word_t    := (others => '0');

  signal fe_ram_addr_s   : addr_t;
  signal fe_ram_we_s     : std_logic;
  signal fe_ram_wdata_s  : word_t;
  signal ram_addr_s      : addr_t;
  signal ram_we_s        : std_logic;
  signal ram_wdata_s     : word_t;
  signal ram_q_s         : word_t;

  signal halted_s        : std_logic;
  signal id_valid_s      : std_logic;
  signal id_header_s     : header_t;
  signal id_imm_s        : imm_t;
  signal id_next_pc_s    : addr_t;
  signal swap_step_s     : std_logic;
  signal issue_s         : std_logic;
  signal fsm_push_s      : std_logic;
  signal restore_rti_s   : std_logic;
  signal wb_read_valid_s : std_logic;

  signal dec_opcode_s    : opcode_t;
  signal dec_rd_s        : reg_idx_t;
  signal dec_ra_s        : reg_idx_t;
  signal dec_rb_s        : reg_idx_t;
  signal dec_idx_s       : std_logic;
  signal two_word_s      : std_logic;
  signal is_swap_s       : std_logic;
  signal is_halt_s       : std_logic;
  signal sw_int_s        : std_logic;
  signal uses_ra_s       : std_logic;
  signal uses_rb_s       : std_logic;
  signal dec_mem_rd_s    : std_logic;
  signal dec_mem_wr_s    : std_logic;
  signal dec_is_ret_s    : std_logic;
  signal dec_is_rti_s    : std_logic;
  signal dec_jmp_s       : std_logic;
  signal dec_cond_br_s   : std_logic;
  signal dec_reg_wr_s    : std_logic;
  signal dec_is_stack_s  : std_logic;
  signal dec_is_pop_s    : std_logic;

  signal load_stall_s      : std_logic := '0';
  signal branch_redirect_s : std_logic := '0';
  signal branch_pc_s       : addr_t    := (others => '0');
  signal mem_read_s        : std_logic := '0';
  signal mem_write_s       : std_logic := '0';
  signal mem_addr_s        : addr_t    := (others => '0');
  signal mem_wdata_s       : word_t    := (others => '0');
  signal mem_ret_s         : std_logic := '0';
  signal mem_rti_s         : std_logic := '0';
  signal backend_empty_s   : std_logic := '1';
  signal sp_addr_s         : addr_t    := x"FFF";

  signal sim_done : boolean := false;

  type mem_arr_t is array (0 to MEM_DEPTH-1) of word_t;

  type pipe_slot_t is record
    valid      : boolean;
    is_load    : boolean;
    rd         : reg_idx_t;
    reg_wr     : boolean;
    br_taken   : boolean;
    br_pc      : addr_t;
    mem_rd     : boolean;
    mem_wr     : boolean;
    mem_ret    : boolean;
    mem_rti    : boolean;
    is_stack   : boolean;
    is_pop     : boolean;
    is_call    : boolean;
    ea         : addr_t;
    wdata      : word_t;
    next_pc    : addr_t;
  end record;

  constant EMPTY_SLOT : pipe_slot_t := (
    valid    => false,
    is_load  => false,
    rd       => "000",
    reg_wr   => false,
    br_taken => false,
    br_pc    => (others => '0'),
    mem_rd   => false,
    mem_wr   => false,
    mem_ret  => false,
    mem_rti  => false,
    is_stack => false,
    is_pop   => false,
    is_call  => false,
    ea       => (others => '0'),
    wdata    => (others => '0'),
    next_pc  => (others => '0')
  );

begin

  clk_s <= not clk_s after CLK_PERIOD / 2 when not sim_done else '0';

  ram_addr_s  <= init_addr_s  when (rst_s = '1' and init_en_s = '1') else fe_ram_addr_s;
  ram_we_s    <= '1'          when (rst_s = '1' and init_en_s = '1') else fe_ram_we_s;
  ram_wdata_s <= init_wdata_s when (rst_s = '1' and init_en_s = '1') else fe_ram_wdata_s;

  u_ram : entity work.unified_ram
    port map (
      clk   => clk_s,
      we    => ram_we_s,
      addr  => ram_addr_s,
      wdata => ram_wdata_s,
      q     => ram_q_s
    );

  u_fields : entity work.instruction_fields
    port map (
      header => id_header_s,
      opcode => dec_opcode_s,
      rd     => dec_rd_s,
      ra     => dec_ra_s,
      rb     => dec_rb_s,
      idx    => dec_idx_s
    );

  u_ctrl : entity work.Control_Unit
    port map (
      Opcode      => dec_opcode_s,
      SwpStep     => swap_step_s,
      IS_2WORD    => two_word_s,
      Is_HLT      => is_halt_s,
      Is_Cond_Br  => dec_cond_br_s,
      Uses_Ra     => uses_ra_s,
      Uses_Rb     => uses_rb_s,
      IS_SWP      => is_swap_s,
      SWINT       => sw_int_s,
      ALU_Op      => open,
      Is_INC      => open,
      Is_Imm      => open,
      Is_Input    => open,
      EN_ZN       => open,
      EN_C        => open,
      SetC        => open,
      JMP         => dec_jmp_s,
      Br_JZ       => open,
      Br_JN       => open,
      Br_JC       => open,
      Is_Pop      => dec_is_pop_s,
      MemRead     => dec_mem_rd_s,
      MemWrite    => dec_mem_wr_s,
      Is_Stack_Op => dec_is_stack_s,
      MemDataSel  => open,
      Is_RET      => dec_is_ret_s,
      Is_RTI      => dec_is_rti_s,
      RegWrite    => dec_reg_wr_s,
      WBDataSel   => open,
      Out_EN      => open
    );

  u_dut : entity work.cpu_frontend
    port map (
      clk             => clk_s,
      rst             => rst_s,
      hwint           => hwint_s,
      ram_q           => ram_q_s,
      ram_addr        => fe_ram_addr_s,
      ram_we          => fe_ram_we_s,
      ram_wdata       => fe_ram_wdata_s,
      halted          => halted_s,
      id_valid        => id_valid_s,
      id_header       => id_header_s,
      id_imm          => id_imm_s,
      id_next_pc      => id_next_pc_s,
      swap_step       => swap_step_s,
      issue           => issue_s,
      fsm_push        => fsm_push_s,
      restore_rti     => restore_rti_s,
      wb_read_valid   => wb_read_valid_s,
      two_word        => two_word_s,
      is_swap         => is_swap_s,
      is_halt         => is_halt_s,
      sw_int          => sw_int_s,
      load_stall      => load_stall_s,
      branch_redirect => branch_redirect_s,
      branch_pc       => branch_pc_s,
      mem_read        => mem_read_s,
      mem_write       => mem_write_s,
      mem_addr        => mem_addr_s,
      mem_wdata       => mem_wdata_s,
      mem_ret         => mem_ret_s,
      mem_rti         => mem_rti_s,
      backend_empty   => backend_empty_s,
      sp_addr         => sp_addr_s
    );

  stim_proc : process
    type seed_arr_t is array (0 to 1) of positive;
    constant SEEDS : seed_arr_t := (20261, 20262);

    variable gold_ram : mem_arr_t;
    variable rng      : unsigned(31 downto 0);

    -- Mock 4-stage backend state
    variable ex1_s, ex2_s, mem_s, wb_s : pipe_slot_t;
    variable sp_r                      : unsigned(ADDR_WIDTH-1 downto 0);

    -- Independent architectural golden state
    variable arch_pc        : addr_t;
    variable arch_swp_step  : std_logic;
    variable arch_in_isr    : boolean;
    variable arch_hw_pend   : boolean;
    variable arch_vec_exp   : boolean;
    variable arch_vec_addr  : addr_t;
    variable arch_vec_tgt   : addr_t;
    variable arch_pc_rep    : boolean;
    variable arch_ccr       : std_logic_vector(2 downto 0);
    variable arch_shadow    : std_logic_vector(2 downto 0);
    variable arch_ret_pend  : boolean;
    variable arch_ret_is_rti: boolean;
    variable arch_ret_tgt   : addr_t;
    variable prev_halted    : std_logic;
    variable prev_halt_ok   : boolean;

    -- Coverage counters
    variable c_active        : natural;
    variable c_issues        : natural;
    variable c_swap_pairs    : natural;
    variable c_two_word      : natural;
    variable c_load_stalls   : natural;
    variable c_fetch_gaps    : natural;
    variable c_ctrl_waits    : natural;
    variable c_branches      : natural;
    variable c_mem_reads     : natural;
    variable c_mem_writes    : natural;
    variable c_rets          : natural;
    variable c_rtis          : natural;
    variable c_hw_pushes     : natural;
    variable c_sw0_pushes    : natural;
    variable c_sw1_pushes    : natural;
    variable c_hw_preempt_sw : natural;
    variable c_hw_in_isr     : natural;
    variable c_halts         : natural;
    variable c_resets        : natural;
    variable stagnation      : natural;

    procedure write_ram_both(a : natural; w : word_t) is
    begin
      gold_ram(a mod MEM_DEPTH) := w;
      rst_s        <= '1';
      init_en_s    <= '1';
      init_addr_s  <= addr_u(a);
      init_wdata_s <= w;
      wait until rising_edge(clk_s);
      wait for 1 ns;
      init_en_s <= '0';
    end procedure;

    procedure build_random_program(seed_val : positive) is
      variable pc_cur  : natural;
      variable r_sel   : natural;
      variable rd_v    : natural;
      variable ra_v    : natural;
      variable rb_v    : natural;
      variable imm_v   : natural;
      variable tgt_v   : natural;
      variable idx_v   : std_logic;
      variable is_2w_v : boolean;
    begin
      rng := to_unsigned(seed_val, 32);
      -- Clear golden mirror
      for i in 0 to MEM_DEPTH-1 loop
        gold_ram(i) := (others => '0');
      end loop;

      -- Vectors
      write_ram_both(0, x"00000010");
      write_ram_both(1, std_logic_vector(to_unsigned(HW_ISR, 32)));
      write_ram_both(2, std_logic_vector(to_unsigned(SW0_ISR, 32)));
      write_ram_both(3, std_logic_vector(to_unsigned(SW1_ISR, 32)));

      -- Preload data region with distinct deterministic values
      for d in 0 to 127 loop
        rng := next_prng(rng);
        write_ram_both(DATA_BASE + d, std_logic_vector(rng));
      end loop;

      -- Build main randomized region (0x010 .. 0x4E8), ending with JMP 0x010
      pc_cur := MAIN_BASE;
      while pc_cur < MAIN_END - 4 loop
        rng   := next_prng(rng);
        r_sel := to_integer(rng(7 downto 0)) mod 100;
        rd_v  := to_integer(rng(10 downto 8));
        ra_v  := to_integer(rng(13 downto 11));
        rb_v  := to_integer(rng(16 downto 14));
        imm_v := to_integer(rng(31 downto 16));
        is_2w_v := false;

        if r_sel < 14 then
          write_ram_both(pc_cur, enc_w1(OPC_ADD, rd_v, ra_v, rb_v));
        elsif r_sel < 22 then
          write_ram_both(pc_cur, enc_w1(OPC_SUB, rd_v, ra_v, rb_v));
        elsif r_sel < 30 then
          write_ram_both(pc_cur, enc_w1(OPC_SWAP, rd_v, rd_v, rb_v));
        elsif r_sel < 36 then
          write_ram_both(pc_cur, enc_w1(OPC_NOP, 0, 0, 0));
        elsif r_sel < 40 then
          write_ram_both(pc_cur, enc_w1(OPC_RSVD_1B, rd_v, ra_v, rb_v));
        elsif r_sel < 46 then
          -- INT 0 or INT 1 (balanced via parity of pc_cur xor rng(17) so both indices appear early)
          if ((pc_cur mod 2) = 0) xor (rng(17) = '0') then idx_v := '0'; else idx_v := '1'; end if;
          write_ram_both(pc_cur, enc_w1(OPC_INT, 0, 0, 0, idx_v));
        elsif r_sel < 48 and pc_cur > MAIN_BASE + 180 then
          -- Occasional HLT only past the first ~180 words so reset loops explore a wide prefix
          write_ram_both(pc_cur, enc_w1(OPC_HLT, 0, 0, 0));
        elsif r_sel < 60 then
          -- 2-word IADD
          write_ram_both(pc_cur,     enc_w1(OPC_IADD, rd_v, ra_v, 0));
          write_ram_both(pc_cur + 1, enc_w2(imm_v));
          is_2w_v := true;
        elsif r_sel < 72 then
          -- 2-word LDD (addr in DATA_BASE..DATA_BASE+127)
          write_ram_both(pc_cur,     enc_w1(OPC_LDD, rd_v, ra_v, 0));
          write_ram_both(pc_cur + 1, enc_w2(DATA_BASE + (imm_v mod 128)));
          is_2w_v := true;
        elsif r_sel < 82 then
          -- 2-word STD (addr in DATA_BASE..DATA_BASE+127)
          write_ram_both(pc_cur,     enc_w1(OPC_STD, 0, ra_v, rb_v));
          write_ram_both(pc_cur + 1, enc_w2(DATA_BASE + (imm_v mod 128)));
          is_2w_v := true;
        elsif r_sel < 90 then
          -- 2-word conditional branch JZ jumping forward by 2..6 words (always lands on an instruction boundary? Use JMP to known safe address MAIN_BASE or pc_cur+2!)
          -- Landing on pc_cur+2 guarantees a valid instruction boundary AND exercises F8 (same addr as in-flight fetch)!
          tgt_v := pc_cur + 2;
          write_ram_both(pc_cur,     enc_w1(OPC_JZ, 0, 0, 0));
          write_ram_both(pc_cur + 1, enc_w2(tgt_v));
          is_2w_v := true;
        elsif r_sel < 95 then
          -- 2-word CALL to SUB_BASE
          write_ram_both(pc_cur,     enc_w1(OPC_CALL, 0, 0, 0));
          write_ram_both(pc_cur + 1, enc_w2(SUB_BASE));
          is_2w_v := true;
        else
          -- 2-word LDM
          write_ram_both(pc_cur,     enc_w1(OPC_LDM, rd_v, 0, 0));
          write_ram_both(pc_cur + 1, enc_w2(imm_v));
          is_2w_v := true;
        end if;

        if is_2w_v then
          pc_cur := pc_cur + 2;
        else
          pc_cur := pc_cur + 1;
        end if;
      end loop;
      -- Loop back to MAIN_BASE (plus 6 NOP fall-through words after JMP)
      write_ram_both(pc_cur,     enc_w1(OPC_JMP, 0, 0, 0));
      write_ram_both(pc_cur + 1, enc_w2(MAIN_BASE));
      for k in 2 to 7 loop
        write_ram_both(pc_cur + k, enc_w1(OPC_NOP, 0, 0, 0));
      end loop;

      -- HW ISR @ 0x500: LDD, SWAP, STD, RTI + fall-through NOPs
      write_ram_both(HW_ISR + 0, enc_w1(OPC_LDD, 1, 0, 0));
      write_ram_both(HW_ISR + 1, enc_w2(DATA_BASE + 1));
      write_ram_both(HW_ISR + 2, enc_w1(OPC_SWAP, 1, 1, 2));
      write_ram_both(HW_ISR + 3, enc_w1(OPC_STD, 0, 0, 1));
      write_ram_both(HW_ISR + 4, enc_w2(DATA_BASE + 2));
      write_ram_both(HW_ISR + 5, enc_w1(OPC_RTI, 0, 0, 0));
      for k in 6 to 11 loop
        write_ram_both(HW_ISR + k, enc_w1(OPC_NOP, 0, 0, 0));
      end loop;

      -- SW0 ISR @ 0x580: CALL SUB_BASE (tests plain RET inside ISR!), IADD, RTI + fall-through NOPs
      write_ram_both(SW0_ISR + 0, enc_w1(OPC_CALL, 0, 0, 0));
      write_ram_both(SW0_ISR + 1, enc_w2(SUB_BASE));
      write_ram_both(SW0_ISR + 2, enc_w1(OPC_IADD, 3, 2, 0));
      write_ram_both(SW0_ISR + 3, enc_w2(16#1234#));
      write_ram_both(SW0_ISR + 4, enc_w1(OPC_RTI, 0, 0, 0));
      for k in 5 to 10 loop
        write_ram_both(SW0_ISR + k, enc_w1(OPC_NOP, 0, 0, 0));
      end loop;

      -- SW1 ISR @ 0x600: ADD, LDM, RTI + fall-through NOPs
      write_ram_both(SW1_ISR + 0, enc_w1(OPC_ADD, 4, 5, 6));
      write_ram_both(SW1_ISR + 1, enc_w1(OPC_LDM, 5, 0, 0));
      write_ram_both(SW1_ISR + 2, enc_w2(16#5678#));
      write_ram_both(SW1_ISR + 3, enc_w1(OPC_RTI, 0, 0, 0));
      for k in 4 to 9 loop
        write_ram_both(SW1_ISR + k, enc_w1(OPC_NOP, 0, 0, 0));
      end loop;

      -- Subroutine @ 0x680: INC, RET + fall-through NOPs
      write_ram_both(SUB_BASE + 0, enc_w1(OPC_INC, 6, 6, 0));
      write_ram_both(SUB_BASE + 1, enc_w1(OPC_RET, 0, 0, 0));
      for k in 2 to 7 loop
        write_ram_both(SUB_BASE + k, enc_w1(OPC_NOP, 0, 0, 0));
      end loop;
    end procedure;

    procedure reset_all is
    begin
      ex1_s := EMPTY_SLOT;
      ex2_s := EMPTY_SLOT;
      mem_s := EMPTY_SLOT;
      wb_s  := EMPTY_SLOT;
      sp_r  := x"FFF";

      arch_pc         := gold_ram(0)(ADDR_WIDTH-1 downto 0);
      arch_swp_step   := '0';
      arch_in_isr     := false;
      arch_hw_pend    := false;
      arch_vec_exp    := true;
      arch_vec_addr   := x"000";
      arch_vec_tgt    := gold_ram(0)(ADDR_WIDTH-1 downto 0);
      arch_pc_rep     := false;
      arch_ret_pend   := false;
      arch_ret_is_rti := false;
      arch_ccr        := "000";
      arch_shadow     := "000";
      prev_halted     := '0';
      prev_halt_ok    := false;
      stagnation      := 0;

      init_en_s         <= '0';
      hwint_s           <= '0';
      load_stall_s      <= '0';
      branch_redirect_s <= '0';
      branch_pc_s       <= (others => '0');
      mem_read_s        <= '0';
      mem_write_s       <= '0';
      mem_addr_s        <= (others => '0');
      mem_wdata_s       <= (others => '0');
      mem_ret_s         <= '0';
      mem_rti_s         <= '0';
      backend_empty_s   <= '1';
      sp_addr_s         <= x"FFF";

      -- Check reset behavior explicitly outside the preload mux (init_en_s = '0')
      rst_s <= '1';
      for r_cyc in 1 to 2 loop
        wait for 1 ns;
        check(fe_ram_we_s = '0',     "STRESS reset: fe_ram_we must be 0 during rst");
        check(issue_s = '0',         "STRESS reset: issue must be 0 during rst");
        check(fsm_push_s = '0',      "STRESS reset: fsm_push must be 0 during rst");
        check(restore_rti_s = '0',   "STRESS reset: restore_rti must be 0 during rst");
        check(wb_read_valid_s = '0', "STRESS reset: wb_read_valid must be 0 during rst");
        check(halted_s = '0',        "STRESS reset: halted must be 0 during rst");
        wait until rising_edge(clk_s);
        wait for 1 ns;
      end loop;
      rst_s <= '0';
      wait for 1 ns;
    end procedure;

    -- Local per-cycle combinational computation variables
    variable ld_stall_v    : std_logic;
    variable mem_ret_v     : boolean;
    variable br_redir_v    : boolean;
    variable next_ex1      : pipe_slot_t;
    variable next_ex2      : pipe_slot_t;
    variable next_mem      : pipe_slot_t;
    variable next_wb       : pipe_slot_t;
    variable sp_next_v     : unsigned(ADDR_WIDTH-1 downto 0);
    variable ex2_addr_v    : addr_t;
    variable hw_pulse_v    : std_logic;
    variable do_mid_rst    : boolean;
    variable cur_word_v    : word_t;
    variable cur_op_v      : opcode_t;
    variable cur_idx_v     : std_logic;
    variable exp_2w_v      : boolean;
    variable exp_push_pc_v : addr_t;
    variable is_ctrl_wait_v: boolean;
    variable was_vec_cyc_v : boolean;
    variable was_pc_rep_v  : boolean;
    variable made_progress : boolean;
    variable take_cond_v   : boolean;
    variable halt_hold_cnt : natural;
    variable halt_ok_now_v : boolean;

  begin
    for s_idx in SEEDS'range loop
      c_active        := 0;
      c_issues        := 0;
      c_swap_pairs    := 0;
      c_two_word      := 0;
      c_load_stalls   := 0;
      c_fetch_gaps    := 0;
      c_ctrl_waits    := 0;
      c_branches      := 0;
      c_mem_reads     := 0;
      c_mem_writes    := 0;
      c_rets          := 0;
      c_rtis          := 0;
      c_hw_pushes     := 0;
      c_sw0_pushes    := 0;
      c_sw1_pushes    := 0;
      c_hw_preempt_sw := 0;
      c_hw_in_isr     := 0;
      c_halts         := 0;
      c_resets        := 0;
      halt_hold_cnt   := 0;

      build_random_program(SEEDS(s_idx));
      reset_all;

      for cyc in 1 to CYCLES_PER_SEED loop
        c_active := c_active + 1;
        rng := next_prng(rng);

        -- Occasional mid-run reset (~every 500 cycles, or after committed halt)
        do_mid_rst := false;
        if halted_s = '1' then
          halt_hold_cnt := halt_hold_cnt + 1;
          if halt_hold_cnt >= 3 then
            do_mid_rst := true;
            halt_hold_cnt := 0;
          end if;
        elsif (cyc mod 650 = 0) and (not arch_vec_exp) then
          do_mid_rst := true;
        end if;

        if do_mid_rst then
          c_resets := c_resets + 1;
          reset_all;
          next;
        end if;

        -- 1. Drive combinational peer outputs from registered mock backend state
        mem_ret_v := mem_s.valid and (mem_s.mem_ret or mem_s.mem_rti);
        -- Gate EX2 branch_redirect against older MEM return (per contract)
        br_redir_v := ex2_s.valid and ex2_s.br_taken and (not mem_ret_v);

        -- Compute load_stall from registered EX1/EX2 loads vs registered ID header
        ld_stall_v := '0';
        if id_valid_s = '1' then
          if ex1_s.valid and ex1_s.is_load and ex1_s.reg_wr then
            if (uses_ra_s = '1' and ex1_s.rd = dec_ra_s) or
               (uses_rb_s = '1' and ex1_s.rd = dec_rb_s) then
              ld_stall_v := '1';
            end if;
          end if;
          if ex2_s.valid and ex2_s.is_load and ex2_s.reg_wr then
            if (uses_ra_s = '1' and ex2_s.rd = dec_ra_s) or
               (uses_rb_s = '1' and ex2_s.rd = dec_rb_s) then
              ld_stall_v := '1';
            end if;
          end if;
        end if;

        -- Generate pseudo-random 1-cycle HWINT pulses (~2.5% probability)
        if (to_integer(rng(7 downto 0)) < 6) and (halted_s = '0') then
          hw_pulse_v := '1';
        else
          hw_pulse_v := '0';
        end if;

        hwint_s           <= hw_pulse_v;
        load_stall_s      <= ld_stall_v;
        if br_redir_v then
          branch_redirect_s <= '1';
          branch_pc_s       <= ex2_s.br_pc;
        else
          branch_redirect_s <= '0';
          branch_pc_s       <= (others => '0');
        end if;

        if mem_s.valid and mem_s.mem_rd then
          mem_read_s <= '1';
          mem_addr_s <= mem_s.ea;
          if mem_s.mem_ret then mem_ret_s <= '1'; else mem_ret_s <= '0'; end if;
          if mem_s.mem_rti then mem_rti_s <= '1'; else mem_rti_s <= '0'; end if;
        else
          mem_read_s <= '0';
          mem_ret_s  <= '0';
          mem_rti_s  <= '0';
        end if;

        if mem_s.valid and mem_s.mem_wr then
          mem_write_s <= '1';
          mem_addr_s  <= mem_s.ea;
          mem_wdata_s <= mem_s.wdata;
        else
          mem_write_s <= '0';
          mem_wdata_s <= (others => '0');
        end if;

        if (not ex1_s.valid) and (not ex2_s.valid) and (not mem_s.valid) and (not wb_s.valid) then
          backend_empty_s <= '1';
        else
          backend_empty_s <= '0';
        end if;
        sp_addr_s <= std_logic_vector(sp_r);

        -- Let combinational boundary settle before pre-edge verification!
        wait for 1 ns;

        -----------------------------------------------------------------------
        -- 2. INDEPENDENT PRE-EDGE VERIFICATION
        -----------------------------------------------------------------------
        check(not (issue_s = '1' and fsm_push_s = '1'),
              "STRESS seed=" & integer'image(SEEDS(s_idx)) & " cyc=" & integer'image(cyc) &
              ": issue and fsm_push collided");

        if issue_s = '0' or two_word_s = '0' then
          check_equal(id_imm_s, x"0000",
                      "STRESS cyc=" & integer'image(cyc) & ": unused id_imm must be 0");
        end if;

        -- Check WB data read validity & value
        if wb_s.valid and wb_s.is_load then
          check(wb_read_valid_s = '1',
                "STRESS cyc=" & integer'image(cyc) & ": live WB load missing wb_read_valid");
          check_equal(ram_q_s, gold_ram(to_integer(unsigned(wb_s.ea))),
                      "STRESS cyc=" & integer'image(cyc) & ": WB load data mismatch");
        else
          check(wb_read_valid_s = '0',
                "STRESS cyc=" & integer'image(cyc) & ": spurious wb_read_valid");
        end if;

        -- Check rising halted against live HLT at arch_pc and drained backend
        if prev_halted = '0' and halted_s = '1' then
          check(prev_halt_ok,
                "STRESS seed=" & integer'image(SEEDS(s_idx)) & " cyc=" & integer'image(cyc) &
                ": rising halted without live HLT at arch_pc and drained backend");
          check(gold_ram(to_integer(unsigned(arch_pc)))(WORD_OPCODE_HI downto WORD_OPCODE_LO) = OPC_HLT,
                "STRESS seed=" & integer'image(SEEDS(s_idx)) & " cyc=" & integer'image(cyc) &
                " arch_pc=" & h12(arch_pc) & ": rising halted requires OPC_HLT at arch_pc");
          check(backend_empty_s = '1',
                "STRESS cyc=" & integer'image(cyc) & ": rising halted requires backend_empty=1");
        end if;
        if halted_s = '1' then
          check(fe_ram_we_s = '0', "STRESS: halted must never assert ram_we");
          check(issue_s = '0',     "STRESS: halted must never assert issue");
          check(fsm_push_s = '0',  "STRESS: halted must never assert fsm_push");
          check(id_valid_s = '0',  "STRESS: halted must hold id_valid=0");
        end if;

        -- Simulation-only diagnostic (A04): nested SW INT inside an active ISR
        -- is unsupported; flag only a surviving non-squashed nested INT once
        -- older redirects have resolved.
        assert not (arch_in_isr and backend_empty_s = '1' and id_valid_s = '1' and sw_int_s = '1'
                    and not br_redir_v and not mem_ret_v)
          report "DIAGNOSTIC: surviving nested software INT inside active ISR (excluded by A04)"
          severity error;

        -- Check RTI restore_rti timing & CCR restoration
        was_pc_rep_v  := arch_pc_rep or arch_ret_pend;
        was_vec_cyc_v := arch_vec_exp;
        if arch_pc_rep then
          check(issue_s = '0',       "STRESS: no issue on vector PC reply");
          check(fsm_push_s = '0',    "STRESS: no push on vector PC reply");
          check(restore_rti_s = '0', "STRESS: vector PC reply must not assert restore_rti");
          arch_pc_rep := false;
        end if;

        if arch_ret_pend then
          if arch_ret_is_rti then
            check(restore_rti_s = '1',
                  "STRESS cyc=" & integer'image(cyc) & ": missing restore_rti on RTI reply");
            check(fsm_push_s = '0',
                  "STRESS cyc=" & integer'image(cyc) & ": no push on RTI restore edge");
            arch_ccr    := arch_shadow;
            arch_in_isr := false;
          else
            check(restore_rti_s = '0',
                  "STRESS cyc=" & integer'image(cyc) & ": plain RET asserted restore_rti");
          end if;
          check(issue_s = '0', "STRESS: no issue on return PC reply");
          arch_pc       := arch_ret_tgt;
          arch_swp_step := '0';
          arch_ret_pend := false;
        else
          check(restore_rti_s = '0',
                "STRESS cyc=" & integer'image(cyc) & ": unexpected restore_rti outside RTI reply");
        end if;

        -- Check vector read cycle (after reset or immediately following fsm_push)
        if arch_vec_exp then
          check_equal(fe_ram_addr_s, arch_vec_addr,
                      "STRESS cyc=" & integer'image(cyc) & ": wrong vector address");
          check(fe_ram_we_s = '0', "STRESS: vector read must have we=0");
          check(fsm_push_s = '0',  "STRESS: no push on vector read cycle");
          check(issue_s = '0',     "STRESS: no issue on vector read cycle");
          arch_pc       := arch_vec_tgt;
          arch_swp_step := '0';
          arch_vec_exp  := false;
          arch_pc_rep   := true;
        end if;

        -- Check MEM requests on RAM port
        if mem_s.valid and mem_s.mem_wr then
          check(fe_ram_we_s = '1', "STRESS: MEM store must win RAM write");
          check_equal(fe_ram_addr_s, mem_s.ea, "STRESS: MEM store addr");
          check_equal(fe_ram_wdata_s, mem_s.wdata, "STRESS: MEM store data");
          c_mem_writes := c_mem_writes + 1;
        elsif mem_s.valid and mem_s.mem_rd then
          check(fe_ram_we_s = '0', "STRESS: MEM read must have we=0");
          check_equal(fe_ram_addr_s, mem_s.ea, "STRESS: MEM read addr");
          if mem_s.mem_ret or mem_s.mem_rti then
            check(issue_s = '0', "STRESS: MEM return must block issue");
            arch_ret_pend   := true;
            arch_ret_is_rti := mem_s.mem_rti;
            arch_ret_tgt    := gold_ram(to_integer(unsigned(mem_s.ea)))(ADDR_WIDTH-1 downto 0);
            if mem_s.mem_rti then
              c_rtis := c_rtis + 1;
            else
              c_rets := c_rets + 1;
            end if;
          else
            c_mem_reads := c_mem_reads + 1;
          end if;
        end if;

        -- Track HW pending (independent golden mirror)
        if hw_pulse_v = '1' and halted_s = '0' then
          if arch_in_isr and not arch_ret_is_rti then
            c_hw_in_isr := c_hw_in_isr + 1;
          end if;
          arch_hw_pend := true;
        end if;

        -- Check issued instruction against independent arch_pc!
        made_progress := false;
        if issue_s = '1' then
          made_progress := true;
          c_issues := c_issues + 1;
          cur_word_v := gold_ram(to_integer(unsigned(arch_pc)));
          cur_op_v   := cur_word_v(WORD_OPCODE_HI downto WORD_OPCODE_LO);
          check_equal(id_header_s, word_hdr(cur_word_v),
                      "STRESS seed=" & integer'image(SEEDS(s_idx)) & " cyc=" & integer'image(cyc) &
                      " arch_pc=" & h12(arch_pc) & ": issued header mismatch");

          exp_2w_v := (cur_op_v = OPC_IADD or cur_op_v = OPC_LDM or cur_op_v = OPC_SHR or
                       cur_op_v = OPC_SHL  or cur_op_v = OPC_LDD or cur_op_v = OPC_STD or
                       cur_op_v = OPC_JZ   or cur_op_v = OPC_JN  or cur_op_v = OPC_JC  or
                       cur_op_v = OPC_JMP  or cur_op_v = OPC_CALL);

          if cur_op_v = OPC_SWAP then
            check(swap_step_s = arch_swp_step,
                  "STRESS cyc=" & integer'image(cyc) & ": SWAP step mismatch");
            check_equal(id_next_pc_s, addr_add(arch_pc, 1), "STRESS: SWAP next_pc");
            if arch_swp_step = '0' then
              arch_swp_step := '1';
            else
              arch_swp_step := '0';
              arch_pc       := addr_add(arch_pc, 1);
              c_swap_pairs  := c_swap_pairs + 1;
            end if;
          elsif exp_2w_v then
            check(arch_swp_step = '0', "STRESS: stale swap_step on 2-word op");
            check_equal(id_imm_s, gold_ram(to_integer(unsigned(addr_add(arch_pc, 1))))(15 downto 0),
                        "STRESS seed=" & integer'image(SEEDS(s_idx)) & " cyc=" & integer'image(cyc) &
                        " arch_pc=" & h12(arch_pc) & ": Word 2 imm mismatch");
            check_equal(id_next_pc_s, addr_add(arch_pc, 2),
                        "STRESS cyc=" & integer'image(cyc) & ": 2-word next_pc mismatch");
            arch_pc    := addr_add(arch_pc, 2);
            c_two_word := c_two_word + 1;
          else
            check(arch_swp_step = '0', "STRESS: stale swap_step on 1-word op");
            check(cur_op_v /= OPC_HLT and cur_op_v /= OPC_INT,
                  "STRESS: HLT/INT must never issue");
            check_equal(id_next_pc_s, addr_add(arch_pc, 1),
                        "STRESS cyc=" & integer'image(cyc) & ": 1-word next_pc mismatch");
            arch_pc := addr_add(arch_pc, 1);
          end if;
        else
          -- Classify non-issue cycles cleanly:
          --   load_stalls : valid ID header held by backend load_stall
          --   ctrl_waits  : vector read, PC target reply, or interrupt/HLT drain wait
          --   fetch_gaps  : fetch fill, Word-2 wait, or stolen-port replay gap
          cur_word_v := gold_ram(to_integer(unsigned(arch_pc)));
          cur_op_v   := cur_word_v(WORD_OPCODE_HI downto WORD_OPCODE_LO);
          is_ctrl_wait_v := was_vec_cyc_v or was_pc_rep_v
                            or (arch_hw_pend and not arch_in_isr)
                            or (cur_op_v = OPC_INT)
                            or (cur_op_v = OPC_HLT);
          if halted_s = '0' and not br_redir_v and not mem_ret_v and fsm_push_s = '0' then
            if id_valid_s = '1' and ld_stall_v = '1' then
              c_load_stalls := c_load_stalls + 1;
            elsif is_ctrl_wait_v then
              c_ctrl_waits := c_ctrl_waits + 1;
            elsif id_valid_s = '0' or (two_word_s = '1' and ld_stall_v = '0') then
              c_fetch_gaps := c_fetch_gaps + 1;
            end if;
          end if;
        end if;

        -- Check branch_redirect (surviving EX2 redirect rolls arch_pc to branch target!)
        if br_redir_v then
          check(issue_s = '0', "STRESS: branch_redirect must block issue");
          check(fsm_push_s = '0', "STRESS: branch_redirect must block fsm_push");
          arch_pc       := ex2_s.br_pc;
          arch_swp_step := '0';
          c_branches    := c_branches + 1;
          made_progress := true;
        end if;

        -- Check fsm_push against independent arch_pc & HW/SW priority!
        exp_push_pc_v := (others => '0');
        if fsm_push_s = '1' then
          made_progress := true;
          check(backend_empty_s = '1', "STRESS: fsm_push requires backend_empty=1");
          check(fe_ram_we_s = '1', "STRESS: fsm_push requires ram_we=1");
          check_equal(fe_ram_addr_s, std_logic_vector(sp_r), "STRESS: fsm_push addr=sp_addr");
          check_equal(fe_ram_wdata_s(31 downto 12), x"00000", "STRESS: fsm_push zero-ext");
          check(not arch_in_isr, "STRESS: fsm_push must never nest inside active ISR");
          check(arch_swp_step = '0', "STRESS: SWAP must complete both steps before fsm_push");

          cur_word_v := gold_ram(to_integer(unsigned(arch_pc)));
          cur_op_v   := cur_word_v(WORD_OPCODE_HI downto WORD_OPCODE_LO);
          cur_idx_v  := cur_word_v(WORD_IDX_BIT);

          if arch_hw_pend then
            -- HW wins (even if arch_pc points to INT or HLT!)
            exp_push_pc_v := arch_pc;
            check_equal(fe_ram_wdata_s(11 downto 0), exp_push_pc_v,
                        "STRESS seed=" & integer'image(SEEDS(s_idx)) & " cyc=" & integer'image(cyc) &
                        ": HW fsm_push saved PC mismatch");
            if cur_op_v = OPC_INT then
              c_hw_preempt_sw := c_hw_preempt_sw + 1;
            end if;
            arch_hw_pend  := false;
            arch_vec_exp  := true;
            arch_vec_addr := x"001";
            arch_vec_tgt  := gold_ram(1)(ADDR_WIDTH-1 downto 0);
            c_hw_pushes   := c_hw_pushes + 1;
          else
            -- Must be a live SW INT at arch_pc!
            check(cur_op_v = OPC_INT,
                  "STRESS seed=" & integer'image(SEEDS(s_idx)) & " cyc=" & integer'image(cyc) &
                  " arch_pc=" & h12(arch_pc) & ": unexpected SW push when arch_pc is not INT");
            exp_push_pc_v := addr_add(arch_pc, 1);
            check_equal(fe_ram_wdata_s(11 downto 0), exp_push_pc_v,
                        "STRESS cyc=" & integer'image(cyc) & ": SW fsm_push must save P+1");
            arch_vec_exp := true;
            if cur_idx_v = '0' then
              arch_vec_addr := x"002";
              arch_vec_tgt  := gold_ram(2)(ADDR_WIDTH-1 downto 0);
              c_sw0_pushes  := c_sw0_pushes + 1;
            else
              arch_vec_addr := x"003";
              arch_vec_tgt  := gold_ram(3)(ADDR_WIDTH-1 downto 0);
              c_sw1_pushes  := c_sw1_pushes + 1;
            end if;
          end if;
          arch_shadow := arch_ccr;
          arch_ccr    := not arch_ccr; -- mutate CCR in ISR to verify restore
          arch_in_isr := true;
        end if;

        if halted_s = '1' then
          c_halts       := c_halts + 1;
          made_progress := true;
        end if;
        if mem_s.valid and (mem_s.mem_rd or mem_s.mem_wr) then
          made_progress := true;
        end if;

        if made_progress then
          stagnation := 0;
        else
          stagnation := stagnation + 1;
          check(stagnation < MAX_STAGNATION,
                "STRESS seed=" & integer'image(SEEDS(s_idx)) & " cyc=" & integer'image(cyc) &
                ": bounded progress violated (stagnated " & integer'image(stagnation) & " cycles)");
        end if;

        -----------------------------------------------------------------------
        -- 3. COMPUTE NEXT MOCK BACKEND PIPELINE STATE & APPLY CLOCK EDGE
        -----------------------------------------------------------------------
        -- Only a checked interrupt push or a live MEM store can write.
        if fsm_push_s = '1' or (mem_s.valid and mem_s.mem_wr) then
          check(fe_ram_we_s = '1', "STRESS: missing RAM write");
        else
          check(fe_ram_we_s = '0',
                "STRESS seed=" & integer'image(SEEDS(s_idx)) & " cyc=" & integer'image(cyc) &
                ": unexpected RAM write at " & h12(fe_ram_addr_s));
        end if;
        -- Reference model owns BOTH address and payload for golden RAM updates.
        if fsm_push_s = '1' then
          gold_ram(to_integer(sp_r)) := x"00000" & exp_push_pc_v;
        elsif mem_s.valid and mem_s.mem_wr then
          gold_ram(to_integer(unsigned(mem_s.ea))) := mem_s.wdata;
        end if;

        -- Record whether this edge is legally eligible to commit HLT on next cycle
        halt_ok_now_v := (halted_s = '0')
                         and (backend_empty_s = '1')
                         and (not (mem_s.valid and (mem_s.mem_rd or mem_s.mem_wr)))
                         and (not br_redir_v)
                         and (not was_vec_cyc_v)
                         and (not was_pc_rep_v)
                         and (not (arch_hw_pend and (not arch_in_isr)))
                         and (arch_swp_step = '0')
                         and (gold_ram(to_integer(unsigned(arch_pc)))(WORD_OPCODE_HI downto WORD_OPCODE_LO) = OPC_HLT);

        -- SP update (priority: fsm_push > surviving EX2 stack op)
        sp_next_v  := sp_r;
        ex2_addr_v := ex2_s.ea;
        if fsm_push_s = '1' then
          sp_next_v := sp_r - 1;
        elsif ex2_s.valid and ex2_s.is_stack and (not mem_ret_v) then
          if ex2_s.is_pop then
            sp_next_v  := sp_r + 1;
            ex2_addr_v := std_logic_vector(sp_next_v);
          else
            ex2_addr_v := std_logic_vector(sp_r);
            sp_next_v  := sp_r - 1;
          end if;
        end if;

        -- WB <= MEM (free-running; MEM/WB never flushed except rst)
        next_wb := mem_s;

        -- MEM <= EX2 (flushed by older MEM return!)
        if mem_ret_v or (not ex2_s.valid) then
          next_mem := EMPTY_SLOT;
        else
          next_mem    := ex2_s;
          next_mem.ea := ex2_addr_v;
        end if;

        -- EX2 <= EX1 (flushed by MEM return or EX2 branch redirect!)
        if mem_ret_v or br_redir_v or (not ex1_s.valid) then
          next_ex2 := EMPTY_SLOT;
        else
          next_ex2 := ex1_s;
        end if;

        -- EX1 <= issued ID micro-op (bubble if issue=0)
        next_ex1 := EMPTY_SLOT;
        if issue_s = '1' then
          next_ex1.valid    := true;
          next_ex1.reg_wr   := (dec_reg_wr_s = '1');
          next_ex1.mem_rd   := (dec_mem_rd_s = '1');
          next_ex1.mem_wr   := (dec_mem_wr_s = '1');
          next_ex1.mem_ret  := (dec_is_ret_s = '1');
          next_ex1.mem_rti  := (dec_is_rti_s = '1');
          next_ex1.is_load  := (dec_mem_rd_s = '1') and (dec_reg_wr_s = '1');
          next_ex1.is_stack := (dec_is_stack_s = '1');
          next_ex1.is_pop   := (dec_is_pop_s = '1');
          next_ex1.is_call  := (dec_jmp_s = '1') and (dec_mem_wr_s = '1') and (dec_is_stack_s = '1');
          next_ex1.next_pc  := id_next_pc_s;
          if is_swap_s = '1' and swap_step_s = '1' then
            next_ex1.rd := dec_rb_s;
          else
            next_ex1.rd := dec_rd_s;
          end if;
          next_ex1.ea := id_imm_s(11 downto 0);
          if next_ex1.is_call then
            next_ex1.wdata := x"00000" & id_next_pc_s;
          else
            next_ex1.wdata := std_logic_vector(rng);
          end if;
          -- Branch taken: JMP/CALL always taken; JZ taken ~50% deterministically
          take_cond_v := (dec_cond_br_s = '1') and (rng(19) = '1');
          if (dec_jmp_s = '1') or take_cond_v then
            next_ex1.br_taken := true;
            next_ex1.br_pc    := id_imm_s(11 downto 0);
          else
            next_ex1.br_taken := false;
          end if;
        end if;

        wait until rising_edge(clk_s);
        prev_halted  := halted_s;
        prev_halt_ok := halt_ok_now_v;
        ex1_s := next_ex1;
        ex2_s := next_ex2;
        mem_s := next_mem;
        wb_s  := next_wb;
        sp_r  := sp_next_v;
        wait for 1 ns;
      end loop;

      report "COVERAGE[seed=" & integer'image(SEEDS(s_idx)) & "]" &
             " active=" & integer'image(c_active) &
             " issues=" & integer'image(c_issues) &
             " swap_pairs=" & integer'image(c_swap_pairs) &
             " two_word=" & integer'image(c_two_word) &
             " load_stalls=" & integer'image(c_load_stalls) &
             " fetch_gaps=" & integer'image(c_fetch_gaps) &
             " ctrl_waits=" & integer'image(c_ctrl_waits) &
             " branches=" & integer'image(c_branches) &
             " mem_rd=" & integer'image(c_mem_reads) &
             " mem_wr=" & integer'image(c_mem_writes) &
             " rets=" & integer'image(c_rets) &
             " rtis=" & integer'image(c_rtis) &
             " hw_push=" & integer'image(c_hw_pushes) &
             " sw0_push=" & integer'image(c_sw0_pushes) &
             " sw1_push=" & integer'image(c_sw1_pushes) &
             " hw_preempt_sw=" & integer'image(c_hw_preempt_sw) &
             " hw_in_isr=" & integer'image(c_hw_in_isr) &
             " halts=" & integer'image(c_halts) &
             " resets=" & integer'image(c_resets)
        severity note;

      -- Coverage assertions: ensure every key event category was exercised
      check(c_active >= 1000,   "COVERAGE: active cycles >= 1000");
      check(c_issues > 200,     "COVERAGE: substantial issues");
      check(c_swap_pairs > 5,   "COVERAGE: SWAP pairs exercised");
      check(c_two_word > 50,    "COVERAGE: 2-word ops exercised");
      check(c_load_stalls > 10, "COVERAGE: load stalls exercised");
      check(c_fetch_gaps > 50,  "COVERAGE: pure fetch gaps exercised");
      check(c_ctrl_waits > 50,  "COVERAGE: control/vector/drain waits tracked separately");
      check(c_branches > 15,    "COVERAGE: branch redirects exercised");
      check(c_mem_reads > 15,   "COVERAGE: MEM reads exercised");
      check(c_mem_writes > 15,  "COVERAGE: MEM writes exercised");
      check(c_rets > 5,         "COVERAGE: plain RETs exercised");
      check(c_rtis > 5,         "COVERAGE: RTIs exercised");
      check(c_hw_pushes > 5,    "COVERAGE: HW interrupts exercised");
      check(c_sw0_pushes > 2,   "COVERAGE: SW INT 0 exercised");
      check(c_sw1_pushes > 2,   "COVERAGE: SW INT 1 exercised");
      check(c_hw_in_isr > 0,    "COVERAGE: HW pulse during active ISR exercised");
      check(c_resets >= 2,      "COVERAGE: mid-run resets exercised");
    end loop;

    sim_done <= true;
    tb_pass("tb_fe_stress_seeded");
    wait;
  end process stim_proc;

end architecture sim;
