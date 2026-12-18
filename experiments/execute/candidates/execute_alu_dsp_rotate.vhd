-------------------------------------------------------------------------------
-- execute_alu candidate: DSP rotator
--
-- Rotate-and-mask shifter whose fine rotation uses two 16 x 16 products, in
-- series with the adder. Quartus infers two DSP blocks.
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
  signal x_op, y_op, result    : word_t;
  signal carry_in              : std_logic;
  signal sum                   : unsigned(DATA_WIDTH+1 downto 0);
  signal amount                : unsigned(4 downto 0);
  signal half, rotated         : word_t;
  signal power                 : unsigned(15 downto 0);
  signal low, high             : unsigned(31 downto 0);
  signal b_or_in               : word_t;

begin

  assert not USE_DSP_SHIFT
    report "legacy execute_alu candidate: USE_DSP_SHIFT selects the production DSP shifter, not this file"
    severity failure;

  is_arith   <= to_sl(alu_op = ALU_ADD or alu_op = ALU_SUB);
  is_shift   <= to_sl(alu_op = ALU_SHR or alu_op = ALU_SHL);
  count_zero <= to_sl(b_fwd(4 downto 0) = "00000");
  count_big  <= to_sl(b_fwd(15 downto 5) /= "00000000000");

  -- Left rotation: swap halves, then two 16 x 16 products by 2**(0..15). The
  -- fields of the products do not overlap, so OR joins them without an adder.
  amount <= "00000"                        when is_shift = '0'   else
            unsigned(b_fwd(4 downto 0))    when alu_op = ALU_SHL else
            unsigned(not b_fwd(4 downto 0)) + 1;
  half   <= a_fwd(15 downto 0) & a_fwd(31 downto 16) when amount(4) = '1' else a_fwd;

  decode : process (amount)
  begin
    power <= (others => '0');
    for i in power'range loop
      if amount(3 downto 0) = to_unsigned(i, 4) then
        power(i) <= '1';
      end if;
    end loop;
  end process decode;

  low     <= unsigned(half(15 downto 0)) * power;
  high    <= unsigned(half(31 downto 16)) * power;
  rotated <= std_logic_vector((high(15 downto 0) & low(15 downto 0)) or
                              (low(31 downto 16) & high(31 downto 16)));

  mask : process (rotated, amount, alu_op, count_zero)
    variable invert, above : std_logic;
  begin
    invert := to_sl(alu_op = ALU_SHR) and not count_zero;
    for i in word_t'range loop
      above      := to_sl(amount <= to_unsigned(i, 5));
      shifted(i) <= rotated(i) and (above xor invert);
    end loop;
  end process mask;

  shift_c <= '0'        when count_zero = '1' or count_big = '1' else
             rotated(0) when alu_op = ALU_SHL                    else
             rotated(31);

  b_or_in <= in_port when is_input = '1' and alu_op = ALU_PASS_B else b_fwd;
  x_op <= ZERO_WORD         when alu_op = ALU_PASS_B or
                                 (is_shift = '1' and count_big = '1') else
          shifted and b_fwd when alu_op = ALU_AND                     else
          not shifted       when alu_op = ALU_NOT                     else
          shifted;
  y_op <= b_or_in     when alu_op = ALU_PASS_B or
                           (alu_op = ALU_ADD and is_inc = '0')        else
          not b_or_in when alu_op = ALU_SUB                           else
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
