-------------------------------------------------------------------------------
-- cpu_backend: ID, EX1, EX2, MEM and WB of the six-stage processor
--
-- Ports and timing: docs/phases/02B/interface_contract.md and README.md.
-- The frontend owns the registered header, issue, RAM arbitration, reset boot
-- and interrupt sequencing. This entity has no hold input: EX1 to WB always
-- advance, and a cycle without issue injects an empty slot.
--
--   ID     decode, register read with WB bypass, stall and forwarding decision
--   EX1    operand select, ALU, flag write
--   EX2    branch resolution, effective address, stack pointer
--   MEM    one RAM request, registered
--   WB     RAM or ALU value to the register file, OUT
--
-- Rules that shape the code:
--   * Only control bits are cleared on a bubble, squash or reset. Data
--     registers keep stale values that no live control can use.
--   * A live return is mem_read without reg_write. It needs no bit of its own;
--     RTI keeps a separate tag so that only RTI restores the flags.
--   * Taken branch in EX2, or a return in EX2 or MEM: the EX1 instruction is
--     on the wrong path. Its flag write and its step into EX2 are cancelled.
--   * A return therefore always reaches MEM with an empty slot behind it in
--     EX2. No redirect, flag clear, SP update or RAM request can compete with
--     it there, and EX2 needs no kill gate. The contract process checks this.
--   * The frontend never raises issue together with load_stall, a redirect, a
--     return request, a PC reply or reset. issue is therefore used alone.
--   * One EX2 adder forms every RAM address: base + offset, SP for a push, SP
--     + 1 for a pop. The result replaces the low 12 bits of the ALU result in
--     MEM. ex1_imm is zero except for LDD, STD and branches, so every register
--     result passes the adder unchanged.
--   * A RAM write has no register result, so its payload bits 31:12 travel in
--     the ALU result registers. Only bits 11:0 have registers of their own.
--   * The WB value is RAM data exactly when wb_read_valid is '1'.
--
-- VHDL-93, no vendor primitives.
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;

use work.cpu_types_pkg.all;
use work.isa_pkg.all;

entity cpu_backend is
  port (
    clk             : in  std_logic;
    rst             : in  std_logic;
    in_port         : in  word_t;
    ram_q           : in  word_t;
    out_port        : out word_t;
    out_we          : out std_logic;
    -- From cpu_frontend
    id_valid        : in  std_logic;
    id_header       : in  header_t;
    id_imm          : in  imm_t;
    id_next_pc      : in  addr_t;
    swap_step       : in  std_logic;
    issue           : in  std_logic;
    fsm_push        : in  std_logic;
    restore_rti     : in  std_logic;
    wb_read_valid   : in  std_logic;
    -- To cpu_frontend
    two_word        : out std_logic;
    is_swap         : out std_logic;
    is_halt         : out std_logic;
    sw_int          : out std_logic;
    load_stall      : out std_logic;
    branch_redirect : out std_logic;
    branch_pc       : out addr_t;
    mem_read        : out std_logic;
    mem_write       : out std_logic;
    mem_addr        : out addr_t;
    mem_wdata       : out word_t;
    mem_ret         : out std_logic;
    mem_rti         : out std_logic;
    backend_empty   : out std_logic;
    sp_addr         : out addr_t
  );
end entity cpu_backend;

