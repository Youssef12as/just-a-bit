# Claude | Production and optimization lead

Own all production RTL, top and generic propagation, build lists, Quartus settings and scripts, experiments/system, component and system RTL benches outside the peer program suite. Put your release scripts and evidence notes under experiments/release/. Leave scripts/cpu, program fixtures, peer benches and demo scripts to Antigravity. Coordinate new source ordering with the peer. No blanket refactor.

## C1 | Freeze and reproduce

Read the reference top rtl/top/processor.vhd, rtl/pipeline/backend/cpu_backend.vhd, rtl/fetch/frontend/cpu_frontend.vhd, decode, dependency_id, operand_select, ALU, RAM, test contracts and experiments/system/variants.py. Trace one load through WB and one two-word branch through EX2. Record existing paths and latencies.

Before modifying source, inspect compare.py list and stage rf_sync+early4 and rf_sync+early4+dsp_mult in safe scratch directories. Review generated diffs against the base. Validate variant names and confined output paths before any cleanup. Preserve old experimental reproduction via pinned 2C revision if edits rely on text substitutions. Production builds must work from tracked sources without staging or string replacement.

## C2 | Reversible static builds first

1. Implement interface.md generics with defaults unchanged. Share build definitions across synthesis and simulation. Smoke reference static and optimized in both modes. Give the peer a working reference SHA and explicit VHDL compile order early.
2. Promote synchronous RF plus early4 as one selectable path. Match register read data to accepted ID/EX1 tags, including consecutive issues, bubbles and held Word 1. Verify same-edge WB collision bypass on both operands, R0 and simultaneous reads. Trace selector 10 after early selection for ALU, load and store data. Preserve the special SWAP forwarding exclusion only on its designated step. No extra issue latency or new write port.
3. Make USE_SYNC_RF=false a verified non-replicated fallback. Inspect physical mapping even on false. The original behavioral RF may infer two blocks. If necessary use a single eight-word logic register bank with two combinational read muxes and one rising-edge write, maintain bypass, and document any change versus historical baseline. Check fitter replication and preserve a true historical baseline via the unmodified SHA.
4. Promote the numeric_std DSP multiplier candidate under USE_DSP_SHIFT. Keep one selected implementation at elaboration. Preserve the original single-cycle logical shift behavior, flags and every other ALU operation. No vendor-specific simulation dependency. Reuse the existing ALU tests on both implementations. Avoid duplicate design units with the legacy candidate loader.
5. Keep RAM one logical synchronous port and preserve 12-bit addressing, 15-bit headers, 3-bit destinations, held OUT, writable R0, single SP update, interrupt ownership, HLT and RTI behavior. No assembler expansion of SWAP. Recheck post-fit mapping and hierarchy.

## C3 | Predictor integration

Implement the whole contract in interface.md, including top, frontend and backend. Prefer a small independently tested table plus local steering logic. Keep conditional validity separate from unconditional redirect. Audit every consumer of redirect, including internal kill, flag writes, assertions, fetch replay, interrupt resume PC and wrong-path HLT. Check the EX2 recovery against a branch immediately followed by a branch. Verify the dormant mode elaborates away all predictor-specific tables and recovery state.

## C4 | Prove, measure and hand off

Own D01–D03, D09 and the focused D04–D05 traces. Run the unchanged baseline once and repeat affected suites after edits. Exercise the three required builds with your own generic-aware benches, including one assembled loop, recovery in both directions and a store signature. Provide a reusable simulation invocation and small expected/actual event trace. Do not wait for Antigravity or implement the peer runner. Leave the broad program sweep to Antigravity. Follow optimization.md. Add self-checking unit tests for the table and pipeline metadata, including interrupted and stalled issues. Show the peer a waveform with predictions, original PC, grants, correction and CCR. Reuse the verified 2C comparator where compatible on the promoted paths, reporting seeds and accepted events. Audit any helper that only works on experimental copies.

Deliver tracked reproduction commands, per-profile fit CSV, source map, synthesis caveats, and before/after notes for the final schematic. Show exactly how to switch off RF replication or DSP separately. Explain warnings and any failed candidate. Stop a risky optimization, retain the passing profile and preserve a reproducer. Do not claim full release until the peer suite passes on the same RTL.


## C5 | Reproducible delivery

Provide experiments/release/README.md with copyable Windows commands tested from a clean checkout. Cover required tools, assembly of a sample, loading the image, ModelSim run with expected OUT and halt, opening a wave, switching prediction, and full Quartus builds. Include actual relative paths for .sof, Flow Summary, fitter report and CSV. Verify one end-to-end example using tracked sources without private files or experimental staging. Document how to substitute a course program and its inputs. Record untested tool versions honestly. Provide a concise final architecture delta for the report. Fix production defects found by the peer and rerun affected checks before requesting final approval.
