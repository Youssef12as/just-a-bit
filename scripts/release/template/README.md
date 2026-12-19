# @@NAME@@: six-stage pipelined processor (@@TITLE@@)

A 32-bit processor with a six-stage pipeline (IF, ID, EX1, EX2, MEM, WB), one unified
4096 x 32 memory, eight registers R0 to R7, a stack pointer, flags C, N and Z, hardware and
software interrupts, and an `IN` and an `OUT` port. It runs the 29-instruction course ISA.

This package is the **@@TITLE@@**: @@SUMMARY@@.
Branch prediction is **static (predict not taken) by default**; a **global 2-bit dynamic
predictor** is available as a second Quartus revision and as a simulation option.

| | Static prediction (default) | Dynamic prediction |
|---|---|---|
| Quartus revision | `processor` | `processor_dynamic` |
| Logic utilization (ALMs) | **@@ALMS@@** | @@DALMS@@ |
| Total registers | **@@REGS@@** | @@DREGS@@ |
| Programming file | `quartus/output_files/processor.sof` | `quartus/output_files/processor_dynamic.sof` |

Device Cyclone V `5CSEMA5F31C6`. Static build: @@DSP@@ DSP blocks, @@M10K@@ RAM blocks
(@@BITS@@ block memory bits). Measured with Quartus Prime @@QVERSION@@ (not the course's
16.1; see Limitations).

---

## Contents

```
@@NAME@@/
├── README.md            this guide
├── RELEASE.json         configuration, source, SHA-256 of every file
├── quartus/             Quartus project: open processor.qpf
│   ├── processor.qpf        the project (two revisions)
│   ├── processor.qsf        static prediction (opens by default)
│   ├── processor_dynamic.qsf  dynamic prediction
│   └── output_files/        ready-made .sof files (compiling writes the reports here too)
├── rtl/                 the processor's VHDL source files (16 files)
├── simulation/          ModelSim scripts and the testbench
│   ├── OneOperand.do ... BranchPrediction.do   one script per TA test case
│   ├── ta_case.do           what the five case scripts share
│   ├── import_ta_cases.do   copies the TA sources into cases/
│   ├── run.do               assemble, load, simulate, show waves (any program)
│   ├── run_external.do      a new program with its inputs, interrupts and limit typed in ModelSim
│   ├── wave.do              course signals: CLK, Reset, Interrupt, IN/OUT port, PC, SP, flags, R0-R7
│   ├── wave_pipeline.do     pipeline, stack, memory-port and register-file signals
│   ├── wave_predict.do      branch-prediction signals
│   ├── check_waves.do       self-test: every waveform signal exists
│   └── tb/                  the testbench (VHDL-2008)
├── cases/               TA test cases: expected results, IN streams, source hashes (sources not included)
├── assembler/           Python assembler (assembler.py) and its guide (README.md)
├── programs/            example programs: .asm source, .mem image, .stim inputs, .expect results
└── reports/             resource utilization, verification summary, Quartus report tables
```

## What you need

| Tool | Version used to test this package | Needed for |
|---|---|---|
| Quartus Prime Lite | 20.1.1 (the course uses 16.1.0.196; see Limitations) with Cyclone V support | compiling, `.sof` |
| ModelSim - Intel FPGA Starter Edition | 2020.1 | simulation and waveforms |
| Python 3 | 3.11 (3.8 or later, standard library only) | assembling `.asm` programs |

Python must be callable as `python` (or `py`) from ModelSim. If it is not, tell the scripts
where it is: `set PYTHON {C:/Path/To/python.exe}`.

---

## 1. TA test cases: five-minute demonstration

**Once:** put the five TA sources into `cases/`. In ModelSim choose
**File > Change Directory...**, select the `simulation` folder, and type:

```tcl
do import_ta_cases.do {C:/path/to/TestCases}
```

(or copy `OneOperand.asm`, `TwoOperand.asm`, `Memory.asm`, `Branch.asm` and
`BranchPrediction.asm` into `cases/` with Explorer). Each one is reported as identical to the
verified original, or as different.

**Run a case** (from `simulation`):

