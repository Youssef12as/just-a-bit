# Phase 2C Verification Report — Full-Program Verification, ALU Equivalence, and ModelSim Demo

- **Branch:** `feat/008-program-verification`
- **Base revision (`origin/main`):** `fc4fef979ec2add97dc08abd9759f773732cfd33` (includes `55c0fa3` and all six `docs/phases/02C/` files)
- **Owner scope:** `verification/integration/cpu/`, `verification/programs/phase2c/`, `scripts/cpu/`, `experiments/system_checks/`, `docs/reports/02C-verification.md` (zero edits to production RTL, assembler, core runner, common packages, or shared contracts)

---

## 1. Temporary vs. Final Top-Source Disclosure (Provisional vs. Production Evidence)

| Category | Source | SHA-256 | Status |
| :--- | :--- | :--- | :--- |
| **Provisional — Temporary extract (tested here)** | `build/processor.vhd` (extracted verbatim from `docs/phases/02C/interface.md`, untracked/git-ignored) | `3224751ab9ccb21548b67dbb1dc18bc91f04a6ce0369abbfa8fdd14520283c25` | **PASS** — all 18 programs × 3 ALUs (`54/54`), 23 P8/PR8 negative & regression checks (incl. `F6_nested_path_regression` and `F6_launch_error_distinct`), `30/30` `run_tests.py all`, direct `processor` RAM-deposit check, `11/11` waveform/demo path-with-spaces & junction link-escape checks, `5/5` isolated RTL fault checks |
| **Pre-merge staged-tree integration check (isolated scratch copy)** | `origin/feat/007-static-system` (`cb7d2a4`) `rtl/top/processor.vhd` staged in `rf_sync+early4` & `rf_sync+early4+dsp_mult` from a Windows path with spaces | `e57dbcb0c64b...` *(PR 9 branch, not yet merged to `main`)* | **PASS** — `run_suite.py --suite all` (zero overrides) passed `18/18` programs + `22/22` negative/regression checks on BOTH staged trees (`rf_sync+early4` and `rf_sync+early4+dsp_mult`, nested path up to 231 chars) |
| **Production — Final top (peer branch `feat/007-static-system`)** | `rtl/top/processor.vhd` | *(absent on `origin/main` at `fc4fef9`)* | **PENDING** — committed workflows strictly require `rtl/top/processor.vhd` by default and fail clearly with exit code `2` (`run_program.py` / `run_suite.py`) or `compile: missing source rtl/top/processor.vhd` (`run_tests.py`) until `feat/007-static-system` is merged |

> **Rerun requirement upon merging `feat/007-static-system`:** Once `rtl/top/processor.vhd` merges to `main`, omit `--top-source` and `CPU_TOP_OVERRIDE` completely, rerun the full suite across all three ALU variants, registered tests, direct processor check, and waveform check on the merged production source, and record its final SHA-256 separately from the provisional results above.

---

## 2. Environment and Exact Tool Versions

| Tool | Version | Notes |
| :--- | :--- | :--- |
| **ModelSim** | ModelSim Intel FPGA Starter Edition `2020.1` (`2020.02 Feb 28 2020`, `vsim.exe`) | RTL compiled with `-93 -check_synthesis`; testbenches compiled with `-2008`. Waveform & program CLI use `-voptargs=+acc` for full RF/RAM visibility. Registered `tb_cpu_*` tests also pass under `scripts/modelsim/runner.tcl` without `-voptargs=+acc` (VHDL-2008 external names preserved statically). |
| **Python** | `3.12.12` (stdlib only for all `scripts/cpu/` and `experiments/system_checks/` CLIs) | Assembler unit tests: `20/20 OK`. |
| **Quartus Prime (compatibility check only)** | `25.1std.0 Build 1129 10/21/2025 SC Lite Edition` (`quartus_map`) | Optional compatibility check per `antigravity.md` A5 (`--analysis_and_elaboration`, Cyclone V `5CEBA4F23C7`, top `processor`): **0 errors, 2 warnings** (no independent fit performed). |

---

## 3. PR #8 Review Findings — Root Causes, Fixes, and Before/After Evidence

All five findings from the independent review of `7f263e0` were investigated, fixed without modifying production RTL, and verified with automated regression tests:

