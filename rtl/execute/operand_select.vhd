-------------------------------------------------------------------------------
-- operand_select: EX1 forwarding multiplexers
--
-- Combinational. The selects were decided in ID by dependency_id and
-- registered with the operands:
--   00 captured seed, 01 EX1/EX2 result, 10 EX2/MEM result, 11 WB data.
--
-- b_seed already holds the immediate or CALL return address when the operation
-- needs one, so there is no immediate multiplexer here. b_fwd is also the
-- store payload for STD, PUSH and CALL, before any ALU-specific selection.
-- VHDL-93.
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;

use work.cpu_types_pkg.all;

entity operand_select is
  port (
    a_seed  : in  word_t;
    b_seed  : in  word_t;
    fa      : in  std_logic_vector(1 downto 0);
    fb      : in  std_logic_vector(1 downto 0);
    ex2_alu : in  word_t;
    mem_alu : in  word_t;
    wb_data : in  word_t;
    a_fwd   : out word_t;
    b_fwd   : out word_t
  );
end entity operand_select;

architecture rtl of operand_select is
begin

  with fa select a_fwd <=
    a_seed  when "00",
    ex2_alu when "01",
    mem_alu when "10",
    wb_data when others;

  with fb select b_fwd <=
    b_seed  when "00",
    ex2_alu when "01",
    mem_alu when "10",
    wb_data when others;

end architecture rtl;
