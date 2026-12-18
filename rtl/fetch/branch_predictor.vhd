-------------------------------------------------------------------------------
-- branch_predictor: eight 2-bit saturating counters for JZ, JN and JC
--
-- Used only when cpu_frontend has ENABLE_DYNAMIC_PREDICTOR = true. The static
-- build does not instantiate it.
--
--   * Entry i belongs to every header at a word address P with P mod 8 = i.
--   * 00 and 01 predict sequential, 10 and 11 predict the target: taken is
--     bit 1 of the entry.
--   * Reset sets every entry to 01 and wins over an update.
--   * An update moves the entry one step toward 11 for a taken branch and one
--     step toward 00 for a branch that was not taken, and stays at the ends.
--     It starts from the entry as it is now, not from the old prediction.
--   * The read is combinational from the registered entries, so a read and an
--     update of the same entry in one cycle return the entry before the update.
--
-- Contract: docs/phases/02D/interface.md, "Fetch and recovery".
-- VHDL-93, no vendor primitives.
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.cpu_types_pkg.all;

entity branch_predictor is
  port (
    clk       : in  std_logic;
    rst       : in  std_logic;
    -- Lookup, for the header whose Word 2 is arriving
    rd_idx    : in  std_logic_vector(2 downto 0);
    rd_taken  : out std_logic;
    -- Training, for the conditional branch resolving in EX2
    upd_en    : in  std_logic;
    upd_idx   : in  std_logic_vector(2 downto 0);
    upd_taken : in  std_logic
  );
end entity branch_predictor;

architecture rtl of branch_predictor is
  constant WEAK_NOT_TAKEN : bp_counter_t := "01";
  signal table : bp_table_t := (others => WEAK_NOT_TAKEN);
begin

  -- Compared as bits: no numeric_std warning while rd_idx is still 'U' at
  -- time 0. Synthesizes to the same 8-to-1 multiplexer.
  read : process (table, rd_idx)
  begin
    rd_taken <= '0';
    for i in table'range loop
      if rd_idx = std_logic_vector(to_unsigned(i, 3)) then
        rd_taken <= table(i)(1);
      end if;
    end loop;
  end process read;

  train : process (clk)
    variable entry : unsigned(1 downto 0);
  begin
    if rising_edge(clk) then
      if rst = '1' then
        table <= (others => WEAK_NOT_TAKEN);
      elsif upd_en = '1' then
        entry := unsigned(table(to_integer(unsigned(upd_idx))));
        if upd_taken = '1' and entry /= "11" then
          table(to_integer(unsigned(upd_idx))) <= std_logic_vector(entry + 1);
        elsif upd_taken = '0' and entry /= "00" then
          table(to_integer(unsigned(upd_idx))) <= std_logic_vector(entry - 1);
        end if;
      end if;
    end if;
  end process train;

end architecture rtl;
