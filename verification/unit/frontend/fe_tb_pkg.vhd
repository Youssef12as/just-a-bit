-------------------------------------------------------------------------------
-- fe_tb_pkg (VHDL-2008, simulation only)
--
-- Shared encoding, formatting, and PRNG helpers for Phase 2B frontend benches
-- under verification/unit/frontend/. Does not duplicate DUT control logic.
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.cpu_types_pkg.all;
use work.isa_pkg.all;

package fe_tb_pkg is

  -- Encode a 32-bit instruction Word 1 from opcode, rd, ra, rb, idx
  function enc_w1(
    op  : opcode_t;
    rd  : natural := 0;
    ra  : natural := 0;
    rb  : natural := 0;
    idx : std_logic := '0'
  ) return word_t;

  -- Encode a 32-bit instruction Word 2 (16-bit immediate in bits 15..0)
  function enc_w2(imm : natural) return word_t;
  function enc_w2_slv(imm : imm_t) return word_t;

  -- Extract 15-bit header from 32-bit Word 1
  function word_hdr(w : word_t) return header_t;

  -- 12-bit modular address helper
  function addr_u(n : natural) return addr_t;
  function addr_add(a : addr_t; d : integer) return addr_t;

  -- 32-bit xorshift PRNG (pure, deterministic from non-zero state)
  function next_prng(state : unsigned(31 downto 0)) return unsigned;

  -- Formatting helpers for readable cycle traces
  function h12(v : addr_t) return string;
  function h16(v : imm_t) return string;
  function h32(v : word_t) return string;

end package fe_tb_pkg;

package body fe_tb_pkg is

  function enc_w1(
    op  : opcode_t;
    rd  : natural := 0;
    ra  : natural := 0;
    rb  : natural := 0;
    idx : std_logic := '0'
  ) return word_t is
    variable w : word_t := (others => '0');
  begin
    w(WORD_OPCODE_HI downto WORD_OPCODE_LO) := op;
    w(WORD_RDST_HI   downto WORD_RDST_LO)   := std_logic_vector(to_unsigned(rd mod 8, 3));
    w(WORD_RSRC1_HI  downto WORD_RSRC1_LO)  := std_logic_vector(to_unsigned(ra mod 8, 3));
    w(WORD_RSRC2_HI  downto WORD_RSRC2_LO)  := std_logic_vector(to_unsigned(rb mod 8, 3));
    w(WORD_IDX_BIT)                         := idx;
    return w;
  end function;

  function enc_w2(imm : natural) return word_t is
    variable w : word_t := (others => '0');
  begin
    w(WORD_IMM_HI downto WORD_IMM_LO) := std_logic_vector(to_unsigned(imm mod 65536, 16));
    return w;
  end function;

  function enc_w2_slv(imm : imm_t) return word_t is
    variable w : word_t := (others => '0');
  begin
    w(WORD_IMM_HI downto WORD_IMM_LO) := imm;
    return w;
  end function;

  function word_hdr(w : word_t) return header_t is
  begin
    return w(WORD_HEADER_HI downto WORD_HEADER_LO);
  end function;

  function addr_u(n : natural) return addr_t is
  begin
    return std_logic_vector(to_unsigned(n mod MEM_DEPTH, ADDR_WIDTH));
  end function;

  function addr_add(a : addr_t; d : integer) return addr_t is
    variable v : integer;
  begin
    v := (to_integer(unsigned(a)) + d) mod MEM_DEPTH;
    if v < 0 then
      v := v + MEM_DEPTH;
    end if;
    return std_logic_vector(to_unsigned(v, ADDR_WIDTH));
  end function;

  function next_prng(state : unsigned(31 downto 0)) return unsigned is
    variable x : unsigned(31 downto 0) := state;
  begin
    if x = 0 then
      x := x"A5A55A5A";
    end if;
    x := x xor shift_left(x, 13);
    x := x xor shift_right(x, 17);
    x := x xor shift_left(x, 5);
    return x;
  end function;

  function h12(v : addr_t) return string is
  begin
    return to_hstring(v);
  end function;

  function h16(v : imm_t) return string is
  begin
    return to_hstring(v);
  end function;

  function h32(v : word_t) return string is
  begin
    return to_hstring(v);
  end function;

end package body fe_tb_pkg;
