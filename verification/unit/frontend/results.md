# Phase 2B Frontend Verification & Synthesis Results (`cpu_frontend`)

## 1. Scope

| Item | Detail |
| :--- | :--- |
| **Base SHA / Branch** | `5e98072d6de98258c2d50253955290217339c81d` (`origin/main`, ancestor `81a85d1` verified) / `feat/006-fetch-memory-control` |
| **Tools & Versions** | Python `3.12.12`; ModelSim - Intel FPGA Starter Edition `vsim 2020.1` (`2020.02 Feb 28 2020`); Quartus Prime Lite `25.1std.0 Build 1129 10/21/2025 SC Lite Edition` |
| **Owned Paths Modified / Added** | `rtl/fetch/frontend/cpu_frontend.vhd`, `verification/unit/frontend/` (`fe_tb_pkg.vhd`, `tb_fe_fetch_replay.vhd`, `tb_fe_redirects_control.vhd`, `tb_fe_interrupts_halt.vhd`, `tb_fe_stress_seeded.vhd`, `tests.tcl`, `results.md`), `experiments/frontend/` (`common.sdc`, `cpu_frontend_baseline.vhd`, `cpu_frontend_one_pc.vhd`, `synth_wrap_frontend.vhd`, `synth_wrap_frontend_ram.vhd`, `verify_candidates.tcl`, `run_quartus_frontend.tcl`, `README.md`) |
| **Shared Files / 2A Entities Touched** | **None** (`rtl/common/*`, `rtl/decode/*`, `rtl/execute/*`, `rtl/hazards/*`, `rtl/memory/*`, `assembler/*`, `scripts/*` untouched) |
| **Port Audit (`interface_contract.md`)** | Verified exact 1-to-1 match on entity name (`cpu_frontend`), all 32 ports, exact group order (`clk, rst, hwint, ram_q, ram_addr, ram_we, ram_wdata, halted`, frontend->backend bundle `id_valid..wb_read_valid`, backend->frontend bundle `two_word..sp_addr`), directions, and types (`addr_t`, `word_t`, `header_t`, `imm_t`). |
| **Combinational Loop Audit** | `id_valid`, `id_header`, `swap_step`, `mem_owner_r`, `fsm_state_r`, `in_isr_r`, `hw_pending_r`, `sw_pending_r` are strictly registered. Frontend ignores `two_word/is_swap/is_halt/sw_int/load_stall` when `id_valid='0'`. `issue`, `fsm_push`, `ram_addr/we/wdata` never feed back to `id_valid` or `id_header`. Zero combinational cycles across the `cpu_frontend <-> cpu_backend` boundary. |
| **Assumptions & Provisional Policies** | Working assumptions A04, A06, A07, A08 from `docs/decisions/architecture_updates.md` and `docs/phases/02B/interface_contract.md`: (1) Non-nested interrupt handlers (`in_isr_r` blocks nested push from `fsm_push` through `RTI` reply; new `hwint` pulses coalesce in `hw_pending_r`; plain `RET` does not end a handler; pending HW triggers immediately after `RTI` reply before admitting work at the restored PC, with no push on the restore edge). **Nested software `INT` inside an active ISR is excluded under A04:** an unflushed nested `INT` sets `sw_pending_r='1'` while `in_isr_r='1'`, preserving `Shadow_CCR` but blocking fetch indefinitely. Rather than adding hardware without a confirmed ISA rule, `tb_fe_stress_seeded` includes a simulation-only diagnostic assertion for any surviving non-squashed nested `INT` once older redirects resolve (never flagging a speculative `INT` during squash). (2) Provisional HLT collision policy (`F10`): pending HW before HLT commits resumes at HLT (`P`); HW after committed halt is ignored until `rst`. (3) Static not-taken only for Phase 2B. |
| **Limitations / Unrun Checks** | (1) External course PDF (`Architecture_Project_F26.pdf`) and team `.drawio` schematic were not present in the local workspace; all checks were verified against `docs/architecture/00–05`, `docs/decisions/architecture_updates.md`, `docs/interfaces/component_interfaces.md`, and `docs/phases/02B/`. (2) Final course ranking requires Quartus Prime Lite `16.1.0.196` (not installed locally) on the full integrated CPU. (3) Joint review tests `J1–J5` require combining this branch with `feat/005-pipeline-backend` (peer branch). |

---

