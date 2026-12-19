# Release 013: smaller Reference processor, and new programs from the instructor

Status: **built and validated (extracted-archive check PASS), not committed.** Branch `perf/reference-area` (local), on `main` at
`c38ba7e` (PR 13 merged). Only `CPU-Reference.zip` was rebuilt; the release 012 archives in
`build/release/final/` are kept unchanged as the fallback. Nothing has been committed, pushed or
merged.

## 1. Result

Quartus Prime Lite 20.1.1 Build 720, 5CSEMA5F31C6, default settings and seed, full processor
(`python quartus/static/build.py --profile reference`), no harness and no preload:

| Reference | ALMs | Registers | DSP | RAM blocks | Fmax (slow 85 C) |
|---|---|---|---|---|---|
| release 012, static | 653 | 646 | 0 | 16 (main RAM) | 91.2 MHz |
| **release 013, static** | **622** | 658 | 0 | 16 (main RAM) | 93.3 MHz |
| release 012, dynamic | 680 | 667 | 0 | 16 | 91.2 MHz |
| **release 013, dynamic** | **657** | 677 | 0 | 16 | 89.0 MHz |

Seeds 2 and 3 were fitted only to rank the candidates, never to report a figure. The baseline
gave 653 / 655 / 652 ALMs and release 013 gives 622 / 626 / 636: a median saving of 27 ALMs.
Registers include 25 to 34 copies that the fitter adds for routing; the design has 629 registers
(release 012: 621), 8 more for the valid mask.

The register file is 256 flip-flops in one bank, with two read ports and one write port, and no
RAM, MLAB or copy (fitter: no RAM in `register_file:u_rf`). The 16 M10Ks hold only the 4096 x 32
main memory. No DSP, no latch, no setting other than the Quartus defaults.

## 2. The change

Release 012 cleared the 256 register flip-flops on Reset (TA requirement: registers read 0 after
reset). Release 013 leaves those 256 flip-flops without a reset. An 8-bit valid mask, one bit per
register, is cleared by Reset and set by the first write to the register. A read of a register whose
bit is 0 returns 0, unless the write-back of the same edge supplies the register (the existing
bypass). This is the scheme the Optimized build already used for its block-RAM register file.

Why it is smaller: any reset on the bank, synchronous or asynchronous, kept Quartus from building
the two 32-bit 8-to-1 read multiplexers out of 7-input functions. With the reset, the fit used 9
seven-input and 434 six-input functions; without it, 135 and 266. The mask itself costs about 10
ALMs, so the net saving is about 30.

The bank has no reset and its read address comes from a register, so Quartus could map it to block
RAM. A `ramstyle` attribute on the array (`"logic"` for the flip-flop file, `"M10K"`, the existing
result, for the block-RAM file) rules that out. The first trial without the attribute was mapped to
two M10Ks (forbidden), and `build.py` rejected it.

Behaviour is unchanged. After every reset (cold, warm, repeated) each register reads 0 until it is
written, as before. The cycle counts of all five TA cases are identical to release 012 (22, 35, 41,
89, 224 static / 209 dynamic). The only visible difference is inside the simulation: the raw storage
array `u_rf/regs` keeps its old words after a warm reset. The course waves show
`/tb_cpu_program/regs_view`, the values an instruction reads (0 while the bit is 0), as they already
did for the Optimized build. The pipeline wave labels the raw array "RF storage (raw: ...)" and shows
the mask beside it.

Files: `rtl/decode/register_file.vhd`; `verification/integration/cpu/tb_cpu_program.vhd` (the
read-only register view applies the mask, as it already did for the block-RAM file; no check was
changed or weakened); `scripts/cpu/wave_debug.do` (label); `docs/decisions/architecture_updates.md`
(A08); `scripts/release/package.py` (README text).

Side effects: the DSP-only profile uses the same register file and drops from 599 to 571 ALMs.
Optimized is unchanged at 462 ALMs and 383 registers. Neither archive was rebuilt.

## 3. Experiments

Every row is a full fit of the processor with default settings; the RTL variants are in scratch
copies. The full table, with registers, Fmax and the verification of each candidate, is in
[013-reference-area-experiments.csv](013-reference-area-experiments.csv).

| Variant | ALMs (seed 1) | Verification | Decision |
|---|---|---|---|
| baseline (release 012) | 653 (652-655) | release 012 | - |
| diagnostic: no ID bypass (wrong) | 623 | - | sizes the bypass: about 30 |
| diagnostic: no register reset (wrong) | 611 | - | sizes the reset: about 42 |
| diagnostic: LDM sign-extended (wrong) | 643 | - | sizes the zero extension: about 10 |
| explicit per-register write enables | 653 | identical netlist | rejected |
| register file read in EX1, no ID bypass | 648 | screen PASS | rejected (-5) |
| register file read in EX1, bypass as WB source | 631 | screen PASS | rejected: beaten by the mask, does not combine with it |
| asynchronous clear of the 256 flip-flops | 644 | screen PASS | rejected (-9) |
| EX1 read + asynchronous clear | 653 / 633 | screen PASS | rejected |
| **valid mask, no reset on the bank** | **622** (622-636) | screen PASS, full regression | **accepted** |
| EX1 read + valid mask, without attribute | 501 / 561 | - | invalid: register file in M10K |
| EX1 read + valid mask (attribute) | 675 / 654 | screen PASS | rejected |
| mask + store payload through the ALU | 638 | screen PASS | rejected (+16) |
| mask + zero applied by clearing the capture registers | 628 | - | rejected (+6) |
| mask + redundant reset term removed from the RAM address | 625 (623-625) | - | rejected: -3 median, inside the noise, worse on seed 1 |

