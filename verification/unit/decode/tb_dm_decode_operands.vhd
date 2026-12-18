-------------------------------------------------------------------------------
-- tb_dm_decode_operands (VHDL-2008, simulation only)
--
-- D1e, D1f, D1g verification for rtl/decode/decode_operands.vhd:
--   * Editable directed vector table covering:
--       - D1f: 0000, 7FFF, 8000, FFFF sign-extension, shift low-16 preservation,
--              LDD/STD passing qb on b_seed while slicing imm12 independently.
--       - D1g: CALL at FFE (next_seq_pc = 000) target 123, plus nonzero
--              next_seq_pc with nonzero qb.
--       - D1e: SWAP step 0 (dst = rd) and step 1 (dst = rb), plus non-SWAP
--              with swp_step = '1' keeping dst = rd.
--   * TA release: imm_signed. The directed table runs with imm_signed = '1'
--     (IADD, sign extension); a second directed set checks imm_signed = '0'
--     (LDM, zero extension) on 0000, 7FFF, 8000, FFFC, FFFF; the random part
--     draws imm_signed.
--   * Deterministic seeded randomized checks (recorded seed = 0x2A10_DE01).
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.cpu_types_pkg.all;
use work.tb_util_pkg.all;

entity tb_dm_decode_operands is
end entity tb_dm_decode_operands;

architecture sim of tb_dm_decode_operands is
  signal rd_s          : reg_idx_t := (others => '0');
  signal rb_s          : reg_idx_t := (others => '0');
  signal qb_s          : word_t    := (others => '0');
  signal imm16_s       : imm_t     := (others => '0');
  signal next_seq_pc_s : addr_t    := (others => '0');
  signal is_swp_s      : std_logic := '0';
  signal swp_step_s    : std_logic := '0';
  signal is_imm_s      : std_logic := '0';
  signal is_call_s     : std_logic := '0';
  signal imm_signed_s  : std_logic := '1';

  signal dst_s         : reg_idx_t;
  signal b_seed_s      : word_t;
  signal imm12_s       : addr_t;

  type vec_t is record
    id          : string(1 to 18);
    rd          : reg_idx_t;
    rb          : reg_idx_t;
    qb          : word_t;
    imm16       : imm_t;
    next_seq_pc : addr_t;
    is_swp      : std_logic;
    swp_step    : std_logic;
    is_imm      : std_logic;
    is_call     : std_logic;
    exp_dst     : reg_idx_t;
    exp_b_seed  : word_t;
    exp_imm12   : addr_t;
  end record;

  type vec_array_t is array (natural range <>) of vec_t;

  -- Editable directed test vectors
  constant VECTORS : vec_array_t := (
    -- D1f: Immediate sign extension boundaries
    ("D1f_IMM_0000      ", "001", "010", x"DEADBEEF", x"0000", x"ABC", '0', '0', '1', '0',
                           "001", x"00000000", x"000"),
    ("D1f_IMM_7FFF      ", "011", "100", x"CAFEBABE", x"7FFF", x"ABC", '0', '0', '1', '0',
                           "011", x"00007FFF", x"FFF"),
    ("D1f_IMM_8000      ", "101", "110", x"12345678", x"8000", x"ABC", '0', '0', '1', '0',
                           "101", x"FFFF8000", x"000"),
    ("D1f_IMM_FFFF      ", "111", "000", x"0F0F0F0F", x"FFFF", x"ABC", '0', '0', '1', '0',
                           "111", x"FFFFFFFF", x"FFF"),
    -- D1f: Shift count preservation in low 16 bits (e.g., 0x0020 and 0x801F)
    ("D1f_SHF_0020      ", "010", "000", x"55555555", x"0020", x"111", '0', '0', '1', '0',
                           "010", x"00000020", x"020"),
    ("D1f_SHF_801F      ", "010", "000", x"55555555", x"801F", x"111", '0', '0', '1', '0',
                           "010", x"FFFF801F", x"01F"),
    -- D1f: LDD / STD use imm12 independently while b_seed passes qb unchanged
    ("D1f_LDD_IMM12     ", "100", "000", x"AAAA1234", x"F456", x"222", '0', '0', '0', '0',
                           "100", x"AAAA1234", x"456"),
    ("D1f_STD_QB_IMM12  ", "000", "110", x"98765432", x"89AB", x"222", '0', '0', '0', '0',
                           "000", x"98765432", x"9AB"),
    -- D1g: CALL at FFE -> next_seq_pc = 000 after wrap, target = 123
    ("D1g_CALL_WRAP_000 ", "000", "011", x"FEEDFACE", x"0123", x"000", '0', '0', '0', '1',
                           "000", x"00000000", x"123"),
    -- D1g: CALL with nonzero return address and nonzero qb + upper imm bits
    ("D1g_CALL_NONZERO  ", "000", "101", x"89ABCDEF", x"F789", x"A5C", '0', '0', '0', '1',
                           "000", x"00000A5C", x"789"),
    -- D1e: SWAP step 0 selects rd, step 1 selects rb
    ("D1e_SWAP_STEP0    ", "001", "010", x"11223344", x"ABCD", x"333", '1', '0', '0', '0',
                           "001", x"11223344", x"BCD"),
    ("D1e_SWAP_STEP1    ", "001", "010", x"11223344", x"ABCD", x"333", '1', '1', '0', '0',
                           "010", x"11223344", x"BCD"),
    -- Non-SWAP with swp_step = '1' must still select rd
    ("D1e_NONSWAP_STEP1 ", "110", "011", x"76543210", x"1234", x"444", '0', '1', '0', '0',
                           "110", x"76543210", x"234"),
    -- R0 as destination in SWAP step 1
    ("D1e_SWAP_R0_DST   ", "101", "000", x"A5A5A5A5", x"0000", x"001", '1', '1', '0', '0',
                           "000", x"A5A5A5A5", x"000")
  );

  -- Simple deterministic xorshift32 PRNG for reproducible randomized tests
  function next_rand (state : unsigned(31 downto 0)) return unsigned is
    variable x : unsigned(31 downto 0) := state;
  begin
    x := x xor shift_left(x, 13);
    x := x xor shift_right(x, 17);
    x := x xor shift_left(x, 5);
    return x;
  end function;
