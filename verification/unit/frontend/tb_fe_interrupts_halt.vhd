-------------------------------------------------------------------------------
-- tb_fe_interrupts_halt (VHDL-2008, simulation only)
--
-- Phase 2B frontend verification:
--   * S6  : Interrupt while an admitted SWAP issues step 0 with an otherwise
--           empty backend (no simultaneous push, both steps issue in order,
--           one push after retirement, resume at P+1)
--   * S7  : Pending HW with older taken branch AND older MEM return during
--           drain (saves resolved target, cancels speculative SW INT)
--   * F5  : HW pulse at drain boundaries (idle, fetch reply, load wait,
--           SWAP step 0, return wait, simultaneous HW+INT, SW pending before
--           push, SW exact push edge). HW wins before SW commits, RTI resumes
--           at SW header P, then SW saves P+1 once. Tests BOTH SW indices 0 & 1.
--   * F6  : Reset during push, vector request, vector reply, and halted state
--           (reset dominates edge, prior committed writes survive, no stale PC
--           reply or shadow save)
--   * F7  : Held 2-word header needing Word 2 during HW drain (including
--           denied port + load_stall) -> completes with right imm & resumes P+2
--   * F9  : HW pulse (plus coalesced 2nd pulse) during active ISR + plain RET
--           inside ISR, then RTI -> pulse stays pending, plain RET does not
--           end ISR, no push before/on RTI restore edge, after RTI reply saves
--           resolved resume PC and triggers after restored CCR exactly once
--   * F10 : Provisional policy — (a) HLT parked with pending HW before commit
--           resumes at HLT; (b) separate run HW after committed halt waits for
--           reset.
--
-- Emits readable Trace 2 with required columns.
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.cpu_types_pkg.all;
use work.isa_pkg.all;
use work.tb_util_pkg.all;
use work.fe_tb_pkg.all;

entity tb_fe_interrupts_halt is
end entity tb_fe_interrupts_halt;

