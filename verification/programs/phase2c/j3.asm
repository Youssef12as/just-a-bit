; J3: CALL/RET with balanced SP=FFF and squashed wrong-path PUSH and STD
.word 16
.word 128
.word 144
.word 144
.org 16
LDM R1,7
CALL subr
OUT R1
HLT
subr: INC R1
RET
PUSH R1
STD R1,0(R1)
.org 128
INC R1
RTI
.org 144
INC R1
RTI
.org 256
.word 42
