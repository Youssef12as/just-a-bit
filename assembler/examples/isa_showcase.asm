; Example program exercising vector table setup, subroutines, stack, memory
; offsets, shifts, branches, and software interrupts across the 29-op ISA.

.org 0
.word main          ; M[0]: Reset entry vector
.word hw_isr        ; M[1]: Hardware INTR.IN vector
.word sw_isr0       ; M[2]: Software INT 0 vector
.word sw_isr1       ; M[3]: Software INT 1 vector

.org 0x010
main:
    IN R1
    LDM R2, data_block
    STD R1, 0(R2)
    LDD R3, 0(R2)
    IADD R4, R3, -1
    JZ zero_input
    CALL double_and_swap
    INT 0
    OUT R3
    JMP finish

zero_input:
    SETC
    JC clear_carry_path
clear_carry_path:
    LDM R3, 0
    OUT R3

finish:
    HLT

double_and_swap:
    PUSH R4
    SHL R3, 1
    SHR R4, 1
    SWAP R3, R4
    SWAP R3, R4
    POP R4
    RET

hw_isr:
    NOP
    RTI

sw_isr0:
    INC R3
    RTI

sw_isr1:
    NOT R3
    RTI

.org 0x100
data_block:
    .word 0x00000000
    .word -1