architecture rtl of cpu_backend is

  -- Controls that travel past EX1. All-zero is an empty slot.
  type ctrl_t is record
    live      : std_logic;   -- any issued instruction, for backend_empty
    reg_write : std_logic;
    mem_read  : std_logic;
    mem_write : std_logic;
    rti       : std_logic;
    out_en    : std_logic;
  end record;
  constant EMPTY_SLOT : ctrl_t := (others => '0');

  -- ID
  signal opcode                           : opcode_t;
  signal rd, ra, rb, id_dst               : reg_idx_t;
  signal uses_ra, uses_rb                 : std_logic;
  signal is_2word_i, is_swap_i            : std_logic;
  signal id_ctrl                          : ctrl_t;
  signal id_alu_op                        : alu_op_t;
  signal id_is_inc, id_is_imm             : std_logic;
  signal id_is_input                      : std_logic;
  signal id_en_zn, id_en_c, id_setc       : std_logic;
  signal id_jmp, id_jz, id_jn, id_jc      : std_logic;
  signal id_stack, id_is_call             : std_logic;
  signal dep_swap_step                    : std_logic;
  signal qa, qb, id_b_seed                : word_t;
  signal id_imm12                         : addr_t;
  signal fa_next, fb_next                 : std_logic_vector(1 downto 0);

  -- EX1
  signal ex1_ctrl                         : ctrl_t;
  signal ex1_alu_op                       : alu_op_t;
  signal ex1_is_inc, ex1_is_input         : std_logic;
  signal ex1_en_zn, ex1_en_c, ex1_setc    : std_logic;
  signal ex1_jmp, ex1_jz, ex1_jn, ex1_jc  : std_logic;
  signal ex1_stack                        : std_logic;
  signal ex1_fa, ex1_fb                   : std_logic_vector(1 downto 0);
  signal ex1_a, ex1_b                     : word_t;
  signal ex1_imm                          : addr_t;
  signal ex1_rd                           : reg_idx_t;
  signal a_fwd, b_fwd, alu_y              : word_t;
  signal alu_z, alu_n, alu_c, carry_hold  : std_logic;
  signal kill_ex1                         : std_logic;

  -- Flags: Z = 0, N = 1, C = 2
  signal ccr, shadow_ccr                  : std_logic_vector(2 downto 0);

  -- EX2
  signal ex2_ctrl                         : ctrl_t;
  signal ex2_jmp, ex2_jz, ex2_jn, ex2_jc  : std_logic;
  signal ex2_stack                        : std_logic;
  signal ex2_y, ex2_base                  : word_t;
  signal ex2_b_low, ex2_imm, ex2_offset   : addr_t;
  signal ex2_ea, sp                       : addr_t;
  signal ex2_rd                           : reg_idx_t;
  signal ex2_return, redirect             : std_logic;

  -- MEM. mem_y: RAM address in bits 11:0, write payload bits 31:12 above it.
  signal mem_ctrl                         : ctrl_t;
  signal mem_y                            : word_t;
  signal mem_b_low                        : addr_t;
  signal mem_rd                           : reg_idx_t;
  signal mem_return                       : std_logic;

  -- WB
  signal wb_live, wb_reg_write, wb_out_en : std_logic;
  signal wb_y, wb_data                    : word_t;
  signal wb_rd                            : reg_idx_t;
  signal rf_we                            : std_logic;