| Command | Shows |
|---|---|
| `do OneOperand.do` | NOT/INC on a register never written (0 after reset), IN, SETC, SUB; OUT 0000000F, FFFFFFEA |
| `do TwoOperand.do` | LDM, IADD, ADD, SUB, AND with R7 = 0, SWAP, MOV, CMP, SHL/SHR with carry; OUT 001E0000 |
| `do Memory.do` | PUSH/POP, LDD/STD with offsets; M[650] = 7F5, M[651] = 10FE19, M[7F5] = 7F5 |
| `do Branch.do` | JMP, JZ taken and not taken, INT 0/1 and RTI, CALL/RET; OUT FFFF then 80, R6 = 401 |
| `do BranchPrediction.do` | two JZ loops, 19 conditional branches; 19 OUT values ending 301 |
| `set PRED dynamic` then `do Branch.do` | the same case with the 2-bit predictor |

Every run starts clean: it assembles the source again (every number in the TA files is
hexadecimal), compiles the VHDL into a new `work` library, loads the program into the unified
RAM, resets the processor (PC = M[0] = 200) and runs. The wave window opens with CLK, Reset,
Interrupt, IN.port, OUT.port, PC, SP, the flags and R0 to R7, followed by the pipeline and
branch-prediction signals; the RAM opens in a Memory window. The transcript prints R0-R7,
PC, SP, the flags, the OUT values in order and, for Memory and Branch, the memory words
of interest, then:

```text
TA-CASE: VERIFIED PASS Memory (static prediction)
```

*VERIFIED* means the run was checked against `cases/<Case>.expect`: every OUT value, every
register write in order, every memory write, the flags after every flag-writing instruction,
the final registers, SP, flags and the halt.

**Input values.** The IN.port values of each case are at the top of its script, in
hexadecimal, in the order the IN instructions execute; for example `Memory.do` has
`set CASE_IN {10FE19 21FFFF E5F320 600}`. The testbench keeps the next value on IN.port
until an IN instruction reads it, so stalls and edits to the program do not shift them.

**Live edit.** Change the source, for example `LDM R3, 0005` to `LDM R3, 0006` in
`cases/OneOperand.asm`, save, and type `do OneOperand.do` again. The run is now
**EXPLORATORY**: it shows the new results (the second OUT becomes FFFFFFE9) but checks
nothing, and its last line says so. Other inputs work the same way:
`set CASE_IN {F 10}` then `do OneOperand.do`. Restore the file (or import it again) and
the next run is VERIFIED again. A different source file: `set CASE_ASM {C:/x/test.asm}`
then `do OneOperand.do`.

**Memory List.** **View > Memory List** lists every memory of the design. Double-click
`/tb_cpu_program/dut/u_ram/ram` (the unified RAM: 4096 words, address 000 to FFF, program
and data). In the Memory window, right-click > **Properties** sets hexadecimal radix (the
scripts already open it in hex), and right-click > **Goto...** jumps to an address such as
`650`. After every run the whole memory is also saved to `simulation/out/final_memory.mem`
(one word per line, line 1 = address 0).

**Quartus.** Open `quartus/processor.qpf`, **Processing > Start Compilation**, then
**Compilation Report > Flow Summary** (section 3).

### A new test case from the instructor

Nothing in the VHDL depends on the five cases: any program runs the same way. Save the
instructor's file anywhere (for example `C:\cases\New1.asm`, TA syntax: every number
hexadecimal), then in ModelSim, still in the `simulation` folder:

```
set ASM {C:/cases/New1.asm}
set IN  {5 FFFE 10}
do run_external.do
```

`IN` lists the IN.port values in hexadecimal, in the order the IN instructions execute (each
value stays on IN.port until an IN reads it). Leave it out if the program has no IN. Optional
settings, typed before `do run_external.do` and used for that run only:

| Setting | Meaning |
| --- | --- |
| `set HW {40 95}` | a one-cycle interrupt pulse on INTR.IN at each listed cycle (decimal, cycle 0 is the first cycle after reset) |
| `set IN_AT {0 5 30 7}` | instead of `IN`: IN.port = 5 from cycle 0, = 7 from cycle 30 |
| `set PRED dynamic` | 2-bit dynamic branch prediction (default static) |
| `set MAX_CYCLES 5000` | stop after this many cycles (default 2000) |
| `set MEM {650 FFF}` | also print these memory words in the Transcript |
| `set HEX 0` | the file uses decimal numbers (default: TA hexadecimal syntax) |
| `set EXPECT {C:/cases/New1.expect}` | check the run against an expectation file (format: section 4) |

