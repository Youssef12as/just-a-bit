# Release 012: TA test cases and the three submission packages

Status: **built and validated, not committed.** The three ZIP files below were made by one script
from one source state (the working tree of branch `release/011-submission-packages` on top of
`main` at `0d41b7b`, source fingerprint `b40e7fe6…1b94`). They pass every check from the
extracted archives (section 5). Nothing has been committed, pushed or merged.
[011-release.md](011-release.md) is superseded: its packages fail the official TA cases.

## 1. Deliverables

Folder `build/release/final/` (Git ignores `build/`):

| File | Bytes | SHA-256 |
|---|---|---|
| `CPU-Optimized.zip` | 524,049 | `373c7a13970874e867c362fb2d06d737c062ce608e4132a1af7f5355bb8bd439` |
| `CPU-DSP-Only.zip` | 539,732 | `9a48bcf1eecb223cc7ac6fc84e079f111c0245ea27e5d858031ddf8cc5830a06` |
| `CPU-Reference.zip` | 542,359 | `778e99d9b40212db2550106e6e1ae7b879fc7baf5580069c17fce82d72defd9a` |
| `SHA256SUMS.txt` | | the three lines above |
| `REPORT.md`, `matrix.csv`, `release_validation.json` | | this report, the TA matrix, the full validation record |

| Package | `USE_SYNC_RF` | `USE_DSP_SHIFT` | Register file | Shifter |
|---|---|---|---|---|
| CPU-Optimized | true | true | two 8 x 32 M10K copies + 8-bit valid mask | DSP |
| CPU-DSP-Only | false | true | 256 flip-flops, one copy | DSP |
| CPU-Reference | false | false | 256 flip-flops, one copy | logic |

Each opens on Quartus revision `processor` (static not-taken prediction) and has
`processor_dynamic` (2-bit predictor) as a second revision. The simulation reads the generics
from the same `.qsf` files. No file holds an absolute path, user or host name (checked).

**Source revision.** Every package's `RELEASE.json` records `source.kind = worktree`,
`head = 0d41b7bd81955bda59fa1e064be028f79ff3fe12`, the fingerprint
`b40e7fe62723145d0ae5535ec7f6d9b53e28d3b4f0be8993c5c17c593b851b94` and the SHA-256 of each of the
43 source files read. Once the work is committed, `python scripts/release/verify_source.py
<package>/RELEASE.json <commit>` must print `RESULT MATCH`; until then the packages are tied to
the fingerprint, not to a commit.

## 2. What failed, and why

The five original TA cases were reproduced on unmodified `main` (optimized, static), with
hexadecimal assembly and the IN values fed when each IN executes. Logs: `build/ta/repro/`.

| Case | Before | Cause |
|---|---|---|
| all five | the assembler rejected them (`line 7: unknown mnemonic '200'`) | the TA files write every number in hex without `0x`, and the reset vector as a bare number |
| OneOperand | FAIL: flags `0X0` after `NOT R1` at 200 | R1 never written: registers had no reset (A08), so NOT/INC computed on X |
| TwoOperand | FAIL: R3 = FFFFFFFC, expected 0000FFFC | `LDM` sign-extended (A01); the handout says `R[Rdst] ← Imm<15:0>` |
| Branch | FAIL: flags `0X0` after `JZ` at 030; R5, R0 = X; JZ at 032 not taken; ran into the reset area | `AND R5, R1, R5` and `INC R0` read registers never written |
| Memory, BranchPrediction | PASS | |

## 3. Changes

**Processor (RTL).**
- *Reset clears R0–R7* (handout advice 13; the cases read unwritten registers and expect 0).
  The flip-flop register file clears its 256 bits. The block-RAM register file keeps its array
  (no bulk RAM reset) and clears an 8-bit valid mask; a register whose bit is 0 reads as 0
  until its first write. In `cpu_backend` an invalid register selects 0 through the existing
  capture path; a younger forwarded producer still wins. Writes stay blocked during reset.
- *LDM zero-extends; IADD still sign-extends* (`imm_signed` into `decode_operands`).
- Files: `register_file.vhd`, `decode_operands.vhd`, `cpu_backend.vhd`, `cpu_types_pkg.vhd`
  (`reg_file_t`). Decisions A01, A05 and A08 and spec-lock L09 are updated with the reasons.

