# U5: software interrupts that change the flags inside the handler (all numbers in hex)
.ORG 0
200
.ORG 1
700
.ORG 2
500
.ORG 3
600
.ORG 200
LDM R1, 1
LDM R2, 2
SUB R3,R1,R2       # N=1, C=0
INT 0              # handler sets Z, clears N; RTI restores N=1
JN AFTER0
OUT R1             # not executed
AFTER0:
SETC
INT 1
JC AFTER1          # C restored to 1 by RTI
OUT R2             # not executed
AFTER1:
OUT R3
OUT R4
OUT R6
HLT
.ORG 500
PUSH R1
LDM R4, ABCD
CMP R4,R4          # Z=1, N=0
POP R1
RTI
.ORG 600
LDM R6, 1
SHR R6,1           # Z=1, C=1
IADD R6,R6,7FFF
RTI
.ORG 700
OUT R0
RTI
