-------------------------------------------------------------------------------
-- tb_fe_branch_predictor (VHDL-2008, simulation only): D01, the table alone
--
-- A reference model of the eight 2-bit counters runs next to the table. Before
-- every edge the bench reads all eight entries through rd_idx and compares
-- the prediction with the model, and compares the full 2-bit state of every
-- entry (dut.table), so an update that touches the wrong entry or leaves the
-- right one alone fails at once. Directed parts:
--   * reset value 01 everywhere: no entry predicts taken;
--   * every entry walked up to 11 and down to 00, with saturation at both ends;
--   * a read of the entry being updated in the same cycle returns the old
--     state, the next cycle the new one;
--   * upd_en = '0' (a killed or absent branch) changes nothing, whatever
--     upd_idx and upd_taken say;
--   * updates in consecutive cycles to different entries;
--   * reset in the same cycle as an update wins.
-- Then random updates, seeded. Every (entry, state, direction) pair must be
-- seen: 8 x 4 x 2 = 64 transitions.
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.cpu_types_pkg.all;
use work.tb_util_pkg.all;
use work.ex_ref_pkg.all;

entity tb_fe_branch_predictor is
end entity tb_fe_branch_predictor;

architecture sim of tb_fe_branch_predictor is
  signal clk       : std_logic := '0';
  signal rst       : std_logic := '1';
  signal rd_idx    : std_logic_vector(2 downto 0) := "000";
  signal rd_taken  : std_logic;
  signal upd_en    : std_logic := '0';
  signal upd_idx   : std_logic_vector(2 downto 0) := "000";
  signal upd_taken : std_logic := '0';
  shared variable rnd : random_t;
begin
  dut : entity work.branch_predictor
    port map (clk => clk, rst => rst, rd_idx => rd_idx, rd_taken => rd_taken,
              upd_en => upd_en, upd_idx => upd_idx, upd_taken => upd_taken);

  main : process
    -- Declared here, after dut, so the name binds to the elaborated table.
    alias dut_table is << signal .tb_fe_branch_predictor.dut.table : bp_table_t >>;
    type model_t is array (0 to 7) of natural range 0 to 3;
    type seen_t is array (0 to 7, 0 to 3, 0 to 1) of boolean;
    variable model    : model_t := (others => 1);
    variable seen     : seen_t := (others => (others => (others => false)));
    variable covered  : natural;
    variable checks   : natural := 0;
    variable i        : natural;

    function idx(n : natural) return std_logic_vector is
    begin
      return std_logic_vector(to_unsigned(n, 3));
    end function;

    -- Compare all eight predictions with the model (combinational read).
    procedure compare_all(what : string) is
      variable want : std_logic;
    begin
      for e in 0 to 7 loop
        rd_idx <= idx(e);
        wait for 100 ps;
        want := '1' when model(e) >= 2 else '0';
        check(rd_taken = want, what & ": entry " & integer'image(e) & " state " &
              integer'image(model(e)) & " predicts " & to_string(rd_taken));
        check(to_integer(unsigned(dut_table(e))) = model(e),
              what & ": entry " & integer'image(e) & " holds " & to_string(dut_table(e)) &
              ", model " & integer'image(model(e)));
        checks := checks + 1;
      end loop;
    end procedure;

    -- One clock edge with the given update. reset_too also raises rst.
    procedure cycle(en : std_logic; e : natural; taken : std_logic; reset_too : boolean := false) is
    begin
      upd_en <= en;  upd_idx <= idx(e);  upd_taken <= taken;
      rst <= '1' when reset_too else '0';
      wait for 1 ns;
      clk <= '1';
      wait for 1 ns;
      clk <= '0';
      upd_en <= '0';  rst <= '0';
      if reset_too then
        model := (others => 1);
      elsif en = '1' then
        if taken = '1' then seen(e, model(e), 1) := true; else seen(e, model(e), 0) := true; end if;
        if taken = '1' and model(e) < 3 then
          model(e) := model(e) + 1;
        elsif taken = '0' and model(e) > 0 then
          model(e) := model(e) - 1;
        end if;
      end if;
    end procedure;
  begin
    rnd.seed(20263);
    -- Reset value.
    cycle('0', 0, '0', reset_too => true);
    compare_all("after reset");

    -- Walk every entry up to saturation and back down past 00.
    for e in 0 to 7 loop
      for k in 1 to 3 loop cycle('1', e, '1'); compare_all("up step " & integer'image(k)); end loop;
      check(model(e) = 3, "walk up did not reach 11");
      for k in 1 to 4 loop cycle('1', e, '0'); compare_all("down step " & integer'image(k)); end loop;
      check(model(e) = 0, "walk down did not reach 00");
      cycle('1', e, '1');  compare_all("leave 00");   -- 00 -> 01
    end loop;

    -- Read the entry that is being updated in the same cycle. 01 -> 10: the
    -- read before the edge must say not taken, after it taken.
    cycle('0', 0, '0', reset_too => true);
    rd_idx <= idx(5);  upd_en <= '1';  upd_idx <= idx(5);  upd_taken <= '1';
    wait for 100 ps;
    check(rd_taken = '0', "same-cycle read saw the update before the edge");
    wait for 900 ps;  clk <= '1';  wait for 100 ps;
    check(rd_taken = '1', "update not visible after the edge");
    wait for 900 ps;  clk <= '0';  upd_en <= '0';
    seen(5, 1, 1) := true;  model(5) := 2;
    compare_all("after same-cycle read");

    -- Disabled update: nothing may change, for any index and direction.
    for e in 0 to 7 loop
      cycle('0', e, '1');  cycle('0', e, '0');
    end loop;
    compare_all("after disabled updates");

    -- Back-to-back updates to different entries (a branch right behind a branch).
    for e in 0 to 6 loop
      cycle('1', e, '1');  cycle('1', e + 1, '1');
    end loop;
    compare_all("after back-to-back updates");

    -- Reset wins over an update in the same cycle.
    cycle('1', 0, '1');  cycle('1', 0, '1');
    cycle('1', 0, '1', reset_too => true);
    compare_all("reset with update");

    -- Random updates. upd_en low a quarter of the time.
    for k in 1 to 4000 loop
      i := rnd.int(8);
      if rnd.int(4) = 0 then cycle('0', i, rnd.bit1); else cycle('1', i, rnd.bit1); end if;
      compare_all("random update " & integer'image(k));
    end loop;

    covered := 0;
    for e in 0 to 7 loop
      for s in 0 to 3 loop
        for d in 0 to 1 loop
          if seen(e, s, d) then covered := covered + 1; end if;
        end loop;
      end loop;
    end loop;
    check(covered = 64, "transitions covered: got " & integer'image(covered) & ", expected 64");
    report "COVERAGE: branch_predictor transitions=" & integer'image(covered) & "/64 reads checked=" &
           integer'image(checks);
    tb_pass("tb_fe_branch_predictor");
    wait;
  end process main;
end architecture sim;
