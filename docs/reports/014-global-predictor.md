# Release 014: global 2-bit branch predictor

Status: **built and validated, not committed.** Branch `fix/global-predictor` (local), on `perf/reference-area` at
`935d0be` (release 013). Only `CPU-Reference.zip` was rebuilt, into `build/release/014/`. The
release 013 archive in `build/release/013/` is kept unchanged.

## 1. What changed

The dynamic predictor of releases 011 to 013 was eight 2-bit saturating counters, chosen by
the branch address mod 8. The course slide (Dynamic Branch Prediction, 2-bit predictor) asks
for a different FSM, and it should be one global predictor that follows every earlier
branch, whatever its address. Release 014 implements exactly that:

| State | Meaning | Predicts | Taken | Not taken |
|---|---|---|---|---|
| `11` | strong taken | taken | `11` | `10` |
| `10` | weak taken | taken | `11` | `00` |
| `01` | weak not taken | not taken | `11` | `00` |
| `00` | strong not taken | not taken | `01` | `00` |

- **One state for all branches.** JZ, JN and JC are predicted from it and train it. JMP,
  CALL, RET, RTI, interrupts and opcode 1B never touch it, as before.
- **Reset sets 01** (weak not taken), as before. The slide shows no initial state; 01 keeps a
  freshly reset processor predicting not taken, the same as the static build.
- **The old FSM was a saturating counter.** It differed from the slide in two transitions:
  10 not taken went to 01 (now 00), and 01 taken went to 10 (now 11).
- **Same pipeline behavior otherwise.** The lookup still happens when the branch's Word 2
  issues, a taken prediction still fetches T at once, and EX2 still redirects only on a miss.
  Static prediction is unchanged: the static build doesn't instantiate the predictor.

### Every prediction follows all earlier branches

A branch issues at least two cycles after the branch before it, and the backend never
stalls. So when a branch looks up the state, at most one older branch is not yet in it: the
one resolving in EX2 in that same cycle. That branch needs no forwarding:
- if it was mispredicted, it redirects, and the younger branch doesn't issue in that cycle;
- if it was predicted correctly, its update can't change the predicting bit
  (11 T→11, 10 T→11, 01 N→00, 00 N→00).

So the hardware is exactly "each branch trains the state before the next one predicts".
The models check that strictly, with no timing exceptions. The release 013 model needed an
exception for two nearby branches with the same index; it's gone.

I first wrote the lookup with a same-cycle bypass. A mutant without it passed 10 new fuzz
seeds that held 207 such back-to-back pairs, which is how the argument above was found. The
bypass was dead logic and was removed.

### Files

