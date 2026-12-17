; P8b: Non-halting infinite loop for bounded timeout negative test
.word 16
.word 192
.word 192
.word 192

.org 16
LDM R1, 0
inf_loop:
INC R1
JMP inf_loop

.org 192
RTI
