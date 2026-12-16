# Simulation scripts

ModelSim test runner for the processor. Run all commands from the repository root. Any working directory is fine, and paths may contain spaces. Everything the runner generates goes under `build/`, which git ignores.

Requirements:

- ModelSim (`vsim`) on `PATH`, or set the `VSIM` environment variable, or pass `--vsim <path>`. This was tested with ModelSim Intel FPGA Starter Edition 2020.1.
- Python 3.8 or later, standard library only.

## Commands

```sh
python scripts/run_tests.py all                      # every registered test
python scripts/run_tests.py run tb_isa_pkg           # one test
python scripts/run_tests.py run "tb_mem_*"           # glob over registered tests
python scripts/run_tests.py run tb_mem_image_check --image path/to/program.mem
python scripts/run_tests.py list                     # registered tests
python scripts/run_tests.py selftest                 # check the runner itself (~3 min)
```

Options for every command:

- `--timeout S`: wall-clock seconds allowed per simulator process. The default is 180.
- `--verbose`: print the full simulator output. Full logs are always kept in `build/sim/logs/<test>.log`.
- `--vsim PATH`: the simulator executable to use.

| Exit | Meaning |
| ---: | --- |
| 0 | Every selected test passed. |
| 1 | At least one test failed: compile, design load, failed check or assertion, time limit, or no PASS marker. |
| 2 | Usage error: unknown test, empty selection, bad arguments, or a broken `tests.tcl`. |
| 3 | A simulator hung and was killed by `--timeout`. |
| 4 | `vsim` was not found, or the simulator exited without a RESULT line matching its exit code. |

### Without Python

The runner core is plain ModelSim Tcl. It has no wall-clock timeout. In batch mode it also stops at the first design-load error, because `vsim -c` exits (code 12) when a design fails to load. That is why `run_tests.py` starts one simulator process per test.

```sh
cd build/sim     # optional: keeps vsim's transcript file out of the root
vsim -c -do "source ../../scripts/modelsim/runner.tcl; runner::batch all"
vsim -c -do "source ../../scripts/modelsim/runner.tcl; runner::batch run tb_isa_pkg"
```

From the ModelSim GUI console (from the repository root):

```tcl
source scripts/modelsim/runner.tcl
runner::main run tb_isa_pkg
```

## How a test is judged

For each test the runner does the following, in order:

1. It deletes and recreates `build/sim/<test>/`, then creates a fresh `work` library there.
2. It runs the test's `-setup` command, if it has one (for example, fixture generation).
3. It compiles `-sources` in the order listed, so list packages first. Files under `rtl/` compile as VHDL-93 with `-check_synthesis`, which matches the Quartus 16.1 default language. All other files compile as VHDL-2008.
4. It loads the top level with `-t ps` and breaks on any assertion of severity error or worse.
5. It runs for the registered simulation `-limit` (default 1 ms).

A test **passes only if** the run stopped before the limit and the testbench wrote `PASS <name>` to `tb_result.txt`. A testbench does both by calling `tb_pass("<name>")` from `verification/unit/common/tb_util_pkg.vhd` as its last action.

A failure is reported as one of these categories:

- `compile`
- `load`
- `stopped`: a failed check or assertion before `tb_pass`.
- `timeout`: the limit was reached without a PASS marker. ModelSim advances time to the limit even when nothing is scheduled, so a testbench that goes idle without calling `tb_pass` is also reported here.

## Adding a test

1. Write a self-checking testbench. Use `check` and `check_equal` from `tb_util_pkg`, and end it with `tb_pass`.
2. Register it in a `tests.tcl` file anywhere under `verification/`. The runner finds every such file:

   ```tcl
   runner::test tb_alu -limit {10 us} -sources {
       rtl/common/cpu_types_pkg.vhd
       rtl/common/isa_pkg.vhd
       rtl/execute/alu.vhd
       verification/unit/common/tb_util_pkg.vhd
       verification/unit/execute/tb_alu.vhd
   }
   ```

   The other options are:

   - `-top ENTITY`: the top level, if it differs from the test name.
   - `-generics {NAME VALUE ...}`
   - `-setup PROC`: called with the run directory before compiling.
   - `-image_generic NAME`: the string generic that receives `--image`.

## Memory image check

`.mem` is the team's simulation interchange format:

- ASCII, exactly 4096 lines. Line 1 is word address 0.
- Each line is exactly 8 uppercase hex digits, with no prefix, address, comment or spaces.
- LF or CRLF line endings.
- Unused words are `00000000`.

It is not a Quartus MIF.

`tb_mem_image_check` compares an image with the shared compatibility example:

| Address | Word | Instruction |
| ---: | --- | --- |
| 0 | `00000004` | (reset entry) |
| 4 | `29000000` | `IN R1` |
| 5 | `42240000` | `ADD R2, R1, R1` |
| 6 | `30400000` | `OUT R2` |
| 7 | `08000000` | `HLT` |

All other words must be zero. To check the assembler's output for that program:

```sh
python scripts/run_tests.py run tb_mem_image_check --image path/to/compat.mem
```

The check fails if the image is malformed (it reports the line and the reason) or if any word differs (it lists up to 16 of them). An empty or whitespace-only `--image` is a usage error (exit 2). With no `--image`, the check runs on a fixture that `verification/unit/common/mem_fixtures.tcl` generates under `build/`. Fixtures are never committed.

## Runner self-test

`selftest` runs these deliberately failing tests from `scripts/selftest/`:

- a compile error
- a missing top level
- a failed check
- a simulation-limit hang
- a testbench that never calls `tb_pass`
- a wrong-word image and a truncated image
- a hung simulator, which the wall-clock timeout kills

It also checks the following:

- an unknown test name and an empty selection
- `--image` on a path with spaces, an empty or whitespace-only `--image`, and no `--image`
- the guard against a simulator that exits without a RESULT line

It then confirms that the normal regression still passes: at least one test selected, none failed, and as many passed as selected. No test count is hardcoded, so adding a test needs no change here. These negative tests load only with `--include-negative` and are never part of `all`.

## Files

| Path | Role |
| --- | --- |
| `run_tests.py` | Command-line entry point: selection, one process per test, timeout, exit codes, self-test. |
| `modelsim/runner.tcl` | Registry, clean compile, simulation and verdict inside `vsim`. |
| `selftest/` | Deliberately failing tests for the runner self-test only. |
