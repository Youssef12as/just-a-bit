# run.do - assemble, load and simulate a program on this processor.
#
# In ModelSim: File > Change Directory..., choose this "simulation" folder,
# then type one of these in the Transcript window:
#
#   do run.do                                   demo program, static prediction
#   do run.do ../programs/arithmetic.asm        any .asm or .mem file
#   do run.do ../programs/sort8.asm dynamic     with 2-bit dynamic prediction
#   do run.do {C:/My Files/test.asm}            braces around a path with spaces
#
# Without the GUI (exit code 0 = PASS, 1 = FAIL):
#   vsim -c -do "do run.do ../programs/sort8.asm static"
#
# Files that go with a program, found automatically next to it:
#   <name>.stim    inputs: "IN_SEQ <hex>" (one line per IN instruction, in
#                  program order: the value is on IN.port until an IN reads
#                  it), or "IN_CYC <cycle> <hex>" (IN.port value from that
#                  cycle on), and "HW_CYC <cycle>" (one-cycle INTR.IN pulse)
#   <name>.expect  expected results; when present the run is CHECKED and
#                  fails on any difference (OUT values, registers, SP, flags)
#
# The TA test cases have their own scripts in this folder (OneOperand.do,
# TwoOperand.do, Memory.do, Branch.do, BranchPrediction.do); see ta_case.do.
#
# Optional settings, typed before "do run.do" and used for that run only:
#   set HEX 1            TA syntax: every number in the .asm is hexadecimal
#                        (assembler --hex); a line with only a number is a
#                        data word, e.g. "200" after ".ORG 0"
#   set STIM   path      use this stimulus file instead
#   set EXPECT path      use this expectation file instead
#   set EXPECT none      observe only, even if <name>.expect exists
#   set MAX_CYCLES n     cycles to simulate before giving up (default 5000)
#   set VIEW all         also show pipeline and branch-prediction waves
#
# The processor configuration (generics and VHDL file list) is read from the
# Quartus project: ../quartus/processor.qsf for static prediction and
# ../quartus/processor_dynamic.qsf for dynamic prediction, so the simulation
# is always the hardware that Quartus compiles.
#
# Files written by a run: work/ (compiled library), out/ (program.mem,
# trace.log, final_memory.mem, ...), tb_result.txt, vsim.wlf and transcript.
# Each run deletes and recreates work/ and out/.

set _run_args {}
for {set _i 1} {$_i <= $argc} {incr _i} { lappend _run_args [set $_i] }

