-------------------------------------------------------------------------------
-- tb_cpu_program (VHDL-2008, simulation only)
--
-- Universal file-driven end-to-end processor testbench for Phase 2C.
-- Instantiates cpu_system (SIM_LOAD => true) as instance `dut`, loads a 4096-
-- word `.mem` image through work.mem_image_pkg.read_image during synchronous
-- reset preload, optionally applies timed IN/HWINT/RESET stimuli from
-- STIM_FILE, observes architectural events via VHDL-2008 external names, and
-- independently checks every expected event from EXPECT_FILE (or runs in
-- observation mode when EXPECT_FILE is empty).
--
-- No CPU logic is duplicated here. No production ports are modified.
--
-- Phase 2D additions (docs/phases/02D/interface.md, optimization.md):
--   * ENABLE_DYNAMIC_PREDICTOR, USE_SYNC_RF and USE_DSP_SHIFT go to the DUT.
--     The bench reads back the generic of every unit that uses one and fails
--     unless it matches, then logs a PROFILE line.
--   * BP: one line per live conditional branch resolving in EX2 (bp_valid),
--     with its header PC, saved decision, outcome and miss. The bench checks
--     each one on its own: the word at P is JZ, JN or JC, the outcome follows
--     the CCR before the edge, a static build never predicts taken, and the
--     redirect happens exactly on a miss, to T if taken and to P+2 if not.
--   * PREDICT: an issue that carries a taken prediction. The fetch address of
--     that cycle must be T = Word 2 (11:0), and the line shows the grant.
--   * REDIRECTS n means, in a dynamic build, unconditional redirects plus
--     conditional branches resolved taken: the count a static build redirects.
--   * Statistics in SUMMARY: halt_cycles (cycles from the first active edge to
--     the first halted cycle, after older writes drained), retired (each
--     instruction that reached WB, SWAP once, plus each software INT entry,
--     plus the HLT that halted), cond, correct, misses, uncond_redirs.
--
-- TA release additions:
--   * STIM "IN_SEQ <hex>": an input stream in program order. The bench keeps
--     the next unread value on IN.port and moves to the following value at
--     the edge where a surviving IN leaves EX1 (the edge at which the ALU
--     result, IN.port, is captured). Stalls, bubbles, wrong-path INs and
--     edits to the program therefore do not shift the stream. An IN with no
--     value left fails the run; with an expectation file every value must be
--     read. The bench follows ID to EX1 from issue and reads kill_ex1; it
--     drives no DUT signal other than the top-level ports.
--   * EXPECT "CHECK_FLAGS" and "FLAGS <pc hex> <CNZ>": every surviving
--     flag-writing instruction (SETC, NOT, INC, ADD, SUB, AND, CMP, IADD,
--     SHR, SHL), in program order, with the CCR after its EX1 edge.
--   * EXPECT "FINAL_MEM" may be given up to 64 times.
--   * regs_view(0..7): R0..R7 as an instruction reads them, for the waves.
--     Neither register file clears its storage on reset: both keep an 8-bit
--     valid mask, and a register whose valid bit is '0' reads 0, so the view
--     shows 0 for it (rf_valid_view = the mask). The final register check
--     compares this view with the committed writes.
--     Read-only: nothing in the DUT is driven or forced.
--   * A register write, OUT, RAM write or CCR that holds U, X, Z, W or -
--     fails a checked run; observe mode logs it as UNKNOWN_VALUE.
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;

use work.cpu_types_pkg.all;
use work.isa_pkg.all;
use work.mem_image_pkg.all;
use work.tb_util_pkg.all;

entity tb_cpu_program is
  generic (
    TEST_NAME          : string   := "tb_cpu_program";
    IMAGE_FILE         : string   := "program.mem";
    STIM_FILE          : string   := "";
    EXPECT_FILE        : string   := "";
    TRACE_FILE         : string   := "cpu_events.log";
    MAX_CYCLES         : positive := 600;
    QUIET_AFTER_HALT   : natural  := 12;
    REQUIRE_HALT       : boolean  := true;
    STOP_ON_HALT       : boolean  := true;
    REQUIRE_STIM_FIRED : boolean  := true;
    ENABLE_DYNAMIC_PREDICTOR : boolean := false;
    USE_SYNC_RF              : boolean := false;
    USE_DSP_SHIFT            : boolean := false
  );
end entity tb_cpu_program;

