; P7b: Warm reset during a live MEM store (store #3) and pending read, rebooting
; through M[0] without reloading RAM. Prior committed stores (#1, #2) survive;
; reset-edge store (#3 to M[0x308]) is cancelled, leaving sentinel 0x55AA55AA.
; Stimulus: RST_ON_MEM_WR 3 2
.word 16
.word 256
.word 256
.word 256

.org 16
LDM R7, 768
LDD R0, 0(R7)
IADD R0, R0, 0
JZ first_boot
JMP after_warm_rst

first_boot:
LDM R1, 1
LDM R2, 0x1001
LDM R3, 0x7BAD
OUT R2
; Store #1 (commits): boot flag M[0x300] <- 1
STD R1, 0(R7)
; Store #2 (commits): committed data M[0x301] <- 0x00001001
STD R2, 1(R7)
; Store #3 (cancelled on MEM write edge by warm reset!): M[0x302] <- 0x7BAD
STD R3, 2(R7)
LDD R4, 2(R7)
HLT

after_warm_rst:
LDD R5, 1(R7)
LDD R6, 2(R7)
OUT R5
OUT R6
HLT

.org 256
RTI

.org 768
.word 0x00000000
.word 0x00000000
.word 0x55AA55AA
