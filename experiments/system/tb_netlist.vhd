-------------------------------------------------------------------------------
-- tb_netlist (VHDL-2008, simulation only): post-fit netlist against the RTL
--
-- netlist.processor is the netlist Quartus wrote after fitting, with the
-- program in its RAM initialization. ref is the RTL cpu_system, loaded with
-- the same program. Both get the same random input port and interrupt pulses.
-- OUT.PORT must agree in every cycle.
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;
library netlist;

use work.cpu_types_pkg.all;
use work.tb_util_pkg.all;
use work.mem_image_pkg.all;

entity tb_netlist is
end entity tb_netlist;

architecture sim of tb_netlist is
  constant MAX_CYCLES : positive := 20000;
  constant PULSE_GAP  : positive := 61;
  signal clk, rst, hwint, preload : std_logic := '0';
  signal in_port, pd              : word_t := (others => '0');
  signal pa                       : addr_t := (others => '0');
  signal out_ref, out_net         : word_t;
begin

  ref : entity work.cpu_system
    generic map (SIM_LOAD => true)
    port map (clk => clk, rst => rst, hwint => hwint, in_port => in_port, out_port => out_ref,
              preload => preload, pa => pa, pd => pd);

  net : entity netlist.processor
    port map (clk => clk, rst => rst, hwint => hwint, in_port => in_port, out_port => out_net);

  main : process
    alias halted is << signal ref.halted : std_logic >>;
    alias out_we is << signal ref.out_we : std_logic >>;
    alias push   is << signal ref.fsm_push : std_logic >>;
    variable image : image_t;
    variable ok    : boolean;
    variable bad   : natural;
    variable msg   : line;
    variable random : unsigned(31 downto 0) := x"2C2C0001";
    variable cycle, outs, entries, quiet : natural := 0;

    procedure tick is
    begin
      wait for 5 ns;
      clk <= '1';
      wait for 5 ns;
      clk <= '0';
    end procedure;
  begin
    read_image("program.mem", image, ok, bad, msg);
    if not ok then
      report "program.mem: " & msg.all severity failure;
    end if;
    rst     <= '1';
    preload <= '1';
    for a in image'range loop
      pa <= std_logic_vector(to_unsigned(a, ADDR_WIDTH));
      pd <= image(a);
      tick;
    end loop;
    preload <= '0';
    tick;
    rst <= '0';

    while quiet < 20 loop
      check(cycle < MAX_CYCLES, "the program does not halt");
      random  := random xor shift_left(random, 13);
      random  := random xor shift_right(random, 17);
      random  := random xor shift_left(random, 5);
      in_port <= std_logic_vector(random);
      hwint   <= '1' when cycle mod PULSE_GAP = PULSE_GAP - 1 else '0';
      wait for 4 ns;
      if out_we = '1' then outs := outs + 1; end if;
      if push = '1' then entries := entries + 1; end if;
      if halted = '1' then quiet := quiet + 1; end if;
      tick;
      check_equal(out_net, out_ref, "OUT.PORT of the netlist after cycle " & integer'image(cycle));
      cycle := cycle + 1;
    end loop;
    check(outs > 300 and entries > 10, "too little activity");
    report "tb_netlist: " & integer'image(cycle) & " cycles equal, " & integer'image(outs) &
           " OUT, " & integer'image(entries) & " interrupt entries" severity note;
    tb_pass("tb_netlist");
    wait;
  end process main;
end architecture sim;