begin
  dut : entity work.decode_operands
    port map (
      rd          => rd_s,
      rb          => rb_s,
      qb          => qb_s,
      imm16       => imm16_s,
      next_seq_pc => next_seq_pc_s,
      is_swp      => is_swp_s,
      swp_step    => swp_step_s,
      is_imm      => is_imm_s,
      is_call     => is_call_s,
      imm_signed  => imm_signed_s,
      dst         => dst_s,
      b_seed      => b_seed_s,
      imm12       => imm12_s
    );

  main : process
    constant RAND_SEED : unsigned(31 downto 0) := x"2A10DE01";
    constant NUM_RAND  : natural := 512;
    variable rng       : unsigned(31 downto 0) := RAND_SEED;
    variable r_qb      : word_t;
    variable r_imm16   : imm_t;
    variable r_pc      : addr_t;
    variable r_rd      : reg_idx_t;
    variable r_rb      : reg_idx_t;
    variable r_swp     : std_logic;
    variable r_step    : std_logic;
    variable r_imm     : std_logic;
    variable r_call    : std_logic;
    variable r_signed  : std_logic;
    type ldm_vec_t is array (0 to 4) of imm_t;
    constant LDM_IMMS  : ldm_vec_t := (x"0000", x"7FFF", x"8000", x"FFFC", x"FFFF");
    variable mode      : natural;
    variable exp_dst   : reg_idx_t;
    variable exp_b     : word_t;
    variable exp_i12   : addr_t;
  begin
    -- Directed checks
    for i in VECTORS'range loop
      rd_s          <= VECTORS(i).rd;
      rb_s          <= VECTORS(i).rb;
      qb_s          <= VECTORS(i).qb;
      imm16_s       <= VECTORS(i).imm16;
      next_seq_pc_s <= VECTORS(i).next_seq_pc;
      is_swp_s      <= VECTORS(i).is_swp;
      swp_step_s    <= VECTORS(i).swp_step;
      is_imm_s      <= VECTORS(i).is_imm;
      is_call_s     <= VECTORS(i).is_call;
      wait for 1 ns;

      check_equal(dst_s,    VECTORS(i).exp_dst,    VECTORS(i).id & " dst");
      check_equal(b_seed_s, VECTORS(i).exp_b_seed, VECTORS(i).id & " b_seed");
      check_equal(imm12_s,  VECTORS(i).exp_imm12,  VECTORS(i).id & " imm12");
    end loop;

    -- imm_signed = '0' (LDM): bits 31:16 are zero for every pattern.
    for i in LDM_IMMS'range loop
      rd_s <= "011";  rb_s <= "000";  qb_s <= x"DEADBEEF";
      imm16_s <= LDM_IMMS(i);  next_seq_pc_s <= x"123";
      is_swp_s <= '0';  swp_step_s <= '0';  is_imm_s <= '1';  is_call_s <= '0';
      imm_signed_s <= '0';
      wait for 1 ns;
      check_equal(b_seed_s, x"0000" & LDM_IMMS(i), "LDM zero-extend " & to_hstring(LDM_IMMS(i)));
      check_equal(imm12_s, LDM_IMMS(i)(11 downto 0), "LDM imm12 " & to_hstring(LDM_IMMS(i)));
      -- Without is_imm the flag has no effect.
      is_imm_s <= '0';
      wait for 1 ns;
      check_equal(b_seed_s, x"DEADBEEF", "imm_signed ignored without is_imm");
    end loop;
    imm_signed_s <= '1';

    -- Seeded randomized checks (valid mutually exclusive mode selection: normal, imm, call)
    for k in 1 to NUM_RAND loop
      rng     := next_rand(rng);
      r_qb    := std_logic_vector(rng);
      rng     := next_rand(rng);
      r_imm16 := std_logic_vector(rng(15 downto 0));
      r_pc    := std_logic_vector(rng(27 downto 16));
      r_rd    := std_logic_vector(rng(30 downto 28));
      rng     := next_rand(rng);
      r_rb    := std_logic_vector(rng(2 downto 0));
      r_swp   := std_logic(rng(3));
      r_step  := std_logic(rng(4));
      mode    := to_integer(rng(6 downto 5)) mod 3;
      r_signed := std_logic(rng(7));
      if mode = 0 then
        r_imm := '0'; r_call := '0';
      elsif mode = 1 then
        r_imm := '1'; r_call := '0';
      else
        r_imm := '0'; r_call := '1';
      end if;

      rd_s          <= r_rd;
      rb_s          <= r_rb;
      qb_s          <= r_qb;
      imm16_s       <= r_imm16;
      next_seq_pc_s <= r_pc;
      is_swp_s      <= r_swp;
      swp_step_s    <= r_step;
      is_imm_s      <= r_imm;
      is_call_s     <= r_call;
      imm_signed_s  <= r_signed;
      wait for 1 ns;

      -- Independent golden expectations
      if r_swp = '1' and r_step = '1' then
        exp_dst := r_rb;
      else
        exp_dst := r_rd;
      end if;

      if r_call = '1' then
        exp_b := x"00000" & r_pc;
      elsif r_imm = '1' then
        if r_imm16(15) = '1' and r_signed = '1' then
          exp_b := x"FFFF" & r_imm16;
        else
          exp_b := x"0000" & r_imm16;
        end if;
      else
        exp_b := r_qb;
      end if;

      exp_i12 := r_imm16(11 downto 0);

      check_equal(dst_s, exp_dst,
                  "RAND#" & integer'image(k) & " (seed=2A10DE01) dst");
      check_equal(b_seed_s, exp_b,
                  "RAND#" & integer'image(k) & " (seed=2A10DE01) b_seed");
      check_equal(imm12_s, exp_i12,
                  "RAND#" & integer'image(k) & " (seed=2A10DE01) imm12");
    end loop;

    report "tb_dm_decode_operands: checked " & integer'image(VECTORS'length) &
           " directed + " & integer'image(NUM_RAND) & " random (seed=0x2A10DE01)" severity note;
    tb_pass("tb_dm_decode_operands");
    wait;
  end process main;
end architecture sim;
