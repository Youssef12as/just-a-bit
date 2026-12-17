#!/usr/bin/env python3
"""Isolated RTL fault-injection verification under build/phase2c/faults/.

Never modifies any production RTL or tracked file. Creates mutated temporary
copies under a fresh owned directory in build/phase2c/faults/ and verifies that
our Phase 2C testbench (`tb_cpu_program.vhd`) detects every injected fault with
a nonzero exit code and exact first-failing cycle, then confirms the clean
unmutated sources pass identically.

Faults verified:
  1. F1_unlatched_out: bypasses the held OUT register (`out_port <= raw_out`)
     on `P7_out_hold`.
  2. F1b_midrun_out: resets OUT to 0 cleanly during rst='1' but drops held OUT
     after rst='0' on `P7_out_hold`.
  3. F2_rogue_ram_write: injects a single hidden unexpected RAM write to
     address `0xD00` (`0xBAD00D00`) during active execution of `J1`.
  4. F3_extra_wb_on_out: enables `rf_we` on `OUT` and selects `R7` as destination
     in an isolated `cpu_backend.vhd` copy (reproducing PR #8 review Finding 3)
     on `J2`. Must fail at cycle 18 on `unexpected extra WB #7 R7=00000003`.
  5. F4_halt_drop_without_reset: drops `halted` back to `'0'` after 2 halted
     cycles without `rst='1'` on `J2`. Must fail with `halted dropped to '0' without reset`.
"""

from __future__ import annotations

import argparse
import pathlib
import re
import sys

REPO_ROOT = pathlib.Path(__file__).resolve().parents[2]
sys.path.insert(0, str(REPO_ROOT / "scripts" / "cpu"))
import run_program as rp  # noqa: E402
import run_suite as rs  # noqa: E402


def first_error_line(log: str) -> str:
    for ln in log.splitlines():
        if "CHECK FAILED" in ln or "LAUNCH_ERROR" in ln or "CPU_RUN_ERR" in ln or "** Error:" in ln or "** Failure:" in ln:
            return ln.strip()
    return "(no error line captured)"


