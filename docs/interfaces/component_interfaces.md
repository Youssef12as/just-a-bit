# Phase 2A | Shared ports and timing

External names below are fixed for integration. Internal helpers may be functions or local entities. Use named port association. Clocked units sample at rising edges. All resets shown are active-high synchronous. No extra registers inside combinational units.

Types from [cpu_types_pkg](../../rtl/common/cpu_types_pkg.vhd) and [isa_pkg](../../rtl/common/isa_pkg.vhd) are descending std_logic_vector subtypes. W = word_t (32), A = addr_t (12), R = reg_idx_t (3), I = imm_t (16), H = header_t (15), OP = opcode_t (5), F = alu_op_t (3), S = std_logic_vector(1 downto 0). Unmarked names are std_logic. Types in parentheses apply to the immediately preceding name only.

## Antigravity owns decode and memory

| File under rtl/ and entity | Inputs | Outputs |
| --- | --- | --- |
| decode/instruction_fields.vhd · instruction_fields | header(H) | opcode(OP), rd(R), ra(R), rb(R), idx |
| decode/control_unit.vhd · Control_Unit | Opcode(OP), SwpStep | Exact port names and types from [01 section 5](../architecture/01_isa_and_control_unit.md), reproduced below |
| decode/register_file.vhd · register_file | clk, we, waddr(R), wdata(W), ra(R), rb(R) | qa(W), qb(W) |
| decode/decode_operands.vhd · decode_operands | rd(R), rb(R), qb(W), imm16(I), next_seq_pc(A), is_swp, swp_step, is_imm, is_call | dst(R), b_seed(W), imm12(A) |
| memory/unified_ram.vhd · unified_ram | clk, we, addr(A), wdata(W) | q(W) |
| memory/effective_address.vhd · effective_address | base(W), offset12(A) | ea(A) |
| memory/stack_pointer.vhd · stack_pointer | clk, rst, sp_en, is_pop, fsm_push, kill_ex2 | sp(A), stack_addr(A) |

Control_Unit outputs in declaration order are `IS_2WORD, Is_HLT, Is_Cond_Br, Uses_Ra, Uses_Rb, IS_SWP, SWINT, ALU_Op, Is_INC, Is_Imm, Is_Input, EN_ZN, EN_C, SetC, JMP, Br_JZ, Br_JN, Br_JC, Is_Pop, MemRead, MemWrite, Is_Stack_Op, MemDataSel, Is_RET, Is_RTI, RegWrite, WBDataSel, Out_EN`. Only ALU_Op is F. Is_Stack_Op supplies sp_en. For CALL, use is_call = JMP AND MemWrite AND Is_Stack_Op. SwpStep is an input from the future sequencer.

## Claude owns hazards and execute

| File under rtl/ and entity | Inputs | Outputs |
| --- | --- | --- |
| hazards/dependency_id.vhd · dependency_id | ra(R), rb(R), uses_ra, uses_rb, swap_step, ex1_rd(R), ex2_rd(R), mem_rd(R), ex1_we, ex2_we, mem_we, ex1_load, ex2_load | stall, fa_next(S), fb_next(S) |
| execute/operand_select.vhd · operand_select | a_seed(W), b_seed(W), fa(S), fb(S), ex2_alu(W), mem_alu(W), wb_data(W) | a_fwd(W), b_fwd(W) |
| execute/execute_alu.vhd · execute_alu | a_fwd(W), b_fwd(W), in_port(W), alu_op(F), is_inc, is_input | y(W), z, n, c, carry_hold |

## Handoff from ID to EX1

1. Header bits 14..10, 9..7, 6..4, 3..1 and 0 hold opcode, rd, ra, rb and idx. Feed ra/rb to RF and dependency_id. RF write address comes from WB. Each matching read sees WB data combinationally when we=1. qa becomes a_seed. Use actual decoded Uses_Ra and Uses_Rb. Qualify swap_step with IS_SWP at the dependency boundary.
2. dst is rb only on SWAP step 1, otherwise rd. imm12 always takes imm16[11:0]. For CALL, next_seq_pc is the return address A+2, modulo 4096. The testbench supplies this value in 2A. The front end will produce it in 2B.
3. Select b_seed by the table below. Antigravity alone extends immediates. Claude forwards b_seed unchanged when fb=00. No second Is_Imm mux in EX1. Forwarded b_fwd is the store or CALL payload before any ALU-specific selection.
4. For a used source, select the youngest matching live writer. Current ID comparisons against EX1, EX2 and MEM map to next-cycle data inputs 01 ex2_alu, 10 mem_alu and 11 wb_data. Otherwise 00 selects the captured seed. WB in the current ID cycle is already handled by RF bypass. Unused sources always select 00 and never stall.
5. A used match with ex1_we AND ex1_load or ex2_we AND ex2_load stalls. No issue on stall. A MEM load is ready via 11 next cycle. The integrator registers fa_next/fb_next with the operands only on a real issue. Flush kills younger controls even on a simultaneous stall. Back end advances. Recompute on each held ID cycle.
6. SWAP step 1 ignores the immediate predecessor's 01 match on A alone. Keep earlier matching writers eligible. Step 0 must first pass the load check for both registers. No other instruction intervenes. Step 1 writes old A to rb.

| Operation | b_seed from decode | FB | Extra requirement |
| --- | --- | --- | --- |
| ADD, SUB, AND, CMP, SWAP | qb | Forward when eligible | SWAP uses PASS_B then PASS_A |
| STD, PUSH | qb | Forward when eligible | STD base is A. Use imm12 separately |
| LDM, IADD | sign-extended imm16 | 00 | LDM uses PASS_B |
| SHL, SHR | sign-extended imm16 | 00 | Use b_fwd[15:0] as unsigned count |
| CALL | zero-extended next_seq_pc | 00 | imm12 is target, b_fwd is stack data |
| IN | qb ignored | 00 | PASS_B selects in_port in EX1 |
| Others | qb | 00 when unused | Never synthesize an R0 exclusion |

## Memory edge contract

A request stable before the closing edge of T is sampled once. A read makes q available during T+1. Do not add a second q register. A write updates the addressed word with q held. There is no read enable. The later arbiter ignores replies with owner NONE. A return is a stack read with no RF write and must retain RTI identity separately.

stack_addr is combinational from the pre-edge SP. For a granted push expose old SP. For a granted pop expose SP+1. Otherwise expose current SP. Priority is reset, granted FSM push, surviving EX2 operation, hold. kill_ex2 affects only EX2. The integrator suppresses memory writes on reset and squash. Do not connect the live SP address to an older MEM request.

## What is deliberately outside this interface

The phase does not freeze pipeline bit counts. No shared control record change. No fetch, SWAP sequencing, interrupt controller, CCR storage, return resolution, owner tag or board wrapper. Each owner emulates missing neighbors with test-only drivers. See [decisions](../decisions/architecture_updates.md).