## 2. Behavior: State Table, Pointer Ownership & Annotated Cycle Traces

### 2.1 State Elements & Ownership (`52` Synthesized Flip-Flops Total)

| Register | Width | Owner / Meaning | Update Event | Reset (`rst='1'`) | Squash (`mem_return_req` / `branch_redirect`) | Consumer |
| :--- | ---: | :--- | :--- | :--- | :--- | :--- |
| `fetch_pc_r` | 12 | Next sequential RAM fetch address; also holds exact drained resume PC (or `P+1` while `sw_pending_r='1'`) | Fetch grant (`pc_step_s`), PC reply (`ram_q[11:0]`), branch (`branch_pc`), HW rollback (`pc_step_s`), SW consume (`id_pc_p1_r`) | `0x000` | `branch_pc` on branch; loaded from `ram_q[11:0]` on return PC reply | `ram_addr` (default & fetch), `ram_wdata` (interrupt push), `id_next_pc` (2-word issue) |
| `id_pc_p1_r` | 12 | `P + 1` (mod 4096) for header currently held in `id_header_r` (at `P`) | Header admission (`<= fetch_pc_r`) | Unchanged (qualified by `id_valid_r`) | Don't-care (`id_valid_r <= '0'`) | `id_next_pc` (1-word), Word 2 / stalled replay addr, `P = id_pc_p1_r - 1` on HW preemption |
| `id_header_r` | 15 | Registered `IF/ID` header (`ram_q[31:17]`) | Header admission (`mem_owner_r=OWNER_FETCH`, slot available, `hw_req='0'`) | `0x0000` | Don't-care (`id_valid_r <= '0'`) | `id_header` output, `sw_idx_r` (`bit 0`) |
| `id_valid_r` | 1 | Valid admitted header in `IF/ID` (remains `'1'` while waiting for Word 2 or during SWAP step 0) | Admission (`'1'`), retirement/consume/halt-commit/squash (`'0'`) | `'0'` | Cleared to `'0'` | `id_valid` output, qualifies peer decode inputs |
| `swap_step_r` | 1 | `SWAP` micro-op sequencer (`0` = step 0, `1` = step 1) | Sets `'1'` on SWAP step 0 issue; clears `'0'` on step 1 issue / squash / reset | `'0'` | Cleared to `'0'` | `swap_step` output, `id_hold_1w_s` |
| `mem_owner_r` | 2 | Reply owner tag for current `ram_q` (`NONE`, `FETCH`, `WB_DATA`, `PC_TARGET`) | Updated every cycle to `mem_owner_next_s` from RAM arbiter | `OWNER_NONE` | Next owner is MEM's owner if MEM won port, else `OWNER_NONE` | `wb_read_valid`, `pc_reply_s`, Word 2 / header admission |
| `rti_pending_r` | 1 | Distinguishes `RTI` return reply from `RET` and vector reads | Set to `mem_rti` on `mem_read and (mem_ret or mem_rti)`; `'0'` otherwise | `'0'` | Set by `mem_return_req`; `'0'` on branch | `restore_rti`, clears `in_isr_r` on `pc_reply_s` |
| `fsm_state_r` | 2 | Sequencer state (`ST_RUN`, `ST_VEC_READ`, `ST_HALTED`) | `ST_RUN->ST_VEC_READ` on `fsm_push`; `ST_VEC_READ->ST_RUN` after 1 cycle; `ST_RUN->ST_HALTED` on drained HLT commit | `ST_VEC_READ` | Unaffected in `ST_RUN` | `halted`, vector read arbitration |
| `vec_sel_r` | 2 | Latched vector index (`"00"`=M[0], `"01"`=M[1], `"10"`=M[2], `"11"`=M[3]) | Latched on `rst` (`"00"`) or `fsm_push` (`"01"` HW / `'1'&sw_idx_r` SW) | `"00"` | Held across vector read | `ram_addr` during `ST_VEC_READ` |
| `hw_pending_r` | 1 | Latched external `hwint` pulse until accepted (coalesces multiple pulses) | Set on `hwint='1'`; cleared on HW `fsm_push` or `rst` | `'0'` | Survives redirects, returns, and active ISR | `hw_req_s`, `push_hw_s` |
| `sw_pending_r` | 1 | Consumed software `INT` awaiting drain/push | Set when live `sw_int` consumed (`hw_req='0'`); cleared on push/preempt/squash | `'0'` | Cleared to `'0'` (cancels speculative SW INT) | `push_sw_s`, HW preemption rollback |
| `sw_idx_r` | 1 | Latched software `INT` index (`id_header_r(0)`) | Captured when live `sw_int` consumed | Unchanged (qualified by `sw_pending_r`) | Don't-care (`sw_pending_r <= '0'`) | `vec_sel_r` on SW push |
| `in_isr_r` | 1 | Non-nested active interrupt handler flag (A04) | Set `'1'` on `fsm_push`; cleared `'0'` on `RTI` reply (`restore_rti='1'`) | `'0'` | Unchanged by branch / plain `RET` | Gates `hw_req_s` and `push_common_s` |