# RUN_RESULT tells a calling script (such as ta_case.do) the outcome: ModelSim's
# `do` command reports an error inside the called script but does not pass it on.
set RUN_RESULT FAIL
set RUN_ERROR ""
set _run_rc [catch {
    # ---- 1. Locate the package --------------------------------------------
    catch {quit -sim}
    if {[file isfile run.do] && [file isfile [file join .. quartus processor.qsf]]} {
        set _run_here [pwd]
    } elseif {[file isfile [file join simulation run.do]] && [file isfile [file join quartus processor.qsf]]} {
        set _run_here [file join [pwd] simulation]
    } else {
        error "start this script from the package's simulation folder (File > Change Directory...)"
    }
    set _run_root [file normalize [file join $_run_here ..]]

    # ---- 2. Arguments ------------------------------------------------------
    set _prog [lindex $_run_args 0]
    if {$_prog eq ""} { set _prog [file join $_run_root programs sort8.asm] }
    set _prog [file normalize $_prog]
    set _pred [string tolower [lindex $_run_args 1]]
    if {$_pred eq ""} { set _pred static }
    if {$_pred ni {static dynamic}} {
        error "second argument must be static or dynamic, not '$_pred'"
    }
    if {![file isfile $_prog]} { error "program not found: $_prog" }
    set _ext [string tolower [file extension $_prog]]
    if {$_ext ni {.asm .mem}} { error "program must be a .asm or .mem file: $_prog" }

    set _stim [file rootname $_prog].stim
    if {[info exists STIM]} { set _stim [file normalize $STIM]; unset STIM
        if {![file isfile $_stim]} { error "stimulus file not found: $_stim" } }
    if {![file isfile $_stim]} { set _stim "" }
    set _expect [file rootname $_prog].expect
    if {[info exists EXPECT]} {
        if {[string tolower $EXPECT] eq "none"} { set _expect "" } else {
            set _expect [file normalize $EXPECT]
            if {![file isfile $_expect]} { error "expectation file not found: $_expect" }
        }
        unset EXPECT
    }
    if {$_expect ne "" && ![file isfile $_expect]} { set _expect "" }
    set _max 5000
    if {[info exists MAX_CYCLES]} { set _max $MAX_CYCLES; unset MAX_CYCLES }
    if {![string is integer -strict $_max] || $_max < 1} { error "MAX_CYCLES must be a positive integer" }
    set _view course
    if {[info exists VIEW]} { set _view $VIEW }
    set _hex 0
    if {[info exists HEX]} { set _hex [expr {$HEX ? 1 : 0}]; unset HEX }

    # ---- 3. Configuration from the Quartus project -------------------------
    set _rev [expr {$_pred eq "dynamic" ? "processor_dynamic" : "processor"}]
    set _qsf [file join $_run_root quartus $_rev.qsf]
    if {![file isfile $_qsf]} { error "missing Quartus settings file $_qsf" }
    set _fh [open $_qsf r]; set _qtext [read $_fh]; close $_fh
    set _rtl {}
    foreach {_m _f} [regexp -all -inline -line {^\s*set_global_assignment\s+-name\s+VHDL_FILE\s+(\S+)} $_qtext] {
        lappend _rtl [file normalize [file join $_run_root quartus $_f]]
    }
    if {[llength $_rtl] == 0} { error "no VHDL_FILE in $_qsf" }
    foreach _g {ENABLE_DYNAMIC_PREDICTOR USE_SYNC_RF USE_DSP_SHIFT} {
        if {![regexp -line "^\\s*set_parameter\\s+-name\\s+$_g\\s+(true|false)\\s*$" $_qtext _m _v]} {
            error "$_qsf does not set $_g to true or false"
        }
        set _gen($_g) $_v
    }
    if {$_gen(ENABLE_DYNAMIC_PREDICTOR) ne [expr {$_pred eq "dynamic" ? "true" : "false"}]} {
        error "$_qsf sets ENABLE_DYNAMIC_PREDICTOR=$_gen(ENABLE_DYNAMIC_PREDICTOR), which is not $_pred prediction"
    }
    set _tb [list [file join $_run_here tb tb_util_pkg.vhd] [file join $_run_here tb mem_image_pkg.vhd] \
                  [file join $_run_here tb tb_cpu_program.vhd]]
    foreach _f [concat $_rtl $_tb] { if {![file isfile $_f]} { error "missing source file $_f" } }

    puts "RUN: program    $_prog"
    puts "RUN: prediction $_pred (from [file tail $_qsf]: USE_SYNC_RF=$_gen(USE_SYNC_RF)\
          USE_DSP_SHIFT=$_gen(USE_DSP_SHIFT) ENABLE_DYNAMIC_PREDICTOR=$_gen(ENABLE_DYNAMIC_PREDICTOR))"
    puts "RUN: numbers    [expr {$_hex ? "hexadecimal (TA syntax, assembler --hex)" : "decimal unless written 0x..."}]"
    puts "RUN: stimulus   [expr {$_stim eq "" ? "none" : $_stim}]"
    puts "RUN: expected   [expr {$_expect eq "" ? "none (observe only)" : $_expect}]"

    # ---- 4. Fresh output folders --------------------------------------------
    cd $_run_here
    foreach _d {out work} {
        if {[file exists $_d]} { file delete -force $_d }
        if {[file exists $_d]} { error "cannot delete $_run_here/$_d (is it open in another program?)" }
    }
    file delete -force tb_result.txt
    file mkdir out

    # ---- 5. Program image ---------------------------------------------------
    if {$_ext eq ".asm"} {
        set _py ""
        if {[info exists PYTHON]} { set _py $PYTHON } else {
            foreach _c {python python3 py} { if {[auto_execok $_c] ne ""} { set _py $_c; break } }
        }
        if {$_py eq ""} { error "Python not found: install Python 3 or set PYTHON to python.exe" }
        puts "RUN: assembling with [file join $_run_root assembler assembler.py]"
        set _hexarg [expr {$_hex ? "--hex" : ""}]
        if {[catch {exec $_py [file join $_run_root assembler assembler.py] $_prog -o out/program.mem {*}$_hexarg} _msg]} {
            error "assembler failed:\n$_msg"
        }
    } else {
        file copy $_prog out/program.mem
    }
    if {$_stim ne ""} { file copy $_stim out/program.stim }
    if {$_expect ne ""} { file copy $_expect out/program.expect }

    # ---- 6. Compile and load --------------------------------------------------
    vlib work
    foreach _f $_rtl { vcom -quiet -93 -check_synthesis -work work $_f }
    foreach _f $_tb  { vcom -quiet -2008 -work work $_f }
    # Generics carry only short relative names: vsim cannot take spaces there.
    set _g [list -gTEST_NAME=run -gIMAGE_FILE=out/program.mem -gTRACE_FILE=out/trace.log \
        -gMAX_CYCLES=$_max -gQUIET_AFTER_HALT=12 \
        -gREQUIRE_HALT=[expr {$_expect ne "" ? "true" : "false"}] \
        -gREQUIRE_STIM_FIRED=[expr {$_expect ne "" ? "true" : "false"}] \
        -gENABLE_DYNAMIC_PREDICTOR=$_gen(ENABLE_DYNAMIC_PREDICTOR) \
        -gUSE_SYNC_RF=$_gen(USE_SYNC_RF) -gUSE_DSP_SHIFT=$_gen(USE_DSP_SHIFT)]
    if {$_stim ne ""} { lappend _g -gSTIM_FILE=out/program.stim }
    if {$_expect ne ""} { lappend _g -gEXPECT_FILE=out/program.expect }
    vsim -quiet -voptargs=+acc -t ps -onfinish stop {*}$_g work.tb_cpu_program

    # Bare names: the current folder is simulation, and ModelSim's "do" cannot take
    # a script path that contains spaces.
    if {![batch_mode]} {
        do wave.do
        if {$_view eq "all"} { do wave_pipeline.do }
        if {$_view eq "all" || $_pred eq "dynamic"} { do wave_predict.do }
    }

    # ---- 7. Run ---------------------------------------------------------------
    set BreakOnAssertion 2
    onbreak {resume}
    # 4096 preload cycles with reset held, the program, the quiet check, margin.
    run [expr {(4096 + $_max + 12 + 120) * 10}] ns

    # ---- 8. Verdict -------------------------------------------------------------
    set _marker ""
    if {[file isfile tb_result.txt]} {
        set _fh [open tb_result.txt r]; set _marker [string trim [read $_fh]]; close $_fh
    }
    set _trace ""
    if {[file isfile out/trace.log]} { set _fh [open out/trace.log r]; set _trace [read $_fh]; close $_fh }
    set _summary ""
    regexp -line {^SUMMARY (.*)$} $_trace _m _summary
    set _want "PROFILE dynamic=$_gen(ENABLE_DYNAMIC_PREDICTOR) sync_rf=$_gen(USE_SYNC_RF) dsp_shift=$_gen(USE_DSP_SHIFT)"

    # Final memory in the assembler's .mem format: 4096 lines, line 1 = address 0.
    if {![catch {mem save -outfile out/final_memory.mem -format hex -noaddress -wordsperline 1 /tb_cpu_program/dut/u_ram/ram}]} {
        set _fh [open out/final_memory.mem r]; set _lines [split [read $_fh] "\n"]; close $_fh
        set _fh [open out/final_memory.mem w]
        foreach _l $_lines { set _l [string trim $_l]; if {$_l ne "" && ![string match "//*" $_l]} { puts $_fh [string toupper $_l] } }
        close $_fh
    }
    set _outs {}
    foreach {_m _v} [regexp -all -inline -line {OUT val=([0-9A-Fa-f]+)} $_trace] { lappend _outs $_v }
    if {[llength $_outs] == 0} { set _outs {(none)} }
    puts "RUN: ------------------------------------------------------------"
    # R0-R7 as an instruction reads them (the testbench's read-only view of
    # the register file; see tb/tb_cpu_program.vhd, regs_view).
    for {set _i 0} {$_i < 8} {incr _i} {
        puts "RUN: R$_i = [examine -radix hex /tb_cpu_program/regs_view($_i)]"
    }
    puts "RUN: PC = [examine -radix hex /tb_cpu_program/dut/cpu_frontend_i/fetch_pc_r]\
          SP = [examine -radix hex /tb_cpu_program/dut/sp_addr]\
          Flags (C,N,Z) = [examine -radix binary /tb_cpu_program/dut/cpu_backend_i/ccr]\
          OUT.port = [examine -radix hex /tb_cpu_program/out_port]"
    puts "RUN: OUT values in order: [join $_outs { }]"
    puts "RUN: SUMMARY $_summary"
    puts "RUN: final memory in [file join $_run_here out final_memory.mem], event trace in [file join $_run_here out trace.log]"

    if {$_marker ne "PASS run"} {
        error "the testbench did not pass (marker '$_marker'): see the errors above and out/trace.log"
    }
    if {[string first $_want $_trace] < 0} {
        error "the trace has no line '$_want': the configuration did not reach the processor"
    }
    if {$_expect ne ""} {
        set RUN_RESULT PASS
        puts "RUN: PASS - every expected result matched ($_pred prediction)"
    } elseif {[string match "*halted=true*" $_summary]} {
        set RUN_RESULT DONE
        puts "RUN: DONE - program halted ($_pred prediction, observe only)"
    } else {
        set RUN_RESULT DONE
        puts "RUN: DONE - program did not halt within $_max cycles ($_pred prediction, observe only)"
    }
    if {![batch_mode] && [info exists now] && $now > 41000000} { wave zoom range 40960ns $now }
} _run_err]

if {$_run_rc != 0} {
    set RUN_RESULT FAIL
    set RUN_ERROR $_run_err
    # In the GUI a loaded simulation stays open, so its waves can be inspected.
    puts "RUN: FAIL - $_run_err"
    if {[batch_mode] && ![info exists RUN_KEEP]} { quit -force -code 1 }
    # A calling script (RUN_KEEP set) reads RUN_RESULT: an error here would stop it.
    if {![info exists RUN_KEEP]} { error "run.do: $_run_err" }
} elseif {[batch_mode] && ![info exists RUN_KEEP]} {
    quit -force -code 0
}
