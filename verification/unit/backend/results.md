# Phase 2B backend results

`cpu_backend` joins the Phase 2A decode, hazard, execute and memory blocks into ID, EX1, EX2, MEM and WB. All matrix rows assigned to the backend pass with a mocked frontend. Nothing here replaces the joint review (J1–J5).

## Scope

| Item | Value |
|---|---|
| Base | `5e98072d6de98258c2d50253955290217339c81d` (main), branch `feat/005-pipeline-backend` |
| RTL | `rtl/pipeline/backend/cpu_backend.vhd` |
| Tests | `verification/unit/backend/` (`tb_be_directed`, `tb_be_random_20261`, `tb_be_random_20262`) |
| Area work | `experiments/backend/` |
| Tools | ModelSim Intel FPGA Starter 2020.1, Quartus Prime Lite 20.1.1 Build 720, Python 3.11.4, Windows 11 |
| Port audit | 30 ports. Names, order, directions and types match `interface_contract.md` (compared by script) |
| Reused blocks | `instruction_fields`, `Control_Unit`, `register_file`, `decode_operands`, `dependency_id`, `operand_select`, `execute_alu`, `effective_address`, `stack_pointer`, all unchanged |

Assumptions taken from the contract: the frontend never issues during a load stall, redirect, return request, PC reply or reset, and raises `fsm_push` only when the backend is empty. Simulation-only assertions in the RTL check the points that the backend can see.

### Conflicts found

None blocks the work. The contract was followed in each case.

| Source | Difference | Used |
|---|---|---|
| Current schematic | RET also restores flags, a second SP driver in the FSM, enable and flush inputs on back-end registers | Contract: only RTI restores, one SP driver, EX1–WB free-running |
| Architecture 02 | Separate next-PC and memory-data-select fields for CALL | Contract: CALL payload enters as the B seed |
| `claude.md` step 4 | Suppress SP changes in EX2 on an older MEM return | Same behavior without the gate, see "Return kill" |

### Limitations

- The load stall is the conservative 2A version. It also stalls when a younger non-load writes the same register.
- The mock frontend starts at a chosen PC. Reading M[0] is the frontend's duty.
- Register values before the first write are undefined, as in the 2A register file. SP and flags do reset.

## Behavior

| State | Owner stage | Updates | Reset | Squash | Consumer |
|---|---|---|---|---|---|
| Register file | WB | Live register write | Write blocked, contents kept | Never, WB is oldest | ID read with WB bypass |
| EX1 controls | ID/EX1 | Every edge | Cleared | Cleared when `issue` = 0 | EX1, hazard unit, `backend_empty` |
| EX1 data, selects, rd, imm | ID/EX1 | Every edge | Kept | Kept, controls are off | Operand select, ALU |
| CCR | EX1/EX2 | Priority: reset, RTI restore, surviving EX1 write, EX2 conditional clear, hold | 000 | EX1 write blocked on a redirect or a return in EX2 or MEM | EX2 branch |
| Shadow CCR | Interrupt entry | `fsm_push` | 000 | None | RTI restore |
| EX2 controls | EX1/EX2 | Every edge | Cleared | Cleared on a redirect or a return in EX2 or MEM | EX2, hazard unit |
| `ex2_y`, `ex2_b_low`, `ex2_imm`, `ex2_rd` | EX1/EX2 | Every edge | Kept | Kept | Address adder, `branch_pc`, forwarding |
| SP | EX2 | Push, pop, CALL, RET, RTI, `fsm_push` | FFF | Cancelled instructions never reach EX2 | Address adder, `sp_addr` |
| MEM controls | EX2/MEM | Every edge | Cleared | Not needed | RAM request, return tags |
| `mem_y`, `mem_b_low`, `mem_rd` | EX2/MEM | Every edge | Kept | Kept | RAM address and data, forwarding |
| WB controls | MEM/WB | Every edge | Cleared | Not needed | RF write, `out_we`, `backend_empty` |
| `wb_y`, `wb_rd` | MEM/WB | Every edge | Kept | Kept | WB select, `out_port` |

