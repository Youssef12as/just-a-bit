# CPU Architecture | Phase 2 Baseline

Team workspace for the six-stage VHDL processor. The baseline starts with the architecture specification and the directory layout for implementation, verification, and FPGA builds.

## Architecture reference

| Document | What it covers |
| --- | --- |
| [00 · Locked decisions](docs/architecture/00_decisions_and_spec_lock.md) | Architecture, widths, and shared signal names |
| [01 · ISA and control unit](docs/architecture/01_isa_and_control_unit.md) | Opcodes, instruction formats, and control tables |
| [02 · Datapath and pipeline registers](docs/architecture/02_datapath_and_pipeline_registers.md) | Datapath blocks and pipeline register layouts |
| [03 · Hazards, forwarding, and branches](docs/architecture/03_hazards_forwarding_and_branch.md) | Dependency checks, stalls, flushes, and prediction |
| [04 · Memory and interrupts](docs/architecture/04_memory_arbiter_and_interrupts.md) | RAM ownership, stack operations, and interrupt sequencing |
| [05 · Verification and ALM measurement](docs/architecture/05_verification_and_alm.md) | Acceptance tests and Quartus reporting |

Use the course handout `Architecture_Project_F26.pdf` alongside these notes. The ranking target is the Cyclone V `5CSEMA5F31C6` in Quartus Prime Lite 16.1, with the dynamic predictor disabled.

## Repository layout

| Directory | Planned contents |
| --- | --- |
| `rtl/common/` | Shared types, constants, opcode definitions, and control records |
| `rtl/fetch/`, `rtl/decode/`, `rtl/execute/` | PC and fetch control, instruction decode, register file, ALU, and execution units |
| `rtl/hazards/`, `rtl/memory/` | Forwarding, hazard handling, RAM arbitration, stack, and interrupt logic |
| `rtl/pipeline/`, `rtl/top/` | Stage registers and the integrated processor |
| `verification/unit/`, `verification/integration/` | Self-checking component and processor testbenches |
| `verification/programs/` | Test programs, memory images, and expected results |
| `assembler/`, `scripts/`, `quartus/` | Assembler, shared launch scripts, and versioned FPGA project settings |
| `experiments/` | Source for standalone ALM comparisons |

## Submission packages

`CPU-Optimized.zip` and `CPU-DSP-Only.zip` are built and validated from one revision by the scripts in
[scripts/release/](scripts/release/README.md). The release report is
[docs/reports/011-release.md](docs/reports/011-release.md). The ZIP files are build outputs and are not
kept in Git.

## First implementation milestone

Confirm the shared interfaces and cycle timing, then connect enough of the datapath to run `IN R1 → ADD R2, R1, R1 → OUT R2 → HLT`. With input 5, the expected output is 10. The initial version can space the instructions with NOPs, then use the consecutive sequence to exercise forwarding.

For component changes, submit the RTL and its self-checking cases together. For interface changes, update the relevant architecture notes in the same pull request. Keep generated compiler and simulator output in `build/`.
