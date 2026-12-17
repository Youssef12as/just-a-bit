# Phase 2C | Static processor: integration, Quartus build and area

The real static processor runs J1–J5, boots through the production wrapper and compiles to a
programming file. The default build uses **614 ALMs, 653 registers, 131,072 block memory bits and no DSP**.

A separate, tested change to the register file would reduce that to **492 ALMs and 382 registers** without
DSPs (median of three seeds), or **441 ALMs and 384 registers** with 3 DSP blocks. It touches shared RTL,
so it is proposed here and not applied.

Still open: the final grading proof on Quartus 16.1.0.196, which is not installed here.

| Item | Value |
|---|---|
| Base revision | `fc4fef9` (contains `55c0fa3`) plus the files of this change. Combined checks use `main` at `597b6fa` |
| Source identity | SHA-256 over the 15 RTL files `09b6b190989f…`, printed by every build |
| Tools | Quartus Prime Lite 20.1.1 Build 720, ModelSim Intel FPGA Starter 2020.1, Python 3.11.4, Windows 11 |
| Device | 5CSEMA5F31C6, default compiler settings, static not-taken |

## 1. What was added

| Path | Content |
|---|---|
| `rtl/top/processor.vhd` | The reference from `interface.md`, unchanged. `processor` is the product, `cpu_system` adds the simulation loader |
| `quartus/static/` | One-command build and the ordered source list |
| `verification/integration/system_smoke/` | Seven registered tests `tb_sys_*` |
| `experiments/system/` | Area variants, fault injection, lockstep and netlist checks |

No existing file was changed.

### Signal map

```text
            +------------------------- cpu_system ---------------------------+
 hwint ---->| cpu_frontend <-- mem_*, branch_*, sp_addr, hazard -- cpu_backend |<---- in_port
            |   fetch, IF/ID,                                  ID EX1 EX2     |
            |   interrupt FSM --- id_*, issue, fsm_push, ----> MEM WB         |
            |      |              restore_rti, wb_read_valid      |  |        |
            |      | ram_addr, ram_we, ram_wdata           out_we |  | raw_out|
            |      v                                              v  v        |
            |  unified_ram 4096x32 -- ram_q --> frontend and    OUT register ----> out_port
            |                                   backend                       |
            +-----------------------------------------------------------------+
```

`clk` and `rst` reach every block. All 32 frontend and 30 backend ports are connected by name, each signal
has one driver, and the only renamed port is the backend's `out_port`, which becomes `raw_out`.
With `SIM_LOAD=false` the loader is constant and disappears: only the 67 processor pins remain.

### PC recovery, RAM ownership and OUT

```text
 Next PC, highest priority first         RAM port, highest priority first
 1 reset: 0, then RAM reply M[0]         1 reset: read M[0]
 2 RAM reply: vector, RET or RTI         2 interrupt vector read
 3 taken branch, JMP or CALL in EX2      3 interrupt push of the saved PC
 4 replay of a lost fetch                4 STD, PUSH or CALL in MEM
 5 PC + 1                                5 LDD, POP, RET or RTI in MEM
                                         6 instruction fetch

 OUT:  cycle   T (OUT in WB)     T+1                 later
       raw_out value             next WB result      changes all the time
       out_we  1                 0                   0
       out_port old value        value               value, until the next OUT or reset
```

The backend bus shows every WB result, including loads and ALU results that belong to no OUT. Connecting
it to the pins would show them. The top-level register therefore captures it only when `out_we` is 1.

### Changed since Phase 1

| Topic | Now | Source |
|---|---|---|
| Forwarding select | Computed in ID and registered, instead of computed in EX1 | architecture_updates.md |
| Operand B | Immediate and CALL return address share the B path | architecture_updates.md |
| LDM, IADD | Sign-extended | A01 |
| Branch | Static not-taken only. No predictor is in the source list | 02C README |
| OUT port | Registered at the top level, reset to 0 | 02C interface.md |

## 2. Functional evidence

