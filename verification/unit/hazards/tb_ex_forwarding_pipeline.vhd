-------------------------------------------------------------------------------
-- tb_ex_forwarding_pipeline: hazards and forwarding on real values (C1a-C1g)
--
-- dependency_id, operand_select and execute_alu run inside a test-only model
-- of ID, EX1, EX2, MEM and WB. The model supplies what Phase 2A does not own:
-- decode controls, register file with WB-to-ID bypass, SWAP sequencing,
-- memory, stack pointer, redirects and squashing.
--
-- Independent checks:
--   * Scoreboard. When an instruction retires, a sequential model executes one
--     instruction. Retired order, operands, ALU result, flags, store address,
--     store data and write-back value must match.
--   * Conventional rule. In EX1, operands are selected a second time by the
--     tag comparison of docs/architecture/03 section 1.2 at that moment. Used
--     sources must give the same value. The stall is checked against 2.1.
--   * Directed programs state the expected selects and stall count in place.
--
-- A killed or bubble slot keeps its tags and data with the controls cleared,
-- so a match on a dead producer would be visible. Every ID cycle is counted as
-- one of issue, hazard stall, fetch gap, squash or halted.
--
-- To add a directed case, add one run(...) call under "Directed programs".
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.cpu_types_pkg.all;
use work.isa_pkg.all;
use work.tb_util_pkg.all;
use work.ex_ref_pkg.all;

entity tb_ex_forwarding_pipeline is
end entity tb_ex_forwarding_pipeline;

