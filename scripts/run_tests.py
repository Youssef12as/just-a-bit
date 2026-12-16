#!/usr/bin/env python3
"""Run the ModelSim tests, one simulator process per test, with a timeout.

    python scripts/run_tests.py all                  # every registered test
    python scripts/run_tests.py run tb_isa_pkg       # named test(s) or glob(s)
    python scripts/run_tests.py run tb_mem_image_check --image prog.mem
    python scripts/run_tests.py list
    python scripts/run_tests.py selftest             # prove failures are caught

Compiling, simulating and judging each test happens in
scripts/modelsim/runner.tcl inside `vsim -c`. This wrapper adds what the
simulator cannot do for itself:
  * one process per test, because vsim -c exits outright on a design-load
    error and would otherwise end the whole regression;
  * a wall-clock timeout per test that kills a hung simulator and its child
    processes;
  * a check that the simulator reached the runner's RESULT line, and that the
    line agrees with its exit code.
Standard library only; Python 3.8+.

Exit codes:
    0  every selected test passed
    1  at least one test failed (compile, load, assertion, timeout, no PASS)
    2  usage error: unknown test, empty selection, bad arguments or registry
    3  a simulator was killed by the wall-clock timeout
    4  vsim not found, or a simulator exited without a RESULT line that
       matches its exit code
See scripts/README.md.
"""
from __future__ import annotations

import argparse
import os
import re
import shutil
import signal
import subprocess
import sys
import threading
from pathlib import Path
from typing import Callable, List, NamedTuple, Optional

ROOT = Path(__file__).resolve().parent.parent
RUNNER_TCL = ROOT / "scripts" / "modelsim" / "runner.tcl"
SIM_DIR = ROOT / "build" / "sim"
LOG_DIR = SIM_DIR / "logs"
SELFTEST_DIR = ROOT / "build" / "selftest"
DEFAULT_TIMEOUT = 180  # wall-clock seconds for one simulator process

EXIT_PASS, EXIT_FAIL, EXIT_USAGE, EXIT_TIMEOUT, EXIT_INCOMPLETE = 0, 1, 2, 3, 4
RESULT_FOR_CODE = {EXIT_PASS: "OK", EXIT_FAIL: "FAILED", EXIT_USAGE: "ERROR"}
# Simulator lines shown on the console; the full output goes to the log.
SHOWN = re.compile(r"^(RUNNER: |RUNNER-TEST|RUNNER-ERROR|# \*\* (Error|Failure|Fatal|Warning|Note)"
                   r"|\*\* |Error loading design)")
SUMMARY = re.compile(r"^run_tests: SUMMARY (\d+) passed, (\d+) failed, (\d+) selected", re.M)
TEST_RUN = re.compile(r"^RUNNER-TEST: (\S+) ", re.M)


def say(text: str) -> None:
    print(text, flush=True)


# ---------------------------------------------------------------------------
# Building the vsim -do script
# ---------------------------------------------------------------------------

def tcl_word(text: str) -> str:
    """Quote text as one Tcl word with braces (no substitution inside)."""
    if any(ch in text for ch in "{}\\"):
        raise ValueError(f"unsupported character (brace or backslash) in {text!r}")
    return "{" + text + "}"


def slash_path(path) -> str:
    """Absolute path with forward slashes, which Tcl accepts on every OS."""
    return str(Path(path).resolve()).replace("\\", "/")


def runner_do(words: List[str]) -> str:
    """vsim -do script: load the runner (exit 2 if that fails), then run it."""
    return (
        f"if {{[catch {{source {tcl_word(slash_path(RUNNER_TCL))}}} err]}} "
        "{puts [concat RUNNER-ERROR: cannot load runner: $err]; "
        "puts {RUNNER-RESULT: ERROR}; quit -force -code 2}; "
        "runner::batch " + " ".join(tcl_word(w) for w in words)
    )


# ---------------------------------------------------------------------------
# Running vsim
# ---------------------------------------------------------------------------

class Launch(NamedTuple):
    code: Optional[int]   # None when killed
    lines: List[str]
    timed_out: bool
    log: Path

    @property
    def result(self) -> Optional[str]:
        found = [l.split(":", 1)[1].strip() for l in self.lines if l.startswith("RUNNER-RESULT:")]
        return found[-1] if found else None

    @property
    def consistent(self) -> bool:
        return self.code in RESULT_FOR_CODE and self.result == RESULT_FOR_CODE[self.code]


