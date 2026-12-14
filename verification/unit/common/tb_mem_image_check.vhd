-------------------------------------------------------------------------------
-- tb_mem_image_check: checks one .mem image against the shared compatibility
-- example (M[0] = 00000004; M[4..7] = IN R1; ADD R2,R1,R1; OUT R2; HLT).
--
-- G_IMAGE is relative to the simulator working directory. The runner sets it
-- when an external image is given (python scripts/run_tests.py run
-- tb_mem_image_check --image <file>); the default is a generated fixture.
-- Fails on a malformed image or on any differing word, listing up to 16 of
-- them.
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use std.textio.all;

use work.mem_image_pkg.all;
use work.tb_util_pkg.all;

entity tb_mem_image_check is
  generic (G_IMAGE : string := "good_lf.mem");
end entity tb_mem_image_check;

architecture sim of tb_mem_image_check is
begin

  main : process
    constant MAX_LISTED : natural := 16;
    variable img      : image_t;
    variable expected : image_t;
    variable ok       : boolean;
    variable bad_line : natural;
    variable msg      : line;
    variable listed   : natural := 0;
  begin
    report "checking image " & G_IMAGE severity note;
    read_image(G_IMAGE, img, ok, bad_line, msg);
    if not ok then
      check(false, "image " & G_IMAGE & " rejected at line " &
                   integer'image(bad_line) & ": " & msg.all);
    else
      expected := compat_example_image;
      for addr in image_t'range loop
        if img(addr) /= expected(addr) and listed < MAX_LISTED then
          listed := listed + 1;
          report "word " & integer'image(addr) & ": found x""" & to_hstring(img(addr)) &
                 """, expected x""" & to_hstring(expected(addr)) & """" severity note;
        end if;
      end loop;
      check_equal(count_mismatches(img, expected), 0,
                  "words of " & G_IMAGE & " that differ from the compatibility example");
    end if;
    deallocate(msg);
    tb_pass("tb_mem_image_check");
    wait;
  end process main;

end architecture sim;
