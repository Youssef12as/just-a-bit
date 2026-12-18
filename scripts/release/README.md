# Submission packages: build and validate

Three self-contained ZIP files are made from one source revision by one script:

| Package | Profile | `USE_SYNC_RF` | `USE_DSP_SHIFT` | Register file | Shifter |
|---|---|---|---|---|---|
| `CPU-Optimized.zip` | `optimized` | true | true | two 8 x 32 M10K copies + 8-bit valid mask | DSP blocks |
| `CPU-DSP-Only.zip` | `dsp_only` | false | true | 256 registers in logic, one copy | DSP blocks |
| `CPU-Reference.zip` | `reference` | false | false | 256 registers in logic, one copy | logic |

All three have static not-taken prediction by default (Quartus revision `processor`) and the 2-bit
predictor as a second revision (`processor_dynamic`). There is one RTL tree: the packages differ
only in the `USE_SYNC_RF` / `USE_DSP_SHIFT` lines of their `.qsf` files and in the files generated
from their compiles (`.sof`, reports, README figures).

## Commands

Windows, from the repository root, with ModelSim and Quartus available as described in
[experiments/release/README.md](../../experiments/release/README.md) (`QUARTUS_BIN` set, `vsim` on
`PATH`):

```powershell
# the three ZIPs from HEAD (about 90 minutes: six compiles and three full self-checks)
python scripts/release/package.py --ta-cases "C:\path\to\TestCases"
# or from the uncommitted working tree: the source fingerprint goes into RELEASE.json
python scripts/release/package.py --rev WORKTREE --ta-cases "C:\path\to\TestCases"

python scripts/release/check_release.py --zips build/release/submission --work "C:\temp\cpu release check" `
       --ta-cases "C:\path\to\TestCases" --deep