| # | Finding | Root Cause on `7f263e0` | Fix Implemented | Before (on `7f263e0`) | After (Verified) |
| :-: | :--- | :--- | :--- | :--- | :--- |
| **1** | **Prevent loss of user files** | `run_program.py` accepted any `--run-dir` and called `shutil.rmtree(run_dir)` before validation; `run_suite.py` deleted `prep_dir`/`neg_root` without validating manifest IDs. | Removed all `shutil.rmtree` calls from `run_program.py`, `run_suite.py`, and `run_processor_direct.py`. Added strict `validate_output_dir` (must stay strictly under resolved `build/phase2c/`, rejects root itself, `..` traversal, and symlinks/Windows junctions via `os.lstat` reparse check), validates all CLI/manifest inputs first, and allocates a fresh unique owned child directory (`exist_ok=False`) per run. | Arbitrary `--run-dir` erased pre-existing directories before input validation. | `F1_rundir_outside_root` (exit `2`, marker intact), `F1_rundir_root_and_traversal` (exit `2`), `F1_junction_link_escape_rejected` (exit `2`, marker intact), `F1_caller_dir_marker_preserved` (marker intact across both invalid & valid runs). |
| **2** | **Waveform & demo false passes + spaces in repo path** | `check_wave_paths.tcl` and `demo_wave.do` passed full paths in `-gIMAGE_FILE`/`-gTRACE_FILE`/`-gSTIM_FILE` (causing `vsim-3351` when repo path contained spaces), ignored `tb_result.txt`/assertions/timeouts, and `demo_wave.do` did not restore GUI `pwd` on errors or fail on missing `DEMO_STIM`. | Stage local simple names (`j1.mem`/`program.mem`, `trace.log`/`demo_trace.log`, `wave.stim`/`program.stim`) inside a fresh unique dir after `cd`; require `BreakOnAssertion 2`, fresh exact `PASS wave_check`/`PASS demo_wave` marker, and halted `SUMMARY`; fail if `DEMO_STIM`/`WAVE_CHECK_STIM` is set but missing; unload sim (`quit -sim`) and restore `pwd` on any error. | `vsim-3351`, `IMAGE ERROR`, timeout, `TB_RESULT: FAIL wave_check`, yet `check_wave_paths.tcl` printed `PASS` and exited `0`. | `11/11` checks pass from normal root AND a repo copy with spaces in its path: J1 & stimulated J4 pass (`0` `vsim-3351`, `0` errors); missing stim, unfired stim, and malformed image fail cleanly; `demo_wave.do` restores `pwd` on both pre-`cd` and post-`cd` errors. |
| **3** | **Exact ordered WB sequence check** | `tb_cpu_program.vhd` logged `WB` events but checked only selected final registers (`REG`), letting extra writes (e.g., `OUT` writing `R7`) or reordered/overwritten writes pass. | Added `CHECK_WBS` and `WB <rd> <hex32>` exact-length ordered sequence checking in `tb_cpu_program.vhd` (including exact-0 writes), extended `isa_ref.py` to emit `CHECK_WBS` for `P9`, and populated exact `wb_writes` for `J1–J5` and every directed case in `manifest.json`. | Mutated backend (`rf_we` enabled on `OUT` -> `R7`) passed J2 with 10 writes instead of 7 (`R7=3,12,15` at cyc 18–20). | `F3_extra_wb_on_out` caught at `cyc=18`: `unexpected extra WB #7 R7=00000003 (expected 7 total)`. Plus `F3_wb_extra_rejected`, `F3_wb_missing_rejected`, `F3_wb_reordered_rejected`, `F3_wb_overwritten_rejected`, and `F3_zero_wb_exact_pass` (`wb_wr=0`) all pass. |
| **4** | **Full halt quiet window, required stimuli, non-empty expect** | `tb_cpu_program.vhd` only checked `obs_halted` (so `MAX_CYCLES=22, QUIET_AFTER_HALT=12` passed at cycle 21 with 0 quiet cycles), ignored halt drops without reset, never checked that stimuli fired, and accepted empty expect files. | Required `QUIET_AFTER_HALT` consecutive verified quiet cycles after halt (`INCOMPLETE HALT QUIET WINDOW` on budget exhaustion), rejected halt drop without reset, reset per-boot halt state on legal warm reset, failed checked/required runs when any stimulus never fires (reporting exact directive), and rejected empty/comment-only expect files while keeping `--observe` clean. | J2 passed with `MAX_CYCLES=22, QUIET_AFTER_HALT=12`; J2 passed with `HW_ON_REDIRECT 555` despite 0 redirects. | `F4_short_halt_quiet_rejected` (exit `1`), `F4_halt_drop_without_reset` caught at `cyc=23`, `F4_unfired_stim_rejected` names `HW_ON_REDIRECT 555` (exit `1`), `F4_empty_expect_rejected` (exit `1`); `--observe` and `--observe --allow-timeout` preserved cleanly. |
| **5** | **Coverage accuracy, edge cases, & strict ALU equivalence** | Stolen port counted all `mem_read/mem_write` (passing `idle.asm` with `fetch_want_s=0`); Word 2 replay didn't tie to surviving header/address/retry/immediate; non-issue waits were lumped into `fetch_gaps`; `P7` lacked live pending-load warm reset; `P3` missed `(dir, count, prior_C)` pairs and full immediate `C,N,Z` checks; `run_suite.py` could equate two missing traces and omitted `ISSUE`/`MEM_RET`. | Probed `fetch_want_s='1' and fetch_grant_s='0' and (mem_read='1' or mem_write='1')`; tied Word 2 replay to surviving `(id_header, id_pc_p1)` + actual RAM retry grant + exact immediate (`REQ_W2_REPLAY_AT 015 0001`, `REQ_STOLEN_PORT_AT 100` on J5) and cleared on squash/reset; split `ctrl_waits` and `drain_waits` from pure `fetch_gaps`; added `P7_warm_reset_load` (`RST_ON_WB_LOAD 2 2`); expanded `P3_shifts` to all 24 `(dir, count, prior_C)` + bit-pattern checks verifying `Y,C,N,Z` immediately; fixed `p7_warm_reset.asm` comment (`302`) and J5 report text (`R0` -> `R1`); hardened `check_alu_equivalence` to require passed status, nonempty traces, halted `SUMMARY`, and per-cycle `ISSUE` + architectural event equality with exact first divergent cycle. | `idle.asm` passed `REQ_STOLEN_PORT` (`stolen_port=1` at `fetch_want_s=0`); two missing traces compared equal (`[] == []`). | `F5_idle_stolen_port_rejected` fails (`stolen_port=0`), `J5` passes at `w2_addr=015, imm=0001, ram_addr=100`; `P7_warm_reset_load` cancels live `wb_read_valid='1'` (`0xDEAD10AD`) at cyc 32 and retains `R4=0x00001234`; `P3_shifts` passes all 26 checks (`wb=63, outs=28`); `F5_equiv_guard_missing_div` rejects empty traces and divergent `ISSUE` cycles. |
| **6** | **Windows MAX_PATH in staged trees & distinct launch-error reporting** | On `34f5b29`, `allocate_fresh_run_dir` nested `{prefix}_{timestamp}_{pid}_{uuid}`, pushing negative runs inside `build/experiments/system/<variant>/tree` past 248–260 chars (`vlib-35`, `WinError 267`); `run_suite.py` labeled launch errors as `(unexpected pass!)`; `run_rtl_fault_checks.py` accepted bare nonzero exit on F1/F1b/F2. | Shortened allocated child names to `{safe_prefix[:3]}_{nonce}` while keeping full `prefix=` and `pid=` in `.phase2c_owned_run` (preserving validation, `exist_ok=False`, and zero deletions); removed unused `datetime` import; shortened negative subdir and wave/demo temp names; caught `OSError` and tool/vlib/transcript errors as distinct `LAUNCH_ERROR` status; updated all negative checks and all 5 RTL fault checks to require exact checker diagnostics and reject `LAUNCH_ERROR`; added `F6_nested_path_regression` and `F6_launch_error_distinct`. | In staged `rf_sync+early4` and `rf_sync+early4+dsp_mult` trees from a Windows path with spaces, negative checks hit `vlib-35` and `WinError 267`. | Both staged `rf_sync+early4` and `rf_sync+early4+dsp_mult` trees pass `run_suite.py --suite all` (`18/18` programs + `22/22` negative/regression checks, exit `0`, zero overrides) from a Windows checkout with spaces; `F6_nested_path_regression` and `F6_launch_error_distinct` pass; `5/5` RTL fault checks enforce exact diagnostics. |

