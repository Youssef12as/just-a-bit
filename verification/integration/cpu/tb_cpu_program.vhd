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
    TEST_NAME        : string   := "tb_cpu_program";
    IMAGE_FILE       : string   := "program.mem";
    STIM_FILE        : string   := "";
    EXPECT_FILE      : string   := "";
    TRACE_FILE       : string   := "cpu_events.log";
    MAX_CYCLES       : positive := 600;
    QUIET_AFTER_HALT : natural  := 12;
    REQUIRE_HALT     : boolean  := true;
    STOP_ON_HALT     : boolean  := true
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

  -- Stimulus types
  type stim_kind_t is (
    STIM_NONE,
    STIM_IN_CYC,
    STIM_HW_CYC,
    STIM_HW_ON_ISSUE_NEXTPC,
    STIM_HW_ON_SWAP_STEP0,
    STIM_HW_ON_REDIRECT,
    STIM_HW_IN_ISR_DELAY,
    STIM_RST_CYC,
    STIM_RST_ON_MEM_WR
  );
  type stim_rec_t is record
    kind  : stim_kind_t;
    arg1  : natural;
    arg2  : word_t;
    fired : boolean;
  end record;
  type stim_arr_t is array (0 to 63) of stim_rec_t;

  -- Expected event types
  type out_exp_arr_t is array (0 to 255) of word_t;
  type mem_wr_rec_t is record
    addr : addr_t;
    data : word_t;
  end record;
  type mem_wr_arr_t is array (0 to 255) of mem_wr_rec_t;
  type reg_exp_arr_t is array (0 to 7) of word_t;
  type reg_chk_arr_t is array (0 to 7) of boolean;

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