# later: does a commit hold exactly the sources a package was built from?
python scripts/release/verify_source.py "C:\temp\cpu release check\CPU-Optimized\RELEASE.json" HEAD
```

`package.py` writes `CPU-Optimized.zip`, `CPU-DSP-Only.zip`, `CPU-Reference.zip` and
`SHA256SUMS.txt` to `build/release/submission/` (`--out` elsewhere inside `build/`; Git ignores
`build/`). `--suite package` skips the 28-program self-check. `check_release.py` needs a work
folder outside the repository and writes `release_validation.json` and `matrix.csv` there; the
evidence of every run stays next to them.

**TA test cases.** The five TA sources (`OneOperand.asm` ... `BranchPrediction.asm`) are course
files and are not committed or shipped. Each package carries what was written for them:
`cases/<Case>.expect` (every register write, memory write, flag write, OUT, the final state),
`cases/<Case>.stim` (the IN stream), `cases/<Case>.sha256` (the SHA-256 of the original, LF
line endings), and the DO scripts. `--ta-cases` points at a folder holding the originals; they
are imported with the package's own `simulation/import_ta_cases.do`, never copied by Python.

## How a package is made (`package.py`)

1. **Stage.** Every production file is read with `git show REV:path` (or, for `WORKTREE`, from the
   working tree with CRLF turned to LF), so the package holds the content with LF endings
   whatever the checkout: the 16 RTL files of
   [quartus/static/sources.txt](../../quartus/static/sources.txt), `tb_cpu_program.vhd` and its two
   packages, the three wave scripts (signal lines unchanged, new header comment), the assembler,
   the seven example programs and the TA case files of [verification/ta](../../verification/ta).
   The simulation scripts (`run.do`, `check_waves.do`, `ta_case.do`, `import_ta_cases.do`, the
   five case scripts), the README and the assembler guide come from [template/](template/). The
   `.qsf` files are generated from the profile table of
   [quartus/static/build.py](../../quartus/static/build.py); their only settings are the device,
   the top level, the output folder, the VHDL list and the three generics. Each program's
   `.expect` comes from the verification manifest or from `scripts/cpu/isa_ref.py`, and its
   `.mem` from the package's own assembler.
2. **Compile.** A copy of the stage is compiled exactly as shipped (`quartus_sh --flow compile
   processor -c <revision>` in `quartus/`) and must pass every check of `build.py`: generics at
   `processor` and `cpu_system`, register file and DSP mapping, predictor registers, 67 pins, no
   latch, no hold violation, fresh `.sof`. The `.sof` files and report tables go into the stage.
   Full `.rpt` files are not shipped: they hold absolute paths and the host name.
3. **Self-check.** [validate.py](validate.py) runs on another copy of the stage (see below); its
   results become `reports/verification_summary.md` and `verification_runs.csv`.
4. **Seal.** `RELEASE.json` lists the SHA-256 of every file and, under `source`, the revision
   (or `WORKTREE`, the HEAD it was based on, the uncommitted paths) and the SHA-256 of every
   source file read. No file may contain this machine's paths, user name or host name. The ZIP
   holds one top folder, entries in sorted order, all dated at the commit time of HEAD.

## What is validated (`validate.py`, `check_release.py`)

`validate.py PACKAGE --evidence DIR [--ta-cases DIR] [--gui] [--quartus]` drives only the package:
each simulation is a fresh `vsim -c -do "do ..."` in the package's `simulation` folder, and each
Quartus build compiles the package's own project in place. From the repository it uses only the
oracle (manifests, `isa_ref.py`), the trace checks of `run_suite.py` and the report parser of
`build.py`.

| Check | Passes when |
|---|---|
| integrity | every file matches `RELEASE.json`, and no other file exists |
| privacy | no file names this machine's paths, user or host |
| assemble | each `programs/*.asm` assembled from scratch equals the shipped `.mem` |
| programs | the seven package programs pass against their own `.expect`, static and dynamic |
| full | the 28 verification programs pass against the oracle, static and dynamic |
| external | [external/ext_validation.asm](external/ext_validation.asm), a program in no package, passes against hand-derived results and against `isa_ref`, with its final memory checked |
| equivalence | static and dynamic runs commit the same effects, program by program |
| ta_import | `do import_ta_cases.do {DIR}` copies the five sources, each identical to its recorded hash |
| ta | each case through its own DO file (`do Memory.do`), static and dynamic: `TA-CASE: VERIFIED PASS`, the profile line, branch events replayed, independent checkpoints from the TA comments read from the trace and the final memory, static and dynamic commit the same effects; one `matrix.csv` row per run |
| ta_edit | the demonstration flow: a source edited in place and a changed `CASE_IN` give `EXPLORATORY` runs with the new results; the restored source gives `VERIFIED PASS`; a missing IN value and a timeout are rejected |
| gui_ta | `Memory.do` in the GUI: verified, every course signal in the wave window, the RAM in a Memory window with M[650..651] = 7F5, 10FE19, screenshots |
| waves | `check_waves.do`: all 16 course signals and every pipeline and prediction signal resolve |
| gui | in the GUI, the wave window holds every course signal after `do run.do` |
| negatives | a wrong expected OUT, a missing program, a wave check on a failing run, a broken wave path and a dynamic revision without the predictor are each rejected |
| quartus | both revisions compile in place with every `build.py` check, compared with the shipped figures and the Phase 2D CSVs |
| independence | no log, expectation or Quartus source table names a file of this repository |
| pathlen | longest path inside the package after the runs |

`check_release.py` adds the SHA-256 check, extraction with PowerShell `Expand-Archive` into a path
with spaces, the file-by-file comparison of every pair of packages (identical except the two
generic lines of the `.qsf` files and the compile outputs) and, with `--deep`, a run and a
compile under the longest parent folder that the package README allows.

A note on ModelSim: `do` reports an error raised inside a called script but does not pass it on,
so a script that calls `run.do` (`ta_case.do`, `check_waves.do`) reads the global `RUN_RESULT`
(`PASS`, `DONE` or `FAIL`) instead; with `RUN_KEEP` set, `run.do` raises no error itself. GUI
checks put their steps in a Tcl file and pass only `source {file}` on the command line: a long
`-do` string with quotes is split by the Windows command line, and vsim then takes the pieces as
its own options when it loads the design.
