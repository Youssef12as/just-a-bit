# Verify every experimental cpu_frontend candidate in ModelSim against ALL four
# Phase 2B frontend testbenches (directed + 4000-cycle seeded stress) before
# comparing Quartus Fitter area results.
#
# Usage (from repository root):
#   vsim -c -l build/sim/fe_cand_verify.log -do "source experiments/frontend/verify_candidates.tcl"

set repo_root [pwd]
set work_root [file join $repo_root build sim fe_exp_verify]
file delete -force $work_root
file mkdir $work_root

set candidates {
    fe_baseline experiments/frontend/cpu_frontend_baseline.vhd
    fe_one_pc   experiments/frontend/cpu_frontend_one_pc.vhd
}

set benches {
    tb_fe_fetch_replay      {50 us}  verification/unit/frontend/tb_fe_fetch_replay.vhd
    tb_fe_redirects_control {50 us}  verification/unit/frontend/tb_fe_redirects_control.vhd
    tb_fe_interrupts_halt   {50 us}  verification/unit/frontend/tb_fe_interrupts_halt.vhd
    tb_fe_stress_seeded     {200 us} verification/unit/frontend/tb_fe_stress_seeded.vhd
}

set all_ok 1

foreach {cname cfile} $candidates {
    puts "============================================================"
    puts "Verifying candidate: $cname ($cfile)"
    puts "============================================================"

    foreach {tb_name tb_lim tb_file} $benches {
        set run_dir [file join $work_root ${cname}_${tb_name}]
        file delete -force $run_dir
        file mkdir $run_dir
        cd $run_dir

        if {[catch {vlib work} err]} {
            puts "FAIL $cname/$tb_name: vlib failed ($err)"
            set all_ok 0
            continue
        }

        set rtl_files [list \
            [file join $repo_root rtl/common/cpu_types_pkg.vhd] \
            [file join $repo_root rtl/common/isa_pkg.vhd] \
            [file join $repo_root rtl/decode/instruction_fields.vhd] \
            [file join $repo_root rtl/decode/control_unit.vhd] \
            [file join $repo_root rtl/memory/unified_ram.vhd] \
            [file join $repo_root $cfile] \
        ]

        if {[catch {eval vcom -93 -check_synthesis $rtl_files} err]} {
            puts "FAIL $cname/$tb_name: RTL compile failed ($err)"
            set all_ok 0
            continue
        }

        set tb_files [list \
            [file join $repo_root verification/unit/common/tb_util_pkg.vhd] \
            [file join $repo_root verification/unit/frontend/fe_tb_pkg.vhd] \
            [file join $repo_root $tb_file] \
        ]

        if {[catch {eval vcom -2008 $tb_files} err]} {
            puts "FAIL $cname/$tb_name: TB compile failed ($err)"
            set all_ok 0
            continue
        }

        if {[catch {vsim -quiet -t ps work.${tb_name}} err]} {
            puts "FAIL $cname/$tb_name: vsim load failed ($err)"
            set all_ok 0
            continue
        }

        onbreak {resume}
        set BreakOnAssertion 2
        run $tb_lim
        quit -sim

        if {[file exists tb_result.txt]} {
            set fh [open tb_result.txt r]
            set line [string trim [read $fh]]
            close $fh
            if {$line eq "PASS $tb_name"} {
                puts "PASS $cname/$tb_name ($line)"
            } else {
                puts "FAIL $cname/$tb_name: unexpected marker '$line'"
                set all_ok 0
            }
        } else {
            puts "FAIL $cname/$tb_name: missing tb_result.txt"
            set all_ok 0
        }
    }
}

cd $repo_root
if {$all_ok} {
    puts "ALL EXPERIMENTAL FRONTEND CANDIDATES PASSED ALL 4 BENCHES."
    quit -force -code 0
} else {
    puts "ONE OR MORE CANDIDATE CHECKS FAILED."
    quit -force -code 1
}
