# Reproducible Quartus Prime synthesis/fitter/timing script for Phase 2A
# decode & memory components and optimization candidates.
#
# Usage (from repository root):
#   quartus_sh -t experiments/antigravity/run_quartus_experiments.tcl [--parse-only] [target ...]
#
# Options:
#   --parse-only - Skip compilation and re-parse existing build/quartus/<target>/
#                  reports to validate metric extraction.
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

set parse_only 0
set targets {}
foreach arg $argv {
    if {$arg eq "--parse-only"} {
        set parse_only 1
    } else {
        lappend targets $arg
    }
}

if {!$parse_only} {
    load_package flow
}

set repo_root [pwd]
set exp_dir   [file join $repo_root experiments antigravity]
set out_root  [file join $repo_root build quartus]
set sdc_file  [file join $exp_dir common.sdc]

set all_targets {rf_behav rf_logic rf_mlab_dup rf_mlab_one ram_m10k ctrl_case ctrl_qm decode_mem}
if {[llength $targets] == 0} {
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

proc read_file_lines {filepath} {
    if {![file exists $filepath]} { return {} }
    set fh [open $filepath r]
    set content [read $fh]
    close $fh
    set content [string map {"\r\n" "\n" "\r" "\n"} $content]
    return [split $content "\n"]
}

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

# Splits a Quartus semicolon-delimited report table row "; c0 ; c1 ; ... ;"
# into a list of trimmed cell strings. Returns {} if not a table row.
proc parse_rpt_row {line} {
    set t [string trim $line]
    if {[string length $t] < 2} { return {} }
    if {[string index $t 0] ne ";" || [string index $t end] ne ";"} { return {} }
    set inner [string range $t 1 end-1]
    set raw_cells [split $inner ";"]
    set cells {}
    foreach c $raw_cells {
        lappend cells [string trim $c]
    }
    return $cells
}

proc is_border_line {line} {
    return [regexp {^[\+\-=]+$} [string trim $line]]
}

# Extracts a value from a Quartus .sta.rpt boxed summary panel regardless of
# column width, column order, or Quartus 20.1 / 25.1 formatting variations.
#   title_re     - regex matching the single-cell boxed panel title
#   key_col_re   - regex matching the header name of the lookup column
#   key_val      - exact cell value to match in the lookup column (e.g. "clk")
#   val_col_re   - regex matching the header name of the value column
proc extract_sta_table_cell {filepath title_re key_col_re key_val val_col_re} {
    set lines [read_file_lines $filepath]
    if {[llength $lines] == 0} { return "N/A" }

    # States: 0 = searching panel title, 1 = waiting column header, 2 = reading rows
    set state 0
    set key_idx -1
    set val_idx -1

    foreach line $lines {
        set t [string trim $line]
        if {$state == 0} {
            set cells [parse_rpt_row $t]
            if {[llength $cells] == 1 && [regexp -nocase $title_re [lindex $cells 0]]} {
                set state 1
                set key_idx -1
                set val_idx -1
            }
        } elseif {$state == 1} {
            if {[is_border_line $t]} { continue }
            set cells [parse_rpt_row $t]
            if {[llength $cells] >= 2} {
                for {set i 0} {$i < [llength $cells]} {incr i} {
                    set hdr [lindex $cells $i]
                    if {$key_idx < 0 && [regexp -nocase $key_col_re $hdr]} {
                        set key_idx $i
                    }
                    if {$val_idx < 0 && [regexp -nocase $val_col_re $hdr]} {
                        set val_idx $i
                    }
                }
                if {$key_idx >= 0 && $val_idx >= 0} {
                    set state 2
                } else {
                    # Unexpected panel format; reset and continue searching
                    set state 0
                }
            } elseif {$t ne ""} {
                set state 0
            }
        } elseif {$state == 2} {
            if {[is_border_line $t]} { continue }
            set cells [parse_rpt_row $t]
            if {[llength $cells] == 0} {
                # End of this panel
                set state 0
                continue
            }
            if {[lindex $cells $key_idx] eq $key_val} {
                return [lindex $cells $val_idx]
            }
        }
    }
    return "N/A"
}

# Fallback for Setup Slack: parse Quartus STA message lines
#   "Analyzing Slow 1100mV 85C Model" -> "Worst-case setup slack is <val>"
proc extract_sta_setup_fallback {filepath corner_re} {
    set lines [read_file_lines $filepath]
    set in_corner 0
    foreach line $lines {
        if {[regexp -nocase "Analyzing\\s+$corner_re" $line]} {
            set in_corner 1
            continue
        }
        if {$in_corner} {
            if {[regexp -nocase {Analyzing\s+} $line]} {
                set in_corner 0
                continue
            }
            if {[regexp -nocase {Worst-case setup slack is\s+([-+]?[0-9]+(?:\.[0-9]+)?)} $line -> val]} {
                return [string trim $val]
            }
        }
    }
    return "N/A"
}

proc extract_sta_setup_85c {filepath clock_name} {
    set val [extract_sta_table_cell $filepath \
        {Slow\s+1100mV\s+85C\s+Model.*Setup\s+Summary} \
        {^Clock(\s+Name)?$} $clock_name \
        {^Slack$}]
    if {$val ne "N/A"} { return $val }
    return [extract_sta_setup_fallback $filepath {Slow\s+1100mV\s+85C\s+Model}]
}

proc extract_sta_fmax_85c {filepath clock_name} {
    return [extract_sta_table_cell $filepath \
        {Slow\s+1100mV\s+85C\s+Model.*Fmax\s+Summary} \
        {^Clock(\s+Name)?$} $clock_name \
        {^Fmax$}]
}

proc report_target_summary {tgt work_dir} {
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
    set mlab_m [extract_metric $fit_rpt {Total MLAB memory bits\s*;\s*([^;]+)}]
    set slack  [extract_sta_setup_85c $sta_rpt clk]
    set fmax   [extract_sta_fmax_85c  $sta_rpt clk]

    puts "SUMMARY $tgt | ALMs=$alms | Regs=$regs | BlockMemBits=$membit | MLABBits=$mlab_m | DSPs=$dsps | SetupSlack85C=$slack | Fmax85C=$fmax"
}

foreach tgt $targets {
    if {![info exists top_map($tgt)]} {
        puts "ERROR: Unknown target '$tgt'"
        exit 2
    }
    set work_dir [file join $out_root $tgt]

    if {$parse_only} {
        if {![file isdirectory $work_dir]} {
            puts "ERROR: Report directory not found for '$tgt': $work_dir"
            exit 1
        }
        report_target_summary $tgt $work_dir
        continue
    }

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

    if {[catch {execute_flow -compile} err]} {
        puts "ERROR compiling $tgt: $err"
        project_close
        cd $repo_root
        exit 1
    }

    report_target_summary $tgt $work_dir

    project_close
    cd $repo_root
}

puts "ALL QUARTUS EXPERIMENTS COMPLETED."
