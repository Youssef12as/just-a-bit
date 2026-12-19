# wave_predict.do - Branch prediction and recovery (Phase 2D).
#
# Source after wave_course.do. Fetch side: the header in ID, its Word 2 on
# ram_q (T in the low 12 bits), id_next_pc (F at a two-word issue), whether a
# taken prediction issued (id_pred), the fetch grant and the RAM address that
# was fetched. EX2 side: the branch's original PC (bp_pc, simulation only),
# prediction, outcome, miss, the correction (branch_redirect, branch_pc) and
# the flags. The global predictor state exists only with
# ENABLE_DYNAMIC_PREDICTOR = true.

onerror {resume}
quietly WaveActivateNextPane {} 0

add wave -noupdate -divider {Prediction: fetch side}
add wave -noupdate -label issue                         /tb_cpu_program/dut/issue
add wave -noupdate -radix hexadecimal -label id_header  /tb_cpu_program/dut/cpu_frontend_i/id_header_r
add wave -noupdate -radix hexadecimal -label {ram_q (Word 2 = T)} /tb_cpu_program/dut/ram_q
add wave -noupdate -radix hexadecimal -label {id_next_pc (F)}     /tb_cpu_program/dut/id_next_pc
add wave -noupdate -label {id_pred (taken prediction issued)}    /tb_cpu_program/dut/id_pred
add wave -noupdate -label fetch_grant                   /tb_cpu_program/dut/cpu_frontend_i/fetch_grant_s
add wave -noupdate -radix hexadecimal -label ram_addr   /tb_cpu_program/dut/ram_addr
add wave -noupdate -radix hexadecimal -label fetch_pc   /tb_cpu_program/dut/cpu_frontend_i/fetch_pc_r

add wave -noupdate -divider {Resolution in EX2}
add wave -noupdate -label bp_valid                      /tb_cpu_program/dut/bp_valid
add wave -noupdate -radix hexadecimal -label {bp_pc (original PC)} /tb_cpu_program/dut/bp_pc
add wave -noupdate -label bp_pred                       /tb_cpu_program/dut/bp_pred
add wave -noupdate -label bp_actual                     /tb_cpu_program/dut/bp_actual
add wave -noupdate -label bp_miss                       /tb_cpu_program/dut/bp_miss
add wave -noupdate -label {branch_redirect (correction)} /tb_cpu_program/dut/branch_redirect
add wave -noupdate -radix hexadecimal -label branch_pc  /tb_cpu_program/dut/branch_pc
add wave -noupdate -radix binary -label {Flags (C,N,Z)} /tb_cpu_program/dut/cpu_backend_i/ccr

if {[llength [find signals /tb_cpu_program/dut/cpu_frontend_i/g_dynamic/u_bp/state]] > 0} {
    add wave -noupdate -divider {Global 2-bit predictor (dynamic build)}
    add wave -noupdate -radix binary -label {predictor state (11 strong T, 10 weak T, 01 weak NT, 00 strong NT)} /tb_cpu_program/dut/cpu_frontend_i/g_dynamic/u_bp/state
}

TreeUpdate [SetDefaultTree]
update