**Assembler.** `--hex` (or `radix="hex"`): every number is hex, `0x` optional; a number alone on
a line is a data word; a label that reads as hex is an error. Decimal mode is unchanged.
29/29 assembler tests.

**Testbench (`tb_cpu_program`).**
- `IN_SEQ <hex>`: the next value is on IN.port until an IN actually executes in EX1 (killed
  INs do not consume). A missing value fails the run. `IN_SEQ` cannot be mixed with `IN_CYC`.
- `CHECK_FLAGS` / `FLAGS pc CNZ`: the flags after every surviving flag-writing instruction.
- An X or U in a register write, OUT, RAM write or the flags fails a checked run (logged in
  observe runs).
- At the end, the register file itself (`regs_view`, read-only) must equal the committed
  writes since the last reset, and 0 where nothing was written.

**TA case files (`verification/ta/`, shipped in `cases/`).** Each case has a hand-derived
`.expect`: every register write in order, every memory write, the flags after every flag
writer, OUT values, the final R0–R7, SP and flags, pushes, RTIs, RETs and redirects. There is
also a `.stim` (IN stream) and the SHA-256 of the original (LF). The TA sources themselves are
**not** in Git or in the ZIPs.

**DO files (each package, `simulation/`).** `OneOperand.do`, `TwoOperand.do`, `Memory.do`,
`Branch.do`, `BranchPrediction.do` and the shared `ta_case.do`. Every run:
- re-assembles the source (hex) and rebuilds `work`, then resets;
- opens the waves: CLK, Reset, Interrupt, IN.port, OUT.port, PC, SP, flags, R0–R7, then the
  pipeline and branch-prediction signals;
- opens the unified RAM in a Memory window (hex) and prints R0–R7, PC, SP, the flags, the OUT
  values and the memory words that matter.

A run is **VERIFIED** only when the source hash and the IN stream equal the originals. Any edit
makes it **EXPLORATORY**: results are shown and not checked, and the last line says so.
`import_ta_cases.do {folder}` copies the five sources into `cases/` and reports each as
identical to the verified original or as different.

**Release tooling (`scripts/release/`).** One script makes all three packages from one source;
validation covers the TA matrix, live edit, GUI and Memory window. Two defects were found and
fixed in it on the way:
- **False PASS.** ModelSim's `do` does not pass on an error raised inside `run.do`, so
  `ta_case.do` printed `VERIFIED PASS` after a failed run. Callers now read `RUN_RESULT`, and
  negative checks N2b, N5 and N6 prove that a failed run, a missing input and a timeout are
  rejected.
- **GUI launches.** A long `-do` string with quotes is split by the Windows command line, and
  vsim reused the pieces as options when loading the design, so GUI runs failed. GUI steps now
  go in a sourced Tcl file.

## 4. Existing tests that changed, and why

Every failure after the change was traced. None was silenced: each expectation now comes
from the new rule, and the programs that lost their purpose were repaired.

| Test | Failure | Resolution |
|---|---|---|
| P2_alu_io | `LDM R2,-1` / `LDM R3,-32768` no longer negative; flow changed (5 redirects, not 9) | the two constants come from data words via `LDD` (2 words, no flag change, like LDM); results identical to the original expectation |
| P4_branches_squash | `LDM R3,-1` / `LDM R4,-5` no longer negative; reached the `0BAD` fail path | same repair; original expectation unchanged |
| P3_shifts, P5_stack_fwd | the LDM's own write-back value only (00008000, 0000C000, 0000F123) | expectation updated; `SHL 16` and the 12-bit address wrap make the rest identical |
| P7_warm_reset_load | "R4 keeps 1234 across warm reset (A08)" | after reboot OUT R4 = 0 (cleared, and the cancelled DEAD10AD load never wrote it); M[301] = 0000CAFE |
| tb_sys_store_hold / warm_reset | R2 = FFFFB100 | 0000B100 (upper bits still nonzero, address bits 100 unchanged); final flags 000 |
| tb_be_backend directed + random | model LDM sign-extended; model kept registers through reset | model fixed; the DUT-side write record restarts at reset; random programs now start by loading R0–R7 with random 32-bit words (`LDD`) so coverage stays full; every coverage counter > 0 |
| tb_be_directed "store load iadd", "r0 and fixed operands" | FFFFBEF0/FFFFBEEF, FFFF8000 | 0000BEF0/0000BEEF, 00008000 |
| `isa_ref.py`, `fuzz.py` | model LDM, read of unwritten register | LDM zero-extends, unwritten reads 0; fuzz seed uses `LDM 0` + `IADD -n` |

