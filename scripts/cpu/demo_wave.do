# demo_wave.do — One-command ModelSim waveform demo launcher.
#
# Usage from repo root in ModelSim GUI or Transcript:
#   do scripts/cpu/demo_wave.do
#
# Optional Tcl variables you can set before calling `do scripts/cpu/demo_wave.do`:
#   set DEMO_ASM    "verification/programs/phase2c/j1.asm"  ;# .asm or .mem path
#   set DEMO_STIM   ""                                      ;# optional stimulus file (must exist if set)
#   set DEMO_EXPECT ""                                      ;# optional expect file (must exist if set)
#   set DEMO_TOP    "rtl/top/processor.vhd"                 ;# defaults to production top
#   set DEMO_ALU    "rtl/execute/execute_alu.vhd"           ;# defaults to production ALU
#   set DEMO_MAX    200                                     ;# max cycles after reset
#   set DEMO_DEBUG  0                                       ;# set 1 to also load wave_debug.do
#   set DEMO_PROFILE   reference                            ;# reference | optimized | dsp_only
#   set DEMO_PREDICTOR static                               ;# static | dynamic
#   set DEMO_PREDICT   1                                    ;# load wave_predict.do (default: 1 if dynamic)
#
# If DEMO_TOP is unset and rtl/top/processor.vhd is absent, honors env(CPU_TOP_OVERRIDE)
# if explicitly set; otherwise fails clearly with a missing-source error.
# Always restores the caller's working directory on both success and errors.

set _demo_orig_pwd [pwd]

