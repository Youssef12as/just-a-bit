-------------------------------------------------------------------------------
-- decode_operands
--
-- Purely combinational ID-stage destination selection, immediate/CALL payload
-- preparation (b_seed), and 12-bit address/offset slice (imm12).
--
-- Rules (docs/interfaces/component_interfaces.md):
--   * dst    = rb only when is_swp = '1' and swp_step = '1'; otherwise rd.
--   * imm12  = imm16(11 downto 0) unconditionally.
--   * b_seed = zero-extended next_seq_pc when is_call = '1',
--              imm16 extended to 32 bits when is_imm = '1': sign-extended
--              when imm_signed = '1' (IADD), zero-extended otherwise (LDM,
--              and SHR/SHL, whose count uses bits 15:0 only),
--              qb otherwise.
--   LDM loads Imm<15:0> with bits 31:16 = 0 (handout p.3 and the TA
--   TwoOperand case); IADD adds a signed immediate. imm_signed defaults to
--   '1' only so that older wrappers keep their behaviour; cpu_backend drives it.
--
-- Written in portable synthesizable VHDL-93.
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;

use work.cpu_types_pkg.all;

entity decode_operands is
  port (
    rd          : in  reg_idx_t;
    rb          : in  reg_idx_t;
    qb          : in  word_t;
    imm16       : in  imm_t;
    next_seq_pc : in  addr_t;
    is_swp      : in  std_logic;
    swp_step    : in  std_logic;
    is_imm      : in  std_logic;
    is_call     : in  std_logic;
    imm_signed  : in  std_logic := '1';
    dst         : out reg_idx_t;
    b_seed      : out word_t;
    imm12       : out addr_t
  );
end entity decode_operands;

architecture rtl of decode_operands is
  constant CALL_PAD : std_logic_vector(DATA_WIDTH-ADDR_WIDTH-1 downto 0) := (others => '0');
begin
  dst   <= rb when (is_swp = '1' and swp_step = '1') else rd;
  imm12 <= imm16(ADDR_WIDTH-1 downto 0);

  b_seed_proc : process (qb, imm16, next_seq_pc, is_imm, is_call, imm_signed)
    variable sign_ext : std_logic_vector(DATA_WIDTH-IMM_WIDTH-1 downto 0);
  begin
    sign_ext := (others => imm16(IMM_WIDTH-1) and imm_signed);
    if is_call = '1' then
      b_seed <= CALL_PAD & next_seq_pc;
    elsif is_imm = '1' then
      b_seed <= sign_ext & imm16;
    else
      b_seed <= qb;
    end if;
  end process b_seed_proc;
end architecture rtl;
