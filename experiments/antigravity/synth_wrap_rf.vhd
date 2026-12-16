-------------------------------------------------------------------------------
-- Registered synthesis wrapper for register_file comparisons (RF-1 / RF-2 / RF-3)
--
-- Registers all inputs and outputs on clk so Quartus measures identical
-- register-to-register internal paths (write + async read + same-cycle bypass)
-- without pin-delay distortion across all RF candidates.
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;

use work.cpu_types_pkg.all;

entity synth_wrap_rf is
  port (
    clk     : in  std_logic;
    we_i    : in  std_logic;
    waddr_i : in  reg_idx_t;
    wdata_i : in  word_t;
    ra_i    : in  reg_idx_t;
    rb_i    : in  reg_idx_t;
    qa_o    : out word_t;
    qb_o    : out word_t
  );
end entity synth_wrap_rf;

architecture rtl of synth_wrap_rf is
  signal we_r    : std_logic;
  signal waddr_r : reg_idx_t;
  signal wdata_r : word_t;
  signal ra_r    : reg_idx_t;
  signal rb_r    : reg_idx_t;
  signal qa_w    : word_t;
  signal qb_w    : word_t;
begin
  in_reg : process (clk)
  begin
    if rising_edge(clk) then
      we_r    <= we_i;
      waddr_r <= waddr_i;
      wdata_r <= wdata_i;
      ra_r    <= ra_i;
      rb_r    <= rb_i;
    end if;
  end process in_reg;

  u_rf : entity work.register_file
    port map (
      clk   => clk,
      we    => we_r,
      waddr => waddr_r,
      wdata => wdata_r,
      ra    => ra_r,
      rb    => rb_r,
      qa    => qa_w,
      qb    => qb_w
    );

  out_reg : process (clk)
  begin
    if rising_edge(clk) then
      qa_o <= qa_w;
      qb_o <= qb_w;
    end if;
  end process out_reg;
end architecture rtl;
