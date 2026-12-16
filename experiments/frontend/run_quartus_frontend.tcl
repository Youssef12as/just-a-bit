# Reproducible Quartus Prime 25.1std synthesis/fitter/timing script for
# Phase 2B cpu_frontend baseline and area-optimization candidates.
#
# Usage (from repository root):
#   quartus_sh -t experiments/frontend/run_quartus_frontend.tcl [--seed N] [--parse-only] [target ...]
#
# Targets (all run if none specified):
#   fe_base          - Production baseline cpu_frontend (standalone wrapper, 0 M10Ks)
#   fe_shared_addsub - Candidate 1: single shared 12-bit add/sub + reset-free data FFs (standalone)
#   fe_one_pc        - Candidate 2: single 12-bit fetch_pc_r, 40 FFs (standalone)
#   fe_base_ram      - Production baseline + unified_ram + decode (16 M10Ks)
#   fe_shared_ram    - Candidate 1 + unified_ram + decode (16 M10Ks)
#   fe_one_pc_ram    - Candidate 2 + unified_ram + decode (16 M10Ks)
#
# Selection rule:
#   1. Functional correctness (all 4 tb_fe_* benches pass)
#   2. Minimum fitted ALMs (Flow Summary)
#   3. Tie-breaker: minimum total registers
#   Timing (100 MHz SDC) is diagnostic only; never sacrifice ALMs for Fmax.

set parse_only 0
set seed_val 1
set targets {}

set idx 0
while {$idx < [llength $argv]} {
    set arg [lindex $argv $idx]
    if {$arg eq "--parse-only"} {
        set parse_only 1
    } elseif {$arg eq "--seed"} {
        incr idx
        set seed_val [lindex $argv $idx]
    } else {
        lappend targets $arg
    }
    incr idx
}

if {!$parse_only} {
    load_package flow
}

set repo_root [pwd]
set exp_dir   [file join $repo_root experiments frontend]
set out_root  [file join $repo_root build quartus_fe]
set sdc_file  [file join $exp_dir common.sdc]

set all_targets {fe_base fe_shared_addsub fe_one_pc fe_base_ram fe_shared_ram fe_one_pc_ram}
if {[llength $targets] == 0} {
    set targets $all_targets
}

array set top_map {
    fe_base          synth_wrap_frontend
    fe_shared_addsub synth_wrap_frontend
    fe_one_pc        synth_wrap_frontend
    fe_base_ram      synth_wrap_frontend_ram
    fe_shared_ram    synth_wrap_frontend_ram
    fe_one_pc_ram    synth_wrap_frontend_ram
}

set files_map(fe_base) [list \
    rtl/common/cpu_types_pkg.vhd \
    rtl/common/isa_pkg.vhd \
    experiments/frontend/cpu_frontend_baseline.vhd \
    experiments/frontend/synth_wrap_frontend.vhd \
]

set files_map(fe_shared_addsub) [list \
    rtl/common/cpu_types_pkg.vhd \
    rtl/common/isa_pkg.vhd \
    rtl/fetch/frontend/cpu_frontend.vhd \
    experiments/frontend/synth_wrap_frontend.vhd \
]

set files_map(fe_one_pc) [list \
    rtl/common/cpu_types_pkg.vhd \
    rtl/common/isa_pkg.vhd \
    experiments/frontend/cpu_frontend_one_pc.vhd \
    experiments/frontend/synth_wrap_frontend.vhd \
]

set files_map(fe_base_ram) [list \
    rtl/common/cpu_types_pkg.vhd \
    rtl/common/isa_pkg.vhd \
    rtl/decode/instruction_fields.vhd \
    rtl/decode/control_unit.vhd \
    rtl/memory/unified_ram.vhd \
    experiments/frontend/cpu_frontend_baseline.vhd \
    experiments/frontend/synth_wrap_frontend_ram.vhd \
]

set files_map(fe_shared_ram) [list \
    rtl/common/cpu_types_pkg.vhd \
    rtl/common/isa_pkg.vhd \
    rtl/decode/instruction_fields.vhd \
    rtl/decode/control_unit.vhd \
    rtl/memory/unified_ram.vhd \
    rtl/fetch/frontend/cpu_frontend.vhd \
    experiments/frontend/synth_wrap_frontend_ram.vhd \
]

