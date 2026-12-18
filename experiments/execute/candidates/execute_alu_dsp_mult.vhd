-------------------------------------------------------------------------------
-- execute_alu candidate: full multiplier shifter
--
-- Shifts by multiplying by a power of two, in series with the adder. Standard
-- numeric_std multiplication; Quartus infers three DSP blocks.
-- EXPERIMENT ONLY. Same entity and behaviour as rtl/execute/execute_alu.vhd.
-- VHDL-93.
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.cpu_types_pkg.all;
use work.isa_pkg.all;

entity execute_alu is
  -- Declared so that cpu_backend's generic map also binds this candidate (Phase 2D).
  -- The candidate has one shifter of its own and refuses true below.
  generic (
    USE_DSP_SHIFT : boolean := false
  );
  port (
    a_fwd      : in  word_t;
    b_fwd      : in  word_t;
    in_port    : in  word_t;
    alu_op     : in  alu_op_t;
    is_inc     : in  std_logic;
    is_input   : in  std_logic;
    y          : out word_t;
    z          : out std_logic;
    n          : out std_logic;
    c          : out std_logic;
    carry_hold : out std_logic
  );
end entity execute_alu;

architecture rtl of execute_alu is

  constant ZERO_WORD : word_t := (others => '0');

  function to_sl(cond : boolean) return std_logic is
  begin
    if cond then
      return '1';
    end if;
    return '0';
  end function to_sl;

  signal is_shift, is_arith    : std_logic;
  signal count_zero, count_big : std_logic;
  signal shifted               : word_t;
  signal shift_c               : std_logic;
  signal pass_b                : word_t;
  signal x_op, y_op, result    : word_t;
  signal carry_in              : std_logic;
  signal sum                   : unsigned(DATA_WIDTH+1 downto 0);
  signal exponent              : unsigned(4 downto 0);
  signal take_high             : std_logic;
  signal power                 : unsigned(31 downto 0);
  signal product               : unsigned(63 downto 0);

begin

  assert not USE_DSP_SHIFT
    report "legacy execute_alu candidate: USE_DSP_SHIFT selects the production DSP shifter, not this file"
    severity failure;

  is_arith   <= to_sl(alu_op = ALU_ADD or alu_op = ALU_SUB);
  is_shift   <= to_sl(alu_op = ALU_SHR or alu_op = ALU_SHL);
  count_zero <= to_sl(b_fwd(4 downto 0) = "00000");
  count_big  <= to_sl(b_fwd(15 downto 5) /= "00000000000");

  -- SHL k is the low half of a * 2**k. SHR k is the high half of a * 2**(32-k).
  -- Every other operation multiplies by 1.
  exponent <= "00000"                        when is_shift = '0'   else
              unsigned(b_fwd(4 downto 0))    when alu_op = ALU_SHL else
              unsigned(not b_fwd(4 downto 0)) + 1;
  take_high <= to_sl(alu_op = ALU_SHR) and not count_zero;

  decode : process (exponent, is_shift, count_big)
  begin
    power <= (others => '0');
    if is_shift = '0' or count_big = '0' then
      for i in power'range loop
        if exponent = to_unsigned(i, 5) then
          power(i) <= '1';
        end if;
      end loop;
    end if;
  end process decode;

  product <= unsigned(a_fwd) * power;
  shifted <= std_logic_vector(product(63 downto 32)) when take_high = '1' else
             std_logic_vector(product(31 downto 0));
  shift_c <= (product(32) and to_sl(alu_op = ALU_SHL)) or (product(31) and take_high);

  pass_b <= in_port when is_input = '1' else b_fwd;
  x_op <= shifted and b_fwd when alu_op = ALU_AND    else
          not shifted       when alu_op = ALU_NOT    else
          pass_b            when alu_op = ALU_PASS_B else
          shifted;

  y_op <= b_fwd     when alu_op = ALU_ADD and is_inc = '0' else
          not b_fwd when alu_op = ALU_SUB                  else
          ZERO_WORD;

  carry_in <= is_arith and (is_inc or to_sl(alu_op = ALU_SUB));
  sum      <= unsigned('0' & x_op & '1') + unsigned('0' & y_op & carry_in);
  result   <= std_logic_vector(sum(DATA_WIDTH downto 1));

  y          <= result;
  z          <= to_sl(result = ZERO_WORD);
  n          <= result(DATA_WIDTH-1);
  c          <= (sum(DATA_WIDTH+1) and is_arith) or (shift_c and is_shift);
  carry_hold <= is_shift and count_zero and not count_big;

end architecture rtl;
