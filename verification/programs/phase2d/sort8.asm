; Release demo program (independent of the Phase 2C suite): bubble-sort eight
; signed words in RAM, print them in order, then print their sum and halt.
; Data-dependent branches give the predictor real work: the inner-loop exit
; is mostly not taken, the swap test goes both ways.
; Expected OUT: FFFFFF85, FFFFFFFF, 00000000, 00000003, 00000011, 0000002A,
;               00000064, 00007FFF, then the sum 00008025.
.org 0
.word main

.org 0x010
main:
    LDM R7, data           ; R7 = base of the array
    LDM R6, 7              ; R6 = passes left
outer:
    LDM R5, 0              ; R5 = index i
    MOV R4, R7             ; R4 = &a[i]
inner:
    LDD R1, 0(R4)
    LDD R2, 1(R4)
    CMP R2, R1             ; a[i+1] - a[i]
    JN do_swap             ; swap when a[i+1] < a[i]
next:
    INC R4
    INC R5
    CMP R5, R6
    JN inner               ; loop while i < passes left
    IADD R6, R6, -1
    JZ print
    JMP outer
do_swap:
    STD R2, 0(R4)
    STD R1, 1(R4)
    JMP next

print:
    LDM R5, 8
    LDM R3, 0              ; sum
    MOV R4, R7
ploop:
    LDD R1, 0(R4)
    OUT R1
    ADD R3, R3, R1
    INC R4
    IADD R5, R5, -1
    JZ done
    JMP ploop
done:
    OUT R3
    HLT

.org 0x200
data:
    .word 42
    .word -1
    .word 100
    .word 3
    .word 0x7FFF
    .word -123
    .word 0
    .word 17
