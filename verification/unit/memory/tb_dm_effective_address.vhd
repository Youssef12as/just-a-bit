-------------------------------------------------------------------------------
-- tb_dm_effective_address (VHDL-2008, simulation only)
--
-- D3 verification for rtl/memory/effective_address.vhd:
--   * Editable directed vector table: FFF+1, 000+FFF, high base bits ignored,
--     negative 12-bit offsets, non-wrapping sum, boundary sums.
--   * Deterministic seeded randomized checks (seed = 0x2A31_EA02).
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.cpu_types_pkg.all;
use work.tb_util_pkg.all;

entity tb_dm_effective_address is
end entity tb_dm_effective_address;

architecture sim of tb_dm_effective_address is
  signal base_s     : word_t := (others => '0');
  signal offset12_s : addr_t := (others => '0');
  signal ea_s       : addr_t;

  type ea_vec_t is record
    id       : string(1 to 18);
    base     : word_t;
    offset12 : addr_t;
    exp_ea   : addr_t;
  end record;
  type ea_vec_array_t is array (natural range <>) of ea_vec_t;

  -- Editable directed vector table
  constant VECTORS : ea_vec_array_t := (
    ("EA_ZERO_ZERO      ", x"00000000", x"000", x"000"),
    ("EA_FFF_PLUS_1     ", x"00000FFF", x"001", x"000"),
    ("EA_000_PLUS_FFF   ", x"00000000", x"FFF", x"FFF"),
    ("EA_NONWRAP_SUM    ", x"00000120", x"034", x"154"),
    ("EA_HIGH_BASE_BITS ", x"FFFFF100", x"025", x"125"),
    ("EA_HIGH_WRAP      ", x"DEADAF00", x"200", x"100"),
    ("EA_NEG_OFFSET_M1  ", x"00000010", x"FFF", x"00F"), -- + (-1 mod 4096)
    ("EA_NEG_OFFSET_M16 ", x"00000005", x"FF0", x"FF5"), -- 5 + (-16) = -11 = 0xFF5
    ("EA_NEG_OFFSET_800 ", x"12345800", x"800", x"000"), -- 0x800 + 0x800 = 0x000
    ("EA_MAX_PLUS_MAX   ", x"FFFFFFFF", x"FFF", x"FFE")
  );

  function next_rand (state : unsigned(31 downto 0)) return unsigned is
    variable x : unsigned(31 downto 0) := state;
  begin
    x := x xor shift_left(x, 13);
    x := x xor shift_right(x, 17);
    x := x xor shift_left(x, 5);
    return x;
  end function;
begin
  dut : entity work.effective_address
    port map (
      base     => base_s,
      offset12 => offset12_s,
      ea       => ea_s
    );

  main : process
    constant RAND_SEED : unsigned(31 downto 0) := x"2A31EA02";
    constant NUM_RAND  : natural := 512;
    variable rng       : unsigned(31 downto 0) := RAND_SEED;
    variable v_base    : word_t;
    variable v_off     : addr_t;
    variable exp_int   : natural;
  begin
    for i in VECTORS'range loop
      base_s     <= VECTORS(i).base;
      offset12_s <= VECTORS(i).offset12;
      wait for 1 ns;
      check_equal(ea_s, VECTORS(i).exp_ea, VECTORS(i).id);
    end loop;

    for k in 1 to NUM_RAND loop
      rng    := next_rand(rng);
      v_base := std_logic_vector(rng);
      rng    := next_rand(rng);
      v_off  := std_logic_vector(rng(11 downto 0));

      base_s     <= v_base;
      offset12_s <= v_off;
      wait for 1 ns;

      -- Independent integer modulo 4096 calculation
      exp_int := (to_integer(unsigned(v_base(11 downto 0))) + to_integer(unsigned(v_off))) mod 4096;
      check_equal(ea_s, std_logic_vector(to_unsigned(exp_int, ADDR_WIDTH)),
                  "EA RAND#" & integer'image(k) & " (seed=2A31EA02)");
    end loop;

    report "tb_dm_effective_address: checked " & integer'image(VECTORS'length) &
           " directed + " & integer'image(NUM_RAND) & " random (seed=0x2A31EA02)" severity note;
    tb_pass("tb_dm_effective_address");
    wait;
  end process main;
end architecture sim;
