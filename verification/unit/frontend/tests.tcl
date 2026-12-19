# Test registrations for verification/unit/frontend (loaded by
# scripts/modelsim/runner.tcl). Packages are listed first.

runner::test tb_fe_fetch_replay -limit {50 us} -sources {
    rtl/common/cpu_types_pkg.vhd
    rtl/common/isa_pkg.vhd
    rtl/decode/instruction_fields.vhd
    rtl/decode/control_unit.vhd
    rtl/memory/unified_ram.vhd
    rtl/fetch/branch_predictor.vhd
    rtl/fetch/frontend/cpu_frontend.vhd
    verification/unit/common/tb_util_pkg.vhd
    verification/unit/frontend/fe_tb_pkg.vhd
    verification/unit/frontend/tb_fe_fetch_replay.vhd
}

runner::test tb_fe_redirects_control -limit {50 us} -sources {
    rtl/common/cpu_types_pkg.vhd
    rtl/common/isa_pkg.vhd
    rtl/decode/instruction_fields.vhd
    rtl/decode/control_unit.vhd
    rtl/memory/unified_ram.vhd
    rtl/fetch/branch_predictor.vhd
    rtl/fetch/frontend/cpu_frontend.vhd
    verification/unit/common/tb_util_pkg.vhd
    verification/unit/frontend/fe_tb_pkg.vhd
    verification/unit/frontend/tb_fe_redirects_control.vhd
}

runner::test tb_fe_interrupts_halt -limit {50 us} -sources {
    rtl/common/cpu_types_pkg.vhd
    rtl/common/isa_pkg.vhd
    rtl/decode/instruction_fields.vhd
    rtl/decode/control_unit.vhd
    rtl/memory/unified_ram.vhd
    rtl/fetch/branch_predictor.vhd
    rtl/fetch/frontend/cpu_frontend.vhd
    verification/unit/common/tb_util_pkg.vhd
    verification/unit/frontend/fe_tb_pkg.vhd
    verification/unit/frontend/tb_fe_interrupts_halt.vhd
}

runner::test tb_fe_stress_seeded -limit {200 us} -sources {
    rtl/common/cpu_types_pkg.vhd
    rtl/common/isa_pkg.vhd
    rtl/decode/instruction_fields.vhd
    rtl/decode/control_unit.vhd
    rtl/memory/unified_ram.vhd
    rtl/fetch/branch_predictor.vhd
    rtl/fetch/frontend/cpu_frontend.vhd
    verification/unit/common/tb_util_pkg.vhd
    verification/unit/frontend/fe_tb_pkg.vhd
    verification/unit/frontend/tb_fe_stress_seeded.vhd
}

# Phase 2D D01: the global 2-bit predictor alone (release 014).
runner::test tb_fe_branch_predictor -limit {1 ms} -sources {
    rtl/common/cpu_types_pkg.vhd
    rtl/fetch/branch_predictor.vhd
    verification/unit/common/tb_util_pkg.vhd
    verification/unit/execute/ex_ref_pkg.vhd
    verification/unit/frontend/tb_fe_branch_predictor.vhd
}
