"""The audit must never count a mutant as caught without evidence of a functional mismatch.

    python -m unittest discover -s experiments/release

Needs neither ModelSim nor Quartus. The detector outputs below follow the
formats printed by scripts/cpu/run_suite.py and scripts/cpu/fuzz.py.
"""
import pathlib
import sys
import tempfile
import unittest
from unittest import mock

import mutants as M

PY = sys.executable
CASES = M.ALL_CASES
RUNS = M.FUZZ_RUNS
MISMATCH = "# ** Error: CHECK FAILED: cpu_{} cyc=53 WB #17 mismatch: got R5=FFFFFFFF, expected R5=00000000"
ASSERTION = "# ** Error: cpu_backend: live instruction in EX2 behind a return in MEM"


def suite_out(failed=(), diags=None, result=None, cases=CASES, summary=True):
    """Output of run_suite.py: diags maps a failed case to its DIAG lines (stderr comes first)."""
    if diags is None:
        diags = {c: [MISMATCH.format(c)] for c in failed}
    lines = [f"    DIAG [{c}]: {d}" for c, ds in diags.items() for d in ds]
    lines += ["TOP SOURCE: x", "=" * 76, "VARIANT: optimized_dynamic  profile=optimized predictor=dynamic", "=" * 76]
    lines += [f"  {c:<20} {'FAIL' if c in failed else 'PASS'} | cyc=39   iss=7" for c in cases]
    if summary:
        n = len(cases) - len(failed)
        lines.append(f"SUITE SUMMARY [optimized_dynamic]: {n}/{len(cases)} passed"
                     + (f" (FAILED: {', '.join(failed)})" if failed else ""))
    if result is None:
        result = "FAIL" if failed else "PASS"
    if result:
        lines += ["=" * 76, f"OVERALL RESULT: {result}"]
    return "\n".join(lines) + "\n"


def fuzz_out(failed=(), diags=None, tool_error=(), runs=RUNS, result=True):
    """Output of fuzz.py: diags maps a failed "<seed> <mode>" run to the lines printed under it."""
    if diags is None:
        diags = {k: [MISMATCH.format("fuzz_" + k.split()[0]), "CPU_RUN_FAIL: status=break"] for k in failed}
    lines = ["SESSION   : x", "REVISION  : x", "BUILD     : profile=optimized predictor=dynamic blocks=60"]
    for k in runs:
        seed, mode = k.split()
        status = "FAIL" if k in failed else ("TOOL_ERROR" if k in tool_error else "PASS")
        lines.append(f"  seed {seed:<5} {mode:<8} {status:<10} steps=449   cyc=?")
        if k in failed or k in tool_error:
            lines += ["    " + d for d in diags.get(k, [])]
    lines.append("FEATURES  : call=14")
    bad = [k for k in runs if k in failed or k in tool_error]
    if result:
        lines.append(f"FUZZ RESULT: {'FAIL' if bad else 'PASS'} ({len(runs) - len(bad)}/{len(runs)} runs passed)")
        for k in bad:
            seed, mode = k.split()
            lines.append(f"  FAILED seed {seed} {mode}: {'FAIL' if k in failed else 'TOOL_ERROR'}")
    return "\n".join(lines) + "\n"


class UnrelatedExits(unittest.TestCase):
    """The PR #11 review case: a nonzero exit with no functional diagnostic."""

    def test_exit_2_without_diagnostic(self):
        for out in ("", "usage: run_suite.py [-h]\nrun_suite.py: error: unrecognized arguments\n"):
            self.assertEqual(M.classify_suite(2, out, CASES)[0], "ERROR")
            self.assertEqual(M.classify_fuzz(2, out, RUNS)[0], "ERROR")

    def test_unexpected_exit_with_a_mismatch_in_the_output(self):
        # Even a real-looking diagnostic does not turn an unexpected exit into a catch.
        for rc in (2, 3, 4, -9, 137):
            self.assertEqual(M.classify_suite(rc, suite_out(failed=["J1"]), CASES),
                             ("ERROR", f"unexpected exit code {rc}"))
            self.assertEqual(M.classify_fuzz(rc, fuzz_out(failed=["1 dynamic"]), RUNS),
                             ("ERROR", f"unexpected exit code {rc}"))

    def test_no_exit_status(self):
        self.assertEqual(M.classify_suite(None, suite_out(failed=["J1"]), CASES)[0], "ERROR")
        self.assertEqual(M.classify_fuzz(None, fuzz_out(failed=["1 dynamic"]), RUNS)[0], "ERROR")

    def test_exit_1_without_any_output(self):
        for out in ("", "Traceback (most recent call last):\n  File x\nKeyError: 'x'\n", "killed\n"):
            self.assertEqual(M.classify_suite(1, out, CASES)[0], "ERROR")
            self.assertEqual(M.classify_fuzz(1, out, RUNS)[0], "ERROR")


