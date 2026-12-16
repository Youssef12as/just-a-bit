# Working independently from start to review

One assignment covers the entire branch. Start with a short plan in your session, then execute it. Continue through implementation, debugging, verification, synthesis where available, and self-review without waiting between steps. Work only on your own branch and paths. Do not perform destructive Git operations or modify a teammate's checkout.

## 1. Establish a baseline

- Inspect git status, the current branch, HEAD and the merge base with origin/main. Use an updated clean base containing 81a85d1. Preserve unrelated work. If instructions are attached externally, read them in place. Do not add duplicate docs in the feature PR.
- Read README.md in this directory, interface_contract.md, verification_matrix.md and your assignment. Read the six architecture files in order, the decision addendum, the 2A contract and the relevant RTL and benches. Check scripts/README.md for execution. Look at the other assignment for boundary assumptions only.
- Draw a small timing table before writing RTL. For every state element list its owner, update event, reset behavior, squash behavior and consumer. Trace a normal instruction, a stall and a redirect. Include the final version in results.md. Resolve old-vs-new decisions using the shared contract. If a current team draw.io page is supplied, trace those same paths on it and record mismatches. Treat old screenshots as historical. Do not require a diagram to start.
- Record the actual versions of Python, ModelSim and Quartus. From repo root run python scripts/run_tests.py list and python scripts/run_tests.py all. Preserve the initial list and summary separately in build/. Confirm both 2A suites appear. Record pre-existing failures with logs and continue independent work.

## 2. Build in increments

Start by declaring the exact entity in interface_contract.md. Compile it with packages and real dependencies. Build one observable behavior at a time. Add its independent check before moving on. Keep the other side as a test-only driver, never a production stub. Keep the six-stage interface and portable production RTL. Avoid extra handshakes and debug pins. Keep DSP candidates in experiments pending course clarification. Reuse existing 2A research where applicable.

Run python scripts/run_tests.py run "tb_be_*" for Claude or python scripts/run_tests.py run "tb_fe_*" for Antigravity. Confirm the runner selected the intended names. After every functional change rerun affected checks. After any shared timing change rerun the entire local suite, then the full regression before handoff.

## 3. Debug until the evidence agrees

For each mismatch, keep the first failing seed, cycle, expected event and observed event. Inspect the waveform one edge before divergence. Check producer age, owner, kill, enable and data together. Reduce the failure to a deterministic case. Decide whether the defect is in the DUT, reference or contract using an independent trace. Repair the source, rerun the reduced case, retain it as a regression, then rerun its broader suite. Never loosen an assertion, remove a seed or change a requirement merely to pass.

If progress stalls, isolate a smaller reproducer or try a different architecture within the exact interface. Continue unaffected tasks. Escalate a genuine requirement conflict with the shortest counterexample, two options, your recommendation and impact. Clearly label unavailable tools and unrun checks. Never report a skipped run as passed.

## 4. Try to disprove your own implementation

- Review the complete diff against the recorded base. Walk through simultaneous events in the matrix, looking for a write on a killed path, a missing write, an extra cycle or a stuck state. Audit sensitivity lists, default assignments, one driver per register, widths, sign extension and inferred latches.
- In a temporary copy under ignored build/ run the two owner-specific fault injections in verification_matrix.md. Compile the mutated source in isolation. Confirm the relevant check fails for the predicted reason with a nonzero result. Compilation errors do not count. If a fault survives, add a check and repeat. Re-run clean sources. Keep only observations and useful clean regressions.
- Check the first and last cycles, consecutive writes, simultaneous producer matches, wraparound, reset during busy states and the return from every wait state. Verify exact port names, directions and widths against both halves. Audit combinational loops across the boundary even if each half compiles alone.

## 5. Measure only meaningful alternatives

Establish a correct baseline first. Inspect the Fitter resource breakdown. If a block dominates ALM use or duplicates logic, compare one focused alternative. Keep a lower-area candidate in consideration even if its Fmax is lower. Backend candidates include reducing duplicated WB selects or narrowing transported fields with a complete consumer map. Frontend candidates include reducing duplicated PC increment logic or redundant state. Preserve all replay, kill and latency rules. Explain a decision to skip a comparison if there is no credible benefit.

Compare at the same tool build, device, SDC, wrapper, seed and stimulus. Keep outputs observable. Use seed 1 initially, then matched seeds 2 and 3 for close results if practical. Report fit failures. Reject functional, architectural latency and compilation regressions. Select by fitted ALMs first, then total registers. Fmax and setup slack are optional diagnostics. A missed exploratory 100 MHz target alone cannot disqualify a candidate. Record constraints and physical warnings when available. Do not hide failing paths or claim hardware readiness. Keep optional candidates in the assigned experiments folder. A frontend measurement with an external RAM must state whether the wrapper includes its M10Ks.

## 6. Finish once

Run list and all again. Check that original tests remain present, relevant new tests actually ran and no unexpected warnings appeared. Run git diff --check and inspect untracked files. Include results.md under your own verification folder with the evidence template below. Keep logs, generated reports and simulator libraries under build/.

| Evidence | Required detail |
|---|---|
| Scope | Base SHA, branch, tools, paths, port audit, assumptions and limitations |
| Behavior | Stage/state table, signal ownership and two annotated cycle traces |
| Verification | Matrix ID → test name, seed, vector count, expected/actual, pass/fail/unrun |
| Faults | Mutation, failing check, first divergence, clean rerun |
| Area | Commands, settings, measured wrapper, ALMs, regs, DSPs, RAM, decision, optional physical timing notes |
| Handoff | Before/after test counts, warnings, open risks, proposed commit title |

Send one consolidated handoff. Wait for explicit team approval before committing. Push and open a single PR only when authorized. Leave merge to the team. If review requests changes, update the same branch and repeat affected checks plus final regression.
