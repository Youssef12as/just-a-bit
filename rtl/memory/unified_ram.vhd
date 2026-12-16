-------------------------------------------------------------------------------
-- unified_ram
--
-- Single-port synchronous 4096 x 32-bit unified program/data memory.
--
-- Timing contract (docs/interfaces/component_interfaces.md):
--   * Request (we, addr, wdata) stable before the rising edge of cycle T is
--     sampled once.
--   * When we = '0', q updates on the rising edge to the addressed word
--     (1-cycle read latency; no second output register).
--   * When we = '1', ram(addr) is updated on the rising edge and q holds its
--     previous value.
--   * No array reset, no vendor simulation primitives, no file loader.
--
-- Written in portable synthesizable VHDL-93 targeting Cyclone V M10K inference.
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.cpu_types_pkg.all;

entity unified_ram is
  port (
    clk   : in  std_logic;
    we    : in  std_logic;
    addr  : in  addr_t;
    wdata : in  word_t;
    q     : out word_t
  );
end entity unified_ram;

architecture rtl of unified_ram is
  type ram_array_t is array (0 to MEM_DEPTH-1) of word_t;
  signal ram : ram_array_t;
  attribute ramstyle : string;
  attribute ramstyle of ram : signal is "M10K";
begin
  ram_proc : process (clk)
  begin
    if rising_edge(clk) then
      if we = '1' then
        ram(to_integer(unsigned(addr))) <= wdata;
      else
        q <= ram(to_integer(unsigned(addr)));
      end if;
    end if;
  end process ram_proc;
end architecture rtl;