Signal ownership: the frontend owns the header, PC, `issue`, `swap_step`, the RAM port and every reply tag. The backend owns classification of the header, `load_stall`, redirects, MEM requests, SP, CCR and `backend_empty`. No backend output depends on `issue`, `id_imm` or `fsm_push`. The bench changes them within every cycle and checks this.

**Return kill.** A return in EX2 empties the EX1 to EX2 step. It therefore always reaches MEM with an empty slot behind it, and a redirect, flag clear, SP update or RAM request from EX2 cannot compete with it. The RTL needs no kill gate in EX2. A simulation assertion checks the empty slot, and the version with explicit gates passes the same tests.

### Trace 1: ADD, SWAP, ADD without gaps

R3=7, R4=5, R2=3. From `TRACE add swap add` in `tb_be_directed.log`.

| t | ID | fa/fb | EX1 | EX2 | MEM | WB |
|---|---|---|---|---|---|---|
| 10 | ADD R1,R3,R4 | 00/00 | – | – | – | – |
| 11 | SWAP R1,R2 step 0 | 01/00 | ADD | – | – | – |
| 12 | SWAP step 1 | 10/00 | SWAP 0 | ADD | – | – |
| 13 | ADD R5,R1,R2 | 10/01 | SWAP 1 | SWAP 0 | ADD | – |
| 14 | OUT R1 | 11/00 | ADD | SWAP 1 | SWAP 0 | R1=12 |
| 15 | OUT R2 | 11/00 | OUT | ADD | SWAP 1 | R1=3 |
| 16 | OUT R5 | 11/00 | OUT | OUT | ADD | R2=12 |
| 17 | – | – | OUT | OUT | OUT | R5=15 |

At t=12, step 1 takes the old R1 from the ADD (select 10). The R1 written by step 0 is masked. This matches J2.

### Trace 2: redirect, then a load stall (S4a)

| t | ID | Event |
|---|---|---|
| 8 | STD | Issues |
| 9 | JMP 220 | Issues |
| 10 | SETC | Issues on the wrong path |
| 11 | OUT, not issued | JMP in EX2: redirect to 220. STD in MEM: 310 ← 2A. SETC in EX1 is cancelled, C stays 0. WB writes R4 |
| 13 | JC 230 at the target | Issues |
| 14 | LDD R5 | Issues |
| 15 | OUT R5 | Stall, load in EX1. JC in EX2 is not taken because C = 0 |
| 16 | OUT R5 | Stall, load in EX2 |
| 17 | OUT R5 | Issues with select 11. The load reads 310 in MEM |
| 18 | – | WB writes R5=2A and forwards it to EX1 |
| 21 | – | `out_we` = 1, value 2A |
| 22 | – | `backend_empty` = 1 |

## Verification

The bench has a sequential reference model that calls no RTL code. Each cycle it compares every output, the register-file write port and the flags. Directed programs also have literal expected OUT values. A run stops at its first mismatch.

| Test | Seed | Cycles | Issued | HW / SW entries | RTI replies | Resets | Result |
|---|---|---|---|---|---|---|---|
| `tb_be_directed` | 20260 | 34,581 | 13,822 | 166 / 6 | 171 | 611 | Pass |
| `tb_be_random_20261` | 20261 | 15,071 | 6,974 | 113 / 24 | 167 | 177 | Pass |
| `tb_be_random_20262` | 20262 | 15,183 | 6,776 | 109 / 22 | 169 | 193 | Pass |

Expected and actual agree in every compared cycle. Counts below are events in the order directed / 20261 / 20262.

