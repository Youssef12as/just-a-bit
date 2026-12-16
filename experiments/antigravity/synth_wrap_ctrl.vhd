-------------------------------------------------------------------------------
-- Registered synthesis wrapper for Control_Unit comparisons (case vs QM)
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;

use work.isa_pkg.all;

entity synth_wrap_ctrl is
  port (
    clk       : in  std_logic;
    opcode_i  : in  opcode_t;
    swpstep_i : in  std_logic;
    ctrl_o    : out std_logic_vector(29 downto 0)
  );
end entity synth_wrap_ctrl;

architecture rtl of synth_wrap_ctrl is
  signal opcode_r  : opcode_t;
  signal swpstep_r : std_logic;
  signal ctrl_w    : std_logic_vector(29 downto 0);
begin
  in_reg : process (clk)
  begin
    if rising_edge(clk) then
      opcode_r  <= opcode_i;
      swpstep_r <= swpstep_i;
    end if;
  end process in_reg;

  u_ctrl : entity work.Control_Unit
    port map (
      Opcode      => opcode_r,
      SwpStep     => swpstep_r,
      IS_2WORD    => ctrl_w(29),
      Is_HLT      => ctrl_w(28),
      Is_Cond_Br  => ctrl_w(27),
      Uses_Ra     => ctrl_w(26),
      Uses_Rb     => ctrl_w(25),
      IS_SWP      => ctrl_w(24),
      SWINT       => ctrl_w(23),
      ALU_Op      => ctrl_w(22 downto 20),
      Is_INC      => ctrl_w(19),
      Is_Imm      => ctrl_w(18),
      Is_Input    => ctrl_w(17),
      EN_ZN       => ctrl_w(16),
      EN_C        => ctrl_w(15),
      SetC        => ctrl_w(14),
      JMP         => ctrl_w(13),
      Br_JZ       => ctrl_w(12),
      Br_JN       => ctrl_w(11),
      Br_JC       => ctrl_w(10),
      Is_Pop      => ctrl_w(9),
      MemRead     => ctrl_w(8),
      MemWrite    => ctrl_w(7),
      Is_Stack_Op => ctrl_w(6),
      MemDataSel  => ctrl_w(5),
      Is_RET      => ctrl_w(4),
      Is_RTI      => ctrl_w(3),
      RegWrite    => ctrl_w(2),
      WBDataSel   => ctrl_w(1),
      Out_EN      => ctrl_w(0)
    );

  out_reg : process (clk)
  begin
    if rising_edge(clk) then
      ctrl_o <= ctrl_w;
    end if;
  end process out_reg;
end architecture rtl;
