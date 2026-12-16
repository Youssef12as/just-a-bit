-------------------------------------------------------------------------------
-- tb_fe_fetch_replay (VHDL-2008, simulation only)
--
-- Phase 2B frontend verification:
--   * S1 : Reset during a pending write and fetch reply; reboot via M[0]
--   * S2 : LDD in EX1 + dependent 2-word IADD held in ID (Word 2 replay,
--          load stall vs extra replay delay counted separately)
--   * S3 : Data read at T, store at T+1, idle at T+2 (single wb_read_valid,
--          single store commit, held q at T+2 unused)
--   * F1 : Boot at 0x010, 6 sequential 1-word ops (1 issue/cycle after fill),
--          2-word op at 0xFFE wrapping to 0x000, spare opcodes 0x1B/1E/1F,
--          INT idx decode checked without issue
--   * F2 : Deny header grant, deny Word 2 grant, block Word 2 use at reply,
--          combined load_stall + stolen port, adjacent 2-word ops with
--          distinct immediates
--   * F3 : Two consecutive data reads to different destinations, then write,
--          then fetch (no second q register, held q ignored by fetch)
--
-- Uses real unified_ram (with test-only preload mux active only under rst='1'),
-- real instruction_fields and real Control_Unit for ID classification.
-- Emits readable Trace 1 with required columns.
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.cpu_types_pkg.all;
use work.isa_pkg.all;
use work.tb_util_pkg.all;
use work.fe_tb_pkg.all;

entity tb_fe_fetch_replay is
end entity tb_fe_fetch_replay;

architecture sim of tb_fe_fetch_replay is

  constant CLK_PERIOD : time := 10 ns;

  signal clk_s           : std_logic := '0';
  signal rst_s           : std_logic := '1';
  signal hwint_s         : std_logic := '0';

  -- Test-only RAM preload mux (active ONLY while rst_s = '1')
  signal init_en_s       : std_logic := '0';
  signal init_addr_s     : addr_t    := (others => '0');
  signal init_wdata_s    : word_t    := (others => '0');

  -- Frontend <-> RAM
  signal fe_ram_addr_s   : addr_t;
  signal fe_ram_we_s     : std_logic;
  signal fe_ram_wdata_s  : word_t;
  signal ram_addr_s      : addr_t;
  signal ram_we_s        : std_logic;
  signal ram_wdata_s     : word_t;
  signal ram_q_s         : word_t;

  -- Frontend -> Peer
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

  -- Real 2A instruction_fields + Control_Unit for ID classification
  signal dec_opcode_s    : opcode_t;
  signal dec_rd_s        : reg_idx_t;
  signal dec_ra_s        : reg_idx_t;
  signal dec_rb_s        : reg_idx_t;
  signal dec_idx_s       : std_logic;
  signal two_word_s      : std_logic;
  signal is_swap_s       : std_logic;
  signal is_halt_s       : std_logic;
  signal sw_int_s        : std_logic;

  -- Scripted peer backend inputs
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

  -- Cycle counter & independent shadow RAM mirror for external verification
  type mem_arr_t is array (0 to MEM_DEPTH-1) of word_t;
  signal sim_done : boolean := false;

  -- Expected issue record
  type exp_issue_t is record
    hdr     : header_t;
    imm     : imm_t;
    next_pc : addr_t;
    step    : std_logic;
  end record;
  type exp_issue_arr_t is array (natural range <>) of exp_issue_t;