---

## 4. One-Command Workflows, Exit Codes, and TA Program Loading

### 4.1 Single Program Runner (`scripts/cpu/run_program.py`)

Runs any named `.asm` or `.mem` file (including paths containing spaces) through `assembler/assembler.py` -> fresh owned child directory under `build/phase2c/` -> `mem_image_pkg.read_image` -> `cpu_system(SIM_LOAD => true)` + one `unified_ram`. Never deletes or overwrites caller-supplied directories.

**Exit codes:**
- `0` — `PASSED` (checked mode) or `OBSERVED` (`--observe` mode) or bounded non-halting `TIMEOUT` when `--allow-timeout` is explicitly supplied
- `1` — `FAILED` (assembly error, malformed `.mem`, compile error, empty expectation file, unfired stimulus, incomplete halt quiet window, or event/terminal check mismatch)
- `2` — `USAGE / MISSING SOURCE` (e.g., `rtl/top/processor.vhd` absent without `--top-source`, or invalid `--run-dir` outside `build/phase2c/`, root itself, traversal, or symlink/junction escape)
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
#   RESULT : OBSERVED (exit=0) cycles=34 halted=true issues=10 outs=3 mem_wrs=0 out_port=0x0000000F sp=0xFFF ccr=000
```

**Bounded Non-Halting Demo Example (`--allow-timeout`):**

```powershell
python scripts/cpu/run_program.py verification/programs/phase2c/p8_inf_loop.asm --observe --allow-timeout --max-cycles 40 --top-source build/processor.vhd
# Output:
#   RESULT : TIMEOUT (exit=0) cycles=40 halted=false issues=13 outs=0 mem_wrs=0 out_port=0x00000000 sp=0xFFF ccr=000
```

### 4.2 Full Suite & Cross-ALU Runner (`scripts/cpu/run_suite.py`)

```powershell
# Full suite (18 programs: J1-J5, P1-P9 incl. P7_warm_reset_load, + 21 P8/PR8 negative/regression checks) + 3-ALU comparison:
python scripts/cpu/run_suite.py --suite all --compare-alus --top-source build/processor.vhd
# Exit code: 0 (OVERALL RESULT: PASS)
```

### 4.3 Core Regression Runner (`scripts/run_tests.py`)

Registered deterministic `tb_cpu_j1`..`tb_cpu_j5` in `verification/integration/cpu/tests.tcl` using `runner::test` with a `-setup` hook (`scripts/cpu/prepare_runner_fixture.py`) that generates `program.mem`, `program.expect` (including exact `CHECK_WBS`, `REQ_W2_REPLAY_AT`, `REQ_STOLEN_PORT_AT`), and `program.stim` inside each runner working directory from a clean checkout.

| Check | Command | Result |
| :--- | :--- | :--- |
| **Assembler baseline** | `python -m unittest discover -s assembler/tests -p "test_*.py" -v` | `20/20 OK` |
| **Missing prod top guard** | `python scripts/run_tests.py run tb_cpu_j1` (no env override) | Exit `1`: `RUNNER-TEST: tb_cpu_j1 FAIL compile: missing source rtl/top/processor.vhd` |
| **Full regression (temporary top)** | `$env:CPU_TOP_OVERRIDE="build/processor.vhd"; python scripts/run_tests.py all` | **`30 passed, 0 failed, 30 selected` (`RESULT OK`)** |

---

## 5. Program Suite Coverage (`J1–J5`, `P1–P9`, All 29 Mnemonics + 3 Spares)

### 5.1 Case Results Summary (Provisional Temporary `build/processor.vhd`, Production `logic` ALU)

Every case below enforces exact ordered `WB` (`CHECK_WBS`), `OUT` (`CHECK_OUTS`), `MEM_WR` (`CHECK_MEM_WRS` where applicable), final registers, `SP`, `CCR`, required stimuli fired, and a complete 12-cycle consecutive post-halt quiet window (`quiet_cycles=12`):

| Case | Suite | Cycles | Issues | WBs | OUTs | MEM_WRs | Load Stalls | Pure Fetch Gaps | Final SP | Final CCR (`CNZ`) | Result |
| :--- | :--- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | :---: | :---: | :---: |
| `J1` | shared | 39 | 7 | 4 | 1 | 1 | 1 | 11 | `FFF` | `100` | **PASS** |
| `J2` | shared | 34 | 10 | 7 | 3 | 0 | 0 | 5 | `FFF` | `000` | **PASS** |
| `J3` | shared | 38 | 7 | 2 | 1 | 1 | 0 | 9 | `FFF` | `000` | **PASS** |
| `J4` | shared | 61 | 12 | 3 | 1 | 2 | 0 | 14 | `FFF` | `000` | **PASS** |
| `J5` | shared | 30 | 4 | 3 | 1 | 0 | 1 | 6 | `FFF` | `000` | **PASS** |
| `P1_all_29` | extended | 110 | 42 | 20 | 5 | 4 | 1 | 35 | `FFF` | `000` | **PASS** |
| `P1_spares` | extended | 28 | 6 | 1 | 1 | 0 | 0 | 3 | `FFF` | `100` | **PASS** |
| `P2_alu_io` | extended | 114 | 43 | 15 | 10 | 0 | 0 | 43 | `FFF` | `101` | **PASS** |
| `P3_shifts` | extended | 421 | 207 | 63 | 28 | 0 | 0 | 169 | `FFF` | `000` | **PASS** |
| `P4_branches_squash` | extended | 84 | 21 | 8 | 1 | 2 | 0 | 34 | `FFF` | `000` | **PASS** |
| `P5_stack_fwd` | extended | 124 | 54 | 35 | 10 | 6 | 9 | 42 | `FFF` | `000` | **PASS** |
| `P6_interrupts` | extended | 147 | 43 | 18 | 3 | 6 | 0 | 44 | `FFF` | `000` | **PASS** |
| `P7_out_hold` | extended | 34 | 10 | 5 | 2 | 0 | 0 | 5 | `FFF` | `000` | **PASS** |
| `P7_warm_reset` | extended | 77 | 20 | 11 | 3 | 2 | 2 | 31 | `FFF` | `000` | **PASS** |
| `P7_warm_reset_load` | extended | 80 | 21 | 11 | 3 | 2 | 4 | 30 | `FFF` | `000` | **PASS** |
| `P8_reloc` | extended | 27 | 4 | 3 | 1 | 0 | 0 | 4 | `FFF` | `000` | **PASS** |
| `P9_seed_20261` | p9 | 414 | 229 | 154 | 12 | 22 | 11 | 141 | `FFF` | `010` | **PASS** |
| `P9_seed_20262` | p9 | 462 | 243 | 163 | 12 | 21 | 8 | 162 | `FFF` | `000` | **PASS** |

*Note on `P9` seeds:* Generated deterministically via `scripts/cpu/isa_ref.py` (`seed=20261`: 154 exact WB events; `seed=20262`: 163 exact WB events) with every register initialized before use and checked against the independent pure-Python golden ISA simulator (`WB` sequence, `OUT` sequence, `MEM_WR` address/data sequence, all 8 final registers `R0–R7`, `SP`, and `CCR`).

### 5.2 Mnemonic & Reserved-Opcode Coverage Matrix (All 29 Legal + 3 Reserved)

| Opcode | Mnemonic | Proving Programs | Key Architectural Behaviors Verified |
| :---: | :--- | :--- | :--- |
| `00` | `NOP` | `P1_all_29`, `P4_branches_squash`, `P7_out_hold`, `P7_warm_reset_load`, `P9_*` | Inert 1-word op; preserves registers, flags, `OUT.port` |
| `01` | `HLT` | All 18 halting cases | Freezes fetch & issue; full 12-cycle consecutive post-halt quiet window (`ram_we=0`, `out_we=0`, `rf_we=0`, `issue=0`, `fsm_push=0`) with halt-drop rejection |
| `02` | `SETC` | `J1`, `P1_all_29`, `P1_spares`, `P2_alu_io`, `P3_shifts`, `P4_branches_squash`, `P6_interrupts` | Sets `C=1` without altering `N`/`Z` |
| `03` | `NOT` | `P1_all_29`, `P2_alu_io`, `P9_*` | Bitwise complement; updates `N,Z`, preserves `C` |
| `04` | `INC` | `J4`, `P1_all_29`, `P2_alu_io`, `P6_interrupts`, `P9_*` | `+1` wrap `0xFFFFFFFF -> 0x00000000` sets `C=1, Z=1` |
| `05` | `IN` | `P1_all_29`, `P2_alu_io` | Captures external `in_port` (`0x12345678`) into GPR without touching flags |
| `06` | `OUT` | All 18 cases; repeated identical `OUT` in `P7_out_hold` | Strobes `out_we`, latches `out_port`, holds across idle/stalls/ALU/halt, counts repeated equal `OUT` twice, emits zero WB events |
| `07` | `MOV` | `P1_all_29`, `P2_alu_io`, `P3_shifts`, `P5_stack_fwd`, `P9_*` | Register copy; flags unchanged; `R0` writable |
| `08` | `ADD` | `J2`, `P1_all_29`, `P2_alu_io`, `P5_stack_fwd`, `P9_*` | `C,N,Z` on overflow/wrap/negative/zero; EX1/EX2/WB forwarding |
| `09` | `SUB` | `J1`, `P1_all_29`, `P2_alu_io`, `P5_stack_fwd`, `P9_*` | Carry = not-borrow (`a >= b => C=1`; `a < b => C=0`) |
| `0A` | `AND` | `P1_all_29`, `P2_alu_io`, `P9_*` | Bitwise AND; updates `N,Z`, preserves `C` |
| `0B` | `CMP` | `P1_all_29`, `P2_alu_io`, `P3_shifts`, `P4_branches_squash` | Non-writing subtraction setting `C,N,Z` (`a-b` unsigned borrow & zero/sign) |
| `0C` | `SWAP` | `J2`, `P1_all_29`, `P5_stack_fwd`, `P6_interrupts`, `P9_*` | Atomic 2-step micro-op; exact 2-WB order `(rd, Rb)` then `(rb, Ra)`; HWINT deferred past step 0/1 |
| `0D` | `PUSH` | `P1_all_29`, `P5_stack_fwd`, `P9_*` | Post-decrement `M[SP] <= R`, `SP <= SP - 1` |
| `0E` | `POP` | `P1_all_29`, `P5_stack_fwd`, `P9_*` | Pre-increment `SP <= SP + 1`, `R <= M[SP+1]`, load-use stall on dependent consumer |
| `0F` | `RET` | `J3`, `P1_all_29`, `P4_branches_squash`, `P5_stack_fwd`, `P6_interrupts`, `P9_*` | Pops return PC; does NOT restore CCR or clear `in_isr_r` when used inside ISR (`P6_interrupts`) |
| `10` | `RTI` | `J4`, `P1_all_29`, `P6_interrupts` | Pops return PC, restores saved CCR (`restore_rti`), clears `in_isr_r` |
| `11` | `INT` | `P1_all_29`, `P6_interrupts` | Both indices verified: `INT 0 -> M[2]` and `INT 1 -> M[3]`, saves PC & CCR |
| `12` | `IADD` | `J3`, `J4`, `J5`, `P1_all_29`, `P2_alu_io`, `P6_interrupts`, `P9_*` | 2-word sign-extended 16-bit immediate add (`+` and `-` offsets), Word 2 replay after stall (`J5`) |
| `13` | `LDM` | All 18 cases | 2-word sign-extended 16-bit immediate load; `R0` write verified (`P5_stack_fwd`, `P9_*`) |
| `14` | `SHR` | `P1_all_29`, `P3_shifts`, `P9_*` | Logical shift right; full matrix for both initial carries (`C=0, C=1`) × counts `0, 1, 31, 32, 33, 65535` + bit-pattern checks verifying `Y, C, N, Z` immediately (`count=0` preserves `C`; `1..31` shifts out `a(cnt-1)`; `count>=32` clears `Y=0, C=0, Z=1`) |
| `15` | `SHL` | `P1_all_29`, `P3_shifts`, `P9_*` | Logical shift left; full matrix for both initial carries (`C=0, C=1`) × counts `0, 1, 31, 32, 33, 65535` + bit-pattern checks verifying `Y, C, N, Z` immediately (`count=0` preserves `C`; `1..31` shifts out `a(32-cnt)`; `count>=32` clears `Y=0, C=0, Z=1`) |
| `16` | `LDD` | `J1`, `J5`, `P1_all_29`, `P5_stack_fwd`, `P7_warm_reset`, `P7_warm_reset_load`, `P9_*` | Base + offset load; load-use stall + Word 2 replay + live WB load cancelled by warm reset |
| `17` | `STD` | `J1`, `P1_all_29`, `P4_branches_squash`, `P5_stack_fwd`, `P7_warm_reset`, `P7_warm_reset_load`, `P9_*` | Base + offset store; squashed wrong-path `STD` never writes RAM (`P4_branches_squash`) |
| `18` | `JZ` | `J1`, `P1_all_29`, `P2_alu_io`, `P3_shifts`, `P4_branches_squash`, `P9_*` | Taken & not-taken; clears `Z` only, leaving `C,N` untouched |
| `19` | `JN` | `P1_all_29`, `P2_alu_io`, `P3_shifts`, `P4_branches_squash` | Taken & not-taken; clears `N` only, leaving `C,Z` untouched |
| `1A` | `JC` | `P1_all_29`, `P2_alu_io`, `P3_shifts`, `P4_branches_squash`, `P6_interrupts` | Taken & not-taken; clears `C` only, leaving `N,Z` untouched |
| `1C` | `JMP` | `P1_all_29`, `P3_shifts`, `P4_branches_squash`, `P6_interrupts`, `P8_inf_loop` | Unconditional redirect; squashes younger wrong-path ops; HWINT during redirect (`P6_interrupts`) |
| `1D` | `CALL` | `J3`, `P1_all_29`, `P4_branches_squash`, `P5_stack_fwd`, `P6_interrupts`, `P9_*` | Pushes `PC+2`, redirects to target, squashes wrong-path ops |
| `1B`, `1E`, `1F` | *Reserved spares* | `P1_spares` (raw `.mem` image) | All 3 reserved opcodes with nonzero `rd/ra/rb/idx` execute as 1-word inert ops preserving `R1` and `C=1` with 0 spurious WBs |

### 5.3 Hazard, Microarchitecture, and Ownership Evidence

| Mechanism | Proving Cases | Observed Proof |
| :--- | :--- | :--- |
| **EX1/EX2/WB forwarding (incl. `SWAP` & `R0`)** | `J2`, `P5_stack_fwd`, `P9_seed_20261`, `P9_seed_20262` | `J2` runs `ADD -> SWAP -> ADD` back-to-back with `0` load stalls and exact 7-event WB sequence `(1,7),(2,3),(3,5),(1,12),(1,3),(2,12),(5,15)`; `P5_stack_fwd` verifies EX1/EX2/WB bypasses on `R0` and non-`R0` (`wb=35`). |
| **Load-use stalls vs. pure fetch gaps vs. control/drain waits** | `J1`, `J5`, `P5_stack_fwd`, `P9_*` | `tb_cpu_program` cleanly partitions non-issue cycles into `load_stalls`, `ctrl_waits` (vector read, PC/return reply, `mem_return_req`, `branch_redirect`), `drain_waits` (`fsm_push`, `sw_pending`, `HLT`/`INT` drain, HW drain), and pure `fetch_gaps`. `J5`: `stl=1, gap=6, ctrl=2, drain=5`. |
| **Word 2 replay & stolen fetch port** | `J5` (`LDD R0,0(R2) -> IADD R1,R0,1`), `J1`, `P5_stack_fwd`, `P9_*` | `J5` explicitly checks `REQ_LOAD_STALL`, `REQ_W2_REPLAY_AT 015 0001`, and `REQ_STOLEN_PORT_AT 100`. Trace at cycle 9 proves `STOLEN_PORT ram_addr=100 fetch_addr=016 mem_rd='1'` (`fetch_want_s='1', fetch_grant_s='0'`) and `W2_REPLAY w2_addr=015 imm=0001` (`OUT=0x2B`). `idle.asm` (`fetch_want_s='0'`) fails `REQ_STOLEN_PORT` with `stolen_port=0`. |
| **Branch / CALL / RET squash** | `J3`, `P4_branches_squash` | Wrong-path `STD`, `PUSH`, `LDM`, `OUT`, `SETC`, and `HLT` behind taken `JZ/JN/JC/JMP/CALL/RET` emit zero RAM writes, zero WBs, zero `OUT` strobes, and never halt. |
| **Interrupt priority, deferral & flag restore** | `J4`, `P6_interrupts` | `J4` proves HWINT mid-program saves `PC` & restores `C,N,Z` on `RTI`. `P6_interrupts` proves `INT 0` (`M[2]`), `INT 1` (`M[3]`), HWINT latched during ISR waits until `RTI` (not preempted by plain `RET`), HWINT during `SWAP` step 0 completes both steps first, and HWINT during taken `JMP` saves target `0x023` (`pushes=5, rtis=5, rets=1, redirects=3, wb=18`). |
| **Held `OUT.port` & warm reset (store + pending load)** | `P7_out_hold`, `P7_warm_reset`, `P7_warm_reset_load` | `P7_out_hold` verifies `out_port` retains `0x77` across `NOP`/ALU/load/halt (`outs=2`). `P7_warm_reset` cancels store #3 (`M[0x302]`) on warm reset (`RST_ON_MEM_WR 3 2`), preserving `M[0x300..0x301]` and sentinel `0x55AA55AA`. `P7_warm_reset_load` triggers warm reset on live pending WB load response (`RST_ON_WB_LOAD 2 2` at cyc 32, `wb_rd=R4`, `ram_q=0xDEAD10AD`), proving `wb_read_valid`/`rf_we` are suppressed, `0xDEAD10AD` never reaches WB, `R4` retains `0x00001234` across reboot, and committed RAM persists without reload. |

---

## 6. Cross-ALU Equivalence (`logic` vs. `dsp_mult` vs. `dsp_rotate`)

Each run compiled **exactly one** `execute_alu` source (guarded by `build_rtl_sources` in `scripts/cpu/run_program.py`) and logged its full path and SHA-256. `check_alu_equivalence` enforces that every compared case passed, produced a nonempty trace ending in a `halted=true` `SUMMARY`, and matched line-for-line across all per-cycle `ISSUE`, `WB`, `OUT`, `MEM_WR`, `FSM_PUSH`, `RESTORE_RTI`, `MEM_RET`, `REDIRECT`, `W2_REPLAY`, `STOLEN_PORT`, `HALTED`, and `SUMMARY` records:

| ALU Variant | Source Path | SHA-256 | Passed | Equivalence vs. `logic` |
| :--- | :--- | :--- | :---: | :--- |
| `logic` (production default) | `rtl/execute/execute_alu.vhd` | `2b0589c79f7f46efce9954cb6f43b586f74f60db1e04ece610f345fcc00204ae` | **18/18** | Reference baseline |
| `dsp_mult` | `experiments/execute/candidates/execute_alu_dsp_mult.vhd` | `f002057038dd41c444204491a2127d3c3bcef1ec0cbd136c6cfd6abf9d560533` | **18/18** | **100% identical** per-cycle `ISSUE`, `WB`, `OUT`, `MEM_WR`, control/interrupt events, and `SUMMARY` across all 18 completed passed programs (including all 26 `P3_shifts` edge cases) |
| `dsp_rotate` | `experiments/execute/candidates/execute_alu_dsp_rotate.vhd` | `1a168c9d4c4ec2228f888aa64c241feb7e1b51523468d024e5f5332df90c427e` | **18/18** | **100% identical** per-cycle `ISSUE`, `WB`, `OUT`, `MEM_WR`, control/interrupt events, and `SUMMARY` across all 18 completed passed programs |

---

## 7. Direct Production `processor` Entity Check (`SIM_LOAD => false`)

`experiments/system_checks/run_processor_direct.py` + `verification/integration/cpu/tb_cpu_processor_direct.vhd` instantiate **`entity work.processor`** directly (external pins `clk, rst, hwint, in_port, out_port` only — `SIM_LOAD => false`, zero loader ports):

- **Command:** `python experiments/system_checks/run_processor_direct.py --top-source build/processor.vhd`
- **Mechanism:** Allocates a fresh owned run directory under `build/phase2c/processor_direct/`, zero-fills and deposits `j2.asm` into `/tb_cpu_processor_direct/dut/u_system/u_ram/ram` during active `rst='1'`, releases reset, and compares `out_port` against `cpu_system(SIM_LOAD => true)`.
- **Result:** Direct `processor` `out_we` strobes and external `out_port` pin transitions both equal `['00000003', '0000000C', '0000000F']` — **PASS** (exact match).

---

## 8. ModelSim Waveform `.do` Demo & Batch Path Verification (Including Repo Paths with Spaces)

Files under `scripts/cpu/`:
- `scripts/cpu/demo_wave.do` — Stages `.asm`/`.mem`, optional `DEMO_STIM`, and optional `DEMO_EXPECT` under simple local filenames inside a fresh unique directory under `build/phase2c/demo_wave/`. Fails explicitly if `DEMO_STIM` is set but missing (no silent fallback). Requires `BreakOnAssertion 2`, fresh `PASS demo_wave` marker, and halted `SUMMARY`. On any error, unloads any partial simulation (`quit -sim`) and restores the caller's working directory.
- `scripts/cpu/wave_course.do` — Exact 16 course signals (`CLK`, `Reset`, `Interrupt`, `IN.port`, `OUT.port`, `PC (fetch_pc_r)`, `SP`, `Flags (C,N,Z)`, `R0–R7`).
- `scripts/cpu/wave_debug.do` — Separate 27-signal diagnostic view.
- `scripts/cpu/check_wave_paths.tcl` — Uses local `j1.mem`, `trace.log`, optional `wave.stim` inside a fresh unique work directory under `build/phase2c/wave_check/`. Requires clean simulation completion + exact fresh `PASS wave_check` marker + halted `SUMMARY` + all 16 course and 27 debug paths resolved via `find signals` and `examine`.

**Verified Matrix (normal repo root AND temporary repo copy with spaces in its path):**
- `check_wave_paths.tcl` from normal repo root (J1): **PASS** (`0` errors, `0` `vsim-3351`, `16+27` paths resolved at `41366 ns`)
- `check_wave_paths.tcl` from repo path with spaces — J1: **PASS** (`0` errors, `0` `vsim-3351`)
- `check_wave_paths.tcl` from repo path with spaces — stimulated J4 (`HW_ON_ISSUE_NEXTPC 013` in filename with spaces): **PASS** (`0` errors, `0` `vsim-3351`)
- `check_wave_paths.tcl` negative (missing `WAVE_CHECK_STIM`, unfired stimulus on J2, malformed `.mem`): **ALL 3 REJECTED** (exit `1`, `WAVE-CHECK FAIL`, never prints `PASS`)
- `demo_wave.do` from repo path with spaces — J1 (`R5=0000002A`) and stimulated J4 (`R1=00000009`): **BOTH PASS** (`0` `vsim-3351`)
- `demo_wave.do` negative from repo path with spaces (missing `DEMO_STIM` pre-`cd` AND malformed `.mem` post-`cd`): **BOTH FAIL CLEANLY AND RESTORE `pwd`**
- *Note:* `demo_wave.do` was exercised end-to-end in `vsim -c` batch mode (`[batch_mode]` skips GUI-only `wave` window commands while running full compile, load, simulation, marker/summary checks, and error-path `pwd` restoration); interactive ModelSim GUI rendering uses the same verified 16+27 signal paths from `wave_course.do`/`wave_debug.do`.

---

## 9. Negative Tests & Isolated Fault Injection Evidence

### 9.1 P8 + PR8 Review Negative & Regression Checks (`scripts/cpu/run_suite.py`)

All **23/23** checks pass (`19` negative rejections + `4` positive regression checks; `22/22` when `rtl/top/processor.vhd` is present because `P8_missing_prod_top` is skipped):
- Core P8 (`8/8`): `P8_malformed_mem`, `P8_invalid_asm`, `P8_wrong_expected_out`, `P8_missing_write`, `P8_hidden_extra_write`, `P8_infinite_loop_timeout` (exit `3`), `P8_path_with_spaces` (`POS`), `P8_missing_prod_top` (exit `2`, runs when `rtl/top/processor.vhd` absent).
- Finding 1 (`4/4`): `F1_rundir_outside_root`, `F1_rundir_root_and_traversal`, `F1_caller_dir_marker_preserved`, plus standalone `F1_junction_link_escape_rejected` (Windows `mklink /J` junction rejected with exit `2`, marker intact).
- Finding 3 (`5/5`): `F3_wb_extra_rejected`, `F3_wb_missing_rejected`, `F3_wb_reordered_rejected`, `F3_wb_overwritten_rejected`, `F3_zero_wb_exact_pass` (`POS`, `wb_wr=0`).
- Finding 4 (`3/3`): `F4_short_halt_quiet_rejected` (J2 `MAX_CYCLES=22, QUIET_AFTER_HALT=12`), `F4_unfired_stim_rejected` (J2 + `HW_ON_REDIRECT 555`), `F4_empty_expect_rejected`.
- Finding 5 (`2/2`): `F5_idle_stolen_port_rejected` (`idle.asm` fails `REQ_STOLEN_PORT` with `stolen_port=0`), `F5_equiv_guard_missing_div` (rejects empty traces and divergent `ISSUE` cycles).
- Finding 6 (`2/2`): `F6_nested_path_regression` (`POS`, runs positive + negative checked J2 inside `nested exp with spaces/rf_sync+early4+dsp_mult/tree`, verifying short child dir `<=12` chars and preserved full `prefix=` in `.phase2c_owned_run`), `F6_launch_error_distinct` (`POS`, verifies unlaunchable `vsim` returns distinct `status=LAUNCH_ERROR`).

### 9.2 Isolated Mutated-RTL Fault Injection (`experiments/system_checks/run_rtl_fault_checks.py`)

Mutated temporary copies were created strictly under a fresh directory in `build/phase2c/faults/` (zero tracked files modified):

| Injected RTL Fault | Target Case | Exact First Failing Trace | Result |
| :--- | :--- | :--- | :---: |
| `F1_unlatched_out` (`out_port <= raw_out`) | `P7_out_hold` | `CHECK FAILED: reset: out_port must reset to 0: got x"XXXXXXXX", expected x"00000000"` | **CAUGHT** |
| `F1b_midrun_out` (`out_port <= 0 when rst='1' else raw_out`) | `P7_out_hold` | `CHECK FAILED: cpu_P7_out_hold cyc=0: held out_port mismatch: got x"XXXXXXXX", expected x"00000000"` | **CAUGHT** |
| `F2_rogue_ram_write` (1-cycle rogue write to `0xD00 = 0xBAD00D00`) | `J1` | `CHECK FAILED: cpu_J1 cyc=4 MEM_WR #0 addr: got x"D00", expected x"104"` | **CAUGHT** |
| `F3_extra_wb_on_out` (`rf_we` enabled on `OUT` writing `R7` in isolated `cpu_backend.vhd` copy) | `J2` | `CHECK FAILED: cpu_J2 cyc=18 fetch_pc=01E: unexpected extra WB #7 R7=00000003 (expected 7 total)` | **CAUGHT** |
| `F4_halt_drop_without_reset` (`halted` drops to `'0'` after 2 halted cycles without reset) | `J2` | `CHECK FAILED: cpu_J2 cyc=23: halted dropped to '0' without reset` | **CAUGHT** |
| Clean rerun on unmodified sources | `P7_out_hold`, `J1`, `J2` | All 3 clean reruns pass | **PASS** |