Every run assembles the file again, compiles into a new library, loads the program and
resets the processor. The waves show R0-R7, PC, SP, the flags, IN.port, OUT.port and the
pipeline; the Memory window opens on the RAM (the same view as **View > Memory List**). The
Transcript ends with the OUT values, the final registers and `EXTERNAL: DONE` (or
`EXTERNAL: PASS` with `EXPECT`). To try a change, edit and save the `.asm` file and type
`do run_external.do` again (the settings are cleared after each run, so type them again).
An IN instruction that finds no value left in `IN` stops the run with an error that says so.

---

## 2. Quick demonstration with the example programs

From `simulation`:

```tcl
do run.do
```

assembles `programs/sort8.asm` (sorts eight numbers and prints them, then their sum),
compiles, loads, runs and opens the waveform. The transcript ends with:

```text
RUN: OUT values in order: FFFFFF85 FFFFFFFF 00000000 00000003 00000011 0000002A 00000064 00007FFF 00008025
RUN: PASS - every expected result matched (static prediction)
```

`do run.do ../programs/sort8.asm dynamic` runs it with the dynamic predictor: same results,
fewer cycles.

---

## 3. Quartus: open, compile, program

**Open.** Start Quartus Prime, choose **File > Open Project...** and select
`quartus/processor.qpf`. The project opens on revision `processor` (static prediction),
which is the build for the area ranking. All paths in the project are relative, so the
folder can be anywhere.

**Compile.** **Processing > Start Compilation** (or Ctrl+L). It takes a few minutes. When it
finishes, the Compilation Report opens; its **Flow Summary** page shows
*Logic utilization (in ALMs)*, *Total registers* and *Total block memory bits*: the page to
screenshot for the report. Expect @@ALMS@@ ALMs and @@REGS@@ registers for the static build
with Quartus @@QVERSION@@.

Expected warnings, all harmless for this design: no pin assignments (critical warning
169085, warning 15714), no SDC timing constraints (critical warnings 332012 and 332148; the
1 GHz default clock is not met), "number of processors not specified" (18236), a LogicLock
licence notice (292013), and warning 10036 for internal signals that are never read. There
must be no errors and no inferred latches.

**Programming file.** Compilation writes `quartus/output_files/processor.sof`. A ready-made
copy is already in that folder. To load it: **Tools > Programmer**, **Add File...**,
choose the `.sof`, then **Start**. The `.sof` holds the processor with an **empty program
memory**: generating it does not load any program (there is no memory initialization file
and no pin assignment). Programs, including the TA cases, are loaded and run in simulation.

**Settings.** The project sets only the device, the top-level entity `processor`, the VHDL
files and three generics; everything else is the Quartus default:

```
set_parameter -name USE_SYNC_RF @@USE_SYNC_RF@@
set_parameter -name USE_DSP_SHIFT @@USE_DSP_SHIFT@@
set_parameter -name ENABLE_DYNAMIC_PREDICTOR false     (true in processor_dynamic.qsf)
```

---

## 4. ModelSim: run any program

Always start from the `simulation` folder (**File > Change Directory...**). Then:

| Command (Transcript window) | What it does |
|---|---|
| `do run.do` | demo: `programs/sort8.asm`, static prediction |
| `do run.do ../programs/arithmetic.asm` | another program |
| `do run.do ../programs/sort8.asm dynamic` | dynamic branch prediction |
| `set HEX 1` then `do run.do {C:/x/test.asm}` | a program in the TA syntax (every number hexadecimal) |
| `do run.do {C:/My Files/test.asm}` | a path with spaces: put it in braces `{ }` |
| `set VIEW all` then `do run.do` | also show pipeline and prediction signals |
| `vsim -c -do "do run.do ../programs/sort8.asm"` | from a Windows command prompt in `simulation`, no GUI; exit code 0 = PASS |

`run.do` does everything from scratch every time: it deletes and recreates the `work`
library, assembles the program, compiles the VHDL in the order listed in the Quartus
project, loads the program into memory, runs, and prints the results.

What happens in simulated time: for the first 40.98 µs (4098 clock cycles) the testbench
holds Reset and writes the program into memory. Then Reset is released, the processor
starts at the address stored in `M[0]`, and the run stops 12 cycles after `HLT`
(or after 5000 cycles if the program never halts; change this with `set MAX_CYCLES 20000`).
The clock period is 10 ns.

Files that go with a program, found automatically next to it:

- `<name>.stim`: inputs. `IN_SEQ <hex>`, one line per IN instruction in program order
  (the value stays on IN.port until an IN reads it); or `IN_CYC <cycle> <hex>` (IN.port
  takes the value from that cycle on); `HW_CYC <cycle>` raises INTR.IN for one cycle.
  Cycle 0 is the first cycle after Reset is released.
