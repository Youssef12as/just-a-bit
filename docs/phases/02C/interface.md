# Shared integration contract

Use the first VHDL block verbatim as the starting point. Claude owns rtl/top/processor.vhd. Antigravity extracts a temporary copy under build/ only until the actual file exists. Never compile both. From repo root in PowerShell run

```powershell
New-Item -ItemType Directory -Force build | Out-Null
((Get-Content docs/phases/02C/interface.md -Raw) -split '~~~vhdl')[-1].Split('~')[0] | Set-Content build/processor.vhd -Encoding ascii
```

~~~vhdl
library ieee;
use ieee.std_logic_1164.all;
use work.cpu_types_pkg.all;
use work.isa_pkg.all;
entity cpu_system is
  generic (SIM_LOAD : boolean := false);
  port (
    clk, rst, hwint : in std_logic;
    in_port : in word_t;
    out_port : out word_t;
    preload : in std_logic;
    pa : in addr_t;
    pd : in word_t
  );
end entity;
architecture rtl of cpu_system is
  signal ma : addr_t;
  signal md : word_t;
  signal mw : std_logic;
  signal raw_out : word_t;
  signal ram_q : word_t;
  signal ram_addr : addr_t;
  signal ram_we : std_logic;
  signal ram_wdata : word_t;
  signal halted : std_logic;
  signal id_valid : std_logic;
  signal id_header : header_t;
  signal id_imm : imm_t;
  signal id_next_pc : addr_t;
  signal swap_step : std_logic;
  signal issue : std_logic;
  signal fsm_push : std_logic;
  signal restore_rti : std_logic;
  signal wb_read_valid : std_logic;
  signal two_word : std_logic;
  signal is_swap : std_logic;
  signal is_halt : std_logic;
  signal sw_int : std_logic;
  signal load_stall : std_logic;
  signal branch_redirect : std_logic;
  signal branch_pc : addr_t;
  signal mem_read : std_logic;
  signal mem_write : std_logic;
  signal mem_addr : addr_t;
  signal mem_wdata : word_t;
  signal mem_ret : std_logic;
  signal mem_rti : std_logic;
  signal backend_empty : std_logic;
  signal sp_addr : addr_t;
  signal out_we : std_logic;
begin
  cpu_frontend_i:entity work.cpu_frontend port map(
    clk => clk,
    rst => rst,
    hwint => hwint,
    ram_q => ram_q,
    ram_addr => ram_addr,
    ram_we => ram_we,
    ram_wdata => ram_wdata,
    halted => halted,
    id_valid => id_valid,
    id_header => id_header,
    id_imm => id_imm,
    id_next_pc => id_next_pc,
    swap_step => swap_step,
    issue => issue,
    fsm_push => fsm_push,
    restore_rti => restore_rti,
    wb_read_valid => wb_read_valid,
    two_word => two_word,
    is_swap => is_swap,
    is_halt => is_halt,
    sw_int => sw_int,
    load_stall => load_stall,
    branch_redirect => branch_redirect,
    branch_pc => branch_pc,
    mem_read => mem_read,
    mem_write => mem_write,
    mem_addr => mem_addr,
    mem_wdata => mem_wdata,
    mem_ret => mem_ret,
    mem_rti => mem_rti,
    backend_empty => backend_empty,
    sp_addr => sp_addr);
  cpu_backend_i:entity work.cpu_backend port map(
    clk => clk,
    rst => rst,
    in_port => in_port,
    ram_q => ram_q,
    out_port => raw_out,
    out_we => out_we,
    id_valid => id_valid,
    id_header => id_header,
    id_imm => id_imm,
    id_next_pc => id_next_pc,
    swap_step => swap_step,
    issue => issue,
    fsm_push => fsm_push,
    restore_rti => restore_rti,
    wb_read_valid => wb_read_valid,
    two_word => two_word,
    is_swap => is_swap,
    is_halt => is_halt,
    sw_int => sw_int,
    load_stall => load_stall,
    branch_redirect => branch_redirect,
    branch_pc => branch_pc,
    mem_read => mem_read,
    mem_write => mem_write,
    mem_addr => mem_addr,
    mem_wdata => mem_wdata,
    mem_ret => mem_ret,
    mem_rti => mem_rti,
    backend_empty => backend_empty,
    sp_addr => sp_addr);

  ma <= pa when SIM_LOAD and preload='1' else ram_addr;
  md <= pd when SIM_LOAD and preload='1' else ram_wdata;
  mw <= '1' when SIM_LOAD and preload='1' else ram_we;
  u_ram : entity work.unified_ram
    port map(clk => clk, we => mw, addr => ma, wdata => md, q => ram_q);

  process(clk)
  begin
    if rising_edge(clk) then
      if rst='1' then
        out_port <= (others => '0');
      elsif out_we='1' then
        out_port <= raw_out;
      end if;
    end if;
  end process;
end architecture;

library ieee;
use ieee.std_logic_1164.all;
use work.cpu_types_pkg.all;
use work.isa_pkg.all;
entity processor is
  port (
    clk, rst, hwint : in std_logic;
    in_port : in word_t;
    out_port : out word_t
  );
end entity;
architecture rtl of processor is
begin
  u_system : entity work.cpu_system
    generic map(SIM_LOAD => false)
    port map(clk => clk, rst => rst, hwint => hwint, in_port => in_port,
             out_port => out_port, preload => '0',
             pa => (others => '0'), pd => (others => '0'));
end architecture;
~~~

## Boundary rules

- Compile in the order of verification/unit/backend/tests.tcl through cpu_backend, then cpu_frontend and processor.vhd. Use VHDL-93 for RTL. Use VHDL-2008 for benches.
- Fit processor. Test cpu_system with SIM_LOAD true. Use instance dut in the bench. During rising-edge preload hold rst high, hwint low and write all 4096 words. Drop preload before releasing reset. A later warm reset does not reload memory. No file I/O or debug ports in production. Check that loader logic disappears in the fit.
- Frontend alone controls RAM after preload. The single synchronous output serves both consumers without an extra register. Keep real port contention. Never drive issue, flags or WB from the bench.
- raw_out is transient WB data. Sample out_we and raw_out before the active edge. Check visible out_port after settling and throughout idle, stall and halt. Repeated equal writes still count twice. Synchronous OUT reset to zero is a team default pending TA clarification. No new pipeline stage.
- Probe dut.cpu_backend_i.{rf_we,wb_rd,wb_data,ccr,u_rf.regs}, dut.cpu_frontend_i.fetch_pc_r and dut.{sp_addr,halted,issue,ram_we,ram_addr,ram_wdata,fsm_push,restore_rti}. Use Tcl for private RF array types. Label PC as the fetch pointer, not the retiring PC. Show SP and PC zero extended for display only. Flags are C,N,Z from bits 2,1,0. No fourth defined flag. R0 writable. Do not assume cleared GPRs.
- Test a short program on processor itself too, e.g. via ModelSim RAM deposit in reset. Compare visible output against the loader run. Report any inaccessible hierarchy. Avoid changing production ports for simulation.
## Reference check at 55c0fa3

The reviewer compiled both entities and simulated cpu_system with SIM_LOAD enabled on ModelSim Intel FPGA Starter 2020.1 using J1 through J5. Five completed, zero errors. Two RF conversion warnings at time zero and one Starter capacity warning for the expanded bench. This is a wiring check only. Recheck the production wrapper, the file-based harness and synthesis independently.