| File | Change |
|---|---|
| `rtl/fetch/branch_predictor.vhd` | one 2-bit state with the slide's FSM; no index ports |
| `rtl/fetch/frontend/cpu_frontend.vhd` | lookup without an index; `bp_upd_idx` port removed |
| `rtl/pipeline/backend/cpu_backend.vhd` | `bp_idx` output removed |
| `rtl/top/processor.vhd` | `bp_idx` wiring and its index assertion removed |
| `rtl/common/cpu_types_pkg.vhd` | `bp_table_t` removed (`bp_counter_t` kept) |
| `scripts/cpu/isa_ref.py` | `bp_next` (the slide's FSM) and a global `branch_events` |
| `scripts/cpu/run_suite.py` | replays the logged predictions with `isa_ref.bp_next` |
| `verification/integration/cpu/tb_cpu_program.vhd` | the per-edge mirror models the global state |
| `verification/unit/frontend/tb_fe_branch_predictor.vhd` | rewritten: the slide's table, its paths, all 8 transitions |
| `scripts/cpu/wave_predict.do`, `check_wave_paths.tcl`, template `check_waves.do` | one `predictor state` wave instead of eight entries |
| `quartus/static/build.py` | build check: 2 predictor registers in the dynamic build (was 16) |
| `scripts/release/package.py`, template `README.md` | predictor description; section 6 gains the FSM table and how to watch it |
| `docs/decisions/architecture_updates.md` | decision A09 |

Expected results weren't changed: outputs, registers, memory and flags of every program
still come from the ISA model, and they're independent of prediction. Only the expected
*predictions* changed, because the specified predictor changed. The comments in the phase 2D
directed programs still mention per-address entries; their checks don't depend on them.

## 2. Verification

Working tree on `fix/global-predictor`, ModelSim Intel FPGA Starter 2020.1, Quartus Prime Lite
20.1.1. Logs in `build/gp/logs/` (Git ignores `build/`).

| Check | Result |
|---|---|
| predictor unit test (`tb_fe_branch_predictor`): the slide's table, its paths, all 8 transitions, reset priority, disabled updates, 4000 random updates | PASS, 8/8 transitions, 4059 reads checked |
| `run_tests.py all` (unit, integration and system smoke tests, all profiles) | 78/78 |
| program suite, reference, static and dynamic (29 programs, every prediction replayed from the global FSM, static and dynamic committed effects identical) | PASS |
| program suite, dsp_only and optimized, dynamic | PASS |
| randomized differential tests, fresh seeds, dynamic: reference 6001-6050, optimized 7001-7015 | 65/65 |
| wave path checks (reference static and dynamic, optimized dynamic) | PASS |
| assembler unit tests | PASS |
| Quartus, reference dynamic | every build check PASS, 2 predictor registers |
| mutant: lookup without the (dead) same-cycle bypass, 10 fuzz seeds | passes, as the argument in section 1 predicts |

In dynamic mode, the testbench compares the predictor state with a model after every clock
edge. Any update from a JMP, CALL, RET, RTI, interrupt or squashed branch would fail at once.
The suite and the fuzzer replay every logged prediction from `isa_ref.bp_next`. For programs
with an ISA reference, they also compare the whole (pc, prediction, outcome) sequence with
`isa_ref.branch_events`.

The phase 2D directed programs keep their purpose under the global predictor. D06 still
reaches all 16 wrong-path sites (the generator's own check passes). D07_int_predict still
raises its interrupts on a branch predicted taken that is taken (0x30C), and on one predicted
taken that isn't (0x314).

Package self-check (`package.py`) and the extracted-archive check (`check_release.py`, in
`C:\temp\ref 014 check\`, a short path with spaces) both **PASS**:
- integrity, privacy and assembler;
- `run_external` (unseen programs, negatives, HW interrupt, live edit, GUI);
- TA import, then all ten TA runs, the TA live edit and the GUI TA run with waves and the
  Memory List;
- wave paths, GUI and negatives;
- Quartus rebuilt from the archive: 622 / 658 static and 637 / 661 dynamic, the shipped
  figures;
- independence and path length.

## 3. Effect on cycles

Static results are cycle-for-cycle identical to release 013 (all 29 static rows of the
reference suite).

Reference suite, dynamic, 29 programs with 370 conditional branches: misses rise from 151
to 184, and cycles from 6049 to 6148 (+1.6 %). One shared state can't follow branches that
behave differently at the same time, and the per-address counters could. Programs with a
single hot loop branch gain: P1 98→92, D07_int_predict 172→166. Programs that interleave
branches with opposite behavior lose: D06 616→679, D05 445→469.

TA cases, dynamic prediction:

| TA case | Static | Dynamic, release 013 | Dynamic, release 014 |
|---|---|---|---|
| OneOperand | 22 cycles | 22 | 22 |
| TwoOperand | 35 | 35 | 35 |
| Memory | 41 | 41 | 41 |
| Branch | 89, 2 misses | 89, 2 misses | 89, 2 misses |
| BranchPrediction | 224, 8 misses | 209, 3 misses | 209, 3 misses |

All ten TA runs pass with the expected outputs. BranchPrediction gives the same figures under
both predictors: each of its loops runs one branch in the same direction, so one shared state
and per-address counters make the same predictions there.

## 4. Resources

Quartus Prime Lite 20.1.1, 5CSEMA5F31C6, default settings and seed, reference profile:

| Reference | ALMs | Registers | DSP | RAM blocks | Fmax (slow 85 C) |
|---|---|---|---|---|---|
| static, release 013 and 014 | 622 | 658 | 0 | 16 (main RAM) | 93.3 MHz (013) |
| dynamic, release 013 | 657 | 677 | 0 | 16 | 89.0 MHz |
| **dynamic, release 014** | **637** | **661** | 0 | 16 | 91.8 MHz |

The static build is unchanged; it doesn't contain the predictor. The dynamic build saves 20
ALMs and 16 registers: the eight-entry table, its 8:1 read multiplexer and the index path from
EX2 are gone, and 2 flip-flops remain. Fmax is diagnostic only (no SDC, as in every release).

## 5. CPU-Reference.zip

`build/release/014/` (Git ignores `build/`):

| File | Bytes | SHA-256 |
|---|---|---|
| `CPU-Reference.zip` | 546,201 | `c8d8a40a5f9748824a3922546cd672035a538379ce9d9ceb75c6c657eb7ef3bf` |

`RELEASE.json` records `source.kind = worktree`, head `935d0be`, fingerprint
`6d87984ef58a3ce81d93aa210814ecc31d0bfb49522550e26cbfa13b2a436398`. After a commit,
`python scripts/release/verify_source.py build/release/014/stage/CPU-Reference/RELEASE.json
<commit>` must print `RESULT MATCH`.

## 6. Not run

- Quartus 16.1.0.196 is not installed; every figure is from 20.1.1.
- No board test, no gate-level or timing simulation.
- The CPU-Optimized and CPU-DSP-Only archives were not rebuilt. They still carry the release
  012 predictor (eight counters). The optimized and DSP-only profiles were tested in
  dynamic mode from these sources.
- To save time, the full three-profile static regression and the deep-path archive check
  weren't rerun: static mode doesn't instantiate the predictor (cycle-identical, section 3),
  and the archive's file layout is unchanged.
