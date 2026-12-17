# Shared contract | One instruction stream, two prediction modes

## Public boundary

Keep processor ports clk, rst, hwint, in_port, out_port and cpu_system preload and observer ports unchanged. Keep processor.u_system and the RAM visible under the existing paths. Append these boolean generics to both entities in order, preserving SIM_LOAD first on cpu_system. Use named maps.

| Generic | Default | Effect |
|---|---|---|
| ENABLE_DYNAMIC_PREDICTOR | false | false elaborates static only |
| USE_SYNC_RF | false | true selects the measured synchronous RF with early4 |
| USE_DSP_SHIFT | false | true selects the measured DSP multiplier shifter |

Defaults preserve existing simulations. Explicit profiles select ranking candidates. One VHDL implementation per component, no duplicated processor. Prove that fit settings propagate through processor to cpu_system and match simulation. SIM_LOAD stays false for production. Keep all old unit instantiations valid. Internal ports are Claude's responsibility.

## Fetch and recovery

- Six stages IF, ID, EX1, EX2, MEM, WB. One 4096 × 32 synchronous unified RAM, one logical transaction per clock. Preserve one-cycle ownership and existing return, vector, data and fetch arbitration. No second fetch port, speculative stack writes or extra RAM response register.
- Static predicts not taken. Dynamic predicts only JZ 0x18, JN 0x19, JC 0x1A. Exclude 0x1B even though it matches 110xx. JMP and CALL keep unconditional redirect. RET, RTI, interrupts and reset never train.
- Start with eight 2-bit saturating counters reset to 01. Index by header word address P mod 8. States 00/01 predict sequential, 10/11 target. On a live conditional resolution increment toward 11 for taken, decrement toward 00 otherwise. Use the current entry for update. Same-edge lookup observes pre-write state. Reset dominates.
- In fetch, while valid Word 2 returns for header P, derive index from id_pc_p1_r minus one modulo 8. Absolute target T is RAM_q[11:0]. Fall-through F is P+2 modulo 4096. No PC-relative add or BTB. Steer the next fetch request in this window, before EX2. Show that address and grant on a trace. A stalled or stale reply must never be consumed. Preserve the 2C retry mechanism.
- Accept prediction only with actual issue. On a predicted taken issue, if granted fetch T and advance to T+1, otherwise retain T for the next request. Keep id_next_pc equal to F. Audit fetch_addr_s, pc_step_s, fetch_pc_r and RAM owner together. No combinational feedback from grant to issue. Never allow a younger prediction to override an older redirect.
- Pipeline the accepted prediction, validity and recovery information in step with the branch through EX1 and EX2. Bubbles advance. Kill matching metadata on squash. Derive index from saved F minus two if convenient. Check the live backend before assuming F already exists. Never re-read the table to reconstruct an old prediction.

| Saved decision | Actual | Conditional action |
|---|---|---|
| 0 | 0 | keep sequential |
| 0 | 1 | flush and fetch T |
| 1 | 0 | flush and fetch F |
| 1 | 1 | keep target path |

Resolve against pre-edge CCR. For a live conditional, recovery = actual XOR saved prediction. Preserve unconditional jumps independently. Drive branch_redirect and kill_ex1 from recovery for conditionals. Keep older return/reset kills. Preserve CALL link and let older instructions drain. No training or side effects from killed branches. A surviving taken branch clears its tested flag even on a hit. A surviving younger EX1 write wins for the same bit, RTI restoration has priority. Verify the next instruction sees the correct flags.

## Trace interface for both owners

Claude provides a simulation probe map at cpu_system scope with stable names below, sampled immediately before each rising edge. Use internal signals or simulation-only aliases with demonstrated ModelSim visibility. No new processor pins, synthesizable debug state or changes to existing wave paths.

| Signals | Meaning |
|---|---|
| bp_valid, bp_pred, bp_actual, bp_miss | One bit each. Live conditional resolving now, its saved decision, pre-edge outcome and mismatch. Count only on bp_valid. Static bp_pred is zero. |
| bp_pc | 12-bit original header PC for that event. Simulation-only tracking allowed. |
| issue, id_header, id_next_pc, branch_redirect, branch_pc | Existing issue and recovery observations. branch_pc is the effective redirect destination when asserted. |

If a simulator cannot preserve aliases, supply a simulation-only event log with identical semantics. Agree on a single mapping before coupling tests. Never use debug signals to determine expected architectural outcomes.

