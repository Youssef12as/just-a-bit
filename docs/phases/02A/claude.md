# Claude | Execution and hazards

Own `feat/003-execute-hazards`. Read the [phase rules](README.md), [decisions](../../decisions/architecture_updates.md) and [ports](../../interfaces/component_interfaces.md). Complete C1–C4 in one PR. Run the full assignment autonomously, including fixes and self-review. No peer PR dependency.

## C1 · Decide forwarding at issue

Build dependency_id using the stage matches from the contract. Share tag comparisons between load detection and selection. Qualify producers with live RegWrite. Treat an unused source as seed-only. If stalled, drive both selects to 00 for deterministic tests and rely on the issue bubble. A MEM load can supply next WB. Do not drop WB forwarding.

Build a test-only pipeline with producer tags and distinct data values. Model WB-to-ID bypass, bubbles and killed producers. Compare actual operand values against a sequential scoreboard and the conventional EX1 rule from [03](../../architecture/03_hazards_forwarding_and_branch.md). Do not infer correctness from matching select codes alone. Reuse prior lab vectors where possible. Log a deterministic seed and first differing cycle. Count hazard stalls separately from RAM conflicts.

| ID | Exercise | Expected observation |
| --- | --- | --- |
| C1a | Write R0 and read both ports at distances 1–4 | 01, 10, 11, then bypassed or stored value |
| C1b | Older writer and newer load target the same used tag | Stall until load can supply the value. Never consume the stale producer |
| C1c | Producer in EX1, EX2 or MEM at first comparison | 2, 1 or 0 load stalls. Unused sources and non-writing returns cause none |
| C1d | ADD R1 followed by SWAP R1,R2 then dependent ADD | Step 1 bypasses step 0 on A, can use 10 for original R1. Following ADD sees both new values |
| C1e | Load -> SWAP, equal-register SWAP, wrong-path SWAP | Both inputs ready before step 0. No leaked mask after squash |
| C1f | Forward different base and payload for STD. Also PUSH R0 | Independent FA/FB and intact store data |
| C1g | Write R0 before LDM, SHL and CALL with rb field 000 | FB remains 00. No replacement of immediate or return PC |

## C2 · Operand selection and ALU

Build operand_select and execute_alu with no internal clock. Test the full path from registered testbench selects and payloads. Preserve store data independently of the ALU. Use package ALU codes. Ignore unused inputs deterministically.

| ALU_Op | Behavior |
| --- | --- |
| 000 | A+B or INC with B forced to zero and carry-in one |
| 001 | A+inverted 32-bit B+1, zero-extend after inversion. C=carry-out. CMP suppression belongs to decode |
| 010 / 011 | AND / NOT A. No architectural carry enable |
| 100 / 101 | Logical SHR / SHL. Shift A by unsigned b_fwd[15:0] |
| 110 / 111 | PASS_A / PASS_B. IN selects in_port instead of B |

One final zero detection and sign tap on y. Set c=0 when irrelevant. carry_hold=1 only on shift by zero. For zero count, y=A and the CCR later preserves C while Z/N can update. For 1..31, C is original A[k-1] on SHR and A[32-k] on SHL. At 32 or greater, y and C are zero. SETC is a later CCR override. Keep the shared adder explicit and test PASS operations with inactive arithmetic inputs varied.

## C3 · Verification and area

- Check FFFFFFFF + 1, INC FFFFFFFF, 3−5, 5−3, 5−5, negative IADD, LDM FFFF, distinct PASS operands and IN vs RF. Check Y/Z/N/C/hold. Test 0, 1, 31, 32, 33 and 65535 with both preceding carry states, one-hot, all-zero, all-one, alternating and seeded random words. Use an independent reference.
- Reuse the serial shifter/adder candidate from the lab if available. Compare to the conventional parallel implementation on identical interfaces and vectors. Prove non-shifts pass the shifter unchanged and shifted values pass the adder unchanged. Preserve exact latency. Use reversible 33-bit shift or an equivalent proven carry path. Keep DSP variant experimental only. If area or timing evidence is missing, choose the simplest verified candidate and mark performance unmeasured.
- If prior lab claims include 314 pipeline bits, attach the exact field map and show how CALL payload, separate RTI identity and WB select timing survive. Do not implement that packing in 2A. Skip this attachment if the original evidence is unavailable.

## C4 · Submit

Track tests under verification/unit/execute/ and verification/unit/hazards/. Include a short cross-module trace covering C1d or C1g. Keep runnable experimental variants under experiments/execute/ or experiments/hazards/ and out of normal compilation. Compare fitted costs per phase rules if tooling permits. Submit one PR with the [evidence table](README.md).
