-------------------------------------------------------------------------------
-- tb_ex_alu_series: internal pass-through of the series ALU (C3)
--
-- The production ALU has no result multiplexer, so two internal properties
-- carry its correctness:
--   * outside SHR/SHL, the shifter passes a_fwd unchanged for any b_fwd;
--   * on SHR/SHL, the adder passes the shifter output unchanged.
-- Observed through VHDL-2008 external names. This test belongs to
-- rtl/execute/execute_alu.vhd only, not to the experimental candidates.
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.cpu_types_pkg.all;
use work.isa_pkg.all;
use work.tb_util_pkg.all;
use work.ex_ref_pkg.all;

entity tb_ex_alu_series is
  generic (USE_DSP_SHIFT : boolean := false);   -- which shifter (Phase 2D)
end entity tb_ex_alu_series;

architecture sim of tb_ex_alu_series is

  constant SEED    : positive := 20263;
  constant VECTORS : positive := 50000;

  signal a_fwd, b_fwd, in_port : word_t := (others => '0');
  signal alu_op                : alu_op_t := ALU_ADD;
  signal is_inc, is_input      : std_logic := '0';
  signal y                     : word_t;
  signal z, n, c, carry_hold   : std_logic;

  shared variable rnd : random_t;

begin

  dut : entity work.execute_alu
    generic map (USE_DSP_SHIFT => USE_DSP_SHIFT)
    port map (a_fwd => a_fwd, b_fwd => b_fwd, in_port => in_port, alu_op => alu_op,
              is_inc => is_inc, is_input => is_input, y => y, z => z, n => n, c => c,
              carry_hold => carry_hold);

  main : process
    alias shifted is << signal dut.shifted : word_t >>;
    alias y_op    is << signal dut.y_op : word_t >>;
    variable shifts, others_seen : natural := 0;
  begin
    rnd.seed(SEED);
    for k in 1 to VECTORS loop
      alu_op <= std_logic_vector(to_unsigned(rnd.int(8), 3));
      a_fwd <= rnd.word;  b_fwd <= rnd.word;  in_port <= rnd.word;
      is_inc <= rnd.bit1;  is_input <= rnd.bit1;
      if rnd.int(2) = 0 then
        b_fwd(15 downto 0) <= std_logic_vector(to_unsigned(rnd.int(34), 16));
      end if;
      wait for 10 ps;
      if alu_op = ALU_SHR or alu_op = ALU_SHL then
        check_equal(y, shifted, "adder changed a shifted value, vector " & integer'image(k));
        check_equal(y_op, x"00000000", "second operand active on a shift, vector " & integer'image(k));
        shifts := shifts + 1;
      else
        check_equal(shifted, a_fwd, "shifter changed A on op " & to_string(alu_op) & " b=" & to_hstring(b_fwd));
        others_seen := others_seen + 1;
      end if;
    end loop;
    report "COVERAGE: alu_series shifts=" & integer'image(shifts) & " non-shifts=" & integer'image(others_seen);
    tb_pass("tb_ex_alu_series");
    wait;
  end process main;

end architecture sim;
