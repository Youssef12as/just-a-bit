-------------------------------------------------------------------------------
-- tb_fe_branch_predictor (VHDL-2008, simulation only): D01, the predictor alone
--
-- The global 2-bit predictor against the FSM of the course slide, written
-- here as a table (NEXT_OF) independent of the RTL:
--
--     state   taken   not taken
--      11      11        10
--      10      11        00
--      01      11        00
--      00      01        00
--
-- Before every edge, also while an update is applied, the bench compares
-- rd_taken with bit 1 of the model state (the read returns the state before
-- the edge). After every edge it compares the full state (dut.state).
-- Directed parts:
--   * reset value 01: predicts not taken;
--   * the slide's exact paths, e.g. 01 -T-> 11 -N-> 10 -N-> 00 -T-> 01;
--   * every (state, direction) pair, with the same-cycle read of each;
--   * the read follows the update one edge later (01 -T-> 11: not taken
--     before the edge, taken after);
--   * upd_en = '0' (a killed or absent branch) changes nothing;
--   * reset in the same cycle as an update wins.
-- Then random updates, seeded. All 8 transitions must be seen.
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
  signal rd_taken  : std_logic;
  signal upd_en    : std_logic := '0';
  signal upd_taken : std_logic := '0';
  shared variable rnd : random_t;
begin
  dut : entity work.branch_predictor
    port map (clk => clk, rst => rst, rd_taken => rd_taken,
              upd_en => upd_en, upd_taken => upd_taken);

  main : process
    -- Declared here, after dut, so the name binds to the elaborated state.
    alias dut_state is << signal .tb_fe_branch_predictor.dut.state : bp_counter_t >>;
    -- NEXT_OF(state, direction): direction 1 = taken, 0 = not taken.
    type next_t is array (0 to 3, 0 to 1) of natural range 0 to 3;
    constant NEXT_OF : next_t := (
      0 => (0 => 0, 1 => 1),     -- 00: N -> 00, T -> 01
      1 => (0 => 0, 1 => 3),     -- 01: N -> 00, T -> 11
      2 => (0 => 0, 1 => 3),     -- 10: N -> 00, T -> 11
      3 => (0 => 2, 1 => 3));    -- 11: N -> 10, T -> 11
    type seen_t is array (0 to 3, 0 to 1) of boolean;
    variable model   : natural range 0 to 3 := 1;
    variable seen    : seen_t := (others => (others => false));
    variable covered : natural;
    variable checks  : natural := 0;

    function dir(taken : std_logic) return natural is
    begin
      if taken = '1' then return 1; end if;
      return 0;
    end function;

    function taken_of(s : natural) return std_logic is
    begin
      if s >= 2 then return '1'; end if;
      return '0';
    end function;

    procedure check_state(what : string) is
    begin
      check(to_integer(unsigned(dut_state)) = model,
            what & ": state " & to_string(dut_state) & ", model " & integer'image(model));
      check(rd_taken = taken_of(model),
            what & ": idle read predicts " & to_string(rd_taken) & " in state " & integer'image(model));
      checks := checks + 1;
    end procedure;

    -- One clock edge with the given update. Checks the same-cycle read first.
    procedure cycle(en : std_logic; taken : std_logic; what : string; reset_too : boolean := false) is
      variable want : std_logic;
    begin
      upd_en <= en;  upd_taken <= taken;
      rst <= '1' when reset_too else '0';
      wait for 500 ps;
      want := taken_of(model);
      check(rd_taken = want, what & ": same-cycle read predicts " & to_string(rd_taken) &
            ", model " & to_string(want) & " (state " & integer'image(model) & ", upd_en " &
            to_string(en) & ", taken " & to_string(taken) & ")");
      wait for 500 ps;
      clk <= '1';
      wait for 1 ns;
      clk <= '0';
      upd_en <= '0';  rst <= '0';
      if reset_too then
        model := 1;
      elsif en = '1' then
        seen(model, dir(taken)) := true;
        model := NEXT_OF(model, dir(taken));
      end if;
      wait for 100 ps;
      check_state(what);
    end procedure;

    -- Apply a string of T/N outcomes and expect the given states after each.
    procedure path(outcomes : string; states : string; what : string) is
      variable k : natural;
    begin
      for p in outcomes'range loop
        if outcomes(p) = 'T' then cycle('1', '1', what); else cycle('1', '0', what); end if;
        k := states'low + 2 * (p - outcomes'low);
        check(to_string(dut_state) = states(k to k + 1),
              what & " step " & integer'image(p - outcomes'low + 1) & ": state " &
              to_string(dut_state) & ", slide " & states(k to k + 1));
      end loop;
    end procedure;
  begin
    rnd.seed(20263);
    -- Reset value.
    cycle('0', '0', "reset", reset_too => true);
    check(dut_state = "01" and rd_taken = '0', "reset state is not 01 / not taken");

    -- The slide's paths from 01.
    path("TNNT", "11100001", "01 T 11 N 10 N 00 T 01");
    path("TT",   "1111",     "01 T 11 T 11");
    path("NTN",  "101110",   "11 N 10 T 11 N 10");
    path("NN",   "0000",     "10 N 00 N 00");
    path("TN",   "0100",     "00 T 01 N 00");
    path("TTN",  "011110",   "00 T 01 T 11 N 10");

    -- Every (state, direction) from reset, with its same-cycle read.
    for s in 0 to 3 loop
      for d in 0 to 1 loop
        cycle('0', '0', "to 01", reset_too => true);
        case s is                                  -- reach state s from 01
          when 0 => cycle('1', '0', "to 00");
          when 1 => null;
          when 2 => cycle('1', '1', "to 11");  cycle('1', '0', "to 10");
          when others => cycle('1', '1', "to 11");
        end case;
        check(model = s, "could not reach state " & integer'image(s));
        if d = 1 then cycle('1', '1', "pair taken"); else cycle('1', '0', "pair not taken"); end if;
      end loop;
    end loop;

    -- Disabled update: nothing may change, from every state.
    for s in 0 to 3 loop
      cycle('0', '0', "to 01", reset_too => true);
      case s is
        when 0 => cycle('1', '0', "to 00");
        when 1 => null;
        when 2 => cycle('1', '1', "to 11");  cycle('1', '0', "to 10");
        when others => cycle('1', '1', "to 11");
      end case;
      cycle('0', '1', "disabled taken");  cycle('0', '0', "disabled not taken");
    end loop;

    -- Reset wins over an update in the same cycle.
    cycle('1', '1', "to 11");
    cycle('1', '1', "reset with update", reset_too => true);
    check(dut_state = "01", "reset did not win over an update");

    -- Random updates. upd_en low a quarter of the time.
    for k in 1 to 4000 loop
      if rnd.int(4) = 0 then
        cycle('0', rnd.bit1, "random " & integer'image(k));
      else
        cycle('1', rnd.bit1, "random " & integer'image(k));
      end if;
    end loop;

    covered := 0;
    for s in 0 to 3 loop
      for d in 0 to 1 loop
        if seen(s, d) then covered := covered + 1; end if;
      end loop;
    end loop;
    check(covered = 8, "transitions covered: got " & integer'image(covered) & ", expected 8");
    report "COVERAGE: branch_predictor transitions=" & integer'image(covered) & "/8 reads checked=" &
           integer'image(checks);
    tb_pass("tb_fe_branch_predictor");
    wait;
  end process main;
end architecture sim;
