-------------------------------------------------------------------------------
-- cpu_frontend
--
-- Phase 2B frontend: instruction fetch, 15-bit IF/ID register, address
-- tracking, SWAP/2-word issue sequencer, unified RAM arbitration with 2-bit
-- reply owner, and reset/interrupt/halt sequencing.
--
-- Contracts:
--   * docs/phases/02B/interface_contract.md
--   * docs/phases/02B/README.md
--   * docs/phases/02B/antigravity.md
--   * docs/architecture/00_decisions_and_spec_lock.md .. 04_memory_arbiter_and_interrupts.md
--   * docs/decisions/architecture_updates.md (A04, A06, A07, A08)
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
-- Written in portable synthesizable VHDL-93 (no vendor primitives, no extra
-- RAM output register, no assembly latch, no combinational loop with backend).
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.cpu_types_pkg.all;
use work.isa_pkg.all;

entity cpu_frontend is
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
    sp_addr         : in  addr_t
  );
end entity cpu_frontend;

architecture rtl of cpu_frontend is

  -- 2-bit registered reply owner tag for the previous cycle's RAM request
  subtype mem_owner_t is std_logic_vector(1 downto 0);
  constant OWNER_NONE      : mem_owner_t := "00";
  constant OWNER_FETCH     : mem_owner_t := "01";
  constant OWNER_WB_DATA   : mem_owner_t := "10";
  constant OWNER_PC_TARGET : mem_owner_t := "11";

  -- 2-bit sequencer state (PC reply wait is unified with OWNER_PC_TARGET)
  subtype fsm_state_t is std_logic_vector(1 downto 0);
  constant ST_RUN      : fsm_state_t := "00";
  constant ST_VEC_READ : fsm_state_t := "01";
  constant ST_HALTED   : fsm_state_t := "10";

  -- Latched vector selector: vector address = "0000000000" & vec_sel_r
  --   "00" = M[0] (Reset), "01" = M[1] (HWINT), "10" = M[2] (INT 0), "11" = M[3] (INT 1)
  constant VEC_RST : std_logic_vector(1 downto 0) := "00";
  constant VEC_HW  : std_logic_vector(1 downto 0) := "01";

  constant ADDR_ONE   : unsigned(ADDR_WIDTH-1 downto 0) := to_unsigned(1, ADDR_WIDTH);
  constant PC_PAD     : std_logic_vector(DATA_WIDTH-ADDR_WIDTH-1 downto 0) := (others => '0');
  constant VEC_PAD    : std_logic_vector(ADDR_WIDTH-3 downto 0) := (others => '0');

  -- Registered state (52 FFs total)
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

  -- Combinational control & arbitration signals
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
  signal fetch_addr_s     : unsigned(ADDR_WIDTH-1 downto 0);
  signal fetch_addr_p1_s  : unsigned(ADDR_WIDTH-1 downto 0);

  signal mem_owner_next_s   : mem_owner_t;
  signal rti_pending_next_s : std_logic;

