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

set sys_sources {
    rtl/common/cpu_types_pkg.vhd
    rtl/common/isa_pkg.vhd
    rtl/decode/instruction_fields.vhd
    rtl/decode/control_unit.vhd
    rtl/decode/register_file.vhd
    rtl/decode/decode_operands.vhd
    rtl/hazards/dependency_id.vhd
    rtl/execute/operand_select.vhd
    rtl/execute/execute_alu.vhd
    rtl/memory/effective_address.vhd
    rtl/memory/stack_pointer.vhd
    rtl/memory/unified_ram.vhd
    rtl/pipeline/backend/cpu_backend.vhd
    rtl/fetch/frontend/cpu_frontend.vhd
    rtl/top/processor.vhd
    verification/unit/common/tb_util_pkg.vhd
    verification/unit/common/mem_image_pkg.vhd
    verification/integration/system_smoke/tb_sys_smoke.vhd
}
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
unset sys_sources test program resets
