; P7a: Two consecutive identical OUTs (both strobes counted), intervening
; non-OUT WB, idle NOPs, and committed halt holding out_port steady.
.word 16
.word 192
.word 192
.word 192

.org 16
LDM R1, 0x77
LDM R2, 0x1234
OUT R1
OUT R1
ADD R3, R1, R2
INC R3
LDM R4, 0x5555
NOP
NOP
NOP
HLT

.org 192
RTI
