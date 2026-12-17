# Acceptance | Run, inspect, repair, repeat

## Unmodified 2C baseline

From the integrated repository root with Python and ModelSim available, use a short workspace path.

~~~text
python scripts/run_tests.py list
python scripts/run_tests.py selftest
python scripts/run_tests.py all
python -m unittest discover -s assembler/tests
python scripts/cpu/run_suite.py --suite all --compare-alus
~~~

Record actual discovered counts, skips, exit codes and warnings. Investigate missing tests. After edits rerun affected tests. Reuse the legacy comparison from the same base unless its source or loader changed. The legacy candidate comparison does not prove production generic selection.

## Release matrix

Claude runs focused tests per claude.md. Once the candidate is available, Antigravity runs the existing positive programs and new architecture cases on optimized static and optimized dynamic. For reference static reuse the core smoke and add one independent assembled program. Reference dynamic gets a branch smoke only. If reference becomes the release candidate, run its full suite in both modes. No contingency runs unless activated. D04 and D05 use Claude traces plus peer program checks, not duplicate benches. Include the actual processor wrapper smoke and cpu_system preloaded programs. Keep legacy negative checks and add release-specific injected failures. No extra NOPs to hide hazards. Bound simulation with a timeout. Compare OUT sequence, committed RAM writes, register state, SP, CCR, control flow and final halt where observable. For internal state without accessible probes, use sentinel stores or OUT and document limits. Compare committed events rather than wrong-path issue counts.

| ID | Owner | Required proof |
|---|---|---|
| D01 | Claude | Every table entry, every state and direction, reset, saturation, simultaneous read/update, alias P and P+8, killed update and back-to-back distinct branches. |
| D02 | Claude | All eight registers, both read ports, same-address WB collision, identical operands, R0, newest writer, load-use and store bypass. SWAP equal and unequal, following reader, interrupt boundary and killed step. No partially visible swap. |
| D03 | Claude | SHL and SHR counts 0, 1, 15, 31, 32, 33, 65535 with both incoming C values and sign-bit patterns. Zero count preserves C, 1..31 uses last bit out, >=32 returns zero and C=0. Check Z/N and all non-shift ops against the established ISA. |
| D04 | Both | All four prediction/outcome pairs on JZ, JN, JC. Include a correct taken path with an immediate flag writer, mispredicted flag writer and a branch reading a newly produced flag. Verify tested flag clear and priority. |
| D05 | Both | Word 2 at RAM contention, retry after a lost request, no stale target, no doubled issue. Include a dependent two-word load-use consumer and an unrelated branch. Header at FFF wraps F to 001. Use a controlled fixture if vector slots conflict. |
| D06 | Antigravity | Wrong-path STD, PUSH, OUT, SETC, HLT, INT and SWAP on both recovery directions. Confirm no architectural effects. A survivor must execute exactly once. Check a killed branch does not train. |
| D07 | Antigravity | JMP, CALL link P+2, RET, RTI, SWINT, HWINT, reset and reserved header 1B never train. Check old return wins, single stack push, correct resume address, RTI-only CCR restore and no duplicate RAM transaction. Use raw fixtures for reserved words. |
| D08 | Antigravity | Negative controls in disposable tests — wrong expected OUT, wrong branch outcome or target, missing event and timeout must each fail for the intended reason. Check wave paths and loading. |
| D09 | Claude | Clean full fits and static/dynamic equivalence of committed effects. Show correct source selection, no extra top debug pins and no unintended memory port. |

## Hand checks

P=0x120, T=0x240, F=0x122. With 01 and actual taken, prediction is sequential, correction selects 240, state becomes 10. On a later visit after training, if actual is not taken, prediction selects 240, recovery returns to 122 and state becomes 01. Ensure both addresses contain distinguishable effects.

For four separated visits to one index with outcomes T,T,T,N and no alias, states after resolution are 10,11,11,10. Dynamic misses twice, static misses three times. Re-establish the tested flag before each taken visit. Do not apply these counts to overlapping lookups before the previous training edge.

For each failure isolate the first diverging cycle. Keep a regression before marking it fixed. If a required scenario is unreachable, prove the invariant and exercise the nearest reachable boundary. Do not manufacture impossible states as end-to-end evidence.

