-- Runner self-test (neg_assert_fail): a failing check must fail the test even
-- though tb_pass is called afterwards.
use work.tb_util_pkg.all;

entity tb_neg_assert is
end entity tb_neg_assert;

architecture sim of tb_neg_assert is
begin
  main : process
  begin
    wait for 10 ns;
    check_equal(1 + 1, 3, "deliberate failure");
    tb_pass("tb_neg_assert");
    wait;
  end process main;
end architecture sim;
