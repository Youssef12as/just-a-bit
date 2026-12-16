-------------------------------------------------------------------------------
-- tb_dm_stack_pointer (VHDL-2008, simulation only)
--
-- D3 verification for rtl/memory/stack_pointer.vhd:
--   * Synchronous reset to 0xFFF (no asynchronous change to sp before edge).
--   * Old-address push (stack_addr = sp, next sp = sp - 1).
--   * Pre-increment pop (stack_addr = sp + 1, next sp = sp + 1).
--   * Hold (sp_en = '0', both is_pop = '0' and is_pop = '1').
--   * Wrap-around in both directions (0xFFF -> 0x000 on pop; 0x000 -> 0xFFF on push).
--   * kill_ex2 suppresses EX2 push and EX2 pop (stack_addr = sp, sp holds).
--   * fsm_push is unaffected by kill_ex2, overrides simultaneous EX2 push or
--     pop, and causes exactly ONE decrement.
--   * rst overrides both fsm_push and EX2 requests.
--   * Seeded randomized control stress against independent golden model
--     (seed = 0x2A32_5P03 -> 0x2A325003).
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.cpu_types_pkg.all;
use work.tb_util_pkg.all;

entity tb_dm_stack_pointer is
end entity tb_dm_stack_pointer;

architecture sim of tb_dm_stack_pointer is
  constant CLK_PERIOD : time := 10 ns;

  signal clk_s        : std_logic := '0';
  signal rst_s        : std_logic := '0';
  signal sp_en_s      : std_logic := '0';
  signal is_pop_s     : std_logic := '0';
  signal fsm_push_s   : std_logic := '0';
  signal kill_ex2_s   : std_logic := '0';
  signal sp_s         : addr_t;
  signal stack_addr_s : addr_t;

  function next_rand (state : unsigned(31 downto 0)) return unsigned is
    variable x : unsigned(31 downto 0) := state;
  begin
    x := x xor shift_left(x, 13);
    x := x xor shift_right(x, 17);
    x := x xor shift_left(x, 5);
    return x;
  end function;
