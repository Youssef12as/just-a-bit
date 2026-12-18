# runner.tcl: ModelSim test runner for the CMPS 301 processor.
#
# Normally started by scripts/run_tests.py, which runs one simulator process
# per test under a wall-clock timeout. It can also run inside ModelSim (see
# scripts/README.md); in batch mode a design that fails to load then ends the
# whole run, because vsim -c exits on load errors:
#   batch:   vsim -c -do "source scripts/modelsim/runner.tcl; runner::batch all"
#   console: source scripts/modelsim/runner.tcl; runner::main run tb_isa_pkg
#
# Tests are registered with runner::test in verification/**/tests.tcl.
# Negative runner self-tests live in scripts/selftest/tests.tcl and are only
# loaded with -negative; "all" never includes them.
#
# A test passes only when all of these hold:
#   * every source compiles (rtl/* as VHDL-93 with -check_synthesis, all
#     other files as VHDL-2008) into a freshly created library;
#   * the design loads and runs, with any error-or-worse assertion breaking
#     the run;
#   * the run stops (std.env.stop) before its time limit, and the testbench
#     has written "PASS ..." to tb_result.txt (tb_util_pkg.tb_pass).

namespace eval runner {
    variable root [file normalize [file join [file dirname [file normalize [info script]]] .. ..]]
    variable build_dir [file join $root build sim]
    variable default_limit {1 ms}
    variable tests [dict create]
    variable negative [dict create]
    variable table tests
    variable registry_file ""
}

# ---------------------------------------------------------------------------
# Registration API (called from tests.tcl files)
# ---------------------------------------------------------------------------

# runner::rtl_list: the processor RTL in compile order, from
# quartus/static/sources.txt, the list Quartus compiles. Benches of the whole
# processor use it so that simulation and synthesis compile the same files.
proc runner::rtl_list {} {
    variable root
    set f [open [file join $root quartus static sources.txt] r]
    set files [regexp -all -inline {\S+} [read $f]]
    close $f
    return $files
}

# runner::test NAME -sources {FILE ...} ?-top ENTITY? ?-limit {N UNIT}?
#              ?-generics {NAME VALUE ...}? ?-setup PROC? ?-image_generic NAME?
#   -sources        repository-relative VHDL files, compiled in this order
#   -top            top-level entity (default: NAME)
#   -limit          simulation time limit, e.g. {100 us} (default {1 ms})
#   -generics       generic overrides for the top level
#   -setup          Tcl command called with the run directory before compiling
#   -image_generic  string generic that receives an external image (-image)
proc runner::test {name args} {
    variable tests
    variable negative
    variable table
    variable default_limit
    variable registry_file
    set where "$registry_file: test '$name'"
    if {![regexp {^[A-Za-z][A-Za-z0-9_]*$} $name]} {
        error "$registry_file: invalid test name '$name'"
    }
    if {[llength $args] % 2 != 0} {
        error "$where: options must be -option value pairs"
    }
    set opts [dict create -top $name -sources {} -limit $default_limit \
                  -generics {} -setup {} -image_generic {}]
    foreach {key value} $args {
        if {![dict exists $opts $key]} {
            error "$where: unknown option '$key'"
        }
        dict set opts $key $value
    }
    if {[llength [dict get $opts -sources]] == 0} {
        error "$where: -sources is empty"
    }
    if {[llength [dict get $opts -generics]] % 2 != 0} {
        error "$where: -generics must be NAME VALUE pairs"
    }
    limit_ps [dict get $opts -limit]
    if {[dict exists $tests $name] || [dict exists $negative $name]} {
        error "$where: duplicate test name"
    }
    dict set opts -registry $registry_file
    dict set $table $name $opts
}

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

proc runner::usage_error {msg} {
    error $msg {} {RUNNER USAGE}
}

proc runner::relpath {path} {
    variable root
    set prefix "$root/"
    if {[string first $prefix $path] == 0} {
        return [string range $path [string length $prefix] end]
    }
    return $path
}

# Converts {N UNIT} to picoseconds; rejects anything else.
proc runner::limit_ps {limit} {
    if {![regexp {^\s*([0-9]+)\s*(ps|ns|us|ms|sec)\s*$} $limit -> count unit] || $count == 0} {
        error "invalid time limit '$limit' (expected e.g. {100 us}; units ps ns us ms sec)"
    }
    set scale [dict get {ps 1 ns 1000 us 1000000 ms 1000000000 sec 1000000000000} $unit]
    return [expr {$count * $scale}]
}

proc runner::format_ps {ps} {
    foreach {unit scale} {sec 1000000000000 ms 1000000000 us 1000000 ns 1000} {
        if {$ps >= $scale && $ps % $scale == 0} {
            return "[expr {$ps / $scale}] $unit"
        }
    }
    return "$ps ps"
}