architecture sim of tb_fe_interrupts_halt is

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
    variable cyc       : natural := 0;
    variable sp_model  : unsigned(ADDR_WIDTH-1 downto 0) := x"FFF";
    variable owner_str : string(1 to 4) := "NONE";
    variable fsm_str   : string(1 to 4) := "VEC ";
    variable tr_hw_p   : boolean := false;
    variable tr_in_isr : boolean := false;

    -- Tracked interrupt push events
    variable push_count   : natural := 0;
    variable last_push_pc : addr_t  := (others => '0');
    variable last_push_sp : addr_t  := (others => '0');
    variable last_vec_req : addr_t  := (others => '0');
    variable prev_push    : boolean := false;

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
      sp_model          := x"FFF";
      sp_addr_s         <= std_logic_vector(sp_model);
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
      rst_s     <= '0';
      wait for 1 ns;
      owner_str  := "NONE";
      fsm_str    := "VEC ";
      tr_hw_p    := false;
      tr_in_isr  := false;
      push_count := 0;
      prev_push  := false;
    end procedure;

    procedure step_edge(tag : in string := ""; trace_on : in boolean := false) is
      variable hdr_pc_v : addr_t;
      variable next_own : string(1 to 4);
      variable next_fsm : string(1 to 4);
    begin
      wait for 1 ns;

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
        report "TRACE2[" & tag & "] cyc=" & integer'image(cyc) &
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

      -- Global invariants
      if rst_s = '0' then
        check(not (issue_s = '1' and fsm_push_s = '1'), tag & ": issue/push must not overlap");
        if mem_write_s = '0' and fsm_push_s = '0' then
          check(fe_ram_we_s = '0', tag & ": unexpected RAM write at " & h12(fe_ram_addr_s));
        end if;
        if prev_push then
          -- Cycle immediately after fsm_push MUST be vector read (no push, no write, no issue!)
          check(fsm_push_s = '0', tag & ": no back-to-back fsm_push");
          check(fe_ram_we_s = '0', tag & ": vector read cycle must have ram_we=0");
          check(issue_s = '0', tag & ": no issue on vector read cycle");
          last_vec_req := fe_ram_addr_s;
        end if;
        if fsm_push_s = '1' then
          check(fe_ram_we_s = '1', tag & ": fsm_push must assert ram_we=1");
          check_equal(fe_ram_addr_s, std_logic_vector(sp_model), tag & ": fsm_push addr must equal sp_addr");
          check_equal(fe_ram_wdata_s(31 downto 12), x"00000", tag & ": pushed PC must be zero-extended");
          push_count   := push_count + 1;
          last_push_pc := fe_ram_wdata_s(11 downto 0);
          last_push_sp := fe_ram_addr_s;
        end if;
      else
        check(fe_ram_we_s = '0', tag & ": rst must suppress ram_we");
        check(fsm_push_s = '0', tag & ": rst must suppress fsm_push");
        check(issue_s = '0', tag & ": rst must suppress issue");
        check(restore_rti_s = '0', tag & ": rst must suppress restore_rti");
      end if;

      -- Track next trace labels (independent mirror of bus grant & FSM state)
      if rst_s = '1' then
        next_own  := "NONE";
        next_fsm  := "VEC ";
        tr_hw_p   := false;
        tr_in_isr := false;
      elsif fsm_str = "HALT" then
        next_own := "NONE";
        next_fsm := "HALT";
      elsif fsm_str = "VEC " then
        next_own := "PC_T";
        next_fsm := "RUN ";
        if hwint_s = '1' then tr_hw_p := true; end if;
      elsif fsm_push_s = '1' then
        next_own  := "NONE";
        next_fsm  := "VEC ";
        tr_in_isr := true;
        tr_hw_p   := false;
      elsif mem_write_s = '1' then
        next_own := "NONE";
        next_fsm := "RUN ";
        if hwint_s = '1' then tr_hw_p := true; end if;
      elsif mem_read_s = '1' then
        if mem_ret_s = '1' or mem_rti_s = '1' then
          next_own := "PC_T";
        else
          next_own := "WB_D";
        end if;
        next_fsm := "RUN ";
        if hwint_s = '1' then tr_hw_p := true; end if;
      elsif owner_str = "PC_T" or branch_redirect_s = '1' then
        next_own := "NONE";
        next_fsm := "RUN ";
        if restore_rti_s = '1' then tr_in_isr := false; end if;
        if hwint_s = '1' then tr_hw_p := true; end if;
      elsif halted_s = '1' then
        next_own := "NONE";
        next_fsm := "HALT";
      elsif id_valid_s = '1' and is_halt_s = '1' and backend_empty_s = '1' and hwint_s = '0' and (not tr_hw_p or tr_in_isr) then
        next_own := "NONE";
        next_fsm := "HALT";
      elsif ((hwint_s = '1' or tr_hw_p) and not tr_in_isr) and not (id_valid_s = '1' and two_word_s = '1' and issue_s = '0') then
        next_own := "NONE";
        next_fsm := "RUN ";
        if hwint_s = '1' then tr_hw_p := true; end if;
      else
        next_own := "FTCH";
        next_fsm := "RUN ";
        if hwint_s = '1' then tr_hw_p := true; end if;
      end if;

      prev_push := (rst_s = '0' and fsm_push_s = '1');

      wait until rising_edge(clk_s);
      cyc := cyc + 1;

      -- Update modeled SP on push/pop/reset
      if rst_s = '1' then
        sp_model := x"FFF";
      elsif prev_push then
        sp_model := sp_model - 1;
      end if;
      sp_addr_s <= std_logic_vector(sp_model);
      owner_str := next_own;
      fsm_str   := next_fsm;
      wait for 1 ns;
    end procedure;

    -- Helper: trigger a simulated RTI pop from stack (top of stack = sp_model + 1)
    procedure do_rti_pop(tag : in string; trace_on : in boolean := false) is
      variable pop_addr : unsigned(ADDR_WIDTH-1 downto 0);
    begin
      pop_addr        := sp_model + 1;
      sp_model        := pop_addr;
      sp_addr_s       <= std_logic_vector(sp_model);
      mem_read_s      <= '1';
      mem_rti_s       <= '1';
      mem_ret_s       <= '0';
      mem_addr_s      <= std_logic_vector(pop_addr);
      backend_empty_s <= '0';
      step_edge(tag & "_REQ", trace_on);

      mem_read_s      <= '0';
      mem_rti_s       <= '0';
      wait for 1 ns;
      check(restore_rti_s = '1', tag & ": restore_rti MUST pulse on RTI reply");
      check(fsm_push_s = '0', tag & ": no push on RTI restore edge");
      step_edge(tag & "_REP", trace_on);
      backend_empty_s <= '1';
    end procedure;

    variable saw_step0 : boolean;
    variable saw_step1 : boolean;
    variable iss_cnt   : natural;
    variable isr_seen  : boolean;
    variable sw_seen   : boolean;
    variable drain_cnt : natural;

  begin
    ---------------------------------------------------------------------------
    -- Setup common vectors:
    --   M[1] = 0x500 (HW ISR)
    --   M[2] = 0x600 (SW INT 0 ISR)
    --   M[3] = 0x640 (SW INT 1 ISR)
    ---------------------------------------------------------------------------
    preload_word(1, x"00000500");
    preload_word(2, x"00000600");
    preload_word(3, x"00000640");

    ---------------------------------------------------------------------------
    -- CASE S6: HW interrupt while an admitted SWAP issues step 0 with an
    -- otherwise empty backend!
    -- Required: No simultaneous fsm_push. Both SWAP steps issue in order
    -- before interrupt entry. Exactly one push after SWAP retires. Resume PC
    -- = following header (P+1 = 0x101). (Also emits Trace 2!)
    ---------------------------------------------------------------------------
    preload_word(0,       x"00000100");
    preload_word(16#100#, enc_w1(OPC_SWAP, 1, 1, 2));
    preload_word(16#101#, enc_w1(OPC_ADD,  3, 1, 2)); -- resume target after RTI!
    preload_word(16#102#, enc_w1(OPC_HLT,  0, 0, 0));
    preload_word(16#500#, enc_w1(OPC_SETC, 0, 0, 0)); -- HW ISR body
    preload_word(16#501#, enc_w1(OPC_RTI,  0, 0, 0));

    reset_cpu;
    step_edge("S6_V0", true);
    step_edge("S6_PC", true);
    step_edge("S6_F100", true);
    step_edge("S6_ADM100", true);

    -- Now SWAP@0x100 is in ID with swap_step=0 AND backend_empty=1!
    -- Pulse hwint=1 on THIS EXACT step 0 issue edge!
    check(id_valid_s = '1' and is_swap_s = '1' and swap_step_s = '0', "S6: SWAP step 0 ready");
    check(backend_empty_s = '1', "S6: backend empty before step 0");
    hwint_s <= '1';
    wait for 1 ns;
    check(issue_s = '1', "S6: SWAP step 0 MUST issue");
    check(fsm_push_s = '0', "S6: NO simultaneous fsm_push on SWAP step 0");
    step_edge("S6_SWP0_HW", true);
    hwint_s         <= '0';
    backend_empty_s <= '0'; -- step 0 now in EX1

    -- Next cycle: SWAP step 1 MUST issue!
    wait for 1 ns;
    check(id_valid_s = '1' and is_swap_s = '1' and swap_step_s = '1', "S6: SWAP step 1 ready");
    check(issue_s = '1', "S6: SWAP step 1 MUST issue before interrupt entry");
    check(fsm_push_s = '0', "S6: NO push during SWAP step 1");
    step_edge("S6_SWP1", true);

    -- Drain 2 cycles for SWAP retirement, then mark backend_empty=1
    step_edge("S6_DRAIN1", true);
    check(push_count = 0, "S6: no push while draining");
    backend_empty_s <= '1';
    step_edge("S6_PUSH", true);
    check_equal(push_count, 1, "S6: exactly one push after SWAP retires");
    check_equal(last_push_pc, x"101", "S6: saved resume PC must be 0x101 (P+1)");
    check_equal(last_push_sp, x"FFF", "S6: pushed at SP=0xFFF");

    step_edge("S6_VEC1", true);
    check_equal(last_vec_req, x"001", "S6: HW vector read M[1]");
    step_edge("S6_WAIT_ISR", true);

    -- Verify ISR@0x500 fetches and executes SETC then RTI, then pops 0x101!
    isr_seen := false;
    for t in 1 to 8 loop
      if issue_s = '1' then
        if id_header_s = word_hdr(enc_w1(OPC_SETC, 0, 0, 0)) then
          isr_seen := true;
        elsif id_header_s = word_hdr(enc_w1(OPC_RTI, 0, 0, 0)) then
          step_edge("S6_ISR_RTI_ISS", true);
          exit;
        end if;
      end if;
      step_edge("S6_ISR", true);
    end loop;
    check(isr_seen, "S6: HW ISR@0x500 executed");

    -- Simulate RTI reaching MEM and popping 0x101 from real RAM[0xFFF]!
    do_rti_pop("S6_RTI", true);

    -- Verify execution resumes at 0x101 (ADD) and halts at 0x102!
    iss_cnt := 0;
    for t in 1 to 10 loop
      if issue_s = '1' then
        check_equal(id_header_s, word_hdr(enc_w1(OPC_ADD, 3, 1, 2)), "S6: resumed at 0x101");
        iss_cnt := iss_cnt + 1;
      end if;
      step_edge("S6_RESUME", t <= 4);
      exit when halted_s = '1';
    end loop;
    check_equal(iss_cnt, 1, "S6: 0x101 issued once after RTI");
    check(halted_s = '1', "S6: halted cleanly at 0x102");

    ---------------------------------------------------------------------------
    -- CASE S7: Pending HW with older taken branch AND older MEM return during
    -- drain; speculative SW INT canceled; saves first unexecuted target!
    ---------------------------------------------------------------------------
    -- S7a: Speculative SW INT@0x110 + pending HW + older branch to 0x130!
    preload_word(0,       x"00000110");
    preload_word(16#110#, enc_w1(OPC_INT, 0, 0, 0, '0')); -- speculative SW INT
    preload_word(16#130#, enc_w1(OPC_INC, 5, 5, 0));      -- branch target (must be saved PC!)

    reset_cpu;
    step_edge; step_edge; step_edge; step_edge; -- INT@0x110 now in ID
    backend_empty_s <= '0';
    step_edge("S7a_CONSUME_SW"); -- INT consumed into sw_pending

    -- Now HW pulses AND older EX2 branch redirects to 0x130!
    hwint_s           <= '1';
    branch_redirect_s <= '1';
    branch_pc_s       <= x"130";
    step_edge("S7a_HW_AND_BR");
    hwint_s           <= '0';
    branch_redirect_s <= '0';
    backend_empty_s   <= '1';

    -- Next cycle must push 0x130 (NOT 0x110 or 0x111!) and read vector M[1]!
    step_edge("S7a_PUSH");
    check_equal(push_count, 1, "S7a: single HW push");
    check_equal(last_push_pc, x"130", "S7a: must save branch target 0x130, never old sequential PC");
    step_edge("S7a_VEC");
    check_equal(last_vec_req, x"001", "S7a: must select HW vector M[1] (SW canceled)");

    -- S7b: Pending HW + older MEM RET popping 0x135 during drain!
    preload_word(0,       x"00000110");
    preload_word(16#FFE#, x"00000135"); -- RET target on stack

    reset_cpu;
    step_edge; step_edge; step_edge; -- fetching 0x110
    hwint_s         <= '1';
    backend_empty_s <= '0';
    step_edge("S7b_HW_DRAIN");
    hwint_s         <= '0';

    -- Older MEM RET fires during HW drain!
    mem_read_s <= '1';
    mem_ret_s  <= '1';
    mem_addr_s <= x"FFE";
    step_edge("S7b_MEM_RET");
    mem_read_s <= '0';
    mem_ret_s  <= '0';
    -- PC reply cycle (0x135 arrives, no push on PC reply cycle!)
    wait for 1 ns;
    check(fsm_push_s = '0', "S7b: no push on RET PC reply cycle");
    check(restore_rti_s = '0', "S7b: RET never asserts restore_rti");
    step_edge("S7b_RET_REPLY");
    backend_empty_s <= '1';

    -- Next cycle must push 0x135!
    step_edge("S7b_PUSH");
    check_equal(push_count, 1, "S7b: single HW push after RET resolves");
    check_equal(last_push_pc, x"135", "S7b: saved PC must be resolved RET target 0x135");
    step_edge("S7b_VEC");
    check_equal(last_vec_req, x"001", "S7b: HW vector M[1]");

    ---------------------------------------------------------------------------
    -- CASE F5: HW preemption of SW INT (both simultaneous in ID AND on the
    -- exact SW push edge!), then RTI resumes at SW header P, then SW INT
    -- executes saving P+1 once; test BOTH SW indices (idx=0 -> M[2], idx=1 -> M[3])!
    ---------------------------------------------------------------------------
    preload_word(0,       x"00000200");
    preload_word(16#200#, enc_w1(OPC_INT, 0, 0, 0, '0')); -- INT 0 at 0x200
    preload_word(16#201#, enc_w1(OPC_INT, 0, 0, 0, '1')); -- INT 1 at 0x201
    preload_word(16#202#, enc_w1(OPC_HLT, 0, 0, 0));
    preload_word(16#500#, enc_w1(OPC_RTI, 0, 0, 0));      -- HW ISR
    preload_word(16#600#, enc_w1(OPC_RTI, 0, 0, 0));      -- SW INT 0 ISR
    preload_word(16#640#, enc_w1(OPC_RTI, 0, 0, 0));      -- SW INT 1 ISR

    reset_cpu;
    step_edge; step_edge; step_edge; step_edge; -- INT 0@0x200 now in ID!
    check(id_valid_s = '1' and sw_int_s = '1', "F5: INT 0 in ID");
    -- Let INT 0 be consumed into sw_pending while backend is empty -> NEXT cycle is exact SW push edge!
    step_edge("F5_INT0_CONSUME");
    check(push_count = 0, "F5: consume cycle does not push yet");

    -- NOW on the EXACT SW push edge, pulse hwint=1! HW MUST win before SW commits!
    hwint_s <= '1';
    wait for 1 ns;
    check(fsm_push_s = '0', "F5: HW pulse on SW push edge suppresses SW commit");
    step_edge("F5_HW_PREEMPT_PUSH_EDGE");
    hwint_s <= '0';

    -- Next cycle: HW pushes P = 0x200 (NOT 0x201!) and selects vector M[1]!
    step_edge("F5_HW_PUSH");
    check_equal(push_count, 1, "F5: HW push committed");
    check_equal(last_push_pc, x"200", "F5: HW preempting SW@0x200 must save P=0x200");
    step_edge("F5_HW_VEC1");
    check_equal(last_vec_req, x"001", "F5: HW must read M[1]");
    step_edge("F5_HW_PC");

    -- Wait for HW ISR@0x500 RTI to issue, then execute RTI pop (returns to 0x200!)
    for t in 1 to 6 loop
      if issue_s = '1' and id_header_s = word_hdr(enc_w1(OPC_RTI, 0, 0, 0)) then
        step_edge("F5_HW_ISR_RTI");
        exit;
      end if;
      step_edge("F5_HW_ISR");
    end loop;
    do_rti_pop("F5_HW_RTI");

    -- Now CPU re-fetches INT 0@0x200! Wait for SW INT 0 push -> MUST save P+1 = 0x201 and read M[2]!
    for t in 1 to 8 loop
      step_edge("F5_SW0_WAIT");
      exit when push_count = 2;
    end loop;
    check_equal(push_count, 2, "F5: SW INT 0 pushed once after RTI");
    check_equal(last_push_pc, x"201", "F5: SW INT 0@0x200 must save P+1=0x201");
    step_edge("F5_SW0_VEC2");
    check_equal(last_vec_req, x"002", "F5: SW INT 0 must read M[2]");
    step_edge("F5_SW0_PC");

    -- Wait for SW0 ISR@0x600 RTI to issue, then RTI pop -> returns to 0x201 (INT 1)!
    for t in 1 to 6 loop
      if issue_s = '1' and id_header_s = word_hdr(enc_w1(OPC_RTI, 0, 0, 0)) then
        step_edge("F5_SW0_ISR_RTI");
        exit;
      end if;
      step_edge("F5_SW0_ISR");
    end loop;
    do_rti_pop("F5_SW0_RTI");

    -- Wait for INT 1@0x201 to enter ID -> pulse HW simultaneously while INT 1 is in ID!
    for t in 1 to 6 loop
      if id_valid_s = '1' and sw_int_s = '1' then
        hwint_s <= '1';
        step_edge("F5_HW_SIMUL_INT1");
        hwint_s <= '0';
        exit;
      end if;
      step_edge("F5_WAIT_INT1");
    end loop;
    -- HW must push 0x201 and read M[1]!
    step_edge("F5_HW2_PUSH");
    check_equal(push_count, 3, "F5: HW preempted simultaneous INT 1 in ID");
    check_equal(last_push_pc, x"201", "F5: HW preempting INT 1@0x201 saves P=0x201");
    step_edge("F5_HW2_VEC1");
    check_equal(last_vec_req, x"001", "F5: HW vector M[1]");
    step_edge("F5_HW2_PC");

    -- Return from HW ISR -> INT 1@0x201 executes and saves 0x202, reads M[3]!
    for t in 1 to 6 loop
      if issue_s = '1' and id_header_s = word_hdr(enc_w1(OPC_RTI, 0, 0, 0)) then
        step_edge("F5_HW2_ISR_RTI");
        exit;
      end if;
      step_edge("F5_HW2_ISR");
    end loop;
    do_rti_pop("F5_HW2_RTI");

    for t in 1 to 8 loop
      step_edge("F5_SW1_WAIT");
      exit when push_count = 4;
    end loop;
    check_equal(push_count, 4, "F5: SW INT 1 pushed once");
    check_equal(last_push_pc, x"202", "F5: SW INT 1@0x201 saves P+1=0x202");
    step_edge("F5_SW1_VEC3");
    check_equal(last_vec_req, x"003", "F5: SW INT 1 must read M[3]");
    step_edge("F5_SW1_PC");

    -- Return from SW1 ISR -> halts at 0x202!
    for t in 1 to 6 loop
      if issue_s = '1' and id_header_s = word_hdr(enc_w1(OPC_RTI, 0, 0, 0)) then
        step_edge("F5_SW1_ISR_RTI");
        exit;
      end if;
      step_edge("F5_SW1_ISR");
    end loop;
    do_rti_pop("F5_SW1_RTI");
    for t in 1 to 8 loop
      step_edge("F5_END");
      exit when halted_s = '1';
    end loop;
    check(halted_s = '1', "F5: resumed at 0x202 and halted cleanly");

    ---------------------------------------------------------------------------
    -- CASE F6: Reset during (a) push, (b) vector read, (c) vector reply, and
    -- (d) halted state! Previous committed writes survive, reset dominates!
    ---------------------------------------------------------------------------
    preload_word(0,       x"00000240");
    preload_word(16#240#, enc_w1(OPC_HLT, 0, 0, 0));
    preload_word(16#FFF#, x"CAFEBABE"); -- sentinel at SP=0xFFF!

    -- F6a: Reset during push edge -> sentinel at 0xFFF MUST survive untouched!
    reset_cpu;
    step_edge; step_edge; -- now PC=0x240, backend_empty=1
    hwint_s <= '1';
    step_edge("F6a_HW_LATCH");
    hwint_s <= '0';
    -- Next cycle would be fsm_push! Assert rst_s=1!
    rst_s <= '1';
    wait for 1 ns;
    check(fsm_push_s = '0', "F6a: rst suppresses fsm_push");
    check(fe_ram_we_s = '0', "F6a: rst suppresses push write");
    step_edge("F6a_RST_ON_PUSH");
    rst_s <= '0';
    wait for 1 ns;
    check_equal(fe_ram_addr_s, x"000", "F6a: reboots via M[0]");
    step_edge("F6a_V0");
    step_edge("F6a_PC");
    -- Read back 0xFFF to prove sentinel survived!
    mem_read_s <= '1';
    mem_addr_s <= x"FFF";
    step_edge("F6a_RDFFF");
    mem_read_s <= '0';
    wait for 1 ns;
    check_equal(ram_q_s, x"CAFEBABE", "F6a: push write on reset edge MUST NOT touch RAM");

    -- F6b: Reset during vector request (ST_VEC_READ after a committed push!)
    reset_cpu;
    step_edge; step_edge;
    hwint_s <= '1';
    step_edge("F6b_HW");
    hwint_s <= '0';
    step_edge("F6b_PUSH_COMMIT"); -- commits 0x240 to 0xFFF!
    check_equal(push_count, 1, "F6b: push committed before reset");
    -- Now in ST_VEC_READ (requesting M[1]) -> assert rst!
    rst_s <= '1';
    step_edge("F6b_RST_VEC");
    rst_s <= '0';
    wait for 1 ns;
    check_equal(fe_ram_addr_s, x"000", "F6b: reset overrides M[1] with M[0]");
    step_edge("F6b_V0");
    step_edge("F6b_PC");
    -- Verify earlier committed push (0x00000240) at 0xFFF STILL remains in RAM!
    mem_read_s <= '1';
    mem_addr_s <= x"FFF";
    step_edge("F6b_RDFFF");
    mem_read_s <= '0';
    wait for 1 ns;
    check_equal(ram_q_s, x"00000240", "F6b: prior committed push write survives reset");

    -- F6c: Reset during vector reply (PC reply edge) -> no stale PC load!
    reset_cpu;
    step_edge; step_edge;
    hwint_s <= '1';
    step_edge; hwint_s <= '0';
    step_edge; -- push
    step_edge; -- vec read M[1] -> next cycle is vector reply!
    rst_s <= '1';
    wait for 1 ns;
    check(restore_rti_s = '0', "F6c: rst suppresses restore_rti");
    step_edge("F6c_RST_REPLY");
    rst_s <= '0';
    wait for 1 ns;
    check_equal(fe_ram_addr_s, x"000", "F6c: reboots via M[0]");

    -- F6d: Reset from halted state -> leaves HALTED and boots via M[0]!
    for t in 1 to 10 loop
      step_edge("F6d_TO_HALT");
      exit when halted_s = '1';
    end loop;
    check(halted_s = '1', "F6d: reached halted state");
    rst_s <= '1';
    wait for 1 ns;
    check(halted_s = '0', "F6d: halted drops under reset");
    step_edge("F6d_RST_HALT");
    rst_s <= '0';
    wait for 1 ns;
    check(halted_s = '0', "F6d: exited halted state");
    check_equal(fe_ram_addr_s, x"000", "F6d: reboots via M[0]");

    ---------------------------------------------------------------------------
    -- CASE F7: Held 2-word header needing Word 2 during HW drain (including
    -- denied port AND load_stall)! Must complete Word 2, issue with exact imm,
    -- and save resume PC = P+2!
    ---------------------------------------------------------------------------
    preload_word(0,       x"00000260");
    preload_word(16#260#, enc_w1(OPC_IADD, 4, 2, 0));
    preload_word(16#261#, enc_w2(16#7788#));
    preload_word(16#262#, enc_w1(OPC_ADD,  5, 4, 2)); -- resume target P+2!
    preload_word(16#263#, enc_w1(OPC_HLT,  0, 0, 0));
    preload_word(16#500#, enc_w1(OPC_RTI,  0, 0, 0));
    preload_word(16#700#, x"AAAAAAAA");

    -- First verify F5 admission-edge boundary: HW pulse on unadmitted fetch reply
    -- rejects admitting 0x260 and saves 0x260 as resume PC!
    reset_cpu;
    step_edge; step_edge; -- PC=0x260
    step_edge; -- request 0x260
    hwint_s <= '1';
    step_edge("F5_HW_ON_ADMIT_EDGE");
    hwint_s <= '0';
    wait for 1 ns;
    check(id_valid_s = '0', "F5: no younger header admitted on interrupt edge");
    step_edge("F5_ADMIT_EDGE_PUSH");
    check_equal(push_count, 1, "F5: single push after rejecting unadmitted header");
    check_equal(last_push_pc, x"260", "F5: rejected header address 0x260 saved as resume PC");

    -- Now run F7: admit 0x260 (while MEM read denies Word 2 grant), THEN pulse HW
    -- while 0x260 IS held in ID waiting for Word 2!
    reset_cpu;
    step_edge; step_edge; -- PC=0x260
    step_edge; -- request 0x260
    -- At admission of 0x260, DENY Word 2 grant with a MEM read (hwint=0 so 0x260 admits!)
    mem_read_s      <= '1';
    mem_addr_s      <= x"700";
    backend_empty_s <= '0';
    step_edge("F7_ADM_DENY_W2");
    mem_read_s      <= '0';

    -- Next cycle: IADD@0x260 IS held in ID needing Word 2; pulse HWINT NOW!
    -- Port is free -> MUST STILL fetch Word 2 at 0x261 during HW drain!
    hwint_s <= '1';
    wait for 1 ns;
    check(id_valid_s = '1' and two_word_s = '1', "F7: 2-word header held in ID during HW drain");
    check(issue_s = '0', "F7: waiting for Word 2");
    check_equal(fe_ram_addr_s, x"261", "F7: MUST allow Word 2 fetch at 0x261 during HW drain");
    step_edge("F7_REQ_W2");
    hwint_s <= '0';

    -- Next cycle: Word 2 arrives, block 1 cycle with load_stall=1 AND another MEM read!
    load_stall_s <= '1';
    mem_read_s   <= '1';
    mem_addr_s   <= x"700";
    wait for 1 ns;
    check(issue_s = '0', "F7: blocked by load_stall");
    step_edge("F7_W2_STALL_DENY");
    load_stall_s <= '0';
    mem_read_s   <= '0';

    -- Next cycle: retry Word 2 at 0x261!
    wait for 1 ns;
    check_equal(fe_ram_addr_s, x"261", "F7: retry Word 2 at 0x261 after denied port");
    step_edge("F7_RETRY_W2");

    -- Next cycle: IADD issues with 0x7788 and next_pc=0x262!
    wait for 1 ns;
    check(issue_s = '1', "F7: 2-word instruction issues during HW drain");
    check_equal(id_header_s, word_hdr(enc_w1(OPC_IADD, 4, 2, 0)), "F7: IADD hdr");
    check_equal(id_imm_s, x"7788", "F7: exact Word 2 imm 0x7788");
    check_equal(id_next_pc_s, x"262", "F7: next_pc = P+2 = 0x262");
    step_edge("F7_ISS_IADD");

    -- Backend drains -> HW pushes P+2 = 0x262!
    backend_empty_s <= '1';
    step_edge("F7_HW_PUSH");
    check_equal(push_count, 1, "F7: single HW push after 2-word op drains");
    check_equal(last_push_pc, x"262", "F7: saved resume PC must be P+2 = 0x262");
    step_edge("F7_VEC1");
    check_equal(last_vec_req, x"001", "F7: HW vector M[1]");

    ---------------------------------------------------------------------------
    -- CASE F9: HW pulse (plus coalesced 2nd pulse) during active ISR, plus
    -- plain RET inside ISR (must NOT end ISR!), then RTI!
    -- Verify: pulse stays pending, no push before/on RTI restore edge, after
    -- RTI reply saves resolved resume PC (0x281) and triggers once!
    ---------------------------------------------------------------------------
    preload_word(0,       x"00000280");
    preload_word(16#280#, enc_w1(OPC_INT, 0, 0, 0, '0')); -- enters SW0 ISR@0x600, saves 0x281
    preload_word(16#281#, enc_w1(OPC_MOV, 7, 1, 0));      -- resolved resume PC!
    preload_word(16#282#, enc_w1(OPC_HLT, 0, 0, 0));
    preload_word(16#600#, enc_w1(OPC_ADD, 1, 2, 3));      -- ISR0 op 1
    preload_word(16#601#, enc_w1(OPC_RET, 0, 0, 0));      -- plain subroutine RET inside ISR!
    preload_word(16#610#, enc_w1(OPC_RTI, 0, 0, 0));      -- RET target inside ISR -> RTI!
    preload_word(16#500#, enc_w1(OPC_RTI, 0, 0, 0));      -- HW ISR
    preload_word(16#F00#, x"00000610");                   -- subroutine return addr for plain RET

    reset_cpu;
    -- Enter SW INT 0 -> pushes 0x281 at 0xFFF, jumps to 0x600 (in_isr_r=1!)
    for t in 1 to 10 loop
      step_edge("F9_ENTER_SW0");
      exit when push_count = 1;
    end loop;
    check_equal(last_push_pc, x"281", "F9: SW0 saved 0x281");
    step_edge("F9_SW0_VEC");
    step_edge("F9_SW0_PC");

    -- Pulse HWINT TWICE while inside active ISR (must coalesce & NOT push!)
    hwint_s <= '1';
    step_edge("F9_HW_IN_ISR_1");
    hwint_s <= '0';
    step_edge("F9_IN_ISR_2");
    hwint_s <= '1';
    step_edge("F9_HW_IN_ISR_2");
    hwint_s <= '0';
    check_equal(push_count, 1, "F9: NO nested push during active ISR");

    -- Execute plain RET inside ISR (pops 0x610 from 0xF00) -> MUST NOT end ISR or trigger HW push!
    mem_read_s      <= '1';
    mem_ret_s       <= '1';
    mem_addr_s      <= x"F00";
    backend_empty_s <= '0';
    step_edge("F9_PLAIN_RET_REQ");
    mem_read_s      <= '0';
    mem_ret_s       <= '0';
    wait for 1 ns;
    check(restore_rti_s = '0', "F9: plain RET must not assert restore_rti");
    step_edge("F9_PLAIN_RET_REP");
    backend_empty_s <= '1';

    -- Run 4 cycles to fetch & issue RTI@0x610 -> still NO push before RTI!
    for t in 1 to 6 loop
      check_equal(push_count, 1, "F9: plain RET must NOT end ISR or allow premature HW push");
      if issue_s = '1' and id_header_s = word_hdr(enc_w1(OPC_RTI, 0, 0, 0)) then
        step_edge("F9_ISR_RTI_ISS");
        exit;
      end if;
      step_edge("F9_POST_RET");
    end loop;

    -- Now execute RTI pop (pops 0x281 from 0xFFF, pulses restore_rti=1, clears in_isr_r=0)!
    do_rti_pop("F9_RTI");
    check_equal(push_count, 1, "F9: NO push on RTI restore edge");

    -- Immediately next cycle (after RTI restoration!), pending HW MUST push 0x281 WITHOUT admitting 0x281!
    wait for 1 ns;
    check(id_valid_s = '0', "F9: must NOT admit 0x281 before servicing pending HW");
    check(fsm_push_s = '1', "F9: pending HW pushes immediately after RTI restoration");
    step_edge("F9_HW_PUSH_AFTER_RTI");
    check_equal(push_count, 2, "F9: exactly one HW push after RTI (coalesced 2 pulses)");
    check_equal(last_push_pc, x"281", "F9: saved resolved resume PC 0x281");
    step_edge("F9_HW_VEC1");
    check_equal(last_vec_req, x"001", "F9: HW vector M[1]");
    step_edge("F9_HW_PC");

    -- Complete HW ISR -> RTI pops 0x281 -> executes 0x281 once -> halts at 0x282!
    for t in 1 to 6 loop
      if issue_s = '1' and id_header_s = word_hdr(enc_w1(OPC_RTI, 0, 0, 0)) then
        step_edge("F9_HW_ISR_RTI");
        exit;
      end if;
      step_edge("F9_HW_ISR");
    end loop;
    do_rti_pop("F9_HW_RTI_DONE");

    iss_cnt := 0;
    for t in 1 to 10 loop
      check_equal(push_count, 2, "F9: coalesced HW pulse must not fire a second time");
      if issue_s = '1' then
        check_equal(id_header_s, word_hdr(enc_w1(OPC_MOV, 7, 1, 0)), "F9: 0x281 runs after second RTI");
        iss_cnt := iss_cnt + 1;
      end if;
      step_edge("F9_FINAL");
      exit when halted_s = '1';
    end loop;
    check_equal(iss_cnt, 1, "F9: 0x281 executed once");
    check(halted_s = '1', "F9: halted cleanly at 0x282");

    ---------------------------------------------------------------------------
    -- CASE F10 (Provisional Policy):
    --   F10a: HLT parked with pending HW before commit -> HW preempts, saves
    --         HLT address (0x2A0), after RTI resumes at HLT and commits halt!
    --   F10b: Separate run — HW pulse AFTER committed halt -> ignored, stays
    --         halted until reset!
    ---------------------------------------------------------------------------
    preload_word(0,       x"000002A0");
    preload_word(16#2A0#, enc_w1(OPC_HLT, 0, 0, 0));
    preload_word(16#500#, enc_w1(OPC_RTI, 0, 0, 0));

    -- F10a: HLT parked (backend_empty=0), HW pulses before halt commits!
    reset_cpu;
    step_edge; step_edge; step_edge; step_edge; -- HLT@0x2A0 now in ID
    backend_empty_s <= '0';
    check(id_valid_s = '1' and is_halt_s = '1', "F10a: HLT parked in ID");
    check(halted_s = '0', "F10a: uncommitted HLT");
    hwint_s <= '1';
    step_edge("F10a_HW_BEFORE_COMMIT");
    hwint_s         <= '0';
    backend_empty_s <= '1';

    -- Next cycle: HW pushes 0x2A0 (HLT's address)!
    step_edge("F10a_PUSH");
    check_equal(push_count, 1, "F10a [provisional policy]: HW preempts uncommitted HLT");
    check_equal(last_push_pc, x"2A0", "F10a [provisional policy]: resume PC must be HLT address 0x2A0");
    step_edge("F10a_VEC1");
    check_equal(last_vec_req, x"001", "F10a: HW vector M[1]");
    step_edge("F10a_PC");

    -- Run HW ISR RTI -> resumes at HLT@0x2A0 and now commits halt!
    for t in 1 to 6 loop
      if issue_s = '1' and id_header_s = word_hdr(enc_w1(OPC_RTI, 0, 0, 0)) then
        step_edge("F10a_ISR_RTI");
        exit;
      end if;
      step_edge("F10a_ISR");
    end loop;
    do_rti_pop("F10a_RTI");
    for t in 1 to 8 loop
      step_edge("F10a_RESUME_HLT");
      exit when halted_s = '1';
    end loop;
    check(halted_s = '1', "F10a [provisional policy]: resumed at HLT and committed halt");

    -- F10b: Separate run — commit HLT first, then pulse HW -> MUST wait for reset!
    reset_cpu;
    for t in 1 to 8 loop
      step_edge("F10b_TO_HALT");
      exit when halted_s = '1';
    end loop;
    check(halted_s = '1', "F10b: committed halt");
    hwint_s <= '1';
    step_edge("F10b_HW_AFTER_HALT");
    hwint_s <= '0';
    for t in 1 to 5 loop
      check(halted_s = '1', "F10b [provisional policy]: committed halt ignores HW until reset");
      check(fsm_push_s = '0', "F10b: no push after committed halt");
      check(fe_ram_we_s = '0', "F10b: no write after committed halt");
      step_edge("F10b_WAIT_RST");
    end loop;
    -- Now reset wakes it up
    rst_s <= '1';
    step_edge("F10b_RST");
    rst_s <= '0';
    wait for 1 ns;
    check(halted_s = '0', "F10b: reset exits committed halt");
    check_equal(fe_ram_addr_s, x"000", "F10b: reboots via M[0]");

    report "tb_fe_interrupts_halt: passed S6, S7, F5 (idx 0/1), F6, F7, F9, F10 (provisional) (" &
           integer'image(cyc) & " cycles)" severity note;
    sim_done <= true;
    tb_pass("tb_fe_interrupts_halt");
    wait;
  end process stim_proc;

end architecture sim;