architecture sim of tb_ex_forwarding_pipeline is

  constant SEED            : positive := 20265;
  constant RANDOM_PROGRAMS : positive := 2500;
  constant PROGRAM_LENGTH  : positive := 48;
  constant MAX_CYCLES      : positive := 2000;

  subtype sel_t is std_logic_vector(1 downto 0);

  -----------------------------------------------------------------------------
  -- Programs
  -----------------------------------------------------------------------------
  type instr_t is record
    op         : opcode_t;
    rd, ra, rb : reg_idx_t;
    imm        : imm_t;
    inv        : word_t;       -- in_port while this instruction is in EX1
    target     : natural;      -- next program index after JMP, CALL, RET, RTI
    gap        : natural;      -- empty ID cycles before it (fetch or RAM)
    fa, fb     : sel_t;        -- expected selects, "--" = not stated
    fa1, fb1   : sel_t;        -- the same for SWAP step 1
    stalls     : integer;      -- expected hazard stalls, -1 = not stated
  end record;
  type program_t is array (natural range <>) of instr_t;

  function r(i : natural) return reg_idx_t is
  begin
    return std_logic_vector(to_unsigned(i, 3));
  end function;

  -- rd, ra, rb are the encoded fields, not the assembly order.
  function ins(op : opcode_t; rd, ra, rb : natural := 0; imm : imm_t := x"0000";
               target, gap : natural := 0; fa, fb, fa1, fb1 : sel_t := "--";
               stalls : integer := -1; inv : word_t := x"13579BDF") return instr_t is
    variable i : instr_t;
  begin
    i.op := op;          i.rd := r(rd);    i.ra := r(ra);  i.rb := r(rb);
    i.imm := imm;        i.inv := inv;     i.target := target;  i.gap := gap;
    i.fa := fa;          i.fb := fb;       i.fa1 := fa1;   i.fb1 := fb1;
    i.stalls := stalls;
    return i;
  end function;

  -----------------------------------------------------------------------------
  -- Decode stand-in, from the table in docs/architecture/01 section 3
  -----------------------------------------------------------------------------
  type control_t is record
    uses_ra, uses_rb           : std_logic;
    alu_op                     : alu_op_t;
    is_inc, is_input           : std_logic;
    we, load, store, push, pop : std_logic;
    jump_ex2, jump_mem         : std_logic;
    b_is_fixed                 : boolean;      -- immediate or return PC
    y_defined                  : boolean;
  end record;

  constant NO_CONTROL : control_t :=
    (uses_ra => '0', uses_rb => '0', alu_op => ALU_ADD, is_inc => '0', is_input => '0',
     we => '0', load => '0', store => '0', push => '0', pop => '0', jump_ex2 => '0',
     jump_mem => '0', b_is_fixed => false, y_defined => false);

  function decode(op : opcode_t; step : std_logic) return control_t is
    variable c : control_t := NO_CONTROL;
  begin
    c.y_defined := true;
    case op is
      when OPC_NOT  => c.uses_ra := '1'; c.alu_op := ALU_NOT; c.we := '1';
      when OPC_INC  => c.uses_ra := '1'; c.is_inc := '1'; c.we := '1';
      when OPC_IN   => c.alu_op := ALU_PASS_B; c.is_input := '1'; c.we := '1';
      when OPC_OUT  => c.uses_ra := '1'; c.alu_op := ALU_PASS_A;
      when OPC_MOV  => c.uses_ra := '1'; c.alu_op := ALU_PASS_A; c.we := '1';
      when OPC_ADD  => c.uses_ra := '1'; c.uses_rb := '1'; c.we := '1';
      when OPC_SUB  => c.uses_ra := '1'; c.uses_rb := '1'; c.we := '1'; c.alu_op := ALU_SUB;
      when OPC_AND  => c.uses_ra := '1'; c.uses_rb := '1'; c.we := '1'; c.alu_op := ALU_AND;
      when OPC_CMP  => c.uses_ra := '1'; c.uses_rb := '1'; c.alu_op := ALU_SUB;
      when OPC_SWAP =>
        c.uses_ra := '1'; c.uses_rb := '1'; c.we := '1';
        if step = '1' then c.alu_op := ALU_PASS_A; else c.alu_op := ALU_PASS_B; end if;
      when OPC_PUSH => c.uses_rb := '1'; c.store := '1'; c.push := '1'; c.y_defined := false;
      when OPC_POP  => c.we := '1'; c.load := '1'; c.pop := '1'; c.y_defined := false;
      when OPC_RET | OPC_RTI =>
        c.load := '1'; c.pop := '1'; c.jump_mem := '1'; c.y_defined := false;
      when OPC_IADD => c.uses_ra := '1'; c.we := '1'; c.b_is_fixed := true;
      when OPC_LDM  => c.alu_op := ALU_PASS_B; c.we := '1'; c.b_is_fixed := true;
      when OPC_SHR  => c.uses_ra := '1'; c.we := '1'; c.alu_op := ALU_SHR; c.b_is_fixed := true;
      when OPC_SHL  => c.uses_ra := '1'; c.we := '1'; c.alu_op := ALU_SHL; c.b_is_fixed := true;
      when OPC_LDD  => c.uses_ra := '1'; c.we := '1'; c.load := '1'; c.alu_op := ALU_PASS_A;
      when OPC_STD  => c.uses_ra := '1'; c.uses_rb := '1'; c.store := '1'; c.alu_op := ALU_PASS_A;
      when OPC_JMP  => c.jump_ex2 := '1'; c.y_defined := false;
      when OPC_CALL =>
        c.jump_ex2 := '1'; c.store := '1'; c.push := '1'; c.b_is_fixed := true; c.y_defined := false;
      when others   => c.y_defined := false;
    end case;
    return c;
  end function;

  -- Immediate or return address that decode places in b_seed.
  function fixed_b(i : instr_t; pc : natural) return word_t is
  begin
    if i.op = OPC_CALL then
      return std_logic_vector(to_unsigned(16#800# + 2*pc + 2, 32));
    end if;
    return std_logic_vector(resize(signed(i.imm), 32));
  end function;

  -----------------------------------------------------------------------------
  -- Pipeline slot. One record type serves all four registers.
  -----------------------------------------------------------------------------
  type slot_t is record
    valid          : boolean;
    pc             : natural;
    i              : instr_t;
    k              : control_t;
    step           : std_logic;
    rd             : reg_idx_t;                      -- rb on SWAP step 1
    a_seed, b_seed : word_t;
    fa, fb         : sel_t;
    a, b, y        : word_t;                         -- operands and ALU result
    flags          : std_logic_vector(3 downto 0);   -- z n c hold
    addr           : natural;
    rdata          : word_t;
  end record;

  constant ZERO  : word_t := (others => '0');
  constant EMPTY : slot_t :=
    (valid => false, pc => 0, i => ins(OPC_NOP), k => NO_CONTROL, step => '0', rd => "000",
     a_seed => ZERO, b_seed => ZERO, fa => "00", fb => "00", a => ZERO, b => ZERO, y => ZERO,
     flags => "0000", addr => 0, rdata => ZERO);

  -- Controls cleared, tags and data kept.
  function killed(s : slot_t) return slot_t is
    variable q : slot_t := s;
  begin
    q.valid := false;
    q.k     := NO_CONTROL;
    return q;
  end function;

  type ram_t is array (0 to 4095) of word_t;
  type rf_t  is array (0 to 7) of word_t;

  function initial_ram return ram_t is
    variable m : ram_t;
    variable a : std_logic_vector(11 downto 0);
  begin
    for k in ram_t'range loop
      a := std_logic_vector(to_unsigned(k, 12));
      m(k) := x"D" & a & x"5" & not a;
    end loop;
    return m;
  end function;

  -- Distinct start values: R3 = x"31313131".
  function initial_rf return rf_t is
    variable m : rf_t;
    variable v : std_logic_vector(7 downto 0);
  begin
    for k in rf_t'range loop
      v := std_logic_vector(to_unsigned(16*k + 1, 8));
      m(k) := v & v & v & v;
    end loop;
    return m;
  end function;

  function idx(v : std_logic_vector) return natural is
  begin
    return to_integer(unsigned(v));
  end function;

  function pick(cond : boolean; t, f : word_t) return word_t is
  begin
    if cond then return t; end if;
    return f;
  end function;

  -----------------------------------------------------------------------------
  -- DUT connections
  -----------------------------------------------------------------------------
  signal id_ra, id_rb              : reg_idx_t := "000";
  signal id_uses_ra, id_uses_rb    : std_logic := '0';
  signal id_swap_step              : std_logic := '0';
  signal ex1_rd, ex2_rd, mem_rd    : reg_idx_t := "000";
  signal ex1_we, ex2_we, mem_we    : std_logic := '0';
  signal ex1_load, ex2_load        : std_logic := '0';
  signal stall                     : std_logic;
  signal fa_next, fb_next          : sel_t;

  signal a_seed, b_seed            : word_t := ZERO;
  signal fa, fb                    : sel_t := "00";
  signal ex2_alu, mem_alu, wb_data : word_t := ZERO;
  signal a_fwd, b_fwd              : word_t;

  signal in_port                   : word_t := ZERO;
  signal alu_op                    : alu_op_t := ALU_ADD;
  signal is_inc, is_input          : std_logic := '0';
  signal y                         : word_t;
  signal z, n, c, carry_hold       : std_logic;

  shared variable rnd : random_t;

begin

  u_dependency : entity work.dependency_id
    port map (ra => id_ra, rb => id_rb, uses_ra => id_uses_ra, uses_rb => id_uses_rb,
              swap_step => id_swap_step, ex1_rd => ex1_rd, ex2_rd => ex2_rd, mem_rd => mem_rd,
              ex1_we => ex1_we, ex2_we => ex2_we, mem_we => mem_we, ex1_load => ex1_load,
              ex2_load => ex2_load, stall => stall, fa_next => fa_next, fb_next => fb_next);

  u_select : entity work.operand_select
    port map (a_seed => a_seed, b_seed => b_seed, fa => fa, fb => fb, ex2_alu => ex2_alu,
              mem_alu => mem_alu, wb_data => wb_data, a_fwd => a_fwd, b_fwd => b_fwd);

  u_alu : entity work.execute_alu
    port map (a_fwd => a_fwd, b_fwd => b_fwd, in_port => in_port, alu_op => alu_op,
              is_inc => is_inc, is_input => is_input, y => y, z => z, n => n, c => c,
              carry_hold => carry_hold);

  main : process
    constant NOP : instr_t := ins(OPC_NOP);
    constant HLT : instr_t := ins(OPC_HLT);

    type matrix_t is array (0 to 3, 0 to 3) of natural;
    type bins_t   is array (0 to 2) of natural;

    variable ram, g_ram                : ram_t := initial_ram;
    variable sp, g_sp                  : natural := 4095;
    variable issued_sel                : matrix_t := (others => (others => 0));
    variable stall_bins                : bins_t := (others => 0);
    variable programs, cycles, issues  : natural := 0;
    variable hazard_stalls, fetch_gaps : natural := 0;
    variable squashed, halted_cycles   : natural := 0;
    variable retired, swap_masks       : natural := 0;
    variable dead_matches              : natural := 0;

    procedure run(name : string; p : program_t; trace : boolean := false) is
      variable rf, g_rf                  : rf_t := initial_rf;
      variable ex1, ex2, mem, wb         : slot_t := EMPTY;
      variable n_ex1, n_ex2, n_mem, n_wb : slot_t;
      variable pc                        : natural := 0;
      variable step                      : std_logic := '0';
      variable gap_left                  : natural := p(0).gap;
      variable waited                    : natural := 0;  -- stalls of the ID instruction
      variable halted, flush, have       : boolean := false;
      variable cur                       : instr_t;
      variable k                         : control_t;
      variable wbv                       : word_t;
      variable target                    : natural := 0;
      variable g_pc                      : natural := 0;
      variable g_old                     : word_t := ZERO;

      impure function at(cycle : natural; s : slot_t) return string is
      begin
        return name & " cycle " & integer'image(cycle) & " instruction " & integer'image(s.pc) &
               " opcode " & to_string(s.i.op) & " step " & to_string(s.step) & ": ";
      end function;

      function shown(s : slot_t) return string is
      begin
        if s.valid then return integer'image(s.pc) & "." & to_string(s.step); end if;
        return "-";
      end function;

      -- docs/architecture/03 section 1.2, evaluated while the consumer is in EX1.
      impure function ex1_rule(src : reg_idx_t; blocked : std_logic; seed_value : word_t) return word_t is
      begin
        if ex2.k.we = '1' and ex2.rd = src and blocked = '0' then return ex2.y;
        elsif mem.k.we = '1' and mem.rd = src then                return mem.y;
        elsif wb.k.we = '1' and wb.rd = src then                  return wbv;
        else                                                      return seed_value;
        end if;
      end function;

      -- docs/architecture/03 section 2.1 for one source.
      impure function load_use(used : std_logic; src : reg_idx_t) return boolean is
      begin
        return used = '1' and ((ex1.k.load = '1' and ex1.k.we = '1' and ex1.rd = src) or
                               (ex2.k.load = '1' and ex2.k.we = '1' and ex2.rd = src));
      end function;

      -- Sequential model: one retired micro-operation.
      procedure retire(s : slot_t; value : word_t; cycle : natural) is
        variable g    : instr_t;
        variable gk   : control_t;
        variable a, b : word_t;
        variable e    : alu_ref_t;
        variable ea   : natural;
        variable res  : word_t;
      begin
        check(s.pc = g_pc, at(cycle, s) & "retired out of order, expected instruction " & integer'image(g_pc));
        g  := p(g_pc);
        gk := decode(g.op, s.step);
        a  := g_rf(idx(g.ra));
        if g.op = OPC_SWAP and s.step = '1' then a := g_old; end if;
        b  := pick(gk.b_is_fixed, fixed_b(g, g_pc), g_rf(idx(g.rb)));
        if gk.uses_ra = '1' then
          check_equal(s.a, a, at(cycle, s) & "operand A");
        end if;
        if gk.uses_rb = '1' or gk.b_is_fixed then
          check_equal(s.b, b, at(cycle, s) & "operand B");
        end if;

        e := ref_alu(a, b, g.inv, gk.alu_op, gk.is_inc, gk.is_input);
        if gk.y_defined then
          check_equal(s.y, e.y, at(cycle, s) & "ALU result");
          check_equal(s.flags, std_logic_vector'(e.z & e.n & e.c & e.hold), at(cycle, s) & "z n c hold");
        end if;

        if gk.push = '1' then
          ea := g_sp;
          g_sp := (g_sp + 4095) mod 4096;
        elsif gk.pop = '1' then
          g_sp := (g_sp + 1) mod 4096;
          ea := g_sp;
        else
          ea := (idx(a(11 downto 0)) + idx(g.imm(11 downto 0))) mod 4096;
        end if;
        if gk.load = '1' or gk.store = '1' then
          check_equal(s.addr, ea, at(cycle, s) & "memory address");
        end if;
        res := pick(gk.load = '1', g_ram(ea), e.y);
        if gk.store = '1' then
          g_ram(ea) := b;
        end if;

        if gk.we = '1' then
          check_equal(value, res, at(cycle, s) & "write-back value");
          if g.op = OPC_SWAP and s.step = '1' then
            g_rf(idx(g.rb)) := res;
          else
            g_old := g_rf(idx(g.ra));
            g_rf(idx(g.rd)) := res;
          end if;
        end if;

        if gk.jump_ex2 = '1' or gk.jump_mem = '1' then
          g_pc := g.target;
        elsif not (g.op = OPC_SWAP and s.step = '0') then
          g_pc := g_pc + 1;
        end if;
        retired := retired + 1;
      end procedure;
    begin
      programs := programs + 1;
      for cycle in 0 to MAX_CYCLES loop
        check(cycle < MAX_CYCLES, name & " did not halt");

        -- Present registered state to the DUTs -------------------------------
        wbv := pick(wb.k.load = '1', wb.rdata, wb.y);
        a_seed  <= ex1.a_seed;  b_seed  <= ex1.b_seed;  fa <= ex1.fa;  fb <= ex1.fb;
        ex2_alu <= ex2.y;       mem_alu <= mem.y;       wb_data <= wbv;
        alu_op  <= ex1.k.alu_op;  is_inc <= ex1.k.is_inc;  is_input <= ex1.k.is_input;
        in_port <= pick(ex1.k.is_input = '1', ex1.i.inv, x"BAD0BAD0");

        have := not halted and pc <= p'high and gap_left = 0;
        cur  := NOP;
        if have then cur := p(pc); end if;
        k := decode(cur.op, step);
        id_ra <= cur.ra;  id_rb <= cur.rb;  id_uses_ra <= k.uses_ra;  id_uses_rb <= k.uses_rb;
        id_swap_step <= '0';
        if cur.op = OPC_SWAP then id_swap_step <= step; end if;
        ex1_rd <= ex1.rd;  ex1_we <= ex1.k.we;  ex1_load <= ex1.k.load;
        ex2_rd <= ex2.rd;  ex2_we <= ex2.k.we;  ex2_load <= ex2.k.load;
        mem_rd <= mem.rd;  mem_we <= mem.k.we;
        wait for 10 ps;

        -- EX1: capture results and compare with the conventional rule --------
        ex1.a := a_fwd;  ex1.b := b_fwd;  ex1.y := y;  ex1.flags := z & n & c & carry_hold;
        if ex1.valid and ex1.k.uses_ra = '1' then
          check_equal(a_fwd, ex1_rule(ex1.i.ra, ex1.step, ex1.a_seed), at(cycle, ex1) & "A differs from EX1 rule");
        end if;
        if ex1.valid and ex1.k.uses_rb = '1' then
          check_equal(b_fwd, ex1_rule(ex1.i.rb, '0', ex1.b_seed), at(cycle, ex1) & "B differs from EX1 rule");
        end if;

        -- ID: the stall against the conventional rule ------------------------
        check((stall = '1') = (load_use(k.uses_ra, cur.ra) or load_use(k.uses_rb, cur.rb)),
              name & " cycle " & integer'image(cycle) & " instruction " & integer'image(pc) &
              " wrong stall=" & to_string(stall));

        if trace then
          report "TRACE " & name & " t=" & integer'image(cycle) & " ID pc=" & integer'image(pc) &
                 " step=" & to_string(step) & " valid=" & boolean'image(have) & " stall=" & to_string(stall) &
                 " next fa/fb=" & to_string(fa_next) & "/" & to_string(fb_next);
          report "TRACE    EX1=" & shown(ex1) & " fa/fb=" & to_string(fa) & "/" & to_string(fb) &
                 " a=" & to_hstring(a_fwd) & " b=" & to_hstring(b_fwd) & " y=" & to_hstring(y) &
                 " EX2=" & shown(ex2) & " MEM=" & shown(mem) & " WB=" & shown(wb) & " we=" & to_string(wb.k.we) &
                 " rd=" & to_string(wb.rd) & " data=" & to_hstring(wbv);
        end if;

        -- Next state ---------------------------------------------------------
        n_wb := mem;
        n_wb.rdata := ram(mem.addr);
        if mem.k.store = '1' then ram(mem.addr) := mem.b; end if;

        n_mem := ex2;
        if ex2.k.push = '1' then    n_mem.addr := sp;
        elsif ex2.k.pop = '1' then  n_mem.addr := (sp + 1) mod 4096;
        else                        n_mem.addr := (idx(ex2.y(11 downto 0)) + idx(ex2.i.imm(11 downto 0))) mod 4096;
        end if;
        n_ex2 := ex1;
        n_ex1 := killed(ex1);                        -- a bubble keeps old tags

        flush := mem.k.jump_mem = '1' or ex2.k.jump_ex2 = '1';
        if flush then
          squashed := squashed + 1;
        elsif halted then
          halted_cycles := halted_cycles + 1;
        elsif not have then
          fetch_gaps := fetch_gaps + 1;
          if gap_left > 0 then gap_left := gap_left - 1; end if;
        elsif stall = '1' then
          hazard_stalls := hazard_stalls + 1;
          waited := waited + 1;
          check(waited <= 2, name & " instruction " & integer'image(pc) & " stalled more than twice");
        else
          issues := issues + 1;
          if step = '0' then
            check(std_match(fa_next, cur.fa) and std_match(fb_next, cur.fb), name & " instruction " &
                  integer'image(pc) & " selects " & to_string(fa_next) & "/" & to_string(fb_next) &
                  " expected " & to_string(cur.fa) & "/" & to_string(cur.fb));
            check(cur.stalls < 0 or cur.stalls = waited, name & " instruction " & integer'image(pc) &
                  " stalled " & integer'image(waited) & " expected " & integer'image(cur.stalls));
            stall_bins(waited) := stall_bins(waited) + 1;
          else
            check(std_match(fa_next, cur.fa1) and std_match(fb_next, cur.fb1), name & " instruction " &
                  integer'image(pc) & " step 1 selects " & to_string(fa_next) & "/" & to_string(fb_next) &
                  " expected " & to_string(cur.fa1) & "/" & to_string(cur.fb1));
            check(waited = 0, name & " SWAP step 1 stalled");
            if ex1.k.we = '1' and ex1.rd = cur.ra then swap_masks := swap_masks + 1; end if;
          end if;
          if (k.uses_ra = '1' and not ex1.valid and ex1.rd = cur.ra) or
             (k.uses_rb = '1' and not ex2.valid and ex2.rd = cur.rb) then
            dead_matches := dead_matches + 1;
          end if;
          issued_sel(idx(fa_next), idx(fb_next)) := issued_sel(idx(fa_next), idx(fb_next)) + 1;
          waited := 0;

          n_ex1 := EMPTY;
          n_ex1.valid := true;  n_ex1.pc := pc;  n_ex1.i := cur;  n_ex1.k := k;  n_ex1.step := step;
          n_ex1.rd := cur.rd;
          if cur.op = OPC_SWAP and step = '1' then n_ex1.rd := cur.rb; end if;
          -- Register file read with WB-to-ID bypass.
          n_ex1.a_seed := pick(wb.k.we = '1' and wb.rd = cur.ra, wbv, rf(idx(cur.ra)));
          n_ex1.b_seed := pick(wb.k.we = '1' and wb.rd = cur.rb, wbv, rf(idx(cur.rb)));
          if k.b_is_fixed then n_ex1.b_seed := fixed_b(cur, pc); end if;
          n_ex1.fa := fa_next;  n_ex1.fb := fb_next;

          if cur.op = OPC_HLT then
            halted := true;
          elsif cur.op = OPC_SWAP and step = '0' then
            step := '1';
          else
            step := '0';
            pc := pc + 1;
            if pc <= p'high then gap_left := p(pc).gap; end if;
          end if;
        end if;

        if mem.k.jump_mem = '1' then                 -- RET/RTI wins over EX2
          n_mem := killed(n_mem);  n_ex2 := killed(n_ex2);  target := mem.i.target;
        elsif ex2.k.jump_ex2 = '1' then
          n_ex2 := killed(n_ex2);  target := ex2.i.target;
        end if;
        if n_mem.k.push = '1' then sp := (sp + 4095) mod 4096; end if;
        if n_mem.k.pop = '1' then  sp := (sp + 1) mod 4096;    end if;
        if flush then
          pc := target;  step := '0';  halted := false;  waited := 0;  gap_left := 1;
        end if;

        if wb.k.we = '1' then rf(idx(wb.rd)) := wbv; end if;
        cycles := cycles + 1;
        if wb.valid then
          retire(wb, wbv, cycle);
          exit when wb.i.op = OPC_HLT;
        end if;
        ex1 := n_ex1;  ex2 := n_ex2;  mem := n_mem;  wb := n_wb;
      end loop;

      for i in rf_t'range loop
        check_equal(rf(i), g_rf(i), name & " final R" & integer'image(i));
      end loop;
      check_equal(sp, g_sp, name & " final SP");
    end procedure run;

    ---------------------------------------------------------------------------
    -- Random program: few registers, short distances, forward redirects only.
    ---------------------------------------------------------------------------
    impure function random_program return program_t is
      type ops_t is array (natural range <>) of opcode_t;
      constant OPS : ops_t := (
        OPC_ADD, OPC_ADD, OPC_SUB, OPC_AND, OPC_CMP, OPC_NOT, OPC_INC, OPC_MOV, OPC_OUT, OPC_IN,
        OPC_LDD, OPC_LDD, OPC_LDD, OPC_POP, OPC_POP, OPC_STD, OPC_STD, OPC_PUSH, OPC_PUSH,
        OPC_SWAP, OPC_SWAP, OPC_SWAP, OPC_LDM, OPC_LDM, OPC_IADD, OPC_SHL, OPC_SHR,
        OPC_JMP, OPC_CALL, OPC_RET, OPC_RTI, OPC_NOP);
      variable p    : program_t(0 to PROGRAM_LENGTH - 1) := (others => HLT);
      variable q    : instr_t;
      variable regs : positive;
      variable base : natural;

      impure function reg return reg_idx_t is
      begin
        return r((base + rnd.int(regs)) mod 8);
      end function;
    begin
      regs := 2 + rnd.int(7);
      base := rnd.int(8);
      for i in 0 to PROGRAM_LENGTH - 2 loop
        q := ins(OPS(rnd.int(OPS'length)), inv => rnd.word);
        q.imm := std_logic_vector(to_unsigned(rnd.int(65536), 16));
        if rnd.int(2) = 0 then
          q.imm := std_logic_vector(to_unsigned(rnd.int(40), 16));
        end if;
        case q.op is                                 -- fields as the assembler encodes them
          when OPC_ADD | OPC_SUB | OPC_AND           => q.rd := reg;  q.ra := reg;   q.rb := reg;
          when OPC_CMP | OPC_SWAP                    => q.rd := reg;  q.ra := q.rd;  q.rb := reg;
          when OPC_STD                               => q.ra := reg;  q.rb := reg;
          when OPC_PUSH                              => q.rb := reg;
          when OPC_OUT                               => q.ra := reg;
          when OPC_MOV | OPC_IADD | OPC_LDD          => q.rd := reg;  q.ra := reg;
          when OPC_NOT | OPC_INC | OPC_SHL | OPC_SHR => q.rd := reg;  q.ra := q.rd;
          when OPC_IN | OPC_POP | OPC_LDM            => q.rd := reg;
          when others                                => null;
        end case;
        q.target := minimum(i + 1 + rnd.int(6), PROGRAM_LENGTH - 1);
        if rnd.int(6) = 0 then q.gap := 1 + rnd.int(3); end if;
        p(i) := q;
      end loop;
      return p;
    end function;

    variable ld : instr_t;
  begin
    ---------------------------------------------------------------------------
    -- Directed programs. Register fields: rd, ra, rb as encoded.
    ---------------------------------------------------------------------------
    -- C1a: R0 written, then read on both ports at distances 1 to 5.
    run("C1a distance 1", (ins(OPC_ADD, 0, 1, 2),
        ins(OPC_ADD, 3, 0, 0, fa => "01", fb => "01", stalls => 0), HLT));
    run("C1a distance 2", (ins(OPC_ADD, 0, 1, 2), NOP,
        ins(OPC_ADD, 3, 0, 0, fa => "10", fb => "10", stalls => 0), HLT));
    run("C1a distance 3", (ins(OPC_ADD, 0, 1, 2), NOP, NOP,
        ins(OPC_ADD, 3, 0, 0, fa => "11", fb => "11", stalls => 0), HLT));
    run("C1a distance 4", (ins(OPC_ADD, 0, 1, 2), NOP, NOP, NOP,
        ins(OPC_ADD, 3, 0, 0, fa => "00", fb => "00", stalls => 0), HLT));
    run("C1a distance 5", (ins(OPC_ADD, 0, 1, 2), NOP, NOP, NOP, NOP,
        ins(OPC_ADD, 3, 0, 0, fa => "00", fb => "00", stalls => 0), HLT));
    run("C1a different producers", (ins(OPC_ADD, 4, 1, 2), ins(OPC_SUB, 5, 2, 1), ins(OPC_AND, 6, 1, 2),
        ins(OPC_SUB, 0, 4, 6, fa => "11", fb => "01"), ins(OPC_SUB, 3, 6, 5, fa => "10", fb => "11"), HLT));
    run("C1a youngest wins", (ins(OPC_LDM, 1, imm => x"0011"), ins(OPC_LDM, 1, imm => x"0022"),
        ins(OPC_LDM, 1, imm => x"0033"), ins(OPC_ADD, 2, 1, 1, fa => "01", fb => "01"), HLT));

    -- C1b: the older value of the tag must never be consumed.
    run("C1b ADD then LDD", (ins(OPC_ADD, 1, 2, 3), ins(OPC_LDD, 1, 4, imm => x"0010"),
        ins(OPC_ADD, 5, 1, 1, fa => "11", fb => "11", stalls => 2), HLT));
    run("C1b ADD then POP on B", (ins(OPC_PUSH, 0, 0, 7), ins(OPC_ADD, 1, 2, 3), ins(OPC_POP, 1), NOP,
        ins(OPC_SUB, 5, 6, 1, fa => "00", fb => "11", stalls => 1), HLT));
    -- Here a younger ADD already has the value. The contract still stalls.
    run("C1b LDD then ADD", (ins(OPC_LDD, 1, 4, imm => x"0010"), ins(OPC_ADD, 1, 2, 3),
        ins(OPC_ADD, 5, 1, 1, fa => "10", fb => "10", stalls => 1), HLT));

    -- C1c: 2, 1, 0 stalls by the stage of the load, then the bypass.
    for kind in 0 to 1 loop
      if kind = 0 then ld := ins(OPC_LDD, 1, 2, imm => x"0004"); else ld := ins(OPC_POP, 1); end if;
      run("C1c load in EX1", (ld, ins(OPC_ADD, 3, 1, 4, fa => "11", fb => "00", stalls => 2), HLT));
      run("C1c load in EX2", (ld, NOP, ins(OPC_ADD, 3, 4, 1, fa => "00", fb => "11", stalls => 1), HLT));
      run("C1c load in MEM", (ld, NOP, NOP, ins(OPC_ADD, 3, 1, 1, fa => "11", fb => "11", stalls => 0), HLT));
      run("C1c load in WB", (ld, NOP, NOP, NOP, ins(OPC_ADD, 3, 1, 1, fa => "00", fb => "00", stalls => 0), HLT));
      ld.rd := "000";
      run("C1c fetch gap", (ld, ins(OPC_ADD, 3, 0, 0, gap => 1, stalls => 1), HLT));
      run("C1c unused fields", (ld, ins(OPC_LDM, 5, imm => x"1234", fa => "00", fb => "00", stalls => 0),
          ins(OPC_IN, 6, fa => "00", fb => "00", stalls => 0), HLT));
    end loop;
    run("C1c RET", (ins(OPC_PUSH, 0, 0, 3), ins(OPC_RET, target => 4),
        ins(OPC_ADD, 1, 0, 0, fa => "00", fb => "00", stalls => 0),
        ins(OPC_ADD, 2, 0, 0, fa => "00", fb => "00", stalls => 0), ins(OPC_ADD, 4, 0, 1, stalls => 0), HLT));
    run("C1c RTI", (ins(OPC_PUSH, 0, 0, 3), ins(OPC_RTI, target => 4),
        ins(OPC_ADD, 1, 0, 0, fa => "00", fb => "00", stalls => 0),
        ins(OPC_PUSH, 0, 0, 0, fb => "00", stalls => 0), ins(OPC_ADD, 4, 0, 1, stalls => 0), HLT));

    -- C1d: step 1 skips step 0 on A and takes the original R1 with 10.
    run("C1d", (ins(OPC_ADD, 1, 3, 4),
        ins(OPC_SWAP, 1, 1, 2, fa => "01", fb => "00", fa1 => "10", fb1 => "00", stalls => 0),
        ins(OPC_ADD, 5, 1, 2, fa => "10", fb => "01", stalls => 0), HLT), trace => true);
    run("C1d two SWAPs", (ins(OPC_ADD, 2, 3, 4), ins(OPC_ADD, 1, 3, 3),
        ins(OPC_SWAP, 1, 1, 2, fa => "01", fb => "10", fa1 => "10", fb1 => "11"),
        ins(OPC_SWAP, 2, 2, 1, fa => "01", fb => "10", fa1 => "10"), ins(OPC_SUB, 5, 1, 2), HLT));

    -- C1e: loads, equal registers, and a squashed SWAP at each step.
    run("C1e load A", (ins(OPC_LDD, 1, 4),
        ins(OPC_SWAP, 1, 1, 2, fa => "11", fb => "00", fa1 => "00", stalls => 2), ins(OPC_SUB, 5, 1, 2), HLT));
    run("C1e load B", (ins(OPC_LDD, 2, 4),
        ins(OPC_SWAP, 1, 1, 2, fa => "00", fb => "11", stalls => 2), ins(OPC_SUB, 5, 1, 2), HLT));
    run("C1e two loads", (ins(OPC_LDD, 1, 4), ins(OPC_LDD, 2, 4, imm => x"0001"),
        ins(OPC_SWAP, 1, 1, 2, fa => "00", fb => "11", fa1 => "00", stalls => 2), ins(OPC_SUB, 5, 1, 2), HLT));
    run("C1e equal", (ins(OPC_ADD, 1, 3, 4), ins(OPC_SWAP, 1, 1, 1, fa1 => "10"), ins(OPC_ADD, 5, 1, 1), HLT));
    run("C1e equal loaded", (ins(OPC_LDD, 1, 4), ins(OPC_SWAP, 1, 1, 1, stalls => 2), ins(OPC_ADD, 5, 1, 1), HLT));
    run("C1e squash in step 1", (ins(OPC_JMP, target => 4), ins(OPC_SWAP, 1, 1, 2), NOP, NOP,
        ins(OPC_SWAP, 1, 1, 2, fa => "00", fb => "00", fa1 => "00"),
        ins(OPC_SUB, 5, 1, 2, fa => "10", fb => "01"), HLT));
    run("C1e squash in step 0", (ins(OPC_JMP, target => 4), NOP, ins(OPC_SWAP, 1, 1, 2), NOP,
        ins(OPC_INC, 1, 1), ins(OPC_ADD, 5, 1, 1, fa => "01", fb => "01"), HLT));
    run("C1e squash by RET", (ins(OPC_PUSH, 0, 0, 3), ins(OPC_RET, target => 5), NOP, ins(OPC_SWAP, 1, 1, 2), NOP,
        ins(OPC_INC, 1, 1, fa => "00"), ins(OPC_ADD, 5, 1, 2, fa => "01", fb => "00"), HLT));

    -- C1f: store base and payload from different producers.
    run("C1f STD", (ins(OPC_LDM, 1, imm => x"0100"), ins(OPC_LDM, 2, imm => x"BEEF"),
        ins(OPC_STD, 0, 1, 2, imm => x"0005", fa => "10", fb => "01"),
        ins(OPC_LDD, 3, 1, imm => x"0005", fa => "11"), ins(OPC_ADD, 4, 3, 3, stalls => 2), HLT));
    run("C1f STD loaded payload", (ins(OPC_LDD, 2, 4), ins(OPC_LDM, 1, imm => x"0100"),
        ins(OPC_STD, 0, 1, 2, imm => x"0006", fa => "10", fb => "11", stalls => 1), HLT));
    run("C1f STD same register", (ins(OPC_LDM, 1, imm => x"0123"),
        ins(OPC_STD, 0, 1, 1, fa => "01", fb => "01"), HLT));
    run("C1f PUSH R0", (ins(OPC_LDM, 0, imm => x"8001"), ins(OPC_PUSH, 0, 0, 0, fa => "00", fb => "01"),
        ins(OPC_POP, 7), ins(OPC_ADD, 1, 7, 0, stalls => 2), HLT));

    -- C1g: rb field 000 must not replace an immediate or the return PC.
    run("C1g LDM", (ins(OPC_LDM, 0, imm => x"7777"),
        ins(OPC_LDM, 1, imm => x"FFFF", fa => "00", fb => "00"), HLT));
    run("C1g shifts and IADD", (ins(OPC_LDM, 0, imm => x"001F"),
        ins(OPC_SHL, 1, 1, 0, imm => x"0004", fa => "00", fb => "00"),
        ins(OPC_SHR, 0, 0, 0, imm => x"0001", fa => "10", fb => "00"),
        ins(OPC_IADD, 2, 0, 0, imm => x"FFFF", fa => "01", fb => "00"), HLT));
    run("C1g CALL", (ins(OPC_LDM, 0, imm => x"7777"), ins(OPC_CALL, target => 3, fa => "00", fb => "00"), NOP,
        ins(OPC_POP, 1), ins(OPC_MOV, 2, 1, stalls => 2), HLT));
    run("C1g CALL after load", (ins(OPC_LDD, 0, 4),
        ins(OPC_CALL, target => 3, fa => "00", fb => "00", stalls => 0), NOP, ins(OPC_POP, 1), HLT));
    report "COVERAGE: forwarding_pipeline directed programs=" & integer'image(programs);

    ---------------------------------------------------------------------------
    -- Random programs
    ---------------------------------------------------------------------------
    rnd.seed(SEED);
    for i in 1 to RANDOM_PROGRAMS loop
      run("random seed " & integer'image(SEED) & " program " & integer'image(i), random_program);
    end loop;

    ---------------------------------------------------------------------------
    -- Final memory, cycle accounting and coverage
    ---------------------------------------------------------------------------
    for a in ram_t'range loop
      check_equal(ram(a), g_ram(a), "final memory word " & integer'image(a));
    end loop;
    check_equal(cycles, issues + hazard_stalls + fetch_gaps + squashed + halted_cycles, "ID cycle accounting");
    for a in 0 to 3 loop
      for b in 0 to 3 loop
        check(issued_sel(a, b) > 0, "never issued fa=" & integer'image(a) & " fb=" & integer'image(b));
      end loop;
    end loop;
    check(stall_bins(1) > 0 and stall_bins(2) > 0, "stall counts 1 and 2 not both seen");
    check(swap_masks > 0 and dead_matches > 0 and squashed > 0,
          "SWAP mask, dead producer match or squash never exercised");
    report "COVERAGE: forwarding_pipeline programs=" & integer'image(programs) & " cycles=" &
           integer'image(cycles) & " issued=" & integer'image(issues) & " retired=" & integer'image(retired) &
           " hazard_stalls=" & integer'image(hazard_stalls) & " fetch_gaps=" & integer'image(fetch_gaps) &
           " squash_cycles=" & integer'image(squashed) & " halted=" & integer'image(halted_cycles);
    report "COVERAGE: forwarding_pipeline instructions with 0/1/2 stalls=" & integer'image(stall_bins(0)) &
           "/" & integer'image(stall_bins(1)) & "/" & integer'image(stall_bins(2)) & " swap_masks=" &
           integer'image(swap_masks) & " dead_producer_matches=" & integer'image(dead_matches) &
           " seed=" & integer'image(SEED);
    tb_pass("tb_ex_forwarding_pipeline");
    wait;
  end process main;

end architecture sim;