| ID | Evidence | Result |
|---|---|---|
| S1 | Reset at 45 points of a busy program, plus random resets. MEM store at the reset edge 3 / 3 / 5, WB effect 10 / 9 / 7. No write, then a clean run | Pass. M[0] boot is the frontend's part |
| S2 | Load distances 1, 2 and 3 give 2, 1 and 0 stalls with expected selects. Word 2 gaps in the interrupt sweep and random runs | Pass |
| S3 | Load in WB with a store in MEM 5 / 65 / 38. `ram_q` changes in idle cycles and is ignored | Pass |
| S4a | Program `S4a`, OUT = 2A. Event 2 / 36 / 21 | Pass |
| S4b | Program `S4b`, OUT = 77, EE. Event 2 / 1 / 2 | Pass |
| S5 | Eight programs `S5 variant 0–7`. Younger stack operation 138 / 34 / 19, jump 1 / 6 / 6, flag write 132 / 51 / 26 | Pass |
| S6 | Interrupt pending during SWAP step 1: 7 / 1 / 4. One save after both steps | Pass |
| S7 | Interrupt pending with a taken branch 30 / 5 / 5, with a return 9 / 5 / 1. Software INT cancelled 4 / 2 / 7 | Pass |
| S8 | Wrong-path HLT in ID 221 / 16 / 10. Program `older survives` | Pass |
| B1 | Table below | Pass |
| B2 | Programs `distance 1–4` and `r0 and fixed operands` | Pass |
| B3 | Programs `cmp 3 5`, `cmp 5 5`, `cmp 5 3`: C = 0, 1, 1 | Pass |
| B4 | 24 programs `shift …`: both shifts, six amounts, prior C of 0 and 1 | Pass |
| B5 | Program `call at FFE` saves 0. Program `stack` and separately forwarded STD operands | Pass |
| B6 | Interrupt sweep of 177 runs whose handler ends with RTI (165 entries), and one run whose handler ends with RET. Only RTI restores the flags | Pass |
| B7 | Programs `drain 0–5`: store, OUT, SETC, load, PUSH, CALL | Pass |

### Instruction coverage

Executions as directed / 20261 / 20262.

| Opcode | Count | Opcode | Count |
|---|---|---|---|
| 00 NOP | 324 / 191 / 155 | 10 RTI | 171 / 167 / 170 |
| 01 HLT | Frontend request | 11 INT | Frontend request |
| 02 SETC | 346 / 169 / 164 | 12 IADD | 12 / 164 / 142 |
| 03 NOT | 18 / 162 / 156 | 13 LDM | 3735 / 303 / 292 |
| 04 INC | 150 / 152 / 161 | 14 SHR | 78 / 127 / 105 |
| 05 IN | 12 / 190 / 121 | 15 SHL | 222 / 159 / 163 |
| 06 OUT | 2442 / 123 / 173 | 16 LDD | 300 / 497 / 409 |
| 07 MOV | 30 / 130 / 141 | 17 STD | 456 / 434 / 470 |
| 08 ADD | 108 / 131 / 142 | 18 JZ | 495 / 138 / 158 |
| 09 SUB | 12 / 131 / 185 | 19 JN | 412 / 128 / 108 |
| 0A AND | 6 / 145 / 124 | 1A JC | 418 / 136 / 122 |
| 0B CMP | 722 / 265 / 312 | 1B spare | 6 / 134 / 158 |
| 0C SWAP, per step | 549 / 604 / 649 | 1C JMP | 214 / 139 / 154 |
| 0D PUSH | 357 / 335 / 300 | 1D CALL | 316 / 208 / 177 |
| 0E POP | 341 / 266 / 282 | 1E spare | 6 / 158 / 178 |
| 0F RET | 300 / 174 / 137 | 1F spare | 6 / 179 / 169 |

`is_halt` and `sw_int` are checked whenever HLT or INT is in ID. Neither reaches the pipeline. Spares have no effect.

## Faults

Each fault was compiled in a copy under `build/`. The clean sources passed again afterwards.

| Mutation | First divergence | Detected by |
|---|---|---|
| B-F1: `swap_step` tied to 0 at the dependency unit | `add swap add`, cycle 12, SWAP step 1 at 01B | Selects 01/00, expected 10/00 (the old A). Random seed 20261 sees the wrong register value in cycle 8 |
| B-F2: `carry_hold` gate removed | `shift 0 by 0`, cycle 12, header 10F | Flags C N Z = 010, expected 110. The flag check fails before the program's JC can resolve |

The random seed 20261 does not detect B-F2. The directed test does.

A further 43 mutations cover the kill terms, flag order, SP, stack address, store payload, return tags, reset gates, `backend_empty`, the WB select and forwarding. 42 were detected. The survivor drives `out_port` from the WB mux instead of `wb_y`. It is equivalent because OUT is never a load. Two faults in the return kill stop at the RTL assertion first. With the assertions removed, the bench detects both in `S5 variant 0`.

## Area

