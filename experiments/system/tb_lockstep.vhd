-------------------------------------------------------------------------------
-- tb_lockstep (VHDL-2008, simulation only): variant RTL against production RTL
--
-- reference.cpu_system is the production source, work.cpu_system the variant,
-- whose register file returns X for an undefined read during a write. Both run
-- the same random program with random input, interrupts and warm resets. Every
-- issue, OUT and RAM write must agree in every cycle. The coverage counts come
-- from the reference: they show which register collisions really happened.
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;
library reference;

use work.cpu_types_pkg.all;
use work.tb_util_pkg.all;
use work.mem_image_pkg.all;

entity tb_lockstep is
  generic (CYCLES : positive := 60000);
end entity tb_lockstep;

architecture sim of tb_lockstep is
  signal clk, rst, hwint, preload : std_logic := '0';
  signal in_port, pd              : word_t := (others => '0');
  signal pa                       : addr_t := (others => '0');
  signal out_ref, out_dut         : word_t;
begin

  ref : entity reference.cpu_system
    generic map (SIM_LOAD => true)
    port map (clk => clk, rst => rst, hwint => hwint, in_port => in_port, out_port => out_ref,
              preload => preload, pa => pa, pd => pd);

  dut : entity work.cpu_system
    generic map (SIM_LOAD => true)
    port map (clk => clk, rst => rst, hwint => hwint, in_port => in_port, out_port => out_dut,
              preload => preload, pa => pa, pd => pd);

  main : process
    alias r_issue  is << signal ref.issue : std_logic >>;
    alias d_issue  is << signal dut.issue : std_logic >>;
    alias r_halted is << signal ref.halted : std_logic >>;
    alias d_halted is << signal dut.halted : std_logic >>;
    alias r_we     is << signal ref.mw : std_logic >>;
    alias d_we     is << signal dut.mw : std_logic >>;
    alias r_addr   is << signal ref.ma : addr_t >>;
    alias d_addr   is << signal dut.ma : addr_t >>;
    alias r_data   is << signal ref.md : word_t >>;
    alias d_data   is << signal dut.md : word_t >>;
    -- Register file traffic of the reference
    alias rf_we    is << signal ref.cpu_backend_i.rf_we : std_logic >>;
    alias wb_write is << signal ref.cpu_backend_i.wb_reg_write : std_logic >>;
    alias wb_rd    is << signal ref.cpu_backend_i.wb_rd : reg_idx_t >>;
    alias ra       is << signal ref.cpu_backend_i.ra : reg_idx_t >>;
    alias rb       is << signal ref.cpu_backend_i.rb : reg_idx_t >>;
    alias uses_ra  is << signal ref.cpu_backend_i.uses_ra : std_logic >>;
    alias uses_rb  is << signal ref.cpu_backend_i.uses_rb : std_logic >>;

    type count_t is array (0 to NUM_REGS-1) of natural;
    variable only_a, only_b, both, no_write : count_t := (others => 0);
    variable neither, repeated, cancelled, resets, entries, writes : natural := 0;
    variable last_write : integer := -1;
    variable hit_a, hit_b : boolean;
    variable image  : image_t;
    variable ok     : boolean;
    variable bad    : natural;
    variable msg    : line;
    variable random : unsigned(31 downto 0) := x"2C2C0001";
    variable t      : natural;

    procedure tick is
    begin
      wait for 5 ns;
      clk <= '1';
      wait for 5 ns;
      clk <= '0';
    end procedure;

    procedure covered(what : string; counts : count_t) is
      variable text : line;
    begin
      write(text, "tb_lockstep: " & what & ", R0 to R7:");
      for r in counts'range loop
        write(text, " " & integer'image(counts(r)));
        check(counts(r) > 0, "no collision of kind '" & what & "' for R" & integer'image(r));
      end loop;
      report text.all severity note;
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

    for cycle in 0 to CYCLES-1 loop
      random  := random xor shift_left(random, 13);
      random  := random xor shift_right(random, 17);
      random  := random xor shift_left(random, 5);
      in_port <= std_logic_vector(random);
      hwint   <= '1' when random(11 downto 6) = 0 else '0';
      rst     <= '1' when cycle > 100 and (random(22 downto 12) = 0 or r_halted = '1') else '0';
      wait for 4 ns;

      check(d_issue = r_issue, "issue in cycle " & integer'image(cycle));
      check(d_halted = r_halted, "halted in cycle " & integer'image(cycle));
      check(d_we = r_we, "RAM write in cycle " & integer'image(cycle));
      if r_we = '1' then
        writes := writes + 1;
        check_equal(d_addr, r_addr, "RAM address in cycle " & integer'image(cycle));
        check_equal(d_data, r_data, "RAM data in cycle " & integer'image(cycle));
      end if;

      hit_a := uses_ra = '1' and ra = wb_rd;
      hit_b := uses_rb = '1' and rb = wb_rd;
      t     := to_integer(unsigned(wb_rd)) when not is_x(wb_rd) else 0;
      if r_issue = '1' and rf_we = '1' then
        if hit_a and hit_b then both(t) := both(t) + 1;
        elsif hit_a then only_a(t) := only_a(t) + 1;
        elsif hit_b then only_b(t) := only_b(t) + 1;
        else neither := neither + 1;
        end if;
      elsif r_issue = '1' and (hit_a or hit_b) then
        no_write(t) := no_write(t) + 1;   -- the address matches, but WE is 0
      end if;
      if rf_we = '1' then
        if last_write = t then repeated := repeated + 1; end if;
        last_write := t;
      else
        last_write := -1;
      end if;
      if rst = '1' then
        resets := resets + 1;
        if wb_write = '1' then cancelled := cancelled + 1; end if;
      end if;
      tick;
      check_equal(out_dut, out_ref, "OUT.PORT after cycle " & integer'image(cycle));
    end loop;

    covered("write and read on port A only", only_a);
    covered("write and read on port B only", only_b);
    covered("write and read on both ports", both);
    covered("same address without write", no_write);
    check(neither > 0 and repeated > 0 and cancelled > 0 and writes > 0, "a case is not covered");
    report "tb_lockstep: " & integer'image(CYCLES) & " cycles equal, " & integer'image(writes) &
           " RAM writes, " & integer'image(neither) & " register writes without a match, " &
           integer'image(repeated) & " repeated writes, " & integer'image(resets) & " resets, " &
           integer'image(cancelled) & " cancelled register writes" severity note;
    tb_pass("tb_lockstep");
    wait;
  end process main;
end architecture sim;