# All tests.tcl files below dir, in a stable order.
proc runner::find_registries {dir} {
    set found [lsort [glob -nocomplain -types f -directory $dir tests.tcl]]
    foreach sub [lsort [glob -nocomplain -types d -directory $dir *]] {
        lappend found {*}[find_registries $sub]
    }
    return $found
}

proc runner::load_registry {file target} {
    variable table
    variable registry_file
    set table $target
    set registry_file [relpath $file]
    if {[catch {uplevel #0 [list source $file]} err]} {
        set table tests
        usage_error "cannot load test registry: $err"
    }
    set table tests
}

proc runner::load_registries {with_negative} {
    variable root
    variable tests
    variable negative
    set tests [dict create]
    set negative [dict create]
    foreach file [find_registries [file join $root verification]] {
        load_registry $file tests
    }
    if {$with_negative} {
        load_registry [file join $root scripts selftest tests.tcl] negative
    }
}

proc runner::options_of {name} {
    variable tests
    variable negative
    if {[dict exists $tests $name]} {
        return [dict get $tests $name]
    }
    return [dict get $negative $name]
}

# Exact names may name any loaded test; glob patterns match normal tests only.
proc runner::select {names} {
    variable tests
    variable negative
    set selected {}
    foreach name $names {
        if {[regexp {[*?\[]} $name]} {
            set matches [lsort [lsearch -all -inline -glob [dict keys $tests] $name]]
        } elseif {[dict exists $tests $name] || [dict exists $negative $name]} {
            set matches [list $name]
        } else {
            usage_error "unknown test '$name' (use 'list' to see registered tests)"
        }
        foreach m $matches {
            if {$m ni $selected} {
                lappend selected $m
            }
        }
    }
    return $selected
}

# ---------------------------------------------------------------------------
# Running tests
# ---------------------------------------------------------------------------

# Returns {PASS detail} or {FAIL "category: detail"}; runs inside dir.
proc runner::run_in_dir {name opts image dir} {
    variable root
    set generics [dict get $opts -generics]

    set setup [dict get $opts -setup]
    if {$setup ne ""} {
        if {[catch {uplevel #0 [list {*}$setup $dir]} err]} {
            return [list FAIL "setup: $setup failed: $err"]
        }
    }
    if {$image ne ""} {
        if {[catch {file copy -force $image [file join $dir external_image.mem]} err]} {
            return [list FAIL "setup: cannot stage image: $err"]
        }
        dict set generics [dict get $opts -image_generic] external_image.mem
        puts "RUNNER: $name checks external image $image"
    }

    if {[catch {vlib work} err]} {
        return [list FAIL "setup: vlib failed: $err"]
    }
    foreach src [dict get $opts -sources] {
        set path [file join $root $src]
        if {![file isfile $path]} {
            return [list FAIL "compile: missing source $src"]
        }
        if {[string match rtl/* $src]} {
            set flags {-93 -check_synthesis}
        } else {
            set flags {-2008}
        }
        if {[catch {vcom -quiet {*}$flags -work work $path}]} {
            return [list FAIL "compile: vcom failed on $src (see messages above)"]
        }
    }

    set gargs {}
    foreach {gname gvalue} $generics {
        lappend gargs "-g$gname=$gvalue"
    }
    set top [dict get $opts -top]
    # Note: in vsim -c mode ModelSim exits the whole process (code 12) when a
    # design fails to load, so this catch only helps in the GUI. That is why
    # run_tests.py starts one simulator process per test.
    puts "RUNNER-LOAD: $name work.$top"
    if {[catch {vsim -quiet -t ps -onfinish stop {*}$gargs work.$top} err]} {
        return [list FAIL "load: cannot load work.$top: $err"]
    }
    # Must be set after loading: break on assertions of severity error or worse.
    set ::BreakOnAssertion 2

    set limit [dict get $opts -limit]
    if {[catch {run {*}$limit} err]} {
        return [list FAIL "run: $err"]
    }
    set status [runStatus -full]
    set now_ps [uplevel #0 {set now}]

    set marker ""
    if {[file isfile tb_result.txt]} {
        set f [open tb_result.txt r]
        set marker [string trim [read $f]]
        close $f
    }
    set at [format_ps $now_ps]

    if {[lindex $marker 0] eq "PASS" && [string match break* $status]} {
        return [list PASS "($marker at $at)"]
    }
    if {[string match break* $status]} {
        return [list FAIL "stopped: run stopped at $at without a PASS marker (failed check or assertion; see messages above)"]
    }
    # ModelSim advances time to the limit even when no events remain, so a
    # hung testbench and one that went idle without tb_pass look the same.
    return [list FAIL "timeout: reached the $limit limit without a PASS marker (testbench still running, or idle without calling tb_pass)"]
}

proc runner::run_one {name image} {
    variable build_dir
    set opts [options_of $name]
    set dir [file join $build_dir $name]
    puts "RUNNER: ---- $name (top [dict get $opts -top], limit [dict get $opts -limit])"
    if {[catch {file delete -force $dir; file mkdir $dir} err]} {
        return [list FAIL "setup: cannot recreate [relpath $dir]: $err"]
    }
    set here [pwd]
    cd $dir
    set failed [catch {run_in_dir $name $opts $image $dir} result]
    catch {quit -sim}
    cd $here
    if {$failed} {
        return [list FAIL "runner: $result"]
    }
    return $result
}

proc runner::run_tests {selected image} {
    set failed {}
    foreach name $selected {
        lassign [run_one $name $image] verdict detail
        puts "RUNNER-TEST: $name $verdict $detail"
        if {$verdict ne "PASS"} {
            lappend failed $name
        }
    }
    set total [llength $selected]
    puts "RUNNER-SUMMARY: [expr {$total - [llength $failed]}] passed, [llength $failed] failed, $total selected"
    if {[llength $failed]} {
        puts "RUNNER-FAILED: [join $failed { }]"
        return 1
    }
    return 0
}

# ---------------------------------------------------------------------------
# Entry points
# ---------------------------------------------------------------------------

# runner::main (all | list | run NAME|PATTERN ...) ?-image FILE? ?-negative?
#              ?-select-only?
# Returns 0 when every selected test passed, 1 otherwise; raises an error for
# usage problems (unknown test, empty selection, bad arguments, registry).
# -select-only validates the selection, prints it on a RUNNER-SELECTED line
# and returns 0 without running anything (used by run_tests.py).
proc runner::main {args} {
    variable tests
    variable negative
    set command [lindex $args 0]
    set names {}
    set image ""
    set with_negative 0
    set select_only 0
    for {set i 1} {$i < [llength $args]} {incr i} {
        set arg [lindex $args $i]
        switch -- $arg {
            -image {
                incr i
                if {$i >= [llength $args]} {
                    usage_error "-image needs a file name"
                }
                if {[string trim [lindex $args $i]] eq ""} {
                    usage_error "-image path is empty"
                }
                set image [file normalize [lindex $args $i]]
            }
            -negative {
                set with_negative 1
            }
            -select-only {
                set select_only 1
            }
            default {
                if {[string match -* $arg]} {
                    usage_error "unknown option '$arg'"
                }
                lappend names $arg
            }
        }
    }

    load_registries $with_negative

    switch -- $command {
        list {
            foreach name [lsort [dict keys $tests]] {
                set o [dict get $tests $name]
                puts [format "RUNNER-LIST: %-24s %-10s %s" $name [dict get $o -limit] [dict get $o -registry]]
            }
            foreach name [lsort [dict keys $negative]] {
                set o [dict get $negative $name]
                puts [format "RUNNER-LIST: %-24s %-10s %s (negative)" $name [dict get $o -limit] [dict get $o -registry]]
            }
            return 0
        }
        all {
            if {[llength $names]} {
                usage_error "'all' takes no test names"
            }
            set selected [lsort [dict keys $tests]]
        }
        run {
            if {![llength $names]} {
                usage_error "'run' needs at least one test name or glob pattern"
            }
            set selected [select $names]
        }
        default {
            usage_error "unknown command '$command' (expected all, list or run)"
        }
    }
    if {![llength $selected]} {
        usage_error "empty selection: no registered test matches"
    }
    if {$image ne ""} {
        if {![file isfile $image]} {
            usage_error "image file not found: $image"
        }
        foreach name $selected {
            if {[dict get [options_of $name] -image_generic] eq ""} {
                usage_error "test '$name' does not accept -image"
            }
        }
    }
    if {$select_only} {
        puts "RUNNER-SELECTED: [join $selected { }]"
        return 0
    }
    return [run_tests $selected $image]
}

# Batch wrapper: runs main and exits vsim with 0 (pass), 1 (test failure) or
# 2 (usage or runner error). Always prints a RUNNER-RESULT line first.
proc runner::batch {args} {
    onbreak {resume}
    if {[catch {runner::main {*}$args} result options]} {
        if {[dict get $options -errorcode] eq {RUNNER USAGE}} {
            puts "RUNNER-ERROR: $result"
        } else {
            puts "RUNNER-ERROR: internal error: [dict get $options -errorinfo]"
        }
        set code 2
        puts "RUNNER-RESULT: ERROR"
    } elseif {$result == 0} {
        set code 0
        puts "RUNNER-RESULT: OK"
    } else {
        set code 1
        puts "RUNNER-RESULT: FAILED"
    }
    flush stdout
    quit -force -code $code
}
