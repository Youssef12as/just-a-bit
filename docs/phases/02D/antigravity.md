# Antigravity | Independent release audit

Own scripts/cpu, program fixtures, program bench and waves only. Put short results under verification/release/. Start on integrated 2C. Test the candidate SHA and probe map as described in README.md. No RTL edits, synthesis reruns or second reference model.

1. Reuse the existing assembler, isa_ref.py, suite and demo. Add the smallest generic override needed for reference and optimized with static or dynamic prediction. Keep old commands and static exact-cycle assertions. Verify the production generic map rather than relying on the legacy ALU override. Avoid stale work libraries.
2. Follow verification.md release matrix. Own D06–D08 and cover D04–D05 at program level using existing fixtures where possible. Audit P6_interrupts and HW_ON_REDIRECT. Correct prediction may remove a redirect. Preserve static checks and deliberately provoke a known miss or use a verified equivalent live trigger for dynamic. Fail on unfired stimuli. Compare architectural effects at equivalent events.
3. Check Claude's trace against the hand examples and sequential ISA. Count only live resolved conditionals. Use optimization.md CSV fields and N/A where unsupported. Reuse existing negative checks and wave path scripts. Provide one demo command and a short loop trace. No dashboard or new simulator framework.
4. If blocked, give the smallest program, first differing cycle, expected and actual, command and revision. Continue unaffected checks. Retest fixes on the merged tree. Report only new evidence, failures and outstanding gates.
