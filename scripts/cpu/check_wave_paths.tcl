# check_wave_paths.tcl — Batch verification that EVERY signal path in
# wave_course.do (and wave_debug.do) resolves in ModelSim with -voptargs=+acc,
# AND that the underlying simulation completes cleanly with the exact fresh
# `PASS wave_check` marker (never masking image errors, assertions, or timeouts).
#
# Run from repo root:
#   vsim -c -do "do scripts/cpu/check_wave_paths.tcl"
#
# Optional environment overrides:
#   CPU_TOP_OVERRIDE : temporary top VHDL file if rtl/top/processor.vhd is absent
#   WAVE_CHECK_ASM   : .asm or .mem program (default: verification/programs/phase2c/j1.asm)
#   WAVE_CHECK_STIM  : optional .stim file (fails immediately if set but missing)
#   WAVE_CHECK_MAX   : max active cycles (default: 120)
#
# Exits 0 only if simulation passes cleanly AND every waveform signal path resolves.

set orig_pwd [pwd]

proc fail_and_exit {msg} {
    global orig_pwd
    catch {quit -sim}
    catch {cd $orig_pwd}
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

if {[info exists ::env(WAVE_CHECK_ASM)] && $::env(WAVE_CHECK_ASM) ne ""} {
    set prog_src $::env(WAVE_CHECK_ASM)
    if {[file pathtype $prog_src] eq "relative"} {
        set prog_src [file normalize [file join $repo_root $prog_src]]
    } else {
        set prog_src [file normalize $prog_src]
    }
} else {
    set prog_src [file join $repo_root verification programs phase2c j1.asm]
}
if {![file isfile $prog_src]} {
    fail_and_exit "Program source not found: $prog_src"
}

set stim_src ""
if {[info exists ::env(WAVE_CHECK_STIM)] && $::env(WAVE_CHECK_STIM) ne ""} {
    set stim_src $::env(WAVE_CHECK_STIM)
    if {[file pathtype $stim_src] eq "relative"} {
        set stim_src [file normalize [file join $repo_root $stim_src]]
    } else {
        set stim_src [file normalize $stim_src]
    }
    if {![file isfile $stim_src]} {
        fail_and_exit "Stimulus file not found: $stim_src (refusing to fall back silently)"
    }
}

set max_cycles 120
if {[info exists ::env(WAVE_CHECK_MAX)] && $::env(WAVE_CHECK_MAX) ne ""} {
    set max_cycles $::env(WAVE_CHECK_MAX)
}

# Fresh unique directory per run under build/phase2c/wave_check (never erases existing dirs or reuses stale markers)
set work_base [file join $repo_root build phase2c wave_check]
file mkdir $work_base
set work_dir ""
for {set attempt 0} {$attempt < 32} {incr attempt} {
    set cand [file join $work_base "r_[expr {[clock clicks] & 0xFFFF}]_$attempt"]
    if {![file exists $cand]} {
        file mkdir $cand
        set work_dir $cand
        break
    }
}
if {$work_dir eq ""} {
    fail_and_exit "Could not allocate fresh work directory under $work_base"
}

set mem_file [file join $work_dir j1.mem]
set asm_py   [file join $repo_root assembler assembler.py]
set prog_ext [string tolower [file extension $prog_src]]
if {$prog_ext eq ".asm"} {
    if {[catch {exec python $asm_py $prog_src -o $mem_file} err]} {
        fail_and_exit "Assembler failed on $prog_src: $err"
    }
} elseif {$prog_ext eq ".mem"} {
    if {[catch {file copy -force $prog_src $mem_file} err]} {
        fail_and_exit "Failed to stage image $prog_src: $err"
    }
} else {
    fail_and_exit "Unsupported program extension '$prog_ext' (expected .asm or .mem)"
}

if {$stim_src ne ""} {
    if {[catch {file copy -force $stim_src [file join $work_dir wave.stim]} err]} {
        fail_and_exit "Failed to stage stimulus $stim_src: $err"
    }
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

# Use simple space-free local names after `cd $work_dir` to avoid vsim-3351 on paths with spaces
set gargs [list \
    "-gTEST_NAME=wave_check" \
    "-gIMAGE_FILE=j1.mem" \
    "-gMAX_CYCLES=$max_cycles" \
    "-gTRACE_FILE=trace.log" \
    "-gREQUIRE_HALT=true" \
    "-gREQUIRE_STIM_FIRED=true" \
]
if {$stim_src ne ""} {
    lappend gargs "-gSTIM_FILE=wave.stim"
}

if {[catch {vsim -quiet -voptargs=+acc -t ps -onfinish stop {*}$gargs work.tb_cpu_program} err]} {
    fail_and_exit "vsim load failed: $err"
}

set BreakOnAssertion 2
onbreak {resume}
set sim_limit_ns [expr {(4096 + $max_cycles + 120) * 10}]
run ${sim_limit_ns} ns

# Require exact fresh PASS marker and clean halt summary
if {![file isfile tb_result.txt]} {
    fail_and_exit "missing fresh tb_result.txt (simulation errored, failed check, or timed out; runStatus=[runStatus -full])"
}
set fh [open tb_result.txt r]
set result [string trim [read $fh]]
close $fh
if {$result ne "PASS wave_check"} {
    fail_and_exit "bench returned '$result' (expected 'PASS wave_check')"
}

if {![file isfile trace.log]} {
    fail_and_exit "missing trace.log"
}
set tfh [open trace.log r]
set trace_txt [read $tfh]
close $tfh
if {[string first "SUMMARY " $trace_txt] < 0 || [string first "halted=true" $trace_txt] < 0} {
    fail_and_exit "trace.log missing clean halted SUMMARY"
}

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

puts "WAVE-CHECK: PASS (clean PASS wave_check + all [llength $course_paths] course + [llength $debug_paths] debug paths resolved at time=$now)"
catch {quit -sim}
catch {cd $orig_pwd}
quit -force -code 0
