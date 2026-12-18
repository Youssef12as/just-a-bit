; D05: fetch corners of the prediction window.
; 1. A conditional branch whose Word 2 and issue fall while an older STD or
;    LDD owns the RAM port, at two spacings (site A: STD, LDD, CMP, JN;
;    site B: CMP, STD, LDD, JN). Each loop visits its site T,T,T,T,N, so the
;    dynamic predictor steers fetch to T on lost-grant cycles too: T must be
;    fetched later exactly once and no stale RAM reply may be consumed.
; 2. A two-word load-use consumer right after LDD, then an unrelated branch.
; 3. A JZ header at 0xFFF (controlled fixture at the end of the file): Word 2
;    is M[0], the reset vector (0x010), and F wraps to 0x001. The entry code
;    counts its runs in RAM, so reset and the taken branch can share it.
;    Visits T,T,N. Entry 7 is already 10 from the JN at 0x067, so the first two
;    are predicted-taken hits whose target comes from address 0 and the third
;    is a predicted-taken miss that recovers to 0x001.
; No CALL, PUSH or INT: the stack starts at 0xFFF and would overwrite the
; fixture.
.org 0
.word 0x010            ; reset vector and Word 2 of the JZ at 0xFFF
.org 1
JMP wrapped            ; F of the JZ at 0xFFF (words 1 and 2)

.org 0x010
entry:
    LDM R7, 0x700
    LDD R5, 0(R7)
    IADD R5, R5, 1
    STD R5, 0(R7)
    OUT R5
    LDM R4, 1
    CMP R5, R4
    JZ first           ; first run: parts 1 and 2
    LDM R4, 3
    CMP R5, R4
    JZ third
    LDM R1, 2          ; second run: Z = 1 again at 0xFFF
    LDM R2, 2
    JMP 0xFFE
third:
    LDM R1, 2          ; third run: Z = 0
    LDM R2, 3
    JMP 0xFFE

first:
    LDM R6, 0x500
    LDM R5, 1
    LDM R0, 5
loop_a:
    STD R0, 0(R6)
    LDD R3, 0(R6)
    CMP R5, R0         ; negative while R0 > 1
    JN a_t
    STD R0, 1(R6)
    JMP a_next
a_back:
    OUT R4
a_next:
    IADD R0, R0, -1
    JZ a_done
    JMP loop_a
a_done:
    LDM R0, 5
loop_b:
    CMP R5, R0
    STD R0, 2(R6)
    LDD R3, 2(R6)
    JN b_t
    STD R0, 3(R6)
    JMP b_next
b_back:
    OUT R4
b_next:
    IADD R0, R0, -1
    JZ b_done
    JMP loop_b
b_done:
    ; part 2: two-word consumer of a load, then an unrelated branch
    LDD R3, 4(R6)
    IADD R3, R3, 0x22
    SHL R3, 4
    OUT R3
    LDM R1, 1
    LDM R2, 2
    CMP R1, R2
    JN p2_t
    LDM R3, 0xBAD
    OUT R3
p2_t:
    LDM R1, 6          ; part 3: Z = 1 at 0xFFF
    LDM R2, 6
    JMP 0xFFE

wrapped:
    LDM R3, 0x0F1
    OUT R3
    HLT

.org 0x480
a_t:
    STD R0, 5(R6)
    LDD R4, 5(R6)
    JMP a_back
.org 0x490
b_t:
    LDD R4, 2(R6)
    IADD R4, R4, 0x100
    JMP b_back

.org 0x500
.word 0x11
.word 0
.word 0
.word 0
.word 0x33

.org 0x700
.word 0

.org 0xFFE
    CMP R1, R2
    .word 0xC0000000   ; JZ header at 0xFFF; Word 2 is M[0] = 0x010 (entry),
                       ; F = 0x001. Written as data because the assembler
                       ; rejects a two-word instruction at the last address.
