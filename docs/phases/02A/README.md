# Phase 2A | Processor components

The two owners work in parallel from the same main revision. Each delivers one pull request with working RTL, self-checking tests and a short results section. Finish the whole assignment without pausing for per-module reviews.

| Owner | Branch | Assignment |
| --- | --- | --- |
| Claude | `feat/003-execute-hazards` | [Operand selection, ALU, forwarding and load hazards](claude.md) |
| Antigravity | `feat/004-decode-memory` | [Decode, register file, immediate, stack and RAM](antigravity.md) |

## Start here

1. Read [phase decisions](../../decisions/architecture_updates.md), the [port contract](../../interfaces/component_interfaces.md) and your assignment. Use the course handout and the numbered files in `docs/architecture/` for background. The phase decisions identify exactly which earlier proposals changed.
2. Record your base SHA and tool versions. Start from updated main with the merged [test runner](../../../scripts/README.md) and [shared types](../../../rtl/common/cpu_types_pkg.vhd). If working from the ZIP, read the included docs outside Git. Keep the working tree free of unrelated changes.
3. Run `python scripts/run_tests.py list` and `python scripts/run_tests.py all` once before editing. Save the baseline. If the simulator is unavailable, continue implementation, report the missing evidence and arrange the run on the other machine before approval.
4. Implement, simulate, debug and review your own changes. Raise an issue early only if a shared port, timing rule or course requirement blocks work. Continue other modules. No mandatory peer review or per-component check-in.

## Scope and conventions

- Work only in your assigned paths. Leave shared packages, existing runner, architecture files, assembler and the other branch untouched. Use local test-only drivers at missing boundaries. No dependency on the other PR.
- Standard VHDL-93 for synthesis, IEEE numeric_std and explicit widths. Use VHDL-2008 for verification. Avoid inferred latches, multiple drivers, gated clocks, extra cycles and hidden state. Give all combinational outputs defined defaults. Keep non-synthesizable logic out of production RTL.
- Register tests with a local `tests.tcl` per [runner instructions](../../../scripts/README.md). List packages first and compile each dependency explicitly. Use unique names prefixed `tb_ex_` or `tb_dm_`. Use `tb_util_pkg` checks and a final matching `tb_pass` after all checks. Set finite time limits and drive all inputs. Use reset where present.
- Keep expected values independent of DUT functions and equations. Keep editable directed vectors in one local table per suite. Record random seeds and print the first failing case with inputs, expected and observed values. Preserve a regression for each fixed bug.
- Each owner runs named tests while developing and the complete regression before handoff. Confirm the new names are listed and run. Preserve all existing passing tests. Generated libraries, waveforms, reports and logs belong in ignored `build/`. Track only reusable sources, scripts, vectors and concise results.
- If verified lab sources exist, reuse them after checking the interfaces, assumptions and test coverage. Avoid duplicate experiments. Choose one implementation for production and keep optional candidates out of the runner's normal compilation set.

## Evidence for one PR

Include this short section in the PR description. Attach compact logs or share them separately. Flag every unrun check. Only the human owner publishes Git changes unless explicitly authorized otherwise.

| Field | Supply |
| --- | --- |
| Reproduction | Base and tested SHA or working diff, OS, simulator and Quartus versions, exact commands |
| Coverage | Module names, case IDs, counts, seeds and relevant failure traces |
| Regression | Baseline and final selected/passed/failed counts, warnings and unresolved assumptions |
| Synthesis | Candidate, part, seed, ALMs, registers, DSPs, block memory bits and constrained timing, or unmeasured |
| Interface audit | Confirm all required entities match the contract. Describe deviations before integration. |

Run `git status --short`, review new files and inspect the diff. No generated artifacts. Open one PR against main per owner. Do not merge it yourself. The project lead reviews both revisions and reruns focused checks.

## Exit and next phase

Phase 2A ends when both assignments pass individually, both source sets compile together and the combined regression passes. The lead will connect the two real interfaces in a temporary bench, checking LDM behind a write to R0, STD with a forwarded payload, two-step SWAP and a load-dependent ADD. Keep pipeline storage, fetch replay, final CCR, PC/interrupt control, RAM arbitration and the CPU top level for later phases.

Phase 2B will boot through M[0] and run IN / ADD / OUT / HLT with and without dependency gaps. No claims of full processor execution or ranking from component tests.
