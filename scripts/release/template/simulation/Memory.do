# Memory.do - TA test case Memory: PUSH, POP, LDM, LDD, STD with offsets.
#
# Run from this simulation folder:   do Memory.do
#   with dynamic prediction:          set PRED dynamic; do Memory.do
# Expected: M[650]=7F5, M[651]=10FE19, M[7F5] 10FE19 then 7F5, SP back to FFF.
#
# The program is ../cases/Memory.asm (TA syntax, every number hexadecimal).
# Edit that file, or the IN stream below, and run this script again: it
# assembles, compiles and resets from scratch. An edited run is EXPLORATORY
# (shown, not checked); see ta_case.do.

set CASE Memory
# IN.port values, hexadecimal, in the order the IN instructions execute.
if {![info exists CASE_IN]} { set CASE_IN {10FE19 21FFFF E5F320 600} }
# Memory words printed after the run (hex addresses).
set CASE_MEM {650 651 7F5 FFE FFF}
do ta_case.do
