# U1: ALU, flags and back-to-back forwarding (all numbers in hex)
.ORG 0
100
.ORG 100
IN R1              # 7FFFFFFF
IN R2              # 1
ADD R3,R1,R2       # overflow into bit 31
ADD R4,R3,R3       # carry out, zero result
INC R4
SUB R5,R4,R2       # equal operands
SUB R6,R2,R1       # borrow
NOT R6
AND R7,R6,R1
LDM R0, FFFF       # zero-extended
IADD R0,R0,FFFF    # signed immediate -1
IADD R1,R0,8002    # signed immediate, carry
SHL R1,10
SHL R1,1
LDM R2, 1234
SHR R2,0           # count 0 keeps C
SHR R2,4
SHR R2,20          # count 32 clears the register
SETC
JC SKIP1
OUT R7             # not executed
SKIP1:
OUT R0
OUT R1
CMP R3,R3
JZ SKIP2
OUT R2             # not executed
SKIP2:
MOV R5,R3
SWAP R5,R6
OUT R5
OUT R6
IN R4              # FFFFFFFF
INC R4             # wraps to 0, C=1
OUT R4
HLT
