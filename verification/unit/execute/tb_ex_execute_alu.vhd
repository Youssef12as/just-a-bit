-------------------------------------------------------------------------------
-- tb_ex_execute_alu: ALU results and flags (docs/phases/02A/claude.md C2, C3)
--
--   1. Directed table with literal expected values. It also checks the
--      reference model, so later comparisons rest on checked values.
--   2. Shift sweep: counts 0..40 and large counts, on zero, ones, alternating,
--      one-hot, one-cold and random words, with both previous carry values and
--      random bits above the 16-bit count.
--   3. Pass-through operations with every inactive input changing.
--   4. Random vectors over all operations, with random unused inputs.
--
-- Works for any execute_alu with the contract ports, so the candidates in
-- experiments/execute run the same test.
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.cpu_types_pkg.all;
use work.isa_pkg.all;
use work.tb_util_pkg.all;
use work.ex_ref_pkg.all;

entity tb_ex_execute_alu is
  generic (USE_DSP_SHIFT : boolean := false);   -- which shifter (Phase 2D)
end entity tb_ex_execute_alu;

architecture sim of tb_ex_execute_alu is

  constant SEED           : positive := 20262;
  constant RANDOM_VECTORS : positive := 200000;

  type vector_t is record
    id            : string(1 to 16);
    op            : alu_op_t;
    inc, inp      : std_logic;
    a, b, in_port : word_t;
    y             : word_t;
    znch          : std_logic_vector(3 downto 0);   -- z, n, c, carry_hold
  end record;
  type vectors_t is array (natural range <>) of vector_t;

  constant DIRECTED : vectors_t := (
    --  id                 op          inc  inp  a            b            in_port      y            znch
    ("ADD small       ", ALU_ADD,    '0', '0', x"00000005", x"00000003", x"11111111", x"00000008", "0000"),
    ("ADD wrap        ", ALU_ADD,    '0', '0', x"FFFFFFFF", x"00000001", x"11111111", x"00000000", "1010"),
    ("ADD to negative ", ALU_ADD,    '0', '0', x"7FFFFFFF", x"00000001", x"11111111", x"80000000", "0100"),
    ("ADD neg + neg   ", ALU_ADD,    '0', '0', x"80000000", x"80000000", x"11111111", x"00000000", "1010"),
    ("IADD 5 + (-1)   ", ALU_ADD,    '0', '0', x"00000005", x"FFFFFFFF", x"11111111", x"00000004", "0010"),
    ("IADD 0 + (-1)   ", ALU_ADD,    '0', '0', x"00000000", x"FFFFFFFF", x"11111111", x"FFFFFFFF", "0100"),
    ("INC wrap        ", ALU_ADD,    '1', '0', x"FFFFFFFF", x"DEADBEEF", x"11111111", x"00000000", "1010"),
    ("INC ignores B   ", ALU_ADD,    '1', '0', x"00000007", x"FFFFFFFF", x"11111111", x"00000008", "0000"),
    ("SUB 3 - 5       ", ALU_SUB,    '0', '0', x"00000003", x"00000005", x"11111111", x"FFFFFFFE", "0100"),
    ("SUB 5 - 3       ", ALU_SUB,    '0', '0', x"00000005", x"00000003", x"11111111", x"00000002", "0010"),
    ("SUB 5 - 5       ", ALU_SUB,    '0', '0', x"00000005", x"00000005", x"11111111", x"00000000", "1010"),
    ("SUB 0 - 0       ", ALU_SUB,    '0', '0', x"00000000", x"00000000", x"11111111", x"00000000", "1010"),
    ("SUB 0 - 1       ", ALU_SUB,    '0', '0', x"00000000", x"00000001", x"11111111", x"FFFFFFFF", "0100"),
    ("SUB unsigned ge ", ALU_SUB,    '0', '0', x"80000000", x"7FFFFFFF", x"11111111", x"00000001", "0010"),
    ("AND             ", ALU_AND,    '0', '0', x"F0F0F0F0", x"FF00FF00", x"11111111", x"F000F000", "0100"),
    ("AND zero        ", ALU_AND,    '0', '0', x"AAAAAAAA", x"55555555", x"11111111", x"00000000", "1000"),
    ("NOT             ", ALU_NOT,    '0', '0', x"0F0F0F0F", x"12345678", x"11111111", x"F0F0F0F0", "0100"),
    ("NOT to zero     ", ALU_NOT,    '0', '0', x"FFFFFFFF", x"12345678", x"11111111", x"00000000", "1000"),
    ("SHR 0           ", ALU_SHR,    '0', '0', x"80000001", x"00000000", x"11111111", x"80000001", "0101"),
    ("SHR 1           ", ALU_SHR,    '0', '0', x"80000001", x"00000001", x"11111111", x"40000000", "0010"),
    ("SHR 31          ", ALU_SHR,    '0', '0', x"C0000000", x"0000001F", x"11111111", x"00000001", "0010"),
    ("SHR 32          ", ALU_SHR,    '0', '0', x"FFFFFFFF", x"00000020", x"11111111", x"00000000", "1000"),
    ("SHR 33          ", ALU_SHR,    '0', '0', x"FFFFFFFF", x"00000021", x"11111111", x"00000000", "1000"),
    ("SHR FFFF        ", ALU_SHR,    '0', '0', x"FFFFFFFF", x"FFFFFFFF", x"11111111", x"00000000", "1000"),
    ("SHL 0           ", ALU_SHL,    '0', '0', x"80000001", x"00000000", x"11111111", x"80000001", "0101"),
    ("SHL 0 of zero   ", ALU_SHL,    '0', '0', x"00000000", x"00000000", x"11111111", x"00000000", "1001"),
    ("SHL 1           ", ALU_SHL,    '0', '0', x"80000001", x"00000001", x"11111111", x"00000002", "0010"),
    ("SHL 31          ", ALU_SHL,    '0', '0', x"00000003", x"0000001F", x"11111111", x"80000000", "0110"),
    ("SHL 32          ", ALU_SHL,    '0', '0', x"FFFFFFFF", x"00000020", x"11111111", x"00000000", "1000"),
    ("SHL 33          ", ALU_SHL,    '0', '0', x"FFFFFFFF", x"00000021", x"11111111", x"00000000", "1000"),
    ("SHL FFFF        ", ALU_SHL,    '0', '0', x"FFFFFFFF", x"FFFFFFFF", x"11111111", x"00000000", "1000"),
    ("PASS_A          ", ALU_PASS_A, '0', '0', x"CAFEF00D", x"12345678", x"11111111", x"CAFEF00D", "0100"),
    ("PASS_B          ", ALU_PASS_B, '0', '0', x"CAFEF00D", x"12345678", x"11111111", x"12345678", "0000"),
    ("LDM FFFF        ", ALU_PASS_B, '0', '0', x"00000000", x"FFFFFFFF", x"11111111", x"FFFFFFFF", "0100"),
    ("IN not RF       ", ALU_PASS_B, '0', '1', x"CAFEF00D", x"12345678", x"87654321", x"87654321", "0100"),
    ("IN zero         ", ALU_PASS_B, '0', '1', x"CAFEF00D", x"FFFFFFFF", x"00000000", x"00000000", "1000"));

  type counts_t is array (natural range <>) of natural;
  constant LARGE_COUNTS : counts_t := (63, 64, 65, 256, 1024, 4096, 32768, 32800, 65504, 65535);

  signal a_fwd, b_fwd, in_port : word_t := (others => '0');
  signal alu_op                : alu_op_t := ALU_ADD;
  signal is_inc, is_input      : std_logic := '0';
  signal y                     : word_t;
  signal z, n, c, carry_hold   : std_logic;

  shared variable rnd : random_t;

