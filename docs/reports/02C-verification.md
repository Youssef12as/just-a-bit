# Phase 2C Verification Report — Full-Program Verification, ALU Equivalence, and ModelSim Demo

- **Branch:** `feat/008-program-verification`
- **Base revision (`origin/main`):** `fc4fef979ec2add97dc08abd9759f773732cfd33` (includes `55c0fa3` and all six `docs/phases/02C/` files)
- **Owner scope:** `verification/integration/cpu/`, `verification/programs/phase2c/`, `scripts/cpu/`, `experiments/system_checks/`, `docs/reports/02C-verification.md` (zero edits to production RTL, assembler, core runner, common packages, or shared contracts)

---

## 1. Temporary vs. Final Top-Source Disclosure

| Category | Source | SHA-256 | Status |
| :--- | :--- | :--- | :--- |
| **Temporary extract (tested here)** | `build/processor.vhd` (extracted verbatim from `docs/phases/02C/interface.md`, untracked/git-ignored) | `3224751ab9ccb21548b67dbb1dc18bc91f04a6ce0369abbfa8fdd14520283c25` | **PASS** — all 17 programs × 3 ALUs, 8 P8 negative/path checks, 30/30 `run_tests.py all`, direct `processor` RAM-deposit check, 43/43 waveform path checks, 3/3 isolated RTL fault checks, Quartus 25.1std elaboration |
| **Final production top (peer branch `feat/007-static-system`)** | `rtl/top/processor.vhd` | *(absent on `origin/main` at `fc4fef9`)* | **PENDING** — committed workflows strictly require `rtl/top/processor.vhd` by default and fail clearly with exit code `2` (`run_program.py` / `run_suite.py`) or `compile: missing source rtl/top/processor.vhd` (`run_tests.py`) until `feat/007-static-system` is merged |

> **Rerun note upon merging `feat/007-static-system`:** Once `rtl/top/processor.vhd` is present on `main`, omit `--top-source` and `CPU_TOP_OVERRIDE` completely. Every command defaults automatically to `rtl/top/processor.vhd` and `rtl/execute/execute_alu.vhd`.

---

## 2. Environment and Exact Tool Versions

| Tool | Version | Notes |
| :--- | :--- | :--- |
| **ModelSim** | ModelSim Intel FPGA Starter Edition `2020.1` (`2020.02 Feb 28 2020`, `vsim.exe`) | RTL compiled with `-93 -check_synthesis`; testbenches compiled with `-2008`. Waveform & program CLI use `-voptargs=+acc` for full RF/RAM visibility. Registered `tb_cpu_*` tests also pass under `scripts/modelsim/runner.tcl` without `-voptargs=+acc` (VHDL-2008 external names preserved statically). |
| **Python** | `3.12.12` (stdlib only for all `scripts/cpu/` and `experiments/system_checks/` CLIs) | Assembler unit tests: `20/20 OK`. |
| **Quartus Prime (compatibility check only)** | `25.1std.0 Build 1129 10/21/2025 SC Lite Edition` (`quartus_map`) | Optional compatibility check per `antigravity.md` A5 (`--analysis_and_elaboration`, Cyclone V `5CEBA4F23C7`, top `processor`): **0 errors, 2 warnings** (no independent fit performed). |

---

## 3. One-Command Workflows, Exit Codes, and TA Program Loading

### 3.1 Single Program Runner (`scripts/cpu/run_program.py`)

Runs any named `.asm` or `.mem` file (including paths containing spaces) through `assembler/assembler.py` -> `build/` -> `mem_image_pkg.read_image` -> `cpu_system(SIM_LOAD => true)` + one `unified_ram`.

**Exit codes:**
- `0` — `PASSED` (checked mode) or `OBSERVED` (`--observe` mode) or bounded non-halting `TIMEOUT` when `--allow-timeout` is explicitly supplied
- `1` — `FAILED` (assembly error, malformed `.mem`, compile error, or event/terminal check mismatch)
- `2` — `USAGE / MISSING SOURCE` (e.g., `rtl/top/processor.vhd` absent without `--top-source`)
- `3` — `TIMEOUT` (did not halt within `--max-cycles` or wall-clock limit; never reported as `PASS`)

