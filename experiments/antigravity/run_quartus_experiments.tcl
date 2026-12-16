# Reproducible Quartus Prime synthesis/fitter/timing script for Phase 2A
# decode & memory components and optimization candidates.
#
# Usage (from repository root):
#   quartus_sh -t experiments/antigravity/run_quartus_experiments.tcl [target ...]
#
# Targets (all run if none specified):
#   rf_behav     - Production behavioral 8x32 register_file (auto RAM inference)
#   rf_logic     - Experimental pure FF+MUX 8x32 register_file (ramstyle=logic)
#   rf_mlab_dup  - Experimental duplicated 8x32 MLAB register_file
#   rf_mlab_one  - Experimental single 8x32 MLAB-tagged register_file
#   ram_m10k     - Production 4096x32 unified_ram (M10K inference check)
#   ctrl_case    - Production case-based Control_Unit
#   ctrl_qm      - Experimental Quine-McCluskey Control_Unit (01 sec. 5)
#   decode_mem   - Combined wrapper of all 7 production Phase 2A entities
#
# Every build runs inside build/quartus/<target>/ (git-ignored) with identical
# settings: Cyclone V 5CSEMA5F31C6, Seed 1, VHDL-93 input, default effort,
# and experiments/antigravity/common.sdc (100 MHz / 10 ns clock).

load_package flow

set repo_root [pwd]
set exp_dir   [file join $repo_root experiments antigravity]
set out_root  [file join $repo_root build quartus]
set sdc_file  [file join $exp_dir common.sdc]

set all_targets {rf_behav rf_logic rf_mlab_dup rf_mlab_one ram_m10k ctrl_case ctrl_qm decode_mem}
if {[llength $argv] > 0} {
    set targets $argv
} else {
    set targets $all_targets
}

array set top_map {
    rf_behav    synth_wrap_rf
    rf_logic    synth_wrap_rf
    rf_mlab_dup synth_wrap_rf
    rf_mlab_one synth_wrap_rf
    ram_m10k    synth_wrap_ram
    ctrl_case   synth_wrap_ctrl
    ctrl_qm     synth_wrap_ctrl
    decode_mem  synth_wrap_decode_mem
}

set files_map(rf_behav) [list \
    rtl/common/cpu_types_pkg.vhd \
    rtl/decode/register_file.vhd \
    experiments/antigravity/synth_wrap_rf.vhd \
]

set files_map(rf_logic) [list \
    rtl/common/cpu_types_pkg.vhd \
    experiments/antigravity/register_file_logic.vhd \
    experiments/antigravity/synth_wrap_rf.vhd \
]

set files_map(rf_mlab_dup) [list \
    rtl/common/cpu_types_pkg.vhd \
    experiments/antigravity/register_file_mlab_dup.vhd \
    experiments/antigravity/synth_wrap_rf.vhd \
]

set files_map(rf_mlab_one) [list \
    rtl/common/cpu_types_pkg.vhd \
    experiments/antigravity/register_file_mlab_single.vhd \
    experiments/antigravity/synth_wrap_rf.vhd \
]

set files_map(ram_m10k) [list \
    rtl/common/cpu_types_pkg.vhd \
    rtl/memory/unified_ram.vhd \
    experiments/antigravity/synth_wrap_ram.vhd \
]

set files_map(ctrl_case) [list \
    rtl/common/cpu_types_pkg.vhd \
    rtl/common/isa_pkg.vhd \
    rtl/decode/control_unit.vhd \
    experiments/antigravity/synth_wrap_ctrl.vhd \
]

set files_map(ctrl_qm) [list \
    rtl/common/cpu_types_pkg.vhd \
    rtl/common/isa_pkg.vhd \
    experiments/antigravity/control_unit_qm.vhd \
    experiments/antigravity/synth_wrap_ctrl.vhd \
]

set files_map(decode_mem) [list \
    rtl/common/cpu_types_pkg.vhd \
    rtl/common/isa_pkg.vhd \
    rtl/decode/instruction_fields.vhd \
    rtl/decode/control_unit.vhd \
    rtl/decode/register_file.vhd \
    rtl/decode/decode_operands.vhd \
    rtl/memory/unified_ram.vhd \
    rtl/memory/effective_address.vhd \
    rtl/memory/stack_pointer.vhd \
    experiments/antigravity/synth_wrap_decode_mem.vhd \
]