set files_map(fe_one_pc_ram) [list \
    rtl/common/cpu_types_pkg.vhd \
    rtl/common/isa_pkg.vhd \
    rtl/decode/instruction_fields.vhd \
    rtl/decode/control_unit.vhd \
    rtl/memory/unified_ram.vhd \
    experiments/frontend/cpu_frontend_one_pc.vhd \
    experiments/frontend/synth_wrap_frontend_ram.vhd \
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

proc extract_sta_table_cell {filepath title_re key_col_re key_val val_col_re} {
    set lines [read_file_lines $filepath]
    if {[llength $lines] == 0} { return "N/A" }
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
                    if {$key_idx < 0 && [regexp -nocase $key_col_re $hdr]} { set key_idx $i }
                    if {$val_idx < 0 && [regexp -nocase $val_col_re $hdr]} { set val_idx $i }
                }
                if {$key_idx >= 0 && $val_idx >= 0} { set state 2 } else { set state 0 }
            } elseif {$t ne ""} {
                set state 0
            }
        } elseif {$state == 2} {
            if {[is_border_line $t]} { continue }
            set cells [parse_rpt_row $t]
            if {[llength $cells] == 0} { set state 0; continue }
            if {[lindex $cells $key_idx] eq $key_val} {
                return [lindex $cells $val_idx]
            }
        }
    }
    return "N/A"
}

proc extract_entity_fe {fit_rpt} {
    set lines [read_file_lines $fit_rpt]
    foreach line $lines {
        if {[regexp {;\s*\|cpu_frontend:u_fe\|\s*;} $line]} {
            set cells [parse_rpt_row $line]
            if {[llength $cells] >= 8} {
                return "fe_ALMs=[lindex $cells 1] fe_ALUTs=[lindex $cells 6] fe_Regs=[lindex $cells 7]"
            }
        }
    }
    return "fe_entity=N/A"
}

proc report_target_summary {tgt seed_v work_dir} {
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
    set setup  [extract_sta_table_cell $sta_rpt {Slow\s+1100mV\s+85C\s+Model.*Setup\s+Summary} {^Clock(\s+Name)?$} clk {^Slack$}]
    set hold   [extract_sta_table_cell $sta_rpt {Fast\s+1100mV\s+0C\s+Model.*Hold\s+Summary}  {^Clock(\s+Name)?$} clk {^Slack$}]
    set fmax   [extract_sta_table_cell $sta_rpt {Slow\s+1100mV\s+85C\s+Model.*Fmax\s+Summary}  {^Clock(\s+Name)?$} clk {^Fmax$}]
    set sub    [extract_entity_fe $fit_rpt]

    puts "SUMMARY $tgt (seed=$seed_v) | ALMs=$alms | Regs=$regs | BlockMemBits=$membit | DSPs=$dsps | Setup85C=$setup | Hold0C=$hold | Fmax85C=$fmax | $sub"
}

foreach tgt $targets {
    if {![info exists top_map($tgt)]} {
        puts "ERROR: Unknown target '$tgt'"
        exit 2
    }
    set work_dir [file join $out_root "${tgt}_s${seed_val}"]

    if {$parse_only} {
        if {![file isdirectory $work_dir]} {
            puts "ERROR: Report directory not found: $work_dir"
            exit 1
        }
        report_target_summary $tgt $seed_val $work_dir
        continue
    }

    file delete -force $work_dir
    file mkdir $work_dir
    cd $work_dir

    puts "============================================================"
    puts "Compiling target: $tgt (top: $top_map($tgt), seed=$seed_val)"
    puts "============================================================"

    project_new $tgt -overwrite
    set_global_assignment -name FAMILY "Cyclone V"
    set_global_assignment -name DEVICE 5CSEMA5F31C6
    set_global_assignment -name TOP_LEVEL_ENTITY $top_map($tgt)
    set_global_assignment -name VHDL_INPUT_VERSION VHDL_1993
    set_global_assignment -name SEED $seed_val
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

    report_target_summary $tgt $seed_val $work_dir

    project_close
    cd $repo_root
}

puts "ALL FRONTEND QUARTUS EXPERIMENTS COMPLETED."
