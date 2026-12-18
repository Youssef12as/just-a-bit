; D09 regression (Phase 2D audit): forwarding priority on each operand port.
; Found by fault injection: a backend whose port B took the older MEM-stage
; result instead of the younger EX2-stage result passed every fixed program,
; because none of them had two producers of the same register in flight with a
; port-B reader behind them. Only the randomized programs caught it.
;
; Each case writes R4 twice (old value, then young value), puts zero, one or
; no filler instruction in between, and reads R4. The reader must see the
; young value whichever port it uses: port A (ADD R3, R4, R0), port B
; (ADD R3, R0, R4 and SUB), and the store data of STD (also port B).
; R1 = 0x11 and R2 = 0x22; each case reads the last value written to R4.

.word 16
.word 384
.word 384
.word 384

.org 16
    LDM R0, 0
    LDM R1, 0x11
    LDM R2, 0x22
    LDM R7, 0x900
    LDM R5, 0
    LDM R6, 0
    LDM R3, 0
    LDM R4, 0
    NOT R5
    NOT R5
    NOT R5
; 1  port B, producers two and three ahead (EX2 against MEM at issue)
    ADD R4, R0, R1
    ADD R4, R0, R2
    NOT R5
    ADD R3, R0, R4
    OUT R3
; 2  port A, same distances
    ADD R4, R0, R1
    ADD R4, R0, R2
    NOT R5
    ADD R3, R4, R0
    OUT R3
; 3  port B, producers one and two ahead (EX1 against EX2)
    ADD R4, R0, R1
    ADD R4, R0, R2
    ADD R3, R0, R4
    OUT R3
; 4  port B, three producers one, two and three ahead
    ADD R4, R0, R2
    ADD R4, R0, R1
    ADD R4, R1, R2
    SUB R3, R0, R4
    OUT R3
; 5  store data (port B), producers two and three ahead
    ADD R4, R0, R1
    ADD R4, R0, R2
    NOT R5
    STD R4, 0(R7)
    LDD R6, 0(R7)
    OUT R6
; 6  store data, producers three and four ahead (MEM against WB)
    ADD R4, R0, R2
    ADD R4, R0, R1
    NOT R5
    NOT R5
    STD R4, 1(R7)
    LDD R6, 1(R7)
    OUT R6
    HLT

.org 384
    RTI
