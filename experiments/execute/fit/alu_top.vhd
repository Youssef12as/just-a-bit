-- Fitting wrapper: execute_alu between input and output registers. VHDL-93.
library ieee;
use ieee.std_logic_1164.all;

use work.cpu_types_pkg.all;
use work.isa_pkg.all;

entity top is
  port (
    clk               : in  std_logic;
    a, b, in_port     : in  word_t;
    alu_op            : in  alu_op_t;
    is_inc, is_input  : in  std_logic;
    y                 : out word_t;
    flags             : out std_logic_vector(3 downto 0)
  );
end entity top;

architecture rtl of top is
  signal a_q, b_q, in_q, y_d : word_t;
  signal op_q                : alu_op_t;
  signal inc_q, input_q      : std_logic;
  signal flags_d             : std_logic_vector(3 downto 0);
begin

  u_alu : entity work.execute_alu
    port map (a_fwd => a_q, b_fwd => b_q, in_port => in_q, alu_op => op_q, is_inc => inc_q,
              is_input => input_q, y => y_d, z => flags_d(3), n => flags_d(2), c => flags_d(1),
              carry_hold => flags_d(0));

  process (clk)
  begin
    if rising_edge(clk) then
      a_q <= a;  b_q <= b;  in_q <= in_port;  op_q <= alu_op;  inc_q <= is_inc;  input_q <= is_input;
      y <= y_d;  flags <= flags_d;
    end if;
  end process;

end architecture rtl;
