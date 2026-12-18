# OneOperand.do - TA test case OneOperand: NOT, INC, IN, SETC, LDM, SUB, OUT; registers read before written are 0 after reset.
#
# Run from this simulation folder:   do OneOperand.do
#   with dynamic prediction:          set PRED dynamic; do OneOperand.do
# Expected: OUT.port 0000000F then FFFFFFEA; first NOT: R1=FFFFFFFF N=1, first INC: R1=0 Z=1 C=1.
#
# The program is ../cases/OneOperand.asm (TA syntax, every number hexadecimal).
# Edit that file, or the IN stream below, and run this script again: it
# assembles, compiles and resets from scratch. An edited run is EXPLORATORY
# (shown, not checked); see ta_case.do.

set CASE OneOperand
# IN.port values, hexadecimal, in the order the IN instructions execute.
if {![info exists CASE_IN]} { set CASE_IN {E 10} }
do ta_case.do
