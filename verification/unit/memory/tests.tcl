# Test registrations for verification/unit/memory (loaded by
# scripts/modelsim/runner.tcl). Packages are listed first.

runner::test tb_dm_unified_ram -limit {50 us} -sources {
    rtl/common/cpu_types_pkg.vhd
    rtl/memory/unified_ram.vhd
    verification/unit/common/tb_util_pkg.vhd
    verification/unit/memory/tb_dm_unified_ram.vhd
}

runner::test tb_dm_effective_address -limit {10 us} -sources {
    rtl/common/cpu_types_pkg.vhd
    rtl/memory/effective_address.vhd
    verification/unit/common/tb_util_pkg.vhd
    verification/unit/memory/tb_dm_effective_address.vhd
}

runner::test tb_dm_stack_pointer -limit {50 us} -sources {
    rtl/common/cpu_types_pkg.vhd
    rtl/memory/stack_pointer.vhd
    verification/unit/common/tb_util_pkg.vhd
    verification/unit/memory/tb_dm_stack_pointer.vhd
}

runner::test tb_dm_memory_stack_subsystem -limit {20 us} -sources {
    rtl/common/cpu_types_pkg.vhd
    rtl/memory/unified_ram.vhd
    rtl/memory/effective_address.vhd
    rtl/memory/stack_pointer.vhd
    verification/unit/common/tb_util_pkg.vhd
    verification/unit/memory/tb_dm_memory_stack_subsystem.vhd
}
