# Release: build, simulate and measure the final core

Every command below runs from the repository root in Windows PowerShell, on a fresh checkout. They were
tested that way; the tested revision and tool versions are in
[docs/reports/02D-final-core.md](../../docs/reports/02D-final-core.md). Everything generated goes to `build/`,
which Git ignores.

## 1. Tools

| Tool | Tested version | Needed for |
|---|---|---|
| Python | 3.11.4 (standard library only) | assembler, runners, reports |
| ModelSim - Intel FPGA Starter Edition | 2020.1 (vsim 2020.02) | simulation, waves |
| Quartus Prime Lite | 20.1.1 Build 720 | synthesis, fit, `.sof` |

Not tested: Quartus Prime 16.1.0.196, the version used for grading. Its fit is still to be run (section 7).
Other ModelSim releases were not tried.

Put the tools on the path of the current PowerShell window (adjust the folder if Quartus is installed
elsewhere):

```powershell
$env:Path = "C:\intelFPGA_lite\20.1\modelsim_ase\win32aloem;$env:Path"
$env:QUARTUS_BIN = "C:\intelFPGA_lite\20.1\quartus\bin64"
```

## 2. Builds

Three generics of `processor` (and of `cpu_system`) choose the build. All three default to `false`, so an
unmodified instantiation is the reference design.

| Profile | `USE_SYNC_RF` | `USE_DSP_SHIFT` | Use |
|---|---|---|---|
| `reference` | false | false | Phase 2C design, register file in logic |
| `optimized` | true | true | release candidate: register file in M10K, shifter in DSP blocks |
| `dsp_only` | false | true | fallback without register-file duplication: register file in logic, shifter in DSP blocks (qualified in the report, section 10) |

`ENABLE_DYNAMIC_PREDICTOR` adds the 2-bit predictor (`--predictor dynamic`). The static build
(`--predictor static`) is the one that competes for the area ranking. Each generic can be switched on its own
in `rtl/top/processor.vhd` or with `set_parameter` in a Quartus project. The scripts below take
`--profile` and `--predictor`.

## 3. Assemble a program

```powershell
python assembler/assembler.py verification/programs/phase2d/sort8.asm -o build/sort8.mem
```

`build/sort8.mem` holds 4096 lines, one 32-bit word each. `sort8.asm` sorts eight signed words, prints them in
order and then prints their sum.

## 4. Load and run it in ModelSim, with the expected output

```powershell
python scripts/cpu/run_program.py verification/programs/phase2d/sort8.asm --expect experiments/release/sort8.expect --profile optimized --predictor dynamic --max-cycles 2000
```

The script assembles the program, loads the image into `cpu_system` through its simulation-only preload
port, runs until HLT plus 12 quiet cycles and compares the OUT sequence and final SP with
[sort8.expect](sort8.expect). Expected result:

```text
BUILD  : profile=optimized predictor=dynamic
RESULT : PASSED (exit=0) cycles=847 halted=true issues=364 outs=9 mem_wrs=30 out_port=0x00008025 sp=0xFFF ccr=100
STATS  : halt_cycles=835 retired=365 cond=71 correct=47 misses=24 trace=...\cpu_events.log
```

`--predictor static` gives the same outputs with `halt_cycles=877` and 38 misses. `halt_cycles` counts from
the first active edge to the first halted cycle; `retired` counts each instruction once, the HLT included. `cpu_events.log` lists every
write-back, OUT, RAM write, redirect and branch event (`CYC n BP pc=... pred=... actual=... miss=...`). A
`.mem` file can be given instead of the `.asm`.

## 5. Open the waveform

```powershell
vsim -do "set DEMO_ASM verification/programs/phase2d/sort8.asm; set DEMO_EXPECT experiments/release/sort8.expect; set DEMO_PROFILE optimized; set DEMO_PREDICTOR dynamic; set DEMO_MAX 2000; do scripts/cpu/demo_wave.do"
```

The GUI opens with the course signals (clock, reset, interrupt, ports, PC, SP, flags, R0 to R7). With dynamic
prediction it also opens [wave_predict.do](../../scripts/cpu/wave_predict.do): the header in ID, Word 2 (T),
F, the taken prediction, the fetch grant and address, the branch's original PC, its outcome and miss, the
correction (`branch_redirect`, `branch_pc`), the flags and the global predictor state. Set `DEMO_PREDICT 1` to
show it with static prediction too, and `DEMO_DEBUG 1` for the pipeline view. The transcript ends with
`DEMO_WAVE: PASS`.

To check every wave path without the GUI:

```powershell
$env:WAVE_CHECK_PROFILE = "optimized"; $env:WAVE_CHECK_PREDICTOR = "dynamic"
vsim -c -do "do scripts/cpu/check_wave_paths.tcl"
```

## 6. Switch prediction

In simulation: `--predictor static` or `--predictor dynamic` (sections 4 and 8), or `DEMO_PREDICTOR` in the
wave launcher. In Quartus: `--predictor` in section 7, or set `ENABLE_DYNAMIC_PREDICTOR` in
`rtl/top/processor.vhd`. Both modes produce the same committed results; only timing differs.

## 7. Quartus builds

```powershell
python quartus/static/build.py --profile optimized --predictor static
python quartus/static/build.py --profile optimized --predictor dynamic
python quartus/static/build.py --profile reference --predictor static
python quartus/static/build.py --profile dsp_only --predictor static
```

Each build takes a few minutes and ends with `RESULT OK` only if every check passed: no errors, the exact
source list, a fresh `.sof`, the program RAM in M10K, no latch, 67 pins, no hold violation, the generic
values at `processor` and at `cpu_system`, and the expected mapping (register file in 2 M10K blocks exactly
when `USE_SYNC_RF`, DSP blocks only in the ALU and only when `USE_DSP_SHIFT`, the 16 predictor registers only
when dynamic). Outputs, for example for `optimized_static`:

