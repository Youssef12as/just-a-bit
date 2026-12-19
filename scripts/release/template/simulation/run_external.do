# run_external.do - run any assembly program, for example a new test case
# from the instructor, with its inputs, interrupts and a cycle limit given
# right here in the Transcript. Nothing in the VHDL changes.
#
# In ModelSim: File > Change Directory..., choose this "simulation" folder,
# then type the settings you need and run the script, for example:
#
#   set ASM {C:/Users/me/Desktop/NewCase.asm}
#   set IN  {5 FFFE 10}          IN.port values, hexadecimal, in the order the
#                                IN instructions execute
#   do run_external.do
#
# Settings (all optional except ASM; each is used for one run and then cleared):
#   set ASM {path}         the program (.asm, or an assembled .mem). Braces
#                          around a path with spaces. It can also be given as
#                          the first argument: do run_external.do {C:/x/y.asm}
#   set IN {v1 v2 ...}     input stream, hexadecimal; the value stays on
#                          IN.port until an IN instruction reads it
#   set IN_AT {c1 v1 c2 v2 ...}  instead: IN.port = v from cycle c on
#   set HW {c1 c2 ...}     one-cycle INTR.IN pulse at each of these cycles
#                          (cycle 0 = the first cycle after reset)
#   set PRED dynamic       2-bit dynamic branch prediction (default static)
#   set HEX 0              numbers in the .asm are decimal unless written 0x...
#                          (default 1: TA syntax, every number hexadecimal)
#   set MAX_CYCLES n       cycles to simulate before stopping (default 2000)
#   set MEM {10 11 FF0}    also print these RAM words (hex addresses)
#   set EXPECT {path}      check the run against an expectation file
#
# If none of IN, IN_AT or HW is set, a <program>.stim file next to the
# program is used when there is one (see run.do for its format).
#
# Every run starts clean: the source is assembled again, the VHDL is compiled
# into a new work library, the program is loaded into the unified RAM and the
# processor is reset. The waves show R0-R7, PC, SP, the flags, IN.port,
# OUT.port and the pipeline; the RAM opens in the Memory window (the same
# memory as View > Memory List). To change the program, edit and save the
# .asm file and type "do run_external.do" again.
#
# Without the GUI (exit code 0 = finished or PASS, 1 = error or FAIL):
#   vsim -c -do "set ASM {C:/x/y.asm}; set IN {5 10}; do run_external.do"

proc _ext_hex {v} {
    if {![regexp {^(0[xX])?[0-9A-Fa-f]{1,8}$} $v]} { error "'$v' is not a hexadecimal number" }
    return [scan [regsub {^0[xX]} $v {}] %x]
}
proc _ext_int {v what} {
    if {![string is integer -strict $v] || $v < 0} { error "$what: '$v' is not a cycle number (decimal, 0 or more)" }
    return $v
}

set _ext_rc [catch {
    if {![file isfile run.do] || ![file isfile ta_case.do]} {
        error "start from the package's simulation folder (File > Change Directory...)"
    }
    if {$argc >= 1} { set ASM $1 }
    if {![info exists ASM]} { error "set ASM {path/to/program.asm} first (or: do run_external.do {path})" }
    set _ext_asm [file normalize $ASM]
    if {![file isfile $_ext_asm]} { error "program not found: $_ext_asm" }
    set _ext_pred static
    if {[info exists PRED]} { set _ext_pred [string tolower $PRED] }
    if {$_ext_pred ni {static dynamic}} { error "PRED must be static or dynamic, not '$_ext_pred'" }

    # ---- stimulus file from IN / IN_AT / HW ---------------------------------
    set _ext_lines {}
    if {[info exists IN]} {
        foreach _v $IN { lappend _ext_lines [format "IN_SEQ %08X" [_ext_hex $_v]] }
    }
    if {[info exists IN_AT]} {
        if {[llength $IN_AT] % 2} { error "IN_AT needs pairs: cycle value cycle value ..." }
        if {[info exists IN]} { error "set either IN or IN_AT, not both" }
        foreach {_c _v} $IN_AT { lappend _ext_lines [format "IN_CYC %d %08X" [_ext_int $_c IN_AT] [_ext_hex $_v]] }
    }
    if {[info exists HW]} {
        foreach _c $HW { lappend _ext_lines [format "HW_CYC %d" [_ext_int $_c HW]] }
    }
    set _ext_stim ""
    if {[llength $_ext_lines]} {
        file mkdir ext_work
        set _ext_stim [file normalize [file join ext_work external.stim]]
        set _fh [open $_ext_stim w]
        foreach _l $_ext_lines { puts $_fh $_l }
        close $_fh
        set STIM $_ext_stim
    }

    puts "EXTERNAL: program    $_ext_asm"
    puts "EXTERNAL: prediction $_ext_pred"
    puts "EXTERNAL: stimulus   [expr {[llength $_ext_lines] ? [join $_ext_lines {; }] : {from <program>.stim if present, else none}}]"
    if {![info exists HEX]} { set HEX 1 }
    if {![info exists MAX_CYCLES]} { set MAX_CYCLES 2000 }
    if {![info exists EXPECT]} { set EXPECT none }
    set VIEW all

    set RUN_KEEP 1
    catch {unset RUN_RESULT}
    set _ext_run_rc [catch {do run.do $_ext_asm $_ext_pred} _ext_run_err]
    unset RUN_KEEP
    catch {unset VIEW}
    # `do` does not pass on an error raised inside run.do: RUN_RESULT does.
    if {![info exists RUN_RESULT]} {
        set _ext_run_rc 1
        set _ext_run_err "run.do did not report a result"
    } elseif {$RUN_RESULT eq "FAIL"} {
        set _ext_run_rc 1
        set _ext_run_err $RUN_ERROR
    }

    set _ext_ram /tb_cpu_program/dut/u_ram/ram
    if {[info exists MEM]} {
        foreach _a $MEM {
            set _ix [_ext_hex $_a]
            if {![catch {examine -radix hex "$_ext_ram\($_ix\)"} _w]} {
                puts [format "EXTERNAL: M\[%03X\] = %s" $_ix $_w]
            }
        }
    }
    if {![batch_mode]} {
        # View > Memory List shows the same RAM; this opens it with hex radix.
        catch {add mem $_ext_ram -addressradix hex -dataradix hex -wordsperline 1}
        catch {view wave}
    }
    if {$_ext_run_rc != 0} { error $_ext_run_err }
    puts "EXTERNAL: $RUN_RESULT [file tail $_ext_asm] ($_ext_pred prediction)"
} _ext_err]

foreach _ext_v {ASM IN IN_AT HW PRED HEX MAX_CYCLES MEM EXPECT STIM} { catch {unset $_ext_v} }
if {$_ext_rc != 0} {
    puts "EXTERNAL: FAIL - $_ext_err"
    if {[batch_mode] && ![info exists EXT_KEEP]} { quit -force -code 1 }
    error "run_external.do: $_ext_err"
} elseif {[batch_mode] && ![info exists EXT_KEEP]} {
    quit -force -code 0
}
