; J2: ADD-SWAP-ADD forwarding and step-1 masking (OUT 3, 12, 15; 0 RAM writes)
.word 16
.word 128
.word 144
.word 144
.org 16
LDM R1,7
LDM R2,3
LDM R3,5
ADD R1,R1,R3
SWAP R1,R2
ADD R5,R1,R2
OUT R1
OUT R2
OUT R5
HLT
.org 128
INC R1
RTI
.org 144
INC R1
RTI
.org 256
.word 42
