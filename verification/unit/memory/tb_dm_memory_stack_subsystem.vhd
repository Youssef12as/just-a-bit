-------------------------------------------------------------------------------
-- tb_dm_memory_stack_subsystem (VHDL-2008, simulation only)
--
-- D3 combined bench: stack_pointer + effective_address + unified_ram with one
-- test-only EX2/MEM pipeline boundary register.
--
-- Verifies:
--   * Pushing distinct words onto the stack and popping in reverse LIFO order
--     with 1-cycle synchronous RAM read latency (q available in WB = T+1).
--   * Prints a compact trace of pre-edge SP, request address, write enable,
--     payload, and q across the push/pop sequence.
--   * A killed EX2 push (kill_ex2 = '1' with integrator write suppression)
--     changes NEITHER RAM contents NOR SP.
--   * An authorized FSM push (e.g. interrupt PC push) writes directly at live
--     pre-edge SP, decrements SP once, and pops back accurately.
--   * Effective address calculation driving RAM for STD/LDD round-trip.
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.cpu_types_pkg.all;
use work.tb_util_pkg.all;

entity tb_dm_memory_stack_subsystem is
end entity tb_dm_memory_stack_subsystem;

architecture sim of tb_dm_memory_stack_subsystem is
  constant CLK_PERIOD : time := 10 ns;

  signal clk_s : std_logic := '0';
  signal rst_s : std_logic := '0';

  -- EX2-stage test driver inputs
  signal ex2_sp_en_s    : std_logic := '0';
  signal ex2_is_pop_s   : std_logic := '0';
  signal ex2_mem_wr_s   : std_logic := '0';
  signal ex2_mem_rd_s   : std_logic := '0';
  signal ex2_use_ea_s   : std_logic := '0'; -- '1' for LDD/STD, '0' for stack ops
  signal ex2_kill_s     : std_logic := '0';
  signal ex2_wdata_s    : word_t    := (others => '0');
  signal ex2_base_s     : word_t    := (others => '0');
  signal ex2_offset12_s : addr_t    := (others => '0');

  -- FSM-stage test driver inputs (highest priority push into RAM & SP)
  signal fsm_push_s     : std_logic := '0';
  signal fsm_wdata_s    : word_t    := (others => '0');

  -- DUT outputs: stack_pointer & effective_address
  signal sp_s           : addr_t;
  signal stack_addr_s   : addr_t;
  signal ea_s           : addr_t;

  -- Test-only EX2/MEM boundary register (captures surviving EX2 request)
  signal mem_we_reg     : std_logic := '0';
  signal mem_rd_reg     : std_logic := '0';
  signal mem_addr_reg   : addr_t    := (others => '0');
  signal mem_wdata_reg  : word_t    := (others => '0');

  -- Unified RAM bus (FSM push overrides MEM; integrator suppresses writes on rst)
  signal ram_we_s       : std_logic;
  signal ram_addr_s     : addr_t;
  signal ram_wdata_s    : word_t;
  signal ram_q_s        : word_t;
