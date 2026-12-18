-------------------------------------------------------------------------------
-- cpu_frontend
--
-- Phase 2B production frontend: instruction fetch, 15-bit IF/ID register,
-- address tracking, SWAP/2-word issue sequencer, unified RAM arbitration with
-- 2-bit reply owner, and reset/interrupt/halt sequencing.
--
-- Selected area-optimized RTL (Quartus 25.1std Cyclone V 5CSEMA5F31C6):
--   * Consolidates all +1/-1 address adjustments into a single shared 12-bit
--     add/sub unit (pc_step_s), reducing standalone frontend area by 14 ALMs
--     (-10.2% wrapper / -14.6% entity ALMs) at identical 52 synthesized FFs.
--   * Omits redundant synchronous reset muxing on data-only registers
--     (id_pc_p1_r, sw_idx_r) qualified by id_valid_r / sw_pending_r.
--
-- Address pointer definitions:
--   * fetch_pc_r (12b) : Next sequential word address to request from RAM;
--                        also holds the exact resume PC when drained for an
--                        interrupt (or P+1 while sw_pending_r = '1').
--   * id_pc_p1_r (12b) : P + 1 (mod 4096) for the instruction header currently
--                        held in id_header_r (address P). Supplies 1-word
--                        id_next_pc, Word 2 / stalled-lookahead replay address,
--                        and P = id_pc_p1_r - 1 on HW preemption of HLT/INT.
--
-- Dynamic prediction (ENABLE_DYNAMIC_PREDICTOR = true, docs/phases/02D):
--   * Only JZ, JN and JC (0x18..0x1A) are predicted, never 0x1B.
--   * The lookup uses P mod 8 = id_pc_p1_r - 1 and happens in the cycle in
--     which Word 2 issues. Its target T is ram_q(11:0) in that same cycle.
--   * A taken prediction is accepted only together with issue. The fetch of
--     that cycle then asks for T instead of P+2. If it is granted, fetch_pc_r
--     becomes T+1 through the shared adder, otherwise it holds T, and the
--     normal retry asks for T in a later cycle. id_next_pc stays P+2.
--   * id_pred tells the backend which decision issued with the branch. The
--     backend trains the table through bp_upd_* when the branch resolves.
--   * With the generic false (default) the table, its lookup and the target
--     steering are not elaborated and id_pred is '0'.
--
-- Contracts:
--   * docs/phases/02D/interface.md
--   * docs/phases/02B/interface_contract.md
--   * docs/phases/02B/README.md
--   * docs/phases/02B/antigravity.md
--   * docs/decisions/architecture_updates.md (A04, A06, A07, A08)
--
-- Written in portable synthesizable VHDL-93 (no vendor primitives, no extra
-- RAM output register, no assembly latch, no combinational loop with backend).
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.cpu_types_pkg.all;
use work.isa_pkg.all;

entity cpu_frontend is
  generic (
    ENABLE_DYNAMIC_PREDICTOR : boolean := false
  );
  port (
    clk             : in  std_logic;
    rst             : in  std_logic;
    hwint           : in  std_logic;
    ram_q           : in  word_t;
    ram_addr        : out addr_t;
    ram_we          : out std_logic;
    ram_wdata       : out word_t;
    halted          : out std_logic;
    id_valid        : out std_logic;
    id_header       : out header_t;
    id_imm          : out imm_t;
    id_next_pc      : out addr_t;
    swap_step       : out std_logic;
    issue           : out std_logic;
    fsm_push        : out std_logic;
    restore_rti     : out std_logic;
    wb_read_valid   : out std_logic;
    two_word        : in  std_logic;
    is_swap         : in  std_logic;
    is_halt         : in  std_logic;
    sw_int          : in  std_logic;
    load_stall      : in  std_logic;
    branch_redirect : in  std_logic;
    branch_pc       : in  addr_t;
    mem_read        : in  std_logic;
    mem_write       : in  std_logic;
    mem_addr        : in  addr_t;
    mem_wdata       : in  word_t;
    mem_ret         : in  std_logic;
    mem_rti         : in  std_logic;
    backend_empty   : in  std_logic;
    sp_addr         : in  addr_t;
    -- Dynamic prediction only. Defaults keep older instantiations valid.
    id_pred         : out std_logic;
    bp_upd_en       : in  std_logic := '0';
    bp_upd_idx      : in  std_logic_vector(2 downto 0) := "000";
    bp_upd_taken    : in  std_logic := '0'
  );
end entity cpu_frontend;