- `<name>.expect`: expected results; the run is then checked:

  ```text
  CHECK_OUTS
  OUT 0000002A
  REG 1 0000002A
  SP FFF
  CCR 100
  ```

  `CHECK_OUTS` requires exactly these OUT values in this order; `REG n value`, `SP` and
  `CCR` (flags C, N, Z as three bits) check the final state; `FINAL_MEM addr value` checks a
  final memory word; `CHECK_WBS`/`WB n value`, `CHECK_MEM_WRS`/`MEM_WR addr value` and
  `CHECK_FLAGS`/`FLAGS pc CNZ` check every register write, memory write and flag write in
  order.

The example programs in `programs/` (decimal syntax, `0x` for hexadecimal):

| Program | Shows |
|---|---|
| `sort8.asm` | the demo: loops, loads and stores, signed compare; prints a sorted list and its sum |
| `arithmetic.asm` | ADD, SUB, INC, IADD and the flags |
| `in_add_out.asm` | `IN` from the input port (value 5), `OUT` of 10 |
| `all_instructions.asm` | every one of the 29 instructions |
| `stack_and_forwarding.asm` | PUSH and POP, loads and stores with offsets, SWAP, data forwarding |
| `interrupts.asm` | software `INT 0`/`INT 1` and hardware interrupts, RTI |
| `branch_prediction.asm` | branches that drive the 2-bit predictor through all its states |

To assemble without simulating, from the package folder:
`python assembler/assembler.py programs/test1.asm -o test1.mem` (add `--hex` for the TA
syntax). The `.mem` file has 4096 lines, one 8-digit hex word per address, starting at
address 0. `run.do` accepts a `.mem` file in place of an `.asm` file.

---

## 5. Registers, memory, flags and pipeline signals

The waveform (`wave.do`) shows the course signals, in hexadecimal:

| Signal in the wave | Meaning |
|---|---|
| CLK, Reset, Interrupt | clock, reset input, hardware interrupt input (INTR.IN) |
| IN.port, OUT.port | input and output ports; OUT.port holds its last value |
| PC (fetch_pc_r) | address being fetched |
| SP | stack pointer (12 bits, starts at FFF) |
| Flags (C,N,Z) | three bits: carry, negative, zero, in that order |
| R0 ... R7 | the eight registers, as an instruction reads them |

**Reset.** Reset clears R0 to R7, the flags and OUT.port, sets SP to FFF and starts at
`M[0]`, at power-up and at every later reset alike. In this build: @@RESET_RF@@

`wave_pipeline.do` (loaded by the TA scripts and by `set VIEW all`) adds issue, stalls,
redirects, interrupt steps, the RAM port, write-back and the register-file storage;
`wave_predict.do` adds the branch in ID, the prediction, outcome, misprediction, correction
and the global predictor state. `simulation/out/trace.log` lists every register write, OUT,
memory write, flag write, IN, redirect and branch outcome with its cycle number.

---

## 6. Switching branch prediction

| Where | Static (default) | Dynamic |
|---|---|---|
| TA case scripts | `do Branch.do` | `set PRED dynamic` then `do Branch.do` |
| `run.do` | `do run.do <program>` | `do run.do <program> dynamic` |
| Quartus GUI | revision `processor` | **Project > Revisions...**, select `processor_dynamic`, **Set Current**, then compile |
| Quartus command line (in `quartus/`) | `quartus_sh --flow compile processor -c processor` | `quartus_sh --flow compile processor -c processor_dynamic` |

The simulation reads its configuration from the same `.qsf` file that Quartus compiles, so
the two always match. Both modes give the same results; only the number of cycles changes.
Switch back to `processor` before taking the ranking screenshot.

**The dynamic predictor.** One 2-bit state for the whole program, the FSM of the course
slide (Dynamic Branch Prediction). Every JZ, JN and JC is predicted from it and trains it,
whatever its address; JMP, CALL, RET, RTI and interrupts never touch it. Reset sets 01.

| State | Meaning | Predicts | Taken | Not taken |
|---|---|---|---|---|
| `11` | strong taken | taken | `11` | `10` |
| `10` | weak taken | taken | `11` | `00` |
| `01` | weak not taken | not taken | `11` | `00` |
| `00` | strong not taken | not taken | `01` | `00` |

