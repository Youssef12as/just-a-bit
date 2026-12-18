# Final Submission & Evaluation Requirements Checklist

Extracted from `Architecture_Project_F26.pdf` and audited against the current repository contents.

## 1. Required Submission Files & Folders
- [x] **VHDL Component Files:** Present across `rtl/common/`, `rtl/decode/`, `rtl/execute/`, `rtl/fetch/`, `rtl/hazards/`, `rtl/memory/`, and `rtl/pipeline/` (PDF p. 3).
- [x] **Top-Level Integration File:** `rtl/top/processor.vhd` (PDF p. 3).
- [x] **Simulation Testbench:** `verification/integration/cpu/tb_cpu_program.vhd`, `tb_cpu_processor_direct.vhd`, plus runners in `scripts/cpu/run_program.py` and `run_suite.py` (PDF p. 3).
- [x] **ModelSim `.do` File:** `scripts/cpu/wave_course.do`, `demo_wave.do`, `wave_debug.do`, and `wave_predict.do` (PDF pp. 3–4, 5).
- [x] **Assembler Code:** `assembler/assembler.py`, `assembler/__main__.py`, and unit tests in `assembler/tests/test_assembler.py` (PDF p. 4).
- [ ] **Memory / RAM Files:** *Not found in zip* — export/save generated `.mem`/`.mif` RAM files if required for direct submission (PDF pp. 4, 5).
- [ ] **Final Report (Softcopy):** *Not yet compiled into a single final report (PDF/DOCX)* for Google Classroom, though source material exists in `docs/reports/` and `docs/decisions/architecture_updates.md` (PDF p. 5).
- [ ] **Quartus Project & Programming File:** `quartus/static/build.py` and `sources.txt` exist, but no compiled Quartus project (`.qpf`/`.qsf`) or programming file (`.sof`) is included in the zip (PDF p. 4).

## 2. Required Report Sections
- [x] **Design Changes After Phase 1:** Documented in `docs/decisions/architecture_updates.md` and `docs/reports/02D-final-core.md` *(needs to be compiled into the final report)* (PDF pp. 4, 5).
- [x] **Pipeline Hazards & Solutions:** Documented in `docs/architecture/03_hazards_forwarding_and_branch.md` and `docs/reports/02C-system.md` *(needs to be compiled into the final report)* (PDF p. 4).
- [ ] **Quartus Flow Summary Screenshots:** *No image files (`.png`/`.jpg`) found in the repo* (PDF p. 4).

## 3. Required Screenshots
- [ ] **Static-Prediction Flow Summary:** Capture Quartus `Compilation Report → Flow Summary` for the static-prediction build (PDF p. 4).
- [ ] **Final Version Flow Summary (if different):** Capture Quartus `Compilation Report → Flow Summary` for the dynamic-prediction build (PDF p. 4).
- [ ] **Visible Metrics:** Verify `Logic utilization (in ALMs)`, `Total registers`, and non-zero `Total block memory bits` are clearly visible in the screenshots (PDF p. 4).

## 4. Required ModelSim Waveform Signals
Waveform scripts exist (`scripts/cpu/wave_course.do`, `demo_wave.do`, `check_wave_paths.tcl`). Verify visually in ModelSim that the demo `.do` file displays **only** these main signals (PDF p. 4):
- [x] `R0` – `R7` (scripted; verify clean display) (PDF p. 4)
- [x] `PC` (scripted; verify clean display) (PDF p. 4)
- [x] `SP` (scripted; verify clean display) (PDF p. 4)
- [x] `Flags` (`CCR`: Z, N, C) (scripted; verify clean display) (PDF p. 4)
- [x] `CLK` (scripted; verify clean display) (PDF p. 4)
- [x] `Reset` (`RESET.IN`) (scripted; verify clean display) (PDF p. 4)
- [x] `Interrupt` (`INTR.IN`) (scripted; verify clean display) (PDF p. 4)
- [x] `IN.port` (scripted; verify clean display) (PDF p. 4)
- [x] `Out.port` (scripted; verify clean display) (PDF p. 4)

## 5. Quartus Version & FPGA Device
Build scripts (`quartus/static/build.py`) and fit logs (`experiments/release/fits.csv`) exist; confirm the final submission build uses:
- [ ] **Tool Version:** Quartus Prime Lite Edition **16.1** (`16.1.0.196`) (PDF p. 4).
- [ ] **Device Support:** Cyclone V device support installed (PDF p. 4).
- [ ] **Target FPGA:** `5CSEMA5F31C6` (DE1-SoC) (PDF p. 4).
- [ ] **Compiler Settings:** Default compiler settings (PDF p. 4).

