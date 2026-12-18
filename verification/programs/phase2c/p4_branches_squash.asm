; P4: JZ/JN/JC taken & untaken, JMP, CALL/RET, wrong-path flags/HLT/INT/STD
; squashed, older STD preserved on taken branch, branch clears only its own
; flag, and untaken branch followed by flag writer.
; LDM zero-extends: -1 and -5 are loaded from data words at 0F0/0F1 (LDD with
; a base register that is still 0 after reset; no flag change, like LDM).
.word 16
.word 512
.word 528
.word 528

.org 16
LDM R7, 768
LDM R1, 0x55
LDM R2, 0xEE

; 1. Older STD immediately before taken JMP + wrong-path SETC & STD & HLT!
;    Older STD M[0x300] <- 0x55 MUST survive; younger SETC/STD/HLT MUST die!
STD R1, 0(R7)
JMP p4_after_jmp
SETC
STD R2, 4(R7)
HLT

p4_after_jmp:
; C MUST still be 0 because wrong-path SETC was killed!
JC p4_fail

; 2. Branch clears ONLY its consumed flag: set Z=1 AND C=1, take JZ -> C=1 survives!
LDD R3, 0xF0(R3)    ; R3 = FFFFFFFF
INC R3
JZ p4_jz_kept_c
JMP p4_fail

p4_jz_kept_c:
; Now Z=0, C=1 -> JC MUST take! Wrong-path INT 0 MUST die!
JC p4_jc_ok
INT 0
HLT

p4_jc_ok:
; 3. Untaken branch followed immediately by flag writer (SETC MUST survive!)
JZ p4_fail
SETC
JC p4_untaken_ok
JMP p4_fail

p4_untaken_ok:
; 4. JN taken & untaken + CALL/RET
LDD R4, 0xF1(R4)    ; R4 = FFFFFFFB
IADD R4, R4, 0
JN p4_jn_taken
JMP p4_fail

p4_jn_taken:
; JN cleared N -> next JN must NOT take
JN p4_fail
CALL p4_sub
OUT R1
HLT

p4_sub:
IADD R1, R1, 1
RET
HLT
STD R2, 8(R7)

p4_fail:
LDM R1, 0xBAD
OUT R1
HLT

.org 512
LDM R1, 0xBAD1
OUT R1
RTI

.org 528
LDM R1, 0xBAD2
OUT R1
RTI
.org 240
.word 0xFFFFFFFF
.word 0xFFFFFFFB