### 2.2 FSM Transitions & Arbitration Priority

- **RAM Port Priority (combinational, cycle T):** `rst (we=0, NONE)` > `ST_VEC_READ (0x000..0x003, PC_TARGET)` > `fsm_push (sp_addr, we=1, NONE)` > `MEM write (mem_addr, we=1, NONE)` > `MEM read (mem_addr, we=0, PC_TARGET if RET/RTI else WB_DATA)` > `IF fetch (fetch_addr, we=0, FETCH)` > `Default (fetch_pc_r, we=0, NONE)`.
- **Control Update Priority (`ST_RUN`):** `rst` > `pc_reply (mem_owner_r=PC_TARGET)` > `mem_return_req` > `branch_redirect` > `fsm_push` > `sw_pending` > `id_is_halt` > `id_sw_int` > `ordinary 2-word` > `ordinary 1-word hold` > `ordinary 1-word retire` > `empty IF/ID`.

### 2.3 Annotated Trace 1 — Reset Boot, 1-Issue/Cycle Streaming, Stolen Port, Word 2 Replay & `S2`/`S3` (`tb_fe_fetch_replay`)

| Cyc | Tag | Req Addr | WE | Reply Owner | Hdr PC | Valid | Step | Stall | Issue | Redir | Saved PC | FSM | Event / Annotation |
|---:|:---|:---:|:---:|:---:|:---:|:---:|:---:|:---:|:---:|:---:|:---:|:---:|:---|
| 0 | `F1_VEC0` | `000` | `0` | `NONE` | `000` | `0` | `0` | `0` | `0` | `0` | `000` | `VEC` | First cycle after reset: read vector `M[0]` |
| 1 | `F1_PC0` | `000` | `0` | `PC_T` | `000` | `0` | `0` | `0` | `0` | `0` | `000` | `RUN` | Consume `M[0]=0x010` into `fetch_pc_r`; idle read ignored |
| 2 | `F1_F10` | `010` | `0` | `NONE` | `000` | `0` | `0` | `0` | `0` | `0` | `000` | `RUN` | Request first header `0x010` |
| 3 | `F1` | `011` | `0` | `FTCH` | `000` | `0` | `0` | `0` | `0` | `0` | `000` | `RUN` | Admit `0x010` into IF/ID; lookahead fetch `0x011` |
| 4 | `F1` | `012` | `0` | `FTCH` | `010` | `1` | `0` | `0` | `1` | `0` | `000` | `RUN` | Issue `ADD@010`; seamlessly admit `011`; fetch `012` |
| 5 | `F1` | `013` | `0` | `FTCH` | `011` | `1` | `0` | `0` | `1` | `0` | `000` | `RUN` | Issue `SUB@011` (1 issue/cycle sustained) |
| 27 | `F2_DENY_W2` | `200` | `0` | `FTCH` | `000` | `0` | `0` | `0` | `0` | `0` | `000` | `RUN` | `LDD@040` arrives & admits; MEM read `0x200` steals Word 2 grant |
| 28 | `F2_REQ_W2` | `041` | `0` | `WB_D` | `040` | `1` | `0` | `0` | `0` | `0` | `000` | `RUN` | `wb_read_valid=1` for `0x200`; LDD retries Word 2 at `041` |
| 29 | `F2_ISS_LDD` | `042` | `0` | `FTCH` | `040` | `1` | `0` | `0` | `1` | `0` | `000` | `RUN` | `LDD@040` issues with `id_imm=0x0010`, `next_pc=042`; fetches `042` |
| 31 | `S2_F2` | `043` | `0` | `FTCH` | `042` | `1` | `0` | `1` | `0` | `0` | `000` | `RUN` | `IADD@042` load-stalled (cycle 1); re-requests Word 2 `043` |
| 32 | `S2_F2` | `200` | `0` | `FTCH` | `042` | `1` | `0` | `1` | `0` | `0` | `000` | `RUN` | Load-stall cycle 2 + MEM read `0x200` steals port |
| 33 | `S2_F2` | `043` | `0` | `WB_D` | `042` | `1` | `0` | `0` | `0` | `0` | `000` | `RUN` | Stall cleared; 1 extra Word 2 replay cycle requests `043` |
| 34 | `S2_F2` | `044` | `0` | `FTCH` | `042` | `1` | `0` | `0` | `1` | `0` | `000` | `RUN` | `IADD@042` issues once with exact `id_imm=0xBEEF`, `next_pc=044` |
| 44 | `S3_WR` | `302` | `1` | `WB_D` | `000` | `0` | `0` | `0` | `0` | `0` | `EEF` | `RUN` | `S3`: `wb_read_valid=1` for prior read `0x301` while store `0x302` owns port |
| 45 | `S3_IDLE` | `080` | `0` | `NONE` | `000` | `0` | `0` | `0` | `0` | `0` | `000` | `RUN` | `S3`: `wb_read_valid=0`; held `ram_q` ignored; fetch `0x080` |