| Check | Result |
|---|---|
| `run_tests.py all` before | 25 passed, 0 failed |
| `run_tests.py all` after | 32 passed, 0 failed |
| Assembler unit tests | 20 passed |
| Fresh clone of this branch | 32 passed, and the Quartus build gives the same 614 ALMs and 653 registers |
| This branch merged with `main` at `597b6fa` (contains PR 8) | 37 passed, 0 failed |
| Program suite of PR 8 on this top | 18 of 18 programs, 22 of 22 negative and regression checks |
| Staging and output folder safety tests | 13 passed |
| Post-fit netlist against RTL | 2,606 cycles equal, 411 OUT, 51 interrupt entries |

Each smoke test assembles its program and runs `cpu_system` (loaded through the preload port) and the real
`processor` (same image written into its RAM during reset) side by side. Both must match each other in every
cycle and match hand-derived events. They also check the held port, registers, flags, SP and 30 quiet
cycles after HLT.

- `J1`–`J5` halt after 27, 22, 26, 49 and 18 cycles from reset release. All boot from a nonzero `M[0]`.
- `store_hold` checks all 32 bits of store data, a base register with nonzero high bits, two equal OUTs in
  a row, and the held value.
- `warm_reset` resets at 39 different positions. It cancels stores, OUTs, register writes and load replies
  in flight, and must boot again from the unchanged RAM.

The program suite grew during review. Three revisions of it are cited for this top:

| Suite revision | Programs | Run by | Result |
|---|---|---|---|
| `7f263e0`, first version | 17 | Author | Passed |
| `34f5b29`, after the review of PR 8 | 18 | Independent reviewer | Passed |
| `597b6fa`, merged into `main` (adds the path fix `3197ce5`) | 18 | Author | Passed |

### Faults injected in a copy

| Fault | First failure |
|---|---|
| `raw_out` wired to the port | `store_hold`, cycle 7: port shows `A55A1234`, expected `00000000` |
| RAM reply one cycle late | `J5`, cycle 16: OUT `00000002`, expected `0000002B` |
| High bits of store data lost | `store_hold`, cycle 30: OUT `00000678`, expected `12345678` |

The unmodified source passes the same tests.

## 3. Quartus build

```text
python quartus/static/build.py
```

| Flow Summary | Value |
|---|---|
| Logic utilization | 614 ALMs of 32,070 |
| Total registers | 653 |
| Total pins | 67 |
| Total block memory bits | 131,072 |
| RAM blocks | 16 M10K, all for the 4096 x 32 program RAM |
| DSP blocks | 0 |
| Inferred latches | 0 |
| Programming file | `processor.sof`, 6,690,342 bytes, created by this run |
| Fmax, for information only | 91.4 MHz (slow, 85 °C). Worst hold slack +0.133 ns |

The script fails unless the compiled files equal the source list, the `.sof` is fresh, the program RAM is in
M10K, there is no latch, no extra pin and no hold violation. For the Flow Summary screenshot, open
`build/quartus/static/processor.qpf` after the build. Logs and the `.sof` stay outside Git.

Largest blocks: register file 147.9 ALMs and 256 registers, ALU 143.8, frontend 107.6, forwarding muxes 42.9.

| Warning | Meaning |
|---|---|
| 67 pins without location, incomplete I/O assignments | No board pin assignment exists yet. Needed before programming a board |
| No `.sdc`, timing requirements not met | Quartus assumes a 1 GHz clock when no constraint exists. Not a functional failure |
| `halted` assigned but never read (`processor.vhd` line 42) | Only the tests read it |
| Processor count not specified, LogicLock licence | Tool setup only |

## 4. Area experiments

Full compile of the whole processor for each variant and seed. Every one of the 36 runs produced a `.sof`,
no latch and no hold violation.

