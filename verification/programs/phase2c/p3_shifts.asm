; P3: SHL and SHR at counts 0, 1, 31, 32, 33, 65535 with prior C=0 and C=1
; Includes negative bit pattern 0x80000001 (SHR by 1 -> 0x40000000, C=1).
.word 16
.word 512
.word 512
.word 512

.org 16
; Build R7 = 0x80000001 (negative pattern with bit 31 and bit 0 set)
LDM R7, -32768
SHL R7, 16
IADD R7, R7, 1
OUT R7

; --- SHR 0x80000001 by 1 -> 0x40000000, C=1 ---
MOV R1, R7
SHR R1, 1
OUT R1
JC p3_shr1_c1
OUT R7
p3_shr1_c1:

; --- SHL 0x80000001 by 1 -> 0x00000002, C=1 ---
MOV R1, R7
SHL R1, 1
OUT R1
JC p3_shl1_c1
OUT R7
p3_shl1_c1:

; --- SHR by 0 with prior C=0 -> preserves C=0, result unchanged ---
LDM R0, 0
LDM R2, 1
SUB R2, R0, R2
MOV R1, R7
SHR R1, 0
OUT R1
JC p3_fail

; --- SHR by 0 with prior C=1 -> preserves C=1, result unchanged ---
SETC
MOV R1, R7
SHR R1, 0
OUT R1
JC p3_shr0_c1_ok
JMP p3_fail
p3_shr0_c1_ok:

; --- SHL by 0 with prior C=0 -> preserves C=0 ---
SUB R2, R0, R0
LDM R2, 1
SUB R2, R0, R2
MOV R1, R7
SHL R1, 0
OUT R1
JC p3_fail

; --- SHL by 0 with prior C=1 -> preserves C=1 ---
SETC
MOV R1, R7
SHL R1, 0
OUT R1
JC p3_shl0_c1_ok
JMP p3_fail
p3_shl0_c1_ok:

; --- SHR by 31 on 0x80000001 -> 0x00000001, C=0 (last bit shifted out = bit 30 = 0) ---
SETC
MOV R1, R7
SHR R1, 31
OUT R1
JC p3_fail

; --- SHL by 31 on 0x80000001 -> 0x80000000, C=0, N=1 ---
SETC
MOV R1, R7
SHL R1, 31
OUT R1
JC p3_fail
JN p3_shl31_n1
JMP p3_fail
p3_shl31_n1:

; --- SHR by 31 on 0xC0000000 -> 0x00000001, C=1 (bit 30 = 1!) ---
LDM R6, -16384
SHL R6, 16
MOV R1, R6
SHR R1, 31
OUT R1
JC p3_shr31_c1
JMP p3_fail
p3_shr31_c1:

; --- Oversized counts 32, 33, 65535 with prior C=1 MUST clear Y=0, C=0, Z=1 ---
SETC
MOV R1, R7
SHR R1, 32
OUT R1
JC p3_fail
JZ p3_shr32_z
JMP p3_fail
p3_shr32_z:

SETC
MOV R1, R7
SHL R1, 32
OUT R1
JC p3_fail
JZ p3_shl32_z
JMP p3_fail
p3_shl32_z:

SETC
MOV R1, R7
SHR R1, 33
OUT R1
JC p3_fail
JZ p3_shr33_z
JMP p3_fail
p3_shr33_z:

SETC
MOV R1, R7
SHL R1, 33
OUT R1
JC p3_fail
JZ p3_shl33_z
JMP p3_fail
p3_shl33_z:

SETC
MOV R1, R7
SHR R1, 65535
OUT R1
JC p3_fail
JZ p3_shr65535_z
JMP p3_fail
p3_shr65535_z:

SETC
MOV R1, R7
SHL R1, 65535
OUT R1
JC p3_fail
JZ p3_shl65535_z
JMP p3_fail
p3_shl65535_z:

; Final pass marker OUT = 0x000000AA
LDM R5, 0xAA
OUT R5
HLT

p3_fail:
LDM R5, 0xDEAD
OUT R5
HLT

.org 512
RTI