### 2.4 Annotated Trace 2 — `S6` HW Interrupt During `SWAP` Step 0, Drain, Push, Vector `M[1]`, `RTI` & Resume (`tb_fe_interrupts_halt`)

| Cyc | Tag | Req Addr | WE | Reply Owner | Hdr PC | Valid | Step | Stall | Issue | Redir | Saved PC | FSM | Event / Annotation |
|---:|:---|:---:|:---:|:---:|:---:|:---:|:---:|:---:|:---:|:---:|:---:|:---:|:---|
| 4 | `S6_SWP0_HW` | `102` | `0` | `FTCH` | `100` | `1` | `0` | `0` | `1` | `0` | `000` | `RUN` | `hwint=1` pulses on `SWAP@100` step 0 with `backend_empty=1`: step 0 issues, `fsm_push=0`, new fetches stopped |
| 5 | `S6_SWP1` | `101` | `0` | `NONE` | `100` | `1` | `1` | `0` | `1` | `0` | `000` | `RUN` | `SWAP@100` step 1 issues before interrupt entry; `id_valid->0`, `fetch_pc_r=101` |
| 6 | `S6_DRAIN1` | `101` | `0` | `NONE` | `000` | `0` | `0` | `0` | `0` | `0` | `000` | `RUN` | Draining SWAP in backend (`backend_empty=0`) |
| 7 | `S6_PUSH` | `FFF` | `1` | `NONE` | `000` | `0` | `0` | `0` | `0` | `0` | `101` | `RUN` | `backend_empty=1`: `fsm_push=1`, writes `0x00000101` to `sp_addr=FFF`, sets `in_isr_r=1`, `vec_sel=01` |
| 8 | `S6_VEC1` | `001` | `0` | `NONE` | `000` | `0` | `0` | `0` | `0` | `0` | `000` | `VEC` | Reads HW interrupt vector `M[1]=0x500` (no overlap with push) |
| 9 | `S6_WAIT_ISR` | `101` | `0` | `PC_T` | `000` | `0` | `0` | `0` | `0` | `0` | `000` | `RUN` | Loads `fetch_pc_r <= 0x500`; `restore_rti=0` |
| 10–13 | `S6_ISR` | `500..503` | `0` | `FTCH` | `500..501` | `1` | `0` | `0` | `1` | `0` | `000` | `RUN` | ISR executes `SETC@500` and `RTI@501` |
| 14 | `S6_RTI_REQ` | `FFF` | `0` | `FTCH` | `502` | `1` | `0` | `0` | `0` | `0` | `000` | `RUN` | `RTI` in MEM pops `M[FFF]=0x101`; flushes younger front work; sets `rti_pending=1` |
| 15 | `S6_RTI_REP` | `504` | `0` | `PC_T` | `000` | `0` | `0` | `0` | `0` | `0` | `000` | `RUN` | `restore_rti=1` for 1 cycle; clears `in_isr_r=0`; loads `fetch_pc_r <= 0x101` |
| 16–18 | `S6_RESUME` | `101..103` | `0` | `FTCH` | `101` | `1` | `0` | `0` | `1` | `0` | `000` | `RUN` | Resumes cleanly at `ADD@101`, then commits `HLT@102` |

