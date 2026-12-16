-------------------------------------------------------------------------------
-- dependency_id: load-use stall and forwarding selects, decided in ID
--
-- Combinational. Compares the two source fields of the instruction in ID with
-- the destinations currently in EX1, EX2 and MEM. The three comparisons per
-- source serve both the load check and the select. The integrator registers
-- fa_next/fb_next with the operands on a real issue, so each select names
-- where the producer will be one cycle later, when the consumer is in EX1:
--
--   producer now   select   EX1 data input next cycle
--   EX1            01       ex2_alu
--   EX2            10       mem_alu
--   MEM            11       wb_data  (also carries load data)
--   none           00       captured seed (RF, or the RF WB-to-ID bypass)
--
-- Rules (docs/interfaces/component_interfaces.md, "Handoff from ID to EX1"):
--   * The youngest live writer wins. R0 is an ordinary register.
--   * An unused source selects 00 and never stalls.
--   * A used match with a load in EX1 or EX2 stalls. A load in MEM does not.
--   * While stalled both selects are 00; nothing is issued in that cycle.
--   * swap_step = '1' only for SWAP step 1 (the caller qualifies it with
--     IS_SWP). It hides the EX1 producer, which is step 0, from source A only.
--
-- ex1_we/ex2_we/mem_we must be the live RegWrite controls: '0' for bubbles and
-- squashed instructions. VHDL-93.
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;

use work.cpu_types_pkg.all;

entity dependency_id is
  port (
    -- Instruction in ID
    ra        : in  reg_idx_t;
    rb        : in  reg_idx_t;
    uses_ra   : in  std_logic;
    uses_rb   : in  std_logic;
    swap_step : in  std_logic;
    -- Older instructions
    ex1_rd    : in  reg_idx_t;
    ex2_rd    : in  reg_idx_t;
    mem_rd    : in  reg_idx_t;
    ex1_we    : in  std_logic;
    ex2_we    : in  std_logic;
    mem_we    : in  std_logic;
    ex1_load  : in  std_logic;
    ex2_load  : in  std_logic;
    -- Decisions
    stall     : out std_logic;
    fa_next   : out std_logic_vector(1 downto 0);
    fb_next   : out std_logic_vector(1 downto 0)
  );
end entity dependency_id;

architecture rtl of dependency_id is

  -- '1' when a used source names the destination of a live writer.
  function hit(used : std_logic; src : reg_idx_t;
               we   : std_logic; dst : reg_idx_t) return std_logic is
  begin
    if used = '1' and we = '1' and src = dst then
      return '1';
    end if;
    return '0';
  end function hit;

  signal a_ex1, a_ex2, a_mem : std_logic;
  signal b_ex1, b_ex2, b_mem : std_logic;
  signal stall_i             : std_logic;

begin

  a_ex1 <= hit(uses_ra, ra, ex1_we, ex1_rd);
  a_ex2 <= hit(uses_ra, ra, ex2_we, ex2_rd);
  a_mem <= hit(uses_ra, ra, mem_we, mem_rd);
  b_ex1 <= hit(uses_rb, rb, ex1_we, ex1_rd);
  b_ex2 <= hit(uses_rb, rb, ex2_we, ex2_rd);
  b_mem <= hit(uses_rb, rb, mem_we, mem_rd);

  stall_i <= ((a_ex1 or b_ex1) and ex1_load) or
             ((a_ex2 or b_ex2) and ex2_load);
  stall   <= stall_i;

  fa_next <= "00" when stall_i = '1' else
             "01" when a_ex1 = '1' and swap_step = '0' else
             "10" when a_ex2 = '1' else
             "11" when a_mem = '1' else
             "00";

  fb_next <= "00" when stall_i = '1' else
             "01" when b_ex1 = '1' else
             "10" when b_ex2 = '1' else
             "11" when b_mem = '1' else
             "00";

end architecture rtl;
