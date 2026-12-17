-------------------------------------------------------------------------------
-- backend_top: fit wrapper for cpu_backend (experiment only)
--
-- Every input comes from a register and every output ends in one, so nothing is
-- optimized away and all paths are register to register. The header register
-- holds without issue, as the frontend's does. The unified RAM is not included:
-- ram_q is a register here. The wrapper's own registers are part of the count
-- and are the same for every candidate.
--
-- The two data outputs share one XORed register. With a register of its own,
-- mem_wdata would form a three-stage chain with the EX2 and MEM payload
-- registers, and Quartus would move that chain into a shift-register RAM. The
-- CPU has no third stage there, so the result would be misleading.
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;

use work.cpu_types_pkg.all;
use work.isa_pkg.all;

entity top is
  port (
    clk      : in  std_logic;
    d_word   : in  word_t;
    d_q      : in  word_t;
    d_header : in  header_t;
    d_imm    : in  imm_t;
    d_pc     : in  addr_t;
    d_ctl    : in  std_logic_vector(6 downto 0);
    q_data   : out word_t;
    q_addr   : out addr_t;
    q_branch : out addr_t;
    q_sp     : out addr_t;
    q_ctl    : out std_logic_vector(11 downto 0)
  );
end entity top;

architecture rtl of top is
  signal in_port, ram_q, out_port, mem_wdata : word_t;
  signal header                              : header_t;
  signal imm                                 : imm_t;
  signal next_pc, mem_addr, branch_pc, sp    : addr_t;
  signal ctl                                 : std_logic_vector(6 downto 0);
  signal res                                 : std_logic_vector(11 downto 0);
begin
  process (clk)
  begin
    if rising_edge(clk) then
      in_port  <= d_word;
      ram_q    <= d_q;
      imm      <= d_imm;
      next_pc  <= d_pc;
      ctl      <= d_ctl;
      if ctl(3) = '1' then
        header <= d_header;
      end if;
      q_data   <= out_port xor mem_wdata;
      q_addr   <= mem_addr;
      q_branch <= branch_pc;
      q_sp     <= sp;
      q_ctl    <= res;
    end if;
  end process;

  dut : entity work.cpu_backend
    port map (
      clk => clk, rst => ctl(0), in_port => in_port, ram_q => ram_q, out_port => out_port,
      out_we => res(0), id_valid => ctl(1), id_header => header, id_imm => imm,
      id_next_pc => next_pc, swap_step => ctl(2), issue => ctl(3), fsm_push => ctl(4),
      restore_rti => ctl(5), wb_read_valid => ctl(6), two_word => res(1), is_swap => res(2),
      is_halt => res(3), sw_int => res(4), load_stall => res(5), branch_redirect => res(6),
      branch_pc => branch_pc, mem_read => res(7), mem_write => res(8), mem_addr => mem_addr,
      mem_wdata => mem_wdata, mem_ret => res(9), mem_rti => res(10), backend_empty => res(11),
      sp_addr => sp);
end architecture rtl;
