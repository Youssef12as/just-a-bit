# Claude | Phase 2B backend

Branch feat/005-pipeline-backend from updated main. Read README.md, execution_rules.md, interface_contract.md and verification_matrix.md first. Complete all shared and owner rows, including fault injection and clean reruns. Own rtl/pipeline/backend/cpu_backend.vhd and helpers in that directory, verification/unit/backend/ (tb_be_ prefix), experiments/backend/ only. Deliver a synthesizable backend with a standalone self-checking environment. Work through the entire assignment without waiting for the other branch.

## Build in this order

1. Instantiate existing instruction_fields, Control_Unit, register_file, decode_operands and dependency_id. Read the actual ports. Derive is_call from JMP AND MemWrite AND Is_Stack_Op. Qualify swap_step with IS_SWP. Keep R0 writable and use RF WB bypass. Preserve the conservative two-stage load stall contract. Capture FA/FB and seeds together only for a real issue. An issue bubble disables every effect including SP and flags.
2. Instantiate operand_select and execute_alu. Capture destination, controls, imm12, ALU result and forwarded B where needed. Sample IN during EX1. Keep the selected 2A shared shifter/adder. The store and CALL payload is b_fwd. No extra immediate extension. Keep EX1 → EX2 → MEM → WB free-running. Leave unused data FFs unflushed. Do not force the earlier 314-bit estimate.
3. Implement CCR with Z=bit 0, N=1, C=2 and one shadow. Trial reset zero. For each flag apply reset, RTI restore, surviving EX1 write, surviving EX2 conditional clear, hold in descending priority. SETC forces one. Mask shift C on carry_hold. Resolve EX2 from the registered flags before the edge. Taken JZ/JN/JC clear only the tested flag. JMP and CALL preserve flags. Prevent wrong-path flag and output updates. Capture shadow only on fsm_push.
4. Instantiate effective_address and stack_pointer. Capture selected EX2 address for the later MEM request. Stack pushes use old SP and pops use SP+1. Suppress SP changes on older MEM return, preserve CALL’s own push on redirect. Drive sp_addr from sp. Keep RET and RTI identity separate. Align WB select, destination and enables with one-cycle q. Assert in simulation that a live load in WB has wb_read_valid. An older WB can retire while younger stages flush. Gate outputs on reset.

## Required tests

Drive a registered ID source, real register file, and a one-cycle test memory model. Hold the same header during stalls. Sample outgoing transactions at edges. A separate reference computes architectural results without calling RTL logic. Include an instruction coverage table for all 29 opcodes, identifying HLT/INT as frontend requests. Test the three spares. Include these traces.

- Initialize R3=7, R4=5, R2=3. Drain the preload writes fully before the measured sequence. ADD R1,R3,R4 → SWAP R1,R2 → ADD R5,R1,R2. Check 3,12,15 in R1,R2,R5. In the no-gap backend bench verify FA/FB for SWAP step 0, step 1 and final ADD as 01/00, 10/00 and 10/01. In joint tests allow real fetch gaps and recompute expected selectors from actual stage occupancy. Include equal-register SWAP and R0.
- STD with independent base and payload dependencies, LDD followed by a dependent IADD, POP to consumer and WB bypass on both ports. Vary gaps to observe 2/1/0 stalls. Check a write to R0 cannot replace an immediate or a CALL return PC.
- CMP equal then JZ with younger INC, SETC then JC with younger store, untaken branch followed by flag writer, zero and oversized shifts. Confirm wrong-path EX1 never changes CCR. Test older WB and MEM effects surviving a younger redirect.
- CALL at FFE saves zero, redirects once and decrements once. RET in MEM kills younger EX2 PUSH and branch, RET in EX2 blocks younger SETC. RET preserves flags. Drive fsm_push after drain, change handler flags, simulate RTI reply and prove restored flags with branches.
- Verify empty around an isolated OUT, store, flag-only op and return. Reset midway with all enables active. Include at least one seeded mixed sequence, record seed and first mismatch. Keep the 2A benches intact.

Submit the evidence specified in README.md. Report any interface conflict and continue unrelated work. Suggested commit title for team approval: Integrate decode, execution, flags and writeback.
