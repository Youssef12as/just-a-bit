; P2: IN, MOV, NOT, AND, INC overflow, ADD/SUB wrap, CMP (<, =, >) without
; modifying destination register, negative constants and negative IADD.
; LDM zero-extends, so the negative constants are loaded from data words
; (LDD from 0F0/0F1 with a base register that is still 0 after reset):
; two words and no flag change, like the LDM they replace.
; Stimulus: IN_CYC 0 12345678
.word 16
.word 192
.word 208
.word 208

.org 16
IN R1
OUT R1
LDD R2, 0xF0(R2)    ; R2 = FFFFFFFF
LDD R3, 0xF1(R3)    ; R3 = FFFF8000
MOV R4, R2
NOT R4
AND R5, R1, R3
OUT R2
OUT R3
OUT R4
OUT R5

; INC overflow: 0xFFFFFFFF + 1 = 0, Z=1, C=1
INC R2
OUT R2
JC p2_inc_c
OUT R3
p2_inc_c:
JZ p2_inc_z
OUT R3
p2_inc_z:

; ADD wrap: 0xFFFF8000 + 0xFFFF8000 = 0xFFFF0000, C=1, N=1
ADD R4, R3, R3
OUT R4
JC p2_add_c
OUT R3
p2_add_c:
JN p2_add_n
OUT R3
p2_add_n:

; SUB wrap: 0 - 1 = 0xFFFFFFFF, C=0 (unsigned borrow), N=1
LDM R0, 0
LDM R6, 1
SUB R4, R0, R6
OUT R4
JC p2_sub_bad
JN p2_sub_n
p2_sub_bad:
OUT R3
p2_sub_n:

; CMP 3-5 (C=0, N=1, Z=0), 5-5 (C=1, N=0, Z=1), 5-3 (C=1, N=0, Z=0)
; Verify R6 (sentinel=0x1234) is never modified by CMP
LDM R0, 3
LDM R5, 5
LDM R6, 0x1234

CMP R0, R5
JC p2_cmp_bad
JZ p2_cmp_bad
JN p2_cmp1_ok
p2_cmp_bad:
OUT R3
p2_cmp1_ok:

CMP R5, R5
JN p2_cmp_bad
JC p2_cmp2_c
OUT R3
p2_cmp2_c:
JZ p2_cmp2_ok
OUT R3
p2_cmp2_ok:

CMP R5, R0
JZ p2_cmp_bad
JN p2_cmp_bad
JC p2_cmp3_ok
OUT R3
p2_cmp3_ok:

; Verify R6 unchanged + negative IADD
OUT R6
IADD R6, R6, -0x1234
OUT R6
HLT

.org 192
RTI
.org 208
RTI
.org 240
.word 0xFFFFFFFF
.word 0xFFFF8000
