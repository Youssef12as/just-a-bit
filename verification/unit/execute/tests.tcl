# Execute-stage component tests (docs/phases/02A/claude.md C2, C3).

runner::test tb_ex_operand_select -limit {1 us} -sources {
    rtl/common/cpu_types_pkg.vhd
    rtl/execute/operand_select.vhd
    verification/unit/common/tb_util_pkg.vhd
    verification/unit/execute/ex_ref_pkg.vhd
    verification/unit/execute/tb_ex_operand_select.vhd
}

runner::test tb_ex_execute_alu -limit {10 us} -sources {
    rtl/common/cpu_types_pkg.vhd
    rtl/common/isa_pkg.vhd
    rtl/execute/execute_alu.vhd
    verification/unit/common/tb_util_pkg.vhd
    verification/unit/execute/ex_ref_pkg.vhd
    verification/unit/execute/tb_ex_execute_alu.vhd
}

runner::test tb_ex_alu_series -limit {10 us} -sources {
    rtl/common/cpu_types_pkg.vhd
    rtl/common/isa_pkg.vhd
    rtl/execute/execute_alu.vhd
    verification/unit/common/tb_util_pkg.vhd
    verification/unit/execute/ex_ref_pkg.vhd
    verification/unit/execute/tb_ex_alu_series.vhd
}
