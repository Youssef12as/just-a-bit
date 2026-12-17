# Phase 2B — Frontend Cyclone V Area & Timing Study

Controlled Intel Cyclone V (`5CSEMA5F31C6`) synthesis, Fitter, M10K inference, and Timing Analyzer comparison for `cpu_frontend` under identical settings.

## Tool Environment & Matched Settings

- **Quartus:** Quartus Prime Shell / Lite Edition `25.1std.0 Build 1129 10/21/2025 SC Lite Edition`
- **Simulator:** ModelSim - Intel FPGA Starter Edition `vsim 2020.1` (`2020.02 Feb 28 2020`)
- **Target Device:** Intel Cyclone V `5CSEMA5F31C6`
- **Compilation Settings:** `VHDL_INPUT_VERSION VHDL_1993`, `SEED 1`, default Analysis & Synthesis / Auto Fit effort, registered I/O boundaries, `experiments/frontend/common.sdc` (`create_clock -name clk -period 10.000 [get_ports {clk}]` + `derive_clock_uncertainty` — diagnostic only; 100 MHz is **not** an acceptance threshold)
- **Selection Criterion:** Functional correctness (all 4 `tb_fe_*` benches + 4,000-cycle seeded stress passing) → **minimum fitted ALMs** → **minimum total registers**. Do not sacrifice ALMs solely to improve Fmax.

## 1. Standalone Wrapper (`synth_wrap_frontend`, 0 M10Ks / External RAM Excluded)

All three candidates compile cleanly with `vcom -93 -check_synthesis` (0 warnings) and pass all four `tb_fe_*` benches with identical cycle-for-cycle coverage counts across seeds `20261` and `20262`.

| Target | Source | Total Wrapper ALMs | `cpu_frontend` ALMs | `cpu_frontend` ALUTs | Total Wrapper Regs (Synth / Fit) | `cpu_frontend` Regs (Synth / Fit) | M10Ks (Bits) | DSPs | Setup Slack 85C (10 ns) | Hold Slack 0C | Fmax 85C |
| :--- | :--- | ---: | ---: | ---: | ---: | ---: | --- | ---: | ---: | ---: | ---: |
| `fe_base` | `experiments/frontend/cpu_frontend_baseline.vhd` (3 separate +1/-1 add/sub) | 137 | 85.4 | 158 | 259 / 267 | 52 / 60 | 0 (0) | 0 | +3.433 ns | +0.150 ns | 152.28 MHz |
| **`fe_shared_addsub`** *(selected)* | **`rtl/fetch/frontend/cpu_frontend.vhd`** *(1 shared 12-bit add/sub + reset-free data FFs)* | **123** | **72.9** | **137** | **259 / 269** | **52 / 62** | **0 (0)** | **0** | **+3.810 ns** | **+0.173 ns** | **161.55 MHz** |
| `fe_one_pc` | `experiments/frontend/cpu_frontend_one_pc.vhd` (no `id_pc_p1_r`, 40 synth FFs) | 147 | 99.6 | 196 | 247 / 258 | 40 / 51 | 0 (0) | 0 | +3.349 ns | +0.161 ns | 150.35 MHz |

## 2. RAM + Decode Integrated Wrapper (`synth_wrap_frontend_ram`, 16 M10Ks = 131,072 Bits Included)

Integrates `cpu_frontend` with the unmodified `rtl/memory/unified_ram.vhd`, `rtl/decode/instruction_fields.vhd`, and `rtl/decode/control_unit.vhd`. `unified_ram` infers **16 M10K blocks (`131,072` block memory bits) and `0.0` logic ALMs** in all three targets.

| Target | Total Wrapper ALMs | `cpu_frontend` ALMs | `cpu_frontend` ALUTs | `Control_Unit` ALMs | Total Wrapper Regs (Synth / Fit) | `cpu_frontend` Regs (Synth / Fit) | M10Ks (Bits) | DSPs | Setup Slack 85C (10 ns) | Hold Slack 0C | Fmax 85C |
| :--- | ---: | ---: | ---: | ---: | ---: | ---: | --- | ---: | ---: | ---: | ---: |
| `fe_base_ram` | 134 | 96.8 | 193 | 1.1 | 211 / 227 | 52 / 68 | 16 (131,072) | 0 | +2.457 ns | +0.173 ns | 132.57 MHz |
| **`fe_shared_ram`** *(selected)* | **133** | **96.5** | **192** | **0.8** | **211 / 228** | **52 / 69** | **16 (131,072)** | **0** | **+1.674 ns** | **+0.171 ns** | **120.11 MHz** |
| `fe_one_pc_ram` | 157 | 122.7 | 248 | 1.0 | 199 / 209 | 40 / 50 | 16 (131,072) | 0 | +2.922 ns | +0.164 ns | 141.28 MHz |

## 3. Selection Decision

- **Selected for production (`rtl/fetch/frontend/cpu_frontend.vhd`): `fe_shared_addsub`** *(full CPU selection remains open pending integrated compilation)*.
  - Replaces three separate 12-bit `+1`/`-1` adders with **one shared 12-bit add/sub unit** (`pc_step_s`, exploiting mutual exclusion between fetch/2-word `+1` and HW preemption `-1` rollback) and omits redundant synchronous reset muxes on data-only registers (`id_pc_p1_r`, `sw_idx_r`).
  - **Standalone savings (Quartus 25.1std, 0 M10Ks):** `-14` wrapper ALMs (`137 -> 123`, `-10.2%`) and `-12.5` entity ALMs (`85.4 -> 72.9`, `-14.6%`, `-21` comb ALUTs) at identical `52` synthesized FFs (`+2` post-fit FFs are automatic Quartus router duplicates).
  - **RAM-integrated savings (16 M10Ks = `131,072` bits):** `-1` wrapper ALM (`134 -> 133`) in Quartus `25.1std.0` (and independently confirmed at `-2` ALMs / `-1` register, `134/224 -> 132/223`, in Quartus `20.1.1`).
  - Zero DSPs, zero hold violations (`+0.173 ns` standalone / `+0.171 ns` with RAM), clean 16-M10K inference (`131,072` bits), and diagnostic Fmax well above 100 MHz (`161.55 MHz` standalone / `120.11 MHz` with RAM).
- **Rejected: `fe_one_pc`**. Eliminating `id_pc_p1_r` saves 12 synthesized FFs (`52 -> 40`) but adds three combinational PC offsets (`+1`, `-1`, `-2`) and address-reconstruction muxes, increasing area by **+24 ALMs** (+59 ALUTs standalone / +56 ALUTs with RAM) over `fe_shared_addsub`. Under the ALM-first policy, this trade-off is rejected.
- **Note on final course ranking:** Final ranking evidence requires compiling the full integrated static-prediction processor in **Quartus Prime Lite 16.1.0.196** (not installed locally). All production RTL is strictly VHDL-93 portable.

## Reproduction Commands

```powershell
# 1. Verify experimental candidates against all 4 frontend benches in ModelSim
vsim -c -l build/sim/fe_cand_verify.log -do "source experiments/frontend/verify_candidates.tcl"

# 2. Run all 6 Cyclone V (5CSEMA5F31C6) Quartus 25.1std Fitter & STA builds (seed 1)
quartus_sh -t experiments/frontend/run_quartus_frontend.tcl --seed 1

# 3. Re-parse existing reports without recompiling
quartus_sh -t experiments/frontend/run_quartus_frontend.tcl --seed 1 --parse-only
```
