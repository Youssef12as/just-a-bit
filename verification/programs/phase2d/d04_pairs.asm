; D04: all four (prediction, outcome) pairs on JZ, JN and JC, and the flags
; each branch leaves behind.
; Each site is visited T,T,N,N,N; the dynamic predictor then sees
; (0,1) (1,1) (1,0) (1,0) (0,0). A CMP right before each branch produces the
; tested flag. After a visit, check prints Z, N and C (0x1z, 0x2n, 0x4c)
; using only instructions that leave the flags alone, so it shows that
; - a taken branch clears the flag it tested (also on a predicted hit),
; - a flag written at the taken target survives (SETC at z_t; the CMP at
;   n_t writes N again right after the JN cleared it, so N reads 1),
; - a not-taken branch changes no flag.
; check uses entries 0, 2 and 4; the sites use 1, 3, 6 and the twin 5 and 7.
; Last part: a branch right behind a branch, in all outcome combinations.
.org 0
.word main

.org 0x010
main:
    ; ---- JZ site ----
    LDM R1, 7
    LDM R2, 7
    CALL site_z        ; T
    CALL check
    CALL site_z        ; T
    CALL check
    LDM R2, 8
    CALL site_z        ; N
    CALL check
    CALL site_z        ; N
    CALL site_z        ; N
    CALL check
    ; ---- JN site ----
    LDM R1, 1
    LDM R2, 9          ; negative: taken
    CALL site_n
    CALL check
    CALL site_n
    CALL check
    LDM R2, 0          ; positive: not taken
    CALL site_n
    CALL check
    CALL site_n
    CALL site_n
    ; ---- JC site ----
    LDM R1, 9
    LDM R2, 1          ; 9 >= 1: C = 1, taken
    CALL site_c
    CALL check
    CALL site_c
    LDM R1, 0          ; 0 < 1: C = 0, not taken
    CALL site_c
    CALL check
    CALL site_c
    CALL site_c
    CALL check
    ; ---- branch right behind a branch ----
    LDM R1, 4
    LDM R2, 4
    CALL twin          ; Z = 1, N = 0: first taken
    LDM R2, 5
    CALL twin          ; Z = 0, N = 1: second taken
    CALL twin
    LDM R2, 3
    CALL twin          ; Z = 0, N = 0: neither
    LDM R2, 4
    CALL twin
    LDM R6, 0x600D
    OUT R6
    HLT

.org 0x300
check:
    JZ ck_z1           ; entry 0
    LDM R7, 0x10
    OUT R7
    JMP ck_n
ck_z1:
    LDM R7, 0x11
    OUT R7
ck_n:
    JN ck_n1           ; 0x30A, entry 2
    LDM R7, 0x20
    OUT R7
    JMP ck_c
ck_n1:
    LDM R7, 0x21
    OUT R7
ck_c:
    JC ck_c1           ; 0x314, entry 4
    LDM R7, 0x40
    OUT R7
    RET
ck_c1:
    LDM R7, 0x41
    OUT R7
    RET

.org 0x0A0
site_z:
    CMP R1, R2
    JZ z_t             ; 0x0A1, entry 1
    LDM R6, 0xA0
    OUT R6
    RET
.org 0x400
z_t:
    SETC               ; immediate flag writer at the target, other bit
    LDM R6, 0xA1
    OUT R6
    RET

.org 0x0C2
site_n:
    CMP R1, R2
    JN n_t             ; 0x0C3, entry 3
    LDM R6, 0xC0
    OUT R6
    RET
.org 0x410
n_t:
    CMP R1, R2         ; immediate flag writer at the target, same bit
    LDM R6, 0xC1
    OUT R6
    RET

.org 0x0E5
site_c:
    CMP R1, R2
    JC c_t             ; 0x0E6, entry 6
    LDM R6, 0xE0
    OUT R6
    RET
.org 0x420
c_t:
    LDM R6, 0xE1
    OUT R6
    RET

.org 0x0F4
twin:
    CMP R1, R2
    JZ tw_z            ; 0x0F5, entry 5
    JN tw_n            ; 0x0F7, entry 7: issues while the JZ resolves
    LDM R6, 0xF0
    OUT R6
    RET
.org 0x430
tw_z:
    LDM R6, 0xF1
    OUT R6
    RET
.org 0x440
tw_n:
    LDM R6, 0xF2
    OUT R6
    RET