**TA Program Loading Example (observation mode on an arbitrary `.asm` file, including spaces):**

```powershell
# Once rtl/top/processor.vhd exists (production default):
python scripts/cpu/run_program.py "C:\TA Tests\my demo program.asm" --observe

# Before rtl/top/processor.vhd merges (explicit temporary override):
python scripts/cpu/run_program.py verification/programs/phase2c/j2.asm --observe --top-source build/processor.vhd
# Output:
#   PROGRAM: ...\verification\programs\phase2c\j2.asm
#   TOP    : ...\build\processor.vhd (TEMPORARY OVERRIDE) sha256=3224751ab9cc
#   ALU    : ...\rtl\execute\execute_alu.vhd sha256=2b0589c79f7f
#   RESULT : OBSERVED (exit=0) cycles=33 halted=true issues=10 outs=3 mem_wrs=0 out_port=0x0000000F sp=0xFFF ccr=000
```

**Bounded Non-Halting Demo Example (`--allow-timeout`):**

```powershell
python scripts/cpu/run_program.py verification/programs/phase2c/p8_inf_loop.asm --observe --allow-timeout --max-cycles 40 --top-source build/processor.vhd
# Output:
#   RESULT : TIMEOUT (exit=0) cycles=40 halted=false issues=13 outs=0 mem_wrs=0 out_port=0x00000000 sp=0xFFF ccr=000
```

Notice that `--allow-timeout` preserves the `TIMEOUT` status label (never turning a timeout into `PASS`) while exiting `0` for interactive/scripted bounded demos; without `--allow-timeout`, the same loop exits `3` (`TIMEOUT`).

### 3.2 Full Suite & Cross-ALU Runner (`scripts/cpu/run_suite.py`)

```powershell
# Full suite (J1-J5, P1-P9, 8 P8 negative/path checks) + 3-ALU comparison:
python scripts/cpu/run_suite.py --suite all --compare-alus --top-source build/processor.vhd
# Exit code: 0 (OVERALL RESULT: PASS)
```

- Editable manifest: `verification/programs/phase2c/manifest.json` separates program path, cycle bound, timed/event stimuli (`stimulus`), and expected outcomes (`expected` or independent `isa_ref` model) cleanly — new cases require zero edits to `tb_cpu_program.vhd`.

### 3.3 Core Regression Runner (`scripts/run_tests.py`)

Registered deterministic `tb_cpu_j1`..`tb_cpu_j5` in `verification/integration/cpu/tests.tcl` using `runner::test` with a `-setup` hook (`scripts/cpu/prepare_runner_fixture.py`) that generates `program.mem`, `program.expect`, and `program.stim` inside each runner working directory from a clean checkout.

| Check | Command | Result |
| :--- | :--- | :--- |
| **Before changes** | `python scripts/run_tests.py list` & `all` | `25 passed, 0 failed, 25 selected` (`RESULT OK`) |
| **Assembler baseline** | `python -m unittest discover -s assembler/tests -p "test_*.py" -v` | `20/20 OK` |
| **After changes — default list** | `python scripts/run_tests.py list` | `30` registered tests (`25` baseline + `tb_cpu_j1`..`tb_cpu_j5`) |
| **After changes — missing prod top check** | `python scripts/run_tests.py run tb_cpu_j1` (no env override) | Exit `1`: `RUNNER-TEST: tb_cpu_j1 FAIL compile: missing source rtl/top/processor.vhd` |
| **After changes — full regression (temporary top)** | `$env:CPU_TOP_OVERRIDE="build/processor.vhd"; python scripts/run_tests.py all` | **`30 passed, 0 failed, 30 selected` (`RESULT OK`)** |

---

## 4. Program Suite Coverage (`J1–J5`, `P1–P9`, All 29 Mnemonics + 3 Spares)

