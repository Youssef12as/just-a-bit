# Phase 2B interface contract

Use the declarations below in your own entity. The README timing rules apply. No new shared package. The schematic is a connectivity guide. Prefer these ports for the two new wrappers. Reuse all applicable 2A entities. In particular, Claude instantiates Antigravity's existing decode_operands once in ID. The frontend delivers the original 16-bit immediate. No duplicated extension.

## Backend

```vhdl
library ieee;
use ieee.std_logic_1164.all;
use work.cpu_types_pkg.all;
use work.isa_pkg.all;
entity cpu_backend is
  port (
    clk : in std_logic;
    rst : in std_logic;
    in_port : in word_t;
    ram_q : in word_t;
    out_port : out word_t;
    out_we : out std_logic;
    id_valid : in std_logic;
    id_header : in header_t;
    id_imm : in imm_t;
    id_next_pc : in addr_t;
    swap_step : in std_logic;
    issue : in std_logic;
    fsm_push : in std_logic;
    restore_rti : in std_logic;
    wb_read_valid : in std_logic;
    two_word : out std_logic;
    is_swap : out std_logic;
    is_halt : out std_logic;
    sw_int : out std_logic;
    load_stall : out std_logic;
    branch_redirect : out std_logic;
    branch_pc : out addr_t;
    mem_read : out std_logic;
    mem_write : out std_logic;
    mem_addr : out addr_t;
    mem_wdata : out word_t;
    mem_ret : out std_logic;
    mem_rti : out std_logic;
    backend_empty : out std_logic;
    sp_addr : out addr_t
  );
end entity;
```

## Frontend

```vhdl
library ieee;
use ieee.std_logic_1164.all;
use work.cpu_types_pkg.all;
use work.isa_pkg.all;
entity cpu_frontend is
  port (
    clk : in std_logic;
    rst : in std_logic;
    hwint : in std_logic;
    ram_q : in word_t;
    ram_addr : out addr_t;
    ram_we : out std_logic;
    ram_wdata : out word_t;
    halted : out std_logic;
    id_valid : out std_logic;
    id_header : out header_t;
    id_imm : out imm_t;
    id_next_pc : out addr_t;
    swap_step : out std_logic;
    issue : out std_logic;
    fsm_push : out std_logic;
    restore_rti : out std_logic;
    wb_read_valid : out std_logic;
    two_word : in std_logic;
    is_swap : in std_logic;
    is_halt : in std_logic;
    sw_int : in std_logic;
    load_stall : in std_logic;
    branch_redirect : in std_logic;
    branch_pc : in addr_t;
    mem_read : in std_logic;
    mem_write : in std_logic;
    mem_addr : in addr_t;
    mem_wdata : in word_t;
    mem_ret : in std_logic;
    mem_rti : in std_logic;
    backend_empty : in std_logic;
    sp_addr : in addr_t
  );
end entity;
```

## Edge convention and loop audit

T denotes the interval before a rising edge. T+1 sees the registered result. Sample transactions at the edge, then inspect registered changes after delta cycles settle. The RAM samples one request and the owner register samples the matching tag on the same edge.

- Drive harmless defaults outside valid transactions. Frontend ignores classification when id_valid=0. Use the retained 15-bit header to derive two_word. Never derive id_valid from load_stall or issue. Keep issue independent of itself through the peer. Every consumer must tolerate stale payload when its enable is low.
- Backend outputs for redirects, transactions, SP and empty depend on existing registered work, never the current issue decision. sp_addr exposes the registered SP directly. Gate branch_redirect against an older return. Keep the return tag with the request until frontend captures it. No SP change from killed EX2.
- During reset suppress all writes, redirects and issue at the sampling edge. On release ignore old q until an owned read completes. Reset SP to FFF. RF has no bulk reset. Test initial values through writes. Use separate testbench initialization before releasing CPU reset.
- A valid ordinary instruction may issue during hardware drain if admitted before the stop. No younger header may be admitted on the interrupt edge. Decide pending hardware with both the latched request and the current pulse. A committed halt is sticky. An older redirect wins over halt commitment. A software INT pending at P has two distinct PCs: HW preemption before software push saves P, ordinary SW entry saves P+1. An older redirect invalidates both. No new nested entry during an active handler. Flag in-handler pulse handling as a working assumption. Avoid a second shadow.
- Derive resume PC from the earliest unfinished architectural instruction. A request pointer may be ahead. Keep the admitted header address or an equivalent provable reconstruction. Use no extra full instruction latch. Do not freeze required Word 2 traffic or SWAP under drain. Retain software pending state separately from the drained header. Wait for both backend_empty and absence of outstanding return resolution.

## Decisions for both peer models

These are Phase 2B integration rules. Keep the interrupt assumptions visible in the PR until confirmed by staff.

1. Issue and entry are mutually exclusive. A currently empty backend does not authorize a push on the same edge that accepts an instruction. Require an actual pending entry, all admitted ordinary work finished or canceled (including Word 2 and SWAP), no issue, no unresolved redirect or return, an empty backend and a free port. Apply the same drain discipline to halt commitment. A parked HLT or consumed software INT does not count as unfinished ordinary work.
2. The push edge is the entry commit point. Include the current HW pulse in priority selection up to and including that edge. If HW wins over a live software entry at P, write P and select vector 1. Discard the pending software state so only refetch after RTI can execute it. Latch the vector choice across the read. A later pulse cannot change an already committed vector.
3. Working policy for a non-nested handler: from a committed interrupt push through the RTI reply, retain a new HW pulse in one pending bit. Multiple pulses while pending coalesce. Clear the serviced request at acceptance. A plain RET does not end a handler. Do not overwrite shadow while active. After restoration, service pending HW before admitting new work at the restored PC. No push on the restore edge. Nested software INT is outside this workload. Report any confirmed course rule that differs.
4. On a redirect, invalidate both the held wrong-path header and any arriving stale fetch. An older MEM access still wins the RAM port. Remember the target for the next grant. On an older return, wait for the PC reply. Ignore any younger branch. If HW is pending, use that corrected PC as the resume point before accepting target work.
5. The request for P+1 may precede decode of P. A sequential lookahead reply is Word 2 only if it belongs to the current live two-word header at P. Otherwise it can be the next header of a one-word instruction if that slot is available. Never promote the same word twice. If it cannot be consumed, retry the required address. A valid selector need not add a wide PC comparator if the sequence is already guaranteed by control state.
6. In a testbench compare pre-edge issue, enables, data and owner with the transactions accepted on that edge. Compare post-edge state separately. Never count the updated owner as a tag for the previous q. Sample hidden state using simulation-only observation or verify effects with follow-up instructions. Do not change production ports to expose test probes.

## Reference timing examples

| Cycle | Accepted operation in this cycle | Reply from prior edge |
|---|---|---|
| T | MEM load at 104 | No reply in this example |
| T+1 | An older-than-ID store at 105 | wb_read_valid=1, WB consumes q for 104 |
| T+2 | Fetch header P | NONE, ignore held q |
| T+3 | Fetch P+1 if available | Header P available for admission |

| Cycle after drain | Port operation | Side effect |
|---|---|---|
| T | Write zero-extended resume address at current sp_addr | fsm_push=1, save shadow and decrement once |
| T+1 | Read M[1] for a hardware interrupt | No push or ordinary issue |
| T+2 | Ignore idle read | PC takes previous q[11:0], restore_rti=0 |

A reset skips the push and reads M[0]. A normal RTI uses the MEM stack read and the next PC reply with restore_rti=1. Keep the PC reply tag separate from the data reply tag. Add no fixed extra delay for the earlier examples.
