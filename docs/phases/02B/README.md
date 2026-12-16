# Phase 2B | Connect the six stages

Read [execution rules](execution_rules.md), [exact ports](interface_contract.md), [verification matrix](verification_matrix.md) and your assignment ([Claude](claude.md) or [Antigravity](antigravity.md)). The other assignment describes the peer. Complete your entire scope autonomously through the evidence handoff. The exact declarations in interface_contract.md govern both halves.

Start at main containing 81a85d1 (both 2A merges). Read this file and your assignment alongside docs/decisions/architecture_updates.md, docs/interfaces/component_interfaces.md and docs/architecture/00–05. Use the addendum over older diagrams. A01–A08 remain working assumptions. Report conflicts with confirmed course requirements. The following boundaries are team proposals for this phase. Do not change shared files, 2A entities, assembler or runner in either PR. Reproduce any existing defect separately.

## Boundary

Claude owns cpu_backend from ID through WB. Antigravity owns cpu_frontend including IF/ID, sequencer, RAM arbitration, reset and interrupt control. Each file has the matching entity name. Instantiate by name. Use VHDL-93 RTL and the existing test runner for VHDL-2008 benches. Common active-high synchronous rst and rising clk. No feedback through a combinational handshake.

Use these exact ports in listed group order. Each name is std_logic unless followed by a type. H=header_t from isa_pkg. I=imm_t, A=addr_t and W=word_t come from cpu_types_pkg. Each entity declares the common inputs, its own external ports, then the two bundles below in table order. Each bundle is output at its source and input at the other entity.

| Entity | Additional external inputs | Additional external outputs |
|---|---|---|
| cpu_backend | in_port(W), ram_q(W) | out_port(W), out_we |
| cpu_frontend | hwint, ram_q(W) | ram_addr(A), ram_we, ram_wdata(W), halted |

| Source | Ports |
|---|---|
| cpu_frontend | id_valid, id_header(H), id_imm(I), id_next_pc(A), swap_step, issue, fsm_push, restore_rti, wb_read_valid |
| cpu_backend | two_word, is_swap, is_halt, sw_int, load_stall, branch_redirect, branch_pc(A), mem_read, mem_write, mem_addr(A), mem_wdata(W), mem_ret, mem_rti, backend_empty, sp_addr(A) |

Both entities consume the same external unified_ram.q. Instantiate exactly one unmodified RAM in the integration harness. No RAM inside either entity. No duplicate q register. id_header(0) is INT index. No extra debug pins. out_we qualifies out_port during WB, with stable ALU data for the sampling edge. The eventual external output latch belongs to the top level.

## Cycle-by-cycle behavior

