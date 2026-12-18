# Release 011: submission packages

> **Superseded by [012-ta-release.md](012-ta-release.md).** These packages fail the official TA
> test cases (registers were not cleared by reset, and LDM sign-extended). Do not submit them.

Two self-contained submission packages were built from `origin/main` at `0d41b7b` (the merge of
PR #11, Phase 2D), validated before zipping, then validated again after extraction from the ZIP
files with no use of the repository. **Result: PASS for both packages.** Every resource figure
equals the Phase 2D record, and every program has the Phase 2D cycle count.

## 1. The deliverables

| Package | `USE_SYNC_RF` | `USE_DSP_SHIFT` | Size | SHA-256 |
|---|---|---|---|---|
| `CPU-Optimized.zip` | true | true | 498,719 bytes | `9861315ede16dde9822896f99f445545a8c991c63d34af89d440af700f66ffbb` |
| `CPU-DSP-Only.zip` | false | true | 513,130 bytes | `e9a0ee059e2ce8009acb97b44b6c70816215e1d0b0b085475642e663ae59a7db` |

Both come from `build/release/submission/` (not in Git), with `SHA256SUMS.txt`. Each holds one
top folder of 70 files:

| Folder | Contents |
|---|---|
| `README.md` | beginner guide: Quartus, ModelSim, loading a program, waves, switching prediction, reports, limitations |
| `RELEASE.json` | configuration, source revision, tool versions, SHA-256 of every file |
| `quartus/` | `processor.qpf` with revisions `processor` (static, opens by default) and `processor_dynamic`; the two `.qsf` files; `output_files/processor.sof` and `processor_dynamic.sof` |
| `rtl/` | the 16 production VHDL files of `quartus/static/sources.txt`, unchanged |
| `sim/` | `run.do`, `check_waves.do`, `wave.do` (16 course signals), `wave_pipeline.do`, `wave_predict.do`, `tb/` (the program testbench and its two packages) |
| `assembler/` | `assembler.py` and a self-contained syntax and instruction guide |
| `programs/` | 7 programs, each with `.asm`, `.mem`, `.expect` and, when needed, `.stim` |
| `reports/` | `resource_utilization.md`, `verification_summary.md`, `verification_runs.csv`, `resources.json`, Quartus summaries and report tables |

Left out on purpose: experiments, the Phase 2C ALU candidates, development notes and phase
instructions, the unit benches and runner, `build/`, caches, and full Quartus `.rpt` files (they
contain absolute paths and the host name; the package carries the relevant tables instead).

## 2. How they are made

`python scripts/release/package.py` ([scripts/release/README.md](../../scripts/release/README.md)):

- **One source tree.** Every production file is read with `git show 0d41b7b:<path>`, so the packages
  hold the committed blobs (LF endings) whatever the checkout. There is one RTL tree. The
  cross-package comparison after extraction found the 52 shared files (RTL, testbench, wave and run
  scripts, assembler, programs) byte-identical. The `.qsf` files differ in one line,
  `set_parameter -name USE_SYNC_RF true|false`.
- **One configuration source per package.** `sim/run.do` reads the VHDL list and the three generics
  from `quartus/processor.qsf` (static) or `processor_dynamic.qsf` (dynamic). Simulation and
  synthesis therefore cannot differ, and the testbench fails a run unless the elaborated units
  report those generics. A dynamic revision without the predictor is rejected (negative N4).
- **Relative paths throughout.** The `.qsf` files name `../rtl/...`. The `.qpf` and `.qsf` hold no
  version-specific setting. The output folder is `quartus/output_files`.
- **Compiled as shipped.** A copy of each package is compiled with `quartus_sh --flow compile
  processor -c <revision>` and must pass every check of `quartus/static/build.py`. Its `.sof` files
  and report tables go into the package.
- **Sealed.** Each package records the SHA-256 of every file, and no file may name this machine's
  paths, user or host. ZIP entries are sorted and dated at the commit time.

Changes outside `scripts/release/`: `quartus/static/build.py`'s `read_results` takes an optional
revision name and log path. Its defaults keep the old behaviour, and re-reading the recorded
Phase 2D builds gives the same figures with no failed check. No RTL, testbench, wave script or
assembler file changed.

## 3. Validation of the extracted ZIP files

`python scripts/release/check_release.py --zips build/release/submission --work "<scratch>\release check" --deep`:

1. The SHA-256 of each ZIP matched `SHA256SUMS.txt`.
2. Each ZIP was extracted with PowerShell `Expand-Archive` (not Python) into a new folder outside
   the repository: `...\Temp\claude\...\release check\CPU-Optimized extracted\`. The path contains
   spaces and is 110 characters long.
3. `validate.py` then ran on the extracted tree. Each simulation is a fresh `vsim -c` in the
   package's `sim` folder running `do run.do`, which deletes and recreates `work/`. Each Quartus
   build compiles the package's own project in place, starting with no `db/`. The repository
   supplied only the oracle (manifests, `isa_ref.py`) and the trace checkers. The oracle's
   programs and expectations were copied into the evidence folder first, so the independence check
   could require that no log, expectation or Quartus source table names a repository file.

| # | Requirement | CPU-Optimized | CPU-DSP-Only |
|---|---|---|---|
| 1 | Assemble from scratch: each of the 7 `.asm` files with the package assembler equals its shipped `.mem` (4096 lines) | PASS | PASS |
| 2 | Load the image and run ModelSim (`run.do` preloads it into the unified RAM) | PASS | PASS |
| 3, 4 | Architectural results. Package programs: 14/14 runs against their own `.expect`. The 28 verification programs: 56/56 runs against the oracle (OUT sequence, every RAM write, every register write in order, final registers, SP, flags, pushes, RET/RTI, halt) | PASS | PASS |
| 5 | Waveform signals: `check_waves.do` resolves 16 course + 27 pipeline + 16 (static) or 24 (dynamic) prediction signals. GUI run: the saved wave window holds all 16 course labels (67 signals with `VIEW all`) | PASS | PASS |
| 6 | New external program ([ext_validation.asm](../../scripts/release/external/ext_validation.asm), in neither package): 4/4 runs against hand-derived results and against `isa_ref`, final memory words checked | PASS | PASS |
| 7 | Static and dynamic prediction: every run in both modes. The 2-bit counters were replayed against the model, and committed effects were identical in 37/37 programs | PASS | PASS |
| 8, 9 | Clean Quartus compile of both revisions in place: no error, exact file list, generics at `processor` and `cpu_system`, mapping, 67 pins, no latch, no hold violation, new `.sof` | PASS | PASS |
| 10 | Resources against Phase 2D (table below) | equal | equal |
| | Negative controls: wrong expected OUT, missing program, broken wave path, dynamic revision without the predictor. Each was rejected with exit code 1 | PASS | PASS |
| | Integrity (70 files, SHA-256) and privacy | PASS | PASS |
| | Independence: nothing compiled or read from the repository | PASS | PASS |
| | Deep path: extracted under a 152/153-character parent folder, sort8 simulated, static revision compiled | PASS | PASS |

## 4. Resources against Phase 2D

Quartus Prime Lite 20.1.1 Build 720, 5CSEMA5F31C6, default settings, seed 1. "Shipped" is the
compile made by the packaging script; "rebuilt" is the compile in the extracted folder; "Phase 2D"
is `experiments/release/fits.csv` and `fits_dsp_only.csv`.

| Build | ALMs (Phase 2D / shipped / rebuilt) | Registers | DSP | RAM blocks | Block memory bits | Register file |
|---|---|---|---|---|---|---|
| **Optimized static** | **440 / 440 / 440** | **379 / 379 / 379** | 3 | 18 | 131,584 | 2 M10K, 512 bits |
| Optimized dynamic | 471 / 471 / 471 | 396 / 396 / 396 | 3 | 18 | 131,584 | 2 M10K, 512 bits |
| **DSP-only static** | **560 / 560 / 560** | **640 / 640 / 640** | 3 | 16 | 131,072 | logic, 256 registers |
| DSP-only dynamic | 593 / 593 / 593 | 667 / 667 / 667 | 3 | 16 | 131,072 | logic, 256 registers |

No difference to investigate: all four builds equal Phase 2D in every column, and so do Fmax
(59.19, 58.20, 59.02 and 57.74 MHz) and hold slack. The rebuilt `.sof` files are not bit-identical
to the shipped ones, although the resources are the same: Quartus writes per-compile data into
the file. The same holds for the ZIP files, which contain the `.sof` files and dated reports. The
RTL, scripts, testbench, programs and expectations are reproducible byte for byte from the
revision.

Same timing as Phase 2D: in all 56 runs of the 28 verification programs, the cycles to HLT, the
conditional branches and the mispredictions equal `programs.csv` (optimized) and
`programs_dsp_only.csv` (dsp_only). SORT8 takes 877 cycles static and 835 dynamic (38 and 24
misses) in both packages.

## 5. Path length

The longest file that compiling and simulating create is
`<package>/quartus/incremental_db/compiled_partitions/processor_dynamic.root_partition.map.hbdb.hb_info`.
It is 106 characters from the package folder for CPU-Optimized and 105 for CPU-DSP-Only. Under the
Windows limit of 260 characters, the parent folder must therefore stay under 152 (Optimized) or
153 (DSP-only) characters; each README states its own limit. The deep test used exactly those
lengths and passed. Beyond them, Quartus would create paths of 260 characters or more; that was
not tried, because the outcome depends on the Windows long-path setting and on the tool, and it
is outside the documented use. Spaces in paths are supported throughout: the repository path,
the validation path and the deep path all contain spaces. One tool limit was found and worked
around: ModelSim's `do` cannot take a script path with spaces, so `run.do` loads the wave scripts
by bare name from `sim`.

## 6. Problems found during this work

| Problem | Effect | Fix |
|---|---|---|
| Wave scripts loaded by absolute path in the GUI | with spaces in the path, `do` failed: with `VIEW all` the run aborted with an empty message, otherwise the waves stayed empty | load by bare name from `sim`; the GUI check now saves the wave window and requires all 16 course labels |
| `mem save` header lines | `final_memory.mem` had 3 comment lines and was not in `.mem` format | `run.do` strips them; the validator requires exactly 4096 hex lines |
| Array `examine` | all registers were printed on the `R0` line | each register examined separately |
| Quartus warning text | carried the absolute compile path into `resources.json`. The privacy check stopped the first build before anything was zipped | paths made relative to the package; privacy is checked right after the compile |
| CRLF working tree (`core.autocrlf=true`) | a probe failed on `sources.txt` | production files read from Git blobs |

None of these touched the processor. The RTL is that of `0d41b7b`.

## 7. Tools and revision

| Item | Value |
|---|---|
| Source revision | `0d41b7bd81955bda59fa1e064be028f79ff3fe12` (`origin/main`, merge of PR #11) |
| Branch | `release/011-submission-packages` |
| Python | 3.11.4 |
| Simulator | ModelSim - Intel FPGA Starter Edition 2020.1 (vsim 2020.02) |
| Synthesis | Quartus Prime Lite 20.1.1 Build 720 |
| Extraction | Windows PowerShell 5.1 `Expand-Archive`, Windows 11 |

`RELEASE.json` records the SHA-256 of the packaging scripts used. They were not yet committed when
the ZIP files were built (`packaging_tools_committed: false`). The branch commits the same files,
so the recorded hashes identify them.

## 8. Status

| Item | Status |
|---|---|
| Both packages built, validated before zipping and after extraction | PASS |
| Resources equal Phase 2D (440/379 optimized, 560/640 dsp_only, static) | PASS |
| Quartus Prime 16.1.0.196 (grading version) | **UNRUN**: not installed here. The project files hold no version-specific setting, but 16.1 must still open and compile them, and its ALM count may differ |
| Programming a DE1-SoC board | **UNRUN**: no board, no pin assignments; the `.sof` starts with an empty program RAM |
| Professor-provided programs | **UNRUN**: none available yet. The assembler accepts the syntax described in the package and rejects anything else with a line number |
| Report screenshots (Flow Summary) | outstanding: to be taken from Quartus, ideally 16.1 |