### 4.1 Case Results Summary (Temporary `build/processor.vhd`, Production `logic` ALU)

| Case | Suite | Cycles | Issues | OUTs | MEM_WRs | Load Stalls | Fetch Gaps | Final SP | Final CCR (`CNZ`) | Result |
| :--- | :--- | ---: | ---: | ---: | ---: | ---: | ---: | :---: | :---: | :---: |
| `J1` | shared | 38 | 7 | 1 | 1 | 1 | 13 | `FFF` | `100` | **PASS** |
| `J2` | shared | 33 | 10 | 3 | 0 | 0 | 7 | `FFF` | `000` | **PASS** |
| `J3` | shared | 37 | 7 | 1 | 1 | 0 | 13 | `FFF` | `000` | **PASS** |
| `J4` | shared | 60 | 12 | 1 | 2 | 0 | 28 | `FFF` | `000` | **PASS** |
| `J5` | shared | 29 | 4 | 1 | 0 | 1 | 8 | `FFF` | `000` | **PASS** |
| `P1_all_29` | extended | 109 | 42 | 5 | 4 | 1 | 43 | `FFF` | `000` | **PASS** |
| `P1_spares` | extended | 27 | 6 | 1 | 0 | 0 | 5 | `FFF` | `100` | **PASS** |
| `P2_alu_io` | extended | 113 | 43 | 10 | 0 | 0 | 45 | `FFF` | `101` | **PASS** |
| `P3_shifts` | extended | 193 | 91 | 17 | 0 | 0 | 84 | `FFF` | `000` | **PASS** |
| `P4_branches_squash` | extended | 83 | 21 | 1 | 2 | 0 | 40 | `FFF` | `000` | **PASS** |
| `P5_stack_fwd` | extended | 123 | 54 | 10 | 6 | 9 | 44 | `FFF` | `000` | **PASS** |
| `P6_interrupts` | extended | 146 | 43 | 3 | 6 | 0 | 79 | `FFF` | `000` | **PASS** |
| `P7_out_hold` | extended | 33 | 10 | 2 | 0 | 0 | 7 | `FFF` | `000` | **PASS** |
| `P7_warm_reset` | extended | 76 | 20 | 3 | 2 | 2 | 37 | `FFF` | `000` | **PASS** |
| `P8_reloc` | extended | 26 | 4 | 1 | 0 | 0 | 6 | `FFF` | `000` | **PASS** |
| `P9_seed_20261` | p9 | 413 | 229 | 12 | 22 | 11 | 147 | `FFF` | `010` | **PASS** |
| `P9_seed_20262` | p9 | 461 | 243 | 12 | 21 | 8 | 176 | `FFF` | `000` | **PASS** |

*Note on `P9` seeds:* Generated deterministically via `scripts/cpu/isa_ref.py` (`seed=20261` = 128 program ops / 218 executed ISA steps; `seed=20262` = 128 program ops / 220 executed ISA steps) with every register initialized before use and checked against the independent pure-Python golden ISA simulator (`OUT` sequence, `MEM_WR` address/data sequence, all 8 final registers `R0–R7`, `SP`, and `CCR`).

### 4.2 Mnemonic & Reserved-Opcode Coverage Matrix (All 29 Legal + 3 Reserved)

