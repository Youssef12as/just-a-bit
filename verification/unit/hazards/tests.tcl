# Hazard and forwarding tests (docs/phases/02A/claude.md C1, C2).

runner::test tb_ex_dependency_id -limit {100 us} -sources {
    rtl/common/cpu_types_pkg.vhd
    rtl/hazards/dependency_id.vhd
    verification/unit/common/tb_util_pkg.vhd
    verification/unit/execute/ex_ref_pkg.vhd
    verification/unit/hazards/tb_ex_dependency_id.vhd
}

runner::test tb_ex_forwarding_pipeline -limit {50 us} -sources {
    rtl/common/cpu_types_pkg.vhd
    rtl/common/isa_pkg.vhd
    rtl/hazards/dependency_id.vhd
    rtl/execute/operand_select.vhd
    rtl/execute/execute_alu.vhd
    verification/unit/common/tb_util_pkg.vhd
    verification/unit/execute/ex_ref_pkg.vhd
    verification/unit/hazards/tb_ex_forwarding_pipeline.vhd
}
