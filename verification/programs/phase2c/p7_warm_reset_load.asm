; P7c: Warm reset during a live pending WB load response (wb_read_valid='1' on
; load #2: LDD R4, 2(R7) reading 0xDEAD10AD from M[0x302]).
; Proves:
;   1. Warm reset suppresses wb_read_valid and rf_we so 0xDEAD10AD NEVER reaches WB.
;   2. R4 retains its pre-load sentinel 0x00001234 across warm reset (A08) and is
;      observed via OUT R4 after reboot (confirming 0xDEAD10AD did not write R4).
;   3. Processor reboots cleanly through M[0] without reloading RAM, preserving
;      committed stores M[0x300]=1 and M[0x301]=0xFFFFCAFE, and M[0x302]=0xDEAD10AD
;      remains intact and readable on second boot.
; Stimulus: RST_ON_WB_LOAD 2 2
.word 16
.word 256
.word 256
.word 256

.org 16
LDM R7, 768
; Load #1: read persistent boot flag M[0x300] (0 on first boot, 1 after warm reset)
LDD R0, 0(R7)
IADD R0, R0, 0
JZ first_boot
JMP after_warm_rst

first_boot:
LDM R1, 1
LDM R2, 0xCAFE
LDM R4, 0x1234
; Commit boot flag M[0x300] <- 1 and persistent marker M[0x301] <- 0xFFFFCAFE
STD R1, 0(R7)
STD R2, 1(R7)
; Load #2: reads 0xDEAD10AD into R4; warm reset triggers on its live WB response!
LDD R4, 2(R7)
NOP
NOP
NOP
HLT

after_warm_rst:
; Verify R4 was NOT overwritten by the cancelled load response (must still be 0x00001234!)
OUT R4
; Verify prior committed store survived warm reset without RAM reload (M[0x301] = 0xFFFFCAFE sign-ext)
LDD R5, 1(R7)
OUT R5
; Verify M[0x302] itself is intact and readable cleanly on second boot (0xDEAD10AD)
LDD R6, 2(R7)
OUT R6
HLT

.org 256
RTI

.org 768
.word 0x00000000
.word 0x00000000
.word 0xDEAD10AD
