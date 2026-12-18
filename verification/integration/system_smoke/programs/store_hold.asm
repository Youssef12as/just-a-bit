; Full 32-bit store data, a base with nonzero upper bits, and OUT hold.
.word 16
.word 128
.word 144
.word 144
.org 16
IN R6
OUT R6
LDM R1,0x1234
SHL R1,16
IADD R1,R1,0x5678   ; R1 = 12345678
LDM R2,0xB100       ; R2 = 0000B100 (LDM zero-extends), address bits are 100
STD R1,4(R2)        ; M[104] = 12345678
NOT R1
STD R1,-1(R2)       ; M[0FF] = EDCBA987
LDD R3,4(R2)
LDD R4,-1(R2)
OUT R3
OUT R3              ; equal value, second strobe
OUT R4
MOV R5,R2           ; later WB traffic must not reach the port
INC R5
HLT
.org 128
INC R1
RTI
.org 144
INC R1
RTI
