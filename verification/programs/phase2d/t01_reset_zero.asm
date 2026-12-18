; t01_reset_zero.asm - TA release: after a cold reset and after a repeated
; (warm) reset, R0..R7 read 0 and the CCR is 000.
;
; The run is reset again a few cycles after the first HLT (manifest stimulus
; RST_CYC). The first pass leaves every register nonzero and C = N = 1, so the
; second pass sees stale values if reset does not clear them.
;   A path: OUT R0..R7, the A operand of AND.  B path: the B operand of AND
;   and the PUSH data.  Flags: JZ, JN and JC must all fall through.
.org 0
.word main

.org 16
main:
        JZ   bad
        JN   bad
        JC   bad
        OUT  R0
        OUT  R1
        OUT  R2
        OUT  R3
        OUT  R4
        OUT  R5
        OUT  R6
        OUT  R7
        AND  R1, R6, R7     ; 0 AND 0 = 0
        OUT  R1
        PUSH R5             ; M[FFF] = 0 (B path)
        POP  R5
        LDM  R0, 0x1110     ; leave every register nonzero for the next pass
        LDM  R1, 0x1111
        LDM  R2, 0x1112
        LDM  R3, 0x1113
        LDM  R4, 0x1114
        LDM  R5, 0x1115
        LDM  R6, 0x1116
        LDM  R7, 0x1117
        SETC
        NOT  R7             ; N = 1
        OUT  R0
        HLT

bad:    LDM  R0, 0xBAD
        OUT  R0
        HLT
