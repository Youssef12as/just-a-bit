# wave_course.do — Clean course-spec ModelSim waveform for CMPS 301 processor.
#
# Adds ONLY the required signals (docs/phases/02C/antigravity.md A4, interface.md):
#   R0-R7 (hex: the values an instruction reads, from the testbench's
#   read-only regs_view: the register file storage, with 0 for a register not
#   written since reset in the block-RAM register file), PC (fetch_pc_r, hex), SP (hex),
#   Flags (C,N,Z bits 2,1,0, binary), CLK, Reset, Interrupt, IN.port (hex),
#   OUT.port (held registered OUT, hex).
#
# Diagnostic pipeline/memory signals live separately in scripts/cpu/wave_debug.do.
# Requires simulation loaded with visibility enabled (vsim -voptargs=+acc).

onerror {resume}
quietly WaveActivateNextPane {} 0

# Control and external I/O pins
add wave -noupdate -divider {System & I/O}
add wave -noupdate -label CLK       /tb_cpu_program/clk
add wave -noupdate -label Reset     /tb_cpu_program/rst
add wave -noupdate -label Interrupt /tb_cpu_program/hwint
add wave -noupdate -radix hexadecimal -label IN.port  /tb_cpu_program/in_port
add wave -noupdate -radix hexadecimal -label OUT.port /tb_cpu_program/out_port

# Architectural state: PC (fetch pointer, NOT retiring PC), SP, Flags (C,N,Z)
add wave -noupdate -divider {PC / SP / Flags}
add wave -noupdate -radix hexadecimal -label {PC (fetch_pc_r)} /tb_cpu_program/dut/cpu_frontend_i/fetch_pc_r
add wave -noupdate -radix hexadecimal -label SP                /tb_cpu_program/dut/sp_addr
add wave -noupdate -radix binary      -label {Flags (C,N,Z)}   /tb_cpu_program/dut/cpu_backend_i/ccr

# General-purpose registers as read by instructions (R0 is writable; all are 0 after reset)
add wave -noupdate -divider {Registers R0-R7}
add wave -noupdate -radix hexadecimal -label R0 {/tb_cpu_program/regs_view(0)}
add wave -noupdate -radix hexadecimal -label R1 {/tb_cpu_program/regs_view(1)}
add wave -noupdate -radix hexadecimal -label R2 {/tb_cpu_program/regs_view(2)}
add wave -noupdate -radix hexadecimal -label R3 {/tb_cpu_program/regs_view(3)}
add wave -noupdate -radix hexadecimal -label R4 {/tb_cpu_program/regs_view(4)}
add wave -noupdate -radix hexadecimal -label R5 {/tb_cpu_program/regs_view(5)}
add wave -noupdate -radix hexadecimal -label R6 {/tb_cpu_program/regs_view(6)}
add wave -noupdate -radix hexadecimal -label R7 {/tb_cpu_program/regs_view(7)}

TreeUpdate [SetDefaultTree]
configure wave -namecolwidth 190
configure wave -valuecolwidth 110
configure wave -justifyvalue left
configure wave -signalnamewidth 0
configure wave -snapdistance 10
configure wave -datasetprefix 0
configure wave -rowmargin 4
configure wave -childrowmargin 2
configure wave -gridoffset 0
configure wave -gridperiod 1
configure wave -griddelta 40
configure wave -timeline 0
configure wave -timelineunits ns
update

# Zoom to the active execution window after the 4096-word preload (40980 ns)
if {[info exists now] && $now > 41000000} {
    wave zoom range 40960ns $now
} else {
    wave zoom full
}
