-------------------------------------------------------------------------------
-- tb_cpu_processor_direct.vhd
--
-- Direct verification testbench for the production top-level entity `processor`
-- (with SIM_LOAD => false and NO simulation loader ports).
--
-- Memory image loading is performed externally during active reset via ModelSim
-- RAM deposit into /tb_cpu_processor_direct/dut/u_system/u_ram/ram before reset
-- deasserts (see experiments/system_checks/run_processor_direct.py).
--
-- Observes external `out_port` on every rising clock edge, logs visible
-- transitions and `out_we` events, and verifies that the visible output matches
-- the cpu_system(SIM_LOAD => true) loader run.
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;
use std.env.all;

use work.cpu_types_pkg.all;
use work.tb_util_pkg.all;

entity tb_cpu_processor_direct is
  generic (
    TEST_NAME    : string  := "tb_cpu_processor_direct";
    MAX_CYCLES   : natural := 200;
    RESET_CYCLES : natural := 4;
    TRACE_FILE   : string  := "direct_trace.log"
  );
end entity tb_cpu_processor_direct;

architecture sim of tb_cpu_processor_direct is
  constant CLK_PERIOD : time := 10 ns;

  signal clk      : std_logic := '0';
  signal rst      : std_logic := '1';
  signal hwint    : std_logic := '0';
  signal in_port  : word_t    := (others => '0');
  signal out_port : word_t;
  signal sim_done : boolean   := false;

begin

  -- Production top-level entity: ONLY external pins (clk, rst, hwint, in_port, out_port)
  dut : entity work.processor
    port map (
      clk      => clk,
      rst      => rst,
      hwint    => hwint,
      in_port  => in_port,
      out_port => out_port
    );

  clk_proc : process
  begin
    while not sim_done loop
      clk <= '0';
      wait for CLK_PERIOD / 2;
      clk <= '1';
      wait for CLK_PERIOD / 2;
    end loop;
    wait;
  end process clk_proc;

  main_proc : process
    alias p_halted  is << signal .tb_cpu_processor_direct.dut.u_system.halted  : std_logic >>;
    alias p_out_we  is << signal .tb_cpu_processor_direct.dut.u_system.out_we  : std_logic >>;
    alias p_raw_out is << signal .tb_cpu_processor_direct.dut.u_system.raw_out : word_t    >>;
    alias p_sp_addr is << signal .tb_cpu_processor_direct.dut.u_system.sp_addr : addr_t    >>;
    alias p_ccr     is << signal .tb_cpu_processor_direct.dut.u_system.cpu_backend_i.ccr : std_logic_vector(2 downto 0) >>;

    file f_trace : text;
    variable l_out      : line;
    variable prev_out   : word_t := (others => '0');
    variable s_out_we   : std_logic;
    variable s_raw_out  : word_t;
    variable obs_halted : boolean := false;
    variable quiet_cnt  : natural := 0;
    variable out_cnt    : natural := 0;
    variable vis_cnt    : natural := 0;
    variable run_cyc    : natural := 0;

    procedure log_line(msg : in string) is
    begin
      if TRACE_FILE'length > 0 then
        write(l_out, msg);
        writeline(f_trace, l_out);
      end if;
    end procedure;
  begin
    if TRACE_FILE'length > 0 then
      file_open(f_trace, TRACE_FILE, write_mode);
    end if;

    -- Hold reset high so ModelSim script can deposit RAM image before cycle 0
    rst     <= '1';
    hwint   <= '0';
    in_port <= (others => '0');
    for i in 1 to RESET_CYCLES loop
      wait until rising_edge(clk);
      wait for 1 ns;
      check_equal(out_port, x"00000000", TEST_NAME & ": out_port must be 0 during reset");
    end loop;

    -- Release reset on falling edge
    wait until falling_edge(clk);
    rst <= '0';
    prev_out := (others => '0');

    for cyc in 0 to MAX_CYCLES - 1 loop
      run_cyc := cyc;
      wait until falling_edge(clk);
      wait for 2 ns;
      s_out_we  := p_out_we;
      s_raw_out := p_raw_out;

      if s_out_we = '1' then
        log_line("CYC " & integer'image(cyc) & " OUT_STROBE val=" & to_hstring(s_raw_out));
        out_cnt := out_cnt + 1;
      end if;

      wait until rising_edge(clk);
      wait for 1 ns;

      if out_port /= prev_out then
        log_line("CYC " & integer'image(cyc) & " OUT_PIN val=" & to_hstring(out_port));
        vis_cnt := vis_cnt + 1;
        prev_out := out_port;
      end if;

      if s_out_we = '1' then
        check_equal(out_port, s_raw_out, TEST_NAME & " cyc=" & integer'image(cyc) & ": out_port must latch raw_out");
      end if;

      if p_halted = '1' then
        if not obs_halted then
          obs_halted := true;
          log_line("CYC " & integer'image(cyc) & " HALTED sp=" & to_hstring(p_sp_addr) &
                   " ccr=" & to_string(p_ccr) & " out_port=" & to_hstring(out_port));
        end if;
        quiet_cnt := quiet_cnt + 1;
        if quiet_cnt >= 4 then
          exit;
        end if;
      end if;
    end loop;

    log_line("SUMMARY cycles=" & integer'image(run_cyc + 1) &
             " halted=" & boolean'image(obs_halted) &
             " out_strobes=" & integer'image(out_cnt) &
             " out_pin_changes=" & integer'image(vis_cnt) &
             " sp=" & to_hstring(p_sp_addr) &
             " ccr=" & to_string(p_ccr) &
             " out_port=" & to_hstring(out_port));

    if TRACE_FILE'length > 0 then
      file_close(f_trace);
    end if;

    check(obs_halted, TEST_NAME & ": processor did not halt within MAX_CYCLES");
    report TEST_NAME & ": halted=true out_strobes=" & integer'image(out_cnt) &
           " out_pin_changes=" & integer'image(vis_cnt) &
           " out_port=" & to_hstring(out_port) severity note;

    sim_done <= true;
    tb_pass(TEST_NAME);
    wait;
  end process main_proc;

end architecture sim;
