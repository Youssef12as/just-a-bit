# Phase 2B backend tests (docs/phases/02B/claude.md, verification_matrix.md).

set be_sources {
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
    verification/unit/common/tb_util_pkg.vhd
    verification/unit/execute/ex_ref_pkg.vhd
    verification/unit/backend/tb_be_backend.vhd
}

runner::test tb_be_directed -limit {5 ms} -top tb_be_backend -sources $be_sources \
    -generics {TEST tb_be_directed SUITE directed SEED 20260}
foreach seed {20261 20262} {
    runner::test tb_be_random_$seed -limit {5 ms} -top tb_be_backend -sources $be_sources \
        -generics [list TEST tb_be_random_$seed SUITE random SEED $seed]
}
# Phase 2D: the same benches on the optimized backend (USE_SYNC_RF, USE_DSP_SHIFT).
runner::test tb_be_directed_opt -limit {5 ms} -top tb_be_backend -sources $be_sources \
    -generics {TEST tb_be_directed_opt SUITE directed SEED 20260 USE_SYNC_RF true USE_DSP_SHIFT true}
foreach seed {20261 20262} {
    runner::test tb_be_random_${seed}_opt -limit {5 ms} -top tb_be_backend -sources $be_sources \
        -generics [list TEST tb_be_random_${seed}_opt SUITE random SEED $seed USE_SYNC_RF true USE_DSP_SHIFT true]
}
# Phase 2D addendum: dsp_only, the asynchronous register file with the DSP shifter.
runner::test tb_be_directed_dsp -limit {5 ms} -top tb_be_backend -sources $be_sources \
    -generics {TEST tb_be_directed_dsp SUITE directed SEED 20260 USE_SYNC_RF false USE_DSP_SHIFT true}
foreach seed {20261 20262} {
    runner::test tb_be_random_${seed}_dsp -limit {5 ms} -top tb_be_backend -sources $be_sources \
        -generics [list TEST tb_be_random_${seed}_dsp SUITE random SEED $seed USE_SYNC_RF false USE_DSP_SHIFT true]
}
unset be_sources seed
