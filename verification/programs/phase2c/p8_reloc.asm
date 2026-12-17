; P8a: Relocated reset vector M[0] = 0x200 (512)
.word 512
.word 768
.word 768
.word 768

.org 512
LDM R1, 100
LDM R2, 23
ADD R3, R1, R2
OUT R3
HLT

.org 768
RTI