begin

  -----------------------------------------------------------------------------
  -- ID
  -----------------------------------------------------------------------------
  u_fields : entity work.instruction_fields
    port map (header => id_header, opcode => opcode, rd => rd, ra => ra, rb => rb,
              idx => open);

  u_control : entity work.Control_Unit
    port map (Opcode => opcode, SwpStep => swap_step,
              IS_2WORD => is_2word_i, Is_HLT => is_halt, Is_Cond_Br => open,
              Uses_Ra => uses_ra, Uses_Rb => uses_rb, IS_SWP => is_swap_i, SWINT => sw_int,
              ALU_Op => id_alu_op, Is_INC => id_is_inc, Is_Imm => id_is_imm,
              Is_Input => id_is_input, EN_ZN => id_en_zn, EN_C => id_en_c, SetC => id_setc,
              JMP => id_jmp, Br_JZ => id_jz, Br_JN => id_jn, Br_JC => id_jc, Is_Pop => open,
              MemRead => id_ctrl.mem_read, MemWrite => id_ctrl.mem_write,
              Is_Stack_Op => id_stack, MemDataSel => open, Is_RET => open,
              Is_RTI => id_ctrl.rti, RegWrite => id_ctrl.reg_write, WBDataSel => open,
              Out_EN => id_ctrl.out_en);

  id_ctrl.live  <= '1';
  id_is_call    <= id_jmp and id_ctrl.mem_write and id_stack;
  dep_swap_step <= is_swap_i and swap_step;

  two_word <= is_2word_i;
  is_swap  <= is_swap_i;

  rf_we <= wb_reg_write and not rst;

  u_rf : entity work.register_file
    port map (clk => clk, we => rf_we, waddr => wb_rd, wdata => wb_data,
              ra => ra, rb => rb, qa => qa, qb => qb);

  u_operands : entity work.decode_operands
    port map (rd => rd, rb => rb, qb => qb, imm16 => id_imm, next_seq_pc => id_next_pc,
              is_swp => is_swap_i, swp_step => swap_step, is_imm => id_is_imm,
              is_call => id_is_call, dst => id_dst, b_seed => id_b_seed, imm12 => id_imm12);

  u_dependency : entity work.dependency_id
    port map (ra => ra, rb => rb, uses_ra => uses_ra, uses_rb => uses_rb,
              swap_step => dep_swap_step, ex1_rd => ex1_rd, ex2_rd => ex2_rd, mem_rd => mem_rd,
              ex1_we => ex1_ctrl.reg_write, ex2_we => ex2_ctrl.reg_write,
              mem_we => mem_ctrl.reg_write, ex1_load => ex1_ctrl.mem_read,
              ex2_load => ex2_ctrl.mem_read, stall => load_stall,
              fa_next => fa_next, fb_next => fb_next);

  id_ex1 : process (clk)
  begin
    if rising_edge(clk) then
      ex1_alu_op   <= id_alu_op;
      ex1_is_inc   <= id_is_inc;
      ex1_is_input <= id_is_input;
      ex1_fa       <= fa_next;
      ex1_fb       <= fb_next;
      ex1_a        <= qa;
      ex1_b        <= id_b_seed;
      ex1_rd       <= id_dst;

      ex1_imm <= id_imm12;
      if is_2word_i = '0' or id_is_imm = '1' then
        ex1_imm <= (others => '0');
      end if;

      ex1_ctrl  <= id_ctrl;
      ex1_stack <= id_stack;
      ex1_en_zn <= id_en_zn;
      ex1_en_c  <= id_en_c;
      ex1_setc  <= id_setc;
      ex1_jmp   <= id_jmp;
      ex1_jz    <= id_jz;
      ex1_jn    <= id_jn;
      ex1_jc    <= id_jc;
      if rst = '1' or issue = '0' then
        ex1_ctrl  <= EMPTY_SLOT;
        ex1_stack <= '0';
        ex1_en_zn <= '0';
        ex1_en_c  <= '0';
        ex1_setc  <= '0';
        ex1_jmp   <= '0';
        ex1_jz    <= '0';
        ex1_jn    <= '0';
        ex1_jc    <= '0';
      end if;
    end if;
  end process id_ex1;

  -----------------------------------------------------------------------------
  -- EX1
  -----------------------------------------------------------------------------
  u_select : entity work.operand_select
    port map (a_seed => ex1_a, b_seed => ex1_b, fa => ex1_fa, fb => ex1_fb,
              ex2_alu => ex2_y, mem_alu => mem_y, wb_data => wb_data,
              a_fwd => a_fwd, b_fwd => b_fwd);

  u_alu : entity work.execute_alu
    port map (a_fwd => a_fwd, b_fwd => b_fwd, in_port => in_port, alu_op => ex1_alu_op,
              is_inc => ex1_is_inc, is_input => ex1_is_input, y => alu_y, z => alu_z,
              n => alu_n, c => alu_c, carry_hold => carry_hold);

  kill_ex1 <= redirect or ex2_return or mem_return;

  ex1_ex2 : process (clk)
  begin
    if rising_edge(clk) then
      ex2_y <= alu_y;
      if ex1_ctrl.mem_write = '1' then
        ex2_y(DATA_WIDTH-1 downto ADDR_WIDTH) <= b_fwd(DATA_WIDTH-1 downto ADDR_WIDTH);
      end if;
      ex2_b_low <= b_fwd(ADDR_WIDTH-1 downto 0);
      ex2_imm   <= ex1_imm;
      ex2_rd    <= ex1_rd;

      ex2_ctrl  <= ex1_ctrl;
      ex2_stack <= ex1_stack;
      ex2_jmp   <= ex1_jmp;
      ex2_jz    <= ex1_jz;
      ex2_jn    <= ex1_jn;
      ex2_jc    <= ex1_jc;
      if rst = '1' or kill_ex1 = '1' then
        ex2_ctrl  <= EMPTY_SLOT;
        ex2_stack <= '0';
        ex2_jmp   <= '0';
        ex2_jz    <= '0';
        ex2_jn    <= '0';
        ex2_jc    <= '0';
      end if;
    end if;
  end process ex1_ex2;

  -- Per flag: reset, RTI restore, EX1 write, EX2 clear, hold. A conditional
  -- branch clears its flag whether or not it is taken: if it is not taken the
  -- flag is already 0.
  flags : process (clk)
  begin
    if rising_edge(clk) then
      if ex2_jz = '1' then ccr(0) <= '0'; end if;
      if ex2_jn = '1' then ccr(1) <= '0'; end if;
      if ex2_jc = '1' then ccr(2) <= '0'; end if;
      if kill_ex1 = '0' then
        if ex1_en_zn = '1' then
          ccr(0) <= alu_z;
          ccr(1) <= alu_n;
        end if;
        if ex1_setc = '1' then
          ccr(2) <= '1';
        elsif ex1_en_c = '1' and carry_hold = '0' then
          ccr(2) <= alu_c;
        end if;
      end if;
      if restore_rti = '1' then
        ccr <= shadow_ccr;
      end if;
      if fsm_push = '1' then
        shadow_ccr <= ccr;
      end if;
      if rst = '1' then
        ccr        <= "000";
        shadow_ccr <= "000";
      end if;
    end if;
  end process flags;

  -----------------------------------------------------------------------------
  -- EX2
  -----------------------------------------------------------------------------
  ex2_return <= ex2_ctrl.mem_read and not ex2_ctrl.reg_write;
  redirect   <= ex2_jmp or (ex2_jz and ccr(0)) or (ex2_jn and ccr(1)) or (ex2_jc and ccr(2));

  branch_redirect <= redirect and not rst;
  branch_pc       <= ex2_imm;

  -- Selecting before the adder costs no logic: it fits in the adder's LUTs.
  ex2_base(DATA_WIDTH-1 downto ADDR_WIDTH) <= ex2_y(DATA_WIDTH-1 downto ADDR_WIDTH);
  ex2_base(ADDR_WIDTH-1 downto 0)          <= sp when ex2_stack = '1' else
                                              ex2_y(ADDR_WIDTH-1 downto 0);
  ex2_offset <= ex2_imm when ex2_stack = '0' else (0 => ex2_ctrl.mem_read, others => '0');

  u_address : entity work.effective_address
    port map (base => ex2_base, offset12 => ex2_offset, ea => ex2_ea);

  u_sp : entity work.stack_pointer
    port map (clk => clk, rst => rst, sp_en => ex2_stack, is_pop => ex2_ctrl.mem_read,
              fsm_push => fsm_push, kill_ex2 => '0',
              sp => sp, stack_addr => open);

  sp_addr <= sp;

  ex2_mem : process (clk)
  begin
    if rising_edge(clk) then
      mem_y(DATA_WIDTH-1 downto ADDR_WIDTH) <= ex2_y(DATA_WIDTH-1 downto ADDR_WIDTH);
      mem_y(ADDR_WIDTH-1 downto 0)          <= ex2_ea;
      mem_b_low <= ex2_b_low;
      mem_rd    <= ex2_rd;

      mem_ctrl <= ex2_ctrl;
      if rst = '1' then
        mem_ctrl <= EMPTY_SLOT;
      end if;
    end if;
  end process ex2_mem;

  -----------------------------------------------------------------------------
  -- MEM
  -----------------------------------------------------------------------------
  mem_return <= mem_ctrl.mem_read and not mem_ctrl.reg_write;

  mem_read  <= mem_ctrl.mem_read and not rst;
  mem_write <= mem_ctrl.mem_write and not rst;
  mem_addr  <= mem_y(ADDR_WIDTH-1 downto 0);
  mem_wdata <= mem_y(DATA_WIDTH-1 downto ADDR_WIDTH) & mem_b_low;
  mem_ret   <= mem_return and not mem_ctrl.rti and not rst;
  mem_rti   <= mem_ctrl.rti and not rst;

  mem_wb : process (clk)
  begin
    if rising_edge(clk) then
      wb_y         <= mem_y;
      wb_rd        <= mem_rd;
      wb_live      <= mem_ctrl.live;
      wb_reg_write <= mem_ctrl.reg_write;
      wb_out_en    <= mem_ctrl.out_en;
      if rst = '1' then
        wb_live      <= '0';
        wb_reg_write <= '0';
        wb_out_en    <= '0';
      end if;
    end if;
  end process mem_wb;

  -----------------------------------------------------------------------------
  -- WB
  -----------------------------------------------------------------------------
  wb_data  <= ram_q when wb_read_valid = '1' else wb_y;
  out_port <= wb_y;
  out_we   <= wb_out_en and not rst;

  backend_empty <= not (ex1_ctrl.live or ex2_ctrl.live or mem_ctrl.live or wb_live);

  -----------------------------------------------------------------------------
  -- Simulation checks of the contract and of the empty EX2 slot. No hardware.
  -----------------------------------------------------------------------------
  -- synthesis translate_off
  contract : process (clk)
    variable wb_load : std_logic := '0';   -- a live LDD or POP is in WB
  begin
    if rising_edge(clk) then
      if rst = '0' then
        assert wb_read_valid = wb_load
          report "cpu_backend: wb_read_valid does not match the load in WB" severity error;
        assert issue = '0' or id_valid = '1'
          report "cpu_backend: issue without id_valid" severity error;
        assert issue = '0' or (redirect = '0' and mem_return = '0')
          report "cpu_backend: issue during a redirect or return request" severity error;
        assert fsm_push = '0' or (issue = '0' and restore_rti = '0' and ex1_ctrl.live = '0' and
               ex2_ctrl.live = '0' and mem_ctrl.live = '0' and wb_live = '0')
          report "cpu_backend: fsm_push before the backend is empty" severity error;
        assert mem_return = '0' or (ex2_ctrl = EMPTY_SLOT and ex2_stack = '0' and redirect = '0' and
               ex2_jz = '0' and ex2_jn = '0' and ex2_jc = '0')
          report "cpu_backend: live instruction in EX2 behind a return in MEM" severity error;
        wb_load := mem_ctrl.mem_read and mem_ctrl.reg_write;
      else
        wb_load := '0';
      end if;
    end if;
  end process contract;
  -- synthesis translate_on

end architecture rtl;
