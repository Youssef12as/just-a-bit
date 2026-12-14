-- Runner self-test (neg_no_completion): the testbench finishes its work and
-- goes idle without calling tb_pass, so no PASS marker is written.
use work.tb_util_pkg.all;

entity tb_neg_quiet is
end entity tb_neg_quiet;

architecture sim of tb_neg_quiet is
begin
  main : process
  begin
    wait for 10 ns;
    check(true, "a passing check");
    wait;
  end process main;
end architecture sim;
