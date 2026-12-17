-------------------------------------------------------------------------------
-- cpu_frontend (Candidate 2: Single 12-bit PC Register — Eliminates id_pc_p1_r)
--
-- Proves that id_pc_p1_r (12 FFs) is mathematically derivable from fetch_pc_r
-- and mem_owner_r whenever id_valid_r = '1':
--   * mem_owner_r = OWNER_FETCH  => fetch_pc_r = P + 2, so P + 1 = fetch_pc_r - 1
--   * mem_owner_r /= OWNER_FETCH => fetch_pc_r = P + 1, so P + 2 = fetch_pc_r + 1
--
-- Reduces internal state from 52 FFs to 40 FFs (-12 FFs). Compared directly
-- against baseline and Candidate 1 under identical Quartus 25.1std conditions.
--
-- Written in portable synthesizable VHDL-93.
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
  constant ADDR_ONE   : unsigned(ADDR_WIDTH-1 downto 0) := to_unsigned(1, ADDR_WIDTH);
  constant ADDR_TWO   : unsigned(ADDR_WIDTH-1 downto 0) := to_unsigned(2, ADDR_WIDTH);
  constant PC_PAD     : std_logic_vector(DATA_WIDTH-ADDR_WIDTH-1 downto 0) := (others => '0');
  constant VEC_PAD    : std_logic_vector(ADDR_WIDTH-3 downto 0) := (others => '0');

  -- Registered state: 40 FFs total (no id_pc_p1_r!)
  signal fetch_pc_r    : unsigned(ADDR_WIDTH-1 downto 0) := (others => '0');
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

  signal owner_is_fetch_s : std_logic;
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
  signal replay_p1_s      : std_logic;

  -- Derived PC offsets directly from single fetch_pc_r
  signal pc_plus1_s       : unsigned(ADDR_WIDTH-1 downto 0);
  signal pc_minus1_s      : unsigned(ADDR_WIDTH-1 downto 0);
  signal pc_minus2_s      : unsigned(ADDR_WIDTH-1 downto 0);
  signal id_p1_s          : unsigned(ADDR_WIDTH-1 downto 0);
  signal id_p0_s          : unsigned(ADDR_WIDTH-1 downto 0);
  signal fetch_addr_s     : unsigned(ADDR_WIDTH-1 downto 0);

  signal mem_owner_next_s   : mem_owner_t;
  signal rti_pending_next_s : std_logic;

begin

  owner_is_fetch_s <= '1' when mem_owner_r = OWNER_FETCH else '0';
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
                       and (id_two_word_s = '0' or owner_is_fetch_s = '1'))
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

  push_hw_s  <= push_common_s and hw_pending_r and (not sw_pending_r) and (not owner_is_fetch_s);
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

  fetch_grant_s <= fetch_want_s and (not mem_req_s);
  replay_p1_s   <= fetch_need_w2_s or id_hold_1w_s;

  pc_plus1_s  <= fetch_pc_r + ADDR_ONE;
  pc_minus1_s <= fetch_pc_r - ADDR_ONE;
  pc_minus2_s <= fetch_pc_r - ADDR_TWO;

  -- Reconstructed P+1 and P for held IF/ID header
  id_p1_s      <= pc_minus1_s when owner_is_fetch_s = '1' else fetch_pc_r;
  id_p0_s      <= pc_minus2_s when owner_is_fetch_s = '1' else pc_minus1_s;
  fetch_addr_s <= id_p1_s     when replay_p1_s = '1'      else fetch_pc_r;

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

  id_imm <= ram_q(WORD_IMM_HI downto WORD_IMM_LO)
            when (issue_s = '1' and id_two_word_s = '1')
            else (others => '0');

  -- 1-word -> P+1 (id_p1_s); 2-word -> P+2 (fetch_pc_r if owner=FETCH else pc_plus1_s)
  id_next_pc <= std_logic_vector(fetch_pc_r) when (id_two_word_s = '1' and owner_is_fetch_s = '1') else
                std_logic_vector(pc_plus1_s) when id_two_word_s = '1' else
                std_logic_vector(id_p1_s);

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
                fetch_pc_r   <= pc_minus1_s;
              end if;

            elsif id_is_halt_s = '1' then
              if hw_req_s = '1' then
                id_valid_r  <= '0';
                swap_step_r <= '0';
                fetch_pc_r  <= id_p0_s;
              elsif backend_empty = '1' and mem_req_s = '0' then
                fsm_state_r <= ST_HALTED;
                id_valid_r  <= '0';
                swap_step_r <= '0';
              else
                -- Keep fetch_pc_r aligned to P+1 once lookahead reply is discarded
                fetch_pc_r  <= id_p1_s;
              end if;

            elsif id_sw_int_s = '1' then
              id_valid_r  <= '0';
              swap_step_r <= '0';
              if hw_req_s = '1' then
                sw_pending_r <= '0';
                fetch_pc_r   <= id_p0_s;
              else
                sw_pending_r <= '1';
                sw_idx_r     <= id_header_r(HDR_IDX_BIT);
                fetch_pc_r   <= id_p1_s;
              end if;

            elsif id_ordinary_s = '1' and id_two_word_s = '1' then
              swap_step_r <= '0';
              if issue_s = '1' then
                id_valid_r <= '0';
                if fetch_grant_s = '1' then
                  fetch_pc_r <= pc_plus1_s;
                end if;
              else
                if fetch_grant_s = '1' then
                  -- If owner=FETCH, we re-fetched P+1 = fetch_pc_r-1, so next is P+2 = fetch_pc_r (unchanged!)
                  -- If owner/=FETCH, we fetched P+1 = fetch_pc_r, so next is P+2 = pc_plus1_s!
                  if owner_is_fetch_s = '0' then
                    fetch_pc_r <= pc_plus1_s;
                  end if;
                else
                  fetch_pc_r <= id_p1_s;
                end if;
              end if;

            elsif id_hold_1w_s = '1' then
              if issue_s = '1' then
                swap_step_r <= '1';
              end if;
              if fetch_grant_s = '1' then
                if owner_is_fetch_s = '0' then
                  fetch_pc_r <= pc_plus1_s;
                end if;
              else
                fetch_pc_r <= id_p1_s;
              end if;

            elsif id_ordinary_s = '1' then
              swap_step_r <= '0';
              if hw_req_s = '1' then
                id_valid_r <= '0';
                fetch_pc_r <= id_p1_s;
              elsif owner_is_fetch_s = '1' then
                id_valid_r  <= '1';
                id_header_r <= ram_q(WORD_HEADER_HI downto WORD_HEADER_LO);
                if fetch_grant_s = '1' then
                  fetch_pc_r <= pc_plus1_s;
                end if;
              else
                id_valid_r <= '0';
                if fetch_grant_s = '1' then
                  fetch_pc_r <= pc_plus1_s;
                end if;
              end if;

            else
              swap_step_r <= '0';
              if hw_req_s = '1' then
                id_valid_r <= '0';
                if owner_is_fetch_s = '1' then
                  fetch_pc_r <= pc_minus1_s;
                end if;
              elsif owner_is_fetch_s = '1' then
                id_valid_r  <= '1';
                id_header_r <= ram_q(WORD_HEADER_HI downto WORD_HEADER_LO);
                if fetch_grant_s = '1' then
                  fetch_pc_r <= pc_plus1_s;
                end if;
              else
                id_valid_r <= '0';
                if fetch_grant_s = '1' then
                  fetch_pc_r <= pc_plus1_s;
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
