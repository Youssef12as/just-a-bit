-------------------------------------------------------------------------------
-- tb_util_pkg (simulation only, VHDL-2008)
--
-- Shared self-checking helpers for testbenches run by scripts/modelsim.
--
-- Contract with the runner:
--   * Every failed check reports with severity error. The runner breaks the
--     simulation on the first error, so the test cannot reach tb_pass.
--   * A testbench ends by calling tb_pass(<name>). If no check failed, it
--     writes "PASS <name>" to TB_RESULT_FILE in the simulator working
--     directory, reports "TB_RESULT: PASS <name>" and calls std.env.stop.
--     The runner counts a test as passed only when it finds that file and
--     the run stopped before its time limit.
--   * The error count also covers interactive runs in which the simulator
--     does not break on errors: tb_pass then reports a failure.
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use std.textio.all;

package tb_util_pkg is

  constant TB_RESULT_FILE : string := "tb_result.txt";

  procedure check(cond : in boolean; msg : in string);
  procedure check_equal(actual, expected : in std_logic_vector; msg : in string);
  procedure check_equal(actual, expected : in integer; msg : in string);

  impure function tb_error_count return natural;

  -- Must be the last call of the testbench's main process.
  procedure tb_pass(name : in string);

end package tb_util_pkg;

package body tb_util_pkg is

  type counter_t is protected
    procedure increment;
    impure function value return natural;
  end protected counter_t;

  type counter_t is protected body
    variable count : natural := 0;
    procedure increment is
    begin
      count := count + 1;
    end procedure;
    impure function value return natural is
    begin
      return count;
    end function;
  end protected body counter_t;

  shared variable errors : counter_t;

  function image(v : std_logic_vector) return string is
  begin
    if v'length mod 4 = 0 and v'length > 0 then
      return "x""" & to_hstring(v) & """";
    else
      return """" & to_string(v) & """";
    end if;
  end function;

  procedure fail(msg : in string) is
  begin
    errors.increment;
    report "CHECK FAILED: " & msg severity error;
  end procedure;

  procedure check(cond : in boolean; msg : in string) is
  begin
    if not cond then
      fail(msg);
    end if;
  end procedure;

  procedure check_equal(actual, expected : in std_logic_vector; msg : in string) is
  begin
    if actual'length /= expected'length then
      fail(msg & ": width " & integer'image(actual'length) &
           ", expected width " & integer'image(expected'length));
    elsif actual /= expected then
      fail(msg & ": got " & image(actual) & ", expected " & image(expected));
    end if;
  end procedure;

  procedure check_equal(actual, expected : in integer; msg : in string) is
  begin
    if actual /= expected then
      fail(msg & ": got " & integer'image(actual) &
           ", expected " & integer'image(expected));
    end if;
  end procedure;

  impure function tb_error_count return natural is
  begin
    return errors.value;
  end function;

  procedure tb_pass(name : in string) is
    file     result : text;
    variable status : file_open_status;
    variable l      : line;
  begin
    if errors.value /= 0 then
      report "TB_RESULT: FAIL " & name & " (" & integer'image(errors.value) &
             " failed check(s))" severity failure;
    else
      file_open(status, result, TB_RESULT_FILE, write_mode);
      if status /= open_ok then
        report "TB_RESULT: FAIL " & name & " (cannot write " & TB_RESULT_FILE & ")"
          severity failure;
      else
        write(l, string'("PASS " & name));
        writeline(result, l);
        file_close(result);
        report "TB_RESULT: PASS " & name severity note;
      end if;
    end if;
    std.env.stop;
  end procedure;

end package body tb_util_pkg;