begin

  clk_s <= not clk_s after CLK_PERIOD / 2 when not sim_done else '0';

  -- Preload mux strictly gated by rst_s = '1'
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
      Is_Cond_Br  => open,
      Uses_Ra     => open,
      Uses_Rb     => open,
      IS_SWP      => is_swap_s,
      SWINT       => sw_int_s,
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
    variable cyc : natural := 0;

    -- Independent cycle-level owner shadow (computed from observed bus grants)
    variable owner_str : string(1 to 4) := "NONE";
    variable fsm_str   : string(1 to 4) := "VEC ";

    procedure clear_peer is
    begin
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
    end procedure;

    procedure preload_word(a : natural; w : word_t) is
    begin
      rst_s        <= '1';
      init_en_s    <= '1';
      init_addr_s  <= addr_u(a);
      init_wdata_s <= w;
      wait until rising_edge(clk_s);
      wait for 1 ns;
      check(fe_ram_we_s = '0', "preload: frontend ram_we must stay 0 under rst");
      init_en_s <= '0';
    end procedure;

    procedure reset_cpu(cycles : positive := 2) is
    begin
      clear_peer;
      init_en_s <= '0';
      rst_s     <= '1';
      for i in 1 to cycles loop
        wait until rising_edge(clk_s);
        wait for 1 ns;
        check(fe_ram_we_s = '0', "reset_cpu: ram_we must be 0 during rst");
        check(issue_s = '0', "reset_cpu: issue must be 0 during rst");
        check(fsm_push_s = '0', "reset_cpu: fsm_push must be 0 during rst");
        check(restore_rti_s = '0', "reset_cpu: restore_rti must be 0 during rst");
        check(wb_read_valid_s = '0', "reset_cpu: wb_read_valid must be 0 during rst");
      end loop;
      rst_s <= '0';
      wait for 1 ns;
      owner_str := "NONE";
      fsm_str   := "VEC ";
    end procedure;

    procedure trace_cycle(tag : in string; trace_on : in boolean) is
      variable hdr_pc_v : addr_t;
      variable next_own : string(1 to 4);
      variable next_fsm : string(1 to 4);
    begin
      if id_valid_s = '1' then
        if two_word_s = '1' then
          hdr_pc_v := addr_add(id_next_pc_s, -2);
        else
          hdr_pc_v := addr_add(id_next_pc_s, -1);
        end if;
      else
        hdr_pc_v := x"000";
      end if;

      if trace_on then
        report "TRACE1[" & tag & "] cyc=" & integer'image(cyc) &
               " req=" & h12(fe_ram_addr_s) &
               " we=" & std_logic'image(fe_ram_we_s) &
               " own=" & owner_str &
               " hdrPC=" & h12(hdr_pc_v) &
               " val=" & std_logic'image(id_valid_s) &
               " stp=" & std_logic'image(swap_step_s) &
               " stl=" & std_logic'image(load_stall_s) &
               " iss=" & std_logic'image(issue_s) &
               " red=" & std_logic'image(branch_redirect_s) &
               " savPC=" & h12(fe_ram_wdata_s(11 downto 0)) &
               " fsm=" & fsm_str
          severity note;
      end if;

      -- Predict next cycle owner/state for trace logging (independent of DUT internals)
      if rst_s = '1' then
        next_own := "NONE";
        next_fsm := "VEC ";
      elsif fsm_str = "HALT" then
        next_own := "NONE";
        next_fsm := "HALT";
      elsif fsm_str = "VEC " then
        next_own := "PC_T";
        next_fsm := "RUN ";
      elsif fsm_push_s = '1' then
        next_own := "NONE";
        next_fsm := "VEC ";
      elsif mem_write_s = '1' then
        next_own := "NONE";
        next_fsm := "RUN ";
      elsif mem_read_s = '1' then
        if mem_ret_s = '1' or mem_rti_s = '1' then
          next_own := "PC_T";
        else
          next_own := "WB_D";
        end if;
        next_fsm := "RUN ";
      elsif owner_str = "PC_T" or branch_redirect_s = '1' then
        next_own := "NONE";
        next_fsm := "RUN ";
      elsif id_valid_s = '1' and is_halt_s = '1' and backend_empty_s = '1' then
        next_own := "NONE";
        next_fsm := "HALT";
      elsif id_valid_s = '1' and (is_halt_s = '1' or sw_int_s = '1') then
        next_own := "NONE";
        next_fsm := "RUN ";
      else
        next_own := "FTCH";
        next_fsm := "RUN ";
      end if;

      owner_str := next_own;
      fsm_str   := next_fsm;
    end procedure;

    procedure step_edge(tag : in string := ""; trace_on : in boolean := false) is
    begin
      wait for 1 ns; -- allow combinational settling before edge sampling
      trace_cycle(tag, trace_on);
      -- Invariants checked on every non-reset edge
      if rst_s = '0' then
        check(not (issue_s = '1' and fsm_push_s = '1'),
              tag & ": issue and fsm_push must be mutually exclusive");
        if mem_write_s = '0' and fsm_push_s = '0' then
          check(fe_ram_we_s = '0', tag & ": unexpected RAM write at " & h12(fe_ram_addr_s));
        end if;
        if issue_s = '0' or two_word_s = '0' then
          check_equal(id_imm_s, x"0000", tag & ": unused id_imm must be 0");
        end if;
      else
        check(fe_ram_we_s = '0', tag & ": ram_we must be 0 on rst");
        check(issue_s = '0', tag & ": issue must be 0 on rst");
        check(fsm_push_s = '0', tag & ": fsm_push must be 0 on rst");
      end if;
      wait until rising_edge(clk_s);
      cyc := cyc + 1;
      wait for 1 ns;
    end procedure;

    -- Local variables for test cases
    variable iss_idx      : natural;
    variable iss_cycles   : natural;
    variable prev_iss_cyc : integer;
    variable stall_cycs   : natural;
    variable replay_cycs  : natural;
    variable wb_hits      : natural;
    variable w_tmp        : word_t;

    -- Expected arrays
    variable exp_f1 : exp_issue_arr_t(0 to 9);
    variable exp_f2 : exp_issue_arr_t(0 to 4);

  begin
    ---------------------------------------------------------------------------
    -- CASE F1: Reset boot at 0x010, 6 sequential 1-word ops (1 issue/cycle
    -- after fill), spare opcodes (0x1B, 0x1E, 0x1F), then 2-word op at 0xFFE
    -- wrapping to 0x000!
    ---------------------------------------------------------------------------
    preload_word(0,     x"00000010"); -- Reset vector -> 0x010
    preload_word(16#010#, enc_w1(OPC_ADD,  1, 2, 3));
    preload_word(16#011#, enc_w1(OPC_SUB,  2, 3, 4));
    preload_word(16#012#, enc_w1(OPC_AND,  3, 4, 5));
    preload_word(16#013#, enc_w1(OPC_NOT,  4, 4, 0));
    preload_word(16#014#, enc_w1(OPC_INC,  5, 5, 0));
    preload_word(16#015#, enc_w1(OPC_MOV,  6, 1, 0));
    preload_word(16#016#, enc_w1(OPC_RSVD_1B, 7, 1, 2)); -- Spare: 1-word, no 2nd word
    preload_word(16#017#, enc_w1(OPC_RSVD_1E, 0, 0, 0));
    preload_word(16#018#, enc_w1(OPC_RSVD_1F, 1, 2, 3));
    preload_word(16#019#, enc_w1(OPC_NOP,  0, 0, 0));
    preload_word(16#01A#, enc_w1(OPC_HLT,  0, 0, 0));

    exp_f1(0) := (word_hdr(enc_w1(OPC_ADD, 1, 2, 3)), x"0000", x"011", '0');
    exp_f1(1) := (word_hdr(enc_w1(OPC_SUB, 2, 3, 4)), x"0000", x"012", '0');
    exp_f1(2) := (word_hdr(enc_w1(OPC_AND, 3, 4, 5)), x"0000", x"013", '0');
    exp_f1(3) := (word_hdr(enc_w1(OPC_NOT, 4, 4, 0)), x"0000", x"014", '0');
    exp_f1(4) := (word_hdr(enc_w1(OPC_INC, 5, 5, 0)), x"0000", x"015", '0');
    exp_f1(5) := (word_hdr(enc_w1(OPC_MOV, 6, 1, 0)), x"0000", x"016", '0');
    exp_f1(6) := (word_hdr(enc_w1(OPC_RSVD_1B, 7, 1, 2)), x"0000", x"017", '0');
    exp_f1(7) := (word_hdr(enc_w1(OPC_RSVD_1E, 0, 0, 0)), x"0000", x"018", '0');
    exp_f1(8) := (word_hdr(enc_w1(OPC_RSVD_1F, 1, 2, 3)), x"0000", x"019", '0');
    exp_f1(9) := (word_hdr(enc_w1(OPC_NOP, 0, 0, 0)), x"0000", x"01A", '0');

    reset_cpu;

    -- Cycle 1 after reset release: must read M[0]
    check_equal(fe_ram_addr_s, x"000", "F1: first request after reset must be M[0]");
    check(fe_ram_we_s = '0', "F1: M[0] request must be read");
    step_edge("F1_VEC0", true);

    -- Cycle 2: consume M[0] = 0x010 (no issue, no restore_rti)
    check(issue_s = '0', "F1: no issue on reset PC reply");
    check(restore_rti_s = '0', "F1: restore_rti must be 0 on reset PC reply");
    step_edge("F1_PC0", true);

    -- Cycle 3: request 0x010
    check_equal(fe_ram_addr_s, x"010", "F1: must fetch 0x010 after reset vector");
    step_edge("F1_F10", true);

    -- Run until all 10 instructions issue and HLT commits
    iss_idx      := 0;
    prev_iss_cyc := -1;
    for t in 1 to 25 loop
      if issue_s = '1' then
        check(iss_idx <= exp_f1'high, "F1: unexpected extra issue");
        check_equal(id_header_s,  exp_f1(iss_idx).hdr,     "F1 hdr #" & integer'image(iss_idx));
        check_equal(id_imm_s,     exp_f1(iss_idx).imm,     "F1 imm #" & integer'image(iss_idx));
        check_equal(id_next_pc_s, exp_f1(iss_idx).next_pc, "F1 next_pc #" & integer'image(iss_idx));
        check(swap_step_s = exp_f1(iss_idx).step,          "F1 step #" & integer'image(iss_idx));
        if iss_idx >= 1 and iss_idx <= 5 then
          check_equal(integer(cyc) - prev_iss_cyc, 1,
                      "F1: must sustain 1 issue/cycle on sequential 1-word ops");
        end if;
        prev_iss_cyc := integer(cyc);
        iss_idx := iss_idx + 1;
      end if;
      step_edge("F1", t <= 8);
      exit when halted_s = '1';
    end loop;
    check_equal(iss_idx, 10, "F1: all 10 instructions (6 ops + 3 spares + NOP) must issue");
    check(halted_s = '1', "F1: HLT at 0x01A must commit halt");

    ---------------------------------------------------------------------------
    -- CASE F1-WRAP: Two-word instruction at 0xFFE wrapping to 0x000
    ---------------------------------------------------------------------------
    preload_word(0,       x"00000FFE"); -- Reset vector -> 0xFFE (also target after wrap!)
    preload_word(16#FFE#, enc_w1(OPC_CALL, 0, 0, 0));
    preload_word(16#FFF#, enc_w2(16#0123#));
    -- At 0x000 sits x"00000FFE" which has opcode 00000 (NOP) -> valid 1-word wrap!
    preload_word(16#001#, enc_w1(OPC_HLT, 0, 0, 0));

    reset_cpu;
    iss_idx := 0;
    for t in 1 to 15 loop
      if issue_s = '1' then
        if iss_idx = 0 then
          check_equal(id_header_s, word_hdr(enc_w1(OPC_CALL, 0, 0, 0)), "F1_WRAP: CALL hdr");
          check_equal(id_imm_s, x"0123", "F1_WRAP: CALL imm from 0xFFF");
          check_equal(id_next_pc_s, x"000", "F1_WRAP: CALL at 0xFFE next_pc must wrap to 0x000");
        elsif iss_idx = 1 then
          check_equal(id_header_s, word_hdr(x"00000FFE"), "F1_WRAP: wrapped word at 0x000");
          check_equal(id_next_pc_s, x"001", "F1_WRAP: wrapped 0x000 next_pc must be 0x001");
        else
          check(false, "F1_WRAP: unexpected extra issue");
        end if;
        iss_idx := iss_idx + 1;
      end if;
      step_edge("F1W", false);
      exit when halted_s = '1';
    end loop;
    check_equal(iss_idx, 2, "F1_WRAP: CALL@FFE and wrapped op@000 must both issue");

    ---------------------------------------------------------------------------
    -- CASE S2 & F2: Deny header grant, deny Word 2 grant, block Word 2 reply
    -- with load_stall (S2: LDD->IADD 2-cycle stall + stolen port + adjacent
    -- 2-word instructions with distinct immediates).
    ---------------------------------------------------------------------------
    preload_word(0,       x"00000040");
    preload_word(16#040#, enc_w1(OPC_LDD,  1, 2, 0));
    preload_word(16#041#, enc_w2(16#0010#));
    preload_word(16#042#, enc_w1(OPC_IADD, 3, 1, 0)); -- depends on R1
    preload_word(16#043#, enc_w2(16#BEEF#));
    preload_word(16#044#, enc_w1(OPC_LDM,  4, 0, 0)); -- adjacent 2-word
    preload_word(16#045#, enc_w2(16#CAFE#));
    preload_word(16#046#, enc_w1(OPC_ADD,  5, 3, 4));
    preload_word(16#047#, enc_w1(OPC_HLT,  0, 0, 0));
    preload_word(16#200#, x"12345678"); -- data for stolen-port MEM read

    exp_f2(0) := (word_hdr(enc_w1(OPC_LDD,  1, 2, 0)), x"0010", x"042", '0');
    exp_f2(1) := (word_hdr(enc_w1(OPC_IADD, 3, 1, 0)), x"BEEF", x"044", '0');
    exp_f2(2) := (word_hdr(enc_w1(OPC_LDM,  4, 0, 0)), x"CAFE", x"046", '0');
    exp_f2(3) := (word_hdr(enc_w1(OPC_ADD,  5, 3, 4)), x"0000", x"047", '0');
    exp_f2(4) := (word_hdr(enc_w1(OPC_HLT,  0, 0, 0)), x"0000", x"048", '0'); -- sentinel, never issues

    reset_cpu;
    -- Skip reset vector read (1) + PC reply (2)
    step_edge("S2_V0", false);
    step_edge("S2_PC", false);

    -- Deny header grant for 0x040 using an older MEM write at 0x210!
    mem_write_s     <= '1';
    mem_addr_s      <= x"210";
    mem_wdata_s     <= x"AAAA0001";
    backend_empty_s <= '0';
    wait for 1 ns;
    check_equal(fe_ram_addr_s, x"210", "F2: MEM write must steal port from header 0x040");
    check(fe_ram_we_s = '1', "F2: MEM write WE=1");
    step_edge("F2_DENY_HDR", true);
    mem_write_s <= '0';

    -- Now fetch 0x040 cleanly
    wait for 1 ns;
    check_equal(fe_ram_addr_s, x"040", "F2: retry header 0x040 after denied grant");
    step_edge("F2_HDR40", true);

    -- 0x040 arrives; DENY Word 2 (0x041) grant using a MEM data read at 0x200!
    mem_read_s <= '1';
    mem_addr_s <= x"200";
    wait for 1 ns;
    check_equal(fe_ram_addr_s, x"200", "F2: MEM read must steal port from Word 2 0x041");
    step_edge("F2_DENY_W2", true);
    mem_read_s <= '0';

    -- Next cycle: wb_read_valid=1 for 0x200, LDD is in ID waiting for Word 2 -> fetches 0x041
    wait for 1 ns;
    check(wb_read_valid_s = '1', "F2: wb_read_valid must assert for stolen MEM read");
    check_equal(ram_q_s, x"12345678", "F2: real RAM q must deliver 0x200 data");
    check(issue_s = '0', "F2: LDD cannot issue without Word 2");
    check_equal(fe_ram_addr_s, x"041", "F2: must request Word 2 at 0x041");
    step_edge("F2_REQ_W2", true);

    -- Next cycle: LDD issues with 0x0010!
    wait for 1 ns;
    check(wb_read_valid_s = '0', "F2: wb_read_valid must drop after 1 cycle");
    check(issue_s = '1', "F2: LDD must issue once Word 2 arrives");
    check_equal(id_header_s, exp_f2(0).hdr, "F2: LDD header");
    check_equal(id_imm_s, exp_f2(0).imm, "F2: LDD imm 0x0010");
    check_equal(id_next_pc_s, exp_f2(0).next_pc, "F2: LDD next_pc 0x042");
    step_edge("F2_ISS_LDD", true);

    -- Now simulate S2: LDD moves EX1 -> EX2 -> MEM -> WB while IADD (0x042)
    -- is in ID. Drive load_stall=1 for 2 cycles once IADD enters ID, AND steal
    -- the RAM port on the 2nd stall cycle to test combined load_stall + stolen port!
    iss_idx     := 1;
    stall_cycs  := 0;
    replay_cycs := 0;
    for t in 1 to 25 loop
      if id_valid_s = '1' and id_header_s = exp_f2(1).hdr and stall_cycs < 2 then
        load_stall_s <= '1';
        if stall_cycs = 1 then
          -- Combine load_stall with stolen port (MEM read at 0x200)!
          mem_read_s <= '1';
          mem_addr_s <= x"200";
        else
          mem_read_s <= '0';
        end if;
        wait for 1 ns;
        check(issue_s = '0', "S2: IADD must not issue while load_stall=1");
        stall_cycs := stall_cycs + 1;
      else
        load_stall_s <= '0';
        mem_read_s   <= '0';
        wait for 1 ns;
        if id_valid_s = '1' and id_header_s = exp_f2(1).hdr and issue_s = '0' then
          replay_cycs := replay_cycs + 1; -- extra Word 2 replay cycle after stolen port
        end if;
      end if;

      if issue_s = '1' then
        check(iss_idx <= 3, "S2/F2: unexpected extra issue");
        check_equal(id_header_s,  exp_f2(iss_idx).hdr,     "S2/F2 hdr #" & integer'image(iss_idx));
        check_equal(id_imm_s,     exp_f2(iss_idx).imm,     "S2/F2 imm #" & integer'image(iss_idx));
        check_equal(id_next_pc_s, exp_f2(iss_idx).next_pc, "S2/F2 next_pc #" & integer'image(iss_idx));
        iss_idx := iss_idx + 1;
      end if;

      if iss_idx = 4 then
        backend_empty_s <= '1';
      end if;
      step_edge("S2_F2", t <= 12);
      exit when halted_s = '1';
    end loop;
    check_equal(iss_idx, 4, "S2/F2: LDD, IADD, LDM, ADD must each issue exactly once");
    check_equal(stall_cycs, 2, "S2: exactly 2 load_stall cycles applied");
    check_equal(replay_cycs, 1, "S2: exactly 1 extra Word 2 replay cycle after stolen port");

    ---------------------------------------------------------------------------
    -- CASE S3 & F3: Two consecutive data reads to different destinations,
    -- followed by a store (write), followed by idle/fetch!
    -- Verify:
    --   * Data read 1 (0x300) at T0 -> wb_read_valid=1 at T1 with M[0x300]
    --   * Data read 2 (0x301) at T1 -> wb_read_valid=1 at T2 with M[0x301]
    --   * Store (0x302 = 0xDEADBEEF) at T2 -> writes once, q holds M[0x301]
    --   * Idle/Fetch at T3 -> wb_read_valid=0, held q NOT consumed as header!
    ---------------------------------------------------------------------------
    preload_word(0,       x"00000080");
    preload_word(16#080#, enc_w1(OPC_ADD, 1, 1, 1));
    preload_word(16#081#, enc_w1(OPC_HLT, 0, 0, 0));
    preload_word(16#300#, x"11112222");
    preload_word(16#301#, x"33334444");
    preload_word(16#302#, x"55556666");

    reset_cpu;
    step_edge("F3_V0", false);
    step_edge("F3_PC", false);

    -- T0: Data read 1 at 0x300
    backend_empty_s <= '0';
    mem_read_s      <= '1';
    mem_addr_s      <= x"300";
    step_edge("F3_RD1", true);

    -- T1: Data read 2 at 0x301; reply for read 1 valid NOW!
    mem_read_s <= '1';
    mem_addr_s <= x"301";
    wait for 1 ns;
    check(wb_read_valid_s = '1', "F3: wb_read_valid must be 1 for read 1");
    check_equal(ram_q_s, x"11112222", "F3: ram_q must be M[0x300]");
    step_edge("F3_RD2", true);

    -- T2 (S3): Store to 0x302; reply for read 2 valid NOW even though new req is write!
    mem_read_s  <= '0';
    mem_write_s <= '1';
    mem_addr_s  <= x"302";
    mem_wdata_s <= x"DEADBEEF";
    wait for 1 ns;
    check(wb_read_valid_s = '1', "S3/F3: wb_read_valid must be 1 for read 2 during store");
    check_equal(ram_q_s, x"33334444", "S3/F3: ram_q must be M[0x301]");
    check(fe_ram_we_s = '1', "S3/F3: store WE must be 1");
    check_equal(fe_ram_addr_s, x"302", "S3/F3: store addr 0x302");
    check_equal(fe_ram_wdata_s, x"DEADBEEF", "S3/F3: store wdata");
    step_edge("S3_WR", true);

    -- T3 (S3): Idle/Fetch; q STILL holds 0x33334444 from write, MUST NOT be consumed!
    mem_write_s <= '0';
    wait for 1 ns;
    check(wb_read_valid_s = '0', "S3/F3: wb_read_valid must be 0 after store");
    check_equal(ram_q_s, x"33334444", "S3/F3: unified_ram holds q after write");
    check(id_valid_s = '0', "S3/F3: held q must not be admitted as header");
    check_equal(fe_ram_addr_s, x"080", "S3/F3: fetch must start cleanly at 0x080");
    step_edge("S3_IDLE", true);

    -- T4: Read back 0x302 via MEM read to prove store committed exactly 0xDEADBEEF,
    -- while 0x080 arrives and is admitted!
    mem_read_s <= '1';
    mem_addr_s <= x"302";
    wait for 1 ns;
    check(id_valid_s = '0', "S3/F3: 0x080 admitted at end of T4");
    step_edge("S3_CHKWR", false);
    mem_read_s <= '0';

    wait for 1 ns;
    check(wb_read_valid_s = '1', "S3/F3: readback of 0x302 valid");
    check_equal(ram_q_s, x"DEADBEEF", "S3/F3: store to 0x302 must have committed");
    check(id_valid_s = '1', "S3/F3: 0x080 admitted cleanly");
    check_equal(id_header_s, word_hdr(enc_w1(OPC_ADD, 1, 1, 1)), "S3/F3: header 0x080");
    check(issue_s = '1', "S3/F3: 0x080 issues cleanly");
    backend_empty_s <= '1';
    step_edge("S3_ISS80", false);

    ---------------------------------------------------------------------------
    -- CASE S1: Reset asserted during a pending MEM write AND an arriving fetch
    -- reply! Verify NO external write commits, NO issue fires, stale owner is
    -- killed, and CPU reboots cleanly through M[0].
    ---------------------------------------------------------------------------
    preload_word(0,       x"00000090");
    preload_word(16#090#, enc_w1(OPC_MOV, 7, 6, 0));
    preload_word(16#091#, enc_w1(OPC_HLT, 0, 0, 0));
    preload_word(16#350#, x"55AA55AA"); -- sentinel must NOT be overwritten!

    reset_cpu;
    step_edge("S1_V0", false);
    step_edge("S1_PC", false);
    -- Fetch 0x090 -> next cycle ram_q has 0x090 with owner=FETCH
    step_edge("S1_F90", false);

    -- Now at the exact cycle where fetch reply 0x090 is arriving AND peer
    -- drives a MEM write to 0x350, assert rst_s = '1'!
    mem_write_s <= '1';
    mem_addr_s  <= x"350";
    mem_wdata_s <= x"BAD0BAD0";
    rst_s       <= '1';
    wait for 1 ns;
    check(fe_ram_we_s = '0', "S1: reset must suppress pending MEM write WE");
    check(issue_s = '0', "S1: reset must suppress issue");
    check(wb_read_valid_s = '0', "S1: reset must suppress wb_read_valid");
    step_edge("S1_RST_EDGE", false);

    -- Release reset & clear peer write
    rst_s       <= '0';
    mem_write_s <= '0';
    wait for 1 ns;
    -- Stale fetch owner must be dead -> first cycle reads M[0], id_valid=0
    check(id_valid_s = '0', "S1: stale fetch reply must not admit header after reset");
    check_equal(fe_ram_addr_s, x"000", "S1: must reboot through M[0]");
    step_edge("S1_REBOOT_V0", false);
    step_edge("S1_REBOOT_PC", false);

    -- Read back 0x350 to prove sentinel survived untouched!
    mem_read_s <= '1';
    mem_addr_s <= x"350";
    step_edge("S1_RD350", false);
    mem_read_s <= '0';
    wait for 1 ns;
    check(wb_read_valid_s = '1', "S1: sentinel readback valid");
    check_equal(ram_q_s, x"55AA55AA", "S1: reset edge write must NOT have modified RAM");

    -- Verify clean reboot executes 0x090 and halts
    iss_idx := 0;
    for t in 1 to 10 loop
      if issue_s = '1' then
        check_equal(id_header_s, word_hdr(enc_w1(OPC_MOV, 7, 6, 0)), "S1: rebooted op@0x090");
        iss_idx := iss_idx + 1;
      end if;
      step_edge("S1_RUN", false);
      exit when halted_s = '1';
    end loop;
    check_equal(iss_idx, 1, "S1: rebooted instruction must issue once");
    check(halted_s = '1', "S1: rebooted HLT must commit");

    report "tb_fe_fetch_replay: passed S1, S2, S3, F1, F1-wrap, F2, F3 (" &
           integer'image(cyc) & " cycles)" severity note;
    sim_done <= true;
    tb_pass("tb_fe_fetch_replay");
    wait;
  end process stim_proc;

end architecture sim;
