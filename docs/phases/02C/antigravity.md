# Antigravity | Program verification and demo

Own verification/integration/cpu/, verification/programs/phase2c/, scripts/cpu/, experiments/system_checks/ and docs/reports/02C-verification.md. Do not edit production RTL, the assembler, core runner, common packages or shared contracts.

## A1. Start without waiting

If rtl/top/processor.vhd is absent, extract the exact interface.md block to build/processor.vhd and compile that file only. Record its hash. When Claude's top is available, rerun on the real source. Final committed workflow must require the real top and fail clearly when absent. Give the reviewer a temporary source override outside Git if needed.

## A2. One program path

Provide one Python standard-library command for the suite and another for a named .asm or .mem, including paths containing spaces. Document exact commands and exit codes. Use the repository assembler, existing mem_image_pkg.read_image, actual cpu_system and one unified_ram. Generate images under build/. Reject malformed images, assembly errors and missing inputs before claiming success. No embedded copy of CPU logic.

Keep a small editable manifest mapping program name to assembly source, cycle bound, timed IN/HW/reset stimuli, expected events and terminal checks. Separate expected results from stimulus. Add new cases without editing the bench. A user file without expected events runs in observation mode. Clearly distinguish observed, passed, failed and timed out. Support a bounded demo of non-halting programs without turning a timeout into a pass.

## A3. Check the architecture

Implement verification.md. Use independent expected event lists for directed tests and a small independent model or precomputed vectors for mixed programs. Check actual WB writes, OUT strobes and held port, memory writes, redirects, flags, SP and halt. Do not compare uninitialized registers. Log the first differing cycle, PC context, expected/actual, seed and a compact preceding trace. Check for missing and extra effects, including a second identical OUT. Use a finite bound on both clocks and simulator runtime.

Register a small deterministic tb_cpu_* set under verification/integration/cpu/tests.tcl via runner::test. Respect runner working directories and generate required fixtures from a clean checkout. Ensure list and all work without a prior manual command. Run the extended suite separately if needed. Never let controller process exit status override an assertion failure. Verify at least one bad expected value and one hidden extra write cause nonzero exits. Restore clean cases and rerun.

## A4. Clean course wave

Provide a .do launcher and waveform file. Add exactly R0–R7, PC, SP, Flags, CLK, Reset, Interrupt, IN.port and OUT.port. Use actual RF storage and held OUT. Show hex buses, binary flags and a useful time window after preload. Verify every path resolves in ModelSim, plus a batch check for missing signals. Keep diagnostic views separate. No synthesized debug registers. Report actual ModelSim version and any visibility settings.

## A5. Handoff

Report coverage by mnemonic, case, hazard and observed event. Document forwarding, stalls vs fetch gaps, branch squash, stack, interrupt, memory ownership and the exact tests proving each. Include an example of loading a TA program, a waveform capture or reproduction steps, remaining policy risks and first failing trace for each injected fault. Support an explicit simulation source override for the ALU candidates in optimization.md. Default to production. Compile exactly one execute_alu and log the path. Run identical programs on both DSP variants and logic, compare checked event sequences and cycle counts. No independent Quartus fit needed. If available, use 25.1 only as a compatibility check after verification.

Suggested title for approval: Add self-checking processor programs and the ModelSim demo
