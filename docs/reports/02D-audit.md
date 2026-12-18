# Phase 2D: independent self-audit

This audit checks the final core (`5027533`, with the `dsp_only` addendum `e506c1c`) in five ways:
- randomized differential programs;
- directed stress on combined hazards;
- fault injection to measure how well the tests detect defects;
- a review of the RTL against the course requirements and the repository decisions;
- a reproduction from a fresh clone.

**No RTL defect was found, and the RTL did not change.** The audit found four gaps in the tests and one
mutant that tested nothing. Three regression programs (D08–D10) and two generator features close the gaps.
After the fixes, every injected fault is caught. The fresh clone reproduces every documented result,
including the five Quartus fits.

Tools are the same as in [02D-final-core.md](02D-final-core.md): Quartus Prime Lite 20.1.1 and ModelSim
Intel FPGA Starter 2020.1. Quartus 16.1.0.196 was not run. Evidence logs are in `build/evidence/p2d/audit/`
(not in Git).

## 1. Randomized differential testing

[scripts/cpu/fuzz.py](../../scripts/cpu/fuzz.py) generates assembly programs from a seed (xorshift32, the
ISA model's generator) and runs each one on the chosen build through `run_suite.run_case`. It checks the
same things as the program suite, against the independent ISA model:
- OUT values, RAM writes and every register write, in order;
- final registers, SP and CCR;
- push, RET and RTI counts, and the halt;
- in dynamic mode, every branch event, replayed from the 2-bit counters.

A failing seed keeps its program and is shrunk by greedy chunk removal (`--minimize`). Output goes to
`build/phase2c/fuzz/`.

Each program is a chain of 60 blocks:
- dependency chains;
- load-use, with and without a branch behind it;
- SWAP followed by dependent instructions;
- PUSH/POP;
- forward branches with one or two flag producers, branch behind branch, and skipped regions holding STD,
  PUSH, OUT, SETC, SWAP, LDD, INT or CALL;
- always-taken branches, sometimes into HLT;
- loops with a JZ exit or a backward JN, whose bodies use memory, the stack and calls;
- CALL/RET and INT/RTI;
- branches that read flags left by an earlier branch, a RET or an RTI;
- hardware interrupts raised at the issue of a two-word instruction, a conditional branch or a one-word
  instruction.

After every RET and RTI the generator places a flag writer and a non-flag instruction on the wrong path.

**Campaign** (`--seeds 1-40 --blocks 60 --minimize`):

| Build | Runs | Result |
|---|---|---|
| optimized, static and dynamic | 80 | 80 PASS |
| dsp_only, static and dynamic | 80 | 80 PASS |
| reference, static | 40 | 40 PASS |

Per mode, over the 40 programs:
- 16 216 retired instructions (277 to 578 per program);
- 2 168 conditional branches;
- 98 hardware interrupts;
- 964 load-use stalls.

Static mode: 39 518 cycles, 795 misses (63.3% correct). Dynamic mode: 39 499 cycles, 790 misses. The
outcomes are random by construction, so the predictor gains little here.

All three builds produce identical rows: same cycles, misses and stalls for every seed and mode.

Counted features over the 40 programs:

| Feature | Count |
|---|---|
| back-to-back flag producers | 193 |
| load-use then branch | 126 |
| SWAP then dependent instruction | 186 |
| branch behind branch | 76 |
| flags read after branch | 173 |
| flags read after RET | 94 |
| flags read after RTI | 103 |
| loops (JZ exit / backward JN) | 96 / 76 |
| skipped STD / PUSH / OUT / SWAP / INT / CALL | 75 / 70 / 69 / 86 / 84 / 90 |
| wrong-path HLT | 16 |
| hardware interrupt on a two-word instruction / on a branch / on a one-word instruction | 58 / 18 / 22 |

## 2. Combined hazard stress

| Hazard | Where it is covered | Result |
|---|---|---|
| Load-use then a branch | fuzz (126 cases), P4, D06 | PASS |
| SWAP then dependent instructions | fuzz (186), J2, P9 seeds, backend random benches (604 SWAPs in seed 20261) | PASS |
| Misprediction during memory contention | D05_fetch (predicted target held while the RAM port is busy), D06, loops with LDD/STD/PUSH in fuzz | PASS |
| Interrupt near multi-word instructions | fuzz (58 on two-word instructions), D07_int_predict, **D10_hw_control** (SWAP, JMP, CALL, RET, before HLT, INT in ID) | PASS |
| Back-to-back flag producers and conditional branches | fuzz (193), D04_hand, D04_pairs, **flag reuse** across branches, RET and RTI | PASS |
| Wrong-path instructions with side effects | fuzz (skipped STD, PUSH, OUT, SETC, SWAP, INT, CALL, HLT), D06, **D08_flag_squash** | PASS |

## 3. Fault injection

[experiments/release/mutants.py](../../experiments/release/mutants.py)` --audit` copies the tracked sources to
`build/mut/<name>/` and applies one textual fault there. The production sources are never changed. It then
runs two detectors in the copy:
- the program suite (28 programs, optimized dynamic);
- fuzz seeds 1–10.

**When a fault counts as caught.** A detector catches a fault only with positive evidence of a functional
mismatch. All of these must hold:
- exit code 1;
- a complete run: every program (or seed) reported once, and the summary and result lines present and
  consistent;
- a functional diagnostic for every failed program or seed: a failed bench check against the ISA model
  (`CHECK FAILED`, including a processor that does not halt), a failed branch-event check, or an assertion
  of the RTL's own invariants (`cpu_backend: ...`).

Anything else is an `ERROR` for that detector, never a catch:
- any other exit code;
- a failure without a diagnostic;
- an incomplete run;
- a hang;
- a launch failure or tool trouble;
- a setup failure that reads like a check (bench input, profile not reaching the DUT, image error).

A fault with an `ERROR` in either detector counts as an error, and the audit fails. The report keeps each
detector's verdict and the reason. An unmutated copy (`a00_control`) must first pass both detectors with a
complete report. Unit tests of this rule, which need no simulator, are in
[experiments/release/test_mutants.py](../../experiments/release/test_mutants.py). The standard 23 mutants
of Phase 2D (predictor, sync RF, DSP shifter and the checkers) still give 23/23.

**The rule was tightened after review.** The first version counted any nonzero exit without tool trouble
as a catch. A detector that exited with code 2 for an unrelated reason, with no failure diagnostic, was
therefore reported as having caught the fault. The rerun under the new rule exposed a related gap. The suite
and the fuzz did not print assertions of the RTL itself. a06's fuzz verdict had rested on the exit code
alone, though the fault had in fact fired `cpu_backend: live instruction in EX2 behind a return in MEM`.
Both detectors now print these assertions, and the suite tags each diagnostic with its program.

All 14 faults ran in one run with the 28 programs: 14/14 caught, 0 escaped, 0 errors. The control passed
28/28 and 10/10. The table gives the failed programs and seeds and the first diagnostic for each fault.

| Fault | What it breaks | Suite (failed of 28) | Fuzz (failed of 10) |
|---|---|---|---|
| a01 | port B forwarding prefers MEM over the younger EX2 producer | 1: D09 WB mismatch (escaped before) | 4: WB, MEM_WR data |
| a02 | no load-use stall when the load is in EX2 | 10: WB, MEM_WR data, OUT | 10: WB mismatch |
| a03 | SWAP step 2 forwards from its own step 1 | 6: WB mismatch | 10: WB mismatch |
| a04 | a taken JN does not clear N | 3: WB mismatch, final CCR | 2: WB mismatch (escaped before) |
| a05 | a squashed EX1 instruction still writes the flags | 1: D08 OUT mismatch (escaped before) | 5: OUT, WB (escaped before) |
| a06 | a squashed instruction moves on to EX2 | 13: RTL assertion | 10: RTL assertion |
| a07 | interrupt entry does not save the flags | 5: WB, OUT, extra OUT, final CCR | 6: redirect count, OUT, WB |
| a08 | store data taken without forwarding | 7: MEM_WR data | 10: MEM_WR data |
| a09 | hardware interrupt over an INT in ID pushes the wrong address | 1: D10 MEM_WR data (escaped before) | 0: passes, see below |
| a10 | interrupt pushes the resume address + 1 | 7: MEM_WR data, WB | 10: MEM_WR data |
| a11 | POP reads SP instead of SP + 1 (retargeted, see below) | 15: WB mismatch, extra WB | 10: WB mismatch |
| a12 | predicted target lost while the RAM port is busy | 2: MEM_WR address and data | 3: WB mismatch |
| a13 | sync RF port B capture misses an EX2 producer | 10: WB, MEM_WR data | 10: WB mismatch |
| a14 | SUB without the +1 carry-in | 13: WB, OUT | 10: WB mismatch |

**Escapes and what was done:**

- **a05: flag write of a squashed instruction.** It escaped both detectors. A probe proved that the fault
  is live: in the mutant, a wrong-path NOT behind RET writes N = 1. It went undetected because every program
  rewrote the flags before reading them again. Also, the first probe used two identical NOTs, which put
  the flags back. Fixes:
  - D08_flag_squash reads Z and N right after a RET, an RTI and a dynamic misprediction, with one wrong-path
    flag writer each;
  - the generator places dead flag code after every RET and RTI.
- **a04: taken JN clearing N.** It escaped the fuzz because a flag producer always came right before each
  branch. The generator now adds branches that read the flags left by a previous branch, RET or RTI.
- **a01: forwarding priority on port B.** Only the fuzz caught it. No fixed program had two producers of
  the same register in flight with a port-B reader behind them. D09_fwd_priority tests both ports and the
  store data at every pair of distances.
- **a09: hardware interrupt over an INT in ID.** It escaped both detectors. The bench raises the pin one
  cycle after a labelled instruction issues. At that point the next INT is still being read from RAM, and
  another rollback term gives the right address. A cycle sweep (`HW_CYC` 10..16) found the single cycle in
  which the INT is in ID; there the mutant pushes the wrong address. D10_hw_control uses that cycle. It also
  covers interrupts at SWAP, JMP, CALL, RET and before HLT, which the generator never targeted.
  - This regression is tied to the timing of the fetch path: a change before address 0x01A moves the
    cycle.
  - A software INT logs no issue event, so the generator cannot target it. That gap stays open for fuzzing.
- **a11, first version, was equivalent.** It mutated `stack_addr` in `stack_pointer`, which the backend
  leaves `open`; the POP address comes from the EX2 address adder. The mutant now changes the adder's
  `+1` for a pop.

## 4. Architecture and resource audit

**Against the course requirements and the locked decisions.**

The final RTL keeps everything required:
- six stages and one 4096x32 RAM with a single address;
- 12-bit PC and SP, with SP reset to 0xFFF;
- the instruction format and the interrupt sequence of the spec lock
  ([00_decisions_and_spec_lock.md](../architecture/00_decisions_and_spec_lock.md), L01–L18);
- static not-taken prediction by default.

The three generics default to the Phase 2C design (A01–A08 in
[architecture_updates.md](../decisions/architecture_updates.md)). Two points still depend on the course:
- whether DSP blocks may implement the shifter ("experimental pending course clarification");
- whether the register file may be duplicated into M10K RAM for the optimized profile.

**Unused logic.** Several outputs are never used. Synthesis removes all of them, so none costs area:
- `stack_addr` of `stack_pointer` (left open; see a11);
- Control_Unit outputs `Is_Cond_Br`, `Is_Pop`, `MemDataSel`, `Is_RET` and `WBDataSel`, and the `idx`
  output of the instruction-field decoder (all left open in `cpu_backend`);
- signals that are assigned but never read (Warning 10036): `rf_qa` and `rf_qb` in the backend with the
  synchronous register file, and `halted`, `bp_pred` and `bp_miss` in `processor`;
- `kill_ex2`, which is tied to `'0'` by design. A return always reaches MEM with an empty EX2 behind it,
  which the backend's contract process asserts.

Removing them would tidy the source without changing a single ALM.

**Registers.** In optimized static, synthesis keeps 365 registers and the fitter reports 379. The 14 extra
registers are duplicates that the router makes to meet routability, for example:
- `ex1_alu_op[0]`, `ex1_fa`/`fb[0]`;
- `ex1_rd[1]`, `ex2_rd[2]`, `mem_rd[1]`;
- `mem_y[2,8]`, and six `wb_y` bits.

They come from the default fitter settings, which the course fixes. `mem_b_low` (12 bits) is not
redundant: the low bits of `mem_y` carry the store address, so the store data needs its own low bits.

**Multiplexers.** The largest are:

| Mux | Width | Size |
|---|---|---|
| ALU `x_op` | 5:1, 32 bit | about 96 LEs |
| EX1 operand selects | two 4:1, 32 bit | 64 LEs each |
| RAM write data | 5:1, 20 + 12 bit | |
| fetch PC | 18:1 | already restructured in Phase 2C, -120 LEs |
| OUT hold | 3:1 | |

Each input is needed by a different instruction class or forwarding source.

**Per-entity area, optimized static.**

| Entity | ALMs |
|---|---|
| backend | 326.9 (295 registers) |
| ALU | 108 |
| frontend | 104.6 |

In dsp_only, the register file in logic is the largest block, at 140 ALMs and 256 registers.

**Optimization opportunities.** Phase 2C and 2D already measured the remaining ideas:
- register-file mappings (MLAB, sync RF in M10K);
- DSP shifter variants;
- earlier forwarding (fwd_early, early4);
- a shared add/sub in the frontend, and a single PC;
- see [02C-system.md](02C-system.md) section 4 and [experiments/frontend/README.md](../../experiments/frontend/README.md).

A stall for loads in MEM would remove a forwarding path but break the hazard-cycle guardrail. No change
offered a meaningful ALM saving without repeating an earlier experiment, so the verified RTL was kept as
it is.

## 5. Clean-checkout reproduction

A clone of `e506c1c` in an empty folder ran only the documented commands
([experiments/release/README.md](../../experiments/release/README.md)):

| Step | Result |
|---|---|
| `run_tests.py list` / `all` | exit 0; 76/76 benches |
| `run_tests.py selftest` | 25/25 |
| assembler unit tests | OK |
| assemble SORT8 | exit 0 |
| SORT8 with `--expect` (optimized dynamic) | PASSED, 847 cycles |
| full suite, optimized and dsp_only, both modes | 25/25 each, static = dynamic 25/25 |
| `compare_profiles.py` | PASS, 50 pairs |
| demo wave, wave-path check | PASS (16 course + 27 debug + 24 prediction paths) |
| `fits.py`: reference static, optimized static and dynamic | 622/651, 440/379, 471/396 ALMs/registers, checks PASS |
| `fits.py --builds dsp_only:static,dsp_only:dynamic` | 560/640, 593/667, checks PASS |

The fits match the committed CSV exactly. The audit's own additions (D08–D10, fuzz.py, the audit mutants)
are not in that commit; they were run in the working tree (sections 1 and 3).

## 6. Final engineering summary

**Bugs found and fixed.**
- RTL: none.
- Verification:
  - four test gaps (a01, a04, a05, a09), closed by D08, D09, D10 and two generator features;
  - one equivalent mutant (a11), retargeted;
  - a race in the audit runner: the two detectors created `build/phase2c` at the same time and one
    reported a tool error, which was counted as an error, not a catch; the directory is now created first;
  - a false-positive rule in the audit runner (found in review): any nonzero detector exit without tool
    trouble counted as a catch. A catch now needs exit 1, a complete run and a functional diagnostic for
    every failure, as section 3 describes. Everything else is an error, and unit tests cover the rule.
    The rerun found that RTL assertions were not printed; both detectors now print them;
  - a wrong count in [02D-final-core.md](02D-final-core.md): 7 programs have no conditional branch, not 8.

**Test coverage.**
- 28 directed programs (Phase 2C and 2D, including D08–D10), each against the ISA model, plus branch
  events in dynamic mode, plus 22 negative checks.
- 76 unit and system benches; 25 runner selftests.
- 200 randomized runs over 40 seeds and three builds.
- 23 standard mutants and 14 audit mutants, all caught. Each audit catch rests on a functional
  diagnostic, with 0 detector errors.
- 25 unit tests of the audit's counting rule (no simulator needed).

**Resources** (seed 1, Quartus 20.1.1):

| Build | ALMs | Registers | DSP | M10K | Fmax |
|---|---|---|---|---|---|
| reference static | 622 | 651 | 0 | 16 | 91.65 MHz |
| optimized static | 440 | 379 | 3 | 18 | 59.19 MHz |
| optimized dynamic | 471 | 396 | 3 | 18 | 58.20 MHz |
| dsp_only static | 560 | 640 | 3 | 16 | 59.02 MHz |
| dsp_only dynamic | 593 | 667 | 3 | 16 | 57.74 MHz |

**Remaining risks and unverified assumptions.**
- Quartus 16.1.0.196, the grading version, was not run: area and Fmax there are unknown.
- Whether DSP blocks and the M10K register-file copy are allowed is a course decision still to confirm.
- No pin file and no SDC. The `.sof` has an empty program RAM.
- Each fit used one seed.
- Hardware interrupts are fuzzed only at labelled issue points, not on a software INT. D10's INT-in-ID
  case depends on one exact cycle.
- The randomized programs use fixed vectors and a 60-block shape; they do not reset in mid-run.
- The independent peer replay was not run.

**Recommended submission configuration.** All three builds have the same verified behaviour, cycle for
cycle:
- **optimized static** (`USE_SYNC_RF` and `USE_DSP_SHIFT` true, predictor off), 440 ALMs, if the course
  allows the DSP shifter and the register-file copy in M10K;
- **dsp_only static**, 560 ALMs, if DSPs are allowed but the copy is not;
- **reference static**, 622 ALMs, if neither is allowed.

The dynamic predictor is a bonus build of the chosen profile, at +31 to +33 ALMs. The defaults stay all
`false`. This report does not claim eligibility.