set _demo_rc [catch {
    # ModelSim `do` does not update [info script], whereas `source` does.
    if {[file isfile [file join [pwd] scripts cpu wave_course.do]]} {
        set repo_root [file normalize [pwd]]
    } else {
        set script_dir [file dirname [file normalize [info script]]]
        set repo_root  [file normalize [file join $script_dir .. ..]]
    }

    if {![info exists DEMO_ASM] || $DEMO_ASM eq ""} {
        set _demo_asm [file join $repo_root verification programs phase2c j1.asm]
    } elseif {[file pathtype $DEMO_ASM] eq "relative"} {
        set _demo_asm [file normalize [file join $repo_root $DEMO_ASM]]
    } else {
        set _demo_asm [file normalize $DEMO_ASM]
    }

    set _demo_stim ""
    if {[info exists DEMO_STIM] && $DEMO_STIM ne ""} {
        if {[file pathtype $DEMO_STIM] eq "relative"} {
            set _demo_stim [file normalize [file join $repo_root $DEMO_STIM]]
        } else {
            set _demo_stim [file normalize $DEMO_STIM]
        }
        if {![file isfile $_demo_stim]} {
            error "Stimulus file not found: $_demo_stim (refusing to fall back silently to an unstimulated demo)"
        }
    }

    set _demo_expect ""
    if {[info exists DEMO_EXPECT] && $DEMO_EXPECT ne ""} {
        if {[file pathtype $DEMO_EXPECT] eq "relative"} {
            set _demo_expect [file normalize [file join $repo_root $DEMO_EXPECT]]
        } else {
            set _demo_expect [file normalize $DEMO_EXPECT]
        }
        if {![file isfile $_demo_expect]} {
            error "Expect file not found: $_demo_expect"
        }
    }

    if {![info exists DEMO_TOP] || $DEMO_TOP eq ""} {
        set prod_top [file join $repo_root rtl top processor.vhd]
        if {[file isfile $prod_top]} {
            set _demo_top $prod_top
        } elseif {[info exists ::env(CPU_TOP_OVERRIDE)] && $::env(CPU_TOP_OVERRIDE) ne ""} {
            set ov $::env(CPU_TOP_OVERRIDE)
            if {[file pathtype $ov] eq "relative"} {
                set _demo_top [file normalize [file join $repo_root $ov]]
            } else {
                set _demo_top [file normalize $ov]
            }
            puts "DEMO_WAVE NOTE: using CPU_TOP_OVERRIDE=$_demo_top (production rtl/top/processor.vhd absent)"
        } else {
            error "Missing production top: $prod_top (set DEMO_TOP or CPU_TOP_OVERRIDE for temporary top)"
        }
    } elseif {[file pathtype $DEMO_TOP] eq "relative"} {
        set _demo_top [file normalize [file join $repo_root $DEMO_TOP]]
    } else {
        set _demo_top [file normalize $DEMO_TOP]
    }

    if {![info exists DEMO_ALU] || $DEMO_ALU eq ""} {
        set _demo_alu [file join $repo_root rtl execute execute_alu.vhd]
    } elseif {[file pathtype $DEMO_ALU] eq "relative"} {
        set _demo_alu [file normalize [file join $repo_root $DEMO_ALU]]
    } else {
        set _demo_alu [file normalize $DEMO_ALU]
    }

    if {![info exists DEMO_MAX] || $DEMO_MAX eq ""} {
        set _demo_max 200
    } else {
        set _demo_max $DEMO_MAX
    }
    if {![info exists DEMO_DEBUG]} {
        set _demo_debug 0
    } else {
        set _demo_debug $DEMO_DEBUG
    }
    # docs/phases/02D/optimization.md
    set _demo_profile reference
    if {[info exists DEMO_PROFILE] && $DEMO_PROFILE ne ""} { set _demo_profile $DEMO_PROFILE }
    set _demo_predictor static
    if {[info exists DEMO_PREDICTOR] && $DEMO_PREDICTOR ne ""} { set _demo_predictor $DEMO_PREDICTOR }
    switch -- $_demo_profile {
        reference { set _demo_sync false; set _demo_dsp false }
        optimized { set _demo_sync true;  set _demo_dsp true }
        dsp_only  { set _demo_sync false; set _demo_dsp true }
        default   { error "unknown DEMO_PROFILE '$_demo_profile' (reference, optimized or dsp_only)" }
    }
    switch -- $_demo_predictor {
        static  { set _demo_dyn false }
        dynamic { set _demo_dyn true }
        default { error "unknown DEMO_PREDICTOR '$_demo_predictor' (static or dynamic)" }
    }
    if {[info exists DEMO_PREDICT] && $DEMO_PREDICT ne ""} {
        set _demo_predict $DEMO_PREDICT
    } else {
        set _demo_predict [expr {$_demo_dyn ? 1 : 0}]
    }

    if {![file isfile $_demo_top]} {
        error "Top source not found: $_demo_top"
    }
    if {![file isfile $_demo_alu]} {
        error "ALU source not found: $_demo_alu"
    }
    if {![file isfile $_demo_asm]} {
        error "Program file not found: $_demo_asm"
    }

    set prog_ext [string tolower [file extension $_demo_asm]]
    if {$prog_ext ne ".asm" && $prog_ext ne ".mem"} {
        error "Unsupported program extension '$prog_ext' (expected .asm or .mem)"
    }

    # Allocate a fresh unique work directory under build/phase2c/demo_wave (no stale markers, never erases caller dirs)
    set work_base [file join $repo_root build phase2c demo_wave]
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
        error "Could not allocate fresh demo work directory under $work_base"
    }

    # Stage program, optional stimulus, and optional expect under simple local filenames
    set mem_file [file join $work_dir program.mem]
    if {$prog_ext eq ".asm"} {
        set asm_py [file join $repo_root assembler assembler.py]
        puts "DEMO_WAVE: assembling $_demo_asm -> $mem_file"
        exec python $asm_py $_demo_asm -o $mem_file
    } else {
        file copy -force $_demo_asm $mem_file
    }

    if {$_demo_stim ne ""} {
        file copy -force $_demo_stim [file join $work_dir program.stim]
    }
    if {$_demo_expect ne ""} {
        file copy -force $_demo_expect [file join $work_dir program.expect]
    }

    # Unload any previously active simulation so `cd` into the fresh work dir succeeds cleanly in GUI
    catch {quit -sim}
    cd $work_dir
    vlib work

    # quartus/static/sources.txt: the list Quartus compiles.
    set _src_f [open [file join $repo_root quartus static sources.txt] r]
    set rtl_sources {}
    foreach _src [regexp -all -inline {\S+} [read $_src_f]] {
        switch -- $_src {
            rtl/execute/execute_alu.vhd { lappend rtl_sources $_demo_alu }
            rtl/top/processor.vhd       { lappend rtl_sources $_demo_top }
            default { lappend rtl_sources [file join $repo_root {*}[file split $_src]] }
        }
    }
    close $_src_f

    set tb_sources [list \
        [file join $repo_root verification unit common tb_util_pkg.vhd] \
        [file join $repo_root verification unit common mem_image_pkg.vhd] \
        [file join $repo_root verification integration cpu tb_cpu_program.vhd] \
    ]

    puts "DEMO_WAVE: compiling RTL (VHDL-93) with ALU=$_demo_alu and TOP=$_demo_top"
    foreach f $rtl_sources {
        vcom -quiet -93 -check_synthesis -work work $f
    }
    foreach f $tb_sources {
        vcom -quiet -2008 -work work $f
    }

    # Pass ONLY simple space-free local names after `cd $work_dir` to avoid vsim-3351 on paths with spaces
    set gargs [list \
        "-gTEST_NAME=demo_wave" \
        "-gIMAGE_FILE=program.mem" \
        "-gMAX_CYCLES=$_demo_max" \
        "-gTRACE_FILE=demo_trace.log" \
        "-gREQUIRE_HALT=true" \
        "-gREQUIRE_STIM_FIRED=true" \
        "-gENABLE_DYNAMIC_PREDICTOR=$_demo_dyn" \
        "-gUSE_SYNC_RF=$_demo_sync" \
        "-gUSE_DSP_SHIFT=$_demo_dsp" \
    ]
    if {$_demo_stim ne ""} {
        lappend gargs "-gSTIM_FILE=program.stim"
    }
    if {$_demo_expect ne ""} {
        lappend gargs "-gEXPECT_FILE=program.expect"
    }

    puts "DEMO_WAVE: loading tb_cpu_program with -voptargs=+acc, profile $_demo_profile, $_demo_predictor prediction"
    vsim -voptargs=+acc -t ps -onfinish stop {*}$gargs work.tb_cpu_program

    if {![batch_mode]} {
        source [file join $repo_root scripts cpu wave_course.do]
        if {$_demo_debug} {
            source [file join $repo_root scripts cpu wave_debug.do]
        }
        if {$_demo_predict} {
            source [file join $repo_root scripts cpu wave_predict.do]
        }
    }

    set BreakOnAssertion 2
    onbreak {resume}
    set sim_limit_ns [expr {(4096 + $_demo_max + 120) * 10}]
    run ${sim_limit_ns} ns

    if {![file isfile tb_result.txt]} {
        error "DEMO_WAVE FAIL: missing fresh tb_result.txt (simulation errored, failed check, or timed out; runStatus=[runStatus -full])"
    }
    set _rfh [open tb_result.txt r]
    set _res [string trim [read $_rfh]]
    close $_rfh
    if {$_res ne "PASS demo_wave"} {
        error "DEMO_WAVE FAIL: bench returned '$_res' (expected 'PASS demo_wave')"
    }

    if {![file isfile demo_trace.log]} {
        error "DEMO_WAVE FAIL: missing demo_trace.log"
    }
    set _tfh [open demo_trace.log r]
    set _tr [read $_tfh]
    close $_tfh
    if {[string first "SUMMARY " $_tr] < 0 || [string first "halted=true" $_tr] < 0} {
        error "DEMO_WAVE FAIL: demo_trace.log missing clean halted SUMMARY"
    }

    if {![batch_mode] && [info exists now] && $now > 41000000} {
        wave zoom range 40960ns $now
    }

    puts "DEMO_WAVE: PASS ($_demo_profile $_demo_predictor, time=$now, work_dir=$work_dir)."
} _demo_err]

# On any error, unload any partial simulation and restore the caller's working directory.
# (On success, keep the simulation loaded so the GUI waveform remains open; ModelSim
# forbids `cd` while a simulation is loaded.)
if {$_demo_rc != 0} {
    catch {quit -sim}
    catch {cd $_demo_orig_pwd}
    puts "DEMO_WAVE ERROR: $_demo_err"
    error $_demo_err
}
