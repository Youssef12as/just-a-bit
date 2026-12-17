; P3: Complete SHL and SHR edge-case matrix.
; Covers BOTH directions (SHL, SHR) x ALL counts (0, 1, 31, 32, 33, 65535)
; x BOTH initial carry inputs (prior C=0 and prior C=1) = 24 matrix cases,
; plus targeted carry-out/carry-clear bit-pattern checks (0xC0000000, 0x40000000, 0x00000002).
; Immediately after EVERY shift, outputs the 32-bit result (OUT R1) and verifies
; all three flags C, N, Z via JC/JN/JZ BEFORE any later flag-modifying instruction runs.
.word 16
.word 1024
.word 1024
.word 1024

.org 16
; Setup constants:
;   R0 = 0x00000000, R2 = 0x00000001 (CMP R0, R2 cleanly sets prior C=0, N=1, Z=0)
;   R7 = 0x80000001 (both MSB=1 and LSB=1)
;   R6 = 0xC0000000 (bit 30 = 1 for SHR 31 -> C=1)
;   R4 = 0x40000000 (bit 31 = 0, bit 30 = 1 for SHL 1 -> C=0, N=1)
;   R3 = 0x00000002 (bit 1 = 1, bit 0 = 0 for SHR 1 -> C=0 and SHL 31 -> Y=0, C=1, Z=1)
LDM R0, 0
LDM R2, 1
LDM R3, 2
LDM R7, -32768
SHL R7, 16
IADD R7, R7, 1
OUT R7
LDM R6, -16384
SHL R6, 16
LDM R4, 16384
SHL R4, 16

; ============================================================================
; 1. Count = 0 (prior C=0 and prior C=1, both SHL and SHR):
;    Result unchanged (0x80000001), C preserved, N=1, Z=0
; ============================================================================
; SHL 0, prior C=0 -> Y=0x80000001, C=0, N=1, Z=0
CMP R0, R2
MOV R1, R7
SHL R1, 0
OUT R1
JC p3_fail
JN ok_shl0_c0_n
JMP p3_fail
ok_shl0_c0_n:
JZ p3_fail

; SHL 0, prior C=1 -> Y=0x80000001, C=1, N=1, Z=0
CMP R0, R2
SETC
MOV R1, R7
SHL R1, 0
OUT R1
JC ok_shl0_c1_c
JMP p3_fail
ok_shl0_c1_c:
JN ok_shl0_c1_n
JMP p3_fail
ok_shl0_c1_n:
JZ p3_fail

; SHR 0, prior C=0 -> Y=0x80000001, C=0, N=1, Z=0
CMP R0, R2
MOV R1, R7
SHR R1, 0
OUT R1
JC p3_fail
JN ok_shr0_c0_n
JMP p3_fail
ok_shr0_c0_n:
JZ p3_fail

; SHR 0, prior C=1 -> Y=0x80000001, C=1, N=1, Z=0
CMP R0, R2
SETC
MOV R1, R7
SHR R1, 0
OUT R1
JC ok_shr0_c1_c
JMP p3_fail
ok_shr0_c1_c:
JN ok_shr0_c1_n
JMP p3_fail
ok_shr0_c1_n:
JZ p3_fail

; ============================================================================
; 2. Count = 1 (prior C=0 and prior C=1, both SHL and SHR):
; ============================================================================
; SHL 1 on 0x80000001, prior C=0 -> Y=0x00000002, C=1, N=0, Z=0
CMP R0, R2
MOV R1, R7
SHL R1, 1
OUT R1
JC ok_shl1_c0_c
JMP p3_fail
ok_shl1_c0_c:
JN p3_fail
JZ p3_fail

; SHL 1 on 0x40000000, prior C=1 -> Y=0x80000000, C=0 (clears prior C=1!), N=1, Z=0
CMP R0, R2
SETC
MOV R1, R4
SHL R1, 1
OUT R1
JC p3_fail
JN ok_shl1_c1_n
JMP p3_fail
ok_shl1_c1_n:
JZ p3_fail

; SHR 1 on 0x80000001, prior C=0 -> Y=0x40000000, C=1, N=0, Z=0
CMP R0, R2
MOV R1, R7
SHR R1, 1
OUT R1
JC ok_shr1_c0_c
JMP p3_fail
ok_shr1_c0_c:
JN p3_fail
JZ p3_fail

; SHR 1 on 0x00000002, prior C=1 -> Y=0x00000001, C=0 (clears prior C=1!), N=0, Z=0
CMP R0, R2
SETC
MOV R1, R3
SHR R1, 1
OUT R1
JC p3_fail
JN p3_fail
JZ p3_fail

; ============================================================================
; 3. Count = 31 (prior C=0 and prior C=1, both SHL and SHR):
; ============================================================================
; SHL 31 on 0x80000001, prior C=0 -> Y=0x80000000, C=0, N=1, Z=0
CMP R0, R2
MOV R1, R7
SHL R1, 31
OUT R1
JC p3_fail
JN ok_shl31_c0_n
JMP p3_fail
ok_shl31_c0_n:
JZ p3_fail

; SHL 31 on 0x80000001, prior C=1 -> Y=0x80000000, C=0, N=1, Z=0
CMP R0, R2
SETC
MOV R1, R7
SHL R1, 31
OUT R1
JC p3_fail
JN ok_shl31_c1_n
JMP p3_fail
ok_shl31_c1_n:
JZ p3_fail