| Opcode | Mnemonic | Proving Programs | Key Architectural Behaviors Verified |
| :---: | :--- | :--- | :--- |
| `00` | `NOP` | `P1_all_29`, `P4_branches_squash`, `P7_out_hold`, `P9_*` | Inert 1-word op; preserves registers, flags, `OUT.port` |
| `01` | `HLT` | All 17 halting cases | Freezes fetch & issue; 12-cycle quiet-period check (`ram_we=0`, `out_we=0`, `rf_we=0`, `issue=0`, `fsm_push=0`) |
| `02` | `SETC` | `J1`, `P1_all_29`, `P1_spares`, `P2_alu_io`, `P4_branches_squash`, `P6_interrupts` | Sets `C=1` without altering `N`/`Z` |
| `03` | `NOT` | `P1_all_29`, `P2_alu_io`, `P9_*` | Bitwise complement; updates `N,Z`, preserves `C` |
| `04` | `INC` | `J4`, `P1_all_29`, `P2_alu_io`, `P6_interrupts`, `P9_*` | `+1` wrap `0xFFFFFFFF -> 0x00000000` sets `C=1, Z=1` |
| `05` | `IN` | `P1_all_29`, `P2_alu_io` | Captures external `in_port` (`0x12345678`) into GPR without touching flags |
| `06` | `OUT` | All 17 cases; repeated identical `OUT` in `P7_out_hold` | Strobes `out_we`, latches `out_port`, holds across idle/stalls/ALU/halt, counts repeated equal `OUT` twice |
| `07` | `MOV` | `P1_all_29`, `P2_alu_io`, `P5_stack_fwd`, `P9_*` | Register copy; flags unchanged; `R0` writable |
| `08` | `ADD` | `J2`, `P1_all_29`, `P2_alu_io`, `P5_stack_fwd`, `P9_*` | `C,N,Z` on overflow/wrap/negative/zero; EX1/EX2/WB forwarding |
| `09` | `SUB` | `J1`, `P1_all_29`, `P2_alu_io`, `P5_stack_fwd`, `P9_*` | Carry = not-borrow (`a >= b => C=1`; `a < b => C=0`) |
| `0A` | `AND` | `P1_all_29`, `P2_alu_io`, `P9_*` | Bitwise AND; updates `N,Z`, preserves `C` |
| `0B` | `CMP` | `P1_all_29`, `P2_alu_io`, `P4_branches_squash` | Non-writing subtraction setting `C,N,Z` (`a-b` unsigned borrow & zero/sign) |
| `0C` | `SWAP` | `J2`, `P1_all_29`, `P5_stack_fwd`, `P6_interrupts`, `P9_*` | Atomic 2-step micro-op; back-to-back `ADD -> SWAP -> ADD`; HWINT deferred past step 0/1 |
| `0D` | `PUSH` | `P1_all_29`, `P5_stack_fwd`, `P9_*` | Post-decrement `M[SP] <= R`, `SP <= SP - 1` |
| `0E` | `POP` | `P1_all_29`, `P5_stack_fwd`, `P9_*` | Pre-increment `SP <= SP + 1`, `R <= M[SP+1]`, load-use stall on dependent consumer |
| `0F` | `RET` | `J3`, `P1_all_29`, `P4_branches_squash`, `P5_stack_fwd`, `P6_interrupts`, `P9_*` | Pops return PC; does NOT restore CCR or clear `in_isr_r` when used inside ISR (`P6_interrupts`) |
| `10` | `RTI` | `J4`, `P1_all_29`, `P6_interrupts` | Pops return PC, restores saved CCR (`restore_rti`), clears `in_isr_r` |
| `11` | `INT` | `P1_all_29`, `P6_interrupts` | Both indices verified: `INT 0 -> M[2]` and `INT 1 -> M[3]`, saves PC & CCR |
| `12` | `IADD` | `J3`, `J4`, `J5`, `P1_all_29`, `P2_alu_io`, `P6_interrupts`, `P9_*` | 2-word sign-extended 16-bit immediate add (`+` and `-` offsets), Word 2 replay after stall (`J5`) |
| `13` | `LDM` | All 17 cases | 2-word zero-extended 16-bit immediate load; `R0` write verified (`P5_stack_fwd`, `P9_*`) |
| `14` | `SHR` | `P1_all_29`, `P3_shifts`, `P9_*` | Logical shift right; counts `0, 1, 2, 16, 31, 32, 33, 63, 0xFFFF`; exact `C` (0 for count=0 or ≥33, MSB for count=32) |
| `15` | `SHL` | `P1_all_29`, `P3_shifts`, `P9_*` | Logical shift left; counts `0, 1, 2, 16, 31, 32, 33, 63, 0xFFFF`; exact `C` (0 for count=0 or ≥33, LSB for count=32) |
| `16` | `LDD` | `J1`, `J5`, `P1_all_29`, `P5_stack_fwd`, `P7_warm_reset`, `P9_*` | Base + signed 16-bit offset load (`0`, `+`, `-` offsets); load-use stall + Word 2 replay |
| `17` | `STD` | `J1`, `P1_all_29`, `P4_branches_squash`, `P5_stack_fwd`, `P7_warm_reset`, `P9_*` | Base + signed 16-bit offset store; squashed wrong-path `STD` never writes RAM (`P4_branches_squash`) |
| `18` | `JZ` | `J1`, `P1_all_29`, `P2_alu_io`, `P4_branches_squash`, `P9_*` | Taken & not-taken; clears `Z` when taken (`P4_branches_squash`) |
| `19` | `JN` | `P1_all_29`, `P2_alu_io`, `P4_branches_squash` | Taken & not-taken; clears `N` when taken (`P4_branches_squash`) |
| `1A` | `JC` | `P1_all_29`, `P2_alu_io`, `P4_branches_squash`, `P6_interrupts` | Taken & not-taken; clears `C` when taken (`P4_branches_squash`) |
| `1C` | `JMP` | `P1_all_29`, `P4_branches_squash`, `P6_interrupts`, `P8_inf_loop` | Unconditional redirect; squashes younger wrong-path ops; HWINT during redirect (`P6_interrupts`) |
| `1D` | `CALL` | `J3`, `P1_all_29`, `P4_branches_squash`, `P5_stack_fwd`, `P6_interrupts`, `P9_*` | Pushes `PC+2`, redirects to target, squashes wrong-path ops |
| `1B`, `1E`, `1F` | *Reserved spares* | `P1_spares` (raw `.mem` image) | All 3 reserved opcodes with nonzero `rd/ra/rb/idx` execute as 1-word inert ops preserving `R1` and `C=1` |

