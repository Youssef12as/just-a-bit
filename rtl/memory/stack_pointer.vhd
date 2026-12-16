-------------------------------------------------------------------------------
-- stack_pointer
--
-- 12-bit stack pointer unit with a single SP register driver and a single
-- shared 12-bit add/sub path.
--
-- Contract (docs/interfaces/component_interfaces.md):
--   * Synchronous active-high reset sets sp <= x"FFF".
--   * Priority: rst > fsm_push > (sp_en and not kill_ex2) > hold.
--   * kill_ex2 suppresses EX2 requests only; fsm_push is unaffected by
--     kill_ex2 and overrides any simultaneous EX2 request (single update).
--   * stack_addr is combinational from pre-edge sp:
--       - granted push (fsm_push or surviving EX2 push): sp
--       - granted pop  (surviving EX2 pop):              sp + 1
--       - otherwise (reset or hold):                     sp
--   * Next sp on rising edge:
--       - rst = '1'        -> x"FFF"
--       - granted push     -> sp - 1 (mod 4096)
--       - granted pop      -> sp + 1 (mod 4096)
--       - otherwise        -> hold
--
-- Written in portable synthesizable VHDL-93.
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.cpu_types_pkg.all;

entity stack_pointer is
  port (
    clk        : in  std_logic;
    rst        : in  std_logic;
    sp_en      : in  std_logic;
    is_pop     : in  std_logic;
    fsm_push   : in  std_logic;
    kill_ex2   : in  std_logic;
    sp         : out addr_t;
    stack_addr : out addr_t
  );
end entity stack_pointer;

architecture rtl of stack_pointer is
  constant SP_RESET_VAL : unsigned(ADDR_WIDTH-1 downto 0) := (others => '1');
  constant DELTA_INC    : unsigned(ADDR_WIDTH-1 downto 0) := to_unsigned(1, ADDR_WIDTH);
  constant DELTA_DEC    : unsigned(ADDR_WIDTH-1 downto 0) := (others => '1'); -- -1 mod 4096

  signal sp_reg     : unsigned(ADDR_WIDTH-1 downto 0) := SP_RESET_VAL;
  signal ex2_grant  : std_logic;
  signal eff_en     : std_logic;
  signal eff_is_pop : std_logic;
  signal delta      : unsigned(ADDR_WIDTH-1 downto 0);
  signal sp_next    : unsigned(ADDR_WIDTH-1 downto 0);
begin
  ex2_grant  <= sp_en and (not kill_ex2);
  eff_en     <= (not rst) and (fsm_push or ex2_grant);
  eff_is_pop <= (not rst) and (not fsm_push) and ex2_grant and is_pop;

  delta   <= DELTA_INC when eff_is_pop = '1' else DELTA_DEC;
  sp_next <= sp_reg + delta;

  sp         <= std_logic_vector(sp_reg);
  stack_addr <= std_logic_vector(sp_next) when eff_is_pop = '1' else
                std_logic_vector(sp_reg);

  sp_reg_proc : process (clk)
  begin
    if rising_edge(clk) then
      if rst = '1' then
        sp_reg <= SP_RESET_VAL;
      elsif eff_en = '1' then
        sp_reg <= sp_next;
      end if;
    end if;
  end process sp_reg_proc;
end architecture rtl;
