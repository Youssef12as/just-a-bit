-------------------------------------------------------------------------------
-- tb_be_backend: cpu_backend against a mock frontend and a sequential model
-- (docs/phases/02B: shared rows S1-S8, backend rows B1-B7)
--
-- SUITE = "directed"  programs with literal expected results (tb_be_directed)
-- SUITE = "random"    random code, fetch gaps, interrupts and resets
--                     (tb_be_random_20261, tb_be_random_20262)
--
-- Three parts run in one process, once per clock cycle:
--
--   Mock frontend  Follows the README timing rules: registered header, issue,
--                  redirect, return reply, drain, push, reset. Program words
--                  come from the array rom. Data and stack use the real
--                  unified_ram, shared with a simulated fetch address, so
--                  ram_q changes on every idle cycle.
--   Stage tags     Where each issued instruction must be, and the program path
--                  (epoch) it was fetched on.
--   Reference      Executes one instruction when its tag is in EX2, from the
--                  opcode table in docs/architecture/01. Older instructions
--                  are complete at that point. A tag of an old epoch is on a
--                  cancelled path and must have no effect.
--
-- From these the bench predicts and compares every backend output in every
-- cycle, plus the register-file write port and the flags through simulation
-- probes. It also checks that no output depends on issue, id_imm or fsm_push.
--
-- The reference uses no RTL function. It shares only ref_alu with the Phase 2A
-- tests, which is a bit-by-bit model.
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;

use work.cpu_types_pkg.all;
use work.tb_util_pkg.all;
use work.ex_ref_pkg.all;

entity tb_be_backend is
  generic (
    TEST   : string   := "tb_be_directed";
    SUITE  : string   := "directed";
    SEED   : positive := 20261;
    CYCLES : positive := 15000;     -- random suite only
    -- Phase 2D build generics. The bench is static: no prediction input.
    USE_SYNC_RF   : boolean := false;
    USE_DSP_SHIFT : boolean := false
  );
end entity tb_be_backend;

architecture sim of tb_be_backend is

  signal clk, rst                                : std_logic := '0';
  signal in_port, ram_q, out_port                : word_t := (others => '0');
  signal out_we                                  : std_logic;
  signal id_valid, swap_step, issue              : std_logic := '0';
  signal id_header                               : std_logic_vector(14 downto 0) := (others => '0');
  signal id_imm                                  : imm_t := (others => '0');
  signal id_next_pc                              : addr_t := (others => '0');
  signal fsm_push, restore_rti, wb_read_valid    : std_logic := '0';
  signal two_word, is_swap, is_halt, sw_int      : std_logic;
  signal load_stall, branch_redirect             : std_logic;
  signal branch_pc, mem_addr, sp_addr            : addr_t;
  signal mem_read, mem_write, mem_ret, mem_rti   : std_logic;
  signal mem_wdata                               : word_t;
  signal backend_empty                           : std_logic;

  signal ram_we                                  : std_logic := '0';
  signal ram_addr                                : addr_t := (others => '0');
  signal ram_wdata                               : word_t := (others => '0');

  shared variable rnd : random_t;

