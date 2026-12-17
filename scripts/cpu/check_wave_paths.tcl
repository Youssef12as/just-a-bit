# check_wave_paths.tcl — Batch verification that EVERY signal path in
# wave_course.do (and wave_debug.do) resolves in ModelSim with -voptargs=+acc.
#
# Run from repo root:
#   vsim -c -do "do scripts/cpu/check_wave_paths.tcl"
# Honors env(CPU_TOP_OVERRIDE) if rtl/top/processor.vhd is absent.
# Exits 0 if every path resolves and is readable via `examine`; exits 1 otherwise.

proc fail_and_exit {msg} {
    puts "WAVE-CHECK FAIL: $msg"
    quit -force -code 1
}

# ModelSim `do` does not update [info script], whereas `source` does.
if {[file isfile [file join [pwd] scripts cpu wave_course.do]]} {
    set repo_root [file normalize [pwd]]
} else {
    set script_dir [file dirname [file normalize [info script]]]
    set repo_root  [file normalize [file join $script_dir .. ..]]
}

set prod_top [file join $repo_root rtl top processor.vhd]
if {[file isfile $prod_top]} {
    set top_src $prod_top
} elseif {[info exists ::env(CPU_TOP_OVERRIDE)] && $::env(CPU_TOP_OVERRIDE) ne ""} {
    set ov $::env(CPU_TOP_OVERRIDE)
    if {[file pathtype $ov] eq "relative"} {
        set top_src [file normalize [file join $repo_root $ov]]
    } else {
        set top_src [file normalize $ov]
    }
    puts "WAVE-CHECK NOTE: using CPU_TOP_OVERRIDE=$top_src"
} else {
    fail_and_exit "Missing production top $prod_top (set CPU_TOP_OVERRIDE for temporary top)"
}

if {![file isfile $top_src]} {
    fail_and_exit "Top source not found: $top_src"
}

set work_dir [file join $repo_root build phase2c wave_check]
file delete -force $work_dir
file mkdir $work_dir

set mem_file [file join $work_dir j1.mem]
set asm_py   [file join $repo_root assembler assembler.py]
set j1_asm   [file join $repo_root verification programs phase2c j1.asm]
if {[catch {exec python $asm_py $j1_asm -o $mem_file} err]} {
    fail_and_exit "Assembler failed: $err"
}

cd $work_dir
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
    [file join $repo_root rtl execute execute_alu.vhd] \
    [file join $repo_root rtl memory effective_address.vhd] \
    [file join $repo_root rtl memory stack_pointer.vhd] \
    [file join $repo_root rtl memory unified_ram.vhd] \
    [file join $repo_root rtl pipeline backend cpu_backend.vhd] \
    [file join $repo_root rtl fetch frontend cpu_frontend.vhd] \
    $top_src \
]
set tb_sources [list \
    [file join $repo_root verification unit common tb_util_pkg.vhd] \
    [file join $repo_root verification unit common mem_image_pkg.vhd] \
    [file join $repo_root verification integration cpu tb_cpu_program.vhd] \
]

foreach f $rtl_sources {
    if {[catch {vcom -quiet -93 -check_synthesis -work work $f} err]} {
        fail_and_exit "vcom failed on $f: $err"
    }
}
foreach f $tb_sources {
    if {[catch {vcom -quiet -2008 -work work $f} err]} {
        fail_and_exit "vcom failed on $f: $err"
    }
}

if {[catch {vsim -quiet -voptargs=+acc -t ps -onfinish stop \
    -gTEST_NAME=wave_check -gIMAGE_FILE=$mem_file -gMAX_CYCLES=120 \
    -gTRACE_FILE=[file join $work_dir trace.log] work.tb_cpu_program} err]} {
    fail_and_exit "vsim load failed: $err"
}

onbreak {resume}
run 1 ms

# Parse every signal path directly from wave_course.do and wave_debug.do
proc extract_wave_paths {do_file} {
    set paths {}
    set fh [open $do_file r]
    while {[gets $fh line] >= 0} {
        set t [string trim $line]
        if {[string match "add wave *" $t] && ![string match "*-divider*" $t]} {
            # Last Tcl list element is the signal path
            lappend paths [lindex $t end]
        }
    }
    close $fh
    return $paths
}

set course_do [file join $repo_root scripts cpu wave_course.do]
set debug_do  [file join $repo_root scripts cpu wave_debug.do]

set course_paths [extract_wave_paths $course_do]
set debug_paths  [extract_wave_paths $debug_do]

puts "WAVE-CHECK: course wave signal count = [llength $course_paths] (expected 16: CLK, Reset, Interrupt, IN.port, OUT.port, PC, SP, Flags, R0-R7)"
if {[llength $course_paths] != 16} {
    fail_and_exit "wave_course.do must contain exactly 16 signals, found [llength $course_paths]"
}

set missing 0
foreach label {course debug} list_var {course_paths debug_paths} {
    foreach sig [set $list_var] {
        set found [find signals $sig]
        set val ""
        set ex_err [catch {set val [examine -radix hex $sig]} err]
        if {$found eq "" || $ex_err != 0} {
            puts "WAVE-CHECK MISSING \[$label\]: $sig (find='$found', err='$err')"
            incr missing
        } else {
            puts [format "WAVE-CHECK OK \[%-6s\]: %-54s = %s" $label $sig $val]
        }
    }
}

if {$missing > 0} {
    fail_and_exit "$missing waveform signal path(s) failed to resolve"
}

puts "WAVE-CHECK: PASS (all [llength $course_paths] course + [llength $debug_paths] debug paths resolved at time=$now)"
quit -force -code 0