### 4.3 Hazard, Microarchitecture, and Ownership Evidence

| Mechanism | Proving Cases | Observed Proof |
| :--- | :--- | :--- |
| **EX1/EX2/WB forwarding (incl. `SWAP` & `R0`)** | `J2`, `P5_stack_fwd`, `P9_seed_20261`, `P9_seed_20262` | `J2` runs `ADD -> SWAP -> ADD` back-to-back with `0` load stalls; `P5_stack_fwd` verifies EX1/EX2/WB bypasses on `R0` and non-`R0` without stale reads |
| **Load-use stalls vs. fetch gaps** | `J1`, `J5`, `P5_stack_fwd`, `P9_*` | `tb_cpu_program` accounts separately for `load_stalls` (`id_valid='1' and load_stall='1'`) vs. `fetch_gaps` (2-word fetch, redirect refill, stolen memory port). `J1`: `stl=1, gap=13`; `J5`: `stl=1, gap=8`; `P5_stack_fwd`: `stl=9, gap=44` |
| **Word 2 replay under load-use stall** | `J1`, `J5`, `P5_stack_fwd`, `P9_*` | `J5` (`LDD R3 -> IADD R4, R3, 1`) explicitly asserts `REQ_LOAD_STALL` and `REQ_W2_REPLAY` (`w2_replays=1`, `OUT=0x2B`) |
| **Branch / CALL / RET squash** | `J3`, `P4_branches_squash` | Wrong-path `STD`, `PUSH`, `LDM`, `OUT`, `SETC`, and `HLT` behind taken `JZ/JN/JC/JMP/CALL/RET` emit zero RAM writes, zero `OUT` strobes, and never halt |
| **Single-port RAM ownership & arbitration** | `J1`, `J3`, `J4`, `P5_stack_fwd`, `P9_*` | Frontend owns unified RAM after preload; `REQ_STOLEN_PORT` verified on `LDD`/`STD`/`PUSH`/`POP`/`CALL`/`RET`/`INT`/`RTI` with real 1-port contention and no extra output register |
| **Interrupt priority, deferral & flag restore** | `J4`, `P6_interrupts` | `J4` proves HWINT mid-program saves `PC` & restores `C,N,Z` on `RTI`. `P6_interrupts` proves `INT 0` (`M[2]`), `INT 1` (`M[3]`), HWINT latched during ISR waits until `RTI` (not preempted by plain `RET`), HWINT during `SWAP` step 0 completes both steps first, and HWINT during taken `JMP` saves target `0x023` (`pushes=5, rtis=5, rets=1, redirects=3`) |
| **Held `OUT.port` & warm reset** | `P7_out_hold`, `P7_warm_reset` | `P7_out_hold` verifies `out_port` retains `0x77` across `NOP`/ALU/load/halt and counts two identical `OUT` writes (`outs=2`). `P7_warm_reset` asserts warm reset during a live `STD` (`RST_ON_MEM_WR 3 2`), verifying RAM persistence without reload, canceled in-flight store, cleared `out_port=0`, reset `SP=0xFFF`, and clean reboot through `M[0]` |

