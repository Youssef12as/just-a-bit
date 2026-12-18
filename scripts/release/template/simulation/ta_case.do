# ta_case.do - shared helper of the TA test-case scripts.
#
# Do not call it directly: run one of the case scripts from this folder,
#   do OneOperand.do   do TwoOperand.do   do Memory.do   do Branch.do
#   do BranchPrediction.do
# Each one sets CASE (the case name) and CASE_IN (its input stream) and then
# calls this file. The case program itself is ../cases/<CASE>.asm, in the TA
# syntax (every number hexadecimal); put the five TA files there first with
#   do import_ta_cases.do {C:/path/to/TestCases}
#
# Every run starts clean: the source is assembled again (assembler --hex),
# the VHDL is compiled into a new work library, the program is loaded into
# the unified RAM and the processor is reset. Then the waves open (course
# signals R0-R7, PC, SP, flags, IN.port, OUT.port, plus pipeline and branch
# controls) and the RAM is shown in the Memory window.
#
# Settings, typed before "do <Case>.do", used for that run only:
#   set PRED dynamic           2-bit dynamic branch prediction (default static)
#   set CASE_IN {E 10}         other IN.port values, hexadecimal, in the order
#                              the IN instructions execute
#   set CASE_ASM {C:/x/y.asm}  another source file, for example an edited copy
#   set EXPECT none            run without checking
#
# VERIFIED or EXPLORATORY:
#   The run is checked against ../cases/<CASE>.expect (every OUT, register
#   write, memory write, flag write, final registers, SP, flags and halt) only
#   when the source is byte for byte the original TA file (its SHA-256 is in
#   ../cases/<CASE>.sha256, line endings ignored) and CASE_IN is the original
#   stream. The transcript then ends with "TA-CASE: VERIFIED PASS". After an
#   edit of the source or of the inputs the run is EXPLORATORY: it shows the
#   results but checks nothing, and says so in its last line.

# A hexadecimal number, with or without 0x, as an integer.
proc _ta_hex {v} { return [scan [regsub {^0[xX]} $v {}] %x] }

