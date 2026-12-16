-------------------------------------------------------------------------------
-- mem_image_pkg (simulation only, VHDL-2008)
--
-- Strict reader for the team's shared simulation image format (.mem):
--   * plain ASCII, exactly 4096 lines; line n (1-based) is word address n-1;
--   * each line is exactly 8 uppercase hex digits (0-9, A-F): no address,
--     prefix, comment or whitespace;
--   * LF or CRLF line endings; the final line ending is optional.
-- Unused words are 00000000. This is a simulation interchange format, not a
-- Quartus MIF, and is deliberately kept apart from CPU logic.
--
-- Also holds the expected contents of the shared compatibility example, so
-- testbenches can check an image produced elsewhere (e.g. by the assembler).
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use std.textio.all;

package mem_image_pkg is

  constant IMAGE_WORDS      : positive := 4096;
  constant IMAGE_HEX_DIGITS : positive := 8;

  subtype image_word_t is std_logic_vector(4*IMAGE_HEX_DIGITS-1 downto 0);
  type    image_t      is array (0 to IMAGE_WORDS-1) of image_word_t;

  -- Reads and validates path. On success ok = true and image holds every
  -- word. On failure ok = false, bad_line is the 1-based line where the
  -- problem was found (0 when the file cannot be opened) and msg explains it.
  procedure read_image(path     : in    string;
                       image    : out   image_t;
                       ok       : out   boolean;
                       bad_line : out   natural;
                       msg      : inout line);

  -- Expected image of the shared compatibility example:
  --   M[0] = 00000004 (reset entry), M[4..7] = IN R1; ADD R2,R1,R1; OUT R2; HLT
  function compat_example_image return image_t;

  -- Lowest address whose words differ, or -1 when the images are equal.
  function first_mismatch(a, b : image_t) return integer;
  function count_mismatches(a, b : image_t) return natural;

end package mem_image_pkg;

package body mem_image_pkg is

  -- Value of an uppercase hex digit, or -1 for any other character.
  function hex_value(c : character) return integer is
  begin
    case c is
      when '0' => return 0;   when '1' => return 1;
      when '2' => return 2;   when '3' => return 3;
      when '4' => return 4;   when '5' => return 5;
      when '6' => return 6;   when '7' => return 7;
      when '8' => return 8;   when '9' => return 9;
      when 'A' => return 10;  when 'B' => return 11;
      when 'C' => return 12;  when 'D' => return 13;
      when 'E' => return 14;  when 'F' => return 15;
      when others => return -1;
    end case;
  end function;

  function nibble(v : natural) return std_logic_vector is
    variable r : std_logic_vector(3 downto 0);
    variable x : natural := v;
  begin
    for i in 0 to 3 loop
      if x mod 2 = 1 then r(i) := '1'; else r(i) := '0'; end if;
      x := x / 2;
    end loop;
    return r;
  end function;

  procedure read_image(path     : in    string;
                       image    : out   image_t;
                       ok       : out   boolean;
                       bad_line : out   natural;
                       msg      : inout line) is
    file     f      : text;
    variable status : file_open_status;
    variable l      : line;
    variable img    : image_t := (others => (others => '0'));
    variable n      : natural := 0;      -- lines read so far
    variable len    : natural;
    variable digit  : integer;
    variable good   : boolean := true;
    variable where  : natural := 0;
  begin
    deallocate(msg);
    file_open(status, f, path, read_mode);
    if status /= open_ok then
      image    := img;
      ok       := false;
      bad_line := 0;
      msg      := new string'("cannot open image file '" & path & "'");
      return;
    end if;

    while good and not endfile(f) loop
      readline(f, l);
      n := n + 1;
      if n > IMAGE_WORDS then
        good  := false;
        where := n;
        msg   := new string'("more than " & integer'image(IMAGE_WORDS) & " lines");
      else
        len := l'length;
        -- Accept CRLF: drop one trailing CR if the line reader kept it.
        if len > 0 then
          if l(l'high) = CR then
            len := len - 1;
          end if;
        end if;
        if len /= IMAGE_HEX_DIGITS then
          good  := false;
          where := n;
          msg   := new string'("expected " & integer'image(IMAGE_HEX_DIGITS) &
                               " hex digits, found " & integer'image(len) & " characters");
        else
          for i in 0 to IMAGE_HEX_DIGITS-1 loop
            digit := hex_value(l(l'low + i));
            if digit < 0 then
              good  := false;
              where := n;
              msg   := new string'("invalid character " & character'image(l(l'low + i)) &
                                   " (only 0-9 and uppercase A-F allowed)");
              exit;
            end if;
            img(n-1)(4*(IMAGE_HEX_DIGITS-i)-1 downto 4*(IMAGE_HEX_DIGITS-i-1)) := nibble(digit);
          end loop;
        end if;
      end if;
    end loop;
    deallocate(l);
    file_close(f);

    if good and n < IMAGE_WORDS then
      good  := false;
      where := n + 1;
      msg   := new string'("truncated: " & integer'image(n) & " lines, expected " &
                           integer'image(IMAGE_WORDS));
    end if;

    image    := img;
    ok       := good;
    bad_line := where;
  end procedure;

  function compat_example_image return image_t is
    variable img : image_t := (others => (others => '0'));
  begin
    img(0) := x"00000004";  -- reset entry address
    img(4) := x"29000000";  -- IN  R1
    img(5) := x"42240000";  -- ADD R2, R1, R1
    img(6) := x"30400000";  -- OUT R2
    img(7) := x"08000000";  -- HLT
    return img;
  end function;

  function first_mismatch(a, b : image_t) return integer is
  begin
    for i in image_t'range loop
      if a(i) /= b(i) then
        return i;
      end if;
    end loop;
    return -1;
  end function;

  function count_mismatches(a, b : image_t) return natural is
    variable n : natural := 0;
  begin
    for i in image_t'range loop
      if a(i) /= b(i) then
        n := n + 1;
      end if;
    end loop;
    return n;
  end function;

end package body mem_image_pkg;
