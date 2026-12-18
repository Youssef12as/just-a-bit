# TwoOperand.do - TA test case TwoOperand: IN, LDM (zero-extended), IADD, ADD, SUB, AND, SWAP, MOV, CMP, SHL, SHR.
#
# Run from this simulation folder:   do TwoOperand.do
#   with dynamic prediction:          set PRED dynamic; do TwoOperand.do
# Expected: R2=0001001E before the shifts, 800F0000 after SHL 0F, 001E0000 with C=1 after SHL 1; OUT.port 001E0000.
#
# The program is ../cases/TwoOperand.asm (TA syntax, every number hexadecimal).
# Edit that file, or the IN stream below, and run this script again: it
# assembles, compiles and resets from scratch. An edited run is EXPLORATORY
# (shown, not checked); see ta_case.do.

set CASE TwoOperand
# IN.port values, hexadecimal, in the order the IN instructions execute.
if {![info exists CASE_IN]} { set CASE_IN {6 20} }
do ta_case.do
