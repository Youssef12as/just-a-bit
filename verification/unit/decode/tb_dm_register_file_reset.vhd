-------------------------------------------------------------------------------
-- tb_dm_register_file_reset (VHDL-2008, simulation only): register reset
--
-- Run with SYNC_READ false and true (tests.tcl registers both).
--
--   1. Power-up: before the first reset nothing is promised (the bench only
--      logs what it sees).
--   2. Cold reset: every register reads 0. SYNC_READ = false: qa and qb are 0
--      for R0..R7. SYNC_READ = true: va and vb are '0' for R0..R7 (the caller
--      substitutes 0); the array is not cleared.
--   3. Writes: R0 is writable like any other register. A written register
--      reads its value (false: qa/qb, same-edge write-through; true:
--      qa_reg/qb_reg one edge later) and becomes valid. A write does not
--      validate any other register.
--   4. Same-edge write to a register not yet valid (true): va stays '0' until
--      the edge; the caller's WB bypass supplies the value at that edge.
--   5. Repeated reset after writes: every register reads 0 again (false) or
--      is invalid again (true), with old data still in the array.
--   6. A write after the repeated reset is seen again.
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.cpu_types_pkg.all;
use work.tb_util_pkg.all;

entity tb_dm_register_file_reset is
  generic (SYNC_READ : boolean := false);
end entity tb_dm_register_file_reset;

architecture sim of tb_dm_register_file_reset is
  signal clk            : std_logic := '0';
  signal rst            : std_logic := '0';
  signal we             : std_logic := '0';
  signal waddr, ra, rb  : reg_idx_t := "000";
  signal wdata          : word_t := (others => '0');
  signal qa, qb         : word_t;
  signal qa_reg, qb_reg : word_t;
  signal va, vb         : std_logic;
  signal done           : boolean := false;

  function r(n : natural) return reg_idx_t is
  begin
    return std_logic_vector(to_unsigned(n, 3));
  end function;

  function val(n : natural) return word_t is
  begin
    -- A5nnnnnn: bit 31 set, a different value per register.
    return x"A5" & std_logic_vector(to_unsigned(n * 16#010101#, 24));
  end function;
begin
  clk <= not clk after 5 ns when not done else '0';

  dut : entity work.register_file
    generic map (SYNC_READ => SYNC_READ)
    port map (clk => clk, rst => rst, we => we, waddr => waddr, wdata => wdata,
              ra => ra, rb => rb, qa => qa, qb => qb, qa_reg => qa_reg, qb_reg => qb_reg,
              va => va, vb => vb);

  main : process
    constant TAG : string := "tb_dm_register_file_reset(SYNC_READ=" & boolean'image(SYNC_READ) & ")";

    -- Both ports on register n, after the last edge: zero (or invalid) expected.
    procedure expect_zero(n : natural; what : string) is
    begin
      ra <= r(n);  rb <= r(n);
      wait for 1 ns;
      if SYNC_READ then
        check(va = '0' and vb = '0', TAG & " " & what & ": R" & integer'image(n) & " still valid");
      else
        check_equal(qa, x"00000000", TAG & " " & what & ": qa R" & integer'image(n));
        check_equal(qb, x"00000000", TAG & " " & what & ": qb R" & integer'image(n));
      end if;
    end procedure;

    -- Register n holds v: false reads it at once, true one edge after the address.
    procedure expect_value(n : natural; v : word_t; what : string) is
    begin
      ra <= r(n);  rb <= r(n);
      wait for 1 ns;
      if SYNC_READ then
        check(va = '1' and vb = '1', TAG & " " & what & ": R" & integer'image(n) & " not valid");
        wait until rising_edge(clk);
        wait for 1 ns;
        check_equal(qa_reg, v, TAG & " " & what & ": qa_reg R" & integer'image(n));
        check_equal(qb_reg, v, TAG & " " & what & ": qb_reg R" & integer'image(n));
      else
        check_equal(qa, v, TAG & " " & what & ": qa R" & integer'image(n));
        check_equal(qb, v, TAG & " " & what & ": qb R" & integer'image(n));
      end if;
    end procedure;

    procedure write_reg(n : natural; v : word_t) is
    begin
      we <= '1';  waddr <= r(n);  wdata <= v;
      wait until rising_edge(clk);
      wait for 1 ns;
      we <= '0';
    end procedure;

    procedure reset(cycles : positive) is
    begin
      rst <= '1';
      for i in 1 to cycles loop
        wait until rising_edge(clk);
      end loop;
      wait for 1 ns;
      rst <= '0';
    end procedure;
  begin
    -- 1. Power-up, before any reset: logged only.
    ra <= r(7);  rb <= r(0);
    wait for 1 ns;
    report TAG & ": before the first reset qa=" & to_hstring(qa) & " va=" & std_logic'image(va)
      severity note;

    -- 2. Cold reset, one cycle.
    reset(1);
    for n in 0 to 7 loop
      expect_zero(n, "cold reset");
    end loop;

    -- 3. Writes, R0 first; other registers stay zero/invalid.
    write_reg(0, val(0));
    expect_value(0, val(0), "R0 written");
    for n in 1 to 7 loop
      expect_zero(n, "after writing R0");
    end loop;
    for n in 1 to 7 loop
      write_reg(n, val(n));
    end loop;
    for n in 0 to 7 loop
      expect_value(n, val(n), "all written");
    end loop;

    -- Two ports on different registers at once.
    ra <= r(3);  rb <= r(6);
    wait for 1 ns;
    if SYNC_READ then
      check(va = '1' and vb = '1', TAG & ": R3/R6 valid");
      wait until rising_edge(clk);
      wait for 1 ns;
      check_equal(qa_reg, val(3), TAG & ": qa_reg R3 with rb=R6");
      check_equal(qb_reg, val(6), TAG & ": qb_reg R6 with ra=R3");
    else
      check_equal(qa, val(3), TAG & ": qa R3 with rb=R6");
      check_equal(qb, val(6), TAG & ": qb R6 with ra=R3");
    end if;

    -- 5. Repeated reset (two cycles), then every register is zero/invalid again.
    reset(2);
    for n in 0 to 7 loop
      expect_zero(n, "repeated reset");
    end loop;

    -- 4. Same-edge write to an invalid register.
    ra <= r(5);  rb <= r(5);
    we <= '1';  waddr <= r(5);  wdata <= x"12345678";
    wait for 1 ns;
    if SYNC_READ then
      check(va = '0', TAG & ": R5 valid before its first write after reset");
    else
      check_equal(qa, x"12345678", TAG & ": write-through to R5 at the edge of its write");
    end if;
    wait until rising_edge(clk);
    wait for 1 ns;
    we <= '0';
    -- 6. Seen after the edge; other registers still zero/invalid.
    expect_value(5, x"12345678", "write after repeated reset");
    expect_zero(4, "neighbour of R5");
    expect_zero(6, "neighbour of R5");

    -- Reset in the same cycle as a write: reset wins (the CPU never does this,
    -- it holds we = '0' under reset).
    rst <= '1';  we <= '1';  waddr <= r(2);  wdata <= x"FFFFFFFF";
    wait until rising_edge(clk);
    wait for 1 ns;
    rst <= '0';  we <= '0';
    expect_zero(2, "reset with a write");
    expect_zero(5, "reset with a write");

    done <= true;
    tb_pass(TAG);
    wait;
  end process main;
end architecture sim;
