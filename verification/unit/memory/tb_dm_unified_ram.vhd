-------------------------------------------------------------------------------
-- tb_dm_unified_ram (VHDL-2008, simulation only)
--
-- D3 verification for rtl/memory/unified_ram.vhd:
--   * Initializes tested addresses via synchronous writes (no array reset).
--   * Verifies 1-cycle synchronous read latency: changing addr before a rising
--     edge does NOT change q until after the rising sampling edge.
--   * Verifies q holds its previous value across write cycles (both same and
--     different target addresses).
--   * Exercises adjacent and alternating accesses at 0x000, 0x001, 0xFFE, 0xFFF.
--   * Runs a deterministic seeded randomized read/write regression against a
--     golden 4096-word model (seed = 0x2A30_AA01).
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.cpu_types_pkg.all;
use work.tb_util_pkg.all;

entity tb_dm_unified_ram is
end entity tb_dm_unified_ram;

architecture sim of tb_dm_unified_ram is
  constant CLK_PERIOD : time := 10 ns;

  signal clk_s   : std_logic := '0';
  signal we_s    : std_logic := '0';
  signal addr_s  : addr_t    := (others => '0');
  signal wdata_s : word_t    := (others => '0');
  signal q_s     : word_t;

  type addr_word_t is record
    addr : addr_t;
    data : word_t;
  end record;
  type init_table_t is array (natural range <>) of addr_word_t;

  -- Editable directed boundary vectors
  constant BOUNDARY_VECS : init_table_t := (
    (x"000", x"0000A000"),
    (x"001", x"1111B001"),
    (x"002", x"2222C002"),
    (x"7FF", x"7FFF7777"),
    (x"800", x"80008888"),
    (x"FFE", x"FFEE0FFE"),
    (x"FFF", x"FFFF0FFF")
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
  dut : entity work.unified_ram
    port map (
      clk   => clk_s,
      we    => we_s,
      addr  => addr_s,
      wdata => wdata_s,
      q     => q_s
    );

  main : process
    type mem_model_t is array (0 to MEM_DEPTH-1) of word_t;
    type bool_array_t is array (0 to MEM_DEPTH-1) of boolean;

    constant RAND_SEED : unsigned(31 downto 0) := x"2A30AA01";
    constant NUM_RAND  : natural := 512;

    variable model     : mem_model_t  := (others => (others => '0'));
    variable init_mask : bool_array_t := (others => false);
    variable exp_q     : word_t       := (others => '0');
    variable rng       : unsigned(31 downto 0) := RAND_SEED;
    variable v_addr    : natural;
    variable v_we      : std_logic;
    variable v_wdata   : word_t;

    procedure tick is
    begin
      wait for CLK_PERIOD / 2;
      clk_s <= '1';
      wait for CLK_PERIOD / 2;
      clk_s <= '0';
    end procedure;
  begin
    ---------------------------------------------------------------------------
    -- 1. Write boundary addresses (000, 001, 002, 7FF, 800, FFE, FFF)
    ---------------------------------------------------------------------------
    for i in BOUNDARY_VECS'range loop
      we_s    <= '1';
      addr_s  <= BOUNDARY_VECS(i).addr;
      wdata_s <= BOUNDARY_VECS(i).data;
      tick;
      model(to_integer(unsigned(BOUNDARY_VECS(i).addr)))     := BOUNDARY_VECS(i).data;
      init_mask(to_integer(unsigned(BOUNDARY_VECS(i).addr))) := true;
    end loop;

    ---------------------------------------------------------------------------
    -- 2. Read 0x000, then verify q does NOT change mid-cycle when addr -> 0xFFF
    ---------------------------------------------------------------------------
    we_s   <= '0';
    addr_s <= x"000";
    tick;
    exp_q := model(16#000#);
    check_equal(q_s, exp_q, "D3 read 0x000 after edge");

    -- Change address to 0xFFF mid-cycle: q must still hold 0x000's word until edge
    addr_s <= x"FFF";
    wait for 2 ns;
    check_equal(q_s, exp_q, "D3 q must not change before rising edge");
    tick;
    exp_q := model(16#FFF#);
    check_equal(q_s, exp_q, "D3 read 0xFFF after edge");

    ---------------------------------------------------------------------------
    -- 3. Verify q holds on write (both writing to a different address and
    --    writing to the same address currently reflected on q)
    ---------------------------------------------------------------------------
    -- Write to 0x001 while q holds M[0xFFF]
    we_s    <= '1';
    addr_s  <= x"001";
    wdata_s <= x"DEADBEEF";
    wait for 1 ns;
    check_equal(q_s, exp_q, "D3 q holds before write edge (diff addr)");
    tick;
    model(16#001#) := x"DEADBEEF";
    check_equal(q_s, exp_q, "D3 q holds AFTER write edge (diff addr 0x001)");

    -- Write to 0xFFF (same address that produced q): q must still hold old M[0xFFF]
    we_s    <= '1';
    addr_s  <= x"FFF";
    wdata_s <= x"CAFEBABE";
    tick;
    model(16#FFF#) := x"CAFEBABE";
    check_equal(q_s, exp_q, "D3 q holds AFTER write edge (same addr 0xFFF)");

    ---------------------------------------------------------------------------
    -- 4. Adjacent & alternating accesses to 0x000, 0x001, 0xFFF, 0xFFE
    ---------------------------------------------------------------------------
    we_s <= '0';
    addr_s <= x"001";
    wait for 1 ns;
    check_equal(q_s, exp_q, "D3 q unchanged before reading updated 0x001");
    tick;
    exp_q := model(16#001#);
    check_equal(q_s, x"DEADBEEF", "D3 read updated 0x001");

    addr_s <= x"FFF";
    tick;
    exp_q := model(16#FFF#);
    check_equal(q_s, x"CAFEBABE", "D3 read updated 0xFFF");

    addr_s <= x"000";
    tick;
    exp_q := model(16#000#);
    check_equal(q_s, x"0000A000", "D3 alternating read 0x000");

    addr_s <= x"001";
    tick;
    exp_q := model(16#001#);
    check_equal(q_s, x"DEADBEEF", "D3 adjacent read 0x001");

    addr_s <= x"FFE";
    tick;
    exp_q := model(16#FFE#);
    check_equal(q_s, x"FFEE0FFE", "D3 adjacent read 0xFFE");

    addr_s <= x"FFF";
    tick;
    exp_q := model(16#FFF#);
    check_equal(q_s, x"CAFEBABE", "D3 adjacent read 0xFFF");

    ---------------------------------------------------------------------------
    -- 5. Seeded randomized read/write stress over initialized subset + new
    --    addresses across all 4096 words (always writes before first read of an addr)
    ---------------------------------------------------------------------------
    -- Pre-initialize 32 scattered addresses across the 4096-word space
    for j in 0 to 31 loop
      v_addr  := (j * 131) mod MEM_DEPTH;
      rng     := next_rand(rng);
      v_wdata := std_logic_vector(rng);
      we_s    <= '1';
      addr_s  <= std_logic_vector(to_unsigned(v_addr, ADDR_WIDTH));
      wdata_s <= v_wdata;
      tick;
      model(v_addr)     := v_wdata;
      init_mask(v_addr) := true;
      check_equal(q_s, exp_q, "D3 scatter init write holds q #" & integer'image(j));
    end loop;

    for k in 1 to NUM_RAND loop
      rng     := next_rand(rng);
      v_wdata := std_logic_vector(rng);
      rng     := next_rand(rng);
      v_we    := std_logic(rng(0));
      -- Pick from either full 4096 range (if write) or known-initialized pool (if read)
      if v_we = '1' then
        v_addr := to_integer(rng(12 downto 1));
      else
        v_addr := (to_integer(rng(5 downto 1)) * 131) mod MEM_DEPTH;
      end if;

      we_s    <= v_we;
      addr_s  <= std_logic_vector(to_unsigned(v_addr, ADDR_WIDTH));
      wdata_s <= v_wdata;
      wait for 1 ns;
      -- Pre-edge q must remain unchanged
      check_equal(q_s, exp_q, "D3 RAND#" & integer'image(k) & " (seed=2A30AA01) pre-edge q");

      tick;
      if v_we = '1' then
        model(v_addr)     := v_wdata;
        init_mask(v_addr) := true;
        -- q holds exp_q on write
      else
        exp_q := model(v_addr);
      end if;
      check_equal(q_s, exp_q, "D3 RAND#" & integer'image(k) & " (seed=2A30AA01) post-edge q");
    end loop;

    report "tb_dm_unified_ram: verified boundary timing, q-hold-on-write, and " &
           integer'image(NUM_RAND) & " random ops (seed=0x2A30AA01)" severity note;
    tb_pass("tb_dm_unified_ram");
    wait;
  end process main;
end architecture sim;
