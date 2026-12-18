; D07 / C3 audit: a hardware interrupt raised while a conditional branch
; issues, with the branch predicted taken in the dynamic build.
; Stimulus: HW_ON_ISSUE_NEXTPC 30E (JZ b1 at 0x30C), HW_ON_ISSUE_NEXTPC 316
; (JZ b2 at 0x314). Each site runs once; its entry 4 is trained to taken
; beforehand by tr at 0x204, so the dynamic build predicts both taken:
;   b1 is taken     -> dynamic hit,  static miss; resume at T (0x400)
;   b2 is not taken -> dynamic miss, static hit;  resume at F (0x316)
; The processor completes the branch, then enters the ISR before the
; branch's architectural successor. The ISR changes Z, N and C (IADD) and
; RTI must restore them: b1's successor needs C = 1 (JC), b2's needs N = 1
; (JN). Expected results: isa_ref with hw_after (0x30C, 1), (0x314, 1).
.org 0
.word main
.word hw_isr
.word bad
.word bad

.org 0x010
main:
    LDM R1, 1
    LDM R2, 1
    LDM R3, 2
    LDM R4, 0
    CALL tr            ; entry 4: 01 -> 10
    CALL tr            ; 10 -> 11
    CALL b1            ; predicted taken, taken; interrupt at its issue
    CALL tr
    CALL tr
    CALL b2            ; predicted taken, not taken; interrupt at its issue
    OUT R4             ; 2 interrupts
    LDM R6, 0x600D
    OUT R6
    HLT

bad:
    LDM R6, 0xBAD
    OUT R6
    HLT

hw_isr:
    IADD R4, R4, 1     ; Z = 0, N = 0, C = 0
    OUT R4
    RTI

.org 0x203
tr:
    CMP R1, R2         ; Z = 1
    JZ tr_ok           ; 0x204, entry 4
    JMP bad
tr_ok:
    RET

.org 0x30B
b1:
    CMP R1, R2         ; Z = 1, C = 1
    JZ b1_t            ; 0x30C, entry 4, F = 0x30E
    JMP bad

.org 0x313
b2:
    CMP R1, R3         ; Z = 0, N = 1, C = 0
    JZ bad             ; 0x314, entry 4, F = 0x316
    JN b2_n            ; 0x316: N restored by RTI
    JMP bad
b2_n:
    LDM R6, 0xB2
    OUT R6
    RET

.org 0x400
b1_t:
    JC b1_c            ; C restored by RTI
    JMP bad
b1_c:
    LDM R6, 0xB1
    OUT R6
    RET
