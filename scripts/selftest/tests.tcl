# Deliberately failing tests that prove the runner reports failures.
# Loaded only with -negative (run_tests.py --include-negative or selftest);
# never part of "all". Each one must FAIL for the stated reason.

source [file join $::runner::root verification unit common mem_fixtures.tcl]

# compile: syntax error in a source file
runner::test neg_compile_error -top tb_neg_assert -sources {
    scripts/selftest/bad_syntax.vhd
}

# load: the top-level entity does not exist (vsim -c exits with code 12)
runner::test neg_load_error -top tb_does_not_exist -limit {1 us} -sources {
    verification/unit/common/tb_util_pkg.vhd
}

# stopped: a failed check (severity error) breaks the run before tb_pass
runner::test neg_assert_fail -top tb_neg_assert -limit {1 us} -sources {
    verification/unit/common/tb_util_pkg.vhd
    scripts/selftest/tb_neg_assert.vhd
}

# timeout: the testbench never finishes within its simulation limit
runner::test neg_sim_timeout -top tb_neg_hang -limit {2 us} -sources {
    verification/unit/common/tb_util_pkg.vhd
    scripts/selftest/tb_neg_hang.vhd
}

# no completion: the testbench goes idle without calling tb_pass (reported
# as timeout, since ModelSim runs on to the limit with no events left)
runner::test neg_no_completion -top tb_neg_quiet -limit {1 us} -sources {
    verification/unit/common/tb_util_pkg.vhd
    scripts/selftest/tb_neg_quiet.vhd
}

# process timeout: the simulation limit is far beyond any wall-clock budget,
# so only run_tests.py --timeout can end it
runner::test neg_process_hang -top tb_neg_hang -limit {1000 sec} -sources {
    verification/unit/common/tb_util_pkg.vhd
    scripts/selftest/tb_neg_hang.vhd
}

# image check: a wrong word and a truncated image must both be rejected
runner::test neg_image_wrong_word -top tb_mem_image_check -limit {1 us} \
    -setup mem_fixtures::generate -generics {G_IMAGE wrong_word.mem} -sources {
    verification/unit/common/tb_util_pkg.vhd
    verification/unit/common/mem_image_pkg.vhd
    verification/unit/common/tb_mem_image_check.vhd
}

runner::test neg_image_truncated -top tb_mem_image_check -limit {1 us} \
    -setup mem_fixtures::generate -generics {G_IMAGE truncated.mem} -sources {
    verification/unit/common/tb_util_pkg.vhd
    verification/unit/common/mem_image_pkg.vhd
    verification/unit/common/tb_mem_image_check.vhd
}
