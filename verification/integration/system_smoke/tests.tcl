# Phase 2C system smoke tests (docs/phases/02C/claude.md C2).
# One bench, one program per test. -setup assembles the program with the
# repository assembler into the test's run directory.

namespace eval sys_smoke {
    variable dir [file dirname [file normalize [info script]]]
}

proc sys_smoke::assemble {program run_dir} {
    variable dir
    set assembler [file join $::runner::root assembler assembler.py]
    set source [file join $dir programs $program.asm]
    exec python $assembler $source -o [file join $run_dir program.mem]
}

# The RTL list is quartus/static/sources.txt, the one Quartus compiles.
set sys_sources [concat [runner::rtl_list] {
    verification/unit/common/tb_util_pkg.vhd
    verification/unit/common/mem_image_pkg.vhd
    verification/integration/system_smoke/tb_sys_smoke.vhd
}]
foreach {test program resets} {
    tb_sys_j1         j1         false
    tb_sys_j2         j2         false
    tb_sys_j3         j3         false
    tb_sys_j4         j4         false
    tb_sys_j5         j5         false
    tb_sys_store_hold store_hold false
    tb_sys_warm_reset store_hold true
} {
    runner::test $test -limit {1 ms} -top tb_sys_smoke -sources $sys_sources \
        -setup [list sys_smoke::assemble $program] \
        -generics [list TEST $test PROGRAM $program RESET_SWEEP $resets]
}

# Phase 2D profiles (docs/phases/02D/optimization.md). The suffix names the
# build: _opt optimized static, _optdyn optimized dynamic, _refdyn reference
# dynamic, _dsp dsp_only static, _dspdyn dsp_only dynamic. Reference static is
# the set above, with default generics.
foreach {suffix sync dsp dyn programs} {
    _opt    true  true  false {j1 j2 j3 j4 j5 store_hold}
    _optdyn true  true  true  {j1 j2 j3 j4 j5 store_hold}
    _refdyn false false true  {j1 j3 j4}
    _dsp    false true  false {j1 j2 j3 j4 j5 store_hold}
    _dspdyn false true  true  {j1 j2 j3 j4 j5 store_hold}
} {
    foreach program $programs {
        set test tb_sys_$program$suffix
        runner::test $test -limit {1 ms} -top tb_sys_smoke -sources $sys_sources \
            -setup [list sys_smoke::assemble $program] \
            -generics [list TEST $test PROGRAM $program RESET_SWEEP false \
                           USE_SYNC_RF $sync USE_DSP_SHIFT $dsp ENABLE_DYNAMIC_PREDICTOR $dyn]
    }
}
runner::test tb_sys_warm_reset_opt -limit {1 ms} -top tb_sys_smoke -sources $sys_sources \
    -setup [list sys_smoke::assemble store_hold] \
    -generics [list TEST tb_sys_warm_reset_opt PROGRAM store_hold RESET_SWEEP true \
                   USE_SYNC_RF true USE_DSP_SHIFT true ENABLE_DYNAMIC_PREDICTOR false]
runner::test tb_sys_warm_reset_dsp -limit {1 ms} -top tb_sys_smoke -sources $sys_sources \
    -setup [list sys_smoke::assemble store_hold] \
    -generics [list TEST tb_sys_warm_reset_dsp PROGRAM store_hold RESET_SWEEP true \
                   USE_SYNC_RF false USE_DSP_SHIFT true ENABLE_DYNAMIC_PREDICTOR false]
unset sys_sources test program resets suffix sync dsp dyn programs
