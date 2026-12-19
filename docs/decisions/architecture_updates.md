# Phase 2A | Design decisions

This addendum applies to component development. Course requirements and confirmed TA answers take priority. For the items explicitly listed here, use this addendum and the [component contract](../interfaces/component_interfaces.md) over earlier team drafts. Keep the existing [ISA table](../architecture/01_isa_and_control_unit.md) and [shared opcodes](../../rtl/common/isa_pkg.vhd). Treat old reports and drawings as background.

## Working assumptions

| ID | Current behavior | Change point if clarified |
| --- | --- | --- |
| A01 | **Superseded in release 012 for LDM:** LDM zero-extends (handout: `R[Rdst] ← Imm<15:0>`; the TA TwoOperand case expects `LDM R3, FFFC` = 0000FFFC). IADD still sign-extends, so `IADD R1, R1, FFFF` subtracts 1. LDD/STD offsets are unaffected (only bits 11-0 are used). | Decode operand preparation (`imm_signed`, set for IADD only) |
| A02 | Logical SHL and SHR update Z/N. Count 0 preserves C. Counts 1–31 use last bit out. Larger counts clear Y and C. | ALU carry hold and vectors |
| A03 | SUB/CMP use unsigned no-borrow. C=1 iff A >= B. | Arithmetic carry output and JC tests |
| A04 | No nested interrupt handlers assumed. Keep one Shadow CCR. | Later interrupt design |
| A05 | Decimal by default, explicit 0x hex, .org and .word. Release 012 adds `--hex`: every number is hexadecimal, as in the TA test files, and a bare number line is a data word. | Assembler only |
| A06 | Team reports a one-cycle hardware interrupt. Preserve a pending pulse until accepted, subject to reset and committed halt. | Interrupt controller |
| A07 | Team reports hardware priority on simultaneous HWINT and software INT. Resume at any deferred valid INT exactly once. | Interrupt controller |
| A08 | **Resolved in release 012:** reset clears R0-R7 (handout advice 13, "always reset all components"; the TA cases read registers that were never written and expect 0). Both register files keep their storage and clear an 8-bit valid mask instead, and a register whose bit is 0 reads as 0 until its first write: the block-RAM file because a RAM cannot be bulk-reset, the flip-flop file since release 013 because clearing its 256 flip-flops cost about 30 ALMs (docs/reports/013-reference-area.md). CCR resets to zero. Writes during reset stay blocked. | `register_file` (`rst`, `va`/`vb`), `cpu_backend` read-select |
| A09 | **Release 014:** the dynamic predictor is one global 2-bit state for every JZ, JN and JC, whatever its address, with the FSM of the course slide (taken: 00 to 01, otherwise to 11; not taken: 11 to 10, otherwise to 00; predicts taken in 11 and 10; reset 01). It replaces eight per-address saturating counters (docs/reports/014-global-predictor.md). Static prediction is unchanged. | `branch_predictor`, `cpu_frontend` lookup, `isa_ref.bp_next` |

## Decisions affecting this phase

- Keep the six-stage IF, ID, EX1, EX2, MEM, WB timing, one-cycle synchronous RAM and free-running back end from [00](../architecture/00_decisions_and_spec_lock.md). Internal addresses wrap at 12 bits. R0 is writable. No new stage.
- Compared with [02](../architecture/02_datapath_and_pipeline_registers.md) and [03](../architecture/03_hazards_forwarding_and_branch.md), compute forwarding selects in ID. The 2B stage register captures them only on issue. Verify data equivalence to EX1 selection. Preserve all three bypass paths. If equivalence fails, isolate the first counterexample and keep the conventional path as a test reference.
- Prepare the B payload once in ID. Immediate operations and CALL carry data on the otherwise unused B path. Disable forwarding on unused sources. Preserve separate low 12 bits for the address or branch target. Keep the full opcode control interface for now. Do not infer RET versus RTI solely from MemRead and RegWrite.
- Use a shared carry chain and a reversible logical shifter. A serial shifter/adder is the first area candidate. DSP shifting remains experimental pending course clarification. The standard implementation must run without vendor simulation libraries.
- The 410-bit inventory describes the previous pipeline. The 375- and 314-bit proposals are alternatives. Neither is an acceptance criterion. Final packing requires tracing branch recovery, CALL return address, return type, WB select alignment and all flush paths.

## Guardrails for integration

1. Count actual stalls by stage occupancy. A matching ID source stalls for an EX1 or EX2 load. If the producer starts in EX1/EX2/MEM respectively and advances normally, expect 2/1/0 hazard cycles. Measure fetch gaps separately. No special delay hardcoded for LDD or POP.
2. HLT parks IF/ID and bubbles ID/EX1 while older work retires. Older redirects and reset override the park. Block new fetches without canceling older memory accesses. Clear SwpStep on reset or squash. Finish both steps of a surviving SWAP before interrupt entry.
3. Per flag priority is reset, RTI reply, surviving EX1 write, surviving EX2 branch clear, hold. A RET/RTI in EX2 **or** MEM blocks younger EX1 flag writes immediately. A return in MEM also kills the younger EX2 branch clear and SP changes. SETC forces C=1. Only RTI restores shadow flags.
4. Distinguish the current RAM reply owner from the owner of a new request. A lost header or second word needs replay. A chosen prediction redirect must discard stale sequential fetches while preserving its target word. Preserve admitted work during DRAIN. Resolve pending return addresses before saving PC. Never require a held INT or HLT to be both present and absent for progress. Settle the replay address and drain state table in 2B.

## Measurement policy

Use available Quartus 20.1/20.1.1 for early comparisons. Keep candidates on the same version, device, seed, wrapper, I/O registers and constraints. A transfer to another tool version requires remeasuring both candidates. Record actual versions and preserve scripts. Report slack only for constrained paths. Use multiple matched seeds for close research comparisons if time allows.

Per course handout pp. 3–4, final ranking evidence requires a full **Quartus Prime Lite 16.1.0.196** compile with default settings on **5CSEMA5F31C6**, static prediction, nonzero on-chip block memory bits and passing course programs. Record Flow Summary ALMs first and total registers as tie-breaker. Both predictor modes must pass if the bonus is submitted. Never add standalone ALM figures to predict full CPU cost. See [compilation reproducibility](https://www.intel.com/content/www/us/en/support/programmable/articles/000084189.html).
