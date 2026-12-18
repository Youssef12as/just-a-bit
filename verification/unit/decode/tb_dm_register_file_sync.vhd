-------------------------------------------------------------------------------
-- tb_dm_register_file_sync (VHDL-2008, simulation only): D02, the register
-- file with SYNC_READ = true
--
-- qa_reg and qb_reg must show, after each rising edge, the array words at the
-- ra and rb present before that edge, as the array was before that edge: a
-- write at the same edge is not visible (old data). A model array checks this
-- every cycle. Directed parts: every register through both ports, R0 written
-- like any other, both ports on the same register, a write to the register
-- being read at that same edge (old value now, new value one edge later), and
-- we = '0' leaving the array unchanged. Then seeded random traffic. The
-- combinational outputs qa and qb must stay zero in this mode.
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.cpu_types_pkg.all;
use work.tb_util_pkg.all;
use work.ex_ref_pkg.all;

entity tb_dm_register_file_sync is
end entity tb_dm_register_file_sync;

architecture sim of tb_dm_register_file_sync is
  signal clk            : std_logic := '0';
  signal we             : std_logic := '0';
  signal waddr, ra, rb  : reg_idx_t := "000";
  signal wdata          : word_t := (others => '0');
  signal qa, qb         : word_t;
  signal qa_reg, qb_reg : word_t;
  shared variable rnd   : random_t;
begin
  dut : entity work.register_file
    generic map (SYNC_READ => true)
    port map (clk => clk, we => we, waddr => waddr, wdata => wdata, ra => ra, rb => rb,
              qa => qa, qb => qb, qa_reg => qa_reg, qb_reg => qb_reg);

  main : process
    type regs_t is array (0 to 7) of word_t;
    variable model     : regs_t := (others => (others => 'U'));
    variable want_a    : word_t;
    variable want_b    : word_t;
    variable collide   : natural := 0;
    variable cycles    : natural := 0;

    function r(n : natural) return reg_idx_t is
    begin
      return std_logic_vector(to_unsigned(n, 3));
    end function;

    -- One edge with the given write and reads, then the checks.
    procedure cycle(w : std_logic; wa : natural; wd : word_t; a, b : natural) is
    begin
      we <= w;  waddr <= r(wa);  wdata <= wd;  ra <= r(a);  rb <= r(b);
      wait for 1 ns;
      want_a := model(a);  want_b := model(b);    -- before this edge's write
      if w = '1' and (wa = a or wa = b) then
        collide := collide + 1;
      end if;
      clk <= '1';
      wait for 1 ns;
      if w = '1' then
        model(wa) := wd;
      end if;
      check_equal(qa_reg, want_a, "qa_reg after reading R" & integer'image(a));
      check_equal(qb_reg, want_b, "qb_reg after reading R" & integer'image(b));
      check_equal(qa, x"00000000", "qa must be constant zero with SYNC_READ");
      check_equal(qb, x"00000000", "qb must be constant zero with SYNC_READ");
      wait for 3 ns;
      clk <= '0';
      wait for 5 ns;
      cycles := cycles + 1;
    end procedure;
  begin
    rnd.seed(20264);
    -- Fill every register, R0 included, with a distinct value.
    for k in 0 to 7 loop
      cycle('1', k, std_logic_vector(to_unsigned(16#0A000000# + k * 16#01010101#, 32)), 0, 0);
    end loop;
    -- Every register through both ports, and both ports on one register.
    for k in 0 to 7 loop
      cycle('0', 0, x"00000000", k, 7 - k);
      cycle('0', 0, x"00000000", k, k);
    end loop;
    -- Write the register being read on both ports at the same edge: old now...
    for k in 0 to 7 loop
      cycle('1', k, x"C0DE0000" or std_logic_vector(to_unsigned(k, 32)), k, k);
      -- ...new one edge later.
      cycle('0', 0, x"00000000", k, k);
      check_equal(qa_reg, x"C0DE0000" or std_logic_vector(to_unsigned(k, 32)), "new value one edge later");
    end loop;
    -- A write on one port's register while the other reads a different one.
    cycle('1', 3, x"33333333", 3, 4);
    cycle('1', 4, x"44444444", 3, 4);
    cycle('0', 4, x"FFFFFFFF", 3, 4);              -- we = '0': no change
    check_equal(qb_reg, x"44444444", "R4 after the write");
    cycle('0', 4, x"FFFFFFFF", 4, 4);
    check_equal(qa_reg, x"44444444", "we = '0' must not write");

    for k in 1 to 5000 loop
      if rnd.int(3) = 0 then
        cycle('0', rnd.int(8), rnd.word, rnd.int(8), rnd.int(8));
      else
        cycle('1', rnd.int(8), rnd.word, rnd.int(8), rnd.int(8));
      end if;
    end loop;

    check(collide > 500, "too few same-edge collisions: " & integer'image(collide));
    report "COVERAGE: register_file SYNC_READ cycles=" & integer'image(cycles) &
           " same-edge write/read collisions=" & integer'image(collide);
    tb_pass("tb_dm_register_file_sync");
    wait;
  end process main;
end architecture sim;
