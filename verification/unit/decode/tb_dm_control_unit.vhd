-------------------------------------------------------------------------------
-- tb_dm_control_unit (VHDL-2008, simulation only)
--
-- D1b, D1c, D1d, D1e verification for rtl/decode/control_unit.vhd:
--   * Independent editable truth table transcribed directly from
--     docs/architecture/01_isa_and_control_unit.md section 3.
--   * Masks ONLY explicitly unspecified ('-') cells (ALU_Op, Is_Pop,
--     MemDataSel, WBDataSel where '-' appears in the spec table).
--   * Checks all 32 opcodes x 2 SwpStep values = 64 cases.
--   * Verifies reserved opcodes (0x1B, 0x1E, 0x1F) produce zero IS_2WORD and
--     zero side effects, and ONLY SWAP (0x0C) depends on SwpStep.
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.isa_pkg.all;
use work.tb_util_pkg.all;

entity tb_dm_control_unit is
end entity tb_dm_control_unit;

architecture sim of tb_dm_control_unit is
  signal opcode_s      : opcode_t := (others => '0');
  signal swp_step_s    : std_logic := '0';
  signal is_2word_s    : std_logic;
  signal is_hlt_s      : std_logic;
  signal is_cond_br_s  : std_logic;
  signal uses_ra_s     : std_logic;
  signal uses_rb_s     : std_logic;
  signal is_swp_s      : std_logic;
  signal swint_s       : std_logic;
  signal alu_op_s      : alu_op_t;
  signal is_inc_s      : std_logic;
  signal is_imm_s      : std_logic;
  signal is_input_s    : std_logic;
  signal en_zn_s       : std_logic;
  signal en_c_s        : std_logic;
  signal set_c_s       : std_logic;
  signal jmp_s         : std_logic;
  signal br_jz_s       : std_logic;
  signal br_jn_s       : std_logic;
  signal br_jc_s       : std_logic;
  signal is_pop_s      : std_logic;
  signal mem_read_s    : std_logic;
  signal mem_write_s   : std_logic;
  signal is_stack_op_s : std_logic;
  signal mem_data_sel_s: std_logic;
  signal is_ret_s      : std_logic;
  signal is_rti_s      : std_logic;
  signal reg_write_s   : std_logic;
  signal wb_data_sel_s : std_logic;
  signal out_en_s      : std_logic;

  -- Editable row specification. '-' denotes an explicitly unspecified cell
  -- from docs/architecture/01_isa_and_control_unit.md section 3; all other
  -- fields must match '0' or '1' strictly.
  type ctrl_row_t is record
    name       : string(1 to 6);
    is_2word   : std_logic;
    is_hlt     : std_logic;
    is_cond_br : std_logic;
    uses_ra    : std_logic;
    uses_rb    : std_logic;
    is_swp     : std_logic;
    swint      : std_logic;
    alu_op     : std_logic_vector(2 downto 0); -- "---" when unspecified
    is_inc     : std_logic;
    is_imm     : std_logic;
    is_input   : std_logic;
    en_zn      : std_logic;
    en_c       : std_logic;
    set_c      : std_logic;
    jmp        : std_logic;
    br_jz      : std_logic;
    br_jn      : std_logic;
    br_jc      : std_logic;
    sp_en      : std_logic; -- Is_Stack_Op
    is_pop     : std_logic; -- '-' when unspecified
    mem_read   : std_logic;
    mem_write  : std_logic;
    mds        : std_logic; -- '-' when unspecified
    is_ret     : std_logic;
    is_rti     : std_logic;
    reg_write  : std_logic;
    wbs        : std_logic; -- '-' when unspecified
    out_en     : std_logic;
  end record;

  type ctrl_table_t is array (0 to 31) of ctrl_row_t;

  -- Transcribed independently from docs/architecture/01_isa_and_control_unit.md
  -- section 3 (SwpStep = '0' table; SWAP-1 overrides alu_op to "110").
  -- Fields: name, 2W, HLT, CBr, Ra, Rb, SWP, SWI, ALU_Op, INC, Imm, Inp,
  --         ZN, C, SetC, JMP, JZ, JN, JC, SPEn, IsPop, MR, MW, MDS,
  --         RET, RTI, RW, WBS, Out
  constant SPEC_TABLE : ctrl_table_t := (
    16#00# => ("NOP   ", '0','0','0','0','0','0','0', "---", '0','0','0','0','0','0', '0','0','0','0', '0','-', '0','0','-', '0','0', '0','-','0'),
    16#01# => ("HLT   ", '0','1','0','0','0','0','0', "---", '0','0','0','0','0','0', '0','0','0','0', '0','-', '0','0','-', '0','0', '0','-','0'),
    16#02# => ("SETC  ", '0','0','0','0','0','0','0', "---", '0','0','0','0','0','1', '0','0','0','0', '0','-', '0','0','-', '0','0', '0','-','0'),
    16#03# => ("NOT   ", '0','0','0','1','0','0','0', "011", '0','0','0','1','0','0', '0','0','0','0', '0','-', '0','0','-', '0','0', '1','1','0'),
    16#04# => ("INC   ", '0','0','0','1','0','0','0', "000", '1','0','0','1','1','0', '0','0','0','0', '0','-', '0','0','-', '0','0', '1','1','0'),
    16#05# => ("IN    ", '0','0','0','0','0','0','0', "111", '0','0','1','0','0','0', '0','0','0','0', '0','-', '0','0','-', '0','0', '1','1','0'),
    16#06# => ("OUT   ", '0','0','0','1','0','0','0', "110", '0','0','0','0','0','0', '0','0','0','0', '0','-', '0','0','-', '0','0', '0','-','1'),
    16#07# => ("MOV   ", '0','0','0','1','0','0','0', "110", '0','0','0','0','0','0', '0','0','0','0', '0','-', '0','0','-', '0','0', '1','1','0'),
    16#08# => ("ADD   ", '0','0','0','1','1','0','0', "000", '0','0','0','1','1','0', '0','0','0','0', '0','-', '0','0','-', '0','0', '1','1','0'),
    16#09# => ("SUB   ", '0','0','0','1','1','0','0', "001", '0','0','0','1','1','0', '0','0','0','0', '0','-', '0','0','-', '0','0', '1','1','0'),
    16#0A# => ("AND   ", '0','0','0','1','1','0','0', "010", '0','0','0','1','0','0', '0','0','0','0', '0','-', '0','0','-', '0','0', '1','1','0'),
    16#0B# => ("CMP   ", '0','0','0','1','1','0','0', "001", '0','0','0','1','1','0', '0','0','0','0', '0','-', '0','0','-', '0','0', '0','-','0'),
    16#0C# => ("SWAP  ", '0','0','0','1','1','1','0', "111", '0','0','0','0','0','0', '0','0','0','0', '0','-', '0','0','-', '0','0', '1','1','0'),
    16#0D# => ("PUSH  ", '0','0','0','0','1','0','0', "---", '0','0','0','0','0','0', '0','0','0','0', '1','0', '0','1','0', '0','0', '0','-','0'),
    16#0E# => ("POP   ", '0','0','0','0','0','0','0', "---", '0','0','0','0','0','0', '0','0','0','0', '1','1', '1','0','-', '0','0', '1','0','0'),
    16#0F# => ("RET   ", '0','0','0','0','0','0','0', "---", '0','0','0','0','0','0', '0','0','0','0', '1','1', '1','0','-', '1','0', '0','-','0'),
    16#10# => ("RTI   ", '0','0','0','0','0','0','0', "---", '0','0','0','0','0','0', '0','0','0','0', '1','1', '1','0','-', '0','1', '0','-','0'),
    16#11# => ("INT   ", '0','0','0','0','0','0','1', "---", '0','0','0','0','0','0', '0','0','0','0', '0','-', '0','0','-', '0','0', '0','-','0'),
    16#12# => ("IADD  ", '1','0','0','1','0','0','0', "000", '0','1','0','1','1','0', '0','0','0','0', '0','-', '0','0','-', '0','0', '1','1','0'),
    16#13# => ("LDM   ", '1','0','0','0','0','0','0', "111", '0','1','0','0','0','0', '0','0','0','0', '0','-', '0','0','-', '0','0', '1','1','0'),
    16#14# => ("SHR   ", '1','0','0','1','0','0','0', "100", '0','1','0','1','1','0', '0','0','0','0', '0','-', '0','0','-', '0','0', '1','1','0'),
    16#15# => ("SHL   ", '1','0','0','1','0','0','0', "101", '0','1','0','1','1','0', '0','0','0','0', '0','-', '0','0','-', '0','0', '1','1','0'),
    16#16# => ("LDD   ", '1','0','0','1','0','0','0', "110", '0','0','0','0','0','0', '0','0','0','0', '0','-', '1','0','-', '0','0', '1','0','0'),
    16#17# => ("STD   ", '1','0','0','1','1','0','0', "110", '0','0','0','0','0','0', '0','0','0','0', '0','-', '0','1','0', '0','0', '0','-','0'),
    16#18# => ("JZ    ", '1','0','1','0','0','0','0', "---", '0','0','0','0','0','0', '0','1','0','0', '0','-', '0','0','-', '0','0', '0','-','0'),
    16#19# => ("JN    ", '1','0','1','0','0','0','0', "---", '0','0','0','0','0','0', '0','0','1','0', '0','-', '0','0','-', '0','0', '0','-','0'),
    16#1A# => ("JC    ", '1','0','1','0','0','0','0', "---", '0','0','0','0','0','0', '0','0','0','1', '0','-', '0','0','-', '0','0', '0','-','0'),
    16#1B# => ("RSV1B ", '0','0','0','0','0','0','0', "---", '0','0','0','0','0','0', '0','0','0','0', '0','-', '0','0','-', '0','0', '0','-','0'),
    16#1C# => ("JMP   ", '1','0','0','0','0','0','0', "---", '0','0','0','0','0','0', '1','0','0','0', '0','-', '0','0','-', '0','0', '0','-','0'),
    16#1D# => ("CALL  ", '1','0','0','0','0','0','0', "---", '0','0','0','0','0','0', '1','0','0','0', '1','0', '0','1','1', '0','0', '0','-','0'),
    16#1E# => ("RSV1E ", '0','0','0','0','0','0','0', "---", '0','0','0','0','0','0', '0','0','0','0', '0','-', '0','0','-', '0','0', '0','-','0'),
    16#1F# => ("RSV1F ", '0','0','0','0','0','0','0', "---", '0','0','0','0','0','0', '0','0','0','0', '0','-', '0','0','-', '0','0', '0','-','0')
  );

  function pack_outputs (
    v_2w, v_hlt, v_cbr, v_ra, v_rb, v_swp, v_swi : std_logic;
    v_alu : alu_op_t;
    v_inc, v_imm, v_inp, v_zn, v_c, v_setc : std_logic;
    v_jmp, v_jz, v_jn, v_jc, v_pop : std_logic;
    v_mr, v_mw, v_stk, v_mds, v_ret, v_rti : std_logic;
    v_rw, v_wbs, v_out : std_logic
  ) return std_logic_vector is
  begin
    return v_2w & v_hlt & v_cbr & v_ra & v_rb & v_swp & v_swi &
           v_alu & v_inc & v_imm & v_inp & v_zn & v_c & v_setc &
           v_jmp & v_jz & v_jn & v_jc & v_pop &
           v_mr & v_mw & v_stk & v_mds & v_ret & v_rti &
           v_rw & v_wbs & v_out;
  end function;

  procedure check_bit (actual, expected : std_logic; ctx : string) is
  begin
    if expected /= '-' then
      check(actual = expected,
            ctx & ": got " & std_logic'image(actual) &
            ", expected " & std_logic'image(expected));
    else
      -- Even for unspecified cells, output must be resolved '0' or '1' (never X/U)
      check(actual = '0' or actual = '1',
            ctx & ": unresolved value " & std_logic'image(actual));
    end if;
  end procedure;
begin
  dut : entity work.Control_Unit
    port map (
      Opcode      => opcode_s,
      SwpStep     => swp_step_s,
      IS_2WORD    => is_2word_s,
      Is_HLT      => is_hlt_s,
      Is_Cond_Br  => is_cond_br_s,
      Uses_Ra     => uses_ra_s,
      Uses_Rb     => uses_rb_s,
      IS_SWP      => is_swp_s,
      SWINT       => swint_s,
      ALU_Op      => alu_op_s,
      Is_INC      => is_inc_s,
      Is_Imm      => is_imm_s,
      Is_Input    => is_input_s,
      EN_ZN       => en_zn_s,
      EN_C        => en_c_s,
      SetC        => set_c_s,
      JMP         => jmp_s,
      Br_JZ       => br_jz_s,
      Br_JN       => br_jn_s,
      Br_JC       => br_jc_s,
      Is_Pop      => is_pop_s,
      MemRead     => mem_read_s,
      MemWrite    => mem_write_s,
      Is_Stack_Op => is_stack_op_s,
      MemDataSel  => mem_data_sel_s,
      Is_RET      => is_ret_s,
      Is_RTI      => is_rti_s,
      RegWrite    => reg_write_s,
      WBDataSel   => wb_data_sel_s,
      Out_EN      => out_en_s
    );

  main : process
    variable row      : ctrl_row_t;
    variable exp_alu  : std_logic_vector(2 downto 0);
    variable snap0    : std_logic_vector(29 downto 0);
    variable snap1    : std_logic_vector(29 downto 0);
    variable is_call  : std_logic;
    variable cases    : natural := 0;
  begin
    ---------------------------------------------------------------------------
    -- D1b: Exhaustive check of all 32 opcodes x 2 SwpStep values = 64 cases
    ---------------------------------------------------------------------------
    for op in 0 to 31 loop
      row := SPEC_TABLE(op);
      for step in 0 to 1 loop
        opcode_s <= std_logic_vector(to_unsigned(op, 5));
        if step = 0 then
          swp_step_s <= '0';
        else
          swp_step_s <= '1';
        end if;
        wait for 1 ns;

        exp_alu := row.alu_op;
        if op = 16#0C# and step = 1 then
          exp_alu := "110"; -- SWAP step 1 uses PASS_A
        end if;

        check_bit(is_2word_s,     row.is_2word,   "D1b " & row.name & " step=" & integer'image(step) & " IS_2WORD");
        check_bit(is_hlt_s,       row.is_hlt,     "D1b " & row.name & " step=" & integer'image(step) & " Is_HLT");
        check_bit(is_cond_br_s,   row.is_cond_br, "D1b " & row.name & " step=" & integer'image(step) & " Is_Cond_Br");
        check_bit(uses_ra_s,      row.uses_ra,    "D1b " & row.name & " step=" & integer'image(step) & " Uses_Ra");
        check_bit(uses_rb_s,      row.uses_rb,    "D1b " & row.name & " step=" & integer'image(step) & " Uses_Rb");
        check_bit(is_swp_s,       row.is_swp,     "D1b " & row.name & " step=" & integer'image(step) & " IS_SWP");
        check_bit(swint_s,        row.swint,      "D1b " & row.name & " step=" & integer'image(step) & " SWINT");
        if exp_alu /= "---" then
          check_equal(alu_op_s, exp_alu, "D1b " & row.name & " step=" & integer'image(step) & " ALU_Op");
        else
          check((alu_op_s(2) = '0' or alu_op_s(2) = '1') and
                (alu_op_s(1) = '0' or alu_op_s(1) = '1') and
                (alu_op_s(0) = '0' or alu_op_s(0) = '1'),
                "D1b " & row.name & " step=" & integer'image(step) & " ALU_Op resolved");
        end if;
        check_bit(is_inc_s,       row.is_inc,     "D1b " & row.name & " step=" & integer'image(step) & " Is_INC");
        check_bit(is_imm_s,       row.is_imm,     "D1b " & row.name & " step=" & integer'image(step) & " Is_Imm");
        check_bit(is_input_s,     row.is_input,   "D1b " & row.name & " step=" & integer'image(step) & " Is_Input");
        check_bit(en_zn_s,        row.en_zn,      "D1b " & row.name & " step=" & integer'image(step) & " EN_ZN");
        check_bit(en_c_s,         row.en_c,       "D1b " & row.name & " step=" & integer'image(step) & " EN_C");
        check_bit(set_c_s,        row.set_c,      "D1b " & row.name & " step=" & integer'image(step) & " SetC");
        check_bit(jmp_s,          row.jmp,        "D1b " & row.name & " step=" & integer'image(step) & " JMP");
        check_bit(br_jz_s,        row.br_jz,      "D1b " & row.name & " step=" & integer'image(step) & " Br_JZ");
        check_bit(br_jn_s,        row.br_jn,      "D1b " & row.name & " step=" & integer'image(step) & " Br_JN");
        check_bit(br_jc_s,        row.br_jc,      "D1b " & row.name & " step=" & integer'image(step) & " Br_JC");
        check_bit(is_stack_op_s,  row.sp_en,      "D1b " & row.name & " step=" & integer'image(step) & " Is_Stack_Op");
        check_bit(is_pop_s,       row.is_pop,     "D1b " & row.name & " step=" & integer'image(step) & " Is_Pop");
        check_bit(mem_read_s,     row.mem_read,   "D1b " & row.name & " step=" & integer'image(step) & " MemRead");
        check_bit(mem_write_s,    row.mem_write,  "D1b " & row.name & " step=" & integer'image(step) & " MemWrite");
        check_bit(mem_data_sel_s, row.mds,        "D1b " & row.name & " step=" & integer'image(step) & " MemDataSel");
        check_bit(is_ret_s,       row.is_ret,     "D1b " & row.name & " step=" & integer'image(step) & " Is_RET");
        check_bit(is_rti_s,       row.is_rti,     "D1b " & row.name & " step=" & integer'image(step) & " Is_RTI");
        check_bit(reg_write_s,    row.reg_write,  "D1b " & row.name & " step=" & integer'image(step) & " RegWrite");
        check_bit(wb_data_sel_s,  row.wbs,        "D1b " & row.name & " step=" & integer'image(step) & " WBDataSel");
        check_bit(out_en_s,       row.out_en,     "D1b " & row.name & " step=" & integer'image(step) & " Out_EN");

        -- Verify derived is_call = JMP AND MemWrite AND Is_Stack_Op is '1' iff CALL (0x1D)
        is_call := jmp_s and mem_write_s and is_stack_op_s;
        if op = 16#1D# then
          check(is_call = '1', "D1d CALL derived is_call must be '1'");
        else
          check(is_call = '0', "D1d non-CALL " & row.name & " derived is_call must be '0'");
        end if;

        if step = 0 then
          snap0 := pack_outputs(is_2word_s, is_hlt_s, is_cond_br_s, uses_ra_s, uses_rb_s, is_swp_s, swint_s,
                                alu_op_s, is_inc_s, is_imm_s, is_input_s, en_zn_s, en_c_s, set_c_s,
                                jmp_s, br_jz_s, br_jn_s, br_jc_s, is_pop_s,
                                mem_read_s, mem_write_s, is_stack_op_s, mem_data_sel_s, is_ret_s, is_rti_s,
                                reg_write_s, wb_data_sel_s, out_en_s);
        else
          snap1 := pack_outputs(is_2word_s, is_hlt_s, is_cond_br_s, uses_ra_s, uses_rb_s, is_swp_s, swint_s,
                                alu_op_s, is_inc_s, is_imm_s, is_input_s, en_zn_s, en_c_s, set_c_s,
                                jmp_s, br_jz_s, br_jn_s, br_jc_s, is_pop_s,
                                mem_read_s, mem_write_s, is_stack_op_s, mem_data_sel_s, is_ret_s, is_rti_s,
                                reg_write_s, wb_data_sel_s, out_en_s);
          -- Only SWAP (0x0C) may depend on SwpStep
          if op = 16#0C# then
            check(snap0 /= snap1, "D1b/D1e SWAP outputs must differ between SwpStep 0 and 1");
          else
            check_equal(snap1, snap0, "D1b " & row.name & " must be invariant to SwpStep");
          end if;
        end if;
        cases := cases + 1;
      end loop;
    end loop;

    ---------------------------------------------------------------------------
    -- D1c focused checks: IN, LDD, STD, OUT
    ---------------------------------------------------------------------------
    opcode_s <= OPC_IN; swp_step_s <= '0'; wait for 1 ns;
    check_equal(alu_op_s, ALU_PASS_B, "D1c IN ALU_Op=PASS_B");
    check(is_input_s = '1' and reg_write_s = '1' and wb_data_sel_s = '1' and out_en_s = '0',
          "D1c IN control summary");

    opcode_s <= OPC_LDD; swp_step_s <= '0'; wait for 1 ns;
    check_equal(alu_op_s, ALU_PASS_A, "D1c LDD ALU_Op=PASS_A");
    check(is_2word_s = '1' and is_imm_s = '0' and mem_read_s = '1' and reg_write_s = '1' and wb_data_sel_s = '0',
          "D1c LDD control summary");

    opcode_s <= OPC_STD; swp_step_s <= '0'; wait for 1 ns;
    check_equal(alu_op_s, ALU_PASS_A, "D1c STD ALU_Op=PASS_A");
    check(is_2word_s = '1' and is_imm_s = '0' and uses_ra_s = '1' and uses_rb_s = '1' and
          mem_write_s = '1' and mem_data_sel_s = '0' and reg_write_s = '0',
          "D1c STD control summary");

    opcode_s <= OPC_OUT; swp_step_s <= '0'; wait for 1 ns;
    check_equal(alu_op_s, ALU_PASS_A, "D1c OUT ALU_Op=PASS_A");
    check(uses_ra_s = '1' and out_en_s = '1' and reg_write_s = '0' and mem_read_s = '0' and
          mem_write_s = '0' and en_zn_s = '0' and en_c_s = '0',
          "D1c OUT enables only WB output");

    ---------------------------------------------------------------------------
    -- D1d focused checks: INT, CALL, RET, RTI
    ---------------------------------------------------------------------------
    opcode_s <= OPC_INT; swp_step_s <= '0'; wait for 1 ns;
    check(swint_s = '1' and is_stack_op_s = '0' and mem_read_s = '0' and mem_write_s = '0' and
          jmp_s = '0' and is_ret_s = '0' and is_rti_s = '0' and reg_write_s = '0',
          "D1d INT requests FSM only");

    opcode_s <= OPC_CALL; swp_step_s <= '0'; wait for 1 ns;
    check(is_2word_s = '1' and jmp_s = '1' and is_stack_op_s = '1' and is_pop_s = '0' and
          mem_write_s = '1' and mem_data_sel_s = '1' and mem_read_s = '0' and reg_write_s = '0',
          "D1d CALL jumps and pushes");

    opcode_s <= OPC_RET; swp_step_s <= '0'; wait for 1 ns;
    check(is_stack_op_s = '1' and is_pop_s = '1' and mem_read_s = '1' and
          is_ret_s = '1' and is_rti_s = '0' and reg_write_s = '0',
          "D1d RET pops with distinct Is_RET tag");

    opcode_s <= OPC_RTI; swp_step_s <= '0'; wait for 1 ns;
    check(is_stack_op_s = '1' and is_pop_s = '1' and mem_read_s = '1' and
          is_ret_s = '0' and is_rti_s = '1' and reg_write_s = '0',
          "D1d RTI pops with distinct Is_RTI tag");

    ---------------------------------------------------------------------------
    -- D1e focused checks: SWAP Step 0 and Step 1
    ---------------------------------------------------------------------------
    opcode_s <= OPC_SWAP; swp_step_s <= '0'; wait for 1 ns;
    check_equal(alu_op_s, ALU_PASS_B, "D1e SWAP step 0 PASS_B");
    check(is_swp_s = '1' and uses_ra_s = '1' and uses_rb_s = '1' and
          reg_write_s = '1' and wb_data_sel_s = '1' and en_zn_s = '0' and en_c_s = '0' and set_c_s = '0',
          "D1e SWAP step 0 control");

    opcode_s <= OPC_SWAP; swp_step_s <= '1'; wait for 1 ns;
    check_equal(alu_op_s, ALU_PASS_A, "D1e SWAP step 1 PASS_A");
    check(is_swp_s = '1' and uses_ra_s = '1' and uses_rb_s = '1' and
          reg_write_s = '1' and wb_data_sel_s = '1' and en_zn_s = '0' and en_c_s = '0' and set_c_s = '0',
          "D1e SWAP step 1 control");

    report "tb_dm_control_unit: verified " & integer'image(cases) &
           " opcode x SwpStep cases + D1c/D1d/D1e assertions" severity note;
    tb_pass("tb_dm_control_unit");
    wait;
  end process main;
end architecture sim;
