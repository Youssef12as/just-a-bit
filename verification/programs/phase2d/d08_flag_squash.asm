; D08 regression (Phase 2D audit): a squashed instruction must not write the
; flags. Found by fault injection: a backend that let a killed EX1 instruction
; write Z/N passed every other program, because each of them rewrote the
; flags before reading them again. Here the flags are read right after the
; squash, and one wrong-path flag writer is followed by a non-flag instruction
; (two identical NOTs would put the flags back and hide the fault).
;
; A  RET: the caller sets Z=1 N=0, the subroutine returns, and the word after
;    its RET is NOT R3 (R3 = 0 gives N=1 Z=0) on the wrong path. The caller
;    then branches on N and on Z.
; B  RTI: the same after a software interrupt handler (RTI restores the
;    flags; the wrong-path NOT after the RTI must not change them either).
; C  Dynamic prediction: JN at site P is taken three times, so the counter
;    predicts taken on the fourth visit, when it is not taken. Its target
;    starts with NOT R3, which reaches EX1 before EX2 corrects the
;    prediction. The fall-through path reads Z right away.
; Each wrong flag would show as OUT 0x0BAD; the ISA model gives the expected
; OUT sequence.

.word 16
.word 384
.word 352
.word 384

.org 16
    LDM R0, 0
    LDM R1, 5
    LDM R2, 5
    LDM R3, 0
    LDM R7, 0x0BAD

; A: RET
    CMP R1, R2          ; Z=1 N=0 C=1
    CALL sub_a
    JN bad              ; N must still be 0
    JZ a_ok             ; Z must still be 1 (taken, clears Z)
    OUT R7
a_ok:
    OUT R1

; B: RTI
    CMP R1, R2          ; Z=1 N=0
    INT 0
    JN bad
    JZ b_ok
    OUT R7
b_ok:
    OUT R2

; C: predicted-taken JN that is not taken on the last visit
    LDM R1, 3
lp:
    CMP R0, R1          ; N=1 while R1 > 0; at R1 = 0: Z=1 N=0
    JN tk
    JZ c_ok             ; fall-through: Z must be 1
    OUT R7
c_ok:
    OUT R1
    HLT

tk:
    NOT R3              ; wrong path on the last visit: N=1 Z=0
    MOV R3, R0          ; no flags; R3 back to 0
    IADD R1, R1, -1
    JMP lp

bad:
    OUT R7
    HLT

sub_a:
    RET
    NOT R3              ; never executed: only on the wrong path after RET
    MOV R4, R0

.org 352
; INT 0 handler
    MOV R5, R1
    RTI
    NOT R3              ; never executed: only on the wrong path after RTI
    MOV R4, R0

.org 384
    RTI