---

## 3. Verification Matrix Coverage

| Matrix ID | Testbench | Seed / Vectors | Expected vs Actual | Status |
| :--- | :--- | :--- | :--- | :---: |
| **S1** | `tb_fe_fetch_replay` | Directed (59 cyc bench) | Reset suppresses pending write to `0x350` (`0x55AA55AA` intact) and kills arriving fetch owner; reboots via `M[0]` | **PASS** |
| **S2** | `tb_fe_fetch_replay` | Directed | 2 load-stall cycles + 1 extra Word 2 replay cycle after stolen port; `IADD` issues once with `0xBEEF` | **PASS** |
| **S3** | `tb_fe_fetch_replay` | Directed | `wb_read_valid=1` once on T+1 during store; store commits `0xDEADBEEF` once; held `q` at T+2 unused | **PASS** |
| **S4a** | `tb_fe_redirects_control` | Directed (101 cyc bench) | Older store `0xC0FFEE42` to `0x400` survives; valid ID dies; target `0x140` saved & admitted next | **PASS** |
| **S4b** | `tb_fe_redirects_control` | Directed | `load_stall=1` cannot hold wrong-path ID across redirect; target `0x150` issues cleanly | **PASS** |
| **S5** | `tb_fe_redirects_control` | Directed (RET + RTI) | MEM return beats younger branch `0x199`; 1 PC reply; `restore_rti=0` on RET, `restore_rti=1` once on RTI | **PASS** |
| **S6** | `tb_fe_interrupts_halt` | Directed (186 cyc bench) | No simultaneous push on SWAP step 0; both steps issue; 1 push of `0x101` after drain; resumes at `0x101` | **PASS** |
| **S7** | `tb_fe_interrupts_halt` | Directed (branch + RET) | Branch target `0x130` & RET target `0x135` saved as HW resume PC; speculative SW INT canceled | **PASS** |
| **S8** | `tb_fe_redirects_control` | Directed | Wrong-path HLT park released by redirect; real HLT waits for drain then commits sticky halt until reset | **PASS** |
| **F1** | `tb_fe_fetch_replay` | Directed + wrap | Boot `0x010`, 6 sequential 1-word ops at 1 issue/cyc, spares `1B/1E/1F`, 2-word at `0xFFE` wraps `next_pc=0x000` | **PASS** |
| **F2** | `tb_fe_fetch_replay` | Directed | Denied header grant, denied Word 2 grant, blocked Word 2 reply, combined stall+stolen port, adjacent 2-word ops | **PASS** |
| **F3** | `tb_fe_fetch_replay` | Directed | Two consecutive reads (`0x300`, `0x301`) then write (`0x302`) then fetch (`0x080`); no stale q consumption | **PASS** |
| **F4** | `tb_fe_redirects_control` | Directed | Squash before INT (in ID & pending), HLT, Word 2 arrival, and SWAP between step 0 & 1; step bit cleared | **PASS** |
| **F5** | `tb_fe_interrupts_halt` | Directed | HW at admission edge, SWAP, simultaneous in ID, and exact SW push edge; RTI resumes at SW `P`, then SW saves `P+1` for both `idx=0` (`M[2]`) and `idx=1` (`M[3]`) | **PASS** |
| **F6** | `tb_fe_interrupts_halt` | Directed (4 subcases) | Reset during push (sentinel `0xCAFEBABE` intact), vector read (prior push `0x240` intact), vector reply, and halted | **PASS** |
| **F7** | `tb_fe_interrupts_halt` | Directed | Held 2-word header fetches/retries Word 2 during HW drain despite denied port + `load_stall`, saves `P+2=0x262` | **PASS** |
| **F8** | `tb_fe_redirects_control` | Directed | Redirect to in-flight address `0x301`: discards stale reply at T, re-requests `0x301` at T+1, admits T+2, issues once at T+3 | **PASS** |
| **F9** | `tb_fe_interrupts_halt` | Directed | 2 coalesced HW pulses + plain RET inside ISR: no premature push; after RTI reply pushes `0x281` once | **PASS** |
| **F10** | `tb_fe_interrupts_halt` | Directed (provisional) | (a) HW before HLT commit saves `0x2A0` & resumes at HLT; (b) HW after committed halt ignored until reset | **PASS** |
| **Stress** | `tb_fe_stress_seeded` | Seed `20261` (2000 active cyc) | 803 issues, 78 SWAP pairs, 240 2-word, 38 load stalls, 620 pure fetch gaps, 358 ctrl/vector/drain waits, 37 branches, 60 rd, 80 wr, 24 RET, 58 RTI, 37 HW, 8 SW0, 15 SW1, 7 HW>SW, 9 HW-in-ISR, 2 resets; every edge checks RAM WE & reference-owned write addr/data, reset outside preload mux, and rising `halted`; 0 mismatches | **PASS** |
| **Stress** | `tb_fe_stress_seeded` | Seed `20262` (2000 active cyc) | 802 issues, 58 SWAP pairs, 271 2-word, 32 load stalls, 648 pure fetch gaps, 347 ctrl/vector/drain waits, 40 branches, 64 rd, 76 wr, 25 RET, 49 RTI, 29 HW, 7 SW0, 15 SW1, 3 HW>SW, 4 HW-in-ISR, 2 halts (rising `halted` verified against live `OPC_HLT` + drained backend), 4 resets; 0 mismatches | **PASS** |
| **Extended Stress (Review)** | Independent review run | 16 seeds (`1001–1016`, 10k cyc each = 160k cyc) | Independent reviewer verified patched write-check stress across 160,000 cycles on clean production RTL (`816a7f0`) | **PASS** |
| **J1–J5** | Joint review | — | Pending peer backend branch (`feat/005-pipeline-backend`) integration | **UNRUN** |

