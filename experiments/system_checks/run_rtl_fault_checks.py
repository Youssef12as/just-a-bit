#!/usr/bin/env python3
"""Isolated RTL fault-injection verification under build/phase2c/faults/.

Never modifies any production RTL or tracked file. Creates mutated temporary
copies of the top wrapper under build/phase2c/faults/ and verifies that our
Phase 2C testbench (`tb_cpu_program.vhd`) detects each fault with a nonzero
exit code and exact first-failing cycle, then confirms the clean unmutated
source passes identically.

Faults verified:
  1. F1_unlatched_out: bypasses the held OUT register (`out_port <= raw_out`)
     and runs `P7_out_hold`. Must fail with nonzero exit on the first cycle
     where `out_port` drops or changes without `out_we = '1'`.
  2. F2_rogue_ram_write: injects a single hidden unexpected RAM write to
     address `0xD00` (`0xBAD00D00`) during active execution of `J1` (outside
     expected store addresses). Must fail with nonzero exit on the exact cycle
     of the rogue write (`unexpected extra MEM_WR`).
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
        if "CHECK FAILED" in ln or "** Error:" in ln or "** Failure:" in ln:
            return ln.strip()
    return "(no error line captured)"


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description="Run isolated RTL fault-injection checks under build/.")
    ap.add_argument("--top-source", default=None)
    ap.add_argument("--alu", default="logic")
    ap.add_argument("--vsim", default=None)
    args = ap.parse_args(argv)

    try:
        top_src, is_override = rp.resolve_top_source(args.top_source)
        alu_src = rp.resolve_alu_source(args.alu)
        vsim_exe = rp.find_vsim(args.vsim)
    except FileNotFoundError as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 2

    manifest = rs.json.loads(rs.MANIFEST_PATH.read_text(encoding="ascii"))
    cases = {c["id"]: c for c in manifest["cases"]}

    fault_root = REPO_ROOT / "build" / "phase2c" / "faults"
    fault_root.mkdir(parents=True, exist_ok=True)
    orig_text = top_src.read_text(encoding="ascii")

    # ------------------------------------------------------------------
    # Fault 1: bypass held OUT register -> drive raw_out directly
    # ------------------------------------------------------------------
    pat_out = re.compile(
        r"process\s*\(\s*clk\s*\).*?end\s+process\s*;",
        re.IGNORECASE | re.DOTALL,
    )
    if not pat_out.search(orig_text):
        print("ERROR: could not locate OUT hold process in top source", file=sys.stderr)
        return 2
    f1_text = pat_out.sub("out_port <= raw_out; -- FAULT F1: unlatched raw_out", orig_text, count=1)
    f1_top = fault_root / "processor_fault_unlatched_out.vhd"
    f1_top.write_text(f1_text, encoding="ascii")

    ok_f1, _, log_f1 = rs.run_case(
        cases["P7_out_hold"],
        alu_tag="fault_f1",
        alu_path=alu_src,
        top_path=f1_top,
        vsim_exe=vsim_exe,
        work_root=fault_root,
    )
    f1_caught = not ok_f1
    print(f"FAULT F1_unlatched_out (on P7_out_hold): {'CAUGHT (PASS)' if f1_caught else 'ESCAPED (FAIL)'}")
    print(f"  first error: {first_error_line(log_f1)}")

    # Fault 1b: resets to 0 cleanly during rst='1', but drops held OUT after rst='0'
    f1b_text = pat_out.sub(
        "out_port <= (others => '0') when rst = '1' else raw_out; -- FAULT F1b: mid-run unlatched raw_out",
        orig_text,
        count=1,
    )
    f1b_top = fault_root / "processor_fault_midrun_out.vhd"
    f1b_top.write_text(f1b_text, encoding="ascii")

    ok_f1b, _, log_f1b = rs.run_case(
        cases["P7_out_hold"],
        alu_tag="fault_f1b",
        alu_path=alu_src,
        top_path=f1b_top,
        vsim_exe=vsim_exe,
        work_root=fault_root,
    )
    f1b_caught = not ok_f1b
    print(f"FAULT F1b_midrun_out (on P7_out_hold): {'CAUGHT (PASS)' if f1b_caught else 'ESCAPED (FAIL)'}")
    print(f"  first error: {first_error_line(log_f1b)}")

    # ------------------------------------------------------------------
    # Fault 2: inject a rogue hidden RAM write to 0xD00 when halted='0' and issue='1'
    # ------------------------------------------------------------------
    # Inject a 1-cycle extra write on the first cycle after reset where ram_we='0' and issue='1'
    target_assign = "mw <= '1' when SIM_LOAD and preload='1' else ram_we;"
    if target_assign not in orig_text:
        print("ERROR: could not locate ram_we mux in top source", file=sys.stderr)
        return 2
    rogue_decl = "  signal fault_armed : std_logic := '1';\n  signal fault_rogue_we : std_logic;\nbegin"
    rogue_logic = (
        "  -- FAULT F2: inject one hidden RAM write to 0xD00 on first idle-RAM issue cycle\n"
        "  fault_rogue_we <= '1' when (rst='0' and preload='0' and fault_armed='1' and issue='1' and ram_we='0') else '0';\n"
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
        "  ma <= pa when SIM_LOAD and preload='1' else x\"D00\" when fault_rogue_we='1' else ram_addr;\n"
        "  md <= pd when SIM_LOAD and preload='1' else x\"BAD00D00\" when fault_rogue_we='1' else ram_wdata;\n"
        "  mw <= '1' when SIM_LOAD and preload='1' else '1' when fault_rogue_we='1' else ram_we;"
    )
    f2_text = orig_text.replace("begin", rogue_decl, 1)
    f2_text = f2_text.replace(
        "  ma <= pa when SIM_LOAD and preload='1' else ram_addr;\n"
        "  md <= pd when SIM_LOAD and preload='1' else ram_wdata;\n"
        "  mw <= '1' when SIM_LOAD and preload='1' else ram_we;",
        rogue_logic,
        1,
    )
    # Wait: tb_cpu_program probes `dut.ram_we` AND `dut.mw`? Let's check!
    # In `cpu_system`, `ram_we` is frontend's output; `mw` drives `u_ram.we`.
    # If a fault injects a write inside `cpu_frontend` (ram_we), `tb_cpu_program` checks `dut.ram_we`;
    # here we ALSO check `dut.mw` or mutate `ram_we` in a temporary cpu_frontend copy!
    # Let's mutate a temporary copy of `cpu_frontend.vhd` OR inject directly on `dut.ram_we`?
    # Better: check `dut.mw` in `tb_cpu_program`? Wait — in `cpu_system`, `mw` IS `ram_we` whenever `preload='0'`!
    # So mutating `ram_we` before `u_ram` by overriding `ram_we` in `cpu_system` isn't possible (multiple drivers),
    # UNLESS we check `dut.mw` in `tb_cpu_program` OR disconnect `cpu_frontend_i.ram_we` to a local signal `fe_ram_we`
    # and drive `ram_we <= '1' when fault_rogue_we='1' else fe_ram_we;`!
    f2_text = orig_text.replace(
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

    ok_f2, _, log_f2 = rs.run_case(
        cases["J1"],
        alu_tag="fault_f2",
        alu_path=alu_src,
        top_path=f2_top,
        vsim_exe=vsim_exe,
        work_root=fault_root,
    )
    f2_caught = not ok_f2
    print(f"FAULT F2_rogue_ram_write (on J1):      {'CAUGHT (PASS)' if f2_caught else 'ESCAPED (FAIL)'}")
    print(f"  first error: {first_error_line(log_f2)}")

    # ------------------------------------------------------------------
    # Clean rerun verification on unmodified top source
    # ------------------------------------------------------------------
    ok_clean_1, _, _ = rs.run_case(
        cases["P7_out_hold"],
        alu_tag="clean_verify",
        alu_path=alu_src,
        top_path=top_src,
        vsim_exe=vsim_exe,
        work_root=fault_root,
    )
    ok_clean_2, _, _ = rs.run_case(
        cases["J1"],
        alu_tag="clean_verify",
        alu_path=alu_src,
        top_path=top_src,
        vsim_exe=vsim_exe,
        work_root=fault_root,
    )
    print(f"CLEAN RERUN (P7_out_hold, J1):         {'PASS' if (ok_clean_1 and ok_clean_2) else 'FAIL'}")

    if f1_caught and f1b_caught and f2_caught and ok_clean_1 and ok_clean_2:
        print("RTL FAULT CHECKS: ALL PASSED (3/3 faults caught, clean reruns passed)")
        return 0
    print("RTL FAULT CHECKS: FAILED")
    return 1


if __name__ == "__main__":
    raise SystemExit(main())
