# Test registrations for verification/unit/common (loaded by
# scripts/modelsim/runner.tcl). Sources are repository-relative and compile
# in the order listed: packages first.

source [file join [file dirname [file normalize [info script]]] mem_fixtures.tcl]

runner::test tb_cpu_types_pkg -limit {1 us} -sources {
    rtl/common/cpu_types_pkg.vhd
    verification/unit/common/tb_util_pkg.vhd
    verification/unit/common/tb_cpu_types_pkg.vhd
}

runner::test tb_isa_pkg -limit {1 us} -sources {
    rtl/common/cpu_types_pkg.vhd
    rtl/common/isa_pkg.vhd
    verification/unit/common/tb_util_pkg.vhd
    verification/unit/common/tb_isa_pkg.vhd
}

runner::test tb_mem_image_reader -limit {1 us} -setup mem_fixtures::generate -sources {
    rtl/common/cpu_types_pkg.vhd
    verification/unit/common/tb_util_pkg.vhd
    verification/unit/common/mem_image_pkg.vhd
    verification/unit/common/tb_mem_image_reader.vhd
}

# Accepts an external image: run_tests.py run tb_mem_image_check --image <file>
runner::test tb_mem_image_check -limit {1 us} -setup mem_fixtures::generate \
    -image_generic G_IMAGE -sources {
    verification/unit/common/tb_util_pkg.vhd
    verification/unit/common/mem_image_pkg.vhd
    verification/unit/common/tb_mem_image_check.vhd
}
