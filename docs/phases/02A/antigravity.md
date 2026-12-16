# Antigravity | Decode, registers and memory

Own `feat/004-decode-memory`. Read the [phase rules](README.md), [decisions](../../decisions/architecture_updates.md) and [ports](../../interfaces/component_interfaces.md). Complete D1–D4 in one PR. Run the full assignment autonomously, including fixes and self-review. Use the same workspace if switching models.

## D1 · Decode and operand preparation

Use [01 sections 1, 3 and 5](../../architecture/01_isa_and_control_unit.md). Implement instruction_fields, Control_Unit and decode_operands. Keep the decoder combinational. Choose clear case logic or proven equations. Transcribe the specified control rows independently into editable expectations. Only mask explicitly unspecified cells. Check every defined field. A bubble is zero control injected by integration. Spare opcodes must never create a second-word demand or a side effect.

| ID | Exercise | Expected observation |
| --- | --- | --- |
| D1a | All 32768 headers | Compare to independent bit slices. Include INT 1 and distinct registers |
| D1b | All 32 opcodes at both SwpStep values | 64 checks including reserved 1B, 1E, 1F. Only SWAP depends on step |
| D1c | IN, LDD, STD, OUT | PASS_B plus Is_Input for IN. PASS_A for the other three. OUT enables only WB output |
| D1d | INT, CALL, RET, RTI | INT requests FSM only. CALL jumps and pushes. RET and RTI pop with distinct tags |
| D1e | SWAP R1,R2 | Step 0 selects Rd and PASS_B. Step 1 selects Rb and PASS_A. Neither writes flags |
| D1f | 0000, 7FFF, 8000, FFFF as immediate | Sign-extend exactly once. Shifts preserve the low 16-bit count. LDD/STD use imm12 independently |
| D1g | CALL at FFE, target 123 hex | Supplied next_seq_pc=000 after wrap. Payload zero, target 123. Also test nonzero return address and nonzero qb |

Use the shared header mapping. STD takes base from ra and payload from rb. PUSH uses rb. CMP and SWAP read both sources. LDM has no register source. Decode supplies the unmasked EN_C request. Shift-by-zero carry suppression happens after execution.

## D2 · Register file

Eight writable 32-bit registers, two asynchronous reads, one rising-edge write. For each read port independently, bypass matching we=1 writes before the edge. After the edge deassert we and verify storage. Test all register addresses, both matches at once, one match, no match, R0, WE=0, consecutive writes and older data on the unrelated port. Drive WE=0 during reset in the wrapper. Do not assume an initial RF state.

Run a combined header -> decoder -> RF -> decode_operands bench. Include distinct nonzero data for SWAP, STD and immediate cases. Verify that repeated writes always use the supplied WB address. Add a compact trace of one normal case and one bypass.

## D3 · Memory components

- unified_ram: infer a synchronous 4096 x 32 single-port RAM. Use a clocked read or write and no array reset. No second output register, vendor-only simulation requirement or file loader. Initialize test addresses via writes. Confirm q holds on write, and check adjacent and alternating accesses to 000, 001 and FFF. Verify q changes for a new address only after its sampling edge. Inspect M10K inference if available.
- effective_address: sum low 12 bits modulo 4096. Check FFF+1, 000+FFF, high base bits, negative offset and a nonwrapping sum.
- stack_pointer: one SP driver and one 12-bit add/sub path. Check reset FFF, old-address push, preincrement pop, hold, wrap, killed EX2 request and authorized FSM push. Assert that an FSM push wins over an EX2 request and only one update occurs. No asynchronous changes to SP.
- Combine the RAM and stack in a bench with one test-only EX2/MEM boundary. Push distinct words and pop in reverse order. Trace pre-edge SP, request address, write enable, payload and q. Verify a killed push changes neither RAM nor SP.

## D4 · Area and submission

Prioritize an RF inference comparison if available. Compare a behavioral array with duplicated read storage only if both meet asynchronous read and WB bypass timing. Record what the Fitter actually inferred, including registers and ALMs. Do not insert a read cycle or force bulk reset. If a second decoder implementation already exists, compare all 64 cases before measuring it. No extra decoder variant is required.

If you have 16.1.0.196 and Claude supplies a runnable lab archive, optionally reproduce his parallel and serial ALU comparison with the same settings outside both branches. Record evidence separately and do not delay your own PR.

Track tests in verification/unit/decode/ and verification/unit/memory/. Keep experimental sources in experiments/antigravity/. Submit one PR with the [evidence table](README.md).
