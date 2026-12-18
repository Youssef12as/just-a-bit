-------------------------------------------------------------------------------
-- tb_sys_smoke (VHDL-2008, simulation only): the whole CPU, two load paths
--
-- dut  is cpu_system with SIM_LOAD, filled through its preload port.
-- wrap is processor, the synthesis top. It has no loader, so the bench forces
--      the RAM port signals inside it during reset. Nothing else is forced.
-- Both receive the same image and stimulus and must agree in every cycle.
--
-- Transactions are sampled just before the rising edge, the visible port after
-- it. Every observed event must match the next entry of the expected list,
-- which was worked out by hand from the program. Missing, extra and reordered
-- events all fail. Within one cycle the order is oldest stage first.
--
-- The three build generics go to both copies. Before the run the bench reads
-- the generic of every unit that uses one, in both copies, and fails unless it
-- equals the requested value: the profile reached the units, through processor
-- as well. The programs resolve each conditional branch once, so a dynamic
-- build shows the same events as a static one (first visit predicts sequential).
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;

use work.cpu_types_pkg.all;
use work.isa_pkg.all;
use work.tb_util_pkg.all;
use work.mem_image_pkg.all;

entity tb_sys_smoke is
  generic (
    TEST        : string  := "tb_sys_j1";
    PROGRAM     : string  := "j1";
    RESET_SWEEP : boolean := false;
    ENABLE_DYNAMIC_PREDICTOR : boolean := false;
    USE_SYNC_RF              : boolean := false;
    USE_DSP_SHIFT            : boolean := false
  );
end entity tb_sys_smoke;