`python experiments/backend/compare.py fit` uses 5CSEMA5F31C6, default settings, a 10 ns clock and a registered wrapper without the RAM. Every version passes the three suites. Values are seeds 1, 2, 3, and the wrapper's own registers are included.

| Version | ALMs | Mean | Registers (mean) |
|---|---|---|---|
| **Selected** | 399, 394, 394 | 395.7 | 589.7 |
| Explicit return kill gates | 396, 396, 403 | 398.3 | 595.0 |
| Separate MEM address register | 395, 393, 393 | 393.7 | 608.0 |
| Own WB load bit | 389, 392, 397 | 392.7 | 594.0 |
| Stack address mux after the adder | 401, 399, 403 | 401.0 | 591.3 |
| Full 32-bit payload registers | 394, 394, 394 | 394.0 | 629.0 |
| First working version (last two) | 399, 399, 405 | 401.0 | 628.3 |

All versions use 2 M10K blocks (512 bits, the register file), no DSP block and no latch.

Differences below about 5 ALMs are within seed noise, so three versions could not be separated here. The wrapper also supplies `wb_read_valid` from a register of its own, while the real frontend decodes it from its reply owner. The close versions were therefore fitted in the whole CPU, with the unified RAM and the peer's frontend at `999a7d8`.

| Version in the CPU | ALMs | Mean | Registers (mean) |
|---|---|---|---|
| **Selected** | 611, 607, 611 | 609.7 | 621.0 |
| Separate MEM address register | 619, 610, 611 | 613.3 | 628.7 |
| Full 32-bit payload registers | 619, 623, 614 | 618.7 | 655.3 |
| Explicit return kill gates | 617, 623, 624 | 621.3 | 616.0 |
| First working version | 626, 620, 620 | 622.0 | 652.0 |
| Own WB load bit | 639, 641, 637 | 639.0 | 619.7 |

Decision: keep the selected version. It is the smallest in the CPU at every seed (one tie), about 12 ALMs and 31 registers below the first working version. These are development figures from 20.1, not the final 16.1 result.

Not pursued, by analysis only: dropping the `live` bits. A 2- or 3-bit occupancy count would delay interrupt entry after a squash, and deriving it from the other controls needs more logic than the four registers.

Timing is diagnostic only. At the slow 85 °C corner the wrapper reached 99.7 to 102.9 MHz and the CPU 87.0 to 90.5 MHz. The wrapper misses 100 MHz at seed 3 and the CPU misses it at every seed (worst setup slack −1.545 ns). No hold violation was found (worst slack 0.137 ns). Pins have no locations or I/O timing in these fits.

## Extra evidence with the real frontend

The peer's frontend at `999a7d8`, this backend and the unified RAM ran J1, J2, J3, J5 and a J4 program with software INT. The J4 program was then repeated with a hardware interrupt at each of cycles 0 to 110. All 116 runs gave the expected OUT values, store and push counts and a balanced SP. The bench is in ignored `build/phase2b/joint/`. It is a sanity check by the backend owner and not the reviewer's joint run.

## Handoff

| Item | Result |
|---|---|
| `run_tests.py all` before | 18 passed, 0 failed |
| `run_tests.py all` after | 21 passed, 0 failed. The original 18 are all present |
| `run_tests.py selftest` | 25 of 25 |
| ModelSim warnings | Two per backend test, see below |
| Quartus warnings | Pass-through logic for the register-file M10K blocks, missing pin assignments, two unused wrapper inputs (`id_valid`, header bit 0) |

The two ModelSim warnings are `NUMERIC_STD.TO_INTEGER: metavalue detected` at time 0, delta 0, in `register_file`. `instruction_fields` has not driven the read indices at that moment. They never recur. Removing them needs a change in a 2A block, so they are reported and not suppressed.

Open points:

1. The register file costs about 28 ALMs and 78 registers, largely Quartus pass-through logic in addition to the block's own bypass. A change belongs to its owner.
2. Interrupt details follow the provisional policy in the contract until staff confirm it.
3. `id_valid` is used only by an assertion. Correct operation relies on `issue` being qualified by the frontend.

Not run: the reviewer's J1–J5, the supplied course programs, Quartus 16.1, gate-level simulation, programming-file generation and any board test.

Proposed commit title: `Integrate decode, execution, flags and writeback`
