; D10 regression (Phase 2D audit): a hardware interrupt next to a control
; instruction. Found by fault injection: removing the rollback for a software
; INT waiting in ID passed every fixed and randomized program, because no
; interrupt rose in the one cycle that an INT spends in ID. The randomized
; programs also never raised one at SWAP, JMP, CALL, RET or HLT.
;
; Stimulus, in order (the manifest pairs each with an ISA-model hw_after):
;   HW_CYC 14            k0 (0x019): the pin rises while INT 0 (0x01A) is in
;                        ID. The interrupt must push 0x01A, so INT 0 runs after
;                        RTI. Found with a cycle sweep (10..16) on this prefix;
;                        cycle 14 is the only one where the INT-in-ID rollback
;                        decides the address. Changing anything before 0x01A
;                        moves that cycle.
;   HW_ON_ISSUE_NEXTPC   ha: the word before INT 0 again, raised at its issue,
;                        while INT 0 is still being fetched.
;                        hc SWAP, hd JMP, he CALL, hf RET, and hg, the word
;                        before HLT (the pin rises while HLT is in ID).
; A software INT has no issue event, so it cannot be a labelled site itself.
; The handler counts in R4 and prints the count; RTI restores the flags.
.org 0
.word main
.word hw_isr
.word isr0
.word isr1

.org 0x010
main:
    LDM R4, 0
    LDM R5, 0
    LDM R6, 0
    NOT R6
    NOT R6
    NOT R6
k0: NOT R6
    INT 0
    OUT R5
    LDM R0, 0
    LDM R1, 0x11
    LDM R2, 0x22
    LDM R3, 0
    LDM R7, 0x0BAD
    NOT R6
    NOT R6
    NOT R6
ha: NOT R6
    INT 0
    OUT R5
    INT 1
    OUT R5
hc: SWAP R1, R2
    OUT R1
    OUT R2
hd: JMP jt
    OUT R7
jt: MOV R3, R1
he: CALL subr
    OUT R3
    NOT R6
    NOT R6
hg: NOT R6
    HLT

.org 0x100
subr:
    IADD R3, R3, 0x100
hf: RET
    OUT R7

.org 0x180
isr0:
    IADD R5, R5, 1
    RTI
isr1:
    IADD R5, R5, 0x10
    RTI
hw_isr:
    IADD R4, R4, 1
    OUT R4
    RTI