| Variant | ALMs, seeds 1 / 2 / 3 | Median | Change | Registers, median | DSP | M10K | Fmax range, MHz |
|---|---|---|---|---|---|---|---|
| **`logic`, production** | 614 / 619 / 620 | 619 | | 653 | 0 | 16 | 91–93 |
| `dsp_mult` | 561 / 558 / 561 | 561 | −58 | 651 | 3 | 16 | 57–59 |
| `dsp_rotate` | 583 / 581 / 582 | 582 | −37 | 646 | 2 | 16 | 68–71 |
| `rf_hint` | 614 / 619 / 620 | 619 | 0 | 653 | 0 | 16 | 91–93 |
| `rf_mlab_hold` | 554 / 559 / 555 | 555 | −64 | 434 | 0 | 16 | 86–91 |
| `rf_sync` | 498 / 494 / 496 | 496 | −123 | 393 | 0 | 18 | 85–91 |
| `fwd_early` | 646 / 656 / 644 | 646 | +27 | 639 | 0 | 16 | 91–96 |
| **`rf_sync+early4`** | 493 / 492 / 489 | **492** | **−127** | **382** | 0 | 18 | 84–90 |
| `rf_sync+dsp_mult` | 443 / 443 / 443 | 443 | −176 | 396 | 3 | 18 | 56–58 |
| `rf_sync+dsp_rotate` | 466 / 467 / 464 | 466 | −153 | 392 | 2 | 18 | 64–66 |
| **`rf_sync+early4+dsp_mult`** | 441 / 440 / 442 | **441** | **−178** | **384** | 3 | 18 | 56–60 |
| `rf_sync+early4+dsp_rotate` | 466 / 465 / 462 | 465 | −154 | 379 | 2 | 18 | 67–70 |

- **Best without DSP: `rf_sync+early4`.** `early4` adds only 2 to 7 ALMs of saving per seed, but the
  direction is the same for all three and it also removes 10 to 13 registers.
- **Best overall: `rf_sync+early4+dsp_mult`**, if DSP blocks are allowed. The handout ranks by ALMs, then
  registers, and does not mention DSPs. That is not a ruling, so **ask the TA** before selecting it.
- The DSP shifters slow the design. The longest path runs from the RAM through the shifter to the flags in
  one EX1 cycle: 16.1 ns with `dsp_mult` against 9.8 ns in production.

### Register file finding

In the full CPU, Quartus does **not** put the register file in RAM. It reports "uninferred due to
asynchronous read logic" and builds 256 flip-flops and the read muxes. Earlier studies of isolated blocks
reported RAM here, so their savings do not carry over.

| Approach | Outcome |
|---|---|
| Hint `no_rw_check` alone | Identical result. The hint changes nothing |
| MLAB without `no_rw_check` | Refused: "unsupported read-during-write behavior" |
| MLAB with `no_rw_check` | **Rejected as unsafe.** The MLAB writes after the clock edge, so the cycle after WB can read undefined data. The existing bypass does not cover that cycle |
| MLAB plus a copy of the last write | Passes, 64 ALMs saved. Beaten by `rf_sync` |
| `rf_sync`: read at the ID to EX1 edge | Passes. Quartus builds two M10K blocks |

`rf_sync` adds no stage or stall: the RAM's own read register replaces the EX1 operand register. If WB writes
the register being read, the operand comes from a separate register and the RAM value is ignored. Quartus also
selects `OLD_DATA`, the mode that matches the VHDL, so no undefined value exists in hardware.

### How the variants were tested

All variants, including both finalists, passed:

1. The full regression and the program suite at `597b6fa`. The smoke test traces and all 1,971 cycle-stamped
   events of the 18 programs are equal to production.
   **One exception for the DSP variants:** `tb_ex_alu_series` is skipped. It reads `shifted` and `y_op` inside
   the production ALU, and the DSP versions have no such signals. Nothing else is skipped. Their shift results
   are covered by `tb_ex_execute_alu`, the program suite and the lockstep test.
2. Lockstep against production RTL on three random programs, 180,000 cycles in total, with interrupts and
   warm resets (`rf_hint` and `fwd_early` excepted, as they were no longer candidates). Undefined RAM reads
   return X. Each register was written while being read on port A, on port B, on both, and matched with
   write enable 0. Repeated writes and writes cancelled by reset also occurred.
3. Production, `rf_sync` and both finalists: simulation of the post-fit netlist.

The same lockstep test rejects the unsafe MLAB version and `rf_sync` with its collision cover removed.