class SuiteEvidence(unittest.TestCase):
    def test_positive_controls(self):
        self.assertEqual(M.classify_suite(0, suite_out(), CASES), ("PASSED", f"{len(CASES)}/{len(CASES)} programs passed"))
        verdict, detail = M.classify_suite(1, suite_out(failed=["J1", "SORT8"]), CASES)
        self.assertEqual(verdict, "CAUGHT")
        self.assertIn("2 failed", detail)
        self.assertIn("J1: # ** Error: CHECK FAILED: cpu_J1", detail)

    def test_branch_check_and_rtl_assertion_are_evidence(self):
        diags = {"D04_hand": ["BRANCH CHECK FAILED: event 3: predicted 1, model 0"], "J3": [ASSERTION]}
        self.assertEqual(M.classify_suite(1, suite_out(failed=["D04_hand", "J3"], diags=diags), CASES)[0], "CAUGHT")
        diags = {"J3": ["# ** Error: CHECK FAILED: cpu_J3: TIMEOUT - processor did not halt within 400 cycles"]}
        self.assertEqual(M.classify_suite(1, suite_out(failed=["J3"], diags=diags), CASES)[0], "CAUGHT")

    def test_failed_program_without_diagnostic(self):
        out = suite_out(failed=["J1", "J2"], diags={"J1": [MISMATCH.format("J1")]})
        verdict, detail = M.classify_suite(1, out, CASES)
        self.assertEqual(verdict, "ERROR")
        self.assertIn("missing diagnostic: 1 of 2", detail)
        self.assertIn("J2", detail)
        no_diag = {"J1": ["no diagnostic (status=FAILED)"]}
        self.assertEqual(M.classify_suite(1, suite_out(failed=["J1"], diags=no_diag), CASES)[0], "ERROR")

    def test_diagnostic_of_another_program_does_not_count(self):
        out = suite_out(failed=["J1"], diags={"J2": [MISMATCH.format("J2")]})
        self.assertEqual(M.classify_suite(1, out, CASES)[0], "ERROR")

    def test_setup_trouble_is_not_evidence(self):
        for line in ("# ** Error: CHECK FAILED: tb_cpu_program: cannot open EXPECT_FILE 'x'",
                     "# ** Error: CHECK FAILED: PROFILE ERROR: USE_DSP_SHIFT did not reach the ALU",
                     "CHECK FAILED: expectation file 'x' contains zero directives",
                     "CHECK FAILED: the trace has no line 'PROFILE x': the requested profile did not reach the DUT",
                     "# ** Error: IMAGE ERROR line 3: bad digit",
                     "CPU_RUN_ERR: load x",
                     "LAUNCH_ERROR: failed to launch simulator",
                     "Simulator wall-clock timeout (600s) in x",
                     "# ** Error: CHECK FAILED: cpu_P6: required stimulus never fired: 'HW_AFTER 01A'"):
            out = suite_out(failed=["J1"], diags={"J1": [line]})
            self.assertEqual(M.classify_suite(1, out, CASES)[0], "ERROR", line)
        # Setup trouble in a failed program taints it even next to a mismatch.
        out = suite_out(failed=["J1"], diags={"J1": [MISMATCH.format("J1"), "# ** Error: IMAGE ERROR line 3"]})
        self.assertEqual(M.classify_suite(1, out, CASES)[0], "ERROR")

    def test_tool_trouble(self):
        out = suite_out(failed=["J1"]) + "** Error: x.vhd(3): (vcom-1136) Unknown identifier\n"
        self.assertEqual(M.classify_suite(1, out, CASES), ("ERROR", "tool trouble ((vcom-1136))"))

    def test_incomplete_runs(self):
        self.assertIn("incomplete run", M.classify_suite(1, suite_out(failed=["J1"], result=""), CASES)[1])
        self.assertIn("incomplete run", M.classify_suite(1, suite_out(failed=["J1"], summary=False), CASES)[1])
        short = suite_out(failed=["J1"], cases=CASES[:5])
        detail = M.classify_suite(1, short, CASES)[1]
        self.assertIn("incomplete run: 5 of", detail)
        self.assertIn(f"missing {CASES[5]}", detail)
        self.assertEqual(M.classify_suite(0, suite_out(cases=CASES[:5]), CASES)[0], "ERROR")
        # A crash part-way: the rows so far and a traceback, no result line.
        crash = "\n".join(suite_out(failed=["J1"]).splitlines()[:12]) + "\nKeyError: 'cycles'\n"
        self.assertEqual(M.classify_suite(1, crash, CASES)[0], "ERROR")

    def test_inconsistent_runs(self):
        self.assertEqual(M.classify_suite(1, suite_out(result="FAIL"), CASES)[0], "ERROR")  # nothing failed
        self.assertEqual(M.classify_suite(0, suite_out(failed=["J1"], result="PASS"), CASES)[0], "ERROR")
        self.assertEqual(M.classify_suite(1, suite_out(failed=["J1"], result="PASS"), CASES)[0], "ERROR")
        self.assertEqual(M.classify_suite(0, suite_out(failed=["J1"]), CASES)[0], "ERROR")
        lying = suite_out(failed=["J1"]).replace(f"{len(CASES) - 1}/{len(CASES)} passed", f"{len(CASES)}/{len(CASES)} passed")
        self.assertEqual(M.classify_suite(1, lying, CASES)[0], "ERROR")
        doubled = suite_out(failed=["J1"]) + "OVERALL RESULT: FAIL\n"
        self.assertEqual(M.classify_suite(1, doubled, CASES)[0], "ERROR")