architecture sim of tb_cpu_program is

  constant CLK_PERIOD : time := 10 ns;

  signal clk      : std_logic := '0';
  signal rst      : std_logic := '1';
  signal hwint    : std_logic := '0';
  signal in_port  : word_t    := (others => '0');
  signal out_port : word_t;
  signal preload  : std_logic := '0';
  signal pa       : addr_t    := (others => '0');
  signal pd       : word_t    := (others => '0');

  signal sim_done : boolean := false;

  -- Waveform view of R0..R7 (header): read-only monitor of the DUT.
  signal regs_view     : reg_file_t;
  signal rf_valid_view : std_logic_vector(NUM_REGS-1 downto 0);

  -- Stimulus types
  type stim_kind_t is (
    STIM_NONE,
    STIM_IN_CYC,
    STIM_IN_SEQ,
    STIM_HW_CYC,
    STIM_HW_ON_ISSUE_NEXTPC,
    STIM_HW_ON_SWAP_STEP0,
    STIM_HW_ON_REDIRECT,
    STIM_HW_IN_ISR_DELAY,
    STIM_RST_CYC,
    STIM_RST_ON_MEM_WR,
    STIM_RST_ON_WB_LOAD
  );
  type stim_rec_t is record
    kind     : stim_kind_t;
    arg1     : natural;
    arg2     : word_t;
    fired    : boolean;
    desc     : string(1 to 80);
    desc_len : natural;
  end record;
  constant EMPTY_STIM : stim_rec_t := (
    STIM_NONE, 0, (others => '0'), false, (others => ' '), 0
  );
  type stim_arr_t is array (0 to 127) of stim_rec_t;

  -- Expected event types
  type out_exp_arr_t is array (0 to 511) of word_t;
  type mem_wr_rec_t is record
    addr : addr_t;
    data : word_t;
  end record;
  type mem_wr_arr_t is array (0 to 511) of mem_wr_rec_t;
  type wb_rec_t is record
    rd   : natural;
    data : word_t;
  end record;
  type wb_exp_arr_t is array (0 to 2047) of wb_rec_t;
  type reg_exp_arr_t is array (0 to 7) of word_t;
  type reg_chk_arr_t is array (0 to 7) of boolean;
  type flag_rec_t is record
    pc  : addr_t;
    ccr : std_logic_vector(2 downto 0);
  end record;
  type flag_exp_arr_t is array (0 to 1023) of flag_rec_t;
  type fmem_rec_t is record
    addr : addr_t;
    data : word_t;
  end record;
  type fmem_arr_t is array (0 to 63) of fmem_rec_t;

  function has_meta(v : std_logic_vector) return boolean is
  begin
    for i in v'range loop
      if v(i) /= '0' and v(i) /= '1' then
        return true;
      end if;
    end loop;
    return false;
  end function;

  -- Opcodes whose EX1 step writes the CCR.
  function writes_flags(op : opcode_t) return boolean is
  begin
    return op = OPC_SETC or op = OPC_NOT or op = OPC_INC or op = OPC_ADD or op = OPC_SUB or
           op = OPC_AND or op = OPC_CMP or op = OPC_IADD or op = OPC_SHR or op = OPC_SHL;
  end function;

  -- Parsing helpers (pure VHDL-2008)
  function is_ws(c : character) return boolean is
  begin
    return (c = ' ' or c = HT or c = CR);
  end function;

  function parse_hex_nibble(c : character) return integer is
  begin
    case c is
      when '0' => return 0;   when '1' => return 1;
      when '2' => return 2;   when '3' => return 3;
      when '4' => return 4;   when '5' => return 5;
      when '6' => return 6;   when '7' => return 7;
      when '8' => return 8;   when '9' => return 9;
      when 'a' | 'A' => return 10;
      when 'b' | 'B' => return 11;
      when 'c' | 'C' => return 12;
      when 'd' | 'D' => return 13;
      when 'e' | 'E' => return 14;
      when 'f' | 'F' => return 15;
      when others => return -1;
    end case;
  end function;

  function parse_hex_slv(s : string; width : positive) return std_logic_vector is
    variable res : unsigned(width-1 downto 0) := (others => '0');
    variable nib : integer;
    variable st  : positive := s'left;
  begin
    if s'length >= 2 and s(s'left) = '0' and (s(s'left+1) = 'x' or s(s'left+1) = 'X') then
      st := s'left + 2;
    end if;
    for i in st to s'right loop
      nib := parse_hex_nibble(s(i));
      assert nib >= 0
        report "tb_cpu_program: invalid hex digit '" & s(i) & "' in '" & s & "'"
        severity error;
      res := shift_left(res, 4) or to_unsigned(nib, width);
    end loop;
    return std_logic_vector(res);
  end function;

  function parse_bin3(s : string) return std_logic_vector is
    variable res : std_logic_vector(2 downto 0) := "000";
  begin
    assert s'length = 3
      report "tb_cpu_program: expected 3-bit binary string, got '" & s & "'"
      severity error;
    for i in 0 to 2 loop
      if s(s'left + i) = '1' then
        res(2 - i) := '1';
      elsif s(s'left + i) = '0' then
        res(2 - i) := '0';
      else
        assert false report "tb_cpu_program: invalid bit in '" & s & "'" severity error;
      end if;
    end loop;
    return res;
  end function;

  function parse_dec_nat(s : string) return natural is
    variable res : natural := 0;
    variable d   : integer;
  begin
    assert s'length > 0
      report "tb_cpu_program: empty decimal token"
      severity error;
    for i in s'range loop
      d := character'pos(s(i)) - character'pos('0');
      assert d >= 0 and d <= 9
        report "tb_cpu_program: invalid decimal digit in '" & s & "'"
        severity error;
      res := res * 10 + d;
    end loop;
    return res;
  end function;

  procedure next_token(
    s      : in    string;
    pos    : inout integer;
    tok    : out   string(1 to 64);
    toklen : out   natural
  ) is
    variable p : integer := pos;
    variable n : natural := 0;
  begin
    tok := (others => ' ');
    while p <= s'right and is_ws(s(p)) loop
      p := p + 1;
    end loop;
    while p <= s'right and not is_ws(s(p)) loop
      if n < 64 then
        n := n + 1;
        tok(n) := s(p);
      end if;
      p := p + 1;
    end loop;
    pos    := p;
    toklen := n;
  end procedure;

  procedure copy_desc(
    src  : in  string;
    dst  : out string(1 to 80);
    dlen : out natural
  ) is
    variable n : natural := 0;
  begin
    dst := (others => ' ');
    for i in src'range loop
      if n < 80 then
        n := n + 1;
        dst(n) := src(i);
      end if;
    end loop;
    dlen := n;
  end procedure;

begin

  clk <= not clk after CLK_PERIOD / 2 when not sim_done else '0';

  g_view_ff : if not USE_SYNC_RF generate
    view_proc : process
      alias v_regs  is << signal .tb_cpu_program.dut.cpu_backend_i.u_rf.regs : reg_file_t >>;
      alias v_valid is << signal .tb_cpu_program.dut.cpu_backend_i.u_rf.g_async.valid :
                          std_logic_vector(NUM_REGS-1 downto 0) >>;
    begin
      for i in 0 to NUM_REGS-1 loop
        if v_valid(i) = '1' then
          regs_view(i) <= v_regs(i);
        elsif v_valid(i) = '0' then
          regs_view(i) <= (others => '0');
        else
          regs_view(i) <= (others => 'U');   -- before the first reset
        end if;
      end loop;
      rf_valid_view <= v_valid;
      wait on v_regs, v_valid;
    end process view_proc;
  end generate g_view_ff;

  g_view_sync : if USE_SYNC_RF generate
    view_proc : process
      alias v_regs  is << signal .tb_cpu_program.dut.cpu_backend_i.u_rf.regs : reg_file_t >>;
      alias v_valid is << signal .tb_cpu_program.dut.cpu_backend_i.u_rf.g_sync.valid :
                          std_logic_vector(NUM_REGS-1 downto 0) >>;
    begin
      for i in 0 to NUM_REGS-1 loop
        if v_valid(i) = '1' then
          regs_view(i) <= v_regs(i);
        elsif v_valid(i) = '0' then
          regs_view(i) <= (others => '0');
        else
          regs_view(i) <= (others => 'U');   -- before the first reset
        end if;
      end loop;
      rf_valid_view <= v_valid;
      wait on v_regs, v_valid;
    end process view_proc;
  end generate g_view_sync;

  dut : entity work.cpu_system
    generic map (SIM_LOAD => true, ENABLE_DYNAMIC_PREDICTOR => ENABLE_DYNAMIC_PREDICTOR,
                 USE_SYNC_RF => USE_SYNC_RF, USE_DSP_SHIFT => USE_DSP_SHIFT)
    port map (
      clk      => clk,
      rst      => rst,
      hwint    => hwint,
      in_port  => in_port,
      out_port => out_port,
      preload  => preload,
      pa       => pa,
      pd       => pd
    );

  -- Dynamic build only: a model of the eight counters, trained from the BP
  -- probe (bp_valid, bp_pc, bp_actual) and reset with rst, is compared with
  -- the whole table after every edge. Any change the probe does not explain,
  -- such as training by JMP, CALL, RET, RTI, an interrupt, opcode 1B or a
  -- squashed branch, fails here at once, even on an entry never read again.
  g_bp_mirror : if ENABLE_DYNAMIC_PREDICTOR generate
    bp_mirror_proc : process
      alias dut_table is
        << signal .tb_cpu_program.dut.cpu_frontend_i.g_dynamic.u_bp.table : bp_table_t >>;
      alias m_valid  is << signal .tb_cpu_program.dut.bp_valid  : std_logic >>;
      alias m_actual is << signal .tb_cpu_program.dut.bp_actual : std_logic >>;
      alias m_pc     is << signal .tb_cpu_program.dut.bp_pc     : addr_t >>;
      variable mirror : bp_table_t := (others => "01");
      variable i      : natural;
      variable e      : unsigned(1 downto 0);
      variable edges  : natural := 0;
    begin
      wait until rising_edge(clk);           -- every signal still pre-edge here
      if rst = '1' then
        mirror := (others => "01");
      elsif m_valid = '1' then
        i := to_integer(unsigned(m_pc(2 downto 0)));
        e := unsigned(mirror(i));
        if m_actual = '1' and e /= "11" then
          mirror(i) := std_logic_vector(e + 1);
        elsif m_actual = '0' and e /= "00" then
          mirror(i) := std_logic_vector(e - 1);
        end if;
      end if;
      wait for 1 ns;
      edges := edges + 1;
      for k in 0 to 7 loop
        check(dut_table(k) = mirror(k),
              TEST_NAME & " edge " & integer'image(edges) & ": predictor entry " & integer'image(k) &
              " is " & to_string(dut_table(k)) & ", the BP events give " & to_string(mirror(k)));
      end loop;
    end process bp_mirror_proc;
  end generate g_bp_mirror;

  main_proc : process
    -- External names probing actual internal signals (per docs/phases/02C/interface.md)
    alias p_rf_we          is << signal .tb_cpu_program.dut.cpu_backend_i.rf_we : std_logic >>;
    alias p_wb_rd          is << signal .tb_cpu_program.dut.cpu_backend_i.wb_rd : reg_idx_t >>;
    alias p_wb_data        is << signal .tb_cpu_program.dut.cpu_backend_i.wb_data : word_t >>;
    alias p_ccr            is << signal .tb_cpu_program.dut.cpu_backend_i.ccr : std_logic_vector(2 downto 0) >>;
    alias p_out_we         is << signal .tb_cpu_program.dut.out_we : std_logic >>;
    alias p_raw_out        is << signal .tb_cpu_program.dut.raw_out : word_t >>;
    alias p_fetch_pc       is << signal .tb_cpu_program.dut.cpu_frontend_i.fetch_pc_r : unsigned(ADDR_WIDTH-1 downto 0) >>;
    alias p_sp_addr        is << signal .tb_cpu_program.dut.sp_addr : addr_t >>;
    alias p_halted         is << signal .tb_cpu_program.dut.halted : std_logic >>;
    alias p_issue          is << signal .tb_cpu_program.dut.issue : std_logic >>;
    alias p_id_valid       is << signal .tb_cpu_program.dut.id_valid : std_logic >>;
    alias p_id_header      is << signal .tb_cpu_program.dut.id_header : header_t >>;
    alias p_id_imm         is << signal .tb_cpu_program.dut.id_imm : imm_t >>;
    alias p_id_next_pc     is << signal .tb_cpu_program.dut.id_next_pc : addr_t >>;
    alias p_two_word       is << signal .tb_cpu_program.dut.two_word : std_logic >>;
    alias p_is_swap        is << signal .tb_cpu_program.dut.is_swap : std_logic >>;
    alias p_swap_step      is << signal .tb_cpu_program.dut.swap_step : std_logic >>;
    alias p_load_stall     is << signal .tb_cpu_program.dut.load_stall : std_logic >>;
    alias p_branch_redir   is << signal .tb_cpu_program.dut.branch_redirect : std_logic >>;
    alias p_branch_pc      is << signal .tb_cpu_program.dut.branch_pc : addr_t >>;
    alias p_mem_read       is << signal .tb_cpu_program.dut.mem_read : std_logic >>;
    alias p_mem_write      is << signal .tb_cpu_program.dut.mem_write : std_logic >>;
    alias p_mem_addr       is << signal .tb_cpu_program.dut.mem_addr : addr_t >>;
    alias p_mem_ret        is << signal .tb_cpu_program.dut.mem_ret : std_logic >>;
    alias p_mem_rti        is << signal .tb_cpu_program.dut.mem_rti : std_logic >>;
    alias p_ram_we         is << signal .tb_cpu_program.dut.ram_we : std_logic >>;
    alias p_ram_addr       is << signal .tb_cpu_program.dut.ram_addr : addr_t >>;
    alias p_ram_wdata      is << signal .tb_cpu_program.dut.ram_wdata : word_t >>;
    alias p_ram_q          is << signal .tb_cpu_program.dut.ram_q : word_t >>;
    alias p_fsm_push       is << signal .tb_cpu_program.dut.fsm_push : std_logic >>;
    alias p_restore_rti    is << signal .tb_cpu_program.dut.restore_rti : std_logic >>;
    alias p_wb_rd_val      is << signal .tb_cpu_program.dut.wb_read_valid : std_logic >>;
    alias p_in_isr         is << signal .tb_cpu_program.dut.cpu_frontend_i.in_isr_r : std_logic >>;
    -- Additional frontend internals for exact stolen-port, Word-2 replay & non-issue wait accounting
    alias p_fetch_want     is << signal .tb_cpu_program.dut.cpu_frontend_i.fetch_want_s : std_logic >>;
    alias p_fetch_grant    is << signal .tb_cpu_program.dut.cpu_frontend_i.fetch_grant_s : std_logic >>;
    alias p_fetch_need_w2  is << signal .tb_cpu_program.dut.cpu_frontend_i.fetch_need_w2_s : std_logic >>;
    alias p_fetch_addr     is << signal .tb_cpu_program.dut.cpu_frontend_i.fetch_addr_s : unsigned(ADDR_WIDTH-1 downto 0) >>;
    alias p_id_pc_p1       is << signal .tb_cpu_program.dut.cpu_frontend_i.id_pc_p1_r : unsigned(ADDR_WIDTH-1 downto 0) >>;
    alias p_mem_owner      is << signal .tb_cpu_program.dut.cpu_frontend_i.mem_owner_r : std_logic_vector(1 downto 0) >>;
    alias p_fsm_state      is << signal .tb_cpu_program.dut.cpu_frontend_i.fsm_state_r : std_logic_vector(1 downto 0) >>;
    alias p_pc_reply       is << signal .tb_cpu_program.dut.cpu_frontend_i.pc_reply_s : std_logic >>;
    alias p_mem_return_req is << signal .tb_cpu_program.dut.cpu_frontend_i.mem_return_req_s : std_logic >>;
    alias p_id_is_halt     is << signal .tb_cpu_program.dut.cpu_frontend_i.id_is_halt_s : std_logic >>;
    alias p_id_sw_int      is << signal .tb_cpu_program.dut.cpu_frontend_i.id_sw_int_s : std_logic >>;
    alias p_sw_pending     is << signal .tb_cpu_program.dut.cpu_frontend_i.sw_pending_r : std_logic >>;
    alias p_hw_req         is << signal .tb_cpu_program.dut.cpu_frontend_i.hw_req_s : std_logic >>;
    alias p_kill_ex1       is << signal .tb_cpu_program.dut.cpu_backend_i.kill_ex1 : std_logic >>;
    -- Phase 2D trace probes and generics
    alias p_bp_valid       is << signal .tb_cpu_program.dut.bp_valid  : std_logic >>;
    alias p_bp_pred        is << signal .tb_cpu_program.dut.bp_pred   : std_logic >>;
    alias p_bp_actual      is << signal .tb_cpu_program.dut.bp_actual : std_logic >>;
    alias p_bp_miss        is << signal .tb_cpu_program.dut.bp_miss   : std_logic >>;
    alias p_bp_pc          is << signal .tb_cpu_program.dut.bp_pc     : addr_t >>;
    alias p_id_pred        is << signal .tb_cpu_program.dut.id_pred   : std_logic >>;
    alias p_wb_live        is << signal .tb_cpu_program.dut.cpu_backend_i.wb_live : std_logic >>;
    alias p_push_sw        is << signal .tb_cpu_program.dut.cpu_frontend_i.push_sw_s : std_logic >>;
    alias g_fe_dyn  is << constant .tb_cpu_program.dut.cpu_frontend_i.ENABLE_DYNAMIC_PREDICTOR : boolean >>;
    alias g_be_dyn  is << constant .tb_cpu_program.dut.cpu_backend_i.ENABLE_DYNAMIC_PREDICTOR  : boolean >>;
    alias g_be_sync is << constant .tb_cpu_program.dut.cpu_backend_i.USE_SYNC_RF               : boolean >>;
    alias g_rf_sync is << constant .tb_cpu_program.dut.cpu_backend_i.u_rf.SYNC_READ            : boolean >>;
    alias g_alu_dsp is << constant .tb_cpu_program.dut.cpu_backend_i.u_alu.USE_DSP_SHIFT       : boolean >>;

    -- Image state
    variable img          : image_t;
    variable img_ok       : boolean;
    variable bad_line     : natural;
    variable err_msg      : line;

    -- Stimulus list
    variable stims        : stim_arr_t := (others => EMPTY_STIM);
    variable stim_cnt     : natural := 0;

    -- Expectation state
    variable has_expect           : boolean := false;
    variable expect_directive_cnt : natural := 0;
    variable check_outs           : boolean := false;
    variable exp_outs             : out_exp_arr_t := (others => (others => '0'));
    variable exp_out_cnt          : natural := 0;
    variable check_mems           : boolean := false;
    variable exp_mems             : mem_wr_arr_t := (others => ((others => '0'), (others => '0')));
    variable exp_mem_cnt          : natural := 0;
    variable check_wbs            : boolean := false;
    variable exp_wbs              : wb_exp_arr_t := (others => (0, (others => '0')));
    variable exp_wb_cnt           : natural := 0;
    variable exp_regs             : reg_exp_arr_t := (others => (others => '0'));
    variable exp_reg_en           : reg_chk_arr_t := (others => false);
    variable check_sp             : boolean := false;
    variable exp_sp               : addr_t := x"FFF";
    variable check_ccr            : boolean := false;
    variable exp_ccr              : std_logic_vector(2 downto 0) := "000";
    variable check_pushes         : boolean := false;
    variable exp_pushes           : natural := 0;
    variable check_rtis           : boolean := false;
    variable exp_rtis             : natural := 0;
    variable check_rets           : boolean := false;
    variable exp_rets             : natural := 0;
    variable check_redirs         : boolean := false;
    variable exp_redirs           : natural := 0;
    variable min_redirs           : natural := 0;
    variable req_load_stall       : boolean := false;
    variable req_w2_replay        : boolean := false;
    variable req_w2_replay_at     : boolean := false;
    variable exp_w2_replay_addr   : addr_t  := (others => '0');
    variable exp_w2_replay_imm    : imm_t   := (others => '0');
    variable seen_w2_replay_at    : boolean := false;
    variable req_stolen_port      : boolean := false;
    variable req_stolen_port_at   : boolean := false;
    variable exp_stolen_port_addr : addr_t  := (others => '0');
    variable seen_stolen_port_at  : boolean := false;
    variable exp_fmems            : fmem_arr_t := (others => ((others => '0'), (others => '0')));
    variable exp_fmem_cnt         : natural := 0;
    variable check_final_mem      : boolean := false;
    variable check_flags          : boolean := false;
    variable exp_flags            : flag_exp_arr_t := (others => ((others => '0'), "000"));
    variable exp_flag_cnt         : natural := 0;
    variable obs_flag_cnt         : natural := 0;
    -- TA release: ID to EX1 shadow, IN stream, flag log
    variable in_seq_mode          : boolean := false;
    variable in_cyc_used          : boolean := false;
    variable in_seq_taken         : natural := 0;
    variable ex1_sh_valid         : boolean := false;
    variable ex1_sh_op            : opcode_t := (others => '0');
    variable ex1_sh_pc            : addr_t := (others => '0');
    variable flag_pend            : boolean := false;
    variable flag_pend_pc         : addr_t := (others => '0');
    variable flag_pend_op         : opcode_t := (others => '0');
    variable s_kill_ex1           : std_logic;
    variable in_found             : boolean;

    -- Observed state & counters
    variable obs_regs        : reg_exp_arr_t := (others => (others => '0'));
    variable obs_reg_written : reg_chk_arr_t := (others => false);
    variable obs_ram         : image_t;
    variable obs_out_cnt     : natural := 0;
    variable obs_mem_cnt     : natural := 0;
    variable obs_pushes      : natural := 0;
    variable obs_rtis        : natural := 0;
    variable obs_rets        : natural := 0;
    variable obs_redirs      : natural := 0;
    variable obs_issues      : natural := 0;
    variable obs_load_stalls : natural := 0;
    variable obs_fetch_gaps  : natural := 0;
    variable obs_ctrl_waits  : natural := 0;
    variable obs_drain_waits : natural := 0;
    variable obs_w2_replays  : natural := 0;
    variable obs_stolen_port : natural := 0;
    variable obs_wb_writes   : natural := 0;
    variable obs_halted      : boolean := false;
    variable halt_quiet_done : boolean := false;
    variable quiet_cnt       : natural := 0;
    variable expected_out    : word_t  := (others => '0');
    variable warm_rst_rem    : natural := 0;
    variable isr_cyc_cnt     : natural := 0;
    variable mem_wr_seen_cnt : natural := 0;
    variable wb_load_seen    : natural := 0;
    variable trace_cyc       : natural := 0;

    -- Phase 2D prediction and statistics
    variable obs_cond        : natural := 0;
    variable obs_correct     : natural := 0;
    variable obs_misses      : natural := 0;
    variable obs_cond_taken  : natural := 0;
    variable obs_uncond      : natural := 0;
    variable obs_predicts    : natural := 0;
    variable obs_retired     : natural := 0;
    variable halt_cyc        : integer := -1;
    variable step1_pipe      : std_logic_vector(1 to 4) := (others => '0');  -- SWAP step 1 issued 1..4 edges ago
    variable bp_word         : word_t;
    variable bp_op           : std_logic_vector(4 downto 0);
    variable bp_target       : addr_t;
    variable bp_fall         : addr_t;
    variable want_actual     : std_logic;
    variable s_ccr           : std_logic_vector(2 downto 0);
    variable s_bp_valid      : std_logic;
    variable s_bp_pred       : std_logic;
    variable s_bp_actual     : std_logic;
    variable s_bp_miss       : std_logic;
    variable s_bp_pc         : addr_t;
    variable s_id_pred       : std_logic;
    variable s_wb_live       : std_logic;
    variable s_push_sw       : std_logic;

    -- Strict Word 2 replay state (tied to surviving header + Word 2 address + retry grant)
    variable w2_track_active  : boolean  := false;
    variable w2_track_retried : boolean  := false;
    variable w2_track_hdr     : header_t := (others => '0');
    variable w2_track_addr    : addr_t   := (others => '0');

    -- Pre-edge sampled values
    variable s_out_we         : std_logic;
    variable s_raw_out        : word_t;
    variable s_rf_we          : std_logic;
    variable s_wb_rd          : reg_idx_t;
    variable s_wb_data        : word_t;
    variable s_wb_rd_val      : std_logic;
    variable s_ram_we         : std_logic;
    variable s_ram_addr       : addr_t;
    variable s_ram_wdata      : word_t;
    variable s_fsm_push       : std_logic;
    variable s_restore_rti    : std_logic;
    variable s_mem_ret        : std_logic;
    variable s_mem_rti        : std_logic;
    variable s_mem_read       : std_logic;
    variable s_mem_write      : std_logic;
    variable s_mem_addr       : addr_t;
    variable s_branch_redir   : std_logic;
    variable s_branch_pc      : addr_t;
    variable s_issue          : std_logic;
    variable s_id_valid       : std_logic;
    variable s_id_header      : header_t;
    variable s_id_pc_p1       : addr_t;
    variable s_two_word       : std_logic;
    variable s_is_swap        : std_logic;
    variable s_swap_step      : std_logic;
    variable s_load_stall     : std_logic;
    variable s_id_next_pc     : addr_t;
    variable s_fetch_pc       : addr_t;
    variable s_fetch_addr     : addr_t;
    variable s_fetch_want     : std_logic;
    variable s_fetch_grant    : std_logic;
    variable s_fetch_need_w2  : std_logic;
    variable s_fsm_state      : std_logic_vector(1 downto 0);
    variable s_pc_reply       : std_logic;
    variable s_mem_return_req : std_logic;
    variable s_id_is_halt     : std_logic;
    variable s_id_sw_int      : std_logic;
    variable s_sw_pending     : std_logic;
    variable s_hw_req         : std_logic;
    variable s_sp_addr        : addr_t;
    variable s_halted         : std_logic;
    variable s_rst            : std_logic;
    variable s_in_isr         : std_logic;

    -- File handles
    file f_in    : text;
    file f_trace : text;
    variable f_stat  : file_open_status;
    variable ln      : line;
    variable pos     : integer;
    variable t1, t2, t3 : string(1 to 64);
    variable l1, l2, l3 : natural;
    variable rd_idx  : natural;
    variable hw_next : std_logic;
    variable in_cur  : word_t := (others => '0');

    procedure log_line(msg : in string) is
      variable ol : line;
    begin
      if TRACE_FILE'length > 0 then
        write(ol, msg);
        writeline(f_trace, ol);
      end if;
    end procedure;

    -- Unknown committed values fail a checked run; observe mode logs them.
    procedure meta_check(ok : in boolean; msg : in string) is
    begin
      if not ok then
        if has_expect then
          check(false, msg);
        else
          log_line("UNKNOWN_VALUE " & msg);
          report "tb_cpu_program: " & msg severity warning;
        end if;
      end if;
    end procedure;

    procedure load_stim_file is
      variable s_str : string(1 to 256);
      variable slen  : natural;
      variable rec   : stim_rec_t;
    begin
      if STIM_FILE'length = 0 then
        return;
      end if;
      file_open(f_stat, f_in, STIM_FILE, read_mode);
      check(f_stat = open_ok, "tb_cpu_program: cannot open STIM_FILE '" & STIM_FILE & "'");
      while not endfile(f_in) loop
        readline(f_in, ln);
        slen := ln'length;
        if slen > 0 then
          if ln(ln'high) = CR then slen := slen - 1; end if;
        end if;
        if slen = 0 then next; end if;
        s_str := (others => ' ');
        for i in 1 to slen loop
          if i <= 256 then s_str(i) := ln(ln'low + i - 1); end if;
        end loop;
        pos := 1;
        next_token(s_str(1 to slen), pos, t1, l1);
        if l1 = 0 or t1(1) = '#' or t1(1) = ';' then next; end if;
        next_token(s_str(1 to slen), pos, t2, l2);
        next_token(s_str(1 to slen), pos, t3, l3);

        check(stim_cnt <= stims'high, "tb_cpu_program: STIM_FILE exceeds maximum entries");
        rec := EMPTY_STIM;
        copy_desc(s_str(1 to slen), rec.desc, rec.desc_len);

        if t1(1 to l1) = "IN_SEQ" then
          rec.kind := STIM_IN_SEQ;
          check(l2 > 0, "tb_cpu_program: IN_SEQ needs a hex value");
          rec.arg2 := parse_hex_slv(t2(1 to l2), 32);
        elsif t1(1 to l1) = "IN_CYC" then
          rec.kind := STIM_IN_CYC;
          rec.arg1 := parse_dec_nat(t2(1 to l2));
          rec.arg2 := parse_hex_slv(t3(1 to l3), 32);
        elsif t1(1 to l1) = "HW_CYC" then
          rec.kind := STIM_HW_CYC;
          rec.arg1 := parse_dec_nat(t2(1 to l2));
        elsif t1(1 to l1) = "HW_ON_ISSUE_NEXTPC" then
          rec.kind := STIM_HW_ON_ISSUE_NEXTPC;
          rec.arg1 := to_integer(unsigned(parse_hex_slv(t2(1 to l2), 12)));
        elsif t1(1 to l1) = "HW_ON_SWAP_STEP0" then
          rec.kind := STIM_HW_ON_SWAP_STEP0;
        elsif t1(1 to l1) = "HW_ON_REDIRECT" then
          rec.kind := STIM_HW_ON_REDIRECT;
          if l2 > 0 then
            rec.arg1 := to_integer(unsigned(parse_hex_slv(t2(1 to l2), 12))) + 1;
          else
            rec.arg1 := 0;
          end if;
        elsif t1(1 to l1) = "HW_IN_ISR_DELAY" then
          rec.kind := STIM_HW_IN_ISR_DELAY;
          rec.arg1 := parse_dec_nat(t2(1 to l2));
        elsif t1(1 to l1) = "RST_CYC" then
          rec.kind := STIM_RST_CYC;
          rec.arg1 := parse_dec_nat(t2(1 to l2));
          rec.arg2 := std_logic_vector(to_unsigned(parse_dec_nat(t3(1 to l3)), 32));
        elsif t1(1 to l1) = "RST_ON_MEM_WR" then
          -- arg1 = 1-based store ordinal to cancel with warm reset; arg2 = reset cycles
          rec.kind := STIM_RST_ON_MEM_WR;
          rec.arg1 := parse_dec_nat(t2(1 to l2));
          rec.arg2 := std_logic_vector(to_unsigned(parse_dec_nat(t3(1 to l3)), 32));
        elsif t1(1 to l1) = "RST_ON_WB_LOAD" then
          -- arg1 = 1-based live wb_read_valid ordinal to cancel with warm reset; arg2 = reset cycles
          rec.kind := STIM_RST_ON_WB_LOAD;
          rec.arg1 := parse_dec_nat(t2(1 to l2));
          rec.arg2 := std_logic_vector(to_unsigned(parse_dec_nat(t3(1 to l3)), 32));
        else
          check(false, "tb_cpu_program: unknown STIM directive '" & t1(1 to l1) & "'");
        end if;

        stims(stim_cnt) := rec;
        stim_cnt := stim_cnt + 1;
      end loop;
      file_close(f_in);
    end procedure;

    procedure load_expect_file is
      variable s_str : string(1 to 256);
      variable slen  : natural;
    begin
      if EXPECT_FILE'length = 0 then
        has_expect := false;
        return;
      end if;
      has_expect := true;
      file_open(f_stat, f_in, EXPECT_FILE, read_mode);
      check(f_stat = open_ok, "tb_cpu_program: cannot open EXPECT_FILE '" & EXPECT_FILE & "'");
      while not endfile(f_in) loop
        readline(f_in, ln);
        slen := ln'length;
        if slen > 0 then
          if ln(ln'high) = CR then slen := slen - 1; end if;
        end if;
        if slen = 0 then next; end if;
        s_str := (others => ' ');
        for i in 1 to slen loop
          if i <= 256 then s_str(i) := ln(ln'low + i - 1); end if;
        end loop;
        pos := 1;
        next_token(s_str(1 to slen), pos, t1, l1);
        if l1 = 0 or t1(1) = '#' or t1(1) = ';' then next; end if;
        next_token(s_str(1 to slen), pos, t2, l2);
        next_token(s_str(1 to slen), pos, t3, l3);

        expect_directive_cnt := expect_directive_cnt + 1;

        if t1(1 to l1) = "CHECK_OUTS" then
          check_outs := true;
        elsif t1(1 to l1) = "OUT" then
          check_outs := true;
          check(exp_out_cnt <= exp_outs'high, "tb_cpu_program: too many OUT expectations");
          exp_outs(exp_out_cnt) := parse_hex_slv(t2(1 to l2), 32);
          exp_out_cnt := exp_out_cnt + 1;
        elsif t1(1 to l1) = "CHECK_MEM_WRS" then
          check_mems := true;
        elsif t1(1 to l1) = "MEM_WR" then
          check_mems := true;
          check(exp_mem_cnt <= exp_mems'high, "tb_cpu_program: too many MEM_WR expectations");
          exp_mems(exp_mem_cnt) := (parse_hex_slv(t2(1 to l2), 12), parse_hex_slv(t3(1 to l3), 32));
          exp_mem_cnt := exp_mem_cnt + 1;
        elsif t1(1 to l1) = "CHECK_WBS" then
          check_wbs := true;
        elsif t1(1 to l1) = "WB" then
          check_wbs := true;
          rd_idx := parse_dec_nat(t2(1 to l2));
          check(rd_idx <= 7, "tb_cpu_program: WB register index out of range 0..7");
          check(exp_wb_cnt <= exp_wbs'high, "tb_cpu_program: too many WB expectations");
          exp_wbs(exp_wb_cnt) := (rd_idx, parse_hex_slv(t3(1 to l3), 32));
          exp_wb_cnt := exp_wb_cnt + 1;
        elsif t1(1 to l1) = "REG" then
          rd_idx := parse_dec_nat(t2(1 to l2));
          check(rd_idx <= 7, "tb_cpu_program: REG index out of range 0..7");
          exp_reg_en(rd_idx) := true;
          exp_regs(rd_idx)   := parse_hex_slv(t3(1 to l3), 32);
        elsif t1(1 to l1) = "SP" then
          check_sp := true;
          exp_sp   := parse_hex_slv(t2(1 to l2), 12);
        elsif t1(1 to l1) = "CCR" then
          check_ccr := true;
          exp_ccr   := parse_bin3(t2(1 to l2));
        elsif t1(1 to l1) = "PUSHES" then
          check_pushes := true;
          exp_pushes   := parse_dec_nat(t2(1 to l2));
        elsif t1(1 to l1) = "RTIS" then
          check_rtis := true;
          exp_rtis   := parse_dec_nat(t2(1 to l2));
        elsif t1(1 to l1) = "RETS" then
          check_rets := true;
          exp_rets   := parse_dec_nat(t2(1 to l2));
        elsif t1(1 to l1) = "REDIRECTS" then
          check_redirs := true;
          exp_redirs   := parse_dec_nat(t2(1 to l2));
        elsif t1(1 to l1) = "MIN_REDIRECTS" then
          min_redirs := parse_dec_nat(t2(1 to l2));
        elsif t1(1 to l1) = "REQ_LOAD_STALL" then
          req_load_stall := true;
        elsif t1(1 to l1) = "REQ_W2_REPLAY" then
          req_w2_replay := true;
        elsif t1(1 to l1) = "REQ_W2_REPLAY_AT" then
          req_w2_replay      := true;
          req_w2_replay_at   := true;
          exp_w2_replay_addr := parse_hex_slv(t2(1 to l2), 12);
          exp_w2_replay_imm  := parse_hex_slv(t3(1 to l3), 16);
        elsif t1(1 to l1) = "REQ_STOLEN_PORT" then
          req_stolen_port := true;
        elsif t1(1 to l1) = "REQ_STOLEN_PORT_AT" then
          req_stolen_port      := true;
          req_stolen_port_at   := true;
          exp_stolen_port_addr := parse_hex_slv(t2(1 to l2), 12);
        elsif t1(1 to l1) = "FINAL_MEM" then
          check(exp_fmem_cnt <= exp_fmems'high, "tb_cpu_program: more than 64 FINAL_MEM lines");
          check_final_mem := true;
          exp_fmems(exp_fmem_cnt).addr := parse_hex_slv(t2(1 to l2), 12);
          exp_fmems(exp_fmem_cnt).data := parse_hex_slv(t3(1 to l3), 32);
          exp_fmem_cnt := exp_fmem_cnt + 1;
        elsif t1(1 to l1) = "CHECK_FLAGS" then
          check_flags := true;
        elsif t1(1 to l1) = "FLAGS" then
          check(exp_flag_cnt <= exp_flags'high, "tb_cpu_program: too many FLAGS lines");
          exp_flags(exp_flag_cnt).pc  := parse_hex_slv(t2(1 to l2), 12);
          exp_flags(exp_flag_cnt).ccr := parse_bin3(t3(1 to l3));
          exp_flag_cnt := exp_flag_cnt + 1;
        else
          check(false, "tb_cpu_program: unknown EXPECT directive '" & t1(1 to l1) & "'");
        end if;
      end loop;
      file_close(f_in);

      check(expect_directive_cnt > 0,
            "tb_cpu_program: EXPECT_FILE '" & EXPECT_FILE &
            "' contains zero expectation directives (empty expectation file rejected in checked mode)");
    end procedure;

  begin
    if TRACE_FILE'length > 0 then
      file_open(f_stat, f_trace, TRACE_FILE, write_mode);
      check(f_stat = open_ok, "tb_cpu_program: cannot open TRACE_FILE '" & TRACE_FILE & "'");
    end if;

    -- 0. The profile must have reached every unit that uses a generic.
    check(g_fe_dyn = ENABLE_DYNAMIC_PREDICTOR and g_be_dyn = ENABLE_DYNAMIC_PREDICTOR,
          "PROFILE ERROR: ENABLE_DYNAMIC_PREDICTOR did not reach the frontend and backend");
    check(g_be_sync = USE_SYNC_RF and g_rf_sync = USE_SYNC_RF,
          "PROFILE ERROR: USE_SYNC_RF did not reach the backend and register file");
    check(g_alu_dsp = USE_DSP_SHIFT, "PROFILE ERROR: USE_DSP_SHIFT did not reach the ALU");
    log_line("PROFILE dynamic=" & boolean'image(g_fe_dyn) & " sync_rf=" & boolean'image(g_rf_sync) &
             " dsp_shift=" & boolean'image(g_alu_dsp));

    -- 1. Load & strictly validate 4096-word memory image via shared mem_image_pkg
    read_image(IMAGE_FILE, img, img_ok, bad_line, err_msg);
    if not img_ok then
      if err_msg /= null then
        report "IMAGE ERROR line " & integer'image(bad_line) & ": " & err_msg.all severity error;
      else
        report "IMAGE ERROR line " & integer'image(bad_line) severity error;
      end if;
      check(false, "tb_cpu_program: failed to load valid .mem image '" & IMAGE_FILE & "'");
    end if;
    obs_ram := img;

    -- 2. Load optional stimulus & expectation files
    load_stim_file;
    load_expect_file;
    for i in 0 to stim_cnt-1 loop
      if stims(i).kind = STIM_IN_SEQ then in_seq_mode := true; end if;
      if stims(i).kind = STIM_IN_CYC then in_cyc_used := true; end if;
    end loop;
    check(not (in_seq_mode and in_cyc_used),
          "tb_cpu_program: STIM_FILE mixes IN_SEQ and IN_CYC; use one of them");
    if STIM_FILE'length > 0 and (has_expect or REQUIRE_STIM_FIRED) then
      check(stim_cnt > 0,
            "tb_cpu_program: STIM_FILE '" & STIM_FILE & "' contains zero stimulus directives");
    end if;

    -- 3. Preload all 4096 words while holding rst='1' and hwint='0'
    rst     <= '1';
    hwint   <= '0';
    in_port <= (others => '0');
    preload <= '1';
    for a in 0 to IMAGE_WORDS-1 loop
      pa <= std_logic_vector(to_unsigned(a, ADDR_WIDTH));
      pd <= img(a);
      wait until rising_edge(clk);
    end loop;
    preload <= '0';
    pa      <= (others => '0');
    pd      <= (others => '0');

    -- Two clean reset cycles outside preload (verify reset defaults)
    for r_i in 1 to 2 loop
      wait for 1 ns;
      check(p_ram_we = '0', "reset: ram_we must be 0 under rst");
      check(p_out_we = '0', "reset: out_we must be 0 under rst");
      check(p_rf_we  = '0', "reset: rf_we must be 0 under rst");
      check(p_issue  = '0', "reset: issue must be 0 under rst");
      wait until rising_edge(clk);
      wait for 1 ns;
      check_equal(out_port, x"00000000", "reset: out_port must reset to 0");
    end loop;

    -- Release reset!
    rst <= '0';
    expected_out := (others => '0');
    log_line("START image=" & IMAGE_FILE & " max_cycles=" & integer'image(MAX_CYCLES));

    -- 4. Main active execution loop
    for cyc in 0 to MAX_CYCLES-1 loop
      trace_cyc := cyc;

      -- IN stream: the next unread value stays on IN.port until an IN takes it.
      if in_seq_mode then
        in_cur := (others => '0');
        for i in 0 to stim_cnt-1 loop
          if stims(i).kind = STIM_IN_SEQ and not stims(i).fired then
            in_cur := stims(i).arg2;
            exit;
          end if;
        end loop;
        in_port <= in_cur;
      end if;

      -- Apply cycle-timed IN_CYC and RST_CYC stimuli before edge
      for i in 0 to stim_cnt-1 loop
        if not stims(i).fired then
          if stims(i).kind = STIM_IN_CYC and stims(i).arg1 = cyc then
            in_cur := stims(i).arg2;
            in_port <= in_cur;
            stims(i).fired := true;
            log_line("CYC " & integer'image(cyc) & " STIM_FIRED " & stims(i).desc(1 to stims(i).desc_len));
          elsif stims(i).kind = STIM_RST_CYC and stims(i).arg1 = cyc then
            warm_rst_rem := to_integer(unsigned(stims(i).arg2));
            stims(i).fired := true;
            log_line("CYC " & integer'image(cyc) & " STIM_FIRED " & stims(i).desc(1 to stims(i).desc_len));
          end if;
        end if;
      end loop;

      -- Let registered state settle before checking condition-triggered HW/RST stimuli
      wait for 1 ns;

      -- Check event-triggered warm reset (during live MEM store OR live pending WB load response!)
      if warm_rst_rem = 0 then
        for i in 0 to stim_cnt-1 loop
          if not stims(i).fired and stims(i).kind = STIM_RST_ON_MEM_WR then
            if p_mem_write = '1' and (mem_wr_seen_cnt + 1 = stims(i).arg1) then
              warm_rst_rem := to_integer(unsigned(stims(i).arg2));
              stims(i).fired := true;
              log_line("CYC " & integer'image(cyc) & " STIM_WARM_RST_ON_MEM_WR addr=" &
                       to_hstring(p_ram_addr) & " data=" & to_hstring(p_ram_wdata));
            end if;
          elsif not stims(i).fired and stims(i).kind = STIM_RST_ON_WB_LOAD then
            if p_wb_rd_val = '1' and (wb_load_seen + 1 = stims(i).arg1) then
              warm_rst_rem := to_integer(unsigned(stims(i).arg2));
              stims(i).fired := true;
              log_line("CYC " & integer'image(cyc) & " STIM_WARM_RST_ON_WB_LOAD wb_rd=R" &
                       integer'image(to_integer(unsigned(p_wb_rd))) &
                       " ram_q=" & to_hstring(p_ram_q));
            end if;
          end if;
        end loop;
      end if;

      if warm_rst_rem > 0 then
        rst <= '1';
      else
        rst <= '0';
      end if;

      -- Check cycle-timed & event-triggered 1-cycle HWINT pulse
      hw_next := '0';
      if warm_rst_rem = 0 then
        for i in 0 to stim_cnt-1 loop
          if not stims(i).fired then
            if stims(i).kind = STIM_HW_CYC and stims(i).arg1 = cyc then
              hw_next := '1';
              stims(i).fired := true;
              log_line("CYC " & integer'image(cyc) & " STIM_FIRED " & stims(i).desc(1 to stims(i).desc_len));
            elsif stims(i).kind = STIM_HW_ON_ISSUE_NEXTPC and p_issue = '1' and
                  to_integer(unsigned(p_id_next_pc)) = stims(i).arg1 then
              hw_next := '1';
              stims(i).fired := true;
              log_line("CYC " & integer'image(cyc) & " STIM_FIRED " & stims(i).desc(1 to stims(i).desc_len));
            elsif stims(i).kind = STIM_HW_ON_SWAP_STEP0 and p_issue = '1' and
                  p_is_swap = '1' and p_swap_step = '0' then
              hw_next := '1';
              stims(i).fired := true;
              log_line("CYC " & integer'image(cyc) & " STIM_FIRED " & stims(i).desc(1 to stims(i).desc_len));
            elsif stims(i).kind = STIM_HW_ON_REDIRECT and p_branch_redir = '1' and
                  (stims(i).arg1 = 0 or to_integer(unsigned(p_branch_pc)) = stims(i).arg1 - 1) then
              hw_next := '1';
              stims(i).fired := true;
              log_line("CYC " & integer'image(cyc) & " STIM_FIRED " & stims(i).desc(1 to stims(i).desc_len));
            elsif stims(i).kind = STIM_HW_IN_ISR_DELAY and p_in_isr = '1' and
                  isr_cyc_cnt >= stims(i).arg1 then
              hw_next := '1';
              stims(i).fired := true;
              log_line("CYC " & integer'image(cyc) & " STIM_FIRED " & stims(i).desc(1 to stims(i).desc_len));
            end if;
          end if;
        end loop;
      end if;
      hwint <= hw_next;

      -- Allow combinational propagation of rst/hwint/in_port before pre-edge sampling!
      wait for 2 ns;

      -- Sample pre-edge observables
      s_rst            := rst;
      s_out_we         := p_out_we;
      s_raw_out        := p_raw_out;
      s_rf_we          := p_rf_we;
      s_wb_rd          := p_wb_rd;
      s_wb_data        := p_wb_data;
      s_wb_rd_val      := p_wb_rd_val;
      s_ram_we         := p_ram_we;
      s_ram_addr       := p_ram_addr;
      s_ram_wdata      := p_ram_wdata;
      s_fsm_push       := p_fsm_push;
      s_restore_rti    := p_restore_rti;
      s_mem_ret        := p_mem_ret;
      s_mem_rti        := p_mem_rti;
      s_mem_read       := p_mem_read;
      s_mem_write      := p_mem_write;
      s_mem_addr       := p_mem_addr;
      s_branch_redir   := p_branch_redir;
      s_branch_pc      := p_branch_pc;
      s_issue          := p_issue;
      s_id_valid       := p_id_valid;
      s_id_header      := p_id_header;
      s_id_pc_p1       := std_logic_vector(p_id_pc_p1);
      s_two_word       := p_two_word;
      s_is_swap        := p_is_swap;
      s_swap_step      := p_swap_step;
      s_load_stall     := p_load_stall;
      s_id_next_pc     := p_id_next_pc;
      s_fetch_pc       := std_logic_vector(p_fetch_pc);
      s_fetch_addr     := std_logic_vector(p_fetch_addr);
      s_fetch_want     := p_fetch_want;
      s_fetch_grant    := p_fetch_grant;
      s_fetch_need_w2  := p_fetch_need_w2;
      s_fsm_state      := p_fsm_state;
      s_pc_reply       := p_pc_reply;
      s_mem_return_req := p_mem_return_req;
      s_id_is_halt     := p_id_is_halt;
      s_id_sw_int      := p_id_sw_int;
      s_sw_pending     := p_sw_pending;
      s_hw_req         := p_hw_req;
      s_sp_addr        := p_sp_addr;
      s_halted         := p_halted;
      s_in_isr         := p_in_isr;
      s_ccr            := p_ccr;
      s_bp_valid       := p_bp_valid;
      s_bp_pred        := p_bp_pred;
      s_bp_actual      := p_bp_actual;
      s_bp_miss        := p_bp_miss;
      s_bp_pc          := p_bp_pc;
      s_id_pred        := p_id_pred;
      s_wb_live        := p_wb_live;
      s_push_sw        := p_push_sw;
      s_kill_ex1       := p_kill_ex1;

      -- The CCR after the EX1 edge of the previous flag writer.
      if flag_pend then
        flag_pend := false;
        log_line("CYC " & integer'image(cyc) & " FLAGS pc=" & to_hstring(flag_pend_pc) &
                 " op=" & to_hstring(flag_pend_op) & " ccr=" & to_string(s_ccr));
        meta_check(not has_meta(s_ccr), TEST_NAME & " cyc=" & integer'image(cyc) &
              ": CCR holds an unknown value " & to_string(s_ccr) & " after pc=" & to_hstring(flag_pend_pc));
        if check_flags then
          if obs_flag_cnt >= exp_flag_cnt then
            check(false, TEST_NAME & " cyc=" & integer'image(cyc) & ": unexpected extra flag write #" &
                  integer'image(obs_flag_cnt) & " at pc=" & to_hstring(flag_pend_pc) &
                  " (expected " & integer'image(exp_flag_cnt) & " total)");
          else
            check(flag_pend_pc = exp_flags(obs_flag_cnt).pc and s_ccr = exp_flags(obs_flag_cnt).ccr,
                  TEST_NAME & " cyc=" & integer'image(cyc) & " flag write #" & integer'image(obs_flag_cnt) &
                  " mismatch: got pc=" & to_hstring(flag_pend_pc) & " CNZ=" & to_string(s_ccr) &
                  ", expected pc=" & to_hstring(exp_flags(obs_flag_cnt).pc) &
                  " CNZ=" & to_string(exp_flags(obs_flag_cnt).ccr));
          end if;
        end if;
        obs_flag_cnt := obs_flag_cnt + 1;
      end if;

      if s_in_isr = '1' and s_rst = '0' then
        isr_cyc_cnt := isr_cyc_cnt + 1;
      else
        isr_cyc_cnt := 0;
      end if;

      -- Pre-edge checks & event logging
      if s_rst = '1' then
        check(s_ram_we    = '0', "CYC " & integer'image(cyc) & ": warm reset must suppress ram_we");
        check(s_out_we    = '0', "CYC " & integer'image(cyc) & ": warm reset must suppress out_we");
        check(s_rf_we     = '0', "CYC " & integer'image(cyc) & ": warm reset must suppress rf_we");
        check(s_wb_rd_val = '0', "CYC " & integer'image(cyc) & ": warm reset must suppress wb_read_valid");
        check(s_issue     = '0', "CYC " & integer'image(cyc) & ": warm reset must suppress issue");
        -- Reset per-boot halt bookkeeping and stale Word 2 replay tracker on legal warm reset
        obs_halted       := false;
        halt_quiet_done  := false;
        quiet_cnt        := 0;
        w2_track_active  := false;
        w2_track_retried := false;
        -- Reset clears R0-R7: the record of committed register values starts
        -- over at zero (defined values, compared with the register file below).
        obs_regs         := (others => (others => '0'));
        obs_reg_written  := (others => true);
        log_line("CYC " & integer'image(cyc) & " WARM_RST");
      else
        if s_wb_rd_val = '1' then
          wb_load_seen := wb_load_seen + 1;
        end if;

        -- Quiet-period checks after halt
        if s_halted = '1' then
          check(s_ram_we   = '0', "CYC " & integer'image(cyc) & ": halted must not write RAM");
          check(s_out_we   = '0', "CYC " & integer'image(cyc) & ": halted must not strobe OUT");
          check(s_rf_we    = '0', "CYC " & integer'image(cyc) & ": halted must not write RF");
          check(s_issue    = '0', "CYC " & integer'image(cyc) & ": halted must not issue");
          check(s_fsm_push = '0', "CYC " & integer'image(cyc) & ": halted must not push");
        end if;

        -- Clear stale Word 2 tracking on squash, return, PC reply, interrupt push, invalid ID, or different instruction
        if s_branch_redir = '1' or s_pc_reply = '1' or s_mem_return_req = '1' or
           s_fsm_push = '1' or s_id_valid = '0' then
          w2_track_active  := false;
          w2_track_retried := false;
        elsif w2_track_active and (s_id_header /= w2_track_hdr or s_id_pc_p1 /= w2_track_addr) then
          w2_track_active  := false;
          w2_track_retried := false;
        end if;

        -- Track genuine stolen fetch port: active fetch demand denied by competing data request
        if s_halted = '0' and s_fetch_want = '1' and s_fetch_grant = '0' and
           (s_mem_read = '1' or s_mem_write = '1') then
          obs_stolen_port := obs_stolen_port + 1;
          log_line("CYC " & integer'image(cyc) & " STOLEN_PORT ram_addr=" & to_hstring(s_ram_addr) &
                   " fetch_addr=" & to_hstring(s_fetch_addr) &
                   " mem_rd=" & std_logic'image(s_mem_read) &
                   " mem_wr=" & std_logic'image(s_mem_write));
          if req_stolen_port_at and s_ram_addr = exp_stolen_port_addr then
            seen_stolen_port_at := true;
          end if;
        end if;

        -- Track Word 2 lost/deferred wait and actual RAM fetch retry on the same surviving header/address
        if s_halted = '0' and s_fetch_need_w2 = '1' and
           s_branch_redir = '0' and s_pc_reply = '0' and s_mem_return_req = '0' and s_fsm_push = '0' then
          if not w2_track_active then
            w2_track_active  := true;
            w2_track_retried := false;
            w2_track_hdr     := s_id_header;
            w2_track_addr    := s_id_pc_p1;
          end if;
          if s_fetch_grant = '1' and s_ram_addr = w2_track_addr then
            w2_track_retried := true;
          end if;
        end if;

        -- Track issue vs. cleanly partitioned non-issue cycles (ctrl waits, drain/halt waits, load stalls, pure fetch gaps)
        if s_issue = '1' then
          obs_issues := obs_issues + 1;
          if s_two_word = '1' and w2_track_active and w2_track_retried and
             s_id_header = w2_track_hdr and s_id_pc_p1 = w2_track_addr then
            check_equal(p_id_imm, obs_ram(to_integer(unsigned(w2_track_addr)))(15 downto 0),
                        TEST_NAME & " cyc=" & integer'image(cyc) &
                        ": Word 2 replay immediate mismatch at w2_addr=" & to_hstring(w2_track_addr));
            obs_w2_replays := obs_w2_replays + 1;
            log_line("CYC " & integer'image(cyc) & " W2_REPLAY w2_addr=" & to_hstring(w2_track_addr) &
                     " imm=" & to_hstring(p_id_imm));
            if req_w2_replay_at and w2_track_addr = exp_w2_replay_addr and p_id_imm = exp_w2_replay_imm then
              seen_w2_replay_at := true;
            end if;
          end if;
          w2_track_active  := false;
          w2_track_retried := false;
          log_line("CYC " & integer'image(cyc) & " ISSUE next_pc=" & to_hstring(s_id_next_pc) &
                   " hdr=" & to_string(s_id_header) & " imm=" & to_hstring(p_id_imm) &
                   " step=" & std_logic'image(s_swap_step) & " fetch_pc=" & to_hstring(s_fetch_pc));
        elsif s_halted = '0' then
          if s_fsm_state = "01" or s_pc_reply = '1' or s_mem_return_req = '1' or s_branch_redir = '1' then
            obs_ctrl_waits := obs_ctrl_waits + 1;
          elsif s_fsm_push = '1' or s_sw_pending = '1' or s_id_is_halt = '1' or
                s_id_sw_int = '1' or (s_hw_req = '1' and s_id_valid = '0') then
            obs_drain_waits := obs_drain_waits + 1;
          elsif s_id_valid = '1' and s_load_stall = '1' then
            obs_load_stalls := obs_load_stalls + 1;
          else
            obs_fetch_gaps := obs_fetch_gaps + 1;
          end if;
        end if;

        -- RF writeback event (exact ordered (rd, data) verification when CHECK_WBS enabled!)
        if s_rf_we = '1' then
          meta_check(not has_meta(s_wb_data) and not has_meta(s_wb_rd),
                TEST_NAME & " cyc=" & integer'image(cyc) & ": register write of an unknown value R" &
                to_hstring(s_wb_rd) & "=" & to_hstring(s_wb_data));
          rd_idx := to_integer(unsigned(s_wb_rd));
          obs_regs(rd_idx)        := s_wb_data;
          obs_reg_written(rd_idx) := true;
          log_line("CYC " & integer'image(cyc) & " WB R" & integer'image(rd_idx) &
                   "=" & to_hstring(s_wb_data));
          if check_wbs then
            if obs_wb_writes >= exp_wb_cnt then
              check(false,
                    TEST_NAME & " cyc=" & integer'image(cyc) & " fetch_pc=" & to_hstring(s_fetch_pc) &
                    ": unexpected extra WB #" & integer'image(obs_wb_writes) &
                    " R" & integer'image(rd_idx) & "=" & to_hstring(s_wb_data) &
                    " (expected " & integer'image(exp_wb_cnt) & " total)");
            else
              check(rd_idx = exp_wbs(obs_wb_writes).rd and s_wb_data = exp_wbs(obs_wb_writes).data,
                    TEST_NAME & " cyc=" & integer'image(cyc) & " WB #" & integer'image(obs_wb_writes) &
                    " mismatch: got R" & integer'image(rd_idx) & "=" & to_hstring(s_wb_data) &
                    ", expected R" & integer'image(exp_wbs(obs_wb_writes).rd) & "=" &
                    to_hstring(exp_wbs(obs_wb_writes).data));
            end if;
          end if;
          obs_wb_writes := obs_wb_writes + 1;
        end if;

        -- OUT strobe event (check order & value immediately!)
        if s_out_we = '1' then
          meta_check(not has_meta(s_raw_out), TEST_NAME & " cyc=" & integer'image(cyc) &
                ": OUT of an unknown value " & to_hstring(s_raw_out));
          log_line("CYC " & integer'image(cyc) & " OUT val=" & to_hstring(s_raw_out) &
                   " idx=" & integer'image(obs_out_cnt) & " fetch_pc=" & to_hstring(s_fetch_pc));
          if check_outs then
            check(obs_out_cnt < exp_out_cnt,
                  TEST_NAME & " cyc=" & integer'image(cyc) & " fetch_pc=" & to_hstring(s_fetch_pc) &
                  ": unexpected extra OUT=" & to_hstring(s_raw_out) &
                  " (expected " & integer'image(exp_out_cnt) & " total)");
            if obs_out_cnt < exp_out_cnt then
              check_equal(s_raw_out, exp_outs(obs_out_cnt),
                          TEST_NAME & " cyc=" & integer'image(cyc) & " OUT #" & integer'image(obs_out_cnt));
            end if;
          end if;
          obs_out_cnt := obs_out_cnt + 1;
        end if;

        -- RAM write event (check EVERY live RAM write against expected list!)
        if s_ram_we = '1' then
          meta_check(not has_meta(s_ram_wdata) and not has_meta(s_ram_addr),
                TEST_NAME & " cyc=" & integer'image(cyc) & ": RAM write of an unknown value M[" &
                to_hstring(s_ram_addr) & "]=" & to_hstring(s_ram_wdata));
          mem_wr_seen_cnt := mem_wr_seen_cnt + 1;
          obs_ram(to_integer(unsigned(s_ram_addr))) := s_ram_wdata;
          log_line("CYC " & integer'image(cyc) & " MEM_WR addr=" & to_hstring(s_ram_addr) &
                   " data=" & to_hstring(s_ram_wdata) & " push=" & std_logic'image(s_fsm_push));
          if check_mems then
            check(obs_mem_cnt < exp_mem_cnt,
                  TEST_NAME & " cyc=" & integer'image(cyc) & " fetch_pc=" & to_hstring(s_fetch_pc) &
                  ": unexpected extra MEM_WR addr=" & to_hstring(s_ram_addr) &
                  " data=" & to_hstring(s_ram_wdata) &
                  " (expected " & integer'image(exp_mem_cnt) & " total)");
            if obs_mem_cnt < exp_mem_cnt then
              check_equal(s_ram_addr, exp_mems(obs_mem_cnt).addr,
                          TEST_NAME & " cyc=" & integer'image(cyc) & " MEM_WR #" & integer'image(obs_mem_cnt) & " addr");
              check_equal(s_ram_wdata, exp_mems(obs_mem_cnt).data,
                          TEST_NAME & " cyc=" & integer'image(cyc) & " MEM_WR #" & integer'image(obs_mem_cnt) & " data");
            end if;
          end if;
          obs_mem_cnt := obs_mem_cnt + 1;
        end if;

        if s_fsm_push = '1' then
          obs_pushes := obs_pushes + 1;
          log_line("CYC " & integer'image(cyc) & " FSM_PUSH sp=" & to_hstring(s_sp_addr) &
                   " pc=" & to_hstring(s_ram_wdata(11 downto 0)));
        end if;
        if s_restore_rti = '1' then
          obs_rtis := obs_rtis + 1;
          log_line("CYC " & integer'image(cyc) & " RESTORE_RTI");
        end if;
        if s_mem_ret = '1' then
          obs_rets := obs_rets + 1;
          log_line("CYC " & integer'image(cyc) & " MEM_RET addr=" & to_hstring(s_mem_addr));
        end if;
        if s_branch_redir = '1' then
          obs_redirs := obs_redirs + 1;
          log_line("CYC " & integer'image(cyc) & " REDIRECT target=" & to_hstring(s_branch_pc));
        end if;

        -- Phase 2D: a taken prediction issues with its branch and steers this fetch to T.
        if s_id_pred = '1' then
          check(ENABLE_DYNAMIC_PREDICTOR, TEST_NAME & " cyc=" & integer'image(cyc) & ": prediction in a static build");
          check(s_issue = '1' and s_two_word = '1',
                TEST_NAME & " cyc=" & integer'image(cyc) & ": prediction without the issue of a two-word header");
          check(s_fetch_addr = p_ram_q(11 downto 0),
                TEST_NAME & " cyc=" & integer'image(cyc) & ": predicted taken but fetch_addr=" &
                to_hstring(s_fetch_addr) & " is not T=" & to_hstring(p_ram_q(11 downto 0)));
          check(s_fetch_grant = '0' or s_ram_addr = p_ram_q(11 downto 0),
                TEST_NAME & " cyc=" & integer'image(cyc) & ": granted fetch did not request T");
          obs_predicts := obs_predicts + 1;
          log_line("CYC " & integer'image(cyc) & " PREDICT pc=" &
                   to_hstring(std_logic_vector(unsigned(s_id_next_pc) - 2)) &
                   " target=" & to_hstring(p_ram_q(11 downto 0)) & " grant=" & std_logic'image(s_fetch_grant) &
                   " ram_addr=" & to_hstring(s_ram_addr));
        end if;

        -- Phase 2D: the live conditional branch in EX2, checked against the image and the CCR.
        if s_bp_valid = '1' then
          bp_word   := obs_ram(to_integer(unsigned(s_bp_pc)));
          bp_op     := bp_word(31 downto 27);
          bp_target := obs_ram(to_integer(unsigned(s_bp_pc) + 1) mod 4096)(11 downto 0);
          bp_fall   := std_logic_vector(unsigned(s_bp_pc) + 2);
          check(bp_op = OPC_JZ or bp_op = OPC_JN or bp_op = OPC_JC,
                TEST_NAME & " cyc=" & integer'image(cyc) & ": BP event at pc=" & to_hstring(s_bp_pc) &
                " whose word " & to_hstring(bp_word) & " is not JZ/JN/JC");
          if bp_op = OPC_JZ then    want_actual := s_ccr(0);
          elsif bp_op = OPC_JN then want_actual := s_ccr(1);
          else                      want_actual := s_ccr(2);
          end if;
          check(s_bp_actual = want_actual,
                TEST_NAME & " cyc=" & integer'image(cyc) & ": BP outcome does not follow the CCR at pc=" &
                to_hstring(s_bp_pc));
          check(ENABLE_DYNAMIC_PREDICTOR or s_bp_pred = '0',
                TEST_NAME & " cyc=" & integer'image(cyc) & ": static build predicted taken");
          check(s_bp_miss = (s_bp_pred xor s_bp_actual) and s_branch_redir = s_bp_miss,
                TEST_NAME & " cyc=" & integer'image(cyc) & ": redirect is not exactly the miss at pc=" &
                to_hstring(s_bp_pc));
          if s_branch_redir = '1' and s_bp_actual = '1' then
            check_equal(s_branch_pc, bp_target, TEST_NAME & " cyc=" & integer'image(cyc) & ": taken miss target");
          elsif s_branch_redir = '1' then
            check_equal(s_branch_pc, bp_fall, TEST_NAME & " cyc=" & integer'image(cyc) & ": not-taken miss target");
          end if;
          obs_cond := obs_cond + 1;
          if s_bp_actual = '1' then obs_cond_taken := obs_cond_taken + 1; end if;
          if s_bp_miss = '1' then obs_misses := obs_misses + 1; else obs_correct := obs_correct + 1; end if;
          log_line("CYC " & integer'image(cyc) & " BP pc=" & to_hstring(s_bp_pc) &
                   " pred=" & std_logic'image(s_bp_pred) & " actual=" & std_logic'image(s_bp_actual) &
                   " miss=" & std_logic'image(s_bp_miss));
        elsif s_branch_redir = '1' then
          obs_uncond := obs_uncond + 1;
        end if;

        -- Retirement: each WB slot, except the second step of a SWAP.
        if s_wb_live = '1' and step1_pipe(4) = '0' then
          obs_retired := obs_retired + 1;
        end if;
        if s_fsm_push = '1' and s_push_sw = '1' then
          obs_retired := obs_retired + 1;      -- a software INT never issues
        end if;
      end if;
      if s_rst = '1' then
        step1_pipe := (others => '0');
      else
        step1_pipe := (s_issue and s_is_swap and s_swap_step) & step1_pipe(1 to 3);
      end if;

      -- The instruction in EX1 leaves it at this edge unless killed or reset.
      if ex1_sh_valid and s_rst = '0' and s_kill_ex1 = '0' then
        if writes_flags(ex1_sh_op) then
          flag_pend    := true;
          flag_pend_pc := ex1_sh_pc;
          flag_pend_op := ex1_sh_op;
        end if;
        if ex1_sh_op = OPC_IN and in_seq_mode then
          in_found := false;
          for i in 0 to stim_cnt-1 loop
            if stims(i).kind = STIM_IN_SEQ and not stims(i).fired then
              check(in_port = stims(i).arg2, TEST_NAME & " cyc=" & integer'image(cyc) &
                    ": IN.port does not hold the next stream value");
              stims(i).fired := true;
              in_found := true;
              log_line("CYC " & integer'image(cyc) & " IN_TAKEN pc=" & to_hstring(ex1_sh_pc) &
                       " val=" & to_hstring(stims(i).arg2) & " n=" & integer'image(in_seq_taken));
              exit;
            end if;
          end loop;
          check(in_found, TEST_NAME & " cyc=" & integer'image(cyc) & ": IN at pc=" &
                to_hstring(ex1_sh_pc) & " has no input value left in the IN_SEQ stream");
          in_seq_taken := in_seq_taken + 1;
        end if;
      end if;
      -- What enters EX1 at this edge.
      if s_rst = '0' and s_issue = '1' then
        ex1_sh_valid := true;
        ex1_sh_op    := s_id_header(HDR_OPCODE_HI downto HDR_OPCODE_LO);
        if s_two_word = '1' then
          ex1_sh_pc := std_logic_vector(unsigned(s_id_next_pc) - 2);
        else
          ex1_sh_pc := std_logic_vector(unsigned(s_id_next_pc) - 1);
        end if;
      else
        ex1_sh_valid := false;
      end if;

      -- Advance clock edge and check post-edge registered OUT retention!
      wait until rising_edge(clk);
      wait for 1 ns;

      if s_rst = '1' then
        expected_out := (others => '0');
        check_equal(out_port, expected_out,
                    TEST_NAME & " cyc=" & integer'image(cyc) & ": out_port must clear to 0 on reset");
        if warm_rst_rem > 0 then
          warm_rst_rem := warm_rst_rem - 1;
        end if;
      else
        if s_out_we = '1' then
          expected_out := s_raw_out;
        end if;
        check_equal(out_port, expected_out,
                    TEST_NAME & " cyc=" & integer'image(cyc) & ": held out_port mismatch");

        -- Track halt, consecutive post-halt quiet window, and illegal halt drops without reset
        if p_halted = '1' then
          if not obs_halted then
            obs_halted := true;
            quiet_cnt  := 0;
            halt_cyc   := cyc + 1;
            obs_retired := obs_retired + 1;    -- the HLT itself
            log_line("CYC " & integer'image(cyc) & " HALTED sp=" & to_hstring(p_sp_addr) &
                     " ccr=" & to_string(p_ccr) & " out_port=" & to_hstring(out_port));
          else
            -- Pre-edge s_halted was already '1' (all quiet checks ran) and stayed halted post-edge
            quiet_cnt := quiet_cnt + 1;
          end if;
          if quiet_cnt >= QUIET_AFTER_HALT then
            halt_quiet_done := true;
            if STOP_ON_HALT then
              exit;
            end if;
          end if;
        else
          if obs_halted then
            check(false, TEST_NAME & " cyc=" & integer'image(cyc) &
                  ": halted dropped to '0' without reset");
          end if;
          quiet_cnt := 0;
        end if;
      end if;
    end loop;

    -- 5. Summary & terminal expectation checks
    log_line("SUMMARY cycles=" & integer'image(trace_cyc + 1) &
             " halted=" & boolean'image(obs_halted) &
             " quiet_cycles=" & integer'image(quiet_cnt) &
             " issues=" & integer'image(obs_issues) &
             " wb_wr=" & integer'image(obs_wb_writes) &
             " outs=" & integer'image(obs_out_cnt) &
             " mem_wrs=" & integer'image(obs_mem_cnt) &
             " redirs=" & integer'image(obs_redirs) &
             " pushes=" & integer'image(obs_pushes) &
             " rtis=" & integer'image(obs_rtis) &
             " rets=" & integer'image(obs_rets) &
             " load_stalls=" & integer'image(obs_load_stalls) &
             " fetch_gaps=" & integer'image(obs_fetch_gaps) &
             " ctrl_waits=" & integer'image(obs_ctrl_waits) &
             " drain_waits=" & integer'image(obs_drain_waits) &
             " w2_replays=" & integer'image(obs_w2_replays) &
             " stolen_port=" & integer'image(obs_stolen_port) &
             " sp=" & to_hstring(p_sp_addr) &
             " ccr=" & to_string(p_ccr) &
             " out_port=" & to_hstring(out_port) &
             " halt_cycles=" & integer'image(halt_cyc) &
             " retired=" & integer'image(obs_retired) &
             " cond=" & integer'image(obs_cond) &
             " correct=" & integer'image(obs_correct) &
             " misses=" & integer'image(obs_misses) &
             " cond_taken=" & integer'image(obs_cond_taken) &
             " uncond_redirs=" & integer'image(obs_uncond) &
             " predicts=" & integer'image(obs_predicts) &
             " in_taken=" & integer'image(in_seq_taken) &
             " flag_writes=" & integer'image(obs_flag_cnt));

    -- Log any unfired stimuli before closing trace file so diagnostics are always flushed
    if STIM_FILE'length > 0 then
      for i in 0 to stim_cnt-1 loop
        if not stims(i).fired then
          log_line("UNFIRED_STIM " & stims(i).desc(1 to stims(i).desc_len));
        end if;
      end loop;
    end if;

    if TRACE_FILE'length > 0 then
      file_close(f_trace);
    end if;

    -- Fail checked/required runs if any requested stimulus never occurred
    if STIM_FILE'length > 0 and (has_expect or REQUIRE_STIM_FIRED) then
      for i in 0 to stim_cnt-1 loop
        if not stims(i).fired then
          check(false, TEST_NAME & ": required stimulus never fired: '" &
                stims(i).desc(1 to stims(i).desc_len) & "'");
        end if;
      end loop;
    end if;

    report TEST_NAME & ": cycles=" & integer'image(trace_cyc + 1) &
           " halted=" & boolean'image(obs_halted) &
           " quiet=" & integer'image(quiet_cnt) &
           " issues=" & integer'image(obs_issues) &
           " wb_wr=" & integer'image(obs_wb_writes) &
           " outs=" & integer'image(obs_out_cnt) &
           " mem_wrs=" & integer'image(obs_mem_cnt) &
           " load_stalls=" & integer'image(obs_load_stalls) &
           " fetch_gaps=" & integer'image(obs_fetch_gaps) &
           " ctrl_waits=" & integer'image(obs_ctrl_waits) &
           " drain_waits=" & integer'image(obs_drain_waits) &
           " w2_replays=" & integer'image(obs_w2_replays) &
           " stolen_port=" & integer'image(obs_stolen_port) &
           " sp=" & to_hstring(p_sp_addr) &
           " ccr=" & to_string(p_ccr) &
           " out_port=" & to_hstring(out_port)
      severity note;

    if REQUIRE_HALT then
      check(obs_halted, TEST_NAME & ": TIMEOUT - processor did not halt within " &
            integer'image(MAX_CYCLES) & " cycles");
      if obs_halted then
        check(halt_quiet_done and quiet_cnt >= QUIET_AFTER_HALT,
              TEST_NAME & ": INCOMPLETE HALT QUIET WINDOW - observed " &
              integer'image(quiet_cnt) & " consecutive quiet cycles after halt, required " &
              integer'image(QUIET_AFTER_HALT) & " within MAX_CYCLES=" & integer'image(MAX_CYCLES));
      end if;
    elsif has_expect and obs_halted then
      check(halt_quiet_done and quiet_cnt >= QUIET_AFTER_HALT,
            TEST_NAME & ": INCOMPLETE HALT QUIET WINDOW - observed " &
            integer'image(quiet_cnt) & " consecutive quiet cycles after halt, required " &
            integer'image(QUIET_AFTER_HALT));
    end if;

    if has_expect then
      if check_wbs then
        check_equal(obs_wb_writes, exp_wb_cnt, TEST_NAME & ": total WB count mismatch");
      end if;
      if check_outs then
        check_equal(obs_out_cnt, exp_out_cnt, TEST_NAME & ": total OUT count mismatch");
      end if;
      if check_mems then
        check_equal(obs_mem_cnt, exp_mem_cnt, TEST_NAME & ": total MEM_WR count mismatch");
      end if;
      for r in 0 to 7 loop
        if exp_reg_en(r) then
          check(obs_reg_written(r), TEST_NAME & ": expected R" & integer'image(r) & " was never written");
          check_equal(obs_regs(r), exp_regs(r), TEST_NAME & ": final R" & integer'image(r) & " mismatch");
        end if;
      end loop;
      -- The register file itself must hold what was committed since the last
      -- reset, and 0 in a register not written since then.
      for r in 0 to 7 loop
        check_equal(regs_view(r), obs_regs(r), TEST_NAME & ": register file R" & integer'image(r) &
                    " differs from the committed writes");
      end loop;
      if check_sp then
        check_equal(p_sp_addr, exp_sp, TEST_NAME & ": final SP mismatch");
      end if;
      if check_ccr then
        check_equal(p_ccr, exp_ccr, TEST_NAME & ": final CCR (CNZ) mismatch");
      end if;
      if check_pushes then
        check_equal(obs_pushes, exp_pushes, TEST_NAME & ": FSM push count mismatch");
      end if;
      if check_rtis then
        check_equal(obs_rtis, exp_rtis, TEST_NAME & ": RTI restore count mismatch");
      end if;
      if check_rets then
        check_equal(obs_rets, exp_rets, TEST_NAME & ": RET count mismatch");
      end if;
      -- A static build redirects for every taken branch. A dynamic one is held to
      -- the same count of unconditional redirects plus conditionals resolved taken.
      check_equal(obs_redirs, obs_uncond + obs_misses, TEST_NAME & ": redirects other than misses and jumps");
      if check_redirs then
        if ENABLE_DYNAMIC_PREDICTOR then
          check_equal(obs_uncond + obs_cond_taken, exp_redirs,
                      TEST_NAME & ": redirect count mismatch (jumps + conditionals taken)");
        else
          check_equal(obs_redirs, exp_redirs, TEST_NAME & ": redirect count mismatch");
        end if;
      end if;
      if min_redirs > 0 then
        check(obs_uncond + obs_cond_taken >= min_redirs, TEST_NAME & ": redirect count below minimum");
      end if;
      if req_load_stall then
        check(obs_load_stalls > 0, TEST_NAME & ": expected load_stall > 0");
      end if;
      if req_w2_replay then
        check(obs_w2_replays > 0, TEST_NAME & ": expected Word 2 replay > 0");
      end if;
      if req_w2_replay_at then
        check(seen_w2_replay_at,
              TEST_NAME & ": expected Word 2 replay at w2_addr=" & to_hstring(exp_w2_replay_addr) &
              " with imm=" & to_hstring(exp_w2_replay_imm) & " was not observed");
      end if;
      if req_stolen_port then
        check(obs_stolen_port > 0, TEST_NAME & ": expected stolen fetch port > 0");
      end if;
      if req_stolen_port_at then
        check(seen_stolen_port_at,
              TEST_NAME & ": expected stolen fetch port by data access at ram_addr=" &
              to_hstring(exp_stolen_port_addr) & " was not observed");
      end if;
      if check_final_mem then
        for i in 0 to exp_fmem_cnt-1 loop
          check_equal(obs_ram(to_integer(unsigned(exp_fmems(i).addr))), exp_fmems(i).data,
                      TEST_NAME & ": final RAM[" & to_hstring(exp_fmems(i).addr) & "] mismatch");
        end loop;
      end if;
      if check_flags then
        check_equal(obs_flag_cnt, exp_flag_cnt, TEST_NAME & ": total flag-write count mismatch");
      end if;
    end if;

    sim_done <= true;
    tb_pass(TEST_NAME);
    wait;
  end process main_proc;

end architecture sim;
