-------------------------------------------------------------------------------
-- branch_predictor: one global 2-bit predictor for JZ, JN and JC
--
-- Used only when cpu_frontend has ENABLE_DYNAMIC_PREDICTOR = true. The static
-- build does not instantiate it.
--
--   * One state for the whole program: every conditional branch reads it and
--     trains it, whatever its address.
--   * 11 strong taken, 10 weak taken, 01 weak not taken, 00 strong not taken.
--     Taken is bit 1 of the state.
--   * The FSM of the course slide (Dynamic Branch Prediction, 2-bit predictor):
--
--       state   taken   not taken
--        11      11        10
--        10      11        00
--        01      11        00
--        00      01        00
--
--   * Reset sets 01 and wins over an update.
--   * rd_taken is bit 1 of the registered state, for the branch in ID. It
--     always reflects every older branch: a branch issues at least two cycles
--     after the one before it and the backend never stalls, so only the older
--     branch resolving in EX2 in that same cycle is not yet in the state. If
--     that branch was mispredicted it redirects, and the younger one does not
--     issue in that cycle. If it was predicted correctly its update cannot
--     change bit 1 (11 -T-> 11, 10 -T-> 11, 01 -N-> 00, 00 -N-> 00).
--
-- Contract: docs/phases/02D/interface.md, "Fetch and recovery", and release 014.
-- VHDL-93, no vendor primitives.
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;

use work.cpu_types_pkg.all;

entity branch_predictor is
  port (
    clk       : in  std_logic;
    rst       : in  std_logic;
    -- Lookup, for the header whose Word 2 is arriving
    rd_taken  : out std_logic;
    -- Training, for the conditional branch resolving in EX2
    upd_en    : in  std_logic;
    upd_taken : in  std_logic
  );
end entity branch_predictor;

architecture rtl of branch_predictor is
  constant WEAK_NOT_TAKEN : bp_counter_t := "01";
  signal state      : bp_counter_t := WEAK_NOT_TAKEN;
  signal next_state : bp_counter_t;
begin

  fsm_next : process (state, upd_taken)
  begin
    if upd_taken = '1' then
      if state = "00" then
        next_state <= "01";
      else
        next_state <= "11";
      end if;
    else
      if state = "11" then
        next_state <= "10";
      else
        next_state <= "00";
      end if;
    end if;
  end process fsm_next;

  rd_taken <= state(1);

  train : process (clk)
  begin
    if rising_edge(clk) then
      if rst = '1' then
        state <= WEAK_NOT_TAKEN;
      elsif upd_en = '1' then
        state <= next_state;
      end if;
    end if;
  end process train;

end architecture rtl;