"Screen" is 75 unit and integration tests, the program suites of the Reference and DSP-only
profiles in both modes, and 40 randomized programs in both modes against the ISA model.

Two side findings:
- The open question of release 012, about 33 ALMs that seemed to come from function-neutral source
  changes, is most likely the register reset. In the Reference profile, removing the reset saves 42
  ALMs, and release 013 is back at 622, the figure of `main` before the TA fixes. The release 012
  DSP-only attribution had measured only about 5 ALMs for its no-clear variant, so the two
  experiments disagree and this is not fully settled.
- On a 2 % full device the fitter does not pack densely. About 120 ALMs are reported as
  "recoverable by dense packing", and one-seed differences of up to 14 ALMs come from that alone,
  hence the three-seed ranking.

## 4. What remains, and how much more is realistic

Fitter attribution of release 013 (ALMs, static, seed 1):

| Block | ALMs | What it is |
|---|---|---|
| register file | 152 | 256 flip-flops, two 32-bit 8-to-1 read multiplexers, bypass, valid mask |
| ALU | 144 | logic shifter in series with the single 32-bit adder, flags |
| frontend | 106 | fetch, PC and interrupt sequencing, RAM arbitration, two 12-bit adders |
| backend glue | 108 | pipeline registers' selections, write-back mux, EA adder input, flags, branch |
| forwarding | 44 | two 4-to-1 32-bit operand multiplexers |
| decode, dependency, control, SP, EA | 57 | |

Further reductions that keep the architecture, the ISA, the cycle behaviour and the restrictions are
small. The register file is close to its floor: 256 flip-flops and two 8-to-1 read ports. The
other ALU structures (parallel units, bit-reversed shifter; `experiments/execute/README.md`) were
larger; only DSP blocks were smaller, and
they are forbidden. The forwarding paths fix the cycle behaviour. The frontend holds the proven
interrupt sequencing, and the one candidate there gave a noise-level result. A further 5 to 15
ALMs may exist in that logic, at a risk that is not justified. Below 600 would need either a
change of architecture (fewer forwarding sources, which means more stall cycles) or non-default
fitter settings: both are excluded.

## 5. New programs from the instructor

The processor depends on no test program: nothing in the RTL refers to a case, address or value.
To check that, five new programs were written in the TA syntax, independent of the five TA cases
(`scripts/release/external/unseen/`):

- U1: ALU and flags, overflow, borrow, shifts by 0, 1F and 20, SETC/JC;
- U2: loads and stores over four memory regions, load-use, store-then-load, offset wrap;
- U3: recursive CALL, PUSH/POP, SWAP with itself;
- U4: nested counted loops, branches in both directions;
- U5: INT 0 and INT 1 handlers that change the flags, restored by RTI.

The new `simulation/run_external.do` runs any program with the inputs, interrupts and limit typed
as settings:

```
set ASM {C:/cases/New1.asm}
set IN  {5 FFFE 10}
set HW  {40}                optional: interrupt pulse at cycle 40
set PRED dynamic            optional
set MAX_CYCLES 5000         optional
do run_external.do
```

Every run assembles again, compiles into a new library, loads, resets and simulates. The waves show
R0-R7, PC, SP, the flags, IN.port and OUT.port, and the Memory window opens on the RAM. The README
of the package (section 1, "A new test case from the instructor") gives the full list of settings.

The package check runs it as a TA would (`validate.py`, check `run_external`, 17 sub-checks, all
PASS):
- the five programs in both modes, each checked against the ISA model's expectation (every OUT,
  memory write and register write in order, final registers, SP, flags, push, RTI and RET counts);
- a wrong expected OUT and a missing input value, both rejected;
- an interrupt given as a cycle number;
- a live edit of the source, rerun from a clean reset, then restored;
- in the GUI check, the course waves and the Memory window with the stored value.

Assumptions and limits for an unseen program:
- Numbers are hexadecimal unless `set HEX 0`.
- Every IN value must be listed, in execution order; an IN with no value left stops the run with
  a message.
- A program must stay inside 4096 words. The stack starts at FFF and grows down, so data placed
  near FFF can be overwritten by pushes.
- HW cycles count from the first cycle after reset. A pulse during an interrupt handler is held
  until RTI, as the hardware does.
- A run without `EXPECT` is observe-only. Its correctness rests on the verification above, not on
  a check of that run.

## 6. Verification of the final sources

