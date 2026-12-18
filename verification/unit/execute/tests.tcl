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

# Phase 2D D03: the same two benches on the DSP shifter (USE_DSP_SHIFT).
foreach tb {tb_ex_execute_alu tb_ex_alu_series} {
    runner::test ${tb}_dsp -limit {10 us} -top $tb -generics {USE_DSP_SHIFT true} -sources [list \
        rtl/common/cpu_types_pkg.vhd \
        rtl/common/isa_pkg.vhd \
        rtl/execute/execute_alu.vhd \
        verification/unit/common/tb_util_pkg.vhd \
        verification/unit/execute/ex_ref_pkg.vhd \
        verification/unit/execute/$tb.vhd]
}
unset tb
