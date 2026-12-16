-- Fitting wrapper: the execute path as the CPU will use it. VHDL-93.
--
-- dependency_id -> registered selects -> operand_select -> execute_alu, with
-- the EX2, MEM and WB results fed back to the operand multiplexers and the
-- flags enabled into a CCR. This closes the register-to-register loop that an
-- isolated ALU does not show. It is a measurement harness, not CPU RTL.
library ieee;
use ieee.std_logic_1164.all;

use work.cpu_types_pkg.all;
use work.isa_pkg.all;

entity top is
  port (
    clk, rst, issue                     : in  std_logic;
    ra, rb, rd                          : in  reg_idx_t;
    uses_ra, uses_rb, swap_step         : in  std_logic;
    reg_write, load                     : in  std_logic;
    alu_op                              : in  alu_op_t;
    is_inc, is_input, en_zn, en_c       : in  std_logic;
    qa, b_operand, in_port, ram_q       : in  word_t;
    stall, wb_we                        : out std_logic;
    wb_rd                               : out reg_idx_t;
    ccr                                 : out std_logic_vector(2 downto 0);
    wb_value, payload                   : out word_t
  );
end entity top;

architecture rtl of top is
  signal in_q, a_seed, b_seed           : word_t;
  signal a_fwd, b_fwd, y                : word_t;
  signal ex2_alu, mem_alu, wb_alu, wb_i : word_t;
  signal fa, fb, fa_next, fb_next       : std_logic_vector(1 downto 0);
  signal ex1_rd, ex2_rd, mem_rd         : reg_idx_t;
  signal op_q                           : alu_op_t;
  signal inc_q, input_q, zn_q, c_q      : std_logic;
  signal ex1_we, ex2_we, mem_we         : std_logic;
  signal ex1_load, ex2_load, mem_load   : std_logic;
  signal wb_load, stall_i               : std_logic;
  signal z, n, c, carry_hold            : std_logic;
begin

  u_dependency : entity work.dependency_id
    port map (ra => ra, rb => rb, uses_ra => uses_ra, uses_rb => uses_rb, swap_step => swap_step,
              ex1_rd => ex1_rd, ex2_rd => ex2_rd, mem_rd => mem_rd, ex1_we => ex1_we,
              ex2_we => ex2_we, mem_we => mem_we, ex1_load => ex1_load, ex2_load => ex2_load,
              stall => stall_i, fa_next => fa_next, fb_next => fb_next);

  u_select : entity work.operand_select
    port map (a_seed => a_seed, b_seed => b_seed, fa => fa, fb => fb, ex2_alu => ex2_alu,
              mem_alu => mem_alu, wb_data => wb_i, a_fwd => a_fwd, b_fwd => b_fwd);

  u_alu : entity work.execute_alu
    port map (a_fwd => a_fwd, b_fwd => b_fwd, in_port => in_q, alu_op => op_q, is_inc => inc_q,
              is_input => input_q, y => y, z => z, n => n, c => c, carry_hold => carry_hold);

  wb_i     <= ram_q when wb_load = '1' else wb_alu;
  wb_value <= wb_i;
  stall    <= stall_i;

  process (clk)
  begin
    if rising_edge(clk) then
      in_q <= in_port;

      -- ID/EX1: a stalled or empty issue clears the controls only.
      a_seed <= qa;  b_seed <= b_operand;  fa <= fa_next;  fb <= fb_next;  ex1_rd <= rd;
      op_q <= alu_op;  inc_q <= is_inc;  input_q <= is_input;
      if rst = '1' or issue = '0' or stall_i = '1' then
        ex1_we <= '0';  ex1_load <= '0';  zn_q <= '0';  c_q <= '0';
      else
        ex1_we <= reg_write;  ex1_load <= load;  zn_q <= en_zn;  c_q <= en_c;
      end if;

      -- EX1/EX2, EX2/MEM, MEM/WB
      ex2_alu <= y;        ex2_rd <= ex1_rd;  ex2_we <= ex1_we;  ex2_load <= ex1_load;
      mem_alu <= ex2_alu;  mem_rd <= ex2_rd;  mem_we <= ex2_we;  mem_load <= ex2_load;
      wb_alu  <= mem_alu;  wb_rd  <= mem_rd;  wb_we  <= mem_we;  wb_load  <= mem_load;
      payload <= b_fwd;

      if zn_q = '1' then
        ccr(0) <= z;
        ccr(1) <= n;
      end if;
      if c_q = '1' and carry_hold = '0' then
        ccr(2) <= c;
      end if;

      if rst = '1' then
        ex2_we <= '0';  mem_we <= '0';  wb_we <= '0';  ccr <= "000";
      end if;
    end if;
  end process;

end architecture rtl;