---

## 10. Remaining Limitations & Open Policy Items

1. **Final `rtl/top/processor.vhd` not yet merged:** All simulation evidence above is provisional against the verbatim `docs/phases/02C/interface.md` temporary extract (`build/processor.vhd`, SHA-256 `3224751ab9cc...`). Immediately after `feat/007-static-system` merges, rerun `python scripts/run_tests.py all`, `python scripts/cpu/run_suite.py --suite all --compare-alus`, `python experiments/system_checks/run_processor_direct.py`, and `vsim -c -do "do scripts/cpu/check_wave_paths.tcl"` with **zero top overrides** and report the merged production SHA separately.
2. **Interactive ModelSim GUI visual check:** `demo_wave.do` was verified end-to-end in `vsim -c` batch mode (including repo paths with spaces, stimulated J4, and error-path `pwd` restoration) and all 43 `wave_course.do`/`wave_debug.do` paths were verified via `find signals` + `examine`, but interactive GUI window rendering has not been launched in a desktop GUI session.
3. **Synchronous `OUT.port` reset to `0`:** Remains a documented team default pending TA confirmation (`interface.md` line 171).
4. **Nested software `INT`:** Unsupported under decision A04 and intentionally excluded from `P6_interrupts`.
5. **Time-0 `register_file` warnings:** ModelSim reports 4 expected `NUMERIC_STD.TO_INTEGER: metavalue detected, returning 0` warnings at `Time: 0 ps` because `register_file` has no bulk reset (decision A08). Zero warnings occur after time 0.
6. **Quartus 25.1std warning on `halted`:** Elaborating `processor` (`SIM_LOAD => false`) emits harmless `Warning (10036): object "halted" assigned a value but never read` in `cpu_system` (identical to the template in `interface.md`).
