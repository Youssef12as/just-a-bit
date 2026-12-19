# U4: counted loops, nested loops and branches in both directions (all numbers in hex)
.ORG 0
100
.ORG 100
IN R1              # outer count
LDM R5, 0
OUTER:
IN R2              # inner count, one value per outer pass
INNER:
IADD R5,R5,3
IADD R2,R2,FFFF
JZ INNER_END
JMP INNER
INNER_END:
LDM R6, 0
SUB R7,R6,R5       # negative: N=1
JN NEG
OUT R7             # not executed
NEG:
IADD R1,R1,FFFF
JZ DONE
JMP OUTER
DONE:
OUT R5
LDM R3, 1
SHL R3,1F          # C=0
JC BAD_PATH
SHL R3,1           # C=1
JC GOOD
BAD_PATH:
OUT R3             # not executed
GOOD:
JZ END             # Z=1 from the shift result 0
OUT R5             # not executed
END:
OUT R3
HLT
