# Pipeline field map behind the 314-bit figure

Attachment for [C3](../../docs/phases/02A/claude.md). It documents an earlier estimate. Nothing here is implemented in Phase 2A and the packing is not a decision.

The total was counted by hand from this list. The fields were also declared in a back-end model and fitted during the architecture review, but unused bits were removed there by Quartus, so 314 is a count of intended fields and not a measured register total.

| Register | Fields | Bits |
| --- | --- | ---: |
| IF/ID | opcode 5, rd 3, ra 3, rb 3, idx 1 | 15 |
| ID/EX1 | ALU_Op 3, Is_INC, Is_Input, EN_ZN, EN_C, SetC | 8 |
| | fa 2, fb 2 | 4 |
| | JMP, Br_JZ, Br_JN, Br_JC | 4 |
| | MemRead, MemWrite, Is_Stack_Op, Is_RTI | 4 |
| | RegWrite, Out_EN | 2 |
| | a_seed 32, b_seed 32, imm12 12, rd 3 | 79 |
| | **subtotal** | **101** |
| EX1/EX2 | JMP, Br_JZ, Br_JN, Br_JC | 4 |
| | MemRead, MemWrite, Is_Stack_Op, Is_RTI | 4 |
| | RegWrite, Out_EN | 2 |
| | y 32, b 32, imm12 12, rd 3 | 79 |
| | **subtotal** | **89** |
| EX2/MEM | MemRead, MemWrite, Is_RTI, RegWrite, Out_EN | 5 |
| | y or address 32, b 32, rd 3 | 67 |
| | **subtotal** | **72** |
| MEM/WB | RegWrite, Out_EN, y 32, rd 3 | **37** |
| **Total** | 15 + 101 + 89 + 72 + 37 | **314** |

## How the disputed information survives

| Information | Where it is kept |
| --- | --- |
| CALL return address | Decode places the zero-extended A+2 in b_seed with fb = 00. It travels on the B path through EX1/EX2.b and EX2/MEM.b to the RAM write port, like a store payload. C1g in the forwarding bench checks that a pending write to R0 cannot replace it. |
| CALL target | imm12, used in EX2 for the redirect. |
| RET and RTI identity | Both are stack reads with RegWrite = 0. Is_RTI is a separate bit up to EX2/MEM, because only RTI restores the saved flags. RET is the same read with Is_RTI = 0. Opcode-based guessing is not used. |
| Push or pop | Is_Stack_Op with MemWrite is a push, with MemRead a pop. |
| WB data select | MEM/WB holds no select bit. RAM data arrives in WB, one cycle after the request, and the arbiter's registered reply-owner tag says whether that reply is a data read. The tag must stay aligned with MEM/WB on every cycle, including when an interrupt sequence takes the port. |
| Store data | EX1/EX2.b and EX2/MEM.b, taken from b_fwd and never from the ALU result. |

## Conditions

- Static not-taken prediction. A dynamic predictor also needs the fall-through address and the predicted direction in EX2, which are not in this count.
- IF/ID holds no PC. The return address must come from the live PC while the instruction is in ID. The Phase 2B fetch design has to confirm this during stalls and second-word replay.
- The reply-owner tag, PC, SP, flags and interrupt state are not pipeline fields and are not counted.

## Forwarding chosen in ID

The move of the forwarding comparison from EX1 to ID was measured in the same review, on a back-end model with the fields documented at that time (Quartus Prime Lite 20.1.1, 5CSEMA5F31C6, seeds 1 to 3):

| Selection made in | ALMs | Fmax, slow 85 C (MHz) |
| --- | --- | --- |
| EX1 | 615 / 607 / 599 | 114 / 105 / 113 |
| ID | 608 / 607 / 610 | 117 / 125 / 132 |

A 300,000-cycle random comparison of the two found no difference. Those numbers belong to the review model, not to this RTL, and the synthesis runs were not repeated. The equivalence was checked again on the actual components: `tb_ex_forwarding_pipeline` evaluates the EX1 rule for every instruction it issues.