begin
  u_sp : entity work.stack_pointer
    port map (
      clk        => clk_s,
      rst        => rst_s,
      sp_en      => ex2_sp_en_s,
      is_pop     => ex2_is_pop_s,
      fsm_push   => fsm_push_s,
      kill_ex2   => ex2_kill_s,
      sp         => sp_s,
      stack_addr => stack_addr_s
    );

  u_ea : entity work.effective_address
    port map (
      base     => ex2_base_s,
      offset12 => ex2_offset12_s,
      ea       => ea_s
    );

  -- Test-only EX2/MEM pipeline boundary register (suppresses killed/reset EX2 ops)
  ex2_mem_reg_proc : process (clk_s)
  begin
    if rising_edge(clk_s) then
      if rst_s = '1' or ex2_kill_s = '1' or fsm_push_s = '1' then
        mem_we_reg    <= '0';
        mem_rd_reg    <= '0';
        mem_addr_reg  <= (others => '0');
        mem_wdata_reg <= (others => '0');
      else
        mem_we_reg    <= ex2_mem_wr_s;
        mem_rd_reg    <= ex2_mem_rd_s;
        if ex2_use_ea_s = '1' then
          mem_addr_reg <= ea_s;
        else
          mem_addr_reg <= stack_addr_s;
        end if;
        mem_wdata_reg <= ex2_wdata_s;
      end if;
    end if;
  end process ex2_mem_reg_proc;

  -- Test-only RAM arbiter mux (FSM > MEM; writes suppressed on rst)
  ram_we_s    <= '0' when rst_s = '1' else
                 '1' when fsm_push_s = '1' else
                 mem_we_reg;
  ram_addr_s  <= stack_addr_s when fsm_push_s = '1' else
                 mem_addr_reg;
  ram_wdata_s <= fsm_wdata_s when fsm_push_s = '1' else
                 mem_wdata_reg;

  u_ram : entity work.unified_ram
    port map (
      clk   => clk_s,
      we    => ram_we_s,
      addr  => ram_addr_s,
      wdata => ram_wdata_s,
      q     => ram_q_s
    );

  main : process
    type word_list_t is array (0 to 2) of word_t;
    constant PUSH_WORDS : word_list_t := (
      0 => x"1111AAAA",
      1 => x"2222BBBB",
      2 => x"3333CCCC"
    );

    variable cyc : natural := 0;

    procedure step_cycle (tag : in string) is
    begin
      wait for 1 ns;
      report "CYC=" & integer'image(cyc) & " [" & tag & "] " &
             "preSP=0x" & to_hstring(sp_s) &
             " spAddr=0x" & to_hstring(stack_addr_s) &
             " ramAddr=0x" & to_hstring(ram_addr_s) &
             " ramWE=" & std_logic'image(ram_we_s) &
             " ramWD=0x" & to_hstring(ram_wdata_s) &
             " q=0x" & to_hstring(ram_q_s) severity note;
      wait for (CLK_PERIOD / 2) - 1 ns;
      clk_s <= '1';
      wait for CLK_PERIOD / 2;
      clk_s <= '0';
      cyc := cyc + 1;
    end procedure;

    procedure idle_inputs is
    begin
      rst_s <= '0'; ex2_sp_en_s <= '0'; ex2_is_pop_s <= '0';
      ex2_mem_wr_s <= '0'; ex2_mem_rd_s <= '0'; ex2_use_ea_s <= '0';
      ex2_kill_s <= '0'; ex2_wdata_s <= (others => '0');
      ex2_base_s <= (others => '0'); ex2_offset12_s <= (others => '0');
      fsm_push_s <= '0'; fsm_wdata_s <= (others => '0');
    end procedure;
  begin
    ---------------------------------------------------------------------------
    -- 1. Reset SP -> 0xFFF and clear EX2/MEM boundary
    ---------------------------------------------------------------------------
    idle_inputs;
    rst_s <= '1';
    step_cycle("RESET");
    rst_s <= '0';
    check_equal(sp_s, x"FFF", "SP reset to 0xFFF");

    ---------------------------------------------------------------------------
    -- 2. Push 3 distinct words through EX2 -> MEM (back-to-back pipelined!)
    --    Word 0 -> M[0xFFF], Word 1 -> M[0xFFE], Word 2 -> M[0xFFD]
    ---------------------------------------------------------------------------
    for i in 0 to 2 loop
      idle_inputs;
      ex2_sp_en_s  <= '1';
      ex2_is_pop_s <= '0';
      ex2_mem_wr_s <= '1';
      ex2_wdata_s  <= PUSH_WORDS(i);
      step_cycle("EX2_PUSH_" & integer'image(i));
    end loop;

    -- Bubble in EX2 while Word 2 finishes its MEM write at 0xFFD
    idle_inputs;
    step_cycle("MEM_PUSH_2_DRAIN");
    check_equal(sp_s, x"FFC", "SP after 3 pushes = 0xFFC");

    ---------------------------------------------------------------------------
    -- 3. Preload sentinel at 0xFFC via STD (EA) so we can prove a killed EX2
    --    push at 0xFFC overwrites NEITHER M[0xFFC] NOR SP!
    ---------------------------------------------------------------------------
    idle_inputs;
    ex2_use_ea_s   <= '1';
    ex2_mem_wr_s   <= '1';
    ex2_base_s     <= x"CAFE0FF0"; -- low 12 bits = 0xFF0
    ex2_offset12_s <= x"00C";      -- EA = 0xFFC
    ex2_wdata_s    <= x"5E4714E1"; -- sentinel at M[0xFFC]
    step_cycle("EX2_STD_SENTINEL");

    idle_inputs;
    step_cycle("MEM_STD_SENTINEL");
    check_equal(sp_s, x"FFC", "STD did not touch SP");

    ---------------------------------------------------------------------------
    -- 4. Attempt a KILLED EX2 push (kill_ex2 = '1') with poison payload:
    --    must change NEITHER SP (stays 0xFFC) NOR M[0xFFC] (stays 0x5E4714E1)
    ---------------------------------------------------------------------------
    idle_inputs;
    ex2_sp_en_s  <= '1';
    ex2_is_pop_s <= '0';
    ex2_mem_wr_s <= '1';
    ex2_kill_s   <= '1';
    ex2_wdata_s  <= x"BAD0BAD0";
    step_cycle("EX2_KILLED_PUSH");
    check_equal(sp_s, x"FFC", "Killed EX2 push must leave SP = 0xFFC");

    -- Issue LDD from 0xFFC while killed push's bubble is in MEM (ramWE must be 0!)
    idle_inputs;
    ex2_use_ea_s   <= '1';
    ex2_mem_rd_s   <= '1';
    ex2_base_s     <= x"00001000"; -- low 12 bits = 0x000
    ex2_offset12_s <= x"FFC";      -- EA = 0xFFC
    wait for 1 ns;
    check(ram_we_s = '0', "Killed EX2 push must suppress RAM write enable in MEM");
    step_cycle("EX2_LDD_SENTINEL");

    idle_inputs;
    step_cycle("MEM_LDD_SENTINEL");
    wait for 1 ns;
    check_equal(ram_q_s, x"5E4714E1", "M[0xFFC] untouched by killed EX2 push");
    check_equal(sp_s, x"FFC", "SP still 0xFFC after killed push check");

    ---------------------------------------------------------------------------
    -- 5. Pop all 3 words in reverse LIFO order (0xFFD -> 0xFFE -> 0xFFF)
    --    Pop i is in EX2 at T, in MEM at T+1, and q returns in WB at T+2.
    ---------------------------------------------------------------------------
    -- Cycle A: Pop 2 (0xFFD) in EX2
    idle_inputs;
    ex2_sp_en_s <= '1'; ex2_is_pop_s <= '1'; ex2_mem_rd_s <= '1';
    step_cycle("EX2_POP_2");
    check_equal(sp_s, x"FFD", "SP incremented to 0xFFD");

    -- Cycle B: Pop 2 in MEM (reads 0xFFD); Pop 1 (0xFFE) in EX2
    idle_inputs;
    ex2_sp_en_s <= '1'; ex2_is_pop_s <= '1'; ex2_mem_rd_s <= '1';
    step_cycle("MEM_POP_2_EX2_POP_1");
    wait for 1 ns;
    check_equal(ram_q_s, PUSH_WORDS(2), "LIFO pop #1 returns Word 2 (0x3333CCCC)");
    check_equal(sp_s, x"FFE", "SP incremented to 0xFFE");

    -- Cycle C: Pop 1 in MEM (reads 0xFFE); Pop 0 (0xFFF) in EX2
    idle_inputs;
    ex2_sp_en_s <= '1'; ex2_is_pop_s <= '1'; ex2_mem_rd_s <= '1';
    step_cycle("MEM_POP_1_EX2_POP_0");
    wait for 1 ns;
    check_equal(ram_q_s, PUSH_WORDS(1), "LIFO pop #2 returns Word 1 (0x2222BBBB)");
    check_equal(sp_s, x"FFF", "SP incremented to 0xFFF");

    -- Cycle D: Pop 0 in MEM (reads 0xFFF); EX2 idle
    idle_inputs;
    step_cycle("MEM_POP_0_DRAIN");
    wait for 1 ns;
    check_equal(ram_q_s, PUSH_WORDS(0), "LIFO pop #3 returns Word 0 (0x1111AAAA)");
    check_equal(sp_s, x"FFF", "SP back at 0xFFF after all pops");

    ---------------------------------------------------------------------------
    -- 6. Authorized FSM push (e.g. HWINT saving PC=0x00000456 at live SP=0xFFF)
    --    simultaneous with a killed EX2 pop -> FSM push writes M[0xFFF] and
    --    decrements SP once to 0xFFE; subsequent pop reads back 0x00000456.
    ---------------------------------------------------------------------------
    idle_inputs;
    fsm_push_s   <= '1';
    fsm_wdata_s  <= x"00000456";
    ex2_sp_en_s  <= '1';
    ex2_is_pop_s <= '1';
    ex2_kill_s   <= '1';
    step_cycle("FSM_PUSH_PC");
    check_equal(sp_s, x"FFE", "FSM push decremented SP once to 0xFFE");

    -- Pop back the FSM-pushed PC
    idle_inputs;
    ex2_sp_en_s <= '1'; ex2_is_pop_s <= '1'; ex2_mem_rd_s <= '1';
    step_cycle("EX2_POP_FSM_PC");
    check_equal(sp_s, x"FFF", "SP returned to 0xFFF");

    idle_inputs;
    step_cycle("MEM_POP_FSM_PC");
    wait for 1 ns;
    check_equal(ram_q_s, x"00000456", "Popped FSM-pushed PC accurately");

    tb_pass("tb_dm_memory_stack_subsystem");
    wait;
  end process main;
end architecture sim;