class FuzzEvidence(unittest.TestCase):
    def test_positive_controls(self):
        self.assertEqual(M.classify_fuzz(0, fuzz_out(), RUNS), ("PASSED", "10/10 runs passed"))
        self.assertEqual(M.classify_fuzz(1, fuzz_out(failed=["3 dynamic", "7 dynamic"]), RUNS)[0], "CAUGHT")
        diags = {"1 dynamic": [ASSERTION, "CPU_RUN_FAIL: status=break simulation_stop unknown"]}
        self.assertEqual(M.classify_fuzz(1, fuzz_out(failed=["1 dynamic"], diags=diags), RUNS)[0], "CAUGHT")

    def test_failed_seed_without_diagnostic(self):
        diags = {"1 dynamic": [MISMATCH.format("fuzz_1")], "2 dynamic": ["CPU_RUN_FAIL: status=break simulation_stop"]}
        verdict, detail = M.classify_fuzz(1, fuzz_out(failed=["1 dynamic", "2 dynamic"], diags=diags), RUNS)
        self.assertEqual(verdict, "ERROR")
        self.assertIn("seed 2 dynamic", detail)

    def test_tool_error_row(self):
        diags = {"4 dynamic": ["CPU_RUN_FAIL: status=x"]}
        out = fuzz_out(failed=["1 dynamic"], tool_error=["4 dynamic"], diags=diags)
        verdict, detail = M.classify_fuzz(1, out, RUNS)
        self.assertEqual(verdict, "ERROR")
        self.assertIn("TOOL_ERROR", detail)

    def test_incomplete_and_inconsistent_runs(self):
        self.assertEqual(M.classify_fuzz(1, fuzz_out(failed=["1 dynamic"], result=False), RUNS)[0], "ERROR")
        self.assertEqual(M.classify_fuzz(1, fuzz_out(failed=["1 dynamic"], runs=RUNS[:4]), RUNS)[0], "ERROR")
        self.assertEqual(M.classify_fuzz(0, fuzz_out(runs=RUNS[:4]), RUNS)[0], "ERROR")
        self.assertEqual(M.classify_fuzz(0, fuzz_out(failed=["1 dynamic"]), RUNS)[0], "ERROR")
        no_failed_list = "\n".join(l for l in fuzz_out(failed=["1 dynamic"]).splitlines()
                                   if not l.startswith("  FAILED"))
        self.assertEqual(M.classify_fuzz(1, no_failed_list, RUNS)[0], "ERROR")


