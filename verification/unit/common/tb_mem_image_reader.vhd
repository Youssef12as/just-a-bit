-------------------------------------------------------------------------------
-- tb_mem_image_reader: unit test of mem_image_pkg.read_image.
--
-- Runs in a directory prepared by mem_fixtures.tcl (generated, never
-- committed). Good images must load and equal the compatibility example;
-- every malformed image must be rejected at the expected line.
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use std.textio.all;

use work.cpu_types_pkg.all;
use work.mem_image_pkg.all;
use work.tb_util_pkg.all;

entity tb_mem_image_reader is
end entity tb_mem_image_reader;

architecture sim of tb_mem_image_reader is
begin

  main : process
    variable img      : image_t;
    variable ok       : boolean;
    variable bad_line : natural;
    variable msg      : line;

    procedure expect_good(path : string) is
    begin
      read_image(path, img, ok, bad_line, msg);
      if not ok then
        check(false, path & " rejected at line " & integer'image(bad_line) & ": " & msg.all);
      else
        check_equal(first_mismatch(img, compat_example_image), -1,
                    path & ": first differing address");
      end if;
    end procedure;

    procedure expect_reject(path : string; line_no : natural) is
    begin
      read_image(path, img, ok, bad_line, msg);
      check(not ok, path & " must be rejected");
      if not ok then
        check_equal(bad_line, line_no, path & ": reported line");
        report "rejected as expected: " & path & " line " & integer'image(bad_line) &
               ": " & msg.all severity note;
      end if;
    end procedure;
  begin
    -- The image geometry matches the CPU memory geometry.
    check_equal(IMAGE_WORDS, MEM_DEPTH, "image lines = MEM_DEPTH");
    check_equal(4 * IMAGE_HEX_DIGITS, DATA_WIDTH, "hex digits per line * 4 = DATA_WIDTH");

    -- Accepted variants of the same image.
    expect_good("good_lf.mem");
    expect_good("good_crlf.mem");
    expect_good("good_no_final_eol.mem");

    -- Well formed but one word differs (address 6: 30500000 instead of 30400000).
    read_image("wrong_word.mem", img, ok, bad_line, msg);
    check(ok, "wrong_word.mem is well formed");
    check_equal(first_mismatch(img, compat_example_image), 6, "wrong_word.mem: first differing address");
    check_equal(count_mismatches(img, compat_example_image), 1, "wrong_word.mem: differing words");
    check_equal(img(6), x"30500000", "wrong_word.mem: word 6 as read");

    -- Malformed images (line numbers are 1-based; line n holds address n-1).
    expect_reject("truncated.mem",      4096);  -- 4095 lines
    expect_reject("extra_line.mem",     4097);  -- 4097 lines
    expect_reject("lowercase.mem",      101);   -- address 100 = 0000abcd
    expect_reject("short_word.mem",     5);     -- 7 digits
    expect_reject("long_word.mem",      5);     -- 9 digits
    expect_reject("prefixed.mem",       5);     -- 0x290000
    expect_reject("trailing_space.mem", 5);     -- "29000000 "
    expect_reject("blank_line.mem",     11);    -- empty line in the middle
    expect_reject("does_not_exist.mem", 0);     -- missing file

    deallocate(msg);
    tb_pass("tb_mem_image_reader");
    wait;
  end process main;

end architecture sim;