## 6. Compilation, Testing & Ranking Requirements
- [ ] **Full Compilation & Programming File:** Run full compilation targeting `5CSEMA5F31C6` and verify programming file generation (PDF p. 4).
- [x] **On-Chip RAM (M10K):** `rtl/memory/unified_ram.vhd` implemented *(confirm non-zero `Total block memory bits` in the final Flow Summary screenshot)* (PDF p. 4).
- [x] **Reset Boot Behavior (`PC = M[0]`):** Verified across internal test programs (`verification/programs/arithmetic.asm`, `phase2c/`, `phase2d/`) (PDF p. 4).
- [ ] **Pass All TA Test Programs:** Pending live testing with TA test programs (PDF p. 4).
- [ ] **Ranking Submission:** Static-prediction build ready for ALM / Total Registers ranking (PDF p. 4).
- [ ] **Demo Schedule:** Live demo during the Week 13 regular lab session (PDF p. 5).

## 7. Bonus Requirements (2 Marks)
- [x] **2-Bit Dynamic Branch Prediction:** Implemented in `rtl/fetch/branch_predictor.vhd` with unit tests (`tb_fe_branch_predictor.vhd`) and integration tests (`verification/programs/phase2d/d04`–`d07`) (PDF p. 4).
- [x] **Disable Toggle for Ranking:** Static vs. dynamic build profiles present (`quartus/static/`, `experiments/release/compare_profiles.py`) *(confirm toggle is a VHDL generic/constant in `processor.vhd`)* (PDF p. 4).
- [ ] **Dual-Version Verification (TA Programs):** Internal suites (`experiments/release/programs.csv`) exist; both versions must pass all TA test programs at demo (PDF p. 4).

## 8. Explicit Restrictions & Pre-Demo Checks
- [ ] **Working Processor Mandatory:** Confirm full end-to-end execution before submission (PDF p. 4).
- [ ] **No Unnecessary Latching:** Check Quartus compilation warnings for any inferred latches (PDF pp. 4, 5).
- [ ] **Clean Waveforms Only:** Confirm `wave_course.do` / `demo_wave.do` shows *only* the main signals (PDF p. 4).
- [ ] **Disclose Missing/Buggy Instructions:** Prepare a note for the TA if any instruction has known issues (PDF p. 4).
- [ ] **No Floating Inputs:** Confirm testbenches/do-files force all inputs to `'0'` or `'1'` (no `'U'`) and assert reset at startup (PDF p. 5).
- [ ] **Balanced Team Contribution:** Ensure all team members can explain their parts for individual grading (PDF pp. 4, 5).


---

## 10. Verbal Instructions & Section / TA Announcements
- [ ] **LDM Immediate Extension (`0xFFFF`):** _TBD — confirm sign-extension vs. zero-extension with TA._
- [ ] **SHR Carry Flag & Shift Counts (`0`, `≥ 32`):** _TBD — confirm with TA._
- [ ] **SUB / CMP Carry Convention (Borrow vs. No-Borrow):** _TBD — confirm with TA._
- [ ] **Nested Interrupts:** _TBD — confirm whether nested interrupts before `RTI` are tested._
- [ ] **Assembly Test File Format:** _TBD — confirm `.org`, hex prefix, comments, and label syntax from TA sample._
- [ ] **Other Announcements:** _None recorded yet._
```[cite: 10, 12, 13, 14, 15]

### Summary of What's Still Missing for Final Submission
1. **Final Report (PDF/DOCX)** combining `docs/decisions/architecture_updates.md`, hazard explanations, and screenshots for Google Classroom.
2. **Quartus Flow Summary screenshots** (static build + dynamic build) showing ALMs, total registers, and non-zero M10K block memory bits.
3. **Quartus compiled project / programming file** (`.qpf`/`.qsf`/`.sof`) verified on Quartus Prime Lite 16.1 (`16.1.0.196`) with default settings targeting `5CSEMA5F31C6`.
4. **Exported RAM/memory files** (if your TA expects pre-assembled `.mem`/`.mif` files in the submission folder).
5. **TA verbal clarifications** (Section 10) and live **Week 13 demo**.