---

## 5. Cross-ALU Equivalence (`logic` vs. `dsp_mult` vs. `dsp_rotate`)

Each run compiled **exactly one** `execute_alu` source (guarded by `build_rtl_sources` in `scripts/cpu/run_program.py`) and logged its full path and SHA-256:

| ALU Variant | Source Path | SHA-256 | Passed | Equivalence vs. `logic` |
| :--- | :--- | :--- | :---: | :--- |
| `logic` (production default) | `rtl/execute/execute_alu.vhd` | `2b0589c79f7f46efce9954cb6f43b586f74f60db1e04ece610f345fcc00204ae` | **17/17** | Reference baseline |
| `dsp_mult` | `experiments/execute/candidates/execute_alu_dsp_mult.vhd` | `f002057038dd41c444204491a2127d3c3bcef1ec0cbd136c6cfd6abf9d560533` | **17/17** | **100% identical** event sequences (`ISSUE`, `WB`, `OUT`, `MEM_WR`, `REDIRECT`, `FSM_PUSH`, `RESTORE_RTI`, `MEM_RET`, `HALTED`) and cycle counts across all 17 programs (including `P3_shifts` edge cases `0, 1, 2, 16, 31, 32, 33, 63, 0xFFFF`) |
| `dsp_rotate` | `experiments/execute/candidates/execute_alu_dsp_rotate.vhd` | `1a168c9d4c4ec2228f888aa64c241feb7e1b51523468d024e5f5332df90c427e` | **17/17** | **100% identical** event sequences and cycle counts across all 17 programs |

*(Per `docs/phases/02C/optimization.md`, `dsp_mult` and `dsp_rotate` use Cyclone V DSP multipliers for shifts and are evaluated strictly for simulation equivalence here; production default remains `rtl/execute/execute_alu.vhd`.)*

---

## 6. Direct Production `processor` Entity Check (`SIM_LOAD => false`)

Per `docs/phases/02C/interface.md`, `experiments/system_checks/run_processor_direct.py` + `verification/integration/cpu/tb_cpu_processor_direct.vhd` instantiate **`entity work.processor`** directly (external pins `clk, rst, hwint, in_port, out_port` only — `SIM_LOAD => false`, zero loader ports):

- **Command:** `python experiments/system_checks/run_processor_direct.py --top-source build/processor.vhd`
- **Mechanism:** During active `rst='1'`, ModelSim zero-fills and deposits `j2.asm` (16 non-zero words) into `/tb_cpu_processor_direct/dut/u_system/u_ram/ram`, releases reset, and monitors external `out_port` on every rising edge.
- **Hierarchy accessibility:** All probed paths (`/tb_cpu_processor_direct/dut/u_system/u_ram/ram`, `halted`, `out_we`, `raw_out`, `sp_addr`, `cpu_backend_i.ccr`) resolved cleanly with `-voptargs=+acc`; zero inaccessible hierarchy reported.
- **Side-by-side result:**
  - Direct `processor` external `out_port` transitions: `['00000003', '0000000C', '0000000F']`
  - Direct `processor` `out_we` strobes: `['00000003', '0000000C', '0000000F']`
  - `cpu_system(SIM_LOAD => true)` loader `OUT` strobes: `['00000003', '0000000C', '0000000F']`
  - **Verdict:** **PASS** (exact match).

