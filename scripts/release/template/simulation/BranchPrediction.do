# BranchPrediction.do - TA test case BranchPrediction: JZ loops for the branch predictor (19 conditional branches).
#
# Run from this simulation folder:   do BranchPrediction.do
#   with dynamic prediction:          set PRED dynamic; do BranchPrediction.do
# Expected: OUT.port 4 8 10 20 40 80 100 200 400 800 6 C 18 30 60 C0 180 300 301.
#
# The program is ../cases/BranchPrediction.asm (TA syntax, every number hexadecimal).
# Edit that file, or the IN stream below, and run this script again: it
# assembles, compiles and resets from scratch. An edited run is EXPLORATORY
# (shown, not checked); see ta_case.do.

set CASE BranchPrediction
# IN.port values, hexadecimal, in the order the IN instructions execute.
if {![info exists CASE_IN]} { set CASE_IN {} }
do ta_case.do
