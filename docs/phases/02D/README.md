# Phase 2D | Final processor and release evidence

We want a reproducible static ranking build, a switchable dynamic bonus and one independent demonstration that both run the same ISA. This is an assignment. No Phase 2D result is claimed here.

| Owner | Branch | Read and deliver |
|---|---|---|
| Claude | feat/009-final-core | [Production RTL, local tests and full fits](claude.md) |
| Antigravity | feat/010-final-verification | [Independent program verification and demo](antigravity.md) |

Both read [contract](interface.md), [acceptance](verification.md), [measurements](optimization.md) and both briefs before editing. Keep one PR per owner.

## Schedule and scope

Claude owns production through a working build and smoke demo. Antigravity owns independent verification only. Work concurrently from origin/main containing d544d50 and this brief. Reuse evidence for identical sources. The reduced matrix in optimization.md takes precedence over earlier phases.

## Starting safely

1. Verify origin, git status -sb, git fetch origin, git rev-parse origin/main. Preserve existing work. Confirm d544d50 or its descendant and all six 02D files.
2. Create the assigned branch from updated origin/main. Record the base SHA and tool versions. Use a short checkout path on Windows.
3. Read the handout Architecture_Project_F26.pdf pp. 1–4 and confirmed instructor clarifications if available. Follow docs/decisions/architecture_updates.md, docs/phases/02C (all six), docs/phases/02B/interface_contract.md, docs/interfaces/component_interfaces.md and docs/architecture/00 through 05. Inspect the actual integrated RTL, assembler, program runner, experiments/system and fitted evidence. Record missing external sources. Old drawings describe intent. Never infer a live wire from an old drawing.
4. Establish a clean baseline with the commands in verification.md. Fix failures within scope, rerun the smallest reproducer and then the full affected suites. Preserve failing seeds. Escalate a real spec conflict with a trace and continue independent work.

## Integration order

Claude shares the candidate SHA, compile order, smoke command and probe map after authorization. Antigravity starts on static 2C, then tests both branches together in a disposable checkout before the core merge. Never commit temporary merges. Send failures to Claude for RTL fixes. After review merge the core first, refresh the verification branch against main and rerun affected checks before its merge. No self-merge.

## Finish line

Each PR gives base and tested revisions, files changed, exact commands, expected vs observed, limitations and one short reproduction. Label each check PASS, FAIL or UNRUN with reason. No self-merge. Ask before commits and publication. Keep generated databases, work libraries, large logs, screenshots and binaries outside tracked source unless explicitly requested. Preserve evidence for the final report.

Review separately before submission — exact grading build, instructor programs, resource eligibility, final schematic and report, screenshots, demo and programming file. A merged PR alone does not establish course acceptance.

