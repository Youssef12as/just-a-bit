-------------------------------------------------------------------------------
-- tb_ex_operand_select: forwarding multiplexers (docs/phases/02A/claude.md C2)
--
-- All 16 select pairs with seven distinct words, then a walking one through
-- every bit of every input, then random words. A and B must be independent.
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.cpu_types_pkg.all;
use work.tb_util_pkg.all;
use work.ex_ref_pkg.all;

entity tb_ex_operand_select is
end entity tb_ex_operand_select;

architecture sim of tb_ex_operand_select is

  constant SEED : positive := 20261;

  -- Input order: 0 a_seed, 1 b_seed, 2 ex2_alu, 3 mem_alu, 4 wb_data.
  type inputs_t is array (0 to 4) of word_t;
  constant DISTINCT : inputs_t :=
    (x"A0A0A0A0", x"0B0B0B0B", x"12345678", x"89ABCDEF", x"DEADBEEF");

  -- Input chosen by each select code.
  type route_t is array (0 to 3) of natural;
  constant ROUTE_A : route_t := (0, 2, 3, 4);
  constant ROUTE_B : route_t := (1, 2, 3, 4);

  signal d            : inputs_t := DISTINCT;
  signal fa, fb       : std_logic_vector(1 downto 0) := "00";
  signal a_fwd, b_fwd : word_t;

  shared variable rnd : random_t;

begin

  dut : entity work.operand_select
    port map (a_seed => d(0), b_seed => d(1), fa => fa, fb => fb, ex2_alu => d(2),
              mem_alu => d(3), wb_data => d(4), a_fwd => a_fwd, b_fwd => b_fwd);

  main : process
    variable vectors : natural := 0;

    procedure check_all(what : string) is
    begin
      for s in 0 to 15 loop
        fa <= std_logic_vector(to_unsigned(s / 4, 2));
        fb <= std_logic_vector(to_unsigned(s mod 4, 2));
        wait for 10 ps;
        check_equal(a_fwd, d(ROUTE_A(s / 4)),   what & " a_fwd fa=" & to_string(fa) & " fb=" & to_string(fb));
        check_equal(b_fwd, d(ROUTE_B(s mod 4)), what & " b_fwd fa=" & to_string(fa) & " fb=" & to_string(fb));
        vectors := vectors + 1;
      end loop;
    end procedure;
  begin
    check_all("distinct words");
    for i in inputs_t'range loop
      for b in word_t'range loop
        d <= (others => (others => '0'));
        d(i)(b) <= '1';
        check_all("walking one input " & integer'image(i) & " bit " & integer'image(b));
      end loop;
    end loop;
    rnd.seed(SEED);
    for k in 1 to 500 loop
      for i in inputs_t'range loop d(i) <= rnd.word; end loop;
      check_all("random seed " & integer'image(SEED) & " set " & integer'image(k));
    end loop;
    report "COVERAGE: operand_select vectors=" & integer'image(vectors);
    tb_pass("tb_ex_operand_select");
    wait;
  end process main;

end architecture sim;