An independent reviewer repeated the seed 1 fits with the same results (614, 493 and 441 ALMs) and the 180,000
lockstep cycles of both finalists, and found identical traces for all 18 programs.

### Proposal for a separate change

Apply `rf_sync+early4` to `register_file.vhd` and `cpu_backend.vhd`. This needs the owner's agreement and:

1. **Review.** `python experiments/system/compare.py stage rf_sync+early4` prints a folder. `variant.patch` is
   beside it.
2. **Collision handling stays.** `register_file` gets two read outputs without bypass. The comparison of the WB
   address with both read addresses moves to `cpu_backend` and must not be dropped.
3. **EX1 select codes change meaning.** Comments and `component_interfaces.md` must say so:

   | Code | Production | `rf_sync+early4` |
   |---|---|---|
   | `00` | Operand captured in ID | Value read from the register file RAM |
   | `01` | EX2 result | EX2 result |
   | `10` | Result in MEM | Operand captured in ID: the earlier EX2 result, a value written by WB in that cycle, an immediate or the CALL return address |
   | `11` | WB data | WB data |

4. **Source lists.** `cpu_backend` no longer uses `operand_select`. Remove the file from the lists that build
   the whole processor: `quartus/static/sources.txt`, `verification/integration/system_smoke/tests.tcl`,
   `verification/integration/cpu/tests.tcl`, `verification/unit/backend/tests.tcl`, and in `scripts/cpu`
   `run_program.py`, `demo_wave.do` and `check_wave_paths.tcl`. **Keep the file and its unit tests** in
   `verification/unit/execute` and `verification/unit/hazards`, which instantiate it.
5. **Rerun** all suites on the merged source, then fit the logic and DSP versions again, also on Quartus 16.1.

If the TA accepts DSPs, change the ALU source in a further, separate change. The portable ALU stays as the
fallback.

## 5. Open points

| Point | Effect | Next step |
|---|---|---|
| Quartus 16.1.0.196 not available | All figures here are development figures. ALMs and RAM inference may differ | Run `build.py` with `QUARTUS_BIN` pointing to 16.1 and take the screenshot |
| DSP eligibility | Decides between 492 and 441 ALMs | Ask the TA |
| OUT reset value 0 | The handout does not specify it | Ask the TA |
| Carry of SHR | The handout says "updates carry" for SHL only. Both update it here (A02) | Ask the TA |
| `rst` and `hwint` are used without synchronizers | Safe in simulation, not for push buttons | Decide with the board setup |
| No pin assignment or clock constraint | The `.sof` is not ready for a board | Add in a separate board project |
| Long paths on Windows | The suite check `F6_nested_path_regression` runs below the staged tree. ModelSim does not start there (`couldn't open "transcript"`) if the path of that tree is too long: 130 characters failed, 128 worked. This is a tool limit, not a CPU difference. From a long checkout path it failed for all five variants tried, from a short one only for `rf_sync+early4+dsp_rotate`. That variant passes all 22 checks from a shorter folder | Use a short checkout path for `compare.py sim` |
| Thread count changes the fit | `logic` gives 619 ALMs with one thread, 614 with four or the default | Compare only runs with equal settings |

## 6. Reproduce

From a clean checkout, at the repository root, with `vsim` on PATH:

```text
python scripts/run_tests.py list
python scripts/run_tests.py all
python -m unittest discover -s assembler/tests
python -m unittest discover -s experiments/system
python quartus/static/build.py

python experiments/system/compare.py faults
python experiments/system/lockstep.py
python experiments/system/compare.py fit --seeds 1,2,3
python experiments/system/compare.py sim
python experiments/system/netlist.py logic rf_sync rf_sync+early4 rf_sync+early4+dsp_mult
```

The first block takes about seven minutes. The 36 fits take about 10 minutes and the simulations about 40 on
a 24-thread machine. If the checkout does not contain PR 8, add `--peer origin/main` to `sim`.
Quartus is found through `QUARTUS_BIN`, `QUARTUS_ROOTDIR` or PATH.
To give any other test the exact files of a variant, use
`python experiments/system/compare.py stage VARIANT`.
