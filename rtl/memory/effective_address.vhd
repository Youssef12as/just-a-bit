-------------------------------------------------------------------------------
-- effective_address
--
-- Purely combinational 12-bit effective address adder for LDD and STD:
--   ea = (base(11 downto 0) + offset12) mod 4096.
-- High bits base(31 downto 12) are ignored.
--
-- Interface contract: docs/interfaces/component_interfaces.md
--
-- Written in portable synthesizable VHDL-93.
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.cpu_types_pkg.all;

entity effective_address is
  port (
    base     : in  word_t;
    offset12 : in  addr_t;
    ea       : out addr_t
  );
end entity effective_address;

architecture rtl of effective_address is
begin
  ea <= std_logic_vector(unsigned(base(ADDR_WIDTH-1 downto 0)) + unsigned(offset12));
end architecture rtl;
