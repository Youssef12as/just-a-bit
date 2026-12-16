# ModelSim verification of experimental optimization candidates (kept outside
# the normal verification/ test runner so only production RTL is in `all`).
#
# Verifies:
#   1. experiments/antigravity/register_file_logic.vhd       via tb_dm_register_file
#   2. experiments/antigravity/register_file_mlab_dup.vhd    via tb_dm_register_file
#   3. experiments/antigravity/register_file_mlab_single.vhd via tb_dm_register_file
#   4. experiments/antigravity/control_unit_qm.vhd           via tb_dm_control_unit
#
# Reliability contract (aligned with scripts/modelsim/runner.tcl):
#   * Sets global ::AssertionEnable = 1 and ::BreakOnAssertion = 2 after vsim
#     load, with global `onbreak {resume}` so batch runs never hang on break.
#   * Compiles RTL sources as VHDL-93 with -check_synthesis, TB sources as
#     VHDL-2008, into a clean library per candidate under build/sim/exp_verify/.
#   * A candidate passes ONLY if:
#       1) all sources compile and the top entity loads cleanly;
#       2) simulation stops cleanly before the time limit (runStatus matches
#          break*, rejecting timeouts / incomplete runs);
#       3) tb_result.txt exists and contains the exact marker "PASS <top>".
#   * Exits with code 0 only when all candidates pass; code 1 on any failure.
#
# Run from repo root:
#   vsim -c -l build/sim/exp_verify.log -do "source experiments/antigravity/verify_candidates.tcl"

namespace eval exp_verify {
    variable repo_root [pwd]
    variable exp_sim   [file join $repo_root build sim exp_verify]
    variable passed    0
    variable failed    0
    variable failed_list {}
}

onbreak {resume}

proc exp_verify::resolve_path {p} {
    variable repo_root
    if {[file pathtype $p] eq "absolute"} {
        return $p
    }
    return [file join $repo_root $p]
}

# Returns {PASS detail} or {FAIL detail}. Always cleans up simulator & cwd.
proc exp_verify::exec_candidate {name top limit rtl_files tb_files} {
    variable repo_root
    variable exp_sim

    set rundir [file join $exp_sim $name]
    if {[catch {file delete -force $rundir; file mkdir $rundir} err]} {
        return [list FAIL "setup: cannot recreate $rundir: $err"]
    }

    set saved_cwd [pwd]
    cd $rundir

    set verdict ""
    set detail  ""

    if {[catch {
        if {[catch {vlib work} err]} {
            set verdict FAIL
            set detail  "setup: vlib failed: $err"
        }

        if {$verdict eq ""} {
            foreach f $rtl_files {
                set full [resolve_path $f]
                if {![file isfile $full]} {
                    set verdict FAIL
                    set detail  "compile: missing RTL source $f"
                    break
                }
                if {[catch {vcom -quiet -93 -check_synthesis -work work $full} err]} {
                    set verdict FAIL
                    set detail  "compile: vcom -93 failed on $f"
                    break
                }
            }
        }

        if {$verdict eq ""} {
            foreach f $tb_files {
                set full [resolve_path $f]
                if {![file isfile $full]} {
                    set verdict FAIL
                    set detail  "compile: missing TB source $f"
                    break
                }
                if {[catch {vcom -quiet -2008 -work work $full} err]} {
                    set verdict FAIL
                    set detail  "compile: vcom -2008 failed on $f"
                    break
                }
            }
        }

        if {$verdict eq ""} {
            file delete -force tb_result.txt
            if {[catch {vsim -quiet -t ps -onfinish stop work.$top} err]} {
                set verdict FAIL
                set detail  "load: cannot load work.$top: $err"
            } else {
                # Must be set in global scope after loading the design so
                # ModelSim breaks immediately on error/failure assertions.
                set ::AssertionEnable 1
                set ::BreakOnAssertion 2

                if {[catch {run {*}$limit} err]} {
                    set verdict FAIL
                    set detail  "run: simulator error: $err"
                } else {
                    set status [runStatus -full]
                    set now_ps [uplevel #0 {set now}]

                    set has_file [file isfile tb_result.txt]
                    set marker ""
                    if {$has_file} {
                        set fh [open tb_result.txt r]
                        set marker [string trim [read $fh]]
                        close $fh
                    }

                    set expected_marker "PASS $top"
                    set stopped [string match break* $status]

                    if {!$stopped} {
                        set verdict FAIL
                        set detail  "incomplete/timeout: reached $limit (status='$status', marker='$marker')"
                    } elseif {!$has_file || $marker eq ""} {
                        set verdict FAIL
                        set detail  "stopped at $now_ps without PASS marker (failed assertion/check; status='$status')"
                    } elseif {$marker ne $expected_marker} {
                        set verdict FAIL
                        set detail  "invalid PASS marker at $now_ps: got '$marker', expected '$expected_marker'"
                    } else {
                        set verdict PASS
                        set detail  "($marker at $now_ps)"
                    }
                }
            }
        }
    } unexpected_err]} {
        set verdict FAIL
        set detail  "internal error: $unexpected_err"
    }

    catch {quit -sim}
    cd $saved_cwd
    return [list $verdict $detail]
}

proc exp_verify::run_candidate {name top limit rtl_files tb_files} {
    variable passed
    variable failed
    variable failed_list

    lassign [exec_candidate $name $top $limit $rtl_files $tb_files] verdict detail
    puts "EXP-VERIFY $verdict ($name): $detail"
    if {$verdict eq "PASS"} {
        incr passed
        return 0
    } else {
        incr failed
        lappend failed_list $name
        return 1
    }
}

proc exp_verify::finish {} {
    variable passed
    variable failed
    variable failed_list

    set total [expr {$passed + $failed}]
    puts "EXP-VERIFY SUMMARY: $passed passed, $failed failed, $total total"
    if {$failed > 0 || $total == 0} {
        puts "EXP-VERIFY FAILED: [join $failed_list { }]"
        flush stdout
        quit -force -code 1
    }
    puts "ALL EXPERIMENTAL CANDIDATES VERIFIED IN MODELSIM."
    flush stdout
    quit -force -code 0
}

if {![info exists ::EXP_VERIFY_SKIP_DEFAULT]} {
    exp_verify::run_candidate rf_logic tb_dm_register_file {20 us} \
        {rtl/common/cpu_types_pkg.vhd experiments/antigravity/register_file_logic.vhd} \
        {verification/unit/common/tb_util_pkg.vhd verification/unit/decode/tb_dm_register_file.vhd}

    exp_verify::run_candidate rf_mlab_dup tb_dm_register_file {20 us} \
        {rtl/common/cpu_types_pkg.vhd experiments/antigravity/register_file_mlab_dup.vhd} \
        {verification/unit/common/tb_util_pkg.vhd verification/unit/decode/tb_dm_register_file.vhd}

    exp_verify::run_candidate rf_mlab_one tb_dm_register_file {20 us} \
        {rtl/common/cpu_types_pkg.vhd experiments/antigravity/register_file_mlab_single.vhd} \
        {verification/unit/common/tb_util_pkg.vhd verification/unit/decode/tb_dm_register_file.vhd}

    exp_verify::run_candidate ctrl_qm tb_dm_control_unit {10 us} \
        {rtl/common/cpu_types_pkg.vhd rtl/common/isa_pkg.vhd experiments/antigravity/control_unit_qm.vhd} \
        {verification/unit/common/tb_util_pkg.vhd verification/unit/decode/tb_dm_control_unit.vhd}

    exp_verify::finish
}
