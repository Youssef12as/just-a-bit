# U2: loads and stores over different memory regions (all numbers in hex)
.ORG 0
300
.ORG 80
DEADBEEF
10
FFFFFFFF
.ORG 300
LDM R1, 80
LDD R2, 0(R1)      # load then immediate use
LDD R3, 1(R1)
ADD R4,R2,R3
STD R4, 7F(R1)     # M[0FF]
LDD R5, 7F(R1)     # read back the store just made
IN R0              # base address from the input stream
STD R5, F(R0)
STD R2, 10(R0)
LDD R6, F(R0)
LDD R7, 10(R0)
SUB R6,R6,R7
OUT R6
LDD R1, 2(R1)      # R1 used as base and then overwritten by the load
OUT R1
LDM R3, 7FF
STD R1, 0(R3)      # M[7FF]
STD R3, 1(R3)      # M[800]
LDD R2, 0(R3)
LDD R4, 1(R3)
ADD R2,R2,R4
OUT R2
LDM R5, A00
STD R5, FFFF(R5)   # offset FFFF: address A00 + FFFF wraps to 9FF
LDD R6, FFFF(R5)
OUT R6
HLT
