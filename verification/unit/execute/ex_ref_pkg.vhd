-------------------------------------------------------------------------------
-- ex_ref_pkg (simulation only, VHDL-2008)
--
-- Reference ALU and random data for the execute and hazard testbenches.
-- The reference is written bit by bit from docs/phases/02A/claude.md C2 and
-- shares nothing with the RTL: borrow subtraction instead of A + not B + 1,
-- index selection instead of a shifter, and literal operation codes.
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use ieee.math_real.all;

use work.cpu_types_pkg.all;

package ex_ref_pkg is

  type alu_ref_t is record
    y                : word_t;
    z, n, c, hold    : std_logic;
  end record;

  function ref_alu(a, b, in_port : word_t; op : std_logic_vector(2 downto 0);
                   is_inc, is_input : std_logic) return alu_ref_t;

  type random_t is protected
    procedure seed(value : positive);
    impure function int(below : positive) return natural;   -- 0 .. below-1
    impure function word return word_t;                     -- corner-weighted
    impure function bit1 return std_logic;
  end protected random_t;

end package ex_ref_pkg;

package body ex_ref_pkg is

  function ref_alu(a, b, in_port : word_t; op : std_logic_vector(2 downto 0);
                   is_inc, is_input : std_logic) return alu_ref_t is
    variable r            : alu_ref_t;
    variable addend       : word_t;
    variable carry        : std_logic;
    variable borrow       : std_logic;
    variable count        : natural;
    variable any_one      : boolean;
  begin
    r.y := (others => '0');  r.c := '0';  r.hold := '0';
    count := 0;
    for i in 15 downto 0 loop
      count := count * 2;
      if b(i) = '1' then count := count + 1; end if;
    end loop;

    case op is
      when "000" =>                                    -- ADD, INC
        addend := b;
        if is_inc = '1' then addend := x"00000001"; end if;
        carry := '0';
        for i in 0 to 31 loop
          r.y(i) := a(i) xor addend(i) xor carry;
          carry  := (a(i) and addend(i)) or (a(i) and carry) or (addend(i) and carry);
        end loop;
        r.c := carry;
      when "001" =>                                    -- SUB, C = no borrow
        borrow := '0';
        for i in 0 to 31 loop
          r.y(i) := a(i) xor b(i) xor borrow;
          borrow := (not a(i) and b(i)) or (not a(i) and borrow) or (b(i) and borrow);
        end loop;
        r.c := not borrow;
      when "010" =>
        for i in 0 to 31 loop r.y(i) := a(i) and b(i); end loop;
      when "011" =>
        for i in 0 to 31 loop r.y(i) := not a(i); end loop;
      when "100" | "101" =>                            -- SHR, SHL
        if count = 0 then
          r.y := a;  r.hold := '1';
        elsif count <= 31 and op = "100" then
          for i in 0 to 31 - count loop r.y(i) := a(i + count); end loop;
          r.c := a(count - 1);
        elsif count <= 31 then
          for i in count to 31 loop r.y(i) := a(i - count); end loop;
          r.c := a(32 - count);
        end if;
      when "110" => r.y := a;
      when others =>
        if is_input = '1' then r.y := in_port; else r.y := b; end if;
    end case;

    any_one := false;
    for i in 0 to 31 loop any_one := any_one or r.y(i) = '1'; end loop;
    r.z := '0' when any_one else '1';
    r.n := r.y(31);
    return r;
  end function ref_alu;

  type random_t is protected body
    variable s1, s2 : positive := 1;

    procedure seed(value : positive) is
    begin
      s1 := value;  s2 := 7919;
    end procedure;

    impure function int(below : positive) return natural is
      variable u : real;
    begin
      uniform(s1, s2, u);
      return integer(floor(u * real(below)));
    end function;

    impure function bit1 return std_logic is
    begin
      if int(2) = 1 then return '1'; end if;
      return '0';
    end function;

    impure function word return word_t is
      variable w : word_t;
    begin
      for i in 0 to 3 loop
        w(8*i + 7 downto 8*i) := std_logic_vector(to_unsigned(int(256), 8));
      end loop;
      case int(12) is
        when 0 => w := x"00000000";
        when 1 => w := x"FFFFFFFF";
        when 2 => w := x"80000000";
        when 3 => w := x"7FFFFFFF";
        when 4 => w := (others => '0');  w(int(32)) := '1';
        when others => null;
      end case;
      return w;
    end function;
  end protected body random_t;

end package body ex_ref_pkg;
