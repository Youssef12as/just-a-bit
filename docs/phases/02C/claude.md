# Claude | Static system and area experiments

Own rtl/top/processor.vhd, quartus/static/, experiments/system/, verification/integration/system_smoke/ and docs/reports/02C-system.md. Leave verification/programs and the peer's scripts alone.

## C1. Connect and audit

Extract the reference from interface.md and install it as rtl/top/processor.vhd. Review every port against the merged entities. Preserve names and hierarchy. Confirm reset, direct RAM_q, issue gating, interrupt drain, RTI, output retention and one clock. Trace an OUT through WB and explain why a transient backend bus cannot be the external port. Check there is no extra PC, buffer, clock gate, RAM or permanent loader.

## C2. Independent smoke test

Use a private bench with the actual system and assembler. Prove M[0] boots a nonzero address. Run J1–J5 from verification.md, plus OUT hold and warm reset. Exercise the actual processor wrapper at least once. Use simulation-only memory initialization for that check. Compare the same image on both paths. Do not add test pins. Keep a compact repeatable smoke entry point, avoid duplicating the peer's full harness. Name registered tests tb_sys_* and use tb_pass. A standalone wrapper demo is acceptable if documented and checked.

Inject one local fault under build/ by exposing raw_out continuously or by delaying the WB RAM reply. Show the first failing edge and a clean rerun. Check high bits of store payload and base independently.

## C3. Reproducible synthesis

Create a portable project generator plus a single documented command to build the complete processor, including real RAM, from a clean checkout. Keep the source manifest explicit and ordered. Verify full compile through Assembler. Inspect hierarchy, RAM implementation, trimmed state, inferred latches, clocks and warnings. Check .sof exists and is fresh. Export the exact Flow Summary values, tool build, part, seed, revision and source identity. Supply a screenshot outside Git or exact location for the reviewer. Never substitute backend_top or a registered experiment wrapper for processor.

## C4. Optimize with evidence

Follow optimization.md. Run the reference, both existing DSP candidates and then the RF experiment. Provide a reproducible way to select the exact ALU file for the peer tests. Test each candidate on clean sources, then fit. Preserve small reproducible transformations and a candidate selector under experiments/system. Fail if the source pattern or expected edit count changes. No candidate in normal builds. Document the best eligible variant even if the baseline wins. Do not change shared RF or ALU in this PR. Supply a separate reviewable proposal if a candidate wins.

## C5. Handoff

Report the top-level signal map, changed behavior since Phase 1, area and register deltas, warnings, assumptions, exact reproduction, discarded alternatives and unresolved issues. Include a short diagram of PC recovery, RAM ownership and OUT capture. Coordinate only if the reference boundary must change.

Suggested title for approval: Integrate the static processor and reproduce full Quartus builds
