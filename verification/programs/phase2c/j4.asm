; J4: HWINT on SETC issue edge (next_pc=0x013) + INT 0 + RTI CCR restore + JC
.word 16
.word 128
.word 144
.word 144
.org 16
LDM R1,7
SETC
INT 0
JC good
OUT R1
good: OUT R1
HLT
.org 128
INC R1
RTI
.org 144
INC R1
RTI
.org 256
.word 42