begin

  -----------------------------------------------------------------------------
  -- Qualified status and peer classification
  -----------------------------------------------------------------------------
  pc_reply_s       <= '1' when (rst = '0' and mem_owner_r = OWNER_PC_TARGET) else '0';
  mem_req_s        <= mem_read or mem_write;
  mem_return_req_s <= mem_read and (mem_ret or mem_rti);

  -- Active HW interrupt request (provisional A04: non-nested while in_isr_r='1')
  hw_req_s <= (hw_pending_r or hwint) and (not in_isr_r);

  -- Frontend ignores peer classification when id_valid_r = '0'
  id_two_word_s <= id_valid_r and two_word;
  id_is_swap_s  <= id_valid_r and is_swap;
  id_is_halt_s  <= id_valid_r and is_halt;
  id_sw_int_s   <= id_valid_r and sw_int;
  id_ld_stall_s <= id_valid_r and load_stall;
  id_ordinary_s <= id_valid_r and (not is_halt) and (not sw_int);

  -- 1-word ordinary instruction held in IF/ID (stalled or SWAP step 0)
  id_hold_1w_s  <= id_ordinary_s and (not id_two_word_s) and
                   (id_ld_stall_s or (id_is_swap_s and (not swap_step_r)));

  -----------------------------------------------------------------------------
  -- Issue and interrupt push authorization (mutually exclusive by id_valid_r)
  -----------------------------------------------------------------------------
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

  -- HW pushes once latched, drained, no pending SW rollback, and no unconsumed fetch reply
  push_hw_s  <= push_common_s and hw_pending_r and (not sw_pending_r)
                when mem_owner_r /= OWNER_FETCH else '0';
  -- SW pushes only if HW is not requesting up to and including the push edge
  push_sw_s  <= push_common_s and sw_pending_r and (not hw_pending_r) and (not hwint);
  fsm_push_s <= push_hw_s or push_sw_s;

  -----------------------------------------------------------------------------
  -- Fetch address & grant logic
  -----------------------------------------------------------------------------
  -- An admitted 2-word ordinary header must still fetch Word 2 during HW drain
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

  -- Replay P+1 (id_pc_p1_r) when a 2-word header needs Word 2 or a 1-word header stays in ID
  use_id_pc_p1_s  <= fetch_need_w2_s or id_hold_1w_s;
  fetch_addr_s    <= id_pc_p1_r when use_id_pc_p1_s = '1' else fetch_pc_r;
  fetch_addr_p1_s <= fetch_addr_s + ADDR_ONE;

  -----------------------------------------------------------------------------
  -- Unified RAM arbitration (Priority: RST > FSM VEC > FSM PUSH > MEM > FETCH > Default PC)
  -----------------------------------------------------------------------------
  arb_proc : process (rst, fsm_state_r, vec_sel_r, fsm_push_s, sp_addr, fetch_pc_r,
                      mem_read, mem_write, mem_addr, mem_wdata, mem_ret, mem_rti,
                      fetch_want_s, fetch_addr_s)
  begin
    -- Flush-safe default: address = PC, no write, owner = NONE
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

  -----------------------------------------------------------------------------
  -- External and peer outputs
  -----------------------------------------------------------------------------
  halted        <= '1' when (rst = '0' and fsm_state_r = ST_HALTED) else '0';
  id_valid      <= id_valid_r;
  id_header     <= id_header_r;
  swap_step     <= swap_step_r;
  issue         <= issue_s;
  fsm_push      <= fsm_push_s;
  restore_rti   <= '1' when (pc_reply_s = '1' and rti_pending_r = '1') else '0';
  wb_read_valid <= '1' when (rst = '0' and mem_owner_r = OWNER_WB_DATA) else '0';

  id_imm <= ram_q(WORD_IMM_HI downto WORD_IMM_LO)
            when (issue_s = '1' and id_two_word_s = '1')
            else (others => '0');

  -- 1-word -> P+1 (id_pc_p1_r); 2-word -> P+2 (fetch_pc_r on issue, fetch_addr_p1_s otherwise)
  id_next_pc <= std_logic_vector(fetch_pc_r)      when (id_two_word_s = '1' and issue_s = '1') else
                std_logic_vector(fetch_addr_p1_s) when id_two_word_s = '1' else
                std_logic_vector(id_pc_p1_r);

  -----------------------------------------------------------------------------
  -- Sequential state update
  -----------------------------------------------------------------------------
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
        id_pc_p1_r    <= (others => '0');
        fetch_pc_r    <= (others => '0');
        swap_step_r   <= '0';
        hw_pending_r  <= '0';
        sw_pending_r  <= '0';
        sw_idx_r      <= '0';
        in_isr_r      <= '0';
      else
        case fsm_state_r is
          when ST_HALTED =>
            -- Committed halt waits for reset (provisional collision policy)
            mem_owner_r   <= OWNER_NONE;
            rti_pending_r <= '0';
            id_valid_r    <= '0';
            swap_step_r   <= '0';

          when ST_VEC_READ =>
            -- Vector address placed on RAM this cycle; consume reply next cycle
            mem_owner_r   <= OWNER_PC_TARGET;
            rti_pending_r <= '0';
            fsm_state_r   <= ST_RUN;
            id_valid_r    <= '0';
            swap_step_r   <= '0';
            if hwint = '1' then
              hw_pending_r <= '1';
            end if;

          when others =>
            -- ST_RUN: update RAM reply owner & RTI tag unconditionally
            mem_owner_r   <= mem_owner_next_s;
            rti_pending_r <= rti_pending_next_s;

            -- Latch/clear external HW interrupt request
            if push_hw_s = '1' then
              hw_pending_r <= '0';
            elsif hwint = '1' then
              hw_pending_r <= '1';
            end if;

            -- Priority-ordered control updates
            if pc_reply_s = '1' then
              -- Reset/interrupt vector reply or RET/RTI return reply
              fetch_pc_r   <= unsigned(ram_q(ADDR_WIDTH-1 downto 0));
              id_valid_r   <= '0';
              swap_step_r  <= '0';
              sw_pending_r <= '0';
              if rti_pending_r = '1' then
                in_isr_r <= '0';
              end if;

            elsif mem_return_req_s = '1' then
              -- Older MEM RET/RTI flushes younger front work and waits for PC reply
              id_valid_r   <= '0';
              swap_step_r  <= '0';
              sw_pending_r <= '0';

            elsif branch_redirect = '1' then
              -- Surviving EX2 redirect saves target even when older MEM occupies port
              fetch_pc_r   <= unsigned(branch_pc);
              id_valid_r   <= '0';
              swap_step_r  <= '0';
              sw_pending_r <= '0';

            elsif fsm_push_s = '1' then
              -- Commit interrupt entry (push resume PC this edge, read vector next)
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
              -- Draining for consumed SW INT (fetch_pc_r holds P+1)
              if hw_req_s = '1' then
                -- HW preempts before SW commits: revert resume PC to P
                sw_pending_r <= '0';
                fetch_pc_r   <= fetch_pc_r - ADDR_ONE;
              end if;

            elsif id_is_halt_s = '1' then
              -- Parked HLT at P (id_pc_p1_r holds P+1)
              if hw_req_s = '1' then
                -- Provisional policy: pending HW before commit resumes at HLT
                id_valid_r  <= '0';
                swap_step_r <= '0';
                fetch_pc_r  <= id_pc_p1_r - ADDR_ONE;
              elsif backend_empty = '1' and mem_req_s = '0' then
                fsm_state_r <= ST_HALTED;
                id_valid_r  <= '0';
                swap_step_r <= '0';
              end if;

            elsif id_sw_int_s = '1' then
              -- Live SW INT at P (id_pc_p1_r holds P+1)
              id_valid_r  <= '0';
              swap_step_r <= '0';
              if hw_req_s = '1' then
                sw_pending_r <= '0';
                fetch_pc_r   <= id_pc_p1_r - ADDR_ONE;
              else
                sw_pending_r <= '1';
                sw_idx_r     <= id_header_r(HDR_IDX_BIT);
                fetch_pc_r   <= id_pc_p1_r;
              end if;

            elsif id_ordinary_s = '1' and id_two_word_s = '1' then
              -- 2-word ordinary instruction in IF/ID
              swap_step_r <= '0';
              if issue_s = '1' then
                -- Matching Word 2 consumed with header; next sequential PC is fetch_pc_r (P+2)
                id_valid_r <= '0';
                if fetch_grant_s = '1' then
                  fetch_pc_r <= fetch_addr_p1_s;
                end if;
              else
                -- Hold header and fetch/retry Word 2 at id_pc_p1_r (P+1)
                if fetch_grant_s = '1' then
                  fetch_pc_r <= fetch_addr_p1_s;
                else
                  fetch_pc_r <= id_pc_p1_r;
                end if;
              end if;

            elsif id_hold_1w_s = '1' then
              -- 1-word ordinary instruction held in IF/ID (load stall or SWAP step 0)
              if issue_s = '1' then
                swap_step_r <= '1';
              end if;
              if fetch_grant_s = '1' then
                fetch_pc_r <= fetch_addr_p1_s;
              else
                fetch_pc_r <= id_pc_p1_r;
              end if;

            elsif id_ordinary_s = '1' then
              -- 1-word ordinary instruction retiring from IF/ID this cycle
              swap_step_r <= '0';
              if hw_req_s = '1' then
                -- Stop admitting fresh headers; next unexecuted PC is P+1
                id_valid_r <= '0';
                fetch_pc_r <= id_pc_p1_r;
              elsif mem_owner_r = OWNER_FETCH then
                -- Seamless 1-issue/cycle replacement using lookahead reply
                id_valid_r  <= '1';
                id_header_r <= ram_q(WORD_HEADER_HI downto WORD_HEADER_LO);
                id_pc_p1_r  <= fetch_pc_r;
                if fetch_grant_s = '1' then
                  fetch_pc_r <= fetch_addr_p1_s;
                end if;
              else
                id_valid_r <= '0';
                if fetch_grant_s = '1' then
                  fetch_pc_r <= fetch_addr_p1_s;
                end if;
              end if;

            else
              -- IF/ID empty (id_valid_r = '0')
              swap_step_r <= '0';
              if hw_req_s = '1' then
                id_valid_r <= '0';
                if mem_owner_r = OWNER_FETCH then
                  -- Discard unadmitted arriving header and roll resume PC back by 1
                  fetch_pc_r <= fetch_pc_r - ADDR_ONE;
                end if;
              elsif mem_owner_r = OWNER_FETCH then
                id_valid_r  <= '1';
                id_header_r <= ram_q(WORD_HEADER_HI downto WORD_HEADER_LO);
                id_pc_p1_r  <= fetch_pc_r;
                if fetch_grant_s = '1' then
                  fetch_pc_r <= fetch_addr_p1_s;
                end if;
              else
                id_valid_r <= '0';
                if fetch_grant_s = '1' then
                  fetch_pc_r <= fetch_addr_p1_s;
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
