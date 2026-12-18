-------------------------------------------------------------------------------
-- execute_alu: EX1 arithmetic, logic and shift unit
--
-- Combinational. One shifter feeds one 32-bit adder, and the adder output is
-- the result of every operation:
--
--   a_fwd -> rotate left -> keep mask -> x select --+
--                                                   +--> adder --> y
--   b_fwd -----------------------------> y select --+
--
-- Outside SHR/SHL the rotate count is 0 and the mask keeps every bit, so A
-- passes the shifter unchanged. Outside ADD/INC/SUB the second operand and the
-- carry-in are 0, so the first operand passes the adder unchanged. There is no
-- result multiplexer.
--
--   alu_op      y                              c
--   ADD         a_fwd + b_fwd                  carry out
--   ADD+is_inc  a_fwd + 1                      carry out
--   SUB         a_fwd + not b_fwd + 1          carry out (1 = no borrow)
--   AND, NOT    a_fwd and b_fwd, not a_fwd     0
--   SHR, SHL    logical shift by b_fwd(15:0)   last bit shifted out
--   PASS_A      a_fwd                          0
--   PASS_B      b_fwd, or in_port if is_input  0
--
-- Shift count 0: y = a_fwd, c = 0, carry_hold = '1' (the CCR keeps C).
-- Shift count 32 or more: y = 0, c = 0, carry_hold = '0'.
-- is_inc is ignored except on ADD, and is_input except on PASS_B.
-- z and n always describe y. Flag enables belong to the CCR, not to this unit.
--
-- USE_DSP_SHIFT selects how the shifter is built. Both give the same y, z, n,
-- c and carry_hold for every input; only one is elaborated.
--   false (default): rotate left, then a mask (logic only).
--   true: SHL k is the low half of a * 2**k, SHR k the high half of
--         a * 2**(32-k), with numeric_std multiplication. Quartus maps the
--         product to DSP blocks. Every other operation multiplies by 1.
--
-- Candidate comparison and measurements: experiments/execute/README.md.
-- VHDL-93, no vendor primitives.
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.cpu_types_pkg.all;
use work.isa_pkg.all;

entity execute_alu is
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
  subtype  count_t is std_logic_vector(4 downto 0);

  function to_sl(cond : boolean) return std_logic is
  begin
    if cond then
      return '1';
    end if;
    return '0';
  end function to_sl;

  function rotate_left_by(v : word_t; count : count_t) return word_t is
    variable r : word_t;
  begin
    r := v;
    if count(0) = '1' then r := r(30 downto 0) & r(31);           end if;
    if count(1) = '1' then r := r(29 downto 0) & r(31 downto 30); end if;
    if count(2) = '1' then r := r(27 downto 0) & r(31 downto 28); end if;
    if count(3) = '1' then r := r(23 downto 0) & r(31 downto 24); end if;
    if count(4) = '1' then r := r(15 downto 0) & r(31 downto 16); end if;
    return r;
  end function rotate_left_by;

  -- Bit i is '1' when i >= count. A magnitude comparison from bit 0 upwards,
  -- five inputs per mask bit. Written on bits so that undriven inputs before
  -- reset do not raise numeric_std warnings.
  function ones_from(count : count_t) return word_t is
    variable m    : word_t;
    variable pos  : count_t;
    variable ge   : std_logic;
  begin
    for i in word_t'range loop
      pos := std_logic_vector(to_unsigned(i, 5));
      ge  := '1';
      for b in 0 to 4 loop
        if pos(b) = '1' then
          ge := ge or not count(b);
        else
          ge := ge and not count(b);
        end if;
      end loop;
      m(i) := ge;
    end loop;
    return m;
  end function ones_from;

  signal is_shift, is_arith   : std_logic;
  signal count_zero, count_big : std_logic;

  signal shifted              : word_t;   -- a_fwd, shifted only on SHR/SHL
  signal shift_c              : std_logic;

  signal pass_b               : word_t;   -- PASS_B source: register or port
  signal x_op, y_op           : word_t;
  signal carry_in             : std_logic;
  signal sum                  : unsigned(DATA_WIDTH+1 downto 0);
  signal result               : word_t;

