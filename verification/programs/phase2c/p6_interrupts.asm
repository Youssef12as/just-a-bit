; P6: Both SW INT indices (0->M[2], 1->M[3]), HW during ISR + plain RET inside
; ISR (must not restore flags or end ISR), HW during SWAP step 0, HW during
; redirect. No nested SW INT (excluded under A04).
; Stimulus: HW_IN_ISR_DELAY 2, HW_ON_SWAP_STEP0, HW_ON_REDIRECT
.word 16
.word 512
.word 576
.word 640

.org 16
LDM R1, 0
LDM R2, 10
LDM R3, 20

; 1. INT 0 with C=1; HW pulses inside ISR and waits for RTI; plain RET inside ISR
SETC
INT 0
JC p6_c1_ok
JMP p6_fail

p6_c1_ok:
; 2. INT 1 (distinct vector M[3])
INT 1

; 3. HWINT during SWAP step 0 -> finishes both steps (R2=20, R3=10), then enters M[1]
SWAP R2, R3

; 4. HWINT during taken JMP redirect -> saves p6_after_jmp, runs M[1], resumes at p6_after_jmp
JMP p6_after_jmp
LDM R1, 0xBAD
HLT

p6_after_jmp:
OUT R1
OUT R2
OUT R3
HLT

p6_fail:
LDM R1, 0xDEAD
OUT R1
HLT

; Subroutine called inside INT 0 ISR: clears C, returns with plain RET (NOT RTI!)
p6_sub:
LDM R0, 0
INC R0
RET

; M[1] = 0x200 (512): HW ISR -> R1 += 1000, clobbers C=0, RTI restores C
.org 512
IADD R1, R1, 1000
LDM R0, 0
INC R0
RTI

; M[2] = 0x240 (576): SW INT 0 ISR -> calls p6_sub (plain RET), verifies C=0 (RET did not restore C), R1 += 100, RTI
.org 576
CALL p6_sub
JC p6_isr_bad
IADD R1, R1, 100
RTI
p6_isr_bad:
LDM R1, 0xBAD5
OUT R1
RTI

; M[3] = 0x280 (640): SW INT 1 ISR -> R1 += 200, RTI
.org 640
IADD R1, R1, 200
RTI