**Watching it work.** With `set PRED dynamic`, the wave window (from `wave_predict.do`)
shows `predictor state` in binary: it changes one cycle after each conditional branch
resolves (`bp_valid`). `id_pred` is 1 when a branch issues predicted taken (never in the
static build); `bp_pred`, `bp_actual` and `bp_miss` show the prediction, the outcome and a
misprediction. `simulation/out/trace.log` has one line per conditional branch,
`CYC n BP pc=... pred=... actual=... miss=...`, and the final `SUMMARY` line counts
`cond`, `correct` and `misses`. Run a case once static and once dynamic: the outputs are the
same and the cycles and misses differ.

---

## 7. Instruction notes

- `LDM Rdst, Imm` loads the 16-bit immediate with bits 31-16 zero (handout: `R[Rdst] ←
  Imm<15:0>`; the TA TwoOperand case expects `LDM R3, FFFC` to give 0000FFFC). `IADD` adds
  the immediate sign-extended, so `IADD R1, R1, FFFF` subtracts 1.
- `SUB` and `CMP` set C = 1 when there is no borrow (first operand ≥ second, unsigned).
- `SHL`/`SHR`: C is the last bit shifted out; a count of 0 keeps C; a count of 32 or more
  gives 0 and C = 0.
- `JZ`, `JN`, `JC` clear the flag they test when they jump.
- `INT n` pushes the address of the next instruction and saves the flags; `RTI` restores
  them. `RET` does not change the flags.

---

## 8. Resource utilization reports

- `reports/resource_utilization.md`: ALMs, registers, memory bits, DSP and RAM blocks for
  both revisions, plus the largest blocks.
- `reports/quartus/processor/` and `reports/quartus/processor_dynamic/`: Quartus summary
  files and `report_tables.txt` (Flow Summary, per-entity utilization, RAM and DSP tables).
- After compiling yourself: the Compilation Report in Quartus, or
  `quartus/output_files/processor.flow.rpt`, `processor.fit.rpt` and `processor.fit.summary`.
- `reports/verification_summary.md`: what was simulated and checked before release.

---

## 9. This configuration

| Item | @@NAME@@ |
|---|---|
| `USE_SYNC_RF` | `@@USE_SYNC_RF@@` |
| `USE_DSP_SHIFT` | `@@USE_DSP_SHIFT@@` |
| Register file | @@RF@@ |
| Shifter | @@SHIFTER@@ |
| Program/data memory | one 4096 x 32 RAM in 16 M10K blocks |
| Static prediction | every conditional branch (JZ, JN, JC) is predicted not taken |
| Dynamic prediction | one global 2-bit predictor shared by every JZ, JN and JC, whatever its address (section 6) |

The other packages have the same processor and the same results, built differently:

@@OTHERS@@

---

## 10. Limitations

- **Quartus version.** Every compile was made with Quartus Prime Lite @@QVERSION@@. The
  course grading version, 16.1.0.196, was not available for testing. The project files
  contain no version-specific setting, but 16.1 may report a different ALM count.
- **No pin assignments, no timing constraints.** The project is for area measurement. Do not
  program a board with other circuits connected to the FPGA pins.
- **Empty memory in hardware.** The `.sof` starts with an empty program memory; programs are
  loaded by the testbench in simulation.
- **Path length.** Windows limits paths to 260 characters. Compiling and simulating create
  files up to @@LONGEST@@ characters long inside the package folder (counted from the folder
  `@@NAME@@` itself), so keep the folder that contains `@@NAME@@` under @@MAXPARENT@@
  characters, for example `C:\cpu\`. Spaces in the path are fine.
- **Before the first reset** (simulation time 0 to the end of the first reset cycle) registers
  show `U`; the testbench resets the processor before it runs.

## Troubleshooting

| Message | Fix |
|---|---|
| `start ... from the package's simulation folder` | **File > Change Directory...** to `simulation`, then retry |
| `<Case>.asm is not in ...cases` | import the TA sources first (section 1) |
| `Python not found` | install Python 3, or `set PYTHON {C:/.../python.exe}`, or run a `.mem` file |
| `assembler failed: ... error: ...` | the line number and reason of the syntax error are shown; see `assembler/README.md` |
| `cannot delete .../work` | close other ModelSim windows that use this folder, then retry |
| `TA-CASE: FAIL` or `RUN: FAIL` | a checked result differed: the first difference is printed above it (`CHECK FAILED ...`) |
| `has no input value left in the IN_SEQ stream` | the program executed more IN instructions than there are values: add values to `CASE_IN` |
| `program did not halt within ... cycles` | the program loops or needs more time: `set MAX_CYCLES 50000` |