begin

  is_arith   <= to_sl(alu_op = ALU_ADD or alu_op = ALU_SUB);
  is_shift   <= to_sl(alu_op = ALU_SHR or alu_op = ALU_SHL);
  count_zero <= to_sl(b_fwd(4 downto 0) = "00000");
  count_big  <= to_sl(b_fwd(15 downto 5) /= "00000000000");

  -----------------------------------------------------------------------------
  -- Logic shifter. SHR by k is a left rotation by 32-k, i.e. -k in five bits.
  -- SHL keeps bits i >= k. SHR keeps bits i < 32-k: the complement of the same
  -- mask, except at k = 0 where both keep everything.
  -----------------------------------------------------------------------------
  g_logic_shift : if not USE_DSP_SHIFT generate
    signal rot_count          : count_t;  -- left rotation, 0 unless shifting
    signal rotated, keep_mask : word_t;
  begin
    rot_count <= "00000"             when is_shift = '0'   else
                 b_fwd(4 downto 0)   when alu_op = ALU_SHL else
                 std_logic_vector(unsigned(not b_fwd(4 downto 0)) + 1);

    rotated <= rotate_left_by(a_fwd, rot_count);

    mask : process (rot_count, alu_op, count_zero, count_big, is_shift)
      variable from_count : word_t;
      variable invert     : std_logic;
    begin
      from_count := ones_from(rot_count);
      invert     := to_sl(alu_op = ALU_SHR) and not count_zero;
      for i in word_t'range loop
        keep_mask(i) <= (from_count(i) xor invert) and not (count_big and is_shift);
      end loop;
    end process mask;

    shifted <= rotated and keep_mask;

    -- The last bit out lands next to the kept field: bit 0 for SHL, 31 for SHR.
    shift_c <= '0'        when count_zero = '1' or count_big = '1' else
               rotated(0) when alu_op = ALU_SHL                    else
               rotated(31);
  end generate g_logic_shift;

  -----------------------------------------------------------------------------
  -- DSP shifter. Multiply by the power of two that matches the left rotation
  -- count; the product's high half is the right shift. A count of 32 or more
  -- multiplies by 0. The bit next to the kept half is the last bit out.
  -----------------------------------------------------------------------------
  g_dsp_shift : if USE_DSP_SHIFT generate
    signal exponent  : unsigned(4 downto 0);
    signal take_high : std_logic;
    signal power     : unsigned(31 downto 0);
    signal product   : unsigned(63 downto 0);
  begin
    exponent <= "00000"                        when is_shift = '0'   else
                unsigned(b_fwd(4 downto 0))    when alu_op = ALU_SHL else
                unsigned(not b_fwd(4 downto 0)) + 1;
    take_high <= to_sl(alu_op = ALU_SHR) and not count_zero;

    decode : process (exponent, is_shift, count_big)
    begin
      power <= (others => '0');
      if is_shift = '0' or count_big = '0' then
        for i in power'range loop
          -- Compared as bits: no numeric_std warning before reset.
          if std_logic_vector(exponent) = std_logic_vector(to_unsigned(i, 5)) then
            power(i) <= '1';
          end if;
        end loop;
      end if;
    end process decode;

    product <= unsigned(a_fwd) * power;
    shifted <= std_logic_vector(product(63 downto 32)) when take_high = '1' else
               std_logic_vector(product(31 downto 0));
    shift_c <= (product(32) and to_sl(alu_op = ALU_SHL)) or (product(31) and take_high);
  end generate g_dsp_shift;

  -----------------------------------------------------------------------------
  -- Operand preparation and the single carry chain. The extra low bit injects
  -- the carry-in. not b_fwd is zero-extended after inversion. Keep pass_b as a
  -- separate selection: folding in_port into x_op costs 25 ALMs in Quartus 20.1.
  -----------------------------------------------------------------------------
  pass_b <= in_port when is_input = '1' else b_fwd;

  x_op <= shifted and b_fwd when alu_op = ALU_AND    else
          not shifted       when alu_op = ALU_NOT    else
          pass_b            when alu_op = ALU_PASS_B else
          shifted;

  y_op <= b_fwd     when alu_op = ALU_ADD and is_inc = '0' else
          not b_fwd when alu_op = ALU_SUB                  else
          ZERO_WORD;

  carry_in <= is_arith and (is_inc or to_sl(alu_op = ALU_SUB));

  sum    <= unsigned('0' & x_op & '1') + unsigned('0' & y_op & carry_in);
  result <= std_logic_vector(sum(DATA_WIDTH downto 1));

  -----------------------------------------------------------------------------
  -- Outputs
  -----------------------------------------------------------------------------
  y          <= result;
  z          <= to_sl(result = ZERO_WORD);
  n          <= result(DATA_WIDTH-1);
  c          <= (sum(DATA_WIDTH+1) and is_arith) or (shift_c and is_shift);
  carry_hold <= is_shift and count_zero and not count_big;

end architecture rtl;