---

## 4. Fault Injections (`build/faults/` isolated copies against unchanged production RTL)

| ID | Mutation (isolated copy) | Failing Check | First Divergence | Exit Code | Clean Rerun |
| :--- | :--- | :--- | :--- | ---: | :---: |
| **F-F1** | Drive `wb_read_valid` from `mem_owner_next_s = OWNER_WB_DATA` instead of registered `mem_owner_r = OWNER_WB_DATA` | `tb_fe_fetch_replay` | `597 ns` — `CHECK FAILED: F2: wb_read_valid must assert for stolen MEM read` (0 compile warnings/errors) | `1` | **PASS** |
| **F-F2** | Omit `id_valid_r <= '0'` inside `elsif branch_redirect = '1'` | `tb_fe_redirects_control` | `127 ns` — `CHECK FAILED: S4a: wrong-path ID and lookahead must both be killed` (0 compile warnings/errors) | `1` | **PASS** |
| **F-F3** *(review)* | On idle `OWNER_PC_TARGET` reply (`pc_reply_s='1'`), force `ram_we='1'`, `ram_addr=x"D00"`, `ram_wdata=x"BAD0BAD0"` while keeping `mem_owner_next_s=OWNER_NONE` | `tb_fe_stress_seeded` & `tb_fe_fetch_replay` | `14287 ns` (`seed=20261`, `cyc=2`) — `CHECK FAILED: STRESS seed=20261 cyc=2: unexpected RAM write at D00`; also `147 ns` (`F1_PC0`) in `tb_fe_fetch_replay` (0 compile warnings/errors) | `1` | **PASS** |

---

## 5. Area & Timing Summary

Command (local): `quartus_sh -t experiments/frontend/run_quartus_frontend.tcl --seed 1` (Quartus Prime Lite `25.1std.0 Build 1129`, Cyclone V `5CSEMA5F31C6`, VHDL-93, diagnostic 100 MHz SDC). Standalone savings and RAM-integrated savings are labeled separately; full CPU selection remains open pending integrated compilation. See `experiments/frontend/README.md` for full breakdown.

### 5.1 Matched Quartus `25.1std.0` Measurements (Seed 1, `5CSEMA5F31C6`)