begin

  clk <= not clk after CLK_PERIOD / 2 when not sim_done else '0';

  dut : entity work.cpu_system
    generic map (SIM_LOAD => true)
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

  main_proc : process
    -- External names probing actual internal signals (per docs/phases/02C/interface.md)
    alias p_rf_we        is << signal .tb_cpu_program.dut.cpu_backend_i.rf_we : std_logic >>;
    alias p_wb_rd        is << signal .tb_cpu_program.dut.cpu_backend_i.wb_rd : reg_idx_t >>;
    alias p_wb_data      is << signal .tb_cpu_program.dut.cpu_backend_i.wb_data : word_t >>;
    alias p_ccr          is << signal .tb_cpu_program.dut.cpu_backend_i.ccr : std_logic_vector(2 downto 0) >>;
    alias p_out_we       is << signal .tb_cpu_program.dut.out_we : std_logic >>;
    alias p_raw_out      is << signal .tb_cpu_program.dut.raw_out : word_t >>;
    alias p_fetch_pc     is << signal .tb_cpu_program.dut.cpu_frontend_i.fetch_pc_r : unsigned(ADDR_WIDTH-1 downto 0) >>;
    alias p_sp_addr      is << signal .tb_cpu_program.dut.sp_addr : addr_t >>;
    alias p_halted       is << signal .tb_cpu_program.dut.halted : std_logic >>;
    alias p_issue        is << signal .tb_cpu_program.dut.issue : std_logic >>;
    alias p_id_valid     is << signal .tb_cpu_program.dut.id_valid : std_logic >>;
    alias p_id_header    is << signal .tb_cpu_program.dut.id_header : header_t >>;
    alias p_id_imm       is << signal .tb_cpu_program.dut.id_imm : imm_t >>;
    alias p_id_next_pc   is << signal .tb_cpu_program.dut.id_next_pc : addr_t >>;
    alias p_two_word     is << signal .tb_cpu_program.dut.two_word : std_logic >>;
    alias p_is_swap      is << signal .tb_cpu_program.dut.is_swap : std_logic >>;
    alias p_swap_step    is << signal .tb_cpu_program.dut.swap_step : std_logic >>;
    alias p_load_stall   is << signal .tb_cpu_program.dut.load_stall : std_logic >>;
    alias p_branch_redir is << signal .tb_cpu_program.dut.branch_redirect : std_logic >>;
    alias p_branch_pc    is << signal .tb_cpu_program.dut.branch_pc : addr_t >>;
    alias p_mem_read     is << signal .tb_cpu_program.dut.mem_read : std_logic >>;
    alias p_mem_write    is << signal .tb_cpu_program.dut.mem_write : std_logic >>;
    alias p_mem_addr     is << signal .tb_cpu_program.dut.mem_addr : addr_t >>;
    alias p_mem_ret      is << signal .tb_cpu_program.dut.mem_ret : std_logic >>;
    alias p_mem_rti      is << signal .tb_cpu_program.dut.mem_rti : std_logic >>;
    alias p_ram_we       is << signal .tb_cpu_program.dut.ram_we : std_logic >>;
    alias p_ram_addr     is << signal .tb_cpu_program.dut.ram_addr : addr_t >>;
    alias p_ram_wdata    is << signal .tb_cpu_program.dut.ram_wdata : word_t >>;
    alias p_fsm_push     is << signal .tb_cpu_program.dut.fsm_push : std_logic >>;
    alias p_restore_rti  is << signal .tb_cpu_program.dut.restore_rti : std_logic >>;
    alias p_wb_rd_val    is << signal .tb_cpu_program.dut.wb_read_valid : std_logic >>;
    alias p_in_isr       is << signal .tb_cpu_program.dut.cpu_frontend_i.in_isr_r : std_logic >>;

    -- Image state
    variable img          : image_t;
    variable img_ok       : boolean;
    variable bad_line     : natural;
    variable err_msg      : line;

    -- Stimulus list
    variable stims        : stim_arr_t := (others => (STIM_NONE, 0, (others => '0'), false));
    variable stim_cnt     : natural := 0;

    -- Expectation state
    variable has_expect      : boolean := false;
    variable check_outs      : boolean := false;
    variable exp_outs        : out_exp_arr_t := (others => (others => '0'));
    variable exp_out_cnt     : natural := 0;
    variable check_mems      : boolean := false;
    variable exp_mems        : mem_wr_arr_t := (others => ((others => '0'), (others => '0')));
    variable exp_mem_cnt     : natural := 0;
    variable exp_regs        : reg_exp_arr_t := (others => (others => '0'));
    variable exp_reg_en      : reg_chk_arr_t := (others => false);
    variable check_sp        : boolean := false;
    variable exp_sp          : addr_t := x"FFF";
    variable check_ccr       : boolean := false;
    variable exp_ccr         : std_logic_vector(2 downto 0) := "000";
    variable check_pushes    : boolean := false;
    variable exp_pushes      : natural := 0;
    variable check_rtis      : boolean := false;
    variable exp_rtis        : natural := 0;
    variable check_rets      : boolean := false;
    variable exp_rets        : natural := 0;
    variable check_redirs    : boolean := false;
    variable exp_redirs      : natural := 0;
    variable min_redirs      : natural := 0;
    variable req_load_stall  : boolean := false;
    variable req_w2_replay   : boolean := false;
    variable req_stolen_port : boolean := false;
    variable exp_final_mem_a : addr_t  := (others => '0');
    variable exp_final_mem_d : word_t  := (others => '0');
    variable check_final_mem : boolean := false;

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
    variable obs_w2_replays  : natural := 0;
    variable obs_stolen_port : natural := 0;
    variable obs_wb_writes   : natural := 0;
    variable obs_halted      : boolean := false;
    variable quiet_cnt       : natural := 0;
    variable expected_out    : word_t  := (others => '0');
    variable warm_rst_rem    : natural := 0;
    variable isr_cyc_cnt     : natural := 0;
    variable seen_w2_wait    : boolean := false;
    variable mem_wr_seen_cnt : natural := 0;
    variable trace_cyc       : natural := 0;

    -- Pre-edge sampled values
    variable s_out_we        : std_logic;
    variable s_raw_out       : word_t;
    variable s_rf_we         : std_logic;
    variable s_wb_rd         : reg_idx_t;
    variable s_wb_data       : word_t;
    variable s_ram_we        : std_logic;
    variable s_ram_addr      : addr_t;
    variable s_ram_wdata     : word_t;
    variable s_fsm_push      : std_logic;
    variable s_restore_rti   : std_logic;
    variable s_mem_ret       : std_logic;
    variable s_mem_rti       : std_logic;
    variable s_mem_read      : std_logic;
    variable s_mem_write     : std_logic;
    variable s_mem_addr      : addr_t;
    variable s_branch_redir  : std_logic;
    variable s_branch_pc     : addr_t;
    variable s_issue         : std_logic;
    variable s_id_valid      : std_logic;
    variable s_two_word      : std_logic;
    variable s_is_swap       : std_logic;
    variable s_swap_step     : std_logic;
    variable s_load_stall    : std_logic;
    variable s_id_next_pc    : addr_t;
    variable s_fetch_pc      : addr_t;
    variable s_sp_addr       : addr_t;
    variable s_halted        : std_logic;
    variable s_rst           : std_logic;
    variable s_in_isr        : std_logic;

    -- File handles
    file f_in    : text;
    file f_trace : text;
    variable f_stat  : file_open_status;
    variable ln      : line;
    variable out_ln  : line;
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

    procedure load_stim_file is
      variable s_str : string(1 to 256);
      variable slen  : natural;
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

        if t1(1 to l1) = "IN_CYC" then
          stims(stim_cnt) := (STIM_IN_CYC, parse_dec_nat(t2(1 to l2)), parse_hex_slv(t3(1 to l3), 32), false);
          stim_cnt := stim_cnt + 1;
        elsif t1(1 to l1) = "HW_CYC" then
          stims(stim_cnt) := (STIM_HW_CYC, parse_dec_nat(t2(1 to l2)), (others => '0'), false);
          stim_cnt := stim_cnt + 1;
        elsif t1(1 to l1) = "HW_ON_ISSUE_NEXTPC" then
          stims(stim_cnt) := (STIM_HW_ON_ISSUE_NEXTPC, to_integer(unsigned(parse_hex_slv(t2(1 to l2), 12))), (others => '0'), false);
          stim_cnt := stim_cnt + 1;
        elsif t1(1 to l1) = "HW_ON_SWAP_STEP0" then
          stims(stim_cnt) := (STIM_HW_ON_SWAP_STEP0, 0, (others => '0'), false);
          stim_cnt := stim_cnt + 1;
        elsif t1(1 to l1) = "HW_ON_REDIRECT" then
          if l2 > 0 then
            stims(stim_cnt) := (STIM_HW_ON_REDIRECT, to_integer(unsigned(parse_hex_slv(t2(1 to l2), 12))) + 1, (others => '0'), false);
          else
            stims(stim_cnt) := (STIM_HW_ON_REDIRECT, 0, (others => '0'), false);
          end if;
          stim_cnt := stim_cnt + 1;
        elsif t1(1 to l1) = "HW_IN_ISR_DELAY" then
          stims(stim_cnt) := (STIM_HW_IN_ISR_DELAY, parse_dec_nat(t2(1 to l2)), (others => '0'), false);
          stim_cnt := stim_cnt + 1;
        elsif t1(1 to l1) = "RST_CYC" then
          stims(stim_cnt) := (STIM_RST_CYC, parse_dec_nat(t2(1 to l2)),
                              std_logic_vector(to_unsigned(parse_dec_nat(t3(1 to l3)), 32)), false);
          stim_cnt := stim_cnt + 1;
        elsif t1(1 to l1) = "RST_ON_MEM_WR" then
          -- arg1 = 1-based store ordinal to cancel with warm reset; arg2 = reset cycles
          stims(stim_cnt) := (STIM_RST_ON_MEM_WR, parse_dec_nat(t2(1 to l2)),
                              std_logic_vector(to_unsigned(parse_dec_nat(t3(1 to l3)), 32)), false);
          stim_cnt := stim_cnt + 1;
        else
          check(false, "tb_cpu_program: unknown STIM directive '" & t1(1 to l1) & "'");
        end if;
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

        if t1(1 to l1) = "CHECK_OUTS" then
          check_outs := true;
        elsif t1(1 to l1) = "OUT" then
          check_outs := true;
          exp_outs(exp_out_cnt) := parse_hex_slv(t2(1 to l2), 32);
          exp_out_cnt := exp_out_cnt + 1;
        elsif t1(1 to l1) = "CHECK_MEM_WRS" then
          check_mems := true;
        elsif t1(1 to l1) = "MEM_WR" then
          check_mems := true;
          exp_mems(exp_mem_cnt) := (parse_hex_slv(t2(1 to l2), 12), parse_hex_slv(t3(1 to l3), 32));
          exp_mem_cnt := exp_mem_cnt + 1;
        elsif t1(1 to l1) = "REG" then
          rd_idx := parse_dec_nat(t2(1 to l2));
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
        elsif t1(1 to l1) = "REQ_STOLEN_PORT" then
          req_stolen_port := true;
        elsif t1(1 to l1) = "FINAL_MEM" then
          check_final_mem := true;
          exp_final_mem_a := parse_hex_slv(t2(1 to l2), 12);
          exp_final_mem_d := parse_hex_slv(t3(1 to l3), 32);
        else
          check(false, "tb_cpu_program: unknown EXPECT directive '" & t1(1 to l1) & "'");
        end if;
      end loop;
      file_close(f_in);
    end procedure;

  begin
    if TRACE_FILE'length > 0 then
      file_open(f_stat, f_trace, TRACE_FILE, write_mode);
      check(f_stat = open_ok, "tb_cpu_program: cannot open TRACE_FILE '" & TRACE_FILE & "'");
    end if;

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

      -- Apply cycle-timed IN_CYC and RST_CYC stimuli before edge
      for i in 0 to stim_cnt-1 loop
        if not stims(i).fired then
          if stims(i).kind = STIM_IN_CYC and stims(i).arg1 = cyc then
            in_cur := stims(i).arg2;
            in_port <= in_cur;
            stims(i).fired := true;
          elsif stims(i).kind = STIM_RST_CYC and stims(i).arg1 = cyc then
            warm_rst_rem := to_integer(unsigned(stims(i).arg2));
            stims(i).fired := true;
          end if;
        end if;
      end loop;

      -- Let registered state settle before checking condition-triggered HW/RST stimuli
      wait for 1 ns;

      -- Check event-triggered warm reset (e.g., reset during live MEM store!)
      if warm_rst_rem = 0 then
        for i in 0 to stim_cnt-1 loop
          if not stims(i).fired and stims(i).kind = STIM_RST_ON_MEM_WR then
            if p_mem_write = '1' and (mem_wr_seen_cnt + 1 = stims(i).arg1) then
              warm_rst_rem := to_integer(unsigned(stims(i).arg2));
              stims(i).fired := true;
              log_line("CYC " & integer'image(cyc) & " STIM_WARM_RST_ON_MEM_WR addr=" &
                       to_hstring(p_ram_addr) & " data=" & to_hstring(p_ram_wdata));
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
            elsif stims(i).kind = STIM_HW_ON_ISSUE_NEXTPC and p_issue = '1' and
                  to_integer(unsigned(p_id_next_pc)) = stims(i).arg1 then
              hw_next := '1';
              stims(i).fired := true;
            elsif stims(i).kind = STIM_HW_ON_SWAP_STEP0 and p_issue = '1' and
                  p_is_swap = '1' and p_swap_step = '0' then
              hw_next := '1';
              stims(i).fired := true;
            elsif stims(i).kind = STIM_HW_ON_REDIRECT and p_branch_redir = '1' and
                  (stims(i).arg1 = 0 or to_integer(unsigned(p_branch_pc)) = stims(i).arg1 - 1) then
              hw_next := '1';
              stims(i).fired := true;
            elsif stims(i).kind = STIM_HW_IN_ISR_DELAY and p_in_isr = '1' and
                  isr_cyc_cnt >= stims(i).arg1 then
              hw_next := '1';
              stims(i).fired := true;
            end if;
          end if;
        end loop;
      end if;
      hwint <= hw_next;

      -- Allow combinational propagation of rst/hwint/in_port before pre-edge sampling!
      wait for 2 ns;

      -- Sample pre-edge observables
      s_rst          := rst;
      s_out_we       := p_out_we;
      s_raw_out      := p_raw_out;
      s_rf_we        := p_rf_we;
      s_wb_rd        := p_wb_rd;
      s_wb_data      := p_wb_data;
      s_ram_we       := p_ram_we;
      s_ram_addr     := p_ram_addr;
      s_ram_wdata    := p_ram_wdata;
      s_fsm_push     := p_fsm_push;
      s_restore_rti  := p_restore_rti;
      s_mem_ret      := p_mem_ret;
      s_mem_rti      := p_mem_rti;
      s_mem_read     := p_mem_read;
      s_mem_write    := p_mem_write;
      s_mem_addr     := p_mem_addr;
      s_branch_redir := p_branch_redir;
      s_branch_pc    := p_branch_pc;
      s_issue        := p_issue;
      s_id_valid     := p_id_valid;
      s_two_word     := p_two_word;
      s_is_swap      := p_is_swap;
      s_swap_step    := p_swap_step;
      s_load_stall   := p_load_stall;
      s_id_next_pc   := p_id_next_pc;
      s_fetch_pc     := std_logic_vector(p_fetch_pc);
      s_sp_addr      := p_sp_addr;
      s_halted       := p_halted;
      s_in_isr       := p_in_isr;

      if s_in_isr = '1' and s_rst = '0' then
        isr_cyc_cnt := isr_cyc_cnt + 1;
      else
        isr_cyc_cnt := 0;
      end if;

      -- Pre-edge checks & event logging
      if s_rst = '1' then
        check(s_ram_we = '0', "CYC " & integer'image(cyc) & ": warm reset must suppress ram_we");
        check(s_out_we = '0', "CYC " & integer'image(cyc) & ": warm reset must suppress out_we");
        check(s_rf_we  = '0', "CYC " & integer'image(cyc) & ": warm reset must suppress rf_we");
        check(s_issue  = '0', "CYC " & integer'image(cyc) & ": warm reset must suppress issue");
        log_line("CYC " & integer'image(cyc) & " WARM_RST");
      else
        -- Quiet-period checks after halt
        if s_halted = '1' then
          check(s_ram_we = '0',   "CYC " & integer'image(cyc) & ": halted must not write RAM");
          check(s_out_we = '0',   "CYC " & integer'image(cyc) & ": halted must not strobe OUT");
          check(s_rf_we  = '0',   "CYC " & integer'image(cyc) & ": halted must not write RF");
          check(s_issue  = '0',   "CYC " & integer'image(cyc) & ": halted must not issue");
          check(s_fsm_push = '0', "CYC " & integer'image(cyc) & ": halted must not push");
        end if;

        -- Track issue, load stalls, fetch gaps, Word 2 replay & stolen fetch port
        if s_issue = '1' then
          obs_issues := obs_issues + 1;
          if s_two_word = '1' and seen_w2_wait then
            obs_w2_replays := obs_w2_replays + 1;
            seen_w2_wait := false;
          end if;
          log_line("CYC " & integer'image(cyc) & " ISSUE next_pc=" & to_hstring(s_id_next_pc) &
                   " hdr=" & to_string(p_id_header) & " imm=" & to_hstring(p_id_imm) &
                   " step=" & std_logic'image(s_swap_step) & " fetch_pc=" & to_hstring(s_fetch_pc));
        elsif s_halted = '0' then
          if s_id_valid = '1' and s_load_stall = '1' then
            obs_load_stalls := obs_load_stalls + 1;
            if s_two_word = '1' then seen_w2_wait := true; end if;
          elsif s_id_valid = '0' or s_two_word = '1' then
            obs_fetch_gaps := obs_fetch_gaps + 1;
            if s_id_valid = '1' and s_two_word = '1' then seen_w2_wait := true; end if;
          end if;
        end if;

        if (s_mem_read = '1' or s_mem_write = '1') and s_halted = '0' then
          obs_stolen_port := obs_stolen_port + 1;
        end if;

        -- RF writeback event
        if s_rf_we = '1' then
          rd_idx := to_integer(unsigned(s_wb_rd));
          obs_regs(rd_idx)        := s_wb_data;
          obs_reg_written(rd_idx) := true;
          obs_wb_writes           := obs_wb_writes + 1;
          log_line("CYC " & integer'image(cyc) & " WB R" & integer'image(rd_idx) &
                   "=" & to_hstring(s_wb_data));
        end if;

        -- OUT strobe event (check order & value immediately!)
        if s_out_we = '1' then
          log_line("CYC " & integer'image(cyc) & " OUT val=" & to_hstring(s_raw_out) &
                   " idx=" & integer'image(obs_out_cnt) & " fetch_pc=" & to_hstring(s_fetch_pc));
          if check_outs then
            check(obs_out_cnt < exp_out_cnt,
                  TEST_NAME & " cyc=" & integer'image(cyc) & " fetch_pc=" & to_hstring(s_fetch_pc) &
                  ": unexpected extra OUT=" & to_hstring(s_raw_out) &
                  " (expected " & integer'image(exp_out_cnt) & " total)");
            check_equal(s_raw_out, exp_outs(obs_out_cnt),
                        TEST_NAME & " cyc=" & integer'image(cyc) & " OUT #" & integer'image(obs_out_cnt));
          end if;
          obs_out_cnt := obs_out_cnt + 1;
        end if;

        -- RAM write event (check EVERY live RAM write against expected list!)
        if s_ram_we = '1' then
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
            check_equal(s_ram_addr, exp_mems(obs_mem_cnt).addr,
                        TEST_NAME & " cyc=" & integer'image(cyc) & " MEM_WR #" & integer'image(obs_mem_cnt) & " addr");
            check_equal(s_ram_wdata, exp_mems(obs_mem_cnt).data,
                        TEST_NAME & " cyc=" & integer'image(cyc) & " MEM_WR #" & integer'image(obs_mem_cnt) & " data");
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
      end if;

      -- Track halt & quiet period
      if p_halted = '1' and rst = '0' then
        if not obs_halted then
          obs_halted := true;
          log_line("CYC " & integer'image(cyc) & " HALTED sp=" & to_hstring(p_sp_addr) &
                   " ccr=" & to_string(p_ccr) & " out_port=" & to_hstring(out_port));
        end if;
        quiet_cnt := quiet_cnt + 1;
        if STOP_ON_HALT and quiet_cnt >= QUIET_AFTER_HALT then
          exit;
        end if;
      else
        quiet_cnt := 0;
      end if;
    end loop;

    -- 5. Summary & terminal expectation checks
    log_line("SUMMARY cycles=" & integer'image(trace_cyc + 1) &
             " halted=" & boolean'image(obs_halted) &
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
             " w2_replays=" & integer'image(obs_w2_replays) &
             " stolen_port=" & integer'image(obs_stolen_port) &
             " sp=" & to_hstring(p_sp_addr) &
             " ccr=" & to_string(p_ccr) &
             " out_port=" & to_hstring(out_port));

    if TRACE_FILE'length > 0 then
      file_close(f_trace);
    end if;

    report TEST_NAME & ": cycles=" & integer'image(trace_cyc + 1) &
           " halted=" & boolean'image(obs_halted) &
           " issues=" & integer'image(obs_issues) &
           " outs=" & integer'image(obs_out_cnt) &
           " mem_wrs=" & integer'image(obs_mem_cnt) &
           " load_stalls=" & integer'image(obs_load_stalls) &
           " fetch_gaps=" & integer'image(obs_fetch_gaps) &
           " w2_replays=" & integer'image(obs_w2_replays) &
           " sp=" & to_hstring(p_sp_addr) &
           " ccr=" & to_string(p_ccr) &
           " out_port=" & to_hstring(out_port)
      severity note;

    if REQUIRE_HALT then
      check(obs_halted, TEST_NAME & ": TIMEOUT - processor did not halt within " &
            integer'image(MAX_CYCLES) & " cycles");
    end if;

    if has_expect then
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
      if check_redirs then
        check_equal(obs_redirs, exp_redirs, TEST_NAME & ": redirect count mismatch");
      end if;
      if min_redirs > 0 then
        check(obs_redirs >= min_redirs, TEST_NAME & ": redirect count below minimum");
      end if;
      if req_load_stall then
        check(obs_load_stalls > 0, TEST_NAME & ": expected load_stall > 0");
      end if;
      if req_w2_replay then
        check(obs_w2_replays > 0, TEST_NAME & ": expected Word 2 replay > 0");
      end if;
      if req_stolen_port then
        check(obs_stolen_port > 0, TEST_NAME & ": expected stolen fetch port > 0");
      end if;
      if check_final_mem then
        check_equal(obs_ram(to_integer(unsigned(exp_final_mem_a))), exp_final_mem_d,
                    TEST_NAME & ": final RAM[" & to_hstring(exp_final_mem_a) & "] mismatch");
      end if;
    end if;

    sim_done <= true;
    tb_pass(TEST_NAME);
    wait;
  end process main_proc;

end architecture sim;
