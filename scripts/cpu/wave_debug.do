# wave_debug.do — Diagnostic pipeline, hazard, and unified RAM waveform.
#
# Kept intentionally separate from scripts/cpu/wave_course.do so the course
# demo view remains uncluttered. Source after wave_course.do if debugging.

onerror {resume}
quietly WaveActivateNextPane {} 0

add wave -noupdate -divider {Frontend / Issue / Control}
add wave -noupdate -label halted          /tb_cpu_program/dut/halted
add wave -noupdate -label id_valid        /tb_cpu_program/dut/id_valid
add wave -noupdate -label issue           /tb_cpu_program/dut/issue
add wave -noupdate -label two_word        /tb_cpu_program/dut/two_word
add wave -noupdate -label swap_step       /tb_cpu_program/dut/swap_step
add wave -noupdate -label load_stall      /tb_cpu_program/dut/load_stall
add wave -noupdate -label branch_redirect /tb_cpu_program/dut/branch_redirect
add wave -noupdate -radix hexadecimal -label branch_pc  /tb_cpu_program/dut/branch_pc
add wave -noupdate -radix hexadecimal -label id_next_pc /tb_cpu_program/dut/id_next_pc
add wave -noupdate -radix hexadecimal -label id_imm     /tb_cpu_program/dut/id_imm

add wave -noupdate -divider {Interrupt / Stack / Return}
add wave -noupdate -label fsm_push    /tb_cpu_program/dut/fsm_push
add wave -noupdate -label restore_rti /tb_cpu_program/dut/restore_rti
add wave -noupdate -label mem_ret     /tb_cpu_program/dut/mem_ret
add wave -noupdate -label mem_rti     /tb_cpu_program/dut/mem_rti
add wave -noupdate -label sw_int      /tb_cpu_program/dut/sw_int
add wave -noupdate -label in_isr      /tb_cpu_program/dut/cpu_frontend_i/in_isr_r

add wave -noupdate -divider {Unified RAM & Writeback}
add wave -noupdate -label ram_we    /tb_cpu_program/dut/ram_we
add wave -noupdate -radix hexadecimal -label ram_addr  /tb_cpu_program/dut/ram_addr
add wave -noupdate -radix hexadecimal -label ram_wdata /tb_cpu_program/dut/ram_wdata
add wave -noupdate -radix hexadecimal -label ram_q     /tb_cpu_program/dut/ram_q
add wave -noupdate -label mem_read  /tb_cpu_program/dut/mem_read
add wave -noupdate -label mem_write /tb_cpu_program/dut/mem_write
add wave -noupdate -label rf_we     /tb_cpu_program/dut/cpu_backend_i/rf_we
add wave -noupdate -radix unsigned    -label wb_rd   /tb_cpu_program/dut/cpu_backend_i/wb_rd
add wave -noupdate -radix hexadecimal -label wb_data /tb_cpu_program/dut/cpu_backend_i/wb_data
add wave -noupdate -label out_we    /tb_cpu_program/dut/out_we
add wave -noupdate -radix hexadecimal -label raw_out /tb_cpu_program/dut/raw_out
add wave -noupdate -divider {Register file storage}
add wave -noupdate -radix hexadecimal -label {RF storage (raw: a register reads 0 while its valid bit is 0)} /tb_cpu_program/dut/cpu_backend_i/u_rf/regs
add wave -noupdate -radix binary      -label {RF valid (R7..R0)} /tb_cpu_program/rf_valid_view

TreeUpdate [SetDefaultTree]
update