architecture rtl of cpu_frontend is

  subtype mem_owner_t is std_logic_vector(1 downto 0);
  constant OWNER_NONE      : mem_owner_t := "00";
  constant OWNER_FETCH     : mem_owner_t := "01";
  constant OWNER_WB_DATA   : mem_owner_t := "10";
  constant OWNER_PC_TARGET : mem_owner_t := "11";

  subtype fsm_state_t is std_logic_vector(1 downto 0);
  constant ST_RUN      : fsm_state_t := "00";
  constant ST_VEC_READ : fsm_state_t := "01";
  constant ST_HALTED   : fsm_state_t := "10";

  constant VEC_RST    : std_logic_vector(1 downto 0) := "00";
  constant VEC_HW     : std_logic_vector(1 downto 0) := "01";
  constant DELTA_INC  : unsigned(ADDR_WIDTH-1 downto 0) := to_unsigned(1, ADDR_WIDTH);
  constant DELTA_DEC  : unsigned(ADDR_WIDTH-1 downto 0) := (others => '1');
  constant PC_PAD     : std_logic_vector(DATA_WIDTH-ADDR_WIDTH-1 downto 0) := (others => '0');
  constant VEC_PAD    : std_logic_vector(ADDR_WIDTH-3 downto 0) := (others => '0');

  signal fetch_pc_r    : unsigned(ADDR_WIDTH-1 downto 0) := (others => '0');
  signal id_pc_p1_r    : unsigned(ADDR_WIDTH-1 downto 0) := (others => '0');
  signal id_header_r   : header_t := (others => '0');
  signal id_valid_r    : std_logic := '0';
  signal swap_step_r   : std_logic := '0';
  signal mem_owner_r   : mem_owner_t := OWNER_NONE;
  signal rti_pending_r : std_logic := '0';
  signal fsm_state_r   : fsm_state_t := ST_VEC_READ;
  signal vec_sel_r     : std_logic_vector(1 downto 0) := VEC_RST;
  signal hw_pending_r  : std_logic := '0';
  signal sw_pending_r  : std_logic := '0';
  signal sw_idx_r      : std_logic := '0';
  signal in_isr_r      : std_logic := '0';

  signal pc_reply_s       : std_logic;
  signal mem_req_s        : std_logic;
  signal mem_return_req_s : std_logic;
  signal hw_req_s         : std_logic;

  signal id_two_word_s    : std_logic;
  signal id_is_swap_s     : std_logic;
  signal id_is_halt_s     : std_logic;
  signal id_sw_int_s      : std_logic;
  signal id_ld_stall_s    : std_logic;
  signal id_ordinary_s    : std_logic;
  signal id_hold_1w_s     : std_logic;

  signal issue_s          : std_logic;
  signal push_common_s    : std_logic;
  signal push_hw_s        : std_logic;
  signal push_sw_s        : std_logic;
  signal fsm_push_s       : std_logic;

  signal fetch_need_w2_s  : std_logic;
  signal fetch_want_s     : std_logic;
  signal fetch_grant_s    : std_logic;
  signal use_id_pc_p1_s   : std_logic;

  -- Single shared 12-bit add/sub (+1 for fetch/id_next_pc, -1 for HW rollback)
  signal do_sub_s         : std_logic;
  signal add_use_id_s     : std_logic;
  signal add_base_s       : unsigned(ADDR_WIDTH-1 downto 0);
  signal add_delta_s      : unsigned(ADDR_WIDTH-1 downto 0);
  signal pc_step_s        : unsigned(ADDR_WIDTH-1 downto 0);
  signal fetch_addr_s     : unsigned(ADDR_WIDTH-1 downto 0);

  signal mem_owner_next_s   : mem_owner_t;
  signal rti_pending_next_s : std_logic;

  -- Dynamic prediction. Constant '0' when the generic is false.
  signal pred_take_s        : std_logic;   -- issue of a branch predicted taken
  signal pred_target_s      : unsigned(ADDR_WIDTH-1 downto 0);