proc extract_metric {filepath pattern} {
    if {![file exists $filepath]} { return "N/A" }
    set fh [open $filepath r]
    set content [read $fh]
    close $fh
    if {[regexp -line $pattern $content -> val]} {
        return [string trim $val]
    }
    return "N/A"
}

foreach tgt $targets {
    if {![info exists top_map($tgt)]} {
        puts "ERROR: Unknown target '$tgt'"
        exit 2
    }
    set work_dir [file join $out_root $tgt]
    file delete -force $work_dir
    file mkdir $work_dir
    cd $work_dir

    puts "============================================================"
    puts "Compiling target: $tgt (top: $top_map($tgt))"
    puts "============================================================"

    project_new $tgt -overwrite
    set_global_assignment -name FAMILY "Cyclone V"
    set_global_assignment -name DEVICE 5CSEMA5F31C6
    set_global_assignment -name TOP_LEVEL_ENTITY $top_map($tgt)
    set_global_assignment -name VHDL_INPUT_VERSION VHDL_1993
    set_global_assignment -name SEED 1
    set_global_assignment -name NUM_PARALLEL_PROCESSORS ALL
    set_global_assignment -name SDC_FILE $sdc_file

    foreach rel_f $files_map($tgt) {
        set_global_assignment -name VHDL_FILE [file join $repo_root $rel_f]
    }

    # Prevent Quartus from complaining about unassigned I/O pins by marking
    # non-clock wrapper I/Os virtual? No: keep real default pins for realistic
    # comparison; virtual pins only if pin count exceeds 5CSEMA5F31C6 (457 I/O).
    # All wrappers here are well under 300 pins.

    if {[catch {execute_flow -compile} err]} {
        puts "ERROR compiling $tgt: $err"
        project_close
        cd $repo_root
        exit 1
    }

    set fit_rpt [file join $work_dir output_files ${tgt}.fit.rpt]
    if {![file exists $fit_rpt]} { set fit_rpt [file join $work_dir ${tgt}.fit.rpt] }
    set fit_sum [file join $work_dir output_files ${tgt}.fit.summary]
    if {![file exists $fit_sum]} { set fit_sum [file join $work_dir ${tgt}.fit.summary] }
    set sta_rpt [file join $work_dir output_files ${tgt}.sta.rpt]
    if {![file exists $sta_rpt]} { set sta_rpt [file join $work_dir ${tgt}.sta.rpt] }

    set alms   [extract_metric $fit_sum {Logic utilization \(in ALMs\)\s*:\s*(.+)}]
    set regs   [extract_metric $fit_sum {Total registers\s*:\s*(.+)}]
    set membit [extract_metric $fit_sum {Total block memory bits\s*:\s*(.+)}]
    set dsps   [extract_metric $fit_sum {Total DSP Blocks\s*:\s*(.+)}]
    set mlabs  [extract_metric $fit_rpt {ALMs needed \[=A-B\+C\]\s*;\s*([^;]+)}]
    set mlab_m [extract_metric $fit_rpt {Total MLAB memory bits\s*;\s*([^;]+)}]
    set slack  [extract_metric $sta_rpt {Slow 1100mV 85C Model Setup Summary[\r\n]+[^\r\n]+[\r\n]+[^\r\n]+[\r\n]+[^\r\n]+[\r\n]+;\s*clk\s*;\s*([^;\s]+)}]
    set fmax   [extract_metric $sta_rpt {Slow 1100mV 85C Model Fmax Summary[\r\n]+[^\r\n]+[\r\n]+[^\r\n]+[\r\n]+[^\r\n]+[\r\n]+;\s*([^;]+?)\s*;}]

    puts "SUMMARY $tgt | ALMs=$alms | Regs=$regs | BlockMemBits=$membit | MLABBits=$mlab_m | DSPs=$dsps | SetupSlack85C=$slack | Fmax85C=$fmax"

    project_close
    cd $repo_root
}

puts "ALL QUARTUS EXPERIMENTS COMPLETED."