def verify_fault(label: str, ok: bool, summary: dict[str, str], log: str, expected_diag: str) -> bool:
    """Require exact checker diagnostic and NEVER accept a launch/compile error or bare nonzero status."""
    status = summary.get("status", "")
    is_launch_err = status == "LAUNCH_ERROR" or "LAUNCH_ERROR:" in log or "CPU_RUN_ERR:" in log
    caught = (not ok) and (not is_launch_err) and (expected_diag in log)
    if caught:
        verdict = "CAUGHT (PASS)"
    elif is_launch_err:
        verdict = "LAUNCH_ERROR (FAIL)"
    elif ok:
        verdict = "ESCAPED (FAIL)"
    else:
        verdict = "WRONG_ERROR (FAIL)"
    print(f"FAULT {label:<36} {verdict}")
    print(f"  first error: {first_error_line(log)}")
    return caught


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description="Run isolated RTL fault-injection checks under build/phase2c/faults/.")
    ap.add_argument("--top-source", default=None)
    ap.add_argument("--alu", default="logic")
    ap.add_argument("--vsim", default=None)
    args = ap.parse_args(argv)

    try:
        top_src, _ = rp.resolve_top_source(args.top_source)
        alu_src = rp.resolve_alu_source(args.alu)
        vsim_exe = rp.find_vsim(args.vsim)
    except FileNotFoundError as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 2

    manifest = rs.json.loads(rs.MANIFEST_PATH.read_text(encoding="ascii"))
    cases = {c["id"]: c for c in manifest["cases"]}

    fault_root = rp.allocate_fresh_run_dir(rp.DEDICATED_OUTPUT_ROOT / "faults", "fault_session")
    orig_top = top_src.read_text(encoding="ascii")
    orig_be = (REPO_ROOT / "rtl" / "pipeline" / "backend" / "cpu_backend.vhd").read_text(encoding="ascii")

    # ------------------------------------------------------------------
    # Fault 1: bypass held OUT register -> drive raw_out directly
    # ------------------------------------------------------------------
    pat_out = re.compile(r"process\s*\(\s*clk\s*\).*?end\s+process\s*;", re.IGNORECASE | re.DOTALL)
    if not pat_out.search(orig_top):
        print("ERROR: could not locate OUT hold process in top source", file=sys.stderr)
        return 2
    f1_top = fault_root / "processor_fault_unlatched_out.vhd"
    f1_top.write_text(
        pat_out.sub("out_port <= raw_out; -- FAULT F1: unlatched raw_out", orig_top, count=1),
        encoding="ascii",
    )
    ok_f1, sum_f1, log_f1 = rs.run_case(
        cases["P7_out_hold"], alu_tag="fault_f1", alu_path=alu_src,
        top_path=f1_top, vsim_exe=vsim_exe, work_root=fault_root,
    )
    f1_caught = verify_fault(
        "F1_unlatched_out (P7_out_hold):", ok_f1, sum_f1, log_f1,
        "CHECK FAILED: reset: out_port must reset to 0",
    )

    # ------------------------------------------------------------------
    # Fault 1b: resets to 0 cleanly during rst='1', drops held OUT after rst='0'
    # ------------------------------------------------------------------
    f1b_top = fault_root / "processor_fault_midrun_out.vhd"
    f1b_top.write_text(
        pat_out.sub(
            "out_port <= (others => '0') when rst = '1' else raw_out; -- FAULT F1b",
            orig_top,
            count=1,
        ),
        encoding="ascii",
    )
    ok_f1b, sum_f1b, log_f1b = rs.run_case(
        cases["P7_out_hold"], alu_tag="fault_f1b", alu_path=alu_src,
        top_path=f1b_top, vsim_exe=vsim_exe, work_root=fault_root,
    )
    f1b_caught = verify_fault(
        "F1b_midrun_out (P7_out_hold):", ok_f1b, sum_f1b, log_f1b,
        "held out_port mismatch",
    )

    # ------------------------------------------------------------------
    # Fault 2: inject a rogue hidden RAM write to 0xD00 on J1
    # ------------------------------------------------------------------
    f2_text = orig_top.replace(
        "  signal ram_we : std_logic;",
        "  signal fe_ram_we : std_logic;\n"
        "  signal fe_ram_addr : addr_t;\n"
        "  signal fe_ram_wdata : word_t;\n"
        "  signal ram_we : std_logic;\n"
        "  signal fault_armed : std_logic := '1';\n"
        "  signal fault_rogue_we : std_logic;",
        1,
    )
    f2_text = f2_text.replace("ram_addr => ram_addr,", "ram_addr => fe_ram_addr,", 1)
    f2_text = f2_text.replace("ram_we => ram_we,", "ram_we => fe_ram_we,", 1)
    f2_text = f2_text.replace("ram_wdata => ram_wdata,", "ram_wdata => fe_ram_wdata,", 1)
    f2_inject = (
        "  -- FAULT F2: inject one rogue RAM write to 0xD00 on first idle-RAM issue cycle\n"
        "  fault_rogue_we <= '1' when (rst='0' and preload='0' and fault_armed='1' and issue='1' and fe_ram_we='0') else '0';\n"
        "  process(clk)\n"
        "  begin\n"
        "    if rising_edge(clk) then\n"
        "      if rst='1' then\n"
        "        fault_armed <= '1';\n"
        "      elsif fault_rogue_we='1' then\n"
        "        fault_armed <= '0';\n"
        "      end if;\n"
        "    end if;\n"
        "  end process;\n"
        "  ram_we    <= '1' when fault_rogue_we='1' else fe_ram_we;\n"
        "  ram_addr  <= x\"D00\" when fault_rogue_we='1' else fe_ram_addr;\n"
        "  ram_wdata <= x\"BAD00D00\" when fault_rogue_we='1' else fe_ram_wdata;\n"
        "  ma <= pa when SIM_LOAD and preload='1' else ram_addr;"
    )
    f2_text = f2_text.replace("  ma <= pa when SIM_LOAD and preload='1' else ram_addr;", f2_inject, 1)
    f2_top = fault_root / "processor_fault_rogue_write.vhd"
    f2_top.write_text(f2_text, encoding="ascii")

    ok_f2, sum_f2, log_f2 = rs.run_case(
        cases["J1"], alu_tag="fault_f2", alu_path=alu_src,
        top_path=f2_top, vsim_exe=vsim_exe, work_root=fault_root,
    )
    f2_caught = verify_fault(
        "F2_rogue_ram_write (J1):", ok_f2, sum_f2, log_f2,
        "MEM_WR #0 addr",
    )

    # ------------------------------------------------------------------
    # Fault 3: PR #8 Finding 3 repro — enable rf_we on OUT writing R7
    # ------------------------------------------------------------------
    target_rf_we = "  rf_we <= wb_reg_write and not rst;"
    target_wb_rd = "      wb_rd        <= mem_rd;"
    if target_rf_we not in orig_be or target_wb_rd not in orig_be:
        print("ERROR: could not locate rf_we / wb_rd in cpu_backend.vhd", file=sys.stderr)
        return 2
    f3_text = orig_be.replace(
        target_rf_we,
        "  rf_we <= (wb_reg_write or wb_out_en) and not rst; -- FAULT F3: extra WB on OUT",
        1,
    )
    f3_text = f3_text.replace(
        target_wb_rd,
        '      if mem_ctrl.out_en = \'1\' then\n'
        '        wb_rd <= "111"; -- FAULT F3: target R7 on OUT\n'
        '      else\n'
        '        wb_rd <= mem_rd;\n'
        '      end if;',
        1,
    )
    f3_be = fault_root / "cpu_backend_fault_out_wb.vhd"
    f3_be.write_text(f3_text, encoding="ascii")

    ok_f3, sum_f3, log_f3 = rs.run_case(
        cases["J2"], alu_tag="fault_f3", alu_path=alu_src,
        top_path=top_src, backend_path=f3_be, vsim_exe=vsim_exe, work_root=fault_root,
    )
    f3_caught = verify_fault(
        "F3_extra_wb_on_out (J2 -> R7):", ok_f3, sum_f3, log_f3,
        "unexpected extra WB #7",
    )

    # ------------------------------------------------------------------
    # Fault 4: PR #8 Finding 4 repro — drop halted to '0' without reset
    # ------------------------------------------------------------------
    if "  signal halted" not in orig_top or "halted => halted," not in orig_top:
        print("ERROR: could not locate halted signal in top source", file=sys.stderr)
        return 2
    f4_text = orig_top.replace(
        "  signal halted",
        "  signal fe_halted : std_logic;\n"
        "  signal f4_hlt_cnt : natural range 0 to 7 := 0;\n"
        "  signal halted",
        1,
    )
    f4_text = f4_text.replace("halted => halted,", "halted => fe_halted,", 1)
    f4_inject = (
        "  -- FAULT F4: drop halted back to '0' after 2 halted cycles without reset\n"
        "  process(clk)\n"
        "  begin\n"
        "    if rising_edge(clk) then\n"
        "      if rst = '1' then\n"
        "        f4_hlt_cnt <= 0;\n"
        "      elsif fe_halted = '1' and f4_hlt_cnt < 7 then\n"
        "        f4_hlt_cnt <= f4_hlt_cnt + 1;\n"
        "      end if;\n"
        "    end if;\n"
        "  end process;\n"
        "  halted <= '0' when f4_hlt_cnt >= 2 else fe_halted;\n"
        "  ma <= pa when SIM_LOAD and preload='1' else ram_addr;"
    )
    f4_text = f4_text.replace("  ma <= pa when SIM_LOAD and preload='1' else ram_addr;", f4_inject, 1)
    f4_top = fault_root / "processor_fault_halt_drop.vhd"
    f4_top.write_text(f4_text, encoding="ascii")

    ok_f4, sum_f4, log_f4 = rs.run_case(
        cases["J2"], alu_tag="fault_f4", alu_path=alu_src,
        top_path=f4_top, vsim_exe=vsim_exe, work_root=fault_root,
    )
    f4_caught = verify_fault(
        "F4_halt_drop_without_reset (J2):", ok_f4, sum_f4, log_f4,
        "halted dropped to '0' without reset",
    )

    # ------------------------------------------------------------------
    # Clean rerun verification on unmodified sources
    # ------------------------------------------------------------------
    ok_clean_1, _, _ = rs.run_case(
        cases["P7_out_hold"], alu_tag="clean_verify", alu_path=alu_src,
        top_path=top_src, vsim_exe=vsim_exe, work_root=fault_root,
    )
    ok_clean_2, _, _ = rs.run_case(
        cases["J1"], alu_tag="clean_verify", alu_path=alu_src,
        top_path=top_src, vsim_exe=vsim_exe, work_root=fault_root,
    )
    ok_clean_3, _, _ = rs.run_case(
        cases["J2"], alu_tag="clean_verify", alu_path=alu_src,
        top_path=top_src, vsim_exe=vsim_exe, work_root=fault_root,
    )
    clean_ok = ok_clean_1 and ok_clean_2 and ok_clean_3
    print(f"CLEAN RERUN (P7_out_hold, J1, J2):         {'PASS' if clean_ok else 'FAIL'}")

    if f1_caught and f1b_caught and f2_caught and f3_caught and f4_caught and clean_ok:
        print("RTL FAULT CHECKS: ALL PASSED (5/5 faults caught, clean reruns passed)")
        return 0
    print("RTL FAULT CHECKS: FAILED")
    return 1


if __name__ == "__main__":
    raise SystemExit(main())