begin

  pc_reply_s       <= '1' when (rst = '0' and mem_owner_r = OWNER_PC_TARGET) else '0';
  mem_req_s        <= mem_read or mem_write;
  mem_return_req_s <= mem_read and (mem_ret or mem_rti);
  hw_req_s         <= (hw_pending_r or hwint) and (not in_isr_r);

  id_two_word_s <= id_valid_r and two_word;
  id_is_swap_s  <= id_valid_r and is_swap;
  id_is_halt_s  <= id_valid_r and is_halt;
  id_sw_int_s   <= id_valid_r and sw_int;
  id_ld_stall_s <= id_valid_r and load_stall;
  id_ordinary_s <= id_valid_r and (not is_halt) and (not sw_int);
  id_hold_1w_s  <= id_ordinary_s and (not id_two_word_s) and
                   (id_ld_stall_s or (id_is_swap_s and (not swap_step_r)));

  issue_s <= '1' when (rst = '0'
                       and fsm_state_r = ST_RUN
                       and pc_reply_s = '0'
                       and mem_return_req_s = '0'
                       and branch_redirect = '0'
                       and id_ordinary_s = '1'
                       and id_ld_stall_s = '0'
                       and (id_two_word_s = '0' or mem_owner_r = OWNER_FETCH))
             else '0';

  push_common_s <= '1' when (rst = '0'
                             and fsm_state_r = ST_RUN
                             and pc_reply_s = '0'
                             and mem_req_s = '0'
                             and branch_redirect = '0'
                             and backend_empty = '1'
                             and id_valid_r = '0'
                             and in_isr_r = '0')
                   else '0';

  push_hw_s  <= push_common_s and hw_pending_r and (not sw_pending_r)
                when mem_owner_r /= OWNER_FETCH else '0';
  push_sw_s  <= push_common_s and sw_pending_r and (not hw_pending_r) and (not hwint);
  fsm_push_s <= push_hw_s or push_sw_s;

  fetch_need_w2_s <= id_ordinary_s and id_two_word_s and (not issue_s);

  fetch_want_s <= '1' when (rst = '0'
                            and fsm_state_r = ST_RUN
                            and pc_reply_s = '0'
                            and mem_return_req_s = '0'
                            and branch_redirect = '0'
                            and sw_pending_r = '0'
                            and (fetch_need_w2_s = '1'
                                 or (hw_req_s = '0'
                                     and id_is_halt_s = '0'
                                     and id_sw_int_s = '0')))
                  else '0';

  fetch_grant_s  <= fetch_want_s and (not mem_req_s);
  use_id_pc_p1_s <= fetch_need_w2_s or id_hold_1w_s;
  fetch_addr_s   <= pred_target_s when pred_take_s = '1' else
                    id_pc_p1_r    when use_id_pc_p1_s = '1' else
                    fetch_pc_r;

  -- Mutually exclusive -1 rollback cases (never coincide with fetch_grant or 2-word id_next_pc)
  do_sub_s <= '1' when (hw_req_s = '1'
                        and (sw_pending_r = '1'
                             or id_is_halt_s = '1'
                             or id_sw_int_s = '1'
                             or (id_valid_r = '0' and mem_owner_r = OWNER_FETCH)))
              else '0';

  add_use_id_s <= id_is_halt_s or id_sw_int_s when do_sub_s = '1' else use_id_pc_p1_s;
  add_base_s   <= pred_target_s when pred_take_s = '1' else
                  id_pc_p1_r    when add_use_id_s = '1' else
                  fetch_pc_r;
  add_delta_s  <= DELTA_DEC when do_sub_s = '1' else DELTA_INC;
  pc_step_s    <= add_base_s + add_delta_s;

  arb_proc : process (rst, fsm_state_r, vec_sel_r, fsm_push_s, sp_addr, fetch_pc_r,
                      mem_read, mem_write, mem_addr, mem_wdata, mem_ret, mem_rti,
                      fetch_want_s, fetch_addr_s)
  begin
    ram_addr           <= std_logic_vector(fetch_pc_r);
    ram_we             <= '0';
    ram_wdata          <= (others => '0');
    mem_owner_next_s   <= OWNER_NONE;
    rti_pending_next_s <= '0';

    if rst = '1' then
      ram_addr <= (others => '0');
    elsif fsm_state_r = ST_VEC_READ then
      ram_addr         <= VEC_PAD & vec_sel_r;
      mem_owner_next_s <= OWNER_PC_TARGET;
    elsif fsm_push_s = '1' then
      ram_addr  <= sp_addr;
      ram_we    <= '1';
      ram_wdata <= PC_PAD & std_logic_vector(fetch_pc_r);
    elsif mem_write = '1' then
      ram_addr  <= mem_addr;
      ram_we    <= '1';
      ram_wdata <= mem_wdata;
    elsif mem_read = '1' then
      ram_addr <= mem_addr;
      if mem_ret = '1' or mem_rti = '1' then
        mem_owner_next_s   <= OWNER_PC_TARGET;
        rti_pending_next_s <= mem_rti;
      else
        mem_owner_next_s <= OWNER_WB_DATA;
      end if;
    elsif fetch_want_s = '1' then
      ram_addr         <= std_logic_vector(fetch_addr_s);
      mem_owner_next_s <= OWNER_FETCH;
    end if;
  end process arb_proc;

  halted        <= '1' when (rst = '0' and fsm_state_r = ST_HALTED) else '0';
  id_valid      <= id_valid_r;
  id_header     <= id_header_r;
  swap_step     <= swap_step_r;
  issue         <= issue_s;
  fsm_push      <= fsm_push_s;
  restore_rti   <= '1' when (pc_reply_s = '1' and rti_pending_r = '1') else '0';
  wb_read_valid <= '1' when (rst = '0' and mem_owner_r = OWNER_WB_DATA) else '0';

  -----------------------------------------------------------------------------
  -- Dynamic prediction. The table is read for the header in ID with the
  -- address id_pc_p1_r - 1. pred_take_s needs issue_s, which already implies
  -- a two-word header, a valid Word 2 on ram_q and no older redirect, return
  -- or reset, so a younger prediction can never override them.
  -----------------------------------------------------------------------------
  g_static : if not ENABLE_DYNAMIC_PREDICTOR generate
    pred_take_s   <= '0';
    pred_target_s <= (others => '0');
    id_pred       <= '0';
  end generate g_static;

  g_dynamic : if ENABLE_DYNAMIC_PREDICTOR generate
    signal id_cond_s  : std_logic;
    signal lookup_idx : unsigned(2 downto 0);
    signal lookup_tk  : std_logic;
    signal opcode_s   : opcode_t;
  begin
    opcode_s   <= id_header_r(HDR_OPCODE_HI downto HDR_OPCODE_LO);
    id_cond_s  <= '1' when opcode_s = OPC_JZ or opcode_s = OPC_JN or opcode_s = OPC_JC else '0';
    lookup_idx <= id_pc_p1_r(2 downto 0) - 1;

    u_bp : entity work.branch_predictor
      port map (clk => clk, rst => rst,
                rd_idx => std_logic_vector(lookup_idx), rd_taken => lookup_tk,
                upd_en => bp_upd_en, upd_idx => bp_upd_idx, upd_taken => bp_upd_taken);

    pred_take_s   <= issue_s and id_cond_s and lookup_tk;
    pred_target_s <= unsigned(ram_q(ADDR_WIDTH-1 downto 0));
    id_pred       <= pred_take_s;
  end generate g_dynamic;

  id_imm <= ram_q(WORD_IMM_HI downto WORD_IMM_LO)
            when (issue_s = '1' and id_two_word_s = '1')
            else (others => '0');

  id_next_pc <= std_logic_vector(fetch_pc_r) when (id_two_word_s = '1' and issue_s = '1') else
                std_logic_vector(pc_step_s)  when id_two_word_s = '1' else
                std_logic_vector(id_pc_p1_r);

  seq_proc : process (clk)
  begin
    if rising_edge(clk) then
      if rst = '1' then
        fsm_state_r   <= ST_VEC_READ;
        vec_sel_r     <= VEC_RST;
        mem_owner_r   <= OWNER_NONE;
        rti_pending_r <= '0';
        id_valid_r    <= '0';
        id_header_r   <= (others => '0');
        fetch_pc_r    <= (others => '0');
        swap_step_r   <= '0';
        hw_pending_r  <= '0';
        sw_pending_r  <= '0';
        in_isr_r      <= '0';
      else
        case fsm_state_r is
          when ST_HALTED =>
            mem_owner_r   <= OWNER_NONE;
            rti_pending_r <= '0';
            id_valid_r    <= '0';
            swap_step_r   <= '0';

          when ST_VEC_READ =>
            mem_owner_r   <= OWNER_PC_TARGET;
            rti_pending_r <= '0';
            fsm_state_r   <= ST_RUN;
            id_valid_r    <= '0';
            swap_step_r   <= '0';
            if hwint = '1' then
              hw_pending_r <= '1';
            end if;

          when others =>
            mem_owner_r   <= mem_owner_next_s;
            rti_pending_r <= rti_pending_next_s;

            if push_hw_s = '1' then
              hw_pending_r <= '0';
            elsif hwint = '1' then
              hw_pending_r <= '1';
            end if;

            if pc_reply_s = '1' then
              fetch_pc_r   <= unsigned(ram_q(ADDR_WIDTH-1 downto 0));
              id_valid_r   <= '0';
              swap_step_r  <= '0';
              sw_pending_r <= '0';
              if rti_pending_r = '1' then
                in_isr_r <= '0';
              end if;

            elsif mem_return_req_s = '1' then
              id_valid_r   <= '0';
              swap_step_r  <= '0';
              sw_pending_r <= '0';

            elsif branch_redirect = '1' then
              fetch_pc_r   <= unsigned(branch_pc);
              id_valid_r   <= '0';
              swap_step_r  <= '0';
              sw_pending_r <= '0';

            elsif fsm_push_s = '1' then
              fsm_state_r  <= ST_VEC_READ;
              in_isr_r     <= '1';
              id_valid_r   <= '0';
              swap_step_r  <= '0';
              sw_pending_r <= '0';
              if push_hw_s = '1' then
                vec_sel_r <= VEC_HW;
              else
                vec_sel_r <= '1' & sw_idx_r;
              end if;

            elsif sw_pending_r = '1' then
              if hw_req_s = '1' then
                sw_pending_r <= '0';
                fetch_pc_r   <= pc_step_s;
              end if;

            elsif id_is_halt_s = '1' then
              if hw_req_s = '1' then
                id_valid_r  <= '0';
                swap_step_r <= '0';
                fetch_pc_r  <= pc_step_s;
              elsif backend_empty = '1' and mem_req_s = '0' then
                fsm_state_r <= ST_HALTED;
                id_valid_r  <= '0';
                swap_step_r <= '0';
              end if;

            elsif id_sw_int_s = '1' then
              id_valid_r  <= '0';
              swap_step_r <= '0';
              if hw_req_s = '1' then
                sw_pending_r <= '0';
                fetch_pc_r   <= pc_step_s;
              else
                sw_pending_r <= '1';
                sw_idx_r     <= id_header_r(HDR_IDX_BIT);
                fetch_pc_r   <= id_pc_p1_r;
              end if;

            elsif id_ordinary_s = '1' and id_two_word_s = '1' then
              swap_step_r <= '0';
              if issue_s = '1' then
                id_valid_r <= '0';
                if fetch_grant_s = '1' then
                  fetch_pc_r <= pc_step_s;            -- P+3, or T+1 if predicted taken
                elsif pred_take_s = '1' then
                  fetch_pc_r <= pred_target_s;        -- T waits for the port
                end if;
              else
                if fetch_grant_s = '1' then
                  fetch_pc_r <= pc_step_s;
                else
                  fetch_pc_r <= id_pc_p1_r;
                end if;
              end if;

            elsif id_hold_1w_s = '1' then
              if issue_s = '1' then
                swap_step_r <= '1';
              end if;
              if fetch_grant_s = '1' then
                fetch_pc_r <= pc_step_s;
              else
                fetch_pc_r <= id_pc_p1_r;
              end if;

            elsif id_ordinary_s = '1' then
              swap_step_r <= '0';
              if hw_req_s = '1' then
                id_valid_r <= '0';
                fetch_pc_r <= id_pc_p1_r;
              elsif mem_owner_r = OWNER_FETCH then
                id_valid_r  <= '1';
                id_header_r <= ram_q(WORD_HEADER_HI downto WORD_HEADER_LO);
                id_pc_p1_r  <= fetch_pc_r;
                if fetch_grant_s = '1' then
                  fetch_pc_r <= pc_step_s;
                end if;
              else
                id_valid_r <= '0';
                if fetch_grant_s = '1' then
                  fetch_pc_r <= pc_step_s;
                end if;
              end if;

            else
              swap_step_r <= '0';
              if hw_req_s = '1' then
                id_valid_r <= '0';
                if mem_owner_r = OWNER_FETCH then
                  fetch_pc_r <= pc_step_s;
                end if;
              elsif mem_owner_r = OWNER_FETCH then
                id_valid_r  <= '1';
                id_header_r <= ram_q(WORD_HEADER_HI downto WORD_HEADER_LO);
                id_pc_p1_r  <= fetch_pc_r;
                if fetch_grant_s = '1' then
                  fetch_pc_r <= pc_step_s;
                end if;
              else
                id_valid_r <= '0';
                if fetch_grant_s = '1' then
                  fetch_pc_r <= pc_step_s;
                end if;
              end if;
            end if;
        end case;
      end if;
    end if;
  end process seq_proc;

  -- synthesis translate_off
  contract_assert_proc : process (clk)
  begin
    if rising_edge(clk) then
      if rst = '0' then
        assert not (mem_read = '1' and mem_write = '1')
          report "cpu_frontend: contract violation - mem_read and mem_write both asserted"
          severity error;
        assert not (mem_ret = '1' and mem_rti = '1')
          report "cpu_frontend: contract violation - mem_ret and mem_rti both asserted"
          severity error;
      end if;
    end if;
  end process contract_assert_proc;
  -- synthesis translate_on

end architecture rtl;
