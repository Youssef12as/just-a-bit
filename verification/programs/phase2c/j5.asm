; J5: LDD to R0 -> dependent 2-word IADD (load stall, Word 2 replay, stolen port)
.word 16
.word 128
.word 144
.word 144
.org 16
LDM R2,256
LDD R0,0(R2)
IADD R1,R0,1
OUT R1
HLT
.org 128
INC R1
RTI
.org 144
INC R1
RTI
.org 256
.word 42
