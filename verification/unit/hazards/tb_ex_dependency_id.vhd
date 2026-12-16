-------------------------------------------------------------------------------
-- tb_ex_dependency_id: stall and select decisions (docs/phases/02A/claude.md C1)
--
-- Default run: every value of the inputs that can affect source A (2**20
-- vectors) with the source B index random, then the same for source B.
-- FULL => true (vsim -gFULL=true) covers all 2**23 input values instead.
--
-- The reference works on integers. It walks the older stages from youngest to
-- oldest, keeps the first live match and derives the select from its stage.
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.cpu_types_pkg.all;
use work.tb_util_pkg.all;
use work.ex_ref_pkg.all;

entity tb_ex_dependency_id is
  generic (FULL : boolean := false);
end entity tb_ex_dependency_id;

architecture sim of tb_ex_dependency_id is

  constant SEED : positive := 20264;

  -- Input vector layout, high to low:
  --   22..20 ra      19..17 rb      16 uses_ra   15 uses_rb   14 swap_step
  --   13..11 ex1_rd  10..8 ex2_rd   7..5 mem_rd
  --   4 ex1_we       3 ex2_we       2 mem_we     1 ex1_load   0 ex2_load
  signal v      : std_logic_vector(22 downto 0) := (others => '0');
  signal stall  : std_logic;
  signal fa, fb : std_logic_vector(1 downto 0);

  shared variable rnd : random_t;

begin

  dut : entity work.dependency_id
    port map (ra => v(22 downto 20), rb => v(19 downto 17), uses_ra => v(16), uses_rb => v(15),
              swap_step => v(14), ex1_rd => v(13 downto 11), ex2_rd => v(10 downto 8),
              mem_rd => v(7 downto 5), ex1_we => v(4), ex2_we => v(3), mem_we => v(2),
              ex1_load => v(1), ex2_load => v(0), stall => stall, fa_next => fa, fb_next => fb);

  main : process
    type bins_t is array (0 to 3) of natural;
    type pair_t is array (0 to 1) of natural;
    type tags_t is array (1 to 3) of natural;
    variable fa_bins, fb_bins        : bins_t := (others => 0);
    variable vectors, stalls, masked : natural := 0;

    procedure apply(value : std_logic_vector(22 downto 0); what : string) is
      variable tag      : tags_t;
      variable we, load : std_logic_vector(1 to 3);
      variable want     : pair_t := (others => 0);   -- producing stage for A, B
      variable src      : pair_t;
      variable used     : std_logic_vector(0 to 1);
      variable hold     : boolean := false;
    begin
      v <= value;
      wait for 10 ps;
      tag  := (to_integer(unsigned(value(13 downto 11))), to_integer(unsigned(value(10 downto 8))),
               to_integer(unsigned(value(7 downto 5))));
      we   := value(4 downto 2);
      load := value(1 downto 0) & '0';
      src  := (to_integer(unsigned(value(22 downto 20))), to_integer(unsigned(value(19 downto 17))));
      used := value(16 downto 15);
      for s in 0 to 1 loop
        for stage in 1 to 3 loop
          if used(s) = '1' and we(stage) = '1' and tag(stage) = src(s) then
            hold := hold or load(stage) = '1';
            if s = 0 and stage = 1 and value(14) = '1' then
              masked := masked + 1;
            elsif want(s) = 0 then
              want(s) := stage;
            end if;
          end if;
        end loop;
      end loop;
      if hold then
        want := (others => 0);
        stalls := stalls + 1;
      end if;

      if is_x(stall & fa & fb) or (stall = '1') /= hold or to_integer(unsigned(fa)) /= want(0)
         or to_integer(unsigned(fb)) /= want(1) then
        check(false, what & " vector " & to_string(value) & " expected stall=" & boolean'image(hold) &
              " fa=" & integer'image(want(0)) & " fb=" & integer'image(want(1)) & " | got stall=" &
              to_string(stall) & " fa=" & to_string(fa) & " fb=" & to_string(fb));
      end if;
      fa_bins(want(0)) := fa_bins(want(0)) + 1;
      fb_bins(want(1)) := fb_bins(want(1)) + 1;
      vectors := vectors + 1;
    end procedure;

    variable k    : std_logic_vector(19 downto 0);
    variable junk : std_logic_vector(2 downto 0);
  begin
    rnd.seed(SEED);
    if FULL then
      for i in 0 to 2**23 - 1 loop
        apply(std_logic_vector(to_unsigned(i, 23)), "full");
      end loop;
    else
      -- k: index, own use bit, other use bit, swap_step, 14 producer bits.
      for i in 0 to 2**20 - 1 loop
        k    := std_logic_vector(to_unsigned(i, 20));
        junk := std_logic_vector(to_unsigned(rnd.int(8), 3));
        apply(k(19 downto 17) & junk & k(16 downto 0), "source A sweep");
        apply(junk & k(19 downto 17) & k(15) & k(16) & k(14 downto 0), "source B sweep");
      end loop;
    end if;
    for s in 0 to 3 loop
      check(fa_bins(s) > 0 and fb_bins(s) > 0, "select code never produced: " & integer'image(s));
    end loop;
    check(masked > 0, "SWAP mask never exercised");
    report "COVERAGE: dependency_id full=" & boolean'image(FULL) & " vectors=" & integer'image(vectors) &
           " stalls=" & integer'image(stalls) & " swap_masked=" & integer'image(masked) &
           " seed=" & integer'image(SEED);
    tb_pass("tb_ex_dependency_id");
    wait;
  end process main;

end architecture sim;
