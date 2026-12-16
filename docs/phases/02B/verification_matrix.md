# Phase 2B verification matrix

Run the shared rows on each side using a controlled peer. Check signals your side owns. Drive the other side according to the contract. Run owner rows plus the cases in your assignment. Joint rows belong to the reviewer after both branches exist. One bench may cover many rows. Add a finite cycle limit and show the first mismatch. Use tb_util_pkg and an exact matching tb_pass only after all checks and coverage assertions complete.

## Shared edge checks

| ID | Sequence | Required result |
|---|---|---|
| S1 | Reset during a pending write and fetch reply | No external write or issue at reset edge. Kill stale owner. Reboot through M[0] once released |
| S2 | LDD in EX1, dependent two-word IADD held in ID | Stall while producer in EX1 and EX2. Issue only with matching Word 2. Recompute selects on actual issue. Count extra replay delay separately |
| S3 | A data read at T, a store at T+1, idle at T+2 | Data reply valid at T+1 exactly once. Store commits once. Held q at T+2 has no consumer |
| S4a | Taken EX2 branch, older MEM store, younger EX1 SETC, valid ID | Store survives. SETC and issue die. Save the target despite the occupied port. Check the next admitted header |
| S4b | Taken EX2 branch, younger EX1 LDD to R1, dependent ADD reading R1 in ID | A raw load match cannot hold the wrong path. Kill both younger instructions. No load request or writeback from the killed LDD. Check progress at the target |
| S5 | MEM return with younger EX2 CALL and EX1 flag write | No CALL redirect, push or SP change. No EX1 write. One PC reply. Restore only RTI |
| S6 | Interrupt while an admitted SWAP issues step 0 with an otherwise empty backend | No simultaneous fsm_push. Both steps issue in order before entry. One save after retirement. Resume at following header |
| S7 | Pending HW with older return or taken branch during drain | Save first unexecuted target, never old sequential address. A speculative software request is canceled |
| S8 | Ordinary WB and wrong-path HLT | Older write retires exactly once. Redirect releases park. Committed halt blocks further work until reset |

## Backend

| ID | Stimulus | Check |
|---|---|---|
| B1 | All 29 operations, three spares, both SWAP steps | Record decode and observable effects. No RF, flag, SP, memory or OUT effect from bubbles or spares |
| B2 | Producer distances 1–4, both operands, R0, younger writer, older matching load | Youngest available value wins after contract stalls. IN, immediate and CALL payload protected |
| B3 | CMP 3−5, 5−5, 5−3 followed by JC or JZ | No CMP writeback. No-borrow C=0,1,1. Branch consumes only its selected flag |
| B4 | Both shifts at 0,1,31,32,33,65535 with prior C=0 and 1 | Test stored flags through subsequent branches. Zero preserves C, oversized clears C and Y |
| B5 | Distinct forwarded STD base/data, adjacent stack ops, CALL at FFE | Address and data aligned at MEM. Return payload 00000000. One decrement per push |
| B6 | Save shadow, change flags, RET versus RTI, older OUT during squash | Observe restored flags through branches only for RTI. Exactly one qualified surviving OUT |
| B7 | Drain after last store, OUT, flag-only instruction and load | Empty cannot precede last surviving effect and eventually asserts with issue=0 |

Fault injections B-F1 and B-F2. Temporarily bypass the SWAP step-1 mask at the dependency input, then separately disable carry_hold gating. Expect the old-A check and the shift-zero JC check to fail respectively.

## Frontend

| ID | Stimulus | Check |
|---|---|---|
| F1 | Reset boot, six independent single words, two-word at FFE | Correct first header. One issue per cycle after fill without conflicts. Sequential wrap to 000 |
| F2 | Deny header grant, deny Word 2 grant, block use at reply | No lost or duplicated instruction. Verify address and distinct immediate values, including adjacent two-word instructions |
| F3 | Two consecutive reads to different destinations, then write | Owners match previous grants. No second sampling register. No fetch consumes held q |
| F4 | Squash before each of INT, HLT, Word 2 and SWAP acceptance | No stale state, step bit, push or duplicated instruction |
| F5 | Pulse HW at each drain boundary, including SW pending before push | HW wins before SW commits. RTI resumes at SW header, then SW saves P+1 once. Check both indices |
| F6 | Reset during push, vector request, reply and halted state | Reset dominates that edge. Previous committed writes remain. No stale PC reply or shadow save |
| F7 | One held header needs Word 2 during HW drain | Allow required fetch. Check progress and correct resume address even after a denied port |
| F8 | Redirect to the same numeric address as an in-flight fetch | Check request and admission edges. Discard the stale reply, fetch the target once more and issue exactly once. No hardware epoch counter required |
| F9 | Pulse during an active ISR, then execute RTI | Keep the pulse pending. No push before restoration. After the RTI reply save the resolved resume PC and restored CCR exactly once |
| F10 | HLT parked with pending HW before commit, then HW after committed halt in a separate run | First case resumes at HLT. Second case waits for reset. Label both with the provisional policy |

Fault injections F-F1 and F-F2. Temporarily route a data reply by the new request instead of the saved owner, then separately omit cancellation of a stale header on redirect. Expect S3 and the wrong-path trace to fail. If an equivalent encoding masks the mutation, force a known observable wrong selection and document it.

## Stress and joint review

Run deterministic mixed traffic with fixed seeds 20261 and 20262. Exercise at least 1000 active cycles per seed or report a concrete tool limitation. Include bounded progress under finite stalls, legal event combinations and coverage counts. Add directed vectors for uncovered required transitions. Keep expected values independent of the implementation and explicitly distinguish a fetch gap from load stalls.

Reviewer runs J1 (program in README), J2 (ADD–SWAP–ADD with 7,5,3 yielding R1=3,R2=12,R5=15), J3 (CALL/RET with balanced SP and a wrong-path store), J4 (HW and software interrupt with RTI flag restoration and exact resume), J5 (load replay with a stolen port). Observe public effects or simulation-only probes. A passing mock-peer run does not count as joint evidence.
