# demo_wave.do — One-command ModelSim waveform demo launcher.
#
# Usage from repo root in ModelSim GUI or Transcript:
#   do scripts/cpu/demo_wave.do
#
# Optional Tcl variables you can set before calling `do scripts/cpu/demo_wave.do`:
#   set DEMO_ASM   "verification/programs/phase2c/j1.asm"   ;# .asm or .mem path
#   set DEMO_STIM  ""                                       ;# optional stimulus file
#   set DEMO_TOP   "rtl/top/processor.vhd"                  ;# defaults to production top
#   set DEMO_ALU   "rtl/execute/execute_alu.vhd"            ;# defaults to production ALU
#   set DEMO_MAX   200                                      ;# max cycles after reset
#   set DEMO_DEBUG 0                                        ;# set 1 to also load wave_debug.do
#
# If DEMO_TOP is unset and rtl/top/processor.vhd is absent, honors env(CPU_TOP_OVERRIDE)
# if explicitly set; otherwise fails clearly with a missing-source error.

onerror {abort}

# ModelSim `do` does not update [info script], whereas `source` does.
if {[file isfile [file join [pwd] scripts cpu wave_course.do]]} {
    set repo_root [file normalize [pwd]]
} else {
    set script_dir [file dirname [file normalize [info script]]]
    set repo_root  [file normalize [file join $script_dir .. ..]]
}

if {![info exists DEMO_ASM] || $DEMO_ASM eq ""} {
    set DEMO_ASM [file join $repo_root verification programs phase2c j1.asm]
} elseif {[file pathtype $DEMO_ASM] eq "relative"} {
    set DEMO_ASM [file normalize [file join $repo_root $DEMO_ASM]]
}

if {![info exists DEMO_STIM]} {
    set DEMO_STIM ""
} elseif {$DEMO_STIM ne "" && [file pathtype $DEMO_STIM] eq "relative"} {
    set DEMO_STIM [file normalize [file join $repo_root $DEMO_STIM]]
}

if {![info exists DEMO_TOP] || $DEMO_TOP eq ""} {
    set prod_top [file join $repo_root rtl top processor.vhd]
    if {[file isfile $prod_top]} {
        set DEMO_TOP $prod_top
    } elseif {[info exists ::env(CPU_TOP_OVERRIDE)] && $::env(CPU_TOP_OVERRIDE) ne ""} {
        set ov $::env(CPU_TOP_OVERRIDE)
        if {[file pathtype $ov] eq "relative"} {
            set DEMO_TOP [file normalize [file join $repo_root $ov]]
        } else {
            set DEMO_TOP [file normalize $ov]
        }
        puts "DEMO_WAVE NOTE: using CPU_TOP_OVERRIDE=$DEMO_TOP (production rtl/top/processor.vhd absent)"
    } else {
        error "Missing production top: $prod_top (set DEMO_TOP or CPU_TOP_OVERRIDE for temporary top)"
    }
} elseif {[file pathtype $DEMO_TOP] eq "relative"} {
    set DEMO_TOP [file normalize [file join $repo_root $DEMO_TOP]]
}

if {![info exists DEMO_ALU] || $DEMO_ALU eq ""} {
    set DEMO_ALU [file join $repo_root rtl execute execute_alu.vhd]
} elseif {[file pathtype $DEMO_ALU] eq "relative"} {
    set DEMO_ALU [file normalize [file join $repo_root $DEMO_ALU]]
}

if {![info exists DEMO_MAX] || $DEMO_MAX eq ""} {
    set DEMO_MAX 200
}
if {![info exists DEMO_DEBUG]} {
    set DEMO_DEBUG 0
}

if {![file isfile $DEMO_TOP]} {
    error "Top source not found: $DEMO_TOP"
}
if {![file isfile $DEMO_ALU]} {
    error "ALU source not found: $DEMO_ALU"
}
if {![file isfile $DEMO_ASM]} {
    error "Program file not found: $DEMO_ASM"
}

set work_dir [file join $repo_root build phase2c demo_wave]
file mkdir $work_dir
set mem_file [file join $work_dir program.mem]

if {[string tolower [file extension $DEMO_ASM]] eq ".asm"} {
    set asm_py [file join $repo_root assembler assembler.py]
    puts "DEMO_WAVE: assembling $DEMO_ASM -> $mem_file"
    exec python $asm_py $DEMO_ASM -o $mem_file
} else {
    file copy -force $DEMO_ASM $mem_file
}

set orig_pwd [pwd]
cd $work_dir
if {[file isdirectory work]} {
    vdel -all -lib work
}
vlib work

set rtl_sources [list \
    [file join $repo_root rtl common cpu_types_pkg.vhd] \
    [file join $repo_root rtl common isa_pkg.vhd] \
    [file join $repo_root rtl decode instruction_fields.vhd] \
    [file join $repo_root rtl decode control_unit.vhd] \
    [file join $repo_root rtl decode register_file.vhd] \
    [file join $repo_root rtl decode decode_operands.vhd] \
    [file join $repo_root rtl hazards dependency_id.vhd] \
    [file join $repo_root rtl execute operand_select.vhd] \
    $DEMO_ALU \
    [file join $repo_root rtl memory effective_address.vhd] \
    [file join $repo_root rtl memory stack_pointer.vhd] \
    [file join $repo_root rtl memory unified_ram.vhd] \
    [file join $repo_root rtl pipeline backend cpu_backend.vhd] \
    [file join $repo_root rtl fetch frontend cpu_frontend.vhd] \
    $DEMO_TOP \
]

set tb_sources [list \
    [file join $repo_root verification unit common tb_util_pkg.vhd] \
    [file join $repo_root verification unit common mem_image_pkg.vhd] \
    [file join $repo_root verification integration cpu tb_cpu_program.vhd] \
]

puts "DEMO_WAVE: compiling RTL (VHDL-93) with ALU=$DEMO_ALU and TOP=$DEMO_TOP"
foreach f $rtl_sources {
    vcom -quiet -93 -check_synthesis -work work $f
}
foreach f $tb_sources {
    vcom -quiet -2008 -work work $f
}

set gargs [list \
    "-gTEST_NAME=demo_wave" \
    "-gIMAGE_FILE=$mem_file" \
    "-gMAX_CYCLES=$DEMO_MAX" \
    "-gTRACE_FILE=[file join $work_dir demo_trace.log]" \
]
if {$DEMO_STIM ne ""} {
    lappend gargs "-gSTIM_FILE=$DEMO_STIM"
}

puts "DEMO_WAVE: loading tb_cpu_program with -voptargs=+acc"
vsim -voptargs=+acc -t ps -onfinish stop {*}$gargs work.tb_cpu_program

source [file join $repo_root scripts cpu wave_course.do]
if {$DEMO_DEBUG} {
    source [file join $repo_root scripts cpu wave_debug.do]
}

run 1 ms
if {[info exists now] && $now > 41000000} {
    wave zoom range 40960ns $now
}
cd $orig_pwd
puts "DEMO_WAVE: complete (time=$now). Zoomed to active post-preload execution window."