begin

  dut : entity work.execute_alu
    generic map (USE_DSP_SHIFT => USE_DSP_SHIFT)
    port map (a_fwd => a_fwd, b_fwd => b_fwd, in_port => in_port, alu_op => alu_op,
              is_inc => is_inc, is_input => is_input, y => y, z => z, n => n, c => c,
              carry_hold => carry_hold);

  main : process
    type tally_t is array (0 to 7) of natural;
    variable per_op  : tally_t := (others => 0);
    variable sweeps  : natural := 0;
    variable e       : alu_ref_t;
    variable w       : word_t;

    procedure compare(what : string; exp : alu_ref_t) is
    begin
      per_op(to_integer(unsigned(alu_op))) := per_op(to_integer(unsigned(alu_op))) + 1;
      if y /= exp.y or z /= exp.z or n /= exp.n or c /= exp.c or carry_hold /= exp.hold then
        check(false, what & ": op=" & to_string(alu_op) & " inc=" & to_string(is_inc) &
              " input=" & to_string(is_input) & " a=" & to_hstring(a_fwd) & " b=" & to_hstring(b_fwd) &
              " in=" & to_hstring(in_port) & " | expected y=" & to_hstring(exp.y) & " znch=" &
              to_string(std_logic_vector'(exp.z & exp.n & exp.c & exp.hold)) & " | got y=" & to_hstring(y) &
              " znch=" & to_string(std_logic_vector'(z & n & c & carry_hold)));
      end if;
    end procedure;

    procedure compare_ref(what : string) is
    begin
      wait for 10 ps;
      compare(what, ref_alu(a_fwd, b_fwd, in_port, alu_op, is_inc, is_input));
    end procedure;

    -- Carry kept by a CCR that obeys carry_hold, for both previous values.
    procedure shift_case(value : word_t; count : natural) is
      variable kept, want : std_logic;
    begin
      for dir in 0 to 1 loop
        a_fwd  <= value;
        b_fwd  <= rnd.word(31 downto 16) & std_logic_vector(to_unsigned(count, 16));
        alu_op <= ALU_SHR when dir = 0 else ALU_SHL;
        in_port <= rnd.word;  is_inc <= rnd.bit1;  is_input <= rnd.bit1;
        compare_ref("shift sweep count " & integer'image(count));
        for prev in std_logic range '0' to '1' loop
          kept := prev when carry_hold = '1' else c;
          if count = 0 then     want := prev;
          elsif count > 31 then want := '0';
          elsif dir = 0 then    want := value(count - 1);
          else                  want := value(32 - count);
          end if;
          check(kept = want, "carry after shift, previous C=" & to_string(prev) & " count " &
                integer'image(count) & " a=" & to_hstring(value) & " got " & to_string(kept));
        end loop;
        sweeps := sweeps + 1;
      end loop;
    end procedure;

    procedure shift_counts(value : word_t) is
    begin
      for k in 0 to 40 loop shift_case(value, k); end loop;
      for k in LARGE_COUNTS'range loop shift_case(value, LARGE_COUNTS(k)); end loop;
    end procedure;
  begin
    rnd.seed(SEED);

    for i in DIRECTED'range loop
      alu_op <= DIRECTED(i).op;  is_inc <= DIRECTED(i).inc;  is_input <= DIRECTED(i).inp;
      a_fwd <= DIRECTED(i).a;  b_fwd <= DIRECTED(i).b;  in_port <= DIRECTED(i).in_port;
      wait for 10 ps;
      e := (y => DIRECTED(i).y, z => DIRECTED(i).znch(3), n => DIRECTED(i).znch(2),
            c => DIRECTED(i).znch(1), hold => DIRECTED(i).znch(0));
      compare("directed " & DIRECTED(i).id, e);
      check(ref_alu(a_fwd, b_fwd, in_port, alu_op, is_inc, is_input) = e,
            "reference model disagrees with directed " & DIRECTED(i).id);
    end loop;

    shift_counts(x"00000000");  shift_counts(x"FFFFFFFF");
    shift_counts(x"AAAAAAAA");  shift_counts(x"55555555");
    for b in 0 to 31 loop
      w := (others => '0');  w(b) := '1';
      shift_counts(w);
      shift_counts(not w);
    end loop;
    for k in 1 to 40 loop shift_counts(rnd.word); end loop;

    -- Results that pass through must not depend on inactive inputs.
    for k in 1 to 2000 loop
      w := rnd.word;
      for s in 0 to 3 loop
        a_fwd <= rnd.word;  b_fwd <= rnd.word;  in_port <= rnd.word;
        is_inc <= rnd.bit1;  is_input <= '0';
        case s is
          when 0 => alu_op <= ALU_PASS_A;  a_fwd <= w;    is_input <= rnd.bit1;
          when 1 => alu_op <= ALU_PASS_B;  b_fwd <= w;
          when 2 => alu_op <= ALU_PASS_B;  in_port <= w;  is_input <= '1';
          when others => alu_op <= ALU_ADD;  is_inc <= '1';  is_input <= rnd.bit1;
                         a_fwd <= std_logic_vector(unsigned(w) - 1);
        end case;
        wait for 10 ps;
        check_equal(y, w, "pass-through case " & integer'image(s) & " op=" & to_string(alu_op));
        compare_ref("pass-through case " & integer'image(s));
      end loop;
    end loop;

    for k in 1 to RANDOM_VECTORS loop
      alu_op <= std_logic_vector(to_unsigned(rnd.int(8), 3));
      a_fwd <= rnd.word;  b_fwd <= rnd.word;  in_port <= rnd.word;
      is_inc <= rnd.bit1;  is_input <= rnd.bit1;
      case rnd.int(4) is
        when 0 => b_fwd(15 downto 0) <= std_logic_vector(to_unsigned(rnd.int(34), 16));
        when 1 => b_fwd <= a_fwd;
        when others => null;
      end case;
      compare_ref("random seed " & integer'image(SEED) & " vector " & integer'image(k));
    end loop;

    report "COVERAGE: execute_alu directed=" & integer'image(DIRECTED'length) & " shift cases=" &
           integer'image(sweeps) & " per op 000..111 = " & integer'image(per_op(0)) & " " &
           integer'image(per_op(1)) & " " & integer'image(per_op(2)) & " " & integer'image(per_op(3)) & " " &
           integer'image(per_op(4)) & " " & integer'image(per_op(5)) & " " & integer'image(per_op(6)) & " " &
           integer'image(per_op(7));
    tb_pass("tb_ex_execute_alu");
    wait;
  end process main;

end architecture sim;