New tests: `tb_dm_register_file_reset` (both RF forms: power-up, reset, write isolation, both
ports, repeated reset, reset beats a write) and `T01_reset_zero` (cold and warm reset, then
OUT R0..R7 and branches on the reset flags). A mutant RF without the clear fails both T01 and
P7.

## 5. Verification

**Regression on the final sources** (`build/ta/logs_r3/`):

| Suite | Result |
|---|---|
| Unit and system tests (`run_tests.py all`) | 78/78 PASS |
| Program suite, 29 programs × static/dynamic, per profile | optimized 58/58, dsp_only 58/58, reference 58/58 |
| Randomized differential fuzz vs `isa_ref`, seeds 1–40 × 2 modes | optimized 80/80, reference 80/80 |
| Wave paths (16 course + pipeline + prediction) | optimized dynamic, dsp_only static, reference static: PASS |
| Runner self-test (failure modes reported) | 25/25 |
| Assembler unit tests | 29/29 |

**Each package before zipping** (self-check on a clean copy): PASS for all three, including the
TA matrix.

**Each package from its ZIP**: `check_release.py` extracted each ZIP into
`C:\temp\cpu ta release check\` (a path with spaces) and ran everything from there, using only
the package. Results:

| Check | CPU-Optimized | CPU-DSP-Only | CPU-Reference |
|---|---|---|---|
| ZIP SHA-256 equals SHA256SUMS.txt | PASS | PASS | PASS |
| integrity | PASS | PASS | PASS |
| privacy | PASS | PASS | PASS |
| assemble | PASS | PASS | PASS |
| programs | PASS | PASS | PASS |
| full | PASS | PASS | PASS |
| external | PASS | PASS | PASS |
| equivalence | PASS | PASS | PASS |
| ta_import | PASS | PASS | PASS |
| ta | PASS | PASS | PASS |
| ta_edit | PASS | PASS | PASS |
| gui_ta | PASS | PASS | PASS |
| waves | PASS | PASS | PASS |
| gui | PASS | PASS | PASS |
| negatives | PASS | PASS | PASS |
| quartus | PASS | PASS | PASS |
| independence | PASS | PASS | PASS |
| pathlen | PASS | PASS | PASS |
| deep: README's longest parent folder (152–153 chars), simulate + compile | PASS | PASS | PASS |

Cross-package comparison (identical RTL, testbench, simulation scripts, assembler, programs and case files; `.qsf` files differ only in the generic lines): CPU-Optimized / CPU-DSP-Only PASS, CPU-Optimized / CPU-Reference PASS, CPU-DSP-Only / CPU-Reference PASS.

In-place Quartus compiles of the extracted projects reproduced the shipped figures exactly (462/383, 481/409; 599/649, 633/661; 653/646, 680/667 ALMs/registers).

**TA matrix** (`matrix.csv`, one row per archive × mode × case, with inputs, expected, actual,
cycles to HLT and the trace file):

| Case | Inputs (hex) | Mode | Optimized | DSP-only | Reference | Cycles to HLT | Mispredictions | Actual |
|---|---|---|---|---|---|---|---|---|
| OneOperand | E 10 | static | PASS | PASS | PASS | 22 | 0 | OUT F FFFFFFEA; SP=FFF CNZ=110 |
| OneOperand | E 10 | dynamic | PASS | PASS | PASS | 22 | 0 | OUT F FFFFFFEA; SP=FFF CNZ=110 |
| TwoOperand | 6 20 | static | PASS | PASS | PASS | 35 | 0 | OUT 1E0000; SP=FFF CNZ=100 |
| TwoOperand | 6 20 | dynamic | PASS | PASS | PASS | 35 | 0 | OUT 1E0000; SP=FFF CNZ=100 |
| Memory | 10FE19 21FFFF E5F320 600 | static | PASS | PASS | PASS | 41 | 0 | OUT -; SP=FFF CNZ=000; M[650]=7F5 M[651]=10FE19 M[7F5]=7F5 |
| Memory | 10FE19 21FFFF E5F320 600 | dynamic | PASS | PASS | PASS | 41 | 0 | OUT -; SP=FFF CNZ=000; M[650]=7F5 M[651]=10FE19 M[7F5]=7F5 |
| Branch | 30 50 100 300 FFFF FFFF 400 | static | PASS | PASS | PASS | 89 | 2 | OUT FFFF 80; SP=FFF CNZ=000; R6=401 R7=FFFF |
| Branch | 30 50 100 300 FFFF FFFF 400 | dynamic | PASS | PASS | PASS | 89 | 2 | OUT FFFF 80; SP=FFF CNZ=000; R6=401 R7=FFFF |
| BranchPrediction | none | static | PASS | PASS | PASS | 224 | 8 | OUT 4 8 10 20 40 80 100 200 400 800 6 C 18 30 60 C0 180 300 301; SP=FFF CNZ=000 |
| BranchPrediction | none | dynamic | PASS | PASS | PASS | 209 | 3 | OUT 4 8 10 20 40 80 100 200 400 800 6 C 18 30 60 C0 180 300 301; SP=FFF CNZ=000 |

30/30 PASS. Cycles and mispredictions are identical in the three profiles.

Cycles to HLT are counted after reset is released. Static and dynamic prediction commit the
same effects in every case and profile (checked).

## 6. Resources (Quartus Prime Lite 20.1.1, 5CSEMA5F31C6, default settings)

| Build | ALMs | Registers | DSP | RAM blocks | Block memory bits | Fmax (slow 85 °C) |
|---|---|---|---|---|---|---|
| **Optimized static** | **462** | **383** | 3 | 18 | 131,584 | 56.8 MHz |
| Optimized dynamic | 481 | 409 | 3 | 18 | 131,584 | 56.4 MHz |
| **DSP-only static** | **599** | **649** | 3 | 16 | 131,072 | 57.2 MHz |
| DSP-only dynamic | 633 | 661 | 3 | 16 | 131,072 | 58.7 MHz |
| **Reference static** | **653** | **646** | 0 | 16 | 131,072 | 91.2 MHz |
| Reference dynamic | 680 | 667 | 0 | 16 | 131,072 | 91.2 MHz |

Every build has 0 latches, positive hold slack and all `build.py` checks passing. Before this
release (main `0d41b7b`) the static figures were 440, 560 and 622 ALMs.

What the TA fixes cost, measured with A/B fits (`build/ta/attr*`; scratch trees, not shipped):

- **Optimized:** removing only the valid mask gives 441 ALMs and 373 registers. The register
  reset therefore costs about 22 ALMs and 14 registers there.
- **DSP-only:** the flip-flop clear costs about 5 ALMs (594 without it). Restoring LDM sign
  extension as well gives 593, so the two rule changes together cost at most about 6 ALMs.
  The remaining +33 over main is not seed noise: main gives 560/560/561 and the final tree
  599/594/598 at seeds 1/2/3. It appears in synthesis, where about 55 ALMs are now attributed
  to `decode_operands`, after source changes that do not change function. The exact cause is
  **not isolated**. Restoring main's shared write process does not recover it. This is a
  possible area follow-up; it does not affect correctness.
- **Reference:** +31 ALMs, not measured separately; probably the same mechanism.

Quartus messages (all builds): critical warnings 169085 (no pin locations), 332012 (no SDC)
and 332148 (default 1 GHz clock not met); warnings 15714, 18236, 292013 and 10036 (signals
assigned but never read). No errors, no latches.

## 7. Not verified (UNRUN)

- **Quartus Prime 16.1.0.196** (course grading version): not installed; every compile used
  20.1.1. The projects contain no version-specific setting, but 16.1 may report other ALM
  counts.
- **Another machine / another ModelSim:** every run used ModelSim ASE 2020.1 on this PC.
  The packages contain no absolute path (checked), and Python 3 must be on `PATH`, or `PYTHON`
  must be set.
- **A board:** no `.sof` was programmed (no pin assignments; the program RAM starts empty).
- **Whether the TA expects `IN` values timed differently:** the DO files feed each IN value
  when that IN executes, which is the only reading under which the cases' comments hold. A
  cycle-timed input works too (`IN_CYC`), but is not what the DO files use.

## 8. Policy questions for the TA

1. **Register reset.** We clear R0–R7 on reset because the cases read registers never written
   (e.g. `AND R6, R7, R6`, "R7 = 0 after reset"). Is this required? It costs about 22 ALMs in
   the optimized build.
2. **LDM.** We zero-extend (`LDM R3, FFFC` → 0000FFFC, as TwoOperand expects) and IADD
   sign-extends. Confirm.
3. **Register file in two M10K copies (Optimized) and shifter in DSP blocks** (Optimized,
   DSP-only): allowed for the area ranking? If not, DSP-only (no RF duplication) or Reference
   (no DSP) is the submission.
4. **SHR carry.** The handout's SHR row does not mention C; we set C to the last bit shifted
   out (as for SHL), and a count of 0 keeps C. The TA cases are unaffected.
5. **Grading tool version.** Is a 20.1.1 compile acceptable as evidence, or only 16.1?

## 9. Five-minute demonstration

1. Unzip `CPU-Optimized.zip`. In ModelSim: **File > Change Directory** → `CPU-Optimized/simulation`.
2. `do import_ta_cases.do {C:/path/to/TestCases}`. Five lines say "identical to the verified
   original".
3. `do OneOperand.do`. The waves (R0–R7, IN/OUT, PC, SP, flags, pipeline) and a Memory window
   open, and the transcript ends with `TA-CASE: VERIFIED PASS OneOperand`. Repeat for
   `TwoOperand`, `Memory` (memory words printed and visible in the Memory window), `Branch` and
   `BranchPrediction`. `set PRED dynamic` before a case shows the 2-bit predictor (fewer
   cycles in BranchPrediction: 209 vs 224).
4. **Live change:** edit `cases/OneOperand.asm` (e.g. `LDM R3, 0005` → `0006`), save, run
   `do OneOperand.do` again. The run is now EXPLORATORY and the second OUT becomes FFFFFFE9.
   New inputs: `set CASE_IN {F 10}` then `do OneOperand.do`. Restore the file (or import it
   again) to return to VERIFIED.
5. **Memory List:** **View > Memory List** → double-click `/tb_cpu_program/dut/u_ram/ram`;
   right-click → **Goto** `650`.
6. **Quartus:** open `quartus/processor.qpf`, **Start Compilation**, then **Flow Summary**
   (462 ALMs for Optimized static).

## 10. Reproduction

From the repository root, Windows with ModelSim ASE 2020.1 on `PATH` and
`QUARTUS_BIN=C:/intelFPGA_lite/20.1/quartus/bin64`:

```bash
python -m unittest discover -s assembler/tests             # 29 tests
python scripts/run_tests.py all                            # 78 unit/system tests
python scripts/cpu/run_suite.py --suite all --profile optimized --predictor both   # also dsp_only, reference
python scripts/cpu/fuzz.py --seeds 1-40 --profile optimized --predictor both       # also reference
bash build/ta/regress_r3.sh                                # all of the above, logs in build/ta/logs_r3
python scripts/release/package.py --rev WORKTREE --out build/release/final --ta-cases "<TestCases folder>"
python scripts/release/check_release.py --zips build/release/final --work "C:/temp/cpu ta release check" \
       --ta-cases "<TestCases folder>" --deep
python scripts/release/verify_source.py "C:/temp/cpu ta release check/CPU-Optimized extracted/CPU-Optimized/RELEASE.json" <commit>
```

After committing, keep these ZIPs and confirm with `verify_source.py` (tested: `RESULT MATCH`
against a snapshot of the current working tree, `MISMATCH` against `0d41b7b`), or rebuild with
`--rev <commit>`. Byte-identical rebuilds were not tested (Quartus output differs per run).
