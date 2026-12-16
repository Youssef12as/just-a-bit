# ALU candidates and measurements

Production is [rtl/execute/execute_alu.vhd](../../rtl/execute/execute_alu.vhd): a rotate-and-mask shifter in series with one 32-bit adder, no DSP. The files in `candidates/` use the same entity name and ports, so each can replace it. They are experiments and are not in the normal test set.

| Design | Structure |
| --- | --- |
| production | Left rotation, keep mask, operand select, shared adder. No result multiplexer |
| parallel | Conventional reference: adder, logic and shifter side by side, then a result multiplexer |
| bitrev | Earlier lab design: bit-reversed 33-bit right shifter in series with the adder |
| dsp_rotate | Production structure with the fine rotation done by two 16 x 16 products |
| dsp_mult | Shift by a full 32 x 32 multiplication by a power of two, in series with the adder |

The DSP versions use plain `numeric_std` multiplication. Quartus infers the DSP blocks. All five are combinational with the same latency and flags.

## Results

Quartus Prime Lite 20.1.1 Build 720, 5CSEMA5F31C6, default synthesis and fitter settings, 100 MHz clock with derived uncertainty, seeds 1 to 5. Median of five seeds, with the range in brackets. Fmax is the slow 1100 mV 85 C model. Setup slack is the worst seed and worst corner.

`slice` is the number to use. It holds dependency_id, operand_select, the ALU, the EX2/MEM/WB results fed back to the operand multiplexers, and the flags ([slice_top.vhd](fit/slice_top.vhd)).

| slice | ALMs | Registers | DSP | Fmax (MHz) | Worst setup slack (ns) |
| --- | --- | --- | ---: | --- | ---: |
| **production** | **274** (273-276) | 270-277 | 0 | 105.5 (102.5-108.1) | +0.243 |
| parallel | 300 (298-304) | 264-272 | 0 | 107.1 (104.3-107.9) | +0.408 |
| bitrev | 288 (287-289) | 270-278 | 0 | 102.2 (101.3-104.8) | +0.130 |
| dsp_rotate | 241 (241-242) | 270-275 | 2 | 77.1 (74.3-79.1) | -3.545 |
| dsp_mult | 221 (221-222) | 268-271 | 3 | 63.5 (59.0-66.2) | -6.973 |

| ALU alone between registers | ALMs | Registers | DSP | Fmax (MHz) | Worst setup slack (ns) |
| --- | --- | --- | ---: | --- | ---: |
| **production** | **181** (181-182) | 137 | 0 | 110.1 (106.6-113.2) | +0.598 |
| parallel | 207 (207-213) | 137 | 0 | 110.0 (105.2-111.1) | +0.491 |
| bitrev | 184 (184-185) | 137 | 0 | 109.5 (104.4-112.5) | +0.424 |
| dsp_rotate | 161 (160-162) | 137 | 2 | 85.3 (84.1-91.4) | -2.003 |
| dsp_mult | 141 (141-141) | 105 | 3 | 70.3 (68.4-71.1) | -4.630 |

Block memory is 0 in every run, hold slack is positive in every run, and no latch is inferred. dsp_mult alone shows 32 fewer registers because its input registers move into the DSP blocks.

## Decisions

- **Series instead of parallel.** It saves 26 ALMs (9 %) in the slice. Its Fmax is about 2 MHz lower, inside the spread between seeds, and 100 MHz is met on all five.
- **No DSP in production.** The DSP versions save 33 and 53 more ALMs but miss 100 MHz by 3.5 and 7.0 ns. They would also need the course to accept DSP blocks under its ranking rules, which is not confirmed. Pipelining the product would add a stage and is outside the contract.
- **Separate in_port selection.** Folding `in_port` into the main operand select gave 298 ALMs. Selecting `in_port` or `b_fwd` first gave 273 for the same function. The form is kept in the RTL and in the candidates.

## Limits

- The wrappers are not the CPU. Fetch, PC, branch logic, the register file, RAM and real pins are missing, so neither the ALM count nor the Fmax predicts the final design. Compare rows, not absolute values.
- Pins are unconstrained and excluded from timing. Only register-to-register paths count.
- The course machine's Quartus version was not tested. No power analysis and no gate-level simulation were run.

## Reproduce

From the repository root, with ModelSim on PATH. Set `QUARTUS_BIN` if Quartus 20.1 Lite is not in its default folder.

```sh
python experiments/execute/compare.py sim                       # all designs, two benches, about 1 min
python experiments/execute/compare.py fit --seeds 1,2,3,4,5     # 50 fits, about 7 min with 9 jobs
```

Reports and `fit.csv` go to `build/experiments/execute/`.