| Target | Wrapper / External RAM | Total ALMs | `cpu_frontend` ALMs | Total Regs (Synth / Fit) | DSPs | Block Mem Bits | Setup 85C (10 ns) | Hold 0C | Fmax 85C | Decision |
| :--- | :--- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | :--- |
| `fe_base` | Standalone (`0` M10Ks) | 137 | 85.4 | 259 / 267 | 0 | 0 | +3.433 ns | +0.150 ns | 152.28 MHz | Baseline (3 add/sub) |
| **`fe_shared_addsub`** | Standalone (`0` M10Ks) | **123** | **72.9** | **259 / 269** | **0** | **0** | **+3.810 ns** | **+0.173 ns** | **161.55 MHz** | **Selected (standalone: -14 wrapper / -12.5 entity ALMs)** |
| `fe_one_pc` | Standalone (`0` M10Ks) | 147 | 99.6 | 247 / 258 | 0 | 0 | +3.349 ns | +0.161 ns | 150.35 MHz | Rejected (+24 ALMs vs selected) |
| `fe_base_ram` | +RAM/Decode (`16` M10Ks) | 134 | 96.8 | 211 / 227 | 0 | 131,072 | +2.457 ns | +0.173 ns | 132.57 MHz | Baseline + RAM |
| **`fe_shared_ram`** | +RAM/Decode (`16` M10Ks) | **133** | **96.5** | **211 / 228** | **0** | **131,072** | **+1.674 ns** | **+0.171 ns** | **120.11 MHz** | **Selected (RAM-integrated: -1 ALM, 16 M10Ks)** |
| `fe_one_pc_ram` | +RAM/Decode (`16` M10Ks) | 157 | 122.7 | 199 / 209 | 0 | 131,072 | +2.922 ns | +0.164 ns | 141.28 MHz | Rejected (+24 ALMs vs selected) |

### 5.2 Independent Review Confirmation (Quartus `20.1.1`, `5CSEMA5F31C6`, RAM+Decode Integrated)

| Candidate | Wrapper / External RAM | Total ALMs | Total Registers | Notes |
| :--- | :--- | ---: | ---: | :--- |
| Baseline (3 add/sub) | Integrated frontend + RAM + decode | 134 | 224 | Independent review measurement (separate Quartus build; not mixed with 25.1std table) |
| **Shared add/sub** *(kept)* | Integrated frontend + RAM + decode | **132** | **223** | **RAM-integrated: -2 ALMs, -1 register** |

Diagnostic timing notes: Zero hold violations across all corners (`+0.171 ns` worst-case Fast 0C hold slack in Quartus 25.1std). Diagnostic setup slack is positive at 100 MHz (`161.55 MHz` standalone, `120.11 MHz` with 16-M10K `unified_ram` + `Control_Unit`). Only non-zero Quartus warnings are expected unconstrained top-level wrapper I/O pins and unused `ram_q_i[16]` (Word 1 unused bit 16 in the standalone wrapper).

---

## 6. Handoff Summary

- **Before / After Regression Counts (`python scripts/run_tests.py list` & `all`):**
  - **Before:** `18 passed, 0 failed, 18 selected` (4 `common` + 9 `tb_dm_*` + 5 `tb_ex_*`; saved in `build/baseline/list_before.txt` and `build/baseline/all_before.txt`).
  - **After:** `22 passed, 0 failed, 22 selected` (all 18 original tests + 4 new `tb_fe_*` tests; saved in `build/baseline/list_after.txt` and `build/baseline/all_after.txt`). Zero ModelSim compile/sim warnings.
- **Open Risks & TA Review Items:**
  1. Provisional non-nested ISR policy (`A04` / `F9`: coalesce `hwint` during ISR, service immediately after `RTI` reply) and HLT/HW collision policy (`F10`: pending HW before HLT commit resumes at HLT; committed halt waits for reset) await course staff confirmation.
  2. **Unsupported nested software `INT` (A04):** An unflushed software `INT` executed inside an active ISR (`in_isr_r = '1'`) sets `sw_pending_r = '1'` while `push_common_s` remains blocked, preventing `Shadow_CCR` overwrite but halting fetch indefinitely. A simulation-only diagnostic on surviving non-squashed nested `INT` (implemented in `tb_fe_stress_seeded.vhd`) is preferred over speculative hardware until staff confirms the ISA rule.
  3. Full integrated CPU compilation in **Quartus Prime Lite 16.1.0.196** (and final full-CPU area ranking) plus joint tests `J1–J5` remain pending peer backend merge.
  4. On `branch_redirect` with a free RAM port, `cpu_frontend` registers `fetch_pc_r <= branch_pc` with `mem_owner_next = OWNER_NONE` (matching `04_memory_arbiter_and_interrupts.md` sec. 1.2 and saving a 12-bit mux on `ram_addr`), starting target fetch on T+1.
- **Proposed Follow-Up Commit Title:**
  `Harden frontend write, halt and wait-accounting checks`
