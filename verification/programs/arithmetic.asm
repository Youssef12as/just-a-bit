.org 0
.word start

.org 0x010
start:
    LDM  R1, 10          ; R1 = 10 (0x0000000A)
    LDM  R2, 3           ; R2 = 3  (0x00000003)
    ADD  R3, R1, R2      ; R3 = 10 + 3 = 13 (0x0000000D)
    INC  R3              ; R3 = 13 + 1 = 14 (0x0000000E)
    SUB  R4, R3, R1      ; R4 = 14 - 10 = 4 (0x00000004), C = 1 (no borrow)
    IADD R5, R4, -6      ; R5 = 4 + (-6) = -2 (0xFFFFFFFE), N = 1
    IADD R6, R5, 2       ; R6 = -2 + 2 = 0  (0x00000000), Z = 1, C = 1
    ADD  R7, R6, R4      ; R7 = 0 + 4 = 4   (0x00000004)
    OUT  R7              ; OUT.PORT = 0x00000004
    HLT