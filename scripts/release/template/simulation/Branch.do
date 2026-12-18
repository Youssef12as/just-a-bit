# Branch.do - TA test case Branch: JMP, JZ taken/not taken, INT 0/1, RTI, CALL, RET, flag forwarding.
#
# Run from this simulation folder:   do Branch.do
#   with dynamic prediction:          set PRED dynamic; do Branch.do
# Expected: OUT.port FFFF (INT 0) then 80 (INT 1); R6=401, R7=FFFF.
#
# The program is ../cases/Branch.asm (TA syntax, every number hexadecimal).
# Edit that file, or the IN stream below, and run this script again: it
# assembles, compiles and resets from scratch. An edited run is EXPLORATORY
# (shown, not checked); see ta_case.do.

set CASE Branch
# IN.port values, hexadecimal, in the order the IN instructions execute.
if {![info exists CASE_IN]} { set CASE_IN {30 50 100 300 FFFF FFFF 400} }
# Memory words printed after the run (hex addresses).
set CASE_MEM {FFE FFF}
do ta_case.do
