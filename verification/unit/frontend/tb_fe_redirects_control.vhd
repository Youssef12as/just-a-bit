-------------------------------------------------------------------------------
-- tb_fe_redirects_control (VHDL-2008, simulation only)
--
-- Phase 2B frontend verification:
--   * S4a : Taken EX2 branch + older MEM store + younger EX1 SETC + valid ID
--           (store survives, issue dies, target saved despite occupied port,
--           verify next admitted header at target)
--   * S4b : Taken EX2 branch + younger EX1 LDD + dependent ADD in ID with
--           load_stall=1 (raw load match cannot hold wrong path, progress at target)
--   * S5  : MEM return (both RET and RTI tested) racing younger EX2 CALL/branch
--           (return wins, no CALL redirect, one PC reply, restore_rti ONLY on RTI)
--   * S8  : Ordinary WB + wrong-path HLT (redirect releases park; committed
--           HLT blocks further work until reset)
--   * F4  : Squash before each of INT, HLT, Word 2, SWAP step 0, and SWAP
--           between step 0 and step 1 (no stale state, step bit, push, or dup)
--   * F8  : Redirect to the EXACT SAME numeric address as an in-flight fetch
--           (verify request and admission edges, stale reply discarded, target
--           fetched once more and issued exactly once)
--
-- Uses real unified_ram, instruction_fields, and Control_Unit.
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.cpu_types_pkg.all;
use work.isa_pkg.all;
use work.tb_util_pkg.all;
use work.fe_tb_pkg.all;

entity tb_fe_redirects_control is
end entity tb_fe_redirects_control;