set _ta_rc [catch {
    if {![info exists CASE]} { error "run a case script (do OneOperand.do ...), not ta_case.do itself" }
    if {![file isfile run.do] || ![file isdir [file join .. cases]]} {
        error "start from the package's simulation folder (File > Change Directory...)"
    }
    set _ta_case $CASE
    set _ta_cases [file normalize [file join .. cases]]
    set _ta_pred static
    if {[info exists PRED]} { set _ta_pred [string tolower $PRED] }
    if {$_ta_pred ni {static dynamic}} { error "PRED must be static or dynamic, not '$_ta_pred'" }

    # ---- the source ------------------------------------------------------
    set _ta_orig [file join $_ta_cases $_ta_case.asm]
    if {[info exists CASE_ASM]} {
        set _ta_asm [file normalize $CASE_ASM]
    } else {
        set _ta_asm $_ta_orig
    }
    if {![file isfile $_ta_asm]} {
        if {$_ta_asm eq $_ta_orig} {
            error "$_ta_case.asm is not in [file nativename $_ta_cases]. Copy the TA test cases there first:\n\
                   do import_ta_cases.do {C:/path/to/TestCases}"
        }
        error "source not found: $_ta_asm"
    }

    # ---- the input stream ------------------------------------------------
    set _ta_in {}
    if {[info exists CASE_IN]} { set _ta_in $CASE_IN }
    foreach _v $_ta_in {
        if {![regexp {^(0[xX])?[0-9A-Fa-f]{1,8}$} $_v]} { error "CASE_IN value '$_v' is not a hexadecimal number" }
    }
    file mkdir ta_work
    set _ta_stim ""
    if {[llength $_ta_in] > 0} {
        set _ta_stim [file normalize [file join ta_work $_ta_case.stim]]
        set _fh [open $_ta_stim w]
        puts $_fh "# IN.port stream of $_ta_case, hexadecimal, in program order (written by ta_case.do)"
        foreach _v $_ta_in { puts $_fh [format "IN_SEQ %08X" [_ta_hex $_v]] }
        close $_fh
    }

    # ---- verified or exploratory --------------------------------------------
    set _py ""
    if {[info exists PYTHON]} { set _py $PYTHON } else {
        foreach _c {python python3 py} { if {[auto_execok $_c] ne ""} { set _py $_c; break } }
    }
    if {$_py eq ""} { error "Python not found: install Python 3 or set PYTHON to python.exe" }
    set _ta_hash [string trim [exec $_py -c \
        "import hashlib,sys; print(hashlib.sha256(open(sys.argv\[1\],'rb').read().replace(b'\\r\\n',b'\\n')).hexdigest())" \
        $_ta_asm]]
    set _ta_want ""
    if {[file isfile [file join $_ta_cases $_ta_case.sha256]]} {
        set _fh [open [file join $_ta_cases $_ta_case.sha256] r]
        set _ta_want [lindex [read $_fh] 0]
        close $_fh
    }
    set _ta_orig_in {}
    if {[file isfile [file join $_ta_cases $_ta_case.stim]]} {
        set _fh [open [file join $_ta_cases $_ta_case.stim] r]
        foreach _l [split [read $_fh] "\n"] {
            if {[regexp {^\s*IN_SEQ\s+([0-9A-Fa-f]+)} $_l _m _v]} { lappend _ta_orig_in [_ta_hex $_v] }
        }
        close $_fh
    }
    set _ta_in_num {}
    foreach _v $_ta_in { lappend _ta_in_num [_ta_hex $_v] }
    set _ta_reasons {}
    if {$_ta_hash ne $_ta_want} { lappend _ta_reasons "the source differs from the original TA file" }
    if {$_ta_in_num ne $_ta_orig_in} { lappend _ta_reasons "CASE_IN differs from the original stream" }
    if {[info exists EXPECT] && [string tolower $EXPECT] eq "none"} { lappend _ta_reasons "EXPECT none was set" }
    catch {unset EXPECT}
    set _ta_verified [expr {[llength $_ta_reasons] == 0}]

    puts "TA-CASE: case       $_ta_case ($_ta_pred prediction)"
    puts "TA-CASE: source     $_ta_asm"
    puts "TA-CASE: IN stream  [expr {[llength $_ta_in] ? [join $_ta_in { }] : {(none)}}]"
    if {$_ta_verified} {
        puts "TA-CASE: mode       VERIFIED (checked against [file join $_ta_cases $_ta_case.expect])"
        set EXPECT [file join $_ta_cases $_ta_case.expect]
    } else {
        puts "TA-CASE: mode       EXPLORATORY ([join $_ta_reasons {; }]): results are shown, not checked"
        set EXPECT none
    }
    if {$_ta_stim ne ""} { set STIM $_ta_stim }
    set HEX 1
    set VIEW all
    if {![info exists MAX_CYCLES]} { set MAX_CYCLES 2000 }

    # ---- the run (assemble, compile, load, reset, simulate, waves) ----------
    set RUN_KEEP 1
    catch {unset RUN_RESULT}
    set _ta_run_rc [catch {do run.do $_ta_asm $_ta_pred} _ta_run_err]
    unset RUN_KEEP
    # `do` does not pass on an error raised inside run.do: RUN_RESULT does.
    if {![info exists RUN_RESULT]} {
        set _ta_run_rc 1
        set _ta_run_err "run.do did not report a result"
    } elseif {$RUN_RESULT eq "FAIL"} {
        set _ta_run_rc 1
        set _ta_run_err $RUN_ERROR
    } elseif {$_ta_verified && $RUN_RESULT ne "PASS"} {
        set _ta_run_rc 1
        set _ta_run_err "run.do reported $RUN_RESULT, not PASS, for a checked run"
    }
    catch {unset VIEW}

    # ---- memory ----------------------------------------------------------------
    set _ta_ram /tb_cpu_program/dut/u_ram/ram
    puts "TA-CASE: unified RAM is $_ta_ram (4096 x 32, address 000 to FFF)"
    if {[info exists CASE_MEM]} {
        foreach _a $CASE_MEM {
            set _ix [_ta_hex $_a]
            if {![catch {examine -radix hex "$_ta_ram\($_ix\)"} _w]} {
                puts [format "TA-CASE: M\[%03X\] = %s" $_ix $_w]
            }
        }
    }
    if {![batch_mode]} {
        # View > Memory List shows the same RAM; this opens it with hex radix.
        catch {add mem $_ta_ram -addressradix hex -dataradix hex -wordsperline 1}
        catch {view wave}
    }

    if {$_ta_run_rc != 0} { error $_ta_run_err }
    if {$_ta_verified} {
        puts "TA-CASE: VERIFIED PASS $_ta_case ($_ta_pred prediction)"
    } else {
        puts "TA-CASE: EXPLORATORY $_ta_case ($_ta_pred prediction): not checked, see the waves and the transcript"
    }
} _ta_err]

foreach _ta_v {CASE CASE_IN CASE_ASM CASE_MEM PRED STIM EXPECT HEX MAX_CYCLES} { catch {unset $_ta_v} }
if {$_ta_rc != 0} {
    puts "TA-CASE: FAIL - $_ta_err"
    if {[batch_mode] && ![info exists TA_KEEP]} { quit -force -code 1 }
    error "ta_case.do: $_ta_err"
} elseif {[batch_mode] && ![info exists TA_KEEP]} {
    quit -force -code 0
}
