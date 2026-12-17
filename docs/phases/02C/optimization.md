# Area decisions | Full static processor

The course ranks passing static designs by Flow Summary ALMs, then total registers. A failing CPU is ineligible. Keep all instructions and hazard handling. Never optimize away an observable effect, hide logic in the bench or estimate CPU size by adding component counts.

## What to measure

| Order | Experiment | Decision test |
|---|---|---|
| 0 | Reference processor with registered OUT and loader disabled | Mandatory clean functional and full fit baseline |
| 1 | Inferred DSP shifts | Fit dsp_mult and dsp_rotate in the full CPU against the portable reference |
| 2 | RF read-during-write implementation | Check whether Quartus duplicates the explicit bypass. Compare unchanged source with one supported inference variant |
| 3 | One additional high-impact candidate if feasible | Choose using the new hierarchy report. Prefer a logic-only execute or forwarding experiment if RF gains are small |

### RF experiment

Read rtl/decode/register_file.vhd and experiments/antigravity. The two asynchronous logical read ports and rising-edge write include explicit WB-to-ID forwarding. Inspect actual inferred RAM nodes and pass-through messages first. A candidate may request no_rw_check on the array only if supported by the current tool and the explicit external bypass covers every same-address collision. Preserve both comparators and bypass behavior. The hint alone proves nothing. Inspect synthesis messages for ignored settings. Reject a changed latency, unknown consumer data, invalid memory inference or a result that depends on undefined old/new RAM data. If evidence is incomplete keep it experimental.

Test WE=0/1, all eight targets including R0, both ports matching, one matching, neither, repeated writes, changing data and reset cancellation. Exercise actual WB-to-ID dependencies and the full programs. RTL simulation cannot validate a vendor collision mode alone. Explain the post-fit implementation or leave the change pending.

### Other opportunities

Inspect experiments/execute and the latest backend results. If trying an equivalent shifter or forwarding mux layout, preserve 32-bit logical shifts, carry hold and all operand priorities. Test oversized counts, R0, SWAP step 1, load replay and store forwarding. Preserve one EX1 cycle. Follow the DSP decision below. No blind search over dozens of combinations.

The previous integrated development comparison reported 611/607/611 ALMs at seeds 1–3 versus 639/641/637 for a separate WB load bit. These figures came from another harness. They are context only. Remeasure the new top including held OUT. Keep shared PC arithmetic, the compact payload and early return cancellation unless a measured, verified alternative wins.

## Comparison protocol

1. Use the same processor top, part 5CSEMA5F31C6, tool build, VHDL-93, source set except the named delta, static mode and default settings. Run seed 1 first. Use paired seeds 1,2,3 for finalists when possible. Report individual results, median and spread. Treat tiny inconsistent changes as inconclusive. Never cherry-pick a seed for ranking.
2. For each run isolate the output directory, clean stale results, record exact command, revision plus patch identity, ALMs, registers, total block memory bits, M10Ks, DSPs, latches, warnings, programming file and optional slack. Confirm the actual 4096x32 RAM maps to M10Ks. Nonzero block bits from the RF alone are insufficient. Inspect for constant or pruned processor paths.
3. Run baseline and variant against identical tests. A finalist awaits the real peer suite before promotion. Provide a table with baseline delta and disposition. If independent changes win separately, refit their combination.
4. Keep physical timing diagnostic. No arbitrary 100 MHz cutoff. Investigate real hold, clock and constraint problems. Keep any exploratory constraints out of the default grading project.
5. Final proof requires Quartus Prime Lite 16.1.0.196, default compiler settings, full compilation and Flow Summary screenshot. If unavailable mark pending. Keep compiler logs and .sof outside Git.

## DSP comparison and disclosure

The reviewed F26 handout gives ALMs then registers as ranking metrics. It does not mention DSPs or specify a DSP penalty. This is not an explicit staff ruling. Run the experiment now. Report the best passing build overall and the best logic-only build with their resource counts. Retain a selectable fallback. Before submission check for later staff instructions and record the team's selection. If eligibility is disputed, ask the TA and keep both results.

1. Use experiments/execute/candidates/execute_alu_dsp_mult.vhd and execute_alu_dsp_rotate.vhd. Each defines the same entity as production. Replace exactly one source in isolated simulation and Quartus manifests. Never compile two definitions or use a simulation substitute. Verify the compiled source identity from logs.
2. The old execute slice measured medians 274 ALMs (logic), 221 (mult, 3 DSP) and 241 (rotate, 2 DSP). These are not processor savings. Both candidates use numeric_std and must remain combinational in EX1. No added register, vendor-only simulation requirement or extra stall. Verify that Quartus actually inferred DSPs. Report any changed critical path and timing separately.
3. Repeat ALU, series where applicable, forwarding, backend, J1–J5 and full peer programs on every finalist. Check logical right shifts of negative bit patterns, 0/1/31/32/33/65535 in both directions, both prior carry values, immediate forwarding immunity, arithmetic pass-through and branch after shift. Compare architectural events and issue timing to the verified logic build. No candidate passes on area alone.
4. Publish scripts for repeating each build from a clean checkout. If a variant wins, propose a separate source-selection change for review with the simulation and synthesis manifests kept in sync. Define no new ISA instruction. Keep the static predictor in all comparisons.

