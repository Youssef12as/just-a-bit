-------------------------------------------------------------------------------
-- Registered synthesis wrapper for unified_ram M10K inference verification
--
-- Registers inputs and combines q with a registered mask before output capture
-- so Quartus does NOT absorb the external capture FF into M10K's internal
-- outdata_reg (preserving 1-cycle unregistered M10K output timing in the report).
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;

use work.cpu_types_pkg.all;

entity synth_wrap_ram is
  port (
    clk     : in  std_logic;
    we_i    : in  std_logic;
    addr_i  : in  addr_t;
    wdata_i : in  word_t;
    mask_i  : in  word_t;
    q_o     : out word_t
  );
end entity synth_wrap_ram;

architecture rtl of synth_wrap_ram is
  signal we_r    : std_logic;
  signal addr_r  : addr_t;
  signal wdata_r : word_t;
  signal mask_r  : word_t;
  signal q_w     : word_t;
begin
  in_reg : process (clk)
  begin
    if rising_edge(clk) then
      we_r    <= we_i;
      addr_r  <= addr_i;
      wdata_r <= wdata_i;
      mask_r  <= mask_i;
    end if;
  end process in_reg;

  u_ram : entity work.unified_ram
    port map (
      clk   => clk,
      we    => we_r,
      addr  => addr_r,
      wdata => wdata_r,
      q     => q_w
    );

  out_reg : process (clk)
  begin
    if rising_edge(clk) then
      q_o <= q_w xor mask_r;
    end if;
  end process out_reg;
end architecture rtl;
