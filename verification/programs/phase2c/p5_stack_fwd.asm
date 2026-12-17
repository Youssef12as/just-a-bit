; P5: PUSH/POP LIFO, POP consumer, negative offset wrap, independent forwarded
; STD base and high-bit 32-bit payload, load->store, dual RF WB bypass, younger
; writer wins, R0 writable/forwarded, and equal-register SWAP.
.word 16
.word 512
.word 512
.word 512

.org 16
; Build distinct high-bit 32-bit values
LDM R1, 0x1111
SHL R1, 16
IADD R1, R1, 1
LDM R2, 0x2222
SHL R2, 16
IADD R2, R2, 2
LDM R3, 0x3333
SHL R3, 16
IADD R3, R3, 3

; 1. PUSH/POP LIFO + immediate POP consumer dependency
PUSH R1
PUSH R2
PUSH R3
POP R4
ADD R5, R4, R1
OUT R5
POP R6
OUT R6
POP R0
OUT R0

; 2. Negative offset wrap & 12-bit modular wraparound:
;    R7 = 0x304 (772); STD R1, -4(R7) -> M[0x300]
;    R6 = 0x0FFC (4092); LDD R0, 260(R6) -> M[(0xFFC + 260) mod 4096 = 0x100]
LDM R7, 772
STD R1, -4(R7)
LDD R4, -4(R7)
OUT R4

LDM R6, 4092
LDD R0, 260(R6)
IADD R0, R0, 1
OUT R0

; 3. Independent forwarded STD base (R6) and high-bit payload (R5 = 0xF1234567)
LDM R5, -3805
SHL R5, 16
IADD R5, R5, 0x4567
LDM R6, 768
IADD R6, R6, 8
STD R5, 0(R6)
LDD R4, 0(R6)
OUT R4

; 4. Load followed immediately by store (LDD -> STD using loaded value)
LDD R2, 0(R6)
STD R2, 4(R6)
LDD R4, 4(R6)
OUT R4

; 5. Both RF reads bypassing WB simultaneously (distance-4 WB->ID bypass on both Ra and Rb)
LDM R1, 25
NOP
NOP
NOP
ADD R5, R1, R1
OUT R5

; 6. Younger writer wins over older writer + R0 writable & forwarded
LDM R0, 10
IADD R0, R0, 5
IADD R0, R0, 2
ADD R5, R0, R0
OUT R5

; 7. Equal-register SWAP preserves register value
LDM R3, 0x0777
SWAP R3, R3
OUT R3
HLT

.org 256
.word 0x00001000

.org 512
RTI
