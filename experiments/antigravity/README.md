# Phase 2A — Antigravity Synthesis & Optimization Study

Controlled Cyclone V (`5CSEMA5F31C6`) synthesis, Fitter, RAM/MLAB inference, and Timing Analyzer comparisons for the Phase 2A decode, register-file, and memory components.

## Tool Environment & Identical Settings

- **Quartus:** Quartus Prime Shell / Lite Edition `25.1std.0 Build 1129 10/21/2025 SC Lite Edition`
- **Simulator:** ModelSim - Intel FPGA Starter Edition `vsim 2020.1` (`2020.02 Feb 28 2020`)
- **Target Device:** Intel Cyclone V `5CSEMA5F31C6` (verified installed in `devinfo/cyclonev`)
- **Compilation Settings:** `VHDL_INPUT_VERSION VHDL_1993`, `SEED 1`, default Analysis & Synthesis / Auto Fit effort, registered I/O wrappers, identical SDC constraint (`experiments/antigravity/common.sdc`: `create_clock -name clk -period 10.000 [get_ports {clk}]` = 100 MHz + `derive_clock_uncertainty`)
- **Note:** Final course ranking requires recompiling the full integrated processor in **Quartus Prime Lite 16.1.0.196** (not installed locally). All production RTL is strictly VHDL-93 compatible with zero Quartus-25-only constructs.

## 1. Register File Comparison (`synth_wrap_rf`, 100 MHz SDC)

All four candidates passed `tb_dm_register_file` (preload, 64 async read pairs, full bypass matrix, R0 writable, 256 seeded random ops with seed `0x2A20AF02`, `vcom -93 -check_synthesis` clean).

| Target | Implementation | Fitter Inference | ALMs (Total) | ALMs for Memory | Registers | M10Ks (Bits) | MLABs (Bits) | DSPs | Setup Slack 85C (10 ns) | Fmax 85C |
| :--- | :--- | :--- | ---: | ---: | ---: | --- | --- | ---: | ---: | ---: |
| `rf_logic` | `register_file_logic.vhd` (`ramstyle="logic"`) | Pure FF (256b) + dual 8:1 LUT MUX | 192 | 0 | 371 | 0 (0) | 0 (0) | 0 | +4.644 ns | 186.71 MHz |
| `rf_mlab_dup` | `register_file_mlab_dup.vhd` (`MLAB, no_rw_check`, 2 arrays) | 2× `altdpram` (4 MLABs, `Port B In/Out Reg = no`) | 86 | 40 | 112 | 0 (0) | 4 (512) | 0 | +6.338 ns | 273.07 MHz |
| `rf_mlab_one` | `register_file_mlab_single.vhd` (`MLAB, no_rw_check`, 1 array) | Auto-duplicated 2× `altdpram` (identical to `rf_mlab_dup`) | 86 | 40 | 112 | 0 (0) | 4 (512) | 0 | +6.338 ns | 273.07 MHz |
| **`rf_behav`** *(selected)* | **`rtl/decode/register_file.vhd`** *(plain VHDL-93, no attribute)* | **Auto-duplicated 2× `altsyncram` M10K + pass-through** | **49** | **0** | **184** | **2 (512)** | **0 (0)** | **0** | **+5.768 ns** | **236.29 MHz** |

### Decision
- **Production (`rtl/decode/register_file.vhd`) keeps the plain behavioral VHDL-93 array (`rf_behav`)**:
  - Reduces total ALMs by **74.5%** vs. pure FF+MUX (`192 -> 49 ALMs`) and by **43.0%** vs. MLAB (`86 -> 49 ALMs`), because M10K storage consumes 0 fabric ALMs whereas MLABs count toward Flow Summary ALMs (40 memory ALMs).
  - Preserves zero extra read latency (`OUTDATA_REG_B = UNREGISTERED`), absorbs the upstream `IF/ID` read-address register into M10K input registers, and automatically synthesizes read-during-write pass-through logic alongside the explicit WB-to-ID bypass.
  - Contains no vendor-specific attributes, ensuring portability across Quartus 16.1, 20.1, and 25.1std.
- **`register_file_mlab_dup.vhd`** is retained as a verified drop-in fallback in case full-CPU `IF/ID` stall/flush logic prevents M10K read-address absorption in Phase 2B; its MLAB read port is truly unregistered (`Port B Input Registers = no`) and still saves 106 ALMs and 259 registers over pure FF+MUX at 273.07 MHz.

## 2. Unified RAM M10K Inference & Control Unit Comparison

| Target | Top Wrapper | Fitter Inference | ALMs | Registers | M10Ks (Block Mem Bits) | DSPs | Setup Slack 85C (10 ns) | Fmax 85C |
| :--- | :--- | :--- | ---: | ---: | --- | ---: | ---: | ---: |
| `ram_m10k` | `synth_wrap_ram` | 1× `altsyncram` (`4096 x 32`, `Port A/B Out Reg = no`, `RDW = Old data`, q held on write) | 28 | 109 | 16 (131,072) | 0 | +4.754 ns | 190.62 MHz |
| `ctrl_case` *(selected)* | `synth_wrap_ctrl` | Pure combinational 6-LUTs (0 internal regs) | 16 | 36 | 0 (0) | 0 | +7.985 ns | 496.28 MHz |
| `ctrl_qm` | `synth_wrap_ctrl` | Pure combinational 6-LUTs (0 internal regs, passes all 64 `tb_dm_control_unit` cases) | 16 | 36 | 0 (0) | 0 | +8.322 ns | 595.95 MHz |
| `decode_mem` | `synth_wrap_decode_mem` | All 7 production entities combined (`16` RAM + `2` RF M10Ks) | 144 | 393 | 18 (131,584) | 0 | +3.374 ns | 150.92 MHz |

Per-entity Fitter breakdown inside `decode_mem` (excluding wrapper I/O registers):
- `instruction_fields`: `0.0 ALMs`, `0 regs`
- `Control_Unit`: `8.4 ALMs`, `0 regs` (30 combinational ALUTs)
- `decode_operands`: `20.9 ALMs`, `0 regs` (51 combinational ALUTs)
- `effective_address`: `3.0 ALMs`, `0 regs` (12 combinational ALUTs)
- `stack_pointer`: `12.5 ALMs`, `12` synthesized regs (`18` post-fit with router duplication)
- `register_file`: `24.7 ALMs`, `81 regs`, `2 M10Ks` (`512` bits)
- `unified_ram`: `0.0 ALMs`, `0 regs`, `16 M10Ks` (`131,072` bits)

## Reproduction Commands

Run from the repository root (`pipelined-cpu/`):

```powershell
# 1. Verify all experimental candidates in ModelSim (writes to build/sim/exp_verify/)
vsim -c -l build/sim/exp_verify.log -do "source experiments/antigravity/verify_candidates.tcl"

# 2. Run all Quartus Cyclone V (5CSEMA5F31C6) synthesis/fitter/STA experiments
quartus_sh -t experiments/antigravity/run_quartus_experiments.tcl

# Or run a single target (rf_behav, rf_logic, rf_mlab_dup, rf_mlab_one, ram_m10k, ctrl_case, ctrl_qm, decode_mem):
quartus_sh -t experiments/antigravity/run_quartus_experiments.tcl rf_behav rf_mlab_dup
```
