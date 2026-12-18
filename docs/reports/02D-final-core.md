# Phase 2D: final core, optimization and verification

The processor now has three generics that choose the build: a synchronous register file in block RAM, a
shifter built from DSP multipliers and a 2-bit dynamic branch predictor. All three default to `false`, which
is the Phase 2C design. The release candidate is the `optimized` profile (register file and shifter
switched on). Its static build, the one that competes for the area ranking, uses **440 ALMs and 379
registers** at seed 1, against 622 ALMs and 651 registers for the reference profile. The predictor is the
bonus build and passes the same programs with the same committed results.

Results below were measured with Quartus Prime Lite 20.1.1 and ModelSim Intel FPGA Starter 2020.1. They are
development data: the official fit with Quartus 16.1.0.196 has not been run.

## 1. Revisions and tools

| Item | Value |
|---|---|
| Base | `origin/main` at `7ce25422ea826cda8c0b4327162ce763c2063296` (contains PR #9, `d544d50`) |
| Branch | `feat/009-final-core` |
| Tested revision | the working tree on `7ce2542` that this commit records; source digest `e0b50cb29d2e481eef4d06b77f454cd693cca3c314422a30180ea6b6d53ad076` over 174 files (rtl, scripts, verification, quartus, assembler, experiments; `.md` and `.csv` excluded) |
| Python | 3.11.4 |
| Simulator | ModelSim - Intel FPGA Starter Edition 2020.1 (vsim 2020.02) |
| Synthesis | Quartus Prime Lite 20.1.1 Build 720, device 5CSEMA5F31C6 |
| Not run | Quartus 16.1.0.196 (grading version); peer replay (optional) |

Compile order, for simulation and synthesis alike: [quartus/static/sources.txt](../../quartus/static/sources.txt).
The runner, the program bench, the wave scripts and the fitter all read this one file.

## 2. Architecture delta

The pipeline keeps its six stages (IF, ID, EX1, EX2, MEM, WB), the single synchronous RAM port, 12-bit
addresses, held OUT, writable R0, the stack pointer, the interrupt sequence, HLT and RTI. No stage, write port
or pin was added.

**Register file (`USE_SYNC_RF`).** Reference: an array of 8 x 32 registers with two combinational read ports
and a write-through bypass; EX1 chooses operands with `operand_select`. Synchronous: the array is read at the
ID-to-EX1 edge, which lets Quartus map it to block RAM. What that read cannot see is captured in the existing
ID/EX1 operand register and selected with code 10: the WB write of the same edge (both ports), the EX2 result
for a producer in EX2, and on port B the immediate, the CALL return address and, with the predictor, the
fall-through address F. The selects are remapped in ID ("early4": 00 array, 01 EX2, 10 captured, 11 WB), so
EX1 needs a 4-input multiplexer instead of `operand_select`. Issue timing is unchanged: every program has the
same cycle count in both profiles.

**Shifter (`USE_DSP_SHIFT`).** SHL multiplies by 2^count, SHR takes the high word of the product by
2^(32-count), in three DSP blocks. Counts of 32 or more give 0 with C = 0, count 0 keeps C, flags and all
other operations are unchanged. This is the `dsp_mult` candidate of Phase 2C, now selected by a generic
(the only change: the power-of-two decoder compares bits, to avoid a numeric_std warning before reset).

**Predictor (`ENABLE_DYNAMIC_PREDICTOR`).** Eight 2-bit counters (`rtl/fetch/branch_predictor.vhd`), reset
to 01, indexed by the header address P mod 8. Only JZ, JN and JC are predicted (never 0x1B, JMP, CALL, RET,
RTI or interrupts). The lookup happens in the cycle in which the branch's Word 2 is on the RAM output and the
branch issues. A taken prediction fetches T = Word 2 in that same cycle (if the port is busy, T is fetched by
the normal retry), and `id_next_pc` stays F = P+2. The decision travels with the branch through EX1 and EX2
and is cleared with it on a squash. In EX2 the backend redirects only if outcome and decision differ: to T
when taken, to F when not; F travels on the B operand path like a CALL's return address. The counter of P is
trained by the branch in EX2, from its current value, saturating; reset wins. A taken branch clears its
tested flag on a hit too; a flag write by the next instruction in EX1 wins the same bit; RTI's restore wins
over both. JMP and CALL keep their unconditional redirect.

For the final schematic, compared with the Phase 2C drawing:

- ID/EX1: the register file block becomes a RAM read at the edge (two M10K copies); the operand capture
  multiplexer in ID gains inputs `ex2_y` and `wb_data`; `operand_select` in EX1 is replaced by a 4-to-1 mux
  per operand.
- EX1: the shifter inside the ALU becomes a multiplier by a decoded power of two.
- IF: a small table block beside the fetch address multiplexer, read with `id_pc_p1 - 1`; the multiplexer
  gains the input `ram_q(11:0)`.
- EX2: the redirect logic compares outcome with the carried prediction and chooses between `ex2_imm` (T) and
  `ex2_b_low` (F); its training outputs go back to the table.

## 3. Source map

| File | Change |
|---|---|
| `rtl/top/processor.vhd` | three generics on `processor` and `cpu_system`, passed down by name; trace probes `bp_*` (internal signals, `bp_pc` simulation only) |
| `rtl/fetch/branch_predictor.vhd` | new: the table |
| `rtl/fetch/frontend/cpu_frontend.vhd` | lookup, steering of fetch to T, `id_pred` (generate `g_dynamic`) |
| `rtl/pipeline/backend/cpu_backend.vhd` | sync RF path (`g_rf_sync`, `g_select_sync`), prediction pipe and recovery (`g_branch_dynamic`), training outputs |
| `rtl/decode/register_file.vhd` | `SYNC_READ` generic: registered read outputs `qa_reg`, `qb_reg` |
| `rtl/execute/execute_alu.vhd` | `USE_DSP_SHIFT` generic: `g_logic_shift` or `g_dsp_shift` |
| `rtl/common/cpu_types_pkg.vhd` | table type, so benches can read the whole table |
| `quartus/static/build.py` | `--profile`, `--predictor`, generic and mapping checks |
| `scripts/cpu/run_program.py`, `run_suite.py`, `isa_ref.py` | profile and predictor selection, branch-event checks, static/dynamic comparison, program CSV, hardware interrupts in the ISA model |
| `scripts/cpu/wave_predict.do`, `demo_wave.do`, `check_wave_paths.tcl` | prediction waveform, profile selection |
| `verification/...` | new benches and programs, listed in section 6 |
| `experiments/release/` | release README, fit runner, mutant runner, CSVs |
| `experiments/system/compare.py` | variants now staged from the pinned Phase 2C revision |

## 4. Builds and how to switch

| Profile | `USE_SYNC_RF` | `USE_DSP_SHIFT` | Status |
|---|---|---|---|
| `reference` | false | false | fallback, Phase 2C behaviour |
| `optimized` | true | true | release candidate |
| `dsp_only` | false | true | documented contingency, not run |

Each generic is independent. To switch off only the register-file replication, set `USE_SYNC_RF => false`
(the array returns to logic, 256 registers, no M10K). To switch off only the DSP shifter, set
`USE_DSP_SHIFT => false` (logic barrel shifter, no DSP). In a Quartus project:
`set_parameter -name USE_SYNC_RF false`. With the scripts: `--profile` and `--predictor`
([experiments/release/README.md](../../experiments/release/README.md)).

## 5. Synthesis

Seed 1, default Quartus settings, no timing constraints:

| Profile | Predictor | ALMs | Registers | DSP | M10K | Memory bits | Fmax (MHz) | Hold slack (ns) | Checks |
|---|---|---|---|---|---|---|---|---|---|
| reference | static | 622 | 651 | 0 | 16 | 131072 | 91.65 | 0.137 | PASS |
| **optimized** | **static** | **440** | **379** | 3 | 18 | 131584 | 59.19 | 0.137 | PASS |
| optimized | dynamic (bonus) | 471 | 396 | 3 | 18 | 131584 | 58.20 | 0.171 | PASS |

Source: [experiments/release/fits.csv](../../experiments/release/fits.csv), written by
`python experiments/release/fits.py`; reports in `build/quartus/<profile>_<predictor>/` (not in Git).

Ranking is by ALMs, then registers, on the static build. The optimized static build saves 182 ALMs (29%) and
272 registers (42%) against the reference profile, for 3 DSP blocks and 2 M10K blocks. The predictor costs
31 ALMs and 17 registers on top of it (16 of them are the table). Earlier Phase 2C experiments reported medians of 619, 492 and
441 ALMs (reference, rf_sync+early4, rf_sync+early4+dsp_mult) over seeds 1 to 3; they were made with a
different thread setting and are only a comparison point.

**Mapping, checked by `build.py` on every build.**

- Register file, synchronous: two RAMs, `register_file:u_rf|altsyncram:regs_rtl_0` and `regs_rtl_1`, each
  8 x 32 simple dual port (one write port, one read port), type AUTO, placed in **2 M10K blocks, 512 bits**.
  Both are written by the single WB port (`rf_we`, `wb_rd`, `wb_data`); each serves one read port. The
  duplication is how a 2-read, 1-write memory maps onto simple-dual-port blocks; it costs no logic.
- Register file, reference: 256 registers in logic, one copy, no M10K.
- Program RAM: one 4096 x 32 simple-dual-port RAM in 16 M10K blocks in every build.
- DSP: **3 DSP blocks**, all inside `execute_alu`, only with `USE_DSP_SHIFT`. They implement the 32 x 32
  multiplication by a power of two. Nothing else uses DSP blocks.
- Predictor: `branch_predictor:\g_dynamic:u_bp`, 16 registers, only in the dynamic build. The static build has
  no table, lookup or recovery state: the generate blocks elaborate to constants.
- The synthesis parameter tables show the requested generic values at `processor` and at `cpu_system`.
- 67 pins in every build, no latch, no hold violation.

**Timing.** Without an SDC file the timing analyzer uses a 1 GHz default, so "timing requirements not met" is
expected. Fmax (slow, 85 C): 91.65 MHz reference, 59.19 MHz optimized static,
58.20 MHz optimized dynamic. There is no frequency target in this phase. The synchronous register file and the DSP shifter lengthen the EX1 path; the
predictor adds a combinational path from the RAM output (Word 2) to the RAM address. No pipeline stage was
added for timing, as required.

**Warnings**, the same in every build apart from generic-dependent names:

| Warning | Reason |
|---|---|
| Critical 169085, 15714: no pin locations, incomplete I/O assignments | no board pin file yet; needed before programming a board |
| Critical 332012, 332148: no SDC, timing not met | no clock constraint; see Timing |
| 10036 `halted` never read | a frontend status output that the benches observe; nothing in `cpu_system` reads it (the frontend's own state machine stops fetch), so synthesis removes it |
| 10036 `bp_pred`, `bp_miss` never read | trace probes for the benches; synthesis removes them |
| 10036 `rf_qa`/`rf_qb` or `rf_qa_reg`/`rf_qb_reg`, `ex1_pred` never read | outputs of the branch not selected by a generic |
| 18236, 292013 | number of processors not set; LogicLock licence notice |

**Caveats.** Quartus 20.1 is not the grading version. There is no RAM initialization file and no on-board
loader, so the `.sof` starts with an empty program RAM; programs are loaded only in simulation. Area moves by
a few ALMs between seeds and thread settings: the pinned Phase 2C tree (`d544d50`, staged
by `experiments/system/compare.py`) built the same way gives 614 ALMs, 653 registers and 91.42 MHz. The
reference profile has the same combinational ALUT count as that tree in every entity (815 in total); the difference of 8 ALMs and
2 registers is fitter packing, so the reference profile is functionally the Phase 2C design but not an
identical netlist.

## 6. Verification

All results below come from one batch on the final sources (logs in `build/evidence/p2d/final/`, not in
Git). The digest of the 174 source, script and bench files was the same before and after the batch
(`e0b50cb2...ad076`). Builds: optimized static (O-S), optimized dynamic (O-D), reference static (R-S),
reference dynamic (R-D).

**How a program is checked.** `run_suite.py` assembles each program, runs it on the chosen build, and checks:
- the OUT sequence, committed RAM writes, every register write in order, final registers, SP, CCR, pushes,
  RET/RTI counts and the halt, against `isa_ref.py` (an independent ISA model);
- in dynamic mode, every branch event (address, prediction, outcome, miss), replayed from the counters and
  compared with the model's table;
- the committed effects of the static and dynamic runs: they must be identical (cycle numbers removed);
- that the generics reached the DUT: the trace's `PROFILE` line, written from the elaborated units, must
  match the requested build.

In dynamic runs, the program bench also keeps a mirror of the table and compares it with the real table
after every edge.

| Check | Evidence | Builds | Result |
|---|---|---|---|
| D01 table | `tb_fe_branch_predictor`: model compare of all 8 entries after every edge, 64/64 (entry, state, direction) transitions, reset, saturation, same-cycle read/update, killed update, back-to-back updates, reset over update. Alias P / P+8 at system level: 10 programs have aliased sites, all checked against the model | unit; O-D | PASS |
| D02 sync register file | `tb_dm_register_file_sync` (every register on both ports, R0, same-edge write/read collision, random traffic); `tb_be_directed_opt`, `tb_be_random_2026{1,2}_opt` (forwarding, load-use, store, SWAP and interrupt at a SWAP boundary against the backend model); every program on O-S and O-D | unit; O-S, O-D | PASS |
| D03 DSP shifter | `tb_ex_execute_alu_dsp`: counts 0 to 40 and 63 to 65535 on 0, all ones, alternating and random words, both incoming C, and all other operations against the reference model; `tb_ex_alu_series_dsp`; P3_shifts | unit; O-S, O-D | PASS |
| D04 four pairs | D04_hand (the hand-traced sites P = 0x120 and Q = 0x133, counter values per visit); D04_pairs (JZ, JN and JC each through all four prediction/outcome pairs, a CMP producing the flag right before each branch, the tested flag cleared on a taken branch also on a hit, a flag written at the target surviving, branch right behind branch); a wrong-path SETC in D06 | O-S, O-D, R-S, R-D | PASS |
| D05 fetch | D05_fetch: Word 2 at port contention, retry after a lost request, dependent two-word load-use consumer, an unrelated branch, header at 0xFFF with F wrapping to 0x001 (raw `.word` fixture) | O-S, O-D | PASS |
| D06 wrong path | D06_wrong_path (generated by `gen_d06.py`): STD, PUSH, OUT, SETC, HLT, INT, SWAP and JN on the wrong path of a mispredicted taken branch and of a mispredicted not-taken one (8 F sites, 8 T sites); no effect of a squashed instruction, the survivor once, a squashed branch does not train | O-S, O-D | PASS |
| D07 no training | D07_no_train (JMP, CALL with link P+2, RET, RTI, software INT and the reserved word 0x1B at a branch's index, none trains); D07_int_predict (hardware interrupts fired on the issue of a predicted-taken and of a predicted-not-taken branch; resume address, single push, RTI restores CCR); P6_interrupts | O-S, O-D | PASS |
| D08 negative controls | 22 existing negatives (wrong OUT, missing or extra write, timeout, unfired stimulus, malformed image, run-directory guards...): 22/22 rejected. Release mutants m01 to m09 each caught by the intended check, control m00 clean; checker controls c00 to c12 (flipped prediction, missing event, wrong outcome, wrong address, static model on dynamic trace, wrong summary, differing committed OUT, missing trace, wrong OUT, missing RAM write, timeout, CSV marks the failure): 23/23 | O-S, O-D | PASS |
| D08 waves and loading | `check_wave_paths.tcl`: 16 course + 27 debug paths on every build, plus 24 prediction paths on O-D (16 on static builds); `demo_wave.do` on SORT8, O-D: PASS, 0 warnings | O-D, O-S, R-S | PASS |
| D09 fits and equivalence | three fits with all mapping checks (section 5); committed effects static = dynamic for 25/25 programs (optimized) and 2/2 (reference); 67 pins in every build (no debug pin); the program RAM is the only memory apart from the RF copies | all | PASS |
| Regression | `run_tests.py all`: 60/60; `selftest`: 25/25; assembler unit tests: 20 OK | all | PASS |
| Legacy ALU compare | `run_suite.py --suite all --compare-alus`: logic, dsp_mult and dsp_rotate 25/25 each, traces identical | R-S | PASS |
| Reference smoke | `tb_sys_*` (5 programs plus store hold and warm reset) on R-S, O-S and O-D; branch smoke on R-D; SORT8 and D04_hand on R-S and R-D | R-S, R-D | PASS |
| C5 clean copy | a copy of the tree without `build/`: assemble, SORT8 with `--expect` (O-D: 847 cycles, 24 misses as in the README), course program with `--observe`, demo wave, wave check, Quartus optimized static (440 ALMs, 379 registers, checks PASS) | O-S, O-D | PASS |
| C5 from a clone of the commit | clone of `5027533`: same commands and outputs as the clean copy; Quartus records revision `5027533` with no uncommitted source (addendum, section 10) | O-S, O-D | PASS |
| Quartus 16.1.0.196 | not available here | | UNRUN |
| `dsp_only` | qualified in the addendum, section 10 | D-S, D-D | PASS |
| Peer replay | optional, not available | | UNRUN |

The counts in this table are those of revision `5027533` (25 programs). The self-audit
([02D-audit.md](02D-audit.md)) added `D08_flag_squash`, `D09_fwd_priority` and `D10_hw_control`; on the
audited tree the suite passes 28/28 in optimized and dsp_only, both modes, with static = dynamic committed
effects 28/28.

Failures found and fixed during this phase, each with a check that now covers it:

- At time 0, the predictor's integer read raised a numeric_std warning. The read now compares bits
  (0 warnings in every dynamic run).
- One mutant (`m03`) did not compile because of a port-map expression. The mutant runner reported this as a
  tool error rather than a catch; it now uses a helper signal and is caught by the table mirror.
- The `build.py` checks first misread Quartus names: lower-case generic names, RAM type AUTO, and the
  generate label in the entity name. They now read the per-entity table.

Pre-existing and unchanged: the reference build reports 4 numeric_std warnings at time 0 from the
asynchronous register-file read before reset. The base revision `7ce2542` reports the same 4.

## 7. Program statistics

Optimized profile, 28 programs, each run once in static and once in dynamic mode (56 rows, all PASS):
[experiments/release/programs.csv](../../experiments/release/programs.csv). The reference-profile smoke rows
are in [experiments/release/programs_reference.csv](../../experiments/release/programs_reference.csv); they
have the same cycles and branch counts as the optimized rows.

Definitions: `cycles` is the cycle in which the processor halts (the bench's `halt_cycles`; the bench's
`RESULT` line also counts the drain after HLT). `retired` counts committed instructions including the HLT.
`conditional` counts committed JZ, JN and JC. In static mode the prediction is always "not taken", so
`correct` is the number of not-taken branches and `misses` the taken ones. Accuracy is correct / conditional,
N/A when a program has no conditional branch (9 programs). CPI = cycles / retired. Programs with no
conditional branch have identical rows in both modes.

| Program | Cond. | Misses static | Misses dynamic | Cycles static | Cycles dynamic |
|---|---|---|---|---|---|
| SORT8 (release demo) | 71 | 38 | 24 | 877 | 835 |
| D06_wrong_path | 48 | 24 | 18 | 634 | 616 |
| D05_fetch | 29 | 15 | 11 | 455 | 445 |
| D07_int_predict | 8 | 7 | 4 | 181 | 172 |
| P9_seed_20262 | 9 | 6 | 3 | 450 | 441 |
| D08_flag_squash (self-audit) | 9 | 6 | 4 | 123 | 117 |
| P3_shifts | 78 | 26 | 27 | 409 | 412 |
| P4_branches_squash | 7 | 4 | 5 | 72 | 75 |
| D04_hand | 8 | 5 | 6 | 193 | 196 |
| D04_pairs | 53 | 19 | 23 | 837 | 849 |
| 18 other programs (same in both modes) | 44 | 25 | 25 | 1 781 | 1 781 |
| **All 28** | **364** | **175** | **150** | **6 012** | **5 939** |

Over all programs: accuracy 51.9% static and 58.8% dynamic, CPI 2.704 and 2.672; dynamic has 25 fewer misses
and 73 fewer cycles (1.2%). The gain is concentrated in loops: SORT8 saves 14 misses and 42 cycles (4.8%).

Where dynamic loses: D04_hand and D04_pairs are written to drive every counter through all four
prediction/outcome pairs, so they force mispredictions by design. P3_shifts and P4_branches_squash, Phase 2C
programs, each take one more miss (3 more cycles) in dynamic mode. The committed effects are identical in
both modes for all 28 programs.

## 8. Limitations and open items

- **Quartus 16.1.0.196 not run.** All fits use Quartus Prime Lite 20.1.1. Area and Fmax under the grading
  version are unknown; the official fit is still to be run.
- **No pin file, no SDC.** The fits are for area. Timing figures come from the default 1 GHz constraint, and
  the critical warnings for pins and timing are expected.
- **Empty program RAM in the `.sof`.** There is no initialization file or loader; programs run only in
  simulation, where the bench preloads the RAM.
- **One seed.** Every fit is seed 1 with default settings. The ranking margin (182 ALMs) is far larger than
  the seed-to-seed spread seen in Phase 2C (a few ALMs).
- **`dsp_only`** was not part of the main run; it was qualified afterwards (section 10).
- **Reference dynamic gets a branch smoke only** (`tb_sys_*_refdyn`, SORT8 and D04_hand in both modes), as the
  reduced matrix allows. The full suite runs on optimized static and optimized dynamic.
- **Peer replay not run.** Antigravity's independent audit is optional and was not available.
- **Internal state.** The ISA model comparison covers OUT, committed RAM writes, every register write (the
  WB sequence) and final registers, SP, CCR, pushes, RTI/RET counts and the halt. Pipeline-internal state
  (the table, the carried prediction) is checked through simulation-only probes and the bench mirror; on
  hardware it is not observable.
- **Reference is not netlist-identical to Phase 2C** (+8 ALMs, -2 registers from fitter packing, same ALUTs);
  its behaviour and cycle counts are unchanged.

## 9. Reproduction

Commands, expected output and file locations: [experiments/release/README.md](../../experiments/release/README.md).

## 10. Addendum: `dsp_only`, the fallback without register-file duplication

`dsp_only` (`USE_SYNC_RF = false`, `USE_DSP_SHIFT = true`) keeps the register file in logic, one copy, and
uses the DSP shifter. It was qualified after the main run with the existing generics. No RTL file changed:
the RTL is `5027533`, as in the fits' `revision` field. Defaults are unchanged (all `false`), and
`optimized` and `reference` stay selectable. Builds: D-S = dsp_only static, D-D = dsp_only dynamic.

**Fits.** All five builds use the same tool, device and settings: Quartus Prime Lite 20.1.1 Build 720,
5CSEMA5F31C6, seed 1, default settings, no SDC. Sources: [fits.csv](../../experiments/release/fits.csv) (main
run) and [fits_dsp_only.csv](../../experiments/release/fits_dsp_only.csv).

| Build | ALMs | Registers | DSP | M10K: program RAM + RF | Fmax (MHz) | Hold slack (ns) | Checks |
|---|---|---|---|---|---|---|---|
| reference static | 622 | 651 | 0 | 16 + 0 | 91.65 | 0.137 | PASS |
| **dsp_only static** | **560** | **640** | 3 | 16 + 0 | 59.02 | 0.171 | PASS |
| optimized static | 440 | 379 | 3 | 16 + 2 | 59.19 | 0.137 | PASS |
| dsp_only dynamic | 593 | 667 | 3 | 16 + 0 | 57.74 | 0.171 | PASS |
| optimized dynamic | 471 | 396 | 3 | 16 + 2 | 58.20 | 0.171 | PASS |

Static ranking (ALMs, then registers):

- dsp_only against reference: -62 ALMs and -11 registers, for 3 DSP blocks. The ALU entity falls from 154.1
  to 111.9 ALMs. The register file stays in logic: 256 registers in both, 140.0 against 155.7 ALMs after
  packing.
- optimized against dsp_only: -120 ALMs and -261 registers, for 2 M10K blocks (the duplicated register file).

Dynamic overhead, kept apart from the ranking: +33 ALMs and +27 registers on dsp_only, +31 and +17 on
optimized. The predictor table is 16 registers in both.

**Mapping, from the Quartus reports** (`build/quartus/dsp_only_static/`, `optimized_static/`):

- dsp_only: synthesis reports `Info (276007): RAM logic "...register_file:u_rf|regs" is uninferred due to
  asynchronous read logic`. The register file is 256 registers in logic, one physical copy, with no RAM of
  its own. The fitter RAM summary lists one RAM only: `unified_ram:u_ram|...ram_rtl_0`, 4096 x 32 simple
  dual port, 16 M10K blocks, 131072 bits.
- optimized: the fitter RAM summary adds `register_file:u_rf|...regs_rtl_0` and `regs_rtl_1`, each 8 x 32
  simple dual port, 2 M10K blocks and 512 bits in total. Both RAMs are inferred from the one `regs` array,
  which has a single write process (`we`, `waddr`, `wdata`), so the write is shared. The synthesis table of
  registers packed into RAM places `qa_reg` in `regs_rtl_0` and `qb_reg` in `regs_rtl_1`: one copy per read
  port.
- DSP, both profiles: 3 DSP blocks, all `execute_alu:u_alu|Mult0` (two in "Two Independent 18x18" mode, one
  in "Sum of two 18x18" mode). There are none in the reference build.
- `build.py` checked every build (all PASS): generic values at `processor` and `cpu_system`, register file
  with 0 M10K and 256 registers when `USE_SYNC_RF` is false, DSPs only in the ALU, 16 predictor registers
  only when dynamic, 67 pins, no latch.

**Simulation on dsp_only** (logs in `build/evidence/p2d/dsp_only/`, not in Git):

| Check | Evidence | Result |
|---|---|---|
| Program suite | `run_suite.py --suite all --profile dsp_only --predictor both`: 28/28 static, 28/28 dynamic, each against the ISA model and, in dynamic mode, the branch-event model; static and dynamic committed effects identical 28/28; 22/22 negative checks rejected | PASS |
| Same as optimized | `compare_profiles.py programs.csv programs_dsp_only.csv`: 56/56 pairs with identical committed effects; cycles equal 56/56; branch events with predictions equal 56/56. Against the reference smoke CSV: 4/4 | PASS |
| Comparer controls | identical copy accepted; changed OUT, RAM write, WB value or branch outcome, a FAIL row, a missing row and a missing trace all rejected: 8/8 | PASS |
| Register-file ports | `tb_dm_register_file` (the logic register file: both ports, same-edge WB bypass, R0); `tb_be_directed_dsp`, `tb_be_random_2026{1,2}_dsp` (against the backend model: dependent reads, load-use, load/store forwarding, 604 SWAPs in seed 20261, interrupt in a SWAP step, resets) | PASS |
| Shift carry | `tb_ex_execute_alu_dsp` (counts 0 to 40, including 0, 1, 31, 32 and 33, and large counts, with both incoming C values); P3_shifts in both modes | PASS |
| Branch recovery | D04_hand, D04_pairs, D05_fetch, D06_wrong_path, D07_* in both modes | PASS |
| System smoke | `tb_sys_{j1..j5,store_hold}_dsp`, `_dspdyn`, `tb_sys_warm_reset_dsp`: 13/13; each prints the generics read from the elaborated units | PASS |
| Waves | `check_wave_paths.tcl` with `WAVE_CHECK_PROFILE=dsp_only`, static and dynamic: 16 course + 27 debug + 16 or 24 prediction paths. The 4 warnings are the pre-existing time-0 read warnings of the logic register file | PASS |
| Quartus 16.1.0.196 | not available here | UNRUN |

No discrepancy was found, so the RTL did not change. One check was wrong at first: the comparer control
edited `fetch_pc`, a fetch-side field that the comparison drops by design. It was corrected to edit the OUT
value and now fails as intended.

**Program statistics.** Cycles, live conditional branches, misses and accuracy are identical to optimized
for every program and mode, so section 7 and [programs.csv](../../experiments/release/programs.csv) apply
unchanged. The dsp_only rows are in [programs_dsp_only.csv](../../experiments/release/programs_dsp_only.csv).
Totals: 364 conditional branches; static 175 misses (51.9%), 6012 cycles; dynamic 150 misses (58.8%),
5939 cycles.

**Area contributor not attacked.** In dsp_only the largest single block is the register file: 140 ALMs and
256 registers. Quartus does not infer a RAM with an asynchronous read here. A RAM version needs either one
copy per read port, which is the duplication this policy excludes, or more read cycles, which would add a
stage or stall cycles. The next blocks are the ALU (112 ALMs, already the DSP variant) and `operand_select`
(42 ALMs). No change was tried: none was justified against the cost of reverifying the RTL.

**Recommended choice under each policy** (a recommendation only, not a statement of eligibility):

| Register-file policy | Ranked static build | Bonus build |
|---|---|---|
| Duplication in M10K allowed | `optimized` static: 440 ALMs, 379 registers | `optimized` dynamic: 471 / 396 |
| No duplication | `dsp_only` static: 560 ALMs, 640 registers | `dsp_only` dynamic: 593 / 667 |
| Neither DSP nor RAM register file | `reference` static: 622 / 651 | reference dynamic (smoke only) |

**Commands** (Windows PowerShell, tools on the path as in the release README):

```powershell
python scripts/run_tests.py run "tb_be_*_dsp" "tb_sys_*_dsp" "tb_sys_*_dspdyn" tb_dm_register_file tb_ex_execute_alu_dsp tb_ex_alu_series_dsp
python scripts/cpu/run_suite.py --suite all --profile dsp_only --predictor both --program-csv build/release/programs_dsp_only.csv
python experiments/release/compare_profiles.py build/release/programs.csv build/release/programs_dsp_only.csv
$env:WAVE_CHECK_PROFILE = "dsp_only"; $env:WAVE_CHECK_PREDICTOR = "static"; vsim -c -do "do scripts/cpu/check_wave_paths.tcl"
python experiments/release/fits.py --builds dsp_only:static,dsp_only:dynamic --csv build/release/fits_dsp_only.csv
```

A single build: `python quartus/static/build.py --profile dsp_only --predictor static`. In a Quartus project:
`set_parameter -name USE_SYNC_RF false` and `set_parameter -name USE_DSP_SHIFT true`.