architecture sim of tb_sys_smoke is

  constant IN_VALUE    : word_t   := x"A55A1234";
  constant MAX_CYCLES  : positive := 200;
  constant QUIET_TIME  : positive := 30;

  -- EV_AT: an instruction issued that does not follow the previous one.
  type kind_t is (EV_OUT, EV_STORE, EV_PUSH, EV_READ, EV_RTI, EV_JUMP, EV_AT);
  type event_t is record
    kind : kind_t;
    addr : natural;
    data : word_t;
  end record;
  type events_t is array (natural range <>) of event_t;
  type regs_t is array (0 to NUM_REGS-1) of word_t;

  constant NONE : word_t := (others => '0');
  constant U    : word_t := (others => 'U');   -- register never written

  function expected_events return events_t is
  begin
    if PROGRAM = "j1" then
      return ((EV_AT, 16#010#, NONE),
              (EV_STORE, 16#104#, x"0000002A"), (EV_READ, 16#104#, NONE),
              (EV_JUMP, 16#01D#, NONE), (EV_AT, 16#01D#, NONE),
              (EV_OUT, 0, x"00000000"));
    elsif PROGRAM = "j2" then
      return ((EV_AT, 16#010#, NONE),
              (EV_OUT, 0, x"00000003"), (EV_OUT, 0, x"0000000C"), (EV_OUT, 0, x"0000000F"));
    elsif PROGRAM = "j3" then
      return ((EV_AT, 16#010#, NONE),
              (EV_JUMP, 16#016#, NONE), (EV_STORE, 16#FFF#, x"00000014"), (EV_AT, 16#016#, NONE),
              (EV_READ, 16#FFF#, NONE), (EV_AT, 16#014#, NONE),
              (EV_OUT, 0, x"00000008"));
    elsif PROGRAM = "j4" then
      -- The first RTI returns to INT 0 at 013, which never issues.
      return ((EV_AT, 16#010#, NONE),
              (EV_PUSH, 16#FFF#, x"00000013"), (EV_AT, 16#080#, NONE),
              (EV_READ, 16#FFF#, NONE), (EV_RTI, 0, NONE),
              (EV_PUSH, 16#FFF#, x"00000014"), (EV_AT, 16#090#, NONE),
              (EV_READ, 16#FFF#, NONE), (EV_RTI, 0, NONE), (EV_AT, 16#014#, NONE),
              (EV_JUMP, 16#017#, NONE), (EV_AT, 16#017#, NONE),
              (EV_OUT, 0, x"00000009"));
    elsif PROGRAM = "j5" then
      return ((EV_AT, 16#010#, NONE), (EV_READ, 16#100#, NONE), (EV_OUT, 0, x"0000002B"));
    elsif PROGRAM = "store_hold" then
      return ((EV_AT, 16#010#, NONE), (EV_OUT, 0, IN_VALUE),
              (EV_STORE, 16#104#, x"12345678"), (EV_STORE, 16#0FF#, x"EDCBA987"),
              (EV_READ, 16#104#, NONE), (EV_READ, 16#0FF#, NONE),
              (EV_OUT, 0, x"12345678"), (EV_OUT, 0, x"12345678"), (EV_OUT, 0, x"EDCBA987"));
    end if;
    report "unknown program " & PROGRAM severity failure;
    return (0 => (EV_OUT, 0, U));
  end function;

  function expected_regs return regs_t is
  begin
    if PROGRAM = "j1" then
      return (2 => x"00000100", 3 => x"0000002A", 4 => x"00000000", 5 => x"0000002A", others => U);
    elsif PROGRAM = "j2" then
      return (1 => x"00000003", 2 => x"0000000C", 3 => x"00000005", 5 => x"0000000F", others => U);
    elsif PROGRAM = "j3" then
      return (1 => x"00000008", others => U);
    elsif PROGRAM = "j4" then
      return (1 => x"00000009", others => U);
    elsif PROGRAM = "j5" then
      return (0 => x"0000002A", 1 => x"0000002B", 2 => x"00000100", others => U);
    else
      -- LDM zero-extends: R2 = 0000B100 (upper bits still nonzero).
      return (1 => x"EDCBA987", 2 => x"0000B100", 3 => x"12345678", 4 => x"EDCBA987",
              5 => x"0000B101", 6 => IN_VALUE, others => U);
    end if;
  end function;

  -- C N Z. J1: the IADD wraps to zero, JZ consumes Z. J4: JC consumes C.
  -- store_hold: the last INC (0000B100 + 1) leaves C, N and Z clear.
  function expected_flags return std_logic_vector is
  begin
    if PROGRAM = "j1" then
      return "100";
    end if;
    return "000";
  end function;

  signal clk, rst, hwint, preload : std_logic := '0';
  signal in_port, pd              : word_t := (others => '0');
  signal pa                       : addr_t := (others => '0');
  signal out_dut, out_wrap        : word_t;

begin

  dut : entity work.cpu_system
    generic map (SIM_LOAD => true, ENABLE_DYNAMIC_PREDICTOR => ENABLE_DYNAMIC_PREDICTOR,
                 USE_SYNC_RF => USE_SYNC_RF, USE_DSP_SHIFT => USE_DSP_SHIFT)
    port map (clk => clk, rst => rst, hwint => hwint, in_port => in_port, out_port => out_dut,
              preload => preload, pa => pa, pd => pd);

  wrap : entity work.processor
    generic map (ENABLE_DYNAMIC_PREDICTOR => ENABLE_DYNAMIC_PREDICTOR,
                 USE_SYNC_RF => USE_SYNC_RF, USE_DSP_SHIFT => USE_DSP_SHIFT)
    port map (clk => clk, rst => rst, hwint => hwint, in_port => in_port, out_port => out_wrap);

  main : process
    alias s_raw_out  is << signal dut.raw_out         : word_t >>;
    alias s_out_we   is << signal dut.out_we          : std_logic >>;
    alias s_ram_we   is << signal dut.ram_we          : std_logic >>;
    alias s_ram_addr is << signal dut.ram_addr        : addr_t >>;
    alias s_ram_wd   is << signal dut.ram_wdata       : word_t >>;
    alias s_halted   is << signal dut.halted          : std_logic >>;
    alias s_id_valid is << signal dut.id_valid        : std_logic >>;
    alias s_header   is << signal dut.id_header       : header_t >>;
    alias s_imm      is << signal dut.id_imm          : imm_t >>;
    alias s_next_pc  is << signal dut.id_next_pc      : addr_t >>;
    alias s_step     is << signal dut.swap_step       : std_logic >>;
    alias s_issue    is << signal dut.issue           : std_logic >>;
    alias s_push     is << signal dut.fsm_push        : std_logic >>;
    alias s_restore  is << signal dut.restore_rti     : std_logic >>;
    alias s_wb_read  is << signal dut.wb_read_valid   : std_logic >>;
    alias s_two_word is << signal dut.two_word        : std_logic >>;
    alias s_stall    is << signal dut.load_stall      : std_logic >>;
    alias s_jump     is << signal dut.branch_redirect : std_logic >>;
    alias s_jump_pc  is << signal dut.branch_pc       : addr_t >>;
    alias s_mem_rd   is << signal dut.mem_read        : std_logic >>;
    alias s_sp       is << signal dut.sp_addr         : addr_t >>;
    alias s_fetch_pc is << signal dut.cpu_frontend_i.fetch_pc_r : unsigned(ADDR_WIDTH-1 downto 0) >>;
    alias s_rf_we    is << signal dut.cpu_backend_i.rf_we   : std_logic >>;
    alias s_wb_rd    is << signal dut.cpu_backend_i.wb_rd   : reg_idx_t >>;
    alias s_wb_data  is << signal dut.cpu_backend_i.wb_data : word_t >>;
    alias s_ccr      is << signal dut.cpu_backend_i.ccr     : std_logic_vector(2 downto 0) >>;

    alias w_ma       is << signal wrap.u_system.ma        : addr_t >>;
    alias w_md       is << signal wrap.u_system.md        : word_t >>;
    alias w_mw       is << signal wrap.u_system.mw        : std_logic >>;
    alias w_ram_we   is << signal wrap.u_system.ram_we    : std_logic >>;
    alias w_ram_addr is << signal wrap.u_system.ram_addr  : addr_t >>;
    alias w_ram_wd   is << signal wrap.u_system.ram_wdata : word_t >>;
    alias w_halted   is << signal wrap.u_system.halted    : std_logic >>;
    alias w_sp       is << signal wrap.u_system.sp_addr   : addr_t >>;
    -- The generic each unit was elaborated with, in both copies.
    alias d_fe_dyn   is << constant dut.cpu_frontend_i.ENABLE_DYNAMIC_PREDICTOR : boolean >>;
    alias d_be_dyn   is << constant dut.cpu_backend_i.ENABLE_DYNAMIC_PREDICTOR  : boolean >>;
    alias d_be_sync  is << constant dut.cpu_backend_i.USE_SYNC_RF               : boolean >>;
    alias d_rf_sync  is << constant dut.cpu_backend_i.u_rf.SYNC_READ            : boolean >>;
    alias d_alu_dsp  is << constant dut.cpu_backend_i.u_alu.USE_DSP_SHIFT       : boolean >>;
    alias w_fe_dyn   is << constant wrap.u_system.cpu_frontend_i.ENABLE_DYNAMIC_PREDICTOR : boolean >>;
    alias w_be_dyn   is << constant wrap.u_system.cpu_backend_i.ENABLE_DYNAMIC_PREDICTOR  : boolean >>;
    alias w_be_sync  is << constant wrap.u_system.cpu_backend_i.USE_SYNC_RF               : boolean >>;
    alias w_rf_sync  is << constant wrap.u_system.cpu_backend_i.u_rf.SYNC_READ            : boolean >>;
    alias w_alu_dsp  is << constant wrap.u_system.cpu_backend_i.u_alu.USE_DSP_SHIFT       : boolean >>;

    constant EXPECTED : events_t := expected_events;
    constant REGS     : regs_t   := expected_regs;

    variable image   : image_t;
    variable ok      : boolean;
    variable bad     : natural;
    variable msg     : line;

    variable cycle      : natural := 0;    -- since the last reset release
    variable seen       : natural := 0;    -- events matched since then
    variable held       : word_t;          -- value the port must show
    variable next_pc    : addr_t;          -- sequential successor of the last issue
    variable started    : boolean;
    variable regs_seen  : regs_t;
    variable stalls, gaps, transient : natural := 0;
    variable quiet      : boolean := false;
    variable verbose    : boolean := true;

    -- J5: Word 2 replay, then issue while the RAM serves the load.
    variable replayed, overlapped : boolean := false;
    -- Work that was live in the cycle a reset arrived.
    variable cut_store, cut_out, cut_write, cut_read, cut_halt : natural := 0;

    function hex(v : std_logic_vector) return string is
    begin
      return to_hstring(v);
    end function;

    procedure event(kind : kind_t; addr : std_logic_vector; data : word_t := NONE) is
      variable got : event_t := (kind, to_integer(unsigned(addr)), data);
      variable l   : line;
    begin
      write(l, TEST & " cycle " & integer'image(cycle) & " fetch_pc " & hex(std_logic_vector(s_fetch_pc)) &
               ": " & kind_t'image(kind) & " " & hex(addr) & " " & hex(data));
      if verbose then
        report l.all severity note;
      end if;
      check(not quiet, "event after halt: " & l.all);
      if seen >= EXPECTED'length then
        check(false, "extra event: " & l.all);
      elsif got /= EXPECTED(seen) then
        check(false, l.all & ", expected " & kind_t'image(EXPECTED(seen).kind) & " " &
              hex(std_logic_vector(to_unsigned(EXPECTED(seen).addr, ADDR_WIDTH))) & " " &
              hex(EXPECTED(seen).data));
      end if;
      seen := seen + 1;
      deallocate(l);
    end procedure;

    -- Checks and records one running cycle. Called just before its edge.
    procedure observe is
      variable here : addr_t;
    begin
      check(not is_x(s_out_we & s_ram_we & s_rf_we & s_issue & s_push & s_restore & s_jump &
                     s_mem_rd & s_halted & s_ram_addr), "undefined control or address");
      check(w_ram_we = s_ram_we and w_ram_addr = s_ram_addr and w_halted = s_halted and w_sp = s_sp and
            (s_ram_we = '0' or w_ram_wd = s_ram_wd),
            "processor and cpu_system differ at cycle " & integer'image(cycle));

      if s_out_we = '1' then
        event(EV_OUT, x"000", s_raw_out);
        held := s_raw_out;
      elsif s_raw_out /= held then
        transient := transient + 1;
      end if;
      if s_rf_we = '1' then
        regs_seen(to_integer(unsigned(s_wb_rd))) := s_wb_data;
      end if;
      if s_push = '1' then
        check(s_ram_we = '1', "interrupt entry without a RAM write");
        event(EV_PUSH, s_ram_addr, s_ram_wd);
      elsif s_ram_we = '1' then
        event(EV_STORE, s_ram_addr, s_ram_wd);
      end if;
      if s_mem_rd = '1' then
        event(EV_READ, s_ram_addr);
      end if;
      if s_restore = '1' then
        event(EV_RTI, x"000");
      end if;
      if s_jump = '1' then
        event(EV_JUMP, s_jump_pc);
      end if;

      if s_issue = '1' and s_step = '0' then
        here := std_logic_vector(unsigned(s_next_pc) - 1);
        if s_two_word = '1' then
          here := std_logic_vector(unsigned(s_next_pc) - 2);
        end if;
        if not started or here /= next_pc then
          event(EV_AT, here);
        end if;
        started := true;
        next_pc := s_next_pc;
      end if;

      if s_issue = '0' and s_halted = '0' then
        if s_id_valid = '1' and s_stall = '1' then
          stalls := stalls + 1;
        else
          gaps := gaps + 1;
        end if;
      end if;

      if s_issue = '1' and s_next_pc = x"016" and s_imm = x"0001" and
         s_mem_rd = '1' and s_ram_addr = x"100" and replayed then
        overlapped := true;
      end if;
      replayed := s_id_valid = '1' and s_stall = '1' and s_issue = '0' and
                  s_ram_we = '0' and s_mem_rd = '0' and s_ram_addr = x"015";
    end procedure;

    procedure edge is
    begin
      wait for 1 ns;
      clk <= '1';
      wait for 1 ns;
      check_equal(out_dut, held, "OUT.PORT of cpu_system after cycle " & integer'image(cycle));
      check_equal(out_wrap, held, "OUT.PORT of processor after cycle " & integer'image(cycle));
      wait for 4 ns;
      clk <= '0';
      cycle := cycle + 1;
    end procedure;

    procedure step is
    begin
      wait for 4 ns;
      observe;
      edge;
      hwint <= '0';
    end procedure;

    -- One reset cycle: no effect may leave the CPU at this edge.
    procedure reset_cycle is
    begin
      rst <= '1';
      wait for 4 ns;
      check(s_ram_we = '0' and s_rf_we = '0' and s_out_we = '0' and s_issue = '0' and
            s_push = '0' and s_jump = '0' and w_ram_we = '0', "effect at a reset edge");
      held := NONE;
      edge;
      rst <= '0';
      cycle := 0;  seen := 0;  stalls := 0;  gaps := 0;  transient := 0;
      started   := false;
      quiet     := false;
      regs_seen := (others => U);
    end procedure;

    procedure run_to_halt is
    begin
      while s_halted /= '1' loop
        check(cycle < MAX_CYCLES, "no halt after " & integer'image(MAX_CYCLES) & " cycles, " &
              integer'image(seen) & " events seen");
        -- J4: one pulse in the cycle that issues SETC.
        if PROGRAM = "j4" then
          wait for 1 ns;
          if s_issue = '1' and s_header(HDR_OPCODE_HI downto HDR_OPCODE_LO) = OPC_SETC then
            check_equal(s_next_pc, x"013", "J4 pulse position");
            hwint <= '1';
          end if;
        end if;
        step;
      end loop;
    end procedure;

    procedure check_end is
      variable ran : natural := cycle;
    begin
      check_equal(seen, EXPECTED'length, "number of events");
      quiet := true;
      for k in 1 to QUIET_TIME loop
        check(s_halted = '1' and s_issue = '0', "activity after halt");
        step;
      end loop;
      for r in REGS'range loop
        check(regs_seen(r) = REGS(r), "R" & integer'image(r) & ": got " & hex(regs_seen(r)) &
              ", expected " & hex(REGS(r)));
      end loop;
      check_equal(s_ccr, expected_flags, "flags C N Z");
      check_equal(s_sp, x"FFF", "SP");
      if verbose then
        report TEST & ": halted after " & integer'image(ran) & " cycles, " & integer'image(seen) &
               " events, load stalls " & integer'image(stalls) & ", other cycles without issue " &
               integer'image(gaps) & ", WB value differed from the held port in " &
               integer'image(transient) & " cycles" severity note;
      end if;
    end procedure;

    variable run_length : natural;
  begin
    check(d_fe_dyn = ENABLE_DYNAMIC_PREDICTOR and d_be_dyn = ENABLE_DYNAMIC_PREDICTOR and
          w_fe_dyn = ENABLE_DYNAMIC_PREDICTOR and w_be_dyn = ENABLE_DYNAMIC_PREDICTOR,
          "ENABLE_DYNAMIC_PREDICTOR did not reach the frontend and backend of both copies");
    check(d_be_sync = USE_SYNC_RF and d_rf_sync = USE_SYNC_RF and
          w_be_sync = USE_SYNC_RF and w_rf_sync = USE_SYNC_RF,
          "USE_SYNC_RF did not reach the backend and register file of both copies");
    check(d_alu_dsp = USE_DSP_SHIFT and w_alu_dsp = USE_DSP_SHIFT,
          "USE_DSP_SHIFT did not reach the ALU of both copies");
    report TEST & ": PROFILE dynamic=" & boolean'image(w_fe_dyn) & " sync_rf=" & boolean'image(w_rf_sync) &
           " dsp_shift=" & boolean'image(w_alu_dsp) & " (read from the elaborated units)" severity note;
    read_image("program.mem", image, ok, bad, msg);
    if not ok then
      report "program.mem line " & integer'image(bad) & ": " & msg.all severity failure;
    end if;

    -- Load both memories with the CPU held in reset.
    in_port <= IN_VALUE;
    rst     <= '1';
    held    := NONE;
    wait for 5 ns;
    preload <= '1';
    w_mw    <= force '1';
    for a in image'range loop
      pa   <= std_logic_vector(to_unsigned(a, ADDR_WIDTH));
      pd   <= image(a);
      w_ma <= force std_logic_vector(to_unsigned(a, ADDR_WIDTH));
      w_md <= force image(a);
      wait for 4 ns;
      edge;
    end loop;
    preload <= '0';
    w_mw    <= release;
    w_ma    <= release;
    w_md    <= release;

    reset_cycle;
    run_to_halt;
    run_length := cycle;
    check_end;
    if PROGRAM = "j5" then
      check(overlapped, "J5: Word 2 was not replayed and consumed while the load owned the port");
      check(stalls > 0, "J5: no load stall");
    end if;
    if PROGRAM = "store_hold" then
      check(transient > 0, "WB never differed from the held port: the hold was not exercised");
    end if;

    -- Warm reset after every possible number of cycles, without reloading.
    if RESET_SWEEP then
      verbose := false;
      for k in 1 to run_length + 2 loop
        reset_cycle;
        for c in 1 to k loop
          step;
        end loop;
        wait for 1 ns;
        cut_store := cut_store + to_integer(unsigned'("" & s_ram_we));
        cut_out   := cut_out   + to_integer(unsigned'("" & s_out_we));
        cut_write := cut_write + to_integer(unsigned'("" & s_rf_we));
        cut_read  := cut_read  + to_integer(unsigned'("" & s_wb_read));
        cut_halt  := cut_halt  + to_integer(unsigned'("" & s_halted));
        reset_cycle;
        run_to_halt;
        check_equal(cycle, run_length, "cycles to halt after a warm reset");
        check_end;
      end loop;
      report TEST & ": " & integer'image(run_length + 2) & " reset positions; reset cancelled " &
             integer'image(cut_store) & " live stores, " & integer'image(cut_out) & " OUT, " &
             integer'image(cut_write) & " register writes, " & integer'image(cut_read) &
             " load replies; " & integer'image(cut_halt) & " resets from halt" severity note;
      check(cut_store = 2 and cut_out = 4 and cut_write > 0 and cut_read = 2 and cut_halt > 0,
            "the reset sweep missed a live transaction");
    end if;

    tb_pass(TEST);
    wait;
  end process main;

end architecture sim;