begin
  dut : entity work.stack_pointer
    port map (
      clk        => clk_s,
      rst        => rst_s,
      sp_en      => sp_en_s,
      is_pop     => is_pop_s,
      fsm_push   => fsm_push_s,
      kill_ex2   => kill_ex2_s,
      sp         => sp_s,
      stack_addr => stack_addr_s
    );

  main : process
    constant RAND_SEED : unsigned(31 downto 0) := x"2A325003";
    constant NUM_RAND  : natural := 512;
    variable rng       : unsigned(31 downto 0) := RAND_SEED;
    variable m_sp      : natural := 4095;
    variable exp_addr  : natural;
    variable next_sp   : natural;
    variable v_rst     : std_logic;
    variable v_en      : std_logic;
    variable v_pop     : std_logic;
    variable v_fsm     : std_logic;
    variable v_kill    : std_logic;

    procedure tick is
    begin
      wait for CLK_PERIOD / 2;
      clk_s <= '1';
      wait for CLK_PERIOD / 2;
      clk_s <= '0';
    end procedure;
  begin
    ---------------------------------------------------------------------------
    -- 1. Synchronous reset to 0xFFF
    ---------------------------------------------------------------------------
    rst_s <= '1'; sp_en_s <= '0'; is_pop_s <= '0'; fsm_push_s <= '0'; kill_ex2_s <= '0';
    tick;
    rst_s <= '0';
    wait for 1 ns;
    check_equal(sp_s, x"FFF", "SP reset value");
    check_equal(stack_addr_s, x"FFF", "stack_addr idle after reset");

    ---------------------------------------------------------------------------
    -- 2. Old-address push (FFF -> FFE -> FFD) + no async SP change
    ---------------------------------------------------------------------------
    sp_en_s <= '1'; is_pop_s <= '0';
    wait for 2 ns;
    check_equal(sp_s, x"FFF", "SP must not change asynchronously on push assert");
    check_equal(stack_addr_s, x"FFF", "Push exposes old SP = FFF");
    tick;
    check_equal(sp_s, x"FFE", "SP decremented to FFE");
    check_equal(stack_addr_s, x"FFE", "Second push exposes old SP = FFE");
    tick;
    check_equal(sp_s, x"FFD", "SP decremented to FFD");

    ---------------------------------------------------------------------------
    -- 3. Hold checks (sp_en = 0 with is_pop = 0 and is_pop = 1)
    ---------------------------------------------------------------------------
    sp_en_s <= '0'; is_pop_s <= '1';
    wait for 1 ns;
    check_equal(stack_addr_s, x"FFD", "Hold with is_pop=1 exposes current SP");
    tick;
    check_equal(sp_s, x"FFD", "Hold preserves SP=FFD");

    ---------------------------------------------------------------------------
    -- 4. Pre-increment pop (FFD -> FFE -> FFF -> wrap 000)
    ---------------------------------------------------------------------------
    sp_en_s <= '1'; is_pop_s <= '1';
    wait for 1 ns;
    check_equal(sp_s, x"FFD", "SP must not change asynchronously on pop assert");
    check_equal(stack_addr_s, x"FFE", "Pop exposes SP+1 = FFE");
    tick;
    check_equal(sp_s, x"FFE", "SP incremented to FFE");
    check_equal(stack_addr_s, x"FFF", "Pop exposes SP+1 = FFF");
    tick;
    check_equal(sp_s, x"FFF", "SP incremented to FFF");
    check_equal(stack_addr_s, x"000", "Pop wrap exposes SP+1 = 000");
    tick;
    check_equal(sp_s, x"000", "SP wrapped to 000 on pop");

    ---------------------------------------------------------------------------
    -- 5. Push wrap (000 -> FFF)
    ---------------------------------------------------------------------------
    sp_en_s <= '1'; is_pop_s <= '0';
    wait for 1 ns;
    check_equal(stack_addr_s, x"000", "Push at 000 exposes old SP = 000");
    tick;
    check_equal(sp_s, x"FFF", "SP wrapped to FFF on push from 000");

    ---------------------------------------------------------------------------
    -- 6. Move SP to FFC, then verify synchronous reset (no async change!)
    ---------------------------------------------------------------------------
    for k in 1 to 3 loop
      tick;
    end loop;
    check_equal(sp_s, x"FFC", "SP moved to FFC before sync-reset test");
    -- Assert rst mid-cycle alongside conflicting fsm_push and EX2 pop
    rst_s <= '1'; fsm_push_s <= '1'; sp_en_s <= '1'; is_pop_s <= '1';
    wait for 2 ns;
    check_equal(sp_s, x"FFC", "rst must NOT change SP asynchronously before clock edge");
    check_equal(stack_addr_s, x"FFC", "rst suppresses pop pre-increment on stack_addr");
    tick;
    check_equal(sp_s, x"FFF", "rst synchronously sets SP to FFF (overrides fsm_push & EX2)");
    rst_s <= '0'; fsm_push_s <= '0'; sp_en_s <= '0'; is_pop_s <= '0';

    ---------------------------------------------------------------------------
    -- 7. Killed EX2 push and killed EX2 pop
    ---------------------------------------------------------------------------
    -- First push once so SP = FFE
    sp_en_s <= '1'; is_pop_s <= '0'; kill_ex2_s <= '0';
    tick;
    check_equal(sp_s, x"FFE", "SP = FFE");

    -- Killed EX2 push
    sp_en_s <= '1'; is_pop_s <= '0'; kill_ex2_s <= '1';
    wait for 1 ns;
    check_equal(stack_addr_s, x"FFE", "Killed EX2 push exposes current SP");
    tick;
    check_equal(sp_s, x"FFE", "Killed EX2 push does not update SP");

    -- Killed EX2 pop
    sp_en_s <= '1'; is_pop_s <= '1'; kill_ex2_s <= '1';
    wait for 1 ns;
    check_equal(stack_addr_s, x"FFE", "Killed EX2 pop exposes current SP (not SP+1)");
    tick;
    check_equal(sp_s, x"FFE", "Killed EX2 pop does not update SP");

    ---------------------------------------------------------------------------
    -- 8. Authorized FSM push priority checks:
    --    (a) FSM push with kill_ex2 = '1' still pushes!
    --    (b) FSM push + active EX2 pop -> FSM push wins (single decrement, old SP)
    --    (c) FSM push + active EX2 push -> single decrement (not -2!)
    ---------------------------------------------------------------------------
    -- (a) FSM push unaffected by kill_ex2
    sp_en_s <= '0'; is_pop_s <= '0'; kill_ex2_s <= '1'; fsm_push_s <= '1';
    wait for 1 ns;
    check_equal(stack_addr_s, x"FFE", "FSM push (kill_ex2=1) exposes old SP = FFE");
    tick;
    check_equal(sp_s, x"FFD", "FSM push (kill_ex2=1) decrements SP once to FFD");

    -- (b) FSM push beats simultaneous active EX2 pop
    sp_en_s <= '1'; is_pop_s <= '1'; kill_ex2_s <= '0'; fsm_push_s <= '1';
    wait for 1 ns;
    check_equal(stack_addr_s, x"FFD", "FSM push beats EX2 pop: exposes old SP = FFD");
    tick;
    check_equal(sp_s, x"FFC", "FSM push beats EX2 pop: decrements SP once to FFC");

    -- (c) FSM push + simultaneous active EX2 push -> single decrement
    sp_en_s <= '1'; is_pop_s <= '0'; kill_ex2_s <= '0'; fsm_push_s <= '1';
    wait for 1 ns;
    check_equal(stack_addr_s, x"FFC", "FSM push + EX2 push exposes old SP = FFC");
    tick;
    check_equal(sp_s, x"FFB", "FSM push + EX2 push decrements SP ONCE to FFB");

    ---------------------------------------------------------------------------
    -- 9. Seeded randomized control stress against independent priority model
    ---------------------------------------------------------------------------
    m_sp := 16#FFB#;
    for k in 1 to NUM_RAND loop
      rng    := next_rand(rng);
      -- Keep reset sparse (~1/32) so SP wanders widely across the address space
      if rng(4 downto 0) = "00000" then
        v_rst := '1';
      else
        v_rst := '0';
      end if;
      v_en   := std_logic(rng(5));
      v_pop  := std_logic(rng(6));
      v_fsm  := std_logic(rng(7));
      v_kill := std_logic(rng(8));

      rst_s      <= v_rst;
      sp_en_s    <= v_en;
      is_pop_s   <= v_pop;
      fsm_push_s <= v_fsm;
      kill_ex2_s <= v_kill;
      wait for 1 ns;

      -- Independent golden priority model: rst > fsm_push > (sp_en and not kill_ex2) > hold
      if v_rst = '1' then
        exp_addr := m_sp;
        next_sp  := 4095;
      elsif v_fsm = '1' then
        exp_addr := m_sp;
        next_sp  := (m_sp + 4095) mod 4096;
      elsif v_en = '1' and v_kill = '0' then
        if v_pop = '1' then
          exp_addr := (m_sp + 1) mod 4096;
          next_sp  := (m_sp + 1) mod 4096;
        else
          exp_addr := m_sp;
          next_sp  := (m_sp + 4095) mod 4096;
        end if;
      else
        exp_addr := m_sp;
        next_sp  := m_sp;
      end if;

      check_equal(sp_s, std_logic_vector(to_unsigned(m_sp, ADDR_WIDTH)),
                  "SP RAND#" & integer'image(k) & " (seed=2A325003) pre-edge sp");
      check_equal(stack_addr_s, std_logic_vector(to_unsigned(exp_addr, ADDR_WIDTH)),
                  "SP RAND#" & integer'image(k) & " (seed=2A325003) stack_addr");

      tick;
      m_sp := next_sp;
      check_equal(sp_s, std_logic_vector(to_unsigned(m_sp, ADDR_WIDTH)),
                  "SP RAND#" & integer'image(k) & " (seed=2A325003) post-edge sp");
    end loop;

    report "tb_dm_stack_pointer: verified reset, push/pop, wrap, kill_ex2, fsm_push priority, and " &
           integer'image(NUM_RAND) & " random ops (seed=0x2A325003)" severity note;
    tb_pass("tb_dm_stack_pointer");
    wait;
  end process main;
end architecture sim;
