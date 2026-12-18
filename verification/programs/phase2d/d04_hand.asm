; D04 hand checks, docs/phases/02D/verification.md "Hand checks".
; Site P: JZ at 0x120, T = 0x240, F = 0x122. Visit 1 taken: predicted
; sequential (01), corrected to 240, entry becomes 10. Visit 2 not taken:
; dynamic predicts 240, recovers to 122, entry becomes 01.
; Site Q: JN at 0x133 (entry 3), visits T,T,T,N: entry 10,11,11,10; dynamic
; misses twice, static three times. Two more visits N,T: entry 01 then
; predicted sequential, which tells 10 from 11 after the fourth visit.
; Each visit re-establishes the tested flag with a CMP just before the branch,
; and CALL/RET keep the visits apart (no overlapping lookup).
.org 0
.word main

.org 0x010
main:
    LDM R1, 5
    LDM R2, 5
    CALL site_p        ; Z = 1: taken
    LDM R2, 6
    CALL site_p        ; Z = 0: not taken
    LDM R1, 1
    LDM R2, 2          ; 1 - 2 < 0: N = 1, taken
    CALL site_q
    CALL site_q
    CALL site_q
    LDM R2, 1          ; 1 - 1 = 0: N = 0, not taken
    CALL site_q
    CALL site_q
    LDM R2, 2
    CALL site_q
    LDM R6, 0x600D
    OUT R6
    HLT

.org 0x11F
site_p:
    CMP R1, R2         ; 0x11F
    JZ p_target        ; P = 0x120, Word 2 = 0x121
    LDM R6, 0x122      ; F = 0x122
    OUT R6
    RET

.org 0x240
p_target:
    LDM R6, 0x240
    OUT R6
    RET

.org 0x132
site_q:
    CMP R1, R2         ; 0x132
    JN q_target        ; Q = 0x133
    LDM R6, 0x135
    OUT R6
    RET

.org 0x260
q_target:
    LDM R6, 0x260
    OUT R6
    RET
