; D07: only JZ, JN and JC train the table.
; Entry 3 is set to 10 by the conditional sites s_t (taken) and s_n (not
; taken), both with entry 3. Then JMP, CALL, RET, INT 0, RTI and opcode 1B run
; from addresses with entry 3 too; after each one s_t and s_n run again and
; must be predicted taken: the entry is 10 before s_t, 11 after it, 10 after
; s_n. One training step by any of the others would show as a different
; prediction, and the dynamic bench also compares the whole table with the
; BP events after every edge. Hardware interrupts and reset are covered by
; P6, J4 and P7 in the dynamic build.
.org 0
.word main
.word bad_isr          ; no hardware interrupt is raised
.word isr0             ; INT 0
.word bad_isr

.org 0x010
main:
    LDM R1, 1
    LDM R2, 2
    CALL s_t           ; 01 -> 10
    CALL s_t           ; 10 -> 11
    CALL s_n           ; 11 -> 10
    JMP 0x043

.org 0x043
    JMP step2          ; JMP at entry 3

.org 0x100
step2:
    CALL s_t
    CALL s_n
    JMP 0x053

.org 0x053
    CALL sub_r         ; CALL at entry 3
    JMP step3

.org 0x120
step3:
    CALL s_t
    CALL s_n
    JMP 0x063

.org 0x063
    INT 0              ; INT at entry 3; isr0 is an RTI at entry 3
    JMP step4

.org 0x140
step4:
    CALL s_t
    CALL s_n
    JMP 0x073

.org 0x073
    .word 0xD8000000   ; opcode 1B (reserved, a NOP) at entry 3
    JMP step5

.org 0x160
step5:
    CALL s_t
    CALL s_n
    LDM R6, 0x600D
    OUT R6
    HLT

.org 0x082
s_t:
    CMP R1, R1         ; Z = 1
    JZ s_ok            ; 0x083, entry 3
    LDM R6, 0xBAD
    OUT R6
    HLT
s_ok:
    LDM R6, 0x5
    OUT R6
    RET

.org 0x0A2
s_n:
    CMP R1, R2         ; Z = 0
    JZ s_bad           ; 0x0A3, entry 3
    LDM R6, 0x6
    OUT R6
    RET

.org 0x20B
sub_r:
    RET                ; RET at entry 3

.org 0x23B
isr0:
    RTI                ; RTI at entry 3

.org 0x300
s_bad:
    LDM R6, 0xBAD
    OUT R6
    HLT
bad_isr:
    LDM R6, 0xBAD1
    OUT R6
    RTI