class MutantState(unittest.TestCase):
    def test_states(self):
        c, p, e = ("CAUGHT", "x"), ("PASSED", "x"), ("ERROR", "x")
        self.assertEqual(M.mutant_state([("suite", *c), ("fuzz", *c)]), "CAUGHT")
        self.assertEqual(M.mutant_state([("suite", *c), ("fuzz", *p)]), "CAUGHT")
        self.assertEqual(M.mutant_state([("suite", *p), ("fuzz", *p)]), "ESCAPED")
        self.assertEqual(M.mutant_state([("suite", *e), ("fuzz", *e)]), "ERROR")
        self.assertEqual(M.mutant_state([("suite", *p), ("fuzz", *e)]), "ERROR")
        self.assertEqual(M.mutant_state([("suite", *c), ("fuzz", *e)]), "ERROR")


class AuditRunner(unittest.TestCase):
    """audit_controls with real detector processes replaced by stand-ins."""

    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.tmp = pathlib.Path(temp.name)
        self.logs = self.tmp / "logs"
        self.logs.mkdir()
        trees = self.tmp / "trees"
        stage = mock.patch.object(M, "stage", side_effect=lambda n: (trees / n).mkdir(parents=True, exist_ok=True) or trees / n)
        mutate = mock.patch.object(M, "mutate", return_value=None)
        audit = mock.patch.object(M, "AUDIT_MUTANTS", [("a99_test", "x.vhd", "a", "b", "a test fault")])
        for p in (stage, mutate, audit):
            p.start()
            self.addCleanup(p.stop)

    def detectors(self, control, mutant):
        """Stand-in commands: the a00 copy passes; the mutant prints mutant[det] and exits with its code."""
        script = self.tmp / "fake_detector.py"
        script.write_text(
            "import pathlib, sys\n"
            "det, tree = sys.argv[1], pathlib.Path.cwd().name\n"
            "out, rc = (sys.argv[2], 0) if tree == 'a00_control' else (sys.argv[3], int(sys.argv[4]))\n"
            "sys.stdout.write(pathlib.Path(out).read_text())\n"
            "sys.exit(rc)\n")
        dets = []
        for det, _, expected in M.DETECTORS:
            good, bad = self.tmp / f"{det}_good.txt", self.tmp / f"{det}_bad.txt"
            good.write_text(control[det])
            bad.write_text(mutant[det][0])
            dets.append((det, [PY, str(script), det, str(good), str(bad), str(mutant[det][1])], expected))
        p = mock.patch.object(M, "DETECTORS", dets)
        p.start()
        self.addCleanup(p.stop)

    PASSING = {"suite": suite_out(), "fuzz": fuzz_out()}

    def test_unrelated_exit_2_is_not_caught(self):
        """The review reproduction: both detectors exit 2 with no functional failure diagnostic."""
        self.detectors(self.PASSING, {"suite": ("error: something unrelated\n", 2),
                                      "fuzz": ("error: something unrelated\n", 2)})
        results = M.audit_controls([], self.logs)
        self.assertEqual(results[0][:2], ("a00_control", "PASS"))
        name, state, detail = results[1]
        self.assertEqual((name, state), ("a99_test", "ERROR"))
        self.assertNotIn("CAUGHT", detail)
        self.assertIn("suite: ERROR (exit 2: unexpected exit code 2)", detail)
        self.assertIn("fuzz: ERROR (exit 2: unexpected exit code 2)", detail)

    def test_unrelated_exit_1_is_not_caught(self):
        self.detectors(self.PASSING, {"suite": ("something unrelated\n", 1), "fuzz": ("FAILED\n", 1)})
        name, state, detail = M.audit_controls([], self.logs)[1]
        self.assertEqual(state, "ERROR")
        self.assertIn("suite: ERROR (exit 1: incomplete run", detail)
        self.assertIn("fuzz: ERROR (exit 1: incomplete run", detail)

    def test_each_detector_keeps_its_own_error(self):
        # The suite has a real catch; the fuzz crashed. The catch is reported and the error is kept.
        self.detectors(self.PASSING, {"suite": (suite_out(failed=["J1"]), 1),
                                      "fuzz": ("Traceback (most recent call last):\nOSError\n", 1)})
        name, state, detail = M.audit_controls([], self.logs)[1]
        self.assertEqual(state, "ERROR")
        self.assertIn("suite: CAUGHT (1 failed, each with a functional diagnostic; J1:", detail)
        self.assertIn("fuzz: ERROR (exit 1: tool trouble (Traceback))", detail)

    def test_real_catch_and_escape(self):
        self.detectors(self.PASSING, {"suite": (suite_out(failed=["J1"]), 1),
                                      "fuzz": (fuzz_out(failed=["2 dynamic"]), 1)})
        self.assertEqual(M.audit_controls([], self.logs)[1][1], "CAUGHT")
        self.detectors(self.PASSING, {"suite": (suite_out(), 0), "fuzz": (fuzz_out(), 0)})
        self.assertEqual(M.audit_controls([], self.logs)[1][1], "ESCAPED")

    def test_control_needs_positive_evidence_too(self):
        # An unmutated copy whose detectors exit 0 without a complete report is not a valid control.
        self.detectors({"suite": "", "fuzz": fuzz_out()}, {"suite": ("", 2), "fuzz": ("", 2)})
        results = M.audit_controls([], self.logs)
        self.assertEqual(len(results), 1)
        self.assertEqual(results[0][1], "ERROR")
        self.assertIn("suite: ERROR (exit 0: incomplete run", results[0][2])

    def test_hanging_detector_is_an_error(self):
        script = self.tmp / "hang.py"
        script.write_text("import time\nprint('started', flush=True)\ntime.sleep(60)\n")
        tree = self.tmp / "trees" / "hang"
        tree.mkdir(parents=True)
        with mock.patch.object(M, "DETECTORS", [("suite", [PY, str(script)], CASES)]):
            [(det, rc, out)] = M.run_detectors(tree, "hang", self.logs, timeout=1)
        self.assertIsNone(rc)
        self.assertIn("killed", out)
        self.assertEqual(M.classify(det, rc, out, CASES), ("ERROR", "incomplete run: no exit status"))

    def test_launch_failure_is_an_error(self):
        tree = self.tmp / "trees" / "nolaunch"
        tree.mkdir(parents=True)
        with mock.patch.object(M, "DETECTORS", [("fuzz", [str(self.tmp / "no_such_program.exe")], RUNS)]):
            [(det, rc, out)] = M.run_detectors(tree, "nolaunch", self.logs)
        self.assertIsNone(rc)
        self.assertIn("LAUNCH_ERROR", out)
        self.assertEqual(M.classify(det, rc, out, RUNS)[0], "ERROR")


class StandardMutants(unittest.TestCase):
    """rtl_controls: the expected diagnostic with an unexpected exit is not a catch."""

    def test_unexpected_exit_with_the_diagnostic(self):
        with tempfile.TemporaryDirectory() as temp:
            tmp = pathlib.Path(temp)
            with mock.patch.object(M, "stage", side_effect=lambda n: tmp), \
                    mock.patch.object(M, "mutate", return_value=None), \
                    mock.patch.object(M, "run", side_effect=lambda tree, cmd, log: (
                        (0, "") if log.name.startswith("m00") else (2, "CHECK FAILED: x"))):
                results = M.rtl_controls(["m05_recovery_ignores_pred"], tmp)
        self.assertEqual(results[0][:2], ("m00_control", "PASS"))
        self.assertEqual(results[1][:2], ("m05_recovery_ignores_pred", "ERROR"))
        self.assertIn("unexpected exit code 2", results[1][2])


if __name__ == "__main__":
    unittest.main()
