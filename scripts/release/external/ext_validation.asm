; ext_validation.asm - release validation program. It is NOT shipped in either
; package: the validator assembles and runs it with a package's own assembler
; and run.do, as a professor-provided program would be.
;
; Stimulus (ext_validation.stim): IN.port = 0x30 from cycle 0, and INTR.IN
; raised while the two-word LDM at 0x0C0 issues (its next PC is 0x0C2).
; Hand-derived results are in ext_validation.expect.

.org 0
.word main          ; M[0] reset vector
.word hw_isr        ; M[1] hardware interrupt vector
.word isr0          ; M[2] INT 0 vector (unused)
.word isr1          ; M[3] INT 1 vector

.org 0x040
main:
    LDM   R3, 0x33          ; give R3 a value before gcd pushes it
    IN    R7                ; R7 = 0x30 = 48
    LDM   R1, 18
    MOV   R2, R7
    CALL  gcd               ; R1 = R2 = gcd(18, 48) = 6
    OUT   R1                ; OUT #1 = 0x00000006

    ; Fibonacci: ten steps from (0, 1) leave F(10) = 55 in R3
    LDM   R3, 0
    LDM   R4, 1
    LDM   R5, 10
fib:
    ADD   R6, R3, R4
    MOV   R3, R4
    MOV   R4, R6
    IADD  R5, R5, -1
    JZ    fib_done
    JMP   fib
fib_done:
    OUT   R3                ; OUT #2 = 0x00000037 (R4 = 89 = 0x59)

    ; Sum a four-word table, store the sum after it and load it back
    LDM   R1, table
    LDM   R2, 0
    LDM   R5, 4
sum_loop:
    LDD   R6, 0(R1)
    ADD   R2, R2, R6
    INC   R1
    IADD  R5, R5, -1
    JZ    sum_done
    JMP   sum_loop
sum_done:
    STD   R2, 0(R1)         ; M[0x104] = 0xAA
    LDD   R0, 0(R1)         ; R0 = 0xAA, a load right after the store
    OUT   R0                ; OUT #3 = 0x000000AA

    ; Shifts, NOT, AND and SWAP
    SHL   R2, 4             ; 0xAA0
    SHR   R2, 2             ; 0x2A8
    NOT   R4                ; ~0x59 = 0xFFFFFFA6
    AND   R6, R4, R2        ; 0xFFFFFFA6 AND 0x2A8 = 0x2A0
    SWAP  R6, R2            ; R6 = 0x2A8, R2 = 0x2A0
    OUT   R2                ; OUT #4 = 0x000002A0
    OUT   R6                ; OUT #5 = 0x000002A8

    ; Software interrupt: isr1 clears C, RTI must bring C = 1 back
    SETC
    INT   1                 ; OUT #6 = 0x00000123 inside isr1
    OUT   R5                ; OUT #7 = 0x00000123
    JC    part2             ; taken only if RTI restored C
    LDM   R5, 0xBAD
    OUT   R5                ; must never appear
    HLT

isr0:
    RTI

isr1:
    LDM   R5, 0
    IADD  R5, R5, 0x123     ; R5 = 0x123, C = 0
    OUT   R5
    RTI

; gcd: R1 = R2 = gcd(R1, R2) by repeated subtraction. CMP sets C = 1 when
; there is no borrow, so after JZ has removed equality, JC means R1 > R2.
gcd:
    PUSH  R3
gcd_loop:
    CMP   R1, R2
    JZ    gcd_done
    JC    gcd_a_big
    SUB   R2, R2, R1        ; R1 < R2
    JMP   gcd_loop
gcd_a_big:
    SUB   R1, R1, R2        ; R1 > R2
    JMP   gcd_loop
gcd_done:
    POP   R3
    RET

hw_isr:
    PUSH  R1
    LDM   R1, 0x0ACE
    STD   R1, 0x652(R1)     ; address (0xACE + 0x652) mod 4096 = 0x120
    POP   R1                ; R1 = 0x104 again
    RTI

.org 0x0C0
part2:
    LDM   R3, 0x77          ; the hardware interrupt is taken after this
    LDM   R4, 0
    LDD   R4, 0x120(R4)     ; R4 = 0xACE, written by hw_isr
    OUT   R4                ; OUT #8 = 0x00000ACE
    HLT

.org 0x100
table:
    .word 0x11
    .word 0x22
    .word 0x33
    .word 0x44
