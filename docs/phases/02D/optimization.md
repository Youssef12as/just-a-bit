# Selection and final statistics

## Profiles shared by both owners

| Profile | USE_SYNC_RF | USE_DSP_SHIFT | Purpose |
|---|---|---|---|
| reference | false | false | One non-replicated register bank and logic ALU |
| dsp_only | false | true | Non-replicated RF with DSP shift |
| optimized | true | true | First candidate for minimum ALMs |

ENABLE_DYNAMIC_PREDICTOR is independent. Only false competes for ranking. Use one source tree. Only reference and optimized are release profiles. Document the two switches for dsp_only as a contingency. No separate branch, runner option, fit or test campaign for it now. Do not certify an untested combination. The original 2C tree is a separate historical control. Never label a new logic RF as the original behavioral implementation.

## Working evidence and eligibility

Prior 2C trials reported medians of 619 ALMs for the original, 492 for rf_sync+early4 and 441 for rf_sync+early4+dsp_mult across seeds 1–3. The last used 384 registers, 18 M10Ks and 3 DSPs. These are experimental comparison points. Do not hardcode as final results.

Treat DSP as a candidate pending course confirmation. Disclose it. Separately document whether two physical RF copies receive one identical write for two independent reads. Show fitted memory names, logical port counts and write enables. A single logical write does not answer a restriction on physical duplication. Account for main RAM blocks separately. If duplication is forbidden and DSP allowed, promote dsp_only through the full optimized gates before selecting it. If DSP is disallowed use reference. Do not schedule a separate RF-only build. Keep a working one-command fallback for each constraint.

## Claude measurements

- Real processor, 5CSEMA5F31C6, VHDL-93, SIM_LOAD=false, default settings. Same build, device, constraints, threads and seed per pair. Full compilation through assembler and .sof. Check held OUT and live RAM, no constant/trimmed processor. Inspect inferred latches, loops, memory mapping and DSP use.
- Run three seed-1 fits only — reference static, optimized static, optimized dynamic. Repeat paired static seeds 2 and 3 only for an ambiguous decision. Report individual rows, median and spread only if repeated. If reference is selected also fit its dynamic build. Confirm no dynamic storage in static. Never compare isolated units with a full fit or combine tool versions into one median.
- 20.1 and 25.1 are development data. Reserve the official default-settings 16.1.0.196 run, Flow Summary screenshots and programming file for final proof. If unavailable mark pending. Report timing when available. No invented 100 MHz pass gate. Never insert pipeline stages to improve timing.
- Rank eligible correct static builds by ALMs then total registers per team guidance. Retain M10K, memory bits and DSP counts. Check actual instructor rules before submission. Do not assume silence grants permission.
- After a passing build inspect the largest actual area contributors. Try up to two isolated, reversible ideas if worthwhile, such as narrowing unused control storage or simplifying a wide selector. Reuse identical tests. Accept a reproducible saving without new hazards. Avoid noisy seed chasing. Prefer clarity on a tie.

Fit CSV columns — sha, tool_build, device, profile, mode, seed, settings, ALMs, registers, DSPs, M10Ks, memory_bits, slack_ns, Fmax_MHz, sof, status, report_path.

## Program statistics collected by Claude

Program CSV columns — sha, simulator, profile, mode, program, seed, cycles, retired, conditional, correct, misses, accuracy_pct, CPI, status, trace_path.

Use a consistent start at the first active edge after reset/preload and stop at verified completion after older writes drain. State exactly whether HLT counts. Count live resolved conditionals once, excluding JMP/CALL and killed slots. Correct + misses must equal conditional. Accuracy = 100 × correct / conditional. Use N/A for zero denominator. CPI = cycles / retired ISA instructions. Count a two-word instruction or SWAP once, exclude bubbles and squashes. If reliable retirement is unavailable, report N/A and keep cycle counts. Aggregate using totals. Compare cycles only for identical workloads and equivalent stimulus. Report regressions honestly, including loops where dynamic loses.