; SHL 31 on 0x00000002, prior C=0 -> Y=0x00000000, C=1 (bit 1 shifted out!), N=0, Z=1
CMP R0, R2
MOV R1, R3
SHL R1, 31
OUT R1
JC ok_shl31_b1_c
JMP p3_fail
ok_shl31_b1_c:
JN p3_fail
JZ ok_shl31_b1_z
JMP p3_fail
ok_shl31_b1_z:

; SHR 31 on 0x80000001, prior C=0 -> Y=0x00000001, C=0, N=0, Z=0
CMP R0, R2
MOV R1, R7
SHR R1, 31
OUT R1
JC p3_fail
JN p3_fail
JZ p3_fail

; SHR 31 on 0x80000001, prior C=1 -> Y=0x00000001, C=0, N=0, Z=0
CMP R0, R2
SETC
MOV R1, R7
SHR R1, 31
OUT R1
JC p3_fail
JN p3_fail
JZ p3_fail

; SHR 31 on 0xC0000000, prior C=0 -> Y=0x00000001, C=1 (bit 30 shifted out!), N=0, Z=0
CMP R0, R2
MOV R1, R6
SHR R1, 31
OUT R1
JC ok_shr31_b30_c
JMP p3_fail
ok_shr31_b30_c:
JN p3_fail
JZ p3_fail

; ============================================================================
; 4. Count = 32 (prior C=0 and prior C=1, both SHL and SHR):
;    Oversized count >= 32 -> Y=0x00000000, C=0, N=0, Z=1
; ============================================================================
; SHL 32, prior C=0 -> Y=0, C=0, N=0, Z=1
CMP R0, R2
MOV R1, R7
SHL R1, 32
OUT R1
JC p3_fail
JN p3_fail
JZ ok_shl32_c0_z
JMP p3_fail
ok_shl32_c0_z:

; SHL 32, prior C=1 -> Y=0, C=0, N=0, Z=1
CMP R0, R2
SETC
MOV R1, R7
SHL R1, 32
OUT R1
JC p3_fail
JN p3_fail
JZ ok_shl32_c1_z
JMP p3_fail
ok_shl32_c1_z:

; SHR 32, prior C=0 -> Y=0, C=0, N=0, Z=1
CMP R0, R2
MOV R1, R7
SHR R1, 32
OUT R1
JC p3_fail
JN p3_fail
JZ ok_shr32_c0_z
JMP p3_fail
ok_shr32_c0_z:

; SHR 32, prior C=1 -> Y=0, C=0, N=0, Z=1
CMP R0, R2
SETC
MOV R1, R7
SHR R1, 32
OUT R1
JC p3_fail
JN p3_fail
JZ ok_shr32_c1_z
JMP p3_fail
ok_shr32_c1_z:

; ============================================================================
; 5. Count = 33 (prior C=0 and prior C=1, both SHL and SHR):
; ============================================================================
; SHL 33, prior C=0 -> Y=0, C=0, N=0, Z=1
CMP R0, R2
MOV R1, R7
SHL R1, 33
OUT R1
JC p3_fail
JN p3_fail
JZ ok_shl33_c0_z
JMP p3_fail
ok_shl33_c0_z:

; SHL 33, prior C=1 -> Y=0, C=0, N=0, Z=1
CMP R0, R2
SETC
MOV R1, R7
SHL R1, 33
OUT R1
JC p3_fail
JN p3_fail
JZ ok_shl33_c1_z
JMP p3_fail
ok_shl33_c1_z:

; SHR 33, prior C=0 -> Y=0, C=0, N=0, Z=1
CMP R0, R2
MOV R1, R7
SHR R1, 33
OUT R1
JC p3_fail
JN p3_fail
JZ ok_shr33_c0_z
JMP p3_fail
ok_shr33_c0_z:

; SHR 33, prior C=1 -> Y=0, C=0, N=0, Z=1
CMP R0, R2
SETC
MOV R1, R7
SHR R1, 33
OUT R1
JC p3_fail
JN p3_fail
JZ ok_shr33_c1_z
JMP p3_fail
ok_shr33_c1_z:

; ============================================================================
; 6. Count = 65535 (0xFFFF, prior C=0 and prior C=1, both SHL and SHR):
; ============================================================================
; SHL 65535, prior C=0 -> Y=0, C=0, N=0, Z=1
CMP R0, R2
MOV R1, R7
SHL R1, 65535
OUT R1
JC p3_fail
JN p3_fail
JZ ok_shl65535_c0_z
JMP p3_fail
ok_shl65535_c0_z:

; SHL 65535, prior C=1 -> Y=0, C=0, N=0, Z=1
CMP R0, R2
SETC
MOV R1, R7
SHL R1, 65535
OUT R1
JC p3_fail
JN p3_fail
JZ ok_shl65535_c1_z
JMP p3_fail
ok_shl65535_c1_z:

; SHR 65535, prior C=0 -> Y=0, C=0, N=0, Z=1
CMP R0, R2
MOV R1, R7
SHR R1, 65535
OUT R1
JC p3_fail
JN p3_fail
JZ ok_shr65535_c0_z
JMP p3_fail
ok_shr65535_c0_z:

; SHR 65535, prior C=1 -> Y=0, C=0, N=0, Z=1
CMP R0, R2
SETC
MOV R1, R7
SHR R1, 65535
OUT R1
JC p3_fail
JN p3_fail
JZ ok_shr65535_c1_z
JMP p3_fail
ok_shr65535_c1_z:

; Final pass marker OUT = 0x000000AA
LDM R5, 0xAA
OUT R5
HLT

p3_fail:
LDM R5, 0xDEAD
OUT R5
HLT

.org 1024
RTI