| What | Path |
|---|---|
| Programming file | `build/quartus/optimized_static/processor.sof` |
| Flow Summary | `build/quartus/optimized_static/processor.flow.rpt`, or open `processor.qpf` in Quartus |
| Fitter report | `build/quartus/optimized_static/processor.fit.rpt` |
| Results as JSON | `build/quartus/optimized_static/result.json` |

All three seed-1 builds and the fit CSV in one command:

```powershell
python experiments/release/fits.py
```

It writes `build/release/fits.csv`. The copy reported for the tested revision is [fits.csv](fits.csv).
The two `dsp_only` builds go to their own CSV, so the file above is kept
([fits_dsp_only.csv](fits_dsp_only.csv)):

```powershell
python experiments/release/fits.py --builds dsp_only:static,dsp_only:dynamic --csv build/release/fits_dsp_only.csv
```

The `.sof` configures the processor with an empty program RAM: the design has no RAM initialization file and
no on-board loader. Programs are loaded in simulation only.

## 8. Program suite and statistics

```powershell
python scripts/cpu/run_suite.py --suite all --profile optimized --predictor both --program-csv build/release/programs.csv
```

It runs the 28 programs of `verification/programs/phase2c` and `phase2d` in both modes (56 runs, 7 to 12
minutes on the test machine, depending on load). Besides each program's expected results, it checks every branch event against
the predictor model and requires the two modes to have the same committed effects. Then it runs the negative checks. The CSV gets one row per program
and mode: cycles to HLT, retired instructions, conditional branches, correct predictions, misses, accuracy
and CPI. The copy for the tested revision is [programs.csv](programs.csv).

The reference profile gets a smoke run in both modes, with its own CSV
([programs_reference.csv](programs_reference.csv)):

```powershell
python scripts/cpu/run_suite.py --case SORT8 --case D04_hand --profile reference --predictor both --program-csv build/release/programs_reference.csv
```

The full suite on `dsp_only`, and the row-by-row comparison with the optimized CSV (same program, mode and
stimulus; committed effects must be identical) ([programs_dsp_only.csv](programs_dsp_only.csv)):

```powershell
python scripts/cpu/run_suite.py --suite all --profile dsp_only --predictor both --program-csv build/release/programs_dsp_only.csv
python experiments/release/compare_profiles.py build/release/programs.csv build/release/programs_dsp_only.csv
```

The other checks: `python scripts/run_tests.py all` (unit and system benches),
`python experiments/release/mutants.py` (injected defects must be caught) and
`python -m unittest discover -s assembler/tests`.

Randomized differential programs (generated from fixed seeds, checked against the ISA model and, in dynamic
mode, the branch-event model; a failing seed is kept and shrunk under `build/phase2c/fuzz/`):

```powershell
python scripts/cpu/fuzz.py --seeds 1-40 --profile optimized --predictor both --minimize
```

The self-audit's fault injection (14 faults in staged copies, each run against the suite and fuzz seeds
1-10; production sources are not touched):

```powershell
python experiments/release/mutants.py --audit
```

A detector counts as having caught a fault only with exit code 1, a complete report and a functional
diagnostic (a failed bench check, branch-event check or RTL assertion) for every failed program or seed.
Any other exit, a missing diagnostic, an incomplete run or tool trouble is reported as `ERROR` for that
detector. The tests of this rule need no simulator:

```powershell
python -m unittest discover -s experiments/release
```

## 9. Run a course program

1. Write the program in the course assembly syntax (see `assembler/examples/isa_showcase.asm`). Put the
   reset vector in `M[0]` (`.org 0` then `.word main`), the hardware interrupt vector in `M[1]` and the
   `INT 0`/`INT 1` vectors in `M[2]` and `M[3]`.
2. Inputs for `IN`: write a stimulus file with one line per value, `IN_CYC <cycle> <hex value>`, for example
   `IN_CYC 0 0000002A` to present 0x2A from the first cycle. A hardware interrupt at a given cycle is
   `HW_CYC <cycle>`.
3. Run it without expectations to see what it does:

   ```powershell
   python scripts/cpu/run_program.py my_program.asm --stim my_program.stim --observe --profile optimized --predictor static --max-cycles 5000
   ```

4. To check it, write an expectation file like [sort8.expect](sort8.expect) (`CHECK_OUTS` then one `OUT`
   line per value, optionally `SP`, `CCR` and `REG n value`), pass it with `--expect` and drop `--observe`.
   Then open its waveform with `DEMO_ASM` and `DEMO_STIM` (section 5).

## 10. Architecture delta for the report

- Register file: with `USE_SYNC_RF` the two read ports become registered reads of the array, which Quartus
  maps to two 8 x 32 M10K blocks (one copy per read port, both written by the single WB port). The value
  that the array read misses (the WB write of the same edge, an immediate, a CALL return address or, with
  dynamic prediction, the fall-through address F) is captured in the ID/EX1 register and selected by
  forwarding code 10. No new pipeline stage, no new write port.
- Shifter: with `USE_DSP_SHIFT` SHL and SHR multiply by a power of two in DSP blocks (3 blocks). Flags and
  all other operations are unchanged.
- Prediction: with `ENABLE_DYNAMIC_PREDICTOR` one global 2-bit predictor (the course slide's FSM, release
  014) predicts JZ, JN and JC in the cycle their Word 2 issues; a taken prediction fetches T at once. EX2 compares
  outcome and prediction and redirects only on a miss, to T or to F. Without it, the static design (predict
  not taken) is unchanged.

The full description, results and limitations are in
[docs/reports/02D-final-core.md](../../docs/reports/02D-final-core.md).
