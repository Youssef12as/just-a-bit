# Phase 2C full-processor integration tests (docs/phases/02C/antigravity.md A3).
#
# Registers the deterministic shared J1-J5 full-CPU program suite via
# runner::test. Each test generates its own program.mem / program.expect /
# program.stim fixtures inside the runner working directory via -setup so
# `python scripts/run_tests.py list` and `all` need no prior manual step.
#
# Production top policy (docs/phases/02C/antigravity.md A1):
#   Defaults strictly to rtl/top/processor.vhd and fails clearly with
#   `compile: missing source rtl/top/processor.vhd` when absent.
#   Only when env(CPU_TOP_OVERRIDE) is explicitly set by the reviewer/tester
#   (e.g. `build/processor.vhd` extracted from docs/phases/02C/interface.md)
#   does this registry compile that override instead.

proc cpu_p2c_setup {case_id dir} {
    set script [file join $::runner::root scripts cpu prepare_runner_fixture.py]
    exec python $script $case_id $dir
}

set cpu_top_src "rtl/top/processor.vhd"
if {[info exists ::env(CPU_TOP_OVERRIDE)] && $::env(CPU_TOP_OVERRIDE) ne ""} {
    set cpu_top_src $::env(CPU_TOP_OVERRIDE)
}

set cpu_alu_src "rtl/execute/execute_alu.vhd"
if {[info exists ::env(CPU_ALU_OVERRIDE)] && $::env(CPU_ALU_OVERRIDE) ne ""} {
    set cpu_alu_src $::env(CPU_ALU_OVERRIDE)
}

set cpu_sources [list \
    rtl/common/cpu_types_pkg.vhd \
    rtl/common/isa_pkg.vhd \
    rtl/decode/instruction_fields.vhd \
    rtl/decode/control_unit.vhd \
    rtl/decode/register_file.vhd \
    rtl/decode/decode_operands.vhd \
    rtl/hazards/dependency_id.vhd \
    rtl/execute/operand_select.vhd \
    $cpu_alu_src \
    rtl/memory/effective_address.vhd \
    rtl/memory/stack_pointer.vhd \
    rtl/memory/unified_ram.vhd \
    rtl/pipeline/backend/cpu_backend.vhd \
    rtl/fetch/frontend/cpu_frontend.vhd \
    $cpu_top_src \
    verification/unit/common/tb_util_pkg.vhd \
    verification/unit/common/mem_image_pkg.vhd \
    verification/integration/cpu/tb_cpu_program.vhd \
]

runner::test tb_cpu_j1 -limit {1 ms} -top tb_cpu_program -sources $cpu_sources \
    -setup {cpu_p2c_setup J1} \
    -generics {TEST_NAME tb_cpu_j1 IMAGE_FILE program.mem EXPECT_FILE program.expect MAX_CYCLES 120 TRACE_FILE cpu_events.log}

runner::test tb_cpu_j2 -limit {1 ms} -top tb_cpu_program -sources $cpu_sources \
    -setup {cpu_p2c_setup J2} \
    -generics {TEST_NAME tb_cpu_j2 IMAGE_FILE program.mem EXPECT_FILE program.expect MAX_CYCLES 120 TRACE_FILE cpu_events.log}

runner::test tb_cpu_j3 -limit {1 ms} -top tb_cpu_program -sources $cpu_sources \
    -setup {cpu_p2c_setup J3} \
    -generics {TEST_NAME tb_cpu_j3 IMAGE_FILE program.mem EXPECT_FILE program.expect MAX_CYCLES 160 TRACE_FILE cpu_events.log}

runner::test tb_cpu_j4 -limit {1 ms} -top tb_cpu_program -sources $cpu_sources \
    -setup {cpu_p2c_setup J4} \
    -generics {TEST_NAME tb_cpu_j4 IMAGE_FILE program.mem EXPECT_FILE program.expect STIM_FILE program.stim MAX_CYCLES 200 TRACE_FILE cpu_events.log}

runner::test tb_cpu_j5 -limit {1 ms} -top tb_cpu_program -sources $cpu_sources \
    -setup {cpu_p2c_setup J5} \
    -generics {TEST_NAME tb_cpu_j5 IMAGE_FILE program.mem EXPECT_FILE program.expect MAX_CYCLES 160 TRACE_FILE cpu_events.log}

unset cpu_top_src cpu_alu_src cpu_sources