---

## 7. Clean ModelSim Waveform `.do` Demo & Batch Path Verification

Files provided under `scripts/cpu/`:
- `scripts/cpu/demo_wave.do` — One-command ModelSim launcher (assembles `.asm`, compiles VHDL-93 RTL + VHDL-2008 bench, loads with `-voptargs=+acc`, opens `wave_course.do`, runs, zooms to post-preload active window `40960 ns .. $now`). Supports optional `DEMO_ASM`, `DEMO_STIM`, `DEMO_TOP`, `DEMO_ALU`, `DEMO_MAX`, `DEMO_DEBUG`.
- `scripts/cpu/wave_course.do` — Adds **exact** 16 course signals only (zero diagnostic clutter, zero synthesized debug registers):
  - `CLK` (`/tb_cpu_program/clk`)
  - `Reset` (`/tb_cpu_program/rst`)
  - `Interrupt` (`/tb_cpu_program/hwint`)
  - `IN.port` (`/tb_cpu_program/in_port`, hex)
  - `OUT.port` (`/tb_cpu_program/out_port`, hex — held registered `OUT`)
  - `PC (fetch_pc_r)` (`/tb_cpu_program/dut/cpu_frontend_i/fetch_pc_r`, hex — explicitly labeled as fetch pointer, not retiring PC)
  - `SP` (`/tb_cpu_program/dut/sp_addr`, hex)
  - `Flags (C,N,Z)` (`/tb_cpu_program/dut/cpu_backend_i/ccr`, binary — bits `2,1,0`)
  - `R0`–`R7` (`/tb_cpu_program/dut/cpu_backend_i/u_rf/regs(0)` .. `regs(7)`, hex — actual `register_file` storage)
- `scripts/cpu/wave_debug.do` — Separate 27-signal diagnostic view (pipeline issue/stall/redirect, interrupt FSM, unified RAM bus, WB bus, `out_we`/`raw_out`).
- `scripts/cpu/check_wave_paths.tcl` — Batch `vsim -c` check verifying every single path parsed from `wave_course.do` and `wave_debug.do` resolves via `find signals` and `examine`.

**Batch Verification Run:**

```powershell
$env:CPU_TOP_OVERRIDE = "build/processor.vhd"
vsim -c -do "do scripts/cpu/check_wave_paths.tcl"
# Output:
#   WAVE-CHECK: course wave signal count = 16 (expected 16: CLK, Reset, Interrupt, IN.port, OUT.port, PC, SP, Flags, R0-R7)
#   WAVE-CHECK: PASS (all 16 course + 27 debug paths resolved at time=41356000)
#   Errors: 0, Warnings: 4  (4 expected time-0 NUMERIC_STD metavalue warnings from uninitialized register_file per A08)
```

**Interactive ModelSim GUI Reproduction:**

```tcl
# In ModelSim Transcript from repo root (omit CPU_TOP_OVERRIDE once rtl/top/processor.vhd merges):
set env(CPU_TOP_OVERRIDE) "build/processor.vhd"
set DEMO_ASM "verification/programs/phase2c/j2.asm"
do scripts/cpu/demo_wave.do
```

---

## 8. Negative Tests & Isolated Fault Injection Evidence

### 8.1 P8 Negative & Path-Handling Checks (`scripts/cpu/run_suite.py`)

