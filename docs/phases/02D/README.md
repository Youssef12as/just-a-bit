# Phase 2D | Final processor and release evidence

We want a reproducible static ranking build, a switchable dynamic bonus and one independent demonstration that both run the same ISA. This is an assignment. No Phase 2D result is claimed here.

| Owner | Branch | Read and deliver |
|---|---|---|
| Claude | feat/009-final-core | [Production RTL, local tests and full fits](claude.md) |
| Antigravity | read-only by default | [Independent program verification and demo](antigravity.md) |

Both read [contract](interface.md), [acceptance](verification.md), [measurements](optimization.md) and both briefs before editing. One complete core PR. A separate test-only PR is optional.

## Schedule and scope

Claude owns production, integration, the runner, all D01 through D09 checks and delivery. Start from origin/main containing d544d50 and this brief. Antigravity can independently audit a candidate when available. No external test branch is required. Reuse evidence for identical sources. The reduced matrix in optimization.md takes precedence over earlier phases.

## Starting safely

1. Verify origin, git status -sb, git fetch origin, git rev-parse origin/main. Preserve existing work. Confirm d544d50 or its descendant and all six 02D files.
2. Claude creates the assigned branch from updated origin/main. Record the base SHA and tool versions. Use a short checkout path on Windows.
3. Read the handout Architecture_Project_F26.pdf pp. 1–4 and confirmed instructor clarifications if available. Follow docs/decisions/architecture_updates.md, docs/phases/02C (all six), docs/phases/02B/interface_contract.md, docs/interfaces/component_interfaces.md and docs/architecture/00 through 05. Inspect the actual integrated RTL, assembler, program runner, experiments/system and fitted evidence. Record missing external sources. Old drawings describe intent. Never infer a live wire from an old drawing.
4. Establish a clean baseline with the commands in verification.md. Fix failures within scope, rerun the smallest reproducer and then the full affected suites. Preserve failing seeds. Escalate a real spec conflict with a trace and continue independent work.

## Integration order

Claude shares the candidate SHA, compile order, smoke command and probe map after authorization. Claude opens a self-contained PR after authorization. Independent replay is optional. Fix any reported defect and rerun affected tests before approval. No self-merge.

## Finish line

Each PR gives base and tested revisions, files changed, exact commands, expected vs observed, limitations and one short reproduction. Label each check PASS, FAIL or UNRUN with reason. No self-merge. Ask before commits and publication. Keep generated databases, work libraries, large logs, screenshots and binaries outside tracked source unless explicitly requested. Preserve evidence for the final report.

Review separately before submission — exact grading build, instructor programs, resource eligibility, final schematic and report, screenshots, demo and programming file. A merged PR alone does not establish course acceptance.

