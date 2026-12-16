-------------------------------------------------------------------------------
-- tb_dm_register_file (VHDL-2008, simulation only)
--
-- D2 verification for rtl/decode/register_file.vhd:
--   * No assumed initial RF state: holds we='0' initially and preloads all
--     8 registers (R0..R7) via synchronous writes.
--   * Verifies R0 is fully writable and bypassable.
--   * Verifies asynchronous (combinational) reads change mid-cycle without a
--     clock edge.
--   * Verifies synchronous rising-edge write storage persists after we='0'.
--   * Verifies independent bypass on ra only, rb only, both ra and rb,
--     neither matching, and NO bypass when we='0' with matching address.
--   * Verifies consecutive writes and that the unrelated read port preserves
--     older stored data.
--   * Seeded randomized stress test (seed = 0x2A20_RF02) against golden model.
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.cpu_types_pkg.all;
use work.tb_util_pkg.all;

entity tb_dm_register_file is
end entity tb_dm_register_file;

architecture sim of tb_dm_register_file is
  constant CLK_PERIOD : time := 10 ns;

  signal clk_s   : std_logic := '0';
  signal we_s    : std_logic := '0';
  signal waddr_s : reg_idx_t := (others => '0');
  signal wdata_s : word_t    := (others => '0');
  signal ra_s    : reg_idx_t := (others => '0');
  signal rb_s    : reg_idx_t := (others => '0');
  signal qa_s    : word_t;
  signal qb_s    : word_t;

  type word_array_t is array (0 to NUM_REGS-1) of word_t;

  -- Editable preload table for R0..R7
  constant PRELOAD_DATA : word_array_t := (
    0 => x"1000A000",
    1 => x"2111B111",
    2 => x"3222C222",
    3 => x"4333D333",
    4 => x"5444E444",
    5 => x"6555F555",
    6 => x"76660666",
    7 => x"87771777"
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
  dut : entity work.register_file
    port map (
      clk   => clk_s,
      we    => we_s,
      waddr => waddr_s,
      wdata => wdata_s,
      ra    => ra_s,
      rb    => rb_s,
      qa    => qa_s,
      qb    => qb_s
    );

  main : process
    constant RAND_SEED : unsigned(31 downto 0) := x"2A20AF02";
    constant NUM_RAND  : natural := 256;
    variable model     : word_array_t := (others => (others => '0'));
    variable rng       : unsigned(31 downto 0) := RAND_SEED;
    variable v_we      : std_logic;
    variable v_wa      : natural;
    variable v_ra      : natural;
    variable v_rb      : natural;
    variable v_wd      : word_t;
    variable exp_a     : word_t;
    variable exp_b     : word_t;

    procedure tick is
    begin
      wait for CLK_PERIOD / 2;
      clk_s <= '1';
      wait for CLK_PERIOD / 2;
      clk_s <= '0';
    end procedure;
  begin
    -- Keep WE=0 during initial idle cycle (emulates reset wrapper behavior)
    we_s <= '0';
    tick;

    ---------------------------------------------------------------------------
    -- 1. Preload all 8 registers (including R0) and verify bypass before edge
    --    and persisted storage after edge with we = '0'.
    ---------------------------------------------------------------------------
    for r in 0 to NUM_REGS-1 loop
      we_s    <= '1';
      waddr_s <= std_logic_vector(to_unsigned(r, REG_IDX_WIDTH));
      wdata_s <= PRELOAD_DATA(r);
      ra_s    <= std_logic_vector(to_unsigned(r, REG_IDX_WIDTH));
      rb_s    <= std_logic_vector(to_unsigned(r, REG_IDX_WIDTH));
      wait for 1 ns;
      -- Before rising edge, both ports must see bypass data
      check_equal(qa_s, PRELOAD_DATA(r), "D2 preload bypass qa R" & integer'image(r));
      check_equal(qb_s, PRELOAD_DATA(r), "D2 preload bypass qb R" & integer'image(r));

      tick;
      model(r) := PRELOAD_DATA(r);

      -- Deassert WE and change wdata to a sentinel: stored value must persist
      we_s    <= '0';
      wdata_s <= x"BAD0BAD0";
      wait for 1 ns;
      check_equal(qa_s, PRELOAD_DATA(r), "D2 stored qa R" & integer'image(r));
      check_equal(qb_s, PRELOAD_DATA(r), "D2 stored qb R" & integer'image(r));
    end loop;

    ---------------------------------------------------------------------------
    -- 2. Asynchronous read sweep: change ra and rb with no clock edges at all
    ---------------------------------------------------------------------------
    we_s <= '0';
    for a in 0 to NUM_REGS-1 loop
      for b in 0 to NUM_REGS-1 loop
        ra_s <= std_logic_vector(to_unsigned(a, REG_IDX_WIDTH));
        rb_s <= std_logic_vector(to_unsigned(b, REG_IDX_WIDTH));
        wait for 1 ns;
        check_equal(qa_s, model(a), "D2 async sweep qa R" & integer'image(a));
        check_equal(qb_s, model(b), "D2 async sweep qb R" & integer'image(b));
      end loop;
    end loop;

    ---------------------------------------------------------------------------
    -- 3. Targeted bypass matrix:
    --    (a) R0 match on ra only (rb reads unrelated R5)
    --    (b) R3 match on rb only (ra reads unrelated R0)
    --    (c) Both ra and rb match R0 simultaneously
    --    (d) Neither ra (R1) nor rb (R2) matches write to R7
    --    (e) WE=0 with matching address must NOT bypass or overwrite storage
    ---------------------------------------------------------------------------
    -- (a) ra=R0 bypass, rb=R5 unrelated
    we_s    <= '1';
    waddr_s <= "000";
    wdata_s <= x"0000BEEF";
    ra_s    <= "000";
    rb_s    <= "101";
    wait for 1 ns;
    check_equal(qa_s, x"0000BEEF", "D2 bypass ra=R0 only");
    check_equal(qb_s, model(5),    "D2 unrelated rb=R5 holds old value");
    -- Abort write before edge by dropping we_s to '0': R0 must STILL hold old PRELOAD_DATA(0)!
    we_s <= '0';
    wait for 1 ns;
    check_equal(qa_s, model(0), "D2 dropping we before edge restores old R0");
    tick;
    check_equal(qa_s, model(0), "D2 we=0 edge did not overwrite R0");

    -- Now actually commit the R0 write
    we_s    <= '1';
    waddr_s <= "000";
    wdata_s <= x"0000BEEF";
    wait for 1 ns;
    check_equal(qa_s, x"0000BEEF", "D2 R0 bypass before commit edge");
    tick;
    model(0) := x"0000BEEF";
    we_s    <= '0';
    wdata_s <= x"99999999";
    wait for 1 ns;
    check_equal(qa_s, x"0000BEEF", "D2 R0 committed storage persists");

    -- (b) rb=R3 bypass, ra=R0 unrelated
    we_s    <= '1';
    waddr_s <= "011";
    wdata_s <= x"CAFE0003";
    ra_s    <= "000";
    rb_s    <= "011";
    wait for 1 ns;
    check_equal(qa_s, model(0),    "D2 unrelated ra=R0 holds committed value");
    check_equal(qb_s, x"CAFE0003", "D2 bypass rb=R3 only");
    tick;
    model(3) := x"CAFE0003";

    -- (c) Both ra and rb match R0 on consecutive write
    we_s    <= '1';
    waddr_s <= "000";
    wdata_s <= x"FACE0000";
    ra_s    <= "000";
    rb_s    <= "000";
    wait for 1 ns;
    check_equal(qa_s, x"FACE0000", "D2 both match R0 qa");
    check_equal(qb_s, x"FACE0000", "D2 both match R0 qb");
    tick;
    model(0) := x"FACE0000";

    -- (d) Consecutive write to R7 while ra=R1, rb=R2 (no match)
    we_s    <= '1';
    waddr_s <= "111";
    wdata_s <= x"7777AAAA";
    ra_s    <= "001";
    rb_s    <= "010";
    wait for 1 ns;
    check_equal(qa_s, model(1), "D2 no-match qa=R1");
    check_equal(qb_s, model(2), "D2 no-match qb=R2");
    tick;
    model(7) := x"7777AAAA";

    -- Immediate consecutive overwrite of R7 on next cycle
    we_s    <= '1';
    waddr_s <= "111";
    wdata_s <= x"7777BBBB";
    ra_s    <= "111";
    rb_s    <= "011";
    wait for 1 ns;
    check_equal(qa_s, x"7777BBBB", "D2 consecutive R7 bypass");
    check_equal(qb_s, model(3),    "D2 unrelated R3");
    tick;
    model(7) := x"7777BBBB";

    -- (e) WE=0 with matching addresses must NOT bypass
    we_s    <= '0';
    waddr_s <= "111";
    wdata_s <= x"DEADC0DE";
    ra_s    <= "111";
    rb_s    <= "111";
    wait for 1 ns;
    check_equal(qa_s, model(7), "D2 we=0 no bypass qa");
    check_equal(qb_s, model(7), "D2 we=0 no bypass qb");
    tick;
    check_equal(qa_s, model(7), "D2 we=0 post-edge qa unchanged");

    ---------------------------------------------------------------------------
    -- 4. Seeded randomized read/write/bypass stress against golden model
    ---------------------------------------------------------------------------
    for k in 1 to NUM_RAND loop
      rng  := next_rand(rng);
      v_wd := std_logic_vector(rng);
      rng  := next_rand(rng);
      v_wa := to_integer(rng(2 downto 0));
      v_ra := to_integer(rng(5 downto 3));
      v_rb := to_integer(rng(8 downto 6));
      v_we := std_logic(rng(9));

      we_s    <= v_we;
      waddr_s <= std_logic_vector(to_unsigned(v_wa, REG_IDX_WIDTH));
      wdata_s <= v_wd;
      ra_s    <= std_logic_vector(to_unsigned(v_ra, REG_IDX_WIDTH));
      rb_s    <= std_logic_vector(to_unsigned(v_rb, REG_IDX_WIDTH));
      wait for 1 ns;

      if v_we = '1' and v_wa = v_ra then
        exp_a := v_wd;
      else
        exp_a := model(v_ra);
      end if;
      if v_we = '1' and v_wa = v_rb then
        exp_b := v_wd;
      else
        exp_b := model(v_rb);
      end if;

      check_equal(qa_s, exp_a, "D2 RAND#" & integer'image(k) & " (seed=2A20AF02) pre-edge qa");
      check_equal(qb_s, exp_b, "D2 RAND#" & integer'image(k) & " (seed=2A20AF02) pre-edge qb");

      tick;
      if v_we = '1' then
        model(v_wa) := v_wd;
      end if;

      -- Deassert WE and verify committed reads
      we_s <= '0';
      wait for 1 ns;
      check_equal(qa_s, model(v_ra), "D2 RAND#" & integer'image(k) & " (seed=2A20AF02) post-edge qa");
      check_equal(qb_s, model(v_rb), "D2 RAND#" & integer'image(k) & " (seed=2A20AF02) post-edge qb");
    end loop;

    report "tb_dm_register_file: verified preload, 64 async pairs, bypass matrix, and " &
           integer'image(NUM_RAND) & " random ops (seed=0x2A20AF02)" severity note;
    tb_pass("tb_dm_register_file");
    wait;
  end process main;
end architecture sim;
