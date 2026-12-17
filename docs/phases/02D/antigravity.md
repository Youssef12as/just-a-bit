# Antigravity | Optional independent replay

Review Claude's exact tested revision using experiments/release/README.md. No implementation dependency, no production edits and no repeat synthesis. If the candidate is unavailable, review existing vectors without changing shared files.

1. From a clean short path replay one loop in both modes. Derive the expected branch outcomes independently. Check the selected profile and committed OUT values.
2. Replay one interrupt with RTI and one wrong-path store. Confirm the stimulus actually fired, correct resume PC and absence of a killed write.
3. Check the demo wave paths and one negative control. Report commands, tool version, SHA, expected vs observed and first differing cycle. Mark unavailable checks UNRUN.
4. Send findings for review. Only create a separate test-only branch if a missing regression warrants it and the owner agrees. No self-merge.