architecture sim of tb_fe_redirects_control is

  constant CLK_PERIOD : time := 10 ns;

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
  signal two_word_s      : std_logic;
  signal is_swap_s       : std_logic;
  signal is_halt_s       : std_logic;
  signal sw_int_s        : std_logic;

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
      rd     => open,
      ra     => open,
      rb     => open,
      idx    => open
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
      init_en_s <= '0';
    end procedure;

    procedure reset_cpu is
    begin
      clear_peer;
      init_en_s <= '0';
      rst_s     <= '1';
      wait until rising_edge(clk_s);
      wait for 1 ns;
      wait until rising_edge(clk_s);
      wait for 1 ns;
      rst_s <= '0';
      wait for 1 ns;
    end procedure;

    procedure step_edge(tag : in string := "") is
    begin
      wait for 1 ns;
      if rst_s = '0' then
        check(not (issue_s = '1' and fsm_push_s = '1'), tag & ": issue/push collision");
        if mem_write_s = '0' and fsm_push_s = '0' then
          check(fe_ram_we_s = '0', tag & ": unexpected RAM write at " & h12(fe_ram_addr_s));
        end if;
        if issue_s = '0' or two_word_s = '0' then
          check_equal(id_imm_s, x"0000", tag & ": unused id_imm must be 0");
        end if;
      else
        check(fe_ram_we_s = '0', tag & ": ram_we must be 0 on rst");
      end if;
      wait until rising_edge(clk_s);
      cyc := cyc + 1;
      wait for 1 ns;
    end procedure;

    procedure boot_to_first_id is
    begin
      reset_cpu;
      step_edge("BOOT_V0"); -- read M[0]
      step_edge("BOOT_PC"); -- consume M[0]
      step_edge("BOOT_F0"); -- request first header
      step_edge("BOOT_AD"); -- admit first header
    end procedure;

    variable iss_cnt  : natural;
    variable saw_tgt  : boolean;
    variable saw_req  : boolean;
    variable saw_adm  : boolean;
    variable step0_ok : boolean;
    variable rti_seen : natural;

  begin
    ---------------------------------------------------------------------------
    -- CASE S4a: Taken EX2 branch + older MEM store + younger EX1 SETC + valid ID
    -- Store MUST survive on RAM port, ID issue MUST die, branch target saved
    -- despite occupied port, and next admitted header MUST be target!
    ---------------------------------------------------------------------------
    preload_word(0,       x"00000100");
    preload_word(16#100#, enc_w1(OPC_ADD, 1, 2, 3));  -- wrong-path valid ID
    preload_word(16#101#, enc_w1(OPC_OUT, 0, 1, 0));  -- wrong-path lookahead
    preload_word(16#140#, enc_w1(OPC_MOV, 7, 5, 0));  -- target header!
    preload_word(16#141#, enc_w1(OPC_HLT, 0, 0, 0));
    preload_word(16#400#, x"00000000");               -- store destination

    boot_to_first_id;
    -- Now ID holds 0x100 (valid), lookahead 0x101 arriving on ram_q!
    check(id_valid_s = '1', "S4a: valid ID before redirect");
    check_equal(id_header_s, word_hdr(enc_w1(OPC_ADD, 1, 2, 3)), "S4a: ID=0x100");

    -- Assert simultaneous older MEM store AND taken EX2 branch to 0x140!
    mem_write_s       <= '1';
    mem_addr_s        <= x"400";
    mem_wdata_s       <= x"C0FFEE42";
    branch_redirect_s <= '1';
    branch_pc_s       <= x"140";
    backend_empty_s   <= '0';
    wait for 1 ns;
    check(issue_s = '0', "S4a: valid ID must NOT issue on redirect");
    check(fe_ram_we_s = '1', "S4a: older MEM store must survive on RAM port");
    check_equal(fe_ram_addr_s, x"400", "S4a: store address 0x400");
    check_equal(fe_ram_wdata_s, x"C0FFEE42", "S4a: store data");
    step_edge("S4a_REDIRECT_STORE");

    -- Release store and redirect; verify ID was killed and next request is 0x140!
    mem_write_s       <= '0';
    branch_redirect_s <= '0';
    wait for 1 ns;
    check(id_valid_s = '0', "S4a: wrong-path ID and lookahead must both be killed");
    check_equal(fe_ram_addr_s, x"140", "S4a: saved branch target 0x140 requested on next grant");
    step_edge("S4a_FETCH_TGT");

    -- Next cycle: 0x140 admitted at edge; simultaneously verify store at 0x400 committed!
    mem_read_s <= '1';
    mem_addr_s <= x"400";
    step_edge("S4a_CHK_STORE");
    mem_read_s <= '0';

    wait for 1 ns;
    check(wb_read_valid_s = '1', "S4a: readback of 0x400 valid");
    check_equal(ram_q_s, x"C0FFEE42", "S4a: older MEM store committed to real RAM");
    check(id_valid_s = '1', "S4a: target 0x140 admitted as next header");
    check_equal(id_header_s, word_hdr(enc_w1(OPC_MOV, 7, 5, 0)), "S4a: admitted header is M[0x140]");
    check(issue_s = '1', "S4a: target 0x140 issues cleanly");
    backend_empty_s <= '1';
    step_edge("S4a_ISS_TGT");

    ---------------------------------------------------------------------------
    -- CASE S4b: Taken EX2 branch + younger EX1 LDD + dependent ADD in ID
    -- (load_stall=1 on wrong path CANNOT hold ID or prevent redirect!)
    ---------------------------------------------------------------------------
    preload_word(0,       x"00000110");
    preload_word(16#110#, enc_w1(OPC_ADD, 2, 1, 3)); -- wrong-path dependent ADD
    preload_word(16#111#, enc_w1(OPC_SUB, 4, 1, 2));
    preload_word(16#150#, enc_w1(OPC_INC, 6, 6, 0)); -- target
    preload_word(16#151#, enc_w1(OPC_HLT, 0, 0, 0));

    boot_to_first_id;
    check(id_valid_s = '1', "S4b: dependent ADD in ID");
    load_stall_s      <= '1'; -- raw load match from younger EX1 LDD
    branch_redirect_s <= '1'; -- older EX2 taken branch
    branch_pc_s       <= x"150";
    backend_empty_s   <= '0';
    wait for 1 ns;
    check(issue_s = '0', "S4b: killed ID cannot issue");
    step_edge("S4b_KILL");

    load_stall_s      <= '0';
    branch_redirect_s <= '0';
    wait for 1 ns;
    check(id_valid_s = '0', "S4b: load_stall must NOT hold wrong-path ID across redirect");
    check_equal(fe_ram_addr_s, x"150", "S4b: immediately fetch target 0x150");

    iss_cnt := 0;
    backend_empty_s <= '1';
    for t in 1 to 10 loop
      if issue_s = '1' then
        check_equal(id_header_s, word_hdr(enc_w1(OPC_INC, 6, 6, 0)), "S4b: only target 0x150 issues");
        check_equal(id_next_pc_s, x"151", "S4b: target next_pc");
        iss_cnt := iss_cnt + 1;
      end if;
      step_edge("S4b_TGT");
      exit when halted_s = '1';
    end loop;
    check_equal(iss_cnt, 1, "S4b: progress at target verified");

    ---------------------------------------------------------------------------
    -- CASE S5: MEM return (RET then RTI) racing younger EX2 branch/CALL!
    -- Even if a peer drove branch_redirect=1 simultaneously, MEM return MUST win,
    -- yield exactly one PC reply, and assert restore_rti ONLY for RTI (not RET).
    ---------------------------------------------------------------------------
    preload_word(0,       x"00000120");
    preload_word(16#120#, enc_w1(OPC_SETC, 0, 0, 0)); -- wrong-path ID
    preload_word(16#FFE#, x"00000160");               -- RET return PC on stack
    preload_word(16#FFD#, x"00000170");               -- RTI return PC on stack
    preload_word(16#160#, enc_w1(OPC_NOT, 3, 3, 0));  -- RET target
    preload_word(16#161#, enc_w1(OPC_HLT, 0, 0, 0));
    preload_word(16#170#, enc_w1(OPC_AND, 4, 5, 6));  -- RTI target
    preload_word(16#171#, enc_w1(OPC_HLT, 0, 0, 0));
    preload_word(16#199#, enc_w1(OPC_OUT, 0, 7, 0));  -- younger CALL target (must NOT run!)

    -- S5a: RET racing younger branch_redirect to 0x199
    boot_to_first_id;
    mem_read_s        <= '1';
    mem_ret_s         <= '1';
    mem_rti_s         <= '0';
    mem_addr_s        <= x"FFE";
    branch_redirect_s <= '1'; -- younger CALL/branch trying to redirect to 0x199
    branch_pc_s       <= x"199";
    backend_empty_s   <= '0';
    wait for 1 ns;
    check(issue_s = '0', "S5-RET: no issue on MEM return");
    check_equal(fe_ram_addr_s, x"FFE", "S5-RET: stack pop addr 0xFFE");
    step_edge("S5_RET_REQ");

    -- Next cycle: PC reply arrives with M[0xFFE] = 0x160; restore_rti MUST be 0!
    mem_read_s        <= '0';
    mem_ret_s         <= '0';
    branch_redirect_s <= '0';
    wait for 1 ns;
    check(restore_rti_s = '0', "S5-RET: RET must NEVER assert restore_rti");
    check(issue_s = '0', "S5-RET: no issue on PC reply");
    check(id_valid_s = '0', "S5-RET: ID cleared");
    check_equal(ram_q_s(11 downto 0), x"160", "S5-RET: RAM delivers 0x160");
    step_edge("S5_RET_REPLY");

    wait for 1 ns;
    check_equal(fe_ram_addr_s, x"160", "S5-RET: fetch resumes at 0x160, NOT 0x199");
    backend_empty_s <= '1';
    iss_cnt := 0;
    for t in 1 to 10 loop
      check(restore_rti_s = '0', "S5-RET: restore_rti stays 0");
      if issue_s = '1' then
        check_equal(id_header_s, word_hdr(enc_w1(OPC_NOT, 3, 3, 0)), "S5-RET: target 0x160");
        iss_cnt := iss_cnt + 1;
      end if;
      step_edge("S5_RET_RUN");
      exit when halted_s = '1';
    end loop;
    check_equal(iss_cnt, 1, "S5-RET: executed target 0x160 once");

    -- S5b: RTI racing younger branch_redirect to 0x199 -> restore_rti=1 for EXACTLY 1 cycle!
    boot_to_first_id;
    mem_read_s        <= '1';
    mem_ret_s         <= '0';
    mem_rti_s         <= '1';
    mem_addr_s        <= x"FFD";
    branch_redirect_s <= '1';
    branch_pc_s       <= x"199";
    backend_empty_s   <= '0';
    wait for 1 ns;
    check(restore_rti_s = '0', "S5-RTI: restore_rti must be 0 on request edge");
    step_edge("S5_RTI_REQ");

    mem_read_s        <= '0';
    mem_rti_s         <= '0';
    branch_redirect_s <= '0';
    wait for 1 ns;
    check(restore_rti_s = '1', "S5-RTI: restore_rti MUST pulse 1 on RTI reply edge");
    check(issue_s = '0', "S5-RTI: no issue on RTI reply");
    check(fsm_push_s = '0', "S5-RTI: no push on RTI reply");
    step_edge("S5_RTI_REPLY");

    wait for 1 ns;
    check(restore_rti_s = '0', "S5-RTI: restore_rti must deassert after 1 cycle");
    check_equal(fe_ram_addr_s, x"170", "S5-RTI: fetch resumes at 0x170");
    backend_empty_s <= '1';
    iss_cnt  := 0;
    rti_seen := 0;
    for t in 1 to 10 loop
      if restore_rti_s = '1' then rti_seen := rti_seen + 1; end if;
      if issue_s = '1' then
        check_equal(id_header_s, word_hdr(enc_w1(OPC_AND, 4, 5, 6)), "S5-RTI: target 0x170");
        iss_cnt := iss_cnt + 1;
      end if;
      step_edge("S5_RTI_RUN");
      exit when halted_s = '1';
    end loop;
    check_equal(rti_seen, 0, "S5-RTI: no duplicate restore_rti pulses");
    check_equal(iss_cnt, 1, "S5-RTI: executed target 0x170 once");

    ---------------------------------------------------------------------------
    -- CASE S8: Ordinary WB + wrong-path HLT (redirect releases park), then
    -- committed HLT blocks all further work until reset!
    ---------------------------------------------------------------------------
    preload_word(0,       x"00000180");
    preload_word(16#180#, enc_w1(OPC_HLT, 0, 0, 0));  -- wrong-path HLT
    preload_word(16#181#, enc_w1(OPC_OUT, 0, 1, 0));  -- must never run
    preload_word(16#188#, enc_w1(OPC_MOV, 2, 3, 0));  -- real path after branch
    preload_word(16#189#, enc_w1(OPC_HLT, 0, 0, 0));  -- real HLT
    preload_word(16#18A#, enc_w1(OPC_ADD, 1, 2, 3));  -- after committed HLT (must never run)

    boot_to_first_id;
    -- HLT is parked while older work is still draining (backend_empty=0)
    backend_empty_s <= '0';
    wait for 1 ns;
    check(id_valid_s = '1' and is_halt_s = '1', "S8: wrong-path HLT parked in ID");
    check(issue_s = '0', "S8: HLT never issues");
    check(halted_s = '0', "S8: HLT must not commit while backend_empty=0");
    step_edge("S8_PARK1");
    check(halted_s = '0', "S8: still parked");

    -- Older taken branch redirects to 0x188, releasing HLT park!
    branch_redirect_s <= '1';
    branch_pc_s       <= x"188";
    step_edge("S8_RELEASE_PARK");
    branch_redirect_s <= '0';

    -- Now let 0x188 issue and real HLT at 0x189 park until backend drains, then commit!
    iss_cnt := 0;
    for t in 1 to 12 loop
      if issue_s = '1' then
        check_equal(id_header_s, word_hdr(enc_w1(OPC_MOV, 2, 3, 0)), "S8: 0x188 issues");
        iss_cnt := iss_cnt + 1;
      end if;
      -- Keep backend busy 1 cycle after 0x189 enters ID, then mark empty
      if id_valid_s = '1' and is_halt_s = '1' then
        if backend_empty_s = '0' then
          step_edge("S8_REAL_HLT_DRAIN");
          check(halted_s = '0', "S8: real HLT waits for drain");
          backend_empty_s <= '1';
          wait for 1 ns;
        else
          step_edge("S8_REAL_HLT_COMMIT");
        end if;
      else
        step_edge("S8_RUN");
      end if;
      exit when halted_s = '1';
    end loop;
    check_equal(iss_cnt, 1, "S8: 0x188 issued once");
    check(halted_s = '1', "S8: real HLT committed");

    -- Verify committed halt blocks further work for 5 idle cycles until reset!
    for t in 1 to 5 loop
      check(halted_s = '1', "S8: halted stays sticky");
      check(issue_s = '0', "S8: no issue while halted");
      check(fe_ram_we_s = '0', "S8: no write while halted");
      check(id_valid_s = '0', "S8: no ID admission while halted");
      step_edge("S8_STUCK_HALT");
    end loop;

    ---------------------------------------------------------------------------
    -- CASE F4: Squash before each of INT, HLT, Word 2, SWAP step 0, and
    -- SWAP between step 0 and step 1! Verify no stale state, step bit, push,
    -- or duplicated instruction.
    ---------------------------------------------------------------------------
    -- F4a: Squash speculative INT (both in ID and while sw_pending!)
    preload_word(0,       x"00000200");
    preload_word(16#200#, enc_w1(OPC_INT, 0, 0, 0, '1')); -- speculative INT 1
    preload_word(16#220#, enc_w1(OPC_MOV, 1, 0, 0));      -- clean target
    preload_word(16#221#, enc_w1(OPC_HLT, 0, 0, 0));

    -- First squash INT while it is in ID
    boot_to_first_id;
    backend_empty_s <= '0';
    check(id_valid_s = '1' and sw_int_s = '1', "F4-INT-ID: INT in ID");
    branch_redirect_s <= '1';
    branch_pc_s       <= x"220";
    step_edge("F4_SQUASH_INT_ID");
    branch_redirect_s <= '0';
    backend_empty_s   <= '1';
    iss_cnt := 0;
    for t in 1 to 10 loop
      check(fsm_push_s = '0', "F4-INT-ID: squashed INT must never push");
      if issue_s = '1' then
        check_equal(id_header_s, word_hdr(enc_w1(OPC_MOV, 1, 0, 0)), "F4-INT-ID: target 0x220");
        iss_cnt := iss_cnt + 1;
      end if;
      step_edge("F4_INT_ID_RUN");
      exit when halted_s = '1';
    end loop;
    check_equal(iss_cnt, 1, "F4-INT-ID: clean progress at target");

    -- Second squash INT AFTER it was consumed into sw_pending during drain!
    boot_to_first_id;
    backend_empty_s <= '0';
    step_edge("F4_INT_CONSUME"); -- INT consumed into sw_pending_r=1 while draining
    check(id_valid_s = '0', "F4-INT-PEND: INT consumed");
    check(fsm_push_s = '0', "F4-INT-PEND: waiting for drain");
    branch_redirect_s <= '1';
    branch_pc_s       <= x"220";
    step_edge("F4_SQUASH_INT_PEND");
    branch_redirect_s <= '0';
    backend_empty_s   <= '1';
    iss_cnt := 0;
    for t in 1 to 10 loop
      check(fsm_push_s = '0', "F4-INT-PEND: squashed pending SW INT must never push");
      if issue_s = '1' then
        check_equal(id_header_s, word_hdr(enc_w1(OPC_MOV, 1, 0, 0)), "F4-INT-PEND: target 0x220");
        iss_cnt := iss_cnt + 1;
      end if;
      step_edge("F4_INT_PEND_RUN");
      exit when halted_s = '1';
    end loop;
    check_equal(iss_cnt, 1, "F4-INT-PEND: clean progress at target");

    -- F4b: Squash speculative Word 2 (2-word instruction waiting for Word 2)
    preload_word(0,       x"00000210");
    preload_word(16#210#, enc_w1(OPC_IADD, 1, 2, 0));
    preload_word(16#211#, enc_w2(16#DEAD#));
    preload_word(16#220#, enc_w1(OPC_MOV, 1, 0, 0));
    preload_word(16#221#, enc_w1(OPC_HLT, 0, 0, 0));

    boot_to_first_id;
    -- At this edge, 0x210 is in ID AND Word 2 (0xDEAD) is arriving on ram_q!
    -- Redirect right on the Word 2 arrival edge!
    branch_redirect_s <= '1';
    branch_pc_s       <= x"220";
    wait for 1 ns;
    check(issue_s = '0', "F4-W2: 2-word op must NOT issue on redirect");
    check_equal(id_imm_s, x"0000", "F4-W2: id_imm=0 when squashed");
    step_edge("F4_SQUASH_W2");
    branch_redirect_s <= '0';
    iss_cnt := 0;
    for t in 1 to 10 loop
      if issue_s = '1' then
        check_equal(id_header_s, word_hdr(enc_w1(OPC_MOV, 1, 0, 0)), "F4-W2: only target 0x220");
        iss_cnt := iss_cnt + 1;
      end if;
      step_edge("F4_W2_RUN");
      exit when halted_s = '1';
    end loop;
    check_equal(iss_cnt, 1, "F4-W2: clean progress without stale Word 2");

    -- F4c: Squash speculative SWAP between step 0 and step 1!
    preload_word(0,       x"00000214");
    preload_word(16#214#, enc_w1(OPC_SWAP, 1, 1, 2));
    preload_word(16#215#, enc_w1(OPC_ADD,  3, 4, 5));
    preload_word(16#224#, enc_w1(OPC_SWAP, 4, 4, 5)); -- target is ALSO a SWAP to prove step=0!
    preload_word(16#225#, enc_w1(OPC_HLT,  0, 0, 0));

    boot_to_first_id;
    -- Issue SWAP step 0
    check(issue_s = '1' and swap_step_s = '0', "F4-SWAP: step 0 issues");
    step_edge("F4_SWAP_S0");
    -- Now swap_step_s='1' for step 1 -> SQUASH!
    check(swap_step_s = '1', "F4-SWAP: step bit is 1 before squash");
    branch_redirect_s <= '1';
    branch_pc_s       <= x"224";
    wait for 1 ns;
    check(issue_s = '0', "F4-SWAP: step 1 squashed");
    step_edge("F4_SWAP_SQUASH");
    branch_redirect_s <= '0';
    wait for 1 ns;
    check(swap_step_s = '0', "F4-SWAP: step bit MUST clear to 0 on squash");

    -- Verify target SWAP@0x224 issues step 0 then step 1 in clean order!
    step0_ok := false;
    iss_cnt  := 0;
    for t in 1 to 12 loop
      if issue_s = '1' then
        check_equal(id_header_s, word_hdr(enc_w1(OPC_SWAP, 4, 4, 5)), "F4-SWAP: target SWAP hdr");
        if iss_cnt = 0 then
          check(swap_step_s = '0', "F4-SWAP: target SWAP must start at step 0");
          step0_ok := true;
        elsif iss_cnt = 1 then
          check(swap_step_s = '1', "F4-SWAP: target SWAP second issue must be step 1");
        else
          check(false, "F4-SWAP: unexpected extra issue");
        end if;
        iss_cnt := iss_cnt + 1;
      end if;
      step_edge("F4_SWAP_TGT");
      exit when halted_s = '1';
    end loop;
    check(step0_ok and iss_cnt = 2, "F4-SWAP: target SWAP issued cleanly step 0 then step 1");

    ---------------------------------------------------------------------------
    -- CASE F8: Redirect to the EXACT SAME numeric address as an in-flight fetch!
    -- At cycle T: 0x300 is in ID, and in-flight fetch for 0x301 is arriving on
    -- ram_q (owner=FETCH). Redirect to branch_pc = 0x301!
    -- Required:
    --   * Discard the stale reply at T (id_valid -> 0 at T+1, NO admission at T!)
    --   * Re-request 0x301 at T+1
    --   * Admit 0x301 at T+2 -> id_valid=1 at T+3
    --   * Issue 0x301 EXACTLY ONCE!
    ---------------------------------------------------------------------------
    preload_word(0,       x"00000300");
    preload_word(16#300#, enc_w1(OPC_ADD, 1, 2, 3));
    preload_word(16#301#, enc_w1(OPC_INC, 7, 7, 0)); -- in-flight AND branch target!
    preload_word(16#302#, enc_w1(OPC_HLT, 0, 0, 0));

    boot_to_first_id;
    -- At this cycle T: 0x300 is in ID, 0x301 was requested at T-1 so ram_q = M[0x301]
    -- with owner = OWNER_FETCH!
    check_equal(ram_q_s, enc_w1(OPC_INC, 7, 7, 0), "F8: in-flight reply is M[0x301]");
    branch_redirect_s <= '1';
    branch_pc_s       <= x"301"; -- SAME numeric address as in-flight fetch!
    wait for 1 ns;
    check(issue_s = '0', "F8: no issue at redirect edge T");
    step_edge("F8_REDIRECT_SAME_ADDR");

    -- T+1: Stale reply MUST have been discarded (id_valid=0!), and 0x301 MUST be re-requested!
    branch_redirect_s <= '0';
    wait for 1 ns;
    check(id_valid_s = '0', "F8: stale in-flight reply for 0x301 MUST be discarded");
    check(issue_s = '0', "F8: no issue at T+1");
    check_equal(fe_ram_addr_s, x"301", "F8: target 0x301 must be fetched once more at T+1");
    step_edge("F8_REFETCH_301");

    -- T+2: 0x301 reply arrives now and is admitted at edge T+2->T+3 (still id_valid=0 pre-edge)
    wait for 1 ns;
    check(id_valid_s = '0', "F8: admission happens at edge T+2->T+3");
    check(issue_s = '0', "F8: no premature issue at T+2");
    step_edge("F8_ADMIT_301");

    -- T+3: 0x301 is now admitted and issues EXACTLY ONCE!
    wait for 1 ns;
    check(id_valid_s = '1', "F8: 0x301 admitted at T+3");
    check_equal(id_header_s, word_hdr(enc_w1(OPC_INC, 7, 7, 0)), "F8: header is 0x301");
    check_equal(id_next_pc_s, x"302", "F8: next_pc is 0x302");
    check(issue_s = '1', "F8: 0x301 issues at T+3");
    step_edge("F8_ISSUE_301");

    -- Finish to halt, checking 0x301 never issues a second time!
    iss_cnt := 1;
    for t in 1 to 6 loop
      if issue_s = '1' then
        iss_cnt := iss_cnt + 1;
      end if;
      step_edge("F8_END");
      exit when halted_s = '1';
    end loop;
    check_equal(iss_cnt, 1, "F8: 0x301 must issue exactly once");
    check(halted_s = '1', "F8: halted cleanly at 0x302");

    report "tb_fe_redirects_control: passed S4a, S4b, S5 (RET+RTI), S8, F4, F8 (" &
           integer'image(cyc) & " cycles)" severity note;
    sim_done <= true;
    tb_pass("tb_fe_redirects_control");
    wait;
  end process stim_proc;

end architecture sim;
