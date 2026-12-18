-------------------------------------------------------------------------------
-- execute_alu candidate: parallel
--
-- Conventional ALU: adder, logic and bit-reversed shifter side by side, then a
-- result multiplexer. Reference for area and timing.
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

  function reversed(v : word_t) return word_t is
    variable r : word_t;
  begin
    for i in word_t'range loop
      r(i) := v(DATA_WIDTH-1-i);
    end loop;
    return r;
  end function reversed;

  signal is_shift, is_arith    : std_logic;
  signal count_zero, count_big : std_logic;
  signal shifted               : word_t;
  signal shift_c               : std_logic;
  signal pass_b                : word_t;
  signal x_op, y_op, result    : word_t;
  signal carry_in              : std_logic;
  signal sum                   : unsigned(DATA_WIDTH+1 downto 0);
  signal left                  : std_logic;
  signal count                 : unsigned(4 downto 0);
  signal shift_in              : word_t;
  signal wide                  : unsigned(32 downto 0);

begin

  assert not USE_DSP_SHIFT
    report "legacy execute_alu candidate: USE_DSP_SHIFT selects the production DSP shifter, not this file"
    severity failure;

  is_arith   <= to_sl(alu_op = ALU_ADD or alu_op = ALU_SUB);
  is_shift   <= to_sl(alu_op = ALU_SHR or alu_op = ALU_SHL);
  count_zero <= to_sl(b_fwd(4 downto 0) = "00000");
  count_big  <= to_sl(b_fwd(15 downto 5) /= "00000000000");

  -- One logical right shifter on 33 bits; SHL reverses its input and output.
  left     <= to_sl(alu_op = ALU_SHL);
  count    <= unsigned(b_fwd(4 downto 0)) when is_shift = '1' else "00000";
  shift_in <= reversed(a_fwd) when left = '1' else a_fwd;
  wide     <= shift_right(unsigned(shift_in & '0'), to_integer(count));
  shifted  <= ZERO_WORD when is_shift = '1' and count_big = '1' else
              reversed(std_logic_vector(wide(32 downto 1))) when left = '1' else
              std_logic_vector(wide(32 downto 1));
  shift_c  <= wide(0) and not count_big;

  y_op <= b_fwd     when alu_op = ALU_ADD and is_inc = '0' else
          not b_fwd when alu_op = ALU_SUB                  else
          ZERO_WORD;

  carry_in <= is_arith and (is_inc or to_sl(alu_op = ALU_SUB));
  sum      <= unsigned('0' & x_op & '1') + unsigned('0' & y_op & carry_in);

  -- Conventional arrangement: every unit runs in parallel into a result mux.
  pass_b <= in_port when is_input = '1' else b_fwd;
  x_op   <= a_fwd;
  result <= std_logic_vector(sum(DATA_WIDTH downto 1)) when is_arith = '1'  else
            a_fwd and b_fwd when alu_op = ALU_AND                          else
            not a_fwd       when alu_op = ALU_NOT                          else
            shifted         when is_shift = '1'                            else
            a_fwd           when alu_op = ALU_PASS_A                       else
            pass_b;

  y          <= result;
  z          <= to_sl(result = ZERO_WORD);
  n          <= result(DATA_WIDTH-1);
  c          <= (sum(DATA_WIDTH+1) and is_arith) or (shift_c and is_shift);
  carry_hold <= is_shift and count_zero and not count_big;

end architecture rtl;
