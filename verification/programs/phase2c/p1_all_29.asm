; P1: Exercises all 29 legal ISA instructions through an assembled machine image
; Checks an observable effect for every instruction including NOP.
; Stimulus: IN_CYC 0 0000002A
.word 16
.word 192
.word 208
.word 224

.org 16
LDM R1, 10
LDM R2, 20
LDM R7, 768
NOP
IN R0
MOV R3, R0
ADD R4, R1, R2
SUB R5, R2, R1
AND R6, R4, R2
NOT R6
INC R6
IADD R6, R6, 20
SETC
SHL R1, 2
SHR R1, 1
CMP R1, R2
JZ p1_jz_ok
OUT R1
p1_jz_ok:
IADD R6, R6, -1
JN p1_jn_ok
OUT R1
p1_jn_ok:
SETC
JC p1_jc_ok
OUT R1
p1_jc_ok:
JMP p1_jmp_ok
OUT R1
p1_jmp_ok:
SWAP R1, R3
STD R1, 4(R7)
LDD R5, 4(R7)
PUSH R5
POP R6
CALL p1_sub
INT 0
OUT R6
OUT R1
OUT R3
OUT R4
OUT R5
HLT

p1_sub:
INC R6
RET

.org 192
INC R6
RTI

.org 208
IADD R6, R6, 10
RTI

.org 224
IADD R6, R6, 20
RTI
