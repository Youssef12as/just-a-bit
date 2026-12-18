# check_waves.do - check that every waveform signal exists in the simulation.
#
# Runs a program with run.do, then looks up every signal that wave.do,
# wave_pipeline.do and wave_predict.do add. Run it from this simulation folder:
#
#   vsim -c -do "do check_waves.do"                                  (sort8, static)
#   vsim -c -do "do check_waves.do ../programs/sort8.asm dynamic"
#
# Exit code 0 and "WAVE-CHECK: PASS" only if the program run passes and every
# signal resolves. The 8 predictor-table entries exist only with dynamic
# prediction and are skipped otherwise. wave.do must hold exactly the 16 course
# signals: CLK, Reset, Interrupt, IN.port, OUT.port, PC, SP, Flags, R0-R7.

set _wc_args {}
for {set _i 1} {$_i <= $argc} {incr _i} { lappend _wc_args [set $_i] }
set _wc_pred [string tolower [lindex $_wc_args 1]]
if {$_wc_pred eq ""} { set _wc_pred static }

proc _wc_fail {msg} {
    puts "WAVE-CHECK: FAIL - $msg"
    if {[batch_mode]} { quit -force -code 1 }
    error $msg
}

set RUN_KEEP 1
catch {unset RUN_RESULT}
set _wc_rc [catch {do run.do {*}$_wc_args} _wc_err]
unset RUN_KEEP
# `do` does not pass on an error raised inside run.do: RUN_RESULT does.
if {$_wc_rc == 0 && (![info exists RUN_RESULT] || $RUN_RESULT eq "FAIL")} {
    set _wc_rc 1
    set _wc_err [expr {[info exists RUN_ERROR] ? $RUN_ERROR : "run.do did not report a result"}]
}
if {$_wc_rc != 0} { _wc_fail "the program run failed: $_wc_err" }

proc _wc_paths {file} {
    set paths {}
    set fh [open $file r]
    while {[gets $fh line] >= 0} {
        set t [string trim $line]
        if {[string match "add wave *" $t] && ![string match "*-divider*" $t]} { lappend paths [lindex $t end] }
    }
    close $fh
    return $paths
}

set _wc_missing 0
set _wc_counts {}
foreach _wc_file {wave.do wave_pipeline.do wave_predict.do} {
    set _wc_n 0
    set _wc_table 0
    foreach _wc_sig [_wc_paths $_wc_file] {
        if {[string first "/g_dynamic/" $_wc_sig] >= 0} {
            incr _wc_table
            if {$_wc_pred ne "dynamic"} { continue }
        }
        set _wc_found [find signals $_wc_sig]
        if {$_wc_found eq "" || [catch {examine -radix hex $_wc_sig} _wc_val]} {
            puts "WAVE-CHECK MISSING [format %-16s $_wc_file] $_wc_sig"
            incr _wc_missing
        } else {
            puts "WAVE-CHECK OK      [format %-16s $_wc_file] [format %-58s $_wc_sig] = $_wc_val"
        }
        incr _wc_n
    }
    lappend _wc_counts "$_wc_file $_wc_n"
    if {$_wc_file eq "wave.do" && $_wc_n != 16} { _wc_fail "wave.do must add exactly 16 course signals, found $_wc_n" }
    if {$_wc_file eq "wave_predict.do" && $_wc_table != 8} { _wc_fail "wave_predict.do must show the 8 table entries, found $_wc_table" }
}
if {$_wc_missing > 0} { _wc_fail "$_wc_missing signal path(s) do not resolve" }
puts "WAVE-CHECK: PASS ($_wc_pred prediction; signals checked: [join $_wc_counts {, }])"
if {[batch_mode]} { quit -force -code 0 }