begin

  dut : entity work.cpu_backend
    generic map (USE_SYNC_RF => USE_SYNC_RF, USE_DSP_SHIFT => USE_DSP_SHIFT)
    port map (clk => clk, rst => rst, in_port => in_port, ram_q => ram_q, out_port => out_port,
              out_we => out_we, id_valid => id_valid, id_header => id_header, id_imm => id_imm,
              id_next_pc => id_next_pc, swap_step => swap_step, issue => issue, fsm_push => fsm_push,
              restore_rti => restore_rti, wb_read_valid => wb_read_valid, two_word => two_word,
              is_swap => is_swap, is_halt => is_halt, sw_int => sw_int, load_stall => load_stall,
              branch_redirect => branch_redirect, branch_pc => branch_pc, mem_read => mem_read,
              mem_write => mem_write, mem_addr => mem_addr, mem_wdata => mem_wdata,
              mem_ret => mem_ret, mem_rti => mem_rti, backend_empty => backend_empty,
              sp_addr => sp_addr);

  u_ram : entity work.unified_ram
    port map (clk => clk, we => ram_we, addr => ram_addr, wdata => ram_wdata, q => ram_q);

  main : process

    ---------------------------------------------------------------------------
    -- Simulation probes
    ---------------------------------------------------------------------------
    alias p_ccr   is << signal dut.ccr     : std_logic_vector(2 downto 0) >>;
    alias p_rf_we is << signal dut.rf_we   : std_logic >>;
    alias p_wb_rd is << signal dut.wb_rd   : std_logic_vector(2 downto 0) >>;
    alias p_wb_d  is << signal dut.wb_data : std_logic_vector(31 downto 0) >>;
    alias p_fa    is << signal dut.fa_next : std_logic_vector(1 downto 0) >>;
    alias p_fb    is << signal dut.fb_next : std_logic_vector(1 downto 0) >>;
    alias g_sync  is << constant dut.u_rf.SYNC_READ      : boolean >>;
    alias g_dsp   is << constant dut.u_alu.USE_DSP_SHIFT : boolean >>;

    ---------------------------------------------------------------------------
    -- Opcodes as numbers, from the table in docs/architecture/01 section 3
    ---------------------------------------------------------------------------
    constant NOP  : natural := 16#00#;  constant HLT  : natural := 16#01#;
    constant SETC : natural := 16#02#;  constant NOTR : natural := 16#03#;
    constant INC  : natural := 16#04#;  constant INP  : natural := 16#05#;
    constant OUTP : natural := 16#06#;  constant MOV  : natural := 16#07#;
    constant ADD  : natural := 16#08#;  constant SUB  : natural := 16#09#;
    constant ANDR : natural := 16#0A#;  constant CMP  : natural := 16#0B#;
    constant SWAP : natural := 16#0C#;  constant PUSH : natural := 16#0D#;
    constant POP  : natural := 16#0E#;  constant RET  : natural := 16#0F#;
    constant RTI  : natural := 16#10#;  constant INT  : natural := 16#11#;
    constant IADD : natural := 16#12#;  constant LDM  : natural := 16#13#;
    constant SHRR : natural := 16#14#;  constant SHLR : natural := 16#15#;
    constant LDD  : natural := 16#16#;  constant STD  : natural := 16#17#;
    constant JZ   : natural := 16#18#;  constant JN   : natural := 16#19#;
    constant JC   : natural := 16#1A#;  constant JMP  : natural := 16#1C#;
    constant CALL : natural := 16#1D#;

    subtype idx_t  is natural range 0 to 7;
    subtype loc_t  is natural range 0 to 4095;
    type    mem_t  is array (0 to 4095) of word_t;
    type    regs_t is array (0 to 7) of word_t;
    type    ops_t  is array (0 to 31) of natural;
    type    list_t is array (natural range <>) of word_t;

    ---------------------------------------------------------------------------
    -- Stage tag
    ---------------------------------------------------------------------------
    type tag_t is record
      valid            : boolean;
      epoch            : natural;
      pc               : loc_t;
      op               : natural;
      rd, ra, rb       : idx_t;
      step             : std_logic;
      imm              : word_t;                 -- second word, 0 for one-word
      inv              : word_t;                 -- in_port while in EX1
      -- Filled in by the reference in EX2
      live             : boolean;
      we, outp         : boolean;
      mr, mw, is_ret, is_rti : boolean;
      dst              : idx_t;
      value            : word_t;                 -- register or OUT value
      addr             : loc_t;
      wdata            : word_t;
      old_reg, old_mem : word_t;                 -- undo data for reset
    end record;

    constant ZERO     : word_t := (others => '0');
    constant IN_VALUE : word_t := x"80000001";
    constant NONE : tag_t :=
      (valid => false, epoch => 0, pc => 0, op => 0, rd => 0, ra => 0, rb => 0, step => '0',
       imm => ZERO, inv => ZERO, live => false, we => false, outp => false, mr => false,
       mw => false, is_ret => false, is_rti => false, dst => 0, value => ZERO, addr => 0,
       wdata => ZERO, old_reg => ZERO, old_mem => ZERO);

    variable rom                  : mem_t := (others => ZERO);
    variable ex1, ex2, mem, wb    : tag_t := NONE;

    ---------------------------------------------------------------------------
    -- Reference state
    ---------------------------------------------------------------------------
    variable g_ram                : mem_t;
    variable g_rf                 : regs_t := (others => ZERO);
    variable g_ccr, g_shadow      : std_logic_vector(2 downto 0) := "000";   -- C N Z
    variable g_sp                 : loc_t := 4095;
    variable g_pc                 : loc_t := 0;
    variable g_epoch              : natural := 0;
    variable g_old_rd             : word_t := ZERO;
    variable rf_known             : std_logic_vector(0 to 7) := (others => '0');
    variable d_rf                 : regs_t := (others => ZERO);   -- from the DUT write port

    ---------------------------------------------------------------------------
    -- Mock frontend state and options
    ---------------------------------------------------------------------------
    variable f_valid, f_wait      : boolean := false;   -- header held, return outstanding
    variable f_pc                 : loc_t := 0;
    variable f_step               : std_logic := '0';
    variable f_gap, f_w2          : natural := 0;       -- cycles to the header, to Word 2
    variable f_epoch              : natural := 0;
    variable owner_wb             : boolean := false;   -- ram_q belongs to WB
    variable reply, reply_rti     : boolean := false;   -- ram_q is a return address
    variable hw_pending           : boolean := false;
    variable sw_pending           : boolean := false;
    variable in_handler           : boolean := false;
    variable halted               : boolean := false;

    variable gap_pct, w2_pct      : natural := 0;
    variable irq_per_mille        : natural := 0;
    variable irq_at, rst_at       : integer := -1;      -- cycle numbers, -1 = never
    variable vector_pc            : loc_t := 0;
    variable boot_pc              : loc_t := 0;
    variable tracing              : boolean := false;
    variable in_fixed             : boolean := false;
    variable what                 : string(1 to 24) := (others => ' ');

    ---------------------------------------------------------------------------
    -- Records of one run
    ---------------------------------------------------------------------------
    variable cyc                  : natural := 0;       -- since the start of a run
    variable idle                 : natural := 0;       -- cycles without issue
    variable held                 : natural := 0;       -- stall cycles of the header
    variable outs                 : list_t(0 to 255);
    variable n_outs, n_stores     : natural := 0;
    variable n_redirects          : natural := 0;

    type sel_check_t is record
      pc, step, stalls : integer;
      fa, fb           : std_logic_vector(1 downto 0);
      seen             : boolean;
    end record;
    type sel_checks_t is array (0 to 15) of sel_check_t;
    variable sel                  : sel_checks_t;
    variable n_sel                : natural := 0;

    -- Coverage
    variable c_op                 : ops_t := (others => 0);
    variable c_cycles, c_issue, c_stall, c_gap, c_irq, c_sw, c_rst : natural := 0;
    variable c_br_store, c_br_flag, c_br_load, c_ret_sp, c_ret_br  : natural := 0;
    variable c_ret_flag_mem, c_ret_flag_ex2, c_swap_mask, c_rti    : natural := 0;
    variable c_rst_store, c_rst_wb, c_read_write, c_irq_swap       : natural := 0;
    variable c_irq_br, c_irq_ret, c_sw_cancel, c_bad_halt          : natural := 0;

    function slv(n, width : natural) return std_logic_vector is
    begin
      return std_logic_vector(to_unsigned(n, width));
    end function;

    function num(v : std_logic_vector) return natural is
    begin
      return to_integer(unsigned(v));
    end function;

    function to_sl(b : boolean) return std_logic is
    begin
      if b then return '1'; end if;
      return '0';
    end function;

    function is_two(op : natural) return boolean is
    begin
      return op >= 16#12# and op <= 16#1D# and op /= 16#1B#;
    end function;

    function reads_a(op : natural) return boolean is
    begin
      case op is
        when NOTR | INC | OUTP | MOV | ADD | SUB | ANDR | CMP | SWAP | IADD | SHRR | SHLR | LDD | STD => return true;
        when others => return false;
      end case;
    end function;

    function reads_b(op : natural) return boolean is
    begin
      case op is
        when ADD | SUB | ANDR | CMP | SWAP | PUSH | STD => return true;
        when others => return false;
      end case;
    end function;

    function sets_flags(op : natural) return boolean is
    begin
      case op is
        when SETC | NOTR | INC | ADD | SUB | ANDR | CMP | IADD | SHRR | SHLR => return true;
        when others => return false;
      end case;
    end function;

    function is_branch(op : natural) return boolean is
    begin
      return op = JZ or op = JN or op = JC or op = JMP or op = CALL;
    end function;

    impure function where_am_i return string is
    begin
      return what & " cycle " & integer'image(cyc) & " header " & integer'image(f_pc) & ": ";
    end function;

    procedure want(cond : boolean; msg : string) is
    begin
      if not cond then check(false, where_am_i & msg); end if;
    end procedure;

    procedure want_bit(actual : std_logic; expected : boolean; msg : string) is
    begin
      if actual /= to_sl(expected) then
        check(false, where_am_i & msg & " is " & to_string(actual) & ", expected " & to_string(to_sl(expected)));
      end if;
    end procedure;

    procedure want_eq(actual, expected : std_logic_vector; msg : string) is
    begin
      if actual /= expected then check_equal(actual, expected, where_am_i & msg); end if;
    end procedure;

    ---------------------------------------------------------------------------
    -- Reference: execute the instruction in EX2. f_mid is the flag value after
    -- its ALU part and before a branch clears the tested flag.
    ---------------------------------------------------------------------------
    procedure execute(variable t : inout tag_t; variable taken : out boolean;
                      variable f_mid : out std_logic_vector(2 downto 0)) is
      variable a, b     : word_t;
      variable r        : alu_ref_t;
      variable next_pc  : loc_t;

      procedure alu(code : std_logic_vector(2 downto 0); x, y : word_t; plus_one : std_logic;
                    has_c : boolean) is
      begin
        r := ref_alu(x, y, ZERO, code, plus_one, '0');
        g_ccr(0) := r.z;
        g_ccr(1) := r.n;
        if has_c and r.hold = '0' then g_ccr(2) := r.c; end if;
      end procedure;

      procedure write_reg(dst : idx_t; value : word_t) is
      begin
        t.we := true;  t.dst := dst;  t.value := value;  t.old_reg := g_rf(dst);
        g_rf(dst) := value;
      end procedure;

      procedure load(addr : loc_t) is
      begin
        t.mr := true;  t.addr := addr;
      end procedure;

      procedure store(addr : loc_t; value : word_t) is
      begin
        t.mw := true;  t.addr := addr;  t.wdata := value;  t.old_mem := g_ram(addr);
        g_ram(addr) := value;
      end procedure;

      procedure do_push(value : word_t) is
      begin
        store(g_sp, value);
        g_sp := (g_sp + 4095) mod 4096;
      end procedure;

      procedure do_pop is
      begin
        g_sp := (g_sp + 1) mod 4096;
        load(g_sp);
      end procedure;
    begin
      want(t.pc = g_pc, "instruction at " & integer'image(t.pc) & " executes, expected " & integer'image(g_pc));
      c_op(t.op) := c_op(t.op) + 1;
      a := g_rf(t.ra);
      b := g_rf(t.rb);
      taken := false;
      t.live := true;
      next_pc := (t.pc + 1) mod 4096;
      if is_two(t.op) then next_pc := (t.pc + 2) mod 4096; end if;

      case t.op is
        when SETC => g_ccr(2) := '1';
        when NOTR => alu("011", a, ZERO, '0', false);       write_reg(t.rd, r.y);
        when INC  => alu("000", a, ZERO, '1', true);        write_reg(t.rd, r.y);
        when INP  => write_reg(t.rd, t.inv);
        when OUTP => t.outp := true;                        t.value := a;
        when MOV  => write_reg(t.rd, a);
        when ADD  => alu("000", a, b, '0', true);           write_reg(t.rd, r.y);
        when SUB  => alu("001", a, b, '0', true);           write_reg(t.rd, r.y);
        when ANDR => alu("010", a, b, '0', false);          write_reg(t.rd, r.y);
        when CMP  => alu("001", a, b, '0', true);
        when SWAP =>
          if t.step = '0' then
            g_old_rd := g_rf(t.rd);
            write_reg(t.rd, g_rf(t.rb));
            next_pc := t.pc;
          else
            write_reg(t.rb, g_old_rd);
          end if;
        when PUSH => do_push(b);
        when POP  => do_pop;                                write_reg(t.rd, g_ram(t.addr));
        when RET | RTI =>
          do_pop;
          t.is_ret := t.op = RET;
          t.is_rti := t.op = RTI;
          next_pc  := num(g_ram(t.addr)(11 downto 0));
          g_epoch  := g_epoch + 1;
        when IADD => alu("000", a, t.imm, '0', true);       write_reg(t.rd, r.y);
        when LDM  => write_reg(t.rd, x"0000" & t.imm(15 downto 0));   -- zero-extended
        when SHRR => alu("100", a, t.imm, '0', true);       write_reg(t.rd, r.y);
        when SHLR => alu("101", a, t.imm, '0', true);       write_reg(t.rd, r.y);
        when LDD | STD =>
          t.addr := (num(a(11 downto 0)) + num(t.imm(11 downto 0))) mod 4096;
          if t.op = LDD then
            load(t.addr);                                   write_reg(t.rd, g_ram(t.addr));
          else
            store(t.addr, b);
          end if;
        when JZ   => taken := g_ccr(0) = '1';
        when JN   => taken := g_ccr(1) = '1';
        when JC   => taken := g_ccr(2) = '1';
        when JMP  => taken := true;
        when CALL => taken := true;                         do_push(x"00000" & slv((t.pc + 2) mod 4096, 12));
        when HLT | INT => want(false, "HLT or INT was issued");
        when others => null;                                -- NOP and the three spares
      end case;

      f_mid := g_ccr;
      if taken then
        next_pc := num(t.imm(11 downto 0));
        g_epoch := g_epoch + 1;
        case t.op is
          when JZ => g_ccr(0) := '0';
          when JN => g_ccr(1) := '0';
          when JC => g_ccr(2) := '0';
          when others => null;
        end case;
      end if;
      g_pc := next_pc;
    end procedure execute;

    ---------------------------------------------------------------------------
    -- One clock cycle
    ---------------------------------------------------------------------------
    procedure cycle is
      variable word                        : word_t;
      variable op                          : natural;
      variable two, resetting              : boolean;
      variable taken, stop, go, enter       : boolean := false;
      variable sp_before                   : loc_t;
      variable f_mid                       : std_logic_vector(2 downto 0);
      variable redirect, returning         : boolean;
      variable h                           : tag_t;
      variable want_stall, busy            : boolean;
      variable snap_a, snap_b             : std_logic_vector(147 downto 0);
      variable s_stall                     : boolean;       -- values before the edge
      variable s_target                    : loc_t;
      variable s_rti, effect               : boolean;
      variable save_pc                     : loc_t;

      -- A load that the header must wait for.
      impure function waits_for(t : tag_t) return boolean is
      begin
        return t.valid and t.epoch = g_epoch and (t.op = LDD or t.op = POP) and
               ((reads_a(op) and t.rd = h.ra) or (reads_b(op) and t.rd = h.rb));
      end function;
    begin
      resetting := cyc = rst_at;
      if cyc = irq_at or (irq_per_mille > 0 and rnd.int(1000) < irq_per_mille) then hw_pending := true; end if;

      -- 1. Registered inputs ------------------------------------------------
      word := rom(f_pc);
      op   := num(word(31 downto 27));
      two  := is_two(op);
      rst        <= to_sl(resetting);
      in_port    <= rnd.word;
      if in_fixed then in_port <= IN_VALUE; end if;
      id_valid   <= to_sl(f_valid);
      swap_step  <= f_step;
      issue      <= '0';
      fsm_push   <= '0';
      id_imm     <= rnd.word(15 downto 0);
      if f_valid then
        id_header  <= word(31 downto 17);
        id_next_pc <= slv((f_pc + 1) mod 4096, 12);
        if two then id_next_pc <= slv((f_pc + 2) mod 4096, 12); end if;
      else
        id_header  <= rnd.word(14 downto 0);
        id_next_pc <= rnd.word(11 downto 0);
      end if;
      restore_rti   <= to_sl(reply and reply_rti and not resetting);
      wb_read_valid <= to_sl(owner_wb and not resetting);
      wait for 1 ns;

      h := NONE;
      h.valid := true;  h.epoch := f_epoch;  h.pc := f_pc;  h.op := op;  h.step := f_step;
      h.rd := num(word(26 downto 24));  h.ra := num(word(23 downto 21));  h.rb := num(word(20 downto 18));
      if two then h.imm := std_logic_vector(resize(signed(rom((f_pc + 1) mod 4096)(15 downto 0)), 32)); end if;

      -- 2. Reference --------------------------------------------------------
      ex1.inv   := in_port;
      sp_before := g_sp;
      f_mid     := g_ccr;
      if reply and not resetting then
        want(num(ram_q(11 downto 0)) = g_pc, "return address in ram_q is " & to_hstring(ram_q));
        if reply_rti then g_ccr := g_shadow; end if;
      end if;
      if ex2.valid and not resetting then
        if ex2.epoch = g_epoch then execute(ex2, taken, f_mid); else ex2.live := false; end if;
      end if;

      -- 3. Outputs ----------------------------------------------------------
      redirect  := branch_redirect = '1';
      returning := mem_ret = '1' or mem_rti = '1';
      if resetting then
        want_bit(branch_redirect, false, "branch_redirect in reset");
        want_bit(mem_write, false, "mem_write in reset");
        want_bit(mem_read, false, "mem_read in reset");
        want_bit(mem_ret or mem_rti, false, "return tag in reset");
        want_bit(out_we, false, "out_we in reset");
        want_bit(p_rf_we, false, "register write in reset");
        c_rst := c_rst + 1;
        if mem.live and mem.mw then c_rst_store := c_rst_store + 1; end if;
        if wb.live and (wb.we or wb.outp) then c_rst_wb := c_rst_wb + 1; end if;
      else
        want_bit(branch_redirect, taken, "branch_redirect");
        if taken then want_eq(branch_pc, slv(g_pc, 12), "branch_pc"); end if;
        want_bit(mem_read,  mem.live and mem.mr, "mem_read");
        want_bit(mem_write, mem.live and mem.mw, "mem_write");
        want_bit(mem_ret,   mem.live and mem.is_ret, "mem_ret");
        want_bit(mem_rti,   mem.live and mem.is_rti, "mem_rti");
        if mem.live and (mem.mr or mem.mw) then want_eq(mem_addr, slv(mem.addr, 12), "mem_addr"); end if;
        if mem.live and mem.mw then want_eq(mem_wdata, mem.wdata, "mem_wdata"); end if;
        want_bit(out_we, wb.live and wb.outp, "out_we");
        if wb.live and wb.outp then want_eq(out_port, wb.value, "out_port"); end if;
        want_bit(p_rf_we, wb.live and wb.we, "register write enable");
        if wb.live and wb.we then
          want_eq(p_wb_rd, slv(wb.dst, 3), "register write address");
          want_eq(p_wb_d, wb.value, "register write data of opcode " & integer'image(wb.op));
        end if;
        want_eq(sp_addr, slv(sp_before, 12), "sp_addr");
        if not (reply and reply_rti) then want_eq(p_ccr, f_mid, "flags C N Z"); end if;

        if f_valid then
          want_bit(two_word, two, "two_word");
          want_bit(is_swap, op = SWAP, "is_swap");
          want_bit(is_halt, op = HLT, "is_halt");
          want_bit(sw_int, op = INT, "sw_int");
        end if;
        want_stall := f_valid and (waits_for(ex1) or waits_for(ex2));
        if f_valid and f_epoch = g_epoch then want_bit(load_stall, want_stall, "load_stall"); end if;

        busy := (ex1.valid and ex1.epoch = g_epoch and (sets_flags(ex1.op) or is_branch(ex1.op))) or taken;
        for t in 0 to 3 loop
          case t is
            when 0 => effect := ex1.valid and ex1.epoch = g_epoch and ex1.op /= NOP and ex1.op < 16#1E# and ex1.op /= 16#1B#;
            when 1 => effect := ex2.live and (ex2.we or ex2.outp or ex2.mr or ex2.mw);
            when 2 => effect := mem.live and (mem.we or mem.outp or mem.mr or mem.mw);
            when others => effect := wb.live and (wb.we or wb.outp);
          end case;
          busy := busy or effect;
        end loop;
        if busy then want_bit(backend_empty, false, "backend_empty with live work"); end if;
        if idle >= 4 then want_bit(backend_empty, true, "backend_empty after four idle cycles"); end if;

        -- Event coverage
        if taken and mem.live and mem.mw then c_br_store := c_br_store + 1; end if;
        if taken and ex1.valid and sets_flags(ex1.op) then c_br_flag := c_br_flag + 1; end if;
        if taken and ex1.valid and ex1.op = LDD and f_valid and reads_a(op) and ex1.rd = h.ra then c_br_load := c_br_load + 1; end if;
        if returning and ex2.valid and (ex2.op = PUSH or ex2.op = POP or ex2.op = CALL) then c_ret_sp := c_ret_sp + 1; end if;
        if returning and ex2.valid and (ex2.op = JMP or ex2.op = CALL) then c_ret_br := c_ret_br + 1; end if;
        if returning and ex1.valid and sets_flags(ex1.op) then c_ret_flag_mem := c_ret_flag_mem + 1; end if;
        if ex2.live and (ex2.is_ret or ex2.is_rti) and ex1.valid and sets_flags(ex1.op) then c_ret_flag_ex2 := c_ret_flag_ex2 + 1; end if;
        if wb.live and wb.mr and wb.we and mem.live and mem.mw then c_read_write := c_read_write + 1; end if;
        if hw_pending and not in_handler and f_valid and f_step = '1' then c_irq_swap := c_irq_swap + 1; end if;
        if hw_pending and not in_handler and taken then c_irq_br := c_irq_br + 1; end if;
        if hw_pending and not in_handler and returning then c_irq_ret := c_irq_ret + 1; end if;
        if sw_pending and (taken or returning) then c_sw_cancel := c_sw_cancel + 1; end if;
        if taken and f_valid and op = HLT then c_bad_halt := c_bad_halt + 1; end if;
        if wb.live and wb.outp then
          want(n_outs < 255, "too many OUT events");
          outs(n_outs) := out_port;
          n_outs := n_outs + 1;
        end if;
        if mem.live and mem.mw then n_stores := n_stores + 1; end if;
        if taken then n_redirects := n_redirects + 1; end if;
      end if;

      -- 4. Frontend decisions -----------------------------------------------
      stop := hw_pending and not in_handler;
      if not resetting and not redirect and not returning and not reply and not f_wait then
        go := f_valid and op /= HLT and op /= INT and load_stall = '0' and (f_w2 = 0 or not two);
        -- A header that has not started may still be dropped for an interrupt.
        if stop and f_valid and f_step = '0' and (not go or rnd.int(2) = 0) then
          go := false;
          f_valid := false;
          f_gap := 0;
        elsif f_valid and op = INT then
          if not in_handler then
            sw_pending := true;
            f_valid := false;
          elsif backend_empty = '1' then                  -- nested INT: skipped by this mock
            want(g_pc = f_pc, "skipped INT is not the next instruction");
            g_pc := (f_pc + 1) mod 4096;
            f_pc := g_pc;
            f_w2 := 0;
          end if;
        elsif f_valid and op = HLT and backend_empty = '1' then
          want(g_pc = f_pc, "HLT commits out of order");
          halted := true;
        end if;
        enter := (stop or sw_pending) and not f_valid and backend_empty = '1'
                and mem_read = '0' and mem_write = '0';
      end if;
      save_pc := f_pc;                                    -- HW saves the INT itself
      if sw_pending and not stop then save_pc := (f_pc + 1) mod 4096; end if;

      snap_a := two_word & is_swap & is_halt & sw_int & load_stall & branch_redirect & branch_pc & mem_read &
                mem_write & mem_addr & mem_wdata & mem_ret & mem_rti & backend_empty & sp_addr & out_we & out_port &
                p_rf_we & p_wb_d & p_ccr;
      issue    <= to_sl(go);
      fsm_push <= to_sl(enter);
      if resetting then                                   -- reset must win anyway
        issue    <= rnd.bit1;
        fsm_push <= rnd.bit1;
      end if;
      if go then
        id_imm <= h.imm(15 downto 0);
        if not two then id_imm <= rnd.word(15 downto 0); end if;   -- must be ignored
      end if;

      -- RAM port: MEM, then push, then a fetch address that only changes ram_q
      ram_we    <= '0';
      ram_addr  <= rnd.word(11 downto 0);
      ram_wdata <= rnd.word;
      if mem_read = '1' or mem_write = '1' then
        ram_addr <= mem_addr;  ram_we <= mem_write;  ram_wdata <= mem_wdata;
      elsif enter then
        ram_addr <= sp_addr;   ram_we <= '1';        ram_wdata <= x"00000" & slv(save_pc, 12);
      end if;
      wait for 1 ns;
      snap_b := two_word & is_swap & is_halt & sw_int & load_stall & branch_redirect & branch_pc & mem_read &
               mem_write & mem_addr & mem_wdata & mem_ret & mem_rti & backend_empty & sp_addr & out_we & out_port &
               p_rf_we & p_wb_d & p_ccr;
      want(snap_a = snap_b, "an output changed with issue, id_imm or fsm_push");

      if go then
        for i in 0 to n_sel - 1 loop
          if sel(i).pc = f_pc and to_sl(sel(i).step = 1) = f_step and gap_pct = 0 and w2_pct = 0 then
            want(std_match(p_fa, sel(i).fa) and std_match(p_fb, sel(i).fb),
                 "selects " & to_string(p_fa) & "/" & to_string(p_fb) & ", expected " &
                 to_string(sel(i).fa) & "/" & to_string(sel(i).fb));
            want(sel(i).stalls < 0 or sel(i).stalls = held, "stalled " & integer'image(held) &
                 " cycles, expected " & integer'image(sel(i).stalls));
            sel(i).seen := true;
          end if;
        end loop;
      end if;

      if tracing then
        report "TRACE " & what & " t=" & integer'image(cyc) & " ID=" & to_hstring(slv(f_pc, 12)) & "." &
               to_string(f_step) & " valid=" & to_string(id_valid) & " issue=" & to_string(issue) & " stall=" &
               to_string(load_stall) & " fa/fb=" & to_string(p_fa) & "/" & to_string(p_fb) & " redirect=" &
               to_string(branch_redirect) & ":" & to_hstring(branch_pc) & " mem r/w=" & to_string(mem_read) &
               to_string(mem_write) & " a=" & to_hstring(mem_addr) & " d=" & to_hstring(mem_wdata) & " ret/rti=" &
               to_string(mem_ret) & to_string(mem_rti) & " wb=" & to_string(p_rf_we) & ":R" &
               integer'image(num(p_wb_rd)) & "=" & to_hstring(p_wb_d) & " CNZ=" & to_string(p_ccr) & " sp=" &
               to_hstring(sp_addr) & " empty=" & to_string(backend_empty) & " out_we=" & to_string(out_we);
      end if;

      -- 5. Clock edge -------------------------------------------------------
      if p_rf_we = '1' then d_rf(num(p_wb_rd)) := p_wb_d;  rf_known(num(p_wb_rd)) := '1'; end if;
      s_stall  := load_stall = '1';
      s_target := num(branch_pc) when redirect else 0;
      s_rti    := mem_rti = '1';
      clk <= '1';
      wait for 1 ns;

      c_cycles := c_cycles + 1;
      if go then
        c_issue := c_issue + 1;
        if f_step = '1' then c_swap_mask := c_swap_mask + 1; end if;
      elsif f_valid and s_stall then c_stall := c_stall + 1;
      else c_gap := c_gap + 1;
      end if;
      idle := idle + 1;
      if go then idle := 0; end if;
      if f_valid and not go and want_stall then held := held + 1; else held := 0; end if;
      if not halted then want(idle < 60, "no instruction issued for 60 cycles"); end if;

      owner_wb  := mem.live and mem.mr and not (mem.is_ret or mem.is_rti) and not resetting;
      if f_wait and reply then f_wait := false; end if;

      if resetting then
        -- Undo effects that the reference applied ahead of the pipeline.
        if mem.live and mem.mw then g_ram(mem.addr) := mem.old_mem; end if;
        -- Reset clears R0-R7 (handout: reset all components), so the
        -- register writes in flight need no undo.
        g_rf := (others => ZERO);
        -- The DUT-side record starts over: only writes seen after this reset
        -- are compared at the end; reads of the cleared registers are
        -- checked through every result that depends on them.
        d_rf := (others => ZERO);  rf_known := (others => '0');
        ex1 := NONE;  ex2 := NONE;  mem := NONE;  wb := NONE;
        g_ccr := "000";  g_shadow := "000";  g_sp := 4095;  g_pc := boot_pc;
        g_epoch := g_epoch + 1;  f_epoch := g_epoch;
        f_valid := false;  f_step := '0';  f_pc := boot_pc;  f_gap := 2;  f_wait := false;
        reply := false;  reply_rti := false;  hw_pending := false;  sw_pending := false;
        in_handler := false;  halted := false;  idle := 0;
      else
        wb  := mem;
        mem := NONE;
        if ex2.live then mem := ex2; end if;
        ex2 := ex1;
        ex1 := NONE;
        if go then ex1 := h; end if;

        if reply then                                     -- target known, fetch it
          f_pc := g_pc;                                   -- checked against ram_q above
          f_gap := 1;
          f_epoch := g_epoch;
          if reply_rti then
            in_handler := false;
            c_rti := c_rti + 1;
          end if;
        end if;
        reply     := returning;
        reply_rti := s_rti;

        if returning then
          f_valid := false;  f_step := '0';  f_wait := true;  sw_pending := false;
        elsif redirect then
          f_valid := false;  f_step := '0';  sw_pending := false;
          f_pc := s_target;
          f_epoch := g_epoch;
          f_gap := 1;
        elsif enter then
          g_ram(g_sp) := x"00000" & slv(save_pc, 12);
          want(save_pc = g_pc or (sw_pending and not stop and save_pc = (g_pc + 1) mod 4096),
               "saved PC " & integer'image(save_pc) & " but next instruction is " & integer'image(g_pc));
          g_sp := (g_sp + 4095) mod 4096;
          g_shadow := g_ccr;
          if stop then
            hw_pending := false;
            c_irq := c_irq + 1;
          else
            c_sw := c_sw + 1;
          end if;
          sw_pending := false;
          in_handler := true;
          g_pc := vector_pc;
          f_pc := vector_pc;
          f_gap := 3;
        elsif go then
          if op = SWAP and f_step = '0' then
            f_step := '1';
          else
            f_step := '0';
            f_valid := false;
            f_pc := (f_pc + 1) mod 4096;
            if two then f_pc := (f_pc + 1) mod 4096; end if;
            if rnd.int(100) < gap_pct then f_gap := 1 + rnd.int(3); end if;
          end if;
        elsif f_valid and f_w2 > 0 then
          f_w2 := f_w2 - 1;
        end if;
      end if;

      -- Next header
      if not f_valid and not f_wait and not reply and not sw_pending and not (hw_pending and not in_handler) then
        if f_gap > 0 then
          f_gap := f_gap - 1;
        else
          f_valid := true;
          f_w2 := 0;
          if rnd.int(100) < w2_pct then f_w2 := 1 + rnd.int(3); end if;
        end if;
      end if;

      cyc := cyc + 1;
      wait for 1 ns;
      clk <= '0';
      wait for 1 ns;
    end procedure cycle;

    ---------------------------------------------------------------------------
    -- Program text. Register fields are rd, ra, rb as encoded.
    ---------------------------------------------------------------------------
    variable ptr : loc_t := 0;

    procedure org(a : loc_t) is
    begin
      ptr := a;
    end procedure;

    procedure i1(op : natural; rd, ra, rb : idx_t := 0; idx : natural := 0) is
    begin
      rom(ptr) := slv(op, 5) & slv(rd, 3) & slv(ra, 3) & slv(rb, 3) & slv(idx, 1) & slv(0, 17);
      ptr := (ptr + 1) mod 4096;
    end procedure;

    procedure i2(op : natural; rd, ra, rb : idx_t; imm : natural) is
    begin
      i1(op, rd, ra, rb);
      rom(ptr) := x"0000" & slv(imm, 16);
      ptr := (ptr + 1) mod 4096;
    end procedure;

    procedure nops(n : natural) is
    begin
      for i in 1 to n loop i1(NOP); end loop;
    end procedure;

    procedure new_program(a : loc_t) is
    begin
      rom := (others => x"08000000");                     -- HLT everywhere else
      n_sel := 0;
      org(a);
    end procedure;

    -- Expected selects and stalls of the instruction that comes next.
    procedure expect_sel(fa, fb : std_logic_vector(1 downto 0); stalls : integer := -1; step : natural := 0) is
    begin
      sel(n_sel) := (pc => ptr, step => step, stalls => stalls, fa => fa, fb => fb, seen => false);
      n_sel := n_sel + 1;
    end procedure;

    ---------------------------------------------------------------------------
    -- Runs
    ---------------------------------------------------------------------------
    procedure start(name : string; boot : loc_t) is
    begin
      what := (others => ' ');
      what(1 to name'length) := name;
      boot_pc := boot;  cyc := 0;  rst_at := 0;  irq_at := -1;
      n_outs := 0;  n_stores := 0;  n_redirects := 0;  halted := false;
    end procedure;

    procedure run_to_halt is
    begin
      loop
        cycle;
        exit when halted;
        want(cyc < 3000, "program did not halt");
      end loop;
    end procedure;

    procedure check_state is
    begin
      for i in 0 to 7 loop
        if rf_known(i) = '1' then want_eq(d_rf(i), g_rf(i), "final R" & integer'image(i)); end if;
      end loop;
    end procedure;

    procedure check_outs(expected : list_t) is
    begin
      want(n_outs = expected'length, integer'image(n_outs) & " OUT events, expected " & integer'image(expected'length));
      for i in 0 to n_outs - 1 loop
        want_eq(outs(i), expected(expected'low + i), "OUT number " & integer'image(i));
      end loop;
    end procedure;

    -- Once without gaps, where selects and stall counts are checked, then with
    -- random header and second-word delays.
    procedure play(name : string; boot : loc_t; expected : list_t; stores, redirects : integer := -1;
                   trace : boolean := false) is
    begin
      for v in 0 to 5 loop
        gap_pct := 0;  w2_pct := 0;
        if v > 0 then gap_pct := 15 * v;  w2_pct := 100 - 15 * v; end if;
        start(name, boot);
        tracing := trace and v = 0;
        run_to_halt;
        tracing := false;
        check_outs(expected);
        check_state;
        want(stores < 0 or stores = n_stores, integer'image(n_stores) & " stores");
        want(redirects < 0 or redirects = n_redirects, integer'image(n_redirects) & " redirects");
        if v = 0 then
          for i in 0 to n_sel - 1 loop
            want(sel(i).seen, "select check at " & integer'image(sel(i).pc) & " not reached");
          end loop;
        end if;
      end loop;
      gap_pct := 0;  w2_pct := 0;
    end procedure;

    ---------------------------------------------------------------------------
    -- Directed programs
    ---------------------------------------------------------------------------
    procedure swap_programs is
    begin
      -- J2 values: 7 + 5, exchanged with 3, then added.
      new_program(16#010#);
      i2(LDM, 3, 0, 0, 7);  i2(LDM, 4, 0, 0, 5);  i2(LDM, 2, 0, 0, 3);  nops(4);
      expect_sel("00", "00", 0);          i1(ADD, 1, 3, 4);
      expect_sel("01", "00", 0);
      expect_sel("10", "00", 0, step => 1);  i1(SWAP, 1, 1, 2);
      expect_sel("10", "01", 0);          i1(ADD, 5, 1, 2);
      i1(OUTP, 0, 1);  i1(OUTP, 0, 2);  i1(OUTP, 0, 5);  i1(HLT);
      play("add swap add", 16#010#, (x"00000003", x"0000000C", x"0000000F"), 0, 0, trace => true);

      -- Equal registers, R0, and a load feeding both operands.
      new_program(16#010#);
      i2(LDM, 6, 0, 0, 9);  i1(SWAP, 6, 6, 6);  i1(OUTP, 0, 6);
      i2(LDM, 0, 0, 0, 16#11#);  i2(LDM, 7, 0, 0, 16#22#);  i1(SWAP, 0, 0, 7);
      i1(OUTP, 0, 0);  i1(OUTP, 0, 7);
      i1(PUSH, 0, 0, 0);  i1(PUSH, 0, 0, 7);  i1(POP, 1);  i1(POP, 2);
      expect_sel("00", "11", 2) ;         i1(SWAP, 1, 1, 2);
      i1(SUB, 3, 1, 2);  i1(OUTP, 0, 3);  i1(HLT);
      play("swap equal and loaded", 16#010#, (x"00000009", x"00000022", x"00000011", x"00000011"), 2, 0);
    end procedure;

    procedure forwarding_programs is
    begin
      -- Producer distances 1 to 4 on both ports, R0 as the register.
      for d in 0 to 3 loop
        new_program(16#020#);
        i2(LDM, 1, 0, 0, 16#40#);  i2(LDM, 2, 0, 0, 2);  i2(LDM, 0, 0, 0, 16#7777#);  nops(4);
        i1(ADD, 0, 1, 2);
        nops(d);
        case d is
          when 0 => expect_sel("01", "01", 0);
          when 1 => expect_sel("10", "10", 0);
          when 2 => expect_sel("11", "11", 0);
          when others => expect_sel("00", "00", 0);
        end case;
        i1(ADD, 3, 0, 0);
        i1(OUTP, 0, 3);  i1(HLT);
        play("distance " & integer'image(d + 1), 16#020#, (0 => x"00000084"));
        -- The same with a load: 2, 1, 0 stalls, then the register-file bypass.
        new_program(16#020#);
        i2(LDM, 1, 0, 0, 16#7ABC#);  i1(PUSH, 0, 0, 1);  nops(4);
        i1(POP, 0);
        nops(d);
        case d is
          when 0 => expect_sel("11", "11", 2);
          when 1 => expect_sel("11", "11", 1);
          when 2 => expect_sel("11", "11", 0);
          when others => expect_sel("00", "00", 0);
        end case;
        i1(ADD, 3, 0, 0);
        i1(OUTP, 0, 3);  i1(HLT);
        play("load distance " & integer'image(d + 1), 16#020#, (0 => x"0000F578"));
      end loop;

      -- Store base and data from different producers; load into IADD.
      new_program(16#020#);
      i2(LDM, 1, 0, 0, 16#0100#);  i2(LDM, 2, 0, 0, 16#BEEF#);
      expect_sel("10", "01", 0);   i2(STD, 0, 1, 2, 5);
      expect_sel("11", "00", 0);   i2(LDD, 3, 1, 0, 5);
      expect_sel("11", "00", 2);   i2(IADD, 4, 3, 0, 1);
      i1(OUTP, 0, 4);
      i2(LDD, 5, 1, 0, 5);  i2(LDM, 6, 0, 0, 16#0105#);
      expect_sel("10", "11", 1);   i2(STD, 0, 6, 5, 16#FFFE#);      -- address 103
      i2(LDD, 7, 1, 0, 3);  i1(OUTP, 0, 7);  i1(HLT);
      play("store load iadd", 16#020#, (x"0000BEF0", x"0000BEEF"), 2, 0);  -- LDM zero-extends

      -- Younger writer after an older load, and an older writer under a load.
      new_program(16#020#);
      i2(LDM, 1, 0, 0, 16#0200#);  i2(LDM, 2, 0, 0, 16#55#);  i2(STD, 0, 1, 2, 0);
      i2(LDD, 3, 1, 0, 0);  i1(MOV, 3, 1);
      expect_sel("10", "10", 1);   i1(ADD, 4, 3, 3);  i1(OUTP, 0, 4);
      i1(MOV, 3, 1);  i2(LDD, 3, 1, 0, 0);
      expect_sel("11", "11", 2);   i1(ADD, 4, 3, 3);  i1(OUTP, 0, 4);  i1(HLT);
      play("writer order", 16#020#, (x"00000400", x"000000AA"), 1, 0);

      -- rb field 000 behind a write to R0 must not replace an immediate, the
      -- port value or a return address.
      new_program(16#020#);
      i2(LDM, 0, 0, 0, 16#7777#);
      expect_sel("00", "00", 0);   i2(LDM, 1, 0, 0, 16#8000#);
      i2(LDM, 0, 0, 0, 16#1234#);
      expect_sel("00", "00", 0);   i1(INP, 2);
      i2(LDM, 0, 0, 0, 16#001F#);
      expect_sel("01", "00", 0);   i2(SHLR, 0, 0, 0, 4);
      i1(OUTP, 0, 1);  i1(OUTP, 0, 2);  i1(OUTP, 0, 0);
      i2(LDM, 0, 0, 0, 16#7777#);
      expect_sel("00", "00", 0);   i2(CALL, 0, 0, 0, 16#080#);
      org(16#080#);  i1(POP, 3);  i1(OUTP, 0, 3);  i1(HLT);
      in_fixed := true;
      play("r0 and fixed operands", 16#020#, (x"00008000", IN_VALUE, x"000001F0", x"00000032"), 1, 1);
      in_fixed := false;
    end procedure;

    -- Report the flags C N Z as three OUT values without changing them:
    -- 1 for set. Each taken branch clears only its own flag.
    procedure emit_flags is
      variable skip : loc_t;
    begin
      for f in 0 to 2 loop
        i2(LDM, 7, 0, 0, 1);
        skip := (ptr + 4) mod 4096;
        i2(JC - f, 0, 0, 0, skip);                        -- JC, JN, JZ
        i2(LDM, 7, 0, 0, 0);
        i1(OUTP, 0, 7);
      end loop;
    end procedure;

    function bits(cnz : std_logic_vector(2 downto 0)) return list_t is
      variable l : list_t(0 to 2) := (others => ZERO);
    begin
      for i in 0 to 2 loop l(i)(0) := cnz(2 - i); end loop;
      return l;
    end function;

    procedure flag_programs is
      type pair_t is array (0 to 1) of natural;
      type pairs_t is array (0 to 2) of pair_t;
      constant CMPS : pairs_t := ((3, 5), (5, 5), (5, 3));
      type flags_t is array (0 to 2) of std_logic_vector(2 downto 0);
      constant CMP_CNZ : flags_t := ("010", "101", "100");
      type counts_t is array (0 to 5) of natural;
      constant COUNTS : counts_t := (0, 1, 31, 32, 33, 65535);
      variable y      : word_t;
      variable cnz    : std_logic_vector(2 downto 0);
    begin
      -- B3: C means no borrow. CMP writes no register.
      for i in 0 to 2 loop
        new_program(16#100#);
        i2(LDM, 1, 0, 0, CMPS(i)(0));  i2(LDM, 2, 0, 0, CMPS(i)(1));
        i1(CMP, 1, 1, 2);
        emit_flags;
        i1(OUTP, 0, 1);  i1(HLT);
        play("cmp " & integer'image(CMPS(i)(0)) & " " & integer'image(CMPS(i)(1)), 16#100#,
             bits(CMP_CNZ(i)) & slv(CMPS(i)(0), 32));
      end loop;

      -- B4: shifts of 80000001 with both earlier carry values.
      for left in 0 to 1 loop
        for k in COUNTS'range loop
          for old in 0 to 1 loop
            y := ZERO;
            cnz := "001";
            case COUNTS(k) is
              when 0      => y := x"80000001";  cnz := to_sl(old = 1) & "10";
              when 1      => if left = 1 then y := x"00000002"; else y := x"40000000"; end if;  cnz := "100";
              when 31     => if left = 1 then y := x"80000000"; cnz := "010"; else y := x"00000001"; cnz := "000"; end if;
              when others => null;
            end case;
            new_program(16#100#);
            i2(LDM, 1, 0, 0, 1);
            -- 80000001 = (1 << 31) + 1
            i2(SHLR, 1, 1, 0, 31);  i1(INC, 1, 1);
            i2(LDM, 2, 0, 0, 0);  i2(LDM, 3, 0, 0, 1);  i1(CMP, 2, 2, 3);      -- C = 0
            if old = 1 then i1(SETC); end if;
            i2(SHRR + left, 1, 1, 0, COUNTS(k));
            emit_flags;
            i1(OUTP, 0, 1);  i1(HLT);
            play("shift " & integer'image(left) & " by " & integer'image(COUNTS(k)), 16#100#, bits(cnz) & y);
          end loop;
        end loop;
      end loop;

      -- Wrong-path flag writers and stores; each branch clears its flag once.
      new_program(16#100#);
      i2(LDM, 1, 0, 0, 5);  i2(LDM, 2, 0, 0, 5);  i2(LDM, 6, 0, 0, 1);
      i1(CMP, 1, 1, 2);
      i2(JZ, 0, 0, 0, 16#120#);  i1(INC, 6, 6);  i1(INC, 6, 6);  i1(OUTP, 0, 6);
      org(16#120#);
      i1(OUTP, 0, 6);                                     -- 1
      i2(JZ, 0, 0, 0, 16#180#);                           -- Z was cleared: not taken
      i2(LDM, 3, 0, 0, 16#300#);  i2(STD, 0, 3, 1, 0);  i1(SETC);
      i2(JC, 0, 0, 0, 16#140#);  i2(STD, 0, 3, 6, 0);  i1(OUTP, 0, 1);
      org(16#140#);
      i2(JC, 0, 0, 0, 16#180#);                           -- C was cleared: not taken
      i2(LDD, 4, 3, 0, 0);  i1(OUTP, 0, 4);               -- 5
      i2(LDM, 1, 0, 0, 3);  i1(CMP, 1, 1, 2);             -- 3 - 5: N
      i2(JZ, 0, 0, 0, 16#180#);  i1(CMP, 2, 2, 2);        -- untaken, then a writer
      i2(JN, 0, 0, 0, 16#180#);
      i2(JZ, 0, 0, 0, 16#150#);  i1(SETC);
      org(16#150#);
      i1(CMP, 1, 1, 2);  i2(JN, 0, 0, 0, 16#158#);  i1(INC, 6, 6);
      org(16#158#);
      i2(JN, 0, 0, 0, 16#180#);                           -- N was cleared: not taken
      i1(SETC);  i2(JMP, 0, 0, 0, 16#160#);  i1(CMP, 1, 1, 2);
      org(16#160#);                                       -- JMP and CALL keep C
      i2(CALL, 0, 0, 0, 16#168#);  i1(CMP, 1, 1, 2);
      org(16#168#);
      i2(JC, 0, 0, 0, 16#170#);  i1(HLT);
      org(16#170#);
      i1(OUTP, 0, 6);  i1(HLT);                           -- 1
      org(16#180#);
      i2(LDM, 7, 0, 0, 16#DEAD#);  i1(OUTP, 0, 7);  i1(HLT);
      play("branches", 16#100#, (x"00000001", x"00000005", x"00000001"), 2, 7, trace => false);
    end procedure;

    procedure redirect_programs is
    begin
      -- S4a: store in MEM, jump in EX2, SETC in EX1, valid header.
      new_program(16#200#);
      i2(LDM, 1, 0, 0, 16#310#);  i2(LDM, 2, 0, 0, 42);  i1(CMP, 1, 1, 1);  i1(NOTR, 3, 1);
      i1(ADD, 4, 3, 1);                                   -- FFFFFFFF, C = 0
      i2(STD, 0, 1, 2, 0);  i2(JMP, 0, 0, 0, 16#220#);  i1(SETC);  i1(OUTP, 0, 1);
      org(16#220#);
      i2(JC, 0, 0, 0, 16#230#);  i2(LDD, 5, 1, 0, 0);  i1(OUTP, 0, 5);  i1(HLT);
      org(16#230#);  i1(OUTP, 0, 3);  i1(HLT);
      play("S4a", 16#200#, (0 => x"0000002A"), 1, 1, trace => true);

      -- S4b: a killed load must not hold or write.
      new_program(16#200#);
      i2(LDM, 1, 0, 0, 16#77#);  i2(LDM, 6, 0, 0, 16#310#);
      i2(JMP, 0, 0, 0, 16#220#);  i2(LDD, 1, 6, 0, 0);  i1(ADD, 2, 1, 1);
      org(16#220#);
      expect_sel("00", "00", 0);  i1(ADD, 2, 1, 1);  i1(OUTP, 0, 1);  i1(OUTP, 0, 2);  i1(HLT);
      play("S4b", 16#200#, (x"00000077", x"000000EE"), 0, 1);

      -- Older WB, OUT and register write survive a younger redirect (S8, B6).
      new_program(16#200#);
      i2(LDM, 1, 0, 0, 16#99#);  i1(OUTP, 0, 1);  i1(MOV, 2, 1);  i2(JMP, 0, 0, 0, 16#220#);
      i1(OUTP, 0, 2);  i1(HLT);
      org(16#220#);  i1(OUTP, 0, 2);  i1(HLT);
      play("older survives", 16#200#, (x"00000099", x"00000099"), 0, 1);

      -- B5: CALL at FFE saves zero. RET comes back to address 0.
      new_program(16#000#);
      i1(OUTP, 0, 1);  i1(HLT);
      org(16#200#);
      i2(LDM, 1, 0, 0, 16#66#);  i2(JMP, 0, 0, 0, 16#FFE#);
      org(16#FFE#);  i2(CALL, 0, 0, 0, 16#240#);
      org(16#240#);  i1(POP, 2);  i1(OUTP, 0, 2);  i1(PUSH, 0, 0, 2);  i1(RET);
      play("call at FFE", 16#200#, (x"00000000", x"00000066"), 2, 2);

      -- Adjacent stack operations.
      new_program(16#200#);
      i2(LDM, 1, 0, 0, 1);  i2(LDM, 2, 0, 0, 2);
      i1(PUSH, 0, 0, 1);  i1(PUSH, 0, 0, 2);  i1(POP, 3);  i1(PUSH, 0, 0, 1);  i1(POP, 4);  i1(POP, 5);
      i1(OUTP, 0, 3);  i1(OUTP, 0, 4);  i1(OUTP, 0, 5);  i1(HLT);
      play("stack", 16#200#, (x"00000002", x"00000001", x"00000001"), 3, 0);

      -- S5: what follows RET is cancelled whatever it is and wherever it is.
      for v in 0 to 7 loop
        new_program(16#200#);
        i2(LDM, 1, 0, 0, 16#31#);  i1(PUSH, 0, 0, 1);  i1(CMP, 0, 0, 0);
        i2(LDM, 2, 0, 0, 0);  i2(LDM, 3, 0, 0, 1);  i1(CMP, 2, 2, 3);          -- C N Z = 0 1 0
        i2(CALL, 0, 0, 0, 16#240#);
        emit_flags;
        i1(POP, 4);  i1(OUTP, 0, 4);  i1(HLT);
        org(16#240#);
        i1(RET);
        case v is
          when 0 => i1(PUSH, 0, 0, 3);  i2(JMP, 0, 0, 0, 16#260#);
          when 1 => i2(CALL, 0, 0, 0, 16#260#);  i1(SETC);
          when 2 => i1(SETC);  i1(CMP, 3, 3, 3);
          when 3 => i1(NOP);  i1(SETC);
          when 4 => i1(POP, 1);  i1(CMP, 3, 3, 3);
          when 5 => i2(JN, 0, 0, 0, 16#260#);  i1(SETC);
          when 6 => i1(RTI);  i1(PUSH, 0, 0, 3);
          when others => i2(STD, 0, 1, 3, 0);  i1(OUTP, 0, 3);
        end case;
        i1(OUTP, 0, 3);
        org(16#260#);  i1(OUTP, 0, 3);  i1(HLT);
        play("S5 variant " & integer'image(v), 16#200#, bits("010") & x"00000031", 2);
      end loop;
    end procedure;

    -- Main program with loads, a store, a branch, CALL/RET and a SWAP. C and N
    -- are set by the first instructions and reported at the end, so an entry at
    -- any point must restore them.
    procedure interrupt_programs is
      variable ends_with : natural;
      variable entries   : natural;
    begin
      for rti_end in 1 downto 0 loop
        ends_with := RTI;
        if rti_end = 0 then ends_with := RET; end if;
        new_program(16#400#);
        i2(LDM, 1, 0, 0, 16#320#);  i2(LDM, 2, 0, 0, 7);  i2(LDM, 3, 0, 0, 9);
        i1(CMP, 2, 2, 3);  i1(SETC);                      -- C N Z = 1 1 0
        i2(STD, 0, 1, 2, 0);  i1(SWAP, 2, 2, 3);  i2(LDD, 4, 1, 0, 0);
        i2(JMP, 0, 0, 0, 16#420#);  i1(OUTP, 0, 1);
        org(16#420#);  i2(CALL, 0, 0, 0, 16#440#);
        i1(OUTP, 0, 2);  i1(OUTP, 0, 3);  i1(OUTP, 0, 4);
        emit_flags;  i1(HLT);
        org(16#440#);  i1(RET);  i1(PUSH, 0, 0, 1);  i1(CMP, 1, 1, 1);
        -- Handler: leaves C N Z = 1 0 1 and a mark in memory.
        org(16#500#);
        i1(PUSH, 0, 0, 7);  i2(LDM, 7, 0, 0, 1);  i2(LDM, 6, 0, 0, 16#330#);  i2(STD, 0, 6, 7, 0);
        i1(CMP, 7, 7, 7);  i1(POP, 7);
        i1(ends_with);  i1(SETC);
        vector_pc := 16#500#;
        if rti_end = 1 then
          for at in 2 to 60 loop
            for v in 0 to 2 loop
              entries := c_irq;
              gap_pct := 25 * v;  w2_pct := 25 * v;
              start("interrupt at " & integer'image(at), 16#400#);
              irq_at := at;
              run_to_halt;
              check_outs((x"00000009", x"00000007", x"00000007", x"00000001", x"00000001", x"00000000"));
              check_state;
              want(c_irq <= entries + 1, "entered more than once");
            end loop;
          end loop;
        else
          -- RET keeps the handler's flags.
          start("handler ends with RET", 16#400#);
          gap_pct := 0;  w2_pct := 0;
          irq_at := 28;
          entries := c_irq;
          run_to_halt;
          want(c_irq = entries + 1, "interrupt not taken");
          check_outs((x"00000009", x"00000007", x"00000007", x"00000001", x"00000000", x"00000001"));
        end if;
        gap_pct := 0;  w2_pct := 0;
      end loop;

      -- Software INT directly after a flag write, and one on a wrong path.
      new_program(16#400#);
      i2(LDM, 2, 0, 0, 5);  i2(LDM, 3, 0, 0, 6);  i1(CMP, 2, 2, 3);  i1(INT, idx => 1);
      emit_flags;
      i2(JMP, 0, 0, 0, 16#420#);  i1(INT);
      org(16#420#);  i1(HLT);
      org(16#500#);  i1(CMP, 2, 2, 2);  i1(OUTP, 0, 3);  i1(RTI);
      entries := c_sw;
      play("software interrupt", 16#400#, x"00000006" & bits("010"), 0);   -- the push is a frontend write
      want(c_sw = entries + 6, "software entries");
    end procedure;

    procedure reset_programs is
    begin
      -- S1: reset at every cycle of a busy program, then run it to the end.
      new_program(16#600#);
      i2(LDM, 1, 0, 0, 16#340#);  i2(LDM, 2, 0, 0, 16#21#);  i1(SETC);  i1(PUSH, 0, 0, 2);
      i2(STD, 0, 1, 2, 0);  i1(OUTP, 0, 2);  i2(LDD, 3, 1, 0, 0);  i1(CMP, 1, 1, 1);
      i2(JZ, 0, 0, 0, 16#620#);  i1(OUTP, 0, 1);
      org(16#620#);
      i1(SWAP, 2, 2, 1);  i2(CALL, 0, 0, 0, 16#640#);  i1(POP, 4);
      i1(OUTP, 0, 1);  i1(OUTP, 0, 3);  i1(OUTP, 0, 4);  i1(HLT);
      org(16#640#);  i1(RET);
      for at in 1 to 45 loop
        start("reset at " & integer'image(at), 16#600#);
        for i in 1 to at loop
          cycle;
          exit when halted;
        end loop;
        start("after reset", 16#600#);
        run_to_halt;
        check_outs((x"00000021", x"00000021", x"00000021", x"00000021"));
        check_state;
      end loop;
    end procedure;

    procedure opcode_programs is
      variable before_halt : natural;
    begin
      -- B1: the remaining operations and the three spares, literal results.
      new_program(16#700#);
      i1(INP, 1);                                          -- 80000001
      i1(NOTR, 2, 2);  i1(MOV, 2, 1);  i1(NOTR, 2, 2);    -- 7FFFFFFE
      i1(16#1B#, 1, 2, 2);  i1(16#1E#, 1, 2, 2);  i1(16#1F#, 1, 2, 2);  i1(NOP);
      i1(MOV, 3, 2);  i1(INC, 3, 3);  i1(OUTP, 0, 2);
      i1(ANDR, 4, 1, 2);  i1(OUTP, 0, 4);                 -- 0
      i1(SUB, 5, 1, 2);  i1(OUTP, 0, 5);                  -- 3
      i2(SHRR, 1, 1, 0, 4);  i1(OUTP, 0, 1);              -- 08000000
      i2(IADD, 6, 5, 0, 16#FFFF#);  i1(OUTP, 0, 6);       -- 2
      i1(OUTP, 0, 3);  i1(HLT);                           -- 7FFFFFFF
      in_fixed := true;
      play("other operations", 16#700#,
           (x"7FFFFFFE", x"00000000", x"00000003", x"08000000", x"00000002", x"7FFFFFFF"), 0, 0);
      in_fixed := false;

      -- B7: one isolated effect, then HLT. The halt commit needs empty, and the
      -- effect must have happened by then.
      for v in 0 to 5 loop
        new_program(16#700#);
        i2(LDM, 1, 0, 0, 16#350#);  i2(LDM, 2, 0, 0, 16#61# + v);  nops(5);
        case v is
          when 0 => i2(STD, 0, 1, 2, 0);
          when 1 => i1(OUTP, 0, 2);
          when 2 => i1(SETC);
          when 3 => i2(LDD, 3, 1, 0, 0);
          when 4 => i1(PUSH, 0, 0, 2);
          when others => i2(CALL, 0, 0, 0, 16#720#);
        end case;
        org(16#720#);  i1(HLT);
        start("drain " & integer'image(v), 16#700#);
        run_to_halt;
        check_state;
        before_halt := n_stores + n_outs;
        for i in 1 to 6 loop cycle; end loop;
        want(n_stores + n_outs = before_halt, "effect after the halt commit");
        want_bit(backend_empty, true, "backend_empty after halt");
        case v is
          when 0 | 4 | 5 => want(n_stores = 1, "store missing");
          when 1 => check_outs((0 => x"00000062"));
          when 2 => want_eq(p_ccr, "100", "flags after SETC");
          when others => want_eq(d_rf(3), x"00000061", "loaded value");
        end case;
      end loop;
    end procedure;

    ---------------------------------------------------------------------------
    -- Random code: every word is an instruction and a usable second word.
    ---------------------------------------------------------------------------
    procedure random_rom is
      constant OPS : integer_vector := (
        ADD, SUB, ANDR, CMP, CMP, NOTR, INC, INP, OUTP, MOV, SETC, SWAP, SWAP, PUSH, PUSH, POP, POP,
        IADD, LDM, LDM, SHRR, SHLR, LDD, LDD, LDD, STD, STD, STD, JZ, JN, JC, JMP, CALL, RET, RTI,
        NOP, 16#1B#, 16#1E#, 16#1F#);
      variable regs      : positive := 2 + rnd.int(7);
      variable base      : natural := rnd.int(8);
      variable op, imm   : natural;
      variable rd, ra, rb : idx_t;
    begin
      for a in rom'range loop
        op := OPS(rnd.int(OPS'length));
        if rnd.int(120) = 0 then op := INT; elsif rnd.int(80) = 0 then op := HLT; end if;
        rd := (base + rnd.int(regs)) mod 8;
        ra := (base + rnd.int(regs)) mod 8;
        rb := (base + rnd.int(regs)) mod 8;
        case op is                                         -- one register, encoded twice
          when NOTR | INC | CMP | SWAP | SHRR | SHLR => ra := rd;
          when others => null;
        end case;
        imm := rnd.int(65536);
        if rnd.int(4) = 0 then imm := rnd.int(40); end if;
        rom(a) := slv(op, 5) & slv(rd, 3) & slv(ra, 3) & slv(rb, 3) & rnd.bit1 & '0' & slv(imm, 16);
      end loop;
    end procedure;

    procedure random_suite is
      variable boot : natural;
    begin
      while c_cycles < CYCLES loop
        random_rom;
        gap_pct := rnd.int(3) * 30;
        w2_pct := rnd.int(3) * 30;
        irq_per_mille := 12 * rnd.int(3);
        vector_pc := rnd.int(4096);
        boot := rnd.int(4096);
        -- Reset clears R0-R7: the program starts by loading each register
        -- with a random 32-bit RAM word (LDD Ri, imm(Ri) while Ri is still 0).
        for i in 0 to 7 loop
          rom((boot + 2 * i) mod 4096) := slv(LDD, 5) & slv(i, 3) & slv(i, 3) & slv(i, 3) & "00" &
                                          rom((boot + 2 * i) mod 4096)(15 downto 0);
        end loop;
        start("random program", boot);
        for i in 1 to 150 + rnd.int(200) loop
          cycle;
          exit when halted;
        end loop;
        start("reset after random", 0);                    -- cancels unfinished work
        cycle;
        check_state;
      end loop;
      irq_per_mille := 0;
      for op in 0 to 31 loop
        check(c_op(op) >= 20 or op = HLT or op = INT, "opcode " & integer'image(op) & " executed " &
              integer'image(c_op(op)) & " times");
      end loop;
      check(c_br_store > 0 and c_br_flag > 0 and c_br_load > 0, "branch event not covered");
      check(c_ret_sp > 0 and c_ret_br > 0 and c_ret_flag_mem > 0 and c_ret_flag_ex2 > 0, "return event not covered");
      check(c_irq > 0 and c_sw > 0 and c_rti > 0, "interrupt event not covered");
      check(c_rst_store > 0 and c_rst_wb > 0, "reset with active writes not covered");
      check(c_read_write > 0 and c_irq_swap > 0, "S3 or S6 not covered");
      check(c_irq_br > 0 and c_irq_ret > 0 and c_sw_cancel > 0, "S7 not covered");
      check(c_bad_halt > 0, "S8 not covered");
    end procedure;

    variable counts : line;
  begin
    check(g_sync = USE_SYNC_RF and g_dsp = USE_DSP_SHIFT,
          "the register file or ALU was not elaborated with the requested generic");
    report TEST & ": PROFILE sync_rf=" & boolean'image(g_sync) & " dsp_shift=" & boolean'image(g_dsp);
    rnd.seed(SEED);

    -- Initialize the RAM and the reference through the shared port in reset.
    rst <= '1';
    for a in g_ram'range loop
      g_ram(a) := rnd.word;
      ram_we <= '1';  ram_addr <= slv(a, 12);  ram_wdata <= g_ram(a);
      wait for 1 ns;  clk <= '1';  wait for 1 ns;  clk <= '0';
    end loop;
    ram_we <= '0';

    if SUITE = "random" then
      -- Defined registers first: eight LDM through the pipeline.
      new_program(0);
      for i in 0 to 7 loop i2(LDM, i, 0, 0, 16#1111# * i); end loop;
      start("register setup", 0);
      run_to_halt;
      random_suite;
    else
      new_program(0);
      for i in 0 to 7 loop i2(LDM, i, 0, 0, 16#1111# * i); end loop;
      start("register setup", 0);
      run_to_halt;
      swap_programs;
      forwarding_programs;
      flag_programs;
      redirect_programs;
      interrupt_programs;
      reset_programs;
      opcode_programs;
      for op in 0 to 31 loop
        check(c_op(op) > 0 or op = HLT or op = INT, "opcode " & integer'image(op) & " never executed");
      end loop;
    end if;

    -- Final memory through the RAM port.
    rst <= '1';
    for a in g_ram'range loop
      ram_addr <= slv(a, 12);
      wait for 1 ns;  clk <= '1';  wait for 1 ns;  clk <= '0';
      check_equal(ram_q, g_ram(a), "final memory word " & integer'image(a));
    end loop;

    write(counts, string'("COVERAGE " & TEST & ": executed per opcode 00..1F ="));
    for op in 0 to 31 loop write(counts, " " & integer'image(c_op(op))); end loop;
    report counts.all;
    report "COVERAGE " & TEST & ": seed=" & integer'image(SEED) & " cycles=" & integer'image(c_cycles) &
           " issued=" & integer'image(c_issue) & " load_stalls=" & integer'image(c_stall) & " no_issue=" &
           integer'image(c_gap) & " hw_entries=" & integer'image(c_irq) & " sw_entries=" & integer'image(c_sw) &
           " rti_replies=" & integer'image(c_rti) & " resets=" & integer'image(c_rst);
    report "COVERAGE " & TEST & ": taken branch with MEM store=" & integer'image(c_br_store) & " EX1 flags=" &
           integer'image(c_br_flag) & " EX1 load matching ID=" & integer'image(c_br_load) &
           "; return in MEM with EX2 stack op=" & integer'image(c_ret_sp) & " EX2 jump=" & integer'image(c_ret_br) &
           " EX1 flags=" & integer'image(c_ret_flag_mem) & "; return in EX2 with EX1 flags=" &
           integer'image(c_ret_flag_ex2) & "; reset with MEM store=" & integer'image(c_rst_store) &
           " WB effect=" & integer'image(c_rst_wb) & "; load in WB with store in MEM=" &
           integer'image(c_read_write) & "; interrupt pending in SWAP step 1=" & integer'image(c_irq_swap) &
           " with a taken branch=" & integer'image(c_irq_br) & " with a return=" & integer'image(c_irq_ret) &
           "; software INT cancelled=" & integer'image(c_sw_cancel) & "; wrong-path HLT in ID=" &
           integer'image(c_bad_halt);
    tb_pass(TEST);
    wait;
  end process main;

end architecture sim;
