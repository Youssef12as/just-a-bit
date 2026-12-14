-- Runner self-test (neg_sim_timeout, neg_process_hang): a free-running clock
-- and a completion condition that never comes.
library ieee;
use ieee.std_logic_1164.all;

use work.tb_util_pkg.all;

entity tb_neg_hang is
end entity tb_neg_hang;

architecture sim of tb_neg_hang is
  signal clk  : std_logic := '0';
  signal done : boolean   := false;
begin
  clk <= not clk after 5 ns;

  main : process
  begin
    wait until done;
    tb_pass("tb_neg_hang");
    wait;
  end process main;
end architecture sim;
