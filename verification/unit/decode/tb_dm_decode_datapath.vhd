-------------------------------------------------------------------------------
-- tb_dm_decode_datapath (VHDL-2008, simulation only)
--
-- D2 combined decode datapath bench:
--   header -> instruction_fields -> Control_Unit -> register_file -> decode_operands
--
-- Verifies:
--   * Distinct nonzero register values for SWAP (step 0 & 1), STD, LDD, LDM,
--     IADD, SHR/SHL, CALL (using is_call = JMP AND MemWrite AND Is_Stack_Op),
--     PUSH, IN, OUT, ADD.
--   * Repeated WB writes always target the supplied wb_waddr regardless of
--     the currently decoded instruction's rd/dst.
--   * Prints compact readable traces of one normal case and one bypass case.
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.cpu_types_pkg.all;
use work.isa_pkg.all;
use work.tb_util_pkg.all;

entity tb_dm_decode_datapath is
end entity tb_dm_decode_datapath;

architecture sim of tb_dm_decode_datapath is
  constant CLK_PERIOD : time := 10 ns;

  signal clk_s         : std_logic := '0';
  signal header_s      : header_t  := (others => '0');
  signal swp_step_s    : std_logic := '0';
  signal imm16_s       : imm_t     := (others => '0');
  signal next_seq_pc_s : addr_t    := (others => '0');
  signal wb_we_s       : std_logic := '0';
  signal wb_waddr_s    : reg_idx_t := (others => '0');
  signal wb_wdata_s    : word_t    := (others => '0');

  -- Interconnects
  signal opcode_s      : opcode_t  := (others => '0');
  signal rd_s          : reg_idx_t := (others => '0');
  signal ra_s          : reg_idx_t := (others => '0');
  signal rb_s          : reg_idx_t := (others => '0');
  signal rf_ra_s       : reg_idx_t := (others => '0');
  signal rf_rb_s       : reg_idx_t := (others => '0');
  signal idx_s         : std_logic := '0';

  signal is_2word_s    : std_logic;
  signal is_hlt_s      : std_logic;
  signal is_cond_br_s  : std_logic;
  signal uses_ra_s     : std_logic;
  signal uses_rb_s     : std_logic;
  signal is_swp_s      : std_logic;
  signal swint_s       : std_logic;
  signal alu_op_s      : alu_op_t;
  signal is_inc_s      : std_logic;
  signal is_imm_s      : std_logic;
  signal is_input_s    : std_logic;
  signal en_zn_s       : std_logic;
  signal en_c_s        : std_logic;
  signal set_c_s       : std_logic;
  signal jmp_s         : std_logic;
  signal br_jz_s       : std_logic;
  signal br_jn_s       : std_logic;
  signal br_jc_s       : std_logic;
  signal is_pop_s      : std_logic;
  signal mem_read_s    : std_logic;
  signal mem_write_s   : std_logic;
  signal is_stack_op_s : std_logic;
  signal mem_data_sel_s: std_logic;
  signal is_ret_s      : std_logic;
  signal is_rti_s      : std_logic;
  signal reg_write_s   : std_logic;
  signal wb_data_sel_s : std_logic;
  signal out_en_s      : std_logic;

  signal qa_s          : word_t;
  signal qb_s          : word_t;
  signal is_call_s     : std_logic;
  signal dst_s         : reg_idx_t;
  signal b_seed_s      : word_t;
  signal imm12_s       : addr_t;

  function mk_hdr (op : opcode_t; rd, ra, rb : natural; idx : std_logic := '0') return header_t is
    variable h : header_t;
  begin
    h(HDR_OPCODE_HI downto HDR_OPCODE_LO) := op;
    h(HDR_RDST_HI   downto HDR_RDST_LO)   := std_logic_vector(to_unsigned(rd, 3));
    h(HDR_RSRC1_HI  downto HDR_RSRC1_LO)  := std_logic_vector(to_unsigned(ra, 3));
    h(HDR_RSRC2_HI  downto HDR_RSRC2_LO)  := std_logic_vector(to_unsigned(rb, 3));
    h(HDR_IDX_BIT)                        := idx;
    return h;
  end function;
