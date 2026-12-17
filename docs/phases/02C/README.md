# Phase 2C | One executable processor

Start at origin/main containing 55c0fa3 and this directory. Goal: a fresh clone can assemble a program, boot the real processor, check results, open a clean waveform and reproduce a full static fit. A passing unit suite alone is insufficient.

## Work in parallel

| Owner | Branch | Output | Read next |
|---|---|---|---|
| Claude | feat/007-static-system | Production top, Quartus flow, measured variants | [System brief](claude.md) |
| Antigravity | feat/008-program-verification | Independent programs, simulation, demo wave | [Verification brief](antigravity.md) |

Both read [interface](interface.md), [acceptance](verification.md), [measurement](optimization.md) and the peer brief. The shared reference in interface.md lets both start now. Only Claude publishes the RTL. Only Antigravity publishes the program suite. Do not duplicate either tree. Work independently until an interface conflict or a reproducible correctness bug needs coordination.

## Evidence and precedence

1. Follow the current course handout Architecture_Project_F26.pdf pp. 1–4 and confirmed clarifications. It may be outside Git. Record missing sources. Page 3 requires integration and a program loader. Page 4 requires a clean wave, assembler, design changes, hazards, full compilation and programming-file capability.
2. Read docs/decisions/architecture_updates.md A01–A08, docs/phases/02B/README.md and interface_contract.md, docs/interfaces/component_interfaces.md, docs/architecture/00–05 and both verification/unit/{frontend,backend}/results.md. Trace actual 2B RTL and tests. Review the latest schematic if supplied. Treat old diagrams and register estimates as historical when they disagree with integrated behavior. Report discrepancies with file and evidence.
3. Preserve six stages, eight writable registers, one synchronous 4096x32 RAM, static not-taken, 12-bit internal word addresses, 15-bit header and no extra reply stage. Current policies include sign-extended LDM, no-borrow C, logical shifts, single-cycle HW pulse, HW before SW, one shadow CCR, no nested software INT, committed HLT until reset. Do not invent a fourth flag, interrupt nesting or a new shift rule. Flag unresolved policies in the report.
4. No dynamic predictor in this baseline. A later bonus branch must be disableable and pass the same suite. Evaluate inferred DSP variants now under optimization.md. Keep a portable fallback and disclose DSP use. Development on 20.1 or 25.1 is acceptable. Neither is the final grading build.

## Execution loop

- Check remote, clean status, SHA and tools. Preserve local work. From repo root run python scripts/run_tests.py list and python scripts/run_tests.py all before changes. Expect 25 tests at 55c0fa3. Explain any difference. Use python -m unittest discover -s assembler/tests when exercising the assembler.
- Reproduce the baseline, implement, run targeted checks, investigate first divergence, keep a minimal failing case, repair within scope, rerun clean and review the diff. Repeat until the evidence agrees. Do not suppress failures or replace a blocked simulation with a source inspection claim.
- For a bug in existing shared RTL, provide a failing program, first bad edge, expected/actual and a proposed minimal patch outside production. Continue independent work. Agree one owner before any shared change.
- Keep generated artifacts in build/. Use relative paths and clean checkout instructions. No unrelated edits, generated projects, device databases or vendor libraries in Git. Send the proposed commit title and files for owner approval before committing. No automatic merge.
- PR evidence must include base and tested revisions, commands, versions, coverage, first failing example and fix, remaining risks, skipped work and reviewer reproduction steps. Distinguish measured results from ideas.

## Merge and release

Review both heads in an isolated combined checkout. Use the actual production file. Run all existing and new tests, check the waveform and rerun the selected static fit. Compare both sides' scripts against the same source list. Merge the top first, then rebase verification on main and rerun it without the temporary template. A draft verification PR may require the top branch. Never merge a fallback-only test setup.

Final course gate remains open until supplied programs pass, the grading version produces a programming file and Flow Summary screenshot, and the changes/hazard report matches the shipped RTL. No deadline or 100 MHz requirement is inferred.

## Design history for a fresh session

