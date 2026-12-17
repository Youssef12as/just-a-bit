; J1: Store, reload, IADD to zero, taken JZ over wrong-path OUT, single OUT=0
.word 16
.word 128
.word 144
.word 144
.org 16
LDM R2,256
LDM R5,42
STD R5,4(R2)
LDD R3,4(R2)
IADD R4,R3,-42
JZ good
OUT R5
good: OUT R4
HLT
.org 128
INC R1
RTI
.org 144
INC R1
RTI
.org 256
.word 42
