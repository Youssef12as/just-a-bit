-------------------------------------------------------------------------------
-- tb_dm_instruction_fields (VHDL-2008, simulation only)
--
-- D1a verification for rtl/decode/instruction_fields.vhd:
--   * Directed checks (editable table) including INT 1 and distinct registers.
--   * Exhaustive verification across all 32,768 15-bit header values compared
--     against independent arithmetic bit-extraction.
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.cpu_types_pkg.all;
use work.isa_pkg.all;
use work.tb_util_pkg.all;

entity tb_dm_instruction_fields is
end entity tb_dm_instruction_fields;

architecture sim of tb_dm_instruction_fields is
  signal header_s : header_t := (others => '0');
  signal opcode_s : opcode_t;
  signal rd_s     : reg_idx_t;
  signal ra_s     : reg_idx_t;
  signal rb_s     : reg_idx_t;
  signal idx_s    : std_logic;

  type directed_vec_t is record
    label_id : string(1 to 16);
    hdr      : header_t;
    exp_op   : natural;
    exp_rd   : natural;
    exp_ra   : natural;
    exp_rb   : natural;
    exp_idx  : std_logic;
  end record;

  type directed_vec_array_t is array (natural range <>) of directed_vec_t;

  -- Editable directed vector table covering distinct fields, boundaries & INT 1.
  constant DIRECTED_VECS : directed_vec_array_t := (
    ("D1a_NOP_ZERO    ", "000000000000000", 16#00#, 0, 0, 0, '0'),
    ("D1a_INT_1       ", "100010000000001", 16#11#, 0, 0, 0, '1'),
    ("D1a_INT_0       ", "100010000000000", 16#11#, 0, 0, 0, '0'),
    ("D1a_ADD_7_6_5   ", "010001111101010", 16#08#, 7, 6, 5, '0'),
    ("D1a_STD_BASE_DAT", "101110000111010", 16#17#, 0, 3, 5, '0'),
    ("D1a_SWAP_1_2    ", "011000010010100", 16#0C#, 1, 1, 2, '0'),
    ("D1a_CALL_ALL_1  ", "111011111111111", 16#1D#, 7, 7, 7, '1'),
    ("D1a_RSVD_1F_ALL1", "111111111111111", 16#1F#, 7, 7, 7, '1')
  );
begin
  dut : entity work.instruction_fields
    port map (
      header => header_s,
      opcode => opcode_s,
      rd     => rd_s,
      ra     => ra_s,
      rb     => rb_s,
      idx    => idx_s
    );

  main : process
    variable exp_op  : natural;
    variable exp_rd  : natural;
    variable exp_ra  : natural;
    variable exp_rb  : natural;
    variable exp_idx : std_logic;
  begin
    -- Directed checks
    for i in DIRECTED_VECS'range loop
      header_s <= DIRECTED_VECS(i).hdr;
      wait for 1 ns;
      check_equal(opcode_s, std_logic_vector(to_unsigned(DIRECTED_VECS(i).exp_op, 5)),
                  DIRECTED_VECS(i).label_id & " opcode");
      check_equal(rd_s, std_logic_vector(to_unsigned(DIRECTED_VECS(i).exp_rd, 3)),
                  DIRECTED_VECS(i).label_id & " rd");
      check_equal(ra_s, std_logic_vector(to_unsigned(DIRECTED_VECS(i).exp_ra, 3)),
                  DIRECTED_VECS(i).label_id & " ra");
      check_equal(rb_s, std_logic_vector(to_unsigned(DIRECTED_VECS(i).exp_rb, 3)),
                  DIRECTED_VECS(i).label_id & " rb");
      check(idx_s = DIRECTED_VECS(i).exp_idx,
            DIRECTED_VECS(i).label_id & " idx: got " & std_logic'image(idx_s) &
            ", expected " & std_logic'image(DIRECTED_VECS(i).exp_idx));
    end loop;

    -- Exhaustive sweep of all 32,768 headers (0 .. 32767)
    for h in 0 to (2**HEADER_WIDTH) - 1 loop
      header_s <= std_logic_vector(to_unsigned(h, HEADER_WIDTH));
      wait for 1 ns;

      -- Independent integer-arithmetic extraction (no package slice constants)
      exp_op  := h / 1024;           -- bits 14..10
      exp_rd  := (h / 128) mod 8;    -- bits 9..7
      exp_ra  := (h / 16) mod 8;     -- bits 6..4
      exp_rb  := (h / 2) mod 8;      -- bits 3..1
      if (h mod 2) = 1 then          -- bit 0
        exp_idx := '1';
      else
        exp_idx := '0';
      end if;

      check_equal(opcode_s, std_logic_vector(to_unsigned(exp_op, 5)),
                  "D1a h=" & integer'image(h) & " opcode");
      check_equal(rd_s, std_logic_vector(to_unsigned(exp_rd, 3)),
                  "D1a h=" & integer'image(h) & " rd");
      check_equal(ra_s, std_logic_vector(to_unsigned(exp_ra, 3)),
                  "D1a h=" & integer'image(h) & " ra");
      check_equal(rb_s, std_logic_vector(to_unsigned(exp_rb, 3)),
                  "D1a h=" & integer'image(h) & " rb");
      check(idx_s = exp_idx,
            "D1a h=" & integer'image(h) & " idx: got " & std_logic'image(idx_s) &
            ", expected " & std_logic'image(exp_idx));
    end loop;

    report "tb_dm_instruction_fields: checked " & integer'image(DIRECTED_VECS'length) &
           " directed + 32768 exhaustive headers" severity note;
    tb_pass("tb_dm_instruction_fields");
    wait;
  end process main;
end architecture sim;
