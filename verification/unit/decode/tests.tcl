# Test registrations for verification/unit/decode (loaded by
# scripts/modelsim/runner.tcl). Packages are listed first.

runner::test tb_dm_instruction_fields -limit {100 us} -sources {
    rtl/common/cpu_types_pkg.vhd
    rtl/common/isa_pkg.vhd
    rtl/decode/instruction_fields.vhd
    verification/unit/common/tb_util_pkg.vhd
    verification/unit/decode/tb_dm_instruction_fields.vhd
}

runner::test tb_dm_control_unit -limit {10 us} -sources {
    rtl/common/cpu_types_pkg.vhd
    rtl/common/isa_pkg.vhd
    rtl/decode/control_unit.vhd
    verification/unit/common/tb_util_pkg.vhd
    verification/unit/decode/tb_dm_control_unit.vhd
}

runner::test tb_dm_decode_operands -limit {10 us} -sources {
    rtl/common/cpu_types_pkg.vhd
    rtl/decode/decode_operands.vhd
    verification/unit/common/tb_util_pkg.vhd
    verification/unit/decode/tb_dm_decode_operands.vhd
}

runner::test tb_dm_register_file -limit {20 us} -sources {
    rtl/common/cpu_types_pkg.vhd
    rtl/decode/register_file.vhd
    verification/unit/common/tb_util_pkg.vhd
    verification/unit/decode/tb_dm_register_file.vhd
}

runner::test tb_dm_decode_datapath -limit {10 us} -sources {
    rtl/common/cpu_types_pkg.vhd
    rtl/common/isa_pkg.vhd
    rtl/decode/instruction_fields.vhd
    rtl/decode/control_unit.vhd
    rtl/decode/register_file.vhd
    rtl/decode/decode_operands.vhd
    verification/unit/common/tb_util_pkg.vhd
    verification/unit/decode/tb_dm_decode_datapath.vhd
}

# Phase 2D D02: the register file with the synchronous read (USE_SYNC_RF).
runner::test tb_dm_register_file_sync -limit {1 ms} -sources {
    rtl/common/cpu_types_pkg.vhd
    rtl/decode/register_file.vhd
    verification/unit/common/tb_util_pkg.vhd
    verification/unit/execute/ex_ref_pkg.vhd
    verification/unit/decode/tb_dm_register_file_sync.vhd
}