Working tree with the change, `build/ra/regress_final.sh`, logs in `build/ra/final_logs/`:

| Check | Result |
|---|---|
| assembler unit tests | 29/29 |
| `run_tests.py all` (unit, integration, system smoke, all profiles) | 78/78 |
| program suites, reference / dsp_only / optimized, static and dynamic | 29/29 each, static and dynamic committed effects identical |
| randomized differential tests, fresh seeds never used before | 220/220 (reference seeds 1001-1060, dsp_only 2001-2025, optimized 3001-3025, both modes) |
| wave path checks (reference static and dynamic, optimized dynamic, dsp_only static) | PASS, 16 course signals |
| runner self-test | PASS |
| Quartus, optimized and dsp_only from the same sources | 462 and 571 ALMs, every build check PASS |

## 7. CPU-Reference.zip

`build/release/013/` (Git ignores `build/`):

| File | Bytes | SHA-256 |
|---|---|---|
| `CPU-Reference.zip` | 547,687 | `2188dde9ec489fb97a538569151f47ac22facdd5d825b0f65a38e6b2448ca640` |

`RELEASE.json` records `source.kind = worktree`, head `c38ba7ef5f4502bf897821c357fef9ea945b716b`,
fingerprint `77f7b1b1e4ca5cc2c1bdb8776a92751ea72d1dc1a7f64f961f132b4153173478`, and the SHA-256
of each of the 43 source files. After a commit, `python scripts/release/verify_source.py
build/release/013/stage/CPU-Reference/RELEASE.json <commit>` must print `RESULT MATCH`.
`SHA256SUMS.txt` now has LF line endings, so `sha256sum -c` accepts it as it is.

Self-check of the package (`package.py`): every check PASS, including the ten TA runs (VERIFIED
PASS, cycles as in section 2), the TA live edit and its negatives, `run_external`, the 28
verification programs, static and dynamic equivalence, the wave paths and path length.

Extracted-archive validation (`check_release.py --deep`, folder with spaces): see section 8.

## 8. Extracted-archive validation

The archive was extracted into `C:\temp\ref 013 check\` (a short path with spaces). Then
`check_release.py --deep` ran every check from the extracted copy alone: **RESULT PASS**.

| Check | Result |
|---|---|
| integrity (`SHA256SUMS.txt`, file list), privacy (no TA source, no personal data) | PASS |
| assembler, and the 28 verification programs, static and dynamic | PASS |
| `run_external.do`: 5 unseen programs x 2 modes, wrong-OUT and missing-IN negatives, HW interrupt, live edit, GUI with Memory List | PASS (17/17) |
| TA import (hashes match), then the ten TA DO runs | 10/10 PASS: OneOperand 22, TwoOperand 35, Memory 41, Branch 89 (2 misses), BranchPrediction 224 static (8) and 209 dynamic (3) cycles, identical to release 012 |
| TA live edit, then GUI TA run with waves and the Memory List | PASS |
| wave paths, GUI, negatives | PASS |
| Quartus rebuild from the archive | processor 622 ALMs / 658 registers, processor_dynamic 657 / 677: the shipped figures |
| independence (no path back to the repository), path length | PASS |
| deep path (parent folder 152 characters, the README limit) | simulation PASS, Quartus exit 0, `.sof` produced, longest path 251 |

The checker decides from the transcripts. I also opened the extracted copy in the ModelSim GUI
myself, ran U2 through `run_external.do`, and saw the Memory List and the Memory Data window for
`u_ram/ram` working. One weakness of the evidence: the screenshots the checker saves capture the
whole screen, and during this run ModelSim wasn't the front window, so those images show the
editor. They were not used to decide anything.

## 9. Not run

- Quartus 16.1.0.196 (the course version) is not installed. Every figure is from 20.1.1. The
  project files contain no version-specific setting, but 16.1 may pack differently.
- No board test. No gate-level or timing simulation. Timing is diagnostic only: there is no SDC,
  as in every earlier release.
- The CPU-Optimized and CPU-DSP-Only archives were not rebuilt; they remain the release 012
  archives.

## 10. Reproduction

From the repository root, with `QUARTUS_BIN=C:/intelFPGA_lite/20.1/quartus/bin64` and ModelSim on
PATH:

```sh
python quartus/static/build.py --profile reference --predictor static     # 622 ALMs
python quartus/static/build.py --profile reference --predictor dynamic    # 657 ALMs
bash build/ra/regress_final.sh                                            # section 6
python scripts/release/package.py --rev WORKTREE --packages CPU-Reference \
       --out build/release/013 --ta-cases <folder with the five TA sources>
python scripts/release/check_release.py --zips build/release/013 --packages CPU-Reference \
       --work "C:/temp/ref 013 check" --deep --ta-cases <same folder>
```

Experiments: `build/ra/fit.py` runs a variant folder (`build/ra/variants/<name>`) as a full fit of a
fresh copy (`python build/ra/fit.py run <name> --seeds 1,2,3`); results go to `build/ra/results.csv`.
These scratch tools are not part of the repository.
