# ModelSim verification of experimental optimization candidates (kept outside
# the normal verification/ test runner so only production RTL is in `all`).
#
# Verifies:
#   1. experiments/antigravity/register_file_mlab_dup.vhd    via tb_dm_register_file
#   2. experiments/antigravity/register_file_mlab_single.vhd via tb_dm_register_file
#   3. experiments/antigravity/control_unit_qm.vhd           via tb_dm_control_unit
#
# Run from repo root:
#   vsim -c -do "source experiments/antigravity/verify_candidates.tcl"

set repo_root [pwd]
set exp_sim   [file join $repo_root build sim exp_verify]

proc run_candidate {name top limit rtl_files tb_files} {
    global repo_root exp_sim
    set rundir [file join $exp_sim $name]
    file delete -force $rundir
    file mkdir $rundir
    cd $rundir
    vlib work
    vmap work work

    foreach f $rtl_files {
        if {[catch {vcom -93 -check_synthesis -work work [file join $repo_root $f]} err]} {
            puts "EXP-VERIFY FAIL ($name): compile RTL $f: $err"
            cd $repo_root
            quit -force -code 1
        }
    }
    foreach f $tb_files {
        if {[catch {vcom -2008 -work work [file join $repo_root $f]} err]} {
            puts "EXP-VERIFY FAIL ($name): compile TB $f: $err"
            cd $repo_root
            quit -force -code 1
        }
    }
    vsim -t ps -onfinish stop work.$top
    set AssertionEnable 1
    set BreakOnAssertion 2
    run $limit
    if {[file exists tb_result.txt]} {
        set fh [open tb_result.txt r]
        set line [string trim [gets $fh]]
        close $fh
        puts "EXP-VERIFY PASS ($name): $line"
    } else {
        puts "EXP-VERIFY FAIL ($name): no tb_result.txt"
        quit -sim
        cd $repo_root
        quit -force -code 1
    }
    quit -sim
    cd $repo_root
}

run_candidate rf_logic tb_dm_register_file {20 us} \
    {rtl/common/cpu_types_pkg.vhd experiments/antigravity/register_file_logic.vhd} \
    {verification/unit/common/tb_util_pkg.vhd verification/unit/decode/tb_dm_register_file.vhd}

run_candidate rf_mlab_dup tb_dm_register_file {20 us} \
    {rtl/common/cpu_types_pkg.vhd experiments/antigravity/register_file_mlab_dup.vhd} \
    {verification/unit/common/tb_util_pkg.vhd verification/unit/decode/tb_dm_register_file.vhd}

run_candidate rf_mlab_one tb_dm_register_file {20 us} \
    {rtl/common/cpu_types_pkg.vhd experiments/antigravity/register_file_mlab_single.vhd} \
    {verification/unit/common/tb_util_pkg.vhd verification/unit/decode/tb_dm_register_file.vhd}

run_candidate ctrl_qm tb_dm_control_unit {10 us} \
    {rtl/common/cpu_types_pkg.vhd rtl/common/isa_pkg.vhd experiments/antigravity/control_unit_qm.vhd} \
    {verification/unit/common/tb_util_pkg.vhd verification/unit/decode/tb_dm_control_unit.vhd}

puts "ALL EXPERIMENTAL CANDIDATES VERIFIED IN MODELSIM."
quit -force -code 0