- Frontend owns the registered header and its address. id_valid means an admitted header even while waiting for Word 2. Backend returns two_word, is_swap, is_halt, sw_int directly from header decode and load_stall from registered producers. These five outputs must never depend on issue or immediate availability. Qualify them with id_valid in frontend. Header address P gives id_next_pc=P+1 or P+2 modulo 4096. Take id_imm from the matching reply low 16 bits on issue, otherwise drive zero when unused. Retain the low 12-bit target separately in backend.
- issue means capture one live micro-op at this edge. Require valid header, operands ready, matching second word if needed, and no older cancellation. INT and HLT are handled by frontend without issue. NOP may issue with zero effects. SWAP issues twice on consecutive eligible edges. Hold its header across step 0. No new instruction between steps. Only a squash or reset cancels an admitted pair. Frontend must block issue on return request, return reply, branch redirect or reset. No hold on backend. A missing issue injects zero controls.
- Static not-taken only for this milestone. Backend resolves all live taken jumps including CALL and conditionals in EX2, outputs branch_redirect and absolute branch_pc. Preserve resolving instruction, cancel younger EX1 effects immediately and squash younger incoming controls. Untaken branches continue sequentially. No duplicate PC controller. Keep dynamic prediction for a later comparison.
- Existing older MEM request survives a younger branch. mem_ret and mem_rti are mutually exclusive tags on a live mem_read. A MEM return wins over EX2, cancels younger stages through EX2/MEM and blocks their effects. No younger EX1 flags while a return is in EX2 or MEM. A return request at T yields a PC reply at T+1. Frontend pulses restore_rti only on an RTI reply. Backend handles CCR storage. A data read at T gives wb_read_valid at T+1 even when the new request is a write. RAM_q directly feeds WB. All normal MEM requests are unconditional grants outside reset.
- backend_empty means no older live activity from EX1 through WB including pending flags, redirects, stores, OUT and loads. Exclude current ID and pending frontend events. A conservative count of pipeline occupancy is acceptable. Never derive empty from issue or fsm_push. Frontend asserts fsm_push exactly once after drain. Backend snapshots CCR and decrements SP on that edge. Expose sp_addr as the current pre-edge SP register value, independent of fsm_push. Frontend owns interrupt RAM write and resume data. Normal stack requests use the previously captured EX2 address.
- Reset overrides all activity, including writes. Older return and branch recovery override younger stalls, HLT, INT and SWAP. A pending external interrupt survives redirects. Accept HW ahead of simultaneous SW INT, preserving the deferred instruction address. Complete already admitted ordinary work during drain. A held HLT is uncommitted until drain finishes. In this proposal a pending HW interrupt before halt commit resumes at that HLT. Committed halt waits for reset. Assume no nested handlers. Record this collision rule for TA review.

## Shared acceptance

Run python scripts/run_tests.py list and all before and after. Record actual baseline names and counts, tool versions, commands, seeds and first failure details. Add only local tests.tcl registrations, finite timeouts, independent expected values, exact tb_pass markers and deterministic regressions. Do not suppress assertions or warnings. Save generated evidence in ignored build/. Include a short results.md in your test folder with a cycle trace and limitations. Submit one PR per owner. Obtain the team owner's approval for commit titles before committing. Never merge automatically.

## Area-first selection

Use ModelSim RTL testbenches to verify values, cycle counts, hazards, RAM latency and all side effects. Preserve the six stages. Require the clean regression to pass before selecting an optimization.

For development, fit a clocked wrapper on 5CSEMA5F31C6 using installed Quartus and seed 1. Among correct, eligible designs meeting the implementation contract, prefer fewer fitted ALMs. Break ties with fewer total registers. Compare within the same tool build and wrapper. Keep physical timing diagnostic. There is no 100 MHz acceptance threshold for this phase. Preserve lower-area candidates even when they miss an exploratory clock target. Document any physical limitation and investigate hold violations or incorrect constraints separately. Avoid extra stages or hardware solely to raise Fmax.

For final evaluation, follow Architecture_Project_F26.pdf pp. 3–4. Run the supplied programs from RAM starting at PC=M[0] with the full CPU testbench and prepare a clean ModelSim waveform .do file. Verify programming-file generation, nonzero M10K usage and a full static-prediction compilation with default settings in Quartus Prime Lite 16.1.0.196. Record ALMs and total registers from Flow Summary. Never sum wrapper estimates. Keep DSP variants experimental pending course clarification and an integrated comparison.

## Joint review after both PRs

Reviewer combines branch snapshots in an isolated copy. Connect bundles by name and one actual RAM. Preload through a test-only write mux while CPU reset is asserted. Release preload before CPU reset releases. Use assembler images with explicit vectors and initialize every read register. Compare WB, OUT, memory transactions and redirect order with independent expected events. Run a bounded program that initializes R2=0x100 and R5=42, stores and reloads 42 at 0x104, subtracts 42 using IADD, takes JZ over a wrong-path OUT, then outputs zero and halts. Require one normal store and exactly one OUT of zero. Also run CALL/RET, INT/RTI, SWAP and load replay. Recheck the 2A regressions. Board wrapper, optional predictor and final ranking are later work.