Neither the Phase 1 report nor the drawing is required to start. This section transfers the relevant differences from the local detailed report and the coloured and CU pages to the merged design at 55c0fa3. The earlier schematic is a design sketch. Follow the current signal contracts. If a course requirement conflicts, record the exact conflict and a reproduction before proposing a change.

| Earlier design | Current behavior and reason | Evidence to preserve |
|---|---|---|
| Five boundaries totaling 410 bits | Historical estimate. Neither 410, 375 nor 314 is a fit target. The backend reuses payload bits according to live controls | Trace the real fields in rtl/pipeline/backend/cpu_backend.vhd. Report fitted registers separately |
| SP Stat, SP OP and separate FSM path | One 12-bit SP owner. Push at old SP then decrement. Pop at SP+1 then increment. Reset FFF. Interrupt entry uses the same update path after drain | J3/J4. Verify no second decrement and no reset-edge write |
| Stage enable and flush muxes | Free-running backend. Missing issue injects empty controls. Stale data bits may remain. A return in EX2 already kills the following EX1 slot so EX2 is empty on the MEM return edge | Keep the backend contract assertion. Wrong-path CCR, branch, SP, memory and OUT must be inert |
| Forwarding near ALU and SWAP destination mux | Compare tags in ID, sample selects on actual issue. Use the decoded destination before ID/EX1. Qualify step with IS_SWP. Step 1 ignores the first step as a new A producer but may need an older match | J2, equal registers, R0 and a writer immediately before SWAP. Count stalls separately from replay |
| Combined RET/RTI and shadow controls | Both redirect through synchronous RAM. Only RTI reply restores the shadow. SETC forces C independently. Priority per flag is reset, restore, surviving EX1 write, EX2 branch clear, hold | P3–P6. Check a taken branch kills a younger SETC and an untaken branch permits a younger write |
| Prediction and branch correction muxes | Static not-taken means redirect on actual taken in EX2. Preserve an older memory operation. Discard stale fetch replies even for equal numeric addresses. A future predictor must carry its own decision | J1, wrong-path INT and HLT. No dynamic tables in this phase |
| INT/RST diagram loading an index | Read M[0] on reset without pushing. After drain push once, then read M[1] for HW or M[2+idx] for software in a different cycle. Load low 12 bits of the reply, never the vector index | J4 and both indices. SW saves P+1. HW saves first unexecuted PC after redirection. Finish an admitted SWAP. Defer HW inside ISR until RTI |
| Instruction storage and RAM | Header bits 31:17. Word 2 low 16 bits consumed only on matching issue. Replay lost responses. Saved reply owner qualifies direct RAM_q even if a new write now owns the port | J5 and 2B S3. No extra assembly latch or WB data register |
| Independent store bus and ALU result | CALL uses B seed with zero-extended sequential P+2, no source forwarding into that payload. Stores reuse upper 20 bits of the result path plus a separate low 12. Address adds low 12 bits modulo 4096 | Compare full 32-bit store data and independent address. CALL at FFE saves zero |
| Backend OUT bus | WB data is transient. The top holds the last enabled output, including through halt. Zero on synchronous reset is a team default | P7, consecutive equal writes and unrelated WB |

### Working policies to keep visible

- LDM and IADD sign extend. SUB and CMP set C for unsigned A >= B. Both logical shifts update Z/N. Count zero preserves C. Counts 1–31 take the last shifted bit. Counts at least 32 clear result and C. Do not truncate the count before checking upper bits.
- One-cycle HW pulses coalesce. HW wins over a deferred SW INT. A surviving nested software INT can block fetch indefinitely and is excluded under A04. Do not describe it as supported. Pending HW before HLT commitment resumes at HLT. Committed halt waits for reset. Do not gate the clock.
- A08 leaves RF contents unspecified on reset. The merged CCR resets to zero. Initialize operands in every program. Document provisional choices and keep them separate from confirmed handout requirements.
- A01–A08 and the current course rules remain in force. For Phase 2C experiment order use optimization.md over the historical 100 MHz filter in experiments/execute/README.md. Retain the default logic build during comparison. No shared RTL replacement in either parallel PR.