| Check | Expected | Observed Exit & First Failing Trace | Result |
| :--- | :---: | :--- | :---: |
| `P8_malformed_mem` | Reject | `exit=1` (rejected by `mem_image_pkg.read_image` before simulation) | **PASS** |
| `P8_invalid_asm` | Reject | `exit=1` (rejected by `assembler/assembler.py` before simulation) | **PASS** |
| `P8_wrong_expected_out` | Reject | `exit=1`; fails at `CYC 25 OUT val=00000000 idx=0 fetch_pc=020` (expected `00000001`) | **PASS** |
| `P8_missing_write` | Reject | `exit=1`; fails at terminal summary (`total MEM_WR count mismatch: got 0, expected 1`) | **PASS** |
| `P8_hidden_extra_write` | Reject | `exit=1`; fails at `CYC 11 MEM_WR addr=104 data=0000002A` (`unexpected extra MEM_WR`, expected 0) | **PASS** |
| `P8_infinite_loop_timeout` | Timeout | `exit=3`, `status=TIMEOUT` (`SUMMARY cycles=80 halted=false issues=27 redirs=12`) | **PASS** |
| `P8_path_with_spaces` | Pass | `exit=0`, `status=PASSED` on `dir with spaces/j2 copy.asm` (`cycles=33 outs=3`) | **PASS** |
| `P8_missing_prod_top` | Reject | `exit=2` (`Production top 'rtl\top\processor.vhd' is not present yet...`) | **PASS** |

### 8.2 Isolated Mutated-RTL Fault Injection (`experiments/system_checks/run_rtl_fault_checks.py`)

Mutated temporary copies were created strictly under `build/phase2c/faults/` (never touching tracked files):

| Injected RTL Fault | Target Case | Exit & Exact First Failing Trace | Result |
| :--- | :--- | :--- | :---: |
| `F1_unlatched_out` (`out_port <= raw_out`) | `P7_out_hold` | `exit=1`: `CHECK FAILED: reset: out_port must reset to 0: got x"XXXXXXXX", expected x"00000000"` | **CAUGHT** |
| `F1b_midrun_out` (`out_port <= 0 when rst='1' else raw_out`) | `P7_out_hold` | `exit=1`: `CHECK FAILED: cpu_P7_out_hold cyc=0: held out_port mismatch: got x"XXXXXXXX", expected x"00000000"` | **CAUGHT** |
| `F2_rogue_ram_write` (1-cycle rogue write to `0xD00 = 0xBAD00D00`) | `J1` | `exit=1`: `CHECK FAILED: cpu_J1 cyc=4 MEM_WR #0 addr: got x"D00", expected x"104"` | **CAUGHT** |
| Clean rerun on unmodified `build/processor.vhd` | `P7_out_hold`, `J1` | `exit=0`: both clean reruns **PASS** | **PASS** |

---

## 9. Unresolved Risks, Open Policy Items, and Notes

1. **Final `rtl/top/processor.vhd` not yet merged:** All simulation evidence in this report was executed against the verbatim `docs/phases/02C/interface.md` temporary extract (`build/processor.vhd`, SHA-256 `3224751ab9cc...`). Re-run `python scripts/run_tests.py all` and `python scripts/cpu/run_suite.py --suite all --compare-alus` (without any top override) immediately after `feat/007-static-system` merges to confirm final production top sign-off.
2. **Synchronous `OUT.port` reset to `0`:** Remains a documented team default pending TA confirmation (`interface.md` line 171).
3. **Nested software `INT`:** Unsupported under decision A04 and intentionally excluded from `P6_interrupts`.
4. **Time-0 `register_file` warnings:** ModelSim reports 4 expected `NUMERIC_STD.TO_INTEGER: metavalue detected, returning 0` warnings at `Time: 0 ps` because `register_file` has no bulk reset (decision A08). Zero warnings occur after time 0.
5. **Quartus 25.1std warning on `halted`:** Elaborating `processor` (`SIM_LOAD => false`) emits harmless `Warning (10036): object "halted" assigned a value but never read` in `cpu_system` (identical to the template in `interface.md`).
