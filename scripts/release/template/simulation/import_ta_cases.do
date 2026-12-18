# import_ta_cases.do - copy the five TA test-case sources into ../cases.
#
#   do import_ta_cases.do {C:/path/to/TestCases}
#
# The folder must hold OneOperand.asm, TwoOperand.asm, Memory.asm, Branch.asm
# and BranchPrediction.asm. They are copied unchanged. Each copy is compared
# with the SHA-256 of the original TA file recorded in ../cases/<Case>.sha256
# (line endings ignored): a different file is still copied, and its runs are
# EXPLORATORY instead of VERIFIED.

set _imp_rc [catch {
    if {$argc < 1} { error "usage: do import_ta_cases.do {C:/path/to/TestCases}" }
    set _imp_src [file normalize $1]
    if {![file isdir $_imp_src]} { error "not a folder: $_imp_src" }
    if {![file isdir [file join .. cases]]} { error "start from the package's simulation folder" }
    set _py ""
    if {[info exists PYTHON]} { set _py $PYTHON } else {
        foreach _c {python python3 py} { if {[auto_execok $_c] ne ""} { set _py $_c; break } }
    }
    set _imp_missing {}
    foreach _c {OneOperand TwoOperand Memory Branch BranchPrediction} {
        set _f [file join $_imp_src $_c.asm]
        if {![file isfile $_f]} { lappend _imp_missing $_c.asm; continue }
        file copy -force $_f [file join .. cases $_c.asm]
        set _state "copied"
        if {$_py ne ""} {
            set _h [string trim [exec $_py -c \
                "import hashlib,sys; print(hashlib.sha256(open(sys.argv\[1\],'rb').read().replace(b'\\r\\n',b'\\n')).hexdigest())" $_f]]
            set _fh [open [file join .. cases $_c.sha256] r]; set _want [lindex [read $_fh] 0]; close $_fh
            set _state [expr {$_h eq $_want ? "copied, identical to the verified original" : "copied, DIFFERENT from the verified original: runs will be EXPLORATORY"}]
        }
        puts "IMPORT: $_c.asm $_state"
    }
    if {[llength $_imp_missing]} { error "not found in $_imp_src: [join $_imp_missing {, }]" }
    puts "IMPORT: done. Run a case with: do OneOperand.do"
} _imp_err]
if {$_imp_rc != 0} {
    puts "IMPORT: FAIL - $_imp_err"
    if {[batch_mode]} { quit -force -code 1 }
    error $_imp_err
} elseif {[batch_mode]} { quit -force -code 0 }