def find_vsim(explicit: Optional[str]) -> Optional[str]:
    candidate = explicit or os.environ.get("VSIM")
    if candidate:
        return candidate if Path(candidate).is_file() else shutil.which(candidate)
    return shutil.which("vsim")


def kill_tree(proc: subprocess.Popen) -> None:
    """Kill the simulator and every process it started."""
    if proc.poll() is not None:
        return
    if os.name == "nt":
        subprocess.run(["taskkill", "/PID", str(proc.pid), "/T", "/F"],
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    else:
        try:
            os.killpg(proc.pid, signal.SIGKILL)
        except ProcessLookupError:
            pass
    try:
        proc.wait(timeout=15)
    except subprocess.TimeoutExpired:
        proc.kill()


def launch(vsim: str, do_script: str, timeout: float, log: Path,
           echo: Callable[[str], None]) -> Launch:
    """Run `vsim -c -do do_script` in build/sim under a wall-clock timeout."""
    SIM_DIR.mkdir(parents=True, exist_ok=True)
    extra = ({"creationflags": subprocess.CREATE_NEW_PROCESS_GROUP} if os.name == "nt"
             else {"start_new_session": True})
    proc = subprocess.Popen([vsim, "-c", "-do", do_script], cwd=SIM_DIR,
                            stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                            stderr=subprocess.STDOUT, **extra)
    lines: List[str] = []

    def pump() -> None:
        for raw in proc.stdout:
            line = raw.decode("utf-8", errors="replace").rstrip("\r\n")
            lines.append(line)
            echo(line)

    reader = threading.Thread(target=pump, daemon=True)
    reader.start()
    timed_out = False
    try:
        proc.wait(timeout=timeout)
    except subprocess.TimeoutExpired:
        timed_out = True
        kill_tree(proc)
    except KeyboardInterrupt:
        kill_tree(proc)
        raise
    reader.join(timeout=15)
    log.parent.mkdir(parents=True, exist_ok=True)
    log.write_text("\n".join(lines) + "\n", encoding="utf-8")
    return Launch(None if timed_out else proc.returncode, lines, timed_out, log)


def echo_filtered(line: str) -> None:
    if SHOWN.match(line):
        say(line)


def classify(name: str, run: Launch, timeout: float) -> int:
    """Exit code for one simulator process, explaining anything abnormal."""
    if run.timed_out:
        say(f"run_tests: {name}: TIMEOUT: simulator killed after {timeout:g} s "
            f"(raise --timeout if it is just slow); log: {run.log}")
        return EXIT_TIMEOUT
    if run.consistent:
        return run.code
    if run.result is None and any("Error loading design" in l for l in run.lines):
        say(f"RUNNER-TEST: {name} FAIL load: ModelSim could not load the design "
            f"(vsim exit {run.code}); log: {run.log}")
        return EXIT_FAIL
    say(f"run_tests: {name}: INCOMPLETE: simulator exited with code {run.code}, "
        f"RESULT line {run.result or 'missing'}; log: {run.log}")
    return EXIT_INCOMPLETE


# ---------------------------------------------------------------------------
# Commands
# ---------------------------------------------------------------------------

def image_path(text: str) -> str:
    """argparse type for --image: an empty path is an error, not "no image"."""
    if not text.strip():
        raise argparse.ArgumentTypeError("image path is empty")
    return text


def runner_options(args: argparse.Namespace) -> List[str]:
    words: List[str] = []
    if getattr(args, "image", None) is not None:
        words += ["-image", slash_path(args.image)]
    if getattr(args, "include_negative", False):
        words.append("-negative")
    return words


def cmd_list(vsim: str, args: argparse.Namespace) -> int:
    run = launch(vsim, runner_do(["list"] + runner_options(args)), args.timeout,
                 LOG_DIR / "list.log", echo=lambda l: None)
    for line in run.lines:
        if line.startswith("RUNNER-LIST: "):
            say(line[len("RUNNER-LIST: "):])
        elif line.startswith("RUNNER-ERROR"):
            say(line)
    return classify("list", run, args.timeout)


def cmd_tests(vsim: str, args: argparse.Namespace) -> int:
    """all / run: resolve the selection once, then one process per test."""
    options = runner_options(args)
    selection = [args.command] + list(getattr(args, "names", None) or []) + options
    run = launch(vsim, runner_do(selection + ["-select-only"]), args.timeout,
                 LOG_DIR / "select.log", echo=lambda l: None)
    for line in run.lines:
        if line.startswith("RUNNER-ERROR"):
            say(line)
    code = classify("selection", run, args.timeout)
    if code != EXIT_PASS:
        return code
    names = next(l for l in run.lines if l.startswith("RUNNER-SELECTED:")).split(":", 1)[1].split()

    codes = {}
    for name in names:
        log = LOG_DIR / f"{name}.log"
        run = launch(vsim, runner_do(["run", name] + options), args.timeout, log,
                     echo=say if args.verbose else echo_filtered)
        codes[name] = classify(name, run, args.timeout)

    failed = [n for n in names if codes[n] != EXIT_PASS]
    say(f"run_tests: SUMMARY {len(names) - len(failed)} passed, {len(failed)} failed, "
        f"{len(names)} selected; logs in {LOG_DIR}")
    if failed:
        say("run_tests: FAILED " + " ".join(failed))
    for code in (EXIT_TIMEOUT, EXIT_INCOMPLETE, EXIT_USAGE, EXIT_FAIL):
        if code in codes.values():
            say("run_tests: RESULT FAILED")
            return code
    say("run_tests: RESULT OK")
    return EXIT_PASS


# ---------------------------------------------------------------------------
# Self-test: every failure mode must be reported, then the normal run passes.
# ---------------------------------------------------------------------------

def regression_problems(out: str, negatives: List[str]) -> List[str]:
    """What is wrong with the output of a normal regression, for any test count."""
    found = SUMMARY.findall(out)
    if len(found) != 1:
        return [f"{len(found)} SUMMARY lines"]
    passed, failed, selected = map(int, found[0])
    problems = []
    if selected < 1:
        problems.append("no test selected")
    if failed != 0:
        problems.append(f"{failed} failed")
    if passed != selected:
        problems.append(f"{passed} passed of {selected} selected")
    ran = TEST_RUN.findall(out)
    if len(ran) != selected:
        problems.append(f"{len(ran)} tests ran, {selected} selected")
    problems += [f"negative test {n} ran" for n in ran if n in negatives]
    return problems


def cmd_selftest(vsim: str, args: argparse.Namespace) -> int:
    SELFTEST_DIR.mkdir(parents=True, exist_ok=True)
    image_dir = SELFTEST_DIR / "image dir with spaces"
    outcomes = []

    def check(label: str, ok: bool, note: str) -> None:
        outcomes.append((label, ok, note))
        say(f"[selftest] {'ok  ' if ok else 'FAIL'} {label} ({note})")

    def cli(label: str, cli_args: List[str], expect_code: int,
            expect: tuple = (), forbid: tuple = (),
            judge: Callable[[str], List[str]] = lambda out: []) -> str:
        """Run this script as a user would, check exit code and output, return the output."""
        say(f"\n[selftest] {label}: run_tests.py {' '.join(cli_args)}  (expect exit {expect_code})")
        cmd = [sys.executable, str(Path(__file__).resolve())] + cli_args + ["--vsim", vsim]
        proc = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        out = proc.stdout.decode("utf-8", errors="replace").replace("\r\n", "\n")
        (SELFTEST_DIR / f"{len(outcomes) + 1:02d}.log").write_text(out, encoding="utf-8")
        for line in out.splitlines():
            if line.startswith(("RUNNER-TEST", "RUNNER-ERROR", "run_tests:", "# ** Error")):
                say("    " + line)
        missing = [t for t in expect if t not in out]
        present = [t for t in forbid if t in out]
        problems = judge(out)
        note = f"exit {proc.returncode}"
        note += f"; missing {missing}" if missing else ""
        note += f"; unexpected {present}" if present else ""
        note += f"; {', '.join(problems)}" if problems else ""
        check(label, proc.returncode == expect_code and not (missing or present or problems), note)
        return out

    neg = "--include-negative"
    cli("normal regression (baseline)", ["all"], EXIT_PASS,
        ("RUNNER-TEST: tb_isa_pkg PASS", "RUNNER-TEST: tb_mem_image_reader PASS",
         "run_tests: RESULT OK"))
    listing = cli("list marks the negative tests", ["list", neg], EXIT_PASS, ("(negative)",))
    negatives = [l.split()[0] for l in listing.splitlines() if l.endswith("(negative)")]

    # External images live under a path with spaces, copied from the
    # fixtures generated by the baseline run.
    image_dir.mkdir(parents=True, exist_ok=True)
    for name in ("good_lf.mem", "wrong_word.mem", "truncated.mem"):
        source = SIM_DIR / "tb_mem_image_check" / name
        if source.is_file():
            shutil.copyfile(source, image_dir / name)
    good, wrong, short = (str(image_dir / n) for n in ("good_lf.mem", "wrong_word.mem", "truncated.mem"))

    cli("compile error", ["run", "neg_compile_error", neg], EXIT_FAIL,
        ("RUNNER-TEST: neg_compile_error FAIL compile:",))
    cli("design load error", ["run", "neg_load_error", neg], EXIT_FAIL,
        ("RUNNER-TEST: neg_load_error FAIL load:",))
    cli("later tests still run after a load error", ["run", "neg_load_error", "tb_isa_pkg", neg],
        EXIT_FAIL, ("RUNNER-TEST: neg_load_error FAIL load:", "RUNNER-TEST: tb_isa_pkg PASS"))
    cli("failing assertion", ["run", "neg_assert_fail", neg], EXIT_FAIL,
        ("RUNNER-TEST: neg_assert_fail FAIL stopped:", "CHECK FAILED: deliberate failure"))
    cli("simulation time limit", ["run", "neg_sim_timeout", neg], EXIT_FAIL,
        ("RUNNER-TEST: neg_sim_timeout FAIL timeout:",))
    cli("no completion marker", ["run", "neg_no_completion", neg], EXIT_FAIL,
        ("RUNNER-TEST: neg_no_completion FAIL timeout:",))
    cli("image with a wrong word", ["run", "neg_image_wrong_word", neg], EXIT_FAIL,
        ("RUNNER-TEST: neg_image_wrong_word FAIL stopped:", 'word 6: found x"30500000"'))
    cli("truncated image", ["run", "neg_image_truncated", neg], EXIT_FAIL,
        ("RUNNER-TEST: neg_image_truncated FAIL stopped:", "truncated: 4095 lines"))
    cli("unknown test name", ["run", "no_such_test"], EXIT_USAGE,
        ("unknown test 'no_such_test'",))
    cli("empty selection", ["run", "no_match_*"], EXIT_USAGE, ("empty selection",))
    cli("negative test needs --include-negative", ["run", "neg_assert_fail"], EXIT_USAGE,
        ("unknown test 'neg_assert_fail'",))
    cli("external image accepted (path with spaces)",
        ["run", "tb_mem_image_check", "--image", good], EXIT_PASS,
        ("checks external image", "RUNNER-TEST: tb_mem_image_check PASS"))
    cli("external image with a wrong word", ["run", "tb_mem_image_check", "--image", wrong],
        EXIT_FAIL, ("RUNNER-TEST: tb_mem_image_check FAIL stopped:", 'word 6: found x"30500000"'))
    cli("external truncated image", ["run", "tb_mem_image_check", "--image", short],
        EXIT_FAIL, ("RUNNER-TEST: tb_mem_image_check FAIL stopped:", "truncated: 4095 lines"))
    cli("image for a test that takes none", ["run", "tb_isa_pkg", "--image", good], EXIT_USAGE,
        ("does not accept -image",))
    cli("no --image uses the internal fixture", ["run", "tb_mem_image_check"], EXIT_PASS,
        ("RUNNER-TEST: tb_mem_image_check PASS",), ("checks external image",))
    for label, empty in (("empty --image", "--image="), ("whitespace-only --image", "--image=   ")):
        cli(f"{label} rejected", ["run", "tb_mem_image_check", empty], EXIT_USAGE,
            ("image path is empty",), ("RUNNER-TEST:",))
    say("\n[selftest] empty -image given to runner.tcl directly")
    run = launch(vsim, runner_do(["run", "tb_mem_image_check", "-image", ""]), args.timeout,
                 SELFTEST_DIR / "raw_empty_image.log", echo=lambda l: None)
    check("empty -image rejected by runner.tcl",
          run.consistent and run.code == EXIT_USAGE
          and "RUNNER-ERROR: -image path is empty" in run.lines, f"exit {run.code}")
    cli("hung simulator killed by wall-clock timeout",
        ["run", "neg_process_hang", neg, "--timeout", "20"], EXIT_TIMEOUT,
        ("neg_process_hang: TIMEOUT",))

    say("\n[selftest] simulator exits without a RESULT line (direct launch)")
    run = launch(vsim, "quit -force -code 0", args.timeout, SELFTEST_DIR / "raw_quit.log",
                 echo=lambda l: None)
    code = classify("raw_quit", run, args.timeout)
    check("simulator exits without a RESULT line", code == EXIT_INCOMPLETE, f"exit {code}")

    cli("normal regression still passes; negatives never in 'all'", ["all", "--verbose"],
        EXIT_PASS, ("run_tests: RESULT OK",),
        judge=lambda out: regression_problems(out, negatives))

    # The rule just applied must hold for any number of tests, and still reject bad runs.
    def regression(passed: int, failed: int, selected: int, *names: str) -> bool:
        out = "".join(f"RUNNER-TEST: {n} PASS\n" for n in names)
        out += f"run_tests: SUMMARY {passed} passed, {failed} failed, {selected} selected; logs\n"
        return not regression_problems(out, ["neg_x"])

    accepted = regression(1, 0, 1, "a") and regression(5, 0, 5, "a", "b", "c", "d", "tb_neg_flag")
    rejected = not any((regression(0, 0, 0), regression(1, 1, 2, "a", "b"),
                        regression(1, 0, 2, "a", "b"), regression(2, 0, 2, "a", "neg_x")))
    say("\n[selftest] regression rule on sample outputs")
    check("regression rule accepts any test count, rejects bad runs", accepted and rejected,
          f"good accepted: {accepted}, bad rejected: {rejected}")

    say("\n[selftest] summary")
    for label, ok, note in outcomes:
        say(f"  {'ok  ' if ok else 'FAIL'} {label} ({note})")
    bad = sum(1 for _, ok, _ in outcomes if not ok)
    say(f"[selftest] {len(outcomes) - bad}/{len(outcomes)} behaved as expected; logs in {SELFTEST_DIR}")
    return EXIT_PASS if bad == 0 else EXIT_FAIL


def main(argv: Optional[List[str]] = None) -> int:
    common = argparse.ArgumentParser(add_help=False)
    common.add_argument("--timeout", type=float, default=DEFAULT_TIMEOUT,
                        help=f"wall-clock seconds per simulator process (default {DEFAULT_TIMEOUT})")
    common.add_argument("--vsim", help="vsim executable (default: $VSIM, then vsim on PATH)")
    common.add_argument("--verbose", action="store_true", help="show the full simulator output")

    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    sub = parser.add_subparsers(dest="command", required=True)
    sub.add_parser("all", parents=[common], help="run every registered test")
    p_run = sub.add_parser("run", parents=[common], help="run named tests or glob patterns")
    p_run.add_argument("names", nargs="+", metavar="NAME")
    p_run.add_argument("--image", type=image_path, help="external .mem image for tests that accept one")
    p_run.add_argument("--include-negative", action="store_true",
                       help="also allow the deliberate-failure tests (runner self-test)")
    p_list = sub.add_parser("list", parents=[common], help="list registered tests")
    p_list.add_argument("--include-negative", action="store_true")
    sub.add_parser("selftest", parents=[common],
                   help="check that every failure mode is reported, then run all tests")
    args = parser.parse_args(argv)

    vsim = find_vsim(args.vsim)
    if not vsim:
        say("run_tests: vsim not found: put ModelSim on PATH, set VSIM, or pass --vsim")
        return EXIT_INCOMPLETE
    try:
        if args.command == "selftest":
            return cmd_selftest(vsim, args)
        if args.command == "list":
            return cmd_list(vsim, args)
        return cmd_tests(vsim, args)
    except ValueError as exc:
        say(f"run_tests: {exc}")
        return EXIT_USAGE


if __name__ == "__main__":
    sys.exit(main())