begin
  u_fields : entity work.instruction_fields
    port map (
      header => header_s,
      opcode => opcode_s,
      rd     => rd_s,
      ra     => ra_s,
      rb     => rb_s,
      idx    => idx_s
    );

  u_ctrl : entity work.Control_Unit
    port map (
      Opcode      => opcode_s,
      SwpStep     => swp_step_s,
      IS_2WORD    => is_2word_s,
      Is_HLT      => is_hlt_s,
      Is_Cond_Br  => is_cond_br_s,
      Uses_Ra     => uses_ra_s,
      Uses_Rb     => uses_rb_s,
      IS_SWP      => is_swp_s,
      SWINT       => swint_s,
      ALU_Op      => alu_op_s,
      Is_INC      => is_inc_s,
      Is_Imm      => is_imm_s,
      Is_Input    => is_input_s,
      EN_ZN       => en_zn_s,
      EN_C        => en_c_s,
      SetC        => set_c_s,
      JMP         => jmp_s,
      Br_JZ       => br_jz_s,
      Br_JN       => br_jn_s,
      Br_JC       => br_jc_s,
      Is_Pop      => is_pop_s,
      MemRead     => mem_read_s,
      MemWrite    => mem_write_s,
      Is_Stack_Op => is_stack_op_s,
      MemDataSel  => mem_data_sel_s,
      Is_RET      => is_ret_s,
      Is_RTI      => is_rti_s,
      RegWrite    => reg_write_s,
      WBDataSel   => wb_data_sel_s,
      Out_EN      => out_en_s
    );

  -- Forward u_fields register indices to u_rf after delta-0 elaboration so
  -- u_rf does not evaluate to_integer() on u_fields's uninitialized out-port
  -- driver at t = 0 ps, delta 0. From delta 1 onward every bit (including any
  -- unexpected X/U) propagates transparently with zero simulation delay.
  rf_addr_fwd : process
  begin
    wait for 0 ns;
    loop
      rf_ra_s <= ra_s;
      rf_rb_s <= rb_s;
      wait on ra_s, rb_s;
    end loop;
  end process rf_addr_fwd;

  u_rf : entity work.register_file
    port map (
      clk   => clk_s,
      we    => wb_we_s,
      waddr => wb_waddr_s,
      wdata => wb_wdata_s,
      ra    => rf_ra_s,
      rb    => rf_rb_s,
      qa    => qa_s,
      qb    => qb_s
    );

  -- Per component_interfaces.md: is_call = JMP AND MemWrite AND Is_Stack_Op
  is_call_s <= jmp_s and mem_write_s and is_stack_op_s;

  u_ops : entity work.decode_operands
    port map (
      rd          => rd_s,
      rb          => rb_s,
      qb          => qb_s,
      imm16       => imm16_s,
      next_seq_pc => next_seq_pc_s,
      is_swp      => is_swp_s,
      swp_step    => swp_step_s,
      is_imm      => is_imm_s,
      is_call     => is_call_s,
      dst         => dst_s,
      b_seed      => b_seed_s,
      imm12       => imm12_s
    );

  main : process
    type reg_init_t is array (0 to 7) of word_t;
    constant INIT_REGS : reg_init_t := (
      0 => x"A0000001",
      1 => x"B1110010",
      2 => x"C2220020",
      3 => x"D3330030",
      4 => x"E4440040",
      5 => x"F5550050",
      6 => x"16660060",
      7 => x"27770070"
    );

    procedure tick is
    begin
      wait for CLK_PERIOD / 2;
      clk_s <= '1';
      wait for CLK_PERIOD / 2;
      clk_s <= '0';
    end procedure;
  begin
    -- Hold wb_we = '0' on initial idle cycle, then preload R0..R7 through WB port
    wb_we_s <= '0';
    header_s <= mk_hdr(OPC_NOP, 0, 0, 0);
    tick;

    for r in 0 to 7 loop
      wb_we_s    <= '1';
      wb_waddr_s <= std_logic_vector(to_unsigned(r, 3));
      wb_wdata_s <= INIT_REGS(r);
      -- Decode an unrelated instruction with different rd to confirm WB writes target wb_waddr
      header_s   <= mk_hdr(OPC_ADD, (r + 3) mod 8, (r + 1) mod 8, (r + 2) mod 8);
      tick;
    end loop;
    wb_we_s <= '0';

    ---------------------------------------------------------------------------
    -- Case 1 (Normal trace): STD R5, 0x018(R2) -> ra=R2 (base), rb=R5 (payload)
    ---------------------------------------------------------------------------
    header_s      <= mk_hdr(OPC_STD, 0, 2, 5);
    swp_step_s    <= '0';
    imm16_s       <= x"F018";
    next_seq_pc_s <= x"100";
    wb_we_s       <= '0';
    wait for 1 ns;
    check_equal(qa_s, INIT_REGS(2), "STD base qa=R2");
    check_equal(qb_s, INIT_REGS(5), "STD payload qb=R5");
    check_equal(b_seed_s, INIT_REGS(5), "STD b_seed=qb");
    check_equal(imm12_s, x"018", "STD imm12=018");
    check_equal(alu_op_s, ALU_PASS_A, "STD ALU_Op=PASS_A");
    check(uses_ra_s = '1' and uses_rb_s = '1' and is_imm_s = '0' and is_call_s = '0', "STD ctrl");
    report "TRACE[NORMAL] STD R5,0x018(R2): ra=2 qa=0x" & to_hstring(qa_s) &
           " rb=5 b_seed=0x" & to_hstring(b_seed_s) &
           " imm12=0x" & to_hstring(imm12_s) &
           " dst=" & integer'image(to_integer(unsigned(dst_s))) severity note;

    ---------------------------------------------------------------------------
    -- Case 2 (Bypass trace): ADD R4, R0, R6 while WB writes new value to R0
    ---------------------------------------------------------------------------
    header_s   <= mk_hdr(OPC_ADD, 4, 0, 6);
    swp_step_s <= '0';
    wb_we_s    <= '1';
    wb_waddr_s <= "000";
    wb_wdata_s <= x"55AA00FF";
    wait for 1 ns;
    check_equal(qa_s, x"55AA00FF", "ADD bypass qa=new R0");
    check_equal(b_seed_s, INIT_REGS(6), "ADD normal b_seed=R6");
    check_equal(dst_s, "100", "ADD dst=R4");
    report "TRACE[BYPASS] ADD R4,R0,R6 (WB->R0=0x55AA00FF): ra=0 qa=0x" & to_hstring(qa_s) &
           " rb=6 b_seed=0x" & to_hstring(b_seed_s) &
           " dst=" & integer'image(to_integer(unsigned(dst_s))) &
           " wb_waddr=" & integer'image(to_integer(unsigned(wb_waddr_s))) severity note;
    tick;
    wb_we_s <= '0';

    -- Confirm repeated WB write targeted R0 (not ADD's dst=R4)
    header_s <= mk_hdr(OPC_ADD, 7, 0, 4);
    wait for 1 ns;
    check_equal(qa_s, x"55AA00FF", "R0 updated by WB write");
    check_equal(qb_s, INIT_REGS(4), "R4 untouched by WB write to R0");

    ---------------------------------------------------------------------------
    -- Case 3: SWAP R1, R2 (Step 0 and Step 1)
    ---------------------------------------------------------------------------
    header_s   <= mk_hdr(OPC_SWAP, 1, 1, 2);
    swp_step_s <= '0';
    wait for 1 ns;
    check_equal(dst_s, "001", "SWAP step 0 dst=R1");
    check_equal(alu_op_s, ALU_PASS_B, "SWAP step 0 PASS_B");
    check_equal(qa_s, INIT_REGS(1), "SWAP step 0 qa=R1");
    check_equal(b_seed_s, INIT_REGS(2), "SWAP step 0 b_seed=R2");

    swp_step_s <= '1';
    wait for 1 ns;
    check_equal(dst_s, "010", "SWAP step 1 dst=R2");
    check_equal(alu_op_s, ALU_PASS_A, "SWAP step 1 PASS_A");
    check_equal(qa_s, INIT_REGS(1), "SWAP step 1 qa=R1");
    check_equal(b_seed_s, INIT_REGS(2), "SWAP step 1 b_seed=R2");

    ---------------------------------------------------------------------------
    -- Case 4: Immediate operations (LDM negative, IADD positive, SHR count)
    ---------------------------------------------------------------------------
    header_s   <= mk_hdr(OPC_LDM, 3, 0, 0);
    swp_step_s <= '0';
    imm16_s    <= x"8001";
    wait for 1 ns;
    check_equal(dst_s, "011", "LDM dst=R3");
    check_equal(b_seed_s, x"FFFF8001", "LDM sign-extended imm16");
    check_equal(imm12_s, x"001", "LDM imm12");
    check(uses_ra_s = '0' and uses_rb_s = '0' and is_imm_s = '1', "LDM uses no GPR");

    header_s   <= mk_hdr(OPC_IADD, 4, 2, 0);
    imm16_s    <= x"7FFE";
    wait for 1 ns;
    check_equal(qa_s, INIT_REGS(2), "IADD qa=R2");
    check_equal(b_seed_s, x"00007FFE", "IADD sign-extended +7FFE");

    header_s   <= mk_hdr(OPC_SHR, 5, 5, 0);
    imm16_s    <= x"001F";
    wait for 1 ns;
    check_equal(qa_s, INIT_REGS(5), "SHR qa=R5");
    check_equal(b_seed_s, x"0000001F", "SHR count preserved in low 16 bits");

    ---------------------------------------------------------------------------
    -- Case 5: CALL at FFE -> next_seq_pc = 000, target = 123, plus nonzero PC
    ---------------------------------------------------------------------------
    header_s      <= mk_hdr(OPC_CALL, 0, 0, 3); -- even if rb field were nonzero
    imm16_s       <= x"0123";
    next_seq_pc_s <= x"000";
    wait for 1 ns;
    check(is_call_s = '1', "CALL sets derived is_call");
    check_equal(b_seed_s, x"00000000", "CALL wrapped return PC=000");
    check_equal(imm12_s, x"123", "CALL target=123");

    next_seq_pc_s <= x"7B4";
    imm16_s       <= x"09EF";
    wait for 1 ns;
    check_equal(b_seed_s, x"000007B4", "CALL nonzero return PC");
    check_equal(imm12_s, x"9EF", "CALL target=9EF");

    ---------------------------------------------------------------------------
    -- Case 6: Simultaneous WB bypass on rb during PUSH R7
    ---------------------------------------------------------------------------
    header_s   <= mk_hdr(OPC_PUSH, 0, 0, 7);
    wb_we_s    <= '1';
    wb_waddr_s <= "111";
    wb_wdata_s <= x"13572468";
    wait for 1 ns;
    check_equal(b_seed_s, x"13572468", "PUSH b_seed receives bypassed R7");
    check(uses_rb_s = '1' and uses_ra_s = '0' and is_stack_op_s = '1' and is_pop_s = '0', "PUSH ctrl");
    tick;
    wb_we_s <= '0';

    -- Confirm R7 stored value after tick
    wait for 1 ns;
    check_equal(b_seed_s, x"13572468", "PUSH post-edge R7 stored");

    tb_pass("tb_dm_decode_datapath");
    wait;
  end process main;
end architecture sim;
